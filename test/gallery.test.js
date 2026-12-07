// /gallery: indexable showcase with canonical, sitemap/llms/nav inclusion, while all 30 hosted items and downloads stay noindex with zero external loads.
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import test from "node:test";

const root = new URL("../", import.meta.url);
const read = (p) => readFileSync(new URL(p, root), "utf8");
const page = read("public/gallery.html");

function walkFiles(dirUrl) {
  const out = [];
  for (const entry of readdirSync(dirUrl, { withFileTypes: true })) {
    const child = new URL(entry.name + (entry.isDirectory() ? "/" : ""), dirUrl);
    if (entry.isDirectory()) out.push(...walkFiles(child));
    else out.push(child);
  }
  return out;
}

test("/gallery is indexable, canonical, and linked from sitemap, llms.txt, header nav, and footer while /gallery/items/* stays noindex", () => {
  assert.doesNotMatch(page, /<meta name="robots" content="noindex">/i);
  assert.match(page, /<link rel="canonical" href="https:\/\/solstone\.app\/gallery">/);
  assert.match(read("public/_headers"), /\/gallery\/items\/\*\n\s+X-Robots-Tag: noindex/);
  assert.doesNotMatch(read("public/_headers"), /^\/gallery\/\*\n\s+X-Robots-Tag: noindex/m);

  assert.match(read("scripts/gen-sitemap.mjs"), /\["\/gallery", "public\/gallery\.html"\]/);
  assert.match(read("public/sitemap.xml"), /<loc>https:\/\/solstone\.app\/gallery<\/loc>/);
  assert.match(read("public/llms.txt"), /\(https:\/\/solstone\.app\/gallery\)/);

  for (const p of ["public/index.html", "public/download.html", "public/features.html", "public/gallery.html", "public/brand.html", "releases.js"]) {
    const html = read(p);
    const header = html.split('<header class="site-header">')[1]?.split("</header>")[0];
    const footer = html.split('<footer class="site-footer">')[1];
    assert.ok(header, p);
    assert.ok(footer, p);
    assert.match(header, /href="\/gallery"/, p);
    assert.match(footer, /href="\/gallery"/, p);
  }
});

test("all 23 gallery entries, thumbnails, downloads, and interactive links resolve to real files", () => {
  const cards = [...page.matchAll(/class="gal-card"\s+data-id="(\d+)"/g)].map((m) => m[1]);
  assert.equal(cards.length, 23, `expected 23 gallery cards, got ${cards.length}`);

  const imgs = [...page.matchAll(/<img[^>]+src="(\/gallery\/thumbs\/[^"]+)"/g)].map((m) => m[1]);
  assert.equal(imgs.length, 23);
  for (const src of imgs) {
    const f = new URL(`public${src}`, root);
    assert.ok(existsSync(f) && statSync(f).size > 0, `missing thumb ${src}`);
  }

  const itemLinks = [...page.matchAll(/href="(\/gallery\/items\/[^"]+)"/g)].map((m) => m[1]);
  assert.ok(itemLinks.length >= 23);
  for (const href of itemLinks) {
    const target = href.endsWith("/") ? `public${href}index.html` : `public${href}`;
    const f = new URL(target, root);
    assert.ok(existsSync(f) && statSync(f).size > 0, `missing item target ${href}`);
  }

  const downloads = [...page.matchAll(/<a\s[^>]*href="([^"]+)"[^>]*\bdownload\b/g)].map((m) => m[1]);
  assert.ok(downloads.length >= 8, `expected raw downloads, got ${downloads.length}`);
  for (const href of downloads) {
    assert.ok(href.startsWith("/gallery/items/"), `download outside /gallery/items/: ${href}`);
  }

  const prompts = JSON.parse(read("public/gallery/prompts.json"));
  for (const id of cards) {
    assert.ok(Array.isArray(prompts[id]) && prompts[id].length >= 1, `missing prompt for #${id}`);
  }
});

test("/gallery and every hosted gallery HTML item load nothing from another origin, and every item carries noindex with zero sealed j# links", () => {
  const itemHtmlFiles = walkFiles(new URL("public/gallery/items/", root)).filter((u) => u.pathname.endsWith(".html"));
  assert.ok(itemHtmlFiles.length >= 29, `expected >=29 item HTML files, got ${itemHtmlFiles.length}`);

  for (const fileUrl of [new URL("public/gallery.html", root), ...itemHtmlFiles]) {
    const html = readFileSync(fileUrl, "utf8");
    const rel = fileUrl.pathname.split("/public/")[1];
    if (rel.startsWith("gallery/items/")) {
      assert.match(html, /<meta name="robots" content="noindex">/i, `${rel} missing noindex`);
    }
    assert.doesNotMatch(html, /go\.solstone\.app\/j#/, `${rel} has residual go.solstone.app/j# link`);

    const loads = [
      ...html.matchAll(/<(?:script|img|iframe|source|video|audio)\b[^>]*\bsrc="([^"]+)"/gi),
      ...html.matchAll(/<link\b[^>]*\bhref="([^"]+)"/gi),
    ]
      .filter((m) => (
        !/rel="canonical"/i.test(m[0]) &&
        !(/\brel="alternate"/i.test(m[0]) && /\bhreflang="[A-Za-z0-9-]+"/i.test(m[0]) && /\bhref="https:\/\/solstone\.app\//i.test(m[0]))
      ))
      .map((m) => m[1]);
    for (const url of loads) {
      assert.ok(!/^(https?:)?\/\//.test(url), `${rel} loads external asset ${url}`);
    }
  }
});
