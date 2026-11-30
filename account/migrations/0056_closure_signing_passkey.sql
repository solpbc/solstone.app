-- Used to determine if a hosted backup was independently authorized at closure.
ALTER TABLE account_deletion_proofs ADD COLUMN signing_credential_id TEXT;
ALTER TABLE account_deletions ADD COLUMN signing_passkey_created_at INTEGER;
