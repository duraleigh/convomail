import 'package:flutter/material.dart';

import '../theme/phone_theme.dart';
import '../theme/symbols.dart';

/// A picture, as every screen draws one. On the PC it is the Material
/// picture it was given. In the phone's look it is its match in Google's
/// outlined set (Material Symbols), drawn as an outline unless it means
/// "on" or "chosen" ([fill] says so outright).
class AppIcon extends StatelessWidget {
  const AppIcon(this.icon, {super.key, this.size, this.color, this.fill, this.semanticLabel, this.textDirection, this.shadows, this.applyTextScaling});

  final IconData? icon;
  final double? size;
  final Color? color;

  /// 1 draws the phone's picture filled in, 0 as an outline. Left out, the
  /// picture decides (a star that is on is filled).
  final double? fill;
  final String? semanticLabel;
  final TextDirection? textDirection;
  final List<Shadow>? shadows;
  final bool? applyTextScaling;

  @override
  Widget build(BuildContext context) {
    final i = icon;
    final symbol = i == null || PhoneLook.of(context) == null ? null : (i.fontFamily == 'MaterialSymbolsOutlined' ? i : symbolFor(i));
    if (symbol == null) {
      return Icon(i, size: size, color: color, semanticLabel: semanticLabel, textDirection: textDirection, shadows: shadows, applyTextScaling: applyTextScaling);
    }
    return Icon(
      symbol,
      size: size,
      color: color,
      fill: fill ?? (symbolFilled(i!) ? 1 : 0),
      weight: 400,
      grade: 0,
      opticalSize: (size ?? IconTheme.of(context).size ?? 24).clamp(20, 48).toDouble(),
      semanticLabel: semanticLabel,
      textDirection: textDirection,
      shadows: shadows,
      applyTextScaling: applyTextScaling,
    );
  }
}
