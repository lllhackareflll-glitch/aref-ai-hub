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
  final bool loggedIn;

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

  /// Last INCOMING message bubble in the currently open chat
  /// (1.1.65): "sender|time|text". ROOT CAUSE of the 16:51
  /// failure: when the chat is open in the foreground section
  /// — or in the on-screen background view, where
  /// visibilityState is 'visible' — WhatsApp marks the new
  /// message READ instantly: no title count, no unread badge,
  /// and WhatsApp itself fires no Notification for a visible
  /// open chat. Unread-based detection can never see it. The
  /// incoming-bubble signature changing is the only signal.
  final String lastIncoming;

  /// Name shown in the open chat's header. A lastIncoming
  /// change only counts as a new message when the SAME chat
  /// stayed open; switching chats changes both and must not
  /// notify.
  final String chatHeader;

  /// 1.1.69 HARD incoming proof: true ONLY when the probe
  /// classified the bubble incoming by data-id false_ /
  /// message-in / is-in / tail-in AND found no outgoing
  /// marker (data-id true_ / message-out / is-out /
  /// tail-out). Aref 23:47 live test: his OWN sent
  /// «منتظرم» notified — the old copyable-text fallback
  /// could not prove direction. Unproven bubble text must
  /// NEVER notify.
  final bool incomingProven;
  final String incomingSender;
  final String incomingText;

  /// First unread row's chat name + preview text (clean
  /// notification title/body). Preview is blanked by the
  /// probe when it is own-prefixed (You:/شما:).
  final String unreadName;
  final String unreadText;

  /// Last PROVEN outgoing bubble text in the open chat and
  /// the top chat-list row's preview when that preview is
  /// own-sent (1.1.72). Aref 04:45 live: notification body
  /// was his OWN «چیزی برام نیومده». Persian WhatsApp Web
  /// list preview for an own message has NO «شما:» prefix
  /// in 1:1 chats — only a check icon — so text alone
  /// cannot prove direction. Any candidate body equal to
  /// a known own-sent text is suppressed, never notified.
  final String lastOwnText;
  final String ownPreviewText;

  /// Real sender identity (1.1.72 spec: identify sender by
  /// REAL account ID, not message text alone). WhatsApp
  /// bubble data-id is false_<jid>_… for incoming and
  /// true_<jid>_… for own; <jid> is the chat's account id
  /// (…@c.us / …@g.us / …@lid). incomingId == ownId means
  /// the "incoming" bubble is in the self-chat / from the
  /// user's own account — never notify. unreadId is the
  /// unread row's chat id when the row exposes one.
  final String incomingId;
  final String ownId;
  final String unreadId;

  /// EVERY proven own-sent text visible to the probe
  /// (1.1.73): all own bubbles in the open chat + all
  /// own-preview chat-list rows. 1.1.72 only carried the
  /// LAST own bubble / top-row preview; in the background
  /// view (chat list only, no open chat) both were empty,
  /// so when the unread row's preview flipped to Aref's
  /// just-sent reply, nothing recognised it as own and it
  /// notified (05:32 video, twice). Any candidate body in
  /// this set is own, whatever path produced it.
  final List<String> ownTexts;

  /// 1.1.74: the LAST bubble in the open chat is own-sent
  /// (Aref already replied). 06:17 video: incoming 06:16
  /// in open chat, Aref replied 06:17, notification body
  /// was HIS text ~5s later and again on re-entry. When
  /// the last bubble is own, an unread-preview candidate
  /// for that chat is his reply, never a new message;
  /// the only legitimate body is the proven incoming
  /// bubble that preceded it.
  final bool lastBubbleOwn;

  const UnreadProbe({
    this.title = '',
    this.titleCount = 0,
    this.badgeCount = 0,
    this.unreadSignature = '',
    this.conflictScreen = false,
    this.loggedOut = false,
    this.loggedIn = false,
    this.href = '',
    this.visibility = '',
    this.errorPage = false,
    this.lastIncoming = '',
    this.chatHeader = '',
    this.incomingProven = false,
    this.incomingSender = '',
    this.incomingText = '',
    this.unreadName = '',
    this.unreadText = '',
    this.lastOwnText = '',
    this.ownPreviewText = '',
    this.incomingId = '',
    this.ownId = '',
    this.unreadId = '',
    this.ownTexts = const [],
    this.lastBubbleOwn = false,
  });

  /// Persisted catch-up signature: unread rows + last incoming
  /// bubble, so a message read instantly in an open chat while
  /// TurkBot was closed still notifies exactly once.
  String get combinedSignature => '$unreadSignature\u0001$lastIncoming';

  int get count => titleCount > badgeCount ? titleCount : badgeCount;

  factory UnreadProbe.fromJson(Map<String, dynamic> j) {
    final title = '${j['title'] ?? ''}';
    // WhatsApp/Telegram/Instagram: "(3) WhatsApp". Gmail:
    // "Inbox (3) - user@gmail.com". Match both, anchored to
    // start or to " (N) -" so random parentheses never count.
    final m = RegExp(r'^\((\d+)\)').firstMatch(title.trim()) ??
        RegExp(r'\((\d+)\)\s*-').firstMatch(title.trim());
    return UnreadProbe(
      title: title,
      titleCount: m == null ? 0 : int.parse(m.group(1)!),
      badgeCount: (j['badges'] as num?)?.toInt() ?? 0,
      unreadSignature: '${j['sig'] ?? ''}',
      conflictScreen: j['conflict'] == true,
      loggedOut: j['loggedOut'] == true,
      loggedIn: j['loggedIn'] == true,
      href: '${j['href'] ?? ''}',
      visibility: '${j['vis'] ?? ''}',
      errorPage: j['errorPage'] == true ||
          isBrowserErrorText(title) ||
          isBrowserErrorText('${j['sig'] ?? ''}'),
      lastIncoming: '${j['lastIn'] ?? ''}',
      chatHeader: '${j['header'] ?? ''}',
      incomingProven: j['inProven'] == true,
      incomingSender: '${j['inSender'] ?? ''}',
      incomingText: '${j['inText'] ?? ''}',
      unreadName: '${j['unreadName'] ?? ''}',
      unreadText: '${j['unreadText'] ?? ''}',
      lastOwnText: '${j['lastOwn'] ?? ''}',
      ownPreviewText: '${j['ownPreview'] ?? ''}',
      incomingId: '${j['inId'] ?? ''}',
      ownId: '${j['ownId'] ?? ''}',
      unreadId: '${j['unreadId'] ?? ''}',
      ownTexts: (j['ownTexts'] is List)
          ? (j['ownTexts'] as List).map((e) => '$e').toList()
          : const [],
      lastBubbleOwn: j['lastOwnBubble'] == true,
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
      signatureKey(cur.unreadSignature) !=
          signatureKey(prev.unreadSignature)) {
    return const UnreadDecision(true, 1, 'unread-signature-change');
  }
  // 1.1.75: new message in an already-unread row (badge
  // count unchanged) — preview text changed to a non-own
  // body. Preview alone never proves direction, so require
  // it differs from every own text and row identity same.
  if (cur.count > 0 &&
      cur.unreadText.trim().isNotEmpty &&
      cur.unreadText.trim() != prev.unreadText.trim() &&
      cur.unreadName.trim() == prev.unreadName.trim() &&
      cur.unreadName.trim().isNotEmpty) {
    final own = <String>{
      cur.lastOwnText.trim(),
      cur.ownPreviewText.trim(),
      ...cur.ownTexts.map((e) => e.trim()),
    }..remove('');
    if (!own.contains(cur.unreadText.trim())) {
      return const UnreadDecision(true, 1, 'unread-preview-change');
    }
  }
  // Open-chat instant-read (1.1.65, loosened 1.1.66 after the
  // 18:14 live failure): same chat stayed open and a NEW
  // incoming bubble appeared, even though unread stayed 0.
  // The 1.1.65 guards were too strict for real WhatsApp Web:
  // the header selector can miss (header='') and the previous
  // bubble can be empty (chat had no incoming yet / selector
  // warmed up late) — both silently swallowed the message.
  // Same-chat proof now accepts ANY of: matching non-empty
  // header, or matching sender in data-pre-plain-text meta.
  // A chat switch changes header AND sender, so it still
  // does not notify.
  if (cur.incomingProven &&
      cur.lastIncoming.isNotEmpty &&
      cur.lastIncoming != prev.lastIncoming) {
    final sameHeader = cur.chatHeader.isNotEmpty &&
        cur.chatHeader == prev.chatHeader;
    final curSender = _incomingSender(cur.lastIncoming);
    final prevSender = _incomingSender(prev.lastIncoming);
    final sameSender =
        curSender.isNotEmpty && curSender == prevSender;
    // 1.1.70: prev bubble empty (chat had no incoming yet /
    // probe warmed late) with same or unknown header is a
    // real new bubble, not a chat switch (switch changes
    // header to a different non-empty name).
    final prevEmptySameChat = prev.lastIncoming.isEmpty &&
        (cur.chatHeader.isEmpty ||
            prev.chatHeader.isEmpty ||
            cur.chatHeader == prev.chatHeader);
    if (sameHeader || sameSender || prevEmptySameChat) {
      return const UnreadDecision(true, 1, 'incoming-bubble-change');
    }
  }
  return UnreadDecision.none;
}

/// Signature identity WITHOUT preview text (1.1.73 root
/// fix). The unread row's preview is simply the chat's
/// LATEST message: when Aref replies in a chat that still
/// carries an unread badge in the background view, the
/// preview flips from the incoming text to his own reply.
/// With preview inside the signature, his own send changed
/// the signature and fired 'unread-signature-change' with
/// his own text as the body (05:32 video). Row identity is
/// name + badge count + chat id; a genuinely new message
/// changes the badge count (count-increase) or arrives in
/// a different row (identity change) — preview text is
/// never needed and never trusted for direction.
String signatureKey(String signature) {
  return signature.split(' | ').map((row) {
    final parts = row.split('|');
    if (parts.length >= 4) return '${parts[0]}|${parts[2]}|${parts[3]}';
    if (parts.length == 3) return '${parts[0]}|${parts[2]}';
    return row;
  }).join(' | ');
}

/// True when a notify decision's only candidate body is
/// Aref's own sent text (1.1.73): the incoming message was
/// already answered before the probe ran, so the row
/// preview is his reply. Callers must advance the baseline
/// and send NOTHING — the old retry-forever loop kept the
/// stale decision alive until it fired with own text.
bool isOwnExplained(UnreadProbe probe) {
  String clean(String v) => v.replaceAll(RegExp(r'\s+'), ' ').trim();
  final own = <String>{
    clean(probe.lastOwnText),
    clean(probe.ownPreviewText),
    ...probe.ownTexts.map(clean),
  }..remove('');
  // Proven incoming exists: notify THAT once, never
  // own-explain it away (1.1.74 local test catch).
  if (probe.incomingProven && probe.incomingText.trim().isNotEmpty) {
    return false;
  }
  final unread = clean(probe.unreadText);
  if (unread.isNotEmpty && own.contains(unread)) return true;
  // 1.1.74: last bubble own + unread row is the open chat
  // (or unknown row) = already answered, preview is his
  // reply even when text extraction variants differ.
  if (probe.lastBubbleOwn &&
      probe.count > 0 &&
      (probe.unreadName.isEmpty ||
          clean(probe.unreadName) == clean(probe.chatHeader))) {
    return !probe.incomingProven;
  }
  return false;
}

/// Sender name from a lastIncoming signature
/// "[HH:MM, DD/MM/YYYY] Name: |text" (WhatsApp
/// data-pre-plain-text), or '' when absent.
String _incomingSender(String lastIncoming) {
  final m = RegExp(r'^\[[^\]]*\]\s*([^:|]+):').firstMatch(lastIncoming);
  return m?.group(1)?.trim() ?? '';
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
  // Own-sent last bubble + no unread = already answered/read.
  if (cur.count == 0) return UnreadDecision.none;
  final combined = cur.combinedSignature;
  if (persistedSig != null && persistedSig == combined) {
    return UnreadDecision.none;
  }
  // Legacy persisted format (pre-1.1.65: unread signature only,
  // saved at notify time) still counts as already-notified.
  if (persistedSig != null &&
      !persistedSig.contains('\u0001') &&
      persistedSig.isNotEmpty &&
      persistedSig == cur.unreadSignature &&
      cur.count > 0) {
    return UnreadDecision.none;
  }
  if (cur.count > 0 && cur.unreadSignature.isNotEmpty) {
    return UnreadDecision(true, cur.count, 'catch-up-unread');
  }
  // 1.1.75 (Aref 16:04 rules): re-entry catch-up NEVER
  // notifies own-sent or already-read messages. Unread 0 =
  // read in the web/other app = suppress, even if the last
  // incoming bubble differs from baseline. Only genuinely
  // unread (badge/divider present) counterpart messages
  // catch up — handled by catch-up-unread above.
  return UnreadDecision.none;
}


/// Clean message notification (1.1.69): title = sender/chat
/// name ONLY, body = message text ONLY. No «پیام جدید در
/// واتساپ», no «(0 خوانده‌نشده)», no account/provider junk
/// («واتساپ ربات روبیکا»). Returns null when no proven
/// incoming text exists — callers must then send NOTHING
/// (no fake/generic notification).
class CleanNotification {
  final String title;
  final String body;
  const CleanNotification(this.title, this.body);
}

CleanNotification? cleanMessageNotification(UnreadProbe probe,
    {bool preferIncoming = false}) {
  String clean(String v) => v.replaceAll(RegExp(r'\s+'), ' ').trim();
  // 1.1.72 own-sent suppression: a candidate body identical
  // to the last proven outgoing bubble / own list preview
  // is Aref's own message, whatever path produced it.
  final ownTexts = {
    clean(probe.lastOwnText),
    clean(probe.ownPreviewText),
    ...probe.ownTexts.map(clean),
  }..remove('');
  bool isOwn(String v) => ownTexts.contains(clean(v));
  // NOTE (1.1.73): incomingId == ownId does NOT mean self
  // message. WhatsApp data-id is true_<chatJid>_… /
  // false_<chatJid>_… — the jid is the CHAT's id for both
  // directions in a 1:1 chat. 1.1.72 treated equality as
  // self-sender and suppressed every proven incoming
  // bubble notification (05:32 video: incoming silent).
  // Direction proof is the true_/false_ prefix itself,
  // already enforced by the probe.
  // Unread-badge path: badge itself proves incoming unread;
  // probe blanked own-prefixed previews.
  var unreadText = clean(probe.unreadText);
  if (RegExp(r'^(you|شما)\s*:', caseSensitive: false).hasMatch(unreadText) ||
      RegExp(r'^[✓✔]{1,2}\s').hasMatch(unreadText)) {
    unreadText = '';
  }
  // 1.1.74 answered-chat guard: last bubble own means the
  // unread preview for the open chat is Aref's reply.
  final answeredOpenChat = probe.lastBubbleOwn &&
      (probe.unreadName.isEmpty ||
          clean(probe.unreadName) == clean(probe.chatHeader));
  if (preferIncoming || answeredOpenChat) {
    final t = clean(probe.incomingText);
    if (probe.incomingProven && t.isNotEmpty && !isOwn(t)) {
      var n = clean(probe.incomingSender);
      if (n.isEmpty) n = clean(probe.chatHeader);
      if (n.isEmpty) n = clean(probe.unreadName);
      return CleanNotification(n.isEmpty ? 'پیام جدید' : n, t);
    }
    if (answeredOpenChat) return null;
  }
  if (probe.count > 0 && unreadText.isNotEmpty && !isOwn(unreadText)) {
    final name = clean(probe.unreadName);
    return CleanNotification(name.isEmpty ? 'پیام جدید' : name, unreadText);
  }
  // Signature fallback (1.1.70): badge count rose but the
  // row preview parse missed — the unread signature still
  // carries "name time preview badge". Parse it instead of
  // suppressing the notification entirely (00:39 failure:
  // count rose, clean==null, signature saved, lost forever).
  if (probe.count > 0 && probe.unreadSignature.isNotEmpty) {
    // 1.1.72 signature format: name|preview|badge per row
    // (verified non-own unread rows only, no time).
    final parts = probe.unreadSignature.split(' | ').first.split('|');
    if (parts.length >= 2) {
      final name = clean(parts[0]);
      var text = clean(parts[1]);
      if (RegExp(r'^(you|شما)\s*:', caseSensitive: false).hasMatch(text)) {
        text = '';
      }
      if (text.isNotEmpty && !isOwn(text)) {
        return CleanNotification(name.isEmpty ? 'پیام جدید' : name, text);
      }
    }
    final sig = clean(probe.unreadSignature.split('|').first);
    final m = RegExp(r'^(.+?)\s+\d{1,2}:\d{2}\s+(.+?)(?:\s+\d{1,3})?$')
        .firstMatch(sig);
    if (m != null) {
      final name = clean(m.group(1)!);
      var text = clean(m.group(2)!);
      if (RegExp(r'^(you|شما)\s*:', caseSensitive: false).hasMatch(text)) text = '';
      if (text.isNotEmpty && !isOwn(text)) {
        return CleanNotification(name.isEmpty ? 'پیام جدید' : name, text);
      }
    }
  }
  // Open-chat bubble path: only with hard incoming proof.
  final inText = clean(probe.incomingText);
  if (probe.incomingProven && inText.isNotEmpty && !isOwn(inText)) {
    var name = clean(probe.incomingSender);
    if (name.isEmpty) name = clean(probe.chatHeader);
    return CleanNotification(name.isEmpty ? 'پیام جدید' : name, inText);
  }
  return null;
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
    var bodyText = ((document.body && document.body.textContent) || '').slice(0, 8000);
    var conflict = /open in another window|در پنجره‌ای دیگر|در پنجره دیگری|use here/i.test(bodyText) &&
      /another window|پنجره/i.test(bodyText);
    var loggedIn = /mail\.google\.com\/mail\/u\//.test(location.href) ||
      /^(inbox|صندوق ورودی)/i.test(title) ||
      !!document.querySelector('#pane-side, [data-testid="chat-list"], [data-testid="cell-frame-container"], [data-testid="chat-list-search"], .chat-list, .dialogs, .chatlist, [class*="chat-list" i], [class*="ChatList" i]');
    var qrEl = document.querySelector(
      '[data-testid="qrcode"], [data-ref], canvas[aria-label*="Scan" i], canvas[aria-label*="QR" i]');
    var qrVisible = !!(qrEl && qrEl.offsetParent !== null);
    var loggedOut = !loggedIn && (qrVisible ||
      /log in to whatsapp web|link with phone number|ورود به واتساپ وب|با شماره تلفن وارد/i.test(bodyText.slice(0, 2000)));
    var errorPage = /^(chrome-error|about:neterror)/.test(location.href) ||
      /ERR_[A-Z_]+|checking the (connection|proxy)|proxy and the firewall|site can.t be reached|can.t reach this page|no internet|you.re offline|dns_probe|err_internet_disconnected|err_name_not_resolved|err_connection/i.test(title + ' ' + bodyText.slice(0, 400));
    function cleanT(s){ return (s || '').replace(/\s+/g, ' ').trim(); }
    // ---------- 1.1.73 ----------
    // Aref 05:32 video: chat OPEN, own send notified with
    // own text twice, incoming silent. Mechanisms found:
    // (1) The unread row preview is the chat's LATEST
    // message. Background view keeps badge=1 on the chat;
    // Aref's reply flips preview to his own text; with
    // preview inside the signature his send fired
    // 'unread-signature-change' with own body, and
    // lastOwn/ownPreview were empty in that view (no open
    // chat, top-row icon variant missed).
    // (2) Badge spans were counted even when no chat row
    // owned them (nav badges, «N پیام خوانده‌نشده» divider
    // in the open chat) — count rose on incoming, body
    // was then taken from a row whose preview was own.
    // Fixes: signature = name|badge|chatId (NO preview);
    // badges counted ONLY with a real chat row; EVERY own
    // bubble + own-preview row text returned in ownTexts;
    // own-icon detection by substring + fa aria variants;
    // incoming bubble identity by full data-id.
    var ownTexts = [];
    function noteOwn(t){
      t = cleanT(t).replace(/^(you|شما)\s*:\s*/i, '');
      if (t && ownTexts.indexOf(t) < 0 && ownTexts.length < 30) ownTexts.push(t);
    }
    // --- open-chat bubbles first (own evidence) ---
    var lastIn = '', header = '', inProven = false, inSender = '', inText = '';
    var inId = '', ownId = '', lastOwn = '', lastOwnBubble = false;
    try {
      var hdr = document.querySelector(
        '#main header span[title], #main header [data-testid="conversation-info-header-chat-title"], #main header span[dir="auto"], .chat-info .peer-title, .topbar .peer-title');
      if (hdr) header = cleanT(hdr.getAttribute('title') || hdr.innerText || '').slice(0, 80);
      if (!header) {
        var hdrEl = document.querySelector('#main header');
        if (hdrEl) header = cleanT((hdrEl.innerText || '').split('\n')[0] || '').slice(0, 80);
      }
      var cands = document.querySelectorAll(
        '#main [data-id], #main .message-in, #main .message-out, .message.is-in, .message.is-out, .bubble.is-in, .bubble.is-out');
      var row = null;
      function jidOf(did) {
        var mm = did.match(/^(?:true|false)_(.+?@(?:c\.us|g\.us|lid|broadcast))_/);
        return mm ? mm[1] : '';
      }
      function bubbleText(el) {
        var t = el.querySelector('span.selectable-text, .translatable-message, .message-text, .text-content');
        var txt = cleanT(t && t.innerText);
        if (!txt) {
          // Fallback: row text minus time/meta lines.
          var lines = (el.innerText || '').split('\n')
            .map(cleanT).filter(function(x){
              return x && !/^\d{1,2}:\d{2}/.test(x) && x.length > 1;
            });
          txt = lines.length ? lines[lines.length - 1] : '';
        }
        return txt.slice(0, 200);
      }
      for (var ci = 0; ci < cands.length; ci++) {
        var el = cands[ci];
        var did = el.getAttribute('data-id') || '';
        var cls = (el.className && el.className.baseVal !== undefined)
          ? el.className.baseVal : (el.className || '');
        var isOut = did.indexOf('true_') === 0 ||
          /(^|\s)(message-out|is-out)(\s|$)/.test(cls) ||
          !!el.querySelector('[data-icon="tail-out"]');
        if (isOut) {
          lastOwnBubble = true;
          var oj = jidOf(did); if (oj) ownId = oj;
          var ot = bubbleText(el);
          if (ot) { noteOwn(ot); lastOwn = ot; }
          continue;
        }
        var isIn = did.indexOf('false_') === 0 ||
          /(^|\s)(message-in|is-in)(\s|$)/.test(cls) ||
          !!el.querySelector('[data-icon="tail-in"]');
        if (isIn) { lastOwnBubble = false; row = el; var ij = jidOf(did); if (ij) inId = ij; }
      }
      if (row) {
        var pre = row.querySelector('[data-pre-plain-text]');
        var meta = pre ? (pre.getAttribute('data-pre-plain-text') || '') : '';
        var txt = bubbleText(row);
        if (txt && ownTexts.indexOf(txt) < 0) {
          var didIn = row.getAttribute('data-id') || '';
          lastIn = (didIn + '|' + cleanT(meta) + '|' + txt).slice(0, 320);
          inProven = true; inText = txt;
          var sm = meta.match(/^\[[^\]]*\]\s*([^:]+):/);
          if (sm) inSender = sm[1].trim().slice(0, 80);
        }
      }
    } catch (e2) {}
    // --- chat-list badges ---
    var badges = 0; var sigParts = []; var unreadName = ''; var unreadText = '';
    var ownPreviewText = ''; var unreadId = '';
    var pane = document.querySelector(
      '#pane-side, [data-testid="chat-list"], .chat-list, .dialogs, .chatlist');
    function isOwnPreviewRow(row) {
      var icons = row.querySelectorAll('[data-icon], [data-testid]');
      for (var ii = 0; ii < icons.length; ii++) {
        var v = (icons[ii].getAttribute('data-icon') ||
                 icons[ii].getAttribute('data-testid') || '').toLowerCase();
        if (/unread/.test(v)) continue;
        if (/(dblcheck|msg-check|status-check|check|msg-time|status-time|tail-out)/.test(v)) return true;
      }
      var labelled = row.querySelectorAll('[aria-label]');
      for (var li = 0; li < labelled.length; li++) {
        var al = cleanT(labelled[li].getAttribute('aria-label') || '');
        if (/^(read|delivered|sent)$/i.test(al)) return true;
        if (/خوانده|تحویل داده|ارسال شد|ارسال‌شده/.test(al) &&
            !/خوانده‌نشده|خوانده نشده|unread/i.test(al)) return true;
      }
      return false;
    }
    function rowNamePreview(row) {
      var lines = (row.innerText || '').split('\n')
        .map(cleanT).filter(function(x){ return x.length > 0; });
      if (lines.length < 2) return null;
      var titled = row.querySelectorAll('span[title]');
      var name = (titled.length > 0
          ? (titled[0].getAttribute('title') || lines[0])
          : lines[0]).slice(0, 80);
      var text = (titled.length > 1
          ? (titled[1].getAttribute('title') || '')
          : '').replace(/\s+/g, ' ').trim();
      if (!text || /^\d{1,2}:\d{2}$/.test(text)) {
        text = lines.slice(1)
          .filter(function(x){ return !/^\d{1,2}:\d{2}$/.test(x) && !/^\d{1,3}$/.test(x); })
          .join(' ').trim();
      }
      text = text.replace(/\b\d{1,2}:\d{2}\b/g, '')
        .replace(/\s+\d{1,3}$/, '').trim().slice(0, 200);
      return {name: name, text: text};
    }
    function noteBadgeRow(row, n) {
      if (!row) return false;
      var np = rowNamePreview(row);
      if (!np) return false;
      var rid = row.getAttribute('data-id') || '';
      if (!rid) {
        var idEl = row.querySelector('[data-id*="@"]');
        if (idEl) rid = idEl.getAttribute('data-id') || '';
      }
      // Signature identity WITHOUT preview (see header).
      var part = np.name + '||' + n + '|' + rid;
      if (sigParts.indexOf(part) < 0) sigParts.push(part);
      var previewOwn = isOwnPreviewRow(row) ||
        /^(you|شما)\s*:/i.test(np.text) ||
        /^[✓✔]{1,2}\s/.test(np.text) ||
        ownTexts.indexOf(cleanT(np.text)) >= 0;
      if (previewOwn) {
        if (np.text) { noteOwn(np.text); if (!ownPreviewText) ownPreviewText = cleanT(np.text); }
        return true;
      }
      if (np.text && !unreadText) {
        unreadName = np.name; unreadText = np.text; unreadId = rid;
      }
      return true;
    }
    function badgeRowOf(el) {
      var row = el.closest('[data-testid="cell-frame-container"]');
      if (row) return row;
      row = el.closest('[role="listitem"], [role="row"]');
      if (row && pane && !pane.contains(row)) return null;
      // No pane (mobile, chat open): a listitem that is not
      // a chat cell is nav/divider UI, never a chat row.
      if (row && !pane &&
          !row.querySelector('[data-testid="cell-frame-container"]')) return null;
      return row;
    }
    var badgeScope = pane || document;
    var els = badgeScope.querySelectorAll('span[aria-label]');
    for (var i = 0; i < els.length; i++) {
      var label = (els[i].getAttribute('aria-label') || '')
        .replace(/[۰-۹]/g, function(d){ return '۰۱۲۳۴۵۶۷۸۹'.indexOf(d); })
        .replace(/[٠-٩]/g, function(d){ return '٠١٢٣٤٥٦٧٨٩'.indexOf(d); });
      var m = label.match(/(\d+)[^0-9]{0,20}(unread|خوانده‌نشده|خوانده نشده)/i) ||
              label.match(/(unread|خوانده‌نشده)[^\d]*(\d+)/i);
      if (m) {
        var n = parseInt(m[1].match(/\d+/) ? m[1] : m[2], 10);
        // Count ONLY badges owned by a real chat row: nav
        // badges and the open-chat unread divider must not
        // inflate the count (1.1.73 mechanism 2).
        if (!isNaN(n) && n > 0 && noteBadgeRow(badgeRowOf(els[i]), n)) {
          badges += n;
        }
      }
    }
    if (badges === 0) {
      var icons2 = badgeScope.querySelectorAll(
        '[data-testid="icon-unread-count"], [data-icon="unread-count"]');
      for (var k = 0; k < icons2.length; k++) {
        var num = parseInt((icons2[k].innerText || '').trim(), 10);
        if (!isNaN(num) && num > 0 &&
            noteBadgeRow(badgeRowOf(icons2[k]), num)) {
          badges += num;
        }
      }
    }
    if (badges === 0 && pane) {
      var gen = pane.querySelectorAll('[class*="unread" i], [class*="badge" i]');
      for (var g = 0; g < gen.length && g < 40; g++) {
        var gt = (gen[g].innerText || '').trim();
        if (/^\d{1,3}$/.test(gt)) {
          var gn = parseInt(gt, 10);
          if (!isNaN(gn) && gn > 0 &&
              noteBadgeRow(gen[g].closest(
                '[role="listitem"], [role="row"], li, [data-testid="cell-frame-container"]'), gn)) {
            badges += gn;
          }
        }
      }
    }
    // Own previews from ALL chat rows (suppression evidence
    // in the background view, where there is no open chat).
    if (pane) {
      var rows = pane.querySelectorAll('[data-testid="cell-frame-container"]');
      for (var ri = 0; ri < rows.length && ri < 30; ri++) {
        if (isOwnPreviewRow(rows[ri])) {
          var rnp = rowNamePreview(rows[ri]);
          if (rnp && rnp.text) {
            noteOwn(rnp.text);
            if (!ownPreviewText) ownPreviewText = cleanT(rnp.text);
          }
        }
      }
    }
    if (!lastOwn && ownTexts.length) lastOwn = ownTexts[ownTexts.length - 1];
    return JSON.stringify({title: title, badges: badges,
      sig: sigParts.slice(0, 5).join(' | '),
      conflict: conflict, loggedOut: loggedOut, loggedIn: loggedIn, errorPage: errorPage,
      lastIn: lastIn, header: header, inProven: inProven,
      inSender: inSender, inText: inText,
      unreadName: unreadName, unreadText: unreadText,
      lastOwn: lastOwn, ownPreview: ownPreviewText,
      ownTexts: ownTexts, lastOwnBubble: lastOwnBubble,
      inId: inId, ownId: ownId, unreadId: unreadId,
      href: location.href, vis: document.visibilityState || ''});
  } catch (e) {
    return JSON.stringify({title: document.title || '', badges: 0, sig: '', conflict: false, loggedOut: false, errorPage: false, lastIn: '', header: '', href: location.href, vis: ''});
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

/// Aref's 3 notification rules (2026-12-14 06:21):
/// 1. Inside the chat page looking at it: NO notification
///    for that chat (own or incoming).
/// 2. Outside that chat page: incoming must notify.
/// 3. App/web in background: incoming must notify.
/// Own sent never notifies anywhere (registry gate).
/// Pure helper so simulations cover all three states and
/// their transitions.
bool suppressForOpenChat({
  required bool appResumed,
  required bool sectionOpen,
  required String openChatHeader,
  required String notificationTitle,
}) {
  if (!appResumed || !sectionOpen) return false;
  final header = openChatHeader.replaceAll(RegExp(r'\s+'), ' ').trim();
  final title = notificationTitle.replaceAll(RegExp(r'\s+'), ' ').trim();
  return header.isNotEmpty && title.isNotEmpty && header == title;
}
