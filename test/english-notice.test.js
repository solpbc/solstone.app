import test from 'node:test';
import assert from 'node:assert/strict';
import { websiteTemplate, websiteText } from '../i18n/website.mjs';

test('websiteTemplate omits English notice in en-US and injects escaped notice in non-English locales', () => {
  const sample = '<html lang="en"><body><footer>links</footer></body></html>';
  assert.equal(websiteTemplate(sample, websiteText, 'en-US'), sample);
  const sentinel = 'notice <tag> & support.solstone.app';
  const rendered = websiteTemplate(sample, (id) => (id === 'site.chrome.english.notice' ? sentinel : id), 'de');
  assert.ok(rendered.includes('<html lang="de">'));
  assert.ok(rendered.includes('footer-english-notice'));
  assert.ok(rendered.includes('notice &lt;tag&gt; &amp; support.solstone.app'));
  assert.ok(websiteText('site.chrome.english.notice').length > 0);
});
