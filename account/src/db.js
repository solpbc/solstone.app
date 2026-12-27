import { hashWithPepper } from './crypto.js';

const SESSION_TTL_MS = 14 * 24 * 60 * 60 * 1000;

// Shared with deletion.js/owner-export.js/credential-change.js: how long a
// verified fresh-proof (OTP, plus passkey when the account has one) licenses
// a sensitive action for. Lives here, not in a feature module, because
// requireFreshProof below is a pure composition of two D1 reads.
export const PROOF_TTL_MS = 10 * 60 * 1000;

// The account_deletion_proofs purpose for passkey/email step-up (add/remove a
// passkey, add/remove/promote an email) — see credential-change.js.
export const CREDENTIAL_CHANGE_PURPOSE = 'credential-change';

export async function findEmailByHash(db, addressLowerHash) {
  return db
    .prepare('SELECT id, account_id FROM account_emails WHERE address_lower_hash = ?')
    .bind(addressLowerHash)
    .first();
}

export async function findEmailEligibilityByHash(db, addressLowerHash) {
  return db
    .prepare('SELECT id, account_id, verified_at FROM account_emails WHERE address_lower_hash = ?')
    .bind(addressLowerHash)
    .first();
}

export async function insertAccountEmailVerification(db, {
  id,
  accountId,
  addressEncrypted,
  addressLowerHash,
  codeHash,
  expiresAt,
  nowMs,
}) {
  await db
    .prepare(
      `INSERT INTO account_emails (
         id, account_id, address_encrypted, address_lower_hash, is_primary,
         verified_at, created_at, verification_code_hash, verification_expires_at,
         verification_attempts
       ) VALUES (?, ?, ?, ?, 0, NULL, ?, ?, ?, 0)`
    )
    .bind(id, accountId, addressEncrypted, addressLowerHash, nowMs, codeHash, expiresAt)
    .run();
}

export async function resetAccountEmailVerification(db, { id, accountId, codeHash, expiresAt }) {
  await db
    .prepare(
      `UPDATE account_emails
       SET verification_code_hash = ?,
           verification_expires_at = ?,
           verification_attempts = 0
       WHERE id = ? AND account_id = ?`
    )
    .bind(codeHash, expiresAt, id, accountId)
    .run();
}

export async function matchAndVerifyAccountEmail(db, {
  accountId,
  addressLowerHash,
  codeHash,
  nowMs,
}) {
  const row = await db
    .prepare(
      `UPDATE account_emails
       SET verified_at = ?,
           verification_code_hash = NULL,
           verification_expires_at = NULL
       WHERE account_id = ?
         AND address_lower_hash = ?
         AND verification_code_hash = ?
         AND verified_at IS NULL
         AND verification_expires_at > ?
       RETURNING id`
    )
    .bind(nowMs, accountId, addressLowerHash, codeHash, nowMs)
    .first();
  return row || null;
}

export async function bumpAccountEmailVerificationAttempts(db, {
  accountId,
  addressLowerHash,
  nowMs,
  maxAttempts,
}) {
  await db
    .prepare(
      `UPDATE account_emails
       SET verification_attempts = verification_attempts + 1,
           verification_code_hash = CASE
             WHEN verification_attempts + 1 >= ? THEN NULL
             ELSE verification_code_hash
           END,
           verification_expires_at = CASE
             WHEN verification_attempts + 1 >= ? THEN NULL
             ELSE verification_expires_at
           END
       WHERE account_id = ?
         AND address_lower_hash = ?
         AND verified_at IS NULL
         AND verification_expires_at > ?
         AND verification_code_hash IS NOT NULL`
    )
    .bind(maxAttempts, maxAttempts, accountId, addressLowerHash, nowMs)
    .run();
}

export async function findAccountEmailByAddressHash(db, { accountId, addressLowerHash }) {
  return db
    .prepare('SELECT id, verified_at FROM account_emails WHERE account_id = ? AND address_lower_hash = ?')
    .bind(accountId, addressLowerHash)
    .first();
}

export async function listAccountEmails(db, accountId) {
  const { results } = await db
    .prepare(
      `SELECT id, address_encrypted, is_primary, verified_at, created_at,
              verification_expires_at
       FROM account_emails
       WHERE account_id = ?
       ORDER BY is_primary DESC, created_at DESC`
    )
    .bind(accountId)
    .all();
  return results || [];
}

export async function countAccountEmails(db, accountId) {
  const row = await db
    .prepare('SELECT COUNT(*) AS count FROM account_emails WHERE account_id = ?')
    .bind(accountId)
    .first();
  return row?.count || 0;
}

export async function findVerifiedAccountEmailById(db, { id, accountId }) {
  return db
    .prepare('SELECT id FROM account_emails WHERE id = ? AND account_id = ? AND verified_at IS NOT NULL')
    .bind(id, accountId)
    .first();
}

export async function makeAccountEmailPrimary(db, { id, accountId }) {
  await db.batch([
    db
      .prepare(
        `UPDATE account_emails
         SET is_primary = CASE WHEN id = ? THEN 1 ELSE 0 END
         WHERE account_id = ?`
      )
      .bind(id, accountId),
    db
      .prepare('UPDATE accounts SET primary_email_id = ? WHERE id = ?')
      .bind(id, accountId),
  ]);
}

export async function removeAccountEmail(db, { id, accountId }) {
  const result = await db
    .prepare(
      `DELETE FROM account_emails
       WHERE id = ?
         AND account_id = ?
         AND is_primary = 0
         AND (
           verified_at IS NULL
           OR (SELECT COUNT(*) FROM account_emails
                 WHERE account_id = ? AND verified_at IS NOT NULL) >= 2
         )`
    )
    .bind(id, accountId, accountId)
    .run();
  return result?.meta?.changes || 0;
}

export async function findAccountEmailById(db, { id, accountId }) {
  return db
    .prepare('SELECT id FROM account_emails WHERE id = ? AND account_id = ?')
    .bind(id, accountId)
    .first();
}

// `accountId`, when given, was recorded before the sign-in is made, so making it can be run again.
export async function createAccountWithEmail(db, { addressEncrypted, addressLowerHash, nowMs, accountId = crypto.randomUUID() }) {
  const accountEmailId = crypto.randomUUID();
  // An address another sign-in added but never confirmed proves nothing about it. It gives way to
  // the sign-in being made for that address now.
  await db
    .prepare('DELETE FROM account_emails WHERE address_lower_hash = ? AND verified_at IS NULL')
    .bind(addressLowerHash)
    .run();
  await db
    .prepare(
      `INSERT INTO accounts (id, primary_email_id, passkey_user_handle, created_at, last_signin_at) VALUES (?, NULL, NULL, ?, ?)
       ON CONFLICT(id) DO NOTHING`
    )
    .bind(accountId, nowMs, nowMs)
    .run();

  try {
    await db
      .prepare(
        'INSERT INTO account_emails (id, account_id, address_encrypted, address_lower_hash, is_primary, verified_at, created_at) VALUES (?, ?, ?, ?, 1, ?, ?)'
      )
      .bind(accountEmailId, accountId, addressEncrypted, addressLowerHash, nowMs, nowMs)
      .run();
  } catch (error) {
    if (!isUniqueViolation(error)) throw error;
    const existing = await findEmailEligibilityByHash(db, addressLowerHash);
    // Another run of the same purchase made this very sign-in.
    if (existing?.account_id === accountId && existing.verified_at != null) {
      await setPrimaryEmailIfUnset(db, accountId, existing.id);
      return { accountId, accountEmailId: existing.id };
    }
    await db.prepare('DELETE FROM accounts WHERE id = ?').bind(accountId).run();
    if (existing?.verified_at == null) throw error;
    return { accountId: existing.account_id, accountEmailId: existing.id };
  }

  await db
    .prepare('UPDATE accounts SET primary_email_id = ? WHERE id = ?')
    .bind(accountEmailId, accountId)
    .run();
  return { accountId, accountEmailId };
}

async function setPrimaryEmailIfUnset(db, accountId, accountEmailId) {
  await db
    .prepare('UPDATE accounts SET primary_email_id = ? WHERE id = ? AND primary_email_id IS NULL')
    .bind(accountEmailId, accountId)
    .run();
}

export async function updateAccountLastSignin(db, accountId, nowMs) {
  await db
    .prepare('UPDATE accounts SET last_signin_at = ? WHERE id = ?')
    .bind(nowMs, accountId)
    .run();
}

export async function createSession(db, { idHash, accountId, nowMs, ttlMs = SESSION_TTL_MS, lastUserAgent = null, operatorLabel = null }) {
  await db
    .prepare('INSERT INTO sessions (id_hash, account_id, created_at, expires_at, last_active_at, last_user_agent, operator_label) VALUES (?, ?, ?, ?, ?, ?, ?)')
    .bind(idHash, accountId, nowMs, nowMs + ttlMs, nowMs, lastUserAgent, operatorLabel)
    .run();
}

export async function getSessionAccount(db, idHash) {
  return db
    .prepare('SELECT account_id, expires_at FROM sessions WHERE id_hash = ? AND revoked_at IS NULL')
    .bind(idHash)
    .first();
}

export async function bumpSessionActivity(db, { idHash, accountId, nowMs, ipEncrypted, userAgent }) {
  await db
    .prepare(
      `UPDATE sessions
       SET last_active_at = ?, last_ip_encrypted = ?, last_user_agent = ?
       WHERE id_hash = ? AND account_id = ? AND revoked_at IS NULL`
    )
    .bind(nowMs, ipEncrypted, userAgent, idHash, accountId)
    .run();
}

export async function listSessionsForAccount(db, accountId, nowMs = Date.now()) {
  const { results } = await db
    .prepare(
      `SELECT id_hash, created_at, last_active_at, last_ip_encrypted, last_user_agent, operator_label
       FROM sessions
       WHERE account_id = ? AND revoked_at IS NULL AND expires_at >= ?
       ORDER BY last_active_at DESC, id_hash DESC`
    )
    .bind(accountId, nowMs)
    .all();
  return results || [];
}

export async function revokeSession(db, { idHash, accountId, nowMs }) {
  await db
    .prepare('UPDATE sessions SET revoked_at = ? WHERE id_hash = ? AND account_id = ? AND revoked_at IS NULL')
    .bind(nowMs, idHash, accountId)
    .run();
}

export async function revokeOtherSessions(db, { accountId, currentIdHash, nowMs }) {
  await db
    .prepare('UPDATE sessions SET revoked_at = ? WHERE account_id = ? AND id_hash != ? AND revoked_at IS NULL')
    .bind(nowMs, accountId, currentIdHash)
    .run();
}

export async function countActiveSessions(db, accountId, nowMs = Date.now()) {
  const row = await db
    .prepare('SELECT COUNT(*) AS count FROM sessions WHERE account_id = ? AND revoked_at IS NULL AND expires_at >= ?')
    .bind(accountId, nowMs)
    .first();
  return row?.count || 0;
}

export async function insertDispatchToken(db, { tokenHash, accountId, nowMs }) {
  await db
    .prepare('INSERT INTO account_dispatch_tokens (token_hash, account_id, created_at) VALUES (?, ?, ?)')
    .bind(tokenHash, accountId, nowMs)
    .run();
}

export async function findActiveDispatchToken(db, tokenHash) {
  const row = await db
    .prepare('SELECT account_id FROM account_dispatch_tokens WHERE token_hash = ? AND revoked_at IS NULL')
    .bind(tokenHash)
    .first();
  return row || null;
}

export async function deleteSession(db, idHash) {
  await db.prepare('DELETE FROM sessions WHERE id_hash = ?').bind(idHash).run();
}

export async function hasAnyActivePasskey(db, accountId) {
  const row = await db
    .prepare(
      'SELECT 1 FROM passkey_credentials WHERE account_id = ? AND revoked_at IS NULL LIMIT 1'
    )
    .bind(accountId)
    .first();
  return row != null;
}

export async function countActivePasskeys(db, accountId) {
  const row = await db
    .prepare('SELECT COUNT(*) AS count FROM passkey_credentials WHERE account_id = ? AND revoked_at IS NULL')
    .bind(accountId)
    .first();
  return row?.count || 0;
}

export async function getAccountTransparencyRow(db, accountId) {
  const row = await db
    .prepare('SELECT id, created_at, last_signin_at FROM accounts WHERE id = ?')
    .bind(accountId)
    .first();
  return row || null;
}

export async function upsertOtp(db, { emailLowerHash, codeHash, nowMs, ttlMs }) {
  await db
    .prepare(
      `INSERT INTO otp_tokens (email_lower_hash, code_hash, expires_at, attempts, consumed, started_at)
       VALUES (?, ?, ?, 0, 0, ?)
       ON CONFLICT(email_lower_hash) DO UPDATE SET
         code_hash = excluded.code_hash,
         expires_at = excluded.expires_at,
         attempts = 0,
         consumed = 0,
         started_at = excluded.started_at`
    )
    .bind(emailLowerHash, codeHash, nowMs + ttlMs, nowMs)
    .run();
}

// Resolves true when exactly this hash/code pair was live and is now consumed.
// The caller already holds the address it hashed; nothing is read back.
export async function matchOtp(db, { emailLowerHash, codeHash, nowMs }) {
  const result = await db
    .prepare(
      `UPDATE otp_tokens
       SET consumed = 1
       WHERE email_lower_hash = ?
         AND code_hash = ?
         AND consumed = 0
         AND expires_at > ?`
    )
    .bind(emailLowerHash, codeHash, nowMs)
    .run();
  return result?.meta?.changes === 1;
}

export async function bumpOtpAttempts(db, { emailLowerHash, nowMs, maxAttempts }) {
  await db
    .prepare(
      `UPDATE otp_tokens
       SET
         attempts = attempts + 1,
         consumed = CASE WHEN attempts + 1 >= ? THEN 1 ELSE consumed END
       WHERE email_lower_hash = ?
         AND consumed = 0
         AND expires_at > ?`
    )
    .bind(maxAttempts, emailLowerHash, nowMs)
    .run();
}

export async function deleteOtp(db, { emailLowerHash, codeHash }) {
  await db
    .prepare('DELETE FROM otp_tokens WHERE email_lower_hash = ? AND code_hash = ?')
    .bind(emailLowerHash, codeHash)
    .run();
}

export async function bumpRateBucket(db, key, windowMs, nowMs) {
  await db
    .prepare(
      `INSERT INTO rate_buckets (key, count, window_start) VALUES (?, 1, ?)
       ON CONFLICT(key) DO UPDATE SET
         count = CASE
           WHEN rate_buckets.window_start + ? > ? THEN rate_buckets.count + 1
           ELSE 1
         END,
         window_start = CASE
           WHEN rate_buckets.window_start + ? > ? THEN rate_buckets.window_start
           ELSE ?
         END`
    )
    .bind(key, nowMs, windowMs, nowMs, windowMs, nowMs, nowMs)
    .run();
  const row = await db.prepare('SELECT count FROM rate_buckets WHERE key = ?').bind(key).first();
  return row?.count || 0;
}

export async function getRateBucketCount(db, key, windowMs, nowMs) {
  const row = await db
    .prepare('SELECT count, window_start FROM rate_buckets WHERE key = ?')
    .bind(key)
    .first();
  if (!row || row.window_start + windowMs <= nowMs) return 0;
  return row.count;
}

// --- Account deletion ---

export async function captureDeletionSnapshot(db, {
  operationId,
  snapshotEncrypted,
  snapshotDigest,
  frozenAt,
  holdStatement,
}) {
  const freeze = db
    .prepare(
      `UPDATE account_deletions
       SET phase = 'frozen', frozen_at = ?, snapshot_encrypted = ?, snapshot_digest = ?
       WHERE operation_id = ? AND phase = 'requested'`
    )
    .bind(frozenAt, snapshotEncrypted, snapshotDigest, operationId);
  const result = holdStatement ? (await db.batch([holdStatement, freeze]))[1] : await freeze.run();
  return result?.meta?.changes === 1;
}

export async function getActiveDeletionForAccount(db, accountId) {
  const row = await db
    .prepare(
      `SELECT * FROM account_deletions
       WHERE account_id = ? AND phase IN ('requested', 'frozen', 'purging')
       LIMIT 1`
    )
    .bind(accountId)
    .first();
  return row || null;
}

// A deletion the owner can still cancel: accepted, not yet purging, and inside
// its safety period. A fresh sign-in may reach the cancellation route only then.
export function deletionIsCancellable(deletion, nowMs) {
  return Boolean(deletion)
    && (deletion.phase === 'requested' || deletion.phase === 'frozen')
    && nowMs < deletion.cancellation_deadline_at;
}

export async function createDeletionProof(db, {
  tokenHash,
  accountId,
  sessionIdHash,
  purpose,
  method,
  issuedAt,
  expiresAt,
  otpCodeHash = null,
  passkeyChallenge = null,
  verified = false,
}) {
  await db
    .prepare(
      `INSERT INTO account_deletion_proofs (
         token_hash, account_id, session_id_hash, purpose, method, issued_at, expires_at,
         verified, consumed, attempt_count, otp_code_hash, passkey_challenge
       ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 0, ?, ?)`
    )
    .bind(
      tokenHash,
      accountId,
      sessionIdHash,
      purpose,
      method,
      issuedAt,
      expiresAt,
      verified ? 1 : 0,
      otpCodeHash,
      passkeyChallenge
    )
    .run();
}

export async function getLatestDeletionProof(db, {
  accountId,
  sessionIdHash,
  purpose,
  method,
  nowMs,
  verified,
}) {
  const clauses = [
    'account_id = ?',
    'session_id_hash = ?',
    'purpose = ?',
    'method = ?',
    'consumed = 0',
    'expires_at > ?',
  ];
  const values = [accountId, sessionIdHash, purpose, method, nowMs];
  if (verified !== undefined) {
    clauses.push('verified = ?');
    values.push(verified ? 1 : 0);
  }
  const row = await db
    .prepare(
      `SELECT * FROM account_deletion_proofs
       WHERE ${clauses.join(' AND ')}
       ORDER BY issued_at DESC
       LIMIT 1`
    )
    .bind(...values)
    .first();
  return row || null;
}

// The fresh-proof rule, in one place: a verified, unconsumed, unexpired OTP
// proof for this session and purpose, plus a passkey proof whenever the
// account has an active passkey. Moved here from deletion.js (2026-09-17,
// with the credential-change step-up) so passkey.js/emails.js/settings.js can call it for the
// credential-change purpose without a circular import back through
// deletion.js (which imports from passkey.js). Every purpose (delete, cancel,
// export, credential-change) pre-checks here. delete/cancel/export additionally
// consume the proof atomically at the point of mutation (liveDeletionProofGuard
// below, consumeFreshExportProofs); credential-change deliberately does not —
// it is a checked, non-consuming freshness window, not a single-use proof. Any
// change to this rule must stay in agreement with consumeFreshExportProofs;
// test/owner-export-foundation.test.js pins that the two agree.
export async function requireFreshProof(db, { accountId, sessionIdHash, purpose }) {
  const nowMs = Date.now();
  const passkeyRequired = await hasAnyActivePasskey(db, accountId);
  const otp = await getLatestDeletionProof(db, {
    accountId, sessionIdHash, purpose, method: 'otp', nowMs, verified: true,
  });
  const passkey = passkeyRequired
    ? await getLatestDeletionProof(db, {
      accountId, sessionIdHash, purpose, method: 'passkey', nowMs, verified: true,
    })
    : null;
  return {
    otpRequired: true,
    passkeyRequired,
    otpVerified: Boolean(otp),
    passkeyVerified: !passkeyRequired || Boolean(passkey),
    proofTokenHashes: [otp?.token_hash, passkey?.token_hash].filter(Boolean),
  };
}

export async function markDeletionProofVerified(db, { tokenHash, nowMs, signingCredentialId = null }) {
  const result = await db
    .prepare(
      `UPDATE account_deletion_proofs
       SET verified = 1, signing_credential_id = ?
       WHERE token_hash = ? AND verified = 0 AND consumed = 0 AND expires_at > ?`
    )
    .bind(signingCredentialId, tokenHash, nowMs)
    .run();
  return result?.meta?.changes === 1;
}

export async function bumpDeletionProofAttempts(db, { tokenHash, nowMs, maxAttempts }) {
  await db
    .prepare(
      `UPDATE account_deletion_proofs
       SET attempt_count = attempt_count + 1,
           consumed = CASE WHEN attempt_count + 1 >= ? THEN 1 ELSE consumed END
       WHERE token_hash = ? AND consumed = 0 AND expires_at > ?`
    )
    .bind(maxAttempts, tokenHash, nowMs)
    .run();
}

export async function getDeletionByStatusTokenHash(db, statusTokenHash) {
  const row = await db
    .prepare(
      `SELECT operation_id, account_id, phase, lease_token, cancellation_deadline_at, next_attempt_at,
              backup_empty_verified_at, stripe_purge_state, last_error_code, requested_at,
              signing_passkey_created_at, backup_schedule_version
       FROM account_deletions
       WHERE status_token_hash = ?
       LIMIT 1`
    )
    .bind(statusTokenHash)
    .first();
  return row || null;
}

export async function getCompletionVerifier(db, tokenHash) {
  const row = await db
    .prepare('SELECT token_hash, state, completed_at, expires_at FROM account_deletion_completions WHERE token_hash = ?')
    .bind(tokenHash)
    .first();
  return row || null;
}

export async function consumeProofsAndCreateDeletionRequest(db, {
  proofTokenHashes,
  accountId,
  sessionIdHash,
  operationId,
  statusTokenHash,
  requestedAt,
  cancellationDeadlineAt,
}) {
  const proofGuard = liveDeletionProofGuard(proofTokenHashes, {
    accountId,
    sessionIdHash,
    purpose: 'delete',
    nowMs: requestedAt,
  });
  const mutation = db
    .prepare(
      `INSERT INTO account_deletions (
         operation_id, account_id, phase, requested_at, cancellation_deadline_at,
         next_attempt_at, attempt_count, status_token_hash, backup_schedule_version, signing_passkey_created_at
       )
       SELECT ?, ?, 'requested', ?, ?, ?, 0, ?, 2, (
         SELECT c.created_at FROM account_deletion_proofs p
         JOIN passkey_credentials c ON c.credential_id = p.signing_credential_id AND c.account_id = p.account_id
         WHERE p.token_hash IN (${proofTokenHashes.map(() => '?').join(',') || 'NULL'})
           AND p.account_id = ? AND p.session_id_hash = ? AND p.purpose = 'delete'
           AND p.method = 'passkey' AND p.verified = 1 AND p.consumed = 0
           AND p.expires_at > ? AND c.revoked_at IS NULL
       )
       WHERE ${proofGuard.sql}`
    )
    .bind(
      operationId,
      accountId,
      requestedAt,
      cancellationDeadlineAt,
      requestedAt,
      statusTokenHash,
      ...proofTokenHashes, accountId, sessionIdHash, requestedAt,
      ...proofGuard.bindings,
    );
  const proofStatements = proofTokenHashes.map((tokenHash) => db
    .prepare(
      `UPDATE account_deletion_proofs
       SET consumed = 1
       WHERE token_hash = ? AND account_id = ? AND session_id_hash = ?
         AND purpose = 'delete' AND verified = 1 AND consumed = 0 AND expires_at > ?
         AND EXISTS (
           SELECT 1 FROM account_deletions
           WHERE operation_id = ? AND account_id = ? AND phase = 'requested' AND status_token_hash = ?
         )`
    )
    .bind(tokenHash, accountId, sessionIdHash, requestedAt, operationId, accountId, statusTokenHash));
  const results = await db.batch([mutation, ...proofStatements]);
  const created = results[0]?.meta?.changes === 1;
  const proofChanges = created && results.slice(1).every((result) => result?.meta?.changes === 1);
  return { proofChanges, created };
}

export async function consumeProofsAndCancelDeletionRequest(db, {
  proofTokenHashes,
  accountId,
  sessionIdHash,
  operationId,
  cancelledAt,
  nowMs,
}) {
  const proofGuard = liveDeletionProofGuard(proofTokenHashes, {
    accountId,
    sessionIdHash,
    purpose: 'cancel',
    nowMs,
  });
  const mutation = db
    .prepare(
      `UPDATE account_deletions
       SET phase = 'cancelled', cancelled_at = ?, lease_token = NULL, lease_expires_at = NULL,
           signing_passkey_created_at = NULL,
           backup_schedule_version = NULL,
           snapshot_encrypted = NULL, snapshot_digest = NULL
       WHERE operation_id = ? AND account_id = ?
         AND phase IN ('requested', 'frozen')
         AND lease_token IS NULL
         AND cancellation_deadline_at > ?
         AND ${proofGuard.sql}`
    )
    .bind(cancelledAt, operationId, accountId, nowMs, ...proofGuard.bindings);
  const proofStatements = proofTokenHashes.map((tokenHash) => db
    .prepare(
      `UPDATE account_deletion_proofs
       SET consumed = 1
       WHERE token_hash = ? AND account_id = ? AND session_id_hash = ?
         AND purpose = 'cancel' AND verified = 1 AND consumed = 0 AND expires_at > ?
         AND EXISTS (
           SELECT 1 FROM account_deletions
           WHERE operation_id = ? AND account_id = ?
             AND phase = 'cancelled' AND cancelled_at = ?
         )`
    )
    .bind(tokenHash, accountId, sessionIdHash, nowMs, operationId, accountId, cancelledAt));
  const discardHolds = db.prepare(`DELETE FROM spb_closure_backups WHERE operation_id=? AND EXISTS
    (SELECT 1 FROM account_deletions WHERE operation_id=? AND phase='cancelled' AND cancelled_at=?)`)
    .bind(operationId, operationId, cancelledAt);
  const results = await db.batch([mutation, ...proofStatements, discardHolds]);
  const cancelled = results[0]?.meta?.changes === 1;
  return {
    proofChanges: cancelled && results.slice(1, -1).every((result) => result?.meta?.changes === 1),
    cancelled,
  };
}

// Atomic consume for the export proof set. The pre-check is requireFreshProof
// (deletion.js), the single JS statement of the fresh-proof rule; this statement
// re-derives that rule inside the UPDATE (an OTP proof, plus a passkey proof iff
// an active passkey exists), consumes every eligible proof so none is left to
// fund a second download, and adds the two conditions the export must re-check
// at emission time: the session is still live and the account is not mid-purge.
// Deliberately SQL rather than a call to requireFreshProof: consume-and-revalidate
// in one statement is what makes a passkey added mid-request, a concurrent second
// download, or a session revoked after collection lose cleanly. Change the rule
// in both places; test/owner-export-foundation.test.js pins their agreement.
export async function consumeFreshExportProofs(db, {
  accountId,
  sessionIdHash,
  nowMs,
}) {
  const { results = [] } = await db.prepare(
    `WITH eligible AS MATERIALIZED (
       SELECT token_hash, method
       FROM account_deletion_proofs
       WHERE account_id = ?
         AND session_id_hash = ?
         AND purpose = 'export'
         AND verified = 1
         AND consumed = 0
         AND expires_at > ?
     ),
     proof_counts AS (
       SELECT
         SUM(CASE WHEN method = 'otp' THEN 1 ELSE 0 END) AS otp_count,
         SUM(CASE WHEN method = 'passkey' THEN 1 ELSE 0 END) AS passkey_count
       FROM eligible
     ),
     requirements AS (
       SELECT EXISTS (
         SELECT 1 FROM passkey_credentials
         WHERE account_id = ? AND revoked_at IS NULL
       ) AS passkey_required
     ),
     live_session AS (
       SELECT 1
       FROM sessions
       WHERE id_hash = ?
         AND account_id = ?
         AND revoked_at IS NULL
         AND expires_at > ?
     ),
     phase_check AS (
       SELECT 1
       WHERE NOT EXISTS (
         SELECT 1
         FROM account_deletions
         WHERE account_id = ?
           AND phase = 'purging'
       )
     ),
     authorized AS (
       SELECT 1
       FROM proof_counts, requirements, live_session, phase_check
       WHERE otp_count >= 1
         AND (passkey_required = 0 OR passkey_count >= 1)
     )
     UPDATE account_deletion_proofs
     SET consumed = 1
     WHERE token_hash IN (SELECT token_hash FROM eligible)
       AND EXISTS (SELECT 1 FROM authorized)
     RETURNING token_hash, method`
  ).bind(accountId, sessionIdHash, nowMs, accountId, sessionIdHash, accountId, nowMs, accountId).all();
  const methods = results.map((row) => row.method).sort();
  return {
    authorized: methods.length > 0,
    methods,
    proofTokenHashes: results.map((row) => row.token_hash),
  };
}

function liveDeletionProofGuard(proofTokenHashes, { accountId, sessionIdHash, purpose, nowMs }) {
  if (proofTokenHashes.length === 0) return { sql: '0', bindings: [] };
  const sql = proofTokenHashes.map(() => `EXISTS (
    SELECT 1 FROM account_deletion_proofs
    WHERE token_hash = ? AND account_id = ? AND session_id_hash = ?
      AND purpose = '${purpose}' AND verified = 1 AND consumed = 0 AND expires_at > ?
  )`).join(' AND ');
  const bindings = proofTokenHashes.flatMap((tokenHash) => [tokenHash, accountId, sessionIdHash, nowMs]);
  return { sql, bindings };
}

// --- Service handoffs ---

export async function insertServiceHandoff(db, {
  handoffHash,
  accountId,
  service,
  payloadEncrypted,
  createdAt,
  expiresAt,
}) {
  try {
    await db
      .prepare(
        `INSERT INTO service_handoffs (
           handoff_hash, account_id, service, payload_encrypted, created_at, expires_at
         ) VALUES (?, ?, ?, ?, ?, ?)`
      )
      .bind(handoffHash, accountId, service, payloadEncrypted, createdAt, expiresAt)
      .run();
    return { ok: true };
  } catch (error) {
    if (isUniqueViolation(error)) return { ok: false, reason: 'duplicate' };
    throw error;
  }
}

export async function consumeServiceHandoff(db, { handoffHash, nowMs, service }) {
  const row = await db
    .prepare(
      `UPDATE service_handoffs
       SET consumed_at = ?
       WHERE handoff_hash = ?
         AND service = ?
         AND consumed_at IS NULL
         AND expires_at > ?
         AND NOT EXISTS (
           SELECT 1 FROM account_deletions d
           WHERE d.account_id = service_handoffs.account_id
             AND d.phase IN ('requested', 'frozen', 'purging')
         )
       RETURNING payload_encrypted`
    )
    .bind(nowMs, handoffHash, service, nowMs)
    .first();
  return row || null;
}

// A live handoff's payload without consuming it, for a handoff whose answer can change while
// the journal waits (confidential processing waiting on a subscription). Same liveness as
// consumeServiceHandoff: unconsumed, unexpired, and no deletion in progress.
export async function peekServiceHandoff(db, { handoffHash, nowMs, service }) {
  const row = await db
    .prepare(
      `SELECT account_id, payload_encrypted
       FROM service_handoffs
       WHERE handoff_hash = ?
         AND service = ?
         AND consumed_at IS NULL
         AND expires_at > ?
         AND NOT EXISTS (
           SELECT 1 FROM account_deletions d
           WHERE d.account_id = service_handoffs.account_id
             AND d.phase IN ('requested', 'frozen', 'purging')
         )`
    )
    .bind(handoffHash, service, nowMs)
    .first();
  return row || null;
}

export async function findServiceHandoffStatus(db, { handoffHash, service }) {
  const row = await db
    .prepare(
      `SELECT account_id, expires_at, consumed_at, payload_encrypted
       FROM service_handoffs
       WHERE handoff_hash = ?
         AND service = ?`
    )
    .bind(handoffHash, service)
    .first();
  return row || null;
}

// The last turn-on this sign-in allowed for a service since a moment, collected or not.
export async function newestServiceHandoff(db, { accountId, service, sinceMs }) {
  const row = await db
    .prepare(
      `SELECT payload_encrypted, created_at, expires_at, consumed_at
       FROM service_handoffs
       WHERE account_id = ? AND service = ? AND created_at > ?
       ORDER BY created_at DESC, rowid DESC LIMIT 1`
    )
    .bind(accountId, service, sinceMs)
    .first();
  return row || null;
}

// --- Scout applications ---

export async function getScoutApplicationByAccount(db, { accountId }) {
  const row = await db
    .prepare(
      `SELECT account_id, status, use_case, data_acked_at, applied_at,
              approved_at, revoked_at, created_at, updated_at
       FROM scout_applications
       WHERE account_id = ?`
    )
    .bind(accountId)
    .first();
  return row || null;
}

export async function getScoutApplicationStatusByAccount(db, { accountId }) {
  const row = await db
    .prepare(
      `SELECT account_id, status
       FROM scout_applications
       WHERE account_id = ?`
    )
    .bind(accountId)
    .first();
  return row || null;
}

export async function listScoutApplications(db, { status }) {
  const sql = `SELECT sa.account_id, sa.status, sa.applied_at, sa.approved_at, sa.revoked_at,
                      pe.address_encrypted AS primary_address_encrypted
               FROM scout_applications sa
               LEFT JOIN accounts a ON a.id = sa.account_id
               LEFT JOIN account_emails pe ON pe.id = a.primary_email_id AND pe.account_id = a.id
               ${status !== undefined ? 'WHERE sa.status = ?' : ''}
               ORDER BY sa.created_at DESC, sa.account_id DESC`;
  const statement = db.prepare(sql);
  const { results } = status !== undefined
    ? await statement.bind(status).all()
    : await statement.all();
  return results || [];
}

export async function applyScoutPendingWithEvent(db, { accountId, useCase, dataAckedAt, nowMs }) {
  const correlationId = crypto.randomUUID();
  const results = await db.batch([
    db
      .prepare(
        `UPDATE scout_applications
         SET use_case = COALESCE(?2, scout_applications.use_case),
             data_acked_at = ?3,
             updated_at = ?4
         WHERE account_id = ?1
           AND status = 'pending'`
      )
      .bind(accountId, useCase, dataAckedAt, nowMs),
    db
      .prepare(
        `INSERT INTO scout_lifecycle_events (
           correlation_id, account_id, sequence, action, from_status, to_status,
           actor_kind, actor_principal, reason_code, occurred_at
         )
         SELECT
           ?2,
           ?1,
           COALESCE(
             (SELECT MAX(sequence) FROM scout_lifecycle_events WHERE account_id = ?1),
             0
           ) + 1,
           'apply',
           'absent',
           'pending',
           'owner',
           ?1,
           'owner_application',
           ?3
         WHERE NOT EXISTS (
           SELECT 1 FROM scout_applications WHERE account_id = ?1
         )
         RETURNING correlation_id`
      )
      .bind(accountId, correlationId, nowMs),
    db
      .prepare(
        `INSERT INTO scout_applications (
           account_id, status, use_case, data_acked_at, applied_at, created_at, updated_at
         )
         SELECT ?1, 'pending', ?2, ?3, ?4, ?4, ?4
         WHERE NOT EXISTS (
           SELECT 1 FROM scout_applications WHERE account_id = ?1
         )`
      )
      .bind(accountId, useCase, dataAckedAt, nowMs),
  ]);
  const returnedCorrelationId = results?.[1]?.results?.[0]?.correlation_id || null;
  return { transitioned: returnedCorrelationId !== null, correlationId: returnedCorrelationId };
}

export async function transitionScoutStatusWithEvent(db, {
  accountId,
  action,
  fromStatus,
  toStatus,
  actorKind,
  actorPrincipal,
  reasonCode,
  nowMs,
}) {
  let eventSql;
  let statusSql;
  if (action === 'preapprove' && fromStatus === 'absent' && toStatus === 'approved') {
    eventSql = `INSERT INTO scout_lifecycle_events (
                  correlation_id, account_id, sequence, action, from_status, to_status,
                  actor_kind, actor_principal, reason_code, occurred_at
                )
                SELECT
                  ?2,
                  ?1,
                  COALESCE((SELECT MAX(sequence) FROM scout_lifecycle_events WHERE account_id = ?1), 0) + 1,
                  'preapprove',
                  'absent',
                  'approved',
                  ?3,
                  ?4,
                  ?5,
                  ?6
                WHERE NOT EXISTS (
                  SELECT 1 FROM scout_applications WHERE account_id = ?1
                )
                RETURNING correlation_id`;
    statusSql = `INSERT INTO scout_applications (
                   account_id, status, applied_at, approved_at, created_at, updated_at
                 )
                 SELECT ?1, 'approved', NULL, ?2, ?2, ?2
                 WHERE NOT EXISTS (
                   SELECT 1 FROM scout_applications WHERE account_id = ?1
                 )`;
  } else if (action === 'preapprove' && fromStatus === 'pending' && toStatus === 'approved') {
    eventSql = `INSERT INTO scout_lifecycle_events (
                  correlation_id, account_id, sequence, action, from_status, to_status,
                  actor_kind, actor_principal, reason_code, occurred_at
                )
                SELECT
                  ?2,
                  ?1,
                  COALESCE((SELECT MAX(sequence) FROM scout_lifecycle_events WHERE account_id = ?1), 0) + 1,
                  'preapprove',
                  'pending',
                  'approved',
                  ?3,
                  ?4,
                  ?5,
                  ?6
                WHERE EXISTS (
                  SELECT 1 FROM scout_applications WHERE account_id = ?1 AND status = 'pending'
                )
                RETURNING correlation_id`;
    statusSql = `UPDATE scout_applications
                 SET status = 'approved',
                     approved_at = ?2,
                     revoked_at = NULL,
                     updated_at = ?2
                 WHERE account_id = ?1
                   AND status = 'pending'`;
  } else if (action === 'preapprove' && fromStatus === 'revoked' && toStatus === 'approved') {
    eventSql = `INSERT INTO scout_lifecycle_events (
                  correlation_id, account_id, sequence, action, from_status, to_status,
                  actor_kind, actor_principal, reason_code, occurred_at
                )
                SELECT
                  ?2,
                  ?1,
                  COALESCE((SELECT MAX(sequence) FROM scout_lifecycle_events WHERE account_id = ?1), 0) + 1,
                  'preapprove',
                  'revoked',
                  'approved',
                  ?3,
                  ?4,
                  ?5,
                  ?6
                WHERE EXISTS (
                  SELECT 1 FROM scout_applications WHERE account_id = ?1 AND status = 'revoked'
                )
                RETURNING correlation_id`;
    statusSql = `UPDATE scout_applications
                 SET status = 'approved',
                     approved_at = ?2,
                     revoked_at = NULL,
                     updated_at = ?2
                 WHERE account_id = ?1
                   AND status = 'revoked'`;
  } else if (action === 'approve' && fromStatus === 'pending' && toStatus === 'approved') {
    eventSql = `INSERT INTO scout_lifecycle_events (
                  correlation_id, account_id, sequence, action, from_status, to_status,
                  actor_kind, actor_principal, reason_code, occurred_at
                )
                SELECT
                  ?2,
                  ?1,
                  COALESCE((SELECT MAX(sequence) FROM scout_lifecycle_events WHERE account_id = ?1), 0) + 1,
                  'approve',
                  'pending',
                  'approved',
                  ?3,
                  ?4,
                  ?5,
                  ?6
                WHERE EXISTS (
                  SELECT 1 FROM scout_applications WHERE account_id = ?1 AND status = 'pending'
                )
                RETURNING correlation_id`;
    statusSql = `UPDATE scout_applications
                 SET status = 'approved',
                     approved_at = ?2,
                     revoked_at = NULL,
                     updated_at = ?2
                 WHERE account_id = ?1
                   AND status = 'pending'`;
  } else if (action === 'revoke' && fromStatus === 'pending' && toStatus === 'revoked') {
    eventSql = `INSERT INTO scout_lifecycle_events (
                  correlation_id, account_id, sequence, action, from_status, to_status,
                  actor_kind, actor_principal, reason_code, occurred_at
                )
                SELECT
                  ?2,
                  ?1,
                  COALESCE((SELECT MAX(sequence) FROM scout_lifecycle_events WHERE account_id = ?1), 0) + 1,
                  'revoke',
                  'pending',
                  'revoked',
                  ?3,
                  ?4,
                  ?5,
                  ?6
                WHERE EXISTS (
                  SELECT 1 FROM scout_applications WHERE account_id = ?1 AND status = 'pending'
                )
                RETURNING correlation_id`;
    statusSql = `UPDATE scout_applications
                 SET status = 'revoked',
                     revoked_at = ?2,
                     updated_at = ?2
                 WHERE account_id = ?1
                   AND status = 'pending'`;
  } else if (action === 'revoke' && fromStatus === 'approved' && toStatus === 'revoked') {
    eventSql = `INSERT INTO scout_lifecycle_events (
                  correlation_id, account_id, sequence, action, from_status, to_status,
                  actor_kind, actor_principal, reason_code, occurred_at
                )
                SELECT
                  ?2,
                  ?1,
                  COALESCE((SELECT MAX(sequence) FROM scout_lifecycle_events WHERE account_id = ?1), 0) + 1,
                  'revoke',
                  'approved',
                  'revoked',
                  ?3,
                  ?4,
                  ?5,
                  ?6
                WHERE EXISTS (
                  SELECT 1 FROM scout_applications WHERE account_id = ?1 AND status = 'approved'
                )
                RETURNING correlation_id`;
    statusSql = `UPDATE scout_applications
                 SET status = 'revoked',
                     revoked_at = ?2,
                     updated_at = ?2
                 WHERE account_id = ?1
                   AND status = 'approved'`;
  } else {
    throw new Error('unsupported Scout lifecycle transition');
  }

  const correlationId = crypto.randomUUID();
  const results = await db.batch([
    db.prepare(eventSql).bind(accountId, correlationId, actorKind, actorPrincipal, reasonCode, nowMs),
    db.prepare(statusSql).bind(accountId, nowMs),
  ]);
  const returnedCorrelationId = results?.[0]?.results?.[0]?.correlation_id || null;
  return { transitioned: returnedCorrelationId !== null, correlationId: returnedCorrelationId };
}

export async function getScoutLifecycleMaxSequence(db, accountId) {
  const row = await db
    .prepare(
      `SELECT COALESCE(MAX(sequence), 0) AS max_sequence
       FROM scout_lifecycle_events
       WHERE account_id = ?1`
    )
    .bind(accountId)
    .first();
  return Number(row?.max_sequence ?? 0);
}

export async function listScoutLifecycleEvents(db, accountId, { maxSequence, limit }) {
  const { results } = await db
    .prepare(
      `SELECT correlation_id, sequence, action, from_status, to_status,
              actor_kind, actor_principal, reason_code, occurred_at
       FROM scout_lifecycle_events
       WHERE account_id = ?1
         AND sequence <= ?2
       ORDER BY sequence DESC
       LIMIT ?3`
    )
    .bind(accountId, maxSequence, limit)
    .all();
  return results || [];
}

export async function setScoutApplicationDataAcked(db, { accountId, nowMs }) {
  await db
    .prepare(
      `UPDATE scout_applications
       SET data_acked_at = ?,
           updated_at = ?
       WHERE account_id = ?
         AND status = 'approved'
         AND data_acked_at IS NULL`
    )
    .bind(nowMs, nowMs, accountId)
    .run();
}

// --- Billing entitlements ---

export async function getEntitlement(db, { accountId, service }) {
  const row = await db
    .prepare(
      `SELECT account_id, service, status, current_period_end, source, source_ref,
              cancel_at_period_end, legacy_free_preserved, enabled_at, updated_at
       FROM entitlements
       WHERE account_id = ? AND service = ?`
    )
    .bind(accountId, service)
    .first();
  return row || null;
}

export async function listEntitlementsForAccount(db, { accountId }) {
  const { results } = await db
    .prepare(
      `SELECT service, status, source
       FROM entitlements
       WHERE account_id = ?`
    )
    .bind(accountId)
    .all();
  return results ?? [];
}

export async function billingSnapshot(db, accountId) {
  const { results } = await db.prepare(
    'SELECT service, status, source, source_ref, updated_at FROM entitlements WHERE account_id = ?'
  ).bind(accountId).all();
  return results;
}

// An end for A cannot lapse B, but it must invalidate a read of A still
// in flight against B. Advance only the reconciliation timestamp in that case.
export async function invalidateReplacedSubscription(db, { accountId, service, subscriptionRef, nowMs }) {
  const result = await db.prepare(
    `UPDATE entitlements SET updated_at = MAX(updated_at + 1, ?)
     WHERE account_id = ? AND service = ? AND source_ref IS NOT NULL AND source_ref <> ?`
  ).bind(nowMs, accountId, service, subscriptionRef).run();
  return result.meta.changes > 0;
}

export class EntitlementChanged extends Error {}

export async function upsertEntitlement(db, {
  accountId,
  service,
  status,
  currentPeriodEnd,
  source,
  sourceRef,
  cancelAtPeriodEnd = null,
  legacyFreePreserved = null,
  guard,
  nowMs,
}) {
  const enabledAt = status === 'active' ? nowMs : null;
  const cancelFlag = cancelAtPeriodEnd == null ? null : Number(Boolean(cancelAtPeriodEnd));
  const preservedFlag = legacyFreePreserved == null ? null : Number(Boolean(legacyFreePreserved));
  // An event can lose a race while reading Stripe. Compare the row and the
  // customer mapping in the write itself, including when no row existed.
  const conditions = [];
  const args = [];
  if (guard) {
    if (guard.customer) {
      conditions.push('EXISTS (SELECT 1 FROM stripe_customers WHERE stripe_customer_id = ? AND account_id = ?)');
      args.push(guard.customer, accountId);
    }
    const prior = guard.prior;
    if (prior) {
      conditions.push(`EXISTS (SELECT 1 FROM entitlements WHERE account_id = ? AND service = ?
        AND updated_at = ? AND status = ? AND source = ? AND source_ref IS ?)`);
      args.push(accountId, service, prior.updated_at, prior.status, prior.source, prior.source_ref);
    } else {
      conditions.push('NOT EXISTS (SELECT 1 FROM entitlements WHERE account_id = ? AND service = ?)');
      args.push(accountId, service);
    }
  }
  const result = await db
    .prepare(
      `INSERT INTO entitlements (
         account_id, service, status, current_period_end, source, source_ref,
         cancel_at_period_end, legacy_free_preserved, enabled_at, updated_at
       ) SELECT ?, ?, ?, ?, ?, ?, COALESCE(?, 0), COALESCE(?, 0), ?, ?
       WHERE EXISTS (SELECT 1 FROM accounts WHERE id = ?)
       ${conditions.map((condition) => 'AND ' + condition).join(' ')}
       ON CONFLICT(account_id, service) DO UPDATE SET
         status = excluded.status,
         current_period_end = COALESCE(excluded.current_period_end, entitlements.current_period_end),
         source = excluded.source,
         source_ref = COALESCE(excluded.source_ref, entitlements.source_ref),
         cancel_at_period_end = COALESCE(?, entitlements.cancel_at_period_end),
         legacy_free_preserved = COALESCE(?, entitlements.legacy_free_preserved),
         enabled_at = COALESCE(entitlements.enabled_at, excluded.enabled_at),
         updated_at = MAX(entitlements.updated_at + 1, excluded.updated_at)`
    )
    .bind(
      accountId,
      service,
      status,
      currentPeriodEnd,
      source,
      sourceRef,
      cancelFlag,
      preservedFlag,
      enabledAt,
      nowMs,
      accountId,
      ...args,
      cancelFlag,
      preservedFlag
    )
    .run();
  if (guard && !result.meta.changes) throw new EntitlementChanged('subscription changed during reconciliation');
}

// A sign-in can hold several Stripe customers: each checkout with no session makes its own. This
// one stands for the sign-in where any will do, and prefers one its owner made signed in. Anything
// acting on one subscription asks stripeCustomerForSubscription instead.
export async function getStripeCustomerByAccount(db, { accountId }) {
  const row = await db
    .prepare(
      `SELECT account_id, stripe_customer_id, created_at
       FROM stripe_customers
       WHERE account_id = ?
       ORDER BY guest, created_at DESC, stripe_customer_id`
    )
    .bind(accountId)
    .first();
  return row || null;
}

// The customer a signed-in checkout may reuse. One made with no session holds a card nobody proved
// was this sign-in's owner's, so it is never offered back.
export async function getCheckoutStripeCustomer(db, { accountId }) {
  const row = await db
    .prepare(
      `SELECT account_id, stripe_customer_id, created_at
       FROM stripe_customers
       WHERE account_id = ? AND guest = 0
       ORDER BY created_at DESC, stripe_customer_id`
    )
    .bind(accountId)
    .first();
  return row || null;
}

export async function listStripeCustomersByAccount(db, { accountId }) {
  const { results } = await db
    .prepare(
      `SELECT account_id, stripe_customer_id, created_at, guest
       FROM stripe_customers
       WHERE account_id = ?
       ORDER BY guest, created_at DESC, stripe_customer_id`
    )
    .bind(accountId)
    .all();
  return results || [];
}

export async function getAccountByStripeCustomer(db, { stripeCustomerId }) {
  const row = await db
    .prepare(
      `SELECT account_id, stripe_customer_id, created_at
       FROM stripe_customers
       WHERE stripe_customer_id = ?`
    )
    .bind(stripeCustomerId)
    .first();
  return row || null;
}

// A customer stays with the sign-in that first recorded it.
export async function upsertStripeCustomer(db, { accountId, stripeCustomerId, nowMs, guest = false }) {
  await db
    .prepare(
      `INSERT INTO stripe_customers (account_id, stripe_customer_id, created_at, guest)
       SELECT ?, ?, ?, ? WHERE EXISTS (SELECT 1 FROM accounts WHERE id = ?)
       ON CONFLICT(stripe_customer_id) DO NOTHING`
    )
    .bind(accountId, stripeCustomerId, nowMs, guest ? 1 : 0, accountId)
    .run();
}

// An instance id belongs to one account at a time. A consent for an instance that a different
// account already holds is refused while that account is active; an account under deletion no
// longer holds it, and a finished deletion has already removed its binding. `table` is one of
// the binding tables below and is never request input. Each writer returns whether it wrote.
function otherActiveBindingSql(table, instance = '?', account = '?') {
  return `EXISTS (
    SELECT 1 FROM ${table} other
    WHERE other.instance_id = ${instance} AND other.account_id != ${account}
      AND NOT EXISTS (
        SELECT 1 FROM account_deletions d
        WHERE d.account_id = other.account_id AND d.phase IN ('requested', 'frozen', 'purging')
      )
  )`;
}

const SERVICE_BINDING_TABLES = {
  spl: 'spl_bindings',
  spb: 'spb_bindings',
  spp: 'spp_bindings',
  sme: 'sme_bindings',
};

export async function accountHoldsServiceBinding(db, service, accountId, instanceId) {
  const table = SERVICE_BINDING_TABLES[service];
  if (!table) return false;
  const row = await db
    .prepare(`SELECT 1 FROM ${table} WHERE account_id = ? AND instance_id = ?`)
    .bind(accountId, instanceId)
    .first();
  return Boolean(row);
}

export async function upsertSplBinding(db, { accountId, instanceId, nowMs }) {
  const result = await db
    .prepare(
      `INSERT INTO spl_bindings (account_id, instance_id, created_at, last_seen_at)
       SELECT ?, ?, ?, ?
       WHERE NOT ${otherActiveBindingSql('spl_bindings')}
       ON CONFLICT(account_id, instance_id) DO UPDATE SET
         last_seen_at = excluded.last_seen_at`
    )
    .bind(accountId, instanceId, nowMs, nowMs, instanceId, accountId)
    .run();
  return result.meta.changes > 0;
}

export async function upsertSmeBinding(db, {
  accountId,
  instanceId,
  nowMs,
  consentAckedAt,
  consentDisclosureVersion,
}) {
  const result = await db
    .prepare(
      `INSERT INTO sme_bindings (
         account_id, instance_id, created_at, last_seen_at,
         consent_acked_at, consent_disclosure_version
       ) SELECT ?, ?, ?, ?, ?, ?
       WHERE NOT ${otherActiveBindingSql('sme_bindings')}
       ON CONFLICT(account_id, instance_id) DO UPDATE SET
         last_seen_at = excluded.last_seen_at,
         consent_acked_at = excluded.consent_acked_at,
         consent_disclosure_version = excluded.consent_disclosure_version`
    )
    .bind(accountId, instanceId, nowMs, nowMs, consentAckedAt, consentDisclosureVersion, instanceId, accountId)
    .run();
  return result.meta.changes > 0;
}

export async function findUniqueSmeBindingAccount(db, instanceId) {
  const { results } = await db
    .prepare('SELECT account_id FROM sme_bindings WHERE instance_id = ?')
    .bind(instanceId)
    .all();
  if (!results || results.length !== 1) return null;
  return { accountId: results[0].account_id };
}

export async function getMcpBridgeBinding(db, { accountId, instanceId }) {
  const row = await db
    .prepare(
      `SELECT label, acme_account_uri, acme_account_pinned_at, acme_account_replaced_at,
              dns_lease_generation, dns_lease_expires_at, dns_verification_state,
              dns_verified_at, dns_verified_uri, dns_verified_addresses
       FROM mcp_bridge_bindings
       WHERE account_id = ? AND instance_id = ?`
    )
    .bind(accountId, instanceId)
    .first();
  return row || null;
}

export async function listMcpBridgeBindingLabels(db) {
  const { results } = await db
    .prepare('SELECT label FROM mcp_bridge_bindings')
    .all();
  return (results || []).map((row) => row.label);
}

export async function listMcpBridgeHostnameLedgerLabels(db) {
  const { results } = await db
    .prepare('SELECT label FROM mcp_bridge_hostname_ledger')
    .all();
  return (results || []).map((row) => row.label);
}

export async function getMcpBridgeBindingLabel(db, label) {
  const row = await db
    .prepare('SELECT label FROM mcp_bridge_bindings WHERE label = ?')
    .bind(label)
    .first();
  return row?.label ?? null;
}

export async function stampSmeJournalUpdateRefused(db, { accountId, instanceId, nowMs }) {
  const result = await db
    .prepare(
      `UPDATE sme_bindings
       SET journal_update_refused_at = ?
       WHERE account_id = ? AND instance_id = ?`
    )
    .bind(nowMs, accountId, instanceId)
    .run();
  return result.meta.changes > 0;
}

export async function clearSmeJournalUpdateRefused(db, { accountId, instanceId }) {
  const result = await db
    .prepare(
      `UPDATE sme_bindings
       SET journal_update_refused_at = NULL
       WHERE account_id = ? AND instance_id = ? AND journal_update_refused_at IS NOT NULL`
    )
    .bind(accountId, instanceId)
    .run();
  return result.meta.changes > 0;
}

export async function getSmeJournalUpdateRefusedByAccount(db, accountId) {
  const { results } = await db
    .prepare('SELECT journal_update_refused_at FROM sme_bindings WHERE account_id = ? AND journal_update_refused_at IS NOT NULL')
    .bind(accountId)
    .all();
  return (results || []).map((row) => row.journal_update_refused_at);
}

export async function setMcpBridgeFirstPin(db, { accountId, instanceId, accountUri, nowMs }) {
  const result = await db
    .prepare(
      `UPDATE mcp_bridge_bindings
       SET acme_account_uri = ?,
           acme_account_pinned_at = ?
       WHERE account_id = ? AND instance_id = ? AND acme_account_uri IS NULL`
    )
    .bind(accountUri, nowMs, accountId, instanceId)
    .run();
  return result.meta.changes > 0;
}

export async function replaceMcpBridgePin(db, { accountId, instanceId, newAccountUri, oldAccountUri, nowMs }) {
  const result = await db
    .prepare(
      `UPDATE mcp_bridge_bindings
       SET acme_account_uri = ?,
           acme_account_replaced_at = ?
       WHERE account_id = ? AND instance_id = ? AND acme_account_uri = ?`
    )
    .bind(newAccountUri, nowMs, accountId, instanceId, oldAccountUri)
    .run();
  return result.meta.changes > 0;
}

export async function takeMcpBridgeDnsLease(db, { accountId, instanceId, nowMs, leaseDurationMs = 30000 }) {
  const leaseExpiresAt = nowMs + leaseDurationMs;
  const result = await db
    .prepare(
      `UPDATE mcp_bridge_bindings
       SET dns_lease_generation = COALESCE(dns_lease_generation, 0) + 1,
           dns_lease_expires_at = ?,
           dns_verification_state = NULL,
           dns_verified_at = NULL,
           dns_verified_uri = NULL,
           dns_verified_addresses = NULL
       WHERE account_id = ?
         AND instance_id = ?
         AND (dns_lease_expires_at IS NULL OR dns_lease_expires_at <= ?)
       RETURNING dns_lease_generation, dns_lease_expires_at, acme_account_uri`
    )
    .bind(leaseExpiresAt, accountId, instanceId, nowMs)
    .all();

  const changes = result?.meta?.changes;
  if (typeof changes === 'number' && changes > 0 && Array.isArray(result?.results) && result.results.length > 0) {
    const row = result.results[0];
    return {
      ok: true,
      generation: row.dns_lease_generation,
      expiresAt: row.dns_lease_expires_at,
      acmeAccountUri: row.acme_account_uri,
    };
  }
  return { ok: false };
}

export async function releaseMcpBridgeDnsLease(db, { accountId, instanceId, leaseGeneration }) {
  const result = await db
    .prepare(
      `UPDATE mcp_bridge_bindings
       SET dns_lease_expires_at = NULL
       WHERE account_id = ?
         AND instance_id = ?
         AND dns_lease_generation = ?`
    )
    .bind(accountId, instanceId, leaseGeneration)
    .run();
  return result.meta.changes > 0;
}

export async function commitMcpBridgeProvisionalVerification(db, { accountId, instanceId, leaseGeneration, verifiedUri, verifiedAddressesJson, nowMs }) {
  const result = await db
    .prepare(
      `UPDATE mcp_bridge_bindings
       SET dns_verification_state = 'provisional',
           dns_verified_at = ?,
           dns_verified_uri = ?,
           dns_verified_addresses = ?,
           dns_lease_expires_at = NULL
       WHERE account_id = ?
         AND instance_id = ?
         AND dns_lease_generation = ?
         AND acme_account_uri = ?`
    )
    .bind(nowMs, verifiedUri, verifiedAddressesJson, accountId, instanceId, leaseGeneration, verifiedUri)
    .run();
  return result.meta.changes > 0;
}

export async function confirmRefreshMcpBridgeVerification(db, { accountId, instanceId, leaseGeneration, verifiedUri, verifiedAddressesJson, nowMs }) {
  const result = await db
    .prepare(
      `UPDATE mcp_bridge_bindings
       SET dns_verification_state = 'confirmed',
           dns_verified_at = ?
       WHERE account_id = ?
         AND instance_id = ?
         AND dns_lease_generation = ?
         AND dns_verified_uri = ?
         AND dns_verified_addresses = ?
         AND acme_account_uri = ?`
    )
    .bind(nowMs, accountId, instanceId, leaseGeneration, verifiedUri, verifiedAddressesJson, verifiedUri)
    .run();
  return result.meta.changes > 0;
}

export async function claimSolstoneMeDnsCapacityAlert(db, { nowMs }) {
  try {
    const result = await db
      .prepare(
        `INSERT INTO solstone_me_dns_capacity_alerts (slot, alerted_at)
         VALUES ('capacity', ?)
         ON CONFLICT(slot) DO UPDATE SET alerted_at = excluded.alerted_at
         WHERE solstone_me_dns_capacity_alerts.alerted_at <= ?`
      )
      .bind(nowMs, nowMs - 86400000)
      .run();
    return typeof result?.meta?.changes === 'number' && result.meta.changes > 0;
  } catch {
    return false;
  }
}

export async function reserveMcpBridgeBinding(db, { accountId, instanceId, label, nowMs }) {
  await db.batch([
    db
      .prepare('INSERT INTO mcp_bridge_hostname_ledger (label, created_at) VALUES (?, ?)')
      .bind(label, nowMs),
    db
      .prepare(
        `INSERT INTO mcp_bridge_bindings (account_id, instance_id, label, created_at)
         VALUES (?, ?, ?, ?)`
      )
      .bind(accountId, instanceId, label, nowMs),
  ]);
}

export async function upsertSpbBinding(db, { accountId, instanceId, tokenHash, nowMs, handoff, allowReplacement = false, repositoryGeneration = null, reclaim = null, serving = true }) {
  // Turning backup on again without a subscription doesn't move the date the copy is deleted:
  // only a sign-in that is served starts clean.
  const statement = db.prepare(
    `INSERT INTO spb_bindings (account_id, instance_id, created_at, last_seen_at, token_hash, lapsed_at)
     SELECT ?1, ?2, ?3, ?3, ?4, NULL
     WHERE (?5 IS NULL OR EXISTS (
       SELECT 1 FROM spb_closure_backups h
       WHERE h.id = ?5 AND h.prefix = ?6 AND h.instance_id = ?2
         AND h.available_until > ?3 AND h.lease_id IS NULL
         AND EXISTS (SELECT 1 FROM entitlements t WHERE t.account_id = ?1 AND t.service = 'spb_hosted'
              AND (t.status = 'active' OR (t.status = 'past_due' AND coalesce(t.current_period_end, 0) + ?8 >= ?9)))
         AND EXISTS (SELECT 1 FROM json_each(h.mailbox_hashes) WHERE value = ?7)
         AND EXISTS (SELECT 1 FROM account_emails WHERE account_id = ?1 AND address_lower_hash = ?7 AND verified_at IS NOT NULL)
         AND NOT EXISTS (SELECT 1 FROM spb_bindings WHERE account_id = ?1 AND instance_id = ?2)))
       AND NOT EXISTS (SELECT 1 FROM spb_bindings original JOIN account_deletions closing ON closing.account_id = original.account_id
         WHERE original.instance_id = ?2 AND original.account_id <> ?1 AND closing.phase = 'requested')
       AND NOT EXISTS (SELECT 1 FROM spb_closure_backups h
         WHERE h.instance_id = ?2 AND h.available_until > ?3 AND h.id IS NOT ?5
           AND NOT EXISTS (SELECT 1 FROM spb_bindings mine WHERE mine.account_id = ?1 AND mine.instance_id = h.instance_id))
       AND NOT ${otherActiveBindingSql('spb_bindings', '?2', '?1')}
       AND (SELECT repository_generation FROM spb_enrollments WHERE account_id = ?1 AND instance_id = ?2) IS ?10
       AND NOT EXISTS (SELECT 1 FROM spb_erasures WHERE account_id = ?1 AND instance_id = ?2 AND verified_at IS NULL)
       AND NOT EXISTS (SELECT 1 FROM account_deletions WHERE account_id = ?1 AND phase IN ('requested','frozen','purging'))
     ON CONFLICT(account_id, instance_id) DO UPDATE SET
       token_hash = excluded.token_hash, last_seen_at = excluded.last_seen_at,
       lapsed_at = CASE WHEN ?12 THEN NULL ELSE spb_bindings.lapsed_at END
     WHERE ?11`
  ).bind(
    accountId, instanceId, nowMs, tokenHash, reclaim?.id ?? null, reclaim?.prefix ?? null,
    reclaim?.mailbox ?? null, reclaim?.graceSeconds ?? 0, Math.floor(nowMs / 1000),
    repositoryGeneration, allowReplacement ? 1 : 0, serving ? 1 : 0,
  );
  const enrollment = db.prepare(
    `INSERT INTO spb_enrollments (account_id, instance_id, first_enrolled_at)
     SELECT b.account_id, b.instance_id,
       CASE WHEN EXISTS (SELECT 1 FROM spb_sweep_audit s
                         WHERE s.account_id = b.account_id AND s.instance_id = b.instance_id)
            THEN NULL ELSE b.created_at END
     FROM spb_bindings b WHERE b.account_id = ? AND b.instance_id = ? AND b.token_hash = ?
     ON CONFLICT(account_id, instance_id) DO NOTHING`
  ).bind(accountId, instanceId, tokenHash);
  const writes = [statement, enrollment];
  if (handoff) writes.push(bindingHandoffStatement(db, 'spb', { accountId, instanceId, tokenHash, handoff }));
  if (reclaim) {
    const granted = 'EXISTS (SELECT 1 FROM spb_bindings WHERE account_id=? AND instance_id=? AND token_hash=?)';
    const identity = [accountId,instanceId,tokenHash];
    writes.push(
      db.prepare(`INSERT INTO spb_reconnected_roots(account_id,instance_id,generation,prefix,original_started_at)
        SELECT ?,?,?,prefix,original_started_at FROM spb_closure_backups WHERE id=? AND ${granted}`)
        .bind(accountId,instanceId,repositoryGeneration ?? '',reclaim.id,...identity),
      // A credential registered on another sign-in never predates this
      // repository's trust relationship with its original sign-in.
      db.prepare(`UPDATE spb_enrollments SET first_enrolled_at=NULL WHERE account_id=? AND instance_id=? AND ${granted}`)
        .bind(accountId,instanceId,...identity),
      db.prepare(`DELETE FROM spb_closure_backups WHERE id=? AND ${granted}`).bind(reclaim.id,...identity),
    );
  }
  const results = await db.batch(writes);
  return results[0].meta.changes > 0 && (!handoff || results[2].meta.changes > 0);
}

// Credential replacement and delivery commit together. A duplicate handoff INSERT
// fails the D1 transaction and rolls back the binding write, including an upsert.
// A refused binding must not leave a handoff carrying an unusable credential.
async function runBindingWrite(db, statement, service, { accountId, instanceId, tokenHash, handoff }) {
  if (!handoff) return (await statement.run()).meta.changes > 0;
  const delivery = bindingHandoffStatement(db, service, { accountId, instanceId, tokenHash, handoff });
  const results = await db.batch([statement, delivery]);
  return results[0].meta.changes > 0 && results[1].meta.changes > 0;
}

function bindingHandoffStatement(db, service, { accountId, instanceId, tokenHash, handoff }) {
  return db.prepare(
    `INSERT INTO service_handoffs (
       handoff_hash, account_id, service, payload_encrypted, created_at, expires_at
     ) SELECT ?, ?, ?, ?, ?, ?
     WHERE EXISTS (SELECT 1 FROM ${service}_bindings
       WHERE account_id = ? AND instance_id = ? AND token_hash = ?)`
  ).bind(
    handoff.handoffHash, accountId, service, handoff.payloadEncrypted, handoff.createdAt, handoff.expiresAt,
    accountId, instanceId, tokenHash
  );
}

export async function rotateSpbBindingToken(db, { accountId, instanceId, tokenHash, nowMs, handoff }) {
  const statements = [
    db
      .prepare(
        `INSERT INTO spb_retired_tokens (token_hash, account_id, instance_id, retired_at)
         SELECT token_hash, account_id, instance_id, ?3
         FROM spb_bindings
         WHERE account_id = ?1 AND instance_id = ?2 AND token_hash IS NOT NULL
         ON CONFLICT(token_hash) DO NOTHING`
      )
      .bind(accountId, instanceId, nowMs),
    db
      .prepare(
        `UPDATE spb_bindings
         SET token_hash = ?, last_seen_at = ?, lapsed_at = NULL
         WHERE account_id = ? AND instance_id = ?`
      )
      .bind(tokenHash, nowMs, accountId, instanceId),
  ];
  if (handoff) statements.push(bindingHandoffStatement(db, 'spb', { accountId, instanceId, tokenHash, handoff }));
  const results = await db.batch(statements);
  return results[results.length - 1].meta.changes > 0;
}

// capped: one paid subscription covers one journal, so the insert also refuses when this sign-in
// already has a journal bound. In the same statement, so two journals racing to turn on cannot
// both get in.
export async function upsertSppBinding(db, {
  accountId,
  instanceId,
  tokenHash,
  nowMs,
  consentAckedAt,
  consentDisclosureVersion,
  capped = false,
  handoff,
}) {
  const cap = capped
    ? `AND NOT EXISTS (SELECT 1 FROM spp_bindings mine WHERE mine.account_id = ? AND mine.instance_id != ?)`
    : '';
  const capBinds = capped ? [accountId, instanceId] : [];
  const statement = db
    .prepare(
      `INSERT INTO spp_bindings (
         account_id, instance_id, token_hash, created_at, last_seen_at,
         consent_acked_at, consent_disclosure_version
       ) SELECT ?, ?, ?, ?, ?, ?, ?
       WHERE NOT ${otherActiveBindingSql('spp_bindings')}
       ${cap}
       ON CONFLICT(account_id, instance_id) DO UPDATE SET
         token_hash = excluded.token_hash,
         last_seen_at = excluded.last_seen_at,
         consent_acked_at = excluded.consent_acked_at,
         consent_disclosure_version = excluded.consent_disclosure_version`
    )
    .bind(
      accountId,
      instanceId,
      tokenHash,
      nowMs,
      nowMs,
      consentAckedAt,
      consentDisclosureVersion,
      instanceId,
      accountId,
      ...capBinds
    );
  return runBindingWrite(db, statement, 'spp', { accountId, instanceId, tokenHash, handoff });
}

export async function listSplBindings(db, accountId) {
  const { results } = await db
    .prepare('SELECT instance_id FROM spl_bindings WHERE account_id = ?')
    .bind(accountId)
    .all();
  return results || [];
}

export async function listSpbBindings(db, accountId) {
  const { results } = await db
    .prepare(
      `SELECT b.instance_id, b.created_at, e.repository_generation, coalesce(e.first_enrolled_at, (SELECT r.original_started_at FROM spb_reconnected_roots r
        WHERE r.account_id=b.account_id AND r.instance_id=b.instance_id AND r.generation=coalesce(e.repository_generation,''))) AS original_started_at
       FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id, instance_id)
       WHERE b.account_id = ?
       ORDER BY b.created_at ASC, b.instance_id ASC`
    )
    .bind(accountId)
    .all();
  return results || [];
}

export async function listSppBindings(db, accountId) {
  const { results } = await db
    .prepare('SELECT instance_id FROM spp_bindings WHERE account_id = ? ORDER BY instance_id ASC')
    .bind(accountId)
    .all();
  return results || [];
}

export async function markSpbBindingLapsed(db, { accountId, nowMs }) {
  await db
    .prepare(`UPDATE spb_bindings SET lapsed_at = ? WHERE account_id = ? AND lapsed_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM entitlements WHERE account_id = spb_bindings.account_id
        AND service = 'spb_hosted' AND status IN ('active', 'past_due'))`)
    .bind(nowMs, accountId)
    .run();
}

export async function clearSpbBindingLapsed(db, { accountId }) {
  await db
    .prepare(`UPDATE spb_bindings SET lapsed_at = NULL WHERE account_id = ?
      AND EXISTS (SELECT 1 FROM entitlements WHERE account_id = spb_bindings.account_id
        AND service = 'spb_hosted' AND status IN ('active', 'past_due'))`)
    .bind(accountId)
    .run();
}

export async function selectDueLapsedBindings(db, cutoffMs) {
  const { results } = await db
    .prepare(
      `SELECT account_id, instance_id
       FROM spb_bindings
       WHERE lapsed_at IS NOT NULL
         AND lapsed_at <= ?
         AND NOT EXISTS (
           SELECT 1 FROM account_deletions d
           WHERE d.account_id = spb_bindings.account_id
             AND d.phase IN ('requested', 'frozen', 'purging')
         )
       ORDER BY lapsed_at ASC, rowid ASC`
    )
    .bind(cutoffMs)
    .all();
  return results || [];
}

export async function deleteSpbBinding(db, { accountId, instanceId }) {
  await db
    .prepare('DELETE FROM spb_bindings WHERE account_id = ? AND instance_id = ?')
    .bind(accountId, instanceId)
    .run();
}

export async function findSpbSweepAudit(db, { accountId, instanceId, prefix }) {
  const row = await db
    .prepare(
      `SELECT ts
       FROM spb_sweep_audit
       WHERE account_id = ? AND instance_id = ? AND prefix = ?
       ORDER BY ts DESC, rowid DESC
       LIMIT 1`
    )
    .bind(accountId, instanceId, prefix)
    .first();
  return row || null;
}

export async function findSpbBindingByTokenHash(db, tokenHash) {
  const row = await db
    .prepare(
      `SELECT b.account_id, b.instance_id, b.lapsed_at, b.token_hash, b.created_at, e.repository_generation
       FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id, instance_id)
       WHERE b.token_hash = ? AND b.token_hash IS NOT NULL`
    )
    .bind(tokenHash)
    .first();
  return row || null;
}

export async function findRetiredSpbToken(db, tokenHash) {
  const row = await db
    .prepare(
      `SELECT account_id, instance_id
       FROM spb_retired_tokens
       WHERE token_hash = ?`
    )
    .bind(tokenHash)
    .first();
  return row || null;
}

export async function hasSppBinding(db, { accountId, instanceId }) {
  const row = await db
    .prepare('SELECT 1 AS found FROM spp_bindings WHERE account_id = ? AND instance_id = ? LIMIT 1')
    .bind(accountId, instanceId)
    .first();
  return Boolean(row);
}

// Whether another active sign-in holds this journal, by the rule every binding write applies.
export async function journalHeldElsewhere(db, service, { accountId, instanceId }) {
  const row = await db
    .prepare(`SELECT 1 AS held WHERE ${otherActiveBindingSql(SERVICE_BINDING_TABLES[service])}`)
    .bind(instanceId, accountId)
    .first();
  return Boolean(row);
}

// Whether any sign-in at all holds this journal for a service: served or not, closing or not.
export async function journalHeld(db, service, instanceId, nowMs = Date.now()) {
  // A closed sign-in's copy of the journal still belongs to whoever closed it.
  const kept = service === 'spb'
    ? ' OR EXISTS (SELECT 1 FROM spb_closure_backups WHERE instance_id = ?1 AND available_until > ?2)' : '';
  const row = await db
    .prepare(`SELECT EXISTS (SELECT 1 FROM ${SERVICE_BINDING_TABLES[service]} WHERE instance_id = ?1)${kept} AS held`)
    .bind(instanceId, ...(kept ? [nowMs] : []))
    .first();
  return Boolean(row?.held);
}

// When the consent behind this journal's current binding was given; null when it is not bound.
export async function getSppBindingConsent(db, { accountId, instanceId }) {
  const row = await db
    .prepare('SELECT consent_acked_at FROM spp_bindings WHERE account_id = ? AND instance_id = ?')
    .bind(accountId, instanceId)
    .first();
  return row || null;
}

// The journals this sign-in has confidential processing bound to, oldest first.
export async function listSppBindingsWithDates(db, accountId) {
  const { results } = await db
    .prepare('SELECT instance_id, created_at FROM spp_bindings WHERE account_id = ? ORDER BY created_at ASC, instance_id ASC')
    .bind(accountId)
    .all();
  return results || [];
}

// The owner releases a journal from their subscription: its credential stops working at once,
// and another journal can be turned on in its place.
export async function deleteSppBinding(db, { accountId, instanceId }) {
  const result = await db
    .prepare('DELETE FROM spp_bindings WHERE account_id = ? AND instance_id = ?')
    .bind(accountId, instanceId)
    .run();
  return result.meta.changes > 0;
}

// Whether this sign-in already has confidential processing bound to a journal other than
// instanceId. One paid subscription covers one journal.
export async function hasOtherSppBinding(db, { accountId, instanceId }) {
  const row = await db
    .prepare('SELECT 1 AS found FROM spp_bindings WHERE account_id = ? AND instance_id != ? LIMIT 1')
    .bind(accountId, instanceId)
    .first();
  return Boolean(row);
}

export async function findSppBindingByTokenHash(db, tokenHash) {
  const row = await db
    .prepare(
      `SELECT account_id, instance_id
       FROM spp_bindings
       WHERE token_hash = ? AND token_hash IS NOT NULL`
    )
    .bind(tokenHash)
    .first();
  return row || null;
}

export async function insertSpbMintAudit(db, { accountId, instanceId, prefix, scope, ttl, outcome, ts }) {
  await db
    .prepare(
      `INSERT INTO spb_mint_audit (account_id, instance_id, prefix, scope, ttl, outcome, ts)
       VALUES (?, ?, ?, ?, ?, ?, ?)`
    )
    .bind(accountId, instanceId, prefix, scope, ttl, outcome, ts)
    .run();
}

export async function reserveSpbMint(db, {
  id,
  accountId,
  instanceId,
  scope,
  reservedExpiresAt,
  createdAt,
  writerHash,
}) {
  const row = await db
    .prepare(
      `INSERT INTO spb_mint_reservations (
         id, account_id, instance_id, scope, reserved_expires_at, state, created_at
       ) SELECT ?, ?, ?, ?, ?, 'reserved', ?
       WHERE NOT EXISTS (
         SELECT 1 FROM account_deletions
         WHERE account_id = ? AND phase IN ('requested', 'frozen', 'purging')
       )
         AND NOT EXISTS (SELECT 1 FROM spb_erasures WHERE account_id = ? AND instance_id = ? AND verified_at IS NULL)
         ${writerHash === undefined ? '' : 'AND EXISTS (SELECT 1 FROM spb_bindings WHERE account_id = ? AND instance_id = ? AND token_hash IS ?)'}
       RETURNING id`
    )
    .bind(id, accountId, instanceId, scope, reservedExpiresAt, createdAt, accountId, accountId, instanceId, ...(writerHash === undefined ? [] : [accountId, instanceId, writerHash]))
    .first();
  return row != null;
}

export async function finalizeSpbMintReservation(db, { id }) {
  await db.prepare("UPDATE spb_mint_reservations SET state = 'finalized' WHERE id = ? AND state = 'reserved'").bind(id).run();
}

export async function insertSppMintAudit(db, { accountId, instanceId, scope, outcome, nowMs }) {
  await db
    .prepare(
      `INSERT INTO spp_mint_audit (account_id, instance_id, scope, outcome, ts)
       VALUES (?, ?, ?, ?, ?)`
    )
    .bind(accountId, instanceId, scope, outcome, nowMs)
    .run();
}

export async function insertSpbSweepAudit(db, {
  accountId,
  instanceId,
  prefix,
  objectsDeleted,
  multipartAborted,
  ts,
}) {
  await db
    .prepare(
      `INSERT INTO spb_sweep_audit (
         account_id, instance_id, prefix, objects_deleted, multipart_aborted, ts
       ) VALUES (?, ?, ?, ?, ?, ?)`
    )
    .bind(accountId, instanceId, prefix, objectsDeleted, multipartAborted, ts)
    .run();
}

export function isUniqueViolation(error) {
  return typeof error?.message === 'string' && error.message.includes('UNIQUE constraint failed');
}

// --- passkey helpers ---

export async function insertPasskeyChallenge(db, { challenge, accountId, purpose, createdAt, expiresAt }) {
  await db
    .prepare(
      'INSERT INTO passkey_challenges (challenge, account_id, purpose, created_at, expires_at, used_at) VALUES (?, ?, ?, ?, ?, NULL)'
    )
    .bind(challenge, accountId, purpose, createdAt, expiresAt)
    .run();
}

export async function consumePasskeyChallenge(db, { challenge, purpose, nowMs }) {
  const row = await db
    .prepare(
      'UPDATE passkey_challenges SET used_at = ? WHERE challenge = ? AND purpose = ? AND used_at IS NULL AND expires_at > ? RETURNING challenge, account_id, purpose, created_at, expires_at, used_at'
    )
    .bind(nowMs, challenge, purpose, nowMs)
    .first();
  return row || null;
}

export async function insertPasskeyCredential(db, credential) {
  await db
    .prepare(
      `INSERT INTO passkey_credentials (
         credential_id, account_id, public_key, counter, aaguid, transports,
         backup_eligible, backup_state, device_type, friendly_name, created_at
       ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
    )
    .bind(
      credential.credentialId,
      credential.accountId,
      credential.publicKey,
      credential.counter,
      credential.aaguid,
      credential.transports,
      credential.backupEligible ? 1 : 0,
      credential.backupState ? 1 : 0,
      credential.deviceType,
      credential.friendlyName,
      credential.createdAt
    )
    .run();
}

export async function listPasskeyCredentialsForAccount(db, accountId) {
  const { results } = await db
    .prepare(
      `SELECT credential_id, account_id, public_key, counter, aaguid, transports,
              backup_eligible, backup_state, device_type, friendly_name, created_at, last_used_at
       FROM passkey_credentials
       WHERE account_id = ? AND revoked_at IS NULL
       ORDER BY created_at DESC, credential_id DESC`
    )
    .bind(accountId)
    .all();
  return results || [];
}

export async function listTransparencyPasskeys(db, accountId) {
  const { results } = await db
    .prepare(
      `SELECT credential_id, account_id, public_key, counter, aaguid, transports,
              backup_eligible, backup_state, device_type, friendly_name, created_at,
              last_used_at, revoked_at
       FROM passkey_credentials
       WHERE account_id = ?
       ORDER BY created_at DESC, credential_id DESC`
    )
    .bind(accountId)
    .all();
  return results || [];
}

export async function listTransparencySessions(db, accountId) {
  const { results } = await db
    .prepare(
      `SELECT id_hash, created_at, expires_at, last_active_at, last_ip_encrypted,
              last_user_agent, operator_label, revoked_at
       FROM sessions
       WHERE account_id = ?
       ORDER BY last_active_at DESC, id_hash DESC`
    )
    .bind(accountId)
    .all();
  return results || [];
}

export async function renamePasskey(db, { credentialId, accountId, friendlyName }) {
  await db
    .prepare('UPDATE passkey_credentials SET friendly_name = ? WHERE credential_id = ? AND account_id = ? AND revoked_at IS NULL')
    .bind(friendlyName, credentialId, accountId)
    .run();
}

export async function removePasskey(db, { credentialId, accountId, nowMs }) {
  await db
    .prepare('UPDATE passkey_credentials SET revoked_at = ? WHERE credential_id = ? AND account_id = ? AND revoked_at IS NULL')
    .bind(nowMs, credentialId, accountId)
    .run();
}

export async function getPasskeyCredential(db, credentialId) {
  const row = await db
    .prepare(
      `SELECT credential_id, account_id, public_key, counter, aaguid, transports,
              backup_eligible, backup_state, device_type, friendly_name, created_at, last_used_at, revoked_at
       FROM passkey_credentials
       WHERE credential_id = ? AND revoked_at IS NULL`
    )
    .bind(credentialId)
    .first();
  return row || null;
}

export async function updatePasskeyCredentialCounter(db, credentialId, counter, lastUsedAt) {
  await db
    .prepare('UPDATE passkey_credentials SET counter = ?, last_used_at = ? WHERE credential_id = ?')
    .bind(counter, lastUsedAt, credentialId)
    .run();
}

export async function setPasskeyUserHandleIfMissing(db, accountId, encodedHandle) {
  await db
    .prepare('UPDATE accounts SET passkey_user_handle = ? WHERE id = ? AND passkey_user_handle IS NULL')
    .bind(encodedHandle, accountId)
    .run();
}

export async function getPasskeyUserHandle(db, accountId) {
  const row = await db
    .prepare('SELECT passkey_user_handle FROM accounts WHERE id = ?')
    .bind(accountId)
    .first();
  return row?.passkey_user_handle || null;
}

// --- dashboard helpers ---

export async function getDashboardData(db, accountId) {
  const row = await db
    .prepare(
      `SELECT e.address_encrypted AS addressEncrypted, a.last_signin_at AS lastSigninAt
       FROM accounts a
       LEFT JOIN account_emails e ON e.id = a.primary_email_id AND e.account_id = a.id
       WHERE a.id = ?`
    )
    .bind(accountId)
    .first();
  return row || null;
}

// --- renewal notices ---

export async function claimRenewalNotice(db, {
  accountId,
  kind,
  service,
  renewalAt,
  contentKey,
  activeSubscription = null,
  subject,
  body,
  nowMs,
}) {
  const result = await db
    .prepare(
      `INSERT INTO renewal_notices (
         account_id, kind, service, renewal_at, content_key, subject, body, created_at
       ) SELECT ?, ?, ?, ?, ?, ?, ?, ?
       WHERE ? IS NULL OR EXISTS (
         SELECT 1 FROM entitlements WHERE account_id = ? AND service = ?
           AND source = 'stripe' AND status = 'active' AND source_ref = ?
       )
       ON CONFLICT DO NOTHING`
    )
    .bind(accountId, kind, service, renewalAt, contentKey, subject, body, nowMs, activeSubscription, accountId, service, activeSubscription)
    .run();
  return result.meta.changes > 0;
}

export async function claimSubscriptionCreated(db, { claimKey, nowMs, accountId, hostedService, subscriptionId }) {
  let result;
  try {
    result = await db
      .prepare(
        `INSERT INTO subscription_created_claims (claim_key, created_at)
         SELECT ?, ? WHERE EXISTS (
           SELECT 1 FROM entitlements WHERE account_id = ? AND service = ?
             AND source = 'stripe' AND status = 'active' AND source_ref = ?
         )
         ON CONFLICT DO NOTHING
         RETURNING claim_key`
      )
      .bind(claimKey, nowMs, accountId, hostedService, subscriptionId)
      .all();
  } catch {
    return 'unconfirmed';
  }

  const changes = result?.meta?.changes;
  if (typeof changes === 'number' && changes > 0) {
    return 'established';
  }
  if (changes === 0) {
    return 'duplicate';
  }

  if (Array.isArray(result?.results) && result.results.length > 0) {
    await db
      .prepare('DELETE FROM subscription_created_claims WHERE claim_key = ? AND created_at = ?')
      .bind(claimKey, nowMs)
      .run();
  }

  return 'unconfirmed';
}

export async function deleteRenewalNotice(db, {
  accountId,
  kind,
  service,
  renewalAt,
  contentKey,
}) {
  await db
    .prepare(
      `DELETE FROM renewal_notices
       WHERE account_id = ? AND kind = ? AND service = ? AND renewal_at = ? AND content_key = ?`
    )
    .bind(accountId, kind, service, renewalAt, contentKey)
    .run();
}

// Whether this subscription's written confirmation has gone out. An ack row names its
// subscription; a row from before that (content_key = '') covers any subscription that had
// already started when it was sent, and none bought after it.
export async function hasRenewalAck(db, accountId, service, { subscriptionRef, startedAtSeconds }) {
  const row = await db
    .prepare(
      `SELECT 1 FROM renewal_notices
       WHERE account_id = ? AND kind = 'ack' AND service = ? AND renewal_at = 0
         AND (content_key = ? OR (content_key = '' AND created_at >= ?))
       LIMIT 1`
    )
    .bind(accountId, service, subscriptionRef, startedAtSeconds * 1000)
    .first();
  return Boolean(row);
}

// When this subscription's written confirmation was claimed, in ms, or null if no confirmation
// names it.
export async function renewalAckClaimedAt(db, accountId, service, subscriptionRef) {
  const row = await db
    .prepare(
      `SELECT created_at FROM renewal_notices
       WHERE account_id = ? AND kind = 'ack' AND service = ? AND renewal_at = 0 AND content_key = ?`
    )
    .bind(accountId, service, subscriptionRef)
    .first();
  return row ? row.created_at : null;
}

// Whether the sign-in's own notices already rule out a first-purchase thank-you: the note has
// been sent, or a written confirmation went out for some other subscription (or before
// confirmations named one), so this is not the first purchase.
export async function thanksNoteRuledOut(db, accountId, subscriptionRef) {
  const row = await db
    .prepare(
      `SELECT 1 FROM renewal_notices
       WHERE account_id = ? AND (kind = 'thanks' OR (kind = 'ack' AND content_key != ?))
       LIMIT 1`
    )
    .bind(accountId, subscriptionRef)
    .first();
  return Boolean(row);
}

export async function selectRenewalCandidatePage(db, { afterAccountId = '', afterService = '', limit = 100 }) {
  const { results } = await db
    .prepare(
      `SELECT account_id, service, source_ref, current_period_end
       FROM entitlements
       WHERE status = 'active'
         AND source = 'stripe'
         AND service IN ('spl_hosted', 'spb_hosted', 'sme_hosted', 'spp_hosted')
         AND source_ref IS NOT NULL
         AND source_ref != ''
         AND (account_id > ?1 OR (account_id = ?1 AND service > ?2))
       ORDER BY account_id ASC, service ASC
       LIMIT ?3`
    )
    .bind(afterAccountId, afterService, limit)
    .all();
  return results || [];
}

export async function selectRenewalCatchUpCandidatePage(db, { afterAccountId = '', afterService = '', limit = 100 }) {
  const { results } = await db
    .prepare(
      `SELECT e.account_id, e.service, e.source_ref, e.current_period_end
       FROM entitlements e
       WHERE e.status = 'active'
         AND e.source = 'stripe'
         AND e.service IN ('spl_hosted', 'spb_hosted', 'sme_hosted', 'spp_hosted')
         AND e.source_ref IS NOT NULL
         AND e.source_ref != ''
         AND NOT EXISTS (
           SELECT 1 FROM renewal_notices rn
           WHERE rn.account_id = e.account_id
             AND rn.kind = 'ack'
             AND rn.service = e.service
             AND rn.renewal_at = 0
         )
         AND (e.account_id > ?1 OR (e.account_id = ?1 AND e.service > ?2))
       ORDER BY e.account_id ASC, e.service ASC
       LIMIT ?3`
    )
    .bind(afterAccountId, afterService, limit)
    .all();
  return results || [];
}

export async function selectRenewalOneOffCandidatePage(db, { afterAccountId = '', limit = 100 }) {
  const { results } = await db
    .prepare(
      `SELECT account_id
       FROM entitlements
       WHERE status = 'active'
         AND source = 'stripe'
         AND service IN ('spl_hosted', 'spb_hosted', 'sme_hosted', 'spp_hosted')
         AND source_ref IS NOT NULL
         AND source_ref != ''
         AND account_id > ?1
       GROUP BY account_id
       ORDER BY account_id ASC
       LIMIT ?2`
    )
    .bind(afterAccountId, limit)
    .all();
  return results || [];
}

// A withdrawal claims its subscription once. A second submission for the same subscription,
// whether a double press or a retry, finds the first row.
export async function claimSubscriptionWithdrawal(db, { subscriptionRef, accountId, service, purchasedAt, nowMs }) {
  await db
    .prepare(
      `INSERT INTO subscription_withdrawals (subscription_ref, account_id, service, purchased_at, submitted_at)
       VALUES (?, ?, ?, ?, ?)
       ON CONFLICT DO NOTHING`
    )
    .bind(subscriptionRef, accountId, service, purchasedAt, nowMs)
    .run();
  return getSubscriptionWithdrawal(db, { subscriptionRef });
}

const WITHDRAWAL_COLUMNS = `subscription_ref, account_id, service, purchased_at, submitted_at, completed_at,
              acknowledged_at, failure_alerted_at, stuck_alerted_at`;

export async function getSubscriptionWithdrawal(db, { subscriptionRef }) {
  return db
    .prepare(`SELECT ${WITHDRAWAL_COLUMNS} FROM subscription_withdrawals WHERE subscription_ref = ?`)
    .bind(subscriptionRef)
    .first();
}

// The newest withdrawal on this sign-in and service that has not finished: the one its page
// reports on, after the entitlement it withdrew from has already lapsed.
export async function getUnfinishedWithdrawalFor(db, { accountId, service }) {
  return db
    .prepare(
      `SELECT ${WITHDRAWAL_COLUMNS} FROM subscription_withdrawals
       WHERE account_id = ? AND service = ? AND (completed_at IS NULL OR acknowledged_at IS NULL)
       ORDER BY submitted_at DESC LIMIT 1`
    )
    .bind(accountId, service)
    .first();
}

export async function isSubscriptionWithdrawn(db, subscriptionRef) {
  if (typeof subscriptionRef !== 'string' || !subscriptionRef) return false;
  const row = await db
    .prepare('SELECT 1 FROM subscription_withdrawals WHERE subscription_ref = ?')
    .bind(subscriptionRef)
    .first();
  return Boolean(row);
}

export async function markSubscriptionWithdrawalCompleted(db, { subscriptionRef, nowMs }) {
  await db
    .prepare('UPDATE subscription_withdrawals SET completed_at = ? WHERE subscription_ref = ? AND completed_at IS NULL')
    .bind(nowMs, subscriptionRef)
    .run();
}

// Claims the acknowledgement send; the caller releases the claim if the send fails.
export async function claimSubscriptionWithdrawalAck(db, { subscriptionRef, nowMs }) {
  const result = await db
    .prepare('UPDATE subscription_withdrawals SET acknowledged_at = ? WHERE subscription_ref = ? AND acknowledged_at IS NULL')
    .bind(nowMs, subscriptionRef)
    .run();
  return result.meta.changes > 0;
}

export async function releaseSubscriptionWithdrawalAck(db, { subscriptionRef, nowMs }) {
  await db
    .prepare('UPDATE subscription_withdrawals SET acknowledged_at = NULL WHERE subscription_ref = ? AND acknowledged_at = ?')
    .bind(subscriptionRef, nowMs)
    .run();
}

// Claims one of the two person-alerts (`failure_alerted_at` or `stuck_alerted_at`); true once.
export async function claimSubscriptionWithdrawalAlert(db, { subscriptionRef, column, nowMs }) {
  if (column !== 'failure_alerted_at' && column !== 'stuck_alerted_at') throw new Error('unknown withdrawal alert');
  const result = await db
    .prepare(`UPDATE subscription_withdrawals SET ${column} = ? WHERE subscription_ref = ? AND ${column} IS NULL`)
    .bind(nowMs, subscriptionRef)
    .run();
  return result.meta.changes > 0;
}

export async function releaseSubscriptionWithdrawalAlert(db, { subscriptionRef, column, nowMs }) {
  if (column !== 'failure_alerted_at' && column !== 'stuck_alerted_at') throw new Error('unknown withdrawal alert');
  await db
    .prepare(`UPDATE subscription_withdrawals SET ${column} = NULL WHERE subscription_ref = ? AND ${column} = ?`)
    .bind(subscriptionRef, nowMs)
    .run();
}

// Withdrawals still owed a refund, a cancellation or an acknowledgement, oldest first.
export async function selectUnfinishedSubscriptionWithdrawals(db, { submittedAfterMs, limit = 50 }) {
  const { results } = await db
    .prepare(
      `SELECT ${WITHDRAWAL_COLUMNS} FROM subscription_withdrawals
       WHERE (completed_at IS NULL OR acknowledged_at IS NULL) AND submitted_at > ?
       ORDER BY submitted_at ASC
       LIMIT ?`
    )
    .bind(submittedAfterMs, limit)
    .all();
  return results || [];
}

// The "start my service now" request, recorded when checkout is created and tied to the
// subscription when that checkout completes.
export async function recordSubscriptionStartRequest(db, { checkoutSessionRef, accountId, service, requestedAt }) {
  await db
    .prepare(
      `INSERT INTO subscription_start_requests (checkout_session_ref, account_id, service, requested_at)
       VALUES (?, ?, ?, ?)
       ON CONFLICT DO NOTHING`
    )
    .bind(checkoutSessionRef, accountId, service, requestedAt)
    .run();
}

// The checkouts this sign-in opened for a service since a moment, newest first, paid or not.
export async function listSubscriptionStartRequests(db, { accountId, service, sinceMs }) {
  const { results } = await db
    .prepare(
      `SELECT checkout_session_ref, requested_at, subscription_ref FROM subscription_start_requests
       WHERE account_id = ? AND service = ? AND requested_at > ?
       ORDER BY requested_at DESC, rowid DESC`
    )
    .bind(accountId, service, sinceMs)
    .all();
  return results || [];
}

export async function attachSubscriptionStartRequest(db, { checkoutSessionRef, accountId, subscriptionRef }) {
  await db
    .prepare(
      `UPDATE subscription_start_requests SET subscription_ref = ?
       WHERE checkout_session_ref = ? AND account_id = ? AND subscription_ref IS NULL`
    )
    .bind(subscriptionRef, checkoutSessionRef, accountId)
    .run();
}

// A declared cancellation, recorded once per summary page. A second confirm of the same page finds
// the first row. The refund rides the row only while no other declaration has claimed that renewal
// invoice's refund: one cancel refund per renewal invoice, ever, so a later declaration that would
// claim it again is recorded without one. Neither the name an owner may type nor a serious
// reason is ever stored.
export async function claimSubscriptionCancellation(db, {
  subscriptionRef, issuedAt, accountId, service, cause, endsToday,
  endsAt, atPeriodEnd, refundInvoiceRef, refundAmount, refundMonths, windowAt, nowMs,
}) {
  const insert = (invoiceRef, amount, months) => db
    .prepare(
      `INSERT INTO subscription_cancellations (
         subscription_ref, issued_at, account_id, service, cause, ends_today,
         ends_at, at_period_end, refund_invoice_ref, refund_amount, refund_months, window_at, submitted_at
       ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT DO NOTHING`
    )
    .bind(
      subscriptionRef, issuedAt, accountId, service, cause ? 1 : 0, endsToday ? 1 : 0,
      endsAt, atPeriodEnd ? 1 : 0, invoiceRef, amount, months, windowAt ?? null, nowMs,
    )
    .run();
  await insert(refundInvoiceRef || null, refundInvoiceRef ? refundAmount : null, refundInvoiceRef ? refundMonths : null);
  let row = await getSubscriptionCancellation(db, { subscriptionRef, issuedAt });
  if (!row && refundInvoiceRef) {
    await insert(null, null, null);
    row = await getSubscriptionCancellation(db, { subscriptionRef, issuedAt });
  }
  return row;
}

const CANCELLATION_COLUMNS = `subscription_ref, issued_at, account_id, service, cause, ends_today,
              ends_at, at_period_end, refund_invoice_ref, refund_amount, refund_months, window_at,
              submitted_at, refunded_at, completed_at, acknowledged_at, failure_alerted_at, stuck_alerted_at`;

export async function getSubscriptionCancellation(db, { subscriptionRef, issuedAt }) {
  return db
    .prepare(`SELECT ${CANCELLATION_COLUMNS} FROM subscription_cancellations WHERE subscription_ref = ? AND issued_at = ?`)
    .bind(subscriptionRef, issuedAt)
    .first();
}

// Whether a declared cancellation ended this subscription the day it was made. Such a
// subscription stays ended, whatever Stripe reports before its cancel lands, as a withdrawn one does.
export async function isSubscriptionEndedToday(db, subscriptionRef) {
  if (typeof subscriptionRef !== 'string' || !subscriptionRef) return false;
  const row = await db
    .prepare('SELECT 1 FROM subscription_cancellations WHERE subscription_ref = ? AND ends_today = 1')
    .bind(subscriptionRef)
    .first();
  return Boolean(row);
}

// Whether a renewal invoice's months-left refund has already been claimed by a declaration.
export async function isCancellationRefundClaimed(db, refundInvoiceRef) {
  const row = await db
    .prepare('SELECT 1 FROM subscription_cancellations WHERE refund_invoice_ref = ?')
    .bind(refundInvoiceRef)
    .first();
  return Boolean(row);
}

// The newest declaration on this sign-in whose Stripe change has not landed yet, per subscription:
// such a subscription is cancel-pending even before Stripe says so.
export async function listUnfinishedCancellationsFor(db, { accountId }) {
  const { results } = await db
    .prepare(
      `SELECT ${CANCELLATION_COLUMNS} FROM subscription_cancellations
       WHERE account_id = ? AND completed_at IS NULL
       ORDER BY submitted_at DESC`
    )
    .bind(accountId)
    .all();
  return results || [];
}

export async function markSubscriptionCancellation(db, { subscriptionRef, issuedAt, column, nowMs }) {
  if (column !== 'refunded_at' && column !== 'completed_at') throw new Error('unknown cancellation mark');
  await db
    .prepare(`UPDATE subscription_cancellations SET ${column} = ? WHERE subscription_ref = ? AND issued_at = ? AND ${column} IS NULL`)
    .bind(nowMs, subscriptionRef, issuedAt)
    .run();
}

// Claims a send (`acknowledged_at`) or one of the two person-alerts; true once. The caller
// releases a claim whose send failed.
export async function claimSubscriptionCancellationSend(db, { subscriptionRef, issuedAt, column, nowMs }) {
  if (!['acknowledged_at', 'failure_alerted_at', 'stuck_alerted_at'].includes(column)) throw new Error('unknown cancellation send');
  const result = await db
    .prepare(`UPDATE subscription_cancellations SET ${column} = ? WHERE subscription_ref = ? AND issued_at = ? AND ${column} IS NULL`)
    .bind(nowMs, subscriptionRef, issuedAt)
    .run();
  return result.meta.changes > 0;
}

export async function releaseSubscriptionCancellationSend(db, { subscriptionRef, issuedAt, column, nowMs }) {
  if (!['acknowledged_at', 'failure_alerted_at', 'stuck_alerted_at'].includes(column)) throw new Error('unknown cancellation send');
  await db
    .prepare(`UPDATE subscription_cancellations SET ${column} = NULL WHERE subscription_ref = ? AND issued_at = ? AND ${column} = ?`)
    .bind(subscriptionRef, issuedAt, nowMs)
    .run();
}

// Declarations still owed a Stripe change, a refund or their email, oldest first.
export async function selectUnfinishedSubscriptionCancellations(db, { submittedAfterMs, limit = 50 }) {
  const { results } = await db
    .prepare(
      `SELECT ${CANCELLATION_COLUMNS} FROM subscription_cancellations
       WHERE (completed_at IS NULL OR acknowledged_at IS NULL) AND submitted_at > ?
       ORDER BY submitted_at ASC
       LIMIT ?`
    )
    .bind(submittedAfterMs, limit)
    .all();
  return results || [];
}

export const accountIsOpen = `NOT EXISTS (SELECT 1 FROM account_deletions d
  WHERE d.account_id=b.account_id AND d.phase IN ('requested','frozen','purging'))`;
// Include credentials issued before reservations were introduced and requests
// that reserved a credential immediately before the erasure was accepted.
export const writeDeadline = `max(?1,
  coalesce((SELECT max(ts + 1000 * ttl) FROM spb_mint_audit m
    WHERE m.account_id=b.account_id AND m.instance_id=b.instance_id AND m.outcome='minted'
      AND m.scope <> 'restore'), 0),
  coalesce((SELECT max(reserved_expires_at) FROM spb_mint_reservations m
    WHERE m.account_id=b.account_id AND m.instance_id=b.instance_id AND m.scope <> 'restore'), 0))`;

// Browsing a restore does not make the writer active.
export const spbLastSeenSql = `(SELECT max(m.ts) FROM spb_mint_audit m
  WHERE m.account_id=b.account_id AND m.instance_id=b.instance_id AND m.ts >= b.created_at
    AND m.outcome='minted' AND m.scope IN ('backup','operated','maintenance')) AS last_seen_at`;

export async function listSpbEraseOptions(db, accountId) {
  const [bindings, receipts] = await db.batch([
    db.prepare(`SELECT b.instance_id, coalesce(e.first_enrolled_at, (SELECT r.original_started_at FROM spb_reconnected_roots r
        WHERE r.account_id=b.account_id AND r.instance_id=b.instance_id AND r.generation=coalesce(e.repository_generation,''))) AS first_enrolled_at, b.lapsed_at, ${spbLastSeenSql},
      EXISTS(SELECT 1 FROM passkey_credentials k WHERE k.account_id=b.account_id
        AND k.revoked_at IS NULL AND k.created_at < e.first_enrolled_at) AS passkey,
      (b.recovery_verifier IS NOT NULL AND b.recovery_key_object IS NOT NULL) AS recovery_key
      FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id,instance_id)
      WHERE b.account_id=? AND ${accountIsOpen}
      ORDER BY b.created_at, b.instance_id`).bind(accountId),
    db.prepare(`SELECT id, instance_id, method, accepted_at, verified_at FROM spb_erasures
      WHERE account_id=? ORDER BY accepted_at DESC`).bind(accountId),
  ]);
  return { backups: bindings.results, receipts: receipts.results };
}

// --- Accountless private network credential abuse flags ---

export async function getActiveSplReachAbuseFlag(db, { instanceIdHash, nowMs }) {
  const row = await db
    .prepare(
      `SELECT action, allow_conns, allow_bytes, created_at, expires_at
       FROM spl_reach_abuse_flags
       WHERE instance_id_hash = ? AND expires_at > ?`
    )
    .bind(instanceIdHash, nowMs)
    .first();
  return row || null;
}

export async function upsertSplReachAbuseFlag(db, {
  instanceIdHash,
  action,
  allowConns = null,
  allowBytes = null,
  createdAt,
  expiresAt,
}) {
  await db
    .prepare(
      `INSERT INTO spl_reach_abuse_flags (
         instance_id_hash, action, allow_conns, allow_bytes, created_at, expires_at
       ) VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT(instance_id_hash) DO UPDATE SET
         action = excluded.action,
         allow_conns = excluded.allow_conns,
         allow_bytes = excluded.allow_bytes,
         created_at = excluded.created_at,
         expires_at = excluded.expires_at`
    )
    .bind(instanceIdHash, action, allowConns, allowBytes, createdAt, expiresAt)
    .run();
}

export async function deleteSplReachAbuseFlag(db, { instanceIdHash }) {
  const result = await db
    .prepare('DELETE FROM spl_reach_abuse_flags WHERE instance_id_hash = ?')
    .bind(instanceIdHash)
    .run();
  return (result?.meta?.changes || 0) > 0;
}

// --- Purchases started without a session (0065, 0066) ---

// The customer a purchase with no session made. Its confirmation says how to sign in.
export async function isGuestCustomer(db, { accountId, stripeCustomerId }) {
  if (!stripeCustomerId) return false;
  const row = await db
    .prepare('SELECT 1 FROM stripe_customers WHERE account_id = ? AND stripe_customer_id = ? AND guest = 1')
    .bind(accountId, stripeCustomerId)
    .first();
  return Boolean(row);
}

// Buying a service without signing in: one row per turn-on, kept for two days at most.
export async function insertGuestPurchase(db, row) {
  const result = await db
    .prepare(
      `INSERT INTO guest_purchases (
         id, handoff_hash, handoff_expires_at, browser_token_hash, instance_id,
         consent_acked_at, consent_disclosure_version, start_requested_at, created_at, service
       ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(handoff_hash) DO NOTHING`
    )
    .bind(
      row.id, row.handoff_hash, row.handoff_expires_at, row.browser_token_hash, row.instance_id,
      row.consent_acked_at, row.consent_disclosure_version, row.start_requested_at, row.created_at,
      row.service,
    )
    .run();
  return result.meta.changes > 0;
}

const GUEST_LOOKUPS = Object.freeze(['id', 'handoff_hash', 'browser_token_hash', 'subscription_ref']);

export async function findGuestPurchase(db, column, value) {
  if (!GUEST_LOOKUPS.includes(column)) throw new Error('unknown guest purchase lookup');
  if (!value) return null;
  const row = await db
    .prepare(`SELECT * FROM guest_purchases WHERE ${column} = ? ORDER BY created_at DESC`)
    .bind(value)
    .first();
  return row || null;
}

// This journal's purchases of a service that are open or still being put on a sign-in. One already
// attached or refunded is over.
export async function listOpenGuestPurchases(db, instanceId, service) {
  const { results } = await db
    .prepare(`SELECT id, checkout_session_ref, outcome FROM guest_purchases
      WHERE instance_id = ? AND service = ? AND outcome IN ('', 'attaching') AND checkout_session_ref IS NOT NULL`)
    .bind(instanceId, service)
    .all();
  return results || [];
}

// Puts a new checkout, and the plan it sells, on a purchase nobody has paid. Only while the row
// still names the checkout the caller saw, so of two submits at once one checkout is kept.
export async function setGuestCheckout(db, id, { ref, plan, seen }) {
  const result = await db
    .prepare(`UPDATE guest_purchases SET checkout_session_ref = ?, plan = ?
      WHERE id = ? AND outcome = '' AND (checkout_session_ref IS ? OR checkout_session_ref = ?)`)
    .bind(ref, plan, id, seen, ref)
    .run();
  return result.meta.changes > 0;
}

const GUEST_FIELDS = Object.freeze([
  'checkout_session_ref', 'handoff_expires_at', 'browser_token_hash', 'consent_acked_at',
  'consent_disclosure_version', 'start_requested_at', 'created_at', 'outcome', 'refund_reason',
  'account_id', 'created_account', 'created_binding', 'subscription_ref', 'stripe_customer_id',
  'email_encrypted', 'email_hash', 'moves', 'move_from_account_id', 'move_email_encrypted',
  'move_email_hash', 'refunded_at', 'refund_mailed_at', 'move_declined',
]);

// `from`, when given, is the outcome the row must still have, so two deliveries can't both decide.
// `unbound` holds only while the purchase has bound nothing, and `signIn` only while it still names
// that sign-in (null: none yet). `standing` holds only while that sign-in has the purchase's address.
export async function updateGuestPurchase(db, id, fields, { from = null, unbound = false, signIn = undefined, standing = '' } = {}) {
  const names = Object.keys(fields);
  if (names.length === 0 || names.some((name) => !GUEST_FIELDS.includes(name))) {
    throw new Error('unknown guest purchase field');
  }
  const result = await db
    .prepare(`UPDATE guest_purchases SET ${names.map((name) => `${name} = ?`).join(', ')}
      WHERE id = ?${from === null ? '' : ' AND outcome = ?'}${unbound ? ' AND binding_token_hash IS NULL' : ''}${signIn === undefined ? '' : ' AND account_id IS ?'}${standing ? ` AND EXISTS (SELECT 1 FROM account_emails e
        WHERE e.account_id = ? AND e.address_lower_hash = guest_purchases.email_hash AND e.verified_at IS NOT NULL)` : ''}`)
    .bind(...names.map((name) => fields[name]), id, ...(from === null ? [] : [from]), ...(signIn === undefined ? [] : [signIn]), ...(standing ? [standing] : []))
    .run();
  return result.meta.changes > 0;
}

// The journal collects its answer once.
export async function consumeGuestHandoff(db, { id, nowMs }) {
  const result = await db
    .prepare(
      `UPDATE guest_purchases SET handoff_consumed_at = ?
       WHERE id = ? AND handoff_consumed_at IS NULL AND handoff_expires_at > ?
         AND outcome IN ('attached', 'moving')`
    )
    .bind(nowMs, id, nowMs)
    .run();
  return result.meta.changes > 0;
}

// Binds a journal nobody holds to the sign-in a purchase is going on, with the credential its
// journal will collect. The binding, the answer that carries the credential and the purchase's note
// of it are one write: all of them or none. Answers whether this call wrote them. Throws when the
// turn-on already has another answer.
export async function bindGuestPurchase(db, purchase, { tokenHash, nowMs, payloadEncrypted, repositoryGeneration = null }) {
  const { id, account_id: accountId, instance_id: instanceId, handoff_hash: handoffHash } = purchase;
  const carries = `EXISTS (SELECT 1 FROM ${SERVICE_BINDING_TABLES[purchase.service]}
    WHERE account_id = ? AND instance_id = ? AND token_hash = ?)`;
  // An answer made after the journal stopped waiting is already over when it is written.
  const createdAt = Math.min(nowMs, purchase.consent_acked_at);
  const results = await db.batch([
    guestBindingStatement(db, purchase, { tokenHash, nowMs, repositoryGeneration }),
    ...(purchase.service === 'spb' ? [
      db.prepare(
        `UPDATE guest_purchases SET created_enrollment = 1
         WHERE id = ? AND binding_token_hash IS NULL AND ${carries}
           AND NOT EXISTS (SELECT 1 FROM spb_enrollments WHERE account_id = ? AND instance_id = ?)`
      ).bind(id, accountId, instanceId, tokenHash, accountId, instanceId),
      // Nothing proves the sign-in is the buyer's, so this backup has no start date: no passkey
      // counts as older than it. An older copy's storage place stays as it is.
      db.prepare(
        `INSERT INTO spb_enrollments (account_id, instance_id, first_enrolled_at)
         SELECT ?, ?, NULL WHERE ${carries}
         ON CONFLICT(account_id, instance_id) DO UPDATE SET first_enrolled_at = NULL`
      ).bind(accountId, instanceId, accountId, instanceId, tokenHash),
    ] : []),
    db.prepare(
      `INSERT INTO service_handoffs (handoff_hash, account_id, service, payload_encrypted, created_at, expires_at)
       SELECT ?, ?, ?, ?, ?, ? WHERE ${carries}`
    ).bind(handoffHash, accountId, purchase.service, payloadEncrypted, createdAt, purchase.handoff_expires_at,
      accountId, instanceId, tokenHash),
    db.prepare(
      `UPDATE guest_purchases SET binding_token_hash = ?, created_binding = 1
       WHERE id = ? AND outcome = 'attaching' AND binding_token_hash IS NULL AND ${carries}`
    ).bind(tokenHash, id, accountId, instanceId, tokenHash),
  ]);
  return results.at(-1).meta.changes > 0;
}

function guestBindingStatement(db, purchase, { tokenHash, nowMs, repositoryGeneration }) {
  const { id, account_id: accountId, instance_id: instanceId } = purchase;
  if (purchase.service === 'spb') {
    return db.prepare(
      `INSERT INTO spb_bindings (account_id, instance_id, created_at, last_seen_at, token_hash, lapsed_at)
       SELECT ?1, ?2, ?3, ?3, ?4, NULL
       WHERE EXISTS (SELECT 1 FROM guest_purchases WHERE id = ?5 AND account_id = ?1
           AND outcome = 'attaching' AND binding_token_hash IS NULL)
         AND NOT EXISTS (SELECT 1 FROM spb_bindings WHERE instance_id = ?2)
         AND NOT EXISTS (SELECT 1 FROM spb_closure_backups WHERE instance_id = ?2 AND available_until > ?3)
         AND (SELECT repository_generation FROM spb_enrollments WHERE account_id = ?1 AND instance_id = ?2) IS ?6
         AND NOT EXISTS (SELECT 1 FROM spb_erasures WHERE account_id = ?1 AND instance_id = ?2 AND verified_at IS NULL)
         AND NOT EXISTS (SELECT 1 FROM account_deletions
           WHERE account_id = ?1 AND phase IN ('requested', 'frozen', 'purging'))`
    ).bind(accountId, instanceId, nowMs, tokenHash, id, repositoryGeneration);
  }
  if (purchase.service !== 'spp') throw new Error('unknown guest binding');
  // One subscription covers one journal, so the sign-in may list no other.
  return db.prepare(
    `INSERT INTO spp_bindings (
       account_id, instance_id, token_hash, created_at, last_seen_at, consent_acked_at, consent_disclosure_version
     ) SELECT ?1, ?2, ?3, ?4, ?4, ?5, ?6
     WHERE EXISTS (SELECT 1 FROM guest_purchases WHERE id = ?7 AND account_id = ?1
         AND outcome = 'attaching' AND binding_token_hash IS NULL)
       AND NOT EXISTS (SELECT 1 FROM spp_bindings WHERE instance_id = ?2 OR account_id = ?1)
       AND NOT EXISTS (SELECT 1 FROM account_deletions
         WHERE account_id = ?1 AND phase IN ('requested', 'frozen', 'purging'))`
  ).bind(accountId, instanceId, tokenHash, nowMs, purchase.consent_acked_at, purchase.consent_disclosure_version, id);
}

// The credential, collected once, with the purchase's note that it was. Null when there is none to
// give: not attached yet, gone, or collected by another poll.
export async function collectGuestAnswer(db, purchase, { nowMs }) {
  const attached = `EXISTS (SELECT 1 FROM guest_purchases WHERE id = ? AND account_id = service_handoffs.account_id
    AND outcome IN ('attached', 'moving') AND binding_token_hash IS NOT NULL)`;
  const [taken] = await db.batch([
    db.prepare(
      `UPDATE service_handoffs SET consumed_at = ?
       WHERE handoff_hash = ? AND service = ? AND consumed_at IS NULL AND expires_at > ? AND ${attached}
         AND NOT EXISTS (SELECT 1 FROM account_deletions d
           WHERE d.account_id = service_handoffs.account_id AND d.phase IN ('requested', 'frozen', 'purging'))
       RETURNING account_id`
    ).bind(nowMs, purchase.handoff_hash, purchase.service, nowMs, purchase.id),
    db.prepare(
      `UPDATE guest_purchases SET handoff_consumed_at = ?
       WHERE id = ? AND handoff_consumed_at IS NULL AND EXISTS (SELECT 1 FROM service_handoffs
         WHERE handoff_hash = ? AND service = ? AND consumed_at IS NOT NULL AND account_id = guest_purchases.account_id)`
    ).bind(nowMs, purchase.id, purchase.handoff_hash, purchase.service),
  ]);
  return taken.results?.[0] ?? null;
}

export async function listUnfinishedGuestPurchases(db, { movesClaimedBefore }) {
  const { results } = await db
    .prepare(
      `SELECT * FROM guest_purchases
       WHERE outcome = 'refunding' OR (outcome = 'moving' AND move_claimed_at <= ?)`
    )
    .bind(movesClaimedBefore)
    .all();
  return results || [];
}

// The one correction of a mistyped address: claimable once, from a purchase that has not moved.
export async function claimGuestMove(db, { id, emailEncrypted, emailHash, nowMs }) {
  const result = await db
    .prepare(
      `UPDATE guest_purchases SET outcome = 'moving', move_from_account_id = account_id,
         move_email_encrypted = ?, move_email_hash = ?, move_claimed_at = ?
       WHERE id = ? AND outcome = 'attached' AND moves = 0 AND move_declined = 0`
    )
    .bind(emailEncrypted, emailHash, nowMs, id)
    .run();
  return result.meta.changes > 0;
}

// Gives a claim up, only while nothing has moved.
// `declined` uses the correction up: it was asked for and could not be made.
export async function releaseGuestMove(db, id, { declined = false } = {}) {
  await db
    .prepare(
      `UPDATE guest_purchases SET outcome = 'attached',${declined ? ' move_declined = 1,' : ''} move_from_account_id = NULL,
         move_email_encrypted = NULL, move_email_hash = NULL, move_claimed_at = NULL
       WHERE id = ? AND outcome = 'moving' AND moves = 0`
    )
    .bind(id)
    .run();
}

// Read the receipt against this purchase only. A declaration can precede both
// the change to the entitlement and the notice from Stripe.
export async function guestReceiptEntitlement(db, { accountId, service, subscriptionRef }) {
  return db.prepare(
    `SELECT status, current_period_end, cancel_at_period_end,
            (SELECT MIN(CASE WHEN ends_today = 1 THEN 0 ELSE ends_at END)
             FROM subscription_cancellations WHERE subscription_ref = ?1) AS ends_at
     FROM entitlements
     WHERE source = 'stripe' AND source_ref = ?1 AND account_id = ?2 AND service = ?3
       AND NOT EXISTS (SELECT 1 FROM subscription_withdrawals WHERE subscription_ref = ?1)`
  ).bind(subscriptionRef, accountId, service).first();
}

// A withdrawal or a cancel someone has declared for this subscription, whether or not Stripe has it yet.
export async function hasRecordedEnd(db, subscriptionRef) {
  const row = await db
    .prepare(
      `SELECT EXISTS (SELECT 1 FROM subscription_withdrawals WHERE subscription_ref = ?1)
        OR EXISTS (SELECT 1 FROM subscription_cancellations WHERE subscription_ref = ?1) AS ended`
    )
    .bind(subscriptionRef)
    .first();
  return Boolean(row?.ended);
}

export async function listStuckGuestPurchases(db, createdBefore) {
  const { results } = await db
    .prepare(
      `SELECT subscription_ref, stripe_customer_id, outcome, service FROM guest_purchases
       WHERE created_at < ? AND outcome IN ('attaching', 'moving', 'refunding')`
    )
    .bind(createdBefore)
    .all();
  return results || [];
}

export async function sweepGuestPurchaseRows(db, { unpaidBefore, anyBefore }) {
  await db.prepare(`DELETE FROM guest_purchases WHERE outcome = '' AND created_at < ?`).bind(unpaidBefore).run();
  await db.prepare('DELETE FROM guest_purchases WHERE created_at < ?').bind(anyBefore).run();
}

// Moves what a purchase put on one sign-in to another, all at once.
export async function moveGuestPurchaseRecords(db, purchase, { toAccountId, nowMs }) {
  const from = purchase.move_from_account_id;
  // Every write holds only while the claim this was computed for still stands, and while nothing
  // checked before it has changed: the target has the corrected address, no sign-in closing, no
  // cancel or withdrawal on record.
  const claimed = `EXISTS (SELECT 1 FROM guest_purchases WHERE id = ? AND outcome = 'moving'
    AND move_email_hash = ? AND moves = 0)
    AND EXISTS (SELECT 1 FROM account_emails WHERE account_id = ? AND address_lower_hash = ? AND verified_at IS NOT NULL)
    AND NOT EXISTS (SELECT 1 FROM account_deletions WHERE account_id IN (?, ?)
      AND phase IN ('requested', 'frozen', 'purging'))
    AND NOT EXISTS (SELECT 1 FROM subscription_withdrawals WHERE subscription_ref = ?)
    AND NOT EXISTS (SELECT 1 FROM subscription_cancellations WHERE subscription_ref = ?)`;
  const claim = [purchase.id, purchase.move_email_hash, toAccountId, purchase.move_email_hash, from, toAccountId,
    purchase.subscription_ref, purchase.subscription_ref];
  if (purchase.service === 'spp') return moveSppPurchaseRecords(db, purchase, { toAccountId, claimed, claim });
  await db.batch([
    db.prepare(`UPDATE stripe_customers SET account_id = ? WHERE stripe_customer_id = ? AND ${claimed}`)
      .bind(toAccountId, purchase.stripe_customer_id, ...claim),
    db.prepare(`DELETE FROM sme_bindings WHERE account_id = ? AND instance_id = ? AND ${claimed}`)
      .bind(from, purchase.instance_id, ...claim),
    db.prepare(
      `INSERT INTO sme_bindings (account_id, instance_id, created_at, last_seen_at, consent_acked_at, consent_disclosure_version)
       SELECT ?, ?, ?, ?, ?, ? WHERE ${claimed}
       ON CONFLICT(account_id, instance_id) DO UPDATE SET
         consent_acked_at = excluded.consent_acked_at,
         consent_disclosure_version = excluded.consent_disclosure_version`
    ).bind(toAccountId, purchase.instance_id, nowMs, nowMs, purchase.consent_acked_at, purchase.consent_disclosure_version, ...claim),
    // The journal's solstone.me address goes with it, so it keeps the one it has.
    db.prepare(
      `UPDATE mcp_bridge_bindings SET account_id = ? WHERE account_id = ? AND instance_id = ?
       AND NOT EXISTS (SELECT 1 FROM mcp_bridge_bindings WHERE account_id = ? AND instance_id = ?) AND ${claimed}`
    ).bind(toAccountId, from, purchase.instance_id, toAccountId, purchase.instance_id, ...claim),
    // The target already had one for this journal: the one made since this purchase is not left behind.
    db.prepare(
      `DELETE FROM mcp_bridge_bindings WHERE account_id = ? AND instance_id = ? AND created_at >= ?
       AND account_id <> ? AND ${claimed}`
    ).bind(from, purchase.instance_id, purchase.created_at, toAccountId, ...claim),
    db.prepare(`UPDATE subscription_start_requests SET account_id = ? WHERE subscription_ref = ? AND ${claimed}`)
      .bind(toAccountId, purchase.subscription_ref, ...claim),
    db.prepare(
      `UPDATE guest_purchases SET account_id = ?, email_encrypted = move_email_encrypted,
         email_hash = move_email_hash, moves = 1
       WHERE id = ? AND ${claimed}`
    ).bind(toAccountId, purchase.id, ...claim),
  ]);
}

// The binding changes sign-ins with its credential, so the journal's keeps working. An answer it
// hasn't collected goes along. Nothing moves onto a sign-in that lists another journal: one
// subscription covers one.
async function moveSppPurchaseRecords(db, purchase, { toAccountId, claimed, claim }) {
  const from = purchase.move_from_account_id;
  const { instance_id: instanceId } = purchase;
  const alone = `${claimed} AND NOT EXISTS (SELECT 1 FROM spp_bindings WHERE account_id = ? AND instance_id != ?)`;
  const held = [...claim, toAccountId, instanceId];
  await db.batch([
    db.prepare(`UPDATE stripe_customers SET account_id = ? WHERE stripe_customer_id = ? AND ${alone}`)
      .bind(toAccountId, purchase.stripe_customer_id, ...held),
    db.prepare(`UPDATE spp_bindings SET account_id = ? WHERE account_id = ? AND instance_id = ? AND ${alone}`)
      .bind(toAccountId, from, instanceId, ...held),
    db.prepare(`UPDATE service_handoffs SET account_id = ? WHERE handoff_hash = ? AND account_id = ? AND ${alone}`)
      .bind(toAccountId, purchase.handoff_hash, from, ...held),
    db.prepare(`UPDATE spp_mint_audit SET account_id = ? WHERE account_id = ? AND instance_id = ? AND ts >= ? AND ${alone}`)
      .bind(toAccountId, from, instanceId, purchase.created_at, ...held),
    db.prepare(`UPDATE subscription_start_requests SET account_id = ? WHERE subscription_ref = ? AND ${alone}`)
      .bind(toAccountId, purchase.subscription_ref, ...held),
    db.prepare(
      `UPDATE guest_purchases SET account_id = ?, email_encrypted = move_email_encrypted,
         email_hash = move_email_hash, moves = 1
       WHERE id = ? AND ${alone}`
    ).bind(toAccountId, purchase.id, ...held),
  ]);
}

// True while the sign-in a backup purchase made still holds that backup and nothing else, nobody has
// ever signed in to it, and nobody else has confirmed the corrected address. Then the address can be
// changed where it is. Binds: the sign-in, the purchase, its journal, its customer, the address the
// sign-in has and the one it would get.
const GUEST_SIGN_IN_UNTOUCHED = `EXISTS (SELECT 1 FROM accounts a WHERE a.id = ?1 AND a.last_signin_at = a.created_at)
  AND EXISTS (SELECT 1 FROM guest_purchases WHERE id = ?2 AND account_id = ?1 AND created_account = 1)
  AND ${['sessions', 'passkey_credentials', 'sme_bindings', 'mcp_bridge_bindings', 'spl_bindings', 'spp_bindings',
    'scout_applications', 'account_deletions', 'account_dispatch_tokens']
    .map((table) => `NOT EXISTS (SELECT 1 FROM ${table} WHERE account_id = ?1)`).join('\n  AND ')}
  AND NOT EXISTS (SELECT 1 FROM spb_bindings WHERE account_id = ?1 AND instance_id <> ?3)
  AND NOT EXISTS (SELECT 1 FROM stripe_customers WHERE account_id = ?1 AND stripe_customer_id <> ?4)
  AND NOT EXISTS (SELECT 1 FROM entitlements WHERE account_id = ?1 AND service <> 'spb_hosted'
    AND status IN ('active', 'past_due'))
  AND NOT EXISTS (SELECT 1 FROM guest_purchases WHERE account_id = ?1 AND id <> ?2 AND outcome <> 'refunded')
  AND (SELECT COUNT(*) FROM account_emails WHERE account_id = ?1) = 1
  AND EXISTS (SELECT 1 FROM account_emails WHERE account_id = ?1 AND address_lower_hash = ?5)
  AND NOT EXISTS (SELECT 1 FROM account_emails WHERE address_lower_hash = ?6 AND verified_at IS NOT NULL)`;

const untouchedBinds = (purchase) => [purchase.account_id, purchase.id, purchase.instance_id,
  purchase.stripe_customer_id, purchase.email_hash, purchase.move_email_hash];

export async function guestSignInUntouched(db, purchase) {
  const row = await db.prepare(`SELECT (${GUEST_SIGN_IN_UNTOUCHED}) AS untouched`).bind(...untouchedBinds(purchase)).first();
  return Boolean(row?.untouched);
}

// Puts the corrected address on a backup purchase without moving it. With `inPlace` the sign-in's own
// address changes too, and everything that allows that is checked again here. False when it held off.
export async function correctGuestEmail(db, purchase, { nowMs, inPlace }) {
  const { id, account_id: accountId, move_email_hash: emailHash, subscription_ref: subscriptionRef } = purchase;
  const allowed = inPlace ? GUEST_SIGN_IN_UNTOUCHED
    : `EXISTS (SELECT 1 FROM account_emails WHERE account_id = ?1 AND address_lower_hash = ?6 AND verified_at IS NOT NULL)`;
  const corrected = `EXISTS (SELECT 1 FROM guest_purchases WHERE id = ? AND outcome = 'moving' AND moves = 1 AND email_hash = ?)`;
  const results = await db.batch([
    db.prepare(
      `UPDATE guest_purchases SET email_encrypted = move_email_encrypted, email_hash = move_email_hash, moves = 1
       WHERE id = ?2 AND outcome = 'moving' AND move_email_hash = ?6 AND moves = 0
         AND NOT EXISTS (SELECT 1 FROM account_deletions WHERE account_id = ?1 AND phase IN ('requested', 'frozen', 'purging'))
         AND NOT EXISTS (SELECT 1 FROM subscription_withdrawals WHERE subscription_ref = ?7)
         AND NOT EXISTS (SELECT 1 FROM subscription_cancellations WHERE subscription_ref = ?7)
         AND ${allowed}`
    ).bind(...untouchedBinds(purchase), subscriptionRef),
    ...(inPlace ? [
      // An address someone added without confirming it gives way, as it does to a new sign-in.
      db.prepare(`DELETE FROM account_emails WHERE address_lower_hash = ? AND verified_at IS NULL AND ${corrected}`)
        .bind(emailHash, id, emailHash),
      db.prepare(
        `UPDATE account_emails SET address_encrypted = ?, address_lower_hash = ?, verified_at = ?
         WHERE account_id = ? AND address_lower_hash = ? AND ${corrected}`
      ).bind(purchase.move_email_encrypted, emailHash, nowMs, accountId, purchase.email_hash, id, emailHash),
      // The confirmation went to the old address, so it goes again.
      db.prepare(
        `DELETE FROM renewal_notices WHERE account_id = ? AND kind = 'ack' AND service = 'spb_hosted'
         AND content_key = ? AND ${corrected}`
      ).bind(accountId, subscriptionRef, id, emailHash),
    ] : []),
  ]);
  return results[0].meta.changes > 0;
}

// One sender for a returned payment's email. The caller clears the column if the send fails.
export async function claimGuestRefundMail(db, { id, nowMs }) {
  const result = await db
    .prepare('UPDATE guest_purchases SET refund_mailed_at = ? WHERE id = ? AND refund_mailed_at IS NULL')
    .bind(nowMs, id)
    .run();
  return result.meta.changes > 0;
}

export async function removeGuestPurchaseRecords(db, purchase) {
  const paid = [
    db.prepare('DELETE FROM stripe_customers WHERE stripe_customer_id = ?').bind(purchase.stripe_customer_id),
    db.prepare('DELETE FROM subscription_start_requests WHERE subscription_ref = ?').bind(purchase.subscription_ref),
  ];
  if (purchase.service !== 'sme') {
    await db.batch([...paid, ...unbindGuestPurchase(db, purchase)]);
    return;
  }
  await db.batch([
    ...paid,
    // A binding the sign-in already had before the purchase stays, and so does an older address.
    ...(purchase.created_binding
      ? [
        db.prepare('DELETE FROM sme_bindings WHERE account_id = ? AND instance_id = ?')
          .bind(purchase.account_id, purchase.instance_id),
        db.prepare('DELETE FROM mcp_bridge_bindings WHERE account_id = ? AND instance_id = ? AND created_at >= ?')
          .bind(purchase.account_id, purchase.instance_id, purchase.created_at),
      ]
      : []),
  ]);
}

// Takes off a binding only while it still carries the credential this purchase issued: a turn-on
// made since has its own. A purchase that bound nothing takes nothing off.
function unbindGuestPurchase(db, purchase) {
  const { account_id: accountId, instance_id: instanceId } = purchase;
  const table = SERVICE_BINDING_TABLES[purchase.service];
  const mine = `EXISTS (SELECT 1 FROM guest_purchases p JOIN ${table} b ON b.token_hash = p.binding_token_hash
    WHERE p.id = ? AND b.account_id = ? AND b.instance_id = ?)`;
  const own = [purchase.id, accountId, instanceId];
  return [
    db.prepare(`DELETE FROM service_handoffs WHERE handoff_hash = ? AND account_id = ? AND service = ? AND ${mine}`)
      .bind(purchase.handoff_hash, accountId, purchase.service, ...own),
    purchase.service === 'spb'
      ? db.prepare(`DELETE FROM spb_enrollments WHERE account_id = ? AND instance_id = ? AND ${mine}
          AND EXISTS (SELECT 1 FROM guest_purchases WHERE id = ? AND created_enrollment = 1)`)
        .bind(accountId, instanceId, ...own, purchase.id)
      : db.prepare(`DELETE FROM spp_mint_audit WHERE account_id = ? AND instance_id = ? AND ts >= ? AND ${mine}`)
        .bind(accountId, instanceId, purchase.created_at, ...own),
    db.prepare(`DELETE FROM ${table} WHERE account_id = ? AND instance_id = ? AND ${mine}`)
      .bind(accountId, instanceId, ...own),
    db.prepare('UPDATE guest_purchases SET binding_token_hash = NULL WHERE id = ?').bind(purchase.id),
  ];
}

// A sign-in a purchase made, once the purchase has left it and nothing else ever reached it.
export async function deleteUnusedAccount(db, accountId) {
  const used = [
    'sessions', 'passkey_credentials', 'stripe_customers', 'sme_bindings', 'mcp_bridge_bindings', 'spl_bindings', 'spb_bindings',
    'spp_bindings', 'scout_applications',
  ].map((table) => `EXISTS (SELECT 1 FROM ${table} WHERE account_id = ?1)`);
  used.push(`EXISTS (SELECT 1 FROM entitlements WHERE account_id = ?1 AND status IN ('active', 'past_due'))`);
  used.push('EXISTS (SELECT 1 FROM account_deletions WHERE account_id = ?1)');
  // Another purchase can be on its way there.
  used.push(`EXISTS (SELECT 1 FROM guest_purchases WHERE account_id = ?1 AND outcome IN ('attaching', 'attached', 'moving'))`);
  used.push('(SELECT COUNT(*) FROM account_emails WHERE account_id = ?1) > 1');
  // Asked in the same step that deletes: a purchase can choose this sign-in at any moment.
  const unused = `NOT (${used.join(' OR ')})`;
  const results = await db.batch([
    db.prepare(`UPDATE accounts SET primary_email_id = NULL WHERE id = ?1 AND ${unused}`).bind(accountId),
    db.prepare(`DELETE FROM account_emails WHERE account_id = ?1 AND ${unused}`).bind(accountId),
    db.prepare(`DELETE FROM accounts WHERE id = ?1 AND ${unused}`).bind(accountId),
  ]);
  return results[2].meta.changes > 0;
}
