# Recruitment forms on Cloudflare Workers

This directory contains reusable recruitment-form domain logic, Google Drive/Sheets access, a D1 request coordinator, and a Cloudflare Worker entry point. There is no Node HTTP service, Oracle host, reverse proxy, or persistent applicant data on a server.

## Data boundaries

- Google Sheets is the source of truth for form drafts, published versions, submissions, and applicant answers.
- Google Drive stores each application folder and its attachments under the configured `Applicants` folder.
- D1 stores only technical idempotency receipts, submission state, lease ownership, and the one-shot HR-TEST fault-test marker. It does not store applicant names, answers, files, or form content.
- Durable Objects are not used.

## D1 concurrency and recovery

`form_request_coordination.request_key` is a unique D1 primary key. The first request reserves a stable submission ID and reference. A conditional `UPDATE ... RETURNING` claim gives one Worker invocation the lease; concurrent retries with the same key and payload receive `SUBMISSION_IN_PROGRESS`, and payload reuse with a different fingerprint receives `REQUEST_KEY_CONFLICT`. The active invocation extends its lease while Google calls are in progress.

The Worker writes a pending receipt to the HR-TEST/approved Google Sheet, creates or finds a Drive folder by request key, and finds or creates uploads by content hash. It then writes and reads back the submission row before D1 marks the request complete. If a Worker fails after Drive writes, the lease is released (or expires after an abrupt termination); a retry with the original request key finds the existing folder/files and finishes the Sheets write. D1 completion is also read back through the statement result before success is returned.

D1 and Google APIs cannot participate in one cross-service transaction. Therefore pending rows are recoverable state, and Drive/Sheets operations remain idempotent. The database lease coordinates app instances; it does not replace Google Sheets as the employment data store.

## HR-TEST Worker

The isolated config is [`../wrangler.forms-hr-test.jsonc`](../wrangler.forms-hr-test.jsonc). It names one dedicated Worker and one D1 database created for HR-TEST. It contains no Google credentials, folder IDs, or spreadsheet IDs. Supply these as encrypted Wrangler secrets:

```text
GOOGLE_OAUTH_CLIENT_ID
GOOGLE_OAUTH_CLIENT_SECRET
GOOGLE_OAUTH_REFRESH_TOKEN
HR_FORMS_APPLICANTS_FOLDER_ID
HR_FORMS_DATABASE_SPREADSHEET_ID
HR_FORMS_HMAC_SECRET
```

The V0.4.3 application Worker source invokes this handler directly, without a remote-backend proxy. Before that app Worker can serve the forms routes, its own deployment configuration must bind an approved D1 database and provide the HR-TEST or production-scoped Google OAuth/storage secrets. The repository intentionally has no application Worker deployment config or production bindings in this change. The standalone HR-TEST Worker is fully configured and verified; it does not change the existing application Worker.

Use only the HR-TEST OAuth credential and HR-TEST Drive/Sheet identifiers. The OAuth grant needs `drive.file` and `spreadsheets`; do not widen or replace credentials used by another Worker. The staff API accepts an HMAC assertion from a trusted Worker. The public API is same-origin and rate limited per Worker isolate.

For a one-time partial-failure test, set `HR_FORMS_TEST_FAULT_REQUEST_KEY` only on this HR-TEST Worker to the synthetic request UUID being tested. Its first attempt fails after Drive upload and before the Sheets submission write. The D1 `form_test_faults` row makes this fault one-shot; the retry should recover the existing Drive objects and finish the Sheet write. Remove the test secret/variable after the run.

## Local verification and commands

```powershell
cd forms_backend
npm test
node --test ../v0.4.3/cloudflare/worker.test.mjs
```

Deploy and D1 schema commands must explicitly use `wrangler.forms-hr-test.jsonc`; never use the V0.5.0 development config for this workflow. `npm start` runs local Wrangler development with the HR-TEST config.

## Routes

Public routes: `GET /api/public/forms`, `GET /api/public/forms/:formId`, and `POST /api/public/forms/:formId/versions/:versionId/submit`.

Staff routes: `GET|POST /api/staff/forms`, `POST /api/staff/forms/:formId`, `POST /api/staff/forms/:formId/copy`, `POST /api/staff/forms/:formId/publish`, `GET /api/staff/inbox`, and `POST /api/staff/submissions/:submissionId/converted`.

The JSON body cap is 15 MiB; uploads are PDF/JPEG/PNG, checked by signature, and capped at 10 MiB each. The endpoint confirms Drive and Sheet writes before returning a successful receipt.
