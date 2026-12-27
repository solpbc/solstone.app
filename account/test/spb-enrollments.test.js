import { env } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import { upsertSpbBinding } from '../src/db.js';
import { resetDb, seedAccount } from './helpers.js';
import migration from '../migrations/0055_spb_enrollments.sql?raw';

const instanceId = 'journal-a';

function enrolled(accountId) {
  return env.DB.prepare(
    'SELECT first_enrolled_at FROM spb_enrollments WHERE account_id = ? AND instance_id = ?'
  ).bind(accountId, instanceId).first();
}

describe('first enrollment of a hosted journal', () => {
  beforeEach(resetDb);

  it('retains the original date across reconnection', async () => {
    const { accountId } = await seedAccount();
    const binding = { accountId, instanceId, tokenHash: 'first', nowMs: 100 };
    expect(await upsertSpbBinding(env.DB, binding)).toBe(true);
    expect(await upsertSpbBinding(env.DB, { ...binding, tokenHash: 'second', nowMs: 200, allowReplacement: true })).toBe(true);
    expect(await enrolled(accountId)).toEqual({ first_enrolled_at: 100 });
  });

  it('migrates continuous bindings and preserves uncertainty after a prior sweep', async () => {
    const continuous = await seedAccount();
    const prior = await seedAccount({ email: 'second@example.com' });
    for (const { accountId } of [continuous, prior]) {
      await upsertSpbBinding(env.DB, { accountId, instanceId, tokenHash: accountId, nowMs: 200 });
    }
    await env.DB.prepare('DELETE FROM spb_enrollments').run();
    await env.DB.prepare('INSERT INTO spb_sweep_audit (account_id, instance_id, ts) VALUES (?, ?, ?)')
      .bind(prior.accountId, instanceId, 100).run();
    for (const sql of migration.replace(/^--.*$/gm, '').split(';').map(s => s.trim()).filter(Boolean)) {
      await env.DB.prepare(sql).run();
    }
    expect(await enrolled(continuous.accountId)).toEqual({ first_enrolled_at: 200 });
    expect(await enrolled(prior.accountId)).toEqual({ first_enrolled_at: null });
    await upsertSpbBinding(env.DB, {
      accountId: prior.accountId, instanceId, tokenHash: 'later', nowMs: 500, allowReplacement: true,
    });
    expect(await enrolled(prior.accountId)).toEqual({ first_enrolled_at: null });
  });
});
