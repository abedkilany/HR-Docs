# Recruitment forms engineering remediation and runtime status

Review baseline: `965b82d4ee59ee7baeb4b344907d236549c5b977`.
Current branch: `fix/recruitment-forms-engineering-remediation`, starting commit `44ae7142fbcb04d66b7755a147ebc9bf3dae8a52`.

## R01–R08 status carried forward

| Review item | Status | Current implementation |
| --- | --- | --- |
| R01 — Drive attachments | PASS | Stable request-key folders under configured Applicants; uploads are deduplicated by content hash and verified by Drive/Sheets read-back. |
| R02 — Google authentication | PASS for HR-TEST | Company OAuth refresh credentials are encrypted Worker secrets. No credentials or tokens are committed. |
| R03 — background synchronization | PASS in app scope | Existing workspace-level inbox synchronization remains; new forms API logic runs in Workers and is independent of a forms page lifecycle. |
| R04 — submission integrity | PASS for HR-TEST | D1 coordination, stable idempotency, Google read-back, unpublished-form rejection, and retry after injected partial failure. |
| R05 — stable field mapping | PASS | Fixed functional field keys remain independent of question labels and order. |
| R06 — conditional questions | PASS | Dependency graph and option validation reject cycles, self-reference, invalid sources, and invalid option changes. |
| R07 — public form UI | PASS in code; browser audit separate | Responsive scroll and answer preservation remain covered by targeted Flutter tests. No new browser claim is made here. |
| R08 — configuration independence | PASS | Company and API settings remain configurable; test-only Worker points only to HR-TEST resources. |

## Architecture correction

Oracle was added in commit `c684d666c4a0a0355599e52f4f4c8534ad0fb745` on 2026-12-22 because the initial user brief requested an Oracle Cloud Server backend. It was a documented hosting plan for a Node service, not a deployed service. The approved architecture now runs backend/API/authentication in Cloudflare Workers. Google Sheets remains the employment data source and Google Drive the file store. D1 is used only for technical idempotency and recovery state; it stores no applicant content. No Durable Objects are used. The V0.4.3 Worker invokes the forms handler in-process, with no Oracle origin or proxy dependency.

## HR-TEST live verification — 2026-12-27

**Result: PASS for isolated Cloudflare and Google integration.** A separate `ali-baba-hr-forms-hr-test` Worker and D1 database were configured with only HR-TEST Google resources. The integration runner confirmed OAuth token refresh, Sheets header/read-back, independent form creation and publishing, PDF upload under the request folder, repeated submission idempotency, concurrent same-key requests, conflict rejection when the same key has changed data, recovery after a one-shot failure after Drive upload, and new-item visibility in the forms inbox. All records and files were synthetic.

No production data or permissions were changed. No V0.5.0 files were touched. The integration result is not a production readiness claim. The HR-TEST fault-injection secret is temporary and must be removed after the run. This branch has not been merged to Main.

## Focused regression checks

| Check | Result |
| --- | --- |
| `forms_backend`: `npm test` | 29/29 passed |
| `v0.4.3/cloudflare`: `node --test worker.test.mjs` | 38/38 passed |
| `git diff --check` | passed |
| HR-TEST live integration | PASS; synthetic Google Drive/Sheets and Worker calls only |

## Runtime and remaining boundaries

No HR Windows Debug/Hot Reload window was open in this session. Forms are currently enabled in the deployed Web workspace only. The source-only app Worker now calls the forms handler in-process, but its separate deployment config must still supply an approved D1 binding and scoped Google secrets. That Worker was not deployed because the existing app Worker is outside the allowed HR-TEST boundary. The isolated Forms Worker/backend integration and Flutter widget regressions passed, but the full Flutter app-to-Worker journey has not been exercised. No Production rollout or V0.5.0 change is included.
