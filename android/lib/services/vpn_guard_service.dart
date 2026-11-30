import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// VPN / IP-leak guard for the per-account "only with VPN" kill switch.
///
/// The app does NOT create a VPN and never will: the IP itself comes
/// from the device's network / VPN. What this service does is VERIFY,
/// before a gated account's page is allowed to load at all, that a
/// VPN transport is up AND the public exit IP is not Iranian — so a
/// page can never see the phone/SIM (Iran) IP. Together with the
/// geo-spoof (US coordinates) and the WebRTC block in
/// ProfileBrowserScreen, this is what keeps the location private.
///
/// Check order in [isVpnActive]:
/// 1. connectivity_plus: is a `vpn` transport in the active list?
///    No -> false immediately, no network call spent (Android).
/// 2. VPN transport up -> look up the public IP country (ipapi.co,
///    free, no key, 6s timeout). Country IR -> false (the tunnel
///    exits in Iran, or the "VPN" is not routing traffic).
///    Any other country -> true.
/// 3. The IP lookup itself failed (no network / API blocked) ->
///    trust the transport flag alone.
///
/// Windows exception: connectivity_plus VPN detection on Windows is
/// unreliable (it reports adapters, and a VPN often shows up as
/// ethernet/wifi instead of vpn) — a strict transport fast-fail
/// would block a working VPN forever. So on Windows the transport
/// flag is NOT a fast fail: the IP-country check is the ground
/// truth there. A US exit IP means the traffic is going through the
/// VPN even if the transport flag missed it; an Iranian exit IP
/// blocks the account. [checkStatus] returns both values separately
/// in the UI so the user can see which half failed.
class IpInfo {
  final String ip;
  final String countryCode; // e.g. 'US', 'IR'
  final String countryName;
  const IpInfo({
    required this.ip,
    required this.countryCode,
    required this.countryName,
  });

  bool get isIran => countryCode.toUpperCase() == 'IR';
  bool get isUsa => countryCode.toUpperCase() == 'US';
}

class VpnStatus {
  final bool vpnTransport;
  final IpInfo? ipInfo;
  const VpnStatus({required this.vpnTransport, this.ipInfo});

  bool get appearsIran => ipInfo?.isIran ?? false;
  bool get appearsUsa => ipInfo?.isUsa ?? false;

  /// Safe enough to open a VPN-gated account: a VPN transport is up
  /// and the exit IP is known and not Iranian.
  bool get safe => vpnTransport && ipInfo != null && !ipInfo!.isIran;
}

class VpnGuardService {
  static const _ipApiUrl = 'https://ipapi.co/json/';
  static const _timeout = Duration(seconds: 6);

  /// Current public IP + country, or null when the lookup fails.
  /// Never throws.
  Future<IpInfo?> fetchIpInfo() async {
    try {
      final r = await http.get(Uri.parse(_ipApiUrl)).timeout(_timeout);
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      final ip = (j['ip'] as String?)?.trim() ?? '';
      final cc = (j['country_code'] as String?)?.trim() ?? '';
      if (ip.isEmpty || cc.isEmpty) return null;
      return IpInfo(
        ip: ip,
        countryCode: cc.toUpperCase(),
        countryName: (j['country_name'] as String?)?.trim() ?? cc,
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> _vpnTransportActive() async {
    try {
      final results = await Connectivity()
          .checkConnectivity()
          .timeout(const Duration(seconds: 5));
      return results.contains(ConnectivityResult.vpn);
    } catch (_) {
      return false;
    }
  }

  /// True when a VPN is really carrying the traffic: a VPN transport
  /// is active AND the public exit IP is not Iranian. Never throws.
  /// On Windows the transport flag is unreliable (see the class doc),
  /// so the IP-country check decides there instead of fast-failing.
  Future<bool> isVpnActive() async {
    final vpnTransport = await _vpnTransportActive();
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    if (!vpnTransport && !isWindows) return false; // fast fail (Android)
    final info = await fetchIpInfo();
    if (info == null) return vpnTransport; // IP check failed: trust transport.
    return !info.isIran;
  }

  /// Full status for the IP-checker UI: transport flag + public IP
  /// (fetched even without a VPN, so the user can see an exposed
  /// Iranian IP). Never throws.
  Future<VpnStatus> checkStatus() async {
    final vpnTransport = await _vpnTransportActive();
    final info = await fetchIpInfo();
    return VpnStatus(vpnTransport: vpnTransport, ipInfo: info);
  }
}
