import { manageBackupVerifier } from './spb-verifier.js';
import { confirmBackupToken, promotePendingSpbToken, rotateBackupToken } from './spb-rotate.js';
import { isRestoreGrant, openRestoreGrant, promoteRestore } from './spb-restore-grant.js';
import { hashWithPepper } from './crypto.js';
import {
  findRetiredSpbToken,
  findSpbBindingByTokenHash,
  findSpbBindingPendingOrPromoted,
  finalizeSpbMintReservation,
  getEntitlement,
  insertSpbMintAudit,
  reserveSpbMint,
} from './db.js';
import { emitSecurityEvent } from './hub.js';
import { PORTAL_ORIGIN } from '../../i18n/account.mjs';
import { json } from './index.js';
import { mintScopedCredential, scopeConfigFor } from './r2-credential.js';
import { isSpbEntitledToServe, SPB_HOSTED_SERVICE } from './spb-entitlement.js';

export async function handleBackupCredentials(req, env, ctx) {
  try {
    const nowMs = Date.now();
    const nowSeconds = Math.floor(nowMs / 1000);

    if (env.SPB_MINT_ENABLED !== 'true') {
      return refusePreIdentity(env, ctx, 'refused_killswitch', { error: 'mint_disabled' }, 503);
    }

    const auth = req.headers.get('Authorization') || '';
    const match = auth.match(/^Bearer\s+(.+)$/i);
    if (!match) {
      return refusePreIdentity(env, ctx, 'refused_binding', { error: 'invalid_token' }, 401);
    }

    const token = match[1];
    const provisional = isRestoreGrant(token);
    const grant = provisional ? await openRestoreGrant(token, env) : null;
    if (provisional && !grant) return json({ error: 'restore_expired' }, { status: 401 });
    const tokenHash = provisional ? null : await hashWithPepper(token, env);
    let matchedPending = false;
    let binding = provisional
      ? await env.DB.prepare(
        `SELECT b.account_id, b.instance_id, b.token_hash, b.created_at, e.repository_generation
         FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id, instance_id)
         WHERE b.account_id = ? AND b.instance_id = ?`
      ).bind(grant.accountId, grant.instanceId).first()
      : await findSpbBindingByTokenHash(env.DB, tokenHash);
    if (!provisional && !binding) {
      const fallback = await findSpbBindingPendingOrPromoted(env.DB, tokenHash);
      binding = fallback.binding;
      matchedPending = fallback.matchedPending;
    }
    if (provisional && (!binding || binding.created_at !== grant.createdAt || binding.repository_generation !== grant.repositoryGeneration)) {
      return json({ error: 'restore_changed' }, { status: 409 });
    }
    if (!binding) {
      const retired = await findRetiredSpbToken(env.DB, tokenHash);
      if (retired) {
        await alertRefusal(env, ctx, 'refused_superseded', retired.account_id, retired.instance_id);
        return json({ error: 'binding_superseded' }, { status: 401 });
      }
      return refusePreIdentity(env, ctx, 'refused_binding', { error: 'invalid_token' }, 401);
    }

    const accountId = binding.account_id;
    const instanceId = binding.instance_id;
    const prefix = await repositoryPrefix(env.DB, accountId, instanceId, binding.repository_generation);
    const entitlement = await getEntitlement(env.DB, { accountId, service: SPB_HOSTED_SERVICE });
    if (!isSpbEntitledToServe(entitlement, nowSeconds, env)) {
      await audit(env, {
        accountId,
        instanceId,
        prefix,
        scope: null,
        ttl: null,
        outcome: 'refused_entitlement',
        ts: nowMs,
      });
      await alertRefusal(env, ctx, 'refused_entitlement', accountId, instanceId);
      return json({ error: 'needs_subscription' }, { status: 402 });
    }

    const body = await readJson(req);
    const scope = body?.scope;
    if (provisional) {
      if (scope === 'restore-confirm') {
        const result = await promoteRestore(env, token, grant, body, nowMs);
        return json(result.body, { status: result.status, headers: { 'Cache-Control': 'no-store' } });
      }
      if (scope !== 'restore') return json({ error: 'restore_proof_required' }, { status: 403 });
      // A lost promotion response leaves this same attempt able to recover and
      // prove the selected journal again until the grant expires.
      if (binding.token_hash !== grant.previousHash
          && binding.token_hash !== await hashWithPepper(grant.nextToken, env)) {
        return json({ error: 'restore_changed' }, { status: 409 });
      }
    }
    const promoteIfPending = async () => {
      if (!matchedPending) return null;
      const promotion = await promotePendingSpbToken(env.DB, {
        accountId,
        instanceId,
        pendingTokenHash: tokenHash,
        nowMs,
      });
      if (promotion.outcome === 'promoted') {
        binding.token_hash = tokenHash;
        matchedPending = false;
        return null;
      }
      if (promotion.outcome === 'blocked') {
        return { status: 409, body: { error: 'deletion_in_progress' } };
      }
      return { status: 401, body: { error: 'invalid_token' }, refusePreIdentity: true };
    };
    if (!provisional && scope === 'rotate-token') {
      const result = await rotateBackupToken(env, binding, token, body, {
        promotePending: matchedPending ? promoteIfPending : null,
      });
      return finishNoStore(env, ctx, result);
    }
    if (!provisional && scope === 'rotate-confirm') {
      if (matchedPending) {
        const refusal = await promoteIfPending();
        if (refusal) return finishNoStore(env, ctx, refusal);
        return json({ confirmed: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } });
      }
      const result = await confirmBackupToken(env, binding);
      return finishNoStore(env, ctx, result);
    }
    if (!provisional && (scope === 'verifier-state' || scope === 'verifier-set')) {
      const result = await manageBackupVerifier(env, binding, token, body, {
        matchedPending,
        pendingTokenHash: tokenHash,
        promotePending: matchedPending ? promoteIfPending : null,
      });
      return finishNoStore(env, ctx, result);
    }
    const scopeConfig = scopeConfigFor(scope);
    if (!scopeConfig) {
      await audit(env, { accountId, instanceId, prefix, scope: null, ttl: null, outcome: 'refused_scope', ts: nowMs });
      await alertRefusal(env, ctx, 'refused_scope', accountId, instanceId);
      return json({ error: 'invalid_scope' }, { status: 400 });
    }
    if (matchedPending) {
      const refusal = await promoteIfPending();
      if (refusal) return finishNoStore(env, ctx, refusal);
    }
    const reservationId = crypto.randomUUID();
    const reserved = await reserveSpbMint(env.DB, {
      id: reservationId,
      accountId,
      instanceId,
      scope,
      writerHash: binding.token_hash,
      reservedExpiresAt: (nowSeconds + scopeConfig.ttl) * 1000,
      createdAt: nowMs,
    });
    if (!reserved) {
      return json({ error: 'deletion_in_progress' }, { status: 409 });
    }
    const credential = await mintScopedCredential(env, { prefix, scope, nowSeconds });
    if (!credential) {
      await audit(env, {
        accountId,
        instanceId,
        prefix,
        scope: null,
        ttl: null,
        outcome: 'refused_scope',
        ts: nowMs,
      });
      await alertRefusal(env, ctx, 'refused_scope', accountId, instanceId);
      return json({ error: 'invalid_scope' }, { status: 400 });
    }

    const { accessKeyId, secretAccessKey, sessionToken, host, bucket, ttl } = credential;
    const expiresAt = new Date((nowSeconds + ttl) * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z');

    await audit(env, {
      accountId,
      instanceId,
      prefix,
      scope,
      ttl,
      outcome: 'minted',
      ts: nowMs,
    });
    await finalizeSpbMintReservation(env.DB, { id: reservationId });

    return json({
      ...(req.headers.get('X-Solstone-Backup-Proof') === '1' && !provisional ? { recovery_verifier_protocol: 1 } : {}),
      ...(prefix !== prefixFor(accountId, instanceId, binding.repository_generation) ? { reconnected_repository: true } : {}),
      access_key_id: accessKeyId,
      secret_access_key: secretAccessKey,
      session_token: sessionToken,
      endpoint: `https://${host}`,
      bucket,
      prefix,
      expires_at: expiresAt,
    });
  } catch {
    console.error('spb_mint_failed');
    return json({ error: 'internal_error' }, { status: 500 });
  }
}

function finishNoStore(env, ctx, result) {
  if (result.refusePreIdentity) {
    void alertRefusal(env, ctx, 'refused_binding', null, null);
    console.warn(JSON.stringify({ event: 'spb_mint_refused', outcome: 'refused_binding' }));
  }
  return json(result.body, { status: result.status, headers: { 'Cache-Control': 'no-store' } });
}

function refusePreIdentity(env, ctx, outcome, body, status) {
  // refused_killswitch is the expected operator state while minting is disabled (dark),
  // not a security anomaly — don't page on it (scanner/health-probe noise). Real probes
  // (refused_binding, a bad bearer token) still alert.
  if (outcome !== 'refused_killswitch') void alertRefusal(env, ctx, outcome, null, null);
  console.warn(JSON.stringify({ event: 'spb_mint_refused', outcome }));
  return json(body, { status });
}

async function alertRefusal(env, ctx, outcome, accountId, instanceId) {
  emitSecurityEvent(env, ctx, {
    type: 'spb_mint_refused',
    tier: 'T4',
    outcome,
    identified: accountId != null,
    account_ref: accountId == null ? null : await hashWithPepper(`hub:account:${accountId}`, env),
    instance_ref: instanceId == null ? null : await hashWithPepper(`hub:instance:${instanceId}`, env),
  });
}

function audit(env, row) {
  return insertSpbMintAudit(env.DB, row);
}

async function readJson(req) {
  try {
    return await req.json();
  } catch {
    return null;
  }
}

export async function repositoryPrefix(db, accountId, instanceId, generation=null) {
  const root = await db.prepare(`SELECT prefix FROM spb_reconnected_roots
    WHERE account_id=? AND instance_id=? AND generation=?`).bind(accountId,instanceId,generation ?? '').first();
  return root?.prefix ?? prefixFor(accountId,instanceId,generation);
}

// What the journal of a paid backup is told when it collects its answer.
export async function spbAnswer(env, { accountId, instance, token, repositoryGeneration }) {
  return {
    broker_endpoint: PORTAL_ORIGIN,
    account_id: accountId,
    instance_id: instance,
    bucket: env.R2_BUCKET,
    prefix: await repositoryPrefix(env.DB, accountId, instance, repositoryGeneration),
    broker_token: token,
    status: 'approved',
  };
}

export function prefixFor(accountId, instanceId, repositoryGeneration = null) {
  // A retired credential and a delayed purge must never reach a later backup.
  if (repositoryGeneration) return `users/${accountId}/repositories/${repositoryGeneration}/`;
  return `users/${accountId}/${instanceId}/`;
}
