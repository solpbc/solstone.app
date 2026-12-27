import { env as workerEnv } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { hashWithPepper } from '../src/crypto.js';
import { bindGuestPurchase, claimGuestMove, collectGuestAnswer, correctGuestEmail, deleteUnusedAccount, moveGuestPurchaseRecords, upsertSpbBinding } from '../src/db.js';
import { sweepGuestPurchases } from '../src/guest-checkout.js';
import worker from '../src/index.js';
import { closureBackupSchedule } from '../src/spb-closure.js';
import {
  BUYER, HOUR_MS, accountFor, askOnce, buy, buyerCookie, correct, journal, later, move, nextNonce, open, paidPage, pay, post,
  proofFor, purchase, rows, scene, send, sessionOf, turningOn, webhook,
} from './guest-scene.js';
import {
  TEST_CSRF, resetDb, rowCount, seedAccount, seedAccountEmail, seedCredential, seedEntitlement, seedOtp, seedScoutApplication, seedSession,
  signStripeWebhook, verifyRequest,
} from './helpers.js';

// Services whose journal is handed a credential, bought with no session.
const SERVICES = {
  spp: {
    hosted: 'spp_hosted',
    bindings: 'spp_bindings',
    shape: ['account_id', 'created_at', 'credential', 'endpoint_url', 'instance_id', 'served_model_id', 'state'],
    credential: (answer) => answer.credential,
    works: async (s, credential) => (await send(s, '/spp/authorize', {
      method: 'POST',
      headers: { 'X-Sol-Entitlement': credential },
    })).status === 204,
    waitMinutes: 15,
  },
  spb: {
    hosted: 'spb_hosted',
    bindings: 'spb_bindings',
    shape: ['account_id', 'broker_endpoint', 'broker_token', 'bucket', 'instance_id', 'prefix', 'status'],
    credential: (answer) => answer.broker_token,
    works: async (s, credential) => (await send(s, '/backup/credentials', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${credential}` },
      body: JSON.stringify({ scope: 'backup' }),
    })).status === 200,
    waitMinutes: 30,
  },
};
const MINUTE = 60 * 1000;

const db = (sql, ...values) => workerEnv.DB.prepare(sql).bind(...values).run();
const boughtId = (s, sessionId) => s.stripe.creates[Number(sessionId.slice(3)) - 1].get('client_reference_id').slice('guest:'.length);
const mailTo = (s, address) => s.env.EMAIL.sent.filter((message) => message.to === address);
const confirmations = (s, address) => mailTo(s, address).filter((message) => message.text.includes('without signing in') && !message.subject.includes('refunding'));
const refundMail = (s, address) => mailTo(s, address).filter((message) => message.subject.includes('refunding'));

describe.each(Object.keys(SERVICES))('buying %s without signing in', (tag) => {
  const { hosted, bindings, shape, credential, works, waitMinutes } = SERVICES[tag];
  const enable = { spp: '/enable/spp', spb: '/enable/backup' }[tag];
  const held = () => rows(`SELECT * FROM ${bindings} ORDER BY account_id, instance_id`);
  const holds = (accountId, instanceId, lapsed = 'seeded') => db(
    `INSERT INTO ${bindings} (account_id, instance_id, token_hash, created_at, last_seen_at) VALUES (?, ?, ?, 1, 1)`,
    accountId, instanceId, `${lapsed}-${accountId}-${instanceId}`,
  );
  const signedUp = async (s, address, service = null) => {
    const { accountId } = await seedAccount({ email: address, testEnv: s.env });
    if (service) await seedEntitlement({ accountId: accountId, service: hosted, ...service });
    return accountId;
  };
  const paid = { status: 'active', source: 'stripe', sourceRef: 'sub_theirs' };
  const snapshot = async () => Object.fromEntries(await Promise.all(
    ['accounts', 'entitlements', 'service_handoffs', 'stripe_customers', bindings]
      .map(async (table) => [table, await rows(`SELECT * FROM ${table}`)]),
  ));
  // Taps pay and pays, with Stripe's notice not sent yet.
  const payAt = async (s, page) => {
    const tapped = await pay(s, page);
    expect(tapped.status).toBe(303);
    const sessionId = sessionOf(tapped);
    s.stripe.pay(sessionId);
    return { sessionId, cookie: buyerCookie(tapped), id: boughtId(s, sessionId), page };
  };
  const taken = async (s, page) => {
    const response = await askOnce(s, page.nonce);
    expect(response.status).toBe(200);
    return credential(await response.json());
  };
  // Stripe cannot be read once the purchase is bound, so nothing is on record yet.
  const interrupted = async (s, sessionId) => {
    s.stripe.subReads = [false];
    await expect(webhook(s, sessionId)).rejects.toThrow('stripe request failed');
    s.stripe.subReads = [];
  };
  const nothingYet = async (s, page) => {
    vi.useFakeTimers();
    try {
      const asked = askOnce(s, page.nonce);
      await vi.advanceTimersByTimeAsync(31_500);
      return (await asked).status === 204;
    } finally {
      vi.useRealTimers();
    }
  };

  beforeEach(async () => {
    await resetDb();
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  describe('who is offered it', () => {
    it('is only sold where it is listed, and only on the journal\'s own proof', async () => {
      const on = await scene({}, tag);
      const page = await open(on);
      expect(page.response.status).toBe(200);
      expect(page.pays).toBe(true);
      expect((await open(on, { proof: {} })).response.status).toBe(303);
      const stranger = await journal();
      const forged = await open(on, { proof: await proofFor({ ...on, home: stranger }, nextNonce(), stranger) });
      expect(forged.response.status).toBe(303);
      expect(forged.response.headers.get('Location')).toContain('next_sig=');
      const off = await scene({ GUEST_CHECKOUT: 'sme' }, tag);
      expect((await open(off)).response.headers.get('Location')).toContain('next_sig=');
      expect((await open(turningOn(off, 'sme'))).pays).toBe(true);
    });

    it('sends a journal anyone holds to sign in, on the page and on submit, and changes nothing', async () => {
      for (const holders of [[paid], [{ status: 'lapsed', source: 'stripe', sourceRef: null }], [paid, { status: 'lapsed', source: 'stripe', sourceRef: null }]]) {
        await resetDb();
        const s = await scene({}, tag);
        const page = await open(s);
        const ids = [];
        for (const [n, service] of holders.entries()) {
          ids.push(await signedUp(s, `holder${n}@example.com`, service));
          await holds(ids[n], s.home.instanceId);
        }
        if (ids.length > 1) await closeSignIn(ids[1]);
        const before = await snapshot();
        expect((await open(s)).response.headers.get('Location')).toContain('next_sig=');
        const tapped = await pay(s, page);
        expect(tapped.headers.get('Location')).toContain('next_sig=');
        expect(s.stripe.creates).toHaveLength(0);
        expect(await snapshot()).toEqual(before);
      }
    });

    it('writes nothing about any sign-in until it is paid', async () => {
      const s = await scene({}, tag);
      await signedUp(s, BUYER, { status: 'lapsed', source: 'stripe', sourceRef: null });
      const before = await snapshot();
      const page = await open(s);
      const tapped = await pay(s, page);
      expect(await snapshot()).toEqual(before);
      s.stripe.sessions.get(sessionOf(tapped)).status = 'expired';
      expect((await webhook(s, sessionOf(tapped), BUYER, 'checkout.session.expired')).status).toBe(200);
      expect(await snapshot()).toEqual(before);
    });

    it('opens no checkout once the journal has stopped waiting', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      expect((await pay(s, page)).status).toBe(303);
      const again = await pay(s, page);
      expect(sessionOf(again)).toBe('cs_1');
      vi.useFakeTimers({ toFake: ['Date'], now: Date.now() + (waitMinutes + 1) * MINUTE });
      const late = await pay(s, page);
      expect(late.headers.get('Location')).toContain('/stopped');
      expect(s.stripe.sessions.get('cs_1').status).toBe('expired');
      expect(s.stripe.creates).toHaveLength(1);
      const stopped = await send(s, late.headers.get('Location'));
      expect(await stopped.text()).toContain('data-paid-return="stopped"');
    });
  });

  describe('paying', () => {
    it('sells the plan picked, and keeps one checkout open when the pick changes', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      expect(sessionOf(await pay(s, page, { plan: 'annual' }))).toBe('cs_1');
      expect(sessionOf(await pay(s, page, { plan: 'monthly' }))).toBe('cs_2');
      expect(s.stripe.sessions.get('cs_1').status).toBe('expired');
      expect(s.stripe.creates.map((sent) => sent.get('line_items[0][price]')))
        .toEqual([`price_${tag}_annual_test`, `price_${tag}_monthly_test`]);
      expect(sessionOf(await pay(s, page, { plan: 'monthly' }))).toBe('cs_2');
      s.stripe.pay('cs_2');
      expect((await pay(s, page, { plan: 'annual' })).headers.get('Location')).toContain('/paid?p=');
      expect(s.stripe.creates).toHaveLength(2);
    });

    it('two submits at once for different plans leave one checkout open', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      await Promise.all([pay(s, page, { plan: 'annual' }), pay(s, page, { plan: 'monthly' })]);
      const row = (await rows('SELECT * FROM guest_purchases'))[0];
      const stillOpen = [...s.stripe.sessions.values()].filter((session) => session.status === 'open');
      expect(stillOpen.map((session) => session.id)).toEqual([row.checkout_session_ref]);
    });

    it('leaves another service\'s checkout and correction for the same journal alone', async () => {
      const s = await scene({}, tag);
      const other = turningOn(s, 'sme');
      const theirs = await pay(other, await open(other));
      const bought = await buy(s);
      expect(s.stripe.sessions.get(sessionOf(theirs)).status).toBe('open');
      expect(buyerCookie(theirs).split('=')[0]).not.toBe(bought.cookie.split('=')[0]);
      expect((await paidPage(s, bought.id, bought.cookie)).html).toContain('<form method="post"');
    });

    it('a second tap after a declined card opens a new checkout, and only that one can be paid', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      const first = sessionOf(await pay(s, page));
      expect(sessionOf(await pay(s, page))).toBe(first);
      // Stripe makes the subscription when a card is tried, and leaves the checkout open.
      s.stripe.sessions.get(first).subscription = 'sub_declined';
      const { sessionId, id } = await payAt(s, page);
      expect(sessionId).not.toBe(first);
      expect(s.stripe.sessions.get(first).status).toBe('expired');
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect(await purchase(id)).toMatchObject({ outcome: 'attached' });
      expect(await works(s, await taken(s, page))).toBe(true);
      expect(await rowCount('guest_purchases')).toBe(1);
      expect(s.stripe.refunds).toEqual([]);
    });

    it('signing in instead closes the open checkout; one already paid shows its page and binds nothing', async () => {
      for (const stage of ['open', 'paid', 'decided', 'bound']) {
        await resetDb();
        const s = await scene({}, tag);
        const page = await open(s);
        const other = await open(s);
        const accountId = await signedUp(s, 'me@example.com', paid);
        const { cookie } = await seedSession(accountId, { testEnv: s.env });
        const tapped = await pay(s, page);
        const sessionId = sessionOf(tapped);
        const id = boughtId(s, sessionId);
        if (stage !== 'open') s.stripe.pay(sessionId);
        if (stage === 'decided') {
          await db("UPDATE guest_purchases SET outcome = 'attaching', subscription_ref = 'sub_1', stripe_customer_id = 'cus_1' WHERE id = ?", id);
        }
        if (stage === 'bound') {
          await interrupted(s, sessionId);
          expect((await purchase(id)).binding_token_hash).toBeTruthy();
        }
        const before = await held();
        const nonce = nextNonce();
        const mine = await send(s, `${enable}?${new URLSearchParams({ nonce, instance: s.home.instanceId, ...await proofFor(s, nonce) })}`, { headers: { Cookie: cookie } });
        const html = await mine.text();
        const disclosure = html.match(/name="consent_disclosure" value="([^"]*)"/)?.[1] ?? '';
        const confirmed = await post(s, `${enable}/confirm`, {
          csrf: TEST_CSRF, nonce, instance: s.home.instanceId, consent_disclosure: disclosure, data_ack: 'yes', action: 'allow', ...await proofFor(s, nonce),
        }, cookie);
        if (stage === 'open') {
          expect(confirmed.status).toBe(200);
          expect(s.stripe.sessions.get(sessionId).status).toBe('expired');
          expect(await held()).toHaveLength(1);
        } else {
          expect(confirmed.headers.get('Location')).toBe((await pay(s, page)).headers.get('Location'));
          expect(await held()).toEqual(before);
          if (stage !== 'bound') expect((await pay(s, other)).headers.get('Location')).toContain(`p=${id}`);
        }
      }
    });
  });

  describe('after payment', () => {
    it('turns the journal on with a credential that works, on a new sign-in for the address', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      const { sessionId, cookie, id } = await payAt(s, page);
      expect(await nothingYet(s, page)).toBe(true);
      expect((await webhook(s, sessionId)).status).toBe(200);
      const accountId = await accountFor(s, BUYER);
      const row = await purchase(id);
      expect(row).toMatchObject({ outcome: 'attached', account_id: accountId, service: tag, created_account: 1 });
      expect(row.consent_disclosure_version).toContain('-pay-guest@');
      const response = await askOnce(s, page.nonce);
      const answer = await response.json();
      expect(Object.keys(answer).sort()).toEqual(shape);
      expect(answer).toMatchObject({ account_id: accountId, instance_id: s.home.instanceId });
      expect(await works(s, credential(answer))).toBe(true);
      expect((await askOnce(s, page.nonce)).status).toBe(410);
      expect(confirmations(s, BUYER)).toHaveLength(1);
      expect((await paidPage(s, id, cookie)).state).toBe('paid');
    });

    it('still says so after the wait and the daily cleanup, and says so when it was never collected', async () => {
      const s = await scene({}, tag);
      const collected = await buy(s);
      await taken(s, collected.page);
      const home = await journal();
      const never = await buy(s, { home, email: 'other@example.com' });
      vi.useFakeTimers({ toFake: ['Date'], now: Date.now() + 40 * MINUTE });
      await db('DELETE FROM service_handoffs');
      expect((await paidPage(s, collected.id, collected.cookie)).state).toBe('paid');
      expect((await paidPage(s, never.id, never.cookie)).state).toBe('late');
      expect((await askOnce(s, never.page.nonce)).status).toBe(410);
    });

    it('goes on the sign-in that has confirmed the address', async () => {
      const s = await scene({}, tag);
      const accountId = await signedUp(s, BUYER, { status: 'lapsed', source: 'stripe', sourceRef: null });
      const bought = await buy(s);
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'attached', account_id: accountId, created_account: 0 });
      expect(await works(s, await taken(s, bought.page))).toBe(true);
    });

    it('is refunded, with that sign-in as it was, when the address already has it', async () => {
      const s = await scene({}, tag);
      const accountId = await signedUp(s, BUYER, paid);
      const before = await snapshot();
      const bought = await buy(s);
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'refunded', refund_reason: 'covered' });
      expect(s.stripe.refunds).toHaveLength(1);
      expect(await snapshot()).toEqual(before);
      expect(refundMail(s, BUYER)).toHaveLength(1);
      expect((await askOnce(s, bought.page.nonce)).status).toBe(410);
      expect(accountId).toBeTruthy();
    });

    it('is refunded for an approved scout, and for a sign-in being closed', async () => {
      for (const [change, reason] of [['scout', 'covered'], ['closing', 'other']]) {
        await resetDb();
        const s = await scene({}, tag);
        const accountId = await signedUp(s, BUYER);
        if (change === 'scout') await seedScoutApplication({ accountId, status: 'approved', approved_at: 1_000 });
        else await closeSignIn(accountId);
        expect(await purchase((await buy(s)).id)).toMatchObject({ outcome: 'refunded', refund_reason: reason });
        expect(await held()).toEqual([]);
        expect(s.stripe.refunds).toEqual(['ch_sub_1']);
        expect(refundMail(s, BUYER)).toHaveLength(1);
      }
    });

    it('is refunded when the journal became held between the tap and the payment', async () => {
      for (const holder of ['someone@example.com', BUYER]) {
        await resetDb();
        const s = await scene({}, tag);
        const bought = await payAt(s, await open(s));
        const accountId = await signedUp(s, holder, { status: 'lapsed', source: 'stripe', sourceRef: null });
        await holds(accountId, s.home.instanceId);
        const before = await held();
        expect((await webhook(s, bought.sessionId)).status).toBe(200);
        expect(await purchase(bought.id)).toMatchObject({ outcome: 'refunded', refund_reason: 'other' });
        expect(await held()).toEqual(before);
      }
    });

    it('is refunded when this turn-on was already answered from a sign-in, which keeps its answer', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      const bought = await payAt(s, page);
      const accountId = await signedUp(s, 'me@example.com');
      const [{ handoff_hash: handoff }] = await rows('SELECT handoff_hash FROM guest_purchases');
      await db(`INSERT INTO service_handoffs (handoff_hash, account_id, service, payload_encrypted, created_at, expires_at)
        VALUES (?, ?, ?, 'theirs', ?, ?)`, handoff, accountId, tag, Date.now(), Date.now() + HOUR_MS);
      const before = await rows('SELECT * FROM service_handoffs');
      expect((await webhook(s, bought.sessionId)).status).toBe(200);
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'refunded' });
      expect(await held()).toEqual([]);
      expect(await rows('SELECT * FROM service_handoffs')).toEqual(before);
    });

    it.each(['canceled', 'past_due', undefined])('does not grant or refund an unconfirmed %s purchase', async (status) => {
      const s = await scene({}, tag);
      const page = await open(s);
      const { sessionId, id } = await payAt(s, page);
      const sub = s.stripe.subscriptions.get('sub_1');
      sub.status = status;
      for (let i = 0; i < 2; i++) {
        await expect(webhook(s, sessionId)).rejects.toThrow(/subscription/);
        expect((await purchase(id)).outcome).toBe('attaching');
        expect(s.stripe.refunds).toEqual([]);
        expect(sub.status).toBe(status);
        expect(await rows("SELECT * FROM entitlements WHERE status IN ('active', 'past_due')")).toEqual([]);
        expect(await nothingYet(s, page)).toBe(true);
      }
      if (status !== 'canceled') {
        sub.status = 'active';
        expect((await webhook(s, sessionId)).status).toBe(200);
        expect(await works(s, await taken(s, page))).toBe(true);
        expect(s.stripe.refunds).toEqual([]);
      }
    });

    it('retries a mismatched service without granting or refunding either purchase', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      const { sessionId, id } = await payAt(s, page);
      const sub = s.stripe.subscriptions.get('sub_1');
      sub.metadata.service = tag === 'spb' ? 'spp' : 'spb';
      await expect(webhook(s, sessionId)).rejects.toThrow(/subscription/);
      expect((await stripeEvent(s, 'invoice.paid', { customer: sub.customer, subscription: sub.id })).status).toBe(200);
      expect((await stripeEvent(s, 'customer.subscription.updated', sub)).status).toBe(200);
      expect(sub.status).toBe('active');
      expect(await rows('SELECT * FROM renewal_notices')).toEqual([]);
      expect(await rows('SELECT * FROM entitlements')).toEqual([]);
      expect(s.stripe.refunds).toEqual([]);
      expect((await purchase(id)).outcome).toBe('attaching');
      sub.metadata.service = tag;
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect(await works(s, await taken(s, page))).toBe(true);
    });

    it('a repeat, or two at once, leaves the credential the journal collected', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      const { sessionId, id } = await payAt(s, page);
      const both = await Promise.all([webhook(s, sessionId), webhook(s, sessionId)]);
      if (both.some((response) => response.status !== 200)) expect((await webhook(s, sessionId)).status).toBe(200);
      expect((await purchase(id)).outcome).toBe('attached');
      expect(s.stripe.refunds).toEqual([]);
      const token = await taken(s, page);
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect(await works(s, token)).toBe(true);
      expect(await held()).toHaveLength(1);
      expect(confirmations(s, BUYER)).toHaveLength(1);
      expect(await rowCount('accounts')).toBe(1);
    });

    it('a delivery that read the purchase before another bound it refunds nothing', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      const { sessionId, id } = await payAt(s, page);
      await interrupted(s, sessionId);
      const bound = await purchase(id);
      expect(bound).toMatchObject({ outcome: 'attaching' });
      // The slower one still holds the row as it was, and tries to bind with its own credential.
      const stale = { ...bound, binding_token_hash: null };
      expect(await bindGuestPurchase(workerEnv.DB, stale, {
        tokenHash: await hashWithPepper('slower', s.env), nowMs: Date.now(), payloadEncrypted: 'slower',
      }).catch(() => false)).toBe(false);
      expect((await held())[0].token_hash).toBe(bound.binding_token_hash);
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect(await purchase(id)).toMatchObject({ outcome: 'attached' });
      expect(await works(s, await taken(s, page))).toBe(true);
    });

    it('the journal hears nothing from a purchase that is bound and not yet on record', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      const { sessionId, id } = await payAt(s, page);
      await interrupted(s, sessionId);
      expect(await held()).toHaveLength(1);
      expect(await nothingYet(s, page)).toBe(true);
      expect((await purchase(id)).handoff_consumed_at).toBeNull();
    });

    it('the journal hears nothing when the purchase is bound between the reads of one poll', async () => {
      const s = await scene({}, tag);
      const page = await open(s);
      const { sessionId, id } = await payAt(s, page);
      const real = s.env.DB;
      let met = 0;
      s.env.DB = new Proxy(real, { get(target, key) {
        const value = target[key];
        if (key === 'prepare' && !met) {
          return (sql) => (/FROM (guest_purchases|service_handoffs)\b/.test(sql)
            ? { bind: (...values) => ({ first: async () => {
              const row = await target.prepare(sql).bind(...values).first();
              if (!met) {
                met = 1;
                await interrupted(s, sessionId);
              }
              return row;
            } }) }
            : target.prepare(sql));
        }
        return typeof value === 'function' ? value.bind(target) : value;
      } });
      expect(await nothingYet(s, page)).toBe(true);
      s.env.DB = real;
      expect(met).toBe(1);
      expect(await rows('SELECT consumed_at FROM service_handoffs')).toEqual([{ consumed_at: null }]);
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect(await works(s, await taken(s, page))).toBe(true);
      expect((await purchase(id)).handoff_consumed_at).toBeTruthy();
      expect((await paidPage(s, id)).state).toBe('paid');
    });

    it('is refunded, all of it taken off, when the sign-in is covered or closing before a retry', async () => {
      for (const change of ['paid', 'scout', 'closing']) {
        await resetDb();
        const s = await scene({}, tag);
        const accountId = await signedUp(s, BUYER);
        const page = await open(s);
        const { sessionId, id } = await payAt(s, page);
        await interrupted(s, sessionId);
        if (change === 'paid') await seedEntitlement({ accountId: accountId, service: hosted, ...paid });
        if (change === 'scout') await seedScoutApplication({ accountId: accountId, status: 'approved', approved_at: 1_000 });
        if (change === 'closing') await closeSignIn(accountId);
        expect((await webhook(s, sessionId)).status).toBe(200);
        expect(await purchase(id)).toMatchObject({ outcome: 'refunded', refund_reason: change === 'closing' ? 'other' : 'covered' });
        expect(await held()).toEqual([]);
        expect(await rows('SELECT * FROM service_handoffs')).toEqual([]);
        expect(await rows('SELECT * FROM stripe_customers')).toEqual([]);
        if (change === 'paid') {
          expect(await rows('SELECT source_ref FROM entitlements WHERE account_id = ?', accountId)).toEqual([{ source_ref: 'sub_theirs' }]);
        }
      }
    });

    it('is refunded when the subscription on record turns out to be another one', async () => {
      const s = await scene({}, tag);
      const { sessionId, id } = await payAt(s, await open(s));
      // Another subscription takes the record on the sign-in as soon as this one is written there.
      for (const when of ['INSERT', 'UPDATE']) {
        await db(`CREATE TRIGGER theirs_${when} AFTER ${when} ON entitlements WHEN NEW.source_ref = 'sub_1'
          BEGIN UPDATE entitlements SET source_ref = 'sub_theirs' WHERE account_id = NEW.account_id AND service = NEW.service; END`);
      }
      try {
        expect((await webhook(s, sessionId)).status).toBe(200);
      } finally {
        await db('DROP TRIGGER theirs_INSERT');
        await db('DROP TRIGGER theirs_UPDATE');
      }
      expect(await purchase(id)).toMatchObject({ outcome: 'refunded', refund_reason: 'covered' });
      expect(await held()).toEqual([]);
      expect(await rows('SELECT status, source_ref FROM entitlements WHERE service = ?', hosted)).toEqual([{ status: 'active', source_ref: 'sub_theirs' }]);
    });

    it('is refunded when someone else gets the journal between the check and the write', async () => {
      const s = await scene({}, tag);
      const { sessionId, id } = await payAt(s, await open(s));
      const other = await signedUp(s, 'other@example.com');
      // Theirs appears as soon as this purchase's sign-in is on its record, before anything is bound.
      await db(`CREATE TRIGGER theirs_first AFTER UPDATE OF account_id ON guest_purchases WHEN NEW.account_id IS NOT NULL
        BEGIN INSERT OR IGNORE INTO ${bindings} (account_id, instance_id, token_hash, created_at, last_seen_at)
          VALUES ('${other}', '${s.home.instanceId}', 'theirs', 1, 1); END`);
      try {
        // It stops after the refusal is recorded and before any money moves, and a retry finishes it.
        s.stripe.failRefunds = 1;
        await expect(webhook(s, sessionId)).rejects.toThrow();
        expect(await purchase(id)).toMatchObject({ outcome: 'refunding', binding_token_hash: null });
        expect((await webhook(s, sessionId)).status).toBe(200);
      } finally {
        await db('DROP TRIGGER theirs_first');
      }
      expect(await purchase(id)).toMatchObject({ outcome: 'refunded', refund_reason: 'other' });
      expect(s.stripe.refunds).toEqual(['ch_sub_1']);
      expect((await held()).map((row) => row.token_hash)).toEqual(['theirs']);
      expect(await accountFor(s, BUYER)).toBeNull();
    });

    it('nothing stays on when a slower delivery records the subscription after the refund', async () => {
      for (const at of ['refunded', 'refunding']) {
        await resetDb();
        const s = await scene({}, tag);
        const accountId = await signedUp(s, BUYER);
        const { sessionId, id } = await payAt(s, await open(s));
        await interrupted(s, sessionId);
        await seedScoutApplication({ accountId, status: 'approved', approved_at: 1_000 });
        expect((await webhook(s, sessionId)).status).toBe(200);
        expect(await purchase(id)).toMatchObject({ outcome: 'refunded' });
        await db("DELETE FROM scout_applications WHERE account_id = ?", accountId);
        // The slower one had read the purchase before, and writes what it was about to. It can't bind:
        // that is refused once a refund has begun.
        await db("INSERT INTO stripe_customers (account_id, stripe_customer_id, created_at) VALUES (?, 'cus_1', 1)", accountId);
        await db('DELETE FROM entitlements');
        await seedEntitlement({ accountId, service: hosted, status: 'active', source: 'stripe', sourceRef: 'sub_1' });
        if (at === 'refunding') {
          await db("UPDATE guest_purchases SET outcome = 'refunding', refund_mailed_at = NULL WHERE id = ?", id);
          await sweepGuestPurchases(s.env, { nowMs: Date.now() });
        } else {
          expect((await webhook(s, sessionId)).status).toBe(200);
        }
        expect((await purchase(id)).outcome).toBe('refunded');
        expect(await held()).toEqual([]);
        expect(await rows('SELECT status FROM entitlements WHERE service = ?', hosted)).toEqual([{ status: 'lapsed' }]);
        expect(await rows('SELECT * FROM stripe_customers')).toEqual([]);
        expect(s.stripe.refunds).toEqual(['ch_sub_1']);
      }
    });

    it('takes off what it recorded when the refund finished while it was recording it', async () => {
      const s = await scene({}, tag);
      const { sessionId, id } = await payAt(s, await open(s));
      for (const when of ['INSERT', 'UPDATE']) {
        await db(`CREATE TRIGGER returned_${when} AFTER ${when} ON entitlements WHEN NEW.source_ref = 'sub_1'
          BEGIN UPDATE guest_purchases SET outcome = 'refunded', refunded_at = 1, refund_mailed_at = 1; END`);
      }
      try {
        expect((await webhook(s, sessionId)).status).toBe(200);
      } finally {
        await db('DROP TRIGGER returned_INSERT');
        await db('DROP TRIGGER returned_UPDATE');
      }
      expect((await purchase(id)).outcome).toBe('refunded');
      expect(await held()).toEqual([]);
      expect(await rows('SELECT * FROM entitlements WHERE source_ref IS NOT NULL')).toEqual([]);
      expect(await rows('SELECT * FROM stripe_customers')).toEqual([]);
    });

    it('the end of a subscription returned here leaves one the sign-in pays for itself', async () => {
      const s = await scene({}, tag);
      const accountId = await signedUp(s, BUYER);
      const { sessionId, id } = await payAt(s, await open(s));
      await interrupted(s, sessionId);
      // They pay from the sign-in, for another journal, before the retry.
      await holds(accountId, 'another');
      await seedEntitlement({ accountId, service: hosted, ...paid });
      // Stripe reports the end while the customer is still on the sign-in.
      s.stripe.subscriptions.get('sub_1').status = 'canceled';
      expect((await stripeEvent(s, 'customer.subscription.deleted', s.stripe.subscriptions.get('sub_1'))).status).toBe(200);
      const theirs = async () => ({
        paid: await rows('SELECT status, source_ref FROM entitlements WHERE service = ?', hosted),
        held: (await held()).filter((row) => row.instance_id === 'another'),
      });
      const kept = await theirs();
      expect(kept.paid).toEqual([{ status: 'active', source_ref: 'sub_theirs' }]);
      expect(kept.held).toHaveLength(1);
      if (tag === 'spb') expect(kept.held[0].lapsed_at).toBeNull();
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect((await purchase(id)).outcome).toBe('refunded');
      expect(await theirs()).toEqual(kept);
    });

    it('the journal hears nothing while the sign-in is not served', async () => {
      const s = await scene({}, tag);
      const bought = await buy(s);
      await db("UPDATE entitlements SET status = 'lapsed', source_ref = NULL WHERE service = ?", hosted);
      expect(await nothingYet(s, bought.page)).toBe(true);
      expect((await purchase(bought.id)).handoff_consumed_at).toBeNull();
      await db("UPDATE entitlements SET status = 'active', source_ref = 'sub_1' WHERE service = ?", hosted);
      expect(await works(s, await taken(s, bought.page))).toBe(true);
    });

    it('a refund leaves a binding whose credential was replaced since', async () => {
      const s = await scene({}, tag);
      const accountId = await signedUp(s, BUYER);
      const { sessionId, id } = await payAt(s, await open(s));
      await interrupted(s, sessionId);
      await db(`UPDATE ${bindings} SET token_hash = 'replaced' WHERE account_id = ?`, accountId);
      await seedEntitlement({ accountId: accountId, service: hosted, ...paid });
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect((await purchase(id)).outcome).toBe('refunded');
      expect((await held()).map((row) => row.token_hash)).toEqual(['replaced']);
    });

    it('knows the sign-in it made after a crash, and never takes another for its own', async () => {
      const s = await scene({}, tag);
      const { sessionId, id } = await payAt(s, await open(s));
      await interrupted(s, sessionId);
      const made = (await purchase(id)).account_id;
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect(await purchase(id)).toMatchObject({ account_id: made, created_account: 1, outcome: 'attached' });

      // It died after noting the sign-in it was about to make, and someone made theirs meanwhile.
      await resetDb();
      const t = await scene({}, tag);
      const bought = await payAt(t, await open(t));
      const theirs = await signedUp(t, BUYER, paid);
      await db(`UPDATE guest_purchases SET outcome = 'attaching', account_id = 'never-made', created_account = 1,
        subscription_ref = 'sub_1', stripe_customer_id = 'cus_1', email_hash = ?, email_encrypted = (SELECT address_encrypted FROM account_emails WHERE account_id = ?)
        WHERE id = ?`, await hashWithPepper(BUYER, t.env), theirs, bought.id);
      expect((await webhook(t, bought.sessionId)).status).toBe(200);
      expect(await purchase(bought.id)).toMatchObject({ account_id: theirs, created_account: 0, outcome: 'refunded' });
      expect(await rows('SELECT id FROM accounts')).toEqual([{ id: theirs }]);
    });

    it('a payment after the wait turns on from a sign-in, with nothing more to pay', async () => {
      const s = await scene({}, tag);
      const { sessionId, id, cookie, page } = await payAt(s, await open(s));
      vi.useFakeTimers({ toFake: ['Date'], now: Date.now() + 40 * MINUTE });
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect(await purchase(id)).toMatchObject({ outcome: 'attached' });
      expect((await paidPage(s, id, cookie)).state).toBe('late');
      expect((await askOnce(s, page.nonce)).status).toBe(410);
      expect((await open(s)).response.headers.get('Location')).toContain('next_sig=');
      const session = await seedSession(await accountFor(s, BUYER), { testEnv: s.env });
      const mine = await open(s, { cookie: session.cookie });
      expect(mine.pays).toBe(false);
      const allowed = await post(s, `${enable}/confirm`, { ...mine.fields, data_ack: 'yes', action: 'allow' }, session.cookie);
      expect(allowed.status).toBe(200);
      expect(await works(s, await taken(s, mine))).toBe(true);
      expect(s.stripe.creates).toHaveLength(1);
    });

    it('a journal polling through a failed read hears "nothing yet"', async () => {
      const s = await scene({}, tag);
      const bought = await buy(s);
      const real = s.env.DB;
      s.env.DB = new Proxy(real, { get: (target, key) => (key === 'prepare' ? () => { throw new Error('D1_ERROR'); } : target[key]) });
      expect((await askOnce(s, bought.page.nonce)).status).toBe(204);
      s.env.DB = real;
      expect(await works(s, await taken(s, bought.page))).toBe(true);
    });

    it('switched off again, an open checkout still settles, is collected and can be corrected', async () => {
      const s = await scene({}, tag);
      const { sessionId, id, cookie, page } = await payAt(s, await open(s));
      s.env.GUEST_CHECKOUT = '';
      expect((await webhook(s, sessionId)).status).toBe(200);
      const token = await taken(s, page);
      expect((await correct(s, { id, cookie }, 'right@example.com')).state).toBe('paid');
      expect(await works(s, token)).toBe(true);
    });
  });
});

async function stripeEvent(s, type, object) {
  const raw = JSON.stringify({ type, data: { object } });
  return send(s, '/stripe/webhook', {
    method: 'POST', headers: { 'Stripe-Signature': await signStripeWebhook(raw, s.env.STRIPE_WEBHOOK_SECRET) }, body: raw,
  });
}

const recordEnd = (accountId, service) => db(
  `INSERT INTO subscription_withdrawals (subscription_ref, account_id, service, purchased_at, submitted_at)
   VALUES ('sub_1', ?, ?, 1, 2)`, accountId, service);

const closeSignIn = (accountId) => db(
  `INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at)
   VALUES (?, ?, 'requested', 1, 2)`,
  `closing-${accountId}`, accountId,
);

describe('correcting the address on confidential processing', () => {
  const RIGHT = 'right@example.com';
  beforeEach(async () => {
    await resetDb();
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });
  const held = () => rows('SELECT account_id, instance_id, token_hash FROM spp_bindings ORDER BY instance_id');

  it('moves it with its credential, collected before or after', async () => {
    for (const first of ['collect', 'correct']) {
      await resetDb();
      const s = await scene({}, 'spp');
      const bought = await buy(s);
      let token = first === 'collect' ? SERVICES.spp.credential(await (await askOnce(s, bought.page.nonce)).json()) : '';
      const answered = await correct(s, bought, RIGHT);
      expect(answered.html).toContain(RIGHT);
      const right = await accountFor(s, RIGHT);
      if (!token) {
        const answer = await (await askOnce(s, bought.page.nonce)).json();
        expect(answer.account_id).toBe(right);
        token = answer.credential;
      }
      expect((await askOnce(s, bought.page.nonce)).status).toBe(410);
      expect(await SERVICES.spp.works(s, token)).toBe(true);
      expect((await held()).map((row) => row.account_id)).toEqual([right]);
      expect(await accountFor(s, BUYER)).toBeNull();
      expect(confirmations(s, RIGHT)).toHaveLength(1);
    }
  });

  it('is refunded, with that sign-in as it was, when it is covered or lists another journal', async () => {
    for (const target of ['covered', 'another journal']) {
      await resetDb();
      const s = await scene({}, 'spp');
      const bought = await buy(s);
      const token = SERVICES.spp.credential(await (await askOnce(s, bought.page.nonce)).json());
      const { accountId } = await seedAccount({ email: RIGHT, testEnv: s.env });
      await db("INSERT INTO spp_bindings (account_id, instance_id, token_hash, created_at, last_seen_at) VALUES (?, 'another', 'theirs', 1, 1)", accountId);
      await seedEntitlement({ accountId: accountId,
        service: 'spp_hosted', source: 'stripe', ...(target === 'covered' ? { status: 'active', sourceRef: 'sub_theirs' } : { status: 'lapsed', sourceRef: null }),
      });
      const before = await rows('SELECT * FROM entitlements WHERE account_id = ?', accountId);
      expect((await correct(s, bought, RIGHT)).state).toBe('refunded');
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'refunded', refund_reason: target === 'covered' ? 'covered' : 'other' });
      expect(await SERVICES.spp.works(s, token)).toBe(false);
      expect(await held()).toEqual([{ account_id: accountId, instance_id: 'another', token_hash: 'theirs' }]);
      expect(await rows('SELECT * FROM entitlements WHERE account_id = ?', accountId)).toEqual(before);
    }
  });

  it('changes nothing once it is ending: a cancel at Stripe, or one on record here', async () => {
    for (const end of ['cancel', 'record']) {
      await resetDb();
      const s = await scene({}, 'spp');
      const bought = await buy(s);
      if (end === 'cancel') s.stripe.subscriptions.get('sub_1').cancel_at_period_end = true;
      else await recordEnd(await accountFor(s, BUYER), 'spp_hosted');
      const before = await held();
      // Submit the form the buyer had open before the end was recorded.
      expect((await move(s, bought.cookie, RIGHT)).status).toBe(409);
      expect(await held()).toEqual(before);
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'attached', moves: 0 });
      expect(await accountFor(s, RIGHT)).toBeNull();
      expect(s.stripe.refunds).toEqual([]);
    }
  });

  it('never deletes a sign-in another purchase is on its way to', async () => {
    const s = await scene({}, 'spp');
    const first = await buy(s);
    const made = await accountFor(s, BUYER);
    // Another payment with the first address has chosen the sign-in and bound nothing yet.
    await db(`INSERT INTO guest_purchases (id, handoff_hash, handoff_expires_at, browser_token_hash, instance_id,
        consent_acked_at, consent_disclosure_version, created_at, outcome, account_id, service)
      VALUES ('waiting', 'other', ?, 'b', 'elsewhere', 1, 'v', ?, 'attaching', ?, 'spb')`, Date.now() + HOUR_MS, Date.now(), made);
    expect((await correct(s, first, RIGHT)).html).toContain(RIGHT);
    expect((await held()).map((row) => row.account_id)).toEqual([await accountFor(s, RIGHT)]);
    expect(await accountFor(s, BUYER)).toBe(made);
    expect(await rows('SELECT id FROM accounts WHERE id = ?', made)).toHaveLength(1);
  });

  it('two bought with one mistyped address: correcting one never strands the other', async () => {
    // The other payment settles at each point where the first one's old sign-in is about to go.
    for (const point of ['before it is deleted', 'after it was chosen']) {
      await resetDb();
      const s = await scene({}, 'spp');
      const first = await buy(s);
      const made = await accountFor(s, BUYER);
      const other = turningOn(s, 'spb');
      const page = await open(other);
      const sessionId = sessionOf(await pay(other, page));
      s.stripe.pay(sessionId);
      const id = boughtId(s, sessionId);
      const real = s.env.DB;
      let met = 0;
      const instead = (name, wrap) => new Proxy(real, { get(target, key) {
        const value = target[key];
        if (key === name) return wrap(target);
        return typeof value === 'function' ? value.bind(target) : value;
      } });
      if (point === 'before it is deleted') {
        // Its records have moved, and the batch that deletes the old sign-in is next.
        s.env.DB = instead('batch', (target) => async (statements) => {
          if (!met && (await rows('SELECT account_id FROM spp_bindings'))[0]?.account_id !== made) {
            met = 1;
            await db(`UPDATE guest_purchases SET outcome = 'attaching', account_id = ?, subscription_ref = 'sub_2',
              stripe_customer_id = 'cus_2', email_hash = ?, email_encrypted = (SELECT address_encrypted FROM account_emails WHERE account_id = ?)
              WHERE id = ?`, made, await hashWithPepper(BUYER, s.env), made, id);
          }
          return target.batch(statements);
        });
        await correct(s, first, RIGHT);
        s.env.DB = real;
      } else {
        // The other payment has read the sign-in and is about to note it.
        const leave = async () => {
          await db("UPDATE guest_purchases SET outcome = 'refunded', account_id = NULL WHERE id = ?", first.id);
          await db('DELETE FROM spp_bindings');
          await db('DELETE FROM stripe_customers');
          await db('DELETE FROM entitlements WHERE account_id = ?', made);
          expect(await deleteUnusedAccount(workerEnv.DB, made)).toBe(true);
        };
        s.env.DB = instead('prepare', (target) => (sql) => {
          if (met || !/^UPDATE guest_purchases SET account_id/.test(sql)) return target.prepare(sql);
          met = 1;
          return { bind: (...values) => ({ run: async () => { await leave(); return target.prepare(sql).bind(...values).run(); } }) };
        });
        await expect(webhook(other, sessionId)).rejects.toThrow('guest sign-in went away');
        s.env.DB = real;
      }
      expect(met).toBe(1);
      expect(await rows('SELECT id FROM accounts WHERE primary_email_id IS NULL')).toEqual([]);
      expect((await webhook(other, sessionId)).status).toBe(200);
      expect(await purchase(id)).toMatchObject({ outcome: 'attached' });
      expect((await purchase(id)).account_id).toBe(await accountFor(s, BUYER));
      expect((await askOnce(other, page.nonce)).status).toBe(200);
      expect(s.stripe.refunds).toEqual([]);
    }
  });

  it('two bought with one mistyped address: the other never follows a sign-in to its corrected address', async () => {
    const s = await scene({}, 'spb');
    const first = await buy(s);
    const made = await accountFor(s, BUYER);
    const other = turningOn(s, 'spp');
    const sessionId = sessionOf(await pay(other, await open(other)));
    s.stripe.pay(sessionId);
    const real = s.env.DB;
    let met = 0;
    // The other payment has read the sign-in and is about to note it when that sign-in's address changes.
    s.env.DB = new Proxy(real, { get(target, key) {
      const value = target[key];
      if (key === 'prepare') {
        return (sql) => {
          if (met || !/^UPDATE guest_purchases SET account_id/.test(sql)) return target.prepare(sql);
          met = 1;
          return { bind: (...values) => ({ run: async () => {
            await correct(s, first, RIGHT);
            return target.prepare(sql).bind(...values).run();
          } }) };
        };
      }
      return typeof value === 'function' ? value.bind(target) : value;
    } });
    await expect(webhook(other, sessionId)).rejects.toThrow('guest sign-in went away');
    s.env.DB = real;
    expect(await accountFor(s, RIGHT)).toBe(made);
    expect((await webhook(other, sessionId)).status).toBe(200);
    const row = await purchase(boughtId(s, sessionId));
    expect(row).toMatchObject({ outcome: 'attached', account_id: await accountFor(s, BUYER) });
    expect(row.account_id).not.toBe(made);
  });

  it('moves nothing onto a sign-in that no longer has the corrected address', async () => {
    for (const tag of ['sme', 'spp']) {
      await resetDb();
      const s = await scene({}, tag);
      const bought = await buy(s);
      const { accountId } = await seedAccount({ email: RIGHT, testEnv: s.env });
      await claimGuestMove(workerEnv.DB, {
        id: bought.id, emailEncrypted: 'sealed', emailHash: await hashWithPepper(RIGHT, s.env), nowMs: Date.now(),
      });
      await db("UPDATE account_emails SET address_lower_hash = 'changed' WHERE account_id = ?", accountId);
      const before = await purchase(bought.id);
      await moveGuestPurchaseRecords(workerEnv.DB, before, { toAccountId: accountId, nowMs: Date.now() });
      expect(await purchase(bought.id)).toEqual(before);
      expect(await rows('SELECT account_id FROM stripe_customers')).toEqual([{ account_id: before.account_id }]);
    }
  });

  it('says a correction is made only once it is', async () => {
    const s = await scene({}, 'spp');
    const bought = await buy(s);
    s.stripe.subReads = [false];
    expect((await correct(s, bought, RIGHT)).response.headers.get('Location')).toBe(`/enable/spp/paid?p=${bought.id}`);
    const waiting = (await paidPage(s, bought.id, bought.cookie)).html;
    expect(waiting).toContain('check this page again');
    expect(waiting).toContain(BUYER);
    expect(waiting).not.toContain(RIGHT);
    expect(waiting).not.toContain('email changed');
    // It ends before the schedule gets to it, so nothing changes, and nothing had said it would.
    s.stripe.subscriptions.get('sub_1').cancel_at_period_end = true;
    await sweepGuestPurchases(s.env, { nowMs: later() });
    expect(await purchase(bought.id)).toMatchObject({ outcome: 'attached', moves: 0 });
  });

  it('finishes in the schedule when it was interrupted, and refunds if a journal turned up there meanwhile', async () => {
    const s = await scene({}, 'spp');
    const bought = await buy(s);
    s.stripe.subReads.push(false);
    await correct(s, bought, RIGHT);
    expect((await purchase(bought.id)).outcome).toBe('moving');
    const { accountId } = await seedAccount({ email: RIGHT, testEnv: s.env });
    await db("INSERT INTO spp_bindings (account_id, instance_id, token_hash, created_at, last_seen_at) VALUES (?, 'another', 'theirs', 1, 1)", accountId);
    await sweepGuestPurchases(s.env, { nowMs: later() });
    expect(await purchase(bought.id)).toMatchObject({ outcome: 'refunded', refund_reason: 'other' });
    expect((await held()).map((row) => row.token_hash)).toEqual(['theirs']);
  });
});

describe('going back to the page after paying', () => {
  beforeEach(resetDb);
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  // Taps pay, and comes back once the journal has stopped waiting.
  const tapped = async (s) => {
    const nonce = nextNonce();
    const proof = await proofFor(s, nonce);
    const sessionId = sessionOf(await pay(s, await open(s, { nonce, proof })));
    vi.useFakeTimers({ toFake: ['Date'], now: Date.now() + 16 * MINUTE });
    return { sessionId, back: () => open(s, { nonce, proof }) };
  };

  it('says no charge was made only when none was, before we have heard and after a refund', async () => {
    const s = await scene({}, 'spp');
    const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
    await seedEntitlement({ accountId, service: 'spp_hosted', status: 'active', source: 'stripe', sourceRef: 'sub_theirs' });
    const { sessionId, back } = await tapped(s);
    const id = boughtId(s, sessionId);
    s.stripe.pay(sessionId);
    expect((await purchase(id)).outcome).toBe('');
    expect((await back()).response.headers.get('Location')).toBe(`/enable/spp/paid?p=${id}`);
    expect((await webhook(s, sessionId)).status).toBe(200);
    expect((await purchase(id)).outcome).toBe('refunded');
    expect((await back()).response.headers.get('Location')).toBe(`/enable/spp/paid?p=${id}`);
  });

  it('closes a checkout nobody paid, and claims nothing while Stripe can\'t be asked', async () => {
    const s = await scene({}, 'spp');
    const { sessionId, back } = await tapped(s);
    const fetchNow = globalThis.fetch;
    vi.stubGlobal('fetch', async () => new Response('{}', { status: 500 }));
    const unknown = await back();
    expect(unknown.response.status).toBe(503);
    expect(unknown.html).not.toContain('no charge made');
    vi.stubGlobal('fetch', fetchNow);
    expect((await back()).response.headers.get('Location')).toContain('/stopped');
    expect(s.stripe.sessions.get(sessionId).status).toBe('expired');
  });
});

describe('confidential processing on a sign-in that lists another journal', () => {
  beforeEach(async () => {
    await resetDb();
  });
  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it('is refunded, and the other journal stays listed', async () => {
    const s = await scene({}, 'spp');
    const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
    await seedEntitlement({ accountId: accountId, service: 'spp_hosted', status: 'lapsed', source: 'stripe', sourceRef: null });
    await db("INSERT INTO spp_bindings (account_id, instance_id, token_hash, created_at, last_seen_at) VALUES (?, 'another', 'theirs', 1, 1)", accountId);
    const bought = await buy(s);
    expect(await purchase(bought.id)).toMatchObject({ outcome: 'refunded', refund_reason: 'other' });
    expect(await rows('SELECT instance_id FROM spp_bindings')).toEqual([{ instance_id: 'another' }]);
    expect(refundMail(s, BUYER)[0].text).toContain('already has another journal on it for confidential processing');
  });

  it('refuses a form without the acknowledgement, and shows what the plan covers', async () => {
    const s = await scene({}, 'spp');
    const page = await open(s);
    expect(page.html).toContain('data-plan-terms');
    expect((await pay(s, page, { data_ack: '' })).status).toBe(400);
    expect(s.stripe.creates).toHaveLength(0);
    await pay(s, page);
    expect(s.stripe.creates[0].get('custom_text[after_submit][message]')).toBeTruthy();
  });
});

// An earlier check usually stops these cases, so each statement is asked directly: it must hold by
// itself when something changes in between.
describe('what the writes themselves refuse', () => {
  beforeEach(async () => {
    await resetDb();
  });
  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  // A purchase decided and given a sign-in, with nothing bound yet.
  async function undecided(tag) {
    const s = await scene({}, tag);
    const page = await open(s);
    const sessionId = sessionOf(await pay(s, page));
    s.stripe.pay(sessionId);
    const id = boughtId(s, sessionId);
    const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
    await db(`UPDATE guest_purchases SET outcome = 'attaching', account_id = ?, subscription_ref = 'sub_1',
      stripe_customer_id = 'cus_1', email_hash = ? WHERE id = ?`, accountId, await hashWithPepper(BUYER, s.env), id);
    return { s, id, accountId, instanceId: s.home.instanceId };
  }
  const bindAs = async (id, tokenHash = 'mine') => bindGuestPurchase(workerEnv.DB, await purchase(id), {
    tokenHash, nowMs: Date.now(), payloadEncrypted: 'sealed',
  }).catch(() => false);

  const HELD = {
    'another sign-in has the journal': async ({ tag, instanceId }) => {
      const other = await seedAccount({ email: 'other@example.com' });
      await db(`INSERT INTO ${tag}_bindings (account_id, instance_id, token_hash, created_at, last_seen_at) VALUES (?, ?, 'theirs', 1, 1)`, other.accountId, instanceId);
    },
    'the sign-in itself has the journal': ({ tag, accountId, instanceId }) => db(
      `INSERT INTO ${tag}_bindings (account_id, instance_id, token_hash, created_at, last_seen_at) VALUES (?, ?, 'theirs', 1, 1)`, accountId, instanceId),
    'the sign-in is closing': ({ accountId }) => closeSignIn(accountId),
    'the refund has begun': ({ id }) => db("UPDATE guest_purchases SET outcome = 'refunding' WHERE id = ?", id),
  };
  const ONLY = {
    spp: {
      'the sign-in has another journal': ({ accountId }) => db(
        "INSERT INTO spp_bindings (account_id, instance_id, token_hash, created_at, last_seen_at) VALUES (?, 'another', 'theirs', 1, 1)", accountId),
    },
    spb: {
      'a closed sign-in\'s copy is kept': ({ instanceId }) => db(
        `INSERT INTO spb_closure_backups (id, operation_id, instance_id, prefix, mailbox_hashes, available_until)
         VALUES ('kept', 'op', ?, 'users/gone/', '[]', ?)`, instanceId, Date.now() + HOUR_MS),
      'its storage place changed': ({ accountId, instanceId }) => db(
        "INSERT INTO spb_enrollments (account_id, instance_id, repository_generation) VALUES (?, ?, 'newer')", accountId, instanceId),
      'its copy is being deleted': ({ accountId, instanceId }) => db(
        `INSERT INTO spb_erasures (id, account_id, instance_id, binding_created_at, method, accepted_at, safe_after)
         VALUES ('erasing', ?, ?, 1, 'lapse', 1, 1)`, accountId, instanceId),
    },
  };
  const cases = ['spp', 'spb'].flatMap((tag) => Object.entries({ ...HELD, ...ONLY[tag] }).map(([name, arrange]) => [tag, name, arrange]));

  it.each(cases)('%s binds nothing when %s', async (tag, _name, arrange) => {
    const at = await undecided(tag);
    await arrange({ ...at, tag });
    const before = await rows(`SELECT * FROM ${tag}_bindings`);
    expect(await bindAs(at.id)).toBe(false);
    expect(await rows(`SELECT * FROM ${tag}_bindings`)).toEqual(before);
    expect(await rowCount('service_handoffs')).toBe(0);
    expect((await purchase(at.id)).binding_token_hash).toBeNull();
  });

  it.each(['spp', 'spb'])('%s binds once, and is collected only once it is attached', async (tag) => {
    const { id } = await undecided(tag);
    expect(await bindAs(id)).toBe(true);
    await db(`DELETE FROM ${tag}_bindings`);
    await db('DELETE FROM service_handoffs');
    expect(await bindAs(id, 'again')).toBe(false);
    expect(await rowCount(`${tag}_bindings`)).toBe(0);
    expect((await purchase(id)).binding_token_hash).toBe('mine');
  });

  it.each(['spp', 'spb'])('%s is not collected before it is attached', async (tag) => {
    const { id } = await undecided(tag);
    await bindAs(id);
    expect(await collectGuestAnswer(workerEnv.DB, await purchase(id), { nowMs: Date.now() })).toBeNull();
    await db("UPDATE guest_purchases SET outcome = 'attached' WHERE id = ?", id);
    expect(await collectGuestAnswer(workerEnv.DB, await purchase(id), { nowMs: Date.now() })).toBeTruthy();
    expect(await collectGuestAnswer(workerEnv.DB, await purchase(id), { nowMs: Date.now() })).toBeNull();
  });

  it('processing moves nothing onto a sign-in that got another journal meanwhile', async () => {
    const s = await scene({}, 'spp');
    const { id } = await buy(s);
    const { accountId } = await seedAccount({ email: 'right@example.com', testEnv: s.env });
    await claimGuestMove(workerEnv.DB, { id, emailEncrypted: 'sealed', emailHash: 'right', nowMs: Date.now() });
    await db("INSERT INTO spp_bindings (account_id, instance_id, token_hash, created_at, last_seen_at) VALUES (?, 'another', 'theirs', 1, 1)", accountId);
    await moveGuestPurchaseRecords(workerEnv.DB, await purchase(id), { toAccountId: accountId, nowMs: Date.now() });
    expect(await purchase(id)).toMatchObject({ outcome: 'moving', moves: 0 });
    expect(await rows('SELECT instance_id FROM spp_bindings WHERE account_id = ?', accountId)).toEqual([{ instance_id: 'another' }]);
  });
});

describe('encrypted backup bought without signing in', () => {
  const RIGHT = 'right@example.com';
  const { credential, works } = SERVICES.spb;
  const held = () => rows('SELECT account_id, instance_id, token_hash, lapsed_at FROM spb_bindings ORDER BY account_id, instance_id');
  const enrollments = () => rows('SELECT * FROM spb_enrollments ORDER BY account_id, instance_id');
  const collect = async (s, bought) => (await askOnce(s, bought.page.nonce)).json();
  const seedBackup = (accountId, instanceId, lapsedAt = null) => db(
    "INSERT INTO spb_bindings (account_id, instance_id, token_hash, created_at, last_seen_at, lapsed_at) VALUES (?, ?, ?, 1, 1, ?)",
    accountId, instanceId, `other-${instanceId}`, lapsedAt);
  const lapsed = { service: 'spb_hosted', status: 'lapsed', source: 'stripe', sourceRef: null };

  beforeEach(async () => {
    await resetDb();
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it('a restore still needs the sign-in, and a kept copy of the journal is somebody\'s', async () => {
    const s = await scene({}, 'spb');
    const page = await open(s);
    const nonce = nextNonce();
    expect((await send(s, `/enable/backup?${new URLSearchParams({ nonce, intent: 'reconnect' })}`)).status).toBe(303);
    await db(`INSERT INTO spb_closure_backups (id, operation_id, instance_id, prefix, mailbox_hashes, available_until)
      VALUES ('kept', 'op', ?, 'users/gone/', '[]', ?)`, s.home.instanceId, Date.now() + HOUR_MS);
    expect((await open(s)).response.headers.get('Location')).toContain('next_sig=');
    expect((await pay(s, page)).headers.get('Location')).toContain('next_sig=');
    expect(s.stripe.creates).toHaveLength(0);
  });

  it('uses the current storage place when an earlier copy was deleted', async () => {
    const s = await scene({}, 'spb');
    const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
    await db("INSERT INTO spb_enrollments (account_id, instance_id, first_enrolled_at, repository_generation) VALUES (?, ?, 5, 'gen')", accountId, s.home.instanceId);
    const answer = await collect(s, await buy(s));
    expect(answer).toMatchObject({ account_id: accountId, prefix: `users/${accountId}/repositories/gen/`, broker_endpoint: 'https://services.solstone.app' });
    expect(await enrollments()).toEqual([{ account_id: accountId, instance_id: s.home.instanceId, first_enrolled_at: null, repository_generation: 'gen' }]);
  });

  it('no passkey already on the sign-in can delete it at once or shorten the wait after a close', async () => {
    const quick = async (s, accountId, instanceId) => {
      const { cookie } = await seedSession(accountId, { testEnv: s.env });
      const started = await send(s, '/services/backup/erase/start', {
        method: 'POST', headers: { Cookie: cookie, Origin: 'https://services.solstone.app', 'Content-Type': 'application/json' },
        body: JSON.stringify({ instance_id: instanceId, method: 'passkey', ack_sole_copy: true }),
      });
      const [plan] = await closureBackupSchedule(s.env, accountId, { signingPasskeyCreatedAt: 10, requestedAt: Date.now() });
      return [started.status, plan.disposition];
    };
    for (const earlier of [false, true]) {
      await resetDb();
      const s = await scene({ SPB_SWEEP_ENABLED: 'true' }, 'spb');
      const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
      await seedCredential({ accountId, credentialId: 'older', createdAt: 10 });
      if (earlier) await db("INSERT INTO spb_enrollments (account_id, instance_id, first_enrolled_at, repository_generation) VALUES (?, ?, 5000, 'gen')", accountId, s.home.instanceId);
      expect((await purchase((await buy(s)).id)).outcome).toBe('attached');
      expect(await quick(s, accountId, s.home.instanceId)).toEqual([403, 'protected']);

      const signedIn = await seedAccount({ email: 'signed-in@example.com', testEnv: s.env });
      await seedCredential({ accountId: signedIn.accountId, credentialId: 'theirs', createdAt: 10 });
      const own = await journal();
      await upsertSpbBinding(workerEnv.DB, { accountId: signedIn.accountId, instanceId: own.instanceId, tokenHash: 'signed-in', nowMs: Date.now() });
      expect(await quick(s, signedIn.accountId, own.instanceId)).toEqual([200, 'ordinary']);
    }
  });

  it('clears the deletion date of another backup on that sign-in, and a refund gives one back', async () => {
    for (const change of ['none', 'refused', 'closing']) {
      await resetDb();
      const s = await scene({}, 'spb');
      const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
      await seedEntitlement({ accountId, ...lapsed });
      await seedBackup(accountId, 'another', 7);
      const page = await open(s);
      const sessionId = sessionOf(await pay(s, page));
      expect((await held())[0].lapsed_at).toBe(7);
      s.stripe.pay(sessionId);
      const id = boughtId(s, sessionId);
      await webhook(s, sessionId);
      expect((await held()).map((row) => row.lapsed_at)).toEqual([null, null]);
      if (change === 'none') continue;
      // As when it is refused after the subscription is on record and before it is marked attached.
      await db("UPDATE guest_purchases SET outcome = 'refunding', refund_reason = 'other' WHERE id = ?", id);
      if (change === 'closing') await closeSignIn(accountId);
      await sweepGuestPurchases(s.env, { nowMs: Date.now() });
      expect((await purchase(id)).outcome).toBe('refunded');
      const left = await held();
      expect(left).toHaveLength(1);
      expect(left[0]).toMatchObject({ instance_id: 'another' });
      expect(left[0].lapsed_at).toBeGreaterThan(7);
    }
  });

  it('a refund takes off the enrollment it made and leaves one that was there', async () => {
    for (const earlier of [false, true]) {
      await resetDb();
      const s = await scene({}, 'spb');
      const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
      if (earlier) await db("INSERT INTO spb_enrollments (account_id, instance_id, first_enrolled_at, repository_generation) VALUES (?, ?, 5, 'gen')", accountId, s.home.instanceId);
      const sessionId = sessionOf(await pay(s, await open(s)));
      s.stripe.pay(sessionId);
      s.stripe.subReads = [false];
      await expect(webhook(s, sessionId)).rejects.toThrow('stripe request failed');
      s.stripe.subReads = [];
      expect(await enrollments()).toHaveLength(1);
      await seedScoutApplication({ accountId, status: 'approved', approved_at: 1_000 });
      expect((await webhook(s, sessionId)).status).toBe(200);
      expect((await purchase(boughtId(s, sessionId))).outcome).toBe('refunded');
      expect(await enrollments()).toEqual(earlier
        ? [{ account_id: accountId, instance_id: s.home.instanceId, first_enrolled_at: null, repository_generation: 'gen' }] : []);
    }
  });

  it('is never taken off once it is on a sign-in: not by a repeat, not by the schedule', async () => {
    for (const collected of [true, false]) {
      await resetDb();
      const s = await scene({}, 'spb');
      const bought = await buy(s);
      const token = collected ? credential(await collect(s, bought)) : '';
      const accountId = await accountFor(s, BUYER);
      const before = await held();
      await seedEntitlement({ accountId, service: 'spb_hosted', status: 'active', source: 'stripe', sourceRef: 'sub_later' });
      expect((await webhook(s, 'cs_1')).status).toBe(200);
      await sweepGuestPurchases(s.env, { nowMs: Date.now() + 47 * HOUR_MS + MINUTE });
      expect(await rowCount('guest_purchases')).toBe(0);
      expect(await held()).toEqual(before);
      expect(s.stripe.refunds).toEqual([]);
      if (collected) expect(await works(s, token)).toBe(true);
    }
  });

  it('says in its confirmation that canceling deletes the copy', async () => {
    const s = await scene({}, 'spb');
    await buy(s);
    expect(confirmations(s, BUYER)[0].text).toContain('its encrypted copy is deleted 30 days after');
    const other = turningOn(s, 'spp');
    await buy(other, { email: 'other@example.com' });
    expect(confirmations(s, 'other@example.com')[0].text).not.toContain('encrypted copy is deleted');
  });

  describe('correcting the address', () => {
    // Everything a correction could touch, for comparing.
    const everything = async (id) => ({
      held: await held(), enrollments: await enrollments(),
      emails: await rows('SELECT account_id, address_lower_hash, is_primary FROM account_emails ORDER BY account_id, address_lower_hash'),
      customers: await rows('SELECT account_id, stripe_customer_id FROM stripe_customers ORDER BY stripe_customer_id'),
      entitlements: await rows('SELECT account_id, service, status, source_ref FROM entitlements ORDER BY account_id, service'),
      on: (await purchase(id)).account_id,
    });

    async function changedInPlace(s, bought, token) {
      const row = await purchase(bought.id);
      expect(row).toMatchObject({ outcome: 'attached', moves: 1, move_declined: 0 });
      expect(await accountFor(s, RIGHT)).toBe(row.account_id);
      expect(await accountFor(s, BUYER)).toBeNull();
      expect(await rowCount('accounts')).toBe(1);
      expect(s.stripe.emails.get('cus_1')).toBe(RIGHT);
      expect(confirmations(s, RIGHT)).toHaveLength(1);
      expect(await works(s, token)).toBe(true);
      expect(s.stripe.refunds).toEqual([]);
    }

    it('changes in place: same sign-in, same credential, same storage', async () => {
      const s = await scene({}, 'spb');
      const bought = await buy(s);
      const answer = await collect(s, bought);
      const answered = await correct(s, bought, RIGHT);
      expect(answered.html).toContain(RIGHT);
      expect(answered.html).toContain('email changed');
      await changedInPlace(s, bought, credential(answer));
      expect((await purchase(bought.id)).account_id).toBe(answer.account_id);
      // It is used up, and the page no longer offers it.
      expect((await paidPage(s, bought.id, bought.cookie)).html).not.toContain('<form');
    });

    it('finishes in place after an interruption, from another sign-in\'s unconfirmed address too', async () => {
      for (const reads of [[false], [true, false]]) {
        await resetDb();
        const s = await scene({}, 'spb');
        const bought = await buy(s);
        const token = credential(await collect(s, bought));
        const other = await seedAccount({ email: 'other@example.com', testEnv: s.env });
        if (reads.length === 1) await seedAccountEmail({ accountId: other.accountId, address: RIGHT, testEnv: s.env });
        s.stripe.subReads = [...reads];
        const answered = await correct(s, bought, RIGHT);
        expect(answered.html).not.toContain('email changed');
        expect((await purchase(bought.id)).outcome).toBe('moving');
        // Said once the address has changed, whatever is still left to finish.
        const { moves } = await purchase(bought.id);
        expect(moves).toBe(reads.length - 1);
        expect((await paidPage(s, bought.id, bought.cookie)).html.includes('email changed')).toBe(moves === 1);
        s.stripe.subReads = [];
        await sweepGuestPurchases(s.env, { nowMs: later() });
        expect((await purchase(bought.id)).outcome).toBe('attached');
        expect(confirmations(s, RIGHT)).toHaveLength(1);
        expect(await accountFor(s, RIGHT)).toBe((await purchase(bought.id)).account_id);
        expect(await accountFor(s, BUYER)).toBeNull();
        expect(await works(s, token)).toBe(true);
      }
    });

    const TAKEN = {
      'the address has a sign-in': async ({ s }) => { await seedAccount({ email: RIGHT, testEnv: s.env }); },
      'someone signed in and out again': ({ accountId }) => db('UPDATE accounts SET last_signin_at = created_at + 1 WHERE id = ?', accountId),
      'a session': async ({ s, accountId }) => { await seedSession(accountId, { testEnv: s.env }); },
      'a passkey': ({ accountId }) => seedCredential({ accountId, credentialId: 'theirs', createdAt: 10 }),
      'a second address': ({ s, accountId }) => seedAccountEmail({ accountId, address: 'second@example.com', verifiedAt: 1, testEnv: s.env }),
      'another service': ({ accountId }) => db(
        "INSERT INTO sme_bindings (account_id, instance_id, created_at, last_seen_at, consent_acked_at, consent_disclosure_version) VALUES (?, 'another', 1, 1, 1, 'v')", accountId),
      'another backup': ({ accountId }) => seedBackup(accountId, 'another'),
      'another purchase': async ({ s }) => { await buy(turningOn(s, 'spp')); },
      'the sign-in is closing': ({ accountId }) => closeSignIn(accountId),
    };

    it.each(Object.entries(TAKEN))('is turned down, with nothing changed: %s', async (_name, arrange) => {
      const s = await scene({}, 'spb');
      const bought = await buy(s);
      const token = credential(await collect(s, bought));
      await arrange({ s, accountId: await accountFor(s, BUYER) });
      const before = await everything(bought.id);
      const answered = await correct(s, bought, RIGHT);
      for (const html of [answered.html, (await paidPage(s, bought.id, bought.cookie)).html]) {
        expect(html).toContain(BUYER);
        expect(html).toContain('support@solstone.app');
        expect(html).not.toContain(RIGHT);
        expect(html).not.toContain('email changed');
        expect(html).not.toContain('<form');
      }
      expect(await everything(bought.id)).toEqual(before);
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'attached', moves: 0, move_declined: 1 });
      expect(s.stripe.emails.get('cus_1')).toBe(BUYER);
      expect(s.stripe.refunds).toEqual([]);
      if (_name !== 'the sign-in is closing') expect(await works(s, token)).toBe(true);
    });

    it('is turned down when the purchase landed on a sign-in that was already there', async () => {
      const s = await scene({}, 'spb');
      const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
      const bought = await buy(s);
      expect((await correct(s, bought, RIGHT)).html).toContain('support@solstone.app');
      expect(await accountFor(s, BUYER)).toBe(accountId);
      expect(await purchase(bought.id)).toMatchObject({ move_declined: 1, account_id: accountId });
    });

    it('puts Stripe back when someone signs in after it was changed there, whoever finishes it', async () => {
      const s = await scene({}, 'spb');
      const bought = await buy(s);
      const accountId = await accountFor(s, BUYER);
      // Interrupted right after Stripe took the new address.
      const real = s.env.DB;
      s.env.DB = new Proxy(real, { get(target, key) {
        const value = target[key];
        if (key === 'batch' && s.stripe.emails.get('cus_1') === RIGHT) return () => { throw new Error('D1_ERROR: lost'); };
        return typeof value === 'function' ? value.bind(target) : value;
      } });
      await correct(s, bought, RIGHT);
      s.env.DB = real;
      expect(s.stripe.emails.get('cus_1')).toBe(RIGHT);
      await seedSession(accountId, { testEnv: s.env });
      await sweepGuestPurchases(s.env, { nowMs: later() });
      expect(s.stripe.emails.get('cus_1')).toBe(BUYER);
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'attached', move_declined: 1 });
      expect((await paidPage(s, bought.id, bought.cookie)).html).toContain('support@solstone.app');
    });

    it('checks again as it writes: a sign-in between the check and the change stops it', async () => {
      const s = await scene({}, 'spb');
      const bought = await buy(s);
      await claimGuestMove(workerEnv.DB, { id: bought.id, emailEncrypted: 'sealed', emailHash: 'right', nowMs: Date.now() });
      await seedSession(await accountFor(s, BUYER), { testEnv: s.env });
      expect(await correctGuestEmail(workerEnv.DB, await purchase(bought.id), { nowMs: Date.now(), inPlace: true })).toBe(false);
      expect(await accountFor(s, BUYER)).toBeTruthy();
      expect((await purchase(bought.id)).moves).toBe(0);
    });

    it('puts Stripe back when it ended after the address was changed there', async () => {
      for (const end of ['cancel', 'record']) {
        await resetDb();
        const s = await scene({}, 'spb');
        const bought = await buy(s);
        const real = s.env.DB;
        s.env.DB = new Proxy(real, { get(target, key) {
          const value = target[key];
          if (key === 'batch' && s.stripe.emails.get('cus_1') === RIGHT) return () => { throw new Error('D1_ERROR: lost'); };
          return typeof value === 'function' ? value.bind(target) : value;
        } });
        await correct(s, bought, RIGHT);
        s.env.DB = real;
        expect(s.stripe.emails.get('cus_1')).toBe(RIGHT);
        if (end === 'cancel') s.stripe.subscriptions.get('sub_1').cancel_at_period_end = true;
        else await recordEnd(await accountFor(s, BUYER), 'spb_hosted');
        await sweepGuestPurchases(s.env, { nowMs: later() });
        expect(s.stripe.emails.get('cus_1')).toBe(BUYER);
        expect(await purchase(bought.id)).toMatchObject({ outcome: 'attached', moves: 0, move_declined: 0 });
        expect(await accountFor(s, BUYER)).toBe((await purchase(bought.id)).account_id);
      }
    });

    it('a code sent to the first address opens nothing here afterwards', async () => {
      const s = await scene({}, 'spb');
      const bought = await buy(s);
      const accountId = await accountFor(s, BUYER);
      const { code } = await seedOtp({ email: BUYER });
      await correct(s, bought, RIGHT);
      const response = await worker.fetch(verifyRequest({ email: BUYER, code }), s.env);
      expect([303, 400, 401]).toContain(response.status);
      expect(await rows('SELECT * FROM sessions WHERE account_id = ?', accountId)).toEqual([]);
      expect(await accountFor(s, RIGHT)).toBe(accountId);
      const mine = await seedOtp({ email: RIGHT });
      expect((await worker.fetch(verifyRequest({ email: RIGHT, code: mine.code }), s.env)).status).toBe(303);
      expect(await rows('SELECT account_id FROM sessions WHERE account_id = ?', accountId)).toHaveLength(1);
    });

    it('an unfinished one leaves the browser on a page it can load again', async () => {
      const s = await scene({}, 'spb');
      const bought = await buy(s);
      s.stripe.subReads = [false];
      const answered = await correct(s, bought, RIGHT);
      expect((await purchase(bought.id)).outcome).toBe('moving');
      expect(answered.response.status).toBe(303);
      expect(answered.response.headers.get('Location')).toBe(`/enable/backup/paid?p=${bought.id}`);
      expect((await paidPage(s, bought.id, bought.cookie)).html).toContain('check this page again');
    });

    it('to another confirmed address of the same sign-in, only the purchase and Stripe change', async () => {
      const s = await scene({}, 'spb');
      const { accountId } = await seedAccount({ email: BUYER, testEnv: s.env });
      await seedAccountEmail({ accountId, address: RIGHT, verifiedAt: 1, testEnv: s.env });
      const bought = await buy(s);
      const before = await everything(bought.id);
      expect((await correct(s, bought, RIGHT)).html).toContain('email changed');
      expect(await everything(bought.id)).toEqual(before);
      expect(s.stripe.emails.get('cus_1')).toBe(RIGHT);
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'attached', moves: 1 });
    });

    it('an ending subscription changes nothing, and an address Stripe refuses can be typed again', async () => {
      const s = await scene({}, 'spb');
      const bought = await buy(s);
      s.stripe.refuseEmail = true;
      const refused = await correct(s, bought, RIGHT);
      expect(refused.response.status).toBe(400);
      s.stripe.refuseEmail = false;
      s.stripe.subscriptions.get('sub_1').cancel_at_period_end = true;
      const before = await everything(bought.id);
      expect((await correct(s, bought, RIGHT)).response.status).toBe(409);
      expect(await everything(bought.id)).toEqual(before);
      expect(await purchase(bought.id)).toMatchObject({ outcome: 'attached', moves: 0, move_declined: 0 });
      expect(s.stripe.refunds).toEqual([]);
    });
  });
});
