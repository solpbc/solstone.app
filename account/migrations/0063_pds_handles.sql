-- Public assignments leave only a non-reassignable name after closure.
CREATE TABLE IF NOT EXISTS pds_handle_ledger (
  label TEXT PRIMARY KEY NOT NULL CHECK (length(label) BETWEEN 1 AND 63 AND label NOT GLOB '*[^a-z0-9-]*')
);
CREATE TABLE IF NOT EXISTS pds_handles (
  label TEXT PRIMARY KEY NOT NULL,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  instance_id TEXT NOT NULL,
  attempt TEXT NOT NULL UNIQUE,
  policy_version TEXT NOT NULL,
  skeleton TEXT NOT NULL,
  ticket TEXT UNIQUE,
  write_until INTEGER,
  write_pending INTEGER NOT NULL DEFAULT 0 CHECK (write_pending IN (0,1)),
  state TEXT NOT NULL CHECK (state IN ('submitting','review','approved','pending','publishing','active','parked','retiring')),
  expires_at INTEGER,
  did TEXT,
  CHECK ((state IN ('pending','submitting','review','approved') AND expires_at IS NOT NULL AND did IS NULL)
      OR (state IN ('publishing','active','parked','retiring') AND expires_at IS NULL AND did IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_pds_stage ON pds_handles(account_id) WHERE state NOT IN ('active','parked','retiring');
CREATE UNIQUE INDEX IF NOT EXISTS idx_pds_assigned ON pds_handles(did) WHERE state IN ('active','parked');
CREATE UNIQUE INDEX IF NOT EXISTS idx_pds_publication ON pds_handles(did) WHERE state = 'publishing';
CREATE INDEX IF NOT EXISTS idx_pds_skeleton ON pds_handles(skeleton);

-- Also protects random draws by an older worker during rollback.
CREATE TRIGGER IF NOT EXISTS protect_pds_names BEFORE INSERT ON mcp_bridge_hostname_ledger
WHEN EXISTS (SELECT 1 FROM pds_handle_ledger WHERE label = NEW.label)
  OR EXISTS (SELECT 1 FROM pds_handles WHERE label = NEW.label)
BEGIN
  SELECT RAISE(ABORT, 'zone label reserved');
END;
