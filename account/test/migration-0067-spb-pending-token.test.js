import { env as workerEnv } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import migration from '../migrations/0067_spb_pending_token.sql?raw';
import { resetDb, seedAccount } from './helpers.js';

const statementsOf = (sql) => sql
  .split('\n')
  .filter((line) => !line.trim().startsWith('--'))
  .join('\n')
  .split(';')
  .map((part) => part.trim())
  .filter(Boolean);

const runSql = async (sql) => {
  for (const statement of statementsOf(sql)) {
    await workerEnv.DB.prepare(statement).run();
  }
};

const tableColumns = async (table) => {
  const { results } = await workerEnv.DB.prepare(`PRAGMA table_info("${table}")`).all();
  return results.map(({ name, type, notnull, dflt_value: fallback, pk }) => ({
    name,
    type,
    notnull,
    fallback,
    pk,
  }));
};

const queryPlan = async (sql, ...binds) => {
  const { results } = await workerEnv.DB.prepare(`EXPLAIN QUERY PLAN ${sql}`).bind(...binds).all();
  return results.map((row) => row.detail).join(' | ');
};

const PENDING_LOOKUP_SQL = `SELECT b.account_id, b.instance_id, b.lapsed_at, b.token_hash, b.created_at, e.repository_generation
  FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id, instance_id)
  WHERE b.pending_token_hash = ? AND b.pending_token_hash IS NOT NULL`;

describe('migration 0067 spb_bindings.pending_token_hash', () => {
  let canonicalColumns;
  let acct1;
  let acct2;

  beforeEach(async () => {
    await resetDb();
    canonicalColumns = await tableColumns('spb_bindings');
    acct1 = (await seedAccount({ email: 'mig67-a@example.com' })).accountId;
    acct2 = (await seedAccount({ email: 'mig67-b@example.com' })).accountId;
    await workerEnv.DB.prepare('DROP TABLE spb_bindings').run();
    await workerEnv.DB.prepare(
      `CREATE TABLE spb_bindings (
         account_id TEXT NOT NULL,
         instance_id TEXT NOT NULL,
         created_at INTEGER NOT NULL,
         last_seen_at INTEGER NOT NULL,
         token_hash TEXT,
         lapsed_at INTEGER,
         recovery_verifier TEXT,
         verifier_revision TEXT,
         recovery_key_object TEXT,
         PRIMARY KEY (account_id, instance_id),
         FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
       )`
    ).run();
    await workerEnv.DB.prepare('CREATE INDEX idx_spb_bindings_account_id ON spb_bindings(account_id)').run();
    await workerEnv.DB.prepare(
      'CREATE UNIQUE INDEX idx_spb_bindings_token_hash ON spb_bindings(token_hash) WHERE token_hash IS NOT NULL'
    ).run();
    await workerEnv.DB.prepare(
      `INSERT INTO spb_bindings (account_id, instance_id, created_at, last_seen_at, token_hash)
       VALUES (?, 'inst-1', 1000, 1000, 'hash-1'), (?, 'inst-2', 2000, 2000, 'hash-2')`
    ).bind(acct1, acct2).run();
  });

  it('adds pending_token_hash matching schema.sql, leaves existing rows NULL, and indexes pending lookups', async () => {
    const [alterSql, indexSql] = statementsOf(migration);
    expect(alterSql).toMatch(/ALTER TABLE spb_bindings ADD COLUMN pending_token_hash TEXT/i);
    expect(indexSql).toMatch(/CREATE UNIQUE INDEX IF NOT EXISTS idx_spb_bindings_pending_token_hash/i);

    await workerEnv.DB.prepare(alterSql).run();
    const beforeIndexPlan = await queryPlan(PENDING_LOOKUP_SQL, 'pending-probe');
    expect(beforeIndexPlan).toMatch(/SCAN/i);

    await workerEnv.DB.prepare(indexSql).run();
    const afterIndexPlan = await queryPlan(PENDING_LOOKUP_SQL, 'pending-probe');
    expect(afterIndexPlan).toMatch(/SEARCH/i);
    expect(afterIndexPlan).toContain('idx_spb_bindings_pending_token_hash');
    expect(afterIndexPlan).not.toMatch(/SCAN/i);

    expect(await tableColumns('spb_bindings')).toEqual(canonicalColumns);
    const { results } = await workerEnv.DB
      .prepare('SELECT account_id, instance_id, token_hash, pending_token_hash FROM spb_bindings ORDER BY instance_id')
      .all();
    expect(results).toEqual([
      { account_id: acct1, instance_id: 'inst-1', token_hash: 'hash-1', pending_token_hash: null },
      { account_id: acct2, instance_id: 'inst-2', token_hash: 'hash-2', pending_token_hash: null },
    ]);
  });

  it('enforces uniqueness for non-NULL pending_token_hash while permitting multiple NULL rows', async () => {
    await runSql(migration);
    await workerEnv.DB.prepare(
      'UPDATE spb_bindings SET pending_token_hash = ? WHERE account_id = ?'
    ).bind('pending-shared', acct1).run();
    await expect(
      workerEnv.DB.prepare(
        'UPDATE spb_bindings SET pending_token_hash = ? WHERE account_id = ?'
      ).bind('pending-shared', acct2).run()
    ).rejects.toThrow(/UNIQUE/i);
    await workerEnv.DB.prepare(
      'UPDATE spb_bindings SET pending_token_hash = NULL WHERE account_id = ?'
    ).bind(acct1).run();
    await workerEnv.DB.prepare(
      'UPDATE spb_bindings SET pending_token_hash = NULL WHERE account_id = ?'
    ).bind(acct2).run();
    const { results } = await workerEnv.DB
      .prepare('SELECT COUNT(*) AS count FROM spb_bindings WHERE pending_token_hash IS NULL')
      .all();
    expect(results[0].count).toBe(2);
  });
});
