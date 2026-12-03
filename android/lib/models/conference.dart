import 'dart:convert';

/// One discussion turn: a single message in a conference room.
///
/// Turns are ONLY created from text the user pastes or types —
/// never generated, simulated or faked by the app. A turn whose
/// [accountId] is 'user' is the user's own message to all members.
class DiscussionTurn {
  final String id;
  final String accountId; // member id, or 'user' for the user's message
  final int round;
  final String text;
  final DateTime createdAt;

  const DiscussionTurn({
    required this.id,
    required this.accountId,
    required this.round,
    required this.text,
    required this.createdAt,
  });

  /// Lenient decode: wrong-typed fields fall back to defaults
  /// instead of throwing, so one bad stored turn cannot kill a
  /// whole room (see ConferenceRoom.fromJson, which skips bad turns).
  factory DiscussionTurn.fromJson(Map<String, dynamic> j) =>
      DiscussionTurn(
        id: (j['id'] as Object?)?.toString() ?? '',
        accountId: (j['account_id'] as Object?)?.toString() ?? 'user',
        round: (j['round'] as num?)?.toInt() ?? 1,
        text: (j['text'] as Object?)?.toString() ?? '',
        createdAt: DateTime.tryParse(
                (j['created_at'] as Object?)?.toString() ?? '') ??
            DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'account_id': accountId,
        'round': round,
        'text': text,
        'created_at': createdAt.toIso8601String(),
      };
}

/// One conference room: several connected AI accounts analyse ONE brief
/// from the user, each writes down its conclusion, and one member is
/// picked as the executor that actually runs the work.
///
/// The agents do not talk to each other directly — no provider offers
/// an API for that — so the room is the honest version of the idea:
/// one brief, sent to every member's own workspace; conclusions are
/// collected in the room; the chosen executor's workspace is opened
/// to do the job.
///
/// The discussion runs in rounds: the user sends a message (a turn),
/// every member replies in the new round (their pasted replies become
/// turns), then the members vote on whose result wins; one executor
/// (مجری) runs the work, one supervisor (ناظر) watches it, one chief
/// (ریس) has the final say.
class ConferenceRoom {
  final String id;
  final String title;
  final String brief;
  final List<String> memberIds; // AgentAccount ids
  final Map<String, String> conclusions; // accountId -> conclusion text
  final String? executorId; // مجری: runs the work
  final String? supervisorId; // ناظر: watches the work
  final String? chiefId; // ریس: final say
  final String status; // open | decided | done
  final String stage; // discussion | voting | running | done
  final List<DiscussionTurn> turns; // discussion, grouped by round
  final Map<String, String> votes; // voter accountId -> candidate accountId
  final String? finalConclusion; // the chief's final result
  final int currentRound; // round members reply in
  /// Finding 17: the in-memory broadcast state, persisted so a
  /// reopened room keeps collecting replies to the same message.
  final String? pendingMessage; // last broadcast message text
  final String? collectSinceIso; // when it was sent (ISO 8601)
  /// Path of the room's profile photo, copied into the app's own
  /// documents dir by AvatarService (same pattern as
  /// [AgentAccount.avatarPath]). Null = the first letter of the
  /// title on the gold colour.
  final String? avatarPath;

  const ConferenceRoom({
    required this.id,
    required this.title,
    required this.brief,
    required this.memberIds,
    this.conclusions = const {},
    this.executorId,
    this.supervisorId,
    this.chiefId,
    this.status = 'open',
    this.stage = 'discussion',
    this.turns = const [],
    this.votes = const {},
    this.finalConclusion,
    this.currentRound = 1,
    this.pendingMessage,
    this.collectSinceIso,
    this.avatarPath,
  });

  ConferenceRoom copyWith({
    String? title,
    String? brief,
    List<String>? memberIds,
    Map<String, String>? conclusions,
    String? executorId,
    String? supervisorId,
    String? chiefId,
    String? status,
    String? stage,
    List<DiscussionTurn>? turns,
    Map<String, String>? votes,
    String? finalConclusion,
    int? currentRound,
    String? pendingMessage,
    String? collectSinceIso,
    String? avatarPath,
    bool clearExecutor = false,
    bool clearSupervisor = false,
    bool clearChief = false,
    bool clearFinalConclusion = false,
    bool clearAvatarPath = false,
  }) =>
      ConferenceRoom(
        id: id,
        title: title ?? this.title,
        brief: brief ?? this.brief,
        memberIds: memberIds ?? this.memberIds,
        conclusions: conclusions ?? this.conclusions,
        executorId: clearExecutor ? null : (executorId ?? this.executorId),
        supervisorId:
            clearSupervisor ? null : (supervisorId ?? this.supervisorId),
        chiefId: clearChief ? null : (chiefId ?? this.chiefId),
        status: status ?? this.status,
        stage: stage ?? this.stage,
        turns: turns ?? this.turns,
        votes: votes ?? this.votes,
        finalConclusion: clearFinalConclusion
            ? null
            : (finalConclusion ?? this.finalConclusion),
        currentRound: currentRound ?? this.currentRound,
        pendingMessage: pendingMessage ?? this.pendingMessage,
        collectSinceIso: collectSinceIso ?? this.collectSinceIso,
        avatarPath:
            clearAvatarPath ? null : (avatarPath ?? this.avatarPath),
      );

  /// Lenient decode: wrong-typed or missing optional fields fall
  /// back to defaults; a malformed turn is skipped, not fatal.
  /// Only a missing/empty id is truly unusable and throws —
  /// decodeList skips such an entry instead of failing the list.
  factory ConferenceRoom.fromJson(Map<String, dynamic> j) {
    final id = (j['id'] as Object?)?.toString() ?? '';
    if (id.isEmpty) throw ArgumentError('room without id');
    final turns = <DiscussionTurn>[];
    for (final e in (j['turns'] as List? ?? [])) {
      try {
        if (e is Map) {
          turns.add(
              DiscussionTurn.fromJson(Map<String, dynamic>.from(e)));
        }
      } catch (_) {
        // One bad stored turn is skipped, not fatal.
      }
    }
    return ConferenceRoom(
      id: id,
      title: (j['title'] as Object?)?.toString() ?? '',
      brief: (j['brief'] as Object?)?.toString() ?? '',
      memberIds:
          (j['member_ids'] as List? ?? []).map((e) => e.toString()).toList(),
      conclusions: (j['conclusions'] as Map? ?? {})
          .map((k, v) => MapEntry(k.toString(), v.toString())),
      executorId: (j['executor_id'] as Object?)?.toString(),
      supervisorId: (j['supervisor_id'] as Object?)?.toString(),
      chiefId: (j['chief_id'] as Object?)?.toString(),
      status: (j['status'] as Object?)?.toString() ?? 'open',
      stage: (j['stage'] as Object?)?.toString() ?? 'discussion',
      turns: turns,
      votes: (j['votes'] as Map? ?? {})
          .map((k, v) => MapEntry(k.toString(), v.toString())),
      finalConclusion: (j['final_conclusion'] as Object?)?.toString(),
      currentRound: (j['current_round'] as num?)?.toInt() ?? 1,
      pendingMessage: (j['pending_message'] as Object?)?.toString(),
      collectSinceIso: (j['collect_since'] as Object?)?.toString(),
      avatarPath: (j['avatar_path'] as Object?)?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'brief': brief,
        'member_ids': memberIds,
        'conclusions': conclusions,
        'executor_id': executorId,
        'supervisor_id': supervisorId,
        'chief_id': chiefId,
        'status': status,
        'stage': stage,
        'turns': turns.map((t) => t.toJson()).toList(),
        'votes': votes,
        'final_conclusion': finalConclusion,
        'current_round': currentRound,
        'pending_message': pendingMessage,
        'collect_since': collectSinceIso,
        'avatar_path': avatarPath,
      };

  static String encodeList(List<ConferenceRoom> rooms) =>
      jsonEncode(rooms.map((r) => r.toJson()).toList());

  static List<ConferenceRoom> decodeList(String raw) {
    if (raw.isEmpty) return [];
    // A corrupt stored list (or one bad room) must not kill the
    // whole conference list: skip bad entries, return [] if the
    // list itself is unreadable.
    try {
      final list = jsonDecode(raw) as List;
      final out = <ConferenceRoom>[];
      for (final e in list) {
        try {
          if (e is Map) {
            out.add(
                ConferenceRoom.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt stored room is skipped, not fatal.
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }
}
