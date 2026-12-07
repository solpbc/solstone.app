import { AsyncLocalStorage } from 'node:async_hooks';
import { cardinal, render } from './generated/esm/account/api.mjs';
import { CATALOGS } from './generated/esm/account/catalogs.mjs';

export const SOURCE_LOCALE = 'en-US';
export const PACKAGED_LOCALES = Object.freeze(Object.keys(CATALOGS));

// CLDR territory containment for UN M.49 region 419 (Latin America and the Caribbean)
// plus US Spanish, matching the desktop locale resolver.
const ES_419_REGIONS = new Set([
  'AR', 'BO', 'BR', 'BZ', 'CL', 'CO', 'CR', 'CU', 'DO', 'EC', 'GT',
  'HN', 'MX', 'NI', 'PA', 'PE', 'PR', 'PY', 'SV', 'US', 'UY', 'VE',
]);

// Explicit mutually intelligible sibling fallback for Spanish when no bare `es` bundle ships.
const SIBLING_LOCALES = Object.freeze({
  es: 'es-419',
  'es-es': 'es-419',
});

const AUTONYMS = Object.freeze({
  'en-US': 'English',
  de: 'Deutsch',
  'es-419': 'español (Latinoamérica)',
  fr: 'français',
  hi: 'हिन्दी',
  it: 'italiano',
  my: 'မြန်မာ',
  te: 'తెలుగు',
  th: 'ไทย',
  'zh-Hans': '中文（简体）',
});

const RTL_LANGUAGES = new Set(['ar', 'fa', 'he', 'ps', 'sd', 'ug', 'ur', 'yi']);

// RFC 9110 § 12.4.2 qvalue (0..1, up to 3 fractional digits; empty fraction like `0.` rejected).
const Q_VALUE_RE = /^(?:0(?:\.[0-9]{1,3})?|1(?:\.0{1,3})?)$/;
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

function compilePackaged(packaged) {
  const entries = [];
  for (const raw of packaged) {
    const loc = parseLocale(raw);
    if (!loc) continue;
    const max = loc.maximize();
    entries.push({
      raw,
      lower: raw.toLowerCase(),
      baseLower: loc.baseName.toLowerCase(),
      lang: loc.language.toLowerCase(),
      script: loc.script || '',
      region: loc.region ? loc.region.toUpperCase() : '',
      maxScript: max.script || '',
    });
  }
  return entries;
}

const DEFAULT_ENTRIES = compilePackaged(PACKAGED_LOCALES);

function packagedEntries(packaged) {
  return packaged === PACKAGED_LOCALES ? DEFAULT_ENTRIES : compilePackaged(packaged);
}

function parseAcceptLanguage(header) {
  if (typeof header !== 'string' || !header.trim()) return [];
  const entries = [];
  const parts = header.split(',');
  for (let i = 0; i < parts.length; i++) {
    const segments = parts[i].split(';');
    const rawTag = segments[0].trim();
    if (!rawTag || rawTag === '*') continue;
    let q = 1;
    let seenQ = false;
    let valid = true;
    for (let j = 1; j < segments.length; j++) {
      const param = segments[j].trim();
      if (!param) {
        valid = false;
        break;
      }
      const eq = param.indexOf('=');
      if (eq === -1) {
        valid = false;
        break;
      }
      const key = param.slice(0, eq);
      const val = param.slice(eq + 1);
      const trimmedKey = key.trim();
      if (trimmedKey === 'q' || trimmedKey === 'Q') {
        if (key !== trimmedKey || seenQ || !Q_VALUE_RE.test(val)) {
          valid = false;
          break;
        }
        seenQ = true;
        q = Number(val);
      }
    }
    if (!valid || !Number.isFinite(q) || q <= 0 || q > 1) continue;
    entries.push({ tag: rawTag, q, index: i });
  }
  entries.sort((a, b) => b.q - a.q || a.index - b.index);
  return entries;
}

function matchLocale(loc, entries, state) {
  const findExact = (lower) => entries.find((e) => e.lower === lower || e.baseLower === lower)?.raw;
  const baseLower = loc.baseName.toLowerCase();
  const exact = findExact(baseLower);
  if (exact) return exact;

  const lang = loc.language.toLowerCase();
  const max = loc.maximize();
  const maxScript = max.script || '';
  const region = loc.region ? loc.region.toUpperCase() : '';
  const script = loc.script || '';

  if (lang === 'zh') {
    const isBareZh = !script && !region;
    if (maxScript !== 'Hans') {
      if (maxScript === 'Hant') {
        const hant = findExact('zh-hant');
        if (hant) return hant;
      }
      state.blockBareZh = true;
      return undefined;
    }
    if (isBareZh && state.blockBareZh) return undefined;
    return findExact('zh-hans') ?? findExact('zh');
  }

  if (region) {
    const byRegion = entries.find(
      (e) => e.lang === lang && e.maxScript === maxScript && e.region === region,
    );
    if (byRegion) return byRegion.raw;
    if (lang === 'es' && maxScript === 'Latn' && ES_419_REGIONS.has(region)) {
      const latam = findExact('es-419');
      if (latam) return latam;
    }
  }

  if (script) {
    const byScript = entries.find(
      (e) => e.lang === lang && e.script === script && !e.region,
    );
    if (byScript) return byScript.raw;
  }

  if (lang === 'en' && maxScript === 'Latn') {
    const en = findExact('en-us')
      ?? entries.find((e) => e.lang === 'en' && !e.region && e.maxScript === 'Latn')?.raw;
    if (en) return en;
  }

  const bare = entries.find(
    (e) => e.lang === lang && !e.region && e.maxScript === maxScript,
  );
  if (bare) return bare.raw;

  if (!script || script === 'Latn') {
    const siblingKey = region ? `${lang}-${region.toLowerCase()}` : lang;
    const sibling = SIBLING_LOCALES[siblingKey];
    if (sibling) {
      const hit = findExact(sibling);
      if (hit) return hit;
    }
  }

  return undefined;
}

function negotiateAcceptLanguage(header, entries, state) {
  for (const item of parseAcceptLanguage(header)) {
    const loc = parseLocale(item.tag);
    if (!loc) continue;
    const matched = matchLocale(loc, entries, state);
    if (matched) return matched;
  }
  return undefined;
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
  'de',
  'es-419',
  'fr',
  'it',
  'hi',
  'te',
  'th',
  'my',
  'zh-Hans',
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
    const entries = packagedEntries(packaged);
    return negotiateAcceptLanguage(requested, entries, { blockBareZh: false }) ?? SOURCE_LOCALE;
  }
  const nonSource = packaged.filter((loc) => loc !== SOURCE_LOCALE);
  if (nonSource.length === 1) return nonSource[0];
  return SOURCE_LOCALE;
}

export function resolveRequestLocale(acceptLanguage, queryLang, packaged = PACKAGED_LOCALES) {
  const entries = packagedEntries(packaged);
  const state = { blockBareZh: false };
  if (typeof queryLang === 'string' && queryLang.trim()) {
    const parsedQuery = parseLocale(queryLang);
    if (parsedQuery) {
      const matchedQuery = matchLocale(parsedQuery, entries, state);
      if (matchedQuery) {
        return { locale: matchedQuery, explicitSlug: localeSlug(matchedQuery) };
      }
    }
  }
  const matchedHeader = negotiateAcceptLanguage(acceptLanguage, entries, state);
  return { locale: matchedHeader ?? SOURCE_LOCALE, explicitSlug: null };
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

export function t(id, values = {}) {
  const locale = accountLocale();
  return render(locale, id, Object.entries(values).map(([name, value]) => [name, String(value)]), {
    useIsolating: locale !== SOURCE_LOCALE,
  });
}

export function tPlain(id, values = {}) {
  const locale = accountLocale();
  return render(locale, id, Object.entries(values).map(([name, value]) => [name, String(value)]), {
    useIsolating: false,
  });
}

export function countText(id, { count }) {
  const locale = accountLocale();
  return render(locale, id, [['count', cardinal(count)]], {
    useIsolating: locale !== SOURCE_LOCALE,
  });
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

// Terms paragraphs own their complete sentences. Only the tags supplied
// by the template can replace the numbered markers in the escaped text.
export function termsText(id, tags) {
  return t(id)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll(/\[(\d+)\]/g, (marker, index) => tags[Number(index) - 1] ?? marker);
}
