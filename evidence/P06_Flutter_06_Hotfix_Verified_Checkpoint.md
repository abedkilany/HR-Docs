# P06 Flutter 06 — DEV functional checkpoint, 2026-12-16

Status: core DEV functional checks PASS; formal P06 gate OPEN. No production cutover or legacy changes authorized.

## Verified evidence
- Owner build log: Web and Windows analyzers clean; 18 Flutter tests PASS per target; native credential vault check 1 PASS; both release builds staged. Backend 35/35 PASS, rerun on integrated hotfix in Node v22.16.0. Combined 72 check executions (18 cases repeated across platforms).
- Owner deployment log: DEV Worker ali-baba-hr-v050-dev, D1 ali-baba-hr-v050-dev, 49 changed assets uploaded, hourly schedule; pre-hotfix version ID 13a48354-b814-4869-8476-7f28516f531c. Post-hotfix deployment version ID not supplied.
- Screenshots: unauthorized login rejected STAFF_NOT_ALLOWED; owner login succeeds, owner role active; draft form r3 listed and opened; bilingual preview accepted numeric answer and retained it when switching RTL/LTR; DEV form published; owner-only synthetic portal receives application test1 with PDF; receipt inbox lists it; PDF preview before conversion rendered; converted applicant test1 appears as new, source portal.
- Windows OAuth initially blocked at native start page. Hotfix changes CSP on native start HTML response only to allow accounts.google.com form redirect, and regression test. Exact original/patched SHA-256 verified; integrated source matches delivered hotfix. Owner reports login success and confirms Windows applicant visibility, CV preview and session persistence after reopen.
- Public intake was shown disabled in the owner-only portal; anonymous public security and all P05 public acceptance gates not independently verified in this cycle. Conditional form branches and negative validation not manually exhaustively verified. No claim of full legacy parity, all audit/revocation/offline scenarios, load, backup/recovery, or quota acceptance.

## Next gate
1. Verify account actually on Workers Free and real shared account usage; verify D1 and Google storage capacity without payment activation. Review legacy feature parity, missing P05/public and P06 integration gates. Keep public intake disabled until approved. No repeated successful builds required for this checkpoint.
2. P07 migration dry-run/read-only inventory and reconciliation: legacy form responses, journal including tombstones, manual records/Excel provenance, CV links and file sizes/duplicates/denials; no writes to legacy or imports until dry-run review and owner authorization. Measure new storage and backup headroom. P08 final tests and recovery before separately approved P09 cutover.

UI follow-up: pink modal surface, inappropriate character count for numeric field, sparse list/empty-state presentation. Do not bundle unapproved UI code changes into the hotfix.

Budget: $0 required; actual account subscription and remaining quota not verified. This is a source archive, not new runtime or deployment. No network operations or DB changes performed by this consolidation.
