# Live Production Activation Preflight

**Status: BLOCKED — no production writes or deployments were made.**

This read-only preflight started from commit `749824f8e45b4c1e838cc40e632bc7573025c0d4` on `fix/recruitment-forms-engineering-remediation`.

## Verified

- The existing production Google OAuth session authenticated successfully for read-only inspection. The current production application source and applicant journal were readable.
- The production journal contained no portal-origin applicant records, and the current HR-TEST synthetic applicant markers were absent. The four previously queued portal-origin changes were associated with the HR-TEST path; the production local profile has no pending or conflicted writes. Its retained previous state contains one `form`-sourced event and was left unchanged.
- The existing application Worker root responded over HTTPS. This did not verify its current D1 bindings or secrets.
- The only checked-in deployment configs are for V0.5.0 DEV and HR-TEST. No production Worker/D1 configuration or production secret inventory is available in this checkout.

## Blocking conditions

- A Drive search did not find the production `Applicants` folder. Matching HR-labelled folder results were development/test resources, so they were not selected for production use. Metadata only was queried; no file contents were copied or changed.
- Production Sheets contain Drive file references, but the canonical production Applicants folder and complete attachment scope are unknown. No full backup was created and its integrity cannot be verified.
- The available production local session did not establish a protected backup destination. The V: volume's encryption status could not be verified.

## Gate

Do not deploy the Worker, add production secrets, change production Sheets, create production applicants, or switch Windows Debug to production writes until all of the following are established:

1. The owner identifies the canonical production HR parent and Applicants folder, with the intended existing source and records Sheets.
2. A complete, protected backup of those Sheets and all relevant Drive attachments is created and verified by read-back/checksum.
3. The existing official Worker and D1 binding are identified, with an explicit rollback point and production-scoped secret inventory. HR-TEST credentials and IDs must remain separate.

No V0.5.0 configuration, production Sheets, Drive files, permissions, Worker bindings, or secrets were modified during this preflight.
