# HR recruitment forms backend

Node 22 service for the separate recruitment form workflow. It listens on `127.0.0.1` and expects an HTTPS reverse proxy. It uses no local database or upload directory. Form and submission content is stored in a dedicated Google Sheet, with uploaded bytes and per-request applicant folders in a dedicated Google Drive `Applicants` folder.

## Google setup

Use the company Google account through OAuth 2.0 refresh-token credentials. The OAuth user must own or have edit access to the separately provisioned `Applicants` folder and database spreadsheet in My Drive. The refresh token, client secret, and client ID belong in the Oracle secret manager only. No service-account JWT or domain-wide delegation is used. The database spreadsheet must contain tabs with these headers in row 1:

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
GOOGLE_OAUTH_CLIENT_ID=<company OAuth client ID from the approved OAuth project>
GOOGLE_OAUTH_CLIENT_SECRET=<OAuth client secret from the secret manager>
GOOGLE_OAUTH_REFRESH_TOKEN=<refresh token granted by the company Google account>
HR_FORMS_APPLICANTS_FOLDER_ID=<new Applicants folder ID>
HR_FORMS_DATABASE_SPREADSHEET_ID=<new database spreadsheet ID>
HR_FORMS_HMAC_SECRET=<shared only with the authenticated HR Worker proxy>
HR_FORMS_PUBLIC_ORIGIN=https://<the approved HR application origin>
```

Install Node 22, run `npm test`, then run `npm start` under the Oracle service manager with TLS terminated by the approved reverse proxy. Startup verifies the required Sheet tab headers. The service binds localhost only. Do not expose port 8080 directly to the internet. The reverse proxy must overwrite `X-Real-IP` with the connecting client address; the service uses that address for its public rate limit. The HR Worker must authenticate its existing staff session, select the allowed HR principal, sign the timestamp/method/path/principal/body tuple with `HR_FORMS_HMAC_SECRET`, and proxy only `/api/staff/*` calls. The browser must never receive this key or Google credentials. Access tokens are held in memory, refreshed through Google's OAuth token endpoint, and coalesced across simultaneous requests.

Public routes are `GET /api/public/forms`, `GET /api/public/forms/:formId`, and `POST /api/public/forms/:formId/versions/:versionId/submit`. Staff routes are `GET|POST /api/staff/forms`, `POST /api/staff/forms/:formId/copy`, `POST /api/staff/forms/:formId/publish`, and `GET /api/staff/inbox`.

Public payloads carry a UUID `request_key`, `language`, question-ID keyed `answers`, and optional `files` entries with UUID `id`, `question_id`, `name`, `mime`, and base64 `data`. Attachments are restricted to PDF/JPEG/PNG, content signatures are checked, and each file is capped at 10 MiB. Request keys and receipts are persisted in the Requests tab. Applicant folders are keyed by request UUID under the configured Applicants parent; uploads are keyed by request folder, file index, and SHA-256. Each folder, attachment, submission row, and completion receipt is read back and checked before the endpoint reports success. Pending submissions can be resumed by the client with the original request key and payload after a service restart; request payloads and attachment bytes are not persisted on the Oracle server. One service process is required because Sheets does not provide a unique-key transaction for this prototype.

Recruitment field mappings use stable optional `field_key` values (`full_name`, `phone`, `email`, and related keys), not question labels. Conditional dependencies are validated as an acyclic graph and stored in parent-before-child order. Publication changes use one Google Sheets batch request to deactivate the previous version and append the new publication.

## Scope and limits

This checkout does not contain Oracle host details, company OAuth credentials/refresh token, new folder/sheet IDs, or owner acceptance of Google permissions. The Cloudflare-to-Oracle proxy, Form Builder, public Flutter form, and automatic V0.4.3 journal conversion already exist on the parent development branch. No live Google request was made. `npm test` uses synthetic stores only and does not prove Drive/My Drive permissions or Google integration.
