# Recruitment Forms Engineering Remediation

Review baseline: `965b82d4ee59ee7baeb4b344907d236549c5b977` on `feature/recruitment-forms-v1`.
Remediation branch: `fix/recruitment-forms-engineering-remediation`.

## Scope and changes

- **R01 — Google Drive attachments:** Applicant folders are found or created under the configured Applicants parent using the stable request key. File app properties include a content key, and parent, MIME type, stable IDs, and Sheets writes are verified by read-back. Synthetic tests cover retries and duplicate detection. No real Drive folder or file was changed during this work.
- **R02 — Google authentication:** The Node backend now uses a coalesced OAuth refresh-token flow and keeps access tokens in process memory. Credentials are read from environment/secret-manager configuration and are not committed. A company OAuth client, refresh token, OAuth scope grant, Oracle secrets, folder ID, and spreadsheet ID were unavailable, so live authentication and My Drive permissions remain unverified.
- **R03 — Background synchronization:** The forms inbox worker remains mounted at the workspace level and polls every 30 seconds while the HR application is open. Applicant conversion uses a deterministic HR record ID, confirms the existing journal sync before acknowledging conversion, and retries pending work. It does not run while the desktop/web application is closed.
- **R04 — Submission integrity:** Submissions reserve an idempotency receipt, verify Drive and Sheets writes, and only return success after the completion receipt is read back. Startup validates stored forms, publications, receipts, and submissions; pending partial submissions are allowed for retry. A completed retry returns its saved receipt even after the form is unpublished, while fresh requests are rejected. Sheets has no unique-key transaction here; operation is documented for one backend process. Recovery after restart depends on the client retrying with the original key and unchanged payload.
- **R05 — Stable field mapping:** Questions have stable functional `field_key` values. HR name, department, phone, email, CV, and related mappings no longer depend on the translated label or order. Unmapped legacy custom questions keep their original question/answer data; HR fields require an administrator to assign the corresponding key.
- **R06 — Conditional questions:** Backend validation rejects self-reference, cycles, unknown sources and invalid option IDs, and stores parent-before-child order. Builder edits and option deletion clear invalid dependent conditions. Synthetic graph and hidden-answer checks pass.
- **R07 — Public form UI:** Long forms use a scrollable mobile layout and preserve answers, files, and the request key on submission failure. Arabic/English direction support remains. Widget tests cover a long Arabic form, retry, and language/direction switching. Browser acceptance tests were deferred; no browser-level result is claimed.
- **R08 — Configuration independence:** Company title, feature flag, API/backend origin, OAuth values, and spreadsheet IDs are configurable. Current Ali Baba defaults remain in place for the existing deployment. No multi-tenant behavior was added.

## Verification

Run from the indicated folders:

| Check | Result |
| --- | --- |
| `forms_backend`: `npm test` | 22/22 passed with synthetic stores |
| `v0.4.3/cloudflare`: `node --test worker.test.mjs` | 38/38 passed |
| `v0.4.3`: targeted `flutter analyze` | Passed |
| `v0.4.3`: `flutter test --no-pub test/forms_mapping_test.dart test/public_form_ui_test.dart` | 3/3 passed |
| `v0.4.3`: `Build_Web.ps1 -DeferBrowserTests` | Release Web build passed; browser tests deferred |
| `git diff --check` | Passed |

Synthetic tests do not demonstrate a successful Google Drive, Google Sheets, Oracle, Cloudflare deployment, or real HR journal integration.

## Live integration prerequisites and remaining gaps

The owner must provision the company OAuth client and refresh token with Drive/Sheets access, create or identify the target Applicants folder and dedicated database spreadsheet, place secrets in Oracle's secret manager, configure the HR Worker and backend origins/secrets, and provide the Oracle deployment endpoint. Then run a controlled live integration test with synthetic applicants and files. Verify Drive folder/attachment placement and Sheets read-back, restart retry behavior, worker-to-backend auth, and automatic HR journal insertion. This branch is not production-ready and was not deployed or merged.
