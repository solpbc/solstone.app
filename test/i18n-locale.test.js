import assert from 'node:assert/strict';
import test from 'node:test';
import { resolveAccountLocale } from '../i18n/account.mjs';
import { negotiateWebsiteLocale, resolveWebsiteLocale } from '../i18n/website.mjs';

const ALL_TEN = ['en-US', 'es-419', 'de', 'it', 'te', 'th', 'hi', 'my', 'zh-Hans', 'fr'];

test('account and website resolvers keep Traditional Chinese off zh-Hans', () => {
  for (const resolve of [resolveAccountLocale, resolveWebsiteLocale]) {
    for (const tag of [
      'zh',
      'zh-CN',
      'zh-SG',
      'zh-MY',
      'zh-Hans',
      'zh-Hans-CN',
      'zh-Hans-SG',
      'zh-Hans-US',
      'zh-Hans-HK',
      'zh-Hans-TW',
      'zh_CN',
    ]) {
      assert.equal(resolve(tag, ALL_TEN), 'zh-Hans', tag);
      assert.equal(resolve(tag, ['en-US']), 'en-US', tag);
    }
    for (const tag of [
      'zh-TW',
      'zh-HK',
      'zh-MO',
      'zh-Hant',
      'zh-Hant-TW',
      'zh-Hant-HK',
      'zh-Hant-CN',
      'zh-TW-u-nu-hans',
      'zh-Latn',
    ]) {
      assert.equal(resolve(tag, ALL_TEN), 'en-US', tag);
      assert.equal(resolve(tag, ['en-US', 'zh-Hans']), 'en-US', `single-preview ${tag}`);
    }
    assert.equal(resolve(undefined, ['en-US', 'zh-Hans']), 'zh-Hans');
    assert.equal(resolve('zh-TW', [...ALL_TEN, 'zh-Hant']), 'zh-Hant');
    assert.equal(resolve('es-MX', ALL_TEN), 'es-419');
    assert.equal(resolve('fr-CA', ALL_TEN), 'fr');
    assert.equal(resolve('hi-IN', ALL_TEN), 'hi');
  }
});

test('website negotiator matches shared generated RFC 9110 and CLDR edge cases', () => {
  for (const [header, expected] of [
    ['de;q=1.,fr;q=0.9', 'de'],
    ['de;q=0.,th;q=0.5', 'th'],
    ['en-Cyrl-US,de;q=0.8', 'de'],
    ['de;,fr;q=0.5', 'fr'],
    ['de;ext=1,fr;q=0.5', 'fr'],
    ['de;q=0.9;q=0.5,my;q=0.4', 'my'],
    ['es', 'es-419'],
    ['es-ES', 'es-419'],
    ['es-Latn', 'es-419'],
    ['es-Latn-ES', 'es-419'],
    ['es-JP', 'es-419'],
    ['es-1996', 'en-US'],
    ['es-ES-1996', 'en-US'],
    ['zh-TW,zh-CN;q=0.8', 'zh-Hans'],
    ['zh-TW,zh-Hans;q=0.8', 'zh-Hans'],
  ]) {
    assert.equal(negotiateWebsiteLocale(header, ALL_TEN), expected, header);
  }
  assert.equal(negotiateWebsiteLocale('zh-TW,zh;q=0.9,de;q=0.8', ['en-US', 'zh', 'de']), 'de');
  assert.equal(negotiateWebsiteLocale('zh-CN', ['en-US', 'zh', 'zh-Hans']), 'zh');
  assert.equal(negotiateWebsiteLocale('en-GB', ['en', 'en-US']), 'en');
  assert.equal(negotiateWebsiteLocale('zh-CN', ['zh-Hans']), 'zh-Hans');

  // Non-empty invalid tags must return SOURCE_LOCALE rather than the single-non-source preview locale.
  assert.equal(resolveWebsiteLocale('de,fr', ['en-US', 'de']), 'en-US');
  assert.equal(resolveWebsiteLocale('de;q=0.9', ['en-US', 'de']), 'en-US');
  assert.equal(resolveWebsiteLocale('', ['en-US', 'de']), 'de');
});
