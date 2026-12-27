import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { TERMS_LOCALES, WITHDRAWAL_LOCALES } from '../i18n/generated/terms-locales.mjs';
import { messages, rowsFtl } from '../i18n/rows.mjs';
import { cancelMessages, checkoutMessages, contractLocales, TERMS_NOTICE, WITHDRAWAL_NOTICE, termsFtl, termsLocales, withdrawalLocales } from '../i18n/terms.mjs';
import { noticeId, STRIPE_LOCALES } from '../i18n/contracts.mjs';
import { PACKAGED_LOCALES, withRequestLocale } from '../i18n/account.mjs';
import { checkoutDisclosure, CHECKOUT_SUBMIT_TEXT_LIMIT } from '../account/src/stripe.js';
import { sppPlanTerms } from '../account/src/spp-service.js';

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

// Any message added to the withdraw step sends a language back to English until it's translated.
test('a language whose shorter notice is in the catalog is served the withdraw step', () => {
  const translations = new URL('../i18n/catalog/translations/', import.meta.url);
  const imported = readdirSync(translations).filter((locale) => readdirSync(new URL(`${locale}/`, translations))
    .some((file) => messages(readFileSync(new URL(`${locale}/${file}`, translations), 'utf8')).has(WITHDRAWAL_NOTICE))).sort();
  assert.deepEqual([...WITHDRAWAL_LOCALES], imported);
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
  const ready = (rows) => withdrawalLocales({ source_locale: 'en-US', messages: rows }, ['es-419']).complete;
  assert.deepEqual(ready(messages), ['es-419']);
  const oldNotice = messages.find(({ id }) => id === TERMS_NOTICE);
  assert.deepEqual(ready(messages.map((row) => row.id === WITHDRAWAL_NOTICE
    ? { ...row, translations: oldNotice.translations } : row)), []);
  for (const missing of ids) {
    assert.deepEqual(ready(messages.map((row) => row.id === missing ? { ...row, translations: [] } : row)), [], missing);
  }
  assert.deepEqual(ready(messages.filter(({ id }) => id !== WITHDRAWAL_NOTICE)), []);

  // Every language has the back label. Only one with the notice was meant to have the step.
  const partial = (id) => withdrawalLocales({
    source_locale: 'en-US', messages: messages.map((row) => (row.id === id ? { ...row, translations: [] } : row)),
  }, ['es-419']).partial.map(({ locale, have, need }) => [locale, have, need]);
  assert.deepEqual(partial('account.withdrawal.receipt.renewed'), [['de', 6, 7], ['es-419', 6, 7]]);
  assert.deepEqual(partial(WITHDRAWAL_NOTICE), []);
});

test('a set of approved rows goes in against today\'s English, and never loses a message', () => {
  const source = messages('a.agree = you agree to the { $slot-1 }terms{ $slot-2 }.\na.mail = { $slot-1 }*sent.** { $slot-2 }.\na.back = back\n');
  const agree = { id: 'a.agree', en: source.get('a.agree'), tr: 'aceptas los { $slot-1 }términos{ $slot-2 }.' };
  const mail = { id: 'a.mail', en: source.get('a.mail'), tr: '{ $slot-1 }*enviado.** { $slot-2 }.' };
  const back = { id: 'a.back', en: 'back', tr: 'atrás' };
  const slots = (id) => (id === 'a.agree' ? { 'slot-1': '[1]', 'slot-2': '[2]' } : { 'slot-1': '*', 'slot-2': '{{when}}' });
  const run = (change = {}) => rowsFtl({
    source, slots, elsewhere: messages('a.back = atrás\n'), previous: new Map(), rows: [agree, mail, back], ...change,
  });
  // A message the language has in another file stays there.
  const ftl = `a.agree = ${agree.tr}\n\na.mail = ${mail.tr}\n`;
  assert.equal(run(), ftl);
  assert.equal(run({ previous: messages('a.agree = otra cosa\n\na.mail = otra cosa\n') }), ftl);

  const refuses = (change, message) => assert.throws(() => run(change), message);
  refuses({ previous: messages('a.agree = x\n\na.old = y\n') }, /has 1 more: a\.old/);
  refuses({ elsewhere: messages('a.back = volver\n') }, /Another file has different text/);
  refuses({ rows: [agree, agree] }, /Repeated/);
  refuses({ rows: [{ ...back, id: 'a.none' }] }, /Not in the English/);
  refuses({ rows: [{ ...agree, en: 'you agree' }] }, /The English has changed/);
  refuses({ rows: [{ ...back, tr: 'atrás\nvolver' }] }, /Expected one line of text/);
  refuses({ rows: [{ ...agree, tr: 'aceptas los { $slot-2 }términos{ $slot-1 }.' }] }, /open and close/);
  refuses({ rows: [{ ...mail, tr: '{ $slot-1 }*enviado. { $slot-2 }.' }] }, /bold mark/);
});

test('one missing translation withholds its step and leaves the other complete steps available', () => {
  for (const w of [true, false]) {
    const notice = (c, p) => noticeId(w, c, p);
    const ids = new Set([...cancelMessages, ...checkoutMessages,
      notice(false, false), notice(true, false), notice(false, true), notice(true, true)]);
    const run = (locale, missing, duplicate) => {
      const messages = [...ids].map((id) => ({
        id, translations: id === missing ? [] : [{ locale, branches: id === duplicate ? notice(false, false) : id }],
      }));
      return contractLocales({ messages }, [locale], w ? [locale] : []);
    };
    for (const locale of PACKAGED_LOCALES.filter((item) => item !== 'en-US')) {
      const checkout = ['hi', 'te', 'my'].includes(locale) ? [] : [locale];
      assert.deepEqual(run(locale), { cancel: [locale], checkout });
    }
    const es = ['es-419'];
    for (const id of ids) {
      if (id === notice(false, false)) continue;
      const cancel = cancelMessages.includes(id) || id === notice(true, false) ? [] : es;
      const checkout = checkoutMessages.includes(id) || id === notice(false, true) || id === notice(true, true) ? [] : es;
      assert.deepEqual(run(es[0], id), { cancel, checkout }, id);
    }
    assert.deepEqual(run(es[0], null, notice(true, true)), { cancel: es, checkout: [] });
  }
});

test('the expanded Checkout disclosures fit Stripe even when only the quoted buttons change language', () => {
  assert.equal(STRIPE_LOCALES['zh-Hans'], 'zh');
  for (const locale of PACKAGED_LOCALES) withRequestLocale({ locale }, () => {
    const submit = checkoutDisclosure({ rules: true, withdrawal: true });
    const after = sppPlanTerms({ SPP_PLAN_TERMS: 'account.checkout.yourplancoversonejournalandevery' });
    for (const [field, text] of Object.entries({ submit, after })) {
      assert.ok(text.length > 0 && text.length <= CHECKOUT_SUBMIT_TEXT_LIMIT, locale + ' ' + field + ' length ' + text.length);
      assert.doesNotMatch(text, /\{\{/);
    }
  });
});
