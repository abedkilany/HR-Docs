-- P07_09 additive rehearsal schema. Not a deployed migration. Never run against D1 yet.
CREATE TABLE p07_run (
 id INTEGER PRIMARY KEY CHECK(id=1), plan_sha256 TEXT NOT NULL CHECK(length(plan_sha256)=64),
 source_sha256 TEXT NOT NULL CHECK(length(source_sha256)=64), catalog_sha256 TEXT NOT NULL CHECK(length(catalog_sha256)=64),
 unit_count INTEGER NOT NULL CHECK(unit_count>=0), next_index INTEGER NOT NULL DEFAULT 0 CHECK(next_index BETWEEN 0 AND unit_count),
 mode TEXT NOT NULL CHECK(mode='LOCAL_REHEARSAL_ONLY')
);
CREATE TABLE p07_units (
 ordinal INTEGER PRIMARY KEY CHECK(ordinal>=0), unit_key TEXT NOT NULL UNIQUE, kind TEXT NOT NULL,
 payload_sha256 TEXT NOT NULL CHECK(length(payload_sha256)=64), payload_json TEXT NOT NULL CHECK(json_valid(payload_json))
);
CREATE TABLE p07_records (
 source_key TEXT PRIMARY KEY, record_sha256 TEXT NOT NULL CHECK(length(record_sha256)=64),
 unit_key TEXT NOT NULL UNIQUE REFERENCES p07_units(unit_key), disposition TEXT NOT NULL CHECK(disposition IN ('blocked','tombstone','rehearsed')),
 application_id TEXT UNIQUE REFERENCES hr_applications(id),
 CHECK((disposition='rehearsed')=(application_id IS NOT NULL))
);
