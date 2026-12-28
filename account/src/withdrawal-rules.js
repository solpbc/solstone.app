import { accountLocale, english, sentencesTouch, SOURCE_LOCALE, t, tPlain, withWithdrawal } from '../../i18n/account.mjs';
import { formatBurmeseDate } from '../../i18n/burmese-date.mjs';

// The withdrawal right's two constants, kept apart from withdrawal.js so the renewal notices,
// checkout and pages can read them without importing the withdrawal handlers.

// Every paid subscription can be withdrawn from within 14 days of buying it, for a full
// refund. With the subscription rules on, payment of each annual renewal opens another
// window for that renewal (withdrawalWindowStart in renewed-year.js).
//
// The law ends the period at the end of the 14th day after the day of purchase, in the buyer's
// own day, carried past a weekend or public holiday to the end of the next working day, and an
// hour either way at a clock change. No one moment is right everywhere, so owners are shown the
// rule itself, never a computed date, and any withdrawal up to purchase + 21 days is honoured:
// that covers every timezone, the longest holiday roll and a clock change.
export const WITHDRAWAL_WINDOW_SECONDS = 21 * 86400;

// Until purchase + 15 days the door can restate the rule with its date ("until the end of the
// 14th day after DATE"); after that the rule could read as passed while the door still works,
// so the door says only that withdrawing still works.
export const WITHDRAWAL_RULE_SHOWN_SECONDS = 15 * 86400;

// The door, the "start my service now" box and the withdrawal disclosures are one switch.
// It stays off (anything but the exact string "on") until the approved wording and the terms
// that promise the refund publish together, so a deploy before then shows owners none of it.
export function withdrawalOn(env) {
  return env?.WITHDRAWAL_DOOR === 'on';
}

// The last moment a withdrawal from a subscription bought at `purchasedAt` (Unix seconds) is honoured.
export function withdrawalUntil(purchasedAt) {
  return Number.isInteger(purchasedAt) ? purchasedAt + WITHDRAWAL_WINDOW_SECONDS : null;
}

// Whether the door may still restate the rule with its date.
export function withdrawalRuleShown(purchasedAt, nowSeconds) {
  return Number.isInteger(purchasedAt) && nowSeconds < purchasedAt + WITHDRAWAL_RULE_SHOWN_SECONDS;
}

// UK consumer law lets a service start inside the withdrawal period only at the owner's
// express request, so while the door is on checkout needs the unticked "start my service now"
// box ticked, and the time of that request is kept in our own records with the subscription,
// never sent to Stripe. Enforced here, on the server, not by the form. With the door off nothing
// is asked and nothing changes.
export function startNowRequest(env, form, nowMs = Date.now()) {
  if (!withdrawalOn(env)) return { refused: false, withdrawal: false, requestedAt: null };
  if (form?.get('start_now')?.toString() !== 'yes') return { refused: true, withdrawal: true, requestedAt: null };
  return { refused: false, withdrawal: true, requestedAt: nowMs };
}

const MONTHS = english(() => [t('account.withdrawalrules.january'), t('account.withdrawalrules.february'), t('account.withdrawalrules.march'), t('account.withdrawalrules.april'), t('account.withdrawalrules.may'), t('account.withdrawalrules.june'), t('account.withdrawalrules.july'), t('account.withdrawalrules.august'), t('account.withdrawalrules.september'), t('account.withdrawalrules.october'), t('account.withdrawalrules.november'), t('account.withdrawalrules.december')]);

// These read the withdrawal language, never the language of an unrelated billing message.
export function withdrawalService(service, retired = false) {
  return withWithdrawal(() => {
    switch (service) {
      case 'spl_hosted': return tPlain(retired ? 'account.withdrawal.retired' : 'account.withdrawal.privatenetwork');
      case 'spb_hosted': return tPlain('account.withdrawal.encryptedbackup');
      case 'spp_hosted': return tPlain('account.withdrawal.confidentialprocessing');
      case 'sme_hosted': return 'solstone.me';
      default: return null;
    }
  });
}

export function withdrawalInterval(interval) {
  return tPlain(interval === 'month' ? 'account.withdrawal.month' : 'account.withdrawal.year');
}

export function withdrawalDate(seconds) {
  return formatLongDate(seconds, accountLocale());
}

// "September 25, 2026", in UTC.
export function formatLongDate(seconds, locale = SOURCE_LOCALE) {
  if (!Number.isFinite(seconds)) return '';
  const d = new Date(seconds * 1000);
  if (locale !== SOURCE_LOCALE) {
    if (locale === 'my') return formatBurmeseDate(d);
    const date = d.toLocaleDateString(locale, { dateStyle: 'long', timeZone: 'UTC', calendar: 'gregory', numberingSystem: 'latn' });
    // The first of the month is an ordinal in French and Portuguese: "1er janvier 2027".
    const first = { fr: '1er ', 'pt-BR': '1º ' }[locale];
    return first ? date.replace(/^1 /, first) : date;
  }
  return `${MONTHS[d.getUTCMonth()]} ${d.getUTCDate()}, ${d.getUTCFullYear()}`;
}

// "October 10, 2026, 23:41 UTC": a moment to the minute, as the withdrawal deadline and the
// submission time are shown. Japanese and Chinese have no comma there, and Burmese uses "၊".
export function formatMomentUtc(seconds, locale = SOURCE_LOCALE) {
  if (!Number.isFinite(seconds)) return '';
  const d = new Date(seconds * 1000);
  const comma = sentencesTouch(locale) ? '' : locale === 'my' ? '၊' : ',';
  return `${formatLongDate(seconds, locale)}${comma} ${String(d.getUTCHours()).padStart(2, '0')}:${String(d.getUTCMinutes()).padStart(2, '0')} UTC`;
}

// A scheduled end is an exclusive boundary. An immediate cancellation ends on that day.
export function lastServiceSeconds(endsAt, today = false) {
  return today ? endsAt : endsAt - 86400;
}
