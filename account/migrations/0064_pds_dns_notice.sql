-- One zone-wide obligation. No account or identity survives in this row.
CREATE TABLE IF NOT EXISTS pds_dns_notice (
  pending INTEGER PRIMARY KEY CHECK (pending=1)
);
