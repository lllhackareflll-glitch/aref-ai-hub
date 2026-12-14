import 'dart:async';

import 'package:flutter/material.dart';

import '../council/screens/council_session_screen.dart';
import '../models/account.dart';
import '../services/api_client.dart';
import '../services/bg_sync_diagnostics.dart';
import '../services/notification_service.dart';
import '../widgets/loading_page.dart';
import '../services/os_notification_service.dart';
import '../services/trial_service.dart';
import '../widgets/service_avatar.dart';
import 'agent_chat_screen.dart';
import 'announcements_screen.dart';
import 'license_screen.dart';
import 'purple_style.dart';
import 'settings_screen.dart';

/// Message notifications — the phone-notification-shade page for
/// all connected apps. Every new reply captured from an app's
/// workspace lands here, grouped under that app, newest first.
///
/// NEW RULE (user order 2026-12-02 — replaces the build 0adaea0
/// rule): a notification VANISHES COMPLETELY after 1 minute
/// OR after being read.
///   * System/council entries (accountId 'system' / 'council'):
///     auto-deleted 1 minute after creation, even unread — the
///     purge runs on every load of this page ([_load]) AND every
///     30 seconds while the page stays open ([_purgeTimer]), so
///     an expired entry vanishes even without a refresh.
///   * Agent-reply entries: stay until read, and reading one
///     (tap, swipe, or opening that account's chat) DELETES it.
///   * License-expiring and backup entries (accountId 'license' /
///     'backup', Item 5): stay until read like agent replies —
///     the 1-minute rule covers system/council only.
/// There is no "read" section anymore in practice — nothing is
/// kept as read; the read grouping below only survives for
/// legacy entries stored with read=true before the rule change.
///
/// ITEM 5 (2026-12-04): each entry also appears as an Android
/// system notification (same events, local only — see the help
/// card in [build] for the honest event list and limits), and
/// each card has inline actions: «پاسخ» opens the target chat /
/// session with the composer focused, «خوانده شد» deletes the
/// entry (same delete-on-read rule as tapping it).
///
/// Sliding: each card is Dismissible (swipe left/right to DELETE
/// the notification, like dismissing a phone notification).
/// Tapping: deletes the notification first, then routes — a
/// council notification (targetType 'council') opens that
/// council session room, a system one (e.g. free plan ended)
/// opens the license screen, any other opens the account chat.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _api = ApiClient();
  List<AppNotification> _items = [];
  Map<String, AgentAccount> _accounts = {};
  bool _loading = true;

  /// 1.1.74 (Aref 06:24): drawer/collapsible sections —
  /// tap a header to expand/collapse. Unread starts open,
  /// help/monitoring/read start closed.
  final Set<String> _expanded = {'خوانده‌نشده'};

  Widget _drawer(String key, String title, Widget child,
      {String? trailing}) {
    final open = _expanded.contains(key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() =>
              open ? _expanded.remove(key) : _expanded.add(key)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Icon(open ? Icons.expand_less : Icons.expand_more,
                    color: PurpleStyle.labelText, size: 20),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          color: PurpleStyle.titleText,
                          fontSize: 14,
                          fontWeight: FontWeight.bold)),
                ),
                if (trailing != null)
                  Text(trailing,
                      style: const TextStyle(
                          color: PurpleStyle.labelText, fontSize: 12)),
              ],
            ),
          ),
        ),
        if (open) child,
      ],
    );
  }

  /// Item 5: Android system notifications on/off + whether the
  /// OS permission is currently denied (drives the one-line hint
  /// with the settings shortcut). Loaded in [_load].
  bool _osEnabled = true;
  bool _osDenied = false;

  /// Purges expired system/council entries every 30 seconds
  /// while this page is open, so they vanish without a refresh.
  /// Cancelled in [dispose].
  Timer? _purgeTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _purgeTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _purgeTick(),
    );
  }

  @override
  void dispose() {
    _purgeTimer?.cancel();
    super.dispose();
  }

  /// One timer tick: drop expired system/council entries and
  /// refresh the list only when something actually changed, so
  /// the page does not rebuild every 30 seconds for nothing.
  Future<void> _purgeTick() async {
    if (!mounted) return;
    try {
      await NotificationService().purgeExpiredSystem();
    } catch (_) {
      return;
    }
    List<AppNotification> items;
    try {
      items = await NotificationService().list();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final before = _items.map((n) => n.id).toSet();
    final after = items.map((n) => n.id).toSet();
    if (before.length == after.length && before.containsAll(after)) {
      return;
    }
    setState(() => _items = items);
  }

  Future<void> _load() async {
    List<AppNotification> items = [];
    List<AgentAccount> accounts = [];
    try {
      // New rule 2026-12-02: drop system/council entries older
      // than 1 minute before showing the list. While the page
      // stays open, the 30-second [_purgeTimer] does the same
      // without a refresh.
      await NotificationService().purgeExpiredSystem();
    } catch (_) {}
    try {
      items = await NotificationService().list();
    } catch (_) {}
    try {
      accounts = await _api.listAccounts();
    } catch (_) {}
    // Item 5: OS notification toggle + denied state (best-effort;
    // a failure just leaves the defaults on screen).
    var osEnabled = true;
    var osDenied = false;
    try {
      osEnabled = await OsNotificationService.isEnabled;
      osDenied = await OsNotificationService.isPermissionDenied;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _items = items;
      _accounts = {for (final a in accounts) a.id: a};
      _loading = false;
      _osEnabled = osEnabled;
      _osDenied = osDenied;
    });
  }

  Future<void> _markAllRead() async {
    await NotificationService().markAllRead();
    await _load();
  }

  Future<void> _clearRead() async {
    await NotificationService().clearRead();
    await _load();
  }

  Future<void> _dismiss(AppNotification n) async {
    // New rule 2026-12-02: swiping a notification DELETES it
    // completely (markRead now deletes — see NotificationService).
    await NotificationService().delete(n.id);
    await _load();
  }

  /// Item 5: «خوانده شد» — same delete-on-read rule as tapping
  /// the card (the entry vanishes completely, it is not kept as
  /// read). The OS notification is dismissed by the same delete
  /// via NotificationService's OS hook.
  Future<void> _markRead(AppNotification n) async {
    await NotificationService().delete(n.id);
    await _load();
  }

  /// Item 5: whether this entry has a composer to reply in —
  /// an account chat, or a council session room. License /
  /// announcement / backup / system entries have no reply
  /// action (there is nothing to reply to).
  bool _canReply(AppNotification n) =>
      (n.targetType == 'council' && n.targetId != null) ||
      (n.accountId != 'system' &&
          n.accountId != 'license' &&
          n.accountId != 'backup');

  /// Item 5: «پاسخ» — open the target with the reply composer
  /// focused. The notification itself is NOT deleted here: it
  /// is deleted when the chat is actually opened (opening a chat
  /// reads it), exactly like tapping the card.
  Future<void> _reply(AppNotification n) async {
    if (n.targetType == 'council' && n.targetId != null) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CouncilSessionScreen(
            sessionId: n.targetId!,
            focusComposer: true,
          ),
        ),
      );
      await _load();
      return;
    }
    final account = _accounts[n.accountId];
    if (account == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('این حساب دیگر وجود ندارد.')),
        );
      }
      await _load();
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AgentChatScreen(
          account: account,
          focusComposer: true,
        ),
      ),
    );
    await _load();
  }

  Future<void> _open(AppNotification n) async {
    // New rule 2026-12-02: reading a notification DELETES it
    // completely — delete first, then route to its destination.
    await NotificationService().delete(n.id);
    // Council notifications (e.g. "council session ended",
    // targetType 'council', targetId = session id) open that
    // session's room instead of an account chat.
    if (n.targetType == 'council' && n.targetId != null) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) =>
                CouncilSessionScreen(sessionId: n.targetId!)),
      );
      await _load();
      return;
    }
    // Item 5: an announcement opens the announcements screen.
    // Checked BEFORE the license/system branch below: a fresh
    // announcement uses accountId 'system' (like the trial-ended
    // entry), so the license catch-all would swallow it.
    if (n.targetType == 'announcement') {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const AnnouncementsScreen()),
      );
      await _load();
      return;
    }
    // System notifications (e.g. "free plan ended", accountId
    // 'system') have no account chat — tapping one opens the
    // license screen so the user can get a license. Item 5: the
    // same holds for license-expiring entries (accountId
    // 'license' / targetType 'license').
    if (n.targetType == 'license' ||
        n.accountId == 'license' ||
        n.accountId == TrialService.endedNotificationAccountId) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => LicenseScreen(onActivated: () async {
                  await _load();
                })),
      );
      await _load();
      return;
    }
    // Item 5: a backup done/failed entry opens settings, where
    // backup / restore lives.
    if (n.targetType == 'confirmation' ||
        n.targetType == 'backup' ||
        n.accountId == 'backup') {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SettingsScreen()),
      );
      await _load();
      return;
    }
    final account = _accounts[n.accountId];
    if (account == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('این حساب دیگر وجود ندارد.')),
        );
      }
      await _load();
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => AgentChatScreen(account: account)),
    );
    // Back from the chat: the account's notifications were
    // deleted there too (opening the chat reads them) — refresh.
    await _load();
  }

  String _timeAgo(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'همین حالا';
    if (d.inMinutes < 60) return '${d.inMinutes} دقیقه پیش';
    if (d.inHours < 24) return '${d.inHours} ساعت پیش';
    if (d.inDays < 7) return '${d.inDays} روز پیش';
    return '${t.year}/${t.month.toString().padLeft(2, '0')}/${t.day.toString().padLeft(2, '0')}';
  }

  Widget _card(AppNotification n) {
    final account = _accounts[n.accountId];
    final name = account?.displayName ?? n.accountName;
    return Dismissible(
      key: ValueKey(n.id),
      direction: DismissDirection.horizontal,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.red.withOpacity(0.25),
          borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
        ),
        child: const Icon(Icons.delete, color: Colors.redAccent),
      ),
      secondaryBackground: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.red.withOpacity(0.25),
          borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
        ),
        child: const Icon(Icons.delete, color: Colors.redAccent),
      ),
      onDismissed: (_) => _dismiss(n),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
        borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
        onTap: () => _open(n),
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: PurpleStyle.glass(),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Brand avatar: the account's photo, else the
              // service logo / brand letter (see ServiceAvatar).
              // System entries (no account) get the generic
              // avatar for the notification's name.
              account != null
                  ? ServiceAvatar.forAccount(account, radius: 20)
                  : ServiceAvatar(
                      slug: 'generic', name: name, radius: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: TextStyle(
                              color: PurpleStyle.titleText,
                              fontSize: 14,
                              fontWeight: n.read
                                  ? FontWeight.normal
                                  : FontWeight.bold,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _timeAgo(n.createdAt),
                          style: const TextStyle(
                            color: PurpleStyle.labelText,
                            fontSize: 11,
                          ),
                        ),
                        if (!n.read) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 9,
                            height: 9,
                            decoration: const BoxDecoration(
                              color: PurpleStyle.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      n.body,
                      style: const TextStyle(
                        color: PurpleStyle.labelText,
                        fontSize: 13,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    // Item 5: inline actions — «پاسخ» opens the
                    // target with the composer focused (only
                    // where there is a composer), «خوانده شد»
                    // deletes the entry, same as tapping it.
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (_canReply(n))
                          TextButton.icon(
                            onPressed: () => _reply(n),
                            icon: const Icon(Icons.reply, size: 16),
                            label: const Text('پاسخ',
                                style: TextStyle(fontSize: 12)),
                            style: TextButton.styleFrom(
                              foregroundColor: PurpleStyle.accent,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 0),
                              minimumSize: Size.zero,
                              tapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        TextButton.icon(
                          onPressed: () => _markRead(n),
                          icon: const Icon(Icons.done, size: 16),
                          label: const Text('خوانده شد',
                              style: TextStyle(fontSize: 12)),
                          style: TextButton.styleFrom(
                            foregroundColor: PurpleStyle.labelText,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 0),
                            minimumSize: Size.zero,
                            tapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Widget _group(String title, List<AppNotification> items) {
    // Grouped under each app: account name, then its messages.
    final byAccount = <String, List<AppNotification>>{};
    for (final n in items) {
      byAccount.putIfAbsent(n.accountId, () => []).add(n);
    }
    return _drawer(
      title,
      '$title (${items.length})',
      Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final entry in byAccount.entries) ...[
          Row(
            children: [
              // Brand avatar of the group (the account when there
              // is one, else the generic avatar).
              _accounts[entry.key] != null
                  ? ServiceAvatar.forAccount(_accounts[entry.key]!,
                      radius: 12)
                  : ServiceAvatar(
                      slug: 'generic',
                      name: entry.value.first.accountName,
                      radius: 12,
                    ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _accounts[entry.key]?.displayName ??
                      entry.value.first.accountName,
                  style: const TextStyle(
                    color: PurpleStyle.titleText,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '${entry.value.length}',
                style: const TextStyle(
                  color: PurpleStyle.labelText,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final n in entry.value) ...[
            _card(n),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 8),
        ],
      ],
      ),
    );
  }

  /// Item 5: the honest event list + hard limits, in Persian,
  /// plus the OS notification toggle and the one-line hint when
  /// the OS permission is denied (with a shortcut to settings).
  Widget _helpCard() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: PurpleStyle.glass(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'اعلان‌ها از کجا می‌آیند؟',
              style: TextStyle(
                color: PurpleStyle.titleText,
                fontSize: 13,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '• پاسخ ایجنت‌ها — وقتی در فضای کاری ثبت می‌شود\n'
              '• پایان جلسه شورا\n'
              '• اعلان‌های ربات — فقط ۱ دقیقه؛ بعد از آن دیگر خبر نمی‌رسد\n'
              '• نزدیک‌شدن پایان لایسنس و نتیجه پشتیبان‌گیری',
              style: TextStyle(color: PurpleStyle.labelText, fontSize: 12),
            ),
            const SizedBox(height: 6),
            const Text(
              'محدودیت: از Muse و ChatGPT و Grok اعلان زنده نمی‌رسد — آن‌ها راهی برای خبر دادن پیام جدید ندارند و برنامه هم در پس‌زمینه سایت‌ها را زیر نظر نمی‌گیرد. اعلان سیستم فقط برای رویدادهایی می‌آید که خود برنامه موقع اجرا می‌سازد.',
              style: TextStyle(color: PurpleStyle.labelText, fontSize: 12),
            ),
            const SizedBox(height: 6),
            const Text(
              'برای آمدن اعلان وقتی برنامه بسته است: در تنظیمات گوشی، TurkBot را از بهینه‌سازی باتری معاف کنید و «شروع خودکار» (Autostart) آن را روشن کنید (شیائومی/هواوی/سامسونگ). توقف اجباری (Force Stop) اعلان‌ها را تا باز کردن دوباره برنامه قطع می‌کند.',
              style: TextStyle(color: PurpleStyle.labelText, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'اعلان سیستمی (اندروید)',
                    style: TextStyle(
                      color: PurpleStyle.titleText,
                      fontSize: 13,
                    ),
                  ),
                ),
                Switch(
                  value: _osEnabled,
                  onChanged: (v) async {
                    await OsNotificationService.setEnabled(v);
                    if (mounted) setState(() => _osEnabled = v);
                  },
                ),
              ],
            ),
            if (_osDenied) ...[
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'دسترسی اعلان سیستم خاموش است — اعلان‌ها فقط داخل برنامه می‌آیند.',
                      style: TextStyle(
                        color: PurpleStyle.labelText,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        OsNotificationService.openSystemSettings(),
                    child: const Text('باز کردن تنظیمات',
                        style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unread = _items.where((n) => !n.read).toList();
    final read = _items.where((n) => n.read).toList();
    return Scaffold(
      backgroundColor: const Color(0xFF0A0618),
      appBar: AppBar(
        title: const Text('اعلان‌های پیام'),
        backgroundColor: const Color(0xFF1A0B2E),
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'بازگشت',
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          if (unread.isNotEmpty)
            TextButton(
              onPressed: _markAllRead,
              child: const Text('خواندن همه',
                  style: TextStyle(color: Colors.white)),
            ),
          if (read.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep),
              tooltip: 'پاک کردن خوانده‌شده‌ها',
              onPressed: _clearRead,
            ),
        ],
      ),
      body: Container(
        decoration:
            const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: _loading
            ? const LoadingPage(message: 'در حال بارگذاری اعلان‌ها…')
            : Column(
                children: [
                  _drawer('help', 'اعلان‌ها از کجا می‌آیند؟', _helpCard()),
                  // Visible monitoring status (1.1.70): if a
                  // message does not notify, this shows why
                  // (logged-out / conflict / last decision).
                  ValueListenableBuilder<List<BgAccountStatus>>(
                    valueListenable: BgSyncDiagnostics.statuses,
                    builder: (context, statuses, _) {
                      if (statuses.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        padding: const EdgeInsets.all(12),
                        decoration: PurpleStyle.glass(radius: 16),
                        child: _drawer(
                          'monitoring',
                          'وضعیت پایش پیام‌ها',
                          Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              for (final st in statuses)
                                Text(st.summaryFa,
                                    style: const TextStyle(
                                        color: PurpleStyle.labelText,
                                        fontSize: 12)),
                            ],
                          ),
                          trailing: '${statuses.length}',
                        ),
                      );
                    },
                  ),
                  Expanded(
                    child: _items.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'اعلانی نیست — وقتی ایجنت‌ها جواب بدهند، پیامشان اینجا می‌آید و با خواندنش به‌کلی محو می‌شود.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: PurpleStyle.labelText,
                                    fontSize: 14),
                              ),
                            ),
                          )
                        : ListView(
                            padding:
                                const EdgeInsets.fromLTRB(16, 12, 16, 16),
                            children: [
                              if (unread.isNotEmpty) ...[
                                _group('خوانده‌نشده', unread),
                                const SizedBox(height: 12),
                              ],
                              if (read.isNotEmpty)
                                _group('خوانده‌شده', read),
                            ],
                          ),
                  ),
                ],
              ),
      ),
    );
  }
}
