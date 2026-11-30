import 'package:flutter/material.dart';

import '../models/account.dart';
import '../services/activity_service.dart';
import '../services/api_client.dart';
import '../services/profile_browser_service.dart';
import '../services/provider_urls.dart';
import 'account_dialogs.dart';
import 'agent_chat_screen.dart';
import 'purple_style.dart';

/// The category a provider belongs to on the Apps page, for the
/// filter chips. 'other' (custom websites, API-only providers)
/// only shows under 'همه'.
String categoryFor(String slug) {
  final info = providerInfoFor(slug);
  if (info != null && info.kind == 'ai') return 'ai';
  switch (slug) {
    case 'telegram':
    case 'whatsapp':
    case 'rubika':
    case 'instagram':
      return 'messenger';
    case 'gmail':
    case 'drive':
    case 'docs':
    case 'sheets':
    case 'calendar':
    case 'notion':
    case 'outlook':
      return 'productivity';
    case 'github':
    case 'linear':
    case 'slack':
    case 'modelgo':
      return 'developer';
    default:
      return 'other';
  }
}

/// Apps page (MausBot-style): a search field and category chips at
/// the top, then a «متصل‌شده‌ها» section (one group per provider
/// that has at least one account, with Add / Open / Change /
/// Disconnect on every account) and a «پیشنهادشده برای شما»
/// section (every provider with zero accounts, each with a real
/// Connect button). Everything comes from the user's real accounts
/// and the provider catalog — no hardcoded accounts, no invented rows.
class AppsScreen extends StatefulWidget {
  const AppsScreen({super.key});

  @override
  State<AppsScreen> createState() => _AppsScreenState();
}

class _AppsScreenState extends State<AppsScreen> {
  final _api = ApiClient();
  final _activity = ActivityService();
  final _searchController = TextEditingController();

  List<AgentAccount> _accounts = [];
  bool _loading = true;
  String _query = '';
  String _category = 'all'; // all | ai | messenger | productivity | developer

  static const _chips = [
    ('all', 'همه'),
    ('ai', 'هوش مصنوعی'),
    ('messenger', 'پیام‌رسان'),
    ('productivity', 'بهره‌وری'),
    ('developer', 'توسعه‌دهنده'),
  ];

  static const _palette = [
    0xFF8B5CF6, // violet
    0xFF34D399, // green
    0xFF60A5FA, // blue
    0xFFF59E0B, // amber
    0xFF14B8A6, // teal
    0xFFF472B6, // pink
    0xFFF87171, // red
    0xFFA78BFA, // lavender
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    List<AgentAccount> accounts = [];
    try {
      accounts = await _api.listAccounts();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _accounts = accounts;
        _loading = false;
      });
    }
  }

  /// Deterministic colour for a provider slug (same palette idea
  /// as AgentAccount.avatarColorValue, hashed on the slug).
  static int _providerColor(String slug) {
    var h = 0;
    for (var i = 0; i < slug.length; i++) {
      h = (h * 31 + slug.codeUnitAt(i)) & 0x7fffffff;
    }
    return _palette[h % _palette.length];
  }

  /// First Latin letter of the provider label (Gmail → G); falls
  /// back to the slug's first letter for Persian labels.
  static String _providerLetter(ProviderInfo info) {
    for (final rune in info.label.runes) {
      final ch = String.fromCharCode(rune);
      if (RegExp(r'[A-Za-z]').hasMatch(ch)) return ch.toUpperCase();
    }
    return info.slug.isEmpty ? '؟' : info.slug[0].toUpperCase();
  }

  static String _statusText(String status) {
    switch (status) {
      case 'connected':
        return 'فعال';
      case 'expired':
        return 'منقضی';
      case 'paused':
        return 'متوقف';
      default:
        return 'نیاز به ورود'; // needs_login and anything else
    }
  }

  bool _matchesQuery(String text) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return text.toLowerCase().contains(q);
  }

  bool _categoryMatches(String slug) =>
      _category == 'all' || categoryFor(slug) == _category;

  /// Providers (catalog order) that have at least one account and
  /// match the search / chip filter.
  List<ProviderInfo> get _connectedProviders {
    final slugs = _accounts.map((a) => a.providerSlug).toSet();
    return providerCatalog.where((p) {
      if (!slugs.contains(p.slug)) return false;
      if (!_categoryMatches(p.slug)) return false;
      if (_matchesQuery(p.label) || _matchesQuery(p.slug)) return true;
      // The provider name does not match, but one of its accounts
      // might — the group still shows, with only matching rows.
      return _accounts.any((a) =>
          a.providerSlug == p.slug && _matchesQuery(a.displayName));
    }).toList();
  }

  /// Accounts of [slug] visible under the current search.
  List<AgentAccount> _accountsOf(String slug, ProviderInfo info) {
    final mine = _accounts.where((a) => a.providerSlug == slug).toList();
    if (_query.trim().isEmpty) return mine;
    if (_matchesQuery(info.label) || _matchesQuery(info.slug)) return mine;
    return mine.where((a) => _matchesQuery(a.displayName)).toList();
  }

  /// Providers with zero accounts, matching the search / chip
  /// filter (the «پیشنهادشده برای شما» section).
  List<ProviderInfo> get _suggestedProviders {
    final slugs = _accounts.map((a) => a.providerSlug).toSet();
    return [...appProviders, ...aiProviders].where((p) {
      if (slugs.contains(p.slug)) return false;
      if (!_categoryMatches(p.slug)) return false;
      return _matchesQuery(p.label) ||
          _matchesQuery(p.slug) ||
          _matchesQuery(p.description);
    }).toList();
  }

  Future<void> _addAccount(String slug) async {
    final created = await AccountDialogs.showAddAccount(
      context,
      initialProvider: slug,
    );
    if (created != null) await _load();
  }

  void _openAccount(AgentAccount account) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AgentChatScreen(
          account: account,
          onAccountChanged: _load,
        ),
      ),
    );
  }

  Future<void> _editAccount(AgentAccount account) async {
    final changed = await AccountDialogs.showEditAccount(context, account);
    if (changed) await _load();
  }

  /// Disconnect: confirm, delete the account, then delete its
  /// browser profile store (same flow as the dashboard's
  /// _deleteAccount — other accounts' profiles are untouched, and
  /// a busy profile is reported instead of claimed deleted).
  Future<void> _disconnect(AgentAccount account) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('قطع اتصال'),
          content: Text('اتصال «${account.displayName}» قطع شود؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('قطع اتصال'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _api.deleteAccount(account.id);
      await _activity.record('حساب حذف شد', account.displayName);
      final profile =
          await ProfileBrowserService.deleteProfile(account.profileName);
      await _load();
      if (mounted && !profile.deleted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'حساب حذف شد؛ داده‌های مرورگرش کامل پاک نشد (${profile.status}) و بعد از بستن کامل مرورگر باید دوباره پاک شود.',
            ),
          ),
        );
      }
    } catch (_) {
      // A storage failure used to leave the tap looking dead
      // (no feedback at all). Tell the user and let them retry.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('حذف حساب ناموفق بود. دوباره تلاش کنید.')),
        );
      }
    }
  }

  Widget _letterCircle(ProviderInfo info) {
    final color = Color(_providerColor(info.slug));
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: color.withOpacity(0.25),
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Text(
          _providerLetter(info),
          style: TextStyle(
            color: color,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _accountRow(AgentAccount account, ProviderInfo info) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: PurpleStyle.glass(radius: 16),
      child: ListTile(
        leading: _letterCircle(info),
        title: Text(
          account.displayName,
          style: const TextStyle(
            color: PurpleStyle.titleText,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Text(
          '${info.label} • ${_statusText(account.status)}',
          style: const TextStyle(color: PurpleStyle.labelText),
        ),
        trailing: PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert, color: PurpleStyle.labelText),
          tooltip: 'بیشتر',
          onSelected: (value) async {
            if (value == 'open') {
              _openAccount(account);
            } else if (value == 'edit') {
              await _editAccount(account);
            } else if (value == 'disconnect') {
              await _disconnect(account);
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: 'open',
              child: Text('باز کردن'),
            ),
            PopupMenuItem(
              value: 'edit',
              child: Text('تغییر'),
            ),
            PopupMenuItem(
              value: 'disconnect',
              child: Text('قطع اتصال'),
            ),
          ],
        ),
        onTap: () => _openAccount(account),
      ),
    );
  }

  Widget _suggestedRow(ProviderInfo info) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: PurpleStyle.glass(radius: 16),
      child: ListTile(
        leading: _letterCircle(info),
        title: Text(
          info.label,
          style: const TextStyle(
            color: PurpleStyle.titleText,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Text(
          info.description,
          style: const TextStyle(color: PurpleStyle.labelText),
        ),
        trailing: ElevatedButton(
          onPressed: () => _addAccount(info.slug),
          style: ElevatedButton.styleFrom(
            backgroundColor: PurpleStyle.warnAmber,
            foregroundColor: PurpleStyle.bgMid,
          ),
          child: const Text('اتصال'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connectedProviders;
    final suggested = _suggestedProviders;
    final nothingMatches = connected.isEmpty && suggested.isEmpty;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('اپ‌ها'),
          // Explicit back button (top of the page).
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: Column(
            children: [
              // Search — top of the page.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Container(
                  decoration: PurpleStyle.glass(radius: 16),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _query = v),
                    style: const TextStyle(color: PurpleStyle.titleText),
                    decoration: const InputDecoration(
                      hintText: 'جست‌وجوی اپ‌ها',
                      hintStyle: TextStyle(color: PurpleStyle.faintText),
                      prefixIcon:
                          Icon(Icons.search, color: PurpleStyle.labelText),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // Category chips — below the search, horizontal scroll.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    for (final c in _chips)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: ChoiceChip(
                          label: Text(c.$2),
                          selected: _category == c.$1,
                          onSelected: (_) =>
                              setState(() => _category = c.$1),
                          selectedColor: PurpleStyle.accent,
                          backgroundColor: Colors.white.withOpacity(0.07),
                          labelStyle: TextStyle(
                            color: _category == c.$1
                                ? Colors.white
                                : PurpleStyle.labelText,
                            fontWeight: _category == c.$1
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                          side: BorderSide(
                              color: Colors.white.withOpacity(0.10)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        children: [
                          PurpleStyle.sectionHeader('متصل‌شده‌ها'),
                          const SizedBox(height: 12),
                          if (_accounts.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                'هنوز حسابی متصل نشده است. از بخش «پیشنهادشده برای شما» یک اپ را متصل کنید.',
                                style: TextStyle(
                                    color: PurpleStyle.labelText),
                              ),
                            )
                          else if (connected.isEmpty && !nothingMatches)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                'با این فیلتر حساب متصلی نیست.',
                                style: TextStyle(
                                    color: PurpleStyle.labelText),
                              ),
                            )
                          else
                            for (final info in connected) ...[
                              PurpleStyle.sectionHeader(
                                info.label,
                                actionLabel: 'افزودن حساب',
                                onAction: () => _addAccount(info.slug),
                              ),
                              const SizedBox(height: 8),
                              for (final a in _accountsOf(info.slug, info))
                                _accountRow(a, info),
                              const SizedBox(height: 8),
                            ],
                          const SizedBox(height: 8),
                          PurpleStyle.sectionHeader('پیشنهادشده برای شما'),
                          const SizedBox(height: 12),
                          if (suggested.isEmpty)
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                nothingMatches
                                    ? 'با این جست‌وجو چیزی پیدا نشد.'
                                    : (_query.trim().isEmpty &&
                                            _category == 'all')
                                        ? 'همه اپ‌ها متصل شده‌اند.'
                                        : 'با این فیلتر اپ پیشنهادشده‌ای نیست.',
                                style: const TextStyle(
                                    color: PurpleStyle.labelText),
                              ),
                            )
                          else
                            for (final info in suggested)
                              _suggestedRow(info),
                          PurpleStyle.developerCredit(),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
