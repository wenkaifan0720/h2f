import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

double _snap(double v) => (v + 0.5).floorToDouble();

/// Blink's pixel-snapped rect (SnapSizeToPixel): each edge rounds, and a
/// side longer than four LayoutUnits (1/16 px) that would round to nothing
/// keeps one pixel.
Rect _snapRect(Rect r) {
  final left = _snap(r.left), top = _snap(r.top);
  var right = _snap(r.right), bottom = _snap(r.bottom);
  if (right == left && r.width > _minSide) right = left + 1;
  if (bottom == top && r.height > _minSide) bottom = top + 1;
  return Rect.fromLTRB(left, top, right, bottom);
}

const _minSide = 4 / 64;

/// Clips overflow at the rounded padding edge used by a CSS background.
/// The rounded corners remain antialiased when the straight edges snap.
class SnappedClipRRect extends SingleChildRenderObjectWidget {
  const SnappedClipRRect({super.key, required this.borderRadius, super.child});

  final BorderRadius borderRadius;

  @override
  RenderProxyBox createRenderObject(BuildContext context) => _RenderSnappedClip(borderRadius);

  @override
  void updateRenderObject(BuildContext context, RenderProxyBox renderObject) {
    (renderObject as _RenderSnappedClip).borderRadius = borderRadius;
  }
}

class _RenderSnappedClip extends RenderProxyBox {
  _RenderSnappedClip(this._radius);

  BorderRadius _radius;
  set borderRadius(BorderRadius radius) {
    if (_radius == radius) return;
    _radius = radius;
    markNeedsPaint();
  }

  Rect get _bounds {
    final origin = MatrixUtils.getAsTranslation(getTransformTo(null));
    return origin == null ? Offset.zero & size : _snapRect(origin & size).shift(-origin);
  }

  @override
  Rect describeApproximatePaintClip(RenderObject child) => _bounds;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) {
      layer = null;
      return;
    }
    final rect = _bounds;
    layer = context.pushClipRRect(
      needsCompositing, offset, rect, _radius.toRRect(rect), super.paint,
      clipBehavior: Clip.antiAlias,
      oldLayer: layer as ClipRRectLayer?,
    );
  }
}

/// Paints an axis-aligned CSS background on whole logical pixel edges.
/// Layout, child paint offsets and hit testing retain their original bounds.
class SnappedBackground extends DecoratedBox {
  const SnappedBackground({
    super.key,
    required super.decoration,
    this.beforeScale = false,
    this.snap = true,
    super.child,
  });

  /// Snap the paint rect before a single, axis-aligned CSS scale.
  final bool beforeScale;

  /// Whether to snap paint edges to whole logical pixels; false paints like [DecoratedBox].
  final bool snap;

  @override
  RenderDecoratedBox createRenderObject(BuildContext context) {
    final box = super.createRenderObject(context);
    box.decoration = _SnappedDecoration(decoration, box, beforeScale, snap);
    return box;
  }

  @override
  void updateRenderObject(BuildContext context, RenderDecoratedBox renderObject) {
    final previous = renderObject.decoration as _SnappedDecoration;
    if (previous.source != decoration || previous.beforeScale != beforeScale || previous.snap != snap) {
      renderObject.decoration = _SnappedDecoration(decoration, renderObject, beforeScale, snap);
    }
    renderObject.configuration = createLocalImageConfiguration(context);
  }
}

class _SnappedDecoration extends Decoration {
  const _SnappedDecoration(this.source, this.box, this.beforeScale, this.snap);
  final Decoration source;
  final RenderBox box;
  final bool beforeScale;
  final bool snap;

  @override
  bool get isComplex => source.isComplex;

  @override
  bool hitTest(Size size, Offset position, {TextDirection? textDirection}) =>
      source.hitTest(size, position, textDirection: textDirection);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _SnappedPainter(source, box, beforeScale, snap, onChanged);
}

class _SnappedPainter extends BoxPainter {
  _SnappedPainter(this.source, this.box, this.beforeScale, this.snap, super.onChanged);
  final Decoration source;
  final RenderBox box;
  final bool beforeScale;
  final bool snap;
  Decoration? _active;
  BoxPainter? _painter;

  // CSS 2.1 §17.6.2. Two neighboring table cells each own half the
  // collapsed border. Snap its inner edge too, so an odd-width rule
  // covers the shared pixel exactly once.
  Decoration _snapBorder(Rect bounds) {
    final decoration = source;
    if (decoration is! BoxDecoration || decoration.borderRadius != null || decoration.shape != BoxShape.rectangle) {
      return source;
    }
    final border = decoration.border;
    if (border is! Border) return source;
    BorderSide edge(BorderSide side, double outer, double sign) {
      if (side.width % 1 == 0 || side.strokeAlign != BorderSide.strokeAlignInside) return side;
      final width = (_snap(outer + sign * side.width) - _snap(outer)).abs();
      return width == 0 ? BorderSide.none : side.copyWith(width: width);
    }

    final top = edge(border.top, bounds.top, 1);
    final right = edge(border.right, bounds.right, -1);
    final bottom = edge(border.bottom, bounds.bottom, -1);
    final left = edge(border.left, bounds.left, 1);
    if (top == border.top && right == border.right && bottom == border.bottom && left == border.left) return source;
    return decoration.copyWith(
      border: Border(top: top, right: right, bottom: bottom, left: left),
    );
  }

  BoxPainter _painterFor(Decoration decoration) {
    if (_active != decoration) {
      _painter?.dispose();
      _active = decoration;
      final notify = onChanged;
      _painter = notify == null ? decoration.createBoxPainter() : decoration.createBoxPainter(notify);
    }
    return _painter!;
  }

  // The scale composites a box already painted in its local coordinate
  // space. Its own origin snaps in the enclosing paint space.
  (Offset, Offset)? _paintSpace() {
    final global = MatrixUtils.getAsTranslation(box.getTransformTo(null));
    if (global != null) return (global, Offset.zero);
    if (!beforeScale) return null;
    for (var ancestor = box.parent; ancestor != null; ancestor = ancestor.parent) {
      if (ancestor is! RenderTransform) continue;
      final child = ancestor.child!;
      final transform = Matrix4.identity();
      ancestor.applyPaintTransform(child, transform);
      final sx = transform.entry(0, 0), sy = transform.entry(1, 1);
      if (sx <= 0 || sy <= 0 || transform != Matrix4.diagonal3Values(sx, sy, 1)) return null;
      final outer = MatrixUtils.getAsTranslation(ancestor.getTransformTo(null));
      final local = MatrixUtils.getAsTranslation(box.getTransformTo(child));
      if (outer == null || local == null) return null;
      return (local, Offset((_snap(outer.dx) - outer.dx) / sx, (_snap(outer.dy) - outer.dy) / sy));
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    if (!snap) {
      _painterFor(source).paint(canvas, offset, configuration);
      return;
    }
    final space = _paintSpace();
    if (space == null) {
      _painterFor(source).paint(canvas, offset, configuration);
      return;
    }
    final (origin, shift) = space;
    final bounds = origin & configuration.size!;
    final rect = _snapRect(bounds);
    if (!rect.isEmpty) {
      _painterFor(_snapBorder(bounds))
          .paint(canvas, offset + shift + (rect.topLeft - origin), configuration.copyWith(size: rect.size));
    }
  }

  @override
  void dispose() {
    _painter?.dispose();
    super.dispose();
  }
}
