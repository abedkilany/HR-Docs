[CmdletBinding()]
param(
    [switch]$Deploy,
    [switch]$OpenApproval
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$configPath = Join-Path $repo 'wrangler.dev.json'
$backupPaths = @(
    'V:\Projects\HR_Docs\P07_Local_Recovery_20261218_174225\DEV_After_P07_Continuation.sql',
    'C:\Users\abedkilany.ALIBABA\P07_Local_Recovery_20261218_194500\DEV_After_P07_Continuation.sql'
)
$expectedBackupSha256 = 'B063D358D56C5320C8C94250E8288130668A270686E91FF383E36ADDA21128A4'
$expectedWorker = 'ali-baba-hr-v050-dev'
$expectedDatabase = 'ali-baba-hr-v050-dev'
$expectedDatabaseId = '0ef4df2e-ae62-471e-babf-8c2e651de930'
$expectedPlanSha256 = '1d162f93e05dbe3e134cdc9ab3c244010080c44da823ab0d796e9a3f1dcd0975'
$approvalUrl = 'https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev/staff/p07/drive'

if ($OpenApproval -and -not $Deploy) {
    throw 'OpenApproval requires Deploy in this run.'
}

$config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
if ($config.name -ne $expectedWorker -or $config.d1_databases.Count -ne 1 -or
    $config.d1_databases[0].database_name -ne $expectedDatabase -or
    $config.d1_databases[0].database_id -ne $expectedDatabaseId) {
    throw 'DEV configuration does not match the approved P07 DEV target.'
}

foreach ($relativePath in @(
    'cloudflare\p07_activation.mjs',
    'cloudflare\p07_owner_mapping.mjs',
    'migration\p07_owner_mapping_check.mjs',
    'cloudflare\p07_drive_approval.mjs',
    'cloudflare\p07_drive_pipeline.mjs',
    'migration\p07_activation_schema.sql',
    'staged_assets\hr\index.html',
    'staged_assets\hr\main.dart.js'
)) {
    if (-not (Test-Path -LiteralPath (Join-Path $repo $relativePath) -PathType Leaf)) {
        throw "Required P07 deployment artifact is missing: $relativePath"
    }
}

$backupHashes = foreach ($path in $backupPaths) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Local restore point is missing: $path"
    }
    (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}
if ($backupHashes[0] -ne $expectedBackupSha256 -or $backupHashes[1] -ne $expectedBackupSha256) {
    throw 'The two local restore point copies do not match the recorded SHA-256.'
}

# Verify the approved source census and eligibility against the pinned local restore.
# Only aggregate status is printed; no private rows are exported.
$nodeCommand = Get-Command 'node' -ErrorAction Stop
& $nodeCommand.Source (Join-Path $repo 'migration\p07_owner_mapping_check.mjs') $backupPaths[0]
if ($LASTEXITCODE -ne 0) {
    throw 'P07 owner mapping preflight failed. Do not deploy or approve Drive.'
}

$wranglerCommand = Get-Command 'wrangler.cmd' -ErrorAction SilentlyContinue
if (-not $wranglerCommand) { $wranglerCommand = Get-Command 'wrangler' -ErrorAction SilentlyContinue }
$npxCommand = Get-Command 'npx.cmd' -ErrorAction SilentlyContinue
if (-not $npxCommand) { $npxCommand = Get-Command 'npx' -ErrorAction SilentlyContinue }
if (-not $wranglerCommand -and -not $npxCommand) {
    throw 'Node.js/npx or Wrangler is required. Install the free Wrangler CLI, then rerun.'
}

function Invoke-P07Wrangler {
    param([Parameter(Mandatory)][string[]]$Arguments)

    if ($wranglerCommand) {
        $output = & $wranglerCommand.Source @Arguments 2>&1
    } else {
        $output = & $npxCommand.Source --yes wrangler@4.176.0 @Arguments 2>&1
    }
    $exitCode = $LASTEXITCODE
    foreach ($line in $output) { Write-Host $line }
    if ($exitCode -ne 0) { throw "Wrangler exited with code $exitCode." }
    return ($output -join "`n")
}

Push-Location $repo
try {
    $sql = "SELECT CASE WHEN EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='p07_drive_plan') AND EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='p07_drive_run') AND EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='p07_activation_state') AND (SELECT COUNT(*) FROM p07_drive_plan)=356 AND (SELECT plan_sha256 FROM p07_drive_run WHERE id=1)='$expectedPlanSha256' AND (((SELECT state FROM p07_drive_run WHERE id=1) IN ('awaiting_owner','running','complete')) OR ((SELECT state FROM p07_drive_run WHERE id=1)='blocked' AND (SELECT error_code FROM p07_drive_run WHERE id=1)='SOURCE_ACCESS_SCOPE_REQUIRED' AND (SELECT folder_id FROM p07_drive_run WHERE id=1) IS NOT NULL)) AND (SELECT plan_sha256 FROM p07_activation_state WHERE id=1)='$expectedPlanSha256' AND (SELECT state FROM p07_activation_state WHERE id=1) IN ('awaiting_upload','complete') THEN 'P07_D1_SCHEMA_READY' ELSE 'P07_D1_SCHEMA_BLOCKED' END AS status;"
    $probe = Invoke-P07Wrangler -Arguments @('d1', 'execute', $expectedDatabase, '--remote', '--command', $sql, '--config', $configPath)
    if ($probe -notmatch 'P07_D1_SCHEMA_READY') {
        throw 'DEV D1 P07 preflight did not report P07_D1_SCHEMA_READY.'
    }

    Write-Host 'P07 DEV D1 preflight passed; schema was only read.'
    [void](Invoke-P07Wrangler -Arguments @('deploy', '--dry-run', '--config', $configPath))
    Write-Host 'P07 DEV dry run passed.'

    if ($Deploy) {
        [void](Invoke-P07Wrangler -Arguments @('deploy', '--config', $configPath))
        $checks = @(
            @{ Path = '/hr/'; Status = 200 },
            @{ Path = '/hr/main.dart.js'; Status = 200 },
            @{ Path = '/api/v1/history/excel'; Status = 401 },
            @{ Path = '/staff/p07/drive'; Status = 401 },
            @{ Path = '/staff/p07/drive/runner.js'; Status = 401 },
            @{ Path = '/staff/p07/drive/reconnect'; Status = 405 },
            @{ Path = '/staff/p07/drive/account-confirm'; Status = 405 },
            @{ Path = '/staff/p07/drive/prepare'; Status = 405 },
            @{ Path = '/staff/p07/drive/run'; Status = 405 }
            @{ Path = '/staff/p07/drive/resume'; Status = 405 }
        )
        foreach ($check in $checks) {
            $status = 0
            try {
                $response = Invoke-WebRequest -Uri ($approvalUrl -replace '/staff/p07/drive$', $check.Path) `
                    -Method Get -UseBasicParsing -TimeoutSec 30
                $status = [int]$response.StatusCode
            } catch {
                if ($_.Exception.Response) {
                    $status = [int]$_.Exception.Response.StatusCode
                } else {
                    throw
                }
            }
            if ($status -ne $check.Status) {
                throw "DEV endpoint $($check.Path) returned HTTP $status; expected $($check.Status)."
            }
            Write-Host "HTTP $status $($check.Path)"
        }
        Write-Host 'P07 DEV deployment and route verification passed.'
        if ($OpenApproval) { Start-Process $approvalUrl }
    } else {
        Write-Host 'Dry-run only. Add -Deploy to publish to the fixed DEV target.'
    }
} finally {
    Pop-Location
}
