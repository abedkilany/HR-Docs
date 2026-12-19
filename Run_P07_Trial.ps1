# Windows PowerShell 5.1/7. Local trial by default. -ApplyDev explicitly imports archive tables to pinned DEV only.
param([switch]$ApplyDev, [switch]$ReuseVerifiedTrial)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$backup = 'V:\Projects\HR_Docs\P07_Backup_20261218_003514'
$out = Join-Path $backup 'Trial_d88be561a45f40bf'
$config = Join-Path $root 'wrangler.dev.json'
$tool = Join-Path $root 'migration\p07_trial.mjs'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [Console]::OutputEncoding
$env:NODE_NO_WARNINGS = '1'
function Invoke-PrivateWrangler([string[]]$Arguments) {
    $old = $ErrorActionPreference
    $oldNative = $PSNativeCommandUseErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $PSNativeCommandUseErrorActionPreference = $false
        $all = @(& npx.cmd --yes wrangler@4.176.0 @Arguments 2>&1)
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old; $PSNativeCommandUseErrorActionPreference = $oldNative }
    $text = (@($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n")
    if ($code -ne 0) {
        # Private provider errors may contain PII or signed URLs. Never echo them.
        throw ('WRANGLER_FAILED_EXIT_' + $code)
    }
    return $text
}
Push-Location $root
try {
    if ($ReuseVerifiedTrial) {
        if (!$ApplyDev) { throw 'REUSE_REQUIRES_APPLYDEV' }
        $cached = Get-Content -LiteralPath (Join-Path $out 'summary.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cached.localTrial -ne 'PASS' -or $cached.mode -ne 'DEV_ARCHIVE_ONLY' -or $cached.batches -ne 8 -or $cached.planSha256 -ne '70eb784df3cbcc3dd93f73a2b0aeb382b05c99a9f8d07326fe590ca55d504ac7' -or $cached.sqlSha256 -ne 'd80218e835d69137fad5fb148d139b8d9d7246de89c15dea0be9732101bc232f') { throw 'VERIFIED_TRIAL_MISMATCH' }
        Write-Host 'REUSING_VERIFIED_LOCAL_TRIAL'
    } else {
        & node $tool prepare $backup
        if ($LASTEXITCODE -ne 0) { throw 'LOCAL_TRIAL_BLOCKED' }
    }
    if (!$ApplyDev) { Write-Host 'LOCAL_TRIAL_ONLY: DEV not changed.'; return }
    $summary = Get-Content -LiteralPath (Join-Path $out 'summary.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $sql = Join-Path $out 'PRIVATE_trial.sql'
    if ((Get-FileHash -LiteralPath $sql -Algorithm SHA256).Hash.ToLowerInvariant() -ne $summary.sqlSha256) { throw 'TRIAL_SQL_HASH_CHANGED' }
    $parsedBatches = Get-Content -LiteralPath (Join-Path $out 'batches.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $batches = @($parsedBatches)
    if ($batches.Count -ne $summary.batches -or $batches.Count -lt 1) { throw 'BATCH_MANIFEST_INVALID' }
    Write-Host ('BATCH_MANIFEST_COUNT: ' + $batches.Count)
    $total = 0L
    for ($i=0; $i -lt $batches.Count; $i++) {
        $b = $batches[$i]
        if ($b.name -ne ('PRIVATE_batch_{0:D5}.sql' -f ($i+1))) { throw 'BATCH_NAME_INVALID' }
        $path = Join-Path $out $b.name
        if ((Get-Item -LiteralPath $path).Length -ne $b.bytes -or $b.bytes -gt 8000000 -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $b.sha256) { throw 'BATCH_HASH_CHANGED' }
        $total += [long]$b.bytes
    }
    if ($total -ne (Get-Item -LiteralPath $sql).Length) { throw 'BATCH_TOTAL_MISMATCH' }
    $hasher = [System.Security.Cryptography.SHA256]::Create()
    try {
        foreach ($b in $batches) {
            $bytes = [IO.File]::ReadAllBytes((Join-Path $out $b.name))
            $null = $hasher.TransformBlock($bytes, 0, $bytes.Length, $bytes, 0)
        }
        $null = $hasher.TransformFinalBlock([byte[]]@(), 0, 0)
        if ([BitConverter]::ToString($hasher.Hash).Replace('-', '').ToLowerInvariant() -ne $summary.sqlSha256) { throw 'BATCH_CONCAT_HASH_MISMATCH' }
    } finally { $hasher.Dispose() }
    $info = Invoke-PrivateWrangler @('d1','info','ali-baba-hr-v050-dev','--config',$config,'--json') | ConvertFrom-Json
    if ($info.uuid -ne '0ef4df2e-ae62-471e-babf-8c2e651de930' -or $info.name -ne 'ali-baba-hr-v050-dev') { throw 'DEV_IDENTITY_MISMATCH' }
    if ([long]$info.database_size + 3 * (Get-Item -LiteralPath $sql).Length -gt 450000000) { throw 'DEV_STORAGE_LIMIT' }
    $baseArgs = @('d1','execute','ali-baba-hr-v050-dev','--config',$config,'--remote')
    $exists = Invoke-PrivateWrangler ($baseArgs + @('--json','--command',"SELECT COUNT(*) AS n FROM sqlite_schema WHERE name GLOB 'p07_trial_*';")) | ConvertFrom-Json
    if (@($exists).Count -ne 1 -or $exists[0].success -ne $true -or @($exists[0].results).Count -ne 1 -or $null -eq $exists[0].results[0].n) { throw 'DEV_SCHEMA_PROBE_FAILED' }
    $n = [int]$exists[0].results[0].n
    if ($n -eq 0) {
        Write-Host 'DEV_ARCHIVE_IMPORT_STARTED (five additive tables only)'
        foreach ($b in $batches) {
            Write-Host ('DEV_IMPORT_BATCH: ' + $b.name)
            $null = Invoke-PrivateWrangler ($baseArgs + @('--file',(Join-Path $out $b.name),'--yes'))
        }
        Write-Host 'DEV_ARCHIVE_IMPORT_RETURNED'
    } elseif ($n -eq 5) { Write-Host 'DEV_ARCHIVE_EXISTS: verifying only, no duplicate import; incomplete import will stop.' }
    else { throw 'DEV_ARCHIVE_PARTIAL_OR_CONFLICT' }
    $query = (Get-Content -LiteralPath (Join-Path $out 'verify.sql') -Raw -Encoding UTF8).Trim()
    $result = Invoke-PrivateWrangler ($baseArgs + @('--json','--command',$query))
    $resultFile = Join-Path $out ('dev_result_' + [guid]::NewGuid().ToString('N') + '.json')
    [IO.File]::WriteAllText($resultFile,$result,[Text.UTF8Encoding]::new($false))
    & node $tool verify $backup $resultFile
    if ($LASTEXITCODE -ne 0) { throw 'DEV_RECONCILIATION_BLOCKED' }
} finally { Pop-Location }
