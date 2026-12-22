# HR recruitment forms backend

Node 22 service for the separate recruitment form workflow. It listens on `127.0.0.1` and expects an HTTPS reverse proxy. It uses no local database or upload directory. Form and submission content is stored in a dedicated Google Sheet, with uploaded bytes and per-request applicant folders in a dedicated Google Drive `Applicants` folder.

## Google setup

Create a dedicated service identity and share only the new `Applicants` folder and new database spreadsheet with it. The database spreadsheet must contain tabs with these headers in row 1:

| Tab | Header row |
| --- | --- |
| `Forms` | `Form ID`, `Draft JSON` |
| `Versions` | `Form ID`, `Version ID`, `Active`, `Publication JSON` |
| `Requests` | `Request Key`, `Receipt JSON` |
| `Submissions` | `Submission ID`, `Reference`, `Form ID`, `Version ID`, `Submission JSON` |

The Oracle service receives credentials through its secret manager; do not put credential files in this repository.

Required environment values:

```text
PORT=8080
GOOGLE_SERVICE_ACCOUNT_EMAIL=<dedicated service identity>
GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY=<private key supplied by the secret manager>
HR_FORMS_ROOT_FOLDER_ID=<new Ali Baba HR/Applicants folder ID>
HR_FORMS_DATABASE_SPREADSHEET_ID=<new database spreadsheet ID>
HR_FORMS_HMAC_SECRET=<shared only with the authenticated HR Worker proxy>
HR_FORMS_PUBLIC_ORIGIN=https://<the approved HR application origin>
```

Install Node 22, run `npm test`, then run `npm start` under the Oracle service manager with TLS terminated by the approved reverse proxy. The service binds localhost only. Do not expose port 8080 directly to the internet. The reverse proxy must overwrite `X-Real-IP` with the connecting client address; the service uses that address for its public rate limit. The HR Worker must authenticate its existing staff session, select the allowed HR principal, sign the timestamp/method/path/principal/body tuple with `HR_FORMS_HMAC_SECRET`, and proxy only `/api/staff/*` calls. The browser must never receive this key or Google credentials.

Public routes are `GET /api/public/forms`, `GET /api/public/forms/:formId`, and `POST /api/public/forms/:formId/versions/:versionId/submit`. Staff routes are `GET|POST /api/staff/forms`, `POST /api/staff/forms/:formId/copy`, `POST /api/staff/forms/:formId/publish`, and `GET /api/staff/inbox`.

Public payloads carry a UUID `request_key`, `language`, question-ID keyed `answers`, and optional `files` entries with UUID `id`, `question_id`, `name`, `mime`, and base64 `data`. Attachments are restricted to PDF/JPEG/PNG, content signatures are checked, and each file is capped at 10 MiB. Request keys and receipts are persisted in the Requests tab. Submission processing is serialized in the single Oracle Node process and resumes a pending request after restart by looking up its durable request record and Drive folder/content keys. Run one service process; do not scale this prototype horizontally without adding a Google-side atomic coordination design.

## Scope and limits

This checkout does not contain Oracle host details, service identity credentials, new folder/sheet IDs, the Cloudflare-to-Oracle HMAC proxy, or owner acceptance of Google permissions. No live request was made. `npm test` uses synthetic in-memory stores only. The current work does not yet include the Form Builder UI, public Flutter form screen, worker proxy, automated conversion to the existing V0.4.3 applicant journal, or deployment scripts.
