import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'safe_decode.dart';

/// A department: a real grouping of agents in the sidebar roster
/// (MausBot-style). Agents are assigned to a department in agent
/// settings; the sidebar groups by department; a department can be
/// renamed or deleted. Deleting a department NEVER deletes its
/// agents — they simply become ungrouped.
class Department {
  final String id;
  final String name;
  final int color; // ARGB, used for the department dot in the sidebar

  const Department({
    required this.id,
    required this.name,
    this.color = 0xFF8B5CF6,
  });

  factory Department.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('department without id');
    return Department(
      id: id,
      name: safeStr(j['name']),
      color: safeInt(j['color'], 0xFF8B5CF6),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'color': color,
      };
}

class DepartmentStore {
  static const _key = 'turkbot_departments';
  static const _storage = FlutterSecureStorage();

  static const _backupKey = 'turkbot_departments.bak';

  static const _seededKey = 'turkbot_departments_seeded';

  /// The 8 departments a fresh install starts with (no limit on how
  /// many the user can add). Seeding lives HERE, in the store, so the
  /// defaults exist wherever the list is first read — the Add/Edit
  /// account dialogs, the sidebar, Settings — not only when the
  /// Departments screen is opened first.
  static const _defaultDepartments = <(String, int)>[
    ('عمومی', 0xFF8B5CF6),
    ('کار', 0xFF0EA5E9),
    ('شخصی', 0xFF059669),
    ('محتوا', 0xFFF97316),
    ('مشتریان', 0xFF14B8A6),
    ('پشتیبانی', 0xFFEC4899),
    ('مالی', 0xFFF59E0B),
    ('توسعه', 0xFF6366F1),
  ];

  static bool _seedChecked = false;

  /// Seeds the 8 defaults once, on first read, only when nothing
  /// exists yet. Best-effort: on any failure the flag resets so a
  /// later read retries. Deleting all departments later does NOT
  /// re-seed (the flag stays '1').
  Future<void> ensureSeeded() async {
    if (_seedChecked) return;
    _seedChecked = true;
    try {
      final raw = await _storage.read(key: _key);
      if (raw != null && raw.isNotEmpty) return;
      final seeded = await _storage.read(key: _seededKey);
      if (seeded == '1') return;
      final created = _defaultDepartments
          .map((d) => Department(
                id: newId('dep'),
                name: d.$1,
                color: d.$2,
              ))
          .toList();
      await _save(created);
      await _storage.write(key: _seededKey, value: '1');
    } catch (_) {
      _seedChecked = false;
    }
  }

  Future<List<Department>> list() async {
    await ensureSeeded();
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      final out = <Department>[];
      for (final e in list) {
        try {
          if (e is Map) {
            out.add(
                Department.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt department is skipped, not fatal (L2).
        }
      }
      return out;
    } catch (_) {
      // Whole blob unreadable: last-good backup before [] (D2).
      try {
        final backup = await _storage.read(key: _backupKey);
        if (backup != null && backup.isNotEmpty) {
          final list = jsonDecode(backup) as List;
          final out = <Department>[];
          for (final e in list) {
            try {
              if (e is Map) {
                out.add(Department.fromJson(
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

  Future<Department> create(String name, {int color = 0xFF8B5CF6}) async {
    final departments = await list();
    final d = Department(
      id: newId('dep'),
      name: name.trim(),
      color: color,
    );
    departments.add(d);
    await _save(departments);
    return d;
  }

  /// Creates many departments with ONE storage write (E22/L19):
  /// the old per-item creates each did a full list()+save round-trip.
  Future<List<Department>> createMany(
    List<(String, int)> items,
  ) async {
    final departments = await list();
    final created = items
        .map(
          (item) => Department(
            id: newId('dep'),
            name: item.$1.trim(),
            color: item.$2,
          ),
        )
        .toList();
    departments.addAll(created);
    await _save(departments);
    return created;
  }

  Future<void> rename(String id, String name) async {
    final departments = await list();
    final i = departments.indexWhere((d) => d.id == id);
    if (i < 0) return;
    departments[i] = Department(
      id: departments[i].id,
      name: name.trim(),
      color: departments[i].color,
    );
    await _save(departments);
  }

  Future<void> setColor(String id, int color) async {
    final departments = await list();
    final i = departments.indexWhere((d) => d.id == id);
    if (i < 0) return;
    departments[i] = Department(
      id: departments[i].id,
      name: departments[i].name,
      color: color,
    );
    await _save(departments);
  }

  /// Deleting a department only removes the grouping. Agents that
  /// belonged to it keep their departmentId value; every reader
  /// treats a missing department as "ungrouped" (see
  /// [DepartmentStore.exists]), and agent settings can reassign
  /// them. When [api] is passed, members are ungrouped FIRST via
  /// ApiClient.updateAccount (D31) so a throw mid-loop cannot
  /// leave half the members grouped; without [api] the caller
  /// must ungroup first itself (departments_screen does).
  Future<void> delete(String id, {ApiClient? api}) async {
    if (api != null) {
      final accounts = await api.listAccounts();
      for (final a in accounts) {
        if (a.departmentId == id) {
          await api.updateAccount(a.copyWith(clearDepartment: true));
        }
      }
    }
    final departments = await list();
    departments.removeWhere((d) => d.id == id);
    await _save(departments);
  }

  Future<bool> exists(String id) async {
    final departments = await list();
    return departments.any((d) => d.id == id);
  }

  Future<void> _save(List<Department> departments) async {
    final previous = await _storage.read(key: _key);
    if (previous != null && previous.isNotEmpty) {
      await _storage.write(key: _backupKey, value: previous);
    }
    await _storage.write(
      key: _key,
      value: jsonEncode(departments.map((d) => d.toJson()).toList()),
    );
  }
}
