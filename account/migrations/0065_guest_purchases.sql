-- Buying solstone.me without signing in.
--
-- guest_purchases holds one checkout from the tap on the turn-on page until its rows are swept: the
-- journal's consent, the handoff it waits on, and, once paid, which sign-in the purchase went to.
-- An unpaid row is tied to no sign-in.
--
-- stripe_customers can now hold several customers for one sign-in: a checkout with no session makes
-- its own customer at Stripe, and the sign-in it lands on may already have one.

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
  refund_mailed_at INTEGER
);

CREATE INDEX IF NOT EXISTS idx_guest_purchases_instance_id ON guest_purchases(instance_id);
CREATE INDEX IF NOT EXISTS idx_guest_purchases_account_id ON guest_purchases(account_id);
CREATE INDEX IF NOT EXISTS idx_guest_purchases_subscription_ref ON guest_purchases(subscription_ref);

CREATE TABLE IF NOT EXISTS stripe_customers_next (
  stripe_customer_id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  -- Made by a checkout with no session, so its card was never tied to a proven owner of the
  -- sign-in. A signed-in checkout never reuses it.
  guest INTEGER NOT NULL DEFAULT 0 CHECK (guest IN (0, 1)),
  FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE CASCADE
);

INSERT OR IGNORE INTO stripe_customers_next (stripe_customer_id, account_id, created_at)
SELECT stripe_customer_id, account_id, created_at
FROM stripe_customers;

DROP TABLE stripe_customers;

ALTER TABLE stripe_customers_next RENAME TO stripe_customers;

CREATE INDEX IF NOT EXISTS idx_stripe_customers_account_id ON stripe_customers(account_id);
