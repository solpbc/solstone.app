import { base64UrlDecode, base64UrlEncode, hashWithPepper } from './crypto.js';
import { getActiveSplReachAbuseFlag } from './db.js';
import { parseHomeReachCaPubkey, readHomeReachAssertion, SPL_CREDENTIAL_SCOPE } from './reach.js';

export const SPL_REACH_ISSUER = 'services.solstone.app';
export const SPL_REACH_DEFAULT_AUDIENCE = 'link.solstone.app';
export const SPL_REACH_CREDENTIAL_TYP = 'spl-reach+jwt';
export const SPL_REACH_CREDENTIAL_SCOPE = 'session.listen';
export const SPL_REACH_DEFAULT_TTL_SECONDS = 86400;
export const SPL_REACH_MIN_TTL_SECONDS = 3600;
export const SPL_REACH_MAX_TTL_SECONDS = 86400;
export const SPL_REACH_DEFAULT_ALLOW_CONNS = 16;
export const SPL_REACH_DEFAULT_ALLOW_BYTES = 10_737_418_240;
export const SPL_REACH_MIN_ALLOW_CONNS = 1;
export const SPL_REACH_MAX_ALLOW_CONNS = 64;
export const SPL_REACH_MIN_ALLOW_BYTES = 1;
export const SPL_REACH_MAX_ALLOW_BYTES = 10_000_000_000_000;
export const SPL_REACH_MAX_ABUSE_TTL_SECONDS = 579_600; // 161h: leaves 6h cron + 1h jitter <= 7d wall-clock

const MAX_REQUEST_BYTES = 16_384;
const MAX_ASSERTION_LIFETIME_SECONDS = 300;
const CLOCK_SKEW_SECONDS = 60;
const MAX_JTI_LENGTH = 128;
const MAX_PRIOR_LENGTH = 8192;
const PRIOR_GRACE_SECONDS = 30 * 86400;
const RATE_LIMIT_RETRY_AFTER = '60';
const PAUSE_RETRY_AFTER = '300';
const UNAVAILABLE_RETRY_AFTER = '60';
const ABUSE_KEY_PREFIX = 'spl-reach-abuse-v1:';
const BASE64URL_RE = /^[A-Za-z0-9_-]+$/;
const STRICT_INT_RE = /^[0-9]+$/;
const encoder = new TextEncoder();
const fatalUtf8 = new TextDecoder('utf-8', { fatal: true });

const NO_STORE_JSON_HEADERS = Object.freeze({
  'Content-Type': 'application/json; charset=utf-8',
  'Cache-Control': 'no-store',
  Pragma: 'no-cache',
});

const D1_REASONS = [
  ['network connection lost', 'network_lost'],
  ['storage caused object to be reset', 'storage_reset'],
  ['too many api requests', 'subrequest_limit'],
  ['unable to open database', 'unavailable'],
  ['database is locked', 'locked'],
  ['no such table', 'schema'],
  ['internal error', 'internal'],
  ['timed out', 'timeout'],
  ['exceeded', 'limit'],
];

function d1Reason(message) {
  const haystack = message.toLowerCase();
  for (const [needle, token] of D1_REASONS) {
    if (haystack.includes(needle)) return token;
  }
  return 'unclassified';
}

function logIssuerFailure(step, err) {
  const name = typeof err?.name === 'string' && err.name ? err.name : 'Error';
  const message = String(err?.message || '');
  const kind = message.includes('D1_ERROR') ? 'd1' : 'other';
  const reason = kind === 'd1' ? d1Reason(message) : 'n/a';
  console.error('spl_reach_issue_failed', step, name, kind, reason);
}

function issuerJson(data, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...NO_STORE_JSON_HEADERS, ...extraHeaders },
  });
}

function issuerUnavailable(retryAfter = UNAVAILABLE_RETRY_AFTER) {
  return issuerJson({ error: 'issuer_unavailable' }, 503, { 'Retry-After': retryAfter });
}

export function hasNonEmptyPepper(env) {
  return typeof env?.HMAC_PEPPER === 'string' && env.HMAC_PEPPER.length > 0;
}

export async function hashSplReachAbuseKey(instanceId, env) {
  if (!hasNonEmptyPepper(env)) throw new Error('missing_pepper');
  return hashWithPepper(`${ABUSE_KEY_PREFIX}${instanceId.toLowerCase()}`, env);
}

export async function fingerprintSpkiDer(spkiBytes) {
  const digest = await crypto.subtle.digest('SHA-256', spkiBytes);
  const bytes = new Uint8Array(digest);
  return `sha256:${Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('')}`;
}

export function generateUuidV7(nowMs = Date.now()) {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  const ts = BigInt(Math.max(0, Math.trunc(nowMs)));
  bytes[0] = Number((ts >> 40n) & 0xffn);
  bytes[1] = Number((ts >> 32n) & 0xffn);
  bytes[2] = Number((ts >> 24n) & 0xffn);
  bytes[3] = Number((ts >> 16n) & 0xffn);
  bytes[4] = Number((ts >> 8n) & 0xffn);
  bytes[5] = Number(ts & 0xffn);
  bytes[6] = (bytes[6] & 0x0f) | 0x70;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

function parseBoundedIntVar(raw, fallback, min, max) {
  if (raw === undefined || raw === null || raw === '') return fallback;
  const str = typeof raw === 'number' ? String(raw) : raw;
  if (typeof str !== 'string' || !STRICT_INT_RE.test(str.trim())) return null;
  const parsed = Number(str.trim());
  if (!Number.isSafeInteger(parsed) || parsed < min || parsed > max) return null;
  return parsed;
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

async function importEd25519PrivateJwk(jwk) {
  if (!isPlainObject(jwk)) return null;
  if (jwk.kty !== 'OKP' || jwk.crv !== 'Ed25519' || jwk.alg !== 'EdDSA') return null;
  if (typeof jwk.kid !== 'string' || !jwk.kid.trim() || jwk.kid.length > 128) return null;
  if (typeof jwk.x !== 'string' || !BASE64URL_RE.test(jwk.x)) return null;
  if (typeof jwk.d !== 'string' || !BASE64URL_RE.test(jwk.d)) return null;
  const [signingKey, publicKey] = await Promise.all([
    crypto.subtle.importKey(
      'jwk',
      { kty: 'OKP', crv: 'Ed25519', x: jwk.x, d: jwk.d },
      { name: 'Ed25519' },
      false,
      ['sign']
    ),
    crypto.subtle.importKey(
      'jwk',
      { kty: 'OKP', crv: 'Ed25519', x: jwk.x },
      { name: 'Ed25519' },
      false,
      ['verify']
    ),
  ]);
  return { kid: jwk.kid, alg: 'EdDSA', signingKey, publicKey };
}

async function importEd25519PublicJwk(jwk) {
  if (!isPlainObject(jwk)) return null;
  if (jwk.d !== undefined) return null;
  if (jwk.kty !== 'OKP' || jwk.crv !== 'Ed25519' || jwk.alg !== 'EdDSA') return null;
  if (typeof jwk.kid !== 'string' || !jwk.kid.trim() || jwk.kid.length > 128) return null;
  if (typeof jwk.x !== 'string' || !BASE64URL_RE.test(jwk.x)) return null;
  const publicKey = await crypto.subtle.importKey(
    'jwk',
    { kty: 'OKP', crv: 'Ed25519', x: jwk.x },
    { name: 'Ed25519' },
    false,
    ['verify']
  );
  return { kid: jwk.kid, alg: 'EdDSA', key: publicKey };
}

async function loadIssuerConfig(env) {
  if (!hasNonEmptyPepper(env)) return null;
  if (typeof env?.SPL_REACH_SIGNING_JWK !== 'string' || !env.SPL_REACH_SIGNING_JWK.trim()) {
    return null;
  }

  let rawSigningJwk;
  try {
    rawSigningJwk = JSON.parse(env.SPL_REACH_SIGNING_JWK);
  } catch {
    return null;
  }

  let signing;
  try {
    signing = await importEd25519PrivateJwk(rawSigningJwk);
  } catch {
    return null;
  }
  if (!signing) return null;

  const rawAudience = env.SPL_REACH_AUDIENCE;
  const audience = rawAudience === undefined || rawAudience === null || rawAudience === ''
    ? SPL_REACH_DEFAULT_AUDIENCE
    : rawAudience;
  if (typeof audience !== 'string' || !audience || /\s/.test(audience)) return null;

  const ttlSeconds = parseBoundedIntVar(
    env.SPL_REACH_TTL_SECONDS,
    SPL_REACH_DEFAULT_TTL_SECONDS,
    SPL_REACH_MIN_TTL_SECONDS,
    SPL_REACH_MAX_TTL_SECONDS
  );
  const allowConns = parseBoundedIntVar(
    env.SPL_REACH_ALLOW_CONNS,
    SPL_REACH_DEFAULT_ALLOW_CONNS,
    SPL_REACH_MIN_ALLOW_CONNS,
    SPL_REACH_MAX_ALLOW_CONNS
  );
  const allowBytes = parseBoundedIntVar(
    env.SPL_REACH_ALLOW_BYTES,
    SPL_REACH_DEFAULT_ALLOW_BYTES,
    SPL_REACH_MIN_ALLOW_BYTES,
    SPL_REACH_MAX_ALLOW_BYTES
  );
  if (ttlSeconds == null || allowConns == null || allowBytes == null) return null;

  const verifyKeys = new Map();
  verifyKeys.set(signing.kid, { alg: signing.alg, key: signing.publicKey });

  if (env.SPL_REACH_PRIOR_JWKS !== undefined && env.SPL_REACH_PRIOR_JWKS !== null) {
    if (typeof env.SPL_REACH_PRIOR_JWKS !== 'string') return null;
    if (env.SPL_REACH_PRIOR_JWKS.trim() !== '') {
      let parsedJwks;
      try {
        parsedJwks = JSON.parse(env.SPL_REACH_PRIOR_JWKS);
      } catch {
        return null;
      }
      if (!isPlainObject(parsedJwks) || !Array.isArray(parsedJwks.keys)) return null;
      for (const entry of parsedJwks.keys) {
        let imported;
        try {
          imported = await importEd25519PublicJwk(entry);
        } catch {
          return null;
        }
        if (!imported) return null;
        if (verifyKeys.has(imported.kid)) return null;
        verifyKeys.set(imported.kid, { alg: imported.alg, key: imported.key });
      }
    }
  }

  return {
    signingKid: signing.kid,
    signingKey: signing.signingKey,
    verifyKeys,
    audience,
    ttlSeconds,
    allowConns,
    allowBytes,
  };
}

async function readBoundedJsonBody(req) {
  if (!req.body) return null;
  const reader = req.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value || value.byteLength === 0) continue;
      total += value.byteLength;
      if (total > MAX_REQUEST_BYTES) {
        try {
          await reader.cancel();
        } catch {
          // ignore cancel errors
        }
        return null;
      }
      chunks.push(value);
    }
  } catch {
    return null;
  }
  if (total === 0) return null;

  const combined = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }

  let text;
  try {
    text = fatalUtf8.decode(combined);
  } catch {
    return null;
  }

  try {
    const parsed = JSON.parse(text);
    return isPlainObject(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

async function verifyPriorCredential(prior, { config, instanceId, caFp, nowSec }) {
  try {
    if (typeof prior !== 'string' || prior.length === 0 || prior.length > MAX_PRIOR_LENGTH) {
      return false;
    }
    const parts = prior.split('.');
    if (parts.length !== 3) return false;
    if (!parts.every((part) => part.length > 0 && BASE64URL_RE.test(part))) return false;

    const header = JSON.parse(fatalUtf8.decode(base64UrlDecode(parts[0])));
    if (!isPlainObject(header)) return false;
    if (header.typ !== SPL_REACH_CREDENTIAL_TYP) return false;
    if (typeof header.kid !== 'string' || typeof header.alg !== 'string') return false;

    const pinned = config.verifyKeys.get(header.kid);
    if (!pinned || header.alg !== pinned.alg) return false;

    const sigBytes = base64UrlDecode(parts[2]);
    if (sigBytes.byteLength !== 64) return false;
    const verified = await crypto.subtle.verify(
      'Ed25519',
      pinned.key,
      sigBytes,
      encoder.encode(`${parts[0]}.${parts[1]}`)
    );
    if (verified !== true) return false;

    const claims = JSON.parse(fatalUtf8.decode(base64UrlDecode(parts[1])));
    if (!isPlainObject(claims)) return false;
    if (claims.iss !== SPL_REACH_ISSUER) return false;
    if (claims.aud !== config.audience) return false;
    if (claims.scope !== SPL_REACH_CREDENTIAL_SCOPE) return false;
    if (claims.instance_id !== instanceId) return false;
    if (claims.sub !== `home:${instanceId}`) return false;
    if (claims.ca_fp !== caFp) return false;
    if (!Number.isInteger(claims.iat) || !Number.isInteger(claims.exp)) return false;
    if (claims.exp <= claims.iat || claims.exp - claims.iat > SPL_REACH_MAX_TTL_SECONDS) return false;
    if (claims.iat > nowSec + CLOCK_SKEW_SECONDS) return false;
    if (nowSec - claims.exp >= PRIOR_GRACE_SECONDS) return false;

    return true;
  } catch {
    return false;
  }
}

async function signCredential({ config, instanceId, caFp, iat, exp, jti, conns, bytes }) {
  const header = {
    alg: 'EdDSA',
    typ: SPL_REACH_CREDENTIAL_TYP,
    kid: config.signingKid,
  };
  const claims = {
    iss: SPL_REACH_ISSUER,
    sub: `home:${instanceId}`,
    aud: config.audience,
    scope: SPL_REACH_CREDENTIAL_SCOPE,
    instance_id: instanceId,
    ca_fp: caFp,
    iat,
    exp,
    jti,
    allow: {
      v: 1,
      conns,
      bytes,
    },
  };
  const signingInput = `${base64UrlEncode(encoder.encode(JSON.stringify(header)))}.${base64UrlEncode(encoder.encode(JSON.stringify(claims)))}`;
  const sig = await crypto.subtle.sign('Ed25519', config.signingKey, encoder.encode(signingInput));
  return `${signingInput}.${base64UrlEncode(new Uint8Array(sig))}`;
}

export async function handleSplReachCredential(req, env) {
  try {
    const config = await loadIssuerConfig(env);
    if (!config) return issuerUnavailable();

    const body = await readBoundedJsonBody(req);
    if (!body) return issuerJson({ error: 'invalid_input' }, 400);

    const { instance_id: instanceId, ca_pubkey: caPubkey, assertion, prior } = body;
    if (
      typeof instanceId !== 'string' ||
      !instanceId.trim() ||
      typeof caPubkey !== 'string' ||
      !caPubkey ||
      typeof assertion !== 'string' ||
      !assertion ||
      (prior !== undefined && prior !== null && typeof prior !== 'string')
    ) {
      return issuerJson({ error: 'invalid_input' }, 400);
    }

    const ca = await parseHomeReachCaPubkey(caPubkey);
    if (!ca) return issuerJson({ error: 'invalid_input' }, 400);

    const claims = await readHomeReachAssertion(
      assertion,
      ca.key,
      ca.spkiBytes,
      instanceId,
      SPL_CREDENTIAL_SCOPE
    );
    if (!claims) return issuerJson({ error: 'invalid_token' }, 401);

    if (
      !Number.isInteger(claims.iat) ||
      !Number.isInteger(claims.exp) ||
      claims.exp - claims.iat > MAX_ASSERTION_LIFETIME_SECONDS ||
      typeof claims.jti !== 'string' ||
      !claims.jti.trim() ||
      claims.jti.length > MAX_JTI_LENGTH
    ) {
      return issuerJson({ error: 'invalid_token' }, 401);
    }

    const limiter = env.SPL_REACH_ISSUE_LIMIT;
    if (!limiter || typeof limiter.limit !== 'function') {
      console.error('spl_reach_issue_rate_limit_unavailable');
      return issuerUnavailable(RATE_LIMIT_RETRY_AFTER);
    }
    let limitOutcome;
    try {
      limitOutcome = await limiter.limit({ key: instanceId });
    } catch {
      console.error('spl_reach_issue_rate_limit_unavailable');
      return issuerUnavailable(RATE_LIMIT_RETRY_AFTER);
    }
    if (!limitOutcome?.success) {
      console.warn('spl_reach_issue_limited');
      return issuerJson({ error: 'rate_limited' }, 429, { 'Retry-After': RATE_LIMIT_RETRY_AFTER });
    }

    const nowMs = Date.now();
    const nowSec = Math.floor(nowMs / 1000);
    let conns = config.allowConns;
    let bytes = config.allowBytes;

    let flag;
    try {
      const instanceIdHash = await hashSplReachAbuseKey(instanceId, env);
      flag = await getActiveSplReachAbuseFlag(env.DB, { instanceIdHash, nowMs });
    } catch (err) {
      logIssuerFailure('abuse_lookup', err);
      return issuerUnavailable();
    }

    if (flag) {
      if (flag.action === 'refuse') {
        return issuerJson({ error: 'refused' }, 403);
      }
      if (flag.action === 'override') {
        if (flag.allow_conns != null) conns = Math.min(conns, flag.allow_conns);
        if (flag.allow_bytes != null) bytes = Math.min(bytes, flag.allow_bytes);
        if (
          !Number.isInteger(conns) ||
          conns < SPL_REACH_MIN_ALLOW_CONNS ||
          conns > SPL_REACH_MAX_ALLOW_CONNS ||
          !Number.isInteger(bytes) ||
          bytes < SPL_REACH_MIN_ALLOW_BYTES ||
          bytes > SPL_REACH_MAX_ALLOW_BYTES
        ) {
          logIssuerFailure('abuse_override_bounds', new Error('invalid_override'));
          return issuerUnavailable();
        }
      }
    }

    const caFp = await fingerprintSpkiDer(ca.spkiBytes);

    if (env.SPL_NEW_HOMES_PAUSED === 'true') {
      const priorOk = await verifyPriorCredential(prior, { config, instanceId, caFp, nowSec });
      if (!priorOk) {
        return issuerJson({ error: 'new_homes_paused' }, 503, { 'Retry-After': PAUSE_RETRY_AFTER });
      }
    }

    const iat = nowSec;
    const exp = iat + config.ttlSeconds;
    const jti = generateUuidV7(nowMs);
    const credential = await signCredential({
      config,
      instanceId,
      caFp,
      iat,
      exp,
      jti,
      conns,
      bytes,
    });
    const expiresAt = new Date(exp * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z');
    return issuerJson({ credential, expires_at: expiresAt }, 200);
  } catch (err) {
    logIssuerFailure('unhandled', err);
    return issuerUnavailable();
  }
}
