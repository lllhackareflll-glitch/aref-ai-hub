import 'package:flutter/material.dart';

import '../models/account.dart';
import '../services/activity_service.dart';
import '../services/api_client.dart';
import '../services/department_service.dart';
import '../services/geo_spoof_service.dart';
import '../services/license_service.dart';
import '../services/provider_urls.dart';
import '../services/settings_service.dart';
import '../widgets/editable_avatar.dart';

/// Shared add/edit account dialogs, extracted from the old
/// dashboard so every screen uses the same flow: provider
/// dropdown, name, URL for a custom website, model, department,
/// browser choice and the VPN kill switch. Validation messages
/// match the dashboard's originals, and every dialog is RTL.
class AccountDialogs {
  AccountDialogs._();

  static const _browsers = {
    'auto': 'خودکار (تنظیمات)',
    'chrome': 'کروم (خارجی)',
    'kiwi': 'کیوی (خارجی، افزونه‌دار)',
    'firefox': 'فایرفاکس (خارجی)',
  };

  /// Avatar colours offered in the edit dialog (the same palette
  /// the account's deterministic colour is drawn from).
  static const _avatarColors = <int>[
    0xFF8B5CF6,
    0xFF34D399,
    0xFF60A5FA,
    0xFFF59E0B,
    0xFF14B8A6,
    0xFFF472B6,
    0xFFF87171,
    0xFFA78BFA,
  ];

  /// Profile-photo picker row, shared by the add and edit
  /// dialogs: [EditableAvatar] (tap = pick a photo, × badge =
  /// remove it; the brand logo / letter shows when there is no
  /// photo). [onPicked] receives the saved path, or null to
  /// clear — the caller saves it on the account (add: the
  /// post-create save; edit: the verified save in the dialog),
  /// so the photo survives app restarts.
  static Widget _avatarPickerRow(
    BuildContext context, {
    required String slug,
    required String? avatarPath,
    required String name,
    required ValueChanged<String?> onPicked,
  }) {
    return Row(
      children: [
        EditableAvatar.forService(
          slug: slug,
          avatarPath: avatarPath,
          name: name.trim().isEmpty ? '؟' : name.trim(),
          onChanged: onPicked,
          radius: 24,
          prefix: 'account-avatar',
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'عکس پروفایل',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 4),
              Text(
                'روی عکس بزنید تا عکس پروفایل را انتخاب کنید — عکس یا گیف متحرک (حداکثر ۵ مگابایت)؛ بدون عکس، لوگوی سرویس نشان داده می‌شود.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Custom app-icon picker row, shared by the add and edit
  /// dialogs: [EditableAvatar] (tap = pick a photo or animated
  /// GIF, × badge = remove it; the brand logo shows when there
  /// is no custom icon). The icon is saved on THIS account only
  /// ([AgentAccount.customIconPath]) and overrides the brand
  /// logo on the app tiles — other accounts of the same service
  /// keep their own icon (or the brand logo). It never replaces
  /// the profile photo above: on the roster / chat header the
  /// photo still wins; on the Apps page the icon wins.
  static Widget _appIconPickerRow(
    BuildContext context, {
    required String slug,
    required String? customIconPath,
    required String name,
    required ValueChanged<String?> onPicked,
  }) {
    return Row(
      children: [
        EditableAvatar.forService(
          slug: slug,
          avatarPath: customIconPath,
          name: name.trim().isEmpty ? '؟' : name.trim(),
          onChanged: onPicked,
          radius: 24,
          prefix: 'app-icon',
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'آیکون اپ (اختیاری)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 4),
              Text(
                'روی آیکون بزنید تا آیکون این حساب را عوض کنید — عکس یا گیف متحرک (حداکثر ۵ مگابایت)؛ بدون آیکون، لوگوی سرویس نشان داده می‌شود. فقط همین حساب عوض می‌شود، نه بقیه حساب‌های این سرویس.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static List<String> _modelsOf(String provider) =>
      providerInfoFor(provider)?.models ?? const [];

  /// Providers that can be added as an account (a web workspace).
  /// API-only providers (e.g. ModelGo) have no website, so an
  /// account for them would open to nothing — they are set up in
  /// the Vault instead (Settings → هوش مصنوعی / صندوق).
  static Iterable<MapEntry<String, String>> get _addableProviders =>
      providerLabels.entries.where(
          (e) => providerInfoFor(e.key)?.kind != 'api');

  /// The user only types a domain (e.g. `google.com`) — `https://`
  /// is added behind the scenes. A typed `http://` is upgraded to
  /// `https://`, matching the app's https-only rule. A full URL
  /// pasted with its scheme is kept as-is.
  static String _normalizeAccountUrl(String url) {
    var u = url.trim();
    if (u.isEmpty) return u;
    if (u.startsWith('http://')) {
      u = 'https://${u.substring('http://'.length)}';
    } else if (!u.startsWith('https://')) {
      u = 'https://$u';
    }
    return u;
  }

  /// Finding 55: a custom URL must have a real host. The user
  /// only types the domain — the scheme is added by
  /// [_normalizeAccountUrl] behind the scenes. For a named
  /// provider the host must match that provider's own site;
  /// 'generic' accepts any https host.
  /// Returns the error string, or null when the URL is valid.
  static String? _validateAccountUrl(String providerSlug, String url) {
    final u = _normalizeAccountUrl(url);
    if (u.isEmpty) {
      return 'آدرس را وارد کنید — مثلاً google.com';
    }
    final host = Uri.tryParse(u)?.host ?? '';
    if (host.isEmpty || (!host.contains('.') && host != 'localhost')) {
      return 'آدرس معتبر نیست — فقط نام دامنه را بنویسید، مثلاً google.com';
    }
    if (providerSlug != 'generic') {
      final expected =
          Uri.tryParse(providerUrls[providerSlug] ?? '')?.host ?? '';
      if (expected.isNotEmpty &&
          host != expected &&
          !host.endsWith('.$expected')) {
        return 'آدرس باید متعلق به ارائه‌دهنده باشد';
      }
    }
    return null;
  }

  /// Add-account dialog. [initialProvider] pre-selects a service
  /// ('generic' for the "add website" flow). [departmentId]
  /// pre-selects a department (from a department's ⋯ menu).
  /// Returns the created account, or null on cancel / failed
  /// validation.
  static Future<AgentAccount?> showAddAccount(
    BuildContext context, {
    String initialProvider = 'muse',
    String? departmentId,
  }) async {
    final api = ApiClient();
    final settings = await AppSettingsStore().load();
    final departments = await DepartmentStore().list();
    String provider =
        _addableProviders.any((e) => e.key == initialProvider)
            ? initialProvider
            : 'muse';
    String? model;
    String? deptId = departmentId;
    String? geoPreset;
    if (deptId != null && !departments.any((d) => d.id == deptId)) {
      deptId = null;
    }
    String browser = 'auto';
    bool requireVpn = settings.defaultRequireVpn;
    bool useVpnTunnel = true;
    String? avatarPath;
    String? customIconPath;
    // WhatsApp Web only shows its QR login under a desktop user
    // agent — the preset turns desktop mode on.
    bool desktopMode = provider == 'whatsapp';
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    // Finding 55: visible validation state, shown inline under
    // the fields (never only as a SnackBar after the dialog
    // closed). The submit button stays disabled while the name
    // is empty or the URL is invalid.
    String? nameError;
    String? urlError;

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) {
            final models = _modelsOf(provider);
            // Recompute the inline errors on every rebuild.
            nameError = nameController.text.trim().isEmpty
                ? 'نام حساب را وارد کنید.'
                : null;
            urlError = provider == 'generic'
                ? _validateAccountUrl(
                    provider, urlController.text.trim())
                : null;
            final canSubmit =
                nameError == null && urlError == null;
            return AlertDialog(
              title: const Text('افزودن حساب'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      value: provider,
                      decoration:
                          const InputDecoration(labelText: 'سرویس'),
                      items: _addableProviders
                          .map((e) => DropdownMenuItem(
                                value: e.key,
                                child: Text(e.key == 'whatsapp'
                                    ? 'واتساپ وب'
                                    : e.value),
                              ))
                          .toList(),
                      onChanged: (v) => setDialogState(() {
                        provider = v ?? 'muse';
                        // The model belongs to the old provider.
                        model = null;
                        // WhatsApp Web only shows its QR login
                        // under a desktop user agent.
                        if (provider == 'whatsapp') desktopMode = true;
                      }),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'نام حساب',
                        hintText: 'مثلاً Muse شخصی',
                      ),
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    if (nameError != null) ...[
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          nameError!,
                          style: const TextStyle(color: Colors.red),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    _avatarPickerRow(
                      context,
                      slug: provider,
                      avatarPath: avatarPath,
                      name: nameController.text.trim(),
                      onPicked: (p) =>
                          setDialogState(() => avatarPath = p),
                    ),
                    const SizedBox(height: 12),
                    _appIconPickerRow(
                      context,
                      slug: provider,
                      customIconPath: customIconPath,
                      name: nameController.text.trim(),
                      onPicked: (p) =>
                          setDialogState(() => customIconPath = p),
                    ),
                    if (provider == 'generic') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: urlController,
                        decoration: const InputDecoration(
                          labelText: 'آدرس وب‌سایت',
                          hintText: 'google.com',
                        ),
                        textDirection: TextDirection.ltr,
                        onChanged: (_) => setDialogState(() {}),
                      ),
                      if (urlError != null) ...[
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            urlError!,
                            style: const TextStyle(color: Colors.red),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        'فقط نام دامنه را بنویسید — مثلاً google.com؛ https:// خودش پشت پرده اضافه می‌شود. هر سایتی را با آدرسش اضافه کنید — مثلاً جیمیل، تلگرام وب یا هر وب‌اپ دیگری. داخل TurkBot با پروفایل جداگانه خودش باز می‌شود.',
                        style: TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      value: model,
                      decoration:
                          const InputDecoration(labelText: 'مدل'),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('خودکار'),
                        ),
                        for (final m in models)
                          DropdownMenuItem<String?>(
                            value: m,
                            child: Text(m),
                          ),
                      ],
                      onChanged: (v) =>
                          setDialogState(() => model = v),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      value: deptId,
                      decoration: const InputDecoration(
                          labelText: 'دپارتمان'),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('بدون دپارتمان'),
                        ),
                        for (final d in departments)
                          DropdownMenuItem<String?>(
                            value: d.id,
                            child: Text(d.name),
                          ),
                      ],
                      onChanged: (v) =>
                          setDialogState(() => deptId = v),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      value: geoPreset,
                      decoration: const InputDecoration(
                          labelText: 'موقعیت'),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('پیش‌فرض (تنظیمات عمومی)'),
                        ),
                        for (final e
                            in GeoSpoofSettings.presetLabels.entries)
                          DropdownMenuItem<String?>(
                            value: e.key,
                            child: Text(e.value),
                          ),
                      ],
                      onChanged: (v) =>
                          setDialogState(() => geoPreset = v),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'موقعیت این حساب در مرورگر داخلی: «خاموش» یعنی سایت موقعیت واقعی را می‌بیند و منوی کشورش روی کشور خودتان می‌ایستد، نه آمریکا.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: browser,
                      decoration: const InputDecoration(
                          labelText:
                              'مرورگر خارجی (برای دکمه باز کردن خارجی)'),
                      items: _browsers.entries
                          .map((e) => DropdownMenuItem(
                                value: e.key,
                                child: Text(e.value),
                              ))
                          .toList(),
                      onChanged: (v) =>
                          setDialogState(() => browser = v ?? 'auto'),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      title: const Text('استفاده از فیلترشکن (تونل)'),
                      subtitle: const Text(
                          'خاموش = این بخش مستقیم و بدون تونل وصل می‌شود و گیت فیلترشکن ندارد.'),
                      value: useVpnTunnel,
                      onChanged: (v) =>
                          setDialogState(() => useVpnTunnel = v),
                    ),
                    SwitchListTile(
                      title: const Text('فقط با فیلترشکن باز شود'),
                      subtitle: const Text(
                          'اگر فیلترشکن وصل نباشد، این حساب اصلاً باز نمی‌شود تا آی‌پی و لوکیشن لو نرود.'),
                      value: requireVpn,
                      onChanged: (v) =>
                          setDialogState(() => requireVpn = v),
                    ),
                    SwitchListTile(
                      title: const Text(
                          'حالت دسکتاپ (User-Agent دسکتاپ)'),
                      subtitle: const Text(
                          'برای واتساپ وب روشن بماند — واتساپ وب با مرورگر موبایل کد QR نشان نمی‌دهد.'),
                      value: desktopMode,
                      onChanged: (v) =>
                          setDialogState(() => desktopMode = v),
                    ),
                    if (provider == 'whatsapp') ...[
                      const SizedBox(height: 4),
                      const Text(
                        'کد QR را با واتساپ گوشی‌ات اسکن کن — از بخش Linked Devices. در ایران بدون فیلترشکن باز نمی‌شود؛ «فقط با فیلترشکن باز شود» را هم روشن کن.',
                        style:
                            TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 8),
                    const Text(
                      'هر حساب در مرورگر داخلی پروفایل جداگانه خودش را دارد و ورودش با حساب‌های دیگر قاطی نمی‌شود.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('لغو'),
                ),
                ElevatedButton(
                  // Finding 55: disabled while the name is empty
                  // or the URL is invalid.
                  onPressed: canSubmit
                      ? () => Navigator.pop(context, true)
                      : null,
                  child: const Text('افزودن'),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (result != true) return null;
    final name = nameController.text.trim();
    if (name.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('نام حساب را وارد کنید.')),
        );
      }
      return null;
    }
    String? websiteUrl;
    if (provider == 'generic') {
      // The user typed only the domain — the scheme is added
      // behind the scenes, so the stored URL is always https.
      websiteUrl = _normalizeAccountUrl(urlController.text.trim());
      // Finding 55 (backstop — the dialog already enforces it):
      // https only, with a real host.
      final urlProblem = _validateAccountUrl(provider, websiteUrl);
      if (urlProblem != null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(urlProblem)),
          );
        }
        return null;
      }
    }
    // Free-plan gate: one account each for Telegram/WhatsApp/
    // Rubika/Muse; more needs a paid license.
    final existing = await api.listAccounts();
    final plan = await LicenseService().currentPlan();
    final paid = plan != null && plan.valid && !plan.expired;
    if (!LicenseService.freePlanAllows(
      providerSlug: provider,
      existingCountForProvider:
          existing.where((a) => a.providerSlug == provider).length,
      hasPaidPlan: paid,
    )) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(LicenseService.freePlanLimitMessage)),
        );
      }
      return null;
    }
    try {
      final created = await api.createAccount(provider, name,
          websiteUrl: websiteUrl,
          region: settings.defaultRegion,
          browser: browser,
          requireVpn: requireVpn);
      // createAccount has no model/department/location/avatar/
      // desktop parameters, so they are applied with a second
      // update right after creation.
      AgentAccount account = created;
      if (model != null ||
          deptId != null ||
          geoPreset != null ||
          avatarPath != null ||
          customIconPath != null ||
          desktopMode ||
          !useVpnTunnel) {
        final updated = created.copyWith(
            model: model,
            departmentId: deptId,
            geoPreset: geoPreset,
            avatarPath: avatarPath,
            customIconPath: customIconPath,
            desktopMode: desktopMode,
            useVpnTunnel: useVpnTunnel);
        // SHARED A: the details save is verified.
        if (!await api.saveAccount(updated)) {
          throw StateError('ذخیره جزئیات حساب انجام نشد');
        }
        account = updated;
      }
      await ActivityService().record('حساب اضافه شد', name);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حساب «$name» اضافه شد.')),
        );
      }
      return account;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('افزودن حساب ناموفق بود: $e')),
        );
      }
      return null;
    }
  }

  /// Edit-account dialog: the dashboard's edit flow plus a model
  /// dropdown, a department dropdown, an avatar colour picker and
  /// an instructions field ("کار این ایجنت چیست؟").
  /// Returns true when the account was saved.
  static Future<bool> showEditAccount(
    BuildContext context,
    AgentAccount account,
  ) async {
    final api = ApiClient();
    final departments = await DepartmentStore().list();
    final nameController =
        TextEditingController(text: account.displayName);
    final urlController =
        TextEditingController(text: account.websiteUrl ?? '');
    final instructionsController =
        TextEditingController(text: account.instructions ?? '');
    final models = _modelsOf(account.providerSlug);
    String? model = account.model;
    String? deptId = account.departmentId;
    String? geoPreset = account.geoPreset;
    if (deptId != null && !departments.any((d) => d.id == deptId)) {
      deptId = null;
    }
    int? avatarColor = account.avatarColor;
    String? avatarPath = account.avatarPath;
    String? customIconPath = account.customIconPath;
    bool desktopMode = account.desktopMode;
    String browser = account.browser;
    bool requireVpn = account.requireVpn;
    bool useVpnTunnel = account.useVpnTunnel;
    // Finding 54: the save error lives inside the dialog, so a
    // failed save keeps the dialog open instead of popping and
    // then reporting the failure.
    String? errorText;

    // The stored model may no longer be in the provider's list
    // (e.g. the provider renamed it) — keep it as an item so the
    // dropdown value always matches an item.
    final modelItems = <String?>[null, ...models];
    if (model != null && !models.contains(model)) {
      modelItems.add(model);
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('ویرایش حساب'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameController,
                    decoration:
                        const InputDecoration(labelText: 'نام حساب'),
                    onChanged: (_) => setDialogState(() {
                      if (errorText != null) errorText = null;
                    }),
                  ),
                  // Finding 55: the name error sits directly under
                  // the field.
                  if (errorText != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      errorText!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ],
                  if (account.providerSlug == 'generic') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlController,
                      decoration: const InputDecoration(
                        labelText: 'آدرس وب‌سایت',
                        hintText: 'google.com',
                      ),
                      textDirection: TextDirection.ltr,
                    ),
                  ],
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    value: model,
                    decoration:
                        const InputDecoration(labelText: 'مدل'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('خودکار'),
                      ),
                      for (final m in modelItems.whereType<String>())
                        DropdownMenuItem<String?>(
                          value: m,
                          child: Text(m),
                        ),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => model = v),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    value: deptId,
                    decoration:
                        const InputDecoration(labelText: 'دپارتمان'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('بدون دپارتمان'),
                      ),
                      for (final d in departments)
                        DropdownMenuItem<String?>(
                          value: d.id,
                          child: Text(d.name),
                        ),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => deptId = v),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    value: geoPreset,
                    decoration:
                        const InputDecoration(labelText: 'موقعیت'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('پیش‌فرض (تنظیمات عمومی)'),
                      ),
                      for (final e
                          in GeoSpoofSettings.presetLabels.entries)
                        DropdownMenuItem<String?>(
                          value: e.key,
                          child: Text(e.value),
                        ),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => geoPreset = v),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'موقعیت این حساب در مرورگر داخلی: «خاموش» یعنی سایت موقعیت واقعی را می‌بیند و منوی کشورش روی کشور خودتان می‌ایستد، نه آمریکا.',
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                  const SizedBox(height: 16),
                  const Text('رنگ آواتار',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final c in _avatarColors)
                        Expanded(
                          child: Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 2),
                            child: GestureDetector(
                              onTap: () => setDialogState(
                                  () => avatarColor = c),
                              child: Container(
                                height: 32,
                                decoration: BoxDecoration(
                                  color: Color(c),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: avatarColor == c
                                        ? Colors.white
                                        : Colors.transparent,
                                    width: 2,
                                  ),
                                ),
                                child: avatarColor == c
                                    ? const Icon(Icons.check,
                                        color: Colors.white, size: 16)
                                    : null,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () =>
                          setDialogState(() => avatarColor = null),
                      child: const Text('رنگ پیش‌فرض'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _avatarPickerRow(
                    context,
                    slug: account.providerSlug,
                    avatarPath: avatarPath,
                    name: nameController.text.trim().isEmpty
                        ? account.displayName
                        : nameController.text.trim(),
                    onPicked: (p) =>
                        setDialogState(() => avatarPath = p),
                  ),
                  const SizedBox(height: 12),
                  _appIconPickerRow(
                    context,
                    slug: account.providerSlug,
                    customIconPath: customIconPath,
                    name: nameController.text.trim().isEmpty
                        ? account.displayName
                        : nameController.text.trim(),
                    onPicked: (p) =>
                        setDialogState(() => customIconPath = p),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: instructionsController,
                    decoration: const InputDecoration(
                      labelText: 'کار این ایجنت چیست؟',
                      hintText: 'مثلاً: جواب ایمیل‌ها را بنویس',
                    ),
                    maxLines: 3,
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    title: const Text('استفاده از فیلترشکن (تونل)'),
                    subtitle: const Text(
                        'خاموش = این بخش مستقیم و بدون تونل وصل می‌شود و گیت فیلترشکن ندارد.'),
                    value: useVpnTunnel,
                    onChanged: (v) =>
                        setDialogState(() => useVpnTunnel = v),
                  ),
                  SwitchListTile(
                    title: const Text('فقط با فیلترشکن باز شود'),
                    subtitle: const Text(
                        'اگر فیلترشکن وصل نباشد، این حساب اصلاً باز نمی‌شود تا آی‌پی و لوکیشن لو نرود.'),
                    value: requireVpn,
                    onChanged: (v) =>
                        setDialogState(() => requireVpn = v),
                  ),
                  SwitchListTile(
                    title: const Text(
                        'حالت دسکتاپ (User-Agent دسکتاپ)'),
                    subtitle: const Text(
                        'برای واتساپ وب روشن بماند — واتساپ وب با مرورگر موبایل کد QR نشان نمی‌دهد.'),
                    value: desktopMode,
                    onChanged: (v) =>
                        setDialogState(() => desktopMode = v),
                  ),
                  if (account.providerSlug == 'whatsapp') ...[
                    const SizedBox(height: 4),
                    const Text(
                      'کد QR را با واتساپ گوشی‌ات اسکن کن — از بخش Linked Devices. در ایران بدون فیلترشکن باز نمی‌شود؛ «فقط با فیلترشکن باز شود» را هم روشن کن.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _browsers.containsKey(browser)
                        ? browser
                        : 'auto',
                    decoration: const InputDecoration(
                        labelText:
                            'مرورگر خارجی (برای دکمه باز کردن خارجی)'),
                    items: _browsers.entries
                        .map((e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ))
                        .toList(),
                    onChanged: (v) =>
                        setDialogState(() => browser = v ?? 'auto'),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'مرورگر اصلی داخل خود اپ است و هر حساب پروفایل جداگانه خودش را دارد؛ این گزینه فقط برای دکمه «باز کردن خارجی» است.',
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو'),
              ),
              ElevatedButton(
                // Finding 54: validate + save INSIDE the dialog.
                // On failure the error shows inline and the dialog
                // STAYS OPEN; it only pops on a verified save
                // (SHARED A).
                onPressed: () async {
                  final name = nameController.text.trim();
                  if (name.isEmpty) {
                    setDialogState(
                        () => errorText = 'نام حساب را وارد کنید.');
                    return;
                  }
                  String? websiteUrl = account.websiteUrl;
                  if (account.providerSlug == 'generic') {
                    // The user typed only the domain — the scheme
                    // is added behind the scenes.
                    websiteUrl =
                        _normalizeAccountUrl(urlController.text.trim());
                    final urlProblem = _validateAccountUrl(
                        account.providerSlug, websiteUrl);
                    if (urlProblem != null) {
                      setDialogState(() => errorText = urlProblem);
                      return;
                    }
                  }
                  final instructions =
                      instructionsController.text.trim();
                  final updated = account.copyWith(
                    displayName: name,
                    websiteUrl: websiteUrl,
                    browser: browser,
                    requireVpn: requireVpn,
                    useVpnTunnel: useVpnTunnel,
                    model: model,
                    clearModel: model == null,
                    departmentId: deptId,
                    clearDepartment: deptId == null,
                    geoPreset: geoPreset,
                    clearGeoPreset: geoPreset == null,
                    avatarColor: avatarColor,
                    clearAvatarColor: avatarColor == null,
                    avatarPath: avatarPath,
                    clearAvatarPath: avatarPath == null,
                    customIconPath: customIconPath,
                    clearCustomIconPath: customIconPath == null,
                    desktopMode: desktopMode,
                    instructions:
                        instructions.isEmpty ? null : instructions,
                    clearInstructions: instructions.isEmpty,
                  );
                  final ok = await api.saveAccount(updated);
                  if (!context.mounted) return;
                  if (!ok) {
                    setDialogState(() => errorText =
                        'ذخیره نشد — دوباره تلاش کنید');
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content:
                              Text('ذخیره نشد — دوباره تلاش کنید')),
                    );
                    return;
                  }
                  Navigator.pop(context, true);
                },
                child: const Text('ذخیره'),
              ),
            ],
          ),
        ),
      ),
    );
    if (result != true) return false;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نام حساب ویرایش شد.')),
      );
    }
    return true;
  }
}
