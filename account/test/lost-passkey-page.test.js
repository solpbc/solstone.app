import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index.js';
import { removePasskey } from '../src/db.js';
import {
  fetchWithCtx, makeSupportWorker, makeTestEnv, resetDb, seedAccount, seedAccountEmail, seedCredentialChangeProof,
  seedSession, startRequest, stubTurnstile, verifyRequest,
} from './helpers.js';
import { postJson, seedSigningPasskey } from './signing-passkey.js';

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const T0 = Date.UTC(2027, 2, 2, 9, 0, 0);
const DUE = T0 + 7 * DAY;
const ORIGIN = 'https://services.solstone.app';
const PAGE = '/sign-in/lost-passkey';
const ASK = `${PAGE}/ask`;
const NOTICE = 'data-passkey-removal';
const POINTER = 'data-lost-passkey';
// What each page offers, found by what its forms and buttons do rather than by their words.
const OFFERS = {
  send: `"post" action="${PAGE}/code"`, verify: `"post" action="${PAGE}/verify"`, ask: `"post" action="${ASK}"`,
  passkey: 'data-passkey-enough', again: `href="${ASK}"`, another: 'action="/signout"><input type="hidden" name="next"',
  add: 'class="btn secondary" href="/sign-in/passkeys"',
};
const offers = (body) => Object.keys(OFFERS).filter((name) => body.includes(OFFERS[name]));

beforeEach(async () => {
  await resetDb();
  vi.useFakeTimers({ toFake: ['Date'], now: T0 });
  vi.spyOn(console, 'warn').mockImplementation(() => {});
  vi.spyOn(console, 'error').mockImplementation(() => {});
});
afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

const at = (ms) => vi.setSystemTime(ms);

async function owner({ email = 'person@example.com', others = [], on = 'on', ...overrides } = {}) {
  const env = makeTestEnv({
    PASSKEY_REMOVAL: on, OWNER_EXPORT_ENABLED: 'true',
    SUPPORT_WORKER: makeSupportWorker({
      'GET /api/services/tickets': () => Response.json([]),
      'GET /api/services/tickets/closed': () => Response.json({ tickets: [], next_cursor: null }),
    }),
    ...overrides,
  });
  const { accountId } = await seedAccount({ email, nowMs: T0 - 30 * DAY, testEnv: env });
  for (const address of others) await seedAccountEmail({ accountId, address, verifiedAt: T0 - 29 * DAY, testEnv: env });
  const passkey = await seedSigningPasskey(accountId, { createdAt: T0 - 20 * DAY, lastUsedAt: T0 - 10 * DAY });
  const session = await seedSession(accountId, { nowMs: Date.now(), testEnv: env });
  return { env, accountId, session, passkey };
}

async function open(one, path, { form = null, origin = ORIGIN } = {}) {
  const response = await worker.fetch(new Request(ORIGIN + path, {
    method: form ? 'POST' : 'GET',
    headers: {
      ...(one.session ? { Cookie: one.session.cookie } : {}),
      ...(form ? { Origin: origin, 'Content-Type': 'application/x-www-form-urlencoded', 'CF-Connecting-IP': '203.0.113.9' } : {}),
    },
    body: form ? new URLSearchParams(form) : undefined,
    redirect: 'manual',
  }), one.env, createExecutionContext());
  const body = await response.text();
  return { status: response.status, to: response.headers.get('Location'), body, offers: offers(body), cookie: response.headers.get('Set-Cookie') };
}

const prove = (one) => seedCredentialChangeProof({
  accountId: one.accountId, sessionIdHash: one.session.idHash, nowMs: Date.now(), testEnv: one.env,
});
const row = (one) => workerEnv.DB.prepare('SELECT * FROM passkey_removals WHERE account_id=?').bind(one.accountId).first();
const hold = (one, { removesAt = DUE, toldAllFor = null } = {}) => workerEnv.DB.prepare(`INSERT INTO passkey_removals
  (account_id, requested_at, removes_at, told_all_for, locale) VALUES (?, ?, ?, ?, 'en-US')`)
  .bind(one.accountId, T0, removesAt, toldAllFor).run();

async function everyQuarterHour(env) {
  const ctx = createExecutionContext();
  await worker.scheduled({ cron: '*/15 * * * *' }, env, ctx);
  await waitOnExecutionContext(ctx);
}

describe('asking, through the pages', () => {
  it('goes from the emailed code to every passkey coming off, and then a code is enough', async () => {
    const one = await owner({ others: ['second@example.com'] });
    const sent = one.env.EMAIL.sent;
    expect(await open(one, PAGE)).toMatchObject({ status: 303, to: ASK });
    expect(await open(one, ASK)).toMatchObject({ status: 200, offers: ['send', 'another'] });

    const coded = await open(one, `${PAGE}/code`, { form: {} });
    expect(coded).toMatchObject({ status: 200, offers: ['verify', 'another'] });
    expect(coded.body).toContain(`formaction="${PAGE}/code"`);
    expect(sent.map(({ to }) => to)).toEqual(['person@example.com']);
    const code = sent[0].text.match(/\d{3} \d{3}/)[0];

    const wrong = await open(one, `${PAGE}/verify`, { form: { code: '000000' } });
    expect(wrong).toMatchObject({ status: 400, offers: ['verify', 'another'] });
    expect(wrong.body).toContain('aria-invalid="true"');
    expect(await open(one, `${PAGE}/verify`, { form: { code } })).toMatchObject({ status: 303, to: ASK });
    expect(await open(one, ASK)).toMatchObject({ status: 200, offers: ['ask'] });
    expect(await row(one)).toBeNull();

    sent.length = 0;
    expect(await open(one, ASK, { form: {} })).toMatchObject({ status: 303, to: PAGE });
    expect(sent.map(({ to }) => to).sort()).toEqual(['person@example.com', 'second@example.com']);
    const wait = await open(one, PAGE);
    expect(wait).toMatchObject({ status: 200, offers: ['passkey'] });
    expect(wait.body).toContain('March 9, 2027, 09:00 UTC');

    at(DUE - 25 * HOUR);
    await everyQuarterHour(one.env);
    expect(sent).toHaveLength(4);
    at(DUE - MINUTE);
    await everyQuarterHour(one.env);
    expect((await open({ ...one, session: await seedSession(one.accountId, { nowMs: Date.now(), testEnv: one.env }) }, PAGE)).offers).toEqual(['passkey']);
    at(DUE);
    await everyQuarterHour(one.env);

    one.session = await seedSession(one.accountId, { nowMs: Date.now(), testEnv: one.env });
    expect(await open(one, PAGE)).toMatchObject({ status: 200, offers: ['add'] });
    expect(await open(one, ASK)).toMatchObject({ status: 303, to: PAGE });
    await prove(one);
    const second = await workerEnv.DB.prepare('SELECT id FROM account_emails WHERE account_id=? AND is_primary=0').bind(one.accountId).first('id');
    expect(await open(one, `/sign-in/emails/${second}/remove`, { form: {} })).toMatchObject({ status: 303, to: '/sign-in/emails' });
    expect(await workerEnv.DB.prepare('SELECT id FROM account_emails WHERE id=?').bind(second).first()).toBeNull();
  });

  it('keeps a chosen language on the second button of the code form, and on the way out of the wait page', async () => {
    const one = await owner();
    expect((await open(one, `${PAGE}/code?lang=de`, { form: {} })).body).toContain(`formaction="${PAGE}/code?lang=de"`);
    await hold(one);
    expect((await open(one, `${PAGE}?lang=de`)).body).toContain(`data-next="${PAGE}?lang=de"`);
  });

  it('shows the request, not that nothing started, when the save worked but reported an error', async () => {
    const one = await owner();
    await prove(one);
    const DB = new Proxy(workerEnv.DB, { get(db, key) {
      if (key !== 'prepare') return typeof db[key] === 'function' ? db[key].bind(db) : db[key];
      return (sql) => {
        const statement = db.prepare(sql);
        if (!sql.includes('INSERT INTO passkey_removals')) return statement;
        return { bind: (...values) => ({ run: async () => {
          await statement.bind(...values).run();
          throw new Error('lost');
        } }) };
      };
    } });
    expect(await open({ ...one, env: { ...one.env, DB } }, ASK, { form: {} })).toMatchObject({ status: 303, to: PAGE });
    expect((await open(one, PAGE)).offers).toContain('passkey');
  });

  it('asks for the code again once ten minutes have passed', async () => {
    const one = await owner();
    await prove(one);
    at(T0 + 11 * MINUTE);
    expect(await open(one, ASK, { form: {} })).toMatchObject({ status: 303, to: ASK });
    expect((await open(one, ASK)).offers).toEqual(['send']);
    expect(one.env.EMAIL.sent).toEqual([]);
  });

  it('sends an owner with a request open to it, and mails nobody', async () => {
    const one = await owner();
    await hold(one);
    await prove(one);
    expect(await open(one, ASK)).toMatchObject({ status: 303, to: PAGE });
    expect(await open(one, ASK, { form: {} })).toMatchObject({ status: 303, to: PAGE });
    expect(one.env.EMAIL.sent).toEqual([]);
  });

  it('starts nothing when an email or the save fails, and can be tried again until the third ask', async () => {
    const one = await owner();
    await prove(one);
    const working = one.env;
    one.env = { ...working, EMAIL: { send: async () => { throw new Error('down'); } } };
    expect(await open(one, ASK, { form: {} })).toMatchObject({ status: 500, offers: ['ask'] });
    one.env = {
      ...working,
      DB: { batch: (all) => workerEnv.DB.batch(all), prepare: (sql) => {
        if (sql.includes('INSERT INTO passkey_removals')) throw new Error('down');
        return workerEnv.DB.prepare(sql);
      } },
    };
    expect(await open(one, ASK, { form: {} })).toMatchObject({ status: 500, offers: ['ask'] });
    expect(await open(one, ASK, { form: {} })).toMatchObject({ status: 500 });
    one.env = working;
    expect(await open(one, ASK, { form: {} })).toMatchObject({ status: 429, offers: [] });
    expect(await row(one)).toBeNull();
  });

  it('says a passkey stopped it when one is used while the emails go out', async () => {
    const one = await owner();
    await prove(one);
    one.env.EMAIL = { send: () => one.passkey.signIn(one.env) };
    const answer = await open(one, ASK, { form: {} });
    expect(answer).toMatchObject({ status: 200, offers: ['again'] });
    expect(answer.body).not.toContain('UTC');
    expect(await row(one)).toBeNull();
  });

  it('limits codes, and says so, for sending and for checking', async () => {
    const one = await owner();
    let last;
    for (let index = 0; index < 20 && last?.status !== 429; index += 1) last = await open(one, `${PAGE}/code`, { form: {} });
    expect(last).toMatchObject({ status: 429, offers: ['send'] });
    expect(await open(one, `${PAGE}/verify`, { form: { code: '123456' } })).toMatchObject({ status: 429, offers: ['send'] });
  });

  it('refuses a post from another site, and sends a closing or signed-out owner away', async () => {
    const one = await owner();
    await prove(one);
    for (const path of [ASK, `${PAGE}/code`, `${PAGE}/verify`]) {
      expect((await open(one, path, { form: {}, origin: 'https://example.com' })).status).toBe(403);
    }
    await workerEnv.DB.prepare(`INSERT INTO account_deletions (operation_id, account_id, phase, requested_at,
      cancellation_deadline_at, next_attempt_at, status_token_hash) VALUES ('op', ?, 'requested', ?, ?, ?, 'status')`)
      .bind(one.accountId, T0, T0 + 3 * DAY, T0 + 3 * DAY).run();
    expect(await open(one, ASK, { form: {} })).toMatchObject({ status: 303, to: '/' });
    expect(one.env.EMAIL.sent).toEqual([]);
    expect(await row(one)).toBeNull();
  });
});

describe('signing in with another address', () => {
  it('comes back to the ask page, with the sign-in code counting, even while a stopped request is held', async () => {
    stubTurnstile(true);
    const one = await owner({ others: ['second@example.com'] });
    await hold(one);
    at(T0 + HOUR);
    await one.passkey.signIn(one.env);
    const out = await open(one, '/signout', { form: { next: ASK } });
    expect(out).toMatchObject({ status: 303, to: ASK });
    expect(out.cookie).toMatch(/Max-Age=0/);
    expect((await open(one, PAGE)).status).toBe(303);
    one.session = null;
    const landing = await open(one, ASK);
    const resume = new URL(landing.to, ORIGIN).searchParams;
    const next = { next: resume.get('next'), nextSig: resume.get('next_sig') };
    expect(next.next).toBeTruthy();
    await fetchWithCtx(worker, startRequest('second@example.com', {}, next), one.env);
    const code = one.env.EMAIL.sent.at(-1).text.match(/\d{3} \d{3}/)[0];
    const signedIn = await worker.fetch(verifyRequest({ email: 'second@example.com', code, ...next }), one.env);
    expect(signedIn.headers.get('Location')).toBe(ASK);
    one.session = { cookie: signedIn.headers.get('Set-Cookie').split(';')[0] };
    expect(await open(one, ASK)).toMatchObject({ status: 200, offers: ['ask'] });
  });

  it('leaves every other sign-out as it was', async () => {
    for (const [on, form] of [['on', {}], ['on', { next: 'https://example.com' }], ['on', { next: PAGE }], ['off', { next: ASK }]]) {
      const one = await owner({ email: `${on}-${Object.values(form)[0]?.length}@example.com`, on });
      expect(await open(one, '/signout', { form })).toMatchObject({ status: 303, to: '/goodbye' });
    }
  });
});

describe('the wait and the stop', () => {
  it('stops with a passkey alone, from the wait page', async () => {
    const one = await owner();
    await hold(one, { toldAllFor: DUE });
    at(T0 + DAY);
    one.session = await seedSession(one.accountId, { nowMs: Date.now(), testEnv: one.env });
    const proof = '/account/credential-change/proof/passkey';
    const { options } = await (await postJson(one, `${proof}/start`, {})).json();
    const finished = await postJson(one, `${proof}/finish`, { response: await one.passkey.sign(options) });
    // With no emailed code the proof isn't complete, so the page goes on by its own mark.
    expect(await finished.json()).toEqual({ ok: true, ready: false });
    const page = await open(one, PAGE);
    expect(page).toMatchObject({ status: 200, offers: ['again'] });
    expect(page.body).toContain('March 9, 2027, 09:00 UTC');
    expect(page.body).not.toContain(NOTICE);
  });

  it('offers nothing to ask for again when the passkey used was then removed', async () => {
    const one = await owner();
    await hold(one);
    at(T0 + HOUR);
    await one.passkey.signIn(one.env);
    await removePasskey(workerEnv.DB, { credentialId: one.passkey.id, accountId: one.accountId, nowMs: Date.now() });
    expect(await open(one, PAGE)).toMatchObject({ status: 200, offers: [] });
    expect(await open(one, ASK)).toMatchObject({ status: 303, to: PAGE });
  });

  it('says more only once the date has moved', async () => {
    const one = await owner();
    await hold(one);
    const paragraphs = async () => (await open(one, PAGE)).body.match(/<p class="lead">/g).length;
    const before = await paragraphs();
    at(DUE + MINUTE);
    one.session = await seedSession(one.accountId, { nowMs: Date.now(), testEnv: one.env });
    expect(await paragraphs()).toBe(before);
    await workerEnv.DB.prepare('UPDATE passkey_removals SET removes_at=?').bind(DUE + DAY).run();
    expect(await paragraphs()).toBe(before + 1);
  });
});

describe('every signed-in page', () => {
  const PAGES = [
    '/', '/sign-in', '/sign-in/sessions', '/sign-in/passkeys', '/sign-in/emails', '/transparency', '/billing', '/support',
    '/services/backup', '/services/solstone-me', '/confidential-processing', '/private-network', '/scout',
    '/account/delete', '/account/export', '/account/credential-change/proof',
  ];

  it.each([['open', null], ['stopped', HOUR]])('says once that a request is %s', async (_, usedAfter) => {
    const one = await owner();
    await hold(one);
    if (usedAfter) {
      at(T0 + usedAfter);
      await one.passkey.signIn(one.env);
      one.session = await seedSession(one.accountId, { nowMs: Date.now(), testEnv: one.env });
    }
    for (const path of PAGES) {
      const { status, body } = await open(one, path);
      expect(status, path).toBe(200);
      expect(body.split(NOTICE).length - 1, path).toBe(1);
      const notice = body.slice(body.indexOf(NOTICE)).split('</p>')[0];
      expect(notice.includes('March 9, 2027, 09:00 UTC'), path).toBe(!usedAfter);
    }
    expect((await open(one, PAGE)).body).not.toContain(NOTICE);
  });

  it('says nothing with none held, on another sign-in, or while the sign-in is closing', async () => {
    const one = await owner();
    const other = await owner({ email: 'other@example.com' });
    await hold(one);
    for (const path of PAGES) expect((await open(other, path)).body, path).not.toContain(NOTICE);
    await workerEnv.DB.prepare(`INSERT INTO account_deletions (operation_id, account_id, phase, requested_at,
      cancellation_deadline_at, next_attempt_at, status_token_hash) VALUES ('op', ?, 'requested', ?, ?, ?, 'status')`)
      .bind(one.accountId, T0, T0 + 3 * DAY, T0 + 3 * DAY).run();
    for (const path of ['/account/delete', '/account/export']) {
      const { status, body } = await open(one, path);
      expect(status).toBe(200);
      expect(body, path).not.toContain(NOTICE);
    }
  });
});

describe('the way in', () => {
  // The three pages that ask for the passkey.
  async function steps(one) {
    const shown = [(await open(one, '/account/credential-change/proof?next=/sign-in/passkeys')).body];
    for (const path of ['/account/export/proof/otp', '/account/delete/proof/otp']) {
      const { status, body } = await open(one, path, { form: { purpose: 'delete' } });
      expect(status).toBe(200);
      shown.push(body);
    }
    return shown.map((body) => body.includes(POINTER));
  }

  it('is on each page that asks for the passkey, unless there is nothing to ask for', async () => {
    const one = await owner();
    expect(await steps(one)).toEqual([true, true, true]);
    await hold(one);
    expect(await steps(one)).toEqual([false, false, false]);
    at(T0 + MINUTE);
    await one.passkey.signIn(one.env);
    expect(await steps(one)).toEqual([true, true, true]);
    await removePasskey(workerEnv.DB, { credentialId: one.passkey.id, accountId: one.accountId, nowMs: Date.now() });
    expect(await steps(one)).toEqual([false, false, false]);
  });

  it('is not on the page that keeps a closing sign-in', async () => {
    const one = await owner();
    await workerEnv.DB.prepare(`INSERT INTO account_deletions (operation_id, account_id, phase, requested_at,
      cancellation_deadline_at, next_attempt_at, status_token_hash) VALUES ('op', ?, 'requested', ?, ?, ?, 'status')`)
      .bind(one.accountId, T0, T0 + 3 * DAY, T0 + 3 * DAY).run();
    const { status, body } = await open(one, '/account/delete/proof/otp', { form: { purpose: 'cancel' } });
    expect(status).toBe(200);
    expect(body).toContain('data-deletion-passkey');
    expect(body).not.toContain(POINTER);
  });

  it('is nowhere while the feature is off, and neither is any page or notice', async () => {
    const one = await owner({ on: 'off' });
    await hold(one);
    await prove(one);
    expect(await steps(one)).toEqual([false, false, false]);
    for (const path of ['/', '/sign-in', '/sign-in/passkeys']) expect((await open(one, path)).body).not.toContain(NOTICE);
    for (const signedIn of [one, { ...one, session: null }]) {
      for (const path of [PAGE, ASK, `${PAGE}/code`, `${PAGE}/verify`]) {
        expect((await open(signedIn, path)).status, path).toBe(404);
        expect((await open(signedIn, path, { form: {} })).status, path).toBe(404);
      }
    }
    expect(one.env.EMAIL.sent.filter(({ text }) => !/\d{3} \d{3}/.test(text))).toEqual([]);
  });
});
