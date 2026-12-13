import 'dart:io';
import '../widgets/loading_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/license_service.dart';
import '../services/trial_service.dart';
import 'purple_style.dart';

/// Devices: this device and how it is identified. TurkBot has no
/// team server and no cross-device sync, so only this device can
/// ever be listed here. Pairing another device is not implemented:
/// the button copies this device's id so the user can send it to
/// the Telegram bot or another device — it does not claim a
/// pairing happened.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  final _license = LicenseService();

  String _deviceId = '';
  bool _hasLicense = false;
  DateTime? _expiry;
  String? _plan;
  int _trialRemaining = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var deviceId = '';
    var hasLicense = false;
    DateTime? expiry;
    String? plan;
    var trialRemaining = 0;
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
        _deviceId = deviceId;
        _hasLicense = hasLicense;
        _expiry = expiry;
        _plan = plan;
        _trialRemaining = trialRemaining;
        _loading = false;
      });
    }
  }

  String get _licenseLine {
    if (_hasLicense) {
      final planName =
          _plan == null ? '' : LicenseService.planDisplayName(_plan!);
      final date = _expiry == null
          ? ''
          : ' تا ${_expiry!.year}/${_expiry!.month}/${_expiry!.day}';
      return 'لایسنس فعال است${
          planName.isEmpty ? '' : ' ($planName)'}'
          '$date';
    }
    if (_trialRemaining > 0) {
      return 'دوره رایگان: $_trialRemaining ثانیه مانده';
    }
    return 'دوره رایگان تمام شده است؛ لایسنس لازم است';
  }

  Future<void> _reloadDeviceId() async {
    final id =
        await LicenseService.deviceId(forceRefresh: true);
    if (mounted) setState(() => _deviceId = id);
  }

  Future<void> _copyDeviceId() async {
    if (_deviceId.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _deviceId));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('شناسه دستگاه'),
          content: const Text(
            'شناسه دستگاه کپی شد. آن را برای ربات تلگرام بفرستید تا برای همین دستگاه لایسنس صادر کند.\n\nجفت کردن دستگاه هنوز پیاده نشده است — هیچ دستگاهی با این کار به حساب شما وصل نمی‌شود.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('فهمیدم'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(color: PurpleStyle.labelText),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: PurpleStyle.titleText),
              textDirection: value.contains(RegExp(r'[A-Za-z0-9-]'))
                  ? TextDirection.ltr
                  : TextDirection.rtl,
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
        appBar: AppBar(
          backgroundColor: PurpleStyle.bgTop,
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('دستگاه‌ها'),
        ),
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            color: PurpleStyle.bgBottom,
            child: FilledButton.icon(
              onPressed: _deviceId.isEmpty ? null : _copyDeviceId,
              icon: const Icon(Icons.devices_other),
              label: const Text('کپی شناسه دستگاه'),
              style: FilledButton.styleFrom(
                backgroundColor: PurpleStyle.accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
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
                    PurpleStyle.sectionHeader('این دستگاه'),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: PurpleStyle.glass(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: PurpleStyle.accent
                                      .withOpacity(0.25),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Platform.isAndroid
                                      ? Icons.smartphone
                                      : Icons.computer,
                                  color: PurpleStyle.lavender,
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Text(
                                  'این دستگاه',
                                  style: TextStyle(
                                    color: PurpleStyle.titleText,
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: PurpleStyle.okGreen
                                      .withOpacity(0.18),
                                  borderRadius:
                                      BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  'متصل',
                                  style: TextStyle(
                                    color: PurpleStyle.okGreen,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          _infoRow(
                            'سیستم‌عامل',
                            '${Platform.operatingSystem} '
                            '${Platform.operatingSystemVersion}',
                          ),
                          Row(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              const SizedBox(
                                width: 110,
                                child: Text(
                                  'شناسه دستگاه',
                                  style: TextStyle(
                                      color: PurpleStyle.labelText),
                                ),
                              ),
                              Expanded(
                                child: SelectableText(
                                  _deviceId.isEmpty
                                      ? 'شناسه خوانده نشد'
                                      : _deviceId,
                                  textDirection: TextDirection.ltr,
                                  style: const TextStyle(
                                      color: PurpleStyle.titleText),
                                ),
                              ),
                              // Finding 45: retry reading the id;
                              // Copy stays disabled until it is
                              // non-empty.
                              if (_deviceId.isEmpty)
                                TextButton(
                                  onPressed: _reloadDeviceId,
                                  child: const Text('تلاش دوباره'),
                                ),
                              IconButton(
                                icon: const Icon(Icons.copy,
                                    size: 18,
                                    color: PurpleStyle.lavender),
                                tooltip: 'کپی شناسه دستگاه',
                                onPressed: _deviceId.isEmpty
                                    ? null
                                    : () async {
                                        await Clipboard.setData(
                                          ClipboardData(
                                              text: _deviceId),
                                        );
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                  'شناسه دستگاه کپی شد.'),
                                            ),
                                          );
                                        }
                                      },
                              ),
                            ],
                          ),
                          _infoRow('وضعیت', _licenseLine),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: PurpleStyle.glass(),
                      // Finding 48 (wording only): pairing is NOT
                      // implemented — say so honestly instead of
                      // implying other devices will appear here.
                      child: Text(
                        _deviceId.isEmpty
                            ? 'جفت‌کردن دستگاه هنوز پیاده نشده — شناسه این دستگاه خوانده نشد (دکمه «تلاش دوباره» را بزنید).'
                            : 'جفت‌کردن دستگاه هنوز پیاده نشده — شناسه این دستگاه: $_deviceId (کپی)',
                        style: const TextStyle(
                            color: PurpleStyle.labelText),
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
