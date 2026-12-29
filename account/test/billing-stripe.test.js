import './contract-words.js';
import { CHECKOUT_LOCALES } from '../../i18n/generated/terms-locales.mjs';
import { withRequestLocale } from '../../i18n/account.mjs';
import { renderServicesSpb, renderServicesTerms } from '../src/html.js';
import { STRIPE_LOCALES } from '../../i18n/contracts.mjs';
import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { isSpbEntitledToServe } from '../src/spb-entitlement.js';
import { isSppEntitledToServe } from '../src/spp-entitlement.js';
import { isSmeEntitledToServe } from '../src/sme-entitlement.js';
import { clearSpbBindingLapsed, markSpbBindingLapsed } from '../src/db.js';
import worker from '../src/index.js';
import { BILLED_SERVICES, createCheckoutSession } from '../src/stripe.js';
import { TEST_CSRF, installConsoleSpy, installStripeFetchMock, makeTestEnv, resetDb, seedAccount, seedEntitlement, seedScoutApplication, seedSession, seedSpbBinding, signStripeWebhook } from './helpers.js';

describe('billing stripe core', () => {
  beforeEach(async () => {
    await resetDb();
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('verifies webhook signatures and rejects stale or tampered bodies without writes', async () => {
    const testEnv = makeTestEnv();
    const event = { type: 'unknown.event', data: { object: {} } };
    const raw = JSON.stringify(event);
    const valid = await postWebhook(testEnv, raw);
    expect(valid.status).toBe(200);

    const badSig = await worker.fetch(new Request('https://services.solstone.app/stripe/webhook', {
      method: 'POST',
      headers: { 'Stripe-Signature': 't=1,v1=bad' },
      body: raw,
    }), testEnv);
    expect(badSig.status).toBe(400);

    const stale = await postWebhook(testEnv, raw, Math.floor(Date.now() / 1000) - 301);
    expect(stale.status).toBe(400);

    const signature = await signStripeWebhook(raw, testEnv.STRIPE_WEBHOOK_SECRET);
    const tampered = await worker.fetch(new Request('https://services.solstone.app/stripe/webhook', {
      method: 'POST',
      headers: { 'Stripe-Signature': signature },
      body: JSON.stringify({ type: 'unknown.event', data: { object: { changed: true } } }),
    }), testEnv);
    expect(tampered.status).toBe(400);
    await expect(entitlementCount()).resolves.toBe(0);
  });

  it('creates customer mapping and active entitlement from checkout completion idempotently', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'stripe-owner@example.com', testEnv });
    const { calls } = installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_checkout': async () => stripeJson({
        id: 'sub_checkout',
        status: 'active',
        current_period_end: 1_800_000_123,
        customer: 'cus_checkout',
        metadata: { service: 'spl' },
      }),
      'POST api.stripe.com/v1/customers/cus_checkout': async () => stripeJson({ id: 'cus_checkout', preferred_locales: ['en'] }),
    });

    const raw = JSON.stringify({
      type: 'checkout.session.completed',
      data: { object: { client_reference_id: account.accountId, customer: 'cus_checkout', subscription: 'sub_checkout' } },
    });
    expect((await postWebhook(testEnv, raw)).status).toBe(200);
    expect((await postWebhook(testEnv, raw)).status).toBe(200);

    await expect(stripeCustomerRow(account.accountId)).resolves.toMatchObject({
      account_id: account.accountId,
      stripe_customer_id: 'cus_checkout',
    });
    // Receipts and invoices follow the customer's preferred_locales, pinned to English.
    const pins = calls.filter((call) => call.method === 'POST' && call.url.pathname === '/v1/customers/cus_checkout');
    expect(pins).toHaveLength(2);
    expect([...pins[0].body.entries()]).toEqual([['preferred_locales[0]', 'en']]);
    await expect(entitlementRow(account.accountId)).resolves.toMatchObject({
      account_id: account.accountId,
      service: 'spl_hosted',
      status: 'active',
      current_period_end: 1_800_000_123,
      source: 'stripe',
      source_ref: 'sub_checkout',
    });
  });

  const earlier = ['invoice.payment_failed', 'invoice.paid', 'customer.subscription.updated', 'checkout.session.completed'];
  async function purchase(service) {
    const env = makeTestEnv({ HUB_SUBSCRIPTION_CREATED_URL: 'https://hub.test/created' });
    const { accountId } = await seedAccount({ testEnv: env });
    const customer = 'cus_first';
    const hosted = service + '_hosted';
    const end = Math.floor(Date.now() / 1000) - 60;
    const sub = {
      id: 'sub_first', customer, metadata: { service }, object: 'subscription', status: 'active',
      current_period_end: end, start_date: end - 365 * 86400,
      items: { data: [{ quantity: 1, price: { unit_amount: 500, currency: 'usd', recurring: { interval: 'year' } } }] },
    };
    await seedStripeCustomer(accountId, customer);
    await seedEntitlement({ accountId, service: hosted, currentPeriodEnd: end, sourceRef: sub.id, cancelAtPeriodEnd: true });
    if (service === 'spb') await seedSpbBinding({ accountId });
    const row = () => entitlementRow(accountId, hosted);
    const marker = () => env.DB.prepare('SELECT lapsed_at FROM spb_bindings WHERE account_id = ?').bind(accountId).first('lapsed_at');
    const claims = () => env.DB.prepare('SELECT COUNT(*) AS n FROM subscription_created_claims').first('n');
    const invoice = dahliaInvoice({ customer, service, subscription: sub.id });
    const events = {
      'customer.subscription.updated': sub,
      'customer.subscription.deleted': { ...sub, status: 'canceled' },
      'checkout.session.completed': { id: 'cs_first', client_reference_id: accountId, customer, subscription: sub.id },
      'invoice.paid': invoice,
      'invoice.payment_failed': invoice,
    };
    const send = (type, object = events[type]) => sendEvent(env, { type, data: { object } });
    return { env, sub, accountId, hosted, end, row, marker, claims, send };
  }

  it('keeps the page buttons in English Stripe text and switches the notice with the whole step', async () => {
    const env = makeTestEnv({ SUBSCRIPTION_RULES: 'on' });
    const { calls } = installStripeFetchMock({ 'POST api.stripe.com/v1/checkout/sessions': () => stripeJson({}) });
    const create = () => createCheckoutSession(env, {
      accountId: 'acct', customer: 'cus', service: 'spb', priceId: 'price', idempotencyKey: 'same',
      successUrl: 'https://services.solstone.app/', cancelUrl: 'https://services.solstone.app/', withdrawal: true,
    });
    for (const locale of ['es-419', 'hi']) await withRequestLocale({ locale }, async () => {
      const page = renderServicesSpb({ menu: {}, csrf: 'x', entitlement: null, startNowBox: true, keyInfo: true });
      // es-419 has every step and the privacy policy, so nothing is left to say in English
      if (locale === 'hi') expect(page).toContain('TEST-CHECKOUT');
      else expect(page).not.toContain('english-notice');
      expect(page).toContain(locale === 'hi' ? 'start my service now' : 'TEST-START');
      expect(page).toContain('<em>TEST-CANCEL</em>');
      const terms = renderServicesTerms();
      expect(terms.split('TEST-CANCEL')).toHaveLength(6);
      expect(terms).toContain('TEST-CONFIRM');
      await create();
    });
    await create();
    await create();
    expect(calls.map((c) => c.body.get('locale'))).toEqual(['es-419', 'en', 'en', 'en']);
    const messages = calls.map((c) => c.body.get('custom_text[submit][message]'));
    expect(messages[0]).toContain('TEST-CANCEL');
    expect(messages[0]).toContain('TEST-WITHDRAW');
    expect(messages[1]).toContain('TEST-CANCEL');
    expect(messages[2]).toContain('cancel contracts here');
    const keys = calls.map((c) => c.init.headers['Idempotency-Key']);
    expect(keys[1]).not.toBe(keys[2]);
    expect(keys[2]).toBe(keys[3]);
  });

  it('does not claim a receipt when the language lookup fails before checkout completion', async () => {
    const { env, sub, send, row, accountId } = await purchase('sme');
    env.SUBSCRIPTION_RULES = 'on';
    installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_first': () => stripeJson(sub),
      'GET api.stripe.com/v1/checkout/sessions?subscription=sub_first': () => new Response('{}', { status: 500 }),
      'POST api.stripe.com/v1/customers/cus_first': () => stripeJson({}),
    });
    await send('invoice.paid');
    expect((await row()).status).toBe('active');
    expect(env.EMAIL.sent).toHaveLength(0);
    await send('checkout.session.completed', { id: 'cs_first', customer: sub.customer,
      client_reference_id: accountId, subscription: sub.id, locale: 'es-419' });
    expect(env.EMAIL.sent).toHaveLength(1);
    expect(env.EMAIL.sent[0].text).toContain('TEST-CANCEL');
  });

  for (const locale of CHECKOUT_LOCALES) {
    it.each(['invoice.paid', 'customer.subscription.updated'])('uses the checkout language for ' + locale + ' after %s arrives first', async (type) => {
      const { env, sub, send, accountId } = await purchase('sme');
      env.SUBSCRIPTION_RULES = 'on';
      const session = { subscription: sub.id, locale: STRIPE_LOCALES[locale] };
      const { calls } = installStripeFetchMock({
        'GET api.stripe.com/v1/subscriptions/sub_first': () => stripeJson(sub),
        'GET api.stripe.com/v1/checkout/sessions?subscription=sub_first': () => stripeJson({ data: [session] }),
        'POST api.stripe.com/v1/customers/cus_first': () => stripeJson({}),
      });
      await send(type);
      expect(env.EMAIL.sent).toHaveLength(1);
      expect(env.EMAIL.sent[0].html).toContain('<html lang="' + locale + '">');
      await send('checkout.session.completed', { id: 'cs_first', customer: sub.customer,
        client_reference_id: accountId, ...session });
      expect(env.EMAIL.sent).toHaveLength(1);
      expect(calls.find(({ method, url }) => method === 'POST' && url.pathname === '/v1/customers/cus_first')
        .body.get('preferred_locales[0]')).toBe(session.locale);
    });
  }

  it.each(earlier)('keeps ended backup off after an earlier %s', async (type) => {
    const { env, sub, send, marker, claims, row } = await purchase('spb');
    installStripeFetchMock({ 'GET api.stripe.com': () => stripeJson({ ...sub, status: 'canceled' }) });
    await send('customer.subscription.deleted');
    const at = await marker();
    expect(at).toBeGreaterThan(0);
    expect((await row()).status).toBe('lapsed');
    await send(type);
    expect(isSpbEntitledToServe(await row(), Math.floor(Date.now() / 1000), env)).toBe(false);
    expect((await row()).status).toBe('lapsed');
    expect(await marker()).toBe(at);
    expect(await claims()).toBe(0);
    expect(env.EMAIL.sent).toHaveLength(0);
  });

  it.each(['spp', 'sme'])('keeps the replacement %s through notices for an older purchase', async (service) => {
    const { env, accountId, sub, send, claims, row } = await purchase(service);
    const next = { ...sub, customer: service === 'spp' ? sub.customer : 'cus_second', id: 'sub_second', current_period_end: sub.current_period_end + 31536000 };
    const checkout = { customer: next.customer, subscription: next.id, id: 'cs_second', client_reference_id: accountId };
    installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_first': () => stripeJson({ ...sub, status: 'canceled' }),
      'GET api.stripe.com/v1/subscriptions/sub_second': () => stripeJson(next),
    });
    await send('checkout.session.completed', checkout);
    await send('checkout.session.completed', checkout);
    const winner = await row();
    expect(winner).toMatchObject({ status: 'active', source_ref: next.id, current_period_end: next.current_period_end });
    expect(await claims()).toBe(1);
    expect(env.EMAIL.sent).toHaveLength(1);
    for (const type of [...earlier, 'customer.subscription.deleted']) {
      await send(type);
      expect.soft(await row(), type).toEqual({ ...winner, updated_at: expect.any(Number) });
    }
    await send('customer.subscription.deleted', { ...sub, id: null });
    expect(await row()).toEqual({ ...winner, updated_at: expect.any(Number) });
    expect(await claims()).toBe(1);
    expect(env.EMAIL.sent).toHaveLength(1);
  });

  it.each([
    ['spb', isSpbEntitledToServe], ['sme', isSmeEntitledToServe], ['spp', isSppEntitledToServe],
  ])('keeps %s grace tied to the last paid end through failure and recovery', async (tag, serves) => {
    const { env, sub, send, end, row } = await purchase(tag);
    const current = { ...sub, status: 'past_due', current_period_end: end + 31536000 };
    installStripeFetchMock({ 'GET api.stripe.com': () => stripeJson(current) });
    const order = ['invoice.payment_failed', 'customer.subscription.updated'];
    if (tag === 'sme') order.reverse();
    for (const type of [...order, 'invoice.paid', 'checkout.session.completed']) {
      await send(type);
      const due = await row();
      expect(due).toMatchObject({ status: 'past_due', current_period_end: end, cancel_at_period_end: 1 });
      expect(serves(due, end + 14 * 86400, env)).toBe(true);
      expect(serves(due, end + 14 * 86400 + 1, env)).toBe(false);
    }
    current.status = 'active';
    await send('invoice.paid');
    const paidThrough = current.current_period_end;
    current.current_period_end += 31536000;
    await send('invoice.payment_failed');
    expect(await row()).toMatchObject({ status: 'active', current_period_end: paidThrough });
  });

  it('rechecks a subscription when its deletion wins during a paid invoice read', async () => {
    const { sub, marker, send, row } = await purchase('spb');
    let deleted = false;
    installStripeFetchMock({ 'GET api.stripe.com': async () => {
      if (deleted) return stripeJson({ ...sub, status: 'canceled' });
      deleted = true;
      await send('customer.subscription.deleted');
      return stripeJson(sub);
    } });
    await send('invoice.paid');
    expect(deleted).toBe(true);
    expect((await row()).status).toBe('lapsed');
    expect(await marker()).toBeGreaterThan(0);
  });

  it('leaves the old sign-in alone when a customer moves during a read', async () => {
    const { env, sub, send, row } = await purchase('sme');
    const other = await seedAccount({ email: 'other@example.com', testEnv: env });
    const before = await row();
    installStripeFetchMock({ 'GET api.stripe.com': async () => {
      await env.DB.prepare('UPDATE stripe_customers SET account_id = ? WHERE stripe_customer_id = ?').bind(other.accountId, sub.customer).run();
      return stripeJson({ ...sub, current_period_end: sub.current_period_end + 31536000 });
    } });
    await send('invoice.paid');
    expect(await row()).toEqual(before);
  });

  it('does not turn complimentary coverage into delinquent paid coverage', async () => {
    const { accountId, sub, send, row } = await purchase('spb');
    await seedScoutApplication({ accountId, status: 'approved', approved_at: 1000 });
    installStripeFetchMock({ 'GET api.stripe.com': () => stripeJson({ ...sub, status: 'past_due' }) });
    await send('customer.subscription.deleted');
    await send('invoice.payment_failed');
    await send('customer.subscription.updated');
    expect(await row()).toMatchObject({ status: 'active', source: 'comp' });
  });

  it('keeps the backup lapse marker consistent when marker updates finish out of order', async () => {
    const { env, accountId, marker, send, sub } = await purchase('spb');
    await send('customer.subscription.deleted');
    const at = await marker();
    await clearSpbBindingLapsed(env.DB, { accountId });
    expect(at).toBeGreaterThan(0);
    expect(await marker()).toBe(at);
    installStripeFetchMock({ 'GET api.stripe.com': () => stripeJson({ ...sub, id: 'sub_new', current_period_end: sub.current_period_end + 31536000 }) });
    await send('invoice.paid', { customer: sub.customer, subscription: 'sub_new' });
    await markSpbBindingLapsed(env.DB, { accountId, nowMs: Date.now() });
    expect(await marker()).toBeNull();
  });

  it('rejects a failed subscription read and applies the retry only to the right customer and service', async () => {
    const { sub, row, send } = await purchase('spb');
    const before = await row();
    let reply = stripeJson({}, 503);
    installStripeFetchMock({ 'GET api.stripe.com': () => reply });
    await expect(send('customer.subscription.updated')).rejects.toThrow('stripe request failed');
    reply = stripeJson({ ...sub, customer: 'cus_wrong' });
    await expect(send('customer.subscription.updated')).rejects.toThrow('invalid subscription');
    reply = stripeJson({ ...sub, metadata: { service: 'spp' } });
    await send('customer.subscription.updated');
    expect(await entitlementCount()).toBe(1);
    expect(await row()).toEqual(before);
    reply = stripeJson({ ...sub, status: 'past_due' });
    await send('customer.subscription.updated');
    expect((await row()).status).toBe('past_due');
  });

  it('keeps a replacement when an older subscription ends during a read', async () => {
    const { env, accountId, sub, send, row, hosted, claims } = await purchase('spp');
    await seedEntitlement({ accountId, service: hosted, sourceRef: 'sub_replacement' });
    let ended = false;
    installStripeFetchMock({ 'GET api.stripe.com': async () => {
      if (ended) return stripeJson({ ...sub, status: 'canceled' });
      ended = true;
      await send('customer.subscription.deleted');
      return stripeJson(sub);
    } });
    await send('checkout.session.completed');
    expect(ended).toBe(true);
    expect(await row()).toMatchObject({ source_ref: 'sub_replacement', status: 'active' });
    expect(await claims()).toBe(0);
    expect(env.EMAIL.sent).toHaveLength(0);
  });

  it('never starts service from a failure even with a currently active or canceled subscription', async () => {
    const { env, accountId, sub, send, row } = await purchase('spb');
    await env.DB.prepare('DELETE FROM entitlements WHERE account_id = ?').bind(accountId).run();
    await seedScoutApplication({ accountId, status: 'approved', approved_at: 1000 });
    let status = 'active';
    installStripeFetchMock({ 'GET api.stripe.com': () => stripeJson({ ...sub, status }) });
    await send('invoice.payment_failed');
    expect(await row()).toBeNull();
    status = 'canceled';
    await send('invoice.payment_failed');
    expect(await row()).toBeNull();
  });

  it('does not confirm a purchase replaced during notification', async () => {
    const { env, sub, send, row, claims } = await purchase('spp');
    installStripeFetchMock({ 'GET api.stripe.com': () => stripeJson(sub) });
    await env.DB.prepare(`CREATE TRIGGER switch_purchase AFTER INSERT ON subscription_created_claims
      BEGIN UPDATE entitlements SET source_ref = 'sub_new' WHERE source_ref = 'sub_first'; END`).run();
    try {
      await send('checkout.session.completed');
      expect(await claims()).toBe(1);
      expect((await row()).source_ref).toBe('sub_new');
      expect(env.EMAIL.sent).toHaveLength(0);
    } finally {
      await env.DB.prepare('DROP TRIGGER switch_purchase').run();
    }
  });

  it('maps subscription and invoice webhooks onto entitlement state', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'mapped@example.com', testEnv });
    await seedStripeCustomer(account.accountId, 'cus_mapped');
    await seedEntitlement({
      accountId: account.accountId,
      status: 'active',
      currentPeriodEnd: 1_800_000_000,
      sourceRef: 'sub_status',
      cancelAtPeriodEnd: true,
    });
    let status = 'past_due';
    installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_status': () => stripeJson({
        id: 'sub_status', customer: 'cus_mapped', status, metadata: { service: 'spl' },
      }),
      'GET api.stripe.com/v1/subscriptions/sub_invoice': async () => stripeJson({
        id: 'sub_invoice',
        status,
        current_period_end: 1_900_000_000,
        customer: 'cus_mapped',
        metadata: { service: 'spl' },
      }),
    });

    await sendEvent(testEnv, {
      type: 'customer.subscription.updated',
      data: { object: { id: 'sub_status', customer: 'cus_mapped', metadata: { service: 'spl' }, status: 'past_due', current_period_end: 1_800_000_000, cancel_at_period_end: true } },
    });
    await expect(entitlementRow(account.accountId)).resolves.toMatchObject({
      status: 'past_due',
      current_period_end: 1_800_000_000,
      source_ref: 'sub_status',
      cancel_at_period_end: 1,
    });

    status = 'incomplete';
    await sendEvent(testEnv, {
      type: 'customer.subscription.updated',
      data: { object: { id: 'sub_status', customer: 'cus_mapped', metadata: { service: 'spl' }, status: 'incomplete', current_period_end: 1_800_000_111 } },
    });
    await expect(entitlementRow(account.accountId)).resolves.toMatchObject({
      status: 'past_due',
      current_period_end: 1_800_000_000,
    });

    await sendEvent(testEnv, {
      type: 'customer.subscription.deleted',
      data: { object: { id: 'sub_status', customer: 'cus_mapped', metadata: { service: 'spl' }, status: 'canceled', current_period_end: 1_800_000_222 } },
    });
    await expect(entitlementRow(account.accountId)).resolves.toMatchObject({
      status: 'lapsed',
      // Stripe deletion sends paid=null; DB COALESCE preserves the prior paid period.
      current_period_end: 1_800_000_000,
      source: 'stripe',
    });

    status = 'active';
    await sendEvent(testEnv, {
      type: 'invoice.paid',
      data: { object: { customer: 'cus_mapped', subscription: 'sub_invoice' } },
    });
    await expect(entitlementRow(account.accountId)).resolves.toMatchObject({
      status: 'active',
      current_period_end: 1_900_000_000,
      source_ref: 'sub_invoice',
    });

    status = 'past_due';
    await sendEvent(testEnv, {
      type: 'invoice.payment_failed',
      data: { object: { customer: 'cus_mapped', subscription: 'sub_invoice', subscription_details: { metadata: { service: 'spl' } } } },
    });
    await expect(entitlementRow(account.accountId)).resolves.toMatchObject({
      status: 'past_due',
      current_period_end: 1_900_000_000,
      source_ref: 'sub_invoice',
    });
    await expect(entitlementRow(account.accountId, 'spb_hosted')).resolves.toBeNull();
  });

  // What forces a new billed service to be wired: every service checkout can sell is
  // walked through every event the webhook reconciles, and each must land on its own
  // entitlement and on no other. A service added to BILLED_SERVICES without a reconciler
  // fails here, not in production as another product's grant.
  it.each(BILLED_SERVICES)('reconciles %s events onto its own entitlement and no other', async (service) => {
    const own = `${service}_hosted`;
    const others = BILLED_SERVICES.filter((other) => other !== service).map((other) => `${other}_hosted`);
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: `walk-${service}@example.com`, testEnv });
    await seedStripeCustomer(account.accountId, `cus_walk_${service}`);
    const subscription = (extra = {}) => ({
      id: `sub_${service}`,
      customer: `cus_walk_${service}`,
      metadata: { service },
      status: 'active',
      current_period_end: 1_900_000_000,
      ...extra,
    });
    let current = subscription();
    installStripeFetchMock({
      [`GET api.stripe.com/v1/subscriptions/sub_${service}`]: async () => stripeJson(current),
    });
    const expectOnlyOwn = async (match) => {
      await expect(entitlementRow(account.accountId, own)).resolves.toMatchObject(match);
      for (const other of others) await expect(entitlementRow(account.accountId, other)).resolves.toBeNull();
    };

    await sendEvent(testEnv, {
      type: 'checkout.session.completed',
      data: { object: { client_reference_id: account.accountId, customer: `cus_walk_${service}`, subscription: `sub_${service}` } },
    });
    await expectOnlyOwn({ status: 'active', source: 'stripe', source_ref: `sub_${service}`, current_period_end: 1_900_000_000 });

    current = subscription({ status: 'past_due' });
    await sendEvent(testEnv, {
      type: 'customer.subscription.updated',
      data: { object: subscription({ status: 'past_due', current_period_end: 1_950_000_000 }) },
    });
    await expectOnlyOwn({ status: 'past_due', current_period_end: 1_900_000_000 });

    current = subscription({ status: 'active' });
    await sendEvent(testEnv, {
      type: 'invoice.paid',
      data: { object: { customer: `cus_walk_${service}`, subscription: `sub_${service}` } },
    });
    await expectOnlyOwn({ status: 'active', current_period_end: 1_900_000_000 });

    current = subscription({ status: 'past_due' });
    await sendEvent(testEnv, {
      type: 'invoice.payment_failed',
      data: { object: { customer: `cus_walk_${service}`, subscription: `sub_${service}`, subscription_details: { metadata: { service } } } },
    });
    await expectOnlyOwn({ status: 'past_due' });

    // The same two events in the shape this account's webhook actually delivers.
    current = subscription({ status: 'active' });
    await sendEvent(testEnv, {
      type: 'invoice.paid',
      data: { object: dahliaInvoice({ customer: `cus_walk_${service}`, subscription: `sub_${service}`, service }) },
    });
    await expectOnlyOwn({ status: 'active', current_period_end: 1_900_000_000 });

    current = subscription({ status: 'past_due' });
    await sendEvent(testEnv, {
      type: 'invoice.payment_failed',
      data: { object: dahliaInvoice({ customer: `cus_walk_${service}`, subscription: `sub_${service}`, service }) },
    });
    await expectOnlyOwn({ status: 'past_due' });

    await sendEvent(testEnv, {
      type: 'customer.subscription.deleted',
      data: { object: subscription({ status: 'canceled' }) },
    });
    await expectOnlyOwn({ status: 'lapsed' });
  });

  // The regression the legacy-shape fixtures could never see. Since the webhook endpoint
  // follows the account default (2026-03-25.dahlia), an invoice carries neither
  // `subscription` nor `subscription_details`; both live under `parent.subscription_details`.
  // A handler reading only the legacy fields returns early on invoice.paid and, since the
  // strict service tag, reconciles nothing on invoice.payment_failed, so a private-network
  // customer whose card fails would stay `active`. These run the shipped shape and only it.
  it('revives invoice.paid and keeps invoice.payment_failed working for the shape this account receives', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'dahlia-invoice@example.com', testEnv });
    await seedStripeCustomer(account.accountId, 'cus_dahlia');
    await seedEntitlement({
      accountId: account.accountId,
      status: 'active',
      currentPeriodEnd: 1_700_000_000,
      sourceRef: 'sub_dahlia',
    });
    const logged = installConsoleSpy();
    let status = 'past_due';
    installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_dahlia': async () => stripeJson({
        id: 'sub_dahlia', status, current_period_end: 1_900_000_000, customer: 'cus_dahlia', metadata: { service: 'spl' },
      }),
    });
    const invoice = dahliaInvoice({ customer: 'cus_dahlia', subscription: 'sub_dahlia', service: 'spl' });

    await sendEvent(testEnv, { type: 'invoice.payment_failed', data: { object: invoice } });
    await expect(entitlementRow(account.accountId)).resolves.toMatchObject({ status: 'past_due' });
    status = 'active';

    await sendEvent(testEnv, { type: 'invoice.paid', data: { object: invoice } });
    await expect(entitlementRow(account.accountId)).resolves.toMatchObject({
      status: 'active',
      current_period_end: 1_900_000_000,
      source_ref: 'sub_dahlia',
    });
    expect(logged.calls.filter(({ args }) => args[0] === 'stripe_event_service_unknown')).toHaveLength(0);
    logged.restore();
  });

  it('grants nothing for a Stripe object that is untagged or carries a tag no service owns', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'unknown-tag@example.com', testEnv });
    await seedStripeCustomer(account.accountId, 'cus_unknown');
    const logged = installConsoleSpy();
    installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_unknown': async () => stripeJson({
        id: 'sub_unknown', status: 'active', current_period_end: 1_900_000_000, customer: 'cus_unknown',
      }),
    });

    for (const metadata of [undefined, {}, { service: '' }, { service: 'spx' }, { service: 'toString' }, { service: 7 }]) {
      const object = { id: 'sub_unknown', customer: 'cus_unknown', status: 'active', current_period_end: 1_900_000_000, metadata };
      await sendEvent(testEnv, { type: 'customer.subscription.updated', data: { object } });
      await sendEvent(testEnv, { type: 'customer.subscription.deleted', data: { object } });
      await sendEvent(testEnv, {
        type: 'invoice.payment_failed',
        data: { object: { customer: 'cus_unknown', subscription: 'sub_unknown', subscription_details: { metadata } } },
      });
      await sendEvent(testEnv, {
        type: 'invoice.payment_failed',
        data: { object: dahliaInvoice({ customer: 'cus_unknown', subscription: 'sub_unknown', metadata }) },
      });
    }
    await sendEvent(testEnv, {
      type: 'invoice.paid',
      data: { object: { customer: 'cus_unknown', subscription: 'sub_unknown' } },
    });
    await sendEvent(testEnv, {
      type: 'invoice.paid',
      data: { object: dahliaInvoice({ customer: 'cus_unknown', subscription: 'sub_unknown', metadata: {} }) },
    });

    await expect(entitlementCount()).resolves.toBe(0);
    const unknown = logged.calls.filter(({ level, args }) => level === 'error' && args[0] === 'stripe_event_service_unknown');
    expect(unknown).toHaveLength(6 * 4 + 2);
    logged.restore();
  });

  // The contracts say the customer agrees to the terms with a separate, affirmative step
  // before any charge. Stripe only collects that step when asked, and only once a terms URL is
  // set in the Dashboard, so the request field is behind an exact-string switch. This proves
  // all three checkouts honor it identically, and that nothing but the exact string turns it on.
  it.each([
    ['spl', '/billing/checkout', { plan: 'annual' }],
    ['spb', '/services/backup/checkout', { plan: 'annual' }],
    ['sme', '/services/solstone-me/checkout', { plan: 'annual' }],
  ])('%s checkout asks Stripe to collect terms assent only when STRIPE_TERMS_ASSENT is exactly "required"', async (_service, path, fields) => {
    const logged = installConsoleSpy();
    const checkoutFor = async (overrides) => {
      const testEnv = makeTestEnv(overrides);
      const account = await seedAccount({ email: `terms-${Math.random().toString(36).slice(2)}@example.com`, testEnv });
      const session = await seedSession(account.accountId, { testEnv });
      const { calls } = installStripeFetchMock({
        'POST api.stripe.com/v1/checkout/sessions': async () => stripeJson({ id: 'cs_terms', url: 'https://checkout.stripe.test/terms' }),
      });
      const response = await postForm(path, testEnv, new URLSearchParams({ csrf: TEST_CSRF, ...fields }), session.cookie);
      expect(response.headers.get('Location')).toBe('https://checkout.stripe.test/terms');
      return calls[0].body;
    };
    const warned = () => logged.calls.filter(({ level, args }) => level === 'warn' && args[0] === 'stripe_checkout_terms_assent_off').length;

    const on = await checkoutFor({ STRIPE_TERMS_ASSENT: 'required' });
    expect(on.get('custom_text[submit][message]')).toBe('by purchasing this service, you agree to enroll in an automatic renewal contract: it renews automatically at the end of each billing period, until you cancel. cancel anytime: sign in at services.solstone.app, open the service, use the manage billing button, and cancel on the billing page it opens. when you cancel, the service keeps working through the end of the period you have already paid for, then stops.');
    expect(on.get('consent_collection[terms_of_service]')).toBe('required');
    expect(warned()).toBe(0);

    for (const value of [undefined, '', 'true', '1', 'REQUIRED', ' required', 'none']) {
      const off = await checkoutFor({ STRIPE_TERMS_ASSENT: value });
      expect(off.get('custom_text[submit][message]')).toBe('by purchasing this service, you agree to enroll in an automatic renewal contract: it renews automatically at the end of each billing period, until you cancel. cancel anytime: sign in at services.solstone.app, open the service, use the manage billing button, and cancel on the billing page it opens. when you cancel, the service keeps working through the end of the period you have already paid for, then stops.');
      expect(off.has('consent_collection[terms_of_service]')).toBe(false);
    }
    expect(warned()).toBe(7);
    logged.restore();
  });

  // Stripe answers a refused checkout with an HTTP error, and the owner must land back on the
  // service page with the error flash, not on a bare 500 from the worker.
  it.each([
    ['spl', '/billing/checkout', { plan: 'annual' }, '/private-network?checkout=error'],
    ['spb', '/services/backup/checkout', { plan: 'annual' }, '/services/backup?checkout=error'],
    ['sme', '/services/solstone-me/checkout', { plan: 'annual' }, '/services/solstone-me?checkout=error'],
  ])('%s checkout returns to the service page when Stripe refuses the session', async (_service, path, fields, location) => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: `refused-${Math.random().toString(36).slice(2)}@example.com`, testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    installStripeFetchMock({
      'POST api.stripe.com/v1/checkout/sessions': async () => stripeJson({ error: { message: 'refused' } }, 400),
    });

    const response = await postForm(path, testEnv, new URLSearchParams({ csrf: TEST_CSRF, ...fields }), session.cookie);

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe(location);
  });

  it('refuses to create a checkout for a service checkout does not sell', async () => {
    const testEnv = makeTestEnv();
    const base = { accountId: 'acct', priceId: 'price_x', customer: 'cus_x', customerEmail: '', successUrl: 'https://x.test/ok', cancelUrl: 'https://x.test/no', idempotencyKey: 'key' };
    await expect(createCheckoutSession(testEnv, { ...base })).rejects.toThrow('billed service');
    await expect(createCheckoutSession(testEnv, { ...base, service: 'spx' })).rejects.toThrow('billed service');
  });

  it('ignores a legacy failure for another backup subscription', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'spb-invoice-failed@example.com', testEnv });
    await seedStripeCustomer(account.accountId, 'cus_mapped');
    await seedEntitlement({
      accountId: account.accountId,
      service: 'spl_hosted',
      status: 'active',
      currentPeriodEnd: 1_800_000_000,
      sourceRef: 'sub_spl_existing',
    });
    await seedEntitlement({
      accountId: account.accountId,
      service: 'spb_hosted',
      status: 'active',
      currentPeriodEnd: 1_950_000_000,
      sourceRef: 'sub_spb_existing',
    });
    installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_invoice': () => stripeJson({
        id: 'sub_invoice', customer: 'cus_mapped', status: 'past_due', metadata: { service: 'spb' },
      }),
    });

    await sendEvent(testEnv, {
      type: 'invoice.payment_failed',
      data: {
        object: {
          customer: 'cus_mapped',
          subscription: 'sub_invoice',
          subscription_details: { metadata: { service: 'spb' } },
        },
      },
    });

    await expect(entitlementRow(account.accountId, 'spb_hosted')).resolves.toMatchObject({
      status: 'active',
      current_period_end: 1_950_000_000,
      source_ref: 'sub_spb_existing',
    });
    await expect(entitlementRow(account.accountId, 'spl_hosted')).resolves.toMatchObject({
      status: 'active',
      current_period_end: 1_800_000_000,
      source_ref: 'sub_spl_existing',
    });
  });

  it('creates checkout sessions with locked Stripe fields and redirects to hosted checkout', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'checkout@example.com', testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    const { calls } = installStripeFetchMock({
      'POST api.stripe.com/v1/checkout/sessions': async () => stripeJson({ id: 'cs_test', url: 'https://checkout.stripe.test/session' }),
    });

    const response = await postForm('/billing/checkout', testEnv, new URLSearchParams({
      csrf: TEST_CSRF,
      plan: 'annual',
    }), session.cookie);
    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('https://checkout.stripe.test/session');
    expect(calls).toHaveLength(1);
    expect(calls[0].init.headers['Stripe-Version']).toBe('2024-09-30.acacia');
    expect(calls[0].init.headers['Idempotency-Key']).toMatch(/[0-9a-f-]{36}/i);
    expect(calls[0].body.get('mode')).toBe('subscription');
    expect(calls[0].body.get('locale')).toBe('en');
    expect(calls[0].body.get('client_reference_id')).toBe(account.accountId);
    expect(calls[0].body.get('subscription_data[metadata][service]')).toBe('spl');
    expect(calls[0].body.get('subscription_data[metadata][account_id]')).toBe(account.accountId);
    expect(calls[0].body.get('allow_promotion_codes')).toBe('true');
    expect(calls[0].body.get('automatic_tax[enabled]')).toBe('true');
    expect(calls[0].body.get('line_items[0][price]')).toBe('price_annual_test');
    expect(calls[0].body.get('line_items[0][quantity]')).toBe('1');
    expect(calls[0].body.get('success_url')).toBe('https://services.solstone.app/billing/return?status=success');
    expect(calls[0].body.get('cancel_url')).toBe('https://services.solstone.app/billing/return?status=cancel');
    expect(calls[0].body.get('customer_email')).toBe('checkout@example.com');
    expect(calls[0].body.has('customer')).toBe(false);

    await seedStripeCustomer(account.accountId, 'cus_existing');
    const existingCustomerResponse = await postForm('/billing/checkout', testEnv, new URLSearchParams({
      csrf: TEST_CSRF,
      plan: 'monthly',
    }), session.cookie);
    expect(existingCustomerResponse.status).toBe(303);
    expect(calls[1].body.get('line_items[0][price]')).toBe('price_monthly_test');
    expect(calls[1].body.get('customer')).toBe('cus_existing');
    expect(calls[1].body.has('customer_email')).toBe(false);
  });

  it('creates spb checkout sessions when service and price are provided directly', async () => {
    const testEnv = makeTestEnv();
    const { calls } = installStripeFetchMock({
      'POST api.stripe.com/v1/checkout/sessions': async () => stripeJson({ id: 'cs_spb', url: 'https://checkout.stripe.test/spb-session' }),
    });

    const checkout = await createCheckoutSession(testEnv, {
      accountId: 'acct_spb_checkout',
      priceId: testEnv.STRIPE_PRICE_SPB_ANNUAL,
      customer: 'cus_spb_checkout',
      customerEmail: '',
      successUrl: 'https://services.solstone.app/billing/return?status=success',
      cancelUrl: 'https://services.solstone.app/billing/return?status=cancel',
      idempotencyKey: 'spb-checkout-idempotency-key',
      service: 'spb',
    });

    expect(checkout.url).toBe('https://checkout.stripe.test/spb-session');
    expect(calls).toHaveLength(1);
    expect(calls[0].body.get('subscription_data[metadata][service]')).toBe('spb');
    expect(calls[0].body.get('line_items[0][price]')).toBe('price_spb_annual_test');
  });

  it('redirects approved scouts away from Stripe checkout', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'checkout-comped@example.com', testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
    const { calls } = installStripeFetchMock();

    const response = await postForm('/billing/checkout', testEnv, new URLSearchParams({
      csrf: TEST_CSRF,
      plan: 'annual',
    }), session.cookie);

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/private-network?checkout=comped');
    expect(calls).toHaveLength(0);
  });

  it('creates billing portal sessions for existing Stripe customers', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'portal@example.com', testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedStripeCustomer(account.accountId, 'cus_portal');
    const { calls } = installStripeFetchMock({
      'POST api.stripe.com/v1/billing_portal/sessions': async () => stripeJson({ id: 'bps_test', url: 'https://billing.stripe.test/session' }),
    });

    const response = await postForm('/billing/portal', testEnv, new URLSearchParams({ csrf: TEST_CSRF }), session.cookie);
    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('https://billing.stripe.test/session');
    expect(calls[0].body.get('customer')).toBe('cus_portal');
    expect(calls[0].body.get('locale')).toBe('en');
    expect(calls[0].body.get('return_url')).toBe('https://services.solstone.app/private-network');
    expect(calls[0].body.has('flow_data[type]')).toBe(false);
  });

  it('opens the private-network cancel flow for only its own subscription', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'cancel-network@example.com', testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedStripeCustomer(account.accountId, 'cus_cancel_network');
    await seedEntitlement({ accountId: account.accountId, service: 'spl_hosted', sourceRef: 'sub_network' });
    await seedEntitlement({ accountId: account.accountId, service: 'spb_hosted', sourceRef: 'sub_backup' });
    const { calls } = installStripeFetchMock({
      'POST api.stripe.com/v1/billing_portal/sessions': async () => stripeJson({ id: 'bps_cancel_network', url: 'https://billing.stripe.test/cancel-network' }),
    });

    const response = await postForm('/billing/cancel', testEnv, new URLSearchParams({ csrf: TEST_CSRF }), session.cookie);

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('https://billing.stripe.test/cancel-network');
    expect(calls[0].body.get('flow_data[type]')).toBe('subscription_cancel');
    expect(calls[0].body.get('flow_data[subscription_cancel][subscription]')).toBe('sub_network');
    expect(calls[0].body.toString()).not.toContain('sub_backup');
    expect(calls[0].body.get('flow_data[after_completion][redirect][return_url]')).toBe('https://services.solstone.app/private-network');
  });

  it('returns to the service page when Stripe refuses a cancel-flow session', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'cancel-network-error@example.com', testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedStripeCustomer(account.accountId, 'cus_cancel_network_error');
    await seedEntitlement({ accountId: account.accountId, service: 'spl_hosted', sourceRef: 'sub_network_error' });
    installStripeFetchMock({
      'POST api.stripe.com/v1/billing_portal/sessions': async () => stripeJson({ error: {} }, 500),
    });

    const response = await postForm('/billing/cancel', testEnv, new URLSearchParams({ csrf: TEST_CSRF }), session.cookie);

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/private-network?billing=error');
  });

  it('renders public, subscribe, active, past due, and return states through private network', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'render@example.com', testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const unauth = await worker.fetch(new Request('https://services.solstone.app/private-network'), testEnv);
    expect(unauth.status).toBe(200);
    expect(await unauth.text()).toContain('<h1>private network</h1>');

    const subscribe = await get('/private-network', testEnv, session.cookie);
    expect(subscribe.status).toBe(200);
    expect(await subscribe.text()).toContain('pay yearly');

    await seedEntitlement({ accountId: account.accountId, status: 'active', currentPeriodEnd: 1_800_000_000 });
    installStripeFetchMock({
      'GET api.stripe.com/v1/subscriptions/sub_seeded': async () => new Response(JSON.stringify({ object: 'subscription', items: { data: [{ quantity: 1, price: { unit_amount: 2000, currency: 'usd', recurring: { interval: 'year' } } }] } })),
    });
    const active = await get('/private-network', testEnv, session.cookie);
    const activeHtml = await active.text();
    expect(activeHtml).toContain('your private network is on');
    expect(activeHtml).toContain('renews on 2027-01-15 at $20, plus any sales tax');
    expect(activeHtml).toContain('manage billing');
    expect(activeHtml).toContain('action="/billing/cancel"');

    await seedEntitlement({ accountId: account.accountId, status: 'past_due', currentPeriodEnd: 1_800_000_000 });
    const pastDue = await get('/private-network', testEnv, session.cookie);
    expect(await pastDue.text()).toContain("your last payment didn't go through");

    for (const suffix of ['', '?status=success', '?status=cancel']) {
      const returned = await get('/billing/return' + suffix, testEnv, session.cookie);
      expect(returned.status).toBe(303);
      expect(returned.headers.get('Location')).toBe('/billing?billing=return');
    }
  });

  it('renders comped scout private network without renewal or billing management', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ email: 'render-comp@example.com', testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedEntitlement({
      accountId: account.accountId,
      status: 'active',
      currentPeriodEnd: null,
      source: 'comp',
      sourceRef: null,
    });

    const response = await get('/private-network', testEnv, session.cookie);
    const html = await response.text();

    expect(response.status).toBe(200);
    expect(html).toContain("free while you're an approved scout");
    expect(html).toContain('your private network is on');
    expect(html).not.toContain('renews');
    expect(html).not.toContain('action="/billing/portal"');
  });
});

// An invoice as this account's webhook receives it (2026-03-25.dahlia): the subscription and
// its metadata sit under `parent.subscription_details`, with no top-level `subscription` or
// `subscription_details`. Asserting the absence keeps this fixture from quietly drifting back
// to the legacy shape, which is how the handlers came to read a payload that never arrived.
function dahliaInvoice({ customer, subscription, service, metadata = { service } }) {
  const invoice = {
    id: 'in_dahlia',
    object: 'invoice',
    customer,
    parent: {
      type: 'subscription_details',
      subscription_details: { subscription, metadata },
    },
  };
  expect(invoice).not.toHaveProperty('subscription');
  expect(invoice).not.toHaveProperty('subscription_details');
  return invoice;
}

async function sendEvent(testEnv, event) {
  const response = await postWebhook(testEnv, JSON.stringify(event));
  expect(response.status).toBe(200);
  return response;
}

async function postWebhook(testEnv, rawBody, t = Math.floor(Date.now() / 1000)) {
  const signature = await signStripeWebhook(rawBody, testEnv.STRIPE_WEBHOOK_SECRET, t);
  const ctx = createExecutionContext();
  const response = await worker.fetch(new Request('https://services.solstone.app/stripe/webhook', {
    method: 'POST',
    headers: { 'Stripe-Signature': signature },
    body: rawBody,
  }), testEnv, ctx);
  await waitOnExecutionContext(ctx);
  return response;
}

function get(path, testEnv, cookie = '') {
  const headers = cookie ? { Cookie: cookie } : {};
  return worker.fetch(new Request(`https://services.solstone.app${path}`, { headers }), testEnv);
}

function postForm(path, testEnv, body, cookie = '') {
  const headers = {
    Origin: 'https://services.solstone.app',
    'Content-Type': 'application/x-www-form-urlencoded',
  };
  if (cookie) headers.Cookie = cookie;
  return worker.fetch(new Request(`https://services.solstone.app${path}`, {
    method: 'POST',
    headers,
    body,
  }), testEnv);
}

function stripeJson(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

async function seedStripeCustomer(accountId, stripeCustomerId) {
  await workerEnv.DB
    .prepare('INSERT INTO stripe_customers (account_id, stripe_customer_id, created_at) VALUES (?, ?, ?)')
    .bind(accountId, stripeCustomerId, 1_000)
    .run();
}

async function entitlementRow(accountId, service = 'spl_hosted') {
  return workerEnv.DB
    .prepare('SELECT account_id, service, status, current_period_end, source, source_ref, cancel_at_period_end, updated_at FROM entitlements WHERE account_id = ? AND service = ?')
    .bind(accountId, service)
    .first();
}

async function stripeCustomerRow(accountId) {
  return workerEnv.DB
    .prepare('SELECT account_id, stripe_customer_id, created_at FROM stripe_customers WHERE account_id = ?')
    .bind(accountId)
    .first();
}

async function entitlementCount() {
  const row = await workerEnv.DB.prepare('SELECT COUNT(*) AS count FROM entitlements').first();
  return row.count;
}
