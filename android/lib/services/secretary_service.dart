import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'unread_detector.dart';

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
            .timeout(const Duration(seconds: 20));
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

  /// Secretary trigger decision (1.1.72): reply ONLY to a
  /// proven incoming message (clean notification from the
  /// direction-fixed probe: badge rise / proven incoming
  /// bubble, sender != own account, body != own-sent text).
  /// Own outgoing never triggers (clean is null for own),
  /// held topics never trigger, unsupported webs and a
  /// disabled secretary never trigger. Returns the reason
  /// for diagnostics; trigger == (reason == 'incoming').
  static String triggerReason({
    required String slug,
    required bool enabled,
    required CleanNotification? clean,
  }) {
    if (!isSupported(slug)) return 'unsupported-web';
    if (!enabled) return 'secretary-off';
    if (clean == null) return 'not-proven-incoming';
    if (shouldHold(clean.body)) return 'held-sensitive';
    return 'incoming';
  }

  /// 1.1.74: one secretary reply per incoming message —
  /// foreground + background views (or re-probes) must not
  /// double-reply. Claim key = account|sender|body, 10 min.
  static final Map<String, DateTime> _claimed = {};
  static bool claimIncoming(
      String accountId, String sender, String body) {
    final now = DateTime.now();
    _claimed.removeWhere(
        (_, at) => now.difference(at) > const Duration(minutes: 10));
    final key = '$accountId|$sender|$body';
    if (_claimed.containsKey(key)) return false;
    _claimed[key] = now;
    return true;
  }

  static bool shouldTrigger({
    required String slug,
    required bool enabled,
    required CleanNotification? clean,
  }) =>
      triggerReason(slug: slug, enabled: enabled, clean: clean) ==
      'incoming';

  /// Webs where secretary DOM send is implemented (1.1.71).
  /// Gmail excluded honestly: email reply flow is different
  /// and generic typing could send a wrong draft.
  static const supportedSlugs = {
    'whatsapp', 'telegram', 'rubika', 'instagram'
  };
  static bool isSupported(String slug) => supportedSlugs.contains(slug);

  static String _rowSelector(String slug) => switch (slug) {
        'telegram' => '.chatlist-chat, [role="listitem"], [role="row"]',
        'instagram' => 'a[href^="/direct/t/"], [role="listitem"]',
        'rubika' =>
          '[class*="chat" i], [class*="dialog" i], [role="listitem"], [role="row"], a[href*="chat" i]',
        _ =>
          '[role="listitem"],[role="row"],[data-testid="cell-frame-container"]',
      };

  static String _composerSelector(String slug) => switch (slug) {
        'telegram' =>
          '.input-message-input[contenteditable="true"], [contenteditable="true"].input-field-input',
        'instagram' =>
          'div[contenteditable="true"][aria-label*="Message" i], textarea[placeholder*="Message" i], div[contenteditable="true"][role="textbox"]',
        'rubika' =>
          '[contenteditable="true"][role="textbox"], textarea, [contenteditable="true"]',
        _ =>
          '[contenteditable="true"][data-tab="10"], footer [contenteditable="true"]',
      };

  static String _sendSelector(String slug) => switch (slug) {
        'telegram' => '.btn-send, button.btn-send, [aria-label*="Send" i]',
        'instagram' =>
          'div[role="button"][aria-label*="Send" i], button[aria-label*="Send" i]',
        'rubika' =>
          'button[aria-label*="ارسال" i], [class*="send" i][role="button"], button[class*="send" i]',
        _ =>
          '[data-testid="send"], button[aria-label*="Send" i], button[aria-label*="ارسال" i]',
      };

  /// Open sender chat: exact name match first.
  static String sendJs(String sender, String reply, {String slug = ''}) {
    final s = jsonEncode(sender);
    final rows = jsonEncode(_rowSelector(slug));
    return '''
(() => {
  const sender = $s;
  const norm = v => (v || '').replace(/[ي]/g,'ی').replace(/[ك]/g,'ک')
    .replace(/[^\p{L}\p{N}]+/gu,' ').trim().toLowerCase();
  const ns = norm(sender);
  const rows = document.querySelectorAll($rows);
  const fuzzy = [];
  for (const row of rows) {
    const titled = row.querySelector('span[title]');
    const first = ((row.innerText || '').split('\\n')[0] || '').trim();
    const name = titled ? (titled.getAttribute('title') || '').trim() : first;
    const nn = norm(name);
    if (nn === ns) {
      row.dispatchEvent(new MouseEvent('mousedown', {bubbles: true}));
      row.dispatchEvent(new MouseEvent('mouseup', {bubbles: true}));
      row.click();
      return 'clicked';
    }
    // 1.1.75: notification title vs chat name can differ
    // («نگهبان ربات» vs «نگهبان VPN5G») — unique token-overlap
    // match only; ambiguous = never open a wrong chat.
    const toks = ns.split(' ').filter(t => t.length > 2);
    if (toks.length && toks.some(t => nn.split(' ').includes(t))) {
      fuzzy.push(row);
    }
  }
  if (fuzzy.length === 1) {
    fuzzy[0].dispatchEvent(new MouseEvent('mousedown', {bubbles: true}));
    fuzzy[0].click();
    return 'clicked';
  }
  return 'notfound';
})()
''';
  }

  static String verifyHeaderJs(String sender) {
    final s = jsonEncode(sender);
    return '''
(() => {
  const sender = $s;
  const hdr = document.querySelector('#main header span[title], #main header span[dir="auto"], .chat-info .peer-title, .topbar .peer-title, header [class*="title" i]');
  const t = hdr ? ((hdr.getAttribute && hdr.getAttribute('title')) || hdr.innerText || '').trim() : '';
  if (!t) return 'unknown';
  const norm = v => (v || '').replace(/[ي]/g,'ی').replace(/[ك]/g,'ک')
    .replace(/[^\p{L}\p{N}]+/gu,' ').trim().toLowerCase();
  const nt = norm(t), ns = norm(sender);
  if (nt.includes(ns) || ns.includes(nt)) return 'ok';
  const toks = ns.split(' ').filter(x => x.length > 2);
  if (toks.some(x => nt.split(' ').includes(x))) return 'ok';
  return 'mismatch:' + t;
})()
''';
  }

  static String typeAndSendJs(String reply, {String slug = ''}) {
    final r = jsonEncode(reply);
    final boxSel = jsonEncode(_composerSelector(slug));
    final sendSel = jsonEncode(_sendSelector(slug));
    return '''
(() => {
  const reply = $r;
  const box = document.querySelector($boxSel);
  if (!box) return 'notfound';
  box.click();
  box.focus();
  const existing = (box.innerText || box.value || '').trim();
  if (box.tagName === 'TEXTAREA' || box.tagName === 'INPUT') {
    const proto = box.tagName === 'TEXTAREA'
      ? window.HTMLTextAreaElement.prototype
      : window.HTMLInputElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
    setter.call(box, existing ? existing + ' ' + reply : reply);
    box.dispatchEvent(new InputEvent('input', {bubbles: true, inputType: 'insertText', data: reply}));
  } else {
    if (existing) {
      document.execCommand('selectAll', false, null);
      document.execCommand('collapseToEnd', false, null);
      document.execCommand('insertText', false, ' ' + reply);
    } else {
      document.execCommand('insertText', false, reply);
    }
    box.dispatchEvent(new InputEvent('input', {bubbles: true, inputType: 'insertText', data: reply}));
  }
  let send = document.querySelector($sendSel);
  if (!send) {
    const btns = document.querySelectorAll('button, [role="button"]');
    for (const b of btns) {
      const t = (b.innerText || '').trim();
      if (t === 'Send' || t === 'ارسال') { send = b; break; }
    }
  }
  if (send) { send.click(); return 'sent'; }
  for (const type of ['keydown','keypress','keyup']) {
    box.dispatchEvent(new KeyboardEvent(type,
      {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true}));
  }
  return 'typed';
})()
''';
  }

  static String verifySentJs(String reply, {String slug = ''}) {
    final r = jsonEncode(reply);
    final boxSel = jsonEncode(_composerSelector(slug));
    return '''
(() => {
  const reply = $r;
  const box = document.querySelector($boxSel);
  if (!box) return 'unknown';
  const cur = (box.innerText || box.value || '').trim();
  return cur.includes(reply.slice(0, 40)) ? 'still-there' : 'cleared';
})()
''';
  }

  static const _diagKey = 'secretary_diag_v1';
  static Future<void> logOutcome(String accountId, String outcome) async {
    try {
      final raw = await _storage.read(key: _diagKey);
      final m = raw == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(raw) as Map);
      m[accountId] = '${DateTime.now().toIso8601String()} $outcome';
      await _storage.write(key: _diagKey, value: jsonEncode(m));
    } catch (_) {}
  }

  /// Human Persian status for UI: «۱۵:۴۵ — پاسخ ارسال شد»,
  /// no ISO timestamps or debug parentheticals (1.1.75).
  static String humanOutcome(String raw) {
    var text = raw.trim();
    var time = '';
    final m = RegExp(r'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2})[^ ]*\s+')
        .firstMatch(text);
    if (m != null) {
      final dt = DateTime.tryParse(m.group(1)!);
      if (dt != null) {
        String fa(int v) => v.toString().padLeft(2, '0')
            .replaceAllMapped(RegExp(r'\d'),
                (x) => '۰۱۲۳۴۵۶۷۸۹'[int.parse(x.group(0)!)]);
        time = '${fa(dt.hour)}:${fa(dt.minute)} — ';
      }
      text = text.substring(m.end);
    }
    text = text
        .replaceAll(RegExp(r'\s*\([^)]*(clicked|mismatch|res=|verify)[^)]*\)'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.contains('ارسال:') || text.contains('sent')) {
      text = 'پاسخ منشی ارسال شد';
    } else if (text.contains('باز/تأیید نشد')) {
      text = 'چت مخاطب پیدا نشد، پاسخی ارسال نشد';
    } else if (text.contains('فعال نشد')) {
      text = 'پیام جدیدی برای پاسخ نبود';
    }
    return '$time$text';
  }

  static Future<Map<String, String>> outcomes() async {
    try {
      final raw = await _storage.read(key: _diagKey);
      if (raw == null) return {};
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return {for (final e in m.entries) e.key: '${e.value}'};
    } catch (_) {
      return {};
    }
  }
}
