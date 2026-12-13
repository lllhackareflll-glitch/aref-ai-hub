import 'package:aref_ai_hub/services/geo_spoof_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Geo Spoof on/off must be real (1.1.59): ON injects
/// geolocation + timezone + language matching the VPN exit
/// country; OFF injects nothing (effective settings disabled,
/// so the browser screen adds no override JS at all).
void main() {
  test('auto-vpn settings match exit country/city/timezone', () {
    final s = GeoSpoofSettings.fromExit(
      countryCode: 'DE',
      latitude: 50.1109,
      longitude: 8.6821,
      timezone: 'Europe/Berlin',
    );
    expect(s.enabled, isTrue);
    final js = s.toJs();
    expect(js, contains('50.1109'));
    expect(js, contains('8.6821'));
    expect(js, contains('Europe/Berlin'));
    expect(js, contains('de-DE'));
    expect(js, contains('navigator.geolocation'));
    expect(js, contains('Intl.DateTimeFormat'));
  });

  test('off preset is disabled: no override', () {
    final s = GeoSpoofSettings.presetSettings('off');
    expect(s.enabled, isFalse);
    final eff = GeoSpoofSettings.effectiveFor(
        'off', const GeoSpoofSettings(enabled: true));
    expect(eff.enabled, isFalse);
  });

  test('country preset carries its timezone/language', () {
    final s = GeoSpoofSettings.presetSettings('gb');
    expect(s.enabled, isTrue);
    expect(s.timezone, 'Europe/London');
    expect(s.language, 'en-GB');
  });

  test('auto-vpn and off are per-app choices in the picker', () {
    expect(GeoSpoofSettings.presetLabels.keys,
        containsAll(['auto-vpn', 'off']));
  });

  test('JS spoofs Date timezone offset + resolvedOptions (1.1.63)', () {
    final js = GeoSpoofSettings.fromExit(
            countryCode: 'US', timezone: 'America/New_York')
        .toJs();
    expect(js, contains('getTimezoneOffset'));
    expect(js, contains('resolvedOptions'));
    expect(js, contains('America/New_York'));
    expect(js, contains('en-US'));
  });
}
