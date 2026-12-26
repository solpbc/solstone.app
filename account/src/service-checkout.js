import { decryptEmail, hashWithPepper } from './crypto.js';
import {
  getCheckoutStripeCustomer,
  getEntitlement,
  getScoutApplicationStatusByAccount,
  getSppBindingConsent,
  hasOtherSppBinding,
  listSubscriptionStartRequests,
  newestServiceHandoff,
  recordSubscriptionStartRequest,
} from './db.js';
import { loadMenuContext } from './settings.js';
import { SME_HOSTED_SERVICE, isSmeEntitledToServe } from './sme-entitlement.js';
import { SME_SERVICE_PATH, smeOnSale } from './sme-service.js';
import { SPB_HOSTED_SERVICE, isSpbEntitledToServe } from './spb-entitlement.js';
import { SPP_HOSTED_SERVICE, isSppEntitledToServe } from './spp-entitlement.js';
import { SPP_SERVICE_PATH, sppOnSale, sppPlanTerms } from './spp-service.js';
import {
  createCheckoutSession,
  expireCheckoutSession,
  getCheckoutSession,
  getSubscription,
  termsAssentRequired,
} from './stripe.js';
import { subscriptionRulesOn } from './subscription-rules.js';
import { startNowRequest, withdrawalOn } from './withdrawal-rules.js';

// Buying one of the services, from its own page or from the page that turns it on, and the page
// Stripe returns to. One path, so every purchase meets the same checks in the same order.

const PUBLIC_ORIGIN = 'https://services.solstone.app';
const DAY_MS = 24 * 60 * 60 * 1000;
// How far back a turn-on counts as the one a purchase was for. Longer than the longest wait, so a
// purchase that outlives the wait is still told so.
const RECENT_TURN_ON_MS = 2 * 60 * 60 * 1000;
const IDEMPOTENCY_BUCKET_MS = 10 * 60 * 1000;
const IN_PROGRESS_RETRIES = 8;
const IN_PROGRESS_WAIT_MS = 400;
// A subscription in either state never bills again. Anything else is one the owner already has.
const ENDED_SUBSCRIPTIONS = new Set(['canceled', 'incomplete_expired']);

const SERVICES = {
  sme: {
    service: SME_HOSTED_SERVICE,
    path: SME_SERVICE_PATH,
    onSale: smeOnSale,
    serves: isSmeEntitledToServe,
    // Annual only, deliberately: there is one annual price and no monthly one to select.
    prices: (env) => ({ annual: env.STRIPE_PRICE_SME_ANNUAL }),
    defaultPlan: 'annual',
    planTerms: () => '',
  },
  spp: {
    service: SPP_HOSTED_SERVICE,
    path: SPP_SERVICE_PATH,
    onSale: sppOnSale,
    serves: isSppEntitledToServe,
    prices: (env) => ({ annual: env.STRIPE_PRICE_SPP_ANNUAL, monthly: env.STRIPE_PRICE_SPP_MONTHLY }),
    planTerms: sppPlanTerms,
  },
  spb: {
    service: SPB_HOSTED_SERVICE,
    path: '/services/backup',
    onSale: () => true,
    serves: isSpbEntitledToServe,
    prices: (env) => ({ annual: env.STRIPE_PRICE_SPB_ANNUAL, monthly: env.STRIPE_PRICE_SPB_MONTHLY }),
    planTerms: () => '',
  },
};

// The services whose turn-on page also takes the payment. The deployed variable lists them, so one
// can join or leave without the others. Both switches it leans on must be on: the key facts and
// the "start my service now" request are part of the page, and the request's own record is what
// keeps a sign-in from paying twice.
export function onePageCheckout(env, tag) {
  const listed = typeof env.ONE_PAGE_CHECKOUT === 'string' ? env.ONE_PAGE_CHECKOUT.split(/[\s,]+/) : [];
  return listed.includes(tag) && withdrawalOn(env) && subscriptionRulesOn(env);
}

// A subscription this sign-in already holds, whether or not it is paid up.
export function hasSubscription(entitlement) {
  return entitlement?.source === 'stripe' && (entitlement.status === 'active' || entitlement.status === 'past_due');
}

// Whether the turn-on page offers this sign-in the payment. Read-only. Anyone it says no to sees
// the page that only asks them to allow.
export async function canPayOnTurnOn(env, { tag, accountId, instance }) {
  const { service, onSale } = SERVICES[tag];
  if (!onePageCheckout(env, tag) || !onSale(env)) return false;
  // The unreleased shared page has its own text and acknowledgement, and takes no payment.
  if (tag === 'sme' && env.PDS_ENABLED === 'true') return false;
  const [entitlement, scout] = await Promise.all([
    getEntitlement(env.DB, { accountId, service }),
    getScoutApplicationStatusByAccount(env.DB, { accountId }),
  ]);
  if (scout?.status === 'approved' || hasSubscription(entitlement) || entitlement?.status === 'active') return false;
  // One confidential processing subscription covers one journal, so a sign-in with another journal
  // bound would pay for a journal it could not turn on.
  return !(tag === 'spp' && await hasOtherSppBinding(env.DB, { accountId, instanceId: instance }));
}

// What is missing from a payment form, or '' when it can go to checkout.
export function paymentFormProblem(env, tag, form) {
  if (!planPrice(env, tag, form).priceId) return 'plan';
  return startNowRequest(env, form).refused ? 'start_now' : '';
}

export const serviceOnSale = (env, tag) => SERVICES[tag].onSale(env);

// The plan a form picked, its price, and what that plan covers in the words checkout has to show.
export function pickedPlan(env, tag, form) {
  return { ...planPrice(env, tag, form), planTerms: SERVICES[tag].planTerms(env) };
}

function planPrice(env, tag, form) {
  const { prices, defaultPlan = '' } = SERVICES[tag];
  const plan = form?.get('plan')?.toString() || defaultPlan;
  const available = prices(env);
  return { plan, priceId: Object.hasOwn(available, plan) ? available[plan] || '' : '' };
}

// Takes a submitted purchase to Stripe. Answers with where to send the owner: Stripe's page, or
// the service page with the reason it didn't start.
export async function startServiceCheckout(env, { tag, accountId, form, nowMs, restoreIntent = false }) {
  const { service, path, onSale, planTerms } = SERVICES[tag];
  const back = (outcome) => `${path}?checkout=${outcome}`;
  const success = `${back('success')}${restoreIntent ? '&intent=restore' : ''}`;

  const { priceId } = planPrice(env, tag, form);
  if (!onSale(env) || !priceId) return back('invalid');

  const [scout, entitlement] = await Promise.all([
    getScoutApplicationStatusByAccount(env.DB, { accountId }),
    getEntitlement(env.DB, { accountId, service }),
  ]);
  if (scout?.status === 'approved') return back('comped');
  // A sign-in holds one subscription to a service; a second would pay twice for it.
  if (hasSubscription(entitlement)) return back('covered');

  const startNow = startNowRequest(env, form);
  if (startNow.refused) return back('start_now');

  const customerRow = await getCheckoutStripeCustomer(env.DB, { accountId });
  const menu = customerRow ? null : await loadMenuContext(env, accountId, nowMs);
  if (!customerRow && !menu?.email) return back('email');

  let checkout;
  let step = 'settle_earlier';
  try {
    const earlier = await settleEarlierCheckouts(env, { service, accountId, nowMs });
    // Paid already, and Stripe's notice of it is still on its way: the return page says so.
    if (earlier.bought) return success;
    step = 'create';
    checkout = await createCheckoutOnce(env, {
      // Without the start-now records there is nothing to count, and each attempt stands alone.
      // The plan and the return address are part of the key: Stripe refuses one it has seen with
      // anything else in the request changed.
      keyParts: startNow.requestedAt == null ? null
        : [accountId, service, priceId, success, earlier.count, Math.floor(nowMs / IDEMPOTENCY_BUCKET_MS)],
      session: {
        accountId,
        priceId,
        customer: customerRow?.stripe_customer_id || '',
        customerEmail: customerRow ? '' : menu.email,
        successUrl: `${PUBLIC_ORIGIN}${success}`,
        cancelUrl: `${PUBLIC_ORIGIN}${back('cancel')}`,
        service: tag,
        termsAssent: termsAssentRequired(env),
        withdrawal: startNow.withdrawal,
        planTerms: planTerms(env),
      },
    });
    if (!checkout?.url) return back('error');
    // The start-now request is kept with us, keyed by the checkout it rode, and tied to the
    // subscription when that checkout completes.
    if (startNow.requestedAt != null) {
      step = 'record';
      await recordSubscriptionStartRequest(env.DB, {
        checkoutSessionRef: checkout.id,
        accountId,
        service,
        requestedAt: startNow.requestedAt,
      });
    }
  } catch (error) {
    logCheckoutFailure(step, error);
    return back('error');
  }
  return checkout.url;
}

// Before another checkout opens, the ones this sign-in already opened for the service are closed,
// so an owner who comes back to pay finds one open. Two submits in the same moment can miss each
// other here: they share a session unless they chose different plans or Stripe failed the first
// try, and then each tab has its own until the next submit closes both. One already paid, with a subscription that hasn't ended,
// means this is bought. Throws when Stripe can't say, and then nothing new opens.
async function settleEarlierCheckouts(env, { service, accountId, nowMs }) {
  const earlier = await listSubscriptionStartRequests(env.DB, { accountId, service, sinceMs: nowMs - DAY_MS });
  const settled = await Promise.all(earlier.map(({ checkout_session_ref: ref }) => settleCheckout(env, ref)));
  return { bought: settled.includes('bought'), count: earlier.length };
}

async function settleCheckout(env, ref) {
  let session = await getCheckoutSession(env, ref);
  if (session.status === 'open') {
    try {
      session = await expireCheckoutSession(env, ref);
    } catch {
      // Paid or closed in the meantime, by the owner or by a second submit: its status decides.
      session = await getCheckoutSession(env, ref);
      if (session.status === 'open') throw new Error('stripe checkout session still open');
    }
  }
  return session.status === 'complete' && await subscriptionLives(env, session) ? 'bought' : 'closed';
}

async function subscriptionLives(env, session) {
  if (typeof session.subscription !== 'string' || !session.subscription) return true;
  const subscription = await getSubscription(env, session.subscription);
  return !ENDED_SUBSCRIPTIONS.has(subscription?.status);
}

// Two submits at once share one idempotency key, so Stripe opens one session and gives it to both.
// While the first is still running Stripe answers the second with 409: ask again with the same
// key. Stripe also keeps a server error and replays it for the same key, so after one the second
// try takes a key nothing has used. Opening a session charges nothing.
async function createCheckoutOnce(env, { keyParts, session }) {
  const sharedKey = keyParts
    ? await hashWithPepper(['checkout-session-v1', ...keyParts].join('\n'), env)
    : crypto.randomUUID();
  try {
    return await createWhenFree(env, { ...session, idempotencyKey: sharedKey });
  } catch (error) {
    if (!(error?.status >= 500)) throw error;
    logCheckoutFailure('create_retried', error);
    return createWhenFree(env, { ...session, idempotencyKey: crypto.randomUUID() });
  }
}

// What went wrong and where, never whose: no ids, no payload.
function logCheckoutFailure(step, error) {
  console.error(JSON.stringify({
    event: 'service_checkout_failed',
    step,
    error: error?.name || 'unknown',
    status: error?.status ?? null,
    code: error?.code ?? null,
  }));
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

// What the page after Stripe can truthfully say about the turn-on this purchase was for, or ''
// when there was none and the ordinary service page should show. The journal can't be seen from
// here, so it goes by the answer stored for it: whether it will still be collected, or was, and
// what it said.
//   'paid'          the journal finishes turning it on, or has
//   'late'          paid, and the journal had stopped waiting
//   'journal_limit' paid, and the subscription covers another journal
//   'confirming'    paid at Stripe, and we haven't been told yet
export async function turnOnReturn(env, { tag, accountId, entitlement, nowMs }) {
  if (!onePageCheckout(env, tag)) return '';
  const handoff = await newestServiceHandoff(env.DB, { accountId, service: tag, sinceMs: nowMs - RECENT_TURN_ON_MS });
  if (!handoff) return '';
  const answer = JSON.parse(await decryptEmail(handoff.payload_encrypted, env));
  if (!waitsForPayment(tag, answer)) return '';
  // A previously covered journal can also have an approved handoff. Only
  // acknowledge payment when this turn-on actually opened a matching checkout.
  const [checkout] = await listSubscriptionStartRequests(env.DB, {
    accountId, service: SERVICES[tag].service, sinceMs: handoff.created_at - 1,
  });
  if (!checkout) return '';
  if (!SERVICES[tag].serves(entitlement, Math.floor(nowMs / 1000), env)) {
    return await paidAtStripe(env, checkout) ? 'confirming' : '';
  }
  if (entitlement?.source !== 'stripe' || entitlement.status !== 'active' ||
      !checkout.subscription_ref || checkout.subscription_ref !== entitlement.source_ref) return '';
  if (handoff.consumed_at == null) return handoff.expires_at > nowMs ? 'paid' : 'late';
  if (tag !== 'spp') return 'paid';
  // The wait ended with an answer. It turned the journal on only if the binding carries this consent.
  const binding = await getSppBindingConsent(env.DB, { accountId, instanceId: answer.instance_id });
  if (binding?.consent_acked_at === answer.consent_acked_at) return 'paid';
  return await hasOtherSppBinding(env.DB, { accountId, instanceId: answer.instance_id }) ? 'journal_limit' : 'late';
}

// Marks a stored backup answer that is waiting for a payment. Ours alone: it never leaves here.
export const SPB_WAITING = 'waiting_for_payment';

// Whether a stored turn-on answer is one a payment completes.
export function waitsForPayment(tag, answer) {
  if (tag === 'spb') return answer?.[SPB_WAITING] === true;
  if (tag === 'spp') return answer?.state === 'awaiting_subscription';
  return answer?.state === 'needs_subscription' || answer?.state === 'approved';
}

async function paidAtStripe(env, newest) {
  try {
    const session = await getCheckoutSession(env, newest.checkout_session_ref);
    return session.status === 'complete' && await subscriptionLives(env, session);
  } catch (error) {
    logCheckoutFailure('read_after_payment', error);
    return false;
  }
}
