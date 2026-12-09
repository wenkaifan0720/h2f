/// A box painted in its line's positioned layer, out of the boxes round it.
library;

import 'package:flutter/foundation.dart' show internal;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Paints [child] after the items of the nearest FlexLine that takes lifted
/// boxes (`FlexLine.liftScope`) rather than inside the boxes round it,
/// which keep their own paint.
///
/// A stacking context of `z-index: auto` (an opacity under 1, a filter, a
/// transform) paints in its stacking context's z-index 0 layer (CSS 2.1
/// Appendix E, step 8), after every static box of it: a photo with
/// `filter: brightness(0.9)`, in a static item whose background is a
/// circle, paints over the next item's black circle pulled back over it by
/// `margin-left: -26px`. The item's own background paints in its turn,
/// under the black circle. Layout and hit testing are where [child] is.
///
/// It paints where it is where nothing takes it: no such line over it, a
/// repaint boundary between it and the line, or a transform other than a
/// translation between them.
class Lifted extends SingleChildRenderObjectWidget {
  const Lifted({super.key, this.z = 1, super.child});

  /// The paint level among the scope's lifted boxes: lowest first, ties in
  /// the order they paint in.
  final int z;

  @override
  RenderLifted createRenderObject(BuildContext context) => RenderLifted(z: z);

  @override
  void updateRenderObject(BuildContext context, RenderLifted renderObject) => renderObject.z = z;
}

class RenderLifted extends RenderProxyBox {
  RenderLifted({required int z}) : _z = z;

  int _z;
  int get z => _z;
  set z(int value) {
    if (_z == value) return;
    _z = value;
    markNeedsPaint();
  }

  bool _lifting = false;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_lifting) {
      final scope = _scope();
      if (scope != null && scope._take(this)) return;
    }
    super.paint(context, offset);
  }

  /// The scope over this box, through no repaint boundary.
  LiftScope? _scope() {
    for (var p = parent; p != null; p = p.parent) {
      if (p is LiftScope && p._open) return p;
      if (p.isRepaintBoundary) return null;
    }
    return null;
  }
}

/// A box that paints the [Lifted] boxes in it after its own children, where
/// [takesLifts].
@internal
mixin LiftScope on RenderBox {
  final _lifted = <RenderLifted>[];
  bool _open = false;

  /// Whether the lifted boxes in it are painted after its children.
  bool get takesLifts;

  bool _take(RenderLifted box) {
    final at = MatrixUtils.getAsTranslation(box.getTransformTo(this));
    if (at == null) return false;
    _lifted.add(box);
    return true;
  }

  /// Paints this box's children with [paintChildren], then the lifted boxes
  /// they hold, by [Lifted.z].
  void paintLifting(PaintingContext context, Offset offset, void Function() paintChildren) {
    if (!takesLifts) return paintChildren();
    _lifted.clear();
    _open = true;
    try {
      paintChildren();
    } finally {
      _open = false;
    }
    if (_lifted.isEmpty) return;
    final order = [for (final (i, b) in _lifted.indexed) (b.z, i, b)]
      ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    for (final (_, _, box) in order) {
      final at = MatrixUtils.getAsTranslation(box.getTransformTo(this))!;
      box._lifting = true;
      try {
        box.paint(context, offset + at);
      } finally {
        box._lifting = false;
      }
    }
    _lifted.clear();
  }
}
