# Recruitment forms V1

## Scope and safety boundary

Implementation is isolated on `feature/recruitment-forms-v1`. The checked-in V0.5.0 files at repository root are unchanged. The owner-selected V0.4.3 application supplied at `V:\Projects\HR_Docs\Ali_Baba_Recruitment_Windows_Web_0.4.3` is represented by a source-only working copy in `v0.4.3/`; generated Flutter projects, build output, deployment configuration, and private HR data were omitted.

No Google Forms, applicant records, existing spreadsheets, Drive folders, deployed Workers, Cloudflare databases, or Oracle instances were changed. No historical data was imported.

## V0.4.3 findings

- Flutter owns the bilingual Windows/Web HR interface. `lib/main.dart` and `lib/store.dart` provide navigation and workspace state; `lib/google_web.dart` is the hosted Web API client.
- `cloudflare/worker.mjs` holds Google OAuth tokens, checks authenticated Google identity, reads the fixed source response Sheet and writes the existing append-only `App Journal` Sheet. Its Drive scope is read-only.
- `lib/model.dart` imports the existing Google Forms response sheet into the current applicant model. `lib/profile.dart` can attach a private Drive URL or stores a small PDF as base64 in the legacy journal. These paths remain intact.
- The deployed OAuth client asks for `drive.readonly spreadsheets`; form workflow writes need a separately authorized Google integration. Existing authorization must not be silently widened.
- V0.4.3 has no distinct HR role model. Oracle staff requests need a trusted Worker assertion and explicit access policy.

## Implemented in this branch

- Added `forms_backend/`, a Node 22 service bound to localhost, company-account OAuth refresh-token access, Drive folder/file persistence, and Google Sheets rows for drafts, versions, requests, and submissions. See the remediation report for current live-integration prerequisites and synthetic verification limits.
- Added stable UUID form/question/option/submission identifiers; bilingual labels; text, number, date, choice, dropdown, and attachment question validation; required answers; simple conditional visibility; draft copies; immutable publication snapshots; and active publication pointers.
- Added Flutter Form Builder and inbox screens in the V0.4.3 Web app. Staff can create/edit/copy forms, edit/reorder/delete questions, set required/conditional behavior, publish/stop forms, open public links, and inspect submission answers/files.
- Added an anonymous responsive Flutter form page with Arabic/English switching, conditional questions, file upload selection, validation, and reference confirmation.
- Added same-origin public API forwarding and authenticated HMAC-signed staff forwarding in the V0.4.3 Worker. Existing staff access is inherited from the current Worker identity check for users authorized on both existing HR Sheets; no narrower role model exists in V0.4.3.
- Added bounded JSON/file input, PDF/JPEG/PNG signature checks, per-process rate limiting, and Drive content keys for retry recovery.
- Added durable request receipts and Drive content keys for replay recovery. Submission work is serialized in the single-process service. Horizontal scaling is explicitly unsupported in this prototype.
- Added automatic inbox polling every 30 seconds while the HR Forms page is open. In an authenticated, synchronized HR session, each unconverted submission is written through the existing append-only Google Sheets journal. The deterministic applicant ID `M-<submission UUID>` makes retries converge on one applicant. The submission is marked converted in the Forms spreadsheet only after the existing HR store confirms the journal event was accepted by Google Sheets; conflicts or unconfirmed writes remain retryable.
- Submission records retain the form-version snapshot. Inbox attachments point to Drive file IDs; CV-labelled uploads are also recorded in the existing CV links field, and all answers are retained in the original answers view.

## Verification

- `forms_backend`: `npm test` — 9/9 passed, including form independence, version snapshots, conditional answers, copy IDs, upload validation, attachment mapping, replay idempotency, concurrent retry serialization, and signed staff calls.
- `v0.4.3/cloudflare/worker.test.mjs` — 37/37 passed, including public origin protection and staff proxy HMAC checks.
- V0.4.3 copied source: `flutter test --no-pub --timeout 2m test/model_test.dart test/audit_test.dart test/trash_test.dart test/interaction_test.dart test/web_preview_test.dart` — 24 passed.
- Full `flutter test` — failed only the existing Windows Credential Manager round-trip because the native vault has not been built in this source-only checkout (`Build the native vault with Build_Windows.ps1 before running this test`). No Windows build was run.
- `Build_Web.ps1 -DeferBrowserTests` — Flutter analysis passed with no issues and Web release build completed; Arabic font assets verified. Browser tests were deferred for this build.
- A separate Chromium run started the browser but did not return a result and was interrupted. Browser behavior remains unverified.
- No live Google/Oracle test or deployment ran.

## Remaining work and prerequisites

1. Provision the Oracle hostname, TLS/reverse proxy, secret manager, a new `Ali Baba HR/Applicants` folder, a new spreadsheet under `Ali Baba HR/Database` with `Forms`, `Versions`, `Requests`, `Submissions` tabs, and one HMAC secret shared only between Worker and Oracle.
2. Provision a dedicated Applicants folder and database spreadsheet that do not overlap Old Data or the five excluded files; configure the company OAuth account and Oracle secrets. No service-account permissions are used by the current backend.
3. Configure the deployed V0.4.3 Worker with the Oracle origin and HMAC secret, and enforce the approved staff access policy. No public browser receives the key.
4. Run browser and end-to-end checks against synthetic records and an owner-provided empty test folder. Current source builds locally but is not ready for live user trial or production.

See `forms_backend/README.md` for environment configuration and routes. No credential, folder ID, or spreadsheet ID is present in this repository.
