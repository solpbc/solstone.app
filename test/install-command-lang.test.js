import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import vm from "node:vm";

import { PACKAGED_LOCALES, websiteTextFor } from "../i18n/website.mjs";
import {
  installCommandLanguageActive,
  prefixInstallCommands,
} from "../scripts/install-command-lang.mjs";
import { buildDist, renderWebsiteFile } from "../scripts/render-website.mjs";

const root = new URL("../", import.meta.url);
const read = (rel) => readFileSync(new URL(rel, root), "utf8");

const PIPE = "https://solstone.app/install.sh | sh";
const MAC = `curl -fsSL ${PIPE} -s -- --components all`;
const LINUX = `curl -fsSL ${PIPE}`;
const DESKTOP = `curl -fsSL ${PIPE} -s -- --components desktop`;
const UPGRADE = `curl -fsSL ${PIPE} -s -- --upgrade --components tmux`;

function prefixed(command, locale) {
  return command.replace(PIPE, `https://solstone.app/install.sh | SOLSTONE_INSTALL_LANG=${locale} sh`);
}

function count(hay, needle) {
  let n = 0;
  let i = 0;
  while ((i = hay.indexOf(needle, i)) !== -1) {
    n += 1;
    i += needle.length;
  }
  return n;
}

function preText(html, id) {
  const match = html.match(new RegExp(`<pre id="${id}">([\\s\\S]*?)</pre>`));
  assert.ok(match, `missing pre #${id}`);
  return match[1];
}

function tail(command) {
  const at = command.lastIndexOf(" sh");
  assert.notEqual(at, -1, command);
  return command.slice(at + 3);
}

function page(locale, commandLanguageActive, explicit = true) {
  return renderWebsiteFile("install.html", {
    locale,
    explicit,
    packaged: PACKAGED_LOCALES,
    textFor: websiteTextFor,
    commandLanguageActive,
  });
}

function decode(text) {
  return text
    .replaceAll("&amp;", "&")
    .replaceAll("&lt;", "<")
    .replaceAll("&gt;", ">")
    .replaceAll("&quot;", "\"");
}

function element(spec = {}) {
  const listeners = {};
  return {
    id: spec.id || "",
    hash: spec.hash || "",
    hidden: spec.hidden ?? false,
    tabIndex: 0,
    textContent: spec.textContent || "",
    dataset: { ...(spec.dataset || {}) },
    attrs: {},
    classList: { add() {}, toggle() {}, contains() { return false; } },
    setAttribute(name, value) { this.attrs[name] = String(value); },
    getAttribute(name) { return Object.hasOwn(this.attrs, name) ? this.attrs[name] : null; },
    addEventListener(type, fn) { (listeners[type] ||= []).push(fn); },
    focus() {},
    querySelectorAll() { return []; },
    closest() { return null; },
    async click() {
      for (const fn of listeners.click || []) await fn();
    },
  };
}

// Loads the rendered page and runs its own inline script, then each copy click.
async function copiedCommands(html) {
  const script = html.match(/<script>([\s\S]*?)<\/script>/);
  assert.ok(script, "inline script");
  const pres = new Map();
  for (const match of html.matchAll(/<pre\b([^>]*)>([\s\S]*?)<\/pre>/g)) {
    const id = /id="([^"]+)"/.exec(match[1]);
    if (id) pres.set(id[1], decode(match[2]));
  }
  const buttons = [];
  const untouchedHidden = [];
  for (const match of html.matchAll(/<button\b[^>]*>/g)) {
    const tag = match[0];
    if (!tag.includes("copy-btn")) continue;
    const target = /data-target="([^"]+)"/.exec(tag);
    assert.ok(target, tag);
    untouchedHidden.push(tag.includes(" hidden") || tag.includes(" hidden="));
    buttons.push(element({
      hidden: true,
      dataset: { target: target[1] },
    }));
  }
  assert.ok(buttons.length >= 3, "copy buttons");
  assert.ok(untouchedHidden.every(Boolean), "a copy button is missing hidden in the HTML");

  const tabs = [
    ["macos", ""],
    ["linux", ""],
    ["windows", ""],
    ["ios", "connect"],
    ["android", "connect"],
    ["tmux", "connect"],
  ].map(([id, branch]) => element({
    id: `tab-${id}`,
    hash: `#${id}`,
    dataset: branch ? { branch } : {},
  }));
  const panels = ["macos", "linux", "windows", "ios", "android", "tmux"].map((id) => element({ id }));
  const nav = element();
  nav.querySelectorAll = (sel) => (sel === ".platform-link" ? tabs : []);
  const byId = new Map();
  for (const [id, text] of pres) {
    byId.set(id, element({ id, textContent: text }));
    byId.set(`${id}-status`, element({ id: `${id}-status` }));
  }
  for (const panel of panels) byId.set(panel.id, panel);

  const written = [];
  const context = vm.createContext({
    document: {
      body: element(),
      querySelector(sel) {
        if (sel === ".asks") return { ...element(), replaceChildren() {} };
        if (sel === ".setup") return element();
        if (sel === ".platform-nav") return nav;
        return null;
      },
      querySelectorAll(sel) {
        if (sel === ".platform-panel") return panels;
        if (sel === ".branch") return [];
        if (sel === ".copy-btn") return buttons;
        return [];
      },
      getElementById(id) { return byId.get(id) || null; },
      addEventListener() {},
    },
    navigator: {
      userAgent: "Linux",
      maxTouchPoints: 0,
      clipboard: {
        writeText(text) {
          written.push(text);
          return Promise.resolve();
        },
      },
    },
    location: { hash: "" },
    history: { pushState() {}, replaceState() {} },
    window: { addEventListener() {} },
  });
  vm.runInContext(script[1], context);
  assert.ok(buttons.every((button) => button.hidden === false), "script reveals copy buttons");
  for (const button of buttons) await button.click();
  return written;
}

test("the install-command switch is on and the renderer does not read the installer scripts", () => {
  assert.equal(installCommandLanguageActive, true);
  for (const rel of ["scripts/render-website.mjs", "scripts/install-command-lang.mjs"]) {
    const src = read(rel);
    assert.doesNotMatch(src, /readFileSync\([^)]*install\.sh/);
    assert.doesNotMatch(src, /public\/platform-install\.sh/);
  }
  const install = read("public/install.sh");
  const platform = read("public/platform-install.sh");
  assert.equal(install.includes("SOLSTONE_INSTALL_LANG"), true);
  assert.equal(platform.includes("SOLSTONE_INSTALL_LANG"), true);
});

test("with the switch off, every packaged install page keeps today's pipes", () => {
  assert.deepEqual([...PACKAGED_LOCALES].sort(), [
    "de", "en-US", "es-419", "fr", "hi", "id", "it", "ja", "ko", "mr", "my", "pt-BR", "te", "th", "vi", "zh-Hans",
  ]);
  for (const locale of PACKAGED_LOCALES) {
    const html = page(locale, false);
    assert.equal(html.includes("SOLSTONE_INSTALL_LANG"), false, locale);
    assert.equal(preText(html, "macos-commands"), MAC, locale);
    assert.equal(preText(html, "linux-commands"), LINUX, locale);
    assert.equal(preText(html, "linux-app-commands"), DESKTOP, locale);
    assert.equal(count(html, UPGRADE), 1, locale);
    assert.equal(html.includes("run this package command?"), false, locale);
    assert.equal(html.includes("installer-run-this-package-command-answer-or"), false, locale);
  }
  const bare = page("en-US", false, false);
  assert.equal(preText(bare, "linux-commands"), LINUX);
  assert.match(bare, /<html lang="en"/);
});

test("with the switch on, the prefix uses the packaged tag and leaves the bytes after sh", () => {
  for (const locale of PACKAGED_LOCALES) {
    const off = page(locale, false);
    const on = page(locale, true);
    assert.equal(on, prefixInstallCommands(off, locale), locale);
    assert.equal(prefixInstallCommands(on, locale), on, locale);
    assert.equal(count(on, prefixed(PIPE, locale)), 4, locale);
    assert.equal(preText(on, "macos-commands"), prefixed(MAC, locale), locale);
    assert.equal(preText(on, "linux-commands"), prefixed(LINUX, locale), locale);
    assert.equal(preText(on, "linux-app-commands"), prefixed(DESKTOP, locale), locale);
    assert.equal(tail(preText(on, "macos-commands")), tail(MAC), locale);
    assert.equal(tail(preText(on, "linux-commands")), tail(LINUX), locale);
    assert.equal(tail(preText(on, "linux-app-commands")), tail(DESKTOP), locale);
    assert.equal(count(on, prefixed(UPGRADE, locale)), 1, locale);
    assert.equal(tail(prefixed(UPGRADE, locale)), tail(UPGRADE), locale);
    assert.equal(preText(on, "linux-apt-commands"), preText(off, "linux-apt-commands"), locale);
    assert.equal(preText(on, "linux-dnf-commands"), preText(off, "linux-dnf-commands"), locale);
    assert.equal(preText(on, "linux-zypper-commands"), preText(off, "linux-zypper-commands"), locale);
    assert.equal(preText(on, "linux-repo-setup-commands"), preText(off, "linux-repo-setup-commands"), locale);
    assert.equal(on.includes("SOLSTONE_INSTALL_LANG="), true, locale);
    assert.equal(preText(on, "linux-apt-commands").includes("SOLSTONE_INSTALL_LANG"), false, locale);
  }

  const english = page("en-US", true, false);
  assert.match(english, /<html lang="en"/);
  assert.match(english, /SOLSTONE_INSTALL_LANG=en-US sh/);
  assert.equal(english.includes("SOLSTONE_INSTALL_LANG=en sh"), false);

  const chinese = page("zh-Hans", true);
  assert.match(chinese, /SOLSTONE_INSTALL_LANG=zh-Hans sh/);
  assert.equal(chinese.includes("SOLSTONE_INSTALL_LANG=zh-hans"), false);
  assert.match(chinese, /<html lang="zh-Hans"/);

  const sample = page("te", false);
  assert.equal(prefixInstallCommands(sample, "en"), sample);
  assert.equal(prefixInstallCommands(sample, "zh-hans"), sample);
  assert.equal(prefixInstallCommands(sample, "te-IN"), sample);
});

test("download targets, llms.txt, and the skill page stay unprefixed", async (t) => {
  for (const rel of ["download-mac.html", "download-macos.html", "download-journal.html"]) {
    const off = renderWebsiteFile(rel, {
      locale: "te",
      explicit: true,
      packaged: PACKAGED_LOCALES,
      textFor: websiteTextFor,
      commandLanguageActive: false,
    });
    const on = renderWebsiteFile(rel, {
      locale: "te",
      explicit: true,
      packaged: PACKAGED_LOCALES,
      textFor: websiteTextFor,
      commandLanguageActive: true,
    });
    assert.equal(on, off, rel);
  }
  const mac = renderWebsiteFile("download-mac.html", {
    locale: "te",
    explicit: true,
    packaged: PACKAGED_LOCALES,
    textFor: websiteTextFor,
  });
  const app = renderWebsiteFile("download-macos.html", {
    locale: "te",
    explicit: true,
    packaged: PACKAGED_LOCALES,
    textFor: websiteTextFor,
  });
  const journal = renderWebsiteFile("download-journal.html", {
    locale: "te",
    explicit: true,
    packaged: PACKAGED_LOCALES,
    textFor: websiteTextFor,
  });
  assert.match(mac, /href="\/download\/mac\/latest"/);
  assert.doesNotMatch(mac, /href="\/te\/download\/mac\/latest"/);
  assert.match(app, /href="\/download\/macos\/latest"/);
  assert.doesNotMatch(app, /href="\/te\/download\/macos\/latest"/);
  assert.match(journal, /href="\/download\/journal\/latest"/);
  assert.doesNotMatch(journal, /href="\/te\/download\/journal\/latest"/);

  const llms = read("public/llms.txt");
  const skill = read("public/.well-known/skills/default/SKILL.md");
  assert.ok(count(llms, PIPE) >= 1);
  assert.equal(llms.includes("SOLSTONE_INSTALL_LANG"), false);
  assert.ok(skill.includes(PIPE));
  assert.equal(skill.includes("SOLSTONE_INSTALL_LANG"), false);

  const dir = mkdtempSync(join(tmpdir(), "solstone-install-lang-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  await buildDist({ outDir: dir, commandLanguageActive: true });
  const distLlms = readFileSync(join(dir, "llms.txt"), "utf8");
  const distSkill = readFileSync(join(dir, ".well-known/skills/default/SKILL.md"), "utf8");
  const distTe = readFileSync(join(dir, "te/install.html"), "utf8");
  assert.equal(distLlms.includes("SOLSTONE_INSTALL_LANG"), false);
  assert.equal(distSkill.includes("SOLSTONE_INSTALL_LANG"), false);
  assert.match(distTe, /SOLSTONE_INSTALL_LANG=te sh/);
  assert.match(distTe, /href="\/download\/mac\/latest"|href="\/te\/download\/mac"/);
});

test("the page's copy click writes the pre text, and the unread HTML keeps hidden", async () => {
  for (const locale of PACKAGED_LOCALES) {
    for (const active of [false, true]) {
      const html = page(locale, active);
      for (const id of ["macos-commands", "linux-commands", "linux-app-commands"]) {
        const command = preText(html, id);
        assert.equal(html.includes(`<pre id="${id}">${command}</pre>`), true, `${locale} ${id}`);
      }
      const button = html.match(/<button\b[^>]*data-target="linux-commands"[^>]*>/);
      assert.ok(button, locale);
      assert.match(button[0], /\shidden[\s>]/);
      const written = await copiedCommands(html);
      assert.ok(written.includes(preText(html, "macos-commands")), `${locale} mac clipboard`);
      assert.ok(written.includes(preText(html, "linux-commands")), `${locale} linux clipboard`);
      assert.ok(written.includes(preText(html, "linux-app-commands")), `${locale} desktop clipboard`);
      if (active) {
        assert.ok(written.some((line) => line.includes(`SOLSTONE_INSTALL_LANG=${locale} sh`)), locale);
      } else {
        assert.equal(written.some((line) => line.includes("SOLSTONE_INSTALL_LANG")), false, locale);
      }
    }
  }
});
