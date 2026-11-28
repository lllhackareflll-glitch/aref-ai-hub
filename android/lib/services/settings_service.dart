import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// App-wide settings the user controls from the menu.
///
/// browserChoice: 'chrome' (default) opens providers in real Chrome —
/// a Chrome Custom Tab on Android, the system browser on Windows —
/// because the in-app WebView kept getting blocked or showing
/// ERR_CACHE_MISS. 'webview' uses the in-app browser instead.
/// 'kiwi' (Android only) opens providers in Kiwi Browser, the mobile
/// browser that installs real Chrome extensions — phone Chrome itself
/// does not support extensions.
class AppSettings {
  final String browserChoice; // 'chrome' | 'webview' | 'kiwi'
  final String defaultRegion; // e.g. US-TX

  const AppSettings({
    this.browserChoice = 'chrome',
    this.defaultRegion = 'US-TX',
  });

  AppSettings copyWith({String? browserChoice, String? defaultRegion}) =>
      AppSettings(
        browserChoice: browserChoice ?? this.browserChoice,
        defaultRegion: defaultRegion ?? this.defaultRegion,
      );
}

class AppSettingsStore {
  static const _browserKey = 'turkbot_browser_choice';
  static const _regionKey = 'turkbot_default_region';
  static const _storage = FlutterSecureStorage();

  Future<AppSettings> load() async {
    final browser = await _storage.read(key: _browserKey) ?? 'chrome';
    final region = await _storage.read(key: _regionKey) ?? 'US-TX';
    return AppSettings(
      browserChoice: (browser == 'webview' || browser == 'kiwi')
          ? browser
          : 'chrome',
      defaultRegion: region,
    );
  }

  Future<void> save(AppSettings s) async {
    await _storage.write(key: _browserKey, value: s.browserChoice);
    await _storage.write(key: _regionKey, value: s.defaultRegion);
  }
}
