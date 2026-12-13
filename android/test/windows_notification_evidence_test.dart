import 'dart:io';

import 'package:aref_ai_hub/services/os_notification_service.dart';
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

    final sent = await OsNotificationService.showTestNotification();
    expect(sent, isTrue,
        reason:
            'toast dispatch failed: ${OsNotificationService.lastWindowsRegisterLog}');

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
  "NotifierSetting=$($notifier.Setting)"
  $hist = [Windows.UI.Notifications.ToastNotificationManager]::History.GetHistory($aumid)
  "ToastHistoryCount=$($hist.Count)"
  foreach ($h in $hist) { "ToastHistoryTag=$($h.Tag) Group=$($h.Group)" }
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
        await OsNotificationService.showTestNotification();
      }
    }

    expect(out, contains('DisplayName=TurkBot'), reason: out);
    expect(out, contains('ToastActivatorCLSID={BACE3045-'), reason: out);
    expect(out, contains('ShowInSettings=1'), reason: out);
    expect(out, contains('NotifEnabled=1'), reason: out);
    expect(out, contains('ShortcutExists=True'), reason: out);
    expect(out, contains('ShortcutAumid=Aref.TurkBot'), reason: out);
    expect(out, contains('NotifierSetting=Enabled'),
        reason: 'toast notifier not Enabled: $out');
    expect(historyCount, greaterThan(0),
        reason: 'toast did not reach Windows notification history: $out');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
