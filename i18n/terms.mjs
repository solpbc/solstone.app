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

export function withdrawalLocales({ source_locale: source, messages }, terms) {
  const needed = messages.filter(({ id }) => id.startsWith('account.withdrawal.')
    && id !== 'account.withdrawal.tickstartmyservicenowcontinue');
  const byId = new Map(messages.map((row) => [row.id, row]));
  for (const id of withdrawalExtras) {
    const row = byId.get(id);
    if (!row) return [];
    needed.push(row);
  }
  const notice = (id, locale) => byId.get(id).translations.find((row) => row.locale === locale)?.branches;
  return coverage(source, needed).complete.filter((locale) => terms.includes(locale)
    && JSON.stringify(notice(WITHDRAWAL_NOTICE, locale)) !== JSON.stringify(notice(TERMS_NOTICE, locale)));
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
  const english = new Map([...source.matchAll(/^(account\.terms\.\S+) = (.*)$/gm)].map(([, id, text]) => [id, text]));
  const seen = new Set();
  for (const { id, en, tr } of rows) {
    if (!english.has(id)) throw new Error(`Not a Terms message: ${id}`);
    if (seen.has(id)) throw new Error(`Repeated: ${id}`);
    seen.add(id);
    if (en !== english.get(id)) throw new Error(`The English has changed: ${id}`);
    if (typeof tr !== 'string' || !tr.trim() || tr.includes('\n')) throw new Error(`Expected one line of text: ${id}`);
    // Slots hold the page's tags as [1], [2] and so on: an odd one opens and the next closes it.
    const markers = [...tr.matchAll(/\{ \$(slot-\d+) \}/g)]
      .map(([, slot]) => /^\[(\d+)\]$/.exec(slots(id)[slot] ?? '')?.[1]).filter(Boolean).map(Number);
    if (markers.length % 2 || markers.some((n, i) => (i % 2 ? n !== markers[i - 1] + 1 : n % 2 !== 1))) {
      throw new Error(`Tags don't open and close in order: ${id}`);
    }
  }
  const missing = [...english.keys()].filter((id) => !seen.has(id));
  if (missing.length) throw new Error(`Missing ${missing.length}: ${missing.join(', ')}`);
  if (typeof notice !== 'string' || !notice.trim() || notice.includes('\n')) throw new Error('Expected one line for the notice');
  if (existing.split('\n').some((line) => line.endsWith(` = ${notice}`))) {
    throw new Error('That notice line is already in use, so it may still name the Terms');
  }
  return [`${TERMS_NOTICE} = ${notice}`, ...rows.map(({ id, tr }) => `${id} = ${tr}`)].join('\n\n') + '\n';
}
