import 'dart:io';
import 'package:flutter/material.dart';

/// Shared council avatar: the saved photo file when [avatarPath]
/// points to an existing file, otherwise the first letter of
/// [name] on a coloured background.
///
/// A photo that fails to load falls back to the letter — never a
/// red error screen.
class CouncilAvatar extends StatefulWidget {
  final String? avatarPath;
  final int? avatarColor;
  final String name;
  final double radius;

  const CouncilAvatar({
    super.key,
    this.avatarPath,
    this.avatarColor,
    required this.name,
    this.radius = 20,
  });

  @override
  State<CouncilAvatar> createState() => _CouncilAvatarState();
}

class _CouncilAvatarState extends State<CouncilAvatar> {
  bool _imageFailed = false;

  @override
  void didUpdateWidget(CouncilAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.avatarPath != widget.avatarPath) {
      _imageFailed = false;
    }
  }

  /// Background colour: the chosen colour, or a deterministic one
  /// derived from the name (gold/violet family first).
  int get _colorValue {
    if (widget.avatarColor != null) return widget.avatarColor!;
    const palette = [
      0xFFD4AF37, // gold
      0xFF8B5CF6, // violet
      0xFF34D399, // green
      0xFF60A5FA, // blue
      0xFFF59E0B, // amber
      0xFF14B8A6, // teal
      0xFFF472B6, // pink
      0xFFA78BFA, // lavender
    ];
    var h = 0;
    final source = widget.name.trim().isEmpty ? '؟' : widget.name;
    for (var i = 0; i < source.length; i++) {
      h = (h * 31 + source.codeUnitAt(i)) & 0x7fffffff;
    }
    return palette[h % palette.length];
  }

  String get _letter {
    final t = widget.name.trim();
    return t.isEmpty ? '؟' : t[0];
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.avatarPath;
    final hasFile = !_imageFailed &&
        path != null &&
        path.isNotEmpty &&
        File(path).existsSync();
    if (hasFile) {
      return CircleAvatar(
        radius: widget.radius,
        backgroundColor: Colors.transparent,
        backgroundImage: FileImage(File(path!)),
        onBackgroundImageError: (_, __) {
          if (mounted && !_imageFailed) {
            setState(() => _imageFailed = true);
          }
        },
      );
    }
    return CircleAvatar(
      radius: widget.radius,
      backgroundColor: Color(_colorValue),
      child: Text(
        _letter,
        style: TextStyle(
          color: Colors.white,
          fontSize: widget.radius,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
