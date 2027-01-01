-- Staging slot for two-step crash-safe hosted backup pass rotation.
--
-- pending_token_hash holds the peppered SHA-256 hash of a newly issued
-- replacement broker_token until the journal uses it once, at which point it
-- atomically replaces token_hash and pending_token_hash returns to NULL.
-- Partial + UNIQUE matches idx_spb_bindings_token_hash: idle rows (NULL) stay
-- exempt and pending lookups use the index directly.

ALTER TABLE spb_bindings ADD COLUMN pending_token_hash TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS idx_spb_bindings_pending_token_hash
  ON spb_bindings(pending_token_hash)
  WHERE pending_token_hash IS NOT NULL;
