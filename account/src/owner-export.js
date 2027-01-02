import { t } from '../../i18n/account.mjs';

import { decryptEmail } from './crypto.js';
import { consumeFreshExportProofs, listAccountEmails, requireFreshProof } from './db.js';
import {
  finishPasskeyProof,
  loadDeletionMenuContext,
  startEmailProof,
  startPasskeyProof,
  strictDeletionOriginAllowed,
  verifyEmailProof,
} from './deletion.js';
import { renderExportPage, renderExportProofPage } from './html.js';
import { composeOwnerExportDocument } from './owner-export-compose.js';
import { collectOwnerLocalExport } from './owner-export-local.js';
import { ownerExportNotFound } from './owner-export-path.js';
import { collectOwnerRelayExport, relayExpectedInstanceIds } from './owner-export-relay.js';
import { collectOwnerSupportExport } from './owner-export-support.js';
import { ownerRecordInventory } from './passkey-removal.js';
import { requireSignedInSession, signedInHtml } from './settings.js';

const PURPOSE = 'export';
export function exportServiceUnavailable() {
  return t('account.export.serviceunavailable');
}
export function exportProofInvalid() {
  return t('account.export.thisdownloadrequestisntvalid');
}
export const EXPORT_FILENAME = 'solstone-owner-export.json';
export const EXPORT_DOCUMENT_BYTE_LIMIT = 10 * 1024 * 1024;
const EXPORT_SECURITY_HEADERS = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'X-Frame-Options': 'DENY',
  'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'",
};

export async function handleOwnerExportRoute(req, env, url = new URL(req.url)) {
  if (url.pathname === '/account/export' && req.method === 'GET') {
    const guard = await requireSignedInSession(req, env);
    if (guard instanceof Response) return guard;
    const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
    return signedInHtml(renderExportPage({ menu }));
  }

  if (url.pathname === '/account/export' && req.method === 'POST') {
    const guard = await exportGuard(req, env);
    if (guard instanceof Response) return guard;

    // Pre-check with the shared fresh-proof rule before any collection I/O; the
    // session is already proven live and non-purging by exportGuard. The
    // authoritative check is consumeFreshExportProofs below, which re-validates
    // and consumes in one statement immediately before the document is sent.
    const fresh = await requireFreshProof(env.DB, {
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      purpose: PURPOSE,
    });
    if (!fresh.otpVerified || !fresh.passkeyVerified) return exportError(req, env, guard, 403, exportProofInvalid());

    const local = await collectOwnerLocalExport({
      db: env.DB,
      env,
      accountId: guard.session.account_id,
      inventory: await ownerRecordInventory(env, guard.session.account_id),
    });
    if (!local.ok) {
      return exportError(req, env, guard, 503, exportServiceUnavailable());
    }

    const splClass = local.classes.find((c) => c.name === 'spl_bindings');
    const sppClass = local.classes.find((c) => c.name === 'spp_bindings');
    const splIds = (splClass?.records || []).map((r) => r.instance_id).filter(Boolean);
    const sppIds = (sppClass?.records || []).map((r) => r.instance_id).filter(Boolean);
    const relayIds = relayExpectedInstanceIds(splIds, sppIds);

    const relay = await collectOwnerRelayExport({
      env,
      instanceIds: relayIds,
    });

    const emailRows = await listAccountEmails(env.DB, guard.session.account_id);
    const verifiedEmails = [];
    let decryptFailed = false;
    for (const row of emailRows) {
      if (row.verified_at == null) continue;
      try {
        const decrypted = await decryptEmail(row.address_encrypted, env);
        verifiedEmails.push(decrypted);
      } catch {
        decryptFailed = true;
      }
    }

    const support = await collectOwnerSupportExport({
      env,
      accountId: guard.session.account_id,
      verifiedEmails,
      decryptFailed,
    });

    const document = composeOwnerExportDocument({
      generatedAtMs: guard.nowMs,
      local,
      relay,
      support,
    });

    const encodedDocument = new TextEncoder().encode(JSON.stringify(document));
    if (encodedDocument.byteLength > EXPORT_DOCUMENT_BYTE_LIMIT) {
      return exportError(req, env, guard, 503, exportServiceUnavailable());
    }

    const consumeResult = await consumeFreshExportProofs(env.DB, {
      accountId: guard.session.account_id,
      sessionIdHash: guard.session.id_hash,
      nowMs: Date.now(),
    });
    if (!consumeResult.authorized) {
      return exportError(req, env, guard, 403, exportProofInvalid());
    }

    return new Response(encodedDocument, {
      status: 200,
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'Content-Disposition': `attachment; filename=${EXPORT_FILENAME}`,
        'Cache-Control': 'no-store',
        ...EXPORT_SECURITY_HEADERS,
      },
    });
  }

  if (url.pathname === '/account/export/proof/otp' && req.method === 'POST') {
    const guard = await exportGuard(req, env);
    if (guard instanceof Response) return guard;
    try {
      await startEmailProof(env, {
        accountId: guard.session.account_id,
        sessionIdHash: guard.session.id_hash,
        purpose: PURPOSE,
        ip: requestIp(req),
      });
    } catch (error) {
      if (error?.message === 'proof_rate_limited') return exportError(req, env, guard, 429, t('account.export.toomanyverificationattemptstryagainlater'));
      if (error?.message === 'deletion_proof_email_missing') return exportError(req, env, guard, 400, t('account.ownerexport.averifiedemailisrequiredtocontinue'));
      console.error('owner export email verification could not start');
      return exportError(req, env, guard, 500, t('account.export.emailverificationcouldntstart'));
    }
    const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
    return signedInHtml(renderExportProofPage({ menu, status: t('account.ownerexport.codesent') }));
  }

  if (url.pathname === '/account/export/proof/otp/verify' && req.method === 'POST') {
    const guard = await exportGuard(req, env);
    if (guard instanceof Response) return guard;
    const form = await req.formData();
    let result;
    try {
      result = await verifyEmailProof(env, {
        accountId: guard.session.account_id,
        sessionIdHash: guard.session.id_hash,
        purpose: PURPOSE,
        code: form.get('code')?.toString() || '',
        ip: requestIp(req),
      });
    } catch (error) {
      if (error?.message === 'proof_rate_limited') return exportError(req, env, guard, 429, t('account.export.toomanyverificationattemptstryagainlater'));
      throw error;
    }
    const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
    return signedInHtml(renderExportProofPage({
      menu,
      status: result.ok ? t('account.export.emailverified') : '',
      error: result.ok ? '' : t('account.ownerexport.thatcodeisinvalidorexpired'),
    }), { status: result.ok ? 200 : 400 });
  }

  if (url.pathname === '/account/export/proof/passkey/start' && req.method === 'POST') {
    const guard = await exportGuard(req, env);
    if (guard instanceof Response) return guard;
    try {
      const result = await startPasskeyProof(env, {
        accountId: guard.session.account_id,
        sessionIdHash: guard.session.id_hash,
        purpose: PURPOSE,
        ip: requestIp(req),
      });
      return result.ok ? jsonResponse({ options: result.options }) : jsonError(400, t('account.ownerexport.noactivepasskey'));
    } catch (error) {
      return error?.message === 'proof_rate_limited'
        ? jsonError(429, t('account.export.toomanyverificationattemptstryagainlater'))
        : jsonError(500, t('account.export.passkeyverificationcouldntstart'));
    }
  }

  if (url.pathname === '/account/export/proof/passkey/finish' && req.method === 'POST') {
    const guard = await exportGuard(req, env);
    if (guard instanceof Response) return guard;
    const body = await jsonBody(req);
    try {
      const result = await finishPasskeyProof(env, {
        accountId: guard.session.account_id,
        sessionIdHash: guard.session.id_hash,
        purpose: PURPOSE,
        assertionResponse: body?.response,
        ip: requestIp(req),
      });
      return result.ok ? jsonResponse({ ok: true }) : jsonError(400, t('account.ownerexport.passkeycouldntbeverified'));
    } catch (error) {
      return error?.message === 'proof_rate_limited'
        ? jsonError(429, t('account.export.toomanyverificationattemptstryagainlater'))
        : jsonError(500, t('account.ownerexport.passkeycouldntbeverified'));
    }
  }

  return ownerExportNotFound();
}

async function exportGuard(req, env) {
  if (!strictDeletionOriginAllowed(req)) return refusal(403, exportProofInvalid());
  return requireSignedInSession(req, env);
}

function requestIp(req) {
  return req.headers.get('CF-Connecting-IP') || req.headers.get('x-forwarded-for') || 'unknown';
}

async function jsonBody(req) {
  try {
    return await req.json();
  } catch {
    return null;
  }
}

async function exportError(req, env, guard, status, error) {
  if (!req.headers.get('Accept')?.includes('text/html')) return refusal(status, error);
  const menu = await loadDeletionMenuContext(env, guard.session.account_id, guard.nowMs);
  return signedInHtml(renderExportPage({ menu, error }), { status });
}

function refusal(status, message) {
  return new Response(message, {
    status,
    headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store', ...EXPORT_SECURITY_HEADERS },
  });
}

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', ...EXPORT_SECURITY_HEADERS },
  });
}

function jsonError(status, error) {
  return jsonResponse({ error }, status);
}
