#!/usr/bin/env node
// Regenerate public/sitemap.xml with <lastmod> derived from each page's real
// last-modified date — the date of the last git commit that touched the page's
// source file. This makes the sitemap drift-proof: the lastmod can never again
// be frozen while the page content moves underneath it (the 2026-04-07 stale
// homepage snippet bug). Run via `make sitemap`; `make deploy` runs it first.
//
// Ordering note: run AFTER committing page changes so the committed date is
// fresh. As a safety net, a file with uncommitted edits falls back to today's
// local date (matching git's local-date semantics) so a pre-commit run never
// emits a stale date.
//
// Dynamic /releases* pages are generated from upstream release data; their
// lastmod tracks the releases.js template's last change (the only static
// signal available without a network fetch). Documented in the site runbook.

import { execSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");

// sitemap URL path → source file whose last-modified date drives <lastmod>
const PAGES = [
  ["/", "public/index.html"],
  ["/install", "public/install.html"],
  ["/download", "public/download.html"],
  ["/download/mac", "public/download-mac.html"],
  ["/download/journal/windows", "public/download-journal-windows.html"],
  ["/download/android", "public/download-android.html"],
  ["/mobile", "public/mobile.html"],
  ["/integrate", "public/integrate.html"],
  ["/gallery", "public/gallery.html"],
  ["/features", "public/features.html"],
  ["/features/evidence", "public/features/evidence.html"],
  ["/features/custody", "public/features/custody.html"],
  ["/features/devices", "public/features/devices.html"],
  ["/tech", "public/tech.html"],
  ["/brand", "public/brand.html"],
  ["/brand/logo", "public/brand/logo.html"],
  ["/brand/dayground", "public/brand/dayground.html"],
  ["/brand/system", "public/brand/system.html"],
  ["/brand/stickers", "public/brand/stickers.html"],
  ["/releases", "releases.js"],
  ["/releases/macos", "releases.js"],
  ["/releases/journal-macos", "releases.js"],
  ["/releases/windows", "releases.js"],
  ["/releases/linux", "releases.js"],
  ["/releases/android", "releases.js"],
  ["/releases/wear", "releases.js"],
  ["/releases/ios", "releases.js"],
];

// The single-app download pages (/download/macos, /download/journal,
// /download/windows) are deliberately absent: they are share targets for one
// binary, and /download and /download/mac are the pages a search should land
// on. /download/journal/windows is listed: it is the windows journal's own
// page, the one place its setup is described.
//
// The icons are part of every page's crawl-facing presentation, so an icon
// change bumps every page's lastmod (the site runbook's rule). Stylesheets and
// the header mark are not: a page's lastmod is its own content's date.
const GLOBAL_LASTMOD_FILES = [
  "public/favicon.ico",
  "public/apple-touch-icon.png",
];

const BASE = "https://solstone.app";

function git(cmd) {
  return execSync(`git ${cmd}`, { cwd: repoRoot, encoding: "utf8" }).trim();
}

function todayLocal() {
  // en-CA renders YYYY-MM-DD; local tz matches git's `%cs` (committer local date)
  return new Date().toLocaleDateString("en-CA");
}

function lastmod(file) {
  const dirty = git(`status --porcelain -- "${file}"`);
  if (dirty) return todayLocal();
  const committed = git(`log -1 --format=%cs -- "${file}"`);
  return committed || todayLocal();
}

function newestLastmod(files) {
  return files.map(lastmod).sort().at(-1);
}

const urls = PAGES.map(([path, file]) => {
  const loc = path === "/" ? `${BASE}/` : `${BASE}${path}`;
  return `  <url>\n    <loc>${loc}</loc>\n    <lastmod>${newestLastmod([file, ...GLOBAL_LASTMOD_FILES])}</lastmod>\n  </url>`;
}).join("\n");

const xml = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${urls}
</urlset>
`;

const out = resolve(repoRoot, "public/sitemap.xml");
writeFileSync(out, xml);
console.log(`wrote ${out}`);
for (const [path, file] of PAGES) {
  console.log(`  ${path.padEnd(16)} ← ${file.padEnd(20)} ${newestLastmod([file, ...GLOBAL_LASTMOD_FILES])}`);
}
