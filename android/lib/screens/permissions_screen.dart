import 'package:flutter/foundation.dart';
import '../widgets/loading_page.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'agent_chat_screen.dart';
import '../services/api_client.dart';

/// Device permissions, turned on by the user by hand.
///
/// Each row shows the current state and a button: "فعال کردن" asks
/// for the permission; if it was denied permanently, the button opens
/// the app's system settings page instead. Nothing is requested
/// automatically — the user taps each one.
///
/// Only permissions the app really uses are listed here (and only
/// these are declared in the Android manifest — see
/// .github/workflows/android.yml). Phone/SMS/contacts/calendar/
/// location are NOT here on purpose: the app has no such feature,
/// and declaring them makes Play Protect flag the sideloaded APK.
/// Location is spoofed by a JavaScript override, not by the GPS.
class _PermissionRow {
  final String title;
  final String description;
  final Permission permission;
  final IconData icon;
  const _PermissionRow(this.title, this.description, this.permission, this.icon);
}

const _rows = [
  _PermissionRow('میکروفون', 'برای صحبت با دستیار صوتی', Permission.microphone,
      Icons.mic),
  _PermissionRow('دوربین', 'برای عکس و ویدیو', Permission.camera, Icons.camera_alt),
  _PermissionRow('حافظه', 'برای ذخیره و خواندن فایل‌ها و عکس‌ها',
      Permission.photos, Icons.folder),
  _PermissionRow('اعلان‌ها', 'برای خبر دادن رویدادها', Permission.notification,
      Icons.notifications),
];

class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});
  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen>
    with WidgetsBindingObserver {
  final _statuses = <Permission, PermissionStatus>{};
  bool _loaded = false;
  bool _gmailConnected = false;

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from system settings / Gmail login: re-read states
  /// so «فعال است» / «وارد شده ✓» appear without reopening.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final accounts = await ApiClient().listAccounts();
      _gmailConnected = accounts.any((a) =>
          a.providerSlug == 'gmail' && a.status == 'connected');
    } catch (_) {}
    if (!_isAndroid) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    try {
      for (final row in _rows) {
        try {
          _statuses[row.permission] = await row.permission.status;
        } catch (_) {
          // One bad permission must not kill the loop or leave
          // the screen on a spinner forever.
        }
      }
    } finally {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _request(_PermissionRow row) async {
    try {
      var status = await row.permission.request();
      // حافظه fallback: older Android grants via storage;
      // Android 13+ via photos (declared READ_MEDIA_IMAGES).
      if (!status.isGranted && row.permission == Permission.photos) {
        final legacy = await Permission.storage.request();
        if (legacy.isGranted) status = legacy;
      }
      _statuses[row.permission] = status;
      if (status.isPermanentlyDenied && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('این مجوز دائمی رد شده است؛ از تنظیمات اپ فعالش کنید.')),
        );
        await openAppSettings();
        _refresh();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('درخواست مجوز انجام نشد. دوباره تلاش کنید.')),
        );
      }
    }
    if (mounted) setState(() {});
  }

  String _statusLabel(PermissionStatus? s) {
    if (s == null) return 'نامشخص';
    if (s.isGranted) return 'فعال است';
    if (s.isPermanentlyDenied) return 'رد دائمی — از تنظیمات';
    if (s.isDenied) return 'فعال نشده';
    return 'محدود';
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
          title: const Text('مجوزهای دستگاه'),
          actions: [
            if (_isAndroid)
              IconButton(
                icon: const Icon(Icons.settings),
                tooltip: 'تنظیمات اپ',
                onPressed: openAppSettings,
              ),
          ],
        ),
        body: !_loaded
            ? const Center(child: TurkLoading())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (!_isAndroid)
                    const Text(
                      'روی ویندوز، دوربین و میکروفون از تنظیمات ویندوز داده می‌شوند (Settings → Privacy & security → Camera / Microphone)؛ این صفحه فقط ورود به جیمیل را دارد. مجوز دوربین/میکروفون داخل مرورگر، هنگام باز شدن فضای کاری از شما پرسیده می‌شود.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  if (_isAndroid)
                    const Text(
                      'هر مجوز را خودتان با دکمه‌اش فعال کنید. اگر مجوزی دائمی رد شده باشد، دکمه‌اش شما را به تنظیمات اپ می‌برد.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  const SizedBox(height: 12),
                  if (_isAndroid)
                    for (final row in _rows)
                      ListTile(
                        leading: Icon(row.icon),
                        title: Text(row.title),
                        subtitle: Text(
                            '${row.description} • ${_statusLabel(_statuses[row.permission])}'),
                        trailing: ElevatedButton(
                          onPressed: _statuses[row.permission]?.isGranted == true
                              ? null
                              : () async {
                                  if (_statuses[row.permission]
                                          ?.isPermanentlyDenied ==
                                      true) {
                                    await openAppSettings();
                                    _refresh();
                                  } else {
                                    _request(row);
                                  }
                                },
                          child: Text(
                              _statuses[row.permission]?.isPermanentlyDenied == true
                                  ? 'تنظیمات'
                                  : 'فعال کردن'),
                        ),
                      ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.mail),
                    title: const Text('دسترسی به جیمیل'),
                    subtitle: Text(_gmailConnected
                        ? 'جیمیل وارد شده و ثبت شده است ✓'
                        : 'جیمیل مجوز دستگاه نیست؛ ورود به حساب است. در بخش جیمیل برنامه وارد شوید تا ثبت شود.'),
                    trailing: ElevatedButton(
                      onPressed: _gmailConnected
                          ? null
                          : () async {
                              // 1.1.71: Gmail opens INSIDE TurkBot
                              // (its own workspace/profile), never
                              // external Chrome. Find-or-create the
                              // gmail account, open it, refresh on
                              // return so «وارد شده ✓» registers.
                              try {
                                final accounts =
                                    await ApiClient().listAccounts();
                                final gmailList = accounts
                                    .where((a) => a.providerSlug == 'gmail')
                                    .toList();
                                var gmail =
                                    gmailList.isEmpty ? null : gmailList.first;
                                gmail ??= await ApiClient()
                                    .createAccount('gmail', 'جیمیل');
                                if (!mounted) return;
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => AgentChatScreen(
                                      account: gmail!,
                                      onAccountChanged: _refresh,
                                    ),
                                  ),
                                );
                                await _refresh();
                              } catch (_) {
                                if (mounted) {
                                  ScaffoldMessenger.of(context)
                                      .showSnackBar(const SnackBar(
                                          content: Text(
                                              'جیمیل داخل برنامه باز نشد. دوباره تلاش کنید.')));
                                }
                              }
                            },
                      child: Text(_gmailConnected ? 'وارد شده ✓' : 'ورود به جیمیل'),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
