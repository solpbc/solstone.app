import test from 'node:test';
import assert from 'node:assert/strict';
import {
  SITE_PRIVACY_ONLY_LOCALES,
  SITE_SOME_STEPS_LOCALES,
} from '../i18n/generated/terms-locales.mjs';
import {
  PACKAGED_LOCALES,
  SOURCE_LOCALE,
  websiteEnglishNoticeId,
  websiteTemplate,
  websiteText,
  websiteTextFor,
} from '../i18n/website.mjs';
import { PRIVACY_LOCALES } from '../i18n/privacy.mjs';

test('websiteEnglishNoticeId selects privacyonly, somesteps, or base fallback with privacyonly precedence', () => {
  const tiers = { privacyOnly: ['xx-priv', 'xx-both'], someSteps: ['xx-some', 'xx-both'] };
  assert.equal(websiteEnglishNoticeId('xx-priv', tiers), 'site.chrome.english.notice.privacyonly');
  assert.equal(websiteEnglishNoticeId('xx-both', tiers), 'site.chrome.english.notice.privacyonly');
  assert.equal(websiteEnglishNoticeId('xx-some', tiers), 'site.chrome.english.notice.somesteps');
  assert.equal(websiteEnglishNoticeId('xx-fallback', tiers), 'site.chrome.english.notice');
});

test('websiteTemplate omits English notice in en-US and injects escaped tier notice in non-English locales', () => {
  const sample = '<html lang="en"><body><footer>links</footer></body></html>';
  assert.equal(websiteTemplate(sample, websiteText, SOURCE_LOCALE), sample);

  const sentinel = 'notice <tag> & support.solstone.app';
  // Gone once the privacy policy is published in every fully translated language.
  const privacyLocale = SITE_PRIVACY_ONLY_LOCALES.find((locale) => !PRIVACY_LOCALES.includes(locale));
  if (privacyLocale) {
    const renderedPrivacy = websiteTemplate(
      sample,
      (id) => (id === 'site.chrome.english.notice.privacyonly' ? sentinel : id),
      privacyLocale,
    );
    assert.ok(renderedPrivacy.includes(`<html lang="${privacyLocale}">`));
    assert.ok(renderedPrivacy.includes('footer-english-notice'));
    assert.ok(renderedPrivacy.includes('notice &lt;tag&gt; &amp; support.solstone.app'));
  }

  for (const someLocale of SITE_SOME_STEPS_LOCALES) {
    const someId = PRIVACY_LOCALES.includes(someLocale)
      ? 'site.chrome.english.notice.stepsonly'
      : 'site.chrome.english.notice.somesteps';
    const renderedSome = websiteTemplate(
      sample,
      (id) => (id === someId ? sentinel : id),
      someLocale,
    );
    assert.ok(renderedSome.includes(`<html lang="${someLocale}">`));
    assert.ok(renderedSome.includes('notice &lt;tag&gt; &amp; support.solstone.app'));
  }

  const renderedFallback = websiteTemplate(
    sample,
    (id) => (id === 'site.chrome.english.notice' ? sentinel : id),
    'xx-fallback',
  );
  assert.ok(renderedFallback.includes('<html lang="xx-fallback">'));
  assert.ok(renderedFallback.includes('notice &lt;tag&gt; &amp; support.solstone.app'));
});

test('every packaged non-English locale resolves its selected footer notice to a non-English translation', () => {
  for (const locale of PACKAGED_LOCALES) {
    if (locale === SOURCE_LOCALE) continue;
    // every message stays translated, including where the published policy leaves no line to draw
    const id = websiteEnglishNoticeId(locale, { published: [] });
    const localized = websiteTextFor(locale, id);
    const english = websiteTextFor(SOURCE_LOCALE, id);
    assert.ok(localized.length > 0, `${locale} ${id} is non-empty`);
    assert.notEqual(localized, english, `${locale} ${id} did not fall back to English`);
  }
});
