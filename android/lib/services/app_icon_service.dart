import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../council/avatar_service.dart';

/// Custom app icons for provider tiles that have NO account yet
/// (the «پیشنهادشده برای شما» rows on the Apps page).
///
/// One JSON blob in flutter_secure_storage (encrypted by the OS
/// keystore), a last-good backup blob, lenient decoding — the
/// same pattern as [NotesStore]. Nothing here talks to any
/// server, and no image is ever uploaded anywhere: only the
/// LOCAL path (an AvatarService copy in the app documents dir)
/// is stored, never the image bytes.
///
/// Scope — read this before reusing it for accounts:
/// * This store is per-PROVIDER (slug → path). It is only the
///   tile of the provider itself, shown where no account exists.
/// * A connected account's own icon is NOT here: it lives on the
///   account ([AgentAccount.customIconPath]), so one account's
///   icon can never leak to another account of the same service.
///   [ServiceAvatar.forAccount] reads the account field;
///   [ServiceAvatar.forProvider] takes the value from here
///   ([AppIconStore.imageFor]) as its `customIconPath`.
class AppIconStore {
  static const _key = 'turkbot_app_icons';
  static const _backupKey = 'turkbot_app_icons.bak';
  static const _storage = FlutterSecureStorage();

  /// All provider → local-image-path pairs (empty when none set).
  Future<Map<String, String>> load() async {
    final raw = await _storage.read(key: _key);
    final parsed = parseStoredIcons(raw);
    if (parsed != null) return parsed;
    try {
      final backup = await _storage.read(key: _backupKey);
      final fromBackup = parseStoredIcons(backup);
      if (fromBackup != null && fromBackup.isNotEmpty) {
        return fromBackup;
      }
    } catch (_) {}
    return {};
  }

  /// Custom icon path for [slug], or null when none is set (or
  /// the stored entry is empty).
  Future<String?> imageFor(String slug) async {
    final icons = await load();
    final path = icons[slug.trim()];
    return (path == null || path.isEmpty) ? null : path;
  }

  /// Sets the custom icon for [slug] to the AvatarService-saved
  /// [path], deleting the previous icon file for that provider.
  /// Passing an empty path removes the icon instead.
  Future<void> setIcon(String slug, String path) async {
    final id = slug.trim();
    if (id.isEmpty) return;
    final icons = await load();
    final oldPath = icons[id];
    if (path.trim().isEmpty) {
      icons.remove(id);
    } else {
      icons[id] = path;
    }
    await _save(icons);
    if (oldPath != null && oldPath != path) {
      await AvatarService.deleteAvatarFile(oldPath);
    }
  }

  /// Removes the custom icon for [slug] (reference + file).
  Future<void> removeIcon(String slug) async {
    final id = slug.trim();
    if (id.isEmpty) return;
    final icons = await load();
    final oldPath = icons.remove(id);
    await _save(icons);
    if (oldPath != null) {
      await AvatarService.deleteAvatarFile(oldPath);
    }
  }

  Future<void> _save(Map<String, String> icons) async {
    final previous = await _storage.read(key: _key);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _backupKey, value: previous);
    }
    await _storage.write(key: _key, value: encode(icons));
  }

  /// Lenient parse of a stored blob; null when the blob itself
  /// is unusable (caller falls back to the backup / empty).
  /// Pure — unit-tested without a storage binding.
  static Map<String, String>? parseStoredIcons(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final out = <String, String>{};
      for (final entry in decoded.entries) {
        final slug = entry.key.toString().trim();
        final path = (entry.value as Object?)?.toString().trim() ?? '';
        if (slug.isNotEmpty && path.isNotEmpty) out[slug] = path;
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  /// Encodes an icon map for storage. Pure — unit-tested.
  static String encode(Map<String, String> icons) => jsonEncode(icons);
}
