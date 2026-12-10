CREATE TABLE ledger_control (
  singleton boolean PRIMARY KEY CHECK (singleton),
  head_sequence bigint NOT NULL CHECK (head_sequence >= 0),
  head_hash bytea NOT NULL CHECK (octet_length(head_hash) = 64)
);

INSERT INTO ledger_control VALUES (true, 0, convert_to(repeat('0', 64), 'UTF8'));

CREATE TABLE ledger_events (
  sequence bigint PRIMARY KEY CHECK (sequence > 0),
  previous_hash bytea NOT NULL CHECK (octet_length(previous_hash) = 64),
  digest bytea NOT NULL UNIQUE CHECK (octet_length(digest) = 64),
  payload bytea NOT NULL
);

CREATE TABLE ledger_accounts (
  account_id text PRIMARY KEY,
  balance_minor numeric NOT NULL CHECK (balance_minor >= 0 AND scale(balance_minor) = 0)
);
INSERT INTO ledger_accounts VALUES ('treasury', 100000000);

CREATE TABLE ledger_payments (
  payment_id text PRIMARY KEY,
  sender text NOT NULL REFERENCES ledger_accounts,
  recipient text NOT NULL REFERENCES ledger_accounts,
  amount_minor numeric NOT NULL CHECK (amount_minor > 0 AND scale(amount_minor) = 0),
  journal_sequence bigint NOT NULL UNIQUE REFERENCES ledger_events,
  reverses text UNIQUE REFERENCES ledger_payments,
  CHECK (sender <> recipient)
);

CREATE TABLE ledger_schedules (
  payment_id text PRIMARY KEY,
  planned_sequence bigint NOT NULL UNIQUE REFERENCES ledger_events,
  finished_sequence bigint UNIQUE REFERENCES ledger_events,
  status text NOT NULL CHECK (status IN ('pending', 'paid', 'rejected')),
  CHECK ((status = 'pending') = (finished_sequence IS NULL))
);

CREATE TABLE ledger_alerts (
  payment_id text PRIMARY KEY REFERENCES ledger_payments,
  score integer NOT NULL CHECK (score BETWEEN 30 AND 100),
  signals bytea NOT NULL
);
