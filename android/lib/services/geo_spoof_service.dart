import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Geo spoofing for the in-app WebView (no extension needed).
///
/// Real Chrome extensions only run inside desktop Chrome, never inside
/// an app's browser — so the app spoofs location itself: a small
/// JavaScript snippet overrides `navigator.geolocation` with the
/// coordinates the user picks here, and it is injected on every page
/// load in the workspace. The user controls every option by hand:
/// on/off, latitude, longitude, and a preset city.
///
/// HONEST SCOPE (D18): this overrides GPS COORDINATES ONLY.
/// Location still leaks via IP and timezone, and it is NOT "100%
/// US location". The WebRTC block in ProfileBrowserScreen is
/// best-effort (a race with page scripts) and disables voice/video
/// calls inside the browser — that tradeoff must stay visible in
/// the UI, not buried here.
///
/// This applies to the in-app WebView only. In a Chrome Custom Tab
/// (or on the computer, in real Chrome) the user can use a real
/// geo-spoof extension instead — the app cannot inject scripts there.
class GeoSpoofSettings {
  final bool enabled;
  final double latitude;
  final double longitude;

  const GeoSpoofSettings({
    this.enabled = false,
    this.latitude = 31.0,
    this.longitude = -100.0,
  });

  /// JavaScript that replaces the browser's real location with the
  /// chosen coordinates for every geolocation call on the page.
  String toJs() => '''
(function(){
  var pos = {coords:{latitude:$latitude, longitude:$longitude, accuracy:10, altitude:null, altitudeAccuracy:null, heading:null, speed:null}, timestamp: Date.now()};
  function ok(cb){ if(cb) cb(pos); }
  if (navigator.geolocation) {
    navigator.geolocation.getCurrentPosition = function(s,e,o){ ok(s); };
    navigator.geolocation.watchPosition = function(s,e,o){ ok(s); return 1; };
    navigator.geolocation.clearWatch = function(){};
  }
  window.__turkbotGeoSpoof = true;
})();
''';
}

/// Handy presets. Default is the user's home region: Texas, USA.
const geoPresets = {
  'تگزاس، آمریکا': (31.0, -100.0),
  'تهران': (35.6892, 51.3890),
  'لندن': (51.5074, -0.1278),
  'نیویورک': (40.7128, -74.0060),
  'دبی': (25.2048, 55.2708),
};

class GeoSpoofStore {
  static const _enabledKey = 'turkbot_geo_enabled';
  static const _latKey = 'turkbot_geo_lat';
  static const _lngKey = 'turkbot_geo_lng';
  static const _storage = FlutterSecureStorage();

  Future<GeoSpoofSettings> load() async {
    final enabled = await _storage.read(key: _enabledKey) == 'true';
    final lat = double.tryParse(await _storage.read(key: _latKey) ?? '') ?? 31.0;
    final lng =
        double.tryParse(await _storage.read(key: _lngKey) ?? '') ?? -100.0;
    return GeoSpoofSettings(enabled: enabled, latitude: lat, longitude: lng);
  }

  /// Returns false (never throws for a storage failure) when the
  /// geo settings cannot be written (#46, same class as
  /// AppSettingsStore.save).
  Future<bool> save(GeoSpoofSettings s) async {
    try {
      await _storage.write(
          key: _enabledKey, value: s.enabled ? 'true' : 'false');
      await _storage.write(key: _latKey, value: s.latitude.toString());
      await _storage.write(key: _lngKey, value: s.longitude.toString());
    } catch (_) {
      return false;
    }
    return true;
  }
}
