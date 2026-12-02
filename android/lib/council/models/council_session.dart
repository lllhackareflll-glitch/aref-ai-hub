import '../../services/safe_decode.dart';
import 'council_message.dart';

/// One council session: topic, members, discussion rounds, votes,
/// supervisor review and the manager's final summary.
///
/// Status: `'active'` | `'voting'` | `'review'` | `'done'` |
/// `'failed'` | `'no_key'` | `'cancelled'` | `'interrupted'`.
/// Legacy local sessions may still carry `voting`/`review`/`no_key`;
/// the hosted backend produces `running` (→ `active`), `done`,
/// `failed`, `cancelled` and `interrupted` (the server restarted
/// mid-run — resumable, not terminal).
class CouncilSession {
  static const Set<String> statuses = {
    'active',
    'voting',
    'review',
    'done',
    'failed',
    'no_key',
    'cancelled',
    'interrupted',
  };

  final String id;
  final String title;
  final String topic;
  final List<String> memberIds;
  final int maxRounds;
  final int currentRound;
  final String status;
  final String? executorId;
  final String? supervisorId;
  final String? chiefId;
  final List<CouncilMessage> messages;
  final Map<String, String> votes;
  final String? managerSummary;
  final DateTime createdAt;
  final DateTime? finishedAt;

  /// Cumulative input tokens used by this session.
  final int inputTokens;

  /// Cumulative output tokens used by this session.
  final int outputTokens;

  /// Session token budget (input + output). Default 60000.
  final int tokenBudget;

  /// True when the user archived this session (local flag,
  /// mirrored to the backend when the session has one).
  final bool isArchived;

  /// Id of this session on the hosted backend, or null when the
  /// session was never started there (created locally only).
  final String? backendSessionId;

  const CouncilSession({
    required this.id,
    required this.title,
    required this.topic,
    required this.memberIds,
    this.maxRounds = 5,
    this.currentRound = 0,
    this.status = 'active',
    this.executorId,
    this.supervisorId,
    this.chiefId,
    this.messages = const [],
    this.votes = const {},
    this.managerSummary,
    required this.createdAt,
    this.finishedAt,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.tokenBudget = 60000,
    this.isArchived = false,
    this.backendSessionId,
  });

  /// Total tokens used (input + output) in this session.
  int get totalTokens => inputTokens + outputTokens;

  /// True when the session reached a terminal status.
  bool get isFinished =>
      status == 'done' ||
      status == 'failed' ||
      status == 'no_key' ||
      status == 'cancelled';

  /// Fraction of the token budget used (0.0–1.0+, may exceed 1.0).
  double get budgetUsedFraction =>
      tokenBudget <= 0 ? 0.0 : totalTokens / tokenBudget;

  CouncilSession copyWith({
    String? title,
    String? topic,
    List<String>? memberIds,
    int? maxRounds,
    int? currentRound,
    String? status,
    String? executorId,
    String? supervisorId,
    String? chiefId,
    List<CouncilMessage>? messages,
    Map<String, String>? votes,
    String? managerSummary,
    DateTime? createdAt,
    DateTime? finishedAt,
    int? inputTokens,
    int? outputTokens,
    int? tokenBudget,
    bool? isArchived,
    String? backendSessionId,
    bool clearExecutorId = false,
    bool clearSupervisorId = false,
    bool clearChiefId = false,
    bool clearManagerSummary = false,
    bool clearFinishedAt = false,
    bool clearBackendSessionId = false,
  }) =>
      CouncilSession(
        id: id,
        title: title ?? this.title,
        topic: topic ?? this.topic,
        memberIds: memberIds ?? this.memberIds,
        maxRounds: maxRounds ?? this.maxRounds,
        currentRound: currentRound ?? this.currentRound,
        status: status ?? this.status,
        executorId:
            clearExecutorId ? null : (executorId ?? this.executorId),
        supervisorId: clearSupervisorId
            ? null
            : (supervisorId ?? this.supervisorId),
        chiefId: clearChiefId ? null : (chiefId ?? this.chiefId),
        messages: messages ?? this.messages,
        votes: votes ?? this.votes,
        managerSummary: clearManagerSummary
            ? null
            : (managerSummary ?? this.managerSummary),
        createdAt: createdAt ?? this.createdAt,
        finishedAt:
            clearFinishedAt ? null : (finishedAt ?? this.finishedAt),
        inputTokens: inputTokens ?? this.inputTokens,
        outputTokens: outputTokens ?? this.outputTokens,
        tokenBudget: tokenBudget ?? this.tokenBudget,
        isArchived: isArchived ?? this.isArchived,
        backendSessionId: clearBackendSessionId
            ? null
            : (backendSessionId ?? this.backendSessionId),
      );

  /// Lenient decode: wrong-typed or missing optional fields fall
  /// back to defaults instead of throwing. One corrupt message
  /// inside [messages] is skipped, not fatal. Only a missing/empty
  /// id is truly unusable and throws — callers skip such an entry
  /// instead of failing the whole list.
  factory CouncilSession.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('council session without id');
    final rawStatus = safeStr(j['status'], 'active');
    final status = statuses.contains(rawStatus) ? rawStatus : 'active';
    final rawMaxRounds = safeInt(j['max_rounds'], 5);
    final maxRounds = rawMaxRounds.clamp(1, 5);
    final memberIds = <String>[];
    final rawMembers = j['member_ids'];
    if (rawMembers is List) {
      for (final e in rawMembers) {
        final s = e.toString();
        if (s.isNotEmpty) memberIds.add(s);
      }
    }
    final messages = <CouncilMessage>[];
    final rawMessages = j['messages'];
    if (rawMessages is List) {
      for (final e in rawMessages) {
        try {
          if (e is Map) {
            messages.add(CouncilMessage.fromJson(
                Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt message is skipped, not fatal.
        }
      }
    }
    final votes = <String, String>{};
    final rawVotes = j['votes'];
    if (rawVotes is Map) {
      for (final entry in rawVotes.entries) {
        final k = entry.key.toString();
        final v = entry.value?.toString() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) votes[k] = v;
      }
    }
    DateTime? finishedAt;
    final finishedRaw = safeStrOrNull(j['finished_at']);
    if (finishedRaw != null) {
      finishedAt = DateTime.tryParse(finishedRaw);
    }
    return CouncilSession(
      id: id,
      title: safeStr(j['title']),
      topic: safeStr(j['topic']),
      memberIds: memberIds,
      maxRounds: maxRounds,
      currentRound: safeInt(j['current_round']),
      status: status,
      executorId: safeStrOrNull(j['executor_id']),
      supervisorId: safeStrOrNull(j['supervisor_id']),
      chiefId: safeStrOrNull(j['chief_id']),
      messages: messages,
      votes: votes,
      managerSummary: safeStrOrNull(j['manager_summary']),
      createdAt: safeDate(j['created_at']),
      finishedAt: finishedAt,
      inputTokens: safeInt(j['input_tokens']),
      outputTokens: safeInt(j['output_tokens']),
      tokenBudget: safeInt(j['token_budget'], 60000),
      isArchived: safeBool(j['is_archived']),
      backendSessionId: safeStrOrNull(j['backend_session_id']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'topic': topic,
        'member_ids': memberIds,
        'max_rounds': maxRounds,
        'current_round': currentRound,
        'status': status,
        'executor_id': executorId,
        'supervisor_id': supervisorId,
        'chief_id': chiefId,
        'messages': messages.map((m) => m.toJson()).toList(),
        'votes': votes,
        'manager_summary': managerSummary,
        'created_at': createdAt.toIso8601String(),
        'finished_at': finishedAt?.toIso8601String(),
        'input_tokens': inputTokens,
        'output_tokens': outputTokens,
        'token_budget': tokenBudget,
        'is_archived': isArchived,
        'backend_session_id': backendSessionId,
      };
}
