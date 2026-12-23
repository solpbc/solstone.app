import { env as workerEnv } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import migration from '../migrations/0065_guest_purchases.sql?raw';
import { resetDb } from './helpers.js';

const run = async (sql) => {
  const statements = sql.split('\n').filter((line) => !line.trim().startsWith('--')).join('\n')
    .split(';').map((part) => part.trim()).filter(Boolean);
  for (const statement of statements) await workerEnv.DB.prepare(statement).run();
};
const rows = async (sql) => (await workerEnv.DB.prepare(sql).all()).results;

describe('migration 0065 guest purchases', () => {
  beforeEach(async () => {
    await resetDb();
    // The shape before this migration: one customer per sign-in.
    await workerEnv.DB.prepare('DROP TABLE stripe_customers').run();
    await run(`CREATE TABLE stripe_customers (
      account_id TEXT PRIMARY KEY, stripe_customer_id TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL,
      FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE)`);
    await workerEnv.DB.prepare('DROP TABLE guest_purchases').run();
    await run("INSERT INTO accounts (id, primary_email_id, created_at, last_signin_at) VALUES ('a', NULL, 1, 1)");
    await run("INSERT INTO stripe_customers (account_id, stripe_customer_id, created_at) VALUES ('a', 'cus_a', 7)");
  });

  it('keeps every customer, allows a second one, and still goes with the sign-in', async () => {
    await run(migration);
    expect(await rows('SELECT * FROM stripe_customers')).toEqual([
      { stripe_customer_id: 'cus_a', account_id: 'a', created_at: 7, guest: 0 },
    ]);
    await run("INSERT INTO stripe_customers (stripe_customer_id, account_id, created_at, guest) VALUES ('cus_b', 'a', 8, 1)");
    await expect(run("INSERT INTO stripe_customers (stripe_customer_id, account_id, created_at) VALUES ('cus_c', 'nobody', 8)"))
      .rejects.toThrow(/FOREIGN KEY/i);
    await run("DELETE FROM accounts WHERE id = 'a'");
    expect(await rows('SELECT * FROM stripe_customers')).toEqual([]);
    expect(await rows('SELECT * FROM guest_purchases')).toEqual([]);
  });
});
