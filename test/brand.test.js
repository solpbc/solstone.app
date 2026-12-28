// /brand: every download it links exists, the downloads sit at stable paths
// (never under the immutable, content-stamped /static/), and a deploy never
// regenerates them.
import assert from "node:assert/strict";
import { existsSync, readFileSync, statSync } from "node:fs";
import test from "node:test";
import worker from "../worker.js";
import { PACKAGED_LOCALES, websiteLocaleSlug } from "../i18n/website.mjs";

const isSelfHreflang = (tag) =>
  /\brel="alternate"/.test(tag) &&
  /\bhreflang="[A-Za-z0-9-]+"/.test(tag) &&
  /\bhref="https:\/\/solstone\.app\//.test(tag);
const LOCALE_SLUGS = new Set(PACKAGED_LOCALES.map(websiteLocaleSlug));

const root = new URL("../", import.meta.url);
const read = (path) => readFileSync(new URL(path, root), "utf8");
const page = read("public/brand.html");

function sameOriginRefs(html) {
  return [...html.matchAll(/\b(?:href|src)="(\/[^"#?]*)/g)].map((m) => m[1]);
}

test("every /brand/assets/ link on the page is a committed file", () => {
  const links = [...page.matchAll(/href="(\/brand\/assets\/[^"]+)"/g)].map((m) => m[1]);
  assert.ok(links.length >= 40, `found ${links.length} asset links`);
  for (const link of links) {
    const file = new URL(`public${link}`, root);
    assert.ok(existsSync(file) && statSync(file).size > 0, link);
  }
});

test("the page's images are the same committed files", () => {
  const imgs = [...page.matchAll(/<img[^>]+src="(\/[^"?]+)/g)].map((m) => m[1]);
  for (const src of imgs) assert.ok(existsSync(new URL(`public${src}`, root)), src);
});

test("downloads never live under /static/", () => {
  const downloads = [...page.matchAll(/<a\s[^>]*href="([^"]+)"[^>]*\bdownload\b/g)].map((m) => m[1]);
  assert.ok(downloads.length > 0);
  for (const href of downloads) {
    assert.ok(href.startsWith("/brand/assets/"), href);
  }
});

test("every copy button points at a source on the page", () => {
  const ids = new Set([...page.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
  const sources = [...page.matchAll(/data-copy-from="#([^"]+)"/g)].map((m) => m[1]);
  assert.ok(sources.length > 0);
  for (const id of sources) assert.ok(ids.has(id), id);
});

test("the brand, logo and stickers pages load nothing from another origin", () => {
  for (const path of ["public/brand.html", "public/brand/logo.html", "public/brand/stickers.html"]) {
    const html = read(path);
    const loads = [
      ...html.matchAll(/<(?:script|img|iframe|source|video|audio)\b[^>]*\bsrc="([^"]+)"/g),
      ...html.matchAll(/<link\b[^>]*\bhref="([^"]+)"/g),
      ...html.matchAll(/url\(\s*['"]?([^'")]+)/g),
    ]
      .filter((m) => !/rel="canonical"/.test(m[0]) && !isSelfHreflang(m[0]))
      .map((m) => m[1]);
    for (const url of loads) {
      assert.ok(!/^(https?:)?\/\//.test(url), `${path} loads ${url}`);
    }
  }
});

test("the logo page's canonical is its solstone.app address", () => {
  assert.match(read("public/brand/logo.html"), /<link rel="canonical" href="https:\/\/solstone\.app\/brand\/logo">/);
  assert.match(page, /<link rel="canonical" href="https:\/\/solstone\.app\/brand">/);
});

test("make deploy does not regenerate the brand assets", () => {
  const makefile = read("Makefile");
  const deploy = makefile.match(/^deploy:([^\n]*)\n((?:\t[^\n]*\n)*)/m);
  assert.ok(deploy, "a deploy target exists");
  assert.doesNotMatch(deploy[1] + deploy[2], /brand/);
  assert.match(makefile, /^brand:\n\t\.\/scripts\/gen-brand-assets\.sh$/m);
});

test("/brand is in the sitemap, llms.txt and the site footer", () => {
  const sitemap = read("scripts/gen-sitemap.mjs");
  assert.match(sitemap, /\["\/brand", "public\/brand\.html"\]/);
  assert.match(sitemap, /\["\/brand\/logo", "public\/brand\/logo\.html"\]/);
  assert.match(read("public/llms.txt"), /\(https:\/\/solstone\.app\/brand\)/);
  for (const path of ["public/index.html", "public/download.html", "public/brand.html", "releases.js"]) {
    const footer = read(path).split('<footer class="site-footer">')[1];
    assert.ok(footer, path);
    assert.match(footer, /href="\/brand"/, path);
  }
});

// Pages answered by the worker or a .html asset rather than a file at the path.
const PAGES = new Set(["/", "/blog/", "/brand", "/brand/logo", "/brand/dayground", "/brand/stickers", "/download", "/features", "/gallery", "/mobile", "/install", "/integrate", "/releases", "/tech"]);

function isKnownPage(ref) {
  if (PAGES.has(ref)) return true;
  const slash = ref.indexOf("/", 1);
  if (slash === -1) return false;
  const slug = ref.slice(1, slash);
  const rest = ref.slice(slash) || "/";
  return LOCALE_SLUGS.has(slug) && PAGES.has(rest);
}

test("same-origin references on /brand resolve to files", () => {
  for (const ref of sameOriginRefs(page)) {
    if (isKnownPage(ref)) continue;
    assert.ok(existsSync(new URL(`public${ref}`, root)), ref);
  }
});

test("/brand/mark and its .html and slash forms 301 to /brand/logo with the query", async (t) => {
  t.mock.method(globalThis, "fetch", () => assert.fail("the redirect must not fetch"));
  const env = { ASSETS: { fetch: () => assert.fail("the redirect must not read an asset") } };
  assert.ok(!existsSync(new URL("public/brand/mark.html", root)), "a brand/mark.html asset would answer before the worker");
  for (const path of ["/brand/mark", "/brand/mark/", "/brand/mark.html", "/brand/mark.html/"]) {
    for (const method of ["GET", "HEAD"]) {
      const res = await worker.fetch(new Request(`https://solstone.app${path}?v=1`, { method }), env);
      assert.equal(res.status, 301, path);
      assert.equal(res.headers.get("location"), "https://solstone.app/brand/logo?v=1", path);
    }
  }
});

test("/brands and /brands/mark, the old solpbc.org paths on this domain, 301 to /brand and /brand/logo", async (t) => {
  t.mock.method(globalThis, "fetch", () => assert.fail("the redirect must not fetch"));
  const env = { ASSETS: { fetch: () => assert.fail("the redirect must not read an asset") } };
  const cases = { "/brands": "/brand", "/brands/": "/brand", "/brands.html": "/brand", "/brands/mark": "/brand/logo", "/brands/mark/": "/brand/logo", "/brands/mark.html": "/brand/logo" };
  for (const [path, target] of Object.entries(cases)) {
    const res = await worker.fetch(new Request(`https://solstone.app${path}?v=1`), env);
    assert.equal(res.status, 301, path);
    assert.equal(res.headers.get("location"), `https://solstone.app${target}?v=1`, path);
  }
});

// /brand (unified brand system) and /brand/merch: their drawings are generated
// from the brand source (make sbis).
const SBIS_PAGES = ["public/brand.html", "public/brand/merch.html"];

test("the unified brand and merch pages load nothing from another origin", () => {
  for (const path of SBIS_PAGES) {
    const html = read(path);
    const loads = [
      ...html.matchAll(/<(?:script|img|iframe|source|video|audio)\b[^>]*\bsrc="([^"]+)"/g),
      ...html.matchAll(/<link\b[^>]*\bhref="([^"]+)"/g),
      ...html.matchAll(/<(?:use|image)\b[^>]*\bhref="([^"]+)"/g),
      ...html.matchAll(/url\(\s*['"]?([^'")]+)/g),
    ]
      .filter((m) => !/rel="canonical"/.test(m[0]) && !isSelfHreflang(m[0]))
      .map((m) => m[1]);
    for (const url of loads) assert.ok(!/^(https?:)?\/\//.test(url), `${path} loads ${url}`);
  }
});

test("every generated drawing slot on the brand and merch pages is filled", () => {
  for (const path of SBIS_PAGES) {
    const slots = [...read(path).matchAll(/<!-- gen:sbis:([a-z0-9-]+):begin -->([\s\S]*?)<!-- gen:sbis:\1:end -->/g)];
    assert.ok(slots.length >= 5, `${path}: ${slots.length} slots`);
    for (const [, key, body] of slots) assert.match(body, /^<svg\b[\s\S]*<\/svg>$/, `${path}: ${key} is empty`);
  }
});

test("/brand/system and localized variants 301 to /brand#system and static system.html is retired", async (t) => {
  t.mock.method(globalThis, "fetch", () => assert.fail("the redirect must not fetch"));
  const env = { ASSETS: { fetch: () => assert.fail("the redirect must not read an asset") } };
  assert.ok(!existsSync(new URL("public/brand/system.html", root)), "public/brand/system.html must not exist");
  assert.doesNotMatch(read("scripts/gen-sitemap.mjs"), /\/brand\/system/);
  assert.doesNotMatch(read("public/llms.txt"), /\/brand\/system/);
  for (const [path, expected] of [
    ["/brand/system", "https://solstone.app/brand?v=1#system"],
    ["/brand/system/", "https://solstone.app/brand?v=1#system"],
    ["/brand/system.html", "https://solstone.app/brand?v=1#system"],
    ["/brand/system.html/", "https://solstone.app/brand?v=1#system"],
    ["/de/brand/system", "https://solstone.app/de/brand?v=1#system"],
    ["/de/brand/system/", "https://solstone.app/de/brand?v=1#system"],
    ["/de/brand/system.html", "https://solstone.app/de/brand?v=1#system"],
    ["/de/brand/system.html/", "https://solstone.app/de/brand?v=1#system"],
  ]) {
    for (const method of ["GET", "HEAD"]) {
      const res = await worker.fetch(new Request(`https://solstone.app${path}?v=1`, { method }), env);
      assert.equal(res.status, 301, `${method} ${path}`);
      assert.equal(res.headers.get("location"), expected, `${method} ${path}`);
    }
  }
});

test("/brand.md exists, is linked from /brand and llms.txt, and serves as text/markdown", async () => {
  const mdFile = new URL("public/brand.md", root);
  assert.ok(existsSync(mdFile) && statSync(mdFile).size > 0, "public/brand.md exists");
  assert.match(page, /href="\/brand\.md"/);
  assert.match(read("public/llms.txt"), /\(https:\/\/solstone\.app\/brand\.md\)/);
  assert.match(read("public/_headers"), /^\/brand\.md\n\s+Content-Type: text\/markdown; charset=utf-8/m);
  const env = { ASSETS: { fetch: async () => new Response(read("public/brand.md"), { status: 200 }) } };
  const res = await worker.fetch(new Request("https://solstone.app/brand.md"), env);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("content-type"), "text/markdown; charset=utf-8");
});

test("/brand preserves all unified and legacy section anchors", () => {
  const ids = new Set([...page.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
  for (const anchor of [
    "solstone", "status", "app-icons", "colors", "system", "numbers",
    "hairline", "object", "clear-space", "the-drawing", "the-field",
    "time-of-day", "the-word", "type", "foundations", "voice", "tokens",
    "do-dont", "using",
  ]) {
    assert.ok(ids.has(anchor), `missing anchor #${anchor}`);
  }
});

test("published brand SVGs carry no XML comments", async () => {
  const { readdirSync } = await import("node:fs");
  const svgDir = new URL("public/brand/assets/solstone/svg/", root);
  for (const name of readdirSync(svgDir).filter((f) => f.endsWith(".svg"))) {
    const content = readFileSync(new URL(name, svgDir), "utf8");
    assert.doesNotMatch(content, /<!--/, `${name} contains an XML comment`);
  }
});

test("inline #tokens code blocks match public/static/tokens*.css verbatim", () => {
  for (const [id, file] of [
    ["src-tokens-css", "public/static/tokens.css"],
    ["src-tokens-dark-css", "public/static/tokens-dark.css"],
  ]) {
    const match = page.match(new RegExp(`<code id="${id}">([\\s\\S]*?)</code>`));
    assert.ok(match, `missing <code id="${id}"> on /brand`);
    assert.equal(match[1].trim(), read(file).trim(), `${id} drifted from ${file}`);
  }
});

test("/brand/merch stays unlinked: noindex, no inbound link, no sitemap, llms.txt, robots.txt or download entry", async () => {
  const merch = read("public/brand/merch.html");
  assert.match(merch, /<meta name="robots" content="noindex">/);
  assert.doesNotMatch(merch, /rel="canonical"/);
  const { readdirSync } = await import("node:fs");
  const files = [
    ...readdirSync(new URL("public/", root)).filter((f) => /\.(html|md|txt|xml)$/.test(f)).map((f) => `public/${f}`),
    ...readdirSync(new URL("public/brand/", root)).filter((f) => /\.(html|md)$/.test(f) && f !== "merch.html").map((f) => `public/brand/${f}`),
    "releases.js", "worker.js", "scripts/gen-sitemap.mjs", "scripts/gen-brand-assets.sh",
  ];
  for (const path of files) assert.doesNotMatch(read(path), /brand\/merch/, `${path} mentions /brand/merch`);
});

test("make deploy does not regenerate the system drawings", () => {
  const makefile = read("Makefile");
  const deploy = makefile.match(/^deploy:([^\n]*)\n((?:\t[^\n]*\n)*)/m);
  assert.doesNotMatch(deploy[1] + deploy[2], /sbis/);
  assert.match(makefile, /^sbis:\n\tnode scripts\/gen-sbis\.mjs$/m);
});

// /brand/stickers: the sticker print masters (make brand) and a note for the
// print shop beside each one.
const stickers = read("public/brand/stickers.html");
const STICKER_DIR = "public/brand/assets/solstone/stickers/";

test("/brand/stickers is linked from /brand, links back, and is in the sitemap and llms.txt", () => {
  assert.match(page, /href="\/brand\/stickers"/);
  assert.match(stickers, /href="\/brand"/);
  assert.match(stickers, /<link rel="canonical" href="https:\/\/solstone\.app\/brand\/stickers">/);
  assert.match(read("scripts/gen-sitemap.mjs"), /\["\/brand\/stickers", "public\/brand\/stickers\.html"\]/);
  assert.match(read("public/llms.txt"), /\(https:\/\/solstone\.app\/brand\/stickers\)/);
});

test("every download, image and same-origin link on /brand/stickers resolves, and downloads stay off /static/", () => {
  const refs = sameOriginRefs(stickers);
  assert.ok(refs.filter((r) => r.startsWith(`/${STICKER_DIR.slice(7)}`)).length >= 16);
  for (const ref of refs) {
    if (isKnownPage(ref)) continue;
    const file = new URL(`public${ref}`, root);
    assert.ok(existsSync(file) && statSync(file).size > 0, ref);
  }
  const downloads = [...stickers.matchAll(/<a\s[^>]*href="([^"]+)"[^>]*\bdownload\b/g)].map((m) => m[1]);
  assert.ok(downloads.length > 0);
  for (const href of downloads) assert.ok(href.startsWith("/brand/assets/"), href);
});

test("every note on /brand/stickers has its copy button", () => {
  const ids = new Set([...stickers.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
  const sources = [...stickers.matchAll(/data-copy-from="#([^"]+)"/g)].map((m) => m[1]);
  assert.ok(sources.length >= 9);
  for (const id of sources) assert.ok(ids.has(id), id);
});

test("sticker masters: PNGs say 1024 dpi, PDF pages match the size in the name, and the zips are separate", async () => {
  const { readdirSync } = await import("node:fs");
  const files = readdirSync(new URL(STICKER_DIR, root)).sort();
  assert.ok(files.length >= 16, `${files.length} sticker files`);
  for (const name of files) {
    const buf = readFileSync(new URL(STICKER_DIR + name, root));
    const inches = Number(name.match(/-(\d+)in\.(?:pdf|png)$/)[1]);
    if (name.endsWith(".png")) {
      const at = buf.indexOf("pHYs");
      assert.ok(at > 0, `${name} has no pHYs`);
      assert.equal(buf.readUInt32BE(at + 4), 40315, `${name} x dpi`);
      assert.equal(buf.readUInt32BE(at + 8), 40315, `${name} y dpi`);
      assert.equal(buf[at + 12], 1, `${name} unit`);
      assert.equal(buf.readUInt32BE(20), inches * 1024, `${name} height in px`);
    } else {
      const box = buf.toString("latin1").match(/\/MediaBox \[ 0 0 ([\d.]+) ([\d.]+) \]/);
      assert.ok(box, `${name} MediaBox`);
      assert.equal(Number(box[2]), inches * 72, `${name} page height`);
    }
  }
  const all = readFileSync(new URL("public/brand/assets/solstone.zip", root)).toString("latin1");
  assert.ok(!all.includes("stickers/"), "solstone.zip leaves the sticker masters out");
  for (const member of [
    "solstone/README.txt",
    "solstone/svg/mark-connecting-animated.svg",
    "solstone/svg/mark-connecting.svg",
    "solstone/svg/mark-attention.svg",
    "solstone/svg/mark-paused.svg",
    "solstone/svg/mark-offline.svg",
    "solstone/svg/mark-error.svg",
    "solstone/svg/app-icon-dark.svg",
    "solstone/svg/app-icon-watch.svg",
    "solstone/svg/journal-app-icon-cream-squircle.svg",
  ]) {
    assert.ok(all.includes(member), `solstone.zip holds ${member}`);
  }
  const zip = readFileSync(new URL("public/brand/assets/solstone-stickers.zip", root)).toString("latin1");
  for (const name of files) assert.ok(zip.includes(`stickers/${name}`), `solstone-stickers.zip holds ${name}`);
});
