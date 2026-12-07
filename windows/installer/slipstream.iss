; Installer of Slipstream VPN for Windows (Inno Setup 6).
;
; Built by tool/build_windows.ps1, which passes the defines below:
;   AppVersion  2.3.0
;   BuildDir    build\windows\x64\runner\Release  (the Flutter app)
;   ServiceExe  slipstream-service.exe            (the core, from slipstream-core)
;   WintunDll   wintun.dll                        (the signed driver DLL of wintun.net)
;   OutputDir   where the setup exe goes
;
; What it does that a plain copy would not (docs/windows.md, "F5"):
;  - the files go to Program Files: the service refuses to install from anywhere
;    a normal user could write, because it runs them as LocalSystem;
;  - the service is registered and started (`slipstream-service.exe install`) and
;    removed again on uninstall, together with its adapter and firewall rules;
;  - the app itself is started as the user who ran the setup, never elevated.

#ifndef AppVersion
  #error AppVersion is not defined (use tool/build_windows.ps1)
#endif
#ifndef BuildDir
  #error BuildDir is not defined (use tool/build_windows.ps1)
#endif
#ifndef ServiceExe
  #error ServiceExe is not defined (use tool/build_windows.ps1)
#endif
#ifndef WintunDll
  #error WintunDll is not defined (use tool/build_windows.ps1)
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

#define AppName "Slipstream VPN"
#define AppExe "slipstream.exe"
#define ServiceName "SlipstreamCore"

[Setup]
; Never change AppId: it is how an update finds the version it replaces.
AppId={{2FF6D587-A330-4423-9EBD-1C7448DA7F3E}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Slipstream
DefaultDirName={autopf}\Slipstream
DefaultGroupName=Slipstream
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=slipstream-windows-{#AppVersion}-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; The app lives in the tray and ignores a polite request to close; it is
; stopped by the code below instead.
CloseApplications=no
RestartApplications=no
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[CustomMessages]
english.ServiceInstallFailed=The Slipstream service could not be installed. Connecting will not work until it is: run "slipstream-service.exe install" as administrator from the program folder.
english.ServiceStartFailed=The Slipstream service was installed but did not start. It starts with Windows; restart the computer or start "Slipstream VPN Core" in Windows Services.
english.UnblockName=Unblock the internet (Slipstream)
english.UnblockComment=Removes the kill switch block left by a stopped Slipstream service
russian.UnblockName=Разблокировать интернет (Slipstream)
russian.UnblockComment=Снимает блокировку kill switch, оставшуюся от остановленной службы Slipstream
russian.ServiceInstallFailed=Не удалось установить службу Slipstream. Подключение не заработает, пока её нет: запустите от имени администратора «slipstream-service.exe install» из папки программы.
russian.ServiceStartFailed=Служба Slipstream установлена, но не запустилась. Она стартует вместе с Windows: перезагрузите компьютер или запустите «Slipstream VPN Core» в списке служб Windows.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#ServiceExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#WintunDll}"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Slipstream VPN"; Filename: "{app}\{#AppExe}"
Name: "{autoprograms}\{cm:UnblockName}"; Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -WindowStyle Hidden -Command ""Start-Process -FilePath '{app}\slipstream-service.exe' -ArgumentList release -Verb RunAs"""; Comment: "{cm:UnblockComment}"
Name: "{autodesktop}\Slipstream VPN"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
; As the user who started the setup (not as the administrator it asked for):
; the window must not run with rights it does not need.
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent runasoriginaluser

[UninstallDelete]
; The service's own folder: its copy of the geo files and its logs.
Type: filesandordirs; Name: "{commonappdata}\Slipstream"

[Code]
const
  ServiceExeName = 'slipstream-service.exe';
  AppExeName = 'slipstream.exe';

procedure StopApp();
var
  code: Integer;
begin
  // The app hides in the tray when its window is closed, so it has to be ended.
  // A proxy it leaves behind is put back by the next start of the app, or by
  // RestoreProxy when there will be none.
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /IM ' + AppExeName, '',
    SW_HIDE, ewWaitUntilTerminated, code);
end;

procedure RestoreProxy();
var
  exe: String;
  code: Integer;
begin
  // The app was ended with the system proxy possibly pointing at it. It reaches
  // the settings of the user the uninstaller runs as: a standard user who typed
  // another account's password keeps the proxy until it is switched off by hand.
  exe := ExpandConstant('{app}\') + AppExeName;
  if FileExists(exe) then
    Exec(exe, '--restore-proxy', '', SW_HIDE, ewWaitUntilTerminated, code);
end;

procedure RemoveService();
var
  exe: String;
  code: Integer;
begin
  // Stops the service, which takes its adapter and its firewall rules down.
  exe := ExpandConstant('{app}\') + ServiceExeName;
  if FileExists(exe) then
    Exec(exe, 'uninstall', '', SW_HIDE, ewWaitUntilTerminated, code);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  // An update: the files of the old version are in use until both are stopped.
  StopApp();
  RemoveService();
  Result := '';
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  code: Integer;
begin
  if CurStep = ssPostInstall then
  begin
    if (not Exec(ExpandConstant('{app}\') + ServiceExeName, 'install', '',
          SW_HIDE, ewWaitUntilTerminated, code)) or (code <> 0) then
      MsgBox(CustomMessage('ServiceInstallFailed'), mbError, MB_OK)
    else if (not Exec(ExpandConstant('{sys}\sc.exe'), 'start {#ServiceName}', '',
          SW_HIDE, ewWaitUntilTerminated, code)) or (code <> 0) then
      MsgBox(CustomMessage('ServiceStartFailed'), mbError, MB_OK);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
  begin
    StopApp();
    RemoveService();
    // After the service: while it lives, its session keeps the proxy.
    RestoreProxy();
  end;
end;
