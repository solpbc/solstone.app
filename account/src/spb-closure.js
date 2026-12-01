import { writeDeadline } from './db.js';
import { decryptEmail, encryptEmail } from './crypto.js';
import { repositoryPrefix } from './spb-broker.js';
import { mintScopedCredential } from './r2-credential.js';
import { drainMultipartUploads, drainObjects, LAPSE_RETENTION_MS } from './spb-sweep.js';
import { listMultipartUploads, listObjectsV2 } from './s3.js';

const DAY = 86400000;
export const ACCOUNT_CANCELLATION_WINDOW_MS = 3 * DAY;
const RECOVERY_AFTER_CANCELLATION_MS = LAPSE_RETENTION_MS - ACCOUNT_CANCELLATION_WINDOW_MS;
const PROOF_COOKIE = '__Host-backup-reclaim';
const COOKIE_PATH = '; HttpOnly; Secure; SameSite=Strict; Path=/';
const PROOF_TTL = 10 * 60;

export async function closureBackupSchedule(env, accountId, { signingPasskeyCreatedAt, requestedAt }) {
  const { results } = await env.DB.prepare(`SELECT b.instance_id, e.first_enrolled_at, e.repository_generation,
      (SELECT x.accepted_at FROM spb_erasures x WHERE x.account_id=b.account_id AND x.instance_id=b.instance_id
        AND x.repository_generation IS e.repository_generation AND x.verified_at IS NULL) AS accepted_at,
      b.lapsed_at, EXISTS (SELECT 1 FROM entitlements t WHERE t.account_id=b.account_id AND t.service='spb_hosted'
        AND (t.status='active' OR (t.status='past_due' AND coalesce(t.current_period_end,0)+? >= ?))) AS entitled
    FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id,instance_id)
    WHERE b.account_id=? ORDER BY b.instance_id`)
    .bind(Number(env.RELAY_GRACE_DAYS || 14)*86400, Math.floor(requestedAt/1000), accountId).all();
  return results.map(row => {
    const qualifies = Number.isSafeInteger(signingPasskeyCreatedAt) && Number.isSafeInteger(row.first_enrolled_at)
      && signingPasskeyCreatedAt < row.first_enrolled_at;
    const lapseDue = !row.entitled && row.lapsed_at != null && row.lapsed_at + LAPSE_RETENTION_MS <= requestedAt;
    if (row.accepted_at != null || lapseDue) return { instance_id: row.instance_id, disposition: 'erasing',
      deadline_at: row.accepted_at ?? row.lapsed_at + LAPSE_RETENTION_MS };
    const protectedBackup = !qualifies;
    return { instance_id: row.instance_id, disposition: protectedBackup ? 'protected' : 'ordinary',
      deadline_at: requestedAt + (protectedBackup ? LAPSE_RETENTION_MS : ACCOUNT_CANCELLATION_WINDOW_MS) };
  });
}

// Let an independently due lapse finish even if closure wins the next cron tick.
export function claimClosureLapses(db, accountId, requestedAt, graceDays) {
  return db.prepare(`INSERT INTO spb_erasures
    (id,account_id,instance_id,binding_created_at,repository_generation,method,accepted_at,safe_after)
    SELECT lower(hex(randomblob(16))),b.account_id,b.instance_id,b.created_at,e.repository_generation,
      'lapse',?1,${writeDeadline} FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id,instance_id)
    WHERE b.account_id=?2 AND b.lapsed_at<=?3 AND EXISTS (SELECT 1 FROM account_deletions d
      WHERE d.account_id=b.account_id AND d.phase='requested' AND d.requested_at=?1)
      AND NOT EXISTS (SELECT 1 FROM entitlements t WHERE t.account_id=b.account_id AND t.service='spb_hosted'
        AND (t.status='active' OR (t.status='past_due' AND coalesce(t.current_period_end,0)+?4>=?5)))
    ON CONFLICT DO NOTHING`).bind(requestedAt,accountId,requestedAt-LAPSE_RETENTION_MS,
      Number(graceDays || 14)*86400,Math.floor(requestedAt/1000)).run();
}

// The insert and the freeze share a D1 transaction. A replay or cancellation
// cannot independently recreate a recovery record.
export function freezeBackupHolds(db, { operationId, holds, mailboxHashes }) {
  return db.prepare(`INSERT INTO spb_closure_backups
      (id,operation_id,instance_id,prefix,mailbox_hashes,available_until,original_started_at)
    SELECT lower(hex(randomblob(16))), d.operation_id,
      json_extract(j.value,'$.instance'),json_extract(j.value,'$.prefix'),?,
      json_extract(j.value,'$.until'),json_extract(j.value,'$.started')
    FROM account_deletions d, json_each(?) j WHERE d.operation_id=? AND d.phase='requested'`)
    .bind(JSON.stringify(mailboxHashes), JSON.stringify(holds), operationId);
}

export async function backupHoldFor(db, accountId, row, deadline) {
  return { instance: row.instance_id, prefix: await repositoryPrefix(db, accountId, row.instance_id, row.repository_generation), until: deadline, started: row.original_started_at };
}

export async function reclaimProofCookie(env, mailbox, now) {
  const proof = await encryptEmail(JSON.stringify({ purpose: 'backup-reclaim', mailbox, expires: now + PROOF_TTL*1000 }), env);
  return PROOF_COOKIE + '=' + proof + '; Max-Age=' + PROOF_TTL + COOKIE_PATH;
}

async function verifiedMailbox(req, env, now) {
  const cookie = (req.headers.get('Cookie') || '').split(';').map(s => s.trim()).find(s => s.startsWith(PROOF_COOKIE+'='));
  if (!cookie) return null;
  try {
    const proof = JSON.parse(await decryptEmail(cookie.slice(PROOF_COOKIE.length+1), env));
    if (proof.purpose === 'backup-reclaim' && proof.expires > now && typeof proof.mailbox === 'string') return proof.mailbox;
  } catch { /* Invalid or expired recovery-only sign-in. */ }
  return null;
}

// An account session and a recovered mailbox are distinct proofs. The native
// enable ceremony separately proves possession of this journal's private key.
export async function recoverableRootForEnable(req, env, accountId, instance, now) {
  const mailbox = await verifiedMailbox(req, env, now);
  if (!mailbox) return null;
  const {results} = await env.DB.prepare(`SELECT h.id,h.prefix
    FROM spb_closure_backups h WHERE h.instance_id=? AND h.available_until>? AND h.available_until-?<=?
      AND h.lease_id IS NULL AND EXISTS (SELECT 1 FROM json_each(h.mailbox_hashes) WHERE value=?)
      AND EXISTS (SELECT 1 FROM account_emails WHERE account_id=? AND address_lower_hash=? AND verified_at IS NOT NULL)
      AND NOT EXISTS (SELECT 1 FROM spb_bindings WHERE account_id=? AND instance_id=?) LIMIT 2`)
    .bind(instance,now,RECOVERY_AFTER_CANCELLATION_MS,now,mailbox,accountId,mailbox,accountId,instance).all();
  if (results.length > 1) throw new Error('ambiguous recovery');
  return results.length ? {...results[0], mailbox, graceSeconds: Number(env.RELAY_GRACE_DAYS || 14)*86400} : null;
}

function reply(body, status=200) {
  return Response.json(body, { status, headers: { 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' } });
}

export async function reclaimApi(req, env, now=Date.now()) {
  const list = new URL(req.url).pathname === '/backup/reclaim/options';
  if (req.method !== (list ? 'GET' : 'POST')) return reply({},405);
  if (!list && req.headers.get('Origin') !== new URL(req.url).origin) return reply({},403);
  const mailbox = await verifiedMailbox(req, env, now);
  if (!mailbox) return reply({},401);
  const eligible = `available_until > ?1 AND available_until - ?2 <= ?1 AND lease_id IS NULL AND EXISTS
    (SELECT 1 FROM json_each(mailbox_hashes) WHERE value = ?3)`;
  if (list) {
    const {results} = await env.DB.prepare(`SELECT id, instance_id, available_until
      FROM spb_closure_backups WHERE ${eligible} ORDER BY available_until,instance_id`).bind(now,RECOVERY_AFTER_CANCELLATION_MS,mailbox).all();
    return reply({backups:results});
  }
  if (env.SPB_MINT_ENABLED !== 'true') return reply({},503);
  const body = await req.json().catch(() => null);
  if (typeof body?.id !== 'string') return reply({},400);
  const nowSeconds = Math.floor(now / 1000);
  const hold = await env.DB.prepare(`SELECT prefix,available_until FROM spb_closure_backups
    WHERE id=?4 AND ${eligible}`).bind(now,RECOVERY_AFTER_CANCELLATION_MS,mailbox,body.id).first();
  if (!hold) return reply({},404);
  const prefix = hold.prefix;
  const cred = await mintScopedCredential(env, {
    prefix, scope: 'restore', nowSeconds, expiresBySeconds: Math.floor(hold.available_until/1000),
  });
  if (!cred) return reply({},404);
  return reply({ endpoint:'https://'+cred.host,bucket:cred.bucket,prefix,
    access_key_id:cred.accessKeyId,secret_access_key:cred.secretAccessKey,session_token:cred.sessionToken,
    expires_at:new Date((nowSeconds+cred.ttl)*1000).toISOString() });
}

export async function sweepClosureBackups(env, now=Date.now()) {
  if (env.SPB_SWEEP_ENABLED !== 'true') return;
  const lease = crypto.randomUUID();
  const {results} = await env.DB.prepare(`UPDATE spb_closure_backups SET lease_id=?,retry_at=?
    WHERE id=(SELECT id FROM spb_closure_backups WHERE available_until<=? AND retry_at<=?
      ORDER BY retry_at,available_until,id LIMIT 1) RETURNING id,prefix`)
    .bind(lease,now+10*60000,now,now).all();
  if (!results.length) return;
  const {id,prefix} = results[0];
  const cred = await mintScopedCredential(env,{prefix,scope:'maintenance',nowSeconds:Math.floor(now/1000)});
  await drainObjects(env,cred,prefix,now);
  await drainMultipartUploads(env,cred,prefix,now);
  const [objects,uploads] = await Promise.all([
    listObjectsV2(env,cred,{prefix,nowMs:now}),listMultipartUploads(env,cred,{prefix,nowMs:now}),
  ]);
  if (objects.keys.length || objects.isTruncated || uploads.uploads.length || uploads.isTruncated) return;
  await env.DB.prepare('DELETE FROM spb_closure_backups WHERE id=? AND lease_id=?').bind(id,lease).run();
}
