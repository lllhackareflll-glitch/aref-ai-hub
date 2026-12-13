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

  static Future<bool> stop() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('stop') ?? false;
    } catch (_) {
      return false;
    }
  }
}
