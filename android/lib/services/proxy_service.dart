import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:turkbot_fg/turkbot_fg.dart';

/// The user's VPN local proxy, for VPNs that have neither a
/// "System Proxy" mode nor TUN mode.
///
/// Such a VPN only runs a local proxy (e.g. 127.0.0.1:1080). It
/// does not route the app's traffic by itself: WebView2 follows the
/// Windows system proxy, and a proxy-mode VPN that never sets the
/// system proxy is invisible to it. So the app takes the proxy
/// address the user enters here and hands it to WebView2 itself,
/// via the WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS environment
/// variable (--proxy-server=...), set before any WebView is
/// created. If the VPN is on, the app then uses it — the user does
/// not have to change or replace the VPN.
///
/// Windows only: on Android a real VPN (VpnService) already routes
/// all app traffic, and the Android WebView follows the system
/// proxy automatically. The setting is stored on every platform
/// but only applied on Windows.
///
/// Changing the proxy needs an app restart: WebView2 reads the
/// environment variable when its environment is created (the first
/// WebView), so a change only takes effect on the next launch.
class ProxySettings {
  /// Use the VPN's local proxy for the in-app browser.
  final bool enabled;

  /// Proxy host, e.g. 127.0.0.1 (the VPN's local proxy address).
  final String host;

  /// Proxy port, e.g. 1080.
  final int port;

  /// Proxy type: 'socks5' (most V2Ray/Xray clients) or 'http'
  /// (Clash and HTTP proxies).
  final String type;

  const ProxySettings({
    this.enabled = false,
    this.host = '127.0.0.1',
    this.port = 1080,
    this.type = 'socks5',
  });

  ProxySettings copyWith({
    bool? enabled,
    String? host,
    int? port,
    String? type,
  }) {
    return ProxySettings(
      enabled: enabled ?? this.enabled,
      host: host ?? this.host,
      port: port ?? this.port,
      type: type ?? this.type,
    );
  }

  /// The --proxy-server value for WebView2, e.g.
  /// socks5://127.0.0.1:1080.
  String get proxyServerArg => '$type://$host:$port';
}

class ProxyService {
  static const _storage = FlutterSecureStorage();
  static const _enabledKey = 'turkbot_proxy_enabled';
  static const _hostKey = 'turkbot_proxy_host';
  static const _portKey = 'turkbot_proxy_port';
  static const _typeKey = 'turkbot_proxy_type';

  /// Read the stored proxy settings (defaults: off, 127.0.0.1:1080,
  /// SOCKS5 — the V2Ray/Xray default). Never throws.
  static Future<ProxySettings> load() async {
    try {
      final enabled = await _storage.read(key: _enabledKey);
      final host = await _storage.read(key: _hostKey);
      final port = await _storage.read(key: _portKey);
      final type = await _storage.read(key: _typeKey);
      return ProxySettings(
        enabled: enabled == '1',
        host: (host == null || host.isEmpty) ? '127.0.0.1' : host,
        port: int.tryParse(port ?? '') ?? 1080,
        type: (type == 'http' || type == 'socks5') ? type! : 'socks5',
      );
    } catch (_) {
      return const ProxySettings();
    }
  }

  /// Persist the proxy settings. Never throws.
  static Future<void> save(ProxySettings settings) async {
    try {
      await _storage.write(
          key: _enabledKey, value: settings.enabled ? '1' : '0');
      await _storage.write(key: _hostKey, value: settings.host);
      await _storage.write(
          key: _portKey, value: settings.port.toString());
      await _storage.write(key: _typeKey, value: settings.type);
    } catch (_) {
      // Storage failure: the setting is lost, the app keeps working
      // without the proxy. The UI re-reads on next open.
    }
  }

  /// Apply the stored proxy to WebView2 (Windows only). Must run
  /// BEFORE the first WebView is created — call it in main().
  /// Returns true when the proxy was applied. Never throws: a
  /// failure only means the proxy is not applied and the app keeps
  /// its previous behaviour.
  /// Android (1.1.58): apply the stored local-proxy settings
  /// as an app-wide WebView proxy override, so WebView traffic
  /// exits through the VPN app's local proxy (supported-country
  /// exit) instead of the Iranian IP that region-locked sites
  /// (Flow/Grok) reject. Geo Spoof cannot change exit IP.
  static Future<bool> applyToAndroidWebView() async {
    if (!Platform.isAndroid) return false;
    try {
      final settings = await load();
      if (!settings.enabled) {
        await TurkbotFg.clearWebViewProxy();
        return false;
      }
      return await TurkbotFg.setWebViewProxy(settings.proxyServerArg);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> clearAndroidWebViewProxy() async {
    if (!Platform.isAndroid) return false;
    try {
      await TurkbotFg.clearWebViewProxy();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> applyToWebView2() async {
    if (!Platform.isWindows) return false;
    try {
      final settings = await load();
      if (!settings.enabled) return false;
      return _setEnvironmentVariable(
        'WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS',
        '--proxy-server=${settings.proxyServerArg}',
      );
    } catch (_) {
      return false;
    }
  }

  /// Check whether anything is listening on the proxy address (a
  /// plain TCP connect, 5s timeout). True = the VPN's proxy is up
  /// and the address is right. Never throws.
  static Future<bool> testProxy(String host, int port) async {
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 5),
      );
      await socket.close();
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Set a process environment variable on Windows
/// (SetEnvironmentVariableW in kernel32.dll). Returns true on
/// success. Used only for WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS.
/// Never throws.
bool _setEnvironmentVariable(String name, String value) {
  try {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final setEnv = kernel32.lookupFunction<
        Int32 Function(Pointer<Utf16> lpName, Pointer<Utf16> lpValue),
        int Function(Pointer<Utf16> lpName, Pointer<Utf16> lpValue)>(
      'SetEnvironmentVariableW',
    );
    final namePtr = name.toNativeUtf16();
    final valuePtr = value.toNativeUtf16();
    try {
      return setEnv(namePtr, valuePtr) != 0;
    } finally {
      calloc.free(namePtr);
      calloc.free(valuePtr);
    }
  } catch (_) {
    return false;
  }
}
