import 'package:flutter/widgets.dart';

/// Responsive dashboard/menu grid (1.1.72, Aref Windows
/// photo 2026-12-14 04:54): grids hardcoded 4 columns, so
/// on a wide desktop window tiles became huge and sparse
/// (vast purple area, tiny icons far apart). Phone layout
/// is unchanged (4 columns); wider screens get more,
/// smaller, compact tiles.
int gridColumnsForWidth(double width) {
  if (width <= 480) return 4; // phone — unchanged
  if (width <= 700) return 6;
  if (width <= 1000) return 8;
  if (width <= 1400) return 10;
  return 12;
}

/// Columns for the current screen width.
int gridColumns(BuildContext context) =>
    gridColumnsForWidth(MediaQuery.sizeOf(context).width);

/// Cap content width on desktop so sections are not
/// stretched full-bleed; no effect on phone widths.
class MaxContentWidth extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  const MaxContentWidth({super.key, required this.child, this.maxWidth = 1280});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
