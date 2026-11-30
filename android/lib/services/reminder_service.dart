import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'safe_decode.dart';

/// One reminder: the app's real time-based automation.
///
/// When the reminder's time arrives (and the app is open), it
/// appears in "خلاصه روزت" (Your brief) and in the Automations
/// screen. NOTHING runs while the app is closed — there is no
/// background service — so a due reminder while the app is closed
/// simply never appears (D21). The Automations screen must say
/// this next to the reminder list (label edit, same wording).
/// No agent is ever run automatically: a reminder is a note to
/// the USER, shown at the right time.
class Reminder {
  final String id;
  final String title;
  final String message;
  final String? agentId; // the agent this reminder is about, if any
  final DateTime time;
  final bool done;

  const Reminder({
    required this.id,
    required this.title,
    required this.message,
    this.agentId,
    required this.time,
    this.done = false,
  });

  factory Reminder.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('reminder without id');
    return Reminder(
      id: id,
      title: safeStr(j['title']),
      message: safeStr(j['message']),
      agentId: safeStrOrNull(j['agent_id']),
      time: safeDate(j['time']),
      done: safeBool(j['done']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'message': message,
        'agent_id': agentId,
        'time': time.toIso8601String(),
        'done': done,
      };
}

class ReminderStore {
  static const _key = 'turkbot_reminders';
  static const _storage = FlutterSecureStorage();

  static const _backupKey = 'turkbot_reminders.bak';

  Future<List<Reminder>> list() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      final items = <Reminder>[];
      for (final e in list) {
        try {
          if (e is Map) {
            items.add(Reminder.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt reminder is skipped, not fatal (L2).
        }
      }
      items.sort((a, b) => a.time.compareTo(b.time));
      return items;
    } catch (_) {
      // Whole blob unreadable: last-good backup before [] (D2).
      try {
        final backup = await _storage.read(key: _backupKey);
        if (backup != null && backup.isNotEmpty) {
          final list = jsonDecode(backup) as List;
          final items = <Reminder>[];
          for (final e in list) {
            try {
              if (e is Map) {
                items.add(
                    Reminder.fromJson(Map<String, dynamic>.from(e)));
              }
            } catch (_) {}
          }
          if (items.isNotEmpty) return items;
        }
      } catch (_) {}
      return [];
    }
  }

  Future<Reminder> add({
    required String title,
    String message = '',
    String? agentId,
    required DateTime time,
  }) async {
    final items = await list();
    final r = Reminder(
      id: newId('rem'),
      title: title.trim(),
      message: message.trim(),
      agentId: agentId,
      time: time,
    );
    items.add(r);
    await _save(items);
    return r;
  }

  Future<void> markDone(String id, bool done) async {
    final items = await list();
    final i = items.indexWhere((r) => r.id == id);
    if (i < 0) return;
    final r = items[i];
    items[i] = Reminder(
      id: r.id,
      title: r.title,
      message: r.message,
      agentId: r.agentId,
      time: r.time,
      done: done,
    );
    await _save(items);
  }

  Future<void> delete(String id) async {
    final items = await list();
    items.removeWhere((r) => r.id == id);
    await _save(items);
  }

  /// Reminders whose time has arrived and are not done yet.
  Future<List<Reminder>> due() async {
    final now = DateTime.now();
    final items = await list();
    return items
        .where((r) => !r.done && !r.time.isAfter(now))
        .toList();
  }

  Future<void> _save(List<Reminder> items) async {
    final previous = await _storage.read(key: _key);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _backupKey, value: previous);
    }
    await _storage.write(
      key: _key,
      value: jsonEncode(items.map((r) => r.toJson()).toList()),
    );
  }
}
