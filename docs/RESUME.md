# P07 resumption point

Status as of 19 December 2026: **P07 remains open on DEV**. The latest local source is the P07 Cloud Integration checkpoint, including the DEV continuation recorded on 18 December 2026. The Worker and web app were deployed to DEV in that earlier work. This repository upload does not deploy the application or execute tests.

## Current state

- The DEV Drive plan contains 356 items: 347 direct file copies, 7 PDF export attempts, and 2 Apps Script items retained for history. The owner approval step has not started the 354 upload attempts.
- The 24 source job groups were assigned to 12 families for review; no individual job links were created. The 41 Excel exceptions remain historical only.
- Before owner approval, Drive is `awaiting_owner`, activation is `awaiting_upload`, and no P07 records or attachments are operationally active. The projected eligible count after a verified upload is 464 records; 10 remain historical.
- The latest local post-plan DEV SQL restore point and an independent copy were verified in the earlier work. Both remain outside this repository. Aggregate historical test evidence is included; private row-level reports remain local only.

## Resume only when authorized

1. Review the owner account, private Drive destination, available storage, and the 41 Excel exceptions using the private local materials.
2. Verify the existing DEV backup, plan hash, D1 identity, staged web assets, and current source before running `migration/P07_Resume_Dev.ps1` on the original workstation. The script expects private restore files and generated assets that Git does not contain.
3. Complete owner approval in the DEV application, then inspect per-file upload, PDF export, and activation results. Confirm the final record and attachment reconciliation before closing P07.
4. Keep Production unchanged until the owner separately authorizes a cutover.

The current deployment target and workflow are described in `wrangler.dev.json` and `migration/P07_Resume_Dev.ps1`. No credential, private data export, or attachment is needed to inspect this source repository.

## Owner census verification (migration continuation)

The existing family classification is retained, not replaced by individual
catalog job assignments. The activation gate now also reconciles **all 24
source-kind/label groups and all 474 active source records** against the
approved aggregate census, including records that will remain historical.
Unknown source groups or changed counts stop activation. The 41 Excel
exceptions remain archived; no row-level match is inferred. `other` is a
family only.

On the original Windows workstation:

1. Bring the reviewed source changes into the existing checkpoint without
   overwriting the private restore points or generated web assets.
2. Run `migration/P07_Resume_Dev.ps1` without switches first. It verifies the
   pinned backup hashes, the owner census and projected eligibility locally,
   then performs the existing remote read-only preflight and DEV dry run.
3. If these checks succeed, use `-Deploy -OpenApproval` to publish to DEV and
   open the owner approval page. The owner must confirm the correct Drive
   account, folder and storage quota. Never approve Production here.
4. After the runner reports completion, export a fresh DEV SQL snapshot to a
   private local path. Verify it offline with Node.js 24:

   ```powershell
   node migration/p07_owner_mapping_check.mjs "<local DEV SQL export>" --completed
   ```

   Expect `P07_COMPLETION_VERIFY_PASS`: 464 eligible, 10 historical, all
   354 upload attempts resolved, and exact operational rows and verified
   attachment links reconciled. The check also verifies database integrity
   and foreign keys. It prints aggregate results only, never applicant rows.
   Compare the resulting blocked-file count with the owner-approved
   exception policy before closing P07. No real upload is performed by
   these checks.

Activation continues to use the existing isolated P07 DEV tables; this does
not create entries in `hr_jobs` or merge into the standard `hr_applications`
table. Production cutover and any later individual job mapping are separate.

Targeted synthetic tests (Node 24):
`node --test cloudflare/p07_activation.test.mjs migration/p07_activation_integration.test.mjs`.
These tests do not use the private backup, access Drive, or deploy DEV.

## DEV Drive account reauthorization (19 December 2026)

P07 reads the storage identity from Google Drive `about` using the refresh token
in `p01_storage`. This token is separate from the Google OAuth session used to
sign in to HR. The refresh token is encrypted with `P01_TOKEN_KEY`; never print
or export it. Storage OAuth now requests `select_account consent`, and the
owner-only **Choose or reconnect Google Drive account** action is available
while P07 is still `awaiting_owner`. Completing OAuth replaces only the
encrypted storage token and returns to the P07 page; it does not start uploads.

If the configured app root belongs to the previous storage account, the page
keeps that root and its files untouched. It offers an explicit action to create
a separate empty, account-scoped P07 root after the selected account is
confirmed. That action creates no P07 folder and performs no migration. The
owner must first confirm the displayed storage account in a dedicated step;
only then does the separate **Approve account, folder, and start P07** action
appear. Confirm the displayed storage email and quota before approving it.
Storage OAuth first displays an explicit **Continue to Google** link so the
owner can complete account selection in the same browser tab.
That account-confirmation event stores only the Drive account identifier and
plan hash; it does not create folders or upload data. Same-origin form posts
accept a normalized matching `Origin`, or the pair `Sec-Fetch-Site: same-origin`
and `Sec-Fetch-Mode: navigate` when the browser omits or sends an opaque,
unparseable `Origin`. A valid Origin for another host is always rejected.
Rejected attempts log only the path, method, origin parse state/host, and fetch
metadata. Production and original files must remain unchanged.

On 2026-12-19 an approval was recorded against a storage account the owner
identified as personal, so P07 was paused before any destination ID was
reserved. No source files were copied or verified. The approval and account
confirmation are retained as revoked audit records; the empty destination
folder remains in Drive but is detached from the active P07 scope. Reconnect
with the correct storage account before confirming P07 again.
