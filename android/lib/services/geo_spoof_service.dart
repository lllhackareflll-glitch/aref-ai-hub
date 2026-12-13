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

  /// IANA timezone + BCP-47 language matching the fake country
  /// (1.1.58). Sites cross-check IP country against timezone and
  /// language; spoofing GPS alone while timezone stayed
  /// Asia/Tehran and language fa-IR was an obvious mismatch.
  /// NOTE: none of this changes the exit IP — a site that
  /// region-locks by IP (Google Flow, Grok) still needs the
  /// traffic itself to exit in a supported country (VPN/proxy).
  final String timezone;
  final String language;

  const GeoSpoofSettings({
    this.enabled = false,
    this.latitude = 31.0,
    this.longitude = -100.0,
    this.timezone = 'America/Chicago',
    this.language = 'en-US',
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
  try {
    var tz = '$timezone', lang = '$language';
    var OrigDTF = Intl.DateTimeFormat;
    Intl.DateTimeFormat = function(locales, options) {
      options = options || {};
      if (!options.timeZone) options.timeZone = tz;
      return new OrigDTF(locales || lang, options);
    };
    Intl.DateTimeFormat.prototype = OrigDTF.prototype;
    Intl.DateTimeFormat.supportedLocalesOf = OrigDTF.supportedLocalesOf;
    // resolvedOptions().timeZone is what fingerprint/region
    // checks actually read (1.1.63).
    var origResolved = OrigDTF.prototype.resolvedOptions;
    OrigDTF.prototype.resolvedOptions = function() {
      var o = origResolved.call(this);
      o.timeZone = tz; o.locale = lang;
      return o;
    };
    // Date.getTimezoneOffset must agree with the spoofed zone
    // (1.1.63): Intl alone left the real offset (e.g. Tehran
    // -210) visible to any site that checks it. Compute the
    // target zone's offset for the date in question via Intl.
    function tzOffsetMinutes(date) {
      try {
        var parts = new OrigDTF('en-US', {timeZone: tz, hourCycle: 'h23',
          year: 'numeric', month: '2-digit', day: '2-digit',
          hour: '2-digit', minute: '2-digit', second: '2-digit'})
          .formatToParts(date);
        var m = {};
        parts.forEach(function(p){ m[p.type] = p.value; });
        var asUTC = Date.UTC(+m.year, +m.month - 1, +m.day,
          +m.hour % 24, +m.minute, +m.second);
        return Math.round((date.getTime() - asUTC) / 60000);
      } catch (e) { return null; }
    }
    var origGetOffset = Date.prototype.getTimezoneOffset;
    Date.prototype.getTimezoneOffset = function() {
      var v = tzOffsetMinutes(this);
      return v === null ? origGetOffset.call(this) : v;
    };
    Object.defineProperty(navigator, 'language', {get: function(){ return lang; }});
    Object.defineProperty(navigator, 'languages', {get: function(){ return [lang, 'en']; }});
  } catch (e) {}
  window.__turkbotGeoSpoof = true;
})();
''';

  /// Per-account fake location (stored on the account as
  /// `geo_preset`). Null = follow the global setting. 'off' = no
  /// spoof for this account (the site sees the real location, so
  /// e.g. WhatsApp defaults to the user's own country instead
  /// of America). Any other key is a country below — the user
  /// picks the country when adding the account (e.g. Rubika)
  /// and saves it, so each app can have its own fake location
  /// to get around that app's region limits.
  ///
  /// HONEST SCOPE: this spoofs GPS coordinates only. A site that
  /// checks the IP address still sees the VPN/proxy IP, not this
  /// country — so it helps where the app uses GPS, not where it
  /// uses IP geolocation.
  static const Map<String, String> presetLabels = {
    'auto-vpn': '✅ روشن — خودکار هماهنگ با کشور سرور VPN',
    'off': '☐ خاموش — موقعیت واقعی (بدون جعل)',
    'ir': 'ایران — تهران',
    'us-ny': 'آمریکا — نیویورک',
    'us-tx': 'آمریکا — تگزاس',
    'us-ca': 'آمریکا — کالیفرنیا',
    'gb': 'انگلستان — لندن',
    'ae': 'امارات — دبی',
    'sa': 'عربستان — ریاض',
    'qa': 'قطر — دوحه',
    'tr': 'ترکیه — استانبول',
    'iq': 'عراق — بغداد',
    'af': 'افغانستان — کابل',
    'pk': 'پاکستان — کراچی',
    'de': 'آلمان — برلین',
    'fr': 'فرانسه — پاریس',
    'nl': 'هلند — آمستردام',
    'ch': 'سوئیس — زوریخ',
    'it': 'ایتالیا — رم',
    'es': 'اسپانیا — مادرید',
    'se': 'سوئد — استکهلم',
    'pl': 'لهستان — ورشو',
    'ua': 'اوکراین — کیف',
    'ru': 'روسیه — مسکو',
    'ca': 'کانادا — تورنتو',
    'br': 'برزیل — سائو پائولو',
    'cn': 'چین — پکن',
    'jp': 'ژاپن — توکیو',
    'kr': 'کره جنوبی — سئول',
    'in': 'هند — بمبئی',
    'au': 'استرالیا — سیدنی',
    'eg': 'مصر — قاهره',
  };

  /// Coordinates for each per-account preset key above.
  static const Map<String, (double, double)> presetCoords = {
    'ir': (35.6892, 51.3890),
    'us-ny': (40.7128, -74.0060),
    'us-tx': (31.0, -100.0),
    'us-ca': (34.0522, -118.2437),
    'gb': (51.5074, -0.1278),
    'ae': (25.2048, 55.2708),
    'sa': (24.7136, 46.6753),
    'qa': (25.2854, 51.5310),
    'tr': (41.0082, 28.9784),
    'iq': (33.3152, 44.3661),
    'af': (34.5553, 69.2075),
    'pk': (24.8607, 67.0011),
    'de': (52.5200, 13.4050),
    'fr': (48.8566, 2.3522),
    'nl': (52.3676, 4.9041),
    'ch': (47.3769, 8.5417),
    'it': (41.9028, 12.4964),
    'es': (40.4168, -3.7038),
    'se': (59.3293, 18.0686),
    'pl': (52.2297, 21.0122),
    'ua': (50.4501, 30.5234),
    'ru': (55.7558, 37.6173),
    'ca': (43.6532, -79.3832),
    'br': (-23.5505, -46.6333),
    'cn': (39.9042, 116.4074),
    'jp': (35.6762, 139.6503),
    'kr': (37.5665, 126.9780),
    'in': (19.0760, 72.8777),
    'au': (-33.8688, 151.2093),
    'eg': (30.0444, 31.2357),
  };

  static const Map<String, (String, String)> presetTzLang = {
    'ir': ('Asia/Tehran', 'fa-IR'),
    'us-ny': ('America/New_York', 'en-US'),
    'us-tx': ('America/Chicago', 'en-US'),
    'us-ca': ('America/Los_Angeles', 'en-US'),
    'gb': ('Europe/London', 'en-GB'),
    'ae': ('Asia/Dubai', 'ar-AE'),
    'sa': ('Asia/Riyadh', 'ar-SA'),
    'qa': ('Asia/Qatar', 'ar-QA'),
    'tr': ('Europe/Istanbul', 'tr-TR'),
    'iq': ('Asia/Baghdad', 'ar-IQ'),
    'af': ('Asia/Kabul', 'fa-AF'),
    'pk': ('Asia/Karachi', 'ur-PK'),
    'de': ('Europe/Berlin', 'de-DE'),
    'fr': ('Europe/Paris', 'fr-FR'),
    'nl': ('Europe/Amsterdam', 'nl-NL'),
    'ch': ('Europe/Zurich', 'de-CH'),
    'it': ('Europe/Rome', 'it-IT'),
    'es': ('Europe/Madrid', 'es-ES'),
    'se': ('Europe/Stockholm', 'sv-SE'),
    'pl': ('Europe/Warsaw', 'pl-PL'),
    'ua': ('Europe/Kyiv', 'uk-UA'),
    'ru': ('Europe/Moscow', 'ru-RU'),
    'ca': ('America/Toronto', 'en-CA'),
    'br': ('America/Sao_Paulo', 'pt-BR'),
    'cn': ('Asia/Shanghai', 'zh-CN'),
    'jp': ('Asia/Tokyo', 'ja-JP'),
    'kr': ('Asia/Seoul', 'ko-KR'),
    'in': ('Asia/Kolkata', 'en-IN'),
    'au': ('Australia/Sydney', 'en-AU'),
    'eg': ('Africa/Cairo', 'ar-EG'),
  };

  /// Settings for one per-account preset key. Unknown keys fall
  /// back to no spoof rather than a wrong country.
  static GeoSpoofSettings presetSettings(String preset) {
    if (preset == 'off') return const GeoSpoofSettings(enabled: false);
    final c = presetCoords[preset];
    if (c == null) {
      // Back-compat for the short-lived 5-preset keys.
      switch (preset) {
        case 'tehran':
          return const GeoSpoofSettings(
              enabled: true, latitude: 35.6892, longitude: 51.3890);
        case 'newyork':
          return const GeoSpoofSettings(
              enabled: true, latitude: 40.7128, longitude: -74.0060);
        case 'texas':
          return const GeoSpoofSettings(
              enabled: true, latitude: 31.0, longitude: -100.0);
        case 'london':
          return const GeoSpoofSettings(
              enabled: true, latitude: 51.5074, longitude: -0.1278);
        case 'dubai':
          return const GeoSpoofSettings(
              enabled: true, latitude: 25.2048, longitude: 55.2708);
        default:
          return const GeoSpoofSettings(enabled: false);
      }
    }
    final tz = presetTzLang[preset];
    return GeoSpoofSettings(
        enabled: true,
        latitude: c.$1,
        longitude: c.$2,
        timezone: tz?.$1 ?? 'America/Chicago',
        language: tz?.$2 ?? 'en-US');
  }

  /// Language for an exit country code (auto-vpn mode).
  static String languageForCountry(String cc) {
    const map = {
      'US': 'en-US', 'GB': 'en-GB', 'DE': 'de-DE', 'FR': 'fr-FR',
      'NL': 'nl-NL', 'CH': 'de-CH', 'IT': 'it-IT', 'ES': 'es-ES',
      'SE': 'sv-SE', 'PL': 'pl-PL', 'UA': 'uk-UA', 'RU': 'ru-RU',
      'CA': 'en-CA', 'BR': 'pt-BR', 'CN': 'zh-CN', 'JP': 'ja-JP',
      'KR': 'ko-KR', 'IN': 'en-IN', 'AU': 'en-AU', 'AE': 'ar-AE',
      'SA': 'ar-SA', 'QA': 'ar-QA', 'TR': 'tr-TR', 'IQ': 'ar-IQ',
      'AF': 'fa-AF', 'PK': 'ur-PK', 'EG': 'ar-EG', 'IR': 'fa-IR',
    };
    return map[cc.toUpperCase()] ?? 'en-US';
  }

  /// Build spoof settings matching the VPN exit itself
  /// (1.1.59, user order: exactly like the Chrome GeoSpoof
  /// extension — after turning the VPN on, browser location
  /// is seen as the VPN server country/city).
  static GeoSpoofSettings fromExit({
    required String countryCode,
    double? latitude,
    double? longitude,
    String timezone = '',
  }) {
    return GeoSpoofSettings(
      enabled: true,
      latitude: latitude ?? 31.0,
      longitude: longitude ?? -100.0,
      timezone: timezone.isEmpty ? 'America/Chicago' : timezone,
      language: languageForCountry(countryCode),
    );
  }

  /// Effective geo settings for an account: its own preset wins;
  /// a null preset falls back to the global setting.
  static GeoSpoofSettings effectiveFor(
      String? preset, GeoSpoofSettings global) {
    if (preset == null) return global;
    return presetSettings(preset);
  }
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
