import 'package:flutter/material.dart';
import '../widgets/loading_page.dart';

import '../services/computer_assistant_service.dart';
import 'purple_style.dart';

/// «دستیار کامپیوتر» — the user tells the computer what to do in
/// Persian; the matching action runs as a REAL PowerShell command
/// on Windows and the REAL output is shown back.
///
/// Windows-only: on Android/iOS the same screen shows an
/// explanation card at the top and the full action catalog with
/// descriptions (never an empty page). Tapping «اجرا» there shows
/// the same explanation in the result area — the service itself
/// returns that failure, nothing is invented.
class ComputerAssistantScreen extends StatefulWidget {
  const ComputerAssistantScreen({super.key});

  @override
  State<ComputerAssistantScreen> createState() =>
      _ComputerAssistantScreenState();
}

class _ComputerAssistantScreenState extends State<ComputerAssistantScreen> {
  final _commandController = TextEditingController();
  bool _running = false;
  ComputerActionResult? _lastResult;
  ComputerAction? _lastAction;

  bool get _supported => ComputerAssistantService.isSupported;

  @override
  void dispose() {
    _commandController.dispose();
    super.dispose();
  }

  Future<void> _run(ComputerAction action) async {
    if (_running) return;
    if (action.destructive) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('${action.title} انجام شود؟'),
          content: Text(action.description),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لغو'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('انجام شود'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() {
      _running = true;
      _lastResult = null;
      _lastAction = null;
    });
    try {
      final result = await ComputerAssistantService.run(action);
      if (mounted) {
        setState(() {
          _lastResult = result;
          _lastAction = action;
        });
      }
    } finally {
      // The run button must never stay disabled (spinning) if
      // the run throws.
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _sendCommand() async {
    final text = _commandController.text.trim();
    if (text.isEmpty || _running) return;
    final action = ComputerAssistantService.matchCommand(text);
    if (action != null) {
      await _run(action);
      return;
    }
    // No direct action matched: try a Windows Settings page.
    // One message opens the page; the user does the task inside
    // Settings — nothing is automated or submitted for them.
    final page = ComputerAssistantService.matchSettingsPage(text);
    if (page != null) {
      setState(() {
        _running = true;
        _lastResult = null;
        _lastAction = null;
      });
      try {
        final ok =
            await ComputerAssistantService.openSettingsPage(page.uri);
        if (mounted) {
          setState(() {
            _lastResult = ComputerActionResult(
              success: ok,
              actionTitle: page.title,
              output: ok
                  ? 'صفحه «${page.title}» در تنظیمات ویندوز باز شد.'
                  : 'باز کردن تنظیمات انجام نشد — این ویژگی فقط روی کامپیوتر (ویندوز) کار می‌کند.',
            );
          });
        }
      } finally {
        if (mounted) setState(() => _running = false);
      }
      return;
    }
    setState(() {
      _lastAction = null;
      _lastResult = const ComputerActionResult(
        success: false,
        actionTitle: 'دستور ناشناخته',
        output:
            'این دستور را نمی‌شناسم. کارهایی که می‌توانم بکنم: از فهرست زیر یک کار یا یک صفحه تنظیمات را انتخاب کنید.',
      );
    });
  }

  Future<void> _openSettings(String uri) async {
    if (_running) return;
    final ok = await ComputerAssistantService.openSettingsPage(uri);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok
            ? 'تنظیمات باز شد.'
            : 'باز کردن تنظیمات انجام نشد — این ویژگی فقط روی کامپیوتر (ویندوز) کار می‌کند.'),
      ),
    );
  }

  void _clearResult() {
    setState(() {
      _lastResult = null;
      _lastAction = null;
    });
  }

  Widget _explanationCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: PurpleStyle.warnAmber.withOpacity(0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: PurpleStyle.warnAmber.withOpacity(0.4)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.computer, color: PurpleStyle.warnAmber),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'دستیار کامپیوتر فقط روی کامپیوتر (ویندوز) کار می‌کند؛ روی گوشی اجرا نمی‌شود. فهرست کارها را می‌توانید ببینید؛ برای اجرا، از نسخه ویندوز استفاده کنید.',
              style: TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _resultArea() {
    if (_running) {
      return Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: PurpleStyle.glass(),
        child: const Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: TurkLoading(),
            ),
            SizedBox(width: 12),
            Text('در حال اجرا…',
                style: TextStyle(color: Colors.white, fontSize: 14)),
          ],
        ),
      );
    }
    final result = _lastResult;
    if (result == null) return const SizedBox.shrink();
    final borderColor =
        result.success ? PurpleStyle.okGreen : Colors.redAccent;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF26262B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor.withOpacity(0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                result.success ? Icons.check_circle : Icons.error_outline,
                color: borderColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  result.actionTitle,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton(
                onPressed: _clearResult,
                child: const Text('پاک کردن'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(maxHeight: 200),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                result.output,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ),
          if (!result.success && _lastAction?.settingsUri != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.settings, size: 18),
              label: const Text('باز کردن تنظیمات مربوطه'),
              // Windows-only: disabled on Android/iOS, like the
              // «اجرا» buttons — _openSettings always fails there.
              onPressed: _supported
                  ? () => _openSettings(_lastAction!.settingsUri!)
                  : null,
            ),
            if (!_supported)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'فقط ویندوز',
                  style: TextStyle(
                    color: PurpleStyle.warnAmber,
                    fontSize: 11,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// Finding 44: on Android the Windows-only rows are greyed out
  /// with the subtitle "فقط ویندوز", and tapping one explains
  /// (in a dialog) that it works only on the Windows build — no
  /// action is attempted, and no tappable row silently does
  /// nothing.
  Future<void> _showWindowsOnlyDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('فقط ویندوز'),
          content: const Text(
            'این کار فقط در نسخه ویندوز TurkBot انجام می‌شود — روی گوشی (اندروید) در دسترس نیست. برای استفاده از آن، TurkBot را روی کامپیوتر ویندوزی باز کنید.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('باشه'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionCard(ComputerAction action) {
    final windowsOnly = !_supported;
    return Opacity(
      opacity: windowsOnly ? 0.55 : 1.0,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: PurpleStyle.glass(radius: 16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: windowsOnly ? _showWindowsOnlyDialog : null,
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        action.title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        action.description,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12),
                      ),
                      if (windowsOnly)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                            'فقط ویندوز',
                            style: TextStyle(
                              color: PurpleStyle.warnAmber,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      if (action.destructive)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                            'نیاز به تایید',
                            style: TextStyle(
                              color: PurpleStyle.warnAmber,
                              fontSize: 11,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: (_running || !_supported)
                      ? null
                      : () => _run(action),
                  child: const Text('اجرا'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('دستیار کامپیوتر'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        // Explicit back button (top of the page).
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'بازگشت',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Container(
        decoration:
            const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_supported) _explanationCard(),
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF26262B),
                  borderRadius: BorderRadius.circular(24),
                  border:
                      Border.all(color: Colors.white.withOpacity(0.10)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _commandController,
                        decoration: const InputDecoration(
                          hintText: 'به کامپیوتر بگو چه کار کند…',
                          helperText:
                              'مثلاً: وای‌فای را خاموش کن، رمز عبور را عوض کن، به‌روزرسانی ویندوز را باز کن',
                          helperStyle: TextStyle(
                              color: Colors.grey, fontSize: 11),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                        ),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendCommand(),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 4),
                      child: Container(
                        decoration: const BoxDecoration(
                          color: Color(0xFFD4AF37),
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          icon: const Icon(Icons.arrow_upward),
                          color: Colors.black,
                          tooltip: 'اجرا',
                          onPressed: _running ? null : _sendCommand,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.settings, size: 18),
                label: const Text('باز کردن تنظیمات ویندوز'),
                // Windows-only: disabled on Android/iOS, like the
                // «اجرا» buttons — _openSettings always fails there.
                onPressed: (_running || !_supported)
                    ? null
                    : () => _openSettings('ms-settings:'),
              ),
              if (!_supported)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                    'فقط ویندوز — این دکمه فقط در نسخه ویندوز کار می‌کند.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: PurpleStyle.warnAmber,
                      fontSize: 11,
                    ),
                  ),
                ),
              _resultArea(),
              const SizedBox(height: 12),
              const Text(
                'کارهایی که می‌توانم بکنم:',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  children: [
                    ...computerActions.map(_actionCard),
                    const SizedBox(height: 12),
                    const Text(
                      'تنظیمات ویندوز:',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ..._settingsListChildren(),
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

  /// The Settings pages, grouped by category in settingsCategories
  /// order. Each group has its Persian header; each page is a
  /// tappable row that opens that page in Windows Settings.
  List<Widget> _settingsListChildren() {
    final children = <Widget>[];
    for (final entry in settingsCategories.entries) {
      final pages =
          settingsPages.where((p) => p.category == entry.key).toList();
      if (pages.isEmpty) continue;
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 6),
          child: Text(
            entry.value,
            style: const TextStyle(
              color: PurpleStyle.lavender,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
      children.addAll(pages.map(_settingsPageCard));
    }
    return children;
  }

  Widget _settingsPageCard(SettingsPage page) {
    final windowsOnly = !_supported;
    return Opacity(
      opacity: windowsOnly ? 0.55 : 1.0,
      child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: PurpleStyle.glass(radius: 16),
      child: ListTile(
        title: Text(
          page.title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Text(
          windowsOnly ? '${page.description} — فقط ویندوز' : page.description,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
        trailing: const Icon(
          Icons.open_in_new,
          color: PurpleStyle.labelText,
          size: 20,
        ),
        // On Android/iOS the row is disabled (greyed out, see
        // above) — no tap, no fake success.
        onTap: (_running || !_supported) ? null : () => _openSettings(page.uri),
      ),
    ),
    );
  }
}
