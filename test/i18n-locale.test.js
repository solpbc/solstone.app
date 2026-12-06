import assert from 'node:assert/strict';
import test from 'node:test';
import { resolveAccountLocale } from '../i18n/account.mjs';
import { resolveWebsiteLocale } from '../i18n/website.mjs';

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
