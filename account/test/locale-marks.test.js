import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { elideDates, formatPlanPrice, joinSentences, t, withRequestLocale } from '../../i18n/account.mjs';
import worker from '../src/index.js';
import { renderCancellationEmail } from '../src/cancel-contract.js';
import { renderCoolingOffNotice, renderLegalNotice, renderRulesReminder, renderWithdrawalAck } from '../src/renewal-notices.js';
import { formatLongDate, formatMomentUtc } from '../src/withdrawal-rules.js';
import {
  TEST_CSRF,
  installStripeFetchMock,
  makeTestEnv,
  resetDb,
  seedAccount,
  seedEntitlement,
  seedSession,
} from './helpers.js';

const at = (month, day, hour = 15, minute = 41) => Date.UTC(2027, month - 1, day, hour, minute) / 1000;
const inLocale = (locale, fn) => withRequestLocale({ locale }, fn);
const ENGLISH_MONTH_RE = /\b(?:January|February|March|April|May|June|July|August|September|October|November|December)\b/;
const BURMESE_DATE_RE = /ခုနှစ်|ရက်|၊/;

function cancellation(locale, { day = 23, reason = '', name = '' } = {}) {
  return inLocale(locale, () => renderCancellationEmail({
    service: 'spb_hosted', serviceName: 'example', endsToday: false, name, cause: Boolean(reason), reason,
    email: 'ana@example.com', price: 'US$48', interval: 'x', endDate: formatLongDate(at(1, day), locale), refund: null, refundMonths: null,
    windowDate: formatLongDate(at(3, 11), locale), submitted: formatMomentUtc(at(1, 23), locale),
  }));
}

describe('the marks the code writes around messages', () => {
  it.each([['en-US', '.'], ['de', '.'], ['ko', '.'], ['te', '.'], ['ja', '。'], ['zh-Hans', '。'], ['hi', '।'], ['my', '။'], ['th', '']])(
    'end a sentence in %s with "%s"', (locale, stop) => {
      const { text, html } = cancellation(locale);
      for (const part of [text, html]) {
        expect(part).toMatch(new RegExp(`15:41 UTC${stop === '.' ? '\\.' : stop}(?:\\n|</p>)`));
        expect(part).toMatch(new RegExp(`support@solstone\\.app${stop === '.' ? '\\.' : stop}(?:\\n|</p>)`));
      }
      expect(text).toMatch(new RegExp(`"${stop === '.' ? '\\.' : stop}(?: |[^\\x00-\\x7f])`));
    });

  it('put no space between Japanese or Chinese sentences, and one between others', () => {
    for (const locale of ['ja', 'zh-Hans']) {
      // The space after a bold label stays.
      expect(cancellation(locale).html.replaceAll('</strong> ', '</strong>')).not.toMatch(/。 /);
      expect(inLocale(locale, () => joinSentences('一。', '', '二。'))).toBe('一。二。');
    }
    expect(inLocale('hi', () => joinSentences('एक।', 'दो।'))).toBe('एक। दो।');
    expect(cancellation('en-US').text).toContain('received. January 23, 2027, 15:41 UTC.');
  });

  it('write cents after a comma where the language does', () => {
    for (const [locale, price] of [['vi', 'US$4,99'], ['id', 'US$4,99'], ['de', 'US$4.99'], ['en-US', '$4.99']]) {
      expect(inLocale(locale, () => formatPlanPrice({ unitAmount: 499 }))).toBe(price);
    }
  });

  it('join a name to its address as each language does', () => {
    for (const [locale, joined] of [['ja', 'Ana、ana@'], ['zh-Hans', 'Ana，ana@'], ['de', 'Ana, ana@']]) {
      expect(cancellation(locale, { name: 'Ana' }).text).toContain(joined);
    }
  });

  it('write a moment with a comma, except in Japanese and Chinese', () => {
    expect(formatMomentUtc(at(1, 8), 'ja')).toBe('2027年1月8日 15:41 UTC');
    expect(formatMomentUtc(at(1, 8), 'zh-Hans')).toBe('2027年1月8日 15:41 UTC');
    expect(formatMomentUtc(at(1, 8), 'de')).toBe('8. Januar 2027, 15:41 UTC');
  });

  it('write the first of the month as an ordinal in French and Portuguese', () => {
    expect([1, 11].map((day) => formatLongDate(at(1, day), 'pt-BR'))).toEqual(['1º de janeiro de 2027', '11 de janeiro de 2027']);
    expect([1, 11, 21].map((day) => formatLongDate(at(1, day), 'fr'))).toEqual(['1er janvier 2027', '11 janvier 2027', '21 janvier 2027']);
  });
});

describe('Italian articles before a date', () => {
  it('shorten before the 8th and the 11th only', () => {
    const dates = (day) => `il ${day} marzo 2027, al ${day} marzo 2027, del \u2068${day} marzo 2027\u2069, dal ${day} marzo 2027`;
    for (const day of [8, 11]) {
      expect(elideDates(dates(day), 'it')).toBe(`l'${day} marzo 2027, all'${day} marzo 2027, dell'\u2068${day} marzo 2027\u2069, dall'${day} marzo 2027`);
      expect(elideDates(dates(day), 'es-419')).toBe(dates(day));
    }
    for (const day of [1, 18, 28]) expect(elideDates(dates(day), 'it')).toBe(dates(day));
    expect(elideDates('il 8 per cento', 'it')).toBe('il 8 per cento');
  });

  it('are right in the cancellation email, page message and purchase email', () => {
    const { subject, text, html } = cancellation('it', { day: 8 });
    const page = inLocale('it', () => t('account.withdrawal.youhaveuntiltheendofthe14thdayafter', { date: formatLongDate(at(1, 8), 'it') }));
    const bought = inLocale('it', () => renderLegalNotice({
      kind: 'ack', service: 'spb_hosted', interval: 'year', unitAmount: 4800, rules: true, locale: 'it', withdrawal: { purchasedAt: at(1, 8) },
    }));
    for (const part of [subject, text, html, page, bought.text]) {
      expect(part).not.toMatch(/\b(?:il|al|del|dal) \u2068?8 gennaio/);
    }
    for (const part of [text, bought.text]) expect(part).toContain('8 gennaio 2027');
  });

  it("leave an owner's own words alone", () => {
    for (const reason of ['il 8 gennaio 2027', '8 gennaio 2027: addebitato due volte il 8 gennaio 2027']) {
      expect(cancellation('it', { reason }).text).toContain(`"${reason}"`);
    }
  });
});

describe('Burmese dates and moments', () => {
  const MONTHS = [
    'ဇန်နဝါရီ', 'ဖေဖော်ဝါရီ', 'မတ်', 'ဧပြီ',
    'မေ', 'ဇွန်', 'ဇူလိုင်', 'ဩဂုတ်',
    'စက်တင်ဘာ', 'အောက်တိုဘာ', 'နိုဝင်ဘာ', 'ဒီဇင်ဘာ',
  ];

  beforeEach(async () => {
    await resetDb();
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('format all twelve months with ASCII digits and no leading zero on the day', () => {
    expect(MONTHS.map((_, i) => formatLongDate(at(i + 1, 8), 'my')))
      .toEqual(MONTHS.map((month) => `2027 ခုနှစ် ${month} 8 ရက်`));
    expect(formatLongDate(at(12, 23), 'my')).toBe('2027 ခုနှစ် ဒီဇင်ဘာ 23 ရက်');
    expect(formatLongDate(NaN, 'my')).toBe('');
    expect(formatLongDate(undefined, 'my')).toBe('');
  });

  it('write Marathi dates with 0-9, as the messages do', () => {
    expect(formatLongDate(at(12, 23), 'mr')).toBe('23 डिसेंबर, 2027');
    expect(formatMomentUtc(at(1, 1, 0, 5), 'mr')).toBe('1 जानेवारी, 2027, 00:05 UTC');
  });

  it('separate Burmese dates from UTC times with a Burmese comma', () => {
    expect(formatMomentUtc(at(1, 1, 0, 5), 'my')).toBe('2027 ခုနှစ် ဇန်နဝါရီ 1 ရက်၊ 00:05 UTC');
    expect(formatMomentUtc(at(1, 8, 23, 41), 'my')).toBe('2027 ခုနှစ် ဇန်နဝါရီ 8 ရက်၊ 23:41 UTC');
    expect(formatMomentUtc(at(1, 8, 23, 41), 'en-US')).toBe('January 8, 2027, 23:41 UTC');
    expect(formatMomentUtc(NaN, 'my')).toBe('');
    expect(formatMomentUtc(undefined, 'my')).toBe('');
  });

  it('render renewed Burmese withdrawal receipts without English months and keep English emails English under ambient Burmese', () => {
    const ack = renderWithdrawalAck({
      service: 'spb_hosted',
      interval: 'year',
      unitAmount: 4800,
      purchasedAt: at(2, 8),
      renewed: true,
      boughtAt: Date.UTC(2026, 1, 8, 12, 0) / 1000,
      submittedAtMs: at(2, 10, 23, 41) * 1000,
      primaryEmail: 'ana@example.com',
    }, 'my');
    for (const part of [ack.subject, ack.text, ack.html]) {
      expect(part).not.toMatch(ENGLISH_MONTH_RE);
    }
    for (const part of [ack.text, ack.html]) {
      expect(part).toContain('2026 ခုနှစ် ဖေဖော်ဝါရီ 8 ရက်');
      expect(part).toContain('2027 ခုနှစ် ဖေဖော်ဝါရီ 8 ရက်');
      expect(part).toContain('2027 ခုနှစ် ဖေဖော်ဝါရီ 10 ရက်၊ 23:41 UTC');
    }

    const englishEmails = inLocale('my', () => [
      renderLegalNotice({
        kind: 'ack',
        service: 'spb_hosted',
        interval: 'year',
        unitAmount: 4800,
        rules: true,
        locale: 'my',
        withdrawal: { purchasedAt: at(1, 8) },
      }),
      renderRulesReminder({
        service: 'spb_hosted',
        interval: 'year',
        unitAmount: 4800,
        renewalSeconds: at(4, 15),
        nextRenewalSeconds: at(4, 15) + 365 * 86400,
        locale: 'my',
      }),
      renderCoolingOffNotice({
        service: 'spb_hosted',
        amountPaid: 4800,
        paidAt: at(1, 8),
        locale: 'my',
      }),
      renderWithdrawalAck({
        service: 'spb_hosted',
        interval: 'year',
        unitAmount: 4800,
        purchasedAt: at(2, 8),
        renewed: true,
        boughtAt: Date.UTC(2026, 1, 8, 12, 0) / 1000,
        submittedAtMs: at(2, 10, 23, 41) * 1000,
        primaryEmail: 'ana@example.com',
      }, 'en-US'),
    ]);
    for (const mail of englishEmails) {
      expect(mail).not.toBeNull();
      for (const part of [mail.subject, mail.text, mail.html]) {
        expect(part).not.toMatch(BURMESE_DATE_RE);
      }
      expect(mail.text).toMatch(ENGLISH_MONTH_RE);
    }
  });

  it('format dates and submitted moments in Burmese across the cancel form, review, done page and email', async () => {
    const testEnv = makeTestEnv({ SUBSCRIPTION_RULES: 'on', WITHDRAWAL_DOOR: 'on' });
    const nowS = Math.floor(Date.now() / 1000);
    const bought = nowS - 30 * 86400;
    const periodEnd = nowS + 335 * 86400;
    const account = await seedAccount({ email: 'my@example.com', testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedEntitlement({ accountId: account.accountId, service: 'spl_hosted', sourceRef: 'sub_my1', currentPeriodEnd: periodEnd });
    await workerEnv.DB
      .prepare('INSERT INTO stripe_customers (account_id, stripe_customer_id, created_at) VALUES (?, ?, ?)')
      .bind(account.accountId, 'cus_my1', 1_000)
      .run();

    let cancelAtPeriodEnd = false;
    const sub = () => ({
      id: 'sub_my1',
      object: 'subscription',
      customer: 'cus_my1',
      status: 'active',
      start_date: bought,
      created: bought,
      current_period_start: bought,
      current_period_end: periodEnd,
      cancel_at: cancelAtPeriodEnd ? periodEnd : null,
      cancel_at_period_end: cancelAtPeriodEnd,
      metadata: { service: 'spl' },
      items: { data: [{ quantity: 1, price: { unit_amount: 2000, currency: 'usd', recurring: { interval: 'year' } } }] },
    });
    const json = (data) => new Response(JSON.stringify(data), { status: 200, headers: { 'Content-Type': 'application/json' } });
    installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_my1': async () => json(sub()),
      'POST api.stripe.com/v1/subscriptions/sub_my1': async () => {
        cancelAtPeriodEnd = true;
        return json(sub());
      },
      'GET api.stripe.com/v1/invoices': async () => json({ object: 'list', data: [], has_more: false }),
    });

    const formRes = await worker.fetch(
      new Request('https://services.solstone.app/billing/cancel-contract?service=private-network&lang=my', { headers: { Cookie: session.cookie } }),
      testEnv,
      createExecutionContext(),
    );
    const formHtml = await formRes.text();
    const expectedBought = formatLongDate(bought, 'my');
    const expectedEnd = formatLongDate(periodEnd - 86400, 'my');
    expect(expectedBought).toContain('ခုနှစ်');
    expect(formHtml).toContain(expectedBought);
    expect(formHtml).toContain(expectedEnd);
    expect(formHtml).not.toMatch(ENGLISH_MONTH_RE);

    const post = async (path, fields) => {
      const ctx = createExecutionContext();
      const res = await worker.fetch(new Request(`https://services.solstone.app${path}`, {
        method: 'POST',
        headers: { Origin: 'https://services.solstone.app', 'Content-Type': 'application/x-www-form-urlencoded', Cookie: session.cookie },
        body: new URLSearchParams({ csrf: TEST_CSRF, ...fields }),
      }), testEnv, ctx);
      await waitOnExecutionContext(ctx);
      return res.text();
    };

    const reviewHtml = await post('/billing/cancel-contract/review?lang=my', { service: 'private-network', type: 'cancel', end: 'earliest' });
    expect(reviewHtml).toContain(expectedEnd);
    expect(reviewHtml).not.toMatch(ENGLISH_MONTH_RE);

    const statement = reviewHtml.match(/name="statement" value="([^"]+)"/)[1];
    const doneHtml = await post('/billing/cancel-contract/confirm?lang=my', { statement });
    expect(doneHtml).toContain(expectedEnd);
    expect(doneHtml).toMatch(/ရက်၊ \d\d:\d\d UTC/);
    expect(doneHtml).not.toMatch(ENGLISH_MONTH_RE);

    expect(testEnv.EMAIL.sent).toHaveLength(1);
    const mail = testEnv.EMAIL.sent[0];
    expect(mail.subject).toContain(expectedEnd);
    expect(mail.subject).not.toMatch(ENGLISH_MONTH_RE);
    for (const part of [mail.text, mail.html]) {
      expect(part).toContain(expectedEnd);
      expect(part).toMatch(/ရက်၊ \d\d:\d\d UTC/);
      expect(part).not.toMatch(ENGLISH_MONTH_RE);
    }
  });
});
