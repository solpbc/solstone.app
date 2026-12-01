import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index.js';
import { captureDeletionSnapshotForAccount } from '../src/deletion.js';
import { runAccountDeletionCoordinator } from '../src/deletion-coordinator.js';
import { closureBackupSchedule, sweepClosureBackups } from '../src/spb-closure.js';
import { contractService, installS3FetchMock, makeTestEnv, resetDb, seedAccount, seedAccountEmail, seedOtp,
  seedSpbBinding, TEST_CSRF } from './helpers.js';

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
  it('recovers on day ten after the old account is erased, without enabling signups or creating an account',async () => {
    await binding('older',10,'original-repository');
    await seedAccountEmail({accountId,address:'pending@example.com',testEnv:env});
    await env.DB.prepare(`INSERT INTO account_deletions
      (operation_id,account_id,phase,requested_at,cancellation_deadline_at,next_attempt_at,status_token_hash)
      VALUES ('test',?,'requested',?,?,?,'receipt')`).bind(accountId,start,start+3*DAY,start).run();
    expect(await captureDeletionSnapshotForAccount(env,accountId,'test')).toBe(true);
    expect(await captureDeletionSnapshotForAccount(env,accountId,'test')).toBe(false);
    const hold = await env.DB.prepare('SELECT * FROM spb_closure_backups').first();
    expect(hold.prefix).toBe('users/'+accountId+'/repositories/original-repository/');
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
    await sweepClosureBackups(env);
    expect(queried.every(prefix => prefix===hold.prefix)).toBe(true);
    expect(queried.length).toBeGreaterThan(0);
    expect(await env.DB.prepare('SELECT 1 FROM spb_closure_backups').first()).toBeNull();
  });
});
