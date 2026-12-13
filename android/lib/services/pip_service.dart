import 'dart:io';
import 'dart:ui';

import 'package:turkbot_fg/turkbot_fg.dart';
import 'package:window_manager/window_manager.dart';

/// Picture-in-picture / floating mini window (1.1.64, Aref
/// order 2026-12-13 15:20 «امکان باز کردن تصویر در تصویر»).
///
/// Android: real system PiP via the turkbot_fg plugin
/// (enterPictureInPictureMode; MainActivity declares
/// supportsPictureInPicture through the library manifest).
/// Windows: no system PiP for desktop apps, so the closest
/// real equivalent — shrink to a small always-on-top floating
/// window; tapping again restores size and normal stacking.
class PipService {
  static bool _windowsMini = false;
  static Size? _savedSize;

  static Future<bool> toggle() async {
    if (Platform.isAndroid) {
      return TurkbotFg.enterPip();
    }
    if (Platform.isWindows) {
      try {
        if (_windowsMini) {
          await windowManager.setAlwaysOnTop(false);
          if (_savedSize != null) await windowManager.setSize(_savedSize!);
          _windowsMini = false;
        } else {
          _savedSize = await windowManager.getSize();
          await windowManager.setSize(const Size(420, 640));
          await windowManager.setAlwaysOnTop(true);
          _windowsMini = true;
        }
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }
}
