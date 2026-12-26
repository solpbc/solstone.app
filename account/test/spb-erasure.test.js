import { isoCBOR } from '@simplewebauthn/server/helpers';
import { env } from 'cloudflare:test';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { signBackupErasure } from '../src/spb-recovery-proof.js';
import worker from '../src/index.js';
import { base64UrlEncode } from '../src/crypto.js';
import { insertSpbMintAudit, reserveSpbMint, upsertSpbBinding } from '../src/db.js';
import { installS3FetchMock, makeTestEnv, resetDb, seedAccount, seedCredential, seedSession } from './helpers.js';

beforeEach(resetDb);
afterEach(() => vi.unstubAllGlobals());

it('accepts one recovery-key proof for one journal and keeps its delivery receipt across a retry', async () => {
  const service = makeTestEnv();
  const { accountId } = await seedAccount({ testEnv: service });
  const { cookie } = await seedSession(accountId, { testEnv: service });
  const selected = '11111111-1111-1111-1111-111111111111';
  const sibling = '22222222-2222-2222-2222-222222222222';
  for (const instanceId of [selected, sibling]) {
    await upsertSpbBinding(env.DB, { accountId, instanceId, tokenHash: instanceId, nowMs: Date.now() });
  }
  const pair = await crypto.subtle.generateKey('Ed25519', true, ['sign','verify']);
  const verifier = base64UrlEncode(new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey)));
  const keyId = 'a'.repeat(64);
  const keyPath = `users/${accountId}/${selected}/keys/${keyId}`;
  installS3FetchMock(service, { default: ({url,method}) => {
    expect(method).toBe('HEAD');
    expect(url.pathname).toBe('/' + service.R2_BUCKET + '/' + keyPath);
    return new Response(null, {status:200});
  } });
  await env.DB.prepare('UPDATE spb_bindings SET recovery_verifier=?,recovery_key_object=? WHERE account_id=? AND instance_id=?')
    .bind(verifier, keyId, accountId, selected).run();
  const now = Date.now();
  const expires = now + 60000;
  function mint(id, instanceId) {
    return reserveSpbMint(env.DB, { id, accountId, instanceId, scope: 'operated', writerHash: instanceId,
      reservedExpiresAt: expires, createdAt: now });
  }
  expect(await mint('before',selected)).toBe(true);
  const send = (step, data) => worker.fetch(new Request('https://services.solstone.app/services/backup/erase/' + step, {
    method:'POST', headers:{ Cookie:cookie, Origin:'https://services.solstone.app','Content-Type':'application/json' },
    body:JSON.stringify({instance_id:selected,...data}),
  }), service);
  const request = { method: 'recovery_key', ack_sole_copy: true };
  service.SPB_SWEEP_ENABLED = 'false';
  expect((await send('start', request)).status).toBe(503);
  service.SPB_SWEEP_ENABLED = 'true';
  const start = await send('start', request);
  expect(start.status).toBe(200);
  const { id, challenge } = await start.json();
  const signature = base64UrlEncode(new Uint8Array(await crypto.subtle.sign('Ed25519', pair.privateKey,
    new TextEncoder().encode(challenge))));
  expect((await send('finish',{id,signature})).status).toBe(202);
  expect((await send('finish',{id,signature})).status).toBe(200);
  expect(await (await send('status',{id})).json()).toMatchObject({id,verified_at:null});
  expect(await env.DB.prepare('SELECT safe_after FROM spb_erasures WHERE id=?').bind(id).first()).toEqual({safe_after:expires});
  expect(await mint('after',selected)).toBe(false);
  expect(await mint('unaffected',sibling)).toBe(true);
});

it('signs the native public-verifier vector from the displayed paper key', async () => {
  const paper = 'o123 4567 89ab cdef ghjk mnpq rstv wxyz '.repeat(2);
  expect(await signBackupErasure(paper, {
    account_id:'test-account', instance_id:'test-journal',challenge:'solstone/spb/erase/v1/fixture',
  })).toBe('3-cOLLmhaqNGDuHjLuvxXybr97OyXoZL3lrJXRbCJzHnJqo8Llcl6MG055ET9NoDPdMhECwXl8Kku1nsLyv1Ag');
});

it('reads full-width recovery characters and ignores separators without expanding other symbols', async () => {
  const challenge = {
    account_id: 'test-account', instance_id: 'test-journal', challenge: 'solstone/spb/erase/v1/fixture',
  };
  const wide = 'ＯＩ２３ ４５６７ ８９ａｂ ｃｄｅｆ ｇｈｊｋ ｍｎｐｑ ｒｓｔｖ ｗｘｙｚ';
  const ascii = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  expect(await signBackupErasure(wide + '-' + ascii, challenge))
    .toBe(await signBackupErasure(ascii.repeat(2), challenge));
  await expect(signBackupErasure(wide + ascii.slice(1) + '①', challenge)).rejects.toThrow('invalid_key');
});

it('accepts the owner’s verified earlier passkey and records its counter', async () => {
  const service = makeTestEnv();
  const { accountId } = await seedAccount({ testEnv: service });
  const { cookie } = await seedSession(accountId, { testEnv: service });
  const instance = '11111111-1111-1111-1111-111111111111';
  const started = Date.now() - 100;
  await upsertSpbBinding(env.DB, { accountId, instanceId: instance, tokenHash: 'writer', nowMs: started });
  const pair = await crypto.subtle.generateKey('Ed25519', true, ['sign', 'verify']);
  const raw = new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey));
  const publicKey = isoCBOR.encode(new Map([[1, 1], [3, -8], [-1, 6], [-2, raw]]));
  const credentialId = base64UrlEncode(crypto.getRandomValues(new Uint8Array(32)));
  await seedCredential({ accountId, credentialId, createdAt: started - 1, publicKey });
  await seedCredential({ accountId, credentialId: 'same', createdAt: started });
  await seedCredential({ accountId, credentialId: 'later', createdAt: started + 1 });
  const origin = 'https://services.solstone.app';
  function send(step, data) {
    return worker.fetch(new Request(origin + '/services/backup/erase/' + step, {
      method: 'POST',
      headers: { Cookie: cookie, Origin: origin, 'Content-Type': 'application/json' },
      body: JSON.stringify({ instance_id: instance, ...data }),
    }), service);
  }
  const start = await send('start', { method: 'passkey', ack_sole_copy: true });
  expect(start.status).toBe(200);
  const { id, options } = await start.json();
  expect(options.allowCredentials.map(key => key.id)).toEqual([credentialId]);
  const encode = new TextEncoder();
  const client = encode.encode(JSON.stringify({ type: 'webauthn.get', challenge: options.challenge, origin }));
  const auth = new Uint8Array(37);
  auth.set(new Uint8Array(await crypto.subtle.digest('SHA-256', encode.encode(options.rpId))));
  auth[32] = 0x05; // User presence and verification.
  auth[36] = 1;
  const clientHash = new Uint8Array(await crypto.subtle.digest('SHA-256', client));
  const signature = new Uint8Array(await crypto.subtle.sign('Ed25519', pair.privateKey, new Uint8Array([...auth, ...clientHash])));
  const assertion = {
    id: credentialId, rawId: credentialId, type: 'public-key', clientExtensionResults: {},
    response: { authenticatorData: base64UrlEncode(auth), clientDataJSON: base64UrlEncode(client), signature: base64UrlEncode(signature) },
  };
  expect((await send('finish', { id, assertion })).status).toBe(202);
  expect(await env.DB.prepare('SELECT counter FROM passkey_credentials WHERE credential_id=?').bind(credentialId).first('counter')).toBe(1);
});

it('reports the last observed use of each writer without counting a restore or an earlier connection', async () => {
  const service = makeTestEnv();
  const { accountId } = await seedAccount({ testEnv: service });
  const { cookie } = await seedSession(accountId, { testEnv: service });
  const instanceId = '11111111-1111-1111-1111-111111111111';
  const start = Date.now() - 10000;
  await upsertSpbBinding(env.DB, { accountId, instanceId, tokenHash: 'writer', nowMs: start });
  async function options() {
    const result = await worker.fetch(new Request('https://services.solstone.app/services/backup/erase/options', {
      headers: { Cookie: cookie },
    }), service);
    expect(result.status).toBe(200);
    return (await result.json()).backups[0];
  }
  expect((await options()).last_seen_at).toBeNull();
  for (const [offset, scope, outcome] of [[-1, 'operated', 'minted'], [1, 'backup', 'minted'],
    [2, 'maintenance', 'minted'], [3, 'restore', 'minted'], [4, 'backup', 'refused_entitlement']]) {
    await insertSpbMintAudit(env.DB, { accountId, instanceId, prefix: null, scope, ttl: 60, outcome, ts: start + offset });
  }
  expect(await options()).toMatchObject({ instance_id: instanceId, first_enrolled_at: start, last_seen_at: start + 2 });
});
