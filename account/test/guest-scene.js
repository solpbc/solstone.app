import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { expect } from 'vitest';
import contract from '../protocol/service-enable-proof.json';
import { hashWithPepper } from '../src/crypto.js';
import worker from '../src/index.js';
import { TEST_CSRF, installStripeFetchMock, makeTestEnv, signStripeWebhook } from './helpers.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';

// A buyer with no session, their journal, and a Stripe that remembers.

export const ORIGIN = 'https://services.solstone.app';
export const DAY = 86400;
export const HOUR_MS = 60 * 60 * 1000;
export const BUYER = 'buyer@example.com';
// Past the time a correction belongs to the request that claimed it.
export const later = () => Date.now() + 6 * 60 * 1000;
export const ON = {
  STRIPE_TERMS_ASSENT: 'required',
  WITHDRAWAL_DOOR: 'on',
  SUBSCRIPTION_RULES: 'on',
  SERVICE_ENABLE_PROOF_REQUIRED: 'true',
  ONE_PAGE_CHECKOUT: 'sme spp spb',
  GUEST_CHECKOUT: 'sme spp spb',
  STRIPE_PRICE_SPP_ANNUAL: 'price_spp_annual_test',
  STRIPE_PRICE_SPP_MONTHLY: 'price_spp_monthly_test',
  SPP_PLAN_TERMS: 'account.checkout.yourplancoversonejournalandevery',
  SOLSTONE_ME_ZONE_ID: 'test-solstone-me-zone-id',
  SOLSTONE_ME_DNS_API_TOKEN: 'test-solstone-me-dns-token',
};

let nonceSeed = 0;
export const nextNonce = () => `${'ABCDEFGHJKMNPQRSTVWXYZ'[nonceSeed++ % 22]}`.repeat(52);

export async function journal() {
  return generateReachKeyPair();
}

// What differs by service from outside: the turn-on's path, the poll's, and the box to tick.
const TURN_ON = {
  sme: { enable: '/enable/solstone-me', handoff: '/handoff/solstone-me', fields: {} },
  spp: { enable: '/enable/spp', handoff: '/handoff/spp', fields: { data_ack: 'yes' } },
  spb: { enable: '/enable/backup', handoff: '/handoff/backup', fields: {} },
};

export async function scene(overrides = {}, tag = 'sme') {
  const env = makeTestEnv({ ...ON, ...overrides });
  return { env, tag, home: await journal(), stripe: stripe() };
}

// The same portal, Stripe and journal, turning on another service.
export const turningOn = (s, tag) => ({ ...s, tag });

const reply = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

const PRICES = {
  price_spp_annual_test: [9600, 'year'], price_spp_monthly_test: [999, 'month'],
  price_spb_annual_test: [4800, 'year'], price_spb_monthly_test: [499, 'month'],
};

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
      if (method === 'GET' && path === '/v1/checkout/sessions' && url.searchParams.has('subscription')) {
        return reply({ data: [...sessions.values()].filter((row) => row.subscription === url.searchParams.get('subscription')) });
      }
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
        sessions.set(id, { id, url: `https://checkout.stripe.test/${id}`, status: 'open', locale: body.get('locale'),
          custom_text: {
            submit: { message: body.get('custom_text[submit][message]') },
            after_submit: { message: body.get('custom_text[after_submit][message]') },
          },
          subscription: null, customer: null });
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
    const sold = state.creates[Number(id.slice(3)) - 1];
    const [unit_amount, interval] = PRICES[sold?.get('line_items[0][price]')] ?? [500, 'year'];
    state.subscriptions.set(session.subscription, {
      id: session.subscription, object: 'subscription', status: 'active', customer: session.customer, metadata: { service: sold?.get('subscription_data[metadata][service]') ?? 'sme' },
      created: now, start_date: now, current_period_end: now + 365 * DAY, cancel_at_period_end: false, cancel_at: null,
      items: { data: [{ quantity: 1, price: { unit_amount, currency: 'usd', recurring: { interval } } }] },
    });
    return session;
  };
  return state;
}

export async function proofFor(s, nonce, home = s.home, iat = Math.floor(Date.now() / 1000)) {
  return {
    assertion: await mintHomeReachAssertion({
      instanceId: home.instanceId, privateKey: home.privateKey,
      claims: { scope: contract.scope, service: s.tag, nonce, iat, exp: iat + contract.lifetime_seconds },
    }),
    ca_pubkey: home.publicKeyPem,
  };
}

const unescape = (text) => text.replaceAll('&quot;', '"').replaceAll('&#39;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');

export async function send(s, path, init = {}) {
  const ctx = createExecutionContext();
  const response = await worker.fetch(new Request(`${ORIGIN}${path}`, init), s.env, ctx);
  await waitOnExecutionContext(ctx);
  return response;
}

export async function open(s, { nonce = nextNonce(), proof, home = s.home, cookie = '' } = {}) {
  const query = new URLSearchParams({ nonce, instance: home.instanceId, ...(proof ?? await proofFor(s, nonce, home)) });
  const response = await send(s, `${TURN_ON[s.tag].enable}?${query}`, { headers: cookie ? { Cookie: cookie } : {} });
  const html = await response.text();
  const fields = {};
  for (const [tag] of html.matchAll(/<input type="hidden"[^>]*>/g)) {
    fields[tag.match(/name="([^"]*)"/)[1]] = unescape(tag.match(/value="([^"]*)"/)?.[1] ?? '');
  }
  return { response, html, nonce, fields, pays: html.includes('data-turn-on-payment') };
}

export const post = (s, path, fields, cookie = '') => send(s, path, {
  method: 'POST',
  headers: { Origin: ORIGIN, 'Content-Type': 'application/x-www-form-urlencoded', ...(cookie ? { Cookie: cookie } : {}) },
  body: new URLSearchParams(fields),
});

export const pay = (s, page, fields = {}, path = `${TURN_ON[s.tag].enable}/confirm`) => post(s, path, {
  ...page.fields, ...TURN_ON[s.tag].fields, plan: 'annual', start_now: 'yes', action: 'pay', ...fields,
});

export const buyerCookie = (response) => (response.headers.get('Set-Cookie') || '').split(';')[0];
export const sessionOf = (response) => new URL(response.headers.get('Location')).pathname.slice(1);

export async function webhook(s, sessionId, email = BUYER, type = 'checkout.session.completed') {
  const session = s.stripe.sessions.get(sessionId);
  const reference = s.stripe.creates[Number(sessionId.slice(3)) - 1].get('client_reference_id');
  const raw = JSON.stringify({
    type,
    data: { object: {
      id: sessionId, locale: session.locale, client_reference_id: reference, customer: session.customer, subscription: session.subscription,
      customer_details: { email },
    } },
  });
  return send(s, '/stripe/webhook', {
    method: 'POST', headers: { 'Stripe-Signature': await signStripeWebhook(raw, s.env.STRIPE_WEBHOOK_SECRET) }, body: raw,
  });
}

// Tap pay, pay at Stripe, and let Stripe tell us.
export async function buy(s, { email = BUYER, home = s.home, plan = 'annual' } = {}) {
  const page = await open(s, { home });
  const tapped = await pay(s, page, { plan });
  expect(tapped.status).toBe(303);
  const sessionId = sessionOf(tapped);
  const cookie = buyerCookie(tapped);
  s.stripe.pay(sessionId);
  expect((await webhook(s, sessionId, email)).status).toBe(200);
  const id = s.stripe.creates[Number(sessionId.slice(3)) - 1].get('client_reference_id').slice('guest:'.length);
  return { page, sessionId, cookie, id };
}

export const askOnce = (s, nonce) => send(s, `${TURN_ON[s.tag].handoff}?nonce=${nonce}`);

export async function paidPage(s, id, cookie = '') {
  const response = await send(s, `${TURN_ON[s.tag].enable}/paid?p=${id}`, { headers: cookie ? { Cookie: cookie } : {} });
  const html = await response.text();
  return { response, html, state: html.match(/data-paid-return="([^"]+)"/)?.[1] ?? '' };
}

// Sent the way the page's own form sends it.
export async function correct(s, bought, email) {
  const page = await paidPage(s, bought.id, bought.cookie);
  const action = page.html.match(/<form method="post" action="([^"]+)"/)?.[1];
  if (!action) throw new Error('the page offers no correction');
  const response = await post(s, action, { csrf: TEST_CSRF, email }, bought.cookie);
  const html = await response.text();
  return { response, html, state: html.match(/data-paid-return="([^"]+)"/)?.[1] ?? '' };
}

export const move = (s, cookie, email) => post(s, `${TURN_ON[s.tag].enable}/email`, { csrf: TEST_CSRF, email }, cookie);

export const purchase = (id) => workerEnv.DB.prepare('SELECT * FROM guest_purchases WHERE id = ?').bind(id).first();
export const accountFor = async (s, email) => (await workerEnv.DB
  .prepare('SELECT account_id FROM account_emails WHERE address_lower_hash = ?')
  .bind(await hashWithPepper(email, s.env)).first())?.account_id ?? null;
export const rows = async (sql, ...values) => (await workerEnv.DB.prepare(sql).bind(...values).all()).results;
