import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'safe_decode.dart';

/// The Vault (صندوق): API keys and other secrets the user saves,
/// encrypted in FlutterSecureStorage (OS keystore). Nothing here
/// is ever sent anywhere and nothing is stored in plaintext on
/// disk. TurkBot's agents are web workspaces, so a stored key is
/// NOT used by the app today — it is kept for the user, and the
/// UI says so plainly. (ModelGo, the API-only provider, is set
/// up by storing its key here.)
class VaultEntry {
  final String id;
  final String name; // e.g. 'ModelGo' or 'OpenAI'
  final String key; // the secret itself
  final DateTime createdAt;

  const VaultEntry({
    required this.id,
    required this.name,
    required this.key,
    required this.createdAt,
  });

  factory VaultEntry.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('vault entry without id');
    return VaultEntry(
      id: id,
      name: safeStr(j['name']),
      key: safeStr(j['key']),
      createdAt: safeDate(j['created_at']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'key': key,
        'created_at': createdAt.toIso8601String(),
      };
}

class VaultStore {
  static const _key = 'turkbot_vault';
  static const _storage = FlutterSecureStorage();

  static const _backupKey = 'turkbot_vault.bak';

  Future<List<VaultEntry>> list() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      final out = <VaultEntry>[];
      for (final e in list) {
        try {
          if (e is Map) {
            out.add(VaultEntry.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt entry is skipped, not fatal (L2).
        }
      }
      return out;
    } catch (_) {
      // Whole blob unreadable: last-good backup before [] (D2).
      try {
        final backup = await _storage.read(key: _backupKey);
        if (backup != null && backup.isNotEmpty) {
          final list = jsonDecode(backup) as List;
          final out = <VaultEntry>[];
          for (final e in list) {
            try {
              if (e is Map) {
                out.add(
                    VaultEntry.fromJson(Map<String, dynamic>.from(e)));
              }
            } catch (_) {}
          }
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
      return [];
    }
  }

  Future<VaultEntry> add(String name, String key) async {
    final items = await list();
    final entry = VaultEntry(
      id: newId('vault'),
      name: name.trim(),
      key: key.trim(),
      createdAt: DateTime.now(),
    );
    items.add(entry);
    await _save(items);
    return entry;
  }

  Future<void> delete(String id) async {
    final items = await list();
    items.removeWhere((e) => e.id == id);
    await _save(items);
  }

  /// True when a key whose name matches this provider (slug or
  /// label, case-insensitive) is stored. Used by the AI Providers
  /// list for API-only providers (ModelGo).
  Future<bool> hasKeyFor(String providerSlugOrLabel) async {
    final items = await list();
    final needle = providerSlugOrLabel.toLowerCase();
    return items.any((e) =>
        e.name.toLowerCase() == needle ||
        e.name.toLowerCase().contains(needle));
  }

  Future<void> _save(List<VaultEntry> items) async {
    final previous = await _storage.read(key: _key);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _backupKey, value: previous);
    }
    await _storage.write(
      key: _key,
      value: jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }
}
