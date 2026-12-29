import { describe, expect, it } from 'vitest';
import {
  PACKAGED_LOCALES,
  SOURCE_LOCALE,
  english,
  englishNoticeId,
  htmlText,
  localeSlug,
  withRequestLocale,
} from '../../i18n/account.mjs';
import { PRIVACY_LOCALES } from '../../i18n/privacy.mjs';
import { CHECKOUT_LOCALES, TERMS_LOCALES } from '../../i18n/generated/terms-locales.mjs';
import worker from '../src/index.js';
import { renderEnableSpbConsent } from '../src/html.js';
import { makeTestEnv } from './helpers.js';

const ORIGIN = 'https://services.solstone.app';
// A fully translated language whose privacy policy is still English.
const UNPUBLISHED = TERMS_LOCALES.find((locale) => !PRIVACY_LOCALES.includes(locale));
// What a published language still says is in English: nothing, or only its checkout.
const lineId = (locale) => withRequestLocale({ locale }, () => englishNoticeId());
const privacyLinks = (page) => [...page.matchAll(/href="(https:\/\/solpbc\.org\/(?:[a-z0-9-]+\/)?privacy(?:#[^"]*)?)"/g)].map((m) => m[1]);
const get = async (path, language) => (await worker.fetch(new Request(`${ORIGIN}${path}`, {
  headers: { 'Accept-Language': language },
}), makeTestEnv())).text();
const payPage = (locale) => withRequestLocale({ locale }, () => renderEnableSpbConsent({
  csrf: 'csrf-1', nonce: 'N', instance: 'abcd1234-efgh-5678-90ab-cdef12345678', consentDisclosure: 'd',
  payment: {}, buyer: { signInHref: '/?next=a&next_sig=b' },
}));

describe('privacy links follow the reader\'s language', () => {
  const english = async () => privacyLinks(await get('/terms', 'en-US'));
  const at = (links, slug) => links.map((link) => link.replace('solpbc.org/privacy', `solpbc.org/${slug}/privacy`));

  it('keeps the bare address for negotiated English, with the Terms\' anchors', async () => {
    const links = await english();
    expect(links.filter((link) => link.includes('#')).length).toBeGreaterThan(10);
    expect(links.every((link) => /^https:\/\/solpbc\.org\/privacy(#|$)/.test(link))).toBe(true);
  });

  it.each(PRIVACY_LOCALES)('%s: the Terms link the policy in that language, chosen or negotiated', async (locale) => {
    expect(PACKAGED_LOCALES).toContain(locale);
    const links = await english();
    const slug = localeSlug(locale);
    for (const page of [await get(`/terms?lang=${slug}`, UNPUBLISHED), await get('/terms', locale)]) {
      expect(page).toContain(`<html lang="${locale}"`);
      expect(privacyLinks(page)).toEqual(at(links, slug));
      expect(page.includes('english-notice')).toBe(lineId(locale) !== null);
    }
  });

  it('keeps the bare address and the line for a language the policy is not published in', async () => {
    const page = await get(`/terms?lang=${localeSlug(UNPUBLISHED)}`, PRIVACY_LOCALES[0]);
    expect(privacyLinks(page)).toEqual(await english());
    expect(page).toContain('english-notice');
  });

  it('sends a reader who chose English to the English policy', async () => {
    const page = await get('/terms?lang=en', PRIVACY_LOCALES[0]);
    expect(privacyLinks(page)).toEqual(at(await english(), 'en'));
  });

  it('draws a line on a pay page only where something is left in English', () => {
    expect(payPage(UNPUBLISHED)).toContain('english-notice');
    for (const locale of PRIVACY_LOCALES) {
      const page = payPage(locale);
      expect([null, 'account.portal.english.notice.checkoutonly']).toContain(lineId(locale));
      expect(page.includes('english-notice')).toBe(lineId(locale) !== null);
      expect(privacyLinks(page).every((link) => link.includes(`/${localeSlug(locale)}/privacy`))).toBe(true);
    }
  });

  it('has a translated line that leaves the policy out where checkout is still in English', () => {
    for (const locale of TERMS_LOCALES.filter((entry) => !CHECKOUT_LOCALES.includes(entry))) {
      withRequestLocale({ locale }, () => {
        const id = englishNoticeId([locale]);
        expect(id).toBe('account.portal.english.notice.checkoutonly');
        expect(htmlText(id)).not.toBe(english(() => htmlText(id)));
      });
    }
  });
});
