import { isoCBOR } from '@simplewebauthn/server/helpers';
import { env as workerEnv } from 'cloudflare:test';
import { expect } from 'vitest';
import { base64UrlEncode } from '../src/crypto.js';
import worker from '../src/index.js';
import { seedCredential } from './helpers.js';

const ORIGIN = 'https://services.solstone.app';

// A passkey that can really sign, so the portal's own checks run on it.
export async function seedSigningPasskey(accountId, { createdAt, lastUsedAt }) {
  const pair = await crypto.subtle.generateKey('Ed25519', true, ['sign', 'verify']);
  const raw = new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey));
  const id = base64UrlEncode(crypto.getRandomValues(new Uint8Array(32)));
  const userHandle = base64UrlEncode(crypto.getRandomValues(new Uint8Array(16)));
  const publicKey = isoCBOR.encode(new Map([[1, 1], [3, -8], [-1, 6], [-2, raw]]));
  await seedCredential({ accountId, credentialId: id, createdAt, publicKey, userHandle });
  await workerEnv.DB.prepare('UPDATE passkey_credentials SET last_used_at=? WHERE credential_id=?')
    .bind(lastUsedAt, id).run();
  let counter = 0;
  async function sign({ challenge, rpId }) {
    counter += 1;
    const encode = new TextEncoder();
    const client = encode.encode(JSON.stringify({ type: 'webauthn.get', challenge, origin: ORIGIN }));
    const auth = new Uint8Array(37);
    auth.set(new Uint8Array(await crypto.subtle.digest('SHA-256', encode.encode(rpId))));
    auth[32] = 0x05;
    auth[36] = counter;
    const clientHash = new Uint8Array(await crypto.subtle.digest('SHA-256', client));
    const signature = new Uint8Array(await crypto.subtle.sign('Ed25519', pair.privateKey, new Uint8Array([...auth, ...clientHash])));
    return {
      id, rawId: id, type: 'public-key', clientExtensionResults: {},
      response: {
        authenticatorData: base64UrlEncode(auth), clientDataJSON: base64UrlEncode(client),
        signature: base64UrlEncode(signature), userHandle,
      },
    };
  }
  async function signIn(env) {
    const started = await postJson({ env }, '/passkey/auth/start', {});
    const { options } = await started.json();
    const finished = await postJson({ env }, '/passkey/auth/finish', { response: await sign(options) });
    expect(finished.status).toBe(200);
  }
  return { id, sign, signIn };
}

export function postJson({ env, session }, path, body) {
  return worker.fetch(new Request(ORIGIN + path, {
    method: 'POST',
    headers: {
      Origin: ORIGIN, 'Content-Type': 'application/json', 'CF-Connecting-IP': '203.0.113.9',
      ...(session ? { Cookie: session.cookie } : {}),
    },
    body: JSON.stringify(body),
  }), env);
}
