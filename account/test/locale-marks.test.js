import { describe, expect, it } from 'vitest';
import { elideDates, joinSentences, t, withRequestLocale } from '../../i18n/account.mjs';
import { renderCancellationEmail } from '../src/cancel-contract.js';
import { renderLegalNotice } from '../src/renewal-notices.js';
import { formatLongDate, formatMomentUtc } from '../src/withdrawal-rules.js';

const at = (month, day) => Date.UTC(2027, month - 1, day, 15, 41) / 1000;
const inLocale = (locale, fn) => withRequestLocale({ locale }, fn);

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
