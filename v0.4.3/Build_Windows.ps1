$ErrorActionPreference = 'Stop'
$src = $PSScriptRoot
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Flutter SDK not found on PATH.' }
if ($src -match '["''#!$^&*=|,;<>?]') { throw 'Move the project to a path without special characters.' }
# Keep the previous WebView build available for rollback. Do not change its source or Google files.
$project = Join-Path $src 'windows_native_project'
if (-not (Test-Path (Join-Path $project 'windows\CMakeLists.txt'))) {
    flutter create --platforms=windows --project-name ali_baba_recruitment --no-pub $project
    if ($LASTEXITCODE -ne 0) { throw 'Windows project generation failed.' }
}
# Install the approved application icon in Flutter's Windows runner resource folder.
$iconSource = Join-Path $src 'assets\app_icon.ico'
$iconTarget = Join-Path $project 'windows\runner\resources\app_icon.ico'
if (-not (Test-Path -LiteralPath $iconSource)) { throw 'Application icon missing from source package.' }
if (-not (Test-Path -LiteralPath (Split-Path -Parent $iconTarget))) { throw 'Flutter runner resource folder missing.' }
Copy-Item -LiteralPath $iconSource -Destination $iconTarget -Force
if ((Get-FileHash -LiteralPath $iconSource -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $iconTarget -Algorithm SHA256).Hash) { throw 'Application icon copy verification failed.' }
Copy-Item (Join-Path $src 'pubspec.yaml') $project -Force
New-Item -ItemType Directory -Path (Join-Path $project 'assets'),(Join-Path $project 'assets\fonts'),(Join-Path $project 'test') -Force | Out-Null
Copy-Item (Join-Path $src 'lib\*.dart') (Join-Path $project 'lib') -Force
Copy-Item (Join-Path $src 'assets\logo.png') (Join-Path $project 'assets') -Force
Copy-Item (Join-Path $src 'assets\fonts\recruitment_arabic.ttf') (Join-Path $project 'assets\fonts') -Force
$templateTest = Join-Path $project 'test\widget_test.dart'
if (Test-Path -LiteralPath $templateTest) {
    if ((Get-Content -LiteralPath $templateTest -Raw) -match 'MyApp\(') { Remove-Item -LiteralPath $templateTest }
}
Copy-Item (Join-Path $src 'test\*.dart') (Join-Path $project 'test') -Force
Push-Location $project
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed.' }
    flutter analyze --no-pub --fatal-infos --fatal-warnings
    if ($LASTEXITCODE -ne 0) { throw 'Dart analysis failed.' }
    # Build a small native credential bridge with the same VS installation Flutter uses.
    # It captures GetLastError in C++ before crossing back into Dart.
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio locator not found.' }
    $vsJson = (& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.CMake.Project -format json) -join "`n"
    if ($LASTEXITCODE -ne 0 -or -not $vsJson) { throw 'Cannot locate Visual Studio C++ and CMake.' }
    $vs = @($vsJson | ConvertFrom-Json) | Select-Object -First 1
    if (-not $vs -or -not $vs.installationPath) { throw 'Visual Studio C++ and CMake are required (the same components used by Flutter Windows).' }
    $cmake = Join-Path $vs.installationPath 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
    if (-not (Test-Path -LiteralPath $cmake)) { throw 'Visual Studio CMake not found.' }
    $major = ([version]$vs.installationVersion).Major
    switch ($major) {
        17 { $generator = 'Visual Studio 17 2022' }
        18 { $generator = 'Visual Studio 18 2026' }
        default { throw "Unsupported Visual Studio version for credential bridge: $major" }
    }
    $nativeSource = Join-Path $src 'native'
    $nativeBuild = Join-Path $src '.native-build\hr_session_vault'
    & $cmake -S $nativeSource -B $nativeBuild -G $generator -A x64 "-DCMAKE_GENERATOR_INSTANCE=$($vs.installationPath)"
    if ($LASTEXITCODE -ne 0) { throw 'Credential bridge configuration failed.' }
    & $cmake --build $nativeBuild --config Release
    if ($LASTEXITCODE -ne 0) { throw 'Credential bridge build failed.' }
    $vaultDll = Join-Path $nativeBuild 'out\hr_session_vault.dll'
    if (-not (Test-Path -LiteralPath $vaultDll)) { throw 'Credential bridge DLL missing.' }
    $oldVaultDll = $env:ALI_BABA_VAULT_TEST_DLL
    try {
        $env:ALI_BABA_VAULT_TEST_DLL = $vaultDll
        flutter test --no-pub test/model_test.dart test/interaction_test.dart test/session_test.dart test/trash_test.dart test/audit_test.dart test/web_preview_test.dart
        if ($LASTEXITCODE -ne 0) { throw 'Native interaction or model tests failed. No release produced.' }
    } finally { $env:ALI_BABA_VAULT_TEST_DLL = $oldVaultDll }
    flutter build windows --release --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Windows release build failed.' }
    $release = Join-Path $project 'build\windows\x64\runner\Release'
    if (-not (Test-Path (Join-Path $release 'ali_baba_recruitment.exe'))) { throw 'Release executable not found.' }
    Copy-Item -LiteralPath $vaultDll -Destination (Join-Path $release 'hr_session_vault.dll') -Force
    $zip = Join-Path $src 'Ali_Baba_Recruitment_Windows_0.4.5.zip'
    Compress-Archive -Path (Join-Path $release '*') -DestinationPath $zip -Force
    Write-Host "Release executable: $release\ali_baba_recruitment.exe"
    Write-Host "Portable Windows package: $zip"
} finally { Pop-Location }
