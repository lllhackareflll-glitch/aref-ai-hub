import 'dart:io';

import 'package:flutter/services.dart';

/// Android foreground-service keep-alive (1.1.57). Without a
/// foreground service, Android/OEM battery managers kill the
/// TurkBot process in background and hidden-account sync +
/// shade notifications stop until the app is reopened — the
/// user's "no notification on the phone" report. The service
/// itself only holds a persistent low-importance notification
/// and a partial wake lock so the existing Dart background
/// sync (hidden WebViews + polling) keeps running.
class TurkbotFg {
  static const _channel = MethodChannel('turkbot_fg');

  static Future<bool> start() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('start') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// App-wide Android WebView proxy override (1.1.58) via
  /// AndroidX WebKit ProxyController. Android WebView has no
  /// per-profile/per-account proxy API, so this applies to all
  /// TurkBot WebViews while set. Point it at the local proxy
  /// of a VPN app (e.g. socks5 127.0.0.1:10808) whose exit is
  /// in a supported country; Geo Spoof alone cannot change
  /// the exit IP that region-locked sites check.
  static Future<bool> setWebViewProxy(String rule) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel
              .invokeMethod<bool>('setWebViewProxy', {'rule': rule}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> clearWebViewProxy() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('clearWebViewProxy') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Android picture-in-picture (1.1.64): float TurkBot over
  /// other apps. False when unsupported.
  static Future<bool> enterPip() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('enterPip') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Per-uid traffic counters (rx, tx bytes since boot) via
  /// Android TrafficStats; null when unavailable.
  static Future<(int, int)?> trafficCounters() async {
    if (!Platform.isAndroid) return null;
    try {
      final m = await _channel
          .invokeMapMethod<String, dynamic>('trafficCounters');
      if (m == null) return null;
      final rx = (m['rx'] as num?)?.toInt();
      final tx = (m['tx'] as num?)?.toInt();
      if (rx == null || tx == null || rx < 0 || tx < 0) return null;
      return (rx, tx);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> stopBackgroundEngine() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel
              .invokeMethod<bool>('stopBackgroundEngine') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Minimize to background (moveTaskToBack): process, FGS
  /// and background sync stay alive. Back at home must never
  /// kill the app (Aref 15:46).
  static Future<bool> moveToBack() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('moveToBack') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> stop() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('stop') ?? false;
    } catch (_) {
      return false;
    }
  }
}
