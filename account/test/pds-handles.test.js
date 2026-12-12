import { runAccountDeletionCoordinator } from '../src/deletion-coordinator.js';
import { decidePdsReview, purgePdsHandles } from '../src/pds-handles.js';
import { ownerDeletionPlan } from '../src/owner-data-inventory.js';
import { collectOwnerLocalExport } from '../src/owner-export-local.js';
import { beforeEach, afterEach, describe, expect, it, vi } from 'vitest';
import { p256 } from '@noble/curves/nist.js';
import { secp256k1 } from '@noble/curves/secp256k1.js';
import { base58 } from '@scure/base';
import { calculateJwkThumbprint, decodeJwt, exportJWK, generateKeyPair } from 'jose';
import worker from '../src/index.js';
import { sha256Base64Url, base64UrlEncode } from '../src/crypto.js';
import { runSolstoneMeOrphanDnsSweep } from '../src/solstone-me-dns-sweep.js';
import { allocateMcpBridgeLabel } from '../src/mcp-bridge.js';
import { installFakeSolstoneMeZone } from './fake-solstone-me-zone.js';
import { fetchWithCtx, makeTestEnv, resetDb, seedAccount, seedEntitlement, seedSmeBinding } from './helpers.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';

const did = 'did:plc:abcdefghijklmnopqrstuvwx';
const key = new Uint8Array(32).fill(5);
const encode = value => base64UrlEncode(new TextEncoder().encode(JSON.stringify(value)));
function sign(attempt, now = Math.floor(Date.now()/1000),curve=secp256k1) {
  const msg = encode({ alg:curve===p256?'ES256':'ES256K' }) + '.' + encode({ iss: did, iat: now, exp: now+60,
    aud:'did:web:services.solstone.app:pds:' + attempt, lxm:'app.solstone.pds.claim' });
  return msg + '.' + base64UrlEncode(curve.sign(new TextEncoder().encode(msg), key, { prehash: true }));
}

describe('independent PDS and TXT names', () => {
  let env, zone, doc, owner, answers;
  async function journal(email) {
    const home = await generateReachKeyPair();
    const { accountId } = await seedAccount({ email, testEnv: env });
    await seedSmeBinding({ accountId, instanceId: home.instanceId });
    await seedEntitlement({ accountId, service:'sme_hosted' });
    const request = async (path, claims, extra) => {
      const assertion = await mintHomeReachAssertion({ ...home, claims });
      const { response } = await fetchWithCtx(worker, new Request('https://services.solstone.app/reach/' + path, {
        method: 'POST', headers:{'content-type':'application/json'},
        body: JSON.stringify({ instance_id: home.instanceId, ca_pubkey: home.publicKeyPem, assertion, ...extra }),
      }),env);
      return response.json();
    };
    const action = async input => {
      const payload = JSON.stringify(input);
      return request('pds/identity',{scope:'pds.identity',jti:await sha256Base64Url(payload)},{payload});
    };
    const bridge = async (role, hostname, override={}) => {
      const jwk = await exportJWK((await generateKeyPair('EdDSA',{crv:'Ed25519',extractable:true})).publicKey);
      return request(role + '/bridge-token', { scope: role + '.bridge.register', cnf_jkt: await calculateJwkThumbprint(jwk),
        acme_account_uri:'https://acme-v02.api.letsencrypt.org/acme/acct/' + (role === 'mcp'?'112':'113'),
        jti:hostname.split('.')[0], ...override }, {cnf_jwk:jwk});
    };
    const { hostname } = await action({action:'address'});
    return { accountId, hostname, action, bridge, request };
  }
  beforeEach(async () => {
    await resetDb();
    env = {...makeTestEnv(), PDS_ENABLED:'true', PDS_TEST_LABELS:'sunshine,example,aaaaaaaa,bbbbbbbb',
      SOLSTONE_ME_ZONE_ID:'test-solstone-me-zone-id', SOLSTONE_ME_DNS_API_TOKEN:'test'};
    zone = installFakeSolstoneMeZone();
    owner = await journal('a@example.org');
    doc = { id: did, alsoKnownAs: ['at://' + owner.hostname],
      service: [{id:'#atproto_pds',type:'AtprotoPersonalDataServer',serviceEndpoint:'https://' + owner.hostname}],
      verificationMethod: [{id:did+'#atproto', controller:did, type:'Multikey',
        publicKeyMultibase:'z'+base58.encode(Uint8Array.from([0xe7,1,...secp256k1.getPublicKey(key)]))}] };
    const cf = globalThis.fetch;
    vi.stubGlobal('fetch',async (url, opts) => {
      if (url === 'https://plc.directory/' + did) return Response.json(doc);
      if (url.startsWith('https://cloudflare-dns.com/')) {
        const name = new URL(url).searchParams.get('name');
        return Response.json({ Status:0, Answer: answers ?? zone.getRecords(name).map(r=>({name,type:16,data:r.content})) });
      }
      return cf(url,opts);
    });
    answers = undefined;
  });
  afterEach(()=>{vi.restoreAllMocks();vi.unstubAllGlobals();});

  it('previews privately, enforces independent signed scopes, keeps both addresses through sweep',async()=>{
    expect(owner.hostname).toMatch(/^[a-z2-7]{8}\.solstone\.me$/);
    expect(zone.getRecords()).toHaveLength(0);
    expect((await owner.action({action:'ready'})).error).toBe('endpoint_pending');
    const agent = await owner.bridge('mcp',owner.hostname);
    expect(agent.hostname).not.toBe(owner.hostname);
    expect(decodeJwt(agent.token).purpose).toBeUndefined();
    expect((await owner.bridge('pds',owner.hostname,{cnf_jkt:undefined})).error).toBe('invalid_token');
    expect((await owner.bridge('pds',owner.hostname,{scope:'mcp.bridge.register'})).error).toBe('invalid_token');
    expect((await owner.bridge('pds',agent.hostname)).error).toBe('address_confirmation_required');
    const pds = await owner.bridge('pds',owner.hostname);
    expect(pds.hostname).toBe(owner.hostname);
    expect((await owner.action({action:'ready'})).hostname).toBe(owner.hostname);
    expect(decodeJwt(pds.token).purpose).toBe('pds');
    await runSolstoneMeOrphanDnsSweep(env);
    for (const host of [agent.hostname,pds.hostname]) expect(zone.getRecords(host).map(r=>r.type).sort()).toEqual(['A','CAA']);
    env.MCP_BRIDGE_TOKEN_DISABLED='true';
    expect((await owner.bridge('pds',owner.hostname)).hostname).toBe(owner.hostname);
    env.MCP_BRIDGE_TOKEN_DISABLED='false';
    env.PDS_ENABLED='false';
    expect((await owner.bridge('pds',owner.hostname)).error).toBe('pds_disabled');
    expect((await owner.bridge('mcp',owner.hostname)).hostname).toBe(agent.hostname);
  });
  it('checks both P-256 codec bytes, proof key, and a fresh document after a DNS write',async()=>{
    const {attempt}=await owner.action({action:'reserve',confirm:true,label:'example'});
    const proof=sign(attempt,Math.floor(Date.now()/1000),p256);
    const input={action:'publish',attempt,did,confirm:true,proof};
    const method=doc.verificationMethod[0];
    for (const [codec,secret] of [[1,key],[36,new Uint8Array(32).fill(3)]]) {
      method.publicKeyMultibase='z'+base58.encode(Uint8Array.from([128,codec,...p256.getPublicKey(secret)]));
      expect((await owner.action(input)).error).toBe('invalid_proof');
    }
    method.publicKeyMultibase='z'+base58.encode(Uint8Array.from([128,36,...p256.getPublicKey(key)]));
    zone.afterBatchStep(step=>{
      if(step==='posts'){
        doc.service[0].serviceEndpoint='https://elsewhere.example.org';
        throw new Error('response lost');
      }
    });
    expect((await owner.action(input)).error).toBe('invalid_proof');
    doc.service[0].serviceEndpoint='https://'+owner.hostname;
    expect((await owner.action(input)).state).toBe('update_required');
    expect(zone.getRecords()).toHaveLength(1);
  });
  it('serializes competing and generated names, expires a pending attempt, and rejects unapproved labels',async()=>{
    const other = await journal('b@example.org');
    expect((await owner.action({action:'reserve',confirm:true,label:'bridge'})).error).toBe('reserved');
    expect((await owner.action({action:'reserve',confirm:true,label:'new'})).error).toBe('policy_declined');
    const attempts = await Promise.all([owner.action({action:'reserve',confirm:true,label:'AAAAAAAA'}),other.action({action:'reserve',confirm:true,label:'aaaaaaaa'})]);
    expect(attempts.filter(r=>r.error==='taken')).toHaveLength(1);
    let counter=0;
    const label = await allocateMcpBridgeLabel(env.DB,{accountId:other.accountId,instanceId:'another',nowMs:Date.now()},
      ()=>new Uint8Array(5).fill(counter++));
    expect(label).not.toBe('aaaaaaaa');
    await env.DB.prepare('UPDATE pds_handles SET expires_at=1').run();
    const fresh = await owner.action({action:'reserve',confirm:true,label:'aaaaaaaa'});
    expect(fresh.attempt).toBeTruthy();
    expect(fresh.attempt).not.toBe(attempts.find(r=>r.attempt).attempt);
  });
  it('rejects stale or unrelated proofs, recovers publishing, checks both directions and retires on closure',async()=>{
    const {attempt} = await owner.action({action:'reserve',confirm:true,label:'Sunshine'});
    const publish = {action:'publish',attempt,did,confirm:true,proof:sign(attempt)};
    for (const proof of [sign('other'),sign(attempt,10),'']) {
      expect((await owner.action({...publish,proof})).error).toBe('invalid_proof');
    }
    doc.service.unshift({...doc.service[0],serviceEndpoint:'https://other.example.org'});
    expect((await owner.action(publish)).error).toBe('invalid_proof');
    doc.service.shift();
    expect(zone.getRecords()).toHaveLength(0);
    zone.forceNextBatch({status:503,body:{success:false}});
    expect((await owner.action(publish)).error).toBe('dns_pending');
    expect((await owner.action(publish)).error).toBe('dns_pending');
    // The provider completes after the response was lost.
    zone.addRecord({name:'_atproto.sunshine.solstone.me',type:'TXT',content:'"did='+did+'"',comment:'solstone-pds-v1',ttl:60});
    await env.DB.prepare('UPDATE pds_handles SET write_until=1').run();
    expect((await owner.action(publish)).state).toBe('update_required');
    doc.alsoKnownAs=['at://sunshine.solstone.me'];
    answers = [{type:16},{type:16}];
    expect((await owner.action(publish)).error).toBe('dns_conflict');
    answers = undefined;
    expect((await owner.action({...publish,action:'verify'})).state).toBe('verified');
    expect(zone.getRecords().map(r=>r.name)).toEqual(['_atproto.sunshine.solstone.me']);
    const snapshot = await collectOwnerLocalExport({db:env.DB,env,accountId:owner.accountId});
    expect(snapshot.ok).toBe(true);
    expect(JSON.stringify(snapshot)).toContain('sunshine');
    expect(JSON.stringify(snapshot)).not.toContain(attempt);
    await env.DB.batch(ownerDeletionPlan().filter(p=>p.kind==='account_id' || p.kind==='account_primary_key')
      .map(p=>env.DB.prepare('DELETE FROM '+p.table+' WHERE '+(p.kind==='account_id'?'account_id':'id')+'=?').bind(owner.accountId)));
    await runSolstoneMeOrphanDnsSweep(env);
    expect(zone.getRecords()).toHaveLength(0);
    expect(await env.DB.prepare('SELECT 1 FROM pds_handles').first()).toBeNull();
    const next = await journal('next@example.org');
    expect((await next.action({action:'reserve',confirm:true,label:'sunshine'})).error).toBe('taken');
  });
  async function activate(label) {
    const { attempt } = await owner.action({ action:'reserve',confirm:true,label });
    const input = { action:'publish',attempt,confirm:true,did,proof:sign(attempt) };
    expect((await owner.action(input)).state).toBe('update_required');
    doc.alsoKnownAs=['at://'+label+'.solstone.me'];
    expect((await owner.action({...input,action:'verify'})).state).toBe('verified');
    return input;
  }

  it('checks the IDNA spelling privately and never extends a claim',async()=>{
    env.PDS_TEST_LABELS+=',xn--bcher-kva';
    expect(await owner.action({action:'availability',label:'BÜCHER'})).toMatchObject({label:'xn--bcher-kva',state:'eligible'});
    expect(await env.DB.prepare('SELECT * FROM pds_handles').first()).toBeNull();
    const hold={action:'reserve',confirm:true,label:'bücher'};
    const row=await owner.action(hold);
    expect(row.state).toBe('pending');
    expect(await owner.action({...hold,label:'xn--bcher-kva'})).toEqual(row);
    expect((await owner.action({...hold,label:'example'})).error).toBe('attempt_in_progress');
    expect((await owner.action({action:'availability',label:hold.label})).error).toBe('taken');
    expect(zone.getRecords()).toHaveLength(0);
  });

  it('uses a deliberate, nonrenewable support case for visual collisions, then requires fresh proof',async()=>{
    env.PDS_TEST_LABELS+=',maria,rnaria';
    const original=await owner.action({action:'reserve',label:'maria',confirm:true});
    const other=await journal('b@example.org');
    const check={action:'availability',label:'rnaria'};
    expect((await other.action(check)).state).toBe('review_unavailable');
    const keys=[];
    env.PDS_REVIEWS_ENABLED='true';
    env.SERVICES_AUTH_TOKEN='synthetic';
    env.SUPPORT_WORKER={fetch:async req=>{
      if (req.url.endsWith('/ack')) return new Response(null,{status:keys.length===1?503:204});
      keys.push(req.headers.get('Idempotency-Key'));
      return Response.json({id:'ticket1',created_at:'2026-12-11T03:04:00.000Z',status:'open'},
        {status:201,headers:{'Idempotency-Replay':String(keys.length>1)}});
    }};
    expect((await other.action(check)).state).toBe('review');
    expect((await other.action({...check,action:'reserve',confirm:true})).error).toBe('review');
    expect(keys).toEqual([]);
    const request={...check,action:'review',confirm:true,explanation:'my name'};
    expect((await other.action(request)).error).toBe('review_unconfirmed');
    const first={action:'publish',attempt:original.attempt,did,proof:sign(original.attempt),confirm:true};
    expect((await owner.action(first)).state).toBe('update_required');
    const pending=(await other.action({action:'status'})).handles[0];
    const row=await other.action(request);
    expect(row).toMatchObject({state:'review',attempt:pending.attempt,ticket:'ticket1',expires_at:pending.expires_at+172800000-900000});
    expect(keys).toHaveLength(2);
    expect(keys[0]).toBe(keys[1]);
    expect(await other.action(request)).toEqual(row);
    const decision=async (ticket,decision='approve')=>(await decidePdsReview(new Request('https://services.solstone.app/admin/pds/review',{
      method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({ticket,decision,attempt:row.attempt})}),env)).json();
    expect((await decision('wrong')).error).toBe('attempt_changed');
    expect((await decision(row.ticket)).decision).toBe('approve');
    expect((await decision(row.ticket,'deny')).error).toBe('attempt_changed');
    expect((await owner.action(first)).state).toBe('update_required');
    // Use a valid proof from the second journal while the first still owns the DID.
    doc.service[0].serviceEndpoint='https://'+other.hostname;
    expect((await other.action({action:'publish',attempt:row.attempt,confirm:true,did,proof:sign(row.attempt)})).error).toBe('attempt_expired');
    const approved=(await other.action({action:'status'})).handles[0];
    expect(approved.attempt).not.toBe(row.attempt);
    expect((await other.action({action:'publish',attempt:approved.attempt,confirm:true,did,proof:sign(row.attempt)})).error).toBe('invalid_proof');
    expect((await other.action({action:'publish',attempt:approved.attempt,confirm:true,did,proof:sign(approved.attempt)})).error).toBe('attempt_changed');
    expect(zone.getRecords().map(r=>r.name)).toEqual(['_atproto.maria.solstone.me']);
    await owner.action({action:'withdraw',attempt:first.attempt,confirm:true});
    expect((await other.action({action:'publish',attempt:approved.attempt,confirm:true,did,proof:sign(approved.attempt)})).state).toBe('update_required');
    expect(zone.getRecords()).toHaveLength(1);
  });

  it('checks the assigned HTTPS handle before parking a chosen name',async()=>{
    const live=await activate('sunshine');
    const park={...live,action:'park',handle:owner.hostname};
    doc.alsoKnownAs=['at://'+owner.hostname];
    const provider=globalThis.fetch;
    let value='did:plc:bbbbbbbbbbbbbbbbbbbbbbbb';
    vi.stubGlobal('fetch',async (url,opts)=>url==='https://'+owner.hostname+'/.well-known/atproto-did'
      ? new Response(value) : provider(url,opts));
    expect((await owner.action(park)).error).toBe('dns_pending');
    expect(zone.getRecords()).toHaveLength(1);
    value=did+' '.repeat(512);
    expect((await owner.action(park)).error).toBe('dns_pending');
    expect((await owner.action({action:'status'})).handles[0].state).toBe('active');
    expect(zone.getRecords()).toHaveLength(1);
    value=did;
    expect((await owner.action(park)).state).toBe('parked');
    expect(zone.getRecords()).toHaveLength(0);
  });

  it('parks only after reciprocal external DNS, fences stale publication and restores to the same DID',async()=>{
    const live=await activate('sunshine');
    const other=await journal('other@example.org');
    const lookup=()=>other.action({action:'availability',label:'sunshine'});
    expect(await lookup()).toEqual({error:'taken'});
    await env.DB.prepare('DELETE FROM entitlements WHERE account_id=?').bind(owner.accountId).run();
    expect(await lookup()).toEqual({error:'taken'});
    expect((await owner.action(live)).error).toBe('needs_subscription');
    expect(zone.getRecords()).toHaveLength(1);
    await seedEntitlement({accountId:owner.accountId,service:'sme_hosted'});
    const park={...live,action:'park',handle:'nested.solstone.me'};
    doc.alsoKnownAs=['at://'+park.handle];
    expect((await owner.action(park)).error).toBe('domain_required');
    park.handle='xn--a.example.org';
    doc.alsoKnownAs=['at://'+park.handle];
    expect((await owner.action(park)).error).toBe('domain_required');
    park.handle='xn--bcher-kva.example.org';
    doc.alsoKnownAs=['at://'+park.handle];
    expect((await owner.action(park)).error).toBe('dns_pending');
    answers=[{name:'_atproto.'+park.handle,type:16,data:'"did='+did+'"'}];
    zone.forceNextBatch({status:503,body:{success:false}});
    const parked=await owner.action(park);
    expect(parked.cleanup_pending).toBe(true);
    expect(zone.getRecords()).toHaveLength(1);
    const pending = async () => (await owner.action({action:'status'})).handles[0].cleanup_pending;
    expect(await pending()).toBe(true);
    await runSolstoneMeOrphanDnsSweep(env);
    expect(zone.getRecords()).toHaveLength(0);
    zone.forceNextList({status:503,body:{success:false}});
    expect(await pending()).toBe(true);
    expect(parked.state).toBe('parked');
    expect(await lookup()).toEqual({error:'taken'});
    expect(parked.attempt).not.toBe(live.attempt);
    const status = await owner.action({action:'status'});
    expect(status.handles).toMatchObject([{state:'parked', cleanup_pending:false}]);
    expect(status.handles[0]).not.toHaveProperty('write_until');
    expect(zone.getRecords()).toHaveLength(0);
    expect((await owner.action(live)).error).toBe('attempt_expired');
    answers=undefined;
    const restore={...live,action:'restore',attempt:parked.attempt,proof:sign(parked.attempt)};
    expect((await owner.action({...restore,did:'did:plc:bbbbbbbbbbbbbbbbbbbbbbbb'})).error).toBe('identity_conflict');
    let competing;
    const provider=globalThis.fetch;
    vi.stubGlobal('fetch',async (url,opts)=>{
      if (!competing && String(url).includes('dns_records?name=')) {
        competing=true;
        competing=await owner.action(restore);
      }
      return provider(url,opts);
    });
    expect((await owner.action(restore)).state).toBe('update_required');
    expect(competing).toEqual({error:'dns_pending'});
    expect(zone.getRecords()).toHaveLength(1);
    doc.alsoKnownAs=['at://sunshine.solstone.me'];
    expect((await owner.action({...restore,action:'verify'})).state).toBe('verified');
    await activate('example');
    expect(zone.getRecords().map(r=>r.name)).toEqual(['_atproto.example.solstone.me']);
    expect((await owner.action(restore)).error).toBe('attempt_expired');
    expect(await lookup()).toEqual({error:'taken'});
    expect((await owner.action({action:'availability',label:'sunshine'})).error).toBe('taken');
  });

  it('waits for active writes and confirms authoritative removal before discarding links',async()=>{
    const live=await activate('sunshine');
    zone.forceNextBatch({status:503,body:{success:false}});
    expect((await owner.action({action:'withdraw',attempt:live.attempt,confirm:true})).state).toBe('cleanup_pending');
    expect((await owner.action(live)).error).toBe('attempt_expired');
    const deletion={operation_id:'op',account_id:owner.accountId};
    await env.DB.prepare("INSERT INTO account_deletions(operation_id,account_id,phase,requested_at,cancellation_deadline_at) VALUES ('op',?,'purging',0,0)").bind(owner.accountId).run();
    expect((await owner.action(live)).error).toBe('deletion_in_progress');
    await env.DB.prepare('UPDATE pds_handles SET write_until=100').run();
    expect(await purgePdsHandles(env,deletion,90)).toBe(false);
    zone.forceNextBatch({status:503,body:{success:false}});
    expect(await purgePdsHandles(env,deletion,110)).toBe(false);
    expect(zone.getRecords()).toHaveLength(1);
    zone.afterBatchStep(step=>{ if (step==='deletes') throw new Error('reply lost'); });
    expect(await purgePdsHandles(env,deletion,120)).toBe(true);
    expect(zone.getRecords()).toHaveLength(0);
    expect(await env.DB.prepare('SELECT * FROM pds_handles').first()).toBeNull();
    expect(await env.DB.prepare('SELECT * FROM pds_handle_ledger').first()).toEqual({label:'sunshine'});
  });

  it('serializes overlapping DNS writers and never posts from a stale empty lookup',async()=>{
    const {attempt}=await owner.action({action:'reserve',confirm:true,label:'example'});
    const publish={action:'publish',attempt,did,proof:sign(attempt),confirm:true};
    let nested;
    zone.afterBatchStep(async step=>{
      if(step==='posts') nested=await owner.action(publish);
    });
    expect((await owner.action(publish)).state).toBe('update_required');
    expect(nested).toEqual({error:'dns_pending'});
    expect((await owner.action(publish)).state).toBe('update_required');
    expect(zone.getRecords()).toHaveLength(1);
  });

  it('requires a matching operator notice on the holder case for complaint withdrawal',async()=>{
    const {attempt}=await activate('example');
    env.SERVICES_AUTH_TOKEN='synthetic';
    env.SUPPORT_WORKER={fetch:async req=>{
      const id=req.url.split('/').at(-1);
      const ts='2026-12-11T00:00:00.000Z';
      const content='@example.solstone.me '+did+' '+attempt;
      return Response.json({ticket:{id,subject:'notice',status:'open',updated_at:ts},
        messages:[{content:id==='other'?'unrelated':content,author_kind:id==='owner'?'human':'operator',created_at:ts}]});
    }};
    const run=async ticket=>(await decidePdsReview(new Request('https://services.solstone.app/admin/pds/review',{
      method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({ticket,attempt,did,label:'example',decision:'withdraw'})}),env)).json();
    for(const ticket of ['other','owner']) expect(await run(ticket)).toEqual({error:'notice_required'});
    expect((await run('verified')).state).toBe('withdrawn');
    expect(zone.getRecords()).toHaveLength(0);
    expect((await owner.action({action:'availability',label:'example'})).error).toBe('taken');
  });

  it('delivers the seven-day operator alert without identifiers and retries until a request exists',async()=>{
    const day=86400000;
    const events=[];
    await activate('example');
    await env.DB.prepare(`INSERT INTO account_deletions(operation_id,account_id,phase,requested_at,cancellation_deadline_at,next_attempt_at)
      VALUES ('op',?,'purging',?,?,?)`).bind(owner.accountId,day,day,11*day).run();
    env.HUB_WEBHOOK_URL='https://hooks.example.test/security';
    const errors=vi.spyOn(console,'error').mockImplementation(()=>{});
    vi.stubGlobal('fetch',async (url,opts)=>{
      expect(url).toBe(env.HUB_WEBHOOK_URL);
      events.push(JSON.parse(opts.body));
      if(events.length===1)return new Response(null,{status:503});
      if(events.length===2)return Response.json({status:'ok',skipped:true});
      return Response.json({status:'ok',request_id:'synthetic'});
    });
    await runAccountDeletionCoordinator(env,8*day-1);
    expect(events).toHaveLength(0);
    for (let i=0;i<4;i++) await runAccountDeletionCoordinator(env,8*day+i);
    expect(errors).toHaveBeenCalledTimes(2);
    expect(events).toHaveLength(3);
    expect(events[0]).toEqual({type:'pds_dns_deletion_overdue',office:'vpe',tier:'T4',ts:expect.any(String)});
    await runAccountDeletionCoordinator(env,10*day);
    expect(events).toHaveLength(4);
  });

  it('retains the zone notice after a failed delivery and a successful purge on the same tick',async()=>{
    await activate('example');
    const now=Date.now(), day=86400000;
    await env.DB.prepare(`INSERT INTO account_deletions(operation_id,account_id,phase,requested_at,cancellation_deadline_at,next_attempt_at)
      VALUES ('op',?,'purging',?,?,?)`).bind(owner.accountId,now-7*day,now-day,now).run();
    const provider=globalThis.fetch;
    env.HUB_WEBHOOK_URL='https://hooks.example.test/security';
    let deliveries=0;
    vi.spyOn(console,'error').mockImplementation(()=>{});
    vi.stubGlobal('fetch',async(url,opts)=>{
      if (url!==env.HUB_WEBHOOK_URL) return provider(url,opts);
      return ++deliveries===1 ? new Response(null,{status:503}) : Response.json({status:'ok',request_id:'receipt'});
    });
    await runAccountDeletionCoordinator(env,now);
    expect(deliveries).toBe(1);
    expect(zone.getRecords()).toEqual([]);
    expect(await env.DB.prepare('SELECT * FROM pds_handles').first()).toBeNull();
    expect(await env.DB.prepare('SELECT * FROM pds_dns_notice').first()).toEqual({pending:1});
    await runAccountDeletionCoordinator(env,now+60000);
    expect(deliveries).toBe(2);
    expect(await env.DB.prepare('SELECT * FROM pds_dns_notice').first()).toBeNull();
  });

  it('preserves the original expiring hold until capacity allows a public write',async()=>{
    const hold={action:'reserve',confirm:true,label:'example'};
    const row=await owner.action(hold);
    env.SOLSTONE_ME_DNS_RECORD_CEILING='1';
    zone.addRecord({name:'other.solstone.me',type:'TXT',content:'unrelated'});
    const input={action:'publish',attempt:row.attempt,proof:sign(row.attempt),confirm:true,did};
    expect((await owner.action(input)).error).toBe('dns_capacity');
    expect(await owner.action(hold)).toEqual(row);
    expect(await env.DB.prepare('SELECT * FROM pds_handle_ledger').first()).toBeNull();
    await owner.action({action:'withdraw',attempt:row.attempt,confirm:true});
    expect((await owner.action(hold)).state).toBe('pending');
  });
  it('keeps an uncertain write through an empty closure read after the worker lease expires',async()=>{
    const {attempt}=await owner.action({action:'reserve',confirm:true,label:'example'});
    zone.forceNextBatch({status:503,body:{success:false}});
    const input={action:'publish',attempt,did,proof:sign(attempt),confirm:true};
    expect((await owner.action(input)).error).toBe('dns_pending');
    const deletion={operation_id:'op',account_id:owner.accountId};
    await env.DB.prepare("INSERT INTO account_deletions(operation_id,account_id,phase,requested_at,cancellation_deadline_at) VALUES ('op',?,'purging',0,0)").bind(owner.accountId).run();
    expect(await purgePdsHandles(env,deletion,Date.now()+90000)).toBe(false);
    zone.addRecord({name:'_atproto.example.solstone.me',type:'TXT',content:'"did='+did+'"',comment:'solstone-pds-v1',ttl:60});
    expect(await purgePdsHandles(env,deletion,Date.now()+100000)).toBe(true);
    expect(zone.getRecords()).toEqual([]);
    expect(await env.DB.prepare('SELECT * FROM pds_handles').first()).toBeNull();
  });

  it('retries a definitive refusal and eventually reconciles a lost request with no commit',async()=>{
    const {attempt}=await owner.action({action:'reserve',confirm:true,label:'example'});
    const input={action:'publish',attempt,did,proof:sign(attempt),confirm:true};
    zone.forceNextBatch({status:403,body:{success:false}});
    expect((await owner.action(input)).error).toBe('dns_unavailable');
    expect((await owner.action(input)).state).toBe('update_required');
    expect((await owner.action({...input,action:'withdraw'})).state).toBe('withdrawn');
    const next=await owner.action({action:'reserve',confirm:true,label:'sunshine'});
    zone.forceNextBatch({status:503,body:{success:false}});
    expect((await owner.action({...input,attempt:next.attempt,proof:sign(next.attempt)})).error).toBe('dns_pending');
    const deletion={operation_id:'op',account_id:owner.accountId};
    await env.DB.prepare("INSERT INTO account_deletions(operation_id,account_id,phase,requested_at,cancellation_deadline_at) VALUES ('op',?,'purging',0,0)").bind(owner.accountId).run();
    expect(await purgePdsHandles(env,deletion,Date.now()+14*60000)).toBe(false);
    expect(await purgePdsHandles(env,deletion,Date.now()+16*60000)).toBe(true);
    expect(await env.DB.prepare('SELECT * FROM pds_handles').first()).toBeNull();
    zone.addRecord({name:'_atproto.sunshine.solstone.me',type:'TXT',content:'"did='+did+'"',comment:'solstone-pds-v1',ttl:60});
    await runSolstoneMeOrphanDnsSweep(env);
    expect(zone.getRecords()).toEqual([]);
  });

  it('keeps a parked assignment if a pending rename completes a stale lookup',async()=>{
    const live=await activate('sunshine');
    const {attempt}=await owner.action({action:'reserve',confirm:true,label:'example'});
    const input={action:'publish',attempt,did,proof:sign(attempt),confirm:true};
    expect((await owner.action(input)).state).toBe('update_required');
    doc.alsoKnownAs=['at://example.solstone.me'];
    const delegate=globalThis.fetch;
    let reads=0, parked;
    vi.stubGlobal('fetch',async (url,opts)=>{
      const result=await delegate(url,opts);
      if (url==='https://plc.directory/'+did && ++reads===2) {
        doc.alsoKnownAs=['at://name.example.org'];
        answers=[{name:'_atproto.name.example.org',type:16,data:'"did='+did+'"'}];
        parked=await owner.action({...live,action:'park',handle:'name.example.org'});
      }
      return result;
    });
    const stale=await owner.action({...input,action:'verify'});
    expect(parked.state).toBe('parked');
    expect(stale.error).toBe('attempt_changed');
    expect(parked.cleanup_pending).toBe(false);
    expect(zone.getRecords()).toEqual([]);
    await runSolstoneMeOrphanDnsSweep(env);
    expect(zone.getRecords()).toEqual([]);
    expect((await owner.action({action:'status'})).handles).toMatchObject([{label:'sunshine',state:'parked'}]);
  });

  it('makes progress beyond a batch of unconfirmed removals',async()=>{
    for(let i=0;i<9;i++){
      const label='former'+i;
      await env.DB.prepare("INSERT INTO pds_handles(label,account_id,instance_id,attempt,policy_version,skeleton,state,did,write_pending) VALUES (?,?,'j',?,'1',?,'retiring',?,?)")
        .bind(label,owner.accountId,label,label,did,i<8?Date.now():0).run();
      await env.DB.prepare('INSERT INTO pds_handle_ledger(label) VALUES (?)').bind(label).run();
    }
    const outstanding=()=>env.DB.prepare("SELECT label FROM pds_handles WHERE label='former8'").first();
    await runSolstoneMeOrphanDnsSweep(env);
    expect(await outstanding()).toBeTruthy();
    await runSolstoneMeOrphanDnsSweep(env);
    expect(await outstanding()).toBeNull();
    const other=await journal('other@example.org');
    await env.DB.prepare("INSERT INTO account_deletions(operation_id,account_id,phase,requested_at,cancellation_deadline_at) VALUES ('op',?,'requested',0,0)").bind(owner.accountId).run();
    await env.DB.prepare("UPDATE pds_handles SET write_until=NULL").run();
    await env.DB.prepare("INSERT INTO pds_handles(label,account_id,instance_id,attempt,policy_version,skeleton,state,did) VALUES ('former8',?,'j','new','1','former8','retiring',?)")
      .bind(other.accountId,did).run();
    await runSolstoneMeOrphanDnsSweep(env);
    expect(await outstanding()).toBeNull();
  });

  it('requires an operator reply for denial and never grants a claim on appeal or after expiry',async()=>{
    env.PDS_TEST_LABELS+=',maria,rnaria';
    await owner.action({action:'reserve',label:'maria',confirm:true});
    const other=await journal('second@example.org');
    env.PDS_REVIEWS_ENABLED='true';
    env.SERVICES_AUTH_TOKEN='synthetic';
    const ts='2026-12-11T00:00:00.000Z';
    const messages=[];
    let tickets=0;
    env.SUPPORT_WORKER={fetch:async req=>{
      if(req.url.endsWith('/ack'))return new Response(null,{status:204});
      if(req.method==='GET') return Response.json({ticket:{id:'case1',subject:'request',status:'open',updated_at:ts},messages});
      return Response.json({id:'case'+(++tickets),created_at:ts,status:'open'},{status:201,headers:{'Idempotency-Replay':'false'}});
    }};
    const request={action:'review',label:'rnaria',confirm:true,explanation:'my name'};
    const row=await other.action(request);
    expect(row.ticket).toBe('case1');
    const decide=async (claim,decision)=>(await decidePdsReview(new Request('https://services.solstone.app/admin/pds/review',{
      method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({ticket:claim.ticket,attempt:claim.attempt,decision})}),env)).json();
    const content='@rnaria.solstone.me '+row.attempt;
    messages.push({author_kind:'human',content,created_at:ts});
    expect((await decide(row,'deny')).error).toBe('notice_required');
    messages.push({author_kind:'operator',content,created_at:ts});
    expect((await decide(row,'deny')).decision).toBe('deny');
    messages.push({author_kind:'human',content:'appeal',created_at:ts});
    expect((await decide(row,'approve')).error).toBe('attempt_changed');
    expect((await other.action({action:'status'})).handles).toEqual([]);
    const fresh=await other.action(request);
    expect(fresh.ticket).toBe('case2');
    await env.DB.prepare('UPDATE pds_handles SET expires_at=1 WHERE attempt=?').bind(fresh.attempt).run();
    expect((await decide(fresh,'approve')).error).toBe('attempt_changed');
    expect(zone.getRecords()).toEqual([]);
  });
});
