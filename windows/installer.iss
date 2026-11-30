; TurkBot — Inno Setup installer (Windows)
; The installer bundles the Microsoft Edge WebView2 bootstrapper and
; installs the WebView2 Evergreen Runtime when the PC does not have
; it — without WebView2 the in-app browser cannot open at all.
; The bootstrapper (MicrosoftEdgeWebView2RuntimeInstallerX64.exe) is
; downloaded by CI (see .github/workflows/windows.yml) or by
; windows/build-windows.ps1 before running ISCC; ISCC fails clearly
; if the file is missing.
[Setup]
AppName=TurkBot
AppVersion=0.1.0
AppId={{62C80506-4E5E-4590-A333-F227742F28CE}}
PrivilegesRequired=lowest
DefaultDirName={autopf}\TurkBot
DefaultGroupName=TurkBot
OutputBaseFilename=TurkBot-Setup-0.1.0
Compression=lzma
SolidCompression=yes
[Files]
Source: "..\android\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs
Source: "MicrosoftEdgeWebView2RuntimeInstallerX64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall
[Icons]
Name: "{group}\TurkBot"; Filename: "{app}\aref_ai_hub.exe"
Name: "{autodesktop}\TurkBot"; Filename: "{app}\aref_ai_hub.exe"
[Run]
Filename: "{tmp}\MicrosoftEdgeWebView2RuntimeInstallerX64.exe"; Parameters: "/silent /install"; StatusMsg: "Installing Microsoft Edge WebView2 Runtime..."; Flags: waituntilterminated; Check: not IsWebView2Installed()
Filename: "{app}\aref_ai_hub.exe"; Description: "Run TurkBot"; Flags: postinstall nowait
[Code]
function IsWebView2Installed(): Boolean;
begin
  Result := RegKeyExists(HKEY_LOCAL_MACHINE, 'SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}');
  if not Result then
    Result := RegKeyExists(HKEY_LOCAL_MACHINE, 'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}');
end;
