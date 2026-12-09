/// A picture painted on whole pixel edges.
library;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Paints [child], a picture, as Blink paints a replaced element's image:
/// on whole logical pixels before device scaling.
///
/// Blink places the image in its content box (`object-fit`,
/// `object-position`), rounds the edges of that rect and of the content
/// box to whole pixels, and draws the image into the first, clipped to the
/// second where the image overhangs the box (ImagePainter::PaintIntoRect).
/// Flutter draws it at the fractional edges, where a strip a pixel wide
/// along each blends with what is under it: a cover photo in a column
/// 124.67px wide.
///
/// With [natural], the picture's own size, the box places it by [fit] and
/// [alignment] and lays [child] out at that rect: the child is a picture
/// drawn to fill its own box (`BoxFit.fill`). Without it [child] fills the
/// box. The box is as big as [child] is under its constraints. Layout and
/// hit testing keep their fractional values; only the paint moves, by a
/// fraction of a pixel. It paints unsnapped under a transform other than a
/// translation.
class SnappedPicture extends SingleChildRenderObjectWidget {
  const SnappedPicture({
    super.key,
    this.natural,
    this.fit = BoxFit.fill,
    this.alignment = Alignment.center,
    super.child,
  });

  /// The picture's own size, in the units [fit] compares.
  final Size? natural;

  /// `object-fit`: how the picture is sized in the box, where [natural] is
  /// given.
  final BoxFit fit;

  /// `object-position`: where the picture sits in the box, where [natural]
  /// is given.
  final Alignment alignment;

  @override
  RenderSnappedPicture createRenderObject(BuildContext context) =>
      RenderSnappedPicture(natural: natural, fit: fit, alignment: alignment);

  @override
  void updateRenderObject(BuildContext context, RenderSnappedPicture renderObject) {
    renderObject
      ..natural = natural
      ..fit = fit
      ..alignment = alignment;
  }
}

class RenderSnappedPicture extends RenderProxyBox {
  RenderSnappedPicture({Size? natural, BoxFit fit = BoxFit.fill, Alignment alignment = Alignment.center})
    : _natural = natural,
      _fit = fit,
      _alignment = alignment;

  Size? _natural;
  Size? get natural => _natural;
  set natural(Size? value) {
    if (_natural == value) return;
    _natural = value;
    markNeedsLayout();
  }

  BoxFit _fit;
  BoxFit get fit => _fit;
  set fit(BoxFit value) {
    if (_fit == value) return;
    _fit = value;
    markNeedsLayout();
  }

  Alignment _alignment;
  Alignment get alignment => _alignment;
  set alignment(Alignment value) {
    if (_alignment == value) return;
    _alignment = value;
    markNeedsLayout();
  }

  /// Where the picture is in this box.
  Rect _picture = Rect.zero;

  final _clipLayer = LayerHandle<ClipRectLayer>();
  final _transformLayer = LayerHandle<TransformLayer>();

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      _picture = Rect.zero;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    size = child.size;
    _picture = Offset.zero & size;
    final natural = _natural;
    if (natural == null || natural.isEmpty || size.isEmpty) return;
    // The whole picture's rect, as paintImage maps the part of it it shows
    // (source) onto the part of the box it fills (destination).
    final fitted = applyBoxFit(_fit, natural, size);
    if (fitted.source.isEmpty || fitted.destination.isEmpty) return;
    final shown = _alignment.inscribe(fitted.destination, Offset.zero & size);
    final from = _alignment.inscribe(fitted.source, Offset.zero & natural);
    final kx = shown.width / from.width, ky = shown.height / from.height;
    _picture = Rect.fromLTWH(
      shown.left - from.left * kx,
      shown.top - from.top * ky,
      natural.width * kx,
      natural.height * ky,
    );
    child.layout(BoxConstraints.tight(_picture.size));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    return result.addWithPaintOffset(
      offset: _picture.topLeft,
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(_picture.left, _picture.top, 0, 1);
  }

  static bool _holds(Rect outer, Rect inner) =>
      outer.left <= inner.left && outer.top <= inner.top && outer.right >= inner.right && outer.bottom >= inner.bottom;

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null || size.isEmpty || _picture.isEmpty) {
      _clipLayer.layer = null;
      _transformLayer.layer = null;
      return;
    }
    final overhangs = !_holds(Offset.zero & size, _picture);
    final origin = MatrixUtils.getAsTranslation(getTransformTo(null));
    if (origin == null) {
      _transformLayer.layer = null;
      if (!overhangs) {
        _clipLayer.layer = null;
        context.paintChild(child, offset + _picture.topLeft);
        return;
      }
      _clipLayer.layer = context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        (context, offset) => context.paintChild(child, offset + _picture.topLeft),
        oldLayer: _clipLayer.layer,
      );
      return;
    }
    double snap(double v) => (v + 0.5).floorToDouble();
    Rect snapped(Rect r) => Rect.fromLTRB(snap(r.left), snap(r.top), snap(r.right), snap(r.bottom));
    // In paint space: where this box is painted, its global place snapped.
    final shift = offset - origin;
    final picture = _picture.shift(origin);
    final dest = snapped(picture).shift(shift);
    final clip = snapped(origin & size).shift(shift).intersect(dest);
    if (dest.isEmpty || clip.isEmpty) {
      _clipLayer.layer = null;
      _transformLayer.layer = null;
      return;
    }
    void draw(PaintingContext context, Offset _) {
      if (dest.size == _picture.size) {
        _transformLayer.layer = null;
        context.paintChild(child, dest.topLeft);
        return;
      }
      final transform = Matrix4.identity()
        ..scaleByDouble(dest.width / _picture.width, dest.height / _picture.height, 1, 1);
      _transformLayer.layer = context.pushTransform(
        needsCompositing,
        dest.topLeft,
        transform,
        (context, offset) => context.paintChild(child, offset),
        oldLayer: _transformLayer.layer,
      );
    }

    if (!overhangs) {
      _clipLayer.layer = null;
      draw(context, offset);
      return;
    }
    _clipLayer.layer = context.pushClipRect(needsCompositing, Offset.zero, clip, draw, oldLayer: _clipLayer.layer);
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    _transformLayer.layer = null;
    super.dispose();
  }
}
