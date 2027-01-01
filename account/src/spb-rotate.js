// Crash-safe two-step rotation of a hosted backup's storage pass.
// The journal proves its identity with a purpose-specific digest bound to the
// presented pass and a fresh request_id; the service stages the replacement
// hash in pending_token_hash and promotes it atomically on first valid use.
import { generateSessionToken, hashWithPepper } from './crypto.js';
import { verifyServiceEnableProof } from './enable-proof.js';
import { sha256Hex } from './r2-credential.js';

const REQUEST_ID_RE = /^[A-Za-z0-9_-]{16,64}$/;

const NOT_DELETING_OR_ERASING = `NOT EXISTS (
    SELECT 1 FROM account_deletions d
    WHERE d.account_id = spb_bindings.account_id
      AND d.phase IN ('requested', 'frozen', 'purging')
  )
  AND NOT EXISTS (
    SELECT 1 FROM spb_erasures x
    WHERE x.account_id = spb_bindings.account_id
      AND x.instance_id = spb_bindings.instance_id
      AND x.verified_at IS NULL
  )`;

const BLOCKED_SQL = `SELECT (
  EXISTS (
    SELECT 1 FROM account_deletions d
    WHERE d.account_id = ? AND d.phase IN ('requested', 'frozen', 'purging')
  )
  OR EXISTS (
    SELECT 1 FROM spb_erasures x
    WHERE x.account_id = ? AND x.instance_id = ? AND x.verified_at IS NULL
  )
) AS blocked`;

export async function rotateTokenNonce({ accountId, instanceId, token, requestId }) {
  return 'spb-rotate-v1/' + await sha256Hex(JSON.stringify([
    accountId,
    instanceId,
    await sha256Hex(token),
    requestId,
  ]));
}

export async function promotePendingSpbToken(db, { accountId, instanceId, pendingTokenHash, nowMs }) {
  const [, observed, blockedRow] = await db.batch([
    db.prepare(
      `UPDATE spb_bindings
       SET token_hash = pending_token_hash,
           pending_token_hash = NULL,
           last_seen_at = ?
       WHERE account_id = ? AND instance_id = ? AND pending_token_hash = ?
         AND ${NOT_DELETING_OR_ERASING}`
    ).bind(nowMs, accountId, instanceId, pendingTokenHash),
    db.prepare(
      `SELECT token_hash FROM spb_bindings
       WHERE account_id = ? AND instance_id = ? AND token_hash = ?
         AND ${NOT_DELETING_OR_ERASING}`
    ).bind(accountId, instanceId, pendingTokenHash),
    db.prepare(BLOCKED_SQL).bind(accountId, accountId, instanceId),
  ]);
  if (observed.results?.length) return { outcome: 'promoted' };
  if (blockedRow.results?.[0]?.blocked) return { outcome: 'blocked' };
  return { outcome: 'invalid' };
}

export async function rotateBackupToken(env, binding, token, body, { promotePending } = {}) {
  if (typeof body?.request_id !== 'string' || !REQUEST_ID_RE.test(body.request_id)) {
    return { status: 400, body: { error: 'invalid_request' } };
  }
  const nonce = await rotateTokenNonce({
    accountId: binding.account_id,
    instanceId: binding.instance_id,
    token,
    requestId: body.request_id,
  });
  const proved = await verifyServiceEnableProof({
    service: 'spb',
    instanceId: binding.instance_id,
    nonce,
    assertion: body.assertion,
    caPubkey: body.ca_pubkey,
  });
  if (!proved) {
    return { status: 403, body: { error: 'journal_proof_required' } };
  }
  if (promotePending) {
    const refusal = await promotePending();
    if (refusal) return refusal;
  }
  let nextToken = generateSessionToken();
  while (nextToken === token || nextToken.startsWith('restore1.')) {
    nextToken = generateSessionToken();
  }
  const nextHash = await hashWithPepper(nextToken, env);
  const [written, blockedRow] = await env.DB.batch([
    env.DB.prepare(
      `UPDATE spb_bindings
       SET pending_token_hash = ?
       WHERE account_id = ? AND instance_id = ? AND token_hash = ?
         AND ${NOT_DELETING_OR_ERASING}`
    ).bind(nextHash, binding.account_id, binding.instance_id, binding.token_hash),
    env.DB.prepare(BLOCKED_SQL).bind(binding.account_id, binding.account_id, binding.instance_id),
  ]);
  if (!written.meta?.changes) {
    if (blockedRow.results?.[0]?.blocked) {
      return { status: 409, body: { error: 'deletion_in_progress' } };
    }
    return { status: 409, body: { error: 'backup_changed' } };
  }
  return { status: 200, body: { broker_token: nextToken } };
}

export async function confirmBackupToken(env, binding) {
  const [active, blockedRow] = await env.DB.batch([
    env.DB.prepare(
      `SELECT 1 AS ok FROM spb_bindings
       WHERE account_id = ? AND instance_id = ? AND token_hash = ?
         AND ${NOT_DELETING_OR_ERASING}`
    ).bind(binding.account_id, binding.instance_id, binding.token_hash),
    env.DB.prepare(BLOCKED_SQL).bind(binding.account_id, binding.account_id, binding.instance_id),
  ]);
  if (active.results?.length) return { status: 200, body: { confirmed: true } };
  if (blockedRow.results?.[0]?.blocked) return { status: 409, body: { error: 'deletion_in_progress' } };
  return { status: 409, body: { error: 'backup_changed' } };
}
