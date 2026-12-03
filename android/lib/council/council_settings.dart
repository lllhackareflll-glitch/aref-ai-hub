import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/safe_decode.dart';

/// Settings of the hosted شورای مشاوره هوش مصنوعی — stored in
/// [FlutterSecureStorage] under the same key the council home
/// screen has always used (`turkbot_council_settings`), so
/// existing settings survive the migration. Keys this class
/// does not own (today: `useMock`) are round-tripped untouched
/// in [extras] instead of being wiped on save.
///
/// - [backendBaseUrl]: base URL of the hosted backend. Defaults
///   to [defaultBackendUrl] (the live PythonAnywhere backend),
///   so a fresh install works with no manual entry — a user who
///   just bought a licence or a council code is never stuck on
///   an empty backend field. A stored non-empty URL always wins
///   over the default; an empty or missing stored value falls
///   back to the default (an empty string is "nothing stored",
///   not a deliberate backend choice). No API key is ever stored
///   here; keys stay in [CouncilKeyStore].
/// - [maxRounds]: discussion rounds per session (1–5), default 5.
/// - [tokenBudget]: token budget per session, default 60000.
/// - [directCloudMode]: reserved flag for a future direct-cloud
///   path (talk to a provider without the hosted backend).
///   Default false; the hosted backend is the only live path
///   today, so the flag currently changes no behaviour.
class CouncilSettings {
  /// Default base URL of the live hosted council backend
  /// (PythonAnywhere, free tier). Public URL — no key, secret
  /// or token lives here or anywhere in the app code.
  static const defaultBackendUrl =
      'https://nefrin2love.pythonanywhere.com';

  static const _settingsKey = 'turkbot_council_settings';
  static const _storage = FlutterSecureStorage();

  final String backendBaseUrl;
  final int maxRounds;
  final int tokenBudget;
  final bool directCloudMode;

  /// Settings keys owned by other code, preserved verbatim.
  final Map<String, dynamic> extras;

  const CouncilSettings({
    this.backendBaseUrl = defaultBackendUrl,
    this.maxRounds = 5,
    this.tokenBudget = 60000,
    this.directCloudMode = false,
    this.extras = const {},
  });

  /// True when a backend URL is set (non-empty after trimming).
  /// True on a fresh install: the default backend URL counts
  /// as configured, so health test and session creation work
  /// with no manual entry.
  bool get isBackendConfigured => backendBaseUrl.trim().isNotEmpty;

  /// Backend base URL without a trailing slash (the default
  /// URL when nothing was ever stored).
  String get normalizedBaseUrl =>
      backendBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  CouncilSettings copyWith({
    String? backendBaseUrl,
    int? maxRounds,
    int? tokenBudget,
    bool? directCloudMode,
    Map<String, dynamic>? extras,
  }) =>
      CouncilSettings(
        backendBaseUrl: backendBaseUrl ?? this.backendBaseUrl,
        maxRounds: maxRounds ?? this.maxRounds,
        tokenBudget: tokenBudget ?? this.tokenBudget,
        directCloudMode: directCloudMode ?? this.directCloudMode,
        extras: extras ?? this.extras,
      );

  /// Reads the stored settings. A missing, corrupt or
  /// wrong-typed blob yields defaults, never a throw. An empty
  /// or missing stored backend URL falls back to
  /// [defaultBackendUrl]; only a stored non-empty URL wins over
  /// the default, so a user who configured a different backend
  /// keeps it untouched.
  static Future<CouncilSettings> load() async {
    try {
      final raw = await _storage.read(key: _settingsKey);
      if (raw == null || raw.isEmpty) return const CouncilSettings();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const CouncilSettings();
      final map = Map<String, dynamic>.from(decoded);
      final extras = Map<String, dynamic>.from(map)
        ..remove('backendBaseUrl')
        ..remove('maxRounds')
        ..remove('tokenBudget')
        ..remove('directCloudMode');
      final maxRounds = safeInt(map['maxRounds'], 5).clamp(1, 5);
      final tokenBudget = safeInt(map['tokenBudget'], 60000);
      final storedUrl = safeStr(map['backendBaseUrl']).trim();
      return CouncilSettings(
        backendBaseUrl:
            storedUrl.isEmpty ? defaultBackendUrl : storedUrl,
        maxRounds: maxRounds,
        tokenBudget: tokenBudget <= 0 ? 60000 : tokenBudget,
        directCloudMode: safeBool(map['directCloudMode']),
        extras: extras,
      );
    } catch (_) {
      return const CouncilSettings();
    }
  }

  /// Persists the settings (merged with [extras] so keys owned
  /// by other code survive). Best-effort: a storage failure is
  /// swallowed, the in-memory values still drive the UI.
  Future<void> save() async {
    try {
      final map = <String, dynamic>{
        ...extras,
        'backendBaseUrl': backendBaseUrl,
        'maxRounds': maxRounds,
        'tokenBudget': tokenBudget,
        'directCloudMode': directCloudMode,
      };
      await _storage.write(key: _settingsKey, value: jsonEncode(map));
    } catch (_) {
      // Settings persistence is best-effort.
    }
  }
}
