import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A picture of a known natural size, laid out as it will be once it has
/// arrived.
///
/// A replaced box whose `width` and `height` are both `auto` is its
/// natural size where nothing else sizes it, and where it is given one
/// length -- a flex line stretches it across, a grid area or two insets
/// hold it -- the other follows its natural ratio (CSS 2.1 10.3.2, 10.6.2;
/// css-sizing-3 5.1). Flutter's `Image` does both from the decoded
/// picture, which an app still loading its pictures does not have yet; a
/// `SizedBox` of the natural size does neither: a 1x1 picture stretched to
/// 180 across a flex row stays 1 wide where Chrome draws it 180 by 180
/// (WPT css/css-flexbox/flex-cross-size-border-box-001).
///
/// It sizes as `Image` does with that picture (Flutter's
/// `constrainSizeAndAttemptToPreserveAspectRatio`), except that its
/// min-content width is its natural one too, as a picture's is in CSS.
class NaturalSize extends SingleChildRenderObjectWidget {
  const NaturalSize({super.key, required this.width, required this.height, super.child})
    : assert(width >= 0 && height >= 0);

  /// The picture's natural width and height.
  final double width, height;

  @override
  RenderNaturalSize createRenderObject(BuildContext context) => RenderNaturalSize(Size(width, height));

  @override
  void updateRenderObject(BuildContext context, RenderNaturalSize renderObject) {
    renderObject.natural = Size(width, height);
  }
}

class RenderNaturalSize extends RenderProxyBox {
  RenderNaturalSize(this._natural, [RenderBox? child]) : super(child);

  Size _natural;
  set natural(Size value) {
    if (value == _natural) return;
    _natural = value;
    markNeedsLayout();
  }

  Size _sizeFor(BoxConstraints constraints) => constraints.constrainSizeAndAttemptToPreserveAspectRatio(_natural);

  @override
  double computeMinIntrinsicWidth(double height) => _sizeFor(BoxConstraints.tightForFinite(height: height)).width;

  @override
  double computeMaxIntrinsicWidth(double height) => _sizeFor(BoxConstraints.tightForFinite(height: height)).width;

  @override
  double computeMinIntrinsicHeight(double width) => _sizeFor(BoxConstraints.tightForFinite(width: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) => _sizeFor(BoxConstraints.tightForFinite(width: width)).height;

  @override
  Size computeDryLayout(BoxConstraints constraints) => _sizeFor(constraints);

  @override
  void performLayout() {
    size = _sizeFor(constraints);
    child?.layout(BoxConstraints.tight(size));
  }
}
