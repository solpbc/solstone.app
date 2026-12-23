import { hashKey, timingSafeEqual } from './crypto.js';
import {
  deleteSppBinding,
  getEntitlement,
  listSppBindingsWithDates,
  getStripeCustomerByAccount,
} from './db.js';
import { renderPaidReturn, renderServicesSpp } from './html.js';
import { forbidden, originAllowed } from './index.js';
import {
  loadMenuContext,
  noStore,
  requireSignedInSession,
  signedInHtml,
  signedInRedirect,
} from './settings.js';
import { SPP_HOSTED_SERVICE as SERVICE, isSppEntitledToServe } from './spp-entitlement.js';
import { INSTANCE_ID_REGEX } from './enable-constants.js';
import { SPP_SERVICE_PATH, sppOnSale, sppPlanTerms } from './spp-service.js';
import { createPortalSession } from './stripe.js';
import { startServiceCheckout, turnOnReturn } from './service-checkout.js';
import { subscriptionRulesOn } from './subscription-rules.js';
import { withdrawalOn } from './withdrawal-rules.js';
import { cancelContractHref, cancelContractRedirect } from './cancel-contract.js';
import { billingView, cancelOffered } from './withdrawal.js';

const PUBLIC_ORIGIN = 'https://services.solstone.app';
const PORTAL_RETURN_URL = `${PUBLIC_ORIGIN}${SPP_SERVICE_PATH}`;

// The signed-in confidential processing page. Before the service is on sale it reads exactly as
// it did for scouts; once on sale it carries the price, billing and the withdraw door.
export async function handleServicesSpp(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  const url = new URL(req.url);
  const onSale = sppOnSale(env);
  const [menu, entitlement, csrf, journals] = await Promise.all([
    loadMenuContext(env, session.account_id, nowMs),
    getEntitlement(env.DB, { accountId: session.account_id, service: SERVICE }),
    csrfToken(env),
    listSppBindingsWithDates(env.DB, session.account_id),
  ]);
  if (!onSale) return signedInHtml(renderServicesSpp({ entitlement, menu }));
  if (url.searchParams.get('checkout') === 'success') {
    const state = await turnOnReturn(env, { tag: 'spp', accountId: session.account_id, entitlement, nowMs });
    if (state) return signedInHtml(renderPaidReturn({ tag: 'spp', state }));
  }
  return signedInHtml(renderServicesSpp({
    entitlement,
    serving: isSppEntitledToServe(entitlement, Math.floor(nowMs / 1000), env),
    journals: entitlement?.source === 'stripe' ? journals : [],
    ...await billingView(env, entitlement),
    cancelContract: cancelContractHref(env, 'confidential-processing'),
    cancelOffered: await cancelOffered(env, entitlement),
    onSale,
    startNowBox: withdrawalOn(env),
    keyInfo: subscriptionRulesOn(env),
    csrf,
    flash: {
      checkout: url.searchParams.get('checkout') || '',
      billing: url.searchParams.get('billing') || '',
      withdrawal: url.searchParams.get('withdrawal') || '',
      renewed: subscriptionRulesOn(env) ? url.searchParams.get('renewed') || '' : '',
      journal: url.searchParams.get('journal') || '',
    },
    menu,
    planTerms: sppPlanTerms(env),
  }));
}

export async function handleSppCheckout(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());
  return signedInRedirect(await startServiceCheckout(env, {
    tag: 'spp',
    accountId: guard.session.account_id,
    form,
    nowMs: guard.nowMs,
  }));
}

export async function handleSppPortal(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());

  const customerRow = await getStripeCustomerByAccount(env.DB, { accountId: guard.session.account_id });
  if (!customerRow) return signedInRedirect(`${SPP_SERVICE_PATH}?billing=missing`);
  let portal;
  try {
    portal = await createPortalSession(env, {
      customer: customerRow.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
    });
  } catch {
    return signedInRedirect(`${SPP_SERVICE_PATH}?billing=error`);
  }
  if (!portal?.url) return signedInRedirect(`${SPP_SERVICE_PATH}?billing=error`);
  return signedInRedirect(portal.url);
}

// Its own cancel door: Stripe's cancel flow for this subscription, which ends it at the end of
// the paid period.
export async function handleSppCancel(req, env) {
  const moved = cancelContractRedirect(env, 'confidential-processing');
  if (moved) return moved;
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());

  const [customerRow, entitlement] = await Promise.all([
    getStripeCustomerByAccount(env.DB, { accountId: guard.session.account_id }),
    getEntitlement(env.DB, { accountId: guard.session.account_id, service: SERVICE }),
  ]);
  if (!customerRow || entitlement?.source !== 'stripe' || !entitlement.source_ref) {
    return signedInRedirect(`${SPP_SERVICE_PATH}?billing=missing`);
  }
  let portal;
  try {
    portal = await createPortalSession(env, {
      customer: customerRow.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
      subscriptionId: entitlement.source_ref,
    });
  } catch {
    return signedInRedirect(`${SPP_SERVICE_PATH}?billing=error`);
  }
  if (!portal?.url) return signedInRedirect(`${SPP_SERVICE_PATH}?billing=error`);
  return signedInRedirect(portal.url);
}

// The owner releases a journal from their subscription, so another journal can be turned on in
// its place. The released journal's credential stops working at once.
export async function handleSppRelease(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());
  const instance = form.get('instance')?.toString() || '';
  if (!INSTANCE_ID_REGEX.test(instance)) return signedInRedirect(`${SPP_SERVICE_PATH}?journal=missing`);
  const released = await deleteSppBinding(env.DB, { accountId: guard.session.account_id, instanceId: instance });
  return signedInRedirect(`${SPP_SERVICE_PATH}?journal=${released ? 'released' : 'missing'}`);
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
