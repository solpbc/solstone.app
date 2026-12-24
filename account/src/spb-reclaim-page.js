import { renderBackupReclaimPage } from './html.js';
import { csrfToken, html } from './index.js';
import { reclaimApi } from './spb-closure.js';

const NO_STORE = { 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex', 'Referrer-Policy': 'no-referrer' };

// The page is public and works signed out. Which state it shows comes from the same
// recovery-only check the JSON routes use: the list when the email was just confirmed,
// otherwise the email step. Nothing here reads or sets an ordinary sign-in.
export async function handleBackupReclaimPage(req, env, nowMs = Date.now()) {
  const url = new URL(req.url);
  const optionsReq = new Request(new URL('/backup/reclaim/options', url.origin), {
    method: 'GET',
    headers: { Cookie: req.headers.get('Cookie') || '' },
  });
  let state = 'signin';
  let backups = [];
  if (!url.searchParams.has('confirm')) {
    try {
      const res = await reclaimApi(optionsReq, env, nowMs);
      if (res.status === 200) {
        const body = await res.json();
        backups = Array.isArray(body?.backups) ? body.backups : [];
        state = 'list';
      } else if (res.status !== 401) {
        state = 'unavailable';
      }
    } catch {
      state = 'unavailable';
    }
  }
  if (state === 'signin') return backupReclaimForm(env, await csrfToken(env));
  return html(renderBackupReclaimPage({ state, backups }), { headers: NO_STORE });
}

export function backupReclaimForm(env, csrf, noCode = {}) {
  return html(renderBackupReclaimPage({
    csrf,
    turnstileSiteKey: env.TURNSTILE_SITE_KEY || '',
    ...noCode,
  }), { headers: NO_STORE });
}
