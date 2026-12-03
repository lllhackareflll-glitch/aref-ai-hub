import 'package:flutter/material.dart';

/// Blue verified check badge, social-network style: a #1D9BF0
/// circle with a white bold check. Shown next to the council
/// name («شورای مشاوره هوش مصنوعی») wherever it is displayed.
class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({
    super.key,
    this.size = 17,
    this.tooltip = 'تأییدشده',
  });

  /// Diameter of the blue circle in logical pixels.
  final double size;

  /// Long-press tooltip; null shows no tooltip.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final badge = Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: Color(0xFF1D9BF0),
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.check,
        color: Colors.white,
        size: size * 0.62,
      ),
    );
    final tip = tooltip;
    if (tip == null || tip.isEmpty) return badge;
    return Tooltip(message: tip, child: badge);
  }
}
