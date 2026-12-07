; Better AH companion setup (#382): one download that installs, upgrades and uninstalls the
; companion for the current user, without administrator rights.
;
; Build (the release workflow does this):
;   iscc /DAppVersion=0.3.0 /DBinDir=..\target\release /DOutDir=..\dist companion.iss
; Silent install: BetterAH-Companion-Setup.exe /VERYSILENT /TARGET="C:\...\BetterAH" [/NOTRAY]

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef BinDir
  #define BinDir "..\target\release"
#endif
#ifndef OutDir
  #define OutDir "..\dist"
#endif
#ifndef LogoDir
  #define LogoDir "..\..\assets\logo"
#endif

#define TaskName "Better AH sync"
#define TrayExe "better-ah-companion-tray.exe"
; The Better AH window (#391), opened from the tray.
#define AppExe "better-ah-companion-app.exe"
; HKCU Run value that starts the tray icon at logon.
#define RunKey "Software\Microsoft\Windows\CurrentVersion\Run"
#define RunValue "Better AH companion tray"

#if Ver < EncodeVer(6, 3, 0)
  #error Inno Setup 6.3 or later is needed (ExecAndCaptureOutput, x64compatible)
#endif

[Setup]
; Never change AppId: upgrades and the Installed apps entry are found by it.
AppId={{6B0C1D52-6E3A-4F0B-9C55-3B7A2F1E8D41}
AppName=Better AH companion
AppVersion={#AppVersion}
AppVerName=Better AH companion {#AppVersion}
AppPublisher=Better AH
AppPublisherURL=https://github.com/chsko/better-ah
UninstallDisplayName=Better AH companion
UninstallDisplayIcon={app}\better-ah.ico
SetupIconFile={#LogoDir}\better-ah.ico
VersionInfoVersion={#AppVersion}
PrivilegesRequired=lowest
DefaultDirName={localappdata}\better-ah-companion
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableWelcomePage=yes
DisableReadyPage=yes
UsePreviousAppDir=no
CloseApplications=yes
RestartApplications=no
OutputDir={#OutDir}
OutputBaseFilename=BetterAH-Companion-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupLogging=yes

[Messages]
SetupWindowTitle=Setup - Better AH companion {#AppVersion}
FinishedHeadingLabel=Sync is on

[Files]
Source: "{#BinDir}\better-ah-companion.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BinDir}\better-ah-companion-task.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BinDir}\{#TrayExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BinDir}\{#AppExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#LogoDir}\better-ah.ico"; DestDir: "{app}"; Flags: ignoreversion

[UninstallRun]
; Ask the tray icon to close (it removes itself from the tray), then make sure it is gone.
Filename: "{sys}\taskkill.exe"; Parameters: "/IM {#TrayExe}"; Flags: runhidden; RunOnceId: "CloseTray"
Filename: "{sys}\timeout.exe"; Parameters: "/T 2 /NOBREAK"; Flags: runhidden; RunOnceId: "WaitTray"
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM {#TrayExe}"; Flags: runhidden; RunOnceId: "KillTray"
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM {#AppExe}"; Flags: runhidden; RunOnceId: "KillApp"
Filename: "{sys}\schtasks.exe"; Parameters: "/End /TN ""{#TaskName}"""; Flags: runhidden; RunOnceId: "EndTask"
Filename: "{app}\better-ah-companion.exe"; Parameters: "uninstall"; Flags: runhidden; RunOnceId: "RemoveTask"

[UninstallDelete]
; task.xml and sync.log, which the companion writes itself.
Type: filesandordirs; Name: "{app}"

[Code]
var
  FolderPage: TInputDirWizardPage;
  TrayBox: TNewCheckBox;
  SyncOutput: String;

function HasParam(Name: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), Name) = 0 then Result := True;
end;

{ The tray icon is on unless switched off on the folder page, last time, or with /NOTRAY. }
function TrayWanted(): Boolean;
begin
  Result := TrayBox.Checked;
end;

{ The picked folder as a full path without a trailing backslash: a relative /TARGET= would
  otherwise be read from another folder by `install`, and a trailing \ would escape the closing
  quote of --target "...". }
function Target(): String;
begin
  Result := Trim(FolderPage.Values[0]);
  if Result <> '' then Result := RemoveBackslashUnlessRoot(ExpandFileName(Result));
end;

function HasToc(Dir: String): Boolean;
begin
  Result := (Dir <> '') and FileExists(AddBackslash(Dir) + 'BetterAH.toc');
end;

{ The folder to offer: /TARGET=, then last install's choice, then the usual places. }
function DefaultTarget(): String;
var
  Home, Wow: String;
begin
  Result := ExpandConstant('{param:TARGET|}');
  if Result <> '' then Exit;
  Result := GetPreviousData('Target', '');
  if HasToc(Result) then Exit;
  Home := ExpandConstant('{%USERPROFILE}\better-ah\BetterAH');
  Wow := ExpandConstant('{commonpf32}\World of Warcraft\_forever_\Interface\AddOns\BetterAH');
  if HasToc(Home) then Result := Home
  else if HasToc(Wow) then Result := Wow
  else if Result = '' then Result := Home;
end;

procedure InitializeWizard();
begin
  FolderPage := CreateInputDirPage(wpWelcome,
    'Where is your BetterAH addon?',
    'The companion keeps the sell times data in this folder up to date.',
    'Pick the BetterAH folder, the one that holds BetterAH.toc.' + #13#10#13#10 +
    'It syncs every hour at :45 and a minute after you log on. No administrator rights needed.',
    False, '');
  FolderPage.Add('');
  FolderPage.Values[0] := DefaultTarget();
  TrayBox := TNewCheckBox.Create(FolderPage);
  TrayBox.Parent := FolderPage.Surface;
  TrayBox.Top := FolderPage.Edits[0].Top + FolderPage.Edits[0].Height + ScaleY(24);
  TrayBox.Width := FolderPage.SurfaceWidth;
  TrayBox.Height := ScaleY(17);
  TrayBox.Caption := 'Show the Better AH icon in the tray, start it at logon';
  TrayBox.Checked := (GetPreviousData('Tray', '1') = '1') and not HasParam('/NOTRAY');
end;

{ Upgrades reuse the folder picked last time, as long as it still has the addon. }
function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (PageID = FolderPage.ID) and HasToc(GetPreviousData('Target', ''))
    and (ExpandConstant('{param:TARGET|}') = '');
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = FolderPage.ID) and not HasToc(Target()) then begin
    SuppressibleMsgBox(Target() + ' has no BetterAH.toc.' + #13#10#13#10 +
      'Pick the BetterAH folder inside your addon folder, for example ' +
      ExpandConstant('{%USERPROFILE}\better-ah\BetterAH') + '.', mbError, MB_OK, IDOK);
    Result := False;
  end;
end;

procedure RegisterPreviousData(PreviousDataKey: Integer);
begin
  SetPreviousData(PreviousDataKey, 'Target', Target());
  if TrayWanted() then SetPreviousData(PreviousDataKey, 'Tray', '1')
  else SetPreviousData(PreviousDataKey, 'Tray', '0');
end;

{ Stop a sync that is running, so its exe can be replaced. }
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  { A silent install with a wrong /TARGET= stops here, before anything is copied. }
  if not HasToc(Target()) then begin
    Result := Target() + ' has no BetterAH.toc. Pick the BetterAH addon folder.';
    Exit;
  end;
  Exec(ExpandConstant('{sys}\schtasks.exe'), '/End /TN "{#TaskName}"', '', SW_HIDE,
    ewWaitUntilTerminated, Code);
  { Close the tray icon politely (it removes itself), then for sure, so its exe can be replaced. }
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/IM {#TrayExe}', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(1500);
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM {#TrayExe}', '', SW_HIDE, ewWaitUntilTerminated, Code);
  { The Better AH window (#391) has nothing unsaved but its place, so it is simply closed. }
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM {#AppExe}', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Result := '';
end;

{ Runs `install`, which adds the scheduled task and runs the first sync. Returns '' or the error. }
function RunInstall(): String;
var
  Code, I: Integer;
  Output: TExecOutput;
begin
  Result := '';
  if not ExecAndCaptureOutput(ExpandConstant('{app}\better-ah-companion.exe'),
      'install --target "' + Target() + '"', ExpandConstant('{app}'), SW_HIDE,
      ewWaitUntilTerminated, Code, Output) then
    Result := SysErrorMessage(Code)
  else if Code <> 0 then begin
    for I := 0 to GetArrayLength(Output.StdErr) - 1 do
      Result := Result + Output.StdErr[I] + #13#10;
    for I := 0 to GetArrayLength(Output.StdOut) - 1 do
      Result := Result + Output.StdOut[I] + #13#10;
    if Result = '' then Result := 'exit code ' + IntToStr(Code);
  end;
end;

procedure StartTray();
var
  Code: Integer;
begin
  if TrayWanted() then begin
    RegWriteStringValue(HKCU, '{#RunKey}', '{#RunValue}', '"' + ExpandConstant('{app}\{#TrayExe}') + '"');
    Exec(ExpandConstant('{app}\{#TrayExe}'), '', ExpandConstant('{app}'), SW_SHOWNORMAL, ewNoWait, Code);
  end else
    RegDeleteValue(HKCU, '{#RunKey}', '{#RunValue}');
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Err: String;
begin
  if CurStep <> ssPostInstall then Exit;
  StartTray();
  repeat
    Err := RunInstall();
    if Err = '' then Exit;
    Log('install failed: ' + Err);
  until SuppressibleMsgBox('Couldn''t turn on the hourly sync:' + #13#10 + Err + #13#10 +
    'Click Retry, or Cancel to finish without it.', mbError, MB_RETRYCANCEL, IDCANCEL) <> IDRETRY;
  SyncOutput := Err;
end;

{ Silent installs must fail loudly, so scripts and CI see that the sync is not on. }
function GetCustomSetupExitCode(): Integer;
begin
  if SyncOutput <> '' then Result := 8 else Result := 0;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID <> wpFinished then Exit;
  if SyncOutput = '' then
    WizardForm.FinishedLabel.Caption :=
      'Better AH companion is installed and the first sync is running.' + #13#10#13#10 +
      'Type /reload in game to load the new data. From now on it syncs every hour at :45 ' +
      'and a minute after you log on.' + #13#10#13#10 +
      'Sync log: ' + ExpandConstant('{app}\sync.log') + #13#10 +
      'Remove it any time from Settings > Apps > Installed apps.'
  else begin
    WizardForm.FinishedHeadingLabel.Caption := 'Sync is not on';
    WizardForm.FinishedLabel.Caption :=
      'The companion is installed, but the hourly sync could not be turned on:' + #13#10 +
      SyncOutput + #13#10 + 'Run this setup again to retry.';
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    RegDeleteValue(HKCU, '{#RunKey}', '{#RunValue}');
end;
