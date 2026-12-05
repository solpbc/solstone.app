import { env as workerEnv } from 'cloudflare:test';
import { beforeEach, describe, expect, it, vi } from 'vitest';

vi.mock('@simplewebauthn/server', () => ({
  generateRegistrationOptions: vi.fn(),
  verifyRegistrationResponse: vi.fn(),
  generateAuthenticationOptions: vi.fn(),
  verifyAuthenticationResponse: vi.fn(),
}));

import { generateAuthenticationOptions, generateRegistrationOptions, verifyAuthenticationResponse } from '@simplewebauthn/server';
import { t } from '../../i18n/account.mjs';
import { esc } from '../src/html.js';
import worker from '../src/index.js';
import { requireFreshProof } from '../src/db.js';
import {
  fetchWithCtx,
  makeTestEnv,
  resetDb,
  seedAccount,
  seedAccountEmail,
  seedCredential,
  seedCredentialChangeProof,
  seedSession,
  startRequest,
  stubTurnstile,
  verifyRequest,
} from './helpers.js';

const ORIGIN = 'https://services.solstone.app';

describe('credential-change step-up', () => {
  beforeEach(async () => {
    await resetDb();
    vi.clearAllMocks();
    generateAuthenticationOptions.mockResolvedValue({ challenge: 'cc-challenge', allowCredentials: [] });
    verifyAuthenticationResponse.mockResolvedValue({ verified: true, authenticationInfo: { newCounter: 1 } });
    generateRegistrationOptions.mockResolvedValue({ challenge: 'welcome-register-challenge', rp: { id: 'solstone.app', name: 'solstone' } });
  });

  it('redirects add-email, remove-email, make-primary, and remove-passkey to the step-up page without a fresh proof', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    const secondary = await seedAccountEmail({
      accountId: account.accountId, address: 'secondary@example.com', verifiedAt: Date.now(), testEnv,
    });
    await workerEnv.DB.prepare('INSERT INTO passkey_credentials (credential_id, account_id, public_key, counter, transports, backup_eligible, backup_state, created_at) VALUES (?, ?, \'pk\', 0, NULL, 0, 0, ?)')
      .bind('gated-remove', account.accountId, Date.now()).run();

    const cases = [
      ['/sign-in/emails/add', { address: 'new@example.com' }, '/sign-in/emails'],
      [`/sign-in/emails/${secondary.id}/remove`, {}, '/sign-in/emails'],
      [`/sign-in/emails/${secondary.id}/make-primary`, {}, '/sign-in/emails'],
      ['/sign-in/passkeys/gated-remove/remove', {}, '/sign-in/passkeys'],
    ];
    for (const [path, form, next] of cases) {
      const response = await worker.fetch(formPost(path, session.cookie, form), testEnv);
      expect(response.status, path).toBe(303);
      expect(response.headers.get('Location'), path).toBe(
        `/account/credential-change/proof?next=${encodeURIComponent(next)}`
      );
      expect(response.headers.get('Cache-Control'), path).toBe('no-store');
    }
  });

  it('the step-up redirect is distinct from an origin-guard refusal', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const originRefused = await worker.fetch(new Request(`${ORIGIN}/sign-in/emails/add`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Origin: 'https://evil.example', Cookie: session.cookie },
      body: 'address=new%40example.com',
    }), testEnv);
    const stepUpRefused = await worker.fetch(formPost('/sign-in/emails/add', session.cookie, { address: 'new@example.com' }), testEnv);

    expect(originRefused.status).toBe(403);
    expect(await originRefused.text()).toBe('');
    expect(stepUpRefused.status).toBe(303);
    expect(stepUpRefused.headers.get('Location')).toContain('/account/credential-change/proof');
  });

  it('passkey register start/finish return a distinct step-up JSON refusal, not the origin/session shape', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const response = await worker.fetch(new Request(`${ORIGIN}/passkey/register/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: ORIGIN, Cookie: session.cookie },
      body: '{}',
    }), testEnv);
    const body = await response.json();

    expect(response.status).toBe(403);
    expect(body.step_up_required).toBe(true);
    expect(body.step_up_url).toBe('/account/credential-change/proof?next=/sign-in/passkeys');
    expect(body.error).not.toBe('invalid request');
    expect(body.error).not.toBe('sign-in required');
  });

  it('a fresh OTP proof licenses the change on a zero-passkey account, and never needs a second one for a second action', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedCredentialChangeProof({ accountId: account.accountId, sessionIdHash: session.idHash, testEnv });

    const { response: first } = await fetchWithCtx(worker, formPost('/sign-in/emails/add', session.cookie, { address: 'first@example.com' }), testEnv);
    expect(first.status).toBe(303);
    expect(first.headers.get('Location')).toBe('/sign-in/emails/verify?address=first%40example.com');

    const { response: second } = await fetchWithCtx(worker, formPost('/sign-in/emails/add', session.cookie, { address: 'second@example.com' }), testEnv);
    expect(second.status).toBe(303);
    expect(second.headers.get('Location')).toBe('/sign-in/emails/verify?address=second%40example.com');
  });

  it('an account with an active passkey needs a passkey proof too — OTP alone is not enough', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedCredential({ accountId: account.accountId, credentialId: 'existing', testEnv });
    await seedCredentialChangeProof({ accountId: account.accountId, sessionIdHash: session.idHash, testEnv });

    const otpOnly = await worker.fetch(formPost('/sign-in/emails/add', session.cookie, { address: 'new@example.com' }), testEnv);
    expect(otpOnly.status).toBe(303);
    expect(otpOnly.headers.get('Location')).toBe('/account/credential-change/proof?next=%2Fsign-in%2Femails');

    await seedCredentialChangeProof({
      accountId: account.accountId, sessionIdHash: session.idHash, testEnv, withPasskeyProof: true,
    });
    const { response: otpAndPasskey } = await fetchWithCtx(worker, formPost('/sign-in/emails/add', session.cookie, { address: 'new@example.com' }), testEnv);
    expect(otpAndPasskey.status).toBe(303);
    expect(otpAndPasskey.headers.get('Location')).toBe('/sign-in/emails/verify?address=new%40example.com');
  });

  it('a fresh sign-in OTP verification seeds the proof a first-run passkey enrollment needs, with no extra step', async () => {
    stubTurnstile(true);
    const testEnv = makeTestEnv();
    const email = 'welcome@example.com';
    await worker.fetch(startRequest(email), testEnv);
    const message = testEnv.EMAIL.sent[0];
    const code = message.text.match(/\b(\d{3}) (\d{3})\b/).slice(1).join('');
    const verifyResponse = await worker.fetch(verifyRequest({ email, code }), testEnv);
    expect(verifyResponse.status).toBe(303);
    expect(verifyResponse.headers.get('Location')).toBe('/?welcome=1');
    const cookie = `account_session=${extractSessionToken(verifyResponse)}`;

    const registerStart = await worker.fetch(new Request(`${ORIGIN}/passkey/register/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: ORIGIN, Cookie: cookie },
      body: '{}',
    }), testEnv);

    expect(registerStart.status).toBe(200);
  });

  it('renaming a passkey is not gated by the credential-change proof', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedCredential({ accountId: account.accountId, credentialId: 'rename-me', testEnv });

    const response = await worker.fetch(formPost('/sign-in/passkeys/rename-me/rename', session.cookie, { friendly_name: 'my key' }), testEnv);

    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/sign-in/passkeys');
  });

  it('GET /account/credential-change/proof is side-effect-free and renders sibling send-code and verify forms', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const response = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof?next=%2Fsign-in%2Femails`, {
      headers: { Cookie: session.cookie },
    }), testEnv);
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(response.headers.get('Cache-Control')).toBe('no-store');
    expect(testEnv.EMAIL.sent).toHaveLength(0);
    expect(await countProofRows(testEnv.DB, account.accountId)).toBe(0);
    expect(body.match(/<h1[\s>]/g)).toHaveLength(1);
    expectDuplicateIds(body).toEqual([]);
    expect(body).not.toContain('btn danger');

    const forms = extractForms(body);
    const sendIdx = forms.findIndex((form) => form.action === '/account/credential-change/proof/otp');
    const verifyIdx = forms.findIndex((form) => form.action === '/account/credential-change/proof/otp/verify');
    expect(sendIdx).toBeGreaterThanOrEqual(0);
    expect(verifyIdx).toBeGreaterThan(sendIdx);
    expect(forms[sendIdx].end).toBeLessThanOrEqual(forms[verifyIdx].start);
    expect(forms[sendIdx].method).toBe('post');
    expect(forms[sendIdx].html).toContain('<input type="hidden" name="next" value="/sign-in/emails">');
    expect(forms[sendIdx].html).toContain('class="btn primary"');
    expect(forms[sendIdx].html).toContain(t('account.deletion.sendcode'));
    expect(forms[verifyIdx].method).toBe('post');
    expect(forms[verifyIdx].html).toContain('<input type="hidden" name="next" value="/sign-in/emails">');
    expect(forms[verifyIdx].html).toContain('class="btn secondary"');
    expect(body).not.toContain(t('account.credentialchange.emailverifiednowverifyyourpasskeytoo'));
  });

  it('sanitizes unrecognized next and malformed bodies to /sign-in across GET, POST /otp, and POST /otp/verify', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const requests = [
      new Request(`${ORIGIN}/account/credential-change/proof?next=https://evil.example`, {
        headers: { Cookie: session.cookie },
      }),
      new Request(`${ORIGIN}/account/credential-change/proof?next=//evil.example`, {
        headers: { Cookie: session.cookie },
      }),
      formPost('/account/credential-change/proof/otp', session.cookie, { next: 'https://evil.example' }),
      formPost('/account/credential-change/proof/otp/verify', session.cookie, { next: '//evil.example', code: '000000' }),
      new Request(`${ORIGIN}/account/credential-change/proof/otp`, {
        method: 'POST',
        headers: { 'Content-Type': 'multipart/form-data; boundary=broken', Origin: ORIGIN, Cookie: session.cookie },
        body: 'not-a-form',
      }),
    ];
    for (const req of requests) {
      const response = await worker.fetch(req, testEnv);
      const body = await response.text();
      expect(body).not.toContain('evil.example');
      expect(body).toContain('<a class="back" href="/sign-in">');
      expect(body).toContain('data-next="/sign-in"');
      const forms = extractForms(body);
      const send = forms.find((f) => f.action === '/account/credential-change/proof/otp');
      const verify = forms.find((f) => f.action === '/account/credential-change/proof/otp/verify');
      const passkey = forms.find((f) => f.method === 'get');
      expect(send?.html).toContain('<input type="hidden" name="next" value="/sign-in">');
      expect(verify?.html).toContain('<input type="hidden" name="next" value="/sign-in">');
      expect(passkey?.action).toBe('/sign-in');
    }
  });

  it('completes the HTML-discovered OTP ceremony on an unseeded zero-passkey session for both allowed next targets', async () => {
    for (const target of ['/sign-in/emails', '/sign-in/passkeys']) {
      await resetDb();
      const testEnv = makeTestEnv();
      const account = await seedAccount({ testEnv });
      const session = await seedSession(account.accountId, { testEnv });

      const landing = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof?next=${encodeURIComponent(target)}`, {
        headers: { Cookie: session.cookie },
      }), testEnv);
      const landingHtml = await landing.text();
      const sendForm = extractForms(landingHtml).find((f) => f.action === '/account/credential-change/proof/otp');
      expect(sendForm).toBeDefined();
      const sendNext = extractHiddenNext(sendForm.html);
      expect(sendNext).toBe(target);

      const sent = await worker.fetch(formPost(sendForm.action, session.cookie, { next: sendNext }), testEnv);
      const sentHtml = await sent.text();
      expect(sent.status).toBe(200);
      expect(sent.headers.get('Cache-Control')).toBe('no-store');
      expect(testEnv.EMAIL.sent).toHaveLength(1);
      expect(sentHtml).toContain(`aria-live="polite" id="credential-change-otp-status">${escapeHtml(t('account.deletion.codesent'))}</p>`);
      const sentForms = extractForms(sentHtml);
      const resendForm = sentForms.find((f) => f.action === '/account/credential-change/proof/otp');
      const verifyForm = sentForms.find((f) => f.action === '/account/credential-change/proof/otp/verify');
      expect(extractHiddenNext(resendForm.html)).toBe(target);
      expect(extractHiddenNext(verifyForm.html)).toBe(target);
      expect(resendForm.html).toContain('class="btn secondary"');
      expect(verifyForm.html).toContain('class="btn primary"');

      const code = testEnv.EMAIL.sent[0].text.match(/\b(\d{3}) (\d{3})\b/).slice(1).join('');
      const verified = await worker.fetch(formPost(verifyForm.action, session.cookie, {
        next: extractHiddenNext(verifyForm.html),
        code,
      }), testEnv);
      expect(verified.status).toBe(303);
      expect(verified.headers.get('Location')).toBe(target);

      const fresh = await requireFreshProof(testEnv.DB, {
        accountId: account.accountId, sessionIdHash: session.idHash, purpose: 'credential-change',
      });
      expect(fresh).toMatchObject({ otpVerified: true, passkeyVerified: true });
    }
  });

  it('surfaces partial fresh-proof status on GET and retains passkey-verified status across POST /otp', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedCredential({ accountId: account.accountId, credentialId: 'pk-status', testEnv });

    // Case 1: OTP fresh, passkey still needed.
    await seedCredentialChangeProof({ accountId: account.accountId, sessionIdHash: session.idHash, testEnv });
    const rowsBefore = await countProofRows(testEnv.DB, account.accountId);
    const otpDoneRes = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof?next=%2Fsign-in%2Femails`, {
      headers: { Cookie: session.cookie },
    }), testEnv);
    const otpDoneHtml = await otpDoneRes.text();
    expect(otpDoneRes.status).toBe(200);
    expect(testEnv.EMAIL.sent).toHaveLength(0);
    expect(await countProofRows(testEnv.DB, account.accountId)).toBe(rowsBefore);
    expect(otpDoneHtml).toContain(`id="credential-change-otp-status">${escapeHtml(t('account.credentialchange.emailverifiednowverifyyourpasskeytoo'))}</p>`);
    const otpDoneSend = extractForms(otpDoneHtml).find((f) => f.action === '/account/credential-change/proof/otp');
    expect(otpDoneSend?.html).toContain('class="btn secondary"');

    // Case 2: Both proofs fresh -> 200 with neither half-done notice.
    await seedCredentialChangeProof({
      accountId: account.accountId, sessionIdHash: session.idHash, testEnv, withPasskeyProof: true,
    });
    const bothDoneRes = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof?next=%2Fsign-in%2Femails`, {
      headers: { Cookie: session.cookie },
    }), testEnv);
    const bothDoneHtml = await bothDoneRes.text();
    expect(bothDoneRes.status).toBe(200);
    expect(bothDoneHtml).toContain('aria-live="polite" id="credential-change-otp-status"></p>');
    expect(bothDoneHtml).toContain('aria-live="polite" id="credential-change-passkey-status"></p>');

    // Case 3: Passkey fresh first, OTP still needed -> retained on GET and after POST /otp.
    await workerEnv.DB.prepare('DELETE FROM account_deletion_proofs WHERE account_id = ?').bind(account.accountId).run();
    const pkStart = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof/passkey/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: ORIGIN, Cookie: session.cookie },
      body: '{}',
    }), testEnv);
    expect(pkStart.status).toBe(200);
    const pkFinish = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof/passkey/finish`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: ORIGIN, Cookie: session.cookie },
      body: JSON.stringify({ response: assertion('cc-challenge', 'pk-status') }),
    }), testEnv);
    expect(await pkFinish.json()).toMatchObject({ ok: true, ready: false });

    const pkGetHtml = await (await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof?next=%2Fsign-in%2Femails`, {
      headers: { Cookie: session.cookie },
    }), testEnv)).text();
    expect(pkGetHtml).toContain(`id="credential-change-passkey-status">${escapeHtml(t('account.portal.passkeyverifiedcheckyouremailforacodetoo'))}</p>`);

    const pkPostRes = await worker.fetch(formPost('/account/credential-change/proof/otp', session.cookie, { next: '/sign-in/emails' }), testEnv);
    const pkPostHtml = await pkPostRes.text();
    expect(pkPostRes.status).toBe(200);
    expect(pkPostHtml).toContain(`id="credential-change-otp-status">${escapeHtml(t('account.deletion.codesent'))}</p>`);
    expect(pkPostHtml).toContain(`id="credential-change-passkey-status">${escapeHtml(t('account.portal.passkeyverifiedcheckyouremailforacodetoo'))}</p>`);
  });

  it('maps POST /otp errors to 400 (missing email), 500 (mail send), and 429 (rate limit) with a single alert and no false aria-invalid', async () => {
    // 400: missing verified email
    {
      const testEnv = makeTestEnv();
      const account = await seedAccount({ testEnv });
      const session = await seedSession(account.accountId, { testEnv });
      await workerEnv.DB.prepare('UPDATE account_emails SET verified_at = NULL WHERE account_id = ?').bind(account.accountId).run();

      const res = await worker.fetch(formPost('/account/credential-change/proof/otp', session.cookie, { next: '/sign-in/emails' }), testEnv);
      const html = await res.text();
      expect(res.status).toBe(400);
      expect(testEnv.EMAIL.sent).toHaveLength(0);
      expectSingleSendAlert(html, t('account.deletion.verifiedemailisrequiredcontinue'), '/sign-in/emails');
    }

    // 500: mail send error
    {
      await resetDb();
      const consoleError = vi.spyOn(console, 'error').mockImplementation(() => {});
      try {
        const testEnv = makeTestEnv({ emailSendError: true });
        const account = await seedAccount({ testEnv });
        const session = await seedSession(account.accountId, { testEnv });

        const res = await worker.fetch(formPost('/account/credential-change/proof/otp', session.cookie, { next: '/sign-in/passkeys' }), testEnv);
        const html = await res.text();
        expect(res.status).toBe(500);
        expectSingleSendAlert(html, t('account.export.emailverificationcouldntstart'), '/sign-in/passkeys');
      } finally {
        consoleError.mockRestore();
      }
    }

    // 429: rate limit on POST /otp and POST /otp/verify
    {
      await resetDb();
      const testEnv = makeTestEnv();
      const account = await seedAccount({ testEnv });
      const session = await seedSession(account.accountId, { testEnv });
      for (let i = 0; i < 10; i += 1) {
        const ok = await worker.fetch(formPost('/account/credential-change/proof/otp', session.cookie, { next: '/sign-in/emails' }), testEnv);
        expect(ok.status).toBe(200);
      }
      const limitedSend = await worker.fetch(formPost('/account/credential-change/proof/otp', session.cookie, { next: '/sign-in/emails' }), testEnv);
      const limitedSendHtml = await limitedSend.text();
      expect(limitedSend.status).toBe(429);
      expectSingleSendAlert(limitedSendHtml, t('account.passkey.toomanyattemptstryagainlater'), '/sign-in/emails');

      const limitedVerify = await worker.fetch(formPost('/account/credential-change/proof/otp/verify', session.cookie, {
        next: '/sign-in/emails',
        code: '123456',
      }), testEnv);
      const limitedVerifyHtml = await limitedVerify.text();
      expect(limitedVerify.status).toBe(429);
      expectSingleVerifyAlert(limitedVerifyHtml, t('account.passkey.toomanyattemptstryagainlater'), '/sign-in/emails');
    }
  });

  it('preserves single-alert field accessibility on POST /otp/verify invalid-code errors', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await worker.fetch(formPost('/account/credential-change/proof/otp', session.cookie, { next: '/sign-in/emails' }), testEnv);

    const wrong = await worker.fetch(formPost('/account/credential-change/proof/otp/verify', session.cookie, {
      next: '/sign-in/emails',
      code: '000000',
    }), testEnv);
    const html = await wrong.text();
    expect(wrong.status).toBe(400);
    expectSingleVerifyAlert(html, t('account.deletion.thatcodeisinvalidorexpired'), '/sign-in/emails');
  });

  it('rejects cross-origin POST /account/credential-change/proof/otp with 403 and no side effects', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const response = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof/otp`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        Origin: 'https://evil.example',
        Cookie: session.cookie,
      },
      body: 'next=%2Fsign-in%2Femails',
    }), testEnv);

    expect(response.status).toBe(403);
    expect(response.headers.get('Cache-Control')).toBe('no-store');
    expect(await response.text()).toBe('');
    expect(testEnv.EMAIL.sent).toHaveLength(0);
    expect(await countProofRows(testEnv.DB, account.accountId)).toBe(0);
  });

  it('the OTP step-up ceremony redirects to next once fresh, on a zero-passkey account', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const start = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof/otp`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Origin: ORIGIN, Cookie: session.cookie },
      body: 'next=%2Fsign-in%2Femails',
    }), testEnv);
    expect(start.status).toBe(200);
    const message = testEnv.EMAIL.sent[0];
    const code = message.text.match(/\b(\d{3}) (\d{3})\b/).slice(1).join('');

    const wrong = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof/otp/verify`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Origin: ORIGIN, Cookie: session.cookie },
      body: 'next=%2Fsign-in%2Femails&code=000000',
    }), testEnv);
    expect(wrong.status).toBe(400);

    const right = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof/otp/verify`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Origin: ORIGIN, Cookie: session.cookie },
      body: `next=%2Fsign-in%2Femails&code=${code}`,
    }), testEnv);
    expect(right.status).toBe(303);
    expect(right.headers.get('Location')).toBe('/sign-in/emails');

    const fresh = await requireFreshProof(testEnv.DB, {
      accountId: account.accountId, sessionIdHash: session.idHash, purpose: 'credential-change',
    });
    expect(fresh).toMatchObject({ otpVerified: true, passkeyVerified: true });
  });

  it('the passkey step-up ceremony reports ready only once both proofs are fresh', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await seedCredential({ accountId: account.accountId, credentialId: 'step-up-credential', testEnv });

    const passkeyStart = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof/passkey/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: ORIGIN, Cookie: session.cookie },
      body: '{}',
    }), testEnv);
    expect(passkeyStart.status).toBe(200);

    const passkeyFinish = await worker.fetch(new Request(`${ORIGIN}/account/credential-change/proof/passkey/finish`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: ORIGIN, Cookie: session.cookie },
      body: JSON.stringify({ response: assertion('cc-challenge', 'step-up-credential') }),
    }), testEnv);
    const finishBody = await passkeyFinish.json();
    expect(finishBody).toMatchObject({ ok: true, ready: false });

    // The passkey proof from the finish above is already verified and does
    // not need re-proving; only the still-missing OTP half is added.
    await seedOtpProofDirectly(testEnv, account.accountId, session.idHash);
    const fresh = await requireFreshProof(testEnv.DB, {
      accountId: account.accountId, sessionIdHash: session.idHash, purpose: 'credential-change',
    });
    expect(fresh).toMatchObject({ otpVerified: true, passkeyVerified: true });
  });
});

async function seedOtpProofDirectly(testEnv, accountId, sessionIdHash) {
  const { createDeletionProof } = await import('../src/db.js');
  const { hashWithPepper, generateSessionToken } = await import('../src/crypto.js');
  const tokenHash = await hashWithPepper(generateSessionToken(), testEnv);
  await createDeletionProof(testEnv.DB, {
    tokenHash,
    accountId,
    sessionIdHash,
    purpose: 'credential-change',
    method: 'otp',
    issuedAt: Date.now(),
    expiresAt: Date.now() + 600_000,
    otpCodeHash: tokenHash,
    verified: true,
  });
}

function extractSessionToken(response) {
  const setCookie = response.headers.get('Set-Cookie') || '';
  return setCookie.match(/^account_session=([^;]*);/)?.[1] || '';
}

function formPost(path, cookie, form) {
  return new Request(`${ORIGIN}${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Origin: ORIGIN, Cookie: cookie },
    body: new URLSearchParams(form).toString(),
  });
}

function assertion(challenge, id) {
  return {
    id,
    response: {
      clientDataJSON: b64u(new TextEncoder().encode(JSON.stringify({ challenge }))),
      authenticatorData: 'auth', signature: 'signature', userHandle: null,
    },
  };
}

function b64u(bytes) {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function countProofRows(db, accountId) {
  const row = await db.prepare('SELECT COUNT(*) AS count FROM account_deletion_proofs WHERE account_id = ?')
    .bind(accountId)
    .first();
  return Number(row?.count ?? 0);
}

function extractForms(html) {
  const forms = [];
  const pattern = /<form\s+method="([^"]+)"\s+action="([^"]+)">([\s\S]*?)<\/form>/g;
  for (const match of html.matchAll(pattern)) {
    forms.push({
      method: match[1],
      action: match[2],
      html: match[3],
      start: match.index,
      end: match.index + match[0].length,
    });
  }
  return forms;
}

function extractHiddenNext(formHtml) {
  return formHtml.match(/<input type="hidden" name="next" value="([^"]*)">/)?.[1] ?? null;
}

function expectDuplicateIds(html) {
  const seen = new Set();
  const duplicates = [];
  for (const match of html.matchAll(/\bid="([^"]+)"/g)) {
    if (seen.has(match[1])) duplicates.push(match[1]);
    seen.add(match[1]);
  }
  return expect(duplicates);
}

function escapeHtml(text) {
  return esc(text);
}

function expectSingleSendAlert(html, expectedMessage, expectedNext) {
  expect(html.match(/role="alert"/g)).toHaveLength(1);
  expect(html).toContain('<div class="error" role="alert" tabindex="-1" id="deletion-error-summary">');
  expect(html).toContain(`<ul><li>${escapeHtml(expectedMessage)}</li></ul>`);
  expect(html).not.toContain('aria-invalid="true"');
  expect(html).not.toContain('id="credential-change-otp-code-error"');
  const forms = extractForms(html);
  expect(extractHiddenNext(forms.find((f) => f.action === '/account/credential-change/proof/otp').html)).toBe(expectedNext);
  expect(extractHiddenNext(forms.find((f) => f.action === '/account/credential-change/proof/otp/verify').html)).toBe(expectedNext);
}

function expectSingleVerifyAlert(html, expectedMessage, expectedNext) {
  expect(html.match(/role="alert"/g)).toHaveLength(1);
  expect(html).toContain('<div class="error" role="alert" tabindex="-1" id="deletion-error-summary">');
  expect(html).toContain(`<a href="#credential-change-otp-code">${escapeHtml(expectedMessage)}</a>`);
  expect(html).toContain('aria-invalid="true" aria-describedby="credential-change-otp-code-hint credential-change-otp-code-error"');
  expect(html).toContain(`<p class="error" id="credential-change-otp-code-error">${escapeHtml(expectedMessage)}</p>`);
  const forms = extractForms(html);
  expect(extractHiddenNext(forms.find((f) => f.action === '/account/credential-change/proof/otp').html)).toBe(expectedNext);
  expect(extractHiddenNext(forms.find((f) => f.action === '/account/credential-change/proof/otp/verify').html)).toBe(expectedNext);
}
