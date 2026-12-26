import { hashKey, timingSafeEqual } from './crypto.js';
import {
  getEntitlement,
  getSmeJournalUpdateRefusedByAccount,
} from './db.js';
import { renderNotFound, renderPaidReturn, renderServicesSme } from './html.js';
import { forbidden, html, originAllowed } from './index.js';
import {
  loadMenuContext,
  noStore,
  requireSignedInSession,
  signedInHtml,
  readOperationReceipt,
  signedInRedirect,
} from './settings.js';
import { SME_HOSTED_SERVICE } from './sme-entitlement.js';
import { SME_SERVICE_PATH, smeOnSale } from './sme-service.js';
import { createPortalSession } from './stripe.js';
import { serviceStripeCustomer } from './stripe-customers.js';
import { startServiceCheckout, turnOnReturn } from './service-checkout.js';
import { subscriptionRulesOn } from './subscription-rules.js';
import { withdrawalOn } from './withdrawal-rules.js';
import { cancelContractHref, cancelContractRedirect } from './cancel-contract.js';
import { billingView, cancelOffered } from './withdrawal.js';

const PUBLIC_ORIGIN = 'https://services.solstone.app';
const PORTAL_RETURN_URL = `${PUBLIC_ORIGIN}${SME_SERVICE_PATH}`;

export async function handleServicesSme(req, env) {
  // Not on sale yet: the page does not exist, exactly as if the route were absent.
  if (!smeOnSale(env)) return noStore(html(renderNotFound(), { status: 404 }));
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  const url = new URL(req.url);
  const [menu, entitlement, csrf, refusedRows] = await Promise.all([
    loadMenuContext(env, session.account_id, nowMs),
    getEntitlement(env.DB, { accountId: session.account_id, service: SME_HOSTED_SERVICE }),
    csrfToken(env),
    getSmeJournalUpdateRefusedByAccount(env.DB, session.account_id),
  ]);
  const journalUpdateNotice = Array.isArray(refusedRows) && refusedRows.some(
    (refusedAt) => typeof refusedAt === 'number' && refusedAt > nowMs - 7 * 86400000
  );
  // A different email may be signed in. Never send a receipt back to a purchase offer.
  if (url.searchParams.get('receipt') === '1' && !(entitlement?.source === 'stripe' && ['active', 'past_due'].includes(entitlement.status))) {
    return signedInRedirect('/billing?billing=return');
  }
  if (url.searchParams.get('checkout') === 'success') {
    const state = await turnOnReturn(env, { tag: 'sme', accountId: session.account_id, entitlement, nowMs });
    if (state) return signedInHtml(renderPaidReturn({ tag: 'sme', state }));
  }
  return signedInHtml(renderServicesSme({
    entitlement,
    ...await billingView(env, entitlement),
    cancelContract: cancelContractHref(env, 'solstone-me'),
    cancelOffered: await cancelOffered(env, entitlement),
    startNowBox: withdrawalOn(env),
    keyInfo: subscriptionRulesOn(env),
    csrf,
    flash: {
      checkout: url.searchParams.get('checkout') || '',
      billing: url.searchParams.get('billing') || '',
      withdrawal: url.searchParams.get('withdrawal') === 'missing' ? 'missing' : '',
      ...await readOperationReceipt(env, guard, url),
    },
    menu,
    journalUpdateNotice,
  }));
}

export async function handleSmeCheckout(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());
  return signedInRedirect(await startServiceCheckout(env, {
    tag: 'sme',
    accountId: guard.session.account_id,
    form,
    nowMs: guard.nowMs,
  }));
}

export async function handleSmePortal(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());

  let portal;
  try {
    const { customer } = await serviceStripeCustomer(env, { accountId: guard.session.account_id, service: SME_HOSTED_SERVICE });
    if (!customer) return signedInRedirect(`${SME_SERVICE_PATH}?billing=missing`);
    portal = await createPortalSession(env, {
      customer: customer.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
    });
  } catch {
    return signedInRedirect(`${SME_SERVICE_PATH}?billing=error`);
  }
  if (!portal?.url) return signedInRedirect(`${SME_SERVICE_PATH}?billing=error`);
  return signedInRedirect(portal.url);
}

export async function handleSmeCancel(req, env) {
  const moved = cancelContractRedirect(env, 'solstone-me');
  if (moved) return moved;
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());

  let portal;
  try {
    const { customer, entitlement } = await serviceStripeCustomer(env, { accountId: guard.session.account_id, service: SME_HOSTED_SERVICE });
    if (!customer || entitlement?.source !== 'stripe' || !entitlement.source_ref) {
      return signedInRedirect(`${SME_SERVICE_PATH}?billing=missing`);
    }
    portal = await createPortalSession(env, {
      customer: customer.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
      subscriptionId: entitlement.source_ref,
    });
  } catch {
    return signedInRedirect(`${SME_SERVICE_PATH}?billing=error`);
  }
  if (!portal?.url) return signedInRedirect(`${SME_SERVICE_PATH}?billing=error`);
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
