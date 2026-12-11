-- Preserves legacy relay continuity for working paid or complimentary private network
-- homes across sales retirement without overloading current_period_end or authorizing
-- stale bindings on already-lapsed accounts.
ALTER TABLE entitlements
  ADD COLUMN legacy_free_preserved INTEGER NOT NULL DEFAULT 0 CHECK (legacy_free_preserved IN (0, 1));
