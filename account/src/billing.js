import { hashKey, timingSafeEqual } from './crypto.js';
import { GUEST_REF_PREFIX, settleGuestCheckout } from './guest-checkout.js';
import {
  attachSubscriptionStartRequest,
  getAccountByStripeCustomer,
  getActiveDeletionForAccount,
  getEntitlement,
  getScoutApplicationStatusByAccount,
  getCheckoutStripeCustomer,
  isSubscriptionEndedToday,
  isSubscriptionWithdrawn,
  recordSubscriptionStartRequest,
  upsertStripeCustomer,
} from './db.js';
import { renderBillingReturn, renderServicesSpl } from './html.js';
import { forbidden, json, originAllowed } from './index.js';
import {
  loadMenuContext,
  noStore,
  requireSignedInSession,
  signedInHtml,
  signedInRedirect,
} from './settings.js';
import {
  createCheckoutSession,
  createPortalSession,
  getSubscription,
  pinCustomerLocale,
  subscriptionPeriodEnd,
  termsAssentRequired,
  verifyWebhookSignature,
} from './stripe.js';
import { serviceStripeCustomer } from './stripe-customers.js';
import { SPL_HOSTED_SERVICE as SERVICE, reconcileSplEntitlement, splSalesRetired } from './relay-grant.js';
import { TAG_TO_HOSTED_SERVICE, maybeSendRenewalPaidNotice, maybeSendSubscriptionAck } from './renewal-notices.js';
import { reconcileSmeEntitlement } from './sme-entitlement.js';
import { reconcileSpbEntitlement } from './spb-entitlement.js';
import { reconcileSppEntitlement } from './spp-entitlement.js';
import { notifySubscriptionCreated } from './subscription-created.js';
import { cancelContractHref, cancelContractRedirect } from './cancel-contract.js';
import { subscriptionRulesOn } from './subscription-rules.js';
import { startNowRequest, withdrawalOn } from './withdrawal-rules.js';
import { billingView, cancelOffered } from './withdrawal.js';

// One reconciler per billed service, keyed by the metadata.service tag checkout stamps.
// test/billing-stripe.test.js walks BILLED_SERVICES through the webhook, so a service
// added there without an entry here fails the gate.
const SERVICE_RECONCILERS = Object.freeze({
  spl: reconcileSplEntitlement,
  spb: reconcileSpbEntitlement,
  sme: reconcileSmeEntitlement,
  spp: reconcileSppEntitlement,
});

const SOURCE = 'stripe';
const PUBLIC_ORIGIN = 'https://services.solstone.app';
const CHECKOUT_SUCCESS_URL = `${PUBLIC_ORIGIN}/billing/return?status=success`;
const CHECKOUT_CANCEL_URL = `${PUBLIC_ORIGIN}/billing/return?status=cancel`;
const PORTAL_RETURN_URL = `${PUBLIC_ORIGIN}/private-network`;

export async function handleServicesSpl(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  const url = new URL(req.url);
  const [menu, entitlement, csrf] = await Promise.all([
    loadMenuContext(env, session.account_id, nowMs),
    getEntitlement(env.DB, { accountId: session.account_id, service: SERVICE }),
    csrfToken(env),
  ]);
  return signedInHtml(renderServicesSpl({
    entitlement,
    ...await billingView(env, entitlement),
    startNowBox: withdrawalOn(env),
    cancelContract: cancelContractHref(env, 'private-network'),
    cancelOffered: await cancelOffered(env, entitlement),
    keyInfo: subscriptionRulesOn(env),
    csrf,
    flash: {
      checkout: url.searchParams.get('checkout') || '',
      billing: url.searchParams.get('billing') || '',
      withdrawal: url.searchParams.get('withdrawal') || '',
      renewed: subscriptionRulesOn(env) ? url.searchParams.get('renewed') || '' : '',
    },
    menu,
    splRetired: splSalesRetired(env),
  }));
}

export async function handleBillingCheckout(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());
  if (splSalesRetired(env)) return signedInRedirect('/private-network?checkout=retired');

  const plan = form.get('plan')?.toString() || '';
  const priceId = plan === 'annual'
    ? env.STRIPE_PRICE_ANNUAL
    : plan === 'monthly'
      ? env.STRIPE_PRICE_MONTHLY
      : '';
  if (!priceId) return signedInRedirect('/private-network?checkout=invalid');

  const accountId = guard.session.account_id;
  const scoutApp = await getScoutApplicationStatusByAccount(env.DB, { accountId });
  if (scoutApp?.status === 'approved') return signedInRedirect('/private-network?checkout=comped');

  const startNow = startNowRequest(env, form);
  if (startNow.refused) return signedInRedirect('/private-network?checkout=start_now');

  const customerRow = await getCheckoutStripeCustomer(env.DB, { accountId });
  const menu = customerRow ? null : await loadMenuContext(env, accountId, guard.nowMs);
  if (!customerRow && !menu?.email) return signedInRedirect('/private-network?checkout=email');

  let checkout;
  try {
    checkout = await createCheckoutSession(env, {
      accountId,
      priceId,
      customer: customerRow?.stripe_customer_id || '',
      customerEmail: customerRow ? '' : menu.email,
      successUrl: CHECKOUT_SUCCESS_URL,
      cancelUrl: CHECKOUT_CANCEL_URL,
      idempotencyKey: crypto.randomUUID(),
      service: 'spl',
      termsAssent: termsAssentRequired(env),
      withdrawal: startNow.withdrawal,
    });
  } catch {
    return signedInRedirect('/private-network?checkout=error');
  }
  if (!checkout?.url) return signedInRedirect('/private-network?checkout=error');
  if (startNow.requestedAt != null) {
    // The start-now request is kept with us, keyed by the checkout it rode, and tied to the
    // subscription when that checkout completes.
    try {
      await recordSubscriptionStartRequest(env.DB, {
        checkoutSessionRef: checkout.id,
        accountId,
        service: SERVICE,
        requestedAt: startNow.requestedAt,
      });
    } catch {
      return signedInRedirect('/private-network?checkout=error');
    }
  }
  return signedInRedirect(checkout.url);
}

export async function handleBillingPortal(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());

  let portal;
  try {
    const { customer } = await serviceStripeCustomer(env, { accountId: guard.session.account_id, service: SERVICE });
    if (!customer) return signedInRedirect('/private-network?billing=missing');
    portal = await createPortalSession(env, {
      customer: customer.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
    });
  } catch {
    return signedInRedirect('/private-network?billing=error');
  }
  if (!portal?.url) return signedInRedirect('/private-network?billing=error');
  return signedInRedirect(portal.url);
}

export async function handleBillingCancel(req, env) {
  const moved = cancelContractRedirect(env, 'private-network');
  if (moved) return moved;
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());

  let portal;
  try {
    const { customer, entitlement } = await serviceStripeCustomer(env, { accountId: guard.session.account_id, service: SERVICE });
    if (!customer || entitlement?.source !== SOURCE || !entitlement.source_ref) {
      return signedInRedirect('/private-network?billing=missing');
    }
    portal = await createPortalSession(env, {
      customer: customer.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
      subscriptionId: entitlement.source_ref,
    });
  } catch {
    return signedInRedirect('/private-network?billing=error');
  }
  if (!portal?.url) return signedInRedirect('/private-network?billing=error');
  return signedInRedirect(portal.url);
}

export async function handleBillingReturn(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const menu = await loadMenuContext(env, guard.session.account_id, guard.nowMs);
  const url = new URL(req.url);
  return signedInHtml(renderBillingReturn({
    status: url.searchParams.get('status') || '',
    menu,
    splRetired: splSalesRetired(env),
  }));
}

export async function handleStripeWebhook(req, env, ctx) {
  const rawBody = await req.text();
  const nowSeconds = Math.floor(Date.now() / 1000);
  const valid = await verifyWebhookSignature(
    rawBody,
    req.headers.get('Stripe-Signature') || '',
    env.STRIPE_WEBHOOK_SECRET,
    nowSeconds
  );
  if (!valid) return json({ ok: false }, { status: 400 });

  let event;
  try {
    event = JSON.parse(rawBody);
  } catch {
    return json({ ok: false }, { status: 400 });
  }

  await applyStripeEvent(env, event, Date.now(), ctx);
  return json({ ok: true });
}

async function applyStripeEvent(env, event, nowMs, ctx) {
  const obj = event?.data?.object;
  switch (event?.type) {
    case 'checkout.session.completed':
      await handleCheckoutCompleted(env, obj, nowMs, ctx);
      return;
    case 'customer.subscription.updated':
      await handleSubscriptionChanged(env, obj, nowMs, ctx);
      return;
    case 'customer.subscription.deleted':
      await handleSubscriptionDeleted(env, obj, nowMs, ctx);
      return;
    case 'invoice.paid':
      await handleInvoicePaid(env, obj, nowMs, ctx);
      return;
    case 'invoice.payment_failed':
      await handleInvoicePaymentFailed(env, obj, nowMs, ctx);
      return;
    default:
      return;
  }
}

// The service a Stripe object was sold as. Every checkout this portal creates stamps
// metadata.service, so an object without a known tag is not one of ours to reconcile:
// guessing a service here is how one product's payment grants another product's entitlement.
function serviceTag(metadataHolder) {
  const tag = metadataHolder?.metadata?.service;
  return typeof tag === 'string' && Object.hasOwn(SERVICE_RECONCILERS, tag) ? tag : null;
}

export async function reconcileForService(service, env, accountId, nowMs, ctx, opts) {
  if (!service) {
    console.error('stripe_event_service_unknown');
    return;
  }
  if (await getActiveDeletionForAccount(env.DB, accountId)) return;
  // A subscription the owner withdrew from, or cancelled to end that day, stays ended, whatever
  // Stripe reports before its cancel lands: it ended the service when it was recorded.
  // Only while the entitlement is still that subscription's: an owner who subscribed again has a
  // new one, which a late event about the old one must not touch.
  if (opts?.paid?.sourceRef && (await isSubscriptionWithdrawn(env.DB, opts.paid.sourceRef)
    || await isSubscriptionEndedToday(env.DB, opts.paid.sourceRef))) {
    const entitlement = await getEntitlement(env.DB, { accountId, service: TAG_TO_HOSTED_SERVICE[service] });
    if (entitlement?.source_ref !== opts.paid.sourceRef) return;
    return SERVICE_RECONCILERS[service](env, accountId, nowMs, ctx, { ...opts, paid: null });
  }
  return SERVICE_RECONCILERS[service](env, accountId, nowMs, ctx, opts);
}

async function handleCheckoutCompleted(env, obj, nowMs, ctx) {
  const reference = obj?.client_reference_id || '';
  // A purchase made without signing in names our record of it; the sign-in is decided first.
  if (reference.startsWith(GUEST_REF_PREFIX)) {
    await settleGuestCheckout(env, obj, {
      nowMs, ctx, complete: (accountId) => completeCheckout(env, accountId, obj, nowMs, ctx),
    });
    return;
  }
  await completeCheckout(env, reference, obj, nowMs, ctx);
}

async function completeCheckout(env, accountId, obj, nowMs, ctx) {
  const stripeCustomerId = typeof obj?.customer === 'string' ? obj.customer : '';
  const subscriptionId = typeof obj?.subscription === 'string' ? obj.subscription : '';
  if (!accountId || !stripeCustomerId || !subscriptionId) return;
  if (await getActiveDeletionForAccount(env.DB, accountId)) return;
  await upsertStripeCustomer(env.DB, { accountId, stripeCustomerId, nowMs });
  try {
    await pinCustomerLocale(env, stripeCustomerId);
  } catch (error) {
    // Not worth failing the purchase over: Stripe retries the event, and the next purchase pins it.
    console.warn(JSON.stringify({ event: 'stripe_customer_locale_pin_failed', status: error?.status ?? null }));
  }
  if (typeof obj?.id === 'string' && obj.id) {
    await attachSubscriptionStartRequest(env.DB, { checkoutSessionRef: obj.id, accountId, subscriptionRef: subscriptionId });
  }
  const subscription = await getSubscription(env, subscriptionId);
  const tag = serviceTag(subscription);
  await reconcileForService(tag, env, accountId, nowMs, ctx, {
    paid: {
      status: 'active',
      ...paidEnd(env, subscription),
      source: SOURCE,
      sourceRef: subscription.id,
    },
  });
  if (tag) {
    const deletion = await getActiveDeletionForAccount(env.DB, accountId);
    const entitlement = deletion
      ? null
      : await getEntitlement(env.DB, { accountId, service: TAG_TO_HOSTED_SERVICE[tag] });
    if (!deletion && entitlement?.status === 'active' && entitlement?.source === SOURCE) {
      try {
        await notifySubscriptionCreated(env, ctx, {
          service: tag,
          nowMs,
          checkoutSessionId: obj.id,
        });
      } catch {
        // Notify failures must not skip the renewal ack.
      }
    }
  }
  await maybeSendSubscriptionAck(env, {
    accountId,
    tag,
    status: 'active',
    sourceRef: subscription.id,
    subscription,
  });
}

// One subscription object, as Stripe holds it now, onto its service's entitlement. Returns the
// mapped status and paid signal, or null for a status that maps to nothing.
export async function reconcileSubscription(env, accountId, obj, nowMs, ctx) {
  const status = mapSubscriptionStatus(obj?.status);
  if (!status) return null;
  const paid = status === 'lapsed'
    ? null
    : {
        status,
        ...paidEnd(env, obj),
        source: SOURCE,
        sourceRef: obj?.id || null,
      };
  const tag = serviceTag(obj);
  const reconcileOpts = paid
    ? { paid }
    : { paid: null, deletedSubscriptionRef: typeof obj?.id === 'string' && obj.id ? obj.id : null };
  await reconcileForService(tag, env, accountId, nowMs, ctx, reconcileOpts);
  return { status, paid, tag };
}

async function handleSubscriptionChanged(env, obj, nowMs, ctx) {
  const accountRow = await accountForStripeCustomer(env, obj?.customer);
  if (!accountRow) return;
  const accountId = accountRow.account_id;
  const reconciled = await reconcileSubscription(env, accountId, obj, nowMs, ctx);
  if (!reconciled) return;
  const { status, paid, tag } = reconciled;
  if (status === 'active' && tag && paid?.sourceRef) {
    await maybeSendSubscriptionAck(env, {
      accountId,
      tag,
      status,
      sourceRef: paid.sourceRef,
      subscription: obj,
    });
  }
}

async function handleSubscriptionDeleted(env, obj, nowMs, ctx) {
  const accountRow = await accountForStripeCustomer(env, obj?.customer);
  if (!accountRow) return;
  const accountId = accountRow.account_id;
  const deletedSubscriptionRef = typeof obj?.id === 'string' && obj.id ? obj.id : null;
  await reconcileForService(serviceTag(obj), env, accountId, nowMs, ctx, { paid: null, deletedSubscriptionRef });
}

// Where an invoice names its subscription depends on the Stripe API version the webhook
// endpoint delivers. This account's live endpoint is pinned to 2026-03-25.dahlia,
// which carries it at invoice.parent.subscription_details ({ subscription, metadata }) and
// has neither of the legacy fields. The pinned outbound version (see stripe.js) and older
// payloads carry invoice.subscription and invoice.subscription_details. Read the shape the
// account receives first and keep the legacy one as a fallback, so a pin change either way is
// survivable. Both handlers below resolve through here, so neither can drift from the other.
function invoiceSubscription(invoice) {
  const parent = invoice?.parent?.subscription_details;
  const details = parent || invoice?.subscription_details || null;
  const candidate = parent?.subscription ?? invoice?.subscription;
  return { subscriptionId: typeof candidate === 'string' ? candidate : '', details };
}

async function handleInvoicePaid(env, obj, nowMs, ctx) {
  const accountRow = await accountForStripeCustomer(env, obj?.customer);
  const { subscriptionId } = invoiceSubscription(obj);
  if (!accountRow || !subscriptionId) return;
  const subscription = await getSubscription(env, subscriptionId);
  const accountId = accountRow.account_id;
  const tag = serviceTag(subscription);
  await reconcileForService(tag, env, accountId, nowMs, ctx, {
    paid: {
      status: 'active',
      ...paidEnd(env, subscription),
      source: SOURCE,
      sourceRef: subscription.id,
    },
  });
  await maybeSendSubscriptionAck(env, {
    accountId,
    tag,
    status: 'active',
    sourceRef: subscription.id,
    subscription,
  });
  // An annual renewal, once paid, reopens the 14 days to withdraw, and its notice says so.
  await maybeSendRenewalPaidNotice(env, { accountId, tag, subscription, invoice: obj, nowMs });
}

async function handleInvoicePaymentFailed(env, obj, nowMs, ctx) {
  const accountRow = await accountForStripeCustomer(env, obj?.customer);
  if (!accountRow) return;
  const accountId = accountRow.account_id;
  // The invoice carries the subscription's metadata itself (see invoiceSubscription), so no
  // extra getSubscription call is made.
  await reconcileForService(serviceTag(invoiceSubscription(obj).details), env, accountId, nowMs, ctx, {
    paid: {
      status: 'past_due',
      currentPeriodEnd: null,
      source: SOURCE,
      sourceRef: null,
    },
  });
}

// How far a subscription is paid and whether a cancel is pending. With the subscription rules on,
// a subscription set to cancel at a moment (cancel_at), as a cancel in a renewed annual year is, is
// cancel-pending too, and is paid through that moment where it comes before the period's end. With
// them off, only an at-period-end cancel counts, as before.
function paidEnd(env, sub) {
  const periodEnd = subscriptionPeriodEnd(sub);
  const atPeriodEnd = Boolean(sub?.cancel_at_period_end);
  if (!subscriptionRulesOn(env) || !Number.isInteger(sub?.cancel_at)) return { currentPeriodEnd: periodEnd, cancelAtPeriodEnd: atPeriodEnd };
  return { currentPeriodEnd: Number.isInteger(periodEnd) ? Math.min(periodEnd, sub.cancel_at) : sub.cancel_at, cancelAtPeriodEnd: true };
}

function mapSubscriptionStatus(status) {
  if (status === 'active' || status === 'trialing') return 'active';
  if (status === 'past_due' || status === 'unpaid') return 'past_due';
  if (status === 'canceled') return 'lapsed';
  return null;
}

async function accountForStripeCustomer(env, stripeCustomerId) {
  if (typeof stripeCustomerId !== 'string' || !stripeCustomerId) return null;
  return getAccountByStripeCustomer(env.DB, { stripeCustomerId });
}

async function validCsrf(form, env) {
  if (!form) return false;
  const expected = await csrfToken(env);
  return timingSafeEqual(form.get('csrf')?.toString() || '', expected);
}

async function csrfToken(env) {
  return hashKey('csrf', 'account', env);
}

async function safeForm(req) {
  try {
    return await req.formData();
  } catch {
    return null;
  }
}
