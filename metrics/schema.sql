CREATE TABLE tickets(hash TEXT PRIMARY KEY, expires INTEGER NOT NULL);
CREATE INDEX ticket_expiry ON tickets(expires);
CREATE TABLE accounts(
  upload TEXT PRIMARY KEY, removal TEXT NOT NULL UNIQUE,
  start INTEGER NOT NULL, disabled INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX registration_day ON accounts(start);
CREATE TABLE daily(
  upload TEXT NOT NULL REFERENCES accounts(upload) ON DELETE CASCADE,
  day INTEGER NOT NULL, readings INTEGER NOT NULL CHECK(readings BETWEEN 0 AND 1000),
  spoken INTEGER NOT NULL CHECK(spoken BETWEEN 0 AND readings),
  correct INTEGER NOT NULL CHECK(correct BETWEEN 0 AND questions),
  questions INTEGER NOT NULL CHECK(questions BETWEEN 0 AND 1000),
  PRIMARY KEY(upload,day), CHECK(readings+questions>0)
);
CREATE TABLE monthly(month INTEGER PRIMARY KEY, cohort INTEGER, returning_count INTEGER);
CREATE TABLE quota(day INTEGER NOT NULL, kind TEXT NOT NULL, used INTEGER NOT NULL, PRIMARY KEY(day,kind));
-- Short-lived acknowledgement only, with no link to an account or reading.
CREATE TABLE receipts(
  key TEXT PRIMARY KEY, expires INTEGER NOT NULL,
  day INTEGER NOT NULL, used INTEGER NOT NULL
);
CREATE INDEX receipt_expiry ON receipts(expires);
