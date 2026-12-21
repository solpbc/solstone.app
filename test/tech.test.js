import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import vm from "node:vm";

const root = new URL("../", import.meta.url);
const read = (p) => readFileSync(new URL(p, root), "utf8");

const page = read("public/tech.html");

function externalAssetLoads(html) {
  const found = [];
  for (const m of html.matchAll(/<(?:script|img|audio|source|iframe)\b[^>]*\bsrc="([^"]+)"/g)) {
    if (/^https?:\/\//i.test(m[1])) found.push(m[1]);
  }
  for (const m of html.matchAll(/<link\b[^>]*\brel="(?:stylesheet|preload|modulepreload)"[^>]*\bhref="([^"]+)"/g)) {
    if (/^https?:\/\//i.test(m[1])) found.push(m[1]);
  }
  return found;
}

test("/tech is in the sitemap, llms.txt, header nav, and site footer", () => {
  const sitemap = read("scripts/gen-sitemap.mjs");
  assert.match(sitemap, /\["\/tech", "public\/tech\.html"\]/);
  assert.match(read("public/sitemap.xml"), /<loc>https:\/\/solstone\.app\/tech<\/loc>/);
  assert.match(read("public/llms.txt"), /\(https:\/\/solstone\.app\/tech\)/);
  for (const path of ["public/index.html", "public/download.html", "public/features.html", "public/brand.html", "releases.js"]) {
    const html = read(path);
    const header = html.split('<header class="site-header">')[1]?.split("</header>")[0];
    const footer = html.split('<footer class="site-footer">')[1];
    assert.ok(header, path);
    assert.ok(footer, path);
    assert.match(header, /href="\/tech"/, path);
    assert.match(footer, /href="\/tech"/, path);
  }
});

test("/tech loads nothing from another origin and stamps all /static/ references", () => {
  assert.deepEqual(externalAssetLoads(page), []);
  assert.doesNotMatch(page, /\[\[i18n:/);
  assert.doesNotMatch(page, /\{\{[A-Z0-9_]+\}\}/);
  const refs = [...page.matchAll(/\/static\/([A-Za-z0-9._/-]+\.(?:css|js|webp|svg|png|woff2|mp3))(\?v=[0-9a-f]{10})?/g)];
  assert.ok(refs.length >= 12, "expected stamped static assets on /tech");
  for (const [, rel, stamp] of refs) {
    assert.ok(existsSync(new URL(`public/static/${rel}`, root)), `missing public/static/${rel}`);
    assert.ok(stamp, `unstamped static asset /static/${rel}`);
  }
});

test("/static/tech/tech-data.js evaluates cleanly with real Cargo.lock, talk-0840, and screencast data", () => {
  const sandbox = { window: {} };
  vm.runInNewContext(read("public/static/tech/tech-data.js"), sandbox);
  const d = sandbox.window.TECH_DATA;
  assert.ok(d, "window.TECH_DATA missing");
  assert.ok(d.graphNodes.length >= 8, "expected graph nodes");
  assert.ok(typeof d.cargoLockRaw === "string" && d.cargoLockCount >= 500, "expected Cargo.lock package list");
  assert.equal(d.cargoLockRaw.split("\n").length, d.cargoLockCount, "cargoLockCount matches line count");
  assert.ok(d.talk0840 && d.talk0840.buckets.length > 0 && d.talk0840.turns.length > 0, "expected real talk-0840 data");
  assert.ok(d.screencast && d.screencast.stills.length > 0 && d.screencast.acts.length > 0, "expected real screencast data");
  const expectedBytes = `${Buffer.byteLength(d.segmentPayload, "utf8").toLocaleString("en-US")} B`;
  const byteSpan = page.match(/<span id="b1-byte-len">([^<]+)<\/span>/);
  assert.ok(byteSpan, "missing #b1-byte-len span");
  assert.equal(byteSpan[1], expectedBytes);
});
