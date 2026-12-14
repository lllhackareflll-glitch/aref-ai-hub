import 'dart:convert';

import 'package:webview_all/webview_all.dart';

import 'notification_service.dart';
import 'own_sent_registry.dart';
import 'workspace_capture_service.dart';

/// Web Notification bridge (1.1.64).
///
/// Why: WhatsApp Web (and similar sites) only notify when the
/// browser grants the Notification permission. TurkBot has no
/// address bar, and the webview_all Windows plugin maps the
/// WebView2 "notifications" permission kind to NO Dart callback
/// (decision: none), so the permission was never granted and
/// WhatsApp Web showed «مجاز کردن اعلان‌ها — روی دکمه در کنار
/// نوار نشانی کلیک کنید» — a button that does not exist here.
/// Android WebView has no Notification API at all.
///
/// Fix: a document-start script replaces window.Notification
/// with a granted-permission shim. Sites see
/// Notification.permission === 'granted', requestPermission()
/// resolves 'granted', and every `new Notification(title, opts)`
/// is forwarded over the TurkBotNotify JS channel into
/// NotificationService, which records it in-app and mirrors it
/// to the OS (Android shade / Windows toast with sound).
/// navigator.permissions.query({name:'notifications'}) also
/// reports 'granted'.
class WebNotificationBridge {
  static const channelName = 'TurkBotNotify';

  /// Own-sent texts per account (1.1.72): secretary replies
  /// (and any app-sent message) registered here can never
  /// come back through the site-Notification bridge as an
  /// incoming notification — no self-send loop, any web.
  // 1.1.74: single shared persisted registry (see
  // OwnSentRegistry) — the old in-memory map here was
  // invisible to the probe paths and to
  // NotificationService.add, and died on view recreation.
  static void noteOwnSent(String accountId, String text) =>
      OwnSentRegistry.note(accountId, text);

  static bool isOwnSent(String accountId, String body) =>
      OwnSentRegistry.isOwn(accountId, body);

  /// Rule 1 (06:21): chat Aref is currently looking at,
  /// per account. Set by the foreground probe each tick,
  /// cleared on dispose / app pause. Site notifications
  /// for that exact chat are dropped while he is in it.
  static final Map<String, String> _openChat = {};
  static void setOpenChat(String accountId, String header) {
    final h = header.trim();
    if (h.isEmpty) {
      _openChat.remove(accountId);
    } else {
      _openChat[accountId] = h;
    }
  }

  static void clearOpenChat(String accountId) =>
      _openChat.remove(accountId);

  static bool isOpenChat(String accountId, String title) =>
      (_openChat[accountId] ?? '') == title.trim() &&
      title.trim().isNotEmpty;

  /// Bridge-level dedupe: same account+tag/title+body
  /// inside 2 minutes is one event (site may fire twice,
  /// foreground+background views of one session, etc.).
  static final Map<String, DateTime> _recent = {};
  static bool claimOnce(String key) {
    final now = DateTime.now();
    _recent.removeWhere(
        (_, at) => now.difference(at) > const Duration(seconds: 45));
    if (_recent.containsKey(key)) return false;
    _recent[key] = now;
    return true;
  }

  /// Document-start JS. Idempotent: safe to inject repeatedly.
  static const String js = r'''
(function () {
  if (window.__turkbotNotifyBridge) return;
  window.__turkbotNotifyBridge = true;
  function send(title, options) {
    try {
      var payload = JSON.stringify({
        title: String(title == null ? '' : title),
        body: options && options.body ? String(options.body) : '',
        tag: options && options.tag ? String(options.tag) : ''
      });
      if (window.TurkBotNotify && window.TurkBotNotify.postMessage) {
        window.TurkBotNotify.postMessage(payload);
      }
    } catch (e) {}
  }
  function TurkBotNotification(title, options) {
    this.title = String(title == null ? '' : title);
    this.body = options && options.body ? String(options.body) : '';
    this.tag = options && options.tag ? String(options.tag) : '';
    this.onclick = null;
    this.onclose = null;
    this.onerror = null;
    this.onshow = null;
    send(title, options);
    var self = this;
    setTimeout(function () { if (self.onshow) self.onshow(); }, 0);
  }
  TurkBotNotification.permission = 'granted';
  TurkBotNotification.maxActions = 0;
  TurkBotNotification.requestPermission = function (callback) {
    var p = Promise.resolve('granted');
    if (typeof callback === 'function') {
      p.then(function (r) { callback(r); });
    }
    return p;
  };
  TurkBotNotification.prototype.close = function () {
    if (this.onclose) this.onclose();
  };
  TurkBotNotification.prototype.addEventListener = function () {};
  TurkBotNotification.prototype.removeEventListener = function () {};
  TurkBotNotification.prototype.dispatchEvent = function () { return true; };
  try {
    Object.defineProperty(window, 'Notification', {
      value: TurkBotNotification,
      writable: true,
      configurable: true
    });
  } catch (e) {
    try { window.Notification = TurkBotNotification; } catch (e2) {}
  }
  // Service-worker style notifications (registration.showNotification)
  // route through the same bridge when a registration exists.
  try {
    if (navigator.serviceWorker &&
        navigator.serviceWorker.ready &&
        navigator.serviceWorker.ready.then) {
      navigator.serviceWorker.ready.then(function (reg) {
        if (reg && !reg.__turkbotPatched) {
          reg.__turkbotPatched = true;
          var orig = reg.showNotification;
          reg.showNotification = function (title, options) {
            send(title, options);
            return Promise.resolve();
          };
        }
      }).catch(function () {});
    }
  } catch (e) {}
  // 1.1.74 compose-time own-send capture: register the
  // typed text the moment Aref sends (Enter / send button),
  // BEFORE it syncs to the background view and can fire
  // there as a fake incoming (06:17 video, ~5s later).
  function composeText() {
    var el = document.activeElement;
    var box = null;
    if (el && (el.isContentEditable || el.tagName === 'TEXTAREA')) box = el;
    if (!box) {
      box = document.querySelector(
        '#main footer [contenteditable="true"], footer [contenteditable="true"], [data-testid="conversation-compose-box-input"]');
    }
    if (!box) return '';
    return String(box.innerText || box.value || '').trim();
  }
  function noteOwn() {
    var t = composeText();
    if (!t) return;
    try {
      if (window.TurkBotNotify && window.TurkBotNotify.postMessage) {
        window.TurkBotNotify.postMessage(
          JSON.stringify({type: 'own', body: t}));
      }
    } catch (e) {}
  }
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Enter' && !e.shiftKey) noteOwn();
  }, true);
  document.addEventListener('click', function (e) {
    var b = e.target && e.target.closest
      ? e.target.closest('button, [role="button"], [data-testid="send"], [data-icon="send"]')
      : null;
    if (!b) return;
    var label = String(b.getAttribute('aria-label') || '') + ' ' +
      String(b.getAttribute('data-testid') || '') + ' ' +
      String(b.getAttribute('data-icon') || '');
    if (/send|ارسال/i.test(label)) noteOwn();
  }, true);
  // Permissions API: report notifications as granted.
  try {
    if (navigator.permissions && navigator.permissions.query) {
      var origQuery = navigator.permissions.query.bind(navigator.permissions);
      navigator.permissions.query = function (desc) {
        if (desc && desc.name === 'notifications') {
          return Promise.resolve({
            state: 'granted',
            status: 'granted',
            onchange: null,
            addEventListener: function () {},
            removeEventListener: function () {},
            dispatchEvent: function () { return true; }
          });
        }
        return origQuery(desc);
      };
    }
  } catch (e) {}
})();
''';

  /// Background-view variant (1.1.65): the hidden views sit
  /// ON-SCREEN behind an opaque cover (1.1.63), so
  /// document.visibilityState === 'visible' and WhatsApp
  /// treats the open chat as being watched: new messages are
  /// marked read instantly, no unread badge, and WhatsApp
  /// fires no Notification (it only notifies when hidden).
  /// Report hidden + unfocused in background views so the
  /// site behaves as it does in a background browser tab:
  /// unread accumulates and its Notification reaches the
  /// bridge. Foreground sections keep the plain shim.
  static const String jsBackground = r'''
(function () {
  try {
    Object.defineProperty(document, 'hidden',
      { get: function () { return true; }, configurable: true });
    Object.defineProperty(document, 'visibilityState',
      { get: function () { return 'hidden'; }, configurable: true });
    document.hasFocus = function () { return false; };
  } catch (e) {}
})();
''' + js;

  /// Register the JS channel on [controller] so shimmed web
  /// notifications land in the in-app notification centre and
  /// mirror to the OS. [accountId]/[accountName] identify the
  /// section the site belongs to.
  static Future<void> attach(
    WebViewController controller, {
    required String accountId,
    required String accountName,
  }) async {
    try {
      await controller.addJavaScriptChannel(
        channelName,
        onMessageReceived: (message) async {
          try {
            final decoded = jsonDecode(message.message);
            if (decoded is! Map) return;
            if (decoded['type'] == 'own') {
              noteOwnSent(
                  accountId, (decoded['body'] ?? '').toString());
              return;
            }
            final title = (decoded['title'] ?? '').toString().trim();
            final body = (decoded['body'] ?? '').toString().trim();
            // Clean ONLY (1.1.69): site Notification title
            // is the sender/chat, body is the message text.
            // No body = no message text = send nothing
            // (never a generic/account-name notification).
            if (body.isEmpty) return;
            // Rule 1: he is inside this chat looking at it.
            if (isOpenChat(accountId, title)) return;
            // Own-sent never returns as incoming (1.1.72).
            // 1.1.74 grace recheck: the own registration
            // (compose capture / foreground probe) can land
            // a beat after the background view fires.
            if (await OwnSentRegistry.isOwnPersisted(
                accountId, body)) {
              return;
            }
            await Future<void>.delayed(
                const Duration(milliseconds: 1500));
            if (isOwnSent(accountId, body)) return;
            final tag = (decoded['tag'] ?? '').toString().trim();
            if (!claimOnce('$accountId|${tag.isEmpty ? title : tag}|$body')) {
              return;
            }
            if (WorkspaceCaptureService.isJunkCaptureText(body) ||
                WorkspaceCaptureService.isJunkCaptureText(title)) {
              return;
            }
            await NotificationService().add(AppNotification(
              id: 'web-${DateTime.now().microsecondsSinceEpoch}',
              accountId: accountId,
              accountName: title.isEmpty ? accountName : title,
              body: body,
              createdAt: DateTime.now(),
            ));
          } catch (_) {}
        },
      );
    } catch (_) {}
  }
}
