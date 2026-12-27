import {
  getEntitlement,
  getActiveDeletionForAccount,
  getScoutApplicationStatusByAccount,
  isSubscriptionEndedToday,
  isSubscriptionWithdrawn,
  listSplBindings,
  upsertEntitlement,
} from './db.js';

export const SPL_HOSTED_SERVICE = 'spl_hosted';
export const COMP_ENTITLED_THROUGH = 4102444800;

export function splSalesRetired(env) {
  return env?.SPL_SALES_RETIRED === 'true';
}

export function entitledUntilFor(entitlementRow, nowSeconds, env) {
  const grace = Number(env.RELAY_GRACE_DAYS || 14) * 86400;
  if (!entitlementRow) return 0;
  if (splSalesRetired(env)) {
    if (entitlementRow.legacy_free_preserved === 1) return COMP_ENTITLED_THROUGH;
    if (
      entitlementRow.status === 'active'
      && entitlementRow.source === 'stripe'
      && Boolean(entitlementRow.cancel_at_period_end)
    ) {
      return COMP_ENTITLED_THROUGH;
    }
  }
  if (entitlementRow.status === 'active') {
    if (entitlementRow.source === 'comp') return COMP_ENTITLED_THROUGH;
    return entitlementRow.current_period_end || nowSeconds + grace;
  }
  if (entitlementRow.status === 'past_due') return nowSeconds + grace;
  if (entitlementRow.status === 'canceled' || entitlementRow.status === 'lapsed') return 0;
  return 0;
}

export function paidSignalFromRow(row) {
  if (row && row.source !== 'comp' && (row.status === 'active' || row.status === 'past_due')) {
    return {
      status: row.status,
      currentPeriodEnd: row.current_period_end,
      source: row.source,
      sourceRef: row.source_ref,
      cancelAtPeriodEnd: Boolean(row.cancel_at_period_end),
    };
  }
  return null;
}

export async function reconcileSplEntitlement(env, accountId, nowMs, ctx, opts = {}) {
  if (await getActiveDeletionForAccount(env.DB, accountId)) {
    await syncAccountEntitlementToRelay(env, accountId);
    return;
  }
  const row = await getEntitlement(env.DB, { accountId, service: SPL_HOSTED_SERVICE });
  const deletedRef = typeof opts.deletedSubscriptionRef === 'string' && opts.deletedSubscriptionRef
    ? opts.deletedSubscriptionRef
    : null;
  // Ignore stale cancellation/deletion webhooks for an older subscription when the account
  // already holds a different subscription reference.
  if (deletedRef && row?.source_ref && row.source_ref !== deletedRef) {
    return;
  }

  const guard = opts.guard ?? (opts.deletedSubscriptionRef ? { prior: row } : undefined);
  const paid = opts.paid !== undefined ? opts.paid : paidSignalFromRow(row);
  const retired = splSalesRetired(env);

  if (!retired) {
    if (paid) {
      await upsertEntitlement(env.DB, {
        guard,
        accountId,
        service: SPL_HOSTED_SERVICE,
        status: paid.status,
        currentPeriodEnd: paid.currentPeriodEnd ?? null,
        source: paid.source,
        sourceRef: paid.sourceRef ?? null,
        cancelAtPeriodEnd: paid.cancelAtPeriodEnd ?? null,
        nowMs,
      });
    } else {
      const application = await getScoutApplicationStatusByAccount(env.DB, { accountId });
      if (application?.status === 'approved') {
        await upsertEntitlement(env.DB, {
          guard,
          accountId,
          service: SPL_HOSTED_SERVICE,
          status: 'active',
          currentPeriodEnd: null,
          source: 'comp',
          sourceRef: null,
          cancelAtPeriodEnd: false,
          nowMs,
        });
      } else {
        await upsertEntitlement(env.DB, {
          guard,
          accountId,
          service: SPL_HOSTED_SERVICE,
          status: 'lapsed',
          currentPeriodEnd: null,
          source: row?.source ?? 'comp',
          sourceRef: null,
          cancelAtPeriodEnd: false,
          nowMs,
        });
      }
    }
  } else {
    const nowSeconds = Math.floor(nowMs / 1000);
    const grace = Number(env.RELAY_GRACE_DAYS || 14) * 86400;
    const subRef = paid?.sourceRef ?? deletedRef ?? (row?.source === 'stripe' ? row.source_ref : null);
    const explicitlyEnded = Boolean(
      subRef && (
        await isSubscriptionWithdrawn(env.DB, subRef)
        || await isSubscriptionEndedToday(env.DB, subRef)
      )
    );

    if (paid && !explicitlyEnded) {
      const stampPreserved = paid.status === 'active' && Boolean(paid.cancelAtPeriodEnd) ? true : null;
      await upsertEntitlement(env.DB, {
        guard,
        accountId,
        service: SPL_HOSTED_SERVICE,
        status: paid.status,
        currentPeriodEnd: paid.currentPeriodEnd ?? null,
        source: paid.source,
        sourceRef: paid.sourceRef ?? null,
        cancelAtPeriodEnd: paid.cancelAtPeriodEnd ?? null,
        legacyFreePreserved: stampPreserved,
        nowMs,
      });
    } else if (explicitlyEnded) {
      await upsertEntitlement(env.DB, {
        guard,
        accountId,
        service: SPL_HOSTED_SERVICE,
        status: 'lapsed',
        currentPeriodEnd: null,
        source: row?.source ?? 'stripe',
        sourceRef: null,
        cancelAtPeriodEnd: false,
        legacyFreePreserved: false,
        nowMs,
      });
    } else if (row?.legacy_free_preserved === 1) {
      await upsertEntitlement(env.DB, {
        guard,
        accountId,
        service: SPL_HOSTED_SERVICE,
        status: 'lapsed',
        currentPeriodEnd: null,
        source: row.source,
        sourceRef: null,
        cancelAtPeriodEnd: false,
        legacyFreePreserved: true,
        nowMs,
      });
    } else if (
      row
      && row.source === 'stripe'
      && (row.status === 'active' || row.status === 'past_due')
      && (!deletedRef || row.source_ref === deletedRef)
      && (row.current_period_end == null || nowSeconds <= row.current_period_end + grace)
    ) {
      await upsertEntitlement(env.DB, {
        guard,
        accountId,
        service: SPL_HOSTED_SERVICE,
        status: 'lapsed',
        currentPeriodEnd: null,
        source: 'stripe',
        sourceRef: null,
        cancelAtPeriodEnd: false,
        legacyFreePreserved: true,
        nowMs,
      });
    } else if (row && row.source === 'comp' && row.status === 'active') {
      const application = await getScoutApplicationStatusByAccount(env.DB, { accountId });
      if (application?.status === 'approved') {
        await upsertEntitlement(env.DB, {
          guard,
          accountId,
          service: SPL_HOSTED_SERVICE,
          status: 'active',
          currentPeriodEnd: null,
          source: 'comp',
          sourceRef: null,
          cancelAtPeriodEnd: false,
          nowMs,
        });
      } else {
        await upsertEntitlement(env.DB, {
          guard,
          accountId,
          service: SPL_HOSTED_SERVICE,
          status: 'lapsed',
          currentPeriodEnd: null,
          source: 'comp',
          sourceRef: null,
          cancelAtPeriodEnd: false,
          legacyFreePreserved: true,
          nowMs,
        });
      }
    } else if (row) {
      await upsertEntitlement(env.DB, {
        guard,
        accountId,
        service: SPL_HOSTED_SERVICE,
        status: 'lapsed',
        currentPeriodEnd: null,
        source: row.source,
        sourceRef: null,
        cancelAtPeriodEnd: false,
        legacyFreePreserved: false,
        nowMs,
      });
    }
    // When SPL_SALES_RETIRED is active and row is null, do not insert a lapsed/comp
    // placeholder row; still sync 0 to any stale binding below.
  }

  const sync = syncAccountEntitlementToRelay(env, accountId);
  if (typeof ctx?.waitUntil === 'function') {
    ctx.waitUntil(sync);
  } else {
    await sync;
  }
}

export async function pushEntitlementGrant(env, { instanceId, entitledUntil }) {
  let status = 'error';
  try {
    const target = `${env.RELAY_GRANT_URL}/admin/entitlement`;
    const init = {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${env.RELAY_GRANT_SECRET}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ instance_id: instanceId, entitled_until: entitledUntil }),
    };
    // Prefer the worker-to-worker service binding (env.RELAY) so the entitlement
    // grant push travels in-process instead of over the public internet. The
    // relay still validates the same Bearer GRANT_SECRET, so its bearer-gated
    // /admin/entitlement endpoint stays unchanged for self-hosters and the
    // operator CLI. Fall back to a public fetch when the binding is absent
    // (local dev / tests / any deploy without RELAY bound).
    const response = env.RELAY ? await env.RELAY.fetch(target, init) : await fetch(target, init);
    status = response.status;
    if (response.status !== 200) {
      console.error('relay_grant_push_failed', status);
      return false;
    }
    const body = await response.json();
    if (body?.ok === true) return true;
    console.error('relay_grant_push_failed', status);
    return false;
  } catch {
    console.error('relay_grant_push_failed', status);
    return false;
  }
}

// Pushes every binding's grant; true only when the relay accepted them all. While a deletion
// is active the grant is 0, which also closes what the relay already has open.
export async function syncAccountEntitlementToRelay(env, accountId) {
  const nowSeconds = Math.floor(Date.now() / 1000);
  const [entitlement, deletion] = await Promise.all([
    getEntitlement(env.DB, { accountId, service: SPL_HOSTED_SERVICE }),
    getActiveDeletionForAccount(env.DB, accountId),
  ]);
  const bindings = await listSplBindings(env.DB, accountId);
  const entitledUntil = deletion ? 0 : entitledUntilFor(entitlement, nowSeconds, env);
  let accepted = true;
  for (const binding of bindings) {
    if (!await pushEntitlementGrant(env, { instanceId: binding.instance_id, entitledUntil })) accepted = false;
  }
  return accepted;
}
