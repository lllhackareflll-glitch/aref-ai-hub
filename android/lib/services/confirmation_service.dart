import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'safe_decode.dart';

/// External-confirmation centre (1.1.55, user order):
/// «از مرورگر خارجی اگه چیزی رو خواستیم تایید کنیم بعد تایید
/// داخل اپ هم قرار بگیره هم در کامپیوتر هم گوشی»
///
/// Flow: opening something in the external browser records a
/// pending confirmation here; when the user returns to TurkBot
/// the hidden background views reload (session/login state
/// refresh) and the item is marked refreshed in
/// Settings > مرکز تأییدها, where it can be confirmed done.
/// Windows also registers the turkbot:// protocol so an
/// external page/link can hand a confirmation back into the app.
///
/// Honest limit: Android/Windows do not let an app read another
/// browser's cookies/session, so an external login cannot be
/// copied into TurkBot's isolated profile automatically — the
/// refresh re-checks the in-app session and shows the status;
/// if the site still wants login inside the app, it is done
/// once there and then kept by background sync.
class ConfirmationItem {
  final String id;
  final String title;
  final String url;
  final DateTime createdAt;
  final String status; // pending | refreshed | done
  const ConfirmationItem({
    required this.id,
    required this.title,
    required this.url,
    required this.createdAt,
    required this.status,
  });
  ConfirmationItem copyWith({String? status}) => ConfirmationItem(
        id: id,
        title: title,
        url: url,
        createdAt: createdAt,
        status: status ?? this.status,
      );
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        'createdAt': createdAt.toIso8601String(),
        'status': status,
      };
  static ConfirmationItem? fromJson(Object? j) {
    if (j is! Map) return null;
    return ConfirmationItem(
      id: '${j['id'] ?? ''}',
      title: '${j['title'] ?? ''}',
      url: '${j['url'] ?? ''}',
      createdAt:
          DateTime.tryParse('${j['createdAt'] ?? ''}') ?? DateTime.now(),
      status: '${j['status'] ?? 'pending'}',
    );
  }
}

class ConfirmationService {
  static const _storage = FlutterSecureStorage();
  static const _key = 'turkbot_confirmations';

  Future<List<ConfirmationItem>> list() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .map(ConfirmationItem.fromJson)
          .whereType<ConfirmationItem>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<ConfirmationItem> items) async {
    try {
      await _storage.write(
        key: _key,
        value: jsonEncode(
            items.take(30).map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> addPending(String title, String url) async {
    final items = await list();
    items.insert(
      0,
      ConfirmationItem(
        id: newId('confirm'),
        title: title.trim().isEmpty ? url : title.trim(),
        url: url,
        createdAt: DateTime.now(),
        status: 'pending',
      ),
    );
    await _save(items);
  }

  /// On return to the app: pending items become refreshed
  /// (background views reload at the same moment). Returns how
  /// many were pending.
  Future<int> markRefreshed() async {
    final items = await list();
    var n = 0;
    final updated = items.map((e) {
      if (e.status == 'pending') {
        n++;
        return e.copyWith(status: 'refreshed');
      }
      return e;
    }).toList();
    if (n > 0) await _save(updated);
    return n;
  }

  Future<void> markDone(String id) async {
    final items = await list();
    await _save(items
        .map((e) => e.id == id ? e.copyWith(status: 'done') : e)
        .toList());
  }

  /// turkbot://confirm?title=...&url=... deep link (Windows
  /// protocol; Android needs a manifest intent-filter the CI
  /// scaffold does not add, so there resume-refresh is the path).
  Future<void> handleDeepLink(String link) async {
    try {
      final uri = Uri.parse(link);
      if (uri.scheme != 'turkbot') return;
      final title = uri.queryParameters['title'] ?? 'تأیید خارجی';
      final url = uri.queryParameters['url'] ?? '';
      final items = await list();
      items.insert(
        0,
        ConfirmationItem(
          id: newId('confirm'),
          title: title,
          url: url,
          createdAt: DateTime.now(),
          status: 'done',
        ),
      );
      await _save(items);
    } catch (_) {}
  }
}
