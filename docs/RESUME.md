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
