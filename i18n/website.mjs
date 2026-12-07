import { render } from './generated/esm/website/api.mjs';
import { CATALOGS } from './generated/esm/website/catalogs.mjs';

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

export function resolveWebsiteLocale(requested, packaged = PACKAGED) {
  if (requested && requested.trim()) {
    return matchPackagedLocale(requested, packaged) ?? SOURCE_LOCALE;
  }
  const nonSource = packaged.filter((loc) => loc !== SOURCE_LOCALE);
  if (nonSource.length === 1) return nonSource[0];
  return SOURCE_LOCALE;
}

function resolveActiveLocale() {
  const requested = typeof process !== 'undefined' ? process.env?.SOLSTONE_LOCALE : undefined;
  return resolveWebsiteLocale(requested, PACKAGED);
}

const locale = resolveActiveLocale();

export function websiteLocale() {
  return locale;
}

export function websiteHtmlLang() {
  return locale === SOURCE_LOCALE ? 'en' : locale;
}

export function websiteText(id, values = {}) {
  return render(locale, id, Object.entries(values).map(([name, value]) => [name, String(value)]), {
    useIsolating: false,
  });
}

function escapeHtml(text) {
  return text.replace(/[&<>"]/g, (ch) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[ch]));
}

export function websiteTemplate(source, message = websiteText, activeLocale = locale) {
  let rendered = source.replace(/\[\[i18n:([a-z0-9.-]+)\]\]/g, (_, id) => (
    websiteTemplate(message(id), message, activeLocale)
  ));
  if (activeLocale !== SOURCE_LOCALE) {
    if (rendered.includes('<html lang="en">')) {
      rendered = rendered.replace('<html lang="en">', `<html lang="${escapeHtml(activeLocale)}">`);
    }
    if (rendered.includes('</footer>') && !rendered.includes('footer-english-notice')) {
      const notice = escapeHtml(message('site.chrome.english.notice'));
      rendered = rendered.replace(
        '</footer>',
        `<p class="footer-english-notice" style="margin:10px 0 0;font-size:0.84rem">${notice}</p></footer>`,
      );
    }
  }
  return rendered;
}
