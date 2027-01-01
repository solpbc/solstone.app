// A restore attempt can read one encrypted repository. Its sealed successor
// is issued only after the restored journal proves its own identity.
import { EncryptJWT, jwtDecrypt } from 'jose';
import { entitledToServeSql, paymentGraceSeconds } from './service-access.js';
import { base64UrlDecode, generateSessionToken, hashWithPepper, scopedHmac } from './crypto.js';
import { SPB_MINT_TTL_OPERATED } from './r2-credential.js';
import { verifyServiceEnableProof } from './enable-proof.js';

const PURPOSE = 'spb-restore-v1';
const PREFIX = 'restore1.';
// A single native copy and integrity check can take more than two days.
const ATTEMPT_SECONDS = SPB_MINT_TTL_OPERATED;

async function sealingKey(env) {
  if (typeof env.ENCRYPTION_SECRET !== 'string' || atob(env.ENCRYPTION_SECRET).length !== 32) {
    throw new Error('restore grant key unavailable');
  }
  return base64UrlDecode(await scopedHmac('ticket', env.ENCRYPTION_SECRET, PURPOSE));
}

export async function createRestoreGrant(env, { accountId, instanceId, previousHash, createdAt, repositoryGeneration = null, nowMs }) {
  const now = Math.floor(nowMs / 1000);
  return PREFIX + await new EncryptJWT({ accountId, instanceId, previousHash, createdAt, repositoryGeneration, nextToken: generateSessionToken() })
    .setProtectedHeader({ alg: 'dir', enc: 'A256GCM', typ: PURPOSE })
    .setAudience(PURPOSE).setIssuedAt(now).setExpirationTime(now + ATTEMPT_SECONDS)
    .encrypt(await sealingKey(env));
}

export function isRestoreGrant(token) {
  return token.startsWith(PREFIX);
}

export async function openRestoreGrant(token, env) {
  if (!isRestoreGrant(token) || token.length > 4096) return null;
  try {
    const { payload } = await jwtDecrypt(token.slice(PREFIX.length), await sealingKey(env), {
      audience: PURPOSE, typ: PURPOSE, keyManagementAlgorithms: ['dir'], contentEncryptionAlgorithms: ['A256GCM'],
    });
    return payload;
  } catch {
    return null;
  }
}

// The namespaced nonce cannot be used on the browser service-enable route.
// A signature for any other attempt, including one for the same journal,
// cannot transfer the writer bound to this grant.
export async function restoreChallenge(token) {
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  return PURPOSE + '/' + Array.from(new Uint8Array(hash), b => b.toString(16).padStart(2, '0')).join('');
}

export async function promoteRestore(env, ticket, grant, body, nowMs) {
  const proved = await verifyServiceEnableProof({
    service: 'spb', instanceId: grant.instanceId, nonce: await restoreChallenge(ticket),
    assertion: body.assertion, caPubkey: body.ca_pubkey,
  });
  if (!proved) return { status: 403, body: { error: 'journal_proof_required' } };
  const nextHash = await hashWithPepper(grant.nextToken, env);
  const identity = [grant.accountId, grant.instanceId];
  const nowSeconds = Math.floor(nowMs / 1000);
  const graceSeconds = paymentGraceSeconds(env.RELAY_GRACE_DAYS);
  const allowed = `account_id = ? AND instance_id = ? AND created_at = ?
    AND (SELECT repository_generation FROM spb_enrollments e WHERE
      e.account_id = spb_bindings.account_id AND e.instance_id = spb_bindings.instance_id) IS ?
    AND EXISTS (SELECT 1 FROM entitlements t WHERE t.account_id = spb_bindings.account_id
      AND t.service = 'spb_hosted' AND ${entitledToServeSql('?', '?')})
    AND NOT EXISTS (SELECT 1 FROM spb_erasures x WHERE x.account_id = spb_bindings.account_id
      AND x.instance_id = spb_bindings.instance_id AND x.verified_at IS NULL)
    AND NOT EXISTS (SELECT 1 FROM account_deletions d WHERE d.account_id = spb_bindings.account_id
      AND d.phase IN ('requested', 'frozen', 'purging'))`;
  const eligibility = [...identity, grant.createdAt, grant.repositoryGeneration, graceSeconds, nowSeconds];
  const [, , observed] = await env.DB.batch([
    env.DB.prepare(`INSERT INTO spb_retired_tokens (token_hash, account_id, instance_id, retired_at)
      SELECT token_hash, account_id, instance_id, ? FROM spb_bindings
      WHERE ${allowed} AND token_hash = ? ON CONFLICT(token_hash) DO NOTHING`)
      .bind(nowMs, ...eligibility, grant.previousHash),
    env.DB.prepare(`UPDATE spb_bindings SET token_hash = ?, pending_token_hash = NULL, last_seen_at = ?, lapsed_at = NULL
      WHERE ${allowed} AND token_hash IS ?`).bind(nextHash, nowMs, ...eligibility, grant.previousHash),
    env.DB.prepare(`SELECT 1 AS current_writer FROM spb_bindings WHERE ${allowed} AND token_hash = ?`)
      .bind(...eligibility, nextHash),
  ]);
  if (!observed.results?.length) return { status: 409, body: { error: 'restore_changed' } };
  return { status: 200, body: { broker_token: grant.nextToken } };
}
