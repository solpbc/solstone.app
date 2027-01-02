// An owner who has lost every passkey can have them removed by email, after a wait.
//
// They ask with an emailed code. Every verified email is told then, and again the day before, and
// seven days after the ask every passkey on the sign-in comes off. Using or adding a passkey at any
// point before that stops it, and every verified email is told that too. An emailed code never
// removes a passkey on the spot.
//
// Two rules carry the safety of this:
//   1. The stop is read from the passkey rows, not written. A request is open only while no passkey
//      on the sign-in was used or added since it was asked for. Removed passkeys count, so using one
//      and then removing it does not reopen the request.
//   2. An address counts as told only if the time it was given is the time now saved. Moving the
//      time therefore makes everybody untold again, in one write.
// Every write names the request and the removal time it read, so a slow run can touch neither a newer
// request nor a newer date.
import { accountLocale, isPackagedLocale, withRequestLocale } from '../../i18n/account.mjs';

import { decryptEmail, hashKey, hashWithPepper } from './crypto.js';
import {
  accountIsOpen,
  bumpRateBucket,
  CREDENTIAL_CHANGE_PURPOSE,
  getActiveDeletionForAccount,
  hasAnyActivePasskey,
  listAccountEmails,
  requireFreshProof,
} from './db.js';
import { sendPasskeyRemovalNotice } from './email.js';
import { ownerDataInventory, rateBucketFamily } from './owner-data-inventory.js';

const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
const PASSKEY_REMOVAL_WAIT_MS = 7 * DAY_MS;
// An hour more than the day's warning, so an ordinary 15-minute run never has to move the date.
const NOTICE_LEAD_MS = 25 * HOUR_MS;
const NOTICE_MIN_MS = DAY_MS;
const ASKS_PER_DAY = 3;

// b is the passkey_removals row in every query below.
const stopped = `EXISTS (SELECT 1 FROM passkey_credentials k WHERE k.account_id=b.account_id
  AND (k.created_at >= b.requested_at OR k.last_used_at >= b.requested_at))`;
const hasPasskey = `EXISTS (SELECT 1 FROM passkey_credentials k WHERE k.account_id=b.account_id
  AND k.revoked_at IS NULL)`;
const sameRequest = 'b.account_id=?1 AND b.requested_at=?2 AND b.removes_at=?3';
const live = `${sameRequest} AND NOT ${stopped} AND ${accountIsOpen}`;

export function passkeyRemovalOn(env) {
  return env.PASSKEY_REMOVAL === 'on';
}

function readRow(env, accountId) {
  return env.DB.prepare(`SELECT b.*, ${stopped} AS stopped FROM passkey_removals b WHERE b.account_id=?`)
    .bind(accountId).first();
}

function view(row) {
  if (!row) return { state: 'none' };
  if (row.stopped) return { state: 'stopped', removesAt: row.removes_at };
  return {
    state: 'open',
    requestedAt: row.requested_at,
    removesAt: row.removes_at,
    heldUp: moved(row),
  };
}

function moved(row) {
  return row.removes_at > row.requested_at + PASSKEY_REMOVAL_WAIT_MS;
}

// What the pages show, or null while the feature is off: none, open (with when it was asked for, its
// removal time, and whether that has moved) or stopped (with the time it would have removed at).
// canAsk says whether the sign-in has a passkey to remove and no open request.
export async function getPasskeyRemoval(env, accountId) {
  if (!passkeyRemovalOn(env)) return null;
  const [row, hasKey] = await Promise.all([readRow(env, accountId), hasAnyActivePasskey(env.DB, accountId)]);
  const held = view(row);
  return { ...held, canAsk: hasKey && held.state !== 'open' };
}

// The download and the transparency page carry a request whenever one is held. While the feature is
// off and none is held, they do not mention it.
export async function ownerRecordInventory(env, accountId) {
  const inventory = ownerDataInventory();
  if (passkeyRemovalOn(env) || await readRow(env, accountId)) return inventory;
  return inventory.filter(({ name }) => name !== 'passkey_removals');
}

const emailPaused = (env) => env.EMAIL_PATH_DISABLED === 'true';
const coded = (code) => Object.assign(new Error(code), { code });

async function verifiedEmails(env, accountId) {
  return (await listAccountEmails(env.DB, accountId)).filter((row) => row.verified_at != null);
}

// Resolves true once the email service has taken the message, and false when it refuses the address.
// Anything else throws. A refused address is passed over, but a notice that reached nobody at all
// does not count as given.
async function tell(env, { email, notice, sendNotice }) {
  if (emailPaused(env)) throw coded('email_path_disabled');
  const address = await decryptEmail(email.address_encrypted, env);
  try {
    await sendNotice({ env, address, ...notice });
    return true;
  } catch (error) {
    if (error?.code === 'E_RECIPIENT_SUPPRESSED') return false;
    throw error;
  }
}

async function log(env, accountId, step, error = null) {
  const line = JSON.stringify({
    event: 'passkey_removal',
    step,
    account_ref: await hashWithPepper(`hub:account:${accountId}`, env),
    ...(error ? { error_type: error.code || error.name || 'Error' } : {}),
  });
  if (error) console.error(line);
  else console.warn(line);
}

// reason is one of: off, closing, no_passkey, already_open, needs_code, too_many_asks,
// notice_failed, not_saved, passkey_used, started.
export async function askForPasskeyRemoval(env, { accountId, sessionIdHash }, {
  sendNotice = sendPasskeyRemovalNotice,
} = {}) {
  if (!passkeyRemovalOn(env)) return { reason: 'off' };
  // Before any notice goes out, so a passkey used while they are being sent still stops it.
  const requestedAt = Date.now();
  if (await getActiveDeletionForAccount(env.DB, accountId)) return { reason: 'closing' };
  if (!await hasAnyActivePasskey(env.DB, accountId)) return { reason: 'no_passkey' };
  if (view(await readRow(env, accountId)).state === 'open') return { reason: 'already_open' };
  const fresh = await requireFreshProof(env.DB, {
    accountId, sessionIdHash, purpose: CREDENTIAL_CHANGE_PURPOSE,
  });
  if (!fresh.otpVerified) return { reason: 'needs_code' };

  const noticeFailed = async (error) => {
    await log(env, accountId, 'first_notice_failed', error);
    return { reason: 'notice_failed' };
  };
  // Before the count, so that asking while email is paused doesn't use up the day's asks.
  if (emailPaused(env)) return noticeFailed(coded('email_path_disabled'));
  const askKey = await hashKey(rateBucketFamily('passkey_removal_account').scope, accountId, env);
  if (await bumpRateBucket(env.DB, askKey, DAY_MS, requestedAt) > ASKS_PER_DAY) {
    return { reason: 'too_many_asks' };
  }

  const removesAt = requestedAt + PASSKEY_REMOVAL_WAIT_MS;
  let told = 0;
  try {
    for (const email of await verifiedEmails(env, accountId)) {
      const notice = { kind: 'asked', requestedAt, removesAt, moved: false };
      if (await tell(env, { email, notice, sendNotice })) told += 1;
    }
  } catch (error) {
    return noticeFailed(error);
  }
  if (!told) return noticeFailed(coded('nobody_told'));

  try {
    // Replaces a stopped request whole, and leaves an open one alone.
    const written = await env.DB.prepare(`INSERT INTO passkey_removals
      (account_id, requested_at, removes_at, told, told_all_for, locale)
      SELECT b.account_id, b.requested_at, ?3, '{}', NULL, ?4
      FROM (SELECT ?1 AS account_id, ?2 AS requested_at) b
      WHERE NOT ${stopped} AND ${accountIsOpen}
      ON CONFLICT(account_id) DO UPDATE SET requested_at=excluded.requested_at,
        removes_at=excluded.removes_at, told=excluded.told, told_all_for=excluded.told_all_for,
        locale=excluded.locale
      WHERE EXISTS (SELECT 1 FROM passkey_credentials k WHERE k.account_id=passkey_removals.account_id
        AND (k.created_at >= passkey_removals.requested_at OR k.last_used_at >= passkey_removals.requested_at))`)
      .bind(accountId, requestedAt, removesAt, accountLocale()).run();
    if (written.meta.changes === 1) {
      await log(env, accountId, 'asked');
      return { reason: 'started' };
    }
    if (view(await readRow(env, accountId)).state === 'open') return { reason: 'already_open' };
    return { reason: await getActiveDeletionForAccount(env.DB, accountId) ? 'closing' : 'passkey_used' };
  } catch (error) {
    await log(env, accountId, 'save_failed', error);
    return { reason: 'not_saved' };
  }
}

// Runs every 15 minutes. Clearing away finished business does not depend on the switch. The one
// thing kept is a stop that everybody is still to be emailed about.
export async function runPasskeyRemovals(env, { sendNotice = sendPasskeyRemovalNotice } = {}) {
  const on = passkeyRemovalOn(env);
  await env.DB.prepare(`DELETE FROM passkey_removals AS b WHERE (${stopped} OR NOT ${hasPasskey})
    AND NOT (?1 AND ${stopped} AND ${accountIsOpen})`).bind(on ? 1 : 0).run();
  if (!on) return;
  const { results } = await env.DB.prepare(`SELECT b.*, ${stopped} AS stopped FROM passkey_removals b
    WHERE (${stopped} OR b.removes_at <= ?) AND ${accountIsOpen} ORDER BY b.removes_at, b.account_id`)
    .bind(Date.now() + NOTICE_LEAD_MS).all();
  for (const row of results || []) {
    try {
      await (row.stopped ? tellOfStop : advance)(env, row, sendNotice);
    } catch (error) {
      await log(env, row.account_id, 'failed', error);
    }
  }
}

// Emails everybody once that a passkey stopped it, then drops the request. Here told holds 'stop'
// for each address that has been told, and under 'stop' when a run first found it stopped. Email ids
// are random, so that name cannot be one of them. An address that fails is tried again for a day.
async function tellOfStop(env, row, sendNotice) {
  const told = JSON.parse(row.told);
  const note = (key, value) => env.DB.prepare(`UPDATE passkey_removals AS b
    SET told=json_patch(b.told, json_object(?4, ?5)) WHERE ${sameRequest}`)
    .bind(row.account_id, row.requested_at, row.removes_at, key, value).run();
  if (!told.stop) await note('stop', Date.now());
  let waiting = false;
  for (const email of await verifiedEmails(env, row.account_id)) {
    if (told[email.id] === 'stop') continue;
    // The owner may have asked again, and everybody has then been told of the new date.
    if (!await env.DB.prepare(`SELECT 1 FROM passkey_removals b WHERE ${sameRequest}`)
      .bind(row.account_id, row.requested_at, row.removes_at).first()) return;
    try {
      await inLanguageOf(row, () => tell(env, { email, notice: { kind: 'stopped' }, sendNotice }));
      await note(email.id, 'stop');
    } catch (error) {
      waiting = true;
      await log(env, row.account_id, 'failed', error);
    }
  }
  if (waiting && Date.now() - (told.stop ?? Date.now()) < DAY_MS) return;
  await env.DB.prepare(`DELETE FROM passkey_removals AS b WHERE ${sameRequest}`)
    .bind(row.account_id, row.requested_at, row.removes_at).run();
}

function inLanguageOf(row, send) {
  return withRequestLocale({ locale: isPackagedLocale(row.locale) ? row.locale : undefined }, send);
}

async function advance(env, row, sendNotice) {
  const now = Date.now();
  const toldAll = row.told_all_for === row.removes_at;
  const tooCloseToTell = !toldAll && row.removes_at - now < NOTICE_MIN_MS;
  const longOverdue = toldAll && now - row.removes_at > DAY_MS;
  if (tooCloseToTell || longOverdue) {
    const removesAt = Math.max(row.removes_at + DAY_MS, now + NOTICE_LEAD_MS);
    if (!await write(env, row, 'removes_at=?4', [removesAt])) return;
    // A date a day further on is told the day before it, on a later run.
    if (now < removesAt - NOTICE_LEAD_MS) return;
    await sendSecondNotice(env, { ...row, removes_at: removesAt }, sendNotice);
  } else if (!toldAll) {
    await sendSecondNotice(env, row, sendNotice);
  } else if (now >= row.removes_at) {
    await removePasskeys(env, row);
  }
}

// Writes only while this is still the same open request, at the same time. False if it is not.
async function write(env, row, set, values = [], extra = '') {
  const result = await env.DB.prepare(`UPDATE passkey_removals AS b SET ${set} WHERE ${live} ${extra}`)
    .bind(row.account_id, row.requested_at, row.removes_at, ...values).run();
  return result.meta.changes === 1;
}

function stillLive(env, row) {
  return env.DB.prepare(`SELECT 1 FROM passkey_removals b WHERE ${live}`)
    .bind(row.account_id, row.requested_at, row.removes_at).first();
}

async function sendSecondNotice(env, row, sendNotice) {
  const told = JSON.parse(row.told);
  // Whoever was told longest ago, or never, goes first, and the run stops at the first failure. An
  // address that keeps failing then does not get the others mailed over and over.
  const emails = (await verifiedEmails(env, row.account_id))
    .sort((left, right) => (told[left.id] ?? 0) - (told[right.id] ?? 0));
  const notice = {
    kind: 'day_before',
    requestedAt: row.requested_at,
    removesAt: row.removes_at,
    moved: moved(row),
  };
  const skipped = [];
  let reached = 0;
  for (const email of emails) {
    if (told[email.id] === row.removes_at) {
      reached += 1;
      continue;
    }
    // Read for each send. Too close now: the next run moves the date and tells everybody that one.
    if (row.removes_at - Date.now() < NOTICE_MIN_MS) return;
    if (!await stillLive(env, row)) return;
    if (!await inLanguageOf(row, () => tell(env, { email, notice, sendNotice }))) {
      skipped.push(email.id);
      continue;
    }
    if (!await write(env, row, 'told=json_patch(b.told, json_object(?4, ?5))', [email.id, row.removes_at])) return;
    reached += 1;
  }
  if (!reached) throw coded('nobody_told');
  // Checked against the addresses verified at this moment, not the list this run started with.
  await write(env, row, 'told_all_for=b.removes_at', [JSON.stringify(skipped)], `AND NOT EXISTS (
    SELECT 1 FROM account_emails e WHERE e.account_id=b.account_id AND e.verified_at IS NOT NULL
      AND e.id NOT IN (SELECT value FROM json_each(?4))
      AND NOT EXISTS (SELECT 1 FROM json_each(b.told) t WHERE t.key=e.id AND t.value=b.removes_at))`);
}

// Every condition is checked again inside the batch that removes, so a passkey used a moment
// before wins.
async function removePasskeys(env, row) {
  const due = `${live} AND b.told_all_for=b.removes_at AND b.removes_at<=?4`;
  const values = [row.account_id, row.requested_at, row.removes_at, Date.now()];
  const [removed] = await env.DB.batch([
    env.DB.prepare(`UPDATE passkey_credentials SET revoked_at=?4 WHERE account_id=?1
      AND revoked_at IS NULL AND EXISTS (SELECT 1 FROM passkey_removals b WHERE ${due})`).bind(...values),
    env.DB.prepare(`DELETE FROM passkey_removals AS b WHERE ${due}`).bind(...values),
  ]);
  if (removed.meta.changes) await log(env, row.account_id, 'removed');
}
