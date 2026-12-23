import { env as workerEnv } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import before from '../migrations/0065_guest_purchases.sql?raw';
import migration from '../migrations/0066_guest_purchase_service.sql?raw';
import { resetDb } from './helpers.js';

const run = async (sql) => {
  const statements = sql.split('\n').filter((line) => !line.trim().startsWith('--')).join('\n')
    .split(';').map((part) => part.trim()).filter(Boolean);
  for (const statement of statements) await workerEnv.DB.prepare(statement).run();
};
const rows = async (sql) => (await workerEnv.DB.prepare(sql).all()).results;
const columns = async () => (await rows('PRAGMA table_info(guest_purchases)'))
  .map(({ name, type, notnull, dflt_value: fallback }) => ({ name, type, notnull, fallback }));

describe('migration 0066 guest purchase service', () => {
  let schema;
  beforeEach(async () => {
    await resetDb();
    schema = await columns();
    await run('DROP TABLE guest_purchases');
    await run(before.slice(before.indexOf('CREATE TABLE IF NOT EXISTS guest_purchases') >= 0
      ? before.indexOf('CREATE TABLE IF NOT EXISTS guest_purchases') : before.indexOf('CREATE TABLE guest_purchases')));
    await run(`INSERT INTO guest_purchases (id, handoff_hash, handoff_expires_at, browser_token_hash, instance_id,
      consent_acked_at, consent_disclosure_version, created_at, outcome)
      VALUES ('p', 'h', 9, 'b', 'i', 1, 'v', 1, 'attached')`);
  });

  it('takes a purchase from the Worker that was live before it', async () => {
    await run(migration);
    await run(`INSERT INTO guest_purchases (id, handoff_hash, handoff_expires_at, browser_token_hash, instance_id,
      consent_acked_at, consent_disclosure_version, created_at) VALUES ('q', 'h2', 9, 'b', 'i', 1, 'v', 1)`);
    expect(await rows("SELECT service, plan, binding_token_hash, created_enrollment, move_declined FROM guest_purchases WHERE id = 'q'"))
      .toEqual([{ service: 'sme', plan: '', binding_token_hash: null, created_enrollment: 0, move_declined: 0 }]);
  });

  it('makes every purchase already on record solstone.me\'s, and matches the schema file', async () => {
    await run(migration);
    expect(await rows('SELECT id, outcome, service, plan, binding_token_hash, move_declined FROM guest_purchases'))
      .toEqual([{ id: 'p', outcome: 'attached', service: 'sme', plan: '', binding_token_hash: null, move_declined: 0 }]);
    expect(await columns()).toEqual(schema);
    await expect(run("UPDATE guest_purchases SET service = 'other'")).rejects.toThrow(/CHECK/i);
  });
});
