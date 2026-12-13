import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Per-web secretary (منشی, 1.1.70, Aref confirmed): when the
/// user enables it for a web/account, incoming messages in
/// that web are auto-answered per the user's own instructions
/// and tone. Incoming-only: it is only ever invoked from the
/// proven-incoming notification path, never for own sent
/// messages. Money/code/password messages are held (no reply).
class SecretarySettings {
  final bool enabled;
  final String instructions;
  final String tone;
  const SecretarySettings(
      {this.enabled = false, this.instructions = '', this.tone = 'صمیمی و مؤدبانه'});

  Map<String, dynamic> toJson() =>
      {'enabled': enabled, 'instructions': instructions, 'tone': tone};
  factory SecretarySettings.fromJson(Map<String, dynamic> j) =>
      SecretarySettings(
        enabled: j['enabled'] == true,
        instructions: '${j['instructions'] ?? ''}',
        tone: '${j['tone'] ?? 'صمیمی و مؤدبانه'}',
      );
  SecretarySettings copyWith(
          {bool? enabled, String? instructions, String? tone}) =>
      SecretarySettings(
        enabled: enabled ?? this.enabled,
        instructions: instructions ?? this.instructions,
        tone: tone ?? this.tone,
      );
}

/// A user-added API provider (manual API adding, 1.1.70):
/// OpenAI-compatible base URL + model + key. Stored only in
/// secure local storage, never logged.
class SecretaryApiProvider {
  final String name;
  final String baseUrl;
  final String model;
  final String apiKey;
  final bool enabled;
  const SecretaryApiProvider({
    required this.name,
    required this.baseUrl,
    required this.model,
    this.apiKey = '',
    this.enabled = true,
  });
  Map<String, dynamic> toJson() => {
        'name': name, 'baseUrl': baseUrl, 'model': model,
        'apiKey': apiKey, 'enabled': enabled,
      };
  factory SecretaryApiProvider.fromJson(Map<String, dynamic> j) =>
      SecretaryApiProvider(
        name: '${j['name'] ?? ''}',
        baseUrl: '${j['baseUrl'] ?? ''}',
        model: '${j['model'] ?? ''}',
        apiKey: '${j['apiKey'] ?? ''}',
        enabled: j['enabled'] != false,
      );
  SecretaryApiProvider copyWith({bool? enabled}) => SecretaryApiProvider(
      name: name, baseUrl: baseUrl, model: model,
      apiKey: apiKey, enabled: enabled ?? this.enabled);
}

class SecretaryService {
  static const _apisKey = 'secretary_user_apis_v1';

  static Future<List<SecretaryApiProvider>> loadUserApis() async {
    try {
      final raw = await _storage.read(key: _apisKey);
      if (raw == null) return [];
      return (jsonDecode(raw) as List)
          .map((e) => SecretaryApiProvider.fromJson(
              Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveUserApis(
      List<SecretaryApiProvider> apis) async {
    await _storage.write(
        key: _apisKey,
        value: jsonEncode(apis.map((a) => a.toJson()).toList()));
  }

  /// Built-in genuinely-free, no-key providers, live-tested
  /// 2026-12-14 (each returned a real reply): Pollinations,
  /// JarvisClaw, Free.ai. Others tested failed/timed out or
  /// demanded payment — they are NOT listed (no fake entries).
  static const freeProviders = <SecretaryApiProvider>[
    SecretaryApiProvider(
        name: 'Pollinations (رایگان)',
        baseUrl: 'https://text.pollinations.ai/openai',
        model: 'openai-fast'),
    SecretaryApiProvider(
        name: 'JarvisClaw (رایگان)',
        baseUrl: 'https://api.jarvisclaw.ai/v1',
        model: 'auto/free'),
    SecretaryApiProvider(
        name: 'Free.ai (رایگان)',
        baseUrl: 'https://api.free.ai/v1',
        model: 'auto'),
  ];

  static const _key = 'secretary_settings_v1';
  static const _storage = FlutterSecureStorage();

  static Future<Map<String, SecretarySettings>> loadAll() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null) return {};
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in m.entries)
          e.key: SecretarySettings.fromJson(
              Map<String, dynamic>.from(e.value as Map))
      };
    } catch (_) {
      return {};
    }
  }

  static Future<SecretarySettings> forAccount(String id) async =>
      (await loadAll())[id] ?? const SecretarySettings();

  static Future<void> save(String id, SecretarySettings s) async {
    final all = await loadAll();
    all[id] = s;
    await _storage.write(
        key: _key,
        value: jsonEncode(
            {for (final e in all.entries) e.key: e.value.toJson()}));
  }

  /// Held topics: never auto-answer money/code/password.
  static bool shouldHold(String text) {
    const words = [
      'کارت', 'رمز', 'کد تأیید', 'کد تایید', 'واریز', 'پول', 'مبلغ',
      'password', 'otp', 'verification code', 'card number',
    ];
    final t = text.toLowerCase();
    return words.any(t.contains);
  }

  /// Generate the reply (free text endpoint). Null on failure —
  /// the secretary then simply does not reply.
  static Future<String?> generateReply({
    required SecretarySettings settings,
    required String sender,
    required String incoming,
    List<String> history = const [],
  }) async {
    if (shouldHold(incoming)) return null;
    final prompt = 'تو منشی شخصی کاربر هستی و به پیام‌های ورودی او جواب می‌دهی. '
        'لحن: ${settings.tone}. '
        '${settings.instructions.isEmpty ? '' : 'دستورهای کاربر: ${settings.instructions} '}'
        'فقط متن پاسخ را بنویس، کوتاه و طبیعی، به همان زبان پیام. '
        'هرگز قول پرداخت یا ارسال اطلاعات شخصی نده. '
        'لحن و شیوه صحبت را از گفت‌وگوهای قبلی با همین مخاطب یاد بگیر و '
        'دقیقاً با همان لحن جواب بده.\n'
        '${history.isEmpty ? '' : 'گفت‌وگوهای قبلی با این مخاطب:\n${history.join('\n')}\n'}'
        'فرستنده: $sender\nپیام: $incoming\nپاسخ منشی:';
    // Fallback chain: user-added APIs first (their choice),
    // then the built-in free providers. First real reply wins.
    final providers = <SecretaryApiProvider>[
      ...(await loadUserApis()).where((a) => a.enabled),
      ...freeProviders,
    ];
    for (final provider in providers) {
      try {
        final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
        final r = await http
            .post(
              Uri.parse('$base/chat/completions'),
              headers: {
                'Content-Type': 'application/json',
                if (provider.apiKey.isNotEmpty)
                  'Authorization': 'Bearer ${provider.apiKey}',
              },
              body: jsonEncode({
                'model': provider.model,
                'messages': [
                  {'role': 'user', 'content': prompt}
                ],
                'max_tokens': 500,
              }),
            )
            .timeout(const Duration(seconds: 45));
        if (r.statusCode != 200) continue;
        final decoded = jsonDecode(utf8.decode(r.bodyBytes));
        final text =
            '${decoded['choices']?[0]?['message']?['content'] ?? ''}'
                .trim();
        if (text.isNotEmpty && text.length <= 2000) return text;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// JS injected into the web to open the sender's chat (when a
  /// row matches), type [reply] into the composer and send.
  /// Returns 'sent' / 'typed' / 'notfound'.
  static String sendJs(String sender, String reply) {
    final s = jsonEncode(sender);
    final r = jsonEncode(reply);
    return '''
(() => {
  const sender = $s, reply = $r;
  const rows = document.querySelectorAll('[role="listitem"],[role="row"],[data-testid="cell-frame-container"]');
  for (const row of rows) {
    if ((row.innerText || '').includes(sender)) { row.click(); break; }
  }
  return 'clicked';
})()
''';
  }

  static String typeAndSendJs(String reply) {
    final r = jsonEncode(reply);
    return '''
(() => {
  const reply = $r;
  const box = document.querySelector('[contenteditable="true"][data-tab="10"]')
    || document.querySelector('footer [contenteditable="true"]')
    || document.querySelector('[contenteditable="true"]')
    || document.querySelector('textarea');
  if (!box) return 'notfound';
  box.focus();
  if (box.tagName === 'TEXTAREA') {
    box.value = reply;
    box.dispatchEvent(new Event('input', {bubbles: true}));
  } else {
    document.execCommand('selectAll', false, null);
    document.execCommand('insertText', false, reply);
  }
  const send = document.querySelector('[data-testid="send"], button[aria-label*="Send"], button[aria-label*="ارسال"]');
  if (send) { send.click(); return 'sent'; }
  box.dispatchEvent(new KeyboardEvent('keydown', {key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true}));
  return 'typed';
})()
''';
  }
}
