# Builds BetterAH-Companion-Setup.exe with Inno Setup (#382), installing Inno Setup if needed.
# Usage: build-setup.ps1 -Version 0.3.0 -BinDir <folder with both exes> -OutDir <folder>
param(
  [Parameter(Mandatory)] [string] $Version,
  [Parameter(Mandatory)] [string] $BinDir,
  [Parameter(Mandatory)] [string] $OutDir
)
$ErrorActionPreference = 'Stop'
# ISCC reads relative paths from the script's folder, so make them absolute here.
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
# companion.iss refuses Inno Setup older than 6.3 itself.
function Find-Iscc {
  $cmd = Get-Command iscc -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  Get-ChildItem "${env:ProgramFiles(x86)}\Inno Setup *\ISCC.exe", "$env:ProgramFiles\Inno Setup *\ISCC.exe" -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
$iscc = Find-Iscc
if (-not $iscc) {
  choco install innosetup -y --no-progress
  if ($LASTEXITCODE -ne 0) { throw 'installing Inno Setup failed' }
  $iscc = Find-Iscc
  if (-not $iscc) { throw 'ISCC.exe not found after installing Inno Setup' }
}
& $iscc "/DAppVersion=$Version" "/DBinDir=$((Resolve-Path $BinDir).Path)" "/DOutDir=$OutDir" (Join-Path $PSScriptRoot 'companion.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC exited $LASTEXITCODE" }
