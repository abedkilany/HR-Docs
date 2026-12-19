# Read-only DEV diagnostics. Requires existing Node, Wrangler and authenticated account.
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$config=Get-Content -LiteralPath (Join-Path $root 'wrangler.dev.json') -Raw | ConvertFrom-Json
$id='0ef4df2e-ae62-471e-babf-8c2e651de930'
if($config.name -cne 'ali-baba-hr-v050-dev' -or @($config.d1_databases).Count -ne 1 -or $config.d1_databases[0].database_id -cne $id -or $config.d1_databases[0].database_name -cne $config.name -or $config.d1_databases[0].binding -cne 'DB' -or $config.env){throw 'DEV identity mismatch; stop.'}
# Verify the exact query shipped with this checkpoint before running it remotely.
$sqlPath=Join-Path $root 'migration\target_probe.sql'
$expected='3e0ffe30790f0992f2901a9270f669921075d771a1d7d284b504a7e7702ca0a5'
if((Get-FileHash -Algorithm SHA256 -LiteralPath $sqlPath).Hash.ToLowerInvariant() -cne $expected){throw 'Probe SQL integrity mismatch; stop.'}
Push-Location $root
try {
  $env:WRANGLER_SEND_METRICS='false'
  [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
  $OutputEncoding = [Console]::OutputEncoding
  $sql = (Get-Content -LiteralPath $sqlPath -Raw -Encoding UTF8) -replace '\r?\n', ' '
  $output = & npx.cmd --yes wrangler@4.176.0 d1 execute $config.name --config (Join-Path $root 'wrangler.dev.json') --remote --json --command $sql
  if($LASTEXITCODE -ne 0){throw 'Wrangler read-only probe failed; no retry or installation.'}
  $path=Join-Path ([System.IO.Path]::GetTempPath()) ('HR_P07_probe_'+[guid]::NewGuid().ToString()+'.json')
  try {
    [System.IO.File]::WriteAllText($path,($output -join "`n"),[System.Text.UTF8Encoding]::new($false))
    & node (Join-Path $root 'migration\target_check.mjs') $path
    if($LASTEXITCODE -ne 0){throw 'Schema verification blocked; no changes applied.'}
  } finally {if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
} finally {Pop-Location}


