import { env } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index.js';
import { backupEraseJs } from '../src/inline/backup-erase.js';
import { base64UrlEncode } from '../src/crypto.js';
import { insertSpbMintAudit, upsertSpbBinding } from '../src/db.js';
import {
  makeTestEnv,
  resetDb,
  seedAccount,
  seedCredential,
  seedEntitlement,
  seedScoutApplication,
  seedSession,
} from './helpers.js';

const ORIGIN = 'https://services.solstone.app';
const SPB_SERVICE = 'spb_hosted';

function getPage(path, testEnv, cookie) {
  return worker.fetch(new Request(`${ORIGIN}${path}`, {
    headers: cookie ? { Cookie: cookie } : {},
  }), testEnv);
}

async function seedVerifier(accountId, instanceId) {
  const pair = await crypto.subtle.generateKey('Ed25519', true, ['sign', 'verify']);
  const verifier = base64UrlEncode(new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey)));
  const keyId = 'b'.repeat(64);
  await env.DB.prepare(
    'UPDATE spb_bindings SET recovery_verifier = ?, recovery_key_object = ? WHERE account_id = ? AND instance_id = ?',
  ).bind(verifier, keyId, accountId, instanceId).run();
}

describe('spb selected-backup erasure UI', () => {
  beforeEach(async () => {
    await resetDb();
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('requires sign-in for erase confirmation and status pages', async () => {
    const testEnv = makeTestEnv();
    const confirmRes = await getPage('/services/backup/erase/test-journal', testEnv);
    expect(confirmRes.status).toBe(303);
    expect(confirmRes.headers.get('Location')).toBe('/');
    expect(confirmRes.headers.get('Cache-Control')).toBe('no-store');

    const statusRes = await getPage('/services/backup/erase/test-journal/status?id=rec_1', testEnv);
    expect(statusRes.status).toBe(303);
    expect(statusRes.headers.get('Location')).toBe('/');
    expect(statusRes.headers.get('Cache-Control')).toBe('no-store');
  });

  it('lists active, erasing, erased, empty, and lapsed backups inline on /services/backup with last_seen_at in /options', async () => {
    const testEnv = makeTestEnv();
    const { accountId } = await seedAccount({ email: 'erasure-list@example.com', testEnv });
    const { cookie } = await seedSession(accountId, { testEnv });
    await seedEntitlement({
      accountId,
      service: SPB_SERVICE,
      status: 'active',
      currentPeriodEnd: 1_800_000_000,
    });

    // Empty state on active entitlement
    const emptyRes = await getPage('/services/backup', testEnv, cookie);
    expect(emptyRes.status).toBe(200);
    expect(await emptyRes.text()).toContain('data-backups-state="empty"');

    await upsertSpbBinding(env.DB, { accountId, instanceId: 'journal-no-enrollment', tokenHash: 'tok-unconfirmed', nowMs: Date.now() });
    await env.DB.prepare("DELETE FROM spb_enrollments WHERE instance_id = 'journal-no-enrollment'").run();
    const unconfirmed = await (await getPage('/services/backup', testEnv, cookie)).text();
    expect(unconfirmed).toContain('journals connected to encrypted backup');
    expect(unconfirmed).toContain('start date not on file');
    expect(unconfirmed).not.toContain('backups sol pbc holds');
    expect(unconfirmed).not.toContain('your encrypted backup is on');
    await env.DB.prepare("DELETE FROM spb_bindings WHERE instance_id = 'journal-no-enrollment'").run();

    // Seed two active bindings + writer mint audit (and a restore mint that must NOT advance last_seen_at)
    const now = Date.now();
    const startedA = now - 40 * 86_400_000;
    const mintedA = now - 2 * 3_600_000;
    const startedB = now - 15 * 86_400_000;
    await upsertSpbBinding(env.DB, { accountId, instanceId: 'journal-alpha', tokenHash: 'tok-a', nowMs: startedA });
    await upsertSpbBinding(env.DB, { accountId, instanceId: 'journal-beta', tokenHash: 'tok-b', nowMs: startedB });
    await insertSpbMintAudit(env.DB, {
      accountId,
      instanceId: 'journal-alpha',
      prefix: null,
      scope: 'operated',
      ttl: 60,
      outcome: 'minted',
      ts: mintedA,
    });
    await insertSpbMintAudit(env.DB, {
      accountId,
      instanceId: 'journal-alpha',
      prefix: null,
      scope: 'restore',
      ttl: 60,
      outcome: 'minted',
      ts: now - 1_000,
    });

    // Pending erasure on journal-beta + verified erasure on historical journal-gamma
    await env.DB.prepare(
      `INSERT INTO spb_erasures (id, account_id, instance_id, binding_created_at, method, accepted_at, safe_after, verified_at)
       VALUES (?, ?, ?, ?, 'passkey', ?, ?, NULL)`,
    ).bind('erase-beta', accountId, 'journal-beta', startedB, now - 60_000, now + 3_600_000).run();
    await env.DB.prepare(
      `INSERT INTO spb_erasures (id, account_id, instance_id, binding_created_at, method, accepted_at, safe_after, verified_at)
       VALUES (?, ?, ?, ?, 'recovery_key', ?, ?, ?)`,
    ).bind('erase-gamma', accountId, 'journal-gamma', startedA, now - 86_400_000, now - 43_200_000, now - 3_600_000).run();

    // Options JSON surfaces max(last_seen_at, minted audit ts)
    const optionsRes = await getPage('/services/backup/erase/options', testEnv, cookie);
    expect(optionsRes.status).toBe(200);
    const optionsJson = await optionsRes.json();
    const alphaOpt = optionsJson.backups.find((b) => b.instance_id === 'journal-alpha');
    expect(alphaOpt.last_seen_at).toBe(mintedA);

    // Inline list renders active, erasing, and erased rows with exact routes
    const listRes = await getPage('/services/backup', testEnv, cookie);
    expect(listRes.status).toBe(200);
    const listHtml = await listRes.text();
    expect(listHtml).toContain('data-backups-state="list"');
    expect(listHtml).toContain('data-backup-row="active" data-instance-id="journal-alpha"');
    expect(listHtml).toContain('href="/services/backup/erase/journal-alpha"');
    expect(listHtml).toContain('data-backup-row="erasing" data-instance-id="journal-beta"');
    expect(listHtml).toContain('href="/services/backup/erase/journal-beta/status?id=erase-beta"');
    expect(listHtml).toContain('data-backup-row="erased" data-instance-id="journal-gamma"');
    expect(listHtml).toContain('href="/services/backup/erase/journal-gamma/status?id=erase-gamma"');
    expect(listHtml).toContain('data-backup-retention="paid"');

    // Paid + approved scout switches retention disclosure state
    await seedScoutApplication({ accountId, status: 'approved', testEnv });
    const paidScoutHtml = await (await getPage('/services/backup', testEnv, cookie)).text();
    expect(paidScoutHtml).toContain('data-backup-retention="paid-scout"');

    // Lapsed state (entitlement canceled, binding marked lapsed_at) still renders inline list and lapsed notice
    await seedEntitlement({
      accountId,
      service: SPB_SERVICE,
      status: 'canceled',
      currentPeriodEnd: Math.floor((now - 5 * 86_400_000) / 1000),
    });
    await env.DB.prepare('UPDATE spb_bindings SET lapsed_at = ? WHERE account_id = ? AND instance_id = ?')
      .bind(now - 5 * 86_400_000, accountId, 'journal-alpha').run();
    const lapsedHtml = await (await getPage('/services/backup', testEnv, cookie)).text();
    expect(lapsedHtml).toContain('data-backup-retention="lapsed"');
    expect(lapsedHtml).toContain('data-backup-row="active" data-instance-id="journal-alpha"');
  });

  it('renders proof modes S1, S2, S3a, S3b, S3c, and S4 accurately and enforces checkbox and no-form-name security invariants', async () => {
    const testEnv = makeTestEnv();
    const { accountId } = await seedAccount({ email: 'erasure-modes@example.com', testEnv });
    const { cookie } = await seedSession(accountId, { testEnv });
    await seedEntitlement({
      accountId,
      service: SPB_SERVICE,
      status: 'active',
      currentPeriodEnd: 1_800_000_000,
    });

    const started = Date.now() - 10 * 86_400_000;

    // S4: no earlier passkey and no recovery verifier -> ineligible
    await upsertSpbBinding(env.DB, { accountId, instanceId: 'j-none', tokenHash: 't1', nowMs: started });
    const s4Res = await getPage('/services/backup/erase/j-none', testEnv, cookie);
    expect(s4Res.status).toBe(200);
    const s4Html = await s4Res.text();
    expect(s4Html).toContain('data-erase-state="ineligible"');
    expect(s4Html).toContain('data-proof-mode="none"');
    expect(s4Html).toContain('data-ineligible-option="computer"');
    expect(s4Html).toContain('data-ineligible-option="restore"');
    expect(s4Html).toContain('data-ineligible-option="lapse"');

    // S3a: email-only sign-in + recovery verifier -> keyOnlyEmail
    await upsertSpbBinding(env.DB, { accountId, instanceId: 'j-key-email', tokenHash: 't2', nowMs: started });
    await seedVerifier(accountId, 'j-key-email');
    const s3aHtml = await (await getPage('/services/backup/erase/j-key-email', testEnv, cookie)).text();
    expect(s3aHtml).toContain('data-erase-state="confirm"');
    expect(s3aHtml).toContain('data-proof-mode="keyOnlyEmail"');
    expect(s3aHtml).toContain('data-proof-block="recovery-key"');
    expect(s3aHtml).not.toContain('data-proof-block="passkey"');
    // Security invariant: recovery key textarea has no `name` attribute and sits outside any <form>
    const keyTextareaMatch = s3aHtml.match(/<textarea\b[^>]*id="erase-recovery-key"[^>]*>/);
    expect(keyTextareaMatch).not.toBeNull();
    expect(keyTextareaMatch[0]).not.toMatch(/\bname=/);
    expect(s3aHtml).toContain('id="erase-ack" type="checkbox" name="confirmation" value="yes" required');
    expect(s3aHtml).toContain('data-erase-notice="local-computer"');

    // S3b: newer passkey only (created after start) + recovery verifier -> keyOnlyNewer
    await seedCredential({ accountId, credentialId: 'cred-newer', createdAt: started + 60_000 });
    const s3bHtml = await (await getPage('/services/backup/erase/j-key-email', testEnv, cookie)).text();
    expect(s3bHtml).toContain('data-proof-mode="keyOnlyNewer"');

    // S3c: unknown enrollment start (first_enrolled_at IS NULL) + recovery verifier -> keyOnlyUnknown
    await upsertSpbBinding(env.DB, { accountId, instanceId: 'j-key-unknown', tokenHash: 't3', nowMs: started });
    await env.DB.prepare('UPDATE spb_enrollments SET first_enrolled_at = NULL WHERE account_id = ? AND instance_id = ?')
      .bind(accountId, 'j-key-unknown').run();
    await seedVerifier(accountId, 'j-key-unknown');
    const s3cHtml = await (await getPage('/services/backup/erase/j-key-unknown', testEnv, cookie)).text();
    expect(s3cHtml).toContain('data-proof-mode="keyOnlyUnknown"');

    // S2: earlier passkey + no recovery verifier -> passkeyOnly
    await seedCredential({ accountId, credentialId: 'cred-earlier', createdAt: started - 60_000 });
    const s2Html = await (await getPage('/services/backup/erase/j-none', testEnv, cookie)).text();
    expect(s2Html).toContain('data-proof-mode="passkeyOnly"');
    expect(s2Html).toContain('data-proof-block="passkey"');
    expect(s2Html).not.toContain('data-proof-block="recovery-key"');

    // S1: earlier passkey + recovery verifier -> both
    const s1Html = await (await getPage('/services/backup/erase/j-key-email', testEnv, cookie)).text();
    expect(s1Html).toContain('data-proof-mode="both"');
    expect(s1Html).toContain('data-proof-block="passkey"');
    expect(s1Html).toContain('data-proof-block="recovery-key"');

    // Lapsed state suppresses local-computer notice on confirm and computer/restore options on S4
    await seedEntitlement({ accountId, service: SPB_SERVICE, status: 'canceled', currentPeriodEnd: 1_700_000_000 });
    await env.DB.prepare('UPDATE spb_bindings SET lapsed_at = ? WHERE account_id = ?')
      .bind(Date.now() - 86_400_000, accountId).run();
    const lapsedConfirmHtml = await (await getPage('/services/backup/erase/j-key-email', testEnv, cookie)).text();
    expect(lapsedConfirmHtml).not.toContain('data-erase-notice="local-computer"');

    // Disable SPB_SWEEP_ENABLED -> unavailable banner + disabled buttons
    const disabledEnv = makeTestEnv({ SPB_SWEEP_ENABLED: 'false' });
    const disabledHtml = await (await getPage('/services/backup/erase/j-key-email', disabledEnv, cookie)).text();
    expect(disabledHtml).toContain('data-erase-banner="erasure-unavailable"');
    expect(disabledHtml).toMatch(/data-erase-passkey="1"[^>]*disabled/);
    expect(disabledHtml).toMatch(/data-erase-key-submit="1"[^>]*disabled/);
  });

  it('redirects active/verified erasures to /status, renders S5 and S6, isolates accounts with 404, and groups spb_erasures on /transparency', async () => {
    const testEnv = makeTestEnv();
    const owner = await seedAccount({ email: 'erasure-owner@example.com', testEnv });
    const ownerSession = await seedSession(owner.accountId, { testEnv });
    const other = await seedAccount({ email: 'erasure-other@example.com', testEnv });
    const otherSession = await seedSession(other.accountId, { testEnv });
    await seedEntitlement({
      accountId: owner.accountId,
      service: SPB_SERVICE,
      status: 'active',
      currentPeriodEnd: 1_800_000_000,
    });

    const now = Date.now();
    await upsertSpbBinding(env.DB, { accountId: owner.accountId, instanceId: 'j-pending', tokenHash: 'tp', nowMs: now - 86_400_000 });
    await env.DB.prepare(
      `INSERT INTO spb_erasures (id, account_id, instance_id, binding_created_at, method, accepted_at, safe_after, verified_at)
       VALUES ('rec-pending', ?, 'j-pending', ?, 'passkey', ?, ?, NULL)`,
    ).bind(owner.accountId, now - 86_400_000, now - 60_000, now + 3_600_000).run();
    await env.DB.prepare(
      `INSERT INTO spb_erasures (id, account_id, instance_id, binding_created_at, method, accepted_at, safe_after, verified_at)
       VALUES ('rec-verified', ?, 'j-verified', ?, 'recovery_key', ?, ?, ?)`,
    ).bind(owner.accountId, now - 172_800_000, now - 86_400_000, now - 43_200_000, now - 1_000).run();

    // Pending erasure redirects confirm -> status
    const pendingRedirect = await getPage('/services/backup/erase/j-pending', testEnv, ownerSession.cookie);
    expect(pendingRedirect.status).toBe(303);
    expect(pendingRedirect.headers.get('Location')).toBe('/services/backup/erase/j-pending/status?id=rec-pending');

    // Verified erasure (binding removed) also redirects confirm -> status
    const verifiedRedirect = await getPage('/services/backup/erase/j-verified', testEnv, ownerSession.cookie);
    expect(verifiedRedirect.status).toBe(303);
    expect(verifiedRedirect.headers.get('Location')).toBe('/services/backup/erase/j-verified/status?id=rec-verified');

    // S5 erasing status page
    const s5Res = await getPage('/services/backup/erase/j-pending/status?id=rec-pending', testEnv, ownerSession.cookie);
    expect(s5Res.status).toBe(200);
    const s5Html = await s5Res.text();
    expect(s5Html).toContain('data-erase-state="erasing"');
    expect(s5Html).toContain('data-receipt-id="rec-pending"');

    // S6 verified status page
    const s6Res = await getPage('/services/backup/erase/j-verified/status?id=rec-verified', testEnv, ownerSession.cookie);
    expect(s6Res.status).toBe(200);
    const s6Html = await s6Res.text();
    expect(s6Html).toContain('data-erase-state="verified"');
    expect(s6Html).toContain('data-receipt-id="rec-verified"');
    expect(s6Html).toContain('href="/transparency"');
    expect(s6Html).toContain('class="notice"');

    // Already-canceled paid subscription suppresses the "still active / cancel it" notice
    await seedEntitlement({
      accountId: owner.accountId,
      service: SPB_SERVICE,
      status: 'active',
      currentPeriodEnd: 1_800_000_000,
      cancelAtPeriodEnd: true,
    });
    const s6CanceledHtml = await (await getPage('/services/backup/erase/j-verified/status?id=rec-verified', testEnv, ownerSession.cookie)).text();
    expect(s6CanceledHtml).not.toContain('class="notice"');

    // Cross-account isolation: another signed-in account gets 404 with security headers on confirm & status
    const otherConfirm = await getPage('/services/backup/erase/j-pending', testEnv, otherSession.cookie);
    expect(otherConfirm.status).toBe(404);
    expect(otherConfirm.headers.get('X-Frame-Options')).toBe('DENY');

    const otherStatus = await getPage('/services/backup/erase/j-verified/status?id=rec-verified', testEnv, otherSession.cookie);
    expect(otherStatus.status).toBe(404);
    expect(otherStatus.headers.get('X-Frame-Options')).toBe('DENY');

    // Unknown instance -> 404
    const missing = await getPage('/services/backup/erase/nonexistent-id', testEnv, ownerSession.cookie);
    expect(missing.status).toBe(404);

    // /transparency places spb_erasures under encrypted backup (not other records)
    const transRes = await getPage('/transparency', testEnv, ownerSession.cookie);
    expect(transRes.status).toBe(200);
    const transHtml = await transRes.text();
    expect(transHtml).toContain('j-verified');
    expect(transHtml).toContain('rec-verified');
    expect(transHtml).not.toContain('other records');
  });

  it('compiles backupEraseJs() cleanly without syntax errors or script-closing tags', () => {
    const code = backupEraseJs();
    expect(code).not.toContain('</script');
    expect(() => new Function(code)).not.toThrow();
  });
});
