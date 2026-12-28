import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { encryptEmail, hashServiceHandoffNonce } from '../src/crypto.js';
import { insertServiceHandoff, upsertSplBinding } from '../src/db.js';
import worker from '../src/index.js';
import { COMP_ENTITLED_THROUGH, reconcileSplEntitlement } from '../src/relay-grant.js';
import { maybeSendRenewalPaidNotice, maybeSendSubscriptionAck, runRenewalReminders } from '../src/renewal-notices.js';
import { reconcileAllServices } from '../src/spb-entitlement.js';
import {
  TEST_CSRF,
  fetchWithCtx,
  installStripeFetchMock,
  makeTestEnv,
  resetDb,
  seedAccount,
  seedEntitlement,
  seedScoutApplication,
  seedSession,
  signStripeWebhook,
} from './helpers.js';
import { installJwksStub, mintToken } from './jwks-helper.js';

const INSTANCE_A = '11111111-1111-1111-1111-111111111111';
const INSTANCE_B = '22222222-2222-2222-2222-222222222222';
const VALID_NONCE = 'A'.repeat(52);
const WAITING_NONCE_1 = 'B'.repeat(52);
const WAITING_NONCE_2 = 'C'.repeat(52);
const PAID_NONCE = 'D'.repeat(52);
const SCOUT_NONCE = 'E'.repeat(52);

function stripeJson(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

function makeRelayRecorder({ failFirst = false } = {}) {
  const pushes = [];
  let remainingFails = failFirst ? 1 : 0;
  return {
    pushes,
    binding: {
      async fetch(url, init) {
        const body = init?.body ? JSON.parse(init.body) : null;
        pushes.push({ url, method: init?.method, body });
        if (remainingFails > 0) {
          remainingFails -= 1;
          return new Response('transient error', { status: 503 });
        }
        return new Response(JSON.stringify({ ok: true }), {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        });
      },
    },
  };
}

function makeEmailRecorder() {
  const sent = [];
  return {
    sent,
    binding: {
      async send(msg) {
        sent.push(msg);
      },
    },
  };
}

async function callWorker(request, testEnv) {
  const { response } = await fetchWithCtx(worker, request, testEnv);
  return response;
}

async function seedStripeCustomer(accountId, stripeCustomerId) {
  await workerEnv.DB.prepare(
    'INSERT INTO stripe_customers (account_id, stripe_customer_id, created_at) VALUES (?, ?, ?)'
  ).bind(accountId, stripeCustomerId, Date.now()).run();
}

async function postWebhook(testEnv, event) {
  const raw = JSON.stringify(event);
  const signature = await signStripeWebhook(raw, testEnv.STRIPE_WEBHOOK_SECRET);
  const ctx = createExecutionContext();
  const response = await worker.fetch(new Request('https://services.solstone.app/stripe/webhook', {
    method: 'POST',
    headers: { 'Stripe-Signature': signature },
    body: raw,
  }), testEnv, ctx);
  await waitOnExecutionContext(ctx);
  return response;
}

async function getEntitlementRow(accountId, service = 'spl_hosted') {
  return workerEnv.DB.prepare(
    `SELECT account_id, service, status, current_period_end, source, source_ref,
            cancel_at_period_end, legacy_free_preserved
     FROM entitlements WHERE account_id = ? AND service = ?`
  ).bind(accountId, service).first();
}

function makeSubObj({
  id,
  customer,
  service = 'spl',
  status = 'active',
  interval = 'year',
  unitAmount = 2000,
  startDate = 1_750_000_000,
  periodStart = null,
  periodEnd = 1_781_536_000,
  cancelAtPeriodEnd = false,
  cancelAt = null,
}) {
  return {
    id,
    object: 'subscription',
    customer,
    status,
    start_date: startDate,
    created: startDate,
    ...(periodStart != null ? { current_period_start: periodStart } : {}),
    current_period_end: periodEnd,
    billing_cycle_anchor: startDate,
    cancel_at_period_end: cancelAtPeriodEnd,
    cancel_at: cancelAt,
    metadata: { service },
    items: {
      data: [{
        quantity: 1,
        ...(periodStart != null ? { current_period_start: periodStart } : {}),
        current_period_end: periodEnd,
        price: {
          unit_amount: unitAmount,
          currency: 'usd',
          recurring: { interval },
        },
      }],
    },
  };
}

describe('SPL commerce retirement and paid-home continuity', () => {
  beforeEach(async () => {
    await resetDb();
    await installJwksStub();
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  describe('AC-C1: dark mode vs SPL_SALES_RETIRED checkout and /enable/spl gates', () => {
    it('stays dark for non-"true" values and blocks POST /billing/checkout after auth/CSRF checks when SPL_SALES_RETIRED="true"', async () => {
      const account = await seedAccount({ email: 'checkout-owner@example.com', testEnv: makeTestEnv() });
      const { cookie: sessionCookie } = await seedSession(account.accountId, { testEnv: makeTestEnv() });

      const { calls } = installStripeFetchMock({
        'POST api.stripe.com/v1/checkout/sessions': async () => stripeJson({
          id: 'cs_test_123',
          url: 'https://checkout.stripe.com/c/pay/cs_test_123',
        }),
        'POST api.stripe.com/v1/billing_portal/sessions': async () => stripeJson({
          id: 'bps_test_123',
          url: 'https://billing.stripe.com/p/session/bps_test_123',
        }),
      });

      const checkoutReq = (headers = {}) => new Request('https://services.solstone.app/billing/checkout', {
        method: 'POST',
        headers: {
          Origin: 'https://services.solstone.app',
          Cookie: sessionCookie,
          'Content-Type': 'application/x-www-form-urlencoded',
          ...headers,
        },
        body: new URLSearchParams({ csrf: TEST_CSRF, plan: 'annual', start_now: 'yes' }),
      });

      // Non-"true" values stay dark and reach Stripe.
      for (const flag of [undefined, '', 'false', 'TRUE', '1']) {
        const res = await callWorker(checkoutReq(), makeTestEnv({ SPL_SALES_RETIRED: flag }));
        expect(res.status, `flag=${String(flag)}`).toBe(303);
        expect(res.headers.get('Location')).toBe('https://checkout.stripe.com/c/pay/cs_test_123');
      }
      const stripeCountBefore = calls.length;
      expect(stripeCountBefore).toBe(5);

      const retiredEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true' });

      // Auth/Origin/CSRF checks still run BEFORE the retired redirect.
      const badOrigin = await callWorker(checkoutReq({ Origin: 'https://evil.example' }), retiredEnv);
      expect(badOrigin.status).toBe(403);

      const signedOut = await callWorker(checkoutReq({ Cookie: '' }), retiredEnv);
      expect(signedOut.status).toBe(303);
      expect(signedOut.headers.get('Location')).toBe('/');

      const badCsrf = await callWorker(
        new Request('https://services.solstone.app/billing/checkout', {
          method: 'POST',
          headers: {
            Origin: 'https://services.solstone.app',
            Cookie: sessionCookie,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: new URLSearchParams({ csrf: 'wrong-csrf', plan: 'annual' }),
        }),
        retiredEnv
      );
      expect(badCsrf.status).toBe(403);

      // Valid signed-in checkout redirects to ?checkout=retired without touching Stripe or subscription_start_requests.
      await workerEnv.DB.prepare('DELETE FROM subscription_start_requests').run();
      const retiredRes = await callWorker(checkoutReq(), retiredEnv);
      expect(retiredRes.status).toBe(303);
      expect(retiredRes.headers.get('Location')).toBe('/private-network?checkout=retired');
      expect(calls.length).toBe(stripeCountBefore);
      const startReqs = (await workerEnv.DB.prepare('SELECT COUNT(*) AS n FROM subscription_start_requests').first()).n;
      expect(startReqs).toBe(0);

      // solstone.me checkout remains completely unaffected.
      const smeRes = await callWorker(
        new Request('https://services.solstone.app/services/solstone-me/checkout', {
          method: 'POST',
          headers: {
            Origin: 'https://services.solstone.app',
            Cookie: sessionCookie,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: new URLSearchParams({ csrf: TEST_CSRF, plan: 'annual', data_ack: 'yes' }),
        }),
        makeTestEnv({ SPL_SALES_RETIRED: 'true', STRIPE_PRICE_SME_ANNUAL: 'price_sme_annual' })
      );
      expect(smeRes.status).toBe(303);
      expect(smeRes.headers.get('Location')).toBe('https://checkout.stripe.com/c/pay/cs_test_123');
      expect(calls.length).toBe(stripeCountBefore + 1);

      // Existing Stripe billing portal access remains open under SPL_SALES_RETIRED.
      await seedStripeCustomer(account.accountId, 'cus_portal_ok');
      const portalRes = await callWorker(
        new Request('https://services.solstone.app/billing/portal', {
          method: 'POST',
          headers: {
            Origin: 'https://services.solstone.app',
            Cookie: sessionCookie,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: new URLSearchParams({ csrf: TEST_CSRF }),
        }),
        retiredEnv
      );
      expect(portalRes.status).toBe(303);
      expect(portalRes.headers.get('Location')).toBe('https://billing.stripe.com/p/session/bps_test_123');
    });

    it('blocks un-entitled /enable/spl and /handoff/spl waits under SPL_SALES_RETIRED while keeping entitled Scouts, active paid accounts, and completed in-flight handoffs working', async () => {
      const relay = makeRelayRecorder();
      const retiredEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true', RELAY: relay.binding });

      // Signed-out GET /enable/spl still redirects to sign-in.
      const signedOut = await callWorker(
        new Request(`https://services.solstone.app/enable/spl?nonce=${VALID_NONCE}&instance=${INSTANCE_A}`),
        retiredEnv
      );
      expect(signedOut.status).toBe(303);

      // Signed-in un-entitled user gets 410 journal-update notice on GET (with proof headers) and POST (zero writes/pushes).
      const unentitled = await seedAccount({ email: 'old-journal@example.com', testEnv: retiredEnv });
      const { cookie: unentitledCookie } = await seedSession(unentitled.accountId, { testEnv: retiredEnv });

      const get410 = await callWorker(
        new Request(`https://services.solstone.app/enable/spl?nonce=${VALID_NONCE}&instance=${INSTANCE_A}&assertion=a&ca_pubkey=b`, {
          headers: { Cookie: unentitledCookie },
        }),
        retiredEnv
      );
      expect(get410.status).toBe(410);
      expect(get410.headers.get('Referrer-Policy')).toBe('no-referrer');
      expect(get410.headers.get('Cache-Control')).toBe('no-store');

      const post410 = await callWorker(
        new Request('https://services.solstone.app/enable/spl/confirm', {
          method: 'POST',
          headers: {
            Origin: 'https://services.solstone.app',
            Cookie: unentitledCookie,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: new URLSearchParams({ csrf: TEST_CSRF, nonce: VALID_NONCE, instance: INSTANCE_A }),
        }),
        retiredEnv
      );
      expect(post410.status).toBe(410);
      expect((await workerEnv.DB.prepare('SELECT COUNT(*) AS n FROM spl_bindings').first()).n).toBe(0);
      expect((await workerEnv.DB.prepare('SELECT COUNT(*) AS n FROM service_handoffs').first()).n).toBe(0);
      expect(relay.pushes).toHaveLength(0);

      // In-flight waiting handoff for un-entitled account returns 410 instead of needs_subscription.
      const waitingNonce = WAITING_NONCE_1;
      await insertServiceHandoff(workerEnv.DB, {
        handoffHash: await hashServiceHandoffNonce(waitingNonce, retiredEnv),
        accountId: unentitled.accountId,
        service: 'spl',
        payloadEncrypted: await encryptEmail(JSON.stringify({
          service: 'spl',
          state: 'awaiting_subscription',
          subscribe_url: 'https://services.solstone.app/private-network',
        }), retiredEnv),
        createdAt: Date.now(),
        expiresAt: Date.now() + 60_000,
      });
      const pollGone = await callWorker(
        new Request(`https://services.solstone.app/handoff/spl?nonce=${waitingNonce}`),
        retiredEnv
      );
      expect(pollGone.status).toBe(410);

      // If entitlement arrives for an in-flight waiting handoff (delayed checkout across cutover), poll approves it.
      const paidWaitingNonce = WAITING_NONCE_2;
      await seedEntitlement({ accountId: unentitled.accountId, status: 'active', source: 'stripe', sourceRef: 'sub_inflight' });
      await insertServiceHandoff(workerEnv.DB, {
        handoffHash: await hashServiceHandoffNonce(paidWaitingNonce, retiredEnv),
        accountId: unentitled.accountId,
        service: 'spl',
        payloadEncrypted: await encryptEmail(JSON.stringify({
          service: 'spl',
          state: 'awaiting_subscription',
          subscribe_url: 'https://services.solstone.app/private-network',
        }), retiredEnv),
        createdAt: Date.now(),
        expiresAt: Date.now() + 60_000,
      });
      const pollApproved = await callWorker(
        new Request(`https://services.solstone.app/handoff/spl?nonce=${paidWaitingNonce}`),
        retiredEnv
      );
      expect(pollApproved.status).toBe(200);
      expect(await pollApproved.json()).toMatchObject({ service: 'spl', state: 'approved' });

      // Active paid account with cancel_at_period_end = 1 still approves /enable/spl and pushes COMP_ENTITLED_THROUGH.
      const paid = await seedAccount({ email: 'paid-retiring@example.com', testEnv: retiredEnv });
      const { cookie: paidCookie } = await seedSession(paid.accountId, { testEnv: retiredEnv });
      await seedEntitlement({
        accountId: paid.accountId,
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_paid_cap',
        currentPeriodEnd: Math.floor(Date.now() / 1000) + 86400 * 30,
        cancelAtPeriodEnd: true,
      });
      const paidConfirm = await callWorker(
        new Request('https://services.solstone.app/enable/spl/confirm', {
          method: 'POST',
          headers: {
            Origin: 'https://services.solstone.app',
            Cookie: paidCookie,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: new URLSearchParams({ csrf: TEST_CSRF, nonce: PAID_NONCE, instance: INSTANCE_A }),
        }),
        retiredEnv
      );
      expect(paidConfirm.status).toBe(200);
      expect(relay.pushes.at(-1)?.body).toEqual({
        instance_id: INSTANCE_A,
        entitled_until: COMP_ENTITLED_THROUGH,
      });

      // Pre-cutover entitled legacy Scout still approves /enable/spl.
      const scout = await seedAccount({ email: 'legacy-scout@example.com', testEnv: retiredEnv });
      const { cookie: scoutCookie } = await seedSession(scout.accountId, { testEnv: retiredEnv });
      await seedScoutApplication({ accountId: scout.accountId, status: 'approved', approved_at: Date.now() });
      await seedEntitlement({ accountId: scout.accountId, status: 'active', source: 'comp' });
      const scoutConfirm = await callWorker(
        new Request('https://services.solstone.app/enable/spl/confirm', {
          method: 'POST',
          headers: {
            Origin: 'https://services.solstone.app',
            Cookie: scoutCookie,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: new URLSearchParams({ csrf: TEST_CSRF, nonce: SCOUT_NONCE, instance: INSTANCE_B }),
        }),
        retiredEnv
      );
      expect(scoutConfirm.status).toBe(200);
      expect(relay.pushes.at(-1)?.body).toEqual({
        instance_id: INSTANCE_B,
        entitled_until: COMP_ENTITLED_THROUGH,
      });
    });
  });

  describe('AC-C2: paid homes, retries, stale bindings, ack/reminders, withdrawal, Scout decoupling, and solstone.me isolation', () => {
    it('preserves an enabled paid annual home with separate solstone.me sub across cancel_at_period_end, canceled update, late/retried deleted webhooks, refunds, and restoreAfterKeep', async () => {
      const relay = makeRelayRecorder();
      const email = makeEmailRecorder();
      const retiredEnv = makeTestEnv({
        SPL_SALES_RETIRED: 'true',
        RELAY: relay.binding,
        EMAIL: email.binding,
      });
      const nowSec = Math.floor(Date.now() / 1000);
      const periodEnd = nowSec + 180 * 86400;

      const account = await seedAccount({ email: 'mixed-annual@example.com', testEnv: retiredEnv });
      await seedStripeCustomer(account.accountId, 'cus_mixed');
      await upsertSplBinding(workerEnv.DB, { accountId: account.accountId, instanceId: INSTANCE_A, nowMs: Date.now() });
      await seedEntitlement({
        accountId: account.accountId,
        service: 'spl_hosted',
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_spl_annual',
        currentPeriodEnd: periodEnd,
      });
      await seedEntitlement({
        accountId: account.accountId,
        service: 'sme_hosted',
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_sme_annual',
        currentPeriodEnd: periodEnd,
      });

      const subCanceling = makeSubObj({
        id: 'sub_spl_annual',
        customer: 'cus_mixed',
        service: 'spl',
        status: 'active',
        periodEnd,
        cancelAtPeriodEnd: true,
      });

      installStripeFetchMock({
        'GET api.stripe.com/v1/subscriptions/sub_spl_annual': async () => stripeJson(subCanceling),
      });
      // 1. Scheduled cancellation webhook (no prior ack row!) -> stamps legacy_free_preserved=1, pushes COMP, sends ZERO emails.
      expect((await postWebhook(retiredEnv, {
        type: 'customer.subscription.updated',
        data: { object: subCanceling },
      })).status).toBe(200);
      expect(email.sent).toHaveLength(0);
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_A, entitled_until: COMP_ENTITLED_THROUGH });
      expect(await getEntitlementRow(account.accountId, 'spl_hosted')).toMatchObject({
        status: 'active',
        cancel_at_period_end: 1,
        legacy_free_preserved: 1,
        current_period_end: periodEnd,
      });

      // 2. Late invoice.paid does not downgrade COMP_ENTITLED_THROUGH back to current_period_end.
      expect((await postWebhook(retiredEnv, {
        type: 'invoice.paid',
        data: {
          object: {
            customer: 'cus_mixed',
            subscription: 'sub_spl_annual',
            billing_reason: 'subscription_cycle',
            amount_paid: 2000,
          },
        },
      })).status).toBe(200);
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_A, entitled_until: COMP_ENTITLED_THROUGH });
      expect(email.sent).toHaveLength(0);

      // 3. customer.subscription.updated with status='canceled' arriving before customer.subscription.deleted preserves reach.
      const subCanceled = makeSubObj({
        id: 'sub_spl_annual',
        customer: 'cus_mixed',
        service: 'spl',
        status: 'canceled',
        periodEnd,
      });
      expect((await postWebhook(retiredEnv, {
        type: 'customer.subscription.updated',
        data: { object: subCanceled },
      })).status).toBe(200);
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_A, entitled_until: COMP_ENTITLED_THROUGH });
      expect(await getEntitlementRow(account.accountId, 'spl_hosted')).toMatchObject({
        status: 'lapsed',
        source: 'stripe',
        current_period_end: periodEnd,
        legacy_free_preserved: 1,
      });

      // 4. Period-end customer.subscription.deleted arriving > RELAY_GRACE_DAYS past periodEnd + retry after relay push failure still pushes COMP.
      vi.useFakeTimers();
      vi.setSystemTime((periodEnd + 30 * 86400) * 1000);
      const flakyRelay = makeRelayRecorder({ failFirst: true });
      const flakyEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true', RELAY: flakyRelay.binding, EMAIL: email.binding });
      expect((await postWebhook(flakyEnv, {
        type: 'customer.subscription.deleted',
        data: { object: subCanceled },
      })).status).toBe(200);
      expect((await postWebhook(flakyEnv, {
        type: 'customer.subscription.deleted',
        data: { object: subCanceled },
      })).status).toBe(200);
      expect(flakyRelay.pushes.every((p) => p.body.entitled_until === COMP_ENTITLED_THROUGH)).toBe(true);
      expect(flakyRelay.pushes).toHaveLength(2);

      // 5. restoreAfterKeep / reconcileAllServices leaves preserved SPL home intact and solstone.me active.
      await reconcileAllServices(retiredEnv, account.accountId, Date.now(), null);
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_A, entitled_until: COMP_ENTITLED_THROUGH });

      // 6. Prorated refund webhook (charge.refunded) is a complete no-op.
      const pushesBeforeRefund = relay.pushes.length;
      expect((await postWebhook(retiredEnv, {
        type: 'charge.refunded',
        data: { object: { id: 'ch_123', customer: 'cus_mixed', amount_refunded: 1074 } },
      })).status).toBe(200);
      expect(relay.pushes.length).toBe(pushesBeforeRefund);
      expect(email.sent).toHaveLength(0);

      // 7. Separate solstone.me subscription is completely intact.
      expect(await getEntitlementRow(account.accountId, 'sme_hosted')).toMatchObject({
        status: 'active',
        source: 'stripe',
        source_ref: 'sub_sme_annual',
        current_period_end: periodEnd,
      });
    });

    it('makes zero relay pushes for unbound paid homes, never grants COMP to stale lapsed bindings, ignores mismatched old subs, and honors dark-mode lapse', async () => {
      const relay = makeRelayRecorder();
      const retiredEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true', RELAY: relay.binding });
      const nowSec = Math.floor(Date.now() / 1000);

      // Unbound working paid home -> 0 relay pushes.
      const unbound = await seedAccount({ email: 'unbound-paid@example.com', testEnv: retiredEnv });
      await seedStripeCustomer(unbound.accountId, 'cus_unbound');
      await seedEntitlement({
        accountId: unbound.accountId,
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_unbound',
        currentPeriodEnd: nowSec + 86400,
      });
      await postWebhook(retiredEnv, {
        type: 'customer.subscription.deleted',
        data: { object: makeSubObj({ id: 'sub_unbound', customer: 'cus_unbound', status: 'canceled' }) },
      });
      expect(relay.pushes).toHaveLength(0);

      // Already-lapsed home with a stale spl_bindings row NEVER gets COMP_ENTITLED_THROUGH.
      const lapsed = await seedAccount({ email: 'stale-lapsed@example.com', testEnv: retiredEnv });
      await seedStripeCustomer(lapsed.accountId, 'cus_lapsed');
      await upsertSplBinding(workerEnv.DB, { accountId: lapsed.accountId, instanceId: INSTANCE_A, nowMs: Date.now() });
      await seedEntitlement({
        accountId: lapsed.accountId,
        status: 'lapsed',
        source: 'stripe',
        sourceRef: 'sub_lapsed_old',
        currentPeriodEnd: nowSec - 60 * 86400,
      });
      await postWebhook(retiredEnv, {
        type: 'customer.subscription.deleted',
        data: { object: makeSubObj({ id: 'sub_lapsed_old', customer: 'cus_lapsed', status: 'canceled' }) },
      });
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_A, entitled_until: 0 });
      expect((await getEntitlementRow(lapsed.accountId)).legacy_free_preserved).toBe(0);

      // Mismatched deletedSubscriptionRef (both normal and withdrawn sub_old) never clobbers active sub_current.
      const resub = await seedAccount({ email: 'resub@example.com', testEnv: retiredEnv });
      await seedStripeCustomer(resub.accountId, 'cus_resub');
      await upsertSplBinding(workerEnv.DB, { accountId: resub.accountId, instanceId: INSTANCE_B, nowMs: Date.now() });
      await seedEntitlement({
        accountId: resub.accountId,
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_current',
        currentPeriodEnd: nowSec + 86400 * 60,
      });
      await workerEnv.DB.prepare(
        `INSERT INTO subscription_withdrawals (subscription_ref, account_id, service, purchased_at, submitted_at)
         VALUES ('sub_old_withdrawn', ?, 'spl_hosted', ?, ?)`
      ).bind(resub.accountId, nowSec - 86400 * 10, Date.now()).run();

      const pushesBeforeMismatch = relay.pushes.length;
      await postWebhook(retiredEnv, {
        type: 'customer.subscription.deleted',
        data: { object: makeSubObj({ id: 'sub_old_other', customer: 'cus_resub', status: 'canceled' }) },
      });
      await postWebhook(retiredEnv, {
        type: 'customer.subscription.deleted',
        data: { object: makeSubObj({ id: 'sub_old_withdrawn', customer: 'cus_resub', status: 'canceled' }) },
      });
      expect(relay.pushes.length).toBe(pushesBeforeMismatch);
      expect(await getEntitlementRow(resub.accountId)).toMatchObject({
        status: 'active',
        source_ref: 'sub_current',
      });

      // Dark-mode negative twin: with SPL_SALES_RETIRED unset, period-end still pushes 0.
      const darkEnv = makeTestEnv({ RELAY: relay.binding });
      await postWebhook(darkEnv, {
        type: 'customer.subscription.deleted',
        data: { object: makeSubObj({ id: 'sub_current', customer: 'cus_resub', status: 'canceled' }) },
      });
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_B, entitled_until: 0 });
    });

    it('clears legacy_free_preserved and pushes 0 on explicit withdrawal and ended-today cancellation, including retries', async () => {
      const relay = makeRelayRecorder();
      const retiredEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true', RELAY: relay.binding });
      const nowSec = Math.floor(Date.now() / 1000);

      // 14-day withdrawal.
      const wAcct = await seedAccount({ email: 'withdrawn@example.com', testEnv: retiredEnv });
      await seedStripeCustomer(wAcct.accountId, 'cus_withdrawn');
      await upsertSplBinding(workerEnv.DB, { accountId: wAcct.accountId, instanceId: INSTANCE_A, nowMs: Date.now() });
      await seedEntitlement({
        accountId: wAcct.accountId,
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_withdraw_1',
        currentPeriodEnd: nowSec + 86400 * 300,
        cancelAtPeriodEnd: true,
      });
      await workerEnv.DB.prepare(
        `INSERT INTO subscription_withdrawals (subscription_ref, account_id, service, purchased_at, submitted_at)
         VALUES ('sub_withdraw_1', ?, 'spl_hosted', ?, ?)`
      ).bind(wAcct.accountId, nowSec - 86400, Date.now()).run();

      await reconcileSplEntitlement(retiredEnv, wAcct.accountId, Date.now(), null, { paid: null });
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_A, entitled_until: 0 });
      expect((await getEntitlementRow(wAcct.accountId)).legacy_free_preserved).toBe(0);

      // Follow-up customer.subscription.deleted still pushes 0.
      await postWebhook(retiredEnv, {
        type: 'customer.subscription.deleted',
        data: { object: makeSubObj({ id: 'sub_withdraw_1', customer: 'cus_withdrawn', status: 'canceled' }) },
      });
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_A, entitled_until: 0 });

      // Ended-today cancel.
      const cAcct = await seedAccount({ email: 'ended-today@example.com', testEnv: retiredEnv });
      await seedStripeCustomer(cAcct.accountId, 'cus_ended');
      await upsertSplBinding(workerEnv.DB, { accountId: cAcct.accountId, instanceId: INSTANCE_B, nowMs: Date.now() });
      await seedEntitlement({
        accountId: cAcct.accountId,
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_ended_1',
        currentPeriodEnd: nowSec + 86400 * 300,
      });
      await workerEnv.DB.prepare(
        `INSERT INTO subscription_cancellations (
           subscription_ref, issued_at, account_id, service, cause, ends_today, ends_at, at_period_end, submitted_at
         ) VALUES ('sub_ended_1', ?, ?, 'spl_hosted', 1, 1, ?, 0, ?)`
      ).bind(nowSec, cAcct.accountId, nowSec, Date.now()).run();

      await reconcileSplEntitlement(retiredEnv, cAcct.accountId, Date.now(), null, { paid: null });
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_B, entitled_until: 0 });
      expect((await getEntitlementRow(cAcct.accountId)).legacy_free_preserved).toBe(0);
    });

    it('suppresses spl_hosted cancel acks, renewal reminders, and cooling-off notices without affecting sme/spb/spp or dark-mode acks', async () => {
      const email = makeEmailRecorder();
      const nowSec = 1_800_000_000;
      const nowMs = nowSec * 1000;
      const renewalSec = nowSec + 37 * 86400; // inside 35-40d annual reminder window
      const startDate = renewalSec - 365 * 86400;

      // Dark-mode test: cancel_at_period_end / cancel_at suppresses spl_hosted ack (even when subscription fetched from Stripe),
      // while normal active spl_hosted still sends ack.
      const darkEnv = makeTestEnv({ EMAIL: email.binding, SUBSCRIPTION_RULES: 'on' });
      const acctCancel = await seedAccount({ email: 'cancel-ack@example.com', testEnv: darkEnv });
      await seedEntitlement({
        accountId: acctCancel.accountId,
        service: 'spl_hosted',
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_cancel_at',
        currentPeriodEnd: renewalSec,
      });
      const subWithCancelAt = makeSubObj({
        id: 'sub_cancel_at',
        customer: 'cus_cancel_at',
        service: 'spl',
        startDate,
        periodEnd: renewalSec,
        cancelAt: renewalSec,
      });
      installStripeFetchMock({
        'GET api.stripe.com/v1/subscriptions/sub_cancel_at': async () => stripeJson(subWithCancelAt),
        'GET api.stripe.com/v1/checkout/sessions?subscription=sub_spl_normal': () => stripeJson({ data: [] }),
        'GET api.stripe.com/v1/subscriptions/sub_spl_normal': async () => stripeJson(makeSubObj({
          id: 'sub_spl_normal',
          customer: 'cus_spl_normal',
          service: 'spl',
          startDate: nowSec - 86400,
          periodEnd: renewalSec,
        })),
        'GET api.stripe.com/v1/subscriptions?customer=cus_spl_normal&status=all&limit=100': async () => stripeJson({ data: [] }),
      });

      // Fetched-from-Stripe path (subscription: null) with cancel_at sends zero ack/thanks.
      await maybeSendSubscriptionAck(darkEnv, {
        accountId: acctCancel.accountId,
        tag: 'spl',
        status: 'active',
        sourceRef: 'sub_cancel_at',
        subscription: null,
      });
      expect(email.sent).toHaveLength(0);

      // Negative twin: normal active spl subscription in dark mode still sends ack (and first-purchase thanks).
      const acctNormal = await seedAccount({ email: 'normal-ack@example.com', testEnv: darkEnv });
      await seedEntitlement({
        accountId: acctNormal.accountId,
        service: 'spl_hosted',
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_spl_normal',
        currentPeriodEnd: renewalSec,
      });
      await maybeSendSubscriptionAck(darkEnv, {
        accountId: acctNormal.accountId,
        tag: 'spl',
        status: 'active',
        sourceRef: 'sub_spl_normal',
        subscription: null,
      });
      expect(email.sent.length).toBeGreaterThanOrEqual(1);
      expect(email.sent[0].to).toBe('normal-ack@example.com');
      email.sent.length = 0;

      // Retired mode: runRenewalReminders skips spl_hosted sorting BEFORE sme/spb/spp while sending reminders for all three others.
      const retiredEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true', EMAIL: email.binding, SUBSCRIPTION_RULES: 'on' });
      const acctA = await seedAccount({ email: 'a-reminders@example.com', testEnv: retiredEnv });
      // Seed spl_hosted and sme/spb/spp on the same account (alphabetical order: sme < spb < spl < spp; also seed an earlier accountId with spl_hosted).
      const earlyAccountId = '00000000-0000-0000-0000-000000000001';
      await workerEnv.DB.prepare('INSERT INTO accounts (id, created_at) VALUES (?, ?)').bind(earlyAccountId, nowMs).run();
      await workerEnv.DB.prepare(
        `INSERT INTO account_emails (id, account_id, address_encrypted, address_lower_hash, is_primary, verified_at, created_at)
         VALUES ('em-early', ?, ?, 'hash-early', 1, ?, ?)`
      ).bind(earlyAccountId, await encryptEmail('early-spl@example.com', retiredEnv), nowMs, nowMs).run();
      await workerEnv.DB.prepare('UPDATE accounts SET primary_email_id = ? WHERE id = ?').bind('em-early', earlyAccountId).run();
      await seedEntitlement({
        accountId: earlyAccountId,
        service: 'spl_hosted',
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_rem_spl',
        currentPeriodEnd: renewalSec,
      });
      await seedEntitlement({
        accountId: acctA.accountId,
        service: 'sme_hosted',
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_rem_sme',
        currentPeriodEnd: renewalSec,
      });
      await seedEntitlement({
        accountId: acctA.accountId,
        service: 'spb_hosted',
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_rem_spb',
        currentPeriodEnd: renewalSec,
      });
      await seedEntitlement({
        accountId: acctA.accountId,
        service: 'spp_hosted',
        status: 'active',
        source: 'stripe',
        sourceRef: 'sub_rem_spp',
        currentPeriodEnd: renewalSec,
      });

      const subMap = {
        sub_rem_spl: makeSubObj({ id: 'sub_rem_spl', customer: 'cus_1', service: 'spl', startDate, periodEnd: renewalSec, unitAmount: 2000 }),
        sub_rem_sme: makeSubObj({ id: 'sub_rem_sme', customer: 'cus_2', service: 'sme', startDate, periodEnd: renewalSec, unitAmount: 500 }),
        sub_rem_spb: makeSubObj({ id: 'sub_rem_spb', customer: 'cus_2', service: 'spb', startDate, periodEnd: renewalSec, unitAmount: 4800 }),
        sub_rem_spp: makeSubObj({ id: 'sub_rem_spp', customer: 'cus_2', service: 'spp', startDate, periodEnd: renewalSec, unitAmount: 9600 }),
      };
      installStripeFetchMock({
        'GET api.stripe.com/v1/subscriptions/sub_rem_spl': async () => stripeJson(subMap.sub_rem_spl),
        'GET api.stripe.com/v1/subscriptions/sub_rem_sme': async () => stripeJson(subMap.sub_rem_sme),
        'GET api.stripe.com/v1/subscriptions/sub_rem_spb': async () => stripeJson(subMap.sub_rem_spb),
        'GET api.stripe.com/v1/subscriptions/sub_rem_spp': async () => stripeJson(subMap.sub_rem_spp),
        'GET api.stripe.com/v1/checkout/sessions': async () => stripeJson({ data: [] }),
        'GET api.stripe.com/v1/invoices': async () => stripeJson({ data: [] }),
      });

      await runRenewalReminders(retiredEnv, nowMs);
      expect(email.sent).toHaveLength(3);
      expect(email.sent.every((m) => m.to === 'a-reminders@example.com')).toBe(true);

      // maybeSendRenewalPaidNotice skips spl_hosted under SPL_SALES_RETIRED while still firing for sme_hosted.
      email.sent.length = 0;
      const renewedStart = nowSec - 3600;
      const renewedEnd = renewedStart + 365 * 86400;
      const splCycleSub = makeSubObj({
        id: 'sub_rem_spl',
        customer: 'cus_1',
        service: 'spl',
        startDate: renewedStart - 365 * 86400,
        periodStart: renewedStart,
        periodEnd: renewedEnd,
      });
      const smeCycleSub = makeSubObj({
        id: 'sub_rem_sme',
        customer: 'cus_2',
        service: 'sme',
        startDate: renewedStart - 365 * 86400,
        periodStart: renewedStart,
        periodEnd: renewedEnd,
        unitAmount: 500,
      });
      const cycleInvoice = {
        billing_reason: 'subscription_cycle',
        status: 'paid',
        amount_paid: 500,
        created: nowSec,
        status_transitions: { paid_at: nowSec },
        lines: { data: [{ period: { start: renewedStart, end: renewedEnd } }] },
      };
      await maybeSendRenewalPaidNotice(retiredEnv, { accountId: earlyAccountId, tag: 'spl', subscription: splCycleSub, invoice: cycleInvoice, nowMs });
      expect(email.sent).toHaveLength(0);
      await maybeSendRenewalPaidNotice(retiredEnv, { accountId: acctA.accountId, tag: 'sme', subscription: smeCycleSub, invoice: cycleInvoice, nowMs });
      expect(email.sent).toHaveLength(1);
    });

    it('decouples Scout approvals/revocations from SPL reach and admin consistency warnings after cutover', async () => {
      const relay = makeRelayRecorder();
      const retiredEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true', RELAY: relay.binding });
      const darkEnv = makeTestEnv({ RELAY: relay.binding });
      const token = await mintToken();

      // 1. Brand-new post-cutover Scout with a stale spl_bindings row: approving Scout inserts ZERO spl_hosted rows,
      // pushes 0 (never COMP), and GET /admin/accounts/:id emits zero approved_scout_missing_entitlement:spl_hosted warning.
      const newScout = await seedAccount({ email: 'new-scout@example.com', testEnv: retiredEnv });
      await upsertSplBinding(workerEnv.DB, { accountId: newScout.accountId, instanceId: INSTANCE_A, nowMs: Date.now() });
      await seedScoutApplication({ accountId: newScout.accountId, status: 'pending', applied_at: Date.now() });

      const approveRes = await callWorker(
        new Request(`https://services.solstone.app/admin/scouts/${newScout.accountId}/approve`, {
          method: 'POST',
          headers: { 'Cf-Access-Jwt-Assertion': token, 'Content-Type': 'application/json' },
          body: JSON.stringify({ reason_code: 'application_approved' }),
        }),
        retiredEnv
      );
      expect(approveRes.status).toBe(200);
      expect(await getEntitlementRow(newScout.accountId, 'spl_hosted')).toBeNull();
      expect(await getEntitlementRow(newScout.accountId, 'sme_hosted')).toMatchObject({ status: 'active', source: 'comp' });
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_A, entitled_until: 0 });

      const retiredDetail = await (await callWorker(
        new Request(`https://services.solstone.app/admin/accounts/${newScout.accountId}`, {
          headers: { 'Cf-Access-Jwt-Assertion': token },
        }),
        retiredEnv
      )).json();
      expect(retiredDetail.consistency_warnings).toEqual([]);

      // Dark-mode negative twin: same approved Scout without spl_hosted row still produces the warning when dark.
      const darkDetail = await (await callWorker(
        new Request(`https://services.solstone.app/admin/accounts/${newScout.accountId}`, {
          headers: { 'Cf-Access-Jwt-Assertion': token },
        }),
        darkEnv
      )).json();
      expect(darkDetail.consistency_warnings).toContain('approved_scout_missing_entitlement:spl_hosted');

      // 2. Existing active Scout revoked after cutover: SPL reach is preserved (legacy_free_preserved=1, COMP pushed)
      // while sme/spb/spp revoke normally.
      const existingScout = await seedAccount({ email: 'old-scout@example.com', testEnv: retiredEnv });
      await upsertSplBinding(workerEnv.DB, { accountId: existingScout.accountId, instanceId: INSTANCE_B, nowMs: Date.now() });
      await seedScoutApplication({ accountId: existingScout.accountId, status: 'approved', approved_at: Date.now() });
      await seedEntitlement({ accountId: existingScout.accountId, service: 'spl_hosted', status: 'active', source: 'comp' });
      await seedEntitlement({ accountId: existingScout.accountId, service: 'sme_hosted', status: 'active', source: 'comp' });

      const revokeRes = await callWorker(
        new Request(`https://services.solstone.app/admin/scouts/${existingScout.accountId}/revoke`, {
          method: 'POST',
          headers: { 'Cf-Access-Jwt-Assertion': token, 'Content-Type': 'application/json' },
          body: JSON.stringify({ reason_code: 'eligibility_ended' }),
        }),
        retiredEnv
      );
      expect(revokeRes.status).toBe(200);
      expect(await getEntitlementRow(existingScout.accountId, 'spl_hosted')).toMatchObject({
        status: 'lapsed',
        source: 'comp',
        legacy_free_preserved: 1,
      });
      expect(await getEntitlementRow(existingScout.accountId, 'sme_hosted')).toMatchObject({ status: 'lapsed' });
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_B, entitled_until: COMP_ENTITLED_THROUGH });

      // 3. Re-approving/pre-approving a preserved account as a Scout keeps legacy_free_preserved=1 and COMP_ENTITLED_THROUGH.
      const preApproveRes = await callWorker(
        new Request('https://services.solstone.app/admin/scouts/pre-approve', {
          method: 'POST',
          headers: { 'Cf-Access-Jwt-Assertion': token, 'Content-Type': 'application/json' },
          body: JSON.stringify({ email: 'old-scout@example.com', reason_code: 'eligibility_restored' }),
        }),
        retiredEnv
      );
      expect(preApproveRes.status).toBe(200);
      expect(await getEntitlementRow(existingScout.accountId, 'spl_hosted')).toMatchObject({
        status: 'lapsed',
        legacy_free_preserved: 1,
      });
      expect(relay.pushes.at(-1)?.body).toEqual({ instance_id: INSTANCE_B, entitled_until: COMP_ENTITLED_THROUGH });
    });
  });
});
