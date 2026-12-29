#!/usr/bin/env node
// Stamp every same-origin /static/ reference in the site's pages with its
// file's content hash (`/static/site.css?v=<hash>`), so /static/* can be
// cached as immutable and a changed file still reaches every visitor on the
// next page load.
//
//   node scripts/stamp-assets.mjs           rewrite the stamps in place
//   node scripts/stamp-assets.mjs --check   exit 1 if any stamp is missing or stale
//
// `make stamp` rewrites; `make deploy` runs the check first, so a deploy can't
// ship a page that points at an old copy. Commit the stamped pages like the
// regenerated sitemap. The fonts a stylesheet loads by relative url() are
// stamped the same way, so a page's font preload and its stylesheet ask for one
// file, and a changed font reaches a visitor who has the old one cached.

import { createHash } from "node:crypto";
import { existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");

// Anchor to same-origin solstone.app references only (relative `/static/...`
// preceded by start-of-string or an attribute/CSS/delimiter boundary, or
// explicit `https://solstone.app/static/...`). Foreign origins such as
// `https://solpbc.org/static/...` or `https://trust.solstone.app/static/...`
// are never matched.
export const REF =
  /(^|["'(=\s,])(https:\/\/solstone\.app)?\/static\/([A-Za-z0-9._/-]+\.(?:css|js|webp|svg|png|woff2|mp3))(?:\?v=[0-9a-f]*)?/g;

const FONT_REF = /url\('([A-Za-z0-9._-]+\.woff2)(?:\?v=[0-9a-f]*)?'\)/g;

function excludedBlogSpans(html) {
  const spans = [];
  const regions = [
    { open: /<article(?:\s[^>]*)?>/i, close: "</article>" },
    { open: /<ul\s+class="post-list">/i, close: "</ul>" },
  ];
  const lower = html.toLowerCase();
  for (const { open, close } of regions) {
    const match = open.exec(html);
    if (!match) continue;
    const endIdx = lower.lastIndexOf(close);
    if (endIdx === -1 || endIdx < match.index) continue;
    spans.push([match.index, endIdx + close.length]);
  }
  spans.sort((a, b) => a[0] - b[0]);
  // Merge overlapping spans if any.
  const merged = [];
  for (const span of spans) {
    if (!merged.length || span[0] > merged[merged.length - 1][1]) {
      merged.push(span);
    } else if (span[1] > merged[merged.length - 1][1]) {
      merged[merged.length - 1][1] = span[1];
    }
  }
  return merged;
}

export function stampContent(content, { isBlog = false, stampFor }) {
  const replaceChunk = (chunk) =>
    chunk
      .replace(REF, (_, lead, origin, path) => `${lead}${origin ?? ""}/static/${path}?v=${stampFor(path)}`)
      .replace(FONT_REF, (_, path) => `url('${path}?v=${stampFor(path)}')`);

  if (!isBlog) return replaceChunk(content);

  const spans = excludedBlogSpans(content);
  if (!spans.length) return replaceChunk(content);

  let out = "";
  let cursor = 0;
  for (const [start, end] of spans) {
    out += replaceChunk(content.slice(cursor, start));
    out += content.slice(start, end);
    cursor = end;
  }
  out += replaceChunk(content.slice(cursor));
  return out;
}

export function listSourceFiles(repoRoot = root) {
  const files = [
    // First, so the pages are stamped with the stylesheets' final content.
    ...readdirSync(resolve(repoRoot, "public/static"))
      .filter((f) => f.endsWith(".css"))
      .map((f) => ({ path: `public/static/${f}`, isBlog: false })),
    ...readdirSync(resolve(repoRoot, "i18n/pages"))
      .filter((f) => f.endsWith(".html"))
      .map((f) => ({ path: `i18n/pages/${f}`, isBlog: false })),
    ...readdirSync(resolve(repoRoot, "i18n/pages/brand"))
      .filter((f) => f.endsWith(".html"))
      .map((f) => ({ path: `i18n/pages/brand/${f}`, isBlog: false })),
    ...readdirSync(resolve(repoRoot, "i18n/pages/features"))
      .filter((f) => f.endsWith(".html"))
      .map((f) => ({ path: `i18n/pages/features/${f}`, isBlog: false })),
    { path: "releases.js", isBlog: false },
  ];

  const blogDir = resolve(repoRoot, "public/blog");
  if (existsSync(blogDir)) {
    if (existsSync(resolve(blogDir, "index.html"))) {
      files.push({ path: "public/blog/index.html", isBlog: true });
    }
    for (const entry of readdirSync(blogDir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      if (!entry.isDirectory()) continue;
      const postHtml = resolve(blogDir, entry.name, "index.html");
      if (existsSync(postHtml)) {
        files.push({ path: `public/blog/${entry.name}/index.html`, isBlog: true });
      }
    }
  }
  return files;
}

export function runStamp({ repoRoot = root, check = false } = {}) {
  const hashes = new Map();
  function stampFor(path) {
    if (!hashes.has(path)) {
      const bytes = readFileSync(resolve(repoRoot, "public/static", path));
      hashes.set(path, createHash("sha256").update(bytes).digest("hex").slice(0, 10));
    }
    return hashes.get(path);
  }

  const stale = [];
  for (const { path: file, isBlog } of listSourceFiles(repoRoot)) {
    const abs = resolve(repoRoot, file);
    const before = readFileSync(abs, "utf8");
    const after = stampContent(before, { isBlog, stampFor });
    if (after === before) continue;
    stale.push(file);
    if (!check) writeFileSync(abs, after);
  }
  return { stale };
}

const isMain = process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const check = process.argv.includes("--check");
  const { stale } = runStamp({ check });
  if (check && stale.length) {
    console.error(`asset stamps are stale in: ${stale.join(", ")}\nrun \`make stamp\` and commit the result.`);
    process.exit(1);
  }
  console.log(check ? "asset stamps are current" : `stamped ${stale.length} file(s)`);
}
