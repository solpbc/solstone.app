import { ownerDeletionPlan } from '../src/owner-data-inventory.js';
import { collectOwnerLocalExport } from '../src/owner-export-local.js';
import { beforeEach, afterEach, describe, expect, it, vi } from 'vitest';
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
function sign(attempt, now = Math.floor(Date.now()/1000)) {
  const msg = encode({ alg:'ES256K' }) + '.' + encode({ iss: did, iat: now, exp: now+60,
    aud:'did:web:services.solstone.app:pds:' + attempt, lxm:'app.solstone.pds.claim' });
  return msg + '.' + base64UrlEncode(secp256k1.sign(new TextEncoder().encode(msg), key, { prehash: true }));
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
    const agent = await owner.bridge('mcp',owner.hostname);
    expect(agent.hostname).not.toBe(owner.hostname);
    expect(decodeJwt(agent.token).purpose).toBeUndefined();
    expect((await owner.bridge('pds',owner.hostname,{cnf_jkt:undefined})).error).toBe('invalid_token');
    expect((await owner.bridge('pds',owner.hostname,{scope:'mcp.bridge.register'})).error).toBe('invalid_token');
    expect((await owner.bridge('pds',agent.hostname)).error).toBe('address_confirmation_required');
    const pds = await owner.bridge('pds',owner.hostname);
    expect(pds.hostname).toBe(owner.hostname);
    expect(decodeJwt(pds.token).purpose).toBe('pds');
    await runSolstoneMeOrphanDnsSweep(env);
    for (const host of [agent.hostname,pds.hostname]) expect(zone.getRecords(host).map(r=>r.type).sort()).toEqual(['A','CAA']);
    env.PDS_ENABLED='false';
    expect((await owner.bridge('pds',owner.hostname)).error).toBe('pds_disabled');
    expect((await owner.bridge('mcp',owner.hostname)).hostname).toBe(agent.hostname);
  });
  it('serializes competing and generated names, expires a pending attempt, and rejects unapproved labels',async()=>{
    const other = await journal('b@example.org');
    expect((await owner.action({action:'reserve',label:'bridge'})).error).toBe('reserved');
    expect((await owner.action({action:'reserve',label:'new'})).error).toBe('policy_declined');
    const attempts = await Promise.all([owner.action({action:'reserve',label:'AAAAAAAA'}),other.action({action:'reserve',label:'aaaaaaaa'})]);
    expect(attempts.filter(r=>r.error==='taken')).toHaveLength(1);
    let counter=0;
    const label = await allocateMcpBridgeLabel(env.DB,{accountId:other.accountId,instanceId:'another',nowMs:Date.now()},
      ()=>new Uint8Array(5).fill(counter++));
    expect(label).not.toBe('aaaaaaaa');
    await env.DB.prepare('UPDATE pds_handles SET expires_at=1').run();
    const fresh = await owner.action({action:'reserve',label:'aaaaaaaa'});
    expect(fresh.attempt).toBeTruthy();
    expect(fresh.attempt).not.toBe(attempts.find(r=>r.attempt).attempt);
  });
  it('rejects stale or unrelated proofs, recovers publishing, checks both directions and retires on closure',async()=>{
    const {attempt} = await owner.action({action:'reserve',label:'Sunshine'});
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
    expect((await next.action({action:'reserve',label:'sunshine'})).error).toBe('taken');
  });
});
