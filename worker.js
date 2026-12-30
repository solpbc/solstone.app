import {
  PACKAGED_LOCALES,
  SOURCE_LOCALE,
  STATIC_PAGE_ROUTES,
  localizedHref,
  negotiateWebsiteLocale,
  parseLocalePrefix,
  stripLocaleLinksForAuto,
  websiteHtmlLangFor,
  websiteLocaleSlug,
  websiteTextFor,
} from './i18n/website.mjs';
import {
  parseAppcastItems,
  parseChangelogItems,
  renderReleasesPage,
} from "./releases.js";

const APPCAST_URL = "https://updates.solstone.app/solstone-macos/appcast.xml";
const JOURNAL_MACOS_APPCAST_URL = "https://updates.solstone.app/journal-macos/appcast.xml";
const MAC_BOTH_POINTER_URL = "https://updates.solstone.app/macos-both/latest.json";
const MAC_BOTH_RELEASES_PREFIX = "https://updates.solstone.app/macos-both/releases/";
const WIN_FEED_URL = "https://updates.solstone.app/solstone-windows/releases.win.json";
const JOURNAL_WIN_ORIGIN = "https://updates.solstone.app/solstone-journal/release/windows";
// The windows journal ships one installer per architecture, each from its own
// Velopack feed, and names its artifacts by that architecture.
const JOURNAL_WIN_X64 = { feedUrl: `${JOURNAL_WIN_ORIGIN}/releases.win.json`, arch: "x86_64" };
const JOURNAL_WIN_ARM64 = { feedUrl: `${JOURNAL_WIN_ORIGIN}/releases.win-arm64.json`, arch: "aarch64" };
const ANDROID_ORIGIN_PREFIX = "https://updates.solstone.app/solstone-android/release";
const WEAR_ORIGIN_PREFIX = "https://updates.solstone.app/solstone-wear/release";
const JOURNAL_CHANGELOG_URL = "https://updates.solstone.app/solstone-journal/CHANGELOG.md";
const LINUX_CHANGELOG_URL = "https://updates.solstone.app/solstone-linux/CHANGELOG.md";
const WIN_CHANGELOG_URL = "https://updates.solstone.app/solstone-windows/CHANGELOG.md";
const ANDROID_CHANGELOG_URL = "https://updates.solstone.app/solstone-android/CHANGELOG.md";
const WEAR_CHANGELOG_URL = "https://updates.solstone.app/solstone-wear/CHANGELOG.md";
const IOS_CHANGELOG_URL = "https://updates.solstone.app/solstone-ios/CHANGELOG.md";
const BROWSER_CHANGELOG_URL = "https://updates.solstone.app/solstone-browser/CHANGELOG.md";
const GARMIN_CHANGELOG_URL = "https://updates.solstone.app/solstone-garmin/CHANGELOG.md";
// Both Linux rows follow the single catalogue coordinate used by install.sh.
const CATALOGUE_LATEST_URL = "https://updates.solstone.app/solstone/release/latest";
const CATALOGUE_RELEASE_PREFIX = "https://updates.solstone.app/solstone/release/";
const RELEASE_CACHE_TTL = 300; // 5 minutes at the edge

async function latestAppcastDmg(appcastUrl) {
  try {
    const res = await fetch(appcastUrl, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!res.ok) return null;
    const xml = await res.text();
    const enclosure = xml.match(/<enclosure[^>]*\burl="[^"]+\.dmg"[^>]*>/);
    if (!enclosure) return null;
    const url = enclosure[0].match(/\burl="([^"]+\.dmg)"/)[1];
    const length = Number(enclosure[0].match(/\blength="(\d+)"/)?.[1]);
    const itemStart = xml.lastIndexOf("<item", enclosure.index);
    const item = itemStart >= 0 ? xml.slice(itemStart, enclosure.index) : "";
    const version =
      item.match(/<sparkle:shortVersionString>\s*([^<\s]+)\s*<\/sparkle:shortVersionString>/)?.[1] ??
      enclosure[0].match(/\bsparkle:shortVersionString="([^"]+)"/)?.[1] ??
      null;
    const edSignature = enclosure[0].match(/\bsparkle:edSignature="([A-Za-z0-9+/]{86}==)"/)?.[1] ?? null;
    return {
      url,
      size: Number.isSafeInteger(length) && length > 0 ? length : null,
      version: plainVersion(version),
      edSignature,
    };
  } catch {
    return null;
  }
}

// A version a page may print: digits and dots only, so nothing a feed carries
// can reach the page as markup.
function plainVersion(value) {
  const version = String(value ?? "").trim();
  return /^\d+(?:\.\d+){1,3}$/.test(version) ? version : null;
}

async function latestMacosDmgUrl() {
  return (await latestAppcastDmg(APPCAST_URL))?.url ?? null;
}

async function latestJournalDmgUrl() {
  return (await latestAppcastDmg(JOURNAL_MACOS_APPCAST_URL))?.url ?? null;
}

// The size of a published installer, read from the origin's own response
// headers. null when it can't be read, so a page shows no size rather than a
// wrong one.
async function installerSize(url) {
  if (!url) return null;
  try {
    const head = await fetch(url, {
      method: "HEAD",
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    const length = Number(head.headers.get("content-length"));
    return head.ok && Number.isSafeInteger(length) && length > 0 ? length : null;
  } catch {
    return null;
  }
}

function megabytes(size, text) {
  return text('site.worker.aboutmb', { size: Math.round(size / 1e6) });
}

// A size with the reader's decimal mark. It is rounded before it is written, so
// every language shows the same number, and its digits are Latin everywhere.
function decimal(value, places, locale) {
  return new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    minimumFractionDigits: places,
    useGrouping: false,
  }).format(value.toFixed(places));
}

function gigabytes(size, { locale, text }) {
  return text('site.worker.aboutgb', { size: decimal(size / 1e9, 1, locale) });
}

// A download page's size slot is an HTML comment, so the flat asset path
// (served without this worker) and an unreadable origin both render the page
// with no size rather than a stale one. The joining words travel with the
// size, so a missing size leaves no dangling dot or comma. SIZE_FACT sits at
// the end of a helper line; SIZE_LEAD opens a requirements item.
function renderSizedPage(html, sizeText, text) {
  return html
    .replace("<!--SIZE_FACT-->", sizeText ? ` · ${sizeText}` : "")
    .replace("<!--SIZE_LEAD-->", sizeText ? text('site.worker.sizelead', { size: sizeText }) + ' ' : "");
}

async function latestMacBothImage() {
  try {
    const res = await fetch(MAC_BOTH_POINTER_URL, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!res.ok) return null;
    const pointer = await res.json();
    if (pointer?.schema !== 1) return null;
    const url = String(pointer.url ?? "");
    if (!url.startsWith(MAC_BOTH_RELEASES_PREFIX)) return null;
    if (!/^[A-Za-z0-9._-]+\.dmg$/.test(url.slice(MAC_BOTH_RELEASES_PREFIX.length))) return null;
    const length = Number(pointer.length);
    const sha256 = String(pointer.sha256 ?? "");
    return {
      url,
      size: Number.isSafeInteger(length) && length > 0 ? length : null,
      sha256: /^[0-9a-f]{64}$/.test(sha256) ? sha256 : null,
      appVersion: plainVersion(pointer.apps?.solstone?.version),
      journalVersion: plainVersion(pointer.apps?.journal?.version),
      appSource: sourceDigest(pointer.apps?.solstone),
      journalSource: sourceDigest(pointer.apps?.journal),
    };
  } catch {
    return null;
  }
}

function renderMacBothPage(html, image, text) {
  const size = image?.size ? `<span>${megabytes(image.size, text)}</span>` : "";
  return html.replace("<!--SIZE_FACT-->", size);
}

async function velopackFullVersion(feedUrl) {
  try {
    const res = await fetch(feedUrl, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!res.ok) return null;
    const feed = await res.json();
    const asset = feed?.Assets?.find((a) => a?.Type === "Full");
    const version = String(asset?.Version ?? "").trim();
    return version || null;
  } catch {
    return null;
  }
}

async function latestWindowsSetupUrl() {
  const version = await velopackFullVersion(WIN_FEED_URL);
  if (!version || !/^\d+\.\d+\.\d+$/.test(version)) return null;
  return `https://updates.solstone.app/solstone-windows/solstone-setup-${version}.exe`;
}

function journalWindowsSetupUrl(target, version) {
  return `${JOURNAL_WIN_ORIGIN}/solstone-journal-${version}-windows-${target.arch}-setup.exe`;
}

async function latestJournalWindowsSetupUrl(target) {
  const version = await velopackFullVersion(target.feedUrl);
  if (!version || !/^\d+\.\d+\.\d+$/.test(version)) return null;
  return journalWindowsSetupUrl(target, version);
}

async function releasePointerVersion(pointerUrl) {
  try {
    const res = await fetch(pointerUrl, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!res.ok) return null;
    const match = (await res.text()).trim().match(/^version=(\d+\.\d+\.\d+)$/);
    return match ? match[1] : null;
  } catch {
    return null;
  }
}

async function catalogueVersions() {
  try {
    const pointer = await fetch(CATALOGUE_LATEST_URL, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!pointer.ok) return null;
    const coordinate = (await pointer.text()).trim();
    if (!/^\d+\.\d+\.\d+(?:-r[1-9]\d{0,19})?$/.test(coordinate)) return null;
    const res = await fetch(`${CATALOGUE_RELEASE_PREFIX}${coordinate}/platform.json`, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!res.ok) return null;
    const catalogue = await res.json();
    const revision = catalogue?.catalogue_revision;
    if (`${catalogue?.version}${revision === undefined ? "" : `-r${revision}`}` !== coordinate) return null;
    const journal = catalogue?.components?.journal?.version;
    if (revision !== undefined && journal !== catalogue.version) return null;
    const desktop = catalogue?.components?.desktop?.version;
    return {
      journal: typeof journal === "string" ? plainVersion(journal) : null,
      desktop: typeof desktop === "string" && /^\d+\.\d+\.\d+$/.test(desktop) ? desktop : null,
    };
  } catch {
    return null;
  }
}

async function latestAndroidRelease() {
  try {
    const pointer = await fetch(`${ANDROID_ORIGIN_PREFIX}/latest`, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!pointer.ok) return null;
    const match = (await pointer.text()).trim().match(/^version=(\d+\.\d+\.\d+)$/);
    if (!match) return null;
    const version = match[1];
    const apkName = `solstone-android-${version}.apk`;
    return { version, apkName, apkUrl: `${ANDROID_ORIGIN_PREFIX}/${version}/${apkName}` };
  } catch {
    return null;
  }
}

async function latestAndroidFacts() {
  const release = await latestAndroidRelease();
  if (!release) return null;
  try {
    const sums = await fetch(`${ANDROID_ORIGIN_PREFIX}/${release.version}/SHA256SUMS`, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    let sha256 = null;
    if (sums.ok) {
      const line = (await sums.text())
        .split("\n")
        .map((row) => row.trim().split(/\s+/))
        .find(([, name]) => name === release.apkName);
      if (line && /^[0-9a-f]{64}$/.test(line[0])) sha256 = line[0];
    }

    const head = await fetch(release.apkUrl, {
      method: "HEAD",
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    const length = Number(head.headers.get("content-length"));
    const size = head.ok && Number.isFinite(length) && length > 0 ? length : null;

    return { ...release, sha256, size };
  } catch {
    return { ...release, sha256: null, size: null };
  }
}

// Fill the download page's slots from the origin. Every slot has a second
// reading that is still true when the origin cannot be read, so the page never
// has to choose between going blank and stating something it did not verify.
function renderAndroidPage(html, facts, { locale, text }) {
  const mb = facts?.size ? text('site.worker.mb', { size: decimal(facts.size / 1e6, 2, locale) }) : null;
  const versionPath = facts ? facts.version : "&lt;version&gt;";
  const sumsUrl = `updates.solstone.app/solstone-android/release/${versionPath}/SHA256SUMS`;
  const digestBlock = facts?.sha256
    ? `<pre><code class="fingerprint">${facts.sha256}</code></pre>\n` +
      `            <p>${text('site.worker.androiddigest', { url: sumsUrl })}</p>`
    : `<p>${text('site.worker.androiddigestfallback', { url: sumsUrl })}</p>`;
  return html
    .replaceAll("{{VERSION}}", versionPath)
    .replaceAll("{{APK_NAME}}", facts ? facts.apkName : "solstone-android-&lt;version&gt;.apk")
    .replaceAll("{{SIZE_PAREN}}", mb ? ` (${mb})` : "")
    .replaceAll(
      "{{VERSION_LINE}}",
      facts
        ? (mb ? text('site.worker.androidversionsized', { version: facts.version, size: mb }) : text('site.worker.androidversion', { version: facts.version }))
        : text('site.worker.forandroid80andlater'),
    )
    .replaceAll("{{DIGEST_BLOCK}}", digestBlock);
}

function sourceDigest(app) {
  const url = String(app?.source_url ?? "");
  const sha256 = String(app?.source_sha256 ?? "");
  return url && /^[0-9a-f]{64}$/.test(sha256) ? { url, sha256 } : null;
}

function macDmgDigest(feed, source) {
  return feed?.url && source?.url === feed.url ? source.sha256 : null;
}

async function windowsJournalSetupDigest(target, version) {
  if (!version) return null;
  try {
    const name = `solstone-journal-${version}-windows-${target.arch}-setup.exe`;
    const res = await fetch(`${JOURNAL_WIN_ORIGIN}/solstone-journal-${version}-windows-${target.arch}.sha256`, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!res.ok) return null;
    for (const line of (await res.text()).split("\n")) {
      const [digest, file] = line.trim().split(/\s+\*?/);
      if (file === name && /^[0-9a-f]{64}$/.test(digest)) return digest;
    }
    return null;
  } catch {
    return null;
  }
}

async function downloadIndexSlots(localeCtx) {
  const { text } = localeCtx;
  const [macApp, macJournal, macBoth, winApp, winJournal, winJournalArm, linux, android] = await Promise.all([
    latestAppcastDmg(APPCAST_URL),
    latestAppcastDmg(JOURNAL_MACOS_APPCAST_URL),
    latestMacBothImage(),
    windowsSetupFacts(WIN_FEED_URL, (version) => `https://updates.solstone.app/solstone-windows/solstone-setup-${version}.exe`),
    windowsSetupFacts(JOURNAL_WIN_X64.feedUrl, (version) => journalWindowsSetupUrl(JOURNAL_WIN_X64, version)),
    windowsSetupFacts(JOURNAL_WIN_ARM64.feedUrl, (version) => journalWindowsSetupUrl(JOURNAL_WIN_ARM64, version)),
    catalogueVersions(),
    latestAndroidFacts(),
  ]);

  const slots = {};
  let complete = true;
  const fill = (name, html) => {
    if (html) slots[name] = html;
    else complete = false;
  };

  fill("macos-version", macApp?.version);
  fill("macos-size", sizeCell(macApp?.size, localeCtx));
  fill("macos-check", fingerprintCell("sha256", macDmgDigest(macApp, macBoth?.appSource)));

  fill("journal-macos-version", macJournal?.version);
  fill("journal-macos-size", sizeCell(macJournal?.size, localeCtx));
  fill("journal-macos-check", fingerprintCell("sha256", macDmgDigest(macJournal, macBoth?.journalSource)));

  fill(
    "mac-both-version",
    macBoth?.appVersion && macBoth?.journalVersion
      ? `<span class="line">${text('site.worker.macbothapp', { version: macBoth.appVersion })}</span><span class="line">${text('site.worker.macbothjournal', { version: macBoth.journalVersion })}</span>`
      : null,
  );
  fill("mac-both-size", sizeCell(macBoth?.size, localeCtx));
  fill("mac-both-check", fingerprintCell("sha256", macBoth?.sha256));

  fill("windows-version", winApp?.version);
  fill("windows-size", sizeCell(winApp?.size, localeCtx));

  fill("journal-windows-version", winJournal?.version);
  fill("journal-windows-size", sizeCell(winJournal?.size, localeCtx));
  fill("journal-windows-check", fingerprintCell("sha256", await windowsJournalSetupDigest(JOURNAL_WIN_X64, winJournal?.version)));

  fill("journal-windows-arm64-version", winJournalArm?.version);
  fill("journal-windows-arm64-size", sizeCell(winJournalArm?.size, localeCtx));
  fill("journal-windows-arm64-check", fingerprintCell("sha256", await windowsJournalSetupDigest(JOURNAL_WIN_ARM64, winJournalArm?.version)));

  fill("journal-linux-version", linux?.journal);
  fill("linux-version", linux?.desktop);

  fill("android-version", plainVersion(android?.version));
  fill("android-size", sizeCell(android?.size, localeCtx));
  fill("android-check", fingerprintCell("sha256", android?.sha256));

  return { slots, complete };
}

async function windowsSetupFacts(feedUrl, setupUrlFor) {
  const version = plainVersion(await velopackFullVersion(feedUrl));
  if (!version) return null;
  return { version, size: await installerSize(setupUrlFor(version)) };
}

function sizeCell(size, localeCtx) {
  if (!size) return null;
  return size >= 1e9 ? gigabytes(size, localeCtx) : megabytes(size, localeCtx.text);
}

function fingerprintCell(kind, value) {
  if (!value) return null;
  const short = `${value.slice(0, 8)}…${value.slice(-8)}`;
  return (
    `<details class="fingerprint"><summary>${kind} <code title="${value}">${short}</code></summary>` +
    `<code class="fingerprint-full">${value}</code></details>`
  );
}

function renderDownloadIndex(html, slots) {
  return html.replace(/<!--slot ([a-z0-9-]+)-->([\s\S]*?)<!--\/slot-->/g, (_, name, fallback) => slots[name] ?? fallback);
}

// The site-wide security headers. public/_headers sets the same block on
// static assets; Workers Assets doesn't apply _headers to what this worker
// returns, so every worker response gets them here. CSP is deliberately not
// in this set.
const SECURITY_HEADERS = {
  "Strict-Transport-Security": "max-age=31536000",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "strict-origin-when-cross-origin",
  "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
  "X-Frame-Options": "DENY",
};

function withSecurityHeaders(response) {
  const secured = new Response(response.body, response);
  for (const [name, value] of Object.entries(SECURITY_HEADERS)) {
    secured.headers.set(name, value);
  }
  return secured;
}

export function suffixEtag(etag, suffix) {
  if (!etag) return null;
  const match = String(etag).trim().match(/^(W\/)?"([^"]*)"$/);
  if (!match) return null;
  return `${match[1] ?? ""}"${match[2]}-${suffix}"`;
}

function appendVary(headers, token) {
  const current = headers.get("Vary");
  if (!current) {
    headers.set("Vary", token);
    return;
  }
  const parts = current.split(",").map((p) => p.trim()).filter(Boolean);
  if (!parts.some((p) => p.toLowerCase() === token.toLowerCase())) {
    parts.push(token);
    headers.set("Vary", parts.join(", "));
  }
}

function cleanAssetHeaders(sourceHeaders) {
  const headers = new Headers(sourceHeaders);
  headers.delete("cf-cache-status");
  headers.delete("age");
  return headers;
}

function applyLocaleHeaders(headers, localeCtx, { cacheControl = null, rewritten = false, etagSuffix = null } = {}) {
  headers.set("Content-Type", "text/html; charset=utf-8");
  headers.set("Content-Language", websiteHtmlLangFor(localeCtx.locale));
  if (cacheControl) headers.set("Cache-Control", cacheControl);
  if (!localeCtx.explicit && localeCtx.multiLocale) {
    appendVary(headers, "Accept-Language");
  }
  if (rewritten) {
    headers.delete("etag");
    headers.delete("content-length");
    headers.delete("content-encoding");
  } else if (etagSuffix) {
    const suffixed = suffixEtag(headers.get("etag"), etagSuffix);
    if (suffixed) headers.set("etag", suffixed);
    else headers.delete("etag");
  }
  return headers;
}

function assetPathFor(basePath, localeCtx) {
  if (!localeCtx.explicit && localeCtx.locale === SOURCE_LOCALE) return basePath;
  return localizedHref(basePath, localeCtx.slug);
}

function makeLocaleCtx(locale, explicit, packaged, textFor) {
  return {
    locale,
    slug: websiteLocaleSlug(locale),
    explicit,
    packaged,
    multiLocale: packaged.length > 1,
    textFor,
    text: (id, values) => textFor(locale, id, values),
  };
}

function unavailableResponse(request, messageKey, packaged, textFor) {
  const locale = negotiateWebsiteLocale(request.headers.get("Accept-Language"), packaged);
  const headers = new Headers({
    "Content-Type": "text/plain; charset=utf-8",
    "Cache-Control": "no-store",
    "Content-Language": websiteHtmlLangFor(locale),
  });
  if (packaged.length > 1) headers.set("Vary", "Accept-Language");
  return new Response(request.method === "HEAD" ? null : textFor(locale, messageKey), {
    status: 503,
    headers,
  });
}

export function createWorker({ packaged = PACKAGED_LOCALES, textFor = websiteTextFor } = {}) {
  return {
    async fetch(request, env) {
      return withSecurityHeaders(await route(request, env, { packaged, textFor }));
    },
  };
}

export default createWorker();

async function route(request, env, { packaged, textFor }) {
  const url = new URL(request.url);

  // Every route on solstone.app is GET/HEAD only. Reject other methods up front
  // with 405 before touching env.ASSETS.fetch so body streams are never disturbed.
  if (request.method !== "GET" && request.method !== "HEAD") {
    return methodNotAllowed("GET, HEAD");
  }

  // Detect explicit /<locale>/... prefix (and 301-normalize uppercase or en-us aliases).
  const prefixed = packaged.length > 1 ? parseLocalePrefix(url.pathname, packaged) : null;
  if (prefixed?.redirectPathname) {
    const target = new URL(request.url);
    target.pathname = prefixed.redirectPathname;
    return Response.redirect(target.toString(), 301);
  }

  const pathname = prefixed ? prefixed.rest : url.pathname;
  const isExplicit = Boolean(prefixed);
  const resolvedLocale = prefixed
    ? prefixed.locale
    : negotiateWebsiteLocale(request.headers.get("Accept-Language"), packaged);
  const localeCtx = makeLocaleCtx(resolvedLocale, isExplicit, packaged, textFor);
  const prefixOut = isExplicit ? `/${localeCtx.slug}` : "";

  // Bare-only binary download permalinks and legacy site redirects.
  if (!isExplicit) {
    if (pathname === "/download/macos/latest" || pathname === "/download/macos.dmg") {
      const dmgUrl = await latestMacosDmgUrl();
      if (!dmgUrl) return unavailableResponse(request, 'site.worker.downloadunavailablemacos', packaged, textFor);
      return Response.redirect(dmgUrl, 302);
    }

    if (pathname === "/download/mac/latest") {
      const image = await latestMacBothImage();
      if (!image) return unavailableResponse(request, 'site.worker.downloadunavailablemacboth', packaged, textFor);
      return Response.redirect(image.url, 302);
    }

    if (pathname === "/download/journal/latest") {
      const dmgUrl = await latestJournalDmgUrl();
      if (!dmgUrl) return unavailableResponse(request, 'site.worker.downloadunavailablejournalmacos', packaged, textFor);
      return Response.redirect(dmgUrl, 302);
    }

    if (pathname === "/download/journal/windows/latest" || pathname === "/download/journal/windows/arm64/latest") {
      const target = pathname === "/download/journal/windows/latest" ? JOURNAL_WIN_X64 : JOURNAL_WIN_ARM64;
      const setupUrl = await latestJournalWindowsSetupUrl(target);
      if (!setupUrl) return unavailableResponse(request, 'site.worker.downloadunavailablejournalwindows', packaged, textFor);
      return Response.redirect(setupUrl, 302);
    }

    if (pathname === "/download/windows/latest" || pathname === "/download/windows.exe") {
      const setupUrl = await latestWindowsSetupUrl();
      if (!setupUrl) return unavailableResponse(request, 'site.worker.downloadunavailablewindows', packaged, textFor);
      return Response.redirect(setupUrl, 302);
    }

    if (pathname === "/download/android/latest" || pathname === "/download/android.apk") {
      const release = await latestAndroidRelease();
      if (!release) return unavailableResponse(request, 'site.worker.downloadunavailableandroid', packaged, textFor);
      return Response.redirect(release.apkUrl, 302);
    }

    if (pathname === "/download/wear/latest") {
      const version = await releasePointerVersion(`${WEAR_ORIGIN_PREFIX}/latest`);
      if (!version) return unavailableResponse(request, 'site.worker.downloadunavailablewear', packaged, textFor);
      return Response.redirect(`${WEAR_ORIGIN_PREFIX}/${version}/solstone-wear-${version}.apk`, 302);
    }

    if (pathname === "/observers" || pathname === "/downloads") {
      return Response.redirect(`${url.origin}/download`, 301);
    }

    if (pathname === "/privacy") {
      return Response.redirect("https://solpbc.org/privacy", 301);
    }

    if (pathname === "/install.md") {
      const target = new URL(request.url);
      target.pathname = "/install";
      return Response.redirect(target.toString(), 301);
    }

    if (/^\/phone(?:\.html)?\/?$/.test(pathname)) {
      url.pathname = "/mobile";
      return Response.redirect(url.toString(), 301);
    }

    if (/^\/beta(?:\.html)?\/?$/.test(pathname)) {
      url.pathname = "/mobile";
      return Response.redirect(url.toString(), 301);
    }

    if (/^\/brand\/mark(?:\.html)?\/?$/.test(pathname)) {
      url.pathname = "/brand/logo";
      return Response.redirect(url.toString(), 301);
    }

    // Published brand asset paths never 404. The watches use the light square now.
    const retiredIcon = pathname.match(/^\/brand\/assets\/solstone\/(svg|png|pdf)\/app-icon-watch((?:-\d+)?\.(?:svg|png|pdf))$/);
    if (retiredIcon) {
      url.pathname = `/brand/assets/solstone/${retiredIcon[1]}/app-icon-cream${retiredIcon[2]}`;
      return Response.redirect(url.toString(), 301);
    }

    if (/^\/brands(?:\.html)?\/?$/.test(pathname)) {
      url.pathname = "/brand";
      return Response.redirect(url.toString(), 301);
    }

    if (/^\/brands\/mark(?:\.html)?\/?$/.test(pathname)) {
      url.pathname = "/brand/logo";
      return Response.redirect(url.toString(), 301);
    }

    if (pathname === "/install.sh" || pathname === "/platform-install.sh") {
      const assetResponse = await env.ASSETS.fetch(assetRequest(url, request));
      if (assetResponse.status === 404) {
        return assetResponse;
      }
      const headers = new Headers(assetResponse.headers);
      headers.set("Content-Type", "text/plain; charset=utf-8");
      return new Response(assetResponse.body, { status: assetResponse.status, headers });
    }
  }

  // /brand/system was unified into /brand#system (both bare and localized lanes).
  if (/^\/brand\/system(?:\.html)?\/?$/.test(pathname)) {
    const target = new URL(request.url);
    target.pathname = `${prefixOut}/brand`;
    target.hash = "#system";
    return Response.redirect(target.toString(), 301);
  }

  // Wear download page redirects to Android page #wear in the matching locale lane.
  if (pathname === "/download/wear") {
    return Response.redirect(`${url.origin}${prefixOut}/download/android#wear`, 302);
  }

  // Redirect template/trailing-slash spellings of /download-android so raw {{...}}
  // slots are never served.
  if (/^\/download-android(?:\.html)?\/?$/.test(pathname)) {
    const target = new URL(request.url);
    target.pathname = `${prefixOut}/download/android`;
    return Response.redirect(target.toString(), 301);
  }

  // Redirect /download.html and /download/ spellings so the unfilled all-dashes
  // template is never served directly.
  if (pathname === "/download.html" || pathname === "/download.html/" || pathname === "/download/") {
    const target = new URL(request.url);
    target.pathname = `${prefixOut}/download`;
    return Response.redirect(target.toString(), 301);
  }

  // Dynamic download HTML pages (both bare negotiated and explicit /<slug>/...).
  if (pathname === "/download/macos") {
    const dmg = await latestAppcastDmg(APPCAST_URL);
    return sizedPageResponse(request, env, "/download-macos", dmg?.size ? megabytes(dmg.size, localeCtx.text) : null, localeCtx);
  }

  if (pathname === "/download/mac") {
    const image = await latestMacBothImage();
    return filledTemplateResponse(request, env, "/download-mac", localeCtx, {
      cacheControl: image?.size ? "public, max-age=300" : "no-store",
      fill: (html) => renderMacBothPage(html, image, localeCtx.text),
    });
  }

  if (pathname === "/download/journal") {
    const dmg = await latestAppcastDmg(JOURNAL_MACOS_APPCAST_URL);
    return sizedPageResponse(request, env, "/download-journal", dmg?.size ? megabytes(dmg.size, localeCtx.text) : null, localeCtx);
  }

  if (pathname === "/download/journal/windows") {
    const size = await installerSize(await latestJournalWindowsSetupUrl(JOURNAL_WIN_X64));
    const sizeText = size ? localeCtx.text('site.worker.aboutgbx64', { size: decimal(size / 1e9, 1, localeCtx.locale) }) : null;
    return sizedPageResponse(request, env, "/download-journal-windows", sizeText, localeCtx);
  }

  if (pathname === "/download/windows") {
    const size = await installerSize(await latestWindowsSetupUrl());
    return sizedPageResponse(request, env, "/download-windows", size ? megabytes(size, localeCtx.text) : null, localeCtx);
  }

  if (pathname === "/download/android") {
    const facts = await latestAndroidFacts();
    return filledTemplateResponse(request, env, "/download-android", localeCtx, {
      cacheControl: facts?.sha256 && facts?.size ? "public, max-age=300" : "no-store",
      fill: (html) => renderAndroidPage(html, facts, localeCtx),
    });
  }

  if (pathname === "/download") {
    const { slots, complete } = await downloadIndexSlots(localeCtx);
    return filledTemplateResponse(request, env, "/download", localeCtx, {
      cacheControl: complete ? "public, max-age=300" : "no-store",
      fill: (html) => renderDownloadIndex(html, slots),
    });
  }

  // Normalize trailing slashes on /releases/ and /releases/<stream>/ (both bare
  // and explicit locale lanes) so publication.url + "/#v..." links never 404.
  if (
    /^\/releases(?:\/(?:macos|journal-macos|windows|linux|android|wear|ios|browser|garmin))?\/$/.test(
      pathname,
    )
  ) {
    const target = new URL(request.url);
    target.pathname = `${prefixOut}${pathname.slice(0, -1)}`;
    return Response.redirect(target.toString(), 301);
  }

  // Dynamic release-history pages (both bare negotiated and explicit /<slug>/...).
  if (pathname === "/releases") {
    const items = await changelogReleaseItems(JOURNAL_CHANGELOG_URL);
    return releasesResponse(request, items, "journal", localeCtx);
  }
  if (pathname === "/releases/linux") {
    const items = await changelogReleaseItems(LINUX_CHANGELOG_URL);
    return releasesResponse(request, items, "linux", localeCtx);
  }
  if (pathname === "/releases/android") {
    const items = await changelogReleaseItems(ANDROID_CHANGELOG_URL);
    return releasesResponse(request, items, "android", localeCtx);
  }
  if (pathname === "/releases/wear") {
    const items = await changelogReleaseItems(WEAR_CHANGELOG_URL);
    return releasesResponse(request, items, "wear", localeCtx);
  }
  if (pathname === "/releases/ios") {
    const items = await changelogReleaseItems(IOS_CHANGELOG_URL);
    return releasesResponse(request, items, "ios", localeCtx);
  }
  if (pathname === "/releases/browser") {
    const items = await changelogReleaseItems(BROWSER_CHANGELOG_URL);
    return releasesResponse(request, items, "browser", localeCtx);
  }
  if (pathname === "/releases/garmin") {
    const items = await changelogReleaseItems(GARMIN_CHANGELOG_URL);
    return releasesResponse(request, items, "garmin", localeCtx);
  }
  if (pathname === "/releases/journal-macos") {
    const items = await appcastReleaseItems(JOURNAL_MACOS_APPCAST_URL);
    return releasesResponse(request, items, "journalMacos", localeCtx);
  }
  if (pathname === "/releases/macos") {
    const items = await appcastReleaseItems(APPCAST_URL);
    return releasesResponse(request, items, "macos", localeCtx);
  }
  if (pathname === "/releases/windows") {
    const items = await changelogReleaseItems(WIN_CHANGELOG_URL);
    return releasesResponse(request, items, "windows", localeCtx);
  }

  // The not-found page's own path is not a page: it answers 404 like any
  // other missing path.
  if (pathname === "/404" || pathname === "/404.html") {
    return notFound(request, env, localeCtx);
  }

  // Bare /index.html redirects to / so negotiation happens on the canonical path.
  if (!isExplicit && pathname === "/index.html") {
    const target = new URL(request.url);
    target.pathname = "/";
    return Response.redirect(target.toString(), 301);
  }

  // Bare static localized HTML pages: negotiate Accept-Language in place (HTTP 200).
  if (!isExplicit && STATIC_PAGE_ROUTES.has(pathname)) {
    return staticLocalizedResponse(request, env, pathname, localeCtx);
  }

  const response = await env.ASSETS.fetch(request);

  if (response.status === 404) {
    return notFound(request, env, localeCtx);
  }

  if (url.pathname.endsWith(".md")) {
    const headers = new Headers(response.headers);
    headers.set("Content-Type", "text/markdown; charset=utf-8");
    return new Response(response.body, { status: response.status, headers });
  }

  return response;
}

async function fetchHtmlAsset(request, env, targetPathname) {
  const pageUrl = new URL(request.url);
  pageUrl.pathname = targetPathname;
  return env.ASSETS.fetch(htmlAssetRequest(pageUrl, request));
}

async function handleNonOkAsset(request, env, pageResponse, localeCtx) {
  if (pageResponse.status === 404) {
    return notFound(request, env, localeCtx);
  }
  const headers = cleanAssetHeaders(pageResponse.headers);
  return new Response(request.method === "HEAD" ? null : pageResponse.body, {
    status: pageResponse.status,
    headers,
  });
}

async function staticLocalizedResponse(request, env, basePath, localeCtx) {
  const targetPath = assetPathFor(basePath, localeCtx);
  const pageResponse = await fetchHtmlAsset(request, env, targetPath);
  if (!pageResponse.ok) {
    return handleNonOkAsset(request, env, pageResponse, localeCtx);
  }
  const needsStrip = !localeCtx.explicit && localeCtx.locale !== SOURCE_LOCALE;
  const headers = cleanAssetHeaders(pageResponse.headers);
  applyLocaleHeaders(headers, localeCtx, {
    cacheControl: "public, max-age=0, must-revalidate",
    rewritten: needsStrip,
    etagSuffix: !needsStrip && localeCtx.multiLocale ? localeCtx.slug : null,
  });
  if (request.method === "HEAD") {
    return new Response(null, { status: 200, headers });
  }
  if (needsStrip) {
    const stripped = stripLocaleLinksForAuto(await pageResponse.text(), localeCtx.slug);
    return new Response(stripped, { status: 200, headers });
  }
  return new Response(pageResponse.body, { status: 200, headers });
}

async function filledTemplateResponse(request, env, baseAssetPath, localeCtx, { cacheControl, fill }) {
  const targetPath = assetPathFor(baseAssetPath, localeCtx);
  const pageResponse = await fetchHtmlAsset(request, env, targetPath);
  if (!pageResponse.ok) {
    return handleNonOkAsset(request, env, pageResponse, localeCtx);
  }
  const headers = cleanAssetHeaders(pageResponse.headers);
  applyLocaleHeaders(headers, localeCtx, {
    cacheControl,
    rewritten: true,
  });
  if (request.method === "HEAD") {
    return new Response(null, { status: 200, headers });
  }
  let html = await pageResponse.text();
  if (!localeCtx.explicit && localeCtx.locale !== SOURCE_LOCALE) {
    html = stripLocaleLinksForAuto(html, localeCtx.slug);
  }
  return new Response(fill(html), { status: 200, headers });
}

async function notFound(request, env, localeCtx) {
  const targetPath = assetPathFor("/404", localeCtx);
  const notFoundResponse = await fetchHtmlAsset(request, env, targetPath);
  const needsStrip = !localeCtx.explicit && localeCtx.locale !== SOURCE_LOCALE;
  const headers = cleanAssetHeaders(notFoundResponse.headers);
  applyLocaleHeaders(headers, localeCtx, {
    rewritten: needsStrip,
    etagSuffix: !needsStrip && localeCtx.multiLocale ? localeCtx.slug : null,
  });
  if (request.method === "HEAD") {
    return new Response(null, { status: 404, headers });
  }
  if (needsStrip) {
    const stripped = stripLocaleLinksForAuto(await notFoundResponse.text(), localeCtx.slug);
    return new Response(stripped, { status: 404, headers });
  }
  return new Response(notFoundResponse.body, { status: 404, headers });
}

async function sizedPageResponse(request, env, assetPath, sizeText, localeCtx) {
  return filledTemplateResponse(request, env, assetPath, localeCtx, {
    cacheControl: sizeText ? "public, max-age=300" : "no-store",
    fill: (html) => renderSizedPage(html, sizeText, localeCtx.text),
  });
}

function methodNotAllowed(allow) {
  return new Response(null, { status: 405, headers: { Allow: allow } });
}

// Reconstruct an asset request with only method + headers — never the body —
// so disturbed request streams can never throw.
function assetRequest(url, request) {
  return new Request(url, {
    method: request.method,
    headers: request.headers,
  });
}

// Strip conditional validators when fetching HTML templates or negotiated assets
// so Workers Assets never answers an internal read with 304 Not Modified.
function htmlAssetRequest(url, request) {
  const headers = new Headers(request.headers);
  headers.delete("if-none-match");
  headers.delete("if-modified-since");
  headers.delete("range");
  return new Request(url, {
    method: request.method,
    headers,
  });
}

async function appcastReleaseItems(appcastUrl) {
  try {
    const res = await fetch(appcastUrl, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (res.ok) return parseAppcastItems(await res.text());
  } catch {
    return [];
  }
  return [];
}

async function changelogReleaseItems(changelogUrl) {
  try {
    const res = await fetch(changelogUrl, {
      cf: { cacheTtl: RELEASE_CACHE_TTL, cacheEverything: true },
    });
    if (!res.ok) return [];
    return parseChangelogItems(await res.text());
  } catch {
    return [];
  }
}

function releasesResponse(request, items, configKey, localeCtx) {
  const headers = new Headers();
  applyLocaleHeaders(headers, localeCtx, {
    cacheControl: items.length ? "public, max-age=300" : "no-store",
  });
  const body = request.method === "HEAD"
    ? null
    : renderReleasesPage(items, configKey, {
        locale: localeCtx.locale,
        explicit: localeCtx.explicit,
        packaged: localeCtx.packaged,
        textFor: localeCtx.textFor,
      });
  return new Response(body, { status: 200, headers });
}
