import 'package:flutter/material.dart';

/// Shared purple glassmorphism palette for the TurkBot home,
/// agents, activity and analytics screens (matches the reference
/// design: deep purple/navy gradient, glass cards, lavender
/// accent, white bold numbers, grey-lavender labels).
class PurpleStyle {
  // 1.1.74 (Aref 06:30): two-tone page — bright light at
  // top fading into deep shadow at bottom, with violet /
  // teal accent glow. Text stays white/lavender on the
  // darker half where content sits; top light is behind
  // headers only.
  static const bgTop = Color(0xFF7C5CD6);
  static const bgMid = Color(0xFF3B2566);
  static const bgBottom = Color(0xFF07040F);

  static const LinearGradient pageGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0xFF9D7BEB),
      bgTop,
      Color(0xFF4C3482),
      bgMid,
      bgBottom,
    ],
    stops: [0.0, 0.18, 0.42, 0.68, 1.0],
  );

  /// Accent glow gradient for hero/stat cards (light ->
  /// shadow with colour), phone + computer.
  static const LinearGradient accentGradient = LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: [Color(0xFF8B5CF6), Color(0xFF5B3FA8), Color(0xFF1E1238)],
  );

  // Glass card: semi-transparent purple with a subtle light border.
  static const Color cardFill = Color(0xFF3B2A63);
  static const Color cardBorder = Color(0x1FFFFFFF);
  static const double cardRadius = 20;

  static BoxDecoration glass({double radius = cardRadius}) => BoxDecoration(
        color: cardFill.withOpacity(0.45),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white.withOpacity(0.10)),
      );

  // Accent: violet pill / lavender highlight (reference style).
  static const Color accent = Color(0xFF8B5CF6);
  static const Color lavender = Color(0xFFA78BFA);
  static const Color accentSoft = Color(0xFF6D28D9);

  // Text.
  static const Color titleText = Colors.white;
  static const Color labelText = Color(0xFFB7A8D9); // grey-lavender
  static const Color faintText = Color(0xFF8E82B3);

  // Status colours.
  static const Color okGreen = Color(0xFF34D399);
  static const Color warnAmber = Color(0xFFFBBF24);
  static const Color offGrey = Color(0xFF9CA3AF);
  static const Color busyPurple = Color(0xFFC084FC);

  /// Section header row: bold title on the right (RTL) and an
  /// optional 'View all' action on the left.
  static Widget sectionHeader(
    String title, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: titleText,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        if (actionLabel != null && onAction != null)
          TextButton(
            onPressed: onAction,
            child: Text(
              actionLabel,
              style: const TextStyle(color: lavender, fontSize: 13),
            ),
          ),
      ],
    );
  }

  /// Developer credit line (small grey centred text), shown at the
  /// bottom of pages and in guides.
  static Widget developerCredit() {
    return const Padding(
      padding: EdgeInsets.only(top: 24, bottom: 8),
      child: Text(
        'برنامه‌نویس: عارف خیراندیش | تماس: 09117839401',
        style: TextStyle(color: faintText, fontSize: 12),
        textAlign: TextAlign.center,
      ),
    );
  }
}
