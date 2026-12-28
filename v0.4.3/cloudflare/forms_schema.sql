-- Coordination only. Google Sheets remains the source of recruitment records.
-- Do not add applicant answers or attachment metadata/payloads to these tables.
CREATE TABLE IF NOT EXISTS form_request_coordination (
  request_key TEXT PRIMARY KEY,
  fingerprint TEXT NOT NULL CHECK(length(fingerprint) = 64),
  submission_id TEXT NOT NULL UNIQUE,
  reference TEXT NOT NULL,
  submitted_at TEXT NOT NULL,
  state TEXT NOT NULL CHECK(state IN ('pending', 'complete')),
  result_json TEXT,
  lease_token TEXT,
  lease_until INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  CHECK((state = 'pending' AND result_json IS NULL) OR (state = 'complete' AND result_json IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS form_request_recovery ON form_request_coordination(state, lease_until);
CREATE TABLE IF NOT EXISTS form_test_faults (
  request_key TEXT PRIMARY KEY,
  consumed_at INTEGER NOT NULL
);
