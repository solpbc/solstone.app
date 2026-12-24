import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { env as workerEnv } from 'cloudflare:test';
import worker from '../src/index.js';
import { signEnableResume } from '../src/enable.js';
import { reclaimProofCookie } from '../src/spb-closure.js';
import { htmlText } from '../../i18n/account.mjs';
import {
  makeTestEnv,
  recordingDb,
  resetDb,
  responseSnapshot,
  rowCount,
  seedAccount,
  startRequest,
  stubTurnstile,
  verifyRequest,
} from './helpers.js';

const VALID_ENABLE_NONCE = '2'.repeat(52);
const ORIGIN = 'https://services.solstone.app';
const FORMS = [
  { form: 'sign-in', path: '/signin/start', codePath: '/signin/verify' },
  { form: 'reclaim', path: '/backup/reclaim/signin', codePath: '/backup/reclaim/verify' },
];
// Every way a request can send no code, how to get there, and the sentence that says so.
const NO_CODE = [
  { outcome: 'failed bot check', message: 'account.signin.nocodecheck', earlierCode: true, turnstile: false },
  { outcome: 'malformed address', message: 'account.signin.nocodeaddress', address: '"><b>someone@example' },
  { outcome: 'email path off', message: 'account.signin.nocodenotsent', env: { EMAIL_PATH_DISABLED: 'true' } },
  { outcome: 'network limit', message: 'account.signin.nocodenetworklimit', earlierCode: true, before: { count: 10, sameNetwork: true } },
  { outcome: 'address limit', message: 'account.signin.nocodeaddresslimit', earlierCode: true, before: { count: 5 } },
  { outcome: 'failed send', message: 'account.signin.nocodenotsent', env: { emailSendError: true } },
];
const CASES = FORMS.flatMap((form) => NO_CODE.map((outcome) => ({ ...form, ...outcome })));

function post(path, email, { ip = '203.0.113.10', cookie = '', ...fields } = {}) {
  const request = startRequest(email, { 'CF-Connecting-IP': ip, ...(cookie && { Cookie: cookie }) }, fields);
  return new Request(`${ORIGIN}${path}`, request);
}

// Brings about one no-code outcome for `email` and returns the response and what was mailed.
async function reach({ path, turnstile = true, env = {}, before, address }, email, options = {}) {
  stubTurnstile(true);
  const testEnv = makeTestEnv({ DB: options.DB, ...env });
  for (let i = 0; i < (before?.count || 0); i++) {
    await worker.fetch(before.sameNetwork
      ? post(path, `other-${i}@example.net`)
      : post(path, email, { ip: `203.0.113.${100 + i}` }), testEnv);
  }
  const sentBefore = testEnv.EMAIL.sent.length;
  stubTurnstile(turnstile);
  const response = await worker.fetch(post(path, address || email, options), testEnv);
  return { response, sent: testEnv.EMAIL.sent.length - sentBefore, testEnv };
}

describe('/signin/start', () => {
  beforeEach(async () => {
    await resetDb();
    stubTurnstile(true);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('does not read account_emails on the admit path', async () => {
    const statements = [];
    const testEnv = makeTestEnv({ DB: recordingDb(workerEnv.DB, statements) });
    await worker.fetch(startRequest('new@example.com'), testEnv);
    expect(statements.some((sql) => /account_emails/i.test(sql))).toBe(false);
  });

  it('writes an OTP row for every admitted request', async () => {
    const testEnv = makeTestEnv();
    await worker.fetch(startRequest('new@example.com'), testEnv);
    expect(await rowCount('otp_tokens')).toBe(1);
    expect(testEnv.EMAIL.sent).toHaveLength(1);
  });

  it('sends an OTP email without sign-in links', async () => {
    const testEnv = makeTestEnv();
    await worker.fetch(startRequest('email@example.com'), testEnv);
    const message = testEnv.EMAIL.sent[0];
    const body = `${message.text}\n${message.html}`;
    const finishPath = ['/signin', 'finish'].join('/');

    expect(message.subject).toMatch(/^your sol pbc sign-in code: \d{3} \d{3}$/);
    expect(message.from).toBe('solstone services <support@solstone.app>');
    expect(message.replyTo).toBe('support@solstone.app');
    expect(message).not.toHaveProperty('List-Unsubscribe');
    expect(message.text).toMatch(/10 minute/i);
    expect(message.html).toContain(message.subject.match(/\d{3} \d{3}$/)[0]);
    expect(body).not.toContain(finishPath);
    expect(body).not.toContain('http://');
    expect(body).not.toContain('https://');
  });

  it.each(CASES)('says no code was sent on the $form form: $outcome', async (branch) => {
    const email = 'person@example.com';
    const { response, sent } = await reach(branch, email);
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(response.headers.has('Set-Cookie')).toBe(false);
    expect(sent).toBe(0);
    expect(body).toContain(`action="${branch.path}"`);
    expect(body).toContain(`<p id="no-code" class="error">${htmlText(branch.message)}</p>`);
    expect(body).toContain(branch.address ? 'value="&quot;&gt;&lt;b&gt;someone@example"' : `value="${email}"`);
    // An earlier code survives a limit or a failed check, so the page to type it into stays in reach.
    const codeLink = `href="${branch.codePath}?email=person%40example.com"`;
    if (branch.earlierCode) expect(body).toContain(codeLink);
    else expect(body).not.toContain(branch.codePath);
  });

  it.each([{ outcome: 'admitted' }, ...NO_CODE])('answers alike with and without a sign-in: $outcome', async (branch) => {
    const known = 'known@example.com';
    const unknown = 'other@example.com';
    const seen = [];
    for (const email of [known, unknown]) {
      await resetDb();
      await seedAccount({ email: known });
      const statements = [];
      const { response } = await reach({ path: '/signin/start', ...branch }, email, { DB: recordingDb(workerEnv.DB, statements) });
      expect(statements.some((sql) => /\baccounts?\b|account_emails/i.test(sql))).toBe(false);
      const { status, headers, bytes } = await responseSnapshot(response);
      const plain = (text) => text.replaceAll(encodeURIComponent(email), 'ADDRESS').replaceAll(email, 'ADDRESS');
      seen.push({ status, headers: headers.map(([k, v]) => [k, plain(v)]), body: plain(new TextDecoder().decode(new Uint8Array(bytes))) });
    }
    expect(seen[0]).toEqual(seen[1]);

    // The two addresses really do differ: only one opens an existing sign-in.
    const landed = [];
    for (const email of [known, unknown]) {
      stubTurnstile(true);
      const testEnv = makeTestEnv();
      await testEnv.DB.prepare('DELETE FROM rate_buckets').run();
      await worker.fetch(post('/signin/start', email), testEnv);
      const code = codeFromSubject(testEnv.EMAIL.sent[0].subject);
      landed.push((await worker.fetch(verifyRequest({ email, code }), testEnv)).headers.get('Location'));
    }
    expect(landed).toEqual(['/', '/?welcome=1']);
  });

  it('keeps the reclaim form up when the browser still holds a confirmed-email cookie', async () => {
    const cookie = (await reclaimProofCookie(makeTestEnv(), 'test-mailbox', Date.now())).split(';')[0];
    const { response } = await reach({ path: '/backup/reclaim/signin', turnstile: false }, 'person@example.com', { cookie });
    expect(await response.text()).toContain('action="/backup/reclaim/signin"');
  });

  it('keeps a journal hand-off through a request that sent no code', async () => {
    const { next, nextSig } = await signEnableResume('/enable/spl', `?nonce=${VALID_ENABLE_NONCE}`, makeTestEnv());
    const { response } = await reach({ path: '/signin/start', turnstile: false }, 'person@example.com', { next, nextSig });
    const body = await response.text();
    expect(body).toContain(`name="next" value="${next}"`);
    expect(body).toContain(`name="next_sig" value="${nextSig}"`);

    // The link to the code page keeps it too, with a language chosen.
    stubTurnstile(false);
    const french = await worker.fetch(post('/signin/start?lang=fr', 'person@example.com', { next, nextSig }), makeTestEnv());
    const href = (await french.text()).match(/href="(\/signin\/verify[^"]*)"/)[1].replaceAll('&amp;', '&');
    expect(Object.fromEntries(new URL(href, ORIGIN).searchParams)).toEqual({ email: 'person@example.com', next, next_sig: nextSig, lang: 'fr' });
  });

  it('does not set a session cookie', async () => {
    const response = await worker.fetch(startRequest('new@example.com'), makeTestEnv());
    expect(response.headers.has('Set-Cookie')).toBe(false);
  });

  it('rejects a missing csrf token before side effects', async () => {
    const response = await worker.fetch(
      startRequest('missing-csrf@example.com', {}, { csrf: null }),
      makeTestEnv()
    );
    await expectStartCsrfRejected(response);
  });

  it('rejects a wrong csrf token before side effects', async () => {
    const response = await worker.fetch(
      startRequest('wrong-csrf@example.com', {}, { csrf: 'wrong' }),
      makeTestEnv()
    );
    await expectStartCsrfRejected(response);
  });

  it('rejects an unparseable csrf body before side effects', async () => {
    const response = await worker.fetch(
      new Request('https://services.solstone.app/signin/start', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: '{"email":"json@example.com"}',
      }),
      makeTestEnv()
    );
    await expectStartCsrfRejected(response);
  });

  it('accepts the csrf token rendered on the landing form', async () => {
    const testEnv = makeTestEnv();
    const landing = await worker.fetch(new Request('https://services.solstone.app/?signin'), testEnv);
    const csrf = extractCsrf(await landing.text());
    const response = await worker.fetch(
      startRequest('roundtrip@example.com', {}, { csrf }),
      testEnv
    );

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/signin/verify?email=roundtrip%40example.com');
    expect(await rowCount('otp_tokens')).toBe(1);
    expect(testEnv.EMAIL.sent).toHaveLength(1);
  });

  it('preserves valid resume fields on the verify redirect', async () => {
    const testEnv = makeTestEnv();
    const resume = await signEnableResume('/enable/spl', `?nonce=${VALID_ENABLE_NONCE}`, testEnv);
    const response = await worker.fetch(
      startRequest('resume@example.com', {}, {
        next: resume.next,
        nextSig: resume.nextSig,
      }),
      testEnv
    );

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toContain(`next=${encodeURIComponent(resume.next)}`);
    expect(response.headers.get('Location')).toContain(`next_sig=${encodeURIComponent(resume.nextSig)}`);
  });

  it('bumps rate buckets before writing the OTP row', async () => {
    const statements = [];
    const testEnv = makeTestEnv({ DB: recordingDb(workerEnv.DB, statements) });
    await worker.fetch(startRequest('new@example.com'), testEnv);
    const firstRateBucket = statements.findIndex((sql) => /INSERT INTO rate_buckets/i.test(sql));
    const firstOtp = statements.findIndex((sql) => /INSERT INTO otp_tokens/i.test(sql));
    expect(firstRateBucket).toBeGreaterThanOrEqual(0);
    expect(firstOtp).toBeGreaterThan(firstRateBucket);
  });

  it('runs the csrf hash plus four start hash operations on every token-admitted branch', async () => {
    await expectHashWorkForBranch({
      email: 'admit@example.com',
      ip: '203.0.113.51',
      setup: async () => {
        await resetDb();
        stubTurnstile(true);
      },
    });
    await expectHashWorkForBranch({
      email: 'turnstile@example.com',
      ip: '203.0.113.52',
      setup: async () => {
        await resetDb();
        stubTurnstile(false);
      },
    });
    await expectHashWorkForBranch({
      email: 'not-an-email',
      ip: '203.0.113.53',
      setup: async () => {
        await resetDb();
        stubTurnstile(true);
      },
    });
    await expectHashWorkForBranch({
      email: 'ip-cap@example.com',
      ip: '203.0.113.54',
      setup: async () => {
        await resetDb();
        stubTurnstile(true);
        const setupEnv = makeTestEnv();
        for (let i = 0; i < 10; i++) {
          await worker.fetch(startRequest(`ip-cap-${i}@example.com`, { 'CF-Connecting-IP': '203.0.113.54' }), setupEnv);
        }
      },
    });
    await expectHashWorkForBranch({
      email: 'email-cap@example.com',
      ip: '203.0.113.65',
      setup: async () => {
        await resetDb();
        stubTurnstile(true);
        const setupEnv = makeTestEnv();
        for (let i = 0; i < 5; i++) {
          await worker.fetch(startRequest('email-cap@example.com', { 'CF-Connecting-IP': `203.0.113.${60 + i}` }), setupEnv);
        }
      },
    });
    await expectHashWorkForBranch({
      email: 'send-fail@example.com',
      ip: '203.0.113.66',
      env: makeTestEnv({ emailSendError: true }),
      setup: async () => {
        await resetDb();
        stubTurnstile(true);
      },
    });
  });

  it('rolls back the OTP row when email send fails', async () => {
    const testEnv = makeTestEnv({ emailSendError: true });
    const response = await worker.fetch(startRequest('send-fail@example.com'), testEnv);
    expect(response.status).toBe(200);
    expect(await rowCount('otp_tokens')).toBe(0);
    expect(testEnv.EMAIL.sent).toHaveLength(0);
  });

  it('email cap skips the OTP write and leaves the prior row verifiable', async () => {
    const testEnv = makeTestEnv();
    for (let i = 0; i < 5; i++) {
      await worker.fetch(startRequest('cap@example.com', { 'CF-Connecting-IP': `203.0.113.${70 + i}` }), testEnv);
    }
    const code = codeFromSubject(testEnv.EMAIL.sent.at(-1).subject);

    const capped = await worker.fetch(
      startRequest('cap@example.com', { 'CF-Connecting-IP': '203.0.113.80' }),
      testEnv
    );
    expect(capped.status).toBe(200);
    expect(testEnv.EMAIL.sent).toHaveLength(5);
    expect(await rowCount('otp_tokens')).toBe(1);

    const verified = await worker.fetch(verifyRequest({ email: 'cap@example.com', code }), testEnv);
    expect(verified.status).toBe(303);
    expect(verified.headers.get('Location')).toBe('/?welcome=1');
  });
});

async function expectHashWorkForBranch({ email, ip, setup, env = makeTestEnv() }) {
  await setup();
  const inputs = [];
  const originalDigest = crypto.subtle.digest.bind(crypto.subtle);
  vi.spyOn(crypto.subtle, 'digest').mockImplementation((algorithm, data) => {
    inputs.push(new TextDecoder().decode(data));
    return originalDigest(algorithm, data);
  });

  await worker.fetch(startRequest(email, { 'CF-Connecting-IP': ip }), env);

  expect(inputs).toHaveLength(5);
  expect(inputs[0]).toBe('csrf:accounttest-hmac-pepper');
  expect(inputs[1]).toMatch(/^\d{6}test-hmac-pepper$/);
  expect(inputs[2]).toBe(`${email.trim().toLowerCase()}test-hmac-pepper`);
  expect(inputs[3]).toBe(`signin_ip:${ip}test-hmac-pepper`);
  expect(inputs[4]).toBe(`signin_email:${email.trim().toLowerCase()}test-hmac-pepper`);
  vi.restoreAllMocks();
}

async function expectStartCsrfRejected(response) {
  const body = await response.text();
  expect(response.status).toBe(403);
  expect(body).toContain('email security');
  expect(body).toContain('https://services.solstone.app');
  expect(await rowCount('otp_tokens')).toBe(0);
  expect(await rowCount('rate_buckets')).toBe(0);
  expect(response.headers.has('Set-Cookie')).toBe(false);
}

function extractCsrf(body) {
  return body.match(/name="csrf" value="([^"]+)"/)?.[1] || '';
}

function codeFromSubject(subject) {
  const match = subject.match(/: (\d{3}) (\d{3})$/);
  return `${match[1]}${match[2]}`;
}
