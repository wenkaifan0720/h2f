import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'dry.dart';

/// A backdrop blur whose border box can extend past an ancestor's clip.
///
/// Use under a clip matching the element's border box (including rounded
/// corners). Filter Effects 2 §2.1 mirrors the backdrop at that box's edge.
/// An ancestor can crop the output yet leave pixels on screen outside its
/// clip that still contribute to the blur.
class ClippedBackdropBlur extends SingleChildRenderObjectWidget {
  const ClippedBackdropBlur({super.key, required this.sigma, super.child}) : assert(sigma >= 0);

  final double sigma;

  @override
  RenderClippedBackdropBlur createRenderObject(BuildContext context) => RenderClippedBackdropBlur(sigma);

  @override
  void updateRenderObject(BuildContext context, RenderClippedBackdropBlur renderObject) => renderObject.sigma = sigma;
}

class RenderClippedBackdropBlur extends RenderProxyBox with ChildDryBaseline, KeptUnderHatch {
  RenderClippedBackdropBlur(this._sigma);
  double _sigma;
  double get sigma => _sigma;
  set sigma(double value) {
    if (_sigma == value) return;
    _sigma = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (sigma == 0) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final capture = layer as _BackdropLayer? ?? _BackdropLayer(this);
    layer = capture..offset = offset;
    context.pushLayer(capture, super.paint, offset);
  }

  /// Maps the part of the border box on screen into its visible rectangle.
  /// A null matrix leaves the source at its original resolution.
  Matrix4? _captureTransform(Offset offset) {
    if (!attached || !hasSize) return null;
    var source = Offset.zero & size;
    var visible = source;
    RenderObject child = this;
    while (child.parent != null) {
      final parent = child.parent!;
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null || parent is RenderView) {
        final m = Matrix4.tryInvert(getTransformTo(parent));
        // A rotated or perspective clip cannot be represented by two
        // independent scale factors. Keep the ordinary bounded capture.
        if (m == null || m.entry(0, 1) != 0 || m.entry(1, 0) != 0 || m.entry(3, 0) != 0 || m.entry(3, 1) != 0) {
          return null;
        }
        if (clip != null) {
          visible = visible.intersect(MatrixUtils.transformRect(m, clip));
        }
        if (parent is RenderView) {
          source = source.intersect(MatrixUtils.transformRect(m, parent.paintBounds));
        }
      }
      child = parent;
    }
    visible = visible.intersect(source);
    if (visible.isEmpty || source == visible) return null;
    source = source.shift(offset);
    visible = visible.shift(offset);
    final sx = visible.width / source.width, sy = visible.height / source.height;
    return Matrix4.identity()
      ..setEntry(0, 0, sx)
      ..setEntry(1, 1, sy)
      ..setEntry(0, 3, visible.left - source.left * sx)
      ..setEntry(1, 3, visible.top - source.top * sy);
  }
}

class _BackdropLayer extends ContainerLayer {
  _BackdropLayer(this.box);
  final RenderClippedBackdropBlur box;
  Offset offset = Offset.zero;
  static const _copy = ColorFilter.matrix([
    1, 0, 0, 0, 0, //
    0, 1, 0, 0, 0, //
    0, 0, 1, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  // An ancestor may scroll or transform a retained repaint boundary without
  // repainting this widget. Resolve the visible area when building the scene.
  @override
  bool get alwaysNeedsAddToScene => true;

  @override
  void addToScene(ui.SceneBuilder builder) {
    final m = box._captureTransform(offset);
    final capture = m == null ? _copy : ui.ImageFilter.matrix(m.storage);
    engineLayer = builder.pushBackdropFilter(capture, oldLayer: engineLayer as ui.BackdropFilterEngineLayer?);
    // Fit the entire input into the surface the clip made available. Blur
    // in that coordinate system, then map the pixels back before painting
    // the child. This leaves the Gaussian's extent in CSS pixels unchanged.
    final blur = builder.pushBackdropFilter(
      ui.ImageFilter.blur(
        sigmaX: box.sigma * (m?.entry(0, 0) ?? 1),
        sigmaY: box.sigma * (m?.entry(1, 1) ?? 1),
        tileMode: TileMode.mirror,
      ),
      blendMode: BlendMode.src,
    );
    final expand = m == null
        ? null
        : builder.pushBackdropFilter(ui.ImageFilter.matrix(Matrix4.inverted(m).storage), blendMode: BlendMode.src);
    addChildrenToScene(builder);
    if (expand != null) {
      builder.pop();
      expand.dispose();
    }
    builder.pop();
    blur.dispose();
    builder.pop();
  }
}
