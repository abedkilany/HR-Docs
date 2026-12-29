# Form Builder V2

## Scope and safety

V2 work is on `feature/form-builder-v2`, based on the saved production integration commit `ac3c105`. The implementation changes the V0.4.3 app and Forms Worker only. It does not modify V0.5.0, production deployment settings, or historical Sheets/Drive records. No secrets or local credentials belong in this branch.

## Implemented

- Full-screen builder route with debounced draft saving, save state, save-before-exit, question reorder/duplicate/remove, and undo/redo.
- Arabic, English, or bilingual form configuration; editable form introduction and privacy text; optional HTTPS header, section, and question images; sections with bilingual titles and descriptions; deadline setting; desktop and narrow-screen preview.
- Question types for short/long text, number, phone, email, date, time, single and multiple choice, dropdown, yes/no, rating, one attachment, and multiple attachments. Questions have stable IDs, optional stable applicant field mappings, required state, descriptions, option editors, and multiple `all`/`any` conditions.
- Prebuilt applicant field library, form templates, archive/restore, form status and response counts, version history, publish/stop/republish, sharing links, WhatsApp/email actions, and QR PNG export.
- Public multi-section form flow with conditional forward routing, client-side validation limited to visited sections, privacy acknowledgement, attachment validation, indeterminate upload/save progress, request-key retry, retained answers after failed submission, and reference confirmation.
- Inbox search, form/status filters, date sorting, and applicant name/department/date/reference display. Form list includes response counts and existing lifecycle state/version actions.
- Worker-side HTTPS image URL validation, section-route validation, conditional graph validation and ordering, multi-attachment checks, expiry enforcement, publication version snapshots, archive/restore APIs, and safe copying with new form/question/option/section/route IDs.

## Verification completed

- Forms Worker unit/regression suite: 36/36 Node tests passed, including HTTPS image checks, routed-section validation and copy ID remapping.
- Flutter focused tests: `forms_api_test.dart`, `forms_mapping_test.dart`, `public_form_ui_test.dart`, and `web_preview_test.dart` passed; the new routed-section test verifies that skipped required pages do not block submission. Two platform-specific Web preview cases are skipped by the test suite.
- `flutter analyze --no-pub` passed for the current V0.4.3 sources after resolving the local package configuration offline from the existing lockfile.
- The existing production-configured Windows Debug app rebuilt and opened from the local runtime directory. Flutter Hot Reload completed successfully (`Reloaded 0 libraries in 595ms`); no admin page was opened and no application record was submitted or edited.
- No real Google records, forms, submissions, Drive files, OAuth grants, Workers, or databases were changed for these V2 code changes. No Production or HR-TEST deployment was performed in this continuation.

## Acceptance boundary and remaining work

- Earlier HR-TEST browser sign-in attempts showed Google's `redirect_uri_mismatch`; the owner later reported adding the URI. This continuation did not retry OAuth because the current instruction designates the existing real app as primary and prohibits further test-environment work.
- Production Windows Debug and the official Web site have not been re-deployed from this branch. Updating the official Web build remains gated on owner acceptance, as requested.
- No live submission, Drive upload, or Google Sheets write was run for this V2 change. Synthetic tests do not establish live integration.

## Preview boundary

Use the existing application configuration and sources; do not create a new Worker, database, or test environment. Do not publish this branch to the official Web URL or write production form data before owner acceptance. V0.5.0 and historical Sheets/Drive records remain outside the scope of this branch.
