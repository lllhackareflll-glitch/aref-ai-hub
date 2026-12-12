import 'dart:io';

import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

/// Fingerprint / device-biometric unlock for the app password
/// (TurkBot 1.1.54, Android). Fully guarded: on Windows, on a
/// phone without biometrics, or if the CI-scaffolded Android
/// runner has not been switched to FlutterFragmentActivity +
/// USE_BIOMETRIC yet, every call simply returns false and the
/// 4-digit PIN remains the way in — the build never breaks.
class BiometricService {
  static final _auth = LocalAuthentication();

  static Future<bool> isAvailable() async {
    if (!Platform.isAndroid) return false;
    try {
      if (!await _auth.isDeviceSupported()) return false;
      if (!await _auth.canCheckBiometrics) return false;
      final available = await _auth.getAvailableBiometrics();
      return available.isNotEmpty;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Returns true only when the user authenticated with
  /// fingerprint / face / device credential.
  static Future<bool> authenticate() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _auth.authenticate(
        localizedReason: 'برای ورود به TurkBot اثر انگشت را بگذارید',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
