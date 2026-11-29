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
      browserChoice:
          (browser == 'kiwi' || browser == 'firefox') ? browser : 'chrome',
      defaultRegion: region,
    );
  }

  Future<void> save(AppSettings s) async {
    await _storage.write(key: _browserKey, value: s.browserChoice);
    await _storage.write(key: _regionKey, value: s.defaultRegion);
  }
}
