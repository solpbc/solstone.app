// Only the currently authorized journal can publish the public proof key.
// The journal signs a purpose-specific digest. The service receives no part
// of the recovery key or of the private signing key derived on the device.
import { base64UrlDecode, base64UrlEncode } from './crypto.js';
import { verifyServiceEnableProof } from './enable-proof.js';
import { sha256Hex } from './r2-credential.js';

export async function manageBackupVerifier(
  env,
  binding,
  token,
  body,
  { matchedPending = false, pendingTokenHash = null, promotePending = null } = {},
) {
  const notBlocked = `NOT EXISTS (SELECT 1 FROM account_deletions d WHERE d.account_id=spb_bindings.account_id
      AND d.phase IN ('requested','frozen','purging'))
    AND NOT EXISTS (SELECT 1 FROM spb_erasures x WHERE x.account_id=spb_bindings.account_id
      AND x.instance_id=spb_bindings.instance_id AND x.verified_at IS NULL)`;
  const state = matchedPending
    ? await env.DB.prepare(
      `SELECT recovery_verifier,verifier_revision,recovery_key_object FROM spb_bindings
       WHERE account_id=? AND instance_id=? AND (pending_token_hash=? OR token_hash=?) AND ${notBlocked}`
    ).bind(binding.account_id, binding.instance_id, pendingTokenHash, pendingTokenHash).first()
    : await env.DB.prepare(
      `SELECT recovery_verifier,verifier_revision,recovery_key_object FROM spb_bindings
       WHERE account_id=? AND instance_id=? AND token_hash=? AND ${notBlocked}`
    ).bind(binding.account_id, binding.instance_id, binding.token_hash).first();
  const changed = { status: 409, body: { error: 'backup_changed' } };
  if (!state) {
    if (matchedPending) {
      // Read-only classification: never mutate/promote pending_token_hash on a
      // refusal path before request validation and CA proof checks have passed.
      const diag = await env.DB.prepare(
        `SELECT
           (EXISTS (SELECT 1 FROM account_deletions d WHERE d.account_id=? AND d.phase IN ('requested','frozen','purging'))
             OR EXISTS (SELECT 1 FROM spb_erasures x WHERE x.account_id=? AND x.instance_id=? AND x.verified_at IS NULL)) AS blocked,
           EXISTS (SELECT 1 FROM spb_bindings WHERE account_id=? AND instance_id=? AND (pending_token_hash=? OR token_hash=?)) AS still_bound`
      ).bind(
        binding.account_id,
        binding.account_id,
        binding.instance_id,
        binding.account_id,
        binding.instance_id,
        pendingTokenHash,
        pendingTokenHash,
      ).first();
      if (diag?.blocked) return { status: 409, body: { error: 'deletion_in_progress' } };
      if (!diag?.still_bound) return { status: 401, body: { error: 'invalid_token' }, refusePreIdentity: true };
    }
    return changed;
  }
  if (body.scope === 'verifier-state') {
    if (promotePending) {
      const refusal = await promotePending();
      if (refusal) return refusal;
    }
    return { status: 200, body: { revision: state.verifier_revision, verifier: state.recovery_verifier, key_object: state.recovery_key_object } };
  }
  const verifier = body.verifier;
  if (typeof body.key_object !== 'string' || !/^[0-9a-f]{64}$/.test(body.key_object)) return { status: 400, body: { error: 'invalid_key_object' } };
  if (typeof verifier !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(verifier)
      || base64UrlEncode(base64UrlDecode(verifier)) !== verifier) return { status: 400, body: { error: 'invalid_verifier' } };
  if (state.verifier_revision !== body.revision) return changed;
  const nonce = 'spb-verifier-v1/' + await sha256Hex(JSON.stringify([
    binding.account_id, binding.instance_id, await sha256Hex(token), body.revision, verifier, body.key_object,
  ]));
  if (!await verifyServiceEnableProof({ service: 'spb', instanceId: binding.instance_id, nonce,
    assertion: body.assertion, caPubkey: body.ca_pubkey })) return { status: 403, body: { error: 'journal_proof_required' } };
  if (promotePending) {
    const refusal = await promotePending();
    if (refusal) return refusal;
  }
  const revision = crypto.randomUUID();
  const written = await env.DB.prepare(
    `UPDATE spb_bindings SET recovery_verifier=?,verifier_revision=?,recovery_key_object=?
     WHERE account_id=? AND instance_id=? AND token_hash=? AND ${notBlocked} AND verifier_revision IS ?`
  ).bind(verifier, revision, body.key_object, binding.account_id, binding.instance_id, binding.token_hash, body.revision).run();
  return written.meta.changes ? { status: 200, body: { revision, verifier } } : changed;
}
