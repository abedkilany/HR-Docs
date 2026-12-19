# Read-only Google attachment verification. No D1 writes, source mutation, deployment or install.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$backup = 'V:\Projects\HR_Docs\P07_Backup_20261218_003514'
if (!(Test-Path -LiteralPath $backup -PathType Container)) { throw 'BACKUP_DIRECTORY_MISSING' }
if (!(Get-Command node -ErrorAction SilentlyContinue)) { throw 'NODE_REQUIRED' }
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [Console]::OutputEncoding
$env:NODE_NO_WARNINGS = '1'
$secret = Read-Host 'Paste Google Access Token (read-only)' -AsSecureString
$ptr = [IntPtr]::Zero
$code = 2
try {
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    $env:HR_MIGRATION_READONLY_TOKEN = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    & node (Join-Path $root 'migration\p07_bulk.mjs') $backup
    $code = $LASTEXITCODE
} finally {
    Remove-Item Env:HR_MIGRATION_READONLY_TOKEN -ErrorAction SilentlyContinue
    if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    $secret.Dispose()
}
if ($code -ne 0) { Write-Host 'P07 remains blocked. Keep the private output for review and resume.' }
exit $code
