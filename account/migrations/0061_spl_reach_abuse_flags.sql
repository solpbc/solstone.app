-- Short-lived, operator-written abuse flags for accountless free private network
-- credential issuance. Keyed strictly by a peppered hash of the home instance id,
-- never linked to any sign-in account. The 161-hour (579,600,000 ms) ceiling leaves
-- room for the 6-hour retention sweep plus trigger jitter so active storage never
-- exceeds 7 days wall-clock.
CREATE TABLE IF NOT EXISTS spl_reach_abuse_flags (
  instance_id_hash TEXT PRIMARY KEY,
  action TEXT NOT NULL CHECK (action IN ('refuse', 'override')),
  allow_conns INTEGER CHECK (allow_conns IS NULL OR (allow_conns >= 1 AND allow_conns <= 64)),
  allow_bytes INTEGER CHECK (allow_bytes IS NULL OR (allow_bytes >= 1 AND allow_bytes <= 10000000000000)),
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  CHECK (expires_at > created_at AND expires_at <= created_at + 579600000),
  CHECK (
    (action = 'refuse' AND allow_conns IS NULL AND allow_bytes IS NULL)
    OR (action = 'override' AND (allow_conns IS NOT NULL OR allow_bytes IS NOT NULL))
  )
);

CREATE INDEX IF NOT EXISTS idx_spl_reach_abuse_flags_expires_at
  ON spl_reach_abuse_flags(expires_at);
