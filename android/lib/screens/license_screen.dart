import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/license_service.dart';
import '../services/remote_config_service.dart';
import '../services/trial_service.dart';
import 'guide_screen.dart';
import 'purple_style.dart';

/// License activation screen (dark purple, glass card).
///
/// Shown when the user has no valid license. The user gets a key
/// from the Telegram bot VPN5G_IRBOT (https://t.me/VPN5G_IRBOT),
/// types it here, and on success [onActivated] is called (the
/// caller then shows the dashboard). The screen never stores or
/// sends the key anywhere except the device's own secure storage,
/// via [LicenseService.activate].
class LicenseScreen extends StatefulWidget {
  final VoidCallback onActivated;
  /// Optional back button: shown when the user came from the free
  /// trial and still has trial time left. Null when there is no
  /// way back (trial over / no license at all).
  final VoidCallback? onBack;
  const LicenseScreen({
    super.key,
    required this.onActivated,
    this.onBack,
  });

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  final _service = LicenseService();
  final _keyController = TextEditingController();
  String? _error;
  String? _expiredInfo;
  /// Shown when today's 30-minute free plan is used up: the
  /// plan ended and when the next 30 minutes arrive (midnight).
  String? _trialEndedInfo;
  String _deviceId = '';
  bool _busy = false;

  /// Which device this screen is on, in the user's words — shown
  /// at purchase time so the key is issued FOR this device.
  /// A key works on ONE device only: the phone and the computer
  /// each need their own key.
  String get _deviceKindLabel {
    if (Platform.isAndroid) return 'گوشی';
    if (Platform.isWindows) return 'کامپیوتر';
    if (Platform.isIOS) return 'گوشی';
    if (Platform.isMacOS) return 'کامپیوتر';
    return 'این دستگاه';
  }

  /// Prices shown in the table. Starts as the hardcoded fallback
  /// (identical to prices.json) and is replaced by the online
  /// prices when the fetch succeeds. [_pricesOnline] tells the
  /// label whether the values are live or the saved fallback.
  Map<String, String> _prices = LicenseService.licensePrices;
  bool _pricesOnline = false;

  @override
  void initState() {
    super.initState();
    _loadStored();
    _loadDeviceId();
    _loadPrices();
  }

  /// Fetch the online prices (from prices.json in the repo, which
  /// the bot updates). On failure the fallback prices stay, so the
  /// table is never empty.
  Future<void> _loadPrices() async {
    final p = await RemoteConfigService.fetchPrices();
    if (mounted) {
      setState(() {
        _prices = p;
        _pricesOnline = RemoteConfigService.lastPricesOnline;
      });
    }
  }

  Future<void> _loadDeviceId({bool forceRefresh = false}) async {
    final id =
        await LicenseService.deviceId(forceRefresh: forceRefresh);
    if (mounted) {
      setState(() {
        _deviceId = id;
        _deviceIdFailed = id.isEmpty;
      });
    }
  }

  /// Finding 32/45: the device id could not be read — show the
  /// error inline with a retry; the bot link stays disabled and
  /// Copy stays off until the id is non-empty.
  bool _deviceIdFailed = false;

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _loadStored() async {
    final stored = await _service.storedLicense();
    if (stored != null && stored.expired && stored.expiry != null) {
      final e = stored.expiry!;
      if (mounted) {
        setState(() {
          _expiredInfo =
              'لایسنس قبلی شما در تاریخ ${e.year}/${e.month}/${e.day} منقضی شده است. برای ادامه، لایسنس جدید بگیرید.';
        });
      }
    }
    // Free plan ended today: say so and when it comes back, so
    // the lock screen never leaves the user guessing.
    try {
      final remaining = await TrialService.trialRemainingSeconds();
      final used = await TrialService.hasUsedTrial();
      if (remaining <= 0 && used && mounted) {
        setState(() {
          _trialEndedInfo =
              'پلن رایگان امروز تموم شد — ${TrialService.timeUntilMidnightLabel()} (فردا ساعت ۱۲ شب) ۳۰ دقیقه تازه می‌گیری. برای استفاده نامحدود لایسنس بگیر.';
        });
      }
    } catch (_) {}
  }

  Future<void> _activate() async {
    final key = _keyController.text.trim();
    if (key.isEmpty) {
      setState(() => _error = 'کلید لایسنس را وارد کنید.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.activate(key);
      if (!mounted) return;
      widget.onActivated();
    } on LicenseException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'فعال‌سازی ناموفق بود. دوباره تلاش کنید.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Open the bot with the device ID, so the bot knows which
  /// device is asking and can issue a device-bound license for
  /// it. (The free plan is 30 minutes per day, enforced locally
  /// in the app — the bot no longer enforces a one-time trial.)
  ///
  /// Finding 32: the device id is awaited BEFORE building the
  /// deep link; the link is never opened with an empty start
  /// parameter. When the id cannot be read, an inline error
  /// shows with a "تلاش دوباره" button instead.
  Future<void> _openBot() async {
    final id = await LicenseService.deviceId(
        forceRefresh: _deviceId.isEmpty);
    if (!mounted) return;
    setState(() {
      _deviceId = id;
      _deviceIdFailed = id.isEmpty;
    });
    if (id.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('شناسه دستگاه خوانده نشد — دوباره تلاش کنید')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF1A0B2E),
          title: const Text(
            'لایسنس برای کدام دستگاه؟',
            style: TextStyle(color: Colors.white),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'کلیدی که می‌گیرید فقط روی همین دستگاه کار می‌کند:',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              Text(
                'دستگاه: $_deviceKindLabel',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (_deviceId.isNotEmpty) ...[
                const SizedBox(height: 4),
                SelectableText(
                  _deviceId,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'برای دستگاه دیگر (گوشی یا کامپیوتر) باید از روی همان دستگاه لایسنس بگیرید.',
                style: TextStyle(color: Colors.white70),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF7C4DFF),
                foregroundColor: Colors.white,
              ),
              child: const Text('ادامه به ربات'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    // Finding 32: never open t.me/VPN5G_IRBOT?start= with an
    // empty start — the id was verified non-empty above.
    final url =
        'https://t.me/VPN5G_IRBOT?start=${Uri.encodeComponent(id)}';
    await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
  }

  /// Device note shown on the card: the license is issued FOR
  /// this device only. The phone and the computer each need their
  /// own key — the buyer must say which device at purchase time.
  Widget _deviceNote() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF7C4DFF).withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFB388FF).withOpacity(0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.devices,
            size: 18,
            color: Color(0xFFB388FF),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'هر لایسنس فقط برای همین دستگاه ($_deviceKindLabel) کار می‌کند. گوشی و کامپیوتر هر کدام لایسنس جدا می‌خواهند — هنگام خرید، دستگاه را مشخص کنید.',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  /// This device's id, so the user can copy it and send it to the
  /// bot: a license key is issued FOR this device only (device-bound
  /// single-use), so the bot needs the id to generate a working key.
  /// Shown only once the id is loaded.
  Widget _deviceIdRow() {
    return Row(
      children: [
        const Text(
          'شناسه دستگاه:',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SelectableText(
            _deviceId,
            textDirection: TextDirection.ltr,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.copy,
              size: 16, color: Color(0xFFB388FF)),
          tooltip: 'کپی شناسه دستگاه',
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: _deviceId));
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('شناسه دستگاه کپی شد.')),
              );
            }
          },
        ),
      ],
    );
  }

  /// Pricing table. Prices come from prices.json in the repo
  /// (online, updated by the bot) with the hardcoded
  /// LicenseService.licensePrices as the fallback, so the table
  /// is never empty. Plan 6 (6 months) is the standard license
  /// and is badged 'پیشنهاد'. A small label says whether the
  /// prices are live ('قیمت به‌روز') or the saved fallback.
  Widget _pricingCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'تعرفه‌ها',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            _pricesOnline
                ? 'قیمت به‌روز'
                : 'قیمت‌های داخلی (به‌روزرسانی آنلاین فعلاً در دسترس نیست)',
            style: TextStyle(
              color: _pricesOnline
                  ? const Color(0xFF81C784)
                  : Colors.white.withOpacity(0.5),
              fontSize: 12,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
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
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF7C4DFF),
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
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        // 1.1.66: NEVER trap the user on this page (Aref PC
        // photo 18:19: no back button). Back + home always,
        // whatever route pushed this screen.
        appBar: AppBar(
          backgroundColor: const Color(0xFF1A0B2E),
          foregroundColor: Colors.white,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () {
              if (widget.onBack != null) {
                widget.onBack!();
              } else {
                Navigator.of(context).maybePop();
              }
            },
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.home),
              tooltip: 'خانه',
              onPressed: () {
                if (widget.onBack != null) {
                  widget.onBack!();
                } else {
                  Navigator.of(context)
                      .popUntil((r) => r.isFirst);
                }
              },
            ),
          ],
          title: const Text('فعال‌سازی لایسنس'),
        ),
        // Main actions live in a sticky bottom bar (bottom of the
        // page, never in the middle of the scrollable card).
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            color: const Color(0xFF0D0518),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ElevatedButton(
                  onPressed: _busy ? null : _activate,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF7C4DFF),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'فعال‌سازی',
                          style: TextStyle(fontSize: 16),
                        ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  // Finding 32: disabled while the device id is
                  // empty — the bot link needs the id.
                  onPressed: _deviceId.isEmpty ? null : _openBot,
                  icon: const Icon(Icons.telegram, size: 20),
                  label: const Text('دریافت لایسنس از ربات تلگرام'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFB388FF),
                    side: BorderSide(
                      color: const Color(0xFFB388FF).withOpacity(0.6),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                if (_deviceIdFailed) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'شناسه دستگاه خوانده نشد',
                    style: TextStyle(color: Colors.redAccent),
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: () =>
                        _loadDeviceId(forceRefresh: true),
                    child: const Text('تلاش دوباره'),
                  ),
                ],
              ],
            ),
          ),
        ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1A0B2E), Color(0xFF0D0518)],
            ),
          ),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.12),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(
                        Icons.vpn_key,
                        color: Color(0xFFB388FF),
                        size: 48,
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'فعال‌سازی لایسنس TurkBot',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'برای استفاده از TurkBot به لایسنس نیاز دارید. کلید لایسنس را از ربات تلگرام بگیرید و اینجا وارد کنید.',
                        style: TextStyle(color: Colors.white70),
                        textAlign: TextAlign.center,
                      ),
                      if (_expiredInfo != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _expiredInfo!,
                          style: const TextStyle(color: Color(0xFFFFB74D)),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      if (_trialEndedInfo != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _trialEndedInfo!,
                          style: const TextStyle(color: Color(0xFFFFB74D)),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      if (_deviceId.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _deviceIdRow(),
                        const SizedBox(height: 12),
                        _deviceNote(),
                      ] else if (_deviceIdFailed) ...[
                        const SizedBox(height: 12),
                        const Text(
                          'شناسه خوانده نشد',
                          style: TextStyle(color: Colors.redAccent),
                          textAlign: TextAlign.center,
                        ),
                        TextButton(
                          onPressed: () =>
                              _loadDeviceId(forceRefresh: true),
                          child: const Text('تلاش دوباره'),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: TextField(
                          controller: _keyController,
                          textCapitalization: TextCapitalization.characters,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            letterSpacing: 1.5,
                          ),
                          decoration: InputDecoration(
                            hintText: 'TB-XXXX-XXXX-XXXX',
                            hintStyle: TextStyle(
                              color: Colors.white.withOpacity(0.4),
                            ),
                            filled: true,
                            fillColor: Colors.white.withOpacity(0.08),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: Colors.white.withOpacity(0.2),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: Colors.white.withOpacity(0.2),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                color: Color(0xFFB388FF),
                              ),
                            ),
                          ),
                          inputFormatters: [
                            _LicenseKeyFormatter(),
                          ],
                          onSubmitted: (_) => _activate(),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: const TextStyle(color: Color(0xFFFF8A80)),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 20),
                      _pricingCard(),
                      ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: widget.onBack ??
                              () => Navigator.of(context).maybePop(),
                          child: const Text(
                            'بازگشت',
                            style:
                                TextStyle(color: Color(0xFFB388FF)),
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const GuideScreen()),
                        ),
                        child: const Text(
                          'راهنما',
                          style: TextStyle(color: Color(0xFFB388FF)),
                        ),
                      ),
                      PurpleStyle.developerCredit(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}


/// License key auto-format (1.1.55): dash auto-inserted after
/// every 4 characters while typing or pasting, both platforms.
/// TB-XXXX-XXXX-XXXX (a bare 12-char key formats XXXX-XXXX-XXXX).
class _LicenseKeyFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    var raw = newValue.text
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '');
    // TB- prefix is automatic/fixed: user only types the
    // 4-4-4 groups; pasting with or without TB- both work.
    const prefix = 'TB';
    if (raw.startsWith('TB')) {
      raw = raw.substring(2);
    }
    if (raw.length > 12) raw = raw.substring(0, 12);
    final groups = <String>[
      prefix,
      for (var i = 0; i < raw.length; i += 4)
        raw.substring(i, i + 4 > raw.length ? raw.length : i + 4),
    ];
    final text = groups.join('-');
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
