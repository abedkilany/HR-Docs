# Recruitment Forms Engineering Remediation

Review baseline: `965b82d4ee59ee7baeb4b344907d236549c5b977` on `feature/recruitment-forms-v1`.
Remediation branch: `fix/recruitment-forms-engineering-remediation`.

## Scope and changes

- **R01 — Google Drive attachments:** Applicant folders are found or created under the configured Applicants parent using the stable request key. File app properties include a content key, and parent, MIME type, stable IDs, and Sheets writes are verified by read-back. Synthetic tests cover retries and duplicate detection. No real Drive folder or file was changed during this work.
- **R02 — Google authentication:** The Node backend uses a coalesced OAuth refresh-token flow and keeps access tokens in process memory. Credentials are read from environment/secret-manager configuration and are not committed. The isolated live Google test below verified OAuth refresh and Drive/Sheets read-write access with synthetic data.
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

Synthetic tests alone do not demonstrate successful Google Drive, Google Sheets, Oracle, Cloudflare deployment, or real HR journal integration. The isolated live Google evidence is recorded below.

## Live Google integration — 2026-12-27

**Result: PASS for the isolated Google integration stage.** Existing OAuth client configuration was reused with the owner's consent, and the test refresh token remained in a dedicated Windows Credential Manager target. No credentials, tokens, or Google resource IDs were added to Git.

- Created and verified the isolated `HR-TEST` Drive folder, its `Applicants` child, and the `HR-TEST Recruitment Database` spreadsheet. No existing sharing or permission settings were changed.
- Wrote and read back the required Forms, Versions, Requests, and Submissions headers, plus the Windows app's `Form Responses 1` and `App Journal` headers.
- Windows Debug connected and displayed `Google synced`. The test copy used a separate local workspace profile and test-only OAuth credential target.
- Started the backend locally with process-only test environment values. Schema validation and a draft save/read-back succeeded against the HR-TEST spreadsheet.
- A synthetic published form submission created an applicant folder under HR-TEST/Applicants, uploaded a PDF into that request folder, and read back the completed submission and attachment metadata from Google Sheets.
- Fixed the attachment path to pass the complete applicant folder object to the Drive store. The focused domain suite passed 13/13 tests. Test PDF probes were kept inside the HR-TEST Applicants tree.

No real applicant records were accessed or changed. V0.5.0 was not touched. This result does not cover Oracle deployment, Cloudflare, browser acceptance, or production.

## Remaining integration stages

Oracle Backend Integration is next. Oracle host details and secret-manager configuration must be restored or confirmed; the live service must use HR-TEST IDs and credentials only. Cloudflare and browser testing remain deferred. This branch is not production-ready and has not been merged.
