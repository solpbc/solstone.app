import { env as workerEnv } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { base64UrlDecode, base64UrlEncode } from '../src/crypto.js';
import worker from '../src/index.js';
import { runRetention } from '../src/retention.js';
import {
  hashSplReachAbuseKey,
  SPL_REACH_DEFAULT_ALLOW_BYTES,
  SPL_REACH_DEFAULT_ALLOW_CONNS,
  SPL_REACH_DEFAULT_TTL_SECONDS,
  SPL_REACH_MAX_ABUSE_TTL_SECONDS,
} from '../src/spl-reach-issuer.js';
import { fetchWithCtx, makeFakeRateLimit, makeTestEnv, resetDb } from './helpers.js';
import { installJwksStub, mintToken } from './jwks-helper.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';

const encoder = new TextEncoder();
const decoder = new TextDecoder();
const UUID_V7_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

async function makeEd25519Key(kid) {
  const kp = await crypto.subtle.generateKey({ name: 'Ed25519' }, true, ['sign', 'verify']);
  const rawPriv = await crypto.subtle.exportKey('jwk', kp.privateKey);
  const rawPub = await crypto.subtle.exportKey('jwk', kp.publicKey);
  return {
    kid,
    privateKey: kp.privateKey,
    publicKey: kp.publicKey,
    privateJwk: { kty: 'OKP', crv: 'Ed25519', alg: 'EdDSA', use: 'sig', kid, x: rawPriv.x, d: rawPriv.d },
    publicJwk: { kty: 'OKP', crv: 'Ed25519', alg: 'EdDSA', use: 'sig', kid, x: rawPub.x },
  };
}

function spkiPemToDer(pem) {
  const b64 = pem
    .replace('-----BEGIN PUBLIC KEY-----\n', '')
    .replace('\n-----END PUBLIC KEY-----', '')
    .replace(/\n/g, '');
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i += 1) out[i] = bin.charCodeAt(i);
  return out;
}

async function independentCaFp(pem) {
  const der = spkiPemToDer(pem);
  const digest = await crypto.subtle.digest('SHA-256', der);
  const hex = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('');
  return `sha256:${hex}`;
}

async function signRawEd25519Jwt(privateKey, header, claims) {
  const signingInput = `${base64UrlEncode(encoder.encode(JSON.stringify(header)))}.${base64UrlEncode(encoder.encode(JSON.stringify(claims)))}`;
  const sig = await crypto.subtle.sign('Ed25519', privateKey, encoder.encode(signingInput));
  return `${signingInput}.${base64UrlEncode(new Uint8Array(sig))}`;
}

async function verifyJwtAgainstJwks(jwt, jwksKeys) {
  const parts = jwt.split('.');
  expect(parts).toHaveLength(3);
  const header = JSON.parse(decoder.decode(base64UrlDecode(parts[0])));
  const claims = JSON.parse(decoder.decode(base64UrlDecode(parts[1])));
  const entry = jwksKeys.find((k) => k.kid === header.kid);
  expect(entry).toBeDefined();
  expect(header.alg).toBe(entry.alg);
  const pubKey = await crypto.subtle.importKey(
    'jwk',
    { kty: entry.kty, crv: entry.crv, x: entry.x },
    { name: 'Ed25519' },
    false,
    ['verify']
  );
  const ok = await crypto.subtle.verify(
    'Ed25519',
    pubKey,
    base64UrlDecode(parts[2]),
    encoder.encode(`${parts[0]}.${parts[1]}`)
  );
  expect(ok).toBe(true);
  return { header, claims };
}

async function callWorker(request, testEnv) {
  const { response } = await fetchWithCtx(worker, request, testEnv);
  return response;
}

async function issueCall(testEnv, body, { rawBody, headers = {} } = {}) {
  const init = {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...headers },
  };
  if (rawBody !== undefined) {
    init.body = rawBody;
  } else if (body !== undefined) {
    init.body = JSON.stringify(body);
  }
  return callWorker(new Request('https://services.solstone.app/reach/spl/credential', init), testEnv);
}

async function makeSignedRequest(home, overrides = {}) {
  const assertion = await mintHomeReachAssertion({
    instanceId: home.instanceId,
    privateKey: home.privateKey,
    header: overrides.header || {},
    claims: {
      scope: 'spl.credential',
      jti: crypto.randomUUID(),
      ...(overrides.claims || {}),
    },
    signingKey: overrides.signingKey,
  });
  const payload = {
    instance_id: overrides.instance_id ?? home.instanceId,
    ca_pubkey: overrides.ca_pubkey ?? home.publicKeyPem,
    assertion: overrides.assertion ?? assertion,
  };
  if ('prior' in overrides) payload.prior = overrides.prior;
  return payload;
}

function captureConsole() {
  const entries = [];
  const spies = ['log', 'info', 'warn', 'error'].map((level) =>
    vi.spyOn(console, level).mockImplementation((...args) => {
      entries.push({ level, args });
    })
  );
  return {
    entries,
    text() {
      return entries
        .map((e) => e.args.map((a) => (typeof a === 'string' ? a : JSON.stringify(a))).join(' '))
        .join('\n');
    },
    restore() {
      for (const spy of spies) spy.mockRestore();
    },
  };
}

describe('POST /reach/spl/credential (accountless private network issuer)', () => {
  let primaryKey;
  let retiredKey;

  beforeEach(async () => {
    await resetDb();
    await installJwksStub();
    primaryKey = await makeEd25519Key('spl-reach-test-current');
    retiredKey = await makeEd25519Key('spl-reach-test-retired');
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  function issuerEnv(overrides = {}) {
    return makeTestEnv({
      SPL_REACH_SIGNING_JWK: JSON.stringify(primaryKey.privateJwk),
      SPL_REACH_ISSUE_LIMIT: makeFakeRateLimit(4),
      ...overrides,
    });
  }

  describe('I1: valid issue, renewal, and pause-off prior handling', () => {
    it('mints an Ed25519 24h credential with exact header/claims, fresh UUIDv7 jti, and zero console logs', async () => {
      const home = await generateReachKeyPair();
      const testEnv = issuerEnv();
      const logs = captureConsole();

      const req1 = await makeSignedRequest(home);
      const res1 = await issueCall(testEnv, req1);
      expect(res1.status).toBe(200);
      expect(res1.headers.get('Cache-Control')).toBe('no-store');
      expect(res1.headers.get('Pragma')).toBe('no-cache');

      const body1 = await res1.json();
      expect(Object.keys(body1).sort()).toEqual(['credential', 'expires_at']);

      const { header, claims } = await verifyJwtAgainstJwks(body1.credential, [primaryKey.publicJwk]);
      expect(Object.keys(header).sort()).toEqual(['alg', 'kid', 'typ']);
      expect(header).toEqual({
        alg: 'EdDSA',
        typ: 'spl-reach+jwt',
        kid: primaryKey.kid,
      });

      expect(Object.keys(claims).sort()).toEqual([
        'allow',
        'aud',
        'ca_fp',
        'exp',
        'iat',
        'instance_id',
        'iss',
        'jti',
        'scope',
        'sub',
      ]);
      expect(claims.iss).toBe('services.solstone.app');
      expect(claims.sub).toBe(`home:${home.instanceId}`);
      expect(claims.aud).toBe('link.solstone.app');
      expect(claims.scope).toBe('session.listen');
      expect(claims.instance_id).toBe(home.instanceId);
      expect(claims.ca_fp).toBe(await independentCaFp(home.publicKeyPem));
      expect(claims.exp - claims.iat).toBe(SPL_REACH_DEFAULT_TTL_SECONDS);
      expect(body1.expires_at).toBe(new Date(claims.exp * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z'));
      expect(claims.jti).toMatch(UUID_V7_RE);
      expect(claims.allow).toEqual({
        v: 1,
        conns: SPL_REACH_DEFAULT_ALLOW_CONNS,
        bytes: SPL_REACH_DEFAULT_ALLOW_BYTES,
      });

      // Repeat call returns a fresh jti.
      const res2 = await issueCall(testEnv, await makeSignedRequest(home));
      expect(res2.status).toBe(200);
      const body2 = await res2.json();
      const verified2 = await verifyJwtAgainstJwks(body2.credential, [primaryKey.publicJwk]);
      expect(verified2.claims.jti).toMatch(UUID_V7_RE);
      expect(verified2.claims.jti).not.toBe(claims.jti);

      // Normal issuance writes zero console lines (Logpush isolation).
      expect(logs.entries).toEqual([]);
      logs.restore();
    });

    it('accepts prior: null and ignores stale/retired prior when pause is off', async () => {
      const home = await generateReachKeyPair();
      const testEnv = issuerEnv();

      const nullRes = await issueCall(testEnv, await makeSignedRequest(home, { prior: null }));
      expect(nullRes.status).toBe(200);

      const ancientPrior = await signRawEd25519Jwt(
        retiredKey.privateKey,
        { alg: 'EdDSA', typ: 'spl-reach+jwt', kid: retiredKey.kid },
        {
          iss: 'services.solstone.app',
          sub: `home:${home.instanceId}`,
          aud: 'link.solstone.app',
          scope: 'session.listen',
          instance_id: home.instanceId,
          ca_fp: await independentCaFp(home.publicKeyPem),
          iat: 1_600_000_000,
          exp: 1_600_086_400,
          jti: '01800000-0000-7000-8000-000000000001',
          allow: { v: 1, conns: 16, bytes: 10_737_418_240 },
        }
      );
      const staleRes = await issueCall(testEnv, await makeSignedRequest(home, { prior: ancientPrior }));
      expect(staleRes.status).toBe(200);
    });
  });

  describe('I2 & I3: proof, body size/UTF-8, and fail-closed config rejection', () => {
    it('rejects mismatched jid, wrong scope/typ/aud/iss, expired/future/long-lived assertions, missing jti, and bad signatures with 401', async () => {
      const home = await generateReachKeyPair();
      const other = await generateReachKeyPair();
      const testEnv = issuerEnv({ SPL_REACH_ISSUE_LIMIT: makeFakeRateLimit(100) });
      const now = Math.floor(Date.now() / 1000);

      const invalidCases = [
        { name: 'mismatched instance_id vs ca_pubkey', overrides: { instance_id: other.instanceId } },
        { name: 'wrong scope services.enable', overrides: { claims: { scope: 'services.enable' } } },
        { name: 'wrong scope push.relay.enroll', overrides: { claims: { scope: 'push.relay.enroll' } } },
        { name: 'wrong typ home-enroll', overrides: { header: { typ: 'home-enroll' } } },
        { name: 'wrong aud', overrides: { claims: { aud: 'spl-relay' } } },
        { name: 'wrong iss', overrides: { claims: { iss: `home:${other.instanceId}` } } },
        { name: 'lifetime > 300s', overrides: { claims: { iat: now, exp: now + 301 } } },
        { name: 'iat > now + 60', overrides: { claims: { iat: now + 61, exp: now + 180 } } },
        { name: 'expired exp', overrides: { claims: { iat: now - 200, exp: now - 1 } } },
        { name: 'non-integer iat', overrides: { claims: { iat: now + 0.5, exp: now + 100 } } },
        { name: 'non-integer exp', overrides: { claims: { iat: now, exp: now + 100.5 } } },
        { name: 'missing jti', overrides: { claims: { jti: undefined } } },
        { name: 'blank jti', overrides: { claims: { jti: '   ' } } },
        { name: 'oversize jti', overrides: { claims: { jti: 'a'.repeat(129) } } },
        { name: 'wrong signing key', overrides: { signingKey: other.privateKey } },
      ];

      for (const tc of invalidCases) {
        const res = await issueCall(testEnv, await makeSignedRequest(home, tc.overrides));
        expect(res.status, tc.name).toBe(401);
        expect(await res.json(), tc.name).toEqual({ error: 'invalid_token' });
      }
    });

    it('rejects empty, malformed, invalid UTF-8, invalid PEM, non-string prior, and >16 KiB streamed bodies with 400 while allowing exact 16384 bytes', async () => {
      const home = await generateReachKeyPair();
      const testEnv = issuerEnv({ SPL_REACH_ISSUE_LIMIT: makeFakeRateLimit(100) });

      expect((await issueCall(testEnv, undefined)).status).toBe(400);
      expect((await issueCall(testEnv, undefined, { rawBody: '' })).status).toBe(400);
      expect((await issueCall(testEnv, undefined, { rawBody: 'not json' })).status).toBe(400);
      expect((await issueCall(testEnv, [])).status).toBe(400);
      expect((await issueCall(testEnv, await makeSignedRequest(home, { ca_pubkey: 'not-a-pem' }))).status).toBe(400);
      expect((await issueCall(testEnv, await makeSignedRequest(home, { prior: 123 }))).status).toBe(400);
      expect((await issueCall(testEnv, await makeSignedRequest(home, { prior: {} }))).status).toBe(400);

      // Invalid UTF-8 bytes must fail 400 (fatal decoder).
      const badUtf8 = new Uint8Array([0x7b, 0xff, 0xfe, 0x7d]);
      expect((await issueCall(testEnv, undefined, { rawBody: badUtf8 })).status).toBe(400);

      // Exact 16384-byte valid JSON body passes; 16385-byte body fails 400 even with spoofed Content-Length.
      const baseJson = JSON.stringify(await makeSignedRequest(home));
      const padExact = ' '.repeat(16_384 - encoder.encode(baseJson).byteLength);
      const exactBody = encoder.encode(`${baseJson}${padExact}`);
      expect(exactBody.byteLength).toBe(16_384);
      expect((await issueCall(testEnv, undefined, { rawBody: exactBody })).status).toBe(200);

      const overBody = encoder.encode(`${baseJson}${padExact} `);
      expect(overBody.byteLength).toBe(16_385);
      const stream = new ReadableStream({
        start(controller) {
          controller.enqueue(overBody.slice(0, 8000));
          controller.enqueue(overBody.slice(8000));
          controller.close();
        },
      });
      const overRes = await callWorker(
        new Request('https://services.solstone.app/reach/spl/credential', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', 'Content-Length': '100' },
          body: stream,
        }),
        testEnv
      );
      expect(overRes.status).toBe(400);
      expect(await overRes.json()).toEqual({ error: 'invalid_input' });
    });

    it('fails closed 503 JSON + Retry-After on dark/unprovisioned keys, missing HMAC_PEPPER, or invalid config/PRIOR_JWKS', async () => {
      const home = await generateReachKeyPair();
      const payload = await makeSignedRequest(home);

      const badConfigs = [
        { name: 'unset signing key (dark mode)', overrides: { SPL_REACH_SIGNING_JWK: undefined } },
        { name: 'malformed signing key', overrides: { SPL_REACH_SIGNING_JWK: '{bad' } },
        { name: 'unset HMAC_PEPPER', overrides: { HMAC_PEPPER: '' } },
        { name: 'whitespace audience', overrides: { SPL_REACH_AUDIENCE: 'bad aud' } },
        { name: 'ttl < 3600', overrides: { SPL_REACH_TTL_SECONDS: '3599' } },
        { name: 'ttl > 86400', overrides: { SPL_REACH_TTL_SECONDS: '86401' } },
        { name: 'non-integer ttl', overrides: { SPL_REACH_TTL_SECONDS: '86400foo' } },
        { name: 'conns 0', overrides: { SPL_REACH_ALLOW_CONNS: '0' } },
        { name: 'conns 65', overrides: { SPL_REACH_ALLOW_CONNS: '65' } },
        { name: 'non-integer conns', overrides: { SPL_REACH_ALLOW_CONNS: '16x' } },
        { name: 'bytes 0', overrides: { SPL_REACH_ALLOW_BYTES: '0' } },
        { name: 'bytes > 1e13', overrides: { SPL_REACH_ALLOW_BYTES: '10000000000001' } },
        { name: 'malformed PRIOR_JWKS', overrides: { SPL_REACH_PRIOR_JWKS: '{' } },
        { name: 'PRIOR_JWKS with private d', overrides: { SPL_REACH_PRIOR_JWKS: JSON.stringify({ keys: [retiredKey.privateJwk] }) } },
        { name: 'PRIOR_JWKS missing kid', overrides: { SPL_REACH_PRIOR_JWKS: JSON.stringify({ keys: [{ ...retiredKey.publicJwk, kid: '' }] }) } },
        { name: 'PRIOR_JWKS wrong alg', overrides: { SPL_REACH_PRIOR_JWKS: JSON.stringify({ keys: [{ ...retiredKey.publicJwk, alg: 'HS256' }] }) } },
        { name: 'PRIOR_JWKS duplicate kid', overrides: { SPL_REACH_PRIOR_JWKS: JSON.stringify({ keys: [retiredKey.publicJwk, retiredKey.publicJwk] }) } },
        { name: 'PRIOR_JWKS colliding with signing kid', overrides: { SPL_REACH_PRIOR_JWKS: JSON.stringify({ keys: [{ ...retiredKey.publicJwk, kid: primaryKey.kid }] }) } },
        { name: 'PRIOR_JWKS same kid and same x still collides', overrides: { SPL_REACH_PRIOR_JWKS: JSON.stringify({ keys: [primaryKey.publicJwk] }) } },
      ];

      for (const tc of badConfigs) {
        const envForCase = tc.overrides.HMAC_PEPPER === ''
          ? { ...issuerEnv(), HMAC_PEPPER: '' }
          : issuerEnv(tc.overrides);
        const res = await issueCall(envForCase, payload);
        expect(res.status, tc.name).toBe(503);
        expect(res.headers.get('Content-Type'), tc.name).toContain('application/json');
        expect(res.headers.get('Retry-After'), tc.name).toBe('60');
        expect(await res.json(), tc.name).toEqual({ error: 'issuer_unavailable' });
      }

      // Whitespace-only SPL_REACH_PRIOR_JWKS is treated as unset.
      const wsRes = await issueCall(issuerEnv({ SPL_REACH_PRIOR_JWKS: '   ' }), payload);
      expect(wsRes.status).toBe(200);
    });
  });

  describe('I4: per-home burst rate limit and wrangler.toml check', () => {
    it('allows 4 per 60s per proven home, returns 429 + Retry-After: 60 on 5th without D1 reads, isolates jids, and ignores bad proofs', async () => {
      const homeA = await generateReachKeyPair();
      const homeB = await generateReachKeyPair();
      const sqlLog = [];
      const trackingDb = {
        prepare(sql) {
          sqlLog.push(sql);
          return workerEnv.DB.prepare(sql);
        },
      };
      const limiter = makeFakeRateLimit(4);
      const testEnv = issuerEnv({ DB: trackingDb, SPL_REACH_ISSUE_LIMIT: limiter });

      // Bad assertions must not touch the limiter.
      for (let i = 0; i < 6; i += 1) {
        const bad = await issueCall(testEnv, await makeSignedRequest(homeA, { signingKey: homeB.privateKey }));
        expect(bad.status).toBe(401);
      }
      expect(limiter.calls).toEqual([]);

      // 4 valid issuances succeed, zero D1 writes.
      for (let i = 0; i < 4; i += 1) {
        const ok = await issueCall(testEnv, await makeSignedRequest(homeA));
        expect(ok.status).toBe(200);
      }
      expect(sqlLog).toHaveLength(4);
      expect(sqlLog.every((s) => /^\s*SELECT\b/i.test(s) && s.includes('spl_reach_abuse_flags'))).toBe(true);

      // 5th issuance gets 429 + Retry-After: 60 with ZERO additional D1 reads.
      const beforeDenied = sqlLog.length;
      const denied = await issueCall(testEnv, await makeSignedRequest(homeA));
      expect(denied.status).toBe(429);
      expect(denied.headers.get('Retry-After')).toBe('60');
      expect(await denied.json()).toEqual({ error: 'rate_limited' });
      expect(sqlLog.length).toBe(beforeDenied);

      // Another home is unaffected.
      const otherOk = await issueCall(testEnv, await makeSignedRequest(homeB));
      expect(otherOk.status).toBe(200);
    });

    it('fails closed 503 + Retry-After: 60 when SPL_REACH_ISSUE_LIMIT is missing or throws', async () => {
      const home = await generateReachKeyPair();
      const missingRes = await issueCall(issuerEnv({ SPL_REACH_ISSUE_LIMIT: undefined }), await makeSignedRequest(home));
      expect(missingRes.status).toBe(503);
      expect(missingRes.headers.get('Retry-After')).toBe('60');

      const throwRes = await issueCall(
        issuerEnv({ SPL_REACH_ISSUE_LIMIT: { limit: async () => { throw new Error('rl down'); } } }),
        await makeSignedRequest(home)
      );
      expect(throwRes.status).toBe(503);
      expect(throwRes.headers.get('Retry-After')).toBe('60');
    });
  });

  describe('I5 & I5b: new-home pause, 30-day prior grace across rotation, and algorithm pinning', () => {
    it('enforces pause, 30d boundary, key rotation grace, compromise exclusion, algorithm confusion rejection, and abuse-flag precedence', async () => {
      vi.useFakeTimers();
      const baseMs = 1_800_000_000_000;
      vi.setSystemTime(baseMs);
      const nowSec = Math.floor(baseMs / 1000);

      const home = await generateReachKeyPair();
      const other = await generateReachKeyPair();
      const caFp = await independentCaFp(home.publicKeyPem);
      const otherCaFp = await independentCaFp(other.publicKeyPem);

      const pausedEnv = issuerEnv({
        SPL_NEW_HOMES_PAUSED: 'true',
        SPL_REACH_PRIOR_JWKS: JSON.stringify({ keys: [retiredKey.publicJwk] }),
        SPL_REACH_ISSUE_LIMIT: makeFakeRateLimit(100),
      });

      const makePrior = (keyObj, claimOverrides = {}, headerOverrides = {}) => signRawEd25519Jwt(
        keyObj.privateKey,
        { alg: 'EdDSA', typ: 'spl-reach+jwt', kid: keyObj.kid, ...headerOverrides },
        {
          iss: 'services.solstone.app',
          sub: `home:${home.instanceId}`,
          aud: 'link.solstone.app',
          scope: 'session.listen',
          instance_id: home.instanceId,
          ca_fp: caFp,
          iat: nowSec - 3600,
          exp: nowSec + 82_800,
          jti: '018f0000-0000-7000-8000-000000000001',
          allow: { v: 1, conns: 16, bytes: 10_737_418_240 },
          ...claimOverrides,
        }
      );

      const logs = captureConsole();

      // Valid unexpired, 29d expired, exact 30d-1s expired, and retired-key 3d expired all succeed.
      const goodPriors = [
        await makePrior(primaryKey),
        await makePrior(primaryKey, { iat: nowSec - 30 * 86400, exp: nowSec - 29 * 86400 }),
        await makePrior(primaryKey, { iat: nowSec - 31 * 86400 + 1, exp: nowSec - (30 * 86400 - 1) }),
        await makePrior(retiredKey, { iat: nowSec - 4 * 86400, exp: nowSec - 3 * 86400 }),
      ];
      for (const prior of goodPriors) {
        const res = await issueCall(pausedEnv, await makeSignedRequest(home, { prior }));
        expect(res.status).toBe(200);
      }

      // Alg-confusion fixtures targeting active kid.
      const noneHeader = base64UrlEncode(encoder.encode(JSON.stringify({ alg: 'none', typ: 'spl-reach+jwt', kid: primaryKey.kid })));
      const rawPayload = base64UrlEncode(encoder.encode(JSON.stringify({
        iss: 'services.solstone.app',
        sub: `home:${home.instanceId}`,
        aud: 'link.solstone.app',
        scope: 'session.listen',
        instance_id: home.instanceId,
        ca_fp: caFp,
        iat: nowSec - 10,
        exp: nowSec + 86_390,
      })));
      const algNonePrior = `${noneHeader}.${rawPayload}.`;
      const hsHeader = base64UrlEncode(encoder.encode(JSON.stringify({ alg: 'HS256', typ: 'spl-reach+jwt', kid: primaryKey.kid })));
      const hmacKey = await crypto.subtle.importKey('raw', base64UrlDecode(primaryKey.publicJwk.x), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
      const hsSig = base64UrlEncode(new Uint8Array(await crypto.subtle.sign('HMAC', hmacKey, encoder.encode(`${hsHeader}.${rawPayload}`))));
      const algHs256Prior = `${hsHeader}.${rawPayload}.${hsSig}`;
      const protoHeader = base64UrlEncode(encoder.encode(JSON.stringify({ typ: 'spl-reach+jwt', kid: 'constructor' })));
      const protoPrior = `${protoHeader}.${rawPayload}.${base64UrlEncode(new Uint8Array(64))}`;

      const rejectedPriors = [
        undefined,
        null,
        '',
        'not-a-jwt',
        await makePrior(primaryKey, { iat: nowSec - 31 * 86400, exp: nowSec - 30 * 86400 }), // exact 30d boundary
        await makePrior(primaryKey, { iat: nowSec - 32 * 86400, exp: nowSec - 31 * 86400 }), // 31d expired
        await makePrior(primaryKey, {}, { typ: 'JWT' }),
        await makePrior(primaryKey, { iss: 'link.solstone.app' }),
        await makePrior(primaryKey, { aud: 'other.relay' }),
        await makePrior(primaryKey, { instance_id: other.instanceId, sub: `home:${other.instanceId}` }),
        await makePrior(primaryKey, { ca_fp: otherCaFp }),
        algNonePrior,
        algHs256Prior,
        protoPrior,
      ];
      for (const prior of rejectedPriors) {
        const res = await issueCall(pausedEnv, await makeSignedRequest(home, { prior }));
        expect(res.status).toBe(503);
        expect(res.headers.get('Retry-After')).toBe('300');
        expect(await res.json()).toEqual({ error: 'new_homes_paused' });
      }
      expect(logs.entries.filter((e) => e.level === 'error')).toEqual([]);
      logs.restore();

      // I5b compromise exclusion: removing retiredKey from SPL_REACH_PRIOR_JWKS immediately rejects its prior.
      const compromisedEnv = issuerEnv({
        SPL_NEW_HOMES_PAUSED: 'true',
        SPL_REACH_PRIOR_JWKS: undefined,
        SPL_REACH_ISSUE_LIMIT: makeFakeRateLimit(100),
      });
      const retiredPrior = await makePrior(retiredKey, { iat: nowSec - 4 * 86400, exp: nowSec - 3 * 86400 });
      const compRes = await issueCall(compromisedEnv, await makeSignedRequest(home, { prior: retiredPrior }));
      expect(compRes.status).toBe(503);
      expect(compRes.headers.get('Retry-After')).toBe('300');

      // Active refuse abuse flag takes precedence over valid prior during pause -> 403.
      const token = await mintToken();
      const putRes = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${home.instanceId}`, {
          method: 'PUT',
          headers: { 'Cf-Access-Jwt-Assertion': token, 'Content-Type': 'application/json' },
          body: JSON.stringify({ action: 'refuse', ttl_seconds: 3600 }),
        }),
        pausedEnv
      );
      expect(putRes.status).toBe(200);
      const flaggedRes = await issueCall(pausedEnv, await makeSignedRequest(home, { prior: goodPriors[0] }));
      expect(flaggedRes.status).toBe(403);
      expect(await flaggedRes.json()).toEqual({ error: 'refused' });
    });
  });

  describe('I6 & AC12: abuse flags, admin endpoints, <= 7-day active-store expiry, and fault isolation', () => {
    it('supports PUT/GET/DELETE with uppercase normalization, ceiling clamp, upsert transitions, expiry, retention sweep, and strict 400/503 boundaries', async () => {
      vi.useFakeTimers();
      const startMs = 1_800_000_000_000;
      vi.setSystemTime(startMs);

      const home = await generateReachKeyPair();
      const upperJid = home.instanceId.toUpperCase();
      const testEnv = issuerEnv({ SPL_REACH_ISSUE_LIMIT: makeFakeRateLimit(100) });
      const token = await mintToken();
      const authHeaders = { 'Cf-Access-Jwt-Assertion': token, 'Content-Type': 'application/json' };

      // Unauthenticated admin -> 403.
      const unauth = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${home.instanceId}`, { method: 'GET' }),
        testEnv
      );
      expect(unauth.status).toBe(403);

      // Validation errors -> 400 (never 503).
      const badPuts = [
        { path: '%ZZ', body: '{}' },
        { path: 'not-valid!', body: '{}' },
        { path: home.instanceId, body: '{bad' },
        { path: home.instanceId, body: JSON.stringify({ action: 'refuse', ttl_seconds: SPL_REACH_MAX_ABUSE_TTL_SECONDS + 1 }) },
        { path: home.instanceId, body: JSON.stringify({ action: 'refuse', ttl_seconds: 7 * 86400 }) },
        { path: home.instanceId, body: JSON.stringify({ action: 'refuse', ttl_seconds: 8 * 86400 }) },
        { path: home.instanceId, body: JSON.stringify({ action: 'refuse', ttl_seconds: 10.5 }) },
        { path: home.instanceId, body: JSON.stringify({ action: 'refuse', ttl_seconds: 60, allow_conns: 4 }) },
        { path: home.instanceId, body: JSON.stringify({ action: 'override', ttl_seconds: 60 }) },
        { path: home.instanceId, body: JSON.stringify({ action: 'override', ttl_seconds: 60, allow_conns: 65 }) },
        { path: home.instanceId, body: JSON.stringify({ action: 'override', ttl_seconds: 60, allow_bytes: 0 }) },
      ];
      for (const tc of badPuts) {
        const res = await callWorker(
          new Request(`https://services.solstone.app/admin/reach/abuse-flags/${tc.path}`, {
            method: 'PUT',
            headers: authHeaders,
            body: tc.body,
          }),
          testEnv
        );
        expect(res.status, tc.path + ':' + tc.body).toBe(400);
      }

      // Direct SQL insert > 579,600,000 ms fails SQLite CHECK constraint.
      await expect(
        workerEnv.DB.prepare(
          `INSERT INTO spl_reach_abuse_flags (instance_id_hash, action, allow_conns, allow_bytes, created_at, expires_at)
           VALUES ('raw-check-test', 'refuse', NULL, NULL, ?, ?)`
        ).bind(startMs, startMs + SPL_REACH_MAX_ABUSE_TTL_SECONDS * 1000 + 1).run()
      ).rejects.toThrow();

      // Override with uppercase JID clamps down, never raises above default (32 -> 16, single-field keeps default bytes).
      const putOverride = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${upperJid}`, {
          method: 'PUT',
          headers: authHeaders,
          body: JSON.stringify({ action: 'override', ttl_seconds: 5 * 86400, allow_conns: 32, allow_bytes: 5_000_000 }),
        }),
        testEnv
      );
      expect(putOverride.status).toBe(200);
      const overrideBody = await putOverride.json();
      expect(overrideBody.ok).toBe(true);
      expect(overrideBody.expires_at).toBe(new Date(startMs + 5 * 86400 * 1000).toISOString());

      // Raw instance_id is never stored in D1.
      const rows = (await workerEnv.DB.prepare('SELECT instance_id_hash FROM spl_reach_abuse_flags').all()).results;
      expect(rows).toHaveLength(1);
      expect(rows[0].instance_id_hash).not.toContain(home.instanceId);
      expect(rows[0].instance_id_hash).toBe(await hashSplReachAbuseKey(home.instanceId, testEnv));

      const clampedRes = await issueCall(testEnv, await makeSignedRequest(home));
      expect(clampedRes.status).toBe(200);
      const clampedJwt = await verifyJwtAgainstJwks((await clampedRes.json()).credential, [primaryKey.publicJwk]);
      expect(clampedJwt.claims.allow).toEqual({ v: 1, conns: 16, bytes: 5_000_000 });

      // Single-field override clamps conns and preserves default bytes.
      await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${upperJid}`, {
          method: 'PUT',
          headers: authHeaders,
          body: JSON.stringify({ action: 'override', ttl_seconds: 5 * 86400, allow_conns: 4 }),
        }),
        testEnv
      );
      const singleRes = await issueCall(testEnv, await makeSignedRequest(home));
      const singleJwt = await verifyJwtAgainstJwks((await singleRes.json()).credential, [primaryKey.publicJwk]);
      expect(singleJwt.claims.allow).toEqual({ v: 1, conns: 4, bytes: SPL_REACH_DEFAULT_ALLOW_BYTES });

      // Advance 5 days - 1h, upsert override -> refuse with 4-day extension (overwrites created_at so CHECK passes).
      const laterMs = startMs + 5 * 86400 * 1000 - 3600 * 1000;
      vi.setSystemTime(laterMs);
      const laterToken = await mintToken();
      const laterHeaders = { 'Cf-Access-Jwt-Assertion': laterToken, 'Content-Type': 'application/json' };
      const putRefuse = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${upperJid}`, {
          method: 'PUT',
          headers: laterHeaders,
          body: JSON.stringify({ action: 'refuse', ttl_seconds: 4 * 86400 }),
        }),
        testEnv
      );
      expect(putRefuse.status).toBe(200);
      expect((await issueCall(testEnv, await makeSignedRequest(home))).status).toBe(403);

      // Expiry at deadline: issuance immediately returns 200 and GET returns active: false even before cron runs.
      const expiryMs = laterMs + 4 * 86400 * 1000;
      vi.setSystemTime(expiryMs);
      const expiryToken = await mintToken();
      const expiryHeaders = { 'Cf-Access-Jwt-Assertion': expiryToken, 'Content-Type': 'application/json' };
      const getExpired = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${home.instanceId}`, {
          method: 'GET',
          headers: { 'Cf-Access-Jwt-Assertion': expiryToken },
        }),
        testEnv
      );
      expect(getExpired.status).toBe(200);
      expect(await getExpired.json()).toEqual({ active: false });
      expect((await issueCall(testEnv, await makeSignedRequest(home))).status).toBe(200);

      // Synthetic active-store expiry proof (AC12): retention sweep removes the expired row from active D1 storage.
      await runRetention(testEnv, expiryMs);
      const remaining = (await workerEnv.DB.prepare('SELECT COUNT(*) AS n FROM spl_reach_abuse_flags').first()).n;
      expect(remaining).toBe(0);

      // Re-flag, then DELETE restores 200 immediately and reports deleted: true then false.
      await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${home.instanceId}`, {
          method: 'PUT',
          headers: expiryHeaders,
          body: JSON.stringify({ action: 'refuse', ttl_seconds: 3600 }),
        }),
        testEnv
      );
      expect((await issueCall(testEnv, await makeSignedRequest(home))).status).toBe(403);
      const del1 = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${upperJid}`, {
          method: 'DELETE',
          headers: { 'Cf-Access-Jwt-Assertion': expiryToken },
        }),
        testEnv
      );
      expect(del1.status).toBe(200);
      expect(await del1.json()).toEqual({ ok: true, deleted: true });
      const del2 = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${home.instanceId}`, {
          method: 'DELETE',
          headers: { 'Cf-Access-Jwt-Assertion': expiryToken },
        }),
        testEnv
      );
      expect(del2.status).toBe(200);
      expect(await del2.json()).toEqual({ ok: true, deleted: false });
      expect((await issueCall(testEnv, await makeSignedRequest(home))).status).toBe(200);

      // Missing HMAC_PEPPER or D1 throw on admin returns 503 (never 404 account not found).
      const noPepperAdmin = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${home.instanceId}`, {
          method: 'GET',
          headers: { 'Cf-Access-Jwt-Assertion': expiryToken },
        }),
        { ...issuerEnv(), HMAC_PEPPER: '' }
      );
      expect(noPepperAdmin.status).toBe(503);
      const d1ThrowAdmin = await callWorker(
        new Request(`https://services.solstone.app/admin/reach/abuse-flags/${home.instanceId}`, {
          method: 'GET',
          headers: { 'Cf-Access-Jwt-Assertion': expiryToken },
        }),
        issuerEnv({ DB: { prepare() { throw new Error('D1_ERROR: database is locked'); } } })
      );
      expect(d1ThrowAdmin.status).toBe(503);
    });
  });

  describe('I7 & I8: accountlessness, Logpush trace redaction, and key rollover', () => {
    it('never leaks identifiers in logs even on D1 errors embedding jid/hash, and returns JSON 503 (never HTML 500)', async () => {
      const home = await generateReachKeyPair();
      const baseEnv = issuerEnv();
      const instanceIdHash = await hashSplReachAbuseKey(home.instanceId, baseEnv);
      const caFp = await independentCaFp(home.publicKeyPem);
      const reqPayload = await makeSignedRequest(home);
      const logs = captureConsole();

      const brokenDbEnv = issuerEnv({
        DB: {
          prepare() {
            throw new Error(`D1_ERROR: database is locked near "${home.instanceId}" and "${instanceIdHash}"`);
          },
        },
      });
      const errRes = await issueCall(brokenDbEnv, reqPayload);
      expect(errRes.status).toBe(503);
      expect(errRes.headers.get('Content-Type')).toContain('application/json');
      expect(errRes.headers.get('Cache-Control')).toBe('no-store');
      expect(errRes.headers.get('Pragma')).toBe('no-cache');
      expect(errRes.headers.get('Retry-After')).toBe('60');
      expect(await errRes.json()).toEqual({ error: 'issuer_unavailable' });

      const combinedLogs = logs.text();
      for (const secret of [home.instanceId, instanceIdHash, home.publicKeyPem, caFp, reqPayload.assertion]) {
        expect(combinedLogs).not.toContain(secret);
      }
      expect(combinedLogs).toContain('spl_reach_issue_failed');
      expect(combinedLogs).toContain('locked');
      logs.restore();
    });

    it('rotates signing keys cleanly while both kids verify against combined pinned JWKS', async () => {
      const home = await generateReachKeyPair();
      const combinedJwks = [retiredKey.publicJwk, primaryKey.publicJwk];

      const oldRes = await issueCall(
        issuerEnv({ SPL_REACH_SIGNING_JWK: JSON.stringify(retiredKey.privateJwk) }),
        await makeSignedRequest(home)
      );
      expect(oldRes.status).toBe(200);
      const oldBody = await oldRes.json();
      const oldVerified = await verifyJwtAgainstJwks(oldBody.credential, combinedJwks);
      expect(oldVerified.header.kid).toBe(retiredKey.kid);
      expect(oldVerified.claims.exp - oldVerified.claims.iat).toBe(86400);
      expect(oldVerified.claims.allow.conns).toBeGreaterThan(0);
      expect(oldVerified.claims.allow.bytes).toBeGreaterThan(0);

      const newRes = await issueCall(issuerEnv(), await makeSignedRequest(home));
      expect(newRes.status).toBe(200);
      const newBody = await newRes.json();
      const newVerified = await verifyJwtAgainstJwks(newBody.credential, combinedJwks);
      expect(newVerified.header.kid).toBe(primaryKey.kid);
      expect(newVerified.claims.exp - newVerified.claims.iat).toBe(86400);
    });
  });
});
