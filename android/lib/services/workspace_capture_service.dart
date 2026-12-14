import 'dart:convert';

import 'package:webview_all/webview_all.dart';

import 'notification_service.dart';
import 'safe_decode.dart';
import 'thread_service.dart';
import 'unread_detector.dart';

/// §1 — auto-save on entering / returning from a workspace
/// (user override 2026-11-30 19:11, replacing the 16:34 safe-method
/// choice for EXACTLY this behavior; the user accepts the risk).
///
/// ONE-TIME JavaScript read of the chat page, triggered ONLY by
/// the user's own navigation: once when the workspace page has
/// finished loading, and once more right before leaving it. The
/// latest assistant reply (and the user's own last sent message —
/// "حتی پیام من") is saved into the agent's local thread via
/// [ThreadStore] so it appears in the agent chat / conference and
/// can be discussed. NO polling, NO background monitoring, NO
/// continuous observation, NO reading when the user is not in that
/// workspace. If extraction finds nothing new or fails, NOTHING
/// happens (silent fallback — the manual "ثبت پاسخ ایجنت"
/// clipboard button stays as backup).
///
/// Selectors — what is VERIFIED vs UNVERIFIED (2026-11-30):
/// * ChatGPT: `[data-message-author-role="assistant"]` /
///   `[data-message-author-role="user"]` — verified (per the
///   review brief; input/submit selectors also confirmed against
///   the public filiksyos/auto-chat selector registry:
///   `button[data-testid='send-button']`).
/// * Claude (claude.ai, NOT muse.ai): input
///   `div[data-testid='chat-input']`, submit
///   `button[aria-label='Send message']` — verified from the same
///   registry. These are for claude.ai; Muse (muse.ai) is a
///   different product and has NO verified selectors.
/// * Muse (muse.ai): UNVERIFIED — no trusted public source lists
///   its message DOM. Uses the generic fallback below.
/// * Grok (grok.com): UNVERIFIED — no trusted public source lists
///   its message DOM (only a generic `[data-testid*="assistant"]`
///   heuristic in the AI-Search-Hub project). Uses the generic
///   fallback below.
///
/// Generic fallback: the last substantial visible text blocks in
/// the page's main chat area. It never saves UI chrome (composer,
/// nav, header, footer, buttons are excluded), never saves the
/// same reply twice (exact-text + streaming-prefix dedupe, plus
/// an in-memory hash set per thread), and never crashes on a
/// layout change (the whole JS read is wrapped in try/catch and
/// returns null on any error). The read returns only a small JSON
/// object `{user, assistant}` — never a DOM dump.
class WorkspaceCapture {
  final String? userText;
  final String? assistantText;

  /// Sender/chat name for clean notification title (1.1.69).
  final String? sender;
  const WorkspaceCapture({this.userText, this.assistantText, this.sender});
}

class WorkspaceCaptureService {
  static const _maxChars = 8000;

  /// Providers whose background page may notify/record ONLY on
  /// a real unread-message signal (1.1.64). AI/tool sections
  /// (Flow, Grok, ChatGPT, ...) must NEVER notify arbitrary
  /// page-text changes — Aref's PC got toasts for a Rubika
  /// error page (15:02) and Flow country-availability text
  /// (15:08) on 2026-12-13. Background capture is therefore
  /// messenger/inbox-only; foreground capture (user inside
  /// the workspace, §1) is unchanged.
  static const messengerProviders = {
    'whatsapp',
    'telegram',
    'rubika',
    'instagram',
    'gmail',
    'outlook',
    'slack',
  };

  static bool isMessengerProvider(String? slug) =>
      slug != null && messengerProviders.contains(slug);

  /// Page chrome / system banner text that must NEVER be
  /// recorded as a message (1.1.65). Aref's PC WhatsApp agent
  /// page was full of scraped banners: «این پنجره را نبندید.
  /// پیام‌های شما در حال دانلود است.», "This file is executable
  /// and may harm your computer", call banners, menu labels —
  /// the generic text-block fallback saved them as agent
  /// replies. Messenger capture now reads real bubbles only
  /// (see _messengerCaptureJs); this filter is the second wall
  /// for every provider.
  static bool isJunkCaptureText(String text) {
    final t = text.trim();
    if (t.isEmpty) return true;
    return RegExp(
      r'این پنجره را نبندید|پیام‌های شما در حال دانلود|در حال دانلود است|'
      r'do not close this window|your messages are downloading|'
      r'this file is executable|may harm your computer|'
      r'تماس صوتی|تماس تصویری|voice and video calls|'
      r'ارسال سند|افزودن مخاطب|دعوت کردن از دوست|'
      r'send document|add contact|invite (a )?friend|'
      r'پیام‌ها رمزگذاری|messages are end-to-end encrypted|'
      r'برای ادامه|click to (learn|continue)|'
      r'مجاز کردن اعلان|turn on (desktop )?notifications|'
      r'get notified of new messages|اعلان پیام‌های جدید',
      caseSensitive: false,
    ).hasMatch(t);
  }

  /// Hashes of texts already saved this session, per agent —
  /// the in-memory half of the dedupe (the other half is the
  /// thread's last message, checked in [captureOnce]).
  static final Map<String, Set<int>> _savedHashes = {};

  static int _hash(String s) {
    // FNV-1a (stable across runs, unlike String.hashCode).
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  /// One JS read of the page. Returns the extracted texts (either
  /// may be null), or null when the page is not a chat, nothing
  /// was found, or the read failed. Never throws.
  static Future<WorkspaceCapture?> readPage(
      WebViewController controller, {String? providerSlug}) async {
    try {
      // Messenger pages: real message bubbles ONLY (1.1.65).
      // The generic fallback scraped WhatsApp banners/system
      // text as "agent replies" on Aref's PC.
      final js = isMessengerProvider(providerSlug)
          ? _messengerCaptureJs
          : _captureJs;
      final result = await controller
          .runJavaScriptReturningResult(js)
          .timeout(const Duration(seconds: 8));
      final raw = result.toString();
      if (raw.isEmpty || raw == 'null') return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      String? text(String key) {
        final v = decoded[key];
        if (v is! String) return null;
        final t = v.trim();
        return t.isEmpty ? null : t;
      }

      final user = text('user');
      final assistant = text('assistant');
      if (user == null && assistant == null) return null;
      return WorkspaceCapture(
          userText: user, assistantText: assistant, sender: text('sender'));
    } catch (_) {
      return null;
    }
  }

  /// Read the page once and save anything new to the agent's
  /// thread. Returns true when at least one message was saved.
  /// Silent on every failure path. A newly saved AGENT reply
  /// also raises a message notification (phone-shade model:
  /// it stays until the user reads it) — the user's own
  /// message never notifies.
  static Future<bool> captureOnce(
    WebViewController controller, {
    required String agentId,
    String? accountName,
    String? providerSlug,
    bool background = false,
  }) async {
    // Background: messenger/inbox providers only (1.1.64).
    if (background && !isMessengerProvider(providerSlug)) {
      return false;
    }
    try {
      final cap = await readPage(controller, providerSlug: providerSlug);
      if (cap == null) return false;
      // Role cross-check (generic fallback can mislabel the last
      // block when the AI has not replied yet: the last block is
      // then the user's own message, not a reply). If the
      // "assistant" text is already in the thread as a USER
      // message — or the "user" text as an AGENT message — drop
      // the mislabelled side instead of saving it under the wrong
      // role. The role-marked ChatGPT pass is exact, so this
      // only ever fires for the fallback.
      var userText = cap.userText;
      var assistantText = cap.assistantText;
      // Browser error/offline page (1.1.64): never record or
      // notify Chromium error copy as an agent reply (Rubika
      // error page notified on Aref's PC, 2026-12-13 15:02).
      if (assistantText != null && isBrowserErrorText(assistantText)) {
        assistantText = null;
      }
      if (userText != null && isBrowserErrorText(userText)) {
        userText = null;
      }
      if (assistantText != null && isJunkCaptureText(assistantText)) {
        assistantText = null;
      }
      if (userText != null && isJunkCaptureText(userText)) {
        userText = null;
      }
      if (userText == null && assistantText == null) return false;
      final store = ThreadStore();
      final recent = await store.messagesFor(agentId);
      final tail = recent.length > 3
          ? recent.sublist(recent.length - 3)
          : recent;
      final userTexts =
          tail.where((m) => m.role == 'user').map((m) => m.text.trim());
      final agentTexts =
          tail.where((m) => m.role == 'agent').map((m) => m.text.trim());
      if (assistantText != null &&
          userTexts.contains(assistantText.trim())) {
        assistantText = null;
      }
      if (userText != null && agentTexts.contains(userText.trim())) {
        userText = null;
      }
      var saved = false;
      // The user's own message ("حتی پیام من"): saved only when
      // it is not already the thread's last user message — the
      // normal send flow already saved it, so this is a no-op
      // there; it only fills the gap when the user typed + sent
      // directly on the site.
      if (userText != null) {
        saved |= await _saveNew(
          store,
          agentId: agentId,
          role: 'user',
          text: userText,
        );
      }
      if (assistantText != null) {
        final savedReply = await _saveNew(
          store,
          agentId: agentId,
          role: 'agent',
          text: assistantText,
        );
        saved |= savedReply;
        if (savedReply) {
          // A new reply arrived — notify, best-effort and
          // silent: a notification failure must never break
          // the capture. The body is an excerpt (300 chars),
          // the full reply lives in the thread.
          try {
            final excerpt = assistantText.trim();
            await NotificationService().add(AppNotification(
              id: newId('notif'),
              accountId: agentId,
              // Clean title (1.1.69): sender/chat only,
              // never account/provider junk name.
              accountName: (cap.sender ?? '').trim().isNotEmpty
                  ? cap.sender!.trim()
                  : ((accountName ?? '').trim().isEmpty
                      ? 'ایجنت'
                      : accountName!.trim()),
              body: excerpt.length > 300
                  ? '${excerpt.substring(0, 300)}…'
                  : excerpt,
              createdAt: DateTime.now(),
            ));
          } catch (_) {}
        }
      }
      return saved;
    } catch (_) {
      return false;
    }
  }

  /// Save [text] as [role] unless it is already in the thread:
  /// exact duplicate, or a streaming prefix of the last message
  /// with the same role (a reply still generating is captured
  /// again, fuller, on the next navigation — the fuller version
  /// REPLACES the partial one via [ThreadStore.replaceLastMessage]
  /// instead of appending a second copy).
  static Future<bool> _saveNew(
    ThreadStore store, {
    required String agentId,
    required String role,
    required String text,
  }) async {
    final trimmed =
        text.length > _maxChars ? text.substring(0, _maxChars) : text;
    final hashes = _savedHashes.putIfAbsent(agentId, () => <int>{});
    final h = _hash(trimmed);
    if (hashes.contains(h)) return false;
    final last = await store.lastMessage(agentId);
    if (last != null && last.role == role) {
      if (last.text.trim() == trimmed) return false;
      // We already hold the fuller version of this reply.
      if (last.text.startsWith(trimmed) && trimmed.length > 40) {
        return false;
      }
      // The new text continues the saved (partial) one: replace
      // it with the completed version.
      if (trimmed.startsWith(last.text.trim()) &&
          last.text.trim().length > 40) {
        await store.replaceLastMessage(
            agentId: agentId, role: role, text: trimmed);
        hashes.add(h);
        if (hashes.length > 100) hashes.remove(hashes.first);
        return true;
      }
    }
    await store.addMessage(agentId: agentId, role: role, text: trimmed);
    hashes.add(h);
    if (hashes.length > 100) hashes.remove(hashes.first);
    return true;
  }

  /// The one-time extraction script. Returns a JSON string
  /// `{"user": "...", "assistant": "..."}` (either may be null),
  /// or null when the page is not a chat or anything goes wrong.
  /// Messenger extraction (1.1.65): last incoming + last
  /// outgoing REAL message bubble, sender+time from
  /// data-pre-plain-text. No bubble = null (record nothing),
  /// never page/banner text.
  static const _messengerCaptureJs = r'''
(() => {
  try {
    var clean = function (s) { return (s || '').replace(/\s+/g, ' ').trim(); };
    // PROVEN incoming ONLY (1.1.69): outgoing markers
    // (data-id true_, message-out, is-out, tail-out) always
    // exclude; incoming requires data-id false_ /
    // message-in / is-in / tail-in. Own sent bubbles are
    // never captured/notified. No fallback.
    var cands = document.querySelectorAll(
      '#main [data-id], #main .message-in, #main .message-out, .message.is-in, .message.is-out, .bubble.is-in, .bubble.is-out');
    var row = null; var ownTexts = [];
    for (var i = 0; i < cands.length; i++) {
      var el = cands[i];
      var did = el.getAttribute('data-id') || '';
      var cls = (el.className && el.className.baseVal !== undefined)
        ? el.className.baseVal : (el.className || '');
      var isOut = did.indexOf('true_') === 0 ||
        /(^|\s)(message-out|is-out)(\s|$)/.test(cls) ||
        !!el.querySelector('[data-icon="tail-out"]');
      if (isOut) {
        var oe = el.querySelector(
          'span.selectable-text, .translatable-message, .message-text, .text-content');
        var ot = clean((oe && oe.innerText) || '');
        if (ot) ownTexts.push(ot);
        continue;
      }
      var isIn = did.indexOf('false_') === 0 ||
        /(^|\s)(message-in|is-in)(\s|$)/.test(cls) ||
        !!el.querySelector('[data-icon="tail-in"]');
      if (isIn) row = el;
    }
    if (!row) return null;
    var txtEl = row.querySelector(
      'span.selectable-text, .translatable-message, .message-text, .text-content');
    var txt = clean((txtEl && txtEl.innerText) || '');
    if (!txt) return null;
    // 1.1.73: captured "incoming" identical to ANY own
    // bubble is the user's own message — never capture /
    // notify it as a reply (all messenger webs).
    if (ownTexts.indexOf(txt) >= 0) return null;
    var pre = row.querySelector('[data-pre-plain-text]');
    var meta = pre ? clean(pre.getAttribute('data-pre-plain-text') || '') : '';
    var sender = '';
    var sm = meta.match(/^\[[^\]]*\]\s*([^:]+):/);
    if (sm) sender = sm[1].trim();
    if (!sender) {
      var hdr = document.querySelector('#main header span[title], #main header span[dir="auto"]');
      if (hdr) sender = clean(hdr.getAttribute('title') || hdr.innerText || '');
    }
    return JSON.stringify({user: null, assistant: txt, sender: sender || null});
  } catch (e) { return null; }
})()
''';

  static const _captureJs = r'''
(() => {
  try {
    // Never run on login / auth / settings / billing pages:
    // there is no chat to save there, and the composer guard
    // below would have nothing to protect anyway.
    var href = (location.href || '').toLowerCase();
    if (/login|signin|sign-in|signup|sign-up|\/auth|settings|pricing|billing|subscribe/.test(href)) return null;
    var clean = function (s) {
      return (s || '').replace(/\s+/g, ' ').trim();
    };
    // --- Site-specific pass (verified selectors) ---
    // ChatGPT marks every turn with data-message-author-role.
    var pickLast = function (sel) {
      var els = document.querySelectorAll(sel);
      if (!els.length) return null;
      var t = clean(els[els.length - 1].innerText || els[els.length - 1].textContent);
      return t ? t : null;
    };
    var user = pickLast('[data-message-author-role="user"]');
    var assistant = pickLast('[data-message-author-role="assistant"]');
    if (assistant) return JSON.stringify({user: user, assistant: assistant});
    // --- Generic fallback (Muse / Grok: no verified selectors) ---
    // Last substantial visible text blocks in the main chat area.
    // UI chrome is excluded: header/nav/footer/form (composer),
    // buttons, and anything hidden.
    var root = document.querySelector('main') || document.body;
    if (!root) return null;
    var inChrome = function (el) {
      var n = el;
      while (n && n !== root) {
        var tag = (n.tagName || '').toLowerCase();
        if (tag === 'header' || tag === 'nav' || tag === 'footer' || tag === 'form' || tag === 'button') return true;
        var role = (n.getAttribute && n.getAttribute('role')) || '';
        if (role === 'navigation' || role === 'banner' || role === 'contentinfo') return true;
        if (n.isContentEditable) return true;
        n = n.parentElement;
      }
      return false;
    };
    var blocks = [];
    var seen = {};
    var els = root.querySelectorAll('article, section, div, p, li');
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (inChrome(el)) continue;
      if (el.offsetParent === null) continue; // hidden
      var t = clean(el.innerText || el.textContent);
      if (t.length < 40 || t.length > 8000) continue;
      // Keep only the innermost substantial block: skip a block
      // that contains another substantial block (its child is
      // the real message; the parent is just a wrapper).
      var hasChild = false;
      var kids = el.querySelectorAll('article, section, div, p, li');
      for (var j = 0; j < kids.length; j++) {
        if (clean(kids[j].innerText || kids[j].textContent).length >= 40) { hasChild = true; break; }
      }
      if (hasChild) continue;
      if (seen[t]) continue;
      seen[t] = true;
      blocks.push(t);
    }
    if (!blocks.length) return null;
    // Last block = the AI's latest reply; the one before it =
    // the user's last message (when there are two).
    var a = blocks[blocks.length - 1];
    var u = blocks.length > 1 ? blocks[blocks.length - 2] : null;
    return JSON.stringify({user: u, assistant: a});
  } catch (e) { return null; }
})()
''';
}
