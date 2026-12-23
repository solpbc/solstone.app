import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';

const read = file => readFileSync(new URL('../account/policy/' + file, import.meta.url));

// Ask the same classifier the Worker runs. A translation must round-trip
// as a valid display label before it can become an exact match.
function classify(input) {
  const raw = Buffer.from(input);
  if (raw.length > 1024) return {};
  const wasm = new WebAssembly.Instance(policyModule).exports;
  const offset = wasm.buffer();
  new Uint8Array(wasm.memory.buffer, offset, raw.length).set(raw);
  const length = wasm.classify(raw.length, false);
  return JSON.parse(Buffer.from(wasm.memory.buffer, offset, length).toString());
}
const policyModule = new WebAssembly.Module(read('policy.wasm'));

// Use current cells before the UI's English fallback. A handle is checked
// against every released language, regardless of the caller's locale.
export function handleRules({ messages }, locales) {
  function labels(key, standalone = []) {
    const id = 'account.handles.' + key;
    const message = messages.find(m => m.id === id);
    const values = new Set();
    for (const locale of locales) {
      const cell = message?.translations.find(t => t.locale === locale);
      if (!cell) throw new Error(`Missing or stale ${id} for ${locale}`);
      const [{ pattern }] = cell.branches;
      if (cell.branches.length !== 1 || pattern.length !== 1 || pattern[0].kind !== 'text') {
        throw new Error(`Expected plain text for ${id} in ${locale}`);
      }
      for (const label of pattern[0].value.split(', ')) {
        if (standalone.includes(label)) continue;
        const input = key === 'brand' ? 'solstone' + label : label;
        if (!/^[\p{L}][\p{L}\p{M}]+$/u.test(label) || classify(input).display !== input) {
          throw new Error(`Invalid whole label for ${id} in ${locale}: ${label}`);
        }
        values.add(label);
      }
    }
    return [...values].sort();
  }

  const roles = labels('roles');
  const brand = labels('brand', roles);
  const blocked = labels('blocked');
  const digest = createHash('sha256').update(JSON.stringify([roles, brand, blocked])).digest('hex');
  return [
    '// Generated from solstone.app i18n/catalog by node i18n/update.mjs --write. Do not edit.',
    `const VERSION: &str = "1.0.2+${digest.slice(0, 16)}";`,
    `const ROLES: &[&str] = &${JSON.stringify(roles)};`,
    `const BRAND_ROLES: &[&str] = &${JSON.stringify(brand)};`,
    `const BLOCKED: &[&str] = &${JSON.stringify(blocked)};\n`,
  ].join('\n');
}

export function checkPolicy(rules, journal) {
  const { version } = classify('');
  if (!version || !rules.includes(`const VERSION: &str = "${version}";`)) {
    throw new Error('Rebuild account/policy/policy.wasm from the current handle rules');
  }
  if (journal) {
    const src = journal + '/core/crates/solstone-core-journal-cli/src/';
    const body = bytes => bytes.toString().slice(bytes.indexOf(10) + 1);
    if (rules !== readFileSync(src + 'pds_labels.inc', 'utf8') ||
        body(read('src/policy.rs')) !== body(readFileSync(src + 'pds_policy.rs')) ||
        !read('cases.json').equals(readFileSync(journal + '/core/contracts/pds-handle-cases.json'))) {
      throw new Error('Journal handle rules, classifier or cases differ from account policy');
    }
  }
}
