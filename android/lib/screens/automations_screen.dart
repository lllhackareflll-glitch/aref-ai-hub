import 'package:flutter/material.dart';
import '../widgets/loading_page.dart';

import '../models/account.dart';
import '../services/activity_service.dart';
import '../services/api_client.dart';
import '../services/license_service.dart';
import '../services/reminder_service.dart';
import '../services/settings_service.dart';
import '../services/trial_service.dart';
import 'geo_settings_screen.dart';
import 'license_screen.dart';
import 'purple_style.dart';
import 'settings_screen.dart';

/// Automations (MausBot-style triggers): the user's own reminders
/// (time-based, shown while the app is open) plus the real
/// built-in system automations of this app. There is no background
/// service and no agent ever runs on its own — a reminder is a
/// note to the user, shown at the right time.
class AutomationsScreen extends StatefulWidget {
  const AutomationsScreen({super.key});

  @override
  State<AutomationsScreen> createState() => _AutomationsScreenState();
}

class _AutomationsScreenState extends State<AutomationsScreen> {
  final _api = ApiClient();
  final _reminders = ReminderStore();
  final _settingsStore = AppSettingsStore();
  final _license = LicenseService();

  List<Reminder> _remindersList = [];
  List<AgentAccount> _accounts = [];
  AppSettings _settings = const AppSettings();
  bool _hasLicense = false;
  int _trialRemaining = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<Reminder> reminders = [];
    List<AgentAccount> accounts = [];
    AppSettings settings = const AppSettings();
    var hasLicense = false;
    var trialRemaining = 0;
    try {
      // Parallel (L18), each branch isolated; the license check
      // gets a 10s timeout (L17) so a hung platform channel
      // cannot hold the screen on its spinner.
      await Future.wait([
        () async {
          try {
            reminders = await _reminders.list();
          } catch (_) {}
        }(),
        () async {
          try {
            accounts = await _api.listAccounts();
          } catch (_) {}
        }(),
        () async {
          try {
            settings = await _settingsStore.load();
          } catch (_) {}
        }(),
        () async {
          try {
            hasLicense = await _license.hasValidLicense().timeout(
              const Duration(seconds: 10),
            );
          } catch (_) {}
        }(),
        () async {
          try {
            trialRemaining =
                await TrialService.trialRemainingSeconds();
          } catch (_) {}
        }(),
      ]);
    } finally {
      if (mounted) {
        setState(() {
          _remindersList = reminders;
          _accounts = accounts;
          _settings = settings;
          _hasLicense = hasLicense;
          _trialRemaining = trialRemaining;
          _loading = false;
        });
      }
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String _formatTime(DateTime t) {
    final y = t.year.toString();
    final m = t.month.toString().padLeft(2, '0');
    final d = t.day.toString().padLeft(2, '0');
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$y/$m/$d $hh:$mm';
  }

  String _agentName(String? agentId) {
    if (agentId == null) return '';
    for (final a in _accounts) {
      if (a.id == agentId) return a.displayName;
    }
    return '';
  }

  Future<void> _addOrEditReminder({Reminder? existing}) async {
    final titleController =
        TextEditingController(text: existing?.title ?? '');
    final messageController =
        TextEditingController(text: existing?.message ?? '');
    var when = existing?.time ??
        DateTime.now().add(const Duration(hours: 1));
    String? agentId = existing?.agentId;

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(existing == null
                ? 'افزودن یادآوری'
                : 'ویرایش یادآوری'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleController,
                    autofocus: existing == null,
                    decoration: const InputDecoration(
                      labelText: 'عنوان',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: messageController,
                    decoration: const InputDecoration(
                      labelText: 'پیام (اختیاری)',
                    ),
                    maxLines: 3,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _formatTime(when),
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(fontSize: 15),
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          final date = await showDatePicker(
                            context: context,
                            initialDate: when,
                            firstDate: DateTime.now(),
                            lastDate:
                                DateTime.now().add(const Duration(days: 365)),
                          );
                          if (date == null) return;
                          final time = await showTimePicker(
                            context: context,
                            initialTime: TimeOfDay.fromDateTime(when),
                          );
                          if (time == null) return;
                          setDialogState(() {
                            when = DateTime(
                              date.year,
                              date.month,
                              date.day,
                              time.hour,
                              time.minute,
                            );
                          });
                        },
                        child: const Text('تغییر زمان'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String?>(
                    value: agentId,
                    decoration: const InputDecoration(
                      labelText: 'ایجنت',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('بدون ایجنت'),
                      ),
                      for (final a in _accounts)
                        DropdownMenuItem<String?>(
                          value: a.id,
                          child: Text(a.displayName),
                        ),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => agentId = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(existing == null ? 'افزودن' : 'ذخیره'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    final title = titleController.text.trim();
    if (title.isEmpty) {
      _snack('عنوان یادآوری را وارد کنید.');
      return;
    }
    // ReminderStore has no update: an edit removes the old
    // reminder and adds the new one with the edited fields.
    if (existing != null) {
      await _reminders.delete(existing.id);
    }
    await _reminders.add(
      title: title,
      message: messageController.text.trim(),
      agentId: agentId,
      time: when,
    );
    await _load();
    _snack(existing == null
        ? 'یادآوری اضافه شد.'
        : 'یادآوری به‌روز شد.');
  }

  Future<void> _deleteReminder(Reminder r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف یادآوری؟'),
          content: Text('یادآوری «${r.title}» حذف شود؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _reminders.delete(r.id);
    await _load();
  }

  Widget _reminderRow(Reminder r) {
    final agentName = _agentName(r.agentId);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: PurpleStyle.glass(radius: 14),
      child: ListTile(
        leading: Checkbox(
          value: r.done,
          onChanged: (v) async {
            await _reminders.markDone(r.id, v ?? false);
            await _load();
          },
        ),
        title: Text(
          r.title,
          style: TextStyle(
            color: PurpleStyle.titleText,
            fontWeight: FontWeight.bold,
            decoration:
                r.done ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (r.message.isNotEmpty) Text(r.message),
            Text(
              '${_formatTime(r.time)} • ${persianRelativeTime(r.time)}'
              '${agentName.isEmpty ? '' : ' • $agentName'}',
              style: const TextStyle(color: PurpleStyle.labelText),
            ),
          ],
        ),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline,
              color: PurpleStyle.labelText),
          tooltip: 'حذف یادآوری',
          onPressed: () => _deleteReminder(r),
        ),
        onTap: () => _addOrEditReminder(existing: r),
      ),
    );
  }

  Widget _systemRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: PurpleStyle.glass(radius: 14),
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: PurpleStyle.accent.withOpacity(0.25),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: PurpleStyle.lavender, size: 20),
        ),
        title: Text(
          title,
          style: const TextStyle(
            color: PurpleStyle.titleText,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: PurpleStyle.labelText),
        ),
        trailing: const Icon(
          Icons.chevron_left,
          color: PurpleStyle.labelText,
        ),
        onTap: onTap,
      ),
    );
  }

  String get _trialSubtitle {
    if (_hasLicense) return 'لایسنس فعال است';
    if (_trialRemaining > 0) {
      return 'فعال: $_trialRemaining ثانیه مانده';
    }
    return 'دوره رایگان تمام شده است';
  }

  @override
  Widget build(BuildContext context) {
    final vpnLocked =
        _accounts.where((a) => a.requireVpn).length;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: PurpleStyle.bgTop,
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('خودکارسازی‌ها'),
          actions: [
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'افزودن یادآوری',
              onPressed: () => _addOrEditReminder(),
            ),
          ],
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: _loading
              ? const Center(child: TurkLoading())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    PurpleStyle.sectionHeader('یادآوری‌ها'),
                    const SizedBox(height: 12),
                    if (_remindersList.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 32, horizontal: 20),
                        decoration: PurpleStyle.glass(),
                        child: const Center(
                          child: Text(
                            'هنوز یادآوری‌ای نساخته‌اید.',
                            style:
                                TextStyle(color: PurpleStyle.labelText),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else
                      for (final r in _remindersList) _reminderRow(r),
                    const SizedBox(height: 20),
                    PurpleStyle.sectionHeader('خودکارسازی‌های سیستمی'),
                    const SizedBox(height: 12),
                    _systemRow(
                      icon: Icons.timer_outlined,
                      title: 'قفل دوره رایگان',
                      subtitle: _trialSubtitle,
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => LicenseScreen(
                              onActivated: () {
                                Navigator.pop(context);
                                _load();
                              },
                              onBack: () => Navigator.pop(context),
                            ),
                          ),
                        );
                        await _load();
                      },
                    ),
                    _systemRow(
                      icon: Icons.campaign_outlined,
                      title: 'اعلان‌های تبلیغاتی',
                      subtitle: _settings.showAnnouncements
                          ? 'فعال'
                          : 'خاموش',
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const SettingsScreen(
                              initialSection: 'features',
                            ),
                          ),
                        );
                        await _load();
                      },
                    ),
                    _systemRow(
                      icon: Icons.vpn_lock_outlined,
                      title: 'قفل فیلترشکن',
                      subtitle: '$vpnLocked حساب با قفل فعال',
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const _VpnLockedAccountsPage(),
                          ),
                        );
                        await _load();
                      },
                    ),
                    _systemRow(
                      icon: Icons.public_outlined,
                      title: 'بررسی آی‌پی',
                      subtitle: 'آی‌پی و کشور خروجی را بررسی کنید',
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const GeoSettingsScreen(),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: PurpleStyle.glass(),
                      child: const Text(
                        'یادآوری‌ها فقط وقتی برنامه باز است نمایش داده می‌شوند؛ سرویس پس‌زمینه وجود ندارد و هیچ ایجنتی خودکار اجرا نمی‌شود.',
                        style: TextStyle(color: PurpleStyle.labelText),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    PurpleStyle.developerCredit(),
                  ],
                ),
        ),
      ),
    );
  }
}

/// The accounts whose VPN kill switch is on, each with a switch
/// to turn it off again. Reached from Automations → قفل فیلترشکن.
class _VpnLockedAccountsPage extends StatefulWidget {
  const _VpnLockedAccountsPage();

  @override
  State<_VpnLockedAccountsPage> createState() =>
      _VpnLockedAccountsPageState();
}

class _VpnLockedAccountsPageState extends State<_VpnLockedAccountsPage> {
  final _api = ApiClient();
  List<AgentAccount> _accounts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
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

  @override
  Widget build(BuildContext context) {
    final locked = _accounts.where((a) => a.requireVpn).toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: PurpleStyle.bgTop,
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('حساب‌های با قفل فیلترشکن'),
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: _loading
              ? const Center(child: TurkLoading())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    const Text(
                      'این حساب‌ها فقط وقتی فیلترشکن وصل است باز می‌شوند. با خاموش کردن سوییچ، قفل آن حساب برداشته می‌شود.',
                      style: TextStyle(color: PurpleStyle.labelText),
                    ),
                    const SizedBox(height: 16),
                    if (locked.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 32, horizontal: 20),
                        decoration: PurpleStyle.glass(),
                        child: const Center(
                          child: Text(
                            'هیچ حسابی قفل فیلترشکن ندارد.',
                            style:
                                TextStyle(color: PurpleStyle.labelText),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else
                      for (final a in locked)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: PurpleStyle.glass(radius: 14),
                          child: SwitchListTile(
                            title: Text(
                              a.displayName,
                              style: const TextStyle(
                                color: PurpleStyle.titleText,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: const Text(
                              'فقط با فیلترشکن',
                              style: TextStyle(
                                  color: PurpleStyle.labelText),
                            ),
                            value: a.requireVpn,
                            onChanged: (v) async {
                              await _api.updateAccount(
                                a.copyWith(requireVpn: v),
                              );
                              await _load();
                            },
                          ),
                        ),
                    if (_accounts.isNotEmpty && locked.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: PurpleStyle.glass(),
                        child: const Text(
                          'قفل فیلترشکن برای هر حساب از تنظیمات آن حساب روشن می‌شود.',
                          style:
                              TextStyle(color: PurpleStyle.labelText),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    PurpleStyle.developerCredit(),
                  ],
                ),
        ),
      ),
    );
  }
}
