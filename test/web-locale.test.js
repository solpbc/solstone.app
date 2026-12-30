import assert from "node:assert/strict";
import { existsSync, mkdirSync, readdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import vm from "node:vm";

import {
  canonicalUrlFor,
  finalizeWebsitePage,
  negotiateWebsiteLocale,
  orderedLocales,
  PACKAGED_LOCALES,
  parseLocalePrefix,
  prefixLocalizedLinks,
  renderHreflangTags,
  renderLanguagePicker,
  SOURCE_LOCALE,
  stripLocaleLinksForAuto,
  websiteAutonym,
  websiteHreflang,
  websiteHtmlLangFor,
  websiteLocaleDir,
  websiteLocaleSlug,
  websiteTextFor,
} from "../i18n/website.mjs";
import { showInvite } from "../public/static/join.js";
import { formatReleaseDate, releasePageConfig, renderReleasesPage } from "../releases.js";
import { buildSitemap, PAGES, siteTranslationFiles } from "../scripts/gen-sitemap.mjs";
import { buildDist } from "../scripts/render-website.mjs";
import { createWorker, suffixEtag } from "../worker.js";

const root = new URL("../", import.meta.url);
const read = (rel) => readFileSync(new URL(rel, root), "utf8");

const ALL_TEN = ["en-US", "de", "es-419", "fr", "hi", "it", "my", "te", "th", "zh-Hans"];

function fakeTextFor(locale, id, values = {}) {
  const base = websiteTextFor(SOURCE_LOCALE, id, values);
  if (locale === SOURCE_LOCALE) return base;
  return `[${locale}] ${base}`;
}

test("negotiateWebsiteLocale covers Accept-Language weights, script maximization, and Traditional Chinese guard", () => {
  assert.equal(negotiateWebsiteLocale(null, ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale(undefined, ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("", ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("de", ["en-US"]), "en-US");

  // Direct and weighted matching
  assert.equal(negotiateWebsiteLocale("de-DE,de;q=0.9,en;q=0.8", ALL_TEN), "de");
  assert.equal(negotiateWebsiteLocale("fr-CA;q=0.7,it-CH;q=0.9", ALL_TEN), "it");
  assert.equal(negotiateWebsiteLocale("th-TH,th;q=0.9", ALL_TEN), "th");
  assert.equal(negotiateWebsiteLocale("te-IN", ALL_TEN), "te");
  assert.equal(negotiateWebsiteLocale("my-MM", ALL_TEN), "my");
  assert.equal(negotiateWebsiteLocale("hi-IN", ALL_TEN), "hi");
  assert.equal(negotiateWebsiteLocale("en-GB,de;q=0.9", ALL_TEN), "en-US");

  // Simplified Chinese
  for (const header of ["zh", "zh-CN", "zh-SG", "zh-MY", "zh-Hans", "zh-Hans-TW", "zh_CN"]) {
    assert.equal(negotiateWebsiteLocale(header, ALL_TEN), "zh-Hans", header);
  }

  // Traditional Chinese NEVER gets zh-Hans (even with bare zh fallback in header)
  assert.equal(negotiateWebsiteLocale("zh-TW", ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("zh-HK", ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("zh-MO", ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("zh-Hant", ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("zh-TW,zh;q=0.9,en-US;q=0.8,en;q=0.7", ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("zh-HK,zh;q=0.9", ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("zh-Hant,zh;q=0.9,de;q=0.8", ALL_TEN), "de");
  // Even if bare 'zh' were packaged, blockBareZh fires before exact match.
  assert.equal(negotiateWebsiteLocale("zh-TW,zh;q=0.9", ["en-US", "zh"]), "en-US");
  // Positive twin: when zh-Hant IS packaged, zh-TW matches it.
  assert.equal(negotiateWebsiteLocale("zh-TW,zh;q=0.9,en;q=0.8", [...ALL_TEN, "zh-Hant"]), "zh-Hant");
  // Explicit Hans after Hant still resolves to zh-Hans when requested explicitly.
  assert.equal(negotiateWebsiteLocale("zh-TW,zh-Hans;q=0.8", ALL_TEN), "zh-Hans");

  // Spanish regional & sibling mapping
  assert.equal(negotiateWebsiteLocale("es-MX", ALL_TEN), "es-419");
  assert.equal(negotiateWebsiteLocale("es-AR", ALL_TEN), "es-419");
  assert.equal(negotiateWebsiteLocale("es-US", ALL_TEN), "es-419");
  assert.equal(negotiateWebsiteLocale("es-419", ALL_TEN), "es-419");
  assert.equal(negotiateWebsiteLocale("es", ALL_TEN), "es-419");
  assert.equal(negotiateWebsiteLocale("es-ES", ALL_TEN), "es-419");
  assert.equal(negotiateWebsiteLocale("es-Latn", ALL_TEN), "es-419");
  assert.equal(negotiateWebsiteLocale("es-Latn-ES", ALL_TEN), "es-419");
  // Non-LatAm, non-sibling Spanish region does not force es-419
  assert.equal(negotiateWebsiteLocale("es-GQ", ALL_TEN), "en-US");
  // Non-Latin script guard
  assert.equal(negotiateWebsiteLocale("es-Cyrl-MX", ALL_TEN), "en-US");
  assert.equal(negotiateWebsiteLocale("hi-Latn", ALL_TEN), "en-US");
  // Unpackaged fallthrough: es-ES does not short-circuit if es-419 isn't packaged
  assert.equal(negotiateWebsiteLocale("es-ES,de;q=0.8", ["en-US", "de"]), "de");
  assert.equal(negotiateWebsiteLocale("pt-PT,pt;q=0.9", ALL_TEN), "en-US");
  for (const header of ["pt", "pt-BR", "pt-PT", "pt-AO", "pt-PT,en;q=0.8"]) {
    assert.equal(negotiateWebsiteLocale(header), "pt-BR", header);
  }
  assert.equal(negotiateWebsiteLocale("pt-Cyrl"), "en-US");
  for (const header of ["id", "id-ID", "in", "in-ID", "ms-MY,id;q=0.8"]) {
    assert.equal(negotiateWebsiteLocale(header), "id", header);
  }
  assert.equal(negotiateWebsiteLocale("ms-MY"), "en-US");
  for (const header of ["ja", "ja-JP", "ja-Jpan-JP", "tr-TR,ja;q=0.8"]) {
    assert.equal(negotiateWebsiteLocale(header), "ja", header);
  }
  assert.equal(negotiateWebsiteLocale("ja-Latn"), "en-US");
  for (const header of ["ko", "ko-KR", "ko-Kore-KR", "tr-TR,ko;q=0.8"]) {
    assert.equal(negotiateWebsiteLocale(header), "ko", header);
  }
  assert.equal(negotiateWebsiteLocale("ko-Latn"), "en-US");
  for (const header of ["mr", "mr-IN", "mr-Deva-IN", "tr-TR,mr;q=0.8"]) {
    assert.equal(negotiateWebsiteLocale(header), "mr", header);
  }
  assert.equal(negotiateWebsiteLocale("mr-Latn"), "en-US");
  for (const header of ["vi", "vi-VN", "vi-Latn-VN", "tr-TR,vi;q=0.8"]) {
    assert.equal(negotiateWebsiteLocale(header), "vi", header);
  }
  assert.equal(negotiateWebsiteLocale("tr-TR"), "en-US");

  // RFC 9110 q-value edge cases
  assert.equal(negotiateWebsiteLocale("de;q=0,fr;q=0.5", ALL_TEN), "fr");
  assert.equal(negotiateWebsiteLocale("de;q=0.000,it;q=0.001", ALL_TEN), "it");
  assert.equal(negotiateWebsiteLocale("de;q=1.5,fr;q=0.5", ALL_TEN), "fr");
  assert.equal(negotiateWebsiteLocale("de;q=NaN,fr;q=0.5", ALL_TEN), "fr");
  assert.equal(negotiateWebsiteLocale("de;q=0.1234,fr;q=0.5", ALL_TEN), "fr");
  assert.equal(negotiateWebsiteLocale("*;q=1,de;q=0.4", ALL_TEN), "de");
  assert.equal(negotiateWebsiteLocale("not a tag!!!,fr;q=0.5", ALL_TEN), "fr");
  // Stable order on equal q
  assert.equal(negotiateWebsiteLocale("it;q=0.8,de;q=0.8", ALL_TEN), "it");
});

test("parseLocalePrefix handles canonical slugs, en-US alias, case folds, and rejects non-packaged tags", () => {
  assert.equal(parseLocalePrefix("/", ALL_TEN), null);
  assert.equal(parseLocalePrefix("/install", ALL_TEN), null);
  assert.equal(parseLocalePrefix("/es/install", ALL_TEN), null);
  assert.equal(parseLocalePrefix("/zh-TW/install", ALL_TEN), null);
  assert.equal(parseLocalePrefix("/pt-br/", ALL_TEN), null);

  assert.deepEqual(parseLocalePrefix("/de/install", ALL_TEN), {
    locale: "de",
    slug: "de",
    rest: "/install",
    redirectPathname: null,
  });
  assert.deepEqual(parseLocalePrefix("/en/", ALL_TEN), {
    locale: "en-US",
    slug: "en",
    rest: "/",
    redirectPathname: null,
  });
  assert.deepEqual(parseLocalePrefix("/zh-Hans/install", ALL_TEN), {
    locale: "zh-Hans",
    slug: "zh-hans",
    rest: "/install",
    redirectPathname: "/zh-hans/install",
  });
  assert.deepEqual(parseLocalePrefix("/en-US/", ALL_TEN), {
    locale: "en-US",
    slug: "en",
    rest: "/",
    redirectPathname: "/en/",
  });
  assert.deepEqual(parseLocalePrefix("/DE/features", ALL_TEN), {
    locale: "de",
    slug: "de",
    rest: "/features",
    redirectPathname: "/de/features",
  });
  assert.deepEqual(parseLocalePrefix("/ES-419", ALL_TEN), {
    locale: "es-419",
    slug: "es-419",
    rest: "/",
    redirectPathname: "/es-419/",
  });
});

test("locale metadata helpers emit spec-compliant hreflang, slugs, directions, and autonyms", () => {
  assert.equal(websiteLocaleSlug("en-US"), "en");
  assert.equal(websiteLocaleSlug("zh-Hans"), "zh-hans");
  assert.equal(websiteHtmlLangFor("en-US"), "en");
  assert.equal(websiteHtmlLangFor("zh-Hans"), "zh-Hans");
  assert.equal(websiteHreflang("en-US"), "en");
  assert.equal(websiteHreflang("es-419"), "es");
  assert.equal(websiteHreflang("zh-Hans"), "zh-Hans");
  assert.equal(websiteHreflang("pt-BR"), "pt");
  assert.equal(websiteLocaleSlug("pt-BR"), "pt-br");
  assert.equal(websiteAutonym("pt-BR"), "português (Brasil)");
  assert.equal(websiteLocaleDir("en-US"), "ltr");
  assert.equal(websiteLocaleDir("ar"), "rtl");
  assert.equal(websiteLocaleDir("he-IL"), "rtl");
  assert.equal(websiteAutonym("es-419"), "español (Latinoamérica)");
  assert.equal(websiteAutonym("zh-Hans"), "中文（简体）");
  assert.equal(canonicalUrlFor("/", "en-US"), "https://solstone.app/");
  assert.equal(canonicalUrlFor("/", "de"), "https://solstone.app/de/");
  assert.equal(canonicalUrlFor("/install", "zh-Hans"), "https://solstone.app/zh-hans/install");
  assert.deepEqual(orderedLocales(["zh-Hans", "de", "en-US", "fr"]), ["en-US", "de", "fr", "zh-Hans"]);
});

test("finalizeWebsitePage handles canonical, og:url, hreflang, /en escape hatch, RTL, single-locale, and placements", () => {
  const sample = `<!doctype html>
<html lang="en">
<head>
    <link rel="canonical" href="https://solstone.app/">
    <meta property="og:url" content="https://solstone.app">
</head>
<body>
    <header><a class="lockup" href="/">home</a><a href="/install#macos">install</a><a href="/tech">tech</a><a href="/brand/assets/solstone.zip">zip</a><a href="/download/macos/latest">dmg</a></header>
    <footer class="site-footer">
        <div class="footer-row">
            <nav><a href="/brand">brand</a></nav>
        </div>
    </footer>
</body>
</html>`;

  // Multi-locale explicit German
  const de = finalizeWebsitePage(sample, {
    route: "/",
    locale: "de",
    explicit: true,
    indexable: true,
    packaged: ALL_TEN,
    message: (id, v) => fakeTextFor("de", id, v),
  });
  assert.match(de, /<html lang="de" dir="ltr">/);
  assert.match(de, /<link rel="canonical" href="https:\/\/solstone\.app\/de\/">/);
  assert.match(de, /<meta property="og:url" content="https:\/\/solstone\.app\/de\/">/);
  assert.match(de, /<link rel="alternate" hreflang="es" href="https:\/\/solstone\.app\/es-419\/">/);
  assert.match(de, /<link rel="alternate" hreflang="zh-Hans" href="https:\/\/solstone\.app\/zh-hans\/">/);
  assert.match(de, /<link rel="alternate" hreflang="x-default" href="https:\/\/solstone\.app\/">/);
  assert.doesNotMatch(de, /hreflang="es-419"/);
  assert.doesNotMatch(de, /hreflang="zh"/);
  assert.doesNotMatch(de, /href="https:\/\/solstone\.app\/en\//);
  assert.match(de, /<a class="lockup" href="\/de\/">home<\/a>/);
  assert.match(de, /<a href="\/de\/install#macos">install<\/a>/);
  assert.match(de, /<a href="\/tech">tech<\/a>/);
  assert.match(de, /<a href="\/brand\/assets\/solstone\.zip">zip<\/a>/);
  assert.match(de, /<a href="\/download\/macos\/latest">dmg<\/a>/);
  assert.match(de, /<li class="lang-picker-auto"><a href="\/" hreflang="x-default">/);
  assert.match(de, /<a href="\/en\/" lang="en" hreflang="en">English<\/a>/);
  assert.match(de, /<a href="\/de\/" lang="de" hreflang="de" aria-current="page">Deutsch<\/a>/);

  // Explicit /en/* canonicalizes to bare URL and omits hreflang
  const enExplicit = finalizeWebsitePage(sample, {
    route: "/install",
    locale: "en-US",
    explicit: true,
    indexable: true,
    packaged: ALL_TEN,
  });
  assert.match(enExplicit, /<link rel="canonical" href="https:\/\/solstone\.app\/install">/);
  assert.doesNotMatch(enExplicit, /rel="alternate" hreflang=/);
  assert.match(enExplicit, /<a class="lockup" href="\/en\/">home<\/a>/);
  assert.match(enExplicit, /<li class="lang-picker-auto"><a href="\/install" hreflang="x-default">/);

  // RTL direction
  const ar = finalizeWebsitePage(sample, {
    route: "/",
    locale: "ar",
    explicit: true,
    indexable: true,
    packaged: ["en-US", "ar"],
    message: (id, v) => fakeTextFor("ar", id, v),
  });
  assert.match(ar, /<html lang="ar" dir="rtl">/);

  // Single-locale omits picker and hreflang
  const single = finalizeWebsitePage(sample, {
    route: "/",
    locale: "en-US",
    explicit: false,
    indexable: true,
    packaged: ["en-US"],
  });
  assert.doesNotMatch(single, /lang-picker/);
  assert.doesNotMatch(single, /hreflang=/);
  assert.equal(renderHreflangTags("/", ["en-US"]), "");
  assert.equal(renderLanguagePicker({ route: "/", packaged: ["en-US"] }), "");

  // Non-indexable 404 omits canonical/hreflang and links picker to / and /<slug>/
  const notFound = finalizeWebsitePage(
    '<!doctype html><html lang="en"><head></head><body><footer class="site-footer"><div class="footer-row"></div></footer></body></html>',
    {
      route: "/",
      locale: "de",
      explicit: true,
      indexable: false,
      packaged: ["en-US", "de"],
      message: (id, v) => fakeTextFor("de", id, v),
    },
  );
  assert.doesNotMatch(notFound, /rel="canonical"/);
  assert.doesNotMatch(notFound, /hreflang="x-default" href="https:/);
  assert.match(notFound, /<a href="\/en\/" lang="en" hreflang="en">English<\/a>/);
  assert.match(notFound, /<a href="\/de\/" lang="de" hreflang="de" aria-current="page">Deutsch<\/a>/);

  // brand/logo placement (has inline visually-hidden + print hiding, zero footer-english-notice)
  const logoHtml = read("i18n/pages/brand/logo.html");
  const logoDe = finalizeWebsitePage(logoHtml, {
    route: "/brand/logo",
    locale: "de",
    explicit: true,
    indexable: true,
    pickerPlacement: "logo",
    packaged: ["en-US", "de"],
    message: (id, v) => fakeTextFor("de", id, v),
  });
  assert.match(logoDe, /<\/main>\n  <div class="logo-lang-wrap"><details class="lang-picker">/);
  assert.match(logoDe, /\.visually-hidden \{/);
  assert.match(logoDe, /@media print[\s\S]*\.logo-lang-wrap \{ display: none; \}/);
  assert.doesNotMatch(logoDe, /footer-english-notice/);

  // join placement (zero inline style="", zero footer-english-notice, non-indexable)
  const joinHtml = read("i18n/pages/join.html");
  const joinDe = finalizeWebsitePage(joinHtml, {
    route: "/join",
    locale: "de",
    explicit: true,
    indexable: false,
    pickerPlacement: "join",
    packaged: ["en-US", "de"],
    message: (id, v) => fakeTextFor("de", id, v),
  });
  assert.match(joinDe, /<div class="join-lang-wrap"><details class="lang-picker">/);
  assert.doesNotMatch(joinDe, /\sstyle="/);
  assert.doesNotMatch(joinDe, /footer-english-notice/);
  assert.doesNotMatch(joinDe, /rel="canonical"/);
});

test("prefixLocalizedLinks and stripLocaleLinksForAuto preserve picker links and unlocalized assets", () => {
  const input =
    '<a class="lockup" href="/">home</a>' +
    '<a href="/install#macos">install</a>' +
    '<a href="/gallery/items/01.html">item</a>' +
    '<a href="/brand/dayground/dayground.js">js</a>' +
    '<a href="/brand/dayground/dayground.json">json</a>' +
    '<a href="/brand/dayground.md">md</a>' +
    '<a href="/static/site.css">css</a>' +
    '<a href="/tech">tech</a>' +
    '<a href="/blog/">blog</a>' +
    '<a href="https://example.com/install">ext</a>';
  const prefixed = prefixLocalizedLinks(input, "de");
  assert.ok(prefixed.includes('<a class="lockup" href="/de/">home</a>'));
  assert.ok(prefixed.includes('<a href="/de/install#macos">install</a>'));
  assert.ok(prefixed.includes('href="/gallery/items/01.html"'));
  assert.ok(prefixed.includes('href="/brand/dayground/dayground.js"'));
  assert.ok(prefixed.includes('href="/brand/dayground/dayground.json"'));
  assert.ok(prefixed.includes('href="/brand/dayground.md"'));
  assert.ok(prefixed.includes('href="/static/site.css"'));
  assert.ok(prefixed.includes('href="/tech"'));
  assert.ok(prefixed.includes('href="/blog/"'));
  assert.ok(prefixed.includes('href="https://example.com/install"'));

  const withPicker =
    prefixed +
    renderLanguagePicker({
      route: "/install",
      locale: "de",
      explicit: true,
      packaged: ["en-US", "de"],
      message: (id, v) => fakeTextFor("de", id, v),
    });
  const auto = stripLocaleLinksForAuto(withPicker, "de");
  assert.ok(auto.includes('<a class="lockup" href="/">home</a>'));
  assert.ok(auto.includes('<a href="/install#macos">install</a>'));
  assert.ok(auto.includes('href="/blog/"'));
  assert.doesNotMatch(auto, /lang-picker-auto/);
  assert.ok(auto.includes('<a href="/de/install" lang="de" hreflang="de" aria-current="page">Deutsch</a>'));
  assert.ok(auto.includes('<a href="/en/install" lang="en" hreflang="en">English</a>'));
});

test("suffixEtag produces valid RFC 9110 strong and weak quoted ETags", () => {
  assert.equal(suffixEtag('"abc123"', "en"), '"abc123-en"');
  assert.equal(suffixEtag('W/"abc123"', "de"), 'W/"abc123-de"');
  assert.equal(suffixEtag("unquoted", "en"), null);
  assert.equal(suffixEtag(null, "en"), null);
});

test("multi-locale worker handles bare negotiation, HEAD, headers, ETag, 301 normalization, redirects, 503s, and 404s", async (t) => {
  const mw = createWorker({ packaged: ALL_TEN, textFor: fakeTextFor });
  const assetLog = [];
  const sampleDe =
    '<html lang="de"><a href="/de/install">Install</a>' +
    '<details class="lang-picker"><summary>Deutsch</summary><nav><ul>' +
    '<li class="lang-picker-auto"><a href="/">auto</a></li>' +
    '<li><a href="/en/">English</a></li><li><a href="/de/" aria-current="page">Deutsch</a></li>' +
    "</ul></nav></details></html>";
  const sampleEn = '<html lang="en"><a href="/install">Install</a></html>';
  const assets = new Map([
    ["/", { body: sampleEn, etag: '"home1"' }],
    ["/de/", { body: sampleDe, etag: 'W/"homede"' }],
    ["/es-419/", { body: '<html lang="es-419"><a href="/es-419/install">Instalar</a></html>', etag: '"homees"' }],
    ["/install", { body: '<html lang="en">en install</html>', etag: '"inst1"' }],
    ["/de/install", { body: '<html lang="de"><a href="/de/">home</a></html>', etag: '"instde"' }],
    ["/404", { body: '<html lang="en">en 404</html>', etag: '"404en"' }],
    ["/de/404", { body: '<html lang="de"><a href="/de/">de 404</a></html>', etag: '"404de"' }],
    ["/en/404", { body: '<html lang="en"><a href="/en/">en explicit 404</a></html>', etag: '"404enx"' }],
    ["/de/download-mac", { body: '<html lang="de"><a href="/de/">home</a><!--SIZE_FACT--></html>', etag: '"dmacde"' }],
    ["/download-mac", { body: '<html lang="en"><a href="/">home</a><!--SIZE_FACT--></html>', etag: '"dmacen"' }],
  ]);

  const env = {
    ASSETS: {
      async fetch(req) {
        const u = new URL(req.url);
        assetLog.push({
          pathname: u.pathname,
          method: req.method,
          inm: req.headers.get("if-none-match"),
          ims: req.headers.get("if-modified-since"),
          range: req.headers.get("range"),
        });
        const hit = assets.get(u.pathname);
        if (!hit) {
          return new Response("missing", {
            status: 404,
            headers: { "cf-cache-status": "MISS", age: "12" },
          });
        }
        return new Response(hit.body, {
          status: 200,
          headers: {
            "content-type": "text/html; charset=utf-8",
            "cache-control": "public, max-age=60",
            "content-encoding": "gzip",
            etag: hit.etag,
            "cf-cache-status": "HIT",
            age: "42",
          },
        });
      },
    },
  };

  // Bare GET with no Accept-Language → English, Vary present, ETag suffixed, cf-cache-status/age stripped, no Set-Cookie
  const enRes = await mw.fetch(
    new Request("https://solstone.app/", {
      headers: {
        "if-none-match": '"home1"',
        "if-modified-since": "Mon, 01 Jan 2024 00:00:00 GMT",
        range: "bytes=0-10",
      },
    }),
    env,
  );
  assert.equal(enRes.status, 200);
  assert.equal(enRes.headers.get("content-language"), "en");
  assert.equal(enRes.headers.get("vary"), "Accept-Language");
  assert.equal(enRes.headers.get("etag"), '"home1-en"');
  assert.equal(enRes.headers.get("cf-cache-status"), null);
  assert.equal(enRes.headers.get("age"), null);
  assert.equal(enRes.headers.get("set-cookie"), null);
  assert.equal(assetLog.at(-1).pathname, "/");
  assert.equal(assetLog.at(-1).inm, null);
  assert.equal(assetLog.at(-1).ims, null);
  assert.equal(assetLog.at(-1).range, null);

  // Bare GET with Accept-Language: de → rewritten German, ETag deleted, links stripped, picker kept minus auto
  const deRes = await mw.fetch(new Request("https://solstone.app/", { headers: { "accept-language": "de" } }), env);
  assert.equal(deRes.status, 200);
  assert.equal(deRes.headers.get("content-language"), "de");
  assert.equal(deRes.headers.get("vary"), "Accept-Language");
  assert.equal(deRes.headers.get("etag"), null);
  assert.equal(deRes.headers.get("content-length"), null);
  assert.equal(deRes.headers.get("content-encoding"), null);
  assert.equal(deRes.headers.get("cf-cache-status"), null);
  assert.equal(deRes.headers.get("set-cookie"), null);
  const deBody = await deRes.text();
  assert.ok(deBody.includes('<a href="/install">Install</a>'));
  assert.ok(deBody.includes('<a href="/de/" aria-current="page">Deutsch</a>'));
  assert.doesNotMatch(deBody, /lang-picker-auto/);

  // Bare HEAD returns empty body with headers intact
  const headRes = await mw.fetch(
    new Request("https://solstone.app/", { method: "HEAD", headers: { "accept-language": "es-ES" } }),
    env,
  );
  assert.equal(headRes.status, 200);
  assert.equal(headRes.headers.get("content-language"), "es-419");
  assert.equal(headRes.headers.get("vary"), "Accept-Language");
  assert.equal(await headRes.text(), "");

  // Traditional Chinese stays English on bare URL
  const zhTw = await mw.fetch(
    new Request("https://solstone.app/", { headers: { "accept-language": "zh-TW,zh;q=0.9,en;q=0.8" } }),
    env,
  );
  assert.equal(zhTw.headers.get("content-language"), "en");

  // 301 canonicalization for case-folded & en-US prefixes
  for (const [from, to] of [
    ["/zh-Hans/install?a=1", "https://solstone.app/zh-hans/install?a=1"],
    ["/en-US/", "https://solstone.app/en/"],
    ["/DE/features", "https://solstone.app/de/features"],
    ["/index.html?x=2", "https://solstone.app/?x=2"],
    ["/download.html", "https://solstone.app/download"],
    ["/download/", "https://solstone.app/download"],
    ["/de/download.html?q=1", "https://solstone.app/de/download?q=1"],
    ["/de/download/", "https://solstone.app/de/download"],
    ["/de/download-android.html", "https://solstone.app/de/download/android"],
  ]) {
    const r = await mw.fetch(new Request(`https://solstone.app${from}`), env);
    assert.equal(r.status, 301, from);
    assert.equal(r.headers.get("location"), to, from);
    assert.equal(r.headers.get("set-cookie"), null, from);
  }

  // Prefixed /wear 302
  const wear = await mw.fetch(new Request("https://solstone.app/de/download/wear"), env);
  assert.equal(wear.status, 302);
  assert.equal(wear.headers.get("location"), "https://solstone.app/de/download/android#wear");

  // Negative twin: /zh-TW/install does NOT redirect, returns branded 404
  const badZh = await mw.fetch(new Request("https://solstone.app/zh-TW/install"), env);
  assert.equal(badZh.status, 404);
  assert.equal(badZh.headers.get("content-language"), "en");

  // Bare 404 negotiates locale & strips prefix links + carries Vary
  const bare404 = await mw.fetch(
    new Request("https://solstone.app/does-not-exist", { headers: { "accept-language": "de" } }),
    env,
  );
  assert.equal(bare404.status, 404);
  assert.equal(bare404.headers.get("content-language"), "de");
  assert.equal(bare404.headers.get("vary"), "Accept-Language");
  assert.ok((await bare404.text()).includes('href="/"'));

  // Explicit /de/404 and /en/404 carry Content-Language and NO Vary
  const de404 = await mw.fetch(new Request("https://solstone.app/de/404"), env);
  assert.equal(de404.status, 404);
  assert.equal(de404.headers.get("content-language"), "de");
  assert.equal(de404.headers.get("vary"), null);
  assert.ok((await de404.text()).includes('href="/de/"'));

  const en404 = await mw.fetch(new Request("https://solstone.app/en/404"), env);
  assert.equal(en404.status, 404);
  assert.equal(en404.headers.get("content-language"), "en");
  assert.equal(en404.headers.get("vary"), null);

  // Dynamic /download/mac bare vs explicit + concurrent isolation
  const realFetch = globalThis.fetch;
  t.after(() => { globalThis.fetch = realFetch; });
  globalThis.fetch = () => Promise.resolve(Response.json({
    schema: 1,
    url: "https://updates.solstone.app/macos-both/releases/solstone-1.dmg",
    length: 186_000_000,
  }));

  const [bareMacDe, explicitMacDe, bareMacEn] = await Promise.all([
    mw.fetch(new Request("https://solstone.app/download/mac", { headers: { "accept-language": "de" } }), env),
    mw.fetch(new Request("https://solstone.app/de/download/mac"), env),
    mw.fetch(new Request("https://solstone.app/download/mac"), env),
  ]);
  assert.equal(bareMacDe.headers.get("content-language"), "de");
  assert.equal(bareMacDe.headers.get("vary"), "Accept-Language");
  assert.ok((await bareMacDe.text()).includes('href="/"'));

  assert.equal(explicitMacDe.headers.get("content-language"), "de");
  assert.equal(explicitMacDe.headers.get("vary"), null);
  assert.ok((await explicitMacDe.text()).includes('href="/de/"'));

  assert.equal(bareMacEn.headers.get("content-language"), "en");
  assert.equal(bareMacEn.headers.get("vary"), "Accept-Language");

  // All 7 localized binary-permalink 503 responses
  globalThis.fetch = () => Promise.reject(new Error("offline"));
  const permalinks = [
    "/download/macos/latest",
    "/download/mac/latest",
    "/download/journal/latest",
    "/download/journal/windows/latest",
    "/download/windows/latest",
    "/download/android/latest",
    "/download/wear/latest",
  ];
  for (const path of permalinks) {
    const r = await mw.fetch(
      new Request(`https://solstone.app${path}`, { headers: { "accept-language": "de" } }),
      env,
    );
    assert.equal(r.status, 503, path);
    assert.equal(r.headers.get("content-language"), "de", path);
    assert.equal(r.headers.get("vary"), "Accept-Language", path);
    assert.equal(r.headers.get("cache-control"), "no-store", path);
    assert.ok((await r.text()).startsWith("[de] "), path);
  }

  // Non-2xx non-404 asset response still cleans cf-cache-status/age
  const errEnv = {
    ASSETS: {
      async fetch() {
        return new Response("upstream err", {
          status: 500,
          headers: { "cf-cache-status": "DYNAMIC", age: "9" },
        });
      },
    },
  };
  const errRes = await mw.fetch(new Request("https://solstone.app/install", { headers: { "accept-language": "de" } }), errEnv);
  assert.equal(errRes.status, 500);
  assert.equal(errRes.headers.get("cf-cache-status"), null);
  assert.equal(errRes.headers.get("age"), null);
});

test("releases.js localizes dates, configs, bundled journal links, and picker per request without leaking state", () => {
  const rfcDateDe = formatReleaseDate("Mon, 07 Dec 2026 12:00:00 +0000", "de", fakeTextFor);
  const isoDateDe = formatReleaseDate("2026-12-07", "de", fakeTextFor);
  const rfcDateEn = formatReleaseDate("Mon, 07 Dec 2026 12:00:00 +0000", "en-US", fakeTextFor);
  assert.equal(rfcDateDe, "7. Dezember 2026");
  assert.equal(isoDateDe, "7. Dezember 2026");
  assert.equal(rfcDateEn, "december 7, 2026");

  const items = [{
    version: "2.1.0",
    build: "42",
    pubDate: "Mon, 07 Dec 2026 12:00:00 +0000",
    description: "Updated the bundled solstone journal to 2.0.5.\n\n- Fixed a sync issue.",
  }];

  const cfgDe = releasePageConfig("macos", "de", fakeTextFor);
  assert.ok(cfgDe.heading.startsWith("[de] "));

  const explicitDe = renderReleasesPage(items, "macos", {
    locale: "de",
    explicit: true,
    packaged: ["en-US", "de", "es-419"],
    textFor: fakeTextFor,
  });
  const bareEn = renderReleasesPage(items, "macos", {
    locale: "en-US",
    explicit: false,
    packaged: ["en-US", "de", "es-419"],
    textFor: fakeTextFor,
  });

  assert.match(explicitDe, /<html lang="de" dir="ltr">/);
  assert.match(explicitDe, /<link rel="canonical" href="https:\/\/solstone\.app\/de\/releases\/macos">/);
  assert.match(explicitDe, /<link rel="alternate" hreflang="es" href="https:\/\/solstone\.app\/es-419\/releases\/macos">/);
  assert.match(explicitDe, /href="\/de\/releases#v2\.0\.5"/);
  assert.match(explicitDe, /href="\/de\/download\/macos"/);
  assert.match(explicitDe, /<li class="lang-picker-auto"><a href="\/releases\/macos" hreflang="x-default">/);
  // The privacy policy is published in German, so there is nothing left to say is in English.
  assert.doesNotMatch(explicitDe, /footer-english-notice/);

  // Hindi checkout is still in English, so its pages keep a line.
  const explicitHi = renderReleasesPage(items, "macos", {
    locale: "hi",
    explicit: true,
    packaged: ["en-US", "hi"],
    textFor: fakeTextFor,
  });
  assert.match(explicitHi, /<p class="footer-english-notice">/);
  assert.doesNotMatch(explicitHi, /<p class="footer-english-notice" style=/);

  const bareDe = renderReleasesPage(items, "macos", {
    locale: "de",
    explicit: false,
    packaged: ["en-US", "de", "es-419"],
    textFor: fakeTextFor,
  });
  assert.match(bareDe, /href="\/releases#v2\.0\.5"/);
  assert.doesNotMatch(bareDe, /lang-picker-auto/);
  assert.match(bareDe, /<a href="\/de\/releases\/macos" lang="de" hreflang="de" aria-current="page">Deutsch<\/a>/);

  assert.match(bareEn, /<html lang="en" dir="ltr">/);
  assert.match(bareEn, /<link rel="canonical" href="https:\/\/solstone\.app\/releases\/macos">/);
  assert.match(bareEn, /href="\/releases#v2\.0\.5"/);
  assert.doesNotMatch(bareEn, /\[de\]/);
  assert.doesNotMatch(bareEn, /lang-picker-auto/);
});

test("join.js preserves hash across language picker links on init and hashchange without doubling", () => {
  const listeners = new Map();
  const makeLink = (initial) => {
    const link = {
      href: initial,
      getAttribute(name) { return name === "href" ? this.href : null; },
      setAttribute(name, val) { if (name === "href") this.href = val; },
      addEventListener(type, fn) { this[`on_${type}`] = fn; },
    };
    return link;
  };
  const links = [makeLink("/en/join"), makeLink("/de/join#stale")];
  const el = () => ({
    hidden: false,
    textContent: "",
    href: "",
    dataset: { copied: "c", manual: "m" },
    removeAttribute() { this.href = ""; },
    addEventListener() {},
  });
  const elements = new Map(["invite", "invalid", "open", "copy", "status", "address"].map((id) => [id, el()]));
  const win = {
    location: { hash: "#at:space/did:plc:abc123/app.solstone.note/key1" },
    navigator: { clipboard: { writeText: async () => {} } },
    addEventListener(type, fn) { listeners.set(type, fn); },
  };
  const doc = {
    getElementById: (id) => elements.get(id),
    querySelectorAll: (sel) => (sel === ".lang-picker a" ? links : []),
  };

  showInvite(win, doc);
  assert.equal(links[0].href, "/en/join#at:space/did:plc:abc123/app.solstone.note/key1");
  assert.equal(links[1].href, "/de/join#at:space/did:plc:abc123/app.solstone.note/key1");

  win.location.hash = "#at:space/did:plc:xyz789/app.solstone.note/key2";
  listeners.get("hashchange")();
  assert.equal(links[0].href, "/en/join#at:space/did:plc:xyz789/app.solstone.note/key2");
  assert.equal(links[1].href, "/de/join#at:space/did:plc:xyz789/app.solstone.note/key2");

  win.location.hash = "";
  listeners.get("hashchange")();
  assert.equal(links[0].href, "/en/join");
  assert.equal(links[1].href, "/de/join");

  // Minimal mock without querySelectorAll still works
  showInvite(win, { getElementById: (id) => elements.get(id) });
});

test("brand.js reads localized copy feedback from #copy-live dataset with zero unrendered i18n tokens", async () => {
  const src = read("public/static/brand.js");
  assert.doesNotMatch(src, /\[\[i18n:/);

  const live = {
    textContent: "",
    dataset: { copied: "kopiert", fallback: "auswählen", copyFailed: "fehler —" },
  };
  let clickHandler;
  const btn = {
    textContent: "copy",
    classList: { contains: () => false },
    hasAttribute: (k) => k === "data-copy-text",
    getAttribute: (k) => (k === "data-copy-text" ? "#E8913A" : null),
    setAttribute() {},
    removeAttribute() {},
    addEventListener(type, fn) { if (type === "click") clickHandler = fn; },
  };
  let clipboardOk = true;
  const ctx = vm.createContext({
    document: {
      documentElement: { classList: { add() {} } },
      getElementById: (id) => (id === "copy-live" ? live : null),
      querySelectorAll: () => [btn],
      querySelector: () => null,
    },
    navigator: {
      clipboard: {
        writeText: () => (clipboardOk ? Promise.resolve() : Promise.reject(new Error("denied"))),
      },
    },
    setTimeout: () => 1,
    clearTimeout() {},
  });
  vm.runInContext(src, ctx);
  clickHandler();
  await new Promise((r) => setImmediate(r));
  assert.equal(live.textContent, "kopiert");
  assert.equal(btn.textContent, "kopiert");

  clipboardOk = false;
  clickHandler();
  await new Promise((r) => setImmediate(r));
  assert.equal(live.textContent, "fehler — auswählen");
});

test("dayground-playground.js substitutes literal placeholders from dataset and XML-escapes SVG labels", () => {
  const src = read("public/static/dayground-playground.js");
  assert.doesNotMatch(src, /\[\[i18n:/);
  assert.match(src, /new Intl\.DateTimeFormat\(document\.documentElement\.lang \|\| undefined/);
  assert.match(src, /p\.key === 'night'/);
  assert.match(src, /escapeXml\(WORD\.dawn\)/);
  assert.match(src, /escapeXml\(WORD\.dusk\)/);
  assert.match(src, /\.replaceAll\('\$\{clockText\(m\)\}', \(\) => nowClock\)/);
  assert.match(src, /\.replaceAll\('\$\{p\.word\}', \(\) => p\.word\)/);

  // Verify the replacement semantics with a $-bearing string (function replacer prevents $& expansion).
  const tpl = "jetzt: ${clockText(m)}, ${p.word} (${pct}%).";
  const out = tpl
    .replaceAll("${clockText(m)}", () => "14:30")
    .replaceAll("${p.word}", () => "Mittag $&")
    .replaceAll("${pct}", () => "55");
  assert.equal(out, "jetzt: 14:30, Mittag $& (55%).");

  const daygroundHtml = read("public/brand/dayground.html");
  for (const attr of [
    "data-night=",
    "data-dawn=",
    "data-dusk=",
    "data-midday=",
    "data-morning=",
    "data-afternoon=",
    "data-readout-night=",
    "data-readout-day=",
  ]) {
    assert.ok(daygroundHtml.includes(attr), `missing ${attr} on dayground.html`);
  }
});

test("buildDist wipes stale files, builds /en/ and translated trees incl. dayground, skips /tech, and writes _headers without Vary", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "solstone-dist-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, "stale.txt"), "old");

  await buildDist({
    outDir: dir,
    packaged: ["en-US", "de", "zh-Hans"],
    textFor: fakeTextFor,
  });

  assert.equal(existsSync(join(dir, "stale.txt")), false);
  assert.equal(existsSync(join(dir, "en/index.html")), true);
  assert.equal(existsSync(join(dir, "de/index.html")), true);
  assert.equal(existsSync(join(dir, "zh-hans/index.html")), true);
  assert.equal(existsSync(join(dir, "zh-Hans/index.html")), false);
  assert.equal(existsSync(join(dir, "de/tech.html")), false);
  assert.equal(existsSync(join(dir, "tech.html")), true);
  assert.equal(existsSync(join(dir, "de/brand/dayground/dayground.js")), false);
  assert.equal(existsSync(join(dir, "de/brand/dayground/dayground.json")), false);
  assert.equal(existsSync(join(dir, "de/brand/dayground.md")), false);
  assert.equal(existsSync(join(dir, "brand/dayground/dayground.js")), true);

  const deDayground = readFileSync(join(dir, "de/brand/dayground.html"), "utf8");
  assert.match(deDayground, /<html lang="de" dir="ltr">/);
  assert.match(deDayground, /<link rel="canonical" href="https:\/\/solstone\.app\/de\/brand\/dayground">/);
  assert.ok(deDayground.includes("[de] "));
  for (const lang of ["de", "zh-hans"]) {
    const page = readFileSync(join(dir, lang, "brand/dayground.html"), "utf8");
    const ids = [...page.matchAll(/\sid="([^"]*)"/g)].map(m => m[1]);
    for (const target of ["the-spec", "for-agents", "using-the-dayground", "8-the-night-sky"]) {
      assert.equal(ids.filter(id => id === target).length, 1, lang + " " + target);
    }
    assert.ok(!ids.includes(""));
    const download = readFileSync(join(dir, lang, "download.html"), "utf8");
    assert.doesNotMatch(download, /aria-label="[^"]*</);
    const features = readFileSync(join(dir, lang, "features.html"), "utf8");
    const rows = [...features.matchAll(/<li id="([^"]+)"/g)].map(m => m[1]);
    assert.ok(rows.includes("import") && rows.includes("social-import"));
    assert.equal(rows.length, new Set(rows).size);
  }

  const items = "gallery/items";
  const files = readdirSync(join(dir, items), { recursive: true }).filter(f => f.endsWith(".html"));
  assert.ok(files.length > 0);
  for (const file of files) {
    const rendered = readFileSync(join(dir, items, file), "utf8");
    assert.match(rendered, /id="exhibit-nav"/, file);
    assert.match(rendered, /href="\/gallery"/, file);
    assert.equal(readFileSync(join(dir, items, file + ".txt"), "utf8"), read(join("public", items, file)));
  }
  const atlas = readFileSync(join(dir, items, "atlas-where-i-spent-2025/index.html"), "utf8");
  assert.ok(atlas.includes("const diameter=pinSize(p)"));
  assert.ok(atlas.includes("offsets.find"));
  const portrait = readFileSync(join(dir, items, "portrait-of-the-year/claude.html"), "utf8");
  assert.ok(portrait.includes("dialog.showModal()"));
  assert.equal(portrait.match(/<div class="plate[ "]/g).length, 26);
  assert.doesNotMatch(portrait, /Looking it up…|undefined: 11 September/);
  const post = "blog/v2-is-out/index.html";
  const posted = readFileSync(join(dir, post), "utf8");
  assert.match(posted, /<aside class="blog-back"/);
  const article = html => html.match(/<article class="blog-article">[\s\S]*?<\/article>/)[0];
  assert.equal(article(posted), article(read("public/" + post)));

  const enHome = readFileSync(join(dir, "en/index.html"), "utf8");
  assert.match(enHome, /<link rel="canonical" href="https:\/\/solstone\.app\/">/);
  assert.doesNotMatch(enHome, /rel="alternate" hreflang=/);

  const headers = readFileSync(join(dir, "_headers"), "utf8");
  assert.match(headers, /\/en\/\*\n  Content-Language: en/);
  assert.match(headers, /\/de\/\*\n  Content-Language: de/);
  assert.match(headers, /\/zh-hans\/\*\n  Content-Language: zh-Hans/);
  assert.doesNotMatch(headers, /Vary:/i);
});

test("buildSitemap scales with packaged locales, excludes /en/* and /tech prefixes, keeps trailing slash on /<slug>/, and throws on missing catalog", () => {
  const seen = [];
  const { xml, entries } = buildSitemap({
    packaged: ALL_TEN,
    lastmodFor: (file) => {
      seen.push(file);
      return file.includes("zh-Hans") ? "2026-12-07" : "2026-11-01";
    },
    blogIndexExists: false,
    blogPosts: [],
  });
  const localizedPageCount = PAGES.filter(([p]) => p !== "/tech").length;
  const expectedTotal = PAGES.length + (ALL_TEN.length - 1) * localizedPageCount;
  assert.equal(entries.length, expectedTotal);
  assert.match(xml, /<loc>https:\/\/solstone\.app\/<\/loc>/);
  assert.match(xml, /<loc>https:\/\/solstone\.app\/tech<\/loc>/);
  assert.match(xml, /<loc>https:\/\/solstone\.app\/de\/<\/loc>/);
  assert.match(xml, /<loc>https:\/\/solstone\.app\/zh-hans\/<\/loc>/);
  assert.match(xml, /<loc>https:\/\/solstone\.app\/es-419\/install<\/loc>/);
  assert.doesNotMatch(xml, /<loc>https:\/\/solstone\.app\/de<\/loc>/);
  assert.doesNotMatch(xml, /<loc>https:\/\/solstone\.app\/en\//);
  assert.doesNotMatch(xml, /<loc>https:\/\/solstone\.app\/de\/tech<\/loc>/);
  assert.ok(seen.includes("i18n/catalog/translations/zh-Hans/websites.ftl"));

  assert.throws(
    () => buildSitemap({ packaged: ["en-US", "xx-Missing"], lastmodFor: () => "2026-12-07", blogIndexExists: false, blogPosts: [] }),
    /Missing translation catalog/,
  );
});

test("buildSitemap covers every locale the site packages, however its catalog files are named", () => {
  const seen = new Set();
  const { xml } = buildSitemap({
    lastmodFor: (file) => {
      seen.add(file);
      return "2026-12-24";
    },
    blogIndexExists: false,
    blogPosts: [],
  });
  for (const locale of PACKAGED_LOCALES) {
    if (locale === SOURCE_LOCALE) continue;
    assert.ok(xml.includes(`<loc>https://solstone.app/${websiteLocaleSlug(locale)}/</loc>`), locale);
    const files = siteTranslationFiles(locale);
    assert.ok(files.length > 0, `${locale} has no website catalog file`);
    for (const file of files) assert.ok(seen.has(file), `${file} does not date the ${locale} pages`);
  }
});

test("siteTranslationFiles finds website text by message id, not by file name", () => {
  const root = mkdtempSync(join(tmpdir(), "sitemap-catalog-"));
  try {
    const dir = join(root, "i18n/catalog/translations/xx");
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, "one.ftl"), "site.home.title = a\n");
    writeFileSync(join(dir, "two.ftl"), "# note\n\nsite.brand.title = b\n");
    writeFileSync(join(dir, "portal.ftl"), "account.title = see site.home.title\n");
    assert.deepEqual(siteTranslationFiles("xx", root), [
      "i18n/catalog/translations/xx/one.ftl",
      "i18n/catalog/translations/xx/two.ftl",
    ]);
    assert.deepEqual(siteTranslationFiles("yy", root), []);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("buildSitemap includes English-only /blog/ and listed posts, excludes unlisted posts, and throws on missing post HTML", () => {
  const present = new Set([
    "public/blog/index.html",
    "public/blog/post-one/index.html",
    "public/blog/post-two/index.html",
  ]);
  const { xml } = buildSitemap({
    packaged: ["en-US", "de"],
    lastmodFor: () => "2026-12-14",
    checkExists: (rel) => present.has(rel),
    blogIndexExists: true,
    blogPosts: [
      { slug: "post-one", unlisted: false },
      { slug: "post-two" },
      { slug: "secret-post", unlisted: true },
    ],
  });
  assert.match(xml, /<loc>https:\/\/solstone\.app\/blog\/<\/loc>/);
  assert.match(xml, /<loc>https:\/\/solstone\.app\/blog\/post-one\/<\/loc>/);
  assert.match(xml, /<loc>https:\/\/solstone\.app\/blog\/post-two\/<\/loc>/);
  assert.doesNotMatch(xml, /secret-post/);
  assert.doesNotMatch(xml, /<loc>https:\/\/solstone\.app\/de\/blog/);

  assert.throws(
    () =>
      buildSitemap({
        packaged: ["en-US"],
        lastmodFor: () => "2026-12-14",
        checkExists: () => false,
        blogIndexExists: true,
        blogPosts: [{ slug: "missing-post", unlisted: false }],
      }),
    /Missing blog post HTML for sitemap slug missing-post/,
  );
});

test("wrangler.toml run_worker_first matches negotiated/dynamic routes and excludes static assets and static /<slug>/*", () => {
  const toml = read("wrangler.toml");
  assert.match(toml, /directory = "\.\/dist\/public"/);
  const match = toml.match(/run_worker_first = \[([\s\S]*?)\]/);
  assert.ok(match, "run_worker_first block exists");
  const rules = [...match[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]);
  assert.ok(rules.length <= 100, `too many rules: ${rules.length}`);
  assert.equal(new Set(rules).size, rules.length, "duplicate run_worker_first rule");
  for (const rule of rules) {
    assert.ok((rule.match(/\*/g) || []).length <= 1, `multiple wildcards in ${rule}`);
  }

  // Cloudflare Assets glob semantics: '*' crosses '/'.
  const regexes = rules.map((r) => new RegExp("^" + r.replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*") + "$"));
  const hitsWorker = (p) => regexes.some((re) => re.test(p));

  for (const p of [
    "/",
    "/index.html",
    "/install",
    "/brand/dayground",
    "/join",
    "/download",
    "/download.html",
    "/de/download",
    "/de/download.html",
    "/zh-hans/download-android",
    "/404",
    "/de/404",
  ]) {
    assert.equal(hitsWorker(p), true, `expected worker-first for ${p}`);
  }

  for (const p of [
    "/static/site.css",
    "/brand/assets/solstone.zip",
    "/oauth-client-metadata.json",
    "/oauth/mcp-client-metadata.json",
    "/oauth/mail-client-metadata.json",
    "/.well-known/site.standard.publication/releases",
    "/.well-known/site.standard.publication/blog",
    "/blog/",
    "/blog/feed.xml",
    "/install.sh",
    "/platform-install.sh",
    "/robots.txt",
    "/sitemap.xml",
    "/tech",
    "/en/",
    "/en/install",
    "/de/",
    "/de/install",
    "/zh-hans/brand/dayground",
  ]) {
    assert.equal(hitsWorker(p), false, `expected static asset bypass for ${p}`);
  }
});

test("download sizes use the reader's decimal mark and Latin digits", async (t) => {
  const origin = "https://updates.solstone.app";
  const journal = `${origin}/solstone-journal/release/windows`;
  const android = `${origin}/solstone-android/release`;
  const sized = (bytes) => () => new Response(null, { headers: { "content-length": String(bytes) } });
  // Both sizes sit where rounding or grouping could change the number: 1.15 GB
  // has always shown as 1.1, and 1234.57 MB has no thousands mark.
  const routes = {
    [`${journal}/releases.win.json`]: () => Response.json({ Assets: [{ Type: "Full", Version: "7.4.4" }] }),
    [`${journal}/solstone-journal-7.4.4-windows-x86_64-setup.exe`]: sized(1_150_000_000),
    [`${android}/latest`]: () => new Response("version=7.8.8\n"),
    [`${android}/7.8.8/solstone-android-7.8.8.apk`]: sized(1_234_567_890),
  };
  const realFetch = globalThis.fetch;
  t.after(() => { globalThis.fetch = realFetch; });
  globalThis.fetch = async (input) => routes[input]?.() ?? new Response("", { status: 404 });

  const pages = {
    "/download": "<!--slot journal-windows-size-->none<!--/slot-->",
    "/download-journal-windows": "<!--SIZE_LEAD-->",
    "/download-android": "{{SIZE_PAREN}}",
  };
  const env = {
    ASSETS: {
      async fetch(req) {
        const page = new URL(req.url).pathname.replace(/^\/(?:en|de|my)(?=\/)/, "");
        return new Response(pages[page], { headers: { "content-type": "text/html; charset=utf-8" } });
      },
    },
  };
  const mw = createWorker();

  for (const [locale, gb, mb] of [[SOURCE_LOCALE, "1.1", "1234.57"], ["de", "1,1", "1234,57"], ["my", "1.1", "1234.57"]]) {
    for (const [path, id, size] of [
      ["/download", "site.worker.aboutgb", gb],
      ["/download/journal/windows", "site.worker.aboutgbx64", gb],
      ["/download/android", "site.worker.mb", mb],
    ]) {
      const expected = websiteTextFor(locale, id, { size });
      const negotiated = await mw.fetch(
        new Request(`https://solstone.app${path}`, { headers: { "accept-language": locale } }),
        env,
      );
      assert.ok((await negotiated.text()).includes(expected), `${locale} ${path}`);
      const explicit = await mw.fetch(new Request(`https://solstone.app/${websiteLocaleSlug(locale)}${path}`), env);
      assert.ok((await explicit.text()).includes(expected), `/${websiteLocaleSlug(locale)}${path}`);
    }
  }
});

test("the language picker keeps known release and setup fragments and discards unknown hashes", () => {
  for (const [path, hash, expected] of [
    ["/releases/ios", "#v2.0.42-198", "v2.0.42-198"],
    ["/install", "#connect-linux", "connect-linux"],
    ["/install", "#unknown", ""],
    ["/join", "#private", "unchanged"],
  ]) {
    const link = { hash: "unchanged" };
    const context = {
      location: { pathname: path, hash },
      document: {
        querySelectorAll: selector => selector.includes("lang-picker") ? [link] : [],
        getElementById: id => ["v2.0.42-198", "linux"].includes(id),
        querySelector: () => null,
        addEventListener() {},
      },
      window: { addEventListener() {} },
    };
    vm.runInNewContext(read("public/static/site.js"), context);
    assert.equal(link.hash, expected);
  }
});
