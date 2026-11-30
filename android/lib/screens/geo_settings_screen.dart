import 'package:flutter/material.dart';
import '../services/geo_spoof_service.dart';
import '../services/vpn_guard_service.dart';

/// Manual geo-spoof controls: on/off, latitude, longitude, presets.
/// Applied to the in-app WebView on every page load.
class GeoSettingsScreen extends StatefulWidget {
  const GeoSettingsScreen({super.key});
  @override
  State<GeoSettingsScreen> createState() => _GeoSettingsScreenState();
}

class _GeoSettingsScreenState extends State<GeoSettingsScreen> {
  final store = GeoSpoofStore();
  GeoSpoofSettings settings = const GeoSpoofSettings();
  final _latController = TextEditingController();
  final _lngController = TextEditingController();
  bool _loaded = false;
  // IP checker state (VpnGuardService.checkStatus).
  IpInfo? _ipInfo;
  bool? _vpnTransport;
  bool _checkingIp = false;
  bool _ipChecked = false;

  @override
  void initState() {
    super.initState();
    _load();
    _checkIp();
  }

  Future<void> _load() async {
    settings = await store.load();
    _latController.text = settings.latitude.toString();
    _lngController.text = settings.longitude.toString();
    if (mounted) setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  Future<void> _checkIp() async {
    setState(() => _checkingIp = true);
    final status = await VpnGuardService().checkStatus();
    if (mounted) {
      setState(() {
        _checkingIp = false;
        _ipChecked = true;
        _ipInfo = status.ipInfo;
        _vpnTransport = status.vpnTransport;
      });
    }
  }

  /// One tap: spoofed location becomes New York, USA (40.7128,
  /// -74.0060) and the spoof turns on — so sites see the user in
  /// the USA. The IP itself still comes from the device's VPN; this
  /// only sets the browser's reported coordinates.
  Future<void> _setUsa() async {
    settings = const GeoSpoofSettings(
      enabled: true,
      latitude: 40.7128,
      longitude: -74.0060,
    );
    await store.save(settings);
    _latController.text = '40.7128';
    _lngController.text = '-74.0060';
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('موقعیت روی نیویورک، آمریکا تنظیم و جعل موقعیت روشن شد.')),
      );
      setState(() {});
    }
  }

  Future<void> _save() async {
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());
    if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('مختصات درست نیست (عرض −۹۰ تا ۹۰، طول −۱۸۰ تا ۱۸۰).')),
      );
      return;
    }
    settings = GeoSpoofSettings(
      enabled: settings.enabled,
      latitude: lat,
      longitude: lng,
    );
    await store.save(settings);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('موقعیت ذخیره شد.')),
      );
      setState(() {});
    }
  }

  /// Current public IP / country / VPN status, with a plain verdict:
  /// green when the exit IP is non-Iranian and a VPN transport is
  /// up, red when the IP is Iranian, amber when no VPN is detected.
  Widget _ipCheckerCard() {
    final Color border;
    final String verdict;
    final List<Widget> lines;
    if (_checkingIp && !_ipChecked) {
      border = Colors.grey;
      verdict = 'در حال بررسی…';
      lines = const [Text('در حال خواندن آی‌پی عمومی…')];
    } else if (!_ipChecked) {
      border = Colors.grey;
      verdict = 'هنوز بررسی نشده است.';
      lines = const [Text('دکمه «بررسی دوباره آی‌پی» را بزنید.')];
    } else if (_ipInfo == null) {
      border = Colors.orange;
      verdict = 'آی‌پی خوانده نشد.';
      lines = const [
        Text('هیچ‌کدام از سرویس‌های بررسی آی‌پی پاسخ ندادند.'),
        Text(
            'اینترنت و فیلترشکن را بررسی کنید و دوباره تلاش کنید. اگر فیلترشکن شما حالت پروکسی دارد، آن را روی حالت TUN بگذارید تا ترافیک اپ از فیلترشکن عبور کند.'),
      ];
    } else {
      final info = _ipInfo!;
      final vpn = _vpnTransport == true;
      if (info.isIran) {
        border = Colors.red;
        verdict = 'در معرض دید — آی‌پی شما ایران است!';
      } else if (vpn) {
        border = Colors.green;
        verdict = 'امن — با آی‌پی ${info.countryName} دیده می‌شوید و فیلترشکن وصل است.';
      } else {
        border = Colors.orange;
        verdict = 'فیلترشکن شناسایی نشد — آی‌پی شما ${info.countryName} است.';
      }
      lines = [
        Text('آی‌پی عمومی: ${info.ip}', textDirection: TextDirection.ltr),
        Text('کشور: ${info.countryName} (${info.countryCode})'),
        Text(vpn ? 'فیلترشکن: وصل است' : 'فیلترشکن: وصل نیست'),
      ];
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(verdict,
              style: TextStyle(
                  fontWeight: FontWeight.bold, color: border)),
          const SizedBox(height: 6),
          ...lines,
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
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('موقعیت جغرافیایی'),
        ),
        // Main actions live in a sticky bottom bar (top/bottom of the
        // page, never in the middle of the scrollable content).
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ElevatedButton(
                  onPressed: _save,
                  child: const Text('ذخیره'),
                ),
                const SizedBox(height: 8),
                ElevatedButton(
                  onPressed: _checkingIp ? null : _checkIp,
                  child: Text(
                      _checkingIp ? 'در حال بررسی…' : 'بررسی دوباره آی‌پی'),
                ),
              ],
            ),
          ),
        ),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // USA, one tap: New York coordinates + spoof on.
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border:
                          Border.all(color: const Color(0xFFFFD54F)),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('موقعیت آمریکا (پیش‌فرض امن)',
                            style:
                                TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        const Text(
                          'با یک ضربه، موقعیت روی نیویورک، آمریکا تنظیم و جعل موقعیت روشن می‌شود — تا سایت‌ها شما را در آمریکا ببینند.',
                          style:
                              TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        ElevatedButton(
                          onPressed: _setUsa,
                          child: const Text(
                              'تنظیم روی آمریکا (نیویورک)'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    title: const Text('جعل موقعیت (Geo Spoof)'),
                    subtitle: const Text(
                        'وقتی روشن است، مرورگر داخلی به‌جای موقعیت واقعی، مختصات زیر را نشان می‌دهد.'),
                    value: settings.enabled,
                    onChanged: (v) async {
                      settings = GeoSpoofSettings(
                        enabled: v,
                        latitude: settings.latitude,
                        longitude: settings.longitude,
                      );
                      await store.save(settings);
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _latController,
                    decoration: const InputDecoration(
                      labelText: 'عرض جغرافیایی (Latitude)',
                      hintText: '31.0',
                    ),
                    keyboardType:
                        const TextInputType.numberWithOptions(signed: true, decimal: true),
                    textDirection: TextDirection.ltr,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _lngController,
                    decoration: const InputDecoration(
                      labelText: 'طول جغرافیایی (Longitude)',
                      hintText: '-100.0',
                    ),
                    keyboardType:
                        const TextInputType.numberWithOptions(signed: true, decimal: true),
                    textDirection: TextDirection.ltr,
                  ),
                  const SizedBox(height: 12),
                  const Text('مکان‌های آماده:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final e in geoPresets.entries)
                        ActionChip(
                          label: Text(e.key),
                          onPressed: () {
                            _latController.text = e.value.$1.toString();
                            _lngController.text = e.value.$2.toString();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  const Text('بررسی آی‌پی و فیلترشکن:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  _ipCheckerCard(),
                  const SizedBox(height: 16),
                  const Text(
                    'توضیح: این اپ فیلترشکن نمی‌سازد؛ آی‌پی از شبکه یا فیلترشکن دستگاه می‌آید. جعل موقعیت فقط مختصات گزارش‌شده به سایت‌ها را عوض می‌کند. برای اینکه آی‌پی شما آمریکا باشد، فیلترشکن آمریکا را روشن کنید و اینجا بررسی کنید.',
                    style: TextStyle(color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'توضیح: این جعل موقعیت فقط در مرورگر داخلی اپ کار می‌کند. در تب کروم یا کروم کامپیوتر، از افزونه واقعی Geo Spoof کروم استفاده کنید.',
                    style: TextStyle(color: Colors.grey),
                  ),
                ],
              ),
      ),
    );
  }
}
