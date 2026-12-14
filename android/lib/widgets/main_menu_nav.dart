import 'package:flutter/widgets.dart';

/// Main-menu navigation (1.1.72, Aref video 04:56): tapping
/// the Home icon from ANY section/web must land directly
/// on the MAIN MENU (منوی اصلی), phone and computer — not
/// on an overlay/section view. The root MessengerScreen
/// registers [resetToMainMenu] (its _goHome); Home buttons
/// pop back to the root route and reset it to the main
/// menu state. Background-sync views keep every account
/// session alive while the user is on the main menu.
class MainMenuNav {
  static VoidCallback? resetToMainMenu;

  static void goMainMenu(BuildContext context) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    resetToMainMenu?.call();
  }
}
