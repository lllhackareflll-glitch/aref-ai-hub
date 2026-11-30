import 'dart:io';

/// «دستیار کامپیوتر» — runs REAL Windows actions for the user's
/// computer. Every action is a real PowerShell command (or a
/// Windows Settings page, `ms-settings:`) executed on the
/// machine with Process.run. The result — success or failure,
/// with the real output — is always reported back; nothing is
/// faked. Destructive actions (restart, shutdown, sleep) are
/// only run after the UI asks the user to confirm.
///
/// This is Windows-only. On Android/iOS the service reports
/// that the computer assistant is a computer feature, and the
/// screen shows the action catalog instead of an empty page.
class ComputerAction {
  final String id;
  final String title; // Persian title, e.g. 'قفل کردن کامپیوتر'
  final String description; // what it does, in Persian
  final String powershell; // the real command run on Windows
  final String? settingsUri; // ms-settings: page opened on failure
  final bool destructive; // UI must confirm before running
  final List<String> keywords; // Persian keywords that match it

  const ComputerAction({
    required this.id,
    required this.title,
    required this.description,
    required this.powershell,
    this.settingsUri,
    this.destructive = false,
    this.keywords = const [],
  });
}

class ComputerActionResult {
  final bool success;
  final String output; // stdout, or the error text on failure
  final String actionTitle;

  const ComputerActionResult({
    required this.success,
    required this.output,
    required this.actionTitle,
  });
}

/// The real action catalog. Every entry is a command that exists
/// on Windows 10/11. Commands that need administrator rights
/// (e.g. disabling the Wi-Fi adapter) may fail without them —
/// the failure is reported honestly and the Settings page is
/// offered instead.
const List<ComputerAction> computerActions = [
  ComputerAction(
    id: 'open-settings',
    title: 'باز کردن تنظیمات ویندوز',
    description: 'صفحه تنظیمات ویندوز را باز می‌کند.',
    powershell: 'Start-Process "ms-settings:"',
    keywords: ['تنظیمات', 'ستینگ', 'settings'],
  ),
  ComputerAction(
    id: 'wifi-status',
    title: 'وضعیت وای‌فای',
    description: 'وضعیت اتصال وای‌فای را نشان می‌دهد.',
    powershell: 'netsh wlan show interfaces',
    settingsUri: 'ms-settings:network-wifi',
    keywords: ['وای‌فای', 'وای فای', 'wifi', 'وایفای', 'اینترنت'],
  ),
  ComputerAction(
    id: 'wifi-on',
    title: 'روشن کردن وای‌فای',
    description: 'آداپتور وای‌فای را روشن می‌کند (ممکن است نیاز به دسترسی مدیر داشته باشد).',
    powershell:
        'Get-NetAdapter -Name "*Wi-Fi*" -ErrorAction SilentlyContinue | Enable-NetAdapter -Confirm:\$false; netsh wlan show interfaces',
    settingsUri: 'ms-settings:network-wifi',
    keywords: ['وای‌فای روشن', 'وای فای روشن', 'wifi روشن', 'روشن کن وای‌فای'],
  ),
  ComputerAction(
    id: 'wifi-off',
    title: 'خاموش کردن وای‌فای',
    description: 'آداپتور وای‌فای را خاموش می‌کند (ممکن است نیاز به دسترسی مدیر داشته باشد).',
    powershell:
        'Get-NetAdapter -Name "*Wi-Fi*" -ErrorAction SilentlyContinue | Disable-NetAdapter -Confirm:\$false',
    settingsUri: 'ms-settings:network-wifi',
    keywords: ['وای‌فای خاموش', 'وای فای خاموش', 'wifi خاموش', 'خاموش کن وای‌فای'],
  ),
  ComputerAction(
    id: 'bluetooth-status',
    title: 'وضعیت بلوتوث',
    description: 'وضعیت سرویس بلوتوث را نشان می‌دهد.',
    powershell: 'Get-Service bthserv | Format-List Name,Status,DisplayName',
    settingsUri: 'ms-settings:bluetooth',
    keywords: ['بلوتوث', 'bluetooth'],
  ),
  ComputerAction(
    id: 'volume-up',
    title: 'زیاد کردن صدا',
    description: 'صدای سیستم را زیاد می‌کند.',
    powershell:
        '(New-Object -ComObject WScript.Shell).SendKeys([char]175)',
    keywords: ['صدا زیاد', 'صدا رو زیاد', 'بلندتر', 'volume up'],
  ),
  ComputerAction(
    id: 'volume-down',
    title: 'کم کردن صدا',
    description: 'صدای سیستم را کم می‌کند.',
    powershell:
        '(New-Object -ComObject WScript.Shell).SendKeys([char]174)',
    keywords: ['صدا کم', 'صدا رو کم', 'آروم‌تر', 'volume down'],
  ),
  ComputerAction(
    id: 'volume-mute',
    title: 'بی‌صدا کردن',
    description: 'صدای سیستم را قطع / وصل می‌کند.',
    powershell:
        '(New-Object -ComObject WScript.Shell).SendKeys([char]173)',
    keywords: ['بی‌صدا', 'ساکت', 'mute', 'صدا قطع'],
  ),
  ComputerAction(
    id: 'brightness-up',
    title: 'روشن‌تر کردن صفحه',
    description: 'روشنایی صفحه را روی ۱۰۰٪ می‌گذارد.',
    powershell:
        '(Get-WmiObject -Namespace root/wmi -Class WmiMonitorBrightnessMethods).WmiSetBrightness(1,100)',
    settingsUri: 'ms-settings:display',
    keywords: ['روشنایی زیاد', 'نور زیاد', 'صفحه روشن', 'brightness'],
  ),
  ComputerAction(
    id: 'brightness-down',
    title: 'کم‌نور کردن صفحه',
    description: 'روشنایی صفحه را روی ۴۰٪ می‌گذارد.',
    powershell:
        '(Get-WmiObject -Namespace root/wmi -Class WmiMonitorBrightnessMethods).WmiSetBrightness(1,40)',
    settingsUri: 'ms-settings:display',
    keywords: ['روشنایی کم', 'نور کم', 'صفحه تاریک'],
  ),
  ComputerAction(
    id: 'lock',
    title: 'قفل کردن کامپیوتر',
    description: 'کامپیوتر را قفل می‌کند (صفحه ورود باز می‌شود).',
    powershell: 'rundll32.exe user32.dll,LockWorkStation',
    keywords: ['قفل', 'لاک', 'lock'],
  ),
  ComputerAction(
    id: 'sleep',
    title: 'خواب (Sleep)',
    description: 'کامپیوتر را به خواب می‌برد.',
    powershell: 'rundll32.exe powrprof.dll,SetSuspendState 0,1,0',
    destructive: true,
    keywords: ['خواب', 'sleep', 'استندبای'],
  ),
  ComputerAction(
    id: 'restart',
    title: 'راه‌اندازی مجدد',
    description: 'کامپیوتر را بعد از ۵ ثانیه راه‌اندازی مجدد می‌کند.',
    powershell: 'shutdown /r /t 5',
    destructive: true,
    keywords: ['ریستارت', 'راه‌اندازی مجدد', 'restart', 'ریبوت'],
  ),
  ComputerAction(
    id: 'shutdown',
    title: 'خاموش کردن',
    description: 'کامپیوتر را بعد از ۵ ثانیه خاموش می‌کند.',
    powershell: 'shutdown /s /t 5',
    destructive: true,
    keywords: ['خاموش', 'شات‌داون', 'shutdown', 'پاور آف'],
  ),
  ComputerAction(
    id: 'empty-recycle-bin',
    title: 'خالی کردن سطل زباله',
    description: 'سطل زباله (Recycle Bin) را خالی می‌کند.',
    powershell: 'Clear-RecycleBin -Force',
    destructive: true,
    keywords: ['سطل زباله', 'recycle', 'آشغال'],
  ),
  ComputerAction(
    id: 'open-notepad',
    title: 'باز کردن Notepad',
    description: 'دفترچه یادداشت ویندوز را باز می‌کند.',
    powershell: 'Start-Process notepad',
    keywords: ['نوت‌پد', 'notepad', 'دفترچه'],
  ),
  ComputerAction(
    id: 'open-calculator',
    title: 'باز کردن ماشین‌حساب',
    description: 'ماشین‌حساب ویندوز را باز می‌کند.',
    powershell: 'Start-Process calc',
    keywords: ['ماشین‌حساب', 'calculator', 'حساب'],
  ),
  ComputerAction(
    id: 'open-explorer',
    title: 'باز کردن فایل اکسپلورر',
    description: 'پوشه اسناد را در فایل اکسپلورر باز می‌کند.',
    powershell: 'Start-Process explorer \$env:USERPROFILE\\Documents',
    keywords: ['اکسپلورر', 'فایل', 'پوشه', 'explorer'],
  ),
  ComputerAction(
    id: 'show-ip',
    title: 'نمایش آی‌پی کامپیوتر',
    description: 'آدرس‌های آی‌پی این کامپیوتر را نشان می‌دهد.',
    powershell:
        'Get-NetIPAddress -AddressFamily IPv4 | Where-Object { \$_.IPAddress -notlike "169.*" } | Format-Table IPAddress, InterfaceAlias -AutoSize',
    keywords: ['آی‌پی', 'ip', 'آدرس شبکه'],
  ),
  ComputerAction(
    id: 'network-status',
    title: 'وضعیت شبکه',
    description: 'وضعیت آداپتورهای شبکه را نشان می‌دهد.',
    powershell: 'Get-NetAdapter | Format-Table Name, Status, LinkSpeed -AutoSize',
    settingsUri: 'ms-settings:network',
    keywords: ['شبکه', 'network', 'اتصال'],
  ),
];

class ComputerAssistantService {
  static bool get isSupported => Platform.isWindows;

  /// Finds the action whose keywords appear in the user's Persian
  /// command. Longest keyword match wins. Returns null when
  /// nothing matches — the UI then says so honestly and shows
  /// the catalog.
  static ComputerAction? matchCommand(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    ComputerAction? best;
    var bestLen = 0;
    for (final a in computerActions) {
      for (final k in a.keywords) {
        if (t.contains(k) && k.length > bestLen) {
          best = a;
          bestLen = k.length;
        }
      }
    }
    return best;
  }

  /// Runs [action] on Windows and returns the real result.
  /// On any other platform returns a failure explaining that the
  /// computer assistant only works on a Windows computer.
  static Future<ComputerActionResult> run(ComputerAction action) async {
    if (!Platform.isWindows) {
      return ComputerActionResult(
        success: false,
        actionTitle: action.title,
        output:
            'دستیار کامپیوتر فقط روی کامپیوتر (ویندوز) کار می‌کند؛ روی گوشی اجرا نمی‌شود.',
      );
    }
    try {
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-Command', action.powershell],
        runInShell: true,
      ).timeout(const Duration(seconds: 30));
      final out = StringBuffer();
      final stdout = (result.stdout as Object?)?.toString().trim() ?? '';
      final stderr = (result.stderr as Object?)?.toString().trim() ?? '';
      if (stdout.isNotEmpty) out.writeln(stdout);
      if (stderr.isNotEmpty) out.writeln(stderr);
      if (out.isEmpty) out.write('انجام شد.');
      return ComputerActionResult(
        success: result.exitCode == 0,
        actionTitle: action.title,
        output: out.toString().trim(),
      );
    } catch (e) {
      return ComputerActionResult(
        success: false,
        actionTitle: action.title,
        output: 'اجرا نشد: $e',
      );
    }
  }

  /// Opens a Windows Settings page (ms-settings:). Returns false
  /// on non-Windows or on failure.
  static Future<bool> openSettingsPage(String uri) async {
    if (!Platform.isWindows) return false;
    try {
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-Command', 'Start-Process "$uri"'],
        runInShell: true,
      ).timeout(const Duration(seconds: 15));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
