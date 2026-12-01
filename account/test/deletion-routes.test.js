import { env as workerEnv } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import { createDeletionProof, markDeletionProofVerified } from '../src/db.js';
import { makeTestEnv, resetDb, seedAccount, seedSession, seedSpbBinding } from './helpers.js';

describe('deletion routes', () => {
  beforeEach(resetDb);

  it('renders the exact request heading and owner-controlled-data boundary', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    const response = await worker.fetch(request('/account/delete', { cookie: session.cookie }), testEnv);
    const body = await response.text();
    expect(response.status).toBe(200);
    expect(body).toContain('<h1>close your sign-in and services</h1>');
    expect(body).toContain("the journal on your devices isn't touched, and neither is a backup in your own bucket.");
  });

  it('says what closing does to a paid subscription: as before with the subscription rules off, and under them a renewed year\'s refund and the cancel page', async () => {
    const before = "the subscription ends when the 72 hours are up, with no refund for the time left. to use what you've paid for, cancel in the billing portal instead.";
    const under = 'the time left isn\'t refunded, except the whole months left once an annual plan has renewed. instead, on the service\'s page, you can withdraw within your 14 days for a full refund, or cancel with "cancel contracts here" to use what you\'ve paid for.';
    for (const [env, shown, hidden] of [[{}, before, under], [{ SUBSCRIPTION_RULES: 'on' }, under, before]]) {
      await resetDb();
      const testEnv = makeTestEnv(env);
      const account = await seedAccount({ testEnv });
      const session = await seedSession(account.accountId, { testEnv });
      const body = await (await worker.fetch(request('/account/delete', { cookie: session.cookie }), testEnv)).text();
      expect(body).toContain(shown);
      expect(body).not.toContain(hidden);
    }
  });

  it('rejects a deletion proof request without an exact origin', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    const response = await worker.fetch(request('/account/delete/proof/otp', { cookie: session.cookie, method: 'POST', form: { purpose: 'delete' }, origin: 'https://services.solstone.app.evil.test' }), testEnv);
    expect(response.status).toBe(403);
    expect(await count('account_deletion_proofs')).toBe(0);
  });

  it('derives the deleting owner from the session and issues a receipt cookie', async () => {
    const testEnv = makeTestEnv();
    const owner = await seedAccount({ testEnv });
    const other = await seedAccount({ email: 'other@example.com', testEnv });
    const session = await seedSession(owner.accountId, { testEnv });
    await seedSpbBinding({ accountId: owner.accountId, instanceId: 'original' });
    await createDeletionProof(workerEnv.DB, {
      tokenHash: 'proof', accountId: owner.accountId, sessionIdHash: session.idHash, purpose: 'delete', method: 'otp',
      issuedAt: Date.now(), expiresAt: Date.now() + 60_000, otpCodeHash: 'hash',
    });
    await markDeletionProofVerified(workerEnv.DB, { tokenHash: 'proof', nowMs: Date.now() });
    const response = await worker.fetch(request('/account/delete/confirm', {
      cookie: session.cookie, method: 'POST', form: { account_id: other.accountId },
    }), testEnv);
    const row = await workerEnv.DB.prepare('SELECT account_id, phase, requested_at FROM account_deletions').first();
    expect(response.status).toBe(303);
    expect(response.headers.get('Set-Cookie')).toMatch(/^account_deletion_status=[A-Za-z0-9_-]+;/);
    expect(row).toMatchObject({ account_id: owner.accountId, phase: 'frozen' });
    const hold = await workerEnv.DB.prepare('SELECT instance_id, available_until FROM spb_closure_backups').first();
    expect(hold).toEqual({ instance_id: 'original', available_until: row.requested_at + 30 * 86400000 });
  });

  it('rejects cancellation after purging without restoring access', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await workerEnv.DB.prepare(
      "INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at, status_token_hash) VALUES ('op', ?, 'purging', 1, 2, 'status')"
    ).bind(account.accountId).run();
    const response = await worker.fetch(request('/account/delete/cancel', { cookie: session.cookie, method: 'POST' }), testEnv);
    expect(response.status).toBe(409);
    await expect(workerEnv.DB.prepare("SELECT phase FROM account_deletions WHERE operation_id = 'op'").first()).resolves.toMatchObject({ phase: 'purging' });
  });

  it('returns a clean conflict for a duplicate confirm', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await workerEnv.DB.prepare(
      "INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at, status_token_hash) VALUES ('active', ?, 'frozen', 1, 2, 'status')"
    ).bind(account.accountId).run();
    await createDeletionProof(workerEnv.DB, {
      tokenHash: 'duplicate-proof', accountId: account.accountId, sessionIdHash: session.idHash, purpose: 'delete', method: 'otp',
      issuedAt: Date.now(), expiresAt: Date.now() + 60_000, otpCodeHash: 'hash',
    });
    await markDeletionProofVerified(workerEnv.DB, { tokenHash: 'duplicate-proof', nowMs: Date.now() });
    const response = await worker.fetch(request('/account/delete/confirm', { cookie: session.cookie, method: 'POST' }), testEnv);
    expect(response.status).toBe(409);
  });

  it('accepts a deletion whose snapshot was captured first by the coordinator', async () => {
    const baseDb = workerEnv.DB;
    let capturedByCoordinator = false;
    const testEnv = makeTestEnv({
      DB: {
        prepare: (...args) => baseDb.prepare(...args),
        async batch(statements) {
          const results = await baseDb.batch(statements);
          if (!capturedByCoordinator) {
            capturedByCoordinator = true;
            const row = await baseDb.prepare("SELECT operation_id FROM account_deletions WHERE phase = 'requested'").first();
            await baseDb.prepare(
              "UPDATE account_deletions SET phase = 'frozen', frozen_at = 1, snapshot_encrypted = 'coordinator-snapshot', snapshot_digest = 'digest' WHERE operation_id = ?"
            ).bind(row.operation_id).run();
          }
          return results;
        },
      },
    });
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    await createDeletionProof(baseDb, {
      tokenHash: 'snapshot-race-proof', accountId: account.accountId, sessionIdHash: session.idHash, purpose: 'delete', method: 'otp',
      issuedAt: Date.now(), expiresAt: Date.now() + 60_000, otpCodeHash: 'hash',
    });
    await markDeletionProofVerified(baseDb, { tokenHash: 'snapshot-race-proof', nowMs: Date.now() });

    const response = await worker.fetch(request('/account/delete/confirm', { cookie: session.cookie, method: 'POST' }), testEnv);

    expect(response.status).toBe(303);
    expect(response.headers.get('Set-Cookie')).toMatch(/^account_deletion_status=[A-Za-z0-9_-]+;/);
    await expect(baseDb.prepare('SELECT phase FROM account_deletions').first()).resolves.toMatchObject({ phase: 'frozen' });
  });

  it('renders data download link under active deletion only when export gate is on and phase is cancellable', async () => {
    const envGateOff = makeTestEnv({ OWNER_EXPORT_ENABLED: 'false' });
    const envGateOn = makeTestEnv({ OWNER_EXPORT_ENABLED: 'true' });
    const account = await seedAccount({ testEnv: envGateOn });
    const session = await seedSession(account.accountId, { testEnv: envGateOn });

    // 1. No active deletion: neither gate-on nor gate-off has an /account/export link on /account/delete
    const resNoDeletionOff = await worker.fetch(request('/account/delete', { cookie: session.cookie }), envGateOff);
    expect(await resNoDeletionOff.text()).not.toContain('href="/account/export"');
    const resNoDeletionOn = await worker.fetch(request('/account/delete', { cookie: session.cookie }), envGateOn);
    expect(await resNoDeletionOn.text()).not.toContain('href="/account/export"');

    // 2. Active deletion in 'requested' phase
    await workerEnv.DB.prepare(
      "INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at, status_token_hash) VALUES ('op-req', ?, 'requested', 1, 2, 'status')"
    ).bind(account.accountId).run();
    const resReqOff = await worker.fetch(request('/account/delete', { cookie: session.cookie }), envGateOff);
    expect(await resReqOff.text()).not.toContain('href="/account/export"');
    const resReqOn = await worker.fetch(request('/account/delete', { cookie: session.cookie }), envGateOn);
    const bodyReqOn = await resReqOn.text();
    expect(bodyReqOn).toContain('href="/account/export"');
    expect(bodyReqOn).not.toMatch(/forever|retention policy/i);
    expect(bodyReqOn).toContain('<a');

    // 3. Active deletion in 'frozen' phase
    await workerEnv.DB.prepare("UPDATE account_deletions SET phase = 'frozen' WHERE operation_id = 'op-req'").run();
    const resFrozenOff = await worker.fetch(request('/account/delete', { cookie: session.cookie }), envGateOff);
    expect(await resFrozenOff.text()).not.toContain('href="/account/export"');
    const resFrozenOn = await worker.fetch(request('/account/delete', { cookie: session.cookie }), envGateOn);
    expect(await resFrozenOn.text()).toContain('href="/account/export"');

    // 4. Active deletion in 'purging' phase
    await workerEnv.DB.prepare("UPDATE account_deletions SET phase = 'purging' WHERE operation_id = 'op-req'").run();
    const resPurgingOff = await worker.fetch(request('/account/delete', { cookie: session.cookie }), envGateOff);
    expect(await resPurgingOff.text()).not.toContain('href="/account/export"');
    const resPurgingOn = await worker.fetch(request('/account/delete', { cookie: session.cookie }), envGateOn);
    expect(await resPurgingOn.text()).not.toContain('href="/account/export"');
  });
});

function request(path, { cookie, method = 'GET', form, origin = 'https://services.solstone.app' } = {}) {
  const headers = { Cookie: cookie };
  const init = { method, headers };
  if (method === 'POST') {
    headers.Origin = origin;
    headers['Content-Type'] = 'application/x-www-form-urlencoded';
    init.body = new URLSearchParams(form || {}).toString();
  }
  return new Request(`https://services.solstone.app${path}`, init);
}

async function count(table) {
  const row = await workerEnv.DB.prepare(`SELECT COUNT(*) AS count FROM ${table}`).first();
  return row.count;
}
