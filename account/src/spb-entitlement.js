import {
  clearSpbBindingLapsed,
  getActiveDeletionForAccount,
  getEntitlement,
  getScoutApplicationStatusByAccount,
  markSpbBindingLapsed,
  upsertEntitlement,
} from './db.js';
import { paidSignalFromRow, reconcileSplEntitlement } from './relay-grant.js';
import { reconcileSmeEntitlement } from './sme-entitlement.js';
import { reconcileSppEntitlement } from './spp-entitlement.js';

export const SPB_HOSTED_SERVICE = 'spb_hosted';
// The text someone agrees to when they buy it without signing in. Raise it when that page's text changes.
export const SPB_CONSENT_DISCLOSURE_VERSION = 'spb-consent-v1';

export function isSpbEntitledToServe(row, nowSeconds, env) {
  const grace = Number(env.RELAY_GRACE_DAYS || 14) * 86400;
  if (!row) return false;
  if (row.status === 'active') return true;
  if (row.status === 'past_due') return nowSeconds <= (row.current_period_end ?? 0) + grace;
  return false;
}

export async function reconcileSpbEntitlement(env, accountId, nowMs, ctx, opts = {}) {
  // ctx is intentionally unused: SPB keeps caller symmetry but has no relay/background work.
  if (await getActiveDeletionForAccount(env.DB, accountId)) return;
  const row = await getEntitlement(env.DB, { accountId, service: SPB_HOSTED_SERVICE });
  // An older subscription's end says nothing about the one on record.
  if (opts.deletedSubscriptionRef && row?.source_ref && row.source_ref !== opts.deletedSubscriptionRef) return;
  const guard = opts.guard ?? (opts.deletedSubscriptionRef ? { prior: row } : undefined);
  const paid = opts.paid !== undefined ? opts.paid : paidSignalFromRow(row);

  if (paid) {
    await upsertEntitlement(env.DB, {
      guard,
      accountId,
      service: SPB_HOSTED_SERVICE,
      status: paid.status,
      currentPeriodEnd: paid.currentPeriodEnd ?? null,
      source: paid.source,
      sourceRef: paid.sourceRef ?? null,
      cancelAtPeriodEnd: paid.cancelAtPeriodEnd ?? null,
      nowMs,
    });
    await clearSpbBindingLapsed(env.DB, { accountId });
  } else {
    const application = await getScoutApplicationStatusByAccount(env.DB, { accountId });
    if (application?.status === 'approved') {
      await upsertEntitlement(env.DB, {
        guard,
        accountId,
        service: SPB_HOSTED_SERVICE,
        status: 'active',
        currentPeriodEnd: null,
        source: 'comp',
        sourceRef: null,
        cancelAtPeriodEnd: false,
        nowMs,
      });
      await clearSpbBindingLapsed(env.DB, { accountId });
    } else {
      await upsertEntitlement(env.DB, {
        guard,
        accountId,
        service: SPB_HOSTED_SERVICE,
        status: 'lapsed',
        currentPeriodEnd: null,
        source: row?.source ?? 'comp',
        sourceRef: null,
        cancelAtPeriodEnd: false,
        nowMs,
      });
      await markSpbBindingLapsed(env.DB, { accountId, nowMs });
    }
  }
}

export async function reconcileAllServices(env, accountId, nowMs, ctx) {
  await reconcileSplEntitlement(env, accountId, nowMs, ctx);
  await reconcileSpbEntitlement(env, accountId, nowMs, ctx);
  await reconcileSppEntitlement(env, accountId, nowMs, ctx);
  await reconcileSmeEntitlement(env, accountId, nowMs, ctx);
}
