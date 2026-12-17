import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Renders an SVG asset inside a fixed square box.
///
/// `vector_graphics` derives the width from the height and the SVG's intrinsic
/// aspect ratio when `SvgPicture` is built, so passing a non-square asset (such
/// as the Docker logo) would make it wider than the requested icon size and
/// push text/buttons out of alignment. Leaving width/height to the outer
/// [SizedBox] keeps the layout square while [BoxFit.contain] preserves the
/// artwork's proportions.
class SvgIcon extends StatelessWidget {
  const SvgIcon(this.asset, {super.key, this.size = 24, this.colorFilter});

  final String asset;
  final double size;
  final ColorFilter? colorFilter;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: SvgPicture.asset(
        asset,
        fit: BoxFit.contain,
        colorFilter: colorFilter,
      ),
    );
  }
}
