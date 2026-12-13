import 'package:flutter/material.dart';
import '../widgets/loading_page.dart';

import '../council/avatar_service.dart';
import '../models/account.dart';
import '../services/activity_service.dart';
import '../services/api_client.dart';
import '../services/app_icon_service.dart';
import '../services/profile_browser_service.dart';
import '../widgets/background_sync_host.dart';
import '../services/provider_urls.dart';
import '../widgets/agent_lock_gate.dart';
import '../widgets/service_avatar.dart';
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

  /// Custom icons for provider tiles with no account yet
  /// (slug → local image path, from [AppIconStore]). A
  /// connected account never reads this map — its own icon is
  /// [AgentAccount.customIconPath], so icons never leak between
  /// accounts of the same service.
  Map<String, String> _appIcons = {};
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
    Map<String, String> appIcons = {};
    try {
      accounts = await _api.listAccounts();
    } catch (_) {}
    try {
      appIcons = await AppIconStore().load();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _accounts = accounts;
        _appIcons = appIcons;
        _loading = false;
      });
    }
  }

  /// Picks a photo or animated GIF as the custom icon for a
  /// provider tile that has no account yet (the «پیشنهادشده»
  /// rows). Saved with [AvatarService] (max 5 MiB, copied into
  /// the app documents dir); the previous icon file for that
  /// provider is deleted by [AppIconStore.setIcon]. Removing
  /// the icon is the long-press on the same button (see
  /// [_suggestedRow]). The icon is per-provider only for the
  /// tile; accounts keep their own
  /// [AgentAccount.customIconPath].
  Future<void> _pickProviderIcon(ProviderInfo info) async {
    String? picked;
    try {
      picked = await AvatarService.pickAndSaveImage(
        prefix: 'app-icon-${info.slug}',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
      return;
    }
    if (picked == null || !mounted) return;
    await AppIconStore().setIcon(info.slug, picked);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('آیکون «${info.label}» عوض شد.')),
      );
    }
  }

  /// Removes a provider tile's custom icon (reference + file);
  /// the tile goes back to the brand logo.
  Future<void> _removeProviderIcon(ProviderInfo info) async {
    await AppIconStore().removeIcon(info.slug);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('آیکون «${info.label}» حذف شد.')),
      );
    }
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

  /// Disconnect (finding 49, wording only): the account STAYS —
  /// only its connection is cut (status → 'paused'). Deleting is
  /// the separate "حذف حساب" action below.
  Future<void> _disconnect(AgentAccount account) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('قطع اتصال'),
          content: Text(
              'اتصال «${account.displayName}» قطع شود؟ حساب می‌ماند، فقط اتصال قطع می‌شود.'),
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
      final saved =
          await _api.saveAccount(account.copyWith(status: 'paused'));
      if (!saved) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('قطع اتصال انجام نشد.')),
          );
        }
        return;
      }
      await _activity.record('اتصال قطع شد', account.displayName);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('اتصال «${account.displayName}» قطع شد.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('قطع اتصال ناموفق بود. دوباره تلاش کنید.')),
        );
      }
    }
  }

  /// Delete (finding 49, wording only): the account AND its data
  /// are removed. Distinct from "قطع اتصال" above, which keeps the
  /// account. Same flow as the dashboard's _deleteAccount — other
  /// accounts' profiles are untouched, and a busy profile is
  /// reported instead of claimed deleted.
  Future<void> _deleteAccount(AgentAccount account) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف حساب'),
          content: Text(
              '«${account.displayName}» و داده‌هایش حذف شود؟ حساب و داده‌هایش حذف می‌شود.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('حذف حساب'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _api.deleteAccount(account.id);
      // The account is gone, so its saved images must go too —
      // otherwise the profile photo / custom icon files would
      // sit orphaned in the documents dir forever.
      if (account.avatarPath != null) {
        await AvatarService.deleteAvatarFile(account.avatarPath!);
      }
      if (account.customIconPath != null) {
        await AvatarService.deleteAvatarFile(account.customIconPath!);
      }
      await _activity.record('حساب حذف شد', account.displayName);
      BackgroundSyncHost.closeAccount(account.id);
      await Future<void>.delayed(const Duration(seconds: 2));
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


  /// Folder-style grid tile (1.1.71): tap open, long-press
  /// info/options sheet (all info + lock/hide/edit/delete).
  Widget _accountTile(AgentAccount account, ProviderInfo info) {
    return InkWell(
      onTap: () => _openAccount(account),
      onLongPress: () => _showAccountInfo(account, info),
      onSecondaryTap: () => _showAccountInfo(account, info),
      child: Container(
        decoration: PurpleStyle.glass(radius: 20),
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ServiceAvatar.forAccount(account,
                radius: 26, preferCustomIcon: true),
            const SizedBox(height: 6),
            Text(account.displayName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: PurpleStyle.titleText,
                    fontSize: 11,
                    fontWeight: FontWeight.bold)),
            Text(_statusText(account.status),
                maxLines: 1,
                style: const TextStyle(
                    color: PurpleStyle.labelText, fontSize: 9)),
          ],
        ),
      ),
    );
  }

  Future<void> _showAccountInfo(
      AgentAccount account, ProviderInfo info) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: ServiceAvatar.forAccount(account,
                  radius: 22, preferCustomIcon: true),
              title: Text(account.displayName),
              subtitle: Text(
                  '${info.label} • ${_statusText(account.status)} • ${account.countryLabelFa}'),
            ),
            const Divider(),
            ListTile(
                leading: const Icon(Icons.open_in_browser),
                title: const Text('باز کردن'),
                onTap: () => Navigator.pop(context, 'open')),
            ListTile(
                leading: const Icon(Icons.lock),
                title: const Text('قفل کردن'),
                onTap: () => Navigator.pop(context, 'lock')),
            ListTile(
                leading: Icon(account.hidden
                    ? Icons.visibility
                    : Icons.visibility_off),
                title: Text(account.hidden ? 'نمایش دادن' : 'مخفی کردن'),
                onTap: () => Navigator.pop(context, 'hide')),
            ListTile(
                leading: const Icon(Icons.edit),
                title: const Text('تغییر'),
                onTap: () => Navigator.pop(context, 'edit')),
            ListTile(
                leading: Icon(account.status == 'paused'
                    ? Icons.play_circle
                    : Icons.stop_circle),
                title: Text(account.status == 'paused'
                    ? 'فعال کردن دوباره'
                    : 'متوقف کردن'),
                subtitle: const Text(
                    'متوقف = حذف از صفحه چت‌ها و خاموش شدن پایش پس‌زمینه'),
                onTap: () => Navigator.pop(context, 'stop')),
            ListTile(
                leading: const Icon(Icons.link_off),
                title: const Text('قطع اتصال'),
                onTap: () => Navigator.pop(context, 'disconnect')),
            ListTile(
                leading: const Icon(Icons.delete, color: Colors.red),
                title: const Text('حذف حساب'),
                onTap: () => Navigator.pop(context, 'delete')),
          ]),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'open':
        _openAccount(account);
      case 'lock':
        await showAgentPinDialog(context,
            accountId: account.id, accountName: account.displayName);
      case 'hide':
        await ApiClient()
            .saveAccount(account.copyWith(hidden: !account.hidden));
        await _load();
      case 'edit':
        await _editAccount(account);
      case 'stop':
        await ApiClient().saveAccount(account.copyWith(
            status:
                account.status == 'paused' ? 'connected' : 'paused'));
        await _load();
      case 'disconnect':
        await _disconnect(account);
      case 'delete':
        await _deleteAccount(account);
    }
  }

  Widget _suggestedTile(ProviderInfo info) {
    return InkWell(
      onTap: () => _addAccount(info.slug),
      onLongPress: () => _pickProviderIcon(info),
      child: Container(
        decoration: PurpleStyle.glass(radius: 20),
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ServiceAvatar.forProvider(info,
                radius: 26, customIconPath: _appIcons[info.slug]),
            const SizedBox(height: 6),
            Text(info.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: PurpleStyle.titleText,
                    fontSize: 11,
                    fontWeight: FontWeight.bold)),
            const Text('اتصال +',
                style: TextStyle(
                    color: PurpleStyle.warnAmber, fontSize: 10)),
          ],
        ),
      ),
    );
  }

  Widget _accountRow(AgentAccount account, ProviderInfo info) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: PurpleStyle.glass(radius: 16),
      child: ListTile(
        // App tile: the account's custom icon first (when one
        // is set — it overrides the brand logo for THIS account
        // only), then the profile photo, then the service's logo
        // on its brand colour, then its brand letter (see
        // ServiceAvatar with preferCustomIcon). The edit flow
        // (AccountDialogs.showEditAccount → «آیکون اپ») lets the
        // user pick the icon (photo or animated GIF); it is saved
        // on the account and survives restarts.
        leading: ServiceAvatar.forAccount(
          account,
          radius: 22,
          preferCustomIcon: true,
        ),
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
            } else if (value == 'lock') {
              await showAgentPinDialog(
                context,
                accountId: account.id,
                accountName: account.displayName,
              );
            } else if (value == 'edit') {
              await _editAccount(account);
            } else if (value == 'disconnect') {
              await _disconnect(account);
            } else if (value == 'delete') {
              await _deleteAccount(account);
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: 'open',
              child: Text('باز کردن'),
            ),
            PopupMenuItem(
              value: 'lock',
              child: Text('🔒 قفل کردن اپ'),
            ),
            PopupMenuItem(
              value: 'edit',
              child: Text('تغییر'),
            ),
            // Finding 49: the two actions are named distinctly,
            // with a subtitle each saying what really happens.
            PopupMenuItem(
              value: 'disconnect',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('قطع اتصال'),
                  Text(
                    'حساب می‌ماند، فقط اتصال قطع می‌شود',
                    style: TextStyle(color: Colors.grey, fontSize: 11),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('حذف حساب'),
                  Text(
                    'حساب و داده‌هایش حذف می‌شود',
                    style: TextStyle(color: Colors.grey, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
        onTap: () => _openAccount(account),
      ),
    );
  }

  Widget _suggestedRow(ProviderInfo info) {
    final hasCustomIcon = _appIcons[info.slug] != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: PurpleStyle.glass(radius: 16),
      child: ListTile(
        // Provider tile with no account yet: the custom icon
        // from AppIconStore (photo or animated GIF) overrides
        // the brand logo; without one the brand logo / letter
        // shows. Tap the image button to pick an icon, long-press
        // it to remove the icon again.
        leading: ServiceAvatar.forProvider(
          info,
          radius: 22,
          customIconPath: _appIcons[info.slug],
        ),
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
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: () => _pickProviderIcon(info),
              onLongPress:
                  hasCustomIcon ? () => _removeProviderIcon(info) : null,
              child: Tooltip(
                message: hasCustomIcon
                    ? 'تغییر آیکون اپ (نگه دارید تا حذف شود)'
                    : 'انتخاب آیکون اپ (عکس یا گیف)',
                child: const Icon(
                  Icons.image,
                  color: PurpleStyle.labelText,
                ),
              ),
            ),
            const SizedBox(width: 4),
            ElevatedButton(
              onPressed: () => _addAccount(info.slug),
              style: ElevatedButton.styleFrom(
                backgroundColor: PurpleStyle.warnAmber,
                foregroundColor: PurpleStyle.bgMid,
              ),
              child: const Text('اتصال'),
            ),
          ],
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
                    ? const Center(child: TurkLoading())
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
                            // Country grouping like home menu
                            // (Aref 19:34-19:35): آمریکا →
                            // وب‌ها/ایجنت‌های زیر آن.
                            for (final country in <String>{
                              for (final info in connected)
                                for (final a in _accountsOf(info.slug, info))
                                  a.countryLabelFa
                            }) ...[
                              PurpleStyle.sectionHeader('🌍 $country'),
                              const SizedBox(height: 8),
                              GridView.count(
                                crossAxisCount: 4,
                                shrinkWrap: true,
                                physics:
                                    const NeverScrollableScrollPhysics(),
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childAspectRatio: 0.82,
                                children: [
                                  for (final info in connected)
                                    for (final a in _accountsOf(
                                            info.slug, info)
                                        .where((a) =>
                                            a.countryLabelFa == country))
                                      _accountTile(a, info),
                                ],
                              ),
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
                            GridView.count(
                              crossAxisCount: 4,
                              shrinkWrap: true,
                              physics:
                                  const NeverScrollableScrollPhysics(),
                              mainAxisSpacing: 10,
                              crossAxisSpacing: 10,
                              childAspectRatio: 0.82,
                              children: [
                                for (final info in suggested)
                                  _suggestedTile(info),
                              ],
                            ),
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
