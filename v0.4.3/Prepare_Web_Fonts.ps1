param([Parameter(Mandatory=$true)][string]$Project)
$ErrorActionPreference = 'Stop'
# The verified upstream OFL release is downloaded on the build PC, never at runtime.
$uri = 'https://github.com/notofonts/arabic/releases/download/NotoSansArabic-v2.012/NotoSansArabic-v2.012.zip'
$sha = '65bceb5106ca17e8e0b4660bacec4d362afd56e0251e71fedf83f76dfe9f4abe'
$cache = Join-Path $Project '.dart_tool\hr-font-source'
New-Item -ItemType Directory -Path $cache -Force | Out-Null
$zip = Join-Path $cache 'NotoSansArabic-v2.012.zip'
if (-not (Test-Path -LiteralPath $zip) -or (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $sha) {
    Write-Host 'Downloading Noto Sans Arabic v2.012 from the official release...'
    Invoke-WebRequest -Uri $uri -OutFile $zip -UseBasicParsing -TimeoutSec 300
}
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $sha) { throw 'Arabic font archive checksum mismatch. Build stopped.' }
$dir = Join-Path $Project 'assets\fonts'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::OpenRead($zip)
try {
    foreach ($weight in @('Regular','Medium','SemiBold','Bold')) {
        $name = "NotoSansArabic-$weight.ttf"
        $entry = @($archive.Entries | Where-Object { $_.FullName -eq "NotoSansArabic/hinted/ttf/$name" })
        if ($entry.Count -ne 1) { throw "Missing upstream font: $name" }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry[0], (Join-Path $dir $name), $true)
    }
    $license = $archive.GetEntry('OFL.txt')
    if ($null -eq $license) { throw 'Upstream font license is missing.' }
    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($license,(Join-Path $dir 'NotoSansArabic-OFL.txt'),$true)
} finally { $archive.Dispose() }
# Generated Web pubspec only: the root/Windows pubspec stays unchanged.
$pub = Join-Path $Project 'pubspec.yaml'
$yaml = Get-Content -LiteralPath $pub -Raw
if ($yaml -notmatch '(?m)^    - assets/logo\.png\s*$' -or $yaml -match '(?m)^  fonts:') { throw 'Unexpected Web pubspec layout.' }
$yaml = $yaml.TrimEnd() + "`r`n" + @'
    - assets/fonts/NotoSansArabic-OFL.txt
  fonts:
    - family: NotoSansArabic
      fonts:
        - asset: assets/fonts/NotoSansArabic-Regular.ttf
          weight: 400
        - asset: assets/fonts/NotoSansArabic-Medium.ttf
          weight: 500
        - asset: assets/fonts/NotoSansArabic-SemiBold.ttf
          weight: 600
        - asset: assets/fonts/NotoSansArabic-Bold.ttf
          weight: 700
'@ + "`r`n"
[System.IO.File]::WriteAllText($pub,$yaml,(New-Object System.Text.UTF8Encoding($false)))
Write-Host 'Arabic fonts prepared for Web only; archive SHA256 verified.' -ForegroundColor Green
