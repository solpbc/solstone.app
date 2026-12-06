import { cardinal, render } from './generated/esm/account/api.mjs';
import { CATALOGS } from './generated/esm/account/catalogs.mjs';

const SOURCE_LOCALE = 'en-US';
const PACKAGED = Object.keys(CATALOGS);

function matchPackagedLocale(rawTag, packaged) {
  const normalized = rawTag.trim().replaceAll('_', '-').toLowerCase();
  if (!normalized) return undefined;
  const exact = packaged.find((loc) => loc.toLowerCase() === normalized);
  if (exact) return exact;
  const parts = normalized.split('-');
  const primary = parts[0];
  if (primary === 'zh') {
    const sub = parts[1];
    if (sub === undefined || sub === 'hans' || sub === 'cn' || sub === 'sg' || sub === 'my') {
      return packaged.find((loc) => loc.toLowerCase() === 'zh-hans')
        ?? packaged.find((loc) => loc.toLowerCase() === 'zh');
    }
    if (sub === 'hant' || sub === 'tw' || sub === 'hk' || sub === 'mo') {
      return packaged.find((loc) => loc.toLowerCase() === 'zh-hant');
    }
    return undefined;
  }
  return packaged.find((loc) => loc.toLowerCase().split('-')[0] === primary);
}

export function resolveAccountLocale(requested, packaged = PACKAGED) {
  if (requested && requested.trim()) {
    return matchPackagedLocale(requested, packaged) ?? SOURCE_LOCALE;
  }
  const nonSource = packaged.filter((loc) => loc !== SOURCE_LOCALE);
  if (nonSource.length === 1) return nonSource[0];
  return SOURCE_LOCALE;
}

function resolveActiveLocale() {
  const requested = typeof process !== 'undefined' ? process.env?.SOLSTONE_LOCALE : undefined;
  return resolveAccountLocale(requested, PACKAGED);
}

const LOCALE = resolveActiveLocale();
const OPTIONS = { useIsolating: LOCALE !== SOURCE_LOCALE };

export function accountLocale() {
  return LOCALE;
}

export function htmlLang() {
  return LOCALE === SOURCE_LOCALE ? 'en' : LOCALE;
}

export function t(id, values = {}) {
  return render(LOCALE, id, Object.entries(values).map(([name, value]) => [name, String(value)]), OPTIONS);
}

export function countText(id, { count }) {
  return render(LOCALE, id, [['count', cardinal(count)]], OPTIONS);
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
