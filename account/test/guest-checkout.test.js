import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { exportJWK, generateKeyPair } from 'jose';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import contract from '../protocol/service-enable-proof.json';
import { decryptEmail, encryptEmail, hashWithPepper } from '../src/crypto.js';
import { claimGuestMove, moveGuestPurchaseRecords } from '../src/db.js';
import { sweepGuestPurchases } from '../src/guest-checkout.js';
import worker from '../src/index.js';
import { serviceStripeCustomer } from '../src/stripe-customers.js';
import { installFakeSolstoneMeZone } from './fake-solstone-me-zone.js';
import {
  TEST_CSRF,
  installStripeFetchMock,
  makeTestEnv,
  resetDb,
  rowCount,
  seedAccount,
  seedAccountEmail,
  seedEntitlement,
  seedScoutApplication,
  seedSession,
  signStripeWebhook,
} from './helpers.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';

const ORIGIN = 'https://services.solstone.app';
const DAY = 86400;
const HOUR_MS = 60 * 60 * 1000;
const BUYER = 'buyer@example.com';
// Past the time a correction belongs to the request that claimed it.
const later = () => Date.now() + 6 * 60 * 1000;
const ON = {
  STRIPE_TERMS_ASSENT: 'required',
  WITHDRAWAL_DOOR: 'on',
  SUBSCRIPTION_RULES: 'on',
  SERVICE_ENABLE_PROOF_REQUIRED: 'true',
  ONE_PAGE_CHECKOUT: 'sme',
  GUEST_CHECKOUT: 'sme',
  SOLSTONE_ME_ZONE_ID: 'test-solstone-me-zone-id',
  SOLSTONE_ME_DNS_API_TOKEN: 'test-solstone-me-dns-token',
};

let nonceSeed = 0;
const nextNonce = () => `${'ABCDEFGHJKMNPQRSTVWXYZ'[nonceSeed++ % 22]}`.repeat(52);

async function journal() {
  return generateReachKeyPair();
}

async function scene(overrides = {}) {
  const env = makeTestEnv({ ...ON, ...overrides });
  return { env, home: await journal(), stripe: stripe() };
}

const reply = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

// A Stripe that keeps sessions, subscriptions, invoices, customers and refunds.
function stripe() {
  const sessions = new Map();
  const keys = new Map();
  const state = {
    sessions, subscriptions: new Map(), refunds: [], deleted: [], emails: new Map(), creates: [],
    failRefunds: 0, refuseEmail: false, failCreates: 0,
    // Consumed one per subscription read: false makes that read fail.
    subReads: [],
  };
  // Stripe answers an idempotency key with whatever it answered first, a failure included.
  const failedKeys = new Set();
  const mock = installStripeFetchMock({
    default: async ({ method, url, init, body }) => {
      const path = url.pathname;
      if (method === 'POST' && path === '/v1/checkout/sessions') {
        const key = init.headers['Idempotency-Key'];
        if (keys.has(key)) return reply(sessions.get(keys.get(key)));
        if (failedKeys.has(key)) return reply({ error: {} }, 500);
        if (state.failCreates > 0) {
          state.failCreates--;
          failedKeys.add(key);
          return reply({ error: {} }, 500);
        }
        const id = `cs_${sessions.size + 1}`;
        sessions.set(id, { id, url: `https://checkout.stripe.test/${id}`, status: 'open', subscription: null, customer: null });
        keys.set(key, id);
        state.creates.push(body);
        return reply(sessions.get(id));
      }
      let at = path.match(/^\/v1\/checkout\/sessions\/(cs_\d+)(\/expire)?$/);
      if (at) {
        const session = sessions.get(at[1]);
        if (at[2]) {
          if (session.status !== 'open') return reply({ error: {} }, 400);
          session.status = 'expired';
        }
        return reply(session);
      }
      at = path.match(/^\/v1\/subscriptions\/(sub_[^/]+)$/);
      if (at) {
        const sub = state.subscriptions.get(at[1]);
        if (method === 'GET' && state.subReads.shift() === false) return reply({ error: {} }, 500);
        if (method === 'DELETE') sub.status = 'canceled';
        return reply(sub);
      }
      if (path === '/v1/subscriptions') {
        return reply({ data: [...state.subscriptions.values()].filter((sub) => sub.customer === url.searchParams.get('customer')) });
      }
      if (path === '/v1/invoices') {
        return reply({ data: [{ id: 'in_1', amount_paid: 500, charge: `ch_${url.searchParams.get('subscription')}` }] });
      }
      if (path === '/v1/refunds') {
        if (state.failRefunds > 0) {
          state.failRefunds--;
          return reply({ error: {} }, 500);
        }
        state.refunds.push(body.get('charge'));
        return reply({ id: `re_${state.refunds.length}` });
      }
      at = path.match(/^\/v1\/customers\/(cus_[^/]+)$/);
      if (at) {
        if (method === 'DELETE') {
          state.deleted.push(at[1]);
          return reply({ id: at[1], deleted: true });
        }
        if (body.get('email') && state.refuseEmail) return reply({ error: { code: 'email_invalid' } }, 400);
        if (body.get('email')) state.emails.set(at[1], body.get('email'));
        return reply({ id: at[1] });
      }
      throw new Error(`unexpected stripe call ${method} ${path}`);
    },
  });
  state.calls = mock.calls;
  let paid = 0;
  state.pay = (id) => {
    const session = sessions.get(id);
    const n = ++paid;
    session.status = 'complete';
    session.subscription = `sub_${n}`;
    session.customer = `cus_${n}`;
    const now = Math.floor(Date.now() / 1000);
    state.subscriptions.set(session.subscription, {
      id: session.subscription, object: 'subscription', status: 'active', customer: session.customer, metadata: { service: 'sme' },
      created: now, start_date: now, current_period_end: now + 365 * DAY, cancel_at_period_end: false, cancel_at: null,
      items: { data: [{ quantity: 1, price: { unit_amount: 500, currency: 'usd', recurring: { interval: 'year' } } }] },
    });
    return session;
  };
  return state;
}

async function proofFor(s, nonce, home = s.home) {
  const iat = Math.floor(Date.now() / 1000);
  return {
    assertion: await mintHomeReachAssertion({
      instanceId: home.instanceId, privateKey: home.privateKey,
      claims: { scope: contract.scope, service: 'sme', nonce, iat, exp: iat + contract.lifetime_seconds },
    }),
    ca_pubkey: home.publicKeyPem,
  };
}

const unescape = (text) => text.replaceAll('&quot;', '"').replaceAll('&#39;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');

async function send(s, path, init = {}) {
  const ctx = createExecutionContext();
  const response = await worker.fetch(new Request(`${ORIGIN}${path}`, init), s.env, ctx);
  await waitOnExecutionContext(ctx);
  return response;
}

async function open(s, { nonce = nextNonce(), proof, home = s.home, cookie = '' } = {}) {
  const query = new URLSearchParams({ nonce, instance: home.instanceId, ...(proof ?? await proofFor(s, nonce, home)) });
  const response = await send(s, `/enable/solstone-me?${query}`, { headers: cookie ? { Cookie: cookie } : {} });
  const html = await response.text();
  const fields = {};
  for (const [tag] of html.matchAll(/<input type="hidden"[^>]*>/g)) {
    fields[tag.match(/name="([^"]*)"/)[1]] = unescape(tag.match(/value="([^"]*)"/)?.[1] ?? '');
  }
  return { response, html, nonce, fields, pays: html.includes('data-turn-on-payment') };
}

const post = (s, path, fields, cookie = '') => send(s, path, {
  method: 'POST',
  headers: { Origin: ORIGIN, 'Content-Type': 'application/x-www-form-urlencoded', ...(cookie ? { Cookie: cookie } : {}) },
  body: new URLSearchParams(fields),
});

const pay = (s, page, fields = {}, path = '/enable/solstone-me/confirm') => post(s, path, {
  ...page.fields, plan: 'annual', start_now: 'yes', action: 'pay', ...fields,
});

const buyerCookie = (response) => (response.headers.get('Set-Cookie') || '').split(';')[0];
const sessionOf = (response) => new URL(response.headers.get('Location')).pathname.slice(1);

async function webhook(s, sessionId, email = BUYER, type = 'checkout.session.completed') {
  const session = s.stripe.sessions.get(sessionId);
  const reference = s.stripe.creates[Number(sessionId.slice(3)) - 1].get('client_reference_id');
  const raw = JSON.stringify({
    type,
    data: { object: {
      id: sessionId, client_reference_id: reference, customer: session.customer, subscription: session.subscription,
      customer_details: { email },
    } },
  });
  return send(s, '/stripe/webhook', {
    method: 'POST', headers: { 'Stripe-Signature': await signStripeWebhook(raw, s.env.STRIPE_WEBHOOK_SECRET) }, body: raw,
  });
}

// Tap pay, pay at Stripe, and let Stripe tell us.
async function buy(s, { email = BUYER, home = s.home } = {}) {
  const page = await open(s, { home });
  const tapped = await pay(s, page);
  expect(tapped.status).toBe(303);
  const sessionId = sessionOf(tapped);
  const cookie = buyerCookie(tapped);
  s.stripe.pay(sessionId);
  expect((await webhook(s, sessionId, email)).status).toBe(200);
  const id = s.stripe.creates[Number(sessionId.slice(3)) - 1].get('client_reference_id').slice('guest:'.length);
  return { page, sessionId, cookie, id };
}

const askOnce = (s, nonce) => send(s, `/handoff/solstone-me?nonce=${nonce}`);

async function paidPage(s, id, cookie = '') {
  const response = await send(s, `/enable/solstone-me/paid?p=${id}`, { headers: cookie ? { Cookie: cookie } : {} });
  const html = await response.text();
  return { response, html, state: html.match(/data-paid-return="([^"]+)"/)?.[1] ?? '' };
}

const move = (s, cookie, email) => post(s, '/enable/solstone-me/email', { csrf: TEST_CSRF, email }, cookie);

const purchase = (id) => workerEnv.DB.prepare('SELECT * FROM guest_purchases WHERE id = ?').bind(id).first();
const accountFor = async (s, email) => (await workerEnv.DB
  .prepare('SELECT account_id FROM account_emails WHERE address_lower_hash = ?')
  .bind(await hashWithPepper(email, s.env)).first())?.account_id ?? null;
const rows = async (sql, ...values) => (await workerEnv.DB.prepare(sql).bind(...values).all()).results;
const sme = (accountId) => workerEnv.DB
  .prepare("SELECT status, source, source_ref FROM entitlements WHERE account_id = ? AND service = 'sme_hosted'")
  .bind(accountId).first();
const bindings = (s, home = s.home) => rows('SELECT * FROM sme_bindings WHERE instance_id = ?', home.instanceId);
const mailTo = (s, address) => s.env.EMAIL.sent.filter((message) => message.to === address);

async function mint(s, home = s.home) {
  const { publicKey } = await generateKeyPair('EdDSA', { crv: 'Ed25519', extractable: true });
  return send(s, '/reach/mcp/bridge-token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      instance_id: home.instanceId,
      assertion: await mintHomeReachAssertion({
        instanceId: home.instanceId, privateKey: home.privateKey,
        claims: { scope: 'mcp.bridge.register', acme_account_uri: 'https://acme-v02.api.letsencrypt.org/acme/acct/123456' },
      }),
      ca_pubkey: home.publicKeyPem,
      cnf_jwk: await exportJWK(publicKey),
    }),
  });
}

describe('buying solstone.me without signing in', () => {
  beforeEach(async () => {
    await resetDb();
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it('switched off, a visitor with no session is sent to sign in, as before', async () => {
    const s = await scene({ GUEST_CHECKOUT: '' });
    const page = await open(s);
    expect(page.response.status).toBe(303);
    expect(page.response.headers.get('Location')).toContain('next_sig=');
    const tapped = await post(s, '/enable/solstone-me/confirm', { nonce: page.nonce, instance: s.home.instanceId, action: 'pay' });
    expect(tapped.status).toBe(303);
    expect(tapped.headers.get('Location')).toContain('next_sig=');
    expect(await rowCount('guest_purchases')).toBe(0);
  });

  it('never offers payment without the journal\'s proof, even where a proof is not yet required', async () => {
    const s = await scene({ SERVICE_ENABLE_PROOF_REQUIRED: undefined });
    const page = await open(s, { proof: {} });
    expect(page.response.status).toBe(303);
    const tapped = await post(s, '/enable/solstone-me/confirm', { nonce: page.nonce, instance: s.home.instanceId, action: 'pay', csrf: TEST_CSRF });
    expect(tapped.status).toBe(303);
    expect(s.stripe.calls).toHaveLength(0);
  });

  it('goes from the turn-on page to a working journal, on a new sign-in for the address', async () => {
    const s = await scene();
    const page = await open(s);
    expect(page.response.status).toBe(200);
    expect(page.pays).toBe(true);
    const tapped = await pay(s, page);
    expect(tapped.status).toBe(303);
    const sessionId = sessionOf(tapped);
    const cookie = buyerCookie(tapped);
    expect(tapped.headers.get('Set-Cookie')).toMatch(/^__Host-sme_buy=[0-9a-f]{64}; Path=\/; Max-Age=86400; HttpOnly; Secure; SameSite=Lax$/);
    const sent = s.stripe.creates[0];
    expect(sent.get('customer')).toBeNull();
    expect(sent.get('customer_email')).toBeNull();
    expect(sent.get('client_reference_id')).toMatch(/^guest:/);
    expect(sent.get('subscription_data[metadata][account_id]')).toBeNull();
    expect(Number(sent.get('expires_at'))).toBeGreaterThan(Date.now() / 1000 + 1800);
    const id = sent.get('client_reference_id').slice(6);
    expect(sent.get('success_url')).toBe(`${ORIGIN}/enable/solstone-me/paid?p=${id}`);
    expect(await rowCount('sme_bindings')).toBe(0);
    expect(await rowCount('accounts')).toBe(0);
    expect((await paidPage(s, id, cookie)).state).toBe('confirming');

    s.stripe.pay(sessionId);
    expect((await webhook(s, sessionId, 'Buyer@Example.com')).status).toBe(200);

    const accountId = await accountFor(s, BUYER);
    expect(accountId).toBeTruthy();
    expect(await rowCount('accounts')).toBe(1);
    expect(await sme(accountId)).toMatchObject({ status: 'active', source: 'stripe', source_ref: 'sub_1' });
    const [binding] = await bindings(s);
    const row = await purchase(id);
    expect(binding).toMatchObject({ account_id: accountId, consent_acked_at: row.consent_acked_at });
    expect(binding.consent_disclosure_version).toContain('-pay-guest@');
    expect(row.outcome).toBe('attached');
    expect(await rows('SELECT account_id, guest FROM stripe_customers')).toEqual([{ account_id: accountId, guest: 1 }]);
    expect(await rows('SELECT account_id, subscription_ref FROM subscription_start_requests'))
      .toEqual([{ account_id: accountId, subscription_ref: 'sub_1' }]);
    expect(mailTo(s, BUYER).filter((message) => message.text.includes('without signing in'))).toHaveLength(1);

    const answer = await askOnce(s, page.nonce);
    expect(answer.status).toBe(200);
    expect(await answer.json()).toMatchObject({ service: 'sme', state: 'approved' });
    expect((await askOnce(s, page.nonce)).status).toBe(410);

    const mine = await paidPage(s, id, cookie);
    expect(mine.state).toBe('paid');
    expect(mine.html).toContain(BUYER);
    expect(mine.response.headers.get('Cache-Control')).toBe('no-store');
    expect(mine.response.headers.get('Referrer-Policy')).toBe('no-referrer');
    const theirs = await paidPage(s, id);
    expect(theirs.state).toBe('paid');
    expect(theirs.html).not.toContain(BUYER);

    // The address is one the emailed-code sign-in accepts: confirmed, and the sign-in's own.
    expect(await rows('SELECT is_primary, verified_at IS NOT NULL AS confirmed FROM account_emails WHERE account_id = ?', accountId))
      .toEqual([{ is_primary: 1, confirmed: 1 }]);
    installFakeSolstoneMeZone();
    expect((await mint(s)).status).toBe(200);
  });

  it('confirms once, with how to sign in, even when the invoice is heard of first', async () => {
    const s = await scene();
    const sessionId = sessionOf(await pay(s, await open(s)));
    const session = s.stripe.pay(sessionId);
    const raw = JSON.stringify({ type: 'invoice.paid', data: { object: { customer: session.customer, subscription: session.subscription } } });
    await send(s, '/stripe/webhook', {
      method: 'POST', headers: { 'Stripe-Signature': await signStripeWebhook(raw, s.env.STRIPE_WEBHOOK_SECRET) }, body: raw,
    });
    expect(s.env.EMAIL.sent).toHaveLength(0);
    await webhook(s, sessionId);
    expect(mailTo(s, BUYER).filter((message) => message.text.includes('without signing in'))).toHaveLength(1);
  });

  it('returns a second payment for the same turn-on', async () => {
    const s = await scene();
    const { sessionId, id } = await buy(s);
    s.stripe.sessions.set('cs_9', { id: 'cs_9' });
    const extra = s.stripe.pay('cs_9');
    const raw = JSON.stringify({
      type: 'checkout.session.completed',
      data: { object: { id: 'cs_9', client_reference_id: `guest:${id}`, customer: extra.customer, subscription: extra.subscription, customer_details: { email: BUYER } } },
    });
    await send(s, '/stripe/webhook', {
      method: 'POST', headers: { 'Stripe-Signature': await signStripeWebhook(raw, s.env.STRIPE_WEBHOOK_SECRET) }, body: raw,
    });
    expect(s.stripe.refunds).toEqual(['ch_sub_2']);
    expect(s.stripe.deleted).toEqual(['cus_2']);
    expect(s.stripe.subscriptions.get('sub_1').status).toBe('active');
    expect(await rows('SELECT stripe_customer_id FROM stripe_customers')).toEqual([{ stripe_customer_id: 'cus_1' }]);
    expect((await purchase(id)).checkout_session_ref).toBe(sessionId);
  });

  it('a second submit while the first is still opening asks Stripe for the same checkout', async () => {
    const s = await scene();
    const page = await open(s);
    const first = await pay(s, page);
    await workerEnv.DB.prepare('UPDATE guest_purchases SET checkout_session_ref = NULL').run();
    const second = await pay(s, page);
    expect(second.headers.get('Location')).toBe(first.headers.get('Location'));
    expect(s.stripe.creates).toHaveLength(1);
    expect(s.stripe.creates[0].get('consent_collection[terms_of_service]')).toBe('required');
  });

  it('a retry after Stripe failed still gets the cookie that can correct the address', async () => {
    const s = await scene();
    const page = await open(s);
    s.stripe.failCreates = 1;
    expect((await pay(s, page)).status).toBe(503);
    const retry = await pay(s, page);
    expect(retry.status).toBe(303);
    const sessionId = sessionOf(retry);
    s.stripe.pay(sessionId);
    await webhook(s, sessionId, 'wrnog@example.com');
    expect((await move(s, buyerCookie(retry), BUYER)).status).toBe(200);
    expect(await accountFor(s, BUYER)).toBeTruthy();
  });

  it('refunds when another sign-in took the journal between the tap and the payment', async () => {
    const s = await scene();
    const sessionId = sessionOf(await pay(s, await open(s)));
    const other = await seedAccount({ email: 'holder@example.com', testEnv: s.env });
    await workerEnv.DB.prepare(
      `INSERT INTO sme_bindings (account_id, instance_id, created_at, last_seen_at, consent_acked_at, consent_disclosure_version)
       VALUES (?, ?, 1, 1, 1, 'v@en-US')`,
    ).bind(other.accountId, s.home.instanceId).run();
    s.stripe.pay(sessionId);
    await webhook(s, sessionId);
    expect(s.stripe.refunds).toEqual(['ch_sub_1']);
    expect(await bindings(s)).toMatchObject([{ account_id: other.accountId }]);
    expect(await accountFor(s, BUYER)).toBeNull();
  });

  it('opens each subscription with the customer that holds it', async () => {
    const s = await scene();
    const account = await seedAccount({ email: BUYER, testEnv: s.env });
    await workerEnv.DB.prepare("INSERT INTO stripe_customers (account_id, stripe_customer_id, created_at) VALUES (?, 'cus_own', 1)")
      .bind(account.accountId).run();
    await buy(s);
    const found = await serviceStripeCustomer(s.env, { accountId: account.accountId, service: 'sme_hosted' });
    expect(found.customer.stripe_customer_id).toBe('cus_1');
  });

  it('a redelivery, or a second event about it, changes nothing and mails nothing more', async () => {
    const s = await scene();
    const { sessionId } = await buy(s);
    const sent = s.env.EMAIL.sent.length;
    await webhook(s, sessionId);
    await webhook(s, sessionId);
    expect(s.env.EMAIL.sent).toHaveLength(sent);
    expect(await rowCount('accounts')).toBe(1);
    expect(await rowCount('stripe_customers')).toBe(1);
    expect(s.stripe.refunds).toEqual([]);
  });

  it('lands on the sign-in that already confirmed the address, and a signed-in checkout never reuses its card', async () => {
    const s = await scene();
    const account = await seedAccount({ email: BUYER, testEnv: s.env });
    await workerEnv.DB.prepare("INSERT INTO stripe_customers (account_id, stripe_customer_id, created_at) VALUES (?, 'cus_own', 1)")
      .bind(account.accountId).run();
    await buy(s);
    expect(await rowCount('accounts')).toBe(1);
    expect(await rows('SELECT stripe_customer_id, guest FROM stripe_customers ORDER BY guest')).toEqual([
      { stripe_customer_id: 'cus_own', guest: 0 }, { stripe_customer_id: 'cus_1', guest: 1 },
    ]);
    expect(await sme(account.accountId)).toMatchObject({ status: 'active', source_ref: 'sub_1' });
  });

  it('refunds a sign-in that already has it, and puts nothing on that sign-in', async () => {
    const s = await scene();
    const account = await seedAccount({ email: BUYER, testEnv: s.env });
    await seedEntitlement({ accountId: account.accountId, service: 'sme_hosted', status: 'active', sourceRef: 'sub_old' });
    const { id, cookie, page } = await buy(s);
    expect(s.stripe.refunds).toEqual(['ch_sub_1']);
    expect(s.stripe.subscriptions.get('sub_1').status).toBe('canceled');
    expect(s.stripe.deleted).toEqual(['cus_1']);
    expect(await rowCount('stripe_customers')).toBe(0);
    expect(await rowCount('sme_bindings')).toBe(0);
    expect(await sme(account.accountId)).toMatchObject({ source_ref: 'sub_old' });
    expect(mailTo(s, BUYER)).toHaveLength(1);
    expect((await paidPage(s, id, cookie)).state).toBe('refunded');
    expect((await askOnce(s, page.nonce)).status).toBe(410);
  });

  it('refunds an approved scout the same way', async () => {
    const s = await scene();
    const account = await seedAccount({ email: BUYER, testEnv: s.env });
    await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
    await buy(s);
    expect(s.stripe.refunds).toEqual(['ch_sub_1']);
    expect(await rowCount('sme_bindings')).toBe(0);
  });

  it('gives a sign-in that only added the address, without confirming it, nothing', async () => {
    const s = await scene();
    const other = await seedAccount({ email: 'other@example.com', testEnv: s.env });
    await workerEnv.DB.prepare(
      `INSERT INTO account_emails (id, account_id, address_encrypted, address_lower_hash, is_primary, verified_at, created_at)
       VALUES ('pending', ?, 'x', ?, 0, NULL, 1)`,
    ).bind(other.accountId, await hashWithPepper(BUYER, s.env)).run();
    await buy(s);
    const accountId = await accountFor(s, BUYER);
    expect(accountId).not.toBe(other.accountId);
    expect(await sme(other.accountId)).toBeNull();
    expect(await sme(accountId)).toMatchObject({ status: 'active' });
  });

  it('a refund that fails is finished by the retry, once', async () => {
    const s = await scene();
    const account = await seedAccount({ email: BUYER, testEnv: s.env });
    await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
    const tapped = await pay(s, await open(s));
    const sessionId = sessionOf(tapped);
    s.stripe.pay(sessionId);
    s.stripe.failRefunds = 1;
    await expect(webhook(s, sessionId)).rejects.toThrow('stripe request failed');
    expect(s.stripe.refunds).toEqual([]);
    expect((await webhook(s, sessionId)).status).toBe(200);
    await webhook(s, sessionId);
    expect(s.stripe.refunds).toEqual(['ch_sub_1']);
    expect(mailTo(s, BUYER)).toHaveLength(1);
  });

  it('never claws back an attached purchase whose record has been swept', async () => {
    const s = await scene();
    const { sessionId, id } = await buy(s);
    const event = { ...s.stripe.sessions.get(sessionId) };
    const reference = `guest:${id}`;
    await workerEnv.DB.prepare('DELETE FROM guest_purchases').run();
    const raw = JSON.stringify({ type: 'checkout.session.completed', data: { object: { ...event, client_reference_id: reference } } });
    const response = await send(s, '/stripe/webhook', {
      method: 'POST', headers: { 'Stripe-Signature': await signStripeWebhook(raw, s.env.STRIPE_WEBHOOK_SECRET) }, body: raw,
    });
    expect(response.status).toBe(200);
    expect(s.stripe.refunds).toEqual([]);
    expect(s.stripe.deleted).toEqual([]);
    expect(s.stripe.subscriptions.get('sub_1').status).toBe('active');
  });

  it('refunds a payment it has no record of and that never reached a sign-in', async () => {
    const s = await scene();
    const tapped = await pay(s, await open(s));
    const sessionId = sessionOf(tapped);
    s.stripe.pay(sessionId);
    await workerEnv.DB.prepare('DELETE FROM guest_purchases').run();
    expect((await webhook(s, sessionId)).status).toBe(200);
    expect(s.stripe.refunds).toEqual(['ch_sub_1']);
    expect(s.stripe.deleted).toEqual(['cus_1']);
    expect(mailTo(s, 'support@solstone.app')).toHaveLength(1);
    expect(mailTo(s, 'support@solstone.app')[0].text).not.toContain(BUYER);
  });

  it('charges nothing for a journal that already has it', async () => {
    const s = await scene();
    await buy(s);
    const page = await open(s);
    expect(page.response.status).toBe(200);
    expect(page.pays).toBe(false);
    const before = s.stripe.calls.length;
    const allowed = await post(s, '/enable/solstone-me/confirm', { ...page.fields, action: 'allow' });
    expect(allowed.status).toBe(200);
    expect(await allowed.text()).toContain('data-enable-state="done"');
    expect(s.stripe.calls.length).toBe(before);
    expect(await (await askOnce(s, page.nonce)).json()).toMatchObject({ state: 'approved' });
    expect(await rowCount('accounts')).toBe(1);
  });

  it('a second tap, and Back from Stripe, reach the same checkout', async () => {
    const s = await scene();
    const page = await open(s);
    const first = await pay(s, page);
    const second = await pay(s, page);
    expect(second.headers.get('Location')).toBe(first.headers.get('Location'));
    expect(second.headers.get('Set-Cookie')).toBeNull();
    expect(s.stripe.creates).toHaveLength(1);
    expect(await rowCount('guest_purchases')).toBe(1);
  });

  it('signing in after an unpaid tap closes that checkout and carries on', async () => {
    const s = await scene();
    const page = await open(s);
    const tapped = await pay(s, page);
    const account = await seedAccount({ email: BUYER, testEnv: s.env });
    const session = await seedSession(account.accountId, { testEnv: s.env });
    const signedIn = await open(s, { nonce: page.nonce, cookie: session.cookie });
    expect(signedIn.pays).toBe(true);
    const paying = await post(s, '/enable/solstone-me/confirm', {
      ...signedIn.fields, plan: 'annual', start_now: 'yes', action: 'pay',
    }, session.cookie);
    expect(paying.status).toBe(303);
    expect(s.stripe.sessions.get(sessionOf(tapped)).status).toBe('expired');
  });

  it('limits taps from one place', async () => {
    const s = await scene({ GUEST_CHECKOUT_LIMIT: { limit: async () => ({ success: false }) } });
    const tapped = await pay(s, await open(s));
    expect(tapped.status).toBe(503);
    expect(s.stripe.creates).toHaveLength(0);
    expect(await rowCount('guest_purchases')).toBe(0);
  });

  it('the switch going off leaves a checkout already open to settle', async () => {
    const s = await scene();
    const page = await open(s);
    const sessionId = sessionOf(await pay(s, page));
    s.env.GUEST_CHECKOUT = '';
    s.stripe.pay(sessionId);
    await webhook(s, sessionId);
    expect(await sme(await accountFor(s, BUYER))).toMatchObject({ status: 'active' });
    expect((await askOnce(s, page.nonce)).status).toBe(200);
  });

  describe('correcting a mistyped address', () => {
    const RIGHT = 'right@example.com';

    it('moves the purchase once, and drops the sign-in made for the wrong one', async () => {
      const s = await scene();
      const { id, cookie } = await buy(s, { email: 'wrnog@example.com' });
      const moved = await move(s, cookie, RIGHT);
      expect(moved.status).toBe(200);
      expect(await moved.text()).toContain(RIGHT);
      const accountId = await accountFor(s, RIGHT);
      expect(await accountFor(s, 'wrnog@example.com')).toBeNull();
      expect(await rowCount('accounts')).toBe(1);
      expect(await sme(accountId)).toMatchObject({ status: 'active', source_ref: 'sub_1' });
      expect(await bindings(s)).toMatchObject([{ account_id: accountId }]);
      expect(await rows('SELECT account_id FROM stripe_customers')).toEqual([{ account_id: accountId }]);
      expect(await rows('SELECT account_id FROM subscription_start_requests')).toEqual([{ account_id: accountId }]);
      expect(s.stripe.emails.get('cus_1')).toBe(RIGHT);
      expect(mailTo(s, RIGHT)).not.toHaveLength(0);
      expect((await purchase(id)).moves).toBe(1);

      const again = await move(s, cookie, 'third@example.com');
      expect(again.status).toBe(409);
      expect(await accountFor(s, 'third@example.com')).toBeNull();
    });

    it('is only for the browser that paid', async () => {
      const s = await scene();
      await buy(s);
      expect((await move(s, '__Host-sme_buy=guess', RIGHT)).status).toBe(403);
      expect((await move(s, '', RIGHT)).status).toBe(403);
      expect(await accountFor(s, RIGHT)).toBeNull();
    });

    it('refunds when the corrected address already has it, and takes everything off the first', async () => {
      const s = await scene();
      const account = await seedAccount({ email: RIGHT, testEnv: s.env });
      await seedEntitlement({ accountId: account.accountId, service: 'sme_hosted', status: 'active', sourceRef: 'sub_old' });
      const { cookie } = await buy(s, { email: 'wrnog@example.com' });
      const moved = await move(s, cookie, RIGHT);
      expect(moved.status).toBe(200);
      expect(s.stripe.refunds).toEqual(['ch_sub_1']);
      expect(await rowCount('sme_bindings')).toBe(0);
      expect(await rowCount('stripe_customers')).toBe(0);
      expect(await accountFor(s, 'wrnog@example.com')).toBeNull();
      expect(await sme(account.accountId)).toMatchObject({ source_ref: 'sub_old' });
    });

    it('moves to a sign-in that already confirmed the corrected address', async () => {
      const s = await scene();
      const account = await seedAccount({ email: RIGHT, testEnv: s.env });
      const { cookie } = await buy(s, { email: 'wrnog@example.com' });
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect(await rowCount('accounts')).toBe(1);
      expect(await sme(account.accountId)).toMatchObject({ status: 'active', source_ref: 'sub_1' });
      expect(await bindings(s)).toMatchObject([{ account_id: account.accountId }]);
      expect(await rows('SELECT account_id, guest FROM stripe_customers')).toEqual([{ account_id: account.accountId, guest: 1 }]);
    });

    it('a refund that fails after a correction is finished by the schedule, once', async () => {
      const s = await scene();
      const account = await seedAccount({ email: RIGHT, testEnv: s.env });
      await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      s.stripe.failRefunds = 1;
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect((await purchase(id)).outcome).toBe('refunding');
      expect(s.stripe.refunds).toEqual([]);
      await sweepGuestPurchases(s.env);
      await sweepGuestPurchases(s.env);
      expect(s.stripe.refunds).toEqual(['ch_sub_1']);
      expect((await purchase(id)).outcome).toBe('refunded');
      expect(await rowCount('stripe_customers')).toBe(0);
      expect(mailTo(s, RIGHT)).toHaveLength(1);
    });

    it('moves nothing when Stripe refuses the address, and another can be tried', async () => {
      const s = await scene();
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      s.stripe.refuseEmail = true;
      expect((await move(s, cookie, RIGHT)).status).toBe(400);
      expect(await purchase(id)).toMatchObject({ outcome: 'attached', moves: 0 });
      expect(await accountFor(s, RIGHT)).toBeNull();
      expect(await sme(await accountFor(s, 'wrnog@example.com'))).toMatchObject({ status: 'active' });
      s.stripe.refuseEmail = false;
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect(await sme(await accountFor(s, RIGHT))).toMatchObject({ status: 'active' });
    });

    it('returns the payment when the sign-in that holds it is being closed, and leaves that sign-in to its closure', async () => {
      const s = await scene();
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      await workerEnv.DB.prepare(
        `INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, frozen_at, cancellation_deadline_at,
           next_attempt_at, snapshot_encrypted, snapshot_digest, status_token_hash)
         VALUES ('op', ?, 'frozen', 1, 1, 9999999999999, 9999999999999, 'x', 'digest', 'status')`,
      ).bind(await accountFor(s, 'wrnog@example.com')).run();
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect(s.stripe.refunds).toEqual(['ch_sub_1']);
      expect(s.stripe.subscriptions.get('sub_1').status).toBe('canceled');
      expect((await purchase(id)).outcome).toBe('refunded');
      expect(await accountFor(s, RIGHT)).toBeNull();
      expect(await rowCount('stripe_customers')).toBe(0);
      // The sign-in being closed is left for its closure to remove, without the service: a closure can
      // be called off, and reconciliation stands aside while one is on.
      expect(await sme(await accountFor(s, 'wrnog@example.com'))).toMatchObject({ status: 'lapsed' });
      expect(mailTo(s, RIGHT)).toHaveLength(1);
    });

    it('a correction that fails partway is still made: its own request has it first, then the schedule', async () => {
      const s = await scene();
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      s.stripe.subReads = [false];
      const answer = await move(s, cookie, RIGHT);
      expect(answer.status).toBe(200);
      const page = await answer.text();
      expect(page).toContain(RIGHT);
      expect(page).toContain('email changed');
      expect(await purchase(id)).toMatchObject({ outcome: 'moving', moves: 0 });
      // Neither a second tap nor the schedule runs it while the first request may still be.
      expect((await move(s, cookie, 'other@example.com')).status).toBe(409);
      await sweepGuestPurchases(s.env);
      expect(await purchase(id)).toMatchObject({ outcome: 'moving', moves: 0 });
      await sweepGuestPurchases(s.env, { nowMs: later() });
      expect(await purchase(id)).toMatchObject({ outcome: 'attached', moves: 1 });
      expect(await sme(await accountFor(s, RIGHT))).toMatchObject({ status: 'active', source_ref: 'sub_1' });
      expect(await accountFor(s, 'other@example.com')).toBeNull();
    });

    it('a failure after the records move is finished by the schedule', async () => {
      const s = await scene();
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      s.stripe.subReads = [true, false];
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect(await purchase(id)).toMatchObject({ outcome: 'moving', moves: 1 });
      await sweepGuestPurchases(s.env, { nowMs: later() });
      expect((await purchase(id)).outcome).toBe('attached');
      expect(await sme(await accountFor(s, RIGHT))).toMatchObject({ status: 'active', source_ref: 'sub_1' });
      expect(await accountFor(s, 'wrnog@example.com')).toBeNull();
      expect(await bindings(s)).toHaveLength(1);
      expect(mailTo(s, RIGHT).filter((message) => message.text.includes('without signing in'))).toHaveLength(1);
    });

    it('keeps the journal its solstone.me address', async () => {
      const s = await scene();
      installFakeSolstoneMeZone();
      const { cookie } = await buy(s, { email: 'wrnog@example.com' });
      const before = (await (await mint(s)).json()).hostname;
      expect(before).toMatch(/\.solstone\.me$/);
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect((await (await mint(s)).json()).hostname).toBe(before);
      expect(await rows('SELECT account_id FROM mcp_bridge_bindings'))
        .toEqual([{ account_id: await accountFor(s, RIGHT) }]);
      expect(await rowCount('accounts')).toBe(1);
    });

    it('takes the address off a sign-in it leaves by refunding', async () => {
      const s = await scene();
      installFakeSolstoneMeZone();
      const account = await seedAccount({ email: RIGHT, testEnv: s.env });
      await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      expect((await mint(s)).status).toBe(200);
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect((await purchase(id)).outcome).toBe('refunded');
      expect(await rowCount('mcp_bridge_bindings')).toBe(0);
      expect(await accountFor(s, 'wrnog@example.com')).toBeNull();
    });

    it('finishes a correction to another confirmed address of the same sign-in', async () => {
      const s = await scene();
      const account = await seedAccount({ email: 'wrnog@example.com', testEnv: s.env });
      await seedAccountEmail({ accountId: account.accountId, address: RIGHT, verifiedAt: 1_000, testEnv: s.env });
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      const answer = await move(s, cookie, RIGHT);
      expect(answer.status).toBe(200);
      expect(await answer.text()).toContain('email changed');
      expect(await purchase(id)).toMatchObject({ outcome: 'attached', moves: 1, account_id: account.accountId });
      expect(await rowCount('accounts')).toBe(1);
      expect(await sme(account.accountId)).toMatchObject({ status: 'active', source_ref: 'sub_1' });
      expect(await bindings(s)).toHaveLength(1);
    });

    it('moves no record once a sign-in has begun closing, even after that was checked', async () => {
      const s = await scene();
      const target = await seedAccount({ email: RIGHT, testEnv: s.env });
      const { id } = await buy(s, { email: 'wrnog@example.com' });
      expect(await claimGuestMove(workerEnv.DB, {
        id, emailEncrypted: await encryptEmail(RIGHT, s.env), emailHash: await hashWithPepper(RIGHT, s.env), nowMs: Date.now(),
      })).toBe(true);
      await workerEnv.DB.prepare(
        `INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, frozen_at, cancellation_deadline_at,
           next_attempt_at, snapshot_encrypted, snapshot_digest, status_token_hash)
         VALUES ('op', ?, 'frozen', 1, 1, 9999999999999, 9999999999999, 'x', 'digest', 'status')`,
      ).bind(target.accountId).run();
      const before = await purchase(id);
      await moveGuestPurchaseRecords(workerEnv.DB, before, { toAccountId: target.accountId, nowMs: Date.now() });
      expect(await purchase(id)).toMatchObject({ outcome: 'moving', moves: 0, account_id: before.account_id });
      expect(await rows('SELECT account_id FROM stripe_customers')).toEqual([{ account_id: before.account_id }]);
      expect(await bindings(s)).toMatchObject([{ account_id: before.account_id }]);
      // The next run sees the closure and returns the payment.
      await sweepGuestPurchases(s.env, { nowMs: later() });
      expect((await purchase(id)).outcome).toBe('refunded');
      expect(s.stripe.refunds).toEqual(['ch_sub_1']);
    });

    it('a returned-payment email that fails to send is sent by the schedule', async () => {
      const s = await scene();
      const account = await seedAccount({ email: RIGHT, testEnv: s.env });
      await seedScoutApplication({ accountId: account.accountId, status: 'approved', approved_at: 1_000 });
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      const deliver = s.env.EMAIL.send;
      s.env.EMAIL.send = async () => { throw new Error('send failed'); };
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect(await purchase(id)).toMatchObject({ outcome: 'refunding', refund_mailed_at: null });
      s.env.EMAIL.send = deliver;
      await sweepGuestPurchases(s.env);
      await sweepGuestPurchases(s.env);
      expect((await purchase(id)).outcome).toBe('refunded');
      expect(s.stripe.refunds).toEqual(['ch_sub_1']);
      expect(mailTo(s, RIGHT)).toHaveLength(1);
    });

    it('refuses once a withdrawal or cancel is on record, even before Stripe has it', async () => {
      const s = await scene();
      const { cookie, id } = await buy(s);
      await workerEnv.DB.prepare(
        `INSERT INTO subscription_withdrawals (subscription_ref, account_id, service, purchased_at, submitted_at)
         VALUES ('sub_1', ?, 'sme_hosted', 1, 2)`,
      ).bind(await accountFor(s, BUYER)).run();
      expect((await move(s, cookie, RIGHT)).status).toBe(409);
      expect(await purchase(id)).toMatchObject({ outcome: 'attached', moves: 0 });
      expect(await accountFor(s, RIGHT)).toBeNull();
    });

    it('refuses once the subscription is ending', async () => {
      const s = await scene();
      const { cookie } = await buy(s);
      s.stripe.subscriptions.get('sub_1').cancel_at_period_end = true;
      expect((await move(s, cookie, RIGHT)).status).toBe(409);
      expect(await accountFor(s, RIGHT)).toBeNull();
    });

    it('a correction Stripe cannot take yet is made by the schedule', async () => {
      const s = await scene();
      const { cookie, id } = await buy(s, { email: 'wrnog@example.com' });
      const sub = s.stripe.subscriptions.get('sub_1');
      const fetchNow = globalThis.fetch;
      let fail = true;
      vi.stubGlobal('fetch', async (input, init) => {
        if (fail && String(input).includes('/v1/customers/') && init?.method === 'POST') return reply({ error: {} }, 500);
        return fetchNow(input, init);
      });
      expect((await move(s, cookie, RIGHT)).status).toBe(200);
      expect(await purchase(id)).toMatchObject({ outcome: 'moving', moves: 0 });
      fail = false;
      await sweepGuestPurchases(s.env, { nowMs: later() });
      expect((await purchase(id)).outcome).toBe('attached');
      expect(await sme(await accountFor(s, RIGHT))).toMatchObject({ status: 'active', source_ref: sub.id });
      expect(await rowCount('accounts')).toBe(1);
    });

    it('refuses an address that is not one', async () => {
      const s = await scene();
      const { cookie } = await buy(s);
      expect((await move(s, cookie, 'nope')).status).toBe(400);
    });
  });

  it('keeps no record past its time', async () => {
    const s = await scene();
    const bought = await buy(s);
    await pay(s, await open(s, { home: await journal() }));
    const stamp = (id, hoursAgo) => workerEnv.DB.prepare('UPDATE guest_purchases SET created_at = ? WHERE id = ?')
      .bind(Date.now() - hoursAgo * HOUR_MS, id).run();
    const [unpaid] = await rows("SELECT id FROM guest_purchases WHERE outcome = ''");
    await stamp(unpaid.id, 24);
    await stamp(bought.id, 24);
    await sweepGuestPurchases(s.env);
    expect((await rows('SELECT id FROM guest_purchases')).map((row) => row.id)).toEqual([bought.id]);
    await stamp(bought.id, 48);
    await sweepGuestPurchases(s.env);
    expect(await rowCount('guest_purchases')).toBe(0);
    expect(mailTo(s, 'support@solstone.app')).toHaveLength(0);
    expect(await rowCount('stripe_customers')).toBe(1);
  });

  it('holds the typed address only encrypted', async () => {
    const s = await scene();
    const { id } = await buy(s);
    const row = await purchase(id);
    expect(JSON.stringify(row)).not.toContain(BUYER);
    expect(await decryptEmail(row.email_encrypted, s.env)).toBe(BUYER);
  });
});
