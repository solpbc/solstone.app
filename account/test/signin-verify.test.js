import { env as workerEnv } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import { verifyError } from '../src/html.js';
import { signEnableResume } from '../src/enable.js';
import {
  extractCookieToken,
  makeTestEnv,
  resetDb,
  responseSnapshot,
  rowCount,
  seedAccount,
  seedAccountEmail,
  seedOtp,
  verifyRequest,
} from './helpers.js';

const VALID_ENABLE_NONCE = '2'.repeat(52);

describe('/signin/verify', () => {
  beforeEach(async () => {
    await resetDb();
  });

  it('accepts a code typed with full-width digits', async () => {
    const email = 'fullwidth@example.com';
    await seedOtp({ email, options: { code: '012345' } });
    const response = await worker.fetch(verifyRequest({ email, code: '０１２３４５' }), makeTestEnv());
    expect(response.status).toBe(303);
    expect(extractCookieToken(response.headers.get('Set-Cookie') || '')).toBeTruthy();
  });

  it('renders a hidden email field for a valid email query', async () => {
    const response = await worker.fetch(
      new Request('https://services.solstone.app/signin/verify?email=Person%40Example.com'),
      makeTestEnv()
    );
    const body = await response.text();
    expect(response.status).toBe(200);
    expect(body).toContain('code sent to <strong>person@example.com</strong>');
    expect(body).toContain('type="hidden" name="email" value="person@example.com"');
    expect(body).not.toContain('type="email"');
  });

  it('sends "request a new code" back to the form it came from, with any journal hand-off', async () => {
    const testEnv = makeTestEnv();
    const page = async (path) => (await worker.fetch(new Request(`https://services.solstone.app${path}`), testEnv)).text();
    const { next, nextSig } = await signEnableResume('/enable/spl', `?nonce=${'2'.repeat(52)}`, testEnv);
    const resume = `next=${encodeURIComponent(next)}&next_sig=${encodeURIComponent(nextSig)}`;
    expect(await page('/signin/verify?email=a%40example.com')).toContain('href="/?signin"');
    expect(await page(`/signin/verify?email=a%40example.com&${resume}`)).toContain(`href="/?signin&amp;${resume.replace('&', '&amp;')}"`);
    expect(await page('/backup/reclaim/verify?email=a%40example.com')).toContain('href="/backup/reclaim?confirm"');
    // Choosing a language rewrites the link and must keep the hand-off.
    const french = await page(`/signin/verify?email=a%40example.com&${resume}&lang=fr`);
    const link = new URL(french.match(/href="(\/\?signin[^"]*)"/)[1].replaceAll('&amp;', '&'), 'https://services.solstone.app');
    expect(Object.fromEntries(link.searchParams)).toEqual({ signin: '', next, next_sig: nextSig, lang: 'fr' });
  });

  it.each(['/signin/verify', '/backup/reclaim/verify'])('sends no referrer from %s, whose URL carries the email', async (path) => {
    const response = await worker.fetch(new Request(`https://services.solstone.app${path}?email=a%40example.com`), makeTestEnv());
    expect(response.headers.get('Referrer-Policy')).toBe('no-referrer');
  });

  it('treats an invalid email query as the bare verify form', async () => {
    const response = await worker.fetch(
      new Request('https://services.solstone.app/signin/verify?email=not-an-email'),
      makeTestEnv()
    );
    const body = await response.text();
    expect(response.status).toBe(200);
    expect(body).toContain('enter your email and the 6-digit code we sent you.');
    expect(body).toContain('type="email"');
  });

  it('falls through to 404 for the deleted finish route', async () => {
    const response = await worker.fetch(
      new Request('https://services.solstone.app/signin/finish?n=anything'),
      makeTestEnv()
    );
    expect(response.status).toBe(404);
  });

  it('does not sign an owner into a sign-in that only added their address', async () => {
    const other = await seedAccount({ email: 'someone-else@example.com' });
    await seedAccountEmail({ accountId: other.accountId, address: 'owner@example.com' });
    const { code, emailLowerHash } = await seedOtp({ email: 'owner@example.com' });

    const response = await worker.fetch(verifyRequest({ email: 'owner@example.com', code }), makeTestEnv());
    expect(response.status).toBe(303);

    const sessions = await workerEnv.DB.prepare('SELECT account_id FROM sessions').all();
    expect(sessions.results).toHaveLength(1);
    expect(sessions.results[0].account_id).not.toBe(other.accountId);
    const rows = await workerEnv.DB.prepare('SELECT account_id, verified_at FROM account_emails WHERE address_lower_hash = ?')
      .bind(emailLowerHash)
      .all();
    expect(rows.results).toHaveLength(1);
    expect(rows.results[0].account_id).toBe(sessions.results[0].account_id);
    expect(rows.results[0].verified_at).not.toBeNull();
  });

  it('signs an owner into their own sign-in by an address they confirmed', async () => {
    const own = await seedAccount({ email: 'primary@example.com' });
    await seedAccountEmail({ accountId: own.accountId, address: 'second@example.com', verifiedAt: Date.now() });
    const { code } = await seedOtp({ email: 'second@example.com' });

    const response = await worker.fetch(verifyRequest({ email: 'second@example.com', code }), makeTestEnv());
    expect(response.status).toBe(303);

    const sessions = await workerEnv.DB.prepare('SELECT account_id FROM sessions').all();
    expect(sessions.results.map((row) => row.account_id)).toEqual([own.accountId]);
    expect(await rowCount('accounts')).toBe(1);
  });

  it('rejects a missing csrf token before account or session writes', async () => {
    const response = await worker.fetch(
      verifyRequest({ email: 'missing-csrf@example.com', code: '123456', csrf: null }),
      makeTestEnv()
    );
    await expectVerifyCsrfRejected(response);
  });

  it('rejects a wrong csrf token before account or session writes', async () => {
    const response = await worker.fetch(
      verifyRequest({ email: 'wrong-csrf@example.com', code: '123456', csrf: 'wrong' }),
      makeTestEnv()
    );
    await expectVerifyCsrfRejected(response);
  });

  it('rejects an unparseable csrf body before account or session writes', async () => {
    const response = await worker.fetch(
      new Request('https://services.solstone.app/signin/verify', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: '{"email":"json@example.com","code":"123456"}',
      }),
      makeTestEnv()
    );
    await expectVerifyCsrfRejected(response);
  });

  it('admits a valid csrf token with rewritten origin and referer headers', async () => {
    const rewritten = 'https://urldefense.com/v3/__https://services.solstone.app__;!!';
    const testEnv = makeTestEnv();
    const seeded = await seedOtp({ email: 'rewritten@example.com', options: { code: '123456' } });
    const response = await worker.fetch(
      verifyRequest({
        email: 'rewritten@example.com',
        code: seeded.code,
        origin: rewritten,
        headers: { Referer: rewritten },
      }),
      testEnv
    );

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/?welcome=1');
    expect(extractCookieToken(response.headers.get('Set-Cookie') || '')).toMatch(/^[A-Za-z0-9_-]+$/);
  });

  it('accepts the csrf token rendered on the verify form', async () => {
    const testEnv = makeTestEnv();
    const seeded = await seedOtp({ email: 'roundtrip@example.com', options: { code: '123456' } });
    const page = await worker.fetch(
      new Request('https://services.solstone.app/signin/verify?email=roundtrip%40example.com'),
      testEnv
    );
    const csrf = extractCsrf(await page.text());
    const response = await worker.fetch(
      verifyRequest({ email: 'roundtrip@example.com', code: seeded.code, csrf }),
      testEnv
    );

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/?welcome=1');
    expect(extractCookieToken(response.headers.get('Set-Cookie') || '')).toMatch(/^[A-Za-z0-9_-]+$/);
    const sessionRow = await workerEnv.DB.prepare('SELECT operator_label, last_user_agent FROM sessions').first();
    expect(sessionRow.operator_label).toBeNull();
  });

  it('rejects malformed email with the generic error and echoes the form value', async () => {
    const response = await worker.fetch(
      verifyRequest({ email: 'not-an-email', code: '123456' }),
      makeTestEnv()
    );
    const body = await response.text();
    expect(response.status).toBe(200);
    expect(body).toContain(verifyError());
    expect(body).toContain('type="email" name="email" value="not-an-email"');
    expect(await rowCount('accounts')).toBe(0);
    expect(await rowCount('sessions')).toBe(0);
  });

  it('rejects malformed code with the generic error and no account or session', async () => {
    const response = await worker.fetch(
      verifyRequest({ email: 'code@example.com', code: '12 34' }),
      makeTestEnv()
    );
    const body = await response.text();
    expect(response.status).toBe(200);
    expect(body).toContain(verifyError());
    expect(await rowCount('accounts')).toBe(0);
    expect(await rowCount('sessions')).toBe(0);
  });

  it('returns the generic error for a code with no matching row', async () => {
    const testEnv = makeTestEnv();
    const noRow = await worker.fetch(
      verifyRequest({ email: 'missing@example.com', code: '123456' }),
      testEnv
    );
    const noRowSnapshot = await responseSnapshot(noRow);

    await seedOtp({ email: 'missing@example.com', options: { code: '111111' } });
    const wrongCode = await worker.fetch(
      verifyRequest({ email: 'missing@example.com', code: '222222' }),
      testEnv
    );
    const wrongCodeSnapshot = await responseSnapshot(wrongCode);
    const body = await noRow.text();

    expect(noRow.status).toBe(200);
    expect(noRow.headers.has('Set-Cookie')).toBe(false);
    expect(body).toContain(verifyError());
    expect(noRowSnapshot).toEqual(wrongCodeSnapshot);
    expect(await rowCount('accounts')).toBe(0);
    expect(await rowCount('sessions')).toBe(0);
  });

  it('verifies a correct OTP once and redirects a new account to the welcome dashboard', async () => {
    const testEnv = makeTestEnv();
    const seeded = await seedOtp({ email: 'new@example.com', options: { code: '123456' } });
    const response = await worker.fetch(
      verifyRequest({ email: 'new@example.com', code: seeded.code }),
      testEnv
    );
    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/?welcome=1');
    expect(extractCookieToken(response.headers.get('Set-Cookie') || '')).toMatch(/^[A-Za-z0-9_-]+$/);
    expect(await rowCount('accounts')).toBe(1);
    expect(await rowCount('account_emails')).toBe(1);
    expect(await rowCount('sessions')).toBe(1);
    await expect(otpRow(seeded.emailLowerHash)).resolves.toMatchObject({ consumed: 1 });
  });

  it('verifies a correct OTP for an existing account and redirects to the dashboard', async () => {
    const testEnv = makeTestEnv();
    const first = await seedOtp({ email: 'existing@example.com', options: { code: '111111' } });
    await worker.fetch(verifyRequest({ email: 'existing@example.com', code: first.code }), testEnv);

    const second = await seedOtp({ email: 'existing@example.com', options: { code: '222222' } });
    const response = await worker.fetch(
      verifyRequest({ email: 'existing@example.com', code: second.code }),
      testEnv
    );

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/');
    expect(await rowCount('accounts')).toBe(1);
    expect(await rowCount('account_emails')).toBe(1);
    expect(await rowCount('sessions')).toBe(2);
  });

  it('redirects to /enable/spl after OTP success when resume fields validate', async () => {
    const testEnv = makeTestEnv();
    const queryString = `?nonce=${VALID_ENABLE_NONCE}`;
    const resume = await signEnableResume('/enable/spl', queryString, testEnv);
    const seeded = await seedOtp({ email: 'resume@example.com', options: { code: '123456' } });
    const response = await worker.fetch(
      verifyRequest({
        email: 'resume@example.com',
        code: seeded.code,
        next: resume.next,
        nextSig: resume.nextSig,
      }),
      testEnv
    );

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe(`/enable/spl${queryString}`);
  });

  it('falls back to dashboard after OTP success when resume signature is invalid', async () => {
    const testEnv = makeTestEnv();
    const queryString = `?nonce=${VALID_ENABLE_NONCE}`;
    const resume = await signEnableResume('/enable/spl', queryString, testEnv);
    const seeded = await seedOtp({ email: 'bad-resume@example.com', options: { code: '123456' } });
    const response = await worker.fetch(
      verifyRequest({
        email: 'bad-resume@example.com',
        code: seeded.code,
        next: resume.next,
        nextSig: 'bad-signature',
      }),
      testEnv
    );

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/?welcome=1');
  });

  it('rejects a reused OTP after atomic consume', async () => {
    const testEnv = makeTestEnv();
    const seeded = await seedOtp({ email: 'reuse@example.com', options: { code: '123456' } });
    const first = await worker.fetch(verifyRequest({ email: 'reuse@example.com', code: seeded.code }), testEnv);
    const second = await worker.fetch(verifyRequest({ email: 'reuse@example.com', code: seeded.code }), testEnv);
    const body = await second.text();

    expect(first.status).toBe(303);
    expect(second.status).toBe(200);
    expect(body).toContain(verifyError());
    expect(await rowCount('accounts')).toBe(1);
  });

  it('rejects an expired OTP without incrementing attempts', async () => {
    const seeded = await seedOtp({
      email: 'expired@example.com',
      options: { code: '123456', expired: true },
    });
    const response = await worker.fetch(
      verifyRequest({ email: 'expired@example.com', code: seeded.code }),
      makeTestEnv()
    );
    const body = await response.text();
    const row = await otpRow(seeded.emailLowerHash);

    expect(response.status).toBe(200);
    expect(body).toContain(verifyError());
    expect(row.attempts).toBe(0);
    expect(row.consumed).toBe(0);
    expect(await rowCount('accounts')).toBe(0);
  });

  it('increments attempts on a wrong code', async () => {
    const seeded = await seedOtp({ email: 'wrong@example.com', options: { code: '123456' } });
    const response = await worker.fetch(
      verifyRequest({ email: 'wrong@example.com', code: '654321' }),
      makeTestEnv()
    );
    const row = await otpRow(seeded.emailLowerHash);

    expect(response.status).toBe(200);
    expect(row.attempts).toBe(1);
    expect(row.consumed).toBe(0);
  });

  it('consumes an OTP on the fifth wrong attempt', async () => {
    const seeded = await seedOtp({
      email: 'lockout@example.com',
      options: { code: '123456', attempts: 4 },
    });
    const response = await worker.fetch(
      verifyRequest({ email: 'lockout@example.com', code: '654321' }),
      makeTestEnv()
    );
    const row = await otpRow(seeded.emailLowerHash);

    expect(response.status).toBe(200);
    expect(row.attempts).toBe(5);
    expect(row.consumed).toBe(1);
  });

  it('concurrent verifies for the same OTP create exactly one account and one email row', async () => {
    const testEnv = makeTestEnv();
    const seeded = await seedOtp({ email: 'race@example.com', options: { code: '123456' } });
    const responses = await Promise.all([
      worker.fetch(verifyRequest({ email: 'race@example.com', code: seeded.code }), testEnv),
      worker.fetch(verifyRequest({ email: 'race@example.com', code: seeded.code }), testEnv),
    ]);

    expect(responses.map((response) => response.status).sort()).toEqual([200, 303]);
    expect(await rowCount('accounts')).toBe(1);
    expect(await rowCount('account_emails')).toBe(1);
  });
});

async function otpRow(emailLowerHash) {
  return workerEnv.DB.prepare('SELECT attempts, consumed FROM otp_tokens WHERE email_lower_hash = ?')
    .bind(emailLowerHash)
    .first();
}

async function expectVerifyCsrfRejected(response) {
  const body = await response.text();
  expect(response.status).toBe(403);
  expect(body).toContain('email security');
  expect(body).toContain('https://services.solstone.app');
  expect(await rowCount('accounts')).toBe(0);
  expect(await rowCount('sessions')).toBe(0);
  expect(response.headers.has('Set-Cookie')).toBe(false);
}

function extractCsrf(body) {
  return body.match(/name="csrf" value="([^"]+)"/)?.[1] || '';
}
