param([ValidateSet('web','windows')][string]$Platform = 'web')
$ErrorActionPreference = 'Stop'
$root=$PSScriptRoot
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Flutter SDK not found.' }
$project=Join-Path $root "generated_p06_$Platform"
if (Test-Path $project) { throw "Generated folder exists. Rename it or extract a clean copy before rebuilding: $project" }
flutter create --platforms=$Platform --project-name ali_baba_hr_platform --no-pub $project
if ($LASTEXITCODE -ne 0) {throw 'Flutter create failed.'}
Copy-Item (Join-Path $root 'pubspec.yaml') $project -Force
New-Item -ItemType Directory -Force -Path (Join-Path $project 'assets'),(Join-Path $project 'test') | Out-Null
Copy-Item (Join-Path $root 'lib\*.dart') (Join-Path $project 'lib') -Force
Copy-Item (Join-Path $root 'assets\logo.png') (Join-Path $project 'assets') -Force
Remove-Item (Join-Path $project 'test\widget_test.dart') -ErrorAction SilentlyContinue
Copy-Item (Join-Path $root 'test\*.dart') (Join-Path $project 'test') -Force
if ($Platform -eq 'web') {
  & (Join-Path $root 'Prepare_Web_Fonts.ps1') -Project $project
  Copy-Item (Join-Path $root 'web_template\*') (Join-Path $project 'web') -Force
  Copy-Item (Join-Path $root 'web_icons\favicon.png') (Join-Path $project 'web') -Force
  Copy-Item (Join-Path $root 'web_icons\Icon-*.png') (Join-Path $project 'web\icons') -Force
} else {Copy-Item (Join-Path $root 'assets\app_icon.ico') (Join-Path $project 'windows\runner\resources\app_icon.ico') -Force}
Push-Location $project
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) {throw 'pub get failed.'}
  flutter analyze --no-pub --no-fatal-infos --fatal-warnings
  if ($LASTEXITCODE -ne 0) {throw 'Analyzer failed.'}
  flutter test --no-pub
  if ($LASTEXITCODE -ne 0) {throw 'Automated Flutter checks failed.'}
  if ($Platform -eq 'web') {
    $help=(flutter build web --help) -join "`n"
    $flags=@('--release','--no-pub','--base-href=/hr/','--no-web-resources-cdn')
    if ($help -match 'pwa-strategy') {$flags += '--pwa-strategy=none'}
    flutter build web @flags
    if ($LASTEXITCODE -ne 0) {throw 'Flutter web build failed.'}
    $release=Join-Path $project 'build\web'
    foreach($f in @('index.html','flutter_bootstrap.js','main.dart.js','assets\AssetManifest.bin','canvaskit\canvaskit.wasm')){if(-not(Test-Path (Join-Path $release $f) -PathType Leaf)){throw "Missing compiled asset: $f"}}
    $staging=Join-Path $root 'staged_assets\hr'
    if(Test-Path $staging){throw 'Existing staging folder: use clean extraction.'}
    New-Item -ItemType Directory -Path $staging -Force | Out-Null
    Copy-Item (Join-Path $release '*') $staging -Recurse -Force
    Write-Host "Flutter Web staged: $staging. NOT DEPLOYED." -ForegroundColor Green
  } else {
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
    $nativeSource = Join-Path $root 'native'
    $nativeBuild = Join-Path $root '.native-build\hr_session_vault'
    & $cmake -S $nativeSource -B $nativeBuild -G $generator -A x64 "-DCMAKE_GENERATOR_INSTANCE=$($vs.installationPath)"
    if ($LASTEXITCODE -ne 0) { throw 'Credential bridge configuration failed.' }
    & $cmake --build $nativeBuild --config Release
    if ($LASTEXITCODE -ne 0) { throw 'Credential bridge build failed.' }
    $vaultDll = Join-Path $nativeBuild 'out\hr_session_vault.dll'
    if (-not (Test-Path -LiteralPath $vaultDll)) { throw 'Credential bridge DLL missing.' }
    $check=Join-Path $project 'native_checks'
    New-Item -ItemType Directory -Path $check -Force | Out-Null
    Copy-Item (Join-Path $root 'native_checks\vault_check.dart') $check -Force
    $oldVaultDll=$env:ALI_BABA_VAULT_TEST_DLL
    try {
      $env:ALI_BABA_VAULT_TEST_DLL=$vaultDll
      flutter test --no-pub native_checks/vault_check.dart
      if ($LASTEXITCODE -ne 0) {throw 'Credential Manager roundtrip failed.'}
    } finally {$env:ALI_BABA_VAULT_TEST_DLL=$oldVaultDll}
    flutter build windows --release --no-pub
    if ($LASTEXITCODE -ne 0) {throw 'Windows build failed.'}
    $release=Join-Path $project 'build\windows\x64\runner\Release'
    if(-not(Test-Path (Join-Path $release 'ali_baba_hr_platform.exe'))){throw 'Windows executable missing.'}
    Copy-Item -LiteralPath $vaultDll -Destination (Join-Path $release 'hr_session_vault.dll') -Force
    $zip=Join-Path $root 'Ali_Baba_HR_V050_DEV_Windows_Portable.zip'
    Compress-Archive -Path (Join-Path $release '*') -DestinationPath $zip -Force
    Write-Host "Windows staged: $zip. NOT CONNECTED TO NEW BACKEND UNTIL DEV DEPLOY." -ForegroundColor Green
  }
} finally {Pop-Location}
