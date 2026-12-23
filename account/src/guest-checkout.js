// Buying solstone.me without signing in.
//
// The journal's turn-on page takes the payment with no portal session. Until it is paid, the
// purchase belongs to nobody: only a record of the journal's consent and of the checkout. Once
// paid, it goes to the sign-in for the address Stripe collected, or to a new one for it, and the
// journal is told to turn on. Nothing proves the address is the buyer's, so: a sign-in that
// already has the service is refunded, the card never becomes one a signed-in checkout offers,
// and the browser that paid can correct the address once.

import { decryptEmail, encryptEmail, hashWithPepper, timingSafeEqual } from './crypto.js';
import { isTestAddress } from './admin.js';
import { reconcileSubscription } from './billing.js';
import {
  claimGuestRefundMail,
  claimGuestMove,
  consumeGuestHandoff,
  createAccountWithEmail,
  deleteUnusedAccount,
  findEmailEligibilityByHash,
  findGuestPurchase,
  findUniqueSmeBindingAccount,
  getAccountByStripeCustomer,
  getActiveDeletionForAccount,
  getEntitlement,
  getScoutApplicationStatusByAccount,
  hasRecordedEnd,
  insertGuestPurchase,
  listStuckGuestPurchases,
  listUnfinishedGuestPurchases,
  listUnpaidGuestPurchases,
  moveGuestPurchaseRecords,
  recordSubscriptionStartRequest,
  removeGuestPurchaseRecords,
  releaseGuestMove,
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
import { onePageCheckout } from './service-checkout.js';
import { SME_HOSTED_SERVICE, reconcileSmeEntitlement } from './sme-entitlement.js';
import { smeOnSale } from './sme-service.js';
import {
  cancelSubscriptionNow,
  createCheckoutSession,
  deleteStripeCustomer,
  expireCheckoutSession,
  getCheckoutSession,
  getSubscription,
  listPaidSubscriptionInvoices,
  refundChargeInFull,
  subscriptionPlan,
  termsAssentRequired,
  updateCustomerEmail,
} from './stripe.js';

export const GUEST_REF_PREFIX = 'guest:';
const COOKIE = '__Host-sme_buy';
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
const IN_PROGRESS_RETRIES = 8;
const IN_PROGRESS_WAIT_MS = 400;

// Whether a visitor with no session may be offered the purchase.
export function guestCheckoutOn(env) {
  const listed = typeof env.GUEST_CHECKOUT === 'string' ? env.GUEST_CHECKOUT.split(/[\s,]+/) : [];
  return listed.includes('sme') && onePageCheckout(env, 'sme') && smeOnSale(env)
    && env.PDS_ENABLED !== 'true' && env.SIGNUP_DISABLED !== 'true';
}

const paidPath = (id) => `/enable/solstone-me/paid?p=${encodeURIComponent(id)}`;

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

// What this journal's same turn-on already started, so a second tap or Back from Stripe lands in
// the same place. `row` alone means its checkout ran out and a new one may be opened on it.
export async function resumeGuestCheckout(env, { handoffHash, instance }) {
  const row = await findGuestPurchase(env.DB, 'handoff_hash', handoffHash);
  if (!row) return { row: null };
  if (row.instance_id !== instance) return { conflict: true };
  if (row.outcome !== '') return { location: paidPath(row.id) };
  if (!row.checkout_session_ref) return { row };
  const session = await getCheckoutSession(env, row.checkout_session_ref);
  if (session.status === 'open' && session.url) return { location: session.url };
  if (session.status === 'complete') return { location: paidPath(row.id) };
  return { row };
}

// Closes a checkout nobody has paid and says what became of it.
async function closeCheckout(env, ref) {
  let session = await getCheckoutSession(env, ref);
  if (session.status === 'open') {
    try {
      session = await expireCheckoutSession(env, ref);
    } catch {
      session = await getCheckoutSession(env, ref);
      if (session.status === 'open') throw new Error('stripe checkout session still open');
    }
  }
  return session.status;
}

// One checkout stays open per journal. Answers with the purchase one of the others turned out to
// have been paid on, or ''.
export async function closeGuestCheckouts(env, instance, { except = '' } = {}) {
  for (const other of await listUnpaidGuestPurchases(env.DB, instance)) {
    if (other.id === except) continue;
    if (await closeCheckout(env, other.checkout_session_ref) === 'complete') return other.id;
  }
  return '';
}

// Where to send the buyer after pay: Stripe's page. Null when it couldn't be opened.
export async function openGuestCheckout(req, env, {
  row, handoffHash, instance, disclosureVersion, startNow, priceId, nowMs,
}) {
  try {
    const paid = await closeGuestCheckouts(env, instance, { except: row?.id || '' });
    if (paid) return { location: paidPath(paid) };

    const token = `${crypto.randomUUID()}${crypto.randomUUID()}`.replaceAll('-', '');
    const fields = {
      browser_token_hash: await hashWithPepper(token, env),
      consent_acked_at: nowMs,
      consent_disclosure_version: disclosureVersion,
      start_requested_at: startNow.requestedAt ?? null,
      created_at: nowMs,
      handoff_expires_at: nowMs + HANDOFF_WINDOW_MS,
    };
    let id = row?.id;
    let createdAt = nowMs;
    // The cookie that reads and corrects the address goes with the latest submit, which is the
    // one the browser follows.
    const holdCookie = () => updateGuestPurchase(env.DB, id, { browser_token_hash: fields.browser_token_hash }, { from: '' });
    if (row && !row.checkout_session_ref && nowMs - row.created_at < OPENING_MS) {
      // Another submit may still be opening this one: ask Stripe for the same checkout.
      createdAt = row.created_at;
      await holdCookie();
    } else if (row) {
      await updateGuestPurchase(env.DB, id, fields, { from: '' });
    } else {
      id = crypto.randomUUID();
      const inserted = await insertGuestPurchase(env.DB, { id, handoff_hash: handoffHash, instance_id: instance, ...fields });
      if (!inserted) {
        // Another submit of the same turn-on got there first: share its checkout.
        const other = await findGuestPurchase(env.DB, 'handoff_hash', handoffHash);
        if (!other || other.instance_id !== instance || other.outcome !== '') return null;
        id = other.id;
        createdAt = other.created_at;
        await holdCookie();
      }
    }

    const origin = new URL(req.url).origin;
    const request = {
      priceId,
      successUrl: `${origin}${paidPath(id)}`,
      cancelUrl: `${origin}/enable/solstone-me/stopped`,
      service: 'sme',
      termsAssent: termsAssentRequired(env),
      withdrawal: startNow.withdrawal,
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
    // Paid on an earlier checkout while this one was opening: close it and show that.
    if (!await updateGuestPurchase(env.DB, id, { checkout_session_ref: session.id }, { from: '' })) {
      await closeCheckout(env, session.id);
      return { location: paidPath(id) };
    }
    return {
      location: session.url,
      headers: { 'Set-Cookie': `${COOKIE}=${token}; Path=/; Max-Age=86400; HttpOnly; Secure; SameSite=Lax` },
    };
  } catch (error) {
    log('guest_checkout_failed', failure(error));
    return null;
  }
}

async function createWhenFree(env, session) {
  for (let tries = 0; ; tries++) {
    try {
      return await createCheckoutSession(env, session);
    } catch (error) {
      if (error?.status !== 409 || tries >= IN_PROGRESS_RETRIES) throw error;
      await new Promise((resolve) => setTimeout(resolve, IN_PROGRESS_WAIT_MS));
    }
  }
}

// ---- the journal's answer ----

// Null when no purchase holds this nonce. The journal hears nothing until it is paid and bound.
export async function guestHandoff(env, handoffHash, nowMs) {
  const row = await findGuestPurchase(env.DB, 'handoff_hash', handoffHash);
  if (!row) return null;
  if (await consumeGuestHandoff(env.DB, { id: row.id, nowMs })) {
    return { answer: { service: 'sme', state: 'approved', approved_at: new Date(nowMs).toISOString() } };
  }
  if (row.outcome === 'refunding' || row.outcome === 'refunded'
    || row.handoff_consumed_at != null || row.handoff_expires_at <= nowMs) return { gone: true };
  return { waiting: true };
}

// ---- after Stripe ----

// The sign-in that has confirmed this address, or ''. An address merely added to a sign-in says
// nothing about who reads it.
async function signInFor(env, emailHash) {
  const row = await findEmailEligibilityByHash(env.DB, emailHash);
  return row?.verified_at != null ? row.account_id : '';
}

const closing = async (env, accountId) => Boolean(await getActiveDeletionForAccount(env.DB, accountId));

// Whether the sign-in already has solstone.me from anything but the subscription in hand.
async function covered(env, accountId, subscriptionRef) {
  const [scout, entitlement] = await Promise.all([
    getScoutApplicationStatusByAccount(env.DB, { accountId }),
    getEntitlement(env.DB, { accountId, service: SME_HOSTED_SERVICE }),
  ]);
  if (scout?.status === 'approved') return true;
  return (entitlement?.status === 'active' || entitlement?.status === 'past_due')
    && entitlement.source_ref !== subscriptionRef;
}

async function signInForPurchase(env, emailHash, emailEncrypted, nowMs) {
  const holder = await signInFor(env, emailHash);
  if (holder) return { accountId: holder, created: false };
  const { accountId } = await createAccountWithEmail(env.DB, {
    addressEncrypted: emailEncrypted,
    addressLowerHash: emailHash,
    nowMs,
  });
  if (isTestAddress(await decryptEmail(emailEncrypted, env))) {
    await env.DB.prepare('UPDATE accounts SET test_identity = 1 WHERE id = ?').bind(accountId).run();
  }
  return { accountId, created: true };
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
    else if (owner && await covered(env, owner, subscriptionId)) reason = 'covered';
    else {
      // Another sign-in holds this journal, so the purchase could not turn it on.
      const held = await findUniqueSmeBindingAccount(env.DB, row.instance_id);
      if (held && held.accountId !== owner && !await closing(env, held.accountId)) reason = 'other';
    }
  }
  await updateGuestPurchase(env.DB, row.id, {
    ...fields,
    outcome: reason ? 'refunding' : 'attaching',
    refund_reason: reason || null,
  }, { from: '' });
}

async function refuse(env, row) {
  await updateGuestPurchase(env.DB, row.id, { outcome: 'refunding', refund_reason: 'other' }, { from: 'attaching' });
}

// Puts a paid purchase on its sign-in. Every step can be run again.
async function attach(env, row, nowMs) {
  let accountId = row.account_id;
  if (!accountId) {
    const made = await signInForPurchase(env, row.email_hash, row.email_encrypted, nowMs);
    accountId = made.accountId;
    const held = await findUniqueSmeBindingAccount(env.DB, row.instance_id);
    await updateGuestPurchase(env.DB, row.id, {
      account_id: accountId,
      created_account: made.created ? 1 : 0,
      created_binding: held?.accountId === accountId ? 0 : 1,
    }, { from: 'attaching' });
  }
  if (await closing(env, accountId)) return refuse(env, row);
  // The consent is the one given on the page, at the time it was given.
  const bound = await upsertSmeBinding(env.DB, {
    accountId,
    instanceId: row.instance_id,
    nowMs: row.consent_acked_at,
    consentAckedAt: row.consent_acked_at,
    consentDisclosureVersion: row.consent_disclosure_version,
  });
  if (!bound) return refuse(env, row);
  await upsertStripeCustomer(env.DB, { accountId, stripeCustomerId: row.stripe_customer_id, nowMs, guest: true });
  if (row.start_requested_at != null) {
    await recordSubscriptionStartRequest(env.DB, {
      checkoutSessionRef: row.checkout_session_ref,
      accountId,
      service: SME_HOSTED_SERVICE,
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

// Lapses a sign-in's solstone.me only while it is this subscription's.
async function lapseIfFrom(env, ctx, accountId, subscriptionRef, nowMs) {
  const entitlement = await getEntitlement(env.DB, { accountId, service: SME_HOSTED_SERVICE });
  if (entitlement?.source !== 'stripe' || entitlement.source_ref !== subscriptionRef) return;
  // Reconciliation stands aside for a closing sign-in, and a closure can still be called off.
  if (await closing(env, accountId)) {
    await upsertEntitlement(env.DB, {
      accountId, service: SME_HOSTED_SERVICE, status: 'lapsed', currentPeriodEnd: null,
      source: 'stripe', sourceRef: null, cancelAtPeriodEnd: false, nowMs,
    });
    return;
  }
  await reconcileSmeEntitlement(env, accountId, nowMs, ctx, { paid: null });
}

// Gives the money back and takes off anything the purchase had already put on a sign-in.
async function refundPurchase(env, ctx, row, nowMs) {
  const subscription = await getSubscription(env, row.subscription_ref);
  if (row.refunded_at == null) {
    await refundAndCancel(env, row.subscription_ref);
    if (row.account_id) {
      await removeGuestPurchaseRecords(env.DB, row);
      await lapseIfFrom(env, ctx, row.account_id, row.subscription_ref, nowMs);
      if (row.created_account) await deleteUnusedAccount(env.DB, row.account_id);
    }
    await dropStripeCustomer(env, row.stripe_customer_id);
    await updateGuestPurchase(env.DB, row.id, { refunded_at: nowMs });
  }
  if (row.refund_mailed_at == null && row.email_encrypted) {
    const rendered = renderReturnedNotice({
      service: SME_HOSTED_SERVICE,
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
async function alertSupport(env, subject, lines) {
  const text = [subject, '', ...lines].join('\n');
  try {
    await sendOperatorAlertEmail({ env, address: ALERT_ADDRESS, subject: `${subject}: solstone.me`, text, html: `<pre>${text}</pre>` });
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
    await alertSupport(env, 'refunded a purchase whose record was gone', [`${subscriptionId} ${customerId}`]);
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
    await alertSupport(env, 'refunded a second payment for one purchase', [`${subscriptionId} ${customerId}`]);
    return;
  }
  if (row.outcome === 'attaching') {
    await attach(env, row, nowMs);
    row = await findGuestPurchase(env.DB, 'id', id);
  }
  if (row.outcome === 'refunding') return refundPurchase(env, ctx, row, nowMs);
  if (row.outcome === 'refunded') return;
  await complete(row.account_id);
  await updateGuestPurchase(env.DB, id, { outcome: 'attached' }, { from: 'attaching' });
}

// ---- the page after Stripe, and the one correction ----

async function ownsPurchase(req, env, row) {
  const token = readCookie(req);
  return Boolean(token) && timingSafeEqual(await hashWithPepper(token, env), row.browser_token_hash);
}

function readCookie(req) {
  for (const part of (req.headers.get('Cookie') || '').split(';')) {
    const [name, ...rest] = part.trim().split('=');
    if (name === COOKIE) return rest.join('=');
  }
  return '';
}

function canMove(row, nowMs) {
  // A sign-in that already held this journal before the purchase keeps it.
  return row.outcome === 'attached' && row.moves === 0 && Boolean(row.created_binding)
    && nowMs - row.created_at < FIX_WINDOW_MS;
}

async function paidPage(req, env, row, { problem = '', moved = false, closed = false, status = 200 } = {}) {
  const nowMs = Date.now();
  const state = row.outcome === '' || row.outcome === 'attaching' ? 'confirming'
    : row.outcome === 'refunding' || row.outcome === 'refunded' ? 'refunded'
      : row.handoff_consumed_at == null && row.handoff_expires_at <= nowMs ? 'late' : 'paid';
  // The address is shown only to the browser that paid.
  const mine = await ownsPurchase(req, env, row);
  // A claimed correction only goes forward from here, so it is shown as made.
  const moving = row.outcome === 'moving';
  const address = moving ? row.move_email_encrypted : row.email_encrypted;
  const buyer = {
    email: mine && address ? await decryptEmail(address, env) : '',
    canFix: mine && !closed && canMove(row, nowMs),
    problem,
    moved: moved || moving,
    csrf: await csrfToken(env),
  };
  return html(renderPaidReturn({ tag: 'sme', state, buyer }), {
    status,
    headers: {
      'Cache-Control': 'no-store',
      'Referrer-Policy': 'no-referrer',
      ...(state === 'confirming' ? { Refresh: '3' } : {}),
    },
  });
}

export async function handleGuestPaid(req, env) {
  const row = await findGuestPurchase(env.DB, 'id', new URL(req.url).searchParams.get('p') || '');
  if (!row) return html(renderNotFound(), { status: 404, headers: { 'Cache-Control': 'no-store' } });
  return paidPage(req, env, row);
}

export function handleGuestStopped() {
  return html(renderPaidReturn({ tag: 'sme', state: 'stopped' }), { headers: { 'Cache-Control': 'no-store' } });
}

// Stricter than the sign-in form: Stripe has to accept it too.
const TYPED_ADDRESS = /^[^\s@<>,;:"()]+@[^\s@<>,;:"()]+\.[^\s@<>,;:"()]+$/;

const stillRunning = (subscription) => (subscription?.status === 'active' || subscription?.status === 'trialing'
  || subscription?.status === 'past_due') && !subscription.cancel_at_period_end && subscription.cancel_at == null;

export async function handleGuestEmailMove(req, env, ctx) {
  const forbid = () => html(renderForbidden(), { status: 403, headers: { 'Cache-Control': 'no-store' } });
  if (!originAllowed(req)) return forbid();
  let form;
  try {
    form = await req.formData();
  } catch {
    return forbid();
  }
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', await csrfToken(env))) return forbid();
  const token = readCookie(req);
  const row = token ? await findGuestPurchase(env.DB, 'browser_token_hash', await hashWithPepper(token, env)) : null;
  if (!row) return forbid();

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
    : elsewhere && await covered(env, owner, row.subscription_ref) ? 'covered' : '';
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
  const { accountId } = await signInForPurchase(env, row.move_email_hash, row.move_email_encrypted, nowMs);
  await moveGuestPurchaseRecords(env.DB, row, { toAccountId: accountId, nowMs });
  return null;
}

// Carries out a claimed move. It only goes forward, and every step can be run again. `moves` says
// whether the records have gone, because the corrected address can be on the same sign-in.
async function carryOutMove(env, ctx, id, nowMs) {
  const reload = () => findGuestPurchase(env.DB, 'id', id);
  let row = await reload();
  if (row?.outcome !== 'moving') return '';
  if (row.moves === 0) {
    const answer = await moveRecords(env, ctx, row, nowMs);
    if (answer !== null) return answer;
    row = await reload();
    // The batch held off: a closure began after it was checked. The next run refunds.
    if (row?.outcome !== 'moving' || row.moves === 0) return '';
  }

  const elsewhere = row.move_from_account_id !== row.account_id;
  const subscription = await getSubscription(env, row.subscription_ref);
  // The new sign-in is served before the old one stops, so the journal is never left with neither.
  if (subscription?.status === 'canceled') {
    // Only this subscription's service: the sign-in may have bought another since.
    await lapseIfFrom(env, ctx, row.account_id, row.subscription_ref, nowMs);
  } else {
    await reconcileSubscription(env, row.account_id, subscription, nowMs, ctx);
    await maybeSendSubscriptionAck(env, {
      accountId: row.account_id,
      tag: 'sme',
      status: 'active',
      sourceRef: row.subscription_ref,
      subscription,
    });
  }
  if (elsewhere) await lapseIfFrom(env, ctx, row.move_from_account_id, row.subscription_ref, nowMs);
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
  if (stuck.length > 0) {
    await alertSupport(env, 'a purchase without signing in needs a person', [
      'Each line is the state, the subscription and the customer. Their records are being deleted now.',
      'refunding: refund it in full and cancel it in Stripe, even if its customer is on a sign-in.',
      'attaching: look for the customer in account-portal D1 stripe_customers. If it is on no sign-in, refund and cancel it.',
      'moving: an email correction that never finished. The playbook for this alert says what to check.',
      '',
      ...stuck.map((row) => `${row.outcome} ${row.subscription_ref} ${row.stripe_customer_id}`),
    ]);
  }
  await sweepGuestPurchaseRows(env.DB, { unpaidBefore: nowMs - UNPAID_KEEP_MS, anyBefore });
}
