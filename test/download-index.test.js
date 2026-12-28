import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

import worker from "../worker.js";

// /download is the index of every download. Each version, size and fingerprint
// on it is read from the release feeds when the page is served; a feed that
// can't be read costs only its own row's values, and the page that results is
// never cached.

const ORIGIN = "https://updates.solstone.app";
const FEEDS = {
  macApp: `${ORIGIN}/solstone-macos/appcast.xml`,
  macJournal: `${ORIGIN}/journal-macos/appcast.xml`,
  macBoth: `${ORIGIN}/macos-both/latest.json`,
  winApp: `${ORIGIN}/solstone-windows/releases.win.json`,
  winJournal: `${ORIGIN}/solstone-journal/release/windows/releases.win.json`,
  winJournalArm: `${ORIGIN}/solstone-journal/release/windows/releases.win-arm64.json`,
  linuxJournal: `${ORIGIN}/solstone/release/latest`,
  android: `${ORIGIN}/solstone-android/release/latest`,
};

const SIG_APP = "A".repeat(80) + "appSig==";
const SIG_JOURNAL = "B".repeat(80) + "jrnSig==";
const BOTH_SHA = "c".repeat(56) + "0b0b0b0b";
const ANDROID_SHA = "d".repeat(56) + "0a0a0a0a";
const NUPKG_SHA = "E".repeat(64);
const APP_SHA = "a".repeat(56) + "0c0c0c0c";
const JRN_SHA = "b".repeat(56) + "0d0d0d0d";
const WINJ_SHA = "e".repeat(56) + "0e0e0e0e";
const WINJ_PKG_SHA = "9".repeat(64);
const WINJ_ARM_SHA = "f".repeat(56) + "0f0f0f0f";
const CATALOGUE = `${ORIGIN}/solstone/release/7.5.5-r2/platform.json`;

// A platform catalogue at a schema 2 coordinate: its own version and revision
// name the coordinate, and it pins one version per component.
function platformCatalogue(journal, { version = "7.5.5", revision = 2 } = {}) {
  return JSON.stringify({
    schema_version: 2,
    lane: "release",
    version,
    catalogue_revision: revision,
    components: { journal: { version: journal }, desktop: { version: "7.6.6" }, tmux: { version: "7.7.7" } },
  });
}

function appcast(version, url, length, signature) {
  return `<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
<item><title>x</title><sparkle:shortVersionString>${version}</sparkle:shortVersionString>
<enclosure url="${url}" length="${length}" type="application/x-apple-diskimage" sparkle:edSignature="${signature}" /></item>
<item><sparkle:shortVersionString>0.0.1</sparkle:shortVersionString>
<enclosure url="${ORIGIN}/old.dmg" length="1" sparkle:edSignature="${"Z".repeat(86)}==" /></item>
</channel></rss>`;
}

function velopack(version) {
  return JSON.stringify({
    Assets: [
      { Version: version, Type: "Delta", SHA256: "F".repeat(64), Size: 5 },
      { Version: version, Type: "Full", SHA256: NUPKG_SHA, Size: 123456789 },
    ],
  });
}

// Every feed the page reads, answering with known values. The installer sizes
// are each installer's own content-length, deliberately unlike anything a feed
// carries.
function healthyRoutes() {
  const text = (body) => () => new Response(body, { status: 200 });
  const length = (bytes) => () => new Response(null, { status: 200, headers: { "content-length": String(bytes) } });
  return {
    [FEEDS.macApp]: text(appcast("7.1.1", `${ORIGIN}/solstone-macos/releases/v7.1.1/solstone-7.1.1.dmg`, 11_000_000, SIG_APP)),
    [FEEDS.macJournal]: text(appcast("7.2.2", `${ORIGIN}/journal-macos/releases/v7.2.2/journal-7.2.2.dmg`, 177_000_000, SIG_JOURNAL)),
    [FEEDS.macBoth]: text(
      JSON.stringify({
        schema: 1,
        url: `${ORIGIN}/macos-both/releases/both-7.1.1-7.2.2.dmg`,
        length: 188_000_000,
        sha256: BOTH_SHA,
        apps: {
          solstone: { version: "7.1.1", source_url: `${ORIGIN}/solstone-macos/releases/v7.1.1/solstone-7.1.1.dmg`, source_sha256: APP_SHA },
          journal: { version: "7.2.2", source_url: `${ORIGIN}/journal-macos/releases/v7.2.2/journal-7.2.2.dmg`, source_sha256: JRN_SHA },
        },
      }),
    ),
    [FEEDS.winApp]: text(velopack("7.3.3")),
    [`${ORIGIN}/solstone-windows/solstone-setup-7.3.3.exe`]: length(14_000_000),
    [FEEDS.winJournal]: text(velopack("7.4.4")),
    [`${ORIGIN}/solstone-journal/release/windows/solstone-journal-7.4.4-windows-x86_64-setup.exe`]: length(1_120_000_000),
    [`${ORIGIN}/solstone-journal/release/windows/solstone-journal-7.4.4-windows-x86_64.sha256`]: text(
      `${WINJ_SHA}  solstone-journal-7.4.4-windows-x86_64-setup.exe\n${WINJ_PKG_SHA}  SolstoneJournal-7.4.4-full.nupkg\n`,
    ),
    [FEEDS.winJournalArm]: text(velopack("7.4.5")),
    [`${ORIGIN}/solstone-journal/release/windows/solstone-journal-7.4.5-windows-aarch64-setup.exe`]: length(1_160_000_000),
    [`${ORIGIN}/solstone-journal/release/windows/solstone-journal-7.4.5-windows-aarch64.sha256`]: text(
      `${WINJ_ARM_SHA}  solstone-journal-7.4.5-windows-aarch64-setup.exe\n${WINJ_PKG_SHA}  SolstoneJournal-7.4.5-win-arm64-full.nupkg\n`,
    ),
    // The catalogue pointer is a bare coordinate, with no `version=` prefix.
    [FEEDS.linuxJournal]: text("7.5.5-r2\n"),
    [CATALOGUE]: text(platformCatalogue("7.5.5")),
    // The journal's own pointer, which the page no longer reads; a different
    // version here shows up if it ever does.
    [`${ORIGIN}/solstone-journal/release/latest`]: text("version=9.9.9\n"),
    [`${ORIGIN}/solstone-linux/release/latest`]: text("version=7.6.7\n"),
    [FEEDS.android]: text("version=7.8.8\n"),
    [`${ORIGIN}/solstone-android/release/7.8.8/SHA256SUMS`]: text(`${ANDROID_SHA}  solstone-android-7.8.8.apk\n`),
    [`${ORIGIN}/solstone-android/release/7.8.8/solstone-android-7.8.8.apk`]: length(25_000_000),
  };
}

function stubFetch(t, routes, onRequest = () => {}) {
  const realFetch = globalThis.fetch;
  t.after(() => {
    globalThis.fetch = realFetch;
  });
  globalThis.fetch = async (input, init = {}) => {
    const url = typeof input === "string" ? input : input.url;
    await onRequest(url);
    const route = routes[url];
    if (!route) return new Response("", { status: 404 });
    return route(init);
  };
}

const template = () => readFile(new URL("../public/download.html", import.meta.url), "utf8");

const env = {
  ASSETS: {
    async fetch(req) {
      assert.equal(new URL(req.url).pathname, "/download");
      return new Response(await template(), { status: 200, headers: { "Content-Type": "text/html; charset=utf-8" } });
    },
  },
};

async function getIndex() {
  return worker.fetch(new Request("https://solstone.app/download"), env);
}

// The rows, in page order, each as { cellLabel: cellHtml }. The product cell is
// keyed "product".
function rows(html) {
  const body = html.slice(html.indexOf("<tbody"), html.indexOf("</tbody>"));
  return [...body.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/g)].map(([, row]) => {
    const cells = { product: row.match(/<th\b[^>]*>([\s\S]*?)<\/th>/)[1] };
    for (const [, label, cell] of row.matchAll(/<td\b[^>]*data-label="([^"]+)"[^>]*>([\s\S]*?)<\/td>/g)) {
      cells[label] = cell;
    }
    return cells;
  });
}

const DASH = /class="none"/;
const ROW = {
  macApp: 0,
  macJournal: 1,
  macBoth: 2,
  winApp: 3,
  winJournal: 4,
  winJournalArm: 5,
  linuxJournal: 6,
  linuxApp: 7,
  android: 8,
  stores: 9,
};

test("each feed's values reach their own row", async (t) => {
  stubFetch(t, healthyRoutes());
  const res = await getIndex();
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("content-type"), "text/html; charset=utf-8");
  const table = rows(await res.text());
  assert.equal(table.length, 10);

  const mac = table[ROW.macApp];
  assert.match(mac.version, />7\.1\.1</);
  assert.match(mac.size, /about 11 MB/);
  assert.ok(mac["check it"].includes(APP_SHA), "the app image's own digest");
  assert.match(mac["check it"], /sha256/);
  assert.ok(!mac["check it"].includes(SIG_APP), "the updater signature is not offered as a check");

  const journal = table[ROW.macJournal];
  assert.match(journal.version, />7\.2\.2</);
  assert.match(journal.size, /about 177 MB/);
  assert.ok(journal["check it"].includes(JRN_SHA));
  assert.ok(!journal["check it"].includes(APP_SHA), "each mac row carries its own digest");

  const both = table[ROW.macBoth];
  assert.match(both.version, /7\.1\.1[\s\S]*7\.2\.2/);
  assert.match(both.size, /about 188 MB/);
  assert.ok(both["check it"].includes(BOTH_SHA));
  assert.match(both["check it"], /sha256/);

  const win = table[ROW.winApp];
  assert.match(win.version, />7\.3\.3</);
  assert.match(win.size, /about 14 MB/, "the Setup's own size, not the package's");
  assert.match(win["check it"], /\S/);

  const winJournal = table[ROW.winJournal];
  assert.match(winJournal.version, />7\.4\.4</);
  assert.match(winJournal.size, /about 1\.1 GB/);
  assert.ok(winJournal["check it"].includes(WINJ_SHA), "the Setup's own line from the published .sha256");
  assert.ok(!winJournal["check it"].includes(WINJ_PKG_SHA), "not the update package's line");
  assert.match(winJournal.architecture, /x64/);

  const winJournalArm = table[ROW.winJournalArm];
  assert.match(winJournalArm.version, />7\.4\.5</, "the arm64 row reads its own feed");
  assert.match(winJournalArm.size, /about 1\.2 GB/);
  assert.match(winJournalArm.architecture, /arm64/);
  assert.ok(winJournalArm["check it"].includes(WINJ_ARM_SHA), "the arm64 Setup's own line");
  assert.ok(!winJournalArm["check it"].includes(WINJ_SHA), "each windows journal row carries its own digest");
  assert.ok(!winJournalArm["check it"].includes(WINJ_PKG_SHA));

  assert.match(table[ROW.linuxJournal].version, />7\.5\.5</);
  assert.match(table[ROW.linuxApp].version, />7\.6\.6</);
  for (const row of [ROW.linuxJournal, ROW.linuxApp]) {
    assert.match(table[row].size, DASH);
  }

  const android = table[ROW.android];
  assert.match(android.version, />7\.8\.8</);
  assert.match(android.size, /about 25 MB/);
  assert.ok(android["check it"].includes(ANDROID_SHA));

  const stores = table[ROW.stores];
  assert.match(stores.version, DASH);
  assert.match(stores.size, DASH);
});

test("a page with every value read is cached; the feed's .nupkg hash never appears", async (t) => {
  stubFetch(t, healthyRoutes());
  const res = await getIndex();
  assert.equal(res.headers.get("cache-control"), "public, max-age=300");
  const html = await res.text();
  assert.ok(!html.includes(NUPKG_SHA), "the windows feed's hash is the package's, not the download's");
  assert.ok(!html.includes(NUPKG_SHA.toLowerCase()));
  assert.doesNotMatch(html, /<!--slot /, "every slot was filled");
});

test("no feed readable: the page still renders, every live cell is a dash, and nothing is cached", async (t) => {
  stubFetch(t, {});
  const res = await getIndex();
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("cache-control"), "no-store");
  const html = await res.text();
  assert.doesNotMatch(html, /about \d/);
  assert.doesNotMatch(html, /class="fingerprint"/);
  assert.doesNotMatch(html, /<!--slot /);
  const table = rows(html);
  for (const row of table) {
    assert.match(row.version, DASH);
    assert.match(row.size, DASH);
  }
});

test("one unreadable feed costs only its own rows, and the page is not cached", async (t) => {
  const routes = {};
  stubFetch(t, routes);
  for (const [feed, rowIndex] of [
    [FEEDS.linuxJournal, ROW.linuxJournal],
    [CATALOGUE, ROW.linuxJournal],
    [FEEDS.macBoth, ROW.macBoth],
    [FEEDS.winJournal, ROW.winJournal],
    [FEEDS.winJournalArm, ROW.winJournalArm],
    [FEEDS.android, ROW.android],
  ]) {
    for (const key of Object.keys(routes)) delete routes[key];
    Object.assign(routes, healthyRoutes());
    routes[feed] = () => new Response("unavailable", { status: 503 });
    const res = await getIndex();
    assert.equal(res.status, 200, feed);
    assert.equal(res.headers.get("cache-control"), "no-store", feed);
    const table = rows(await res.text());
    assert.match(table[rowIndex].version, DASH, feed);
    for (const [name, index] of Object.entries(ROW)) {
      if (rowIndex === ROW.linuxJournal && index === ROW.linuxApp) {
        assert.match(table[index].version, DASH, feed);
        continue;
      }
      if (index === rowIndex || name === "stores") continue;
      assert.doesNotMatch(table[index].version, DASH, `${feed} left ${name} alone`);
    }
  }
});

test("a fingerprint or size the feed doesn't carry stays a dash, and the page is not cached", async (t) => {
  const routes = healthyRoutes();
  // An appcast item without a signature, and an android release without its sums.
  routes[FEEDS.macApp] = () =>
    new Response(
      `<rss><channel><item><sparkle:shortVersionString>7.1.1</sparkle:shortVersionString><enclosure url="${ORIGIN}/a.dmg" length="11000000" /></item></channel></rss>`,
    );
  delete routes[`${ORIGIN}/solstone-android/release/7.8.8/SHA256SUMS`];
  delete routes[`${ORIGIN}/solstone-windows/solstone-setup-7.3.3.exe`];
  stubFetch(t, routes);
  const res = await getIndex();
  assert.equal(res.headers.get("cache-control"), "no-store");
  const table = rows(await res.text());
  assert.match(table[ROW.macApp].version, />7\.1\.1</);
  assert.doesNotMatch(table[ROW.macApp]["check it"], /fingerprint/);
  assert.match(table[ROW.android].version, />7\.8\.8</);
  assert.doesNotMatch(table[ROW.android]["check it"], /fingerprint/);
  assert.match(table[ROW.winApp].version, />7\.3\.3</);
  assert.match(table[ROW.winApp].size, DASH);
});

test("the linux journal row shows the journal the platform catalogue pins, which is what install.sh installs", async (t) => {
  // Between a journal publish and the catalogue recut, the journal's own
  // pointer is ahead; the installer still installs the catalogue's pin.
  const routes = healthyRoutes();
  routes[`${ORIGIN}/solstone-journal/release/latest`] = () => new Response("version=7.5.6\n");
  const reads = [];
  stubFetch(t, routes, (url) => reads.push(url));
  const res = await getIndex();
  assert.equal(res.headers.get("cache-control"), "public, max-age=300");
  const table = rows(await res.text());
  assert.match(table[ROW.linuxJournal].version, />7\.5\.5</);
  assert.doesNotMatch(table[ROW.linuxJournal].version, /7\.5\.6/);
  assert.match(table[ROW.linuxApp].version, />7\.6\.6</);
  assert.deepEqual(reads.filter((url) => url === FEEDS.linuxJournal || url === CATALOGUE), [FEEDS.linuxJournal, CATALOGUE]);
  assert.ok(!reads.some((url) => url.includes("/solstone-linux/release/latest")));
});

test("a missing or invalid desktop pin leaves the valid journal row alone", async (t) => {
  const routes = healthyRoutes();
  stubFetch(t, routes);
  for (const value of [undefined, ["7.6.6"], "7.6", "7.6.6.6", "7.6.6<script>"]) {
    const catalogue = JSON.parse(platformCatalogue("7.5.5"));
    catalogue.components.desktop.version = value;
    routes[CATALOGUE] = () => Response.json(catalogue);
    const res = await getIndex();
    assert.equal(res.headers.get("cache-control"), "no-store");
    const table = rows(await res.text());
    assert.match(table[ROW.linuxJournal].version, />7\.5\.5</);
    assert.match(table[ROW.linuxApp].version, DASH);
  }
});

test("a schema 1 catalogue at a bare coordinate is read too", async (t) => {
  const routes = healthyRoutes();
  routes[FEEDS.linuxJournal] = () => new Response("7.5.4\n");
  routes[`${ORIGIN}/solstone/release/7.5.4/platform.json`] = () =>
    new Response(JSON.stringify({ schema_version: 1, lane: "release", version: "7.5.4", components: { journal: { version: "7.5.4" } } }));
  stubFetch(t, routes);
  const table = rows(await (await getIndex()).text());
  assert.match(table[ROW.linuxJournal].version, />7\.5\.4</);
});

test("a catalogue install.sh would refuse, or a coordinate that isn't one, leaves the linux journal a dash", async (t) => {
  const cases = [
    ["a catalogue naming another revision", { [CATALOGUE]: () => new Response(platformCatalogue("7.5.5", { revision: 3 })) }],
    ["a catalogue naming another version", { [CATALOGUE]: () => new Response(platformCatalogue("7.5.5", { version: "7.5.4" })) }],
    ["a catalogue that isn't JSON", { [CATALOGUE]: () => new Response("<html>") }],
    ["a revised catalogue whose version isn't its journal's", { [CATALOGUE]: () => new Response(platformCatalogue("7.5.4")) }],
    ["a journal pin that isn't a plain version", { [CATALOGUE]: () => new Response(platformCatalogue('7.5.5"><script>')) }],
    ["a pointer in the per-product shape", { [FEEDS.linuxJournal]: () => new Response("version=7.5.5\n") }],
    ["a pointer that would leave the release prefix", { [FEEDS.linuxJournal]: () => new Response("../../x\n") }],
  ];
  const routes = {};
  stubFetch(t, routes);
  for (const [label, override] of cases) {
    for (const key of Object.keys(routes)) delete routes[key];
    Object.assign(routes, healthyRoutes(), override);
    const res = await getIndex();
    assert.equal(res.headers.get("cache-control"), "no-store", label);
    const html = await res.text();
    assert.doesNotMatch(html, /<script>/, label);
    const table = rows(html);
    assert.match(table[ROW.linuxJournal].version, DASH, label);
    assert.match(table[ROW.linuxApp].version, DASH, label);
  }
});

test("a feed value that isn't a plain version never reaches the page", async (t) => {
  const routes = healthyRoutes();
  routes[FEEDS.macApp] = () =>
    new Response(appcast("<img src=x onerror=alert(1)>", `${ORIGIN}/a.dmg`, 11_000_000, SIG_APP));
  routes[FEEDS.winApp] = () => new Response(velopack('1.0.0"><script>'));
  stubFetch(t, routes);
  const html = await (await getIndex()).text();
  assert.doesNotMatch(html, /onerror|<script>/);
  const table = rows(html);
  assert.match(table[ROW.macApp].version, DASH);
  assert.match(table[ROW.winApp].version, DASH);
});

test("the feeds are read at the same time, not one after another", async (t) => {
  // Hold every first read until all feeds have been asked for. Read one
  // after another, the first would wait forever; the fallback releases it so a
  // failure reads as a failed assertion rather than a hung test.
  const firstReads = new Set(Object.values(FEEDS));
  const seen = new Set();
  let release;
  const allAsked = new Promise((resolve) => {
    release = resolve;
  });
  let timedOut = false;
  const fallback = setTimeout(() => {
    timedOut = true;
    release();
  }, 2000);
  t.after(() => clearTimeout(fallback));
  let reachedTogether = false;
  stubFetch(t, healthyRoutes(), async (url) => {
    if (!firstReads.has(url)) return;
    seen.add(url);
    if (seen.size === firstReads.size && !timedOut) {
      reachedTogether = true;
      release();
    }
    await allAsked;
  });
  const res = await getIndex();
  assert.equal(res.status, 200);
  assert.ok(reachedTogether, "the feeds were read one after another");
});

test("the page template: no timer, no scripted navigation, nothing loaded from elsewhere", async () => {
  const html = await template();
  assert.doesNotMatch(html, /setTimeout|setInterval|location\.href\s*=|location\.assign|location\.replace|http-equiv="refresh"/i);
  const scripts = [...html.matchAll(/<script\b[^>]*>/g)].map(([tag]) => tag.replace(/\?v=[0-9a-f]+/, ""));
  assert.deepEqual(scripts, ['<script src="/static/site.js" defer>', '<script src="/static/sunarc.js" defer>']);
  for (const [, url] of html.matchAll(/<(?:link|script|img)\b[^>]*\b(?:href|src)="([^"]+)"/g)) {
    if (url.startsWith("https://solstone.app/")) continue; // canonical and og URLs name this site
    assert.ok(url.startsWith("/"), `${url} is loaded from another host`);
  }
  for (const [, path] of html.matchAll(/(?:src|href)="(\/static\/[^"?]+)(?:\?v=[0-9a-f]+)?"/g)) {
    await readFile(new URL(`../public${path}`, import.meta.url));
  }
});

test("every slot the template carries is one the worker fills, and the reverse", async () => {
  const html = await template();
  const inPage = new Set([...html.matchAll(/<!--slot ([a-z0-9-]+)-->/g)].map(([, name]) => name));
  const source = await readFile(new URL("../worker.js", import.meta.url), "utf8");
  const filler = source.slice(source.indexOf("async function downloadIndexSlots"), source.indexOf("async function windowsSetupFacts"));
  const inWorker = new Set([...filler.matchAll(/fill\(\s*"([a-z0-9-]+)"/g)].map(([, name]) => name));
  assert.ok(inPage.size > 0);
  assert.deepEqual([...inPage].sort(), [...inWorker].sort());
});

test("each product links its own download page, and the old index URLs still arrive here", async (t) => {
  stubFetch(t, healthyRoutes());
  const table = rows(await (await getIndex()).text());
  const linked = table.map((row) => row.product.match(/href="([^"]+)"/)?.[1] ?? null);
  assert.deepEqual(linked, [
    "/download/macos",
    "/download/journal",
    "/download/mac",
    "/download/windows",
    "/download/journal/windows",
    "/download/journal/windows",
    "/install#linux",
    "/install#connect-linux",
    "/download/android",
    null,
  ]);

  const redirectEnv = { ASSETS: { fetch: () => assert.fail("a redirect must not read an asset") } };
  for (const path of ["/observers", "/downloads"]) {
    const res = await worker.fetch(new Request(`https://solstone.app${path}`), redirectEnv);
    assert.equal(res.status, 301, path);
    assert.equal(res.headers.get("location"), "https://solstone.app/download", path);
  }
});

test("a mac app's digest is shown only when the image record names the file its feed serves", async (t) => {
  const routes = healthyRoutes();
  routes[FEEDS.macApp] = () => new Response(appcast("7.1.2", `${ORIGIN}/solstone-macos/releases/v7.1.2/solstone-7.1.2.dmg`, 11_000_000, SIG_APP), { status: 200 });
  stubFetch(t, routes);
  const res = await getIndex();
  const table = rows(await res.text());
  assert.ok(!table[ROW.macApp]["check it"].includes(APP_SHA), "a record for an older image is not this download's digest");
  assert.equal(res.headers.get("cache-control"), "no-store");
});
