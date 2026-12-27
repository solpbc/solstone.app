// Buying a service without signing in: solstone.me, confidential processing or encrypted backup.
//
// The journal's turn-on page takes the payment with no portal session. Until it is paid, the
// purchase belongs to nobody: only a record of the journal's consent and of the checkout. Once
// paid, it goes to the sign-in for the address Stripe collected, or to a new one for it, and the
// journal is told to turn on. Nothing proves the address is the buyer's, so: a sign-in that
// already has the service is refunded, the card never becomes one a signed-in checkout offers,
// and the browser that paid can correct the address once.
//
// For solstone.me the journal is only told yes. The other two hand it a credential, so there a
// purchase only ever turns on a journal nobody holds, the credential is written with the binding and
// once, and the journal collects it only from a purchase that is on a sign-in with the service.
//
// A backup's copy is stored under its sign-in, and can be the only one of files the journal no longer
// keeps. So once a backup purchase is on a sign-in, nothing here moves it, refunds it or unbinds it.

import { decryptEmail, encryptEmail, generateSessionToken, hashWithPepper, timingSafeEqual } from './crypto.js';
import { portalSignInHref } from './enable.js';
import { isTestAddress } from './admin.js';
import { reconcileSubscription } from './billing.js';
import {
  bindGuestPurchase,
  claimGuestRefundMail,
  claimGuestMove,
  collectGuestAnswer,
  correctGuestEmail,
  consumeGuestHandoff,
  createAccountWithEmail,
  deleteUnusedAccount,
  findEmailEligibilityByHash,
  findGuestPurchase,
  findServiceHandoffStatus,
  findUniqueSmeBindingAccount,
  getAccountByStripeCustomer,
  getActiveDeletionForAccount,
  getEntitlement,
  getScoutApplicationStatusByAccount,
  guestReceiptEntitlement,
  guestSignInUntouched,
  hasOtherSppBinding,
  hasRecordedEnd,
  insertGuestPurchase,
  insertSppMintAudit,
  isUniqueViolation,
  journalHeld,
  listOpenGuestPurchases,
  listStuckGuestPurchases,
  listUnfinishedGuestPurchases,
  markSpbBindingLapsed,
  moveGuestPurchaseRecords,
  recordSubscriptionStartRequest,
  removeGuestPurchaseRecords,
  releaseGuestMove,
  setGuestCheckout,
  sweepGuestPurchaseRows,
  updateGuestPurchase,
  upsertEntitlement,
  upsertSmeBinding,
  upsertStripeCustomer,
} from './db.js';
import { sendOperatorAlertEmail, sendRenewalNoticeEmail } from './email.js';
import { renderForbidden, renderNotFound, renderPaidReturn } from './html.js';
import { csrfToken, getClientIp, html, isValidEmail, originAllowed } from './index.js';
import { maybeSendSubscriptionAck, renderReturnedNotice } from './renewal-notices.js';
import { onePageCheckout, serviceOnSale } from './service-checkout.js';
import { SME_HOSTED_SERVICE, isSmeEntitledToServe, reconcileSmeEntitlement } from './sme-entitlement.js';
import { spbAnswer } from './spb-broker.js';
import { SPB_HOSTED_SERVICE, isSpbEntitledToServe, reconcileSpbEntitlement } from './spb-entitlement.js';
import { SPP_HOSTED_SERVICE, isSppEntitledToServe, reconcileSppEntitlement } from './spp-entitlement.js';
import { stripeLocale } from '../../i18n/account.mjs';
import { subscriptionRulesOn } from './subscription-rules.js';
import { withdrawalOn } from './withdrawal-rules.js';
import { sppAnswer, sppPlanTerms } from './spp-service.js';
import {
  cancelSubscriptionNow,
  closeCheckout,
  checkoutDisclosure,
  createWhenFree,
  deleteStripeCustomer,
  getCheckoutSession,
  purchaseLanguage,
  getSubscription,
  listPaidSubscriptionInvoices,
  refundChargeInFull,
  subscriptionPlan,
  termsAssentRequired,
  updateCustomerEmail,
} from './stripe.js';

export const GUEST_REF_PREFIX = 'guest:';
// What differs by service. `answer` makes the credential the journal collects, and its absence
// means the journal is only told yes. Each has its own cookie, so buying one doesn't take away the
// other's email correction.
const GUEST = {
  sme: {
    service: SME_HOSTED_SERVICE,
    name: 'solstone.me',
    path: '/enable/solstone-me',
    cookie: '__Host-sme_buy',
    reconcile: reconcileSmeEntitlement,
    serves: isSmeEntitledToServe,
  },
  spp: {
    service: SPP_HOSTED_SERVICE,
    name: 'confidential processing',
    path: '/enable/spp',
    cookie: '__Host-spp_buy',
    reconcile: reconcileSppEntitlement,
    serves: isSppEntitledToServe,
    answer: sppAnswer,
  },
  spb: {
    service: SPB_HOSTED_SERVICE,
    name: 'encrypted backup',
    path: '/enable/backup',
    cookie: '__Host-spb_buy',
    reconcile: reconcileSpbEntitlement,
    serves: isSpbEntitledToServe,
    answer: spbAnswer,
  },
};
const HOUR_MS = 60 * 60 * 1000;
const CHECKOUT_TTL_SECONDS = 60 * 60;
// The journal stops asking 15 minutes after it opened the page, so an answer it hasn't collected
// by then, measured from the tap on pay, never will be.
const HANDOFF_WINDOW_MS = 15 * 60 * 1000;
const FIX_WINDOW_MS = 24 * HOUR_MS;
// Both inside what the privacy page says: unpaid within a day, everything else within two.
const UNPAID_KEEP_MS = 23 * HOUR_MS;
const ANY_KEEP_MS = 47 * HOUR_MS;
const ALERT_ADDRESS = 'support@solstone.app';
// A row this new with no checkout yet is one another submit is still opening.
const OPENING_MS = 30 * 1000;
// How long a correction belongs to the request that claimed it before the schedule takes it over.
const MOVE_GRACE_MS = 5 * 60 * 1000;

// Whether a visitor with no session may be offered the purchase of a service.
export function guestCheckoutOn(env, tag) {
  const listed = typeof env.GUEST_CHECKOUT === 'string' ? env.GUEST_CHECKOUT.split(/[\s,]+/) : [];
  return Object.hasOwn(GUEST, tag) && listed.includes(tag) && onePageCheckout(env, tag) && serviceOnSale(env, tag)
    && !(tag === 'sme' && env.PDS_ENABLED === 'true') && env.SIGNUP_DISABLED !== 'true';
}

export const guestPaidPath = (tag, id) => `${GUEST[tag].path}/paid?p=${encodeURIComponent(id)}`;
export const guestStoppedPath = (tag) => `${GUEST[tag].path}/stopped`;

function log(event, fields = {}) {
  // Events and Stripe's own refusal codes only: never an address, an id or a payload.
  console.warn(JSON.stringify({ event, ...fields, ts: Date.now() }));
}

const failure = (error) => ({ error: error?.name || 'unknown', status: error?.status ?? null, code: error?.code ?? null });

// ---- the tap on pay ----

export async function rateLimited(req, env) {
  if (!env.GUEST_CHECKOUT_LIMIT) return false;
  const { success } = await env.GUEST_CHECKOUT_LIMIT.limit({ key: getClientIp(req) });
  return !success;
}

// Even two English checkouts can quote different buttons on a translated service page.
function sameCheckoutLanguage(env, tag, session) {
  return session.locale === stripeLocale()
    && session.custom_text?.submit?.message === checkoutDisclosure({ rules: subscriptionRulesOn(env), withdrawal: withdrawalOn(env) })
    && (session.custom_text?.after_submit?.message ?? '') === (tag === 'spp' ? sppPlanTerms(env) : '');
}

// What this journal's same turn-on already started, so a second tap or Back from Stripe lands in
// the same place. `row` alone means its checkout ran out, sold another plan or had a card declined,
// and a new one may be opened on it. `over` means the journal has stopped waiting, so nothing may be paid for it.
export async function resumeGuestCheckout(env, { tag, handoffHash, instance, plan, nowMs }) {
  const row = await findGuestPurchase(env.DB, 'handoff_hash', handoffHash);
  if (!row) return { row: null };
  if (row.instance_id !== instance || row.service !== tag) return { conflict: true };
  const paid = { location: guestPaidPath(tag, row.id) };
  if (row.outcome !== '') return paid;
  const over = Boolean(GUEST[tag].answer) && row.handoff_expires_at <= nowMs;
  if (!row.checkout_session_ref) return over ? { over } : { row };
  const session = await getCheckoutSession(env, row.checkout_session_ref);
  if (session.status === 'complete') return paid;
  if (session.status !== 'open' || !session.url) return over ? { over } : { row };
  // After a declined card, Stripe opens this checkout again with the address locked and partly
  // blank, so it can't be paid. The buyer gets a new one.
  const tried = Boolean(session.subscription);
  if (!over && !tried && sameCheckoutLanguage(env, tag, session) && (!row.plan || row.plan === plan)) return { location: session.url };
  if ((await closeCheckout(env, row.checkout_session_ref)).status === 'complete') return paid;
  return over ? { over } : { row };
}

// One checkout stays open per journal and service. Answers with the purchase one of the others
// turned out to have been paid on, or ''.
export async function closeGuestCheckouts(env, instance, tag, { except = '' } = {}) {
  for (const other of await listOpenGuestPurchases(env.DB, instance, tag)) {
    if (other.id === except) continue;
    if (other.outcome === 'attaching') return other.id;
    if ((await closeCheckout(env, other.checkout_session_ref)).status === 'complete') return other.id;
  }
  return '';
}

// Where to send the buyer after pay: Stripe's page. Null when it couldn't be opened.
// `waitEndsAt` is when the journal stops asking; without one it is counted from this tap.
export async function openGuestCheckout(req, env, {
  tag, row, handoffHash, instance, disclosureVersion, startNow, plan, priceId, planTerms = '', nowMs,
  waitEndsAt = nowMs + HANDOFF_WINDOW_MS,
}) {
  try {
    const paid = await closeGuestCheckouts(env, instance, tag, { except: row?.id || '' });
    if (paid) return { location: guestPaidPath(tag, paid) };

    const token = `${crypto.randomUUID()}${crypto.randomUUID()}`.replaceAll('-', '');
    const fields = {
      consent_acked_at: nowMs,
      consent_disclosure_version: disclosureVersion,
      start_requested_at: startNow.requestedAt ?? null,
      created_at: nowMs,
      handoff_expires_at: waitEndsAt,
    };
    let id = row?.id;
    let createdAt = nowMs;
    const seen = row?.checkout_session_ref ?? null;
    // Give the correction cookie to the browser that wins the checkout write.
    const browserTokenHash = await hashWithPepper(token, env);
    if (row && !row.checkout_session_ref && nowMs - row.created_at < OPENING_MS) {
      // Another submit may still be opening this one: ask Stripe for the same checkout.
      createdAt = row.created_at;
    } else if (row) {
      await updateGuestPurchase(env.DB, id, fields, { from: '' });
    } else {
      id = crypto.randomUUID();
      const inserted = await insertGuestPurchase(env.DB, {
        id, service: tag, handoff_hash: handoffHash, instance_id: instance, browser_token_hash: browserTokenHash, ...fields,
      });
      if (!inserted) {
        // Another submit of the same turn-on got there first: share its checkout.
        const other = await findGuestPurchase(env.DB, 'handoff_hash', handoffHash);
        if (!other || other.instance_id !== instance || other.service !== tag || other.outcome !== '') return null;
        id = other.id;
        createdAt = other.created_at;
      }
    }

    const origin = new URL(req.url).origin;
    const request = {
      priceId,
      successUrl: `${origin}${guestPaidPath(tag, id)}`,
      cancelUrl: `${origin}${guestStoppedPath(tag)}`,
      service: tag,
      termsAssent: termsAssentRequired(env),
      withdrawal: startNow.withdrawal,
      planTerms,
      idempotencyKey: await hashWithPepper(['guest-checkout-v1', id, priceId, createdAt].join('\n'), env),
      guest: { id, expiresAt: Math.floor(createdAt / 1000) + CHECKOUT_TTL_SECONDS },
    };
    let session;
    try {
      session = await createWhenFree(env, request);
    } catch (error) {
      // Stripe answers one key with one result, a failure included, so the next tap takes a new one.
      if (error?.status !== 409) {
        await updateGuestPurchase(env.DB, id, { created_at: nowMs - OPENING_MS }, { from: '' });
      }
      throw error;
    }
    if (!session?.url) return null;
    const headers = { 'Set-Cookie': `${GUEST[tag].cookie}=${token}; Path=/; Max-Age=86400; HttpOnly; Secure; SameSite=Lax` };
    if (await setGuestCheckout(env.DB, id, { ref: session.id, plan, seen, browserTokenHash })) return { location: session.url, headers };
    // Another checkout took this turn-on while this one was opening: close this one. If the other
    // is still open it is the one to pay; if not, it was paid.
    await closeCheckout(env, session.id);
    const now = await findGuestPurchase(env.DB, 'id', id);
    const kept = now?.outcome === '' && now.checkout_session_ref
      ? await getCheckoutSession(env, now.checkout_session_ref) : null;
    if (kept?.status === 'open' && !sameCheckoutLanguage(env, tag, kept)) return null;
    return kept?.status === 'open' && kept.url
      ? { location: kept.url }
      : { location: guestPaidPath(tag, id) };
  } catch (error) {
    log('guest_checkout_failed', failure(error));
    return null;
  }
}

// ---- the journal's answer ----

// Null when no purchase holds this nonce. The journal hears nothing until it is paid and bound.
export async function guestHandoff(env, handoffHash, nowMs) {
  const row = await findGuestPurchase(env.DB, 'handoff_hash', handoffHash);
  if (!row || row.service !== 'sme') return null;
  if (await consumeGuestHandoff(env.DB, { id: row.id, nowMs })) {
    return { answer: { service: 'sme', state: 'approved', approved_at: new Date(nowMs).toISOString() } };
  }
  if (row.outcome === 'refunding' || row.outcome === 'refunded'
    || row.handoff_consumed_at != null || row.handoff_expires_at <= nowMs) return { gone: true };
  return { waiting: true };
}

// The same for a service whose answer is a credential. It is opened before it is collected, so one
// that can't be read is never spent, and collected only while the purchase is on a sign-in that has
// the service. Null also when this turn-on's answer came from a sign-in and not from the purchase.
export async function guestCredential(env, tag, handoffHash, nowMs) {
  // The answer is read before the purchase. A purchase marks itself in the write that stores its
  // answer, so an answer read first and then no mark means a sign-in gave it.
  const stored = await findServiceHandoffStatus(env.DB, { handoffHash, service: tag });
  const row = await findGuestPurchase(env.DB, 'handoff_hash', handoffHash);
  if (!row || row.service !== tag) return null;
  if (stored && row.binding_token_hash == null) return null;
  if (row.outcome === 'refunding' || row.outcome === 'refunded'
    || row.handoff_consumed_at != null || row.handoff_expires_at <= nowMs) return { gone: true };
  if (!stored || stored.consumed_at != null || (row.outcome !== 'attached' && row.outcome !== 'moving')) return { waiting: true };
  const { service, serves } = GUEST[tag];
  if (!serves(await getEntitlement(env.DB, { accountId: row.account_id, service }), Math.floor(nowMs / 1000), env)) {
    return { waiting: true };
  }
  const answer = JSON.parse(await decryptEmail(stored.payload_encrypted, env));
  const taken = await collectGuestAnswer(env.DB, row, { nowMs });
  if (!taken) return { waiting: true };
  // From here the answer is spent: nothing after it may keep it from the journal.
  if (tag === 'spp') {
    try {
      await insertSppMintAudit(env.DB, {
        accountId: taken.account_id, instanceId: row.instance_id, scope: 'inference', outcome: 'minted', nowMs,
      });
    } catch (error) {
      log('guest_mint_audit_failed', failure(error));
    }
  }
  // A corrected address can have moved it to another sign-in since it was written.
  return { answer: { ...answer, account_id: taken.account_id } };
}

// ---- after Stripe ----

// The sign-in that has confirmed this address, or ''. An address merely added to a sign-in says
// nothing about who reads it.
async function signInFor(env, emailHash) {
  const row = await findEmailEligibilityByHash(env.DB, emailHash);
  return row?.verified_at != null ? row.account_id : '';
}

const closing = async (env, accountId) => Boolean(await getActiveDeletionForAccount(env.DB, accountId));

// Whether the sign-in already has the service from anything but the subscription in hand.
async function covered(env, tag, accountId, subscriptionRef) {
  const [scout, entitlement] = await Promise.all([
    getScoutApplicationStatusByAccount(env.DB, { accountId }),
    getEntitlement(env.DB, { accountId, service: GUEST[tag].service }),
  ]);
  if (scout?.status === 'approved') return true;
  return (entitlement?.status === 'active' || entitlement?.status === 'past_due')
    && entitlement.source_ref !== subscriptionRef;
}

// Whether something already bound keeps this purchase from turning its journal on.
async function blocked(env, row, owner) {
  if (row.service === 'sme') {
    // Another sign-in holds this journal, so the purchase could not turn it on.
    const held = await findUniqueSmeBindingAccount(env.DB, row.instance_id);
    return Boolean(held) && held.accountId !== owner && !await closing(env, held.accountId);
  }
  // A credential is only ever made for a journal nobody holds, the buyer's own sign-in included.
  if (await journalHeld(env.DB, row.service, row.instance_id)) return true;
  return row.service === 'spp' && Boolean(owner)
    && await hasOtherSppBinding(env.DB, { accountId: owner, instanceId: row.instance_id });
}

async function markTestSignIn(env, accountId, emailEncrypted) {
  if (isTestAddress(await decryptEmail(emailEncrypted, env))) {
    await env.DB.prepare('UPDATE accounts SET test_identity = 1 WHERE id = ?').bind(accountId).run();
  }
}

// The sign-in for a corrected address, made if there is none.
async function signInForMove(env, row, nowMs) {
  const holder = await signInFor(env, row.move_email_hash);
  if (holder) return holder;
  const { accountId } = await createAccountWithEmail(env.DB, {
    addressEncrypted: row.move_email_encrypted, addressLowerHash: row.move_email_hash, nowMs,
  });
  await markTestSignIn(env, accountId, row.move_email_encrypted);
  return accountId;
}

// The sign-in a paid purchase goes on, noted on the purchase before anything is put there. One
// about to be made is noted by its id first and then made with it, so however this is interrupted
// the purchase calls a sign-in its own only when it is that one.
async function chooseSignIn(env, row, nowMs) {
  const reload = () => findGuestPurchase(env.DB, 'id', row.id);
  const holder = await signInFor(env, row.email_hash);
  if (row.account_id && (!row.created_account || holder === row.account_id)) return row;
  const createdBinding = async (accountId) => {
    if (row.service !== 'sme') return 0;
    const held = await findUniqueSmeBindingAccount(env.DB, row.instance_id);
    return held?.accountId === accountId ? 0 : 1;
  };
  const note = async (accountId, created, was) => updateGuestPurchase(env.DB, row.id, {
    account_id: accountId, created_account: created ? 1 : 0, created_binding: await createdBinding(accountId),
  }, { from: 'attaching', unbound: true, signIn: was, standing: created ? '' : accountId });
  if (holder) {
    await note(holder, false, row.account_id);
    const chosen = await reload();
    // It was deleted, or its address changed, in the same moment. Stripe's retry chooses again.
    if (chosen.outcome === 'attaching' && !chosen.account_id) throw new Error('guest sign-in went away');
    return chosen;
  }
  let noted = row;
  if (!row.account_id) {
    await note(crypto.randomUUID(), true, null);
    noted = await reload();
    // Another delivery chose first, and chose a sign-in that was already there.
    if (!noted.created_account || noted.outcome !== 'attaching') return noted;
  }
  const { accountId } = await createAccountWithEmail(env.DB, {
    accountId: noted.account_id, addressEncrypted: noted.email_encrypted, addressLowerHash: noted.email_hash, nowMs,
  });
  if (accountId !== noted.account_id) {
    // Someone made a sign-in for this address in the same moment: it is theirs.
    await note(accountId, false, noted.account_id);
    return reload();
  }
  await markTestSignIn(env, accountId, noted.email_encrypted);
  return noted;
}

// Where a paid purchase goes. Written before anything is done about it, so a retry does the same.
async function decide(env, row, session, { customerId, subscriptionId }) {
  const email = String(session.customer_details?.email || session.customer_email || '').trim().toLowerCase();
  const fields = { checkout_session_ref: session.id, stripe_customer_id: customerId, subscription_ref: subscriptionId };
  let reason = '';
  if (!isValidEmail(email)) {
    reason = 'other';
  } else {
    fields.email_encrypted = await encryptEmail(email, env);
    fields.email_hash = await hashWithPepper(email, env);
    const owner = await signInFor(env, fields.email_hash);
    if (owner && await closing(env, owner)) reason = 'other';
    else if (owner && await covered(env, row.service, owner, subscriptionId)) reason = 'covered';
    else if (await blocked(env, row, owner)) reason = 'other';
  }
  await updateGuestPurchase(env.DB, row.id, {
    ...fields,
    outcome: reason ? 'refunding' : 'attaching',
    refund_reason: reason || null,
  }, { from: '' });
}

async function refuse(env, row, { reason = 'other', unbound = false } = {}) {
  await updateGuestPurchase(env.DB, row.id, { outcome: 'refunding', refund_reason: reason }, { from: 'attaching', unbound });
}

// Turns the journal on for the sign-in the purchase is going on. False when it can't be.
async function bind(env, row, nowMs) {
  if (row.service === 'sme') {
    // The consent is the one given on the page, at the time it was given.
    return upsertSmeBinding(env.DB, {
      accountId: row.account_id,
      instanceId: row.instance_id,
      nowMs: row.consent_acked_at,
      consentAckedAt: row.consent_acked_at,
      consentDisclosureVersion: row.consent_disclosure_version,
    });
  }
  if (row.binding_token_hash) return true;
  const token = generateSessionToken();
  // A backup whose earlier copy was deleted has a new place. The write holds only while it is current.
  const repositoryGeneration = row.service === 'spb' ? (await env.DB
    .prepare('SELECT repository_generation FROM spb_enrollments WHERE account_id = ? AND instance_id = ?')
    .bind(row.account_id, row.instance_id).first())?.repository_generation ?? null : null;
  const answer = await GUEST[row.service].answer(env, {
    accountId: row.account_id, instance: row.instance_id, token, nowMs, repositoryGeneration,
  });
  try {
    if (await bindGuestPurchase(env.DB, row, {
      tokenHash: await hashWithPepper(token, env),
      nowMs,
      payloadEncrypted: await encryptEmail(JSON.stringify(answer), env),
      repositoryGeneration,
    })) return true;
  } catch (error) {
    // This turn-on already has an answer: another delivery's, or one a sign-in was given.
    if (!isUniqueViolation(error)) throw error;
  }
  return Boolean((await findGuestPurchase(env.DB, 'id', row.id))?.binding_token_hash);
}

// Puts a paid purchase on its sign-in. Every step can be run again.
async function attach(env, purchase, nowMs) {
  const row = await chooseSignIn(env, purchase, nowMs);
  if (row.outcome !== 'attaching') return;
  const { account_id: accountId } = row;
  if (await closing(env, accountId)) return refuse(env, row);
  if (await covered(env, row.service, accountId, row.subscription_ref)) return refuse(env, row, { reason: 'covered' });
  if (!await bind(env, row, nowMs)) return refuse(env, row, { unbound: true });
  await upsertStripeCustomer(env.DB, { accountId, stripeCustomerId: row.stripe_customer_id, nowMs, guest: true });
  if (row.start_requested_at != null) {
    await recordSubscriptionStartRequest(env.DB, {
      checkoutSessionRef: row.checkout_session_ref,
      accountId,
      service: GUEST[row.service].service,
      requestedAt: row.start_requested_at,
    });
  }
}

// Refund first, then end it: a retry that finds it ended must be able to trust the money went back.
async function refundAndCancel(env, subscriptionId) {
  const invoices = (await listPaidSubscriptionInvoices(env, subscriptionId))
    .filter((invoice) => Number(invoice?.amount_paid) > 0);
  if (invoices.length === 0 || invoices.some((invoice) => typeof invoice.charge !== 'string' || !invoice.charge)) {
    throw new Error('guest refund found no charge');
  }
  for (const invoice of invoices) await refundChargeInFull(env, { chargeId: invoice.charge });
  const subscription = await getSubscription(env, subscriptionId);
  if (subscription?.status !== 'canceled') {
    await cancelSubscriptionNow(env, subscriptionId, { idempotencyKey: `guest-refund-cancel-${subscriptionId}` });
  }
}

async function dropStripeCustomer(env, stripeCustomerId) {
  const { state } = await deleteStripeCustomer(env, stripeCustomerId);
  if (state === 'retryable') throw new Error('stripe customer delete failed');
}

// Lapses a sign-in's service only while it is this subscription's.
async function lapseIfFrom(env, ctx, tag, accountId, subscriptionRef, nowMs) {
  const { service, reconcile } = GUEST[tag];
  const entitlement = await getEntitlement(env.DB, { accountId, service });
  if (entitlement?.source !== 'stripe' || entitlement.source_ref !== subscriptionRef) return;
  // Reconciliation stands aside for a closing sign-in, and a closure can still be called off.
  if (await closing(env, accountId)) {
    await upsertEntitlement(env.DB, {
      accountId, service, guard: { prior: entitlement }, status: 'lapsed', currentPeriodEnd: null,
      source: 'stripe', sourceRef: null, cancelAtPeriodEnd: false, nowMs,
    });
    if (tag === 'spb') await markSpbBindingLapsed(env.DB, { accountId, nowMs });
    return;
  }
  await reconcile(env, accountId, nowMs, ctx, { paid: null, deletedSubscriptionRef: subscriptionRef });
}

// Takes off everything a purchase put on a sign-in.
async function takeOff(env, ctx, row, nowMs) {
  if (!row.account_id) return;
  await removeGuestPurchaseRecords(env.DB, row);
  await lapseIfFrom(env, ctx, row.service, row.account_id, row.subscription_ref, nowMs);
  if (row.created_account) await deleteUnusedAccount(env.DB, row.account_id);
}

// The same once the money has gone back: a slower delivery can have put something on since. For
// solstone.me that is the subscription only, because its binding doesn't say which purchase made it
// and the buyer may have started again.
const takeOffAgain = (env, ctx, row, nowMs) => takeOff(env, ctx, row.service === 'sme' ? { ...row, created_binding: 0 } : row, nowMs);

// Gives the money back and takes off anything the purchase had already put on a sign-in.
async function refundPurchase(env, ctx, row, nowMs, session) {
  const subscription = await getSubscription(env, row.subscription_ref);
  if (row.refunded_at == null) {
    await refundAndCancel(env, row.subscription_ref);
    await takeOff(env, ctx, row, nowMs);
    await dropStripeCustomer(env, row.stripe_customer_id);
    await updateGuestPurchase(env.DB, row.id, { refunded_at: nowMs });
  } else {
    await takeOffAgain(env, ctx, row, nowMs);
  }
  if (row.refund_mailed_at == null && row.email_encrypted) {
    const rendered = renderReturnedNotice({
      locale: await purchaseLanguage(env, row.subscription_ref, session),
      service: GUEST[row.service].service,
      reason: row.refund_reason || 'other',
      unitAmount: subscriptionPlan(subscription)?.unitAmount,
    });
    if (rendered) {
      // Whoever takes the send finishes the row.
      if (!await claimGuestRefundMail(env.DB, { id: row.id, nowMs })) return;
      try {
        const address = await decryptEmail(row.email_encrypted, env);
        await sendRenewalNoticeEmail({ env, address, subject: rendered.subject, text: rendered.text, html: rendered.html });
      } catch (error) {
        await updateGuestPurchase(env.DB, row.id, { refund_mailed_at: null, outcome: 'refunding' });
        throw error;
      }
    }
  }
  await updateGuestPurchase(env.DB, row.id, { outcome: 'refunded' }, { from: 'refunding' });
}

// Stripe's references only, never an address: this mailbox outlasts a sign-in.
async function alertSupport(env, tag, subject, lines) {
  const name = GUEST[tag]?.name ?? 'an unknown service';
  const text = [subject, '', ...lines].join('\n');
  try {
    await sendOperatorAlertEmail({ env, address: ALERT_ADDRESS, subject: `${subject}: ${name}`, text, html: `<pre>${text}</pre>` });
  } catch {
    log('guest_purchase_alert_failed');
  }
}

// A checkout.session.completed for a purchase made without signing in. `complete` runs the steps
// every completed checkout gets, for the sign-in this one lands on. Throws so Stripe retries.
export async function settleGuestCheckout(env, session, { nowMs, ctx, complete }) {
  const id = session.client_reference_id.slice(GUEST_REF_PREFIX.length);
  const customerId = typeof session.customer === 'string' ? session.customer : '';
  const subscriptionId = typeof session.subscription === 'string' ? session.subscription : '';
  if (!customerId || !subscriptionId) return;

  let row = await findGuestPurchase(env.DB, 'id', id);
  if (!row) {
    // The record is gone. A customer already on a sign-in was attached: never undo that.
    const known = await getAccountByStripeCustomer(env.DB, { stripeCustomerId: customerId });
    if (known) return complete(known.account_id);
    const subscription = await getSubscription(env, subscriptionId);
    if (subscription?.status === 'canceled') return;
    await refundAndCancel(env, subscriptionId);
    await dropStripeCustomer(env, customerId);
    const tag = subscription?.metadata?.service;
    await alertSupport(env, tag, 'refunded a purchase whose record was gone', [`${GUEST[tag]?.name ?? ''} ${subscriptionId} ${customerId}`.trim()]);
    return;
  }

  if (row.outcome === '') {
    await decide(env, row, session, { customerId, subscriptionId });
    row = await findGuestPurchase(env.DB, 'id', id);
  }
  // One turn-on buys once. Another checkout paid for it is returned in full.
  if (row.subscription_ref !== subscriptionId) {
    await refundAndCancel(env, subscriptionId);
    await dropStripeCustomer(env, customerId);
    await alertSupport(env, row.service, 'refunded a second payment for one purchase', [`${GUEST[row.service].name} ${subscriptionId} ${customerId}`]);
    return;
  }
  if (row.outcome === 'attaching') {
    await attach(env, row, nowMs);
    row = await findGuestPurchase(env.DB, 'id', id);
  }
  if (row.outcome === 'refunding') return refundPurchase(env, ctx, row, nowMs, session);
  // An earlier run can have died after recording a subscription another had already returned.
  if (row.outcome === 'refunded') return takeOffAgain(env, ctx, row, nowMs);
  const answers = Boolean(GUEST[row.service].answer);
  // Once its journal can collect a credential, a repeated event has nothing left to do.
  if (answers && row.outcome !== 'attaching') return;
  // A currently unconfirmed payment is not a refusal. Keep the first
  // attachment retryable without releasing a credential or starting a refund.
  const confirmed = await complete(row.account_id, row.service);
  if (row.outcome === 'attaching' && !confirmed) throw new Error('guest subscription not confirmed');
  const entitlement = await getEntitlement(env.DB, { accountId: row.account_id, service: GUEST[row.service].service });
  if (answers && entitlement?.source_ref !== subscriptionId) {
    await refuse(env, row, { reason: await covered(env, row.service, row.account_id, subscriptionId) ? 'covered' : 'other' });
  } else if (await updateGuestPurchase(env.DB, id, { outcome: 'attached' }, { from: 'attaching' })) return;
  const after = await findGuestPurchase(env.DB, 'id', id);
  if (after.outcome === 'refunding') return refundPurchase(env, ctx, after, nowMs, session);
  // Refunded while this was recording the subscription: take off what that put back.
  if (after.outcome === 'refunded') await takeOffAgain(env, ctx, { ...row, created_account: after.created_account }, nowMs);
}

// ---- the page after Stripe, and the one correction ----

async function ownsPurchase(req, env, row) {
  const token = readCookie(req, row.service);
  return Boolean(token) && timingSafeEqual(await hashWithPepper(token, env), row.browser_token_hash);
}

function readCookie(req, tag) {
  for (const part of (req.headers.get('Cookie') || '').split(';')) {
    const [name, ...rest] = part.trim().split('=');
    if (name === GUEST[tag].cookie) return rest.join('=');
  }
  return '';
}

function canMove(row, nowMs) {
  // A sign-in that already held this journal before the purchase keeps it.
  return row.outcome === 'attached' && row.moves === 0 && !row.move_declined && Boolean(row.created_binding)
    && nowMs - row.created_at < FIX_WINDOW_MS;
}

// An upcoming end still allows setup, but the purchase can no longer move.
// A copied link never reflects later activity on the sign-in.
async function receiptOffers(env, row, mine, nowMs) {
  if (!mine) return { setup: false, canFix: false };
  const { service, serves } = GUEST[row.service];
  const current = await guestReceiptEntitlement(env.DB, {
    accountId: row.account_id, service, subscriptionRef: row.subscription_ref,
  });
  const now = Math.floor(nowMs / 1000);
  const setup = serves(current, now, env)
    && (current.ends_at == null || current.ends_at > now)
    && (!current.cancel_at_period_end || current.current_period_end > now);
  return { setup, canFix: setup && current.ends_at == null && !current.cancel_at_period_end && canMove(row, nowMs) };
}

async function paidPage(req, env, row, { problem = '', moved = false, closed = false, status = 200 } = {}) {
  const nowMs = Date.now();
  const mine = await ownsPurchase(req, env, row);
  const { setup, canFix } = row.outcome === 'attached'
    ? await receiptOffers(env, row, mine, nowMs)
    : { setup: mine || row.outcome !== 'moving', canFix: false };
  const state = row.outcome === '' || row.outcome === 'attaching' ? 'confirming'
    : row.outcome === 'refunding' || row.outcome === 'refunded' ? 'refunded'
      : setup && row.handoff_consumed_at == null && row.handoff_expires_at <= nowMs ? 'late' : 'paid';
  // A claimed correction can still be turned down or refunded until it is made, so until then the
  // page shows the address the purchase has.
  const claimed = row.outcome === 'moving';
  const buyer = {
    email: mine && row.email_encrypted ? await decryptEmail(row.email_encrypted, env) : '',
    receiptOnly: !setup,
    canFix: !closed && canFix,
    problem,
    moved: claimed ? row.moves === 1 : moved,
    pending: claimed && row.moves === 0,
    declined: Boolean(row.move_declined),
    csrf: await csrfToken(env),
  };
  const path = {spb: '/services/backup', sme: '/services/solstone-me', spp: '/confidential-processing'}[row.service];
  const signInHref = await portalSignInHref(env, path, { purchase: true });
  return html(renderPaidReturn({ tag: row.service, state, buyer, signInHref }), {
    status,
    headers: {
      'Cache-Control': 'no-store',
      'Referrer-Policy': 'no-referrer',
      ...(state === 'confirming' ? { Refresh: '3' } : {}),
    },
  });
}

export async function handleGuestPaid(req, env, tag) {
  const row = await findGuestPurchase(env.DB, 'id', new URL(req.url).searchParams.get('p') || '');
  if (row?.service !== tag) return html(renderNotFound(), { status: 404, headers: { 'Cache-Control': 'no-store' } });
  return paidPage(req, env, row);
}

export function handleGuestStopped(tag) {
  return html(renderPaidReturn({ tag, state: 'stopped' }), { headers: { 'Cache-Control': 'no-store' } });
}

// Stricter than the sign-in form: Stripe has to accept it too.
const TYPED_ADDRESS = /^[^\s@<>,;:"()]+@[^\s@<>,;:"()]+\.[^\s@<>,;:"()]+$/;

const stillRunning = (subscription) => (subscription?.status === 'active' || subscription?.status === 'trialing'
  || subscription?.status === 'past_due') && !subscription.cancel_at_period_end && subscription.cancel_at == null;

export async function handleGuestEmailMove(req, env, ctx, tag) {
  const forbid = () => html(renderForbidden(), { status: 403, headers: { 'Cache-Control': 'no-store' } });
  if (!originAllowed(req)) return forbid();
  let form;
  try {
    form = await req.formData();
  } catch {
    return forbid();
  }
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', await csrfToken(env))) return forbid();
  const token = readCookie(req, tag);
  const row = token ? await findGuestPurchase(env.DB, 'browser_token_hash', await hashWithPepper(token, env)) : null;
  if (row?.service !== tag) return forbid();

  const nowMs = Date.now();
  if (!canMove(row, nowMs)) return paidPage(req, env, row, { status: 409 });
  const email = (form.get('email')?.toString() || '').trim().toLowerCase();
  if (!TYPED_ADDRESS.test(email) || email.length > 254) return paidPage(req, env, row, { problem: 'invalid', status: 400 });
  const emailHash = await hashWithPepper(email, env);
  if (emailHash === row.email_hash) return paidPage(req, env, row, { moved: true });

  const reload = () => findGuestPurchase(env.DB, 'id', row.id);
  try {
    // The claim is the decision. One request gets it, once.
    const claimed = await claimGuestMove(env.DB, {
      id: row.id, emailEncrypted: await encryptEmail(email, env), emailHash, nowMs,
    });
    if (!claimed) return paidPage(req, env, await reload(), { status: 409 });
  } catch (error) {
    log('guest_purchase_move_failed', failure(error));
    return paidPage(req, env, row, { problem: 'failed', status: 503 });
  }
  let result = '';
  try {
    result = await carryOutMove(env, ctx, row.id, nowMs);
  } catch (error) {
    // The claim stands, and the schedule finishes it.
    log('guest_purchase_move_failed', failure(error));
  }
  const after = await reload();
  // Unfinished. The page to look at again is one that can be reopened.
  if (after.outcome === 'moving') {
    return new Response(null, { status: 303, headers: { Location: `${GUEST[tag].path}/paid?p=${row.id}`, 'Cache-Control': 'no-store' } });
  }
  if (result === 'closed') return paidPage(req, env, after, { closed: true, status: 409 });
  if (result === 'invalid') return paidPage(req, env, after, { problem: 'invalid', status: 400 });
  return paidPage(req, env, after, { moved: after.moves === 1 });
}

// Before anything has moved: refunds, or moves the records to the corrected address's sign-in. Null
// once they have moved; otherwise what to answer: '' refunded, 'closed' or 'invalid' with nothing
// moved and the claim given up.
async function moveRecords(env, ctx, row, nowMs) {
  // Nothing moves once the subscription is ending or gone, or someone has asked for that.
  if (!stillRunning(await getSubscription(env, row.subscription_ref))
    || await hasRecordedEnd(env.DB, row.subscription_ref)) {
    await releaseGuestMove(env.DB, row.id);
    return 'closed';
  }
  const owner = await signInFor(env, row.move_email_hash);
  const elsewhere = owner && owner !== row.account_id;
  // A closure takes its sign-in's Stripe customer with it, so nothing moves off or onto one.
  const reason = await closing(env, row.account_id) || (elsewhere && await closing(env, owner)) ? 'other'
    : elsewhere && await covered(env, row.service, owner, row.subscription_ref) ? 'covered'
      : elsewhere && row.service === 'spp'
        && await hasOtherSppBinding(env.DB, { accountId: owner, instanceId: row.instance_id }) ? 'other' : '';
  if (reason) {
    const taken = await updateGuestPurchase(env.DB, row.id, {
      outcome: 'refunding',
      refund_reason: reason,
      email_encrypted: row.move_email_encrypted,
      email_hash: row.move_email_hash,
      moves: 1,
    }, { from: 'moving' });
    if (taken) await refundPurchase(env, ctx, await findGuestPurchase(env.DB, 'id', row.id), nowMs);
    return '';
  }
  // Stripe first: an address it refuses moves nothing.
  try {
    await updateCustomerEmail(env, row.stripe_customer_id, await decryptEmail(row.move_email_encrypted, env));
  } catch (error) {
    if (error?.status !== 400) throw error;
    await releaseGuestMove(env.DB, row.id);
    return 'invalid';
  }
  await moveGuestPurchaseRecords(env.DB, row, { toAccountId: await signInForMove(env, row, nowMs), nowMs });
  return null;
}

// The same for a backup, which stays on the sign-in it is on. The address changes there when the
// purchase made that sign-in and nothing else has used it, or when it is already one of that
// sign-in's. Anything else is turned down, for support to sort out. Null once the address has
// changed; otherwise 'closed', 'invalid' or 'declined', with Stripe's record as it was.
async function correctBackupEmail(env, row, nowMs) {
  const setStripeEmail = async (encrypted) => updateCustomerEmail(env, row.stripe_customer_id, await decryptEmail(encrypted, env));
  // An interrupted run may have changed it already.
  const putBack = async () => {
    try {
      await setStripeEmail(row.email_encrypted);
    } catch (error) {
      if (error?.status !== 404) throw error;
    }
  };
  if (!stillRunning(await getSubscription(env, row.subscription_ref)) || await hasRecordedEnd(env.DB, row.subscription_ref)) {
    await putBack();
    await releaseGuestMove(env.DB, row.id);
    return 'closed';
  }
  const inPlace = await signInFor(env, row.move_email_hash) !== row.account_id;
  if (!await closing(env, row.account_id) && (!inPlace || await guestSignInUntouched(env.DB, row))) {
    try {
      await setStripeEmail(row.move_email_encrypted);
    } catch (error) {
      if (error?.status !== 400) throw error;
      await releaseGuestMove(env.DB, row.id);
      return 'invalid';
    }
    if (await correctGuestEmail(env.DB, row, { nowMs, inPlace })) {
      if (inPlace) await markTestSignIn(env, row.account_id, row.move_email_encrypted);
      return null;
    }
  }
  await putBack();
  await releaseGuestMove(env.DB, row.id, { declined: true });
  return 'declined';
}

// Carries out a claimed move. It only goes forward, and every step can be run again. `moves` says
// whether the records have gone, because the corrected address can be on the same sign-in.
async function carryOutMove(env, ctx, id, nowMs) {
  const reload = () => findGuestPurchase(env.DB, 'id', id);
  let row = await reload();
  if (row?.outcome !== 'moving') return '';
  if (row.moves === 0) {
    const answer = row.service === 'spb' ? await correctBackupEmail(env, row, nowMs) : await moveRecords(env, ctx, row, nowMs);
    if (answer !== null) return answer;
    row = await reload();
    // The batch held off: something changed after it was checked. The next run looks again.
    if (row?.outcome !== 'moving' || row.moves === 0) return '';
  }

  const elsewhere = row.move_from_account_id !== row.account_id;
  const subscription = await getSubscription(env, row.subscription_ref);
  // The new sign-in is served before the old one stops, so the journal is never left with neither.
  if (subscription?.status === 'canceled') {
    // Only this subscription's service: the sign-in may have bought another since.
    await lapseIfFrom(env, ctx, row.service, row.account_id, row.subscription_ref, nowMs);
  } else {
    await reconcileSubscription(env, row.account_id, subscription, nowMs, ctx);
    await maybeSendSubscriptionAck(env, {
      accountId: row.account_id,
      tag: row.service,
      status: 'active',
      sourceRef: row.subscription_ref,
      subscription,
    });
  }
  if (elsewhere) await lapseIfFrom(env, ctx, row.service, row.move_from_account_id, row.subscription_ref, nowMs);
  if (elsewhere && row.created_account) await deleteUnusedAccount(env.DB, row.move_from_account_id);
  await updateGuestPurchase(env.DB, id, { outcome: 'attached' }, { from: 'moving' });
  return '';
}

// ---- the schedule ----

// Finishes what a failed call left half done: a refund, or a move. A refund that follows a
// correction has no Stripe event behind it, so nothing else would try it again.
async function resumeGuestPurchases(env, ctx, nowMs) {
  for (const row of await listUnfinishedGuestPurchases(env.DB, { movesClaimedBefore: nowMs - MOVE_GRACE_MS })) {
    try {
      if (row.outcome === 'refunding') await refundPurchase(env, ctx, row, nowMs);
      else await carryOutMove(env, ctx, row.id, nowMs);
    } catch (error) {
      log('guest_purchase_resume_failed', failure(error));
    }
  }
}

export async function sweepGuestPurchases(env, { ctx, nowMs = Date.now() } = {}) {
  await resumeGuestPurchases(env, ctx, nowMs);
  const anyBefore = nowMs - ANY_KEEP_MS;
  const stuck = await listStuckGuestPurchases(env.DB, anyBefore);
  for (const tag of new Set(stuck.map((row) => row.service))) {
    await alertSupport(env, tag, 'a purchase without signing in needs a person', [
      'Each line is the state, the subscription and the customer. Their records are being deleted now.',
      'refunding: refund it in full and cancel it in Stripe, even if its customer is on a sign-in.',
      'attaching: look for the customer in account-portal D1 stripe_customers. If it is on no sign-in, refund and cancel it.',
      'moving: an email correction that never finished. The playbook for this alert says what to check.',
      '',
      ...stuck.filter((row) => row.service === tag)
        .map((row) => `${GUEST[tag].name} ${row.outcome} ${row.subscription_ref} ${row.stripe_customer_id}`),
    ]);
  }
  await sweepGuestPurchaseRows(env.DB, { unpaidBefore: nowMs - UNPAID_KEEP_MS, anyBefore });
}
