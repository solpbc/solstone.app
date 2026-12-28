import { vi } from 'vitest';

vi.mock('../../i18n/generated/terms-locales.mjs', async (original) => ({
  ...await original(),
  WITHDRAWAL_LOCALES: ['es-419', 'fr', 'pt-BR'],
  CANCEL_LOCALES: ['es-419', 'fr', 'id', 'hi'],
  RENEWAL_LOCALES: ['es-419', 'zh-Hans', 'pt-BR', 'id'],
}));

vi.mock('../../i18n/generated/esm/account/api.mjs', async (original) => {
  const api = await original();
  const renewalLocales = ['es-419', 'zh-Hans', 'pt-BR', 'id'];
  const tagged = (locale, tag) => `SYN_${locale.replaceAll('-', '_')}_${tag}`;
  return {
    ...api,
    render(locale, id, ...args) {
      const isolate = (value) => (args[1]?.useIsolating ? `\u2068${value}\u2069` : value);
      if (locale !== 'en-US') {
        if (id === 'account.cancel.cancelcontractshere') return isolate(`BTN_${locale}_CANCEL`);
        if (id === 'account.portal.withdrawfromcontracthere2') return isolate(`BTN_${locale}_WITHDRAW`);
        if (renewalLocales.includes(locale)) {
          let value;
          switch (id) {
            case 'account.billing.month': value = tagged(locale, 'MONTH'); break;
            case 'account.billing.year': value = tagged(locale, 'YEAR'); break;
            case 'account.renewal.privatenetwork': value = tagged(locale, 'SVC_SPL'); break;
            case 'account.renewal.encryptedbackup': value = tagged(locale, 'SVC_SPB'); break;
            case 'account.renewal.confidentialprocessing': value = tagged(locale, 'SVC_SPP'); break;
            case 'account.renewal.questionssupportsolstoneapp2':
              value = `${tagged(locale, 'QUESTIONS')}: support@solstone.app.`; break;
            case 'account.renewal.yourservicesubscriptionrenewsonrenewaldate':
              value = `${tagged(locale, 'REM_SUBJ')} {{service}} {{renewal_date}}`; break;
            case 'account.renewal.servicerenewsonrenewaldate':
              value = `**${tagged(locale, 'REM_HEAD')} {{service}} {{renewal_date}}**`; break;
            case 'account.renewal.boxtostopitrenewingcancelbycancelbydatebox':
              value = `[box]**${tagged(locale, 'REM_BOX')} {{cancel_by_date}}.**[/box]`; break;
            case 'account.renewal.remindermain':
              value = `${tagged(locale, 'REM_MAIN')} **{{service}}** **{{renewal_date}}** **{{price}}** {{interval}}. [PREV] ${tagged(locale, 'REM_PREV')} {{previous_price}}. [/PREV] [HIGHER] ${tagged(locale, 'REM_HIGH')} {{increase}}. [/HIGHER] {{next_renewal_date}}.`; break;
            case 'account.renewal.monthlyifitrenewstheleastyoullpayisthatpricemo':
              value = `[MONTHLY] ${tagged(locale, 'REM_MO')} {{price}}. [/MONTHLY] [ANNUAL] ${tagged(locale, 'REM_YR')} {{monthly_equivalent}}. [/ANNUAL]`; break;
            case 'account.renewal.remindercancel':
              value = `**${tagged(locale, 'REM_CANCEL')} {{cancel_by_date}},** [services.solstone.app](https://services.solstone.app) *{{cancel}}* {{service}} [services.solstone.app/billing](https://services.solstone.app/billing) support@solstone.app.`; break;
            case 'account.renewal.reminderearly':
              value = `[EARLY] ${tagged(locale, 'REM_EARLY')}. [/EARLY] ${tagged(locale, 'REM_KEEP')}.`; break;
            case 'account.renewal.yourservicesubscriptionrenewedyoucancancelitfo':
              value = `${tagged(locale, 'COOL_SUBJ')} {{service}}`; break;
            case 'account.renewal.youcancancelthisrenewalforafullrefunduntilthee':
              value = `**${tagged(locale, 'COOL_HEAD')} {{window_date}}**`; break;
            case 'account.renewal.yourservicesubscriptionhasrenewedandcontinuesf':
              value = `${tagged(locale, 'COOL_PAID')} **{{service}}** **{{renewal_paid}}** {{window_date}}.`; break;
            case 'account.renewal.coolingoffwithdraw':
              value = `**${tagged(locale, 'COOL_WD')}** {{window_date}} {{service}} [services.solstone.app](https://services.solstone.app) *{{withdraw}}* {{service}} [services.solstone.app/billing](https://services.solstone.app/billing) support@solstone.app.`; break;
            case 'account.renewal.ifyouwithdrawservicestopsthatdayandwerefundeve':
              value = `**${tagged(locale, 'COOL_IF_WD')}** {{service}} {{renewal_paid}} {{service}}.`; break;
            case 'account.renewal.coolingoffcancel':
              value = `**${tagged(locale, 'COOL_IF_CAN')} *{{cancel}}* ${tagged(locale, 'COOL_END')},** {{service}}.`; break;
            default:
              break;
          }
          if (value !== undefined) return isolate(value);
        }
      }
      return api.render(locale, id, ...args);
    },
  };
});

import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { SOURCE_LOCALE, withRequestLocale } from '../../i18n/account.mjs';
import worker from '../src/index.js';
import { claimRenewalNotice, upsertStripeCustomer } from '../src/db.js';
import { renderCoolingOffNotice, renderRulesReminder } from '../src/renewal-notices.js';
import { renewalLanguage } from '../src/stripe.js';
import {
  installConsoleSpy,
  installStripeFetchMock,
  makeTestEnv,
  resetDb,
  seedAccount,
  seedEntitlement,
  signStripeWebhook,
} from './helpers.js';

const DAY = 86400;
const RULES_ON = { SUBSCRIPTION_RULES: 'on' };
const START = Date.UTC(2026, 0, 15, 12) / 1000;
const RENEWED_1 = Date.UTC(2027, 0, 15, 12) / 1000;
const RENEWED_2 = Date.UTC(2028, 0, 15, 12) / 1000;

describe('renewal reminder and cooling-off notice localization', () => {
  beforeEach(async () => {
    await resetDb();
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  describe('direct renderers', () => {
    it('translates every reminder and cooling-off message, service name, interval, currency, UTC date, and button', () => {
      const reminderAnnual = renderRulesReminder({
        service: 'spb_hosted',
        interval: 'year',
        unitAmount: 5400,
        previousAmount: 4800,
        renewalSeconds: RENEWED_1,
        nextRenewalSeconds: RENEWED_2,
        early: true,
        locale: 'es-419',
      });
      expect(reminderAnnual).not.toBeNull();
      expect(reminderAnnual.subject).toBe('SYN_es_419_REM_SUBJ SYN_es_419_SVC_SPB 15 de enero de 2027');
      expect(reminderAnnual.html.startsWith('<!DOCTYPE html>\n<html lang="es-419">')).toBe(true);
      for (const marker of [
        'SYN_es_419_REM_HEAD',
        'SYN_es_419_REM_BOX',
        '13 de enero de 2027',
        'SYN_es_419_REM_MAIN',
        'SYN_es_419_SVC_SPB',
        'US$54',
        'SYN_es_419_YEAR',
        'SYN_es_419_REM_PREV',
        'US$48',
        'SYN_es_419_REM_HIGH',
        'US$6',
        '15 de enero de 2028',
        'SYN_es_419_REM_YR',
        'US$4.50',
        'SYN_es_419_REM_CANCEL',
        '"BTN_es-419_CANCEL"',
        'SYN_es_419_REM_EARLY',
        'SYN_es_419_REM_KEEP',
        'SYN_es_419_QUESTIONS: support@solstone.app.',
        'sol pbc',
      ]) {
        expect(reminderAnnual.text, marker).toContain(marker);
      }
      expect(reminderAnnual.text).toContain('----------------------------------------\nSYN_es_419_REM_BOX 13 de enero de 2027.\n----------------------------------------');
      expect(reminderAnnual.html).toContain('<em>BTN_es-419_CANCEL</em>');
      expect(reminderAnnual.text).not.toContain('SYN_es_419_REM_MO');
      expect(reminderAnnual.text).not.toMatch(/[\u2068\u2069*]|\{\{|\[\/?[A-Z]+\]|\[\/?box\]/);
      expect(reminderAnnual.html).not.toMatch(/[\u2068\u2069*]|\{\{|\[\/?[A-Z]+\]|\[\/?box\]/);

      const reminderMonthly = renderRulesReminder({
        service: 'spp_hosted',
        interval: 'month',
        unitAmount: 999,
        previousAmount: null,
        renewalSeconds: RENEWED_1,
        nextRenewalSeconds: Date.UTC(2027, 1, 15, 12) / 1000,
        early: false,
        locale: 'es-419',
      });
      expect(reminderMonthly.text).toContain('SYN_es_419_SVC_SPP');
      expect(reminderMonthly.text).toContain('SYN_es_419_MONTH');
      expect(reminderMonthly.text).toContain('SYN_es_419_REM_MO US$9.99.');
      expect(reminderMonthly.text).not.toContain('SYN_es_419_REM_PREV');
      expect(reminderMonthly.text).not.toContain('SYN_es_419_REM_HIGH');
      expect(reminderMonthly.text).not.toContain('SYN_es_419_REM_EARLY');
      expect(reminderMonthly.text).not.toContain('SYN_es_419_REM_YR');

      const reminderSpl = renderRulesReminder({
        service: 'spl_hosted',
        interval: 'year',
        unitAmount: 2000,
        previousAmount: 2000,
        renewalSeconds: RENEWED_1,
        nextRenewalSeconds: RENEWED_2,
        early: false,
        locale: 'es-419',
      });
      expect(reminderSpl.text).toContain('SYN_es_419_SVC_SPL');
      expect(reminderSpl.text).toContain('SYN_es_419_REM_PREV US$20.');
      expect(reminderSpl.text).not.toContain('SYN_es_419_REM_HIGH');

      const reminderLower = renderRulesReminder({
        service: 'spl_hosted',
        interval: 'year',
        unitAmount: 2000,
        previousAmount: 2400,
        renewalSeconds: RENEWED_1,
        nextRenewalSeconds: RENEWED_2,
        early: false,
        locale: 'es-419',
      });
      expect(reminderLower.text).toContain('SYN_es_419_REM_PREV US$24.');
      expect(reminderLower.text).not.toContain('SYN_es_419_REM_HIGH');

      const reminderSme = renderRulesReminder({
        service: 'sme_hosted',
        interval: 'year',
        unitAmount: 500,
        previousAmount: 500,
        renewalSeconds: RENEWED_1,
        nextRenewalSeconds: RENEWED_2,
        early: false,
        locale: 'es-419',
      });
      expect(reminderSme.subject).toContain('solstone.me');
      expect(reminderSme.text).toContain('solstone.me');

      const cooling = renderCoolingOffNotice({
        service: 'spb_hosted',
        amountPaid: 4800,
        paidAt: RENEWED_1,
        locale: 'es-419',
      });
      expect(cooling).not.toBeNull();
      expect(cooling.subject).toBe('SYN_es_419_COOL_SUBJ SYN_es_419_SVC_SPB');
      expect(cooling.html.startsWith('<!DOCTYPE html>\n<html lang="es-419">')).toBe(true);
      for (const marker of [
        'SYN_es_419_COOL_HEAD 15 de enero de 2027',
        'SYN_es_419_COOL_PAID SYN_es_419_SVC_SPB US$48 15 de enero de 2027.',
        'SYN_es_419_COOL_WD',
        '"BTN_es-419_WITHDRAW"',
        'SYN_es_419_COOL_IF_WD SYN_es_419_SVC_SPB US$48',
        'SYN_es_419_COOL_IF_CAN "BTN_es-419_CANCEL" SYN_es_419_COOL_END, SYN_es_419_SVC_SPB.',
        'SYN_es_419_QUESTIONS: support@solstone.app.',
        'sol pbc',
      ]) {
        expect(cooling.text, marker).toContain(marker);
      }
      expect(cooling.html).toContain('<em>BTN_es-419_WITHDRAW</em>');
      expect(cooling.html).toContain('<strong>SYN_es_419_COOL_IF_CAN <em>BTN_es-419_CANCEL</em> SYN_es_419_COOL_END,</strong>');
      expect(cooling.text).not.toMatch(/[\u2068\u2069*]|\{\{/);
      expect(cooling.html).not.toMatch(/[\u2068\u2069*]|\{\{/);
    });

    it('formats locale currency rules and matches button labels to active cancel/withdrawal coverage', () => {
      const ptReminder = renderRulesReminder({
        service: 'spb_hosted', interval: 'month', unitAmount: 499, previousAmount: 499,
        renewalSeconds: RENEWED_1, nextRenewalSeconds: Date.UTC(2027, 1, 15, 12) / 1000, locale: 'pt-BR',
      });
      expect(ptReminder.text).toContain('US$\u00a04,99');
      expect(ptReminder.text).toContain('"cancel contracts here"');
      expect(ptReminder.html.startsWith('<!DOCTYPE html>\n<html lang="pt-BR">')).toBe(true);

      const ptCooling = renderCoolingOffNotice({
        service: 'spb_hosted', amountPaid: 4850, paidAt: RENEWED_1, locale: 'pt-BR',
      });
      expect(ptCooling.text).toContain('US$\u00a048,50');
      expect(ptCooling.text).toContain('"BTN_pt-BR_WITHDRAW"');
      expect(ptCooling.text).toContain('"cancel contracts here"');

      const idCooling = renderCoolingOffNotice({
        service: 'spb_hosted', amountPaid: 4850, paidAt: RENEWED_1, locale: 'id',
      });
      expect(idCooling.text).toContain('US$48,50');
      expect(idCooling.text).toContain('"withdraw from contract here"');
      expect(idCooling.text).toContain('"BTN_id_CANCEL"');

      const zhCooling = renderCoolingOffNotice({
        service: 'spp_hosted', amountPaid: 9600, paidAt: RENEWED_1, locale: 'zh-Hans',
      });
      expect(zhCooling.html.startsWith('<!DOCTYPE html>\n<html lang="zh-Hans">')).toBe(true);
      expect(zhCooling.text).toContain('US$96');
      expect(zhCooling.text).toContain('"withdraw from contract here"');
      expect(zhCooling.text).toContain('"cancel contracts here"');
    });

    it('keeps English byte-identical when locale is omitted inside a translated request or unadmitted', () => {
      const reminderInput = {
        service: 'spb_hosted', interval: 'year', unitAmount: 4800, previousAmount: 4800,
        renewalSeconds: RENEWED_1, nextRenewalSeconds: RENEWED_2, early: true,
      };
      const coolingInput = { service: 'spb_hosted', amountPaid: 4800, paidAt: RENEWED_1 };

      const enReminder = renderRulesReminder(reminderInput);
      const enCooling = renderCoolingOffNotice(coolingInput);
      expect(enReminder.html.startsWith('<!DOCTYPE html>\n<html>')).toBe(true);
      expect(enCooling.html.startsWith('<!DOCTYPE html>\n<html>')).toBe(true);
      expect(enReminder.text).toContain('"cancel contracts here"');
      expect(enCooling.text).toContain('"withdraw from contract here"');
      expect(enCooling.text).toContain('"cancel contracts here"');

      // Ambient request locale must not leak when locale is omitted.
      withRequestLocale({ locale: 'es-419' }, () => {
        expect(renderRulesReminder(reminderInput)).toEqual(enReminder);
        expect(renderCoolingOffNotice(coolingInput)).toEqual(enCooling);
      });

      // Unadmitted locales (even when cancel/withdrawal are translated) stay English with English buttons.
      for (const locale of ['fr', 'hi', 'te', 'my', SOURCE_LOCALE]) {
        expect(renderRulesReminder({ ...reminderInput, locale }), locale).toEqual(enReminder);
        expect(renderCoolingOffNotice({ ...coolingInput, locale }), locale).toEqual(enCooling);
      }
    });
  });

  describe('Stripe checkout-session language lookup and send paths', () => {
    const realisticSession = (locale, subscription = 'sub_rules') => ({
      id: 'cs_live_123',
      object: 'checkout.session',
      status: 'complete',
      subscription,
      customer: 'cus_pii_123',
      locale,
      customer_details: {
        email: 'buyer-pii@example.com',
        name: 'PII Full Name',
        address: { line1: '999 Secret St', postal_code: '90210', country: 'MX' },
      },
    });

    it('sends Spanish reminder, webhook cooling-off, and cron cooling-off with no locale or Stripe PII in logs', async () => {
      const logged = installConsoleSpy();
      try {
        // 1. Scheduled reminder
        const remEnv = makeTestEnv(RULES_ON);
        await seedSubscriber(remEnv, {
          sub: { start: START, periodStart: START, periodEnd: RENEWED_1, tag: 'spb', amount: 4800 },
          sessionHandler: () => stripeJson({ data: [realisticSession('es-419')] }),
        });
        await runAt(remEnv, RENEWED_1 - 37 * DAY);
        expect(remEnv.EMAIL.sent).toHaveLength(1);
        expect(remEnv.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html lang="es-419">')).toBe(true);
        expect(remEnv.EMAIL.sent[0].text).toContain('SYN_es_419_REM_MAIN');
        const savedRem = await workerEnv.DB.prepare("SELECT subject, body FROM renewal_notices WHERE kind = 'reminder'").first();
        expect(savedRem.subject).toBe(remEnv.EMAIL.sent[0].subject);
        expect(savedRem.body).toBe(remEnv.EMAIL.sent[0].text);

        // 2. Webhook cooling-off notice
        await resetDb();
        const hookEnv = makeTestEnv(RULES_ON);
        const invoice = makeRenewalInvoice(RENEWED_1 + 3600);
        const { accountId } = await seedSubscriber(hookEnv, {
          sub: { start: START, periodStart: RENEWED_1, periodEnd: RENEWED_2, tag: 'spb', amount: 4800 },
          invoices: [invoice],
          sessionHandler: () => stripeJson({ data: [realisticSession('es-419')] }),
        });
        await customerWithConfirmation(accountId, 'spb_hosted');
        await webhookAt(hookEnv, RENEWED_1 + 3700, 'invoice.paid', invoice);
        expect(hookEnv.EMAIL.sent).toHaveLength(1);
        expect(hookEnv.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html lang="es-419">')).toBe(true);
        expect(hookEnv.EMAIL.sent[0].text).toContain('SYN_es_419_COOL_WD');
        const savedHook = await workerEnv.DB.prepare("SELECT subject, body FROM renewal_notices WHERE kind = 'cooling_off'").first();
        expect(savedHook.subject).toBe(hookEnv.EMAIL.sent[0].subject);
        expect(savedHook.body).toBe(hookEnv.EMAIL.sent[0].text);

        // 3. Cron cooling-off backstop
        await resetDb();
        const cronEnv = makeTestEnv(RULES_ON);
        await seedSubscriber(cronEnv, {
          sub: { start: START, periodStart: RENEWED_1, periodEnd: RENEWED_2, tag: 'spb', amount: 4800 },
          invoices: [invoice],
          sessionHandler: () => stripeJson({ data: [realisticSession('es-419')] }),
        });
        await runAt(cronEnv, RENEWED_1 + 7200);
        expect(cronEnv.EMAIL.sent).toHaveLength(1);
        expect(cronEnv.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html lang="es-419">')).toBe(true);
        expect(cronEnv.EMAIL.sent[0].text).toContain('SYN_es_419_COOL_IF_CAN "BTN_es-419_CANCEL"');

        const dump = JSON.stringify(logged.calls);
        for (const forbidden of ['es-419', 'cus_pii_123', 'sub_rules', 'buyer-pii@example.com', 'PII Full Name', '999 Secret St', '90210', 'stripe_renewal_locale_read_failed']) {
          expect(dump, forbidden).not.toContain(forbidden);
        }
      } finally {
        logged.restore();
      }
    });

    it('maps Stripe zh to zh-Hans for both reminder and cooling-off notices', async () => {
      const remEnv = makeTestEnv(RULES_ON);
      await seedSubscriber(remEnv, {
        sub: { start: START, periodStart: START, periodEnd: RENEWED_1, tag: 'spp', amount: 9600 },
        sessionHandler: () => stripeJson({ data: [realisticSession('zh')] }),
      });
      await runAt(remEnv, RENEWED_1 - 37 * DAY);
      expect(remEnv.EMAIL.sent).toHaveLength(1);
      expect(remEnv.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html lang="zh-Hans">')).toBe(true);
      expect(remEnv.EMAIL.sent[0].text).toContain('SYN_zh_Hans_REM_MAIN');
      expect(remEnv.EMAIL.sent[0].text).toContain('"cancel contracts here"');

      await resetDb();
      const hookEnv = makeTestEnv(RULES_ON);
      const invoice = makeRenewalInvoice(RENEWED_1 + 3600, 9600, 'spp');
      const { accountId } = await seedSubscriber(hookEnv, {
        sub: { start: START, periodStart: RENEWED_1, periodEnd: RENEWED_2, tag: 'spp', amount: 9600 },
        invoices: [invoice],
        sessionHandler: () => stripeJson({ data: [realisticSession('zh')] }),
      });
      await customerWithConfirmation(accountId, 'spp_hosted');
      await webhookAt(hookEnv, RENEWED_1 + 3700, 'invoice.paid', invoice);
      expect(hookEnv.EMAIL.sent).toHaveLength(1);
      expect(hookEnv.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html lang="zh-Hans">')).toBe(true);
      expect(hookEnv.EMAIL.sent[0].text).toContain('SYN_zh_Hans_COOL_WD');
    });

    it.each([
      ['en', () => stripeJson({ data: [realisticSession('en')] })],
      ['auto', () => stripeJson({ data: [realisticSession('auto')] })],
      ['null', () => stripeJson({ data: [realisticSession(null)] })],
      ['missing session', () => stripeJson({ data: [] })],
      ['hi', () => stripeJson({ data: [realisticSession('hi')] })],
      ['fr', () => stripeJson({ data: [realisticSession('fr')] })],
    ])('quietly sends English with English buttons when Stripe session has %s', async (_label, sessionHandler) => {
      const logged = installConsoleSpy();
      try {
        const env = makeTestEnv(RULES_ON);
        await seedSubscriber(env, {
          sub: { start: START, periodStart: START, periodEnd: RENEWED_1, tag: 'spb', amount: 4800 },
          sessionHandler,
        });
        await runAt(env, RENEWED_1 - 37 * DAY);
        expect(env.EMAIL.sent).toHaveLength(1);
        expect(env.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html>')).toBe(true);
        expect(env.EMAIL.sent[0].text).toContain('$48');
        expect(env.EMAIL.sent[0].text).toContain('"cancel contracts here"');
        expect(JSON.stringify(logged.calls)).not.toContain('stripe_renewal_locale_read_failed');
      } finally {
        logged.restore();
      }
    });

    it.each([
      ['HTTP 500', () => new Response('{"error":{"code":"api_error"}}', { status: 500 }), 500],
      ['network reject', () => Promise.reject(new TypeError('network down')), null],
      ['malformed empty object', () => stripeJson({}), null],
      ['malformed null data', () => stripeJson({ data: null }), null],
      ['invalid JSON 200', () => new Response('not-json', { status: 200 }), null],
    ])('still sends reminder and cooling-off (webhook and cron) in English on %s and logs only status', async (_label, sessionHandler, expectedStatus) => {
      const logged = installConsoleSpy();
      try {
        // 1. Reminder
        const remEnv = makeTestEnv(RULES_ON);
        await seedSubscriber(remEnv, {
          sub: { start: START, periodStart: START, periodEnd: RENEWED_1, tag: 'spb', amount: 4800 },
          sessionHandler,
        });
        await runAt(remEnv, RENEWED_1 - 37 * DAY);
        expect(remEnv.EMAIL.sent).toHaveLength(1);
        expect(remEnv.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html>')).toBe(true);
        expect(remEnv.EMAIL.sent[0].text).toContain('"cancel contracts here"');

        // 2. Webhook cooling-off
        await resetDb();
        const hookEnv = makeTestEnv(RULES_ON);
        const invoice = makeRenewalInvoice(RENEWED_1 + 3600);
        const { accountId } = await seedSubscriber(hookEnv, {
          sub: { start: START, periodStart: RENEWED_1, periodEnd: RENEWED_2, tag: 'spb', amount: 4800 },
          invoices: [invoice],
          sessionHandler,
        });
        await customerWithConfirmation(accountId, 'spb_hosted');
        await webhookAt(hookEnv, RENEWED_1 + 3700, 'invoice.paid', invoice);
        expect(hookEnv.EMAIL.sent).toHaveLength(1);
        expect(hookEnv.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html>')).toBe(true);
        expect(hookEnv.EMAIL.sent[0].text).toContain('"withdraw from contract here"');
        expect(hookEnv.EMAIL.sent[0].text).toContain('"cancel contracts here"');

        // 3. Cron cooling-off backstop
        await resetDb();
        const cronEnv = makeTestEnv(RULES_ON);
        await seedSubscriber(cronEnv, {
          sub: { start: START, periodStart: RENEWED_1, periodEnd: RENEWED_2, tag: 'spb', amount: 4800 },
          invoices: [invoice],
          sessionHandler,
        });
        await runAt(cronEnv, RENEWED_1 + 7200);
        expect(cronEnv.EMAIL.sent).toHaveLength(1);
        expect(cronEnv.EMAIL.sent[0].html.startsWith('<!DOCTYPE html>\n<html>')).toBe(true);

        const failLogs = logged.calls
          .filter(({ level, args }) => level === 'warn' && typeof args[0] === 'string' && args[0].includes('stripe_renewal_locale_read_failed'))
          .map(({ args }) => JSON.parse(args[0]));
        expect(failLogs).toEqual([
          { event: 'stripe_renewal_locale_read_failed', status: expectedStatus },
          { event: 'stripe_renewal_locale_read_failed', status: expectedStatus },
          { event: 'stripe_renewal_locale_read_failed', status: expectedStatus },
        ]);
        const dump = JSON.stringify(logged.calls);
        for (const forbidden of ['es-419', 'cus_rules', 'sub_rules', 'rules@example.com']) {
          expect(dump, forbidden).not.toContain(forbidden);
        }
      } finally {
        logged.restore();
      }
    });

    it('makes no Stripe checkout-session call on non-qualifying days or blank subscription IDs', async () => {
      const env = makeTestEnv(RULES_ON);
      const { calls } = await seedSubscriber(env, {
        sub: { start: START, periodStart: START, periodEnd: RENEWED_1, tag: 'spb', amount: 4800 },
        sessionHandler: () => stripeJson({ data: [realisticSession('es-419')] }),
      });
      await runAt(env, RENEWED_1 - 100 * DAY);
      expect(env.EMAIL.sent).toHaveLength(0);
      expect(calls.filter((c) => c.url.pathname === '/v1/checkout/sessions')).toHaveLength(0);

      const logged = installConsoleSpy();
      try {
        for (const blank of [undefined, null, '', '   ']) {
          await expect(renewalLanguage(env, blank)).resolves.toBe(SOURCE_LOCALE);
        }
        expect(calls.filter((c) => c.url.pathname === '/v1/checkout/sessions')).toHaveLength(0);
        expect(logged.calls).toHaveLength(0);
      } finally {
        logged.restore();
      }
    });
  });
});

function makeRenewalInvoice(paidAt, amountPaid = 4800, service = 'spb') {
  return {
    id: 'in_renewal',
    object: 'invoice',
    customer: 'cus_rules',
    billing_reason: 'subscription_cycle',
    created: RENEWED_1,
    amount_paid: amountPaid,
    status: 'paid',
    status_transitions: { paid_at: paidAt },
    parent: { subscription_details: { subscription: 'sub_rules', metadata: { service } } },
  };
}

async function customerWithConfirmation(accountId, service) {
  await upsertStripeCustomer(workerEnv.DB, { accountId, stripeCustomerId: 'cus_rules', nowMs: Date.now() });
  await claimRenewalNotice(workerEnv.DB, {
    accountId, kind: 'ack', service, renewalAt: 0, contentKey: 'sub_rules', subject: 's', body: 'b', nowMs: Date.now(),
  });
}

async function seedSubscriber(testEnv, { sub, lastPaid = 4800, invoices = null, sessionHandler }) {
  const tag = sub.tag ?? 'spb';
  const account = await seedAccount({ email: 'rules@example.com', testEnv });
  await seedEntitlement({ accountId: account.accountId, service: `${tag}_hosted`, sourceRef: 'sub_rules', currentPeriodEnd: sub.periodEnd });
  const paid = invoices ?? (lastPaid == null ? [] : [{ id: 'in_rules', amount_paid: lastPaid, created: sub.periodStart }]);
  const { calls } = installStripeFetchMock({
    'GET api.stripe.com/v1/checkout/sessions?subscription=sub_rules': sessionHandler,
    'GET api.stripe.com/v1/subscriptions/sub_rules': () => stripeJson({
      id: 'sub_rules',
      object: 'subscription',
      status: 'active',
      customer: 'cus_rules',
      start_date: sub.start,
      current_period_start: sub.periodStart,
      current_period_end: sub.periodEnd,
      cancel_at_period_end: false,
      cancel_at: null,
      metadata: { service: tag },
      items: { data: [{ quantity: 1, price: { unit_amount: sub.amount ?? 4800, currency: 'usd', recurring: { interval: sub.interval ?? 'year' } } }] },
    }),
    'GET api.stripe.com/v1/invoices': () => stripeJson({ object: 'list', data: paid }),
  });
  return { accountId: account.accountId, calls };
}

async function runAt(testEnv, seconds) {
  const spy = vi.spyOn(Date, 'now').mockReturnValue(seconds * 1000);
  try {
    const ctx = createExecutionContext();
    await worker.scheduled({ cron: '0 4 * * *' }, testEnv, ctx);
    await waitOnExecutionContext(ctx);
  } finally {
    spy.mockRestore();
  }
}

async function webhookAt(testEnv, seconds, type, object) {
  const spy = vi.spyOn(Date, 'now').mockReturnValue(seconds * 1000);
  try {
    const rawBody = JSON.stringify({ id: `evt_${Math.random()}`, type, data: { object } });
    const ctx = createExecutionContext();
    const response = await worker.fetch(new Request('https://services.solstone.app/stripe/webhook', {
      method: 'POST',
      headers: { 'Stripe-Signature': await signStripeWebhook(rawBody, testEnv.STRIPE_WEBHOOK_SECRET, seconds) },
      body: rawBody,
    }), testEnv, ctx);
    await waitOnExecutionContext(ctx);
    expect(response.status).toBe(200);
  } finally {
    spy.mockRestore();
  }
}

function stripeJson(data, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
}
