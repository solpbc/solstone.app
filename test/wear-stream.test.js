import assert from "node:assert/strict";
import test from "node:test";
import worker from "../worker.js";
import { parseChangelogItems } from "../releases.js";

test("all ten /releases* routes fetch strictly from updates.solstone.app and degrade cleanly on error", async (t) => {
  const original = globalThis.fetch;
  t.after(() => { globalThis.fetch = original; });

  const routes = [
    ["/releases", "https://updates.solstone.app/solstone-journal/CHANGELOG.md", "## [2.0.109] - 2026-12-13\n- j"],
    ["/releases/macos", "https://updates.solstone.app/solstone-macos/appcast.xml", "<rss><channel><item><sparkle:shortVersionString>2.0.96</sparkle:shortVersionString><description>- m</description></item></channel></rss>"],
    ["/releases/journal-macos", "https://updates.solstone.app/journal-macos/appcast.xml", "<rss><channel><item><sparkle:shortVersionString>2.0.109</sparkle:shortVersionString><description>- jm</description></item></channel></rss>"],
    ["/releases/windows", "https://updates.solstone.app/solstone-windows/CHANGELOG.md", "## [2.0.75] - 2026-12-13\n- w"],
    ["/releases/linux", "https://updates.solstone.app/solstone-linux/CHANGELOG.md", "## [2.0.70] - 2026-12-13\n- l"],
    ["/releases/android", "https://updates.solstone.app/solstone-android/CHANGELOG.md", "## [2.1.71] - 2026-12-13\n- a"],
    ["/releases/wear", "https://updates.solstone.app/solstone-wear/CHANGELOG.md", "## [1.0.3] - 2026-12-08\n- wr"],
    ["/releases/ios", "https://updates.solstone.app/solstone-ios/CHANGELOG.md", "## [2.0.33 (189)] - 2026-12-13\n- i"],
    ["/releases/browser", "https://updates.solstone.app/solstone-browser/CHANGELOG.md", "## [0.5.11] (2026-12-13)\n- b"],
    ["/releases/garmin", "https://updates.solstone.app/solstone-garmin/CHANGELOG.md", "## [1.2.1] - 2026-12-11\n- g"],
  ];

  for (const [path, expectedOrigin, fixtureBody] of routes) {
    const seen = [];
    globalThis.fetch = async (url) => {
      seen.push(String(url));
      return new Response(fixtureBody, { status: 200 });
    };
    const res = await worker.fetch(new Request(`https://solstone.app${path}`), {});
    assert.equal(res.status, 200, path);
    assert.equal(res.headers.get("Cache-Control"), "public, max-age=300", path);
    assert.deepEqual(seen, [expectedOrigin], path);
    assert.ok(seen.every((u) => new URL(u).hostname === "updates.solstone.app"));
  }

  for (const [path, expectedOrigin, fixtureBody] of [
    ["/de/releases/browser", "https://updates.solstone.app/solstone-browser/CHANGELOG.md", "## [0.5.11] (2026-12-13)\n- b"],
    ["/de/releases/garmin", "https://updates.solstone.app/solstone-garmin/CHANGELOG.md", "## [1.2.1] - 2026-12-11\n- g"],
  ]) {
    const seen = [];
    globalThis.fetch = async (url) => {
      seen.push(String(url));
      return new Response(fixtureBody, { status: 200 });
    };
    const res = await worker.fetch(new Request(`https://solstone.app${path}`), {});
    assert.equal(res.status, 200, path);
    assert.equal(res.headers.get("Content-Language"), "de", path);
    assert.equal(res.headers.get("Vary"), null, path);
    assert.deepEqual(seen, [expectedOrigin], path);
  }

  // Degraded origin responses (503, thrown fetch, HTML error page, Unreleased-only)
  // must serve HTTP 200 with Cache-Control: no-store and the stream's unavailable link.
  const degradedCases = [
    async () => new Response("down", { status: 503 }),
    async () => { throw new Error("network down"); },
    async () => new Response("<html><body>502 Bad Gateway</body></html>", { status: 200 }),
    async () => new Response("# Changelog\n\n## [Unreleased]\n- pending only\n", { status: 200 }),
  ];
  for (const fn of degradedCases) {
    globalThis.fetch = fn;
    for (const [path, fallback] of [
      ["/releases/android", "https://github.com/solpbc/solstone-android/releases"],
      ["/releases/wear", "https://github.com/solpbc/solstone-android/releases?q=wear-v"],
      ["/releases/ios", "https://github.com/solpbc/solstone-swift/releases"],
      ["/releases/browser", "https://github.com/solpbc/solstone-browser/releases"],
      ["/releases/garmin", "https://github.com/solpbc/solstone-garmin/blob/main/CHANGELOG.md"],
    ]) {
      const res = await worker.fetch(new Request(`https://solstone.app${path}`), {});
      assert.equal(res.status, 200, path);
      assert.equal(res.headers.get("Cache-Control"), "no-store", path);
      const html = await res.text();
      assert.ok(html.includes(fallback), `${path} should link ${fallback}`);
    }
  }
});

test("trailing-slash /releases/ and /<locale>/releases/<stream>/ 301-redirect preserving query string", async () => {
  for (const [from, to] of [
    ["https://solstone.app/releases/", "https://solstone.app/releases"],
    ["https://solstone.app/de/releases/?q=1", "https://solstone.app/de/releases?q=1"],
    ["https://solstone.app/releases/browser/", "https://solstone.app/releases/browser"],
    ["https://solstone.app/de/releases/garmin/", "https://solstone.app/de/releases/garmin"],
  ]) {
    const res = await worker.fetch(new Request(from), {});
    assert.equal(res.status, 301, from);
    assert.equal(res.headers.get("Location"), to, from);
  }
});

test("Wear downloads use only their own pointer and refuse an unavailable one", async (t) => {
  const original = globalThis.fetch;
  t.after(() => { globalThis.fetch = original; });
  const seen = [];
  globalThis.fetch = async (url) => {
    seen.push(String(url));
    return new Response("version=1.0.0\n");
  };
  const response = await worker.fetch(new Request("https://solstone.app/download/wear/latest"), {});
  assert.equal(response.status, 302);
  assert.equal(response.headers.get("Location"), "https://updates.solstone.app/solstone-wear/release/1.0.0/solstone-wear-1.0.0.apk");
  assert.deepEqual(seen, ["https://updates.solstone.app/solstone-wear/release/latest"]);
  globalThis.fetch = async () => new Response("unavailable", { status: 503 });
  const failed = await worker.fetch(new Request("https://solstone.app/download/wear/latest"), {});
  assert.equal(failed.status, 503);
  assert.equal(failed.headers.get("Location"), null);
  assert.equal(failed.headers.get("Cache-Control"), "no-store");
});

test("iPhone changelog retains build-qualified versions as valid anchor IDs", () => {
  const items = parseChangelogItems("## [2.0.33 (189)] - 2026-12-13\n\n- phone build\n");
  assert.equal(items[0].version, "2.0.33-189");
  assert.equal(items[0].pubDate, "2026-12-13");
});
