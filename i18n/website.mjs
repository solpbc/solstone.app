import { negotiateAcceptLanguage, render } from './generated/esm/website/api.mjs';
import { CATALOGS } from './generated/esm/website/catalogs.mjs';
import { SITE_PRIVACY_ONLY_LOCALES, SITE_SOME_STEPS_LOCALES } from './generated/terms-locales.mjs';
import { PRIVACY_LOCALES, privacySlug, withPrivacyLanguage } from './privacy.mjs';

export const SOURCE_LOCALE = 'en-US';
export const PACKAGED_LOCALES = Object.keys(CATALOGS);
export const SITE_ORIGIN = 'https://solstone.app';

const RTL_LANGUAGES = new Set([
  'ar', 'arc', 'dv', 'fa', 'ha', 'he', 'khw', 'ks', 'ku', 'ps', 'ur', 'yi',
]);

const AUTONYMS = {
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
  vi: 'Tiếng Việt',
  'zh-Hans': '中文（简体）',
};

const SINGLE_LANG_TAG_RE = /^[A-Za-z0-9_-]{1,64}$/;

// Explicit allowlist of localized catalog HTML templates.
export const LOCALIZED_TEMPLATES = [
  { template: 'index.html', route: '/', indexable: true, isStatic: true },
  { template: 'install.html', route: '/install', indexable: true, isStatic: true },
  { template: 'mobile.html', route: '/mobile', indexable: true, isStatic: true },
  { template: 'integrate.html', route: '/integrate', indexable: true, isStatic: true },
  { template: 'gallery.html', route: '/gallery', indexable: true, isStatic: true },
  { template: 'features.html', route: '/features', indexable: true, isStatic: true },
  { template: 'features/evidence.html', route: '/features/evidence', indexable: true, isStatic: true },
  { template: 'features/custody.html', route: '/features/custody', indexable: true, isStatic: true },
  { template: 'features/devices.html', route: '/features/devices', indexable: true, isStatic: true },
  { template: 'brand.html', route: '/brand', indexable: true, isStatic: true },
  { template: 'brand/logo.html', route: '/brand/logo', indexable: true, isStatic: true, pickerPlacement: 'logo' },
  { template: 'brand/dayground.html', route: '/brand/dayground', indexable: true, isStatic: true, isDayground: true },
  { template: 'brand/stickers.html', route: '/brand/stickers', indexable: true, isStatic: true },
  { template: 'join.html', route: '/join', indexable: false, isStatic: true, pickerPlacement: 'join' },
  { template: 'download.html', route: '/download', indexable: true, isStatic: false },
  { template: 'download-mac.html', route: '/download/mac', indexable: true, isStatic: false },
  { template: 'download-macos.html', route: '/download/macos', indexable: true, isStatic: false },
  { template: 'download-journal.html', route: '/download/journal', indexable: true, isStatic: false },
  { template: 'download-windows.html', route: '/download/windows', indexable: true, isStatic: false },
  { template: 'download-journal-windows.html', route: '/download/journal/windows', indexable: true, isStatic: false },
  { template: 'download-android.html', route: '/download/android', indexable: true, isStatic: false },
  { template: '404.html', route: '/', indexable: false, isStatic: false, isError: true },
];

export const STATIC_PAGE_ROUTES = new Set(
  LOCALIZED_TEMPLATES.filter((entry) => entry.isStatic).map((entry) => entry.route),
);

export const RELEASE_ROUTES = [
  '/releases',
  '/releases/macos',
  '/releases/journal-macos',
  '/releases/windows',
  '/releases/linux',
  '/releases/android',
  '/releases/wear',
  '/releases/ios',
  '/releases/browser',
  '/releases/garmin',
];

export const LOCALIZED_ROUTES = new Set([
  ...LOCALIZED_TEMPLATES.filter((entry) => !entry.isError).map((entry) => entry.route),
  ...RELEASE_ROUTES,
]);

function parseLocale(rawTag) {
  const normalized = String(rawTag ?? '').trim().replaceAll('_', '-');
  if (!normalized || normalized === '*') return null;
  try {
    return new Intl.Locale(normalized);
  } catch {
    return null;
  }
}

export function negotiateWebsiteLocale(acceptLanguage, packaged = PACKAGED_LOCALES) {
  return negotiateAcceptLanguage(acceptLanguage, packaged, { fallback: SOURCE_LOCALE });
}

export function resolveWebsiteLocale(requested, packaged = PACKAGED_LOCALES) {
  if (typeof requested === 'string' && requested.trim()) {
    const trimmed = requested.trim();
    if (!SINGLE_LANG_TAG_RE.test(trimmed)) return SOURCE_LOCALE;
    return negotiateAcceptLanguage(trimmed, packaged, { fallback: SOURCE_LOCALE });
  }
  const nonSource = packaged.filter((loc) => loc !== SOURCE_LOCALE);
  if (nonSource.length === 1) return nonSource[0];
  return SOURCE_LOCALE;
}

function resolveActiveLocale() {
  const requested = typeof process !== 'undefined' ? process.env?.SOLSTONE_LOCALE : undefined;
  return resolveWebsiteLocale(requested, PACKAGED_LOCALES);
}

const defaultLocale = resolveActiveLocale();

export function websiteLocale() {
  return defaultLocale;
}

export function websiteLocaleSlug(targetLocale = defaultLocale) {
  return targetLocale === SOURCE_LOCALE ? 'en' : targetLocale.toLowerCase();
}

export function websiteHtmlLangFor(targetLocale = defaultLocale) {
  return targetLocale === SOURCE_LOCALE ? 'en' : targetLocale;
}

export function websiteHtmlLang() {
  return websiteHtmlLangFor(defaultLocale);
}

export function websiteHreflang(targetLocale) {
  if (targetLocale === SOURCE_LOCALE) return 'en';
  if (targetLocale === 'es-419') return 'es';
  // The one Portuguese edition serves Portuguese searches from any region.
  if (targetLocale === 'pt-BR') return 'pt';
  return targetLocale;
}

export function websiteLocaleDir(targetLocale = defaultLocale) {
  const parsed = parseLocale(targetLocale);
  const lang = parsed ? parsed.language : String(targetLocale).split('-')[0].toLowerCase();
  return RTL_LANGUAGES.has(lang) ? 'rtl' : 'ltr';
}

export function orderedLocales(packaged = PACKAGED_LOCALES) {
  const others = packaged.filter((loc) => loc !== SOURCE_LOCALE).sort((a, b) => a.localeCompare(b, 'en'));
  return packaged.includes(SOURCE_LOCALE) ? [SOURCE_LOCALE, ...others] : others;
}

export function websiteAutonym(targetLocale) {
  if (Object.hasOwn(AUTONYMS, targetLocale)) return AUTONYMS[targetLocale];
  try {
    const names = new Intl.DisplayNames([targetLocale], { type: 'language' });
    return names.of(targetLocale) || targetLocale;
  } catch {
    return targetLocale;
  }
}

export function parseLocalePrefix(pathname, packaged = PACKAGED_LOCALES) {
  if (!pathname.startsWith('/') || pathname === '/') return null;
  const slash = pathname.indexOf('/', 1);
  const seg = slash === -1 ? pathname.slice(1) : pathname.slice(1, slash);
  if (!seg) return null;

  const lookup = new Map();
  for (const loc of packaged) {
    lookup.set(websiteLocaleSlug(loc), loc);
  }
  if (packaged.includes(SOURCE_LOCALE)) {
    lookup.set('en-us', SOURCE_LOCALE);
  }

  const matchedLocale = lookup.get(seg.toLowerCase());
  if (!matchedLocale) return null;

  const slug = websiteLocaleSlug(matchedLocale);
  const remainder = slash === -1 ? '' : pathname.slice(slash);
  const rest = remainder === '' ? '/' : remainder;
  const redirectPathname = seg !== slug ? `/${slug}${rest}` : null;
  return { locale: matchedLocale, slug, rest, redirectPathname };
}

export function websiteTextFor(targetLocale, id, values = {}) {
  return render(targetLocale, id, Object.entries(values).map(([name, value]) => [name, String(value)]), {
    useIsolating: false,
  });
}

export function websiteText(id, values = {}) {
  return websiteTextFor(defaultLocale, id, values);
}

export function escapeHtml(text) {
  return String(text).replace(/[&<>"]/g, (ch) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[ch]));
}

// For text placed inside a quoted JavaScript string in a page's inline script.
export function escapeJsString(text) {
  return JSON.stringify(String(text)).slice(1, -1).replace(/'/g, "\\'").replace(/</g, '\\x3C');
}

// The footer line that says what is still in English, or null where nothing is left to say.
export function websiteEnglishNoticeId(
  targetLocale = defaultLocale,
  { privacyOnly = SITE_PRIVACY_ONLY_LOCALES, someSteps = SITE_SOME_STEPS_LOCALES, published = PRIVACY_LOCALES } = {},
) {
  if (privacyOnly.includes(targetLocale)) {
    return published.includes(targetLocale) ? null : 'site.chrome.english.notice.privacyonly';
  }
  if (someSteps.includes(targetLocale)) {
    return published.includes(targetLocale) ? 'site.chrome.english.notice.stepsonly' : 'site.chrome.english.notice.somesteps';
  }
  return 'site.chrome.english.notice';
}

export function websiteTemplate(source, message = websiteText, activeLocale = defaultLocale) {
  const resolveToken = (rawId, rawArgs) => {
    if (!rawArgs) return websiteTemplate(message(rawId), message, activeLocale);
    const values = Object.fromEntries(
      rawArgs.split('|').filter(Boolean).map((pair) => {
        const eq = pair.indexOf('=');
        return eq === -1 ? [pair, ''] : [pair.slice(0, eq), pair.slice(eq + 1)];
      }),
    );
    return websiteTemplate(message(rawId, values), message, activeLocale);
  };
  let rendered = source
    .replace(/\[\[i18n-attr:([a-z0-9.-]+)(?:\|([^\]]+))?\]\]/g, (_, id, args) => escapeHtml(resolveToken(id, args)))
    .replace(/\[\[i18n-js:([a-z0-9.-]+)(?:\|([^\]]+))?\]\]/g, (_, id, args) => escapeJsString(resolveToken(id, args)))
    .replace(/\[\[i18n:([a-z0-9.-]+)(?:\|([^\]]+))?\]\]/g, (_, id, args) => resolveToken(id, args));
  if (activeLocale !== SOURCE_LOCALE) {
    if (rendered.includes('<html lang="en">')) {
      rendered = rendered.replace('<html lang="en">', `<html lang="${escapeHtml(activeLocale)}">`);
    }
    const noticeId = websiteEnglishNoticeId(activeLocale);
    if (noticeId && rendered.includes('</footer>') && !rendered.includes('footer-english-notice')) {
      const notice = escapeHtml(message(noticeId));
      const noticeHtml = `<p class="footer-english-notice">${notice}</p>`;
      const footerStart = rendered.lastIndexOf('<footer class="site-footer">');
      const footerEnd = footerStart !== -1 ? rendered.indexOf('</footer>', footerStart) : -1;
      const footer = footerEnd !== -1 ? rendered.slice(footerStart, footerEnd) : '';
      const rowClose = footer.lastIndexOf('</div>');
      if (rowClose !== -1) {
        rendered =
          `${rendered.slice(0, footerStart)}` +
          `${footer.slice(0, rowClose)}    ${noticeHtml}\n            ${footer.slice(rowClose)}` +
          `${rendered.slice(footerEnd)}`;
      } else {
        rendered = rendered.replace('</footer>', `${noticeHtml}</footer>`);
      }
    }
  }
  return rendered;
}

export function canonicalUrlFor(route, targetLocale = SOURCE_LOCALE) {
  const normalizedRoute = route === '/' ? '/' : route;
  if (targetLocale === SOURCE_LOCALE) return `${SITE_ORIGIN}${normalizedRoute}`;
  return `${SITE_ORIGIN}/${websiteLocaleSlug(targetLocale)}${normalizedRoute}`;
}

export function localizedHref(route, slug) {
  return route === '/' ? `/${slug}/` : `/${slug}${route}`;
}

export function renderHreflangTags(route, packaged = PACKAGED_LOCALES, indent = '    ') {
  if (packaged.length <= 1) return '';
  const ordered = orderedLocales(packaged);
  const bareUrl = `${SITE_ORIGIN}${route}`;
  const lines = ordered.map((loc) => {
    const href = loc === SOURCE_LOCALE ? bareUrl : `${SITE_ORIGIN}/${websiteLocaleSlug(loc)}${route}`;
    return `${indent}<link rel="alternate" hreflang="${escapeHtml(websiteHreflang(loc))}" href="${escapeHtml(href)}">`;
  });
  lines.push(`${indent}<link rel="alternate" hreflang="x-default" href="${escapeHtml(bareUrl)}">`);
  return lines.join('\n');
}

const PICKER_LOCALE_ORDER = [
  'en-US',
  'id',
  'de',
  'es-419',
  'fr',
  'it',
  'pt-BR',
  'vi',
  'mr',
  'hi',
  'te',
  'th',
  'my',
  'zh-Hans',
  'ja',
  'ko',
];

const PICKER_GLOBE_SVG =
  '<svg class="lang-picker-globe" width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false"><circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.4 2.3 3.7 5.4 3.7 8.5S14.4 18.2 12 20.5C9.6 18.2 8.3 15.1 8.3 12S9.6 5.8 12 3.5Z"/></svg>';

function pickerDisplayOrder(packaged) {
  const rank = new Map(PICKER_LOCALE_ORDER.map((loc, idx) => [loc, idx]));
  return [...new Set(packaged)].sort((a, b) => {
    const ra = rank.has(a) ? rank.get(a) : PICKER_LOCALE_ORDER.length;
    const rb = rank.has(b) ? rank.get(b) : PICKER_LOCALE_ORDER.length;
    return ra !== rb ? ra - rb : a.localeCompare(b, 'en');
  });
}

export function renderLanguagePicker({
  route,
  locale: activeLocale = SOURCE_LOCALE,
  explicit = false,
  packaged = PACKAGED_LOCALES,
  message = (id) => websiteTextFor(activeLocale, id),
}) {
  if (packaged.length <= 1) return '';
  const label = escapeHtml(message('site.chrome.language'));
  const currentLang = escapeHtml(websiteHtmlLangFor(activeLocale));
  const currentAutonym = escapeHtml(websiteAutonym(activeLocale));
  const items = [];
  if (explicit) {
    const autoLabel = escapeHtml(message('site.chrome.language.auto'));
    items.push(
      `<li class="lang-picker-auto"><a href="${escapeHtml(route)}" hreflang="x-default">${autoLabel}</a></li>`,
    );
  }
  for (const loc of pickerDisplayOrder(packaged)) {
    const slug = websiteLocaleSlug(loc);
    const href = localizedHref(route, slug);
    const langAttr = escapeHtml(websiteHtmlLangFor(loc));
    const hreflangAttr = escapeHtml(websiteHreflang(loc));
    const autonym = escapeHtml(websiteAutonym(loc));
    const current = loc === activeLocale ? ' aria-current="page"' : '';
    items.push(
      `<li><a href="${escapeHtml(href)}" lang="${langAttr}" hreflang="${hreflangAttr}"${current}>${autonym}</a></li>`,
    );
  }
  return (
    `<details class="lang-picker">` +
    `<summary>${PICKER_GLOBE_SVG}<span class="visually-hidden">${label}</span> <span lang="${currentLang}">${currentAutonym}</span></summary>` +
    `<nav aria-label="${label}"><ul>${items.join('')}</ul></nav>` +
    `</details>`
  );
}

function splitHref(href) {
  const q = href.indexOf('?');
  const h = href.indexOf('#');
  let cut = -1;
  if (q !== -1 && h !== -1) cut = Math.min(q, h);
  else cut = q !== -1 ? q : h;
  if (cut === -1) return [href, ''];
  return [href.slice(0, cut), href.slice(cut)];
}

export function prefixLocalizedLinks(html, slug) {
  return html.replace(/(<a\b[^>]*?\bhref=")([^"]*)(")/g, (full, before, href, after) => {
    if (!href.startsWith('/') || href.startsWith('//')) return full;
    const [path, suffix] = splitHref(href);
    if (!LOCALIZED_ROUTES.has(path)) return full;
    return `${before}${localizedHref(path, slug)}${suffix}${after}`;
  });
}

const PICKER_BLOCK_RE = /<details class="lang-picker">[\s\S]*?<\/details>/g;
const PICKER_AUTO_RE = /<li class="lang-picker-auto">[\s\S]*?<\/li>/g;

export function stripLocaleLinksForAuto(html, slug) {
  const pickers = [];
  const placeholder = (index) => `\x00LANGPICKER${index}\x00`;
  const withoutPickers = html.replace(PICKER_BLOCK_RE, (block) => {
    const index = pickers.length;
    pickers.push(block.replace(PICKER_AUTO_RE, ''));
    return placeholder(index);
  });

  const prefix = `/${slug}`;
  const stripped = withoutPickers.replace(/(<a\b[^>]*?\bhref=")([^"]*)(")/g, (full, before, href, after) => {
    if (!href.startsWith(prefix)) return full;
    const [path, suffix] = splitHref(href);
    if (path !== `${prefix}/` && !path.startsWith(`${prefix}/`)) return full;
    const rest = path.slice(prefix.length) || '/';
    if (!LOCALIZED_ROUTES.has(rest)) return full;
    return `${before}${rest}${suffix}${after}`;
  });

  return stripped.replace(/\x00LANGPICKER(\d+)\x00/g, (_, index) => pickers[Number(index)]);
}

function insertPicker(html, picker, placement) {
  if (!picker) return html;
  if (placement === 'logo') {
    const closeMain = html.lastIndexOf('</main>');
    if (closeMain === -1) throw new Error('Expected </main> in logo page');
    return `${html.slice(0, closeMain + 7)}\n  <div class="logo-lang-wrap">${picker}</div>${html.slice(closeMain + 7)}`;
  }
  if (placement === 'join') {
    const target = '</section>\n        </main>';
    const at = html.indexOf(target);
    if (at === -1) throw new Error('Expected </section></main> in join page');
    return `${html.slice(0, at)}    <div class="join-lang-wrap">${picker}</div>\n            ${html.slice(at)}`;
  }
  const footerStart = html.lastIndexOf('<footer class="site-footer">');
  if (footerStart === -1) return html;
  const footerEnd = html.indexOf('</footer>', footerStart);
  if (footerEnd === -1) return html;
  const footer = html.slice(footerStart, footerEnd);
  const noticeAt = footer.indexOf('<p class="footer-english-notice">');
  const rowClose = noticeAt !== -1 ? noticeAt : footer.lastIndexOf('</div>');
  if (rowClose === -1) return html;
  const updatedFooter = noticeAt !== -1
    ? `${footer.slice(0, rowClose)}${picker}\n                ${footer.slice(rowClose)}`
    : `${footer.slice(0, rowClose)}    ${picker}\n            ${footer.slice(rowClose)}`;
  return `${html.slice(0, footerStart)}${updatedFooter}${html.slice(footerEnd)}`;
}

export function finalizeWebsitePage(html, {
  route,
  locale: activeLocale = SOURCE_LOCALE,
  explicit = false,
  indexable = true,
  pickerPlacement = 'footer',
  packaged = PACKAGED_LOCALES,
  message = (id, values) => websiteTextFor(activeLocale, id, values),
}) {
  const htmlLang = escapeHtml(websiteHtmlLangFor(activeLocale));
  const dir = escapeHtml(websiteLocaleDir(activeLocale));
  let out = html.replace(/<html\s+lang="[^"]*"(?:\s+dir="[^"]*")?>/, `<html lang="${htmlLang}" dir="${dir}">`);

  if (indexable) {
    const canonical = canonicalUrlFor(route, activeLocale);
    const escapedCanonical = escapeHtml(canonical);
    const emitAlternates = packaged.length > 1 && !(explicit && activeLocale === SOURCE_LOCALE);
    out = out.replace(/^([ \t]*)<link rel="canonical" href="[^"]*">/m, (_, indent) => {
      const canonTag = `${indent}<link rel="canonical" href="${escapedCanonical}">`;
      if (!emitAlternates) return canonTag;
      return `${canonTag}\n${renderHreflangTags(route, packaged, indent)}`;
    });
    out = out.replace(
      /<meta property="og:url" content="[^"]*">/,
      `<meta property="og:url" content="${escapedCanonical}">`,
    );
  }

  if (explicit) {
    out = prefixLocalizedLinks(out, websiteLocaleSlug(activeLocale));
  }

  if (packaged.length > 1) {
    const picker = renderLanguagePicker({
      route,
      locale: activeLocale,
      explicit,
      packaged,
      message,
    });
    out = insertPicker(out, picker, pickerPlacement);
  }

  // Privacy links follow the page's language where the policy is published in it.
  return withPrivacyLanguage(out, privacySlug(activeLocale, explicit ? websiteLocaleSlug(activeLocale) : null));
}
