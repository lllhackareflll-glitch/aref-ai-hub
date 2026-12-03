import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../council/avatar_service.dart';
import 'section_config_service.dart';

/// Custom images (photo or animated GIF) for the home-menu
/// section cards — one optional image per section id
/// (see [AppSectionsConfig.sectionIds]: home, council, agents,
/// groups, automations, apps, cloud, guide, support, notes,
/// account).
///
/// One JSON blob in flutter_secure_storage (encrypted by the OS
/// keystore), a last-good backup blob, lenient decoding — the
/// same pattern as [NotesStore]. Nothing here talks to any
/// server, and no image is ever uploaded anywhere (in
/// particular never to the public turkbot-config repo, which
/// holds only display settings): only the LOCAL path (an
/// AvatarService copy in the app documents dir) is stored,
/// never the image bytes.
///
/// Rendering lives in [SectionImageView] (`widgets/
/// section_image.dart`); the home menu itself
/// (`screens/messenger_screen.dart`, owned by the coordinator)
/// reads the map with [load] / [imageFor] and passes the path
/// into `_menuCard` — see the integration snippet in the Item 4
/// report. A card with no image set shows its icon exactly as
/// today, so existing installs change nothing.
class SectionImageStore {
  static const _key = 'turkbot_section_images';
  static const _backupKey = 'turkbot_section_images.bak';
  static const _storage = FlutterSecureStorage();

  /// All section-id → local-image-path pairs (empty when none
  /// set). Unknown section ids are dropped on read, so a stale
  /// entry can never address a card that does not exist.
  Future<Map<String, String>> load() async {
    final raw = await _storage.read(key: _key);
    final parsed = parseStoredImages(raw);
    if (parsed != null) return parsed;
    try {
      final backup = await _storage.read(key: _backupKey);
      final fromBackup = parseStoredImages(backup);
      if (fromBackup != null && fromBackup.isNotEmpty) {
        return fromBackup;
      }
    } catch (_) {}
    return {};
  }

  /// Custom image path for section [id], or null when none is
  /// set (or the section id is unknown).
  Future<String?> imageFor(String id) async {
    final images = await load();
    final path = images[id.trim()];
    return (path == null || path.isEmpty) ? null : path;
  }

  /// Sets the custom image for section [id] to the
  /// AvatarService-saved [path], deleting the previous image
  /// file for that section. Passing an empty path removes the
  /// image instead (the card goes back to its icon). Unknown
  /// section ids are ignored.
  Future<void> setImage(String id, String path) async {
    final sectionId = id.trim();
    if (!AppSectionsConfig.sectionIds.contains(sectionId)) return;
    final images = await load();
    final oldPath = images[sectionId];
    if (path.trim().isEmpty) {
      images.remove(sectionId);
    } else {
      images[sectionId] = path;
    }
    await _save(images);
    if (oldPath != null && oldPath != path) {
      await AvatarService.deleteAvatarFile(oldPath);
    }
  }

  /// Removes the custom image for section [id] (reference +
  /// file). The card goes back to its icon.
  Future<void> removeImage(String id) async {
    final sectionId = id.trim();
    if (!AppSectionsConfig.sectionIds.contains(sectionId)) return;
    final images = await load();
    final oldPath = images.remove(sectionId);
    await _save(images);
    if (oldPath != null) {
      await AvatarService.deleteAvatarFile(oldPath);
    }
  }

  Future<void> _save(Map<String, String> images) async {
    final previous = await _storage.read(key: _key);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _backupKey, value: previous);
    }
    await _storage.write(key: _key, value: encode(images));
  }

  /// Lenient parse of a stored blob; null when the blob itself
  /// is unusable (caller falls back to the backup / empty).
  /// Unknown section ids are dropped. Pure — unit-tested
  /// without a storage binding.
  static Map<String, String>? parseStoredImages(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final out = <String, String>{};
      for (final entry in decoded.entries) {
        final id = entry.key.toString().trim();
        final path = (entry.value as Object?)?.toString().trim() ?? '';
        if (!AppSectionsConfig.sectionIds.contains(id)) continue;
        if (path.isNotEmpty) out[id] = path;
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  /// Encodes an image map for storage. Pure — unit-tested.
  static String encode(Map<String, String> images) => jsonEncode(images);
}
