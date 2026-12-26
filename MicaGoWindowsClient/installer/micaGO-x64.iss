#ifndef SourceDir
  #error SourceDir must point to the staged x64 release directory.
#endif
#ifndef OutputDir
  #error OutputDir must point to the artifacts directory.
#endif
#ifndef AppVersion
  #error AppVersion must be supplied by build-installer-x64.ps1.
#endif

#define AppName "micaGO"
#define AppExeName "micaGO.App.exe"

[Setup]
AppId={{7B86472B-ACD1-4D93-9C64-4C29D9E0FB2E}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=micaGO
AppPublisherURL=https://github.com/cinmou/micaGO
AppSupportURL=https://github.com/cinmou/micaGO/issues
AppUpdatesURL=https://github.com/cinmou/micaGO/releases
DefaultDirName={autopf}\micaGO
DefaultGroupName=micaGO
DisableProgramGroupPage=yes
AllowNoIcons=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog commandline
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=micaGO-Setup-x64
SetupIconFile=..\src\micaGO.App\Assets\micaGO.ico
UninstallDisplayIcon={app}\{#AppExeName}
Compression=lzma2/max
SolidCompression=yes
#if VER >= 0x07000000
WizardStyle=modern dynamic windows11
#else
WizardStyle=modern
#endif
CloseApplications=force
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no
SetupLogging=yes
VersionInfoCompany=micaGO
VersionInfoDescription=micaGO Setup
VersionInfoProductName=micaGO
VersionInfoProductVersion={#AppVersion}
VersionInfoVersion={#AppVersion}.0

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "chinesetraditional"; MessagesFile: "compiler:Languages\ChineseTraditional.isl"

[CustomMessages]
english.ExitRunningApp=Exit micaGO before installing. If micaGO is in the system tray, right-click its icon and choose Exit. Then click Install again.
chinesesimplified.ExitRunningApp=请先退出 micaGO。如果应用在系统托盘中，请右键点击图标并选择退出，然后再次点击安装。
chinesetraditional.ExitRunningApp=請先結束 micaGO。如果應用程式在系統匣中，請以滑鼠右鍵點選圖示並選擇結束，然後再次點選安裝。

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\micaGO"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\micaGO"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,micaGO}"; Flags: nowait postinstall skipifsilent

[Code]
const
  EVENT_MODIFY_STATE = $0002;

function OpenEvent(dwDesiredAccess: DWORD; bInheritHandle: BOOL; lpName: string): THandle;
  external 'OpenEventW@kernel32.dll stdcall';
function SetEvent(hEvent: THandle): BOOL;
  external 'SetEvent@kernel32.dll stdcall';
function CloseHandle(hObject: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';

function IsAppProcessRunning: Boolean;
var
  Locator, Wmi, Processes: Variant;
begin
  Result := CheckForMutexes('micaGO.App.Running');
  if Result then
    Exit;
  try
    Locator := CreateOleObject('WbemScripting.SWbemLocator');
    Wmi := Locator.ConnectServer('.', 'root\CIMV2');
    Processes := Wmi.ExecQuery('SELECT ProcessId FROM Win32_Process WHERE Name = ''{#AppExeName}''');
    Result := Processes.Count > 0;
  except
    Log('Could not check for a running micaGO process: ' + GetExceptionMessage);
  end;
end;

function WaitForAppExit(TimeoutMs: Integer): Boolean;
var
  Elapsed: Integer;
begin
  Elapsed := 0;
  while IsAppProcessRunning and (Elapsed < TimeoutMs) do
  begin
    Sleep(100);
    Elapsed := Elapsed + 100;
  end;
  Result := not IsAppProcessRunning;
end;

procedure SignalGracefulShutdown;
var
  EventHandle: THandle;
begin
  EventHandle := OpenEvent(EVENT_MODIFY_STATE, False, 'Local\micaGO.App.Shutdown');
  if EventHandle <> 0 then
  begin
    Log('Signaling running micaGO instance to exit gracefully.');
    SetEvent(EventHandle);
    CloseHandle(EventHandle);
  end;
end;

function StopRunningApp: Boolean;
var
  ResultCode: Integer;
begin
  if not IsAppProcessRunning then
  begin
    Result := True;
    Exit;
  end;

  // 1. Ask newer micaGO instances (including tray-hidden ones) to exit cleanly.
  SignalGracefulShutdown;
  if WaitForAppExit(2500) then
  begin
    Result := True;
    Exit;
  end;

  // 2. Try standard WM_CLOSE for older instances without the shutdown event.
  Log('Attempting graceful taskkill for micaGO.');
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/IM {#AppExeName}', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  if WaitForAppExit(1500) then
  begin
    Result := True;
    Exit;
  end;

  // 3. Force-close instances that swallowed WM_CLOSE (e.g. older tray-hidden builds).
  Log('Force-closing running micaGO process before file replacement.');
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /IM {#AppExeName}', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := WaitForAppExit(3000);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not StopRunningApp then
  begin
    Log('micaGO is still running and could not be closed automatically.');
    Result := CustomMessage('ExitRunningApp');
  end;
end;

function InitializeUninstall(): Boolean;
begin
  Result := StopRunningApp;
  if not Result then
  begin
    Log('micaGO is still running during uninstall and could not be closed automatically.');
    SuppressibleMsgBox(CustomMessage('ExitRunningApp'), mbInformation, MB_OK, IDOK);
  end;
end;
