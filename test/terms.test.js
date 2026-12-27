import assert from 'node:assert/strict';
import { existsSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { TERMS_LOCALES } from '../i18n/generated/terms-locales.mjs';
import { TERMS_NOTICE, WITHDRAWAL_NOTICE, termsFtl, termsLocales, withdrawalLocales } from '../i18n/terms.mjs';

test('a language has the Terms only when every message and the notice line are translated', () => {
  const rows = {
    'account.terms.one': ['aa', 'bb', 'cc', 'dd'],
    'account.terms.two': ['aa', 'cc'],
    [TERMS_NOTICE]: ['aa', 'bb'],
    'account.portal.other': ['aa', 'bb', 'cc', 'dd', 'ee'],
  };
  const messages = Object.entries(rows).map(([id, locales]) => ({
    id, translations: ['en-US', ...locales].map((locale) => ({ locale })),
  }));
  assert.deepEqual(termsLocales({ source_locale: 'en-US', messages }), {
    complete: ['aa'],
    partial: [
      { locale: 'bb', have: 2, need: 3 },
      { locale: 'cc', have: 2, need: 3 },
      { locale: 'dd', have: 1, need: 3 },
    ],
  });
});

test('a language whose Terms are in the catalog is served them', () => {
  const translations = new URL('../i18n/catalog/translations/', import.meta.url);
  const imported = readdirSync(translations)
    .filter((locale) => existsSync(new URL(`${locale}/app-terms.ftl`, translations))).sort();
  assert.deepEqual([...TERMS_LOCALES], imported);
});

test('the import takes the whole document against today\'s English, or nothing', () => {
  const source = 'account.terms.one = { $slot-1 }You can cancel.{ $slot-2 } See { $slot-3 }the page{ $slot-4 }.\n'
    + 'account.terms.two = 14. { $slot-1 }\naccount.portal.other = not the Terms\n';
  const one = {
    id: 'account.terms.one',
    en: '{ $slot-1 }You can cancel.{ $slot-2 } See { $slot-3 }the page{ $slot-4 }.',
    tr: 'Na { $slot-3 }página{ $slot-4 }: { $slot-1 }pode cancelar.{ $slot-2 }',
  };
  const same = { id: 'account.terms.two', en: '14. { $slot-1 }', tr: '14. { $slot-1 }' };
  const slots = (id) => (id === one.id
    ? { 'slot-1': '[1]', 'slot-2': '[2]', 'slot-3': '[3]', 'slot-4': '[4]' }
    : { 'slot-1': 'solstone.me' });
  const run = (change = {}) => termsFtl({
    source, slots, existing: 'account.portal.english.notice = os termos em inglês\n', rows: [one, same], notice: 'o resto em inglês', ...change,
  });
  assert.equal(run(), `${TERMS_NOTICE} = o resto em inglês\n\naccount.terms.one = ${one.tr}\n\naccount.terms.two = 14. { $slot-1 }\n`);

  const refuses = (change, message) => assert.throws(() => run(change), message);
  refuses({ rows: [one] }, /Missing 1: account\.terms\.two/);
  refuses({ rows: [one, same, same] }, /Repeated/);
  refuses({ rows: [one, same, { ...same, id: 'account.portal.other' }] }, /Not a Terms message/);
  refuses({ rows: [{ ...one, en: 'You can cancel.' }, same] }, /The English has changed/);
  refuses({ rows: [{ ...one, tr: ' ' }, same] }, /Expected one line of text/);
  refuses({ rows: [{ ...one, tr: '{ $slot-2 }pode{ $slot-1 } { $slot-3 }na página{ $slot-4 }' }, same] }, /open and close/);
  refuses({ rows: [{ ...one, tr: '{ $slot-1 }pode{ $slot-3 } na { $slot-2 }página{ $slot-4 }' }, same] }, /open and close/);
  refuses({ rows: [{ ...one, tr: '{ $slot-1 }pode{ $slot-2 } { $slot-3 }na página' }, same] }, /open and close/);
  refuses({ notice: '' }, /Expected one line for the notice/);
  refuses({ notice: 'os termos em inglês' }, /already in use/);
});

test('withdrawal needs the whole set, the shorter notice and translated Terms', () => {
  const ids = [
    'account.portal.withdrawfromcontracthere2',
    'account.portal.confirmwithdrawal',
    'account.portal.wekeepyourencryptedbackupcopyfor',
    'account.withdrawal.terms',
    'account.withdrawal.receipt.renewed',
    'account.withdrawal.back',
    WITHDRAWAL_NOTICE,
  ];
  const messages = [...ids, TERMS_NOTICE].map((id) => ({
    id, translations: ['es-419', 'de'].map((locale) => ({ locale, branches: [{ pattern: [{ kind: 'text', value: id }] }] })),
  }));
  messages.push({ id: 'account.withdrawal.tickstartmyservicenowcontinue', translations: [] });
  const ready = (rows) => withdrawalLocales({ source_locale: 'en-US', messages: rows }, ['es-419']);
  assert.deepEqual(ready(messages), ['es-419']);
  const oldNotice = messages.find(({ id }) => id === TERMS_NOTICE);
  assert.deepEqual(ready(messages.map((row) => row.id === WITHDRAWAL_NOTICE
    ? { ...row, translations: oldNotice.translations } : row)), []);
  for (const missing of ids) {
    assert.deepEqual(ready(messages.map((row) => row.id === missing ? { ...row, translations: [] } : row)), [], missing);
  }
  assert.deepEqual(ready(messages.filter(({ id }) => id !== WITHDRAWAL_NOTICE)), []);
});
