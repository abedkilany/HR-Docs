# Recruitment forms V1 — current architecture

## Architecture decision

The approved runtime is Cloudflare Workers. Google Sheets is the system of record for form definitions, published versions, submissions, and applicant answers; Google Drive stores request folders and attachments. D1 is limited to technical request coordination (idempotency keys, payload fingerprints, stable receipt IDs, status, and short leases). It does not hold applicant data. Durable Objects are not used. Oracle is not part of the target or deployed path.

The Worker does not depend on a separately hosted Node service. The V0.4.3 HR Worker source handles its existing identity checks and calls the forms request handler in-process. That application Worker still needs its own D1 binding and HR-TEST or production-scoped OAuth/storage secrets before it can serve these routes. Its deployment configuration was intentionally not changed. The separately named `ali-baba-hr-forms-hr-test` Worker is an isolated, configured integration target only.

## Why Oracle appeared in earlier documentation

Oracle was introduced in commit `c684d666c4a0a0355599e52f4f4c8534ad0fb745` on 2026-12-22. The original project request explicitly asked for a lightweight backend runnable on the owner's Oracle Cloud Server, so the first implementation added a localhost Node HTTP service and documented Oracle as its planned host. No Oracle service was deployed. The original HR-Docs application already used Cloudflare Workers, and the new backend's Google APIs and D1 coordination fit Workers, so the owner has now approved replacing that planned host with Workers.

## Data and failure handling

- Sheets stores form drafts, immutable published snapshots, submissions, and applicant answers.
- Drive stores one applicant folder per stable request key and the uploaded files inside it. Content hashes make retry uploads reusable.
- D1's unique request key, fingerprint, conditional lease claim, heartbeat, and stable result coordinate simultaneous Worker requests and retries. A reused key with a different payload is rejected.
- A completion response follows Google Drive/Sheets read-back and D1 completion. A retry after a partial Google failure reuses Drive objects and finishes the Sheets write.
- D1 and Google APIs cannot share a transaction. A pending coordination receipt can recover after process interruption; callers retry using the original request key. Durable Objects were not justified by the tested single-row D1 lease protocol and require a separate owner-approved decision if future evidence shows D1 is insufficient.

## HR-TEST isolation

`wrangler.forms-hr-test.jsonc` targets only the separately named HR-TEST Worker and its D1 database. Google OAuth client values, refresh token, HMAC key, spreadsheet ID, and Applicants folder ID are encrypted Worker secrets and are absent from Git. The live test runner requires a `HR-TEST` Worker URL and test-only credentials/resource IDs. The test uses synthetic forms, answers, and PDF bytes only.

The live integration exercises OAuth refresh, Google Sheets headers and read-back, independent forms, Drive folder/file parents, duplicate retries, same-key concurrency, payload conflict, one-shot failure after upload, recovery, and inbox visibility. The fault-injection secret is temporary and must be deleted after the exercise.

## Scope and safety

The implementation remains on `fix/recruitment-forms-engineering-remediation`, based at `44ae7142fbcb04d66b7755a147ebc9bf3dae8a52`. V0.5.0, production Workers, production Google Sheets/Drive data, and the historical Google Forms flow are outside this change. No merge to Main is authorized.

## Current verification

- `forms_backend`: `npm test` — 29/29 passed.
- `v0.4.3/cloudflare`: `node --test worker.test.mjs` — 38/38 passed.
- `git diff --check` — passed.
- Live HR-TEST integration — PASS for OAuth, Google Sheets and Drive, upload placement, sequential and concurrent idempotency, partial-failure recovery, and inbox visibility. Synthetic records only; this does not establish production readiness.
- Flutter targeted form UI regression — 3/3 passed. The owner-selected Windows Debug app was not running in the session; the form UI is currently enabled for the deployed Web workspace only. The full Flutter app-to-Worker journey therefore remains unverified.

See [`forms_backend/README.md`](../forms_backend/README.md) for the Worker routes, D1 lease/recovery design, and HR-TEST commands.
