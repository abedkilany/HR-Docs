param(
    [switch]$Run,
    [switch]$DeferBrowserTests,
    [string]$AppWorkerHost = 'ali-baba-recruitment.alibabasupermarket13.workers.dev'
)
$ErrorActionPreference = 'Stop'
$src = $PSScriptRoot
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Flutter SDK not found on PATH.' }
if ($src -match '["''#!$^&*=|,;<>?]') { throw 'Move the project to a path without special characters.' }
if ($AppWorkerHost -notmatch '^[a-z0-9-]+\.alibabasupermarket13\.workers\.dev$') { throw 'AppWorkerHost must be the exact Cloudflare Workers host for this build.' }
# The same source files are used for Windows and Web. Generated runner folders are separate.
$project = Join-Path $src 'web_native_project'
if (-not (Test-Path (Join-Path $project 'web\index.html'))) {
    flutter create --platforms=web --project-name ali_baba_recruitment --no-pub $project
    if ($LASTEXITCODE -ne 0) { throw 'Web project generation failed.' }
}
Copy-Item (Join-Path $src 'pubspec.yaml') $project -Force
Copy-Item (Join-Path $src 'analysis_options.yaml') $project -Force
New-Item -ItemType Directory -Path (Join-Path $project 'assets'),(Join-Path $project 'assets\fonts'),(Join-Path $project 'test'),(Join-Path $project 'web\icons') -Force | Out-Null
Copy-Item (Join-Path $src 'lib\*.dart') (Join-Path $project 'lib') -Force
Copy-Item (Join-Path $src 'assets\logo.png') (Join-Path $project 'assets') -Force
Copy-Item (Join-Path $src 'assets\fonts\recruitment_arabic.ttf') (Join-Path $project 'assets\fonts') -Force
& (Join-Path $src 'Prepare_Web_Fonts.ps1') -Project $project
Copy-Item (Join-Path $src 'web_template\*') (Join-Path $project 'web') -Force
Copy-Item (Join-Path $src 'web_icons\favicon.png') (Join-Path $project 'web') -Force
Copy-Item (Join-Path $src 'web_icons\Icon-*.png') (Join-Path $project 'web\icons') -Force
$templateTest = Join-Path $project 'test\widget_test.dart'
if (Test-Path -LiteralPath $templateTest) {
    if ((Get-Content -LiteralPath $templateTest -Raw) -match 'MyApp\(') { Remove-Item -LiteralPath $templateTest }
}
Copy-Item (Join-Path $src 'test\*.dart') (Join-Path $project 'test') -Force
# Browser tests require a Chromium executable. Chrome preferred; Edge is the fallback.
$oldChrome = $env:CHROME_EXECUTABLE
if (-not $env:CHROME_EXECUTABLE) {
    $candidates = @(
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
        "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    )
    $browser = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $browser) { throw 'Chrome/Edge not found. Set CHROME_EXECUTABLE to a Chromium browser path.' }
    $env:CHROME_EXECUTABLE = $browser
}
Push-Location $project
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed.' }
    flutter analyze --no-pub --fatal-infos --fatal-warnings
    if ($LASTEXITCODE -ne 0) { throw 'Dart analysis failed.' }
    if ($DeferBrowserTests) {
        Write-Warning 'Browser tests DEFERRED (not passed), per owner approval.'
    } else {
        flutter test --no-pub --platform chrome --timeout 2m test/web_preview_test.dart test/form_file_picker_web_test.dart
        if ($LASTEXITCODE -ne 0) { throw 'Browser tests failed. No Web build produced.' }
    }
    # Deliberately avoid a caching service worker for this private HR application.
    $buildHelp = (flutter build web --help) -join "`n"
    $flags = @('--release','--no-pub','--no-web-resources-cdn',"--dart-define=HR_APP_WORKER_HOST=$AppWorkerHost")
    if ($buildHelp -match 'pwa-strategy') { $flags += '--pwa-strategy=none' }
    flutter build web @flags
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Web build failed.' }
    $release = Join-Path $project 'build\web'
    if (-not (Test-Path (Join-Path $release 'main.dart.js'))) { throw 'Web JavaScript bundle not found.' }
    $fontManifest = Get-Content -LiteralPath (Join-Path $release 'assets\FontManifest.json') -Raw | ConvertFrom-Json
    $arabicFamily = @($fontManifest | Where-Object { $_.family -eq 'NotoSansArabic' })
    if ($arabicFamily.Count -ne 1 -or @($arabicFamily[0].fonts).Count -ne 4) { throw 'Arabic font family missing from release manifest.' }
    foreach ($font in $arabicFamily[0].fonts) {
        if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $release 'assets') $font.asset) -PathType Leaf)) { throw "Missing compiled font asset: $($font.asset)" }
    }
    Write-Host 'Arabic font assets verified in release.' -ForegroundColor Green
    Write-Host "OAuth callback host: $AppWorkerHost/auth/callback"
    Write-Host "Web 0.4.3 acceptance build: $release"
    Write-Host 'Local launch remains disconnected. Deploy together with the matching V0.4.3 Worker.'
    if ($Run) {
        flutter run -d chrome --web-hostname localhost --web-port 3060 --release --no-pub
        if ($LASTEXITCODE -ne 0) { throw 'Web preview launch failed.' }
    }
} finally { Pop-Location; $env:CHROME_EXECUTABLE = $oldChrome }
