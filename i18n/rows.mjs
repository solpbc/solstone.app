// What the two imports share: checking one approved row, and putting a file of them in the catalog.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const catalog = fileURLToPath(new URL('catalog', import.meta.url));

// The one-line messages of an FTL file, by id.
export function messages(ftl) {
  return new Map([...ftl.matchAll(/^(\S+) = (.*)$/gm)].map(([, id, text]) => [id, text]));
}

// `slots` gives a message's slot values by name.
export function checkRow({ id, en, tr }, english, slots) {
  if (en !== english) throw new Error(`The English has changed: ${id}`);
  if (typeof tr !== 'string' || !tr.trim() || tr.includes('\n')) throw new Error(`Expected one line of text: ${id}`);
  // Slots hold the page's tags as [1], [2] and so on: an odd one opens and the next closes it.
  const markers = [...tr.matchAll(/\{ \$(slot-\d+) \}/g)]
    .map(([, slot]) => /^\[(\d+)\]$/.exec(slots(id)[slot] ?? '')?.[1]).filter(Boolean).map(Number);
  if (markers.length % 2 || markers.some((n, i) => (i % 2 ? n !== markers[i - 1] + 1 : n % 2 !== 1))) {
    throw new Error(`Tags don't open and close in order: ${id}`);
  }
  // Mail marks bold with stars, and a lone one would be shown.
  if (tr.split('*').length !== en.split('*').length) throw new Error(`A bold mark is missing or extra: ${id}`);
}

// The FTL for one set of rows. `elsewhere` holds the language's messages in its other files, and
// `previous` the ones this file has now. A message it has elsewhere stays there.
export function rowsFtl({ source, slots, elsewhere, previous, rows }) {
  const seen = new Set();
  for (const row of rows) {
    if (!source.has(row.id)) throw new Error(`Not in the English: ${row.id}`);
    if (seen.has(row.id)) throw new Error(`Repeated: ${row.id}`);
    seen.add(row.id);
    checkRow(row, source.get(row.id), slots);
    if (elsewhere.has(row.id) && elsewhere.get(row.id) !== row.tr) throw new Error(`Another file has different text: ${row.id}`);
  }
  const dropped = [...previous.keys()].filter((id) => !seen.has(id));
  if (dropped.length) throw new Error(`The file has ${dropped.length} more: ${dropped.join(', ')}`);
  return rows.filter(({ id }) => !elsewhere.has(id)).map(({ id, tr }) => `${id} = ${tr}`).join('\n\n') + '\n';
}

// Each Worker has its own language list, so a message only takes a language its own Worker serves.
export function checkServed(locale, ids, bundlesOf, bundles) {
  for (const id of ids) {
    const own = bundlesOf(id);
    if (!own.some((bundle) => bundles[bundle]?.includes(locale))) throw new Error(`${own.join(', ')} does not serve ${locale}: ${id}`);
  }
}

// One file of a language's translations, ready to be replaced.
export function catalogFile(locale, file) {
  const pin = JSON.parse(readFileSync(new URL('compiler.json', import.meta.url), 'utf8'));
  const compiler = process.env.I18N_COMPILER;
  if (!compiler) throw new Error('Set I18N_COMPILER to the pinned i18n-catalog binary.');
  if (locale === 'en-US' || !Object.values(pin.bundles).some((locales) => locales.includes(locale))) throw new Error(`Not a translated language: ${locale}`);
  const directory = join(catalog, 'translations', locale);
  const target = join(directory, file);
  const previous = existsSync(target) ? readFileSync(target, 'utf8') : null;
  const meta = (id) => JSON.parse(readFileSync(join(catalog, 'meta', `${id}.json`), 'utf8'));
  return {
    source: readFileSync(join(catalog, 'source/en-US.ftl'), 'utf8'),
    slots: (id) => Object.fromEntries((meta(id).protected_slots ?? [])
      .map(({ name, value }) => [name, value])),
    elsewhere: readdirSync(directory).filter((name) => name !== file)
      .map((name) => readFileSync(join(directory, name), 'utf8')).join('\n'),
    previous: previous ?? '',
    write(ftl) {
      checkServed(locale, messages(ftl).keys(), (id) => meta(id).bundles, pin.bundles);
      const scratch = mkdtempSync(join(tmpdir(), 'catalog-ids-'));
      try {
        writeFileSync(target, ftl);
        const ids = join(scratch, 'ids');
        writeFileSync(ids, [...messages(ftl).keys()].join('\n') + '\n');
        execFileSync(compiler, ['lock', catalog, '--acknowledge', locale, '--ids-file', ids], { stdio: 'inherit' });
      } catch (error) {
        // The compiler refused a row. Put back what was there.
        if (previous !== null) writeFileSync(target, previous);
        else rmSync(target, { force: true });
        throw error;
      } finally {
        rmSync(scratch, { recursive: true, force: true });
      }
    },
  };
}

export function readRows(file) {
  return readFileSync(file, 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line));
}
