import { env as workerEnv } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  PACKAGED_LOCALES,
  SOURCE_LOCALE,
  accountLocale,
  appendExplicitLang,
  appendExplicitLangOrigin,
  english,
  htmlLang,
  htmlText,
  isPackagedLocale,
  joinKorean,
  localeAutonym,
  localeSlug,
  pickerLocales,
  resolveAccountLocale,
  resolveRequestLocale,
  englishNoticeId,
  termsTranslated,
  withRequestLocale,
} from '../../i18n/account.mjs';
import pin from '../../i18n/compiler.json';
import { CANCEL_LOCALES, TERMS_LOCALES, WITHDRAWAL_LOCALES } from '../../i18n/generated/terms-locales.mjs';
import worker, { html, redirect } from '../src/index.js';
import { canonicalJson, decryptEmail, framedHmacSha256Base64Url } from '../src/crypto.js';
import { signConsentDisclosure, verifyConsentDisclosure } from '../src/enable.js';
import { billingServices } from '../src/billing-page.js';
import { renderCancellationEmail } from '../src/cancel-contract.js';
import { sendDeletionProofEmail, sendOtpEmail, sendVerifyEmail } from '../src/email.js';
import {
  cancelCauseTicket,
  closeTimingLine,
  deletionExportPromptLink,
  deletionPastDeadlineLine,
  deletionStatusSignInLine,
  deletionStatusSignInLink,
  renderCancelContract,
  renderCancelContractDone,
  renderCancelContractReview,
  renderCredentialChangeProofPage,
  renderDeletionProofPage,
  renderDeletionStatus,
  renderServicesTerms,
  renderWithdrawal,
  smeJournalUpdateNotice,
  sppNeverPay,
  verifyError,
} from '../src/html.js';
import { backupEraseJs } from '../src/inline/backup-erase.js';
import { backupReclaimJs } from '../src/inline/backup-reclaim.js';
import { enrollJs } from '../src/inline/passkey-enroll.js';
import { landingJs } from '../src/inline/passkey-landing.js';
import { supportDraftJs } from '../src/inline/support-draft.js';
import { supportFormsJs } from '../src/inline/support-forms.js';
import { ownerDataInventory } from '../src/owner-data-inventory.js';
import { composeOwnerExportDocument, supportClosedExplanation } from '../src/owner-export-compose.js';
import { ownerExportRetainedMechanics } from '../src/owner-export-retained.js';
import { exportProofInvalid, exportServiceUnavailable } from '../src/owner-export.js';
import { FIXED_ALERT_BODY } from '../src/push.js';
import { renderLegalNotice, renderThanksNote, renderWithdrawalAck } from '../src/renewal-notices.js';
import { SME_CONSENT_DISCLOSURE_VERSION } from '../src/sme-entitlement.js';
import { SPP_CONSENT_DISCLOSURE_VERSION } from '../src/spp-entitlement.js';
import { createCheckoutSession, createPortalSession } from '../src/stripe.js';
import { renderSupportDetail } from '../src/support-html.js';
import { supportSignInPrompt } from '../src/support.js';
import { signedInRedirect } from '../src/settings.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';
import {
  TEST_CSRF,
  installStripeFetchMock,
  makeTestEnv,
  resetDb,
  seedAccount,
  seedEntitlement,
  seedScoutApplication,
  seedSession,
} from './helpers.js';

function jsonRes(obj) {
  return new Response(JSON.stringify(obj), { status: 200, headers: { 'Content-Type': 'application/json' } });
}

const ORIGIN = 'https://services.solstone.app';
const TEN_LOCALES = ['en-US', 'de', 'es-419', 'fr', 'hi', 'it', 'my', 'te', 'th', 'zh-Hans'];
const INSTANCE_A = '11111111-1111-4111-8111-111111111111';
const INSTANCE_B = '22222222-2222-4111-8111-222222222222';
const NONCE_A = '2'.repeat(52);
const NONCE_B = '3'.repeat(52);
const NONCE_C = '4'.repeat(52);
const NONCE_D = '5'.repeat(52);
const SALE = {
  STRIPE_PRICE_SPP_ANNUAL: 'price_test_annual',
  STRIPE_PRICE_SPP_MONTHLY: 'price_test_monthly',
  SPP_PLAN_TERMS: 'test terms',
};
const CONSENT_TABLES = ['spp_bindings', 'sme_bindings', 'service_handoffs', 'spp_mint_audit'];
const HAS_MULTILOCALE = PACKAGED_LOCALES.length > 1;
const ISOLATE_RE = /[\u2068\u2069]/;

async function snapshotConsentTables() {
  const out = {};
  for (const table of CONSENT_TABLES) {
    out[table] = (await workerEnv.DB.prepare(`SELECT * FROM ${table}`).all()).results;
  }
  return out;
}

function extractHidden(body, name) {
  const re = new RegExp(`<input[^>]*name="${name}"[^>]*value="([^"]*)"`);
  const match = body.match(re);
  return match
    ? match[1].replaceAll('&quot;', '"').replaceAll('&amp;', '&').replaceAll('&lt;', '<').replaceAll('&gt;', '>')
    : null;
}

function unescapeAttr(str) {
  return str.replaceAll('&quot;', '"').replaceAll('&amp;', '&').replaceAll('&lt;', '<').replaceAll('&gt;', '>');
}

function makeFakeEmailEnv(extra = {}) {
  const sent = [];
  const testEnv = makeTestEnv({
    ...extra,
    EMAIL: {
      async send(msg) {
        sent.push(msg);
        return { messageId: `msg-${sent.length}` };
      },
    },
  });
  return { testEnv, sent };
}

function extractOtp(emailMsg) {
  const match = emailMsg.text.match(/(\d{3})\s+(\d{3})/);
  if (!match) throw new Error(`no OTP code found in email: ${emailMsg.text}`);
  return `${match[1]}${match[2]}`;
}

describe('multi-locale bundle execution guard', () => {
  it('fails loudly when REQUIRE_MULTILOCALE=1 is set on a single-locale catalog', () => {
    if (workerEnv.REQUIRE_MULTILOCALE === '1') {
      expect(PACKAGED_LOCALES.length).toBeGreaterThan(1);
      expect(PACKAGED_LOCALES).toContain('de');
      expect(PACKAGED_LOCALES).toContain('th');
      expect(PACKAGED_LOCALES).toContain('fr');
      expect(PACKAGED_LOCALES).toContain('es-419');
      expect(PACKAGED_LOCALES).toContain('zh-Hans');
    } else {
      expect(PACKAGED_LOCALES).toContain(SOURCE_LOCALE);
    }
  });
});

describe('AC1: BCP 47 / Accept-Language negotiator parity', () => {
  const vectors = [
    ['zh-TW,zh;q=0.9,en-US;q=0.8,en;q=0.7', 'en-US'],
    ['zh-TW,zh;q=0.9', 'en-US'],
    ['zh-TW;q=0,zh;q=0.9', 'zh-Hans'],
    ['zh-TW,zh-u-ca-gregory;q=0.9,en;q=0.8', 'en-US'],
    ['zh-HK,zh-TW;q=0.9,zh;q=0.8,en;q=0.7', 'en-US'],
    ['zh-Hant,zh;q=0.9,de;q=0.8', 'de'],
    ['zh-TW,zh-CN;q=0.8', 'zh-Hans'],
    ['zh-CN,zh;q=0.9,en;q=0.8', 'zh-Hans'],
    ['zh-TW', 'en-US'],
    ['zh-HK', 'en-US'],
    ['zh-MO', 'en-US'],
    ['zh-Hant', 'en-US'],
    ['zh-Hant-CN', 'en-US'],
    ['zh-Latn,zh;q=0.9', 'en-US'],
    ['zh', 'zh-Hans'],
    ['zh-SG', 'zh-Hans'],
    ['zh-MY', 'zh-Hans'],
    ['zh-Hans-TW', 'zh-Hans'],
    ['zh-u-ca-gregory', 'zh-Hans'],
    ['es', 'es-419'],
    ['es-ES', 'es-419'],
    ['es-Latn', 'es-419'],
    ['es-Latn-ES', 'es-419'],
    ['es-ES,es;q=0.9', 'es-419'],
    ['es-MX', 'es-419'],
    ['es-AR', 'es-419'],
    ['es-US', 'es-419'],
    ['es-419', 'es-419'],
    ['es-Latn-419', 'es-419'],
    ['es-Latn-MX-u-nu-latn', 'es-419'],
    ['es-GQ', 'en-US'],
    ['es-Cyrl-MX', 'en-US'],
    ['es-Cyrl', 'en-US'],
    ['hi-Latn', 'en-US'],
    ['hi-IN', 'hi'],
    ['en-Cyrl,de;q=0.8', 'de'],
    ['de;q=0', 'en-US'],
    ['de;q=0.000', 'en-US'],
    ['de;Q=0.8', 'de'],
    ['de;q = 0.8', 'en-US'],
    ['de;q= 0.8', 'en-US'],
    ['de;q=1.5,fr;q=0.5', 'fr'],
    ['de;q=abc,it;q=0.5', 'it'],
    ['de;q=0.,th;q=0.5', 'th'],
    ['de;q=1.,fr;q=0.9', 'de'],
    ['de;q=0.9;q=0.5,my;q=0.4', 'my'],
    ['de;,fr;q=0.5', 'fr'],
    ['de;ext=1,fr;q=0.5', 'fr'],
    ['en-Cyrl-US,de;q=0.8', 'de'],
    ['es-JP', 'es-419'],
    ['es-1996', 'en-US'],
    ['es-ES-1996', 'en-US'],
    ['zh-TW,zh-Hans;q=0.8', 'zh-Hans'],
    ['*,te;q=0.5', 'te'],
    ['fr;q=0.7,de;q=0.7', 'fr'],
    ['fr;q=0.5,de;q=0.9', 'de'],
  ];

  it.each(vectors)('negotiates Accept-Language %j -> %s', (header, expected) => {
    expect(resolveRequestLocale(header, null, TEN_LOCALES)).toEqual({
      locale: expected,
      explicitSlug: null,
    });
    expect(resolveAccountLocale(header, TEN_LOCALES)).toBe(expected);
  });

  it('keeps a value and its Korean ending in one word, and a right-to-left name in order', () => {
    const marked = '\u2068Chrome\u2069에서 \u20685\u2069개월';
    const hebrew = '\u2068מחשב\u2069에서';
    expect(joinKorean(marked, 'ko')).toBe('Chrome에서 5개월');
    expect(joinKorean(hebrew, 'ko')).toBe(hebrew);
    expect(joinKorean(marked, 'de')).toBe(marked);
  });

  it('handles narrow packaged inventories and sibling precedence', () => {
    expect(resolveRequestLocale('es-ES', null, ['en-US', 'es', 'es-419'])).toEqual({
      locale: 'es',
      explicitSlug: null,
    });
    expect(resolveRequestLocale('pt-PT', null, ['en-US', 'pt-BR'])).toEqual({
      locale: 'pt-BR',
      explicitSlug: null,
    });
    expect(resolveRequestLocale('zh-Latn', null, ['en-US', 'zh-Hant'])).toEqual({
      locale: 'en-US',
      explicitSlug: null,
    });
    expect(resolveRequestLocale('zh-TW', null, ['en-US', 'zh-Hant'])).toEqual({
      locale: 'zh-Hant',
      explicitSlug: null,
    });
    expect(resolveRequestLocale('zh-CN', null, ['en-US', 'zh-Hant'])).toEqual({
      locale: 'en-US',
      explicitSlug: null,
    });
    // Must not inherit resolveAccountLocale's single-non-source preview fallback.
    expect(resolveRequestLocale(null, null, ['en-US', 'de'])).toEqual({
      locale: 'en-US',
      explicitSlug: null,
    });
    // Shared negotiator parity: bare zh suppressed before exact match; zh parent beats zh-Hans; en beats en-US.
    expect(resolveRequestLocale('zh-TW,zh;q=0.9,de;q=0.8', null, ['en-US', 'zh', 'de'])).toEqual({
      locale: 'de',
      explicitSlug: null,
    });
    expect(resolveRequestLocale('zh-CN', null, ['en-US', 'zh', 'zh-Hans'])).toEqual({
      locale: 'zh',
      explicitSlug: null,
    });
    expect(resolveRequestLocale('en-GB', null, ['en', 'en-US'])).toEqual({
      locale: 'en',
      explicitSlug: null,
    });
  });

  it('handles explicit ?lang= overrides, zh-TW poisoning guard, and invalid tags', () => {
    expect(resolveRequestLocale('de', 'en', TEN_LOCALES)).toEqual({
      locale: 'en-US',
      explicitSlug: 'en',
    });
    expect(resolveRequestLocale('de', 'en-US', TEN_LOCALES)).toEqual({
      locale: 'en-US',
      explicitSlug: 'en',
    });
    expect(resolveRequestLocale('en-US', 'es-419', TEN_LOCALES)).toEqual({
      locale: 'es-419',
      explicitSlug: 'es-419',
    });
    expect(resolveRequestLocale('en-US', 'zh-hans', TEN_LOCALES)).toEqual({
      locale: 'zh-Hans',
      explicitSlug: 'zh-hans',
    });
    // Unmatched ?lang=zh-TW blocks bare zh in Accept-Language, but allows explicit zh-CN.
    expect(resolveRequestLocale('zh', 'zh-TW', TEN_LOCALES)).toEqual({
      locale: 'en-US',
      explicitSlug: null,
    });
    expect(resolveRequestLocale('zh-CN', 'zh-TW', TEN_LOCALES)).toEqual({
      locale: 'zh-Hans',
      explicitSlug: null,
    });
    // Malformed multi-tag or unknown query falls back to Accept-Language with null explicitSlug.
    expect(resolveRequestLocale('fr', 'de,fr', TEN_LOCALES)).toEqual({
      locale: 'fr',
      explicitSlug: null,
    });
    expect(resolveRequestLocale('de', 'zz', TEN_LOCALES)).toEqual({
      locale: 'de',
      explicitSlug: null,
    });
  });

  it('keeps isPackagedLocale strictly case-sensitive and orders pickerLocales deterministically', () => {
    expect(isPackagedLocale('en-US', TEN_LOCALES)).toBe(true);
    expect(isPackagedLocale('en-us', TEN_LOCALES)).toBe(false);
    expect(isPackagedLocale('zh-Hans', TEN_LOCALES)).toBe(true);
    expect(isPackagedLocale('zh-hans', TEN_LOCALES)).toBe(false);
    expect(localeSlug('en-US')).toBe('en');
    expect(localeSlug('zh-Hans')).toBe('zh-hans');
    expect(htmlLang('en-US')).toBe('en');
    expect(htmlLang('zh-Hans')).toBe('zh-Hans');

    const items = pickerLocales(TEN_LOCALES);
    expect(items.map((item) => item.locale)).toEqual([
      'en-US',
      'de',
      'es-419',
      'fr',
      'it',
      'hi',
      'te',
      'th',
      'my',
      'zh-Hans',
    ]);
    expect(pickerLocales([...TEN_LOCALES, 'zz', 'aa']).map((item) => item.locale).slice(-2)).toEqual(['aa', 'zz']);
    expect(localeAutonym('en-US')).toBe('English');
    expect(localeAutonym('de')).toBe('Deutsch');
    expect(localeAutonym('es-419')).toBe('español (Latinoamérica)');
    expect(localeAutonym('my')).toBe('မြန်မာ');
    expect(localeAutonym('th')).toBe('ไทย');
    expect(localeAutonym('zh-Hans')).toBe('中文（简体）');
  });
});

describe('AC3: headers, HEAD handling, Vary merging, and zero new cookies', () => {
  beforeEach(resetDb);

  const bareRoutes = ['/', '/terms', '/backup', '/private-network', '/confidential-processing', '/scout', '/does-not-exist'];

  it.each(bareRoutes)('sets no-store, Content-Language, Vary: Accept-Language, and no Set-Cookie on bare GET %s', async (path) => {
    const testEnv = makeTestEnv();
    const res = await worker.fetch(new Request(`${ORIGIN}${path}`), testEnv);
    expect(res.headers.get('Cache-Control')).toBe('no-store');
    expect(res.headers.get('Content-Language')).toBe('en');
    expect(res.headers.get('Vary')).toBe('Accept-Language');
    expect(res.headers.get('Set-Cookie')).toBeNull();
  });

  it('omits Vary on explicit ?lang=en and serves matching empty HEAD responses', async () => {
    const testEnv = makeTestEnv();
    const getRes = await worker.fetch(new Request(`${ORIGIN}/?lang=en`, {
      headers: { 'Accept-Language': 'de' },
    }), testEnv);
    expect(getRes.status).toBe(200);
    expect(getRes.headers.get('Cache-Control')).toBe('no-store');
    expect(getRes.headers.get('Content-Language')).toBe('en');
    expect(getRes.headers.get('Vary')).toBeNull();
    expect(getRes.headers.get('Set-Cookie')).toBeNull();

    const headBare = await worker.fetch(new Request(`${ORIGIN}/`, { method: 'HEAD' }), testEnv);
    expect(headBare.status).toBe(200);
    expect(await headBare.text()).toBe('');
    expect(headBare.headers.get('Cache-Control')).toBe('no-store');
    expect(headBare.headers.get('Content-Language')).toBe('en');
    expect(headBare.headers.get('Vary')).toBe('Accept-Language');

    const headExplicit = await worker.fetch(new Request(`${ORIGIN}/?lang=en`, { method: 'HEAD' }), testEnv);
    expect(headExplicit.status).toBe(200);
    expect(await headExplicit.text()).toBe('');
    expect(headExplicit.headers.get('Cache-Control')).toBe('no-store');
    expect(headExplicit.headers.get('Content-Language')).toBe('en');
    expect(headExplicit.headers.get('Vary')).toBeNull();
  });

  it('merges pre-existing Vary without duplicating on bare requests and preserves unrelated Vary on explicit ?lang=', () => {
    const bareMerged = withRequestLocale({ locale: 'en-US', explicitSlug: null }, () =>
      html('<p>x</p>', { headers: { Vary: 'Foo' } }),
    );
    expect(bareMerged.headers.get('Vary')).toBe('Foo, Accept-Language');

    const bareDedup = withRequestLocale({ locale: 'en-US', explicitSlug: null }, () =>
      html('<p>x</p>', { headers: { Vary: 'Foo, accept-language' } }),
    );
    expect(bareDedup.headers.get('Vary')).toBe('Foo, accept-language');

    const explicitKept = withRequestLocale({ locale: 'en-US', explicitSlug: 'en', method: 'HEAD' }, () =>
      html('<p>x</p>', { headers: { Vary: 'Foo' } }),
    );
    expect(explicitKept.headers.get('Vary')).toBe('Foo');
  });

  it('keeps static assets and machine JSON routes free of Vary: Accept-Language', async () => {
    const testEnv = makeTestEnv();
    for (const path of ['/portal.css', '/sunarc.js', '/robots.txt']) {
      const res = await worker.fetch(new Request(`${ORIGIN}${path}`), testEnv);
      expect(res.headers.get('Vary')).toBeNull();
    }
    const handoff = await worker.fetch(new Request(`${ORIGIN}/handoff/spp?nonce=bad`), testEnv);
    expect(handoff.headers.get('Vary')).toBeNull();
  });

  it.runIf(HAS_MULTILOCALE)('negotiates real non-English headers and omits Vary on ?lang=de', async () => {
    const testEnv = makeTestEnv();
    const bareDe = await worker.fetch(new Request(`${ORIGIN}/`, {
      headers: { 'Accept-Language': 'de,en;q=0.8' },
    }), testEnv);
    expect(bareDe.headers.get('Content-Language')).toBe('de');
    expect(bareDe.headers.get('Vary')).toBe('Accept-Language');
    expect(bareDe.headers.get('Cache-Control')).toBe('no-store');
    expect(bareDe.headers.get('Set-Cookie')).toBeNull();

    const explicitDe = await worker.fetch(new Request(`${ORIGIN}/?lang=de`, {
      headers: { 'Accept-Language': 'fr' },
    }), testEnv);
    expect(explicitDe.headers.get('Content-Language')).toBe('de');
    expect(explicitDe.headers.get('Vary')).toBeNull();

    const headDe = await worker.fetch(new Request(`${ORIGIN}/?lang=de`, { method: 'HEAD' }), testEnv);
    expect(await headDe.text()).toBe('');
    expect(headDe.headers.get('Content-Language')).toBe('de');
    expect(headDe.headers.get('Vary')).toBeNull();

    const unmatched = await worker.fetch(new Request(`${ORIGIN}/?lang=zz`, {
      headers: { 'Accept-Language': 'de' },
    }), testEnv);
    expect(unmatched.headers.get('Content-Language')).toBe('de');
    expect(unmatched.headers.get('Vary')).toBe('Accept-Language');
  });
});

describe('Vietnamese: the site has it, and the portal answers in English', () => {
  beforeEach(resetDb);

  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it('packages vi for the site only', () => {
    expect(pin.bundles.website).toContain('vi');
    expect(PACKAGED_LOCALES).not.toContain('vi');
    expect(PACKAGED_LOCALES).toContain('mr');
  });

  const routes = ['/', '/terms', '/backup', '/private-network', '/confidential-processing', '/solstone-me', '/support', '/transparency', '/scout', '/withdraw', '/cancel', '/enable/spp', '/does-not-exist', '/vi/', '/vi/terms'];
  const steady = (body) => body.replace(/(nonce-|nonce="|csrf[^>]*value=")[A-Za-z0-9+/=_-]{16,}/g, '$1');
  const where = (location) => {
    if (!location) return location;
    const url = new URL(location, ORIGIN);
    const next = url.searchParams.get('next');
    return [url.pathname, url.searchParams.get('lang'), next && atob(next).replace(/handoff=[\w-]+/, 'handoff=')];
  };
  const asks = [['?lang=vi', null], ['?lang=vi-VN', null], ['?lang=vi', 'vi-VN,vi;q=0.9'], ['', 'vi'], ['', 'vi-VN,vi;q=0.9'], ['', 'vi-Latn-VN']];
  it.each(routes)('answers %s exactly as it answers English', async (path) => {
    const page = async (query, language) => {
      const res = await worker.fetch(new Request(`${ORIGIN}${path}${query}`, language ? { headers: { 'Accept-Language': language } } : {}), makeTestEnv());
      return { status: res.status, type: res.headers.get('Content-Language'), location: res.headers.get('Location'), body: await res.text() };
    };
    const plain = await page('', 'en-US');
    for (const [query, language] of asks) {
      const got = await page(query, language);
      expect([query, language, got.status, got.type]).toEqual([query, language, plain.status, plain.type]);
      // A redirect keeps the address it had in English, apart from its one-time token.
      expect(where(got.location)).toEqual(where(plain.location));
      // Whole pages are too long to print, so report which text was found and where the pages part.
      expect(got.body.match(/hreflang="vi"|lang=vi|<html[^>]* lang="vi"|Tiếng Việt/)?.[0]).toBeUndefined();
      if (!query) {
        const [one, other] = [steady(got.body), steady(plain.body)];
        const at = one === other ? -1 : [...one].findIndex((char, i) => char !== other[i]);
        expect(at === -1 ? 'the same page' : one.slice(Math.max(0, at - 60), at + 60)).toBe('the same page');
      }
    }
    const marathi = await page('?lang=mr', null);
    if (plain.type && plain.status === 200) expect(marathi.type).toBe('mr');
  });

  it('signs in, emails and sends to Stripe in English', async () => {
    const { testEnv, sent } = makeFakeEmailEnv();
    vi.stubGlobal('fetch', async () => jsonRes({ success: true }));
    await seedAccount({ email: 'owner@example.com', testEnv });
    const browser = { 'Accept-Language': 'vi-VN,vi;q=0.9' };
    const landing = await worker.fetch(new Request(`${ORIGIN}/?signin&lang=vi`, { headers: browser }), testEnv);
    const start = await worker.fetch(new Request(`${ORIGIN}/signin/start?lang=vi`, {
      method: 'POST',
      headers: { ...browser, Origin: ORIGIN, 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ csrf: extractHidden(await landing.text(), 'csrf'), email: 'owner@example.com', 'cf-turnstile-response': 'test-token' }),
    }), testEnv);
    expect(start.status).toBe(303);
    expect(start.headers.get('Location')).toMatch(/^\/signin\/verify(?!.*lang=)/);
    const plain = makeFakeEmailEnv();
    await sendOtpEmail({ env: plain.testEnv, address: 'owner@example.com', code: extractOtp(sent[0]) });
    expect([sent.length, sent[0].subject, sent[0].text]).toEqual([1, plain.sent[0].subject, plain.sent[0].text]);

    const { calls } = installStripeFetchMock({
      'POST api.stripe.com/v1/checkout/sessions': async () => jsonRes({ id: 'cs_1', url: 'https://checkout.stripe.test/1' }),
      'POST api.stripe.com/v1/billing_portal/sessions': async () => jsonRes({ id: 'bps_1', url: 'https://billing.stripe.test/1' }),
    });
    await withRequestLocale({ ...resolveRequestLocale('vi-VN,vi;q=0.9', 'vi'), url: new URL(`${ORIGIN}/billing?lang=vi`), method: 'POST' }, async () => {
      await createCheckoutSession(testEnv, {
        accountId: 'acc_1',
        priceId: 'price_1',
        customerEmail: 'owner@example.com',
        successUrl: `${ORIGIN}/billing/return?status=success`,
        cancelUrl: `${ORIGIN}/billing/return?status=cancel`,
        idempotencyKey: 'idem-1',
        service: 'spl',
      });
      await createPortalSession(testEnv, { customer: 'cus_1', returnUrl: `${ORIGIN}/billing`, subscriptionId: 'sub_1' });
    });
    expect(calls.map((call) => call.body.get('locale'))).toEqual(['en', 'en']);
    expect(calls[0].body.get('success_url')).toBe(`${ORIGIN}/billing/return?status=success`);
    expect(calls[0].body.get('cancel_url')).toBe(`${ORIGIN}/billing/return?status=cancel`);
    expect(calls[1].body.get('return_url')).toBe(`${ORIGIN}/billing`);
  });

  it('gives the next language in a Vietnamese browser its turn', async () => {
    const res = await worker.fetch(new Request(`${ORIGIN}/?lang=vi`, { headers: { 'Accept-Language': 'vi-VN,fr;q=0.8' } }), makeTestEnv());
    expect(res.headers.get('Content-Language')).toBe('fr');
  });
});

describe('AC4: central ?lang= propagation and safe inline selectors', () => {
  beforeEach(resetDb);
  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it('rewrites safe relative/same-origin targets, rejects unsafe paths, overwrites existing lang, preserves hash', () => {
    expect(appendExplicitLang('//evil.example/x', 'de')).toBe('//evil.example/x');
    expect(appendExplicitLang('/\\evil.example/x', 'de')).toBe('/\\evil.example/x');
    expect(appendExplicitLang('https://evil.example/x', 'de')).toBe('https://evil.example/x');
    expect(appendExplicitLangOrigin('https://evil.example/x', 'de')).toBe('https://evil.example/x');
    expect(appendExplicitLangOrigin('https://services.solstone.app.evil.test/', 'de')).toBe('https://services.solstone.app.evil.test/');
    expect(appendExplicitLangOrigin('https://services.solstone.app', 'de')).toBe('https://services.solstone.app/?lang=de');
    expect(appendExplicitLangOrigin('https://services.solstone.app/transparency', 'de')).toBe('https://services.solstone.app/transparency?lang=de');
    expect(appendExplicitLang('/support/closed?cursor=abc&lang=fr#x', 'de')).toBe('/support/closed?cursor=abc&lang=de#x');
    expect(appendExplicitLang('/?lang=fr&lang=it&signin=1', 'en')).toBe('/?lang=en&signin=1');
    for (const skip of ['/portal.css?v=18', '/sunarc.js', '/fonts/inter-latin.woff2', '/robots.txt', '/admin', '/admin/scout', '/.well-known/security.txt']) {
      expect(appendExplicitLang(skip, 'de')).toBe(skip);
    }
    expect(appendExplicitLang('/terms', null)).toBe('/terms');
  });

  it('rewrites internal links, POST actions, same-origin absolute links, and injects hidden lang on GET and omitted-method forms', async () => {
    const sample = [
      '<a href="/terms">terms</a>',
      '<a href="/terms" data-lang-choice>picker</a>',
      '<a href="//evil.example">proto</a>',
      '<a href="https://evil.example">ext</a>',
      '<a href="https://services.solstone.app/support">abs</a>',
      '<a href="/portal.css?v=18">css</a>',
      '<form method="post" action="/signin/start"><button>go</button></form>',
      '<form method="GET" action="/sign-in"><button>go</button></form>',
      '<form action="/search"><button>go</button></form>',
      '<form method="get" action="https://evil.example/s"><button>go</button></form>',
    ].join('');

    const transformed = withRequestLocale(
      { locale: 'en-US', explicitSlug: 'en', url: new URL(`${ORIGIN}/?lang=en`), method: 'GET' },
      () => html(sample),
    );
    const out = await transformed.text();
    expect(out).toContain('<a href="/terms?lang=en">terms</a>');
    expect(out).toContain('<a href="/terms" data-lang-choice>picker</a>');
    expect(out).toContain('<a href="//evil.example">proto</a>');
    expect(out).toContain('<a href="https://evil.example">ext</a>');
    expect(out).toContain('<a href="https://services.solstone.app/support?lang=en">abs</a>');
    expect(out).toContain('<a href="/portal.css?v=18">css</a>');
    expect(out).toContain('<form method="post" action="/signin/start?lang=en">');
    expect(out).toContain('<form method="GET" action="/sign-in"><button>go</button><input type="hidden" name="lang" value="en"></form>');
    expect(out).toContain('<form action="/search"><button>go</button><input type="hidden" name="lang" value="en"></form>');
    expect(out).toContain('<form method="get" action="https://evil.example/s"><button>go</button></form>');

    const bareOut = await withRequestLocale(
      { locale: 'en-US', explicitSlug: null, url: new URL(`${ORIGIN}/`), method: 'GET' },
      () => html(sample),
    ).text();
    expect(bareOut).toBe(sample);
  });

  it('propagates explicit ?lang= through redirect(), signedInRedirect(), deletion 303s, and client JS targets', async () => {
    const loc = withRequestLocale({ locale: 'en-US', explicitSlug: 'en' }, () => ({
      rel: redirect('/billing').headers.get('Location'),
      signed: signedInRedirect('/sign-in/emails').headers.get('Location'),
      ext: redirect('https://checkout.stripe.test/abc').headers.get('Location'),
      proto: redirect('//evil.example').headers.get('Location'),
    }));
    expect(loc.rel).toBe('/billing?lang=en');
    expect(loc.signed).toBe('/sign-in/emails?lang=en');
    expect(loc.ext).toBe('https://checkout.stripe.test/abc');
    expect(loc.proto).toBe('//evil.example');

    // Deletion 303 redirect when active deletion exists (GET /account/delete/review?lang=en)
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await workerEnv.DB.prepare(
      "INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at, status_token_hash) VALUES (?, ?, 'frozen', 1, ?, 'tok')",
    ).bind(crypto.randomUUID(), account.accountId, Date.now() + 86_400_000).run();
    const delRedir = await worker.fetch(new Request(`${ORIGIN}/account/delete/review?lang=en`, {
      headers: { Cookie: session.cookie },
    }), testEnv);
    expect(delRedir.status).toBe(303);
    expect(delRedir.headers.get('Location')).toBe('/account/delete?lang=en');

    // Client-side JS navigation targets carry explicit ?lang= and stay bare when absent.
    const explicitJs = withRequestLocale(
      { locale: 'en-US', explicitSlug: 'de', url: new URL(`${ORIGIN}/?next=secret&next_sig=sig&assertion=a&ca_pubkey=k&lang=de`), method: 'GET' },
      () => ({
        landing: landingJs(),
        enroll: enrollJs(),
        erase: backupEraseJs(),
        delProof: renderDeletionProofPage({ menu: {}, purpose: 'delete' }),
        credProof: renderCredentialChangeProofPage({ menu: {}, passkeyRequired: true, next: '/sign-in/passkeys' }),
      }),
    );
    expect(explicitJs.landing).toContain('fetch("/passkey/auth/finish?lang=de"');
    expect(explicitJs.landing).not.toContain('next_sig=sig');
    expect(explicitJs.landing).not.toContain('assertion=a');
    expect(explicitJs.landing).not.toContain('ca_pubkey=k');
    expect(explicitJs.enroll).toContain('location.href = skipButton ? "/?lang=de" : "/sign-in/passkeys?lang=de#passkey-list"');
    expect(explicitJs.enroll).toContain('fetch("/passkey/register/start?lang=de"');
    expect(explicitJs.enroll).toContain('fetch("/passkey/register/finish?lang=de"');
    expect(explicitJs.erase).toContain('"&lang=de"');
    expect(explicitJs.delProof).toContain("window.location.assign('/account/delete/review?lang=de')");
    expect(explicitJs.credProof).toContain('data-next="/sign-in/passkeys?lang=de"');

    const bareJs = withRequestLocale({ locale: 'en-US', explicitSlug: null, url: new URL(`${ORIGIN}/`), method: 'GET' }, () => ({
      landing: landingJs(),
      enroll: enrollJs(),
      erase: backupEraseJs(),
      delProof: renderDeletionProofPage({ menu: {}, purpose: 'delete' }),
      credProof: renderCredentialChangeProofPage({ menu: {}, passkeyRequired: true, next: '/sign-in/passkeys' }),
    }));
    expect(bareJs.landing).toContain('fetch("/passkey/auth/finish"');
    expect(bareJs.enroll).toContain('location.href = skipButton ? "/" : "/sign-in/passkeys#passkey-list"');
    expect(bareJs.erase).not.toContain('&lang=');
    expect(bareJs.delProof).toContain("window.location.assign('/account/delete/review')");
    expect(bareJs.credProof).toContain('data-next="/sign-in/passkeys"');
  });

  it('scopes passkey-landing and support-draft selectors to exact path or query string', () => {
    const landing = landingJs();
    expect(landing).toContain('form[action="/signin/start"],form[action^="/signin/start?"]');

    const draft = supportDraftJs();
    const matchSelector = draft.match(/document\.querySelector\('([^']+)'\)/)?.[1];
    expect(matchSelector).toBe('form[action="/support"][data-support-form],form[action^="/support?"][data-support-form]');

    // Evaluate selector predicate equivalent against real action paths.
    const matchesAction = (action) => action === '/support' || action.startsWith('/support?');
    expect(matchesAction('/support')).toBe(true);
    expect(matchesAction('/support?lang=de')).toBe(true);
    expect(matchesAction('/support/REQ_1/attachments?lang=de')).toBe(false);
    expect(matchesAction('/support/REQ_1/reply?lang=de')).toBe(false);
    expect(matchesAction('/support/REQ_1/close?lang=de')).toBe(false);
  });

  it('propagates ?lang= on Stripe return URLs and passkey step_up_url while using English for English Checkout', async () => {
    const testEnv = makeTestEnv();
    const { calls } = installStripeFetchMock({
      'POST api.stripe.com/v1/checkout/sessions': async () => jsonRes({ id: 'cs_1', url: 'https://checkout.stripe.test/1' }),
      'POST api.stripe.com/v1/billing_portal/sessions': async () => jsonRes({ id: 'bps_1', url: 'https://billing.stripe.test/1' }),
    });
    await withRequestLocale({ locale: 'en-US', explicitSlug: 'en', url: new URL(`${ORIGIN}/billing?lang=en`), method: 'POST' }, async () => {
      await createCheckoutSession(testEnv, {
        accountId: 'acc_1',
        priceId: 'price_1',
        customerEmail: 'owner@example.com',
        successUrl: `${ORIGIN}/billing/return?status=success`,
        cancelUrl: `${ORIGIN}/billing/return?status=cancel`,
        idempotencyKey: 'idem-1',
        service: 'spl',
      });
      await createPortalSession(testEnv, {
        customer: 'cus_1',
        returnUrl: `${ORIGIN}/billing`,
        subscriptionId: 'sub_1',
      });
    });
    expect(calls[0].body.get('locale')).toBe('en');
    expect(calls[0].body.get('success_url')).toBe(`${ORIGIN}/billing/return?status=success&lang=en`);
    expect(calls[0].body.get('cancel_url')).toBe(`${ORIGIN}/billing/return?status=cancel&lang=en`);
    expect(calls[1].body.get('locale')).toBe('en');
    expect(calls[1].body.get('return_url')).toBe(`${ORIGIN}/billing?lang=en`);
    expect(calls[1].body.get('flow_data[after_completion][redirect][return_url]')).toBe(`${ORIGIN}/billing?lang=en`);

    // Passkey register start step_up_url carries ?lang=en when fresh proof is absent.
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    const stepUpRes = await worker.fetch(new Request(`${ORIGIN}/passkey/register/start?lang=en`, {
      method: 'POST',
      headers: { Cookie: session.cookie, Origin: ORIGIN, 'Content-Type': 'application/json' },
      body: '{}',
    }), testEnv);
    expect(stepUpRes.status).toBe(403);
    const stepUpBody = await stepUpRes.json();
    expect(stepUpBody.step_up_required).toBe(true);
    expect(stepUpBody.step_up_url).toBe('/account/credential-change/proof?next=%2Fsign-in%2Fpasskeys&lang=en');
  });

  it.runIf(HAS_MULTILOCALE)('preserves explicit ?lang= across signed-out /enable/spp and /support resume, honoring mid-sign-in picker switch de -> fr', async () => {
    const { testEnv, sent } = makeFakeEmailEnv({ ...SALE });
    vi.stubGlobal('fetch', async () => jsonRes({ success: true }));
    await seedAccount({ email: 'resume@example.com', testEnv });

    // Start signed-out on /enable/spp?nonce=...&instance=...&lang=de
    const r1 = await worker.fetch(new Request(`${ORIGIN}/enable/spp?nonce=${NONCE_A}&instance=${INSTANCE_A}&lang=de`), testEnv);
    expect(r1.status).toBe(303);
    const loc1 = r1.headers.get('Location');
    const u1 = new URL(loc1, ORIGIN);
    expect(u1.pathname).toBe('/');
    expect(u1.searchParams.get('lang')).toBe('de');
    expect(u1.searchParams.get('next')).toBeTruthy();
    expect(u1.searchParams.get('next_sig')).toBeTruthy();

    // User clicks footer picker mid-sign-in to switch de -> fr on the landing URL.
    u1.searchParams.set('lang', 'fr');
    const landingRes = await worker.fetch(new Request(u1.toString()), testEnv);
    expect(landingRes.status).toBe(200);
    expect(landingRes.headers.get('Content-Language')).toBe('fr');
    const landingHtml = await landingRes.text();
    expect(landingHtml).toContain('action="/signin/start?lang=fr"');
    const csrf = extractHidden(landingHtml, 'csrf');
    const next = extractHidden(landingHtml, 'next');
    const nextSig = extractHidden(landingHtml, 'next_sig');

    // POST /signin/start?lang=fr
    const r2 = await worker.fetch(new Request(`${ORIGIN}/signin/start?lang=fr`, {
      method: 'POST',
      headers: { Origin: ORIGIN, 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ csrf, email: 'resume@example.com', next, next_sig: nextSig, 'cf-turnstile-response': 'test-token' }),
    }), testEnv);
    expect(r2.status).toBe(303);
    const u2 = new URL(r2.headers.get('Location'), ORIGIN);
    expect(u2.pathname).toBe('/signin/verify');
    expect(u2.searchParams.get('lang')).toBe('fr');
    expect(sent).toHaveLength(1);
    expect(sent[0].from).toBe('solstone services <support@solstone.app>');
    expect(sent[0].subject).not.toMatch(ISOLATE_RE);
    const code = extractOtp(sent[0]);

    // POST /signin/verify?lang=fr -> resumes to /enable/spp?...&lang=fr (NOT reverting to de)
    const r3 = await worker.fetch(new Request(`${ORIGIN}/signin/verify?lang=fr`, {
      method: 'POST',
      headers: { Origin: ORIGIN, 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ csrf, email: 'resume@example.com', code, next, next_sig: nextSig }),
    }), testEnv);
    expect(r3.status).toBe(303);
    const u3 = new URL(r3.headers.get('Location'), ORIGIN);
    expect(u3.pathname).toBe('/enable/spp');
    expect(u3.searchParams.get('lang')).toBe('fr');
    expect(u3.searchParams.get('nonce')).toBe(NONCE_A);

    // Signed-out /support?lang=de redirects with lang=de outside signed next payload.
    const sup = await worker.fetch(new Request(`${ORIGIN}/support?lang=de`), testEnv);
    expect(sup.status).toBe(303);
    const supUrl = new URL(sup.headers.get('Location'), ORIGIN);
    expect(supUrl.pathname).toBe('/');
    expect(supUrl.searchParams.get('lang')).toBe('de');
    expect(supUrl.searchParams.get('next')).toBeTruthy();
  });
});

describe('AC2 & AC5: per-request isolation across modules and English contract-path pins', () => {
  beforeEach(resetDb);

  it.runIf(HAS_MULTILOCALE)('isolates concurrent de, th, and en-US worker requests across async boundaries', async () => {
    const testEnv = makeTestEnv();
    const [deRes, thRes, enRes, deTerms] = await Promise.all([
      worker.fetch(new Request(`${ORIGIN}/`, { headers: { 'Accept-Language': 'de' } }), testEnv),
      worker.fetch(new Request(`${ORIGIN}/`, { headers: { 'Accept-Language': 'th' } }), testEnv),
      worker.fetch(new Request(`${ORIGIN}/`, { headers: { 'Accept-Language': 'en-US' } }), testEnv),
      worker.fetch(new Request(`${ORIGIN}/terms`, { headers: { 'Accept-Language': 'de' } }), testEnv),
    ]);
    const [deHtml, thHtml, enHtml, deTermsHtml] = await Promise.all([
      deRes.text(), thRes.text(), enRes.text(), deTerms.text(),
    ]);
    expect(deRes.headers.get('Content-Language')).toBe('de');
    expect(thRes.headers.get('Content-Language')).toBe('th');
    expect(enRes.headers.get('Content-Language')).toBe('en');
    expect(deHtml).toContain('<html lang="de" dir="ltr">');
    expect(thHtml).toContain('<html lang="th" dir="ltr">');
    expect(enHtml).toContain('<html lang="en" dir="ltr">');
    expect(deHtml).not.toBe(enHtml);
    expect(thHtml).not.toBe(enHtml);
    expect(deHtml).not.toBe(thHtml);
    // German's privacy policy is published: its Terms link it in German and say nothing is in English.
    expect(deTermsHtml).toContain('href="https://solpbc.org/de/privacy');
    expect(deTermsHtml).not.toContain('english-notice');
    expect(enHtml).not.toContain('/de/privacy');
  });

  it.runIf(HAS_MULTILOCALE)('localizes every non-contract converted module under de and separates ownerDataInventory cache', async () => {
    const run = (locale) => withRequestLocale({ locale, explicitSlug: null, url: new URL(`${ORIGIN}/`), method: 'GET' }, () => ({
      billing: billingServices().map((s) => s.name),
      verify: verifyError(),
      smeUpd: smeJournalUpdateNotice(),
      sppNever: sppNeverPay(),
      closeLine: closeTimingLine(),
      delPrompt: deletionExportPromptLink(),
      delSignIn: deletionStatusSignInLine(),
      delSignInLink: deletionStatusSignInLink(),
      delPast: deletionPastDeadlineLine(),
      eraseJs: backupEraseJs(),
      reclaimJs: backupReclaimJs(),
      enroll: enrollJs(),
      landing: landingJs(),
      draftJs: supportDraftJs(),
      formsJs: supportFormsJs(),
      inventory: ownerDataInventory(),
      closedExp: supportClosedExplanation(),
      exportDoc: composeOwnerExportDocument({ local: { ok: false, error: 'deadline' }, relay: { complete: true }, support: { complete: true } }),
      retained: ownerExportRetainedMechanics(),
      expUnavail: exportServiceUnavailable(),
      expInvalid: exportProofInvalid(),
      supportDetail: renderSupportDetail({ request: { id: 'REQ_1', subject: 's', status: 'open' } }),
      supportPrompt: supportSignInPrompt('/support'),
    }));

    const en = run('en-US');
    const de = run('de');
    const enAgain = run('en-US');

    expect(en.inventory).toBe(enAgain.inventory);
    expect(de.inventory).not.toBe(en.inventory);
    expect(de.inventory[0].description).not.toBe(en.inventory[0].description);
    expect(de.billing).not.toEqual(en.billing);
    expect(de.verify).not.toBe(en.verify);
    expect(de.smeUpd).not.toBe(en.smeUpd);
    expect(de.sppNever).not.toBe(en.sppNever);
    expect(de.closeLine).not.toBe(en.closeLine);
    expect(de.delPrompt).not.toBe(en.delPrompt);
    expect(de.delSignIn).not.toBe(en.delSignIn);
    expect(de.delSignInLink).not.toBe(en.delSignInLink);
    expect(de.delPast).not.toBe(en.delPast);
    expect(de.eraseJs).not.toBe(en.eraseJs);
    expect(de.reclaimJs).not.toBe(en.reclaimJs);
    expect(de.enroll).not.toBe(en.enroll);
    expect(de.landing).not.toBe(en.landing);
    expect(de.draftJs).not.toBe(en.draftJs);
    expect(de.formsJs).not.toBe(en.formsJs);
    expect(de.closedExp.description).not.toBe(en.closedExp.description);
    expect(de.exportDoc.legs.local.reason.description).not.toBe(en.exportDoc.legs.local.reason.description);
    expect(JSON.stringify(de.retained)).not.toBe(JSON.stringify(en.retained));
    expect(de.expUnavail).not.toBe(en.expUnavail);
    expect(de.expInvalid).not.toBe(en.expInvalid);
    expect(de.supportDetail).not.toBe(en.supportDetail);
    expect(de.supportPrompt).not.toBe(en.supportPrompt);

    // deletion.js and emails.js (/transparency) request-time localization through worker.fetch.
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    const [enTrans, deTrans] = await Promise.all([
      worker.fetch(new Request(`${ORIGIN}/transparency`, { headers: { Cookie: session.cookie, 'Accept-Language': 'en-US' } }), testEnv).then((r) => r.text()),
      worker.fetch(new Request(`${ORIGIN}/transparency`, { headers: { Cookie: session.cookie, 'Accept-Language': 'de' } }), testEnv).then((r) => r.text()),
    ]);
    expect(deTrans).not.toBe(enTrans);

    const [enDel, deDel] = await Promise.all([
      worker.fetch(new Request(`${ORIGIN}/account/delete/cancel`, {
        method: 'POST',
        headers: { Cookie: session.cookie, Origin: ORIGIN, 'Accept-Language': 'en-US' },
      }), testEnv).then((r) => r.text()),
      worker.fetch(new Request(`${ORIGIN}/account/delete/cancel`, {
        method: 'POST',
        headers: { Cookie: session.cookie, Origin: ORIGIN, 'Accept-Language': 'de' },
      }), testEnv).then((r) => r.text()),
    ]);
    expect(deDel).not.toBe(enDel);
  });

  it.runIf(HAS_MULTILOCALE)('keeps untranslated contract steps, tickets, push alert, and From header English under de', async () => {
    const cancelInput = {
      service: 'spl_hosted',
      serviceName: 'private network',
      price: '$20',
      interval: 'year',
      endDate: 'December 1, 2027',
      email: 'owner@example.com',
      name: 'Ada',
      reason: 'moving',
      submitted: 'December 7, 2026, 12:00 UTC',
      endsToday: false,
      refund: '$10',
      refundMonths: 6,
      cause: true,
      windowDate: 'December 21, 2026',
    };
    const withdrawalDef = { slug: 'private-network', service: 'spl_hosted', name: 'private network', path: '/private-network' };
    const withdrawalArgs = {
      def: withdrawalDef,
      menu: {},
      csrf: 'csrf',
      primaryEmail: 'owner@example.com',
      state: 'open',
      purchasedAt: 1_796_000_000,
      renewed: true,
      boughtAt: 1_764_000_000,
      monthsLeft: 11,
      ruleShown: true,
      plan: { unitAmount: 2000, interval: 'year' },
      statement: 'stmt',
    };

    const runContract = (locale) => withRequestLocale({ locale, explicitSlug: null }, () => ({
      cancelEmail: renderCancellationEmail(cancelInput),
      causeTicket: cancelCauseTicket(cancelInput),
      thanks: renderThanksNote({ service: 'spl_hosted' }),
      legalAck: renderLegalNotice({ kind: 'ack', service: 'spl_hosted', interval: 'year', unitAmount: 2000 }),
      withdrawAck: renderWithdrawalAck({
        service: 'spl_hosted', interval: 'year', unitAmount: 2000,
        purchasedAt: 1_796_000_000, submittedAtMs: 1_796_100_000_000, primaryEmail: 'owner@example.com',
      }),
      withdrawCard: renderWithdrawal(withdrawalArgs).match(/<div class="card">[\s\S]*?<\/div>/)?.[0] ?? '',
      withdrawBack: renderWithdrawal(withdrawalArgs).match(/<a class="back"[^>]*>[\s\S]*?<\/a>/)?.[0] ?? '',
      cancelFormCard: renderCancelContract({
        menu: {}, csrf: 'c', primaryEmail: 'owner@example.com',
        choice: { def: withdrawalDef, offered: true },
        view: {
          serviceName: 'private network', price: '$20', interval: 'year',
          purchaseDate: 'December 1, 2026', earliestDate: 'December 1, 2027',
          earliestIsPeriodEnd: true, earliestToday: false, refund: '$10', refundMonths: 6,
        },
      }).match(/<div class="card">[\s\S]*?<\/div>/)?.[0] ?? '',
      cancelReviewCard: renderCancelContractReview({
        menu: {}, csrf: 'c', statement: 's',
        input: { slug: 'private-network', name: 'Ada', type: 'cause', reason: 'moving', end: 'earliest' },
        declaration: cancelInput,
      }).match(/<div class="card">[\s\S]*?<\/div>/)?.[0] ?? '',
      cancelDoneCard: renderCancelContractDone({
        menu: {}, declaration: cancelInput, emailed: true, backHref: '/private-network',
      }).match(/<div class="card">[\s\S]*?<\/div>/)?.[0] ?? '',
      pushAlert: FIXED_ALERT_BODY,
    }));

    const en = runContract('en-US');
    const de = runContract('de');

    if (!CANCEL_LOCALES.includes('de')) expect(de.cancelEmail).toEqual(en.cancelEmail);
    expect(de.causeTicket).toEqual(en.causeTicket);
    expect(de.thanks).toEqual(en.thanks);
    expect(de.legalAck).toEqual(en.legalAck);
    if (!WITHDRAWAL_LOCALES.includes('de')) {
      expect(de.withdrawAck).toEqual(en.withdrawAck);
      expect(de.withdrawCard).toBe(en.withdrawCard);
      expect(de.withdrawBack).toBe(en.withdrawBack);
    }
    if (!CANCEL_LOCALES.includes('de')) expect(de.cancelFormCard).toBe(en.cancelFormCard);
    if (!CANCEL_LOCALES.includes('de')) expect(de.cancelReviewCard).toBe(en.cancelReviewCard);
    if (!CANCEL_LOCALES.includes('de')) expect(de.cancelDoneCard).toBe(en.cancelDoneCard);
    expect(de.pushAlert).toBe(english(() => FIXED_ALERT_BODY));

    for (const blob of [
      de.cancelEmail.subject, de.cancelEmail.text, de.cancelEmail.html,
      de.causeTicket.subject, de.causeTicket.description,
      de.thanks.subject, de.thanks.text,
      de.withdrawAck.subject, de.withdrawAck.text,
      ...(CANCEL_LOCALES.includes('de') ? [] : [de.cancelFormCard, de.cancelReviewCard, de.cancelDoneCard]),
    ]) {
      expect(blob).not.toMatch(ISOLATE_RE);
    }

    // Inline transactional emails localize subject & body, keep ASCII From, and avoid isolate marks in subjects.
    const { testEnv: enMailEnv, sent: enSent } = makeFakeEmailEnv();
    const { testEnv: deMailEnv, sent: deSent } = makeFakeEmailEnv();
    await withRequestLocale({ locale: 'en-US' }, async () => {
      await sendOtpEmail({ env: enMailEnv, address: 'a@example.com', code: '123456' });
      await sendVerifyEmail({ env: enMailEnv, address: 'a@example.com', code: '654321' });
      await sendDeletionProofEmail({ env: enMailEnv, address: 'a@example.com', code: '112233', purpose: 'delete' });
    });
    await withRequestLocale({ locale: 'de' }, async () => {
      await sendOtpEmail({ env: deMailEnv, address: 'a@example.com', code: '123456' });
      await sendVerifyEmail({ env: deMailEnv, address: 'a@example.com', code: '654321' });
      await sendDeletionProofEmail({ env: deMailEnv, address: 'a@example.com', code: '112233', purpose: 'delete' });
    });
    for (let i = 0; i < 3; i++) {
      expect(deSent[i].from).toBe('solstone services <support@solstone.app>');
      expect(deSent[i].subject).not.toMatch(ISOLATE_RE);
      expect(deSent[i].subject).not.toBe(enSent[i].subject);
      expect(deSent[i].text).not.toBe(enSent[i].text);
      // Each email names its language. The Korean line rule stays out of the others.
      expect(enSent[i].html).toContain('<html lang="en"><body ');
      expect(deSent[i].html).toContain('<html lang="de"><body ');
      expect(deSent[i].html).not.toContain('keep-all');
    }
  });
});

describe('the services Terms in the reader\'s language', () => {
  const HEADING_NOTICE = /\n<p class="disclosure english-notice"[^>]*>([\s\S]*?)<\/p>/;
  const CONTENTS_SUMMARY = /(<details class="terms-links fold"><summary>)[\s\S]*?(<\/summary>)/;
  const read = (locale) => withRequestLocale({ locale }, () => {
    const page = renderServicesTerms();
    const [, main, footer] = page.match(/<main[^>]*>([\s\S]*)(<footer[\s\S]*<\/footer>)/);
    const [, doc] = main.match(/(<div(?: lang="en")?><span id="content"[\s\S]*<\/div>)\s*$/);
    const headingNoticeMatch = main.match(HEADING_NOTICE);
    return {
      translated: termsTranslated(),
      title: page.match(/<title>(.*?)<\/title>/)[1],
      heading: main.match(/<h1>(.*?)<\/h1>/)[1],
      underHeading: headingNoticeMatch !== null,
      headingNotice: headingNoticeMatch ? headingNoticeMatch[1].replace(/<\/?a[^>]*>/g, '') : '',
      // Compare the Terms document itself; page navigation chrome (back link, language picker,
      // and the "on this page" toggle label) is intentionally localized even when Terms stay English.
      text: doc.replace(CONTENTS_SUMMARY, '$1$2'),
      footer: footer.replace(/<\/?a[^>]*>/g, ''),
      full: htmlText('account.portal.english.notice'),
      withTerms: englishNoticeId() && htmlText(englishNoticeId()),
    };
  });
  const en = read(SOURCE_LOCALE);

  it('shows English readers the Terms and no notice', () => {
    expect(en.translated).toBe(false);
    expect(en.underHeading).toBe(false);
    expect(en.footer).not.toContain('english-notice');
  });

  it.each(PACKAGED_LOCALES.filter((locale) => locale !== SOURCE_LOCALE))('%s: the whole document or English, and a notice that agrees', (locale) => {
    const page = read(locale);
    expect(page.translated).toBe(TERMS_LOCALES.includes(locale));
    if (TERMS_LOCALES.includes(locale)) {
      expect(page.title).not.toBe(en.title);
      expect(page.heading).toBe(page.title);
      expect(page.text).not.toBe(en.text);
      expect(page.text).not.toMatch(ISOLATE_RE);
      expect(page.underHeading).toBe(false);
      if (page.withTerms === null) expect(page.footer).not.toContain('english-notice');
      else expect(page.footer).toContain(page.withTerms);
      expect(page.footer).not.toContain(page.full);
    } else {
      expect(page.title).toBe(en.title);
      expect(page.text).toBe(en.text);
      expect(page.underHeading).toBe(true);
      expect(page.headingNotice).toContain(page.full);
      expect(page.footer).not.toContain('english-notice');
    }
  });
});

describe('AC6: mandatory HMAC consent-locale binding', () => {
  beforeEach(resetDb);

  async function postForm(path, cookie, entries, headers = {}, testEnv = makeTestEnv({ ...SALE })) {
    const body = entries instanceof FormData ? entries : new URLSearchParams(entries);
    const reqHeaders = { Cookie: cookie, Origin: ORIGIN, ...headers };
    if (!(entries instanceof FormData)) reqHeaders['Content-Type'] = 'application/x-www-form-urlencoded';
    return worker.fetch(new Request(`${ORIGIN}${path}`, { method: 'POST', headers: reqHeaders, body }), testEnv);
  }

  it('embeds signed consent_disclosure on GET /enable/spp and GET /enable/solstone-me and guards verifyConsentDisclosure inputs', async () => {
    const testEnv = makeTestEnv({ ...SALE });
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const sppGet = await worker.fetch(new Request(`${ORIGIN}/enable/spp?nonce=${NONCE_A}&instance=${INSTANCE_A}`, {
      headers: { Cookie: session.cookie },
    }), testEnv);
    expect(sppGet.status).toBe(200);
    const sppToken = extractHidden(await sppGet.text(), 'consent_disclosure');
    expect(sppToken).toBeTruthy();
    expect(await verifyConsentDisclosure(sppToken, {
      accountId: account.accountId, baseVersion: SPP_CONSENT_DISCLOSURE_VERSION, instanceId: INSTANCE_A, nonce: NONCE_A, service: 'spp',
    }, testEnv)).toBe(`${SPP_CONSENT_DISCLOSURE_VERSION}@en-US`);

    const smeGet = await worker.fetch(new Request(`${ORIGIN}/enable/solstone-me?nonce=${NONCE_A}&instance=${INSTANCE_A}`, {
      headers: { Cookie: session.cookie },
    }), testEnv);
    expect(smeGet.status).toBe(200);
    const smeToken = extractHidden(await smeGet.text(), 'consent_disclosure');
    expect(smeToken).toBeTruthy();
    expect(await verifyConsentDisclosure(smeToken, {
      accountId: account.accountId, baseVersion: SME_CONSENT_DISCLOSURE_VERSION, instanceId: INSTANCE_A, nonce: NONCE_A, service: 'sme',
    }, testEnv)).toBe(`${SME_CONSENT_DISCLOSURE_VERSION}@en-US`);

    // Missing/undefined input fields fail closed with null instead of throwing.
    expect(await verifyConsentDisclosure(sppToken, {}, testEnv)).toBeNull();
    expect(await verifyConsentDisclosure(sppToken, undefined, testEnv)).toBeNull();
    expect(await verifyConsentDisclosure(sppToken, {
      accountId: account.accountId, baseVersion: SPP_CONSENT_DISCLOSURE_VERSION, instanceId: undefined, nonce: NONCE_A, service: 'spp',
    }, testEnv)).toBeNull();
    expect(await verifyConsentDisclosure(sppToken, {
      accountId: account.accountId, baseVersion: SPP_CONSENT_DISCLOSURE_VERSION, instanceId: INSTANCE_A, nonce: NONCE_A, service: 'spp',
    }, { HMAC_PEPPER: '' })).toBeNull();
    await expect(signConsentDisclosure({
      accountId: account.accountId, baseVersion: SPP_CONSENT_DISCLOSURE_VERSION, instanceId: INSTANCE_A, nonce: NONCE_A, service: 'spp',
    }, { HMAC_PEPPER: '' })).rejects.toThrow(/HMAC_PEPPER/);
  });

  it.each(['spp', 'sme'])('%s: rejects every invalid/replayed/tampered consent_disclosure with 400 and zero D1 writes, and accepts the re-rendered fresh token', async (service) => {
    const testEnv = makeTestEnv({ ...SALE });
    const account = await seedAccount({ testEnv });
    const other = await seedAccount({ email: 'other@example.com', testEnv });
    await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
    const session = await seedSession(account.accountId, { testEnv });
    const path = service === 'spp' ? '/enable/spp/confirm' : '/enable/solstone-me/confirm';
    const baseVersion = service === 'spp' ? SPP_CONSENT_DISCLOSURE_VERSION : SME_CONSENT_DISCLOSURE_VERSION;
    const otherService = service === 'spp' ? 'sme' : 'spp';
    const otherBase = service === 'spp' ? SME_CONSENT_DISCLOSURE_VERSION : SPP_CONSENT_DISCLOSURE_VERSION;

    const valid = await signConsentDisclosure({
      accountId: account.accountId, baseVersion, instanceId: INSTANCE_A, nonce: NONCE_A, service,
    }, testEnv);
    const wrongSecret = await signConsentDisclosure({
      accountId: account.accountId, baseVersion, instanceId: INSTANCE_A, nonce: NONCE_A, service,
    }, { ...testEnv, HMAC_PEPPER: 'different-pepper' });
    const otherAccount = await signConsentDisclosure({
      accountId: other.accountId, baseVersion, instanceId: INSTANCE_A, nonce: NONCE_A, service,
    }, testEnv);
    const otherNonce = await signConsentDisclosure({
      accountId: account.accountId, baseVersion, instanceId: INSTANCE_A, nonce: NONCE_B, service,
    }, testEnv);
    const otherInstance = await signConsentDisclosure({
      accountId: account.accountId, baseVersion, instanceId: INSTANCE_B, nonce: NONCE_A, service,
    }, testEnv);
    const emptyInstance = await signConsentDisclosure({
      accountId: account.accountId, baseVersion, instanceId: '', nonce: NONCE_A, service,
    }, testEnv);
    const crossService = await signConsentDisclosure({
      accountId: account.accountId, baseVersion: otherBase, instanceId: INSTANCE_A, nonce: NONCE_A, service: otherService,
    }, testEnv);

    // Real-pepper-signed non-canonical lowercase locale (@en-us) must be rejected.
    const nonCanonVersion = `${baseVersion}@en-us`;
    const nonCanonSig = await framedHmacSha256Base64Url(
      testEnv.HMAC_PEPPER,
      'enable-consent-disclosure-v1',
      canonicalJson({ accountId: account.accountId, disclosureVersion: nonCanonVersion, instanceId: INSTANCE_A, nonce: NONCE_A, service }),
    );
    const nonCanonToken = `${nonCanonVersion}.${nonCanonSig}`;

    // Real-pepper-signed unpackaged locale (@xx) must be rejected.
    const unpackagedVersion = `${baseVersion}@xx`;
    const unpackagedSig = await framedHmacSha256Base64Url(
      testEnv.HMAC_PEPPER,
      'enable-consent-disclosure-v1',
      canonicalJson({ accountId: account.accountId, disclosureVersion: unpackagedVersion, instanceId: INSTANCE_A, nonce: NONCE_A, service }),
    );
    const unpackagedToken = `${unpackagedVersion}.${unpackagedSig}`;

    const basePairs = [
      ['csrf', TEST_CSRF],
      ['nonce', NONCE_A],
      ['action', 'allow'],
      ['instance', INSTANCE_A],
      ['data_ack', 'yes'],
    ];
    const [ver, sig] = valid.split('.');
    const badCases = [
      ['missing', basePairs],
      ['empty', [...basePairs, ['consent_disclosure', '']]],
      ['duplicate', [...basePairs, ['consent_disclosure', valid], ['consent_disclosure', valid]]],
      ['no-dot', [...basePairs, ['consent_disclosure', ver]]],
      ['two-dots', [...basePairs, ['consent_disclosure', `${valid}.extra`]]],
      ['short-sig', [...basePairs, ['consent_disclosure', `${ver}.abc`]]],
      ['tampered-locale', [...basePairs, ['consent_disclosure', `${baseVersion}@fr.${sig}`]]],
      ['tampered-base', [...basePairs, ['consent_disclosure', `other-v5@en-US.${sig}`]]],
      ['non-canonical-case', [...basePairs, ['consent_disclosure', nonCanonToken]]],
      ['unpackaged-locale', [...basePairs, ['consent_disclosure', unpackagedToken]]],
      ['wrong-secret', [...basePairs, ['consent_disclosure', wrongSecret]]],
      ['cross-account', [...basePairs, ['consent_disclosure', otherAccount]]],
      ['cross-nonce', [...basePairs, ['consent_disclosure', otherNonce]]],
      ['cross-instance', [...basePairs, ['consent_disclosure', otherInstance]]],
      ['omitted-instance-at-get', [...basePairs, ['consent_disclosure', emptyInstance]]],
      ['cross-service', [...basePairs, ['consent_disclosure', crossService]]],
    ];

    const before = await snapshotConsentTables();
    let freshHtml = '';
    for (const [label, pairs] of badCases) {
      const res = await postForm(path, session.cookie, pairs, {}, testEnv);
      expect(res.status, label).toBe(400);
      expect(res.headers.get('Cache-Control'), label).toBe('no-store');
      const body = await res.text();
      expect(body, label).toContain(`action="${path}"`);
      expect(body, label).not.toContain('class="lang-picker"');
      freshHtml = body;
      expect(await snapshotConsentTables(), label).toEqual(before);
    }

    // File value in FormData consent_disclosure must also fail closed with 400 and zero writes.
    const fd = new FormData();
    for (const [k, v] of basePairs) fd.append(k, v);
    fd.append('consent_disclosure', new File(['x'], 'tok.txt', { type: 'text/plain' }));
    const fileRes = await postForm(path, session.cookie, fd, {}, testEnv);
    expect(fileRes.status).toBe(400);
    expect(await snapshotConsentTables()).toEqual(before);

    // Re-submitting the freshly minted token from the 400 re-render succeeds with 200.
    const freshToken = extractHidden(freshHtml, 'consent_disclosure');
    expect(freshToken).toBeTruthy();
    const retryRes = await postForm(path, session.cookie, [...basePairs, ['consent_disclosure', freshToken]], {}, testEnv);
    expect(retryRes.status).toBe(200);
  });

  it('preserves Referrer-Policy: no-referrer and proof fields on 400 re-render round-trip, and withholds consent form for unentitled pre-sale SPP', async () => {
    // 1. Unentitled pre-sale SPP returns 400 error without consent form and zero D1 writes.
    const preSaleEnv = makeTestEnv();
    const nonScout = await seedAccount({ email: 'nonscout@example.com', testEnv: preSaleEnv });
    const nonScoutSession = await seedSession(nonScout.accountId, { testEnv: preSaleEnv });
    const beforePre = await snapshotConsentTables();
    const preRes = await postForm('/enable/spp/confirm', nonScoutSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_A, action: 'allow', instance: INSTANCE_A, data_ack: 'yes', consent_disclosure: 'bad.token',
    }, {}, preSaleEnv);
    expect(preRes.status).toBe(400);
    expect(await preRes.text()).not.toContain('action="/enable/spp/confirm"');
    expect(await snapshotConsentTables()).toEqual(beforePre);

    // 2. Mandatory proof mode preserves Referrer-Policy: no-referrer and hidden proof across 400 -> retry 200.
    await resetDb();
    const proofEnv = makeTestEnv({ ...SALE, SERVICE_ENABLE_PROOF_REQUIRED: 'true' });
    const scout = await seedAccount({ email: 'scout@example.com', testEnv: proofEnv });
    await seedScoutApplication({ accountId: scout.accountId, status: 'approved', approved_at: 1_000 });
    const scoutSession = await seedSession(scout.accountId, { testEnv: proofEnv });
    const kp = await generateReachKeyPair();
    const now = Math.floor(Date.now() / 1000);
    const assertion = await mintHomeReachAssertion({
      instanceId: kp.instanceId,
      privateKey: kp.privateKey,
      claims: { scope: 'services.enable', service: 'spp', nonce: NONCE_A, iat: now, exp: now + 1800 },
    });

    const badRes = await postForm('/enable/spp/confirm', scoutSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_A, action: 'allow', instance: kp.instanceId,
      assertion, ca_pubkey: kp.publicKeyPem, data_ack: 'yes', consent_disclosure: 'stale',
    }, {}, proofEnv);
    expect(badRes.status).toBe(400);
    expect(badRes.headers.get('Referrer-Policy')).toBe('no-referrer');
    const reHtml = await badRes.text();
    const reToken = extractHidden(reHtml, 'consent_disclosure');
    const reAssertion = extractHidden(reHtml, 'assertion');
    const rePub = reHtml.match(/<input type="hidden" name="ca_pubkey" value="([^"]*)">/s);
    expect(reToken).toBeTruthy();
    expect(reAssertion).toBe(assertion);
    expect(unescapeAttr(rePub[1])).toBe(kp.publicKeyPem);

    const okRes = await postForm('/enable/spp/confirm', scoutSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_A, action: 'allow', instance: kp.instanceId,
      assertion: reAssertion, ca_pubkey: unescapeAttr(rePub[1]), data_ack: 'yes', consent_disclosure: reToken,
    }, {}, proofEnv);
    expect(okRes.status).toBe(200);
  });

  it('enforces ordering witnesses: bad csrf -> 403, missing data_ack -> 400, duplicate-nonce SPP retry stays idempotent without token', async () => {
    const testEnv = makeTestEnv({ ...SALE });
    const account = await seedAccount({ testEnv });
    const other = await seedAccount({ email: 'other@example.com', testEnv });
    await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
    await seedScoutApplication({ accountId: other.accountId, status: 'approved', approved_at: 1_000 });
    const session = await seedSession(account.accountId, { testEnv });
    const otherSession = await seedSession(other.accountId, { testEnv });

    expect((await postForm('/enable/spp/confirm', session.cookie, {
      csrf: 'wrong', nonce: NONCE_A, action: 'allow', instance: INSTANCE_A, data_ack: 'yes',
    }, {}, testEnv)).status).toBe(403);

    const noAck = await postForm('/enable/spp/confirm', session.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_A, action: 'allow', instance: INSTANCE_A,
    }, {}, testEnv);
    expect(noAck.status).toBe(400);
    expect(await noAck.text()).not.toContain('action="/enable/spp/confirm"');

    const valid = await signConsentDisclosure({
      accountId: account.accountId, baseVersion: SPP_CONSENT_DISCLOSURE_VERSION, instanceId: INSTANCE_A, nonce: NONCE_A, service: 'spp',
    }, testEnv);
    expect((await postForm('/enable/spp/confirm', session.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_A, action: 'allow', instance: INSTANCE_A, data_ack: 'yes', consent_disclosure: valid,
    }, {}, testEnv)).status).toBe(200);

    // Same account duplicate submit without token returns 200 idempotent done; other account returns 409.
    expect((await postForm('/enable/spp/confirm', session.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_A, action: 'allow', instance: INSTANCE_A, data_ack: 'yes',
    }, {}, testEnv)).status).toBe(200);
    expect((await postForm('/enable/spp/confirm', otherSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_A, action: 'allow', instance: INSTANCE_A, data_ack: 'yes',
    }, {}, testEnv)).status).toBe(409);
  });

  it.runIf(HAS_MULTILOCALE)('drift case: GET rendered in de, POST sent with Accept-Language: fr and ?lang=fr still records @de (SPP immediate, SPP waiting, SME), and 400 retry under fr -> de records @fr', async () => {
    const testEnv = makeTestEnv({ ...SALE });
    const scout = await seedAccount({ email: 'scout@example.com', testEnv });
    await seedScoutApplication({ accountId: scout.accountId, status: 'approved', approved_at: 1_000 });
    const scoutSession = await seedSession(scout.accountId, { testEnv });

    // Immediate SPP drift (de -> fr)
    const sppGet = await worker.fetch(new Request(`${ORIGIN}/enable/spp?nonce=${NONCE_A}&instance=${INSTANCE_A}&lang=de`, {
      headers: { Cookie: scoutSession.cookie },
    }), testEnv);
    const sppToken = extractHidden(await sppGet.text(), 'consent_disclosure');
    expect(sppToken.startsWith(`${SPP_CONSENT_DISCLOSURE_VERSION}@de.`)).toBe(true);

    const sppPost = await postForm('/enable/spp/confirm?lang=fr', scoutSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_A, action: 'allow', instance: INSTANCE_A, data_ack: 'yes', consent_disclosure: sppToken,
    }, { 'Accept-Language': 'fr' }, testEnv);
    expect(sppPost.status).toBe(200);
    const sppRow = await workerEnv.DB.prepare('SELECT consent_disclosure_version FROM spp_bindings WHERE account_id = ?').bind(scout.accountId).first();
    expect(sppRow.consent_disclosure_version).toBe(`${SPP_CONSENT_DISCLOSURE_VERSION}@de`);

    // Unpaid waiting SPP drift (de -> fr -> polled under en-US/th)
    const unpaid = await seedAccount({ email: 'unpaid@example.com', testEnv });
    const unpaidSession = await seedSession(unpaid.accountId, { testEnv });
    const waitGet = await worker.fetch(new Request(`${ORIGIN}/enable/spp?nonce=${NONCE_B}&instance=${INSTANCE_B}`, {
      headers: { Cookie: unpaidSession.cookie, 'Accept-Language': 'de' },
    }), testEnv);
    const waitToken = extractHidden(await waitGet.text(), 'consent_disclosure');
    const waitPost = await postForm('/enable/spp/confirm', unpaidSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_B, action: 'allow', instance: INSTANCE_B, data_ack: 'yes', consent_disclosure: waitToken,
    }, { 'Accept-Language': 'fr' }, testEnv);
    expect(waitPost.status).toBe(200);
    await seedEntitlement({
      accountId: unpaid.accountId, service: 'spp_hosted', status: 'active', source: 'stripe',
      sourceRef: 'sub_wait', currentPeriodEnd: Math.floor(Date.now() / 1000) + 86_400,
    });
    const poll = await worker.fetch(new Request(`${ORIGIN}/handoff/spp?nonce=${NONCE_B}`, {
      headers: { 'Accept-Language': 'th' },
    }), testEnv);
    expect(poll.status).toBe(200);
    expect((await poll.json()).state).toBe('approved');
    const waitRow = await workerEnv.DB.prepare('SELECT consent_disclosure_version FROM spp_bindings WHERE account_id = ?').bind(unpaid.accountId).first();
    expect(waitRow.consent_disclosure_version).toBe(`${SPP_CONSENT_DISCLOSURE_VERSION}@de`);

    // SME drift (de -> fr) + stale 400 re-render in fr re-submitted under de records @fr
    const smeGet = await worker.fetch(new Request(`${ORIGIN}/enable/solstone-me?nonce=${NONCE_C}&instance=${INSTANCE_A}&lang=de`, {
      headers: { Cookie: scoutSession.cookie },
    }), testEnv);
    const smeToken = extractHidden(await smeGet.text(), 'consent_disclosure');
    const smePost = await postForm('/enable/solstone-me/confirm', scoutSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_C, action: 'allow', instance: INSTANCE_A, data_ack: 'yes', consent_disclosure: smeToken,
    }, { 'Accept-Language': 'fr' }, testEnv);
    expect(smePost.status).toBe(200);
    const smeRow = await workerEnv.DB.prepare('SELECT consent_disclosure_version FROM sme_bindings WHERE account_id = ?').bind(scout.accountId).first();
    expect(smeRow.consent_disclosure_version).toBe(`${SME_CONSENT_DISCLOSURE_VERSION}@de`);

    const staleSme = await postForm('/enable/solstone-me/confirm?lang=fr', scoutSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_D, action: 'allow', instance: INSTANCE_A, data_ack: 'yes', consent_disclosure: 'bad.tok',
    }, { 'Accept-Language': 'fr' }, testEnv);
    expect(staleSme.status).toBe(400);
    const freshFrToken = extractHidden(await staleSme.text(), 'consent_disclosure');
    expect(freshFrToken.startsWith(`${SME_CONSENT_DISCLOSURE_VERSION}@fr.`)).toBe(true);
    const reSubmitSme = await postForm('/enable/solstone-me/confirm', scoutSession.cookie, {
      csrf: TEST_CSRF, nonce: NONCE_D, action: 'allow', instance: INSTANCE_A, data_ack: 'yes', consent_disclosure: freshFrToken,
    }, { 'Accept-Language': 'de' }, testEnv);
    expect(reSubmitSme.status).toBe(200);
    const smeRow2 = await workerEnv.DB.prepare('SELECT consent_disclosure_version FROM sme_bindings WHERE account_id = ?').bind(scout.accountId).first();
    expect(smeRow2.consent_disclosure_version).toBe(`${SME_CONSENT_DISCLOSURE_VERSION}@fr`);

    // Real-pepper-signed @zh-hans (wrong case) rejected when zh-Hans is packaged.
    const badCaseVer = `${SPP_CONSENT_DISCLOSURE_VERSION}@zh-hans`;
    const badCaseSig = await framedHmacSha256Base64Url(
      testEnv.HMAC_PEPPER,
      'enable-consent-disclosure-v1',
      canonicalJson({ accountId: scout.accountId, disclosureVersion: badCaseVer, instanceId: INSTANCE_A, nonce: '9'.repeat(52), service: 'spp' }),
    );
    expect(await verifyConsentDisclosure(`${badCaseVer}.${badCaseSig}`, {
      accountId: scout.accountId, baseVersion: SPP_CONSENT_DISCLOSURE_VERSION, instanceId: INSTANCE_A, nonce: '9'.repeat(52), service: 'spp',
    }, testEnv)).toBeNull();
  });
});

describe('AC7: zero-JS native <details> footer language picker', () => {
  beforeEach(resetDb);

  it('hides the picker on a single-locale catalog and on showFooter: false pages', async () => {
    const statusHtml = renderDeletionStatus();
    expect(statusHtml).not.toContain('class="lang-picker"');
    if (!HAS_MULTILOCALE) {
      const testEnv = makeTestEnv();
      const body = await (await worker.fetch(new Request(`${ORIGIN}/`), testEnv)).text();
      expect(body).not.toContain('class="lang-picker"');
    }
  });

  it.runIf(HAS_MULTILOCALE)('renders zero-JS picker with autonyms, explicit ?lang=en, preserved query params, reset link only when explicit, no hreflang, deletion confinement, and protocol-relative guard', async () => {
    const testEnv = makeTestEnv();

    // Bare GET / with Accept-Language: de -> picker present, active de, NO reset item, zero <script> inside picker, zero hreflang.
    const bareRes = await worker.fetch(new Request(`${ORIGIN}/`, { headers: { 'Accept-Language': 'de' } }), testEnv);
    const bareHtml = await bareRes.text();
    const barePicker = bareHtml.match(/<details class="lang-picker">[\s\S]*?<\/details>/)?.[0] ?? '';
    expect(barePicker).toBeTruthy();
    expect(barePicker).not.toContain('<script');
    expect(bareHtml).not.toContain('hreflang');
    expect(barePicker).not.toContain('class="lang-picker-reset"');
    expect(barePicker).toContain('href="/?lang=en"');
    expect(barePicker).toContain('aria-current="page"');
    for (const item of pickerLocales()) {
      expect(barePicker).toContain(item.autonym);
      expect(barePicker).toContain(`lang=${item.slug}`);
    }

    // Explicit ?lang=de&lang=fr with multiple preserved params -> reset link strips ALL lang params and keeps other params.
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
    const q = `nonce=${NONCE_A}&instance=${INSTANCE_A}&assertion=a1&ca_pubkey=p1&lang=de&lang=fr`;
    const expRes = await worker.fetch(new Request(`${ORIGIN}/enable/spp?${q}`, {
      headers: { Cookie: session.cookie },
    }), testEnv);
    const expHtml = await expRes.text();
    const expPicker = expHtml.match(/<details class="lang-picker">[\s\S]*?<\/details>/)?.[0] ?? '';
    expect(expPicker).toContain('class="lang-picker-reset"');
    const resetHref = unescapeAttr(expPicker.match(/<li class="lang-picker-reset"><a href="([^"]+)" data-lang-choice>/)?.[1] ?? '');
    const resetUrl = new URL(resetHref, ORIGIN);
    expect(resetUrl.pathname).toBe('/enable/spp');
    expect(resetUrl.searchParams.getAll('lang')).toEqual([]);
    expect(resetUrl.searchParams.get('nonce')).toBe(NONCE_A);
    expect(resetUrl.searchParams.get('instance')).toBe(INSTANCE_A);
    expect(resetUrl.searchParams.get('assertion')).toBe('a1');
    expect(resetUrl.searchParams.get('ca_pubkey')).toBe('p1');

    // Deletion-active page keeps picker links inside /account/delete.
    await workerEnv.DB.prepare(
      "INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at, status_token_hash) VALUES (?, ?, 'frozen', 1, ?, 'tok')",
    ).bind(crypto.randomUUID(), account.accountId, Date.now() + 86_400_000).run();
    const delHtml = await (await worker.fetch(new Request(`${ORIGIN}/account/delete?lang=de`, {
      headers: { Cookie: session.cookie },
    }), testEnv)).text();
    const delPicker = delHtml.match(/<details class="lang-picker">[\s\S]*?<\/details>/)?.[0] ?? '';
    expect(delPicker).toBeTruthy();
    for (const m of delPicker.matchAll(/href="([^"]+)"/g)) {
      const target = unescapeAttr(m[1]);
      expect(target.startsWith('/account/delete')).toBe(true);
    }

    // Protocol-relative 404 path and error pages must not echo untrusted URLs in the footer picker.
    const evilRes = await worker.fetch(new Request(`${ORIGIN}//evil.example?lang=de`), testEnv);
    expect(evilRes.status).toBe(404);
    const evilHtml = await evilRes.text();
    expect(evilHtml).not.toContain('class="lang-picker"');
    expect(evilHtml).not.toContain('//evil.example');

    // Direct languagePicker defense-in-depth when a non-404 page runs on an unsafe pathname.
    const unsafeDirect = withRequestLocale(
      { locale: 'en-US', explicitSlug: null, url: new URL(`${ORIGIN}//evil.example`), method: 'GET' },
      () => renderServicesTerms(),
    );
    expect(unsafeDirect).not.toContain('class="lang-picker"');

    // Credential-change step-up page sanitizes picker next= link rather than echoing raw query.
    const credHtml = await (await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof?next=https://evil.example&lang=de`, {
      headers: { Cookie: session.cookie },
    }), testEnv)).text();
    expect(credHtml).not.toContain('evil.example');
  });
});
