// One selected journal and one fresh proof. A proof never covers another backup.
import { base64UrlDecode, generateSessionToken } from './crypto.js';
import { accountIsOpen, getPasskeyCredential, writeDeadline } from './db.js';
import { buildPasskeyAuthenticationOptions, verifyPasskeyAssertion } from './passkey.js';
import { strictDeletionOriginAllowed, checkProofRateLimit } from './deletion.js';
import { runSpbEraseJobs } from './spb-sweep.js';
import { prefixFor } from './spb-broker.js';
import { mintScopedCredential } from './r2-credential.js';
import { signedR2Fetch } from './s3.js';
import { requireSignedInSession } from './settings.js';

const challengeLife = 5 * 60 * 1000;
const reply = (status, body) => Response.json(body, { status, headers: { 'Cache-Control': 'no-store' } });
const changed = () => reply(409, { error: 'backup_changed' });

export async function handleBackupErasure(req, env, step, ctx) {
  if (step !== 'options' && !strictDeletionOriginAllowed(req)) return reply(403, { error: 'invalid_origin' });
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { account_id: account, id_hash: session } = guard.session;
  if (step === 'options') {
    const [bindings, receipts] = await env.DB.batch([
      // Only successful writer credential requests show this backup connection
      // was used. Browsing the restore portal does not make a journal active.
      env.DB.prepare(`SELECT b.instance_id, e.first_enrolled_at, b.lapsed_at,
        (SELECT max(m.ts) FROM spb_mint_audit m
          WHERE m.account_id=b.account_id AND m.instance_id=b.instance_id AND m.ts >= b.created_at
          AND m.outcome='minted' AND m.scope IN ('backup','operated','maintenance')) AS last_seen_at,
        EXISTS(SELECT 1 FROM passkey_credentials k WHERE k.account_id=b.account_id
          AND k.revoked_at IS NULL AND k.created_at < e.first_enrolled_at) AS passkey,
        (b.recovery_verifier IS NOT NULL AND b.recovery_key_object IS NOT NULL) AS recovery_key
        FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id,instance_id)
        WHERE b.account_id=? AND ${accountIsOpen} ORDER BY b.created_at,b.instance_id`).bind(account),
      env.DB.prepare(`SELECT id,instance_id,method,accepted_at,verified_at FROM spb_erasures
        WHERE account_id=? ORDER BY accepted_at DESC`).bind(account),
    ]);
    return reply(200, { backups: bindings.results, receipts: receipts.results });
  }
  const body = await req.json().catch(() => null);
  if (!body || typeof body.instance_id !== 'string' || body.instance_id.length > 256) {
    return reply(400, { error: 'invalid_request' });
  }
  const instance = body.instance_id;
  if (step === 'status' || (step === 'finish' && typeof body.id === 'string')) {
    const receipt = await env.DB.prepare(`SELECT id, method, accepted_at, verified_at FROM spb_erasures
      WHERE account_id=? AND instance_id=? AND id=?`).bind(account, instance, body.id ?? '').first();
    if (receipt) return reply(200, receipt);
    if (step === 'status') return reply(404, { error: 'unknown_receipt' });
  }
  if (env.SPB_SWEEP_ENABLED !== 'true') return reply(503, { error: 'erasure_unavailable' });
  try {
    await checkProofRateLimit(env, { accountId: account, ip: req.headers.get('CF-Connecting-IP'),
      purpose: 'backup-erasure', nowMs: guard.nowMs });
  } catch (error) {
    if (error.message !== 'proof_rate_limited') throw error;
    return reply(429, { error: 'rate_limited' });
  }
  const binding = await env.DB.prepare(`SELECT b.*, e.first_enrolled_at, e.repository_generation FROM spb_bindings b
    JOIN spb_enrollments e USING(account_id,instance_id)
    WHERE b.account_id=? AND b.instance_id=? AND ${accountIsOpen}
      AND NOT EXISTS (SELECT 1 FROM spb_erasures x WHERE x.account_id=b.account_id
        AND x.instance_id=b.instance_id AND x.verified_at IS NULL)`).bind(account, instance).first();
  if (!binding) return changed();
  if (step === 'start') {
    if (body.ack_sole_copy !== true) return reply(400, { error: 'ack_required' });
    let options;
    let challenge;
    if (body.method === 'passkey') {
      const { results } = await env.DB.prepare(`SELECT credential_id FROM passkey_credentials
        WHERE account_id=? AND revoked_at IS NULL AND created_at < ?`).bind(account, binding.first_enrolled_at).all();
      if (!results.length) return reply(403, { error: 'earlier_passkey_required' });
      options = await buildPasskeyAuthenticationOptions({ userVerification: 'required',
        allowCredentials: results.map(row => ({ id: row.credential_id, type: 'public-key' })) });
      challenge = options.challenge;
    } else if (body.method === 'recovery_key' && binding.recovery_verifier && binding.recovery_key_object) {
      challenge = 'solstone/spb/erase/v1/' + generateSessionToken();
    } else {
      return reply(403, { error: 'proof_unavailable' });
    }
    const id = crypto.randomUUID();
    await env.DB.prepare(`INSERT INTO spb_erase_challenges
      (id,account_id,session_id_hash,instance_id,binding_created_at,repository_generation,writer_hash,method,challenge,expires_at)
      VALUES(?,?,?,?,?,?,?,?,?,?)`).bind(id, account, session, instance, binding.created_at, binding.repository_generation, binding.token_hash,
        body.method, challenge, guard.nowMs + challengeLife).run();
    return reply(200, options ? { id, options } : { id, challenge, account_id: account, instance_id: instance });
  }
  const proof = await env.DB.prepare(`SELECT * FROM spb_erase_challenges WHERE id=? AND
    account_id=? AND session_id_hash=? AND instance_id=? AND expires_at>?`)
    .bind(body.id ?? '', account, session, instance, guard.nowMs).first();
  if (!proof) return changed();
  let credential;
  let newCounter;
  if (proof.method === 'passkey') {
    if (typeof body.assertion?.id !== 'string') return changed();
    credential = await getPasskeyCredential(env.DB, body.assertion.id);
    if (!credential || credential.account_id !== account || !(credential.created_at < binding.first_enrolled_at)) return changed();
    const result = await verifyPasskeyAssertion({ response: body.assertion, expectedChallenge: proof.challenge,
      credentialRow: credential, requireUserVerification: true });
    if (!result) return reply(403, { error: 'invalid_proof' });
    newCounter = result.authenticationInfo.newCounter;
  } else {
    try {
      if (!binding.recovery_verifier || !/^[A-Za-z0-9_-]{86}$/.test(body.signature)) return changed();
      const publicKey = await crypto.subtle.importKey('raw', base64UrlDecode(binding.recovery_verifier),
        'Ed25519', false, ['verify']);
      if (!await crypto.subtle.verify('Ed25519', publicKey, base64UrlDecode(body.signature),
        new TextEncoder().encode(proof.challenge))) return reply(403, { error: 'invalid_proof' });
    } catch { return reply(403, { error: 'invalid_proof' }); }
    // An older client can rotate its repository password before it learns
    // to update this public verifier. Check only the exact opaque key ID.
    if (!/^[0-9a-f]{64}$/.test(binding.recovery_key_object)) return changed();
    const prefix = prefixFor(account, instance, binding.repository_generation) + 'keys/' + binding.recovery_key_object;
    const storage = await mintScopedCredential(env, { prefix, scope: 'restore' });
    const object = await signedR2Fetch(env, storage, { method: 'HEAD', key: prefix });
    if (object.status === 404) return changed();
    if (!object.ok) return reply(503, { error: 'storage_unavailable' });
  }
  const now = Date.now();
  const authority = credential
    ? `EXISTS (SELECT 1 FROM passkey_credentials k WHERE k.account_id=b.account_id AND k.credential_id=?5
        AND k.revoked_at IS NULL AND k.counter=?6 AND k.created_at < e.first_enrolled_at)`
    : 'b.recovery_verifier=?5 AND b.verifier_revision IS ?6 AND b.recovery_key_object=?7';
  const parameters = [now, proof.id, account, session,
    ...(credential ? [credential.credential_id, credential.counter] : [binding.recovery_verifier, binding.verifier_revision, binding.recovery_key_object])];
  const accept = env.DB.prepare(`INSERT INTO spb_erasures
    (id, account_id, instance_id, binding_created_at, repository_generation, method, accepted_at, safe_after)
    SELECT c.id,b.account_id,b.instance_id,b.created_at,e.repository_generation,c.method,?1,${writeDeadline}
    FROM spb_erase_challenges c JOIN spb_bindings b USING(account_id,instance_id)
    JOIN spb_enrollments e USING(account_id,instance_id)
    JOIN sessions s ON s.id_hash=c.session_id_hash AND s.account_id=c.account_id
    WHERE c.id=?2 AND c.account_id=?3 AND c.session_id_hash=?4 AND c.expires_at>?1
      AND s.revoked_at IS NULL AND s.expires_at>?1 AND c.binding_created_at=b.created_at
      AND c.repository_generation IS e.repository_generation AND c.writer_hash IS b.token_hash AND ${accountIsOpen} AND ${authority}
    ON CONFLICT DO NOTHING`).bind(...parameters);
  const writes = [accept];
  if (credential) writes.push(env.DB.prepare(`UPDATE passkey_credentials SET counter=?,last_used_at=?
    WHERE credential_id=? AND EXISTS (SELECT 1 FROM spb_erasures x JOIN spb_erase_challenges c USING(id) WHERE x.id=?)`)
    .bind(newCounter, now, credential.credential_id, proof.id));
  writes.push(env.DB.prepare('DELETE FROM spb_erase_challenges WHERE id=?').bind(proof.id));
  const [accepted] = await env.DB.batch(writes);
  if (!accepted.meta.changes) return changed();
  if (ctx?.waitUntil) ctx.waitUntil(runSpbEraseJobs(env, ctx, now, { receipt: proof.id }));
  return reply(202, { id: proof.id, accepted_at: now });
}
