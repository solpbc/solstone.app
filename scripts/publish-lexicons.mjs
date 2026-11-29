// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 sol pbc

import { readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const lexRoot = join(root, "lexicons", "app", "solstone");

const pds = process.env.LEXICON_AUTHORITY_PDS;
const handle = process.env.LEXICON_AUTHORITY_HANDLE;
const password = process.env.LEXICON_AUTHORITY_PASSWORD;

if (!pds || !handle || !password) {
  console.error(
    "Usage: LEXICON_AUTHORITY_PDS=https://... LEXICON_AUTHORITY_HANDLE=... LEXICON_AUTHORITY_PASSWORD=... node scripts/publish-lexicons.mjs",
  );
  process.exit(1);
}

function walk(dir) {
  const out = [];
  for (const name of readdirSync(dir).sort()) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) {
      out.push(...walk(full));
    } else if (name.endsWith(".json")) {
      out.push(full);
    }
  }
  return out;
}

async function xrpc(path, { method = "GET", token, body } = {}) {
  const headers = {};
  if (token) headers.authorization = `Bearer ${token}`;
  if (body !== undefined) headers["content-type"] = "application/json";
  const res = await fetch(`${pds.replace(/\/$/, "")}/xrpc/${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  if (!res.ok) {
    throw new Error(`${path} failed (${res.status}): ${text}`);
  }
  return text ? JSON.parse(text) : {};
}

const session = await xrpc("com.atproto.server.createSession", {
  method: "POST",
  body: { identifier: handle, password },
});

const files = walk(lexRoot);
for (const file of files) {
  const doc = JSON.parse(readFileSync(file, "utf8"));
  const record = { $type: "com.atproto.lexicon.schema", ...doc };
  const out = await xrpc("com.atproto.repo.putRecord", {
    method: "POST",
    token: session.accessJwt,
    body: {
      repo: session.did,
      collection: "com.atproto.lexicon.schema",
      rkey: doc.id,
      validate: false,
      record,
    },
  });
  console.log(`Published ${doc.id} -> ${out.uri} (${out.cid})`);
}
