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

/// A Windows Settings page (ms-settings:). Tapping it — or typing
/// its name in a message — opens that page in Windows Settings so
/// the user can do the task there. Opening the page IS the action;
/// nothing is submitted or automated inside Settings.
class SettingsPage {
  final String id;
  final String title; // Persian title, e.g. 'وای‌فای'
  final String description; // what the page is for, in Persian
  final String uri; // ms-settings: URI
  final String category; // key into settingsCategories
  final List<String> keywords; // Persian/English words that match it

  const SettingsPage({
    required this.id,
    required this.title,
    required this.description,
    required this.uri,
    required this.category,
    this.keywords = const [],
  });
}

/// Settings-page groups, in display order.
const Map<String, String> settingsCategories = {
  'system': 'سیستم',
  'network': 'شبکه و اینترنت',
  'bluetooth': 'بلوتوث و دستگاه‌ها',
  'personalization': 'شخصی‌سازی',
  'apps': 'برنامه‌ها',
  'accounts': 'حساب‌ها',
  'time': 'زمان و زبان',
  'gaming': 'بازی',
  'accessibility': 'دسترسی‌پذیری',
  'privacy': 'حریم خصوصی و امنیت',
  'update': 'به‌روزرسانی ویندوز',
};

/// The full Windows Settings catalog. Every URI is a Microsoft
/// documented ms-settings: URI; if a page is unavailable on a
/// given Windows build, openSettingsPage just opens the Settings
/// home instead — nothing is invented.
const List<SettingsPage> settingsPages = [
  // ---------- System ----------
  SettingsPage(
    id: 'display',
    title: 'نمایش',
    description: 'تنظیمات صفحه‌نمایش: روشنایی، وضوح و مقیاس.',
    uri: 'ms-settings:display',
    category: 'system',
    keywords: ['صفحه', 'نمایش', 'مانیتور', 'display', 'وضوح'],
  ),
  SettingsPage(
    id: 'sound',
    title: 'صدا',
    description: 'تنظیمات صدا: بلندگو، میکروفون و خروجی صدا.',
    uri: 'ms-settings:sound',
    category: 'system',
    keywords: ['صدا', 'بلندگو', 'sound', 'خروجی صدا'],
  ),
  SettingsPage(
    id: 'notifications',
    title: 'اعلان‌ها',
    description: 'تنظیمات اعلان‌ها: کدام برنامه‌ها اعلان نشان دهند.',
    uri: 'ms-settings:notifications',
    category: 'system',
    keywords: ['اعلان', 'نوتیفیکیشن', 'notifications'],
  ),
  SettingsPage(
    id: 'powermode',
    title: 'برق و باتری',
    description: 'برق و باتری: حالت مصرف برق و ذخیره باتری.',
    uri: 'ms-settings:powermode',
    category: 'system',
    keywords: ['باتری', 'برق', 'مصرف برق', 'battery', 'power'],
  ),
  SettingsPage(
    id: 'storagesense',
    title: 'حافظه',
    description: 'حافظه: فضای دیسک، فایل‌های موقت و پاک‌سازی.',
    uri: 'ms-settings:storagesense',
    category: 'system',
    keywords: ['حافظه', 'دیسک', 'فضای خالی', 'storage'],
  ),
  SettingsPage(
    id: 'clipboard',
    title: 'کلیپ‌بورد',
    description: 'کلیپ‌بورد: تاریخچه کپی و همگام‌سازی آن.',
    uri: 'ms-settings:clipboard',
    category: 'system',
    keywords: ['کلیپ‌بورد', 'کپی', 'clipboard'],
  ),
  SettingsPage(
    id: 'quiethours',
    title: 'تمرکز',
    description: 'تمرکز: بی‌صدا کردن اعلان‌ها در زمان تمرکز.',
    uri: 'ms-settings:quiethours',
    category: 'system',
    keywords: ['تمرکز', 'مزاحم نشوید', 'focus', 'بی‌صدا'],
  ),
  SettingsPage(
    id: 'nightlight',
    title: 'نور شب',
    description: 'نور شب: کم کردن نور آبی صفحه در شب.',
    uri: 'ms-settings:nightlight',
    category: 'system',
    keywords: ['نور شب', 'چشم', 'night light'],
  ),
  SettingsPage(
    id: 'about',
    title: 'درباره کامپیوتر',
    description: 'درباره کامپیوتر: مشخصات سخت‌افزار و ویندوز.',
    uri: 'ms-settings:about',
    category: 'system',
    keywords: ['درباره', 'مشخصات', 'about', 'سیستم'],
  ),
  SettingsPage(
    id: 'remotedesktop',
    title: 'دسکتاپ از راه دور',
    description: 'دسکتاپ از راه دور: اتصال از راه دور به این کامپیوتر.',
    uri: 'ms-settings:remotedesktop',
    category: 'system',
    keywords: ['ریموت', 'دسکتاپ از راه دور', 'remote'],
  ),
  SettingsPage(
    id: 'developers',
    title: 'توسعه‌دهندگان',
    description: 'توسعه‌دهندگان: حالت توسعه‌دهنده و نصب برنامه از منابع دیگر.',
    uri: 'ms-settings:developers',
    category: 'system',
    keywords: ['توسعه‌دهنده', 'developer'],
  ),
  // ---------- Network ----------
  SettingsPage(
    id: 'network-status',
    title: 'وضعیت شبکه',
    description: 'وضعیت شبکه و اینترنت این کامپیوتر.',
    uri: 'ms-settings:network-status',
    category: 'network',
    keywords: ['شبکه', 'اینترنت', 'network'],
  ),
  SettingsPage(
    id: 'network-wifi',
    title: 'وای‌فای',
    description: 'تنظیمات وای‌فای: شبکه‌های موجود و اتصال.',
    uri: 'ms-settings:network-wifi',
    category: 'network',
    keywords: ['وای‌فای', 'wifi'],
  ),
  SettingsPage(
    id: 'network-ethernet',
    title: 'اترنت',
    description: 'تنظیمات اترنت (کابل شبکه).',
    uri: 'ms-settings:network-ethernet',
    category: 'network',
    keywords: ['اترنت', 'کابل', 'ethernet'],
  ),
  SettingsPage(
    id: 'network-vpn',
    title: 'وی‌پی‌ان',
    description: 'تنظیمات وی‌پی‌ان.',
    uri: 'ms-settings:network-vpn',
    category: 'network',
    keywords: ['وی‌پی‌ان', 'vpn', 'فیلترشکن'],
  ),
  SettingsPage(
    id: 'network-proxy',
    title: 'پروکسی',
    description: 'تنظیمات پروکسی.',
    uri: 'ms-settings:network-proxy',
    category: 'network',
    keywords: ['پروکسی', 'proxy'],
  ),
  SettingsPage(
    id: 'network-airplanemode',
    title: 'حالت پرواز',
    description: 'حالت پرواز: قطع همه اتصال‌های بی‌سیم.',
    uri: 'ms-settings:network-airplanemode',
    category: 'network',
    keywords: ['حالت پرواز', 'airplane'],
  ),
  SettingsPage(
    id: 'network-mobilehotspot',
    title: 'هات‌اسپات',
    description: 'هات‌اسپات: اشتراک اینترنت با دستگاه‌های دیگر.',
    uri: 'ms-settings:network-mobilehotspot',
    category: 'network',
    keywords: ['هات‌اسپات', 'hotspot', 'اشتراک اینترنت'],
  ),
  SettingsPage(
    id: 'network-cellular',
    title: 'اینترنت سیم‌کارت',
    description: 'اینترنت سیم‌کارت (داده موبایل).',
    uri: 'ms-settings:network-cellular',
    category: 'network',
    keywords: ['سیم‌کارت', 'cellular', 'موبایل'],
  ),
  SettingsPage(
    id: 'datausage',
    title: 'مصرف اینترنت',
    description: 'مصرف اینترنت: چقدر داده مصرف شده است.',
    uri: 'ms-settings:datausage',
    category: 'network',
    keywords: ['مصرف اینترنت', 'data usage'],
  ),
  SettingsPage(
    id: 'network-advancedsettings',
    title: 'تنظیمات پیشرفته شبکه',
    description: 'تنظیمات پیشرفته شبکه.',
    uri: 'ms-settings:network-advancedsettings',
    category: 'network',
    keywords: ['تنظیمات شبکه', 'advanced network'],
  ),
  // ---------- Bluetooth & devices ----------
  SettingsPage(
    id: 'bluetooth',
    title: 'بلوتوث',
    description: 'تنظیمات بلوتوث: اتصال دستگاه‌های بلوتوثی.',
    uri: 'ms-settings:bluetooth',
    category: 'bluetooth',
    keywords: ['بلوتوث', 'bluetooth'],
  ),
  SettingsPage(
    id: 'printers',
    title: 'چاپگرها',
    description: 'چاپگرها و اسکنرها.',
    uri: 'ms-settings:printers',
    category: 'bluetooth',
    keywords: ['چاپگر', 'پرینتر', 'printer'],
  ),
  SettingsPage(
    id: 'mousetouchpad',
    title: 'ماوس و تاچ‌پد',
    description: 'تنظیمات ماوس و تاچ‌پد.',
    uri: 'ms-settings:mousetouchpad',
    category: 'bluetooth',
    keywords: ['ماوس', 'تاچ‌پد', 'mouse'],
  ),
  SettingsPage(
    id: 'devices-touchpad',
    title: 'تاچ‌پد',
    description: 'تنظیمات تاچ‌پد.',
    uri: 'ms-settings:devices-touchpad',
    category: 'bluetooth',
    keywords: ['تاچ‌پد', 'touchpad'],
  ),
  SettingsPage(
    id: 'pen',
    title: 'قلم',
    description: 'تنظیمات قلم و جوهر ویندوز.',
    uri: 'ms-settings:pen',
    category: 'bluetooth',
    keywords: ['قلم', 'pen'],
  ),
  SettingsPage(
    id: 'camera',
    title: 'دوربین',
    description: 'تنظیمات دوربین.',
    uri: 'ms-settings:camera',
    category: 'bluetooth',
    keywords: ['دوربین', 'وب‌کم', 'camera'],
  ),
  SettingsPage(
    id: 'usb',
    title: 'یو‌اس‌بی',
    description: 'تنظیمات یو‌اس‌بی.',
    uri: 'ms-settings:usb',
    category: 'bluetooth',
    keywords: ['یو‌اس‌بی', 'usb'],
  ),
  SettingsPage(
    id: 'autoplay',
    title: 'پخش خودکار',
    description: 'پخش خودکار: وقتی دستگاهی وصل می‌شود چه اتفاقی بیفتد.',
    uri: 'ms-settings:autoplay',
    category: 'bluetooth',
    keywords: ['پخش خودکار', 'autoplay'],
  ),
  SettingsPage(
    id: 'connecteddevices',
    title: 'دستگاه‌های متصل',
    description: 'دستگاه‌های متصل به این کامپیوتر.',
    uri: 'ms-settings:connecteddevices',
    category: 'bluetooth',
    keywords: ['دستگاه متصل', 'connected'],
  ),
  SettingsPage(
    id: 'mobile-devices',
    title: 'دستگاه‌های موبایل',
    description: 'دستگاه‌های موبایل و اتصال به گوشی.',
    uri: 'ms-settings:mobile-devices',
    category: 'bluetooth',
    keywords: ['موبایل', 'گوشی', 'phone link'],
  ),
  // ---------- Personalization ----------
  SettingsPage(
    id: 'personalization-background',
    title: 'پس‌زمینه',
    description: 'پس‌زمینه دسکتاپ.',
    uri: 'ms-settings:personalization-background',
    category: 'personalization',
    keywords: ['پس‌زمینه', 'والپیپر', 'background', 'تصویر زمینه'],
  ),
  SettingsPage(
    id: 'personalization-colors',
    title: 'رنگ‌ها',
    description: 'رنگ‌ها و تم تیره/روشن ویندوز.',
    uri: 'ms-settings:personalization-colors',
    category: 'personalization',
    keywords: ['رنگ', 'colors', 'تم تیره', 'حالت تاریک'],
  ),
  SettingsPage(
    id: 'lockscreen',
    title: 'صفحه قفل',
    description: 'صفحه قفل: تصویر و اعلان‌های صفحه قفل.',
    uri: 'ms-settings:lockscreen',
    category: 'personalization',
    keywords: ['صفحه قفل', 'lock screen'],
  ),
  SettingsPage(
    id: 'themes',
    title: 'تم‌ها',
    description: 'تم‌های ویندوز.',
    uri: 'ms-settings:themes',
    category: 'personalization',
    keywords: ['تم', 'themes'],
  ),
  SettingsPage(
    id: 'fonts',
    title: 'فونت‌ها',
    description: 'فونت‌های نصب‌شده.',
    uri: 'ms-settings:fonts',
    category: 'personalization',
    keywords: ['فونت', 'fonts'],
  ),
  SettingsPage(
    id: 'taskbar',
    title: 'نوار وظیفه',
    description: 'نوار وظیفه: آیکون‌ها و رفتار تسک‌بار.',
    uri: 'ms-settings:taskbar',
    category: 'personalization',
    keywords: ['نوار وظیفه', 'taskbar', 'تسک‌بار'],
  ),
  SettingsPage(
    id: 'personalization-start',
    title: 'منوی شروع',
    description: 'منوی شروع: چه چیزی در منوی شروع نشان داده شود.',
    uri: 'ms-settings:personalization-start',
    category: 'personalization',
    keywords: ['منوی شروع', 'start'],
  ),
  // ---------- Apps ----------
  SettingsPage(
    id: 'appsfeatures',
    title: 'برنامه‌های نصب‌شده',
    description: 'برنامه‌های نصب‌شده: حذف یا تغییر برنامه‌ها.',
    uri: 'ms-settings:appsfeatures',
    category: 'apps',
    keywords: ['برنامه نصب‌شده', 'حذف برنامه', 'uninstall', 'apps'],
  ),
  SettingsPage(
    id: 'defaultapps',
    title: 'برنامه‌های پیش‌فرض',
    description: 'برنامه‌های پیش‌فرض برای هر نوع فایل.',
    uri: 'ms-settings:defaultapps',
    category: 'apps',
    keywords: ['برنامه پیش‌فرض', 'default apps'],
  ),
  SettingsPage(
    id: 'startupapps',
    title: 'برنامه‌های استارتاپ',
    description: 'برنامه‌هایی که با روشن شدن ویندوز اجرا می‌شوند.',
    uri: 'ms-settings:startupapps',
    category: 'apps',
    keywords: ['استارتاپ', 'startup', 'اجرا با ویندوز'],
  ),
  SettingsPage(
    id: 'optionalfeatures',
    title: 'قابلیت‌های اختیاری',
    description: 'قابلیت‌های اختیاری ویندوز.',
    uri: 'ms-settings:optionalfeatures',
    category: 'apps',
    keywords: ['قابلیت اختیاری', 'optional features'],
  ),
  SettingsPage(
    id: 'appsforwebsites',
    title: 'برنامه‌ها برای وب‌سایت‌ها',
    description: 'برنامه‌ها برای وب‌سایت‌ها: لینک‌ها با کدام برنامه باز شوند.',
    uri: 'ms-settings:appsforwebsites',
    category: 'apps',
    keywords: ['وب‌سایت', 'apps for websites'],
  ),
  SettingsPage(
    id: 'apps-volume',
    title: 'میکسر صدا',
    description: 'میکسر صدا: صدای هر برنامه جداگانه.',
    uri: 'ms-settings:apps-volume',
    category: 'apps',
    keywords: ['میکسر صدا', 'volume mixer'],
  ),
  SettingsPage(
    id: 'videoplayback',
    title: 'پخش ویدیو',
    description: 'پخش ویدیو: کیفیت و مصرف باتری هنگام پخش.',
    uri: 'ms-settings:videoplayback',
    category: 'apps',
    keywords: ['ویدیو', 'video playback'],
  ),
  // ---------- Accounts ----------
  SettingsPage(
    id: 'yourinfo',
    title: 'اطلاعات شما',
    description: 'اطلاعات شما: نام و تصویر حساب مایکروسافت.',
    uri: 'ms-settings:yourinfo',
    category: 'accounts',
    keywords: ['حساب', 'اطلاعات من', 'your info'],
  ),
  SettingsPage(
    id: 'signinoptions',
    title: 'گزینه‌های ورود',
    description: 'گزینه‌های ورود: رمز عبور، پین و Windows Hello.',
    uri: 'ms-settings:signinoptions',
    category: 'accounts',
    keywords: ['رمز عبور', 'پین', 'ورود', 'sign in', 'تغییر رمز'],
  ),
  SettingsPage(
    id: 'emailandaccounts',
    title: 'ایمیل و حساب‌ها',
    description: 'ایمیل و حساب‌ها: حساب‌های متصل به ویندوز.',
    uri: 'ms-settings:emailandaccounts',
    category: 'accounts',
    keywords: ['ایمیل', 'حساب', 'email'],
  ),
  SettingsPage(
    id: 'otherusers',
    title: 'کاربران دیگر',
    description: 'کاربران دیگر و خانواده.',
    uri: 'ms-settings:otherusers',
    category: 'accounts',
    keywords: ['کاربر', 'خانواده', 'users'],
  ),
  SettingsPage(
    id: 'sync',
    title: 'همگام‌سازی',
    description: 'همگام‌سازی تنظیمات بین دستگاه‌ها.',
    uri: 'ms-settings:sync',
    category: 'accounts',
    keywords: ['همگام‌سازی', 'sync'],
  ),
  SettingsPage(
    id: 'workplace',
    title: 'کار یا مدرسه',
    description: 'دسترسی به کار یا مدرسه.',
    uri: 'ms-settings:workplace',
    category: 'accounts',
    keywords: ['کار', 'مدرسه', 'workplace'],
  ),
  SettingsPage(
    id: 'backup',
    title: 'پشتیبان‌گیری',
    description: 'پشتیبان‌گیری از فایل‌ها و تنظیمات.',
    uri: 'ms-settings:backup',
    category: 'accounts',
    keywords: ['پشتیبان', 'بکاپ', 'backup'],
  ),
  // ---------- Time & language ----------
  SettingsPage(
    id: 'dateandtime',
    title: 'تاریخ و ساعت',
    description: 'تاریخ و ساعت و منطقه زمانی.',
    uri: 'ms-settings:dateandtime',
    category: 'time',
    keywords: ['تاریخ', 'ساعت', 'date time'],
  ),
  SettingsPage(
    id: 'regionformatting',
    title: 'منطقه',
    description: 'منطقه و قالب تاریخ و اعداد.',
    uri: 'ms-settings:regionformatting',
    category: 'time',
    keywords: ['منطقه', 'region'],
  ),
  SettingsPage(
    id: 'regionlanguage',
    title: 'زبان',
    description: 'زبان ویندوز و زبان‌های نصب‌شده.',
    uri: 'ms-settings:regionlanguage',
    category: 'time',
    keywords: ['زبان', 'language'],
  ),
  SettingsPage(
    id: 'speech',
    title: 'گفتار',
    description: 'گفتار: تشخیص گفتار و صدای سیستم.',
    uri: 'ms-settings:speech',
    category: 'time',
    keywords: ['گفتار', 'speech'],
  ),
  SettingsPage(
    id: 'typing',
    title: 'تایپ',
    description: 'تایپ: تصحیح خودکار و صفحه‌کلید لمسی.',
    uri: 'ms-settings:typing',
    category: 'time',
    keywords: ['تایپ', 'کیبورد', 'typing'],
  ),
  // ---------- Gaming ----------
  SettingsPage(
    id: 'gaming-gamebar',
    title: 'نوار بازی',
    description: 'نوار بازی (Game Bar).',
    uri: 'ms-settings:gaming-gamebar',
    category: 'gaming',
    keywords: ['نوار بازی', 'game bar'],
  ),
  SettingsPage(
    id: 'gaming-gamemode',
    title: 'حالت بازی',
    description: 'حالت بازی: بهینه‌سازی برای بازی.',
    uri: 'ms-settings:gaming-gamemode',
    category: 'gaming',
    keywords: ['حالت بازی', 'game mode'],
  ),
  SettingsPage(
    id: 'gaming-gamecaptures',
    title: 'ضبط بازی',
    description: 'ضبط بازی: کلیپ‌ها و اسکرین‌شات.',
    uri: 'ms-settings:gaming-gamecaptures',
    category: 'gaming',
    keywords: ['ضبط', 'captures', 'گیم'],
  ),
  SettingsPage(
    id: 'gaming-gamedvr',
    title: 'دی‌وی‌آر بازی',
    description: 'دی‌وی‌آر بازی.',
    uri: 'ms-settings:gaming-gamedvr',
    category: 'gaming',
    keywords: ['dvr'],
  ),
  // ---------- Accessibility ----------
  SettingsPage(
    id: 'easeofaccess-narrator',
    title: 'راوی',
    description: 'راوی: خواندن صفحه با صدا.',
    uri: 'ms-settings:easeofaccess-narrator',
    category: 'accessibility',
    keywords: ['راوی', 'narrator'],
  ),
  SettingsPage(
    id: 'easeofaccess-magnifier',
    title: 'ذره‌بین',
    description: 'ذره‌بین: بزرگ‌نمایی صفحه.',
    uri: 'ms-settings:easeofaccess-magnifier',
    category: 'accessibility',
    keywords: ['ذره‌بین', 'magnifier'],
  ),
  SettingsPage(
    id: 'easeofaccess-highcontrast',
    title: 'کنتراست بالا',
    description: 'کنتراست بالا برای دید بهتر.',
    uri: 'ms-settings:easeofaccess-highcontrast',
    category: 'accessibility',
    keywords: ['کنتراست', 'high contrast'],
  ),
  SettingsPage(
    id: 'easeofaccess-closedcaptioning',
    title: 'زیرنویس',
    description: 'زیرنویس.',
    uri: 'ms-settings:easeofaccess-closedcaptioning',
    category: 'accessibility',
    keywords: ['زیرنویس', 'captions'],
  ),
  SettingsPage(
    id: 'easeofaccess-keyboard',
    title: 'صفحه‌کلید',
    description: 'صفحه‌کلید: کلیدهای چسبان و فیلتر.',
    uri: 'ms-settings:easeofaccess-keyboard',
    category: 'accessibility',
    keywords: ['صفحه‌کلید', 'keyboard'],
  ),
  SettingsPage(
    id: 'easeofaccess-mouse',
    title: 'ماوس',
    description: 'ماوس: کنترل نشانگر با صفحه‌کلید.',
    uri: 'ms-settings:easeofaccess-mouse',
    category: 'accessibility',
    keywords: ['ماوس', 'mouse'],
  ),
  SettingsPage(
    id: 'easeofaccess-visualeffects',
    title: 'جلوه‌های بصری',
    description: 'جلوه‌های بصری: انیمیشن و شفافیت.',
    uri: 'ms-settings:easeofaccess-visualeffects',
    category: 'accessibility',
    keywords: ['جلوه بصری', 'visual effects'],
  ),
  SettingsPage(
    id: 'easeofaccess-audio',
    title: 'صدا',
    description: 'صدا: هشدارهای صوتی و تک‌صدایی.',
    uri: 'ms-settings:easeofaccess-audio',
    category: 'accessibility',
    keywords: ['صدا', 'audio'],
  ),
  // ---------- Privacy & security ----------
  SettingsPage(
    id: 'windowsdefender',
    title: 'امنیت ویندوز',
    description: 'امنیت ویندوز: آنتی‌ویروس و محافظت.',
    uri: 'ms-settings:windowsdefender',
    category: 'privacy',
    keywords: ['امنیت', 'آنتی‌ویروس', 'defender', 'ویروس'],
  ),
  SettingsPage(
    id: 'windowsdefender-firewall',
    title: 'فایروال',
    description: 'فایروال ویندوز.',
    uri: 'ms-settings:windowsdefender-firewall',
    category: 'privacy',
    keywords: ['فایروال', 'firewall'],
  ),
  SettingsPage(
    id: 'findmydevice',
    title: 'پیدا کردن دستگاه',
    description: 'پیدا کردن دستگاه گم‌شده.',
    uri: 'ms-settings:findmydevice',
    category: 'privacy',
    keywords: ['پیدا کردن دستگاه', 'find my device'],
  ),
  SettingsPage(
    id: 'privacy-location',
    title: 'موقعیت',
    description: 'موقعیت: کدام برنامه‌ها به مکان دسترسی دارند.',
    uri: 'ms-settings:privacy-location',
    category: 'privacy',
    keywords: ['موقعیت', 'location'],
  ),
  SettingsPage(
    id: 'privacy-webcam',
    title: 'دوربین',
    description: 'دوربین: کدام برنامه‌ها به دوربین دسترسی دارند.',
    uri: 'ms-settings:privacy-webcam',
    category: 'privacy',
    keywords: ['دوربین', 'webcam', 'حریم خصوصی دوربین'],
  ),
  SettingsPage(
    id: 'privacy-microphone',
    title: 'میکروفون',
    description: 'میکروفون: کدام برنامه‌ها به میکروفون دسترسی دارند.',
    uri: 'ms-settings:privacy-microphone',
    category: 'privacy',
    keywords: ['میکروفون', 'microphone'],
  ),
  SettingsPage(
    id: 'privacy-accountinfo',
    title: 'اطلاعات حساب',
    description: 'اطلاعات حساب: دسترسی برنامه‌ها به اطلاعات حساب.',
    uri: 'ms-settings:privacy-accountinfo',
    category: 'privacy',
    keywords: ['اطلاعات حساب', 'account info'],
  ),
  SettingsPage(
    id: 'privacy-activityhistory',
    title: 'تاریخچه فعالیت',
    description: 'تاریخچه فعالیت.',
    uri: 'ms-settings:privacy-activityhistory',
    category: 'privacy',
    keywords: ['تاریخچه', 'activity history'],
  ),
  SettingsPage(
    id: 'privacy-feedback',
    title: 'بازخورد',
    description: 'بازخورد و تشخیص: ارسال داده به مایکروسافت.',
    uri: 'ms-settings:privacy-feedback',
    category: 'privacy',
    keywords: ['بازخورد', 'feedback'],
  ),
  SettingsPage(
    id: 'privacy',
    title: 'حریم خصوصی',
    description: 'حریم خصوصی: همه مجوزهای برنامه‌ها.',
    uri: 'ms-settings:privacy',
    category: 'privacy',
    keywords: ['حریم خصوصی', 'privacy'],
  ),
  SettingsPage(
    id: 'search-permissions',
    title: 'مجوزهای جستجو',
    description: 'مجوزهای جستجو.',
    uri: 'ms-settings:search-permissions',
    category: 'privacy',
    keywords: ['جستجو', 'search permissions'],
  ),
  // ---------- Windows Update ----------
  SettingsPage(
    id: 'windowsupdate',
    title: 'به‌روزرسانی ویندوز',
    description: 'به‌روزرسانی ویندوز: بررسی و نصب آپدیت.',
    uri: 'ms-settings:windowsupdate',
    category: 'update',
    keywords: ['به‌روزرسانی', 'آپدیت', 'update', 'ویندوز آپدیت'],
  ),
  SettingsPage(
    id: 'windowsupdate-history',
    title: 'تاریخچه به‌روزرسانی',
    description: 'تاریخچه به‌روزرسانی‌ها.',
    uri: 'ms-settings:windowsupdate-history',
    category: 'update',
    keywords: ['تاریخچه آپدیت', 'update history'],
  ),
  SettingsPage(
    id: 'delivery-optimization',
    title: 'بهینه‌سازی تحویل',
    description: 'بهینه‌سازی تحویل آپدیت.',
    uri: 'ms-settings:delivery-optimization',
    category: 'update',
    keywords: ['بهینه‌سازی', 'delivery optimization'],
  ),
  SettingsPage(
    id: 'recovery',
    title: 'بازیابی',
    description: 'بازیابی: بازنشانی ویندوز و راه‌اندازی پیشرفته.',
    uri: 'ms-settings:recovery',
    category: 'update',
    keywords: ['بازیابی', 'recovery', 'ریست ویندوز'],
  ),
  SettingsPage(
    id: 'activation',
    title: 'فعال‌سازی',
    description: 'فعال‌سازی ویندوز.',
    uri: 'ms-settings:activation',
    category: 'update',
    keywords: ['فعال‌سازی', 'activation', 'لایسنس ویندوز'],
  ),
  SettingsPage(
    id: 'troubleshoot',
    title: 'عیب‌یابی',
    description: 'عیب‌یابی: رفع خودکار مشکلات.',
    uri: 'ms-settings:troubleshoot',
    category: 'update',
    keywords: ['عیب‌یابی', 'troubleshoot', 'رفع مشکل'],
  ),
  SettingsPage(
    id: 'windowsinsider',
    title: 'اینسایدر',
    description: 'برنامه اینسایدر ویندوز.',
    uri: 'ms-settings:windowsinsider',
    category: 'update',
    keywords: ['اینسایدر', 'insider'],
  ),
];

class ComputerAssistantService {
  static bool get isSupported => Platform.isWindows;

  /// Finds the action whose keywords appear in the user's Persian
  /// command. Longest keyword match wins. Returns null when
  /// nothing matches — the UI then says so honestly and shows
  /// the catalog.
  static ComputerAction? matchCommand(String text) {
    final t = text.trim().toLowerCase();
    if (t.isEmpty) return null;
    ComputerAction? best;
    var bestLen = 0;
    for (final a in computerActions) {
      for (final k in a.keywords) {
        final keyword = k.toLowerCase();
        if (t.contains(keyword) && keyword.length > bestLen) {
          best = a;
          bestLen = keyword.length;
        }
      }
    }
    return best;
  }

  /// Finds the Settings page whose keywords appear in the user's
  /// Persian command. Longest keyword match wins. Returns null
  /// when nothing matches — the UI then says so honestly and
  /// shows the catalog.
  static SettingsPage? matchSettingsPage(String text) {
    final t = text.trim().toLowerCase();
    if (t.isEmpty) return null;
    SettingsPage? best;
    var bestLen = 0;
    for (final p in settingsPages) {
      for (final k in p.keywords) {
        final keyword = k.toLowerCase();
        if (t.contains(keyword) && keyword.length > bestLen) {
          best = p;
          bestLen = keyword.length;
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
