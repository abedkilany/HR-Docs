$ErrorActionPreference = 'Stop'
$root=$PSScriptRoot
$manifest=Join-Path $root 'SHA256SUMS.txt'
foreach($line in Get-Content -LiteralPath $manifest){
  if($line -notmatch '^([a-f0-9]{64})  (.+)$'){throw 'Invalid source manifest.'}
  $expected=$Matches[1];$relative=$Matches[2]
  $file=Join-Path $root $relative
  if(-not(Test-Path -LiteralPath $file -PathType Leaf)){throw "Missing source: $relative"}
  if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ine $expected){throw "Source hash mismatch: $relative"}
}
$source=(Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash
function OutputHash([string]$platform){
  if($platform -eq 'windows'){
    $zip=Join-Path $root 'Ali_Baba_HR_V050_DEV_Windows_Portable.zip'
    if(Test-Path -LiteralPath $zip -PathType Leaf){return (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash}
    return ''
  }
  $dir=Join-Path $root 'staged_assets\hr'
  if(-not(Test-Path -LiteralPath $dir -PathType Container)){return ''}
  $files=@(Get-ChildItem -LiteralPath $dir -Recurse -File | Sort-Object FullName)
  if($files.Count -eq 0){return ''}
  $lines=@(foreach($f in $files){(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash+'  '+$f.FullName.Substring($dir.Length+1)})
  $sha=[Security.Cryptography.SHA256]::Create()
  try{return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($lines -join "`n")))).Replace('-','')}finally{$sha.Dispose()}
}
foreach($platform in @('web','windows')){
  $marker=Join-Path $root ".p06-$platform-pass.json"
  $out=OutputHash $platform
  if(Test-Path -LiteralPath $marker){
    $m=Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
    if($out -and $m.source -eq $source -and $m.output -eq $out){Write-Host "PASS (resumed, output hashes verified): $platform" -ForegroundColor Green;continue}
  }
  $recovery=Join-Path $root ('_recovery\'+$platform+'-'+[Guid]::NewGuid().ToString('N'))
  $paths=@((Join-Path $root "generated_p06_$platform"),$marker)
  if($platform -eq 'web'){$paths+=Join-Path $root 'staged_assets\hr'}else{$paths+=Join-Path $root 'Ali_Baba_HR_V050_DEV_Windows_Portable.zip';$paths+=Join-Path $root '.native-build\hr_session_vault'}
  foreach($p in $paths){if(Test-Path -LiteralPath $p){New-Item -ItemType Directory -Force -Path $recovery | Out-Null;Move-Item -LiteralPath $p -Destination $recovery}}
  & (Join-Path $root 'Build_P06.ps1') -Platform $platform
  $out=OutputHash $platform
  if(-not $out){throw "Missing completed output: $platform"}
  @{source=$source;output=$out;platform=$platform} | ConvertTo-Json | Set-Content -LiteralPath $marker -Encoding UTF8
}
& (Join-Path $root 'Check_P06_Staging.ps1')
Write-Host 'P06 Flutter 06: Web and Windows staged. NOT DEPLOYED.' -ForegroundColor Green
