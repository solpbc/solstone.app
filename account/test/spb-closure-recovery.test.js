import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';
import worker from '../src/index.js';
import { upsertSpbBinding } from '../src/db.js';
import { captureDeletionSnapshotForAccount, storedClosureSchedule } from '../src/deletion.js';
import { runAccountDeletionCoordinator } from '../src/deletion-coordinator.js';
import { closureBackupSchedule } from '../src/spb-closure.js';
import { contractService, installS3FetchMock, makeTestEnv, resetDb, seedAccount, seedAccountEmail, seedOtp,
  seedEntitlement, seedSession, seedSpbBinding, TEST_CSRF } from './helpers.js';

const DAY = 86400000;
const start = 1710000000000;
const origin = 'https://services.solstone.app';
const email = 'recover@example.com';
let env;
let accountId;

async function signIn(address) {
  const { code } = await seedOtp({email:address});
  const response = await worker.fetch(new Request(origin+'/backup/reclaim/verify',{
    method:'POST', body:new URLSearchParams({csrf:TEST_CSRF,email:address,code}),
  }),env);
  expect(response.status).toBe(303);
  expect(response.headers.get('Location')).toContain('/backup/reclaim');
  return response.headers.get('Set-Cookie').split(';')[0];
}

function call(path, cookie, id) {
  return worker.fetch(new Request(origin+'/backup/reclaim/'+path, {
    method:id ? 'POST' : 'GET', headers:{Cookie:cookie, Origin:origin, 'Content-Type':'application/json'},
    ...(id ? {body:JSON.stringify({id})} : {}),
  }),env);
}

async function binding(id, enrollment, generation=null) {
  await seedSpbBinding({accountId,instanceId:id,createdAt:enrollment ?? 100});
  await env.DB.prepare('INSERT INTO spb_enrollments VALUES(?,?,?,?)').bind(accountId,id,enrollment,generation).run();
}

describe('backup-only sign-in after account closure', () => {
  beforeEach(async () => {
    await resetDb();
    vi.useFakeTimers(); vi.setSystemTime(start);
    env = makeTestEnv({ SIGNUP_DISABLED:'true', RELAY:contractService('relay'), SUPPORT_WORKER:contractService('support') });
    ({accountId} = await seedAccount({email,testEnv:env}));
  });
  afterEach(() => { vi.unstubAllGlobals(); vi.useRealTimers(); });
  it('preserves the older generation and unknown enrollment, separately from a qualified sibling',async () => {
    await binding('older',10,'original-repository');
    await binding('newer',30);
    await binding('unknown',null);
    const rows = await closureBackupSchedule(env,accountId,{signingPasskeyCreatedAt:20,requestedAt:start});
    expect(rows).toEqual([
      {instance_id:'newer',disposition:'ordinary',deadline_at:start+3*DAY},
      {instance_id:'older',disposition:'protected',deadline_at:start+30*DAY},
      {instance_id:'unknown',disposition:'protected',deadline_at:start+30*DAY},
    ]);
  });
  it('reconnects an entitled replacement sign-in to the original bytes only after mailbox and journal proof',async () => {
    const replacement = await seedAccount({email:'new-owner@example.com',testEnv:env});
    const session = await seedSession(replacement.accountId,{testEnv:env});
    await seedEntitlement({accountId:replacement.accountId,service:'spb_hosted'});
    const key = await generateReachKeyPair();
    const oldPrefix = 'users/old-sign-in/repositories/retained/';
    await env.DB.prepare(`INSERT INTO spb_closure_backups
      (id,operation_id,instance_id,prefix,mailbox_hashes,available_until) VALUES('retained','closure',?,?,?,?)`)
      .bind(key.instanceId,oldPrefix,JSON.stringify([replacement.addressLowerHash]),start+DAY).run();
    const nonce = '7'.repeat(52);
    const assertion = await mintHomeReachAssertion({instanceId:key.instanceId,privateKey:key.privateKey,
      claims:{scope:'services.enable',service:'spb',nonce}});
    const confirm = (cookie,proof) => worker.fetch(new Request(origin+'/enable/backup/confirm',{
      method:'POST',headers:{Cookie:cookie,Origin:origin},body:new URLSearchParams({csrf:TEST_CSRF,
        action:'allow',instance:key.instanceId,nonce,...(proof ? {assertion,ca_pubkey:key.publicKeyPem} : {})}),
    }),env);
    expect((await confirm(session.cookie,true)).status).toBe(409);
    const cookie = session.cookie+'; '+await signIn(replacement.emailLower);
    expect((await confirm(cookie,false)).status).toBe(409);
    // Even when the consent page already observed an active subscription,
    // a withdrawal before its write must leave the held repository intact.
    await env.DB.prepare("UPDATE entitlements SET status='canceled' WHERE account_id=?").bind(replacement.accountId).run();
    expect(await upsertSpbBinding(env.DB, {
      accountId: replacement.accountId, instanceId:key.instanceId, tokenHash:'stale-writer',
      nowMs:start, reclaim:{id:'retained',prefix:oldPrefix,mailbox:replacement.addressLowerHash},
    })).toBe(false);
    expect(await env.DB.prepare("SELECT id FROM spb_closure_backups").first()).toEqual({id:'retained'});
    await env.DB.prepare("UPDATE entitlements SET status='active' WHERE account_id=?").bind(replacement.accountId).run();
    expect((await confirm(cookie,true)).status).toBe(200);
    const handoff = await (await worker.fetch(new Request(origin+'/handoff/backup?nonce='+nonce),env)).json();
    expect(handoff.prefix).toBe(oldPrefix);
    expect(await env.DB.prepare('SELECT 1 FROM spb_closure_backups').first()).toBeNull();
    vi.setSystemTime(start+2*DAY);
    const response = await worker.fetch(new Request(origin+'/backup/credentials',{method:'POST',
      headers:{Authorization:'Bearer '+handoff.broker_token,'Content-Type':'application/json'},body:JSON.stringify({scope:'backup'})}),env);
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({prefix:oldPrefix,reconnected_repository:true});
    const next = Date.now();
    await env.DB.prepare(`INSERT INTO account_deletions
      (operation_id,account_id,phase,requested_at,cancellation_deadline_at,next_attempt_at,status_token_hash,backup_schedule_version)
      VALUES ('second',?,'requested',?,?,?,'second-receipt',2)`).bind(replacement.accountId,next,next+3*DAY,next).run();
    expect(await captureDeletionSnapshotForAccount(env,replacement.accountId,'second')).toBe(true);
    expect(await env.DB.prepare('SELECT prefix, available_until FROM spb_closure_backups').first())
      .toEqual({prefix:oldPrefix,available_until:next+30*DAY});
  });
  it('keeps the confirmed deadline when an old worker leaves snapshot capture to the new worker', async () => {
    await binding('original', 10);
    // This is the insert column set available to the previous worker.
    await env.DB.prepare(`INSERT INTO account_deletions
      (operation_id, account_id, phase, requested_at, cancellation_deadline_at, next_attempt_at, status_token_hash)
      VALUES ('legacy', ?, 'requested', ?, ?, ?, 'legacy-receipt')`).bind(accountId, start, start+3*DAY, start).run();
    const read = () => env.DB.prepare("SELECT * FROM account_deletions WHERE operation_id='legacy'").first();
    const schedule = [{instance_id:'original', disposition:'ordinary', deadline_at:start+3*DAY}];
    expect(await storedClosureSchedule(env, await read())).toEqual(schedule);
    expect(await captureDeletionSnapshotForAccount(env, accountId, 'legacy')).toBe(true);
    const frozen = await read();
    expect(frozen.phase).toBe('frozen');
    expect(await storedClosureSchedule(env, frozen)).toEqual(schedule);
    expect(await env.DB.prepare('SELECT 1 FROM spb_closure_backups').first()).toBeNull();
  });
  it('recovers on day ten after the old account is erased, without enabling signups or creating an account',async () => {
    await binding('older',10,'original-repository');
    await seedAccountEmail({accountId,address:'pending@example.com',testEnv:env});
    await seedAccountEmail({accountId,address:'verified@example.com',verifiedAt:start,testEnv:env});
    await seedAccountEmail({accountId,address:'removed@example.com',id:'removed',verifiedAt:start,testEnv:env});
    await env.DB.prepare('DELETE FROM account_emails WHERE account_id=? AND id=?').bind(accountId,'removed').run();
    await env.DB.prepare(`INSERT INTO account_deletions
      (operation_id,account_id,phase,requested_at,cancellation_deadline_at,next_attempt_at,status_token_hash,backup_schedule_version)
      VALUES ('test',?,'requested',?,?,?,'receipt',2)`).bind(accountId,start,start+3*DAY,start).run();
    expect(await captureDeletionSnapshotForAccount(env,accountId,'test')).toBe(true);
    expect(await captureDeletionSnapshotForAccount(env,accountId,'test')).toBe(false);
    const hold = await env.DB.prepare('SELECT * FROM spb_closure_backups').first();
    expect(hold.prefix).toBe('users/'+accountId+'/repositories/original-repository/');
    vi.setSystemTime(start+2*DAY);
    expect((await (await call('options',await signIn(email))).json()).backups).toEqual([]);
    expect((await call('access',await signIn(email),hold.id)).status).toBe(404);
    const queried = [];
    installS3FetchMock(env,{default:async ({method,url}) => {
      queried.push(url.searchParams.get('prefix'));
      if (method==='GET') return new Response('<ListBucketResult><IsTruncated>false</IsTruncated></ListBucketResult>');
      throw Error('unexpected storage change');
    }});
    vi.setSystemTime(start+3*DAY+1);
    for (let i=0;i<5;i++) {
      const state = await runAccountDeletionCoordinator(env,Date.now());
      if (state.phase==='complete') break;
      vi.setSystemTime(Date.now()+16*60000);
    }
    expect(await env.DB.prepare('SELECT id FROM accounts WHERE id=?').bind(accountId).first()).toBeNull();
    expect(queried).toEqual([]);
    vi.setSystemTime(start+10*DAY);
    expect((await call('options','')).status).toBe(401);
    const cookie = await signIn(email);
    const options = await (await call('options',cookie)).json();
    expect(options.backups).toEqual([{id:hold.id,instance_id:'older',available_until:start+30*DAY}]);
    expect((await call('access',await signIn('pending@example.com'),hold.id)).status).toBe(404);
    expect((await call('access',await signIn('removed@example.com'),hold.id)).status).toBe(404);
    expect((await call('access',await signIn('verified@example.com'),hold.id)).status).toBe(200);
    const granted = await (await call('access',cookie,hold.id)).json();
    expect(granted.prefix).toBe(hold.prefix);
    const jwt = atob(granted.session_token).slice(4).split('.')[1];
    expect(JSON.parse(atob(jwt.replaceAll('-','+').replaceAll('_','/'))).actions)
      .toEqual(['HeadObject','GetObject','GetBucketLocation','ListObjectsV1','ListObjectsV2']);
    for (const table of ['accounts','stripe_customers','entitlements','sessions','passkey_credentials','scout_applications']) {
      expect(await env.DB.prepare('SELECT 1 FROM '+table+' LIMIT 1').first()).toBeNull();
    }
    vi.setSystemTime(start+30*DAY-60000);
    const later = await signIn(email);
    const lastGrant = await (await call('access',later,hold.id)).json();
    expect(Date.parse(lastGrant.expires_at)).toBe(start+30*DAY);
    vi.setSystemTime(start+30*DAY);
    expect((await call('access',later,hold.id)).status).toBe(404);
    // An unrelated account cleanup failure must still surface to the scheduler,
    // while allowing this independently due backup to be cleaned up.
    const prepare = vi.spyOn(env.DB, 'prepare').mockImplementationOnce(() => {
      throw new Error('account cleanup unavailable');
    });
    try {
      await expect(worker.scheduled({cron:'*/15 * * * *'}, env, {}))
        .rejects.toThrow('account cleanup unavailable');
    } finally {
      prepare.mockRestore();
    }
    expect(queried.every(prefix => prefix===hold.prefix)).toBe(true);
    expect(queried.length).toBeGreaterThan(0);
    expect(await env.DB.prepare('SELECT 1 FROM spb_closure_backups').first()).toBeNull();
  });
});
