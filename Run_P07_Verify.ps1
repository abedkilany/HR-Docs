$ErrorActionPreference = 'Stop'
$backup = 'V:\Projects\HR_Docs\P07_Backup_20261218_003514'
$pre = Join-Path $backup 'D1_PreMigration_20261218_153901.sql'
$trial = Join-Path $backup 'Trial_d88be561a45f40bf\PRIVATE_trial.sql'
$config = Join-Path $PSScriptRoot 'wrangler.dev.json'
$post = Join-Path $backup ('D1_PostMigration_' + [guid]::NewGuid().ToString('N') + '.sql')
foreach ($p in @($pre,$trial,$config)) { if (!(Test-Path -LiteralPath $p -PathType Leaf)) { throw 'REQUIRED_FILE_MISSING' } }
$old = $ErrorActionPreference
try {
 $ErrorActionPreference = 'Continue'
 $infoRaw = @(& npx.cmd --yes wrangler@4.176.0 d1 info ali-baba-hr-v050-dev --config $config --json 2>&1)
 if ($LASTEXITCODE -ne 0) { throw 'DEV_INFO_FAILED' }
 $info = ($infoRaw | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n" | ConvertFrom-Json
 if ($info.uuid -ne '0ef4df2e-ae62-471e-babf-8c2e651de930' -or $info.name -ne 'ali-baba-hr-v050-dev') { throw 'DEV_IDENTITY_MISMATCH' }
 Write-Host 'DEV_IDENTITY: PASS; exporting (temporary query downtime possible)'
 $null = @(& npx.cmd --yes wrangler@4.176.0 d1 export ali-baba-hr-v050-dev --remote --config $config --output $post --yes 2>&1)
 if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $post -PathType Leaf)) { throw 'POST_EXPORT_FAILED' }
} finally { $ErrorActionPreference = $old }
Write-Host 'POST_EXPORT: PASS'
Write-Host ('PRE_SHA256: ' + (Get-FileHash -LiteralPath $pre -Algorithm SHA256).Hash)
Write-Host ('POST_SHA256: ' + (Get-FileHash -LiteralPath $post -Algorithm SHA256).Hash)
& node (Join-Path $PSScriptRoot 'migration\p07_verify_export.mjs') $pre $post $trial
if ($LASTEXITCODE -ne 0) { throw 'P07_VERIFY_BLOCKED' }
