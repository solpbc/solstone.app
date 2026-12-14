import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { STANDARD_PUBLICATION_URI, renderReleasesPage } from "../releases.js";
import { buildDist } from "../scripts/render-website.mjs";

const root = new URL("../", import.meta.url);
const read = (path) => readFileSync(new URL(path, root), "utf8");

function headersBlock(headersText, route) {
  return headersText
    .split(/\r?\n\s*\r?\n/)
    .find((section) => section.startsWith(`${route}\n`) || section.startsWith(`${route}\r\n`));
}

function headerValue(block, name) {
  const lower = `${name.toLowerCase()}:`;
  const line = block.split(/\r?\n/).find((row) => row.trim().toLowerCase().startsWith(lower));
  return line ? line.trim().slice(lower.length).trim() : null;
}

test("standard.site well-known publication file matches releases.js, headers, static bypass, and buildDist", async (t) => {
  const wellKnownPath = "/.well-known/site.standard.publication/releases";
  const body = read("public/.well-known/site.standard.publication/releases").trim();
  assert.match(
    body,
    /^at:\/\/did:plc:3xjxhc4iwdtw6mulvb35kfl3\/site\.standard\.publication\/[2-7a-z]{13}$/,
  );
  assert.equal(body, STANDARD_PUBLICATION_URI);

  const html = renderReleasesPage([]);
  assert.ok(
    html.includes(`<link rel="site.standard.publication" href="${body}">`),
    "releases.js head must carry matching site.standard.publication link",
  );

  const headers = read("public/_headers");
  const block = headersBlock(headers, wellKnownPath);
  assert.ok(block, `public/_headers must configure ${wellKnownPath}`);
  assert.equal(headerValue(block, "Content-Type"), "text/plain; charset=utf-8");
  assert.equal(headerValue(block, "Access-Control-Allow-Origin"), "*");
  assert.equal(headerValue(block, "Cache-Control"), "public, max-age=300");

  const toml = read("wrangler.toml");
  const match = toml.match(/run_worker_first = \[([\s\S]*?)\]/);
  assert.ok(match, "run_worker_first block exists");
  const rules = [...match[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]);
  // Cloudflare Assets glob semantics: '*' crosses '/'.
  const regexes = rules.map(
    (r) => new RegExp("^" + r.replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*") + "$"),
  );
  assert.equal(
    regexes.some((re) => re.test(wellKnownPath)),
    false,
    `run_worker_first must not intercept ${wellKnownPath}`,
  );

  const tmp = mkdtempSync(join(tmpdir(), "solstone-standard-dist-"));
  t.after(() => rmSync(tmp, { recursive: true, force: true }));
  await buildDist({ outDir: tmp });
  const distFile = join(tmp, ".well-known/site.standard.publication/releases");
  assert.ok(existsSync(distFile), "buildDist must preserve .well-known/site.standard.publication/releases");
  assert.equal(readFileSync(distFile, "utf8").trim(), body);
});

test("standard.site well-known blog publication file matches headers, static bypass, and buildDist", async (t) => {
  const wellKnownPath = "/.well-known/site.standard.publication/blog";
  const body = read("public/.well-known/site.standard.publication/blog").trim();
  assert.match(
    body,
    /^at:\/\/did:plc:3xjxhc4iwdtw6mulvb35kfl3\/site\.standard\.publication\/[2-7a-z]{13}$/,
  );
  assert.notEqual(body, STANDARD_PUBLICATION_URI, "blog publication must be distinct from releases publication");

  const headers = read("public/_headers");
  const block = headersBlock(headers, wellKnownPath);
  assert.ok(block, `public/_headers must configure ${wellKnownPath}`);
  assert.equal(headerValue(block, "Content-Type"), "text/plain; charset=utf-8");
  assert.equal(headerValue(block, "Access-Control-Allow-Origin"), "*");
  assert.equal(headerValue(block, "Cache-Control"), "public, max-age=300");

  const toml = read("wrangler.toml");
  const match = toml.match(/run_worker_first = \[([\s\S]*?)\]/);
  assert.ok(match, "run_worker_first block exists");
  const rules = [...match[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]);
  const regexes = rules.map(
    (r) => new RegExp("^" + r.replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*") + "$"),
  );
  assert.equal(
    regexes.some((re) => re.test(wellKnownPath)),
    false,
    `run_worker_first must not intercept ${wellKnownPath}`,
  );

  const tmp = mkdtempSync(join(tmpdir(), "solstone-standard-blog-dist-"));
  t.after(() => rmSync(tmp, { recursive: true, force: true }));
  await buildDist({ outDir: tmp });
  const distFile = join(tmp, ".well-known/site.standard.publication/blog");
  assert.ok(existsSync(distFile), "buildDist must preserve .well-known/site.standard.publication/blog");
  assert.equal(readFileSync(distFile, "utf8").trim(), body);

  const blogIndex = read("public/blog/index.html");
  assert.ok(
    blogIndex.includes(`<link rel="site.standard.publication" href="${body}">`),
    "public/blog/index.html must carry matching site.standard.publication link",
  );
});
