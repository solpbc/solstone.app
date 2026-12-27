import { beforeEach, describe, expect, it } from 'vitest';
import { hashWithPepper } from '../src/crypto.js';
import { upsertSpbBinding } from '../src/db.js';
import { isSmeEntitledToServe } from '../src/sme-entitlement.js';
import { isSpbEntitledToServe } from '../src/spb-entitlement.js';
import { isSppEntitledToServe } from '../src/spp-entitlement.js';
import { claimClosureLapses, closureBackupSchedule } from '../src/spb-closure.js';
import { promoteRestore, restoreChallenge } from '../src/spb-restore-grant.js';
import { makeTestEnv, resetDb, rowCount, seedAccount, seedEntitlement, seedSpbBinding } from './helpers.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';

const end = 1_700_000_000;
const day = 86400;

it.each([
  ['connector', isSmeEntitledToServe],
  ['backup', isSpbEntitledToServe],
  ['processing', isSppEntitledToServe],
])('%s serves through the final second of grace', (_, serves) => {
  const late = { status: 'past_due', current_period_end: end };
  expect(serves({ status: 'active', source: 'comp' }, end, {})).toBe(true);
  expect(serves({ status: 'past_due', current_period_end: null }, end, {})).toBe(false);
  expect(serves({ ...late, status: 'canceled' }, end, {})).toBe(false);
  expect(serves(null, end, {})).toBe(false);
  for (const [days, seconds] of [[undefined, 14 * day], [0, 14 * day], ['2', 2 * day], ['0', 0]]) {
    const env = { RELAY_GRACE_DAYS: days };
    expect(serves(late, end + seconds, env)).toBe(true);
    expect(serves(late, end + seconds + 1, env)).toBe(false);
  }
});

it('uses the default grace when processing has no environment', () => {
  expect(isSppEntitledToServe({ status: 'past_due', current_period_end: end }, end + 14 * day)).toBe(true);
});

describe('backup changes at the payment cutoff', () => {
  const last = (end + 2 * day) * 1000 + 999;
  const env = makeTestEnv({ RELAY_GRACE_DAYS: '2' });
  let accountId, addressLowerHash;
  beforeEach(async () => {
    await resetDb();
    ({ accountId, addressLowerHash } = await seedAccount({ testEnv: env }));
    await seedEntitlement({ accountId, service: 'spb_hosted', status: 'past_due', currentPeriodEnd: end });
    // Another service in grace cannot authorize a backup.
    await seedEntitlement({ accountId, service: 'spp_hosted', status: 'past_due', currentPeriodEnd: end + day });
  });

  it('protects a complimentary backup but not a past-due one without a paid end', async () => {
    await seedSpbBinding({ accountId, lapsedAt: last - 31 * day * 1000 });
    const schedule = () => closureBackupSchedule(env, accountId, { requestedAt: last });
    await seedEntitlement({ accountId, service: 'spb_hosted', status: 'active', source: 'comp', currentPeriodEnd: null });
    expect(await schedule()).toMatchObject([{ disposition: 'protected' }]);
    await seedEntitlement({ accountId, service: 'spb_hosted', status: 'past_due', currentPeriodEnd: null });
    expect(await schedule()).toMatchObject([{ disposition: 'erasing' }]);
  });

  it.each([
    [last, 'protected', false],
    [last + 1, 'erasing', false],
    [last + 1, 'erasing', true],
  ])('checks entitlement at closure request %i and again at claim (%s, renewed %s)', async (requestedAt, disposition, renew) => {
    await seedSpbBinding({ accountId, lapsedAt: last - 31 * day * 1000 });
    const schedule = await closureBackupSchedule(env, accountId, { requestedAt });
    expect(schedule).toMatchObject([{ disposition }]);
    await env.DB.prepare(`INSERT INTO account_deletions
      (operation_id, account_id, phase, requested_at, cancellation_deadline_at)
      VALUES ('close', ?, 'requested', ?, ?)`).bind(accountId, requestedAt, requestedAt + 3 * day * 1000).run();
    if (renew) await seedEntitlement({ accountId, service: 'spb_hosted', status: 'active' });
    await claimClosureLapses(env.DB, accountId, requestedAt, env.RELAY_GRACE_DAYS);
    expect(await rowCount('spb_erasures')).toBe(disposition === 'erasing' && !renew ? 1 : 0);
  });

  it.each([0, 2 * day])('checks the supplied %i seconds of grace before consuming a reclaim hold', async graceSeconds => {
    const cutoff = (end + graceSeconds) * 1000 + 999;
    const reclaim = { id: 'held', prefix: 'users/previous/journal/', mailbox: addressLowerHash, graceSeconds };
    await env.DB.prepare(`INSERT INTO spb_closure_backups
      (id, operation_id, instance_id, prefix, mailbox_hashes, available_until)
      VALUES ('held', 'closed', 'journal', ?, ?, ?)`)
      .bind(reclaim.prefix, JSON.stringify([addressLowerHash]), last + day * 1000).run();
    const bind = nowMs => upsertSpbBinding(env.DB, {
      accountId, instanceId: 'journal', tokenHash: 'replacement', nowMs, reclaim,
      handoff: { handoffHash: 'transfer', payloadEncrypted: 'sealed', createdAt: nowMs, expiresAt: nowMs + 60000 },
    });
    expect(await bind(cutoff + 1)).toBe(false);
    expect(await rowCount('spb_closure_backups')).toBe(1);
    expect(await rowCount('spb_bindings')).toBe(0);
    expect(await rowCount('service_handoffs')).toBe(0);
    expect(await bind(cutoff)).toBe(true);
    expect(await rowCount('spb_closure_backups')).toBe(0);
    expect(await rowCount('service_handoffs')).toBe(1);
    expect(await env.DB.prepare('SELECT prefix FROM spb_reconnected_roots').first('prefix')).toBe(reclaim.prefix);
  });

  it('checks grace inside restore promotion before retiring the current writer', async () => {
    const { instanceId, privateKey, publicKeyPem } = await generateReachKeyPair();
    const ticket = 'restore-attempt';
    const assertion = await mintHomeReachAssertion({ instanceId, privateKey,
      claims: { scope: 'services.enable', service: 'spb', nonce: await restoreChallenge(ticket) } });
    const binding = await seedSpbBinding({ accountId, instanceId, tokenHash: 'original', createdAt: end * 1000 });
    const grant = { accountId, instanceId, previousHash: binding.tokenHash, createdAt: binding.createdAt,
      repositoryGeneration: null, nextToken: 'replacement' };
    const promote = nowMs => promoteRestore(env, ticket, grant, { assertion, ca_pubkey: publicKeyPem }, nowMs);
    const writer = () => env.DB.prepare('SELECT token_hash FROM spb_bindings').first('token_hash');
    expect((await promote(last + 1)).status).toBe(409);
    await env.DB.prepare(`INSERT INTO account_deletions
      (operation_id, account_id, phase, requested_at, cancellation_deadline_at)
      VALUES ('close', ?, 'frozen', ?, ?)`).bind(accountId, last - 1000, last + day * 1000).run();
    expect((await promote(last)).status).toBe(409);
    expect(await writer()).toBe(binding.tokenHash);
    expect(await rowCount('spb_retired_tokens')).toBe(0);
    await env.DB.prepare("UPDATE account_deletions SET phase='cancelled' WHERE operation_id='close'").run();
    expect((await promote(last)).status).toBe(200);
    expect(await writer()).toBe(await hashWithPepper(grant.nextToken, env));
    expect(await rowCount('spb_retired_tokens')).toBe(1);
  });
});
