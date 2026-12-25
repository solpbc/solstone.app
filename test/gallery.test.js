// /gallery: indexable showcase with canonical, sitemap/llms/nav inclusion, while all hosted items and downloads stay noindex with zero external loads.
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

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

test("/gallery is indexable, canonical, and linked from sitemap, llms.txt, header nav, and footer while /gallery/items/* stays noindex", () => {
  assert.doesNotMatch(page, /<meta name="robots" content="noindex">/i);
  assert.match(page, /<link rel="canonical" href="https:\/\/solstone\.app\/gallery">/);
  assert.match(read("public/_headers"), /\/gallery\/items\/\*\n\s+X-Robots-Tag: noindex/);
  assert.doesNotMatch(read("public/_headers"), /^\/gallery\/\*\n\s+X-Robots-Tag: noindex/m);

  assert.match(read("scripts/gen-sitemap.mjs"), /\["\/gallery", "public\/gallery\.html"\]/);
  assert.match(read("public/sitemap.xml"), /<loc>https:\/\/solstone\.app\/gallery<\/loc>/);
  assert.match(read("public/llms.txt"), /\(https:\/\/solstone\.app\/gallery\)/);

  for (const p of ["public/index.html", "public/download.html", "public/features.html", "public/gallery.html", "public/brand.html", "releases.js"]) {
    const html = read(p);
    const header = html.split('<header class="site-header">')[1]?.split("</header>")[0];
    const footer = html.split('<footer class="site-footer">')[1];
    assert.ok(header, p);
    assert.ok(footer, p);
    assert.match(header, /href="\/gallery"/, p);
    assert.match(footer, /href="\/gallery"/, p);
  }
});

test("all 28 gallery entries, thumbnails, downloads, and interactive links resolve to real files", () => {
  const cards = [...page.matchAll(/class="gal-card"\s+data-id="(\d+)"/g)].map((m) => m[1]);
  assert.equal(cards.length, 28, `expected 28 gallery cards, got ${cards.length}`);

  const imgs = [...page.matchAll(/<img[^>]+src="(\/gallery\/thumbs\/[^"]+)"/g)].map((m) => m[1]);
  assert.equal(imgs.length, 28);
  for (const src of imgs) {
    const f = new URL(`public${src}`, root);
    assert.ok(existsSync(f) && statSync(f).size > 0, `missing thumb ${src}`);
  }

  const itemLinks = [...page.matchAll(/href="(\/gallery\/items\/[^"]+)"/g)].map((m) => m[1]);
  assert.ok(itemLinks.length >= 28);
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

test("/gallery and every hosted gallery HTML item load nothing from another origin, and every item carries noindex with zero sealed j# links", () => {
  const itemHtmlFiles = walkFiles(new URL("public/gallery/items/", root)).filter((u) => u.pathname.endsWith(".html"));
  assert.ok(itemHtmlFiles.length >= 34, `expected >=34 item HTML files, got ${itemHtmlFiles.length}`);

  for (const fileUrl of [new URL("public/gallery.html", root), ...itemHtmlFiles]) {
    const html = readFileSync(fileUrl, "utf8");
    const rel = fileUrl.pathname.split("/public/")[1];
    if (rel.startsWith("gallery/items/")) {
      assert.match(html, /<meta name="robots" content="noindex">/i, `${rel} missing noindex`);
    }
    assert.doesNotMatch(html, /go\.solstone\.app\/j#/, `${rel} has residual go.solstone.app/j# link`);

    const loads = [
      ...html.matchAll(/<(?:script|img|iframe|source|video|audio)\b[^>]*\bsrc="([^"]+)"/gi),
      ...html.matchAll(/<link\b[^>]*\bhref="([^"]+)"/gi),
    ]
      .filter((m) => (
        !/rel="canonical"/i.test(m[0]) &&
        !(/\brel="alternate"/i.test(m[0]) && /\bhreflang="[A-Za-z0-9-]+"/i.test(m[0]) && /\bhref="https:\/\/solstone\.app\//i.test(m[0]))
      ))
      .map((m) => m[1]);
    for (const url of loads) {
      assert.ok(!/^(https?:)?\/\//.test(url), `${rel} loads external asset ${url}`);
    }
  }
});

test("living-cells rewrites all window.JOURNAL link fields to /app/... with zero leftover bare link tokens", () => {
  const html = read("public/gallery/items/living-cells/index.html");
  const m = html.match(/window\.JOURNAL\s*=\s*(\{[\s\S]*?\});\s*<\/script>/);
  assert.ok(m, "living-cells missing window.JOURNAL");
  const journal = JSON.parse(m[1]);
  assert.equal(journal.linkPrefix, "https://read.williams-journal.org");

  const checkLink = (val, label) => {
    if (!val) return;
    assert.ok(val.startsWith("/app/"), `${label} not rewritten to /app/...: ${val}`);
  };
  for (const [i, p] of journal.people.entries()) checkLink(p[3], `people[${i}][3]`);
  for (const [i, a] of journal.acts.entries()) checkLink(a[9], `acts[${i}][9]`);
  for (const [d, dv] of Object.entries(journal.days)) {
    checkLink(dv.l, `days.${d}.l`);
    for (const [qi, q] of (dv.q || []).entries()) checkLink(q[1], `days.${d}.q[${qi}][1]`);
  }
  for (const [i, ph] of journal.photos.entries()) checkLink(ph[4], `photos[${i}][4]`);
  for (const [i, n] of journal.notes.entries()) checkLink(n[4], `notes[${i}][4]`);
  for (const [i, c] of journal.calls.entries()) checkLink(c[5], `calls[${i}][5]`);

  const bareToken = /^A[A-Za-z0-9_-]{30,130}$/;
  const scan = (val, path) => {
    if (typeof val === "string") {
      assert.ok(!bareToken.test(val), `residual bare link token at ${path}`);
    } else if (Array.isArray(val)) {
      for (let i = 0; i < val.length; i++) {
        if (path === "photos" && Array.isArray(val[i])) {
          for (let j = 0; j < val[i].length; j++) {
            if (j === 7) continue;
            scan(val[i][j], `photos[${i}][${j}]`);
          }
        } else {
          scan(val[i], `${path}[${i}]`);
        }
      }
    } else if (val && typeof val === "object") {
      for (const [k, v] of Object.entries(val)) scan(v, path ? `${path}.${k}` : k);
    }
  };
  scan(journal, "");
});

test("no file of any gallery item holds a private journal link, whatever its type", () => {
  const files = walkFiles(new URL("public/gallery/items/", root));
  assert.ok(files.some((u) => u.pathname.endsWith("/my-2025-stitched/days.json")));
  for (const fileUrl of files) {
    assert.ok(!readFileSync(fileUrl).includes("go.solstone.app"), `${fileUrl.pathname.split("/public/")[1]} has a go.solstone.app link`);
  }
});

test("my-2025-stitched has every day of 2025 once, in order, each linked to its own day", () => {
  const days = JSON.parse(read("public/gallery/items/my-2025-stitched/days.json"));
  assert.equal(days.length, 365);
  for (const [i, day] of days.entries()) {
    const date = new Date(Date.UTC(2025, 0, 1 + i)).toISOString().slice(0, 10);
    assert.equal(day.d, date);
    assert.equal(day.u, `https://read.williams-journal.org/app/activities/${date.replaceAll("-", "")}`);
  }
});

test("a failed clipboard and fallback leave the prompt selectable with accurate feedback", async () => {
  for (const outcome of ["reject", "throw", "success"]) {
    const status = {}, live = {}, toggle = { setAttribute() {} };
    const preview = { classList: { toggle(_, open) { preview.open = open; } }, focus() {} };
    const button = {
      dataset: { copyPrompt: "one:0" }, focus() {},
      closest: selector => selector === "button" ? button : card,
      classList: { add() {}, remove() {} },
    };
    const tray = {
      querySelector: selector => ({
        "[data-copy-prompt]": button, "[data-toggle-prompt]": toggle,
        ".gal-manual": status, ".gal-prompt-preview": preview,
      })[selector],
      querySelectorAll: () => [],
    };
    const card = {
      dataset: { id: "one" },
      querySelector: selector => selector === ".gal-prompt-mount" ? { querySelector: () => tray } : tray.querySelector(selector),
    };
    let click, selected, copied;
    const gallery = {
      dataset: { lManual: "manual" },
      querySelectorAll: selector => selector === ".gal-card" ? [card] : [],
      addEventListener: (_, handler) => { click = handler; },
    };
    const document = {
      getElementById: id => ({ "gal-root": gallery, "gal-live": live })[id],
      activeElement: button, body: { appendChild() {} },
      createElement: () => ({ style: {}, select() {}, remove() {} }),
      execCommand() { if (outcome === "throw") throw Error(); return false; },
    };
    const clipboard = {
      writeText(text) {
        if (outcome === "reject") return Promise.reject(Error());
        if (outcome === "throw") throw Error();
        copied = text;
      },
    };
    vm.runInNewContext(read("public/static/gallery.js"), {
      document, navigator: { clipboard }, location: { search: "" }, URLSearchParams,
      window: { addEventListener() {}, getSelection: () => ({ selectAllChildren(node) { selected = node; } }) },
      fetch: async () => ({ json: async () => ({ one: [{ text: "example" }] }) }),
      clearTimeout, setTimeout() {},
    });
    await new Promise(resolve => setImmediate(resolve));
    click({ target: button });
    await new Promise(resolve => setImmediate(resolve));
    if (outcome === "success") {
      assert.equal(copied, "example");
      assert.equal(live.textContent, "copied");
    } else {
      assert.equal(status.textContent, "manual");
      assert.equal(preview.open, true);
      assert.equal(selected, preview);
      assert.notEqual(live.textContent, "copied");
    }
  }
});
