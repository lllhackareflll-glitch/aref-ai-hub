import 'dart:io';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Single shared source of this device's stable id, used by both
/// LicenseService and TrialService (SHARED D).
///
/// Primary: the hardware/platform id — Android ID on Android,
/// machine device ID on Windows. Both survive clearing app data.
///
/// Fallback (only when the platform id is unavailable): a random
/// UUID generated ONCE and persisted in secure storage under
/// `turkbot_device_id`. It is NEVER empty — callers must not
/// treat '' as a device. Note the fallback is weaker than the
/// hardware id: it is stored in app storage, so it is lost if app
/// data is fully cleared (a new id is then generated). The
/// hardware id remains primary whenever it can be read.
class DeviceIdService {
  /// Canonical form: Windows GUIDs come braced ({...}) and in
  /// either case, but users/bot transcribe them bare uppercase.
  /// Normalise so display, bot key generation and validation all
  /// use the identical string.
  static String normalize(String id) {
    var d = id.trim();
    if (d.startsWith('{') && d.endsWith('}')) d = d.substring(1, d.length - 1);
    d = d.trim();
    if (RegExp(r'^[0-9a-fA-F-]+$').hasMatch(d) && d.contains('-')) {
      return d.toUpperCase();
    }
    return d;
  }

  static const _deviceIdKey = 'turkbot_device_id';
  static const _storage = FlutterSecureStorage();

  static String? _cachedDeviceId;

  /// This device's stable id — never empty.
  /// [forceRefresh] re-reads from the platform/storage instead of
  /// returning the in-memory cache (used by the "تلاش دوباره"
  /// buttons when the id could not be read).
  static Future<String> getDeviceId({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      final cached = _cachedDeviceId;
      if (cached != null && cached.isNotEmpty) return cached;
    } else {
      _cachedDeviceId = null;
    }
    String? platformId;
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final android = await info.androidInfo;
        if (android.id.isNotEmpty) platformId = normalize(android.id);
      } else if (Platform.isWindows) {
        final windows = await info.windowsInfo;
        if (windows.deviceId.isNotEmpty) platformId = normalize(windows.deviceId);
      }
    } catch (_) {
      // Platform ID unavailable: fall through to the stored UUID.
    }
    if (platformId != null && platformId.isNotEmpty) {
      _cachedDeviceId = platformId;
      return platformId;
    }
    // Fallback UUID, generated once and persisted.
    try {
      final stored = await _storage.read(key: _deviceIdKey);
      if (stored != null && stored.isNotEmpty) {
        _cachedDeviceId = stored;
        return normalize(stored);
      }
      final generated = _newUuid();
      await _storage.write(key: _deviceIdKey, value: generated);
      _cachedDeviceId = generated;
      return generated;
    } catch (_) {
      // Storage itself failed: still never return '' — return an
      // in-memory UUID for this session (it will not persist, so
      // a device-bound key validated against it would not survive
      // a restart; the caller shows the "شناسه خوانده نشد" state
      // only when even this fails, which cannot happen here).
      final fallback = _newUuid();
      _cachedDeviceId = fallback;
      return fallback;
    }
  }

  static String _newUuid() {
    final r = Random.secure();
    String hex(int n) =>
        List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-${['8', '9', 'a', 'b'][r.nextInt(4)]}${hex(3)}-${hex(12)}';
  }
}
