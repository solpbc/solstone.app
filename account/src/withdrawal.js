import { english, SOURCE_LOCALE, t as rawT, withdrawalLocale } from '../../i18n/account.mjs';
const t = (id, values) => english(() => rawT(id, values));

// Withdrawal from a paid subscription within 14 days of buying it: the owner's own page, one
// confirm, and then, in this order, the withdrawal recorded, the service ended, and an emailed
// acknowledgement, none of which waits on Stripe. The full refund and the immediate end of the
// Stripe subscription follow, and retry until they land. It sits beside the ordinary cancel:
// Stripe's billing portal, or with the subscription rules on the cancel function
// (cancel-contract.js), and stays open while a cancel is pending.
//
// The page carries a signed statement of exactly what it showed the owner (the subscription, its
// price and when it was bought), so the confirm records and acknowledges that without a Stripe
// call. Ownership and the purchase are checked against Stripe when the withdrawal is finished;
// a withdrawal that cannot be finished reaches a person.

import { renewalPlan } from './billing-page.js';
import { reconcileForService } from './billing.js';
import { base64UrlDecode, base64UrlEncode, hashKey, hashWithPepper, scopedHmac, timingSafeEqual } from './crypto.js';
import {
  claimSubscriptionWithdrawal,
  claimSubscriptionWithdrawalAck,
  claimSubscriptionWithdrawalAlert,
  getEntitlement,
  listStripeCustomersByAccount,
  getSubscriptionWithdrawal,
  getUnfinishedWithdrawalFor,
  markSubscriptionWithdrawalCompleted,
  releaseSubscriptionWithdrawalAck,
  releaseSubscriptionWithdrawalAlert,
  selectUnfinishedSubscriptionWithdrawals,
} from './db.js';
import { sendOperatorAlertEmail, sendRenewalNoticeEmail } from './email.js';
import { renderNotFound, renderWithdrawal } from './html.js';
import { forbidden, html, originAllowed } from './index.js';
import { SPL_HOSTED_SERVICE } from './relay-grant.js';
import { renderWithdrawalAck, resolvePrimaryAddress } from './renewal-notices.js';
import {
  RENEWAL_TOLERANCE_SECONDS,
  cancelEnds,
  invoicesToRefund,
  renewalInvoice,
  renewalStart,
  windowNeedsInvoices,
  withdrawalWindowStart,
} from './renewed-year.js';
import {
  loadMenuContext,
  noStore,
  requireSignedInSession,
  signedInHtml,
  operationReceipt,
  signedInRedirect,
} from './settings.js';
import { SME_HOSTED_SERVICE } from './sme-entitlement.js';
import { subscriptionRulesOn } from './subscription-rules.js';
import { SME_SERVICE_PATH } from './sme-service.js';
import { SPB_HOSTED_SERVICE } from './spb-entitlement.js';
import { SPP_HOSTED_SERVICE } from './spp-entitlement.js';
import { SPP_SERVICE_PATH } from './spp-service.js';
import {
  cancelSubscriptionNow,
  getSubscription,
  listPaidSubscriptionInvoices,
  refundChargeInFull,
  subscriptionPlan,
  subscriptionPurchasedAt,
} from './stripe.js';
import { withdrawalOn, withdrawalRuleShown, withdrawalUntil } from './withdrawal-rules.js';

export const WITHDRAWAL_PATH = '/billing/withdraw';

// The paid services a withdrawal can be made from, each with the page its door is on.
export const WITHDRAWAL_SERVICES = Object.freeze([
  { slug: 'private-network', service: SPL_HOSTED_SERVICE, tag: 'spl', name: t('account.withdrawal.privatenetwork'), path: '/private-network' },
  { slug: 'backup', service: SPB_HOSTED_SERVICE, tag: 'spb', name: t('account.withdrawal.encryptedbackup'), path: '/services/backup' },
  { slug: 'solstone-me', service: SME_HOSTED_SERVICE, tag: 'sme', name: 'solstone.me', path: SME_SERVICE_PATH },
  { slug: 'confidential-processing', service: SPP_HOSTED_SERVICE, tag: 'spp', name: t('account.withdrawal.confidentialprocessing'), path: SPP_SERVICE_PATH },
]);

const BY_SLUG = new Map(WITHDRAWAL_SERVICES.map((def) => [def.slug, def]));
const BY_SERVICE = new Map(WITHDRAWAL_SERVICES.map((def) => [def.service, def]));

// How long the page's signed statement stays good for a confirm.
const STATEMENT_TTL_MS = 60 * 60 * 1000;
// A submitted withdrawal is retried by the schedule for this long.
const RECOVERY_WINDOW_MS = 30 * 86400 * 1000;
// A person is alerted again if a withdrawal is still unfinished after this long.
const STUCK_AFTER_MS = 48 * 3600 * 1000;
const ALERT_ADDRESS = 'support@solstone.app';

export function withdrawalPathFor(service) {
  const def = BY_SERVICE.get(service);
  return def ? `${WITHDRAWAL_PATH}/${def.slug}` : null;
}

// What a service page and the billing page show about a subscription: its renewal price, and
// the withdraw door while the period runs. With the door off this is exactly the renewal lookup
// the pages made before, and nothing more is read.
//
// The door is shown whether or not a cancel is pending, and when the page's Stripe read fails
// (then with no date): it must stay available for the whole period, and the withdraw page itself
// says so if the period turns out to be over. `purchasedAt` is given only while the door may
// still restate the rule with its date.
export async function billingView(env, entitlement, nowSeconds = Math.floor(Date.now() / 1000)) {
  if (!withdrawalOn(env) || !withdrawable(entitlement)) return { plan: await renewalPlan(env, entitlement), withdrawal: null };
  const sub = await readSubscription(env, entitlement.source_ref);
  const renews = !entitlement.cancel_at_period_end && entitlement.status === 'active' && entitlement.current_period_end != null;
  return { plan: renews && sub ? subscriptionPlan(sub) : null, withdrawal: await door(env, entitlement, sub, nowSeconds) };
}

// The billing page's price and door for one paid service, from one read of its subscription.
export async function billingEntryView(env, entitlement, { priced, readPlan }, nowSeconds) {
  if (!withdrawalOn(env) || !withdrawable(entitlement)) {
    return { plan: priced ? await readPlan(env, entitlement.source_ref) : null, withdrawal: null };
  }
  const sub = await readSubscription(env, entitlement.source_ref);
  return { plan: priced && sub ? subscriptionPlan(sub) : null, withdrawal: await door(env, entitlement, sub, nowSeconds) };
}

// The window counts from the purchase or, in a renewed annual year, from when the renewal was
// paid. A renewal not yet paid opens no window, and one whose invoices didn't load shows the door
// with no date, as a failed subscription read does. A renewed year's door also says so, with what
// its renewal paid, from the same read of the invoices.
async function door(env, entitlement, sub, nowSeconds) {
  const path = withdrawalPathFor(entitlement.service);
  if (!sub) return { path, purchasedAt: null };
  let invoices = null;
  if (windowNeedsInvoices(env, sub)) {
    invoices = await readPaidInvoices(env, entitlement.source_ref);
    if (!invoices) return { path, purchasedAt: null };
  }
  const purchasedAt = withdrawalWindowStart(env, sub, invoices);
  const until = withdrawalUntil(purchasedAt);
  if (until == null || nowSeconds >= until) return null;
  const shown = withdrawalRuleShown(purchasedAt, nowSeconds) ? purchasedAt : null;
  // A cancel already made has had its choice; the pointer beside the label is for the choice ahead.
  const cancelPending = Boolean(entitlement.cancel_at_period_end || sub.cancel_at);
  if (!invoices) return { path, purchasedAt: shown, cancelPending };
  const paid = renewalInvoice(invoices, renewalStart(sub))?.amount_paid ?? null;
  return { path, purchasedAt: shown, renewed: true, renewalPaid: paid, cancelPending };
}

async function readPaidInvoices(env, subscriptionRef) {
  try {
    return await listPaidSubscriptionInvoices(env, subscriptionRef);
  } catch {
    console.warn('stripe_invoice_read_failed');
    return null;
  }
}

async function readSubscription(env, subscriptionRef) {
  try {
    return await getSubscription(env, subscriptionRef);
  } catch {
    console.warn('stripe_plan_read_failed');
    return null;
  }
}

// A paid subscription on one of the services a withdrawal or a cancel can be made from.
export function withdrawable(entitlement) {
  return entitlement?.source === 'stripe'
    && typeof entitlement.source_ref === 'string'
    && entitlement.source_ref.startsWith('sub_')
    && (entitlement.status === 'active' || entitlement.status === 'past_due')
    && BY_SERVICE.has(entitlement.service);
}

// Whether a service page or its billing entry shows "cancel contracts here": with the rules on,
// while there is a paid subscription and no withdrawal from it is recorded, so it goes when the
// door does.
export async function cancelOffered(env, entitlement) {
  if (!subscriptionRulesOn(env) || !withdrawable(entitlement)) return false;
  return !await getSubscriptionWithdrawal(env.DB, { subscriptionRef: entitlement.source_ref });
}

export async function handleWithdrawalPage(req, env, slug) {
  const def = BY_SLUG.get(slug);
  if (!withdrawalOn(env) || !def) return noStore(html(renderNotFound(), { status: 404 }));
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  const accountId = session.account_id;
  const [menu, entitlement, csrf, primaryEmail, pending] = await Promise.all([
    loadMenuContext(env, accountId, nowMs),
    getEntitlement(env.DB, { accountId, service: def.service }),
    csrfToken(env),
    resolvePrimaryAddress(env, accountId),
    getUnfinishedWithdrawalFor(env.DB, { accountId, service: def.service }),
  ]);
  const flash = new URL(req.url).searchParams.get('withdrawal') || '';
  const base = { def, menu, csrf, primaryEmail };

  // A withdrawal already on record is reported on, never offered again.
  if (pending) {
    return signedInHtml(renderWithdrawal({ ...base, state: flash === 'error' ? 'failed' : 'finishing', submittedAt: pending.submitted_at }));
  }
  if (!withdrawable(entitlement)) return signedInHtml(renderWithdrawal({ ...base, state: 'none' }));

  const sub = await readSubscription(env, entitlement.source_ref);
  const plan = sub ? subscriptionPlan(sub) : null;
  // `purchasedAt` is when the window opened: the purchase, or the renewal of a renewed year.
  const invoices = sub && windowNeedsInvoices(env, sub) ? await readPaidInvoices(env, entitlement.source_ref) : null;
  if (sub && windowNeedsInvoices(env, sub) && !invoices) return signedInHtml(renderWithdrawal({ ...base, state: 'unavailable' }));
  const purchasedAt = sub ? withdrawalWindowStart(env, sub, invoices) : null;
  // A renewal not yet paid has opened no window, and the purchase's closed long ago.
  if (sub && plan && invoices && purchasedAt == null) {
    return signedInHtml(renderWithdrawal({ ...base, state: 'closed', purchasedAt: subscriptionPurchasedAt(sub), renewed: false }));
  }
  if (!sub || !plan || purchasedAt == null) return signedInHtml(renderWithdrawal({ ...base, state: 'unavailable' }));
  const boughtAt = subscriptionPurchasedAt(sub);
  const renewed = purchasedAt !== boughtAt;
  const nowSeconds = Math.floor(nowMs / 1000);
  if (nowSeconds >= withdrawalUntil(purchasedAt)) {
    // What a cancel made now would refund, which the renewed year's closed page speaks of.
    const monthsLeft = renewed ? cancelEnds(env, sub, nowSeconds).earliest.monthsLeft : 0;
    return signedInHtml(renderWithdrawal({ ...base, state: 'closed', purchasedAt, renewed, monthsLeft }));
  }
  const statement = await signStatement(env, accountId, {
    subscriptionRef: entitlement.source_ref,
    purchasedAt,
    renewed,
    boughtAt,
    unitAmount: plan.unitAmount,
    interval: plan.interval,
    issuedAt: nowMs,
  });
  return signedInHtml(renderWithdrawal({
    ...base,
    state: 'open',
    purchasedAt,
    renewed,
    boughtAt,
    ruleShown: withdrawalRuleShown(purchasedAt, nowSeconds),
    plan,
    statement,
  }));
}

export async function handleWithdrawalConfirm(req, env, ctx, slug) {
  const def = BY_SLUG.get(slug);
  if (!withdrawalOn(env) || !def) return noStore(html(renderNotFound(), { status: 404 }));
  if (!originAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const form = await safeForm(req);
  if (!await validCsrf(form, env)) return noStore(forbidden());
  const accountId = guard.session.account_id;
  const nowMs = guard.nowMs;
  const pagePath = `${WITHDRAWAL_PATH}/${def.slug}`;

  const entitlement = await getEntitlement(env.DB, { accountId, service: def.service });
  let record = withdrawable(entitlement)
    ? await getSubscriptionWithdrawal(env.DB, { subscriptionRef: entitlement.source_ref })
    : await getUnfinishedWithdrawalFor(env.DB, { accountId, service: def.service });
  if (record && record.account_id !== accountId) return signedInRedirect(`${def.path}?withdrawal=missing`);

  const shown = await verifyStatement(env, accountId, form.get('statement')?.toString() || '', nowMs);
  let statement = null;
  if (!record) {
    if (!withdrawable(entitlement)) return signedInRedirect(`${def.path}?withdrawal=missing`);
    // Recorded from what we hold and what the page showed, with no Stripe call.
    statement = shown;
    if (!statement || statement.subscriptionRef !== entitlement.source_ref) return signedInRedirect(pagePath);
    if (Math.floor(nowMs / 1000) >= withdrawalUntil(statement.purchasedAt)) return signedInRedirect(pagePath);
    record = await claimSubscriptionWithdrawal(env.DB, {
      subscriptionRef: statement.subscriptionRef,
      accountId,
      service: def.service,
      purchasedAt: statement.purchasedAt,
      nowMs,
    });
    if (!record || record.account_id !== accountId) return signedInRedirect(`${def.path}?withdrawal=missing`);
  }

  // A repeat confirmation can retry delivery. Only use its language for the same purchase.
  const locale = shown?.subscriptionRef === record.subscription_ref && shown.purchasedAt === record.purchased_at
    ? shown.locale : SOURCE_LOCALE;
  const outcome = await completeWithdrawal(env, ctx, record, { nowMs, statement, locale });
  if (!outcome.completed) return signedInRedirect(`${pagePath}?withdrawal=error`);
  // A renewed year's notice names the renewal it refunds, from the statement the page showed.
  const fields = { withdrawal: outcome.acknowledged ? 'done' : 'done_unsent' };
  if (shown?.renewed && shown.subscriptionRef === record.subscription_ref) fields.renewed = String(record.purchased_at);
  return operationReceipt(env, guard, def.path, fields);
}

// Finishes a recorded withdrawal, as far as it has not got yet. Safe to run again at any point:
// the entitlement lapse is idempotent, the acknowledgement is claimed before it is sent, a charge
// already refunded is not refunded again, and an ended subscription is not ended again.
// `statement` is what the owner's page showed, present only on the confirm itself.
export async function completeWithdrawal(env, ctx, record, { nowMs = Date.now(), statement = null, locale = SOURCE_LOCALE } = {}) {
  const def = BY_SERVICE.get(record.service);
  if (!def) return { completed: false, acknowledged: false };
  const subscriptionRef = record.subscription_ref;

  // 1 · the service ends now, whatever Stripe is doing.
  await lapseEntitlement(env, ctx, record, def, nowMs);

  // 2 · the acknowledgement, from the page's statement, or from Stripe on a resend.
  let acknowledged = record.acknowledged_at != null;
  let sub = null;
  if (!acknowledged) {
    let plan = statement
      ? { unitAmount: statement.unitAmount, interval: statement.interval, renewed: statement.renewed, boughtAt: statement.boughtAt }
      : null;
    if (!plan) {
      sub = await readSubscription(env, subscriptionRef);
      const boughtAt = subscriptionPurchasedAt(sub);
      plan = sub && subscriptionPlan(sub) ? { ...subscriptionPlan(sub), renewed: boughtAt !== record.purchased_at, boughtAt } : null;
    }
    acknowledged = plan ? await sendAcknowledgement(env, record, plan, nowMs, locale) : false;
  }

  // 3 · the refund, then the end of the Stripe subscription, checked against Stripe first.
  if (record.completed_at == null) {
    try {
      sub = sub || await getSubscription(env, subscriptionRef);
      const customers = await listStripeCustomersByAccount(env.DB, { accountId: record.account_id });
      // Ownership, the service, and the window's start the page showed (the purchase, or the
      // renewal of a renewed year), all as Stripe records them.
      const invoices = await listPaidSubscriptionInvoices(env, subscriptionRef);
      if (sub?.id !== subscriptionRef || !customers.some((row) => row.stripe_customer_id === sub.customer) || sub.metadata?.service !== def.tag
        || withdrawalWindowStart(env, sub, invoices) !== record.purchased_at) {
        const error = new Error('withdrawal subscription does not match the sign-in');
        error.code = 'withdrawal_mismatch';
        throw error;
      }
      await refundSubscriptionInFull(env, subscriptionRef, invoicesToRefund(env, sub, invoices));
      if (sub.status !== 'canceled') await cancelSubscriptionNow(env, subscriptionRef);
    } catch (error) {
      const detail = { status: error?.status ?? null, code: error?.code ?? null };
      await logWithdrawal(env, 'withdrawal_finish_failed', record, detail);
      await alertPerson(env, record, 'failure_alerted_at', detail, nowMs);
      if (nowMs - record.submitted_at >= STUCK_AFTER_MS) await alertPerson(env, record, 'stuck_alerted_at', detail, nowMs);
      return { completed: false, acknowledged };
    }
    await markSubscriptionWithdrawalCompleted(env.DB, { subscriptionRef, nowMs });
    await logWithdrawal(env, 'withdrawal_completed', record);
  }
  return { completed: true, acknowledged };
}

// The entitlement lapses through the same reconciler the subscription-deleted webhook runs, and
// only while it is still this subscription's.
async function lapseEntitlement(env, ctx, record, def, nowMs) {
  const entitlement = await getEntitlement(env.DB, { accountId: record.account_id, service: record.service });
  if (entitlement?.source !== 'stripe' || entitlement.source_ref !== record.subscription_ref) return;
  if (entitlement.status !== 'active' && entitlement.status !== 'past_due') return;
  await reconcileForService(def.tag, env, record.account_id, nowMs, ctx, { paid: null, deletedSubscriptionRef: record.subscription_ref });
}

// Refunds every paid invoice of the subscription in full: the purchase, any change of plan since,
// and a renewal that charged before the cancel landed. In a renewed annual year, only the
// renewal's (see invoicesToRefund). A charge a pending cancel already part-refunded gets only
// what is left of it, so the whole is refunded once.
async function refundSubscriptionInFull(env, subscriptionRef, invoices) {
  for (const invoice of invoices) {
    if (!Number.isInteger(invoice?.amount_paid) || invoice.amount_paid <= 0) continue;
    if (typeof invoice.charge !== 'string' || !invoice.charge) {
      // Paid without a card charge (credit balance, or out of band): nothing to refund against.
      const error = new Error('withdrawal refund has no charge');
      error.code = 'withdrawal_no_charge';
      throw error;
    }
    await refundChargeInFull(env, { chargeId: invoice.charge });
  }
}

async function sendAcknowledgement(env, record, plan, nowMs, locale) {
  const subscriptionRef = record.subscription_ref;
  const primaryEmail = await resolvePrimaryAddress(env, record.account_id);
  const rendered = primaryEmail
    ? renderWithdrawalAck({
      service: record.service,
      interval: plan.interval,
      unitAmount: plan.unitAmount,
      purchasedAt: record.purchased_at,
      renewed: Boolean(plan.renewed),
      boughtAt: plan.boughtAt ?? null,
      submittedAtMs: record.submitted_at,
      primaryEmail,
    }, locale)
    : null;
  if (!rendered) {
    await logWithdrawal(env, 'withdrawal_ack_skipped', record, { reason: primaryEmail ? 'unrenderable' : 'no_email' });
    return false;
  }
  if (!await claimSubscriptionWithdrawalAck(env.DB, { subscriptionRef, nowMs })) return true;
  try {
    await sendRenewalNoticeEmail({ env, address: primaryEmail, subject: rendered.subject, text: rendered.text, html: rendered.html });
  } catch {
    await releaseSubscriptionWithdrawalAck(env.DB, { subscriptionRef, nowMs });
    await logWithdrawal(env, 'withdrawal_ack_send_failed', record);
    return false;
  }
  await logWithdrawal(env, 'withdrawal_ack_sent', record);
  return true;
}

// The mailbox outlives a closed sign-in. Send the query, never its results.
// Keep even a withdrawal with no customer mapping visible for investigation.
function withdrawalLookupCommand(service) {
  return 'npx wrangler d1 execute account-portal --remote --command "'
    + 'SELECT w.subscription_ref, w.purchased_at, w.submitted_at, w.acknowledged_at, '
    + '(SELECT json_group_array(c.stripe_customer_id) FROM stripe_customers c WHERE c.account_id = w.account_id) AS customer_ids '
    + 'FROM subscription_withdrawals w '
    + `WHERE w.completed_at IS NULL AND w.service = '${service}' ORDER BY w.submitted_at"`;
}

async function alertPerson(env, record, column, detail, nowMs) {
  const subscriptionRef = record.subscription_ref;
  if (!await claimSubscriptionWithdrawalAlert(env.DB, { subscriptionRef, column, nowMs })) return;
  const { name, tag } = BY_SERVICE.get(record.service);
  const stuck = column === 'stuck_alerted_at';
  const subject = stuck
    ? `a withdrawal still needs a person after 48 hours: ${name}`
    : `a withdrawal needs a person: ${name}`;
  const error = detail.code === 'withdrawal_mismatch' || detail.code === 'withdrawal_no_charge'
    ? detail.code : detail.status || 'unknown';
  const text = [
    `a ${name} withdrawal is unfinished. the refund, the cancellation or both may already have gone through. one attempt reported ${error}. check each row separately.`,
    'from solstone.app/account run this lookup for open cases. the schedule checks every 15 minutes for up to 30 days. refresh before acting. if the row is gone, stop.',
    withdrawalLookupCommand(record.service),
    'any refund is due within 14 days of submitted_at (milliseconds). acknowledged_at records a send claim. check delivery separately.',
    `1. in Stripe, match the exact subscription_ref. its customer must be in customer_ids and metadata.service must equal ${tag}. if any check fails or evidence is missing or unclear, leave that row open and investigate before acting.`,
    `2. verify the window in Unix seconds. purchase is start_date (created if absent). check SUBSCRIPTION_RULES, which was ${subscriptionRulesOn(env) ? 'on' : 'off'} at this attempt. with rules on, a yearly plan counts as renewed when current_period_start (R, on the subscription or else its first item) exceeds purchase by more than ${RENEWAL_TOLERANCE_SECONDS} seconds.`,
    'first year, monthly or rules off — purchased_at must equal purchase. use all paid invoices on this subscription.',
    `renewed year — use only paid invoices on this subscription created at or after R minus ${RENEWAL_TOLERANCE_SECONDS} seconds. exclude earlier invoices even if paid late.`,
    `within that set, find the earliest created invoice with amount_paid above zero and billing_reason subscription_cycle or subscription_update (for updates only, creation must be in [R, R + ${RENEWAL_TOLERANCE_SECONDS})). its status_transitions.paid_at must match purchased_at. stop if you cannot verify that match.`,
    '3. if retries keep failing, check each eligible invoice with amount_paid above zero. stop on a missing charge or uncertain refund. skip fully refunded charges. refund only the remaining balance on each original charge. then cancel now without proration unless already canceled.',
    '4. let recovery finish. if still open an hour later or past the retry window, refresh the lookup and verify every eligible refund and the cancellation in Stripe. only once all are confirmed, use the same command with this SQL to mark that row complete.',
    "UPDATE subscription_withdrawals SET completed_at = <now in milliseconds> WHERE subscription_ref = '<subscription_ref>' AND submitted_at = <submitted_at> AND completed_at IS NULL",
  ].join('\n\n');
  try {
    await sendOperatorAlertEmail({ env, address: ALERT_ADDRESS, subject, text, html: `<pre style="white-space: pre-wrap; overflow-wrap: anywhere">${text.replaceAll('&', '&amp;').replaceAll('<', '&lt;')}</pre>` });
    await logWithdrawal(env, stuck ? 'withdrawal_stuck_alerted' : 'withdrawal_failure_alerted', record);
  } catch {
    await releaseSubscriptionWithdrawalAlert(env.DB, { subscriptionRef, column, nowMs });
    await logWithdrawal(env, 'withdrawal_alert_send_failed', record);
  }
}

// Scheduled: finishes any withdrawal a failed Stripe call or email send left unfinished.
export async function runWithdrawalRecovery(env, ctx, nowMs = Date.now()) {
  const rows = await selectUnfinishedSubscriptionWithdrawals(env.DB, { submittedAfterMs: nowMs - RECOVERY_WINDOW_MS });
  for (const row of rows) {
    try {
      await completeWithdrawal(env, ctx, row, { nowMs });
    } catch {
      await logWithdrawal(env, 'withdrawal_recovery_failed', row);
    }
  }
}

// The page's statement of what it showed: which subscription, its price, and when it was bought,
// signed to this sign-in so the confirm can record it without asking Stripe again.
async function signStatement(env, accountId, { subscriptionRef, purchasedAt, renewed, boughtAt, unitAmount, interval, issuedAt }) {
  const fields = { s: subscriptionRef, p: purchasedAt, a: unitAmount, i: interval, t: issuedAt };
  // Travel with the form only. Scheduled delivery has no stored language.
  const locale = withdrawalLocale();
  if (locale !== SOURCE_LOCALE) fields.locale = locale;
  // Only a renewed year's statement says so, with when it was first bought, so the first year's
  // stays exactly as before.
  if (renewed) {
    fields.r = 1;
    fields.b = boughtAt;
  }
  const payload = base64UrlEncode(new TextEncoder().encode(JSON.stringify(fields)));
  return `${payload}.${await scopedHmac(payload, env.HMAC_PEPPER, `withdrawal-statement:${accountId}`)}`;
}

async function verifyStatement(env, accountId, value, nowMs) {
  const [payload, signature, extra] = value.split('.');
  if (!payload || !signature || extra !== undefined) return null;
  const expected = await scopedHmac(payload, env.HMAC_PEPPER, `withdrawal-statement:${accountId}`);
  if (!timingSafeEqual(signature, expected)) return null;
  let parsed;
  try {
    parsed = JSON.parse(new TextDecoder().decode(base64UrlDecode(payload)));
  } catch {
    return null;
  }
  const { s, p, a, i, t, r, b } = parsed || {};
  if (typeof s !== 'string' || !s.startsWith('sub_') || !Number.isInteger(p) || !Number.isInteger(a) || a <= 0) return null;
  if ((i !== 'year' && i !== 'month') || !Number.isInteger(t) || nowMs - t > STATEMENT_TTL_MS || t > nowMs + 60_000) return null;
  return { locale: parsed.locale ?? SOURCE_LOCALE, subscriptionRef: s, purchasedAt: p, unitAmount: a, interval: i, renewed: r === 1, boughtAt: r === 1 && Number.isInteger(b) ? b : null };
}

// A peppered account reference, never the raw id: console lines are Logpush-retained.
async function logWithdrawal(env, event, record, extra = {}) {
  const line = JSON.stringify({
    event,
    account_ref: await hashWithPepper(`hub:account:${record.account_id}`, env),
    service: record.service,
    ...extra,
    ts: Date.now(),
  });
  if (event.endsWith('_failed')) console.error(line);
  else console.warn(line);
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
