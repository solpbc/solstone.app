import assert from "node:assert/strict";
import test from "node:test";

import {
  RELEASE_PAGE_CONFIGS,
  STANDARD_PUBLICATION_URI,
  formatReleaseDate,
  parseAppcastItems,
  parseChangelogItems,
  parseWinFeedItems,
  renderNotesMarkdown,
  renderReleasesPage,
} from "../releases.js";

test("parseAppcastItems extracts item fields in document order and ignores channel fields", () => {
  const xml = `<rss>
    <channel>
      <title>solstone</title>
      <description>solstone observer updates</description>
      <item>
        <title>Solstone 1.3.4</title>
        <sparkle:shortVersionString>1.3.4</sparkle:shortVersionString>
        <pubDate>Thu, 28 May 2026 05:42:58 GMT</pubDate>
        <description sparkle:format="markdown">### Added
- one</description>
      </item>
      <item>
        <title>Solstone 1.3.3</title>
        <sparkle:shortVersionString>1.3.3</sparkle:shortVersionString>
        <pubDate>Fri, 22 May 2026 14:40:31 GMT</pubDate>
        <description>### Fixed
- two</description>
      </item>
    </channel>
  </rss>`;

  assert.deepEqual(parseAppcastItems(xml), [
    {
      version: "1.3.4",
      pubDate: "Thu, 28 May 2026 05:42:58 GMT",
      description: "### Added\n- one",
    },
    {
      version: "1.3.3",
      pubDate: "Fri, 22 May 2026 14:40:31 GMT",
      description: "### Fixed\n- two",
    },
  ]);
  assert.deepEqual(parseAppcastItems("<rss><channel><description>channel only</description></channel></rss>"), []);
});

test("parseAppcastItems omits malformed items and keeps missing pubDate as null", () => {
  const mixed = `<rss><channel>
    <item>
      <description>missing version</description>
    </item>
    <item>
      <sparkle:shortVersionString>1.2.0</sparkle:shortVersionString>
    </item>
    <item>
      <sparkle:shortVersionString>1.2.1</sparkle:shortVersionString>
      <pubDate>Mon, 05 May 2026 15:39:42 GMT</pubDate>
      <description>valid notes</description>
    </item>
  </channel></rss>`;

  assert.deepEqual(parseAppcastItems(mixed), [
    {
      version: "1.2.1",
      pubDate: "Mon, 05 May 2026 15:39:42 GMT",
      description: "valid notes",
    },
  ]);

  const malformedOnly = `<rss><channel><item><description>no version</description></item></channel></rss>`;
  assert.deepEqual(parseAppcastItems(malformedOnly), []);

  const missingDate = `<rss><channel><item>
    <sparkle:shortVersionString>1.2.2</sparkle:shortVersionString>
    <description>no date</description>
  </item></channel></rss>`;
  assert.deepEqual(parseAppcastItems(missingDate), [
    { version: "1.2.2", pubDate: null, description: "no date" },
  ]);
});

test("formatReleaseDate formats RFC-822 dates with GMT calendar components", () => {
  assert.equal(formatReleaseDate("Thu, 28 May 2026 05:42:58 GMT"), "may 28, 2026");
  assert.equal(formatReleaseDate("Mon, 05 May 2026 15:39:42 GMT"), "may 5, 2026");
  assert.equal(formatReleaseDate("Fri, 22 May 2026 14:40:31 GMT"), "may 22, 2026");
  assert.equal(formatReleaseDate("Sun, 31 May 2026 23:30:00 GMT"), "may 31, 2026");
  assert.equal(formatReleaseDate("2026-06-01T05:56:31Z"), "june 1, 2026");
  assert.equal(formatReleaseDate(undefined), null);
  assert.equal(formatReleaseDate("garbage"), null);
});

test("formatReleaseDate formats Burmese dates with UTC calendar components", () => {
  assert.equal(formatReleaseDate("Mon, 07 Dec 2026 12:00:00 +0000", "my"), "2026 ခုနှစ် ဒီဇင်ဘာ 7 ရက်");
  assert.equal(formatReleaseDate("2026-12-07", "my"), "2026 ခုနှစ် ဒီဇင်ဘာ 7 ရက်");
  assert.equal(formatReleaseDate("2027-01-01T00:05:00Z", "my"), "2027 ခုနှစ် ဇန်နဝါရီ 1 ရက်");
  assert.equal(formatReleaseDate(undefined, "my"), null);
  assert.equal(formatReleaseDate("garbage", "my"), null);
});

test("formatReleaseDate writes Marathi dates with 0-9, as the messages do", () => {
  assert.equal(formatReleaseDate("Mon, 07 Dec 2026 12:00:00 +0000", "mr"), "7 डिसेंबर, 2026");
  assert.equal(formatReleaseDate("Mon, 07 Dec 2026 12:00:00 +0000", "hi"), "7 दिसंबर 2026");
});

test("parseChangelogItems handles every real solstone heading format and never bleeds unrecognized headings", () => {
  const changelog = `# Changelog

## [Unreleased]

- must not render

## Unreleased

- also must not render

## [2.0.33 (189)] - 2026-12-13

### Fixed
- iphone fix

## [0.5.11] (2026-12-13)

- browser fix

## [0.2.0] (2026-10-11, Chrome Web Store)

- store launch

## 0.2.0 (2026-07-30)

- early release

## [0.4.0] — 2026-05-26

- em dash bracketed

## 0.0.11 — 2026-07-01

- em dash bare

## 0.0.7 — 2026-06-30 (prototype, dogfooded)

- prototype note

## [1.2] - 2026-12-09

- garmin two-part

## Notes

- unrecognized heading must not bleed into 1.2
`;

  const items = parseChangelogItems(changelog);
  assert.deepEqual(
    items.map(({ version, pubDate }) => ({ version, pubDate })),
    [
      { version: "2.0.33-189", pubDate: "2026-12-13" },
      { version: "0.5.11", pubDate: "2026-12-13" },
      { version: "0.2.0", pubDate: "2026-10-11" },
      { version: "0.2.0", pubDate: "2026-07-30" },
      { version: "0.4.0", pubDate: "2026-05-26" },
      { version: "0.0.11", pubDate: "2026-07-01" },
      { version: "0.0.7", pubDate: "2026-06-30" },
      { version: "1.2", pubDate: "2026-12-09" },
    ],
  );
  assert.doesNotMatch(items.at(-1).description, /unrecognized heading/);
});

test("renderReleasesPage deduplicates duplicate version anchor IDs across changelog and appcast streams", () => {
  const browserItems = parseChangelogItems(`
## [0.2.0] (2026-10-11, Chrome Web Store)
- cws build
## 0.2.0 (2026-07-30)
- early build
`);
  const browserHtml = renderReleasesPage(browserItems, RELEASE_PAGE_CONFIGS.browser);
  const browserIds = [...browserHtml.matchAll(/<h2 id="([^"]+)">/g)].map((m) => m[1]);
  assert.deepEqual(browserIds, ["v0.2.0", "v0.2.0-2026-07-30"]);

  const appcastItems = parseAppcastItems(`<rss><channel>
    <item>
      <sparkle:shortVersionString>2.0.27</sparkle:shortVersionString>
      <pubDate>Sun, 27 Sep 2026 12:00:00 GMT</pubDate>
      <description>- build 64</description>
    </item>
    <item>
      <sparkle:shortVersionString>2.0.27</sparkle:shortVersionString>
      <pubDate>Sun, 27 Sep 2026 08:00:00 GMT</pubDate>
      <description>- build 62</description>
    </item>
    <item>
      <sparkle:shortVersionString>2.0.27</sparkle:shortVersionString>
      <pubDate>Sun, 27 Sep 2026 04:00:00 GMT</pubDate>
      <description>- build 61</description>
    </item>
  </channel></rss>`);
  const appcastHtml = renderReleasesPage(appcastItems, RELEASE_PAGE_CONFIGS.journalMacos);
  const appcastIds = [...appcastHtml.matchAll(/<h2 id="([^"]+)">/g)].map((m) => m[1]);
  assert.equal(appcastIds.length, 3);
  assert.equal(new Set(appcastIds).size, 3);
  assert.deepEqual(appcastIds, ["v2.0.27", "v2.0.27-2026-09-27", "v2.0.27-2"]);
  for (const id of [...browserIds, ...appcastIds]) {
    assert.match(id, /^[A-Za-z0-9._-]+$/);
  }
});

test("parseChangelogItems splits Keep-a-Changelog sections in document order and skips Unreleased", () => {
  const changelog = `# Changelog

All notable changes are documented here.

## [Unreleased]

## [2.0.1] - 2026-09-13

### Added

- one

## [2.0.0] - 2026-09-08

### Fixed
- two
`;

  const items = parseChangelogItems(changelog);

  assert.deepEqual(items, [
    { version: "2.0.1", pubDate: "2026-09-13", description: "### Added\n\n- one" },
    { version: "2.0.0", pubDate: "2026-09-08", description: "### Fixed\n- two" },
  ]);
});

test("parseChangelogItems skips a section with no body and tolerates a dateless heading", () => {
  const changelog = `## [1.0.1]

## [1.0.0] - 2026-01-01

### Fixed
- one
`;

  const items = parseChangelogItems(changelog);

  assert.deepEqual(items, [{ version: "1.0.0", pubDate: "2026-01-01", description: "### Fixed\n- one" }]);
});

test("parseChangelogItems returns an empty array for non-string input", () => {
  assert.deepEqual(parseChangelogItems(undefined), []);
  assert.deepEqual(parseChangelogItems(null), []);
});

test("renderNotesMarkdown preserves heading and list structure", () => {
  const html = renderNotesMarkdown("### Added\n- one\n- two");

  assert.match(html, /<h3 class="rel-section">Added<\/h3>/);
  assert.match(html, /<ul>\n<li>one<\/li>\n<li>two<\/li>\n<\/ul>/);
  assert.doesNotMatch(html.toLowerCase(), /addedone/);
});

test("renderNotesMarkdown keeps wrapped list items inside the list", () => {
  const html = renderNotesMarkdown("- first line\n  continued line\n- second line");

  assert.match(html, /<li>first line continued line<\/li>/);
  assert.match(html, /<li>second line<\/li>/);
  assert.equal((html.match(/<ul>/g) ?? []).length, 1);
  assert.doesNotMatch(html, /<p>continued line<\/p>/);
});

test("renderNotesMarkdown applies inline rules safely and non-greedily", () => {
  const html = renderNotesMarkdown(
    "Bundled solstone backend pinned to **0.3.2**, which makes `sol doctor` PATH-independent and keeps `journal setup` stable.",
  );
  assert.match(html, /<strong>0\.3\.2<\/strong>/);
  assert.match(html, /<code>sol doctor<\/code>/);
  assert.match(html, /<code>journal setup<\/code>/);

  assert.equal(renderNotesMarkdown("**bold**"), "<p><strong>bold</strong></p>");
  assert.equal(renderNotesMarkdown("`code`"), "<p><code>code</code></p>");
  assert.equal(renderNotesMarkdown("`**not bold**`"), "<p><code>**not bold**</code></p>");

  const twoBold = renderNotesMarkdown("**a** and **b**");
  assert.equal((twoBold.match(/<strong>/g) ?? []).length, 2);
  assert.match(twoBold, /<strong>a<\/strong> and <strong>b<\/strong>/);

  const unmatched = renderNotesMarkdown("keep ** literal");
  assert.match(unmatched, /\*\*/);
  assert.doesNotMatch(unmatched, /<strong>/);

  assert.equal(
    renderNotesMarkdown("[x](https://example.com)"),
    '<p><a href="https://example.com">x</a></p>',
  );
  assert.equal(
    renderNotesMarkdown("updated the bundled solstone journal to 0.4.8 →", { linkifyBundledJournal: true }),
    '<p>updated the bundled solstone journal to <a href="/releases#v0.4.8">0.4.8</a> →</p>',
  );

  const invalidLinks = renderNotesMarkdown(
    "[x](javascript:alert(1))\n[x](ftp://h)\n[x]( https://leading-space)",
  );
  assert.doesNotMatch(invalidLinks, /<a /);
  assert.match(invalidLinks, /\[x\]\(javascript:alert\(1\)\)/);
  assert.match(invalidLinks, /\[x\]\(ftp:\/\/h\)/);
  assert.match(invalidLinks, /\[x\]\( https:\/\/leading-space\)/);
});

test("renderNotesMarkdown escapes raw HTML and prevents attribute breakout", () => {
  const html = renderNotesMarkdown("<script>alert(1)</script> & 5 > 4");
  assert.match(html, /&lt;script&gt;alert\(1\)&lt;\/script&gt;/);
  assert.match(html, /&amp;/);
  assert.match(html, /&gt;/);
  assert.doesNotMatch(html, /<script>/);

  const link = renderNotesMarkdown('[x](https://e.com/"onmouseover=y)');
  assert.match(link, /href="https:\/\/e\.com\/&quot;onmouseover=y"/);
  assert.doesNotMatch(link, /"onmouseover/);
});

test("renderNotesMarkdown keeps an entity inside a code span literal", () => {
  // Journal 2.0.75: "codes such as `&amp;`" read "codes such as &." on /releases.
  assert.equal(
    renderNotesMarkdown("- codes such as `&amp;`."),
    "<ul>\n<li>codes such as <code>&amp;amp;</code>.</li>\n</ul>",
  );
  assert.equal(renderNotesMarkdown("`&lt;export&gt;`"), "<p><code>&amp;lt;export&amp;gt;</code></p>");
});

test("parseAppcastItems decodes the XML entities of a description, once", () => {
  const xml = `<rss><channel><item>
    <sparkle:shortVersionString>2.0.75</sparkle:shortVersionString>
    <description>- \`&lt;export&gt;\` &amp; \`&amp;amp;\`</description>
  </item></channel></rss>`;
  const [item] = parseAppcastItems(xml);
  assert.equal(item.description, "- `<export>` & `&amp;`");
  assert.equal(
    renderNotesMarkdown(item.description),
    "<ul>\n<li><code>&lt;export&gt;</code> &amp; <code>&amp;amp;</code></li>\n</ul>",
  );
});

test("renderReleasesPage renders graceful fallback inside full chrome", () => {
  const html = renderReleasesPage([]);

  assert.match(html, /release notes are temporarily unavailable/);
  assert.match(html, /<title>journal releases · solstone<\/title>/);
  assert.match(html, /https:\/\/github\.com\/solpbc\/solstone-journal\/releases/);
  // the fallback still renders inside the shared site chrome
  assert.match(html, /<header class="site-header">/);
  assert.match(html, /<footer class="site-footer">[\s\S]*?<nav aria-label="footer">[\s\S]*?href="https:\/\/support\.solstone\.app"[\s\S]*?<\/footer>/);
});

test("renderReleasesPage renders articles in order and omits null dates", () => {
  const html = renderReleasesPage([
    {
      version: "1.3.4",
      pubDate: "Thu, 28 May 2026 05:42:58 GMT",
      description: "### Added\n- first",
    },
    {
      version: "1.3.3",
      pubDate: null,
      description: "second",
    },
  ]);

  assert.equal((html.match(/<article class="release">/g) ?? []).length, 2);
  assert.ok(html.indexOf('id="v1.3.4"') < html.indexOf('id="v1.3.3"'));
  assert.match(html, /<h2 id="v1\.3\.4">journal 1\.3\.4<\/h2>/);
  assert.match(html, /<h2 id="v1\.3\.3">journal 1\.3\.3<\/h2>/);
  assert.match(html, /<p class="rel-date">may 28, 2026<\/p>/);

  const secondArticle = html.slice(html.indexOf('id="v1.3.3"'), html.indexOf("</article>", html.indexOf('id="v1.3.3"')));
  assert.doesNotMatch(secondArticle, /class="rel-date"/);
});

test("renderReleasesPage preserves chrome copy", () => {
  const html = renderReleasesPage([]);
  const macosHtml = renderReleasesPage([], RELEASE_PAGE_CONFIGS.macos);
  const linuxHtml = renderReleasesPage([], RELEASE_PAGE_CONFIGS.linux);

  assert.ok(
    html.includes(`<meta property="og:description" content="${RELEASE_PAGE_CONFIGS.journal.metaDescription}">`),
  );
  assert.match(
    macosHtml,
    /<link rel="canonical" href="https:\/\/solstone\.app\/releases\/macos">/,
  );
  assert.match(
    linuxHtml,
    /<link rel="canonical" href="https:\/\/solstone\.app\/releases\/linux">/,
  );
});

test("renderReleasesPage renders sticky stream switcher across streams", () => {
  const journalHtml = renderReleasesPage([], RELEASE_PAGE_CONFIGS.journal);
  const macosHtml = renderReleasesPage([], RELEASE_PAGE_CONFIGS.macos);
  const linuxHtml = renderReleasesPage([], RELEASE_PAGE_CONFIGS.linux);
  // iOS graduated from an "iOS soon" placeholder to a real stream 2026-07-25 —
  // the iPhone pill is now a live link on every other stream.
  const iosPill = '<a class="ss-pill" href="/releases/ios">iphone app</a>';

  const assertOrder = (html, expected) => {
    let previousIndex = -1;
    for (const item of expected) {
      const index = html.indexOf(item);
      assert.notEqual(index, -1, `${item} should be rendered`);
      assert.ok(index > previousIndex, `${item} should render in stream order`);
      previousIndex = index;
    }
  };

  for (const html of [journalHtml, macosHtml, linuxHtml]) {
    const switcherIndex = html.indexOf('<nav class="stream-switch" aria-label="release streams">');
    const leadIndex = html.indexOf('<span class="ss-lead">release notes for:</span>');
    const firstPillIndex = html.indexOf('class="ss-pill', leadIndex);
    const introIndex = html.indexOf('<div class="band-inner page-intro">');
    const introCloseIndex = html.indexOf("</div>", introIndex);
    const sectionIndex = html.indexOf('<section class="band wrap releases"', switcherIndex);

    assert.notEqual(switcherIndex, -1);
    assert.ok(leadIndex > switcherIndex);
    assert.ok(leadIndex < firstPillIndex);
    assert.ok(introCloseIndex < switcherIndex);
    assert.ok(switcherIndex < sectionIndex);
    assert.match(html, /scroll-margin-top: 140px;/);
    assert.match(html, new RegExp(iosPill.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")));
    assert.doesNotMatch(html, /iOS soon/);
    assert.doesNotMatch(html, /stream-links/);
    // the stream switcher is plain links: no page script beyond the background sun
    assert.doesNotMatch(html.replace(/<script src="\/static\/(?:sunarc|site)\.js(?:\?v=[0-9a-f]+)?" defer><\/script>/g, ""), /<script/i);
  }

  assertOrder(journalHtml, [
    '<span class="ss-pill ss-active ss-home" aria-current="page">journal</span>',
    '<a class="ss-pill" href="/releases/macos">mac app</a>',
    '<a class="ss-pill" href="/releases/linux">linux app</a>',
    iosPill,
  ]);
  assert.doesNotMatch(journalHtml, /<a class="ss-pill ss-active ss-home"[^>]*>journal<\/a>/);

  assertOrder(macosHtml, [
    '<a class="ss-pill ss-home" href="/releases">journal</a>',
    '<span class="ss-pill ss-active" aria-current="page">mac app</span>',
    '<a class="ss-pill" href="/releases/linux">linux app</a>',
    iosPill,
  ]);
  assert.doesNotMatch(macosHtml, /<a class="ss-pill ss-active"[^>]*>macOS<\/a>/);

  assertOrder(linuxHtml, [
    '<a class="ss-pill ss-home" href="/releases">journal</a>',
    '<a class="ss-pill" href="/releases/macos">mac app</a>',
    '<span class="ss-pill ss-active" aria-current="page">linux app</span>',
    iosPill,
  ]);
  assert.doesNotMatch(linuxHtml, /<a class="ss-pill ss-active"[^>]*>linux<\/a>/);

  // model line removed from every stream — the switcher's
  // always-first journal pill + primacy underline carry the cross-stream
  // navigation and the journal-is-substance signal, so the prose was redundant.
  assert.doesNotMatch(journalHtml, /class="stream-model"/);
  assert.doesNotMatch(macosHtml, /class="stream-model"/);
  assert.doesNotMatch(linuxHtml, /class="stream-model"/);
});

test("renderReleasesPage inserts notes with $-sequences literally (no replace-pattern interpretation)", () => {
  // $&, $', $` and $$ are special in a String.replace string replacement; a
  // release note containing them (e.g. a shell example) must render verbatim,
  // not splice in the matched/surrounding template text.
  const html = renderReleasesPage(
    [
      {
        version: "1.4.0",
        pubDate: "Thu, 28 May 2026 05:42:58 GMT",
        description: "- run `echo $'literal'` then export $$HOME and $`path",
      },
    ],
    RELEASE_PAGE_CONFIGS.macos,
  );

  // $'…' would splice in the template tail; the code span must stay intact.
  assert.match(html, /<code>echo \$'literal'<\/code>/);
  // $$ collapses to a single $ under buggy string replacement.
  assert.match(html, /export \$\$HOME and \$`path/);
  // exactly one article and one closing tag — a botched replace duplicates the tail.
  assert.equal((html.match(/<article class="release">/g) ?? []).length, 1);
  assert.equal((html.match(/<\/html>/g) ?? []).length, 1);
});

test("live-shape appcast fixture parses and renders eight releases", () => {
  const xml = `<rss>
    <channel>
      <title>solstone</title>
      <description>solstone observer updates</description>
      <item>
        <sparkle:shortVersionString>1.3.4</sparkle:shortVersionString>
        <pubDate>Thu, 28 May 2026 05:42:58 GMT</pubDate>
        <description sparkle:format="markdown">### Added
- Bundled solstone backend pinned to **0.3.2**, which makes \`sol doctor\` PATH-independent and keeps \`journal setup\` plus \`uv tool run\` stable.</description>
      </item>
      <item>
        <sparkle:shortVersionString>1.3.3</sparkle:shortVersionString>
        <pubDate>Fri, 22 May 2026 14:40:31 GMT</pubDate>
        <description>### Fixed
- Fixed updater handoff copy.</description>
      </item>
      <item>
        <sparkle:shortVersionString>1.3.2</sparkle:shortVersionString>
        <pubDate>Wed, 20 May 2026 13:00:00 GMT</pubDate>
        <description sparkle:format="markdown">### Changed
- Tightened observer startup.</description>
      </item>
      <item>
        <sparkle:shortVersionString>1.3.1</sparkle:shortVersionString>
        <pubDate>Tue, 19 May 2026 11:00:00 GMT</pubDate>
        <description>### Fixed
- Improved first run logging.</description>
      </item>
      <item>
        <sparkle:shortVersionString>1.3.0</sparkle:shortVersionString>
        <pubDate>Mon, 18 May 2026 10:00:00 GMT</pubDate>
        <description sparkle:format="markdown">### Added
- Added setup status checks.</description>
      </item>
      <item>
        <sparkle:shortVersionString>1.2.0</sparkle:shortVersionString>
        <pubDate>Fri, 15 May 2026 10:00:00 GMT</pubDate>
        <description>### Changed
- Updated packaging.</description>
      </item>
      <item>
        <sparkle:shortVersionString>1.1.3</sparkle:shortVersionString>
        <pubDate>Thu, 14 May 2026 10:00:00 GMT</pubDate>
        <description sparkle:format="markdown">### Fixed
- Stabilized launch services registration.</description>
      </item>
      <item>
        <sparkle:shortVersionString>1.1.2</sparkle:shortVersionString>
        <pubDate>Wed, 13 May 2026 10:00:00 GMT</pubDate>
        <description>### Added
- Initial signed Sparkle channel.</description>
      </item>
    </channel>
  </rss>`;

  const items = parseAppcastItems(xml);
  const html = renderReleasesPage(items, RELEASE_PAGE_CONFIGS.macos);

  assert.equal(items.length, 8);
  assert.deepEqual(
    items.map((item) => item.version),
    ["1.3.4", "1.3.3", "1.3.2", "1.3.1", "1.3.0", "1.2.0", "1.1.3", "1.1.2"],
  );
  assert.equal((html.match(/<article class="release">/g) ?? []).length, 8);
});

test("parseWinFeedItems maps Full assets newest-first, skips deltas, note-less, and malformed", () => {
  const feed = {
    Assets: [
      { PackageId: "Solstone", Version: "0.3.0", Type: "Full", FileName: "Solstone-0.3.0-full.nupkg", NotesMarkdown: "### Added\n- newest" },
      { PackageId: "Solstone", Version: "0.3.0", Type: "Delta", FileName: "Solstone-0.3.0-delta.nupkg", NotesMarkdown: "### Added\n- newest" },
      { PackageId: "Solstone", Version: "0.2.0", Type: "Full", FileName: "Solstone-0.2.0-full.nupkg", NotesMarkdown: "### Fixed\n- middle" },
      { PackageId: "Solstone", Version: "0.1.0", Type: "Full", FileName: "Solstone-0.1.0-full.nupkg" },
    ],
  };

  assert.deepEqual(parseWinFeedItems(feed), [
    { version: "0.3.0", pubDate: null, description: "### Added\n- newest" },
    { version: "0.2.0", pubDate: null, description: "### Fixed\n- middle" },
  ]);

  // empty/whitespace NotesMarkdown is treated as "no notes" and skipped.
  assert.deepEqual(
    parseWinFeedItems({ Assets: [{ Version: "0.1.1", Type: "Full", NotesMarkdown: "  " }] }),
    [],
  );

  // the real live feed shape (no notes on any asset) yields [] -> the page shows
  // the graceful "unavailable" body, never a hollow list of bare versions.
  assert.deepEqual(
    parseWinFeedItems({
      Assets: [
        { PackageId: "Solstone", Version: "0.1.1", Type: "Full", FileName: "Solstone-0.1.1-full.nupkg", SHA1: "x", SHA256: "y", Size: 1 },
        { PackageId: "Solstone", Version: "0.1.1", Type: "Delta", FileName: "Solstone-0.1.1-delta.nupkg", SHA1: "x", SHA256: "y", Size: 1 },
        { PackageId: "Solstone", Version: "0.1.0", Type: "Full", FileName: "Solstone-0.1.0-full.nupkg", SHA1: "x", SHA256: "y", Size: 1 },
      ],
    }),
    [],
  );

  // defensive de-dupe: at most one row per version (keep the first Full seen).
  assert.deepEqual(
    parseWinFeedItems({
      Assets: [
        { Version: "0.5.0", Type: "Full", NotesMarkdown: "first" },
        { Version: "0.5.0", Type: "Full", NotesMarkdown: "second" },
      ],
    }),
    [{ version: "0.5.0", pubDate: null, description: "first" }],
  );

  // malformed inputs never throw.
  assert.deepEqual(parseWinFeedItems(null), []);
  assert.deepEqual(parseWinFeedItems({}), []);
  assert.deepEqual(parseWinFeedItems({ Assets: "nope" }), []);
  assert.deepEqual(parseWinFeedItems({ Assets: [null, { Type: "Full" }] }), []);
});

test("renderReleasesPage renders the windows stream from its origin CHANGELOG.md, with dates, and an active Windows pill", () => {
  const items = parseChangelogItems(
    "## [Unreleased]\n\n## [0.3.0] - 2026-06-27\n\n### Added\n- a windows thing\n\n## [0.2.0]\n\n### Fixed\n- an earlier, dateless thing\n",
  );
  const html = renderReleasesPage(items, RELEASE_PAGE_CONFIGS.windows);

  assert.equal(RELEASE_PAGE_CONFIGS.windows.stream, "windows");
  assert.match(html, /<link rel="canonical" href="https:\/\/solstone\.app\/releases\/windows">/);
  assert.match(html, /<title>windows app releases · solstone<\/title>/);
  assert.match(html, /<h2 id="v0\.3\.0">the solstone app for windows 0\.3\.0<\/h2>/);
  assert.match(html, /a windows thing/);
  // the origin CHANGELOG.md carries dated sections (and tolerates a dateless
  // one, e.g. 0.2.0) — the same shape journal and linux already render.
  assert.match(html, /class="rel-date"/);
  assert.match(html, /<h2 id="v0\.2\.0">the solstone app for windows 0\.2\.0<\/h2>/);
  // download permalink + the Windows pill marked active on its own page.
  assert.match(html, /<a href="\/download\/windows" class="btn btn-primary btn-block-sm intro-dl">/);
  assert.match(html, /<span class="ss-pill ss-active" aria-current="page">windows app<\/span>/);

  // and the Windows pill renders as a link in the desktop trio on other streams.
  const macosHtml = renderReleasesPage([], RELEASE_PAGE_CONFIGS.macos);
  assert.match(macosHtml, /<a class="ss-pill" href="\/releases\/windows">windows app<\/a>/);
  assert.ok(
    macosHtml.indexOf('>mac app<') < macosHtml.indexOf('href="/releases/windows"') &&
      macosHtml.indexOf('href="/releases/windows"') < macosHtml.indexOf('href="/releases/linux"'),
    "Windows pill sits between macOS and Linux",
  );
});

test("renderReleasesPage renders the android stream from its origin CHANGELOG.md with an active Android pill", () => {
  const items = parseChangelogItems(
    "## [0.1.0] - 2026-06-27\n\n### Added\n- an android thing",
  );
  const html = renderReleasesPage(items, RELEASE_PAGE_CONFIGS.android);

  assert.equal(RELEASE_PAGE_CONFIGS.android.stream, "android");
  assert.match(html, /<link rel="canonical" href="https:\/\/solstone\.app\/releases\/android">/);
  assert.match(html, /<title>android app releases · solstone<\/title>/);
  assert.match(html, /<h2 id="v0\.1\.0">the solstone app for android 0\.1\.0<\/h2>/);
  assert.match(html, /an android thing/);
  assert.match(html, /class="rel-date"/);
  assert.doesNotMatch(html, /## \[0\.1\.0\]/);
  // Google Play is the first way in on Android, so the CTA is the store
  // listing, as the App Store is on iOS. The signed APK on our own origin stays
  // as the second way in, linked from the intro, and the page no longer calls
  // the app a beta.
  // A store listing is linked with the store's own badge, and the page carries its mark.
  assert.match(
    html,
    /<a href="https:\/\/play\.google\.com\/store\/apps\/details\?id=app\.solstone\.observer\.phone" class="store-badge intro-dl"><img src="\/static\/badge-google-play\.png/,
  );
  assert.match(html, /Google Play and the Google Play logo are trademarks of Google LLC\./);
  assert.doesNotMatch(html, /intro-dl">download solstone for android/);
  assert.match(html, /so <a href="\/download\/android">its download page<\/a> is always where the current one is/);
  assert.doesNotMatch(html, /in beta/);
  assert.match(html, /<span class="ss-pill ss-active" aria-current="page">android app<\/span>/);

  // and the Android pill renders as a link after Linux on other streams.
  const linuxHtml = renderReleasesPage([], RELEASE_PAGE_CONFIGS.linux);
  assert.match(linuxHtml, /<a class="ss-pill" href="\/releases\/android">android app<\/a>/);
  assert.ok(
    linuxHtml.indexOf('href="/releases/linux"') < linuxHtml.indexOf('href="/releases/android"') &&
      linuxHtml.indexOf('href="/releases/android"') < linuxHtml.indexOf('href="/releases/ios"'),
    "Android pill sits between Linux and iPhone",
  );
});

test("renderReleasesPage renders the ios stream from its origin CHANGELOG.md with normalized build anchors", () => {
  const items = parseChangelogItems(
    "## [2.0.33 (189)] - 2026-12-13\n\n### Fixed\n- an iphone thing",
  );
  const html = renderReleasesPage(items, RELEASE_PAGE_CONFIGS.ios);

  assert.equal(RELEASE_PAGE_CONFIGS.ios.stream, "ios");
  assert.match(html, /<link rel="canonical" href="https:\/\/solstone\.app\/releases\/ios">/);
  assert.match(html, /<title>iphone app releases · solstone<\/title>/);
  assert.match(html, /<h2 id="v2\.0\.33-189">the solstone app for iphone 2\.0\.33-189<\/h2>/);
  assert.match(html, /an iphone thing/);
  assert.match(html, /class="rel-date"/);
  assert.doesNotMatch(html, /## \[2\.0\.33/);
  // The App Store is the one public way in on iPhone, so the intro's primary
  // link is the store listing (not TestFlight, not a download).
  assert.match(html, /<a href="https:\/\/apps\.apple\.com\/app\/id6776850664" class="store-badge intro-dl"><img src="\/static\/badge-app-store\.svg/);
  assert.doesNotMatch(html, /testflight\.apple\.com/);
  assert.match(html, /<span class="ss-pill ss-active" aria-current="page">iphone app<\/span>/);

  // The retired "iOS soon" placeholder must not survive anywhere in the switcher.
  assert.doesNotMatch(html, /iOS soon/);
  const journalHtml = renderReleasesPage([], RELEASE_PAGE_CONFIGS.journal);
  assert.doesNotMatch(journalHtml, /iOS soon/);
  assert.match(journalHtml, /<a class="ss-pill" href="\/releases\/ios">iphone app<\/a>/);

  // The iPhone app is a pairing client — it never narrates a bundled journal pin.
  assert.equal(RELEASE_PAGE_CONFIGS.ios.linkifyBundledJournal, false);
});

test("renderReleasesPage renders the browser extension and Garmin watch app streams structurally across locales", () => {
  const browserItems = parseChangelogItems("## [0.5.11] (2026-12-13)\n\n### Fixed\n- browser note");
  const browserHtml = renderReleasesPage(browserItems, "browser");
  assert.match(browserHtml, /<link rel="canonical" href="https:\/\/solstone\.app\/releases\/browser">/);
  assert.match(browserHtml, new RegExp(`<link rel="site\\.standard\\.publication" href="${STANDARD_PUBLICATION_URI.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}">`));
  assert.match(browserHtml, /<h2 id="v0\.5\.11">the solstone extension 0\.5\.11<\/h2>/);
  assert.match(browserHtml, /<a href="https:\/\/chromewebstore\.google\.com\/detail\/solstone\/eibbeeoifjoabddfmgeggnageolkcnim">Chrome Web Store<\/a>/);
  assert.match(browserHtml, /<a href="https:\/\/addons\.mozilla\.org\/en-US\/firefox\/addon\/solstone\/">Firefox Add-ons<\/a>/);
  assert.doesNotMatch(browserHtml, /&lt;a href=/);
  assert.doesNotMatch(browserHtml, /trademarks of Apple Inc\./);
  assert.match(browserHtml, /<span class="ss-pill ss-active" aria-current="page">browser extension<\/span>/);
  assert.match(browserHtml, /<a class="ss-pill" href="\/releases\/garmin">Garmin watch app<\/a>/);

  const garminItems = parseChangelogItems("## [1.2.1] - 2026-12-11\n\n### Fixed\n- garmin note\n\n## [1.2] - 2026-12-09\n\n- continuous capture");
  const garminHtml = renderReleasesPage(garminItems, "garmin");
  assert.match(garminHtml, /<link rel="canonical" href="https:\/\/solstone\.app\/releases\/garmin">/);
  assert.match(garminHtml, /<h2 id="v1\.2\.1">the solstone app for Garmin 1\.2\.1<\/h2>/);
  assert.match(garminHtml, /<h2 id="v1\.2">the solstone app for Garmin 1\.2<\/h2>/);
  assert.match(garminHtml, /<a href="https:\/\/apps\.garmin\.com\/apps\/460c00fe-ce74-44bc-b305-3ade8e474d57" class="btn btn-primary btn-block-sm intro-dl">/);
  assert.doesNotMatch(garminHtml, /trademarks of Apple Inc\./);
  assert.match(garminHtml, /<span class="ss-pill ss-active" aria-current="page">Garmin watch app<\/span>/);
  assert.match(garminHtml, /<a class="ss-pill" href="\/releases\/browser">browser extension<\/a>/);

  // Explicit German locale localizes switcher links and canonical URL cleanly.
  const deBrowser = renderReleasesPage(browserItems, "browser", { locale: "de", explicit: true });
  assert.match(deBrowser, /<link rel="canonical" href="https:\/\/solstone\.app\/de\/releases\/browser">/);
  assert.match(deBrowser, /href="\/de\/releases\/garmin"/);
  assert.match(deBrowser, /<a href="https:\/\/chromewebstore\.google\.com\/detail\/solstone\/eibbeeoifjoabddfmgeggnageolkcnim">Chrome Web Store<\/a>/);

  const garminEmpty = renderReleasesPage([], "garmin");
  assert.match(garminEmpty, /https:\/\/github\.com\/solpbc\/solstone-garmin\/blob\/main\/CHANGELOG\.md/);
});

test("an empty stream falls back to the shared unavailable message once a stream has shipped releases", () => {
  // iOS has cut releases now, so an empty fetch means the feed failed, not "never released yet" —
  // the stale never-released override was removed.
  assert.equal(RELEASE_PAGE_CONFIGS.ios.emptyBody, undefined);
  const iosEmpty = renderReleasesPage([], RELEASE_PAGE_CONFIGS.ios);
  assert.match(iosEmpty, /temporarily unavailable/);
  assert.match(iosEmpty, /<a href="https:\/\/github\.com\/solpbc\/solstone-swift\/releases">/);

  // Streams with a real history keep the outage wording — for them empty IS a failure.
  for (const key of ["journal", "macos", "linux", "windows", "android"]) {
    const html = renderReleasesPage([], RELEASE_PAGE_CONFIGS[key]);
    assert.match(html, /release notes are temporarily unavailable\./, `${key} keeps outage copy`);
  }
});

test("same-day releases keep separate jumps and summaries belong to the actual change", () => {
  const items = ["a different build", "### Fixed\n- if a tile failed to open and you tried again right away, the app could ignore the second click. now the app tries again and tells you if your journal is busy.", "### Fixed\n- if a tile failed to open, restart the app before trying again."]
    .map(description => ({ version: "2.0.81", pubDate: "2026-12-25", description }));
  const html = renderReleasesPage(items, "linux", { locale: "de" });
  const articles = html.split('<article class="release">').slice(1);
  assert.equal(articles.length, 3);
  assert.match(html, /25\. Dezember 2026/);
  const ids = articles.map(block => block.match(/<h2 id="([^"]+)"/)[1]);
  assert.equal(new Set(ids).size, 3);
  assert.equal(ids[0], "v2.0.81");
  for (const id of ids) assert.ok(html.includes('href="#' + id + '"'));
  assert.deepEqual(articles.map(block => block.includes('class="rel-summary"')), [false, true, false]);
  assert.ok(articles.every(block => block.includes('lang="en"') && block.includes('href="#versions"')));
});

test("a link around the bundled version preserves the summary", () => {
  const description = "### Changed\n- updated the bundled journal to [2.0.121](https://solstone.app/releases#v2.0.121) →";
  const html = renderReleasesPage([{ version: "2.0.121", description }], "journalMacos", { locale: "de" });
  assert.match(html, /class="rel-summary"/);
});
