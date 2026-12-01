import { env as workerEnv } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import { t } from '../../i18n/account.mjs';
import worker from '../src/index.js';
import { storedClosureSchedule } from '../src/deletion.js';
import { reclaimProofCookie } from '../src/spb-closure.js';
import { createDeletionProof, markDeletionProofVerified } from '../src/db.js';
import {
  renderBackupReclaimPage,
  renderDeletionCancelPage,
  renderDeletionProofPage,
  renderDeletionReviewPage,
  renderDeletionStatus,
  renderLanding,
} from '../src/html.js';
import { makeTestEnv, resetDb, seedAccount, seedCredential, seedSession, seedSpbBinding } from './helpers.js';

const DAY = 86_400_000;
const A = 'aaaaaaaa-1111-1111-1111-111111111111';
const B = 'bbbbbbbb-2222-2222-2222-222222222222';
const menu = { email: null, lastSignInAt: null, now: Date.now(), decryptOk: false };

function request(path, { cookie, method = 'GET', form } = {}) {
  const headers = { Cookie: cookie };
  const init = { method, headers };
  if (method === 'POST') {
    headers.Origin = 'https://services.solstone.app';
    headers['Content-Type'] = 'application/x-www-form-urlencoded';
    init.body = new URLSearchParams(form || {}).toString();
  }
  return new Request(`https://services.solstone.app${path}`, init);
}

async function enroll(accountId, instanceId, firstEnrolledAt) {
  await seedSpbBinding({ accountId, instanceId, createdAt: firstEnrolledAt });
  await workerEnv.DB.prepare(
    `INSERT INTO spb_enrollments (account_id, instance_id, first_enrolled_at) VALUES (?, ?, ?)
     ON CONFLICT (account_id, instance_id) DO UPDATE SET first_enrolled_at = excluded.first_enrolled_at`
  ).bind(accountId, instanceId, firstEnrolledAt).run();
}

async function verifiedProof(accountId, idHash, method, tokenHash, signingCredentialId = null) {
  const nowMs = Date.now();
  await createDeletionProof(workerEnv.DB, {
    tokenHash, accountId, sessionIdHash: idHash, purpose: 'delete', method,
    issuedAt: nowMs, expiresAt: nowMs + 60_000, otpCodeHash: method === 'otp' ? 'hash' : undefined,
    passkeyChallenge: method === 'passkey' ? 'challenge' : undefined,
  });
  await markDeletionProofVerified(workerEnv.DB, { tokenHash, nowMs, signingCredentialId });
}

function rows(body) {
  return [...body.matchAll(/data-closure-backup="([a-z]+)" data-instance-id="([^"]+)"/g)]
    .map((m) => [m[2], m[1]]);
}

describe('closing a sign-in shows what happens to each encrypted backup', () => {
  beforeEach(resetDb);

  it('the proof step continues to the review instead of closing from the passkey card', () => {
    const body = renderDeletionProofPage({ menu, purpose: 'delete' });
    expect(body).toContain('action="/account/delete/review"');
    expect(body).not.toContain('action="/account/delete/confirm"');
    expect(body).toContain("window.location.assign('/account/delete/review')");
    const keep = renderDeletionProofPage({ menu, purpose: 'cancel' });
    expect(keep).toContain('action="/account/delete/cancel"');
  });

  it('the review is the only page that confirms the close', () => {
    const body = renderDeletionReviewPage({ menu, schedule: [] });
    expect(body).toContain('action="/account/delete/confirm"');
    expect(body).toContain('name="purpose" value="delete"');
    expect(body).not.toContain('closure-backups');
  });

  it('mixed: a passkey older than one journal\'s backup erases that one and keeps the other 30 days', async () => {
    const testEnv = makeTestEnv();
    const owner = await seedAccount({ testEnv });
    const session = await seedSession(owner.accountId, { testEnv });
    const now = Date.now();
    await seedCredential({ accountId: owner.accountId, credentialId: 'old-key', createdAt: now - 20 * DAY });
    await enroll(owner.accountId, A, now - 10 * DAY);
    await enroll(owner.accountId, B, now - 30 * DAY);
    await verifiedProof(owner.accountId, session.idHash, 'otp', 'otp-proof');
    await verifiedProof(owner.accountId, session.idHash, 'passkey', 'passkey-proof', 'old-key');

    const response = await worker.fetch(request('/account/delete/review', { cookie: session.cookie }), testEnv);
    const body = await response.text();
    expect(response.status).toBe(200);
    expect(rows(body)).toEqual([[A, 'closes'], [B, 'kept']]);
    expect(body).toContain('href="/services/backup"');
    expect(body).toContain('action="/account/delete/confirm"');
  });

  it('email alone keeps every backup for 30 days', async () => {
    const testEnv = makeTestEnv();
    const owner = await seedAccount({ testEnv });
    const session = await seedSession(owner.accountId, { testEnv });
    await enroll(owner.accountId, A, Date.now() - 10 * DAY);
    await enroll(owner.accountId, B, Date.now() - 30 * DAY);
    await verifiedProof(owner.accountId, session.idHash, 'otp', 'otp-proof');

    const body = await (await worker.fetch(request('/account/delete/review', { cookie: session.cookie }), testEnv)).text();
    expect(rows(body)).toEqual([[A, 'kept'], [B, 'kept']]);
  });

  it('without the passkey proof the review stays on the proof step and nothing is scheduled', async () => {
    const testEnv = makeTestEnv();
    const owner = await seedAccount({ testEnv });
    const session = await seedSession(owner.accountId, { testEnv });
    await seedCredential({ accountId: owner.accountId, credentialId: 'key' });
    await enroll(owner.accountId, A, Date.now() - DAY);
    await verifiedProof(owner.accountId, session.idHash, 'otp', 'otp-proof');

    const response = await worker.fetch(request('/account/delete/review', { cookie: session.cookie }), testEnv);
    const body = await response.text();
    expect(response.status).toBe(400);
    expect(body).toContain('data-deletion-passkey');
    expect(rows(body)).toEqual([]);
    const count = await workerEnv.DB.prepare('SELECT COUNT(*) AS n FROM account_deletions').first();
    expect(count.n).toBe(0);
  });

  it('shows the protected deadline during a freeze retry and preserves older frozen schedules', async () => {
    const env = makeTestEnv();
    const {accountId} = await seedAccount({testEnv:env});
    const now = Date.now();
    await enroll(accountId, A, now-DAY);
    const row = {backup_schedule_version:2, account_id:accountId, operation_id:'no-holds-yet', requested_at:now, cancellation_deadline_at:now+3*DAY};
    expect(await storedClosureSchedule(env, {...row,phase:'requested'})).toEqual([
      {instance_id:A,disposition:'protected',deadline_at:now+30*DAY},
    ]);
    expect(await storedClosureSchedule(env, {...row,phase:'frozen'})).toEqual([
      {instance_id:A,disposition:'ordinary',deadline_at:now+3*DAY},
    ]);
  });

  it('during the hold and on the receipt, each backup shows its own deadline and the way back', () => {
    const now = Date.now();
    const schedule = [
      { instance_id: A, disposition: 'ordinary', deadline_at: now + 3 * DAY },
      { instance_id: B, disposition: 'protected', deadline_at: now + 30 * DAY },
      { instance_id: 'cccccccc', disposition: 'erasing', deadline_at: now - DAY },
    ];
    for (const body of [
      renderDeletionCancelPage({ menu, phase: 'frozen', deadline: 'x', schedule }),
      renderDeletionStatus({ schedule }),
    ]) {
      expect(rows(body)).toEqual([[A, 'closes'], [B, 'kept'], ['cccccccc', 'erasing']]);
      expect(body).toContain('href="/backup/reclaim"');
      expect(body.match(/class="nobr"/g)).toHaveLength(3);
    }
    const none = renderDeletionStatus({ schedule: [schedule[0]] });
    expect(none).not.toContain('href="/backup/reclaim"');
  });
});

describe('getting back a kept encrypted backup', () => {
  beforeEach(resetDb);

  it('signed out, the page asks for the email through the ordinary sign-in fields', async () => {
    const response = await worker.fetch(new Request('https://services.solstone.app/backup/reclaim'), makeTestEnv());
    const body = await response.text();
    expect(response.status).toBe(200);
    expect(response.headers.get('Cache-Control')).toBe('no-store');
    expect(response.headers.get('X-Robots-Tag')).toBe('noindex');
    expect(body).toContain('action="/backup/reclaim/signin"');
    expect(body).toContain('name="csrf"');
    expect(body).toContain('class="cf-turnstile"');
    expect(body).not.toContain('data-reclaim-access');
  });

  it('lets a verified owner confirm their email again for a fresh reconnect window', async () => {
    const env = makeTestEnv();
    const cookie = (await reclaimProofCookie(env,'test-mailbox',Date.now())).split(';')[0];
    const view = async path => (await worker.fetch(request(path,{cookie}),env)).text();
    expect(await view('/backup/reclaim')).not.toContain('action="/backup/reclaim/signin"');
    expect(await view('/backup/reclaim?confirm')).toContain('action="/backup/reclaim/signin"');
  });

  it('lists kept backups with one access button each, and only then loads the access script', () => {
    const body = renderBackupReclaimPage({ state: 'list', backups: [{ id: 'hold-1', instance_id: B, available_until: Date.now() + 5 * DAY }] });
    expect(body).toContain('data-reclaim-access data-id="hold-1"');
    expect(body).toContain('/backup/reclaim/access');
    expect(body).toContain('id="reclaim-steps"');
    expect(body).not.toContain('/backup/reclaim/signin');
    const empty = renderBackupReclaimPage({ state: 'list', backups: [] });
    expect(empty).toContain(t('account.reclaim.empty'));
    expect(empty).not.toContain('<script>');
  });

  it('the access script never asks for a recovery key and never prints the storage credentials', () => {
    const body = renderBackupReclaimPage({ state: 'list', backups: [{ id: 'h', instance_id: B, available_until: Date.now() + DAY }] });
    const script = body.slice(body.lastIndexOf('<script>'));
    expect(script).toContain("'session_token = ' + a.session_token");
    expect(script).toContain('download(current.file, current.text)');
    // The journal snapshot, not a newer offload archive in the same repository.
    expect(script).toContain("' restore latest --tag= --tag solstone-kept-before-restore --target '");
    expect(script).toContain("'solstone journal setup --accept-existing-journal --journal '");
    expect(body).toContain('id="reclaim-cmd-setup"');
    expect(body).toContain('data-reclaim-keep');
    expect(script).not.toMatch(/textContent\s*=[^;]*secret_access_key/);
    expect(body).not.toMatch(/<input[^>]*recovery/i);
  });

  it('the sign-in page links to it', () => {
    expect(renderLanding('k', 'c')).toContain('href="/backup/reclaim"');
  });

  it('a journal too old to restore gets the update notice with the download page', async () => {
    const url = `https://services.solstone.app/enable/backup?nonce=${'4'.repeat(52)}&intent=restore`;
    const response = await worker.fetch(new Request(url), makeTestEnv());
    const body = await response.text();
    expect(response.status).toBe(400);
    expect(body).toContain('data-notice="journal-restore-update"');
    expect(body).toContain('href="https://solstone.app/download"');
  });
});
