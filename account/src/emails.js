import { portalSignInHref } from './enable.js';
import { countText, t } from '../../i18n/account.mjs';

import {
  decryptEmail,
  encryptEmail,
  generateOtp,
  hashKey,
  hashWithPepper,
  normalizeCode,
} from './crypto.js';
import { rateBucketFamily } from './owner-data-inventory.js';
import { collectOwnerLocalExport } from './owner-export-local.js';
import { smeOnSale } from './sme-service.js';
import { collectOwnerRelayExport, relayExpectedInstanceIds } from './owner-export-relay.js';
import { ownerRecordInventory } from './passkey-removal.js';
import {
  bumpAccountEmailVerificationAttempts,
  bumpRateBucket,
  getRateBucketCount,
  findAccountEmailByAddressHash,
  findAccountEmailById,
  findEmailEligibilityByHash,
  findVerifiedAccountEmailById,
  getAccountTransparencyRow,
  insertAccountEmailVerification,
  listAccountEmails,
  listTransparencyPasskeys,
  listTransparencySessions,
  makeAccountEmailPrimary,
  matchAndVerifyAccountEmail,
  removeAccountEmail,
  resetAccountEmailVerification,
} from './db.js';
import { credentialChangeStepUpPath, requireFreshCredentialChangeProof } from './credential-change.js';
import { sendVerifyEmail } from './email.js';
import {
  formatDate,
  renderEmailVerify,
  renderSignInEmails,
  renderTransparency,
  verifyError,
} from './html.js';
import { forbidden, isValidEmail, originAllowed } from './index.js';
import { getValidSession } from './session.js';
import {
  loadMenuContext,
  noStore,
  passkeyLabel,
  requireSignedInSession,
  signedInHtml,
  signedInRedirect,
  truncateIp,
  sessionDisplayLabel,
} from './settings.js';

const EMAIL_VERIFY_TTL_MS = 10 * 60 * 1000;
const EMAIL_VERIFY_MAX_ATTEMPTS = 5;
const ADD_EMAIL_DAY_LIMIT = 10;
const DAY_MS = 24 * 60 * 60 * 1000;
const DECRYPT_KIND_ADDRESS = 'address';
const DECRYPT_KIND_IP = 'ip';

export async function handleSignInEmails(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  return renderEmailsPage(env, guard.session, guard.nowMs);
}

export async function handleAddEmail(req, env, ctx) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const freshAdd = await requireFreshCredentialChangeProof(env, {
    accountId: guard.session.account_id, sessionIdHash: guard.session.id_hash,
  });
  if (!freshAdd.otpVerified || !freshAdd.passkeyVerified) {
    return noStore(signedInRedirect(credentialChangeStepUpPath('/sign-in/emails')));
  }

  const form = await req.formData();
  const addressLower = (form.get('address')?.toString() || '').trim().toLowerCase();
  if (!isValidEmail(addressLower)) {
    return renderEmailsPage(env, guard.session, guard.nowMs, {
      addError: t('account.email.entervalidemailaddress'),
      status: 400,
    });
  }

  const nowMs = guard.nowMs;
  const code = generateOtp();
  const codeHash = await hashWithPepper(code, env);
  const addressLowerHash = await hashWithPepper(addressLower, env);
  const rateKey = await hashKey(rateBucketFamily('add_email_per_day').scope, guard.session.account_id, env);
  const verifyLocation = `/sign-in/emails/verify?address=${encodeURIComponent(addressLower)}`;

  if (env.EMAIL_PATH_DISABLED === 'true') {
    await logAddCollision(env, guard.session.account_id, nowMs);
    return signedInRedirect(verifyLocation);
  }

  const addCount = await bumpRateBucket(env.DB, rateKey, DAY_MS, nowMs);
  if (addCount > ADD_EMAIL_DAY_LIMIT) {
    await logAddCollision(env, guard.session.account_id, nowMs);
    return signedInRedirect(verifyLocation);
  }

  const existing = await findEmailEligibilityByHash(env.DB, addressLowerHash);
  if (!existing) {
    await insertAccountEmailVerification(env.DB, {
      id: crypto.randomUUID(),
      accountId: guard.session.account_id,
      addressEncrypted: await encryptEmail(addressLower, env),
      addressLowerHash,
      codeHash,
      expiresAt: nowMs + EMAIL_VERIFY_TTL_MS,
      nowMs,
    });
    queueVerifyEmail(ctx, { env, address: addressLower, code });
  } else if (existing.account_id === guard.session.account_id && existing.verified_at == null) {
    await resetAccountEmailVerification(env.DB, {
      id: existing.id,
      accountId: guard.session.account_id,
      codeHash,
      expiresAt: nowMs + EMAIL_VERIFY_TTL_MS,
    });
    queueVerifyEmail(ctx, { env, address: addressLower, code });
  } else if (existing.account_id !== guard.session.account_id) {
    await logAddCollision(env, guard.session.account_id, nowMs);
  }

  return signedInRedirect(verifyLocation);
}

export async function handleVerifyEmailGet(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const menu = await loadMenuContext(env, guard.session.account_id, guard.nowMs);

  const url = new URL(req.url);
  const rawAddress = url.searchParams.get('address') || '';
  const addressLower = rawAddress.trim().toLowerCase();
  if (!isValidEmail(addressLower)) {
    return signedInHtml(renderEmailVerify({
      address: '',
      addressInputValue: rawAddress.trim(),
      error: '',
      alreadyVerified: false,
      menu,
    }));
  }

  const addressLowerHash = await hashWithPepper(addressLower, env);
  const row = await findAccountEmailByAddressHash(env.DB, {
    accountId: guard.session.account_id,
    addressLowerHash,
  });
  // All add attempts have the same redirect. Only disclose service-wide and
  // sign-in-wide conditions here, never a result tied to another owner's address.
  const rateKey = await hashKey(rateBucketFamily('add_email_per_day').scope, guard.session.account_id, env);
  const capped = await getRateBucketCount(env.DB, rateKey, DAY_MS, guard.nowMs) > ADD_EMAIL_DAY_LIMIT;
  const deliveryError = env.EMAIL_PATH_DISABLED === 'true'
    ? t('account.export.emailverificationcouldntstart')
    : capped ? t('account.passkey.toomanyattemptstryagainlater') : '';
  return signedInHtml(renderEmailVerify({
    address: addressLower,
    addressInputValue: '',
    error: deliveryError,
    canResend: !deliveryError,
    alreadyVerified: row?.verified_at != null,
    menu,
  }));
}

export async function handleVerifyEmailPost(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const menu = await loadMenuContext(env, guard.session.account_id, guard.nowMs);

  const form = await req.formData();
  const rawAddress = form.get('address')?.toString() || '';
  const addressLower = rawAddress.trim().toLowerCase();
  const code = normalizeCode(form.get('code')?.toString() || '');
  const addressOk = isValidEmail(addressLower);
  const codeOk = /^\d{6}$/.test(code);

  if (!addressOk || !codeOk) {
    return signedInHtml(renderEmailVerify({
      address: addressOk ? addressLower : '',
      addressInputValue: addressOk ? '' : rawAddress.trim(),
      error: verifyError(),
      alreadyVerified: false,
      menu,
    }));
  }

  const nowMs = guard.nowMs;
  const codeHash = await hashWithPepper(code, env);
  const addressLowerHash = await hashWithPepper(addressLower, env);
  const matched = await matchAndVerifyAccountEmail(env.DB, {
    accountId: guard.session.account_id,
    addressLowerHash,
    codeHash,
    nowMs,
  });

  if (matched) return signedInRedirect('/sign-in/emails');

  await bumpAccountEmailVerificationAttempts(env.DB, {
    accountId: guard.session.account_id,
    addressLowerHash,
    nowMs,
    maxAttempts: EMAIL_VERIFY_MAX_ATTEMPTS,
  });
  return signedInHtml(renderEmailVerify({
    address: addressLower,
    addressInputValue: '',
    error: verifyError(),
    alreadyVerified: false,
    menu,
  }));
}

export async function handleMakeEmailPrimary(req, env, emailId) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const freshPrimary = await requireFreshCredentialChangeProof(env, {
    accountId: guard.session.account_id, sessionIdHash: guard.session.id_hash,
  });
  if (!freshPrimary.otpVerified || !freshPrimary.passkeyVerified) {
    return noStore(signedInRedirect(credentialChangeStepUpPath('/sign-in/emails')));
  }
  if (!emailId) return signedInRedirect('/sign-in/emails');

  const row = await findVerifiedAccountEmailById(env.DB, {
    id: emailId,
    accountId: guard.session.account_id,
  });
  if (!row) return signedInRedirect('/sign-in/emails');

  await makeAccountEmailPrimary(env.DB, {
    id: emailId,
    accountId: guard.session.account_id,
  });
  return signedInRedirect('/sign-in/emails');
}

export async function handleRemoveEmail(req, env, emailId) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const freshRemove = await requireFreshCredentialChangeProof(env, {
    accountId: guard.session.account_id, sessionIdHash: guard.session.id_hash,
  });
  if (!freshRemove.otpVerified || !freshRemove.passkeyVerified) {
    return noStore(signedInRedirect(credentialChangeStepUpPath('/sign-in/emails')));
  }
  if (!emailId) return signedInRedirect('/sign-in/emails');

  const changes = await removeAccountEmail(env.DB, {
    id: emailId,
    accountId: guard.session.account_id,
  });
  if (changes === 1) return signedInRedirect('/sign-in/emails');

  const row = await findAccountEmailById(env.DB, {
    id: emailId,
    accountId: guard.session.account_id,
  });
  if (!row) return signedInRedirect('/sign-in/emails');

  return renderEmailsPage(env, guard.session, guard.nowMs, {
    removeError: t('account.email.cannotremovethisemailyoursignin'),
    status: 403,
  });
}

export async function handleTransparency(req, env) {
  const nowMs = Date.now();
  const session = await getValidSession(req, env, nowMs);
  if (!session) {
    return signedInHtml(renderTransparency({ signedIn: false, signInHref: await portalSignInHref(env, '/transparency') }));
  }

  const accountId = session.account_id;
  const menu = await loadMenuContext(env, accountId, nowMs);
  const [account, emailRows, passkeyRows, sessionRows, records] = await Promise.all([
    getAccountTransparencyRow(env.DB, accountId),
    listAccountEmails(env.DB, accountId),
    listTransparencyPasskeys(env.DB, accountId),
    listTransparencySessions(env.DB, accountId),
    collectTransparencyRecords(env, accountId),
  ]);
  const relay = records.failed.some((name) => RELAY_SOURCE_CLASSES.has(name))
    ? null
    : await collectOwnerRelayExport({
      env,
      instanceIds: relayInstanceIds(records.classes),
      deadlineMs: TRANSPARENCY_RELAY_DEADLINE_MS,
    });
  if (records.failed.length || relay?.accounting?.length) {
    console.warn(JSON.stringify({
      event: 'transparency_records_partial',
      failed: records.failed,
      relay_misses: (relay?.accounting || []).map((item) => item.reason),
    }));
  }
  const emails = await Promise.all(emailRows.map((row) => transparencyEmailRow(row, env)));
  const sessions = await Promise.all(sessionRows.map((row) => transparencySessionRow(row, env)));
  const passkeys = passkeyRows.map(transparencyPasskeyRow);

  return signedInHtml(renderTransparency({
    nowMs,
    accountId,
    accountCreatedAt: account?.created_at ?? null,
    lastSigninAt: account?.last_signin_at ?? null,
    emails,
    passkeys,
    sessions,
    menu,
    exportEnabled: env.OWNER_EXPORT_ENABLED === 'true',
    records,
    relay,
    smeOnSale: smeOnSale(env),
  }));
}

// The four sign-in classes render from the page's own tolerant queries (a row that fails to
// decrypt is marked, not fatal). Every other class the download carries is read with the
// download's own collector, one class per call and all at once, so one unreadable class is
// named on the page instead of hiding the rest.
const TRANSPARENCY_SIGN_IN_CLASSES = new Set(['accounts', 'account_emails', 'sessions', 'passkey_credentials']);
async function transparencyRecordInventory(env, accountId) {
  return (await ownerRecordInventory(env, accountId))
    .filter((entry) => entry.exportTreatment === 'exportable' && !TRANSPARENCY_SIGN_IN_CLASSES.has(entry.name));
}
const RELAY_SOURCE_CLASSES = new Set(['spl_bindings', 'spp_bindings']);
// A page load, not a download the owner asked for: the relay gets a page-sized budget.
const TRANSPARENCY_RELAY_DEADLINE_MS = 3_000;

async function collectTransparencyRecords(env, accountId) {
  const inventory = await transparencyRecordInventory(env, accountId);
  const results = await Promise.all(inventory.map(async (entry) => {
    const one = await collectOwnerLocalExport({ db: env.DB, env, accountId, inventory: [entry] });
    return one.ok ? { cls: one.classes[0] } : { failed: entry.name, error: one.error };
  }));
  return {
    classes: results.filter((r) => r.cls).map((r) => r.cls),
    failed: results.filter((r) => r.failed).map((r) => r.failed),
    descriptions: Object.fromEntries(inventory.map((entry) => [entry.name, entry.description])),
  };
}

function relayInstanceIds(classes) {
  const ids = (name) => (classes.find((c) => c.name === name)?.records || []).map((r) => r.instance_id).filter(Boolean);
  return relayExpectedInstanceIds(ids('spl_bindings'), ids('spp_bindings'));
}

async function renderEmailsPage(env, session, nowMs, {
  addError = '',
  removeError = '',
  status = 200,
} = {}) {
  const menu = await loadMenuContext(env, session.account_id, nowMs);
  const rows = await listAccountEmails(env.DB, session.account_id);
  const viewRows = await Promise.all(rows.map((row) => emailViewRow(row, env, nowMs)));
  return signedInHtml(renderSignInEmails({ rows: viewRows, addError, removeError, menu }), { status });
}

function queueVerifyEmail(ctx, { env, address, code }) {
  ctx.waitUntil(sendVerifyEmail({ env, address, code }).catch(() => console.error('verify_send_failed')));
}

async function logAddCollision(env, actorAccountId, nowMs) {
  const account_ref = await hashWithPepper(`hub:account:${actorAccountId}`, env);
  console.warn(JSON.stringify({ event: 'add_addr_collision', account_ref, ts: nowMs }));
}

// Peppered, not raw: this line is Logpush-retained for 90 days.
async function logTransparencyDecryptFailed(env, rowId, kind) {
  const rowRef = await hashWithPepper(`transparency:row:${rowId}`, env);
  console.warn(JSON.stringify({ event: 'transparency_decrypt_failed', row_ref: rowRef, kind }));
}

async function emailViewRow(row, env, nowMs) {
  const address = await decryptStoredValue(row.address_encrypted, env);
  const verified = row.verified_at != null;
  const badge = row.is_primary ? 'primary' : verified ? 'verified' : 'unverified';
  return {
    id: row.id,
    address: address ?? t('account.services.notavailable'),
    addressAvailable: address !== null,
    encodedAddress: address === null ? '' : encodeURIComponent(address),
    badge,
    addedText: t('account.emails.added', { date: formatDate(row.created_at) }),
    expiryText: badge === 'unverified' ? codeExpiryText(row.verification_expires_at, nowMs) : '',
  };
}

async function transparencyEmailRow(row, env) {
  let address = t('account.services.notavailable');
  try {
    address = await decryptEmail(row.address_encrypted, env);
  } catch {
    await logTransparencyDecryptFailed(env, row.id, DECRYPT_KIND_ADDRESS);
  }
  return {
    address,
    isPrimary: row.is_primary === 1,
    verifiedAt: row.verified_at,
    createdAt: row.created_at,
  };
}

async function transparencySessionRow(row, env) {
  let ipLabel = '—';
  if (row.last_ip_encrypted) {
    try {
      ipLabel = truncateIp(await decryptEmail(row.last_ip_encrypted, env));
    } catch {
      ipLabel = t('account.services.notavailable');
      await logTransparencyDecryptFailed(env, row.id_hash, DECRYPT_KIND_IP);
    }
  }
  return {
    deviceLabel: sessionDisplayLabel(row),
    ipLabel,
    createdAt: row.created_at,
    lastActiveAt: row.last_active_at,
    expiresAt: row.expires_at,
    revokedAt: row.revoked_at,
  };
}

function transparencyPasskeyRow(row) {
  return {
    name: passkeyLabel(row.friendly_name, row.aaguid),
    createdAt: row.created_at,
    lastUsedAt: row.last_used_at,
    revokedAt: row.revoked_at,
  };
}

async function decryptStoredValue(encryptedValue, env) {
  try {
    return await decryptEmail(encryptedValue, env);
  } catch {
    return null;
  }
}

function codeExpiryText(expiresAt, nowMs) {
  const expires = Number(expiresAt);
  if (!Number.isFinite(expires) || expires <= nowMs) return t('account.email.codeexpiredrequestnewone');
  const diff = expires - nowMs;
  if (diff < 60_000) return t('account.emails.codeexpiresinlessthan1minute');
  const minutes = Math.ceil(diff / 60_000);
  if (minutes < 60) return countText('account.email.codeexpiresinminute', { count: minutes });
  const hours = Math.ceil(minutes / 60);
  return countText('account.email.codeexpiresinhour', { count: hours });
}
