import 'dart:io';
import 'package:flutter/material.dart';

/// Which layer of the avatar is drawn. Pure helper so the
/// priority is testable without a widget binding:
///
/// 1. [AvatarDisplay.photo] — the saved profile photo file.
/// 2. [AvatarDisplay.customIcon] — a custom app icon the user
///    picked for this account / provider (overrides the brand
///    logo, never the profile photo).
/// 3. [AvatarDisplay.brandLogo] — the service's brand logo asset.
/// 4. [AvatarDisplay.letter] — brand letter (or name letter) on
///    the brand / chosen / deterministic colour.
enum AvatarDisplay { photo, customIcon, brandLogo, letter }

/// Avatar priority, as pure logic: a photo always wins, then a
/// custom icon, then a brand logo asset, then the letter
/// fallback. [hasPhoto] means a non-empty
/// [CouncilAvatar.avatarPath] pointing at an existing file;
/// [hasCustomIcon] means a non-empty
/// [CouncilAvatar.customIconPath] pointing at an existing file;
/// [hasBrandAsset] means a non-null [CouncilAvatar.brandAsset].
AvatarDisplay resolveAvatarDisplay({
  required bool hasPhoto,
  required bool hasBrandAsset,
  bool hasCustomIcon = false,
}) {
  if (hasPhoto) return AvatarDisplay.photo;
  if (hasCustomIcon) return AvatarDisplay.customIcon;
  if (hasBrandAsset) return AvatarDisplay.brandLogo;
  return AvatarDisplay.letter;
}

/// Shared avatar: the saved photo file when [avatarPath] points
/// to an existing file, otherwise the custom app icon
/// ([customIconPath]), otherwise the service's brand logo asset
/// ([brandAsset]) on the brand colour, otherwise the brand letter
/// ([brandLetter]) — or the first letter of [name] — on a
/// coloured background.
///
/// A photo or logo that fails to load falls back to the letter —
/// never a red error screen.
///
/// GIF animation: a photo / custom icon is drawn with
/// `ClipOval` + `Image.file` — the [Image] widget decodes an
/// animated GIF frame by frame, so a GIF avatar actually
/// animates. It is deliberately NOT drawn with
/// `CircleAvatar(backgroundImage: FileImage(...))`: that path
/// paints through a [DecorationImage], which only ever shows
/// the GIF's first frame (a static picture), so a GIF picked as
/// an avatar would silently stop animating.
///
/// Backward compatible: the original parameters ([avatarPath],
/// [avatarColor], [name], [radius]) behave exactly as before
/// when no brand parameters are given (council agents).
/// Role icon for a council member (1.1.70, Aref: each member
/// gets a picture/icon matching their job). Used as the
/// avatar when no profile photo is set; a saved photo still
/// wins. Unknown/custom roles fall back by name keywords,
/// then a generic person icon.
IconData councilRoleIcon(String? role, String name) {
  switch ((role ?? '').toLowerCase()) {
    case 'manager':
      return Icons.business_center; // مدیر کل
    case 'chief':
      return Icons.gavel; // رئیس شورا
    case 'supervisor':
      return Icons.visibility; // ناظر ارشد
    case 'researcher':
      return Icons.science; // پژوهشگر
    case 'analyst':
      return Icons.analytics; // تحلیلگر
    case 'specialist':
      return Icons.engineering; // عضو متخصص
  }
  final n = name;
  if (n.contains('مدیر')) return Icons.business_center;
  if (n.contains('رئیس')) return Icons.gavel;
  if (n.contains('ناظر')) return Icons.visibility;
  if (n.contains('پژوهش')) return Icons.science;
  if (n.contains('تحلیل')) return Icons.analytics;
  if (n.contains('متخصص')) return Icons.engineering;
  if (n.contains('حقوق') || n.contains('قانون')) return Icons.balance;
  if (n.contains('مالی') || n.contains('حساب')) return Icons.account_balance;
  if (n.contains('فنی') || n.contains('برنامه')) return Icons.code;
  if (n.contains('پزشک') || n.contains('سلامت')) return Icons.medical_services;
  if (n.contains('بازاریاب') || n.contains('فروش')) return Icons.campaign;
  return Icons.person;
}

class CouncilAvatar extends StatefulWidget {
  final String? avatarPath;

  /// Custom app icon for this account / provider, copied into
  /// the app's documents dir by [AvatarService] (same rule as
  /// [avatarPath]). Shown only when there is no profile photo;
  /// it overrides the brand logo, never the photo, and never
  /// leaks to another account — it lives on the account (or the
  /// per-provider icon store), not on the provider catalog.
  final String? customIconPath;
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

  /// Council role (manager/chief/supervisor/researcher/
  /// analyst/specialist): shows the matching job icon as the
  /// avatar when no photo/custom icon/brand logo is set.
  final String? role;

  const CouncilAvatar({
    super.key,
    this.avatarPath,
    this.customIconPath,
    this.avatarColor,
    required this.name,
    this.radius = 20,
    this.brandAsset,
    this.brandColor,
    this.brandLetter,
    this.role,
  });

  @override
  State<CouncilAvatar> createState() => _CouncilAvatarState();
}

class _CouncilAvatarState extends State<CouncilAvatar> {
  bool _imageFailed = false;

  @override
  void didUpdateWidget(CouncilAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.avatarPath != widget.avatarPath ||
        oldWidget.customIconPath != widget.customIconPath) {
      _imageFailed = false;
    }
  }

  /// An image file drawn through the [Image] widget (never
  /// through a [DecorationImage]): GIFs animate, a load failure
  /// flips [_imageFailed] so the next build falls through to the
  /// logo / letter instead of showing a red error.
  Widget _animatedFileImage(String path) {
    final size = widget.radius * 2;
    return SizedBox(
      width: size,
      height: size,
      child: ClipOval(
        child: Image.file(
          File(path),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) {
            if (mounted && !_imageFailed) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !_imageFailed) {
                  setState(() => _imageFailed = true);
                }
              });
            }
            return const SizedBox.shrink();
          },
        ),
      ),
    );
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
    final iconPath = widget.customIconPath;
    final hasIconFile = !_imageFailed &&
        iconPath != null &&
        iconPath.isNotEmpty &&
        File(iconPath).existsSync();
    final display = resolveAvatarDisplay(
      hasPhoto: hasFile,
      hasBrandAsset: widget.brandAsset != null,
      hasCustomIcon: hasIconFile,
    );
    switch (display) {
      case AvatarDisplay.photo:
        // ClipOval + Image.file: a GIF avatar animates here.
        // (CircleAvatar + FileImage would show only its first
        // frame — see the class doc.)
        return _animatedFileImage(path!);
      case AvatarDisplay.customIcon:
        return _animatedFileImage(iconPath!);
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
          child: widget.role != null
              ? Icon(councilRoleIcon(widget.role, widget.name),
                  color: Colors.white, size: widget.radius * 1.1)
              : _letterText(),
        );
    }
  }
}
