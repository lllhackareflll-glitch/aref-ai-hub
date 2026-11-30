import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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

  /// Show promo announcements from the bot (announcements.json).
  /// Off = no announcement banner is fetched or shown.
  final bool showAnnouncements;

  /// New accounts get the VPN kill switch on by default.
  final bool defaultRequireVpn;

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
    this.showAnnouncements = true,
    this.defaultRequireVpn = false,
  });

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
    bool? showAnnouncements,
    bool? defaultRequireVpn,
    bool clearSidebarImage = false,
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
        showAnnouncements: showAnnouncements ?? this.showAnnouncements,
        defaultRequireVpn: defaultRequireVpn ?? this.defaultRequireVpn,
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
  static const _showAnnouncementsKey = 'turkbot_show_announcements';
  static const _defaultRequireVpnKey = 'turkbot_default_require_vpn';
  static const _storage = FlutterSecureStorage();

  Future<AppSettings> load() async {
    final browser = await _storage.read(key: _browserKey) ?? 'chrome';
    final region = await _storage.read(key: _regionKey) ?? 'US-TX';
    final advanced = await _storage.read(key: _advancedModeKey);
    final sidebarColor =
        int.tryParse(await _storage.read(key: _sidebarColorKey) ?? '');
    final sidebarImage = await _storage.read(key: _sidebarImageKey);
    final helper = await _storage.read(key: _helperAgentKey);
    final defaultProvider =
        await _storage.read(key: _defaultProviderKey) ?? 'muse';
    final defaultModel = await _storage.read(key: _defaultModelKey);
    final density = await _storage.read(key: _densityKey) ?? 'comfortable';
    final textScale =
        double.tryParse(await _storage.read(key: _textScaleKey) ?? '');
    final ask = await _storage.read(key: _askBeforeOpenKey);
    final userName = await _storage.read(key: _userNameKey);
    final showAnnouncements = await _storage.read(key: _showAnnouncementsKey);
    final defaultRequireVpn = await _storage.read(key: _defaultRequireVpnKey);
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
      askBeforeOpeningWorkspace: ask != 'false',
      userName:
          (userName == null || userName.trim().isEmpty) ? 'طاها' : userName,
      showAnnouncements: showAnnouncements != 'false',
      defaultRequireVpn: defaultRequireVpn == 'true',
    );
  }

  Future<void> save(AppSettings s) async {
    await _storage.write(key: _browserKey, value: s.browserChoice);
    await _storage.write(key: _regionKey, value: s.defaultRegion);
    await _storage.write(
        key: _advancedModeKey, value: s.advancedMode ? 'true' : 'false');
    await _storage.write(
        key: _sidebarColorKey, value: s.sidebarColor.toString());
    if (s.sidebarImagePath == null) {
      await _storage.delete(key: _sidebarImageKey);
    } else {
      await _storage.write(key: _sidebarImageKey, value: s.sidebarImagePath!);
    }
    await _storage.write(
        key: _helperAgentKey, value: s.showHelperAgent ? 'true' : 'false');
    await _storage.write(key: _defaultProviderKey, value: s.defaultProvider);
    if (s.defaultModel == null) {
      await _storage.delete(key: _defaultModelKey);
    } else {
      await _storage.write(key: _defaultModelKey, value: s.defaultModel!);
    }
    await _storage.write(key: _densityKey, value: s.density);
    await _storage.write(key: _textScaleKey, value: s.textScale.toString());
    await _storage.write(key: _askBeforeOpenKey,
        value: s.askBeforeOpeningWorkspace ? 'true' : 'false');
    await _storage.write(key: _userNameKey, value: s.userName);
    await _storage.write(key: _showAnnouncementsKey,
        value: s.showAnnouncements ? 'true' : 'false');
    await _storage.write(key: _defaultRequireVpnKey,
        value: s.defaultRequireVpn ? 'true' : 'false');
  }
}
