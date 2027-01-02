// The pages for an owner who can't use any passkey on their sign-in. passkey-removal.js holds the
// rules. With the feature off none of this exists: every path here is a 404.
import { accountLocale, appendExplicitLang, htmlText, joinSentences, t } from '../../i18n/account.mjs';

import { requireFreshCredentialChangeProof } from './credential-change.js';
import { CREDENTIAL_CHANGE_PURPOSE, listAccountEmails, listPasskeyCredentialsForAccount } from './db.js';
import { startEmailProof, strictDeletionOriginAllowed, verifyEmailProof } from './deletion.js';
import {
  BACK_SVG, codePattern, credentialChangePasskeyScript, esc, escAttr, IC_PASSKEY_SVG, layout, LOST_PASSKEY_PATH,
  markedText, topbar,
} from './html.js';
import { forbidden } from './index.js';
import { askForPasskeyRemoval, passkeyRemovalOn } from './passkey-removal.js';
import { loadMenuContext, noStore, passkeyViewRow, requireSignedInSession, signedInHtml, signedInRedirect } from './settings.js';
import { formatMomentUtc } from './withdrawal-rules.js';

// Its own path, because coming back from sign-in keeps only the path, and a stopped request still
// held would otherwise take its place.
export const LOST_PASSKEY_ASK_PATH = `${LOST_PASSKEY_PATH}/ask`;

const BOLD = ['<strong>', '</strong>'];
const text = (name) => htmlText(`account.lostpasskey.${name}`);
const marked = (name, tags, values) => markedText(`account.lostpasskey.${name}`, tags, values);
const moment = (ms) => formatMomentUtc(ms / 1000, accountLocale());

const ROUTES = {
  [`GET ${LOST_PASSKEY_PATH}`]: showRequest,
  [`GET ${LOST_PASSKEY_ASK_PATH}`]: showAsk,
  [`POST ${LOST_PASSKEY_ASK_PATH}`]: ask,
  [`POST ${LOST_PASSKEY_PATH}/code`]: sendCode,
  [`POST ${LOST_PASSKEY_PATH}/verify`]: verifyCode,
};

export async function handleLostPasskeyRoute(req, env, url) {
  const route = `${req.method} ${url.pathname}`;
  if (!Object.hasOwn(ROUTES, route) || !passkeyRemovalOn(env)) return null;
  if (req.method === 'POST' && !strictDeletionOriginAllowed(req)) return noStore(forbidden());
  const guard = await requireSignedInSession(req, env);
  if (guard instanceof Response) return guard;
  const { session, nowMs } = guard;
  return ROUTES[route](req, env, {
    accountId: session.account_id, sessionIdHash: session.id_hash, nowMs,
  });
}

async function load(env, { accountId, nowMs }) {
  const [menu, passkeys] = await Promise.all([
    loadMenuContext(env, accountId, nowMs),
    listPasskeyCredentialsForAccount(env.DB, accountId),
  ]);
  return { menu, passkeys: passkeys.map((row) => passkeyViewRow(row, nowMs)) };
}

// The open request, the stopped one, or that there is nothing to remove. Otherwise, asking.
async function showRequest(req, env, owner) {
  const { menu, passkeys } = await load(env, owner);
  const removal = menu.passkeyRemoval;
  if (removal.state === 'open') return signedInHtml(renderWait({ menu, removal }));
  if (removal.state === 'stopped') return signedInHtml(renderStopped({ menu, passkeys, removesAt: removal.removesAt }));
  if (!passkeys.length) return signedInHtml(renderNoPasskeys({ menu }));
  return signedInRedirect(LOST_PASSKEY_ASK_PATH);
}

async function showAsk(req, env, owner) {
  const { menu, passkeys } = await load(env, owner);
  if (!menu.passkeyRemoval.canAsk) return signedInRedirect(LOST_PASSKEY_PATH);
  const fresh = await requireFreshCredentialChangeProof(env, owner);
  return signedInHtml(fresh.otpVerified
    ? renderReady({ menu, passkeys })
    : renderCode({ menu, ...await codeAddress(env, owner) }));
}

async function ask(req, env, owner) {
  const { reason } = await askForPasskeyRemoval(env, owner);
  if (reason === 'needs_code') return signedInRedirect(LOST_PASSKEY_ASK_PATH);
  if (!['passkey_used', 'too_many_asks', 'notice_failed', 'not_saved'].includes(reason)) {
    return signedInRedirect(LOST_PASSKEY_PATH);
  }
  const { menu, passkeys } = await load(env, owner);
  // A save can work and still report an error, or another tab may have asked. Look before saying
  // that nothing has started.
  if (menu.passkeyRemoval.state === 'open') return signedInRedirect(LOST_PASSKEY_PATH);
  if (reason === 'passkey_used') return signedInHtml(renderStopped({ menu, passkeys }));
  return signedInHtml(renderReady({ menu, passkeys, failed: reason }), { status: reason === 'too_many_asks' ? 429 : 500 });
}

async function sendCode(req, env, owner) {
  let problem = '';
  let status = 200;
  try {
    await startEmailProof(env, { ...owner, purpose: CREDENTIAL_CHANGE_PURPOSE, ip: requestIp(req) });
  } catch (error) {
    const limited = error?.message === 'proof_rate_limited';
    problem = limited ? text('toomanytries') : htmlText('account.export.emailverificationcouldntstart');
    status = limited ? 429 : 500;
    if (!limited) console.error('lost passkey email verification could not start');
  }
  const { menu } = await load(env, owner);
  return signedInHtml(renderCode({ menu, ...await codeAddress(env, owner), sent: !problem, problem }), { status });
}

async function verifyCode(req, env, owner) {
  const form = await req.formData().catch(() => null);
  let limited = false;
  try {
    const result = await verifyEmailProof(env, {
      ...owner, purpose: CREDENTIAL_CHANGE_PURPOSE, code: form?.get('code')?.toString() || '', ip: requestIp(req),
    });
    if (result.ok) return signedInRedirect(LOST_PASSKEY_ASK_PATH);
  } catch (error) {
    if (error?.message !== 'proof_rate_limited') throw error;
    limited = true;
  }
  const { menu } = await load(env, owner);
  return signedInHtml(renderCode({
    menu, ...await codeAddress(env, owner), ...(limited ? { problem: text('toomanytries') } : { refused: true }),
  }), { status: limited ? 429 : 400 });
}

// Whether the sign-in has a second address that could be read instead.
async function codeAddress(env, { accountId }) {
  const verified = (await listAccountEmails(env.DB, accountId)).filter((row) => row.verified_at != null);
  return { another: verified.length > 1 };
}

function requestIp(req) {
  return req.headers.get('CF-Connecting-IP') || req.headers.get('x-forwarded-for') || 'unknown';
}

function page({ menu, title, body }) {
  return layout({
    title,
    body: `${topbar(menu)}
<a class="back" href="/sign-in">${BACK_SVG} ${htmlText('account.passkeys.yoursignin')}</a>
<h1>${esc(title)}</h1>
${body}`,
  });
}

// The page that says what became of a request does not repeat it above itself.
const withoutNotice = (menu) => ({ ...menu, passkeyRemoval: null });

function problemBox(title, paragraphs) {
  return `<div class="error" role="alert" tabindex="-1"><h2>${title}</h2>${paragraphs.map((one, index) => `<p${index === paragraphs.length - 1 ? ' style="margin-bottom:0"' : ''}>${one}</p>`).join('')}</div>`;
}

function passkeyList(passkeys) {
  return passkeys.length ? `<div class="group">${passkeys.map((row) => `<div class="row" style="cursor:default">${IC_PASSKEY_SVG}<div class="body"><div class="title">${esc(row.name)}</div><div class="desc">${esc(row.addedText)} · ${esc(row.lastUsedText)}</div></div></div>`).join('')}</div>` : '';
}

function renderCode({ menu, another, sent = false, refused = false, problem = '' }) {
  const email = { email: menu.email ?? '' };
  const enter = sent || refused;
  const top = problem ? problemBox(htmlText('account.deletion.thereisproblem'), [problem])
    : refused ? problemBox(htmlText('account.deletion.thereisproblem'), [`<a href="#lost-passkey-code">${htmlText('account.portal.thatcodedidntworktryagain')}</a>`])
      : sent ? `<p class="notice" aria-live="polite">${htmlText('account.deletion.codesent')}</p>`
        : `<p class="lead">${text('lead')}</p>`;
  const form = enter
    ? `<div class="card"><form method="post" action="${LOST_PASSKEY_PATH}/verify">
<p>${marked('codeenter', BOLD, email)}</p>
<div class="field">
  <label for="lost-passkey-code">${htmlText('account.portal.n6digitcode')}</label>
  <p class="hint" id="lost-passkey-code-hint">${htmlText('account.portal.thecodeexpiresin10minutes')}</p>
  <input id="lost-passkey-code" name="code" type="text" inputmode="numeric" autocomplete="one-time-code" pattern="${codePattern}" required ${refused ? 'aria-invalid="true" aria-describedby="lost-passkey-code-hint lost-passkey-code-error"' : 'aria-describedby="lost-passkey-code-hint"'}>
  ${refused ? `<p class="error" id="lost-passkey-code-error">${htmlText('account.portal.thatcodedidntworktryagain')}</p>` : ''}
</div>
<div class="btn-row"><button class="btn primary" type="submit">${htmlText('account.portal.verifycode')}</button><button class="btn secondary" type="submit" formaction="${escAttr(appendExplicitLang(`${LOST_PASSKEY_PATH}/code`))}" formnovalidate>${text('codeagain')}</button></div>
</form></div>`
    : `<div class="card"><p>${marked('codeintro', BOLD, email)}</p>
<form method="post" action="${LOST_PASSKEY_PATH}/code"><button class="btn primary" type="submit">${htmlText('account.deletion.sendcode')}</button></form></div>`;
  return page({
    menu,
    title: t('account.lostpasskey.title'),
    body: `${top}
${form}${another ? `
<div class="card"><h2>${text('otheremailtitle')}</h2><p>${text('otheremail')}</p>
<form method="post" action="/signout"><input type="hidden" name="next" value="${LOST_PASSKEY_ASK_PATH}"><button class="btn secondary" type="submit">${text('otheremailbutton')}</button></form></div>` : ''}`,
  });
}

function renderReady({ menu, passkeys, failed = '' }) {
  const why = {
    notice_failed: [text('nothingsend'), text('nothinghelp')],
    not_saved: [text('nothingsave'), text('nothinghelp')],
    too_many_asks: [text('nothinglimit')],
  }[failed];
  return page({
    menu,
    title: t('account.lostpasskey.title'),
    body: `${why ? problemBox(text('nothingtitle'), why) : ''}
<p class="lead">${text('checkfirst')}</p>
${passkeyList(passkeys)}${failed === 'too_many_asks' ? '' : `
<div class="card" style="margin-top:16px"><h2>${text('asktitle')}</h2><p>${text('askwhat')}</p><p>${text('asksafe')}</p>
<form method="post" action="${LOST_PASSKEY_ASK_PATH}" data-once><button class="btn primary" type="submit">${text('askbutton')}</button></form></div>
<script>(function(){var f=document.querySelector('[data-once]'),b=f.querySelector('button');f.addEventListener('submit',function(){b.disabled=true});addEventListener('pageshow',function(){b.disabled=false})})();</script>`}`,
  });
}

function renderWait({ menu, removal }) {
  return page({
    menu: withoutNotice(menu),
    title: t('account.lostpasskey.waittitle'),
    body: `<p class="notice" style="margin-top:10px">${marked('waitwhen', BOLD, { when: moment(removal.removesAt) })}</p>
<p class="lead">${marked('waitasked', [], { asked: moment(removal.requestedAt) })}</p>${removal.heldUp ? `
<p class="lead">${text('waitlate')}</p>` : ''}
<div class="card"><h2>${text('waitusetitle')}</h2><p>${text('waituse')}</p>
<p class="notice" aria-live="polite" id="credential-change-passkey-status"></p>
<button class="btn primary" type="button" data-credential-change-passkey data-passkey-enough data-next="${escAttr(appendExplicitLang(LOST_PASSKEY_PATH))}">${htmlText('account.deletion.useyourpasskey')}</button></div>
<div class="card"><h2>${text('waitstrangertitle')}</h2><p>${text('waitstranger')}</p><p>${text('waitstrangernokey')}</p>
<a class="btn secondary" href="/sign-in/sessions">${text('waitsessions')}</a></div>
${credentialChangePasskeyScript()}`,
  });
}

// With no removesAt, a passkey was used while the first emails were going out, so no date was saved.
function renderStopped({ menu, passkeys, removesAt = null }) {
  const was = removesAt === null ? '' : marked('stoppedwas', BOLD, { when: moment(removesAt) });
  return page({
    menu: withoutNotice(menu),
    title: t('account.lostpasskey.stoppedtitle'),
    body: `<p class="lead">${joinSentences(was, text('stoppedlead'))}</p>
${passkeyList(passkeys)}
<div class="card" style="margin-top:16px"><h2>${text('stoppednotyoutitle')}</h2><p>${text('stoppedused')}</p><p>${text('stoppedasked')}</p><p>${text('stoppedeither')}</p>
<a class="btn secondary" href="/sign-in/sessions">${text('waitsessions')}</a></div>${passkeys.length ? `
<div class="card"><h2>${text('stoppedagaintitle')}</h2><p>${text('stoppedagain')}</p><a class="btn secondary" href="${LOST_PASSKEY_ASK_PATH}">${text('stoppedagainbutton')}</a></div>` : ''}`,
  });
}

function renderNoPasskeys({ menu }) {
  return page({
    menu,
    title: t('account.lostpasskey.title'),
    body: `<p class="lead">${marked('none', BOLD, { email: menu.email ?? '' })}</p>
<a class="btn secondary" href="/sign-in/passkeys">${htmlText('account.passkey.addpasskey')}</a>`,
  });
}
