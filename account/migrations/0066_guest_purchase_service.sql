-- Buying confidential processing or encrypted backup without signing in.
--
-- service is the one a purchase is for; every row before this was for solstone.me. plan is the one
-- its open checkout sells. binding_token_hash is the hash of the credential the purchase issued:
-- once it is set the journal is bound and is not bound again, and only a binding that still carries
-- it is the purchase's to take off. created_enrollment says a backup's enrollment was made with it.
-- move_declined says the one email correction was asked for and could not be made.

ALTER TABLE guest_purchases ADD COLUMN service TEXT NOT NULL DEFAULT 'sme' CHECK (service IN ('sme', 'spp', 'spb'));
ALTER TABLE guest_purchases ADD COLUMN plan TEXT NOT NULL DEFAULT '';
ALTER TABLE guest_purchases ADD COLUMN binding_token_hash TEXT;
ALTER TABLE guest_purchases ADD COLUMN created_enrollment INTEGER NOT NULL DEFAULT 0;
ALTER TABLE guest_purchases ADD COLUMN move_declined INTEGER NOT NULL DEFAULT 0;
