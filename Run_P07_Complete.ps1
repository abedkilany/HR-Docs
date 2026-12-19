param(
 [string]$RecoveryRoot = '',
 [string]$SourceRoot = 'V:\Projects\HR_Docs\P07_Backup_20261218_003514',
 [string]$MirrorRoot = ''
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$config = Join-Path $root 'wrangler.dev.json'
if (!(Test-Path -LiteralPath $SourceRoot -PathType Container)) { throw 'SOURCE_BACKUP_MISSING' }
if (!$RecoveryRoot) {
 $RecoveryRoot = Join-Path 'V:\Projects\HR_Docs' ('P07_Local_Recovery_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
 New-Item -ItemType Directory -Path $RecoveryRoot | Out-Null
 $raw = @(& npx.cmd --yes wrangler@4.176.0 d1 info ali-baba-hr-v050-dev --config $config --json 2>&1)
 if ($LASTEXITCODE -ne 0) { throw 'DEV_IDENTITY_READ_FAILED' }
 $info = (($raw | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n") | ConvertFrom-Json
 if ($info.uuid -ne '0ef4df2e-ae62-471e-babf-8c2e651de930' -or $info.name -ne 'ali-baba-hr-v050-dev') { throw 'DEV_IDENTITY_MISMATCH' }
 $sql = Join-Path $RecoveryRoot 'DEV_Before_Operational.sql'
 $null = @(& npx.cmd --yes wrangler@4.176.0 d1 export ali-baba-hr-v050-dev --remote --config $config --output $sql 2>&1)
 if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $sql -PathType Leaf)) { throw 'DEV_EXPORT_FAILED' }
} else {
 $RecoveryRoot = (Resolve-Path -LiteralPath $RecoveryRoot).Path
 $sql = Join-Path $RecoveryRoot 'DEV_Before_Operational.sql'
 if (!(Test-Path -LiteralPath $sql -PathType Leaf)) { throw 'RECOVERY_EXPORT_MISSING' }
}
if (!$MirrorRoot) { $MirrorRoot = Join-Path 'C:\Users\abedkilany.ALIBABA' (Split-Path $RecoveryRoot -Leaf) }
& node (Join-Path $root 'migration\local_recovery.mjs') snapshot $sql $SourceRoot $MirrorRoot
if ($LASTEXITCODE -ne 0) { throw 'LOCAL_BACKUP_FAILED' }
& node (Join-Path $root 'migration\local_recovery.mjs') verify $sql $SourceRoot $MirrorRoot
if ($LASTEXITCODE -ne 0) { throw 'RESTORE_VERIFICATION_FAILED' }
& node (Join-Path $root 'migration\schema_dev_check.mjs') $sql
if ($LASTEXITCODE -ne 0) { throw 'DATABASE_COMPATIBILITY_FAILED' }
$report = Join-Path $RecoveryRoot ('P07_Reconciliation_' + [guid]::NewGuid().ToString('N') + '.json')
& node (Join-Path $root 'migration\p07_reconcile.mjs') (Join-Path $SourceRoot 'D1_PostMigration_Verified.sql') $sql $SourceRoot $report
if ($LASTEXITCODE -ne 0) { throw 'DATA_RECONCILIATION_FAILED' }
& node --test (Join-Path $root 'migration\p07_drive_local.test.mjs') (Join-Path $root 'migration\cloud_schema_candidate.test.mjs')
if ($LASTEXITCODE -ne 0) { throw 'AFFECTED_TESTS_FAILED' }
$r = Get-Content -LiteralPath $report -Raw -Encoding UTF8 | ConvertFrom-Json
if ($r.status -ne 'PASS') { throw 'DATA_DRIFT_REQUIRES_REVIEW' }
$upload = 'BLOCKED_DRIVE_CREDENTIAL_FOLDER_OR_RUNTIME_ID'
if ($env:HR_P07_DRIVE_ACCESS_TOKEN -and $env:HR_P07_DRIVE_FOLDER_ID -and $env:HR_P07_RUNTIME_DRIVE_ACCOUNT_ID) {
 $journal = Join-Path $MirrorRoot 'drive_journal'
 if (Test-Path -LiteralPath (Join-Path $journal 'plan.json')) {
  & node (Join-Path $root 'migration\p07_drive_cli.mjs') $SourceRoot $MirrorRoot $journal --resume
 } else {
  & node (Join-Path $root 'migration\p07_drive_cli.mjs') $SourceRoot $MirrorRoot $journal
 }
 if ($LASTEXITCODE -ne 0) { throw 'DRIVE_UPLOAD_FAILED_OR_UNCERTAIN' }
 $upload = 'PASS'
}
$activation = if ($r.activation.unresolvedRecords -gt 0 -or $r.activation.excelReview -gt 0) { 'BLOCKED_OWNER_MAPPING_AND_REVIEW' } else { 'PENDING_LIVE_ACTIVATION' }
$checkpoint = [ordered]@{
 phase = 'P07_PARTIAL'
 dev_database_id = '0ef4df2e-ae62-471e-babf-8c2e651de930'
 local_backup = 'PASS'
 restore_verification = 'PASS'
 database_compatibility_rehearsal = 'PASS'
 data_reconciliation = $r.status
 attachment_upload = $upload
 operational_activation = $activation
 unresolved_records = $r.activation.unresolvedRecords
 excel_review = $r.activation.excelReview
 blocked_attachments = $r.exceptions.blockedAttachments.Count
 reconciliation_report = $report
 recovery_root = $RecoveryRoot
 mirror_root = $MirrorRoot
}
$out = Join-Path $RecoveryRoot ('P07_Checkpoint_' + [guid]::NewGuid().ToString('N') + '.json')
[IO.File]::WriteAllText($out, ($checkpoint | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
$checkpoint | ConvertTo-Json -Depth 5
if ($upload -ne 'PASS' -or $activation -ne 'PASS') { exit 2 }
