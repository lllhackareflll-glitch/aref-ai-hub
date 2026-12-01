import 'package:flutter/material.dart';

import '../models/account.dart';
import '../services/api_client.dart';
import '../services/notification_service.dart';
import '../services/trial_service.dart';
import 'agent_chat_screen.dart';
import 'license_screen.dart';
import 'purple_style.dart';

/// Message notifications — the phone-notification-shade page for
/// all connected apps. Every new reply captured from an app's
/// workspace lands here, grouped under that app, newest first.
/// Unread notifications NEVER disappear on their own: they stay
/// (even across restarts) until the user reads them — by opening
/// the account's chat, tapping the notification, or swiping it
/// away. Read ones move to the read section and can be cleared.
///
/// Sliding: each card is Dismissible (swipe left/right to mark
/// read, like dismissing a phone notification).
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<AppNotification> items = [];
    List<AgentAccount> accounts = [];
    try {
      items = await NotificationService().list();
    } catch (_) {}
    try {
      accounts = await _api.listAccounts();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _items = items;
      _accounts = {for (final a in accounts) a.id: a};
      _loading = false;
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
    await NotificationService().markRead(n.id);
    await _load();
  }

  Future<void> _open(AppNotification n) async {
    await NotificationService().markRead(n.id);
    // System notifications (e.g. "free plan ended", accountId
    // 'system') have no account chat — tapping one opens the
    // license screen so the user can get a license.
    if (n.accountId == TrialService.endedNotificationAccountId) {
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
    // marked read there too — refresh the list.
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
    final color = account != null
        ? Color(account.avatarColorValue)
        : PurpleStyle.accent;
    final letter = name.trim().isEmpty ? '؟' : name.trim()[0];
    return Dismissible(
      key: ValueKey(n.id),
      direction: DismissDirection.horizontal,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: PurpleStyle.okGreen.withOpacity(0.25),
          borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
        ),
        child: const Icon(Icons.check, color: PurpleStyle.okGreen),
      ),
      secondaryBackground: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: PurpleStyle.okGreen.withOpacity(0.25),
          borderRadius: BorderRadius.circular(PurpleStyle.cardRadius),
        ),
        child: const Icon(Icons.check, color: PurpleStyle.okGreen),
      ),
      onDismissed: (_) => _dismiss(n),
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
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Text(
                    letter,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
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
                  ],
                ),
              ),
            ],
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PurpleStyle.sectionHeader(title),
        const SizedBox(height: 12),
        for (final entry in byAccount.entries) ...[
          Row(
            children: [
              const Icon(Icons.apps,
                  color: PurpleStyle.labelText, size: 16),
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
            ? const Center(child: CircularProgressIndicator())
            : _items.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'اعلانی نیست — وقتی ایجنت‌ها جواب بدهند، پیامشان اینجا می‌آید و تا وقتی نخوانده‌اید نمی‌رود.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: PurpleStyle.labelText, fontSize: 14),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    children: [
                      if (unread.isNotEmpty) ...[
                        _group('خوانده‌نشده', unread),
                        const SizedBox(height: 12),
                      ],
                      if (read.isNotEmpty) _group('خوانده‌شده', read),
                    ],
                  ),
      ),
    );
  }
}
