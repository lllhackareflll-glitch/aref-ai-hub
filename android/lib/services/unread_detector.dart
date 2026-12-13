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

  /// Page URL + visibility at probe time (1.1.63 diagnostics:
  /// a frozen/hidden page or a redirect to a login URL must be
  /// visible in the in-app status instead of failing silently).
  final String href;
  final String visibility;

  /// Browser error/offline page (1.1.64): Chromium/WebView2
  /// error text («Checking the proxy and the firewall»,
  /// ERR_TIMED_OUT, "site can't be reached"...). Aref's PC
  /// 2026-12-13 15:02: a Rubika error page was notified as a
  /// new message. Error pages are probe failures, NEVER
  /// messages: no notification, no ThreadStore entry.
  final bool errorPage;

  const UnreadProbe({
    this.title = '',
    this.titleCount = 0,
    this.badgeCount = 0,
    this.unreadSignature = '',
    this.conflictScreen = false,
    this.loggedOut = false,
    this.href = '',
    this.visibility = '',
    this.errorPage = false,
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
      href: '${j['href'] ?? ''}',
      visibility: '${j['vis'] ?? ''}',
      errorPage: j['errorPage'] == true ||
          isBrowserErrorText(title) ||
          isBrowserErrorText('${j['sig'] ?? ''}'),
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
  if (cur.errorPage || cur.conflictScreen || cur.loggedOut) {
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

/// Catch-up decision for the FIRST probe after (re)open
/// (1.1.63). The old baseline rule swallowed any message that
/// arrived while TurkBot was closed, while the account was
/// logging in, or before the first successful probe — exactly
/// the "installed, opened, test message never captured"
/// failure. Now: notify once when the unread signature differs
/// from the last signature we already notified (persisted
/// across restarts). Same signature as last time = already
/// told the user, stay silent.
UnreadDecision evaluateCatchUp(String? persistedSig, UnreadProbe cur) {
  if (cur.errorPage || cur.conflictScreen || cur.loggedOut) {
    return UnreadDecision.none;
  }
  if (cur.count <= 0 || cur.unreadSignature.isEmpty) {
    return UnreadDecision.none;
  }
  if (persistedSig != null && persistedSig == cur.unreadSignature) {
    return UnreadDecision.none;
  }
  return UnreadDecision(true, cur.count, 'catch-up-unread');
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
    var conflict = /open in another window|در پنجره‌ای دیگر|در پنجره دیگری|use here/i.test(bodyText) &&
      /another window|پنجره/i.test(bodyText);
    // Logged-out detection must be broad (1.1.63): the old
    // selector ([data-testid="qrcode"]) silently missed the
    // current WhatsApp Web login page, so a never-logged-in /
    // expired session looked like "0 unread" forever. Match
    // the QR canvas, the landing/login copy (EN + FA), and
    // the phone-number link alternative.
    var loggedOut = !!document.querySelector(
      '[data-testid="qrcode"], [data-ref], canvas[aria-label*="Scan" i], canvas[aria-label*="QR" i]') ||
      /log in to whatsapp web|link with phone number|scan the qr code|ورود به واتساپ وب|کد QR را اسکن|با شماره تلفن وارد/i.test(bodyText);
    var errorPage = /^(chrome-error|about:neterror)/.test(location.href) ||
      /ERR_[A-Z_]+|checking the (connection|proxy)|proxy and the firewall|site can.t be reached|can.t reach this page|no internet|you.re offline|dns_probe|timed out|connection (was )?(reset|refused|closed)|err_internet_disconnected|err_name_not_resolved|err_connection/i.test(title + ' ' + bodyText.slice(0, 2000));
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
      conflict: conflict, loggedOut: loggedOut, errorPage: errorPage,
      href: location.href, vis: document.visibilityState || ''});
  } catch (e) {
    return JSON.stringify({title: document.title || '', badges: 0, sig: '', conflict: false, loggedOut: false, errorPage: false, href: location.href, vis: ''});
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


/// Browser error/offline page text guard (1.1.64), shared by
/// the unread probe and workspace capture: Chromium/WebView2
/// error copy must never be recorded or notified as a message.
bool isBrowserErrorText(String text) {
  if (text.isEmpty) return false;
  return RegExp(
    r'ERR_[A-Z_]{3,}|checking the (connection|proxy)|proxy and the firewall|'
    r"site can.t be reached|can.t reach this page|no internet|you.re offline|"
    r'dns_probe|err_internet_disconnected|err_name_not_resolved|'
    r'err_connection|connection (was )?(reset|refused|closed)|'
    r'this site can.t provide a secure connection|'
    r'اتصال به اینترنت برقرار نیست|صفحه در دسترس نیست',
    caseSensitive: false,
  ).hasMatch(text);
}
