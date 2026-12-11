import { json } from './index.js';
import { sha256Base64Url } from './crypto.js';
import { parseHomeReachCaPubkey, readHomeReachAssertion } from './reach.js';
import { findUniqueSmeBindingAccount, getActiveDeletionForAccount, getEntitlement, getMcpBridgeBinding } from './db.js';
import { SME_HOSTED_SERVICE, isSmeEntitledToServe } from './sme-entitlement.js';
import { allocateMcpBridgeLabel, pdsBindingId } from './mcp-bridge.js';
import { applyLabelBatch, countZoneRecords, listLabelRecords, readDnsRecordCeiling, solstoneMeDnsReady } from './solstone-me-dns.js';
import { handlePolicy } from './pds-policy.js';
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
      const { results } = await env.DB.prepare('SELECT label, attempt, state, expires_at, did FROM pds_handles WHERE account_id=? AND instance_id=? AND (expires_at IS NULL OR expires_at>?)')
        .bind(accountId, instanceId, Date.now()).all();
      return json({ hostname: binding ? binding.label + suffix : null, handles: results });
    }
    if (input.action === 'withdraw') {
      if (input.confirm !== true || typeof input.attempt !== 'string') return fail('confirmation_required');
      const row = await env.DB.prepare('DELETE FROM pds_handles WHERE account_id=? AND instance_id=? AND attempt=? RETURNING label')
        .bind(accountId, instanceId, input.attempt).first();
      if (!row) return fail('attempt_expired');
      const removed = await cleanRetiredLabel(env, row.label);
      return json({ state: removed ? 'withdrawn' : 'cleanup_pending' });
    }
    const entitlement = await getEntitlement(env.DB, { accountId, service: SME_HOSTED_SERVICE });
    if (!isSmeEntitledToServe(entitlement, Math.floor(Date.now() / 1000), env)) return fail('needs_subscription', 402);
    if (input.action === 'address') {
      const label = binding?.label ?? await allocateMcpBridgeLabel(env.DB, { ...storage, nowMs: Date.now() });
      return json({ hostname: label + suffix });
    }
    if (!binding) return fail('address_required');
    if (input.action === 'reserve') return await reserve(env, owner, input.label);
    if (input.action === 'publish' || input.action === 'verify') {
      return await publish(env, owner, binding.label + suffix, input);
    }
    return fail('invalid_input', 400);
  } catch {
    return fail('service_unavailable', 503);
  }
}

async function reserve(env, { accountId, instanceId }, raw) {
  if (typeof raw !== 'string' || !/^[a-zA-Z0-9-]{1,63}$/.test(raw)) return fail('invalid_name', 400);
  const label = raw.toLowerCase();
  const policy = handlePolicy(env, label);
  if (policy.error) return fail(policy.error);
  const now = Date.now();
  const expires = now + 15 * 60_000;
  const db = env.DB;
  // One transaction on the same database as every random draw. A retry
  // returns the original attempt, never an extension of its deadline.
  const [, , read] = await db.batch([
    db.prepare('DELETE FROM pds_handles WHERE expires_at <= ?').bind(now),
    db.prepare(`INSERT OR IGNORE INTO pds_handles(label,account_id,instance_id,attempt,policy_version,state,expires_at)
      SELECT ?,?,?,?,?,'pending',? WHERE NOT EXISTS (SELECT 1 FROM mcp_bridge_hostname_ledger WHERE label=?)
      AND NOT EXISTS (SELECT 1 FROM pds_handle_ledger WHERE label=?)`)
      .bind(label, accountId, instanceId, crypto.randomUUID(), policy.version, expires, label, label),
    db.prepare('SELECT label, attempt, state, expires_at FROM pds_handles WHERE account_id=? AND instance_id=? AND (label=? OR state!=\'active\') ORDER BY label=? DESC LIMIT 1')
      .bind(accountId, instanceId, label, label),
  ]);
  const row = read.results[0];
  if (!row) return fail('taken');
  return row.label === label ? json(row) : fail('attempt_in_progress');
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
  if (row.did && row.did !== did) return fail('identity_conflict');
  if (action === 'verify' && row.state === 'pending') return fail('publication_required');
  const { label } = row;
  const handle = label + suffix;
  const doc = await readPlc(did);
  if (!verifiesControl(doc, did, hostname, attempt, proof, Math.floor(Date.now()/1000))) return fail('invalid_proof', 403);
  if (row.state === 'pending') {
    if (handlePolicy(env, label).version !== row.policy_version) return fail('policy_declined');
    const now = Date.now();
    const [change] = await db.batch([
      db.prepare(`UPDATE pds_handles SET state='publishing', expires_at=NULL, did=?
        WHERE attempt=? AND state='pending' AND expires_at>? AND NOT EXISTS
        (SELECT 1 FROM pds_handles WHERE account_id=? AND instance_id=? AND state='active' AND did!=?)`)
        .bind(did, attempt, now, accountId, instanceId, did),
      db.prepare(`INSERT OR IGNORE INTO pds_handle_ledger(label,created_at)
        SELECT label,? FROM pds_handles WHERE attempt=? AND did=? AND state='publishing'`).bind(now, attempt, did),
    ]);
    if (!change.meta.changes) return fail('attempt_changed');
  }
  const error = await ensureTxt(env, label, did, attempt);
  if (error) return fail(error);
  const publicError = await checkTxt(handle, did);
  if (publicError) return fail(publicError);
  if (preferredHandle(doc) !== handle) return json({ state: 'update_required', handle });
  const [old, active] = await db.batch([
    db.prepare(`DELETE FROM pds_handles WHERE account_id=? AND instance_id=? AND state='active' AND attempt!=?
      AND EXISTS (SELECT 1 FROM pds_handles WHERE attempt=? AND state='publishing' AND did=?) RETURNING label`)
      .bind(accountId, instanceId, attempt, attempt, did),
    db.prepare("UPDATE pds_handles SET state='active' WHERE attempt=? AND did=?").bind(attempt, did),
  ]);
  if (!active.meta.changes) return fail('attempt_changed');
  const previous = old.results[0];
  const cleanupPending = previous ? !(await cleanRetiredLabel(env, previous.label)) : false;
  return json({ state: 'verified', handle, cleanup_pending: cleanupPending });
}

async function ensureTxt(env, label, did, attempt) {
  if (!solstoneMeDnsReady(env)) return 'dns_unavailable';
  const name = '_atproto.' + label + suffix;
  const content = '"did=' + did + '"';
  let list = await listLabelRecords(env, name);
  if (!list.ok) return 'dns_unavailable';
  if (!list.records.length) {
    const count = await countZoneRecords(env);
    if (!count.ok || count.totalCount + 1 > readDnsRecordCeiling(env)) return 'dns_capacity';
    if (!await env.DB.prepare('SELECT 1 FROM pds_handles WHERE attempt=? AND did=?').bind(attempt, did).first()) return 'attempt_changed';
    await applyLabelBatch(env, { posts: [{ name, type: 'TXT', content, ttl: 60, comment: marker }] });
    // A provider timeout can occur after a successful write.
    list = await listLabelRecords(env, name);
    if (!list.ok || !list.records.length) return 'dns_pending';
  }
  const [record] = list.records;
  if (list.records.length !== 1 || record.name !== name || record.type !== 'TXT' ||
      record.comment !== marker || record.content !== content) return 'dns_conflict';
  if (!await env.DB.prepare('SELECT 1 FROM pds_handles WHERE attempt=? AND did=?').bind(attempt, did).first()) {
    await cleanRetiredLabel(env, label);
    return 'attempt_changed';
  }
  return null;
}

async function cleanRetiredLabel(env, label) {
  const list = await listLabelRecords(env, '_atproto.' + label + suffix);
  return list.ok && await sweepRetiredHandles(env, list.records);
}

export async function sweepRetiredHandles(env, records) {
  await env.DB.prepare('DELETE FROM pds_handles WHERE expires_at <= ?').bind(Date.now()).run();
  const deletes = [];
  for (const record of records) {
    if (record.type !== 'TXT' || record.comment !== marker) continue;
    const label = /^_atproto\.([a-z0-9-]{1,63})\.solstone\.me$/.exec(record.name)?.[1];
    if (!label) continue;
    const retired = await env.DB.prepare(`SELECT 1 FROM pds_handle_ledger WHERE label=?
      AND NOT EXISTS (SELECT 1 FROM pds_handles WHERE label=?)`).bind(label, label).first();
    if (retired) deletes.push({ id: record.id });
  }
  return !deletes.length || (await applyLabelBatch(env, { deletes })).ok;
}
