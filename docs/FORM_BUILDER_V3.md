# Form Builder V3

## Scope

V3 continues the current `feature/form-builder-v2` branch and existing app/Worker configuration. It adds no Worker, database, or test environment. V0.5.0, Production deployments, live forms, submissions, Drive files, and Sheets rows were not modified during this work.

## UX and layout changes

- Forms administration now has separate Forms, Incoming applications, Archived, and Deleted tabs. Forms and inbox use bounded lazy lists with independent scroll state, and the inbox keeps its filtering and ordering controls.
- Compact administration collapses actions into a menu. Status dropdowns expand within their available width; dirty draft state is separate from receiving status. Stop/resume changes the active publication pointer without publishing edits.
- Archive and deleted-item actions preserve submissions and attachments. Deleted forms can be restored; a separate permanent-delete action removes the form and its version rows while retaining each submitted record's form snapshot, answers, and Drive attachments. Submission counts and localized dates remain visible in the list.
- The builder uses a single-column compact workflow for narrow windows and a split editor/preview at desktop widths. On compact windows, HR can switch between the question list and selected question editor. Applicant field mapping is under Advanced settings; the quick HR-field menu creates and maps a ready-made question in one action.
- Form preview and public applications share `PublicFormPage`. Header, section, question and logo images can be selected from the device and saved as tagged image assets below the verified Ali Baba HR Drive folder. Public asset reads are separated from submission rate limiting.
- Submission actions stack vertically when the available card width is narrow. The UI retains Arabic/English direction and responsive layout.
- Incomplete image URL typing no longer crashes preview or blocks unrelated draft saves. Preview only requests absolute image URLs, the field shows a direct HTTPS-or-upload hint, and autosave omits invalid partial image URLs from its payload until the user finishes them.
- Image URL inputs retain the same controller and widget identity while typing. The save/error status occupies a fixed-height slot, so autosave state changes do not move the editor fields or steal focus.

## Regression and safety work

- Draft saves accept incomplete labels/options while strict publication validation remains in place.
- Copying mapped questions and sections clears stable applicant field keys to avoid duplicate mapping keys.
- Moving sections warns before removing transitions that would become invalid.
- Receiving can be paused/resumed independently of unpublished edits. Soft deletion preserves history and submissions.
- Image upload validates format, size, and image signatures; Drive asset location is constrained to an `HR Form Assets` folder under the verified Ali Baba HR parent. No image upload to live Drive was performed for this change.
- Automatic background refresh does not show the former full-width progress bar or block the interface.
- Form archive/delete actions refresh only the forms list. Automatic applicant insertion continues in the background and no longer delays those actions.

## Verification

- New Flutter layout regression tests use synthetic data: 240 forms, 80 questions, compact/medium/wide windows, 140% simulated Windows scaling, inbox scrolling, compact editing, and the shared preview. Both tests passed.
- Worker domain/GoogleStore/API tests: 41/41 passed with synthetic stores and mocked Google APIs, including device-image signature/type/size validation.
- Flutter analyzer is clean after formatting.
- Full Flutter test run: all runnable tests passed except `session_test.dart`'s real Windows Credential Manager round-trip, which is gated on building the native vault with `Build_Windows.ps1`. This precondition was not run as part of UI verification.
- Windows Debug/Hot Reload remains the intended runtime. This code change has not been published to the official Web site and has not written production Google data.

## Follow-up: delete and archive responsiveness

- Commit `3e0e265` adds permanent deletion from the Deleted tab. It clears the matching form and version rows from the Forms database after the form is soft-deleted and inactive. Submission rows, their embedded form snapshots, answers, request receipts, and Drive attachments are preserved.
- Archive, soft-delete, restore, and permanent-delete actions refresh only the forms list. Automatic insertion of incoming applications continues asynchronously and no longer blocks these actions.
- Production Worker and Web were deployed under version `e86c02cc-3830-49c8-9e3c-7c3f305a8f47`. The production root returned HTTP 200 and the public forms API returned `PASS` with one active form at the latest verification.
- Unauthenticated probes for archive, delete, and permanent-delete routes returned `401 not_connected`. These verified route recognition without mutating a form. No authenticated deletion or archive operation was executed.
- Flutter analysis passed and the production Web build completed. Browser tests were deferred for this deployment. Windows Debug received the Forms administration update through Hot Reload.
- No live application submission was created. Confirm active form publication state in the HR application if the public catalogue is expected to contain active forms.

## Follow-up: Google Sheets rate limits

- Commit `1a4d1b8` coalesces closely spaced applicant saves, honors Google `Retry-After`, retries transient Sheets `429` responses with exponential backoff, and schedules background recovery while preserving pending writes.
- Windows Debug received the native sync changes via Hot Reload. Flutter analysis passed; the production Web build completed and was deployed with Worker version `e86c02cc-3830-49c8-9e3c-7c3f305a8f47`.
- The site returned HTTP 200 and the public forms API returned `PASS`. No applicant write or production form mutation was used to verify rate-limit handling; browser tests were deferred.

## Follow-up: recruitment share PDF

- Replaced the share dialog's PNG download with a one-page A4 PDF poster following the owner-provided `Ali_Baba_Recruitment_Refined` reference: Ali Baba logo and career header, bilingual callout and form titles, QR code, and direct application link.
- The PDF is generated locally from the selected form's current title and public URL. The URL is clickable in PDF readers; no applicant data is included.
- Added the reference's embedded Arabic font to app assets and updated the Windows/Web build scripts to carry it into generated runner projects.
- Web build/analyzer passed with browser tests deferred. Windows Debug build passed from a generated native runner; no end-to-end click-through of PDF saving was performed in this step.
- Production Worker/Web were deployed as version `8543b4b3-1121-4278-8405-a0832593a701`; the official root and JavaScript bundle both returned HTTP 200. No Google data or forms were modified.
- Follow-up: the first poster font contained Arabic glyphs only, so English words rendered as missing-glyph boxes. Added a Helvetica fallback and hot-reloaded the open Windows Debug app; rebuilt and redeployed Web as version `64e43f97-4a47-4c82-b1d4-d40f69965e05`. Generate a fresh PDF to see the corrected Latin text; previously downloaded PDFs are unchanged.

## Follow-up: public application form redesign

- Reworked the public application page to follow the owner-provided `Ali_Baba_Application_Form_Preview.html` visual reference: Ali Baba header, bilingual language switch, clear application title/description, separated field labels, cleaner controls, upload panel, progress and submission states, and a responsive card layout.
- Existing publication loading, conditional questions, sections, validation, privacy consent, file uploads, retry/idempotency key, and submission flow remain in the existing `PublicFormPage` implementation.
- Set the generated Web build to use its bundled Noto Sans Arabic family for the public form and adjusted desktop field sizing for two columns while retaining one column on narrow screens.
- Flutter analyzer passed with fatal infos/warnings. Browser tests remain deferred. No application submission or production data mutation was used for visual verification.
- Visually checked the live Arabic form after deployment at desktop width: two-column fields and readable submit text are present. Production Worker/Web version `3e5bb5d1-78bd-47f4-ab33-281fdd9adca0` serves the updated page. The Windows Debug project received the same page change through Hot Reload.
