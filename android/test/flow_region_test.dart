import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/models/account.dart';
import 'dart:io';

AgentAccount acc(String slug, {String? geo, bool vpn = false}) => AgentAccount(
      id: 'a1', providerSlug: slug, displayName: slug, status: 'connected',
      region: 'US', geoPreset: geo, requireVpn: vpn);

void main() {
  test('Flow defaults to auto-vpn geo + VPN gate (1.1.67)', () {
    final f = acc('flow');
    expect(f.effectiveGeoPreset, 'auto-vpn');
    expect(f.effectiveRequireVpn, isTrue);
  });
  test('explicit off wins for Flow', () {
    expect(acc('flow', geo: 'off').effectiveGeoPreset, 'off');
  });
  test('WhatsApp unchanged defaults', () {
    final w = acc('whatsapp');
    expect(w.effectiveGeoPreset, isNull);
    expect(w.effectiveRequireVpn, isFalse);
  });
  test('desktop UA for Flow/Grok/Gemini hosts', () {
    for (final u in ['https://labs.google/flow?hl=en','https://flow.google.com/','https://grok.com/','https://gemini.google.com/']) {
      expect(AgentAccount.needsDesktopUserAgent(desktopMode: false, url: u), isTrue, reason: u);
    }
  });
  test('messenger capture never records outgoing bubbles', () {
    final src = File('lib/services/workspace_capture_service.dart').readAsStringSync();
    final js = src.substring(src.indexOf('_messengerCaptureJs'));
    // 1.1.69 proven-incoming classification.
    expect(js.contains("indexOf('true_')"), isTrue);
    expect(js.contains("indexOf('false_')"), isTrue);
    expect(js.contains('tail-out'), isTrue);
    expect(js.contains('tail-in'), isTrue);
  });
}
