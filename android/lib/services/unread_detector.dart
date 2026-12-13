import 'dart:convert';

/// Pure, testable new-message detection for background web
/// accounts (1.1.57 redesign).
///
/// Before this, detection was ONLY "the (N) count in
/// document.title increased", polled in a hidden WebView. That
/// missed real messages when: the chat was already open/read in
/// another view of the same session, WhatsApp replaced the page
/// with its "open in another window" screen (title has no
/// count), the account was preloaded in a logged-out shared
/// profile, or a second message arrived within the notification
/// dedup minute. The probe below reads title + DOM unread
/// badges + the unread rows' text signature, and [evaluate] is
/// a pure function so CI can drive the exact decision code with
/// injected probe sequences (no live WhatsApp login in CI).
class UnreadProbe {
  final String title;
  final int titleCount;
  final int badgeCount;

  /// Text of the chat rows that carry an unread badge
  /// (name + preview + time), joined. Changes when a new
  /// unread message lands even if the total count is unchanged
  /// (one chat read + another chat received).
  final String unreadSignature;

  /// WhatsApp "open in another window" conflict screen.
  final bool conflictScreen;

  /// Login/QR screen (session is not logged in).
  final bool loggedOut;

  const UnreadProbe({
    this.title = '',
    this.titleCount = 0,
    this.badgeCount = 0,
    this.unreadSignature = '',
    this.conflictScreen = false,
    this.loggedOut = false,
  });

  int get count => titleCount > badgeCount ? titleCount : badgeCount;

  factory UnreadProbe.fromJson(Map<String, dynamic> j) {
    final title = '${j['title'] ?? ''}';
    final m = RegExp(r'^\((\d+)\)').firstMatch(title.trim());
    return UnreadProbe(
      title: title,
      titleCount: m == null ? 0 : int.parse(m.group(1)!),
      badgeCount: (j['badges'] as num?)?.toInt() ?? 0,
      unreadSignature: '${j['sig'] ?? ''}',
      conflictScreen: j['conflict'] == true,
      loggedOut: j['loggedOut'] == true,
    );
  }

  /// Parse the raw value returned by runJavaScriptReturningResult
  /// (a JSON string, possibly itself quoted by the platform).
  static UnreadProbe? tryParseRaw(Object? raw) {
    try {
      var text = '$raw'.trim();
      if (text.startsWith('"')) text = jsonDecode(text) as String;
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        return UnreadProbe.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }
}

class UnreadDecision {
  final bool notify;
  final int delta;
  final String reason;
  const UnreadDecision(this.notify, this.delta, this.reason);
  static const none = UnreadDecision(false, 0, 'none');
}

/// Decide whether [cur] is a genuinely new incoming message
/// compared with [prev]. First probe (prev == null) is baseline
/// only — never notify for messages that were already unread
/// before TurkBot started watching.
UnreadDecision evaluateUnread(UnreadProbe? prev, UnreadProbe cur) {
  if (prev == null) return UnreadDecision.none;
  if (cur.conflictScreen || cur.loggedOut) {
    // Not a message; the caller handles session recovery.
    return UnreadDecision.none;
  }
  if (cur.count > prev.count) {
    return UnreadDecision(true, cur.count - prev.count, 'count-increase');
  }
  if (cur.count > 0 &&
      cur.unreadSignature.isNotEmpty &&
      prev.unreadSignature.isNotEmpty &&
      cur.unreadSignature != prev.unreadSignature) {
    return const UnreadDecision(true, 1, 'unread-signature-change');
  }
  return UnreadDecision.none;
}

/// JS probe run inside the account page. Returns a JSON string.
/// WhatsApp Web: unread badges are spans whose aria-label says
/// "N unread message(s)" (localized variants included); the
/// conflict screen says the account is open in another window
/// with a "Use here" button; the login screen shows a QR code.
/// Generic sites still get title-count detection.
const unreadProbeJs = r'''
(function(){
  try {
    var title = document.title || '';
    var bodyText = (document.body && document.body.innerText) || '';
    var conflict = /open in another window|در پنجره‌ای دیگر|در پنجره دیگری/i.test(bodyText);
    var loggedOut = !!document.querySelector('[data-testid="qrcode"], canvas[aria-label*="Scan" i]');
    var badges = 0; var sigParts = [];
    var els = document.querySelectorAll('span[aria-label]');
    for (var i = 0; i < els.length; i++) {
      var label = els[i].getAttribute('aria-label') || '';
      var m = label.match(/(\d+)\s*(unread|خوانده‌نشده|خوانده نشده)/i) ||
              label.match(/(unread|خوانده‌نشده)[^\d]*(\d+)/i);
      if (m) {
        var n = parseInt(m[1].match(/\d+/) ? m[1] : m[2], 10);
        if (!isNaN(n)) {
          badges += n;
          var row = els[i];
          for (var up = 0; up < 6 && row.parentElement; up++) row = row.parentElement;
          var t = (row.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 160);
          if (t && sigParts.indexOf(t) < 0) sigParts.push(t);
        }
      }
    }
    return JSON.stringify({title: title, badges: badges,
      sig: sigParts.slice(0, 5).join(' | '),
      conflict: conflict, loggedOut: loggedOut});
  } catch (e) {
    return JSON.stringify({title: document.title || '', badges: 0, sig: '', conflict: false, loggedOut: false});
  }
})()
''';

/// JS that clicks WhatsApp's "Use here" button on the conflict
/// screen, reclaiming the session for THIS view. Used by the
/// background view only while the foreground section is closed,
/// and by the foreground screen while it is open — never both.
const reclaimSessionJs = r'''
(function(){
  try {
    var btns = document.querySelectorAll('button, [role="button"]');
    for (var i = 0; i < btns.length; i++) {
      var t = (btns[i].innerText || '').trim();
      if (/^use here$/i.test(t) || t === 'اینجا استفاده کن') { btns[i].click(); return 'clicked'; }
    }
  } catch (e) {}
  return 'none';
})()
''';
