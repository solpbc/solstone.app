import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mockAccountLocale = vi.hoisted(() => vi.fn(() => 'en-US'));

vi.mock('../../i18n/account.mjs', async (importOriginal) => {
  const actual = await importOriginal();
  const TEST_LOCALES = new Set(['en-US', 'de', 'es-419', 'zh-Hans']);
  return {
    ...actual,
    accountLocale: (...args) => mockAccountLocale(...args),
    isPackagedLocale: (tag) => typeof tag === 'string' && (TEST_LOCALES.has(tag) || actual.isPackagedLocale(tag)),
  };
});

import { env as workerEnv } from 'cloudflare:test';
import worker from '../src/index.js';
import { decryptEmail, encryptEmail } from '../src/crypto.js';
import { consentDisclosureVersion, signConsentDisclosure } from '../src/enable.js';
import { SME_CONSENT_DISCLOSURE_VERSION } from '../src/sme-entitlement.js';
import { SPP_CONSENT_DISCLOSURE_VERSION } from '../src/spp-entitlement.js';
import {
  TEST_CSRF,
  makeTestEnv,
  resetDb,
  seedAccount,
  seedEntitlement,
  seedScoutApplication,
  seedSession,
} from './helpers.js';

const ORIGIN = 'https://services.solstone.app';
const INSTANCE_A = '11111111-1111-4111-8111-111111111111';
const NONCE_A = '2'.repeat(52);
const NONCE_B = '3'.repeat(52);
const NONCE_C = '4'.repeat(52);
const SALE = {
  STRIPE_PRICE_SPP_ANNUAL: 'price_test_annual',
  STRIPE_PRICE_SPP_MONTHLY: 'price_test_monthly',
  SPP_PLAN_TERMS: 'test terms',
};
const TABLES = ['spp_bindings', 'sme_bindings', 'service_handoffs', 'spp_mint_audit'];

async function snapshot() {
  const out = {};
  for (const table of TABLES) {
    out[table] = (await workerEnv.DB.prepare(`SELECT * FROM ${table}`).all()).results;
  }
  return out;
}

function postConfirm(path, cookie, body, extraHeaders = {}) {
  return new Request(`${ORIGIN}${path}`, {
    method: 'POST',
    headers: {
      Cookie: cookie,
      Origin: ORIGIN,
      'Content-Type': 'application/x-www-form-urlencoded',
      ...extraHeaders,
    },
    body: new URLSearchParams(body),
  });
}

async function confirmSpp(testEnv, session, { nonce = NONCE_A, instance = INSTANCE_A, extra = {}, headers = {} } = {}) {
  const consentDisclosure = Object.hasOwn(extra, 'consent_disclosure')
    ? extra.consent_disclosure
    : await signConsentDisclosure({
        accountId: session.accountId,
        baseVersion: SPP_CONSENT_DISCLOSURE_VERSION,
        instanceId: instance,
        nonce,
        service: 'spp',
      }, testEnv);
  return worker.fetch(postConfirm('/enable/spp/confirm', session.cookie, {
    csrf: TEST_CSRF,
    nonce,
    action: 'allow',
    instance,
    data_ack: 'yes',
    consent_disclosure: consentDisclosure,
    ...extra,
  }, headers), testEnv);
}

async function confirmSme(testEnv, session, { nonce = NONCE_A, instance = INSTANCE_A, extra = {}, headers = {} } = {}) {
  const consentDisclosure = Object.hasOwn(extra, 'consent_disclosure')
    ? extra.consent_disclosure
    : await signConsentDisclosure({
        accountId: session.accountId,
        baseVersion: SME_CONSENT_DISCLOSURE_VERSION,
        instanceId: instance,
        nonce,
        service: 'sme',
      }, testEnv);
  return worker.fetch(postConfirm('/enable/solstone-me/confirm', session.cookie, {
    csrf: TEST_CSRF,
    nonce,
    action: 'allow',
    instance,
    data_ack: 'yes',
    consent_disclosure: consentDisclosure,
    ...extra,
  }, headers), testEnv);
}

function pollSpp(testEnv, nonce = NONCE_A, headers = {}) {
  return worker.fetch(new Request(`${ORIGIN}/handoff/spp?nonce=${nonce}`, { headers }), testEnv);
}

async function sppBinding(accountId, instanceId = INSTANCE_A) {
  return workerEnv.DB
    .prepare('SELECT consent_acked_at, consent_disclosure_version FROM spp_bindings WHERE account_id = ? AND instance_id = ?')
    .bind(accountId, instanceId)
    .first();
}

async function smeBinding(accountId, instanceId = INSTANCE_A) {
  return workerEnv.DB
    .prepare('SELECT consent_acked_at, consent_disclosure_version FROM sme_bindings WHERE account_id = ? AND instance_id = ?')
    .bind(accountId, instanceId)
    .first();
}

async function seedPaidSpp(accountId, nowMs = Date.now()) {
  await seedEntitlement({
    accountId,
    service: 'spp_hosted',
    status: 'active',
    source: 'stripe',
    sourceRef: 'sub_spp_locale_test',
    currentPeriodEnd: Math.floor(nowMs / 1000) + 86400,
  });
}

async function latestHandoffRow() {
  return workerEnv.DB
    .prepare('SELECT handoff_hash, payload_encrypted, consumed_at FROM service_handoffs')
    .first();
}

async function setupAccount(envOverrides = {}) {
  const testEnv = makeTestEnv({ ...SALE, ...envOverrides });
  const account = await seedAccount({ testEnv });
  const session = await seedSession(account.accountId, { testEnv });
  return { testEnv, account, session };
}

describe('consentDisclosureVersion helper', () => {
  beforeEach(() => {
    mockAccountLocale.mockReset();
    mockAccountLocale.mockReturnValue('en-US');
  });

  it('formats <base>@<locale> for English and non-English BCP 47 tags', () => {
    expect(consentDisclosureVersion(SPP_CONSENT_DISCLOSURE_VERSION, 'en-US')).toBe('spp-consent-v5-short-cards@en-US');
    expect(consentDisclosureVersion(SPP_CONSENT_DISCLOSURE_VERSION, 'de')).toBe('spp-consent-v5-short-cards@de');
    expect(consentDisclosureVersion(SPP_CONSENT_DISCLOSURE_VERSION, 'es-419')).toBe('spp-consent-v5-short-cards@es-419');
    expect(consentDisclosureVersion(SME_CONSENT_DISCLOSURE_VERSION, 'zh-Hans')).toBe(`${SME_CONSENT_DISCLOSURE_VERSION}@zh-Hans`);
  });

  it('throws on missing, empty, non-string, whitespace, control-char, or @-containing baseVersion', () => {
    for (const bad of [undefined, null, 123, '', '  ', 'spp v4', 'spp@v4', 'spp\nv4', 'spp\x00v4']) {
      expect(() => consentDisclosureVersion(bad, 'en-US')).toThrow(/invalid consent disclosure base version/);
    }
  });

  it('throws on explicit null, non-string, empty, whitespace, control-char, or @-containing locale', () => {
    for (const bad of [null, 123, '', '  ', 'en US', ' de', 'de\n', 'de\x00', 'de@foo', '@']) {
      expect(() => consentDisclosureVersion(SPP_CONSENT_DISCLOSURE_VERSION, bad)).toThrow(/invalid consent disclosure locale/);
    }
  });

  it('resolves omitted or undefined locale via accountLocale() and throws when accountLocale() returns invalid', () => {
    mockAccountLocale.mockReturnValue('de');
    expect(consentDisclosureVersion(SPP_CONSENT_DISCLOSURE_VERSION)).toBe('spp-consent-v5-short-cards@de');
    expect(consentDisclosureVersion(SPP_CONSENT_DISCLOSURE_VERSION, undefined)).toBe('spp-consent-v5-short-cards@de');

    for (const bad of [undefined, null, '', '  ', 'de fr', 'de@x', 'de\x07']) {
      mockAccountLocale.mockReturnValue(bad);
      expect(() => consentDisclosureVersion(SPP_CONSENT_DISCLOSURE_VERSION)).toThrow(/invalid consent disclosure locale/);
      expect(() => consentDisclosureVersion(SPP_CONSENT_DISCLOSURE_VERSION, undefined)).toThrow(/invalid consent disclosure locale/);
    }
  });
});

describe('portal consent records name the locale shown', () => {
  beforeEach(async () => {
    await resetDb();
    mockAccountLocale.mockReset();
    mockAccountLocale.mockReturnValue('en-US');
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it.each(['en-US', 'de', 'zh-Hans'])('records immediate scout SPP consent with locale %s and ignores client overrides', async (locale) => {
    const { testEnv, account, session } = await setupAccount();
    await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
    mockAccountLocale.mockReturnValue(locale);

    const res = await confirmSpp(testEnv, session, {
      extra: { locale: 'fr', consent_disclosure_version: 'spoofed@fr' },
      headers: { 'Accept-Language': 'fr,ja;q=0.8' },
    });
    expect(res.status).toBe(200);
    expect(await sppBinding(account.accountId)).toMatchObject({
      consent_disclosure_version: `${SPP_CONSENT_DISCLOSURE_VERSION}@${locale}`,
    });
  });

  it('records immediate paid (entitled_capped) SPP consent with active locale', async () => {
    const { testEnv, account, session } = await setupAccount();
    await seedPaidSpp(account.accountId);
    mockAccountLocale.mockReturnValue('de');

    const res = await confirmSpp(testEnv, session);
    expect(res.status).toBe(200);
    expect(await sppBinding(account.accountId)).toMatchObject({
      consent_disclosure_version: `${SPP_CONSENT_DISCLOSURE_VERSION}@de`,
    });
  });

  it.each([
    ['en-US', true],
    ['en-US', false],
    ['es-419', true],
    ['es-419', false],
  ])('records SME consent with locale %s (entitled=%s) and ignores client overrides', async (locale, entitled) => {
    const { testEnv, account, session } = await setupAccount();
    if (entitled) {
      await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
    }
    mockAccountLocale.mockReturnValue(locale);

    const res = await confirmSme(testEnv, session, {
      extra: { locale: 'fr', consent_disclosure_version: 'spoofed@fr' },
      headers: { 'Accept-Language': 'fr' },
    });
    expect(res.status).toBe(200);
    expect(await smeBinding(account.accountId)).toMatchObject({
      consent_disclosure_version: `${SME_CONSENT_DISCLOSURE_VERSION}@${locale}`,
    });
  });

  it('updates consent_disclosure_version and consent_acked_at on immediate SPP and SME re-consent', async () => {
    const t1 = Date.now();
    const t2 = t1 + 60_000;
    const nowSpy = vi.spyOn(Date, 'now').mockReturnValue(t1);
    const { testEnv, account, session } = await setupAccount();
    await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });

    mockAccountLocale.mockReturnValue('en-US');
    expect((await confirmSpp(testEnv, session, { nonce: NONCE_A })).status).toBe(200);
    expect((await confirmSme(testEnv, session, { nonce: NONCE_B })).status).toBe(200);
    expect(await sppBinding(account.accountId)).toEqual({
      consent_acked_at: t1,
      consent_disclosure_version: `${SPP_CONSENT_DISCLOSURE_VERSION}@en-US`,
    });
    expect(await smeBinding(account.accountId)).toEqual({
      consent_acked_at: t1,
      consent_disclosure_version: `${SME_CONSENT_DISCLOSURE_VERSION}@en-US`,
    });

    nowSpy.mockReturnValue(t2);
    mockAccountLocale.mockReturnValue('de');
    expect((await confirmSpp(testEnv, session, { nonce: NONCE_C })).status).toBe(200);
    expect((await confirmSme(testEnv, session, { nonce: '5'.repeat(52) })).status).toBe(200);
    expect(await sppBinding(account.accountId)).toEqual({
      consent_acked_at: t2,
      consent_disclosure_version: `${SPP_CONSENT_DISCLOSURE_VERSION}@de`,
    });
    expect(await smeBinding(account.accountId)).toEqual({
      consent_acked_at: t2,
      consent_disclosure_version: `${SME_CONSENT_DISCLOSURE_VERSION}@de`,
    });
  });

  it('fixes SPP locale on awaiting_subscription handoff and never reads accountLocale() on poll', async () => {
    const ackTime = Date.now();
    const pollTime = ackTime + 120_000;
    const nowSpy = vi.spyOn(Date, 'now').mockReturnValue(ackTime);
    const { testEnv, account, session } = await setupAccount();

    mockAccountLocale.mockReturnValue('de');
    const confirmed = await confirmSpp(testEnv, session);
    expect(confirmed.status).toBe(200);
    expect(await sppBinding(account.accountId)).toBeNull();

    const stored = await latestHandoffRow();
    const waiting = JSON.parse(await decryptEmail(stored.payload_encrypted, testEnv));
    expect(waiting).toMatchObject({
      state: 'awaiting_subscription',
      instance_id: INSTANCE_A,
      consent_acked_at: ackTime,
      consent_disclosure_version: `${SPP_CONSENT_DISCLOSURE_VERSION}@de`,
    });

    // A duplicate submit with the same nonce after locale changes must preserve @de.
    mockAccountLocale.mockReturnValue('en-US');
    expect((await confirmSpp(testEnv, session)).status).toBe(200);
    const afterDup = JSON.parse(await decryptEmail((await latestHandoffRow()).payload_encrypted, testEnv));
    expect(afterDup.consent_disclosure_version).toBe(`${SPP_CONSENT_DISCLOSURE_VERSION}@de`);

    // Later journal poll runs under en-US + Accept-Language: fr without touching accountLocale().
    nowSpy.mockReturnValue(pollTime);
    await seedPaidSpp(account.accountId, pollTime);
    mockAccountLocale.mockClear();
    mockAccountLocale.mockReturnValue('en-US');
    const approved = await pollSpp(testEnv, NONCE_A, { 'Accept-Language': 'fr' });
    expect(approved.status).toBe(200);
    expect((await approved.json()).state).toBe('approved');
    expect(mockAccountLocale).toHaveBeenCalledTimes(0);
    expect(await sppBinding(account.accountId)).toEqual({
      consent_acked_at: ackTime,
      consent_disclosure_version: `${SPP_CONSENT_DISCLOSURE_VERSION}@de`,
    });
  });

  it('a failed read while it waits says "nothing yet" and spends nothing; a retry turns it on', async () => {
    for (const failing of ['FROM service_handoffs', 'FROM entitlements']) {
      await resetDb();
      const { testEnv, account, session } = await setupAccount();
      expect((await confirmSpp(testEnv, session)).status).toBe(200);
      await seedPaidSpp(account.accountId);
      const real = testEnv.DB;
      let failed = 0;
      testEnv.DB = new Proxy(real, { get(target, key) {
        const value = target[key];
        if (key === 'prepare') {
          return (sql) => {
            if (!sql.includes(failing)) return target.prepare(sql);
            failed++;
            throw new Error('D1_ERROR: read failed');
          };
        }
        return typeof value === 'function' ? value.bind(target) : value;
      } });
      expect((await pollSpp(testEnv)).status).toBe(204);
      expect(failed).toBe(1);
      testEnv.DB = real;
      expect((await latestHandoffRow()).consumed_at).toBeNull();
      const answered = await pollSpp(testEnv);
      expect(answered.status).toBe(200);
      expect((await answered.json()).state).toBe('approved');
    }
  });

  it('overwrites an existing SPP binding via awaiting_subscription using the waiting ack time and locale', async () => {
    const t1 = Date.now();
    const t2 = t1 + 60_000;
    const t3 = t2 + 120_000;
    const nowSpy = vi.spyOn(Date, 'now').mockReturnValue(t1);
    const { testEnv, account, session } = await setupAccount();

    await seedPaidSpp(account.accountId, t1);
    mockAccountLocale.mockReturnValue('en-US');
    expect((await confirmSpp(testEnv, session, { nonce: NONCE_A })).status).toBe(200);

    // Lapse the subscription so re-consent enters awaiting_subscription at t2 under de.
    await seedEntitlement({
      accountId: account.accountId,
      service: 'spp_hosted',
      status: 'lapsed',
      source: 'stripe',
      sourceRef: 'sub_spp_locale_test',
      currentPeriodEnd: Math.floor(t1 / 1000) - 30 * 86400,
    });
    nowSpy.mockReturnValue(t2);
    mockAccountLocale.mockReturnValue('de');
    expect((await confirmSpp(testEnv, session, { nonce: NONCE_B })).status).toBe(200);

    nowSpy.mockReturnValue(t3);
    await seedPaidSpp(account.accountId, t3);
    mockAccountLocale.mockClear();
    mockAccountLocale.mockReturnValue('en-US');
    const approved = await pollSpp(testEnv, NONCE_B);
    expect(approved.status).toBe(200);
    expect((await approved.json()).state).toBe('approved');
    expect(mockAccountLocale).toHaveBeenCalledTimes(0);
    expect(await sppBinding(account.accountId)).toEqual({
      consent_acked_at: t2,
      consent_disclosure_version: `${SPP_CONSENT_DISCLOSURE_VERSION}@de`,
    });
  });

  it('preserves an in-flight legacy bare spp-consent-v4-audio-return waiting handoff verbatim', async () => {
    const { testEnv, account, session } = await setupAccount();
    expect((await confirmSpp(testEnv, session)).status).toBe(200);
    const row = await latestHandoffRow();
    const payload = JSON.parse(await decryptEmail(row.payload_encrypted, testEnv));
    payload.consent_disclosure_version = 'spp-consent-v4-audio-return';
    await workerEnv.DB
      .prepare('UPDATE service_handoffs SET payload_encrypted = ? WHERE handoff_hash = ?')
      .bind(await encryptEmail(JSON.stringify(payload), testEnv), row.handoff_hash)
      .run();

    await seedPaidSpp(account.accountId);
    mockAccountLocale.mockClear();
    mockAccountLocale.mockReturnValue('de');
    const approved = await pollSpp(testEnv);
    expect(approved.status).toBe(200);
    expect((await approved.json()).state).toBe('approved');
    expect(mockAccountLocale).toHaveBeenCalledTimes(0);
    expect(await sppBinding(account.accountId)).toMatchObject({
      consent_disclosure_version: 'spp-consent-v4-audio-return',
    });
  });

  describe('malformed waiting consent_disclosure_version fails closed with 410 before consuming', () => {
    const cases = [
      ['missing', Symbol('missing')],
      ['null', null],
      ['empty', ''],
      ['spaces', '  '],
      ['bare-at', '@'],
      ['leading-at', '@de'],
      ['trailing-at', 'spp-consent@'],
      ['internal-space', 'spp-consent@en US'],
      ['leading-space', ' spp-consent@de'],
      ['trailing-newline', 'spp-consent@de\n'],
      ['control-char', 'spp-consent@de\x00'],
      ['double-at', 'a@b@c'],
      ['number', 123],
      ['non-legacy-bare', 'spp-consent-v5-future'],
      ['literal-undefined', 'undefined'],
    ];

    it('control twin: unmutated waiting handoff returns 200 approved', async () => {
      const { testEnv, account, session } = await setupAccount();
      expect((await confirmSpp(testEnv, session)).status).toBe(200);
      await seedPaidSpp(account.accountId);
      const res = await pollSpp(testEnv);
      expect(res.status).toBe(200);
      expect((await res.json()).state).toBe('approved');
    });

    it.each(cases)('rejects %s when entitled without consuming or writing bindings/audit', async (_label, badValue) => {
      const { testEnv, account, session } = await setupAccount();
      expect((await confirmSpp(testEnv, session)).status).toBe(200);
      const row = await latestHandoffRow();
      const payload = JSON.parse(await decryptEmail(row.payload_encrypted, testEnv));
      if (typeof badValue === 'symbol') delete payload.consent_disclosure_version;
      else payload.consent_disclosure_version = badValue;
      await workerEnv.DB
        .prepare('UPDATE service_handoffs SET payload_encrypted = ? WHERE handoff_hash = ?')
        .bind(await encryptEmail(JSON.stringify(payload), testEnv), row.handoff_hash)
        .run();

      await seedPaidSpp(account.accountId);
      const before = await snapshot();
      mockAccountLocale.mockClear();
      const res = await pollSpp(testEnv);
      expect(res.status).toBe(410);
      expect(await res.json()).toEqual({ error: 'gone' });
      expect(mockAccountLocale).toHaveBeenCalledTimes(0);
      expect((await latestHandoffRow()).consumed_at).toBeNull();
      expect(await snapshot()).toEqual(before);
    });

    it('rejects malformed waiting handoff when unpaid instead of returning needs_subscription', async () => {
      const { testEnv, session } = await setupAccount();
      expect((await confirmSpp(testEnv, session)).status).toBe(200);
      const row = await latestHandoffRow();
      const payload = JSON.parse(await decryptEmail(row.payload_encrypted, testEnv));
      payload.consent_disclosure_version = 'spp-consent-v5-future';
      await workerEnv.DB
        .prepare('UPDATE service_handoffs SET payload_encrypted = ? WHERE handoff_hash = ?')
        .bind(await encryptEmail(JSON.stringify(payload), testEnv), row.handoff_hash)
        .run();

      const before = await snapshot();
      mockAccountLocale.mockClear();
      const res = await pollSpp(testEnv);
      expect(res.status).toBe(410);
      expect(await res.json()).toEqual({ error: 'gone' });
      expect(mockAccountLocale).toHaveBeenCalledTimes(0);
      expect(await snapshot()).toEqual(before);
    });
  });

  it.each([undefined, ''])('fails closed with zero writes when accountLocale() returns %j', async (badLocale) => {
    // Immediate SPP (entitled scout)
    {
      await resetDb();
      const { testEnv, account, session } = await setupAccount();
      await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
      const before = await snapshot();
      mockAccountLocale.mockReturnValue(badLocale);
      await expect(confirmSpp(testEnv, session)).rejects.toThrow(/invalid consent disclosure locale/);
      expect(await snapshot()).toEqual(before);
    }

    // Waiting SPP (onSale, unpaid)
    {
      await resetDb();
      const { testEnv, session } = await setupAccount();
      const before = await snapshot();
      mockAccountLocale.mockReturnValue(badLocale);
      await expect(confirmSpp(testEnv, session)).rejects.toThrow(/invalid consent disclosure locale/);
      expect(await snapshot()).toEqual(before);
    }

    // SME confirm
    {
      await resetDb();
      const { testEnv, session } = await setupAccount();
      const before = await snapshot();
      mockAccountLocale.mockReturnValue(badLocale);
      await expect(confirmSme(testEnv, session)).rejects.toThrow(/invalid consent disclosure locale/);
      expect(await snapshot()).toEqual(before);
    }
  });
});
