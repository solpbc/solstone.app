// /gallery: unlinked launch invariants, zero third-party asset loads, all 23 keepers resolve cleanly.
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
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

test("/gallery stays unlinked: noindex, no canonical, no inbound link, no sitemap, llms.txt or robots.txt entry", () => {
  assert.match(page, /<meta name="robots" content="noindex">/);
  assert.doesNotMatch(page, /rel="canonical"/);
  assert.match(read("public/_headers"), /\/gallery\/\*\n\s+X-Robots-Tag: noindex/);

  const files = [
    ...readdirSync(new URL("public/", root))
      .filter((f) => /\.(html|md|txt|xml)$/.test(f) && f !== "gallery.html")
      .map((f) => `public/${f}`),
    ...readdirSync(new URL("public/brand/", root))
      .filter((f) => /\.(html|md)$/.test(f))
      .map((f) => `public/brand/${f}`),
    ...readdirSync(new URL("public/features/", root))
      .filter((f) => /\.(html|md)$/.test(f))
      .map((f) => `public/features/${f}`),
    "releases.js",
    "worker.js",
    "scripts/gen-sitemap.mjs",
  ];
  for (const p of files) {
    assert.doesNotMatch(read(p), /\/gallery\b/, `${p} mentions /gallery`);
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

test("/gallery and every hosted gallery HTML item load nothing from another origin and carry noindex with zero sealed j# links", () => {
  const htmlFiles = [
    new URL("public/gallery.html", root),
    ...walkFiles(new URL("public/gallery/items/", root)).filter((u) => u.pathname.endsWith(".html")),
  ];
  assert.ok(htmlFiles.length >= 30, `expected >=30 HTML files, got ${htmlFiles.length}`);

  for (const fileUrl of htmlFiles) {
    const html = readFileSync(fileUrl, "utf8");
    const rel = fileUrl.pathname.split("/public/")[1];
    assert.match(html, /<meta name="robots" content="noindex">/i, `${rel} missing noindex`);
    assert.doesNotMatch(html, /go\.solstone\.app\/j#/, `${rel} has residual go.solstone.app/j# link`);

    const loads = [
      ...html.matchAll(/<(?:script|img|iframe|source|video|audio)\b[^>]*\bsrc="([^"]+)"/gi),
      ...html.matchAll(/<link\b[^>]*\bhref="([^"]+)"/gi),
    ]
      .filter((m) => !/rel="canonical"/i.test(m[0]))
      .map((m) => m[1]);
    for (const url of loads) {
      assert.ok(!/^(https?:)?\/\//.test(url), `${rel} loads external asset ${url}`);
    }
  }
});
