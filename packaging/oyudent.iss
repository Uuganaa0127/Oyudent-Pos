[Setup]
AppId=Oyudent.POS.Desktop
AppName=Oyudent POS
AppVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\Oyudent POS
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\oyudent_pos.exe
OutputDir=..\build\installers
OutputBaseFilename=Oyudent-POS-{#AppVersion}-windows-x64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\windows\runner\resources\app_icon.ico
CloseApplications=yes
UsePreviousAppDir=yes
VersionInfoVersion={#AppVersion}.0
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#CRTRoot}\*.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Oyudent POS"; Filename: "{app}\oyudent_pos.exe"

Name: "{userdesktop}\Oyudent POS"; Filename: "{app}\oyudent_pos.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\oyudent_pos.exe"; WorkingDir: "{app}"; Flags: nowait; Check: IsPosUpdate

[Code]
function IsPosUpdate: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:POSUPDATE|0}') = '1');
end;

function OpenPosProcess(Access: LongWord; InheritHandle: Integer; ProcessId: LongWord): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForPos(ProcessHandle: THandle; Milliseconds: LongWord): LongWord;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function ClosePosHandle(ProcessHandle: THandle): Integer;
  external 'CloseHandle@kernel32.dll stdcall';

function PrepareToInstall(var NeedsRestart: Boolean): String;
var ProcessId: Integer; ProcessHandle: THandle;
begin
  Result := '';
  if not IsPosUpdate then Exit;
  ProcessId := StrToIntDef(ExpandConstant('{param:POSPID|0}'), 0);
  if ProcessId <= 0 then Exit;
  { SYNCHRONIZE only. The caller normally exits before Setup opens the handle. }
  ProcessHandle := OpenPosProcess($00100000, 0, ProcessId);
  if ProcessHandle = 0 then Exit;
  try
    if WaitForPos(ProcessHandle, 30000) <> 0 then
      Result := 'Oyudent POS is still running. Close it and try the update again.';
  finally
    ClosePosHandle(ProcessHandle);
  end;
end;

function InitializeSetup: Boolean;
var Installed: String; OldVersion, NewVersion: Int64;
begin
  Result := True;
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\Oyudent.POS.Desktop_is1', 'DisplayVersion', Installed) then
    if StrToVersion(Installed, OldVersion) and StrToVersion('{#AppVersion}', NewVersion) then
    begin
      if ComparePackedVersion(OldVersion, NewVersion) > 0 then
      begin
        SuppressibleMsgBox('A newer version of Oyudent POS is already installed (' + Installed + ').', mbInformation, MB_OK, IDOK);
        Result := False;
      end else if (ComparePackedVersion(OldVersion, NewVersion) < 0) and (not IsPosUpdate) then
        Result := SuppressibleMsgBox('Update Oyudent POS from ' + Installed + ' to {#AppVersion}?', mbConfirmation, MB_YESNO, IDYES) = IDYES;
    end;
end;
