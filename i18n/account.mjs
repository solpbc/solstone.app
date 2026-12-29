import { AsyncLocalStorage } from 'node:async_hooks';
import { cardinal, negotiateAcceptLanguage, render } from './generated/esm/account/api.mjs';
import { CATALOGS } from './generated/esm/account/catalogs.mjs';
import { noticeId, STRIPE_LOCALES } from './contracts.mjs';
import { PRIVACY_LOCALES } from './privacy.mjs';
import { CANCEL_LOCALES, CHECKOUT_LOCALES, RENEWAL_LOCALES, TERMS_LOCALES, WITHDRAWAL_LOCALES } from './generated/terms-locales.mjs';

export const SOURCE_LOCALE = 'en-US';
export const PACKAGED_LOCALES = Object.freeze(Object.keys(CATALOGS));

const AUTONYMS = Object.freeze({
  'en-US': 'English',
  de: 'Deutsch',
  'es-419': 'español (Latinoamérica)',
  fr: 'français',
  hi: 'हिन्दी',
  id: 'Bahasa Indonesia',
  it: 'italiano',
  ja: '日本語',
  ko: '한국어',
  mr: 'मराठी',
  my: 'မြန်မာ',
  'pt-BR': 'português (Brasil)',
  te: 'తెలుగు',
  th: 'ไทย',
  'zh-Hans': '中文（简体）',
});

const RTL_LANGUAGES = new Set(['ar', 'fa', 'he', 'ps', 'sd', 'ug', 'ur', 'yi']);

const SINGLE_LANG_TAG_RE = /^[A-Za-z0-9_-]{1,64}$/;

const requestContext = new AsyncLocalStorage();

function parseLocale(rawTag) {
  if (typeof rawTag !== 'string') return null;
  const normalized = rawTag.trim().replaceAll('_', '-');
  if (!normalized || !SINGLE_LANG_TAG_RE.test(normalized)) return null;
  try {
    const loc = new Intl.Locale(normalized);
    if (!loc.language || loc.language === 'und') return null;
    return loc;
  } catch {
    return null;
  }
}

export function isPackagedLocale(tag, packaged = PACKAGED_LOCALES) {
  return typeof tag === 'string' && packaged.includes(tag);
}

export function localeSlug(locale) {
  return locale === SOURCE_LOCALE ? 'en' : locale.toLowerCase();
}

export function htmlLang(locale = accountLocale()) {
  return locale === SOURCE_LOCALE ? 'en' : locale;
}

export function localeAutonym(locale) {
  if (Object.hasOwn(AUTONYMS, locale)) return AUTONYMS[locale];
  try {
    const dn = new Intl.DisplayNames([locale], { type: 'language' });
    return dn.of(locale) || locale;
  } catch {
    return locale;
  }
}

export function localeDir(locale = accountLocale()) {
  const loc = parseLocale(locale);
  return loc && RTL_LANGUAGES.has(loc.language.toLowerCase()) ? 'rtl' : 'ltr';
}

const PICKER_LOCALE_ORDER = [
  'en-US',
  'id',
  'de',
  'es-419',
  'fr',
  'it',
  'pt-BR',
  'mr',
  'hi',
  'te',
  'th',
  'my',
  'zh-Hans',
  'ja',
  'ko',
];

export function pickerLocales(packaged = PACKAGED_LOCALES) {
  const rank = new Map(PICKER_LOCALE_ORDER.map((loc, idx) => [loc, idx]));
  const ordered = [...new Set(packaged)].sort((a, b) => {
    const ra = rank.has(a) ? rank.get(a) : PICKER_LOCALE_ORDER.length;
    const rb = rank.has(b) ? rank.get(b) : PICKER_LOCALE_ORDER.length;
    return ra !== rb ? ra - rb : a.localeCompare(b, 'en');
  });
  return ordered.map((locale) => ({
    locale,
    slug: localeSlug(locale),
    htmlLang: htmlLang(locale),
    autonym: localeAutonym(locale),
    dir: localeDir(locale),
  }));
}

export function resolveAccountLocale(requested, packaged = PACKAGED_LOCALES) {
  if (typeof requested === 'string' && requested.trim()) {
    return negotiateAcceptLanguage(requested, packaged, { fallback: SOURCE_LOCALE });
  }
  const nonSource = packaged.filter((loc) => loc !== SOURCE_LOCALE);
  if (nonSource.length === 1) return nonSource[0];
  return SOURCE_LOCALE;
}

export function resolveRequestLocale(acceptLanguage, queryLang, packaged = PACKAGED_LOCALES) {
  if (typeof queryLang === 'string') {
    const trimmed = queryLang.trim();
    if (trimmed && SINGLE_LANG_TAG_RE.test(trimmed)) {
      const matchedQuery = negotiateAcceptLanguage(trimmed, packaged, { fallback: null });
      if (matchedQuery !== null) {
        return { locale: matchedQuery, explicitSlug: localeSlug(matchedQuery) };
      }
      const combined = typeof acceptLanguage === 'string' && acceptLanguage.trim()
        ? `${trimmed}, ${acceptLanguage}`
        : trimmed;
      return {
        locale: negotiateAcceptLanguage(combined, packaged, { fallback: SOURCE_LOCALE }),
        explicitSlug: null,
      };
    }
  }
  return {
    locale: negotiateAcceptLanguage(acceptLanguage, packaged, { fallback: SOURCE_LOCALE }),
    explicitSlug: null,
  };
}

function resolveFallbackLocale() {
  const requested = typeof process !== 'undefined' ? process.env?.SOLSTONE_LOCALE : undefined;
  return resolveAccountLocale(requested, PACKAGED_LOCALES);
}

export function withRequestLocale(ctx, fn) {
  return requestContext.run({
    locale: ctx?.locale ?? SOURCE_LOCALE,
    explicitSlug: ctx?.explicitSlug ?? null,
    url: ctx?.url ?? null,
    method: ctx?.method ?? null,
  }, fn);
}

export function english(fn) {
  const current = requestContext.getStore();
  return requestContext.run(
    current
      ? { ...current, locale: SOURCE_LOCALE }
      : { locale: SOURCE_LOCALE, explicitSlug: null, url: null, method: null },
    fn,
  );
}

export function accountLocale() {
  return requestContext.getStore()?.locale ?? resolveFallbackLocale();
}

// A translated page says its prices are US dollars, because a bare "$" reads as the local
// currency in several languages. English keeps "$".
export function usdSign() {
  const locale = accountLocale();
  if (locale === SOURCE_LOCALE) return '$';
  return locale === 'pt-BR' ? 'US$\u00a0' : 'US$';
}

// "$20" or "$2.49" (translated: "US$20"): Stripe's unit amount in cents. The decimal
// separator is the one that language's catalog prices use: a comma in pt-BR, id and vi, a point elsewhere.
export function formatPlanPrice(plan) {
  const cents = plan.unitAmount;
  const amount = cents % 100 === 0 ? String(cents / 100) : (cents / 100).toFixed(2);
  return `${usdSign()}${['pt-BR', 'id', 'vi'].includes(accountLocale()) ? amount.replace('.', ',') : amount}`;
}

// Whether the reader's language has the whole services Terms. If not, they are shown in English.
export function termsTranslated() {
  return TERMS_LOCALES.includes(accountLocale());
}

export function withdrawalLocale(locale = accountLocale()) {
  return WITHDRAWAL_LOCALES.includes(locale) ? locale : SOURCE_LOCALE;
}

export function withWithdrawal(fn, locale = accountLocale()) {
  return requestContext.run({ ...requestContext.getStore(), locale: withdrawalLocale(locale) }, fn);
}

export function cancelLocale(locale = accountLocale()) {
  return CANCEL_LOCALES.includes(locale) ? locale : SOURCE_LOCALE;
}

export function checkoutLocale(locale = accountLocale()) {
  return CHECKOUT_LOCALES.includes(locale) ? locale : SOURCE_LOCALE;
}

export function stripeLocale(locale = accountLocale()) {
  return STRIPE_LOCALES[checkoutLocale(locale)] ?? 'en';
}

export function purchaseLocale(stripe) {
  return CHECKOUT_LOCALES.find((locale) => STRIPE_LOCALES[locale] === stripe) ?? SOURCE_LOCALE;
}

export function renewalLocale(locale = accountLocale()) {
  return RENEWAL_LOCALES.includes(locale) ? locale : SOURCE_LOCALE;
}

export function renewalLocaleForStripe(stripe, admitted = RENEWAL_LOCALES) {
  if (typeof stripe !== 'string' || !stripe) return SOURCE_LOCALE;
  return admitted.find((locale) => Object.hasOwn(STRIPE_LOCALES, locale) && STRIPE_LOCALES[locale] === stripe) ?? SOURCE_LOCALE;
}

export function withCancel(fn, locale = accountLocale()) {
  return requestContext.run({ ...requestContext.getStore(), locale: cancelLocale(locale) }, fn);
}

export function withCheckout(fn, locale = accountLocale()) {
  return requestContext.run({ ...requestContext.getStore(), locale: checkoutLocale(locale) }, fn);
}

export function withRenewal(fn, locale = accountLocale()) {
  return requestContext.run({ ...requestContext.getStore(), locale: renewalLocale(locale) }, fn);
}

// The message that says what is still in English, or null where nothing is left to say.
export function englishNoticeId(published = PRIVACY_LOCALES) {
  if (!termsTranslated()) return 'account.portal.english.notice';
  const id = noticeId(withdrawalLocale() !== SOURCE_LOCALE, cancelLocale() !== SOURCE_LOCALE, checkoutLocale() !== SOURCE_LOCALE);
  if (!published.includes(accountLocale())) return id;
  // Once the privacy policy is in the reader's language, the line stops naming it.
  if (id === noticeId(true, true, true)) return null;
  return id === noticeId(true, true, false) ? 'account.portal.english.notice.checkoutonly' : id;
}

// Resolve labels before switching to the language of a particular step.
// Mail instead calls this inside its own language, including English.
export function contractLabels() {
  return {
    cancel: withCancel(() => tPlain('account.cancel.cancelcontractshere')),
    confirm: withCancel(() => tPlain('account.cancel.cancelnow')),
    withdraw: withWithdrawal(() => tPlain('account.portal.withdrawfromcontracthere2')),
  };
}

export function fillLabels(text, labels) {
  return text.replaceAll(/\{\{(cancel|confirm|withdraw)\}\}/g, (_, name) => labels[name]);
}

export function contractService(service) {
  switch (service) {
    case 'spl_hosted': return tPlain('account.renewal.privatenetwork');
    case 'spb_hosted': return tPlain('account.renewal.encryptedbackup');
    case 'spp_hosted': return tPlain('account.renewal.confidentialprocessing');
    case 'sme_hosted': return 'solstone.me';
    default: return null;
  }
}

export function contractInterval(interval) {
  return tPlain(interval === 'year' ? 'account.billing.year' : 'account.billing.month');
}

export function explicitLocaleSlug() {
  return requestContext.getStore()?.explicitSlug ?? null;
}

export function requestUrl() {
  return requestContext.getStore()?.url ?? null;
}

export function requestMethod() {
  return requestContext.getStore()?.method ?? null;
}

const SKIP_LANG_EXACT = new Set([
  '/portal.css',
  '/sunarc.js',
  '/mark.svg',
  '/favicon.ico',
  '/apple-touch-icon.png',
  '/og-image.png',
  '/site.webmanifest',
  '/robots.txt',
  '/admin',
]);

const SKIP_LANG_PREFIXES = ['/fonts/', '/admin/', '/.well-known/'];

export const PORTAL_ORIGIN = 'https://services.solstone.app';

export function isUnsafePathname(pathname) {
  return typeof pathname !== 'string'
    || !pathname.startsWith('/')
    || pathname.startsWith('//')
    || pathname.startsWith('/\\');
}

export function shouldSkipLangPath(pathname) {
  if (isUnsafePathname(pathname)) return true;
  if (SKIP_LANG_EXACT.has(pathname)) return true;
  return SKIP_LANG_PREFIXES.some((prefix) => pathname.startsWith(prefix));
}

export function appendExplicitLang(target, slug = explicitLocaleSlug()) {
  if (!slug || typeof target !== 'string' || isUnsafePathname(target)) return target;
  let parsed;
  try {
    parsed = new URL(target, PORTAL_ORIGIN);
  } catch {
    return target;
  }
  if (parsed.origin !== PORTAL_ORIGIN || shouldSkipLangPath(parsed.pathname)) return target;
  parsed.searchParams.set('lang', slug);
  return `${parsed.pathname}${parsed.search}${parsed.hash}`;
}

export function appendExplicitLangOrigin(target, slug = explicitLocaleSlug(), origin = PORTAL_ORIGIN) {
  if (!slug || typeof target !== 'string') return target;
  if (target.startsWith('/')) return appendExplicitLang(target, slug);
  let parsed;
  try {
    parsed = new URL(target);
  } catch {
    return target;
  }
  if (parsed.origin !== origin || shouldSkipLangPath(parsed.pathname)) return target;
  parsed.searchParams.set('lang', slug);
  return parsed.toString();
}

// Korean joins its endings and units to the word before them ("5개월"), and Chrome
// starts a new line at an isolation mark, which splits that word. Text with
// right-to-left letters keeps the marks, to keep its order.
export function joinKorean(text, locale) {
  return locale !== 'ko' || /[\u0590-\u08ff\ufb1d-\ufdcf\ufdf0-\ufdff\ufe70-\ufefc]/.test(text) ? text : text.replace(/[\u2068\u2069]/g, '');
}

// Italian shortens an article before the 8th and the 11th: "l'8 gennaio 2027", "dall'11 marzo 2027".
const ELIDED = { il: "l'", al: "all'", del: "dell'", dal: "dall'" };
export function elideDates(text, locale = accountLocale()) {
  return locale !== 'it' ? text
    : text.replaceAll(/\b(il|al|del|dal) (?=\u2068?(?:8|11) \p{L}+ \d{4})/gu, (_, article) => ELIDED[article]);
}

// Only a message given such a date or moment is changed, so words an owner typed stay as they were.
function fitDates(text, values) {
  return Object.values(values).some((value) => /^(?:8|11) \p{L}+ \d{4}(?:, \d\d:\d\d UTC)?$/u.test(value)) ? elideDates(text) : text;
}

export function t(id, values = {}) {
  const locale = accountLocale();
  return fitDates(joinKorean(render(locale, id, Object.entries(values).map(([name, value]) => [name, String(value)]), {
    useIsolating: locale !== SOURCE_LOCALE,
  }), locale), values);
}

export function tPlain(id, values = {}) {
  const locale = accountLocale();
  return fitDates(render(locale, id, Object.entries(values).map(([name, value]) => [name, String(value)]), {
    useIsolating: false,
  }), values);
}

// The marks the code writes around messages follow the language of the text. Thai has no full
// stop, and Japanese and Chinese put no space between sentences.
const FULL_STOPS = { hi: '।', ja: '。', my: '။', th: '', 'zh-Hans': '。' };

export function fullStop() {
  return FULL_STOPS[accountLocale()] ?? '.';
}

export function sentencesTouch(locale = accountLocale()) {
  return locale === 'ja' || locale === 'zh-Hans';
}

export function joinSentences(...sentences) {
  return sentences.filter(Boolean).join(sentencesTouch() ? '' : ' ');
}

// Between a name and the address after it.
export function listComma() {
  return { ja: '、', 'zh-Hans': '，' }[accountLocale()] ?? ', ';
}

// A message that brings the space before it, because it follows another sentence.
export function nextSentence(text) {
  return sentencesTouch() ? text.replace(/^\u2068? \u2069?/, '') : text;
}

// A message whose last slot brings the English full stop with it.
export function ownFullStop(text) {
  return text.replace(/\.$/, () => fullStop());
}

export function countText(id, { count }) {
  const locale = accountLocale();
  return joinKorean(render(locale, id, [['count', cardinal(count)]], {
    useIsolating: locale !== SOURCE_LOCALE,
  }), locale);
}

// These call sites replaced literal HTML text. Preserve its existing entity
// spellings and keep catalog text from forming tags or ending an attribute.
export function htmlText(id) {
  return t(id).replaceAll('<', '&lt;');
}

export function attrText(id) {
  return htmlText(id).replaceAll('"', '&quot;');
}

// Preserve the inline script's quote style and prevent a closing script tag.
export function scriptText(id, quote) {
  const encoded = JSON.stringify(t(id)).slice(1, -1).replaceAll('<', '\\u003c');
  return quote === '"'
    ? `"${encoded}"`
    : `'${encoded.replaceAll(/\\(.)|'/g, (part, escaped) => escaped === '"' ? '"' : part === "'" ? "\\'" : part)}'`;
}

// A sentence that ends in a link. The message owns the space before the link
// and the full stop after it. Both arguments are HTML.
export function linkedSentence(lead, link) {
  const html = { 1: lead, 2: link };
  return t('account.portal.linkedsentence', { lead: '[1]', link: '[2]' })
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll(/\[([12])\]/g, (_, index) => html[index]);
}

// Terms paragraphs own their complete sentences. Only the tags supplied
// by the template can replace the numbered markers in the escaped text.
export function termsText(id, tags) {
  const text = id.startsWith('account.cancel.') ? fillLabels(tPlain(id), contractLabels()) : tPlain(id);
  return text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll(/\[(\d+)\]/g, (marker, index) => tags[Number(index) - 1] ?? marker);
}
