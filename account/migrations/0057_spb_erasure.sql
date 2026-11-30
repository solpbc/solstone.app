ALTER TABLE spb_enrollments ADD COLUMN repository_generation TEXT;
ALTER TABLE spb_bindings ADD COLUMN recovery_verifier TEXT;
ALTER TABLE spb_bindings ADD COLUMN verifier_revision TEXT;
ALTER TABLE spb_bindings ADD COLUMN recovery_key_object TEXT;

CREATE TABLE IF NOT EXISTS spb_erase_challenges (
  id TEXT PRIMARY KEY NOT NULL,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  session_id_hash TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  binding_created_at INTEGER NOT NULL,
  repository_generation TEXT,
  writer_hash TEXT,
  method TEXT NOT NULL CHECK (method IN ('passkey','recovery_key')),
  challenge TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_spb_erase_challenges_expiry ON spb_erase_challenges(expires_at);

CREATE TABLE IF NOT EXISTS spb_erasures (
  id TEXT PRIMARY KEY NOT NULL,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  instance_id TEXT NOT NULL,
  binding_created_at INTEGER NOT NULL,
  repository_generation TEXT,
  method TEXT NOT NULL CHECK (method IN ('passkey','recovery_key','lapse')),
  accepted_at INTEGER NOT NULL,
  safe_after INTEGER NOT NULL,
  objects_deleted INTEGER NOT NULL DEFAULT 0,
  multipart_aborted INTEGER NOT NULL DEFAULT 0,
  verified_at INTEGER,
  lease_id TEXT,
  lease_until INTEGER
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_spb_one_pending_erase ON spb_erasures(account_id, instance_id) WHERE verified_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_spb_due_erase ON spb_erasures(safe_after) WHERE verified_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_spb_writer_last_seen ON spb_mint_audit(account_id, instance_id, ts DESC)
  WHERE outcome='minted' AND scope IN ('backup','operated','maintenance');
