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

[Code]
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
      end else if ComparePackedVersion(OldVersion, NewVersion) < 0 then
        Result := SuppressibleMsgBox('Update Oyudent POS from ' + Installed + ' to {#AppVersion}?', mbConfirmation, MB_YESNO, IDYES) = IDYES;
    end;
end;
