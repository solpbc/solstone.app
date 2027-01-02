import {
  appendExplicitLang,
  appendExplicitLangOrigin,
  english,
  explicitLocaleSlug,
  htmlLang,
  isUnsafePathname,
  PORTAL_ORIGIN,
  requestMethod,
  requestUrl,
  resolveRequestLocale,
  shouldSkipLangPath,
  withRequestLocale,
} from '../../i18n/account.mjs';
import { reclaimApi, reclaimProofCookie, sweepClosureBackups } from './spb-closure.js';
import { WorkerEntrypoint } from 'cloudflare:workers';
import {
  encryptEmail,
  generateOtp,
  generateSessionToken,
  hashKey,
  hashWithPepper,
  normalizeCode,
  timingSafeEqual,
} from './crypto.js';
import { handleAdmin } from './admin.js';
import { answerOrigin } from './deletion-origin.js';
import { rateBucketFamily } from './owner-data-inventory.js';
import {
  bumpOtpAttempts,
  bumpRateBucket,
  createAccountWithEmail,
  createSession,
  deleteOtp,
  deleteSession,
  findEmailEligibilityByHash,
  getEntitlement,
  getActiveDeletionForAccount,
  getSessionAccount,
  deletionIsCancellable,
  hasAnyActivePasskey,
  matchOtp,
  upsertOtp,
  updateAccountLastSignin,
} from './db.js';
import { sendOtpEmail } from './email.js';
import {
  applyProofHeaders,
  handleEnableScoutGet,
  handleEnableSpbConfirm,
  handleEnableSpbGet,
  handleEnableSplConfirm,
  handleEnableSplGet,
  handleEnableSmeConfirm,
  handleEnableSmeGet,
  handleEnableSppConfirm,
  handleEnableSppGet,
  handleHandoffScout,
  handleHandoffSpb,
  handleHandoffSpl,
  handleHandoffSpa,
  handleHandoffSpp,
  handleScoutStatus,
  resumeCarriesProof,
  verifyEnableResume,
  portalSignInHref,
} from './enable.js';
import { handleGuestEmailMove, handleGuestPaid, handleGuestStopped, sweepGuestPurchases } from './guest-checkout.js';
import {
  handleMintDispatchToken,
} from './devices.js';
import { handlePushDispatch } from './push.js';
import { handleReachRelayToken } from './reach.js';
import { handleSplReachCredential } from './spl-reach-issuer.js';
import { handlePdsAction } from './pds-handles.js';
import { handleMcpBridgeJwks, handleMcpBridgeToken } from './mcp-bridge.js';
import { handleBackupErasure } from './spb-erasure.js';
import { handleBackupErasePage, handleBackupEraseStatusPage } from './spb-erase-page.js';
import { handleBackupCredentials } from './spb-broker.js';
import {
  handleBillingCheckout,
  handleBillingCancel,
  handleBillingPortal,
  handleBillingReturn,
  handleServicesSpl,
  handleStripeWebhook,
} from './billing.js';
import { handleBilling, handleBillingManage } from './billing-page.js';
import { handleWithdrawalConfirm, handleWithdrawalPage, runWithdrawalRecovery } from './withdrawal.js';
import {
  CANCEL_CONTRACT_PATH,
  handleCancelContractConfirm,
  handleCancelContractForm,
  handleCancelContractReview,
  runCancellationRecovery,
} from './cancel-contract.js';
import { handleServicesSpb, handleSpbCheckout } from './spb-billing.js';
import { handleServicesSme, handleSmeCheckout } from './sme-billing.js';
import { SME_HOSTED_SERVICE, isSmeEntitledToServe } from './sme-entitlement.js';
import { smeOnSale } from './sme-service.js';
import { handleServicesSpp, handleSppCheckout, handleSppRelease } from './spp-billing.js';
import { SPP_SERVICE_PATH, sppOnSale } from './spp-service.js';
import {
  handleAddEmail,
  handleMakeEmailPrimary,
  handleRemoveEmail,
  handleSignInEmails,
  handleTransparency,
  handleVerifyEmailGet,
  handleVerifyEmailPost,
} from './emails.js';
import {
  handleAccountDeletionPage,
  handleDeletionCancel,
  handleDeletionConfirm,
  handleDeletionOtpStart,
  handleDeletionOtpVerify,
  handleDeletionPasskeyFinish,
  handleDeletionPasskeyStart,
  handleDeletionReview,
  handleDeletionStatus,
} from './deletion.js';
import { backupReclaimForm, handleBackupReclaimPage } from './spb-reclaim-page.js';
import { handleCredentialChangeRoute, seedCredentialChangeProofFromSignIn } from './credential-change.js';
import { handleOwnerExportRoute } from './owner-export.js';
import { handleLostPasskeyRoute, LOST_PASSKEY_ASK_PATH } from './lost-passkey-page.js';
import { passkeyRemovalOn, runPasskeyRemovals } from './passkey-removal.js';
import { isOwnerExportPath, ownerExportNotFound } from './owner-export-path.js';
import {
  renderConfidentialProcessingData,
  renderConfidentialProcessingLanding,
  renderError,
  renderBackupLanding,
  renderForbidden,
  renderGoodbye,
  renderLanding,
  renderNotFound,
  renderNotificationsLanding,
  renderPrivateNetworkLanding,
  renderScoutLanding,
  renderServerError,
  renderServicesCatalog,
  renderSmeLanding,
  renderServicesTerms,
  renderVerify,
  verifyError,
} from './html.js';
import {
  handleSupportCreate,
  handleSupportClosed,
  handleSupportAttachments,
  handleSupportClose,
  handleSupportDetail,
  handleSupportList,
  handleSupportReply,
  handleSupportResolution,
  supportSignInPrompt,
} from './support.js';
import {
  passkeyAuthFinish,
  passkeyAuthStart,
  passkeyRegisterFinish,
  passkeyRegisterStart,
} from './passkey.js';
import { runRetention } from './retention.js';
import { runRenewalReminders } from './renewal-notices.js';
import { SPL_HOSTED_SERVICE, splSalesRetired } from './relay-grant.js';
import { runSpbEraseJobs, runSpbLapseSweep } from './spb-sweep.js';
import { runAccountDeletionCoordinator } from './deletion-coordinator.js';
import { runSolstoneMeOrphanDnsSweep } from './solstone-me-dns-sweep.js';
import { isSpbEntitledToServe, SPB_HOSTED_SERVICE } from './spb-entitlement.js';
import { SPP_HOSTED_SERVICE, isSppEntitledToServe } from './spp-entitlement.js';
import { handleSppAccess, handleSppAuthorizePublic } from './spp-authorize.js';
import { clearSessionCookie, getSessionToken, getValidSession, sessionCookie } from './session.js';
import {
  handleRemovePasskey,
  handleRenamePasskey,
  handleRevokeOtherSessions,
  handleRevokeSession,
  handleServicesScout,
  handleServicesScoutApply,
  handleSignInPasskeys,
  handleSignInSessions,
  handleSignInShell,
  loadMenuContext,
} from './settings.js';
import { FONT_FILES, PORTAL_CSS, fontBytes } from './assets.js';
import { SUNARC_JS } from './sunarc.js';

const OTP_TTL_MS = 10 * 60 * 1000;
const OTP_MAX_ATTEMPTS = 5;
const ORIGIN = 'https://services.solstone.app';
const IP_HOUR_LIMIT = 10;
const EMAIL_DAY_LIMIT = 5;
const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
const SWEEP_CRON = '0 3 * * *';
const RENEWAL_NOTICE_CRON = '0 4 * * *';
const DELETION_CRON = '*/15 * * * *';

const SECURITY_HEADERS = {
  'Strict-Transport-Security': 'max-age=31536000; includeSubDomains',
  'X-Frame-Options': 'DENY',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'strict-origin-when-cross-origin',
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
  'Content-Security-Policy':
    "default-src 'self'; script-src 'self' 'unsafe-inline' https://challenges.cloudflare.com; style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self' data:; frame-src 'self' https://challenges.cloudflare.com; connect-src 'self' https://challenges.cloudflare.com; frame-ancestors 'none'",
};

const NOINDEX = { 'X-Robots-Tag': 'noindex' };

const ROBOTS_TXT = `# Owner application surface. The landing page is public and should be
# found. Authenticated and owner-scoped routes are not indexable.

User-agent: *
Allow: /
Disallow: /signin
Disallow: /sign-in
Disallow: /passkey
Disallow: /backup/reclaim
Disallow: /enable
Disallow: /handoff
Disallow: /admin
Disallow: /account
Disallow: /devices
Disallow: /billing
Disallow: /stripe
Disallow: /push
Disallow: /reach
Disallow: /internal
Disallow: /settings
Disallow: /dashboard
`;

const LEGACY_REDIRECTS = [
  { method: 'GET', from: '/dashboard', to: '/' },
  { method: 'GET', from: '/settings', to: '/sign-in' },
  { method: 'GET', from: '/settings/sessions', to: '/sign-in/sessions' },
  { method: 'GET', from: '/settings/passkeys', to: '/sign-in/passkeys' },
  { method: 'GET', from: '/settings/emails', to: '/sign-in/emails' },
  { method: 'GET', from: '/settings/emails/verify', to: '/sign-in/emails/verify' },
  { method: 'GET', from: '/settings/data', to: '/transparency' },
  { method: 'GET', from: '/settings/gemini', to: '/scout' },
  { method: 'GET', from: '/sign-in/data', to: '/transparency' },
  { method: 'GET', from: '/services/scout', to: '/scout' },
  { method: 'GET', from: '/services/spl', to: '/private-network' },
  // retired service (spc mothballed 2026-07-12) — not a rename; land old links on the catalog
  { method: 'GET', from: '/sealed-container', to: '/' },
  { method: 'POST', from: '/settings/sessions/revoke-others', to: '/sign-in/sessions/revoke-others' },
  { method: 'POST', from: '/settings/emails/add', to: '/sign-in/emails/add' },
  { method: 'POST', from: '/settings/emails/verify', to: '/sign-in/emails/verify' },
];

const LEGACY_PREFIX_REDIRECTS = [
  { method: 'POST', prefix: '/settings/sessions/', newPrefix: '/sign-in/sessions/' },
  { method: 'POST', prefix: '/settings/passkeys/', newPrefix: '/sign-in/passkeys/' },
  { method: 'POST', prefix: '/settings/emails/', newPrefix: '/sign-in/emails/' },
];

// The one CSRF origin predicate for every signed-in, state-changing POST
// (settings, emails, devices, enable, billing, support, deletion, export).
// Exact-origin match on the Origin header only: no prefix match (which admitted
// `https://services.solstone.app.evil.test`) and no Referer fallback. The
// Referer arm existed for email-security link rewriting (Proofpoint / Mimecast /
// Defender), which only ever reached the two pre-auth sign-in POSTs; those moved
// to the CSRF synchronizer token in 2026-05, and every route guarded here is
// reached from the signed-in dashboard, never from an emailed link. Tightened
// 2026-09 after that predicted fresh finding surfaced. The session cookie is
// SameSite=Lax, so this is defence in depth over an already-unauthenticated
// cross-site POST, not the only barrier.
//
// One exception, for `Origin: null`. A page served `Referrer-Policy:
// no-referrer` (the service-enable consent pages, so a journal's possession
// proof never rides a Referer) makes Chromium and Firefox send `Origin: null`
// on its own same-origin form POST. Opaque-origin documents (sandboxed
// iframes, `data:` pages) send `null` too, so `null` alone proves nothing.
// The browser-set `Sec-Fetch-Site` header tells them apart: `same-origin` for
// our own page, `cross-site` for every opaque origin, and a page cannot set it.
function decodeSegment(segment) {
  try {
    return decodeURIComponent(segment);
  } catch {
    return '';
  }
}

export function originAllowed(req) {
  const origin = req.headers.get('Origin');
  if (typeof origin !== 'string') return false;
  if (origin === 'null') return req.headers.get('Sec-Fetch-Site') === 'same-origin';
  try {
    return new URL(origin).origin === ORIGIN;
  } catch {
    return false;
  }
}

export const supportOriginAllowed = originAllowed;

export function getClientIp(req) {
  return req.headers.get('CF-Connecting-IP') || req.headers.get('x-forwarded-for') || 'unknown';
}

export async function verifyTurnstile(env, token, ip) {
  const body = new URLSearchParams({ secret: env.TURNSTILE_SECRET, response: token || '' });
  if (ip) body.set('remoteip', ip);
  try {
    const res = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: body.toString(),
    });
    if (!res.ok) return false;
    const json = await res.json();
    return json.success === true;
  } catch {
    return false;
  }
}

export { appendExplicitLang, appendExplicitLangOrigin };

function mergeVary(existing, token) {
  if (!existing) return token;
  const parts = existing.split(',').map((part) => part.trim()).filter(Boolean);
  if (parts.some((part) => part.toLowerCase() === token.toLowerCase() || part === '*')) {
    return parts.join(', ');
  }
  return [...parts, token].join(', ');
}

function isRewritableLangTarget(target, origin) {
  if (typeof target !== 'string' || !target) return false;
  if (target.startsWith('/')) {
    if (isUnsafePathname(target)) return false;
    try {
      const parsed = new URL(target, PORTAL_ORIGIN);
      return parsed.origin === PORTAL_ORIGIN && !shouldSkipLangPath(parsed.pathname);
    } catch {
      return false;
    }
  }
  try {
    const parsed = new URL(target);
    return parsed.origin === origin && !shouldSkipLangPath(parsed.pathname);
  } catch {
    return false;
  }
}

function rewriteExplicitLangHtml(response, slug, origin) {
  const safeSlug = slug.replaceAll('&', '&amp;').replaceAll('"', '&quot;');
  // HTMLRewriter reads and writes attributes as they stand in the page, entities included.
  const withLang = (el, name) => {
    const target = el.getAttribute(name).replaceAll('&amp;', '&');
    const rewritten = appendExplicitLangOrigin(target, slug, origin);
    if (rewritten !== target) el.setAttribute(name, rewritten.replaceAll('&', '&amp;'));
  };
  return new HTMLRewriter()
    .on('a[href]', {
      element(el) {
        if (el.hasAttribute('data-lang-choice')) return;
        if (el.getAttribute('href')) withLang(el, 'href');
      },
    })
    .on('form[action]', {
      element(el) {
        const action = el.getAttribute('action');
        if (!action || !isRewritableLangTarget(action, origin)) return;
        const method = el.getAttribute('method');
        const isGet = !method || method.trim().toLowerCase() === 'get';
        if (isGet) {
          el.append(`<input type="hidden" name="lang" value="${safeSlug}">`, { html: true });
        } else {
          withLang(el, 'action');
        }
      },
    })
    .transform(response);
}

export function html(body, init = {}) {
  const headers = new Headers({
    'Content-Type': 'text/html; charset=utf-8',
    ...SECURITY_HEADERS,
  });
  if (init.headers) {
    for (const [key, value] of new Headers(init.headers).entries()) {
      if (key === 'set-cookie') headers.append(key, value);
      else headers.set(key, value);
    }
  }
  headers.set('Cache-Control', 'no-store');
  headers.set('Content-Language', htmlLang());
  const slug = explicitLocaleSlug();
  if (slug === null) {
    headers.set('Vary', mergeVary(headers.get('Vary'), 'Accept-Language'));
  }
  const response = new Response(body, {
    status: init.status || 200,
    headers,
  });
  if (!slug || requestMethod() === 'HEAD') return response;
  return rewriteExplicitLangHtml(response, slug, requestUrl()?.origin ?? PORTAL_ORIGIN);
}

export function json(data, init = {}) {
  return new Response(JSON.stringify(data), {
    status: init.status ?? 200,
    headers: {
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
      ...SECURITY_HEADERS,
      ...(init.headers || {}),
    },
  });
}

export function redirect(to, status = 303, headers = {}) {
  return new Response(null, {
    status,
    headers: { Location: appendExplicitLang(to), ...SECURITY_HEADERS, ...headers },
  });
}

export async function csrfToken(env) {
  return hashKey('csrf', 'account', env);
}

async function validResumeFromParams(params, env) {
  const next = params.get('next') || '';
  const nextSig = params.get('next_sig') || '';
  if (!next || !nextSig) return null;
  const resume = await verifyEnableResume(next, nextSig, env);
  return resume ? { next, nextSig, ...resume } : null;
}

async function validResumeFromForm(form, env) {
  const next = form.get('next')?.toString() || '';
  const nextSig = form.get('next_sig')?.toString() || '';
  if (!next || !nextSig) return null;
  const resume = await verifyEnableResume(next, nextSig, env);
  return resume ? { next, nextSig, ...resume } : null;
}

function withResume(location, resume) {
  if (!resume) return location;
  const separator = location.includes('?') ? '&' : '?';
  return `${location}${separator}next=${encodeURIComponent(resume.next)}&next_sig=${encodeURIComponent(resume.nextSig)}`;
}

function legacyRedirect(req, url) {
  const exact = LEGACY_REDIRECTS.find((entry) => entry.method === req.method && entry.from === url.pathname);
  if (exact) {
    const status = req.method === 'POST' ? 308 : 302;
    return redirect(exact.to + (url.search || ''), status, { 'Cache-Control': 'no-store' });
  }
  for (const entry of LEGACY_PREFIX_REDIRECTS) {
    if (entry.method !== req.method) continue;
    if (!url.pathname.startsWith(entry.prefix)) continue;
    const tail = url.pathname.slice(entry.prefix.length);
    if (!tail) continue;
    const status = req.method === 'POST' ? 308 : 302;
    return redirect(entry.newPrefix + tail + (url.search || ''), status, { 'Cache-Control': 'no-store' });
  }
  return null;
}

async function readForm(req) {
  try {
    return await req.formData();
  } catch {
    return new FormData();
  }
}

async function routeRequest(req, env, ctx) {
    const url = new URL(req.url);
    const parts = url.pathname.split('/');

    try {
      if (isOwnerExportPath(url.pathname)) {
        if (env.OWNER_EXPORT_ENABLED !== 'true') return ownerExportNotFound();
        return handleOwnerExportRoute(req, env, url);
      }

      const db = env.DB;
      const legacy = legacyRedirect(req, url);
      if (legacy) return legacy;

      if (url.pathname === '/robots.txt' && req.method === 'GET') {
        return new Response(ROBOTS_TXT, {
          headers: {
            'Content-Type': 'text/plain; charset=utf-8',
            'Cache-Control': 'public, max-age=3600',
            ...SECURITY_HEADERS,
          },
        });
      }

      if (url.pathname === '/portal.css' && req.method === 'GET') {
        return new Response(PORTAL_CSS, {
          headers: {
            'Content-Type': 'text/css; charset=utf-8',
            'Cache-Control': 'public, max-age=3600',
            ...SECURITY_HEADERS,
          },
        });
      }

      if (url.pathname === '/sunarc.js' && req.method === 'GET') {
        return new Response(SUNARC_JS, {
          headers: {
            'Content-Type': 'text/javascript; charset=utf-8',
            'Cache-Control': 'public, max-age=3600',
            ...SECURITY_HEADERS,
          },
        });
      }

      if (
        req.method === 'GET' &&
        parts.length === 3 &&
        parts[1] === 'fonts' &&
        Object.hasOwn(FONT_FILES, parts[2])
      ) {
        return new Response(fontBytes(parts[2]), {
          headers: {
            'Content-Type': 'font/woff2',
            'Cache-Control': 'public, max-age=31536000, immutable',
            ...SECURITY_HEADERS,
          },
        });
      }

      if (url.pathname === '/' && req.method === 'GET') {
        const session = await getValidSession(req, env, Date.now());
        const resume = await validResumeFromParams(url.searchParams, env);
        if (session) {
          if (resume) return applyProofHeaders(redirect(`${resume.path}${resume.queryString}`), resumeCarriesProof(resume.queryString));
          return handleServicesCatalog(req, env, session);
        }
        if (getSessionToken(req)) {
          const res = redirect(`/${url.search}`, 303, { 'Set-Cookie': clearSessionCookie(), 'Cache-Control': 'no-store' });
          return applyProofHeaders(res, resumeCarriesProof(resume?.queryString));
        }
        if (resume || url.searchParams.has('signin')) {
          const csrf = await csrfToken(env);
          return applyProofHeaders(signinForm(env, csrf, resume), resumeCarriesProof(resume?.queryString));
        }
        return html(renderServicesCatalog({ signedIn: false, smeOnSale: smeOnSale(env), sppOnSale: sppOnSale(env), splRetired: splSalesRetired(env) }));
      }

      if (url.pathname === '/backup/reclaim' && req.method === 'GET') {
        return handleBackupReclaimPage(req, env);
      }
      if (url.pathname === '/backup/reclaim/options' || url.pathname === '/backup/reclaim/access') {
        return reclaimApi(req, env);
      }
      if (url.pathname === '/backup/reclaim/signin' && req.method === 'POST') {
        return handleSigninStart(req, env, true);
      }
      if (url.pathname === '/backup/reclaim/verify' && req.method === 'GET') {
        return handleSigninVerifyGet(req, env, true);
      }
      if (url.pathname === '/backup/reclaim/verify' && req.method === 'POST') {
        return handleSigninVerifyPost(req, env, true);
      }

      if (url.pathname === '/signin/start' && req.method === 'POST') {
        return handleSigninStart(req, env);
      }

      if (url.pathname === '/signin/verify' && req.method === 'GET') {
        return handleSigninVerifyGet(req, env);
      }

      if (url.pathname === '/signin/verify' && req.method === 'POST') {
        return handleSigninVerifyPost(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'enable' &&
        parts[2] === 'scout' &&
        req.method === 'GET'
      ) {
        return handleEnableScoutGet(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'handoff' &&
        parts[2] === 'scout' &&
        req.method === 'GET'
      ) {
        return handleHandoffScout(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'enable' &&
        parts[2] === 'spl' &&
        req.method === 'GET'
      ) {
        return handleEnableSplGet(req, env, ctx);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'enable' &&
        parts[2] === 'spl' &&
        parts[3] === 'confirm' &&
        req.method === 'POST'
      ) {
        return handleEnableSplConfirm(req, env, ctx);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'handoff' &&
        parts[2] === 'spl' &&
        req.method === 'GET'
      ) {
        return handleHandoffSpl(req, env, ctx);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'enable' &&
        parts[2] === 'backup' &&
        req.method === 'GET'
      ) {
        return handleEnableSpbGet(req, env, ctx);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'enable' &&
        parts[2] === 'backup' &&
        parts[3] === 'confirm' &&
        req.method === 'POST'
      ) {
        return handleEnableSpbConfirm(req, env, ctx);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'handoff' &&
        parts[2] === 'backup' &&
        req.method === 'GET'
      ) {
        return handleHandoffSpb(req, env, ctx);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'enable' &&
        parts[2] === 'spp' &&
        req.method === 'GET'
      ) {
        return handleEnableSppGet(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'enable' &&
        parts[2] === 'spp' &&
        parts[3] === 'confirm' &&
        req.method === 'POST'
      ) {
        return handleEnableSppConfirm(req, env, ctx);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'handoff' &&
        parts[2] === 'spp' &&
        req.method === 'GET'
      ) {
        return handleHandoffSpp(req, env, ctx);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'enable' &&
        parts[2] === 'solstone-me' &&
        req.method === 'GET'
      ) {
        // Shared v5 has reviewed English copy only. Render and sign in
        // that language, including the replacement form on stale consent.
        const show = () => handleEnableSmeGet(req, env, ctx);
        return env.PDS_ENABLED === 'true' ? english(show) : show();
      }

      if (
        parts.length === 4 &&
        parts[1] === 'enable' &&
        parts[2] === 'solstone-me' &&
        parts[3] === 'confirm' &&
        req.method === 'POST'
      ) {
        const confirm = () => handleEnableSmeConfirm(req, env, ctx);
        return env.PDS_ENABLED === 'true' ? english(confirm) : confirm();
      }

      // Buying without signing in: the page Stripe returns to, the one for a buyer who backed
      // out, and the one correction of a mistyped address.
      const guestTag = parts.length === 4 && parts[1] === 'enable' ? { 'solstone-me': 'sme', spp: 'spp', backup: 'spb' }[parts[2]] : null;
      if (guestTag) {
        if (parts[3] === 'paid' && req.method === 'GET') return handleGuestPaid(req, env, guestTag);
        if (parts[3] === 'stopped' && req.method === 'GET') return handleGuestStopped(guestTag);
        if (parts[3] === 'email' && req.method === 'POST') return handleGuestEmailMove(req, env, ctx, guestTag);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'handoff' &&
        parts[2] === 'solstone-me' &&
        req.method === 'GET'
      ) {
        return handleHandoffSpa(req, env, ctx);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'services' &&
        parts[2] === 'solstone-me' &&
        parts[3] === 'checkout' &&
        req.method === 'POST'
      ) {
        return handleSmeCheckout(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'services' &&
        parts[2] === 'solstone-me' &&
        parts[3] === 'cancel' &&
        req.method === 'POST'
      ) {
        return handleBillingCancel(req, env, SME_HOSTED_SERVICE);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'services' &&
        parts[2] === 'solstone-me' &&
        parts[3] === 'portal' &&
        req.method === 'POST'
      ) {
        return handleBillingPortal(req, env, SME_HOSTED_SERVICE);
      }

      // G3 / Shape C: the engine's entitlement check — no engine bearer required.
      // See handleSppAuthorizePublic's own doc comment in spp-authorize.js.
      if (
        parts.length === 3 &&
        parts[1] === 'spp' &&
        parts[2] === 'authorize' &&
        req.method === 'POST'
      ) {
        return handleSppAuthorizePublic(req, env);
      }

      // The journal's content-free check of its own confidential processing access.
      if (parts.length === 3 && parts[1] === 'spp' && parts[2] === 'access' && req.method === 'GET') {
        return handleSppAccess(req, env);
      }

      if (url.pathname === '/passkey/register/start') {
        return passkeyRegisterStart(req, env);
      }

      if (url.pathname === '/passkey/register/finish') {
        return passkeyRegisterFinish(req, env);
      }

      if (url.pathname === '/passkey/auth/start') {
        return passkeyAuthStart(req, env);
      }

      if (url.pathname === '/passkey/auth/finish') {
        return passkeyAuthFinish(req, env);
      }

      if (url.pathname === '/signout' && req.method === 'POST') {
        // No CSRF token here: the session cookie is SameSite=Lax, so a cross-site POST sends no cookie and falls through to the /goodbye no-op below.
        const token = getSessionToken(req);
        if (token) {
          const idHash = await hashWithPepper(token, env);
          await deleteSession(db, idHash);
        }
        // "sign in with another email" comes straight back to the page it was on, by way of sign-in.
        const back = passkeyRemovalOn(env) && (await readForm(req)).get('next') === LOST_PASSKEY_ASK_PATH;
        return redirect(back ? LOST_PASSKEY_ASK_PATH : '/goodbye', 303, { 'Set-Cookie': clearSessionCookie(), 'Cache-Control': 'no-store' });
      }

      if (url.pathname === '/goodbye' && req.method === 'GET') {
        const token = getSessionToken(req);
        const session = token && await getSessionAccount(db, await hashWithPepper(token, env));
        if (session && session.expires_at >= Date.now()) {
          const deletion = await getActiveDeletionForAccount(db, session.account_id);
          return redirect(deletion ? '/account/delete' : '/', 303, { 'Cache-Control': 'no-store' });
        }
        return html(renderGoodbye());
      }

      if (url.pathname === '/legal' && req.method === 'GET') {
        return redirect('/terms', 301);
      }

      if (url.pathname === '/terms' && req.method === 'GET') {
        const token = getSessionToken(req);
        const session = token && await getSessionAccount(db, await hashWithPepper(token, env));
        const deletionActive = Boolean(session && session.expires_at >= Date.now() && await getActiveDeletionForAccount(db, session.account_id));
        return html(renderServicesTerms({ deletionActive }));
      }

      if (url.pathname === '/private-network' && req.method === 'GET') {
        const session = await getValidSession(req, env, Date.now());
        if (!session) return html(renderPrivateNetworkLanding({ signInHref: await portalSignInHref(env, url.pathname), splRetired: splSalesRetired(env) }));
        return handleServicesSpl(req, env);
      }

      if (url.pathname === '/confidential-processing' && req.method === 'GET') {
        const session = await getValidSession(req, env, Date.now());
        if (!session) return html(renderConfidentialProcessingLanding({ signInHref: await portalSignInHref(env, url.pathname), onSale: sppOnSale(env) }));
        return handleServicesSpp(req, env);
      }

      if (url.pathname === `${SPP_SERVICE_PATH}/checkout` && req.method === 'POST') {
        return handleSppCheckout(req, env);
      }

      if (url.pathname === `${SPP_SERVICE_PATH}/portal` && req.method === 'POST') {
        return handleBillingPortal(req, env, SPP_HOSTED_SERVICE);
      }

      if (url.pathname === `${SPP_SERVICE_PATH}/cancel` && req.method === 'POST') {
        return handleBillingCancel(req, env, SPP_HOSTED_SERVICE);
      }

      if (url.pathname === `${SPP_SERVICE_PATH}/release` && req.method === 'POST') {
        return handleSppRelease(req, env);
      }

      if (url.pathname === '/confidential-processing/data' && req.method === 'GET') {
        return html(renderConfidentialProcessingData());
      }

      if (url.pathname === '/services/backup' && req.method === 'GET') {
        return handleServicesSpb(req, env);
      }

      if (url.pathname === '/services/solstone-me' && req.method === 'GET') {
        return handleServicesSme(req, env);
      }

      if (url.pathname === '/services/backup/terms' && req.method === 'GET') {
        return redirect('/terms', 301);
      }

      if (url.pathname === '/services/processing/terms' && req.method === 'GET') {
        return redirect('/terms', 301);
      }

      if (url.pathname === '/backup' && req.method === 'GET') {
        return html(renderBackupLanding({ menu: await informationMenu(req, env) }));
      }

      if (url.pathname === '/solstone-me' && req.method === 'GET') {
        if (!smeOnSale(env)) return html(renderNotFound(), { status: 404 });
        return html(renderSmeLanding({ menu: await informationMenu(req, env) }));
      }

      if (url.pathname === '/notifications' && req.method === 'GET') {
        return html(renderNotificationsLanding({ menu: await informationMenu(req, env) }));
      }

      if (parts.length === 2 && parts[1] === 'sign-in' && req.method === 'GET') {
        return handleSignInShell(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'emails' &&
        req.method === 'GET'
      ) {
        return handleSignInEmails(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'emails' &&
        parts[3] === 'add' &&
        req.method === 'POST'
      ) {
        return handleAddEmail(req, env, ctx);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'emails' &&
        parts[3] === 'verify' &&
        req.method === 'GET'
      ) {
        return handleVerifyEmailGet(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'emails' &&
        parts[3] === 'verify' &&
        req.method === 'POST'
      ) {
        return handleVerifyEmailPost(req, env);
      }

      if (
        parts.length === 2 &&
        parts[1] === 'transparency' &&
        req.method === 'GET'
      ) {
        return handleTransparency(req, env);
      }

      if (url.pathname.startsWith('/account/credential-change/proof')) {
        const credentialChangeResponse = await handleCredentialChangeRoute(req, env, url);
        if (credentialChangeResponse) return credentialChangeResponse;
      }

      const lostPasskeyResponse = await handleLostPasskeyRoute(req, env, url);
      if (lostPasskeyResponse) return lostPasskeyResponse;

      if (req.method === 'GET' && url.pathname === '/services/backup/erase/options') {
        return handleBackupErasure(req, env, 'options', ctx);
      }
      if (req.method === 'POST' && parts.length === 5 && parts[1] === 'services' && parts[2] === 'backup'
          && parts[3] === 'erase' && ['start','finish','status'].includes(parts[4])) {
        return handleBackupErasure(req, env, parts[4], ctx);
      }
      if (req.method === 'GET' && parts.length === 5 && parts[1] === 'services' && parts[2] === 'backup'
          && parts[3] === 'erase' && parts[4]) {
        return handleBackupErasePage(req, env, decodeSegment(parts[4]));
      }
      if (req.method === 'GET' && parts.length === 6 && parts[1] === 'services' && parts[2] === 'backup'
          && parts[3] === 'erase' && parts[4] && parts[5] === 'status') {
        return handleBackupEraseStatusPage(req, env, decodeSegment(parts[4]));
      }

      if (url.pathname === '/account/delete' && req.method === 'GET') {
        return handleAccountDeletionPage(req, env);
      }

      if (url.pathname === '/account/delete/proof/otp' && req.method === 'POST') {
        return handleDeletionOtpStart(req, env);
      }

      if (url.pathname === '/account/delete/proof/otp/verify' && req.method === 'POST') {
        return handleDeletionOtpVerify(req, env);
      }

      if (url.pathname === '/account/delete/proof/passkey/start' && req.method === 'POST') {
        return handleDeletionPasskeyStart(req, env);
      }

      if (url.pathname === '/account/delete/proof/passkey/finish' && req.method === 'POST') {
        return handleDeletionPasskeyFinish(req, env);
      }

      if (url.pathname === '/account/delete/confirm' && req.method === 'POST') {
        return handleDeletionConfirm(req, env);
      }

      if (url.pathname === '/account/delete/cancel' && req.method === 'POST') {
        return handleDeletionCancel(req, env);
      }

      if (url.pathname === '/account/delete/status' && req.method === 'GET') {
        return handleDeletionStatus(req, env);
      }

      if (url.pathname === '/account/delete/review' && req.method === 'GET') {
        return handleDeletionReview(req, env);
      }

      if (
        parts.length === 5 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'emails' &&
        parts[4] === 'make-primary' &&
        req.method === 'POST'
      ) {
        return handleMakeEmailPrimary(req, env, parts[3]);
      }

      if (
        parts.length === 5 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'emails' &&
        parts[4] === 'remove' &&
        req.method === 'POST'
      ) {
        return handleRemoveEmail(req, env, parts[3]);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'sessions' &&
        req.method === 'GET'
      ) {
        return handleSignInSessions(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'passkeys' &&
        req.method === 'GET'
      ) {
        return handleSignInPasskeys(req, env);
      }

      if (
        parts.length === 2 &&
        parts[1] === 'scout' &&
        req.method === 'GET'
      ) {
        const session = await getValidSession(req, env, Date.now());
        if (!session) return html(renderScoutLanding({ signInHref: await portalSignInHref(env, url.pathname), sppOnSale: sppOnSale(env) }));
        return handleServicesScout(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'sessions' &&
        parts[3] === 'revoke-others' &&
        req.method === 'POST'
      ) {
        return handleRevokeOtherSessions(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'scout' &&
        parts[2] === 'apply' &&
        req.method === 'POST'
      ) {
        return handleServicesScoutApply(req, env);
      }

      if (
        parts.length === 5 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'sessions' &&
        parts[4] === 'revoke' &&
        req.method === 'POST'
      ) {
        return handleRevokeSession(req, env, parts[3]);
      }

      if (
        parts.length === 5 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'passkeys' &&
        parts[4] === 'rename' &&
        req.method === 'POST'
      ) {
        return handleRenamePasskey(req, env, parts[3]);
      }

      if (
        parts.length === 5 &&
        parts[1] === 'sign-in' &&
        parts[2] === 'passkeys' &&
        parts[4] === 'remove' &&
        req.method === 'POST'
      ) {
        return handleRemovePasskey(req, env, parts[3]);
      }

      if (parts.length === 2 && parts[1] === 'support' && req.method === 'GET') {
        return handleSupportList(req, env);
      }

      if (parts.length === 2 && parts[1] === 'support' && req.method === 'POST') {
        return handleSupportCreate(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'support' &&
        parts[2] === 'closed' &&
        req.method === 'GET'
      ) {
        return handleSupportClosed(req, env);
      }

      if (parts.length === 3 && parts[1] === 'support' && req.method === 'GET') {
        return handleSupportDetail(req, env, parts[2]);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'support' &&
        parts[3] === 'reply' &&
        req.method === 'POST'
      ) {
        return handleSupportReply(req, env, parts[2]);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'support' &&
        parts[3] === 'attachments' &&
        req.method === 'POST'
      ) {
        return handleSupportAttachments(req, env, parts[2]);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'support' &&
        parts[3] === 'resolution' &&
        req.method === 'POST'
      ) {
        return handleSupportResolution(req, env, parts[2]);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'support' &&
        parts[3] === 'close' &&
        req.method === 'POST'
      ) {
        return handleSupportClose(req, env, parts[2]);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'account' &&
        parts[2] === 'dispatch-token' &&
        req.method === 'POST'
      ) {
        return handleMintDispatchToken(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'account' &&
        parts[2] === 'scout' &&
        parts[3] === 'status' &&
        req.method === 'GET'
      ) {
        return handleScoutStatus(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'push' &&
        parts[2] === 'dispatch' &&
        req.method === 'POST'
      ) {
        return handlePushDispatch(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'reach' &&
        parts[2] === 'push' &&
        parts[3] === 'relay-token' &&
        req.method === 'POST'
      ) {
        return handleReachRelayToken(req, env);
      }

      if (parts.length === 4 && parts[1] === 'reach' && parts[2] === 'pds' && req.method === 'POST') {
        if (env.PDS_ENABLED !== 'true') return json({ error: 'pds_disabled' }, { status: 503 });
        if (parts[3] === 'bridge-token') return handleMcpBridgeToken(req, env, ctx, true);
        if (parts[3] === 'identity') return handlePdsAction(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'reach' &&
        parts[2] === 'mcp' &&
        parts[3] === 'bridge-token' &&
        req.method === 'POST'
      ) {
        return handleMcpBridgeToken(req, env, ctx);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'reach' &&
        parts[2] === 'spl' &&
        parts[3] === 'credential' &&
        req.method === 'POST'
      ) {
        return handleSplReachCredential(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === '.well-known' &&
        parts[2] === 'jwks.json' &&
        req.method === 'GET'
      ) {
        return handleMcpBridgeJwks(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'backup' &&
        parts[2] === 'credentials' &&
        req.method === 'POST'
      ) {
        return handleBackupCredentials(req, env, ctx);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'services' &&
        parts[2] === 'backup' &&
        parts[3] === 'checkout' &&
        req.method === 'POST'
      ) {
        return handleSpbCheckout(req, env);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'services' &&
        parts[2] === 'backup' &&
        parts[3] === 'cancel' &&
        req.method === 'POST'
      ) {
        return handleBillingCancel(req, env, SPB_HOSTED_SERVICE);
      }

      if (
        parts.length === 4 &&
        parts[1] === 'services' &&
        parts[2] === 'backup' &&
        parts[3] === 'portal' &&
        req.method === 'POST'
      ) {
        return handleBillingPortal(req, env, SPB_HOSTED_SERVICE);
      }

      if (parts.length === 2 && parts[1] === 'billing' && req.method === 'GET') {
        return handleBilling(req, env);
      }

      if (url.pathname === CANCEL_CONTRACT_PATH && (req.method === 'GET' || req.method === 'POST')) {
        return handleCancelContractForm(req, env);
      }
      if (url.pathname === `${CANCEL_CONTRACT_PATH}/review` && req.method === 'POST') {
        return handleCancelContractReview(req, env);
      }
      if (url.pathname === `${CANCEL_CONTRACT_PATH}/confirm` && req.method === 'POST') {
        return handleCancelContractConfirm(req, env, ctx);
      }

      if (parts.length === 4 && parts[1] === 'billing' && parts[2] === 'withdraw') {
        if (req.method === 'GET') return handleWithdrawalPage(req, env, parts[3]);
        if (req.method === 'POST') return handleWithdrawalConfirm(req, env, ctx, parts[3]);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'billing' &&
        parts[2] === 'manage' &&
        req.method === 'POST'
      ) {
        return handleBillingManage(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'billing' &&
        parts[2] === 'checkout' &&
        req.method === 'POST'
      ) {
        return handleBillingCheckout(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'billing' &&
        parts[2] === 'cancel' &&
        req.method === 'POST'
      ) {
        return handleBillingCancel(req, env, SPL_HOSTED_SERVICE);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'billing' &&
        parts[2] === 'portal' &&
        req.method === 'POST'
      ) {
        return handleBillingPortal(req, env, SPL_HOSTED_SERVICE);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'billing' &&
        parts[2] === 'return' &&
        req.method === 'GET'
      ) {
        return handleBillingReturn(req, env);
      }

      if (
        parts.length === 3 &&
        parts[1] === 'stripe' &&
        parts[2] === 'webhook' &&
        req.method === 'POST'
      ) {
        return handleStripeWebhook(req, env, ctx);
      }

      if (url.pathname === '/admin/accounts' || url.pathname.startsWith('/admin/')) {
        return handleAdmin(req, env, url, ctx);
      }

      return html(renderNotFound(), { status: 404 });
    } catch (error) {
      console.error('account portal request failed');
      return html(renderServerError(), { status: 500 });
    }
}

// The purge targets bind to this entrypoint as ORIGINATOR to ask whether the
// portal originated a purge. It exposes that one method and no fetch, so a
// binding to it cannot reach any portal route.
export class OwnerPurgeOrigin extends WorkerEntrypoint {
  async originated(frame) {
    return { originated: await answerOrigin(this.env, frame) };
  }
}

export default {
  async fetch(req, env, ctx) {
    const isHead = req.method === 'HEAD';
    const url = new URL(req.url);
    const { locale, explicitSlug } = resolveRequestLocale(
      req.headers.get('Accept-Language'),
      url.searchParams.get('lang'),
    );
    return withRequestLocale({ locale, explicitSlug, url, method: req.method }, async () => {
      const response = await routeRequest(isHead ? new Request(req, { method: 'GET' }) : req, env, ctx);
      if (isHead) {
        await response.body?.cancel();
        return new Response(null, { status: response.status, statusText: response.statusText, headers: response.headers });
      }
      return response;
    });
  },
  async scheduled(event, env, ctx) {
    return english(async () => {
      if (event.cron === DELETION_CRON) {
        try {
          await runAccountDeletionCoordinator(env);
          await runSpbEraseJobs(env, ctx);
          await runWithdrawalRecovery(env, ctx);
          await runCancellationRecovery(env, ctx);
          await runSolstoneMeOrphanDnsSweep(env);
        } finally {
          // A retained repository has its own deadline, independent of the
          // old account's billing, DNS or service-purge reconciliation. So do
          // the records of purchases made without signing in.
          try {
            await sweepGuestPurchases(env, { ctx });
          } catch (error) {
            console.error(JSON.stringify({ event: 'guest_purchase_sweep_failed', error_type: error?.name || 'Error' }));
          }
          try {
            await runPasskeyRemovals(env);
          } catch (error) {
            console.error(JSON.stringify({ event: 'passkey_removal', step: 'run_failed', error_type: error?.name || 'Error' }));
          }
          await sweepClosureBackups(env);
        }
      } else if (event.cron === SWEEP_CRON) {
        await runSpbLapseSweep(env, ctx);
      } else if (event.cron === RENEWAL_NOTICE_CRON) {
        await runRenewalReminders(env);
      } else {
        await runRetention(env);
      }
    });
  },
};

async function informationMenu(req, env) {
  const now = Date.now();
  const session = await getValidSession(req, env, now);
  return session ? loadMenuContext(env, session.account_id, now) : null;
}

async function handleServicesCatalog(req, env, session) {
  const now = Date.now();
  const [menu, hasPasskey, entitlement, spbEntitlement, sppEntitlement, smeEntitlement] = await Promise.all([
    loadMenuContext(env, session.account_id, now),
    hasAnyActivePasskey(env.DB, session.account_id),
    getEntitlement(env.DB, { accountId: session.account_id, service: SPL_HOSTED_SERVICE }),
    getEntitlement(env.DB, { accountId: session.account_id, service: SPB_HOSTED_SERVICE }),
    getEntitlement(env.DB, { accountId: session.account_id, service: SPP_HOSTED_SERVICE }),
    getEntitlement(env.DB, { accountId: session.account_id, service: SME_HOSTED_SERVICE }),
  ]);
  const networkActive = entitlement?.status === 'active' || entitlement?.status === 'past_due';
  const backupActive = isSpbEntitledToServe(spbEntitlement, Math.floor(now / 1000), env);
  const sppActive = isSppEntitledToServe(sppEntitlement, Math.floor(now / 1000), env);
  const smeActive = isSmeEntitledToServe(smeEntitlement, Math.floor(now / 1000), env);
  return html(renderServicesCatalog({
    signedIn: true,
    welcome: !hasPasskey,
    welcomeTag: !hasPasskey ? await hashKey('passkey-offer', session.id_hash, env) : '',
    menu, networkActive, backupActive, sppActive,
    smeOnSale: smeOnSale(env), smeActive, sppOnSale: sppOnSale(env),
    splRetired: splSalesRetired(env),
  }), { headers: { 'Cache-Control': 'no-store' } });
}

function signinForm(env, csrf, resume, noCode) {
  const subhead = supportSignInPrompt(resume?.path);
  return html(renderLanding(env.TURNSTILE_SITE_KEY, csrf, resume || {}, subhead || undefined, noCode), {
    headers: NOINDEX,
  });
}

async function handleSigninStart(req, env, reclaim = false) {
  // Sign-in contract invariants for /signin/start:
  //   1. CSRF synchronizer token verified before any other work.
  //   2. NEVER read account_emails before mint/send (no enumeration).
  //   3. Four sign-in hash calls run before every token-admitted branch return.
  //   4. Rate buckets bumped BEFORE OTP write.
  //   5. OTP row written on every admit, regardless of whether an account exists for the email.
  //   6. NO Set-Cookie under any branch.
  //   7. Only a request that sent a code goes to the code page. The rest say why, and the reason
  //      never depends on whether the address has a sign-in (it follows from 2).
  const form = await readForm(req);
  const csrf = await csrfToken(env);
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', csrf)) {
    return html(renderForbidden(), { status: 403 });
  }

  const emailTyped = (form.get('email')?.toString() || '').trim();
  const emailLower = emailTyped.toLowerCase();
  const turnstileToken = form.get('cf-turnstile-response')?.toString() || '';
  const nowMs = Date.now();
  const ip = getClientIp(req);
  const code = generateOtp();
  const turnstileOk = await verifyTurnstile(env, turnstileToken, ip);
  const codeHash = await hashWithPepper(code, env);
  const emailLowerHash = await hashWithPepper(emailLower, env);
  const ipBucketKey = await hashKey(rateBucketFamily('signin_ip').scope, ip, env);
  const emailBucketKey = await hashKey(rateBucketFamily('signin_email').scope, emailLower, env);
  const emailOk = isValidEmail(emailLower);
  const resume = await validResumeFromForm(form, env);
  const carries = resumeCarriesProof(resume?.queryString);
  const verifyPath = reclaim ? '/backup/reclaim/verify' : '/signin/verify';
  const verifyLocation = withResume(`${verifyPath}?email=${encodeURIComponent(emailLower)}`, resume);
  // Shown in this response, not by a redirect: the form loads Turnstile's script, which reads the
  // page's URL, so the email stays out of it.
  const noCode = (reason, { earlierCodeWorks = false } = {}) => {
    const message = {
      noCode: reason,
      email: emailTyped.slice(0, 254),
      codeHref: earlierCodeWorks && emailOk ? verifyLocation : '',
    };
    return applyProofHeaders(
      reclaim ? backupReclaimForm(env, csrf, message) : signinForm(env, csrf, resume, message), carries
    );
  };

  if (!turnstileOk) return noCode('check', { earlierCodeWorks: true });
  if (!emailOk) return noCode('address');
  if (env.EMAIL_PATH_DISABLED === 'true') return noCode('notSent');

  const ipCount = await bumpRateBucket(env.DB, ipBucketKey, HOUR_MS, nowMs);
  if (ipCount > IP_HOUR_LIMIT) return noCode('networkLimit', { earlierCodeWorks: true });

  const emailCount = await bumpRateBucket(env.DB, emailBucketKey, DAY_MS, nowMs);
  if (emailCount > EMAIL_DAY_LIMIT) return noCode('addressLimit', { earlierCodeWorks: true });

  await upsertOtp(env.DB, { emailLowerHash, codeHash, nowMs, ttlMs: OTP_TTL_MS });
  try {
    await sendOtpEmail({ env, address: emailLower, code });
  } catch {
    console.error('otp_send_failed');
    await deleteOtp(env.DB, { emailLowerHash, codeHash });
    return noCode('notSent');
  }

  return applyProofHeaders(redirect(verifyLocation), carries);
}

async function handleSigninVerifyGet(req, env, reclaim = false) {
  const url = new URL(req.url);
  const emailLower = (url.searchParams.get('email') || '').trim().toLowerCase();
  const email = isValidEmail(emailLower) ? emailLower : '';
  const csrf = await csrfToken(env);
  const resume = await validResumeFromParams(url.searchParams, env);
  const response = html(renderVerify({ reclaim,
    email,
    error: null,
    csrf,
    next: resume?.next || '',
    nextSig: resume?.nextSig || '',
  }), {
    // This page's URL carries the email, and its links lead to the form that loads Turnstile's
    // script, which reads the referrer.
    headers: { 'Referrer-Policy': 'no-referrer' },
  });
  return applyProofHeaders(response, resumeCarriesProof(resume?.queryString));
}

async function handleSigninVerifyPost(req, env, reclaim = false) {
  // Sign-in contract invariants for /signin/verify:
  //   1. CSRF synchronizer token verified before any other work.
  //   2. Success uses atomic UPDATE ... RETURNING; misses use a second UPDATE for attempts.
  //   3. Failure responses never reveal account presence.
  //   4. NO PII in logs.
  //   5. Session-cookie format remains unchanged.
  const form = await readForm(req);
  const csrf = await csrfToken(env);
  if (!timingSafeEqual(form.get('csrf')?.toString() || '', csrf)) {
    return html(renderForbidden(), { status: 403 });
  }

  const rawEmail = form.get('email')?.toString() || '';
  const emailForEcho = rawEmail.trim();
  const emailLower = emailForEcho.toLowerCase();
  const code = normalizeCode(form.get('code')?.toString() || '');
  const emailOk = isValidEmail(emailLower);
  const codeOk = /^\d{6}$/.test(code);
  const renderEmail = emailOk ? emailLower : '';
  const resume = await validResumeFromForm(form, env);
  const carries = resumeCarriesProof(resume?.queryString);

  if (!emailOk || !codeOk) {
    const response = html(renderVerify({ reclaim,
      email: renderEmail,
      emailInputValue: emailOk ? '' : emailForEcho,
      error: verifyError(),
      csrf,
      next: resume?.next || '',
      nextSig: resume?.nextSig || '',
    }));
    return applyProofHeaders(response, carries);
  }

  const nowMs = Date.now();
  const codeHash = await hashWithPepper(code, env);
  const emailLowerHash = await hashWithPepper(emailLower, env);
  const matched = await matchOtp(env.DB, { emailLowerHash, codeHash, nowMs });

  if (!matched) {
    await bumpOtpAttempts(env.DB, { emailLowerHash, nowMs, maxAttempts: OTP_MAX_ATTEMPTS });
    const response = html(renderVerify({ reclaim,
      email: emailLower,
      error: verifyError(),
      csrf,
      next: resume?.next || '',
      nextSig: resume?.nextSig || '',
    }));
    return applyProofHeaders(response, carries);
  }

  if (reclaim) {
    return redirect('/backup/reclaim', 303, { 'Cache-Control': 'no-store',
      'Set-Cookie': await reclaimProofCookie(env, emailLowerHash, nowMs) });
  }

  // Only a confirmed address names a sign-in. One that was added and never confirmed does not.
  const row = await findEmailEligibilityByHash(env.DB, emailLowerHash);
  const existing = row?.verified_at != null ? row : null;
  const isNew = !existing;
  if (isNew && env.SIGNUP_DISABLED === 'true') {
    console.warn(JSON.stringify({
      event: 'signup_disabled_rejection',
      email_lower_hash_prefix: emailLowerHash.slice(0, 12),
      ts: nowMs,
    }));
    const response = html(renderVerify({ reclaim,
      email: emailLower,
      error: verifyError(),
      csrf,
      next: resume?.next || '',
      nextSig: resume?.nextSig || '',
    }));
    return applyProofHeaders(response, carries);
  }
  const accountId = existing
    ? existing.account_id
    : (await createAccountWithEmail(env.DB, {
        addressEncrypted: await encryptEmail(emailLower, env),
        addressLowerHash: emailLowerHash,
        nowMs,
      })).accountId;
  // During the safety period a fresh sign-in is how an owner who lost the
  // original session reaches cancellation. getValidSession confines that
  // session to the deletion routes and export, and cancelling still needs its
  // own fresh proof. Past the deadline, sign-in stays refused.
  const deletion = await getActiveDeletionForAccount(env.DB, accountId);
  if (deletion && !deletionIsCancellable(deletion, nowMs)) {
    const response = html(renderVerify({ reclaim, email: emailLower, error: verifyError(), csrf, next: resume?.next || '', nextSig: resume?.nextSig || '' }));
    return applyProofHeaders(response, carries);
  }
  await updateAccountLastSignin(env.DB, accountId, nowMs);

  const sessionToken = generateSessionToken();
  const idHash = await hashWithPepper(sessionToken, env);
  await createSession(env.DB, { idHash, accountId, nowMs });
  if (deletion) {
    return redirect('/account/delete', 303, { 'Set-Cookie': sessionCookie(sessionToken), 'Cache-Control': 'no-store' });
  }
  // The OTP just verified is live proof of email control; seed a
  // credential-change proof from it so a first-run passkey enrollment (the
  // welcome panel, seconds from here) needs no second code.
  await seedCredentialChangeProofFromSignIn(env, { accountId, sessionIdHash: idHash, nowMs });
  const location = resume ? `${resume.path}${resume.queryString}` : (isNew ? '/?welcome=1' : '/');
  const response = redirect(location, 303, {
    'Set-Cookie': sessionCookie(sessionToken),
  });
  return applyProofHeaders(response, carries);
}

export function isValidEmail(value) {
  return /.+@.+\..+/.test(value);
}

export function forbidden() {
  return new Response(null, { status: 403, headers: SECURITY_HEADERS });
}
