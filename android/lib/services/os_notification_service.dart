import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:permission_handler/permission_handler.dart';

import 'notification_service.dart';
import 'own_sent_registry.dart';
import 'safe_decode.dart';
import 'os_notification_target.dart';
import 'thread_service.dart';

/// What the user did with an OS notification.
enum OsNotificationActionKind {
  /// Tapped the notification body: open its target.
  tap,

  /// Tapped «پاسخ»: [OsNotificationAction.replyText] is the text
  /// typed in the Android inline-reply box, or null when the
  /// device does not support inline reply (then the app opens
  /// the reply composer instead).
  reply,

  /// Tapped «خوانده شد»: delete the in-app entry + dismiss.
  markRead,
}

class OsNotificationAction {
  final OsNotificationActionKind kind;
  final OsNotificationTarget target;
  final String? replyText;

  const OsNotificationAction({
    required this.kind,
    required this.target,
    this.replyText,
  });

  const OsNotificationAction.tap(this.target)
      : kind = OsNotificationActionKind.tap,
        replyText = null;

  const OsNotificationAction.reply(this.target, this.replyText)
      : kind = OsNotificationActionKind.reply;

  const OsNotificationAction.markRead(this.target)
      : kind = OsNotificationActionKind.markRead,
        replyText = null;
}

/// Where the app should go after a cold start from a notification
/// (see [OsNotificationService.consumeLaunchTarget]).
class OsNotificationLaunch {
  final OsNotificationTarget target;

  /// True when the reply action was tapped but no inline text
  /// came through: open the target with the composer focused.
  final bool focusComposer;

  const OsNotificationLaunch({
    required this.target,
    this.focusComposer = false,
  });
}

/// Android system (shade) notifications for events the app itself
/// creates — local only, free, no FCM, no server, no polling.
///
/// HONEST SCOPE (same as NotificationService): an OS notification
/// fires only when the app creates an in-app notification while
/// it is running — a reply captured in a workspace, a council
/// session ending, a fresh announcement, a license/backup event.
/// It cannot wake the app to watch Muse / ChatGPT / Grok in the
/// background: those providers have no webhooks or APIs for
/// incoming messages, and there is no background monitoring.
///
/// PLATFORM: Android only in this item. On Windows (this app also
/// builds for Windows) every method below is a silent no-op and
/// only the in-app centre works.
///
/// SETUP ASSUMPTIONS (see report): pubspec needs
/// `flutter_local_notifications: ^20.1.0` (last 20.x — v21+ needs
/// Flutter >= 3.38.1, CI pins 3.35.1); POST_NOTIFICATIONS is
/// already injected into the Android manifest by android.yml; the
/// plugin's own manifest entries merge via Gradle, no extra
/// permission is needed. The small icon is '@mipmap/ic_launcher'
/// (the default Flutter launcher icon the CI scaffold provides).
class OsNotificationService {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static const _storage = FlutterSecureStorage();

  static bool _initialized = false;

  /// Set by [init]: main.dart's handler for taps / replies /
  /// mark-as-read while the app is alive.
  static void Function(OsNotificationAction action)? _onAction;

  /// Secure-storage keys.
  static const _askedPermissionKey =
      'turkbot_os_notif_permission_asked';
  static const _enabledKey = 'turkbot_os_notifications_enabled';

  /// True when the user turned OS notifications off in the
  /// notification centre. Default ON.
  static Future<bool> get isEnabled async {
    try {
      final v = await _storage.read(key: _enabledKey);
      return v != 'false';
    } catch (_) {
      return true;
    }
  }

  static Future<void> setEnabled(bool value) async {
    try {
      await _storage.write(
        key: _enabledKey,
        value: value ? 'true' : 'false',
      );
    } catch (_) {}
  }

  /// Initialise the plugin (Android only). Never throws and never
  /// blocks startup: on any failure OS notifications simply stay
  /// off and the in-app centre keeps working.
  static Future<void> init({
    required void Function(OsNotificationAction action) onAction,
  }) async {
    if (Platform.isWindows) {
      // 1.1.55: register the toast sender (AUMID) at startup so
      // TurkBot appears in Windows Notifications settings even
      // for a portable/old install without the new shortcut.
      await registerWindows();
      // 1.1.56: Windows only lists an unpackaged app in
      // Settings > Notifications after its first toast is shown,
      // so fire one welcome toast on first run of this version.
      try {
        const flag = 'turkbot_win_welcome_toast_1_1_61';
        if (await _storage.read(key: flag) != 'done') {
          final ok = await _showWindowsToastText(
            'TurkBot',
            'اعلان‌های TurkBot فعال شد. پیام‌های جدید اینجا نمایش داده می‌شود.',
          );
          // Only mark done when Windows actually accepted the
          // toast with notifier Enabled (1.1.57); before, the
          // flag was written even when the toast was dropped,
          // so registration was never retried.
          if (ok) await _storage.write(key: flag, value: 'done');
        }
      } catch (_) {}
      return;
    }
    if (!Platform.isAndroid) return;
    if (_initialized) return;
    _onAction = onAction;
    try {
      const androidInit =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidInit);
      final ok = await _plugin.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: _handleResponse,
        onDidReceiveBackgroundNotificationResponse:
            osNotificationBackgroundResponse,
      );
      _initialized = ok ?? false;
      if (_initialized) {
        // 1.1.65: NO Dart keep-alive notification — it duplicated
        // the foreground-service one (two «TurkBot فعال است» in
        // the shade). Cancel the old id; the FGS notification is
        // the only one, at IMPORTANCE_MIN (silent section).
        try {
          await _plugin.cancel(id: 990001);
        } catch (_) {}
        // Create the high-importance channel up front (1.1.54):
        // without an explicit channel the first notification can
        // land silent/low on some OEM skins.
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(
              const AndroidNotificationChannel(
                'turkbot_events',
                'رویدادها',
                description:
                    'پاسخ ایجنت‌ها، پایان جلسه شورا، اعلان‌ها و رویدادهای لایسنس و پشتیبان',
                importance: Importance.high,
                playSound: true,
                enableVibration: true,
              ),
            );
      }
    } catch (_) {
      _initialized = false;
    }
  }

  static void _handleResponse(NotificationResponse response) {
    final action = parseResponse(response);
    if (action == null) return;
    try {
      _onAction?.call(action);
    } catch (_) {}
  }

  /// Decode a plugin response into an action, or null when the
  /// payload is missing / not one of ours.
  static OsNotificationAction? parseResponse(
    NotificationResponse response,
  ) {
    final target = OsNotificationTarget.tryParse(response.payload);
    if (target == null) return null;
    if (response.notificationResponseType ==
        NotificationResponseType.selectedNotificationAction) {
      if (response.actionId == 'mark_read') {
        return OsNotificationAction.markRead(target);
      }
      if (response.actionId == 'reply') {
        final text = response.input?.trim() ?? '';
        return OsNotificationAction.reply(
          target,
          text.isEmpty ? null : text,
        );
      }
      return null;
    }
    return OsNotificationAction.tap(target);
  }

  /// POST_NOTIFICATIONS (Android 13+) at first-notification time,
  /// via permission_handler (already a dependency). Asked at most
  /// once ever: if the user denies, we never prompt again — the
  /// notification centre shows a one-line hint with a shortcut to
  /// system settings instead. Returns true when OS notifications
  /// may be shown. Never throws.
  static Future<bool> ensurePermission() async {
    if (Platform.isWindows) { await registerWindows(); return true; }
    if (!Platform.isAndroid) return false;
    try {
      var status = await Permission.notification.status;
      if (status.isGranted) return true;
      if (status.isPermanentlyDenied) return false;
      // 1.1.54: ask on every launch until granted. The old
      // ask-once-ever rule meant one dismissed prompt = no phone
      // notifications forever, which is exactly what the user
      // reported («از هیچ اپی نوتیف نمیاد»).
      await _storage.write(key: _askedPermissionKey, value: 'true');
      status = await Permission.notification.request();
      if (status.isGranted) await requestBatteryExemptionOnce();
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// Ask Android to exempt TurkBot from battery optimization
  /// once (1.1.57). Without it, OEM battery managers kill the
  /// process in background and hidden-account sync + shade
  /// notifications stop until the app is reopened. The
  /// foreground service (turkbot_fg plugin) is the main
  /// keep-alive; this exemption is the second layer.
  static Future<void> requestBatteryExemptionOnce() async {
    if (!Platform.isAndroid) return;
    try {
      const flag = 'turkbot_battery_exemption_asked_1_1_57';
      if (await _storage.read(key: flag) == 'done') return;
      await _storage.write(key: flag, value: 'done');
      final status = await Permission.ignoreBatteryOptimizations.status;
      if (!status.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    } catch (_) {}
  }

  /// True when the OS permission is currently denied (so the
  /// centre can show its one-line hint). False on non-Android.
  static Future<bool> get isPermissionDenied async {
    if (!Platform.isAndroid) return false;
    try {
      final status = await Permission.notification.status;
      return status.isDenied || status.isPermanentlyDenied;
    } catch (_) {
      return false;
    }
  }

  /// Open the app's system settings page (for the denied-hint
  /// shortcut). Never throws.
  static Future<void> openSystemSettings() async {
    try {
      await openAppSettings();
    } catch (_) {}
  }

  /// Show the OS mirror of an in-app notification. Best-effort:
  /// never throws, and a denied permission / disabled toggle just
  /// means in-app only. Called from NotificationService via the
  /// hook main.dart wires up — never call the plugin before
  /// [init] (the [_initialized] guard handles that).
  static Future<void> showForNotification(AppNotification n) async {
    if (Platform.isWindows) {
      await _showWindowsToast(n);
      return;
    }
    if (!Platform.isAndroid || !_initialized) return;
    try {
      if (!await isEnabled) return;
      if (!await ensurePermission()) return;
      final target = OsNotificationTarget.forNotification(
        notificationId: n.id,
        accountId: n.accountId,
        targetType: n.targetType,
        targetId: n.targetId,
        chatTitle: n.accountName,
        body: n.body,
      );
      final title =
          n.accountName.trim().isEmpty ? 'TurkBot' : n.accountName.trim();
      final actions = <AndroidNotificationAction>[
        if (target.replyable)
          AndroidNotificationAction(
            'reply',
            'پاسخ',
            inputs: [
              AndroidNotificationActionInput(label: 'پاسخ…'),
            ],
            cancelNotification: true,
          ),
        const AndroidNotificationAction(
          'mark_read',
          'خوانده شد',
          cancelNotification: true,
        ),
      ];
      final details = AndroidNotificationDetails(
        'turkbot_events',
        'رویدادها',
        channelDescription:
            'پاسخ ایجنت‌ها، پایان جلسه شورا، اعلان‌ها و رویدادهای لایسنس و پشتیبان',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        styleInformation: BigTextStyleInformation(n.body),
        actions: actions,
      );
      await _plugin.show(
        id: target.osId,
        title: title,
        body: n.body,
        notificationDetails: NotificationDetails(android: details),
        payload: target.toPayload(),
      );
    } catch (_) {}
  }

  /// Windows AppUserModelID (1.1.55). MUST match the installer's
  /// Start Menu shortcut AppUserModelID and the registry key
  /// below — CreateToastNotifier with an unregistered name
  /// ('TurkBot', the 1.1.54 bug) is silently dropped by Windows
  /// and never appears in Notifications & actions.
  static const windowsAppUserModelId = 'Aref.TurkBot';

  static bool _windowsRegistered = false;

  /// Output of the last Windows registration script run
  /// (markers TB_REGISTER_OK / ShortcutAumid=... / errors).
  /// The evidence test asserts on this plus OS-side state;
  /// registration is only counted done when the shortcut
  /// property read-back matches the AUMID.
  static String lastWindowsRegisterLog = '';

  /// Self-register the toast sender on Windows: registry
  /// DisplayName/IconUri under Classes\AppUserModelId, an
  /// Enabled=1 entry in Notifications\Settings only when the
  /// user has not already chosen, and a Start Menu shortcut
  /// (plain shortcut; the installer shortcut carries the AUMID
  /// property). Best-effort, never throws.
  static Future<void> registerWindows() async {
    if (!Platform.isWindows || _windowsRegistered) return;
    try {
      // 1.1.56 root-cause fix: 1.1.55 created a PLAIN Start Menu
      // shortcut (WScript.Shell, no AppUserModelID property) and
      // only registry keys. Windows ignores registry-only toast
      // senders: the shortcut itself must carry
      // System.AppUserModel.ID (and ToastActivatorCLSID) in its
      // COM property store, otherwise TurkBot never appears in
      // Settings > Notifications and toasts are dropped. This
      // script (re)creates the per-user Start Menu shortcut and
      // stamps both properties via IPropertyStore, registers
      // DisplayName/ToastActivatorCLSID/ShowInSettings, enables
      // notifications if the user has not chosen, and sets this
      // process AUMID. IconUri is NOT set: pointing it at the
      // .exe (1.1.55) is invalid, it must be an image file.
      const script = r'''
$ErrorActionPreference = 'Continue'
$aumid = 'Aref.TurkBot'
$clsid = 'BACE3045-4403-4B4B-97FE-C4AF19F39478'
$exe = $env:TURKBOT_EXE_PATH
$key = "HKCU:\Software\Classes\AppUserModelId\$aumid"
New-Item -Path $key -Force | Out-Null
Set-ItemProperty -Path $key -Name 'DisplayName' -Value 'TurkBot'
Set-ItemProperty -Path $key -Name 'ToastActivatorCLSID' -Value "{$clsid}"
Set-ItemProperty -Path $key -Name 'ShowInSettings' -Value 1 -Type DWord
Remove-ItemProperty -Path $key -Name 'IconUri' -ErrorAction SilentlyContinue
$nkey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\$aumid"
New-Item -Path $nkey -Force | Out-Null
if ($null -eq (Get-ItemProperty -Path $nkey -Name 'Enabled' -ErrorAction SilentlyContinue).Enabled) {
  Set-ItemProperty -Path $nkey -Name 'Enabled' -Value 1 -Type DWord
}
if ($exe) {
  $proto = 'HKCU:\Software\Classes\turkbot'
  New-Item -Path $proto -Force | Out-Null
  Set-ItemProperty -Path $proto -Name '(Default)' -Value 'URL:TurkBot Protocol'
  Set-ItemProperty -Path $proto -Name 'URL Protocol' -Value ''
  New-Item -Path "$proto\shell\open\command" -Force | Out-Null
  Set-ItemProperty -Path "$proto\shell\open\command" -Name '(Default)' -Value ('"' + $exe + '" "%1"')
}
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class TurkBotAumid {
  [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
  public static extern int SetCurrentProcessExplicitAppUserModelID(string appID);
  [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
  static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr pbc, int flags, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
  [DllImport("ole32.dll")]
  static extern int PropVariantClear(ref PROPVARIANT pv);
  [StructLayout(LayoutKind.Sequential, Pack=8)]
  struct PROPERTYKEY { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Explicit)]
  struct PROPVARIANT {
    [FieldOffset(0)] public ushort vt;
    [FieldOffset(8)] public IntPtr ptr;
  }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore {
    int GetCount(out uint c);
    int GetAt(uint i, out PROPERTYKEY key);
    int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
    int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
    int Commit();
  }
  public static bool StampShortcut(string lnk, string aumid, string clsid) {
    Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
    IPropertyStore store = null;
    try {
      int hr = SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 2, ref iid, out store);
      if (hr != 0) return false;
      Guid fmt = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
      PROPERTYKEY kId = new PROPERTYKEY { fmtid = fmt, pid = 5 };
      PROPVARIANT vId = new PROPVARIANT { vt = 31, ptr = Marshal.StringToCoTaskMemUni(aumid) };
      try { hr = store.SetValue(ref kId, ref vId); }
      finally { PropVariantClear(ref vId); }
      if (hr != 0) return false;
      Guid g = new Guid(clsid);
      IntPtr gp = Marshal.AllocCoTaskMem(16);
      Marshal.StructureToPtr(g, gp, false);
      PROPERTYKEY kCl = new PROPERTYKEY { fmtid = fmt, pid = 26 };
      PROPVARIANT vCl = new PROPVARIANT { vt = 72, ptr = gp };
      try { store.SetValue(ref kCl, ref vCl); }
      finally { PropVariantClear(ref vCl); }
      return store.Commit() == 0;
    } finally {
      // Release before any read-back: an unreleased read-write
      // property store holds the .lnk open and the immediate
      // read fails 0x80070020 (sharing violation) — CI f924536.
      if (store != null) Marshal.ReleaseComObject(store);
    }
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
[TurkBotAumid]::SetCurrentProcessExplicitAppUserModelID($aumid) | Out-Null
if ($exe -and (Test-Path $exe)) {
  $programs = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
  New-Item -ItemType Directory -Path $programs -Force | Out-Null
  foreach ($lnk in @((Join-Path $programs 'TurkBot.lnk'), (Join-Path $programs 'TurkBot\TurkBot.lnk'))) {
    New-Item -ItemType Directory -Path (Split-Path $lnk) -Force | Out-Null
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($lnk)
    $sc.TargetPath = $exe
    $sc.WorkingDirectory = Split-Path $exe
    $sc.IconLocation = "$exe,0"
    $sc.Description = 'TurkBot'
    $sc.Save()
    # Release WScript COM objects before stamping/reading, or
    # the .lnk stays locked (0x80070020 sharing violation).
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc)
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($ws)
    $sc = $null; $ws = $null
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    $stamped = $false
    for ($i = 0; $i -lt 20 -and -not $stamped; $i++) {
      $stamped = [TurkBotAumid]::StampShortcut($lnk, $aumid, $clsid)
      if (-not $stamped) { Start-Sleep -Milliseconds 250 }
    }
    "ShortcutStamped=$stamped $lnk"
    $read = ''
    for ($i = 0; $i -lt 20; $i++) {
      $read = [TurkBotAumid]::ReadAumid($lnk)
      if ($read -eq $aumid) { break }
      Start-Sleep -Milliseconds 250
    }
    "ShortcutAumid=$read"
  }
}
$k2 = Get-ItemProperty $key
"RegistryDisplayName=$($k2.DisplayName)"
"RegistryToastActivatorCLSID=$($k2.ToastActivatorCLSID)"
"RegistryShowInSettings=$($k2.ShowInSettings)"
$n2 = Get-ItemProperty $nkey
"NotifEnabled=$($n2.Enabled)"
'TB_REGISTER_OK'
''';
      final r = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', script],
        environment: {'TURKBOT_EXE_PATH': Platform.resolvedExecutable},
      ).timeout(const Duration(seconds: 60));
      lastWindowsRegisterLog = '${r.stdout}\n${r.stderr}';
      // Only count registration done when the OS read-back
      // proves it; otherwise the next call retries instead of
      // silently staying unregistered (the 1.1.55 failure).
      _windowsRegistered =
          lastWindowsRegisterLog.contains('TB_REGISTER_OK') &&
              lastWindowsRegisterLog
                  .contains('ShortcutAumid=$windowsAppUserModelId');
    } catch (_) {}
  }

  /// Test notification (Settings button, 1.1.55): proves the
  /// toast + sound path on this device. Returns true when the
  /// OS call was dispatched (Windows cannot confirm display).
  static Future<bool> showTestNotification() async {
    try {
      if (Platform.isWindows) {
        await registerWindows();
        return _showWindowsToastText(
          'TurkBot',
          'اعلان آزمایشی — صدا و اعلان ویندوز فعال است.',
        );
      }
      if (Platform.isAndroid) {
        await showForNotification(AppNotification(
          id: newId('notif-test'),
          accountId: 'system',
          accountName: 'TurkBot',
          body: 'اعلان آزمایشی — صدا و اعلان فعال است.',
          createdAt: DateTime.now(),
        ));
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Windows toast via the WinRT toast API through PowerShell,
  /// addressed to the registered AUMID, with the IM sound so it
  /// is audible and duration=long so the banner stays visible.
  /// Title/body pass via environment variables (no injection).
  static Future<void> _showWindowsToast(AppNotification n) async {
    try {
      if (!await isEnabled) return;
      final title =
          n.accountName.trim().isEmpty ? 'TurkBot' : n.accountName.trim();
      await _showWindowsToastText(title, n.body, tag: n.id);
    } catch (_) {}
  }

  static Future<bool> _showWindowsToastText(String title, String body,
      {String? tag}) async {
    await registerWindows();
    const script = r'''
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class TBProc { [DllImport("shell32.dll", CharSet=CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appID); }'
[TBProc]::SetCurrentProcessExplicitAppUserModelID('Aref.TurkBot') | Out-Null
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$esc = { param($s) [System.Security.SecurityElement]::Escape($s) }
$xml.LoadXml("<toast duration='long'><visual><binding template='ToastGeneric'><text>$(& $esc $env:TURKBOT_NOTIF_TITLE)</text><text>$(& $esc $env:TURKBOT_NOTIF_BODY)</text></binding></visual><audio src='ms-winsoundevent:Notification.IM'/></toast>")
$toast = New-Object Windows.UI.Notifications.ToastNotification $xml
$toast.Tag = if ($env:TURKBOT_NOTIF_TAG) { $env:TURKBOT_NOTIF_TAG } else { 'turkbot-toast' }
$toast.Group = 'turkbot'
$notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('Aref.TurkBot')
$notifier.Show($toast)
# Read Setting AFTER Show, polling with a fresh notifier: on a
# cold profile the shell registers the unpackaged AUMID on the
# first toast, and reading Setting before that returns empty
# (CI 1.1.61: NotifierSetting= with TB_TOAST_OK). Print the
# numeric value + null flag too: NotificationSetting.Enabled
# is 0, and [int]$null is also 0 in PowerShell, so the null
# flag is what keeps this an honest Enabled proof.
$s = $null
for ($i = 0; $i -lt 10; $i++) {
  $s = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('Aref.TurkBot').Setting
  if ("$s" -eq 'Enabled') { break }
  Start-Sleep -Milliseconds 500
}
"NotifierSetting=$s"
"NotifierSettingIsNull=$($null -eq $s)"
try { "NotifierSettingInt=$([int]$s)" } catch { 'NotifierSettingInt=ERR' }
'TB_TOAST_OK'
''';
    try {
      final r = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', script],
        environment: {
          'TURKBOT_NOTIF_TITLE': title,
          'TURKBOT_NOTIF_BODY': body,
          'TURKBOT_NOTIF_TAG': tag ?? '',
        },
      ).timeout(const Duration(seconds: 15));
      lastWindowsRegisterLog =
          '$lastWindowsRegisterLog\n${r.stdout}\n${r.stderr}';
      final out = '${r.stdout}';
      // TB_TOAST_OK alone is NOT proof: Show() succeeds even
      // when the notifier is disabled for this app and Windows
      // drops the banner. Require Setting=Enabled (1.1.57),
      // either by name or by numeric 0 with a non-null value
      // (Enabled == 0; the null flag excludes [int]$null == 0).
      final enabled = out.contains('NotifierSetting=Enabled') ||
          (out.contains('NotifierSettingInt=0') &&
              out.contains('NotifierSettingIsNull=False'));
      return out.contains('TB_TOAST_OK') && enabled;
    } catch (_) {
      return false;
    }
  }

  /// Dismiss the OS notification for an in-app notification id.
  /// Best-effort, never throws.
  static Future<void> cancelFor(String notificationId) async {
    if (!Platform.isAndroid || !_initialized) return;
    try {
      await _plugin.cancel(id: OsNotificationTarget.osIdFor(notificationId));
    } catch (_) {}
  }

  /// Handle an action while the app process is dead (background
  /// isolate). Best-effort only: storage access from the
  /// background isolate may not be available on every device, so
  /// nothing here is guaranteed — the foreground path in main.dart
  /// is the reliable one. A tap needs no handling here: the app
  /// launches and [consumeLaunchTarget] routes it.
  static Future<void> handleBackgroundAction(
    OsNotificationAction action,
  ) async {
    try {
      switch (action.kind) {
        case OsNotificationActionKind.markRead:
          await NotificationService().delete(action.target.notificationId);
          final acct = action.target.accountId;
          final body = action.target.body;
          if (acct != null && body != null && body.isNotEmpty) {
            await NotificationService().tombstoneBody(acct, body);
          }
          break;
        case OsNotificationActionKind.reply:
          final text = action.replyText;
          if (text != null && text.isNotEmpty) {
            await saveInlineReply(action.target, text);
          }
          break;
        case OsNotificationActionKind.tap:
          break;
      }
    } catch (_) {}
  }

  /// Record a reply typed in the notification shade.
  ///
  /// Account chat: this IS the app's send model for accounts —
  /// the message is saved to the local thread immediately (the
  /// user already "sent" it) and stored as the pending workspace
  /// message, so the next workspace open pre-fills it on the
  /// provider site for the user's own tap on Send. Nothing is
  /// ever auto-sent to a provider site.
  ///
  /// Council session: the reply is only STAGED as a pending
  /// message — it is never auto-sent to the council backend.
  /// Opening the session room pre-fills it in the composer.
  /// Never throws.
  static Future<void> saveInlineReply(
    OsNotificationTarget target,
    String text,
  ) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    try {
      if (target.kind == OsNotificationKind.account &&
          target.accountId != null) {
        await ThreadStore().addMessage(
          agentId: target.accountId!,
          role: 'user',
          text: trimmed,
        );
        OwnSentRegistry.note(target.accountId!, trimmed);
        await enqueuePendingReply(
          accountId: target.accountId!,
          chatTitle: target.chatTitle ?? '',
          text: trimmed,
        );
      } else if (target.kind == OsNotificationKind.council &&
          target.targetId != null) {
        await _storePendingCouncilMessage(target.targetId!, trimmed);
      }
    } catch (_) {}
  }

  /// 1.1.75 pending inline-reply queue: shade replies are
  /// queued durably and drained by BackgroundSyncHost into
  /// the correct web chat (open by title, verify header,
  /// type+send). Never lost if the webview is unavailable.
  static const _pendingRepliesKey = 'turkbot_pending_replies_v1';

  static Future<void> enqueuePendingReply({
    required String accountId,
    required String chatTitle,
    required String text,
  }) async {
    final items = await pendingReplies();
    items.add({
      'accountId': accountId,
      'chatTitle': chatTitle,
      'text': text,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    await _storage.write(
        key: _pendingRepliesKey, value: jsonEncode(items));
  }

  static Future<List<Map<String, dynamic>>> pendingReplies() async {
    try {
      final raw = await _storage.read(key: _pendingRepliesKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry('$k', v)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> removePendingReply(int ts, String text) async {
    final items = await pendingReplies();
    items.removeWhere((e) => e['ts'] == ts && e['text'] == text);
    await _storage.write(
        key: _pendingRepliesKey, value: jsonEncode(items));
  }

  static String _pendingWorkspaceKey(String accountId) =>
      'turkbot_pending_workspace_msg_$accountId';

  static String _pendingCouncilKey(String sessionId) =>
      'turkbot_pending_council_msg_$sessionId';

  static Future<void> _storePendingWorkspaceMessage(
    String accountId,
    String text,
  ) async {
    try {
      final key = _pendingWorkspaceKey(accountId);
      final existing = await _storage.read(key: key);
      await _storage.write(
        key: key,
        value: existing == null || existing.trim().isEmpty
            ? text
            : '$existing\n$text',
      );
    } catch (_) {}
  }

  /// Read + delete the staged workspace message for an account
  /// (consumed by AgentChatScreen on open). Null when none.
  static Future<String?> consumePendingWorkspaceMessage(
    String accountId,
  ) async {
    try {
      final key = _pendingWorkspaceKey(accountId);
      final value = await _storage.read(key: key);
      if (value == null || value.isEmpty) return null;
      await _storage.delete(key: key);
      return value;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _storePendingCouncilMessage(
    String sessionId,
    String text,
  ) async {
    try {
      final key = _pendingCouncilKey(sessionId);
      final existing = await _storage.read(key: key);
      await _storage.write(
        key: key,
        value: existing == null || existing.trim().isEmpty
            ? text
            : '$existing\n$text',
      );
    } catch (_) {}
  }

  /// Read + delete the staged council message for a session
  /// (consumed by CouncilSessionScreen on open). Null when none.
  static Future<String?> consumePendingCouncilMessage(
    String sessionId,
  ) async {
    try {
      final key = _pendingCouncilKey(sessionId);
      final value = await _storage.read(key: key);
      if (value == null || value.isEmpty) return null;
      await _storage.delete(key: key);
      return value;
    } catch (_) {
      return null;
    }
  }

  /// When the app was launched by tapping a notification (cold
  /// start), return where it should go — or null when it was not
  /// launched by one of our notifications. A mark-as-read launch
  /// just deletes the in-app entry and returns null (no routing).
  /// A reply launch with inline text saves the reply first and
  /// still routes to the chat, so the reply is visible. A reply
  /// launch without inline text routes with [OsNotificationLaunch.
  /// focusComposer] so the composer opens focused. Never throws.
  static Future<OsNotificationLaunch?> consumeLaunchTarget() async {
    if (!Platform.isAndroid || !_initialized) return null;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details == null || !details.didNotificationLaunchApp) {
        return null;
      }
      final response = details.notificationResponse;
      if (response == null) return null;
      final action = parseResponse(response);
      if (action == null) return null;
      switch (action.kind) {
        case OsNotificationActionKind.markRead:
          await NotificationService().delete(action.target.notificationId);
          return null;
        case OsNotificationActionKind.reply:
          final text = action.replyText;
          if (text != null && text.isNotEmpty) {
            await saveInlineReply(action.target, text);
            return OsNotificationLaunch(target: action.target);
          }
          return OsNotificationLaunch(
            target: action.target,
            focusComposer: true,
          );
        case OsNotificationActionKind.tap:
          return OsNotificationLaunch(target: action.target);
      }
    } catch (_) {
      return null;
    }
  }
}

/// Background-isolate entry point for notification responses
/// while the app process is dead. Must stay a top-level function.
@pragma('vm:entry-point')
Future<void> osNotificationBackgroundResponse(
  NotificationResponse response,
) async {
  // 1.1.75 ROOT CAUSE (Aref 15:36: both shade buttons dead):
  // actions run in a background isolate where NO plugin is
  // registered until DartPluginRegistrant runs — every
  // FlutterSecureStorage call threw MissingPluginException,
  // swallowed by catch(_){}. Mark-read never tombstoned
  // (notification re-posted) and reply text was lost.
  WidgetsFlutterBinding.ensureInitialized();
  ui.DartPluginRegistrant.ensureInitialized();
  try {
    final action = OsNotificationService.parseResponse(response);
    if (action == null) return;
    await OsNotificationService.handleBackgroundAction(action);
  } catch (_) {}
}
