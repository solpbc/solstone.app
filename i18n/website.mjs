import { render } from './generated/esm/website/api.mjs';
import { CATALOGS } from './generated/esm/website/catalogs.mjs';

export const SOURCE_LOCALE = 'en-US';
export const PACKAGED_LOCALES = Object.keys(CATALOGS);
export const SITE_ORIGIN = 'https://solstone.app';

const ES_419_REGIONS = new Set([
  'AR', 'BO', 'BR', 'BZ', 'CL', 'CO', 'CR', 'CU', 'DO', 'EC', 'GT',
  'HN', 'MX', 'NI', 'PA', 'PE', 'PR', 'PY', 'SV', 'US', 'UY', 'VE',
]);

const SIBLING_LOCALES = {
  es: 'es-419',
  'es-es': 'es-419',
};

const RTL_LANGUAGES = new Set([
  'ar', 'arc', 'dv', 'fa', 'ha', 'he', 'khw', 'ks', 'ku', 'ps', 'ur', 'yi',
]);

const AUTONYMS = {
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
};

const Q_VALUE_RE = /^(?:0(?:\.\d{0,3})?|1(?:\.0{0,3})?)$/;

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
  { template: 'brand/system.html', route: '/brand/system', indexable: true, isStatic: true },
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

function matchPackagedLocale(loc, packaged, blockBareZh) {
  const find = (candidate) => packaged.find((item) => item.toLowerCase() === candidate.toLowerCase());
  const lang = loc.language;

  // Check bare zh suppression before exact matching so even a packaged bare 'zh'
  // cannot hijack a Traditional Chinese browser fallback like `zh-TW,zh;q=0.9`.
  if (lang === 'zh' && !loc.script && !loc.region && blockBareZh) {
    return { matched: undefined, blockBareZh: true };
  }

  const exact = find(loc.baseName);
  if (exact) return { matched: exact, blockBareZh };

  const max = loc.maximize();
  if (lang === 'zh') {
    if (max.script === 'Hans') {
      return { matched: find('zh-Hans') ?? find('zh'), blockBareZh };
    }
    if (max.script === 'Hant') {
      const hant = find('zh-Hant');
      return hant ? { matched: hant, blockBareZh } : { matched: undefined, blockBareZh: true };
    }
    return { matched: undefined, blockBareZh: true };
  }

  if (loc.script && loc.region) {
    const matched = find(`${lang}-${loc.script}-${loc.region}`);
    if (matched) return { matched, blockBareZh };
  }
  if (loc.region) {
    const matched = find(`${lang}-${loc.region}`);
    if (matched) return { matched, blockBareZh };
  }
  if (lang === 'es' && max.script === 'Latn' && loc.region && ES_419_REGIONS.has(loc.region)) {
    const matched = find('es-419');
    if (matched) return { matched, blockBareZh };
  }
  if (loc.script) {
    const matched = find(`${lang}-${loc.script}`);
    if (matched) return { matched, blockBareZh };
  }
  if (lang === 'en' && max.script === 'Latn') {
    const matched = find(SOURCE_LOCALE) ?? find('en');
    if (matched) return { matched, blockBareZh };
  }

  const bare = packaged.find((item) => {
    const parsed = parseLocale(item);
    return parsed !== null && parsed.language === lang && !parsed.region && parsed.maximize().script === max.script;
  });
  if (bare) return { matched: bare, blockBareZh };

  if (!loc.script || loc.script === 'Latn') {
    const siblingKey = loc.region ? `${lang}-${loc.region.toLowerCase()}` : lang;
    const sibling = SIBLING_LOCALES[siblingKey];
    if (sibling) {
      const matched = find(sibling);
      if (matched) return { matched, blockBareZh };
    }
  }

  return { matched: undefined, blockBareZh };
}

export function negotiateWebsiteLocale(acceptLanguage, packaged = PACKAGED_LOCALES) {
  if (!packaged || packaged.length <= 1 || !acceptLanguage) return SOURCE_LOCALE;
  const entries = String(acceptLanguage)
    .split(',')
    .map((part, index) => {
      const [rawTag, ...params] = part.trim().split(';');
      let q = 1;
      let valid = true;
      for (const param of params) {
        const trimmed = param.trim().toLowerCase();
        if (trimmed.startsWith('q=')) {
          const rawQ = trimmed.slice(2);
          if (!Q_VALUE_RE.test(rawQ)) {
            valid = false;
            break;
          }
          q = Number(rawQ);
        }
      }
      return { tag: rawTag.trim(), q, valid, index };
    })
    .filter((entry) => entry.valid && entry.tag.length > 0 && entry.tag !== '*' && entry.q > 0)
    .sort((a, b) => b.q - a.q || a.index - b.index);

  let blockBareZh = false;
  for (const { tag } of entries) {
    const loc = parseLocale(tag);
    if (!loc) continue;
    const result = matchPackagedLocale(loc, packaged, blockBareZh);
    blockBareZh = result.blockBareZh;
    if (result.matched) return result.matched;
  }
  return SOURCE_LOCALE;
}

export function resolveWebsiteLocale(requested, packaged = PACKAGED_LOCALES) {
  if (requested && requested.trim()) {
    const loc = parseLocale(requested);
    if (!loc) return SOURCE_LOCALE;
    return matchPackagedLocale(loc, packaged, false).matched ?? SOURCE_LOCALE;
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

export function websiteTemplate(source, message = websiteText, activeLocale = defaultLocale) {
  let rendered = source.replace(/\[\[i18n:([a-z0-9.-]+)\]\]/g, (_, id) => (
    websiteTemplate(message(id), message, activeLocale)
  ));
  if (activeLocale !== SOURCE_LOCALE) {
    if (rendered.includes('<html lang="en">')) {
      rendered = rendered.replace('<html lang="en">', `<html lang="${escapeHtml(activeLocale)}">`);
    }
    if (rendered.includes('</footer>') && !rendered.includes('footer-english-notice')) {
      const notice = escapeHtml(message('site.chrome.english.notice'));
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

  return out;
}
