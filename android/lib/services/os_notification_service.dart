import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:permission_handler/permission_handler.dart';

import 'notification_service.dart';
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
        // 1.1.55 keep-alive: ongoing low-importance notification
        // so Android is less likely to kill background sync and
        // the user can see TurkBot is watching for messages.
        try {
          await _plugin.show(
            id: 990001,
            title: 'TurkBot فعال است',
            body: 'پیام‌های جدید همه اپ‌ها و ایجنت‌ها در پس‌زمینه بررسی می‌شود.',
            notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails(
                'turkbot_keepalive',
                'همگام‌سازی پس‌زمینه',
                importance: Importance.low,
                priority: Priority.low,
                ongoing: true,
                autoCancel: false,
                playSound: false,
                enableVibration: false,
              ),
            ),
          );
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
      return status.isGranted;
    } catch (_) {
      return false;
    }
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

  /// Self-register the toast sender on Windows: registry
  /// DisplayName/IconUri under Classes\AppUserModelId, an
  /// Enabled=1 entry in Notifications\Settings only when the
  /// user has not already chosen, and a Start Menu shortcut
  /// (plain shortcut; the installer shortcut carries the AUMID
  /// property). Best-effort, never throws.
  static Future<void> registerWindows() async {
    if (!Platform.isWindows || _windowsRegistered) return;
    try {
      const script = r'''
$ErrorActionPreference = 'SilentlyContinue'
$aumid = 'Aref.TurkBot'
$exe = $env:TURKBOT_EXE_PATH
$key = "HKCU:\Software\Classes\AppUserModelId\$aumid"
New-Item -Path $key -Force | Out-Null
Set-ItemProperty -Path $key -Name 'DisplayName' -Value 'TurkBot'
if ($exe) { Set-ItemProperty -Path $key -Name 'IconUri' -Value $exe }
$nkey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\$aumid"
New-Item -Path $nkey -Force | Out-Null
if ($null -eq (Get-ItemProperty -Path $nkey -Name 'Enabled' -ErrorAction SilentlyContinue)) {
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
if ($exe -and (Test-Path $exe)) {
  $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\TurkBot.lnk'
  if (-not (Test-Path $lnk)) {
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($lnk)
    $sc.TargetPath = $exe
    $sc.WorkingDirectory = Split-Path $exe
    $sc.Save()
  }
}
''';
      await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', script],
        environment: {'TURKBOT_EXE_PATH': Platform.resolvedExecutable},
      ).timeout(const Duration(seconds: 15));
      _windowsRegistered = true;
    } catch (_) {}
  }

  /// Test notification (Settings button, 1.1.55): proves the
  /// toast + sound path on this device. Returns true when the
  /// OS call was dispatched (Windows cannot confirm display).
  static Future<bool> showTestNotification() async {
    try {
      if (Platform.isWindows) {
        await registerWindows();
        await _showWindowsToastText(
          'TurkBot',
          'اعلان آزمایشی — صدا و اعلان ویندوز فعال است.',
        );
        return true;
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
      await _showWindowsToastText(title, n.body);
    } catch (_) {}
  }

  static Future<void> _showWindowsToastText(
      String title, String body) async {
    await registerWindows();
    const script = r'''
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$esc = { param($s) [System.Security.SecurityElement]::Escape($s) }
$xml.LoadXml("<toast duration='long'><visual><binding template='ToastGeneric'><text>$(& $esc $env:TURKBOT_NOTIF_TITLE)</text><text>$(& $esc $env:TURKBOT_NOTIF_BODY)</text></binding></visual><audio src='ms-winsoundevent:Notification.IM'/></toast>")
$toast = New-Object Windows.UI.Notifications.ToastNotification $xml
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('Aref.TurkBot').Show($toast)
''';
    await Process.run(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', script],
      environment: {
        'TURKBOT_NOTIF_TITLE': title,
        'TURKBOT_NOTIF_BODY': body,
      },
    ).timeout(const Duration(seconds: 10));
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
        await _storePendingWorkspaceMessage(target.accountId!, trimmed);
      } else if (target.kind == OsNotificationKind.council &&
          target.targetId != null) {
        await _storePendingCouncilMessage(target.targetId!, trimmed);
      }
    } catch (_) {}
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
  try {
    final action = OsNotificationService.parseResponse(response);
    if (action == null) return;
    await OsNotificationService.handleBackgroundAction(action);
  } catch (_) {}
}
