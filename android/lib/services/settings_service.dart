import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'safe_io.dart';

/// App-wide settings the user controls from the menu.
///
/// browserChoice is the EXTERNAL browser used only for the explicit
/// "open externally" action: 'chrome' (default), 'kiwi' (Android
/// only — installs real Chrome extensions) or 'firefox'. The main
/// browsing experience is always inside the app, in each account's
/// own isolated profile (ProfileBrowserScreen) — this setting never
/// chooses the in-app browser anymore. A legacy stored 'webview'
/// value resolves to 'chrome'.
class AppSettings {
  final String browserChoice; // 'chrome' | 'kiwi' | 'firefox'
  final String defaultRegion; // e.g. US-TX

  /// Advanced mode (MausBot-style): off = Simple — every agent
  /// uses the default AI/model and advanced options are hidden;
  /// on = the model picker, per-agent model and advanced options
  /// are shown. Default off.
  final bool advancedMode;

  /// Sidebar background colour (ARGB). Branding → رنگ ستون کناری.
  final int sidebarColor;

  /// Path of the picture faded into the top of the sidebar
  /// (Branding → عکس ستون کناری), picked with the file picker.
  /// Null = no picture.
  final String? sidebarImagePath;

  /// Show the built-in "راهنمای TurkBot" helper entry in the
  /// sidebar (opens the guide). MausBot's "Show MausBot in the
  /// sidebar" equivalent.
  final bool showHelperAgent;

  /// Defaults for new agents (Settings → عمومی): provider and
  /// model used by one-click creation.
  final String defaultProvider;
  final String? defaultModel;

  /// Sidebar row density: 'comfortable' (tall rows) or 'compact'.
  final String density;

  /// Text scale for the app (0.85–1.3).
  final double textScale;

  /// Ask/Auto default for the chat composer: true = Ask (the app
  /// asks before opening the agent's workspace when a message is
  /// sent), false = Auto (the workspace opens right away).
  final bool askBeforeOpeningWorkspace;

  /// Display name shown in the sidebar profile and greetings.
  final String userName;

  /// Path of the user's own profile photo (Profile / Settings →
  /// حساب شما), picked with [EditableAvatar] and copied into the
  /// app's own documents dir by AvatarService. Null = the letter
  /// avatar on the gold colour. Stored in the settings blob (and
  /// mirrored to a legacy key), so it survives app restarts.
  final String? userAvatarPath;

  /// Show promo announcements from the bot (announcements.json).
  /// Off = no announcement banner is fetched or shown.
  final bool showAnnouncements;

  /// New accounts get the VPN kill switch on by default.
  final bool defaultRequireVpn;

  /// §2 — conference auto-send (user override 2026-11-30 19:11):
  /// when a message is sent in a conference, the app sends it to
  /// each member's site automatically (one member at a time,
  /// visibly). Default ON. Off = the manual per-member workspace
  /// flow only. Never applies to the single-agent chat.
  final bool autoSendToMembers;

  /// UI style (Aref 20:23): true = new dashboard first page,
  /// false = old style (sidebar list first). User chooses.
  final bool dashboardStyleNew;

  /// Intermediate agent/workspace page (Aref 23:55):
  /// true = show خلاصه/ثبت پاسخ/باز کردن فضای کاری page
  /// when opening a section; false = tap goes DIRECTLY
  /// into the web/app/agent, skipping that page. All
  /// apps/webs/agents, persisted. Default true (current).
  final bool showIntermediatePage;

  const AppSettings({
    this.browserChoice = 'chrome',
    this.defaultRegion = 'US-TX',
    this.advancedMode = false,
    this.sidebarColor = 0xFF2B1752,
    this.sidebarImagePath,
    this.showHelperAgent = true,
    this.defaultProvider = 'muse',
    this.defaultModel,
    this.density = 'comfortable',
    this.textScale = 1.0,
    this.askBeforeOpeningWorkspace = false,
    this.userName = 'طاها',
    this.userAvatarPath,
    this.showAnnouncements = true,
    this.defaultRequireVpn = false,
    this.autoSendToMembers = true,
    this.dashboardStyleNew = true,
    this.showIntermediatePage = true,
  });

  Map<String, dynamic> toJson() => {
        'browser_choice': browserChoice,
        'default_region': defaultRegion,
        'advanced_mode': advancedMode,
        'sidebar_color': sidebarColor,
        'sidebar_image_path': sidebarImagePath,
        'show_helper_agent': showHelperAgent,
        'default_provider': defaultProvider,
        'default_model': defaultModel,
        'density': density,
        'text_scale': textScale,
        'ask_before_opening_workspace': askBeforeOpeningWorkspace,
        'user_name': userName,
        'user_avatar_path': userAvatarPath,
        'show_announcements': showAnnouncements,
        'default_require_vpn': defaultRequireVpn,
        'auto_send_to_members': autoSendToMembers,
        'dashboard_style_new': dashboardStyleNew,
        'show_intermediate_page': showIntermediatePage,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    final textScaleRaw = j['text_scale'];
    final textScale = textScaleRaw is num ? textScaleRaw.toDouble() : 1.0;
    return AppSettings(
      browserChoice: (j['browser_choice'] as Object?)?.toString() ?? 'chrome',
      defaultRegion: (j['default_region'] as Object?)?.toString() ?? 'US-TX',
      advancedMode: _asBool(j['advanced_mode'], false),
      sidebarColor: (j['sidebar_color'] as num?)?.toInt() ?? 0xFF2B1752,
      sidebarImagePath: (j['sidebar_image_path'] as Object?)?.toString(),
      showHelperAgent: _asBool(j['show_helper_agent'], true),
      defaultProvider:
          (j['default_provider'] as Object?)?.toString() ?? 'muse',
      defaultModel: (j['default_model'] as Object?)?.toString(),
      density: (j['density'] as Object?)?.toString() ?? 'comfortable',
      textScale:
          (textScale < 0.85 || textScale > 1.3) ? 1.0 : textScale,
      askBeforeOpeningWorkspace: _asBool(
          j['ask_before_opening_workspace'], false),
      userName: (j['user_name'] as Object?)?.toString() ?? 'طاها',
      userAvatarPath: (j['user_avatar_path'] as Object?)?.toString(),
      showAnnouncements: _asBool(j['show_announcements'], true),
      defaultRequireVpn: _asBool(j['default_require_vpn'], false),
      autoSendToMembers: _asBool(j['auto_send_to_members'], true),
      dashboardStyleNew: _asBool(j['dashboard_style_new'], true),
      showIntermediatePage: _asBool(j['show_intermediate_page'], true),
    );
  }

  static bool _asBool(Object? v, bool fallback) {
    if (v is bool) return v;
    if (v is String) return v.toLowerCase() == 'true';
    if (v is num) return v != 0;
    return fallback;
  }

  AppSettings copyWith({
    String? browserChoice,
    String? defaultRegion,
    bool? advancedMode,
    int? sidebarColor,
    String? sidebarImagePath,
    bool? showHelperAgent,
    String? defaultProvider,
    String? defaultModel,
    String? density,
    double? textScale,
    bool? askBeforeOpeningWorkspace,
    String? userName,
    String? userAvatarPath,
    bool? showAnnouncements,
    bool? defaultRequireVpn,
    bool? autoSendToMembers,
    bool? dashboardStyleNew,
    bool? showIntermediatePage,
    bool clearSidebarImage = false,
    bool clearUserAvatar = false,
    bool clearDefaultModel = false,
  }) =>
      AppSettings(
        browserChoice: browserChoice ?? this.browserChoice,
        defaultRegion: defaultRegion ?? this.defaultRegion,
        advancedMode: advancedMode ?? this.advancedMode,
        sidebarColor: sidebarColor ?? this.sidebarColor,
        sidebarImagePath: clearSidebarImage
            ? null
            : (sidebarImagePath ?? this.sidebarImagePath),
        showHelperAgent: showHelperAgent ?? this.showHelperAgent,
        defaultProvider: defaultProvider ?? this.defaultProvider,
        defaultModel:
            clearDefaultModel ? null : (defaultModel ?? this.defaultModel),
        density: density ?? this.density,
        textScale: textScale ?? this.textScale,
        askBeforeOpeningWorkspace:
            askBeforeOpeningWorkspace ?? this.askBeforeOpeningWorkspace,
        userName: userName ?? this.userName,
        userAvatarPath: clearUserAvatar
            ? null
            : (userAvatarPath ?? this.userAvatarPath),
        showAnnouncements: showAnnouncements ?? this.showAnnouncements,
        defaultRequireVpn: defaultRequireVpn ?? this.defaultRequireVpn,
        autoSendToMembers: autoSendToMembers ?? this.autoSendToMembers,
        dashboardStyleNew: dashboardStyleNew ?? this.dashboardStyleNew,
        showIntermediatePage:
            showIntermediatePage ?? this.showIntermediatePage,
      );
}

class AppSettingsStore {
  static const _browserKey = 'turkbot_browser_choice';
  static const _regionKey = 'turkbot_default_region';
  static const _advancedModeKey = 'turkbot_advanced_mode';
  static const _sidebarColorKey = 'turkbot_sidebar_color';
  static const _sidebarImageKey = 'turkbot_sidebar_image';
  static const _helperAgentKey = 'turkbot_show_helper_agent';
  static const _defaultProviderKey = 'turkbot_default_provider';
  static const _defaultModelKey = 'turkbot_default_model';
  static const _densityKey = 'turkbot_density';
  static const _textScaleKey = 'turkbot_text_scale';
  static const _askBeforeOpenKey = 'turkbot_ask_before_open';
  static const _userNameKey = 'turkbot_user_name';
  static const _userAvatarKey = 'turkbot_user_avatar';
  static const _showAnnouncementsKey = 'turkbot_show_announcements';
  static const _defaultRequireVpnKey = 'turkbot_default_require_vpn';
  static const _autoSendToMembersKey = 'turkbot_auto_send_to_members';
  static const _storage = FlutterSecureStorage();

  /// Single-blob key (L10). New saves write ONE JSON blob here;
  /// the 14 legacy keys stay as a read fallback until the blob
  /// has been verified written, then they are left stale (never
  /// deleted — deleting them before the blob is proven would risk
  /// losing settings on a failed write).
  static const _blobKey = 'turkbot_settings_blob';
  static const _blobBackupKey = 'turkbot_settings_blob.bak';

  Future<String?> _readTimed(String key) => withTimeout(
        _storage.read(key: key),
        timeout: const Duration(seconds: 10),
        onTimeout: () => null,
      );

  Future<AppSettings> load() async {
    // Prefer the single blob (L10).
    try {
      final blob = await _readTimed(_blobKey);
      if (blob != null && blob.isNotEmpty) {
        final decoded = jsonDecode(blob);
        if (decoded is Map<String, dynamic>) {
          return AppSettings.fromJson(decoded);
        }
      }
    } catch (_) {
      // Fall through to the legacy keys.
    }
    // Legacy path: 14 keys in PARALLEL with a timeout each (L10/L17),
    // never 14 sequential awaits in a critical load chain.
    final values = await Future.wait([
      _readTimed(_browserKey),
      _readTimed(_regionKey),
      _readTimed(_advancedModeKey),
      _readTimed(_sidebarColorKey),
      _readTimed(_sidebarImageKey),
      _readTimed(_helperAgentKey),
      _readTimed(_defaultProviderKey),
      _readTimed(_defaultModelKey),
      _readTimed(_densityKey),
      _readTimed(_textScaleKey),
      _readTimed(_askBeforeOpenKey),
      _readTimed(_userNameKey),
      _readTimed(_userAvatarKey),
      _readTimed(_showAnnouncementsKey),
      _readTimed(_defaultRequireVpnKey),
      _readTimed(_autoSendToMembersKey),
    ]);
    final browser = values[0] ?? 'chrome';
    final region = values[1] ?? 'US-TX';
    final advanced = values[2];
    final sidebarColor = int.tryParse(values[3] ?? '');
    final sidebarImage = values[4];
    final helper = values[5];
    final defaultProvider = values[6] ?? 'muse';
    final defaultModel = values[7];
    final density = values[8] ?? 'comfortable';
    final textScale = double.tryParse(values[9] ?? '');
    final ask = values[10];
    final userName = values[11];
    final userAvatar = values[12];
    final showAnnouncements = values[13];
    final defaultRequireVpn = values[14];
    final autoSendToMembers = values[15];
    return AppSettings(
      browserChoice:
          (browser == 'kiwi' || browser == 'firefox') ? browser : 'chrome',
      defaultRegion: region,
      advancedMode: advanced == 'true',
      sidebarColor: sidebarColor ?? 0xFF2B1752,
      sidebarImagePath:
          (sidebarImage == null || sidebarImage.isEmpty) ? null : sidebarImage,
      showHelperAgent: helper != 'false',
      defaultProvider: defaultProvider,
      defaultModel:
          (defaultModel == null || defaultModel.isEmpty) ? null : defaultModel,
      density: (density == 'compact') ? 'compact' : 'comfortable',
      textScale: (textScale == null || textScale < 0.85 || textScale > 1.3)
          ? 1.0
          : textScale,
      askBeforeOpeningWorkspace: ask == 'true',
      userName:
          (userName == null || userName.trim().isEmpty) ? 'طاها' : userName,
      userAvatarPath:
          (userAvatar == null || userAvatar.isEmpty) ? null : userAvatar,
      showAnnouncements: showAnnouncements != 'false',
      defaultRequireVpn: defaultRequireVpn == 'true',
      // §2: default ON — a legacy install never stored the key.
      autoSendToMembers: autoSendToMembers != 'false',
    );
  }

  /// One atomic-ish write (L10): a single JSON blob under one
  /// key. The previous blob is kept under .bak first, so a kill
  /// mid-write cannot leave a mixed old/new settings state (the
  /// old 14-write save could). Legacy keys are ALSO written (best
  /// effort, in parallel) so an older build reading this device
  /// still sees the new values; load() prefers the blob.
  /// Returns false (never throws for a storage failure) when the
  /// blob cannot be written, so callers can show an error instead
  /// of a false success (#46).
  Future<bool> save(AppSettings s) async {
    final blob = jsonEncode(s.toJson());
    try {
      final previous = await _readTimed(_blobKey);
      if (previous != null && previous.isNotEmpty) {
        await _storage.write(key: _blobBackupKey, value: previous);
      }
      await _storage.write(key: _blobKey, value: blob);
    } catch (_) {
      return false;
    }
    try {
      await Future.wait([
        _storage.write(key: _browserKey, value: s.browserChoice),
        _storage.write(key: _regionKey, value: s.defaultRegion),
        _storage.write(
            key: _advancedModeKey, value: s.advancedMode ? 'true' : 'false'),
        _storage.write(
            key: _sidebarColorKey, value: s.sidebarColor.toString()),
        if (s.sidebarImagePath == null)
          _storage.delete(key: _sidebarImageKey)
        else
          _storage.write(key: _sidebarImageKey, value: s.sidebarImagePath!),
        _storage.write(
            key: _helperAgentKey,
            value: s.showHelperAgent ? 'true' : 'false'),
        _storage.write(key: _defaultProviderKey, value: s.defaultProvider),
        if (s.defaultModel == null)
          _storage.delete(key: _defaultModelKey)
        else
          _storage.write(key: _defaultModelKey, value: s.defaultModel!),
        _storage.write(key: _densityKey, value: s.density),
        _storage.write(key: _textScaleKey, value: s.textScale.toString()),
        _storage.write(key: _askBeforeOpenKey,
            value: s.askBeforeOpeningWorkspace ? 'true' : 'false'),
        _storage.write(key: _userNameKey, value: s.userName),
        if (s.userAvatarPath == null)
          _storage.delete(key: _userAvatarKey)
        else
          _storage.write(key: _userAvatarKey, value: s.userAvatarPath!),
        _storage.write(key: _showAnnouncementsKey,
            value: s.showAnnouncements ? 'true' : 'false'),
        _storage.write(key: _defaultRequireVpnKey,
            value: s.defaultRequireVpn ? 'true' : 'false'),
        _storage.write(key: _autoSendToMembersKey,
            value: s.autoSendToMembers ? 'true' : 'false'),
      ]);
    } catch (_) {
      // Legacy mirror is best-effort; the blob already saved.
    }
    return true;
  }
}
