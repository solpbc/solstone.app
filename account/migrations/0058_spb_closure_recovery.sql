-- The recovery record owns only one encrypted repository. It must outlive
-- the old account, whose keys, billing and other services close as usual.
CREATE TABLE spb_closure_backups (
  id TEXT PRIMARY KEY,
  operation_id TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  prefix TEXT NOT NULL UNIQUE,
  mailbox_hashes TEXT NOT NULL CHECK (json_valid(mailbox_hashes)),
  available_until INTEGER NOT NULL,
  retry_at INTEGER NOT NULL DEFAULT 0,
  lease_id TEXT
);
CREATE INDEX idx_spb_closure_due ON spb_closure_backups(available_until, retry_at);
ALTER TABLE account_deletions ADD COLUMN backup_disposition_at INTEGER;
