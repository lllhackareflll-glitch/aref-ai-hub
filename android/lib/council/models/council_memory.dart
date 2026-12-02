import '../../services/safe_decode.dart';

/// Short text memory of one council session, per agent or shared.
///
/// [agentId] is a [CouncilAgent] id, or `'shared'` for the council's
/// shared memory. Only short summaries are stored here, never the
/// raw full history. Storage key inside `turkbot_council_memory`:
/// `'$sessionId:$agentId'` (see [keyFor]).
class CouncilMemory {
  final String sessionId;
  final String agentId;
  final String summary;
  final DateTime updatedAt;

  const CouncilMemory({
    required this.sessionId,
    required this.agentId,
    required this.summary,
    required this.updatedAt,
  });

  /// Storage key for this memory inside the memories map.
  static String keyFor(String sessionId, String agentId) =>
      '$sessionId:$agentId';

  /// This memory's own storage key.
  String get key => keyFor(sessionId, agentId);

  CouncilMemory copyWith({
    String? summary,
    DateTime? updatedAt,
  }) =>
      CouncilMemory(
        sessionId: sessionId,
        agentId: agentId,
        summary: summary ?? this.summary,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  /// Lenient decode: wrong-typed or missing optional fields fall
  /// back to defaults instead of throwing. A missing/empty
  /// [sessionId] or [agentId] is unusable and throws — callers skip
  /// such an entry instead of failing the whole map.
  factory CouncilMemory.fromJson(Map<String, dynamic> j) {
    final sessionId = safeStr(j['session_id']);
    if (sessionId.isEmpty) {
      throw ArgumentError('council memory without session_id');
    }
    final agentId = safeStr(j['agent_id']);
    if (agentId.isEmpty) {
      throw ArgumentError('council memory without agent_id');
    }
    return CouncilMemory(
      sessionId: sessionId,
      agentId: agentId,
      summary: safeStr(j['summary']),
      updatedAt: safeDate(j['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => {
        'session_id': sessionId,
        'agent_id': agentId,
        'summary': summary,
        'updated_at': updatedAt.toIso8601String(),
      };
}
