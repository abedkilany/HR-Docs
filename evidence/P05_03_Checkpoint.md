# Ali Baba HR Platform V0.5.0 — P05-03 checkpoint

Date: 2026-12-15 (Beirut)
Status: **IMPLEMENTED / LOCAL MOCK PASS; HOSTED DEPLOYMENT & MIGRATION 011 NOT_RUN**.
Next phase: **P06 — Windows/Web integration and professional UI** after deployment confirmation or record hosted deployment as pending; do not require repetitive manual acceptance until P08.

## Exact baseline and delivery
- Latest owner-confirmed hosted checkpoint: P05-02-fix01 / Migration 010. Incoming ZIP SHA256 verified: `44414fb7f43191079208dc5e143a85e38f2af068ae2f654afd62d5ad563f9637`.
- New Worker build P05-03, migration 011. Full source included. Only additive tables/indexes; existing migration definitions untouched. Old data not migrated, old infrastructure not edited, no deployment executed by assistant.
- 361 baseline local named assertions PASS; 435 named assertions in updated suite PASS (73 post-011, 1 added pre-011 check; five public historical fixture assertions exercise the exact older Worker). Actual evidence in reports. No real network or hosted verification in this turn.
- No new paid service, no GitHub/Codex, no external runtime for staff. Public intake remains disabled in the existing environment; new code additionally requires `HR_PUBLIC_INTAKE_APPROVED=yes`. Keep it unset. No new secrets/configuration now.
- Existing owner instructions and full prior evidence are in `history/Handover_Before_P05_03.md` and `history/Original_Approved_Plan.md`; they remain binding except where explicitly superseded by P05-03 implementation.

## Decisions and open risks
- Single required public CV, 10 MiB PDF/JPEG/PNG. One rather than proposed two to reduce resource pressure pending real free-plan CPU/memory validation; staging may omit CV. No DOCX/malware scanner, signature validation only. No public file URLs. Original applicant file is immutable and surfaced from original answers/attachments via authorized staff route; no duplicate copy to staff-upload table.
- Conservative per-IP/hour and verified admission limits; large shared NAT populations and UTC bucket boundaries need real capacity/security evaluation. The admission counters are not a complete DDoS defense, and invalid requests still consume Worker resources. Real CPU, memory, Drive quota, Turnstile validity, browser handling and cleanup must be verified before any public enablement. Retention policy, cleanup/trash management and OAuth External Testing refresh expiry remain production gates.
- Existing P02/P03/P04 and P05-02 historical manual acceptance gaps preserved. P05-03 deployed status pending; no manual synthetic submission/conversion required now. Do not mark P05 as production-accepted.
- P06: preserve Windows/Web bilingual UI with RTL and last-used language; native Windows API integration without extra runtime; professional applicant list, search, form builder, preview, lifecycle, alerts, role boundaries, session handling. Consider original CV preview integration and unified source display. No automatic production cutover, data migration, payroll/contracts scope, or legacy edits.
- P07 dry-run reconciliation, P08 real acceptance/security/CPU/quota/restore/cron/browser/Windows/Turnstile/privacy, P09 explicit owner-approved cutover. Keep all prior risk register items (legacy reconciliation and storage/backup exceptions). No real data in DEV.
