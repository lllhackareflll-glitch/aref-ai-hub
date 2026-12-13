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

class SecretaryService {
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
    try {
      final r = await http
          .get(Uri.parse(
              'https://text.pollinations.ai/${Uri.encodeComponent(prompt)}'))
          .timeout(const Duration(seconds: 45));
      if (r.statusCode != 200) return null;
      final text = utf8.decode(r.bodyBytes).trim();
      if (text.isEmpty || text.length > 2000) return null;
      return text;
    } catch (_) {
      return null;
    }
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
