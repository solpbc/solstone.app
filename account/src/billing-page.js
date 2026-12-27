import { t } from '../../i18n/account.mjs';

// The one billing place: every paid service on the sign-in, with its price and one state line,
// and one way into Stripe's billing portal. Price and interval come live from each subscription
// at render and are never stored. The withdrawal link can also use paid invoices to check
// a renewed year. Card details, receipts and billing address stay at Stripe.

import { hashKey, timingSafeEqual } from './crypto.js';
import { getEntitlement, listStripeCustomersByAccount } from './db.js';
import { serviceStripeCustomer } from './stripe-customers.js';
import { billingEntryState, renderBilling } from './html.js';
import { forbidden, originAllowed } from './index.js';
import { SPL_HOSTED_SERVICE, splSalesRetired } from './relay-grant.js';
import {
  loadMenuContext,
  noStore,
  requireSignedInSession,
  signedInHtml,
  signedInRedirect,
} from './settings.js';
import { SME_HOSTED_SERVICE } from './sme-entitlement.js';
import { SME_SERVICE_PATH } from './sme-service.js';
import { SPB_HOSTED_SERVICE } from './spb-entitlement.js';
import { SPP_HOSTED_SERVICE } from './spp-entitlement.js';
import { SPP_SERVICE_PATH, sppOnSale } from './spp-service.js';
import { createPortalSession, readSubscriptionPlan } from './stripe.js';
import { cancelContractHref } from './cancel-contract.js';
import { WITHDRAWAL_SERVICES, billingEntryView, cancelOffered } from './withdrawal.js';

const BILLING_PATH = '/billing';
const PORTAL_RETURN_URL = `https://services.solstone.app${BILLING_PATH}`;

// The paid services, in the order the home page lists them.
export function billingServices() {
  return Object.freeze([
    { service: SPL_HOSTED_SERVICE, name: t('account.billing.privatenetwork'), href: '/private-network' },
    { service: SPB_HOSTED_SERVICE, name: t('account.enable.encryptedbackup'), href: '/services/backup' },
    { service: SME_HOSTED_SERVICE, name: 'solstone.me', href: SME_SERVICE_PATH },
    { service: SPP_HOSTED_SERVICE, name: t('account.enable.confidentialprocessing'), href: SPP_SERVICE_PATH },
  ]);
}

// A stopped subscription shows no price, so only a live one is read.
const PRICED_STATES = new Set(['renews', 'stopping', 'past_due']);

// The plan behind a service page's "renews on DATE at PRICE" line: only a paid subscription
// that is set to renew has one worth reading.
export async function renewalPlan(env, entitlement) {
  if (billingEntryState(entitlement) !== 'renews' || entitlement.current_period_end == null) return null;
  return readSubscriptionPlan(env, entitlement.source_ref);
}

export async function handleBilling(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  const accountId = session.account_id;
  const services = billingServices();
  const [menu, customers, csrf, ...entitlements] = await Promise.all([
    loadMenuContext(env, accountId, nowMs),
    listStripeCustomersByAccount(env.DB, { accountId }),
    csrfToken(env),
    ...services.map(({ service }) => getEntitlement(env.DB, { accountId, service })),
  ]);
  const nowSeconds = Math.floor(nowMs / 1000);
  const entries = await Promise.all(services.map(async (def, index) => {
    const entitlement = entitlements[index];
    const state = billingEntryState(entitlement);
    if (!state) return null;
    const retiredRelay = def.service === SPL_HOSTED_SERVICE && splSalesRetired(env);
    // Before confidential processing is on sale, a scout's complimentary row stays off this page,
    // as it always has. A paid one always shows.
    if (def.service === SPP_HOSTED_SERVICE && entitlement.source !== 'stripe' && !sppOnSale(env)) return null;
    const { plan, withdrawal } = await billingEntryView(env, entitlement, {
      priced: !retiredRelay && PRICED_STATES.has(state),
      readPlan: readSubscriptionPlan,
    }, nowSeconds);
    // Each paid subscription carries its own way to the cancel function ('' with the rules off).
    const slug = WITHDRAWAL_SERVICES.find((service) => service.service === def.service)?.slug;
    const cancelContract = await cancelOffered(env, entitlement) ? cancelContractHref(env, slug) : '';
    const name = retiredRelay && entitlement.source === 'stripe' ? t('account.billing.privatenetworksubscription') : def.name;
    return { ...def, name, entitlement, state, plan, withdrawal, cancelContract, retiredRelay };
  }));
  const url = new URL(req.url);
  return signedInHtml(renderBilling({
    entries: entries.filter(Boolean),
    hasCustomer: customers.length > 0,
    separateCustomers: customers.length > 1,
    csrf,
    flash: { billing: url.searchParams.get('billing') || '' },
    menu,
    nowSeconds,
    cancelContract: cancelContractHref(env),
  }));
}

export async function handleBillingManage(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());

  const accountId = guard.session.account_id;
  const service = form.get('service');
  let portal;
  try {
    let customer;
    if (service) {
      if (!billingServices().some(entry => entry.service === service)) return signedInRedirect(BILLING_PATH);
      const result = await serviceStripeCustomer(env, { accountId, service });
      if (result.entitlement?.source === 'stripe' && result.entitlement.source_ref) customer = result.customer;
    } else {
      const customers = await listStripeCustomersByAccount(env.DB, { accountId });
      if (customers.length > 1) return signedInRedirect(BILLING_PATH);
      customer = customers[0];
    }
    if (!customer) return signedInRedirect(`${BILLING_PATH}?billing=missing`);
    portal = await createPortalSession(env, {
      customer: customer.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
    });
  } catch {
    return signedInRedirect(`${BILLING_PATH}?billing=error`);
  }
  if (!portal?.url) return signedInRedirect(`${BILLING_PATH}?billing=error`);
  return signedInRedirect(portal.url);
}

async function csrfToken(env) {
  return hashKey('csrf', 'account', env);
}

async function validCsrf(form, env) {
  if (!form) return false;
  const expected = await csrfToken(env);
  return timingSafeEqual(form.get('csrf')?.toString() || '', expected);
}

async function safeForm(req) {
  try {
    return await req.formData();
  } catch {
    return null;
  }
}
