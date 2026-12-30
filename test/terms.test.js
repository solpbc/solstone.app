import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import {
  CANCEL_LOCALES,
  CHECKOUT_LOCALES,
  RENEWAL_LOCALES,
  SITE_PRIVACY_ONLY_LOCALES,
  SITE_SOME_STEPS_LOCALES,
  TERMS_LOCALES,
  WITHDRAWAL_LOCALES,
} from '../i18n/generated/terms-locales.mjs';
import { checkServed, messages, rowsFtl } from '../i18n/rows.mjs';
import {
  cancelMessages,
  checkoutMessages,
  contractLocales,
  renewalMessages,
  SITE_PRIVACY_ONLY_NOTICE,
  SITE_SOME_STEPS_NOTICE,
  siteNoticeLocales,
  TERMS_NOTICE,
  WITHDRAWAL_NOTICE,
  termsFtl,
  termsLocales,
  withdrawalLocales,
} from '../i18n/terms.mjs';
import { noticeId, STRIPE_LOCALES } from '../i18n/contracts.mjs';
import { PACKAGED_LOCALES, renewalLocaleForStripe, SOURCE_LOCALE, withRequestLocale } from '../i18n/account.mjs';
import { renderCoolingOffNotice, renderRulesReminder } from '../account/src/renewal-notices.js';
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

test('a message only takes a language its own Worker serves', () => {
  const { bundles } = JSON.parse(readFileSync(new URL('../i18n/compiler.json', import.meta.url), 'utf8'));
  const bundlesOf = (id) => JSON.parse(readFileSync(new URL(`../i18n/catalog/meta/${id}.json`, import.meta.url), 'utf8')).bundles;
  const site = 'site.chrome.english.notice';
  const [terms] = readdirSync(new URL('../i18n/catalog/meta/', import.meta.url)).filter((name) => name.startsWith('account.terms.')).map((name) => name.slice(0, -5));
  // Vietnamese is on the site, and the portal answers it in English.
  assert.ok(bundles.website.includes('vi') && !bundles.account.includes('vi'));
  assert.doesNotThrow(() => checkServed('vi', [site], bundlesOf, bundles));
  assert.throws(() => checkServed('vi', [site, terms], bundlesOf, bundles), /account does not serve vi/);
  assert.doesNotThrow(() => checkServed('mr', [site, terms], bundlesOf, bundles));
  for (const locales of [TERMS_LOCALES, WITHDRAWAL_LOCALES, CANCEL_LOCALES, CHECKOUT_LOCALES, RENEWAL_LOCALES]) {
    assert.ok(locales.every((locale) => bundles.account.includes(locale)));
  }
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
    const ids = new Set([...cancelMessages, ...checkoutMessages, ...renewalMessages,
      notice(false, false), notice(true, false), notice(false, true), notice(true, true)]);
    const run = (locale, missing, duplicate) => {
      const messages = [...ids].map((id) => ({
        id, translations: id === missing ? [] : [{ locale, branches: id === duplicate ? notice(false, false) : id }],
      }));
      return contractLocales({ messages }, [locale], w ? [locale] : []);
    };
    for (const locale of PACKAGED_LOCALES.filter((item) => item !== 'en-US')) {
      const stripeSupported = ['hi', 'te', 'my', 'mr'].includes(locale) ? [] : [locale];
      assert.deepEqual(run(locale), { cancel: [locale], checkout: stripeSupported, renewal: stripeSupported });
    }
    const es = ['es-419'];
    for (const id of ids) {
      if (id === notice(false, false)) continue;
      const cancel = cancelMessages.includes(id) || id === notice(true, false) ? [] : es;
      const checkout = checkoutMessages.includes(id) || id === notice(false, true) || id === notice(true, true) ? [] : es;
      const renewal = renewalMessages.includes(id) ? [] : es;
      assert.deepEqual(run(es[0], id), { cancel, checkout, renewal }, id);
    }
    assert.deepEqual(run(es[0], null, notice(true, true)), { cancel: es, checkout: [], renewal: es });
  }
  const admitted = ['es-419', 'zh-Hans', 'hi', 'toString'];
  assert.equal(renewalLocaleForStripe('es-419', admitted), 'es-419');
  assert.equal(renewalLocaleForStripe('zh', admitted), 'zh-Hans');
  for (const tag of [undefined, null, '', 'auto', 'en', 'hi', 'te', 'my', 'zh-Hans', 'fr', 42, Object.prototype.toString]) {
    assert.equal(renewalLocaleForStripe(tag, admitted), SOURCE_LOCALE);
  }
});

test('a language whose renewal rows are in the catalog is served translated renewal emails', () => {
  const translations = new URL('../i18n/catalog/translations/', import.meta.url);
  const imported = readdirSync(translations)
    .filter((locale) => Object.hasOwn(STRIPE_LOCALES, locale)
      && readdirSync(new URL(`${locale}/`, translations))
        .some((file) => messages(readFileSync(new URL(`${locale}/${file}`, translations), 'utf8')).has('account.renewal.remindermain')))
    .sort();
  assert.deepEqual([...RENEWAL_LOCALES], imported);
});

test('every renewal message exists in the English catalog and admitted renewal locales render cleanly across all branches', () => {
  const source = messages(readFileSync(new URL('../i18n/catalog/source/en-US.ftl', import.meta.url), 'utf8'));
  for (const id of [...cancelMessages, ...checkoutMessages, ...renewalMessages]) {
    assert.ok(source.has(id), `Missing from source catalog: ${id}`);
  }
  const services = ['spl_hosted', 'spb_hosted', 'spp_hosted', 'sme_hosted'];
  const renewalSeconds = Date.UTC(2027, 0, 15, 12) / 1000;
  const nextRenewalSeconds = Date.UTC(2028, 0, 15, 12) / 1000;
  const nextMonthlySeconds = Date.UTC(2027, 1, 15, 12) / 1000;
  const paidAt = Date.UTC(2027, 0, 15, 12) / 1000;
  const checkHtmlTags = (html, label) => {
    const stack = [];
    for (const [, close, tag] of html.matchAll(/<(\/?)(strong|em)>/g)) {
      if (!close) stack.push(tag);
      else assert.equal(stack.pop(), tag, `misnested <${tag}> in ${label}`);
    }
    assert.deepEqual(stack, [], `unclosed inline tag in ${label}`);
  };
  const cadences = [
    { interval: 'month', nextRenewalSeconds: nextMonthlySeconds, early: false },
    { interval: 'year', nextRenewalSeconds, early: true },
    { interval: 'year', nextRenewalSeconds, early: false },
  ];
  const amounts = [
    { unitAmount: 2400, previousAmount: 2000 },
    { unitAmount: 2000, previousAmount: 2000 },
    { unitAmount: 2000, previousAmount: null },
  ];
  for (const locale of [SOURCE_LOCALE, ...RENEWAL_LOCALES]) {
    const htmlPrefix = locale === SOURCE_LOCALE ? '<!DOCTYPE html>\n<html>' : `<!DOCTYPE html>\n<html lang="${locale}">`;
    for (const service of services) {
      for (const cadence of cadences) {
        for (const amount of amounts) {
          const rendered = renderRulesReminder({ service, ...cadence, ...amount, renewalSeconds, locale });
          assert.ok(rendered, `null reminder for ${locale} ${service} ${cadence.interval}`);
          assert.ok(rendered.text.includes('----------------------------------------\n'), `missing text box for ${locale} ${service}`);
          assert.ok(rendered.html.includes('border: 2px solid'), `missing html box for ${locale} ${service}`);
          assert.ok(rendered.html.startsWith(htmlPrefix), `wrong html lang for ${locale}`);
          checkHtmlTags(rendered.html, `${locale} ${service} reminder`);
          for (const [part, content] of Object.entries(rendered)) {
            assert.doesNotMatch(content, /\[\/?(?:box|[A-Z]+)\]/, `leftover tag in ${locale} ${service} ${part}`);
            assert.doesNotMatch(content, /\{\{/, `leftover placeholder in ${locale} ${service} ${part}`);
            assert.doesNotMatch(content, /\*/, `stray asterisk in ${locale} ${service} ${part}`);
            assert.doesNotMatch(content, /[\u2068\u2069]/, `isolate mark in ${locale} ${service} ${part}`);
          }
        }
      }
      const cooling = renderCoolingOffNotice({ service, amountPaid: 4800, paidAt, locale });
      assert.ok(cooling, `null cooling-off notice for ${locale} ${service}`);
      assert.ok(cooling.html.startsWith(htmlPrefix), `wrong html lang for ${locale} cooling-off`);
      checkHtmlTags(cooling.html, `${locale} ${service} cooling-off`);
      for (const [part, content] of Object.entries(cooling)) {
        assert.doesNotMatch(content, /\[\/?(?:box|[A-Z]+)\]/, `leftover tag in ${locale} ${service} cooling-off ${part}`);
        assert.doesNotMatch(content, /\{\{/, `leftover placeholder in ${locale} ${service} cooling-off ${part}`);
        assert.doesNotMatch(content, /\*/, `stray asterisk in ${locale} ${service} cooling-off ${part}`);
        assert.doesNotMatch(content, /[\u2068\u2069]/, `isolate mark in ${locale} ${service} cooling-off ${part}`);
      }
    }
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

test('siteNoticeLocales derives website notice tiers, excludes source_locale, and handles absent notice rows independently', () => {
  const ir = {
    source_locale: 'en-US',
    messages: [
      { id: SITE_PRIVACY_ONLY_NOTICE, translations: ['en-US', 'D'].map((locale) => ({ locale })) },
      { id: SITE_SOME_STEPS_NOTICE, translations: ['en-US', 'A', 'B', 'C', 'D', 'X'].map((locale) => ({ locale })) },
    ],
  };
  const steps = {
    terms: ['en-US', 'A', 'B', 'C', 'D', 'E'],
    withdrawal: ['en-US', 'A', 'C', 'D', 'E', 'X'],
    cancel: ['en-US', 'C', 'D'],
    checkout: ['en-US', 'C', 'D'],
  };
  assert.deepEqual(siteNoticeLocales(ir, steps), {
    privacyOnly: ['D'],
    someSteps: ['A', 'C'],
    missingPrivacyOnly: ['C'],
    missingSomeSteps: ['E'],
  });

  // Omitting privacyonly alone from the IR still populates someSteps and missingPrivacyOnly.
  const withoutPrivacyOnly = {
    source_locale: 'en-US',
    messages: ir.messages.filter(({ id }) => id !== SITE_PRIVACY_ONLY_NOTICE),
  };
  assert.deepEqual(siteNoticeLocales(withoutPrivacyOnly, steps), {
    privacyOnly: [],
    someSteps: ['A', 'C', 'D'],
    missingPrivacyOnly: ['C', 'D'],
    missingSomeSteps: ['E'],
  });

  // Omitting somesteps alone from the IR still populates privacyOnly and missingSomeSteps.
  const withoutSomeSteps = {
    source_locale: 'en-US',
    messages: ir.messages.filter(({ id }) => id !== SITE_SOME_STEPS_NOTICE),
  };
  assert.deepEqual(siteNoticeLocales(withoutSomeSteps, steps), {
    privacyOnly: ['D'],
    someSteps: [],
    missingPrivacyOnly: ['C'],
    missingSomeSteps: ['A', 'E'],
  });
});

test('website notice tier lists in terms-locales.mjs match the catalog on disk and live contract steps', () => {
  const translations = new URL('../i18n/catalog/translations/', import.meta.url);
  const localesWith = (id) => new Set(
    readdirSync(translations).filter((locale) => readdirSync(new URL(`${locale}/`, translations))
      .some((file) => messages(readFileSync(new URL(`${locale}/${file}`, translations), 'utf8')).has(id))),
  );
  const onDiskPrivacyOnly = localesWith(SITE_PRIVACY_ONLY_NOTICE);
  const onDiskSomeSteps = localesWith(SITE_SOME_STEPS_NOTICE);
  const expectedPrivacyOnly = TERMS_LOCALES
    .filter((loc) => WITHDRAWAL_LOCALES.includes(loc) && CANCEL_LOCALES.includes(loc)
      && CHECKOUT_LOCALES.includes(loc) && onDiskPrivacyOnly.has(loc))
    .sort();
  const expectedSomeSteps = TERMS_LOCALES
    .filter((loc) => (WITHDRAWAL_LOCALES.includes(loc) || CANCEL_LOCALES.includes(loc) || CHECKOUT_LOCALES.includes(loc))
      && !expectedPrivacyOnly.includes(loc) && onDiskSomeSteps.has(loc))
    .sort();
  assert.deepEqual([...SITE_PRIVACY_ONLY_LOCALES], expectedPrivacyOnly);
  assert.deepEqual([...SITE_SOME_STEPS_LOCALES], expectedSomeSteps);
});
