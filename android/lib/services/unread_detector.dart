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
  // Instant-read catch-up: unread is 0 but the open chat's last
  // incoming bubble differs from the last one we notified.
  // Only when we HAVE a persisted baseline — a fresh install
  // must not notify for whatever old message is on screen.
  if (persistedSig != null &&
      persistedSig.isNotEmpty &&
      cur.incomingProven &&
      cur.lastIncoming.isNotEmpty) {
    return const UnreadDecision(true, 1, 'catch-up-incoming');
  }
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

CleanNotification? cleanMessageNotification(UnreadProbe probe) {
  String clean(String v) => v.replaceAll(RegExp(r'\s+'), ' ').trim();
  // 1.1.72 own-sent suppression: a candidate body identical
  // to the last proven outgoing bubble / own list preview
  // is Aref's own message, whatever path produced it.
  final ownTexts = {clean(probe.lastOwnText), clean(probe.ownPreviewText)}
    ..remove('');
  bool isOwn(String v) => ownTexts.contains(clean(v));
  // Sender is the user's own account id -> self message.
  final selfSender = probe.incomingId.isNotEmpty &&
      probe.ownId.isNotEmpty &&
      probe.incomingId == probe.ownId;
  if (selfSender) return null;
  // Unread-badge path: badge itself proves incoming unread;
  // probe blanked own-prefixed previews.
  var unreadText = clean(probe.unreadText);
  if (RegExp(r'^(you|شما)\s*:', caseSensitive: false).hasMatch(unreadText) ||
      RegExp(r'^[✓✔]{1,2}\s').hasMatch(unreadText)) {
    unreadText = '';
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
    // 1.1.69: textContent slice, NOT innerText — innerText
    // forces full-page layout on every probe (heat/lag).
    var bodyText = ((document.body && document.body.textContent) || '').slice(0, 8000);
    var conflict = /open in another window|در پنجره‌ای دیگر|در پنجره دیگری|use here/i.test(bodyText) &&
      /another window|پنجره/i.test(bodyText);
    // Logged-out detection must be broad (1.1.63): the old
    // selector ([data-testid="qrcode"]) silently missed the
    // current WhatsApp Web login page, so a never-logged-in /
    // expired session looked like "0 unread" forever. Match
    // the QR canvas, the landing/login copy (EN + FA), and
    // the phone-number link alternative.
    var loggedIn = /mail\.google\.com\/mail\/u\//.test(location.href) ||
      /^(inbox|صندوق ورودی)/i.test(title) ||
      !!document.querySelector('#pane-side, [data-testid="chat-list"], [data-testid="cell-frame-container"], [data-testid="chat-list-search"], .chat-list, .dialogs, .chatlist, [class*="chat-list" i], [class*="ChatList" i]');
    // 1.1.71: logged-out ONLY when a QR/login element is
    // actually VISIBLE and no logged-in chat UI exists.
    // WhatsApp Web keeps login copy in the DOM after login;
    // the old text match said «لاگین نیست» while the chat
    // list was on screen (Aref 02:53 video), which also
    // suppressed every incoming notification.
    var qrEl = document.querySelector(
      '[data-testid="qrcode"], [data-ref], canvas[aria-label*="Scan" i], canvas[aria-label*="QR" i]');
    var qrVisible = !!(qrEl && qrEl.offsetParent !== null);
    var loggedOut = !loggedIn && (qrVisible ||
      /log in to whatsapp web|link with phone number|ورود به واتساپ وب|با شماره تلفن وارد/i.test(bodyText.slice(0, 2000)));
    var errorPage = /^(chrome-error|about:neterror)/.test(location.href) ||
      /ERR_[A-Z_]+|checking the (connection|proxy)|proxy and the firewall|site can.t be reached|can.t reach this page|no internet|you.re offline|dns_probe|err_internet_disconnected|err_name_not_resolved|err_connection/i.test(title + ' ' + bodyText.slice(0, 400));
    var badges = 0; var sigParts = []; var unreadName = ''; var unreadText = '';
    var ownPreviewText = ''; var unreadId = '';
    // 1.1.72 ROOT FIX (Aref 04:45: own «چیزی برام نیومده»
    // notified, incoming silent). Two defects combined:
    // (a) badge spans were searched document-wide, so nav
    // rail / filter-chip unread badges matched, and the
    // row-climb (up to 8 parents) landed on a container
    // whose first lines are the TOP chat row — name +
    // Aref's own preview. That container text also entered
    // the signature, so his own send changed the signature
    // and fired 'unread-signature-change' with his own text
    // as body, while the real unread row was never parsed
    // (unreadText already set from the wrong row).
    // (b) Persian WhatsApp Web 1:1 list preview for an own
    // message has NO «شما:» prefix — only a check icon,
    // whose data-icon name varies by build.
    // Fix: badge rows ONLY inside the chat-list pane, row
    // = the cell itself (never climb), signature only from
    // verified non-own unread rows (name|preview|badge, no
    // time), expanded own-icon detection, and lastOwn /
    // ownPreview texts returned for Dart-side suppression.
    var pane = document.querySelector(
      '#pane-side, [data-testid="chat-list"], .chat-list, .dialogs, .chatlist');
    function isOwnPreviewRow(row) {
      if (row.querySelector(
        '[data-icon="msg-check"], [data-icon="msg-dblcheck"], [data-icon="msg-time"],' +
        '[data-testid="msg-check"], [data-testid="msg-dblcheck"],' +
        '[data-icon="status-check"], [data-icon="status-dblcheck"], [data-icon="status-time"],' +
        '[data-icon="dblcheck"], [data-icon="check"], [data-icon="time"]')) return true;
      var labelled = row.querySelectorAll('[aria-label]');
      for (var li = 0; li < labelled.length; li++) {
        var al = (labelled[li].getAttribute('aria-label') || '').trim();
        if (/^(read|delivered|sent|خوانده شد|تحویل داده شد|ارسال شد)$/i.test(al)) return true;
      }
      return false;
    }
    function rowNamePreview(row) {
      var lines = (row.innerText || '').split('\n')
        .map(function(x){ return x.replace(/\s+/g,' ').trim(); })
        .filter(function(x){ return x.length > 0; });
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
      if (!row) return;
      var np = rowNamePreview(row);
      if (!np) return;
      if (isOwnPreviewRow(row) ||
          /^(you|شما)\s*:/i.test(np.text) ||
          /^[✓✔]{1,2}\s/.test(np.text)) {
        // Own-sent preview: record for suppression, NEVER
        // signature / notification body.
        if (np.text && !ownPreviewText) {
          ownPreviewText = np.text.replace(/^(you|شما)\s*:\s*/i, '');
        }
        return;
      }
      if (np.text) {
        var rid = row.getAttribute('data-id') || '';
        if (!rid) {
          var idEl = row.querySelector('[data-id*="@"]');
          if (idEl) rid = idEl.getAttribute('data-id') || '';
        }
        var part = np.name + '|' + np.text + '|' + n + '|' + rid;
        if (sigParts.indexOf(part) < 0) sigParts.push(part);
        if (!unreadText) {
          unreadName = np.name; unreadText = np.text;
          unreadId = rid;
        }
      }
    }
    function badgeRowOf(el) {
      var row = el.closest('[data-testid="cell-frame-container"]');
      if (row) return row;
      row = el.closest('[role="listitem"], [role="row"]');
      // A listitem outside the chat pane is nav/filter UI,
      // never a chat row — reject it (1.1.72 root cause).
      if (row && pane && !pane.contains(row)) return null;
      return row;
    }
    var badgeScope = pane || document;
    var els = badgeScope.querySelectorAll('span[aria-label]');
    for (var i = 0; i < els.length; i++) {
      var label = (els[i].getAttribute('aria-label') || '')
        .replace(/[۰-۹]/g, function(d){ return '۰۱۲۳۴۵۶۷۸۹'.indexOf(d); })
        .replace(/[٠-٩]/g, function(d){ return '٠١٢٣٤٥٦٧٨٩'.indexOf(d); });
      var m = label.match(/(\d+)\s*(unread|خوانده‌نشده|خوانده نشده)/i) ||
              label.match(/(unread|خوانده‌نشده)[^\d]*(\d+)/i);
      if (m) {
        var n = parseInt(m[1].match(/\d+/) ? m[1] : m[2], 10);
        if (!isNaN(n) && n > 0) {
          badges += n;
          noteBadgeRow(badgeRowOf(els[i]), n);
        }
      }
    }
    // Icon-only unread counts (no aria-label wording).
    if (badges === 0) {
      var icons = badgeScope.querySelectorAll(
        '[data-testid="icon-unread-count"], [data-icon="unread-count"]');
      for (var k = 0; k < icons.length; k++) {
        var num = parseInt((icons[k].innerText || '').trim(), 10);
        if (!isNaN(num) && num > 0) {
          badges += num;
          noteBadgeRow(badgeRowOf(icons[k]), num);
        }
      }
    }
    // Generic badge fallback (Rubika/Telegram/IG): numeric
    // unread/badge elements, row = nearest list item only,
    // never a climbed container.
    if (badges === 0) {
      var gen = badgeScope.querySelectorAll(
        '[class*="unread" i], [class*="badge" i]');
      for (var g = 0; g < gen.length && g < 40; g++) {
        var gt = (gen[g].innerText || '').trim();
        if (/^\d{1,3}$/.test(gt)) {
          var gn = parseInt(gt, 10);
          if (!isNaN(gn) && gn > 0) {
            badges += gn;
            noteBadgeRow(
              gen[g].closest('[role="listitem"], [role="row"], li, [data-testid="cell-frame-container"]'),
              gn);
          }
        }
      }
    }
    // Top chat row own preview (suppression evidence even
    // when that chat has no badge — the usual own-send case).
    if (pane && !ownPreviewText) {
      var topRow = pane.querySelector('[data-testid="cell-frame-container"]');
      if (topRow && isOwnPreviewRow(topRow)) {
        var tnp = rowNamePreview(topRow);
        if (tnp && tnp.text) {
          ownPreviewText = tnp.text.replace(/^(you|شما)\s*:\s*/i, '');
        }
      }
    }
    // Last incoming bubble in the open chat (1.1.65). WhatsApp:
    // .message-in rows, data-pre-plain-text="[HH:MM, date] Name: "
    // on the copyable span; text in span.selectable-text.
    // Telegram Web: .message.is-in / .bubble.is-in.
    var lastIn = '', header = '', inProven = false, inSender = '', inText = '';
    try {
      var hdr = document.querySelector(
        '#main header span[title], #main header [data-testid="conversation-info-header-chat-title"], #main header span[dir="auto"], .chat-info .peer-title, .topbar .peer-title');
      if (hdr) header = (hdr.getAttribute('title') || hdr.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 80);
      if (!header) {
        var hdrEl = document.querySelector('#main header');
        if (hdrEl) header = ((hdrEl.innerText || '').split('\n')[0] || '').replace(/\s+/g, ' ').trim().slice(0, 80);
      }
      // PROVEN incoming only (1.1.69). Classify every
      // candidate row: outgoing markers (data-id true_,
      // message-out, is-out, tail-out) ALWAYS win; incoming
      // requires data-id false_ / message-in / is-in /
      // tail-in. The old copyable-text fallback (any bubble
      // not under message-out) notified Aref's OWN sent
      // «منتظرم» on 2026-12-13 23:45 — removed, no fallback.
      var cands = document.querySelectorAll(
        '#main [data-id], #main .message-in, #main .message-out, .message.is-in, .message.is-out, .bubble.is-in, .bubble.is-out');
      var row = null; var ownRowEl = null;
      var inId = '', ownId = '';
      function jidOf(did) {
        var mm = did.match(/^(?:true|false)_(.+?@(?:c\.us|g\.us|lid|broadcast))_/);
        return mm ? mm[1] : '';
      }
      for (var ci = 0; ci < cands.length; ci++) {
        var el = cands[ci];
        var did = el.getAttribute('data-id') || '';
        var cls = (el.className && el.className.baseVal !== undefined)
          ? el.className.baseVal : (el.className || '');
        var isOut = did.indexOf('true_') === 0 ||
          /(^|\s)(message-out|is-out)(\s|$)/.test(cls) ||
          !!el.querySelector('[data-icon="tail-out"]');
        if (isOut) { ownRowEl = el; var oj = jidOf(did); if (oj) ownId = oj; continue; }
        var isIn = did.indexOf('false_') === 0 ||
          /(^|\s)(message-in|is-in)(\s|$)/.test(cls) ||
          !!el.querySelector('[data-icon="tail-in"]');
        if (isIn) { row = el; var ij = jidOf(did); if (ij) inId = ij; }
      }
      if (row) {
        var pre = row.querySelector('[data-pre-plain-text]');
        var meta = pre ? (pre.getAttribute('data-pre-plain-text') || '') : '';
        var txtEl = row.querySelector('span.selectable-text, .translatable-message, .message-text, .text-content');
        var txt = ((txtEl && txtEl.innerText) || '')
          .replace(/\s+/g, ' ').trim().slice(0, 200);
        if (txt) {
          lastIn = (meta.replace(/\s+/g, ' ').trim() + '|' + txt).slice(0, 280);
          inProven = true; inText = txt;
          var sm = meta.match(/^\[[^\]]*\]\s*([^:]+):/);
          if (sm) inSender = sm[1].trim().slice(0, 80);
        }
      }
    } catch (e2) {}
    var lastOwn = '';
    try {
      if (typeof ownRowEl !== 'undefined' && ownRowEl) {
        var ownTxtEl = ownRowEl.querySelector('span.selectable-text, .translatable-message, .message-text, .text-content');
        lastOwn = ((ownTxtEl && ownTxtEl.innerText) || '')
          .replace(/\s+/g, ' ').trim().slice(0, 200);
      }
    } catch (e3) {}
    return JSON.stringify({title: title, badges: badges,
      sig: sigParts.slice(0, 5).join(' | '),
      conflict: conflict, loggedOut: loggedOut, loggedIn: loggedIn, errorPage: errorPage,
      lastIn: lastIn, header: header, inProven: inProven,
      inSender: inSender, inText: inText,
      unreadName: unreadName, unreadText: unreadText,
      lastOwn: lastOwn, ownPreview: ownPreviewText,
      inId: (typeof inId !== 'undefined' ? inId : ''),
      ownId: (typeof ownId !== 'undefined' ? ownId : ''),
      unreadId: unreadId,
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
