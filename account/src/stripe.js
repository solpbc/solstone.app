import { appendExplicitLangOrigin, contractLabels, english, explicitLocaleSlug, fillLabels, joinSentences, PORTAL_ORIGIN, purchaseLocale, renewalLocaleForStripe, requestUrl, SOURCE_LOCALE, stripeLocale, tPlain as t, withCheckout } from '../../i18n/account.mjs';

import { CHECKOUT_LOCALES, RENEWAL_LOCALES } from '../../i18n/generated/terms-locales.mjs';
import { hashWithPepper, timingSafeEqual } from './crypto.js';
import { subscriptionRulesOn } from './subscription-rules.js';

export const STRIPE_API_VERSION = '2024-09-30.acacia';

const STRIPE_API_BASE = 'https://api.stripe.com/v1';
const encoder = new TextEncoder();
const CHECKOUT_DISCLOSURE = english(() => t('account.checkout.bypurchasingthisserviceyouagreeenroll'));

// PLACEHOLDER pending the approved withdrawal wording. It is appended to the renewal
// disclosure above, which stays exactly as it is, and only while the withdrawal door is on.
export const CHECKOUT_WITHDRAWAL_DISCLOSURE = english(() => t('account.checkout.youcanalsowithdrawforfullrefund'));

// Stripe caps custom_text[submit][message] at 1,200 characters.
export const CHECKOUT_SUBMIT_TEXT_LIMIT = 1200;

export function checkoutDisclosure({ withdrawal = false, rules = false } = {}) {
  if (!rules) return withdrawal ? CHECKOUT_DISCLOSURE + ' ' + CHECKOUT_WITHDRAWAL_DISCLOSURE : CHECKOUT_DISCLOSURE;
  const labels = contractLabels();
  return withCheckout(() => {
    const renewal = t('account.checkout.renewal');
    const text = fillLabels(withdrawal ? joinSentences(renewal, t('account.checkout.withdraw')) : renewal, labels);
    // Stripe refuses a longer message. Quoting the Telugu or Burmese buttons puts the English one
    // character over, so the full stop after its closing link is left off.
    return text.length > CHECKOUT_SUBMIT_TEXT_LIMIT ? text.replace(/\.$/, '') : text;
  });
}

// An invoice or subscription event can precede checkout.session.completed.
// Read the session for that subscription, never the customer's current preference.
export async function purchaseLanguage(env, subscription, session) {
  if (session) return purchaseLocale(session.locale);
  if (!CHECKOUT_LOCALES.length) return SOURCE_LOCALE;
  const result = await stripeRequest(env, '/checkout/sessions?subscription=' + encodeURIComponent(subscription), { method: 'GET' });
  const match = result.data.find((row) => row.subscription === subscription);
  return purchaseLocale(match?.locale);
}

// Reads the checkout's language for scheduled renewal notices. Never throws: statutory mail
// still goes out, in English, when Stripe cannot be reached or has no supported renewal locale.
export async function renewalLanguage(env, subscription) {
  if (!RENEWAL_LOCALES.length || typeof subscription !== 'string' || !subscription.trim()) return SOURCE_LOCALE;
  try {
    const result = await stripeRequest(env, '/checkout/sessions?subscription=' + encodeURIComponent(subscription), { method: 'GET' });
    if (!Array.isArray(result?.data)) throw new Error('stripe checkout sessions list malformed');
    const match = result.data.find((row) => row?.subscription === subscription);
    return renewalLocaleForStripe(match?.locale);
  } catch (error) {
    console.warn(JSON.stringify({ event: 'stripe_renewal_locale_read_failed', status: error?.status ?? null }));
    return SOURCE_LOCALE;
  }
}

// The services a Stripe subscription can be sold as. Checkout stamps one of these on
// the subscription as metadata.service, and the webhook reconciles by it. Adding a
// service here without a reconciler in billing.js is caught by test/billing-stripe.test.js.
export const BILLED_SERVICES = Object.freeze(['spl', 'spb', 'sme', 'spp']);

// Whether Checkout must collect the customer's agreement to the terms before any charge.
// Stripe refuses `consent_collection[terms_of_service]` unless a terms URL is already set in
// the Dashboard's public details, so this is an explicit switch and not a default: it is
// turned on (STRIPE_TERMS_ASSENT = "required", exact string) only after that Dashboard step
// is done. While it is off, checkout takes no assent and logs that on every checkout.
export function termsAssentRequired(env) {
  if (env.STRIPE_TERMS_ASSENT === 'required') return true;
  console.warn('stripe_checkout_terms_assent_off');
  return false;
}

export async function createCheckoutSession(env, {
  accountId,
  priceId,
  customer,
  customerEmail,
  successUrl,
  cancelUrl,
  idempotencyKey,
  service,
  termsAssent = false,
  withdrawal = false,
  planTerms = '',
  // A checkout with no session: it names our record of the purchase, not a sign-in, and Stripe
  // asks for the email. { id, expiresAt (epoch seconds) }
  guest = null,
}) {
  if (!idempotencyKey) throw new Error('stripe checkout requires idempotency key');
  if (!BILLED_SERVICES.includes(service)) throw new Error('stripe checkout requires a billed service');
  const body = new URLSearchParams();
  body.set('mode', 'subscription');
  body.set('locale', stripeLocale());
  body.set('client_reference_id', guest ? `guest:${guest.id}` : accountId);
  body.set('subscription_data[metadata][service]', service);
  if (guest) body.set('expires_at', String(guest.expiresAt));
  else body.set('subscription_data[metadata][account_id]', accountId);
  // The approved wording under the subscription rules carries no discounted first period, so
  // with them on a paid plan takes no promotion code.
  const rules = subscriptionRulesOn(env);
  body.set('allow_promotion_codes', rules ? 'false' : 'true');
  body.set('automatic_tax[enabled]', 'true');
  body.set('line_items[0][price]', priceId);
  body.set('line_items[0][quantity]', '1');
  body.set('custom_text[submit][message]', checkoutDisclosure({ withdrawal, rules }));
  // What a plan includes and what happens when the owner reaches it, shown under the pay
  // button, for a service whose terms require checkout to say so.
  if (planTerms) body.set('custom_text[after_submit][message]', planTerms);
  if (termsAssent) body.set('consent_collection[terms_of_service]', 'required');
  const slug = explicitLocaleSlug();
  const origin = requestUrl()?.origin ?? PORTAL_ORIGIN;
  body.set('success_url', appendExplicitLangOrigin(successUrl, slug, origin));
  body.set('cancel_url', appendExplicitLangOrigin(cancelUrl, slug, origin));
  if (customer) {
    body.set('customer', customer);
  } else if (customerEmail) {
    body.set('customer_email', customerEmail);
  } else if (!guest) {
    throw new Error('stripe checkout requires customer or customer_email');
  }
  return stripeRequest(env, '/checkout/sessions', {
    method: 'POST',
    body,
    // Changing a disclosure, locale or return URL changes the request Stripe deduplicates.
    idempotencyKey: idempotencyKey + '-' + await hashWithPepper(body.toString(), env),
  });
}

const IN_PROGRESS_RETRIES = 8;
const IN_PROGRESS_WAIT_MS = 400;

// A concurrent submit is still opening this checkout. Keep the same key until it finishes.
export async function createWhenFree(env, session) {
  for (let tries = 0; ; tries++) {
    try {
      return await createCheckoutSession(env, session);
    } catch (error) {
      if (error?.status !== 409 || tries >= IN_PROGRESS_RETRIES) throw error;
      await new Promise((resolve) => setTimeout(resolve, IN_PROGRESS_WAIT_MS));
    }
  }
}

export async function getCheckoutSession(env, sessionId) {
  return stripeRequest(env, `/checkout/sessions/${encodeURIComponent(sessionId)}`, { method: 'GET' });
}

// Closes a checkout nobody has paid. Stripe refuses once it is paid or already closed.
async function expireCheckoutSession(env, sessionId) {
  return stripeRequest(env, `/checkout/sessions/${encodeURIComponent(sessionId)}/expire`, { method: 'POST' });
}

// Return the final session so the caller can check any subscription it created.
export async function closeCheckout(env, ref) {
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
  return session;
}

export async function createPortalSession(env, { customer, returnUrl, subscriptionId = '' }) {
  const slug = explicitLocaleSlug();
  const origin = requestUrl()?.origin ?? PORTAL_ORIGIN;
  const localizedReturnUrl = appendExplicitLangOrigin(returnUrl, slug, origin);
  const body = new URLSearchParams();
  body.set('customer', customer);
  body.set('return_url', localizedReturnUrl);
  body.set('locale', stripeLocale());
  if (subscriptionId) {
    body.set('flow_data[type]', 'subscription_cancel');
    body.set('flow_data[subscription_cancel][subscription]', subscriptionId);
    body.set('flow_data[after_completion][type]', 'redirect');
    body.set('flow_data[after_completion][redirect][return_url]', localizedReturnUrl);
  }
  return stripeRequest(env, '/billing_portal/sessions', { method: 'POST', body });
}

// Pins a customer's receipts and invoices to the contract language. Checkout otherwise stamps
// the buyer's browser language on the customer it creates.
export async function pinCustomerLocale(env, stripeCustomerId, sessionLocale) {
  const body = new URLSearchParams();
  body.set('preferred_locales[0]', stripeLocale(purchaseLocale(sessionLocale)));
  return stripeRequest(env, `/customers/${encodeURIComponent(stripeCustomerId)}`, { method: 'POST', body });
}

// The address a buyer corrected. This moves the customer's email only. Stripe's receipt and
// any refund receipt for a payment already made still go to the address typed at Checkout.
export async function updateCustomerEmail(env, stripeCustomerId, email) {
  const body = new URLSearchParams();
  body.set('email', email);
  return stripeRequest(env, `/customers/${encodeURIComponent(stripeCustomerId)}`, { method: 'POST', body });
}

export async function getSubscription(env, subscriptionId) {
  return stripeRequest(env, `/subscriptions/${encodeURIComponent(subscriptionId)}`, { method: 'GET' });
}

// A subscription's price and interval. These are read live when a page renders and never
// stored: the privacy policy's list of what we keep says when a subscription renews, not
// what it costs. A subscription object carries no card or billing-address data.
export function subscriptionPlan(sub) {
  const items = sub?.items?.data;
  if (!Array.isArray(items) || items.length !== 1 || items[0].quantity !== 1) return null;
  const price = items[0].price;
  const unitAmount = price?.unit_amount;
  const interval = price?.recurring?.interval;
  if (!Number.isInteger(unitAmount) || unitAmount <= 0 || price.currency !== 'usd') return null;
  if (interval !== 'year' && interval !== 'month') return null;
  return { unitAmount, interval, taxIncluded: price.tax_behavior === 'inclusive' };
}

// null when the plan can't be read, so a page renders without a price rather than failing.
export async function readSubscriptionPlan(env, subscriptionId) {
  if (!subscriptionId) return null;
  try {
    return subscriptionPlan(await getSubscription(env, subscriptionId));
  } catch {
    console.warn('stripe_plan_read_failed');
    return null;
  }
}

export async function verifyWebhookSignature(rawBody, sigHeader, secret, nowSeconds) {
  if (!rawBody || !sigHeader || !secret) return false;
  const parsed = parseStripeSignature(sigHeader);
  if (!parsed.timestamp || parsed.signatures.length === 0) return false;
  if (Math.abs(nowSeconds - parsed.timestamp) > 300) return false;
  const key = await crypto.subtle.importKey(
    'raw',
    encoder.encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign']
  );
  const signedPayload = `${parsed.timestamp}.${rawBody}`;
  const signature = await crypto.subtle.sign('HMAC', key, encoder.encode(signedPayload));
  const expected = hexEncode(new Uint8Array(signature));
  return parsed.signatures.some((actual) => timingSafeEqual(expected, actual));
}

// When a subscription was bought, in Unix seconds: the start of the withdrawal period.
export function subscriptionPurchasedAt(sub) {
  const start = sub?.start_date ?? sub?.created;
  return Number.isInteger(start) && start > 0 ? start : null;
}

// The paid invoices of one subscription. At the pinned API version an invoice names the
// charge that paid it, which is what a refund is made against.
export async function listPaidSubscriptionInvoices(env, subscriptionId) {
  const query = new URLSearchParams({ subscription: subscriptionId, status: 'paid', limit: '100' });
  const list = await stripeRequest(env, `/invoices?${query}`, { method: 'GET' });
  return Array.isArray(list?.data) ? list.data : [];
}

// A full refund of one charge, or of what is left of it after a part refund: with no amount,
// Stripe refunds exactly the unrefunded remainder. The idempotency key and Stripe's own refusal
// to refund a charge twice both make a repeat of this call refund nothing more. Nothing is sent
// beyond the charge and Stripe's own reason code: the refund is already tied to its charge.
export async function refundChargeInFull(env, { chargeId }) {
  const body = new URLSearchParams();
  body.set('charge', chargeId);
  body.set('reason', 'requested_by_customer');
  try {
    return await stripeRequest(env, '/refunds', {
      method: 'POST',
      body,
      idempotencyKey: `withdrawal-refund-${chargeId}`,
    });
  } catch (error) {
    if (error?.code === 'charge_already_refunded') return { already: true };
    throw error;
  }
}

// Ends a subscription now. Stripe's defaults are the ones wanted: no proration and no final
// invoice. The withdrawal uses it, and so does a cancel for a serious reason that ends today,
// under its own idempotency key.
export async function cancelSubscriptionNow(env, subscriptionId, { idempotencyKey = `withdrawal-cancel-${subscriptionId}` } = {}) {
  return stripeRequest(env, `/subscriptions/${encodeURIComponent(subscriptionId)}`, {
    method: 'DELETE',
    idempotencyKey,
  });
}

// Every subscription on a customer, whatever its status, newest first. The sign-in deletion hold
// pauses and later resumes collection on each one; the first-purchase thank-you reads whether an
// earlier one was ever started.
export async function listCustomerSubscriptions(env, stripeCustomerId) {
  const query = new URLSearchParams({ customer: stripeCustomerId, status: 'all', limit: '100' });
  const list = await stripeRequest(env, `/subscriptions?${query}`, { method: 'GET' });
  return Array.isArray(list?.data) ? list.data : [];
}

// Pauses collection so that any invoice Stripe creates while paused, a renewal included, is
// voided rather than charged. The subscription itself stays as it is.
export async function pauseSubscriptionCollection(env, subscriptionId) {
  const body = new URLSearchParams();
  body.set('pause_collection[behavior]', 'void');
  return stripeRequest(env, `/subscriptions/${encodeURIComponent(subscriptionId)}`, { method: 'POST', body });
}

// The renewal invoices Stripe voided on one subscription since a moment, newest first. A
// paused subscription's renewal lands here instead of being charged.
// The time is compared here rather than sent as a created filter, which Stripe applies to
// wall-clock creation and so misses a renewal raised under a test clock.
export async function listVoidedRenewals(env, subscriptionId, sinceMs) {
  const query = new URLSearchParams({ subscription: subscriptionId, status: 'void', limit: '100' });
  const list = await stripeRequest(env, `/invoices?${query}`, { method: 'GET' });
  return (Array.isArray(list?.data) ? list.data : []).filter((invoice) => (
    invoice.billing_reason === 'subscription_cycle' && Number(invoice.created) * 1000 >= Number(sinceMs)
  ));
}

// Resumes collection. restartAfter names a voided renewal: the subscription is then charged a
// full period now and its period starts now. The idempotency key names that renewal, so a
// repeat of the same restart charges nothing more.
export async function resumeSubscriptionCollection(env, subscription, { restartAfter = '' } = {}) {
  const body = new URLSearchParams();
  body.set('pause_collection', '');
  if (restartAfter) {
    body.set('billing_cycle_anchor', 'now');
    body.set('proration_behavior', 'none');
  }
  return stripeRequest(env, `/subscriptions/${encodeURIComponent(subscription.id)}`, {
    method: 'POST',
    body,
    idempotencyKey: restartAfter ? `deletion-keep-restart-${subscription.id}-${restartAfter}` : '',
  });
}

export function subscriptionPeriodEnd(sub) {
  return sub?.current_period_end ?? sub?.items?.data?.[0]?.current_period_end ?? null;
}

export function subscriptionPeriodStart(sub) {
  return sub?.current_period_start ?? sub?.items?.data?.[0]?.current_period_start ?? null;
}

// Sets an ordinary cancel on a subscription: at the end of its paid period, or at a moment
// before that with no proration, where the months after it are refunded on their own. Setting
// the same end again changes nothing, so a retry is safe.
export async function scheduleSubscriptionCancel(env, subscriptionId, { atPeriodEnd, cancelAt }) {
  const body = new URLSearchParams();
  if (atPeriodEnd) {
    body.set('cancel_at_period_end', 'true');
  } else {
    body.set('cancel_at', String(cancelAt));
    body.set('proration_behavior', 'none');
  }
  return stripeRequest(env, `/subscriptions/${encodeURIComponent(subscriptionId)}`, { method: 'POST', body });
}

// A part refund of one charge: the whole months a cancel leaves unused on a renewal. The
// idempotency key names the renewal invoice, which gets one such refund, ever.
export async function refundChargePart(env, { chargeId, amount, invoiceId }) {
  const body = new URLSearchParams();
  body.set('charge', chargeId);
  body.set('amount', String(amount));
  body.set('reason', 'requested_by_customer');
  try {
    return await stripeRequest(env, '/refunds', {
      method: 'POST',
      body,
      idempotencyKey: `cancel-refund-${invoiceId}`,
    });
  } catch (error) {
    // Refunded in full already, by a withdrawal of the same renewal.
    if (error?.code === 'charge_already_refunded') return { already: true };
    throw error;
  }
}

// One charge, for how much of it is already refunded (`amount_refunded`, in cents).
export async function getCharge(env, chargeId) {
  return stripeRequest(env, `/charges/${encodeURIComponent(chargeId)}`, { method: 'GET' });
}

// A part refund of one charge when a sign-in closes in a renewed annual year: the whole months
// left on its renewal, as a cancel would refund them. The idempotency key names the renewal
// invoice, which gets one such refund, ever.
export async function refundChargeAtDeletion(env, { chargeId, amount, invoiceId }) {
  const body = new URLSearchParams();
  body.set('charge', chargeId);
  body.set('amount', String(amount));
  body.set('reason', 'requested_by_customer');
  return stripeRequest(env, '/refunds', { method: 'POST', body, idempotencyKey: `deletion-refund-${invoiceId}` });
}

export async function deleteStripeCustomer(env, stripeCustomerId) {
  try {
    const response = await fetch(`${STRIPE_API_BASE}/customers/${encodeURIComponent(stripeCustomerId)}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${env.STRIPE_SECRET_KEY}`, 'Stripe-Version': STRIPE_API_VERSION },
    });
    if (response.status === 404) return { state: 'absent' };
    if (!response.ok) return { state: 'retryable' };
    const body = await response.json().catch(() => null);
    return body?.deleted === true ? { state: 'deleted' } : { state: 'retryable' };
  } catch {
    return { state: 'retryable' };
  }
}

async function stripeRequest(env, path, { method, body = null, idempotencyKey = '' }) {
  const headers = {
    Authorization: `Bearer ${env.STRIPE_SECRET_KEY}`,
    'Stripe-Version': STRIPE_API_VERSION,
    'Content-Type': 'application/x-www-form-urlencoded',
  };
  const init = { method, headers };
  if (body) {
    init.body = body.toString();
  }
  if (idempotencyKey) headers['Idempotency-Key'] = idempotencyKey;
  const response = await fetch(`${STRIPE_API_BASE}${path}`, init);
  if (!response.ok) {
    const error = new Error(`stripe request failed: ${response.status}`);
    error.status = response.status;
    const detail = await response.json().catch(() => null);
    if (typeof detail?.error?.code === 'string') error.code = detail.error.code;
    throw error;
  }
  return response.json();
}

function parseStripeSignature(sigHeader) {
  const out = { timestamp: null, signatures: [] };
  for (const part of sigHeader.split(',')) {
    const [key, value] = part.split('=', 2);
    if (key === 't') {
      const timestamp = Number(value);
      if (Number.isInteger(timestamp)) out.timestamp = timestamp;
    } else if (key === 'v1' && value) {
      out.signatures.push(value);
    }
  }
  return out;
}

function hexEncode(bytes) {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
}
