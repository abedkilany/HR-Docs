-- Additive P07 DEV operational projection. Existing hr_* tables stay unchanged.
CREATE TABLE IF NOT EXISTS p07_operational_applications (
  id TEXT PRIMARY KEY NOT NULL REFERENCES p07_trial_records(id) ON DELETE RESTRICT,
  source_key TEXT NOT NULL UNIQUE REFERENCES p07_trial_records(source_key) ON DELETE RESTRICT,
  source_label TEXT NOT NULL CHECK(source_label IN ('legacy:form','legacy:journal')),
  family_key TEXT NOT NULL CHECK(family_key IN ('data_entry','marketing','accounting','management','cashier','procurement','warehouse','sales','fresh_food','human_resources','events','other')),
  original_job TEXT NOT NULL,
  original_status_json TEXT NOT NULL CHECK(json_valid(original_status_json)),
  status TEXT NOT NULL CHECK(status IN ('new','review','hold','interview','approved','rejected')),
  full_name TEXT NOT NULL CHECK(length(trim(full_name)) BETWEEN 1 AND 160),
  phone TEXT NOT NULL CHECK(length(phone) BETWEEN 3 AND 40),
  email TEXT NOT NULL DEFAULT '' CHECK(length(email)<=254),
  activation_plan_sha256 TEXT NOT NULL CHECK(length(activation_plan_sha256)=64),
  activated_at_ms INTEGER NOT NULL CHECK(activated_at_ms>0)
);
CREATE INDEX IF NOT EXISTS p07_operational_applications_family_status ON p07_operational_applications(family_key,status,id);
CREATE TABLE IF NOT EXISTS p07_operational_attachments (
  file_key TEXT PRIMARY KEY NOT NULL REFERENCES p07_drive_plan(file_key) ON DELETE RESTRICT,
  application_id TEXT NOT NULL REFERENCES p07_operational_applications(id) ON DELETE RESTRICT,
  drive_id TEXT NOT NULL UNIQUE,
  sha256 TEXT NOT NULL CHECK(length(sha256)=64),
  bytes INTEGER NOT NULL CHECK(bytes>0),
  linked_at_ms INTEGER NOT NULL CHECK(linked_at_ms>0)
);
CREATE INDEX IF NOT EXISTS p07_operational_attachments_application ON p07_operational_attachments(application_id,file_key);
CREATE TABLE IF NOT EXISTS p07_activation_state (
  id INTEGER PRIMARY KEY CHECK(id=1),
  plan_sha256 TEXT NOT NULL CHECK(length(plan_sha256)=64),
  state TEXT NOT NULL CHECK(state IN ('awaiting_upload','complete')),
  activated_records INTEGER NOT NULL DEFAULT 0 CHECK(activated_records>=0),
  historical_records INTEGER NOT NULL DEFAULT 0 CHECK(historical_records>=0),
  linked_files INTEGER NOT NULL DEFAULT 0 CHECK(linked_files>=0),
  updated_at_ms INTEGER NOT NULL DEFAULT 0 CHECK(updated_at_ms>=0)
);
INSERT OR IGNORE INTO p07_activation_state(id,plan_sha256,state) VALUES(1,'1d162f93e05dbe3e134cdc9ab3c244010080c44da823ab0d796e9a3f1dcd0975','awaiting_upload');
