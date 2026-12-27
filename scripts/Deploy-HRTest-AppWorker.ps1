$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$settingsPath = Join-Path $env:LOCALAPPDATA 'AliBabaRecruitment-HR-TEST\hr-test.settings.json'
$config = Join-Path $repo 'wrangler.app-hr-test.jsonc'
$assets = Join-Path $repo 'v0.4.3\web_native_project\build\web'
if (-not (Test-Path -LiteralPath $settingsPath)) { throw 'HR-TEST local settings are missing.' }
if (-not (Test-Path -LiteralPath (Join-Path $assets 'main.dart.js'))) { throw 'Build the Web assets before deploying the HR-TEST App Worker.' }
$settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
if ($settings.appWorkerOrigin -notmatch '^https://ali-baba-recruitment-hr-test\.[a-z0-9-]+\.workers\.dev$') { throw 'Refusing to deploy to a non-HR-TEST Worker.' }
if (-not (Select-String -LiteralPath $config -Pattern 'ali-baba-recruitment-hr-test' -Quiet)) { throw 'App Worker config is not scoped to HR-TEST.' }

$native = @'
using System;
using System.Runtime.InteropServices;
namespace SafeWinCredDeploy {
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct Credential { public UInt32 Flags,Type; public IntPtr TargetName,Comment; public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten; public UInt32 CredentialBlobSize; public IntPtr CredentialBlob; public UInt32 Persist,AttributeCount; public IntPtr Attributes,TargetAlias,UserName; }
 public static class Native { [DllImport("advapi32.dll",EntryPoint="CredReadW",CharSet=CharSet.Unicode,SetLastError=true)] public static extern bool CredRead(string target,UInt32 type,UInt32 flags,out IntPtr credential); [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr credential); }
}
'@
Add-Type -TypeDefinition $native
function Read-LocalTestCredential([string]$target) {
    $pointer = [IntPtr]::Zero
    if (-not [SafeWinCredDeploy.Native]::CredRead($target, 1, 0, [ref]$pointer)) { throw 'A required HR-TEST Credential Manager target is unavailable.' }
    try {
        $credential = [Runtime.InteropServices.Marshal]::PtrToStructure($pointer, [type][SafeWinCredDeploy.Credential])
        $bytes = New-Object byte[] $credential.CredentialBlobSize
        [Runtime.InteropServices.Marshal]::Copy($credential.CredentialBlob, $bytes, 0, $bytes.Length)
        try { return [Text.Encoding]::UTF8.GetString($bytes) }
        finally { [Array]::Clear($bytes, 0, $bytes.Length) }
    } finally { [SafeWinCredDeploy.Native]::CredFree($pointer) }
}
function Set-HRTestSecret([string]$name, [string]$value) {
    if ([string]::IsNullOrWhiteSpace($value)) { throw "Required HR-TEST secret is empty: $name" }
    $output = @($value | npx --yes wrangler@4 secret put $name --config $config)
    if ($LASTEXITCODE -ne 0 -or (($output -join "`n") -notmatch 'Success')) { throw "Could not set HR-TEST secret $name." }
}

$client = Get-Content -LiteralPath $settings.desktopOAuthJson -Raw | ConvertFrom-Json
if (-not $client.installed.client_id -or -not $client.installed.client_secret) { throw 'Expected the existing Desktop HR-TEST OAuth client.' }
$saved = Read-LocalTestCredential $settings.credentialTarget | ConvertFrom-Json
if ($saved.client -ne $client.installed.client_id -or -not $saved.refresh) { throw 'HR-TEST refresh token does not match the Desktop OAuth client.' }
$formsHmac = Read-LocalTestCredential $settings.formsHmacTarget
try {
    $hmacObject = ConvertFrom-Json -InputObject $formsHmac -ErrorAction Stop
    if ($hmacObject.secret) { $formsHmac = [string]$hmacObject.secret }
    elseif ($hmacObject.value) { $formsHmac = [string]$hmacObject.value }
} catch { }
if ($formsHmac.Length -lt 32) { throw 'HR-TEST Forms HMAC key is missing or too short.' }

$token = Invoke-RestMethod -Method Post -Uri 'https://oauth2.googleapis.com/token' -ContentType 'application/x-www-form-urlencoded' -Body @{ grant_type='refresh_token'; client_id=$client.installed.client_id; client_secret=$client.installed.client_secret; refresh_token=$saved.refresh }
$googleHeaders = @{ Authorization = 'Bearer ' + $token.access_token }
$user = Invoke-RestMethod -Method Get -Uri 'https://www.googleapis.com/drive/v3/about?fields=user(displayName,emailAddress,permissionId,me)' -Headers $googleHeaders
if (-not $user.user.me -or -not $user.user.emailAddress) { throw 'The HR-TEST Google account could not be verified.' }
$appSource = Invoke-RestMethod -Method Get -Uri ('https://www.googleapis.com/drive/v3/files/' + $settings.appSourceSpreadsheetId + '?fields=id,name,mimeType,parents') -Headers $googleHeaders
$formsDatabase = Invoke-RestMethod -Method Get -Uri ('https://www.googleapis.com/drive/v3/files/' + $settings.formsSpreadsheetId + '?fields=id,name,mimeType,parents') -Headers $googleHeaders
$applicants = Invoke-RestMethod -Method Get -Uri ('https://www.googleapis.com/drive/v3/files/' + $settings.applicantsFolderId + '?fields=id,name,mimeType,parents') -Headers $googleHeaders
foreach ($file in @($appSource, $formsDatabase, $applicants)) {
    if (-not ($file.parents -contains $settings.hrTestParentFolderId)) { throw 'A configured resource is outside the isolated HR-TEST folder.' }
}
if ($appSource.mimeType -ne 'application/vnd.google-apps.spreadsheet' -or $formsDatabase.mimeType -ne 'application/vnd.google-apps.spreadsheet' -or $applicants.mimeType -ne 'application/vnd.google-apps.folder') { throw 'HR-TEST Drive resource types do not match the configuration.' }

$sessionBytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
try { $rng.GetBytes($sessionBytes); $sessionKey = [Convert]::ToBase64String($sessionBytes) }
finally { [Array]::Clear($sessionBytes, 0, $sessionBytes.Length); $rng.Dispose() }
$secrets = [ordered]@{
    GOOGLE_CLIENT_ID = [string]$client.installed.client_id
    GOOGLE_CLIENT_SECRET = [string]$client.installed.client_secret
    HR_SOURCE_SPREADSHEET_ID = [string]$settings.appSourceSpreadsheetId
    HR_RECORDS_SPREADSHEET_ID = [string]$settings.appRecordsSpreadsheetId
    SESSION_KEY = $sessionKey
    GOOGLE_OAUTH_CLIENT_ID = [string]$client.installed.client_id
    GOOGLE_OAUTH_CLIENT_SECRET = [string]$client.installed.client_secret
    GOOGLE_OAUTH_REFRESH_TOKEN = [string]$saved.refresh
    HR_FORMS_APPLICANTS_FOLDER_ID = [string]$settings.applicantsFolderId
    HR_FORMS_DATABASE_SPREADSHEET_ID = [string]$settings.formsSpreadsheetId
    HR_FORMS_HMAC_SECRET = [string]$formsHmac
    HR_FORMS_WINDOWS_STAFF_EMAIL = [string]$user.user.emailAddress
}
foreach ($entry in $secrets.GetEnumerator()) { Set-HRTestSecret $entry.Key $entry.Value }

$deployment = @(& npx --yes wrangler@4 deploy --config $config)
if ($LASTEXITCODE -ne 0) { throw 'HR-TEST App Worker deployment failed.' }
if (($deployment -join "`n") -notmatch [regex]::Escape($settings.appWorkerOrigin)) { throw 'Worker deployment completed without confirming the expected HR-TEST URL.' }

$response = Invoke-RestMethod -Method Get -Uri ($settings.appWorkerOrigin + '/auth/session') -Headers @{ 'X-HR-Request'='1' }
if ($response.connected -ne $false) { throw 'Unexpected initial App Worker session state.' }
[PSCustomObject]@{ worker='HR-TEST'; deployment='PASS'; account_and_sheets_scope='PASS'; drive_parent_isolation='PASS'; secrets_uploaded=$secrets.Count; secret_values_printed=$false; health='PASS' } | ConvertTo-Json -Compress
$secrets.Clear(); $client=$null; $saved=$null; $token=$null; $user=$null; $googleHeaders=$null; $formsHmac=$null; $sessionKey=$null
