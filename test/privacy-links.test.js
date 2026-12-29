import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PRIVACY_LOCALES, privacySlug, withPrivacyLanguage } from '../i18n/privacy.mjs';
import { SITE_SOME_STEPS_LOCALES } from '../i18n/generated/terms-locales.mjs';
import { PACKAGED_LOCALES, SOURCE_LOCALE, websiteEnglishNoticeId, websiteLocaleSlug, websiteTextFor } from '../i18n/website.mjs';
import { buildDist } from '../scripts/render-website.mjs';
import { renderReleasesPage } from '../releases.js';
import { createWorker } from '../worker.js';

const UNPUBLISHED = PACKAGED_LOCALES.find((locale) => locale !== SOURCE_LOCALE && !PRIVACY_LOCALES.includes(locale));
const privacyLinks = (page) => [...page.matchAll(/href="(https:\/\/solpbc\.org\/(?:[a-z0-9-]+\/)?privacy(?:#[^"]*)?)"/g)].map((m) => m[1]);
const linksTo = (page, path) => {
  const links = privacyLinks(page);
  assert.ok(links.length > 0, 'the page links the privacy policy');
  for (const link of links) assert.equal(link.split('#')[0], `https://solpbc.org${path}`);
};

test('a chosen or negotiated language carries its slug only where the policy is published in it', () => {
  const published = ['pt-BR', 'zh-Hans'];
  for (const [locale, slug] of [['pt-BR', 'pt-br'], ['zh-Hans', 'zh-hans']]) {
    assert.equal(privacySlug(SOURCE_LOCALE, slug, published), slug);
    assert.equal(privacySlug(locale, null, published), slug);
    assert.equal(privacySlug(locale, slug, published), slug);
  }
  assert.equal(privacySlug(SOURCE_LOCALE, 'en', published), 'en');
  assert.equal(privacySlug(SOURCE_LOCALE, null, published), null);
  assert.equal(privacySlug('de', null, published), null);
  assert.equal(privacySlug(SOURCE_LOCALE, 'de', published), null);
});

test('only links to the bare privacy address move, keeping their #fragment', () => {
  const page = '<a href="https://solpbc.org/privacy">a</a><a href="https://solpbc.org/privacy#your-rights">b</a>'
    + '<a href="https://solpbc.org/privacy-faq">c</a><a href="https://solpbc.org/de/privacy">d</a>';
  assert.deepEqual(withPrivacyLanguage(page, 'es-419').match(/href="[^"]*"/g), [
    'href="https://solpbc.org/es-419/privacy"',
    'href="https://solpbc.org/es-419/privacy#your-rights"',
    'href="https://solpbc.org/privacy-faq"',
    'href="https://solpbc.org/de/privacy"',
  ]);
  assert.equal(withPrivacyLanguage(page, null), page);
});

test('a published language has no line naming the policy on the public site', () => {
  for (const locale of PRIVACY_LOCALES) {
    assert.ok(PACKAGED_LOCALES.includes(locale), `${locale} is packaged`);
    assert.ok([null, 'site.chrome.english.notice.stepsonly'].includes(websiteEnglishNoticeId(locale)), locale);
  }
});

test('a language with steps still in English has a translated line that leaves the policy out', () => {
  for (const locale of SITE_SOME_STEPS_LOCALES) {
    const id = websiteEnglishNoticeId(locale, { published: [locale] });
    assert.equal(id, 'site.chrome.english.notice.stepsonly');
    assert.notEqual(websiteTextFor(locale, id), websiteTextFor(SOURCE_LOCALE, id));
  }
});

test('built and negotiated pages link the policy in their language', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'solstone-privacy-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const packaged = [SOURCE_LOCALE, ...PRIVACY_LOCALES, UNPUBLISHED];
  await buildDist({ outDir: dir, packaged });
  const read = (path) => readFileSync(join(dir, path), 'utf8');

  for (const locale of PRIVACY_LOCALES) {
    const slug = websiteLocaleSlug(locale);
    for (const name of ['index.html', 'install.html', 'features.html', 'brand/dayground.html']) {
      const page = read(join(slug, name));
      linksTo(page, `/${slug}/privacy`);
      assert.equal(page.includes('footer-english-notice'), websiteEnglishNoticeId(locale) !== null, `${slug}/${name}`);
    }
    assert.ok(read(join(slug, 'install.html')).includes(`href="https://solpbc.org/${slug}/privacy#recording-laws"`));
  }

  const other = read(join(websiteLocaleSlug(UNPUBLISHED), 'index.html'));
  linksTo(other, '/privacy');
  assert.ok(other.includes('footer-english-notice'));
  linksTo(read('en/index.html'), '/en/privacy');
  linksTo(read('index.html'), '/privacy');

  // A negotiated address serves the same language without /<slug>/ in its own links.
  const env = {
    ASSETS: {
      async fetch(request) {
        const { pathname } = new URL(request.url);
        const file = join(dir, pathname.endsWith('/') ? `${pathname}index.html` : `${pathname}.html`);
        return existsSync(file)
          ? new Response(readFileSync(file), { headers: { 'content-type': 'text/html; charset=utf-8' } })
          : new Response('missing', { status: 404 });
      },
    },
  };
  const worker = createWorker({ packaged });
  const get = async (path, language) => (await worker.fetch(new Request(`https://solstone.app${path}`, {
    headers: { 'Accept-Language': language },
  }), env)).text();
  for (const locale of PRIVACY_LOCALES) {
    const slug = websiteLocaleSlug(locale);
    for (const path of ['/', '/install']) linksTo(await get(path, locale), `/${slug}/privacy`);
  }
  linksTo(await get('/', SOURCE_LOCALE), '/privacy');
});

test('the releases page links the policy in its language', () => {
  for (const locale of PRIVACY_LOCALES) {
    const slug = websiteLocaleSlug(locale);
    for (const explicit of [true, false]) {
      const page = renderReleasesPage([], 'journal', { locale, explicit });
      linksTo(page, `/${slug}/privacy`);
      assert.equal(page.includes('footer-english-notice'), websiteEnglishNoticeId(locale) !== null);
    }
  }
  linksTo(renderReleasesPage([], 'journal', { locale: SOURCE_LOCALE, explicit: true }), '/en/privacy');
  linksTo(renderReleasesPage([], 'journal', { locale: UNPUBLISHED, explicit: true }), '/privacy');
});
