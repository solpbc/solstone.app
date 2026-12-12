import { json } from './index.js';
import { submitPdsReview } from './support.js';
import { callSupport } from './support-wire.js';
import { SUPPORT_ID_REGEX } from './support-constants.js';
import { hashKey, sha256Base64Url } from './crypto.js';
import { parseHomeReachCaPubkey, readHomeReachAssertion } from './reach.js';
import { bumpRateBucket, findUniqueSmeBindingAccount, getActiveDeletionForAccount, getEntitlement, getMcpBridgeBinding } from './db.js';
import { SME_HOSTED_SERVICE, isSmeEntitledToServe } from './sme-entitlement.js';
import { allocateMcpBridgeLabel, pdsBindingId } from './mcp-bridge.js';
import { listZoneRecords, labelRecordsMatch, applyLabelBatch, countZoneRecords, listLabelRecords, readDnsRecordCeiling, solstoneMeDnsReady } from './solstone-me-dns.js';
import { classify, handlePolicy } from './pds-policy.js';
import { checkTxt, readPlc, preferredHandle, verifiesControl, PLC_DID } from './pds-proof.js';

const fail = (error, status = 409) => json({ error }, { status });
const suffix = '.solstone.me';
const marker = 'solstone-pds-v1';

export async function handlePdsAction(req, env) {
  const body = await req.json().catch(() => null);
  if (typeof body?.payload !== 'string' || body.payload.length > 8192 ||
      typeof body.ca_pubkey !== 'string' || typeof body.assertion !== 'string') return fail('invalid_input', 400);
  const ca = await parseHomeReachCaPubkey(body.ca_pubkey);
  const claims = ca && await readHomeReachAssertion(body.assertion, ca.key, ca.spkiBytes, body.instance_id, 'pds.identity');
  if (!claims || claims.exp - claims.iat > 300 ||
      claims.jti !== await sha256Base64Url(body.payload)) return fail('invalid_token', 401);
  let input;
  try { input = JSON.parse(body.payload); } catch { return fail('invalid_input', 400); }
  if (typeof input?.action !== 'string') return fail('invalid_input', 400);
  try {
    const instanceId = body.instance_id;
    const account = await findUniqueSmeBindingAccount(env.DB, instanceId);
    if (!account) return fail('invalid_token', 401);
    const { accountId } = account;
    if (await getActiveDeletionForAccount(env.DB, accountId)) return fail('deletion_in_progress');
    const owner = { accountId, instanceId };
    const storage = { accountId, instanceId: pdsBindingId(instanceId) };
    const binding = await getMcpBridgeBinding(env.DB, storage);
    if (input.action === 'status') {
      const { results } = await env.DB.prepare('SELECT label, attempt, state, expires_at, ticket, did, write_pending, write_until FROM pds_handles WHERE account_id=? AND instance_id=? AND (expires_at IS NULL OR expires_at>?)')
        .bind(accountId, instanceId, Date.now()).all();
      // A parked name survives a domain switch. Do not report cleanup
      // complete on an unknown provider result or a writer still in flight.
      for (const row of results) {
        if (row.state === 'parked') {
          row.cleanup_pending = true;
          if (!row.write_pending && !(row.write_until > Date.now()) && solstoneMeDnsReady(env)) {
            const records = await listLabelRecords(env, '_atproto.' + row.label + suffix);
            row.cleanup_pending = !records.ok || records.records.some(r => r.type === 'TXT' &&
              (r.comment === marker || r.content === '"did=' + row.did + '"'));
          }
        }
        delete row.write_pending;
        delete row.write_until;
      }
      return json({ hostname: binding ? binding.label + suffix : null, handles: results });
    }
    if (input.action === 'withdraw') {
      if (input.confirm !== true || typeof input.attempt !== 'string') return fail('confirmation_required');
      const [pending,issued] = await env.DB.batch([
        env.DB.prepare('DELETE FROM pds_handles WHERE account_id=? AND instance_id=? AND attempt=? AND did IS NULL RETURNING label')
          .bind(accountId,instanceId,input.attempt),
        env.DB.prepare(`UPDATE pds_handles SET state='retiring' WHERE account_id=? AND instance_id=?
          AND attempt=? AND did IS NOT NULL RETURNING label`).bind(accountId,instanceId,input.attempt),
      ]);
      if (pending.results.length) return json({state:'withdrawn'});
      if (!issued.results.length) return fail('attempt_expired');
      const removed = await cleanRetiredLabel(env, issued.results[0].label);
      return json({ state: removed ? 'withdrawn' : 'cleanup_pending' });
    }
    const entitlement = await getEntitlement(env.DB, { accountId, service: SME_HOSTED_SERVICE });
    if (!isSmeEntitledToServe(entitlement, Math.floor(Date.now() / 1000), env)) return fail('needs_subscription', 402);
    if (input.action === 'address') {
      const label = binding?.label ?? await allocateMcpBridgeLabel(env.DB, { ...storage, nowMs: Date.now() });
      return json({ hostname: label + suffix });
    }
    if (!binding) return fail('address_required');
    if (input.action === 'ready') {
      const hostname = binding.label + suffix;
      if (!binding.dns_verification_state || !binding.acme_account_uri ||
          binding.acme_account_uri !== binding.dns_verified_uri || !solstoneMeDnsReady(env)) return fail('endpoint_pending');
      const read = await listLabelRecords(env,hostname);
      if (!read.ok || !labelRecordsMatch(read.records, { hostname, accountUri:binding.acme_account_uri,
        addresses:JSON.parse(binding.dns_verified_addresses) })) return fail('endpoint_pending');
      return json({ hostname });
    }
    if (['availability','review','reserve'].includes(input.action)) return await claim(env, owner, input);
    if (['publish','verify','park','restore'].includes(input.action)) {
      return await publish(env, owner, binding.label + suffix, input);
    }
    return fail('invalid_input', 400);
  } catch {
    return fail('service_unavailable', 503);
  }
}

const MINUTE = 60_000;
const DAY = 1440 * MINUTE;
const openAccount = "NOT EXISTS (SELECT 1 FROM account_deletions d WHERE d.account_id=pds_handles.account_id AND d.phase IN ('requested','frozen','purging'))";
const available = `NOT EXISTS (SELECT 1 FROM mcp_bridge_hostname_ledger WHERE label=?1)
 AND NOT EXISTS (SELECT 1 FROM pds_handle_ledger WHERE label=?1)
 AND NOT EXISTS (SELECT 1 FROM pds_handles WHERE label=?1 AND (expires_at IS NULL OR expires_at>?2))`;
const collision = 'EXISTS (SELECT 1 FROM pds_handles WHERE skeleton=?3 AND (expires_at IS NULL OR expires_at>?2))';

async function limited(env, accountId, scope, limit, window = DAY) {
  const key = await hashKey(scope, accountId, env);
  return await bumpRateBucket(env.DB, key, window, Date.now()) > limit;
}

async function claim(env, { accountId, instanceId }, input) {
  if (await limited(env, accountId, 'pds_lookup', 60, MINUTE)) return fail('rate_limited', 429);
  const policy = handlePolicy(env, input.label);
  if (policy.error) return fail(policy.error);
  const { label, skeleton, display, version } = policy;
  const db = env.DB;
  const now = Date.now();
  const review = input.action === 'review';
  const capacity = env.PDS_REVIEWS_ENABLED === 'true' && !!env.SUPPORT_WORKER && !!env.SERVICES_AUTH_TOKEN;
  const check = async () => {
    const result = await db.prepare(`SELECT ${available} AS free, ${collision} AS similar`)
      .bind(label, now, skeleton).first();
    if (!result.free) return fail('taken');
    const needsReview = result.similar || policy.state === 'review';
    return json({ state: needsReview ? (capacity ? 'review' : 'review_unavailable') : 'eligible', label, display, version });
  };
  if (input.action === 'availability') return check();
  if (input.confirm !== true) return fail('confirmation_required');
  if (review && (!capacity || typeof input.explanation !== 'string' || !input.explanation.trim() ||
      input.explanation.length > 1800)) return fail(capacity ? 'explanation_required' : 'review_unavailable');
  if (await limited(env, accountId, review ? 'pds_review' : 'pds_claim', review ? 6 : 24)) return fail('rate_limited', 429);
  // The insert rechecks the entire zone, including visual collisions created since lookup.
  const [, , read] = await db.batch([
    db.prepare('DELETE FROM pds_handles WHERE expires_at <= ?').bind(now),
    db.prepare(`INSERT OR IGNORE INTO pds_handles(label,account_id,instance_id,attempt,policy_version,skeleton,state,expires_at)
      SELECT ?1,?4,?5,?6,?7,?3,?8,?9 WHERE ${available} AND (${collision} OR ?10)=?11
      AND NOT EXISTS (SELECT 1 FROM account_deletions WHERE account_id=?4 AND phase IN ('requested','frozen','purging'))`)
      .bind(label, now, skeleton, accountId, instanceId, crypto.randomUUID(), version, review ? 'submitting' : 'pending',
        now + 15 * MINUTE, Number(policy.state === 'review'), Number(review)),
    db.prepare(`SELECT label, attempt, state, expires_at, ticket FROM pds_handles WHERE account_id=? AND instance_id=?
      AND label=? AND state NOT IN ('active','parked','retiring')`).bind(accountId, instanceId, label),
  ]);
  const row = read.results[0];
  if (!row) {
    const hasHold = await db.prepare("SELECT 1 FROM pds_handles WHERE account_id=? AND state NOT IN ('active','parked','retiring')").bind(accountId).first();
    if (hasHold) return fail('attempt_in_progress');
    const result = await (await check()).json();
    return fail(result.error || (result.state === 'eligible' ? 'review_not_required' : result.state));
  }
  if (row.state !== 'submitting' || !review) return json(row);
  const ticket = await submitPdsReview(env, accountId, row, input.explanation);
  if (!ticket) return fail('review_unconfirmed', 503);
  const accepted = await db.prepare(`UPDATE pds_handles SET state='review',ticket=?,expires_at=expires_at+?
    WHERE attempt=? AND state='submitting' AND expires_at>? AND ${openAccount}
    RETURNING label,attempt,state,expires_at,ticket`).bind(ticket, 2 * DAY - 15 * MINUTE, row.attempt, Date.now()).first();
  return accepted ? json(accepted) : fail('attempt_changed');
}

// Called only after Access authentication in handleAdmin. Ticket state and
// owner replies cannot authorize publication or reverse a withdrawal.
export async function decidePdsReview(req, env) {
  if (req.method !== 'POST' || req.headers.has('origin') ||
      req.headers.get('content-type') !== 'application/json') return fail('invalid_request', 400);
  const body = await req.json().catch(() => null);
  if (typeof body?.attempt !== 'string' || typeof body.ticket !== 'string' || !body.ticket ||
      !['approve','deny','withdraw'].includes(body.decision)) return fail('invalid_request', 400);
  if (body.decision === 'withdraw') {
    if (!PLC_DID.test(body.did) || typeof body.label !== 'string') return fail('invalid_request', 400);
    const holder = await env.DB.prepare('SELECT account_id FROM pds_handles WHERE attempt=? AND did=? AND label=?')
      .bind(body.attempt,body.did,body.label).first();
    if (!holder || !SUPPORT_ID_REGEX.test(body.ticket)) return fail('attempt_changed');
    // Require a notice in the holder's own support case. A complaint from
    // another account cannot itself withdraw a public assignment.
    const notice = await callSupport(env, {method:'GET', ownerId:holder.account_id,
      path:'/api/services/tickets/' + encodeURIComponent(body.ticket)});
    if (notice.classification !== 'success' || notice.data?.request?.id !== body.ticket ||
        !notice.data.messages.some(m => m.author_kind === 'operator' &&
          m.content.split('\n').includes('@' + body.label + suffix + ' ' + body.did + ' ' + body.attempt))) return fail('notice_required');
    const row = await env.DB.prepare(`UPDATE pds_handles SET state='retiring' WHERE attempt=? AND did=? AND label=?
      AND ${openAccount} RETURNING label`).bind(body.attempt,body.did,body.label).first();
    if (!row) return fail('attempt_changed');
    return json({ state: await cleanRetiredLabel(env, row.label) ? 'withdrawn' : 'cleanup_pending' });
  }
  if (body.decision === 'deny') {
    const pending = await env.DB.prepare(`SELECT account_id,label FROM pds_handles
      WHERE attempt=? AND ticket=? AND state='review' AND expires_at>? AND ${openAccount}`)
      .bind(body.attempt,body.ticket,Date.now()).first();
    if (!pending || !SUPPORT_ID_REGEX.test(body.ticket)) return fail('attempt_changed');
    const reply = await callSupport(env, {method:'GET',ownerId:pending.account_id,
      path:'/api/services/tickets/' + encodeURIComponent(body.ticket)});
    if (reply.classification !== 'success' || reply.data?.request?.id !== body.ticket ||
        !reply.data.messages.some(m => m.author_kind === 'operator' &&
          m.content.split('\n').includes('@' + pending.label + suffix + ' ' + body.attempt))) return fail('notice_required');
  }
  const update = body.decision === 'approve' ? "UPDATE pds_handles SET state='approved',attempt=?" : 'DELETE FROM pds_handles';
  const args = body.decision === 'approve' ? [crypto.randomUUID()] : [];
  const row = await env.DB.prepare(`${update} WHERE attempt=? AND ticket=? AND state='review' AND expires_at>? AND ${openAccount} RETURNING label`)
    .bind(...args,body.attempt,body.ticket,Date.now()).first();
  return row ? json({ decision: body.decision }) : fail('attempt_changed');
}


async function confirmsDefault(response, did) {
  if (response.status !== 200 || !response.body) {
    await response.body?.cancel();
    return false;
  }
  const reader = response.body.getReader();
  const bytes = new Uint8Array(512);
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) return new TextDecoder().decode(bytes.subarray(0, size)).trim() === did;
      if (value.byteLength > bytes.byteLength - size) {
        await reader.cancel();
        return false;
      }
      bytes.set(value, size);
      size += value.byteLength;
    }
  } finally {
    reader.releaseLock();
  }
}

async function publish(env, owner, hostname, input) {
  const { accountId, instanceId } = owner;
  const { did, attempt, proof, action } = input;
  if (typeof attempt !== 'string' || typeof did !== 'string' || !PLC_DID.test(did) ||
      typeof proof !== 'string' || input.confirm !== true) return fail('invalid_input', 400);
  const db = env.DB;
  const row = await db.prepare('SELECT * FROM pds_handles WHERE account_id=? AND instance_id=? AND attempt=?')
    .bind(accountId, instanceId, attempt).first();
  if (!row || (row.expires_at !== null && row.expires_at <= Date.now())) return fail('attempt_expired');
  if (row.state === 'retiring') return fail('attempt_expired');
  if (row.did && row.did !== did) return fail('identity_conflict');
  if (['review','submitting'].includes(row.state)) return fail('review_required');
  if (row.state === 'parked' && action !== 'restore') return fail('restore_required');
  if (action === 'restore' && !['parked','publishing'].includes(row.state)) return fail('attempt_changed');
  if (action === 'verify' && !['active','publishing'].includes(row.state)) return fail('publication_required');
  const { label } = row;
  const handle = label + suffix;
  const doc = await readPlc(did);
  const controlled = document => verifiesControl(document, did, hostname, attempt, proof, Math.floor(Date.now()/1000));
  if (!controlled(doc)) return fail('invalid_proof', 403);
  if (action === 'park') {
    const custom = preferredHandle(doc);
    if (row.state !== 'active' || !custom || custom !== input.handle) return fail('domain_required');
    if (custom === hostname) {
      // Only the address allocated to this authenticated PDS can use HTTPS.
      const response = await fetch('https://' + hostname + '/.well-known/atproto-did', {
        redirect:'error', signal:AbortSignal.timeout(5000),
      });
      if (!await confirmsDefault(response, did)) return fail('dns_pending');
    } else {
      if (classify(custom,true).domain !== custom) return fail('domain_required');
      const problem = await checkTxt(custom, did);
      if (problem) return fail(problem);
    }
    const current = await readPlc(did);
    if (!controlled(current) || preferredHandle(current) !== custom) return fail('domain_required');
    const next=crypto.randomUUID();
    const [parked, interrupted] = await db.batch([
      db.prepare(`UPDATE pds_handles SET state='parked',attempt=?
        WHERE attempt=? AND state='active' AND (write_until IS NULL OR write_until<=?) AND ${openAccount}`)
        .bind(next,attempt,Date.now()),
      db.prepare(`UPDATE pds_handles SET state='retiring' WHERE did=? AND state='publishing'
        AND EXISTS (SELECT 1 FROM pds_handles WHERE attempt=? AND state='parked') RETURNING label`).bind(did,next),
    ]);
    if (!parked.meta.changes) return fail('attempt_changed');
    const removed = await cleanRetiredLabel(env,label);
    const rename = interrupted.results[0];
    const cancelled = !rename || await cleanRetiredLabel(env,rename.label);
    return json({ state:'parked', attempt:next, cleanup_pending: !removed || !cancelled });
  }
  if (['pending','approved'].includes(row.state)) {
    const policy = handlePolicy(env,label);
    if (policy.version !== row.policy_version ||
        (policy.state === 'review' && row.state !== 'approved')) return fail('policy_declined');
  }
  const error = await ensureTxt(env, row, did, controlled, doc);
  if (error) return fail(error);
  const publicError = await checkTxt(handle, did);
  if (publicError) return fail(publicError);
  const current = await readPlc(did);
  if (!verifiesControl(current, did, hostname, attempt, proof, Math.floor(Date.now()/1000))) return fail('invalid_proof', 403);
  if (!await db.prepare("SELECT 1 FROM pds_handles WHERE attempt=? AND did=? AND state IN ('active','publishing')").bind(attempt,did).first()) return fail('attempt_changed');
  if (preferredHandle(current) !== handle) return json({ state: 'update_required', handle });
  const [old, active] = await db.batch([
    db.prepare(`UPDATE pds_handles SET state='retiring' WHERE account_id=? AND instance_id=? AND state IN ('active','parked') AND attempt!=?
      AND ${openAccount} AND EXISTS (SELECT 1 FROM pds_handles WHERE attempt=? AND state='publishing' AND did=?) RETURNING label`)
      .bind(accountId, instanceId, attempt, attempt, did),
    db.prepare(`UPDATE pds_handles SET state='active' WHERE attempt=? AND did=? AND state IN ('active','publishing') AND ${openAccount}`).bind(attempt, did),
  ]);
  if (!active.meta.changes) return fail('attempt_changed');
  const previous = old.results[0];
  const cleanupPending = previous ? !(await cleanRetiredLabel(env, previous.label)) : false;
  return json({ state: 'verified', handle, cleanup_pending: cleanupPending });
}

async function lockDns(db,label,state,attempt) {
  const now=Date.now();
  return db.prepare(`UPDATE pds_handles SET write_until=? WHERE label=? AND state=? AND attempt=?
    AND (write_until IS NULL OR write_until<=?) AND ${openAccount} RETURNING write_until,write_pending`)
    .bind(now+45_000,label,state,attempt,now).first();
}

async function unlockDns(db,label,until) {
  await db.prepare(`UPDATE pds_handles SET write_until=CASE WHEN state='retiring' THEN ? ELSE NULL END
    WHERE label=? AND write_until=?`).bind(Date.now(),label,until).run();
}

// A lost request and a delayed commit are indistinguishable on the first
// empty read. Keep the obligation through a full quiet window, then require
// an independent complete inventory as well as an exact provider lookup.
// A later orphan is still covered by the permanent non-reuse reservation.
async function settledAbsent(env,name,pending,now) {
  if (!pending) return true;
  if (now < pending+15*MINUTE) return false;
  const zone=await listZoneRecords(env);
  return zone.ok && !zone.records.some(record=>record.name===name && record.type==='TXT');
}

async function ensureTxt(env, row, did, controlled, doc) {
  if (!solstoneMeDnsReady(env)) return 'dns_unavailable';
  const {label,attempt,account_id:accountId,instance_id:instanceId}=row;
  const db=env.DB;
  const name = '_atproto.' + label + suffix;
  const content = '"did=' + did + '"';
  const lease=await lockDns(db,label,row.state,attempt);
  if (!lease) return 'dns_pending';
  const until=lease.write_until;
  try {
    if (row.state==='parked' && !await removeTxt(env,label,did,lease.write_pending)) return 'cleanup_pending';
    let list=await listLabelRecords(env,name);
    if (!list.ok) return 'dns_unavailable';
    if (!list.records.length) {
      // An expired Worker lease is not a negative receipt from the provider.
      // A write with no known result must be reconciled, never blindly repeated.
      if (!await settledAbsent(env,name,lease.write_pending,Date.now())) return 'dns_pending';
      const count=await countZoneRecords(env);
      if (!count.ok || count.totalCount+1>readDnsRecordCeiling(env)) return 'dns_capacity';
      const now=Date.now();
      if (now+11_000>=until || !controlled(doc)) return 'attempt_changed';
      // Preserve an expiring hold on preflight failures. Make the name
      // permanent in the last transaction before a possible public write.
      const [change] = await db.batch([
        db.prepare(`UPDATE OR IGNORE pds_handles SET state='publishing', expires_at=NULL, did=?,write_pending=?
          WHERE attempt=? AND state=? AND write_until=? AND (expires_at IS NULL OR expires_at>?) AND ${openAccount}
          AND NOT EXISTS (SELECT 1 FROM pds_handles h WHERE h.did=? AND (h.account_id!=? OR h.instance_id!=?))
          AND NOT EXISTS (SELECT 1 FROM pds_handles h WHERE h.account_id=? AND h.instance_id=? AND h.did!=?)
          AND (state!='pending' OR NOT EXISTS (SELECT 1 FROM pds_handles h WHERE h.skeleton=pds_handles.skeleton
            AND h.rowid<pds_handles.rowid AND (h.expires_at IS NULL OR h.expires_at>?)))`)
          .bind(did, now, attempt, row.state, until, now, did,accountId,instanceId,accountId,instanceId,did,now),
        db.prepare(`INSERT OR IGNORE INTO pds_handle_ledger(label)
          SELECT label FROM pds_handles WHERE attempt=? AND did=? AND state='publishing' AND write_pending>0`).bind(attempt, did),
      ]);
      if (!change.meta.changes) return 'attempt_changed';
      const post=await applyLabelBatch(env,{ posts:[{name,type:'TXT',content,ttl:60,comment:marker}] },true);
      if (post.reason==='rejected') {
        await db.prepare('UPDATE pds_handles SET write_pending=0 WHERE attempt=? AND write_until=?')
          .bind(attempt,until).run();
        return 'dns_unavailable';
      }
      list=await listLabelRecords(env,name);
      if (!list.ok || !list.records.length) return 'dns_pending';
    } else if (!['publishing','active'].includes(row.state)) return 'dns_conflict';
    const [record] = list.records;
    if (list.records.length !== 1 || record.name !== name || record.type !== 'TXT' ||
        record.comment !== marker || record.content !== content) return 'dns_conflict';
    const confirmed=await db.prepare(`UPDATE pds_handles SET write_pending=0 WHERE attempt=? AND write_until=?
      AND state IN ('active','publishing') AND ${openAccount} RETURNING label`).bind(attempt,until).first();
    return confirmed ? null : 'attempt_changed';
  } finally {
    await unlockDns(db,label,until);
  }
}

async function cleanRetiredLabel(env, label) {
  const row = await env.DB.prepare("SELECT state,did,attempt FROM pds_handles WHERE label=? AND state IN ('parked','retiring')")
    .bind(label).first();
  if (!row || !solstoneMeDnsReady(env)) return false;
  const lease=await lockDns(env.DB,label,row.state,row.attempt);
  if (!lease) return false;
  try {
    if (!await removeTxt(env,label,row.did,lease.write_pending)) return false;
    if (row.state === 'retiring') await env.DB.prepare("DELETE FROM pds_handles WHERE label=? AND state='retiring' AND write_until=?")
      .bind(label,lease.write_until).run();
    return true;
  } finally {
    await unlockDns(env.DB,label,lease.write_until);
  }
}

async function removeTxt(env,label,did,uncertain,now=Date.now()) {
  const name = '_atproto.' + label + suffix;
  const before = await listLabelRecords(env, name);
  if (!before.ok) return false;
  const ours = r => r.name === name && r.type === 'TXT' && r.comment === marker && r.content === '"did=' + did + '"';
  const deletes = before.records.filter(ours).map(r => ({ id:r.id }));
  if (uncertain) {
    if (!deletes.length && !await settledAbsent(env,name,uncertain,now)) return false;
    await env.DB.prepare('UPDATE pds_handles SET write_pending=0 WHERE label=? AND did=?').bind(label,did).run();
  }
  if (deletes.length) await applyLabelBatch(env,{ deletes });
  const after = deletes.length ? await listLabelRecords(env,name) : before;
  return after.ok && !after.records.some(r => r.type === 'TXT' &&
    (r.comment === marker || r.content === '"did=' + did + '"'));
}

export async function sweepRetiredHandles(env, records) {
  await env.DB.prepare('DELETE FROM pds_handles WHERE expires_at <= ?').bind(Date.now()).run();
  const pending = await env.DB.prepare(`SELECT label FROM pds_handles WHERE state='retiring'
    AND ${openAccount} AND (write_until IS NULL OR write_until<=?) ORDER BY write_until,rowid LIMIT 8`).bind(Date.now()).all();
  let complete = true;
  for (const row of pending.results) if (!await cleanRetiredLabel(env,row.label)) complete = false;
  const deletes = [];
  for (const record of records) {
    if (record.type !== 'TXT' || record.comment !== marker) continue;
    const label = /^_atproto\.([a-z0-9-]{1,63})\.solstone\.me$/.exec(record.name)?.[1];
    if (!label || pending.results.some(row => row.label === label)) continue;
    const retired = await env.DB.prepare(`SELECT 1 FROM pds_handle_ledger WHERE label=?
      AND NOT EXISTS (SELECT 1 FROM pds_handles WHERE label=?)`).bind(label, label).first();
    if (retired) deletes.push({ id: record.id });
    else if (await env.DB.prepare("SELECT 1 FROM pds_handles WHERE label=? AND state='parked'").bind(label).first()) {
      if (!await cleanRetiredLabel(env,label)) complete=false;
    }
  }
  return (!deletes.length || (await applyLabelBatch(env, { deletes })).ok) && complete;
}

// The purging phase is irreversible. New TXT leases check this same row.
// Finish independently of the other deletion services, even on their retries.
export async function purgePdsHandles(env, deletion, now) {
  const rows = await env.DB.prepare(`SELECT label,did,write_until,write_pending FROM pds_handles
    WHERE account_id=? AND did IS NOT NULL AND EXISTS
    (SELECT 1 FROM account_deletions WHERE operation_id=? AND phase='purging' AND account_id=?)`)
    .bind(deletion.account_id, deletion.operation_id, deletion.account_id).all();
  if (!rows.results.length) return true;
  if (!solstoneMeDnsReady(env)) return false;
  let done = true;
  for (const { label, did, write_until, write_pending } of rows.results) {
    if (write_until > now) { done = false; continue; }
    if (!await removeTxt(env,label,did,write_pending,now)) { done = false; continue; }
    await env.DB.prepare('DELETE FROM pds_handles WHERE account_id=? AND label=? AND did=?')
      .bind(deletion.account_id,label,did).run();
  }
  return done;
}
