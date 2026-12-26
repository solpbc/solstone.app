import { createExecutionContext, env as workerEnv } from 'cloudflare:test';
import { exportJWK, generateKeyPair } from 'jose';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import contract from '../protocol/service-enable-proof.json';
import { decryptEmail, hashServiceHandoffNonce } from '../src/crypto.js';
import worker from '../src/index.js';
import { runSpbLapseSweep } from '../src/spb-sweep.js';
import {
  TEST_CSRF,
  installStripeFetchMock,
  makeTestEnv,
  resetDb,
  rowCount,
  seedAccount,
  seedEntitlement,
  seedScoutApplication,
  seedSession,
  seedSpbBinding,
  signStripeWebhook,
} from './helpers.js';
import { installFakeSolstoneMeZone } from './fake-solstone-me-zone.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';

const ORIGIN = 'https://services.solstone.app';
const DAY = 86400;
const OTHER_JOURNAL = '22222222-2222-2222-2222-222222222222';
const SERVICES = {
  sme: { enable: '/enable/solstone-me', page: '/services/solstone-me', hosted: 'sme_hosted', table: 'sme_bindings', plan: 'annual' },
  spp: { enable: '/enable/spp', page: '/confidential-processing', hosted: 'spp_hosted', table: 'spp_bindings', plan: 'monthly' },
  spb: { enable: '/enable/backup', page: '/services/backup', hosted: 'spb_hosted', table: 'spb_bindings', plan: 'monthly' },
};
const EACH = Object.keys(SERVICES);
const ON = {
  STRIPE_PRICE_SPP_ANNUAL: 'price_spp_annual_test',
  STRIPE_PRICE_SPP_MONTHLY: 'price_spp_monthly_test',
  SPP_PLAN_TERMS: 'account.checkout.yourplancoversonejournalandevery',
  STRIPE_TERMS_ASSENT: 'required',
  WITHDRAWAL_DOOR: 'on',
  SUBSCRIPTION_RULES: 'on',
  SERVICE_ENABLE_PROOF_REQUIRED: 'true',
  ONE_PAGE_CHECKOUT: 'sme spp spb',
};

let nonceSeed = 0;
const nextNonce = () => `${'ABCDEFGHJKMNPQRSTVWXYZ'[nonceSeed++ % 22]}`.repeat(52);

// One owner with one journal, and a Stripe that keeps sessions, replays idempotency keys the way
// Stripe does, and tells us about a payment only when the test says so.
async function scene({ tag, env: overrides = {}, email = 'owner@example.com' } = {}) {
  const env = makeTestEnv({ ...ON, ...overrides });
  const account = await seedAccount({ email, testEnv: env });
  const session = await seedSession(account.accountId, { testEnv: env });
  return { tag, env, accountId: account.accountId, cookie: session.cookie, home: await generateReachKeyPair(), ...SERVICES[tag] };
}

function stripe({ onCreate = null, down = () => false } = {}) {
  const sessions = new Map();
  const keys = new Map();
  const state = { sessions, creates: 0, subscriptions: new Map() };
  const reply = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
  const mock = installStripeFetchMock({
    default: async ({ method, url, init, body }) => {
      const path = url.pathname;
      const key = path === '/v1/checkout/sessions' ? init.headers['Idempotency-Key'] : null;
      // A server error is kept with the key it answered, and replayed for it ever after.
      if (down({ method, url })) {
        if (key) keys.set(key, { failed: true });
        return reply({ error: {} }, 500);
      }
      if (keys.get(key)?.failed) return reply({ error: {} }, 500);
      if (method === 'POST' && path === '/v1/checkout/sessions') {
        const early = onCreate?.({ key, keys, body });
        if (early) return reply({ error: { code: 'x' } }, early);
        const known = keys.get(key);
        if (known) return known.body === body.toString() ? reply(known.session) : reply({ error: {} }, 400);
        const id = `cs_${++state.creates}`;
        const session = {
          id, url: `https://checkout.stripe.test/${id}`, status: 'open', subscription: null,
          meta: { service: body.get('subscription_data[metadata][service]'), account_id: body.get('subscription_data[metadata][account_id]') },
        };
        sessions.set(id, session);
        keys.set(key, { body: body.toString(), session: { ...session } });
        return reply(session);
      }
      const at = path.match(/^\/v1\/checkout\/sessions\/(cs_\d+)(\/expire)?$/);
      if (at) {
        const session = sessions.get(at[1]);
        if (at[2]) {
          if (session.status !== 'open') return reply({ error: {} }, 400);
          session.status = 'expired';
        }
        return reply(session);
      }
      const sub = path.match(/^\/v1\/subscriptions\/(.+)$/);
      if (sub && state.subscriptions.has(sub[1])) return reply(state.subscriptions.get(sub[1]));
      throw new Error(`unexpected stripe call ${method} ${path}`);
    },
  });
  state.calls = mock.calls;
  state.open = () => [...sessions.values()].filter((session) => session.status === 'open').map((session) => session.id);
  state.pay = (id) => {
    const session = sessions.get(id);
    session.status = 'complete';
    session.subscription = `sub_${id}`;
    state.subscriptions.set(session.subscription, {
      id: session.subscription, status: 'active', customer: 'cus_1', metadata: session.meta,
      current_period_end: Math.floor(Date.now() / 1000) + 30 * DAY,
    });
    return session;
  };
  state.tellUs = async (s, id) => {
    const session = sessions.get(id);
    const raw = JSON.stringify({
      type: 'checkout.session.completed',
      data: { object: { id, client_reference_id: s.accountId, customer: 'cus_1', subscription: session.subscription } },
    });
    const response = await worker.fetch(new Request(`${ORIGIN}/stripe/webhook`, {
      method: 'POST', headers: { 'Stripe-Signature': await signStripeWebhook(raw, s.env.STRIPE_WEBHOOK_SECRET) }, body: raw,
    }), s.env);
    expect(response.status).toBe(200);
  };
  return state;
}

async function proofFor(s, nonce, { iat = Math.floor(Date.now() / 1000), exp = iat + contract.lifetime_seconds } = {}) {
  return {
    assertion: await mintHomeReachAssertion({
      instanceId: s.home.instanceId, privateKey: s.home.privateKey,
      claims: { scope: contract.scope, service: s.tag, nonce, iat, exp },
    }),
    ca_pubkey: s.home.publicKeyPem,
  };
}

const unescape = (text) => text.replaceAll('&quot;', '"').replaceAll('&#39;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');

// Opens the turn-on page the journal links to and returns it with the form it carries.
async function open(s, { nonce = nextNonce(), proof = null } = {}) {
  const query = new URLSearchParams({ nonce, instance: s.home.instanceId, ...(proof || await proofFor(s, nonce)) });
  const response = await worker.fetch(new Request(`${ORIGIN}${s.enable}?${query}`, { headers: { Cookie: s.cookie } }), s.env);
  const html = await response.text();
  const fields = {};
  for (const [tag] of html.matchAll(/<input type="hidden"[^>]*>/g)) {
    fields[tag.match(/name="([^"]*)"/)[1]] = unescape(tag.match(/value="([^"]*)"/)?.[1] ?? '');
  }
  return { response, html, nonce, fields, pays: html.includes('data-turn-on-payment') };
}

function post(s, path, fields) {
  return worker.fetch(new Request(`${ORIGIN}${path}`, {
    method: 'POST',
    headers: { Origin: ORIGIN, Cookie: s.cookie, 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams(fields),
  }), s.env, createExecutionContext());
}

const ticked = (s) => ({ plan: s.plan, start_now: 'yes', ...(s.tag === 'spp' ? { data_ack: 'yes' } : {}) });
const pay = (s, page, fields = {}) => post(s, `${s.enable}/confirm`, { ...page.fields, ...ticked(s), action: 'pay', ...fields });
const allow = (s, page, fields = {}) => post(s, `${s.enable}/confirm`, { ...page.fields, ...ticked(s), action: 'allow', ...fields });
const askOnce = (s, nonce) => worker.fetch(new Request(`${ORIGIN}/handoff/${{ sme: 'solstone-me', spp: 'spp', spb: 'backup' }[s.tag]}?nonce=${nonce}`), s.env);

async function returned(s, query = '?checkout=success') {
  const response = await worker.fetch(new Request(`${ORIGIN}${s.page}${query}`, { headers: { Cookie: s.cookie } }), s.env);
  const html = await response.text();
  return { state: html.match(/data-paid-return="([^"]+)"/)?.[1] ?? (html.includes('data-enable-state="journal-limit"') ? 'journal_limit' : ''), html };
}

const brokerAnswer = (s, token) => worker.fetch(new Request(`${ORIGIN}/backup/credentials`, {
  method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` }, body: JSON.stringify({ scope: 'backup' }),
}), s.env, createExecutionContext());

const stripeId = (response) => new URL(response.headers.get('Location'), ORIGIN).pathname.slice(1);
const handoff = (nonce, s) => hashServiceHandoffNonce(nonce, s.env).then((hash) => workerEnv.DB
  .prepare('SELECT * FROM service_handoffs WHERE handoff_hash = ?').bind(hash).first());

// A poll that has nothing to say stays open for its budget. Move the clock instead of waiting.
async function pollWithin(s, nonce) {
  vi.useFakeTimers({ toFake: ['setTimeout', 'Date'], now: Date.now() });
  try {
    const answer = askOnce(s, nonce);
    let done = false;
    answer.finally(() => { done = true; });
    while (!done) {
      await vi.advanceTimersByTimeAsync(500);
      await new Promise((resolve) => setImmediate(resolve));
    }
    return await answer;
  } finally {
    vi.useRealTimers();
  }
}

describe('one page to allow and pay', () => {
  beforeEach(async () => {
    await resetDb();
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  describe('the page', () => {
    it.each(EACH)('%s: shows the price, key facts and boxes in view, and one button to allow and pay', async (tag) => {
      const s = await scene({ tag });
      stripe();
      const { html, response } = await open(s);
      expect(response.headers.get('Cache-Control')).toBe('no-store');
      const inView = html.replaceAll(/<details[\s\S]*?<\/details>/g, '');
      const button = inView.indexOf('value="pay"');
      expect(button).toBeGreaterThan(0);
      expect(html).not.toContain('value="allow"');
      for (const part of ['class="pay-price"', 'data-key-info', 'name="start_now"', ...(tag === 'spp' ? ['name="data_ack"', 'data-plan-terms'] : [])]) {
        expect(inView.indexOf(part)).toBeGreaterThan(0);
        expect(inView.indexOf(part)).toBeLessThan(button);
      }
      expect((html.match(/type="checkbox"/g) || []).length).toBe(tag === 'spp' ? 2 : 1);
      expect(html).not.toMatch(/type="checkbox"[^>]*checked/);
      expect((html.match(/type="radio"/g) || []).length).toBe(tag === 'sme' ? 0 : 2);
      // Cancelling is on the service page, not on this one.
      const name = { sme: 'solstone.me', spp: 'confidential processing', spb: 'encrypted backup' }[tag];
      expect(html).toContain(`<em>cancel contracts here</em>, on your ${name} page there or at services.solstone.app/billing`);
      expect(html).not.toContain('on this page or at');
    });

    it.each(EACH)('%s: someone already covered sees no price, and pay never reaches Stripe', async (tag) => {
      const s = await scene({ tag });
      const { calls } = stripe();
      const before = await open(s);
      for (const cover of ['scout', 'active', 'past_due']) {
        await workerEnv.DB.prepare('DELETE FROM entitlements').run();
        await workerEnv.DB.prepare('DELETE FROM scout_applications').run();
        if (cover === 'scout') await seedScoutApplication({ accountId: s.accountId, status: 'approved' });
        else {
          await seedEntitlement({
            accountId: s.accountId, service: s.hosted, status: cover,
            currentPeriodEnd: Math.floor(Date.now() / 1000) + (cover === 'active' ? 30 : -60) * DAY,
          });
        }
        const page = await open(s);
        expect(page.pays).toBe(false);
        expect(page.html).not.toContain('pay-price');
        const response = await pay(s, before, { nonce: page.nonce, ...(await proofFor(s, page.nonce)), ...await freshText(s, before, page) });
        const html = await response.text();
        expect(response.status).toBe(200);
        expect(html).toContain(cover === 'past_due' ? s.page : 'data-enable-state="done"');
        expect(calls).toHaveLength(0);
        // A Scout with provisioned coverage has a complimentary entitlement.
        if (cover === 'scout') {
          await workerEnv.DB.prepare('DELETE FROM entitlements').run();
          await seedEntitlement({ accountId: s.accountId, service: s.hosted, status: 'active', source: 'comp', currentPeriodEnd: null });
        }
        const back = await returned(s);
        expect(back.state).toBe('');
        expect(back.html).not.toContain('payment received');
        expect(back.html).not.toContain(`action="${s.page}/checkout"`);
        expect(back.html).toContain('class="pagehead"');
        for (const call of calls) {
          expect(call.method).toBe('GET');
          expect(call.url.pathname).toMatch(/^\/v1\/subscriptions\//);
        }
        calls.length = 0;
      }
    });

    it.each(EACH)('%s: with the service left out of the switch, page, answer and return are the earlier ones', async (tag) => {
      const s = await scene({ tag, env: { ONE_PAGE_CHECKOUT: EACH.filter((other) => other !== tag).join(' ') } });
      stripe();
      const page = await open(s);
      expect(page.pays).toBe(false);
      const response = await allow(s, page);
      expect(response.status).toBe(200);
      const row = await handoff(page.nonce, s);
      expect(JSON.parse(await decryptEmail(row.payload_encrypted, s.env)).waiting_for_payment).toBeUndefined();
      expect((await returned(s)).state).toBe('');
    });

    it.each(['WITHDRAWAL_DOOR', 'SUBSCRIPTION_RULES'])('takes no payment while %s is off', async (name) => {
      const s = await scene({ tag: 'sme', env: { [name]: undefined } });
      expect((await open(s)).pays).toBe(false);
    });

    it('offers no second payment when confidential processing already has a journal', async () => {
      const s = await scene({ tag: 'spp' });
      await workerEnv.DB.prepare('INSERT INTO spp_bindings (account_id, instance_id, token_hash, consent_acked_at, consent_disclosure_version, created_at, last_seen_at) VALUES (?, ?, ?, 1, ?, 1, 1)')
        .bind(s.accountId, OTHER_JOURNAL, 'h', 'v@en-US').run();
      expect((await open(s)).pays).toBe(false);
    });
  });

  describe('a first purchase', () => {
    it.each(EACH)('%s: allow and pay once, come back, and the journal gets its answer', async (tag) => {
      const s = await scene({ tag });
      const till = stripe();
      const page = await open(s);
      const response = await pay(s, page);
      expect(response.status).toBe(303);
      expect(response.headers.get('Location')).toBe('https://checkout.stripe.test/cs_1');
      expect(response.headers.get('Cache-Control')).toBe('no-store');

      const { body } = till.calls.find((call) => call.method === 'POST');
      expect(body.get('consent_collection[terms_of_service]')).toBe('required');
      expect(new URL(body.get('success_url')).pathname).toBe(s.page);
      // Nothing about the journal or its request goes to Stripe.
      const sent = decodeURIComponent(till.calls.map((call) => `${call.url} ${call.body}`).join(' '));
      for (const secret of [page.nonce, s.home.instanceId, page.fields.assertion, 'BEGIN PUBLIC KEY']) expect(sent).not.toContain(secret);

      // The journal asks before the payment.
      if (tag !== 'spb') {
        expect((await (await askOnce(s, page.nonce)).json()).state).toBe('needs_subscription');
      }
      till.pay('cs_1');
      // The service page would still offer to sell it, so nothing on this page leads there yet.
      const confirming = await returned(s);
      expect(confirming.state).toBe('confirming');
      expect(confirming.html).not.toContain(`href="${s.page}"`);
      await till.tellUs(s, 'cs_1');
      const paid = await returned(s);
      expect(paid.state).toBe('paid');
      expect(paid.html).toContain(`href="${s.page}"`);

      if (tag !== 'sme') {
        const answer = await (await askOnce(s, page.nonce)).json();
        expect(answer.state ?? answer.status).toBe('approved');
        expect(answer.credential ?? answer.broker_token).toBeTruthy();
        if (tag === 'spb') expect((await brokerAnswer(s, answer.broker_token)).status).toBe(200);
        expect(answer.waiting_for_payment).toBeUndefined();
        expect(answer.subscribe_url).toBeUndefined();
      }
      // Still true once the wait is over.
      await workerEnv.DB.prepare('UPDATE service_handoffs SET created_at = created_at - 3600000, expires_at = created_at - 1800000').run();
      const { state, html } = await returned(s);
      expect(state).toBe('paid');
      expect(html).toContain('href="solstone://journal"');
      // Without the app, an iPhone answers a tap on that button with an error, so the way back for
      // a journal in a browser is read first.
      expect(html.indexOf('if you started in a browser')).toBeGreaterThan(-1);
      expect(html.indexOf('if you started in a browser')).toBeLessThan(html.indexOf('href="solstone://journal"'));

      expect(await rowCount(s.table)).toBe(1);
      const request = await workerEnv.DB.prepare('SELECT * FROM subscription_start_requests').first();
      expect(request).toMatchObject({ checkout_session_ref: 'cs_1', service: s.hosted, subscription_ref: 'sub_cs_1' });
    });

    // solstone.me comes on when the journal's own registration is accepted, and an unpaid journal
    // keeps asking for it. So the payment alone has to be what changes the answer.
    it('solstone.me: the journal is told it needs a subscription until it is paid, then accepted', async () => {
      const s = await scene({ tag: 'sme' });
      const till = stripe();
      const page = await open(s);
      await pay(s, page);
      const { publicKey } = await generateKeyPair('EdDSA', { crv: 'Ed25519', extractable: true });
      const cnfJwk = await exportJWK(publicKey);
      const register = async () => worker.fetch(new Request(`${ORIGIN}/reach/mcp/bridge-token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          instance_id: s.home.instanceId,
          assertion: await mintHomeReachAssertion({
            instanceId: s.home.instanceId, privateKey: s.home.privateKey,
            claims: { scope: 'mcp.bridge.register', acme_account_uri: 'https://acme-v02.api.letsencrypt.org/acme/acct/123456' },
          }),
          ca_pubkey: s.home.publicKeyPem,
          cnf_jwk: cnfJwk,
        }),
      }), { ...s.env, SOLSTONE_ME_ZONE_ID: 'test-solstone-me-zone-id', SOLSTONE_ME_DNS_API_TOKEN: 'test-solstone-me-dns-token' }, createExecutionContext());

      const unpaid = await register();
      expect(unpaid.status).toBe(402);
      expect(await unpaid.json()).toEqual({ error: 'needs_subscription' });
      till.pay('cs_1');
      await till.tellUs(s, 'cs_1');
      installFakeSolstoneMeZone();
      const paid = await register();
      expect(paid.status).toBe(200);
      expect((await paid.json()).hostname).toMatch(/\.solstone\.me$/);
    });

    it.each(['sme', 'spp'])('%s: keeps when it was allowed and which page was agreed to', async (tag) => {
      const s = await scene({ tag });
      const till = stripe();
      const started = Date.now();
      const page = await open(s);
      const expected = tag === 'sme' ? 'sme-consent-v8-shared-memories' : 'spp-consent-v5-short-cards';
      expect(page.fields.consent_disclosure.startsWith(expected + '-pay@en-US.')).toBe(true);
      await pay(s, page);
      till.pay('cs_1');
      await till.tellUs(s, 'cs_1');
      await askOnce(s, page.nonce);
      const row = await workerEnv.DB.prepare(`SELECT * FROM ${s.table}`).first();
      expect(row.consent_disclosure_version).toBe(page.fields.consent_disclosure.split('.')[0]);
      expect(row.consent_acked_at).toBeGreaterThanOrEqual(started);
    });

    it.each(EACH)('%s: bought from its own page instead, the turn-on page asks and takes no payment', async (tag) => {
      const s = await scene({ tag });
      const till = stripe();
      const bought = await post(s, `${s.page}/checkout`, { csrf: TEST_CSRF, plan: s.plan, start_now: 'yes' });
      expect(stripeId(bought)).toBe('cs_1');
      till.pay('cs_1');
      await till.tellUs(s, 'cs_1');
      expect((await returned(s)).state).toBe('');
      const page = await open(s);
      expect(page.pays).toBe(false);
      if (tag === 'spp') {
        // Paying is not agreeing to what this sends: the box is still theirs to tick.
        expect(page.html).toContain('name="data_ack"');
        expect((await allow(s, page, { data_ack: '' })).status).toBe(400);
        expect(await rowCount('spp_bindings')).toBe(0);
      }
      expect(await (await allow(s, page)).text()).toContain('data-enable-state="done"');
    });
  });

  describe('refused before anyone pays', () => {
    const nothing = async (s, calls) => {
      expect(calls).toHaveLength(0);
      expect(await rowCount(s.table)).toBe(0);
      expect(await rowCount('service_handoffs')).toBe(0);
      expect(await rowCount('subscription_start_requests')).toBe(0);
    };

    it.each(EACH)('%s: a missing box or plan shows the page again and keeps nothing', async (tag) => {
      const s = await scene({ tag });
      const { calls } = stripe();
      const page = await open(s);
      const cases = [{ start_now: '' }, ...(tag === 'sme' ? [{ plan: 'monthly' }] : [{ plan: '' }, { plan: 'constructor' }])];
      for (const fields of cases) {
        const response = await pay(s, page, fields);
        const html = await response.text();
        expect(response.status).toBe(400);
        expect(html).toContain('data-turn-on-payment');
        expect(html).toContain('class="notice"');
        // The plan someone picked stays picked: monthly never turns into yearly behind them.
        if (tag !== 'sme') expect(html.match(/value="([a-z]+)" required checked/)[1]).toBe(fields.start_now === '' ? s.plan : 'annual');
      }
      if (tag === 'spp') expect((await pay(s, page, { data_ack: '' })).status).toBe(400);
      await nothing(s, calls);
    });

    it.each(EACH)('%s: a bad form token or proof goes nowhere', async (tag) => {
      const s = await scene({ tag });
      const { calls } = stripe();
      const page = await open(s);
      expect((await pay(s, page, { csrf: 'wrong' })).status).toBe(403);
      expect((await pay(s, page, { assertion: 'a.b.c' })).status).toBe(400);
      await nothing(s, calls);
    });

    it.each(['sme', 'spp'])('%s: one page\'s text can\'t stand for the other\'s', async (tag) => {
      const s = await scene({ tag });
      const { calls } = stripe();
      const page = await open(s);
      expect((await allow(s, page)).status).toBe(400);
      await seedEntitlement({ accountId: s.accountId, service: s.hosted });
      const asks = await open(s);
      expect((await pay(s, asks)).status).toBe(400);
      await nothing(s, calls);
    });

    it.each(EACH)('%s: a journal another sign-in holds is refused, and Stripe never opens', async (tag) => {
      const s = await scene({ tag });
      const { calls } = stripe();
      const other = await seedAccount({ email: 'other@example.com', testEnv: s.env });
      const columns = { sme: 'consent_acked_at, consent_disclosure_version', spp: 'token_hash, consent_acked_at, consent_disclosure_version', spb: 'token_hash' }[tag];
      const values = { sme: "1, 'v@en-US'", spp: "'h', 1, 'v@en-US'", spb: "'h'" }[tag];
      await workerEnv.DB.prepare(`INSERT INTO ${s.table} (account_id, instance_id, created_at, last_seen_at, ${columns}) VALUES (?, ?, 1, 1, ${values})`)
        .bind(other.accountId, s.home.instanceId).run();
      const response = await pay(s, await open(s));
      expect(response.status).toBe(409);
      expect(calls).toHaveLength(0);
      expect(await rowCount(s.table)).toBe(1);
      expect(await rowCount('service_handoffs')).toBe(0);
    });

    it.each([
      ['is being erased', (s) => workerEnv.DB.prepare(
        "INSERT INTO spb_erasures (id, account_id, instance_id, binding_created_at, method, accepted_at, safe_after) VALUES ('e', ?, ?, 1, 'passkey', 1, 1)",
      ).bind(s.accountId, s.home.instanceId)],
      ['is held for a closed sign-in', (s) => workerEnv.DB.prepare(
        "INSERT INTO spb_closure_backups (id, operation_id, instance_id, prefix, mailbox_hashes, available_until) VALUES ('h', 'closed', ?, 'users/closed/', '[]', ?)",
      ).bind(s.home.instanceId, Date.now() + DAY * 1000)],
    ])('backup: a journal whose copy %s is refused, and Stripe never opens', async (_, seed) => {
      const s = await scene({ tag: 'spb' });
      const { calls } = stripe();
      const page = await open(s);
      await seed(s).run();
      expect((await pay(s, page)).status).toBe(409);
      expect(calls).toHaveLength(0);
      expect(await rowCount(s.table)).toBe(0);
      expect(await rowCount('service_handoffs')).toBe(0);
    });
  });

  describe('the same turn-on again', () => {
    it.each([
      ['another sign-in took the journal', 'other', 409],
      ['this sign-in has another journal on', 'own', 200],
    ])('confidential processing: since the first try %s, so paying is refused', async (_, holder, status) => {
      const s = await scene({ tag: 'spp' });
      const till = stripe();
      const page = await open(s);
      await pay(s, page);
      const other = await seedAccount({ email: 'other@example.com', testEnv: s.env });
      const [account, journal] = holder === 'other' ? [other.accountId, s.home.instanceId] : [s.accountId, OTHER_JOURNAL];
      await workerEnv.DB.prepare("INSERT INTO spp_bindings (account_id, instance_id, created_at, last_seen_at, token_hash, consent_acked_at, consent_disclosure_version) VALUES (?, ?, 1, 1, 'h', 1, 'v@en-US')")
        .bind(account, journal).run();
      const asked = till.calls.length;
      const again = await pay(s, page);
      expect(again.status).toBe(status);
      expect(await again.text()).not.toContain('data-turn-on-payment');
      expect(till.calls).toHaveLength(asked);
    });

    it.each(EACH)('%s: Back and pay again keeps one consent and one open payment, even with the proof run out', async (tag) => {
      const s = await scene({ tag });
      const till = stripe();
      const page = await open(s);
      expect(stripeId(await pay(s, page))).toBe('cs_1');
      const stored = await handoff(page.nonce, s);
      const old = Math.floor(Date.now() / 1000) - 3600;
      const response = await pay(s, page, await proofFor(s, page.nonce, { iat: old }));
      expect(stripeId(response)).toBe('cs_2');
      expect(till.open()).toEqual(['cs_2']);
      expect(await rowCount(s.table)).toBe(tag === 'spp' ? 0 : 1);
      expect(await rowCount('service_handoffs')).toBe(1);
      expect((await handoff(page.nonce, s)).payload_encrypted).toBe(stored.payload_encrypted);
      // The boxes are asked for again, every time.
      expect((await pay(s, page, { start_now: '' })).status).toBe(400);
      // Another journal can't ride on this answer: it needs a proof of its own.
      expect((await pay(s, page, { instance: OTHER_JOURNAL })).status).toBe(400);
      expect(till.open()).toEqual(['cs_2']);
      // Once the journal has stopped waiting, no payment is taken for it.
      await workerEnv.DB.prepare('UPDATE service_handoffs SET created_at = created_at - 3600000, expires_at = created_at - 1800000').run();
      expect((await pay(s, page)).status).toBe(409);
      expect(till.open()).toEqual(['cs_2']);
    });

    it.each(EACH)('%s: two submits at once end on the same Stripe page', async (tag) => {
      const s = await scene({ tag });
      const till = stripe();
      const page = await open(s);
      const [first, second] = await Promise.all([pay(s, page), pay(s, page)]);
      expect([first.status, second.status]).toEqual([303, 303]);
      expect(stripeId(first)).toMatch(/^cs_\d$/);
      expect(till.open()).toHaveLength(1);
      expect([stripeId(first), stripeId(second)]).toContain(till.open()[0]);
      expect(await rowCount('service_handoffs')).toBe(1);
    });

    it('two submits that see no earlier payment share one session', async () => {
      const s = await scene({ tag: 'sme' });
      // The first request is still running when the second arrives with its key.
      let busy = 0;
      const till = stripe({ onCreate: ({ key, keys }) => (keys.has(key) && busy++ < 2 ? 409 : 0) });
      const body = { csrf: TEST_CSRF, plan: 'annual', start_now: 'yes' };
      const [first, second] = await Promise.all([post(s, `${s.page}/checkout`, body), post(s, `${s.page}/checkout`, body)]);
      expect(busy).toBeGreaterThan(2);
      expect(till.creates).toBe(1);
      expect(stripeId(first)).toBe('cs_1');
      expect(stripeId(second)).toBe('cs_1');
      expect(await rowCount('subscription_start_requests')).toBe(1);
    });

    it.each(EACH)('%s: paid, and our notice still on its way: no second payment opens', async (tag) => {
      const s = await scene({ tag });
      const till = stripe();
      const page = await open(s);
      await pay(s, page);
      till.pay('cs_1');
      const again = await pay(s, page);
      expect(again.headers.get('Location')).toBe(`${s.page}?checkout=success`);
      expect(till.creates).toBe(1);
      expect((await returned(s)).state).toBe('confirming');
      const direct = await post(s, `${s.page}/checkout`, { csrf: TEST_CSRF, plan: s.plan, start_now: 'yes' });
      expect(direct.headers.get('Location')).toBe(`${s.page}?checkout=success`);
      await till.tellUs(s, 'cs_1');
      expect(await (await pay(s, page)).text()).toContain('data-enable-state="done"');
      const covered = await post(s, `${s.page}/checkout`, { csrf: TEST_CSRF, plan: s.plan, start_now: 'yes' });
      expect(covered.headers.get('Location')).toBe(`${s.page}?checkout=covered`);
      expect((await returned(s, '?checkout=covered')).html).toContain('this sign-in already has a subscription.');
      expect(till.creates).toBe(1);
    });

    it('bought, withdrawn, and bought again the same day', async () => {
      const s = await scene({ tag: 'sme' });
      const till = stripe();
      const body = { csrf: TEST_CSRF, plan: 'annual', start_now: 'yes' };
      await post(s, `${s.page}/checkout`, body);
      till.pay('cs_1');
      till.subscriptions.get('sub_cs_1').status = 'canceled';
      expect(stripeId(await post(s, `${s.page}/checkout`, body))).toBe('cs_2');
    });
  });

  describe('when Stripe is unwell', () => {
    it.each(EACH)('%s: the allow stands, the owner is told, and trying again works', async (tag) => {
      const s = await scene({ tag });
      let down = true;
      const till = stripe({ down: () => down });
      const page = await open(s);
      const logged = vi.spyOn(console, 'error').mockImplementation(() => {});
      const failed = await pay(s, page);
      expect(failed.headers.get('Location')).toBe(`${s.page}?checkout=error`);
      expect(await rowCount('service_handoffs')).toBe(1);
      expect(logged.mock.calls.map(([line]) => JSON.parse(line))).toEqual(['create_retried', 'create']
        .map((step) => ({ event: 'service_checkout_failed', step, error: 'Error', status: 500, code: null })));
      logged.mockRestore();
      down = false;
      expect(stripeId(await pay(s, page))).toBe('cs_1');
      // It can't say what became of the last one, so it opens nothing new.
      down = true;
      expect((await pay(s, page)).headers.get('Location')).toBe(`${s.page}?checkout=error`);
      expect(till.open()).toEqual(['cs_1']);
    });

    it('one failed create moves to a new key and goes through', async () => {
      const s = await scene({ tag: 'sme' });
      let failures = 1;
      stripe({ down: () => failures-- > 0 });
      expect(stripeId(await pay(s, await open(s)))).toBe('cs_1');
    });

    it('a session that closes while we close it is read again', async () => {
      const s = await scene({ tag: 'sme' });
      const till = stripe();
      const page = await open(s);
      await pay(s, page);
      const real = globalThis.fetch;
      vi.stubGlobal('fetch', async (input, init) => {
        if (String(input).endsWith('/expire')) till.pay('cs_1');
        return real(input, init);
      });
      expect((await pay(s, page)).headers.get('Location')).toBe(`${s.page}?checkout=success`);
      expect(till.creates).toBe(1);
    });
  });

  describe('the page after paying', () => {
    it.each(EACH)('%s: says the journal stopped waiting when it had', async (tag) => {
      const s = await scene({ tag });
      const till = stripe();
      await pay(s, await open(s));
      await workerEnv.DB.prepare('UPDATE service_handoffs SET created_at = created_at - 3600000, expires_at = created_at - 1800000').run();
      till.pay('cs_1');
      await till.tellUs(s, 'cs_1');
      const { state, html } = await returned(s);
      expect(state).toBe('late');
      expect(html).toContain('has stopped waiting');
    });

    it('backup: an answer the journal already took as final gets the ordinary page', async () => {
      const s = await scene({ tag: 'spb', env: { ONE_PAGE_CHECKOUT: 'sme spp' } });
      const till = stripe();
      const page = await open(s);
      await allow(s, page);
      expect((await (await askOnce(s, page.nonce)).json()).status).toBe('needs_subscription');
      s.env.ONE_PAGE_CHECKOUT = 'sme spp spb';
      await post(s, `${s.page}/checkout`, { csrf: TEST_CSRF, plan: 'annual', start_now: 'yes' });
      till.pay('cs_1');
      await till.tellUs(s, 'cs_1');
      expect((await returned(s)).state).toBe('');
    });

    it('confidential processing: says so when the subscription went to another journal', async () => {
      const s = await scene({ tag: 'spp' });
      const till = stripe();
      const page = await open(s);
      await pay(s, page);
      till.pay('cs_1');
      await till.tellUs(s, 'cs_1');
      await workerEnv.DB.prepare('INSERT INTO spp_bindings (account_id, instance_id, token_hash, consent_acked_at, consent_disclosure_version, created_at, last_seen_at) VALUES (?, ?, ?, 1, ?, 1, 1)')
        .bind(s.accountId, OTHER_JOURNAL, 'h', 'v@en-US').run();
      expect((await (await askOnce(s, page.nonce)).json()).state).toBe('journal_limit');
      const limit = await returned(s);
      expect(limit.state).toBe('journal_limit');
      expect(limit.html).toContain('payment received');
      expect(await (await pay(s, page)).text()).not.toContain('data-enable-state="done"');
    });

    it.each(EACH)('%s: nothing paid is never called paid', async (tag) => {
      const s = await scene({ tag });
      stripe();
      await pay(s, await open(s));
      expect((await returned(s)).state).toBe('');
      expect((await returned(s, '?checkout=cancel')).html).not.toContain('no charge made');
    });
  });

  describe('backup waits for the payment', () => {
    it('answers "nothing yet" until it is paid, then approved, once', async () => {
      const s = await scene({ tag: 'spb' });
      const till = stripe();
      const page = await open(s);
      await pay(s, page);
      const waiting = await pollWithin(s, page.nonce);
      expect(waiting.status).toBe(204);
      expect((await handoff(page.nonce, s)).consumed_at).toBeNull();
      till.pay('cs_1');
      await till.tellUs(s, 'cs_1');
      const answers = await Promise.all([askOnce(s, page.nonce), askOnce(s, page.nonce)]);
      expect(answers.map((answer) => answer.status).sort()).toEqual([200, 410]);
      expect((await askOnce(s, page.nonce)).status).toBe(410);
    });

    it('ends when the journal does: half an hour after it signed its request', async () => {
      const s = await scene({ tag: 'spb' });
      stripe();
      const nonce = nextNonce();
      const iat = Math.floor(Date.now() / 1000) - 20 * 60;
      await pay(s, await open(s, { nonce, proof: await proofFor(s, nonce, { iat }) }));
      const row = await handoff(nonce, s);
      expect(row.expires_at).toBe((iat + 30 * 60) * 1000);
      await workerEnv.DB.prepare('UPDATE service_handoffs SET created_at = created_at - 3600000, expires_at = created_at - 1800000').run();
      expect((await askOnce(s, nonce)).status).toBe(410);
    });

    it('a failed read says "nothing yet" and spends nothing', async () => {
      const s = await scene({ tag: 'spb' });
      const till = stripe();
      const page = await open(s);
      await pay(s, page);
      till.pay('cs_1');
      await till.tellUs(s, 'cs_1');
      const db = s.env.DB;
      for (const table of ['service_handoffs', 'entitlements']) {
        s.env.DB = { ...db, prepare: (sql) => { if (sql.includes(`FROM ${table}`)) throw new Error('read failed'); return db.prepare(sql); }, batch: (list) => db.batch(list) };
        expect((await askOnce(s, page.nonce)).status).toBe(204);
      }
      s.env.DB = db;
      expect((await (await askOnce(s, page.nonce)).json()).status).toBe('approved');
    });

    it('an unpaid turn-on, however often, keeps the date the copy is deleted; paying clears it', async () => {
      const s = await scene({ tag: 'spb' });
      const till = stripe();
      const lapsedAt = Date.now() - 30 * DAY * 1000 + 60_000;
      const lapsed = () => workerEnv.DB.prepare('SELECT lapsed_at FROM spb_bindings').first('lapsed_at');
      await seedSpbBinding({ accountId: s.accountId, instanceId: s.home.instanceId, lapsedAt });
      await seedEntitlement({ accountId: s.accountId, service: 'spb_hosted', status: 'lapsed', currentPeriodEnd: 1 });
      const first = await open(s);
      expect((await pay(s, first)).status).toBe(303);
      expect(await lapsed()).toBe(lapsedAt);
      s.env.ONE_PAGE_CHECKOUT = '';
      expect((await allow(s, await open(s))).status).toBe(200);
      expect(await lapsed()).toBe(lapsedAt);
      s.env.ONE_PAGE_CHECKOUT = 'spb';
      const last = await open(s);
      await pay(s, last);
      expect(await lapsed()).toBe(lapsedAt);

      // Its day comes while they are paying: the sweep leaves it alone.
      await runSpbLapseSweep(s.env, createExecutionContext(), lapsedAt + 30 * DAY * 1000 + 60_000);
      expect(await rowCount('spb_erasures')).toBe(0);
      const [open_] = till.open();
      till.pay(open_);
      await till.tellUs(s, open_);
      expect(await lapsed()).toBeNull();
      // The same copy, where it always was.
      expect(await (await askOnce(s, last.nonce)).json()).toMatchObject({
        status: 'approved', prefix: `users/${s.accountId}/${s.home.instanceId}/`,
      });
    });
  });
});

// The pay form's own signed text for another request, as its page would carry it.
async function freshText(s, before, page) {
  if (s.tag === 'spb') return {};
  const { signConsentDisclosure } = await import('../src/enable.js');
  return {
    consent_disclosure: await signConsentDisclosure({
      accountId: s.accountId, baseVersion: before.fields.consent_disclosure.split('@')[0],
      instanceId: s.home.instanceId, nonce: page.nonce, service: s.tag,
    }, s.env),
  };
}
