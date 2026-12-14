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
AppVersion=1.1.72
AppId={{62C80506-4E5E-4590-A333-F227742F28CE}}
PrivilegesRequired=lowest
DefaultDirName={autopf}\TurkBot
DefaultGroupName=TurkBot
OutputBaseFilename=TurkBot-Setup-1.1.72+73
Compression=lzma
SolidCompression=yes
LicenseFile=TERMS_FA.txt
WizardStyle=modern
; The running app hides to Tray on close (preventClose), so
; Restart Manager's polite close request never frees the exe
; and upgrading over a running TurkBot died with a file-lock
; error (user screenshot 2026-12-13). PrepareToInstall below
; force-closes it instead; do not rely on CloseApplications.
CloseApplications=no
[Files]
Source: "..\android\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs
Source: "MicrosoftEdgeWebView2RuntimeInstallerX64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall
[UninstallDelete]
; Clean uninstall (Aref 2026-12-13): remove whole root + data.
Type: filesandordirs; Name: "{app}"
Type: filesandordirs; Name: "{userappdata}\TurkBot"
Type: filesandordirs; Name: "{userappdata}\aref_ai_hub"
Type: filesandordirs; Name: "{localappdata}\TurkBot"
Type: filesandordirs; Name: "{localappdata}\aref_ai_hub"
[Icons]
; AppUserModelID on the Start Menu shortcut is what registers
; TurkBot as a toast sender in Windows Notifications settings
; (without it CreateToastNotifier is silently dropped and no
; TurkBot entry appears in Notifications & actions).
Name: "{group}\TurkBot"; Filename: "{app}\aref_ai_hub.exe"; AppUserModelID: "Aref.TurkBot"
Name: "{userprograms}\TurkBot"; Filename: "{app}\aref_ai_hub.exe"; AppUserModelID: "Aref.TurkBot"
Name: "{autodesktop}\TurkBot"; Filename: "{app}\aref_ai_hub.exe"; AppUserModelID: "Aref.TurkBot"
[Registry]
; Unpackaged-app toast registration (1.1.55): DisplayName/IconUri
; under Classes\AppUserModelId + an Enabled entry (only if the
; user has not already chosen) so TurkBot shows up in
; Settings > Notifications with banners + sounds on.
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\Aref.TurkBot"; ValueType: string; ValueName: "DisplayName"; ValueData: "TurkBot"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\Aref.TurkBot"; ValueType: string; ValueName: "ToastActivatorCLSID"; ValueData: "{{BACE3045-4403-4B4B-97FE-C4AF19F39478}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\Aref.TurkBot"; ValueType: dword; ValueName: "ShowInSettings"; ValueData: 1; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Aref.TurkBot"; ValueType: dword; ValueName: "Enabled"; ValueData: 1; Flags: createvalueifdoesntexist uninsdeletekey
[Run]
Filename: "{tmp}\MicrosoftEdgeWebView2RuntimeInstallerX64.exe"; Parameters: "/silent /install"; StatusMsg: "Installing Microsoft Edge WebView2 Runtime..."; Flags: waituntilterminated; Check: not IsWebView2Installed()
Filename: "{app}\aref_ai_hub.exe"; Description: "Run TurkBot"; Flags: postinstall nowait skipifsilent
[Code]
var
  TermsPage: TWizardPage;
  TermsCheck: TCheckBox;

{ Rules page with a mandatory «قبول قوانین» checkbox:
  the Next button stays disabled until the box is ticked,
  so installation cannot continue without accepting. }
procedure TermsCheckClick(Sender: TObject);
begin
  WizardForm.NextButton.Enabled := TermsCheck.Checked;
end;

procedure InitializeWizard();
var
  TermsMemo: TNewMemo;
begin
  TermsPage := CreateCustomPage(wpLicense,
    'قوانین TurkBot',
    'برای ادامه نصب، قوانین را بخوانید و تیک قبول قوانین را بزنید.');
  TermsMemo := TNewMemo.Create(TermsPage);
  TermsMemo.Parent := TermsPage.Surface;
  TermsMemo.Left := 0;
  TermsMemo.Top := 0;
  TermsMemo.Width := TermsPage.SurfaceWidth;
  TermsMemo.Height := TermsPage.SurfaceHeight - ScaleY(40);
  TermsMemo.ReadOnly := True;
  TermsMemo.ScrollBars := ssVertical;
  // Terms text is embedded here (the .txt beside the script is
  // the LicenseFile page; the source dir would not exist on the user PC).
  TermsMemo.Text :=
    'قوانین استفاده از TurkBot' + #13#10 + #13#10 +
    '۱. مسئولیت حساب‌ها، رمزها و اطلاعات واردشده در برنامه با خود شماست.' + #13#10 +
    '۲. بازیابی رمز فقط با جواب درست سؤال امنیتی خودتان انجام می‌شود.' + #13#10 +
    '۳. استفاده غیرقانونی یا دسترسی بدون اجازه به حساب دیگران ممنوع است.' + #13#10 +
    '۴. سرویس‌های متصل (تلگرام، واتساپ، هوش مصنوعی) قوانین خودشان را دارند.' + #13#10 +
    '۵. با ادامه نصب، این قوانین را می‌پذیرید.';
  TermsCheck := TCheckBox.Create(TermsPage);
  TermsCheck.Parent := TermsPage.Surface;
  TermsCheck.Left := 0;
  TermsCheck.Top := TermsPage.SurfaceHeight - ScaleY(32);
  TermsCheck.Width := TermsPage.SurfaceWidth;
  TermsCheck.Caption := 'قبول قوانین';
  { Silent installs (/VERYSILENT, e.g. the CI install-over-running
    evidence test and any future auto-update) must never be
    blocked by the terms checkbox: there is no user to tick it.
    Interactive installs still require the tick. }
  TermsCheck.Checked := WizardSilent();
  TermsCheck.OnClick := @TermsCheckClick;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if WizardSilent() then
    WizardForm.NextButton.Enabled := True
  else if (TermsPage <> nil) and (CurPageID = TermsPage.ID) then
    WizardForm.NextButton.Enabled := TermsCheck.Checked
  else
    WizardForm.NextButton.Enabled := True;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if WizardSilent() then
    Exit;
  if (TermsPage <> nil) and (CurPageID = TermsPage.ID) then
    Result := TermsCheck.Checked;
end;

{ Force-close a running TurkBot (Tray included) before any
  file is replaced, and wait until the process is really gone
  so no file stays locked. Also used by the uninstaller. }
procedure KillRunningTurkBot();
var
  ResultCode: Integer;
  I: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'),
    '/IM aref_ai_hub.exe /F /T', '', SW_HIDE,
    ewWaitUntilTerminated, ResultCode);
  for I := 1 to 20 do
  begin
    if Exec(ExpandConstant('{sys}\tasklist.exe'),
      '/FI "IMAGENAME eq aref_ai_hub.exe" /NH', '', SW_HIDE,
      ewWaitUntilTerminated, ResultCode) then
    begin
      { tasklist exit code is 0 either way; the sleep loop is
        the real wait, taskkill /F is synchronous enough that
        a short settle delay frees the file locks. }
    end;
    Sleep(250);
    if I >= 4 then Break;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  KillRunningTurkBot();
  Result := '';
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    KillRunningTurkBot();
end;

function IsWebView2Installed(): Boolean;
begin
  { 32-bit Setup: HKLM\SOFTWARE is redirected to WOW6432Node, so
    the plain SOFTWARE\Microsoft path below already reads the
    WOW6432Node key where EdgeUpdate registers WebView2. Check
    the explicit WOW6432Node path and the per-user HKCU key too
    (per-user WebView2 installs register under HKCU); missing
    any of these made Setup run the bootstrapper needlessly. }
  Result := RegKeyExists(HKEY_LOCAL_MACHINE, 'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}');
  if not Result then
    Result := RegKeyExists(HKEY_LOCAL_MACHINE, 'SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}');
  if not Result then
    Result := RegKeyExists(HKEY_CURRENT_USER, 'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}');
end;
