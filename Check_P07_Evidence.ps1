# Windows PowerShell 5.1 / 7. Read-only evidence only. Run from the existing Cloud Integration package.
param([switch]$SourceOnly)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$backupRoot = 'V:\Projects\HR_Docs\P07_Backup_20261218_003514'
$backupFile = Join-Path $backupRoot 'D1_Backup.sql'
$restoreRoot = Join-Path $backupRoot 'Restore_Test_20261218_003635'
$legacyBackup = 'V:\Projects\HR_Docs\P00_Backup_2026-12-15'
$reportRoot = Join-Path $backupRoot ('Evidence_' + (Get-Date -Format yyyyMMdd_HHmmss) + '_' + [guid]::NewGuid().ToString('N').Substring(0,8))
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [Console]::OutputEncoding
$env:WRANGLER_SEND_METRICS = 'false'
$env:NO_COLOR = '1'
$env:NODE_NO_WARNINGS = '1'
if (!(Test-Path -LiteralPath $backupRoot -PathType Container)) { throw 'BACKUP_DIRECTORY_MISSING' }
$null = New-Item -ItemType Directory -Path $reportRoot
$plan = Join-Path $reportRoot 'PRIVATE_plan.json'
$summary = [ordered]@{d1Match='NOT_RUN'; localLegacyBackupPresent=$false; localFreeBytes=$null; sourceCapture='NOT_RUN'; attachmentBytesVerified='NOT_RUN'; liveWriter='NOT_RELEASED'; importGate='BLOCKED'; stage='INITIAL'; chunkIndex=0; chunkTotal=0}
# Do not echo provider messages, SQL, private rows or token values.
function Get-SafeProviderCode([string]$message) {
    if ($message -match '(?i)SQLITE_AUTH|not authorized|not authorised') { return 'D1_SQL_AUTH' }
    if ($message -match '(?i)SQLITE_ERROR|D1_ERROR|SQL error|no such (table|column|function)|syntax error') { return 'D1_SQL_ERROR' }
    if ($message -match '(?i)authentication|unauthenticated|not logged in|invalid access token|10000|10001') { return 'CLOUDFLARE_AUTH' }
    if ($message -match '(?i)rate limit|quota|too many requests|\b429\b') { return 'PROVIDER_LIMIT' }
    if ($message -match '(?i)npm error|npx canceled') { return 'NPM_ERROR' }
    if ($message -match '(?i)ENOTFOUND|ECONNRESET|ETIMEDOUT|network|fetch failed') { return 'NETWORK_ERROR' }
    return 'UNCLASSIFIED_PROVIDER_ERROR'
}
Push-Location $root
try {
    $summary.localLegacyBackupPresent = Test-Path -LiteralPath $legacyBackup -PathType Container
    $summary.localFreeBytes = (Get-PSDrive -Name V).Free
    if (!$SourceOnly) {
        $summary.stage = 'LOCAL_PLAN'
        & node (Join-Path $root 'migration\p07_restore_match.mjs') plan $backupFile $restoreRoot $plan
        if ($LASTEXITCODE -ne 0) { throw 'LOCAL_MATCH_PLAN_BLOCKED' }
        $p = Get-Content -LiteralPath $plan -Encoding UTF8 -Raw | ConvertFrom-Json
        $configPath = Join-Path $root 'wrangler.dev.json'
        $chunks = New-Object 'System.Collections.Generic.List[string]'
        $summary.chunkTotal = @($p.queries).Count
        foreach ($sql in $p.queries) {
            $summary.chunkIndex++
            $summary.stage = 'REMOTE_READ'
            if (!$sql.StartsWith('SELECT ') -or $sql.Length -gt 5500) { throw 'QUERY_SHAPE_BLOCKED' }
            # Windows PowerShell 5.1 can throw on redirected native stderr even when exit code is zero.
            # Scope the change to this invocation; exit code and response validation remain mandatory.
            $oldPreference = $ErrorActionPreference
            $oldNativePreference = $PSNativeCommandUseErrorActionPreference
            try {
                $ErrorActionPreference = 'Continue'
                $PSNativeCommandUseErrorActionPreference = $false
                $LASTEXITCODE = -1
                $capture = @(& npx.cmd --yes wrangler@4.176.0 d1 execute ali-baba-hr-v050-dev --config $configPath --remote --json --command $sql 2>&1)
                $nativeCode = $LASTEXITCODE
            } finally {
                $ErrorActionPreference = $oldPreference
                $PSNativeCommandUseErrorActionPreference = $oldNativePreference
            }
            $summary['nativeExitCode'] = $nativeCode
            $stderr = @($capture | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
            $raw = @($capture | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
            $rawText = $raw -join "`n"
            if ($nativeCode -ne 0) {
                $summary['diagnostic'] = Get-SafeProviderCode (($capture | ForEach-Object { [string]$_ }) -join "`n")
                throw 'REMOTE_READ_BLOCKED'
            }
            $summary.stage = 'REMOTE_JSON'
            try { $parsed = ConvertFrom-Json -InputObject $rawText -ErrorAction Stop }
            catch {
                $summary['diagnostic'] = 'REMOTE_JSON_INVALID'
                throw 'REMOTE_JSON_BLOCKED'
            }
            if (!$rawText.TrimStart().StartsWith('[') -or @($parsed).Count -ne 1 -or $parsed.success -ne $true -or $null -eq $parsed.results) {
                $summary['diagnostic'] = Get-SafeProviderCode ($rawText + "`n" + ($stderr -join "`n"))
                throw 'REMOTE_QUERY_FAILED'
            }
            $chunks.Add($rawText)
            $capture = $null; $stderr = $null; $raw = $null; $rawText = $null; $parsed = $null
            Write-Host ('D1_READ_OK {0}/{1}' -f $summary.chunkIndex,$summary.chunkTotal)
        }
        $summary.stage = 'COMPARE'
        $report = Join-Path $reportRoot 'D1_Match.json'
        ('[' + ($chunks -join ',') + ']') | & node (Join-Path $root 'migration\p07_restore_match.mjs') compare $plan $report
        $code = $LASTEXITCODE
        $raw = $null; $chunks.Clear()
        if (Test-Path -LiteralPath $report) {
            $summary.d1Match = (Get-Content -LiteralPath $report -Raw -Encoding UTF8 | ConvertFrom-Json).status
        } else { $summary.d1Match = 'BLOCKED' }
        if ($code -ne 0) { Write-Host 'D1 match needs review. No remote writes performed.' }
        if (!(Test-Path -LiteralPath $report)) { throw 'COMPARE_REPORT_MISSING' }
    } else { $summary.d1Match = 'NOT_REPEATED' }
    $summary.stage = 'SOURCE_CAPTURE'
    if ([string]::IsNullOrWhiteSpace($env:HR_MIGRATION_READONLY_TOKEN)) {
        $summary.sourceCapture = 'NOT_RUN_READONLY_GOOGLE_TOKEN_REQUIRED'
    } else {
        # Previously implemented independent two-capture collector. Never print or upload private JSON.
        & node (Join-Path $root 'migration\collect_source.mjs') (Join-Path $reportRoot 'PRIVATE_Source')
        if ($LASTEXITCODE -eq 0) { $summary.sourceCapture = 'TWO_CAPTURES_MATCHED_METADATA_ONLY' }
        else { $summary.sourceCapture = 'BLOCKED' }
    }
    $summary.stage = 'FINISHED'
} catch {
    # Do not disclose raw provider errors or source rows.
    $safeCodes = @('LOCAL_MATCH_PLAN_BLOCKED','QUERY_SHAPE_BLOCKED','REMOTE_READ_BLOCKED','REMOTE_JSON_BLOCKED','REMOTE_QUERY_FAILED','COMPARE_REPORT_MISSING')
    if ($safeCodes -contains $_.Exception.Message) { $summary.error = $_.Exception.Message }
    else { $summary.error = 'EVIDENCE_CHECK_BLOCKED'; $summary['exceptionType'] = $_.Exception.GetType().Name }
    if ($summary.d1Match -eq 'NOT_RUN') { $summary.d1Match = 'BLOCKED' }
} finally {
    if (Test-Path -LiteralPath $plan) { Remove-Item -LiteralPath $plan -Force }
    $raw = $null; $p = $null; $capture = $null; $stderr = $null; $rawText = $null; $parsed = $null
    if ($null -ne $chunks) { $chunks.Clear() }
    $json = $summary | ConvertTo-Json -Depth 5
    $json | Set-Content -LiteralPath (Join-Path $reportRoot 'Summary.json') -Encoding UTF8
    Write-Host $json
    Pop-Location
}
