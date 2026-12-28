param([switch]$SkipDependencyRefresh)
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$source = Join-Path $repo 'v0.4.3'
$testRoot = Join-Path $env:LOCALAPPDATA 'AliBabaRecruitment-HR-TEST'
$settingsPath = Join-Path $testRoot 'hr-test.settings.json'
if (-not (Test-Path -LiteralPath $settingsPath)) { throw "HR-TEST local settings are missing: $settingsPath" }
$settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
if ($settings.appWorkerOrigin -notmatch '^https://ali-baba-recruitment-hr-test\.[a-z0-9-]+\.workers\.dev$') { throw 'The app Worker URL is not the isolated HR-TEST Worker.' }
if ($settings.credentialTarget -notmatch '^AliBabaRecruitment/GoogleOAuth/HR-TEST-') { throw 'The Windows credential target must be an HR-TEST-only target.' }
foreach ($id in @($settings.appSourceSpreadsheetId, $settings.appRecordsSpreadsheetId)) { if ($id -notmatch '^[A-Za-z0-9_-]{20,}$') { throw 'HR-TEST spreadsheet configuration is missing or invalid.' } }
if (-not (Test-Path -LiteralPath $settings.desktopOAuthJson)) { throw 'The HR-TEST Desktop OAuth JSON was not found.' }

$runtimeRoot = 'V:\Projects\HR_Docs\HR-TEST-runtime'
$project = Join-Path $runtimeRoot 'windows-debug-project'
$profile = Join-Path $testRoot 'windows-debug-profile-uat-clean'
$flutterTemp = Join-Path $runtimeRoot 'temp'
New-Item -ItemType Directory -Path $runtimeRoot -Force | Out-Null
New-Item -ItemType Directory -Path $flutterTemp -Force | Out-Null
$env:TEMP = $flutterTemp
$env:TMP = $flutterTemp
$statePath = Join-Path $profile 'cloud-state.json'
if (Test-Path -LiteralPath $statePath) {
    $savedState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    if (@($savedState.pending).Count -gt 0) {
        throw 'The HR-TEST profile contains pending changes. Refusing to upload them.'
    }
}
New-Item -ItemType Directory -Path $profile -Force | Out-Null
$profileOAuth = Join-Path $profile 'oauth-client.json'
if (-not (Test-Path -LiteralPath $profileOAuth)) { Copy-Item -LiteralPath $settings.desktopOAuthJson -Destination $profileOAuth }

if (-not (Test-Path -LiteralPath (Join-Path $project 'windows\CMakeLists.txt'))) {
    flutter create --platforms=windows --project-name ali_baba_recruitment_hr_test --no-pub $project
    if ($LASTEXITCODE -ne 0) { throw 'Isolated Windows debug project creation failed.' }
}
Copy-Item -LiteralPath (Join-Path $source 'pubspec.yaml') -Destination $project -Force
Copy-Item -LiteralPath (Join-Path $source 'pubspec.lock') -Destination $project -Force
Copy-Item -Path (Join-Path $source 'lib\*.dart') -Destination (Join-Path $project 'lib') -Force
New-Item -ItemType Directory -Path (Join-Path $project 'assets') -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $source 'assets\logo.png') -Destination (Join-Path $project 'assets') -Force
Copy-Item -Path (Join-Path $source 'test\*.dart') -Destination (Join-Path $project 'test') -Force

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio CMake tools are required to build the secure Windows session vault.' }
$vsJson = (& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.CMake.Project -format json) -join "`n"
if ($LASTEXITCODE -ne 0 -or -not $vsJson) { throw 'Visual Studio C++/CMake components were not found.' }
$vs = @($vsJson | ConvertFrom-Json) | Select-Object -First 1
$major = ([version]$vs.installationVersion).Major
switch ($major) {
    17 { $generator = 'Visual Studio 17 2022' }
    18 { $generator = 'Visual Studio 18 2026' }
    default { throw "Unsupported Visual Studio version: $major" }
}
$cmake = Join-Path $vs.installationPath 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
if (-not (Test-Path -LiteralPath $cmake)) { throw 'Visual Studio CMake executable was not found.' }
$nativeBuild = Join-Path $testRoot 'native-build'
& $cmake -S (Join-Path $source 'native') -B $nativeBuild -G $generator -A x64 "-DCMAKE_GENERATOR_INSTANCE=$($vs.installationPath)"
if ($LASTEXITCODE -ne 0) { throw 'HR-TEST secure session vault configuration failed.' }
& $cmake --build $nativeBuild --config Release
if ($LASTEXITCODE -ne 0) { throw 'HR-TEST secure session vault build failed.' }
$vaultDll = Join-Path $nativeBuild 'out\hr_session_vault.dll'
if (-not (Test-Path -LiteralPath $vaultDll)) { throw 'HR-TEST secure session vault DLL is missing.' }

$cmakeList = Join-Path $project 'windows\runner\CMakeLists.txt'
$parentCmakeList = Join-Path $project 'windows\CMakeLists.txt'
$parentText = Get-Content -LiteralPath $parentCmakeList -Raw
$parentText = [regex]::Replace($parentText, '(?s)\r?\n# HR-TEST secure session vault\r?\nadd_custom_command\(TARGET \$\{BINARY_NAME\} POST_BUILD.*?\r?\n\)', '')
Set-Content -LiteralPath $parentCmakeList -Value $parentText -NoNewline
$cmakeText = Get-Content -LiteralPath $cmakeList -Raw
if ($cmakeText -notmatch 'HR-TEST secure session vault') {
    $hook = @'

# HR-TEST secure session vault
add_custom_command(TARGET ${BINARY_NAME} POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_if_different "@@VAULT_DLL@@" "$<TARGET_FILE_DIR:${BINARY_NAME}>/hr_session_vault.dll"
)
'@.Replace('@@VAULT_DLL@@', $vaultDll.Replace('\', '/'))
    Add-Content -LiteralPath $cmakeList -Value $hook
}

Push-Location $project
try {
    # A fresh isolated project has no package configuration or generated plugin
    # files yet. Always initialize that first; --no-pub is safe only afterwards.
    if (-not $SkipDependencyRefresh -or -not (Test-Path -LiteralPath (Join-Path $project '.dart_tool\package_config.json'))) {
        flutter pub get
        if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency setup failed.' }
    }
    $defines = @(
        "--dart-define=HR_FORMS_WINDOWS_DEBUG=true",
        "--dart-define=HR_FORMS_ENABLED=true",
        "--dart-define=HR_FORMS_API_ORIGIN=$($settings.appWorkerOrigin)",
        "--dart-define=HR_FORMS_PUBLIC_ORIGIN=$($settings.appWorkerOrigin)",
        "--dart-define=HR_LOCAL_PROFILE=$profile",
        "--dart-define=HR_WINDOWS_CREDENTIAL_TARGET=$($settings.credentialTarget)",
        "--dart-define=HR_SOURCE_SPREADSHEET_ID=$($settings.appSourceSpreadsheetId)",
        "--dart-define=HR_RECORDS_SPREADSHEET_ID=$($settings.appRecordsSpreadsheetId)",
        '--dart-define=HR_APPLICATION_TITLE=Ali Baba Recruitment HR-TEST'
    )
    flutter run -d windows --no-pub @defines
    if ($LASTEXITCODE -ne 0) { throw 'The HR-TEST Windows Debug app exited with an error.' }
} finally { Pop-Location }
