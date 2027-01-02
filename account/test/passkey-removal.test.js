import { createExecutionContext, env as workerEnv, waitOnExecutionContext } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// Passkey checks run for real, on real signatures. Only registration, which needs an authenticator's
// attestation, is stood in for.
vi.mock('@simplewebauthn/server', async (importOriginal) => ({
  ...await importOriginal(),
  verifyRegistrationResponse: vi.fn(),
}));

import { verifyRegistrationResponse } from '@simplewebauthn/server';
import { accountLocale, withRequestLocale } from '../../i18n/account.mjs';
import { base64UrlEncode } from '../src/crypto.js';
import { createDeletionProof, removePasskey, requireFreshProof, upsertSpbBinding } from '../src/db.js';
import worker from '../src/index.js';
import { askForPasskeyRemoval, getPasskeyRemoval, runPasskeyRemovals } from '../src/passkey-removal.js';
import {
  installConsoleSpy, makeTestEnv, resetDb, seedAccount, seedAccountEmail, seedCredential,
  seedCredentialChangeProof, seedPasskeyChallenge, seedSession,
} from './helpers.js';
import { postJson as post, seedSigningPasskey } from './signing-passkey.js';

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const T0 = Date.UTC(2027, 2, 2, 9, 0, 0);
const DUE = T0 + 7 * DAY;
const refusedError = () => Object.assign(new Error('refused'), { code: 'E_RECIPIENT_SUPPRESSED' });

beforeEach(async () => {
  await resetDb();
  vi.useFakeTimers({ toFake: ['Date'], now: T0 });
});
afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

const at = (ms) => vi.setSystemTime(ms);

// Records each notice, and the language it was asked for in. fail maps an address to an error.
function mailer() {
  const sent = [];
  const fail = new Map();
  const sendNotice = vi.fn(async ({ address, kind, requestedAt, removesAt, moved }) => {
    if (fail.has(address)) throw fail.get(address);
    sent.push({ address, kind, requestedAt, removesAt, moved, locale: accountLocale(), at: Date.now() });
  });
  return { sent, fail, sendNotice, to: (address) => sent.filter((one) => one.address === address) };
}

// A sign-in whose passkey was made, and last used, well before anything here, as a real one is.
async function owner({ email = 'person@example.com', others = [], on = 'on', ...overrides } = {}) {
  const env = makeTestEnv({ PASSKEY_REMOVAL: on, ...overrides });
  const { accountId } = await seedAccount({ email, nowMs: T0 - 30 * DAY, testEnv: env });
  for (const address of others) {
    await seedAccountEmail({ accountId, address, verifiedAt: T0 - 29 * DAY, testEnv: env });
  }
  const passkey = await seedSigningPasskey(accountId, { createdAt: T0 - 20 * DAY, lastUsedAt: T0 - 10 * DAY });
  const session = await seedSession(accountId, { nowMs: Date.now(), testEnv: env });
  return { env, accountId, session, passkey, sessionIdHash: session.idHash };
}

async function prove(one, options = {}) {
  await seedCredentialChangeProof({
    accountId: one.accountId, sessionIdHash: one.sessionIdHash, nowMs: Date.now(), testEnv: one.env, ...options,
  });
}

async function ask(one, options) {
  await prove(one);
  return askForPasskeyRemoval(one.env, one, options);
}

async function hold(accountId, {
  requestedAt = T0, removesAt = DUE, told = {}, toldAllFor = null, locale = 'en-US',
} = {}) {
  await workerEnv.DB.prepare(`INSERT INTO passkey_removals
    (account_id, requested_at, removes_at, told, told_all_for, locale) VALUES (?, ?, ?, ?, ?, ?)`)
    .bind(accountId, requestedAt, removesAt, JSON.stringify(told), toldAllFor, locale).run();
}

// A request whose second notice reached everybody and whose time has passed: the next run removes.
async function holdReady(accountId) {
  await hold(accountId, { toldAllFor: DUE });
  at(DUE + MINUTE);
}

const row = (accountId) => workerEnv.DB.prepare('SELECT * FROM passkey_removals WHERE account_id=?').bind(accountId).first();
const passkeys = async (accountId) => (await workerEnv.DB.prepare(
  'SELECT COUNT(*) AS n FROM passkey_credentials WHERE account_id=? AND revoked_at IS NULL'
).bind(accountId).first()).n;

async function close(accountId, phase = 'frozen') {
  await workerEnv.DB.prepare(`INSERT INTO account_deletions (operation_id, account_id, phase, requested_at,
      frozen_at, cancellation_deadline_at, next_attempt_at, status_token_hash)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)`)
    .bind(`op-${accountId}`, accountId, phase, Date.now(), Date.now(), Date.now() + 3 * DAY, Date.now() + 3 * DAY, `status-${accountId}`).run();
}

async function everyQuarterHour(env) {
  const ctx = createExecutionContext();
  await worker.scheduled({ cron: '*/15 * * * *' }, env, ctx);
  await waitOnExecutionContext(ctx);
}

// Runs hook just before the batch that removes.
function beforeRemoval(env, hook) {
  return {
    ...env,
    DB: {
      prepare: (sql) => workerEnv.DB.prepare(sql),
      batch: async (statements) => {
        await hook();
        return workerEnv.DB.batch(statements);
      },
    },
  };
}

describe('the ordinary path', () => {
  it('tells everybody twice, then takes every passkey off after seven full days', async () => {
    const one = await owner({ others: ['second@example.com'] });
    await seedCredential({ accountId: one.accountId, credentialId: 'another', createdAt: T0 - 5 * DAY });
    await prove(one);
    expect(await askForPasskeyRemoval(one.env, one)).toEqual({ reason: 'started' });
    const sent = one.env.EMAIL.sent;
    expect(sent.map(({ to }) => to).sort()).toEqual(['person@example.com', 'second@example.com']);

    at(DUE - 25 * HOUR - MINUTE);
    await everyQuarterHour(one.env);
    expect(sent).toHaveLength(2);

    at(DUE - 25 * HOUR + 14 * MINUTE);
    await everyQuarterHour(one.env);
    expect(sent).toHaveLength(4);
    expect(sent.slice(2).map(({ to }) => to).sort()).toEqual(['person@example.com', 'second@example.com']);
    expect((await row(one.accountId)).removes_at).toBe(DUE);

    at(DUE - MINUTE);
    await everyQuarterHour(one.env);
    expect(await passkeys(one.accountId)).toBe(2);
    expect(await getPasskeyRemoval(one.env, one.accountId))
      .toEqual({ state: 'open', requestedAt: T0, removesAt: DUE, heldUp: false, canAsk: false });

    at(DUE);
    await everyQuarterHour(one.env);
    await everyQuarterHour(one.env);
    expect(await passkeys(one.accountId)).toBe(0);
    expect(await row(one.accountId)).toBeNull();
    expect(sent).toHaveLength(4);

    // An emailed code is now enough for each thing that asked for the passkey.
    for (const purpose of ['credential-change', 'export', 'delete']) {
      await createDeletionProof(workerEnv.DB, {
        tokenHash: `otp-${purpose}`, accountId: one.accountId, sessionIdHash: one.sessionIdHash, purpose,
        method: 'otp', issuedAt: Date.now(), expiresAt: Date.now() + MINUTE, otpCodeHash: 'hash', verified: true,
      });
      expect(await requireFreshProof(workerEnv.DB, { ...one, purpose }))
        .toMatchObject({ otpVerified: true, passkeyRequired: false, passkeyVerified: true });
    }
  });

  it("leaves another sign-in's passkeys and open request alone", async () => {
    const one = await owner();
    const other = await owner({ email: 'other@example.com' });
    await hold(other.accountId, { requestedAt: T0 + 3 * DAY, removesAt: DUE + 3 * DAY });
    const before = await row(other.accountId);
    await holdReady(one.accountId);
    await runPasskeyRemovals(one.env, mailer());
    expect(await passkeys(one.accountId)).toBe(0);
    expect(await passkeys(other.accountId)).toBe(1);
    expect(await row(other.accountId)).toEqual(before);
  });
});

describe('the switch', () => {
  it.each([null, 'off', 'true', 'ON'])('does nothing when it is %s, except clear away a stopped request', async (on) => {
    const one = await owner({ on });
    expect(await ask(one, mailer())).toEqual({ reason: 'off' });
    const stoppedOne = await owner({ email: 'stopped@example.com', on });
    await hold(stoppedOne.accountId);
    await holdReady(one.accountId);
    await workerEnv.DB.prepare('UPDATE passkey_credentials SET last_used_at=? WHERE account_id=?')
      .bind(T0 + HOUR, stoppedOne.accountId).run();
    const mail = mailer();
    await runPasskeyRemovals(one.env, mail);
    expect(mail.sent).toEqual([]);
    expect(await passkeys(one.accountId)).toBe(1);
    expect(await row(one.accountId)).not.toBeNull();
    expect(await row(stoppedOne.accountId)).toBeNull();

    await runPasskeyRemovals({ ...one.env, PASSKEY_REMOVAL: 'on' }, mail);
    expect(await passkeys(one.accountId)).toBe(0);
  });
});

describe('asking', () => {
  it('refuses with its own reason, in order, and sends nothing', async () => {
    const mail = mailer();
    const closing = await owner({ email: 'closing@example.com' });
    await prove(closing);
    await close(closing.accountId);
    expect(await askForPasskeyRemoval(closing.env, closing, mail)).toEqual({ reason: 'closing' });

    const none = await owner({ email: 'none@example.com' });
    await removePasskey(workerEnv.DB, { credentialId: none.passkey.id, accountId: none.accountId, nowMs: T0 });
    expect(await ask(none, mail)).toEqual({ reason: 'no_passkey' });

    // Shown to anyone signed in, so it comes before the code.
    const open = await owner({ email: 'open@example.com' });
    await hold(open.accountId);
    expect(await askForPasskeyRemoval(open.env, open, mail)).toEqual({ reason: 'already_open' });

    const bare = await owner({ email: 'bare@example.com' });
    expect(await askForPasskeyRemoval(bare.env, bare, mail)).toEqual({ reason: 'needs_code' });
    for (const purpose of ['export', 'delete']) {
      await createDeletionProof(workerEnv.DB, {
        tokenHash: `wrong-${purpose}`, accountId: bare.accountId, sessionIdHash: bare.sessionIdHash, purpose,
        method: 'otp', issuedAt: T0, expiresAt: T0 + MINUTE, otpCodeHash: 'hash', verified: true,
      });
    }
    expect(await askForPasskeyRemoval(bare.env, bare, mail)).toEqual({ reason: 'needs_code' });
    await prove(bare);
    at(T0 + 11 * MINUTE);
    expect(await askForPasskeyRemoval(bare.env, bare, mail)).toEqual({ reason: 'needs_code' });
    expect(mail.sent).toEqual([]);
  });

  it('counts only an ask that gets as far as sending, and allows three a day', async () => {
    const one = await owner();
    const mail = mailer();
    for (let index = 0; index < 5; index += 1) {
      expect(await askForPasskeyRemoval(one.env, one, mail)).toEqual({ reason: 'needs_code' });
    }
    mail.fail.set('person@example.com', new Error('down'));
    for (let index = 0; index < 3; index += 1) {
      expect(await ask(one, mail)).toEqual({ reason: 'notice_failed' });
    }
    mail.fail.clear();
    expect(await ask(one, mail)).toEqual({ reason: 'too_many_asks' });
    expect(mail.sendNotice).toHaveBeenCalledTimes(3);
    at(T0 + DAY);
    expect(await ask(one, mail)).toMatchObject({ reason: 'started' });
  });

  it('lets at most three of five asks at once send mail, and leaves one request', async () => {
    const one = await owner();
    const mail = mailer();
    await prove(one);
    const answers = await Promise.all(Array.from({ length: 5 }, () => askForPasskeyRemoval(one.env, one, mail)));
    expect(mail.sent.length).toBeLessThanOrEqual(3);
    expect(answers.filter(({ reason }) => reason === 'started')).toHaveLength(1);
    for (const { reason } of answers) expect(['started', 'already_open', 'too_many_asks']).toContain(reason);
    expect(await row(one.accountId)).toMatchObject({ removes_at: mail.sent[0].removesAt });
  });

  it('says one is open when another ask got there first while this one was sending', async () => {
    const one = await owner();
    const mail = mailer();
    await prove(one);
    const sendNotice = async () => {
      expect(await askForPasskeyRemoval(one.env, one, mail)).toEqual({ reason: 'started' });
    };
    expect(await askForPasskeyRemoval(one.env, one, { sendNotice })).toEqual({ reason: 'already_open' });
  });

  it('mails each verified address once, separately, and never an unverified one', async () => {
    const one = await owner({ others: ['second@example.com'] });
    await seedAccountEmail({ accountId: one.accountId, address: 'unverified@example.com', testEnv: one.env });
    await prove(one);
    await askForPasskeyRemoval(one.env, one);
    const addresses = ['person@example.com', 'second@example.com'];
    expect(one.env.EMAIL.sent.map(({ to }) => to).sort()).toEqual(addresses);
    for (const message of one.env.EMAIL.sent) {
      const others = addresses.filter((address) => address !== message.to);
      for (const other of others) expect(JSON.stringify(message)).not.toContain(other);
    }
  });

  it('sends nothing and moves nothing while a request is open', async () => {
    const one = await owner();
    const mail = mailer();
    await ask(one, mail);
    const before = await row(one.accountId);
    at(T0 + DAY);
    expect(await ask(one, mail)).toEqual({ reason: 'already_open' });
    expect(mail.sent).toHaveLength(1);
    expect(await row(one.accountId)).toEqual(before);
  });

  it('leaves no request, and says why, when a notice or the save fails', async () => {
    const one = await owner({ others: ['second@example.com'] });
    const mail = mailer();
    mail.fail.set('second@example.com', new Error('down'));
    expect(await ask(one, mail)).toEqual({ reason: 'notice_failed' });
    expect(await row(one.accountId)).toBeNull();
    mail.fail.clear();

    const broken = {
      ...one.env,
      DB: { prepare: (sql) => {
        if (sql.includes('INSERT INTO passkey_removals')) throw new Error('down');
        return workerEnv.DB.prepare(sql);
      } },
    };
    expect(await ask({ ...one, env: broken }, mail)).toEqual({ reason: 'not_saved' });
    expect(await row(one.accountId)).toBeNull();

    const paused = { ...one, env: { ...one.env, EMAIL_PATH_DISABLED: 'true' } };
    expect(await ask(paused, mail)).toEqual({ reason: 'notice_failed' });
    // Two of the day's three are used. The paused one sent nothing, so it isn't the third.
    expect(await ask(one, mail)).toEqual({ reason: 'started' });
  });

  it.each([
    ['used', (accountId) => workerEnv.DB.prepare('UPDATE passkey_credentials SET last_used_at=? WHERE account_id=?').bind(Date.now(), accountId).run()],
    ['added', (accountId) => seedCredential({ accountId, credentialId: 'added', createdAt: Date.now() })],
  ])('starts nothing when a passkey is %s while the notices go out', async (_, act) => {
    const one = await owner();
    const sendNotice = vi.fn(async () => { await act(one.accountId); });
    expect(await ask(one, { sendNotice })).toEqual({ reason: 'passkey_used' });
    expect(await row(one.accountId)).toBeNull();
  });

  it('starts afresh after a stop, carrying nothing over', async () => {
    const one = await owner();
    const email = await workerEnv.DB.prepare('SELECT id FROM account_emails WHERE account_id=?').bind(one.accountId).first('id');
    await hold(one.accountId, { told: { [email]: DUE }, toldAllFor: DUE });
    at(DUE - HOUR);
    await one.passkey.signIn(one.env);
    expect(await getPasskeyRemoval(one.env, one.accountId)).toEqual({ state: 'stopped', removesAt: DUE, canAsk: true });
    at(DUE - HOUR + MINUTE);
    expect(await ask(one, mailer())).toMatchObject({ reason: 'started' });
    expect(await row(one.accountId)).toMatchObject({
      requested_at: Date.now(), removes_at: Date.now() + 7 * DAY, told: '{}', told_all_for: null,
    });
  });

  it('never removes a passkey itself, whatever the session has proved', async () => {
    const one = await owner();
    await prove(one, { withPasskeyProof: true });
    await askForPasskeyRemoval(one.env, one, mailer());
    await runPasskeyRemovals(one.env, mailer());
    expect(await passkeys(one.accountId)).toBe(1);
  });
});

describe('what stops it', () => {
  // Each starts from a request the next run would otherwise carry out.
  async function expectStopped(one) {
    expect(await getPasskeyRemoval(one.env, one.accountId)).toMatchObject({ state: 'stopped', removesAt: DUE });
    const before = await passkeys(one.accountId);
    const mail = mailer();
    await runPasskeyRemovals(one.env, mail);
    expect(mail.sent.map(({ address, kind }) => [address, kind])).toEqual([['person@example.com', 'stopped']]);
    expect(await passkeys(one.accountId)).toBe(before);
    expect(await row(one.accountId)).toBeNull();
  }

  it('would have been removed, had nothing stopped it', async () => {
    const one = await owner();
    await holdReady(one.accountId);
    await runPasskeyRemovals(one.env, mailer());
    expect(await passkeys(one.accountId)).toBe(0);
  });

  it('signing in with the passkey', async () => {
    const one = await owner();
    await holdReady(one.accountId);
    await one.passkey.signIn(one.env);
    await expectStopped(one);
  });

  it.each([
    ['a change', '/account/credential-change/proof/passkey', {}],
    ['the download', '/account/export/proof/passkey', {}],
    ['closing the sign-in', '/account/delete/proof/passkey', { purpose: 'delete' }],
  ])('confirming %s with the passkey', async (_, path, body) => {
    const one = await owner({ OWNER_EXPORT_ENABLED: 'true' });
    await holdReady(one.accountId);
    one.session = await seedSession(one.accountId, { nowMs: Date.now(), testEnv: one.env });
    const started = await post(one, `${path}/start`, body);
    expect(started.status).toBe(200);
    const { options } = await started.json();
    const finished = await post(one, `${path}/finish`, { ...body, response: await one.passkey.sign(options) });
    expect(finished.status).toBe(200);
    await expectStopped(one);
  });

  it('deleting a hosted backup with the passkey', async () => {
    const one = await owner();
    const instance_id = '11111111-1111-1111-1111-111111111111';
    await upsertSpbBinding(workerEnv.DB, { accountId: one.accountId, instanceId: instance_id, tokenHash: 'writer', nowMs: T0 - DAY });
    await holdReady(one.accountId);
    one.session = await seedSession(one.accountId, { nowMs: Date.now(), testEnv: one.env });
    const started = await post(one, '/services/backup/erase/start', { instance_id, method: 'passkey', ack_sole_copy: true });
    expect(started.status).toBe(200);
    const { id, options } = await started.json();
    const finished = await post(one, '/services/backup/erase/finish', { instance_id, id, assertion: await one.passkey.sign(options) });
    expect(finished.status).toBe(202);
    await expectStopped(one);
  });

  it('adding a passkey', async () => {
    const one = await owner();
    await holdReady(one.accountId);
    one.session = await seedSession(one.accountId, { nowMs: Date.now(), testEnv: one.env });
    await prove({ ...one, sessionIdHash: one.session.idHash }, { withPasskeyProof: true });
    await seedPasskeyChallenge({ challenge: 'register', purpose: 'register', accountId: one.accountId });
    verifyRegistrationResponse.mockResolvedValue({
      verified: true,
      registrationInfo: {
        credential: { id: 'new-passkey', publicKey: new Uint8Array([1]), counter: 0, transports: ['internal'] },
        aaguid: '00000000-0000-0000-0000-000000000000',
        credentialDeviceType: 'multiDevice', credentialBackedUp: true,
      },
    });
    const clientDataJSON = base64UrlEncode(new TextEncoder().encode(JSON.stringify({ challenge: 'register' })));
    const response = await post(one, '/passkey/register/finish', {
      response: { id: 'new-passkey', rawId: 'new-passkey', type: 'public-key', response: { clientDataJSON, attestationObject: 'x', transports: ['internal'] } },
    });
    expect(response.status).toBe(200);
    await expectStopped(one);
  });

  it('using one of two passkeys and then removing it', async () => {
    const one = await owner();
    await seedCredential({ accountId: one.accountId, credentialId: 'kept', createdAt: T0 - DAY });
    await holdReady(one.accountId);
    await one.passkey.signIn(one.env);
    at(DUE + 2 * MINUTE);
    await removePasskey(workerEnv.DB, { credentialId: one.passkey.id, accountId: one.accountId, nowMs: Date.now() });
    await expectStopped(one);
    expect(await passkeys(one.accountId)).toBe(1);
  });

  it.each([
    ['a passkey is used', (one) => one.passkey.signIn(one.env)],
    ['a passkey is added', (one) => seedCredential({ accountId: one.accountId, credentialId: 'added', createdAt: Date.now() })],
    ['a close is confirmed', (one) => close(one.accountId, 'requested')],
  ])('removes nothing when %s between the read and the removal', async (_, act) => {
    const one = await owner();
    await holdReady(one.accountId);
    const before = await passkeys(one.accountId);
    await runPasskeyRemovals(beforeRemoval(one.env, () => act(one)), mailer());
    expect(await passkeys(one.accountId)).toBeGreaterThanOrEqual(before);
    expect(await row(one.accountId)).not.toBeNull();
  });
});

describe('the second notice', () => {
  const NOTICE = DUE - 25 * HOUR;

  it('tells an address again when the date moves, and not before', async () => {
    const one = await owner({ others: ['flaky@example.com'] });
    const mail = mailer();
    await hold(one.accountId);
    mail.fail.set('flaky@example.com', new Error('down'));
    for (let now = NOTICE; now < DUE + 3 * DAY; now += 15 * MINUTE) {
      at(now);
      await runPasskeyRemovals(one.env, mail);
    }
    const early = mail.to('person@example.com').length;
    expect(early).toBeLessThanOrEqual(1);
    expect(await passkeys(one.accountId)).toBe(1);
    expect(await getPasskeyRemoval(one.env, one.accountId)).toMatchObject({ state: 'open', heldUp: true });

    mail.fail.clear();
    let removedAt = null;
    for (let now = DUE + 3 * DAY; removedAt === null && now < DUE + 8 * DAY; now += 15 * MINUTE) {
      at(now);
      await runPasskeyRemovals(one.env, mail);
      if (!await passkeys(one.accountId)) removedAt = now;
    }
    expect(removedAt).not.toBeNull();
    for (const address of ['person@example.com', 'flaky@example.com']) {
      const last = mail.to(address).at(-1);
      expect(last.moved).toBe(true);
      expect(last.removesAt).toBeLessThanOrEqual(removedAt);
      expect(removedAt - last.removesAt).toBeLessThanOrEqual(15 * MINUTE);
      expect(last.removesAt - last.at).toBeGreaterThanOrEqual(DAY);
    }
  });

  it.each([
    ['half sent', (email) => ({ told: { [email]: DUE } })],
    ['finished', (email) => ({ told: { [email]: DUE }, toldAllFor: DUE })],
  ])('starts again for everybody after a long gap, when it was %s', async (_, state) => {
    const one = await owner({ others: ['second@example.com'] });
    const email = await workerEnv.DB.prepare('SELECT id FROM account_emails WHERE account_id=? AND is_primary=1').bind(one.accountId).first('id');
    await hold(one.accountId, state(email));
    const mail = mailer();
    mail.fail.set('person@example.com', new Error('down'));
    mail.fail.set('second@example.com', new Error('down'));
    const back = DUE + 21 * DAY;
    for (const now of [back, back + 15 * MINUTE, back + DAY]) {
      at(now);
      await runPasskeyRemovals(one.env, mail);
      expect(await passkeys(one.accountId)).toBe(1);
    }
    mail.fail.clear();
    for (let now = back + DAY; await passkeys(one.accountId) && now < back + 5 * DAY; now += 15 * MINUTE) {
      at(now);
      await runPasskeyRemovals(one.env, mail);
    }
    expect(await passkeys(one.accountId)).toBe(0);
    for (const address of ['person@example.com', 'second@example.com']) {
      expect(mail.to(address)).toHaveLength(1);
      expect(Date.now() - mail.to(address)[0].at).toBeGreaterThanOrEqual(DAY);
    }
  });

  it('stops sending a time once it is less than a day away', async () => {
    const one = await owner({ others: ['second@example.com', 'third@example.com'] });
    await hold(one.accountId);
    at(DUE - DAY - MINUTE);
    const mail = mailer();
    const sendNotice = async (notice) => {
      await mail.sendNotice(notice);
      at(Date.now() + 2 * MINUTE);
    };
    await runPasskeyRemovals(one.env, { sendNotice });
    expect(mail.sent).toHaveLength(1);
    expect((await row(one.accountId)).told_all_for).toBeNull();
    await runPasskeyRemovals(one.env, mail);
    expect((await row(one.accountId)).removes_at).toBeGreaterThan(DUE);
  });

  it('waits for an address verified while it was sending', async () => {
    const one = await owner();
    await hold(one.accountId);
    at(NOTICE);
    const mail = mailer();
    const sendNotice = async (notice) => {
      await mail.sendNotice(notice);
      if (mail.sent.length === 1) {
        await seedAccountEmail({ accountId: one.accountId, address: 'late@example.com', verifiedAt: Date.now(), testEnv: one.env });
      }
    };
    await runPasskeyRemovals(one.env, { sendNotice });
    expect((await row(one.accountId)).told_all_for).toBeNull();
    at(NOTICE + 15 * MINUTE);
    await runPasskeyRemovals(one.env, { sendNotice });
    expect(mail.sent.map(({ address }) => address)).toEqual(['person@example.com', 'late@example.com']);
    expect((await row(one.accountId)).told_all_for).toBe(DUE);
  });

  it('records nothing against a newer request or a newer date', async () => {
    const one = await owner({ others: ['second@example.com'] });
    await hold(one.accountId);
    at(NOTICE);
    // The same removal time, so only the request itself tells the two apart.
    const newer = { requestedAt: NOTICE, removesAt: DUE };
    const sendNotice = vi.fn(async () => {
      await workerEnv.DB.prepare('DELETE FROM passkey_removals').run();
      await hold(one.accountId, newer);
    });
    await runPasskeyRemovals(one.env, { sendNotice });
    expect(sendNotice).toHaveBeenCalledTimes(1);
    expect(await row(one.accountId)).toMatchObject({ requested_at: NOTICE, removes_at: DUE, told: '{}', told_all_for: null });

    await workerEnv.DB.prepare('UPDATE passkey_removals SET requested_at=?, removes_at=?').bind(T0, DUE).run();
    const moving = vi.fn(async () => {
      await workerEnv.DB.prepare('UPDATE passkey_removals SET removes_at=?').bind(DUE + DAY).run();
    });
    await runPasskeyRemovals(one.env, { sendNotice: moving });
    expect(moving).toHaveBeenCalledTimes(1);
    expect(await row(one.accountId)).toMatchObject({ removes_at: DUE + DAY, told: '{}', told_all_for: null });
  });

  it('waits while the sign-in is closing, for the notice and for the removal', async () => {
    const one = await owner();
    await hold(one.accountId);
    await close(one.accountId);
    const mail = mailer();
    at(NOTICE);
    await runPasskeyRemovals(one.env, mail);
    expect(mail.sent).toEqual([]);
    await workerEnv.DB.prepare('UPDATE passkey_removals SET told_all_for=removes_at').run();
    at(DUE + MINUTE);
    await runPasskeyRemovals(one.env, mail);
    expect(await passkeys(one.accountId)).toBe(1);
  });

  it('drops a request with no passkey left, and tells nobody', async () => {
    const one = await owner();
    await hold(one.accountId);
    await workerEnv.DB.prepare('UPDATE passkey_credentials SET revoked_at=?').bind(T0 + MINUTE).run();
    at(NOTICE);
    const mail = mailer();
    await runPasskeyRemovals(one.env, mail);
    expect(mail.sent).toEqual([]);
    expect(await row(one.accountId)).toBeNull();
  });

  it('is sent in the language the request was made in', async () => {
    const one = await owner();
    await withRequestLocale({ locale: 'de' }, () => ask(one, mailer()));
    at(NOTICE);
    const mail = mailer();
    await withRequestLocale({ locale: 'en-US' }, () => runPasskeyRemovals(one.env, mail));
    expect(mail.sent).toMatchObject([{ kind: 'day_before', locale: 'de', requestedAt: T0, moved: false }]);
  });
});

describe('an address the email service refuses', () => {
  const both = { others: ['dead@example.com'] };
  const NOTICE = DUE - 25 * HOUR;

  it('is passed over, as long as another address got the notice', async () => {
    const one = await owner(both);
    const mail = mailer();
    mail.fail.set('dead@example.com', refusedError());
    expect(await ask(one, mail)).toMatchObject({ reason: 'started' });
    at(NOTICE);
    await runPasskeyRemovals(one.env, mail);
    expect((await row(one.accountId)).told_all_for).toBe(DUE);
    at(DUE);
    await runPasskeyRemovals(one.env, mail);
    expect(await passkeys(one.accountId)).toBe(0);
  });

  it('is not enough on its own, and no other failure is passed over', async () => {
    const logs = installConsoleSpy();
    const one = await owner(both);
    const mail = mailer();
    mail.fail.set('dead@example.com', refusedError());
    mail.fail.set('person@example.com', refusedError());
    expect(await ask(one, mail)).toEqual({ reason: 'notice_failed' });
    expect(JSON.stringify(logs.calls)).toContain('nobody_told');
    await hold(one.accountId);
    at(NOTICE);
    await runPasskeyRemovals(one.env, mail);
    expect((await row(one.accountId)).told_all_for).toBeNull();
    mail.fail.delete('person@example.com');
    mail.fail.set('dead@example.com', Object.assign(new Error('busy'), { code: 'E_RATE_LIMIT_EXCEEDED' }));
    await runPasskeyRemovals(one.env, mail);
    expect((await row(one.accountId)).told_all_for).toBeNull();
  });
});

describe('the email that a passkey stopped it', () => {
  async function stopped(options) {
    const one = await owner(options);
    await hold(one.accountId, { locale: 'de' });
    at(T0 + DAY);
    await one.passkey.signIn(one.env);
    return one;
  }

  it('goes to every address once, in the language of the request, and passes over a refused one', async () => {
    const one = await stopped({ others: ['second@example.com', 'dead@example.com'] });
    const mail = mailer();
    mail.fail.set('dead@example.com', refusedError());
    await runPasskeyRemovals(one.env, mail);
    await runPasskeyRemovals(one.env, mail);
    expect(mail.sent.map(({ address }) => address).sort()).toEqual(['person@example.com', 'second@example.com']);
    expect(new Set(mail.sent.map(({ kind, locale }) => `${kind} ${locale}`))).toEqual(new Set(['stopped de']));
    expect(await row(one.accountId)).toBeNull();
  });

  it('is tried again for a day for an address that fails, without mailing the others twice', async () => {
    const one = await stopped({ others: ['flaky@example.com', 'down@example.com'] });
    const mail = mailer();
    mail.fail.set('flaky@example.com', new Error('down'));
    mail.fail.set('down@example.com', new Error('down'));
    const found = Date.now();
    for (let now = found; now < found + DAY; now += 2 * HOUR) {
      at(now);
      if (now === found + 4 * HOUR) mail.fail.delete('flaky@example.com');
      await runPasskeyRemovals(one.env, mail);
      expect(await getPasskeyRemoval(one.env, one.accountId)).toMatchObject({ state: 'stopped' });
    }
    expect(mail.sent.map(({ address }) => address)).toEqual(['person@example.com', 'flaky@example.com']);
    at(found + DAY);
    await runPasskeyRemovals(one.env, mail);
    expect(await row(one.accountId)).toBeNull();
    expect(mail.sent).toHaveLength(2);
  });

  it('still goes to the others when the first address fails', async () => {
    const one = await stopped({ others: ['second@example.com'] });
    const mail = mailer();
    mail.fail.set('person@example.com', new Error('down'));
    await runPasskeyRemovals(one.env, mail);
    expect(mail.sent.map(({ address }) => address)).toEqual(['second@example.com']);
  });

  it('is not sent while the sign-in is closing, and the request goes', async () => {
    const one = await stopped();
    await close(one.accountId);
    const mail = mailer();
    await runPasskeyRemovals(one.env, mail);
    expect(mail.sent).toEqual([]);
    expect(await row(one.accountId)).toBeNull();
  });

  it('goes to nobody else once the owner has asked again, and leaves the new request alone', async () => {
    const one = await stopped({ others: ['second@example.com'] });
    const newer = { requestedAt: T0 + DAY + MINUTE, removesAt: DUE + DAY + MINUTE };
    const sendNotice = vi.fn(async () => {
      await workerEnv.DB.prepare('DELETE FROM passkey_removals').run();
      await hold(one.accountId, newer);
    });
    await runPasskeyRemovals(one.env, { sendNotice });
    expect(sendNotice).toHaveBeenCalledTimes(1);
    expect(await row(one.accountId)).toMatchObject({ requested_at: newer.requestedAt, removes_at: newer.removesAt, told: '{}' });
  });
});

describe('the 15-minute job', () => {
  it("goes on to the next sign-in after one fails, and logs nobody's details", async () => {
    const logs = installConsoleSpy();
    const one = await owner();
    const two = await owner({ email: 'two@example.com' });
    await hold(one.accountId);
    await hold(two.accountId, { removesAt: DUE + MINUTE });
    at(DUE - 24 * HOUR - 30 * MINUTE);
    const mail = mailer();
    mail.fail.set('person@example.com', new Error('could not send to person@example.com'));
    await runPasskeyRemovals(one.env, mail);
    expect(mail.sent.map(({ address }) => address)).toEqual(['two@example.com']);
    at(DUE + MINUTE);
    await runPasskeyRemovals(one.env, mail);
    expect(await passkeys(two.accountId)).toBe(0);
    const ids = await workerEnv.DB.prepare('SELECT id FROM account_emails').all();
    expect(logs.calls.length).toBeGreaterThanOrEqual(2);
    logs.assertNoSecrets([
      one.accountId, two.accountId, 'person@example.com', 'two@example.com', one.passkey.id, two.passkey.id,
      ...ids.results.map(({ id }) => id),
    ]);
  });

  it('runs when the closing work throws, and lets the backup sweep run when it throws itself', async () => {
    installConsoleSpy();
    const one = await owner();
    await holdReady(one.accountId);
    const prepared = [];
    const failing = (broken) => ({
      ...one.env,
      DB: {
        prepare: (sql) => {
          prepared.push(sql);
          if (broken(sql)) throw new Error('down');
          return workerEnv.DB.prepare(sql);
        },
        batch: (statements) => workerEnv.DB.batch(statements),
      },
    });
    await expect(everyQuarterHour(failing((sql) => sql.includes('passkey_removals')))).resolves.toBeUndefined();
    expect(prepared.some((sql) => sql.includes('spb_closure_backups'))).toBe(true);
    expect(await passkeys(one.accountId)).toBe(1);

    await expect(everyQuarterHour(failing((sql) => sql.includes('account_deletions') && !sql.includes('passkey_removals'))))
      .rejects.toThrow('down');
    expect(await passkeys(one.accountId)).toBe(0);
  });
});
