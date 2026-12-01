import {
  accountIsOpen,
  getEntitlement,
  getScoutApplicationStatusByAccount,
} from './db.js';
import {
  renderBackupErasePage,
  renderBackupEraseStatusPage,
  renderNotFound,
} from './html.js';
import { html } from './index.js';
import {
  loadMenuContext,
  requireSignedInSession,
  signedInHtml,
  signedInRedirect,
} from './settings.js';
import { SPB_HOSTED_SERVICE as SERVICE } from './spb-entitlement.js';
import { LAPSE_RETENTION_MS } from './spb-sweep.js';

function notFoundHtml() {
  return html(renderNotFound(), { status: 404, headers: { 'Cache-Control': 'no-store' } });
}

const LAST_SEEN_SQL = `(SELECT max(m.ts) FROM spb_mint_audit m
  WHERE m.account_id=b.account_id AND m.instance_id=b.instance_id AND m.ts >= b.created_at
  AND m.outcome='minted' AND m.scope IN ('backup','operated','maintenance')) AS last_seen_at`;

export async function loadServicesSpbBackupData(db, accountId, nowMs) {
  try {
    const [bindingsRes, receiptsRes, scoutApp] = await Promise.all([
      db.prepare(`SELECT b.instance_id, e.first_enrolled_at, ${LAST_SEEN_SQL}, b.lapsed_at,
        EXISTS(SELECT 1 FROM passkey_credentials k WHERE k.account_id=b.account_id
          AND k.revoked_at IS NULL AND k.created_at < e.first_enrolled_at) AS passkey,
        (b.recovery_verifier IS NOT NULL AND b.recovery_key_object IS NOT NULL) AS recovery_key
        FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id,instance_id)
        WHERE b.account_id=? AND ${accountIsOpen}
        ORDER BY b.created_at, b.instance_id`).bind(accountId).all(),
      db.prepare(`SELECT id, instance_id, method, accepted_at, verified_at
        FROM spb_erasures
        WHERE account_id=?
        ORDER BY accepted_at DESC`).bind(accountId).all(),
      getScoutApplicationStatusByAccount(db, { accountId }),
    ]);
    const backups = bindingsRes.results || [];
    const receipts = receiptsRes.results || [];
    const lapsedTimes = backups
      .map((row) => (row.lapsed_at == null ? null : Number(row.lapsed_at)))
      .filter((ts) => Number.isFinite(ts));
    const lapsedAtMs = lapsedTimes.length ? Math.min(...lapsedTimes) : null;
    return {
      backups,
      receipts,
      hasScoutComp: scoutApp?.status === 'approved',
      lapsedAtMs,
      autoEraseAfterMs: lapsedAtMs == null ? null : lapsedAtMs + LAPSE_RETENTION_MS,
      nowMs,
      listLoadError: false,
    };
  } catch {
    return {
      backups: [],
      receipts: [],
      hasScoutComp: false,
      lapsedAtMs: null,
      autoEraseAfterMs: null,
      nowMs,
      listLoadError: true,
    };
  }
}

export async function handleBackupErasePage(req, env, rawInstanceId) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  const accountId = session.account_id;
  const instanceId = typeof rawInstanceId === 'string' ? rawInstanceId.trim() : '';
  if (!instanceId || instanceId.length > 256) {
    return notFoundHtml();
  }

  const [binding, pendingErase, latestErase, menu, entitlement, scoutApp, siblingRow, activePasskeysRow, activeDeletion] = await Promise.all([
    env.DB.prepare(`SELECT b.instance_id, b.lapsed_at, b.recovery_verifier, b.recovery_key_object,
      e.instance_id AS enrollment_instance_id, e.first_enrolled_at, ${LAST_SEEN_SQL}
      FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id,instance_id)
      WHERE b.account_id=? AND b.instance_id=?`).bind(accountId, instanceId).first(),
    env.DB.prepare(`SELECT id FROM spb_erasures
      WHERE account_id=? AND instance_id=? AND verified_at IS NULL
      ORDER BY accepted_at DESC LIMIT 1`).bind(accountId, instanceId).first(),
    env.DB.prepare(`SELECT id FROM spb_erasures
      WHERE account_id=? AND instance_id=?
      ORDER BY accepted_at DESC LIMIT 1`).bind(accountId, instanceId).first(),
    loadMenuContext(env, accountId, nowMs),
    getEntitlement(env.DB, { accountId, service: SERVICE }),
    getScoutApplicationStatusByAccount(env.DB, { accountId }),
    env.DB.prepare(`SELECT COUNT(*) AS count FROM spb_bindings b
      WHERE b.account_id=? AND b.instance_id<>?
        AND NOT EXISTS (SELECT 1 FROM spb_erasures x
          WHERE x.account_id=b.account_id AND x.instance_id=b.instance_id AND x.verified_at IS NULL)`)
      .bind(accountId, instanceId).first(),
    env.DB.prepare(`SELECT COUNT(*) AS count FROM passkey_credentials
      WHERE account_id=? AND revoked_at IS NULL`).bind(accountId).first(),
    env.DB.prepare(`SELECT operation_id FROM account_deletions
      WHERE account_id=? AND phase IN ('requested','frozen','purging') LIMIT 1`)
      .bind(accountId).first(),
  ]);

  if (pendingErase?.id) {
    return signedInRedirect(`/services/backup/erase/${encodeURIComponent(instanceId)}/status?id=${encodeURIComponent(pendingErase.id)}`);
  }
  if (!binding) {
    if (latestErase?.id) {
      return signedInRedirect(`/services/backup/erase/${encodeURIComponent(instanceId)}/status?id=${encodeURIComponent(latestErase.id)}`);
    }
    return notFoundHtml();
  }

  const hasEnrollment = binding.enrollment_instance_id != null;
  const startKnown = hasEnrollment && binding.first_enrolled_at != null;
  let eligiblePasskeys = [];
  if (startKnown) {
    const res = await env.DB.prepare(`SELECT created_at FROM passkey_credentials
      WHERE account_id=? AND revoked_at IS NULL AND created_at < ?
      ORDER BY created_at ASC`).bind(accountId, binding.first_enrolled_at).all();
    eligiblePasskeys = res.results || [];
  }

  const hasRecoveryVerifier = Boolean(hasEnrollment && binding.recovery_verifier && binding.recovery_key_object);
  const hasAnyActivePasskey = Number(activePasskeysRow?.count || 0) > 0;
  const siblingActiveBackupCount = Number(siblingRow?.count || 0);
  const lapsedAtMs = binding.lapsed_at == null ? null : Number(binding.lapsed_at);
  const hasScoutComp = scoutApp?.status === 'approved';

  let proofMode = 'none';
  if (eligiblePasskeys.length > 0 && hasRecoveryVerifier) {
    proofMode = 'both';
  } else if (eligiblePasskeys.length > 0) {
    proofMode = 'passkeyOnly';
  } else if (hasRecoveryVerifier) {
    if (!startKnown) proofMode = 'keyOnlyUnknown';
    else if (hasAnyActivePasskey) proofMode = 'keyOnlyNewer';
    else proofMode = 'keyOnlyEmail';
  }

  return signedInHtml(renderBackupErasePage({
    menu,
    entitlement,
    hasScoutComp,
    nowMs,
    backup: {
      instanceId: binding.instance_id,
      firstEnrolledAt: binding.first_enrolled_at == null ? null : Number(binding.first_enrolled_at),
      lastSeenAt: binding.last_seen_at == null ? null : Number(binding.last_seen_at),
      lapsedAt: lapsedAtMs,
      autoEraseAfterMs: lapsedAtMs == null ? null : lapsedAtMs + LAPSE_RETENTION_MS,
    },
    proofMode,
    startKnown,
    eligiblePasskeyCount: eligiblePasskeys.length,
    earliestPasskeyCreatedAt: eligiblePasskeys.length ? Number(eligiblePasskeys[0].created_at) : null,
    siblingActiveBackupCount,
    accountDeletionActive: Boolean(activeDeletion),
    erasureAvailable: env.SPB_SWEEP_ENABLED === 'true',
  }));
}

export async function handleBackupEraseStatusPage(req, env, rawInstanceId) {
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  const accountId = session.account_id;
  const instanceId = typeof rawInstanceId === 'string' ? rawInstanceId.trim() : '';
  if (!instanceId || instanceId.length > 256) {
    return notFoundHtml();
  }
  const url = new URL(req.url);
  const requestedId = (url.searchParams.get('id') || '').trim();

  const [receipt, menu, entitlement, scoutApp, remainingRow] = await Promise.all([
    requestedId
      ? env.DB.prepare(`SELECT id, instance_id, method, accepted_at, verified_at
          FROM spb_erasures WHERE account_id=? AND instance_id=? AND id=?`)
        .bind(accountId, instanceId, requestedId).first()
      : env.DB.prepare(`SELECT id, instance_id, method, accepted_at, verified_at
          FROM spb_erasures WHERE account_id=? AND instance_id=?
          ORDER BY accepted_at DESC LIMIT 1`)
        .bind(accountId, instanceId).first(),
    loadMenuContext(env, accountId, nowMs),
    getEntitlement(env.DB, { accountId, service: SERVICE }),
    getScoutApplicationStatusByAccount(env.DB, { accountId }),
    env.DB.prepare(`SELECT COUNT(*) AS count FROM spb_bindings b
      WHERE b.account_id=?
        AND NOT EXISTS (SELECT 1 FROM spb_erasures x
          WHERE x.account_id=b.account_id AND x.instance_id=b.instance_id AND x.verified_at IS NULL)`)
      .bind(accountId).first(),
  ]);

  if (!receipt) {
    return notFoundHtml();
  }

  return signedInHtml(renderBackupEraseStatusPage({
    menu,
    entitlement,
    hasScoutComp: scoutApp?.status === 'approved',
    remainingActiveBackups: Number(remainingRow?.count || 0),
    receipt: {
      id: receipt.id,
      instanceId: receipt.instance_id,
      method: receipt.method,
      acceptedAt: Number(receipt.accepted_at),
      verifiedAt: receipt.verified_at == null ? null : Number(receipt.verified_at),
    },
  }));
}
