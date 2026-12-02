import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Storage for the Meta Model API key — ONLY here, never in code,
/// in the Vault, in an export, or in any log. The key is read only
/// by the council ProviderManager when it calls the Meta Model API.
///
/// Key: `turkbot_council_api_key` (FlutterSecureStorage only).
class CouncilKeyStore {
  static const _storage = FlutterSecureStorage();
  static const _key = 'turkbot_council_api_key';

  /// Returns the stored key, or null when none is stored.
  /// The returned value is never logged by this class.
  static Future<String?> readKey() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null) return null;
      final trimmed = raw.trim();
      return trimmed.isEmpty ? null : trimmed;
    } catch (_) {
      return null;
    }
  }

  /// True when a non-empty key is stored.
  static Future<bool> hasKey() async {
    final key = await readKey();
    return key != null && key.isNotEmpty;
  }

  /// Stores the key (trimmed). Overwrites any previous key.
  static Future<void> writeKey(String key) async {
    await _storage.write(key: _key, value: key.trim());
  }

  /// Deletes the stored key. No-op when none is stored.
  static Future<void> deleteKey() async {
    await _storage.delete(key: _key);
  }

  // --- Generic direct-cloud key («حالت مستقیم ابری») ---
  //
  // کلید جداگانه برای ارائه‌دهنده generic سازگار با OpenAI
  // (`GenericOpenAiCompatibleProvider`)؛ هرگز همان کلید Meta نیست و
  // هرگز با آن قاطی نمی‌شود. فقط `ProviderManager` (وقتی کاربر صریح
  // «حالت مستقیم ابری» را روشن کرده باشد) آن را می‌خواند. مثل کلید
  // Meta: فقط SecureStorage، هرگز در کد/ریپو/export/لاگ.

  /// Key: `turkbot_council_generic_api_key` (FlutterSecureStorage only).
  static const _genericKey = 'turkbot_council_generic_api_key';

  /// Returns the stored generic key, or null when none is stored.
  static Future<String?> readGenericKey() async {
    try {
      final raw = await _storage.read(key: _genericKey);
      if (raw == null) return null;
      final trimmed = raw.trim();
      return trimmed.isEmpty ? null : trimmed;
    } catch (_) {
      return null;
    }
  }

  /// True when a non-empty generic key is stored.
  static Future<bool> hasGenericKey() async {
    final key = await readGenericKey();
    return key != null && key.isNotEmpty;
  }

  /// Stores the generic key (trimmed). Overwrites any previous one.
  static Future<void> writeGenericKey(String key) async {
    await _storage.write(key: _genericKey, value: key.trim());
  }

  /// Deletes the stored generic key. No-op when none is stored.
  static Future<void> deleteGenericKey() async {
    await _storage.delete(key: _genericKey);
  }

  /// Masked display form: `••••` + last 4 characters.
  static Future<String> maskedGenericKey() async {
    final key = await readGenericKey();
    if (key == null || key.length <= 4) return '••••';
    return '••••${key.substring(key.length - 4)}';
  }

  /// Masked display form: `••••` + last 4 characters.
  /// When no key is stored, or the key is 4 characters or shorter,
  /// only `••••` is returned — the key itself is never revealed.
  static Future<String> maskedKey() async {
    final key = await readKey();
    if (key == null || key.length <= 4) return '••••';
    return '••••${key.substring(key.length - 4)}';
  }
}
