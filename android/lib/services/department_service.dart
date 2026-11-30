import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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

  factory Department.fromJson(Map<String, dynamic> j) => Department(
        id: j['id'] as String,
        name: j['name'] as String,
        color: (j['color'] as num?)?.toInt() ?? 0xFF8B5CF6,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'color': color,
      };
}

class DepartmentStore {
  static const _key = 'turkbot_departments';
  static const _storage = FlutterSecureStorage();

  Future<List<Department>> list() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => Department.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<Department> create(String name, {int color = 0xFF8B5CF6}) async {
    final departments = await list();
    final d = Department(
      id: 'dep-${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      color: color,
    );
    departments.add(d);
    await _save(departments);
    return d;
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
  /// them. Callers that hold the account list should also clear
  /// the stale departmentId via ApiClient.updateAccount when they
  /// can — but it is never required for correctness.
  Future<void> delete(String id) async {
    final departments = await list();
    departments.removeWhere((d) => d.id == id);
    await _save(departments);
  }

  Future<bool> exists(String id) async {
    final departments = await list();
    return departments.any((d) => d.id == id);
  }

  Future<void> _save(List<Department> departments) async {
    await _storage.write(
      key: _key,
      value: jsonEncode(departments.map((d) => d.toJson()).toList()),
    );
  }
}
