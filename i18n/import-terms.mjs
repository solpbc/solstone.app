// Put one language's approved services Terms into the catalog. See README.md.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { TERMS_NOTICE, termsFtl } from './terms.mjs';

const FILE = 'app-terms.ftl';
const catalog = fileURLToPath(new URL('catalog', import.meta.url));
const pin = JSON.parse(readFileSync(new URL('compiler.json', import.meta.url), 'utf8'));
const [locale, rowsFile, notice, ...extra] = process.argv.slice(2);
const compiler = process.env.I18N_COMPILER;
if (!compiler) throw new Error('Set I18N_COMPILER to the pinned i18n-catalog binary.');
if (!notice || extra.length) throw new Error('Usage: node i18n/import-terms.mjs <locale> <rows.jsonl> <notice line>');
if (locale === 'en-US' || !pin.bundles.account.includes(locale)) throw new Error(`Not a translated language: ${locale}`);

const directory = join(catalog, 'translations', locale);
const rows = readFileSync(rowsFile, 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line));
const ftl = termsFtl({
  source: readFileSync(join(catalog, 'source/en-US.ftl'), 'utf8'),
  slots: (id) => Object.fromEntries((JSON.parse(readFileSync(join(catalog, 'meta', `${id}.json`), 'utf8')).protected_slots ?? [])
    .map(({ name, value }) => [name, value])),
  existing: readdirSync(directory).filter((name) => name !== FILE)
    .map((name) => readFileSync(join(directory, name), 'utf8')).join('\n'),
  rows,
  notice,
});
const target = join(directory, FILE);
const previous = existsSync(target) ? readFileSync(target) : null;
const scratch = mkdtempSync(join(tmpdir(), 'terms-ids-'));
try {
  writeFileSync(target, ftl);
  const ids = join(scratch, 'ids');
  writeFileSync(ids, [TERMS_NOTICE, ...rows.map(({ id }) => id)].join('\n') + '\n');
  execFileSync(compiler, ['lock', catalog, '--acknowledge', locale, '--ids-file', ids], { stdio: 'inherit' });
} catch (error) {
  // The compiler refused a row. Put back what was there.
  if (previous) writeFileSync(target, previous);
  else rmSync(target, { force: true });
  throw error;
} finally {
  rmSync(scratch, { recursive: true, force: true });
}
console.log(`${locale}: ${rows.length} Terms messages and the notice line. Next: node i18n/update.mjs --write`);
