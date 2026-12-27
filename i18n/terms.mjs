import { checkRow, messages } from './rows.mjs';

// The services Terms are shown in a language only when the whole document is translated.
// The notice that stops naming them as English travels with them, so the two always agree.
export const TERMS_PREFIX = 'account.terms.';
export const TERMS_NOTICE = 'account.portal.english.notice.withterms';

// A missing row compiles to English text, so the portal can't tell. Count current translations here.
export function termsLocales({ source_locale: source, messages }) {
  const needed = messages.filter(({ id }) => id.startsWith(TERMS_PREFIX) || id === TERMS_NOTICE);
  return coverage(source, needed);
}

// The checkout prompt is shown alongside withdrawal messages but belongs to checkout.
// The shorter notice arrives with the first translation, including its English source.
export const WITHDRAWAL_NOTICE = 'account.portal.english.notice.withwithdrawal';
const withdrawalExtras = [
  'account.portal.withdrawfromcontracthere2',
  'account.portal.confirmwithdrawal',
  'account.portal.wekeepyourencryptedbackupcopyfor',
  WITHDRAWAL_NOTICE,
];

// `partial` names a language that has the shorter notice, so its step was meant to be translated.
export function withdrawalLocales({ source_locale: source, messages: all }, terms) {
  const needed = all.filter(({ id }) => id.startsWith('account.withdrawal.')
    && id !== 'account.withdrawal.tickstartmyservicenowcontinue');
  const byId = new Map(all.map((row) => [row.id, row]));
  for (const id of withdrawalExtras) {
    const row = byId.get(id);
    if (!row) return { complete: [], partial: [] };
    needed.push(row);
  }
  const notice = (id, locale) => byId.get(id).translations.find((row) => row.locale === locale)?.branches;
  const { complete, partial } = coverage(source, needed);
  return {
    complete: complete.filter((locale) => terms.includes(locale)
      && JSON.stringify(notice(WITHDRAWAL_NOTICE, locale)) !== JSON.stringify(notice(TERMS_NOTICE, locale))),
    partial: partial.filter(({ locale }) => notice(WITHDRAWAL_NOTICE, locale)),
  };
}

function coverage(source, needed) {
  const counts = {};
  for (const { translations } of needed) {
    for (const { locale } of translations) {
      if (locale !== source) counts[locale] = (counts[locale] ?? 0) + 1;
    }
  }
  const locales = Object.keys(counts).sort();
  return {
    complete: locales.filter((locale) => counts[locale] === needed.length),
    partial: locales.filter((locale) => counts[locale] < needed.length)
      .map((locale) => ({ locale, have: counts[locale], need: needed.length })),
  };
}

// `source` is the English FTL, `slots` gives a message's slot values by name, and `existing`
// is the language's other FTL files joined.
export function termsFtl({ source, slots, existing, rows, notice }) {
  const english = new Map([...messages(source)].filter(([id]) => id.startsWith(TERMS_PREFIX)));
  const seen = new Set();
  for (const row of rows) {
    if (!english.has(row.id)) throw new Error(`Not a Terms message: ${row.id}`);
    if (seen.has(row.id)) throw new Error(`Repeated: ${row.id}`);
    seen.add(row.id);
    checkRow(row, english.get(row.id), slots);
  }
  const missing = [...english.keys()].filter((id) => !seen.has(id));
  if (missing.length) throw new Error(`Missing ${missing.length}: ${missing.join(', ')}`);
  if (typeof notice !== 'string' || !notice.trim() || notice.includes('\n')) throw new Error('Expected one line for the notice');
  if (existing.split('\n').some((line) => line.endsWith(` = ${notice}`))) {
    throw new Error('That notice line is already in use, so it may still name the Terms');
  }
  return [`${TERMS_NOTICE} = ${notice}`, ...rows.map(({ id, tr }) => `${id} = ${tr}`)].join('\n\n') + '\n';
}
