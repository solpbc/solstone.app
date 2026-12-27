export function paymentGraceSeconds(days) {
  return Number(days || 14) * 86400;
}

// Grace runs from the end of the paid period through the last second.
export function isEntitledToServe(row, nowSeconds, graceDays) {
  return row?.status === 'active' ||
    (row?.status === 'past_due' &&
      nowSeconds <= (row.current_period_end ?? 0) + paymentGraceSeconds(graceDays));
}

// Keep the same check inside each atomic backup operation. Both arguments
// are SQL placeholders for bound seconds, with entitlements aliased as t.
export function entitledToServeSql(grace, now) {
  return `(t.status = 'active' OR
    (t.status = 'past_due' AND COALESCE(t.current_period_end, 0) + ${grace} >= ${now}))`;
}
