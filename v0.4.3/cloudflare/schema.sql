-- Auth-only data; never put applicant records in this database.
CREATE TABLE IF NOT EXISTS oauth_attempts (
  id TEXT PRIMARY KEY,
  verifier TEXT NOT NULL,
  expires INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS sessions (
  id TEXT PRIMARY KEY,
  sealed TEXT NOT NULL,
  expires INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS oauth_attempt_expiry ON oauth_attempts(expires);
CREATE INDEX IF NOT EXISTS session_expiry ON sessions(expires);
