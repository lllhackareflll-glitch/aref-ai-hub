import 'package:flutter_test/flutter_test.dart';
import 'package:aref_ai_hub/services/vpn_guard_service.dart';

void main() {
  group('VpnStatus.vpnConnected derives from verified exit country', () {
    test('US exit => connected even when transport flag missed it', () {
      // Aref PC 2026-12-13 18:13: VPN connected United States
      // 84.233.199.96, page said «فیلترشکن: وصل نیست».
      const status = VpnStatus(
        vpnTransport: false,
        ipInfo: IpInfo(
            ip: '84.233.199.96', countryCode: 'US', countryName: 'US'),
      );
      expect(status.vpnConnected, isTrue);
      expect(status.safe, isTrue);
    });
    test('Iran exit => not connected even with VPN transport up', () {
      const status = VpnStatus(
        vpnTransport: true,
        ipInfo:
            IpInfo(ip: '5.0.0.1', countryCode: 'IR', countryName: 'Iran'),
      );
      expect(status.vpnConnected, isFalse);
      expect(status.safe, isFalse);
    });
    test('no verified exit => not connected', () {
      const status = VpnStatus(vpnTransport: true);
      expect(status.vpnConnected, isFalse);
    });
  });
}
