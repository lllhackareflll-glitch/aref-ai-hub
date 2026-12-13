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
///     notification history for Aref.TurkBot
/// On non-Windows it is skipped (no fake pass).
void main() {
  test('windows toast registration + delivery evidence', () async {
    if (!Platform.isWindows) {
      markTestSkipped('Windows-only evidence test');
      return;
    }
    await OsNotificationService.registerWindows();
    final sent = await OsNotificationService.showTestNotification();
    expect(sent, isTrue);
    await Future<void>.delayed(const Duration(seconds: 3));

    const verify = r'''
$ErrorActionPreference = 'Stop'
$aumid = 'Aref.TurkBot'
$k = Get-ItemProperty "HKCU:\Software\Classes\AppUserModelId\$aumid"
"DisplayName=$($k.DisplayName)"
"ToastActivatorCLSID=$($k.ToastActivatorCLSID)"
"ShowInSettings=$($k.ShowInSettings)"
$n = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\$aumid"
"NotifEnabled=$($n.Enabled)"
$lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\TurkBot.lnk'
"ShortcutExists=$(Test-Path $lnk)"
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class TBVerify {
  [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
  static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr pbc, int flags, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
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
    IPropertyStore store;
    int hr = SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 0, ref iid, out store);
    if (hr != 0) return "HR=$hr";
    PROPERTYKEY key = new PROPERTYKEY { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
    PROPVARIANT pv;
    hr = store.GetValue(ref key, out pv);
    if (hr != 0) return "HR=$hr";
    if (pv.vt != 31 || pv.ptr == IntPtr.Zero) return "VT=" + pv.vt;
    return Marshal.PtrToStringUni(pv.ptr);
  }
}
"@
"ShortcutAumid=$([TBVerify]::ReadAumid($lnk))"
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
try {
  $hist = [Windows.UI.Notifications.ToastNotificationManager]::History.GetHistory($aumid)
  "ToastHistoryCount=$($hist.Count)"
} catch { "ToastHistoryError=$($_.Exception.Message)" }
''';
    final r = await Process.run(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', verify],
    ).timeout(const Duration(seconds: 60));
    final out = '${r.stdout}';
    // ignore: avoid_print
    print('WINDOWS NOTIFICATION EVIDENCE:\n$out\n${r.stderr}');
    expect(out, contains('DisplayName=TurkBot'));
    expect(out, contains('ToastActivatorCLSID={BACE3045-'));
    expect(out, contains('ShowInSettings=1'));
    expect(out, contains('NotifEnabled=1'));
    expect(out, contains('ShortcutExists=True'));
    expect(out, contains('ShortcutAumid=Aref.TurkBot'));
    expect(out, contains('ToastHistoryCount='));
    final m = RegExp(r'ToastHistoryCount=(\d+)').firstMatch(out);
    expect(m, isNotNull, reason: 'toast history unreadable: $out');
    expect(int.parse(m!.group(1)!), greaterThan(0),
        reason: 'toast did not reach Windows notification history');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
