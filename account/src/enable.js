import { accountLocale, isPackagedLocale } from '../../i18n/account.mjs';
import { recoverableRootForEnable } from './spb-closure.js';
import { createRestoreGrant } from './spb-restore-grant.js';
import {
  base64UrlDecode,
  base64UrlEncode,
  canonicalJson,
  decryptEmail,
  encryptEmail,
  framedHmacSha256Base64Url,
  generateSessionToken,
  hashKey,
  hashServiceHandoffNonce,
  hashWithPepper,
  timingSafeEqual,
} from './crypto.js';
import { resolveBearerAccount } from './dispatch-tokens.js';
import {
  accountHoldsServiceBinding,
  consumeServiceHandoff,
  findSpbSweepAudit,
  findServiceHandoffStatus,
  findUniqueSmeBindingAccount,
  getActiveDeletionForAccount,
  getAccountTransparencyRow,
  getEntitlement,
  getScoutApplicationByAccount,
  getScoutApplicationStatusByAccount,
  getSppBindingConsent,
  insertServiceHandoff,
  insertSppMintAudit,
  journalHeld,
  journalHeldElsewhere,
  hasOtherSppBinding,
  hasSppBinding,
  listSpbBindings,
  peekServiceHandoff,

  upsertSmeBinding,
  upsertSpbBinding,
  upsertSplBinding,
  upsertSppBinding,
} from './db.js';
import { readServiceEnableProof, verifyServiceEnableProof } from './enable-proof.js';
import {
  HANDOFF_TTL_MS,
  INSTANCE_ID_REGEX,
  NONCE_REGEX,
} from './enable-constants.js';
import { SUPPORT_ID_REGEX } from './support-constants.js';
import {
  formatDate,
  renderEnableScout,
  renderEnableSplConsent,
  renderEnableSplDone,
  renderEnableSplError,
  renderEnableSplRetired,
  renderEnableSmeConsent,
  renderEnableSmeDone,
  renderEnableSmeError,
  renderEnableSmeNeedsSubscription,
  renderEnableSplNeedsSubscription,
  renderEnableSpbConsent,
  renderEnableSpbDone,
  renderEnableSpbRestoreDone,
  renderEnableSpbError,
  renderEnableSpbRestoreUpdate,
  renderEnableSpbNeedsSubscription,
  renderEnableSpbRestoreConsent,
  renderEnableSpbRestoreExpired,
  renderEnableSpbRestoreNeedsSubscription,
  renderEnableSpbRestoreNoHostedBackup,
  renderEnableSppApprovalRequired,
  renderEnableSppConsent,
  renderEnableSppDone,
  renderEnableSppError,
  renderEnableSppJournalLimit,
  renderEnableSppNeedsSubscription,
} from './html.js';
import { forbidden, html, json, originAllowed, redirect } from './index.js';
import { SPL_HOSTED_SERVICE, paidSignalFromRow, reconcileSplEntitlement, splSalesRetired } from './relay-grant.js';
import { clearSessionCookie, getValidSession } from './session.js';
import {
  SME_CONSENT_DISCLOSURE_VERSION,
  SME_HOSTED_SERVICE,
  isSmeEntitledToServe,
  reconcileSmeEntitlement,
} from './sme-entitlement.js';
import { SME_SERVICE_PATH } from './sme-service.js';
import { isSpbEntitledToServe, SPB_CONSENT_DISCLOSURE_VERSION, SPB_HOSTED_SERVICE, reconcileSpbEntitlement } from './spb-entitlement.js';
import { repositoryPrefix } from './spb-broker.js';
import { mintScopedCredential } from './r2-credential.js';
import { listObjectsV2 } from './s3.js';
import {
  SPP_CONSENT_DISCLOSURE_VERSION,
  SPP_HOSTED_SERVICE,
  isSppEntitledToServe,
  reconcileSppEntitlement,
} from './spp-entitlement.js';
import {
  SPB_WAITING,
  canPayOnTurnOn,
  paymentFormProblem,
  pickedPlan,
  startServiceCheckout,
  waitsForPayment,
} from './service-checkout.js';
import {
  closeGuestCheckouts,
  guestCheckoutOn,
  guestCredential,
  guestHandoff,
  guestPaidPath,
  guestStoppedPath,
  openGuestCheckout,
  rateLimited,
  resumeGuestCheckout,
} from './guest-checkout.js';
import { startNowRequest } from './withdrawal-rules.js';
import { SPP_SUBSCRIBE_URL, sppAnswer, sppOnSale, sppPlanTerms } from './spp-service.js';

const HANDOFF_POLL_MS = 1500;
// How long one handoff poll stays open. It must end well inside the shortest journal client
// timeout (15 s for backup): a poll still open after the journal has given up can consume the
// owner's consent and answer nobody, and the journal's next poll then reads 410 (expired).
// Sleeps are clamped to the budget, so a poll answers within this plus one round of D1 reads.
const HANDOFF_POLL_BUDGET_MS = 10_000;
// How long a turn-on that is waiting for a subscription stays open. The journal keeps asking
// for this long once it hears needs_subscription.
const SUBSCRIBE_WAIT_MS = 60 * 60 * 1000;
// How long the journal waits for a backup it asked to turn on: it stops this long after it signed
// its request, so an answer stored for longer would never be collected.
const SPB_WAIT_MS = 30 * 60 * 1000;
// The journal gives up on a confidential processing turn-on this long after it signs its request,
// unless it hears that a subscription is needed, which a purchase without a session never tells it.
const SPP_WAIT_MS = 15 * 60 * 1000;
const ENABLE_SPL_PATH = '/enable/spl';
const ENABLE_SPB_PATH = '/enable/backup';
const ENABLE_SPP_PATH = '/enable/spp';
const ENABLE_SME_PATH = '/enable/solstone-me';
const CONSENT_VERSION_PART_REGEX = /^[^\s@\x00-\x1f\x7f]+$/;
const LOCALIZED_CONSENT_VERSION_REGEX = /^[^\s@\x00-\x1f\x7f]+@[^\s@\x00-\x1f\x7f]+$/;
// Frozen bare version admitted solely for in-flight waiting handoffs across rollout.
const LEGACY_SPP_WAITING_DISCLOSURE_VERSION = 'spp-consent-v4-audio-return';
const encoder = new TextEncoder();

export function consentDisclosureVersion(baseVersion, locale = accountLocale()) {
  if (typeof baseVersion !== 'string' || !CONSENT_VERSION_PART_REGEX.test(baseVersion)) {
    throw new Error('invalid consent disclosure base version');
  }
  if (typeof locale !== 'string' || !CONSENT_VERSION_PART_REGEX.test(locale)) {
    throw new Error('invalid consent disclosure locale');
  }
  return `${baseVersion}@${locale}`;
}

const CONSENT_DISCLOSURE_DOMAIN = 'enable-consent-disclosure-v1';
const CONSENT_DISCLOSURE_SIG_REGEX = /^[A-Za-z0-9_-]{43}$/;
const CONSENT_DISCLOSURE_SERVICES = new Set(['spp', 'sme', 'spb']);
const CONSENT_DISCLOSURE_MAX_LEN = 256;

export async function signConsentDisclosure(
  { accountId, baseVersion, locale = accountLocale(), instanceId = '', nonce, service },
  env,
) {
  if (!CONSENT_DISCLOSURE_SERVICES.has(service)) throw new Error('invalid consent disclosure service');
  if (typeof accountId !== 'string' || !accountId) throw new Error('invalid consent disclosure account');
  if (typeof instanceId !== 'string') throw new Error('invalid consent disclosure instance');
  if (typeof nonce !== 'string' || !NONCE_REGEX.test(nonce)) throw new Error('invalid consent disclosure nonce');
  if (!isPackagedLocale(locale)) throw new Error('invalid consent disclosure locale');
  const secret = env?.HMAC_PEPPER;
  if (typeof secret !== 'string' || !secret) throw new Error('HMAC_PEPPER is required');
  const disclosureVersion = consentDisclosureVersion(baseVersion, locale);
  if (disclosureVersion.includes('.')) throw new Error('invalid consent disclosure version');
  const payload = canonicalJson({ accountId, disclosureVersion, instanceId, nonce, service });
  const sig = await framedHmacSha256Base64Url(secret, CONSENT_DISCLOSURE_DOMAIN, payload);
  return `${disclosureVersion}.${sig}`;
}

export async function verifyConsentDisclosure(
  rawToken,
  { accountId, baseVersion, instanceId = '', nonce, service } = {},
  env,
) {
  if (typeof rawToken !== 'string' || rawToken.length < 1 || rawToken.length > CONSENT_DISCLOSURE_MAX_LEN) {
    return null;
  }
  if (!CONSENT_DISCLOSURE_SERVICES.has(service)) return null;
  if (typeof accountId !== 'string' || !accountId) return null;
  if (typeof baseVersion !== 'string' || !CONSENT_VERSION_PART_REGEX.test(baseVersion)) return null;
  if (typeof instanceId !== 'string') return null;
  if (typeof nonce !== 'string' || !NONCE_REGEX.test(nonce)) return null;
  const secret = env?.HMAC_PEPPER;
  if (typeof secret !== 'string' || !secret) return null;

  const dot = rawToken.indexOf('.');
  if (dot <= 0 || rawToken.indexOf('.', dot + 1) !== -1) return null;
  const version = rawToken.slice(0, dot);
  const sig = rawToken.slice(dot + 1);
  if (!CONSENT_DISCLOSURE_SIG_REGEX.test(sig)) return null;
  if (!LOCALIZED_CONSENT_VERSION_REGEX.test(version)) return null;

  const at = version.indexOf('@');
  const tokenBase = version.slice(0, at);
  const tokenLocale = version.slice(at + 1);
  if (tokenBase !== baseVersion) return null;
  if (!isPackagedLocale(tokenLocale)) return null;

  const payload = canonicalJson({ accountId, disclosureVersion: version, instanceId, nonce, service });
  const expected = await framedHmacSha256Base64Url(secret, CONSENT_DISCLOSURE_DOMAIN, payload);
  return timingSafeEqual(sig, expected) ? version : null;
}

// The page that also takes the payment shows more than the page that only asks, so each has its own
// text version, and a form from one can't stand for the other.
const disclosureBase = (base, paying) => (paying ? `${base}-pay` : base);
const isPayAction = (form) => form.get('action')?.toString() === 'pay';

function singleConsentDisclosureField(form) {
  const values = form.getAll('consent_disclosure');
  if (values.length !== 1 || typeof values[0] !== 'string') return null;
  return values[0];
}

function isValidWaitingSppDisclosureVersion(value) {
  return typeof value === 'string' && (
    LOCALIZED_CONSENT_VERSION_REGEX.test(value)
    || value === LEGACY_SPP_WAITING_DISCLOSURE_VERSION
  );
}
const decoder = new TextDecoder();
const RESUME_PATH_WHITELIST = new Map([
  [ENABLE_SPL_PATH, validateSplResumeParams],
  [ENABLE_SPB_PATH, validateSpbResumeParams],
  [ENABLE_SPP_PATH, validateSppResumeParams],
  [ENABLE_SME_PATH, validateSmeResumeParams],
]);

export async function signEnableResume(path, queryString, env) {
  const resume = normalizeResume(path, queryString);
  if (!resume) return null;
  const next = base64UrlEncode(encoder.encode(JSON.stringify(resume)));
  const nextSig = await hashWithPepper(next, env, 'HMAC_PEPPER');
  return { next, nextSig };
}

export async function verifyEnableResume(next, nextSig, env) {
  if (typeof next !== 'string' || typeof nextSig !== 'string') return null;
  if (!/^[A-Za-z0-9_-]+$/.test(next)) return null;
  const expected = await hashWithPepper(next, env, 'HMAC_PEPPER');
  if (!timingSafeEqual(nextSig, expected)) return null;
  try {
    return decodeEnableResume(next);
  } catch {
    return null;
  }
}

export function decodeEnableResume(next) {
  const decoded = JSON.parse(decoder.decode(base64UrlDecode(next)));
  const resume = normalizeResume(decoded.path, decoded.queryString);
  if (!resume) throw new Error('invalid resume');
  return resume;
}

export function classifyProof(params) {
  const assertions = params ? params.getAll('assertion').map((v) => v.toString()) : [];
  const caPubkeys = params ? params.getAll('ca_pubkey').map((v) => v.toString()) : [];
  if (assertions.length === 0 && caPubkeys.length === 0) {
    return { kind: 'absent', assertions: [], caPubkeys: [] };
  }
  return {
    kind: 'supplied',
    assertions,
    caPubkeys,
  };
}

export async function serviceEnableProofAllows(env, { service, accountId, instanceId, nonce, proof }) {
  if (proof.kind === 'supplied') {
    if (!instanceId || proof.assertions.length !== 1 || proof.caPubkeys.length !== 1) {
      return false;
    }
    return verifyServiceEnableProof({
      assertion: proof.assertions[0],
      caPubkey: proof.caPubkeys[0],
      instanceId,
      nonce,
      service,
    });
  }

  if (env.SERVICE_ENABLE_PROOF_REQUIRED !== 'true') {
    return true;
  }

  if (service === 'spb') return false;
  if (!instanceId) {
    return service === 'spl';
  }

  return accountHoldsServiceBinding(env.DB, service, accountId, instanceId);
}

export function resumeCarriesProof(queryString) {
  if (!queryString || typeof queryString !== 'string') return false;
  const search = queryString.startsWith('?') ? queryString.slice(1) : queryString;
  const params = new URLSearchParams(search);
  return params.has('assertion') || params.has('ca_pubkey');
}

export function applyProofHeaders(response, carries) {
  if (!carries || !response) return response;
  response.headers.set('Cache-Control', 'no-store');
  response.headers.set('Referrer-Policy', 'no-referrer');
  return response;
}


// The turn-on this nonce already belongs to and what it was answered, when it is this sign-in's own
// and for the same journal. Anything else is left to the ordinary checks, which refuse it.
async function ownTurnOn(env, { handoffHash, accountId, instance, service }) {
  const existing = await findServiceHandoffStatus(env.DB, { handoffHash, service });
  if (existing?.account_id !== accountId) return null;
  const answer = JSON.parse(await decryptEmail(existing.payload_encrypted, env));
  // solstone.me's answer names no journal, so its binding does.
  const sameJournal = service === 'sme'
    ? await accountHoldsServiceBinding(env.DB, service, accountId, instance)
    : !answer.instance_id || answer.instance_id === instance;
  return sameJournal ? { ...existing, answer } : null;
}

// To Stripe, for a turn-on whose consent is already kept. When the checkout can't start, the owner
// lands on the service page with the reason, and can finish there.
async function goToPayment(env, { tag, accountId, form, nowMs }) {
  return redirect(await startServiceCheckout(env, { tag, accountId, form, nowMs }), 303, { 'Cache-Control': 'no-store' });
}

// The same solstone.me or backup turn-on submitted again: a double click, or Back from Stripe.
// Nothing is bound or made again; the first submit's answer stands. It is checked before the
// journal's proof, which can run out while someone is on Stripe's page.
async function repeatedTurnOn(env, { tag, instance, existing, accountId, form, nowMs, serving, done, needsPayment, error }) {
  const { answer } = existing;
  if (await serving()) return noStoreHtml(done());
  // The journal stopped waiting without an answer: no payment is taken for a turn-on that is over.
  const over = existing.consumed_at == null && existing.expires_at <= nowMs;
  const unpaid = waitsForPayment(tag, answer) || answer.status === 'needs_subscription';
  if (!isPayAction(form) || over || !unpaid) return error(409);
  const problem = paymentFormProblem(env, tag, form);
  if (problem) return needsPayment(problem);
  // A previous attempt may have kept consent while a guest checkout stayed open.
  if (tag === 'sme') {
    const settled = await settleGuestPurchase(env, tag, instance, error);
    if (settled) return settled;
  }
  return goToPayment(env, { tag, accountId, form, nowMs });
}

export function handleEnableScoutGet() {
  return noStoreHtml(renderEnableScout());
}

export async function handleScoutStatus(req, env) {
  const auth = await resolveBearerAccount(req, env);
  if (auth instanceof Response) return auth;
  const row = await getScoutApplicationByAccount(env.DB, { accountId: auth.accountId });
  if (!row) return json({ error: 'not_found' }, { status: 404 });
  return json({
    account_id: auth.accountId,
    status: row.status,
    applied_at: row.applied_at,
    approved_at: row.approved_at,
    revoked_at: row.revoked_at,
  });
}

export async function handleHandoffScout(req, env) {
  const url = new URL(req.url);
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return handoffJson({ error: 'invalid_request' }, { status: 400 });

  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  const nowMs = Date.now();
  const consumed = await consumeServiceHandoff(env.DB, { handoffHash, nowMs, service: 'scout' });
  if (consumed) {
    const plaintext = await decryptEmail(consumed.payload_encrypted, env);
    return handoffJson(JSON.parse(plaintext), { headers: { Pragma: 'no-cache' } });
  }

  return handoffJson({ error: 'gone' }, { status: 410 });
}

export async function handleEnableSplGet(req, env) {
  const url = new URL(req.url);
  const carries = url.searchParams.has('assertion') || url.searchParams.has('ca_pubkey');
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return applyProofHeaders(splError(400), carries);
  const instance = parseOptionalInstance(url.searchParams);
  const proof = classifyProof(url.searchParams);
  const resumeQuery = splResumeQuery(nonce, instance, proof);

  const session = await getValidSession(req, env, Date.now());
  if (!session) return signInRedirect(env, ENABLE_SPL_PATH, resumeQuery);

  if (splSalesRetired(env)) {
    const existingEntitlement = await getEntitlement(env.DB, {
      accountId: session.account_id,
      service: SPL_HOSTED_SERVICE,
    });
    if (!isSplEntitled(existingEntitlement)) {
      return applyProofHeaders(noStoreHtml(renderEnableSplRetired(), { status: 410 }), carries);
    }
  }

  const csrf = await csrfToken(env);
  return applyProofHeaders(noStoreHtml(renderEnableSplConsent({ csrf, nonce, instance, proof })), carries);
}

export async function handleEnableSplConfirm(req, env, ctx) {
  if (!originAllowed(req)) return noStoreResponse(forbidden());
  const form = await readForm(req);
  if (!form) return splError(400);

  const nonce = (form.get('nonce')?.toString() || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return splError(400);

  if ((form.get('action')?.toString() || '') === 'cancel') {
    return redirect('/', 303, { 'Cache-Control': 'no-store' });
  }

  const instance = parseOptionalInstance(form);
  const proof = classifyProof(form);
  const resumeQuery = splResumeQuery(nonce, instance, proof);
  const session = await getValidSession(req, env, Date.now());
  if (!session) return signInRedirect(env, ENABLE_SPL_PATH, resumeQuery);
  const account = await getAccountTransparencyRow(env.DB, session.account_id);
  if (!account) {
    return redirect('/', 303, { 'Set-Cookie': clearSessionCookie(), 'Cache-Control': 'no-store' });
  }

  const csrf = await csrfToken(env);
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', csrf)) {
    return splError(403);
  }

  const allowed = await serviceEnableProofAllows(env, {
    service: 'spl',
    accountId: session.account_id,
    instanceId: instance,
    nonce,
    proof,
  });
  if (!allowed) return splError(400, proof);

  if (splSalesRetired(env)) {
    const existingEntitlement = await getEntitlement(env.DB, {
      accountId: session.account_id,
      service: SPL_HOSTED_SERVICE,
    });
    if (!isSplEntitled(existingEntitlement)) {
      return noStoreHtml(renderEnableSplRetired(), { status: 410 });
    }
  }

  const nowMs = Date.now();
  // A used nonce already has its answer: refuse it before the binding or entitlement changes.
  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  if (await findServiceHandoffStatus(env.DB, { handoffHash, service: 'spl' })) return splError(409);
  if (instance) {
    const bound = await upsertSplBinding(env.DB, { accountId: session.account_id, instanceId: instance, nowMs });
    // This journal is already held by another active sign-in: nothing is bound, granted or pushed.
    if (!bound) return splError(409);
  }
  await reconcileSplEntitlement(env, session.account_id, nowMs, ctx);
  const entitlement = await getEntitlement(env.DB, { accountId: session.account_id, service: SPL_HOSTED_SERVICE });
  const entitled = isSplEntitled(entitlement);
  // Not entitled yet: the consent is kept on a waiting handoff, and each time the journal asks
  // the answer is worked out again, so a journal that keeps waiting finishes turning on by itself
  // once the subscription is active. A journal that stops at its first answer reads the same
  // needs_subscription it always has.
  const payload = entitled
    ? { service: 'spl', state: 'approved', approved_at: new Date(nowMs).toISOString() }
    : {
        service: 'spl',
        state: 'awaiting_subscription',
        subscribe_url: `${new URL(req.url).origin}/private-network`,
      };
  try {
    const payloadEncrypted = await encryptEmail(JSON.stringify(payload), env);
    const inserted = await insertServiceHandoff(env.DB, {
      handoffHash,
      accountId: session.account_id,
      service: 'spl',
      payloadEncrypted,
      createdAt: nowMs,
      expiresAt: nowMs + (entitled ? HANDOFF_TTL_MS : SUBSCRIBE_WAIT_MS),
    });
    if (!inserted.ok) return splError(409);
  } catch {
    return splError(503);
  }
  if (!entitled) return noStoreHtml(renderEnableSplNeedsSubscription());
  return noStoreHtml(renderEnableSplDone());
}

export async function handleHandoffSpl(req, env) {
  const url = new URL(req.url);
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return handoffJson({ error: 'invalid_request' }, { status: 400 });

  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  const started = Date.now();
  while (Date.now() - started <= HANDOFF_POLL_BUDGET_MS) {
    const nowMs = Date.now();
    const live = await peekServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spl' });
    if (live) {
      const payload = JSON.parse(await decryptEmail(live.payload_encrypted, env));
      if (payload?.state === 'awaiting_subscription') {
        return resolveWaitingSpl(env, { handoffHash, accountId: live.account_id, waiting: payload, nowMs });
      }
      const consumed = await consumeServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spl' });
      if (consumed) {
        const plaintext = await decryptEmail(consumed.payload_encrypted, env);
        return handoffJson(JSON.parse(plaintext), { headers: { Pragma: 'no-cache' } });
      }
    }

    const status = await findServiceHandoffStatus(env.DB, { handoffHash, service: 'spl' });
    if (status && (status.consumed_at != null || status.expires_at <= nowMs)) {
      return handoffJson({ error: 'gone' }, { status: 410 });
    }

    const elapsed = Date.now() - started;
    if (elapsed >= HANDOFF_POLL_BUDGET_MS) break;
    await sleep(Math.min(HANDOFF_POLL_MS, HANDOFF_POLL_BUDGET_MS - elapsed));
  }
  return new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });
}

// A waiting private-network turn-on, asked again. Not entitled yet: needs_subscription, and the
// handoff stays open. Entitled now: the handoff is consumed (once, atomically) and approved. The
// binding was made at consent, so the purchase's own reconcile has already granted it.
async function resolveWaitingSpl(env, { handoffHash, accountId, waiting, nowMs }) {
  const noCache = { headers: { Pragma: 'no-cache' } };
  const entitlement = await getEntitlement(env.DB, { accountId, service: SPL_HOSTED_SERVICE });
  if (!isSplEntitled(entitlement)) {
    if (splSalesRetired(env)) {
      return handoffJson({ error: 'gone' }, { status: 410 });
    }
    return handoffJson({ service: 'spl', state: 'needs_subscription', subscribe_url: waiting.subscribe_url }, noCache);
  }
  const consumed = await consumeServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spl' });
  if (!consumed) return handoffJson({ error: 'gone' }, { status: 410 });
  return handoffJson({ service: 'spl', state: 'approved', approved_at: new Date(nowMs).toISOString() }, noCache);
}

export async function handleEnableSpbGet(req, env) {
  const url = new URL(req.url);
  const carries = url.searchParams.has('assertion') || url.searchParams.has('ca_pubkey');
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return applyProofHeaders(spbError(400), carries);
  if (url.searchParams.get('intent') === 'restore') return noStoreHtml(renderEnableSpbRestoreUpdate(), { status: 400 });
  const restore = isRestoreIntent(url.searchParams.get('intent'));
  const proof = classifyProof(url.searchParams);
  if (restore) {
    const session = await getValidSession(req, env, Date.now());
    if (!session) return signInRedirect(env, ENABLE_SPB_PATH, spbResumeQuery(nonce, null, true, proof));
    if (proof.kind === 'supplied') return applyProofHeaders(spbError(400), carries);
    return applyProofHeaders(await handleSpbRestoreResolution({
      req,
      env,
      nonce,
      accountId: session.account_id,
      csrf: await csrfToken(env),
    }), carries);
  }

  const instance = parseOptionalInstance(url.searchParams);
  const resumeQuery = spbResumeQuery(nonce, instance, false, proof);

  const session = await getValidSession(req, env, Date.now());
  if (!session) {
    return await guestAllows(env, 'spb', { nonce, instance, proof })
      ? guestPage(env, 'spb', { nonce, instance, proof, resumeQuery })
      : signInRedirect(env, ENABLE_SPB_PATH, resumeQuery);
  }

  const csrf = await csrfToken(env);
  const payment = instance && await canPayOnTurnOn(env, { tag: 'spb', accountId: session.account_id, instance }) ? {} : null;
  return applyProofHeaders(noStoreHtml(renderEnableSpbConsent({ csrf, nonce, instance, proof, payment })), carries);
}

export async function handleEnableSpbConfirm(req, env, ctx) {
  if (!originAllowed(req)) return noStoreResponse(forbidden());
  const form = await readForm(req);
  if (!form) return spbError(400);

  const nonce = (form.get('nonce')?.toString() || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return spbError(400);

  if ((form.get('action')?.toString() || '') === 'cancel') {
    return isRestoreIntent(form.get('intent')) ? redirect('/', 303, { 'Cache-Control': 'no-store' })
      : cancelled(env, 'spb', await getValidSession(req, env, Date.now()));
  }

  const proof = classifyProof(form);
  if (form.get('intent') === 'restore') return noStoreHtml(renderEnableSpbRestoreUpdate(), { status: 400 });
  if (isRestoreIntent(form.get('intent'))) {
    const session = await getValidSession(req, env, Date.now());
    if (!session) return signInRedirect(env, ENABLE_SPB_PATH, spbResumeQuery(nonce, null, true, proof));
    if (proof.kind === 'supplied') return spbError(400);
    return handleEnableSpbRestoreConfirm({ req, env, nonce, form });
  }

  const instance = parseOptionalInstance(form);
  if (!instance) return spbError(400);
  const resumeQuery = spbResumeQuery(nonce, instance, false, proof);
  const session = await getValidSession(req, env, Date.now());
  if (!session) {
    return guestCheckoutOn(env, 'spb') && proof.kind === 'supplied'
      ? guestConfirm(req, env, 'spb', { form, nonce, instance, proof, resumeQuery })
      : signInRedirect(env, ENABLE_SPB_PATH, resumeQuery);
  }
  const account = await getAccountTransparencyRow(env.DB, session.account_id);
  if (!account) {
    return redirect('/', 303, { 'Set-Cookie': clearSessionCookie(), 'Cache-Control': 'no-store' });
  }

  const csrf = await csrfToken(env);
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', csrf)) {
    return spbError(403);
  }

  const nowMs = Date.now();
  const accountId = session.account_id;
  const paying = isPayAction(form);
  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  const askAgain = (problem) => applyProofHeaders(
    noStoreHtml(renderEnableSpbConsent({ csrf, nonce, instance, proof, payment: { problem, chosen: form.get('plan')?.toString() } }), { status: 400 }),
    proof.kind === 'supplied',
  );
  const repeated = async () => {
    const existing = await ownTurnOn(env, { handoffHash, accountId, instance, service: 'spb' });
    return existing && repeatedTurnOn(env, {
      tag: 'spb', existing, accountId, form, nowMs,
      serving: () => spbServes(env, { accountId, nowMs }),
      done: renderEnableSpbDone, needsPayment: askAgain, error: spbError,
    });
  };
  const again = await repeated();
  if (again) return again;

  const allowed = await serviceEnableProofAllows(env, {
    service: 'spb',
    accountId,
    instanceId: instance,
    nonce,
    proof,
  });
  if (!allowed) return spbError(400, proof);

  // Consumed and expired handoffs still reserve their nonce. Re-consent uses a
  // fresh nonce; repeating this one must never replace its delivered credential.
  if (await findServiceHandoffStatus(env.DB, { handoffHash, service: 'spb' })) return spbError(409);
  const payable = paying && await canPayOnTurnOn(env, { tag: 'spb', accountId, instance });
  const problem = payable ? paymentFormProblem(env, 'spb', form) : '';
  if (problem) return askAgain(problem);
  const bought = await settleGuestPurchase(env, 'spb', instance, spbError);
  if (bought) return bought;
  const brokerToken = generateSessionToken();
  const tokenHash = await hashWithPepper(brokerToken, env);
  const entitlement = await getEntitlement(env.DB, { accountId, service: SPB_HOSTED_SERVICE });
  // Read the same standing reconciliation will write, without changing anything
  // for a losing submit or a refused cross-account binding.
  const entitled = await spbServes(env, { accountId, nowMs, entitlement });
  const waiting = payable && !entitled;
  const origin = new URL(req.url).origin;
  const enrollment = await env.DB.prepare('SELECT repository_generation FROM spb_enrollments WHERE account_id = ? AND instance_id = ?')
    .bind(accountId, instance).first();
  const repositoryGeneration = enrollment?.repository_generation ?? null;
  const reclaim = isSpbEntitledToServe(entitlement, Math.floor(nowMs / 1000), env) && proof.kind === 'supplied'
    ? await recoverableRootForEnable(req, env, accountId, instance, nowMs) : null;
  const prefix = reclaim?.prefix ?? await repositoryPrefix(env.DB, accountId, instance, repositoryGeneration);
  const payload = {
    broker_endpoint: origin,
    account_id: accountId,
    instance_id: instance,
    bucket: env.R2_BUCKET,
    prefix,
    broker_token: brokerToken,
    status: entitled ? 'approved' : 'needs_subscription',
  };
  if (!entitled) payload.subscribe_url = `${origin}/services/backup`;
  // The journal treats "needs a subscription" as final, so while the owner pays it is told nothing
  // yet, and this answer waits for the payment.
  if (waiting) payload[SPB_WAITING] = true;
  try {
    const payloadEncrypted = await encryptEmail(JSON.stringify(payload), env);
    const bound = await upsertSpbBinding(env.DB, {
      accountId, instanceId: instance, tokenHash, nowMs, repositoryGeneration, reclaim, allowReplacement: proof.kind === 'supplied', serving: entitled,
      handoff: { handoffHash, payloadEncrypted, createdAt: nowMs, expiresAt: waiting ? await spbWaitEnds({ proof, instance, nonce, nowMs }) : nowMs + HANDOFF_TTL_MS },
    });
    if (!bound) {
      const needsJournalProof = proof.kind === 'absent'
        && await accountHoldsServiceBinding(env.DB, 'spb', accountId, instance);
      return spbError(409, needsJournalProof ? proof : null);
    }
  } catch {
    // Two submits together: the other one's turn-on is in place, so this one follows it.
    return await repeated() || spbError(503);
  }
  await reconcileSpbEntitlement(env, accountId, nowMs, ctx);
  if (waiting) return goToPayment(env, { tag: 'spb', accountId, form, nowMs });
  if (!entitled) return noStoreHtml(renderEnableSpbNeedsSubscription());
  return noStoreHtml(renderEnableSpbDone());
}

// Whether the broker would serve this sign-in now. Reconciliation keeps a paid row over scout
// status, so a paid row alone decides, and only while the broker would serve it.
async function spbServes(env, { accountId, nowMs, entitlement = undefined }) {
  const row = entitlement === undefined
    ? await getEntitlement(env.DB, { accountId, service: SPB_HOSTED_SERVICE })
    : entitlement;
  return paidSignalFromRow(row)
    ? isSpbEntitledToServe(row, Math.floor(nowMs / 1000), env)
    : (await getScoutApplicationStatusByAccount(env.DB, { accountId }))?.status === 'approved';
}

// When the journal gives up on a backup turn-on. Without its signed request there is nothing to
// count from but now.
const spbWaitEnds = (turnOn) => waitEnds('spb', SPB_WAIT_MS, turnOn);

async function waitEnds(service, waitMs, { proof, instance, nonce, nowMs }) {
  const claims = proof.kind === 'supplied' ? await readServiceEnableProof({
    assertion: proof.assertions[0], caPubkey: proof.caPubkeys[0], instanceId: instance, nonce, service,
  }) : null;
  return Math.min(claims ? claims.iat * 1000 : nowMs, nowMs) + waitMs;
}

async function handleEnableSpbRestoreConfirm({ req, env, nonce, form }) {
  const proof = classifyProof(form);
  const session = await getValidSession(req, env, Date.now());
  if (!session) return signInRedirect(env, ENABLE_SPB_PATH, spbResumeQuery(nonce, null, true, proof));
  if (proof.kind === 'supplied') return spbError(400);
  const account = await getAccountTransparencyRow(env.DB, session.account_id);
  if (!account) {
    return redirect('/', 303, { 'Set-Cookie': clearSessionCookie(), 'Cache-Control': 'no-store' });
  }

  const csrf = await csrfToken(env);
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', csrf)) return spbError(403);

  let resolution;
  try {
    resolution = await resolveSpbRestore({ env, accountId: session.account_id, nowMs: Date.now() });
  } catch {
    return spbError(503);
  }

  const selection = restoreSelection(form);
  const selected = resolution.kind === 'consent'
    ? resolution.candidates.find((candidate) => candidate.instanceId === selection.value)
    : null;
  if (!selected) {
    return renderSpbRestoreResolution({
      req,
      env,
      nonce,
      accountId: session.account_id,
      csrf,
      resolution,
      selectionError: selection.omitted && resolution.kind === 'consent' && resolution.candidates.length > 1,
    });
  }

  const nowMs = Date.now();
  try {
    const binding = await env.DB.prepare(
      `SELECT b.token_hash, b.created_at, e.repository_generation FROM spb_bindings b
       LEFT JOIN spb_enrollments e USING(account_id, instance_id)
       WHERE b.account_id = ? AND b.instance_id = ?`
    ).bind(session.account_id, selected.instanceId).first();
    if (!binding || binding.created_at !== selected.createdAt || await repositoryPrefix(env.DB, session.account_id, selected.instanceId, binding.repository_generation) !== selected.prefix) {
      return handleSpbRestoreResolution({ req, env, nonce, accountId: session.account_id, csrf });
    }
    const brokerToken = await createRestoreGrant(env, {
      accountId: session.account_id, instanceId: selected.instanceId,
      previousHash: binding.token_hash, createdAt: binding.created_at, repositoryGeneration: binding.repository_generation, nowMs,
    });
    const payload = approvedSpbPayload({
      env, origin: new URL(req.url).origin, accountId: session.account_id, candidate: selected, brokerToken,
    });
    const inserted = await insertSpbHandoff({ env, nonce, accountId: session.account_id, payload, nowMs, requireNew: true });
    if (!inserted.ok) {
      return spbError(inserted.reason === 'duplicate' ? 409 : 503);
    }
  } catch {
    return spbError(503);
  }
  return noStoreHtml(renderEnableSpbRestoreDone());
}

async function handleSpbRestoreResolution({ req, env, nonce, accountId, csrf }) {
  let resolution;
  try {
    resolution = await resolveSpbRestore({ env, accountId, nowMs: Date.now() });
  } catch {
    return spbError(503);
  }
  return renderSpbRestoreResolution({ req, env, nonce, accountId, csrf, resolution });
}

async function renderSpbRestoreResolution({ req, env, nonce, accountId, csrf, resolution, selectionError = false }) {
  if (resolution.kind === 'consent') {
    return noStoreHtml(renderEnableSpbRestoreConsent({
      csrf,
      nonce,
      candidates: resolution.candidates,
      error: selectionError,
    }));
  }

  const nowMs = Date.now();
  const origin = new URL(req.url).origin;
  let payload;
  let page;
  if (resolution.kind === 'no_hosted_backup') {
    payload = { status: 'refused', reason_code: 'no_hosted_backup' };
    page = renderEnableSpbRestoreNoHostedBackup();
  } else if (resolution.kind === 'hosted_backup_expired') {
    payload = { status: 'refused', reason_code: 'hosted_backup_expired' };
    page = renderEnableSpbRestoreExpired({ date: formatDate(resolution.ts) });
  } else {
    payload = needsSubscriptionSpbPayload({ env, origin, accountId, candidate: resolution.candidate });
    page = renderEnableSpbRestoreNeedsSubscription();
  }
  try {
    await insertSpbHandoff({ env, nonce, accountId, payload, nowMs });
  } catch {
    return spbError(503);
  }
  return noStoreHtml(page);
}

async function resolveSpbBindingRestore({ env, accountId, binding, nowMs }) {
  const instanceId = binding.instance_id;
  const prefix = await repositoryPrefix(env.DB, accountId, instanceId, binding.repository_generation);
  const credential = await mintScopedCredential(env, {
    prefix,
    scope: 'restore',
    nowSeconds: Math.floor(nowMs / 1000),
  });
  if (!credential) throw new Error('could not mint restore proof credential');
  const listing = await listObjectsV2(env, credential, { prefix, nowMs });
  if (listing.keys.length > 0) {
    const candidate = { instanceId, createdAt: binding.created_at, prefix };
    // One page proves the backup exists, but later pages may contain newer objects.
    if (!listing.isTruncated) {
      candidate.sizeBytes = listing.objects.reduce((total, object) => total + object.size, 0);
      if (!Number.isSafeInteger(candidate.sizeBytes)) throw new Error('invalid restore object size total');
      candidate.lastBackupMs = Math.max(...listing.objects.map((object) => object.lastModifiedMs));
    }
    return { kind: 'recoverable', candidate };
  }

  const audit = await findSpbSweepAudit(env.DB, { accountId, instanceId, prefix });
  if (audit) return { kind: 'expired', audit };
  return { kind: 'no_hosted_backup' };
}

async function resolveSpbRestore({ env, accountId, nowMs }) {
  const bindings = await listSpbBindings(env.DB, accountId);
  if (bindings.length === 0) return { kind: 'no_hosted_backup' };

  // Each binding's R2 listing is an independent network round trip; a binding count
  // that only ever grows (the 30-day lapse sweep never reaches every stale row) made
  // a serial loop here the render-time bottleneck behind the fresh-restore handoff
  // lease expiring before the consent page could even appear.
  const results = await Promise.all(
    bindings.map((binding) => resolveSpbBindingRestore({ env, accountId, binding, nowMs })),
  );

  const recoverable = [];
  const expired = [];
  let hasNoHostedBackup = false;
  for (const result of results) {
    if (result.kind === 'recoverable') recoverable.push(result.candidate);
    else if (result.kind === 'expired') expired.push(result.audit);
    else hasNoHostedBackup = true;
  }

  if (recoverable.length === 0) {
    if (expired.length > 0 && !hasNoHostedBackup) {
      return { kind: 'hosted_backup_expired', ts: expired[0].ts };
    }
    return { kind: 'no_hosted_backup' };
  }

  const entitlement = await getEntitlement(env.DB, { accountId, service: SPB_HOSTED_SERVICE });
  if (!isSpbEntitledToServe(entitlement, Math.floor(Date.now() / 1000), env)) return { kind: 'needs_subscription', candidate: recoverable[0] };
  return { kind: 'consent', candidates: recoverable };
}

function restoreSelection(form) {
  const values = form.getAll('selected_instance');
  if (values.length === 0) return { value: null, omitted: true };
  if (values.length !== 1) return { value: null, omitted: false };
  const value = values[0]?.toString() || '';
  return { value: value || null, omitted: value === '' };
}

function approvedSpbPayload({ env, origin, accountId, candidate, brokerToken }) {
  return {
    broker_endpoint: origin,
    account_id: accountId,
    instance_id: candidate.instanceId,
    bucket: env.R2_BUCKET,
    prefix: candidate.prefix,
    broker_token: brokerToken,
    status: 'approved',
  };
}

function needsSubscriptionSpbPayload({ env, origin, accountId, candidate }) {
  return {
    broker_endpoint: origin,
    account_id: accountId,
    instance_id: candidate.instanceId,
    bucket: env.R2_BUCKET,
    prefix: candidate.prefix,
    broker_token: '',
    status: 'needs_subscription',
    subscribe_url: `${origin}/services/backup?intent=restore`,
  };
}

async function insertSpbHandoff({ env, nonce, accountId, payload, nowMs, requireNew = false }) {
  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  const payloadEncrypted = await encryptEmail(JSON.stringify(payload), env);
  const inserted = await insertServiceHandoff(env.DB, {
    handoffHash,
    accountId,
    service: 'spb',
    payloadEncrypted,
    createdAt: nowMs,
    expiresAt: nowMs + HANDOFF_TTL_MS,
  });
  if (!inserted.ok) {
    if (requireNew) return inserted;
    if (inserted.reason !== 'duplicate') throw new Error('could not create SPB handoff');
  }
  return { ok: true };
}

export async function handleHandoffSpb(req, env) {
  const url = new URL(req.url);
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return handoffJson({ error: 'invalid_request' }, { status: 400 });

  try {
    const handoffHash = await hashServiceHandoffNonce(nonce, env);
    const started = Date.now();
    while (Date.now() - started <= HANDOFF_POLL_BUDGET_MS) {
      const nowMs = Date.now();
      const guest = await guestCredential(env, 'spb', handoffHash, nowMs);
      if (guest?.gone) return handoffJson({ error: 'gone' }, { status: 410 });
      const answer = guest ? guest.answer : await takeSpbAnswer(env, { handoffHash, nowMs });
      if (answer) return handoffJson(answer, { headers: { Pragma: 'no-cache' } });

      const status = guest ? null : await findServiceHandoffStatus(env.DB, { handoffHash, service: 'spb' });
      if (status && (status.consumed_at != null || status.expires_at <= nowMs)) {
        return handoffJson({ error: 'gone' }, { status: 410 });
      }

      const elapsed = Date.now() - started;
      if (elapsed >= HANDOFF_POLL_BUDGET_MS) break;
      await sleep(Math.min(HANDOFF_POLL_MS, HANDOFF_POLL_BUDGET_MS - elapsed));
    }
  } catch (error) {
    // The journal gives up on any answer but "nothing yet", so a read that failed says just that.
    console.warn(JSON.stringify({ event: 'spb_handoff_poll_failed', error: error?.name || 'unknown', code: error?.code ?? null }));
  }
  return new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });
}

// The stored answer, collected once, or null while there is none to give. One that waits for a
// payment stays uncollected until the sign-in is served, then reads approved. It is opened before
// it is collected, so an answer that can't be read is never spent.
async function takeSpbAnswer(env, { handoffHash, nowMs }) {
  const live = await peekServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spb' });
  if (!live) return null;
  const { [SPB_WAITING]: waiting, ...answer } = JSON.parse(await decryptEmail(live.payload_encrypted, env));
  if (waiting) {
    if (!await spbServes(env, { accountId: live.account_id, nowMs })) return null;
    answer.status = 'approved';
    delete answer.subscribe_url;
  }
  return await consumeServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spb' }) ? answer : null;
}

async function refuseSppToEarlyAccess({ env, nonce, accountId, instance, nowMs }) {
  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  let inserted;
  try {
    const payloadEncrypted = await encryptEmail(JSON.stringify({ state: 'early_access' }), env);
    inserted = await insertServiceHandoff(env.DB, {
      handoffHash,
      accountId,
      service: 'spp',
      payloadEncrypted,
      createdAt: nowMs,
      expiresAt: nowMs + HANDOFF_TTL_MS,
    });
  } catch {
    return sppError(503);
  }
  // A duplicate is an idempotent refusal; audit only a fresh, instance-scoped handoff.
  if (inserted.ok && instance) {
    await insertSppMintAudit(env.DB, { accountId, instanceId: instance, scope: 'inference', outcome: 'refused_entitlement', nowMs });
  }
  return noStoreHtml(renderEnableSppApprovalRequired());
}

// Where a sign-in stands for turning confidential processing on for one journal: entitled
// (scout or paid, by the same predicate the engine's authorize uses), refused because a paid
// subscription already covers another journal, or not entitled.
// Read-only, by the same rule reconcileSppEntitlement writes: a paid subscription that is still
// serving decides; without one, an approved scout is entitled; otherwise not.
// A journal already bound to this sign-in can always be turned on again; a new one under a paid
// subscription is capped ('entitled_capped', enforced again atomically at bind).
async function sppTurnOnStanding(env, { accountId, instance, nowMs }) {
  const entitlement = await getEntitlement(env.DB, { accountId, service: SPP_HOSTED_SERVICE });
  if (paidSignalFromRow(entitlement)) {
    if (!isSppEntitledToServe(entitlement, Math.floor(nowMs / 1000), env)) return 'not_entitled';
    if (await hasSppBinding(env.DB, { accountId, instanceId: instance })) return 'entitled';
    return await hasOtherSppBinding(env.DB, { accountId, instanceId: instance }) ? 'journal_limit' : 'entitled_capped';
  }
  const scout = await getScoutApplicationStatusByAccount(env.DB, { accountId });
  return scout?.status === 'approved' ? 'entitled' : 'not_entitled';
}

// Before the sale, only an approved scout or a sign-in with a paid subscription that is still
// serving may turn it on. Read-only: nothing is written for a sign-in that is refused.
async function sppAllowedBeforeSale(env, { accountId, nowMs }) {
  const scout = await getScoutApplicationStatusByAccount(env.DB, { accountId });
  if (scout?.status === 'approved') return true;
  const entitlement = await getEntitlement(env.DB, { accountId, service: SPP_HOSTED_SERVICE });
  return entitlement?.source === 'stripe' && isSppEntitledToServe(entitlement, Math.floor(nowMs / 1000), env);
}

export async function handleEnableSppGet(req, env) {
  const url = new URL(req.url);
  const carries = url.searchParams.has('assertion') || url.searchParams.has('ca_pubkey');
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return applyProofHeaders(sppError(400), carries);
  const instance = parseOptionalInstance(url.searchParams);
  const proof = classifyProof(url.searchParams);
  const resumeQuery = sppResumeQuery(nonce, instance, proof);

  const session = await getValidSession(req, env, Date.now());
  if (!session) {
    return await guestAllows(env, 'spp', { nonce, instance, proof })
      ? guestPage(env, 'spp', { nonce, instance, proof, resumeQuery })
      : signInRedirect(env, ENABLE_SPP_PATH, resumeQuery);
  }

  const onSale = sppOnSale(env);
  const nowMs = Date.now();
  if (!onSale && !await sppAllowedBeforeSale(env, { accountId: session.account_id, nowMs })) {
    const allowed = await serviceEnableProofAllows(env, {
      service: 'spp',
      accountId: session.account_id,
      instanceId: instance,
      nonce,
      proof,
    });
    if (!allowed) return applyProofHeaders(sppError(400, proof), carries);

    return applyProofHeaders(
      await refuseSppToEarlyAccess({ env, nonce, accountId: session.account_id, instance, nowMs }),
      carries
    );
  }

  const csrf = await csrfToken(env);
  const payment = instance && await canPayOnTurnOn(env, { tag: 'spp', accountId: session.account_id, instance })
    ? { planTerms: sppPlanTerms(env) } : null;
  const consentDisclosure = await signConsentDisclosure({
    accountId: session.account_id,
    baseVersion: disclosureBase(SPP_CONSENT_DISCLOSURE_VERSION, payment),
    instanceId: instance ?? '',
    nonce,
    service: 'spp',
  }, env);
  return applyProofHeaders(
    noStoreHtml(renderEnableSppConsent({ csrf, nonce, instance, onSale, proof, consentDisclosure, payment })),
    carries,
  );
}

export async function handleEnableSppConfirm(req, env, ctx) {
  if (!originAllowed(req)) return noStoreResponse(forbidden());
  const form = await readForm(req);
  if (!form) return sppError(400);

  const nonce = (form.get('nonce')?.toString() || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return sppError(400);

  const session = await getValidSession(req, env, Date.now());
  if ((form.get('action')?.toString() || '') === 'cancel') return cancelled(env, 'spp', session);

  const instance = parseOptionalInstance(form);
  if (!instance) return sppError(400);
  const proof = classifyProof(form);
  const resumeQuery = sppResumeQuery(nonce, instance, proof);
  if (!session) {
    return guestCheckoutOn(env, 'spp') && proof.kind === 'supplied'
      ? guestConfirm(req, env, 'spp', { form, nonce, instance, proof, resumeQuery })
      : signInRedirect(env, ENABLE_SPP_PATH, resumeQuery);
  }
  const account = await getAccountTransparencyRow(env.DB, session.account_id);
  if (!account) {
    return redirect('/', 303, { 'Set-Cookie': clearSessionCookie(), 'Cache-Control': 'no-store' });
  }

  const csrf = await csrfToken(env);
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', csrf)) {
    return sppError(403);
  }

  if (form.get('data_ack')?.toString() !== 'yes') return sppError(400);

  const nowMs = Date.now();
  const accountId = session.account_id;

  const paying = isPayAction(form);
  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  const askAgain = async ({ payable, problem = '' }) => applyProofHeaders(
    noStoreHtml(renderEnableSppConsent({
      csrf, nonce, instance, onSale: sppOnSale(env), proof,
      consentDisclosure: await signConsentDisclosure({
        accountId,
        baseVersion: disclosureBase(SPP_CONSENT_DISCLOSURE_VERSION, payable),
        instanceId: instance,
        nonce,
        service: 'spp',
      }, env),
      payment: payable ? { planTerms: sppPlanTerms(env), problem, chosen: form.get('plan')?.toString() } : null,
    }), { status: 400 }),
    proof.kind === 'supplied',
  );
  // A second submit of the same turn-on (a double click, a resubmitted form, Back from Stripe)
  // changes nothing: the first one's answer is already waiting for the journal, and binding again
  // would replace the credential it carries. It is checked before the journal's proof, which can
  // run out while someone is on Stripe's page.
  const repeated = async () => {
    const existing = await ownTurnOn(env, { handoffHash, accountId, instance, service: 'spp' });
    return existing && repeatedSppTurnOn(env, { existing, handoffHash, accountId, instance, nowMs, form, askAgain });
  };
  const again = await repeated();
  if (again) return again;

  const allowed = await serviceEnableProofAllows(env, {
    service: 'spp',
    accountId,
    instanceId: instance,
    nonce,
    proof,
  });
  if (!allowed) return sppError(400, proof);

  // Another sign-in's nonce, or another journal's.
  if (await findServiceHandoffStatus(env.DB, { handoffHash, service: 'spp' })) return sppError(409);

  // Entitlement gate (read-only) paired with consent-locale HMAC verification so
  // an invalid or stale token never writes handoffs, audit rows, or bindings.
  const onSale = sppOnSale(env);
  const allowedBeforeSale = onSale ? true : await sppAllowedBeforeSale(env, { accountId, nowMs });

  const disclosureVersion = await verifyConsentDisclosure(
    singleConsentDisclosureField(form),
    { accountId, baseVersion: disclosureBase(SPP_CONSENT_DISCLOSURE_VERSION, paying), instanceId: instance, nonce, service: 'spp' },
    env,
  );
  if (!disclosureVersion) {
    if (!allowedBeforeSale) return applyProofHeaders(sppError(400), proof.kind === 'supplied');
    return askAgain({ payable: await canPayOnTurnOn(env, { tag: 'spp', accountId, instance }) });
  }

  if (!allowedBeforeSale) {
    return refuseSppToEarlyAccess({ env, nonce, accountId, instance, nowMs });
  }
  // A purchase of this turn-on made with no session is settled first: an open checkout is closed so
  // it can't also be paid, and one already paid is on its way to a sign-in, so nothing is bound here.
  const bought = await settleGuestPurchase(env, 'spp', instance, sppError);
  if (bought) return bought;
  const standing = await sppTurnOnStanding(env, { accountId, instance, nowMs });
  const payable = paying && standing === 'not_entitled' && await canPayOnTurnOn(env, { tag: 'spp', accountId, instance });
  if (payable) {
    const problem = paymentFormProblem(env, 'spp', form);
    if (problem) return askAgain({ payable, problem });
    // This journal is bound only once it is paid for. If another sign-in holds it that would be
    // refused, so it is refused now, before anyone pays.
    if (await journalHeldElsewhere(env.DB, 'spp', { accountId, instanceId: instance })) return sppError(409);
  }

  if (standing === 'not_entitled') {
    if (!onSale) return refuseSppToEarlyAccess({ env, nonce, accountId, instance, nowMs });
    // On sale: the consent is kept on a waiting handoff, not a binding, and no credential is
    // made. Each time the journal asks, the answer is worked out again, so the journal finishes
    // turning it on by itself once the subscription is active.
    const inserted = await insertSppHandoff({
      env,
      nonce,
      accountId,
      payload: {
        state: 'awaiting_subscription',
        instance_id: instance,
        consent_acked_at: nowMs,
        consent_disclosure_version: disclosureVersion,
        // Server-held authorization admitted by the verification above. Client fields
        // never supply this marker, and no signed assertion needs to be retained.
        possession_proved: proof.kind === 'supplied',
      },
      nowMs,
      ttlMs: SUBSCRIBE_WAIT_MS,
    });
    if (!inserted.ok) return inserted.reason === 'duplicate' ? await repeated() || sppError(409) : sppError(503);
    await insertSppMintAudit(env.DB, { accountId, instanceId: instance, scope: 'inference', outcome: 'refused_entitlement', nowMs });
    if (payable) return goToPayment(env, { tag: 'spp', accountId, form, nowMs });
    return noStoreHtml(renderEnableSppNeedsSubscription());
  }

  if (standing === 'journal_limit') {
    const inserted = await insertSppHandoff({
      env,
      nonce,
      accountId,
      payload: { state: 'journal_limit', subscribe_url: SPP_SUBSCRIBE_URL },
      nowMs,
      ttlMs: HANDOFF_TTL_MS,
    });
    if (!inserted.ok) return inserted.reason === 'duplicate' ? await repeated() || sppError(409) : sppError(503);
    await insertSppMintAudit(env.DB, { accountId, instanceId: instance, scope: 'inference', outcome: 'refused_entitlement', nowMs });
    return noStoreHtml(renderEnableSppJournalLimit());
  }

  let payload;
  try {
    payload = await bindAndMintSpp(env, {
      accountId,
      instance,
      consentAckedAt: nowMs,
      nowMs,
      capped: standing === 'entitled_capped',
      consentDisclosureVersion: disclosureVersion,
      nonce,
    });
  } catch {
    // The transaction rolled back; a losing submit cannot replace the token
    // delivered by the existing handoff.
    return sppError(503);
  }
  if (payload === 'journal_limit') {
    const inserted = await insertSppHandoff({
      env, nonce, accountId, payload: { state: 'journal_limit', subscribe_url: SPP_SUBSCRIBE_URL }, nowMs, ttlMs: HANDOFF_TTL_MS,
    });
    if (!inserted.ok) return inserted.reason === 'duplicate' ? await repeated() || sppError(409) : sppError(503);
    return noStoreHtml(renderEnableSppJournalLimit());
  }
  if (!payload) return sppError(409);
  // Paid first: a scout reconcile never lapses or overwrites a paying owner's subscription.
  await reconcileSppEntitlement(env, accountId, nowMs, ctx);
  await insertSppMintAudit(env.DB, { accountId, instanceId: instance, scope: 'inference', outcome: 'minted', nowMs });
  return noStoreHtml(renderEnableSppDone());
}

// The page for a turn-on that was already submitted: what the first submit's answer says now,
// never "on" for a journal that is still waiting, was refused, or never collected its answer.
async function repeatedSppTurnOn(env, { existing, handoffHash, accountId, instance, nowMs, form, askAgain }) {
  // A collected answer stays readable until it is swept; an uncollected one only while it is live.
  const stored = existing.consumed_at != null
    ? existing
    : await peekServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spp' });
  if (!stored) return sppError(409);
  const { answer } = existing;
  if (answer.state === 'journal_limit') return noStoreHtml(renderEnableSppJournalLimit());
  if (answer.state === 'early_access') return noStoreHtml(renderEnableSppApprovalRequired());
  if (answer.state === 'awaiting_subscription' && existing.consumed_at == null) {
    if (isPayAction(form)) return paySppWait(env, { accountId, instance, nowMs, form, askAgain });
    return noStoreHtml(renderEnableSppNeedsSubscription());
  }
  const binding = await getSppBindingConsent(env.DB, { accountId, instanceId: instance });
  if (answer.state === 'approved' && binding) return noStoreHtml(renderEnableSppDone());
  // A wait that ended does not say how. It turned the journal on only if the binding carries this
  // consent: an older binding outlives a lapsed subscription and proves nothing here.
  if (answer.state === 'awaiting_subscription' && binding?.consent_acked_at === answer.consent_acked_at) {
    return noStoreHtml(renderEnableSppDone());
  }
  return sppError(409);
}

// Paying for a turn-on that is still waiting: on to Stripe, unless it has been paid for since.
async function paySppWait(env, { accountId, instance, nowMs, form, askAgain }) {
  const standing = await sppTurnOnStanding(env, { accountId, instance, nowMs });
  if (standing === 'journal_limit') return noStoreHtml(renderEnableSppJournalLimit());
  if (standing !== 'not_entitled') return noStoreHtml(renderEnableSppDone());
  const bought = await settleGuestPurchase(env, 'spp', instance, sppError);
  if (bought) return bought;
  // What the first submit checked can have changed since: nobody pays for a journal this sign-in
  // could no longer turn on.
  if (await journalHeldElsewhere(env.DB, 'spp', { accountId, instanceId: instance })) return sppError(409);
  if (!await canPayOnTurnOn(env, { tag: 'spp', accountId, instance })) return noStoreHtml(renderEnableSppNeedsSubscription());
  const problem = paymentFormProblem(env, 'spp', form);
  return problem ? askAgain({ payable: true, problem }) : goToPayment(env, { tag: 'spp', accountId, form, nowMs });
}

// Binds the journal to the sign-in and makes its credential. 'journal_limit' when a paid
// subscription already covers another journal (capped), null when another active sign-in already
// holds this journal: either way nothing is bound or issued.
async function bindAndMintSpp(env, {
  accountId,
  instance,
  consentAckedAt,
  nowMs,
  capped = false,
  consentDisclosureVersion,
  allowLegacyVersion = false,
  nonce,
}) {
  const validVersion = typeof consentDisclosureVersion === 'string' && (
    LOCALIZED_CONSENT_VERSION_REGEX.test(consentDisclosureVersion)
    || (allowLegacyVersion && consentDisclosureVersion === LEGACY_SPP_WAITING_DISCLOSURE_VERSION)
  );
  if (!validVersion) throw new Error('invalid consent disclosure version');
  const token = generateSessionToken();
  const tokenHash = await hashWithPepper(token, env);
  const payload = sppAnswer(env, { accountId, instance, token, nowMs });
  const handoff = nonce ? {
    handoffHash: await hashServiceHandoffNonce(nonce, env),
    payloadEncrypted: await encryptEmail(JSON.stringify(payload), env),
    createdAt: nowMs,
    expiresAt: nowMs + HANDOFF_TTL_MS,
  } : undefined;
  const bound = await upsertSppBinding(env.DB, {
    accountId,
    instanceId: instance,
    tokenHash,
    nowMs,
    consentAckedAt,
    consentDisclosureVersion,
    capped,
    handoff,
  });
  if (!bound) {
    if (capped && await hasOtherSppBinding(env.DB, { accountId, instanceId: instance })) return 'journal_limit';
    return null;
  }
  return payload;
}

async function insertSppHandoff({ env, nonce, accountId, payload, nowMs, ttlMs }) {
  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  try {
    const payloadEncrypted = await encryptEmail(JSON.stringify(payload), env);
    const inserted = await insertServiceHandoff(env.DB, {
      handoffHash,
      accountId,
      service: 'spp',
      payloadEncrypted,
      createdAt: nowMs,
      expiresAt: nowMs + ttlMs,
    });
    return inserted.ok ? { ok: true } : { ok: false, reason: 'duplicate' };
  } catch {
    return { ok: false, reason: 'error' };
  }
}

// A waiting turn-on, asked again. Not entitled yet: the same needs_subscription answer, and the
// handoff stays open. Entitled now: the handoff is consumed (once, atomically), then the journal
// is bound and its credential made, or refused when a paid subscription covers another journal.
async function resolveWaitingSpp(env, { handoffHash, accountId, waiting, nowMs }) {
  const instance = typeof waiting.instance_id === 'string' && INSTANCE_ID_REGEX.test(waiting.instance_id)
    ? waiting.instance_id
    : null;
  if (!instance) return handoffJson({ error: 'gone' }, { status: 410 });
  const disclosureVersion = isValidWaitingSppDisclosureVersion(waiting.consent_disclosure_version)
    ? waiting.consent_disclosure_version
    : null;
  if (!disclosureVersion) return handoffJson({ error: 'gone' }, { status: 410 });
  let standing;
  try {
    // An unsigned consent admitted before enforcement cannot later create a first
    // binding. A verified consent can finish within this handoff's existing TTL.
    if (env.SERVICE_ENABLE_PROOF_REQUIRED === 'true'
      && waiting.possession_proved !== true
      && !await accountHoldsServiceBinding(env.DB, 'spp', accountId, instance)) {
      return handoffJson({ error: 'invalid_request' }, { status: 400 });
    }
    standing = await sppTurnOnStanding(env, { accountId, instance, nowMs });
  } catch (error) {
    return sppPollFailed(error);
  }
  const noCache = { headers: { Pragma: 'no-cache' } };
  if (standing === 'not_entitled') {
    // The sale was switched off while this turn-on waited: the answer from before the sale.
    if (!sppOnSale(env)) {
      const consumed = await consumeServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spp' });
      if (!consumed) return handoffJson({ error: 'gone' }, { status: 410 });
      return handoffJson({ state: 'early_access' }, noCache);
    }
    return handoffJson({ state: 'needs_subscription', subscribe_url: SPP_SUBSCRIBE_URL }, noCache);
  }
  // Consumed once, atomically, before anything is bound: only one poll can mint.
  const consumed = await consumeServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spp' });
  if (!consumed) return handoffJson({ error: 'gone' }, { status: 410 });
  const limit = { state: 'journal_limit', subscribe_url: SPP_SUBSCRIBE_URL };
  if (standing === 'journal_limit') {
    await bestEffort(() => insertSppMintAudit(env.DB, { accountId, instanceId: instance, scope: 'inference', outcome: 'refused_entitlement', nowMs }));
    return handoffJson(limit, noCache);
  }
  const consentAckedAt = Number.isInteger(waiting.consent_acked_at) ? waiting.consent_acked_at : nowMs;
  const payload = await bindAndMintSpp(env, {
    accountId,
    instance,
    consentAckedAt,
    nowMs,
    capped: standing === 'entitled_capped',
    consentDisclosureVersion: disclosureVersion,
    allowLegacyVersion: true,
  });
  if (payload === 'journal_limit') return handoffJson(limit, noCache);
  if (!payload) return handoffJson({ error: 'gone' }, { status: 410 });
  // The credential is bound; from here nothing may stop it reaching the journal.
  await bestEffort(() => reconcileSppEntitlement(env, accountId, nowMs));
  await bestEffort(() => insertSppMintAudit(env.DB, { accountId, instanceId: instance, scope: 'inference', outcome: 'minted', nowMs }));
  return handoffJson(payload, noCache);
}

async function bestEffort(step) {
  try {
    await step();
  } catch {
    console.warn('spp_handoff_followup_failed');
  }
}

export async function handleHandoffSpp(req, env) {
  const url = new URL(req.url);
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return handoffJson({ error: 'invalid_request' }, { status: 400 });

  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  const started = Date.now();
  while (Date.now() - started <= HANDOFF_POLL_BUDGET_MS) {
    const nowMs = Date.now();
    let waiting = null;
    try {
      const guest = await guestCredential(env, 'spp', handoffHash, nowMs);
      if (guest?.answer) return handoffJson(guest.answer, { headers: { Pragma: 'no-cache' } });
      if (guest?.gone) return handoffJson({ error: 'gone' }, { status: 410 });
      const live = guest ? null : await peekServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spp' });
      if (live) {
        // Opened before it is collected, so an answer that can't be read is never spent.
        const payload = JSON.parse(await decryptEmail(live.payload_encrypted, env));
        if (payload?.state === 'awaiting_subscription') waiting = { accountId: live.account_id, waiting: payload };
        else if (await consumeServiceHandoff(env.DB, { handoffHash, nowMs, service: 'spp' })) {
          return handoffJson(payload, { headers: { Pragma: 'no-cache' } });
        }
      }
      if (!waiting) {
        const status = guest ? null : await findServiceHandoffStatus(env.DB, { handoffHash, service: 'spp' });
        if (status && (status.consumed_at != null || status.expires_at <= nowMs)) {
          return handoffJson({ error: 'gone' }, { status: 410 });
        }
      }
    } catch (error) {
      return sppPollFailed(error);
    }
    if (waiting) return resolveWaitingSpp(env, { handoffHash, ...waiting, nowMs });

    const elapsed = Date.now() - started;
    if (elapsed >= HANDOFF_POLL_BUDGET_MS) break;
    await sleep(Math.min(HANDOFF_POLL_MS, HANDOFF_POLL_BUDGET_MS - elapsed));
  }
  return nothingYet();
}

const nothingYet = () => new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });

// The journal gives up on any answer but "nothing yet", so a read that failed says just that.
function sppPollFailed(error) {
  console.warn(JSON.stringify({ event: 'spp_handoff_poll_failed', error: error?.name || 'unknown', code: error?.code ?? null }));
  return nothingYet();
}

// A consent token can only complete the disclosure the owner actually saw.
function smeDisclosure(env) {
  return env.PDS_ENABLED === 'true' ? 'sme-consent-v5-shared' : SME_CONSENT_DISCLOSURE_VERSION;
}

export async function handleEnableSmeGet(req, env) {
  const url = new URL(req.url);
  const carries = url.searchParams.has('assertion') || url.searchParams.has('ca_pubkey');
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return applyProofHeaders(smeError(400), carries);
  const instance = parseOptionalInstance(url.searchParams);
  if (!instance) return applyProofHeaders(smeError(400), carries);
  const proof = classifyProof(url.searchParams);
  const resumeQuery = smeResumeQuery(nonce, instance, proof);

  const session = await getValidSession(req, env, Date.now());
  if (!session) {
    return await guestAllows(env, 'sme', { nonce, instance, proof })
      ? guestPage(env, 'sme', { nonce, instance, proof, resumeQuery })
      : signInRedirect(env, ENABLE_SME_PATH, resumeQuery);
  }

  const csrf = await csrfToken(env);
  const payment = await canPayOnTurnOn(env, { tag: 'sme', accountId: session.account_id, instance }) ? {} : null;
  const consentDisclosure = await signConsentDisclosure({
    accountId: session.account_id,
    baseVersion: disclosureBase(smeDisclosure(env), payment),
    instanceId: instance,
    nonce,
    service: 'sme',
  }, env);
  return applyProofHeaders(
    noStoreHtml(renderEnableSmeConsent({ csrf, nonce, instance, proof, shared: env.PDS_ENABLED === 'true', consentDisclosure, payment })),
    carries,
  );
}

// ---- the turn-on for a visitor with no session ----

// What differs by service on the page that sells it to someone who isn't signed in. `waitMs` is set
// where the journal's own signature says how long it waits: past that, nothing may be paid for.
const GUEST_TURN_ON = {
  sme: {
    path: ENABLE_SME_PATH, disclosure: smeDisclosure, render: renderEnableSmeConsent, error: smeError,
  },
  spp: {
    path: ENABLE_SPP_PATH, disclosure: () => SPP_CONSENT_DISCLOSURE_VERSION, render: renderEnableSppConsent, error: sppError,
    waitMs: SPP_WAIT_MS, acknowledged: true,
  },
  spb: {
    path: ENABLE_SPB_PATH, disclosure: () => SPB_CONSENT_DISCLOSURE_VERSION, render: renderEnableSpbConsent, error: spbError,
    waitMs: SPB_WAIT_MS,
  },
};

// Offered only with the journal's own signed proof.
async function guestAllows(env, tag, { nonce, instance, proof }) {
  return guestCheckoutOn(env, tag) && proof.kind === 'supplied'
    && serviceEnableProofAllows(env, { service: tag, accountId: '', instanceId: instance, nonce, proof });
}

// The sign-in that holds this journal for solstone.me, and whether it has the service.
async function smeJournalHolder(env, instance, nowMs) {
  const held = await findUniqueSmeBindingAccount(env.DB, instance);
  if (!held || await getActiveDeletionForAccount(env.DB, held.accountId)) return { accountId: '', served: false };
  const entitlement = await getEntitlement(env.DB, { accountId: held.accountId, service: SME_HOSTED_SERVICE });
  return { accountId: held.accountId, served: isSmeEntitledToServe(entitlement, Math.floor(nowMs / 1000), env) };
}

// Who already has this journal. Held and not covered, its sign-in is the way to it. Only solstone.me
// has a page for one that is covered: the others would hand out a credential.
async function guestHolder(env, tag, instance, nowMs) {
  if (tag !== 'sme') return { held: await journalHeld(env.DB, tag, instance), covered: false };
  const holder = await smeJournalHolder(env, instance, nowMs);
  return { held: Boolean(holder.accountId), covered: holder.served, accountId: holder.accountId };
}

// The text someone with no session agrees to differs from the signed-in one, so it has its own versions.
const guestDisclosureBase = (env, tag, paying) => `${disclosureBase(GUEST_TURN_ON[tag].disclosure(env), paying)}-guest`;
const GUEST_ACCOUNT = 'guest';

const guestStillOff = (env, tag) => redirect(guestStoppedPath(tag), 303, { 'Cache-Control': 'no-store' });

async function guestPage(env, tag, { nonce, instance, proof, resumeQuery, problem = '', chosen = '', status = 200 }) {
  const { path, render, waitMs, error } = GUEST_TURN_ON[tag];
  const nowMs = Date.now();
  const { held, covered } = await guestHolder(env, tag, instance, nowMs);
  if (held && !covered) return signInRedirect(env, path, resumeQuery);
  if (waitMs && await waitEnds(tag, waitMs, { proof, instance, nonce, nowMs }) <= nowMs) {
    // Someone who paid and came back is told what became of it, not that nothing was charged. Stripe
    // can know before we do.
    let earlier;
    try {
      earlier = await resumeGuestCheckout(env, { tag, handoffHash: await hashServiceHandoffNonce(nonce, env), instance, nowMs });
    } catch {
      return error(503);
    }
    return earlier.location ? redirect(earlier.location, 303, { 'Cache-Control': 'no-store' }) : guestStillOff(env, tag);
  }
  const resume = await signEnableResume(path, resumeQuery, env);
  const consentDisclosure = await signConsentDisclosure({
    accountId: GUEST_ACCOUNT,
    baseVersion: guestDisclosureBase(env, tag, !covered),
    instanceId: instance,
    nonce,
    service: tag,
  }, env);
  return applyProofHeaders(
    noStoreHtml(render({
      csrf: await csrfToken(env), nonce, instance, proof, consentDisclosure, onSale: true,
      payment: covered ? null : { problem, chosen, planTerms: pickedPlan(env, tag, null).planTerms },
      buyer: { signInHref: `/?next=${encodeURIComponent(resume.next)}&next_sig=${encodeURIComponent(resume.nextSig)}`, covered },
    }), { status }),
    true,
  );
}

async function guestConfirm(req, env, tag, { form, nonce, instance, proof, resumeQuery }) {
  const { path, error, waitMs, acknowledged } = GUEST_TURN_ON[tag];
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', await csrfToken(env))) return error(403);
  if (acknowledged && form.get('data_ack')?.toString() !== 'yes') return error(400);
  const nowMs = Date.now();
  const paying = isPayAction(form);
  const { plan, priceId, planTerms } = pickedPlan(env, tag, form);
  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  // Looked up before the proof, which can run out while someone is on Stripe's page.
  let earlier;
  try {
    earlier = await resumeGuestCheckout(env, { tag, handoffHash, instance, plan, nowMs });
  } catch {
    return error(503);
  }
  if (earlier.conflict) return error(409);
  if (earlier.location) return redirect(earlier.location, 303, { 'Cache-Control': 'no-store' });
  if (earlier.over) return guestStillOff(env, tag);
  if (!await guestAllows(env, tag, { nonce, instance, proof })) return error(400, proof);
  const waitEndsAt = waitMs ? await waitEnds(tag, waitMs, { proof, instance, nonce, nowMs }) : undefined;
  if (waitMs && waitEndsAt <= nowMs) return guestStillOff(env, tag);

  const holder = await guestHolder(env, tag, instance, nowMs);
  if (holder.held && !holder.covered) return signInRedirect(env, path, resumeQuery);
  const again = (problem = '') => guestPage(env, tag, {
    nonce, instance, proof, resumeQuery, problem, chosen: form.get('plan')?.toString(), status: 400,
  });
  const disclosureVersion = await verifyConsentDisclosure(
    singleConsentDisclosureField(form),
    { accountId: GUEST_ACCOUNT, baseVersion: guestDisclosureBase(env, tag, paying), instanceId: instance, nonce, service: tag },
    env,
  );
  if (!disclosureVersion) return again();
  if (await findServiceHandoffStatus(env.DB, { handoffHash, service: tag })) return error(409);

  if (holder.covered) return allowCoveredJournal(env, { holder, handoffHash, instance, disclosureVersion, nowMs });

  // The page changed under them (the journal stopped being covered): show the one that takes payment.
  if (!paying) return again();
  const problem = paymentFormProblem(env, tag, form);
  if (problem) return again(problem);
  if (await rateLimited(req, env)) return error(503);
  const opened = await openGuestCheckout(req, env, {
    tag,
    row: earlier.row,
    handoffHash,
    instance,
    disclosureVersion,
    startNow: startNowRequest(env, form),
    plan,
    priceId,
    planTerms,
    nowMs,
    waitEndsAt,
  });
  if (!opened) return error(503);
  return redirect(opened.location, 303, { 'Cache-Control': 'no-store', ...opened.headers });
}

// solstone.me is already covered for this journal, so there is nothing to pay. The consent goes on
// the sign-in that holds it.
async function allowCoveredJournal(env, { holder, handoffHash, instance, disclosureVersion, nowMs }) {
  const bound = await upsertSmeBinding(env.DB, {
    accountId: holder.accountId, instanceId: instance, nowMs,
    consentAckedAt: nowMs, consentDisclosureVersion: disclosureVersion,
  });
  if (!bound) return smeError(409);
  const answer = { service: 'sme', state: 'approved', approved_at: new Date(nowMs).toISOString() };
  const inserted = await insertServiceHandoff(env.DB, {
    handoffHash,
    accountId: holder.accountId,
    service: 'sme',
    payloadEncrypted: await encryptEmail(JSON.stringify(answer), env),
    createdAt: nowMs,
    expiresAt: nowMs + HANDOFF_TTL_MS,
  });
  return inserted.ok ? noStoreHtml(renderEnableSmeDone()) : smeError(409);
}

// Someone who isn't signed in goes to the page that says it is still off; a sign-in goes home.
function cancelled(env, tag, session) {
  const to = !session && guestCheckoutOn(env, tag) ? guestStoppedPath(tag) : '/';
  return redirect(to, 303, { 'Cache-Control': 'no-store' });
}

// Null when nothing bought without a session stands in the way of a signed-in turn-on.
async function settleGuestPurchase(env, tag, instance, error) {
  try {
    const paid = await closeGuestCheckouts(env, instance, tag);
    return paid ? redirect(guestPaidPath(tag, paid), 303, { 'Cache-Control': 'no-store' }) : null;
  } catch {
    console.warn(JSON.stringify({ event: 'guest_checkout_close_failed' }));
    return error(503);
  }
}

export async function handleEnableSmeConfirm(req, env, ctx) {
  if (!originAllowed(req)) return noStoreResponse(forbidden());
  const form = await readForm(req);
  if (!form) return smeError(400);

  const nonce = (form.get('nonce')?.toString() || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return smeError(400);

  const session = await getValidSession(req, env, Date.now());
  if ((form.get('action')?.toString() || '') === 'cancel') return cancelled(env, 'sme', session);

  const instance = parseOptionalInstance(form);
  if (!instance) return smeError(400);
  const proof = classifyProof(form);
  const resumeQuery = smeResumeQuery(nonce, instance, proof);
  if (!session) {
    return guestCheckoutOn(env, 'sme') && proof.kind === 'supplied'
      ? guestConfirm(req, env, 'sme', { form, nonce, instance, proof, resumeQuery })
      : signInRedirect(env, ENABLE_SME_PATH, resumeQuery);
  }
  const account = await getAccountTransparencyRow(env.DB, session.account_id);
  if (!account) {
    return redirect('/', 303, { 'Set-Cookie': clearSessionCookie(), 'Cache-Control': 'no-store' });
  }

  const csrf = await csrfToken(env);
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', csrf)) {
    return smeError(403);
  }

  // The shared variant's acknowledgement is enforced here, not by the form: without it, no binding.
  if (env.PDS_ENABLED === 'true' && form.get('data_ack')?.toString() !== 'yes') return smeError(400);

  const nowMs = Date.now();
  const accountId = session.account_id;
  const paying = isPayAction(form);
  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  const askAgain = async ({ payable, problem = '' }) => applyProofHeaders(
    noStoreHtml(renderEnableSmeConsent({
      csrf, nonce, instance, proof, shared: env.PDS_ENABLED === 'true',
      consentDisclosure: await signConsentDisclosure({
        accountId,
        baseVersion: disclosureBase(smeDisclosure(env), payable),
        instanceId: instance,
        nonce,
        service: 'sme',
      }, env),
      payment: payable ? { problem } : null,
    }), { status: 400 }),
    proof.kind === 'supplied',
  );
  const repeated = async () => {
    const existing = await ownTurnOn(env, { handoffHash, accountId, instance, service: 'sme' });
    return existing && repeatedTurnOn(env, {
      tag: 'sme', instance, existing, accountId, form, nowMs,
      serving: async () => isSmeEntitledToServe(
        await getEntitlement(env.DB, { accountId, service: SME_HOSTED_SERVICE }), Math.floor(nowMs / 1000), env,
      ),
      done: renderEnableSmeDone, needsPayment: (problem) => askAgain({ payable: true, problem }), error: smeError,
    });
  };
  const again = await repeated();
  if (again) return again;

  const allowed = await serviceEnableProofAllows(env, {
    service: 'sme',
    accountId,
    instanceId: instance,
    nonce,
    proof,
  });
  if (!allowed) return smeError(400, proof);

  // The binding records the owner's consent for this journal; it does not depend on
  // payment. Whether this journal can actually connect is the mint's entitlement gate,
  // so an owner who consents before subscribing is not asked again afterward.
  const disclosureVersion = await verifyConsentDisclosure(
    singleConsentDisclosureField(form),
    { accountId, baseVersion: disclosureBase(smeDisclosure(env), paying), instanceId: instance, nonce, service: 'sme' },
    env,
  );
  if (!disclosureVersion) {
    return askAgain({ payable: await canPayOnTurnOn(env, { tag: 'sme', accountId, instance }) });
  }
  // A used nonce already has its answer: refuse it before the binding or entitlement changes.
  if (await findServiceHandoffStatus(env.DB, { handoffHash, service: 'sme' })) return smeError(409);
  const payable = paying && await canPayOnTurnOn(env, { tag: 'sme', accountId, instance });
  const problem = payable ? paymentFormProblem(env, 'sme', form) : '';
  if (problem) return askAgain({ payable, problem });
  // A checkout this journal opened with no session is closed first, so it can't also be paid.
  const settled = await settleGuestPurchase(env, 'sme', instance, smeError);
  if (payable && settled) return settled;
  const bound = await upsertSmeBinding(env.DB, {
    accountId,
    instanceId: instance,
    nowMs,
    consentAckedAt: nowMs,
    consentDisclosureVersion: disclosureVersion,
  });
  // This journal is already held by another active sign-in: nothing is bound or reconciled.
  if (!bound) return smeError(409);
  await reconcileSmeEntitlement(env, accountId, nowMs, ctx);
  const entitlement = await getEntitlement(env.DB, { accountId, service: SME_HOSTED_SERVICE });
  // The same predicate the mint gates on, so the handoff never says approved for a
  // journal the mint will refuse.
  const entitled = isSmeEntitledToServe(entitlement, Math.floor(nowMs / 1000), env);
  const payload = entitled
    ? { service: 'sme', state: 'approved', approved_at: new Date(nowMs).toISOString() }
    : {
        service: 'sme',
        state: 'needs_subscription',
        subscribe_url: `${new URL(req.url).origin}${SME_SERVICE_PATH}`,
      };
  let inserted;
  try {
    const payloadEncrypted = await encryptEmail(JSON.stringify(payload), env);
    inserted = await insertServiceHandoff(env.DB, {
      handoffHash,
      accountId,
      service: 'sme',
      payloadEncrypted,
      createdAt: nowMs,
      expiresAt: nowMs + HANDOFF_TTL_MS,
    });
  } catch {
    return smeError(503);
  }
  // Two submits together: the other one's answer is in place, so this one follows it.
  if (!inserted.ok) return await repeated() || smeError(409);
  if (!entitled && payable) return goToPayment(env, { tag: 'sme', accountId, form, nowMs });
  if (!entitled) return noStoreHtml(renderEnableSmeNeedsSubscription());
  return noStoreHtml(renderEnableSmeDone());
}

export async function handleHandoffSpa(req, env) {
  // Byte-for-byte mirror of handleHandoffSpp with service: 'sme'.
  const url = new URL(req.url);
  const nonce = (url.searchParams.get('nonce') || '').trim().toUpperCase();
  if (!NONCE_REGEX.test(nonce)) return handoffJson({ error: 'invalid_request' }, { status: 400 });

  const handoffHash = await hashServiceHandoffNonce(nonce, env);
  const started = Date.now();
  while (Date.now() - started <= HANDOFF_POLL_BUDGET_MS) {
    const nowMs = Date.now();
    const consumed = await consumeServiceHandoff(env.DB, { handoffHash, nowMs, service: 'sme' });
    if (consumed) {
      const plaintext = await decryptEmail(consumed.payload_encrypted, env);
      return handoffJson(JSON.parse(plaintext), { headers: { Pragma: 'no-cache' } });
    }

    const status = await findServiceHandoffStatus(env.DB, { handoffHash, service: 'sme' });
    if (status && (status.consumed_at != null || status.expires_at <= nowMs)) {
      return handoffJson({ error: 'gone' }, { status: 410 });
    }
    // Paid without signing in: the journal hears nothing until the purchase is on a sign-in.
    const guest = status ? null : await guestHandoff(env, handoffHash, nowMs);
    if (guest?.answer) return handoffJson(guest.answer, { headers: { Pragma: 'no-cache' } });
    if (guest?.gone) return handoffJson({ error: 'gone' }, { status: 410 });

    const elapsed = Date.now() - started;
    if (elapsed >= HANDOFF_POLL_BUDGET_MS) break;
    await sleep(Math.min(HANDOFF_POLL_MS, HANDOFF_POLL_BUDGET_MS - elapsed));
  }
  return new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });
}

function appendProofParams(params, proof) {
  if (!proof || proof.kind !== 'supplied') return;
  for (const assertion of proof.assertions) {
    params.append('assertion', assertion);
  }
  for (const caPubkey of proof.caPubkeys) {
    params.append('ca_pubkey', caPubkey);
  }
}

function splResumeQuery(nonce, instance, proof = null) {
  const params = new URLSearchParams({ nonce });
  if (instance) params.set('instance', instance);
  appendProofParams(params, proof);
  return `?${params.toString()}`;
}

function spbResumeQuery(nonce, instance, restore = false, proof = null) {
  const params = new URLSearchParams({ nonce });
  if (restore) params.set('intent', 'restore-v2');
  if (instance) params.set('instance', instance);
  appendProofParams(params, proof);
  return `?${params.toString()}`;
}

function sppResumeQuery(nonce, instance, proof = null) {
  const params = new URLSearchParams({ nonce });
  if (instance) params.set('instance', instance);
  appendProofParams(params, proof);
  return `?${params.toString()}`;
}

function smeResumeQuery(nonce, instance, proof = null) {
  const params = new URLSearchParams({ nonce, instance });
  appendProofParams(params, proof);
  return `?${params.toString()}`;
}

function parseOptionalInstance(params) {
  const values = params.getAll('instance');
  if (values.length !== 1) return null;
  const instance = values[0]?.toString() || '';
  return INSTANCE_ID_REGEX.test(instance) ? instance : null;
}

function isRestoreIntent(value) {
  return (value || '').toString().trim() === 'restore-v2';
}

function isSplEntitled(entitlement) {
  return entitlement?.status === 'active' || entitlement?.status === 'past_due';
}

export async function signInRedirect(env, path, queryString) {
  const resume = await signEnableResume(path, queryString, env);
  const carries = resumeCarriesProof(queryString);
  const headers = {
    'Cache-Control': 'no-store',
    'X-Robots-Tag': 'noindex',
  };
  if (carries) {
    headers['Referrer-Policy'] = 'no-referrer';
  }
  return redirect(`/?next=${encodeURIComponent(resume.next)}&next_sig=${encodeURIComponent(resume.nextSig)}`, 303, headers);
}

async function csrfToken(env) {
  return hashKey('csrf', 'account', env);
}

async function readForm(req) {
  try {
    const form = await req.formData();
    // Native form encoding converts the canonical PEM's LF to CRLF.
    // Keep multiplicity and all other malformed input intact for classification.
    const keys = form.getAll('ca_pubkey');
    if (keys.length === 1 && typeof keys[0] === 'string') {
      form.set('ca_pubkey', keys[0].replace(/\r\n/g, '\n'));
    }
    return form;
  } catch {
    return null;
  }
}

const PORTAL_RETURN_PATHS = new Set([
  '/sign-in', '/sign-in/sessions', '/sign-in/passkeys', '/sign-in/emails',
  '/sign-in/lost-passkey', '/sign-in/lost-passkey/ask',
  '/transparency', '/billing', '/private-network', '/confidential-processing', '/scout',
  '/services/backup', '/services/solstone-me',
]);

const PURCHASE_PATHS = new Set(['/services/backup', '/services/solstone-me', '/confidential-processing']);

export async function portalSignInHref(env, path, { purchase = false } = {}) {
  if (purchase && !PURCHASE_PATHS.has(path)) throw new Error('invalid purchase destination');
  if (!PORTAL_RETURN_PATHS.has(path)) throw new Error('invalid portal destination');
  return (await signInRedirect(env, path, purchase ? '?receipt=1' : '')).headers.get('Location');
}

export function canResumePortal(path) {
  return PORTAL_RETURN_PATHS.has(path);
}

function normalizeResume(path, queryString) {
  if (queryString === '?receipt=1' && PURCHASE_PATHS.has(path)) return { path, queryString };
  if (queryString === '' && canResumePortal(path)) return { path, queryString };
  if (typeof path !== 'string' || typeof queryString !== 'string') return null;
  if (path === '/support' && /^\?handoff=[A-Za-z0-9_-]{43}$/.test(queryString)) return { path, queryString };
  if (queryString === '' && isSupportResumePath(path)) return { path, queryString };
  if (!queryString.startsWith('?')) return null;
  const validator = RESUME_PATH_WHITELIST.get(path);
  if (!validator) return null;
  const params = new URLSearchParams(queryString.slice(1));
  if (!validator(params)) return null;
  return { path, queryString };
}

function isSupportResumePath(path) {
  if (path === '/support' || path === '/support/closed') return true;
  const parts = path.split('/');
  return parts.length === 3 && parts[1] === 'support' && SUPPORT_ID_REGEX.test(parts[2]);
}

function validateSplResumeParams(params) {
  const nonceValues = params.getAll('nonce');
  const instanceValues = params.getAll('instance');
  if (nonceValues.length !== 1 || !NONCE_REGEX.test(nonceValues[0])) return false;
  if (instanceValues.length === 0) return true;
  return instanceValues.length === 1 && INSTANCE_ID_REGEX.test(instanceValues[0]);
}

function validateSpbResumeParams(params) {
  const nonceValues = params.getAll('nonce');
  const instanceValues = params.getAll('instance');
  const intentValues = params.getAll('intent');
  if (nonceValues.length !== 1 || !NONCE_REGEX.test(nonceValues[0])) return false;
  if (intentValues.length > 0) {
    return intentValues.length === 1 && intentValues[0] === 'restore-v2' && instanceValues.length === 0;
  }
  if (instanceValues.length === 0) return true;
  return instanceValues.length === 1 && INSTANCE_ID_REGEX.test(instanceValues[0]);
}

function validateSppResumeParams(params) {
  const nonceValues = params.getAll('nonce');
  const instanceValues = params.getAll('instance');
  if (nonceValues.length !== 1 || !NONCE_REGEX.test(nonceValues[0])) return false;
  if (instanceValues.length === 0) return true;
  return instanceValues.length === 1 && INSTANCE_ID_REGEX.test(instanceValues[0]);
}

function validateSmeResumeParams(params) {
  const nonceValues = params.getAll('nonce');
  const instanceValues = params.getAll('instance');
  if (nonceValues.length !== 1 || !NONCE_REGEX.test(nonceValues[0])) return false;
  return instanceValues.length === 1 && INSTANCE_ID_REGEX.test(instanceValues[0]);
}

function enableErrorReason(status) {
  if (status === 409) return 'conflict';
  if (status >= 500) return 'unavailable';
  return 'invalid';
}

function splError(status, proof = null) {
  return noStoreHtml(renderEnableSplError({ journalUpdate: proof?.kind === 'absent', reason: enableErrorReason(status) }), { status });
}

function spbError(status, proof = null) {
  return noStoreHtml(renderEnableSpbError({ journalUpdate: proof?.kind === 'absent', reason: enableErrorReason(status) }), { status });
}

function sppError(status, proof = null) {
  return noStoreHtml(renderEnableSppError({ journalUpdate: proof?.kind === 'absent', reason: enableErrorReason(status) }), { status });
}

function smeError(status, proof = null) {
  return noStoreHtml(renderEnableSmeError({ journalUpdate: proof?.kind === 'absent', reason: enableErrorReason(status) }), { status });
}

function noStoreHtml(body, init = {}) {
  return html(body, {
    ...init,
    headers: { 'Cache-Control': 'no-store', ...(init.headers || {}) },
  });
}

function noStoreResponse(response) {
  response.headers.set('Cache-Control', 'no-store');
  return response;
}

function handoffJson(body, init = {}) {
  return json(body, {
    ...init,
    headers: { ...(init.headers || {}) },
  });
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
