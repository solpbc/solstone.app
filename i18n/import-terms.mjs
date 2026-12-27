// Put one language's approved services Terms into the catalog. See README.md.
import { catalogFile, readRows } from './rows.mjs';
import { termsFtl } from './terms.mjs';

const [locale, rowsFile, notice, ...extra] = process.argv.slice(2);
if (!notice || extra.length) throw new Error('Usage: node i18n/import-terms.mjs <locale> <rows.jsonl> <notice line>');

const file = catalogFile(locale, 'app-terms.ftl');
const rows = readRows(rowsFile);
file.write(termsFtl({ source: file.source, slots: file.slots, existing: file.elsewhere, rows, notice }));
console.log(`${locale}: ${rows.length} Terms messages and the notice line. Next: node i18n/update.mjs --write`);
