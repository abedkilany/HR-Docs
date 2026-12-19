param([Parameter(Mandatory=$true)][string]$Project)
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'assets\fonts'
$target = Join-Path $Project 'assets\fonts'
$expected = @{
  'ElMessiri-Regular.ttf' = '0C2600C072AE6CC679A3A018AE14FD438489EFEBA4722CD2D71094997F31BB2C'
  'ElMessiri-Medium.ttf' = '1B09569E98A2CCB70466E8AE998518BA52D36DBA0BAE382BF8078526E4B75A79'
  'ElMessiri-SemiBold.ttf' = 'BC4EF48D29B10E929FD95A5E279D5B39B54E235FFA31F24F33FE69D68784C11F'
  'ElMessiri-Bold.ttf' = 'AD3AE6BBB8B50D85D9923B7636ECA8133C454AD8F8B7E8EBE350865EAD425621'
}
New-Item -ItemType Directory -Force -Path $target | Out-Null
foreach ($name in $expected.Keys) {
  $file = Join-Path $source $name
  if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $expected[$name]) { throw "Font checksum mismatch: $name" }
  Copy-Item -LiteralPath $file -Destination (Join-Path $target $name) -Force
}
Copy-Item -LiteralPath (Join-Path $source 'OFL.txt') -Destination (Join-Path $target 'OFL.txt') -Force
Write-Host 'Bundled El Messiri fonts verified and copied locally.'
