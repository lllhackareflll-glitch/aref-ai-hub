import 'dart:convert';

/// One conference room: several connected AI accounts analyse ONE brief
/// from the user, each writes down its conclusion, and one member is
/// picked as the executor that actually runs the work.
///
/// The agents do not talk to each other directly — no provider offers
/// an API for that — so the room is the honest version of the idea:
/// one brief, sent to every member's own workspace; conclusions are
/// collected in the room; the chosen executor's workspace is opened
/// to do the job.
class ConferenceRoom {
  final String id;
  final String title;
  final String brief;
  final List<String> memberIds; // AgentAccount ids
  final Map<String, String> conclusions; // accountId -> conclusion text
  final String? executorId; // accountId picked to run the work
  final String status; // open | decided | done

  const ConferenceRoom({
    required this.id,
    required this.title,
    required this.brief,
    required this.memberIds,
    this.conclusions = const {},
    this.executorId,
    this.status = 'open',
  });

  ConferenceRoom copyWith({
    String? title,
    String? brief,
    List<String>? memberIds,
    Map<String, String>? conclusions,
    String? executorId,
    String? status,
  }) =>
      ConferenceRoom(
        id: id,
        title: title ?? this.title,
        brief: brief ?? this.brief,
        memberIds: memberIds ?? this.memberIds,
        conclusions: conclusions ?? this.conclusions,
        executorId: executorId ?? this.executorId,
        status: status ?? this.status,
      );

  factory ConferenceRoom.fromJson(Map<String, dynamic> j) => ConferenceRoom(
        id: j['id'] as String,
        title: j['title'] as String,
        brief: j['brief'] as String,
        memberIds: (j['member_ids'] as List).map((e) => e as String).toList(),
        conclusions: (j['conclusions'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, v as String)),
        executorId: j['executor_id'] as String?,
        status: j['status'] as String? ?? 'open',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'brief': brief,
        'member_ids': memberIds,
        'conclusions': conclusions,
        'executor_id': executorId,
        'status': status,
      };

  static String encodeList(List<ConferenceRoom> rooms) =>
      jsonEncode(rooms.map((r) => r.toJson()).toList());

  static List<ConferenceRoom> decodeList(String raw) {
    if (raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list.map((e) => ConferenceRoom.fromJson(e)).toList();
  }
}
