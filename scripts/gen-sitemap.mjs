#!/usr/bin/env node
// Regenerate public/sitemap.xml with <lastmod> derived from each page's real
// last-modified date — the date of the last git commit that touched the page's
// source file (plus the locale's translation catalog for prefixed URLs).
// Run via `make sitemap`; `make deploy` runs it first.
//
// Ordering note: run AFTER committing page changes so the committed date is
// fresh. As a safety net, a file with uncommitted edits falls back to today's
// local date (matching git's local-date semantics) so a pre-commit run never
// emits a stale date.
//
// Dynamic /releases* pages are generated from upstream release data; their
// lastmod tracks the releases.js template's last change (the only static
// signal available without a network fetch).

import { execSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { orderedLocales, PACKAGED_LOCALES, SOURCE_LOCALE, websiteLocaleSlug } from "../i18n/website.mjs";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");

// sitemap URL path → source file whose last-modified date drives <lastmod>
export const PAGES = [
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
  ["/releases/browser", "releases.js"],
  ["/releases/garmin", "releases.js"],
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
export const GLOBAL_LASTMOD_FILES = [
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

const lastmodCache = new Map();
function lastmod(file) {
  if (lastmodCache.has(file)) return lastmodCache.get(file);
  const dirty = git(`status --porcelain -- "${file}"`);
  const value = dirty ? todayLocal() : (git(`log -1 --format=%cs -- "${file}"`) || todayLocal());
  lastmodCache.set(file, value);
  return value;
}

// The catalog compiler merges every .ftl in a locale's folder, whatever each
// file is called, so find the ones that hold website text by their message ids.
// A locale's portal text (account.*) does not change a website page's date.
export function siteTranslationFiles(locale, rootDir = repoRoot) {
  const dir = `i18n/catalog/translations/${locale}`;
  if (!existsSync(resolve(rootDir, dir))) return [];
  return readdirSync(resolve(rootDir, dir))
    .filter((name) => name.endsWith(".ftl"))
    .sort()
    .map((name) => `${dir}/${name}`)
    .filter((file) => /^site\./m.test(readFileSync(resolve(rootDir, file), "utf8")));
}

export function readBlogPosts(rootDir = repoRoot) {
  const manifest = resolve(rootDir, "public/blog/posts.json");
  if (!existsSync(manifest)) return [];
  const raw = JSON.parse(readFileSync(manifest, "utf8"));
  if (!Array.isArray(raw)) {
    throw new Error(`Invalid blog manifest (expected array): ${manifest}`);
  }
  return raw;
}

export function buildSitemap({
  packaged = PACKAGED_LOCALES,
  lastmodFor = lastmod,
  checkExists = (rel) => existsSync(resolve(repoRoot, rel)),
  blogIndexExists = undefined,
  blogPosts = undefined,
} = {}) {
  const newest = (files) => files.map(lastmodFor).sort().at(-1);
  const entries = [];

  for (const [path, file] of PAGES) {
    const loc = path === "/" ? `${BASE}/` : `${BASE}${path}`;
    entries.push({ path, file, loc, lastmod: newest([file, ...GLOBAL_LASTMOD_FILES]) });
  }

  // English-only blog routes (/blog/ and every listed post from public/blog/posts.json).
  const hasBlogIndex =
    blogIndexExists !== undefined ? Boolean(blogIndexExists) : checkExists("public/blog/index.html");
  if (hasBlogIndex) {
    entries.push({
      path: "/blog/",
      file: "public/blog/index.html",
      loc: `${BASE}/blog/`,
      lastmod: newest(["public/blog/index.html", ...GLOBAL_LASTMOD_FILES]),
    });
  }

  const posts = blogPosts !== undefined ? blogPosts : readBlogPosts(repoRoot);
  for (const post of posts) {
    if (post.unlisted) continue;
    const postFile = `public/blog/${post.slug}/index.html`;
    if (!checkExists(postFile)) {
      throw new Error(`Missing blog post HTML for sitemap slug ${post.slug}: ${postFile}`);
    }
    entries.push({
      path: `/blog/${post.slug}/`,
      file: postFile,
      loc: `${BASE}/blog/${post.slug}/`,
      lastmod: newest([postFile, ...GLOBAL_LASTMOD_FILES]),
    });
  }

  // Emit non-English prefixed URLs (excluding /en/* and unlocalized /tech and /blog/*).
  for (const locale of orderedLocales(packaged)) {
    if (locale === SOURCE_LOCALE) continue;
    const translationFiles = siteTranslationFiles(locale);
    if (translationFiles.length === 0) {
      throw new Error(
        `Missing translation catalog for sitemap locale ${locale}: no site.* messages under i18n/catalog/translations/${locale}/`,
      );
    }
    const slug = websiteLocaleSlug(locale);
    for (const [path, file] of PAGES) {
      if (path === "/tech") continue;
      const prefixedPath = path === "/" ? `/${slug}/` : `/${slug}${path}`;
      entries.push({
        path: prefixedPath,
        file,
        loc: `${BASE}${prefixedPath}`,
        lastmod: newest([file, ...translationFiles, ...GLOBAL_LASTMOD_FILES]),
      });
    }
  }

  const urls = entries
    .map((entry) => `  <url>\n    <loc>${entry.loc}</loc>\n    <lastmod>${entry.lastmod}</lastmod>\n  </url>`)
    .join("\n");

  const xml = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${urls}
</urlset>
`;
  return { xml, entries };
}

const isMain = process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const { xml, entries } = buildSitemap();
  const out = resolve(repoRoot, "public/sitemap.xml");
  writeFileSync(out, xml);
  console.log(`wrote ${out} (${entries.length} urls)`);
  for (const entry of entries) {
    console.log(`  ${entry.path.padEnd(28)} ← ${entry.file.padEnd(28)} ${entry.lastmod}`);
  }
}
