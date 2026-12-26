import { t } from '../../i18n/account.mjs';

import { decryptEmail, hashKey, randomBase64Url, timingSafeEqual } from './crypto.js';
import { listAccountEmails } from './db.js';
import { signInRedirect } from './enable.js';
import {
  renderSupportDetail,
  renderSupportConfirmationRequired,
  renderSupportList,
  renderSupportNotFound,
  renderSupportRemoving,
  renderSupportTombstone,
  renderSupportUnavailable,
} from './support-html.js';
import { forbidden, html, supportOriginAllowed } from './index.js';
import { loadMenuContext } from './settings.js';
import { getValidSession } from './session.js';
import { SUPPORT_ID_REGEX } from './support-constants.js';
import { parseAbout } from './support-about.js';
import { acknowledgeSupport, callSupport, decodeCursor, mergeTickets } from './support-wire.js';

const supportLoadFailure = () => t('account.support.wecouldntloadyoursupportright');
const supportPartialNotice = () => t('account.support.somesupporthistorycouldnotbeloaded');
const supportEmailLimitation = () => t('account.support.weneedverifiedemailbeforeyoucan');
const activeFailure = () => t('account.support.wecouldntloadactiverequeststry');
const closedFailure = () => t('account.support.wecouldntloadclosedrequeststry');
const NO_STORE = { 'Cache-Control': 'no-store' };
const OPERATION_KEY = /^[A-Za-z0-9_-]{43}$/;

export function supportSignInPrompt(path) {
  if (path === '/support' || path === '/support/closed') return t('account.support.signinwithyouremailseeyour');
  const id = supportIdFromPath(path);
  return id ? t('account.support.signinwithyouremailseerequest', { id }) : null;
}

export async function handleSupportList(req, env) {
  const guard = await signedSupportSessionOrRedirect(req, env, '/support');
  if (new URL(req.url).searchParams.get('check') === 'draft') {
    if (guard instanceof Response) return new Response(null, { status: 401, headers: NO_STORE });
    return new Response(null, { status: 204, headers: { ...NO_STORE, 'X-Draft-Session': await draftSession(guard.session, env) } });
  }
  if (guard instanceof Response) return guard;
  return renderSupportListForSession(env, guard.session, guard.nowMs, { section: new URL(req.url).searchParams.get('section') });
}

export async function handleSupportClosed(req, env) {
  const guard = await signedSupportSessionOrRedirect(req, env, '/support/closed');
  if (guard instanceof Response) return guard;
  const url = new URL(req.url);
  const values = url.searchParams.getAll('cursor');
  const cursor = values.length === 1 ? values[0] : values.length === 0 ? null : undefined;
  const closed = await loadClosedHistory(env, guard.session.account_id, cursor, `/support/closed${url.search}`);
  return supportHtml(renderSupportList({ menu: await loadMenuContext(env, guard.session.account_id, guard.nowMs), draftTag: await draftSession(guard.session, env), csrf: await csrfToken(env), nowMs: guard.nowMs, sections: {
    active: hiddenSection(), closed, create: hiddenSection(),
  }}));
}

export async function handleSupportCreate(req, env) {
  if (!supportOriginAllowed(req)) return noStore(forbidden());
  const guard = await signedSupportSessionOrRedirect(req, env, '/support');
  if (guard instanceof Response) return guard;
  const form = await checkedForm(req, env);
  if (form === false) return noStore(forbidden());
  if (!form) return renderCreateState(env, guard, { outcome: errorOutcome(t('account.support.wecouldnotreadthatformreview')) });
  // A form left open in another tab must not create a ticket for a later sign-in.
  if (!timingSafeEqual(String(form.get('draft_session') || ''), await draftSession(guard.session, env))) {
    return noStore(forbidden());
  }
  const values = createValues(form);
  const keys = submittedKeys(form);
  const aboutFields = form.getAll('about');
  const about = parseAbout(aboutFields.length === 0 ? undefined : aboutFields.length === 1 ? aboutFields[0] : null);
  if (!about.ok) return renderCreateState(env, guard, { values, keys, outcome: errorOutcome(about.message) });
  if (about.value) values.about = about.value;
  if (!validCreate(values) || !keys) return renderCreateState(env, guard, { values, outcome: errorOutcome(t('account.support.reviewrequestbeforesendingit')) });
  const usable = await usableVerifiedEmails(env, guard.session.account_id);
  if (!usable.emails.length) return renderCreateState(env, guard, { values, keys, message: supportEmailLimitation() });
  const email = (usable.emails.find((row) => row.isPrimary) || usable.emails[0]).address;
  const parent = await runMutation(env, {
    ownerId: guard.session.account_id,
    idempotencyKey: keys.operationKey,
    mutation: 'ticket.create',
    path: '/api/services/tickets',
    verifiedEmail: email,
    json: values,
  });
  if (parent.classification === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: parent.data, clearDraft: true }));
  if (parent.classification === 'invalidState') return renderSupportListForSession(env, guard.session, guard.nowMs);
  if (parent.classification !== 'success') {
    if (parent.classification === 'idempotencyConflict') {
      return renderCreateState(env, guard, { values, keys, restartKeys: { operationKey: mintKey(), attachmentOperationKey: mintKey() }, outcome: outcomeFor(parent) });
    }
    return renderCreateState(env, guard, { values, keys: preserveKey(parent) ? keys : null, outcome: outcomeFor(parent, t('account.support.requestcouldnotbeconfirmedfileswere')) });
  }
  const files = selectedFiles(form);
  if (!files.length) return renderCreateState(env, guard, { createConfirmation: { id: parent.data.id } });
  const attachment = await sendAttachmentBatch(env, guard.session.account_id, parent.data.id, keys.attachmentOperationKey, files);
  if (attachment.classification === 'success') return renderCreateState(env, guard, { createConfirmation: { id: parent.data.id } });
  if (attachment.classification === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: attachment.data, clearDraft: true }));
  if (attachment.classification === 'idempotencyConflict') {
    return renderCreateState(env, guard, { createConfirmation: { id: parent.data.id }, outcome: reviewOutcome(attachmentRetryMessage(attachment)) });
  }
  return renderCreateState(env, guard, { attachmentRetry: { id: parent.data.id, operationKey: keys.attachmentOperationKey, message: attachmentRetryMessage(attachment) } });
}

export async function handleSupportDetail(req, env, id) {
  if (!SUPPORT_ID_REGEX.test(id || '')) return supportNotFoundResponse();
  const guard = await signedSupportSessionOrRedirect(req, env, `/support/${id}`);
  if (guard instanceof Response) return guard;
  return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
}

export async function handleSupportReply(req, env, id) {
  if (!supportOriginAllowed(req)) return noStore(forbidden());
  if (!SUPPORT_ID_REGEX.test(id || '')) return supportNotFoundResponse();
  const guard = await signedSupportSessionOrRedirect(req, env, `/support/${id}`);
  if (guard instanceof Response) return guard;
  const form = await checkedForm(req, env);
  if (form === false) return noStore(forbidden());
  if (!form) return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  const content = String(form.get('content') || '').trim();
  const keys = submittedKeys(form);
  if (!content || !keys) return renderSupportDetailForSession(env, guard.session, id, guard.nowMs, {
    forms: { reply: { ...keys, value: content, invalid: !content, outcome: errorOutcome(t(!content ? 'account.passkey.responserequired' : 'account.support.reviewrequestbeforesendingit')) } },
  });
  const detail = await ownedActiveDetail(env, guard.session.account_id, id, content);
  if (detail instanceof Response) return detail;
  const parent = await runMutation(env, {
    ownerId: guard.session.account_id, idempotencyKey: keys.operationKey, mutation: 'ticket.message',
    path: `/api/services/tickets/${encodeURIComponent(id)}/messages`, json: { content },
  });
  if (parent.classification === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: parent.data }));
  if (parent.classification === 'invalidState') return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (parent.classification !== 'success') return renderActiveDetail(env, guard, detail, {
    reply: { ...(preserveKey(parent) ? keys : {}), value: content, outcome: outcomeFor(parent, t('account.support.replycouldnotbeconfirmedfileswere')) },
  });
  const files = selectedFiles(form);
  if (!files.length) return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  const attachment = await sendAttachmentBatch(env, guard.session.account_id, id, keys.attachmentOperationKey, files);
  if (attachment.classification === 'success') return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (attachment.classification === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: attachment.data }));
  if (attachment.classification === 'invalidState') return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (attachment.classification === 'idempotencyConflict') return renderActiveDetail(env, guard, detail, {
    reply: { outcome: reviewOutcome(attachmentRetryMessage(attachment)) },
  });
  return renderActiveDetail(env, guard, detail, { reply: { ...keys, value: content, outcome: errorOutcome(attachmentRetryMessage(attachment)) }, attachmentRetry: {
    id, operationKey: keys.attachmentOperationKey, message: attachmentRetryMessage(attachment),
  }});
}

export async function handleSupportAttachments(req, env, id) {
  if (!supportOriginAllowed(req)) return noStore(forbidden());
  if (!SUPPORT_ID_REGEX.test(id || '')) return supportNotFoundResponse();
  const guard = await signedSupportSessionOrRedirect(req, env, `/support/${id}`);
  if (guard instanceof Response) return guard;
  const form = await checkedForm(req, env);
  if (form === false) return noStore(forbidden());
  const key = form && String(form.get('operation_key') || '');
  if (!form || !validOperationKey(key)) return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (!selectedFiles(form).length) return renderSupportDetailForSession(env, guard.session, id, guard.nowMs, {
    forms: { attachmentRetry: { id, operationKey: key } },
  });
  const detail = await ownedActiveDetail(env, guard.session.account_id, id);
  if (detail instanceof Response) return detail;
  const attachment = await sendAttachmentBatch(env, guard.session.account_id, id, key, selectedFiles(form));
  if (attachment.classification === 'success') return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (attachment.classification === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: attachment.data }));
  if (attachment.classification === 'invalidState') return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (attachment.classification === 'idempotencyConflict') return renderActiveDetail(env, guard, detail, {
    reply: { outcome: reviewOutcome(attachmentRetryMessage(attachment)) },
  });
  return renderActiveDetail(env, guard, detail, { attachmentRetry: { id, operationKey: key, message: attachmentRetryMessage(attachment) } });
}

export async function handleSupportResolution(req, env, id) {
  if (!supportOriginAllowed(req)) return noStore(forbidden());
  if (!SUPPORT_ID_REGEX.test(id || '')) return supportNotFoundResponse();
  const guard = await signedSupportSessionOrRedirect(req, env, `/support/${id}`);
  if (guard instanceof Response) return guard;
  const form = await checkedForm(req, env);
  if (form === false) return noStore(forbidden());
  const key = form && String(form.get('operation_key') || '');
  if (!form || !validOperationKey(key)) return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (form.get('resolution_retry') === 'refresh') return renderResolutionRefresh(env, guard, id, key);
  const outcome = String(form.get('outcome') || '');
  if (!['solved', 'still_need_help'].includes(outcome)) return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (outcome === 'solved' && !hasRemovalConfirmation(form)) {
    return supportHtml(renderSupportConfirmationRequired({ id, csrf: await csrfToken(env), operationKey: key, solved: true }));
  }
  const detail = await ownedActiveDetail(env, guard.session.account_id, id);
  if (detail instanceof Response) return detail;
  const result = await runMutation(env, {
    ownerId: guard.session.account_id, idempotencyKey: key, mutation: 'ticket.resolution',
    path: `/api/services/tickets/${encodeURIComponent(id)}/resolution`, json: { outcome },
  });
  if (result.classification === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: result.data }));
  if (result.classification === 'success' || result.classification === 'invalidState') return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (outcome === 'solved' && privacyMutationPending(result)) {
    return supportHtml(renderSupportRemoving({
      id,
      retryAfter: result.retryAfter,
      operationKey: preservePrivacyKey(result) ? key : null,
      retryAction: 'resolution',
      csrf: await csrfToken(env),
    }));
  }
  return renderActiveDetail(env, guard, detail, { resolution: {
    ...(preserveKey(result) ? { operationKey: key, solvedOperationKey: key } : {}), outcome: outcomeFor(result),
  } });
}

export async function handleSupportClose(req, env, id) {
  if (!supportOriginAllowed(req)) return noStore(forbidden());
  if (!SUPPORT_ID_REGEX.test(id || '')) return supportNotFoundResponse();
  const guard = await signedSupportSessionOrRedirect(req, env, `/support/${id}`);
  if (guard instanceof Response) return guard;
  const form = await checkedForm(req, env);
  if (form === false) return noStore(forbidden());
  const key = form && String(form.get('operation_key') || '');
  if (!form || !validOperationKey(key)) return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  if (form.get('close_retry') === 'refresh') return renderCloseRefresh(env, guard, id, key);
  if (!hasRemovalConfirmation(form)) {
    return supportHtml(renderSupportConfirmationRequired({ id, csrf: await csrfToken(env), operationKey: key }));
  }
  const detail = await ownedActiveDetail(env, guard.session.account_id, id);
  if (detail instanceof Response) return detail;
  const result = await runMutation(env, {
    ownerId: guard.session.account_id, idempotencyKey: key, mutation: 'ticket.close',
    path: `/api/services/tickets/${encodeURIComponent(id)}/close`, json: {},
  });
  if (result.classification === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: result.data }));
  if (privacyMutationPending(result)) return supportHtml(renderSupportRemoving({
    id,
    retryAfter: result.retryAfter,
    operationKey: preservePrivacyKey(result) ? key : null,
    csrf: await csrfToken(env),
  }));
  if (result.classification === 'invalidState') return renderSupportDetailForSession(env, guard.session, id, guard.nowMs);
  return renderActiveDetail(env, guard, detail, { close: { ...(preserveKey(result) ? { operationKey: key } : {}), outcome: outcomeFor(result) } });
}

async function renderSupportListForSession(env, session, nowMs, { section = null } = {}) {
  const csrf = await csrfToken(env);
  const usable = await usableVerifiedEmails(env, session.account_id);
  const create = createSection(usable.emails.length ? '' : supportEmailLimitation());
  if (section === 'active') {
    return supportHtml(renderSupportList({ menu: await loadMenuContext(env, session.account_id, nowMs), draftTag: await draftSession(session, env), csrf, nowMs, sections: {
      active: await loadActiveRequests(env, session.account_id, usable), closed: hiddenSection(), create,
    }}));
  }
  const [active, closed] = await Promise.all([loadActiveRequests(env, session.account_id, usable), loadClosedHistory(env, session.account_id, null)]);
  return supportHtml(renderSupportList({ menu: await loadMenuContext(env, session.account_id, nowMs), draftTag: await draftSession(session, env), csrf, nowMs, sections: { active, closed, create } }));
}

async function renderSupportDetailForSession(env, session, id, nowMs, { forms = null } = {}) {
  const usable = await usableVerifiedEmails(env, session.account_id);
  const detail = await loadDetailOwnerFirst(env, session.account_id, id, usable);
  if (detail.classification === 'notFound') return supportNotFoundResponse();
  if (detail.classification === 'closeInProgress') return supportHtml(renderSupportRemoving({ id, retryAfter: detail.retryAfter }));
  if (detail.classification !== 'success') return supportHtml(renderSupportUnavailable({ id }), { status: 502 });
  if (detail.data.type === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: detail.data.tombstone }));
  return renderActiveDetail(env, { session, nowMs }, detail.data, forms || freshForms(), usable.decryptSkipped ? [supportPartialNotice()] : []);
}

async function renderActiveDetail(env, guard, detail, overrides = {}, notices = []) {
  if (overrides.attachmentRetry) {
    // The reply form remains visible only as a new owner action; retry uses its own batch key.
    overrides.reply = { ...(overrides.reply || {}), outcome: overrides.reply?.outcome };
  }
  const fresh = freshForms();
  const forms = {
    ...fresh,
    ...overrides,
    reply: { ...fresh.reply, ...(overrides.reply || {}) },
    resolution: { ...fresh.resolution, ...(overrides.resolution || {}) },
    close: { ...fresh.close, ...(overrides.close || {}) },
  };
  return supportHtml(renderSupportDetail({ ...detail, menu: await loadMenuContext(env, guard.session.account_id, guard.nowMs), csrf: await csrfToken(env), nowMs: guard.nowMs, notices, forms }));
}

async function renderCloseRefresh(env, guard, id, key) {
  const detail = await loadDetail(env, id, guard.session.account_id);
  if (detail.classification === 'closeInProgress') return supportHtml(renderSupportRemoving({ id, retryAfter: detail.retryAfter, operationKey: key, csrf: await csrfToken(env) }));
  if (detail.classification === 'success' && detail.data.type === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: detail.data.tombstone }));
  if (detail.classification === 'success') {
    return renderActiveDetail(env, guard, detail.data, { close: { operationKey: key } });
  }
  if (detail.classification === 'notFound') return supportNotFoundResponse();
  return supportHtml(renderSupportRemoving({ id, operationKey: key, csrf: await csrfToken(env) }));
}

async function renderResolutionRefresh(env, guard, id, key) {
  const detail = await loadDetail(env, id, guard.session.account_id);
  if (detail.classification === 'closeInProgress') return supportHtml(renderSupportRemoving({
    id,
    retryAfter: detail.retryAfter,
    operationKey: key,
    retryAction: 'resolution',
    csrf: await csrfToken(env),
  }));
  if (detail.classification === 'success' && detail.data.type === 'tombstone') {
    return supportHtml(renderSupportTombstone({ tombstone: detail.data.tombstone }));
  }
  if (detail.classification === 'success') {
    return renderActiveDetail(env, guard, detail.data, {
      resolution: { solvedOperationKey: key },
    });
  }
  if (detail.classification === 'notFound') return supportNotFoundResponse();
  return supportHtml(renderSupportRemoving({
    id,
    operationKey: key,
    retryAction: 'resolution',
    csrf: await csrfToken(env),
  }));
}

async function ownedActiveDetail(env, ownerId, id, unsent = '') {
  const usable = await usableVerifiedEmails(env, ownerId);
  const result = await loadDetailOwnerFirst(env, ownerId, id, usable);
  if (result.classification === 'notFound') return supportNotFoundResponse();
  if (result.classification === 'closeInProgress') return supportHtml(renderSupportRemoving({ id, retryAfter: result.retryAfter }));
  if (result.classification !== 'success') return supportHtml(renderSupportUnavailable({ id, unsent }), { status: 502 });
  if (result.data.type === 'tombstone') return supportHtml(renderSupportTombstone({ tombstone: result.data.tombstone }));
  return result.data;
}

async function sendAttachmentBatch(env, ownerId, id, key, files) {
  const formData = new FormData();
  for (const file of files) formData.append('file', file, file.name);
  return runMutation(env, {
    ownerId, idempotencyKey: key, mutation: 'ticket.attachments',
    path: `/api/services/tickets/${encodeURIComponent(id)}/attachments`, formData,
  });
}

async function runMutation(env, options) {
  const result = await callSupport(env, { method: 'POST', ...options });
  if (!result.acknowledgeable) return result;
  const acknowledgement = await acknowledgeSupport(env, options);
  return acknowledgement.confirmed ? result : { classification: 'ambiguous', acknowledgeable: false, retryAfter: null };
}

async function loadActiveRequests(env, ownerId, usable) {
  const loaded = [];
  let failures = 0;
  const owner = await callSupport(env, { method: 'GET', path: '/api/services/tickets', ownerId });
  if (owner.classification === 'success') loaded.push(...owner.data); else failures += 1;
  for (const row of usable.emails) {
    const discovery = await callSupport(env, { method: 'GET', path: '/api/services/tickets', ownerId, verifiedEmail: row.address });
    if (discovery.classification === 'success') loaded.push(...discovery.data); else failures += 1;
  }
  if (!loaded.length && failures) return errorActive(activeFailure());
  const active = readyActive(mergeTickets(loaded));
  if (failures || usable.decryptSkipped) Object.assign(active, { error: supportPartialNotice(), retryHref: '/support?section=active' });
  return active;
}

async function loadClosedHistory(env, ownerId, cursor, suppliedRetryHref = null) {
  if (cursor === undefined || (cursor !== null && !decodeCursor(cursor).ok)) return errorClosed(closedFailure(), suppliedRetryHref || '/support/closed');
  const path = cursor === null ? '/api/services/tickets/closed' : `/api/services/tickets/closed?cursor=${encodeURIComponent(cursor)}`;
  const result = await callSupport(env, { method: 'GET', path, ownerId });
  const retryHref = cursor === null ? '/support/closed' : `/support/closed?cursor=${encodeURIComponent(cursor)}`;
  return result.classification === 'success' && result.data.tickets.length <= 25
    ? { state: 'ready', requests: result.data.tickets, nextCursor: result.data.nextCursor }
    : errorClosed(closedFailure(), retryHref);
}

async function loadDetailOwnerFirst(env, ownerId, id, usable) {
  const owner = await loadDetail(env, id, ownerId);
  if (owner.classification !== 'notFound') return owner;
  for (const row of usable.emails) {
    const found = await loadDetail(env, id, ownerId, row.address);
    if (found.classification !== 'notFound') return found;
  }
  return owner;
}

function loadDetail(env, id, ownerId, verifiedEmail) {
  return callSupport(env, { method: 'GET', path: `/api/services/tickets/${encodeURIComponent(id)}`, ownerId, verifiedEmail });
}

function draftSession(session, env) {
  return hashKey('support-draft', session.id_hash, env);
}

async function signedSupportSessionOrRedirect(req, env, path) {
  const nowMs = Date.now();
  const session = await getValidSession(req, env, nowMs);
  return session ? { session, nowMs } : signInRedirect(env, path, path === '/support' ? '?handoff=' + mintKey() : '');
}

async function usableVerifiedEmails(env, accountId) {
  const rows = await listAccountEmails(env.DB, accountId);
  const emails = [];
  let decryptSkipped = false;
  for (const row of rows) {
    if (row.verified_at == null) continue;
    try { emails.push({ address: await decryptEmail(row.address_encrypted, env), isPrimary: row.is_primary === 1 }); } catch { decryptSkipped = true; }
  }
  return { emails, decryptSkipped };
}

function freshForms() {
  return {
    reply: { operationKey: mintKey(), attachmentOperationKey: mintKey() },
    resolution: { operationKey: mintKey(), solvedOperationKey: mintKey() },
    close: { operationKey: mintKey() },
  };
}

function createSection(message = '') {
  return { state: 'ready', message, operationKey: mintKey(), attachmentOperationKey: mintKey() };
}

async function renderCreateState(env, guard, { values = {}, keys = null, restartKeys = null, message = '', outcome = null, createConfirmation = null, attachmentRetry = null } = {}) {
  const create = { ...createSection(message), values, outcome, createConfirmation, attachmentRetry, restartKeys, returned: true };
  if (keys) Object.assign(create, keys);
  return supportHtml(renderSupportList({ menu: await loadMenuContext(env, guard.session.account_id, guard.nowMs), draftTag: await draftSession(guard.session, env), csrf: await csrfToken(env), nowMs: guard.nowMs, sections: {
    active: hiddenSection(), closed: hiddenSection(), create,
  }}));
}

function submittedKeys(form) {
  const operationKey = String(form.get('operation_key') || '');
  const attachmentOperationKey = String(form.get('attachment_operation_key') || '');
  return validOperationKey(operationKey) && validOperationKey(attachmentOperationKey) && operationKey !== attachmentOperationKey
    ? { operationKey, attachmentOperationKey } : null;
}

function createValues(form) {
  const about = parseAbout(form.getAll('about').length === 1 ? form.get('about') : undefined);
  return { product: String(form.get('product') || ''), subject: String(form.get('subject') || '').trim(), description: String(form.get('description') || '').trim(), ...(about.value ? { about: about.value } : {}) };
}

function validCreate(values) {
  return ['solstone', 'vit', 'general'].includes(values.product) && values.subject.length > 0 && values.description.length > 0;
}

function validOperationKey(value) { return OPERATION_KEY.test(value); }
function mintKey() { return randomBase64Url(32); }
function selectedFiles(form) { return form.getAll('file').filter((value) => value && typeof value === 'object' && typeof value.arrayBuffer === 'function' && value.size > 0); }
function readyActive(requests) { return { state: 'ready', requests, notices: [] }; }
function errorActive(error) { return { state: 'error', requests: [], notices: [], error, retryHref: '/support?section=active' }; }
function errorClosed(error, retryHref) { return { state: 'error', requests: [], nextCursor: null, error, retryHref }; }
function hiddenSection() { return { state: 'hidden' }; }
function errorOutcome(message) { return { kind: 'error', message }; }
function reviewOutcome(message) { return { ...errorOutcome(message), requiresReview: true }; }

function actionInProgressMessage(retryAfter) {
  const raw = String(retryAfter || '').trim();
  if (/^[1-9]\d*$/.test(raw)) {
    const key = Number(raw) === 1 ? 'account.portal.actioninprogresswait1second' : 'account.portal.actioninprogresswait';
    return t(key, { seconds: raw });
  }
  return t('account.portal.actioninprogressretry');
}

function outcomeFor(result, fallback = t('account.support.thisactioncouldnotbeconfirmedtry')) {
  const messages = {
    operationInProgress: actionInProgressMessage(result.retryAfter),
    idempotencyConflict: t('account.support.thisactiondoesnotmatchearlieraction'),
    invalidIdempotencyKey: t('account.support.thisactionkeyisnotvalidreview'),
    invalidState: t('account.support.thisrequestchangedbeforethisactioncould'),
    notFound: t('account.support.wecouldnotfindthatrequest'),
    operationErased: t('account.support.thisearlieractioncannolongerbe'),
    operationRetired: t('account.support.thisearlieractionispermanentlysuppressedreview'),
    ambiguous: fallback,
  };
  const outcome = errorOutcome(messages[result.classification] || fallback);
  if (!preserveKey(result) && result.classification !== 'invalidState') outcome.requiresReview = true;
  return outcome;
}

function attachmentRetryMessage(result) {
  return result.classification === 'idempotencyConflict'
    ? t('account.support.thosefilesdonotmatchearlierbatch')
    : t('account.support.fileswerenotconfirmedreselectsamefiles');
}

function preserveKey(result) {
  return result.classification === 'ambiguous' || result.classification === 'operationInProgress';
}

function privacyMutationPending(result) {
  return [
    'ambiguous',
    'operationInProgress',
    'closeInProgress',
    'operationErased',
    'operationRetired',
    'notFound',
  ].includes(result.classification);
}

function preservePrivacyKey(result) {
  return [
    'ambiguous',
    'operationInProgress',
    'closeInProgress',
  ].includes(result.classification);
}

function hasRemovalConfirmation(form) {
  return form.get('confirmation') === 'remove_details' && form.get('confirmation_control') === 'checkbox';
}

async function checkedForm(req, env) {
  const form = await readForm(req);
  if (!form) return null;
  return timingSafeEqual(String(form.get('csrf') || ''), await csrfToken(env)) ? form : false;
}
async function csrfToken(env) { return hashKey('csrf', 'account', env); }
async function readForm(req) { try { return await req.formData(); } catch { return null; } }
function supportIdFromPath(path) { const parts = typeof path === 'string' ? path.split('/') : []; return parts.length === 3 && parts[1] === 'support' && SUPPORT_ID_REGEX.test(parts[2]) ? parts[2] : null; }
function supportHtml(body, init = {}) { return html(body, { ...init, headers: { ...NO_STORE, 'X-Robots-Tag': 'noindex', ...(init.headers || {}) } }); }
function supportNotFoundResponse() { return supportHtml(renderSupportNotFound(), { status: 404 }); }
function noStore(response) { response.headers.set('Cache-Control', 'no-store'); return response; }

// Keep the owner's explanation and any appeal entirely in normal support.
export async function submitPdsReview(env, ownerId, { label, attempt }, explanation) {
  const { emails } = await usableVerifiedEmails(env, ownerId);
  if (!emails.length) return null;
  const result = await runMutation(env, {
    ownerId, mutation: 'ticket.create', path: '/api/services/tickets',
    idempotencyKey: await hashKey('pds_ticket', attempt, env),
    verifiedEmail: (emails.find(row => row.isPrimary) || emails[0]).address,
    json: { product: 'solstone', subject: '@' + label + '.solstone.me',
      description: explanation + '\n\n' + attempt },
  });
  return result.classification === 'success' ? String(result.data.id) : null;
}
