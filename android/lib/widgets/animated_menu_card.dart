import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Animated 3D menu card — Advanced mode only (Item 3, D1–D3).
///
/// Wraps an existing menu card/row (same child widget tree: title,
/// subtitle, icon, badge, lock state, chevron — nothing inside the
/// child changes) and adds, ONLY when [enabled] is true:
///
/// * perspective tilt — one [Matrix4] with
///   `setEntry(3, 2, 0.0015)` + a small rotateX that settles from
///   0.12 rad as the card enters, plus a press rotateY;
/// * staggered entry — the card fades in and slides up 14 px while
///   the rotateX settles, driven by a per-card [Interval] over the
///   menu's ONE shared [AnimationController] (see
///   [menuEntryAnimation]);
/// * press depth — while pressed the card tilts a little toward its
///   trailing (chevron) edge and scales to 0.98. The tilt is driven
///   by a [Listener] (raw pointer events), NOT a [GestureDetector],
///   so it never competes with the [InkWell]/tap handling inside
///   the child.
///
/// RTL note (Persian layout): in RTL the chevron/trailing edge is
/// on the LEFT, so the press rotateY is +0.045 rad (left edge
/// toward the viewer). In LTR it is −0.045 rad (right edge toward
/// the viewer). rotateX is vertical, so it is the same in both
/// directions.
///
/// Performance (D3): the entry animation uses ONE shared controller
/// per menu; every card is just an [AnimatedBuilder] + [Transform]
/// + [Opacity] around the already-built child (the child is passed
/// as the builder's `child`, so the card subtree is built once and
/// never rebuilt per frame). The press tilt is a short (120 ms)
/// implicit tween that only runs while a press starts/ends. No
/// blur, shadow or decoration is animated per frame — the glass
/// decoration inside the child stays static.
///
/// Simple mode (D2): when [enabled] is false this returns [child]
/// untouched — same widget tree as today, zero transforms, zero
/// animations. Callers gate on `settings.advancedMode`.
///
/// Device test: UNTESTED — no real-device run was possible here;
/// smoothness on a real phone is not claimed.
class AnimatedMenuCard extends StatefulWidget {
  /// The existing menu card/row, unchanged.
  final Widget child;

  /// True only in Advanced mode (`settings.advancedMode`).
  /// False returns [child] exactly as-is.
  final bool enabled;

  /// Per-card entry progress (0 → 1), an [Interval] over the
  /// menu's shared controller — see [menuEntryAnimation]. Ignored
  /// when [enabled] is false; null means "already entered".
  final Animation<double>? entry;

  /// rotateX (radians) at entry start; settles to 0. Default 0.12.
  final double entryTilt;

  /// rotateY (radians) while pressed; sign is flipped for RTL.
  /// Default 0.045.
  final double pressTilt;

  /// Scale while pressed. Default 0.98.
  final double pressScale;

  const AnimatedMenuCard({
    super.key,
    required this.child,
    required this.enabled,
    this.entry,
    this.entryTilt = 0.12,
    this.pressTilt = 0.045,
    this.pressScale = 0.98,
  });

  @override
  State<AnimatedMenuCard> createState() => _AnimatedMenuCardState();
}

class _AnimatedMenuCardState extends State<AnimatedMenuCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    // D2: Simple mode — the exact current tree, no wrapper at all.
    if (!widget.enabled) return widget.child;

    // RTL: the trailing/chevron edge is on the left, so a positive
    // rotateY brings that edge toward the viewer; LTR is mirrored.
    final rtl =
        Directionality.of(context) == TextDirection.rtl;
    final pressSign = rtl ? 1.0 : -1.0;
    final entry =
        widget.entry ?? const AlwaysStoppedAnimation<double>(1.0);

    return Listener(
      // Raw pointer events only: never steals the tap from the
      // InkWell inside the child, and works for mouse/touch alike.
      onPointerDown: (_) {
        if (!_pressed) setState(() => _pressed = true);
      },
      onPointerUp: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      onPointerCancel: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      child: AnimatedBuilder(
        animation: entry,
        // `child` below is built once; only Opacity/Transform
        // rebuild on each animation tick (D3).
        child: widget.child,
        builder: (context, child) {
          // An Interval CurvedAnimation already yields 0..1, so
          // no clamp is needed (and `num.clamp` would widen the
          // type to num, which Opacity/Offset reject).
          final t = entry.value;
          final settle = 1.0 - t;
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, settle * 14),
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  end: _pressed ? 1.0 : 0.0,
                ),
                duration: const Duration(milliseconds: 120),
                child: child,
                builder: (context, press, child) {
                  final matrix = Matrix4.identity()
                    // Perspective depth for the 3D tilt.
                    ..setEntry(3, 2, 0.0015)
                    // Entry: slight rotateX, settles flat.
                    ..rotateX(widget.entryTilt * settle)
                    // Press: gentle tilt toward the chevron edge.
                    ..rotateY(pressSign * widget.pressTilt * press)
                    ..scale(1.0 -
                        (1.0 - widget.pressScale) * press);
                  return Transform(
                    transform: matrix,
                    alignment: Alignment.center,
                    child: child,
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Staggered entry animation for card number [index] over the
/// menu's ONE shared [controller] (D3: a single controller per
/// menu, ~700 ms total; each card animates ~250–400 ms inside its
/// own window, starting 60 ms after the previous card). Later
/// cards are clamped so the whole menu still finishes with the
/// controller — the stagger never stretches the total time.
Animation<double> menuEntryAnimation(
  AnimationController controller,
  int index,
) {
  // math.min keeps the values double (num.clamp would widen
  // them to num, which Interval rejects).
  final start = math.min(index * 0.06, 0.55);
  final end = math.min(start + 0.45, 1.0);
  return CurvedAnimation(
    parent: controller,
    curve: Interval(start, end, curve: Curves.easeOutCubic),
  );
}
