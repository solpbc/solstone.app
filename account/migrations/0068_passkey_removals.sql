-- An owner who has lost every passkey asks for them to come off their sign-in after a wait.
--
-- One row per sign-in, while a request is held. told maps an email id to the removal time it was
-- given in the second notice, and told_all_for is the removal time every verified email has been
-- given. Either one counts only while it equals removes_at, so moving removes_at makes everybody
-- untold again. Once a passkey has stopped the request, told instead notes who has been emailed
-- about that, and since when. Times are epoch milliseconds.

CREATE TABLE IF NOT EXISTS passkey_removals (
  account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
  requested_at INTEGER NOT NULL,
  removes_at INTEGER NOT NULL,
  told TEXT NOT NULL DEFAULT '{}',
  told_all_for INTEGER,
  locale TEXT NOT NULL
);
