import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import test from "node:test";

const root = new URL("../", import.meta.url);

function walkHtml(dirUrl) {
  const out = [];
  for (const entry of readdirSync(dirUrl, { withFileTypes: true })) {
    const child = new URL(entry.name + (entry.isDirectory() ? "/" : ""), dirUrl);
    if (entry.isDirectory()) out.push(...walkHtml(child));
    else if (entry.name.endsWith(".html")) out.push(child);
  }
  return out;
}

test("every i18n page template has well-formed single <head> and </head> tags", () => {
  const files = walkHtml(new URL("i18n/pages/", root));
  assert.ok(files.length >= 20, `expected >= 20 templates, got ${files.length}`);
  for (const url of files) {
    const html = readFileSync(url, "utf8");
    const rel = url.pathname.split("/i18n/pages/")[1];
    const opens = html.match(/<head(?:\s[^>]*)?>/gi) || [];
    const closes = html.match(/<\/head>/gi) || [];
    assert.equal(opens.length, 1, `${rel} has ${opens.length} <head> tags`);
    assert.equal(closes.length, 1, `${rel} has ${closes.length} </head> tags`);
  }
});
