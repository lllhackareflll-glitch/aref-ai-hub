import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../services/safe_decode.dart';

/// Thrown when the hosted council backend cannot be reached at
/// all (no network, DNS/connection failure, timeout, or a 5xx).
/// The UI shows [persianMessage] and offers a retry.
class BackendUnavailable implements Exception {
  final String persianMessage;

  const BackendUnavailable(this.persianMessage);

  @override
  String toString() => persianMessage;
}

/// Thrown when the backend answered but the request failed or
/// the answer could not be understood (4xx, malformed JSON,
/// wrong JSON shape). The UI shows [persianMessage].
class BackendException implements Exception {
  final String persianMessage;

  const BackendException(this.persianMessage);

  @override
  String toString() => persianMessage;
}

/// One provider row of `GET /council/health`.
class CouncilBackendProvider {
  final String name;
  final bool configured;
  final String status;
  final int dailyUsed;
  final int dailyLimit;

  const CouncilBackendProvider({
    required this.name,
    required this.configured,
    required this.status,
    required this.dailyUsed,
    required this.dailyLimit,
  });

  factory CouncilBackendProvider.fromJson(Map<String, dynamic> j) {
    return CouncilBackendProvider(
      name: safeStr(j['name']),
      configured: safeBool(j['configured']),
      status: safeStr(j['status'], 'no_key'),
      dailyUsed: safeInt(j['dailyUsed']),
      dailyLimit: safeInt(j['dailyLimit']),
    );
  }
}

/// Result of `GET /council/health`.
class CouncilBackendHealth {
  final String status;
  final List<CouncilBackendProvider> providers;
  final String version;

  const CouncilBackendHealth({
    required this.status,
    required this.providers,
    required this.version,
  });

  factory CouncilBackendHealth.fromJson(Map<String, dynamic> j) {
    final providers = <CouncilBackendProvider>[];
    final raw = j['providers'];
    if (raw is List) {
      for (final e in raw) {
        try {
          if (e is Map) {
            providers.add(CouncilBackendProvider.fromJson(
                Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt provider row is skipped, not fatal.
        }
      }
    }
    return CouncilBackendHealth(
      status: safeStr(j['status'], 'degraded'),
      providers: providers,
      version: safeStr(j['version']),
    );
  }
}

/// One message of `GET /council/sessions/{id}`.
class CouncilBackendMessage {
  final String id;
  final String agentId;
  final String agentName;
  final String role;
  final String content;
  final int round;
  final String type;
  final DateTime createdAt;
  final int tokensUsed;

  const CouncilBackendMessage({
    required this.id,
    required this.agentId,
    required this.agentName,
    required this.role,
    required this.content,
    required this.round,
    required this.type,
    required this.createdAt,
    required this.tokensUsed,
  });

  factory CouncilBackendMessage.fromJson(Map<String, dynamic> j) {
    final id = safeStr(j['id']);
    if (id.isEmpty) throw ArgumentError('backend message without id');
    return CouncilBackendMessage(
      id: id,
      agentId: safeStr(j['agentId'], 'system'),
      agentName: safeStr(j['agentName']),
      role: safeStr(j['role']),
      content: safeStr(j['content']),
      round: safeInt(j['round'], 1),
      type: safeStr(j['type'], 'agent'),
      createdAt: safeDate(j['createdAt']),
      tokensUsed: safeInt(j['tokensUsed']),
    );
  }
}

/// One vote of `GET /council/sessions/{id}`.
class CouncilBackendVote {
  final String agentId;
  final String agentName;
  final String choice;
  final String? reason;

  const CouncilBackendVote({
    required this.agentId,
    required this.agentName,
    required this.choice,
    this.reason,
  });

  factory CouncilBackendVote.fromJson(Map<String, dynamic> j) {
    return CouncilBackendVote(
      agentId: safeStr(j['agentId']),
      agentName: safeStr(j['agentName']),
      choice: safeStr(j['choice']),
      reason: safeStrOrNull(j['reason']),
    );
  }
}

/// The manager summary of `GET /council/sessions/{id}`.
class CouncilBackendSummary {
  final String requestSummary;
  final String research;
  final String bestSolution;
  final String reasons;
  final String dissent;
  final String risks;
  final String confidence;
  final String nextSteps;

  const CouncilBackendSummary({
    required this.requestSummary,
    required this.research,
    required this.bestSolution,
    required this.reasons,
    required this.dissent,
    required this.risks,
    required this.confidence,
    required this.nextSteps,
  });

  factory CouncilBackendSummary.fromJson(Map<String, dynamic> j) {
    return CouncilBackendSummary(
      requestSummary: safeStr(j['requestSummary']),
      research: safeStr(j['research']),
      bestSolution: safeStr(j['bestSolution']),
      reasons: safeStr(j['reasons']),
      dissent: safeStr(j['dissent']),
      risks: safeStr(j['risks']),
      confidence: safeStr(j['confidence']),
      nextSteps: safeStr(j['nextSteps']),
    );
  }

  /// Renders the structured summary as one Persian text for the
  /// local session's `managerSummary` field. Empty sections are
  /// skipped so the text never shows blank headings.
  String toDisplayText() {
    final sections = <String, String>{
      'خلاصه درخواست': requestSummary,
      'پژوهش': research,
      'بهترین راه‌حل': bestSolution,
      'دلایل': reasons,
      'اختلاف‌نظرها': dissent,
      'ریسک‌ها': risks,
      'اطمینان': confidence,
      'گام‌های بعد': nextSteps,
    };
    final buf = StringBuffer();
    for (final e in sections.entries) {
      if (e.value.trim().isEmpty) continue;
      if (buf.isNotEmpty) buf.writeln();
      buf.writeln('${e.key}:');
      buf.writeln(e.value.trim());
    }
    return buf.toString().trim();
  }
}

/// Token usage of `GET /council/sessions/{id}`.
class CouncilBackendTokenUsage {
  final int total;
  final int budget;

  const CouncilBackendTokenUsage({required this.total, required this.budget});

  factory CouncilBackendTokenUsage.fromJson(Map<String, dynamic> j) {
    return CouncilBackendTokenUsage(
      total: safeInt(j['total']),
      budget: safeInt(j['budget']),
    );
  }
}

/// Full state of `GET /council/sessions/{id}` (and each entry of
/// the list endpoint). Lenient decode: one corrupt message or
/// vote is skipped, never the whole session.
class CouncilBackendSession {
  final String sessionId;
  final String title;
  final String status;
  final int currentRound;
  final List<CouncilBackendMessage> messages;
  final List<CouncilBackendVote> votes;
  final CouncilBackendSummary? summary;
  final CouncilBackendTokenUsage tokenUsage;
  final bool isArchived;

  const CouncilBackendSession({
    required this.sessionId,
    required this.title,
    required this.status,
    required this.currentRound,
    required this.messages,
    required this.votes,
    required this.summary,
    required this.tokenUsage,
    required this.isArchived,
  });

  factory CouncilBackendSession.fromJson(Map<String, dynamic> j) {
    final sessionId = safeStr(j['sessionId']);
    if (sessionId.isEmpty) {
      throw ArgumentError('backend session without sessionId');
    }
    final messages = <CouncilBackendMessage>[];
    final rawMessages = j['messages'];
    if (rawMessages is List) {
      for (final e in rawMessages) {
        try {
          if (e is Map) {
            messages.add(CouncilBackendMessage.fromJson(
                Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt message is skipped, not fatal.
        }
      }
    }
    final votes = <CouncilBackendVote>[];
    final rawVotes = j['votes'];
    if (rawVotes is List) {
      for (final e in rawVotes) {
        try {
          if (e is Map) {
            votes.add(CouncilBackendVote.fromJson(
                Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // One corrupt vote is skipped, not fatal.
        }
      }
    }
    CouncilBackendSummary? summary;
    final rawSummary = j['summary'];
    if (rawSummary is Map) {
      try {
        summary = CouncilBackendSummary.fromJson(
            Map<String, dynamic>.from(rawSummary));
      } catch (_) {
        summary = null;
      }
    }
    CouncilBackendTokenUsage tokenUsage =
        const CouncilBackendTokenUsage(total: 0, budget: 0);
    final rawUsage = j['tokenUsage'];
    if (rawUsage is Map) {
      try {
        tokenUsage = CouncilBackendTokenUsage.fromJson(
            Map<String, dynamic>.from(rawUsage));
      } catch (_) {
        // Keep the zero default.
      }
    }
    return CouncilBackendSession(
      sessionId: sessionId,
      title: safeStr(j['title']),
      status: safeStr(j['status'], 'running'),
      currentRound: safeInt(j['currentRound']),
      messages: messages,
      votes: votes,
      summary: summary,
      tokenUsage: tokenUsage,
      isArchived: safeBool(j['isArchived']),
    );
  }
}

/// Result of `POST /council/sessions`.
class CouncilBackendCreatedSession {
  final String sessionId;
  final String status;

  const CouncilBackendCreatedSession({
    required this.sessionId,
    required this.status,
  });

  factory CouncilBackendCreatedSession.fromJson(Map<String, dynamic> j) {
    final sessionId = safeStr(j['sessionId']);
    if (sessionId.isEmpty) {
      throw ArgumentError('backend create without sessionId');
    }
    return CouncilBackendCreatedSession(
      sessionId: sessionId,
      status: safeStr(j['status'], 'running'),
    );
  }
}

/// One pending council code of `GET /council/codes/pending` — a
/// CB- code the Telegram bot registered for this device right
/// after issuing it, so the app can activate it without the user
/// typing it (auto-activation, Item 1a). The app still validates
/// it locally (checksum + device binding + expiry) before
/// activating, exactly like a manually typed code.
class CouncilPendingCode {
  final String code;
  final String plan;
  final DateTime? expiresAt;

  const CouncilPendingCode({
    required this.code,
    required this.plan,
    this.expiresAt,
  });

  factory CouncilPendingCode.fromJson(Map<String, dynamic> j) {
    // Deliberately NOT safeDate(): its fallback is DateTime.now(),
    // which would fake an expiry. An unparseable expiry is null
    // and the local validator then rejects the code.
    final rawExpiry = j['expiresAt'];
    return CouncilPendingCode(
      code: safeStr(j['code']),
      plan: safeStr(j['plan']),
      expiresAt:
          rawExpiry is String ? DateTime.tryParse(rawExpiry) : null,
    );
  }
}

/// HTTP client for the hosted شورای مشاوره هوش مصنوعی backend. The app
/// never talks to a provider API directly for council work; all
/// orchestration runs server-side and this client only creates
/// sessions, polls their state and sends/cancels/archives them.
///
/// Errors are always [BackendUnavailable] (unreachable) or
/// [BackendException] (answered but failed/unreadable), both
/// carrying a Persian message — never a raw exception, never a
/// crash on malformed JSON.
class CouncilBackendClient {
  /// Base URL of the hosted backend, without a trailing slash
  /// (e.g. `https://council.example.com`). No API key lives here.
  final String baseUrl;

  final http.Client _client;

  /// Per-request timeout. Defaults to 15 seconds.
  final Duration timeout;

  CouncilBackendClient({
    required String baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  })  : baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        _client = client ?? http.Client();

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('$baseUrl$path');
    if (query == null || query.isEmpty) return uri;
    return uri.replace(queryParameters: query);
  }

  /// Runs one request and decodes its JSON body. Throws
  /// [BackendUnavailable] when nothing answers and
  /// [BackendException] when the answer is an error or unreadable.
  Future<dynamic> _request(
      Future<http.Response> Function() call) async {
    http.Response res;
    try {
      res = await call().timeout(timeout);
    } on TimeoutException {
      throw const BackendUnavailable(
          'بک‌اند پاسخ نداد — اتصال را بررسی کنید و دوباره تلاش کنید.');
    } on SocketException {
      throw const BackendUnavailable(
          'بک‌اند در دسترس نیست — اتصال را بررسی کنید.');
    } on http.ClientException {
      throw const BackendUnavailable(
          'بک‌اند در دسترس نیست — اتصال را بررسی کنید.');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      if (res.statusCode == 404) {
        throw const BackendException('جلسه پیدا نشد.');
      }
      if (res.statusCode >= 500) {
        throw const BackendUnavailable(
            'بک‌اند خطا داد — بعداً تلاش کنید.');
      }
      throw BackendException('خطای بک‌اند (${res.statusCode}).');
    }
    if (res.body.isEmpty) return null;
    try {
      return jsonDecode(res.body);
    } on FormatException {
      throw const BackendException('پاسخ بک‌اند خوانا نبود.');
    }
  }

  Map<String, dynamic> _asMap(dynamic decoded) {
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw const BackendException('پاسخ بک‌اند خوانا نبود.');
  }

  /// Sends one request and returns the raw response. Only transport
  /// failures raise here ([BackendUnavailable]); HTTP statuses are
  /// the caller's to interpret — the pending-code calls need to
  /// tell 404 ("no pending code") apart from a real error.
  Future<http.Response> _send(
      Future<http.Response> Function() call) async {
    try {
      return await call().timeout(timeout);
    } on TimeoutException {
      throw const BackendUnavailable(
          'بک‌اند پاسخ نداد — اتصال را بررسی کنید و دوباره تلاش کنید.');
    } on SocketException {
      throw const BackendUnavailable(
          'بک‌اند در دسترس نیست — اتصال را بررسی کنید.');
    } on http.ClientException {
      throw const BackendUnavailable(
          'بک‌اند در دسترس نیست — اتصال را بررسی کنید.');
    }
  }

  /// `GET {baseUrl}/council/codes/pending?deviceId=…` — the
  /// auto-activation pickup (Item 1a). Returns null when this
  /// device has no pending code (HTTP 404): that is the normal
  /// "nothing to auto-activate" case, not an error. Any other
  /// failure raises [BackendUnavailable]/[BackendException] and
  /// the caller must fail silently (manual entry stays available).
  Future<CouncilPendingCode?> getPendingCode(String deviceId) async {
    final res = await _send(() => _client.get(
          _uri('/council/codes/pending', {'deviceId': deviceId}),
        ));
    if (res.statusCode == 404) return null;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      if (res.statusCode >= 500) {
        throw const BackendUnavailable(
            'بک‌اند خطا داد — بعداً تلاش کنید.');
      }
      throw BackendException('خطای بک‌اند (${res.statusCode}).');
    }
    if (res.body.isEmpty) return null;
    try {
      return CouncilPendingCode.fromJson(
          _asMap(jsonDecode(res.body)));
    } on FormatException {
      throw const BackendException('پاسخ بک‌اند خوانا نبود.');
    }
  }

  /// `POST {baseUrl}/council/codes/consume` — tells the backend a
  /// pending code was activated locally, so it can never be
  /// claimed again. Returns false on HTTP 404 (already consumed /
  /// expired / never registered — the local activation already
  /// stands, so this is not an error for the caller). Best-effort:
  /// callers must ignore transport failures here.
  Future<bool> consumePendingCode({
    required String deviceId,
    required String code,
  }) async {
    final res = await _send(() => _client.post(
          _uri('/council/codes/consume'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'deviceId': deviceId, 'code': code}),
        ));
    if (res.statusCode == 404) return false;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      if (res.statusCode >= 500) {
        throw const BackendUnavailable(
            'بک‌اند خطا داد — بعداً تلاش کنید.');
      }
      throw BackendException('خطای بک‌اند (${res.statusCode}).');
    }
    return true;
  }

  /// `GET {baseUrl}/council/health`
  Future<CouncilBackendHealth> getHealth() async {
    final decoded = await _request(
        () => _client.get(_uri('/council/health')));
    return CouncilBackendHealth.fromJson(_asMap(decoded));
  }

  /// `POST {baseUrl}/council/sessions`
  ///
  /// [agents] is the full per-agent spec list (`id`, `name`, `role`,
  /// `systemPrompt`) built from the stored [CouncilAgent]s: the
  /// backend uses each agent's `systemPrompt` live instead of its
  /// own built-in role prompt, so a prompt the user edited in the
  /// app actually takes effect. [agentIds] is still sent alongside,
  /// so a backend that predates the `agents` field keeps working
  /// from the ids (it resolves `council-agent-<role>` to the role).
  Future<CouncilBackendCreatedSession> createSession({
    required String title,
    required String message,
    List<String>? agentIds,
    List<Map<String, dynamic>>? agents,
    int maxRounds = 5,
    int tokenBudget = 60000,
    bool enableOllama = false,
  }) async {
    final body = <String, dynamic>{
      'title': title,
      'message': message,
      'settings': {
        'maxRounds': maxRounds,
        'tokenBudget': tokenBudget,
        'enableOllama': enableOllama,
      },
    };
    if (agentIds != null && agentIds.isNotEmpty) {
      body['agentIds'] = agentIds;
    }
    if (agents != null && agents.isNotEmpty) {
      body['agents'] = agents;
    }
    final decoded = await _request(() => _client.post(
          _uri('/council/sessions'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        ));
    return CouncilBackendCreatedSession.fromJson(_asMap(decoded));
  }

  /// `GET {baseUrl}/council/sessions/{id}` — the polling call.
  Future<CouncilBackendSession> getSession(String id) async {
    final decoded = await _request(
        () => _client.get(_uri('/council/sessions/$id')));
    return CouncilBackendSession.fromJson(_asMap(decoded));
  }

  /// `GET {baseUrl}/council/sessions?archived=bool`. The backend
  /// may return a bare list or `{"sessions": [...]}`; both parse.
  Future<List<CouncilBackendSession>> listSessions(
      {bool? archived}) async {
    final query = archived == null
        ? null
        : <String, String>{'archived': archived.toString()};
    final decoded = await _request(
        () => _client.get(_uri('/council/sessions', query)));
    final List raw;
    if (decoded is List) {
      raw = decoded;
    } else if (decoded is Map && decoded['sessions'] is List) {
      raw = decoded['sessions'] as List;
    } else {
      throw const BackendException('پاسخ بک‌اند خوانا نبود.');
    }
    final out = <CouncilBackendSession>[];
    for (final e in raw) {
      try {
        if (e is Map) {
          out.add(CouncilBackendSession.fromJson(
              Map<String, dynamic>.from(e)));
        }
      } catch (_) {
        // One corrupt session is skipped, not fatal.
      }
    }
    return out;
  }

  /// `POST {baseUrl}/council/sessions/{id}/messages`
  /// [idempotencyKey] is sent as the `Idempotency-Key` header when
  /// given: re-sending the same key stores the message once.
  Future<void> sendMessage(
    String id,
    String content, {
    String? idempotencyKey,
    String? imageDataUrl,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey,
    };
    await _request(() => _client.post(
          _uri('/council/sessions/$id/messages'),
          headers: headers,
          body: jsonEncode({
            'content': content,
            if (imageDataUrl != null) 'imageDataUrl': imageDataUrl,
          }),
        ));
  }

  /// `POST {baseUrl}/council/sessions/{id}/cancel`
  Future<String> cancelSession(String id) async {
    final decoded = await _request(
        () => _client.post(_uri('/council/sessions/$id/cancel')));
    if (decoded == null) return 'cancelled';
    return safeStr(_asMap(decoded)['status'], 'cancelled');
  }

  /// `POST {baseUrl}/council/sessions/{id}/resume` — only for
  /// `interrupted` sessions (the server restarted mid-run); the
  /// backend answers 400 for anything else.
  Future<String> resumeSession(String id) async {
    final decoded = await _request(
        () => _client.post(_uri('/council/sessions/$id/resume')));
    if (decoded == null) return 'running';
    return safeStr(_asMap(decoded)['status'], 'running');
  }

  /// `POST {baseUrl}/council/sessions/{id}/archive`
  Future<void> archiveSession(String id) async {
    await _request(
        () => _client.post(_uri('/council/sessions/$id/archive')));
  }

  /// `POST {baseUrl}/council/sessions/{id}/restore`
  Future<void> restoreSession(String id) async {
    await _request(
        () => _client.post(_uri('/council/sessions/$id/restore')));
  }
}
