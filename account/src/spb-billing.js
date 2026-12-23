import { hashKey, timingSafeEqual } from './crypto.js';
import { getEntitlement, getStripeCustomerByAccount } from './db.js';
import { renderPaidReturn, renderServicesSpb } from './html.js';
import { forbidden, originAllowed } from './index.js';
import {
  loadMenuContext,
  noStore,
  requireSignedInSession,
  signedInHtml,
  signedInRedirect,
} from './settings.js';
import { createPortalSession } from './stripe.js';
import { startServiceCheckout, turnOnReturn } from './service-checkout.js';
import { subscriptionRulesOn } from './subscription-rules.js';
import { withdrawalOn } from './withdrawal-rules.js';
import { cancelContractHref, cancelContractRedirect } from './cancel-contract.js';
import { billingView, cancelOffered } from './withdrawal.js';
import { isSpbEntitledToServe, SPB_HOSTED_SERVICE as SERVICE } from './spb-entitlement.js';
import { loadServicesSpbBackupData } from './spb-erase-page.js';

const PUBLIC_ORIGIN = 'https://services.solstone.app';
const SPB_SERVICE_PATH = '/services/backup';
const PORTAL_RETURN_URL = `${PUBLIC_ORIGIN}${SPB_SERVICE_PATH}`;

export async function handleServicesSpb(req, env) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  const url = new URL(req.url);
  const restoreIntent = url.searchParams.get('intent') === 'restore';
  const restoreCheckout = url.searchParams.get('checkout') === 'success' && restoreIntent;
  const [menu, entitlement, csrf, backupData] = await Promise.all([
    loadMenuContext(env, session.account_id, nowMs),
    getEntitlement(env.DB, { accountId: session.account_id, service: SERVICE }),
    csrfToken(env),
    loadServicesSpbBackupData(env.DB, session.account_id, nowMs),
  ]);
  if (url.searchParams.get('checkout') === 'success' && !restoreIntent) {
    const state = await turnOnReturn(env, { tag: 'spb', accountId: session.account_id, entitlement, nowMs });
    if (state) return signedInHtml(renderPaidReturn({ tag: 'spb', state }));
  }
  return signedInHtml(renderServicesSpb({
    entitlement,
    serving: isSpbEntitledToServe(entitlement, Math.floor(nowMs / 1000), env),
    ...await billingView(env, entitlement),
    cancelContract: cancelContractHref(env, 'backup'),
    cancelOffered: await cancelOffered(env, entitlement),
    startNowBox: withdrawalOn(env),
    keyInfo: subscriptionRulesOn(env),
    csrf,
    flash: {
      checkout: url.searchParams.get('checkout') || '',
      billing: url.searchParams.get('billing') || '',
      withdrawal: url.searchParams.get('withdrawal') || '',
      renewed: subscriptionRulesOn(env) ? url.searchParams.get('renewed') || '' : '',
    },
    menu,
    restoreIntent,
    restoreCheckout,
    ...backupData,
  }));
}

export async function handleSpbCheckout(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());
  return signedInRedirect(await startServiceCheckout(env, {
    tag: 'spb',
    accountId: guard.session.account_id,
    form,
    nowMs: guard.nowMs,
    restoreIntent: form.get('intent')?.toString() === 'restore',
  }));
}

export async function handleSpbPortal(req, env) {
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());

  const customerRow = await getStripeCustomerByAccount(env.DB, { accountId: guard.session.account_id });
  if (!customerRow) return signedInRedirect(`${SPB_SERVICE_PATH}?billing=missing`);
  let portal;
  try {
    portal = await createPortalSession(env, {
      customer: customerRow.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
    });
  } catch {
    return signedInRedirect(`${SPB_SERVICE_PATH}?billing=error`);
  }
  if (!portal?.url) return signedInRedirect(`${SPB_SERVICE_PATH}?billing=error`);
  return signedInRedirect(portal.url);
}

export async function handleSpbCancel(req, env) {
  const moved = cancelContractRedirect(env, 'backup');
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
    return signedInRedirect(`${SPB_SERVICE_PATH}?billing=missing`);
  }
  let portal;
  try {
    portal = await createPortalSession(env, {
      customer: customerRow.stripe_customer_id,
      returnUrl: PORTAL_RETURN_URL,
      subscriptionId: entitlement.source_ref,
    });
  } catch {
    return signedInRedirect(`${SPB_SERVICE_PATH}?billing=error`);
  }
  if (!portal?.url) return signedInRedirect(`${SPB_SERVICE_PATH}?billing=error`);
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
