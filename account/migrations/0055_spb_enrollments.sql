-- An enrollment survives routine token rotation and the lapse of a single backup.
-- A previous sweep proves an earlier enrollment existed, but does not date it.
CREATE TABLE IF NOT EXISTS spb_enrollments (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  instance_id TEXT NOT NULL,
  first_enrolled_at INTEGER,
  PRIMARY KEY (account_id, instance_id)
);

INSERT INTO spb_enrollments (account_id, instance_id, first_enrolled_at)
SELECT DISTINCT s.account_id, s.instance_id, NULL FROM spb_sweep_audit s
JOIN accounts a ON a.id = s.account_id WHERE s.instance_id IS NOT NULL
ON CONFLICT (account_id, instance_id) DO NOTHING;

INSERT INTO spb_enrollments (account_id, instance_id, first_enrolled_at)
SELECT account_id, instance_id, created_at FROM spb_bindings WHERE 1
ON CONFLICT (account_id, instance_id) DO NOTHING;
