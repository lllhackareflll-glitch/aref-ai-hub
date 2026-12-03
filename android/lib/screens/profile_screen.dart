import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/license_service.dart';
import '../services/settings_service.dart';
import '../services/trial_service.dart';
import '../widgets/editable_avatar.dart';
import 'computer_assistant_screen.dart';
import 'license_screen.dart';
import 'purple_style.dart';
import 'settings_screen.dart';

/// Profile ("شما"): the user's name, this device's id, and the
/// license / trial status — all real local data. Name is saved
/// with AppSettingsStore; the license row opens LicenseScreen.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _settingsStore = AppSettingsStore();
  final _license = LicenseService();
  final _nameController = TextEditingController();

  AppSettings _settings = const AppSettings();
  String _deviceId = '';
  bool _hasLicense = false;

  /// True on Android/iOS — the device label is «این گوشی» there,
  /// «این کامپیوتر» on Windows (same rule as Settings).
  bool get _isMobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  DateTime? _expiry;
  String? _plan;
  int _trialRemaining = 0;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    AppSettings settings = const AppSettings();
    var deviceId = '';
    var hasLicense = false;
    DateTime? expiry;
    String? plan;
    var trialRemaining = 0;
    try {
      settings = await _settingsStore.load();
    } catch (_) {}
    try {
      deviceId = await LicenseService.deviceId();
    } catch (_) {}
    try {
      final stored = await _license.storedLicense();
      hasLicense = stored != null && stored.valid && !stored.expired;
      expiry = stored?.expiry;
      plan = stored?.plan;
    } catch (_) {}
    try {
      trialRemaining = await TrialService.trialRemainingSeconds();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _settings = settings;
        _nameController.text = settings.userName;
        _deviceId = deviceId;
        _hasLicense = hasLicense;
        _expiry = expiry;
        _plan = plan;
        _trialRemaining = trialRemaining;
        _loading = false;
      });
    }
  }

  Future<void> _saveName() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نام را وارد کنید.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final ok = await _settingsStore.save(_settings.copyWith(userName: name));
      if (!ok) throw Exception('ذخیره نام انجام نشد');
      if (mounted) {
        setState(() => _settings = _settings.copyWith(userName: name));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('نام ذخیره شد.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ذخیره نام انجام نشد. دوباره تلاش کنید.')),
        );
      }
    } finally {
      // The save button must never stay disabled (spinning) if
      // the save throws.
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Saves the picked profile photo immediately (it is the
  /// user's own photo, not part of the name form below): the path
  /// goes into AppSettings.userAvatarPath, which is stored in the
  /// settings blob (AppSettingsStore), so the photo is still
  /// there when the profile is opened again. Null = remove.
  Future<void> _saveUserAvatar(String? path) async {
    final ok = await _settingsStore.save(_settings.copyWith(
      userAvatarPath: path,
      clearUserAvatar: path == null,
    ));
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ذخیره عکس انجام نشد.')),
        );
      }
      return;
    }
    if (mounted) {
      setState(() => _settings = _settings.copyWith(
            userAvatarPath: path,
            clearUserAvatar: path == null,
          ));
    }
  }

  String get _licenseLine {
    if (_hasLicense) {
      final planName =
          _plan == null ? '' : LicenseService.planDisplayName(_plan!);
      final date = _expiry == null
          ? ''
          : ' تا ${_expiry!.year}/${_expiry!.month}/${_expiry!.day}';
      return 'فعال${planName.isEmpty ? '' : ' ($planName)'}$date';
    }
    return 'لایسنس فعال نیست';
  }

  String get _trialLine {
    if (_hasLicense) return 'دوره رایگان استفاده شده است';
    if (_trialRemaining > 0) {
      return 'فعال: $_trialRemaining ثانیه مانده';
    }
    return 'دوره رایگان تمام شده است';
  }

  Widget _navRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Widget? trailing,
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
        trailing: trailing ??
            const Icon(Icons.chevron_left, color: PurpleStyle.labelText),
        onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
          title: const Text('شما'),
        ),
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            color: PurpleStyle.bgBottom,
            child: FilledButton(
              onPressed: _saving ? null : _saveName,
              style: FilledButton.styleFrom(
                backgroundColor: PurpleStyle.accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('ذخیره'),
            ),
          ),
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: PurpleStyle.pageGradient,
          ),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    Center(
                      child: EditableAvatar(
                        avatarPath: _settings.userAvatarPath,
                        name: _settings.userName,
                        onChanged: _saveUserAvatar,
                        radius: 44,
                        brandColor: 0xFFFBBF24,
                        prefix: 'user-avatar',
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: PurpleStyle.glass(),
                      child: TextField(
                        controller: _nameController,
                        style: const TextStyle(
                          color: PurpleStyle.titleText,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'نام شما',
                          labelStyle:
                              TextStyle(color: PurpleStyle.labelText),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _navRow(
                      icon: Icons.devices_outlined,
                      title: 'شناسه دستگاه',
                      subtitle: _deviceId.isEmpty
                          ? 'خوانده نشد'
                          : _deviceId,
                      onTap: () async {
                        if (_deviceId.isEmpty) return;
                        await Clipboard.setData(
                          ClipboardData(text: _deviceId),
                        );
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content:
                                  Text('شناسه دستگاه کپی شد.'),
                            ),
                          );
                        }
                      },
                      trailing: const Icon(
                        Icons.copy,
                        color: PurpleStyle.lavender,
                        size: 20,
                      ),
                    ),
                    _navRow(
                      icon: Icons.vpn_key_outlined,
                      title: 'لایسنس',
                      subtitle: _licenseLine,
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
                      trailing: TextButton(
                        onPressed: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => LicenseScreen(
                                onActivated: () {
                                  Navigator.pop(context);
                                  _load();
                                },
                                onBack: () =>
                                    Navigator.pop(context),
                              ),
                            ),
                          );
                          await _load();
                        },
                        child: const Text('مشاهده لایسنس'),
                      ),
                    ),
                    _navRow(
                      icon: Icons.timer_outlined,
                      title: 'دوره رایگان',
                      subtitle: _trialLine,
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
                    _navRow(
                      icon: Icons.computer_outlined,
                      title: 'دستیار کامپیوتر',
                      subtitle:
                          'دستور بدهید تا تنظیمات ${_isMobile ? 'این گوشی' : 'این کامپیوتر'} انجام شود',
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                const ComputerAssistantScreen(),
                          ),
                        );
                      },
                    ),
                    _navRow(
                      icon: Icons.settings_outlined,
                      title: 'تنظیمات',
                      subtitle: 'تنظیمات برنامه',
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const SettingsScreen(),
                          ),
                        );
                        await _load();
                      },
                    ),
                    PurpleStyle.developerCredit(),
                  ],
                ),
        ),
      ),
    );
  }
}
