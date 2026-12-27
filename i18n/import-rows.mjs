// Put one language's approved rows for a set of messages into its own catalog file. See README.md.
import { catalogFile, messages, readRows, rowsFtl } from './rows.mjs';

const [locale, name, rowsFile, ...extra] = process.argv.slice(2);
if (!rowsFile || extra.length || !/^app-[a-z]+\.ftl$/.test(name)) {
  throw new Error('Usage: node i18n/import-rows.mjs <locale> <app-set.ftl> <rows.jsonl>');
}

const file = catalogFile(locale, name);
const rows = readRows(rowsFile);
const ftl = rowsFtl({
  source: messages(file.source), slots: file.slots, elsewhere: messages(file.elsewhere), previous: messages(file.previous), rows,
});
file.write(ftl);
console.log(`${locale}: ${messages(ftl).size} of ${rows.length} rows in ${name}, the rest already there. Next: node i18n/update.mjs --write`);
