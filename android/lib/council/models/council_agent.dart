import '../../services/safe_decode.dart';

/// One council member: an inference persona on the Meta Model API,
/// not a web account ([AgentAccount]). It has no web session; only
/// when it is chosen as executor is the final result handed to a
/// linked [AgentAccount] workspace — manually, never automated.
///
/// Roles: `manager` | `chief` | `supervisor` | `researcher` |
/// `analyst` | `specialist`.
class CouncilAgent {
  static const Set<String> roles = {
    'manager',
    'chief',
    'supervisor',
    'researcher',
    'analyst',
    'specialist',
  };

  final String id;
  final String name;
  final String role;
  final String model;
  final String systemPrompt;
  final String? avatarPath;
  final int? avatarColor;
  final String? accountId;
  final DateTime createdAt;

  /// Cumulative usage of this agent across sessions (updated by the
  /// Orchestrator via [copyWith]; informational only).
  final int tokenUsage;

  /// Cumulative estimated cost in USD (same as [tokenUsage]).
  final double costUsd;

  const CouncilAgent({
    required this.id,
    required this.name,
    required this.role,
    required this.model,
    required this.systemPrompt,
    this.avatarPath,
    this.avatarColor,
    this.accountId,
    required this.createdAt,
    this.tokenUsage = 0,
    this.costUsd = 0.0,
  });

  /// First letter of the display name (or '؟'), for the avatar.
  String get avatarLetter {
    final t = name.trim();
    return t.isEmpty ? '؟' : t[0];
  }

  CouncilAgent copyWith({
    String? name,
    String? role,
    String? model,
    String? systemPrompt,
    String? avatarPath,
    int? avatarColor,
    String? accountId,
    DateTime? createdAt,
    int? tokenUsage,
    double? costUsd,
    bool clearAvatarPath = false,
    bool clearAccountId = false,
    bool clearAvatarColor = false,
  }) =>
      CouncilAgent(
        id: id,
        name: name ?? this.name,
        role: role ?? this.role,
        model: model ?? this.model,
        systemPrompt: systemPrompt ?? this.systemPrompt,
        avatarPath:
            clearAvatarPath ? null : (avatarPath ?? this.avatarPath),
        avatarColor:
            clearAvatarColor ? null : (avatarColor ?? this.avatarColor),
        accountId:
            clearAccountId ? null : (accountId ?? this.accountId),
        createdAt: createdAt ?? this.createdAt,
        tokenUsage: tokenUsage ?? this.tokenUsage,
        costUsd: costUsd ?? this.costUsd,
      );

  /// Lenient decode: wrong-typed or missing optional fields fall
  /// back to defaults instead of throwing. Only a missing/empty id
  /// is truly unusable and throws — callers skip such an entry
  /// instead of failing the whole list.
  factory CouncilAgent.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('council agent without id');
    final rawRole = safeStr(j['role'], 'specialist');
    final role = roles.contains(rawRole) ? rawRole : 'specialist';
    return CouncilAgent(
      id: id,
      name: safeStr(j['name']),
      role: role,
      model: safeStr(j['model'], 'muse-spark-1.3'),
      systemPrompt: safeStr(j['system_prompt']),
      avatarPath: safeStrOrNull(j['avatar_path']),
      avatarColor: safeIntOrNull(j['avatar_color']),
      accountId: safeStrOrNull(j['account_id']),
      createdAt: safeDate(j['created_at']),
      tokenUsage: safeInt(j['token_usage']),
      costUsd: _safeDouble(j['cost_usd']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'role': role,
        'model': model,
        'system_prompt': systemPrompt,
        'avatar_path': avatarPath,
        'avatar_color': avatarColor,
        'account_id': accountId,
        'created_at': createdAt.toIso8601String(),
        'token_usage': tokenUsage,
        'cost_usd': costUsd,
      };
}

double _safeDouble(Object? v, [double fallback = 0.0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim()) ?? fallback;
  return fallback;
}
