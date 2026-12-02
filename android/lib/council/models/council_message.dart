import '../../services/safe_decode.dart';

/// One message on the council bus: a user message, an agent reply,
/// a vote, a supervisor review, the manager summary, or an error.
///
/// [agentId] is a [CouncilAgent] id, or `'user'` | `'system'` |
/// `'manager'`. [kind] is `'message'` | `'vote'` | `'review'` |
/// `'summary'` | `'error'`.
class CouncilMessage {
  static const Set<String> kinds = {
    'message',
    'vote',
    'review',
    'summary',
    'error',
  };

  final String id;
  final String sessionId;
  final String agentId;
  final int round;
  final String kind;
  final String text;
  final String? reasoning;
  final String? voteFor;
  final bool? consensus;
  final DateTime createdAt;

  const CouncilMessage({
    required this.id,
    required this.sessionId,
    required this.agentId,
    required this.round,
    required this.kind,
    required this.text,
    this.reasoning,
    this.voteFor,
    this.consensus,
    required this.createdAt,
  });

  CouncilMessage copyWith({
    String? sessionId,
    String? agentId,
    int? round,
    String? kind,
    String? text,
    String? reasoning,
    String? voteFor,
    bool? consensus,
    DateTime? createdAt,
    bool clearReasoning = false,
    bool clearVoteFor = false,
    bool clearConsensus = false,
  }) =>
      CouncilMessage(
        id: id,
        sessionId: sessionId ?? this.sessionId,
        agentId: agentId ?? this.agentId,
        round: round ?? this.round,
        kind: kind ?? this.kind,
        text: text ?? this.text,
        reasoning:
            clearReasoning ? null : (reasoning ?? this.reasoning),
        voteFor: clearVoteFor ? null : (voteFor ?? this.voteFor),
        consensus:
            clearConsensus ? null : (consensus ?? this.consensus),
        createdAt: createdAt ?? this.createdAt,
      );

  /// Lenient decode: wrong-typed or missing optional fields fall
  /// back to defaults instead of throwing. Only a missing/empty id
  /// is truly unusable and throws — callers skip such an entry
  /// instead of failing the whole list.
  factory CouncilMessage.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('council message without id');
    final rawKind = safeStr(j['kind'], 'message');
    final kind = kinds.contains(rawKind) ? rawKind : 'message';
    bool? consensus;
    if (j['consensus'] != null) consensus = safeBool(j['consensus']);
    return CouncilMessage(
      id: id,
      sessionId: safeStr(j['session_id']),
      agentId: safeStr(j['agent_id'], 'system'),
      round: safeInt(j['round'], 1),
      kind: kind,
      text: safeStr(j['text']),
      reasoning: safeStrOrNull(j['reasoning']),
      voteFor: safeStrOrNull(j['vote_for']),
      consensus: consensus,
      createdAt: safeDate(j['created_at']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'session_id': sessionId,
        'agent_id': agentId,
        'round': round,
        'kind': kind,
        'text': text,
        'reasoning': reasoning,
        'vote_for': voteFor,
        'consensus': consensus,
        'created_at': createdAt.toIso8601String(),
      };
}
