import { accountLocale, contractInterval, contractLabels, contractService, elideDates, english, fillLabels, joinSentences, ownFullStop, withCheckout, withRenewal, formatPlanPrice, SOURCE_LOCALE, t as rawT, tPlain, withWithdrawal } from '../../i18n/account.mjs';
const t = (id, values) => english(() => rawT(id, values));

import { decryptEmail, hashWithPepper } from './crypto.js';
import {
  claimRenewalNotice,
  deleteRenewalNotice,
  getActiveDeletionForAccount,
  getDashboardData,
  getEntitlement,
  hasRenewalAck,
  renewalAckClaimedAt,
  selectRenewalCandidatePage,
  selectRenewalCatchUpCandidatePage,
  selectRenewalOneOffCandidatePage,
  thanksNoteRuledOut,
  findGuestPurchase,
  isGuestCustomer,
} from './db.js';
import { sendRenewalNoticeEmail } from './email.js';
import { SPL_HOSTED_SERVICE, splSalesRetired } from './relay-grant.js';
import { SME_HOSTED_SERVICE } from './sme-entitlement.js';
import { SPB_HOSTED_SERVICE } from './spb-entitlement.js';
import { SPP_HOSTED_SERVICE } from './spp-entitlement.js';
import { purchaseLanguage, renewalLanguage, getSubscription, listCustomerSubscriptions, listPaidSubscriptionInvoices, subscriptionPeriodEnd } from './stripe.js';
import { invoicePaidAt, renewalInvoice, renewalStart, serviceMonthStart } from './renewed-year.js';
import { keyFactsLines, resolveBranches } from './rules-words.js';
import { placeholder, subscriptionRulesOn } from './subscription-rules.js';
import { formatLongDate, formatMomentUtc, withdrawalDate, withdrawalInterval, withdrawalOn, withdrawalService } from './withdrawal-rules.js';

export const TAG_TO_HOSTED_SERVICE = Object.freeze({
  spl: SPL_HOSTED_SERVICE,
  spb: SPB_HOSTED_SERVICE,
  sme: SME_HOSTED_SERVICE,
  spp: SPP_HOSTED_SERVICE,
});

export const SERVICE_HUMAN_NAMES = Object.freeze({
  [SPL_HOSTED_SERVICE]: t('account.renewal.privatenetwork'),
  [SPB_HOSTED_SERVICE]: t('account.renewal.encryptedbackup'),
  [SME_HOSTED_SERVICE]: 'solstone.me',
  [SPP_HOSTED_SERVICE]: t('account.renewal.confidentialprocessing'),
});

const CATCH_UP_SUBJECT_TEMPLATE = t('account.renewal.yourservicesubscriptionthewrittenconfirmationw');
const L2_SUBJECT_TEMPLATE = t('account.renewal.yourservicesubscriptionrenewsonrenewaldate');

const L1_BODY_TEMPLATE = t('account.renewal.youjustsubscribedtoservicehereswhatthatmeansin');

// PLACEHOLDER pending the approved withdrawal wording: the drafted words and model form. Inserted
// into the written confirmation after the canceling paragraph and before its closing lines, only
// while the withdrawal door is on; nothing else in the confirmation changes.
const L1_WITHDRAWAL_BLOCK = [
  t('account.renewal.youcanalsowithdrawforafullrefunduntiltheendoft'),
  t('account.renewal.withdrawalformfillthisinandsend'),
  t('account.renewal.solpbc16095east109thplacecommerce'),
  t('account.renewal.iherebygivenoticethatiwithdrawfrommycontractfo'),
  t('account.renewal.orderedonpurchasedate'),
  t('account.renewal.name'),
  t('account.renewal.address'),
  t('account.renewal.signatureonlyifyousendthison'),
  t('account.renewal.date'),
].join('\n\n');

const L1_CLOSING = t('account.renewal.questionssupportsolstoneapp2');

const CATCH_UP_BODY_TEMPLATE = t('account.renewal.youresubscribedtoserviceandthisisthewrittencon');

// Purchases made without signing in: the paragraph their confirmation opens with, and the email
// for one that was canceled and refunded because it couldn't go on the address's sign-in.
function mailLanguage() {
  return accountLocale() === SOURCE_LOCALE ? '' : accountLocale();
}

export function renderReturnedNotice({ service, reason, unitAmount, locale = SOURCE_LOCALE }) {
  return withCheckout(() => {
    const serviceName = contractService(service);
    if (!serviceName || !formatPrice(unitAmount)) return null;
    let template;
    if (reason === 'covered') template = tPlain('account.renewal.paymentreturnedcovered');
    else if (reason !== 'other') return null;
    else if (service === SPP_HOSTED_SERVICE) template = tPlain('account.renewal.paymentreturnedspp');
    else if (service === SPB_HOSTED_SERVICE) template = tPlain('account.renewal.paymentreturnedspb');
    else template = tPlain('account.renewal.paymentreturnedother');
    const fill = (value) => value.replaceAll('{{service}}', serviceName).replaceAll('{{price}}', formatPlanPrice({ unitAmount }));
    const { text, html } = renderMarkdownEmail(fill(template), { lang: mailLanguage() });
    return { subject: fill(tPlain('account.renewal.paymentreturnedsubject')), text, html };
  }, locale);
}

const L2_BODY_TEMPLATE = t('account.renewal.solpbcrunsyourservicesubscriptionanditssettore');

// The approved wording under the subscription rules: the renewal reminder (one template for the
// early and the main annual reminder and the six-monthly one), the renewal cooling-off notice,
// and the written confirmation's changes. None of it is sent while the switch is off. A [box]
// paragraph renders set apart in both parts; a paragraph of "- " lines renders as a list.
// It keeps the subject of the reminder it replaces.

// The section of the terms that describes each service.
const TERMS_SECTIONS = Object.freeze({
  [SPL_HOSTED_SERVICE]: '11',
  [SPB_HOSTED_SERVICE]: '12',
  [SPP_HOSTED_SERVICE]: '13',
  [SME_HOSTED_SERVICE]: '14',
});

// The note from jer that follows a sign-in's first paid purchase, once ever, after the written
// confirmation. It asks for nothing and offers nothing: no link, and nothing to reply to.
const THANKS_SUBJECT = t('account.renewal.thankyoufromjer');
const THANKS_PARAGRAPHS = [
  t('account.renewal.thankyouforyourservicesubscription'),
  t('account.renewal.weappreciateyoubeingapartofourmissiontogivee'),
  t('account.renewal.yourjournalisalwaysprivateonlyyours'),
  `${t('account.renewal.jer')}\n${t('account.renewal.foundersolpbc')}`,
];

// Fills {{name}} from values and renders; null if a value it needs is missing or a slot is left.
function renderFilled(subjectTemplate, bodyTemplate, values) {
  const fill = (t) => elideDates(t.replaceAll(/\{\{([a-z_]+)\}\}/g, (m, key) => values[key] || m));
  const subject = fill(subjectTemplate);
  const rawBody = fill(bodyTemplate);
  if (/\{\{[a-z_]+\}\}/.test(rawBody) || /\{\{[a-z_]+\}\}/.test(subject)) return null;
  return { subject, ...renderMarkdownEmail(rawBody, { quoteLabels: true, lang: mailLanguage() }) };
}

// The next renewal after `renewal`, the way Stripe steps a period from its anchor: the anchor's
// day of the month, or a shorter month's last day.
export function nextRenewalAfter(anchor, renewal, interval) {
  if (!Number.isInteger(anchor) || !Number.isInteger(renewal)) return null;
  const a = new Date(anchor * 1000);
  const r = new Date(renewal * 1000);
  const months = (r.getUTCFullYear() - a.getUTCFullYear()) * 12 + r.getUTCMonth() - a.getUTCMonth();
  return serviceMonthStart(anchor, months + (interval === 'year' ? 12 : 1));
}

// The renewal reminder under the subscription rules. `previousAmount` is the last payment, or
// null when none has been made; `early` is the earlier of an annual plan's two reminders. The
// cancel-by date is two days before the renewal's UTC date, so its end falls before the charge
// wherever the buyer is. Its dates are written out, in UTC, as the cooling-off notice's are.
export function renderRulesReminder({ service, interval, unitAmount, previousAmount = null, renewalSeconds, nextRenewalSeconds, early = false, locale = SOURCE_LOCALE }) {
  if ((interval !== 'year' && interval !== 'month') || !Number.isInteger(renewalSeconds) || !Number.isInteger(nextRenewalSeconds)) return null;
  return withRenewal(() => {
    const prev = Number.isInteger(previousAmount) && previousAmount > 0;
    const higher = prev && unitAmount > previousAmount;
    const labels = contractLabels();
    const rawBody = [
      tPlain('account.renewal.servicerenewsonrenewaldate'),
      tPlain('account.renewal.boxtostopitrenewingcancelbycancelbydatebox'),
      tPlain('account.renewal.remindermain'),
      tPlain('account.renewal.monthlyifitrenewstheleastyoullpayisthatpricemo'),
      fillLabels(tPlain('account.renewal.remindercancel'), labels),
      tPlain('account.renewal.reminderearly'),
      ownFullStop(tPlain('account.renewal.questionssupportsolstoneapp2')),
      tPlain('account.renewal.solpbc'),
    ].join('\n\n');
    const body = resolveBranches(rawBody, {
      ANNUAL: interval === 'year',
      MONTHLY: interval === 'month',
      EARLY: early && interval === 'year',
      PREV: prev,
      HIGHER: higher,
    });
    if (!body) return null;
    const loc = accountLocale();
    const monthlyUnit = Math.round(unitAmount / 12);
    return renderFilled(tPlain('account.renewal.yourservicesubscriptionrenewsonrenewaldate'), body, {
      service: contractService(service),
      interval: contractInterval(interval),
      price: formatPrice(unitAmount) && formatPlanPrice({ unitAmount }),
      previous_price: prev ? formatPrice(previousAmount) && formatPlanPrice({ unitAmount: previousAmount }) : null,
      increase: higher ? formatPrice(unitAmount - previousAmount) && formatPlanPrice({ unitAmount: unitAmount - previousAmount }) : null,
      monthly_equivalent: formatPrice(monthlyUnit) && formatPlanPrice({ unitAmount: monthlyUnit }),
      renewal_date: formatLongDate(renewalSeconds, loc),
      cancel_by_date: formatLongDate(renewalSeconds - 2 * 86400, loc),
      next_renewal_date: formatLongDate(nextRenewalSeconds, loc),
    });
  }, locale);
}

// The notice sent when an annual renewal is paid: its 14 days to withdraw run from that payment.
export function renderCoolingOffNotice({ service, amountPaid, paidAt, locale = SOURCE_LOCALE }) {
  if (!Number.isInteger(paidAt)) return null;
  return withRenewal(() => {
    const labels = contractLabels();
    const body = [
      tPlain('account.renewal.youcancancelthisrenewalforafullrefunduntilthee'),
      tPlain('account.renewal.yourservicesubscriptionhasrenewedandcontinuesf'),
      fillLabels(tPlain('account.renewal.coolingoffwithdraw'), labels),
      tPlain('account.renewal.ifyouwithdrawservicestopsthatdayandwerefundeve'),
      fillLabels(tPlain('account.renewal.coolingoffcancel'), labels),
      ownFullStop(tPlain('account.renewal.questionssupportsolstoneapp2')),
      tPlain('account.renewal.solpbc'),
    ].join('\n\n');
    return renderFilled(tPlain('account.renewal.yourservicesubscriptionrenewedyoucancancelitfo'), body, {
      service: contractService(service),
      renewal_paid: formatPrice(amountPaid) && formatPlanPrice({ unitAmount: amountPaid }),
      window_date: formatLongDate(paidAt, accountLocale()),
    });
  }, locale);
}

// The written confirmation's body under the subscription rules, before its values are filled.
function rulesAckTemplate({ service, interval, unitAmount, withdrawal }) {
  const facts = keyFactsLines({
    interval,
    onServicePage: false,
    values: {
      service: contractService(service), price: formatPlanPrice({ unitAmount }),
      monthly_equivalent: formatPlanPrice({ unitAmount: Math.round(unitAmount / 12) }),
    },
  });
  if (!facts) return null;
  const labels = contractLabels();
  const paragraphs = [
    tPlain('account.renewal.youjustsubscribedtoservicehereswhatthatmeansin2'),
    tPlain('account.renewal.theplanservicepriceeveryinterval'),
    '**' + tPlain('account.checkout.thekeyfacts') + '**',
    facts.map((line) => '- ' + line).join('\n'),
    tPlain('account.renewal.itrenewsonitsownattheendofeachintervalservicer'),
    fillLabels(tPlain('account.checkout.mailcancel'), labels),
  ];
  if (withdrawal) paragraphs.push(
    joinSentences(fillLabels(tPlain('account.checkout.mailwithdraw'), labels), tPlain('account.renewal.annualeachrenewalgivesyou14moredaystowithdrawc')),
    tPlain('account.renewal.withdrawalformfillthisinandsend'),
    tPlain('account.renewal.solpbc16095east109thplacecommerce'),
    tPlain('account.renewal.iherebygivenoticethatiwithdrawfrommycontractfo'),
    tPlain('account.renewal.orderedonpurchasedate'),
    tPlain('account.renewal.name'),
    tPlain('account.renewal.address'),
    tPlain('account.renewal.signatureonlyifyousendthison'),
    tPlain('account.renewal.date'),
  );
  paragraphs.push(
    tPlain('account.renewal.whowearesolpbc16095east109thplacecommercecityc'),
    tPlain('account.renewal.yourrightsifserviceisntasdescribedordoesntwork'),
    ownFullStop(tPlain('account.renewal.questionssupportsolstoneapp2')),
    tPlain('account.renewal.solpbc'),
  );
  const template = resolveBranches(paragraphs.join('\n\n'), { ANNUAL: interval === 'year', MONTHLY: interval === 'month' });
  return template && template.replaceAll('{{section}}', TERMS_SECTIONS[service]);
}

export function selectInterval(template, interval) {
  if (interval !== 'year' && interval !== 'month') return null;
  const keep = interval === 'year' ? 'ANNUAL' : 'MONTHLY';
  const drop = interval === 'year' ? 'MONTHLY' : 'ANNUAL';
  let text = template.replace(new RegExp(` \\[${drop}\\][\\s\\S]*?\\[/${drop}\\]`), '');
  text = text.replace(`[${keep}] `, '').replace(`[/${keep}]`, '');
  return text.split('\n\n').map((paragraph) => paragraph.trim()).join('\n\n');
}

export function formatPrice(unitAmount) {
  if (!Number.isInteger(unitAmount) || unitAmount <= 0) return null;
  if (unitAmount % 100 === 0) return `$${unitAmount / 100}`;
  return `$${(unitAmount / 100).toFixed(2)}`;
}

export function formatRenewalDate(seconds) {
  return new Date(seconds * 1000).toISOString().slice(0, 10);
}

export function esc(str) {
  return String(str)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}

export async function computeOneOffContentKey(subject, body) {
  const payload = new TextEncoder().encode(`${subject.length}\n${subject}\n${body.length}\n${body}`);
  const hashBuffer = await crypto.subtle.digest('SHA-256', payload);
  return Array.from(new Uint8Array(hashBuffer))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export function addCalendarMonths(unixSeconds, months) {
  const d = new Date(unixSeconds * 1000);
  return Math.floor(Date.UTC(
    d.getUTCFullYear(), d.getUTCMonth() + months, d.getUTCDate(),
    d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds(), d.getUTCMilliseconds(),
  ) / 1000);
}

export function addCalendarYears(unixSeconds, years) {
  const d = new Date(unixSeconds * 1000);
  return Math.floor(Date.UTC(
    d.getUTCFullYear() + years, d.getUTCMonth(), d.getUTCDate(),
    d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds(), d.getUTCMilliseconds(),
  ) / 1000);
}

export function isAnniversaryRenewal(startDate, periodEnd, interval) {
  if (!Number.isInteger(startDate) || !Number.isInteger(periodEnd)) return false;
  if (interval !== 'year' && interval !== 'month') return false;
  const P = interval === 'month' ? addCalendarMonths(periodEnd, -1) : addCalendarYears(periodEnd, -1);
  for (let k = 1; k <= 100; k++) {
    const annK = addCalendarYears(startDate, k);
    if (P < annK && annK <= periodEnd) return true;
    if (annK > periodEnd) break;
  }
  return false;
}

// Under the subscription rules a monthly plan is reminded every six months: before the renewal
// in the sixth, twelfth, eighteenth... calendar month after the start. Counting calendar months,
// not adding them to the start's day, keeps a start on the 31st (renewing on the 28th or 30th
// in shorter months) on the same cadence.
export function isSixMonthRenewal(startDate, periodEnd) {
  if (!Number.isInteger(startDate) || !Number.isInteger(periodEnd)) return false;
  const s = new Date(startDate * 1000);
  const e = new Date(periodEnd * 1000);
  const months = (e.getUTCFullYear() - s.getUTCFullYear()) * 12 + e.getUTCMonth() - s.getUTCMonth();
  return months > 0 && months % 6 === 0;
}

export function validateSubscription(sub) {
  if (!sub || typeof sub !== 'object' || sub.object !== 'subscription') return null;
  if (!Array.isArray(sub.items?.data) || sub.items.data.length !== 1) return null;
  const item = sub.items.data[0];
  if (item.quantity !== 1) return null;
  const price = item.price;
  if (!price || typeof price !== 'object') return null;
  if (typeof price.unit_amount !== 'number' || !Number.isInteger(price.unit_amount) || price.unit_amount <= 0) return null;
  if (price.currency !== 'usd') return null;
  const interval = price.recurring?.interval;
  if (interval !== 'year' && interval !== 'month') return null;
  if (typeof sub.start_date !== 'number' || !Number.isInteger(sub.start_date)) return null;
  const periodEnd = subscriptionPeriodEnd(sub);
  if (typeof periodEnd !== 'number' || !Number.isInteger(periodEnd) || periodEnd <= 0) return null;
  return {
    unitAmount: price.unit_amount,
    interval,
    startDate: sub.start_date,
    periodEnd,
  };
}

// A paragraph written [box]...[/box] is set apart: bordered in HTML, ruled above and below in text.
const TEXT_BOX_RULE = '----------------------------------------';
const HTML_BOX_STYLE = 'border: 2px solid #222; border-radius: 6px; padding: 12px 16px;';
function unbox(para) {
  const m = /^\[box\]([\s\S]*)\[\/box\]$/.exec(para);
  return m ? { inner: m[1], boxed: true } : { inner: para, boxed: false };
}

// The notices' small markdown: **bold**, *italic*, and links to services.solstone.app (the root
// or the terms). Plain text drops the marks and keeps a link's address; HTML escapes and marks up.
// Under the subscription rules an *italic* span is a button label, which the plain text quotes
// ("cancel contracts here") so it still reads as one; otherwise the plain text drops the marks.
function renderMarkdownEmail(rawBody, { quoteLabels = false, lang = '' } = {}) {
  const plainParagraphs = rawBody.split('\n\n').map((para) => {
    const { inner, boxed } = unbox(para);
    let p = inner.replaceAll('**', '');
    p = p.replaceAll(/\*([^*\n]+)\*/g, quoteLabels ? '"$1"' : '$1');
    p = p.replaceAll(/\[([^\]]+)\]\((https:\/\/[^\)]+)\)/g, '$2');
    p = p.trim();
    return boxed ? `${TEXT_BOX_RULE}\n${p}\n${TEXT_BOX_RULE}` : p;
  });
  const text = plainParagraphs.join('\n\n');

  const htmlParagraphs = rawBody.split('\n\n').map((para) => {
    if (isList(para)) return `<ul>${para.split('\n').map((line) => `<li>${inlineHtml(line.slice(2))}</li>`).join('')}</ul>`;
    const { inner, boxed } = unbox(para);
    const p = inlineHtml(inner);
    return boxed ? `<p style="${HTML_BOX_STYLE}">${p}</p>` : `<p>${p}</p>`;
  });
  const html = `<!DOCTYPE html>\n<html${lang && ` lang="${lang}"`}><body style="font-family: system-ui, -apple-system, sans-serif; color: #222; max-width: 520px; margin: 0 auto; padding: 24px;">\n  ${htmlParagraphs.join('\n  ')}\n</body></html>`;
  return { text, html };
}

// A paragraph whose every line starts "- " is a list.
function isList(para) {
  return para.split('\n').every((line) => line.startsWith('- '));
}

function inlineHtml(source) {
  let p = esc(source);
  // Convert escaped markdown link [services.solstone.app/terms](https://services.solstone.app/terms)
  p = p.replaceAll(
    /\[(services\.solstone\.app(?:\/[a-z\/-]+)?)\]\((https:\/\/services\.solstone\.app(?:\/[a-z\/-]+(?:\?service=[a-z-]+)?)?)\)/g,
    '<a href="$2">$1</a>'
  );
  // Convert **span** to <strong>span</strong> (an *italic* may sit inside it), then *span* to <em>span</em>
  p = p.replaceAll(/\*\*((?:[^*]|\*(?!\*))+)\*\*/g, '<strong>$1</strong>');
  p = p.replaceAll(/\*([^*\n]+)\*/g, '<em>$1</em>');
  return p;
}

export function renderLegalNotice(input) {
  const locale = input.kind === 'ack' && input.rules ? input.locale ?? SOURCE_LOCALE : SOURCE_LOCALE;
  return withCheckout(() => legalNotice(input), locale);
}

function legalNotice({ kind, service, interval, unitAmount, renewalSeconds, withdrawal = null, rules = false, guest = false }) {
  const serviceName = contractService(service);
  if (!serviceName) return null;
  const price = formatPrice(unitAmount) && formatPlanPrice({ unitAmount });
  if (!price) return null;

  let subjectTemplate;
  let bodyTemplate;
  const renewalDate = renewalSeconds != null ? formatRenewalDate(renewalSeconds) : '';

  if (kind === 'ack') {
    subjectTemplate = tPlain('account.renewal.yourservicesubscriptionkeepthisforyourrecords');
    bodyTemplate = L1_BODY_TEMPLATE;
  } else if (kind === 'catch_up') {
    subjectTemplate = CATCH_UP_SUBJECT_TEMPLATE;
    bodyTemplate = CATCH_UP_BODY_TEMPLATE;
  } else if (kind === 'reminder') {
    subjectTemplate = L2_SUBJECT_TEMPLATE;
    bodyTemplate = L2_BODY_TEMPLATE;
  } else {
    return null;
  }

  const subject = subjectTemplate
    .replaceAll('{{service}}', serviceName)
    .replaceAll('{{renewal_date}}', renewalDate);

  let templateWithInterval = bodyTemplate;
  if (kind === 'ack' && rules) {
    if (withdrawal && !Number.isInteger(withdrawal.purchasedAt)) return null;
    templateWithInterval = rulesAckTemplate({ service, interval, unitAmount, withdrawal });
    if (!templateWithInterval) return null;
    if (withdrawal) templateWithInterval = templateWithInterval.replaceAll('{{purchase_date}}', formatLongDate(withdrawal.purchasedAt, accountLocale()));
  } else if (kind === 'ack' || kind === 'catch_up') {
    templateWithInterval = selectInterval(bodyTemplate, interval);
    if (!templateWithInterval) return null;
  }
  if (kind === 'ack' && withdrawal && !rules) {
    if (!Number.isInteger(withdrawal.purchasedAt)) return null;
    templateWithInterval = templateWithInterval.replace(
      `\n\n${L1_CLOSING}`,
      `\n\n${L1_WITHDRAWAL_BLOCK}\n\n${L1_CLOSING}`,
    )
      .replaceAll('{{purchase_date}}', formatLongDate(withdrawal.purchasedAt, accountLocale()));
  }

  const rawBody = elideDates(templateWithInterval
    .replaceAll('{{service}}', serviceName)
    .replaceAll('{{price}}', price)
    .replaceAll('{{interval}}', contractInterval(interval))
    .replaceAll('{{renewal_date}}', renewalDate));

  if (/\{\{[a-z_]+\}\}/.test(rawBody) || /\{\{[a-z_]+\}\}/.test(subject)) return null;

  const opening = kind === 'ack' && guest ? `${(service === SPB_HOSTED_SERVICE ? tPlain('account.renewal.boughtbackupwithoutsigningin') : tPlain('account.renewal.boughtwithoutsigningin')).replaceAll('{{service}}', serviceName)}\n\n` : '';
  const { text, html } = renderMarkdownEmail(`${opening}${rawBody}`, { quoteLabels: kind === 'ack' && rules, lang: mailLanguage() });
  return { subject, text, html };
}

// Sent when the withdrawal is recorded, before the refund. A renewal names both dates.
// Select complete paragraphs so translators can change the word order freely.
export function renderWithdrawalAck(input, locale = accountLocale()) {
  return withWithdrawal(() => withdrawalAck(input), locale);
}

function withdrawalAck({ service, interval, unitAmount, purchasedAt, renewed = false, boughtAt = null, submittedAtMs, primaryEmail }) {
  const serviceName = withdrawalService(service);
  if (!Number.isInteger(unitAmount) || unitAmount <= 0) return null;
  const price = formatPlanPrice({ unitAmount });
  if (!serviceName || (interval !== 'year' && interval !== 'month') || !primaryEmail) return null;
  const refund = tPlain(renewed ? 'account.withdrawal.receipt.renewalrefund' : 'account.withdrawal.receipt.refund');
  const extra = service === SPB_HOSTED_SERVICE ? tPlain('account.withdrawal.receipt.backup')
    : service === SME_HOSTED_SERVICE ? tPlain('account.withdrawal.receipt.address') : '';
  const body = [
    tPlain('account.withdrawal.receipt.intro'),
    tPlain('account.withdrawal.receipt.request'),
    tPlain(renewed ? 'account.withdrawal.receipt.renewed' : 'account.withdrawal.receipt.purchased'),
    tPlain('account.withdrawal.receipt.from'),
    tPlain('account.withdrawal.receipt.sent'),
    joinSentences(refund, extra),
    ownFullStop(tPlain('account.withdrawal.receipt.questions')),
    t('account.renewal.solpbc'),
  ].join('\n\n');
  const values = {
    service: serviceName,
    price,
    interval: withdrawalInterval(interval),
    purchase_date: withdrawalDate(renewed ? boughtAt : purchasedAt),
    ...(renewed ? { window_date: withdrawalDate(purchasedAt) } : {}),
    primary_email: primaryEmail,
    submitted_at: formatMomentUtc(Math.floor(submittedAtMs / 1000), accountLocale()),
  };
  if (!values.purchase_date || !values.submitted_at || values.window_date === '') return null;
  // One pass, so a stored value is never read as a placeholder or a mark.
  const raw = body.replaceAll(/\{\{([a-z_]+)\}\}/g, (match, key) => (key in values ? `\u0000${key}\u0000` : match));
  if (/\{\{[a-z_]+\}\}/.test(raw)) return null;
  const { text, html } = renderMarkdownEmail(raw, { lang: accountLocale() === SOURCE_LOCALE ? '' : accountLocale() });
  const fill = (out, escape) => elideDates(out.replaceAll(/\u0000([a-z_]+)\u0000/g, (m, key) => (escape ? esc(values[key]) : values[key])));
  return {
    subject: tPlain('account.withdrawal.receipt.subject').replaceAll('{{service}}', () => serviceName),
    text: fill(text, false),
    html: fill(html, true),
  };
}

export function renderOneOffHtml(body) {
  const paragraphs = body.split('\n\n').map((p) => `<p>${esc(p)}</p>`).join('\n  ');
  return `<!DOCTYPE html>\n<html><body style="font-family: system-ui, -apple-system, sans-serif; color: #222; max-width: 520px; margin: 0 auto; padding: 24px;">\n  ${paragraphs}\n</body></html>`;
}

// The thank-you note in plain text and plain HTML; a line break inside a paragraph is kept.
export function renderThanksNote({ service }) {
  const serviceName = SERVICE_HUMAN_NAMES[service];
  if (!serviceName) return null;
  const paragraphs = THANKS_PARAGRAPHS.map((paragraph) => paragraph.replaceAll('{{service}}', serviceName));
  const html = paragraphs.map((paragraph) => `<p>${paragraph.split('\n').map(esc).join('<br>')}</p>`).join('\n  ');
  return {
    subject: THANKS_SUBJECT,
    text: paragraphs.join('\n\n'),
    html: `<!DOCTYPE html>\n<html><body style="font-family: system-ui, -apple-system, sans-serif; color: #222; max-width: 520px; margin: 0 auto; padding: 24px;">\n  ${html}\n</body></html>`,
  };
}

// A peppered ref, never the raw id: every console line is Logpush-retained for 90 days
// and outlives an owner's deletion (same scheme as admin.js, 2026-09-12).
function accountRef(env, accountId) {
  return hashWithPepper(`hub:account:${accountId}`, env);
}

async function logSkip(env, { kind, accountId, service, renewalAt, reason }) {
  console.warn(JSON.stringify({
    event: 'renewal_notice_skipped',
    kind,
    account_ref: await accountRef(env, accountId),
    ...(service ? { service } : {}),
    ...(renewalAt != null && renewalAt > 0 ? { renewal_at: renewalAt } : {}),
    reason,
    ts: Date.now(),
  }));
}

async function logSendFailed(env, { kind, accountId, service, renewalAt }) {
  console.error(JSON.stringify({
    event: 'renewal_notice_send_failed',
    kind,
    account_ref: await accountRef(env, accountId),
    ...(service ? { service } : {}),
    ...(renewalAt != null && renewalAt > 0 ? { renewal_at: renewalAt } : {}),
    ts: Date.now(),
  }));
}

async function logSent(env, { kind, accountId, service, renewalAt }) {
  console.warn(JSON.stringify({
    event: 'renewal_notice_sent',
    kind,
    account_ref: await accountRef(env, accountId),
    ...(service ? { service } : {}),
    ...(renewalAt != null && renewalAt > 0 ? { renewal_at: renewalAt } : {}),
    ts: Date.now(),
  }));
}

export async function resolvePrimaryAddress(env, accountId) {
  const dashData = await getDashboardData(env.DB, accountId);
  if (!dashData?.addressEncrypted) return null;
  try {
    const address = await decryptEmail(dashData.addressEncrypted, env);
    return address || null;
  } catch {
    return null;
  }
}

async function typedAddress(env, subscriptionRef) {
  const purchase = await findGuestPurchase(env.DB, 'subscription_ref', subscriptionRef);
  return purchase?.email_encrypted ? decryptEmail(purchase.email_encrypted, env) : null;
}

export async function maybeSendSubscriptionAck(env, { accountId, tag, status, sourceRef, subscription = null, session = null }) {
  if (status !== 'active') return;
  const nowMs = Date.now();
  const hostedService = TAG_TO_HOSTED_SERVICE[tag];
  if (!hostedService) return;
  if (hostedService === SPL_HOSTED_SERVICE && splSalesRetired(env)) return;
  if (typeof sourceRef !== 'string' || sourceRef.trim() === '') return;

  try {
    const ent = await getEntitlement(env.DB, { accountId, service: hostedService });
    if (!ent || ent.status !== 'active' || ent.source !== 'stripe' || ent.source_ref !== sourceRef) return;

    // The confirmation is per subscription, so which subscription (and when it started) is
    // read before deciding whether it has already gone out.
    let sub = subscription;
    if (!sub) {
      try {
        sub = await getSubscription(env, sourceRef);
      } catch {
        await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'stripe_unusable' });
        return;
      }
    }

    const parsed = validateSubscription(sub);
    if (!parsed || sub.id !== sourceRef) {
      await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'stripe_unusable' });
      return;
    }

    // Never send a "you just subscribed / renews on its own" confirmation (or retry thanks)
    // when a private-network subscription is already scheduled to end.
    if (hostedService === SPL_HOSTED_SERVICE && (sub.cancel_at_period_end || sub.cancel_at != null)) {
      return;
    }

    // Confirmed already: a later event for the same purchase retries a thank-you whose send failed.
    const ackClaimedAt = await renewalAckClaimedAt(env.DB, accountId, hostedService, sourceRef);
    if (ackClaimedAt != null) {
      if (nowMs - ackClaimedAt >= THANKS_SETTLE_MS) {
        await maybeSendFirstPurchaseThanks(env, { accountId, service: hostedService, sub, parsed, ackClaimedAt, nowMs });
      }
      return;
    }

    const alreadyAcked = await hasRenewalAck(env.DB, accountId, hostedService, {
      subscriptionRef: sourceRef,
      startedAtSeconds: parsed.startDate,
    });
    if (alreadyAcked) return;

    const deletion = await getActiveDeletionForAccount(env.DB, accountId);
    if (deletion) {
      await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'deletion' });
      return;
    }

    // A purchase made without signing in is confirmed to the address typed at checkout, which the
    // purchase's page names, while we still hold the record of it.
    const guest = await isGuestCustomer(env.DB, { accountId, stripeCustomerId: sub.customer });
    const address = (guest ? await typedAddress(env, sourceRef) : null)
      || await resolvePrimaryAddress(env, accountId);
    if (!address) {
      await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'no_email' });
      return;
    }

    const rules = subscriptionRulesOn(env);
    let locale;
    try {
      locale = rules ? await purchaseLanguage(env, sourceRef, session) : SOURCE_LOCALE;
    } catch {
      // Leave the acknowledgment unclaimed for the next event.
      await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'stripe_unusable' });
      return;
    }
    const rendered = renderLegalNotice({
      kind: 'ack',
      locale,
      service: hostedService,
      interval: parsed.interval,
      unitAmount: parsed.unitAmount,
      withdrawal: withdrawalOn(env)
        ? { purchasedAt: parsed.startDate }
        : null,
      rules,
      guest,
    });
    if (!rendered) {
      await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'stripe_unusable' });
      return;
    }

    const claimed = await claimRenewalNotice(env.DB, {
      accountId,
      kind: 'ack',
      service: hostedService,
      renewalAt: 0,
      contentKey: sourceRef,
      activeSubscription: sourceRef,
      subject: rendered.subject,
      body: rendered.text,
      nowMs,
    });
    if (!claimed) return;

    try {
      await sendRenewalNoticeEmail({
        env,
        address,
        subject: rendered.subject,
        text: rendered.text,
        html: rendered.html,
      });
    } catch {
      await deleteRenewalNotice(env.DB, {
        accountId,
        kind: 'ack',
        service: hostedService,
        renewalAt: 0,
        contentKey: sourceRef,
      });
      await logSendFailed(env, { kind: 'ack', accountId, service: hostedService });
      return;
    }

    await logSent(env, { kind: 'ack', accountId, service: hostedService });
    await maybeSendFirstPurchaseThanks(env, { accountId, service: hostedService, sub, parsed, ackClaimedAt: nowMs, address, nowMs });
  } catch {
    // catch own errors so caller always finishes cleanly
  }
}

// The thank-you follows its confirmation within the hour or not at all. A renewal's confirmation
// went out at purchase, and so did that of every purchase made before the note existed.
const THANKS_FOLLOW_MS = 60 * 60 * 1000;
// A later event retries the note only once the confirmation has had time to go, so the note
// never arrives first.
const THANKS_SETTLE_MS = 60 * 1000;
// A confirmation that reaches an older subscription late is not a first purchase.
const THANKS_PURCHASE_WINDOW_SECONDS = 7 * 86400;

// Check this Stripe customer only. A sign-in can have others from guest purchases.
// An incomplete first payment is not a purchase. Break creation-time ties by ID.
async function isFirstStartedSubscription(env, sub) {
  if (typeof sub.customer !== 'string' || !sub.customer || !Number.isInteger(sub.created)) return false;
  const all = await listCustomerSubscriptions(env, sub.customer);
  return !all.some((other) => other?.id !== sub.id
    && other?.status !== 'incomplete'
    && other?.status !== 'incomplete_expired'
    && (!Number.isInteger(other?.created) || other.created < sub.created || (other.created === sub.created && other.id < sub.id)));
}

// After a written confirmation: the note from jer, sent once per sign-in, ever, and only when this
// subscription is the sign-in's first paid purchase. A scout's free service never reaches here.
async function maybeSendFirstPurchaseThanks(env, { accountId, service, sub, parsed, ackClaimedAt, address = null, nowMs }) {
  if (nowMs - ackClaimedAt > THANKS_FOLLOW_MS) return;
  if (Math.floor(nowMs / 1000) - parsed.startDate > THANKS_PURCHASE_WINDOW_SECONDS) return;
  try {
    if (await thanksNoteRuledOut(env.DB, accountId, sub.id)) return;
    if (await getActiveDeletionForAccount(env.DB, accountId)) {
      await logSkip(env, { kind: 'thanks', accountId, service, reason: 'deletion' });
      return;
    }
    const to = address || await resolvePrimaryAddress(env, accountId);
    if (!to) {
      await logSkip(env, { kind: 'thanks', accountId, service, reason: 'no_email' });
      return;
    }
    let first;
    try {
      first = await isFirstStartedSubscription(env, sub);
    } catch {
      await logSkip(env, { kind: 'thanks', accountId, service, reason: 'stripe_unusable' });
      return;
    }
    if (!first) return;
    const rendered = renderThanksNote({ service });
    if (!rendered) return;
    await claimAndSend(env, { accountId, kind: 'thanks', service, renewalAt: 0, contentKey: sub.id, rendered, address: to, nowMs });
  } catch {
    // The confirmation has gone; nothing here may undo it.
  }
}

export async function runRenewalReminders(env, nowMs = Date.now()) {
  const nowSec = Math.floor(nowMs / 1000);
  const rulesOn = subscriptionRulesOn(env);
  let afterAccountId = '';
  let afterService = '';
  const limit = 100;

  for (;;) {
    const page = await selectRenewalCandidatePage(env.DB, { afterAccountId, afterService, limit });
    if (page.length === 0) break;

    for (const candidate of page) {
      const { account_id: accountId, service: hostedService, source_ref: sourceRef } = candidate;
      if (hostedService === SPL_HOSTED_SERVICE && splSalesRetired(env)) {
        continue;
      }
      try {
        const deletion = await getActiveDeletionForAccount(env.DB, accountId);
        if (deletion) {
          await logSkip(env, { kind: 'reminder', accountId, service: hostedService, reason: 'deletion' });
          continue;
        }

        const address = await resolvePrimaryAddress(env, accountId);
        if (!address) {
          await logSkip(env, { kind: 'reminder', accountId, service: hostedService, reason: 'no_email' });
          continue;
        }

        let sub;
        try {
          sub = await getSubscription(env, sourceRef);
        } catch {
          await logSkip(env, { kind: 'reminder', accountId, service: hostedService, reason: 'stripe_unusable' });
          continue;
        }

        const parsed = validateSubscription(sub);
        if (!parsed) {
          await logSkip(env, { kind: 'reminder', accountId, service: hostedService, reason: 'stripe_unusable' });
          continue;
        }

        // A renewed annual year's cooling-off notice goes when the renewal is paid, from the
        // webhook; this sends it if that was missed.
        if (rulesOn) {
          await maybeSendCoolingOffNotice(env, { accountId, service: hostedService, sub, parsed, address, nowSec, nowMs, invoice: null });
        }

        // A subscription set to end is not going to renew, so it gets no notice saying it will.
        if (sub.cancel_at_period_end || sub.cancel_at != null) {
          await logSkip(env, { kind: 'reminder', accountId, service: hostedService, reason: 'cancel_pending' });
          continue;
        }

        const renewal = parsed.periodEnd;
        const diff = renewal - nowSec;
        if (!rulesOn) {
          if (diff < 25 * 86400 || diff > 40 * 86400) continue;
          if (!isAnniversaryRenewal(parsed.startDate, renewal, parsed.interval)) continue;
          const rendered = renderLegalNotice({
            kind: 'reminder',
            service: hostedService,
            interval: parsed.interval,
            unitAmount: parsed.unitAmount,
            renewalSeconds: renewal,
          });
          if (!rendered) {
            await logSkip(env, { kind: 'reminder', accountId, service: hostedService, renewalAt: renewal, reason: 'stripe_unusable' });
            continue;
          }
          await claimAndSend(env, { accountId, kind: 'reminder', service: hostedService, renewalAt: renewal, rendered, address, nowMs });
          continue;
        }

        // Under the subscription rules: an annual plan is reminded 60 to 70 days before each
        // renewal and again 35 to 40 days before it; a monthly plan 25 to 28 days before the
        // renewal at each six-month mark. Each is claimed once per renewal.
        const within = (from, to) => diff >= from * 86400 && diff <= to * 86400;
        let kind = null;
        if (parsed.interval === 'year') {
          if (within(60, 70)) kind = 'early_reminder';
          else if (within(35, 40)) kind = 'reminder';
        } else if (within(25, 28) && isSixMonthRenewal(parsed.startDate, renewal)) {
          kind = 'reminder';
        }
        if (!kind) continue;

        let paid;
        try {
          paid = await listPaidSubscriptionInvoices(env, sourceRef);
        } catch {
          await logSkip(env, { kind, accountId, service: hostedService, renewalAt: renewal, reason: 'stripe_unusable' });
          continue;
        }
        const locale = await renewalLanguage(env, sourceRef);
        const rendered = renderRulesReminder({
          service: hostedService,
          interval: parsed.interval,
          unitAmount: parsed.unitAmount,
          previousAmount: lastPayment(paid),
          renewalSeconds: renewal,
          nextRenewalSeconds: nextRenewalAfter(sub.billing_cycle_anchor ?? parsed.startDate, renewal, parsed.interval),
          early: kind === 'early_reminder',
          locale,
        });
        if (!rendered) {
          await logSkip(env, { kind, accountId, service: hostedService, renewalAt: renewal, reason: 'stripe_unusable' });
          continue;
        }

        await claimAndSend(env, { accountId, kind, service: hostedService, renewalAt: renewal, rendered, address, nowMs });
      } catch {
        // Continue processing other candidates
      }
    }

    if (page.length < limit) break;
    const last = page[page.length - 1];
    afterAccountId = last.account_id;
    afterService = last.service;
  }
}

// Claim, then send; a failed send gives the claim back so a later run retries it.
async function claimAndSend(env, { accountId, kind, service, renewalAt, contentKey = '', rendered, address, nowMs, activeSubscription }) {
  const claimed = await claimRenewalNotice(env.DB, {
    accountId,
    kind,
    service,
    renewalAt,
    contentKey,
    activeSubscription,
    subject: rendered.subject,
    body: rendered.text,
    nowMs,
  });
  if (!claimed) return;

  try {
    await sendRenewalNoticeEmail({
      env,
      address,
      subject: rendered.subject,
      text: rendered.text,
      html: rendered.html,
    });
  } catch {
    await deleteRenewalNotice(env.DB, { accountId, kind, service, renewalAt, contentKey });
    await logSendFailed(env, { kind, accountId, service, renewalAt });
    return;
  }

  await logSent(env, { kind, accountId, service, renewalAt });
}

// The amount of the last payment on a subscription, the purchase included, or null if none
// has been made.
function lastPayment(invoices) {
  const paid = invoices
    .filter((invoice) => Number.isInteger(invoice?.amount_paid) && invoice.amount_paid > 0)
    .sort((a, b) => Number(b.created ?? 0) - Number(a.created ?? 0));
  return paid[0]?.amount_paid ?? null;
}

// How long after a renewal the cron still looks for its payment, to send a cooling-off notice the
// webhook missed: past the longest retry schedule Stripe offers for a failed renewal payment.
const COOLING_OFF_BACKSTOP_SECONDS = 62 * 86400;

// An annual plan's renewal has been paid: its cooling-off notice goes out once for that renewal,
// in an email of its own, dated by the payment. From the webhook `invoice` is the paid renewal
// invoice; from the cron it is read, and the notice goes only if the payment was in the last day.
async function maybeSendCoolingOffNotice(env, { accountId, service, sub, parsed, address, nowSec, nowMs, invoice }) {
  const renewal = renewalStart(sub);
  if (parsed.interval !== 'year' || renewal == null || nowSec < renewal) return;
  let paidInvoice = invoice;
  if (!paidInvoice) {
    if (nowSec - renewal > COOLING_OFF_BACKSTOP_SECONDS) return;
    let invoices;
    try {
      invoices = await listPaidSubscriptionInvoices(env, sub.id);
    } catch {
      await logSkip(env, { kind: 'cooling_off', accountId, service, renewalAt: renewal, reason: 'stripe_unusable' });
      return;
    }
    paidInvoice = renewalInvoice(invoices, renewal);
    const paidAt = invoicePaidAt(paidInvoice);
    if (paidAt == null || nowSec - paidAt > 86400) return;
  } else if (renewalInvoice([paidInvoice], renewal) !== paidInvoice) {
    return;
  }
  const locale = await renewalLanguage(env, sub.id);
  const rendered = renderCoolingOffNotice({
    service,
    amountPaid: paidInvoice.amount_paid,
    paidAt: invoicePaidAt(paidInvoice),
    locale,
  });
  if (!rendered) {
    await logSkip(env, { kind: 'cooling_off', accountId, service, renewalAt: renewal, reason: 'stripe_unusable' });
    return;
  }
  await claimAndSend(env, { accountId, kind: 'cooling_off', service, renewalAt: renewal, rendered, address, nowMs, activeSubscription: sub.id });
}

// From the webhook, when an invoice is paid: with the subscription rules on, an annual renewal's
// invoice sends that renewal's cooling-off notice. Errors are its own, so the webhook finishes.
export async function maybeSendRenewalPaidNotice(env, { accountId, tag, subscription, invoice, nowMs = Date.now() }) {
  if (!subscriptionRulesOn(env) || invoice?.billing_reason !== 'subscription_cycle') return;
  const service = TAG_TO_HOSTED_SERVICE[tag];
  if (!service) return;
  if (service === SPL_HOSTED_SERVICE && splSalesRetired(env)) return;
  try {
    const parsed = validateSubscription(subscription);
    if (!parsed || parsed.interval !== 'year') return;
    const ent = await getEntitlement(env.DB, { accountId, service });
    if (!ent || ent.status !== 'active' || ent.source !== 'stripe' || ent.source_ref !== subscription.id) return;
    if (await getActiveDeletionForAccount(env.DB, accountId)) {
      await logSkip(env, { kind: 'cooling_off', accountId, service, reason: 'deletion' });
      return;
    }
    const address = await resolvePrimaryAddress(env, accountId);
    if (!address) {
      await logSkip(env, { kind: 'cooling_off', accountId, service, reason: 'no_email' });
      return;
    }
    await maybeSendCoolingOffNotice(env, {
      accountId, service, sub: subscription, parsed, address, nowSec: Math.floor(nowMs / 1000), nowMs, invoice,
    });
  } catch {
    // The webhook always finishes; the cron sends it if this did not.
  }
}

export async function runRenewalCatchUp(env, nowMs = Date.now()) {
  // Its words predate the subscription rules and no wording for it is approved under them, so
  // with the rules on it sends nothing.
  if (subscriptionRulesOn(env)) return { sent: 0, skipped: 0 };
  let sent = 0;
  let skipped = 0;
  let afterAccountId = '';
  let afterService = '';
  const limit = 100;

  for (;;) {
    const page = await selectRenewalCatchUpCandidatePage(env.DB, { afterAccountId, afterService, limit });
    if (page.length === 0) break;

    for (const candidate of page) {
      const { account_id: accountId, service: hostedService, source_ref: sourceRef } = candidate;
      if (hostedService === SPL_HOSTED_SERVICE && splSalesRetired(env)) {
        continue;
      }
      try {
        const deletion = await getActiveDeletionForAccount(env.DB, accountId);
        if (deletion) {
          await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'deletion' });
          skipped += 1;
          continue;
        }

        const address = await resolvePrimaryAddress(env, accountId);
        if (!address) {
          await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'no_email' });
          skipped += 1;
          continue;
        }

        let sub;
        try {
          sub = await getSubscription(env, sourceRef);
        } catch {
          await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'stripe_unusable' });
          skipped += 1;
          continue;
        }

        const parsed = validateSubscription(sub);
        if (!parsed) {
          await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'stripe_unusable' });
          skipped += 1;
          continue;
        }

        const rendered = renderLegalNotice({
          kind: 'catch_up',
          service: hostedService,
          interval: parsed.interval,
          unitAmount: parsed.unitAmount,
        });
        if (!rendered) {
          await logSkip(env, { kind: 'ack', accountId, service: hostedService, reason: 'stripe_unusable' });
          skipped += 1;
          continue;
        }

        const claimed = await claimRenewalNotice(env.DB, {
          accountId,
          kind: 'ack',
          service: hostedService,
          renewalAt: 0,
          contentKey: '',
          subject: rendered.subject,
          body: rendered.text,
          nowMs,
        });
        if (!claimed) continue;

        try {
          await sendRenewalNoticeEmail({
            env,
            address,
            subject: rendered.subject,
            text: rendered.text,
            html: rendered.html,
          });
        } catch {
          await deleteRenewalNotice(env.DB, {
            accountId,
            kind: 'ack',
            service: hostedService,
            renewalAt: 0,
            contentKey: '',
          });
          await logSendFailed(env, { kind: 'ack', accountId, service: hostedService });
          skipped += 1;
          continue;
        }

        await logSent(env, { kind: 'ack', accountId, service: hostedService });
        sent += 1;
      } catch {
        skipped += 1;
      }
    }

    if (page.length < limit) break;
    const last = page[page.length - 1];
    afterAccountId = last.account_id;
    afterService = last.service;
  }

  return { sent, skipped };
}

export async function runRenewalOneOff(env, { subject, body, nowMs = Date.now() }) {
  let sent = 0;
  let skipped = 0;
  let afterAccountId = '';
  const limit = 100;
  const contentKey = await computeOneOffContentKey(subject, body);
  const html = renderOneOffHtml(body);

  for (;;) {
    const page = await selectRenewalOneOffCandidatePage(env.DB, { afterAccountId, limit });
    if (page.length === 0) break;

    for (const candidate of page) {
      const { account_id: accountId } = candidate;
      try {
        const deletion = await getActiveDeletionForAccount(env.DB, accountId);
        if (deletion) {
          await logSkip(env, { kind: 'oneoff', accountId, reason: 'deletion' });
          skipped += 1;
          continue;
        }

        const address = await resolvePrimaryAddress(env, accountId);
        if (!address) {
          await logSkip(env, { kind: 'oneoff', accountId, reason: 'no_email' });
          skipped += 1;
          continue;
        }

        const claimed = await claimRenewalNotice(env.DB, {
          accountId,
          kind: 'oneoff',
          service: '',
          renewalAt: 0,
          contentKey,
          subject,
          body,
          nowMs,
        });
        if (!claimed) continue;

        try {
          await sendRenewalNoticeEmail({
            env,
            address,
            subject,
            text: body,
            html,
          });
        } catch {
          await deleteRenewalNotice(env.DB, {
            accountId,
            kind: 'oneoff',
            service: '',
            renewalAt: 0,
            contentKey,
          });
          await logSendFailed(env, { kind: 'oneoff', accountId });
          skipped += 1;
          continue;
        }

        await logSent(env, { kind: 'oneoff', accountId });
        sent += 1;
      } catch {
        skipped += 1;
      }
    }

    if (page.length < limit) break;
    const last = page[page.length - 1];
    afterAccountId = last.account_id;
  }

  return { sent, skipped };
}
