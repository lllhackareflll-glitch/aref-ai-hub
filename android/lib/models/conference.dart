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

  factory DiscussionTurn.fromJson(Map<String, dynamic> j) => DiscussionTurn(
        id: j['id'] as String,
        accountId: j['account_id'] as String,
        round: (j['round'] as num?)?.toInt() ?? 1,
        text: j['text'] as String,
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? '') ??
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
    bool clearExecutor = false,
    bool clearSupervisor = false,
    bool clearChief = false,
    bool clearFinalConclusion = false,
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
      );

  factory ConferenceRoom.fromJson(Map<String, dynamic> j) => ConferenceRoom(
        id: j['id'] as String,
        title: j['title'] as String,
        brief: j['brief'] as String,
        memberIds: (j['member_ids'] as List).map((e) => e as String).toList(),
        conclusions: (j['conclusions'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, v as String)),
        executorId: j['executor_id'] as String?,
        supervisorId: j['supervisor_id'] as String?,
        chiefId: j['chief_id'] as String?,
        status: j['status'] as String? ?? 'open',
        stage: j['stage'] as String? ?? 'discussion',
        turns: (j['turns'] as List? ?? [])
            .map((e) => DiscussionTurn.fromJson(e as Map<String, dynamic>))
            .toList(),
        votes: (j['votes'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, v as String)),
        finalConclusion: j['final_conclusion'] as String?,
        currentRound: (j['current_round'] as num?)?.toInt() ?? 1,
      );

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
      };

  static String encodeList(List<ConferenceRoom> rooms) =>
      jsonEncode(rooms.map((r) => r.toJson()).toList());

  static List<ConferenceRoom> decodeList(String raw) {
    if (raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list.map((e) => ConferenceRoom.fromJson(e)).toList();
  }
}
