import 'package:flutter/foundation.dart';

/// A face's vertical metrics in its own units (its `unitsPerEm`), as a
/// browser on macOS reads them: `hhea`'s ascender, descender and line gap,
/// and OS/2's x-height. [LineBox] and [InlineFont] place a line's baseline
/// by them at the text's size, rounded as Blink rounds them, so a page
/// states each face once rather than its pixels at every size.
@immutable
class FaceMetrics {
  const FaceMetrics({
    required this.unitsPerEm,
    required this.ascent,
    required this.descent,
    this.lineGap = 0,
    this.xHeight,
    this.macTaller = false,
  });

  final int unitsPerEm;

  /// Over the baseline and under it (both positive), in font units.
  final int ascent, descent;

  /// The face's own gap between lines (`line-height: normal`).
  final int lineGap;

  /// The height of a lowercase x; null where the face does not say.
  final int? xHeight;

  /// Whether Blink on macOS raises the ascent by 15% of the content area,
  /// as it does for Times, Helvetica and Courier
  /// (`FontMetrics::AscentDescentWithHacks`).
  final bool macTaller;

  /// The ascent at [size], to a whole pixel as Blink rounds it.
  double ascentAt(double size) {
    final k = size / unitsPerEm;
    final a = (ascent * k).roundToDouble();
    if (!macTaller) return a;
    final d = (descent * k).roundToDouble();
    return a + ((a + d) * 0.15 + 0.5).floorToDouble();
  }

  /// The descent at [size], to a whole pixel.
  double descentAt(double size) => (descent * (size / unitsPerEm)).roundToDouble();

  /// The line gap at [size], to a whole pixel.
  double lineGapAt(double size) => (lineGap * (size / unitsPerEm)).roundToDouble();

  /// The x-height at [size]; half the size where the face has none.
  double xHeightAt(double size) {
    final x = xHeight;
    if (x == null || x <= 0) return size / 2;
    return double.parse((x * (size / unitsPerEm)).toStringAsFixed(3));
  }

  /// Where the baseline of a line [lineHeight] tall sits from its top at
  /// [size]: the ascent with the floor of half the leading over it, in whole
  /// pixels, as Blink splits the leading (`CalculateLeadingSpace`).
  double baselineIn(double lineHeight, double size) {
    final a = ascentAt(size), d = descentAt(size);
    return a + ((lineHeight - a - d) / 2).floorToDouble();
  }

  @override
  bool operator ==(Object other) =>
      other is FaceMetrics &&
      other.unitsPerEm == unitsPerEm &&
      other.ascent == ascent &&
      other.descent == descent &&
      other.lineGap == lineGap &&
      other.xHeight == xHeight &&
      other.macTaller == macTaller;

  @override
  int get hashCode => Object.hash(unitsPerEm, ascent, descent, lineGap, xHeight, macTaller);
}
