import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/account.dart';
import '../models/conference.dart';
import '../services/agent_lock_service.dart';
import '../services/confirmation_service.dart';
import '../services/app_icon_service.dart';
import '../services/api_client.dart';
import '../services/department_service.dart';
import '../services/geo_spoof_service.dart';
import '../services/import_export_service.dart';
import '../services/license_service.dart';
import '../services/os_notification_service.dart';
import '../services/bg_sync_diagnostics.dart';
import '../widgets/background_sync_host.dart';
import '../services/profile_browser_service.dart';
import '../services/provider_urls.dart';
import '../services/remote_config_service.dart';
import '../services/reminder_service.dart';
import '../services/settings_service.dart';
import '../services/thread_service.dart';
import '../services/trial_service.dart';
import '../services/update_service.dart';
import '../services/vault_service.dart';
import '../widgets/agent_lock_gate.dart';
import '../widgets/editable_avatar.dart';
import '../widgets/service_avatar.dart';
import 'account_dialogs.dart';
import 'account_screen.dart';
import 'agent_chat_screen.dart';
import 'backup_screen.dart';
import 'departments_screen.dart';
import 'geo_settings_screen.dart';
import 'guide_screen.dart';
import 'license_screen.dart';
import 'support_screen.dart';
import 'purple_style.dart';

/// Drive folder where new TurkBot builds are published.
const _driveFolderUrl =
    'https://drive.google.com/drive/folders/1dYXH654oxIczS0KPu_49ryMP5gO7RCDf';

/// WebView2 Runtime download (Windows only).
const _webView2Url =
    'https://go.microsoft.com/fwlink/p/?LinkId=2124703';

class _Section {
  final String id;
  final String title;
  final IconData icon;

  /// Advanced sections are hidden in simple mode and only appear
  /// when Advanced mode is on — so the toggle visibly changes
  /// Settings instead of being just a button.
  final bool advanced;
  const _Section(this.id, this.title, this.icon, {this.advanced = false});
}

const _sections = <_Section>[
  _Section('general', 'تنظیمات عمومی', Icons.settings),
  _Section('locks', 'قفل و رمزها', Icons.lock),
  _Section('computer', 'این کامپیوتر', Icons.computer),
  _Section('devices', 'دستگاه‌ها', Icons.devices),
  _Section('ai', 'هوش مصنوعی', Icons.smart_toy),
  _Section('vault', 'صندوق', Icons.vpn_key, advanced: true),
  _Section('branding', 'برندینگ', Icons.palette),
  _Section('import-export', 'وارد و صادر کردن', Icons.import_export,
      advanced: true),
  _Section('features', 'امکانات', Icons.tune),
  _Section('account', 'حساب شما', Icons.person),
  _Section('plan', 'پلن و پرداخت', Icons.card_membership),
  _Section('app', 'این اپ', Icons.info),
  _Section('appearance', 'ظاهر', Icons.style),
];

String _sectionTitle(String id) {
  // On a phone this section is the phone section, not "This computer".
  if (id == 'computer' &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    return 'این گوشی';
  }
  for (final s in _sections) {
    if (s.id == id) return s.title;
  }
  return _sections.first.title;
}

/// Sidebar colours offered in Branding and Appearance.
const _sidebarColors = <int>[
  0xFF2B1752,
  0xFF1A0B2E,
  0xFF0F172A,
  0xFF7C3AED,
  0xFF0EA5E9,
  0xFF059669,
  0xFFB45309,
  0xFFBE185D,
];

/// MausBot-style settings: a section nav (General, This computer,
/// Devices, AI, Vault, Branding, Import & export, Features, Your
/// account, Plan & billing, This app, Appearance) with the
/// «حالت پیشرفته» switch pinned at the BOTTOM. Wide screens show
/// nav + content side by side; narrow screens show the nav list
/// and push each section full-screen.
class SettingsScreen extends StatefulWidget {
  final String? initialSection;
  const SettingsScreen({super.key, this.initialSection});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _settingsStore = AppSettingsStore();
  final _api = ApiClient();
  AppSettings settings = const AppSettings();
  final _regionController = TextEditingController();
  final _userNameController = TextEditingController();
  bool _loaded = false;

  String _selectedSection = 'general';

  /// Sections shown in the nav. Advanced sections (Vault,
  /// Import/Export) appear only when Advanced mode is on — so
  /// the toggle visibly changes Settings instead of being just
  /// a button. The section content itself is never deleted,
  /// only hidden.
  List<_Section> get _visibleSections => _sections
      .where((s) => !s.advanced || settings.advancedMode)
      .toList();

  List<AgentAccount> _accounts = [];
  bool _accountsLoaded = false;

  /// Per-provider custom app icons (Item 4): slug -> local
  /// image path from [AppIconStore]. Empty = brand logo.
  Map<String, String> _appIcons = {};
  bool _modelGoHasKey = false;

  List<VaultEntry> _vaultEntries = [];
  bool _vaultLoaded = false;

  GeoSpoofSettings _geo = const GeoSpoofSettings();
  String _deviceId = '';
  String _deviceModel = '';

  /// Mobile (Android/iOS) vs desktop (Windows): on a phone the
  /// "This computer" section is a phone section instead.
  bool get _isMobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  LicenseResult? _storedLicense;
  int _trialRemaining = 300;

  Map<String, String> _prices = LicenseService.licensePrices;
  bool _pricesOnline = false;

  int _accountsCount = 0;
  int _conferencesCount = 0;
  int _departmentsCount = 0;
  int _remindersCount = 0;
  int _threadsCount = 0;
  bool _countsLoaded = false;

  String _ioResult = '';

  @override
  void initState() {
    super.initState();
    _selectedSection = _sections.any((s) => s.id == widget.initialSection)
        ? widget.initialSection!
        : 'general';
    _load();
    if (widget.initialSection != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (MediaQuery.of(context).size.width < 700) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => _SettingsContentPage(
                parent: this,
                section: _selectedSection,
              ),
            ),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _regionController.dispose();
    _userNameController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // The 9 loads are independent, except _loadCounts: it needs
    // the account list, and running _loadAccounts + _loadCounts in
    // parallel used to fire listAccounts twice at once (L8 — two
    // simultaneous 3s dead-backend attempts). So _loadAccounts
    // runs first, then the rest in parallel with the loaded
    // accounts shared. Each branch is guarded so one failing
    // source cannot fail the whole load, and _loaded is ALWAYS set
    // in the finally — the Settings screen can never stay a
    // spinner forever.
    Future<void> guard(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {}
    }

    try {
      await guard(_loadAccounts);
      await Future.wait([
        guard(() async {
          settings = await _settingsStore.load();
          _regionController.text = settings.defaultRegion;
          _userNameController.text = settings.userName;
        }),
        guard(() async {
          _geo = await GeoSpoofStore().load();
        }),
        guard(() async {
          _deviceId = await LicenseService.deviceId();
        }),
        guard(() async {
          _deviceModel = await _loadDeviceModel();
        }),
        guard(() async {
          _appIcons = await AppIconStore().load();
        }),
        guard(_loadLicense),
        guard(_loadPrices),
        guard(_loadVault),
        guard(() => _loadCounts(_accounts)),
      ]);
    } finally {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _loadLicense() async {
    _storedLicense = await LicenseService().currentPlan();
    _trialRemaining = await TrialService.trialRemainingSeconds();
    if (mounted) setState(() {});
  }

  Future<void> _loadPrices() async {
    _prices = await RemoteConfigService.fetchPrices();
    _pricesOnline = RemoteConfigService.lastPricesOnline;
    if (mounted) setState(() {});
  }

  Future<void> _loadAccounts() async {
    try {
      _accounts = await _api.listAccounts();
      _modelGoHasKey = await VaultStore().hasKeyFor('modelgo');
    } finally {
      // The accounts section flag must always clear, or its
      // spinner (shown while !_accountsLoaded) never goes away.
      _accountsLoaded = true;
      if (mounted) setState(() {});
    }
  }

  Future<void> _loadVault() async {
    try {
      _vaultEntries = await VaultStore().list();
    } finally {
      // Same as _loadAccounts: the vault section spinner must
      // always clear, even if the vault read fails.
      _vaultLoaded = true;
      if (mounted) setState(() {});
    }
  }

  Future<void> _loadCounts(
      [List<AgentAccount>? sharedAccounts]) async {
    try {
      // Accounts are passed in from _load (L8): never list them
      // a second time here. The thread count comes from ONE bulk
      // read (E05) instead of N full thread-JSON reads.
      final accounts = sharedAccounts ?? await _api.listAccounts();
      final results = await Future.wait([
        _api.listConferences(),
        DepartmentStore().list(),
        ReminderStore().list(),
        ThreadStore().lastMessagesForAll(),
      ]);
      final conferences = results[0] as List<ConferenceRoom>;
      final departments = results[1] as List<Department>;
      final reminders = results[2] as List<Reminder>;
      final lasts = results[3] as Map<String, ChatMessage?>;
      var threads = 0;
      for (final a in accounts) {
        if (lasts[a.id] != null) threads++;
      }
      _accountsCount = accounts.length;
      _conferencesCount = conferences.length;
      _departmentsCount = departments.length;
      _remindersCount = reminders.length;
      _threadsCount = threads;
    } finally {
      // The counts section flag must always clear.
      _countsLoaded = true;
      if (mounted) setState(() {});
    }
  }

  /// The phone model shown in the device section (e.g. "Pixel 7").
  /// Empty on Windows (the section says "این کامپیوتر" there
  /// instead) and whenever the platform info is unavailable.
  Future<String> _loadDeviceModel() async {
    try {
      final info = DeviceInfoPlugin();
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = await info.androidInfo;
        final brand = android.brand.trim();
        final model = android.model.trim();
        if (model.isEmpty) return '';
        return brand.isEmpty ? model : '$brand $model';
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final ios = await info.iosInfo;
        return ios.model.trim();
      }
    } catch (_) {
      // Fall through to the generic label.
    }
    return '';
  }

  /// Saves [next]; returns false (and reverts the in-memory value)
  /// when the save throws, so the UI never shows a value that
  /// will revert after restart (D3). Callers show their success
  /// SnackBar only on true.
  Future<bool> _updateSettings(AppSettings next) async {
    final previous = settings;
    settings = next;
    try {
      // #46: save() now returns false instead of throwing on a
      // storage failure — check it so a failed save never shows
      // as a success.
      final ok = await _settingsStore.save(settings);
      if (!ok) throw Exception('ذخیره انجام نشد');
    } catch (e) {
      settings = previous;
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره تنظیمات انجام نشد: $e')),
        );
      }
      return false;
    }
    if (mounted) setState(() {});
    return true;
  }

  Future<void> _saveRegion() async {
    final region = _regionController.text.trim();
    if (region.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('منطقه را وارد کنید.')),
      );
      return;
    }
    final saved =
        await _updateSettings(settings.copyWith(defaultRegion: region));
    if (saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تنظیمات ذخیره شد.')),
      );
    }
  }

  Future<void> _saveUserName() async {
    final name = _userNameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نام را وارد کنید.')),
      );
      return;
    }
    final saved = await _updateSettings(settings.copyWith(userName: name));
    if (saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نام ذخیره شد.')),
      );
    }
  }

  Future<void> _deleteAllAccounts() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف همه حساب‌ها'),
        content: const Text('همه حساب‌های اضافه‌شده حذف شوند؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف همه'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final accounts = await _api.listAccounts();
    var deleted = 0;
    var failed = 0;
    final failedNames = <String>[];
    for (final a in accounts) {
      try {
        // Profile FIRST (same order as _ProviderAccountsScreen._delete,
        // D17): on profile-delete failure the account stays, so no
        // browser profile is orphaned and no account is lost.
        final profile =
            await ProfileBrowserService.deleteProfile(a.profileName);
        if (!profile.deleted) {
          failed++;
          failedNames.add('${a.displayName} (${profile.status})');
          continue;
        }
        await _api.deleteAccount(a.id);
        deleted++;
      } catch (e) {
        failed++;
        failedNames.add('${a.displayName}: $e');
      }
    }
    await _loadAccounts();
    await _loadCounts();
    if (!mounted) return;
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حسابی برای حذف نبود.')),
      );
    } else if (failed == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('همه حساب‌ها حذف شدند.')),
      );
    } else if (deleted == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'حذف حساب‌ها انجام نشد: ${failedNames.join('؛ ')}',
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$deleted حساب حذف شد؛ $failed حساب حذف نشد: ${failedNames.join('؛ ')}',
          ),
        ),
      );
    }
  }

  Future<void> _resetSettings() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('بازنشانی تنظیمات'),
        content: const Text(
            'مرورگر پیش‌فرض، منطقه و موقعیت جغرافیایی به حالت اولیه برگردند؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('بازنشانی'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    settings = const AppSettings();
    final saved = await _settingsStore.save(settings);
    if (!saved) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('بازنشانی تنظیمات ذخیره نشد — دوباره تلاش کنید.')),
        );
      }
      return;
    }
    final geoSavedReset = await GeoSpoofStore().save(const GeoSpoofSettings());
    if (!geoSavedReset) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'بازنشانی موقعیت جغرافیایی ذخیره نشد — دوباره تلاش کنید.')),
        );
      }
      return;
    }
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تنظیمات بازنشانی شد.')),
      );
    }
  }

  Future<void> _copyText(String text, String doneMessage) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(doneMessage)),
      );
    }
  }

  void _openLicense(VoidCallback refresh) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LicenseScreen(
          onActivated: () async {
            await _loadLicense();
            refresh();
            if (mounted) Navigator.of(context).pop();
          },
        ),
      ),
    );
  }

  Future<void> _pairDevice() async {
    if (_deviceId.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: _deviceId));
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('جفت کردن دستگاه جدید'),
        content: const Text(
          'شناسه این دستگاه کپی شد. آن را به ربات تلگرام یا به دستگاه دیگر بفرستید تا دستگاه جدید جفت شود؛ هر دستگاه لایسنس مخصوص خودش را می‌خواهد.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('باشه'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickSidebarImage(VoidCallback refresh) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null || path.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('انتخاب عکس انجام نشد.')),
        );
      }
      return;
    }
    await _updateSettings(settings.copyWith(sidebarImagePath: path));
    refresh();
  }

  String _licenseStatusText() {
    final lic = _storedLicense;
    if (lic != null && lic.valid && lic.expiry != null) {
      final e = lic.expiry!;
      final plan = lic.plan != null
          ? LicenseService.planDisplayName(lic.plan!)
          : 'لایسنس';
      return '$plan — تا ${e.year}/${e.month}/${e.day}';
    }
    if (lic != null && lic.expired && lic.expiry != null) {
      final e = lic.expiry!;
      return 'لایسنس منقضی شده (${e.year}/${e.month}/${e.day})';
    }
    if (_trialRemaining > 0) {
      final m = _trialRemaining ~/ 60;
      final s = _trialRemaining % 60;
      return 'دوره رایگان: ${m > 0 ? '$m دقیقه و ' : ''}$s ثانیه باقی مانده';
    }
    return 'بدون لایسنس — دوره رایگان تمام شده است';
  }

  String _trialText() {
    final lic = _storedLicense;
    if (lic != null && lic.valid) return 'لایسنس فعال است؛ دوره رایگان لازم نیست.';
    if (_trialRemaining > 0) {
      final m = _trialRemaining ~/ 60;
      final s = _trialRemaining % 60;
      return '${m > 0 ? '$m دقیقه و ' : ''}$s ثانیه باقی مانده';
    }
    return 'تمام شده است';
  }

  // ---------- shared widgets ----------

  ButtonStyle _primaryStyle() => ElevatedButton.styleFrom(
        backgroundColor: PurpleStyle.accent,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      );

  ButtonStyle _outlineStyle() => OutlinedButton.styleFrom(
        foregroundColor: PurpleStyle.lavender,
        side: BorderSide(color: PurpleStyle.lavender.withOpacity(0.6)),
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      );

  InputDecoration _fieldDecoration({required String label, String? hint}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: PurpleStyle.labelText),
        hintStyle: const TextStyle(color: PurpleStyle.faintText),
        filled: true,
        fillColor: Colors.white.withOpacity(0.08),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.2)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.2)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: PurpleStyle.lavender),
        ),
      );

  Widget _card(List<Widget> children) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: PurpleStyle.glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _title(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _note(String text) {
    return Text(
      text,
      style: const TextStyle(color: PurpleStyle.labelText, fontSize: 12),
    );
  }

  Widget _infoRow(String title, String value, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  value,
                  style: const TextStyle(
                    color: PurpleStyle.labelText,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _switchRow({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      title: Text(
        title,
        style: const TextStyle(color: Colors.white),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: const TextStyle(
                color: PurpleStyle.labelText,
                fontSize: 12,
              ),
            ),
      value: value,
      activeColor: PurpleStyle.accent,
      contentPadding: EdgeInsets.zero,
      onChanged: onChanged,
    );
  }

  Widget _navRow({
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      title: Text(
        title,
        style: const TextStyle(color: Colors.white),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: const TextStyle(
                color: PurpleStyle.labelText,
                fontSize: 12,
              ),
            ),
      trailing: const Icon(Icons.chevron_left, color: Colors.white54),
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
    );
  }

  Widget _advancedSwitch(VoidCallback refresh) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Colors.white10)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
      SwitchListTile(
        title: const Text(
          'حالت پیشرفته / آسان',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: const Text(
          'پیشرفته: همه بخش‌ها (وب‌ها، ایجنت‌ها، صندوق، وارد/صادر کردن، انتخاب مدل). آسان: فقط بخش‌های روزمره وب‌ها و ایجنت‌ها.',
          style: TextStyle(color: PurpleStyle.labelText, fontSize: 11),
        ),
        value: settings.advancedMode,
        activeColor: PurpleStyle.accent,
        onChanged: (v) async {
          await _updateSettings(settings.copyWith(advancedMode: v));
          // Turning advanced off while an advanced section is
          // open must not leave the content showing a hidden
          // section — fall back to General.
          if (!v) {
            final hidden = _sections
                .where((s) => s.advanced)
                .map((s) => s.id)
                .contains(_selectedSection);
            if (hidden) _selectedSection = 'general';
          }
          refresh();
        },
      ),
      SwitchListTile(
        title: const Text('سبک داشبورد جدید',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        subtitle: const Text(
            'روشن: صفحه اول داشبورد جدید. خاموش: سبک قدیمی (لیست ایجنت‌ها و وب‌ها).',
            style: TextStyle(color: PurpleStyle.labelText, fontSize: 11)),
        value: settings.dashboardStyleNew,
        activeColor: PurpleStyle.accent,
        onChanged: (v) async {
          await _updateSettings(settings.copyWith(dashboardStyleNew: v));
          refresh();
        },
      ),
      SwitchListTile(
        title: const Text('صفحه واسط ایجنت/فضای کاری',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        subtitle: const Text(
            'روشن: اول صفحه خلاصه و «باز کردن فضای کاری» می‌آید. خاموش: با زدن روی هر اپ/وب/ایجنت مستقیم داخل خودش می‌روی.',
            style: TextStyle(color: PurpleStyle.labelText, fontSize: 11)),
        value: settings.showIntermediatePage,
        activeColor: PurpleStyle.accent,
        onChanged: (v) async {
          await _updateSettings(settings.copyWith(showIntermediatePage: v));
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.restart_alt, color: Colors.redAccent),
        title: const Text('بازنشانی به صفر',
            style: TextStyle(color: Colors.white)),
        subtitle: const Text(
            'پاک کردن همه حساب‌ها و ورودها و شروع از اول',
            style: TextStyle(color: PurpleStyle.labelText, fontSize: 11)),
        onTap: _resetToZero,
      ),
        ],
      ),
    );
  }

  Future<void> _resetToZero() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('بازنشانی به صفر'),
          content: const Text(
              'همه حساب‌ها، ورودها و داده‌های داخل برنامه پاک می‌شود و از اول وارد می‌شوید. لایسنس خریداری‌شده از سرور برمی‌گردد. ادامه می‌دهید؟'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو')),
            ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('بازنشانی')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    const storage = FlutterSecureStorage();
    // Preserve device identity + license so paid plan restores.
    final keep = <String, String?>{};
    for (final k in [
      'turkbot_device_id',
      'turkbot_license_key',
      'turkbot_license_device_id',
      'turkbot_license_email',
      'turkbot_auto_license',
      'turkbot_last_server_time',
    ]) {
      keep[k] = await storage.read(key: k);
    }
    try {
      final accounts = await _api.listAccounts();
      for (final a in accounts) {
        await ProfileBrowserService.deleteProfile(a.profileName);
      }
    } catch (_) {}
    await storage.deleteAll();
    for (final e in keep.entries) {
      if (e.value != null) await storage.write(key: e.key, value: e.value);
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      await for (final e in Directory(dir.path).list()) {
        try {
          await e.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('بازنشانی شد — از اول وارد شوید.')),
    );
  }

  Widget _swatches(VoidCallback refresh) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: _sidebarColors.map((c) {
        final selected = settings.sidebarColor == c;
        return GestureDetector(
          onTap: () async {
            await _updateSettings(settings.copyWith(sidebarColor: c));
            refresh();
          },
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Color(c),
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(color: Colors.white, width: 3)
                  : Border.all(color: Colors.white.withOpacity(0.2)),
            ),
            child: selected
                ? const Icon(Icons.check, color: Colors.white, size: 20)
                : null,
          ),
        );
      }).toList(),
    );
  }

  String _fileName(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty ? path : parts.last;
  }

  // ---------- layout ----------

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 700) {
            return _buildWide();
          }
          return _buildNarrow();
        },
      ),
    );
  }

  Widget _buildWide() {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0618),
      appBar: AppBar(
        title: const Text('تنظیمات'),
        backgroundColor: const Color(0xFF1A0B2E),
        foregroundColor: Colors.white,
        // Explicit back button (top of the page): without it the
        // user has no visible way back to the messenger.
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'بازگشت',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Container(
        decoration: const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 260,
                    child: Column(
                      children: [
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            children: _visibleSections
                                .map((s) => _navTile(s, wide: true))
                                .toList(),
                          ),
                        ),
                        SafeArea(
                          top: false,
                          child: _advancedSwitch(() => setState(() {})),
                        ),
                      ],
                    ),
                  ),
                  Container(width: 1, color: Colors.white10),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: _sectionContent(
                        _selectedSection,
                        refresh: () => setState(() {}),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildNarrow() {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0618),
      appBar: AppBar(
        title: const Text('تنظیمات'),
        backgroundColor: const Color(0xFF1A0B2E),
        foregroundColor: Colors.white,
        // Explicit back button (top of the page).
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'بازگشت',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: _advancedSwitch(() => setState(() {})),
      ),
      body: Container(
        decoration: const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children:
                    _visibleSections.map((s) => _navTile(s, wide: false)).toList(),
              ),
      ),
    );
  }

  Widget _navTile(_Section s, {required bool wide}) {
    return ListTile(
      leading: Icon(
        s.id == 'computer' && _isMobile ? Icons.phone_android : s.icon,
        color: _selectedSection == s.id && wide
            ? PurpleStyle.lavender
            : Colors.white70,
      ),
      title: Text(
        _sectionTitle(s.id),
        style: TextStyle(
          color: Colors.white,
          fontWeight: _selectedSection == s.id && wide
              ? FontWeight.bold
              : FontWeight.normal,
        ),
      ),
      selected: wide && _selectedSection == s.id,
      selectedTileColor: Colors.white.withOpacity(0.08),
      onTap: () {
        if (wide) {
          setState(() => _selectedSection = s.id);
        } else {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => _SettingsContentPage(
                parent: this,
                section: s.id,
              ),
            ),
          );
        }
      },
    );
  }

  // ---------- sections ----------

  Widget _sectionContent(String id, {required VoidCallback refresh}) {
    if (!_loaded) {
      return const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    switch (id) {
      case 'general':
        return _generalSection(refresh);
      case 'locks':
        return _locksSection(refresh);
      case 'computer':
        return _computerSection();
      case 'devices':
        return _devicesSection();
      case 'ai':
        return _aiSection(refresh);
      case 'vault':
        return _vaultSection(refresh);
      case 'branding':
        return _brandingSection(refresh);
      case 'import-export':
        return _importExportSection(refresh);
      case 'features':
        return _featuresSection(refresh);
      case 'account':
        return _accountSection(refresh);
      case 'plan':
        return _planSection(refresh);
      case 'app':
        return _appSection(refresh);
      case 'appearance':
        return _appearanceSection(refresh);
      default:
        return _generalSection(refresh);
    }
  }


  /// قفل و رمزها: app password + separate PIN for every
  /// section and every app/agent, each with its own security
  /// question for recovery.
  Widget _locksSection(VoidCallback refresh) {
    const sections = <(String, String)>[
      ('home', 'خانه'),
      ('council', 'شورای مشاوره هوش مصنوعی'),
      ('agents', 'ایجنت‌ها'),
      ('groups', 'گروه‌ها'),
      ('automations', 'خودکارسازی‌ها'),
      ('apps', 'اپ‌های متصل'),
      ('cloud', 'فضای ابری من'),
      ('guide', 'راهنمای TurkBot'),
      ('support', 'پشتیبانی'),
      ('notes', 'یادداشت‌ها'),
      ('settings', 'تنظیمات'),
    ];
    Widget lockTile(String lockId, String title) {
      return FutureBuilder<bool>(
        future: AgentLockService().hasPin(lockId),
        builder: (context, snap) {
          final has = snap.data ?? false;
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              has ? Icons.lock : Icons.lock_open,
              color: has ? PurpleStyle.accent : Colors.white54,
            ),
            title: Text(title,
                style: const TextStyle(color: Colors.white)),
            subtitle: Text(
              has
                  ? 'رمز فعال است — برای تغییر یا برداشتن بزن'
                  : 'رمز ندارد — برای گذاشتن رمز جدا بزن',
              style: const TextStyle(
                  color: PurpleStyle.labelText, fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_left,
                color: Colors.white54),
            onTap: () async {
              await showAgentPinDialog(
                context,
                accountId: lockId,
                accountName: title,
              );
              refresh();
            },
          );
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _title('رمز برنامه'),
          _note(
              'رمز برنامه در اولین ورود ساخته می‌شود و هر بار که برنامه باز شود خواسته می‌شود. اگر فراموشش کردی، با جواب سؤال امنیتی همان لحظه رمز جدید می‌گذاری.'),
          lockTile(AgentLockService.appLockId, 'رمز برنامه'),
        ]),
        _card([
          _title('رمز جدا برای هر بخش'),
          _note(
              'هر بخش می‌تواند رمز ۴ رقمی جدا و سؤال امنیتی جدا داشته باشد؛ بدون رمز آن بخش باز نمی‌شود.'),
          for (final (id, title) in sections)
            lockTile(AgentLockService.sectionId(id), title),
        ]),
        _card([
          _title('رمز جدا برای هر اپ / ایجنت'),
          _note(
              'هر اپ و ایجنت هم رمز جدا دارد؛ همان رمز از منوی خود ایجنت هم قابل تنظیم است.'),
          if (_accounts.isEmpty)
            _note('هنوز اپ یا ایجنتی اضافه نشده است.'),
          for (final a in _accounts)
            lockTile(a.id, a.displayName),
        ]),
      ],
    );
  }

  Widget _generalSection(VoidCallback refresh) {
    final provider = aiProviders.any((p) => p.slug == settings.defaultProvider)
        ? settings.defaultProvider
        : 'muse';
    final providerInfo = providerInfoFor(provider) ?? aiProviders.first;
    final models = providerInfo.models;
    final modelValue = settings.defaultModel != null &&
            models.contains(settings.defaultModel)
        ? settings.defaultModel!
        : 'auto';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _title('مرورگر خارجی پیش‌فرض'),
          _note(
            'مرورگر اصلی داخل خود اپ است و هر حساب پروفایل جداگانه خودش را دارد. این گزینه فقط برای دکمه «باز کردن در مرورگر خارجی» استفاده می‌شود؛ مرورگر خارجی ورود خودش را دارد و اپ روی آن کنترلی ندارد.',
          ),
          _browserRadio(
            'chrome',
            'کروم (خارجی)',
            'روی گوشی تب کروم، روی کامپیوتر مرورگر سیستم با پروفایل کروم مخصوص همان حساب.',
            refresh,
          ),
          _browserRadio(
            'firefox',
            'فایرفاکس (خارجی)',
            'فایرفاکس ورود خودش را نگه می‌دارد؛ روی گوشی با Intent باز می‌شود.',
            refresh,
          ),
          if (defaultTargetPlatform == TargetPlatform.android)
            _browserRadio(
              'kiwi',
              'کیوی (افزونه‌دار، خارجی)',
              'مرورگر کیوی روی گوشی افزونه‌های واقعی کروم را نصب می‌کند. کروم گوشی خودش افزونه نمی‌گیرد. اگر کیوی نصب نباشد، با کروم باز می‌شود.',
              refresh,
            ),
        ]),
        _card([
          _title('منطقه پیش‌فرض'),
          TextField(
            controller: _regionController,
            textDirection: TextDirection.ltr,
            style: const TextStyle(color: Colors.white),
            decoration: _fieldDecoration(
              label: 'منطقه پیش‌فرض حساب‌های جدید',
              hint: 'US-TX',
            ),
          ),
        ]),
        _card([
          _title('پیش‌فرض ایجنت‌های جدید'),
          _note('ایجنت جدید با این ارائه‌دهنده و مدل ساخته می‌شود.'),
          const SizedBox(height: 8),
          DropdownButton<String>(
            value: provider,
            isExpanded: true,
            dropdownColor: const Color(0xFF2B1752),
            style: const TextStyle(color: Colors.white),
            items: aiProviders
                .map((p) => DropdownMenuItem<String>(
                      value: p.slug,
                      child: Text(p.label),
                    ))
                .toList(),
            onChanged: (v) async {
              if (v == null) return;
              await _updateSettings(
                settings.copyWith(defaultProvider: v, clearDefaultModel: true),
              );
              refresh();
            },
          ),
          const SizedBox(height: 8),
          DropdownButton<String>(
            value: modelValue,
            isExpanded: true,
            dropdownColor: const Color(0xFF2B1752),
            style: const TextStyle(color: Colors.white),
            items: [
              const DropdownMenuItem<String>(
                value: 'auto',
                child: Text('خودکار'),
              ),
              ...models.map((m) => DropdownMenuItem<String>(
                    value: m,
                    child: Text(m),
                  )),
            ],
            onChanged: (v) async {
              if (v == null) return;
              await _updateSettings(
                settings.copyWith(
                  defaultModel: v == 'auto' ? null : v,
                  clearDefaultModel: v == 'auto',
                ),
              );
              refresh();
            },
          ),
        ]),
        _card([
          _navRow(
            title: 'دپارتمان‌ها',
            subtitle: _departmentsCount == 0
                ? 'گروه‌بندی ایجنت‌ها در نوار کناری'
                : '$_departmentsCount دپارتمان — گروه‌بندی ایجنت‌ها',
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const DepartmentsScreen()),
              );
              // Reload the counts when coming back (a department
              // may have been added or deleted).
              await _loadCounts();
            },
          ),
        ]),
        _card([
          _infoRow('درباره', 'TurkBot نسخه 0.1.1 — مرکز چندحسابه هوش مصنوعی'),
        ]),
        PurpleStyle.developerCredit(),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _saveRegion,
          style: _primaryStyle(),
          child: const Text('ذخیره تنظیمات'),
        ),
      ],
    );
  }

  Widget _browserRadio(
    String value,
    String title,
    String subtitle,
    VoidCallback refresh,
  ) {
    return RadioListTile<String>(
      title: Text(title, style: const TextStyle(color: Colors.white)),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: PurpleStyle.labelText, fontSize: 12),
      ),
      value: value,
      groupValue: settings.browserChoice,
      activeColor: PurpleStyle.accent,
      contentPadding: EdgeInsets.zero,
      onChanged: (v) async {
        if (v == null) return;
        await _updateSettings(settings.copyWith(browserChoice: v));
        refresh();
      },
    );
  }

  Widget _computerSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _title(_isMobile ? 'این گوشی' : 'این کامپیوتر'),
          _infoRow(
            _isMobile ? 'مدل گوشی' : 'نام کامپیوتر',
            _isMobile
                ? (_deviceModel.isEmpty ? 'این گوشی' : _deviceModel)
                : 'این کامپیوتر',
          ),
          _infoRow(
            'شناسه دستگاه',
            _deviceId.isEmpty ? '—' : _deviceId,
            trailing: IconButton(
              icon: const Icon(Icons.copy, color: PurpleStyle.lavender),
              tooltip: 'کپی شناسه دستگاه',
              onPressed: _deviceId.isEmpty
                  ? null
                  : () => _copyText(_deviceId, 'شناسه دستگاه کپی شد.'),
            ),
          ),
          _infoRow(
            'سیستم‌عامل',
            '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
          ),
          if (Platform.isWindows)
            _infoRow(
              'مرورگر داخلی (WebView2)',
              'برای مرورگر داخلی ویندوز به WebView2 Runtime نیاز است.',
              trailing: TextButton(
                onPressed: () => launchUrl(
                  Uri.parse(_webView2Url),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('دانلود WebView2 Runtime'),
              ),
            )
          else
            _infoRow('مرورگر داخلی', 'مرورگر داخلی سیستم‌عامل'),
          _infoRow('لایسنس', _licenseStatusText()),
          _infoRow(
            'داده‌های ذخیره‌شده',
            _countsLoaded
                ? '$_accountsCount حساب، $_conferencesCount کنفرانس، '
                    '$_departmentsCount دپارتمان، $_remindersCount یادآور، '
                    '$_threadsCount گفت‌وگو'
                : '—',
          ),
        ]),
        _card([
          _navRow(
            title: 'موقعیت جغرافیایی (Geo Spoof)',
            subtitle: 'جعل موقعیت در مرورگر داخلی',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const GeoSettingsScreen()),
            ),
          ),
        ]),
        PurpleStyle.developerCredit(),
      ],
    );
  }

  Widget _devicesSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _title('این دستگاه'),
          _infoRow(
            'شناسه دستگاه',
            _deviceId.isEmpty ? '—' : _deviceId,
            trailing: IconButton(
              icon: const Icon(Icons.copy, color: PurpleStyle.lavender),
              tooltip: 'کپی شناسه دستگاه',
              onPressed: _deviceId.isEmpty
                  ? null
                  : () => _copyText(_deviceId, 'شناسه دستگاه کپی شد.'),
            ),
          ),
          _infoRow(
            'سیستم‌عامل',
            '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
          ),
          _infoRow('وضعیت', 'این دستگاه'),
          _infoRow('لایسنس', _licenseStatusText()),
        ]),
        _card([
          _note(
            'دستگاه‌های دیگری که جفت شوند اینجا نشان داده می‌شوند. فعلاً فقط همین دستگاه به برنامه وصل است.',
          ),
        ]),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _pairDevice,
          style: _primaryStyle(),
          child: const Text('جفت کردن دستگاه جدید'),
        ),
      ],
    );
  }

  // ---------- AI providers ----------

  Widget _aiSection(VoidCallback refresh) {
    if (!_accountsLoaded) {
      return const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title('ارائه‌دهنده‌های هوش مصنوعی'),
        for (final p in aiProviders) _providerRow(p, refresh),
        const SizedBox(height: 4),
        _card([
          _navRow(
            title: 'مدیریت حساب‌های هوش مصنوعی',
            subtitle: 'همه حساب‌ها بر اساس ارائه‌دهنده',
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const _ProviderAccountsScreen(),
                ),
              );
              await _loadAccounts();
              refresh();
            },
          ),
        ]),
      ],
    );
  }

  Widget _providerRow(ProviderInfo p, VoidCallback refresh) {
    final status = providerStatusFor(
      _accounts,
      p.slug,
      hasApiKey: p.slug == 'modelgo' ? _modelGoHasKey : false,
    );
    final canManage = status == 'ready' || status == 'needs_attention';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: PurpleStyle.glass(),
      child: ListTile(
        // Brand avatar: the service's logo on its brand colour,
        // else its brand letter (see ServiceAvatar).
        leading: ServiceAvatar.forProvider(
          p,
          radius: 20,
          customIconPath: _appIcons[p.slug],
        ),
        title: Text(
          p.label,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              p.description,
              style: const TextStyle(
                color: PurpleStyle.labelText,
                fontSize: 12,
              ),
            ),
            Text(
              providerStatusLabel(status),
              style: TextStyle(
                color: _statusColor(status),
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        isThreeLine: true,
        trailing: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _statusChip(status),
            const SizedBox(height: 6),
            SizedBox(
              height: 30,
              child: ElevatedButton(
                onPressed: () => canManage
                    ? _showProviderSheet(p, refresh)
                    : _setupProvider(p, refresh),
                style: ElevatedButton.styleFrom(
                  backgroundColor: PurpleStyle.accent,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                child: Text(canManage ? 'مدیریت' : 'راه‌اندازی'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'ready':
        return PurpleStyle.okGreen;
      case 'needs_attention':
        return PurpleStyle.warnAmber;
      default:
        return PurpleStyle.offGrey;
    }
  }

  Widget _statusChip(String status) {
    final c = _statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withOpacity(0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.withOpacity(0.5)),
      ),
      child: Text(
        providerStatusLabel(status),
        style: TextStyle(
          color: c,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Future<void> _setupProvider(ProviderInfo p, VoidCallback refresh) async {
    if (p.slug == 'modelgo') {
      final added = await _showAddApiKeyDialog(initialName: 'ModelGo');
      if (added) {
        await _loadVault();
        await _loadAccounts();
        refresh();
      }
      return;
    }
    final created = await AccountDialogs.showAddAccount(
      context,
      initialProvider: p.slug,
    );
    if (created != null) {
      await _loadAccounts();
      await _loadCounts();
      refresh();
    }
  }

  Future<void> _showProviderSheet(
    ProviderInfo p,
    VoidCallback refresh,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A0B2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setSheetState) {
            final mine = _accounts
                .where((a) => a.providerSlug == p.slug)
                .toList();
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.75,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        p.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        providerStatusLabel(providerStatusFor(
                          _accounts,
                          p.slug,
                          hasApiKey: p.slug == 'modelgo'
                              ? _modelGoHasKey
                              : false,
                        )),
                        style: TextStyle(
                          color: _statusColor(providerStatusFor(
                            _accounts,
                            p.slug,
                            hasApiKey: p.slug == 'modelgo'
                                ? _modelGoHasKey
                                : false,
                          )),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (mine.isEmpty)
                        const Text(
                          'هنوز حسابی برای این ارائه‌دهنده اضافه نشده است.',
                          style: TextStyle(color: PurpleStyle.labelText),
                        )
                      else
                        Expanded(
                          child: ListView.builder(
                            itemCount: mine.length,
                            itemBuilder: (_, i) {
                              final a = mine[i];
                              return Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                decoration: PurpleStyle.glass(radius: 12),
                                child: ListTile(
                                  leading:
                                      ServiceAvatar.forAccount(a, radius: 20),
                                  title: Text(
                                    a.displayName,
                                    style:
                                        const TextStyle(color: Colors.white),
                                  ),
                                  subtitle: Text(
                                    '${_accountStatusText(a.status)}'
                                    '${a.model == null ? '' : ' — ${a.model}'}',
                                    style: const TextStyle(
                                      color: PurpleStyle.labelText,
                                      fontSize: 12,
                                    ),
                                  ),
                                  trailing: PopupMenuButton<String>(
                                    icon: const Icon(
                                      Icons.more_vert,
                                      color: Colors.white70,
                                    ),
                                    onSelected: (choice) async {
                                      if (choice == 'open') {
                                        await Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => AgentChatScreen(
                                              account: a,
                                              onAccountChanged: () async {
                                                await _loadAccounts();
                                                setSheetState(() {});
                                                refresh();
                                              },
                                            ),
                                          ),
                                        );
                                      } else if (choice == 'edit') {
                                        final changed =
                                            await AccountDialogs
                                                .showEditAccount(context, a);
                                        if (changed) {
                                          await _loadAccounts();
                                          setSheetState(() {});
                                          refresh();
                                        }
                                      } else if (choice == 'delete') {
                                        await _deleteAccount(
                                          a,
                                          after: () async {
                                            await _loadAccounts();
                                            setSheetState(() {});
                                            refresh();
                                          },
                                        );
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem<String>(
                                        value: 'open',
                                        child: Text('باز کردن'),
                                      ),
                                      PopupMenuItem<String>(
                                        value: 'edit',
                                        child: Text('ویرایش'),
                                      ),
                                      PopupMenuItem<String>(
                                        value: 'delete',
                                        child: Text('حذف'),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: () async {
                          final created =
                              await AccountDialogs.showAddAccount(
                            context,
                            initialProvider: p.slug,
                          );
                          if (created != null) {
                            await _loadAccounts();
                            await _loadCounts();
                            setSheetState(() {});
                            refresh();
                          }
                        },
                        style: _primaryStyle(),
                        child: const Text('افزودن حساب'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _deleteAccount(
    AgentAccount account, {
    Future<void> Function()? after,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف حساب'),
        content: Text('حساب «${account.displayName}» حذف شود؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _api.deleteAccount(account.id);
    final profile =
        await ProfileBrowserService.deleteProfile(account.profileName);
    if (after != null) await after();
    if (mounted && !profile.deleted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'حساب حذف شد؛ داده‌های مرورگرش کامل پاک نشد (${profile.status}) و بعد از بستن کامل مرورگر باید دوباره پاک شود.',
          ),
        ),
      );
    }
  }

  /// Add an API key to the Vault (same dialog the model picker
  /// uses). Returns true when a key was saved.
  Future<bool> _showAddApiKeyDialog({String initialName = ''}) async {
    final nameController = TextEditingController(text: initialName);
    final keyController = TextEditingController();
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('افزودن کلید API'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'نام (مثلاً ModelGo)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: keyController,
                textDirection: TextDirection.ltr,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'کلید API',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: const TextStyle(color: Colors.red),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'کلید رمزنگاری‌شده در صندوق ذخیره می‌شود و فعلاً توسط برنامه استفاده نمی‌شود — ایجنت‌ها فضای کاری وب هستند.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () async {
                final name = nameController.text.trim();
                final key = keyController.text.trim();
                if (name.isEmpty || key.isEmpty) {
                  setDialogState(() => error = 'نام و کلید را وارد کنید.');
                  return;
                }
                await VaultStore().add(name, key);
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext, true);
                }
              },
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
    nameController.dispose();
    keyController.dispose();
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('کلید در صندوق ذخیره شد.')),
      );
    }
    return ok == true;
  }

  String _maskedKey(String key) {
    if (key.length <= 8) return '••••••••';
    return '${key.substring(0, 4)}…${key.substring(key.length - 4)}';
  }

  // ---------- vault ----------

  Widget _vaultSection(VoidCallback refresh) {
    if (!_vaultLoaded) {
      return const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _note(
            'کلیدهای ذخیره‌شده رمزنگاری می‌شوند و فعلاً توسط برنامه استفاده نمی‌شوند — ایجنت‌ها فضای کاری وب هستند؛ کلید برای استفاده آینده شما نگه داشته می‌شود.',
          ),
        ]),
        if (_vaultEntries.isEmpty)
          _card([
            _title('هنوز کلیدی در صندوق ذخیره نشده است.'),
            _note('با دکمه پایین صفحه اولین کلید را اضافه کنید.'),
          ])
        else
          for (final e in _vaultEntries)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: PurpleStyle.glass(),
              child: ListTile(
                leading: const Icon(
                  Icons.vpn_key,
                  color: PurpleStyle.lavender,
                ),
                title: Text(
                  e.name,
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  '${_maskedKey(e.key)} — '
                  '${e.createdAt.year}/${e.createdAt.month}/${e.createdAt.day}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    color: PurpleStyle.labelText,
                    fontSize: 12,
                  ),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete, color: Colors.redAccent),
                  tooltip: 'حذف کلید',
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('حذف کلید'),
                        content: Text('کلید «${e.name}» حذف شود؟'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('لغو'),
                          ),
                          ElevatedButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('حذف'),
                          ),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    await VaultStore().delete(e.id);
                    await _loadVault();
                    await _loadAccounts();
                    refresh();
                  },
                ),
              ),
            ),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: () async {
            final added = await _showAddApiKeyDialog();
            if (added) {
              await _loadVault();
              await _loadAccounts();
              refresh();
            }
          },
          style: _primaryStyle(),
          child: const Text('افزودن کلید API'),
        ),
      ],
    );
  }

  // ---------- branding ----------

  Widget _brandingSection(VoidCallback refresh) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _title('رنگ ستون کناری'),
          _note('رنگ پس‌زمینه ستون کناری برنامه.'),
          const SizedBox(height: 12),
          _swatches(refresh),
        ]),
        _card([
          _title('عکس ستون کناری'),
          if (settings.sidebarImagePath != null)
            _infoRow('عکس انتخاب‌شده', _fileName(settings.sidebarImagePath!))
          else
            _note('هنوز عکسی برای ستون کناری انتخاب نشده است.'),
        ]),
        _card([
          _switchRow(
            title: 'نمایش راهنمای TurkBot در ستون کناری',
            subtitle: 'ورودی راهنما در ستون کناری نشان داده می‌شود.',
            value: settings.showHelperAgent,
            onChanged: (v) async {
              await _updateSettings(settings.copyWith(showHelperAgent: v));
              refresh();
            },
          ),
        ]),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: () => _pickSidebarImage(refresh),
          style: _primaryStyle(),
          child: const Text('استفاده از عکس'),
        ),
        if (settings.sidebarImagePath != null) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () async {
              await _updateSettings(
                settings.copyWith(clearSidebarImage: true),
              );
              refresh();
            },
            style: _outlineStyle(),
            child: const Text('حذف عکس'),
          ),
        ],
      ],
    );
  }

  // ---------- import / export ----------

  Widget _importExportSection(VoidCallback refresh) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: ElevatedButton(
                onPressed: () async {
                  final ok =
                      await ImportExportService.exportToFile(context);
                  if (ok) {
                    final now = DateTime.now();
                    _ioResult =
                        'آخرین صادر کردن: موفق — ${now.year}/${now.month}/${now.day} ${now.hour}:${now.minute.toString().padLeft(2, '0')}';
                    refresh();
                  }
                },
                style: _primaryStyle(),
                child: const Text('صادر کردن'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final ok =
                      await ImportExportService.importFromFile(context);
                  if (ok) {
                    final now = DateTime.now();
                    _ioResult =
                        'آخرین وارد کردن: موفق — ${now.year}/${now.month}/${now.day} ${now.hour}:${now.minute.toString().padLeft(2, '0')}';
                    await _loadAccounts();
                    await _loadCounts();
                    refresh();
                  }
                },
                style: _outlineStyle(),
                child: const Text('وارد کردن'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_ioResult.isNotEmpty)
          _card([
            Text(
              _ioResult,
              style: const TextStyle(
                color: PurpleStyle.okGreen,
                fontSize: 13,
              ),
            ),
          ]),
        _card([
          _title('پشتیبان شامل چه چیزی است؟'),
          _note(
            'حساب‌ها، کنفرانس‌ها، دپارتمان‌ها، یادآورها و تنظیمات در یک فایل JSON ذخیره می‌شوند. وارد کردن، داده‌های موجود را پاک نمی‌کند؛ فقط موارد جدید (با شناسه تازه) اضافه می‌شوند و موارد تکراری رد می‌شوند.',
          ),
        ]),
        // Cloud backup (Item 2): encrypted backup on the hosted
        // backend, restorable after reinstall. Buttons only — the
        // flow lives in AccountScreen / BackupScreen.
        _card([
          _title('پشتیبان ابری (بعد از نصب دوباره)'),
          _note(
            'با حساب پشتیبان، داده‌ها رمزنگاری‌شده روی سرور ذخیره می‌شوند. ورود به سایت‌ها بعد از بازیابی ممکن است نیاز به ورود دوباره داشته باشد.',
          ),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const AccountScreen()),
                  ),
                  style: _primaryStyle(),
                  child: const Text('حساب پشتیبان'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const BackupScreen()),
                  ),
                  style: _outlineStyle(),
                  child: const Text('پشتیبان‌گیری ابری'),
                ),
              ),
            ],
          ),
        ]),
      ],
    );
  }

  // ---------- features ----------

  Widget _featuresSection(VoidCallback refresh) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _switchRow(
            title: 'پیش از باز کردن فضای کاری بپرس',
            subtitle:
                'روشن: بعد از ارسال پیام، اول می‌پرسم فضای کاری باز شود. خاموش (پیش‌فرض): فضای کاری خودش باز می‌شود.',
            value: settings.askBeforeOpeningWorkspace,
            onChanged: (v) async {
              await _updateSettings(
                  settings.copyWith(askBeforeOpeningWorkspace: v));
              refresh();
            },
          ),
          _switchRow(
            title: 'قفل فیلترشکن پیش‌فرض برای حساب‌های جدید',
            subtitle:
                'حساب‌های جدید فقط وقتی فیلترشکن وصل است باز می‌شوند.',
            value: settings.defaultRequireVpn,
            onChanged: (v) async {
              await _updateSettings(settings.copyWith(defaultRequireVpn: v));
              refresh();
            },
          ),
          _switchRow(
            title: 'ارسال خودکار به اعضا',
            subtitle:
                'روشن (پیش‌فرض): در کنفرانس، با زدن ارسال، پیام شما به‌صورت خودکار در سایت هر عضو ارسال می‌شود. هشدار: سایت ممکن است ارسال خودکار را تشخیص دهد و حساب را پرچم کند؛ خاموش کنید تا ارسال در هر فضای کاری دستی بماند. در چت تک‌ایجنت هرگز ارسال خودکار انجام نمی‌شود.',
            value: settings.autoSendToMembers,
            onChanged: (v) async {
              await _updateSettings(
                  settings.copyWith(autoSendToMembers: v));
              refresh();
            },
          ),
          _switchRow(
            title: 'جعل موقعیت جغرافیایی',
            subtitle:
                'موقعیت انتخاب‌شده در مرورگر داخلی اعمال می‌شود. مختصات را در صفحه موقعیت جغرافیایی تنظیم کنید.',
            value: _geo.enabled,
            onChanged: (v) async {
              final previousGeoEnabled = _geo.enabled;
              _geo = GeoSpoofSettings(
                enabled: v,
                latitude: _geo.latitude,
                longitude: _geo.longitude,
              );
              final geoSavedToggle = await GeoSpoofStore().save(_geo);
              if (!geoSavedToggle) {
                // Revert — the UI must never show a value that did
                // not persist (#46).
                _geo = GeoSpoofSettings(
                  enabled: previousGeoEnabled,
                  latitude: _geo.latitude,
                  longitude: _geo.longitude,
                );
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text(
                            'ذخیره موقعیت انجام نشد — دوباره تلاش کنید.')),
                  );
                }
              }
              refresh();
            },
          ),
          _navRow(
            title: 'موقعیت جغرافیایی',
            subtitle: 'مختصات و شهر پیش‌فرض',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const GeoSettingsScreen()),
            ),
          ),
          _switchRow(
            title: 'نمایش اعلان‌های تبلیغاتی',
            subtitle: 'اعلان‌های ربات (تخفیف و خبر) در برنامه نشان داده می‌شود.',
            value: settings.showAnnouncements,
            onChanged: (v) async {
              await _updateSettings(settings.copyWith(showAnnouncements: v));
              refresh();
            },
          ),
          // Item 5: OS (shade) notifications toggle — same switch
          // also lives in the notification centre's help card.
          FutureBuilder<bool>(
            future: OsNotificationService.isEnabled,
            builder: (context, snap) {
              final enabled = snap.data ?? true;
              return _switchRow(
                title: 'اعلان سیستمی',
                subtitle:
                    'پیام واتساپ، پاسخ ایجنت و رویدادها با صدا در اعلان سیستم (ویندوز/اندروید) نشان داده می‌شود.',
                value: enabled,
                onChanged: (v) async {
                  await OsNotificationService.setEnabled(v);
                  refresh();
                },
              );
            },
          ),
          _navRow(
            title: 'ارسال اعلان آزمایشی',
            subtitle:
                'یک اعلان با صدا می‌فرستد تا مطمئن شوی اعلان TurkBot در ویندوز/گوشی فعال است.',
            onTap: () async {
              final ok =
                  await OsNotificationService.showTestNotification();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(ok
                      ? 'اعلان آزمایشی فرستاده شد.'
                      : 'ارسال اعلان آزمایشی انجام نشد.'),
                ),
              );
            },
          ),
          FutureBuilder<bool>(
            future: BackgroundSyncHost.isEnabled(),
            builder: (context, snap) {
              return _switchRow(
                title: 'همگام‌سازی پس‌زمینه همه اپ‌ها و ایجنت‌ها',
                subtitle:
                    'همه حساب‌های واردشده (واتساپ، تلگرام، اینستاگرام، ایجنت‌ها و...) از شروع برنامه در پس‌زمینه باز می‌مانند و پیام جدید بدون ورود به هر بخش با صدا اعلان می‌شود. تغییرش از اجرای بعدی برنامه اعمال می‌شود.',
                value: snap.data ?? true,
                onChanged: (v) async {
                  await BackgroundSyncHost.setEnabled(v);
                  refresh();
                },
              );
            },
          ),
          // 1.1.63 self-reporting: live background-sync state
          // per account + persisted log, so a capture failure
          // explains itself here instead of failing silently.
          ValueListenableBuilder<List<BgAccountStatus>>(
            valueListenable: BgSyncDiagnostics.statuses,
            builder: (context, statuses, _) {
              if (statuses.isEmpty) {
                return _note(
                    'وضعیت همگام‌سازی پس‌زمینه: هنوز حسابی در پس‌زمینه باز نشده است.');
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _note('وضعیت همگام‌سازی پس‌زمینه:'),
                  for (final s in statuses) _note('• ${s.summaryFa}'),
                ],
              );
            },
          ),
          FutureBuilder<List<String>>(
            future: BgSyncDiagnostics.readLog(),
            builder: (context, snap) {
              final lines = snap.data ?? const <String>[];
              if (lines.isEmpty) return const SizedBox.shrink();
              final tail =
                  lines.length > 8 ? lines.sublist(lines.length - 8) : lines;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _note('گزارش همگام‌سازی (آخرین رویدادها):'),
                  for (final l in tail) _note(l),
                ],
              );
            },
          ),
          if (Platform.isWindows)
            FutureBuilder<bool>(
              future: BackgroundSyncHost.autostartEnabled(),
              builder: (context, snap) {
                return _switchRow(
                  title: 'اجرای خودکار با روشن شدن ویندوز',
                  subtitle:
                      'TurkBot با ورود به ویندوز خودش باز می‌شود تا همگام‌سازی و اعلان‌ها همیشه فعال باشند. بستن پنجره آن را به سینی سیستم می‌برد و در پس‌زمینه می‌ماند.',
                  value: snap.data ?? false,
                  onChanged: (v) async {
                    await BackgroundSyncHost.setAutostart(v);
                    refresh();
                  },
                );
              },
            ),
        ]),
        _card([
          _title('به‌روزرسانی'),
          _note('نسخه فعلی: ${UpdateService.currentVersion}'),
          _navRow(
            title: 'بررسی به‌روزرسانی',
            subtitle: 'آخرین نسخه آنلاین بررسی می‌شود؛ اگر جدیدتر باشد داخل خود برنامه دانلود و نصب می‌شود.',
            onTap: () async {
              final info = await UpdateService.check();
              if (!mounted) return;
              if (info == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text('برنامه به‌روز است.')),
                );
                return;
              }
              // In-app download + install (1.1.65), no browser.
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                    content: Text(
                        'در حال دانلود نسخه ${info.version} داخل برنامه…')),
              );
              final error =
                  await UpdateService.downloadAndInstall(info);
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                    content: Text(error ??
                        'دانلود تمام شد؛ نصب را تأیید کن.')),
              );
            },
          ),
        ]),
        _card([
          _title('مرکز تأییدها'),
          _note(
              'تأیید یا ورودی که در مرورگر خارجی انجام بدهی اینجا ثبت می‌شود؛ با برگشت به برنامه، وضعیت ورود همه حساب‌ها داخل TurkBot به‌روز می‌شود.'),
          FutureBuilder<List<ConfirmationItem>>(
            future: ConfirmationService().list(),
            builder: (context, snap) {
              final items = snap.data ?? const <ConfirmationItem>[];
              if (items.isEmpty) {
                return _note('هنوز تأیید خارجی ثبت نشده است.');
              }
              return Column(
                children: [
                  for (final item in items.take(10))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        item.status == 'done'
                            ? Icons.check_circle
                            : item.status == 'refreshed'
                                ? Icons.refresh
                                : Icons.hourglass_top,
                        color: PurpleStyle.accent,
                      ),
                      title: Text(item.title,
                          style:
                              const TextStyle(color: Colors.white)),
                      subtitle: Text(
                        item.status == 'done'
                            ? 'تأیید شده و داخل برنامه ثبت است'
                            : item.status == 'refreshed'
                                ? 'برگشتی؛ وضعیت ورود داخل برنامه به‌روز شد — اگر درست است تأیید کن'
                                : 'در انتظار برگشت از مرورگر خارجی',
                        style: const TextStyle(
                            color: PurpleStyle.labelText,
                            fontSize: 12),
                      ),
                      trailing: item.status == 'done'
                          ? null
                          : TextButton(
                              onPressed: () async {
                                await ConfirmationService()
                                    .markDone(item.id);
                                refresh();
                              },
                              child: const Text('تأیید شد'),
                            ),
                    ),
                ],
              );
            },
          ),
        ]),
        _card([
          _note(
            'مسدود کردن WebRTC همیشه فعال است (حفاظت از آی‌پی).',
          ),
        ]),
      ],
    );
  }

  // ---------- account / plan / app / appearance ----------

  Widget _accountSection(VoidCallback refresh) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _title('عکس پروفایل شما'),
          Center(
            // Tap to pick the user's photo; saved immediately
            // into AppSettings.userAvatarPath (settings blob), so
            // it is still there on the next open. Without a photo
            // the first letter of the name shows on gold.
            child: EditableAvatar(
              avatarPath: settings.userAvatarPath,
              name: settings.userName,
              onChanged: (p) async {
                await _updateSettings(settings.copyWith(
                  userAvatarPath: p,
                  clearUserAvatar: p == null,
                ));
                refresh();
              },
              radius: 32,
              brandColor: 0xFFD4AF37,
              prefix: 'user-avatar',
            ),
          ),
          const SizedBox(height: 4),
          _note('روی عکس بزنید تا عکس پروفایل را تغییر دهید.'),
        ]),
        _card([
          _title('نام نمایشی'),
          TextField(
            controller: _userNameController,
            style: const TextStyle(color: Colors.white),
            decoration: _fieldDecoration(label: 'نام شما'),
          ),
        ]),
        _card([
          _infoRow(
            'شناسه دستگاه',
            _deviceId.isEmpty ? '—' : _deviceId,
            trailing: IconButton(
              icon: const Icon(Icons.copy, color: PurpleStyle.lavender),
              tooltip: 'کپی شناسه دستگاه',
              onPressed: _deviceId.isEmpty
                  ? null
                  : () => _copyText(_deviceId, 'شناسه دستگاه کپی شد.'),
            ),
          ),
          _infoRow('لایسنس', _licenseStatusText()),
          _infoRow('دوره رایگان', _trialText()),
        ]),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _saveUserName,
          style: _primaryStyle(),
          child: const Text('ذخیره'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => _openLicense(refresh),
          style: _outlineStyle(),
          child: const Text('مشاهده لایسنس'),
        ),
      ],
    );
  }

  Widget _planSection(VoidCallback refresh) {
    final lic = _storedLicense;
    final hasLicense = lic != null && lic.valid;
    final planName = hasLicense && lic.plan != null
        ? LicenseService.planDisplayName(lic.plan!)
        : 'بدون لایسنس';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _title('پلن فعلی'),
          Text(
            planName,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hasLicense
                ? _licenseStatusText()
                : 'بدون لایسنس — پلن رایگان روزانه ۳۰ دقیقه',
            style: const TextStyle(color: PurpleStyle.labelText),
          ),
          const SizedBox(height: 4),
          Text(
            _pricesOnline ? 'قیمت به‌روز' : 'آفلاین — قیمت ذخیره‌شده',
            style: TextStyle(
              color: _pricesOnline
                  ? PurpleStyle.okGreen
                  : Colors.white.withOpacity(0.5),
              fontSize: 12,
            ),
          ),
        ]),
        _card([
          _title('تعرفه‌ها'),
          for (final code in LicenseService.planOrder)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Text(
                          LicenseService.planDisplayName(code),
                          style: const TextStyle(color: Colors.white),
                        ),
                        if (code == '6') ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: PurpleStyle.accent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              'پیشنهاد',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Text(
                    _prices[code] ??
                        LicenseService.licensePrices[code] ??
                        '—',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
        ]),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: () => _openLicense(refresh),
          style: _primaryStyle(),
          child: const Text('مشاهده تعرفه‌ها و فعال‌سازی'),
        ),
        PurpleStyle.developerCredit(),
      ],
    );
  }

  Widget _appSection(VoidCallback refresh) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _infoRow('نسخه', 'TurkBot نسخه 0.1.1'),
          _navRow(
            title: 'بررسی به‌روزرسانی',
            subtitle: 'پوشه TurkBot در گوگل درایو باز می‌شود',
            onTap: () => launchUrl(
              Uri.parse(_driveFolderUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
          _navRow(
            title: 'راهنما',
            subtitle: 'راهنمای کامل همه بخش‌های برنامه',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const GuideScreen()),
            ),
          ),
          _navRow(
            title: 'پشتیبانی',
            subtitle: 'واتساپ و روبیکا — Aref_5G',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const SupportScreen()),
            ),
          ),
          _infoRow('درباره', 'TurkBot — مرکز چندحسابه هوش مصنوعی'),
        ]),
        PurpleStyle.developerCredit(),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () async {
            await _deleteAllAccounts();
            refresh();
          },
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.redAccent,
            side: const BorderSide(color: Colors.redAccent),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: const Text('حذف همه حساب‌ها'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () async {
            await _resetSettings();
            refresh();
          },
          style: _outlineStyle(),
          child: const Text('بازنشانی تنظیمات'),
        ),
      ],
    );
  }

  Widget _appearanceSection(VoidCallback refresh) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _title('تراکم'),
          RadioListTile<String>(
            title:
                const Text('معمولی', style: TextStyle(color: Colors.white)),
            value: 'comfortable',
            groupValue: settings.density,
            activeColor: PurpleStyle.accent,
            contentPadding: EdgeInsets.zero,
            onChanged: (v) async {
              if (v == null) return;
              await _updateSettings(settings.copyWith(density: v));
              refresh();
            },
          ),
          RadioListTile<String>(
            title: const Text('فشرده', style: TextStyle(color: Colors.white)),
            value: 'compact',
            groupValue: settings.density,
            activeColor: PurpleStyle.accent,
            contentPadding: EdgeInsets.zero,
            onChanged: (v) async {
              if (v == null) return;
              await _updateSettings(settings.copyWith(density: v));
              refresh();
            },
          ),
        ]),
        _card([
          _title('اندازه متن'),
          Slider(
            value: settings.textScale,
            min: 0.85,
            max: 1.3,
            divisions: 9,
            label: settings.textScale.toStringAsFixed(2),
            activeColor: PurpleStyle.accent,
            onChanged: (v) async {
              await _updateSettings(settings.copyWith(textScale: v));
              refresh();
            },
          ),
          _note('اندازه متن در کل برنامه اعمال می‌شود.'),
        ]),
        _card([
          _title('رنگ ستون کناری'),
          _swatches(refresh),
        ]),
      ],
    );
  }
}

// ---------- helpers shared by this file ----------

String _accountStatusText(String status) {
  switch (status) {
    case 'connected':
      return 'متصل';
    case 'paused':
      return 'متوقف';
    case 'expired':
      return 'منقضی شده';
    default:
      return 'نیاز به ورود';
  }
}

/// Full-screen page for one section (narrow screens). Shares the
/// parent state, so every control reads and writes the same live
/// settings, accounts and vault entries as the wide layout.
class _SettingsContentPage extends StatefulWidget {
  final _SettingsScreenState parent;
  final String section;
  const _SettingsContentPage({required this.parent, required this.section});

  @override
  State<_SettingsContentPage> createState() => _SettingsContentPageState();
}

class _SettingsContentPageState extends State<_SettingsContentPage> {
  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0618),
        appBar: AppBar(
          title: Text(_sectionTitle(widget.section)),
          backgroundColor: const Color(0xFF1A0B2E),
          foregroundColor: Colors.white,
          // Explicit back button (top of the page).
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: widget.parent._advancedSwitch(() => setState(() {})),
        ),
        body: Container(
          decoration: const BoxDecoration(gradient: PurpleStyle.pageGradient),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: widget.parent._sectionContent(
              widget.section,
              refresh: () => setState(() {}),
            ),
          ),
        ),
      ),
    );
  }
}

/// All accounts grouped by provider, reached from Settings → AI →
/// «مدیریت حساب‌های هوش مصنوعی». Tap a row to open the agent;
/// edit and delete from the row actions.
class _ProviderAccountsScreen extends StatefulWidget {
  const _ProviderAccountsScreen();

  @override
  State<_ProviderAccountsScreen> createState() =>
      _ProviderAccountsScreenState();
}

class _ProviderAccountsScreenState extends State<_ProviderAccountsScreen> {
  final _api = ApiClient();
  List<AgentAccount> _accounts = [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _accounts = await _api.listAccounts();
    } finally {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _delete(AgentAccount a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف حساب'),
        content: Text('حساب «${a.displayName}» حذف شود؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لغو'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      // Profile FIRST (D17): on profile-delete failure the
      // account stays, with a retryable warning.
      final profile =
          await ProfileBrowserService.deleteProfile(a.profileName);
      if (!profile.deleted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(
                    'داده‌های مرورگر «${a.displayName}» پاک نشد (${profile.status})؛ حساب نگه داشته شد — ${ProfileBrowserService.deleteFailureHint(profile.status)}')),
          );
        }
        return;
      }
      await _api.deleteAccount(a.id);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حذف حساب انجام نشد: $e')),
        );
      }
    }
  }

  String _providerLabel(String slug) {
    final info = providerInfoFor(slug);
    if (info != null) return info.label;
    return providerLabels[slug] ?? slug;
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<AgentAccount>>{};
    for (final a in _accounts) {
      groups.putIfAbsent(a.providerSlug, () => []).add(a);
    }
    final order = <String>[
      ...aiProviders.map((p) => p.slug),
      ...appProviders.map((p) => p.slug),
      ...groups.keys.where(
        (k) =>
            !aiProviders.any((p) => p.slug == k) &&
            !appProviders.any((p) => p.slug == k),
      ),
    ].where((slug) => groups.containsKey(slug)).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0618),
        appBar: AppBar(
          title: const Text('مدیریت حساب‌های هوش مصنوعی'),
          backgroundColor: const Color(0xFF1A0B2E),
          foregroundColor: Colors.white,
          actions: [
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'افزودن حساب',
              onPressed: () async {
                final created = await AccountDialogs.showAddAccount(context);
                if (created != null) await _load();
              },
            ),
          ],
        ),
        body: Container(
          decoration: const BoxDecoration(gradient: PurpleStyle.pageGradient),
          child: !_loaded
              ? const Center(child: CircularProgressIndicator())
              : _accounts.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(16),
                      children: const [
                        Text(
                          'هنوز حسابی اضافه نشده است.',
                          style: TextStyle(color: Colors.white, fontSize: 16),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'با دکمه + بالای صفحه اولین حساب را اضافه کنید.',
                          style: TextStyle(color: PurpleStyle.labelText),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: order.length,
                      itemBuilder: (context, gi) {
                        final slug = order[gi];
                        final mine = groups[slug]!;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding:
                                  const EdgeInsets.only(top: 8, bottom: 8),
                              child: Text(
                                '${_providerLabel(slug)} (${mine.length})',
                                style: const TextStyle(
                                  color: PurpleStyle.lavender,
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            for (final a in mine)
                              Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                decoration: PurpleStyle.glass(),
                                child: ListTile(
                                  leading:
                                      ServiceAvatar.forAccount(a, radius: 20),
                                  title: Text(
                                    a.displayName,
                                    style:
                                        const TextStyle(color: Colors.white),
                                  ),
                                  subtitle: Text(
                                    '${_accountStatusText(a.status)}'
                                    '${a.model == null ? '' : ' — ${a.model}'}',
                                    style: const TextStyle(
                                      color: PurpleStyle.labelText,
                                      fontSize: 12,
                                    ),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(
                                          Icons.edit,
                                          color: Colors.white70,
                                        ),
                                        tooltip: 'ویرایش',
                                        onPressed: () async {
                                          final changed =
                                              await AccountDialogs
                                                  .showEditAccount(
                                            context,
                                            a,
                                          );
                                          if (changed) await _load();
                                        },
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete,
                                          color: Colors.redAccent,
                                        ),
                                        tooltip: 'حذف',
                                        onPressed: () => _delete(a),
                                      ),
                                    ],
                                  ),
                                  onTap: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => AgentChatScreen(
                                          account: a,
                                          onAccountChanged: _load,
                                        ),
                                      ),
                                    );
                                    await _load();
                                  },
                                ),
                              ),
                          ],
                        );
                      },
                    ),
        ),
      ),
    );
  }
}
