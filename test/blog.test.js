import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import { PACKAGED_LOCALES, websiteTextFor } from "../i18n/website.mjs";
import { buildDist } from "../scripts/render-website.mjs";
import { runStamp, stampContent } from "../scripts/stamp-assets.mjs";

const root = new URL("../", import.meta.url);
const read = (path) => readFileSync(new URL(path, root), "utf8");

function sharedChromeTemplates() {
  const out = [];
  const walk = (relDir) => {
    for (const entry of readdirSync(new URL(relDir, root), { withFileTypes: true })) {
      const next = `${relDir}${entry.name}`;
      if (entry.isDirectory()) walk(`${next}/`);
      else if (entry.name.endsWith(".html")) {
        const html = read(next);
        if (html.includes('class="site-header"')) out.push(next);
      }
    }
  };
  walk("i18n/pages/");
  return out.sort();
}

test("all shared-chrome templates and releases.js link /blog/ in header nav, mobile menu, and footer", () => {
  const templates = sharedChromeTemplates();
  assert.ok(templates.length >= 23, `expected at least 23 shared-chrome templates, found ${templates.length}`);

  for (const path of [...templates, "releases.js"]) {
    const content = read(path);
    const navMatch = content.match(/<nav class="site-nav"[\s\S]*?<\/nav>/);
    const menuMatch = content.match(/<details class="site-menu">[\s\S]*?<\/details>/);
    const footerMatch = content.match(/<footer class="site-footer">[\s\S]*?<\/footer>/);
    assert.ok(navMatch && navMatch[0].includes('<a href="/blog/">[[i18n:site.chrome.blog]]</a>'), `${path}: .site-nav missing /blog/`);
    assert.ok(menuMatch && menuMatch[0].includes('<a href="/blog/">[[i18n:site.chrome.blog]]</a>'), `${path}: .site-menu missing /blog/`);
    assert.ok(footerMatch && footerMatch[0].includes('<a href="/blog/">[[i18n:site.chrome.blog]]</a>'), `${path}: .site-footer missing /blog/`);
  }
});

test("site.chrome.blog resolves across all packaged locales and stays unprefixed /blog/ in localized dist builds", async (t) => {
  for (const locale of PACKAGED_LOCALES) {
    const label = websiteTextFor(locale, "site.chrome.blog");
    assert.ok(label && label.trim().length > 0, `missing site.chrome.blog for ${locale}`);
  }

  const tmp = mkdtempSync(join(tmpdir(), "solstone-blog-i18n-dist-"));
  t.after(() => rmSync(tmp, { recursive: true, force: true }));
  await buildDist({ outDir: tmp, packaged: ["en-US", "de", "fr"] });

  const deHome = readFileSync(join(tmp, "de/index.html"), "utf8");
  assert.ok(deHome.includes(`<a href="/blog/">${websiteTextFor("de", "site.chrome.blog")}</a>`));
  assert.doesNotMatch(deHome, /href="\/de\/blog/);

  const frHome = readFileSync(join(tmp, "fr/index.html"), "utf8");
  assert.ok(frHome.includes(`<a href="/blog/">${websiteTextFor("fr", "site.chrome.blog")}</a>`));
  assert.doesNotMatch(frHome, /href="\/fr\/blog/);
});

test("llms.txt links https://solstone.app/blog/", () => {
  const llms = read("public/llms.txt");
  assert.match(llms, /\(https:\/\/solstone\.app\/blog\/\)/);
});

test("stamp-assets anchors to same-origin solstone.app, skips blog prose/post-list, stamps trailing scripts, and fails on stale chrome", (t) => {
  const fakeStamp = (rel) => {
    if (rel === "blog.css") return "aaaaaaaaaa";
    if (rel === "site.js") return "cccccccccc";
    return "bbbbbbbbbb";
  };

  const postFixture = [
    "<head>",
    '  <link rel="stylesheet" href="/static/blog.css">',
    '  <meta property="og:image" content="https://solstone.app/static/share-card.png">',
    '  <script type="application/ld+json">{"logo":{"url":"https://solpbc.org/static/pbc-wordmark-512.png"}}</script>',
    '  <link rel="help" href="https://trust.solstone.app/static/note.css">',
    "</head>",
    '<body><article class="blog-article"><p>Example path <code>/static/foo.png</code> and <img src="/static/foo.png"></p></article><script src="/static/site.js" defer></script></body>',
  ].join("\n");

  const stampedPost = stampContent(postFixture, { isBlog: true, stampFor: fakeStamp });
  assert.ok(stampedPost.includes('href="/static/blog.css?v=aaaaaaaaaa"'));
  assert.ok(stampedPost.includes('content="https://solstone.app/static/share-card.png?v=bbbbbbbbbb"'));
  assert.ok(stampedPost.includes('src="/static/site.js?v=cccccccccc"'), "trailing script after </article> must be stamped");
  assert.ok(stampedPost.includes('"https://solpbc.org/static/pbc-wordmark-512.png"'), "foreign solpbc.org /static/ URL must remain untouched");
  assert.ok(stampedPost.includes('href="https://trust.solstone.app/static/note.css"'), "foreign trust.solstone.app /static/ URL must remain untouched");
  assert.ok(stampedPost.includes('<code>/static/foo.png</code>'), "article prose /static/ must remain untouched");
  assert.ok(stampedPost.includes('<img src="/static/foo.png">'), "article body /static/ must remain untouched");

  const indexFixture = [
    '<head><link rel="stylesheet" href="/static/blog.css"></head>',
    '<body><ul class="post-list"><li class="post-item"><p>Mentions /static/example.png</p></li></ul><script src="/static/site.js" defer></script></body>',
  ].join("\n");
  const stampedIndex = stampContent(indexFixture, { isBlog: true, stampFor: fakeStamp });
  assert.ok(stampedIndex.includes('href="/static/blog.css?v=aaaaaaaaaa"'));
  assert.ok(stampedIndex.includes('src="/static/site.js?v=cccccccccc"'), "trailing script after </ul> must be stamped");
  assert.ok(stampedIndex.includes("Mentions /static/example.png</p>"));

  // End-to-end check on a temporary repo fixture with runStamp covering both blog index and post
  const repo = mkdtempSync(join(tmpdir(), "solstone-stamp-fixture-"));
  t.after(() => rmSync(repo, { recursive: true, force: true }));
  mkdirSync(join(repo, "i18n/pages/brand"), { recursive: true });
  mkdirSync(join(repo, "i18n/pages/features"), { recursive: true });
  mkdirSync(join(repo, "public/static"), { recursive: true });
  mkdirSync(join(repo, "public/blog/demo"), { recursive: true });
  writeFileSync(join(repo, "releases.js"), "// empty\n");
  writeFileSync(join(repo, "public/static/blog.css"), "body{}\n");
  writeFileSync(join(repo, "public/static/site.js"), "// js\n");
  writeFileSync(
    join(repo, "public/blog/index.html"),
    '<head><link rel="stylesheet" href="/static/blog.css"></head><body><ul class="post-list"><li>/static/unreferenced.png</li></ul><script src="/static/site.js"></script></body>',
  );
  writeFileSync(
    join(repo, "public/blog/demo/index.html"),
    '<head><link rel="stylesheet" href="/static/blog.css"></head><body><article class="blog-article"><p>/static/unreferenced.png</p></article><script src="/static/site.js"></script></body>',
  );

  // Unstamped chrome fails --check on both blog index and post
  assert.deepEqual(runStamp({ repoRoot: repo, check: true }).stale, [
    "public/blog/index.html",
    "public/blog/demo/index.html",
  ]);
  // Stamping fixes both and leaves prose/post-list untouched
  assert.deepEqual(runStamp({ repoRoot: repo, check: false }).stale, [
    "public/blog/index.html",
    "public/blog/demo/index.html",
  ]);
  assert.deepEqual(runStamp({ repoRoot: repo, check: true }).stale, []);

  const writtenIndex = readFileSync(join(repo, "public/blog/index.html"), "utf8");
  assert.ok(writtenIndex.includes("<li>/static/unreferenced.png</li>"));
  assert.match(writtenIndex, /\/static\/blog\.css\?v=[0-9a-f]{10}/);
  assert.match(writtenIndex, /\/static\/site\.js\?v=[0-9a-f]{10}/);

  const writtenPost = readFileSync(join(repo, "public/blog/demo/index.html"), "utf8");
  assert.ok(writtenPost.includes("<p>/static/unreferenced.png</p>"));
  assert.match(writtenPost, /\/static\/blog\.css\?v=[0-9a-f]{10}/);
  assert.match(writtenPost, /\/static\/site\.js\?v=[0-9a-f]{10}/);

  // Corrupting a trailing chrome stamp triggers stale detection again
  writeFileSync(
    join(repo, "public/blog/demo/index.html"),
    writtenPost.replace(/site\.js\?v=[0-9a-f]{10}/, "site.js?v=0000000000"),
  );
  assert.deepEqual(runStamp({ repoRoot: repo, check: true }).stale, ["public/blog/demo/index.html"]);
});

function blogHtmlFiles() {
  const out = [];
  const walk = (relDir) => {
    for (const entry of readdirSync(new URL(relDir, root), { withFileTypes: true })) {
      const next = `${relDir}${entry.name}`;
      if (entry.isDirectory()) walk(`${next}/`);
      else if (entry.name.endsWith(".html")) out.push(next);
    }
  };
  walk("public/blog/");
  return out.sort();
}

test("published public/blog HTML pages load assets strictly from https://solstone.app or relative same-origin paths", () => {
  const files = blogHtmlFiles();
  assert.ok(files.length >= 2, `expected at least 2 blog HTML files, found ${files.length}`);

  for (const path of files) {
    const html = read(path);
    const loads = [
      ...html.matchAll(/<(?:script|img|iframe|source|video|audio)\b[^>]*\bsrc="([^"]+)"/g),
      ...html.matchAll(/<link\b[^>]*\bhref="([^"]+)"/g),
      ...html.matchAll(/url\(\s*['"]?([^'")]+)/g),
    ]
      .filter((m) => !/rel="(?:canonical|site\.standard\.(?:publication|document))"/.test(m[0]))
      .map((m) => m[1]);

    for (const raw of loads) {
      assert.ok(!raw.startsWith("//"), `${path} loads protocol-relative URL ${raw}`);
      if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(raw)) {
        const parsed = new URL(raw);
        assert.equal(parsed.origin, "https://solstone.app", `${path} loads off-origin asset ${raw}`);
      }
    }
  }
});
