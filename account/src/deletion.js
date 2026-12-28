import { ACCOUNT_CANCELLATION_WINDOW_MS, backupHoldFor, claimClosureLapses, closureBackupSchedule, freezeBackupHolds } from './spb-closure.js';
import { joinSentences, t } from '../../i18n/account.mjs';

import {
  decryptEmail,
  encryptEmail,
  generateOtp,
  generateSessionToken,
  hashKey,
  hashWithPepper,
  normalizeCode,
  timingSafeEqual,
} from './crypto.js';
import {
  bumpDeletionProofAttempts,
  bumpRateBucket,
  captureDeletionSnapshot,
  consumeProofsAndCancelDeletionRequest,
  consumeProofsAndCreateDeletionRequest,
  createDeletionProof,
  deletionIsCancellable,
  getActiveDeletionForAccount,
  getCompletionVerifier,
  getDeletionByStatusTokenHash,
  getLatestDeletionProof,
  getPasskeyCredential,
  getRateBucketCount,
  getScoutApplicationByAccount,
  listStripeCustomersByAccount,
  hasAnyActivePasskey,
  listAccountEmails,
  listPasskeyCredentialsForAccount,
  listSpbBindings,
  listSplBindings,
  listSppBindings,
  markDeletionProofVerified,
  PROOF_TTL_MS,
  requireFreshProof,
  updatePasskeyCredentialCounter,
} from './db.js';
import { sendDeletionProofEmail } from './email.js';
import {
  buildPasskeyAuthenticationOptions,
  passkeyChallengeFromClientData,
  verifyPasskeyAssertion,
} from './passkey.js';
import {
  formatDeadline,
  deletionPastDeadlineLine,
  renderDeletionCancelPage,
  renderDeletionPage,
  renderDeletionProofPage,
  renderDeletionReviewPage,
  renderDeletionStatus,
  renderDeletionUnavailablePage,
} from './html.js';
import { applyDeletionHold, markKeepRestoreOwed, restoreAfterKeep } from './deletion-hold.js';
import { checkDeletionReadiness } from './deletion-readiness.js';
import { originAllowed, redirect } from './index.js';
import { rateBucketFamily } from './owner-data-inventory.js';
import { loadMenuContext, requireSignedInSession, signedInHtml } from './settings.js';
import { subscriptionRulesOn } from './subscription-rules.js';

const HOUR_MS = 60 * 60 * 1000;
const PROOF_MAX_ATTEMPTS = 5;
const PROOF_ACCOUNT_LIMIT = 10;
const PROOF_IP_LIMIT = 20;
const STATUS_COOKIE = 'account_deletion_status';
const keepFailed = () => t('account.deletion.thatdidntgothroughgoback');
const deletionRunningLine = () => t('account.deletion.solpbcisdeletingwhatitheld');
const deletionDelayedLine = () => t('account.deletion.thisistakinglongerthanusualsol');
const deletionCompleteLine = () => t('account.deletion.yoursigninisclosedandsol');

function isUniqueViolation(error) {
  return typeof error?.message === 'string' && error.message.includes('UNIQUE constraint failed');
}

// Same predicate as every other signed-in POST; kept under its historical name
// for the deletion and export call sites. A call-time wrapper rather than an
// alias because deletion.js and index.js import each other.
export function strictDeletionOriginAllowed(req) {
  return originAllowed(req);
}

export async function startEmailProof(env, { accountId, sessionIdHash, purpose, ip = '' }) {
  const nowMs = Date.now();
  await checkProofRateLimit(env, { accountId, ip, method: 'otp', purpose, nowMs });
  const code = generateOtp();
  const tokenHash = await hashWithPepper(generateSessionToken(), env);
  await createDeletionProof(env.DB, {
    tokenHash,
    accountId,
    sessionIdHash,
    purpose,
    method: 'otp',
    issuedAt: nowMs,
    expiresAt: nowMs + PROOF_TTL_MS,
    otpCodeHash: await hashWithPepper(code, env),
  });
  const address = await primaryVerifiedAddress(env, accountId);
  if (!address) throw new Error('deletion_proof_email_missing');
  const active = purpose === 'cancel' ? await getActiveDeletionForAccount(env.DB, accountId) : null;
  const deadline = active ? formatDeadline(active.cancellation_deadline_at) : '';
  await sendDeletionProofEmail({ env, address, code, purpose, deadline });
  return { expiresAt: nowMs + PROOF_TTL_MS };
}

export async function verifyEmailProof(env, { accountId, sessionIdHash, purpose, code, ip = '' }) {
  const nowMs = Date.now();
  await checkProofRateLimit(env, { accountId, ip, method: 'otp', purpose, nowMs });
  const proof = await getLatestDeletionProof(env.DB, {
    accountId,
    sessionIdHash,
    purpose,
    method: 'otp',
    nowMs,
    verified: false,
  });
  if (!proof) return { ok: false, reason: 'proof_expired' };
  const codeHash = await hashWithPepper(normalizeCode(code || ''), env);
  if (!await timingSafeEqual(codeHash, proof.otp_code_hash)) {
    await bumpDeletionProofAttempts(env.DB, {
      tokenHash: proof.token_hash,
      nowMs,
      maxAttempts: PROOF_MAX_ATTEMPTS,
    });
    return { ok: false, reason: 'invalid_code' };
  }
  const verified = await markDeletionProofVerified(env.DB, { tokenHash: proof.token_hash, nowMs });
  return verified ? { ok: true } : { ok: false, reason: 'proof_expired' };
}

export async function startPasskeyProof(env, { accountId, sessionIdHash, purpose, ip = '' }) {
  const nowMs = Date.now();
  await checkProofRateLimit(env, { accountId, ip, method: 'passkey', purpose, nowMs });
  if (!await hasAnyActivePasskey(env.DB, accountId)) {
    return { ok: false, reason: 'no_passkey' };
  }
  const credentials = await listPasskeyCredentialsForAccount(env.DB, accountId);
  const options = await buildPasskeyAuthenticationOptions({
    userVerification: 'required',
    allowCredentials: credentials.map((row) => ({
      id: row.credential_id,
      type: 'public-key',
      transports: parseTransports(row.transports),
    })),
  });
  await createDeletionProof(env.DB, {
    tokenHash: await hashWithPepper(generateSessionToken(), env),
    accountId,
    sessionIdHash,
    purpose,
    method: 'passkey',
    issuedAt: nowMs,
    expiresAt: nowMs + PROOF_TTL_MS,
    passkeyChallenge: options.challenge,
  });
  return { ok: true, options, expiresAt: nowMs + PROOF_TTL_MS };
}

export async function finishPasskeyProof(env, { accountId, sessionIdHash, purpose, assertionResponse, ip = '' }) {
  const nowMs = Date.now();
  await checkProofRateLimit(env, { accountId, ip, method: 'passkey', purpose, nowMs });
  const challenge = assertionResponse?.response?.clientDataJSON
    ? passkeyChallengeFromClientData(assertionResponse.response.clientDataJSON)
    : null;
  if (!challenge) return { ok: false, reason: 'invalid_assertion' };
  const proof = await getLatestDeletionProof(env.DB, {
    accountId,
    sessionIdHash,
    purpose,
    method: 'passkey',
    nowMs,
    verified: false,
  });
  if (!proof || proof.passkey_challenge !== challenge) return { ok: false, reason: 'proof_expired' };
  const credentialId = assertionResponse?.id;
  if (typeof credentialId !== 'string') return { ok: false, reason: 'invalid_assertion' };
  const credential = await getPasskeyCredential(env.DB, credentialId);
  if (!credential || credential.account_id !== accountId) return { ok: false, reason: 'invalid_assertion' };
  const verification = await verifyPasskeyAssertion({
    response: assertionResponse,
    expectedChallenge: challenge,
    credentialRow: credential,
    requireUserVerification: true,
  });
  if (!verification) return { ok: false, reason: 'invalid_assertion' };
  await updatePasskeyCredentialCounter(
    env.DB,
    credential.credential_id,
    verification.authenticationInfo?.newCounter ?? credential.counter ?? 0,
    nowMs
  );
  const verified = await markDeletionProofVerified(env.DB, {
    tokenHash: proof.token_hash, nowMs,
    signingCredentialId: purpose === 'delete' ? credential.credential_id : null,
  });
  return verified ? { ok: true } : { ok: false, reason: 'proof_expired' };
}

async function protectedBackupHolds(env, deletion, spb) {
  const accountId = deletion.account_id;
  await claimClosureLapses(env.DB, accountId, deletion.requested_at, env.RELAY_GRACE_DAYS);
  const schedules = await closureBackupSchedule(env, accountId, {
    signingPasskeyCreatedAt: deletion.signing_passkey_created_at, requestedAt: deletion.requested_at,
  });
  const protectedDates = new Map(schedules.filter(row => row.disposition === 'protected')
    .map(row => [row.instance_id, row.deadline_at]));
  return Promise.all(spb.filter(row => protectedDates.has(row.instance_id))
    .map(row => backupHoldFor(env.DB, accountId, row, protectedDates.get(row.instance_id))));
}

export async function captureDeletionSnapshotForAccount(env, accountId, operationId) {
  const [spl, spb, spp, scout, stripe, emails] = await Promise.all([
    listSplBindings(env.DB, accountId),
    listSpbBindings(env.DB, accountId),
    listSppBindings(env.DB, accountId),
    getScoutApplicationByAccount(env.DB, { accountId }),
    listStripeCustomersByAccount(env.DB, { accountId }),
    listAccountEmails(env.DB, accountId),
  ]);
  const relayInstanceIds = [...new Set([
    ...spl.map((row) => row.instance_id),
    ...spp.map((row) => row.instance_id),
  ])].sort();
  const verifiedEmails = [...new Set(await Promise.all(
    emails
      .filter((row) => row.verified_at != null)
      .map((row) => decryptEmail(row.address_encrypted, env))
  ))].sort();
  const deletion = await getActiveDeletionForAccount(env.DB, accountId);
  if (deletion?.operation_id !== operationId || deletion.phase !== 'requested') return false;
  const holds = deletion.backup_schedule_version === 2
    ? await protectedBackupHolds(env, deletion, spb)
    : [];
  const mailboxHashes = await Promise.all(verifiedEmails.map(address => hashWithPepper(address.trim().toLowerCase(), env)));
  if (holds.length && !mailboxHashes.length) throw new Error('closure recovery mailbox unavailable');
  const snapshot = JSON.stringify({
    relay: { instance_ids: relayInstanceIds },
    backup: { spb_instance_ids: spb.map((row) => row.instance_id).sort(),
      ...(holds.length ? { protected_instances: holds.map(hold => hold.instance) } : {}),
      ...(spb.some(row => row.repository_generation) ? {
        repository_generations: Object.fromEntries(spb.filter(row => row.repository_generation)
          .map(row => [row.instance_id, row.repository_generation])),
      } : {}),
    },
    scout_application: { present: Boolean(scout) },
    stripe_customer_ids: stripe.map((row) => row.stripe_customer_id).sort(),
    support: { portal_principal: accountId, verified_emails: verifiedEmails },
  });
  const frozenAt = Date.now();
  return captureDeletionSnapshot(env.DB, {
    operationId,
    snapshotEncrypted: await encryptEmail(snapshot, env),
    snapshotDigest: await hashWithPepper(snapshot, env),
    frozenAt,
    holdStatement: holds.length ? freezeBackupHolds(env.DB, { operationId, holds, mailboxHashes }) : null,
  });
}

// What closing does to each hosted backup, from the proof that would actually close the sign-in:
// the passkey that signed this session's verified delete proof, or none for email alone. Null
// until every proof the close needs is verified, so the review never guesses at a signer.
export async function closureReviewSchedule(env, { accountId, sessionIdHash, nowMs }) {
  const fresh = await requireFreshProof(env.DB, { accountId, sessionIdHash, purpose: 'delete' });
  if (!fresh.otpVerified || !fresh.passkeyVerified) return null;
  let signingPasskeyCreatedAt = null;
  if (fresh.passkeyRequired) {
    const proof = await getLatestDeletionProof(env.DB, {
      accountId, sessionIdHash, purpose: 'delete', method: 'passkey', nowMs, verified: true,
    });
    const credential = proof?.signing_credential_id
      ? await getPasskeyCredential(env.DB, proof.signing_credential_id)
      : null;
    if (!credential || credential.account_id !== accountId || credential.revoked_at != null) return null;
    signingPasskeyCreatedAt = Number(credential.created_at);
  }
  return closureBackupSchedule(env, accountId, { signingPasskeyCreatedAt, requestedAt: nowMs });
}

// After confirmation: the same schedule under the stored signer and request time, reconciled
// with what was frozen. A backup is kept only where a recovery record exists, until that record's
// date; a closure frozen before the recovery window keeps the schedule it was confirmed under.
export async function storedClosureSchedule(env, row) {
  if (!row) return [];
  if (row.backup_schedule_version !== 2) {
    const bindings = await listSpbBindings(env.DB, row.account_id);
    return bindings.map(({ instance_id }) => ({
      instance_id, disposition: 'ordinary', deadline_at: row.cancellation_deadline_at,
    }));
  }
  const [schedule, holds] = await Promise.all([
    closureBackupSchedule(env, row.account_id, {
      signingPasskeyCreatedAt: row.signing_passkey_created_at ?? null,
      requestedAt: row.requested_at,
    }),
    env.DB.prepare('SELECT instance_id, available_until FROM spb_closure_backups WHERE operation_id = ?')
      .bind(row.operation_id).all().then((result) => result?.results || []),
  ]);
  const kept = new Map(holds.map((hold) => [hold.instance_id, Number(hold.available_until)]));
  return schedule.map((entry) => {
    if (kept.has(entry.instance_id)) return { ...entry, disposition: 'protected', deadline_at: kept.get(entry.instance_id) };
    if (row.phase !== 'requested' && entry.disposition === 'protected') return { ...entry, disposition: 'ordinary', deadline_at: row.cancellation_deadline_at };
    return entry;
  });
}

async function safeStoredSchedule(env, row) {
  try {
    return await storedClosureSchedule(env, row);
  } catch {
    return null;
  }
}

// Display context for the top bar on deletion and export pages. While a deletion
// is active the session is confined to /account/delete* and, in requested/frozen,
// the export carve-out (getValidSession; export also needs OWNER_EXPORT_ENABLED).
// The renderer uses this only to leave out links that would end the session;
// it grants nothing.
export function withDeletionMenu(menu, active, env) {
  if (!active) return { ...menu, deletion: null };
  const exportAvailable = env?.OWNER_EXPORT_ENABLED === 'true'
    && (active.phase === 'requested' || active.phase === 'frozen');
  return { ...menu, deletion: { phase: active.phase, exportAvailable } };
}

export async function loadDeletionMenuContext(env, accountId, nowMs) {
  const [menu, active] = await Promise.all([
    loadMenuContext(env, accountId, nowMs),
    getActiveDeletionForAccount(env.DB, accountId),
  ]);
  return withDeletionMenu(menu, active, env);
}

export async function handleAccountDeletionPage(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const [baseMenu, active] = await Promise.all([
    loadMenuContext(env, guard.session.account_id, guard.nowMs),
    getActiveDeletionForAccount(env.DB, guard.session.account_id),
  ]);
  const menu = withDeletionMenu(baseMenu, active, env);
  if (active) {
    const exportEnabled = env?.OWNER_EXPORT_ENABLED === 'true';
    // The deadline decides, not the phase: past it the coordinator may not have moved the
    // deletion to purging yet, and a keep would be refused.
    const phase = deletionIsCancellable(active, guard.nowMs) ? active.phase : 'purging';
    return signedInHtml(renderDeletionCancelPage({
      menu,
      phase,
      exportEnabled,
      deadline: formatDeadline(active.cancellation_deadline_at),
      schedule: phase === 'purging' ? [] : await safeStoredSchedule(env, active),
    }));
  }
  return signedInHtml(renderDeletionPage({ menu, rulesOn: subscriptionRulesOn(env) }));
}

export async function handleDeletionOtpStart(req, env) {
  const guard = await deletionGuard(req, env);
  if (guard instanceof Response) return guard;
  const purpose = await requestPurpose(req, env, guard.session.account_id);
  if (!purpose) return refusal(400, t('account.deletion.thatrequestdidntgothroughgo'));
  try {
    await startEmailProof(env, {
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      purpose,
      ip: requestIp(req),
    });
  } catch (error) {
    if (error?.message === 'proof_rate_limited') return refusal(429, t('account.deletion.toomanytriespleasewaitwhileand'));
    if (error?.message === 'deletion_proof_email_missing') return refusal(400, t('account.deletion.averifiedemailisrequiredtocontinue'));
    return refusal(500, t('account.deletion.couldntsendcode'));
  }
  const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
  return signedInHtml(renderDeletionProofPage({ menu, purpose, status: t('account.deletion.codesent2') }));
}

export async function handleDeletionOtpVerify(req, env) {
  const guard = await deletionGuard(req, env);
  if (guard instanceof Response) return guard;
  const form = await req.formData();
  const purpose = normalizePurpose(form.get('purpose'));
  if (!purpose) return refusal(400, t('account.deletion.thatrequestdidntgothroughgo'));
  let result;
  try {
    result = await verifyEmailProof(env, {
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      purpose,
      code: form.get('code')?.toString() || '',
      ip: requestIp(req),
    });
  } catch (error) {
    if (error?.message === 'proof_rate_limited') return refusal(429, t('account.deletion.toomanytriespleasewaitwhileand'));
    throw error;
  }
  const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
  if (result.ok && purpose === 'delete') {
    const schedule = await closureReviewSchedule(env, {
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      nowMs: Date.now(),
    });
    if (schedule) return signedInHtml(renderDeletionReviewPage({ menu, schedule, hasHandle: await hasHostedHandle(env,guard.session.account_id) }));
  }
  return signedInHtml(renderDeletionProofPage({
    menu,
    purpose,
    status: result.ok ? t('account.deletion.codeconfirmed') : '',
    error: result.ok ? '' : t('account.deletion.thatcodeisinvalidorexpired2'),
  }), { status: result.ok ? 200 : 400 });
}

export async function handleDeletionReview(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const active = await getActiveDeletionForAccount(env.DB, guard.session.account_id);
  const schedule = active ? null : await closureReviewSchedule(env, {
    accountId: guard.session.account_id,
    sessionIdHash: guard.session.id_hash,
    nowMs: guard.nowMs,
  });
  if (active) {
    return redirect('/account/delete', 303, { 'Cache-Control': 'no-store' });
  }
  const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
  if (!schedule) {
    // Same answer the close itself gives when a proof is missing: stay on the proof step.
    const fresh = await requireFreshProof(env.DB, {
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      purpose: 'delete',
    });
    return signedInHtml(renderDeletionProofPage({
      menu,
      purpose: 'delete',
      error: fresh.passkeyRequired
        ? t('account.deletion.confirmwithbothyouremailcodeand')
        : t('account.deletion.confirmwithyouremailcodecontinue'),
    }), { status: 400 });
  }
  return signedInHtml(renderDeletionReviewPage({ menu, schedule, hasHandle: await hasHostedHandle(env,guard.session.account_id) }));
}

export async function handleDeletionPasskeyStart(req, env) {
  const guard = await deletionGuard(req, env);
  if (guard instanceof Response) return guard;
  const body = await jsonBody(req);
  const purpose = normalizePurpose(body?.purpose);
  if (!purpose) return jsonError(400, t('account.deletion.thatrequestdidntgothroughgo'));
  try {
    const result = await startPasskeyProof(env, {
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      purpose,
      ip: requestIp(req),
    });
    return result.ok ? jsonResponse({ options: result.options }) : jsonError(400, t('account.deletion.noactivepasskey2'));
  } catch (error) {
    return error?.message === 'proof_rate_limited'
      ? jsonError(429, t('account.deletion.toomanytriespleasewaitwhileand'))
      : jsonError(500, t('account.deletion.passkeyproofcouldnotstart'));
  }
}

export async function handleDeletionPasskeyFinish(req, env) {
  const guard = await deletionGuard(req, env);
  if (guard instanceof Response) return guard;
  const body = await jsonBody(req);
  const purpose = normalizePurpose(body?.purpose);
  if (!purpose) return jsonError(400, t('account.deletion.thatrequestdidntgothroughgo'));
  try {
    const result = await finishPasskeyProof(env, {
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      purpose,
      assertionResponse: body?.response,
      ip: requestIp(req),
    });
    return result.ok ? jsonResponse({ ok: true }) : jsonError(400, t('account.deletion.passkeyproofcouldnotbeverified'));
  } catch (error) {
    return error?.message === 'proof_rate_limited'
      ? jsonError(429, t('account.deletion.toomanytriespleasewaitwhileand'))
      : jsonError(500, t('account.deletion.passkeyproofcouldnotbeverified'));
  }
}

export async function handleDeletionConfirm(req, env) {
  const guard = await deletionGuard(req, env);
  if (guard instanceof Response) return guard;
  const fresh = await requireFreshProof(env.DB, {
    accountId: guard.session.account_id,
    sessionIdHash: guard.session.id_hash,
    purpose: 'delete',
  });
  if (!fresh.otpVerified || !fresh.passkeyVerified) {
    const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
    return signedInHtml(renderDeletionProofPage({
      menu,
      purpose: 'delete',
      error: fresh.passkeyRequired
        ? t('account.deletion.confirmwithbothyouremailcodeand')
        : t('account.deletion.confirmwithyouremailcodecontinue'),
    }), { status: 400 });
  }
  const readiness = await checkDeletionReadiness(env);
  if (!readiness.ok) {
    const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
    return signedInHtml(renderDeletionUnavailablePage({ menu }), { status: 503 });
  }
  const requestedAt = Date.now();
  const operationId = generateSessionToken();
  const statusToken = generateSessionToken();
  const statusTokenHash = await hashWithPepper(statusToken, env);
  let result;
  try {
    result = await consumeProofsAndCreateDeletionRequest(env.DB, {
      proofTokenHashes: fresh.proofTokenHashes,
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      operationId,
      statusTokenHash,
      requestedAt,
      cancellationDeadlineAt: requestedAt + ACCOUNT_CANCELLATION_WINDOW_MS,
    });
  } catch (error) {
    if (isUniqueViolation(error)) return refusal(409, t('account.deletion.youvealreadyaskedcloseyoursign'));
    throw error;
  }
  if (!result.created) return refusal(409, t('account.deletion.yourrequestcantbeconfirmedright2'));
  const captured = await captureDeletionSnapshotForAccount(env, guard.session.account_id, operationId);
  const current = await getActiveDeletionForAccount(env.DB, guard.session.account_id);
  if (!captured && (!current || current.operation_id !== operationId || current.phase !== 'frozen')) {
    return refusal(409, t('account.deletion.yourrequestwentthroughbutthispage'));
  }
  // Every service stops here and no renewal is charged. The coordinator applies the hold again
  // on its next pass, which also covers a failure here.
  if (current?.operation_id === operationId) await applyDeletionHold(env, current);
  return redirect('/account/delete/status', 303, {
    'Cache-Control': 'no-store',
    'Set-Cookie': statusCookie(statusToken),
  });
}

export async function handleDeletionCancel(req, env) {
  const guard = await deletionGuard(req, env);
  if (guard instanceof Response) return guard;
  const active = await getActiveDeletionForAccount(env.DB, guard.session.account_id);
  if (!deletionIsCancellable(active, guard.nowMs)) {
    return refusal(409, active ? deletionPastDeadlineLine() : keepFailed());
  }
  const fresh = await requireFreshProof(env.DB, {
    accountId: guard.session.account_id,
    sessionIdHash: guard.session.id_hash,
    purpose: 'cancel',
  });
  if (!fresh.otpVerified || !fresh.passkeyVerified) {
    const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
    return signedInHtml(renderDeletionProofPage({
      menu,
      purpose: 'cancel',
      error: t('account.deletion.confirmitsyouwithfreshcode'),
    }), { status: 400 });
  }
  const result = await consumeProofsAndCancelDeletionRequest(env.DB, {
    proofTokenHashes: fresh.proofTokenHashes,
    accountId: guard.session.account_id,
    sessionIdHash: guard.session.id_hash,
    operationId: active.operation_id,
    cancelledAt: guard.nowMs,
    nowMs: guard.nowMs,
  });
  if (!result.cancelled) return refusal(409, keepFailed());
  // Keeping the sign-in gives back what the hold stopped. The restore is marked owed first, so
  // the coordinator finishes it if this request does not.
  await markKeepRestoreOwed(env, active.operation_id, guard.nowMs);
  const kept = await env.DB.prepare('SELECT * FROM account_deletions WHERE operation_id = ?')
    .bind(active.operation_id).first();
  if (kept) await restoreAfterKeep(env, kept, guard.nowMs);
  return signedInHtml(renderDeletionStatus({ state: t('account.deletion.youkeptyoursigninandsol'), kept: true }));
}

export async function handleDeletionStatus(req, env) {
  const token = cookieValue(req, STATUS_COOKIE);
  if (!token) return signedInHtml(renderDeletionStatus());
  try {
    const tokenHash = await hashWithPepper(token, env);
    const completion = await getCompletionVerifier(env.DB, tokenHash);
    if (completion) {
      if (completion.expires_at <= Date.now()) return signedInHtml(renderDeletionStatus({ state: t('account.deletion.thisstatuslinkhasexpired') }), { status: 410 });
      return signedInHtml(renderDeletionStatus({ state: deletionCompleteLine() }));
    }
    const row = await getDeletionByStatusTokenHash(env.DB, tokenHash);
    if (!row) return signedInHtml(renderDeletionStatus({ state: t('account.deletion.thisstatuslinkhasexpired') }), { status: 410 });
    if ((row.phase === 'requested' || row.phase === 'frozen') && Date.now() >= row.cancellation_deadline_at) {
      return signedInHtml(renderDeletionStatus({ state: deletionPastDeadlineLine() }));
    }
    if (row.phase === 'requested' || row.phase === 'frozen') {
      const guard = await requireSignedInSession(req, env);
      const nowMs = Date.now();
      const canCancel = !(guard instanceof Response)
        && guard.session.account_id === row.account_id
        && nowMs < row.cancellation_deadline_at;
      return signedInHtml(renderDeletionStatus({
        state: t('account.deletion.yourservicesarestoppingandyoursigninclosesatun', { deadline: formatDeadline(row.cancellation_deadline_at) }),
        schedule: await safeStoredSchedule(env, row),
        canCancel,
        // Display only: point a receipt-only viewer at sign-in, which during a
        // cancellable hold lands on /account/delete (index.js, passkey.js).
        canSignInToCancel: !canCancel && deletionIsCancellable(row, nowMs),
      }));
    }
    if (row.phase === 'cancelled') return signedInHtml(renderDeletionStatus({ state: t('account.deletion.youkeptyoursigninandsol'), kept: true }));
    if (row.phase === 'purging') {
      // Between passes a purge is waiting on a part that is not done yet: slow, not stuck.
      const line = row.lease_token ? deletionRunningLine() : deletionDelayedLine();
      return signedInHtml(renderDeletionStatus({
        state: await hasHostedHandle(env,row.account_id) ? joinSentences(line, t('account.deletion.pdsremoving')) : line,
      }));
    }
    return signedInHtml(renderDeletionStatus());
  } catch {
    return signedInHtml(renderDeletionStatus());
  }
}

async function deletionGuard(req, env) {
  if (!strictDeletionOriginAllowed(req)) return refusal(403, t('account.deletion.thatrequestdidntgothroughgo'));
  return requireSignedInSession(req, env);
}

async function requestPurpose(req, env, accountId) {
  const form = await req.formData();
  const purpose = normalizePurpose(form.get('purpose'));
  if (purpose !== 'cancel') return 'delete';
  return deletionIsCancellable(await getActiveDeletionForAccount(env.DB, accountId), Date.now()) ? 'cancel' : null;
}

function normalizePurpose(value) {
  return value === 'delete' || value === 'cancel' ? value : null;
}

export async function checkProofRateLimit(env, { accountId, ip, method, purpose, nowMs }) {
  const families = {
    export: 'export_proof',
    'credential-change': 'credential_change_proof',
    delete: 'delete_proof',
    cancel: 'delete_proof',
  };
  const bucket = purpose === 'backup-erasure' ? 'backup_erasure_proof' : `${families[purpose]}_${method}`;
  const accountKey = await hashKey(rateBucketFamily(`${bucket}_account`).scope, accountId, env);
  const ipKey = await hashKey(rateBucketFamily(`${bucket}_ip`).scope, ip || 'unknown', env);
  const [accountCount, ipCount] = await Promise.all([
    getRateBucketCount(env.DB, accountKey, HOUR_MS, nowMs),
    getRateBucketCount(env.DB, ipKey, HOUR_MS, nowMs),
  ]);
  if (accountCount >= PROOF_ACCOUNT_LIMIT || ipCount >= PROOF_IP_LIMIT) {
    throw new Error('proof_rate_limited');
  }
  await Promise.all([
    bumpRateBucket(env.DB, accountKey, HOUR_MS, nowMs),
    bumpRateBucket(env.DB, ipKey, HOUR_MS, nowMs),
  ]);
}

async function primaryVerifiedAddress(env, accountId) {
  const rows = await listAccountEmails(env.DB, accountId);
  const row = rows.find((entry) => entry.is_primary && entry.verified_at != null)
    || rows.find((entry) => entry.verified_at != null);
  return row ? decryptEmail(row.address_encrypted, env) : null;
}

function parseTransports(value) {
  try {
    const parsed = JSON.parse(value || '[]');
    return Array.isArray(parsed) ? parsed : undefined;
  } catch {
    return undefined;
  }
}

function requestIp(req) {
  return req.headers.get('CF-Connecting-IP') || req.headers.get('x-forwarded-for') || 'unknown';
}

async function jsonBody(req) {
  try {
    return await req.json();
  } catch {
    return null;
  }
}

function statusCookie(token) {
  return `${STATUS_COOKIE}=${token}; HttpOnly; Secure; SameSite=Lax; Path=/account/delete; Max-Age=604800`;
}

function cookieValue(req, name) {
  const match = (req.headers.get('Cookie') || '').match(new RegExp(`${name}=([^;]+)`));
  return match ? match[1] : null;
}

function refusal(status, message) {
  return new Response(message, { status, headers: { 'Cache-Control': 'no-store' } });
}

function jsonResponse(data) {
  return new Response(JSON.stringify(data), {
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

function jsonError(status, message) {
  return new Response(JSON.stringify({ error: message }), {
    status,
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

async function hasHostedHandle(env, accountId) {
  return !!await env.DB.prepare('SELECT 1 FROM pds_handles WHERE account_id=? AND did IS NOT NULL LIMIT 1')
    .bind(accountId).first();
}
