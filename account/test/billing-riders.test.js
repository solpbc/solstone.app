import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { upsertStripeCustomer } from '../src/db.js';
import worker from '../src/index.js';
import { renderLegalNotice, runRenewalReminders } from '../src/renewal-notices.js';
import {
  TEST_CSRF,
  installConsoleSpy,
  installStripeFetchMock,
  makeTestEnv,
  resetDb,
  seedAccount,
  seedEntitlement,
  seedSession,
  signStripeWebhook,
} from './helpers.js';

const DAY = 86400;

describe('billing riders', () => {
  beforeEach(async () => {
    await resetDb();
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  describe('the written confirmation goes once per subscription', () => {
    it('reaches an owner who subscribes again, and still goes only once for each subscription', async () => {
      const testEnv = makeTestEnv();
      const account = await seedAccount({ email: 'resubscriber@example.com', testEnv });
      const firstStart = 1_760_000_000;
      const secondStart = firstStart + 100 * DAY;
      // The first subscription's confirmation, recorded the way it was before rows named their subscription.
      await workerEnv.DB
        .prepare(`INSERT INTO renewal_notices (account_id, kind, service, renewal_at, content_key, subject, body, created_at)
                  VALUES (?, 'ack', 'spl_hosted', 0, '', 's', 'b', ?)`)
        .bind(account.accountId, (firstStart + 60) * 1000)
        .run();
      installStripeFetchMock({
        'GET api.stripe.com/v1/subscriptions/sub_first': async () => stripeJson(subscription('sub_first', firstStart)),
        'GET api.stripe.com/v1/subscriptions/sub_second': async () => stripeJson(subscription('sub_second', secondStart)),
      });

      // The subscription the legacy row confirmed is not confirmed again.
      await postWebhook(testEnv, checkoutCompleted(account.accountId, 'sub_first'));
      expect(testEnv.EMAIL.sent).toHaveLength(0);

      await postWebhook(testEnv, checkoutCompleted(account.accountId, 'sub_second'));
      await postWebhook(testEnv, checkoutCompleted(account.accountId, 'sub_second'));
      expect(testEnv.EMAIL.sent).toHaveLength(1);
      expect(testEnv.EMAIL.sent[0].to).toBe('resubscriber@example.com');
      const rows = await workerEnv.DB
        .prepare("SELECT content_key FROM renewal_notices WHERE account_id = ? AND kind = 'ack' ORDER BY created_at")
        .bind(account.accountId)
        .all();
      expect(rows.results.map((row) => row.content_key)).toEqual(['', 'sub_second']);
    });

    it('carries the withdrawal paragraph only while the door is on, and changes nothing else', () => {
      const base = { kind: 'ack', service: 'spl_hosted', interval: 'year', unitAmount: 2000 };
      const off = renderLegalNotice(base);
      const purchasedAt = 1_760_000_000;
      const on = renderLegalNotice({ ...base, withdrawal: { purchasedAt } });
      expect(off.text).not.toContain('withdraw');
      expect(on.text).toContain('you can also withdraw, for a full refund. until the end of the 14th day after October 9, 2025, you can withdraw');
      expect(on.text).toContain('ordered on: October 9, 2025');
      expect(on.text).toContain('use withdraw from contract here on your private network page there or at https://services.solstone.app/billing, then confirm.');
      // Removing the inserted paragraph and form gives back the locked text exactly.
      const paragraphs = on.text.split('\n\n');
      const first = paragraphs.findIndex((p) => p.startsWith('you can also withdraw, for a full refund.'));
      const last = paragraphs.findIndex((p) => p === 'date: ______');
      paragraphs.splice(first, last - first + 1);
      expect(paragraphs.join('\n\n')).toBe(off.text);
      expect(on.html).toContain('<strong>you can also withdraw, for a full refund.</strong>');
      expect(on.html).toContain('<em>withdraw from contract here</em>');
      expect(on.html).toContain('<a href="https://services.solstone.app/billing">services.solstone.app/billing</a>');
      expect(on.html).not.toContain('](');
    });
  });

  describe('the renewal reminder', () => {
    it('is not sent to an owner whose cancel is pending', async () => {
      const testEnv = makeTestEnv();
      const account = await seedAccount({ email: 'stopping@example.com', testEnv });
      const nowSec = 1_790_000_000;
      const periodEnd = nowSec + 30 * DAY;
      await seedEntitlement({ accountId: account.accountId, sourceRef: 'sub_stop', currentPeriodEnd: periodEnd, cancelAtPeriodEnd: true });
      const logs = installConsoleSpy();
      const renewing = { ...subscription('sub_stop', periodEnd - 365 * DAY), current_period_end: periodEnd };
      installStripeFetchMock({
        'GET api.stripe.com/v1/subscriptions/sub_stop': async () => stripeJson({ ...renewing, cancel_at_period_end: true, cancel_at: periodEnd }),
      });
      await runRenewalReminders(testEnv, nowSec * 1000);
      expect(testEnv.EMAIL.sent).toHaveLength(0);
      expect(JSON.stringify(logs.calls)).toContain('cancel_pending');

      // The same subscription, set to renew, gets its notice.
      installStripeFetchMock({ 'GET api.stripe.com/v1/subscriptions/sub_stop': async () => stripeJson(renewing) });
      await runRenewalReminders(testEnv, nowSec * 1000);
      expect(testEnv.EMAIL.sent).toHaveLength(1);
    });
  });

  describe.each([
    ['spl_hosted', '/billing', 'private-network', '/private-network'],
    ['spb_hosted', '/services/backup', 'backup', '/services/backup'],
    ['sme_hosted', '/services/solstone-me', 'solstone-me', '/services/solstone-me'],
    ['spp_hosted', '/confidential-processing', 'confidential-processing', '/confidential-processing'],
  ])('%s billing redirects', (service, route, slug, page) => {
    const origin = 'https://services.solstone.app';
    const portal = 'https://billing.stripe.test/session';
    const create = 'POST api.stripe.com/v1/billing_portal/sessions';
    const lookup = 'GET api.stripe.com/v1/subscriptions/sub_plan';
    const actions = ['portal', 'cancel'];
    let env, accountId, cookie;

    beforeEach(async () => {
      env = makeTestEnv({ SPL_SALES_RETIRED: 'true' });
      ({ accountId } = await seedAccount({ testEnv: env }));
      ({ cookie } = await seedSession(accountId, { testEnv: env }));
    });

    function customer(stripeCustomerId, id = accountId) {
      return upsertStripeCustomer(env.DB, { accountId: id, stripeCustomerId, nowMs: 1000 });
    }

    async function post(action, { Origin = origin, Cookie = cookie, body = new URLSearchParams({ csrf: TEST_CSRF }) } = {}) {
      const response = await worker.fetch(new Request(origin + route + '/' + action, {
        method: 'POST', headers: { Origin, Cookie }, body,
      }), env);
      expect(response.headers.get('Cache-Control')).toContain('no-store');
      return response;
    }

    function redirected(response, location) {
      expect(response.status).toBe(303);
      expect(response.headers.get('Location')).toBe(location);
    }

    it('moves cancellation before guards and otherwise checks origin, session and form in order', async () => {
      const { calls } = installStripeFetchMock();
      env.SUBSCRIPTION_RULES = 'on';
      const invalid = { Origin: 'https://other.test', Cookie: '', body: 'invalid' };
      redirected(await post('cancel', invalid), '/billing/cancel-contract?service=' + slug);
      env.SUBSCRIPTION_RULES = 'off';
      for (const action of actions) {
        expect((await post(action, invalid)).status).toBe(403);
        const signedOut = await post(action, { Cookie: 'account_session=expired', body: 'invalid' });
        redirected(signedOut, '/');
        expect(signedOut.headers.get('Set-Cookie')).toMatch(/account_session=;.*Max-Age=0/);
        expect((await post(action, { body: 'invalid' })).status).toBe(403);
        expect((await post(action, { body: new URLSearchParams({ csrf: 'wrong' }) })).status).toBe(403);
      }
      expect(calls).toHaveLength(0);
    });

    it('allows one customer without a subscription only for the ordinary portal', async () => {
      const { calls } = installStripeFetchMock({ [create]: () => stripeJson({ url: portal }) });
      const missing = page + '?billing=missing';
      for (const action of actions) redirected(await post(action), missing);
      await customer('cus_only');
      env.SUBSCRIPTION_RULES = 'on';
      redirected(await post('portal'), portal);
      expect(calls).toHaveLength(1);
      expect(calls[0].body.has('flow_data[type]')).toBe(false);
      env.SUBSCRIPTION_RULES = 'off';
      redirected(await post('cancel'), missing);
      await seedEntitlement({ accountId, service, source: 'comp', sourceRef: 'sub_plan' });
      redirected(await post('cancel'), missing);
      await seedEntitlement({ accountId, service, sourceRef: null });
      redirected(await post('cancel'), missing);
      redirected(await post('portal'), portal);
      await customer('cus_second');
      for (const action of actions) redirected(await post(action), missing);
      expect(calls).toHaveLength(2);
    });

    it('uses only the routed subscription and a customer of the signed-in account', async () => {
      const other = await seedAccount({ email: 'other@example.test', testEnv: env });
      await customer('cus_other', other.accountId);
      await customer('cus_first');
      await customer('cus_plan');
      await seedEntitlement({ accountId, service, sourceRef: 'sub_plan' });
      let owner = 'cus_plan';
      const { calls } = installStripeFetchMock({
        [lookup]: () => stripeJson({ customer: owner }),
        [create]: () => stripeJson({ url: portal }),
      });
      for (const action of actions) {
        const body = new URLSearchParams({
          csrf: TEST_CSRF, account_id: other.accountId, customer: 'cus_other',
          service: service === 'spl_hosted' ? 'spb_hosted' : 'spl_hosted',
        });
        redirected(await post(action, { body }), portal);
        const flow = action === 'cancel' ? {
          'flow_data[type]': 'subscription_cancel',
          'flow_data[subscription_cancel][subscription]': 'sub_plan',
          'flow_data[after_completion][type]': 'redirect',
          'flow_data[after_completion][redirect][return_url]': origin + page,
        } : {};
        expect(Object.fromEntries(calls.at(-1).body)).toEqual({
          customer: 'cus_plan', return_url: origin + page, locale: 'en', ...flow,
        });
      }
      owner = 'cus_other';
      for (const action of actions) redirected(await post(action), page + '?billing=missing');
      expect(calls.map(call => call.method)).toEqual(['GET', 'POST', 'GET', 'POST', 'GET', 'GET']);
    });

    it('returns to the service on a failed lookup, refused session or missing portal URL', async () => {
      await customer('cus_plan');
      await seedEntitlement({ accountId, service, sourceRef: 'sub_plan' });
      const { calls } = installStripeFetchMock({
        [create]: () => stripeJson({}, 500),
        [lookup]: () => stripeJson({}, 500),
      });
      const error = page + '?billing=error';
      for (const action of actions) redirected(await post(action), error);
      await customer('cus_second');
      for (const action of actions) redirected(await post(action), error);
      expect(calls.map(call => call.method)).toEqual(['POST', 'POST', 'GET', 'GET']);
      installStripeFetchMock({
        [lookup]: () => stripeJson({ customer: 'cus_plan' }),
        [create]: () => stripeJson({ id: 'bps_no_url' }),
      });
      for (const action of actions) redirected(await post(action), error);
    });
  });

  describe('migration 0042', () => {
    it('lets an ack row name its subscription, and nothing else', async () => {
      const account = await seedAccount({ email: 'migration-0042@example.com' });
      const insert = (kind, service, contentKey) => workerEnv.DB
        .prepare(`INSERT INTO renewal_notices (account_id, kind, service, renewal_at, content_key, subject, body, created_at)
                  VALUES (?, ?, ?, 0, ?, 's', 'b', 1)`)
        .bind(account.accountId, kind, service, contentKey)
        .run();
      await insert('ack', 'spl_hosted', '');
      await insert('ack', 'spl_hosted', 'sub_abc');
      await expect(insert('ack', 'spb_hosted', 'sub_')).rejects.toThrow();
      await expect(insert('ack', 'spb_hosted', 'cus_abc')).rejects.toThrow();
      await expect(insert('oneoff', '', 'sub_abc')).rejects.toThrow();
    });
  });
});

function subscription(id, start) {
  return {
    id,
    object: 'subscription',
    status: 'active',
    customer: 'cus_rider',
    start_date: start,
    created: start,
    current_period_end: start + 365 * DAY,
    cancel_at_period_end: false,
    cancel_at: null,
    metadata: { service: 'spl' },
    items: { data: [{ quantity: 1, price: { unit_amount: 2000, currency: 'usd', recurring: { interval: 'year' } } }] },
  };
}

function checkoutCompleted(accountId, subscriptionId) {
  return JSON.stringify({
    id: `evt_${subscriptionId}`,
    type: 'checkout.session.completed',
    data: { object: { id: `cs_${subscriptionId}`, client_reference_id: accountId, customer: 'cus_rider', subscription: subscriptionId } },
  });
}

async function postWebhook(testEnv, rawBody) {
  const signature = await signStripeWebhook(rawBody, testEnv.STRIPE_WEBHOOK_SECRET);
  const ctx = createExecutionContext();
  const response = await worker.fetch(new Request('https://services.solstone.app/stripe/webhook', {
    method: 'POST',
    headers: { 'Stripe-Signature': signature },
    body: rawBody,
  }), testEnv, ctx);
  await waitOnExecutionContext(ctx);
  expect(response.status).toBe(200);
  return response;
}

function stripeJson(data, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
}
