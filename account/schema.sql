-- account-portal D1 schema after 0023 — spp entitlement + schema core
-- Insert order on new-account creation (enforced by application code):
--   1. INSERT INTO accounts (primary_email_id = NULL)
--   2. INSERT INTO account_emails (account_id = accounts.id)
--   3. UPDATE accounts SET primary_email_id = account_emails.id
-- D1 does not honor SQLite DEFERRABLE FK clauses; FK clauses below are informational.

CREATE TABLE IF NOT EXISTS accounts (
  id TEXT PRIMARY KEY,
  primary_email_id TEXT,
  passkey_user_handle TEXT,
  created_at INTEGER NOT NULL,
  last_signin_at INTEGER,
  test_identity INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS account_emails (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  address_encrypted TEXT NOT NULL,
  address_lower_hash TEXT NOT NULL UNIQUE,
  is_primary INTEGER NOT NULL DEFAULT 1,
  verified_at INTEGER,
  created_at INTEGER NOT NULL,
  -- Column order mirrors production, where 0005 appended these after created_at.
  verification_code_hash TEXT,
  verification_expires_at INTEGER,
  verification_attempts INTEGER NOT NULL DEFAULT 0,
  FOREIGN KEY (account_id) REFERENCES accounts(id)
);

CREATE INDEX IF NOT EXISTS idx_account_emails_account_id
  ON account_emails(account_id);

CREATE TABLE IF NOT EXISTS sessions (
  id_hash TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  last_active_at INTEGER NOT NULL DEFAULT 0,
  revoked_at INTEGER,
  last_ip_encrypted TEXT,
  last_user_agent TEXT,
  operator_label TEXT,
  FOREIGN KEY (account_id) REFERENCES accounts(id)
);

CREATE INDEX IF NOT EXISTS idx_sessions_account_id
  ON sessions(account_id);

CREATE INDEX IF NOT EXISTS idx_sessions_account_active
  ON sessions(account_id)
  WHERE revoked_at IS NULL;

CREATE TABLE IF NOT EXISTS rate_buckets (
  key TEXT PRIMARY KEY,
  count INTEGER NOT NULL DEFAULT 0,
  window_start INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS otp_tokens (
  email_lower_hash TEXT PRIMARY KEY,
  code_hash TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  consumed INTEGER NOT NULL DEFAULT 0,
  started_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_otp_tokens_expires
  ON otp_tokens(expires_at);

CREATE UNIQUE INDEX IF NOT EXISTS idx_accounts_passkey_user_handle
  ON accounts(passkey_user_handle)
  WHERE passkey_user_handle IS NOT NULL;

CREATE TABLE IF NOT EXISTS passkey_credentials (
  credential_id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  public_key BLOB NOT NULL,
  counter INTEGER NOT NULL DEFAULT 0,
  aaguid TEXT,
  transports TEXT,
  backup_eligible INTEGER NOT NULL DEFAULT 0,
  backup_state INTEGER NOT NULL DEFAULT 0,
  device_type TEXT,
  friendly_name TEXT,
  created_at INTEGER NOT NULL,
  last_used_at INTEGER,
  revoked_at INTEGER
);

CREATE INDEX IF NOT EXISTS idx_passkey_credentials_account
  ON passkey_credentials(account_id)
  WHERE revoked_at IS NULL;

-- A lost-passkey request. told and told_all_for count only while they equal removes_at.
CREATE TABLE IF NOT EXISTS passkey_removals (
  account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
  requested_at INTEGER NOT NULL,
  removes_at INTEGER NOT NULL,
  told TEXT NOT NULL DEFAULT '{}',
  told_all_for INTEGER,
  locale TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS passkey_challenges (
  challenge TEXT PRIMARY KEY,
  account_id TEXT REFERENCES accounts(id) ON DELETE CASCADE,
  purpose TEXT NOT NULL CHECK (purpose IN ('register','authenticate')),
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  used_at INTEGER
);

CREATE INDEX IF NOT EXISTS idx_passkey_challenges_expires
  ON passkey_challenges(expires_at);

-- Account dispatch tokens for push dispatch authentication.
CREATE TABLE IF NOT EXISTS account_dispatch_tokens (
  token_hash TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  revoked_at INTEGER,
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_account_dispatch_tokens_account_id
  ON account_dispatch_tokens(account_id);

-- Back-channel service handoffs for /enable/scout and /handoff/scout.
-- TTL-on-read enforces expiry; a periodic sweep is future work.
CREATE TABLE IF NOT EXISTS service_handoffs (
  handoff_hash TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  service TEXT NOT NULL CHECK (service IN ('scout','push','spl','spb','spp','sme')),
  payload_encrypted BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL CHECK (expires_at > created_at),
  consumed_at INTEGER,
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_service_handoffs_account_id
  ON service_handoffs(account_id);

CREATE INDEX IF NOT EXISTS idx_service_handoffs_expires_at
  ON service_handoffs(expires_at);

-- Scout application lifecycle for operator admin.
CREATE TABLE IF NOT EXISTS scout_applications (
  account_id TEXT PRIMARY KEY,
  status TEXT NOT NULL CHECK (status IN ('pending','approved','revoked')),
  use_case TEXT,
  data_acked_at INTEGER,
  applied_at INTEGER,
  approved_at INTEGER,
  revoked_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_scout_applications_status
  ON scout_applications(status);

-- Append-only Scout lifecycle events for owner and operator transitions.
CREATE TABLE IF NOT EXISTS scout_lifecycle_events (
  correlation_id TEXT PRIMARY KEY NOT NULL CHECK (length(trim(correlation_id)) > 0),
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  sequence INTEGER NOT NULL CHECK (sequence > 0),
  action TEXT NOT NULL CHECK (action IN ('apply','preapprove','approve','revoke')),
  from_status TEXT NOT NULL CHECK (from_status IN ('absent','pending','approved','revoked')),
  to_status TEXT NOT NULL CHECK (to_status IN ('pending','approved','revoked')),
  actor_kind TEXT NOT NULL CHECK (actor_kind IN ('owner','operator','service')),
  actor_principal TEXT NOT NULL CHECK (length(trim(actor_principal)) > 0),
  reason_code TEXT NOT NULL CHECK (reason_code IN ('owner_application','invitation','operator_correction','application_approved','eligibility_restored','owner_request','eligibility_ended','security_response')),
  occurred_at INTEGER NOT NULL CHECK (occurred_at >= 0),
  CHECK (
    (action = 'apply'
      AND from_status = 'absent' AND to_status = 'pending'
      AND actor_kind = 'owner' AND actor_principal = account_id
      AND reason_code = 'owner_application')
    OR
    (action = 'preapprove'
      AND actor_kind IN ('operator','service') AND to_status = 'approved'
      AND (
        (from_status = 'absent' AND reason_code IN ('invitation','operator_correction'))
        OR (from_status = 'pending' AND reason_code IN ('application_approved','operator_correction'))
        OR (from_status = 'revoked' AND reason_code IN ('eligibility_restored','operator_correction'))
      ))
    OR
    (action = 'approve'
      AND from_status = 'pending' AND to_status = 'approved'
      AND actor_kind IN ('operator','service')
      AND reason_code IN ('application_approved','operator_correction'))
    OR
    (action = 'revoke'
      AND from_status IN ('pending','approved') AND to_status = 'revoked'
      AND actor_kind IN ('operator','service')
      AND reason_code IN ('owner_request','eligibility_ended','security_response','operator_correction'))
  ),
  UNIQUE(account_id, sequence)
);

-- retired/dormant: no code references; left in place (no destructive migration)
CREATE TABLE IF NOT EXISTS enable_scout_codes (
  code_hash TEXT PRIMARY KEY,
  nonce_hash TEXT NOT NULL UNIQUE,
  account_id TEXT,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL CHECK (expires_at > created_at),
  consumed_at INTEGER,
  ip_hash TEXT NOT NULL,
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_enable_scout_codes_active_code_hash
  ON enable_scout_codes(code_hash)
  WHERE consumed_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_enable_scout_codes_expires_at
  ON enable_scout_codes(expires_at);

CREATE INDEX IF NOT EXISTS idx_enable_scout_codes_account_id
  ON enable_scout_codes(account_id)
  WHERE account_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS entitlements (
  account_id TEXT NOT NULL,
  service TEXT NOT NULL CHECK (service IN ('spl_hosted','spb_hosted','spp_hosted','sme_hosted')),
  status TEXT NOT NULL CHECK (status IN ('active','past_due','canceled','lapsed')),
  -- current_period_end: Stripe Unix SECONDS, stored verbatim. Never milliseconds.
  -- The spl relay compares its grant window against this value in seconds.
  current_period_end INTEGER,
  source TEXT NOT NULL CHECK (source IN ('stripe','apple','google','comp')),
  source_ref TEXT,
  -- enabled_at: ms (nowMs), stamped once on first transition to active; never moved.
  enabled_at INTEGER,
  updated_at INTEGER NOT NULL,
  cancel_at_period_end INTEGER NOT NULL DEFAULT 0 CHECK (cancel_at_period_end IN (0, 1)),
  legacy_free_preserved INTEGER NOT NULL DEFAULT 0 CHECK (legacy_free_preserved IN (0, 1)),
  PRIMARY KEY (account_id, service),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS stripe_customers (
  stripe_customer_id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  -- Made by a checkout with no session, so its card was never tied to a proven owner of the
  -- sign-in. A signed-in checkout never reuses it.
  guest INTEGER NOT NULL DEFAULT 0 CHECK (guest IN (0, 1)),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_stripe_customers_account_id ON stripe_customers(account_id);

-- spl_bindings: owner-to-journal bindings used for relay entitlement grants and
-- account-deletion relay fan-out. instance_id = relay instance.
CREATE TABLE IF NOT EXISTS spl_bindings (
  account_id TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_seen_at INTEGER NOT NULL,
  PRIMARY KEY (account_id, instance_id),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_spl_bindings_account_id ON spl_bindings(account_id);

-- MCP bridge hostname authority. The ledger permanently reserves every assigned
-- label; live bindings are removed with their owner account during deletion.
CREATE TABLE IF NOT EXISTS mcp_bridge_hostname_ledger (
  label TEXT PRIMARY KEY NOT NULL
    CHECK (length(label) = 8 AND label NOT GLOB '*[^a-z2-7]*'),
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS mcp_bridge_bindings (
  account_id TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  label TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,
  acme_account_uri TEXT,
  acme_account_pinned_at INTEGER,
  acme_account_replaced_at INTEGER,
  dns_lease_generation INTEGER,
  dns_lease_expires_at INTEGER,
  dns_verification_state TEXT,
  dns_verified_at INTEGER,
  dns_verified_uri TEXT,
  dns_verified_addresses TEXT,
  PRIMARY KEY (account_id, instance_id),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE,
  FOREIGN KEY (label) REFERENCES mcp_bridge_hostname_ledger(label)
);

CREATE INDEX IF NOT EXISTS idx_mcp_bridge_bindings_account_id ON mcp_bridge_bindings(account_id);

-- spb_bindings: schema hook for SPB hosted access. P1 records only binding
-- identity plus the lapsed clock used by later retention/sweep work.
CREATE TABLE IF NOT EXISTS spb_bindings (
  account_id TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_seen_at INTEGER NOT NULL,
  token_hash TEXT,
  lapsed_at INTEGER,
  recovery_verifier TEXT,
  verifier_revision TEXT,
  recovery_key_object TEXT,
  pending_token_hash TEXT,
  PRIMARY KEY (account_id, instance_id),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_spb_bindings_account_id ON spb_bindings(account_id);

-- token_hash is the lookup key for findSpbBindingByTokenHash(); without this the
-- finder scans the whole table. Partial + UNIQUE: unbound rows (NULL) stay exempt,
-- and .first() already assumes at most one match. See migration 0026.
CREATE UNIQUE INDEX IF NOT EXISTS idx_spb_bindings_token_hash
  ON spb_bindings(token_hash)
  WHERE token_hash IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_spb_bindings_pending_token_hash
  ON spb_bindings(pending_token_hash)
  WHERE pending_token_hash IS NOT NULL;

CREATE TABLE IF NOT EXISTS spb_enrollments (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  instance_id TEXT NOT NULL,
  first_enrolled_at INTEGER,
  repository_generation TEXT,
  PRIMARY KEY (account_id, instance_id)
);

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

-- spb_retired_tokens: captures a binding's old token_hash at rotation time so a
-- stranded device presenting it gets a diagnosable 401 instead of a generic
-- invalid_token. See migration 0027.
CREATE TABLE IF NOT EXISTS spb_retired_tokens (
  token_hash TEXT PRIMARY KEY NOT NULL,
  account_id TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  retired_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_spb_retired_tokens_retired_at ON spb_retired_tokens(retired_at);

-- Owner-initiated account deletion foundation. Phase meanings:
-- requested = proof consumed, freeze active, snapshot not yet captured, cancellable.
-- frozen = snapshot captured, access blocked, 72-hour clock from requested_at running, cancellable.
-- purging = cancellation deadline elapsed; irreversible work may run, not cancellable.
-- complete = purge finished; only a completion verifier remains.
-- cancelled = cancellation won before purging; access is restored.

CREATE TABLE IF NOT EXISTS account_deletions (
  operation_id TEXT PRIMARY KEY NOT NULL,
  account_id TEXT,
  phase TEXT NOT NULL CHECK (phase IN ('requested', 'frozen', 'purging', 'complete', 'cancelled')),
  requested_at INTEGER NOT NULL,
  frozen_at INTEGER,
  cancellation_deadline_at INTEGER NOT NULL,
  next_attempt_at INTEGER,
  attempt_count INTEGER NOT NULL DEFAULT 0,
  lease_token TEXT,
  lease_expires_at INTEGER,
  snapshot_encrypted TEXT,
  snapshot_digest TEXT,
  backup_safe_after INTEGER,
  backup_empty_verified_at INTEGER,
  status_token_hash TEXT,
  completed_at INTEGER,
  cancelled_at INTEGER,
  last_error_code TEXT,
  last_error_at INTEGER,
  stripe_purge_state TEXT,
  stripe_purge_attempted_at INTEGER,
  signing_passkey_created_at INTEGER,
  backup_disposition_at INTEGER,
  backup_schedule_version INTEGER
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_account_deletions_active_account_id
  ON account_deletions(account_id)
  WHERE account_id IS NOT NULL AND phase IN ('requested', 'frozen', 'purging');

CREATE INDEX IF NOT EXISTS idx_account_deletions_due
  ON account_deletions(phase, next_attempt_at);

CREATE INDEX IF NOT EXISTS idx_account_deletions_status_token_hash
  ON account_deletions(status_token_hash);

CREATE TABLE IF NOT EXISTS account_deletion_proofs (
  token_hash TEXT PRIMARY KEY NOT NULL,
  account_id TEXT NOT NULL,
  session_id_hash TEXT NOT NULL,
  purpose TEXT NOT NULL CHECK (purpose IN ('delete', 'cancel', 'export', 'credential-change')),
  method TEXT NOT NULL CHECK (method IN ('otp', 'passkey')),
  issued_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  verified INTEGER NOT NULL DEFAULT 0 CHECK (verified IN (0, 1)),
  consumed INTEGER NOT NULL DEFAULT 0 CHECK (consumed IN (0, 1)),
  attempt_count INTEGER NOT NULL DEFAULT 0,
  otp_code_hash TEXT,
  passkey_challenge TEXT,
  signing_credential_id TEXT,
  CHECK (
    (method = 'otp' AND otp_code_hash IS NOT NULL AND passkey_challenge IS NULL) OR
    (method = 'passkey' AND otp_code_hash IS NULL AND passkey_challenge IS NOT NULL)
  )
);

CREATE INDEX IF NOT EXISTS idx_account_deletion_proofs_lookup
  ON account_deletion_proofs(account_id, session_id_hash, purpose, method, consumed, issued_at DESC);

CREATE TABLE IF NOT EXISTS account_deletion_service_ops (
  id TEXT PRIMARY KEY NOT NULL,
  operation_id TEXT NOT NULL,
  service TEXT NOT NULL CHECK (service IN ('relay', 'support')),
  service_operation_id TEXT,
  request_digest TEXT,
  key_version INTEGER,
  envelope_issued_at INTEGER,
  state TEXT NOT NULL CHECK (state IN ('pending', 'complete', 'confirmed')),
  envelope_expires_at INTEGER,
  next_attempt_at INTEGER,
  attempt_count INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_account_deletion_service_ops_due
  ON account_deletion_service_ops(operation_id, state, next_attempt_at);

CREATE TABLE IF NOT EXISTS spb_mint_reservations (
  id TEXT PRIMARY KEY NOT NULL,
  account_id TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  scope TEXT NOT NULL,
  reserved_expires_at INTEGER NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('reserved', 'finalized', 'abandoned')),
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_spb_mint_reservations_account_id
  ON spb_mint_reservations(account_id, state);

-- This is intentionally identifier-free. token_hash is the sole lookup key.
CREATE TABLE IF NOT EXISTS account_deletion_completions (
  token_hash TEXT PRIMARY KEY NOT NULL,
  state TEXT NOT NULL CHECK (state = 'complete'),
  completed_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_account_deletion_completions_expires_at
  ON account_deletion_completions(expires_at);

-- spp_bindings: schema hook for SPP confidential-processing access.
-- Records binding identity plus broker-token lookup; SPP has no lapse clock or retention lifecycle.
CREATE TABLE IF NOT EXISTS spp_bindings (
  account_id TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  token_hash TEXT,
  created_at INTEGER NOT NULL,
  last_seen_at INTEGER NOT NULL,
  consent_acked_at INTEGER,
  consent_disclosure_version TEXT,
  PRIMARY KEY (account_id, instance_id),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_spp_bindings_account_id ON spp_bindings(account_id);

-- token_hash is the lookup key for findSppBindingByTokenHash() on the SPP
-- authorization hot path; without this the finder scans the whole table on every
-- POST /internal/spp/authorize. Partial + UNIQUE, same reasoning as spb above.
-- See migration 0026.
CREATE UNIQUE INDEX IF NOT EXISTS idx_spp_bindings_token_hash
  ON spp_bindings(token_hash)
  WHERE token_hash IS NOT NULL;

-- sme_bindings: the agent connector's own binding. It is written only by the owner's
-- consent (/enable/solstone-me/confirm) and never derived from spl_bindings, so a row cannot
-- exist without a consent record. instance_id is indexed because the unauthenticated
-- POST /reach/mcp/bridge-token resolves the account from it. See migration 0036.
CREATE TABLE IF NOT EXISTS sme_bindings (
  account_id TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_seen_at INTEGER NOT NULL,
  consent_acked_at INTEGER NOT NULL,
  consent_disclosure_version TEXT NOT NULL,
  journal_update_refused_at INTEGER,
  PRIMARY KEY (account_id, instance_id),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_sme_bindings_instance_id ON sme_bindings(instance_id);

CREATE TABLE IF NOT EXISTS spb_mint_audit (
  account_id TEXT,
  instance_id TEXT,
  prefix TEXT,
  scope TEXT,
  ttl INTEGER,
  outcome TEXT NOT NULL CHECK (outcome IN ('minted','refused_entitlement','refused_scope')),
  ts INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_spb_mint_audit_account_id ON spb_mint_audit(account_id);

CREATE TABLE IF NOT EXISTS spp_mint_audit (
  account_id TEXT,
  instance_id TEXT,
  scope TEXT CHECK (scope IN ('inference')),
  outcome TEXT NOT NULL CHECK (outcome IN ('minted','refused_entitlement')),
  ts INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_spp_mint_audit_account_id ON spp_mint_audit(account_id);

CREATE TABLE IF NOT EXISTS spb_sweep_audit (
  account_id TEXT,
  instance_id TEXT,
  prefix TEXT,
  objects_deleted INTEGER,
  multipart_aborted INTEGER,
  ts INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_spb_sweep_audit_account_id ON spb_sweep_audit(account_id);

CREATE TABLE IF NOT EXISTS renewal_notices (
  account_id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('ack', 'reminder', 'oneoff', 'cooling_off', 'early_reminder', 'thanks')),
  service TEXT NOT NULL CHECK (
    (kind = 'oneoff' AND service = '')
    OR (kind IN ('ack', 'reminder', 'cooling_off', 'early_reminder', 'thanks') AND service IN ('spl_hosted', 'spb_hosted', 'sme_hosted', 'spp_hosted'))
  ),
  renewal_at INTEGER NOT NULL CHECK (
    (kind IN ('reminder', 'cooling_off', 'early_reminder') AND renewal_at > 0)
    OR (kind IN ('ack', 'oneoff', 'thanks') AND renewal_at = 0)
  ),
  content_key TEXT NOT NULL CHECK (
    (kind IN ('reminder', 'cooling_off', 'early_reminder') AND content_key = '')
    OR (kind = 'ack' AND (content_key = '' OR (substr(content_key, 1, 4) = 'sub_' AND length(content_key) > 4)))
    OR (kind = 'thanks' AND substr(content_key, 1, 4) = 'sub_' AND length(content_key) > 4)
    OR (kind = 'oneoff' AND length(content_key) = 64)
  ),
  subject TEXT NOT NULL,
  body TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (account_id, kind, service, renewal_at, content_key),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX IF NOT EXISTS renewal_notices_thanks_once
  ON renewal_notices (account_id) WHERE kind = 'thanks';

-- Opaque at-most-once claim: peppered digest plus claim time, no account, no Stripe id, no expiry.
CREATE TABLE IF NOT EXISTS subscription_created_claims (
  claim_key TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL
);

-- One withdrawal per subscription, within 14 days of buying it (see migrations 0043, 0044, 0045).
CREATE TABLE IF NOT EXISTS subscription_withdrawals (
  subscription_ref TEXT PRIMARY KEY CHECK (substr(subscription_ref, 1, 4) = 'sub_' AND length(subscription_ref) > 4),
  account_id TEXT NOT NULL,
  service TEXT NOT NULL CHECK (service IN ('spl_hosted', 'spb_hosted', 'sme_hosted', 'spp_hosted')),
  purchased_at INTEGER NOT NULL,
  submitted_at INTEGER NOT NULL,
  completed_at INTEGER,
  acknowledged_at INTEGER,
  failure_alerted_at INTEGER,
  stuck_alerted_at INTEGER,
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_subscription_withdrawals_account_id
  ON subscription_withdrawals(account_id);

-- The owner's "start my service now" request, kept with the subscription it started (see migration 0045).
CREATE TABLE IF NOT EXISTS subscription_start_requests (
  checkout_session_ref TEXT PRIMARY KEY CHECK (substr(checkout_session_ref, 1, 3) = 'cs_' AND length(checkout_session_ref) > 3),
  account_id TEXT NOT NULL,
  service TEXT NOT NULL CHECK (service IN ('spl_hosted', 'spb_hosted', 'sme_hosted', 'spp_hosted')),
  requested_at INTEGER NOT NULL,
  subscription_ref TEXT,
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_subscription_start_requests_account_id
  ON subscription_start_requests(account_id);

-- A cancellation declared through the cancel function, one row per declaration (see migrations
-- 0050 and 0052). The name an owner may type and the reason for a serious-reason cancel are
-- never stored.
CREATE TABLE IF NOT EXISTS subscription_cancellations (
  subscription_ref TEXT NOT NULL CHECK (substr(subscription_ref, 1, 4) = 'sub_' AND length(subscription_ref) > 4),
  issued_at INTEGER NOT NULL,
  account_id TEXT NOT NULL,
  service TEXT NOT NULL CHECK (service IN ('spl_hosted', 'spb_hosted', 'sme_hosted', 'spp_hosted')),
  cause INTEGER NOT NULL CHECK (cause IN (0, 1)),
  ends_today INTEGER NOT NULL CHECK (ends_today IN (0, 1)),
  ends_at INTEGER NOT NULL,
  at_period_end INTEGER NOT NULL CHECK (at_period_end IN (0, 1)),
  refund_invoice_ref TEXT UNIQUE CHECK (refund_invoice_ref IS NULL OR (substr(refund_invoice_ref, 1, 3) = 'in_' AND length(refund_invoice_ref) > 3)),
  refund_amount INTEGER CHECK ((refund_invoice_ref IS NULL AND refund_amount IS NULL) OR (refund_invoice_ref IS NOT NULL AND refund_amount > 0)),
  refund_months INTEGER CHECK (refund_months IS NULL OR (refund_invoice_ref IS NOT NULL AND refund_months BETWEEN 1 AND 11)),
  window_at INTEGER,
  submitted_at INTEGER NOT NULL,
  refunded_at INTEGER,
  completed_at INTEGER,
  acknowledged_at INTEGER,
  failure_alerted_at INTEGER,
  stuck_alerted_at INTEGER,
  PRIMARY KEY (subscription_ref, issued_at),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_subscription_cancellations_account_id
  ON subscription_cancellations(account_id);

CREATE TABLE IF NOT EXISTS solstone_me_dns_capacity_alerts (
  slot TEXT PRIMARY KEY CHECK (slot = 'capacity'),
  alerted_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_spb_writer_last_seen ON spb_mint_audit(account_id, instance_id, ts DESC)
  WHERE outcome='minted' AND scope IN ('backup','operated','maintenance');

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
  lease_id TEXT,
  original_started_at INTEGER
);
CREATE INDEX idx_spb_closure_due ON spb_closure_backups(available_until, retry_at);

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

-- Short-lived, operator-written abuse flags for accountless free private network
-- credential issuance. Keyed strictly by a peppered hash of the home instance id,
-- never linked to any sign-in account. The 161-hour (579,600,000 ms) ceiling leaves
-- room for the 6-hour retention sweep plus trigger jitter so active storage never
-- exceeds 7 days wall-clock.
CREATE TABLE IF NOT EXISTS spl_reach_abuse_flags (
  instance_id_hash TEXT PRIMARY KEY,
  action TEXT NOT NULL CHECK (action IN ('refuse', 'override')),
  allow_conns INTEGER CHECK (allow_conns IS NULL OR (allow_conns >= 1 AND allow_conns <= 64)),
  allow_bytes INTEGER CHECK (allow_bytes IS NULL OR (allow_bytes >= 1 AND allow_bytes <= 10000000000000)),
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  CHECK (expires_at > created_at AND expires_at <= created_at + 579600000),
  CHECK (
    (action = 'refuse' AND allow_conns IS NULL AND allow_bytes IS NULL)
    OR (action = 'override' AND (allow_conns IS NOT NULL OR allow_bytes IS NOT NULL))
  )
);

CREATE INDEX IF NOT EXISTS idx_spl_reach_abuse_flags_expires_at
  ON spl_reach_abuse_flags(expires_at);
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
  write_pending INTEGER NOT NULL DEFAULT 0 CHECK (write_pending >= 0),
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
-- One zone-wide obligation. No account or identity survives in this row.
CREATE TABLE IF NOT EXISTS pds_dns_notice (
  pending INTEGER PRIMARY KEY CHECK (pending=1)
);

-- guest_purchases: a checkout with no session, from the tap until it is swept (0065, 0066).
CREATE TABLE IF NOT EXISTS guest_purchases (
  id TEXT PRIMARY KEY,
  checkout_session_ref TEXT UNIQUE,
  handoff_hash TEXT NOT NULL UNIQUE,
  handoff_expires_at INTEGER NOT NULL,
  handoff_consumed_at INTEGER,
  browser_token_hash TEXT NOT NULL,
  instance_id TEXT NOT NULL,
  consent_acked_at INTEGER NOT NULL,
  consent_disclosure_version TEXT NOT NULL,
  start_requested_at INTEGER,
  created_at INTEGER NOT NULL,
  outcome TEXT NOT NULL DEFAULT '' CHECK (outcome IN ('', 'attaching', 'attached', 'moving', 'refunding', 'refunded')),
  refund_reason TEXT CHECK (refund_reason IN ('covered', 'other')),
  account_id TEXT,
  -- What the purchase itself added to that sign-in, so moving or refunding it removes only that.
  created_account INTEGER NOT NULL DEFAULT 0,
  created_binding INTEGER NOT NULL DEFAULT 0,
  subscription_ref TEXT,
  stripe_customer_id TEXT,
  email_encrypted TEXT,
  email_hash TEXT,
  moves INTEGER NOT NULL DEFAULT 0,
  -- The one correction of a mistyped address, while it is being carried out.
  move_from_account_id TEXT,
  move_email_encrypted TEXT,
  move_email_hash TEXT,
  move_claimed_at INTEGER,
  refunded_at INTEGER,
  refund_mailed_at INTEGER,
  service TEXT NOT NULL DEFAULT 'sme' CHECK (service IN ('sme', 'spp', 'spb')),
  plan TEXT NOT NULL DEFAULT '',
  -- The credential the purchase issued: set once, with its binding.
  binding_token_hash TEXT,
  created_enrollment INTEGER NOT NULL DEFAULT 0,
  -- The one correction was asked for and could not be made.
  move_declined INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_guest_purchases_instance_id ON guest_purchases(instance_id);
CREATE INDEX IF NOT EXISTS idx_guest_purchases_account_id ON guest_purchases(account_id);
CREATE INDEX IF NOT EXISTS idx_guest_purchases_subscription_ref ON guest_purchases(subscription_ref);
