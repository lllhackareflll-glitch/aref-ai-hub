import 'dart:io';

import 'package:aref_ai_hub/services/notification_service.dart';
import 'package:aref_ai_hub/services/os_notification_service.dart';
import 'package:aref_ai_hub/services/unread_detector.dart';
import 'package:flutter_test/flutter_test.dart';

/// REAL-EVIDENCE gate (1.1.56, user order: no cosmetic
/// registration, no claim without proof). On Windows this test
/// runs the actual registration + toast code, then verifies
/// from the OS side:
///  1. registry Classes\AppUserModelId\Aref.TurkBot has
///     DisplayName=TurkBot, ToastActivatorCLSID, ShowInSettings=1
///  2. Notifications\Settings\Aref.TurkBot Enabled=1 (this is
///     what Settings > Notifications lists)
///  3. Start Menu TurkBot.lnk property store
///     System.AppUserModel.ID == Aref.TurkBot
///  4. a toast sent through the app path lands in the Windows
///     notification history for Aref.TurkBot (polled, the shell
///     records history asynchronously)
///  5. the installer script in the repo uses the SAME AUMID
///     everywhere and escapes the ToastActivatorCLSID GUID for
///     Inno Setup ({{...}}), so installer and runtime agree
/// On non-Windows it is skipped (no fake pass).
void main() {
  test('windows toast registration + delivery evidence', () async {
    if (!Platform.isWindows) {
      markTestSkipped('Windows-only evidence test');
      return;
    }
    // One AUMID everywhere: runtime const is the source of truth.
    expect(OsNotificationService.windowsAppUserModelId, 'Aref.TurkBot');

    await OsNotificationService.registerWindows();
    // ignore: avoid_print
    print('REGISTER LOG:\n${OsNotificationService.lastWindowsRegisterLog}');
    expect(OsNotificationService.lastWindowsRegisterLog,
        contains('TB_REGISTER_OK'));
    expect(OsNotificationService.lastWindowsRegisterLog,
        contains('ShortcutAumid=Aref.TurkBot'));

    // REAL PATH (1.1.57): inject a new-message probe sequence
    // through the exact production chain — evaluateUnread ->
    // NotificationService.add -> osNotifier hook (as wired in
    // main.dart) -> Windows toast — not the Settings test
    // button. A live WhatsApp login cannot exist in CI; this
    // proves every step after the page probe.
    NotificationService.osNotifier =
        OsNotificationService.showForNotification;
    final before = UnreadProbe.fromJson(
        {'title': 'WhatsApp', 'badges': 0, 'sig': ''});
    final after = UnreadProbe.fromJson({
      'title': '(1) WhatsApp',
      'badges': 1,
      'sig': 'TB-EVIDENCE-MSG تست 07:19',
    });
    final decision = evaluateUnread(before, after);
    expect(decision.notify, isTrue,
        reason: 'detector did not fire on new unread message');
    await NotificationService().add(AppNotification(
      id: 'notif-evidence-1-1-57',
      accountId: 'wa-evidence',
      accountName: 'واتساپ وب',
      body: 'پیام جدید (1 خوانده‌نشده) — TB-EVIDENCE-MSG',
      createdAt: DateTime.now(),
    ));
    final log = OsNotificationService.lastWindowsRegisterLog;
    // Enabled by name, or numeric 0 with non-null value
    // (NotificationSetting.Enabled == 0; [int]$null == 0 in
    // PowerShell, so the null flag keeps this honest).
    final sent = log.contains('NotifierSetting=Enabled') ||
        (log.contains('NotifierSettingInt=0') &&
            log.contains('NotifierSettingIsNull=False'));
    expect(sent, isTrue,
        reason:
            'real-path toast not Enabled: ${OsNotificationService.lastWindowsRegisterLog}');

    // Installer alignment (repo file, checked on the CI runner
    // where the full checkout exists).
    final iss = File('../windows/installer.iss');
    if (await iss.exists()) {
      final text = await iss.readAsString();
      expect(text, contains('AppUserModelID: "Aref.TurkBot"'));
      expect(text, contains(r'AppUserModelId\Aref.TurkBot'));
      expect(
          text,
          contains(
              'ValueData: "{{BACE3045-4403-4B4B-97FE-C4AF19F39478}"'),
          reason: 'Inno GUID must be escaped as {{...}}');
      expect(text, isNot(contains('com.turkbot')));
      // Installer must force-close the Tray app itself
      // (preventClose makes Restart Manager useless).
      expect(text, contains('PrepareToInstall'));
      expect(text, contains('taskkill.exe'));
      expect(text, contains('/IM aref_ai_hub.exe /F'));
    }

    const verify = r'''
$ErrorActionPreference = 'Continue'
$aumid = 'Aref.TurkBot'
$k = Get-ItemProperty "HKCU:\Software\Classes\AppUserModelId\$aumid" -ErrorAction SilentlyContinue
"DisplayName=$($k.DisplayName)"
"ToastActivatorCLSID=$($k.ToastActivatorCLSID)"
"ShowInSettings=$($k.ShowInSettings)"
$n = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\$aumid" -ErrorAction SilentlyContinue
"NotifEnabled=$($n.Enabled)"
$lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\TurkBot.lnk'
"ShortcutExists=$(Test-Path $lnk)"
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class TBVerify {
  [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
  static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr pbc, int flags, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
  [DllImport("ole32.dll")]
  static extern int PropVariantClear(ref PROPVARIANT pv);
  [StructLayout(LayoutKind.Sequential, Pack=8)]
  struct PROPERTYKEY { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Explicit)]
  struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr ptr; }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore {
    int GetCount(out uint c);
    int GetAt(uint i, out PROPERTYKEY key);
    int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
    int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
    int Commit();
  }
  public static string ReadAumid(string lnk) {
    Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
    IPropertyStore store = null;
    PROPVARIANT pv = new PROPVARIANT();
    try {
      int hr = SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 0, ref iid, out store);
      if (hr != 0) return "HR=" + hr;
      PROPERTYKEY key = new PROPERTYKEY { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
      hr = store.GetValue(ref key, out pv);
      if (hr != 0) return "HR=" + hr;
      if (pv.vt != 31 || pv.ptr == IntPtr.Zero) return "VT=" + pv.vt;
      return Marshal.PtrToStringUni(pv.ptr);
    } finally {
      PropVariantClear(ref pv);
      if (store != null) Marshal.ReleaseComObject(store);
    }
  }
}
"@
$read = ''
for ($i = 0; $i -lt 20; $i++) {
  $read = [TBVerify]::ReadAumid($lnk)
  if ($read -eq $aumid) { break }
  Start-Sleep -Milliseconds 250
}
"ShortcutAumid=$read"
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
try {
  $notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($aumid)
  $s = $notifier.Setting
  "NotifierSetting=$s"
  "NotifierSettingIsNull=$($null -eq $s)"
  try { "NotifierSettingInt=$([int]$s)" } catch { 'NotifierSettingInt=ERR' }
  $hist = [Windows.UI.Notifications.ToastNotificationManager]::History.GetHistory($aumid)
  "ToastHistoryCount=$($hist.Count)"
  foreach ($h in $hist) {
    "ToastHistoryTag=$($h.Tag) Group=$($h.Group)"
    try { "ToastHistoryXml=$($h.Content.GetXml())" } catch {}
  }
} catch { "ToastHistoryError=$($_.Exception.Message)" }
''';

    // Poll: the shell writes toast history asynchronously, and
    // on a fresh CI runner the first toast also creates the
    // Notifications\Settings entry.
    var out = '';
    var historyCount = 0;
    for (var attempt = 0; attempt < 8; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 4));
      final r = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', verify],
      ).timeout(const Duration(seconds: 60));
      out = '${r.stdout}';
      // ignore: avoid_print
      print('WINDOWS NOTIFICATION EVIDENCE (attempt ${attempt + 1}):\n'
          '$out\n${r.stderr}');
      final m = RegExp(r'ToastHistoryCount=(\d+)').firstMatch(out);
      historyCount = m == null ? 0 : int.parse(m.group(1)!);
      if (historyCount > 0) break;
      // Re-send once halfway in case the shell was not ready
      // for the first toast on a cold runner.
      if (attempt == 3) {
        await NotificationService().add(AppNotification(
          id: 'notif-evidence-1-1-57-retry',
          accountId: 'wa-evidence',
          accountName: 'واتساپ وب',
          body: 'پیام جدید (1 خوانده‌نشده) — TB-EVIDENCE-MSG',
          createdAt: DateTime.now(),
        ));
      }
    }

    expect(out, contains('DisplayName=TurkBot'), reason: out);
    expect(out, contains('ToastActivatorCLSID={BACE3045-'), reason: out);
    expect(out, contains('ShowInSettings=1'), reason: out);
    expect(out, contains('NotifEnabled=1'), reason: out);
    expect(out, contains('ShortcutExists=True'), reason: out);
    expect(out, contains('ShortcutAumid=Aref.TurkBot'), reason: out);
    expect(
        out.contains('NotifierSetting=Enabled') ||
            (out.contains('NotifierSettingInt=0') &&
                out.contains('NotifierSettingIsNull=False')),
        isTrue,
        reason: 'toast notifier not Enabled: $out');
    expect(historyCount, greaterThan(0),
        reason: 'toast did not reach Windows notification history: $out');
    expect(out, contains('TB-EVIDENCE-MSG'),
        reason: 'real-path message body not in toast history: $out');
    // Sound element is in the sent toast XML (Notification.IM);
    // the shell may normalize history XML, so only print it.
    // ignore: avoid_print
    print('TOAST HISTORY XML HAS SOUND: ${out.contains('Notification.IM')}');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('installer upgrades over running Tray app without file lock',
      () async {
    if (!Platform.isWindows) {
      markTestSkipped('Windows-only installer test');
      return;
    }
    // Real install-over-running evidence (1.1.57): build the
    // actual installer with a dummy payload exe, install it,
    // RUN the installed exe (file locked, like Tray), rebuild
    // with a changed marker, install over it silently, and
    // require exit 0 + marker replaced + old process killed.
    final issFile = File('../windows/installer.iss');
    expect(await issFile.exists(), isTrue);
    var iscc = r'C:\Program Files (x86)\Inno Setup 6\ISCC.exe';
    if (!await File(iscc).exists()) {
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'choco install innosetup -y --no-progress | Out-Null; '
            'if (Test-Path "$iscc") { "ISCC_OK" }',
      ]).timeout(const Duration(minutes: 5));
      expect('${r.stdout}', contains('ISCC_OK'),
          reason: 'Inno Setup unavailable: ${r.stdout} ${r.stderr}');
    }
    final releaseDir =
        Directory('../android/build/windows/x64/runner/Release');
    final createdRelease = !await releaseDir.exists();
    await releaseDir.create(recursive: true);
    final payloadExe = File('${releaseDir.path}/aref_ai_hub.exe');
    final hadPayload = await payloadExe.exists();
    final bootstrapper =
        File('../windows/MicrosoftEdgeWebView2RuntimeInstallerX64.exe');
    final createdBootstrapper = !await bootstrapper.exists();
    if (createdBootstrapper) {
      await bootstrapper.writeAsBytes([0x4D, 0x5A]);
    }
    // Prevent the dummy WebView2 bootstrapper from ever running:
    // make the installer's IsWebView2Installed check pass.
    // Register the WebView2 client key in BOTH registry views:
    // 32-bit Setup reads HKLM\SOFTWARE redirected to
    // WOW6432Node, and which view reg.exe writes depends on
    // its bitness — cover both so IsWebView2Installed() passes
    // and the dummy bootstrapper never runs.
    for (final view in ['/reg:32', '/reg:64']) {
      final rr = await Process.run('reg', [
        'add',
        r'HKLM\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        '/f',
        view,
      ]);
      // ignore: avoid_print
      print('REG ADD $view exit=${rr.exitCode} ${rr.stdout} ${rr.stderr}');
    }
    final tmp = await Directory.systemTemp.createTemp('tb_install_test');
    final installDir = Directory('${tmp.path}\\TurkBot');
    Process? running;
    try {
      final psExe = File(
          r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe');
      expect(await psExe.exists(), isTrue);
      Future<File> buildInstaller(String marker) async {
        await psExe.copy(payloadExe.path);
        await File('${releaseDir.path}/marker.txt').writeAsString(marker);
        final outDir = Directory('../windows/Output');
        if (await outDir.exists()) {
          await for (final f in outDir.list()) {
            if (f is File && f.path.endsWith('.exe')) await f.delete();
          }
        }
        final r = await Process.run(iscc, ['..\\windows\\installer.iss'])
            .timeout(const Duration(minutes: 3));
        expect(r.exitCode, 0,
            reason: 'ISCC failed: ${r.stdout} ${r.stderr}');
        final exes = await outDir
            .list()
            .where((e) => e is File && e.path.endsWith('.exe'))
            .cast<File>()
            .toList();
        expect(exes, isNotEmpty, reason: 'installer exe not produced');
        return exes.first;
      }

      Future<int> installSilent(File installer, String logName) async {
        final r = await Process.run(installer.absolute.path, [
          '/VERYSILENT',
          '/SUPPRESSMSGBOXES',
          '/NORESTART',
          '/DIR=${installDir.path}',
          '/LOG=${tmp.path}\\$logName',
        ]).timeout(const Duration(minutes: 3));
        // ignore: avoid_print
        print('INSTALL $logName exit=${r.exitCode}');
        if (r.exitCode != 0) {
          // Surface the Inno log tail in the failure itself:
          // CI logs are the only evidence available afterwards.
          final logFile = File('${tmp.path}\\$logName');
          final logText =
              await logFile.exists() ? await logFile.readAsString() : '(no log)';
          // ignore: avoid_print
          print('INSTALL $logName LOG TAIL:\n'
              '${logText.substring(logText.length > 3000 ? logText.length - 3000 : 0)}');
        }
        return r.exitCode;
      }

      final oldInstaller = await buildInstaller('old-1.1.56');
      expect(await installSilent(oldInstaller, 'old.log'), 0);
      expect(
          await File('${installDir.path}\\marker.txt').readAsString(),
          'old-1.1.56');
      // Run the installed app: its exe file is now locked,
      // exactly like TurkBot sitting in the Tray.
      running = await Process.start(
        '${installDir.path}\\aref_ai_hub.exe',
        ['-NoProfile', '-NonInteractive', '-Command', 'Start-Sleep 600'],
      );
      await Future<void>.delayed(const Duration(seconds: 3));
      final newInstaller = await buildInstaller('new-1.1.57');
      final code = await installSilent(newInstaller, 'new.log');
      final log = await File('${tmp.path}\\new.log').readAsString();
      // ignore: avoid_print
      print('UPGRADE LOG TAIL:\n${log.substring(log.length > 2000 ? log.length - 2000 : 0)}');
      expect(code, 0,
          reason: 'upgrade over running app failed (file lock?)');
      expect(
          await File('${installDir.path}\\marker.txt').readAsString(),
          'new-1.1.57',
          reason: 'payload not replaced during upgrade');
      // Old process must have been force-closed by installer.
      final exited = await running.exitCode
          .timeout(const Duration(seconds: 15), onTimeout: () => -999);
      expect(exited, isNot(-999),
          reason: 'running app was not closed by installer');
      running = null;
    } finally {
      try {
        running?.kill(ProcessSignal.sigkill);
      } catch (_) {}
      await Process.run('taskkill', ['/IM', 'aref_ai_hub.exe', '/F', '/T']);
      final unins = File('${installDir.path}\\unins000.exe');
      if (await unins.exists()) {
        await Process.run(unins.path,
            ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART']);
      }
      if (!hadPayload && await payloadExe.exists()) {
        await payloadExe.delete();
      }
      final marker = File('${releaseDir.path}/marker.txt');
      if (await marker.exists()) await marker.delete();
      if (createdRelease && await releaseDir.exists()) {
        await releaseDir.delete(recursive: true);
      }
      if (createdBootstrapper && await bootstrapper.exists()) {
        await bootstrapper.delete();
      }
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}
