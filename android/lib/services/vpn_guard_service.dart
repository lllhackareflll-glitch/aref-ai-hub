import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient, Platform;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;
import 'proxy_service.dart';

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
/// 2. VPN transport up -> look up the public IP country. The lookup
///    tries three free services IN PARALLEL (ipapi.co, ip-api.com,
///    ipinfo.io) and takes the FIRST success, so one blocked or
///    rate-limited service can no longer fail the whole check
///    (the old single ipapi.co lookup did exactly that). Country IR
///    -> false (the tunnel exits in Iran, or the "VPN" is not
///    routing traffic). Any other country -> true.
/// 3. The IP lookup itself failed (no network / all services
///    blocked) -> FAIL CLOSED (D6): the account stays blocked,
///    unless the configured proxy is verified listening (extra
///    (b)), or the user taps the explicit in-app override.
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

  /// Exit city / coordinates / timezone of the VPN server
  /// (1.1.59 auto geo-sync). May be empty when the lookup
  /// service did not provide them.
  final String city;
  final double? latitude;
  final double? longitude;
  final String timezone;

  const IpInfo({
    required this.ip,
    required this.countryCode,
    required this.countryName,
    this.city = '',
    this.latitude,
    this.longitude,
    this.timezone = '',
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

  /// VPN connected, derived from the VERIFIED exit IP country
  /// (1.1.66): a non-Iran exit proves traffic leaves through a
  /// foreign server, even when connectivity_plus misses the VPN
  /// transport (Aref's PC: exit US 84.233.199.96, page said
  /// «وصل نیست»). The transport flag is diagnostic only and must
  /// never override a verified foreign exit. Iran exit (or no
  /// verified exit) = not connected.
  bool get vpnConnected => ipInfo != null && !ipInfo!.isIran;

  /// Safe enough to open a VPN-gated account: verified foreign exit.
  bool get safe => vpnConnected;
}

/// Three-way VPN check result (finding 40): `unknown` means the
/// check itself could not decide (Android transport fast-fail, or
/// every IP lookup failed) — it is NOT a confirmed failure, and
/// the caller retries instead of blocking.
enum VpnCheck { ok, failed, unknown }

class VpnGuardService {
  /// Three independent free IP-lookup services (no key needed).
  /// Tried in parallel; the first success wins.
  static const _ipServiceUrls = <String>[
    'https://ipapi.co/json/',
    'https://ip-api.com/json/',
    'https://ipinfo.io/json',
  ];

  /// Per-service request timeout.
  static const _requestTimeout = Duration(seconds: 10);

  /// Overall timeout for the whole parallel lookup.
  static const _overallTimeout = Duration(seconds: 12);

  /// Current public IP + country, or null when EVERY lookup fails.
  /// Tries all three services in parallel and returns the FIRST
  /// success, so one blocked/rate-limited service can no longer
  /// leave the user with "آی‌پی خوانده نشد." while the VPN is on.
  /// Never throws.
  Future<IpInfo?> fetchIpInfo() async {
    final completer = Completer<IpInfo?>();
    var pending = _ipServiceUrls.length;
    void done(IpInfo? info) {
      if (completer.isCompleted) return;
      if (info != null) {
        completer.complete(info);
        return;
      }
      pending--;
      if (pending <= 0) completer.complete(null);
    }

    for (final url in _ipServiceUrls) {
      _fetchFrom(url).then(done, onError: (_) => done(null));
    }
    return completer.future.timeout(
      _overallTimeout,
      onTimeout: () => null,
    );
  }

  /// One service's lookup. Returns null on any failure (non-200,
  /// bad JSON, missing ip/country). Never throws.
  /// On Windows, when the user enabled the VPN's local proxy, the
  /// lookup is routed THROUGH that proxy (extra (b)): the plain
  /// http.get used to bypass the WebView2 proxy env var and see
  /// the real Iranian IP, wrongly blocking an account whose
  /// WebView2 traffic WOULD go through the proxy.
  Future<IpInfo?> _fetchFrom(String url) async {
    try {
      ProxySettings? proxy;
      try {
        proxy = await ProxyService.load().timeout(
          const Duration(seconds: 5),
        );
      } catch (_) {
        proxy = null;
      }
      if (proxy != null && proxy.enabled && Platform.isWindows) {
        // `proxy` is a reassigned local, so its null-promotion does
        // not extend into the findProxy closure; copy it into a
        // final local whose non-null type is stable inside it.
        final p = proxy;
        final client = HttpClient();
        client.findProxy = (uri) =>
            '${p.type == 'socks5' ? 'SOCKS5' : 'PROXY'} '
            '${p.host}:${p.port}';
        client.connectionTimeout = _requestTimeout;
        try {
          final request = await client.getUrl(Uri.parse(url));
          final response =
              await request.close().timeout(_requestTimeout);
          final body = await response
              .transform(utf8.decoder)
              .join()
              .timeout(_requestTimeout);
          if (response.statusCode != 200) return null;
          final j = jsonDecode(body);
          if (j is! Map<String, dynamic>) return null;
          return _parseIpResponse(url, j);
        } finally {
          client.close();
        }
      }
      final r = await http.get(Uri.parse(url)).timeout(_requestTimeout);
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body);
      if (j is! Map<String, dynamic>) return null;
      return _parseIpResponse(url, j);
    } catch (_) {
      return null;
    }
  }

  /// Parse one service's JSON into an IpInfo, or null when the
  /// response is missing the ip or the country code.
  /// - ipapi.co:   {ip, country_code, country_name}
  /// - ip-api.com: {query (the IP), countryCode, country (name)}
  /// - ipinfo.io:  {ip, country (2-letter CODE, no name)} — the code
  ///   is used for both countryCode and countryName.
  static IpInfo? _parseIpResponse(String url, Map<String, dynamic> j) {
    String ip = '';
    String cc = '';
    String name = '';
    if (url.contains('ip-api.com')) {
      ip = (j['query'] as String?)?.trim() ?? '';
      cc = (j['countryCode'] as String?)?.trim() ?? '';
      name = (j['country'] as String?)?.trim() ?? '';
    } else if (url.contains('ipinfo.io')) {
      ip = (j['ip'] as String?)?.trim() ?? '';
      cc = (j['country'] as String?)?.trim() ?? '';
      name = cc;
    } else {
      ip = (j['ip'] as String?)?.trim() ?? '';
      cc = (j['country_code'] as String?)?.trim() ?? '';
      name = (j['country_name'] as String?)?.trim() ?? '';
    }
    if (ip.isEmpty || cc.isEmpty) return null;
    double? num_(Object? v) =>
        v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    // ipapi: city/latitude/longitude/timezone
    // ip-api: city/lat/lon/timezone ; ipinfo: city/loc "lat,lon"/timezone
    var lat = num_(j['latitude'] ?? j['lat']);
    var lon = num_(j['longitude'] ?? j['lon']);
    final loc = '${j['loc'] ?? ''}'.split(',');
    if (lat == null && loc.length == 2) {
      lat = double.tryParse(loc[0]);
      lon = double.tryParse(loc[1]);
    }
    return IpInfo(
      ip: ip,
      countryCode: cc.toUpperCase(),
      countryName: name.isEmpty ? cc.toUpperCase() : name,
      city: '${j['city'] ?? ''}',
      latitude: lat,
      longitude: lon,
      timezone: '${j['timezone'] ?? ''}',
    );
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
  /// FAIL-CLOSED (D6): when the IP lookup itself fails, the old
  /// code trusted the transport flag alone and let browsing
  /// continue on an unverified IP. Now it returns false — EXCEPT
  /// when the configured proxy is verified listening (extra (b)):
  /// a proxy-only VPN whose IP services are all blocked is still
  /// evidence the tunnel is up. That path is labelled
  /// proxy-verified, never IP-verified; the explicit in-app
  /// override is the escape hatch.
  Future<bool> isVpnActive() async {
    // 1.1.66: no transport fast-fail on any platform — the
    // verified exit-IP country decides (see VpnStatus.vpnConnected).
    final info = await fetchIpInfo();
    if (info == null) return _proxyIsUp();
    return !info.isIran;
  }

  /// Three-way check for the mid-session re-check (finding 40).
  /// Unlike [isVpnActive] (fail-closed bool, used as the gate
  /// BEFORE any page loads), this distinguishes "confirmed no VPN"
  /// from "could not tell": an Android transport fast-fail, or an
  /// IP lookup that failed everywhere, is `unknown` — the caller
  /// shows "در حال بررسی VPN…" and retries in 5s instead of
  /// blocking the page on an unconfirmed failure.
  Future<VpnCheck> checkVpn() async {
    // 1.1.66: verified exit-IP country decides on both platforms.
    final info = await fetchIpInfo();
    if (info == null) {
      if (await _proxyIsUp()) return VpnCheck.ok;
      return VpnCheck.unknown;
    }
    return info.isIran ? VpnCheck.failed : VpnCheck.ok;
  }

  /// True only when the user enabled a proxy AND something is
  /// listening on it. Never throws.
  Future<bool> _proxyIsUp() async {
    try {
      final proxy = await ProxyService.load().timeout(
        const Duration(seconds: 5),
      );
      if (!proxy.enabled) return false;
      return await ProxyService.testProxy(proxy.host, proxy.port);
    } catch (_) {
      return false;
    }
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
