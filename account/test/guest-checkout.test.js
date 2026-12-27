import './contract-words.js';
import { env as workerEnv } from 'cloudflare:test';
import { exportJWK, generateKeyPair } from 'jose';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { decryptEmail, encryptEmail, hashWithPepper } from '../src/crypto.js';
import { claimGuestMove, moveGuestPurchaseRecords } from '../src/db.js';
import { CHECKOUT_LOCALES } from '../../i18n/generated/terms-locales.mjs';
import { STRIPE_LOCALES } from '../../i18n/contracts.mjs';
import { t } from '../../i18n/account.mjs';
import { esc } from '../src/html.js';
import { sweepGuestPurchases } from '../src/guest-checkout.js';
import { serviceStripeCustomer } from '../src/stripe-customers.js';
import { installFakeSolstoneMeZone } from './fake-solstone-me-zone.js';
import {
  TEST_CSRF,
  resetDb,
  rowCount,
  seedAccount,
  seedAccountEmail,
  seedEntitlement,
  seedScoutApplication,
  seedSession,
  signStripeWebhook,
} from './helpers.js';
import {
  accountFor,
  askOnce,
  buy,
  BUYER,
  buyerCookie,
  HOUR_MS,
  journal,
  later,
  move,
  open,
  ORIGIN,
  paidPage,
  pay,
  post,
  purchase,
  rows,
  scene,
  send,
  sessionOf,
  webhook,
} from './guest-scene.js';
import { mintHomeReachAssertion } from './reach-helper.js';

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

  it('keeps the winning correction cookie when simultaneous English checkouts quote different buttons', async () => {
    const s = await scene();
    const page = await open(s);
    const real = globalThis.fetch;
    const opening = Promise.withResolvers();
    const both = Promise.withResolvers();
    const finish = Promise.withResolvers();
    let creates = 0;
    vi.stubGlobal('fetch', async (url, init) => {
      if (String(url).endsWith('/checkout/sessions')) {
        if (++creates === 1) {
          opening.resolve();
          await both.promise;
        } else {
          both.resolve();
          await finish.promise;
        }
      }
      return real(url, init);
    });
    const first = pay(s, page);
    await opening.promise;
    const second = pay(s, page, {}, '/enable/solstone-me/confirm?lang=hi');
    await both.promise;
    const winner = await first;
    finish.resolve();
    expect((await second).status).toBe(503);
    expect(s.stripe.creates.map((form) => form.get('locale'))).toEqual(['en', 'en']);
    expect(s.stripe.creates[1].get('custom_text[submit][message]')).toContain('TEST-CANCEL');
    const sessionId = sessionOf(winner);
    s.stripe.pay(sessionId);
    await webhook(s, sessionId, 'wrnog@example.com');
    expect((await move(s, buyerCookie(winner), BUYER)).status).toBe(200);
    expect(await accountFor(s, BUYER)).toBeTruthy();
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

  it.each(['locale', 'disclosure'])('replaces a checkout with a different %s on the same plan', async (field) => {
    const s = await scene();
    const page = await open(s);
    const first = await pay(s, page);
    const session = s.stripe.sessions.get(sessionOf(first));
    if (field === 'locale') session.locale = 'fr';
    else session.custom_text.submit.message = 'old label';
    const second = await pay(s, page);
    expect(session.status).toBe('expired');
    expect(sessionOf(second)).not.toBe(sessionOf(first));
    expect(s.stripe.creates).toHaveLength(2);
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

  it.each([false, true])('sign-in waits for an ambiguous guest checkout, existing consent: %s', async (repeat) => {
    const s = await scene();
    const page = await open(s);
    const guest = sessionOf(await pay(s, page));
    const { accountId } = await seedAccount({ email: 'second@example.com', testEnv: s.env });
    const { cookie } = await seedSession(accountId, { testEnv: s.env });
    const signed = await open(s, { nonce: page.nonce, cookie });
    const confirm = () => post(s, '/enable/solstone-me/confirm', {
      ...signed.fields, plan: 'annual', start_now: 'yes', action: 'pay',
    }, cookie);
    if (repeat) {
      // Recreate a previously stored consent where signed-in creation failed
      // and the guest checkout is still payable.
      s.stripe.failCreates = 2;
      expect((await confirm()).headers.get('Location')).toContain('checkout=error');
      s.stripe.sessions.get(guest).status = 'open';
    }
    const real = globalThis.fetch;
    let attempts = 0;
    let blocked = true;
    vi.stubGlobal('fetch', async (url, init) => {
      if (String(url).endsWith('/checkout/sessions')) attempts++;
      if (blocked && String(url).endsWith('/expire')) return new Response('{}', { status: 500 });
      return real(url, init);
    });
    const openIds = () => [...s.stripe.sessions.values()].filter(x => x.status === 'open').map(x => x.id);
    for (let tap = 0; tap < 2; tap++) {
      const response = await confirm();
      expect(openIds()).toEqual([guest]);
      expect(response.status).toBe(503);
      expect(attempts).toBe(0);
      expect(await rowCount('service_handoffs')).toBe(Number(repeat));
      expect(await bindings(s)).toHaveLength(Number(repeat));
    }
    blocked = false;
    const next = sessionOf(await confirm());
    expect(next).not.toBe(guest);
    expect(openIds()).toEqual([next]);
    // Stripe may replay the failed create for the old key before a fresh one succeeds.
    expect(attempts).toBeGreaterThan(0);
    expect(await rowCount('service_handoffs')).toBe(1);
  });

  it('does not block an already covered sign-in on an unpaid guest checkout', async () => {
    const s = await scene();
    await pay(s, await open(s));
    const { accountId } = await seedAccount({ testEnv: s.env });
    await seedEntitlement({ accountId, service: 'sme_hosted' });
    const { cookie } = await seedSession(accountId, { testEnv: s.env });
    const signed = await open(s, { cookie });
    expect(signed.pays).toBe(false);
    vi.stubGlobal('fetch', async () => new Response('{}', { status: 500 }));
    const result = await post(s, '/enable/solstone-me/confirm', { ...signed.fields, action: 'allow' }, cookie);
    expect(result.status).toBe(200);
    expect(await bindings(s)).toHaveLength(1);
    expect(await rowCount('service_handoffs')).toBe(1);
  });

  it('a guest payment during expiry wins over a signed-in payment', async () => {
    const s = await scene();
    const guest = sessionOf(await pay(s, await open(s)));
    const { accountId } = await seedAccount({ testEnv: s.env });
    const { cookie } = await seedSession(accountId, { testEnv: s.env });
    const signed = await open(s, { cookie });
    const real = globalThis.fetch;
    vi.stubGlobal('fetch', async (url, init) => {
      if (String(url).endsWith('/expire')) s.stripe.pay(guest);
      return real(url, init);
    });
    const response = await post(s, '/enable/solstone-me/confirm', {
      ...signed.fields, plan: 'annual', start_now: 'yes', action: 'pay',
    }, cookie);
    const [purchase] = await rows('SELECT id FROM guest_purchases');
    expect(response.headers.get('Location')).toBe(`/enable/solstone-me/paid?p=${purchase.id}`);
    expect(s.stripe.creates).toHaveLength(1);
    expect(await bindings(s)).toEqual([]);
    expect(await rowCount('service_handoffs')).toBe(0);
  });

  it('times out on a busy key without switching purchases and retries it on the next tap', async () => {
    const s = await scene();
    const page = await open(s);
    const real = globalThis.fetch;
    const keys = [];
    vi.stubGlobal('fetch', async (url, init) => {
      if (String(url).endsWith('/checkout/sessions')) {
        keys.push(init.headers['Idempotency-Key']);
        if (keys.length <= 9) return new Response('{}', { status: 409 });
      }
      return real(url, init);
    });
    const delay = globalThis.setTimeout;
    vi.spyOn(globalThis, 'setTimeout').mockImplementation((fn, ms, ...args) => delay(fn, ms === 400 ? 0 : ms, ...args));
    expect((await pay(s, page)).status).toBe(503);
    expect(keys).toHaveLength(9);
    expect((await pay(s, page)).status).toBe(303);
    expect(keys[0]).toBeTruthy();
    expect(new Set(keys).size).toBe(1);
    expect(s.stripe.creates).toHaveLength(1);
  });

  describe.each([
    ['sme', 'solstone-me'], ['spb', 'backup'], ['spp', 'confidential-processing'],
  ])('%s guest receipt', (tag, slug) => {
    const db = (sql, ...args) => workerEnv.DB.prepare(sql).bind(...args).run();
    const fix = 'id="purchase-email"';
    const service = tag === 'sme' ? 'solstone.me'
      : t(tag === 'spb' ? 'account.services.encryptedbackup' : 'account.services.confidentialprocessing');
    const setup = esc(tag === 'sme' ? t('account.pay.finishessolstoneme') : t('account.pay.finishes', { service }));
    const followUp = esc(tag === 'sme' ? t('account.pay.stilloffsolstonemeguest') : t('account.pay.stilloffguest', { service }));
    const late = esc(t('account.pay.stoppedwaitingguest', { service }));
    const neutral = (html) => {
      for (const offer of [fix, setup, followUp, late]) expect(html).not.toContain(offer);
    };

    it('withdrawal removes setup and correction without changing the page another browser sees', async () => {
      const s = await scene({}, tag);
      const { id, cookie, page } = await buy(s);
      const other = await buy(s, { home: await journal(), email: 'another@example.com' });
      const mine = () => paidPage(s, id, cookie);
      const before = await mine();
      expect(before.html).toContain(fix);
      expect(before.html).toContain(setup);
      expect(before.html).toContain(followUp);
      const anonymous = await paidPage(s, id);
      expect(anonymous.html).not.toContain(BUYER);
      expect(anonymous.html).toContain('href="solstone://journal"');
      expect(anonymous.html).toContain('href="/?next=');
      expect((await paidPage(s, id, other.cookie)).html).toBe(anonymous.html);
      expect((await askOnce(s, page.nonce)).status).toBe(200);

      const { account_id: accountId } = await purchase(id);
      const session = await seedSession(accountId, { testEnv: s.env });
      const path = `/billing/withdraw/${slug}`;
      const form = await (await send(s, path, { headers: { Cookie: session.cookie } })).text();
      const statement = form.match(/name="statement" value="([^"]+)"/)[1];
      expect((await post(s, path, { csrf: TEST_CSRF, statement }, session.cookie)).status).toBe(303);
      expect(s.stripe.refunds).toEqual(['ch_sub_1']);
      const after = await mine();
      expect(after.state).toBe('paid');
      neutral(after.html);
      expect(after.html).toContain(BUYER);
      expect((await move(s, cookie, 'correct@example.com')).status).toBe(409);
      expect((await mine()).html).toBe(after.html);
      expect((await paidPage(s, id)).html).toBe(anonymous.html);
      expect((await paidPage(s, id, other.cookie)).html).toBe(anonymous.html);
      neutral(anonymous.html);
      expect((await paidPage(s, other.id, other.cookie)).html).toContain(fix);
      expect((await askOnce(s, page.nonce)).status).toBe(410);
      expect((await purchase(id)).account_id).toBe(accountId);
    });

    it('keeps setup only until a scheduled end, and a replacement never revives the old receipt', async () => {
      const s = await scene({}, tag);
      const { id, cookie } = await buy(s);
      const { account_id: accountId, subscription_ref: ref } = await purchase(id);
      const mine = () => paidPage(s, id, cookie);
      const ends = Math.floor(Date.now() / 1000) + 3600;
      await db(`INSERT INTO subscription_cancellations
        (subscription_ref, issued_at, account_id, service, cause, ends_today, ends_at, at_period_end, submitted_at)
        VALUES (?, 1, ?, ?, 0, 0, ?, 1, 2)`, ref, accountId, tag + '_hosted', ends);
      const ending = await mine();
      expect(ending.html).not.toContain(fix);
      expect(ending.html).toContain(setup);
      expect((await move(s, cookie, 'new@example.com')).status).toBe(409);
      vi.useFakeTimers({ toFake: ['Date'], now: ends * 1000 - 1 });
      expect((await mine()).html).toContain(late);
      const other = await paidPage(s, id);
      vi.setSystemTime(ends * 1000);
      const ended = await mine();
      expect(ended.state).toBe('paid');
      neutral(ended.html);
      neutral(other.html);
      expect((await paidPage(s, id)).html).toBe(other.html);
      await db('DELETE FROM subscription_cancellations WHERE subscription_ref = ?', ref);
      await seedEntitlement({ accountId, service: tag + '_hosted', sourceRef: 'sub_replacement' });
      expect((await mine()).html).toBe(ended.html);
    });
  });

  it('respects a pending withdrawal and a cancellation mirrored before the receipt is reopened', async () => {
    const s = await scene();
    const { id, cookie } = await buy(s);
    const { account_id: accountId, subscription_ref: sourceRef } = await purchase(id);
    const current = { accountId, service: 'sme_hosted', sourceRef };
    const ends = Math.floor(Date.now() / 1000) + 100;
    await seedEntitlement({ ...current, cancelAtPeriodEnd: true, currentPeriodEnd: ends });
    const ending = await paidPage(s, id, cookie);
    expect(ending.html).not.toContain('id="purchase-email"');
    expect(ending.html).toContain(esc(t('account.pay.finishessolstoneme')));
    vi.useFakeTimers({ toFake: ['Date'], now: ends * 1000 });
    const ended = await paidPage(s, id, cookie);
    expect(ended.html).not.toContain(esc(t('account.pay.finishessolstoneme')));
    await seedEntitlement(current);
    expect((await paidPage(s, id, cookie)).html).toContain('id="purchase-email"');
    await workerEnv.DB.prepare(`INSERT INTO subscription_withdrawals
      (subscription_ref, account_id, service, purchased_at, submitted_at)
      VALUES (?, ?, 'sme_hosted', 1, 2)`).bind(sourceRef, accountId).run();
    expect((await paidPage(s, id, cookie)).html).toBe(ended.html);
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

  it.each([
    ['sme', '/services/solstone-me'], ['spp', '/confidential-processing'], ['spb', '/services/backup'],
  ])('carries a %s receipt through sign-in without selling again under a different address', async (tag, path) => {
    const s = await scene({}, tag);
    const { id, cookie } = await buy(s);
    const receipt = await paidPage(s, id, cookie);
    const link = receipt.html.match(/href="(\/\?next=[^"]+)"/)[1].replaceAll('&amp;', '&');
    const prompt = await send(s, link);
    expect(await prompt.text()).toContain('action="/signin/start"');
    const owner = await accountFor(s, BUYER);
    const other = await seedAccount({ testEnv: s.env, email: 'someoneelse@example.com' });
    for (const accountId of [owner, other.accountId]) {
      const session = await seedSession(accountId, { testEnv: s.env });
      const headers = { Cookie: session.cookie };
      const resume = await send(s, link, { headers });
      expect(resume.headers.get('Location')).toBe(path + '?receipt=1');
      const service = await send(s, path + '?receipt=1', { headers });
      if (accountId === owner) expect(service.status).toBe(200);
      else expect(service.headers.get('Location')).toBe('/billing?billing=return');
    }
    expect(s.stripe.creates).toHaveLength(1);
  });

  describe('correcting a mistyped address', () => {
    const RIGHT = 'right@example.com';

    it('moves the purchase once, and drops the sign-in made for the wrong one', async () => {
      const s = await scene();
      const { id, cookie } = await buy(s, { email: 'wrnog@example.com' });
      const moved = await move(s, cookie, RIGHT);
      expect(moved.status).toBe(200);
      const corrected = await moved.text();
      expect(corrected).toContain(RIGHT);
      const accountId = await accountFor(s, RIGHT);
      const link = corrected.match(/href="(\/\?next=[^"]+)"/)[1].replaceAll('&amp;', '&');
      const session = await seedSession(accountId, { testEnv: s.env });
      const resumed = await send(s, link, { headers: { Cookie: session.cookie } });
      expect(resumed.headers.get('Location')).toBe('/services/solstone-me?receipt=1');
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
      expect((await move(s, cookie, RIGHT)).headers.get('Location')).toBe(`/enable/solstone-me/paid?p=${id}`);
      expect(await purchase(id)).toMatchObject({ outcome: 'moving', moves: 0 });
      // It isn't made yet, so the page doesn't say it is.
      const { html } = await paidPage(s, id, cookie);
      expect(html).toContain('check this page again');
      expect(html).not.toContain(RIGHT);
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
      expect((await move(s, cookie, RIGHT)).status).toBe(303);
      expect(await purchase(id)).toMatchObject({ outcome: 'moving', moves: 1 });
      const { html } = await paidPage(s, id, cookie);
      expect(html).toContain('email changed');
      expect(html).toContain(RIGHT);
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
      const locale = CHECKOUT_LOCALES[0];
      if (locale) s.stripe.sessions.get('cs_1').locale = STRIPE_LOCALES[locale];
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
      if (locale) expect(mailTo(s, RIGHT)[0].html).toContain('<html lang="' + locale + '">');
    });

    it('a slower delivery after the refund leaves nothing on, and keeps a binding made since', async () => {
      const s = await scene();
      const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
      const { id, sessionId } = await buy(s);
      await workerEnv.DB.prepare("UPDATE guest_purchases SET outcome = 'refunded', refunded_at = 1, refund_mailed_at = 1 WHERE id = ?").bind(id).run();
      const before = await bindings(s);
      expect(before).toHaveLength(1);
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect(await rows("SELECT status FROM entitlements WHERE account_id = ? AND service = 'sme_hosted'", accountId)).toEqual([{ status: 'lapsed' }]);
      expect(await rows('SELECT * FROM stripe_customers')).toEqual([]);
      expect(await bindings(s)).toEqual(before);
    });

    it('the end of an older subscription leaves the one on record', async () => {
      const s = await scene();
      const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
      await buy(s);
      await workerEnv.DB.prepare("UPDATE entitlements SET source_ref = 'sub_newer' WHERE account_id = ?").bind(accountId).run();
      const raw = JSON.stringify({ type: 'customer.subscription.deleted', data: { object: { ...s.stripe.subscriptions.get('sub_1'), status: 'canceled' } } });
      expect((await send(s, '/stripe/webhook', {
        method: 'POST', headers: { 'Stripe-Signature': await signStripeWebhook(raw, s.env.STRIPE_WEBHOOK_SECRET) }, body: raw,
      })).status).toBe(200);
      expect(await rows('SELECT status, source_ref FROM entitlements WHERE account_id = ?', accountId)).toEqual([{ status: 'active', source_ref: 'sub_newer' }]);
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
        if (fail && String(input).includes('/v1/customers/') && init?.method === 'POST') return new Response('{}', { status: 500 });
        return fetchNow(input, init);
      });
      expect((await move(s, cookie, RIGHT)).status).toBe(303);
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
