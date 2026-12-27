# HR-TEST Windows UAT

This note records the isolated Windows and Cloudflare test setup. It contains no OAuth credentials or applicant personal data.

## Runtime isolation

- App Worker: `ali-baba-recruitment-hr-test` on `workers.dev`.
- D1: `ali-baba-hr-app-hr-test`, bound only to the HR-TEST App Worker.
- The app source and applicant journal point to a newly created spreadsheet under the HR-TEST Drive folder.
- The prior HR-TEST workbook and its records remain intact. Four earlier local queued portal events were synchronized to that prior HR-TEST workbook before the clean profile was introduced; they were not copied to the new workbook.
- The forms Worker and Applicants folder are HR-TEST resources. Production Worker settings and secrets were not changed.

## Windows Debug

Run from the repository root on Windows:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\Start-HRTest-WindowsDebug.ps1
```

The script builds and runs a separate project under `V:\Projects\HR_Docs\HR-TEST-runtime`, uses a dedicated HR-TEST local profile and V: temporary directory, and exposes Flutter hot reload (`r`) and restart (`R`). It refuses to start when the profile contains pending changes. Retained conflicts stay available for review in Settings.

## Completed checks

- The HR-TEST Worker served the app and returned HTTP 200 for the authenticated staff forms API.
- Created and published a synthetic HR-TEST form.
- Submitted a synthetic application with a 618-byte PDF. The public page showed a confirmation reference.
- Verified one submission row, one completed idempotency receipt, a PDF in the corresponding HR-TEST Applicants folder, and no duplicate submission row.
- The Windows app converted the submission into the current applicant record. Three overlapping app processes had left one local revision conflict. In Settings, the Google and local revisions showed no differing fields; the already confirmed Google revision was retained. The app then showed `Google · تمت المزامنة`, `pending 0`, and `conflicts 0`, with the applicant visible in its current-record count. No replacement event was submitted during conflict resolution.
- Flutter focused test: 2 passed. Cloudflare Worker regression tests: 39 passed.
- Windows Debug was restarted as one Flutter session after stopping the three overlapping HR-TEST app processes. It built successfully and is running with Hot Reload available from the Flutter run console.

## Remaining test limit

The backend idempotency receipt and single submission row establish that the recorded submission did not duplicate in this run. A second deliberate retry from the public UI was not performed. Production, V0.5.0, and the prior HR-TEST workbook were not changed.
