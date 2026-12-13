import 'package:flutter/material.dart';
import '../widgets/loading_page.dart';
import '../services/geo_spoof_service.dart';
import '../services/proxy_service.dart';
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
  bool? _vpnConnected;
  bool _checkingIp = false;
  bool _ipChecked = false;

  // VPN local proxy (ProxyService): for VPNs that have neither a
  // System Proxy mode nor TUN mode — the app uses the VPN's local
  // proxy when the VPN is on, so the user does not have to change
  // the VPN. Applied at next launch (WebView2 reads it at startup).
  ProxySettings _proxy = const ProxySettings();
  final _proxyHostController = TextEditingController();
  final _proxyPortController = TextEditingController();
  bool _proxyTesting = false;
  bool? _proxyTestOk;

  @override
  void initState() {
    super.initState();
    _load();
    _checkIp();
  }

  Future<void> _load() async {
    try {
      settings = await store.load();
      _latController.text = settings.latitude.toString();
      _lngController.text = settings.longitude.toString();
      _proxy = await ProxyService.load();
      _proxyHostController.text = _proxy.host;
      _proxyPortController.text = _proxy.port.toString();
    } finally {
      // The screen must never stay a spinner forever if a store
      // read throws.
      if (mounted) setState(() => _loaded = true);
    }
  }

  @override
  void dispose() {
    _latController.dispose();
    _lngController.dispose();
    _proxyHostController.dispose();
    _proxyPortController.dispose();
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
        _vpnConnected = status.vpnConnected;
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
    final savedUsa = await store.save(settings);
    if (!savedUsa) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('ذخیره موقعیت انجام نشد — دوباره تلاش کنید.')),
        );
      }
      return;
    }
    _latController.text = '40.7128';
    _lngController.text = '-74.0060';
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('موقعیت روی نیویورک، آمریکا تنظیم و Fake GPS روشن شد.')),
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
    final savedLoc = await store.save(settings);
    if (!savedLoc) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('ذخیره موقعیت انجام نشد — دوباره تلاش کنید.')),
        );
      }
      return;
    }
    await _saveProxy(showMessage: false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('موقعیت ذخیره شد.')),
      );
      setState(() {});
    }
  }

  /// Build the proxy settings from what is CURRENTLY typed in the
  /// host/port fields (plus the current enabled/type, unless the
  /// caller overrides one). Returns null when the typed host/port
  /// are invalid — the same validation `_saveProxy` uses — so no
  /// caller can silently save the stale values loaded when this
  /// screen opened, and no caller can save an invalid address.
  ProxySettings? _currentProxy({bool? enabled, String? type}) {
    final host = _proxyHostController.text.trim();
    final port = int.tryParse(_proxyPortController.text.trim());
    if (host.isEmpty || port == null || port < 1 || port > 65535) {
      return null;
    }
    return _proxy.copyWith(
      enabled: enabled ?? _proxy.enabled,
      host: host,
      port: port,
      type: type ?? _proxy.type,
    );
  }

  /// Save the proxy fields (host/port/type + enabled flag). The
  /// proxy only takes effect after an app restart (WebView2 reads
  /// it at startup), so the caller tells the user that.
  Future<bool> _saveProxy({bool showMessage = true}) async {
    final next = _currentProxy();
    if (next == null) {
      if (showMessage && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('آدرس پروکسی درست نیست (میزبان و پورت ۱ تا ۶۵۵۳۵).')),
        );
      }
      return false;
    }
    _proxy = next;
    await ProxyService.save(_proxy);
    if (showMessage && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('پروکسی ذخیره شد — برای اعمال، برنامه را ببندید و دوباره باز کنید.')),
      );
      setState(() {});
    }
    return true;
  }

  /// Check whether the VPN's proxy is reachable at the entered
  /// address (a plain TCP connect). Tells the user if the VPN is
  /// actually up on that port.
  Future<void> _testProxy() async {
    final host = _proxyHostController.text.trim();
    final port = int.tryParse(_proxyPortController.text.trim());
    if (host.isEmpty || port == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('اول آدرس و پورت پروکسی را وارد کنید.')),
        );
      }
      return;
    }
    setState(() {
      _proxyTesting = true;
      _proxyTestOk = null;
    });
    final ok = await ProxyService.testProxy(host, port);
    if (mounted) {
      setState(() {
        _proxyTesting = false;
        _proxyTestOk = ok;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok
              ? 'پروکسی در دسترس است — فیلترشکن روی این آدرس روشن است.'
              : 'پروکسی در دسترس نیست — فیلترشکن را روشن کنید یا آدرس/پورت را چک کنید.'),
        ),
      );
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
      final vpn = _vpnConnected == true;
      if (info.isIran) {
        border = Colors.red;
        verdict = 'در معرض دید — آی‌پی شما ایران است!';
      } else if (vpn) {
        border = Colors.green;
        verdict = 'امن — با آی‌پی ${info.countryName} دیده می‌شوید و فیلترشکن وصل است.';
      } else {
        // Unreachable with vpnConnected derived from exit country
        // (non-Iran exit => vpn true); kept as a safe fallback.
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
            ? const Center(child: TurkLoading())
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
                          'با یک ضربه، موقعیت روی نیویورک، آمریکا تنظیم و Fake GPS روشن می‌شود — تا سایت‌ها شما را در آمریکا ببینند.',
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
                    title: const Text('Fake GPS (جعل موقعیت)'),
                    subtitle: const Text(
                        'وقتی روشن است، مرورگر داخلی به‌جای موقعیت واقعی، مختصات زیر را نشان می‌دهد.'),
                    value: settings.enabled,
                    onChanged: (v) async {
                      final previousEnabled = settings.enabled;
                      settings = GeoSpoofSettings(
                        enabled: v,
                        latitude: settings.latitude,
                        longitude: settings.longitude,
                      );
                      final savedToggle = await store.save(settings);
                      if (!savedToggle) {
                        // Revert the toggle — the UI must never show
                        // a value that did not persist (#46).
                        settings = GeoSpoofSettings(
                          enabled: previousEnabled,
                          latitude: settings.latitude,
                          longitude: settings.longitude,
                        );
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'ذخیره موقعیت انجام نشد — دوباره تلاش کنید.')),
                          );
                        }
                      }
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
                  const SizedBox(height: 24),
                  const Text('پروکسی فیلترشکن:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  const Text(
                    'اگر فیلترشکن شما حالت System Proxy یا TUN ندارد، آدرس پروکسی محلی آن را اینجا وارد کنید — با روشن بودن فیلترشکن، مرورگر داخلی اپ از همین پروکسی استفاده می‌کند و لازم نیست فیلترشکن را عوض کنید. (فقط ویندوز؛ در گوشی، فیلترشکن واقعی همه ترافیک اپ را خودش می‌برد.)',
                    style: TextStyle(color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('استفاده از پروکسی فیلترشکن'),
                    subtitle: const Text(
                        'وقتی روشن است، مرورگر داخلی از پروکسی زیر استفاده می‌کند.'),
                    value: _proxy.enabled,
                    onChanged: (v) async {
                      // Read the host/port the user just typed, not
                      // the stale values loaded when the screen
                      // opened. Invalid typing is rejected with a
                      // message and the toggle reverts (_proxy is
                      // unchanged, so setState redraws the old value).
                      final next = _currentProxy(enabled: v);
                      if (next == null) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'آدرس پروکسی درست نیست (میزبان و پورت ۱ تا ۶۵۵۳۵).')),
                          );
                        }
                        setState(() {});
                        return;
                      }
                      _proxy = next;
                      await ProxyService.save(_proxy);
                      setState(() {});
                    },
                  ),
                  TextField(
                    controller: _proxyHostController,
                    decoration: const InputDecoration(
                      labelText: 'میزبان پروکسی',
                      hintText: '127.0.0.1',
                    ),
                    textDirection: TextDirection.ltr,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _proxyPortController,
                    decoration: const InputDecoration(
                      labelText: 'پورت پروکسی',
                      hintText: '1080',
                    ),
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _proxy.type,
                    decoration: const InputDecoration(
                      labelText: 'نوع پروکسی',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'socks5',
                        child: Text('SOCKS5 (معمول V2Ray/Xray)'),
                      ),
                      DropdownMenuItem(
                        value: 'http',
                        child: Text('HTTP (معمول Clash)'),
                      ),
                    ],
                    onChanged: (v) async {
                      if (v == null) return;
                      // Same as the proxy switch: save the host/port
                      // currently typed, together with the new type —
                      // never re-save the stale loaded values.
                      final next = _currentProxy(type: v);
                      if (next == null) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'آدرس پروکسی درست نیست (میزبان و پورت ۱ تا ۶۵۵۳۵).')),
                          );
                        }
                        setState(() {});
                        return;
                      }
                      _proxy = next;
                      await ProxyService.save(_proxy);
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: _proxyTesting ? null : _testProxy,
                    child: Text(_proxyTesting
                        ? 'در حال تست…'
                        : 'تست پروکسی'),
                  ),
                  if (_proxyTestOk != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _proxyTestOk!
                          ? 'پروکسی در دسترس است.'
                          : 'پروکسی در دسترس نیست.',
                      style: TextStyle(
                        color: _proxyTestOk!
                            ? Colors.green
                            : Colors.red,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  const Text(
                    'توجه: تغییر پروکسی بعد از بستن و باز کردن دوباره برنامه اعمال می‌شود.',
                    style: TextStyle(color: Colors.grey),
                  ),
                ],
              ),
      ),
    );
  }
}
