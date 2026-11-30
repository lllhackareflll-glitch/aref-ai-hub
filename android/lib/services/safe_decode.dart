import 'dart:math';

/// Lenient JSON decoding helpers (L2) + collision-free IDs (D36).
///
/// Wrong-typed or missing optional fields fall back to defaults
/// instead of throwing, so one corrupt stored entry can be skipped
/// by its caller instead of emptying a whole list. Only a missing
/// id is unusable — callers throw on that and skip the entry.
String safeStr(Object? v, [String fallback = '']) {
  if (v == null) return fallback;
  if (v is String) return v;
  return v.toString();
}

String? safeStrOrNull(Object? v) {
  if (v == null) return null;
  if (v is String) return v.isEmpty ? null : v;
  final s = v.toString();
  return s.isEmpty ? null : s;
}

bool safeBool(Object? v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.trim().toLowerCase();
    if (s == 'true' || s == '1' || s == 'yes') return true;
    if (s == 'false' || s == '0' || s == 'no') return false;
  }
  return fallback;
}

int safeInt(Object? v, [int fallback = 0]) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim()) ?? fallback;
  return fallback;
}

DateTime safeDate(Object? v, [DateTime? fallback]) {
  if (v is String) {
    final d = DateTime.tryParse(v);
    if (d != null) return d;
  }
  return fallback ?? DateTime.now();
}

/// Unique id: millisecond timestamp + random suffix, so two creates
/// in the same millisecond never share an id (D36). Old
/// `local-<ms>` ids stay valid — only new ids use this format.
String newId(String prefix) {
  final r = Random.secure().nextInt(1 << 32).toRadixString(16);
  return '$prefix-${DateTime.now().millisecondsSinceEpoch}-$r';
}

int? safeIntOrNull(Object? v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}
