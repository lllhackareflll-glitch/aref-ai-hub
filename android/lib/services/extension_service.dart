import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'safe_decode.dart';

/// User extensions for the in-app WebView.
///
/// Real Chrome extensions only run inside desktop Chrome — an app
/// cannot load them into its own browser. The honest equivalent here:
/// the user adds their own extensions as small JavaScript snippets
/// (name + code), toggles each one on or off, and the enabled ones
/// are injected into every page the workspace loads. For real Chrome
/// extensions, the computer build has an "open in Chrome" button that
/// opens the page in the user's real Chrome with its extensions.
class UserExtension {
  final String id;
  final String name;
  final String code;
  final bool enabled;

  /// Site scope (D7): host substrings this extension may run on,
  /// e.g. ['muse.ai']. Empty = everywhere (legacy behaviour).
  /// Extensions NEVER run on login/credential pages, whatever the
  /// scope says (see [ExtensionStore.isLoginOrSensitiveUrl]).
  final List<String> sites;

  const UserExtension({
    required this.id,
    required this.name,
    required this.code,
    this.enabled = true,
    this.sites = const [],
  });

  factory UserExtension.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('extension without id');
    final rawSites = j['sites'];
    final sites = <String>[];
    if (rawSites is List) {
      for (final s in rawSites) {
        final v = safeStr(s).trim().toLowerCase();
        if (v.isNotEmpty) sites.add(v);
      }
    } else if (rawSites is String) {
      for (final s in rawSites.split(',')) {
        final v = s.trim().toLowerCase();
        if (v.isNotEmpty) sites.add(v);
      }
    }
    return UserExtension(
      id: id,
      name: safeStr(j['name']),
      code: safeStr(j['code']),
      enabled: safeBool(j['enabled'], true),
      sites: sites,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'enabled': enabled,
        'sites': sites,
      };

  UserExtension copyWith(
          {String? name,
          String? code,
          bool? enabled,
          List<String>? sites}) =>
      UserExtension(
        id: id,
        name: name ?? this.name,
        code: code ?? this.code,
        enabled: enabled ?? this.enabled,
        sites: sites ?? this.sites,
      );
}

class ExtensionStore {
  static const _key = 'turkbot_user_extensions';
  static const _storage = FlutterSecureStorage();

  static const _backupKey = 'turkbot_user_extensions.bak';

  Future<List<UserExtension>> load() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      final out = <UserExtension>[];
      for (final e in list) {
        try {
          if (e is Map) {
            out.add(
                UserExtension.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt extension is skipped, not fatal (L2).
        }
      }
      return out;
    } catch (_) {
      // Whole blob unreadable: last-good backup before [] (D2).
      try {
        final backup = await _storage.read(key: _backupKey);
        if (backup != null && backup.isNotEmpty) {
          final list = jsonDecode(backup) as List;
          final out = <UserExtension>[];
          for (final e in list) {
            try {
              if (e is Map) {
                out.add(UserExtension.fromJson(
                    Map<String, dynamic>.from(e)));
              }
            } catch (_) {}
          }
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
      return [];
    }
  }

  Future<void> save(List<UserExtension> extensions) async {
    final previous = await _storage.read(key: _key);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _backupKey, value: previous);
    }
    await _storage.write(
      key: _key,
      value: jsonEncode(extensions.map((e) => e.toJson()).toList()),
    );
  }

  /// Login / credential pages: extensions NEVER run here, even
  /// when enabled and in scope — a pasted snippet must not see
  /// password fields or session cookies (D7).
  static bool isLoginOrSensitiveUrl(String url) {
    final u = url.toLowerCase();
    if (u.contains('accounts.google.com') ||
        u.contains('appleid.apple.com') ||
        u.contains('/login') ||
        u.contains('/signin') ||
        u.contains('/auth') ||
        u.contains('oauth') ||
        u.contains('/password')) {
      return true;
    }
    return false;
  }

  /// The code of every enabled extension, joined for one injection.
  /// Kept for callers that inject without a page URL (legacy).
  Future<String> enabledScriptsJs() => enabledScriptsJsFor(null);

  /// Scoped injection (D7): only extensions whose [UserExtension.sites]
  /// is empty or matches the page host, and never on a login /
  /// credential page.
  Future<String> enabledScriptsJsFor(String? url) async {
    if (url != null &&
        url.isNotEmpty &&
        isLoginOrSensitiveUrl(url)) {
      return '';
    }
    final host = url == null
        ? ''
        : (Uri.tryParse(url)?.host ?? '').toLowerCase();
    final list = await load();
    return list
        .where((e) => e.enabled && e.code.trim().isNotEmpty)
        .where((e) =>
            e.sites.isEmpty ||
            host.isEmpty ||
            e.sites.any((s) => host.contains(s)))
        .map((e) => e.code)
        .join('\n');
  }
}
