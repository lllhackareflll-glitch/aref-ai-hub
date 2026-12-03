import 'dart:io';
import 'package:flutter/material.dart';

/// Which layer of the avatar is drawn. Pure helper so the
/// priority is testable without a widget binding:
///
/// 1. [AvatarDisplay.photo] — the saved profile photo file.
/// 2. [AvatarDisplay.brandLogo] — the service's brand logo asset.
/// 3. [AvatarDisplay.letter] — brand letter (or name letter) on
///    the brand / chosen / deterministic colour.
enum AvatarDisplay { photo, brandLogo, letter }

/// Avatar priority, as pure logic: a photo always wins, then a
/// brand logo asset, then the letter fallback. [hasPhoto] means a
/// non-empty [CouncilAvatar.avatarPath] pointing at an existing
/// file; [hasBrandAsset] means a non-null [CouncilAvatar.brandAsset].
AvatarDisplay resolveAvatarDisplay({
  required bool hasPhoto,
  required bool hasBrandAsset,
}) {
  if (hasPhoto) return AvatarDisplay.photo;
  if (hasBrandAsset) return AvatarDisplay.brandLogo;
  return AvatarDisplay.letter;
}

/// Shared avatar: the saved photo file when [avatarPath] points
/// to an existing file, otherwise the service's brand logo asset
/// ([brandAsset]) on the brand colour, otherwise the brand letter
/// ([brandLetter]) — or the first letter of [name] — on a
/// coloured background.
///
/// A photo or logo that fails to load falls back to the letter —
/// never a red error screen.
///
/// Backward compatible: the original parameters ([avatarPath],
/// [avatarColor], [name], [radius]) behave exactly as before
/// when no brand parameters are given (council agents).
class CouncilAvatar extends StatefulWidget {
  final String? avatarPath;
  final int? avatarColor;
  final String name;
  final double radius;

  /// Brand logo asset path (e.g. 'assets/brand/telegram.png'
  /// from [brandAssetPaths]). White glyph on transparency, drawn
  /// on the brand colour circle.
  final String? brandAsset;

  /// Brand background colour (ARGB int, e.g. a catalog
  /// [ProviderInfo.brandColor]). Wins over [avatarColor] when
  /// the brand logo or the brand letter is shown; [avatarColor]
  /// (the user's own choice) is used when no brand colour is
  /// given — e.g. for council agents.
  final int? brandColor;

  /// Brand letter / symbol for the letter fallback (e.g. a
  /// catalog [ProviderInfo.brandLetter]). Wins over the first
  /// letter of [name] when given.
  final String? brandLetter;

  const CouncilAvatar({
    super.key,
    this.avatarPath,
    this.avatarColor,
    required this.name,
    this.radius = 20,
    this.brandAsset,
    this.brandColor,
    this.brandLetter,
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

  /// Background colour: the brand colour first, then the chosen
  /// colour, then a deterministic one derived from the name
  /// (gold/violet family first).
  int get _colorValue {
    if (widget.brandColor != null) return widget.brandColor!;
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
    final brand = widget.brandLetter?.trim() ?? '';
    if (brand.isNotEmpty) return brand;
    final t = widget.name.trim();
    return t.isEmpty ? '؟' : t[0];
  }

  Widget _letterText() {
    final letter = _letter;
    return Text(
      letter,
      style: TextStyle(
        color: Colors.white,
        // Two-character brand letters (e.g. 'Cx') need a smaller
        // font to stay inside the circle.
        fontSize: letter.length > 1 ? widget.radius * 0.7 : widget.radius,
        fontWeight: FontWeight.bold,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.avatarPath;
    final hasFile = !_imageFailed &&
        path != null &&
        path.isNotEmpty &&
        File(path).existsSync();
    final display = resolveAvatarDisplay(
      hasPhoto: hasFile,
      hasBrandAsset: widget.brandAsset != null,
    );
    switch (display) {
      case AvatarDisplay.photo:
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
      case AvatarDisplay.brandLogo:
        return CircleAvatar(
          radius: widget.radius,
          backgroundColor: Color(_colorValue),
          child: Padding(
            padding: EdgeInsets.all(widget.radius * 0.28),
            child: Image.asset(
              widget.brandAsset!,
              fit: BoxFit.contain,
              // A missing / corrupt asset falls back to the letter
              // in place — no state flag needed, the error builder
              // itself renders the fallback.
              errorBuilder: (_, __, ___) => _letterText(),
            ),
          ),
        );
      case AvatarDisplay.letter:
        return CircleAvatar(
          radius: widget.radius,
          backgroundColor: Color(_colorValue),
          child: _letterText(),
        );
    }
  }
}
