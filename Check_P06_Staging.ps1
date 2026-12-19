$ErrorActionPreference = 'Stop'
$root=$PSScriptRoot
$config=Get-Content -LiteralPath (Join-Path $root 'wrangler.dev.json') -Raw | ConvertFrom-Json
if($config.name -cne 'ali-baba-hr-v050-dev' -or $config.main -cne 'cloudflare/worker.mjs' -or @($config.d1_databases).Count -ne 1 -or $config.d1_databases[0].database_id -cne '0ef4df2e-ae62-471e-babf-8c2e651de930' -or $config.d1_databases[0].binding -cne 'DB'){throw 'DEV config identity mismatch; stop.'}
if($config.assets.directory -cne './staged_assets' -or $config.assets.binding -cne 'ASSETS' -or $config.assets.run_worker_first -ne $true -or $config.assets.html_handling -cne 'none' -or $config.assets.not_found_handling -cne 'none' -or $config.keep_vars -ne $true){throw 'Unexpected asset or variable configuration; stop.'}
$assets=Join-Path $root 'staged_assets'
foreach($file in @('hr\index.html','hr\main.dart.js','hr\flutter_bootstrap.js','hr\assets\AssetManifest.bin','hr\canvaskit\canvaskit.wasm')){if(-not(Test-Path -LiteralPath (Join-Path $assets $file) -PathType Leaf)){throw "Missing staged file: $file"}}
$files=@(Get-ChildItem -LiteralPath $assets -Recurse -File -Force)
if($files.Count -gt 20000){throw 'Staging exceeds conservative 20,000-file ceiling; do not deploy.'}
$oversized=@($files | Where-Object {$_.Length -gt 25MB})
if($oversized.Count -gt 0){$oversized | Select-Object Name,Length | Format-Table;throw 'Staging exceeds conservative 25 MiB per-file ceiling; do not deploy.'}
if(-not(Test-Path -LiteralPath (Join-Path $root 'Ali_Baba_HR_V050_DEV_Windows_Portable.zip') -PathType Leaf)){throw 'Windows portable artifact missing.'}
Write-Host "PASS: local DEV staging identity; $($files.Count) assets; file-size ceiling checked. NOT DEPLOYED." -ForegroundColor Green
Write-Host 'Account free-tier quotas, hosted CSP/PDF, bindings, OAuth, and public gate still require separately authorized DEV verification. No network calls performed.'
