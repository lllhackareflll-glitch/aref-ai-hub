import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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

  const UserExtension({
    required this.id,
    required this.name,
    required this.code,
    this.enabled = true,
  });

  factory UserExtension.fromJson(Map<String, dynamic> j) => UserExtension(
        id: j['id'] as String,
        name: j['name'] as String,
        code: j['code'] as String,
        enabled: j['enabled'] as bool? ?? true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'enabled': enabled,
      };

  UserExtension copyWith({String? name, String? code, bool? enabled}) =>
      UserExtension(
        id: id,
        name: name ?? this.name,
        code: code ?? this.code,
        enabled: enabled ?? this.enabled,
      );
}

class ExtensionStore {
  static const _key = 'turkbot_user_extensions';
  static const _storage = FlutterSecureStorage();

  Future<List<UserExtension>> load() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => UserExtension.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<UserExtension> extensions) async {
    await _storage.write(
      key: _key,
      value: jsonEncode(extensions.map((e) => e.toJson()).toList()),
    );
  }

  /// The code of every enabled extension, joined for one injection.
  Future<String> enabledScriptsJs() async {
    final list = await load();
    return list
        .where((e) => e.enabled && e.code.trim().isNotEmpty)
        .map((e) => e.code)
        .join('\n');
  }
}
