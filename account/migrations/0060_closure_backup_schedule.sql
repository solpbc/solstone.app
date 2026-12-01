-- Existing closures and confirmations still served by the old worker keep their original deadline.
ALTER TABLE account_deletions ADD COLUMN backup_schedule_version INTEGER;
