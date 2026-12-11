-- Public assignments leave only a non-reassignable name after closure.
CREATE TABLE IF NOT EXISTS pds_handle_ledger (
  label TEXT PRIMARY KEY NOT NULL CHECK (length(label) BETWEEN 1 AND 63 AND label NOT GLOB '*[^a-z0-9-]*'),
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS pds_handles (
  label TEXT PRIMARY KEY NOT NULL,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  instance_id TEXT NOT NULL,
  attempt TEXT NOT NULL UNIQUE,
  policy_version TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('pending', 'publishing', 'active')),
  expires_at INTEGER,
  did TEXT,
  CHECK ((state = 'pending' AND expires_at IS NOT NULL AND did IS NULL)
      OR (state != 'pending' AND expires_at IS NULL AND did IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_pds_stage ON pds_handles(account_id, instance_id, state = 'active');

-- Also protects random draws by an older worker during rollback.
CREATE TRIGGER IF NOT EXISTS protect_pds_names BEFORE INSERT ON mcp_bridge_hostname_ledger
WHEN EXISTS (SELECT 1 FROM pds_handle_ledger WHERE label = NEW.label)
  OR EXISTS (SELECT 1 FROM pds_handles WHERE label = NEW.label)
BEGIN
  SELECT RAISE(ABORT, 'zone label reserved');
END;
