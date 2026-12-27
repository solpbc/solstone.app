import { entitledToServeSql, paymentGraceSeconds } from './service-access.js';
import { accountIsOpen, writeDeadline } from './db.js';
import { hashWithPepper } from './crypto.js';
import { emitSecurityEvent } from './hub.js';
import { mintScopedCredential } from './r2-credential.js';
import {
  abortMultipartUpload,
  deleteObjects,
  listMultipartUploads,
  listObjectsV2,
} from './s3.js';
import { repositoryPrefix } from './spb-broker.js';

export const LAPSE_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;
const DELETE_BATCH_SIZE = 1000;

export async function runSpbLapseSweep(env, ctx, nowMs = Date.now()) {
  if (env.SPB_SWEEP_ENABLED !== 'true') {
    // The 30-day deletion promise (ToS § 4) keeps running whether or not this cron does —
    // a silent early return here is indistinguishable from a clean run to everything downstream.
    console.warn(JSON.stringify({ event: 'spb_lapse_sweep_skipped', reason: 'disabled', ts: Date.now() }));
    emitSecurityEvent(env, ctx, { type: 'spb_lapse_sweep_skipped', tier: 'T4', reason: 'disabled' });
    return;
  }

  // Claim against the live lapse clock. Reconnection or account closure that
  // won the transaction makes the selected repository ineligible for this sweep.
  await env.DB.prepare(`INSERT INTO spb_erasures
    (id, account_id, instance_id, binding_created_at, repository_generation, method, accepted_at, safe_after)
    SELECT lower(hex(randomblob(16))), b.account_id,b.instance_id,b.created_at,e.repository_generation,
      'lapse',?1,${writeDeadline} FROM spb_bindings b
    LEFT JOIN spb_enrollments e USING(account_id,instance_id)
    WHERE b.lapsed_at <= ?2 AND ${accountIsOpen}
      AND NOT EXISTS (SELECT 1 FROM entitlements t WHERE t.account_id=b.account_id
        AND t.service='spb_hosted' AND ${entitledToServeSql('?3', '?4')})
      AND NOT EXISTS (SELECT 1 FROM service_handoffs w WHERE w.account_id=b.account_id
        AND w.service='spb' AND w.consumed_at IS NULL AND w.expires_at > ?1)
    ORDER BY b.lapsed_at, b.rowid ON CONFLICT DO NOTHING`).bind(nowMs, nowMs - LAPSE_RETENTION_MS, paymentGraceSeconds(env.RELAY_GRACE_DAYS), Math.floor(nowMs/1000)).run();
  await env.DB.prepare('DELETE FROM spb_erase_challenges WHERE expires_at <= ?').bind(nowMs).run();
  return runSpbEraseJobs(env, ctx, nowMs, { reportLapse:true });
}

export async function runSpbEraseJobs(env,ctx,nowMs=Date.now(),{receipt,reportLapse=false}={}) {
  if (env.SPB_SWEEP_ENABLED !== 'true') return;
  const startMs = Date.now();
  const {results: bindings} = await env.DB.prepare(`SELECT * FROM spb_erasures
    WHERE verified_at IS NULL AND coalesce(lease_until,0) <= ?
      AND (? IS NULL OR id=?) ORDER BY accepted_at, rowid`).bind(nowMs,receipt??null,receipt??null).all();
  let bindingsSwept = 0;
  let bindingsFailed = 0;
  let objectsDeleted = 0;
  let multipartAborted = 0;

  for (let i = 0; i < bindings.length; i++) {
    const binding = bindings[i];
    const accountId = binding.account_id;
    const instanceId = binding.instance_id;
    const lease = crypto.randomUUID();
    try {
      const claimed = await env.DB.prepare(`UPDATE spb_erasures SET lease_id=?, lease_until=?
        WHERE id=? AND verified_at IS NULL AND coalesce(lease_until,0)<=?`)
        .bind(lease, nowMs + 10 * 60 * 1000, binding.id, nowMs).run();
      if (!claimed.meta.changes) continue;
      const prefix = await repositoryPrefix(env.DB, accountId, instanceId, binding.repository_generation);
      const cred = await mintScopedCredential(env, {
        prefix,
        scope: 'maintenance',
        nowSeconds: Math.floor(nowMs / 1000),
      });
      if (!cred) throw namedError('SpbSweepCredentialError', 'maintenance credential mint failed');

      const bindingObjectsDeleted = await drainObjects(env, cred, prefix, nowMs);
      const bindingMultipartAborted = await drainMultipartUploads(env, cred, prefix, nowMs);

      if (nowMs < binding.safe_after) {
        // Existing writers may still finish in-flight uploads. Repeat the
        // complete drain once their last credential has expired.
        await env.DB.prepare(`UPDATE spb_erasures SET lease_id=NULL,lease_until=?,
          objects_deleted=objects_deleted+?, multipart_aborted=multipart_aborted+?
          WHERE id=? AND lease_id=?`).bind(binding.safe_after, bindingObjectsDeleted, bindingMultipartAborted, binding.id, lease).run();
        continue;
      }
      const [objects, uploads] = await Promise.all([
        listObjectsV2(env, cred, { prefix, nowMs }), listMultipartUploads(env, cred, { prefix, nowMs }),
      ]);
      if (objects.isTruncated || objects.keys.length || uploads.isTruncated || uploads.uploads.length) {
        throw namedError('SpbSweepIncomplete', 'repository still contains data');
      }
      const ownsLease = 'EXISTS (SELECT 1 FROM spb_erasures WHERE id=? AND lease_id=? AND verified_at IS NULL)';
      const writes = [
        env.DB.prepare(`INSERT INTO spb_sweep_audit(account_id,instance_id,prefix,objects_deleted,multipart_aborted,ts)
          SELECT ?,?,?,?,?,? WHERE ${ownsLease}`)
          .bind(accountId, instanceId, prefix, binding.objects_deleted + bindingObjectsDeleted, binding.multipart_aborted + bindingMultipartAborted, nowMs, binding.id, lease),
        env.DB.prepare(`INSERT INTO spb_enrollments(account_id,instance_id,first_enrolled_at,repository_generation)
          SELECT ?,?,NULL,? WHERE ${ownsLease}
          ON CONFLICT(account_id,instance_id) DO UPDATE SET repository_generation=excluded.repository_generation`)
          .bind(accountId,instanceId,crypto.randomUUID(),binding.id,lease),
        env.DB.prepare(`DELETE FROM spb_bindings WHERE account_id=? AND instance_id=? AND created_at=?
          AND ${ownsLease}`).bind(accountId,instanceId,binding.binding_created_at,binding.id,lease),
        env.DB.prepare(`UPDATE spb_erasures SET verified_at=?,lease_id=NULL,lease_until=NULL
          WHERE id=? AND lease_id=? AND verified_at IS NULL`).bind(nowMs,binding.id,lease),
      ];
      const completed = await env.DB.batch(writes);
      if (!completed[3].meta.changes) continue;

      bindingsSwept += 1;
      objectsDeleted += bindingObjectsDeleted;
      multipartAborted += bindingMultipartAborted;
    } catch (err) {
      await env.DB.prepare('UPDATE spb_erasures SET lease_id=NULL,lease_until=NULL WHERE id=? AND lease_id=?')
        .bind(binding.id, lease).run();
      bindingsFailed += 1;
      const accountRef = await hashWithPepper(`hub:account:${accountId}`, env);
      const instanceRef = await hashWithPepper(`hub:instance:${instanceId}`, env);
      console.error(JSON.stringify({
        event: 'spb_lapse_sweep_failed',
        binding_index: i,
        account_ref: accountRef,
        instance_ref: instanceRef,
        error_type: err?.name || 'Error',
      }));
    }
  }

  if (!reportLapse && !bindings.length) return;
  const event = reportLapse ? 'spb_lapse_sweep' : 'spb_erase';
  console.warn(JSON.stringify({
    event,
    bindings_swept: bindingsSwept,
    bindings_failed: bindingsFailed,
    objects_deleted: objectsDeleted,
    multipart_aborted: multipartAborted,
    duration_ms: Date.now() - startMs,
    ts: Date.now(),
  }));
  emitSecurityEvent(env, ctx, {
    type: event,
    tier: 'T4',
    bindings_swept: bindingsSwept,
    bindings_failed: bindingsFailed,
    objects_deleted: objectsDeleted,
    multipart_aborted: multipartAborted,
  });
}

export async function drainObjects(env, cred, prefix, nowMs) {
  let totalDeleted = 0;

  for (;;) {
    let continuationToken = null;
    let listedCount = 0;

    do {
      const page = await listObjectsV2(env, cred, { prefix, continuationToken, nowMs });
      if (page.keys.some(key => !key.startsWith(prefix))) throw namedError('SpbSweepPrefixError', 'unexpected object');
      listedCount += page.keys.length;
      for (const batch of chunks(page.keys, DELETE_BATCH_SIZE)) {
        const result = await deleteObjects(env, cred, { keys: batch, nowMs });
        if (result.errors.length > 0) throw namedError('S3DeleteObjectsError', 'delete objects returned errors');
        totalDeleted += result.deleted.length;
      }
      if (page.isTruncated && !page.nextContinuationToken) {
        throw namedError('S3ListObjectsError', 'truncated list missing continuation token');
      }
      continuationToken = page.isTruncated ? page.nextContinuationToken : null;
    } while (continuationToken);

    if (listedCount === 0) return totalDeleted;
  }
}

export async function drainMultipartUploads(env, cred, prefix, nowMs) {
  let totalAborted = 0;

  for (;;) {
    let keyMarker = null;
    let uploadIdMarker = null;
    let listedCount = 0;

    do {
      const page = await listMultipartUploads(env, cred, {
        prefix,
        keyMarker,
        uploadIdMarker,
        nowMs,
      });
      if (page.uploads.some(upload => !upload.key.startsWith(prefix))) throw namedError('SpbSweepPrefixError', 'unexpected upload');
      listedCount += page.uploads.length;
      for (const upload of page.uploads) {
        await abortMultipartUpload(env, cred, { key: upload.key, uploadId: upload.uploadId, nowMs });
        totalAborted += 1;
      }
      if (page.isTruncated && (!page.nextKeyMarker || !page.nextUploadIdMarker)) {
        throw namedError('S3ListMultipartUploadsError', 'truncated multipart list missing markers');
      }
      keyMarker = page.isTruncated ? page.nextKeyMarker : null;
      uploadIdMarker = page.isTruncated ? page.nextUploadIdMarker : null;
    } while (keyMarker && uploadIdMarker);

    if (listedCount === 0) return totalAborted;
  }
}

function chunks(values, size) {
  const out = [];
  for (let i = 0; i < values.length; i += size) out.push(values.slice(i, i + size));
  return out;
}

function namedError(name, message) {
  const error = new Error(message);
  error.name = name;
  return error;
}
