import 'dart:io';

import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// Windows minimize-to-tray (1.1.55): closing the window hides
/// TurkBot to the system tray instead of quitting, so hidden
/// background sync + notifications keep running. Tray click
/// reopens; tray menu «خروج» really quits. Best-effort: any
/// failure leaves normal window behaviour.
class WindowsTrayService with WindowListener, TrayListener {
  static final WindowsTrayService _instance = WindowsTrayService._();
  WindowsTrayService._();

  static Future<void> init() async {
    if (!Platform.isWindows) return;
    // X button -> minimize to tray next to the clock, never
    // quit (Aref order 2026-12-13 15:15). Each step isolated:
    // the old code never set a tray ICON, so the window hid
    // with no icon to restore from (looked fully closed).
    try {
      await windowManager.ensureInitialized();
      await windowManager.setPreventClose(true);
      windowManager.addListener(_instance);
    } catch (_) {}
    try {
      trayManager.addListener(_instance);
      await trayManager.setIcon('assets/tray.ico');
      await trayManager.setToolTip('TurkBot — همگام‌سازی پس‌زمینه فعال است');
      await trayManager.setContextMenu(Menu(items: [
        MenuItem(key: 'show', label: 'باز کردن TurkBot'),
        MenuItem.separator(),
        MenuItem(key: 'exit', label: 'خروج'),
      ]));
    } catch (_) {}
  }

  @override
  void onWindowClose() {
    // Hide to tray; background sync keeps running.
    windowManager.hide();
  }

  @override
  void onTrayIconMouseDown() {
    windowManager.show();
    windowManager.focus();
  }

  @override
  void onTrayIconDoubleMouseDown() {
    windowManager.show();
    windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    if (menuItem.key == 'show') {
      windowManager.show();
      windowManager.focus();
    } else if (menuItem.key == 'exit') {
      windowManager.setPreventClose(false);
      windowManager.close();
    }
  }
}
