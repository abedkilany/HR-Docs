# Form Builder V2

## Scope and safety

V2 work is on `feature/form-builder-v2`, based on the saved production integration commit `ac3c105`. The implementation changes the V0.4.3 app and Forms Worker only. It does not modify V0.5.0, production deployment settings, or historical Sheets/Drive records. No secrets or local credentials belong in this branch.

## Implemented

- Full-screen builder route with debounced draft saving, save state, save-before-exit, question reorder/duplicate/remove, and undo/redo.
- Arabic, English, or bilingual form configuration; editable form introduction and privacy text; sections with bilingual titles and descriptions; deadline setting; desktop preview and a narrow-screen preview toggle.
- Question types for short/long text, number, phone, email, date, time, single and multiple choice, dropdown, yes/no, rating, one attachment, and multiple attachments. Questions have stable IDs, optional stable applicant field mappings, required state, descriptions, option editors, and multiple `all`/`any` conditions.
- Prebuilt applicant field library, form templates, archive/restore, form status and response counts, version history, publish/stop/republish, sharing links, WhatsApp/email actions, and QR PNG export.
- Public multi-section form flow, client-side validation, privacy acknowledgement, attachment validation, request-key retry, retained answers after failed submission, and reference confirmation.
- Worker-side schema validation, conditional graph validation and ordering, multi-attachment checks, expiry enforcement, publication version snapshots, archive/restore APIs, and safe copying with new form/question/option/section IDs.

## Verification completed

- `forms_backend`: 33 Node tests passed, including new checks for multiple conditions, V2 question types, archive/restore preservation, and expired publications.
- Flutter focused tests: `forms_api_test.dart`, `forms_mapping_test.dart`, and `public_form_ui_test.dart` passed (5 tests).
- `flutter analyze --no-pub --fatal-infos --fatal-warnings` passed for the generated V0.4.3 project.
- The HR-TEST Forms Worker health endpoint returned `PASS`. No form or submission was created during these checks.
- Web build completed with `HR_APP_WORKER_HOST=ali-baba-recruitment-hr-test.alibabasupermarket13.workers.dev` and deployed to the separate `ali-baba-recruitment-hr-test` Worker (version `92e2ed80-2dbf-4c61-816a-bf134c4939e6`); production was not deployed.
- The hosted Web OAuth regression test passed with the HR-TEST host compiled in. The visible Connect button is enabled and opens the HR-TEST auth check.
- The isolated Windows Debug process is running with Hot Reload against HR-TEST. Its accessibility tree includes the Recruitment Forms navigation entry and reports Google synchronized; its test profile already contains one pre-existing synthetic applicant.

## Remaining acceptance work

- The Web browser test hung at test startup and was stopped; the later Web build used the build script's explicit deferred-browser-tests option. The Web app and enabled Connect button loaded, but Google returned `redirect_uri_mismatch` when the HR-TEST auth check redirected to Google.
- Worker callback construction is `https://ali-baba-recruitment-hr-test.alibabasupermarket13.workers.dev/auth/callback`, matching HR-TEST `HR_APP_ORIGIN`. The Google OAuth client currently used by HR-TEST does not accept that callback (or is not a Web application client). No OAuth client settings or Worker secrets were changed.
- Windows Debug is running, but the native capture did not yield a matching screenshot; its accessibility tree does show the Forms navigation item. Do not treat this as visual acceptance.
- The current editor does not yet support embedded form images, section-jump rules, or section reordering. The inbox has not yet gained dedicated search/filter/sort controls, and attachment upload progress is not surfaced. These are explicit items from the V2 request and remain incomplete.
- No live submission, Drive upload, or Google Sheets write was run for this V2 change. Synthetic tests do not establish live integration.

## Preview boundary

Use the separately configured `ali-baba-recruitment-hr-test` Worker and HR-TEST databases only for a later preview. Do not deploy this branch with `wrangler.production.jsonc`, publish it to the official URL, or point it at the production Sheets/Drive IDs before owner acceptance.
