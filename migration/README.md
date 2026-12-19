# P07 offline preflight
No runtime changes; no rebuild or deployment. `node --test migration/dry_run.test.mjs` runs synthetic tests only. `node migration/dry_run.mjs first.json second.json` compares complete independently collected snapshots and prints aggregate redacted diagnostics. Do not put personal snapshots in this repository/ZIP or upload them to public locations. Use a restricted local workspace. No Google OAuth credentials are needed by this offline tool. Live acquisition is a separate, not implemented component.

Snapshot schema version 1 (JSON object):
- `version`: 1
- `headers`: one row from Form Responses 1 (all original data columns, including repeated headers)
- `formRows`: formatted values from source row 2 onward, in physical order, including blank rows; same data columns as headers.
- `dateSerialRows`: same physical rows, A column unformatted numeric values, padded to exact formRows length.
- `databaseRows`: derived Database values in same data columns, physical order.
- `databaseKeyRows`: matching derived rows' EC:EE IDs/keys, padded to exact databaseRows length.
- `journalRows`: App Journal A:H, no header, full used range, all multipart rows.
- `legacyRows`: Legacy Migration A:S, no header, all used rows.
- `files`: metadata array `{id,size,mime_type,can_download}` for all relevant scoped files; use stable ordering between reads.
Both snapshots must be independently read, with same ordering, all source columns and current used ranges. Do not copy a snapshot to fabricate a repeat read. Do not truncate new rows beyond the observed historical grid bounds. Any drift causes stop. A successful report is not authorization for importing. No per-record export, live schema checks, target SQL, file download, file copies or import implemented by this tool. Synthetic fixture contains no real personal data.

P07_08: see `P07_08.md` for the local bilingual review UI and its limitations. No real import is authorized. Run `node --test migration/review_ui.test.mjs` for synthetic tests only.

P07_10: see `P07_10.md` for the local attachment preservation rehearsal and remaining live gates. `node --test migration/attachment_engine.test.mjs` runs new synthetic tests only.
