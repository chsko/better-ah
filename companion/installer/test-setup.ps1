# Silent install, upgrade and uninstall of the built setup on a Windows runner (#382).
# Usage: test-setup.ps1 <path to BetterAH-Companion-Setup.exe>
param([Parameter(Mandatory)] [string] $Setup)
$ErrorActionPreference = 'Stop'

$task = 'Better AH sync'
$app = Join-Path $env:LOCALAPPDATA 'better-ah-companion'
$addon = Join-Path $env:RUNNER_TEMP 'Better AH addon\BetterAH'
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6B0C1D52-6E3A-4F0B-9C55-3B7A2F1E8D41}_is1'
# Start clean: an earlier step may have run `install` by hand on this runner.
schtasks /Delete /TN $task /F 2>$null | Out-Null
Remove-Item -Recurse -Force $app -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $addon | Out-Null
New-Item -ItemType File -Force (Join-Path $addon 'BetterAH.toc') | Out-Null

$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$runValue = 'Better AH companion tray'

# WaitForExit, not Start-Process -Wait: that also waits for the tray icon the setup starts.
function Run-Setup([string[]] $Arguments) {
  $p = Start-Process $Setup -ArgumentList (@('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') + $Arguments) -PassThru
  $p.WaitForExit()
  return $p.ExitCode
}
function Tray-Count { @(Get-Process better-ah-companion-tray -ErrorAction SilentlyContinue).Count }
function Run-Value { (Get-ItemProperty $runKey -ErrorAction SilentlyContinue).$runValue }
function Task-Xml { (schtasks /Query /TN $task /XML) -join "`n" }

Write-Host '--- a folder without BetterAH.toc is refused'
$code = Run-Setup @("/TARGET=`"$env:RUNNER_TEMP`"")
if ($code -eq 0) { throw 'setup accepted a folder without BetterAH.toc' }
if (Test-Path (Join-Path $app 'better-ah-companion.exe')) { throw 'refused setup still copied files' }

Write-Host '--- install'
# A trailing backslash must not break the quoted --target the setup passes on.
$code = Run-Setup @("/TARGET=`"$addon\`"", "/LOG=`"$env:RUNNER_TEMP\setup-install.log`"")
if ($code -ne 0) { Get-Content "$env:RUNNER_TEMP\setup-install.log"; throw "install exited $code" }
foreach ($f in 'better-ah-companion.exe', 'better-ah-companion-task.exe', 'better-ah-companion-tray.exe', 'better-ah-companion-app.exe', 'better-ah.ico', 'unins000.exe') {
  if (-not (Test-Path (Join-Path $app $f))) { throw "missing $f" }
}
if (-not ((Task-Xml) -like "*$addon*")) { throw 'task does not sync the chosen folder' }
$entry = Get-ItemProperty $uninstallKey
if ($entry.DisplayName -ne 'Better AH companion') { throw "Installed apps entry: $($entry.DisplayName)" }
if (-not ((Run-Value) -like '*better-ah-companion-tray.exe*')) { throw 'tray icon does not start at logon' }
Start-Sleep -Seconds 2
if ((Tray-Count) -ne 1) { throw "expected 1 tray icon process, found $(Tray-Count)" }

Write-Host '--- upgrade reuses the folder'
# Delete the task, so the check below proves the upgrade added it again.
schtasks /Delete /TN $task /F | Out-Null
$code = Run-Setup @("/LOG=`"$env:RUNNER_TEMP\setup-upgrade.log`"")
if ($code -ne 0) { Get-Content "$env:RUNNER_TEMP\setup-upgrade.log"; throw "upgrade exited $code" }
if (-not ((Task-Xml) -like "*$addon*")) { throw 'upgrade lost the chosen folder' }
if (Test-Path (Join-Path $app 'unins001.exe')) { throw 'upgrade added a second uninstaller' }
Start-Sleep -Seconds 2
if ((Tray-Count) -ne 1) { throw "after upgrade: expected 1 tray icon process, found $(Tray-Count)" }

Write-Host '--- /NOTRAY turns the tray icon off'
$code = Run-Setup @('/NOTRAY')
if ($code -ne 0) { throw "upgrade with /NOTRAY exited $code" }
if (Run-Value) { throw '/NOTRAY left the tray icon starting at logon' }
if ((Tray-Count) -ne 0) { throw '/NOTRAY left the tray icon running' }

Write-Host '--- an upgrade keeps the tray icon off'
$code = Run-Setup @()
if ($code -ne 0) { throw "upgrade exited $code" }
if (Run-Value) { throw 'upgrade forgot that the tray icon is off' }
Start-Sleep -Seconds 2
if ((Tray-Count) -ne 0) { throw 'upgrade started the tray icon although it is off' }

Write-Host '--- the tray icon closes when asked politely, as the setup asks first'
Start-Process (Join-Path $app 'better-ah-companion-tray.exe')
Start-Sleep -Seconds 2
if ((Tray-Count) -ne 1) { throw 'the tray icon did not start' }
taskkill /IM better-ah-companion-tray.exe | Out-Null
if ($LASTEXITCODE -ne 0) { throw "taskkill exited $LASTEXITCODE" }
$deadline = (Get-Date).AddSeconds(5)
while ((Tray-Count) -ne 0 -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 250 }
if ((Tray-Count) -ne 0) { throw 'the tray icon ignored a polite close' }

Write-Host '--- uninstall'
# Run the tray icon by hand, so the test sees the uninstaller close it.
Start-Process (Join-Path $app 'better-ah-companion-tray.exe')
Start-Sleep -Seconds 2
if ((Tray-Count) -ne 1) { throw 'the tray icon did not start' }
# The uninstaller re-launches itself from a temp copy and returns at once, so wait for it.
$p = Start-Process (Join-Path $app 'unins000.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES' -PassThru
$p.WaitForExit()
if ($p.ExitCode -ne 0) { throw "uninstaller exited $($p.ExitCode)" }
$deadline = (Get-Date).AddSeconds(90)
while (((Test-Path $app) -or (Test-Path $uninstallKey)) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 2 }
if (Test-Path $app) { Get-ChildItem $app; throw 'uninstall left the app folder' }
schtasks /Query /TN $task 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) { throw 'uninstall left the task' }
if (Test-Path $uninstallKey) { throw 'uninstall left the Installed apps entry' }
if (-not (Test-Path (Join-Path $addon 'BetterAH.toc'))) { throw 'uninstall touched the addon folder' }
if (Run-Value) { throw 'uninstall left the tray icon starting at logon' }
if ((Tray-Count) -ne 0) { throw 'uninstall left the tray icon running' }
Write-Host 'setup test passed'
exit 0
