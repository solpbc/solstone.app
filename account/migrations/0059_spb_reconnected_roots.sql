-- An owner who proves their restored journal may reconnect its existing
-- ciphertext to a new sign-in. Later repository generations use fresh roots.
CREATE TABLE spb_reconnected_roots (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  instance_id TEXT NOT NULL,
  generation TEXT NOT NULL,
  prefix TEXT NOT NULL,
  original_started_at INTEGER,
  PRIMARY KEY (account_id,instance_id,generation)
);
ALTER TABLE spb_closure_backups ADD COLUMN original_started_at INTEGER;
