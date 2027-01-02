import {
  accountLocale,
  cancelLocale, checkoutLocale, contractLabels, contractService, englishNoticeId, fillLabels, withCancel, withCheckout,
  appendExplicitLang,
  attrText,
  countText,
  english,
  explicitLocaleSlug,
  formatPlanPrice,
  fullStop,
  htmlLang,
  htmlText,
  isUnsafePathname,
  joinSentences,
  linkedSentence,
  localeAutonym,
  localeDir,
  nextSentence,
  pickerLocales,
  PORTAL_ORIGIN,
  requestMethod,
  requestUrl,
  scriptText,
  SOURCE_LOCALE,
  t,
  termsText,
  termsTranslated,
  usdSign,
  withdrawalLocale,
  withWithdrawal,
  tPlain,
} from '../../i18n/account.mjs';
import { privacySlug, withPrivacyLanguage } from '../../i18n/privacy.mjs';

const enT = (id, values) => english(() => t(id, values));

// Page renderers for the served portal.css design system and same-origin brand assets.

import { PORTAL_CSS_HREF, SUNARC_JS_SRC } from './assets.js';
import { backupEraseJs } from './inline/backup-erase.js';
import { backupReclaimJs } from './inline/backup-reclaim.js';
import { enrollJs } from './inline/passkey-enroll.js';
import { codeRequestJs } from './inline/code-request.js';
import { landingJs } from './inline/passkey-landing.js';
import { clearSupportDraftJs, supportDraftJs } from './inline/support-draft.js';
import { SME_SERVICE_PATH } from './sme-service.js';
import { SPP_SERVICE_PATH } from './spp-service.js';
import { keyFactsLines, keyFactsPlanLines, keyFactsSharedLines } from './rules-words.js';
import { lastServiceSeconds, formatMomentUtc, withdrawalDate, withdrawalInterval, withdrawalService } from './withdrawal-rules.js';

// The cancel function's path, as cancel-contract.js serves it.
const CANCEL_CONTRACT_PATH_HTML = '/billing/cancel-contract';

export function verifyError() {
  return t('account.portal.thatcodedidntworktryagain');
}
const MARK_SVG = '<svg class="mark" viewBox="2.5 2.5 27 27" role="img" aria-label="solstone"><path fill="#FFCC33" d="M16 2.5 Q17.057687783 5.007810543 18.589661566 7.257449068 A9.118033989 9.118033989 0 0 0 13.410338434 7.257449068 Q14.942312217 5.007810543 16 2.5 Z M23.935100906 5.078270576 Q23.316734245 7.728825204 23.233822722 10.449292599 A9.118033989 9.118033989 0 0 0 19.043662288 7.404962845 Q21.605359462 6.485438643 23.935100906 5.078270576 Z M28.83926297 11.828270576 Q26.781036911 13.609147511 25.114909466 15.761317696 A9.118033989 9.118033989 0 0 0 23.514410599 10.83548868 Q26.127349912 11.597305794 28.83926297 11.828270576 Z M28.83926297 20.171729424 Q26.127349912 20.402694206 23.514410599 21.16451132 A9.118033989 9.118033989 0 0 0 25.114909466 16.238682304 Q26.781036911 18.390852489 28.83926297 20.171729424 Z M23.935100906 26.921729424 Q21.605359462 25.514561357 19.043662288 24.595037155 A9.118033989 9.118033989 0 0 0 23.233822722 21.550707401 Q23.316734245 24.271174796 23.935100906 26.921729424 Z M16 29.5 Q14.942312217 26.992189457 13.410338434 24.742550932 A9.118033989 9.118033989 0 0 0 18.589661566 24.742550932 Q17.057687783 26.992189457 16 29.5 Z M8.064899094 26.921729424 Q8.683265755 24.271174796 8.766177278 21.550707401 A9.118033989 9.118033989 0 0 0 12.956337712 24.595037155 Q10.394640538 25.514561357 8.064899094 26.921729424 Z M3.16073703 20.171729424 Q5.218963089 18.390852489 6.885090534 16.238682304 A9.118033989 9.118033989 0 0 0 8.485589401 21.16451132 Q5.872650088 20.402694206 3.16073703 20.171729424 Z M3.16073703 11.828270576 Q5.872650088 11.597305794 8.485589401 10.83548868 A9.118033989 9.118033989 0 0 0 6.885090534 15.761317696 Q5.218963089 13.609147511 3.16073703 11.828270576 Z M8.064899094 5.078270576 Q10.394640538 6.485438643 12.956337712 7.404962845 A9.118033989 9.118033989 0 0 0 8.766177278 10.449292599 Q8.683265755 7.728825204 8.064899094 5.078270576 Z"/><circle cx="16" cy="16" r="6.5" fill="none" stroke="#E8913A" stroke-width="1.736067977"/></svg>'
const CHEVRON_SVG = '<svg class="chevron" viewBox="0 0 8 14" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M1 1l6 6-6 6"/></svg>';
const CARET_SVG = '<svg class="caret" viewBox="0 0 11 7" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M1 1l4.5 4.5L10 1"/></svg>';
const EXT_SVG = '<svg class="ext" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"><path d="M3 9l6-6M5 3h4v4"/></svg>';
export const BACK_SVG = '<svg viewBox="0 0 8 14" width="7" height="12" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M7 1L1 7l6 6"/></svg>';
const IC_SCOUT_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="8.5" r="4"/><path d="M10.8 11.2 19 19.4M16.4 16.8l1.8-1.8M18.6 19l1.8-1.8"/></svg>';
const IC_PUSH_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M6 9.5a6 6 0 1 1 12 0c0 4.5 2 5.5 2 5.5H4s2-1 2-5.5Z"/><path d="M10 18.5a2 2 0 0 0 4 0"/></svg>';
const IC_SUPPORT_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4 5.5h16v10H8.5L4 19z"/><path d="M8 9.5h8M8 12.5h5"/></svg>';
const IC_NEWS_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M6 3.5h7l5 5V20a.5.5 0 0 1-.5.5h-11a.5.5 0 0 1-.5-.5V4a.5.5 0 0 1 .5-.5Z"/><path d="M13 3.5V8.5h5"/><path d="M9 13h6M9 16h4"/></svg>';
const IC_SESSION_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="8" r="3.4"/><path d="M5.5 20c0-3.4 3-6 6.5-6s6.5 2.6 6.5 6"/></svg>';
export const IC_PASSKEY_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="14" r="3.4"/><path d="M10.6 11.4 19 3M16 6l2 2M14 8l1.6 1.6"/></svg>';
const IC_EMAIL_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="5.5" width="18" height="13" rx="2.5"/><path d="M3.5 7.5 12 13l8.5-5.5"/></svg>';
const IC_EMPTY_DATA_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><ellipse cx="12" cy="6" rx="6.5" ry="3"/><path d="M5.5 6v8c0 1.7 2.9 3 6.5 3 .9 0 1.8-.1 2.6-.3"/><path d="M18.5 6v5.5"/><path d="M5.5 10c0 1.7 2.9 3 6.5 3 1.7 0 3.2-.3 4.4-.8"/><path d="M17 15l4 4M21 15l-4 4"/></svg>';
const IC_BILLING_SVG = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M6 3.5h12v17l-2-1.4-2 1.4-2-1.4-2 1.4-2-1.4-2 1.4z"/><path d="M9 8.5h6M9 11.5h6M9 14.5h3.5"/></svg>';
const IC_NET = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="2.4"/><circle cx="5" cy="6" r="2"/><circle cx="19" cy="6" r="2"/><circle cx="5" cy="18" r="2"/><circle cx="19" cy="18" r="2"/><path d="M6.6 7.4 10 10.4M17.4 7.4 14 10.4M6.6 16.6 10 13.6M17.4 16.6 14 13.6"/></svg>';
const IC_BACKUP = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><ellipse cx="12" cy="6" rx="7" ry="3"/><path d="M5 6v12c0 1.7 3.1 3 7 3s7-1.3 7-3V6"/><path d="M5 12c0 1.7 3.1 3 7 3s7-1.3 7-3"/></svg>';
const IC_VAULT = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><rect x="3.5" y="4.5" width="17" height="15" rx="2.5"/><circle cx="12" cy="12" r="3.2"/><path d="M12 12v3"/></svg>';
const IC_CHIP = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><rect x="7" y="7" width="10" height="10" rx="1.5"/><rect x="10.5" y="10.5" width="3" height="3"/><path d="M10 4v3M14 4v3M10 17v3M14 17v3M4 10h3M4 14h3M17 10h3M17 14h3"/></svg>';
const IC_GLOBE = '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.4 2.3 3.7 5.4 3.7 8.5S14.4 18.2 12 20.5C9.6 18.2 8.3 15.1 8.3 12S9.6 5.8 12 3.5Z"/></svg>';
const PICKER_GLOBE_SVG = '<svg class="lang-picker-globe" width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false"><circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.4 2.3 3.7 5.4 3.7 8.5S14.4 18.2 12 20.5C9.6 18.2 8.3 15.1 8.3 12S9.6 5.8 12 3.5Z"/></svg>';
// Opens the solstone app at the journal. Every solstone app answers exactly this address, with no
// slash after it. Without the app installed nothing happens, so the page never relies on it.
const JOURNAL_APP_LINK = 'solstone://journal';
const CHECK_SVG = '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="color:var(--orange-ink)"><circle cx="12" cy="12" r="9.5" stroke="currentColor"/><path d="M8 12.2l2.6 2.6L16 9" stroke="currentColor"/></svg>';
const scoutProgramCovenant = () => t('account.portal.confidentialprocessingnocontentisretainedno');
// The signed-in page lists every class the download carries (see handleTransparency), newest
// rows first and long histories shortened, so the lead claims kinds of record, not every row;
// support requests live on /support and the lead points there.
const transparencyLeadSignedIn = () => t('account.portal.thispagelistseverykindrecordsol');
const transparencyLeadDownload = () => t('account.portal.downloadbelowcarrieseachthemsupportrequests');
const transparencyLeadSignedOut = () => t('account.portal.onceyousigninthispagelists');
// Only what Article 8 and bylaws Article III commit sits under their sentence. What Stripe holds and
// the network address we keep are facts about this service, stated before it, never covenants.
const transparencyIntro = (lead) => `<p class="intro" style="margin-bottom:12px">${joinSentences(lead, htmlText('account.portal.weneverholdareadablecopyofyourjournalandwedont'))} <a href="https://solpbc.org/privacy#billing">${htmlText('account.portal.privacypolicy')}</a> ${htmlText('account.portal.sayswhoelsecanseethemthereandwhy')}</p>
<p class="intro">${htmlText('account.portal.noanalyticsnobehavioraldatanothirdpartytrackin')} <a href="https://solpbc.org/articles#s8-3">${htmlText('account.portal.article8ofourarticlesofincorporation')}</a> ${linkedSentence(htmlText('account.portal.restated20260501and'), `<a href="https://solpbc.org/bylaws#art-3">${htmlText('account.portal.articleiiiofthebylaws')}</a>`)}</p>`;

function brandbar() {
  return `<div class="brandbar">${MARK_SVG}<span class="wordmark">solstone</span></div>`;
}

// What is still in English, or '' where nothing is. Where the Terms are translated, the line stops
// naming them.
const englishNoticeText = () => {
  const id = englishNoticeId();
  return id === null ? '' : htmlText(id).replace('support.solstone.app', () => {
    const lang = explicitLocaleSlug();
    return `<a href="https://support.solstone.app/${lang ? '?lang=' + escAttr(lang) : ''}">support.solstone.app</a>`;
  });
};

// During an active deletion, a session only reaches /account/delete* and, while
// the hold is open, the export carve-out (getValidSession). Portal links that
// need an ordinary session would sign the owner out on arrival, so deletion
// pages leave out the footer links to /transparency and /support.
function portalEnglishNotice(style = 'margin:0 0 16px') {
  if (accountLocale() === 'en-US') return '';
  const text = englishNoticeText();
  return text ? `\n<p class="disclosure english-notice" style="${style}">${text}</p>` : '';
}

function languagePicker({ pickerHref = null } = {}) {
  const locales = pickerLocales();
  if (locales.length <= 1) return '';
  const method = requestMethod();
  if (method !== null && method !== 'GET' && method !== 'HEAD') return '';
  const url = pickerHref ? new URL(pickerHref, PORTAL_ORIGIN) : requestUrl();
  const pathname = url ? url.pathname : '/';
  if (isUnsafePathname(pathname)) return '';
  const baseParams = url ? new URLSearchParams(url.searchParams) : new URLSearchParams();
  baseParams.delete('lang');
  const buildHref = (slug) => {
    const params = new URLSearchParams(baseParams);
    if (slug) params.set('lang', slug);
    const query = params.toString();
    return query ? `${pathname}?${query}` : pathname;
  };
  const current = accountLocale();
  const currentLang = htmlLang(current);
  const currentAutonym = localeAutonym(current);
  const explicit = explicitLocaleSlug();
  const resetItem = explicit !== null
    ? `<li class="lang-picker-reset"><a href="${escAttr(buildHref(null))}" data-lang-choice>${htmlText('account.portal.language.browser')}</a></li>`
    : '';
  const items = locales.map((item) => {
    const active = item.locale === current ? ' aria-current="page"' : '';
    return `<li><a href="${escAttr(buildHref(item.slug))}" lang="${escAttr(item.htmlLang)}" dir="${escAttr(item.dir)}" data-lang-choice${active}>${esc(item.autonym)}</a></li>`;
  }).join('');
  return `<details class="lang-picker"><summary>${PICKER_GLOBE_SVG}<span class="sr-only">${htmlText('account.portal.language.label')}: </span><span lang="${escAttr(currentLang)}">${esc(currentAutonym)}</span></summary><nav aria-label="${attrText('account.portal.language.label')}"><ul>${resetItem}${items}</ul></nav></details>`;
}

function footer({ terms = false, deletionActive = false, showPicker = true, pickerHref = null } = {}) {
  const portalLinks = deletionActive ? '' : '<a href="/transparency">' + htmlText('account.deletion.datatransparency') + '</a><a href="/support">' + htmlText('account.portal.support') + '</a>';
  const picker = showPicker ? languagePicker({ pickerHref }) : '';
  const noticeText = !terms || !termsTranslated() || accountLocale() === 'en-US' ? '' : englishNoticeText();
  const notice = noticeText
    ? `<p class="footer-english-notice english-notice" style="flex:1 0 100%;margin:4px 0 0;color:var(--ink-faint);font-size:0.84rem">${noticeText}</p>`
    : '';
  return `<footer class="footer">${portalLinks}<a href="https://status.solstone.app">${htmlText('account.portal.servicestatus')}</a><a href="/terms">${htmlText('account.portal.terms')}</a><a href="https://solpbc.org/privacy">${htmlText('account.portal.howweearnyourtrust')} ${EXT_SVG}</a><a href="https://solstone.app">${htmlText('account.portal.solstoneapp')}</a>${picker}${notice}</footer>`;
}

// `deletion` is display context from loadDeletionMenuContext: present only while
// the account has an active deletion. The menu then offers only what that
// confined session can still open, and the wordmark is not a link to /, which
// would end the session.
// `passkeyRemoval` is what getPasskeyRemoval returns. While a request to remove every passkey is
// open, or a passkey has just stopped one, every signed-in page says so here.
export function topbar({ email = null, lastSignInAt = null, now = null, deletion = null, passkeyRemoval = null } = {}) {
  const trimmedEmail = typeof email === 'string' ? email.trim() : '';
  const hasEmail = trimmedEmail.length > 0;
  const avatar = hasEmail ? esc(trimmedEmail[0] || '·') : '·';
  const head = hasEmail
    ? `<div class="head"><div class="lbl">${htmlText('account.signin.signedinas')}</div><div class="who">${esc(trimmedEmail)}</div><div class="seen">${htmlText('account.portal.lastsignin')} ${esc(formatRelativeTime(lastSignInAt, now))}</div></div>`
    : '';
  const home = deletion
    ? `<span class="home">${MARK_SVG}<span class="wordmark">solstone</span></span>`
    : `<a class="home" href="/">${MARK_SVG}<span class="wordmark">solstone</span></a>`;
  const links = deletion
    ? `<a href="/account/delete">${htmlText('account.deletion.closingyoursignin')}</a>${deletion.exportAvailable ? '\n      <a href="/account/export">' + htmlText('account.transparency.downloadwhatsolpbcholds') + '</a>' : ''}`
    : `<a href="/">${htmlText('account.portal.home')}</a>
      <a href="/sign-in">${htmlText('account.transparency.managesignin')}</a>`;
  // <details> never closes on its own when focus or a tap lands elsewhere. pointerdown,
  // not click: iOS Safari fires no click on a tap over non-interactive content.
  return `<div class="topbar">
  ${home}
  <details class="usermenu">
    <summary aria-label="${attrText('account.portal.menu')}"><span class="avatar">${avatar}</span>${CARET_SVG}</summary>
    <div class="menu">
      ${head}
      ${links}
      <div class="sep"></div>
      <form method="post" action="/signout"><button class="mi signout" type="submit">${htmlText('account.signin.signout')}</button></form>
    </div>
  </details>
  <script>(function(){var m=document.currentScript.previousElementSibling;document.addEventListener('pointerdown',function(e){if(m.open&&!m.contains(e.target))m.open=false});document.addEventListener('keydown',function(e){if(e.key==='Escape'&&m.open){m.open=false;m.querySelector('summary').focus()}})})();</script>
</div>${deletion ? '' : passkeyRemovalNotice(passkeyRemoval)}`;
}

export const LOST_PASSKEY_PATH = '/sign-in/lost-passkey';

// A message with markup. [1], [2] and so on in it stand for the tags given; its values are plain text.
export function markedText(id, tags, values) {
  return esc(tPlain(id, values)).replaceAll(/\[(\d)\]/g, (_, index) => tags[index - 1] ?? '');
}

const LOST_PASSKEY_LINK = [`<a href="${LOST_PASSKEY_PATH}">`, '</a>'];

function passkeyRemovalNotice(removal) {
  if (removal?.state === 'open') {
    const when = formatMomentUtc(removal.removesAt / 1000, accountLocale());
    return `\n<p class="notice" data-passkey-removal style="margin-bottom:24px">${markedText('account.lostpasskey.banner', ['<strong>', '</strong>', ...LOST_PASSKEY_LINK], { when })}</p>`;
  }
  if (removal?.state === 'stopped') {
    return `\n<p class="notice" data-passkey-removal role="status" style="margin-bottom:24px">${markedText('account.lostpasskey.stopped', LOST_PASSKEY_LINK)}</p>`;
  }
  return '';
}

// The way in for an owner who can't use any passkey, under each step that asks for one.
function lostPasskeyPointer(menu) {
  return menu?.passkeyRemoval?.canAsk && !menu.deletion
    ? `<p class="hint" data-lost-passkey style="margin-top:14px">${markedText('account.lostpasskey.pointer', LOST_PASSKEY_LINK)}</p>\n`
    : '';
}

function brandlock() {
  return `<p class="brandlock"><span class="dot"></span>${htmlText('account.portal.yourjournalisalwaysprivateonlyyours')}</p>`;
}

function brandbarSignin(href = '/?signin') {
  return `<div class="topbar"><a class="home" href="/">${MARK_SVG}<span class="wordmark">solstone</span></a><a href="${escAttr(href)}" style="color:var(--orange-text-aa);font-weight:600;text-decoration:none">${htmlText('account.portal.signin')}</a></div>`;
}

function row(href, ic, title, desc, trail) {
  const body = desc ? `<div class="title">${title}</div><div class="desc">${desc}</div>` : `<div class="title">${title}</div>`;
  return `<a class="row" href="${href}">${ic}<div class="body">${body}</div><div class="trail">${trail}${CHEVRON_SVG}</div></a>`;
}

function pill(kind, label) {
  return `<span class="pill ${kind}"><span class="dot"></span>${label}</span>`;
}

// Mark English fallbacks until the reviewed translations are available.
function guidance(name, values) {
  const key = 'account.guidance.' + name;
  const text = t(key, values);
  const fallback = accountLocale() !== SOURCE_LOCALE && text.replace(/[\u2066-\u2069]/g, '') === enT(key, values);
  return fallback ? `<span lang="en">${esc(text)}</span>` : esc(text);
}

function scoutBenefits() {
  return `${guidance('scout')} <a href="/billing">${htmlText('account.billing.billing')}</a>`;
}

function beat(ic, t, d) {
  return `<div class="beat">${ic.replace('class="ic"', 'class="ic bi"')}<div><p class="bt">${t}</p><p class="bd">${d}</p></div></div>`;
}

export function layout({ title, body, afterMain = '', showFooter = true, showPicker = true, pickerHref = null, mainClass = '', deletionActive = false }) {
  const heading = body.search(/<h1[ >]/);
  const jump = heading > 0 ? `<a class="page-jump" href="#content">↓ ${esc(title)}</a>` : '';
  if (jump) body = body.slice(0, heading) + '<span id="content" tabindex="-1"></span>' + body.slice(heading);
  const page = `<!DOCTYPE html>
<html lang="${htmlLang()}" dir="${localeDir()}">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>${esc(title)}</title>
  <link rel="icon" type="image/svg+xml" href="/mark.svg">
  <link rel="icon" href="/favicon.ico" sizes="any">
  <link rel="apple-touch-icon" sizes="180x180" href="/apple-touch-icon.png">
  <link rel="manifest" href="/site.webmanifest">
  <meta property="og:image" content="https://services.solstone.app/og-image.png">
  <meta property="og:image:width" content="512">
  <meta property="og:image:height" content="512">
  <link rel="stylesheet" href="${PORTAL_CSS_HREF}">
</head>
<body>
  ${jump}
  <div class="sunarc" id="sunarc" aria-hidden="true">
    <div class="sunarc-twilight"></div>
    <div class="sunarc-glow"></div>
    <div class="sunarc-sun">${MARK_SVG}</div>
  </div>
  <main${mainClass ? ` class="${escAttr(mainClass)}"` : ''}>${body}${showFooter ? footer({ deletionActive, showPicker, pickerHref, terms: mainClass === 'terms' }) : ''}</main>
  ${afterMain}
  <script src="${SUNARC_JS_SRC}" defer></script>
</body>
</html>`;
  // Every privacy link on the page follows the reader's language where the policy is published in it.
  return withPrivacyLanguage(page, privacySlug(accountLocale(), explicitLocaleSlug()));
}

// Why no sign-in code was sent, by outcome. handleSigninStart decides every one of these without
// looking the address up, so none can say whether it has a sign-in.
const NO_CODE_MESSAGES = {
  check: 'account.signin.nocodecheck',
  address: 'account.signin.nocodeaddress',
  networkLimit: 'account.signin.nocodenetworklimit',
  addressLimit: 'account.signin.nocodeaddresslimit',
  notSent: 'account.signin.nocodenotsent',
};

// The email step both sign-in forms share. `noCode` names why the last request sent no code, and
// `codeHref` is the code page, offered when a code sent before it can still be good.
function codeRequestForm({ action, csrf, turnstileSiteKey, resumeHtml = '', autocomplete = 'email', noCode = '', email = '', codeHref = '' }) {
  const noCodeHtml = noCode
    ? `<p id="no-code" class="error">${htmlText(NO_CODE_MESSAGES[noCode])}</p>`
    : '';
  const codeLink = codeHref
    ? `\n<p class="disclosure">${linkedSentence(htmlText('account.signin.alreadyhaveacode'), `<a href="${escAttr(codeHref)}">${htmlText('account.signin.enterit')}</a>`)}</p>`
    : '';
  return `${noCodeHtml}
<div class="card">
  <form method="post" action="${action}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    ${resumeHtml}
    <label for="email">${htmlText('account.cancel.email')}</label>
    <input id="email" type="email" name="email" value="${escAttr(email)}" autocomplete="${autocomplete}" required placeholder="you@example.com" maxlength="254"${noCode ? ' aria-describedby="no-code" autofocus' : ''}>
    <div class="cf-turnstile" data-sitekey="${escAttr(turnstileSiteKey)}" data-theme="auto" data-callback="codeCheckDone" data-error-callback="codeCheckFailed" data-unsupported-callback="codeCheckFailed" data-before-interactive-callback="codeCheckAsking"></div>
    <div id="check-note" class="notice" role="alert"></div>
    <button class="btn primary block" type="submit">${htmlText('account.cancel.continue')}</button>
  </form>
</div>${codeLink}`;
}

// The first script defines what the widget calls, so it comes before Turnstile's.
function codeRequestScripts() {
  return `<script>${codeRequestJs()}</script>
<script src="https://challenges.cloudflare.com/turnstile/v0/api.js" async defer onerror="codeCheckFailed()"></script>`;
}

export function renderLanding(turnstileSiteKey, csrf, resume = {}, subhead = t('account.signin.signinmanageoptionalservicesyouve'), { noCode, email, codeHref } = {}) {
  const resumeHtml = resume.next && resume.nextSig
    ? `<input type="hidden" name="next" value="${escAttr(resume.next)}">
  <input type="hidden" name="next_sig" value="${escAttr(resume.nextSig)}">`
    : '';
  return layout({
    title: t('account.transparency.signinmanageyourservices'),
    body: `${brandbar()}
<h1>${htmlText('account.billing.yourservices')}</h1>
<p class="lead">${esc(subhead)}</p>
<div id="passkey-error" class="error" hidden></div>
${codeRequestForm({ action: '/signin/start', csrf, turnstileSiteKey, resumeHtml, autocomplete: 'email webauthn', noCode, email, codeHref })}
${resume.path === '/support' || resume.path?.startsWith('/support/') ? `<p class="disclosure"><a href="https://support.solstone.app/${explicitLocaleSlug() ? '?lang=' + escAttr(explicitLocaleSlug()) : ''}">support.solstone.app</a> · <a href="https://support.solstone.app/${explicitLocaleSlug() ? '?lang=' + escAttr(explicitLocaleSlug()) : ''}#send">${htmlText('account.support.openrequest')}</a></p>` : ''}
<p class="disclosure">${termsText('account.signin.bysigninginyouagreetothe.v2', ['<a href="/terms">', '</a>'])}</p>${termsTranslated() ? '' : portalEnglishNotice('margin-top:10px')}
<p class="disclosure"><a href="/backup/reclaim">${htmlText('account.reclaim.landinglink')}</a></p>`,
    afterMain: `<script>${supportDraftJs(resume.path === '/support' ? new URLSearchParams(resume.queryString).get('handoff') : null)}</script>
${codeRequestScripts()}<script>${landingJs()}</script>`,
  });
}

// The space is there because the emails show a code as "123 456", and owners paste it like that.
export const codePattern = '[0-9０-９\\s]*';
const filterCode = `<script>
(() => {
  const field = document.getElementById('code');
  function filter(event) {
    if (!event.isComposing) field.value = field.value.replace(/[^0-9０-９]/g, '').slice(0, 6);
  }
  field.addEventListener('input', filter);
  field.addEventListener('compositionend', filter);
})();
</script>`;

export function renderVerify({ reclaim = false, email = '', emailInputValue = '', error = '', csrf = '', next = '', nextSig = '' }) {
  const escapedEmail = esc(email);
  const errorHtml = error ? `<p class="error">${esc(error)}</p>` : '';
  const resumeHtml = next && nextSig
    ? `<input type="hidden" name="next" value="${escAttr(next)}">
  <input type="hidden" name="next_sig" value="${escAttr(nextSig)}">`
    : '';
  const emailFieldHtml = email
    ? `<input type="hidden" name="email" value="${escAttr(email)}">`
    : `<label for="verify-email">${htmlText('account.emails.email')}</label>
    <input id="verify-email" type="email" name="email" value="${escAttr(emailInputValue)}" required autocomplete="email" placeholder="you@example.com" maxlength="254">`;
  const newCodeHref = reclaim
    ? '/backup/reclaim?confirm'
    : `/?signin${next && nextSig ? `&next=${encodeURIComponent(next)}&next_sig=${encodeURIComponent(nextSig)}` : ''}`;
  const subhead = email
    ? `${htmlText('account.signin.codesentto')} <strong>${escapedEmail}</strong>${htmlText('account.signin.itexpires10minutesafterwesentit.v2')}`
    : t('account.signin.enteryouremailand6digitcode');
  return layout({
    title: t('account.signin.verifyyourcode'),
    afterMain: filterCode,
    body: `${brandbar()}
<h1>${htmlText('account.signin.verifyyourcode')}</h1>
${subhead ? `<p class="lead">${subhead}</p>` : ''}
${errorHtml}
<div class="card">
  <form method="post" action="${reclaim ? '/backup/reclaim/verify' : '/signin/verify'}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    ${resumeHtml}
    ${emailFieldHtml}
    <label for="code">${htmlText('account.deletion.n6digitcode')}</label>
    <input id="code" class="code" name="code" inputmode="numeric" pattern="${codePattern}" autocomplete="one-time-code"${email ? ' autofocus' : ''} required>
    <button class="btn primary block" type="submit">${htmlText('account.signin.verify')}</button>
  </form>
</div>
<p class="disclosure">${linkedSentence(htmlText('account.signin.didntgetit'), `<a href="${escAttr(newCodeHref)}">${htmlText('account.signin.requestanewcode')}</a>`)}</p>`,
  });
}

export function renderServerError() {
  return layout({
    title: t('account.portal.somethingwentwrong'),
    showPicker: false,
    body: `${brandbar()}
<h1>${htmlText('account.portal.somethingwentwrong')}</h1>
<p class="lead">${htmlText('account.portal.servererrorlead')}</p>
<div class="card">
  <a class="btn primary block" href="/">${htmlText('account.portal.openyourservices')}</a>
</div>`,
  });
}

export function renderError() {
  return layout({
    title: t('account.portal.thatlinkdidntwork'),
    showPicker: false,
    body: `${brandbar()}
<h1>${htmlText('account.portal.thatlinkdidntwork')}</h1>
<p class="lead">${htmlText('account.portal.linkyouusedmayhaveexpiredor')}</p>
<div class="card">
  <p style="margin:0 0 16px;color:var(--ink)">${htmlText('account.portal.pickupwhereyouleftoff')}</p>
  <ul style="margin:0 0 18px;padding-left:20px;color:var(--ink-soft)">
    <li style="margin-bottom:6px">${htmlText('account.portal.ifyoucameherefromyourjournal')}</li>
    <li>${htmlText('account.portal.otherwiseopenservicessolstoneappdirectlyand')}</li>
  </ul>
  <a class="btn primary block" href="/">${htmlText('account.portal.openyourservices')}</a>
</div>`,
  });
}

export function renderEnableScout() {
  return layout({
    title: t('account.scout.scout'),
    body: `${brandbar()}
<h1>${htmlText('account.scout.scout')}</h1>
<p class="lead">${scoutBenefits()}</p>
<div class="card">
  <h2>${htmlText('account.enable.continuewithscout')}</h2>
  <p>${htmlText('account.enable.requestscoutaccessorreviewyourscout')}</p>
  <p><a href="/scout">${htmlText('account.enable.openscout')}</a></p>
</div>`,
  });
}

// === one pattern for every turn-on screen ===
// (adopted 2026-09-21 with operator approval; the sign-in-bound push consent retired with it)

// One card of a turn-on screen: a title, what the owner reads without opening anything, and an
// expander that opens more in place. `view` and `fold.body` are lists of HTML paragraphs.
// Whatever a checkbox or a payment button on the page rests on belongs in `view`.
function turnOnCard(n, title, view, fold = null) {
  const paragraphs = (list) => list
    .map((part, i) => `<div class="gd"${i ? ' style="margin-top:8px"' : ''}>${part}</div>`).join('');
  return `<div class="grant">
    <div class="n">${n}</div>
    <div class="gb">
      <div class="gt">${title}</div>
      ${paragraphs(view)}${fold ? `
      <details class="fold">
        <summary>${fold.label}</summary>
        ${paragraphs(fold.body)}
      </details>` : ''}
    </div>
  </div>`;
}

// Card 1 is one shared constant on every turn-on screen: the request is tied to the
// owner's sign-in, no journal content comes with it, and allowing it is recorded.
function turnOnCard1() {
  return turnOnCard(1, htmlText('account.portal.requestistiedyoursignin'), [
    htmlText('account.enable.nojournalcontentcomeswithit'),
  ], {
    label: htmlText('account.enable.whatsrecorded'),
    body: [htmlText('account.enable.solpbccanapproveitandallowingitisrecorded')],
  });
}

// A surface that can't draw the mark names a journal by this label and its id.
function journalIdLabel(id) {
  return `${htmlText('account.portal.journal')} <span style="${TRANSPARENCY_MONO}">${esc(id)}</span>`;
}

function turnOnLead(service, instance = '') {
  const sentence = t('account.portal.solpbcreceivedarequesttoturnonforyourjournalit', { service });
  return instance
    ? `${sentence}<span style="display:block;margin-top:6px">${journalIdLabel(instance)}</span>`
    : sentence;
}

// One shared footer for every turn-on screen: reversibility, the subscription
// caveat on paid services, the terms link (always /terms, never a redirecting
// alias), and the privacy-policy anchor for what sol pbc keeps.
function turnOnFooter({ paid, policyAnchor }) {
  // This message brings the space beside it, before or after, as its language orders the sentences.
  const subscriptionClause = paid
    ? t('account.portal.turningitoffdoesntcancelasubscription').replaceAll(/^\u2068? \u2069?|\u2068? \u2069?$/g, '') : '';
  const policy = policySentence('account.portal.whatsolpbckeepsisinthe.v2', policyAnchor);
  const lead = joinSentences(htmlText('account.portal.youcanturnitofffromthejournalanytime'), subscriptionClause);
  return `<p class="disclosure">${joinSentences(lead, termsText('account.portal.byturningthisonyouagreetothe.v2', ['<a href="/terms">', '</a>']))}${policy}</p>`;
}

function policySentence(lead, policyAnchor) {
  return linkedSentence(htmlText(lead), `<a href="https://solpbc.org/privacy#${policyAnchor}">${htmlText('account.portal.privacypolicy')}</a>`);
}

function restorePolicyFooter(policyAnchor) {
  return `<p class="disclosure">${policySentence('account.portal.whatsolpbckeepsisinthe2', policyAnchor)}</p>`;
}

// The last step of a turn-on whose service is paid for: the price, the plan, the key facts and the
// start-now box, then one button that allows the request and opens Stripe. The key facts, the plan
// terms and every box are always in view, never behind an expander.
// A form that comes back keeps the plan that was picked.
const checkoutText = (id) => withCheckout(() => t(id));
const checkoutLang = () => htmlLang(checkoutLocale());
const paymentLanguage = () => accountLocale() === checkoutLocale() ? '' : ` lang="${checkoutLang()}"`;

function turnOnPayment({ rows, service, planTerms = '', problem = '', chosen = '', emailNote = '' }) {
  const several = rows.length > 1;
  const picked = rows.find((r) => r.plan === chosen) ?? rows[0];
  const notice = problem === 'start_now' ? checkoutText('account.withdrawal.tickstartmyservicenowcontinue')
    : problem === 'plan' ? t('account.billing.chooseyearlyormonthlybilling') : '';
  const chooser = several ? `<fieldset class="plans">
    <legend>${htmlText('account.pay.chooseaplan')}</legend>
    ${rows.map((r) => `<label><input type="radio" name="plan" id="plan-${escAttr(r.plan)}" value="${escAttr(r.plan)}" required${r === picked ? ' checked' : ''}><span>${planPrice(r)}</span></label>`).join('\n    ')}
  </fieldset>` : `<input type="hidden" name="plan" value="${escAttr(rows[0].plan)}">`;
  return `<div class="card pay" data-turn-on-payment>
    ${notice ? `<p class="notice"${problem === 'start_now' && accountLocale() !== checkoutLocale() ? ` lang="${checkoutLang()}"` : ''}>${esc(notice)}</p>` : ''}
    ${chooser}
    ${planTerms ? `<p class="disclosure" data-plan-terms${accountLocale() === checkoutLocale() ? '' : ` lang="${checkoutLang()}"`}>${esc(planTerms)}</p>` : ''}
    <section class="facts" data-key-info lang="${checkoutLang()}">
      <h2>${esc(checkoutText('account.checkout.beforeyousubscribethekeyfacts'))}</h2>
      ${keyFactsBody(rows, service, { onServicePage: false })}
    </section>
    ${startNowField()}
    ${emailNote ? `<p class="under-btn" data-email-note>${emailNote}</p>` : ''}
    <button class="btn primary block" name="action" value="pay" type="submit">${htmlText('account.pay.allowandgotopayment')}</button>
    <button class="btn secondary block" name="action" value="cancel" type="submit" formnovalidate>${htmlText('account.services.cancel')}</button>
    <p class="disclosure">${htmlText('account.pay.nothingischargeduntil')}</p>
  </div>`;
}

const strongPrice = (row) => `<strong>${formatPlanPrice(row)}</strong>`;

function planPrice(row) {
  return t(row.plan === 'annual' ? 'account.pay.planyear' : 'account.pay.planmonth', { price: strongPrice(row) });
}

// The price, under the heading of a turn-on page that takes the payment.
function turnOnPrice(rows) {
  const line = rows.length === 1
    ? t('account.pay.ayear', { price: strongPrice(rows[0]) })
    : t('account.pay.ayearoramonth', { year: strongPrice(rows[0]), month: strongPrice(rows[1]) });
  return `<p class="pay-price">${line}</p>`;
}

// Card 1 for someone who isn't signed in. Where the email goes, and that it can make a sign-in,
// stays in view: a fold may not hold who receives what.
function buyerCard1({ covered = false }) {
  return covered
    ? turnOnCard(1, htmlText('account.pay.yourjournalisalreadycovered'), [htmlText('account.pay.theresnothingtopay')], {
      label: htmlText('account.enable.whatsrecorded'),
      body: [htmlText('account.pay.yourallowingitisrecorded')],
    })
    : turnOnCard(1, htmlText('account.pay.yourpurchasegoeswithyouremail'), [htmlText('account.pay.yougivestripeyouremail')], {
      label: htmlText('account.enable.whatsrecorded'),
      body: [htmlText('account.pay.yourallowingitiskept')],
    });
}

function signInFirst(href, service = '') {
  const already = service ? esc(t('account.pay.alreadyhave', { service })) : htmlText('account.pay.alreadyhavesolstoneme');
  return `<p class="sign-in-first">${already} <a href="${escAttr(href)}">${htmlText('account.pay.signinfirst')}</a></p>`;
}

// What the page after Stripe says once a payment for a turn-on went through, by what the journal
// will do with it. It never says the service is on: only the journal knows that.
// `buyer` is set for someone who paid without signing in. Its `email` is only for the browser that
// paid; any other gets an empty one, and the page names no address.
export function renderPaidReturn({ tag, state, buyer = null, signInHref = null }) {
  if (state === 'refunded') return renderPurchaseReturned(buyer);
  if (state === 'journal_limit') return renderEnableSppJournalLimit({ paid: true });
  const { service, path } = {
    sme: { service: 'solstone.me', path: SME_SERVICE_PATH },
    spp: { service: t('account.services.confidentialprocessing'), path: SPP_SERVICE_PATH },
    spb: { service: t('account.services.encryptedbackup'), path: '/services/backup' },
  }[tag];
  if (state === 'stopped') return renderPurchaseStopped(tag === 'sme' ? '' : service);
  const confirming = state === 'confirming';
  const title = t(confirming ? 'account.pay.yourpaymentisbeingconfirmed' : 'account.pay.paymentreceived');
  const lead = buyer?.receiptOnly ? ''
    : confirming ? (tag === 'sme' ? t('account.pay.confirmingsolstoneme') : t(buyer ? 'account.pay.confirmingguest' : 'account.pay.confirming', { service }))
    : state === 'late' ? t(buyer ? 'account.pay.stoppedwaitingguest' : 'account.pay.stoppedwaiting', { service })
      : tag === 'sme' ? t('account.pay.finishessolstoneme') : t('account.pay.finishes', { service });
  const stillOff = buyer?.receiptOnly || state !== 'paid' ? ''
    : tag === 'sme' ? t(buyer ? 'account.pay.stilloffsolstonemeguest' : 'account.pay.stilloffsolstoneme')
      : t(buyer ? 'account.pay.stilloffguest' : 'account.pay.stilloff', { service });
  return layout({
    title,
    body: `${brandbar()}
<div class="card" data-paid-return="${escAttr(state)}">
  <h1 style="display:flex;align-items:center;gap:9px;font-size:1.15rem">${confirming ? '' : `${CHECK_SVG} `}${esc(title)}</h1>
  ${lead ? `<p>${esc(lead)}</p>` : ''}
  <p>${htmlText('account.pay.ifyoustartedinabrowser')}</p>
  <a class="btn primary block" href="${JOURNAL_APP_LINK}">${htmlText('account.pay.backtoyourjournal')}</a>
  ${stillOff ? `<p class="under-btn">${esc(stillOff)}</p>` : ''}
</div>
${buyer && !confirming ? purchaseEmailCard({ ...buyer, tag }) : ''}
${confirming ? '' : `<p class="disclosure"><a href="${escAttr(signInHref || path)}">${htmlText('account.enable.seeyoursubscription')}</a></p>`}`,
  });
}

const shownEmail = (email) => `<strong class="email"><bdi>${esc(email)}</bdi></strong>`;

// Where the purchase went, and the way to move it when the address was mistyped.
const PURCHASE_EMAIL_PATHS = { sme: '/enable/solstone-me/email', spp: '/enable/spp/email', spb: '/enable/backup/email' };

function purchaseEmailCard({ tag, email = '', receiptOnly = false, canFix = false, problem = '', moved = false, pending = false, declined = false, csrf = '' }) {
  if (receiptOnly) return email ? `<p class="disclosure">${t('account.pay.yourconfirmationgoesto', { email: shownEmail(email) })}</p>` : '';
  if (!email) return `<p class="disclosure">${tag === 'spb' ? htmlText('account.pay.signinwiththeemailbackup') : htmlText('account.pay.signinwiththeemailyougave')}</p>`;
  const message = problem === 'invalid' ? htmlText('account.pay.enteranemailaddresslike')
    : problem ? htmlText('account.pay.youremailwasntchanged') : '';
  return `<div class="card" data-purchase-email>
  ${moved ? `<p class="notice" role="status">${htmlText('account.pay.emailchanged')}</p>` : ''}${pending ? `<p class="notice" role="status">${htmlText('account.pay.emailstillchanging')}</p>` : ''}${declined ? `<p class="notice" role="status">${htmlText('account.pay.emailcantchangehere')}</p>` : ''}
  <p>${joinSentences(t('account.pay.yourconfirmationgoesto', { email: shownEmail(email) }), tag === 'spb' ? htmlText('account.pay.yousigninwiththatemailbackup') : htmlText('account.pay.yousigninwiththatemail'))}</p>${canFix ? `
  <details class="fold"${message ? ' open' : ''}>
    <summary>${htmlText('account.pay.wrongemailfixit')}</summary>
    <form method="post" action="${escAttr(PURCHASE_EMAIL_PATHS[tag])}">
      <input type="hidden" name="csrf" value="${escAttr(csrf)}">
      <label for="purchase-email">${htmlText('account.pay.therightemail')}</label>
      <input id="purchase-email" type="email" name="email" autocomplete="email" required maxlength="254" placeholder="you@example.com" aria-describedby="purchase-email-once${message ? ' purchase-email-error" aria-invalid="true' : ''}">
      <p class="under-btn" id="purchase-email-once">${htmlText('account.pay.youcanchangethisonce')}</p>
      ${message ? `<p class="error" id="purchase-email-error" role="alert">${message}</p>` : ''}
      <button class="btn secondary block" type="submit">${htmlText('account.pay.usethisemail')}</button>
    </form>
  </details>` : ''}
</div>`;
}

// The address already has the service, so the purchase was canceled. The page doesn't say that:
// anyone could type an address and read the answer here. The email to it does.
function renderPurchaseReturned(buyer) {
  return layout({
    title: t('account.pay.werereturningyourpayment'),
    body: `${brandbar()}
<div class="card" data-paid-return="refunded">
  <h1 style="font-size:1.15rem">${htmlText('account.pay.werereturningyourpayment')}</h1>
  <p>${htmlText('account.pay.couldntbeturnedonwiththatpurchase')}</p>
  ${buyer?.email ? `<p>${t('account.pay.anemailsayswhy', { email: shownEmail(buyer.email) })}</p>` : ''}
  <p>${htmlText('account.pay.alreadyhaveasignin')}</p>
  <a class="btn primary block" href="${JOURNAL_APP_LINK}">${htmlText('account.pay.backtoyourjournal')}</a>
</div>`,
  });
}

function renderPurchaseStopped(service) {
  const title = service ? t('account.pay.isstilloff', { service }) : t('account.pay.solstonemeisstilloff');
  return layout({
    title,
    body: `${brandbar()}
<div class="card" data-paid-return="stopped">
  <h1 style="font-size:1.15rem">${esc(title)}</h1>
  <p>${htmlText('account.pay.ifyoustartedinabrowser')}</p>
  <a class="btn primary block" href="${JOURNAL_APP_LINK}">${htmlText('account.pay.backtoyourjournal')}</a>
</div>`,
  });
}

// The three follow-on templates every turn-on flow shares (rule 8); the service
// name is the only variable. Restore's own three follow-on pages are its own
// (rule 7) and stay with renderEnableSpbRestore* below.
//
// The done page can't see the journal. Allowing parks the answer here for the
// journal to collect, and a journal that stopped waiting (it waits about fifteen
// minutes, and a restart ends the wait) never collects it. So the page never
// claims the service is on: it sends the owner back to the journal to check,
// and says what to do when it isn't.
function enableDoneTemplate(service) {
  return layout({
    title: t('account.portal.youallowed', { service }),
    body: `${brandbar()}
<div class="card" data-enable-state="done">
  <h1 style="display:flex;align-items:center;gap:9px;font-size:1.15rem">${CHECK_SVG} ${htmlText('account.portal.youallowed2')} ${service}</h1>
  <p>${htmlText('account.enable.gobackyourjournalcheckthatit')}</p>
  <p>${htmlText('account.portal.ifyourjournalstillshows')} ${service} ${htmlText('account.portal.asoffturn')} ${service} ${htmlText('account.portal.onagainfromyourjournal')}</p>
</div>`,
  });
}

function enableNeedsSubscriptionTemplate({ service, href }) {
  return layout({
    title: t('account.enable.subscriptionisneeded'),
    body: `${brandbar()}
<div class="card">
  <h1 style="display:flex;align-items:center;gap:9px;font-size:1.15rem">${htmlText('account.enable.subscriptionisneeded')}</h1>
  <p>${service} ${htmlText('account.portal.needsanactivesubscriptionbeforeitcanturnonyour')} ${service} ${htmlText('account.portal.onagaininyourjournal')}</p>
  <a class="btn primary" href="${escAttr(href)}">${htmlText('account.portal.setup')} ${service}</a>
</div>`,
  });
}

function enableErrorTemplate(service, { journalUpdate = false, reason = 'invalid' } = {}) {
  let message;
  if (journalUpdate) {
    message = `<p data-notice="journal-update">${htmlText('account.portal.yourjournalneedsanupdatebeforeitcanturnthison')}</p>
  <p>${htmlText('account.portal.updateyourjournalonthecomputeritrunsonthenturn')} ${service} ${htmlText('account.portal.onagainfromyourjournal')}</p>`;
  } else if (reason === 'conflict') {
    message = `<p>${htmlText('account.enable.alreadyusedorconflict')}</p>
  <p>${htmlText('account.enable.ifyougotherefromyourjournal')}</p>`;
  } else if (reason === 'unavailable') {
    message = `<p>${htmlText('account.enable.serviceunavailabletryagain')}</p>
  <p>${htmlText('account.enable.ifyougotherefromyourjournal')}</p>`;
  } else {
    message = `<p>${htmlText('account.enable.somethingdidntlookrightwiththat')}</p>
  <p>${htmlText('account.enable.ifyougotherefromyourjournal')}</p>`;
  }
  return layout({
    title: t('account.portal.couldnotturnon', { service }),
    showPicker: false,
    body: `${brandbar()}
<div class="card">
  <h1>${htmlText('account.portal.couldnotturnon2')} ${service}</h1>
  ${message}
</div>`,
  });
}

function renderProofInputs(proof) {
  if (!proof || proof.kind !== 'supplied') return '';
  const parts = [];
  for (const assertion of proof.assertions) {
    parts.push(`<input type="hidden" name="assertion" value="${escAttr(assertion)}">`);
  }
  for (const caPubkey of proof.caPubkeys) {
    parts.push(`<input type="hidden" name="ca_pubkey" value="${escAttr(caPubkey)}">`);
  }
  return parts.length > 0 ? parts.join('\n    ') + '\n    ' : '';
}

export function renderEnableSplConsent({ csrf, nonce, instance = '', proof = null }) {
  const instanceInput = instance
    ? `<input type="hidden" name="instance" value="${escAttr(instance)}">`
    : '';
  return layout({
    title: t('account.enable.turnonprivatenetwork'),
    body: `${brandbar()}
<h1>${htmlText('account.services.turnonprivatenetwork')}</h1>
<p class="lead">${turnOnLead(t('account.services.privatenetwork'), instance)}</p>
<div class="card">
  ${turnOnCard1()}
  <div class="grant">
    <div class="n">2</div>
    <div>
      <div class="gt">${htmlText('account.enable.whatitdoesforyourjournal')}</div>
      <div class="gd">${htmlText('account.enable.solpbcrunsrelaysoyourjournal')}</div>
    </div>
  </div>
  <form method="post" action="/enable/spl/confirm">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="nonce" value="${escAttr(nonce)}">
    ${renderProofInputs(proof)}${instanceInput}
    <div class="btn-row" style="margin-top:20px">
      <button class="btn primary" name="action" value="allow" type="submit">${htmlText('account.services.allow')}</button>
      <button class="btn secondary" name="action" value="cancel" type="submit">${htmlText('account.services.cancel')}</button>
    </div>
  </form>
</div>
${turnOnFooter({ paid: true, policyAnchor: 'private-network' })}`,
  });
}

export function renderEnableSplDone() {
  return enableDoneTemplate(t('account.services.privatenetwork'));
}

export function renderEnableSplNeedsSubscription() {
  return layout({
    title: t('account.services.asubscriptionisneeded'),
    body: `${brandbar()}
<div class="card" data-enable-state="needs-subscription">
  <h1 style="display:flex;align-items:center;gap:9px;font-size:1.15rem">${htmlText('account.services.asubscriptionisneeded')}</h1>
  <p>${htmlText('account.enable.privatenetworkneedsanactivesubscriptionbefore')}</p>
  <p>${htmlText('account.enable.ifyourjournalstoppedwaitingturnprivate')}</p>
  <a class="btn primary" href="/private-network">${htmlText('account.services.subscribe')}</a>
</div>`,
  });
}

export function renderEnableSplError(options) {
  return enableErrorTemplate(t('account.services.privatenetwork'), options);
}

export function renderEnableSplRetired() {
  return layout({
    title: t('account.enable.splretired.heading'),
    showPicker: false,
    body: `${brandbar()}
<div class="card" data-enable-state="retired">
  <h1>${htmlText('account.enable.splretired.heading')}</h1>
  <p data-notice="journal-update">${htmlText('account.enable.splretired.lead')}</p>
  <p>${htmlText('account.enable.splretired.body')}</p>
  <p>${htmlText('account.enable.splretired.working')}</p>
  <a class="btn secondary" href="/">${htmlText('account.enable.splretired.back')}</a>
</div>`,
  });
}

function spbCards() {
  return turnOnCard(2, htmlText('account.enable.whatleavesyourdevice'), [
    htmlText('account.enable.solpbckeepsacopyonlyyoucanread'),
  ], {
    label: htmlText('account.enable.whatrestoringtakes'),
    body: [htmlText('account.enable.restoringtakestwothings')],
  });
}

// `buyer` is set for someone who isn't signed in: `signInHref` offers that first, and
// `consentDisclosure` says which text they agreed to.
export function renderEnableSpbConsent({ csrf, nonce, instance = '', proof = null, consentDisclosure = '', payment = null, buyer = null }) {
  const instanceInput = instance
    ? `<input type="hidden" name="instance" value="${escAttr(instance)}">`
    : '';
  return layout({
    title: t('account.enable.turnonencryptedbackup'),
    body: `${brandbar()}
<h1>${htmlText('account.services.turnonencryptedbackup')}</h1>
<p class="lead">${turnOnLead(t('account.services.encryptedbackup'), instance)}</p>
${payment ? `${turnOnPrice(SPB_PLANS)}<p class="disclosure">${guidance('backup')}</p>${buyer ? signInFirst(buyer.signInHref, t('account.services.encryptedbackup')) : ''}${portalEnglishNotice()}` : ''}
<form method="post" action="/enable/backup/confirm">
<div class="card">
  ${buyer ? buyerCard1(buyer) : turnOnCard1()}
  ${spbCards()}
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="nonce" value="${escAttr(nonce)}">
    ${buyer ? `<input type="hidden" name="consent_disclosure" value="${escAttr(consentDisclosure)}">` : ''}${renderProofInputs(proof)}${instanceInput}
    ${payment ? '' : `<div class="btn-row" style="margin-top:20px">
      <button class="btn primary" name="action" value="allow" type="submit">${htmlText('account.services.allow')}</button>
      <button class="btn secondary" name="action" value="cancel" type="submit">${htmlText('account.services.cancel')}</button>
    </div>`}
</div>
${payment ? turnOnPayment({ rows: SPB_PLANS, service: withCheckout(() => contractService('spb_hosted')), ...payment, emailNote: buyer ? htmlText('account.pay.useanemailbackup') : '' }) : ''}
</form>
${turnOnFooter({ paid: true, policyAnchor: 'encrypted-backup' })}`,
  });
}

export function renderEnableSpbDone() {
  return enableDoneTemplate(t('account.services.encryptedbackup'));
}

export function renderEnableSpbRestoreDone() {
  return layout({
    title: t('account.enable.encryptedbackuprestoreready'),
    body: `${brandbar()}
<div class="card">
  <h1>${htmlText('account.enable.encryptedbackuprestoreready')}</h1>
  <p>${htmlText('account.enable.restorecompletelead')}</p>
</div>`,
  });
}

export function renderEnableSpbNeedsSubscription() {
  return enableNeedsSubscriptionTemplate({ service: t('account.services.encryptedbackup'), href: '/services/backup' });
}

export function renderEnableSpbRestoreConsent({ csrf, nonce, candidates, error = false }) {
  const several = candidates.length > 1;
  const candidateRows = several
    ? candidates.map((candidate) => `<label class="row" style="cursor:pointer">
  <input type="radio" name="selected_instance" value="${escAttr(candidate.instanceId)}">
  <span>${restoreCandidateLines(candidate)}</span>
</label>`).join('\n')
    : `<p>${restoreCandidateLines(candidates[0])}</p>`;
  const selectedInput = several
    ? ''
    : `<input type="hidden" name="selected_instance" value="${escAttr(candidates[0].instanceId)}">`;
  const lead = several
    ? t('account.enable.solpbcreceivedrestorerequestforyour')
    : t('account.enable.solpbcreceivedrestorerequestforyour2');
  return layout({
    title: t('account.enable.restorefromencryptedbackup'),
    body: `${brandbar()}
<h1>${htmlText('account.services.restorefromencryptedbackup')}</h1>
<p class="lead">${lead}</p>
<div class="card">
  <form method="post" action="/enable/backup/confirm">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="nonce" value="${escAttr(nonce)}">
    <input type="hidden" name="intent" value="restore-v2">
    ${selectedInput}
    <div class="group">${candidateRows}</div>
    ${several && error ? '<p class="notice">' + htmlText('account.enable.nothingisselectedyet') + '</p>' : ''}
    <p class="notice">${htmlText('account.enable.onlyonejournalattimecanback')}</p>
    <div class="btn-row" style="margin-top:20px">
      <button class="btn primary" name="action" value="allow" type="submit">${htmlText('account.services.restore')}</button>
      <button class="btn secondary" name="action" value="cancel" type="submit">${htmlText('account.services.cancel')}</button>
    </div>
  </form>
</div>
${restorePolicyFooter('encrypted-backup')}`,
  });
}

export function renderEnableSpbRestoreNoHostedBackup() {
  return layout({
    title: t('account.enable.solpbcisntholdinganencrypted'),
    body: `${brandbar()}
<div class="card">
  <h1>${htmlText('account.enable.solpbcisntholdinganencrypted')}</h1>
  <p>${htmlText('account.enable.ifyouhavemorethanoneway')}</p>
</div>`,
  });
}

export function renderEnableSpbRestoreExpired({ date }) {
  return layout({
    title: t('account.enable.solpbcdeletedanencryptedcopy'),
    body: `${brandbar()}
<div class="card">
  <h1>${htmlText('account.enable.solpbcdeletedanencryptedcopy')}</h1>
  <p>${esc(t('account.enable.solpbcdeletedthatcopyon', { date }))}</p>
</div>`,
  });
}

export function renderEnableSpbRestoreNeedsSubscription() {
  return layout({
    title: t('account.enable.encryptedbackupisoff'),
    body: `${brandbar()}
<div class="card">
  <h1>${htmlText('account.enable.encryptedbackupisoff')}</h1>
  <p>${htmlText('account.enable.solpbcisstillholdinganencrypted')}</p>
  <a class="btn primary" href="/services/backup?intent=restore">${htmlText('account.enable.turnencryptedbackupbackon')}</a>
</div>`,
  });
}

// A journal too old for the restore handoff asks with the retired intent. It needs an update,
// and then the owner starts the restore again from that journal.
export function renderEnableSpbRestoreUpdate() {
  return layout({
    title: t('account.enable.restoreupdateheading'),
    body: `${brandbar()}
<div class="card">
  <h1>${htmlText('account.enable.restoreupdateheading')}</h1>
  <p data-notice="journal-restore-update">${htmlText('account.enable.restoreupdatebody')}</p>
  <p><a class="btn primary" href="https://solstone.app/download">${htmlText('account.enable.restoreupdatelink')}</a></p>
</div>`,
  });
}

export function renderEnableSpbError(options) {
  return enableErrorTemplate(t('account.services.encryptedbackup'), options);
}

function sppCards() {
  return turnOnCard(2, htmlText('account.enable.whatleavesyourdevice'), [
    htmlText('account.enable.thetextandimagesandyouraudiorecordings'),
  ], {
    label: htmlText('account.enable.howitshandled'),
    body: [
      htmlText('account.enable.turntheaudioswitchoffanytime'),
      `<a href="/confidential-processing/data">${htmlText('account.services.whatleavesyourdevice')}</a>`,
    ],
  }) + turnOnCard(3, htmlText('account.enable.yourjournalmustverifybeforeitsends'), [
    htmlText('account.enable.yourjournalchecksthenonlysends'),
  ], {
    label: htmlText('account.enable.ifthecheckfails'),
    body: [htmlText('account.enable.nothingissentincludingrecordingswaiting')],
  });
}

// `buyer` is set for someone who isn't signed in: `signInHref` offers that first.
export function renderEnableSppConsent({ csrf, nonce, instance = '', onSale = false, proof = null, consentDisclosure = '', payment = null, buyer = null }) {
  const instanceInput = instance
    ? `<input type="hidden" name="instance" value="${escAttr(instance)}">`
    : '';
  return layout({
    title: t('account.enable.turnonconfidentialprocessing'),
    body: `${brandbar()}
<h1>${htmlText('account.services.turnonconfidentialprocessing')}</h1>
<p class="lead">${turnOnLead(t('account.services.confidentialprocessing'), instance)}</p>
${payment ? `${turnOnPrice(SPP_PLANS)}${buyer ? signInFirst(buyer.signInHref, t('account.services.confidentialprocessing')) : ''}${portalEnglishNotice()}` : ''}
<form method="post" action="/enable/spp/confirm">
<div class="card">
  ${buyer ? buyerCard1(buyer) : turnOnCard1()}
  ${sppCards()}
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="nonce" value="${escAttr(nonce)}">
    <input type="hidden" name="consent_disclosure" value="${escAttr(consentDisclosure)}">
    ${renderProofInputs(proof)}${instanceInput}
    ${ackField(t('account.enable.iunderstandwhatthissendsandthat'))}
    ${payment ? '' : `<div class="btn-row" style="margin-top:20px">
      <button class="btn primary" name="action" value="allow" type="submit">${htmlText('account.services.allow')}</button>
      <button class="btn secondary" name="action" value="cancel" type="submit" formnovalidate>${htmlText('account.services.cancel')}</button>
    </div>`}
</div>
${payment ? turnOnPayment({ rows: SPP_PLANS, service: withCheckout(() => contractService('spp_hosted')), ...payment, emailNote: buyer ? htmlText('account.pay.useanemailyoucanopen') : '' }) : ''}
</form>
${turnOnFooter({ paid: onSale, policyAnchor: 'confidential-processing' })}`,
  });
}

export function renderEnableSppApprovalRequired() {
  return layout({
    title: t('account.enable.scoutapprovalrequired'),
    body: `${brandbar()}
<div class="card">
  <h1 style="display:flex;align-items:center;gap:9px;font-size:1.15rem">${htmlText('account.enable.scoutapprovalrequired')}</h1>
  <p>${htmlText('account.enable.confidentialprocessingsendsyourthinkingoffyour')}</p>
  <p>${htmlText('account.enable.confidentialprocessingisavailableapprovedscoutsyou')}</p>
  <a class="btn primary" href="/scout">${htmlText('account.enable.requestscoutaccess')}</a>
</div>`,
  });
}

// Confidential processing waits for the subscription where solstone.me does not: a journal still
// waiting on this turn-on finishes it by itself once the subscription is active.
export function renderEnableSppNeedsSubscription() {
  return layout({
    title: t('account.services.asubscriptionisneeded'),
    body: `${brandbar()}
<div class="card" data-enable-state="needs-subscription">
  <h1 style="display:flex;align-items:center;gap:9px;font-size:1.15rem">${htmlText('account.services.asubscriptionisneeded')}</h1>
  <p>${htmlText('account.enable.confidentialprocessingneedsanactivesubscriptionbef')}</p>
  <p>${htmlText('account.enable.ifyourjournalstoppedwaitingturnconfidential')}</p>
  <a class="btn primary" href="${escAttr(SPP_SERVICE_PATH)}">${htmlText('account.services.subscribe')}</a>
</div>`,
  });
}

export function renderEnableSppJournalLimit({ paid = false } = {}) {
  const title = t(paid ? 'account.pay.paymentreceived' : 'account.enable.yoursubscriptioncoversanotherjournal');
  return layout({
    title,
    body: `${brandbar()}
<div class="card" data-enable-state="journal-limit">
  <h1 style="display:flex;align-items:center;gap:9px;font-size:1.15rem">${esc(title)}</h1>
  <p>${htmlText('account.enable.onesubscriptioncoversonejournalandyours')}</p>
  <p>${htmlText('account.enable.moveyoursubscriptionthisjournalreleaseother')}</p>
  <a class="btn secondary" href="${escAttr(SPP_SERVICE_PATH)}">${htmlText('account.enable.seeyoursubscription')}</a>
</div>`,
  });
}

export function renderEnableSppDone() {
  return enableDoneTemplate(t('account.services.confidentialprocessing'));
}

export function renderEnableSppError(options) {
  return enableErrorTemplate(t('account.services.confidentialprocessing'), options);
}

function smeCards(shared) {
  if (shared) {
    return turnOnCard(2, htmlText('account.enable.whatitdoesforyourjournal'), [htmlText('account.enable.shared.reach')])
      + turnOnCard(3, htmlText('account.enable.shared.relay'), [htmlText('account.enable.shared.privacy')])
      + turnOnCard(4, htmlText('account.enable.publicrecordispermanent'), [htmlText('account.enable.shared.public')]);
  }
  return turnOnCard(2, htmlText('account.enable.whatanagentgets'), [
    htmlText('account.enable.youchoosewhatitmaysee'), guidance('permission'),
  ], {
    label: htmlText('account.enable.whatitcanandcantdo'),
    body: [htmlText('account.enable.throughthisconnectionyouragentcan')],
  }) + turnOnCard(3, htmlText('account.enable.relaycantreadwhatpassesthrough'), [
    htmlText('account.services.solpbcseesanencryptedconnection'),
  ], {
    label: htmlText('account.services.whatsolpbccansee'),
    body: [linkedSentence(htmlText('account.enable.yourjournalgetsanaddressandwhatwesee'), `<a href="https://solpbc.org/privacy#solstone-me">${htmlText('account.services.privacypolicy')}</a>`)],
  });
}

// `buyer` is set for someone who isn't signed in: `signInHref` offers that first, and `covered`
// means the journal already has the service, so the page takes no payment.
export function renderEnableSmeConsent({ csrf, nonce, instance, shared = false, proof = null, consentDisclosure = '', payment = null, buyer = null }) {
  return layout({
    title: t('account.enable.turnonsolstoneme'),
    body: `${brandbar()}
<h1>${htmlText('account.services.turnonsolstoneme')}</h1>
<p class="lead">${turnOnLead('solstone.me', instance)}</p>
${payment ? `${turnOnPrice([SME_PLAN])}<p class="disclosure">${guidance('sme')}</p>${buyer ? signInFirst(buyer.signInHref) : ''}${portalEnglishNotice()}` : ''}
<form method="post" action="/enable/solstone-me/confirm">
<div class="card">
  ${buyer ? buyerCard1(buyer) : turnOnCard1()}
  ${smeCards(shared)}
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="nonce" value="${escAttr(nonce)}">
    <input type="hidden" name="instance" value="${escAttr(instance)}">
    <input type="hidden" name="consent_disclosure" value="${escAttr(consentDisclosure)}">
    ${renderProofInputs(proof)}${shared ? ackField(t('account.enable.shared.ack')) : ''}
    ${payment ? '' : `<div class="btn-row" style="margin-top:20px">
      <button class="btn primary" name="action" value="allow" type="submit">${htmlText('account.services.allow')}</button>
      <button class="btn secondary" name="action" value="cancel" type="submit" formnovalidate>${htmlText('account.services.cancel')}</button>
    </div>`}
</div>
${payment ? turnOnPayment({ rows: [SME_PLAN], service: 'solstone.me', ...payment, emailNote: buyer ? htmlText('account.pay.useanemailyoucanopen') : '' }) : ''}
</form>
${turnOnFooter({ paid: true, policyAnchor: 'solstone-me' })}`,
  });
}

export function renderEnableSmeNeedsSubscription() {
  return enableNeedsSubscriptionTemplate({ service: 'solstone.me', href: SME_SERVICE_PATH });
}

export function renderEnableSmeDone() {
  return enableDoneTemplate('solstone.me');
}

export function renderEnableSmeError(options) {
  return enableErrorTemplate('solstone.me', options);
}

// === services surfaces ===

export function renderServicesCatalog({ signedIn, welcome = false, welcomeTag = '', menu = {}, networkActive = false, backupActive = false, sppActive = false, smeOnSale = false, smeActive = false, sppOnSale = false, splRetired = false } = {}) {
  if (!signedIn) {
    return layout({
      title: t('account.services.solstoneservices2'),
      body: `${brandbarSignin()}
<h1>${htmlText('account.services.solstoneservices2')}</h1>
${brandlock()}
<p class="intro"><strong>${htmlText('account.services.thesolstoneapprunsonyourdevicesandyourjournall')}</strong> ${htmlText('account.services.thesearetheoptionalpartssolpbcrunsforyouturnon')}</p>
<div class="group" data-service-list>
  ${splRetired
    ? row('/private-network', IC_NET, t('account.services.privatenetwork'), t('account.services.privatenetworkfreebuiltinrow'), '<span class="tag builtin">' + htmlText('account.services.builtin') + '</span>')
    : row('/private-network', IC_NET, t('account.services.privatenetwork'), t('account.services.reachyourjournalfromyourphonefrom'), '<span class="price">' + usdSign() + '20<span class="per">' + htmlText('account.services.yr') + '</span></span>')}
  ${row('/backup', IC_BACKUP, t('account.services.encryptedbackup'), joinSentences(htmlText('account.services.keepanencryptedcopyyourjournalsomewhere'), guidance('backup')), '<span class="price">' + usdSign() + '48<span class="per">' + htmlText('account.services.yr') + '</span></span>')}
  ${smeOnSale ? row('/solstone-me', IC_GLOBE, 'solstone.me', joinSentences(htmlText('account.services.anaddressforyourjournalsoan'), guidance('sme')), '<span class="price">' + usdSign() + '5<span class="per">' + htmlText('account.services.yr') + '</span></span>') : ''}
  ${row('/notifications', IC_PUSH_SVG, t('account.services.notifications'), t('account.services.notificationsreachyouwhentheressomething'), '<span class="tag builtin">' + htmlText('account.services.builtin') + '</span>')}
  ${sppOnSale
    ? row(SPP_SERVICE_PATH, IC_CHIP, t('account.services.confidentialprocessing'), t('account.services.thinkoffyourdeviceonconfidentialhardware'), '<span class="price">' + usdSign() + '96<span class="per">' + htmlText('account.services.yr') + '</span></span>')
    : row('/confidential-processing', IC_CHIP, t('account.services.confidentialprocessing'), t('account.services.availableapprovedscoutsthinkoffyourdevice'), '<span class="tag free">' + htmlText('account.services.scouts') + '</span>')}
  ${row('/scout', IC_SCOUT_SVG, t('account.services.scout'), sppOnSale ? [htmlText('account.services.encryptedbackup'), 'solstone.me', htmlText('account.services.confidentialprocessing')].join(' · ') : t('account.services.testerprogramapprovedscoutscanenableconfidential'), '<span class="tag free">' + htmlText('account.services.program') + '</span>')}
</div>
`,
    });
  }

  const notice = menu.decryptOk === false
    ? `<p class="notice">${htmlText('account.services.wecouldntdecryptyouremailaddress')}</p>`
    : '';
  const networkPill = splRetired
    ? '<span class="tag builtin">' + htmlText('account.services.builtin') + '</span>'
    : pill(networkActive ? 'on' : 'off', networkActive ? t('account.services.on2') : t('account.services.off'));
  const backupPill = pill(backupActive ? 'on' : 'off', backupActive ? t('account.services.covered') : t('account.services.notcovered'));
  const notifPill = '<span class="tag builtin">' + htmlText('account.services.builtin') + '</span>';
  const sppPill = sppOnSale
    ? pill(sppActive ? 'on' : 'off', sppActive ? t('account.services.covered') : t('account.services.notcovered'))
    : pill(sppActive ? 'on' : 'off', sppActive ? t('account.services.available') : t('account.services.notavailable'));
  const smePill = pill(smeActive ? 'on' : 'off', smeActive ? t('account.services.covered') : t('account.services.notcovered'));
  const welcomePanel = welcome
    ? `<div class="card" style="margin-bottom:24px">
  <h2>${htmlText('account.services.setuppasskeyfornexttime')}</h2>
  <p>${htmlText('account.services.useyourdevicesigninwithouttyping')}</p>
  <label for="passkey-friendly-name">${htmlText('account.passkey.devicename')}</label>
  <input id="passkey-friendly-name" type="text" maxlength="64" placeholder="${attrText('account.passkey.devicenameoptional')}" autocomplete="off">
  <div class="btn-row">
    <button id="passkey-add" class="btn primary" type="button">${htmlText('account.passkey.addpasskey')}</button>
    <button id="passkey-skip" class="btn secondary" type="button">${htmlText('account.services.notnow')}</button>
  </div>
  <div id="passkey-enroll-error" class="error" hidden></div>
</div>`
    : '';
  return layout({
    title: t('account.services.yourservices'),
    body: `${topbar(menu)}
<h1>${htmlText('account.services.yourservices')}</h1>
${notice}
${brandlock()}
<p class="intro"><strong>${htmlText('account.services.thesolstoneapprunsonyourdevicesandyourjournall')}</strong> ${htmlText('account.services.theseservicesareoptionalturnthemonwhentheyhelp')}</p>
${welcomePanel}
<div class="group" data-service-list>
  ${row('/private-network', IC_NET, t('account.services.privatenetwork'), splRetired ? t('account.services.privatenetworkfreebuiltinrowsignedin') : t('account.services.yourprivatenetworkreachyourjournalfrom'), networkPill)}
  ${row('/services/backup', IC_BACKUP, t('account.services.encryptedbackup'), t('account.services.anencryptedcopyonlyyoucanread'), backupPill)}
  ${smeOnSale ? row(SME_SERVICE_PATH, IC_GLOBE, 'solstone.me', t('account.services.anaddressforyourjournalsoan'), smePill) : ''}
  ${row('/notifications', IC_PUSH_SVG, t('account.services.notifications'), t('account.services.notificationsarebuiltintoappturnthem'), notifPill)}
  ${row('/confidential-processing', IC_CHIP, t('account.services.confidentialprocessing'), t('account.services.confidentialprocessingoffyourdeviceonconfidential'), sppPill)}
  ${row('/scout', IC_SCOUT_SVG, t('account.services.scout'), sppOnSale ? [htmlText('account.services.encryptedbackup'), 'solstone.me', htmlText('account.services.confidentialprocessing')].join(' · ') : t('account.services.testerprogramapprovedscoutscanenableconfidential'), '<span class="tag free">' + htmlText('account.services.program') + '</span>')}
</div>
<div class="group" style="margin-top:22px">
  ${row('/sign-in', IC_SESSION_SVG, t('account.deletion.yoursignin'), t('account.services.sessionspasskeysandemailaddresses'), '')}
  ${row('/billing', IC_BILLING_SVG, t('account.services.billing'), t('account.services.whatyoupayforandwhenit'), '')}
  ${row('/transparency', IC_EMPTY_DATA_SVG, t('account.services.datatransparency'), menu.exportEnabled ? t('account.services.whatsolpbcholdsforyoursign') : t('account.services.whatsolpbcholdsforyoursign2'), '')}
</div>`,
    afterMain: welcome ? `<script>${enrollJs(welcomeTag)}</script>` : '',
  });
}

function privateNetworkFreeBeatsAndStatus() {
  return `<div class="card" data-spl-state="free-builtin">
  ${beat(IC_NET, t('account.services.yourownnetworkalwaysfree'), t('account.services.onsamewifioroveryourown'))}
  ${beat(IC_GLOBE, t('account.services.privatenetworkfreeanywherehead'), t('account.services.privatenetworkfreeanywherebody'))}
  ${beat(IC_VAULT, t('account.services.blindbyconstruction'), t('account.services.privatenetworkfreeblindbody'))}
</div>
<div class="card">
  <div class="statusline"><span class="tag builtin">${htmlText('account.services.builtin')}</span> <span>${htmlText('account.services.privatenetworkfreeturnonline')}</span></div>
</div>
<p class="disclosure"><a href="/terms">${htmlText('account.services.terms2')}</a> · <a href="https://solpbc.org/privacy#private-network">${htmlText('account.portal.privacy')}</a></p>`;
}

export function renderPrivateNetworkLanding({ signInHref = '/?signin', splRetired = false } = {}) {
  if (splRetired) {
    return layout({
      title: t('account.services.privatenetwork'),
      body: brandbarSignin(signInHref)
        + `\n<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.services')}</a>
<h1>${htmlText('account.services.privatenetwork')}</h1>
<p class="hero-tag">${htmlText('account.services.builtin')}</p>
<p class="lead">${htmlText('account.services.privatenetworkfreelead')}</p>
${brandlock()}
${privateNetworkFreeBeatsAndStatus()}`,
    });
  }
  return layout({
    title: t('account.services.privatenetwork'),
    body: brandbarSignin(signInHref)
      + `\n<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.services')}</a>
<h1>${htmlText('account.services.privatenetwork')}</h1>
<p class="hero-tag">${htmlText('account.billing.yourprivatenetwork')}</p>
<p class="lead">${htmlText('account.services.reachyourjournalfromyourphoneyour')}</p>
${brandlock()}
<div class="card">
  ${beat(IC_NET, t('account.services.yourownnetworkalwaysfree'), t('account.services.onsamewifioroveryourown'))}
  ${beat(IC_GLOBE, t('account.services.yourprivatenetworkfromanywhere'), t('account.services.solpbcrunsblindrelaysoyour2'))}
  ${beat(IC_VAULT, t('account.services.blindbyconstruction'), "" + htmlText('account.services.therelaypassesalongencryptedbytesitcantreadsol') + " <strong>" + htmlText('account.services.cannotseeyourtraffic') + "</strong>" + htmlText('account.services.theresnokeytorevealbydesignnotbypromise.v2') + "")}
</div>
<div class="card">
  <div class="pricecard">
    <div><div class="big">${usdSign()}20 <span class="price"><span class="per">${htmlText('account.services.year')}</span></span></div><div class="alt">${htmlText('account.services.or249monthtaxincludedper')}</div></div>
    <a class="btn primary" href="${escAttr(signInHref)}">${htmlText('account.portal.signin')}</a>
  </div>
  <p class="free-note" style="margin:14px 0 0">${htmlText('account.services.youneverhavepayusonyour')}</p>
</div>
<p class="disclosure">${htmlText('account.services.opensource')} <a href="/terms">${htmlText('account.services.terms2')}</a></p>`,
  });
}

export function renderBackupLanding({ menu = null } = {}) {
  return layout({
    title: t('account.services.encryptedbackup'),
    body: (menu ? topbar(menu) : brandbarSignin('/services/backup'))
      + `\n<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.services')}</a>
<h1>${htmlText('account.services.encryptedbackup')}</h1>
<p class="lead">${htmlText('account.services.keepanencryptedcopyyourjournalsomewhere2')}</p>
${brandlock()}
<div class="card">
  ${beat(IC_BACKUP, t('account.services.yourownbucketalwaysfree'), t('account.services.pointsolstoneatyourownstoragebackblaze'))}
  ${beat(IC_GLOBE, t('account.services.operatedbysolpbc48year'), t('account.services.rathernotrunbucketletsolpbc'))}
  ${beat(IC_VAULT, t('account.services.encryptedbeforeitleaves'), t('account.services.yourjournalisencryptedonyourdevice'))}
</div>
<div class="card">
  <div class="pricecard">
    <div><div class="big">${usdSign()}48 <span class="price"><span class="per">${htmlText('account.services.year')}</span></span></div><div class="alt">${htmlText('account.services.or499monthtaxincludedoperated')}</div></div>
    <a class="btn primary" href="/services/backup">${htmlText(menu ? 'account.enable.seeyoursubscription' : 'account.portal.signin')}</a>
  </div>
  <p class="disclosure">${guidance('backup')}</p>
  <p class="free-note" style="margin:14px 0 0">${htmlText('account.services.youneverhavepayusbringyour')}</p>
</div>
<p class="disclosure">${htmlText('account.services.opensourceselfhostable')} <a href="/terms">${htmlText('account.services.terms2')}</a></p>`,
  });
}

export function renderNotificationsLanding({ menu = null } = {}) {
  return layout({
    title: t('account.services.notifications'),
    body: (menu ? topbar(menu) : brandbarSignin())
      + `\n<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.services')}</a>
<h1>${htmlText('account.services.notifications')}</h1>
<p class="hero-tag">${htmlText('account.services.builtin')}</p>
<p class="lead">${htmlText('account.services.notificationsreachyouonyourdeviceswhen')}</p>
${brandlock()}
<div class="card">
  ${beat(IC_PUSH_SVG, t('account.services.builtintosolstone'), t('account.services.notificationscomewithsolstonefreewithno'))}
  ${beat(IC_GLOBE, t('account.services.onyourdevices'), t('account.services.yougetshortheadsuponyour'))}
  ${beat(IC_VAULT, t('account.services.nottrackingsurface'), t('account.services.noanalyticsnobehavioralprofilingandno'))}
</div>
<div class="card">
  <div class="statusline"><span class="tag builtin">${htmlText('account.services.builtin')}</span> <span>${htmlText('account.services.turnonnotificationsoneachdeviceyouwanttohearfr')}</span></div>
</div>
<p class="disclosure"><a href="/terms">${htmlText('account.services.terms2')}</a></p>`,
  });
}

export function renderConfidentialProcessingLanding({ signInHref = '/?signin', onSale = false } = {}) {
  const offer = onSale
    ? `<div class="card">
  <div class="pricecard">
    <div><div class="big">${usdSign()}96 <span class="price"><span class="per">${htmlText('account.services.year')}</span></span></div><div class="alt">${htmlText('account.services.or999monthtaxincludedper')}</div><div class="alt">${esc(sppSize())}</div></div>
    <a class="btn primary" href="${escAttr(signInHref)}">${htmlText('account.portal.signin')}</a>
  </div>
  <p class="free-note" style="margin:14px 0 0">${esc(sppNeverPay())}</p>
</div>`
    : `<div class="card">
  <div class="statusline"><span class="tag free">${htmlText('account.services.availabletoapprovedscouts')}</span><span>${htmlText('account.services.confidentialprocessingisavailableapprovedscoutsena')}</span></div>
</div>`;
  return layout({
    title: t('account.services.confidentialprocessing'),
    body: brandbarSignin(signInHref)
      + `\n<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.services')}</a>
<h1>${htmlText('account.services.confidentialprocessing')}</h1>
<p class="lead">${htmlText('account.services.confidentialprocessingsends')} <a href="/confidential-processing/data">${htmlText('account.services.yourthinkingoffyourdevice')}</a>${htmlText('account.services.neveryourjournalwhichstaysonthedeviceitrunsoni')}</p>
${brandlock()}
<div class="card">
  ${beat(IC_CHIP, t('account.services.onhardwaresolpbcruns'), t('account.services.thinkoffyourdeviceonconfidentialhardware'))}
  ${beat(IC_VAULT, t('account.services.solpbcsownmodel'), t('account.services.modelsolpbcrunsitselfwithno'))}
  ${beat(IC_EMPTY_DATA_SVG, t('account.portal.privacy'), t('account.services.nocontentisretainednohumanreviews'))}
  ${beat(IC_GLOBE, t('account.services.yourjournaldoeschecking'), t('account.services.yourjournalmustverifyservicebeforeanything'))}
</div>
${offer}
<p class="disclosure"><a href="/terms">${htmlText('account.services.terms2')}</a></p>`,
  });
}

export function renderConfidentialProcessingData() {
  const title = t('account.portal.confidentialprocessing');
  return layout({
    title,
    body: `${brandbar()}
<a class="back" href="${SPP_SERVICE_PATH}">${BACK_SVG} ${esc(title)}</a>
<h1>${esc(title)}</h1>
<h2>${htmlText('account.portal.whatleavesyourdevice')}</h2>
<p>${htmlText('account.services.textandimagesthatgomodelfor')}</p>
<h2>${htmlText('account.services.whatdoesnt')}</h2>
<p>${htmlText('account.services.yourjournalstaysondeviceitruns')}</p>
<h2>${htmlText('account.portal.audio')}</h2>
<p>${htmlText('account.services.whenconfidentialprocessingisonandaudio')}</p>
<p>${htmlText('account.services.serviceturnsspeechtextinmemoryon')}</p>
<p>${htmlText('account.services.ifyourjournalcantverifyservice')}</p>
<p>${htmlText('account.services.transcribeaudioonserviceswitchlivesin')}</p>
<p>${htmlText('account.services.modelissameeitherwayparakeettdt')}</p>
<h2>${htmlText('account.portal.whereitgoes')}</h2>
<p>${htmlText('account.services.modelsolpbcrunsitselfnothird')}</p>
<h2>${htmlText('account.services.hardware')}</h2>
<p>${htmlText('account.services.confidentialgpusinmicrosoftazurethatsol')}</p>
<h2>${htmlText('account.services.whatskept')}</h2>
<p>${htmlText('account.services.nocontentisretainednohumanreviews2')}</p>
<h2>${htmlText('account.services.check')}</h2>
<p>${htmlText('account.services.yourjournalmustverifyservicebeforeanything3')}</p>
<h2>${htmlText('account.services.yourchoice')}</h2>
<p>${htmlText('account.services.offuntilyouturnitonturn')}</p>
<h2>${htmlText('account.services.covenants')}</h2>
<p>${htmlText('account.portal.thecovenants')} <a href="/terms">${htmlText('account.portal.terms')}</a> · <a href="https://solpbc.org/privacy">${htmlText('account.portal.privacy')}</a></p>`,
  });
}

export function renderScoutLanding({ signInHref = '/?signin', sppOnSale = false } = {}) {
  const lead = sppOnSale
    ? scoutBenefits()
    : t('account.services.scoutistesterprogramapprovedscoutscan');
  const benefit = sppOnSale
    ? t('account.services.complimentaryforapprovedscoutsturniton')
    : t('account.scout.confidentialprocessingisavailabletoapprovedsco');
  return layout({
    title: t('account.scout.scout'),
    body: brandbarSignin(signInHref)
      + `\n<a class="back" href="/">${BACK_SVG} ${htmlText('account.scout.services')}</a>
<h1>${htmlText('account.scout.scout')}</h1>
<p class="lead">${sppOnSale ? lead : esc(lead)}</p>
${brandlock()}
<div class="card">
  ${beat(IC_CHIP, t('account.scout.confidentialprocessing'), esc(benefit))}
  ${beat(IC_NET, t('account.scout.yourjournaldoesthechecking'), t('account.scout.yourjournalmustverifytheservicebeforeanythingi'))}
  ${beat(IC_SCOUT_SVG, t('account.portal.privacy'), t('account.scout.nocontentisretainednohumanreviewsitnothingisus'))}
  ${beat(IC_GLOBE, t('account.services.helpshapesolstone'), t('account.scout.sharefeedbackthroughsupportandfollowwhatschang'))}
</div>
<div class="card">
  <div class="pricecard">
    <div><div class="big" style="font-size:1.15rem">${htmlText('account.scout.free')} <span class="price"><span class="per">${htmlText('account.scout.testerprogram')}</span></span></div></div>
    <a class="btn primary" href="${escAttr(signInHref)}">${htmlText('account.services.requestscout')}</a>
  </div>
  <p class="free-note" style="margin:14px 0 0">${scoutProgramCovenant()}</p>
</div>
<p class="disclosure"><a href="/terms">${htmlText('account.scout.terms')}</a></p>`,
  });
}

export function renderSmeLanding({ menu = null } = {}) {
  return layout({
    title: 'solstone.me',
    body: (menu ? topbar(menu) : brandbarSignin('/services/solstone-me'))
      + `\n<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.services')}</a>
<h1>solstone.me</h1>
<p class="lead">${htmlText('account.services.anaddressoninternetforyourjournal2')}</p>
${brandlock()}
<div class="card">
  ${beat(IC_GLOBE, t('account.services.anaddressforyourjournal'), t('account.services.solpbcrunssolstonemerelayin'))}
  ${beat(IC_VAULT, t('account.services.blindbyconstruction'), t('account.services.yourownmachineholdsprivatekeyand'))}
  ${beat(IC_NET, t('account.services.whatanagentgets'), joinSentences(t('account.services.youchoosewhatitmayseeyourwholejournaloronlythe'), guidance('permission')))}
  ${beat(IC_GLOBE, t('account.services.whereyoumanageit'), t('account.services.yourjournalsagentsappworkswith'))}
</div>
<div class="card">
  <div class="pricecard">
    <div><div class="big">${usdSign()}5 <span class="price"><span class="per">${htmlText('account.services.year')}</span></span></div><div class="alt">${htmlText('account.renewal.taxincluded')}</div></div>
    <a class="btn primary" href="/services/solstone-me">${htmlText(menu ? 'account.enable.seeyoursubscription' : 'account.portal.signin')}</a>
  </div>
  <p class="disclosure">${guidance('sme')}</p>
  <p class="free-note" style="margin:14px 0 0">${htmlText('account.services.youneverhavepayusyourjournal')}</p>
</div>
<div class="card">
  <h2>${htmlText('account.services.oruseyourowndomain')}</h2>
  <p>${htmlText('account.services.freefromusyourjournalwalksyou')}</p>
</div>
<p class="disclosure"><a href="/terms">${htmlText('account.services.terms2')}</a></p>`,
  });
}

export function renderServicesSpl({ entitlement, plan = null, withdrawal = null, startNowBox = false, keyInfo = false, cancelContract = '', cancelOffered = false, csrf, flash = {}, menu, splRetired = false }) {
  const subscriptionName = withdrawalService('spl_hosted', splRetired);
  const flashes = billingFlashMessages(flash, entitlement) + withdrawalFlashMessages(flash, subscriptionName);
  const status = entitlement?.status || '';
  const paidThrough = billingDate(entitlement);
  const cancelPending = Boolean(entitlement?.cancel_at_period_end);
  const detailParts = [];
  if (entitlement?.enabled_at != null) detailParts.push(t('account.services.enabled2', { date: formatDate(entitlement.enabled_at) }));
  const statusDetail = detailParts.join(' · ');
  const onStatusLine = '<span class="pill on" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.on2') + '</span> ' + htmlText('account.services.nbspyourprivatenetworkison') + '';
  const controlGroup = `<div class="group">
  <div class="row" style="cursor:default">${IC_NET}<div class="body"><div class="title">${htmlText('account.services.yourprivatenetwork')}</div><div class="desc">${esc(statusDetail)}</div></div></div>
</div>`;
  const page = ({ statusLine = '', content }) => layout({
    title: t('account.services.privatenetwork2'),
    body: `${topbar(menu)}
<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.yourservices2')}</a>
${flashes}
<div class="pagehead">
  <h1>${htmlText('account.services.privatenetwork2')}</h1>
  ${statusLine ? `<p class="signed-in">${statusLine}</p>` : ''}
</div>${portalEnglishNotice()}
${content}${cancelContractLink(cancelOffered ? cancelContract : '', withdrawal, subscriptionName)}`,
  });
  const turnOff = cancelContract || cancelPending ? '' : billingPortalForm({ csrf, buttonText: t('account.services.turnoff'), buttonClass: 'btn danger', action: '/billing/cancel' });

  if (splRetired) {
    const paidSubscription = entitlement?.source === 'stripe' && (status === 'active' || status === 'past_due');
    return page({
      content: `<p class="lead">${htmlText('account.services.privatenetworkfreelead')}</p>
${brandlock()}
${privateNetworkFreeBeatsAndStatus()}
${paidSubscription ? billingPortalForm({ csrf }) : ''}
${withdrawalDoor(withdrawal)}`,
    });
  }

  if (entitlement?.source === 'comp' && status === 'active') {
    return page({
      statusLine: onStatusLine,
      content: `${controlGroup}
<p class="disclosure" style="margin-top:24px">${htmlText('account.services.freewhileyoureanapprovedscoutonyourownnetworks')} <a href="/private-network?learn">${htmlText('account.services.howitworks')}</a> · <a href="/terms">${htmlText('account.services.terms3')}</a></p>`,
    });
  }

  if (status === 'active') {
    return page({
      statusLine: onStatusLine,
      content: `${controlGroup}
${cancelPending ? `<p class="notice">${htmlText('account.services.scheduledtoturnoffon')} ${esc(paidThrough)}${fullStop()}${keepItOn(cancelContract, t('account.services.managebillingtokeepiton'))}</p>` : ''}
<div class="btn-row" style="margin-top:16px">
  ${billingPortalForm({ csrf })}
  ${turnOff}
</div>
${withdrawalDoor(withdrawal)}
<p class="disclosure" style="margin-top:24px">${renewalLead({ paidThrough, cancelPending, plan })}${htmlText('account.services.billedthroughstripeonyourownnetworksamewifiory')} <a href="/private-network?learn">${htmlText('account.services.howitworks')}</a> · <a href="/terms">${htmlText('account.services.terms3')}</a></p>`,
    });
  }

  if (status === 'past_due') {
    return page({
      statusLine: onStatusLine,
      content: `${controlGroup}
<p class="notice">${htmlText('account.services.yourlastpaymentdidntgothrough4')}</p>
${cancelPending ? `<p class="notice">${htmlText('account.services.scheduledtoturnoffon')} ${esc(paidThrough)}${fullStop()}${keepItOn(cancelContract, t('account.services.managebillingtokeepiton'))}</p>` : ''}
<div class="btn-row" style="margin-top:16px">
  ${billingPortalForm({ csrf })}
  ${turnOff}
</div>
${withdrawalDoor(withdrawal)}
<p class="disclosure" style="margin-top:24px">${htmlText('account.services.billedthroughstripeonyourownnetworksamewifiory')} <a href="/private-network?learn">${htmlText('account.services.howitworks')}</a> · <a href="/terms">${htmlText('account.services.terms3')}</a></p>`,
    });
  }

  return page({
    content: `<p class="lead">${htmlText('account.services.solpbcrunsblindrelaysoyour')}</p>
<div class="card">
  <p>${htmlText('account.services.youneverhavetopayusonyourownnetworksamewifiory')}</p>
  ${checkoutGroup({ csrf, service: withCheckout(() => contractService('spl_hosted')), startNowBox, keyInfo, rows: [
    { plan: 'annual', unitAmount: 2000, buttonText: checkoutText('account.services.payyearly'), primary: true },
    { plan: 'monthly', unitAmount: 249, buttonText: checkoutText('account.services.paymonthly'), primary: false },
  ] })}
  <p class="disclosure">${htmlText('account.services.taxincludedbilledsecurelythroughstripe')} <a href="/terms">${htmlText('account.services.terms3')}</a></p>
</div>`,
  });
}

// Enrollment and credential grants are not evidence of a completed copy.
function formatBackupRowDetail(backup) {
  if (backup.first_enrolled_at == null) return t('account.backuperase.rowdetailnostart');
  return t('account.backuperase.rowdetailstarted', { startedDate: formatDate(backup.first_enrolled_at) });
}

function backupProofMethodLabel(method) {
  if (method === 'passkey') return t('account.backuperase.metaproofpasskey');
  if (method === 'recovery_key') return t('account.backuperase.metaproofrecoverykey');
  if (method === 'lapse') return t('account.backuperase.metaprooflapse');
  return String(method || '').replaceAll('_', ' ');
}

function renderServicesSpbBackupsSection({ backups = [], receipts = [], nowMs, listLoadError = false, showWhenEmpty = true }) {
  if (listLoadError) {
    return `<div class="section-label">${htmlText('account.transparency.journalsconnectedencryptedbackup')}</div>
<div class="card" data-backups-state="unavailable">
  <p class="error" role="alert" style="margin:0">${htmlText('account.backuperase.listunavailable')}</p>
</div>`;
  }

  const pendingByInstance = new Map();
  const latestVerifiedByInstance = new Map();
  for (const r of receipts) {
    if (r.verified_at == null) {
      if (!pendingByInstance.has(r.instance_id)) pendingByInstance.set(r.instance_id, r);
    } else if (!latestVerifiedByInstance.has(r.instance_id)) {
      latestVerifiedByInstance.set(r.instance_id, r);
    }
  }

  const seenInstances = new Set();
  let activeCount = 0;
  const rows = [];

  for (const b of backups) {
    seenInstances.add(b.instance_id);
    const pending = pendingByInstance.get(b.instance_id);
    if (pending) {
      const statusHref = `/services/backup/erase/${encodeURIComponent(b.instance_id)}/status?id=${encodeURIComponent(pending.id)}`;
      rows.push(`<div class="row backup-row" data-backup-row="erasing" data-instance-id="${escAttr(b.instance_id)}">
  ${IC_BACKUP}
  <div class="body">
    <div class="title">${journalIdLabel(b.instance_id)}</div>
    <div class="desc">${esc(t('account.backuperase.rowerasingdetail', { acceptedTime: formatDeadline(pending.accepted_at) }))}</div>
  </div>
  <div class="trail">
    <span class="pill erasing"><span class="dot"></span>${htmlText('account.backuperase.pillerasing')}</span>
    <a class="row-action neutral" href="${escAttr(statusHref)}">${htmlText('account.backuperase.rowviewstatuscta')}</a>
  </div>
</div>`);
    } else {
      activeCount += 1;
      const eraseHref = `/services/backup/erase/${encodeURIComponent(b.instance_id)}`;
      rows.push(`<div class="row backup-row" data-backup-row="active" data-instance-id="${escAttr(b.instance_id)}">
  ${IC_BACKUP}
  <div class="body">
    <div class="title">${journalIdLabel(b.instance_id)}</div>
    <div class="desc">${esc(formatBackupRowDetail(b))}</div>
  </div>
  <div class="trail">
    <a class="row-action" href="${escAttr(eraseHref)}" aria-label="${escAttr(t('account.backuperase.rowerasearia', { instanceId: b.instance_id }))}">${htmlText('account.backuperase.rowerasecta')}</a>
  </div>
</div>`);
    }
  }

  for (const r of receipts) {
    if (seenInstances.has(r.instance_id)) continue;
    seenInstances.add(r.instance_id);
    if (r.verified_at == null) {
      const statusHref = `/services/backup/erase/${encodeURIComponent(r.instance_id)}/status?id=${encodeURIComponent(r.id)}`;
      rows.push(`<div class="row backup-row" data-backup-row="erasing" data-instance-id="${escAttr(r.instance_id)}">
  ${IC_BACKUP}
  <div class="body">
    <div class="title">${journalIdLabel(r.instance_id)}</div>
    <div class="desc">${esc(t('account.backuperase.rowerasingdetail', { acceptedTime: formatDeadline(r.accepted_at) }))}</div>
  </div>
  <div class="trail">
    <span class="pill erasing"><span class="dot"></span>${htmlText('account.backuperase.pillerasing')}</span>
    <a class="row-action neutral" href="${escAttr(statusHref)}">${htmlText('account.backuperase.rowviewstatuscta')}</a>
  </div>
</div>`);
    } else {
      const verified = latestVerifiedByInstance.get(r.instance_id) || r;
      const receiptHref = `/services/backup/erase/${encodeURIComponent(r.instance_id)}/status?id=${encodeURIComponent(verified.id)}`;
      rows.push(`<div class="row backup-row" data-backup-row="erased" data-instance-id="${escAttr(r.instance_id)}">
  ${IC_BACKUP}
  <div class="body">
    <div class="title">${journalIdLabel(r.instance_id)}</div>
    <div class="desc">${esc(t('account.backuperase.roweraseddetail', { verifiedTime: formatDeadline(verified.verified_at) }))}</div>
  </div>
  <div class="trail">
    <span class="pill erased"><span class="dot"></span>${htmlText('account.backuperase.pillerased')}</span>
    <a class="row-action neutral" href="${escAttr(receiptHref)}">${htmlText('account.backuperase.rowviewreceiptcta')}</a>
  </div>
</div>`);
    }
  }

  if (!rows.length) {
    if (!showWhenEmpty) return '';
    return `<div class="section-label">${htmlText('account.transparency.journalsconnectedencryptedbackup')}</div>
<div class="card" data-backups-state="empty">
  <p style="margin:0">${htmlText('account.backuperase.emptystate')}</p>
</div>`;
  }

  const lead = activeCount > 1
    ? htmlText('account.backuperase.listleadmany')
    : htmlText('account.backuperase.listleadone');
  return `<div class="section-label">${htmlText('account.transparency.journalsconnectedencryptedbackup')}</div>
${activeCount > 0 ? `<p class="meta" style="margin-bottom:10px">${joinSentences(guidance('connected'), lead)}</p>` : ''}
<div class="group" data-backups-state="list">
  ${rows.join('\n  ')}
</div>`;
}

export function renderServicesSpb({
  entitlement,
  plan = null,
  withdrawal = null,
  startNowBox = false,
  keyInfo = false,
  cancelContract = '',
  cancelOffered = false,
  csrf,
  flash = {},
  menu,
  restoreIntent = false,
  restoreCheckout = false,
  backups = [],
  receipts = [],
  hasScoutComp = false,
  lapsedAtMs = null,
  autoEraseAfterMs = null,
  serving = false,
  nowMs = Date.now(),
  listLoadError = false,
}) {
  const flashes = spbBillingFlashMessages(flash, entitlement) + withdrawalFlashMessages(flash, withdrawalService('spb_hosted'));
  const status = entitlement?.status || '';
  const paidThrough = billingDate(entitlement);
  const cancelPending = Boolean(entitlement?.cancel_at_period_end);
  const detailParts = [];
  if (entitlement?.enabled_at != null) detailParts.push(t('account.services.enabled2', { date: formatDate(entitlement.enabled_at) }));
  detailParts.push(t('account.services.operatedbysolpbc'));
  const statusDetail = detailParts.join(' · ');
  const onStatusLine = '<span class="pill on" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.covered') + '</span> ' + htmlText('account.services.encryptedbackup');
  const controlGroup = `<div class="group">
  <div class="row" style="cursor:default">${IC_BACKUP}<div class="body"><div class="title">${htmlText('account.services.encryptedbackup3')}</div><div class="desc">${esc(statusDetail)}</div></div></div>
</div>`;
  const portalActions = `<p class="disclosure">${guidance('backup')}</p>
<div class="btn-row" style="margin-top:16px">
  ${billingPortalForm({ csrf, action: '/services/backup/portal' })}
  ${cancelContract || cancelPending ? '' : billingPortalForm({ csrf, buttonText: t('account.services.cancelencryptedbackup'), buttonClass: 'btn danger', action: '/services/backup/cancel' })}
</div>`;
  const cancellationNotice = cancelPending
    ? `<p class="notice">${htmlText('account.services.scheduledtoturnoffon')} ${esc(paidThrough)}${fullStop()}${keepItOn(cancelContract, t('account.services.managebillingtokeepiton'))}</p>`
    : '';
  const howAndTerms = `<a href="/backup">${htmlText('account.services.howitworks')}</a> · <a href="/terms">${htmlText('account.services.terms3')}</a>`;
  const paidRetentionText = hasScoutComp
    ? htmlText('account.services.backupretentionpaidscout')
    : htmlText('account.services.backupretentionpaid');
  const retentionDisclosure = `<p class="disclosure" style="margin-top:24px" data-backup-retention="${hasScoutComp ? 'paid-scout' : 'paid'}">${paidRetentionText} ${howAndTerms}</p>`;
  const page = ({ statusLine = '', content }) => layout({
    title: t('account.services.encryptedbackup3'),
    body: `${topbar(menu)}
<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.yourservices2')}</a>
${flashes}
${restoreCheckout ? '<p class="notice">' + htmlText('account.services.ifyourerestoringajournalreturntoitandstartther') + '</p>' : ''}
<div class="pagehead">
  <h1>${htmlText('account.services.encryptedbackup3')}</h1>
  <p class="meta">${htmlText('account.services.operatedbysolpbc')}</p>
  ${statusLine ? `<p class="signed-in">${statusLine}</p>` : ''}
</div>${portalEnglishNotice()}
${content}${cancelContractLink(cancelOffered ? cancelContract : '', withdrawal, withdrawalService('spb_hosted'))}`,
  });

  if (entitlement?.source === 'comp' && status === 'active') {
    const backupsSection = renderServicesSpbBackupsSection({ backups, receipts, nowMs, listLoadError, showWhenEmpty: true });
    return page({
      statusLine: onStatusLine,
      content: `${controlGroup}
${backupsSection}
<p class="disclosure" style="margin-top:24px" data-backup-retention="scout">${htmlText('account.services.backupretentionscout')} ${howAndTerms}</p>`,
    });
  }

  if (status === 'active') {
    const backupsSection = renderServicesSpbBackupsSection({ backups, receipts, nowMs, listLoadError, showWhenEmpty: true });
    return page({
      statusLine: onStatusLine,
      content: `${controlGroup}
${cancellationNotice}
${portalActions}
${backupsSection}
${withdrawalDoor(withdrawal)}
${retentionDisclosure}
<p class="disclosure" style="margin-top:24px">${renewalLead({ paidThrough, cancelPending, plan })}${htmlText('account.services.billedthroughstripe')} ${howAndTerms}</p>`,
    });
  }

  if (status === 'past_due') {
    const backupsSection = renderServicesSpbBackupsSection({ backups, receipts, nowMs, listLoadError, showWhenEmpty: true });
    return page({
      statusLine: serving ? onStatusLine : '<span class="pill off" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.notcovered2') + '</span>',
      content: `${controlGroup}
<p class="notice">${htmlText('account.services.yourlastpaymentdidntgothrough2')}</p>
${cancellationNotice}
${portalActions}
${backupsSection}
${withdrawalDoor(withdrawal)}
${retentionDisclosure}
<p class="disclosure" style="margin-top:24px">${htmlText('account.services.billedthroughstripe')} ${howAndTerms}</p>`,
    });
  }

  const lapsedNotice = lapsedAtMs != null && autoEraseAfterMs != null
    ? `<p class="notice" data-backup-retention="lapsed">${esc(t('account.services.backupretentionlapsed', { date: formatDate(lapsedAtMs), erasesOn: formatDate(autoEraseAfterMs) }))}</p>`
    : '';
  const lapsedBackupsSection = renderServicesSpbBackupsSection({ backups, receipts, nowMs, listLoadError, showWhenEmpty: false });
  return page({
    content: `${lapsedNotice}
${lapsedBackupsSection}
<p class="lead"${lapsedBackupsSection ? ' style="margin-top:22px"' : ''}>${htmlText('account.services.solpbckeepsanencryptedcopyyour')}</p>
<div class="card">
  <p>${htmlText('account.services.turnonencryptedbackup2')}</p>
  <p class="disclosure">${guidance('backup')}</p>
  ${checkoutGroup({ csrf, service: withCheckout(() => contractService('spb_hosted')), startNowBox, keyInfo, action: '/services/backup/checkout', restoreIntent, rows: planRows(SPB_PLANS) })}
  <p class="disclosure">${termsText('account.services.taxincludedbilledsecurelythroughstripebypaying.v2', ['<a href="/terms">', '</a>'])}</p>
</div>
${restoreCheckout || lapsedNotice ? '' : `<p class="disclosure" style="margin-top:24px" data-backup-retention="paid">${htmlText('account.services.backupretentionpaid')} ${howAndTerms}</p>`}`,
  });
}

export function renderBackupErasePage({
  menu,
  entitlement,
  hasScoutComp = false,
  nowMs = Date.now(),
  backup,
  proofMode,
  startKnown = false,
  eligiblePasskeyCount = 0,
  earliestPasskeyCreatedAt = null,
  siblingActiveBackupCount = 0,
  accountDeletionActive = false,
  erasureAvailable = true,
}) {
  const entStatus = entitlement?.status || '';
  const isCompOnly = entitlement?.source === 'comp' && entStatus === 'active';
  const isPaidActive = (entStatus === 'active' || entStatus === 'past_due') && !isCompOnly;
  const isLapsed = !isCompOnly && !isPaidActive;
  const hasOtherBackups = siblingActiveBackupCount > 0;
  const rowDetail = formatBackupRowDetail({
    first_enrolled_at: backup.firstEnrolledAt,
    last_seen_at: backup.lastSeenAt,
  }, nowMs);
  const startedTime = startKnown && backup.firstEnrolledAt != null ? formatDeadline(backup.firstEnrolledAt) : '';

  const summaryCard = `<div class="group" style="margin-bottom:16px">
  <div class="row" style="cursor:default">
    ${IC_BACKUP}
    <div class="body">
      <div class="title">${journalIdLabel(backup.instanceId)}</div>
      <div class="desc">${esc(rowDetail)}</div>
      ${backup.lapsedAt != null && backup.autoEraseAfterMs != null
        ? `<div class="desc">${esc(t('account.backuperase.lapsedrowmeta', { erasesOn: formatDate(backup.autoEraseAfterMs) }))}</div>`
        : ''}
    </div>
  </div>
</div>`;

  if (proofMode === 'none') {
    const reason = startKnown
      ? t('account.backuperase.ineligiblereason', { instanceId: backup.instanceId })
      : t('account.backuperase.ineligiblereasonunknownstart', { instanceId: backup.instanceId });
    let lapseBody = t('account.backuperase.ineligiblelapsepaidone');
    if (isLapsed && backup.lapsedAt != null && backup.autoEraseAfterMs != null) {
      lapseBody = t('account.backuperase.ineligiblelapsealreadylapsed', {
        lapsedDate: formatDate(backup.lapsedAt),
        erasesOn: formatDate(backup.autoEraseAfterMs),
      });
    } else if (isCompOnly || hasScoutComp) {
      lapseBody = t('account.backuperase.ineligiblelapsesecondaryscout');
    } else if (hasOtherBackups) {
      lapseBody = t('account.backuperase.ineligiblelapsepaidmany');
    }

    return layout({
      title: t('account.backuperase.confirmheading'),
      body: `${topbar(menu)}
<a class="back" href="/services/backup">${BACK_SVG} ${htmlText('account.services.encryptedbackup3')}</a>
<div class="pagehead">
  <h1>${htmlText('account.backuperase.confirmheading')}</h1>
</div>
${summaryCard}
<div class="card" data-erase-state="ineligible" data-proof-mode="none">
  <h2>${htmlText('account.backuperase.ineligibleheading')}</h2>
  <p>${esc(reason)}</p>
  <details class="erase-details">
    <summary>${htmlText('account.backuperase.ineligiblewhysummary')}</summary>
    <p>${htmlText('account.backuperase.ineligiblewhybody')}</p>
  </details>
  <h2 style="margin-top:16px">${htmlText('account.backuperase.ineligibleoptionsheading')}</h2>
  <div class="option-list">
    ${isLapsed ? '' : `<div class="option-item" data-ineligible-option="computer">
      <h3>${htmlText('account.backuperase.ineligiblecomputertitle')}</h3>
      <p>${htmlText('account.backuperase.ineligiblecomputerbody')}</p>
    </div>
    <div class="option-item" data-ineligible-option="restore">
      <h3>${htmlText('account.backuperase.ineligiblerestoretitle')}</h3>
      <p>${htmlText('account.backuperase.ineligiblerestorebody')}</p>
    </div>`}
    <div class="option-item" data-ineligible-option="lapse">
      <h3>${htmlText('account.backuperase.ineligiblelapsetitle')}</h3>
      <p>${esc(lapseBody)}</p>
    </div>
  </div>
  <p class="disclosure" style="margin-top:14px">${htmlText('account.backuperase.ineligibleclosedistinction')}</p>
  <div class="btn-row" style="margin-top:16px">
    <a class="btn secondary" href="/services/backup">${htmlText('account.backuperase.backtobackupcta')}</a>
  </div>
</div>`,
    });
  }

  let safeBeatBody = hasOtherBackups
    ? htmlText('account.backuperase.beatsafepaidmany')
    : htmlText('account.backuperase.beatsafepaidone');
  if (isLapsed) {
    safeBeatBody = hasOtherBackups
      ? htmlText('account.backuperase.beatsafelapsedmany')
      : htmlText('account.backuperase.beatsafelapsedone');
  } else if (isCompOnly) {
    safeBeatBody = hasOtherBackups
      ? htmlText('account.backuperase.beatsafescoutmany')
      : htmlText('account.backuperase.beatsafescoutone');
  }

  const controlsDisabled = !erasureAvailable || accountDeletionActive;
  const disabledAttr = controlsDisabled ? ' disabled' : '';

  const passkeyDetail = eligiblePasskeyCount > 1
    ? t('account.backuperase.passkeydetailmany', { count: String(eligiblePasskeyCount), startedTime })
    : t('account.backuperase.passkeydetailone', {
      passkeyTime: formatDeadline(earliestPasskeyCreatedAt),
      startedTime,
    });
  const passkeyBlock = `<div class="method-block" data-proof-block="passkey">
  <h3>${htmlText('account.backuperase.passkeytitle')}</h3>
  <p>${esc(passkeyDetail)}</p>
  <button class="btn danger" type="button" data-erase-passkey="1"${disabledAttr}>${htmlText('account.backuperase.passkeycta')}</button>
</div>`;

  const recoveryKeyBlock = `<div class="method-block" data-proof-block="recovery-key">
  <h3>${htmlText('account.backuperase.keytitle')}</h3>
  <p>${htmlText('account.backuperase.keyintrobrowser')}</p>
  <label for="erase-recovery-key">${htmlText('account.backuperase.keyfieldlabel')}</label>
  <p class="meta" style="margin-bottom:8px">${htmlText('account.backuperase.keyfieldhint')}</p>
  <textarea id="erase-recovery-key" class="key-input" autocomplete="off" spellcheck="false" autocapitalize="characters" placeholder="${attrText('account.backuperase.keyfieldplaceholder')}"${disabledAttr}></textarea>
  <p id="erase-key-progress" class="key-progress" aria-live="polite">${esc(t('account.backuperase.keyprogresscount', { count: '0' }))}</p>
  <details class="erase-details">
    <summary>${htmlText('account.backuperase.keytrustsummary')}</summary>
    <p>${htmlText('account.backuperase.keytrustbody')}</p>
  </details>
  <button class="btn danger" type="button" data-erase-key-submit="1"${disabledAttr}>${htmlText('account.backuperase.keycta')}</button>
</div>`;

  let proofSection = '';
  if (proofMode === 'both') {
    proofSection = `<h2>${htmlText('account.backuperase.proofbothheading')}</h2>
<p>${htmlText('account.backuperase.proofbothintro')}</p>
${passkeyBlock}
${recoveryKeyBlock}`;
  } else if (proofMode === 'passkeyOnly') {
    proofSection = `<h2>${htmlText('account.backuperase.proofpasskeyonlyheading')}</h2>
<p>${esc(t('account.backuperase.proofpasskeyonlyintro', { startedTime }))}</p>
${passkeyBlock}
<details class="erase-details">
  <summary>${htmlText('account.backuperase.legacynokeysummary')}</summary>
  <p>${htmlText('account.backuperase.legacynokeybody')}</p>
</details>`;
  } else {
    let reasonLine = t('account.backuperase.keyonlyemailonly', { startedTime });
    let showNewerDetails = true;
    if (proofMode === 'keyOnlyNewer') {
      reasonLine = t('account.backuperase.keyonlynewerpasskey', { startedTime });
    } else if (proofMode === 'keyOnlyUnknown') {
      reasonLine = t('account.backuperase.keyonlyunknownstart');
      showNewerDetails = false;
    }
    proofSection = `<h2>${htmlText('account.backuperase.proofkeyonlyheading')}</h2>
<p>${esc(reasonLine)}</p>
${showNewerDetails ? `<details class="erase-details">
  <summary>${htmlText('account.backuperase.newerpasskeysummary')}</summary>
  <p>${htmlText('account.backuperase.newerpasskeybody')}</p>
</details>` : ''}
${recoveryKeyBlock}`;
  }

  return layout({
    title: t('account.backuperase.confirmheading'),
    body: `${topbar(menu)}
<a class="back" href="/services/backup">${BACK_SVG} ${htmlText('account.services.encryptedbackup3')}</a>
<div class="pagehead">
  <h1>${htmlText('account.backuperase.confirmheading')}</h1>
</div>
<div id="backup-erase-root"
  data-erase-state="confirm"
  data-proof-mode="${escAttr(proofMode)}"
  data-instance-id="${escAttr(backup.instanceId)}"
  data-err-passkey-too-new-both="${escAttr(startedTime ? t('account.backuperase.errpasskeytoonewboth', { startedTime }) : '')}"
  data-err-passkey-too-new-only="${escAttr(startedTime ? t('account.backuperase.errpasskeytoonewonly', { startedTime }) : '')}"
  data-err-key-mismatch="${escAttr(t('account.backuperase.errrecoverykeymismatch', { instanceId: backup.instanceId }))}"
  data-key-progress-template="${escAttr(t('account.backuperase.keyprogresscount', { count: '__COUNT__' }))}">
${summaryCard}
${isLapsed ? '' : `<p class="notice" data-erase-notice="local-computer">${htmlText('account.backuperase.stillhavecomputer')}</p>`}
${accountDeletionActive ? `<p class="notice" data-erase-banner="account-deletion">${htmlText('account.backuperase.erraccountdeletionactive')} <a href="/account/delete">${htmlText('account.deletion.closingyoursignin')}</a></p>` : ''}
${erasureAvailable ? '' : `<p class="notice" data-erase-banner="erasure-unavailable">${htmlText('account.backuperase.errerasureunavailable')}</p>`}
<div id="erase-error" class="error" role="alert" tabindex="-1" hidden></div>
<div class="card">
  <h2>${htmlText('account.backuperase.whathappensheading')}</h2>
  <div class="grant">
    <div class="n">1</div>
    <div>
      <div class="gt">${htmlText('account.backuperase.beaterasedtitle')}</div>
      <div class="gd">${htmlText('account.backuperase.beaterasedbody')}</div>
    </div>
  </div>
  <div class="grant">
    <div class="n">2</div>
    <div>
      <div class="gt">${htmlText('account.backuperase.beatsafetitle')}</div>
      <div class="gd">${safeBeatBody}</div>
    </div>
  </div>
  <div class="grant">
    <div class="n">3</div>
    <div>
      <div class="gt">${htmlText('account.backuperase.beattimingtitle')}</div>
      <div class="gd">${htmlText('account.backuperase.beattimingbody')}</div>
    </div>
  </div>
  <details class="erase-details">
    <summary>${htmlText('account.backuperase.timingdisclosuresummary')}</summary>
    <p>${htmlText('account.backuperase.timingdisclosurebody')}</p>
  </details>
  <label class="ack">
    <input id="erase-ack" type="checkbox" name="confirmation" value="yes" required>
    <span>${htmlText('account.backuperase.acksolecopy')}</span>
  </label>
  ${proofSection}
  <div class="btn-row" style="margin-top:8px">
    <a class="btn secondary" href="/services/backup">${htmlText('account.backuperase.keepbackupcta')}</a>
  </div>
</div>
</div>`,
    afterMain: `<script>${backupEraseJs()}</script>`,
  });
}

export function renderBackupEraseStatusPage({
  menu,
  entitlement,
  hasScoutComp = false,
  remainingActiveBackups = 0,
  receipt,
}) {
  const isVerified = receipt.verifiedAt != null;
  const entStatus = entitlement?.status || '';
  const isCompOnly = entitlement?.source === 'comp' && entStatus === 'active';
  const isPaidActive = (entStatus === 'active' || entStatus === 'past_due') && !isCompOnly;
  const cancelPending = Boolean(entitlement?.cancel_at_period_end);
  let reminder = '';
  if (isCompOnly) {
    reminder = t('account.backuperase.billingstillonscout');
  } else if (isPaidActive) {
    if (cancelPending) {
      reminder = hasScoutComp ? t('account.backuperase.billingstillonscout') : '';
    } else {
      reminder = remainingActiveBackups > 0
        ? t('account.backuperase.billingstillonpaidothersleft')
        : cancelQuote('account.backuperase.billingstillonpaidnoneleft');
    }
  }
  const proofLabel = backupProofMethodLabel(receipt.method);
  const acceptedText = formatDeadline(receipt.acceptedAt);
  const statusHref = `/services/backup/erase/${encodeURIComponent(receipt.instanceId)}/status?id=${encodeURIComponent(receipt.id)}`;

  if (!isVerified) {
    return layout({
      title: t('account.backuperase.erasingheading'),
      body: `${topbar(menu)}
<a class="back" href="/services/backup">${BACK_SVG} ${htmlText('account.services.encryptedbackup3')}</a>
<div class="pagehead">
  <h1>${htmlText('account.backuperase.erasingheading')}</h1>
  <p class="signed-in"><span class="pill erasing"><span class="dot"></span>${htmlText('account.backuperase.pillerasing')}</span></p>
</div>
<div class="card" data-erase-state="erasing" data-receipt-id="${escAttr(receipt.id)}" data-instance-id="${escAttr(receipt.instanceId)}">
  <div class="waiting" style="align-items:flex-start;margin-bottom:12px">
    <span class="spinner" aria-hidden="true" style="margin-top:3px"></span>
    <h2 style="margin:0">${esc(t('account.backuperase.erasingheadline', { instanceId: receipt.instanceId }))}</h2>
  </div>
  <p>${htmlText('account.backuperase.erasingbody')}</p>
  <dl class="meta-dl">
    <div class="meta-dl-row"><dt>${htmlText('account.backuperase.metaconfirmedwith')}</dt><dd>${esc(proofLabel)}</dd></div>
    <div class="meta-dl-row"><dt>${htmlText('account.backuperase.metaaccepted')}</dt><dd>${esc(acceptedText)}</dd></div>
    <div class="meta-dl-row"><dt>${htmlText('account.backuperase.metacleanup')}</dt><dd>${htmlText('account.backuperase.metacleanupinprogress')}</dd></div>
  </dl>
  ${reminder ? `<p class="notice">${esc(reminder)}</p>` : ''}
  <details class="erase-details">
    <summary>${htmlText('account.backuperase.erasingdetailssummary')}</summary>
    <p>${htmlText('account.backuperase.erasingdetailsbody')}</p>
  </details>
  <div class="btn-row">
    <a class="btn primary" href="${escAttr(statusHref)}">${htmlText('account.backuperase.checkstatuscta')}</a>
    <a class="btn secondary" href="/services/backup">${htmlText('account.backuperase.backtobackupcta')}</a>
  </div>
</div>`,
    });
  }

  return layout({
    title: t('account.backuperase.verifiedheading'),
    body: `${topbar(menu)}
<a class="back" href="/services/backup">${BACK_SVG} ${htmlText('account.services.encryptedbackup3')}</a>
<div class="pagehead">
  <h1>${htmlText('account.backuperase.verifiedheading')}</h1>
  <p class="signed-in"><span class="pill erased"><span class="dot"></span>${htmlText('account.backuperase.pillerased')}</span></p>
</div>
<div class="card" data-erase-state="verified" data-receipt-id="${escAttr(receipt.id)}" data-instance-id="${escAttr(receipt.instanceId)}">
  <h2 style="display:flex;align-items:flex-start;gap:9px;font-size:1.12rem;margin-bottom:10px"><span style="flex:none;display:inline-flex;margin-top:2px">${CHECK_SVG}</span><span>${esc(t('account.backuperase.verifiedheadline', { instanceId: receipt.instanceId }))}</span></h2>
  <p>${htmlText('account.backuperase.verifiedbody')}</p>
  <dl class="meta-dl">
    <div class="meta-dl-row"><dt>${htmlText('account.backuperase.metaconfirmedwith')}</dt><dd>${esc(proofLabel)}</dd></div>
    <div class="meta-dl-row"><dt>${htmlText('account.backuperase.metaaccepted')}</dt><dd>${esc(acceptedText)}</dd></div>
    <div class="meta-dl-row"><dt>${htmlText('account.backuperase.metaverifiedempty')}</dt><dd>${esc(formatDeadline(receipt.verifiedAt))}</dd></div>
  </dl>
  ${reminder ? `<p class="notice">${esc(reminder)}</p>` : ''}
  <p class="disclosure" style="margin-top:10px">${htmlText('account.backuperase.transparencynote')}</p>
  <div class="btn-row" style="margin-top:16px">
    <a class="btn primary" href="/services/backup">${htmlText('account.backuperase.backtobackupcta')}</a>
    <a class="btn secondary" href="/transparency">${htmlText('account.transparency.datatransparency')}</a>
  </div>
</div>`,
  });
}

export function smeJournalUpdateNotice() {
  return t('account.portal.yourjournalneedsanupdatebeforeit');
}

// solstone.me is sold yearly only, from its own form.
const SME_PLAN = { plan: 'annual', unitAmount: 500 };
const SPP_PLANS = [{ plan: 'annual', unitAmount: 9600 }, { plan: 'monthly', unitAmount: 999 }];
const SPB_PLANS = [{ plan: 'annual', unitAmount: 4800 }, { plan: 'monthly', unitAmount: 499 }];
// The service page's two rows, yearly first.
const planRows = (plans) => plans.map((plan) => (plan.plan === 'annual'
  ? { ...plan, buttonText: checkoutText('account.services.payyearly'), primary: true }
  : { ...plan, buttonText: checkoutText('account.services.paymonthly'), primary: false }));

export function renderServicesSme({ entitlement, plan = null, withdrawal = null, startNowBox = false, keyInfo = false, cancelContract = '', cancelOffered = false, csrf, flash = {}, menu, journalUpdateNotice = false }) {
  const flashes = smeBillingFlashMessages(flash, entitlement) + withdrawalFlashMessages(flash, 'solstone.me');
  const updateNotice = journalUpdateNotice
    ? `<p class="notice" data-notice="sme-journal-update">${esc(smeJournalUpdateNotice())}</p>`
    : '';
  const status = entitlement?.status || '';
  const paidThrough = billingDate(entitlement);
  const cancelPending = Boolean(entitlement?.cancel_at_period_end);
  const detailParts = [];
  if (entitlement?.enabled_at != null) detailParts.push(t('account.services.coveredsince2', { date: formatDate(entitlement.enabled_at) }));
  detailParts.push(t('account.services.operatedbysolpbc'), t('account.services.turnitonfromyourjournal'));
  const coveredPill = '<span class="pill on" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.covered2') + '</span>';
  const controlGroup = `<div class="group">
  <div class="row" style="cursor:default">${IC_GLOBE}<div class="body"><div class="title">solstone.me</div><div class="desc">${esc(detailParts.join(' · '))}</div></div></div>
</div>`;
  const portalActions = `<p class="disclosure">${guidance('sme')}</p>
<div class="btn-row" style="margin-top:16px">
  ${billingPortalForm({ csrf, action: `${SME_SERVICE_PATH}/portal` })}
  ${cancelContract || cancelPending ? '' : billingPortalForm({ csrf, buttonText: t('account.services.cancelsolstoneme'), buttonClass: 'btn danger', action: `${SME_SERVICE_PATH}/cancel` })}
</div>`;
  const cancellationNotice = cancelPending
    ? `<p class="notice">${htmlText('account.services.yoursolstonemecoverageisscheduledtoendon')} ${esc(paidThrough)}${fullStop()}${keepItOn(cancelContract, t('account.services.managebillingtokeepit'))}</p>`
    : '';
  const page = ({ statusLine = '', content }) => layout({
    title: 'solstone.me',
    body: `${topbar(menu)}
<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.yourservices2')}</a>
${flashes}
${updateNotice}
<div class="pagehead">
  <h1>solstone.me</h1>
  <p class="meta">${htmlText('account.services.operatedbysolpbc')}</p>
  ${statusLine ? `<p class="signed-in">${statusLine}</p>` : ''}
</div>${portalEnglishNotice()}
${content}${cancelContractLink(cancelOffered ? cancelContract : '', withdrawal, 'solstone.me')}`,
  });

  if (entitlement?.source === 'comp' && status === 'active') {
    return page({
      statusLine: coveredPill,
      content: `${controlGroup}
<p class="disclosure" style="margin-top:24px">${htmlText('account.services.freewhileyoureanapprovedscout2')}</p>`,
    });
  }

  if (status === 'active') {
    return page({
      statusLine: t('account.services.nbspyourpaymentisuptodate', { coveredPill }),
      content: `${controlGroup}
${cancellationNotice}
${portalActions}
${withdrawalDoor(withdrawal)}
<p class="disclosure" style="margin-top:24px">${renewalLead({ paidThrough, cancelPending, plan })}${htmlText('account.services.billedthroughstripe')}</p>`,
    });
  }

  if (status === 'past_due') {
    return page({
      statusLine: t('account.services.yourlastpaymentneedsattention'),
      content: `${controlGroup}
<p class="notice">${htmlText('account.services.yourlastpaymentdidntgothrough2')}</p>
${cancellationNotice}
${portalActions}
${withdrawalDoor(withdrawal)}
<p class="disclosure" style="margin-top:24px">${htmlText('account.services.billedthroughstripe')}</p>`,
    });
  }

  return page({
    content: `<p class="lead">${htmlText('account.services.anaddressoninternetforyourjournal')}</p>
<div class="card">
  <h2>${htmlText('account.enable.relaycantreadwhatpassesthrough')}</h2>
  <p>${htmlText('account.services.solpbcseesanencryptedconnection')}</p>
  <details class="erase-details">
    <summary>${htmlText('account.services.whatsolpbccansee')}</summary>
    <p>${htmlText('account.services.yourownmachineholdsprivatekeyand')}</p>
  </details>
</div>
<div class="card">
  <form method="post" action="${escAttr(`${SME_SERVICE_PATH}/checkout`)}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="plan" value="annual">
  <p class="disclosure">${guidance('sme')}</p>
    <p><strong>${esc(planTitle(SME_PLAN))}</strong></p>
    ${keyInfo ? keyInformation([SME_PLAN], 'solstone.me') : ''}${startNowBox ? startNowField() : ''}
    <div class="btn-row" style="margin-top:16px">
      <button class="btn primary" type="submit"${paymentLanguage()}>${esc(checkoutText('account.services.payyearly'))}</button>
    </div>
  </form>
  <p class="disclosure">${termsText('account.services.taxincludedbilledsecurelythroughstripecomplime.v2', ['<a href="/terms">', '</a>'])}</p>
</div>
<p class="disclosure" style="margin-top:24px"><strong>${htmlText('account.services.youneverhavetopayus')}</strong> ${htmlText('account.services.yourjournaldoesntneedsolpbctobereachableatunne')}</p>`,
  });
}

// Why no one has to pay for confidential processing: the same thinking runs on the owner's own
// machine, or with their own provider, with sol pbc out of the path.
export function sppNeverPay() {
  return t('account.portal.youneverhavepayusyourjournal');
}

// What a plan is sized for, on the price card. The unit is the journal; a computer and a phone
// describe its size. The checkout card carries the plan terms, which already say it.
const sppSize = () => t('account.portal.sizedforonejournalwithcomputerand');

// One subscription covers one journal (terms § 3: per journal, not per device).
const sppOneJournal = () => t('account.portal.onesubscriptioncoversonejournalturnit');

export function renderServicesSpp({
  entitlement,
  menu,
  onSale = false,
  serving = false,
  journals = [],
  plan = null,
  withdrawal = null,
  startNowBox = false,
  cancelContract = '',
  cancelOffered = false,
  keyInfo = false,
  csrf = '',
  flash = {},
  planTerms = '',
}) {
  const status = entitlement?.status || '';
  const page = ({ statusLine, content, flashes = '' }) => layout({
    title: t('account.services.confidentialprocessing2'),
    body: `${topbar(menu)}
<a class="back" href="/">${BACK_SVG} ${htmlText('account.services.yourservices2')}</a>
${flashes}
<div class="pagehead">
  <h1>${htmlText('account.services.confidentialprocessing2')}</h1>
  ${onSale ? '<p class="meta">' + htmlText('account.services.operatedbysolpbc') + '</p>' : ''}
  ${statusLine ? `<p class="signed-in">${statusLine}</p>` : ''}
</div>${portalEnglishNotice()}
${content}${cancelContractLink(cancelOffered ? cancelContract : '', withdrawal, withdrawalService('spp_hosted'))}`,
  });

  if (!onSale) {
    if (status === 'active') {
      return page({
        statusLine: '<span class="pill on" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.available2') + '</span> ' + htmlText('account.services.nbspconfidentialprocessingisavailabletothissig') + '',
        content: `<div class="group">
  <div class="row" style="cursor:default">${IC_CHIP}<div class="body"><div class="title">${htmlText('account.services.confidentialprocessing2')}</div><div class="desc">${htmlText('account.services.availableenablefromyourjournal')}</div></div></div>
</div>
<p class="disclosure" style="margin-top:24px">${htmlText('account.services.yourjournalmustverifytheservicebeforeanythingi')} <a href="/terms">${htmlText('account.services.terms3')}</a></p>
<p class="disclosure">${htmlText('account.services.transcribeaudioonserviceswitchlivesin2')}</p>`,
      });
    }

    return page({
      statusLine: '<span class="pill off" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.notavailable2') + '</span> ' + htmlText('account.services.nbspconfidentialprocessingisnotavailabletothis') + '',
      content: `<p class="lead">${htmlText('account.services.confidentialprocessingisavailabletoapprovedsco')} <a href="/scout">${htmlText('account.services.scout2')}</a> ${htmlText('account.services.torequestaccess')}</p>
<div class="card">
  ${beat(IC_EMPTY_DATA_SVG, t('account.portal.privacy'), t('account.services.nocontentisretainednohumanreviews'))}
  ${beat(IC_CHIP, t('account.services.thinkingleaves'), t('account.services.confidentialprocessingsendsyourthinkingoffyour'))}
</div>
<p class="disclosure" style="margin-top:24px"><a href="/scout">${htmlText('account.services.requestscoutaccess')}</a> · <a href="/terms">${htmlText('account.services.terms3')}</a></p>`,
    });
  }

  const flashes = sppBillingFlashMessages(flash, entitlement, journals.length) + withdrawalFlashMessages(flash, withdrawalService('spp_hosted'));
  const paidThrough = billingDate(entitlement);
  const cancelPending = Boolean(entitlement?.cancel_at_period_end);
  const coveredPill = '<span class="pill on" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.covered2') + '</span>';
  const detailParts = [];
  if (entitlement?.enabled_at != null) detailParts.push(t('account.services.coveredsince2', { date: formatDate(entitlement.enabled_at) }));
  detailParts.push(t('account.services.operatedbysolpbc'), t('account.services.turnitonfromyourjournal'));
  const controlGroup = `<div class="group">
  <div class="row" style="cursor:default">${IC_CHIP}<div class="body"><div class="title">${htmlText('account.services.confidentialprocessing2')}</div><div class="desc">${esc(detailParts.join(' · '))}</div></div></div>
</div>`;
  const portalActions = `<div class="btn-row" style="margin-top:16px">
  ${billingPortalForm({ csrf, action: `${SPP_SERVICE_PATH}/portal` })}
  ${cancelContract || cancelPending ? '' : billingPortalForm({ csrf, buttonText: t('account.services.cancelconfidentialprocessing'), buttonClass: 'btn danger', action: `${SPP_SERVICE_PATH}/cancel` })}
</div>`;
  const cancellationNotice = cancelPending
    ? `<p class="notice">${htmlText('account.services.yourconfidentialprocessingisscheduledtoendon')} ${esc(paidThrough)}${fullStop()}${keepItOn(cancelContract, t('account.services.managebillingtokeepit'))}</p>`
    : '';
  const howItWorks = '<a href="/confidential-processing/data">' + htmlText('account.services.whatleavesyourdevice') + '</a> · <a href="/terms">' + htmlText('account.services.terms3') + '</a>';
  // The journals the subscription covers, each with its own release, so the owner can move it.
  const journalList = journals.length
    ? `<div class="card" style="margin-top:16px">
  ${journals.length === 1
    ? (status === 'active' || serving ? `<p>${htmlText('account.services.yoursubscriptioncoversonejournaluseit')}</p>` : '')
    : `<p>${joinSentences(guidance('release', { count: journals.length }), status === 'active' || serving ? guidance('loss') : '')}</p>`}
  ${journals.length > 1 ? `<ul>${journals.map(j => `<li>${journalIdLabel(j.instance_id)}</li>`).join('')}</ul>` : ''}
  <div class="group">
  ${journals.map((j) => `<div class="row backup-row" style="cursor:default">${IC_CHIP}<div class="body"><div class="title">${journalIdLabel(j.instance_id)}</div><div class="desc">${htmlText('account.services.firstturnedon')} ${esc(formatDate(j.created_at))}</div></div><div class="trail"><form method="post" action="${escAttr(`${SPP_SERVICE_PATH}/release`)}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="instance" value="${escAttr(j.instance_id)}">
    <button class="btn secondary" type="submit">${htmlText('account.services.release')}</button>
  </form></div></div>`).join('\n  ')}
  </div>
</div>`
    : '';

  if (entitlement?.source === 'comp' && status === 'active') {
    return page({
      flashes,
      statusLine: coveredPill,
      content: `${controlGroup}
<p class="disclosure" style="margin-top:24px">${htmlText('account.services.complimentarywhileyoureanapprovedscout2')} ${howItWorks}</p>`,
    });
  }

  if (status === 'active') {
    return page({
      flashes,
      statusLine: t('account.services.nbspyourpaymentisuptodate', { coveredPill }),
      content: `${controlGroup}
${cancellationNotice}
${portalActions}
${journalList}
${withdrawalDoor(withdrawal)}
<p class="disclosure" style="margin-top:24px">${renewalLead({ paidThrough, cancelPending, plan })}${htmlText('account.services.billedthroughstripe')} ${howItWorks}</p>`,
    });
  }

  if (status === 'past_due') {
    return page({
      flashes,
      statusLine: serving ? t('account.services.yourlastpaymentneedsattention') : '<span class="pill off" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.notcovered2') + '</span>',
      content: `${controlGroup}
<p class="notice">${serving ? t('account.services.yourlastpaymentdidntgothrough2') : t('account.services.yourlastpaymentdidntgothrough')}</p>
${journalList}
${cancellationNotice}
${portalActions}
${withdrawalDoor(withdrawal)}
<p class="disclosure" style="margin-top:24px">${htmlText('account.services.billedthroughstripe')} ${howItWorks}</p>`,
    });
  }

  return page({
    flashes,
    content: `<p class="lead">${htmlText('account.services.confidentialprocessingsends2')} <a href="/confidential-processing/data">${htmlText('account.services.yourthinkingoffyourdevice2')}</a>${htmlText('account.services.neveryourjournalwhichstaysonthedeviceitrunsoni2')}</p>
<div class="card">
  <p>${htmlText('account.services.turnonconfidentialprocessing2')}</p>
  ${planTerms ? `<p class="disclosure" data-plan-terms${accountLocale() === checkoutLocale() ? '' : ` lang="${checkoutLang()}"`}>${esc(planTerms)}</p>` : ''}
  ${checkoutGroup({ csrf, service: withCheckout(() => contractService('spp_hosted')), startNowBox, keyInfo, action: `${SPP_SERVICE_PATH}/checkout`, rows: planRows(SPP_PLANS) })}
  <p class="disclosure">${joinSentences(esc(sppOneJournal()), termsText('account.services.taxincludedbilledsecurelythroughstripecomplime.v2', ['<a href="/terms">', '</a>']))}</p>
</div>
<p class="disclosure" style="margin-top:24px">${esc(sppNeverPay())}</p>`,
  });
}

function sppBillingFlashMessages(flash, entitlement, remaining) {
  const messages = [];
  if (flash.checkout === 'invalid') messages.push(t('account.billing.chooseyearlyormonthlybilling'));
  if (flash.checkout === 'email') messages.push(t('account.billing.billingneedsanemailaddressonyour'));
  if (flash.checkout === 'error') messages.push(t('account.billing.billingcouldntstarttryagain'));
  if (flash.checkout === 'comped' && entitlement?.source === 'comp' && entitlement.status === 'active') messages.push(t('account.billing.confidentialprocessingisalreadycomplimentaryforyou'));
  if (flash.checkout === 'covered' && entitlement?.source === 'stripe' && ['active', 'past_due'].includes(entitlement.status)) messages.push(t('account.billing.thissigninalreadyhassubscription'));
  if (flash.journal === 'released' && !remaining) messages.push(t('account.billing.releasedthatjournalnolongerusesyour'));
  if (flash.journal === 'missing') messages.push(t('account.billing.thatjournalwasalreadyreleased'));
  if (flash.billing === 'missing') messages.push(t('account.billing.billingmanagementisavailableoncepaymenthas'));
  if (flash.billing === 'error') messages.push(t('account.billing.billingmanagementdidntopentryagain'));
  if (flash.checkout === 'success' && !['active', 'past_due'].includes(entitlement?.status)) {
    return `<p class="notice">${guidance('pending')} <a href="/support">${htmlText('account.portal.support')}</a></p>`;
  }
  return messages.map((message) => `<p class="notice">${esc(message)}</p>`).join('');
}

// === billing ===

// One state per paid service, or null when the service has no place on the billing page:
// never subscribed, or a scout row that has ended.
export function billingEntryState(entitlement) {
  if (!entitlement) return null;
  if (entitlement.source === 'comp') return entitlement.status === 'active' ? 'scout' : null;
  if (entitlement.source !== 'stripe') return null;
  if (entitlement.status === 'past_due') return 'past_due';
  if (entitlement.status === 'active') return entitlement.cancel_at_period_end ? 'stopping' : 'renews';
  if (entitlement.status === 'lapsed' || entitlement.status === 'canceled') return 'stopped';
  return null;
}

// What keeps working through a failed payment, as each service page says it.
function billingPastDue(service) {
  const messages = {
    spl_hosted: t('account.portal.lastpaymentdidntgothroughreaching'),
    spb_hosted: t('account.portal.lastpaymentdidntgothroughmanage2'),
    sme_hosted: t('account.portal.lastpaymentdidntgothroughyour'),
    spp_hosted: t('account.portal.lastpaymentdidntgothroughmanage'),
  };
  return messages[service];
}

function billingStateLine({ service, entitlement, state, plan, retiredRelay }, nowSeconds, rulesCancel = '') {
  const date = billingDate(entitlement, state === 'stopping');
  if (retiredRelay) {
    if (state === 'scout') return t('account.services.privatenetworkfreebuiltinrowsignedin');
    if (state === 'renews' || state === 'past_due') {
      const period = date ? t('account.billing.currentperiodends', { date }) : '';
      if (state === 'past_due') return [t('account.services.yourlastpaymentneedsattention'), period].filter(Boolean).join(' · ');
      return period || t('account.services.privatenetworkfreebuiltinrowsignedin');
    }
  }
  if (state === 'scout') return service === 'spp_hosted' ? t('account.billing.complimentarywhileyoureanapprovedscout') : t('account.billing.freewhileyoureanapprovedscout');
  if (state === 'past_due') return billingPastDue(service);
  if (state === 'stopping') {
    const keep = retiredRelay ? '' : keepItOn(rulesCancel, t('account.billing.managebillingtokeepit'));
    return date ? t('account.billing.scheduledtostopon', { date, keep }) : t('account.billing.scheduledtostopattheendofthepaidperiod', { keep });
  }
  if (state === 'stopped') {
    return date && entitlement.current_period_end <= nowSeconds ? t('account.billing.stoppedon2', { date }) : t('account.billing.stopped');
  }
  if (!date) return plan ? t('account.billing.renewsautomaticallyat2', { price: formatPlanPrice(plan), tax: taxWords(plan) }) : t('account.billing.renewsautomatically');
  return plan ? t('account.billing.renewsonat2', { date, price: formatPlanPrice(plan), tax: taxWords(plan) }) : t('account.billing.renewsonthepricedidntloadmanagebillingtoseeit', { date });
}

function billingTrail({ state, plan, retiredRelay }) {
  if (retiredRelay) return '';
  if (state === 'scout') return '<span class="tag free">' + htmlText('account.billing.scout') + '</span>';
  if (state === 'stopped') return pill('off', t('account.billing.stopped'));
  if (!plan) return '';
  return `<span class="price">${formatPlanPrice(plan)}<span class="per">/${htmlText(plan.interval === 'year' ? 'account.billing.peryearshort' : 'account.billing.permonthshort')}</span></span>`;
}

const BILLING_ICONS = { spl_hosted: IC_NET, spb_hosted: IC_BACKUP, sme_hosted: IC_GLOBE, spp_hosted: IC_CHIP };

export function renderBilling({ entries, hasCustomer, separateCustomers = false, csrf, flash = {}, menu, nowSeconds, cancelContract = '' }) {
  const flashes = [];
  if (flash.billing === 'missing') flashes.push(t('account.billing.billingmanagementopensonceyouvepaid'));
  if (flash.billing === 'error') flashes.push(t('account.billing.billingmanagementdidntopentryagain2'));
  // Each paid entry's door, then, with the subscription rules on, its own "cancel contracts here".
  const doors = entries
    .map((entry) => [
      withdrawalDoor(entry.withdrawal, { serviceName: contractName(entry), service: entry.service }),
      billingCancelContract(entry),
    ].filter(Boolean).join('\n'))
    .filter(Boolean)
    .join('\n');
  // With no paid entry to carry one, the page still carries the cancel function's own link.
  const cancelLink = entries.some((entry) => entry.cancelContract) ? '' : cancelContractLink(cancelContract);
  const list = entries.length
    ? `<div class="group">
  ${entries.map((entry) => row(escAttr(entry.href), BILLING_ICONS[entry.service], esc(entry.name), esc(billingStateLine(entry, nowSeconds, cancelContract)), billingTrail(entry))).join('\n  ')}
</div>${doors ? `\n${doors}` : ''}`
    : `<div class="card">
  <div class="empty">
    ${IC_BILLING_SVG}
    <h2>${htmlText('account.billing.youdontpayforanything')}</h2>
    <p>${htmlText('account.billing.nopaidserviceisonyoursign')}</p>
    <a class="btn primary" href="/">${htmlText('account.billing.seeservices')}</a>
  </div>
</div>`;
  const history = entries.filter(entry => entry.entitlement?.source === 'stripe' && entry.entitlement.source_ref);
  const manage = separateCustomers
    ? `${history.length ? `<p class="intro" style="margin:22px 0 12px">${htmlText('account.billing.stripeholdsyourcardseparate')}</p>` : ''}${history.map(entry => `<div class="card"><h2>${esc(entry.name)}</h2>${billingPortalForm({ csrf, action: '/billing/manage', service: entry.service })}</div>`).join('')}\n<p class="disclosure">${linkedSentence(htmlText('account.billing.needhelpwithbilling'), `<a href="/support">${htmlText('account.portal.support')}</a>`)}</p>`
    : hasCustomer
    ? `<div class="card" style="margin-top:22px">
  <p>${htmlText('account.billing.stripeholdsyourcardyourreceiptsand')}</p>
  ${billingPortalForm({ csrf, action: '/billing/manage' })}
</div>`
    : '';
  return layout({
    title: t('account.billing.billing'),
    body: `${topbar(menu)}
<a class="back" href="/">${BACK_SVG} ${htmlText('account.billing.yourservices2')}</a>
${flashes.map((message) => `<p class="notice">${esc(message)}</p>`).join('')}
<div class="pagehead">
  <h1>${htmlText('account.billing.billing')}</h1>
</div>${portalEnglishNotice()}
${entries.length && entries.every(entry => entry.state === 'scout')
    ? `<p class="intro">${htmlText('account.billing.nopaidserviceisonyoursign')}</p>`
    : entries.length ? `<p class="intro">${htmlText('account.billing.servicesyoupaysolpbcforwhat')}</p>` : ''}
${flash.billing === 'cancel' && !entries.some(entry => entry.cancelContract)
    ? `<p class="notice" role="status">${entries.every(entry => ['scout', 'stopped'].includes(entry.state)) ? guidance('cancel') + ' ' : ''}<a href="/support">${htmlText('account.portal.support')}</a></p>`
    : ''}
${flash.billing === 'return' ? `<p class="notice" role="status">${guidance('pending')} <a href="/support">${htmlText('account.portal.support')}</a></p>` : ''}
${list}
${manage}${cancelLink}`,
  });
}

// === sign-in surfaces ===

export function renderSignInShell({ sessionCount, passkeyCount, emailCount = 0, menu }) {
  return layout({
    title: t('account.portal.yoursignin'),
    body: `${topbar(menu)}
<a class="back" href="/">${BACK_SVG} ${htmlText('account.portal.yourservices')}</a>
<h1>${htmlText('account.portal.yoursignin')}</h1>
<p class="lead">${htmlText('account.signin.howyougetintothispagemanage')}</p>
<div class="group">
  <a class="row" href="/sign-in/sessions">
    ${IC_SESSION_SVG}
    <div class="body">
      <div class="title">${htmlText('account.portal.sessions')}</div>
      <div class="desc">${htmlText('account.signin.devicesandphonessignedinrightnow')}</div>
    </div>
    <div class="trail"><span class="meta" style="margin:0">${esc(countText('account.portal.sessionsactive', { count: sessionCount }))}</span>${CHEVRON_SVG}</div>
  </a>
  <a class="row" href="/sign-in/passkeys">
    ${IC_PASSKEY_SVG}
    <div class="body">
      <div class="title">${htmlText('account.portal.passkeys')}</div>
      <div class="desc">${htmlText('account.signin.howyousigninaddmorethan')}</div>
    </div>
    <div class="trail"><span class="meta" style="margin:0">${esc(passkeyCount)}</span>${CHEVRON_SVG}</div>
  </a>
  <a class="row" href="/sign-in/emails">
    ${IC_EMAIL_SVG}
    <div class="body">
      <div class="title">${htmlText('account.signin.emailaddresses')}</div>
      <div class="desc">${htmlText('account.signin.foronetimecodewhenyoudon')}</div>
    </div>
    <div class="trail"><span class="meta" style="margin:0">${esc(emailCount)}</span>${CHEVRON_SVG}</div>
  </a>
</div>`,
  });
}

function emailBadgeLabel(badge) {
  const badges = {
    primary: t('account.emails.primary'),
    verified: t('account.emails.verified'),
    unverified: t('account.emails.unverified'),
  };
  return badges[badge] ?? badge;
}

export function renderSignInEmails({ rows, addError = '', removeError = '', menu }) {
  const rowHtml = rows.map((row) => {
    const actionBase = `/sign-in/emails/${escAttr(row.id)}`;
    const badgeClass = row.badge === 'unverified' ? 'off' : 'on';
    const badge = `<span class="pill ${badgeClass}" style="margin-left:4px"><span class="dot"></span>${esc(emailBadgeLabel(row.badge))}</span>`;
    const expiry = row.expiryText ? `<div class="meta">${esc(row.expiryText)}</div>` : '';
    const makePrimary = row.badge === 'verified'
      ? `<form method="post" action="${actionBase}/make-primary"><button class="btn secondary" type="submit">${htmlText('account.signin.makeprimary')}</button></form>`
      : '';
    const remove = row.badge === 'primary'
      ? ''
      : `<form method="post" action="${actionBase}/remove"><button class="btn danger" type="submit">${htmlText('account.emails.remove')}</button></form>`;
    const verify = row.badge === 'unverified' && row.addressAvailable !== false
      ? `<a class="btn secondary" href="/sign-in/emails/verify?address=${escAttr(row.encodedAddress)}">${htmlText('account.emails.verify')}</a>`
      : '';
    const actions = [verify, makePrimary, remove].filter(Boolean).join('');
    const trail = actions ? `<div class="trail">${actions}</div>` : '';
    return `<div class="row" style="cursor:default">
  <div class="body">
    <div class="title">${esc(row.address)}${badge}</div>
    <div class="desc">${esc(row.addedText)}</div>
    ${expiry}
  </div>
  ${trail}
</div>`;
  }).join('');
  const addErrorHtml = addError ? `<p class="error">${esc(addError)}</p>` : '';
  const removeErrorHtml = removeError ? `<p class="error">${esc(removeError)}</p>` : '';
  const emptyState = rows.length === 0 ? '<p>' + htmlText('account.signin.noemailaddressesforyoursignin') + '</p>' : '';
  const groupHtml = rowHtml ? `<div class="group">${rowHtml}</div>` : '';
  return layout({
    title: t('account.emails.emailaddresses'),
    body: `${topbar(menu)}
<a class="back" href="/sign-in">${BACK_SVG} ${htmlText('account.emails.yoursignin')}</a>
<h1>${htmlText('account.emails.emailaddresses')}</h1>
${removeErrorHtml}
${emptyState}
${groupHtml}
<div class="card">
  <h2>${htmlText('account.signin.addanemail')}</h2>
  ${addErrorHtml}
  <form method="post" action="/sign-in/emails/add">
    <label for="address">${htmlText('account.emails.email')}</label>
    <input id="address" type="email" name="address" autocomplete="email" required placeholder="you@example.com" maxlength="254">
    <button class="btn primary" type="submit">${htmlText('account.signin.addanemail')}</button>
  </form>
</div>`,
  });
}

export function renderEmailVerify({
  address = '',
  addressInputValue = '',
  error = '',
  alreadyVerified = false,
  canResend = true,
  menu,
}) {
  if (alreadyVerified) {
    return layout({
      title: t('account.email.verifyemail'),
      body: `${topbar(menu)}
<a class="back" href="/sign-in/emails">${BACK_SVG} ${htmlText('account.emails.emailaddresses')}</a>
<h1>${htmlText('account.email.verifyemail')}</h1>
<p class="notice">${htmlText('account.email.thisemailisalreadyverifiedforyour')}</p>
<a class="btn secondary" href="/sign-in/emails">${htmlText('account.email.backemailaddresses')}</a>`,
    });
  }
  const errorHtml = error ? `<p class="error">${esc(error)}</p>` : '';
  const addressFieldHtml = address
    ? `<input type="hidden" name="address" value="${escAttr(address)}">`
    : `<label for="verify-address">${htmlText('account.emails.email')}</label><input id="verify-address" type="email" name="address" value="${escAttr(addressInputValue)}" required autocomplete="email" placeholder="you@example.com" maxlength="254">`;
  const subhead = address
    ? `<strong>${esc(address)}</strong>`
    : '';
  return layout({
    title: t('account.email.verifyemail'),
    afterMain: filterCode,
    body: `${topbar(menu)}
<a class="back" href="/sign-in/emails">${BACK_SVG} ${htmlText('account.emails.emailaddresses')}</a>
<h1>${htmlText('account.email.verifyemail')}</h1>
${subhead ? `<p class="lead">${subhead}</p>` : ''}
${errorHtml}
<div class="card">
  <form method="post" action="/sign-in/emails/verify">
    ${addressFieldHtml}
    <label for="code">${htmlText('account.emails.n6digitcode')}</label>
    <input id="code" class="code" name="code" inputmode="numeric" pattern="${codePattern}" autocomplete="one-time-code"${address ? ' autofocus' : ''} required>
    <button class="btn primary block" type="submit">${htmlText('account.emails.verify')}</button>
  </form>
  ${address && canResend ? `<p class="disclosure">${htmlText('account.signin.didntgetit')}</p>
  <form method="post" action="/sign-in/emails/add">
    <input type="hidden" name="address" value="${escAttr(address)}">
    <button class="btn secondary block" type="submit">${htmlText('account.signin.requestanewcode')}</button>
  </form>` : ''}
</div>`,
  });
}

// === transparency / data ===

// The one signed-in entry point to /account/export outside a deletion hold.
function transparencyExportCard() {
  return `<div class="card">
  <h2>${htmlText('account.transparency.downloadwhatsolpbcholds2')}</h2>
  <p>${htmlText('account.portal.itsonefilewhatsheld')}</p>
  <a class="btn primary block" href="/account/export">${htmlText('account.transparency.downloadwhatsolpbcholds2')}</a>
</div>`;
}

export function renderTransparency({
  signInHref = '/?signin',
  nowMs = Date.now(),
  signedIn = true,
  accountId,
  accountCreatedAt,
  lastSigninAt,
  emails,
  passkeys,
  sessions,
  menu,
  exportEnabled = false,
  records = null,
  relay = null,
  smeOnSale = false,
}) {
  if (!signedIn) {
    return layout({
      title: t('account.transparency.datatransparency'),
      body: `${brandbar()}
<h1>${htmlText('account.transparency.datatransparency')}</h1>
<a class="btn primary" href="${escAttr(signInHref)}">${htmlText('account.transparency.signintomanageyourservices')}</a>
${transparencyIntro(transparencyLeadSignedOut())}
<p class="disclosure">${htmlText('account.transparency.structureiscommitmentwhatweholdfor')}</p>`,
    });
  }

  const emailHtml = emails.map((row) => `<div class="row" style="cursor:default"><div class="body">
  <div class="title">${esc(row.address)}${row.isPrimary ? ' <span class="pill on" style="margin-left:4px"><span class="dot"></span>' + htmlText('account.transparency.primary') + '</span>' : ''}</div>
  <div class="desc">${row.verifiedAt == null ? t('account.transparency.unverified') : t('account.transparency.verified')} ${htmlText('account.transparency.added')} ${esc(formatDate(row.createdAt))}</div>
</div></div>`).join('');
  const passkeyHtml = passkeys.map((row) => {
    const status = row.revokedAt == null ? t('account.transparency.active') : t('account.transparency.revoked2', { date: formatDate(row.revokedAt) });
    return `<div class="row" style="cursor:default"><div class="body">
  <div class="title">${esc(row.name)}</div>
  <div class="desc">${htmlText('account.transparency.created')} ${esc(formatDate(row.createdAt))} ${row.lastUsedAt == null ? `· ${htmlText('account.passkey.neverused')}` : `${htmlText('account.transparency.lastused')} ${esc(formatDate(row.lastUsedAt))}`} · ${esc(status)}</div>
</div></div>`;
  }).join('');
  const sessionHtml = sessions.map((row) => {
    const status = row.revokedAt == null ? row.expiresAt < nowMs ? '' : t('account.transparency.active') : t('account.transparency.revoked2', { date: formatDate(row.revokedAt) });
    return `<div class="row" style="cursor:default"><div class="body">
  <div class="title">${esc(row.deviceLabel)}</div>
  <div class="desc">${esc(row.ipLabel)} ${htmlText('account.transparency.created2')} ${esc(formatDate(row.createdAt))} ${htmlText('account.transparency.lastactive')} ${esc(formatDate(row.lastActiveAt))} ${htmlText('account.transparency.expires')} ${esc(formatDate(row.expiresAt))}${status ? ` · ${esc(status)}` : ''}</div>
</div></div>`;
  }).join('');
  return layout({
    title: t('account.transparency.datatransparency'),
    body: `${topbar(menu)}
<a class="back" href="/">${BACK_SVG} ${htmlText('account.transparency.yourservices')}</a>
<h1>${htmlText('account.transparency.datatransparency')}</h1>
${transparencyIntro(exportEnabled ? joinSentences(transparencyLeadSignedIn(), transparencyLeadDownload()) : transparencyLeadSignedIn())}
${exportEnabled ? transparencyExportCard() : ''}
<h2 style="margin-top:34px">${htmlText('account.transparency.signin')} <a href="/sign-in" aria-label="${attrText('account.transparency.managesignin2')}" style="${TRANSPARENCY_LINK_STYLE}">${htmlText('account.transparency.manage3')}</a></h2>
<h3 class="section-label">${htmlText('account.transparency.signinid')}</h3>
<div class="group">
  <div class="row" style="cursor:default"><div class="body">
    <div class="meta" style="margin:0">${htmlText('account.transparency.id')}</div><div class="title" style="font-size:.84rem;font-family:ui-monospace,Menlo,monospace;font-weight:400">${esc(accountId)}</div>
    <div class="desc">${htmlText('account.transparency.created')} ${esc(formatDate(accountCreatedAt))} ${htmlText('account.transparency.lastsignin')} ${esc(lastSigninAt == null ? '—' : formatRelativeTime(lastSigninAt, Date.now()))}</div>
  </div></div>
</div>
<h3 class="section-label">${htmlText('account.transparency.emails')} <a href="/sign-in/emails" aria-label="${attrText('account.transparency.manageemails')}">${htmlText('account.transparency.manage3')}</a></h3>
<div class="group">${emailHtml}</div>
<h3 class="section-label">${htmlText('account.transparency.passkeys')} <a href="/sign-in/passkeys" aria-label="${attrText('account.transparency.managepasskeys')}">${htmlText('account.transparency.manage3')}</a></h3>
${passkeyHtml ? `<div class="group">${passkeyHtml}</div>` : '<p>' + htmlText('account.transparency.nopasskeys') + '</p>'}
<h3 class="section-label">${htmlText('account.transparency.sessions')} <a href="/sign-in/sessions" aria-label="${attrText('account.transparency.managesessions')}">${htmlText('account.transparency.manage3')}</a></h3>
${sessionHtml ? `<div class="group">${sessionHtml}</div>` : '<p>' + htmlText('account.transparency.nosessions') + '</p>'}
${renderTransparencyRecords({ records, relay, smeOnSale, exportEnabled })}
${exportEnabled ? '<p style="margin-top:28px"><a class="btn secondary block" href="/account/export">' + htmlText('account.transparency.downloadwhatsolpbcholds2') + '</a></p>' : ''}
<p style="margin-top:28px"><a class="btn danger" href="/account/delete">${htmlText('account.deletion.closeyoursigninandservices')}</a></p>`,
  });
}

// === transparency: every record beyond the sign-in ===
//
// Renders the classes handleTransparency collects with the download's own collector. A class
// named in no group still renders under "other records", and every exported field renders, so
// a class or column added to the inventory reaches this page without an edit here.

function transparencyGroups() {
  return [
    { heading: t('account.portal.servicesandbilling'), classes: ['entitlements', 'renewal_notices', 'subscription_withdrawals', 'subscription_start_requests', 'subscription_cancellations', 'stripe_customers'] },
    { heading: t('account.transparency.privatenetwork'), href: '/private-network', classes: ['spl_bindings'] },
    { heading: t('account.portal.privatenetworkrelay'), classes: [], relay: true },
    { heading: t('account.transparency.encryptedbackup'), href: '/services/backup', classes: ['spb_bindings', 'spb_enrollments', 'spb_erasures', 'spb_mint_audit', 'spb_sweep_audit'] },
    { heading: t('account.transparency.confidentialprocessing'), href: '/confidential-processing', classes: ['spp_bindings', 'spp_mint_audit'] },
    { heading: 'solstone.me', href: SME_SERVICE_PATH, hrefWhen: 'smeOnSale', classes: ['sme_bindings', 'mcp_bridge_bindings', 'pds_handles'] },
    { heading: t('account.transparency.scout'), href: '/scout', classes: ['scout_applications', 'scout_lifecycle_events'] },
  ];
}

// Normal-size orange link text. --orange-text-aa clears 4.5:1 on cream.
const TRANSPARENCY_LINK_STYLE = 'font-weight:400;color:var(--orange-text-aa)';
const TRANSPARENCY_MONO = 'font-size:.84rem;font-family:ui-monospace,Menlo,monospace;font-weight:400;overflow-wrap:anywhere';
const transparencyUnavailable = () => t('account.portal.thesecouldntbeloadedjustnow');

function transparencyServiceNames() {
  return {
    spl_hosted: t('account.transparency.privatenetwork'),
    spb_hosted: t('account.transparency.encryptedbackup'),
    spp_hosted: t('account.transparency.confidentialprocessing'),
    sme_hosted: 'solstone.me',
  };
}
const transparencySourceNames = () => ({ comp: t('account.portal.freeasscout'), stripe: t('account.transparency.paid'), apple: t('account.portal.paidthroughappstore'), google: t('account.portal.paidthroughgoogleplay') });
const transparencyNoticeKinds = () => ({ ack: t('account.transparency.confirmation'), catch_up: t('account.portal.catchupnotice'), reminder: t('account.portal.renewalreminder'), early_reminder: t('account.portal.renewalreminder'), cooling_off: t('account.transparency.renewalconfirmation'), oneoff: t('account.portal.oneoffnotice'), thanks: t('account.transparency.thankyounote') });
const transparencyActors = () => ({ owner: t('account.transparency.you'), operator: 'sol pbc', service: t('account.transparency.solstoneservices') });
// The refusals recorded against a sign-in; the others happen before the journal is identified.
const transparencyRefusals = () => ({ refused_entitlement: t('account.portal.refusedservicewasnton'), refused_scope: t('account.portal.refusednotanallowedkindaccess') });
const transparencyEntitlementStatuses = () => ({
  active: t('account.transparency.active'),
  past_due: t('account.transparency.pastdue'),
  lapsed: t('account.transparency.lapsed'),
  canceled: t('account.transparency.canceled'),
});
const transparencyScoutStatuses = () => ({
  pending: t('account.transparency.pending'),
  approved: t('account.transparency.approved'),
  revoked: t('account.transparency.revoked3'),
});
const transparencyScoutActions = () => ({
  apply: t('account.transparency.applied'),
  approve: t('account.transparency.approved'),
  revoke: t('account.transparency.revoked3'),
  ack_data: t('account.portal.datatermsaccepted'),
});
const transparencyPdsHandleStates = () => ({
  pending: t('account.transparency.pending'),
  active: t('account.transparency.active'),
  review: t('account.transparency.inreview'),
  approved: t('account.transparency.approved'),
  parked: t('account.transparency.parked'),
  retiring: t('account.transparency.retiring'),
  publishing: t('account.transparency.publishing'),
});
const transparencyMintScopes = () => ({
  backup: t('account.transparency.backup'),
  restore: t('account.transparency.restore'),
  inference: t('account.transparency.processing'),
});

// The field a row leads with; a class not listed leads with its first field.
const TRANSPARENCY_TITLE_FIELD = {
  entitlements: 'service',
  renewal_notices: 'subject',
  subscription_withdrawals: 'service',
  subscription_start_requests: 'service',
  subscription_cancellations: 'service',
  stripe_customers: 'stripe_customer_id',
  scout_applications: 'status',
  scout_lifecycle_events: 'to_status',
  spb_erasures: 'instance_id',
  spb_mint_audit: 'outcome',
  spp_mint_audit: 'outcome',
  spb_sweep_audit: 'occurred_at',
  mcp_bridge_bindings: 'label',
  pds_handles: 'label',
};

// Free text the owner wrote, or a message we sent them: its own line, quoted or disclosed.
const TRANSPARENCY_OWN_LINE_FIELDS = new Set(['use_case']);

function transparencyFieldLabels() {
  return {
    instance_id: t('account.transparency.journal'),
    created_at: t('account.transparency.created'),
    updated_at: t('account.transparency.updated'),
    last_seen_at: t('account.portal.lastseen'),
    lapsed_at: t('account.transparency.lapsed'),
    revoked_at: t('account.transparency.revoked3'),
    rotated_at: t('account.transparency.rotated'),
    consent_acked_at: t('account.portal.consentgiven'),
    consent_disclosure_version: t('account.portal.consenttextversion'),
    occurred_at: t('account.transparency.on'),
    current_period_end: t('account.portal.paidthrough'),
    cancel_at_period_end: t('account.portal.turnsoffatperiodend'),
    enabled_at: t('account.portal.turnedon'),
    source: '',
    source_ref: t('account.transparency.reference'),
    renewal_at: t('account.transparency.renews'),
    content_key: t('account.portal.noticeversion'),
    body: t('account.portal.fullmessagewesent'),
    use_case: t('account.portal.whatyoutoldusyouduse'),
    data_acked_at: t('account.portal.datatermsaccepted'),
    applied_at: t('account.transparency.applied'),
    approved_at: t('account.transparency.approved'),
    correlation_id: t('account.portal.eventid'),
    kind: t('account.transparency.type'),
    from_status: t('account.transparency.from'),
    to_status: t('account.transparency.to'),
    actor_kind: t('account.transparency.by'),
    reason_code: t('account.transparency.reason'),
    entitled_until: t('account.portal.relayaccessuntil'),
    entitled: t('account.portal.relayaccess'),
    objects_deleted: t('account.portal.filesremoved'),
    multipart_aborted: t('account.portal.unfinisheduploadscleared'),
    ttl: t('account.portal.validfor'),
    stripe_customer_id: t('account.portal.stripecustomer'),
    label: t('account.transparency.address'),
    acme_account_uri: t('account.portal.letsencryptaccount'),
    acme_account_pinned_at: t('account.transparency.pinned'),
    acme_account_replaced_at: t('account.portal.accountreplaced'),
    journal_update_refused_at: t('account.head.updaterefused'),
    accepted_at: t('account.transparency.accepted'),
    verified_at: t('account.transparency.verifiedempty'),
    method: t('account.transparency.method'),
    service: t('account.transparency.service'),
    status: t('account.transparency.status'),
    action: t('account.transparency.action'),
    state: t('account.transparency.state'),
    outcome: t('account.transparency.outcome'),
    scope: t('account.transparency.scope'),
    handle: t('account.transparency.handle'),
    did: t('account.transparency.did'),
    skeleton: t('account.transparency.skeleton'),
    policy_version: t('account.transparency.policyversion'),
    expires_at: t('account.transparency.expireslabel'),
    refund_invoice_ref: t('account.transparency.refundinvoice'),
    refund_amount: t('account.transparency.refundamount'),
    refund_months: t('account.transparency.refundmonths'),
    subscription_ref: t('account.transparency.subscriptionref'),
    checkout_session_ref: t('account.transparency.checkoutsessionref'),
    issued_at: t('account.transparency.issued'),
    cause: t('account.transparency.cause'),
    ends_today: t('account.transparency.endstoday'),
    ends_at: t('account.transparency.endsat'),
    at_period_end: t('account.transparency.atperiodend'),
    window_at: t('account.transparency.windowat'),
    submitted_at: t('account.transparency.submitted'),
    refunded_at: t('account.transparency.refunded'),
    completed_at: t('account.transparency.completed'),
    acknowledged_at: t('account.transparency.acknowledged'),
    purchased_at: t('account.transparency.purchased'),
    requested_at: t('account.transparency.requested'),
    removes_at: t('account.lostpasskey.recordremoves'),
    told_all_for: t('account.lostpasskey.recordtold'),
    locale: t('account.portal.language.label'),
    first_enrolled_at: t('account.transparency.firstenrolled'),
    id: t('account.transparency.id'),
    subject: t('account.transparency.subject'),
    ticket: t('account.transparency.ticket'),
    failure_alerted_at: t('account.transparency.failurealerted'),
    stuck_alerted_at: t('account.transparency.stuckalerted'),
  };
}

const TRANSPARENCY_SHOW_NEWEST = 20;
const TRANSPARENCY_LONG_TEXT = 120;

function transparencyFieldValue(className, name, value, field, record = {}) {
  if (value == null || value === '') return null;
  const transform = field?.transform;
  if (className === 'relay' && name === 'entitled') return record.entitled_until ? null : (value ? t('account.portal.on') : t('account.portal.off'));
  if (typeof value === 'boolean') return value ? t('account.portal.yes') : t('account.portal.no');
  if (transform === 'sqlite_boolean' && (value === 0 || value === 1)) return value === 1 ? t('account.portal.yes') : t('account.portal.no');
  if (transform === 'epoch_ms_to_iso' || transform === 'epoch_s_to_iso' || (className === 'relay' && (name.endsWith('_at') || name === 'entitled_until'))) {
    const ms = typeof value === 'number' ? value : Date.parse(value);
    // The hour matters here, and the owner's other notices all give it.
    if (className === 'passkey_removals') return formatMomentUtc(ms / 1000, accountLocale());
    return formatDate(ms);
  }
  if (name === 'renewal_at') return typeof value === 'number' && value > 0 ? formatDate(value * 1000) : null;
  if (name === 'cancel_at_period_end') return value ? t('account.portal.yes') : null;
  if (name === 'refund_amount' && typeof value === 'number') return formatPlanPrice({ unitAmount: value });
  if (name === 'ttl' && typeof value === 'number') return t('account.portal.hours', { value1: Math.round(value / 3600) });
  const serviceNames = name === 'service' ? transparencyServiceNames() : null;
  if (serviceNames && serviceNames[value]) return serviceNames[value];
  // "paid" beside "paid through <date>" says it twice; the date alone carries it.
  if (name === 'source' && value !== 'comp' && record.current_period_end) return null;
  if (name === 'source') {
    const sourceNames = transparencySourceNames();
    if (sourceNames[value]) return sourceNames[value];
  }
  if (name === 'kind') {
    const noticeKinds = transparencyNoticeKinds();
    if (noticeKinds[value]) return noticeKinds[value];
  }
  if (name === 'actor_kind') {
    const actors = transparencyActors();
    if (actors[value]) return actors[value];
  }
  if (name === 'outcome') {
    const text = String(value);
    if (text === 'minted') return t('account.portal.given');
    if (text.startsWith('refused_')) return transparencyRefusals()[text] || t('account.transparency.refused');
    return text.replaceAll('_', ' ');
  }
  if (className === 'entitlements' && name === 'status') {
    const statuses = transparencyEntitlementStatuses();
    if (statuses[value]) return statuses[value];
  }
  if (className === 'scout_applications' && name === 'status') {
    const statuses = transparencyScoutStatuses();
    if (statuses[value]) return statuses[value];
  }
  if (className === 'scout_lifecycle_events' && (name === 'from_status' || name === 'to_status')) {
    const statuses = transparencyScoutStatuses();
    if (statuses[value]) return statuses[value];
  }
  if (className === 'scout_lifecycle_events' && name === 'action') {
    const actions = transparencyScoutActions();
    if (actions[value]) return actions[value];
  }
  if (className === 'pds_handles' && name === 'state') {
    const states = transparencyPdsHandleStates();
    if (states[value]) return states[value];
  }
  if ((className === 'spb_mint_audit' || className === 'spp_mint_audit') && name === 'scope') {
    const scopes = transparencyMintScopes();
    if (scopes[value]) return scopes[value];
  }
  if (className === 'spb_erasures' && name === 'method') {
    if (value === 'passkey' || value === 'recovery_key' || value === 'lapse') return backupProofMethodLabel(value);
    return String(value);
  }
  if (name === 'label' && (className === 'mcp_bridge_bindings' || className === 'pds_handles')) return `${value}.solstone.me`;
  if (name === 'reason_code') return String(value).replaceAll('_', ' ');
  if (name === 'sequence' && className === 'scout_lifecycle_events') return null;
  return String(value);
}

function transparencyFieldLabel(name) {
  return transparencyFieldLabels()[name] ?? name.replaceAll('_', ' ');
}

function transparencyRecordRow(className, record, fields) {
  const names = Object.keys(fields || record);
  const titleName = TRANSPARENCY_TITLE_FIELD[className] || names[0];
  const title = transparencyFieldValue(className, titleName, record[titleName], fields?.[titleName], record) ?? '—';
  const parts = [];
  const extra = [];
  for (const name of names) {
    if (name === titleName) continue;
    const value = transparencyFieldValue(className, name, record[name], fields?.[name], record);
    if (value == null) continue;
    const label = esc(transparencyFieldLabel(name));
    if (TRANSPARENCY_OWN_LINE_FIELDS.has(name)) {
      extra.push(`<p class="meta" style="margin:6px 0 0">${label}: "${esc(value)}"</p>`);
    } else if (value.length > TRANSPARENCY_LONG_TEXT) {
      extra.push(`<details><summary style="cursor:pointer;padding:12px 0">${label}</summary><p style="white-space:pre-wrap">${esc(value)}</p></details>`);
    } else {
      parts.push(name === 'instance_id'
        ? `${label} <span style="${TRANSPARENCY_MONO}">${esc(value)}</span>`
        : `<span>${label ? `${label} ` : ''}${esc(value)}</span>`);
    }
  }
  const mono = titleName === 'instance_id' || titleName === 'stripe_customer_id';
  const kicker = titleName === 'instance_id' ? '<div class="meta" style="margin:0">' + htmlText('account.portal.journal') + '</div>' : '';
  return `<div class="row" style="cursor:default"><div class="body">
  ${kicker}<div class="title"${mono ? ` style="${TRANSPARENCY_MONO}"` : ''}>${esc(title)}</div>
  ${parts.length ? `<div class="desc">${parts.join(' · ')}</div>` : ''}${extra.join('')}
</div></div>`;
}

function transparencyRecordList(className, records, fields, exportEnabled) {
  if (!records.length) return '<p class="meta" style="margin:0 2px">' + htmlText('account.transparency.noneheld') + '</p>';
  // The collector returns rows oldest first (insertion order); the page leads with the newest.
  const newest = records.slice(-TRANSPARENCY_SHOW_NEWEST).reverse();
  const rows = `<div class="group">${newest.map((r) => transparencyRecordRow(className, r, fields)).join('')}</div>`;
  if (records.length <= TRANSPARENCY_SHOW_NEWEST) return rows;
  const rest = exportEnabled ? ` ${htmlText('account.portal.all')} ${records.length} ${linkedSentence(htmlText('account.portal.arein'), `<a href="/account/export">${htmlText('account.portal.thedownload')}</a>`)}` : '';
  return `${rows}
<p class="meta" style="margin:6px 2px 0">${htmlText('account.portal.newest')} ${TRANSPARENCY_SHOW_NEWEST} ${htmlText('account.portal.of')} ${records.length} ${htmlText('account.portal.shown')}${rest}</p>`;
}

function transparencyClassBlock(cls, exportEnabled) {
  return `<h3 class="section-label">${esc(cls.description)}</h3>
${transparencyRecordList(cls.name, cls.records || [], cls.fields || {}, exportEnabled)}`;
}

function transparencyRelayBlock(relay) {
  const label = '<h3 class="section-label">' + htmlText('account.portal.therelaysrecordforeachofyourjournals') + '</h3>';
  if (!relay) return `${label}\n<p class="meta" style="margin:0 2px">${transparencyUnavailable()}</p>`;
  const instances = relay.instances || [];
  const accounting = relay.accounting || [];
  if (!instances.length && !accounting.length) return `${label}\n<p class="meta" style="margin:0 2px">${htmlText('account.transparency.noneheld')}</p>`;
  const rows = instances.map((i) => transparencyRecordRow('relay', i, Object.fromEntries(Object.keys(i).map((k) => [k, {}])))).join('')
    + accounting.map((a) => `<div class="row" style="cursor:default"><div class="body">
  <div class="meta" style="margin:0">${htmlText('account.portal.journal')}</div><div class="title" style="${TRANSPARENCY_MONO}">${esc(a.instance_id)}</div>
  <div class="desc">${htmlText('account.transparency.relaysrecordforyourjournalcouldn')}</div>
</div></div>`).join('');
  return `${label}\n<div class="group">${rows}</div>`;
}

export function renderTransparencyRecords({ records, relay = null, smeOnSale = false, exportEnabled = false }) {
  const byName = new Map((records?.classes || []).map((cls) => [cls.name, cls]));
  const failed = new Set(records?.failed || []);
  const descriptions = records?.descriptions || {};
  const placed = new Set();
  const flags = { smeOnSale };
  const block = (name) => {
    placed.add(name);
    if (byName.has(name)) return transparencyClassBlock(byName.get(name), exportEnabled);
    return `<h3 class="section-label">${esc(descriptions[name] || name.replaceAll('_', ' '))}</h3>
<p class="meta" style="margin:0 2px">${transparencyUnavailable()}</p>`;
  };
  const known = (name) => byName.has(name) || failed.has(name);
  const sections = transparencyGroups().map((group) => {
    const blocks = group.classes.filter(known).map(block);
    if (group.relay) blocks.push(transparencyRelayBlock(relay));
    if (!blocks.length) return '';
    const link = group.href && (!group.hrefWhen || flags[group.hrefWhen])
      ? ` · <a href="${escAttr(group.href)}" aria-label="${attrText('account.transparency.manage3')} ${escAttr(group.heading)}" style="${TRANSPARENCY_LINK_STYLE}">${htmlText('account.transparency.manage3')}</a>` : '';
    return `<h2 style="margin-top:34px">${esc(group.heading)}${link}</h2>
${blocks.join('\n')}`;
  }).filter(Boolean);
  const others = [...byName.keys(), ...failed].filter((name) => !placed.has(name));
  if (others.length) {
    sections.push(`<h2 style="margin-top:34px">${htmlText('account.transparency.otherrecords')}</h2>
${others.map(block).join('\n')}`);
  }
  sections.push(`<h2 style="margin-top:34px">${htmlText('account.transparency.supportrequests')}</h2>
<p>${linkedSentence(htmlText('account.transparency.yoursupportrequestsareheldbythesupportservicew'), `<a href="/support" style="${TRANSPARENCY_LINK_STYLE}">${htmlText('account.transparency.yoursupportpage')}</a>`)}</p>`);
  return sections.join('\n');
}

// Shared owner-deletion form structure. Keeping validation, labelling, and live
// status markup here prevents the request, proof, and cancellation pages from
// drifting into different accessibility behaviour.
export function renderDeletionForm({
  heading,
  subsection = false,
  action,
  submitLabel,
  fields = [],
  hidden = {},
  error = '',
  status = '',
  statusId = 'deletion-status',
  intro = '',
  extra = '',
  method = 'post',
}) {
  const invalid = error && fields.length ? fields : [];
  const errors = invalid.map((field) => ({ id: field.id, message: error }));
  const errorSummary = errors.length
    ? `<div class="error" role="alert" tabindex="-1" id="deletion-error-summary">
  <h2>${htmlText('account.deletion.thereisproblem')}</h2>
  <ul>${errors.map((entry) => `<li><a href="#${escAttr(entry.id)}">${esc(entry.message)}</a></li>`).join('')}</ul>
</div>`
    : '';
  const generalError = error && !fields.length ? `<p class="error" role="alert">${esc(error)}</p>` : '';
  const hiddenHtml = Object.entries(hidden)
    .map(([name, value]) => `<input type="hidden" name="${escAttr(name)}" value="${escAttr(value)}">`)
    .join('');
  const fieldHtml = fields.map((field) => {
    const fieldError = errors.find((entry) => entry.id === field.id);
    const hintId = `${field.id}-hint`;
    const errorId = `${field.id}-error`;
    const describedBy = [hintId, fieldError ? errorId : ''].filter(Boolean).join(' ');
    return `<div class="field">
  <label for="${escAttr(field.id)}">${esc(field.label)}</label>
  <p class="hint" id="${escAttr(hintId)}">${esc(field.hint)}</p>
  <input id="${escAttr(field.id)}" name="${escAttr(field.name)}" type="${escAttr(field.type || 'text')}"${field.inputmode ? ` inputmode="${escAttr(field.inputmode)}"` : ''}${field.autocomplete ? ` autocomplete="${escAttr(field.autocomplete)}"` : ''}${field.pattern ? ` pattern="${escAttr(field.pattern)}"` : ''}${field.required === false ? '' : ' required'}${fieldError ? ` aria-invalid="true" aria-describedby="${escAttr(describedBy)}"` : ` aria-describedby="${escAttr(hintId)}"`}>
  ${fieldError ? `<p class="error" id="${escAttr(errorId)}">${esc(fieldError.message)}</p>` : ''}
</div>`;
  }).join('');
  const title = subsection ? `<h2>${esc(heading)}</h2>` : `<h1>${esc(heading)}</h1>`;
  return `${title}
${errorSummary}${generalError}
<p class="notice" aria-live="polite" id="${escAttr(statusId)}">${esc(status)}</p>
${intro ? `<p class="lead">${esc(intro)}</p>` : ''}
<div class="card"><form method="${escAttr(method)}" action="${escAttr(action)}">
${hiddenHtml}
${fieldHtml}
<div class="btn-row">${extra}
<button class="btn danger" type="submit">${esc(submitLabel)}</button></div>
</form></div>`;
}

// What stops at confirm (deletion-hold.js), with the two tails nothing can cut at once: a
// backup credential already issued for a running backup or restore, and a solstone.me token
// already issued (it lasts up to 600 s). Operator approval of the tails, 2026-10-02. The line says
// 15 minutes, the bound the services Terms (section 14) and the close notice state; 600 s sits inside it.
export function closeTimingLine() {
  return t('account.portal.yourservicesstopassoonasyou');
}

// What closing does to a paid subscription: before the subscription rules, and under them, where a
// renewed annual year's whole months left are refunded and the cancel is "cancel contracts here".
const closePaidLine = () => t('account.deletion.ifyoupayforservicenothingrenews');
const closePaidLineRules = () => cancelQuote('account.deletion.ifyoupayforaservicenothingrenewswhileyoursigni');

export function renderDeletionPage({ menu, error = '', status = '', rulesOn = false }) {
  return layout({
    title: t('account.deletion.closeyoursigninandservices2'),
    mainClass: 'deletion-surface',
    deletionActive: Boolean(menu?.deletion),
    body: `${topbar(menu)}
<a class="back" href="/transparency">${BACK_SVG} ${htmlText('account.deletion.datatransparency2')}</a>
${renderDeletionForm({
  heading: t('account.deletion.closeyoursigninandservices2'),
  action: '/account/delete/proof/otp',
  submitLabel: t('account.deletion.sendconfirmationcode'),
  hidden: { purpose: 'delete' },
  error,
  status,
  statusId: 'deletion-request-status',
  intro: t('account.deletion.thisendseveryserviceonyoursign'),
})}
<p>${htmlText('account.deletion.journalonyourdevicesisnttouched')}</p>
<p>${joinSentences(esc(closeTimingLine()), htmlText('account.deletion.fromthemomentyouconfirmyouhave72hourstochangey'))}</p>
<p class="notice">${esc(rulesOn ? closePaidLineRules() : closePaidLine())}</p>
<p class="notice">${joinSentences(htmlText('account.closurebackup.ruleline'), htmlText('account.closurebackup.medialine'))}</p>
<p class="disclosure"><a href="https://solpbc.org/privacy#your-rights">${htmlText('account.deletion.whatsolpbcdeletesandfewthings')}</a></p>`,
  });
}

export function renderDeletionProofPage({ menu, purpose, error = '', status = '' }) {
  // Closing goes through the review, which shows what happens to each backup under the proof
  // that will actually sign the close. Keeping the sign-in confirms directly, as before.
  const action = purpose === 'cancel' ? '/account/delete/cancel' : '/account/delete/review';
  const actionLabel = purpose === 'cancel' ? t('account.deletion.keepmysignin') : t('account.cancel.continue');
  return layout({
    title: t('account.deletion.confirmitsyou'),
    mainClass: 'deletion-surface',
    deletionActive: Boolean(menu?.deletion),
    body: `${topbar(menu)}
<a class="back" href="/account/delete">${BACK_SVG} ${htmlText('account.deletion.back')}</a>
${renderDeletionForm({
  heading: t('account.deletion.confirmitsyou'),
  action: '/account/delete/proof/otp/verify',
  submitLabel: t('account.deletion.verifycode'),
  hidden: { purpose },
  error,
  status,
  statusId: 'deletion-otp-status',
  intro: t('account.deletion.entercodewejustemailedyou'),
  fields: [{
    id: 'deletion-otp-code', name: 'code', label: t('account.deletion.n6digitcode2'),
    hint: t('account.deletion.codeexpiresin10minutes'), type: 'text', inputmode: 'numeric',
    autocomplete: 'one-time-code', pattern: codePattern,
  }],
})}
${renderDeletionForm({
  subsection: true,
  heading: t('account.deletion.confirmwithyourpasskey'),
  action,
  submitLabel: actionLabel,
  hidden: { purpose },
  status: '',
  statusId: 'deletion-passkey-status',
  intro: t('account.deletion.ifyousetuppasskeyconfirmwith'),
  extra: `<button class="btn secondary" type="button" data-deletion-passkey data-purpose="${escAttr(purpose)}">${htmlText('account.deletion.useyourpasskey')}</button>`,
  method: purpose === 'cancel' ? 'post' : 'get',
})}
${purpose === 'cancel' ? '' : lostPasskeyPointer(menu)}${deletionPasskeyScript()}`,
  });
}

export function renderExportPage({ menu, error = '', status = '' }) {
  const back = menu?.deletion
    ? `<a class="back" href="/account/delete">${BACK_SVG} ${htmlText('account.deletion.closingyoursignin2')}</a>`
    : `<a class="back" href="/transparency">${BACK_SVG} ${htmlText('account.deletion.datatransparency2')}</a>`;
  return layout({
    title: t('account.deletion.downloadwhatsolpbcholds'),
    deletionActive: Boolean(menu?.deletion),
    body: `${topbar(menu)}
${back}
${renderDeletionForm({
  heading: t('account.deletion.downloadwhatsolpbcholds'),
  action: '/account/export/proof/otp',
  submitLabel: t('account.deletion.sendconfirmationcode'),
  error,
  status,
  statusId: 'export-request-status',
  intro: t('account.portal.confirmitsyoufirstifservice'),
})}`,
  });
}

export function renderExportProofPage({ menu, error = '', status = '' }) {
  return layout({
    title: t('account.portal.confirmyourdownload'),
    deletionActive: Boolean(menu?.deletion),
    body: `${topbar(menu)}
<a class="back" href="/account/export">${BACK_SVG} ${htmlText('account.deletion.downloadwhatsolpbcholds')}</a>
${renderDeletionForm({
  heading: t('account.portal.confirmyourdownload'),
  action: '/account/export/proof/otp/verify',
  submitLabel: t('account.deletion.verifycode'),
  error,
  status,
  statusId: 'export-otp-status',
  intro: t('account.portal.entercodesentyourverifiedemailaddress'),
  fields: [{
    id: 'export-otp-code', name: 'code', label: t('account.deletion.n6digitcode2'),
    hint: t('account.deletion.codeexpiresin10minutes'), type: 'text', inputmode: 'numeric',
    autocomplete: 'one-time-code', pattern: codePattern,
  }],
})}
${renderDeletionForm({
  subsection: true,
  heading: t('account.portal.passkeyverification'),
  action: '/account/export',
  submitLabel: t('account.portal.downloadfile'),
  status: '',
  statusId: 'export-passkey-status',
  intro: t('account.portal.ifyouhaveanactivepasskeyyou'),
  extra: '<button class="btn secondary" type="button" data-export-passkey>' + htmlText('account.portal.verifywithpasskey') + '</button>',
})}
${lostPasskeyPointer(menu)}${exportPasskeyScript()}`,
  });
}

export function deletionExportPromptLink() {
  return t('account.portal.downloadwhatsolpbcholdsbeforeyour');
}

export function renderDeletionCancelPage({ menu, phase, exportEnabled = false, deadline = '', schedule = [] }) {
  if (phase === 'purging') {
    return layout({
      title: t('account.deletion.closingyoursignin2'),
      mainClass: 'deletion-surface',
      deletionActive: Boolean(menu?.deletion),
      body: `${topbar(menu)}<h1>${htmlText('account.deletion.closingyoursignin2')}</h1><p>${esc(deletionPastDeadlineLine())}</p>`,
    });
  }
  const exportLink = exportEnabled
    ? `<p><a href="/account/export">${esc(deletionExportPromptLink())}</a></p>`
    : '';
  return layout({
    title: t('account.deletion.keepyoursignin'),
    mainClass: 'deletion-surface',
    deletionActive: Boolean(menu?.deletion),
    body: `${topbar(menu)}
${renderDeletionForm({
  heading: t('account.deletion.keepyoursignin'),
  action: '/account/delete/proof/otp',
  submitLabel: t('account.deletion.sendcode'),
  hidden: { purpose: 'cancel' },
  intro: t('account.deletion.keepyoursigninconfirmits'),
  extra: '<p class="notice">' + htmlText('account.deletion.ifsubscriptionwasduerenewwhileyour') + '</p>',
  statusId: 'deletion-cancel-status',
})}${deadline ? `<p>${esc(deletionDeadlineLine(deadline))}</p>` : ''}${closureScheduleList(schedule, 'held')}${exportLink}`,
  });
}

export function deletionStatusSignInLine() {
  return t('account.portal.keepitsigninagainthenconfirm');
}
export function deletionStatusSignInLink() {
  return t('account.portal.signinkeepit');
}
export function deletionPastDeadlineLine() {
  return t('account.portal.n72hoursareupsothiscan');
}

// canSignInToCancel: the hold is still cancellable but this viewer holds only the
// receipt (or a session that cannot cancel). A fresh sign-in during the hold lands
// on /account/delete, where cancelling asks for its own fresh proof.
export function deletionDeadlineLine(deadline) {
  return t('account.deletion.yoursigninclosesatuntilthenyoucanchangeyourmin', { deadline });
}

export function renderDeletionStatus({ kept = false, state = t('account.deletion.wecantshowwherethisstands'), canCancel = false, canSignInToCancel = false, deadline = '', schedule = [] } = {}) {
  const action = canCancel
    ? '<p><a class="btn primary" href="/account/delete">' + htmlText('account.deletion.keepmysignin') + '</a></p>'
    : canSignInToCancel
      ? `<p>${esc(deletionStatusSignInLine())}</p><p><a class="btn primary" href="/?signin">${esc(deletionStatusSignInLink())}</a></p>`
      : kept ? `<p><a class="btn primary" href="/">${htmlText('account.billing.yourservices')}</a></p>`
      : `<p><a href="https://support.solstone.app/">${htmlText('account.portal.support')}</a></p>`;
  return layout({
    title: t('account.deletion.yoursignin2'),
    body: `<div class="card">${brandbar()}<h1>${htmlText('account.deletion.yoursignin2')}</h1><p aria-live="polite">${esc(state)}</p>${deadline ? `<p>${esc(deletionDeadlineLine(deadline))}</p>` : ''}${closureScheduleList(schedule, 'held')}${action}</div>`,
    showFooter: false,
  });
}

export function renderDeletionUnavailablePage({ menu } = {}) {
  return layout({
    title: t('account.deletion.yourrequestcantbeconfirmedright'),
    mainClass: 'deletion-surface',
    deletionActive: Boolean(menu?.deletion),
    body: `${topbar(menu)}
<div class="card">
  <h1>${htmlText('account.deletion.yourrequestcantbeconfirmedright')}</h1>
  <p class="lead">${htmlText('account.deletion.pleasetryagainlater')}</p>
  <p><a class="btn primary" href="/account/delete">${htmlText('account.deletion.back')}</a></p>
</div>`,
  });
}

// A date in a sentence never breaks across lines: the message is rendered with a marker, escaped,
// and the date goes back in unbreakable.
const DATE_MARK = '\u2063DATE\u2063';
function withNobrDate(message, date) {
  return esc(message).replace(DATE_MARK, `<span class="nobr">${esc(date)}</span>`);
}

// One row per hosted backup on the sign-in, saying what closing does to it. `review` is before
// confirmation (relative times, since the clock starts at confirm); `held` is during the 72 hours
// (exact times from the frozen schedule).
function closureScheduleList(schedule, mode) {
  if (schedule === null) return `<p class="notice">${htmlText('account.deletion.scheduleunavailable')}</p>`;
  if (!Array.isArray(schedule) || !schedule.length) return '';
  const kept = schedule.filter((row) => row.disposition === 'protected');
  const rows = schedule.map((row) => {
    const isKept = row.disposition === 'protected';
    const kind = isKept ? 'kept' : row.disposition === 'erasing' ? 'erasing' : 'closes';
    // An erase already accepted, or a lapse already due, keeps its own date.
    const when = formatDeadline(row.deadline_at);
    const detail = kind === 'erasing'
      ? withNobrDate(t('account.closurebackup.rowerasing', { date: DATE_MARK }), when)
      : mode === 'review'
        ? esc(t(isKept ? 'account.closurebackup.rowkeptreview' : 'account.closurebackup.rowclosesreview'))
        : isKept
          ? withNobrDate(t('account.closurebackup.rowkeptuntil', { until: DATE_MARK }), when)
          : withNobrDate(t('account.closurebackup.rowclosesat', { deadline: DATE_MARK }), when);
    return `<div class="row backup-row" style="cursor:default" data-closure-backup="${kind}" data-instance-id="${escAttr(row.instance_id)}">
  ${IC_BACKUP}
  <div class="body">
    <div class="title">${journalIdLabel(row.instance_id)}</div>
    <div class="desc">${detail}</div>
  </div>
</div>`;
  }).join('');
  const keptNote = !kept.length
    ? ''
    : mode === 'review'
      ? `<p class="disclosure">${joinSentences(htmlText('account.closurebackup.keptwhy'), htmlText('account.closurebackup.keptreclaim'))}</p>
<p class="disclosure">${htmlText('account.closurebackup.keptsooner')} <a href="/services/backup">${htmlText('account.closurebackup.keptsoonerlink')}</a></p>`
      : `<p class="disclosure">${htmlText('account.closurebackup.keptafterclose')} <a href="/backup/reclaim">${htmlText('account.closurebackup.reclaimlink')}</a></p>`;
  return `<section class="closure-backups" aria-labelledby="closure-backups-heading">
<h2 id="closure-backups-heading">${htmlText('account.closurebackup.listheading')}</h2>
<div class="card"><div class="list">${rows}</div></div>
${keptNote}
</section>`;
}

export function renderDeletionReviewPage({ menu, schedule = [], hasHandle = false }) {
  return layout({
    title: t('account.closurebackup.reviewheading'),
    mainClass: 'deletion-surface',
    deletionActive: Boolean(menu?.deletion),
    body: `${topbar(menu)}
<a class="back" href="/account/delete">${BACK_SVG} ${htmlText('account.deletion.back')}</a>
<h1>${htmlText('account.closurebackup.reviewheading')}</h1>
<p class="lead">${htmlText('account.closurebackup.reviewlead')}</p>
${closureScheduleList(schedule, 'review')}
${hasHandle ? `<p class="disclosure">${htmlText('account.deletion.pdsretirement')}</p>` : ''}
<div class="card"><form method="post" action="/account/delete/confirm">
<input type="hidden" name="purpose" value="delete">
<button class="btn danger" type="submit">${htmlText('account.deletion.closemysignin')}</button>
</form></div>`,
  });
}

const RECLAIM_TOOL_LINKS = '<a href="https://rclone.org/install/">rclone</a> · <a href="https://restic.readthedocs.io/en/stable/020_installation.html">restic</a>';

// Public and signed-out: get back an encrypted backup kept after a sign-in was closed with
// email alone. `signin` confirms the email through the ordinary sign-in fields, `list` shows
// what is kept for that email, and the access step runs in the browser (BACKUP_RECLAIM_JS),
// which turns the read-only access into an rclone file the owner downloads.
export function renderBackupReclaimPage({ state = 'signin', backups = [], csrf = '', turnstileSiteKey = '', noCode, email, codeHref } = {}) {
  let main;
  if (state === 'signin') {
    main = `<p class="lead">${htmlText('account.reclaim.lead')}</p>
${codeRequestForm({ action: '/backup/reclaim/signin', csrf, turnstileSiteKey, noCode, email, codeHref })}`;
  } else if (state === 'list' && backups.length) {
    const rows = backups.map((b) => {
      const until = formatDeadline(b.available_until);
      return `<div class="row backup-row" style="cursor:default" data-reclaim-row data-instance-id="${escAttr(b.instance_id)}">
  ${IC_BACKUP}
  <div class="body">
    <div class="title">${journalIdLabel(b.instance_id)}</div>
    <div class="desc">${withNobrDate(t('account.reclaim.rowkept', { until: DATE_MARK }), until)}</div>
  </div>
  <div class="trail"><button class="row-action neutral" type="button" data-reclaim-access data-id="${escAttr(b.id)}" data-instance-id="${escAttr(b.instance_id)}" data-until="${escAttr(until)}" aria-label="${escAttr(t('account.reclaim.getaccessaria', { instanceId: b.instance_id }))}">${htmlText('account.reclaim.getaccess')}</button></div>
</div>`;
    }).join('');
    main = `<p class="lead">${htmlText('account.reclaim.listlead')}</p>
<div class="card"><div class="list">${rows}</div></div>
<div id="reclaim-error" class="error" role="alert" tabindex="-1" hidden></div>
<p id="reclaim-again" hidden><a href="/backup/reclaim?confirm">${htmlText('account.reclaim.confirmagain')}</a></p>
<section id="reclaim-steps" class="reclaim-steps" aria-labelledby="reclaim-steps-heading" hidden
  data-file-template="${escAttr(t('account.reclaim.filedownloaded', { file: '__FILE__', expires: '__EXPIRES__', until: '__UNTIL__' }))}"
  data-file-template-last="${escAttr(t('account.reclaim.filedownloadedlast', { file: '__FILE__', expires: '__EXPIRES__' }))}">
  <h2 id="reclaim-steps-heading" tabindex="-1">${htmlText('account.reclaim.stepsheading')}</h2>
  <p id="reclaim-file-line"></p>
  <p><button class="btn secondary" type="button" data-reclaim-again>${htmlText('account.reclaim.downloadagain')}</button></p>
  <ol>
    <li><p>${htmlText('account.reclaim.step1')} ${RECLAIM_TOOL_LINKS}</p></li>
    <li><p>${htmlText('account.reclaim.step2')}</p>
      <div class="reclaim-cmd"><code id="reclaim-cmd-copy"></code><button class="btn secondary" type="button" data-copy-for="reclaim-cmd-copy">${htmlText('account.reclaim.copy')}</button></div></li>
    <li><p>${htmlText('account.reclaim.step3')}</p>
      <div class="reclaim-cmd"><code id="reclaim-cmd-restore"></code><button class="btn secondary" type="button" data-copy-for="reclaim-cmd-restore">${htmlText('account.reclaim.copy')}</button></div></li>
    <li><p>${htmlText('account.reclaim.step4')}</p>
      <div class="reclaim-cmd"><code id="reclaim-cmd-setup"></code><button class="btn secondary" type="button" data-copy-for="reclaim-cmd-setup">${htmlText('account.reclaim.copy')}</button></div></li>
  </ol>
  <p class="disclosure">${htmlText('account.reclaim.keystays')}</p>
  <details class="erase-details" data-reclaim-keep>
    <summary>${htmlText('account.reclaim.keepsummary')}</summary>
    <p>${htmlText('account.reclaim.keepbody')} <a href="/backup/reclaim?confirm">${htmlText('account.reclaim.confirmagain')}</a></p>
  </details>
</section>`;
  } else if (state === 'list') {
    main = `<p class="lead">${htmlText('account.reclaim.empty')}</p>
<p>${htmlText('account.reclaim.emptyclosing')} <a href="/?signin">${htmlText('account.reclaim.signinlink')}</a></p>`;
  } else {
    main = `<p class="lead">${htmlText('account.reclaim.listunavailable')}</p>`;
  }
  return layout({
    title: t('account.reclaim.title'),
    body: `${brandbar()}
<h1>${htmlText('account.reclaim.title')}</h1>
${main}
<p class="disclosure">${htmlText('account.reclaim.costs')}</p>`,
    afterMain: state === 'signin'
      ? codeRequestScripts()
      : state === 'list' && backups.length
        ? `<script>${backupReclaimJs()}</script>`
        : '',
  });
}

function deletionPasskeyScript() {
  return `<script>
document.querySelectorAll('[data-deletion-passkey]').forEach((button) => button.addEventListener('click', async () => {
  const status = document.getElementById('deletion-passkey-status');
  const purpose = button.dataset.purpose;
  try {
    const start = await fetch(${JSON.stringify(appendExplicitLang('/account/delete/proof/passkey/start'))}, {method:'POST',headers:{'Content-Type':'application/json','Origin':location.origin},body:JSON.stringify({purpose})});
    const startBody = await start.json().catch(() => ({}));
    if (!start.ok) { status.textContent = typeof startBody.error === 'string' && startBody.error ? startBody.error : ${scriptText('account.deletion.passkeyproofcouldnotstart', "'")}; return; }
    const options = startBody.options;
    options.challenge = Uint8Array.from(atob(options.challenge.replace(/-/g,'+').replace(/_/g,'/')), c => c.charCodeAt(0));
    options.allowCredentials = (options.allowCredentials || []).map((item) => ({...item,id:Uint8Array.from(atob(item.id.replace(/-/g,'+').replace(/_/g,'/')), c => c.charCodeAt(0))}));
    const credential = await navigator.credentials.get({publicKey:options});
    const b64 = (value) => btoa(String.fromCharCode(...new Uint8Array(value))).replace(/\\+/g,'-').replace(/\\//g,'_').replace(/=+$/,'');
    const response = {id:credential.id,rawId:b64(credential.rawId),type:credential.type,response:{clientDataJSON:b64(credential.response.clientDataJSON),authenticatorData:b64(credential.response.authenticatorData),signature:b64(credential.response.signature),userHandle:credential.response.userHandle ? b64(credential.response.userHandle) : null},clientExtensionResults:credential.getClientExtensionResults()};
    const finish = await fetch(${JSON.stringify(appendExplicitLang('/account/delete/proof/passkey/finish'))}, {method:'POST',headers:{'Content-Type':'application/json','Origin':location.origin},body:JSON.stringify({purpose,response})});
    const finishBody = await finish.json().catch(() => ({}));
    if (!finish.ok) { status.textContent = typeof finishBody.error === 'string' && finishBody.error ? finishBody.error : ${scriptText('account.deletion.passkeyproofcouldnotbeverified', "'")}; return; }
    status.textContent = ${scriptText('account.portal.passkeyverified', "'")};
    if (purpose === 'delete') window.location.assign('${appendExplicitLang('/account/delete/review').replaceAll('\\', '\\\\').replaceAll("'", "\\'")}');
  } catch (_) { status.textContent = ${scriptText('account.deletion.passkeyproofcouldnotbeverified', "'")}; }
}));
</script>`;
}

function exportPasskeyScript() {
  return `<script>
document.querySelectorAll('[data-export-passkey]').forEach((button) => button.addEventListener('click', async () => {
  const status = document.getElementById('export-passkey-status');
  try {
    const start = await fetch(${JSON.stringify(appendExplicitLang('/account/export/proof/passkey/start'))}, {method:'POST',headers:{'Content-Type':'application/json','Origin':location.origin},body:'{}'});
    const startBody = await start.json().catch(() => ({}));
    if (!start.ok) { status.textContent = typeof startBody.error === 'string' && startBody.error ? startBody.error : ${scriptText('account.export.passkeyverificationcouldntstart', "'")}; return; }
    const options = startBody.options;
    options.challenge = Uint8Array.from(atob(options.challenge.replace(/-/g,'+').replace(/_/g,'/')), c => c.charCodeAt(0));
    options.allowCredentials = (options.allowCredentials || []).map((item) => ({...item,id:Uint8Array.from(atob(item.id.replace(/-/g,'+').replace(/_/g,'/')), c => c.charCodeAt(0))}));
    const credential = await navigator.credentials.get({publicKey:options});
    const b64 = (value) => btoa(String.fromCharCode(...new Uint8Array(value))).replace(/\\+/g,'-').replace(/\\//g,'_').replace(/=+$/,'');
    const response = {id:credential.id,rawId:b64(credential.rawId),type:credential.type,response:{clientDataJSON:b64(credential.response.clientDataJSON),authenticatorData:b64(credential.response.authenticatorData),signature:b64(credential.response.signature),userHandle:credential.response.userHandle ? b64(credential.response.userHandle) : null},clientExtensionResults:credential.getClientExtensionResults()};
    const finish = await fetch(${JSON.stringify(appendExplicitLang('/account/export/proof/passkey/finish'))}, {method:'POST',headers:{'Content-Type':'application/json','Origin':location.origin},body:JSON.stringify({response})});
    const finishBody = await finish.json().catch(() => ({}));
    if (!finish.ok) { status.textContent = typeof finishBody.error === 'string' && finishBody.error ? finishBody.error : ${scriptText('account.ownerexport.passkeycouldntbeverified', "'")}; return; }
    status.textContent = ${scriptText('account.portal.passkeyproofverified', "'")};
  } catch (_) { status.textContent = ${scriptText('account.ownerexport.passkeycouldntbeverified', "'")}; }
}));
</script>`;
}

// The step-up page a gated passkey/email route redirects to when the signed-in
// session has no fresh 'credential-change' proof. next is one of a small fixed
// set of settings pages (validated server-side) so the OTP form and the
// passkey script both know where to send the owner back once fresh.
export function renderCredentialChangeProofPage({
  menu,
  next = '/sign-in',
  error = '',
  sendError = '',
  status = '',
  passkeyStatus = '',
  passkeyRequired = false,
  otpVerified = false,
  codeSent = false,
}) {
  const verifyHintId = 'credential-change-otp-code-hint';
  const verifyErrorId = 'credential-change-otp-code-error';
  const verifyDescribedBy = error ? `${verifyHintId} ${verifyErrorId}` : verifyHintId;
  const errorSummary = sendError
    ? `<div class="error" role="alert" tabindex="-1" id="deletion-error-summary">
  <h2>${htmlText('account.deletion.thereisproblem')}</h2>
  <ul><li>${esc(sendError)}</li></ul>
</div>`
    : error
      ? `<div class="error" role="alert" tabindex="-1" id="deletion-error-summary">
  <h2>${htmlText('account.deletion.thereisproblem')}</h2>
  <ul><li><a href="#credential-change-otp-code">${esc(error)}</a></li></ul>
</div>`
      : '';
  const sendButtonClass = codeSent || Boolean(status) || Boolean(error) ? 'btn secondary' : 'btn primary';
  const verifyButtonClass = codeSent || Boolean(error) ? 'btn primary' : 'btn secondary';
  return layout({
    title: t('account.portal.confirmitsyou'),
    pickerHref: `/account/credential-change/proof?next=${encodeURIComponent(next)}`,
    body: `${topbar(menu)}
<a class="back" href="${escAttr(next)}">${BACK_SVG} ${htmlText('account.portal.back')}</a>
<h1>${htmlText('account.portal.confirmitsyou')}</h1>
${errorSummary}
<p class="notice" aria-live="polite" id="credential-change-otp-status">${esc(status)}</p>
${otpVerified ? '' : `<p class="lead">${htmlText('account.deletion.confirmitsyouwithfreshcode')}</p>
<div class="card"><form method="post" action="/account/credential-change/proof/otp">
<input type="hidden" name="next" value="${escAttr(next)}">
<button class="${sendButtonClass}" type="submit">${htmlText('account.deletion.sendcode')}</button>
</form></div>`}
${codeSent || error ? `<div class="card"><form method="post" action="/account/credential-change/proof/otp/verify">
<input type="hidden" name="next" value="${escAttr(next)}">
<p class="hint">${htmlText('account.portal.thischangeneedsfreshcodeentercode')}</p>
<div class="field">
  <label for="credential-change-otp-code">${htmlText('account.portal.n6digitcode')}</label>
  <p class="hint" id="${verifyHintId}">${htmlText('account.portal.thecodeexpiresin10minutes')}</p>
  <input id="credential-change-otp-code" name="code" type="text" inputmode="numeric" autocomplete="one-time-code" pattern="${codePattern}" required${error ? ` aria-invalid="true" aria-describedby="${verifyDescribedBy}"` : ` aria-describedby="${verifyHintId}"`}>
  ${error ? `<p class="error" id="${verifyErrorId}">${esc(error)}</p>` : ''}
</div>
<button class="${verifyButtonClass}" type="submit">${htmlText('account.portal.verifycode')}</button>
</form></div>` : ''}
${passkeyRequired ? `<h2 style="margin-top:24px">${htmlText('account.portal.passkeyverification2')}</h2>
<p class="notice" aria-live="polite" id="credential-change-passkey-status">${esc(passkeyStatus)}</p>
<p class="lead">${htmlText('account.portal.ifyouhaveanactivepasskeyyoumustalsoverifyitbef')}</p>
<div class="card"><form method="get" action="${escAttr(next)}">
<div class="btn-row">
<button class="btn secondary" type="button" data-credential-change-passkey data-next="${escAttr(appendExplicitLang(next))}">${htmlText('account.portal.verifywithpasskey2')}</button>
<button class="btn secondary" type="submit">${htmlText('account.portal.continue')}</button>
</div>
</form></div>
${lostPasskeyPointer(menu)}${credentialChangePasskeyScript()}` : ''}`,
  });
}

// A button with data-passkey-enough goes on once the passkey is verified, with no emailed code.
export function credentialChangePasskeyScript() {
  return `<script>
document.querySelectorAll('[data-credential-change-passkey]').forEach((button) => button.addEventListener('click', async () => {
  const status = document.getElementById('credential-change-passkey-status');
  const next = button.dataset.next;
  try {
    const start = await fetch(${JSON.stringify(appendExplicitLang('/account/credential-change/proof/passkey/start'))}, {method:'POST',headers:{'Content-Type':'application/json','Origin':location.origin},body:'{}'});
    const startBody = await start.json().catch(() => ({}));
    if (!start.ok) { status.textContent = typeof startBody.error === 'string' && startBody.error ? startBody.error : ${scriptText('account.credentialchange.passkeyverificationcouldnotstart', "'")}; return; }
    const options = startBody.options;
    options.challenge = Uint8Array.from(atob(options.challenge.replace(/-/g,'+').replace(/_/g,'/')), c => c.charCodeAt(0));
    options.allowCredentials = (options.allowCredentials || []).map((item) => ({...item,id:Uint8Array.from(atob(item.id.replace(/-/g,'+').replace(/_/g,'/')), c => c.charCodeAt(0))}));
    const credential = await navigator.credentials.get({publicKey:options});
    const b64 = (value) => btoa(String.fromCharCode(...new Uint8Array(value))).replace(/\\+/g,'-').replace(/\\//g,'_').replace(/=+$/,'');
    const response = {id:credential.id,rawId:b64(credential.rawId),type:credential.type,response:{clientDataJSON:b64(credential.response.clientDataJSON),authenticatorData:b64(credential.response.authenticatorData),signature:b64(credential.response.signature),userHandle:credential.response.userHandle ? b64(credential.response.userHandle) : null},clientExtensionResults:credential.getClientExtensionResults()};
    const finish = await fetch(${JSON.stringify(appendExplicitLang('/account/credential-change/proof/passkey/finish'))}, {method:'POST',headers:{'Content-Type':'application/json','Origin':location.origin},body:JSON.stringify({response})});
    const finishBody = await finish.json().catch(() => ({}));
    if (!finish.ok) { status.textContent = typeof finishBody.error === 'string' && finishBody.error ? finishBody.error : ${scriptText('account.credentialchange.passkeycouldntbeverified', "'")}; return; }
    if (finishBody.ready || 'passkeyEnough' in button.dataset) { window.location.href = next; return; }
    status.textContent = ${scriptText('account.portal.passkeyverified', "'")};
  } catch (_) { status.textContent = ${scriptText('account.credentialchange.passkeycouldntbeverified', "'")}; }
}));
</script>`;
}

export function renderSignInSessions({ rows, currentIdHash, now, menu }) {
  const hasOtherSessions = rows.some((row) => row.id_hash !== currentIdHash);
  const revokeOthers = hasOtherSessions
    ? `<div class="btn-row" style="margin-top:16px"><form method="post" action="/sign-in/sessions/revoke-others">
  <button class="btn danger" type="submit" onclick="return confirm(${escAttr(scriptText('account.signin.confirmotherdevicessignout', "'"))})">${htmlText('account.signin.signouteveryotherdevice')}</button>
</form></div>`
    : '';
  const rowHtml = rows.map((row) => {
    const isCurrent = row.id_hash === currentIdHash;
    const action = `/sign-in/sessions/${escAttr(row.id_hash)}/revoke`;
    const revoke = isCurrent
      ? ''
      : `<div class="trail"><form method="post" action="${action}"><button class="btn danger" type="submit">${htmlText('account.signin.signout')}</button></form></div>`;
    return `<div class="row" style="cursor:default">
  <div class="body">
    <div class="title">${esc(row.deviceLabel)}${isCurrent ? ' <span class="pill on" style="margin-left:4px"><span class="dot"></span>' + htmlText('account.signin.currentdevice') + '</span>' : ''}</div>
    <div class="desc">${esc(row.ipLabel)} ${htmlText('account.portal.lastactive')} ${esc(formatRelativeTime(row.last_active_at, now))} ${htmlText('account.portal.signedin')} ${esc(formatRelativeTime(row.created_at, now))}</div>
  </div>
  ${revoke}
</div>`;
  }).join('');
  return layout({
    title: t('account.portal.sessions'),
    body: `${topbar(menu)}
<a class="back" href="/sign-in">${BACK_SVG} ${htmlText('account.portal.yoursignin')}</a>
<h1>${htmlText('account.portal.sessions')}</h1>
<p class="lead">${htmlText('account.signin.devicesandphonescurrentlysignedinmanage')}</p>
<div class="group">${rowHtml}</div>
${revokeOthers}`,
  });
}

export function renderSignInPasskeys({ rows, enrollJsIncluded, menu }) {
  const emptyState = rows.length === 0
    ? `<p class="empty">${htmlText('account.passkey.nopasskeysenrollednexttimeyousign')}</p>`
    : '';
  const rowHtml = rows.map((row) => {
    const renameAction = `/sign-in/passkeys/${escAttr(row.credential_id)}/rename`;
    const removeAction = `/sign-in/passkeys/${escAttr(row.credential_id)}/remove`;
    return `<div class="row" style="cursor:default">
  ${IC_PASSKEY_SVG}
  <div class="body">
    <div class="title">${esc(row.name)}</div>
    <div class="desc">${esc(row.addedText)} · ${esc(row.lastUsedText)}</div>
    <form method="post" action="${renameAction}" style="margin-top:12px">
      <label for="friendly-name-${escAttr(row.credential_id)}">${htmlText('account.cancel.name')}</label>
      <input id="friendly-name-${escAttr(row.credential_id)}" name="friendly_name" value="${escAttr(row.friendlyNameInput)}" maxlength="64" autocomplete="off">
      <div class="btn-row"><button class="btn secondary" type="submit">${htmlText('account.passkeys.rename')}</button></div>
    </form>
  </div>
  <div class="trail"><form method="post" action="${removeAction}">
    <button class="btn danger" type="submit" onclick="return confirm(${escAttr(scriptText('account.passkeys.confirmremoval', "'"))})">${htmlText('account.passkeys.remove')}</button>
  </form></div>
</div>`;
  }).join('');
  const groupHtml = rowHtml ? `<div class="group">${rowHtml}</div>` : '';
  return layout({
    title: t('account.passkeys.passkeys'),
    body: `${topbar(menu)}
<a class="back" href="/sign-in">${BACK_SVG} ${htmlText('account.passkeys.yoursignin')}</a>
<h1>${htmlText('account.passkeys.passkeys')}</h1>
<p class="lead">${htmlText('account.passkey.howyousigninyoucanhave')}</p>
<div id="passkey-list" tabindex="-1">${emptyState}
${groupHtml}</div>
<div class="card">
  <h2>${htmlText('account.passkeys.addapasskey')}</h2>
  <label for="passkey-friendly-name">${htmlText('account.passkeys.devicename')}</label>
  <input id="passkey-friendly-name" type="text" maxlength="64" placeholder="${attrText('account.passkeys.devicenameoptional')}" autocomplete="off">
  <div class="btn-row"><button id="passkey-add" class="btn primary" type="button">${htmlText('account.passkeys.addapasskey')}</button></div>
  <div id="passkey-enroll-error" class="error" hidden></div>
  </div>`,
    afterMain: enrollJsIncluded ? `<script>${enrollJs()}</script>` : '',
  });
}

export function renderServicesScout({ application, nowMs, flash = {}, menu, sppOnSale = false }) {
  const flashes = flashMessages(flash);
  // the old standalone scouts program had a news feed and a feedback form;
  // the converged portal drops both, but their destinations live on, news →
  // the public release notes, feedback → support. give them a permanent home
  // here, present in every scout state, as first-class destination rows.
  const scoutLinks = `<div class="group" style="margin-top:26px">
  <a class="row" href="https://solstone.app/releases">
    ${IC_NEWS_SVG}
    <div class="body">
      <div class="title">${htmlText('account.services.whatsnewinsolstone')} ${EXT_SVG}</div>
      <div class="desc">${htmlText('account.services.releasenoteswhatsshippedandwhat')}</div>
    </div>
    <div class="trail">${CHEVRON_SVG}</div>
  </a>
  <a class="row" href="/support">
    ${IC_SUPPORT_SVG}
    <div class="body">
      <div class="title">${htmlText('account.scout.sharefeedback')}</div>
      <div class="desc">${htmlText('account.services.telluswhatyoureseeingor')}</div>
    </div>
    <div class="trail">${CHEVRON_SVG}</div>
  </a>
</div>`;
  const page = ({ statusLine, lead, content = '' }) => layout({
    title: t('account.scout.scout'),
    body: `${topbar(menu)}
<a class="back" href="/">${BACK_SVG} ${htmlText('account.scout.yourservices')}</a>
${flashes}
<div class="pagehead">
  <h1>${htmlText('account.scout.scout')}</h1>
  <p class="signed-in">${statusLine}</p>
</div>
<p class="lead">${lead}</p>
${content}
${scoutLinks}`,
  });

  if (application?.status === 'revoked') {
    return page({
      statusLine: '<span class="pill off" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.services.accesshasended') + '</span>',
      lead: t('account.services.scoutaccessforthissigninhas'),
    });
  }

  if (application?.status === 'approved') {
    const ackForm = application.data_acked_at == null
      ? `<div class="card">
  <h2>${htmlText('account.services.confirmscoutcovenant')}</h2>
  ${scoutApplyForm({ includeUseCase: false, buttonText: t('account.services.iunderstand') })}
</div>`
      : '';
    return page({
      statusLine: '<span class="pill on" style="vertical-align:middle"><span class="dot"></span>' + htmlText('account.scout.approved') + '</span> ' + htmlText('account.scout.nbspscoutaccessisapprovedforthissignin') + '',
      lead: sppOnSale
        ? scoutBenefits()
        : t('account.services.confidentialprocessingisavailableapprovedscoutsena2'),
      content: ackForm,
    });
  }

  if (application?.status === 'pending') {
    const pendingText = application.applied_at == null
      ? t('account.scout.pending')
      : t('account.scout.pendingapplied', { relativeTime: formatRelativeTime(application.applied_at, nowMs) });
    return page({
      statusLine: `<span class="pill off" style="vertical-align:middle"><span class="dot"></span>${esc(pendingText)}</span>`,
      lead: t('account.services.yourscoutrequestisunderreview'),
    });
  }

  return page({
    statusLine: application ? pill('off', t('account.services.notapproved')) : '',
    lead: sppOnSale
      ? scoutBenefits()
      : t('account.services.requestscoutaccessforthissignin'),
    content: `<div class="card">
  <h2>${htmlText('account.services.requestaccess')}</h2>
  ${scoutApplyForm({ includeUseCase: true, buttonText: t('account.scout.apply') })}
</div>`,
  });
}

function scoutApplyForm({ includeUseCase, buttonText }) {
  const useCase = includeUseCase
    ? `<label for="use-case">${htmlText('account.portal.whatwouldyoulikeuseitfor')}</label>
    <textarea id="use-case" name="use_case" maxlength="2000"></textarea>`
    : '';
  return `<form method="post" action="/scout/apply">
    ${scoutCovenantFields()}
    ${useCase}
    <div class="btn-row" style="margin-top:20px">
      <button class="btn primary" type="submit">${esc(buttonText)}</button>
    </div>
  </form>`;
}

export function ackField(copy) {
  return `<label class="ack">
      <input type="checkbox" name="data_ack" value="yes" required>
      <span>${esc(copy)}</span>
    </label>`;
}

function scoutCovenantFields() {
  return `<p class="gd" style="margin:16px 0 12px">${scoutProgramCovenant()}</p>
    ${ackField(t('account.portal.iunderstand'))}`;
}

export function renderGoodbye() {
  return layout({
    title: t('account.signin.signedout'),
    afterMain: `<script>${clearSupportDraftJs()}
window.addEventListener('pageshow', function (event) { if (event.persisted) location.reload(); });
document.addEventListener('visibilitychange', function () { if (!document.hidden) location.reload(); });</script>`,
    body: `${brandbar()}
<h1>${htmlText('account.signin.signedout2')}</h1>
<p class="lead">${htmlText('account.signin.seeyounexttime')}</p>
<a class="btn secondary" href="/">${htmlText('account.signin.startover')}</a>`,
  });
}

// Terms of Service copy is sourced from the canonical Terms text via the account i18n catalog.
// Keep top-level divisions (Short version, How to read, Part one, Part two, statutory annex) at <h2>
// and numbered clauses (1–16) at <h3>; never alter the published legal wording here.
export function renderServicesTerms({ deletionActive = false } = {}) {
  const translated = termsTranslated();
  // On a translated page the notice is in the footer only.
  const notice = translated ? '' : portalEnglishNotice('margin:10px 0 18px');
  // Exactly the approved text: no isolation characters around names and links.
  const t = tPlain;
  const terms = () => {
    const enTitle = t('account.terms.solstoneservicesterms');
    return {
      title: enTitle,
      body: `<h1>${esc(enTitle)}</h1>
<p class="meta"><em>${esc(t('account.terms.effectivenovember102026solpbcacoloradopublicbe'))}</em></p>
<p>${termsText('account.terms.thesetermscover1servicessolstoneapp2theplaceyo', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p class="terms-box"><strong>${esc(t('account.terms.paidservicesrenewautomaticallyasubscriptionren'))}</strong></p>
<h2>${esc(t('account.terms.shortversion'))}</h2>
<ul>
  <li>${termsText('account.terms.n1nothinghereisrequired2thesolstonesoftwareruns', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.yourjournalisalwaysprivateonlyyoursand1nothing', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1youcanalwaysturnaserviceoffandwhatsolpbcrunsf', ["<strong>", "</strong>"])}</li>
  <li>${termsText(cancelVariant('account.terms.n1ifyoupayitrenewsuntilyoucancelandcancelingisa'), ["<strong>", "</strong>", "<em>", "</em>", "<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1ifyoustoppayingforencryptedbackupwekeeptheenc', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1whatweholdissmallnamedandmostlyyourstoseeexpo', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1weneverselllicensesublicenseorleaseyourdataan', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/articles\">", "</a>"])}</li>
  <li>${termsText('account.terms.n1ifsomethinggoeswrongwhethertheclaimisaboutase', ["<strong>", "</strong>"])}</li>
  <li><strong>${esc(t('account.terms.ifthesetermschangeinwaythat'))}</strong></li>
</ul>
<h2>${esc(t('account.terms.howreadtheseterms'))}</h2>
<p>${esc(t('account.terms.shortversionissummarysectionsbelowcarry'))}</p>
<p>${termsText('account.terms.twootherdocumentsgowiththesetermsthe1privacypo', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy\">", "</a>"])}</p>
<hr>
<h2>${esc(t('account.terms.partonewhatapplieseverything'))}</h2>
<h3>${esc(t('account.terms.n1whothesetermsarebetweenand'))}</h3>
<p>${termsText('account.terms.thesetermsareacontractbetweenyouand1solpbc2aco', ["<strong>", "</strong>"])}</p>
<ul>
  <li>${termsText('account.terms.n1servicessolstoneapp2theservicesportalwhereyou', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1thesolstoneservices2solpbcrunsforyouprivatene', ["<strong>", "</strong>"])}</li>
  <li><strong>${esc(t('account.terms.scoutprogram'))}</strong></li>
</ul>
<p>${esc(t('account.terms.theydontcoversolstonesoftwareitself'))}</p>
<p>${esc(t('account.terms.youagreethesetermsfirsttimeyou'))}</p>
<p>${esc(t('account.terms.youneedbeatleast13sign'))}</p>
<h3>${esc(t('account.terms.n2yoursignin'))}</h3>
<ul>
  <li>${termsText('account.terms.n1howitworks2yousigninwithyouremailwesendyouaco', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1whatweholdforasignin2theprivacypolicylistseac', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#sign-in\">", "</a>", "<a href=\"https://services.solstone.app/transparency\">", "</a>", "<a href=\"https://services.solstone.app/support\">", "</a>"])}</li>
  <li>${termsText('account.terms.n1itsyourstokeepsafe2asigninisforonepersonkeepy', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1thesolstoneapphasnosigninofitsown2theportalis', ["<strong>", "</strong>"])}</li>
</ul>
<h3>${esc(t('account.terms.n3payingrenewingandcanceling'))}</h3>
<p>${esc(t('account.terms.thissectionappliesanyserviceyousubscribe'))}</p>
<ul>
  <li>${termsText('account.terms.n1everythingisshownbeforeyoupay2eachservicehasa', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1yoursubscriptionrenewsautomatically2attheendo', ["<strong>", "</strong>", "<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1arenewalisneverasurprise2onanannualplanweemai', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1wetellyoubeforeapricechanges2apricechangeisam', ["<strong>", "</strong>"])}</li>
  <li>${termsText(cancelVariant('account.terms.n1cancelanytimewithnomorestepsthanittooktosubsc'), ["<strong>", "</strong>", "<em>", "</em>", "<em>", "</em>"])}</li>
  <li id="withdrawal">${termsText(withdrawalLocale() !== SOURCE_LOCALE ? 'account.withdrawal.terms' : 'account.terms.n1youcanwithdrawwithin14daysforafullrefundwhere', ["<strong>", "</strong>", "<em>", "</em>"])}</li>
  <li>${termsText('account.terms.n1whenacanceltakeseffect2onamonthlyplanandinthe', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1nothingonyourdevicesislostwhenaservicestopswi', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1refunds2awithdrawalwithin14daysrefundseveryth', ["<strong>", "</strong>", "<strong>", "</strong>"])}</li>
</ul>
<p>${termsText('account.terms.n1withdrawalform2fillthisinandsenditonlyifyouwa', ["<strong>", "</strong>"])}</p>
<p>${esc(t('account.terms.solpbc16095east109thplacecommerce'))}</p>
<p>${esc(t('account.terms.iherebygivenoticethatiwithdraw'))}</p>
<p>${esc(t('account.terms.orderedon'))}</p>
<p>${esc(t('account.terms.name'))}</p>
<p>${esc(t('account.terms.address'))}</p>
<p>${esc(t('account.terms.signatureonlyifyousendthison'))}</p>
<p>${esc(t('account.terms.date'))}</p>
<h3>${esc(t('account.terms.n4paymentishandledbystripe'))}</h3>
<ul>
  <li>${termsText('account.terms.wedonttakeorstoreyourcardpaymentsrunthrough1st', ["<strong>", "</strong>", "<a href=\"https://stripe.com/legal\">", "</a>", "<a href=\"https://stripe.com/privacy\">", "</a>"])}</li>
  <li>${termsText('account.terms.whatwesendstripewhatwekeepfromwhatitsendsbacka', ["<a href=\"https://solpbc.org/privacy#billing\">", "</a>", "<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.striperunsthefraudandantimoneylaunderingchecks', ["<a href=\"https://solpbc.org/privacy#processors\">", "</a>"])}</li>
</ul>
<h3>${esc(t('account.terms.n5fairuse'))}</h3>
<p>${esc(t('account.terms.servicesareforyouyourownjournal'))}</p>
<p>${termsText('account.terms.n1whatsuspensioncantouchandwhatitnevercan2susta', ["<strong>", "</strong>"])}</p>
<h3>${esc(t('account.terms.n6howyourdataisusedand'))}</h3>
<p>${termsText('account.terms.n1whataservicehandlestodoitsjob2isinitssectioni', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1thecovenants2ourarticlesofincorporationcarrya', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<ul>
  <li>${esc(t('account.terms.neverselllicensesublicenseorleaseyour'))}</li>
  <li>${esc(t('account.terms.neveruseitfortargetedadvertisingor'))}</li>
  <li>${esc(t('account.terms.neverhanditoutsidesolpbcexcept'))}</li>
  <li>${esc(t('account.terms.andcarryallthisthroughanysale'))}</li>
</ul>
<p>${termsText('account.terms.theprivacypolicysetsouteachoftheseinfullitscit', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#covenants\">", "</a>", "<a href=\"https://solpbc.org/articles\">", "</a>"])}</p>
<p>${termsText('account.terms.n1whoprocessesdataforus2cloudflaremicrosoftazur', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#processors\">", "</a>"])}</p>
<h3>${esc(t('account.terms.n7howlongwekeepitclosing'))}</h3>
<p>${termsText('account.terms.n1theprivacypolicyisthehomeforallofthisanditisp', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#what-we-hold\">", "</a>", "<a href=\"https://solpbc.org/privacy#your-rights\">", "</a>"])}</p>
<ul>
  <li>${termsText('account.terms.n1itstopstheservicesonyoursigninassoonasyouconf', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1youhave72hourstochangeyourmind2keepyoursignin', ["<strong>", "</strong>"])}</li>
  <li>${termsText(cancelVariant('account.terms.n1whenthe72hoursareupitendsyoursubscriptions2ev'), ["<strong>", "</strong>", "<em>", "</em>"])}</li>
  <li>${termsText('account.terms.hostedbackupclosureschedule', ["<strong>", "</strong>", "<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1somethingsoutlastitandtheprivacypolicynamesth', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1itnevertouches2yourjournalonyourdevicesyourde', ["<strong>", "</strong>"])}</li>
</ul>
<p>${esc(t('account.terms.youhaveprivacyrightsyourstateor'))}</p>
<h3>${esc(t('account.terms.n8servicesareprovidedasis'))}</h3>
<p>${esc(t('account.terms.weworkkeepeveryserviceupbut'))}</p>
<p>${termsText('account.terms.n1tothefullestextentpermittedbylaweachserviceis', ["<strong>", "</strong>"])}</p>
<h3>${esc(t('account.terms.n9changestheseterms'))}</h3>
<p>${esc(t('account.terms.wemayupdatethesetermsifchange'))}</p>
<p>${esc(t('account.terms.whenweaddserviceweaddits'))}</p>
<p>${esc(t('account.terms.nochangethesetermscanweakencovenants'))}</p>
<h3>${esc(t('account.terms.n10legaldetails'))}</h3>
<ul>
  <li>${termsText('account.terms.thesetermsarebetweenyouand1solpbc2acoloradopub', ["<strong>", "</strong>", "<strong>", "</strong>"])}</li>
  <li>${esc(t('account.terms.thesetermsprivacypolicydisclosureyoure'))}</li>
  <li>${esc(t('account.terms.whensectionsaysweemailyouwe'))}</li>
  <li>${esc(t('account.terms.ifcourtfindspartthesetermsunenforceable'))}</li>
  <li>${esc(t('account.terms.wecanhandthesetermsoryour'))}</li>
  <li>${termsText('account.terms.n1yourrightsasaconsumer2ifaserviceisntasdescrib', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1whattheservicesworkwith2eachserviceworkswitht', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1questionsandcomplaints2supportsolstoneappor15', ["<strong>", "</strong>"])}</li>
</ul>
<hr>
<h2>${esc(t('account.terms.parttwoeachserviceoneattime'))}</h2>
<p>${esc(t('account.terms.eachsectionbelowcoversoneservicesol'))}</p>
<h3>${esc(t('account.terms.n11privatenetworkrelay'))}</h3>
<p>${termsText('account.terms.n1whatitis2arelaysolpbcrunssoyourdevicescanreac', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1youneverhavetopayus2thesameprivateconnectioni', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1blindbyconstruction2therelaypassesencryptedby', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1whattherelayhandlesandwhatwekeep2tomoveyourby', ["<strong>", "</strong>", "<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#private-network\">", "</a>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1whenitstops2cancelorletitlapseandtherelaykeep', ["<strong>", "</strong>"])}</p>
<h3>${esc(t('account.terms.n12encryptedbackupoperatedtier'))}</h3>
<p>${termsText('account.terms.n1whatitis2storagesolpbcrunssoanencryptedcopyof', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1youneverhavetopayus2pointsolstoneatyourownbuc', ["<strong>", "</strong>", "<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1encryptedbyconstructiononlyyoucanreadit2befor', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1whatthestoragehandlesandwhatwekeep2theencrypt', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#encrypted-backup\">", "</a>"])}</p>
<p>${termsText('account.terms.n1yourrecoverykeyistheonlykey2whenyousetupbacku', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1asecondcopyunlessyouchooseotherwise2anencrypt', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1afteryoursubscriptionlapseswekeepyourencrypte', ["<strong>", "</strong>"])}</p>
<ul>
  <li>${esc(t('account.terms.theoperatedstoragekeepsrunninguntilyoursubscri'))}</li>
  <li>${esc(t('account.terms.yourencryptedblocksthenstayinour'))}</li>
  <li>${esc(t('account.terms.after30daysoperatedcopyispermanently'))}</li>
</ul>
<p>${esc(t('account.terms.youcanalsodeleteoperatedcopyyourself'))}</p>
<p>${termsText('account.terms.n1fairusespecifically2theoperatedtierisforbacki', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1alimitspecifictothisservice2theoperatedcopyis', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<h3>${esc(t('account.terms.n13confidentialprocessing'))}</h3>
<p>${termsText('account.terms.n1whatitis2anaimodelsolpbcrunsonconfidentialgpu', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1youneverhavetopayus2thisiscapacitynotagateyou', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1amodelsolpbcrunsitself2ourownmodelweightsserv', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1itsprotecteddifferentlyfromourotherthreeservi', ["<strong>", "</strong>", "<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.confidentialprocessingpin', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1thehardwareismicrosoftazuresandazurecantseein', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1speech2whentheaudioswitchisonyourjournal', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1youruseismeteredinsidethecontainer2theservice', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1accessandwhatyourplanincludes2accessisbysubsc', ["<strong>", "</strong>"])}</p>
<p>${termsText(cancelVariant('account.terms.n1turningitoff2turnitofffromthejournalanytimean'), ["<strong>", "</strong>", "<em>", "</em>"])}</p>
<p>${termsText('account.terms.n1whenitstops2cancelorletitlapseandconfidential', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1whatwekeep2runningthisserviceinvolvesafewdiff', ["<strong>", "</strong>"])}</p>
<ul>
  <li>${termsText('account.terms.n1whatyousendthemodel2thetextandimagesyourjourn', ["<strong>", "</strong>", "<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1nothingyousendisusedtotrainanything2notourmod', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1accessrecordsnotcontent2toruntheserviceandcon', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#confidential-processing\">", "</a>"])}</li>
  <li>${termsText('account.terms.n1insidethecontainer2theservicekeepsthecountofh', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1wekeepnoconnectionmetadataforthisservice2beyo', ["<strong>", "</strong>"])}</li>
</ul>
<p>${termsText('account.terms.n1whatthemodelproducesisnotadviceandnobodycheck', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1fairusespecifically2confidentialprocessingisf', ["<strong>", "</strong>"])}</p>
<h3>${esc(t('account.terms.n14solstoneme'))}</h3>
<p>${termsText('account.terms.n1whatitis2anaddressontheinternetforyourjournal', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1youneverhavetopayus2yourjournaldoesntneedsolp', ["<strong>", "</strong>", "<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1blindbyconstructionandthisrelayholdsnostateab', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.solstonemeaddressandcertificate', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1youraddressisneveranyoneelses2anaddressoncemi', ["<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1whateachagentmayseeisyourstosetandwerenotinit', ["<strong>", "</strong>", "<strong>", "</strong>", "<strong>", "</strong>", "<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1theagentisyoursandthecompanybehinditisntours2', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1whatthisrelayandourcontrolplanehandleandwhatw', ["<strong>", "</strong>", "<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#solstone-me\">", "</a>"])}</p>
<p>${termsText(cancelVariant('account.terms.n1turningitoffandhowquicklythattakeseffect2turn'), ["<strong>", "</strong>", "<em>", "</em>"])}</p>
<p>${termsText('account.terms.n1ajournalthatisntreachableisordinary2yourjourn', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1fairusespecifically2thisisforyourownagentsrea', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1whenitstops2cancelorletitlapseandthesolstonem', ["<strong>", "</strong>"])}</p>
<h3>${esc(t('account.terms.n15notifications'))}</h3>
<p>${termsText('account.terms.n1whatitis2notificationsarebuiltintothesolstone', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1onthedeviceandonyourphone2aheadsupcanbealocal', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1thehopforiphone2reachinganiphoneneedsahopbeca', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#notifications\">", "</a>"])}</p>
<p>${termsText('account.terms.n1notatrackingsurface2noanalyticsnobehavioralpr', ["<strong>", "</strong>"])}</p>
<p>${termsText('account.terms.n1turningitoff2turnnotificationsoffonanydevicea', ["<strong>", "</strong>"])}</p>
<h3>${esc(t('account.terms.n16scoutprogram'))}</h3>
<p>${esc(t('account.terms.scoutissolpbcstesterprogram'))}</p>
<ul>
  <li>${termsText('account.terms.n1complimentarymeanscomplimentary2whileyoureana', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1itcanend2scoutstatusisourstograntandourstoend', ["<strong>", "</strong>"])}</li>
  <li>${termsText('account.terms.n1whatwekeep2yourapplicationyouracknowledgmento', ["<strong>", "</strong>", "<a href=\"https://solpbc.org/privacy#scout\">", "</a>"])}</li>
</ul>
<hr>
<p class="meta"><em>${esc(t('account.terms.thesetermsdescribeservicessolpbcruns'))}</em></p>
<hr>
<h2>${esc(t('account.terms.forconsumersinfrancearticlesl2151tol2153andl24'))}</h2>
<div lang="fr">
<p><strong>${esc(t('account.terms.articlel2151'))}</strong></p>
<p>${esc(t('account.terms.pourlescontratsdeprestationsdeservicesconclusp'))}</p>
<p>${esc(t('account.terms.lorsquecetteinformationneluiapaseteadresseecon'))}</p>
<p>${esc(t('account.terms.lesavanceseffectueesapresladernieredatederecon'))}</p>
<p>${esc(t('account.terms.lesdispositionsdupresentarticlesappliquentsans'))}</p>
<p>${esc(t('account.terms.parexceptionaupremieralineadupresentarticlepou'))}</p>
<p><strong>${esc(t('account.terms.articlel21511'))}</strong></p>
<p>${esc(t('account.terms.lorsquuncontrataeteconcluparvoieelectroniqueou'))}</p>
<p>${esc(t('account.terms.aceteffetleprofessionnelmetaladispositionducon'))}</p>
<p>${esc(t('account.terms.undecretfixenotammentlesmodalitestechniquesden'))}</p>
<p><strong>${esc(t('account.terms.articlel2152'))}</strong></p>
<p>${esc(t('account.terms.lesdispositionsdupresentchapitrealexceptiondel'))}</p>
<p><strong>${esc(t('account.terms.articlel2153'))}</strong></p>
<p>${esc(t('account.terms.lesdispositionsdupresentchapitresontegalementa'))}</p>
<p><strong>${esc(t('account.terms.articlel2413'))}</strong></p>
<p>${esc(t('account.terms.lorsqueleprofessionnelnapasprocedeauremboursem'))}</p>
</div>`,
    };
  };
  const { title, body } = translated ? terms() : english(terms);
  const links = [];
  const sections = body.replace(/<h([23])>([^<]+)<\/h\1>/g, (_, level, heading) => {
    const id = 'terms-' + (links.length + 1);
    links.push(`<a href="#${id}">${heading}</a>`);
    return `<h${level} id="${id}">${heading}</h${level}>`;
  });
  const back = deletionActive ? '/account/delete' : '/';
  const nav = `<a class="back" href="${back}">${BACK_SVG} ${htmlText(deletionActive ? 'account.deletion.closingyoursignin' : 'account.billing.yourservices')}</a>
${languagePicker()}${notice}`;
  const contents = `<details class="terms-links fold"><summary>${htmlText('account.checkout.onthispage')}</summary>
<nav${translated ? '' : ' lang="en"'}>${links.join('')}</nav></details>`;
  return layout({ title, mainClass: 'terms', showPicker: false, deletionActive,
    body: `${brandbar()}${nav}<div${translated ? '' : ' lang="en"'}>${sections.replace('</h1>', () => '</h1>' + contents)}</div>` });

}

// Shown when the CSRF synchronizer token is missing or doesn't match, the
// rare residual case once the body-carried token defeats the common
// email-security link/header rewriting. Actionable and deliberately
// state-free (no host or account input) so the body is byte-identical on
// every token failure and leaks no enumeration signal.
export function renderForbidden() {
  return layout({
    title: t('account.signin.wecouldntverifythissignin'),
    showPicker: false,
    body: `${brandbar()}
<div class="card">
  <h1>${htmlText('account.signin.wecouldntverifythissignin')}</h1>
  <p>${htmlText('account.signin.youremailsecuritymayhavemodifiedlink')}</p>
  <p>${htmlText('account.portal.tocontinueopen')} <strong>https://services.solstone.app</strong> ${htmlText('account.portal.directlyinanewbrowsertabandrequestanewcode')}</p>
  <p><a href="https://services.solstone.app">${htmlText('account.signin.openservicessolstoneapp')}</a></p>
</div>`,
  });
}

export function renderNotFound() {
  return layout({
    title: t('account.signin.notfound'),
    showPicker: false,
    body: `${brandbar()}
<h1>${htmlText('account.signin.notfound')}</h1>
<p class="lead">${htmlText('account.signin.nothingatthisaddress')}</p>
<a class="btn secondary" href="/">${htmlText('account.signin.backhome')}</a>`,
  });
}

export function formatRelativeTime(tsMs, nowMs) {
  if (tsMs == null) return '—';
  const ts = Number(tsMs);
  const now = Number(nowMs);
  if (!Number.isFinite(ts) || !Number.isFinite(now)) return '—';
  const diff = Math.max(0, now - ts);
  if (diff < 60_000) return t('account.portal.justnow');
  const minutes = Math.floor(diff / 60_000);
  if (minutes < 60) return countText('account.portal.minuteago', { count: minutes });
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return countText('account.portal.hourago', { count: hours });
  if (hours < 48) return t('account.portal.yesterday');
  const days = Math.floor(hours / 24);
  if (days >= 30) return new Date(ts).toISOString().slice(0, 10);
  return countText('account.portal.dayago', { count: days });
}

export function formatByteSize(bytes) {
  const value = Number(bytes);
  if (!Number.isFinite(value) || value < 0) return '—';
  if (value < 1024) return t('account.portal.bytes2', { value1: Math.floor(value) });
  const units = ['KB', 'MB', 'GB'];
  let scaled = value / 1024;
  let unit = 0;
  while (scaled >= 1024 && unit < units.length - 1) {
    scaled /= 1024;
    unit += 1;
  }
  return `${Number(scaled.toFixed(1))} ${units[unit]}`;
}

function restoreCandidateDetail(candidate) {
  const date = formatDate(candidate.createdAt);
  if (candidate.sizeBytes == null) return t('account.services.enabled2', { date });
  return t('account.portal.lastbackupsizeenabled2', { relativeTime: formatRelativeTime(candidate.lastBackupMs, Date.now()), size: formatByteSize(candidate.sizeBytes), date });
}

function restoreCandidateLines(candidate) {
  return `<span style="display:block">${journalIdLabel(candidate.instanceId)}</span>${esc(restoreCandidateDetail(candidate))}`;
}

function billingCheckoutRow({ csrf, plan, title, buttonText, primary, action = '/billing/checkout', restoreIntent = false }) {
  // Display copy must match the configured Stripe price IDs; env stores opaque price IDs only.
  const buttonClass = primary ? 'btn primary' : 'btn secondary';
  return `<div class="row" style="cursor:default">
  <div class="body">
    <div class="title">${esc(title)}</div>
  </div>
  <div class="trail"><form method="post" action="${escAttr(action)}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="plan" value="${escAttr(plan)}">
    ${restoreIntent ? '<input type="hidden" name="intent" value="restore">' : ''}
    <button class="${buttonClass}" type="submit"${paymentLanguage()}>${esc(buttonText)}</button>
  </form></div>
</div>`;
}

// A checkout plan's price line, "$20 / year" or "$2.49 / month", from its unit amount in cents.
function planTitle(row) {
  return `${formatPlanPrice(row)} / ${t(row.plan === 'annual' ? 'account.billing.year' : 'account.billing.month')}`;
}

// The key facts shown before checkout, all together and apart from the rest of the page, beside
// the start-now box. A page offering two plans shows each plan's facts, then the lines no plan
// changes once. Nothing here renders while the subscription rules are off.
function keyFactsHtml(line) {
  return esc(line)
    .replaceAll(/\[(services\.solstone\.app\/terms)\]\((https:\/\/services\.solstone\.app\/terms)\)/g, '<a href="$2">$1</a>')
    .replaceAll(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
    .replaceAll(/\*([^*\n]+)\*/g, '<em>$1</em>');
}

function keyFactsList(lines) {
  return `<ul>
        ${lines.map((line) => `<li>${keyFactsHtml(line)}</li>`).join('\n        ')}
      </ul>`;
}

// Every plan's facts, then the lines no plan changes.
// "how to end it" names a button on the service page, so any other page says where that is.
function keyFactsBody(rows, service, { onServicePage = true } = {}) {
  const labels = contractLabels();
  // The plan picker and its price heading already use the page language.
  const lang = accountLocale() === checkoutLocale() ? '' : ` lang="${htmlLang()}"`;
  const titled = rows.map((row) => ({ ...row, title: planTitle(row), lang }));
  return withCheckout(() => checkoutFacts(titled, service, onServicePage, labels));
}

function checkoutFacts(rows, service, onServicePage, labels) {
  const planValues = (r) => ({
    service,
    price: formatPlanPrice(r),
    monthly_equivalent: formatPlanPrice({ unitAmount: Math.round(r.unitAmount / 12) }),
  });
  const interval = (r) => (r.plan === 'annual' ? 'year' : 'month');
  return rows.length === 1
    ? `<div data-key-info-plan="${escAttr(rows[0].plan)}">
      ${keyFactsList(keyFactsLines({ interval: interval(rows[0]), values: planValues(rows[0]), onServicePage, labels }))}
    </div>`
    : `${rows.map((r) => `<div data-key-info-plan="${escAttr(r.plan)}">
      <p${r.lang}><strong>${esc(r.title)}</strong></p>
      ${keyFactsList(keyFactsPlanLines({ interval: interval(r), values: planValues(r) }))}
    </div>`).join('\n    ')}
    <hr>
    <div data-key-info-shared>
      ${keyFactsList(keyFactsSharedLines({ values: { service }, onServicePage, labels }))}
    </div>`;
}

function keyInformation(rows, service) {
  return `<section class="card" data-key-info lang="${checkoutLang()}" style="margin:0 0 16px">
    <h2>${esc(checkoutText('account.checkout.beforeyousubscribethekeyfacts'))}</h2>
    ${keyFactsBody(rows, service)}
  </section>
    `;
}

// The lead of a service page's billing line: when it renews and at what price, or, once it is
// set to stop, how far it is paid.
function renewalLead({ paidThrough, cancelPending, plan }) {
  if (!paidThrough) return '';
  if (cancelPending) return t('account.portal.paidthrough2', { date: esc(paidThrough) });
  return plan
    ? t('account.portal.renewsonat', { date: esc(paidThrough), price: formatPlanPrice(plan), tax: taxWords(plan) })
    : t('account.portal.renewson', { date: esc(paidThrough) });
}

// A price set with tax included says so; one set before that says tax may be added.
function taxWords(plan) {
  return plan.taxIncluded ? t('account.renewal.taxincluded') : t('account.renewal.plusanysalestax');
}

// The checkout choices of a service page. With the withdrawal door on, the plans share one
// form carrying the unticked "start my service now" box, each plan its own submit button;
// with it off, each plan is its own form, as before.
function checkoutGroup({ csrf, rows, service, startNowBox = false, keyInfo = false, action = '/billing/checkout', restoreIntent = false }) {
  const info = keyInfo ? keyInformation(rows, service) : '';
  if (!startNowBox) {
    return `${info}<div class="group">
    ${rows.map((r) => billingCheckoutRow({ csrf, ...r, title: planTitle(r), action, restoreIntent })).join('\n    ')}
  </div>`;
  }
  return `<form method="post" action="${escAttr(action)}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    ${restoreIntent ? '<input type="hidden" name="intent" value="restore">' : ''}
    ${info}${startNowField()}
    <div class="group">
    ${rows.map((r) => `<div class="row" style="cursor:default">
  <div class="body">
    <div class="title">${esc(planTitle(r))}</div>
  </div>
  <div class="trail"><button class="${r.primary ? 'btn primary' : 'btn secondary'}" type="submit" name="plan" value="${escAttr(r.plan)}"${paymentLanguage()}>${esc(r.buttonText)}</button></div>
</div>`).join('\n    ')}
    </div>
  </form>`;
}

const withdrawalLang = () => htmlLang(withdrawalLocale());

function startNowField() {
  return `<label class="ack" lang="${checkoutLang()}">
      <input type="checkbox" name="start_now" value="yes" required>
      <span><strong>${esc(checkoutText('account.portal.startmyservicenow'))}</strong> ${esc(checkoutText('account.portal.imaskingsolpbcstartthis'))}</span>
    </label>`;
}

// The door. It restates the rule with its date only while that can't read as already passed.
function withdrawalDoor(withdrawal, { serviceName = '', service = '' } = {}) {
  if (!withdrawal) return '';
  return withWithdrawal(() => {
    const what = serviceName ? `${serviceName}: ` : '';
    const date = withdrawal.purchasedAt != null ? withdrawalDate(withdrawal.purchasedAt) : '';
    let lead = t('account.withdrawal.youcanstillwithdrawhereforafullrefund', { what });
    if (date && withdrawal.renewed) lead = t('account.withdrawal.youcanwithdrawuntiltheendofthe14thdayafterthed', { what, date });
    else if (date) lead = t('account.withdrawal.youcanwithdrawuntiltheendofthe14thdayafterfora', { what, date });
    return `<div class="card" lang="${withdrawalLang()}" style="margin-top:16px">
  <p>${esc(lead)}</p>
  ${service === 'spb_hosted' ? `<p class="disclosure">${esc(t('account.portal.wekeepyourencryptedbackupcopyfor'))}</p>` : ''}
  <a class="btn secondary" href="${escAttr(withdrawal.path)}">${esc(t('account.portal.withdrawfromcontracthere2'))}</a>
</div>`;
  });
}

// `flash.renewed` is when a withdrawn renewal was paid, in Unix seconds, given only for a renewed
// annual year with the subscription rules on.
function withdrawalFlashMessages(flash, serviceName) {
  const checkout = flash.checkout === 'start_now'
    ? `<p class="notice" lang="${checkoutLang()}">${esc(checkoutText('account.withdrawal.tickstartmyservicenowcontinue'))}</p>`
    : '';
  if (!flash.withdrawal) return checkout;
  return withWithdrawal(() => {
    const messages = [];
    const renewedOn = /^[1-9][0-9]*$/.test(flash.renewed || '') ? withdrawalDate(Number(flash.renewed)) : '';
    const refunding = renewedOn ? t('account.withdrawal.wererefundingeverythingyoupaidforitsrenewalon', { date: renewedOn }) : t('account.withdrawal.wererefundingeverythingyoupaidforit');
    if (flash.withdrawal === 'done') messages.push(t('account.withdrawal.wereceivedyourwithdrawalhasstoppedandwontrenew', { serviceName, refunding }));
    if (flash.withdrawal === 'done_unsent') messages.push(t('account.withdrawal.wereceivedyourwithdrawalhasstoppedandwontrenew2', { serviceName, refunding }));
    if (flash.withdrawal === 'missing') messages.push(t('account.withdrawal.thereisnosubscriptionherewithdrawfrom'));
    return checkout + messages.map((message) => `<p class="notice" lang="${withdrawalLang()}">${esc(message)}</p>`).join('');
  });
}

// The owner's own withdrawal page: who is signed in, the subscription, where the acknowledgement
// goes (all read-only, already known from the sign-in), one line on what happens, and one confirm
// button. Nothing else goes on it.
// `purchasedAt` is when the window opened: the purchase or, in a renewed annual year, when the
// renewal was paid, and then `boughtAt` is the purchase.
export function renderWithdrawal({ def, menu, csrf, primaryEmail, state, submittedAt = null, purchasedAt = null, renewed = false, boughtAt = null, monthsLeft = 0, ruleShown = false, plan = null, statement = '' }) {
  const quote = withdrawalQuote();
  const { title, backLabel, content } = withWithdrawal(() => {
    const service = withdrawalService(def.service);
    const title = t('account.withdrawal.withdrawfromyoursubscription2', { service });
    const backLabel = htmlText('account.withdrawal.back');
    const retention = def.service === 'spb_hosted' ? `<p class="disclosure">${esc(t('account.portal.wekeepyourencryptedbackupcopyfor'))}</p>` : '';
    const submitted = submittedAt != null ? formatMomentUtc(Math.floor(submittedAt / 1000), accountLocale()) : '';
    let inner;
    if (state === 'none') {
      inner = `<p class="lead">${esc(t('account.withdrawal.nopaid', { service }))}</p>`;
    } else if (state === 'finishing') {
      inner = `<p class="lead">${esc(t('account.withdrawal.wereceivedyourwithdrawalonandwerefinishingityo', { date: submitted }))}</p>`;
    } else if (state === 'failed') {
      inner = `<p class="lead">${esc(t('account.withdrawal.wereceivedyourwithdrawalonfinishingithitaprobl', { date: submitted }))}</p>`;
    } else if (state === 'unavailable') {
      inner = `<p class="lead">${esc(t('account.withdrawal.yoursubscriptiondetailsdidntloadso'))}</p>`;
    } else if (state === 'closed' && renewed) {
      // With no whole month left to refund, the refund clause drops, as every refund line does.
      const refund = monthsLeft > 0 ? t('account.withdrawal.andwerefundthewholemonthsleft') : '';
      const closed = quote('account.withdrawal.the14daystowithdrawfromsrenewalonareoveryoucan', { service, date: withdrawalDate(purchasedAt), refund });
      inner = `<p class="lead">${esc(closed)}</p>`;
    } else if (state === 'closed') {
      inner = `<p class="lead">${esc(t('account.withdrawal.the14daystowithdrawfromthissubscriptionboughto', { service, date: withdrawalDate(purchasedAt) }))}</p>`;
    } else if (!primaryEmail) {
      inner = `<p class="lead">${esc(t('account.withdrawal.thissigninhasnoemailaddress'))}</p>`;
    } else {
      const until = ruleShown ? nextSentence(t('account.withdrawal.youhaveuntiltheendofthe14thdayafter', { date: withdrawalDate(purchasedAt) })) : '';
      const lead = renewed
        ? t('account.withdrawal.ifyouwithdrawstopstodayandwerefundeverythingyo', { service, date: withdrawalDate(purchasedAt), until })
        : t('account.withdrawal.ifyouwithdrawstopstodayandwerefundeverythingyo2', { service, until });
      const subscriptionLine = t('account.withdrawal.subscriptioneveryboughton2', { service, price: formatPlanPrice(plan), interval: withdrawalInterval(plan.interval), date: withdrawalDate(renewed ? boughtAt : purchasedAt) });
      inner = `<div class="card">
  <p class="signed-in">${esc(t('account.withdrawal.signedinas2', { primaryEmail }))}</p>
  <p>${esc(subscriptionLine)}</p>
  <p>${esc(t('account.withdrawal.wellsendtheacknowledgementto', { primaryEmail }))}</p>
  <p>${esc(lead)}</p>
  ${retention}
  <form method="post" action="${escAttr(`/billing/withdraw/${def.slug}`)}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="statement" value="${escAttr(statement)}">
    <div class="btn-row" style="margin-top:16px">
      <button class="btn danger" type="submit">${esc(t('account.portal.confirmwithdrawal'))}</button>
    </div>
  </form>
</div>`;
    }
    return { title, backLabel, content: inner };
  });
  return layout({
    title,
    body: `${topbar(menu)}
${portalEnglishNotice()}<div lang="${withdrawalLang()}">
<a class="back" href="${escAttr(def.path)}">${BACK_SVG} ${backLabel}</a>
<div class="pagehead">
  <h1>${esc(title)}</h1>
</div>
${content}</div>`,
  });
}

// The cancel function's link, its page, its summary and its done page, in the approved wording.
// Nothing here renders while the subscription rules are off. The values arrive formatted.
const cancelText = (id, values) => withCancel(() => t(id, values));
const cancelLang = () => htmlLang(cancelLocale());
const monthsWord = (months) => (months === 1 ? cancelText('account.portal.month') : cancelText('account.portal.months'));
const CANCEL_WORDS = {
  title: (service) => cancelText('account.portal.cancelyoursubscription', { service }),
  signedInAs: (email) => cancelText('account.portal.signedinas', { email }),
  subscription: (v) => cancelText('account.portal.subscriptioneveryboughton', { serviceName: v.serviceName, price: v.price, interval: v.interval, purchaseDate: v.purchaseDate }),
  get name() { return cancelText('account.portal.yournameoptionalitgoesonlyintoyourconfirmation'); },
  get typeCancel() { return cancelText('account.portal.cancel'); },
  get typeCause() { return cancelText('account.portal.cancelforaseriousreasonsuchassomethingwedidwro'); },
  get reason() { return cancelText('account.portal.tellusthereason'); },
  earliest: (date) => cancelText('account.portal.itendsontheearliestitcan', { date }),
  earliestCause: (date) => cancelText('account.portal.itendsontheearliestanordinarycancelcan', { date }),
  yearEnd: (date) => cancelText('account.portal.attheendofthisplanyear', { date }),
  get today() { return cancelText('account.portal.today'); },
  keepsFirst: (service) => cancelText('account.portal.keepsworkinguntilthentheendoftheperiodyouvepai', { service }),
  keepsRenewed: (service, months, amount) => cancelText('account.portal.keepsworkinguntilthenandwerefundwholethesamewa', { service, months, monthsLabel: monthsWord(months), amount }),
  get endsToday() { return cancelText('account.portal.itendstodaywellansweryourreasonandwhetherweref'); },
  endsTodayRefund: (amount) => cancelText('account.portal.werefundthewholemonthslefteitherway', { amount }),
  get next() { return cancelText('account.portal.cancelcontinue'); },
  summary: (d) => withCancel(() => joinSentences(
    cancelText('account.portal.yourecancelingevery', { serviceName: d.serviceName, price: d.price, interval: d.interval }),
    d.reason != null ? cancelText('account.portal.foraseriousreason', { reason: d.reason }) : '',
    cancelText('account.portal.itendson', { endDate: d.endDate }),
    d.refund ? cancelText('account.portal.werefund', { refund: d.refund }) : '',
    cancelText('account.portal.wellsendtheconfirmationto', { email: d.email }),
  )),
  get back() { return cancelText('account.portal.back'); },
  received: (moment) => cancelText('account.portal.wereceivedyourcancellationon', { moment }),
  get emailed() { return cancelText('account.portal.weveemailedyouacopy'); },
  get save() { return cancelText('account.portal.savethispage'); },
  // Not in the approved wording: the dark build's short states for a page that can't offer the
  // cancel, kept as they were for review before the switch turns on.
  get noEmail() { return cancelText('account.cancel.thissigninhasnoemailaddressto'); },
  pending: (service, date) => cancelText('account.cancel.alreadysettoendon', { service, date }),
  unavailable: (service) => cancelText('account.cancel.itsdetailsdidntload', { service }),
  get unavailableError() { return cancelText('account.cancel.yoursubscriptiondetailsdidntloadtryagain'); },
};

// A cancel for a serious reason opens a support request carrying its type and the summary line.
export function cancelCauseTicket(declaration) {
  return english(() => ({ subject: CANCEL_WORDS.typeCause, description: CANCEL_WORDS.summary(declaration) }));
}

// Under the subscription rules (a cancel-contract href is present) the billing portal can no longer
// lift a cancel, so the "keep it" sentence is dropped; without them it stays as it was.
function keepItOn(rulesCancel, sentence) {
  return rulesCancel ? '' : sentence;
}

// "cancel contracts here", and beside it, inside a withdrawal window whose date can still be
// shown, the pointer to the door. '' with the subscription rules off.
function cancelContractLink(href, withdrawal = null, serviceName = '') {
  if (!href) return '';
  const pointer = withdrawalPointer(withdrawal, serviceName);
  return `\n${pointer ? `<p lang="${withdrawalLang()}" class="disclosure" style="margin-top:24px">${esc(pointer)}</p>\n` : ''}<p style="margin-top:${pointer ? '8' : '24'}px"><a class="btn secondary" lang="${cancelLang()}" href="${escAttr(href)}">${esc(contractLabels().cancel)}</a></p>`;
}

// The billing page's own "cancel contracts here" for one paid service, with its pointer.
function contractName({ service, retiredRelay }) {
  return withdrawalService(service, retiredRelay);
}

function billingCancelContract(entry) {
  if (!entry.cancelContract) return '';
  const pointer = withdrawalPointer(entry.withdrawal, contractName(entry));
  return `<div class="card" style="margin-top:16px">
  <h2>${esc(entry.name)}</h2>
  ${pointer ? `<p lang="${withdrawalLang()}">${esc(pointer)}</p>\n  ` : ''}<a class="btn secondary" lang="${cancelLang()}" href="${escAttr(entry.cancelContract)}">${esc(contractLabels().cancel)}</a>
</div>`;
}

// Inside a withdrawal window, what each of the two routes does: the door, and the cancel.
// The alternate paragraphs omit explanations about a button being in English.
const cancelVariant = (id) => cancelLocale() === SOURCE_LOCALE ? id : id.replace('account.', 'account.cancel.');
function cancelQuote(id, values) {
  return fillLabels(t(cancelVariant(id), values), contractLabels());
}

function withdrawalQuote() {
  const labels = contractLabels();
  const translated = cancelLocale() !== SOURCE_LOCALE;
  return (id, values) => fillLabels(t(translated ? id.replace('account.', 'account.cancel.') : id, values), labels);
}

function withdrawalPointer(withdrawal, serviceName) {
  const quote = withdrawalQuote();
  if (withdrawal?.purchasedAt == null || !serviceName || withdrawal.cancelPending) return '';
  return withWithdrawal(() => {
    const date = withdrawalDate(withdrawal.purchasedAt);
    if (!withdrawal.renewed) {
      return quote('account.withdrawal.youcanstillwithdrawuntiltheendofthe14thdayafte', { date, serviceName });
    }
    if (!Number.isInteger(withdrawal.renewalPaid) || withdrawal.renewalPaid <= 0) return '';
    return quote('account.withdrawal.youcanstillwithdrawfromthisrenewaluntiltheendo', { date, serviceName, price: formatPlanPrice({ unitAmount: withdrawal.renewalPaid }) });
  });
}

// The type of cancel decides what shows without script: the reason field, the earliest line's
// wording and the "today" option belong to a cancel for a serious reason.
const CANCEL_PAGE_STYLE = `<style>
#cc-type-cancel:checked ~ .cc-if-cause, #cc-type-cancel:checked ~ * .cc-if-cause { display: none; }
#cc-type-cause:checked ~ * .cc-if-ordinary { display: none; }
#cc-type-cancel, #cc-type-cause { margin: 0 3px 0 5px; vertical-align: middle; }
#cc-type-cancel + label, #cc-type-cause + label { display: inline-flex; align-items: center; vertical-align: middle; box-sizing: border-box; width: calc(100% - 32px); min-height: 46px; margin: 7px 0; padding-left: 10px; color: var(--ink); cursor: pointer; }
.cc-back { background: none; border: 0; padding: 0; font: inherit; cursor: pointer; }
.cc-note { margin: -6px 0 14px 30px; color: var(--ink-soft); }
@media print { .back, .cc-print { display: none; } }
</style>`;

function cancelContractPage(menu, title, content, { back = '', notice = '' } = {}) {
  return layout({
    title,
    body: `${topbar(menu)}
${portalEnglishNotice()}<div lang="${cancelLang()}">
${CANCEL_PAGE_STYLE}
${back}
${notice ? `<p class="notice">${esc(notice)}</p>` : ''}
<div class="pagehead">
  <h1>${esc(title)}</h1>
</div>
${content}</div>`,
  });
}

function cancelBackLink(href) {
  return `<a class="back" href="${escAttr(href)}">${BACK_SVG} ${esc(CANCEL_WORDS.back)}</a>`;
}

// The page for one paid subscription: who is signed in, the subscription, an optional name, the
// type of cancel, when it ends, and continue. Or, when it can't be offered, why.
export function renderCancelContract({ menu, csrf, primaryEmail, choice, view = null, input = {}, focusReason = false, error = '' }) {
  const def = choice.def;
  const name = withCancel(() => contractService(def.service)) ?? def.name;
  const page = (content) => cancelContractPage(menu, CANCEL_WORDS.title(name), content, {
    back: cancelBackLink(def.path),
    notice: error === 'unavailable' ? CANCEL_WORDS.unavailableError : '',
  });
  if (!primaryEmail) return page(`<p class="lead">${esc(CANCEL_WORDS.noEmail)}</p>`);
  if (!choice.offered) {
    return page(`<div class="card">
  <p>${esc(choice.unavailable ? CANCEL_WORDS.unavailable(name) : CANCEL_WORDS.pending(name, choice.endDate))}</p>
</div>`);
  }
  const cause = input.type === 'cause';
  const end = cause && input.end === 'today' && !view.earliestToday ? 'today' : (view.yearEndDate && input.end === 'period_end' ? 'period_end' : 'earliest');
  const radio = (value, extra = '') => `<input type="radio" name="end" value="${value}"${end === value ? ' checked' : ''}${extra}>`;
  const earliestNote = view.refund
    ? CANCEL_WORDS.keepsRenewed(name, view.refundMonths, view.refund)
    : (view.earliestIsPeriodEnd ? CANCEL_WORDS.keepsFirst(name) : '');
  const todayNote = withCancel(() => joinSentences(CANCEL_WORDS.endsToday, view.refund ? CANCEL_WORDS.endsTodayRefund(view.refund) : ''));
  return page(`<div class="card">
  <p class="signed-in">${esc(CANCEL_WORDS.signedInAs(primaryEmail))}</p>
  <p>${esc(CANCEL_WORDS.subscription(view))}</p>
  <form method="post" action="${escAttr(`${CANCEL_CONTRACT_PATH_HTML}/review`)}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="service" value="${escAttr(def.slug)}">
    <label for="cancel-name">${esc(CANCEL_WORDS.name)}</label>
    <input id="cancel-name" type="text" name="name" value="${escAttr(input.name || '')}" maxlength="200" autocomplete="name">
    <input type="radio" id="cc-type-cancel" name="type" value="cancel"${cause ? '' : ' checked'}><label for="cc-type-cancel">${esc(CANCEL_WORDS.typeCancel)}</label>
    <input type="radio" id="cc-type-cause" name="type" value="cause"${cause ? ' checked' : ''}><label for="cc-type-cause">${esc(CANCEL_WORDS.typeCause)}</label>
    <div class="cc-if-cause">
      <label for="cancel-reason">${esc(CANCEL_WORDS.reason)}</label>
      <textarea id="cancel-reason" name="reason" rows="3" maxlength="2000"${focusReason ? ' autofocus' : ''}>${esc(input.reason || '')}</textarea>
    </div>
    <div>
      <label class="ack">
        ${radio('earliest')}
        <span><span class="cc-if-ordinary">${esc(CANCEL_WORDS.earliest(view.earliestDate))}</span><span class="cc-if-cause">${esc(CANCEL_WORDS.earliestCause(view.earliestDate))}</span></span>
      </label>
      ${earliestNote ? `<p class="cc-note">${esc(earliestNote)}</p>` : ''}
      ${view.yearEndDate ? `<label class="ack">
        ${radio('period_end')}
        <span>${esc(CANCEL_WORDS.yearEnd(view.yearEndDate))}</span>
      </label>` : ''}
      ${view.earliestToday ? '' : `<label class="ack cc-if-cause">
        ${radio('today')}
        <span>${esc(CANCEL_WORDS.today)}</span>
      </label>
      <p class="cc-note cc-if-cause">${esc(todayNote)}</p>`}
    </div>
    <div class="btn-row" style="margin-top:16px">
      <button class="btn primary" type="submit">${esc(CANCEL_WORDS.next)}</button>
    </div>
  </form>
</div>`);
}

// The summary: the one line of what is being sent, a plain way back that keeps what was entered,
// and one cancel button. Nothing else.
export function renderCancelContractReview({ menu, csrf, statement, input, declaration }) {
  const back = `<form method="post" action="${escAttr(CANCEL_CONTRACT_PATH_HTML)}">
  <input type="hidden" name="csrf" value="${escAttr(csrf)}">
  <input type="hidden" name="service" value="${escAttr(input.slug)}">
  <input type="hidden" name="name" value="${escAttr(input.name)}">
  <input type="hidden" name="type" value="${escAttr(input.type)}">
  <input type="hidden" name="reason" value="${escAttr(input.reason)}">
  <input type="hidden" name="end" value="${escAttr(input.end)}">
  <button class="back cc-back" type="submit">${BACK_SVG} ${esc(CANCEL_WORDS.back)}</button>
</form>`;
  return cancelContractPage(menu, CANCEL_WORDS.title(declaration.serviceName), `<div class="card">
  <p>${esc(CANCEL_WORDS.summary(declaration))}</p>
  <form method="post" action="${escAttr(`${CANCEL_CONTRACT_PATH_HTML}/confirm`)}">
    <input type="hidden" name="csrf" value="${escAttr(csrf)}">
    <input type="hidden" name="statement" value="${escAttr(statement)}">
    <div class="btn-row" style="margin-top:16px">
      <button class="btn danger" type="submit">${esc(contractLabels().confirm)}</button>
    </div>
  </form>
</div>`, { back });
}

// After the press: when it was received, the summary line again, whether its email has gone, and
// a way to save the page.
export function renderCancelContractDone({ menu, declaration, emailed, backHref }) {
  return cancelContractPage(menu, CANCEL_WORDS.title(declaration.serviceName), `<div class="card">
  <p class="lead">${esc(CANCEL_WORDS.received(declaration.submitted))}</p>
  <p>${esc(CANCEL_WORDS.summary(declaration))}</p>
  ${emailed ? `<p>${esc(CANCEL_WORDS.emailed)}</p>` : ''}
  <div class="btn-row cc-print" style="margin-top:16px">
    <button class="btn secondary" type="button" onclick="window.print()">${esc(CANCEL_WORDS.save)}</button>
  </div>
</div>`, { back: cancelBackLink(backHref) });
}

function billingPortalForm({ csrf, service = '', buttonText = t('account.billing.managebilling'), buttonClass = 'btn primary', action = '/billing/portal' }) {
  return `<form method="post" action="${escAttr(action)}">
  <input type="hidden" name="csrf" value="${escAttr(csrf)}">
  ${service ? `<input type="hidden" name="service" value="${escAttr(service)}">` : ''}
  <button class="${buttonClass}" type="submit">${esc(buttonText)}</button>
</form>`;
}

function billingFlashMessages(flash, entitlement) {
  const messages = [];
  if (flash.checkout === 'retired') messages.push(t('account.enable.splretired.lead'));
  if (flash.checkout === 'invalid') messages.push(t('account.billing.chooseyearlyormonthlybilling'));
  if (flash.checkout === 'email') messages.push(t('account.billing.billingcouldntstarttryagain'));
  if (flash.checkout === 'error') messages.push(t('account.billing.billingcouldntstarttryagain'));
  if (flash.checkout === 'comped' && entitlement?.source === 'comp' && entitlement.status === 'active') messages.push(t('account.billing.yourealreadycoveredfreeasscout'));
  if (flash.billing === 'missing') messages.push(t('account.billing.billingmanagementisavailableafterhostingstarts'));
  if (flash.billing === 'error') messages.push(t('account.billing.billingmanagementdidntopentryagain'));
  if (flash.checkout === 'success' && !['active', 'past_due'].includes(entitlement?.status)) {
    return `<p class="notice">${guidance('pending')} <a href="/support">${htmlText('account.portal.support')}</a></p>`;
  }
  return messages.map((message) => `<p class="notice">${esc(message)}</p>`).join('');
}

function smeBillingFlashMessages(flash, entitlement) {
  const messages = [];
  if (flash.checkout === 'email') messages.push(t('account.billing.billingneedsanemailaddressonyour'));
  if (['invalid', 'error'].includes(flash.checkout)) messages.push(t('account.billing.billingcouldntstarttryagain'));
  if (flash.checkout === 'covered' && entitlement?.source === 'stripe' && ['active', 'past_due'].includes(entitlement.status)) messages.push(t('account.billing.thissigninalreadyhassubscription'));
  if (flash.checkout === 'comped' && entitlement?.source === 'comp' && entitlement.status === 'active') messages.push(t('account.billing.yourealreadycoveredfreeasscout'));
  if (flash.billing === 'missing') messages.push(t('account.billing.billingmanagementisavailableoncepaymenthas'));
  if (flash.billing === 'error') messages.push(t('account.billing.billingmanagementdidntopentryagain'));
  if (flash.checkout === 'success' && !['active', 'past_due'].includes(entitlement?.status)) {
    return `<p class="notice">${guidance('pending')} <a href="/support">${htmlText('account.portal.support')}</a></p>`;
  }
  return messages.map((message) => `<p class="notice">${esc(message)}</p>`).join('');
}

function spbBillingFlashMessages(flash, entitlement) {
  const messages = [];
  if (flash.checkout === 'invalid') messages.push(t('account.billing.chooseyearlyormonthlybilling'));
  if (flash.checkout === 'email') messages.push(t('account.billing.billingcouldntstarttryagain'));
  if (flash.checkout === 'error') messages.push(t('account.billing.billingcouldntstarttryagain'));
  if (flash.checkout === 'covered' && entitlement?.source === 'stripe' && ['active', 'past_due'].includes(entitlement.status)) messages.push(t('account.billing.thissigninalreadyhassubscription'));
  if (flash.checkout === 'comped' && entitlement?.source === 'comp' && entitlement.status === 'active') messages.push(t('account.billing.yourealreadycoveredfreeasscout'));
  if (flash.billing === 'missing') messages.push(t('account.billing.billingmanagementisavailableafterencryptedbackup'));
  if (flash.billing === 'error') messages.push(t('account.billing.billingmanagementdidntopentryagain'));
  if (flash.checkout === 'success' && !['active', 'past_due'].includes(entitlement?.status)) {
    return `<p class="notice">${guidance('pending')} <a href="/support">${htmlText('account.portal.support')}</a></p>`;
  }
  return messages.map((message) => `<p class="notice">${esc(message)}</p>`).join('');
}

function flashMessages(flash) {
  const messages = [];
  if (flash.apply === 'ok') messages.push(t('account.portal.scoutrequestreceived'));
  if (flash.apply === 'acked') messages.push(t('account.portal.scoutacknowledgementsaved'));
  if (flash.apply === 'no_ack') messages.push(t('account.portal.confirmyouunderstandbeforecontinuing'));
  return messages.map((message) => `<p class="notice">${esc(message)}</p>`).join('');
}

export function esc(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

export function escAttr(value) {
  return esc(value).replace(/"/g, '&quot;');
}

function billingDate(entitlement, stopping = entitlement?.cancel_at_period_end) {
  const end = entitlement?.current_period_end;
  return formatUnixSecondsDate(stopping && end != null ? lastServiceSeconds(end) : end);
}

function formatUnixSecondsDate(seconds) {
  if (seconds == null) return null;
  const value = Number(seconds);
  if (!Number.isFinite(value)) return null;
  return new Date(value * 1000).toISOString().slice(0, 10);
}

export function formatDate(tsMs) {
  const ts = Number(tsMs);
  if (!Number.isFinite(ts)) return '—';
  return new Date(ts).toISOString().slice(0, 10);
}

// A deadline an owner acts against, with its time and zone: 2026-10-04 16:52 UTC.
export function formatDeadline(tsMs) {
  const ts = Number(tsMs);
  if (!Number.isFinite(ts)) return '';
  const iso = new Date(ts).toISOString();
  return `${iso.slice(0, 10)} ${iso.slice(11, 16)} UTC`;
}
