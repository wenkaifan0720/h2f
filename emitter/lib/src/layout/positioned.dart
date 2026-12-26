part of '../emitter.dart';

/// Solved Flutter `Positioned` constraints for a single axis (horizontal or
/// vertical). Enforces Flutter's `Positioned` invariant (at most two of
/// `(start, end, extent)`) in one place before constructing the widget.
final class _PositionedAxis {
  const _PositionedAxis({this.start, this.end, this.extent});

  final X? start;
  final X? end;
  final X? extent;

  /// Enforces CSS Position 3 §3.5.3 / Flutter `Positioned` legality: never emit
  /// all three of `(start, end, extent)`. In RTL horizontal layout `start`
  /// (`left`) yields; otherwise `end` (`right` / `bottom`) yields.
  _PositionedAxis normalize({required bool dropStartOnTriple}) {
    if (start != null && end != null && extent != null) {
      return dropStartOnTriple
          ? _PositionedAxis(end: end, extent: extent)
          : _PositionedAxis(start: start, extent: extent);
    }
    return this;
  }
}

/// Positioned boxes: absolute and fixed boxes in their containing
/// block's Stack, their insets and static positions (CSS 2.1 9.6, 10.3.7).
extension _Positioned on Emitter {
  X _positioned(Node a, Node cb) {
    stats.positioned++;
    final positioned = _placeIn(a, cb);
    // CSS 2 §10.1. The initial containing block is the viewport. An
    // otherwise empty document may have a shorter root border box.
    if (cb == page.root &&
        cb.tag == 'html' &&
        !_isPositioned(cb) &&
        a['position'] == 'absolute' &&
        (a['top'] ?? 'auto') != 'auto' &&
        (a['bottom'] ?? 'auto') != 'auto') {
      return Call(
        'Positioned',
        named: {
          'top': nx(0),
          'left': nx(0),
          'width': const Lit('MediaQuery.sizeOf(context).width', k: false),
          'height': const Lit('MediaQuery.sizeOf(context).height', k: false),
          'child': Call(
            'Stack',
            named: {
              'clipBehavior': const Lit('Clip.none'),
              'children': ListX([positioned]),
            },
          ),
        },
      );
    }
    return positioned;
  }

  X _placeIn(Node a, Node cb) {
    final pad = _padding(cb);
    Len? inset(String s) {
      final l = parseLen(a[s]);
      if (l == null || l.keyword != null) return null;
      return l;
    }

    double mpx(String s) {
      final l = parseLen(a['margin-$s']);
      return l == null || l.keyword != null ? 0 : l.px;
    }

    final shares = {
      for (final s in ['left', 'right', 'top', 'bottom'])
        if (inset(s)?.share case final f?) s: f,
    };
    final vpX = <String, X>{};
    for (final s in const ['left', 'right', 'top', 'bottom']) {
      final il = inset(s);
      if (il == null) continue;
      final ml = parseLen(a['margin-$s']);
      final mValid = ml != null && ml.keyword == null;
      if (!il.viewport && !(mValid && ml.viewport)) continue;
      final insetExpr = il.dart != null ? Lit(il.dart!, k: false) : _lenX(Len(il.px, null, il.vw, il.vh));
      if (!mValid || (!ml.viewport && ml.px == 0)) {
        vpX[s] = insetExpr;
      } else if (il.dart == null && ml.dart == null) {
        vpX[s] = _lenX(Len(il.px + ml.px, null, il.vw + ml.vw, il.vh + ml.vh));
      } else {
        final marginExpr = ml.dart != null ? Lit(ml.dart!, k: false) : _lenX(Len(ml.px, null, ml.vw, ml.vh));
        vpX[s] = Lit('(${insetExpr.render(false)}) + (${marginExpr.render(false)})', k: false);
      }
    }
    // `_ratio` in [shares] asks for the containing block's size to be read
    // where the box is laid out (the width a ratio gives from the insets).
    var l = inset('left')?.px, r = inset('right')?.px, t = inset('top')?.px, b = inset('bottom')?.px;
    if (l != null) l += mpx('left');
    if (r != null) r += mpx('right');
    if (t != null) t += mpx('top');
    if (b != null) b += mpx('bottom');
    String edgeExpr(String s, double v, String extent) {
      final f = shares[s] ?? 0;
      if (vpX[s] case final vx?) {
        if (f == 0) return vx.render(false);
        return '${_sharePlus(f, 0, extent)} + (${vx.render(false)})';
      }
      return _sharePlus(f, v, extent);
    }

    // With coincident or conflicting definite bounds, an auto size has
    // one possible used value (CSS 2 §§10.4, 10.7). Solve the opposing
    // insets with that value, before Stack turns them into a tight size.
    Len? size(String axis, bool horizontal, bool opposing) {
      final preferred = _bb(a, axis, horizontal: horizontal);
      if (!opposing || (preferred != null && !preferred.isAuto)) return preferred;
      final lo = _bb(a, 'min-$axis', horizontal: horizontal);
      final hi = _bb(a, 'max-$axis', horizontal: horizontal);
      return lo != null && hi != null && lo.isPx && hi.isPx && lo.px >= hi.px ? lo : preferred;
    }

    // Resolve the inset-modified containing block at layout time. Passing
    // both edges to Positioned would make its tight constraint override the
    // child's min/max sizes (CSS Position §4, CSS 2 §§10.4 and 10.7).
    X? bounded(String axis, bool horizontal, double? before, double? after) {
      if (before == null || after == null || (a['aspect-ratio'] ?? 'auto') != 'auto') return null;
      final preferred = _bb(a, axis, horizontal: horizontal);
      if (preferred != null &&
          (!horizontal || preferred.keyword != null || (a['margin-left'] != 'auto' && a['margin-right'] != 'auto'))) {
        return null;
      }
      final lo = _bb(a, 'min-$axis', horizontal: horizontal);
      final hi = _bb(a, 'max-$axis', horizontal: horizontal);
      if ((lo == null || lo.isZero) && hi == null) return null;
      if ((lo != null && lo.keyword != null) || (hi != null && hi.keyword != null)) return null;
      // The equal/conflicting fixed bounds already take the fixed-size path.
      if (preferred == null && lo != null && hi != null && lo.isPx && hi.isPx && lo.px >= hi.px) return null;
      final extent = horizontal ? 'box.maxWidth' : 'box.maxHeight';
      String length(Len l) => l.isFixed ? _lenX(l).render(false) : _shareOf(l, extent);
      final start = edgeExpr(horizontal ? 'left' : 'top', before, extent);
      final end = edgeExpr(horizontal ? 'right' : 'bottom', after, extent);
      final space = preferred == null ? '($extent - ($start) - ($end))' : '(${length(preferred)})';
      final frame = _padding(a) + _border(a);
      var value = hi == null ? space : '$space.clamp(0.0, (${length(hi)}).clamp(0.0, double.infinity).toDouble())';
      if (lo != null) value = '($value).clamp((${length(lo)}).clamp(0.0, double.infinity).toDouble(), double.infinity)';
      return Lit('($value).clamp(${fmt(horizontal ? frame.h : frame.v)}, double.infinity).toDouble()', k: false);
    }

    final boundedWidth = bounded('width', true, l, r);
    final boundedHeight = bounded('height', false, t, b);
    if (boundedHeight != null) {
      b = null;
      shares.remove('bottom');
    }
    final w = size('width', true, l != null && r != null), h = size('height', false, t != null && b != null);
    // A share of the containing block across or down (CSS 2.1 10.2, 10.5),
    // including non-linear percentage math (`width: max(100%, 320px)`, css-values-4 §10).
    final wShare = w != null && w.keyword == null && w.share != null;
    final hShare = h != null && h.keyword == null && h.share != null;
    final wPercentExpr = w == null ? percentLengthExpression(a['width'], basis: 'box.maxWidth') : null;
    final hPercentExpr = h == null ? percentLengthExpression(a['height'], basis: 'box.maxHeight') : null;
    final hasDynamicW = wShare || wPercentExpr != null;
    final hasDynamicH = hShare || hPercentExpr != null;

    /// Solves a dynamic positioned border-box size directly into a structured
    /// [X] expression clamped against `min-*` and `max-*` (CSS 2.1 §§10.4,
    /// 10.7; CSS Position 3 §4), without string-parsing parentheses back out.
    ({X expr, bool usesBox, bool isConst, bool isBareFullShare})? solveDynamicSize(
      Len? dim,
      bool isShare,
      String? percentExpr,
      String axis,
      bool horizontal,
    ) {
      if (!isShare && percentExpr == null) return null;
      final frame = _padding(a) + _border(a);
      final frameSpan = horizontal ? frame.h : frame.v;
      final extent = horizontal ? 'box.maxWidth' : 'box.maxHeight';
      String? boundExpr(String prop) {
        final bl = _bb(a, prop, horizontal: horizontal);
        if (bl != null && bl.keyword == null) {
          return bl.isFixed ? _lenX(bl).render(false) : _shareOf(bl, extent);
        }
        final pe = percentLengthExpression(a[prop], basis: extent);
        if (pe == null) return null;
        return _borderBox(a) || frameSpan == 0 ? pe : '(($pe) + ${fmt(frameSpan)})';
      }

      final hi = boundExpr('max-$axis');
      final lo = boundExpr('min-$axis');
      final needsFrameAdd = !(_borderBox(a) || frameSpan == 0 || isShare);
      final hasClamp = hi != null || lo != null || frameSpan > 0;

      X value;
      bool usesBox;
      bool isConst;
      if (isShare) {
        final d = dim!;
        if (!d.viewport) {
          if (d.share == 0) {
            value = nx(d.px);
            usesBox = false;
            isConst = true;
          } else {
            value = _sharePlusX(d.share!, d.px, extent, exposeOne: hasClamp);
            usesBox = true;
            isConst = false;
          }
        } else {
          final raw = _shareOf(d, extent);
          value = Lit(raw, k: false);
          usesBox = raw.contains('box.');
          isConst = false;
        }
      } else {
        final raw = percentExpr!;
        value = Lit(raw, k: double.tryParse(raw) != null);
        usesBox = raw.contains('box.');
        isConst = double.tryParse(raw) != null;
      }

      if (needsFrameAdd) {
        value = Then(Call('', pos: [value], ctorConst: false), ' + ${fmt(frameSpan)}');
        isConst = false;
      }
      if (hi != null) {
        usesBox = usesBox || hi.contains('box.');
        value = Then(
          Call('', pos: [value], ctorConst: false),
          '.clamp(0.0, ($hi).clamp(0.0, double.infinity).toDouble())',
        );
        isConst = false;
      }
      if (lo != null) {
        usesBox = usesBox || lo.contains('box.');
        value = Then(
          Call('', pos: [value], ctorConst: false),
          '.clamp(($lo).clamp(0.0, double.infinity).toDouble(), double.infinity)',
        );
        isConst = false;
      }
      if (hasClamp) {
        value = Then(
          Call('', pos: [value], ctorConst: false),
          '.clamp(${fmt(frameSpan)}, double.infinity).toDouble()',
        );
        isConst = false;
      }
      final isBareFullShare =
          isShare && dim!.share == 1 && dim.px == 0 && !dim.viewport && !hasClamp && !needsFrameAdd;
      return (expr: value, usesBox: usesBox, isConst: isConst, isBareFullShare: isBareFullShare);
    }

    final dynW = solveDynamicSize(w, wShare, wPercentExpr, 'width', true);
    final dynH = solveDynamicSize(h, hShare, hPercentExpr, 'height', false);
    // `width: auto`, a share of the height and a stated ratio of the border
    // box: the width goes from the height (css-sizing-4 5.1), where the
    // insets do not give one. (A height in px the box works out itself.)
    X? ratioW;
    final stated = Emitter._aspectRatio(a['aspect-ratio']);
    if (w == null &&
        hShare &&
        h.vw == 0 &&
        h.vh == 0 &&
        stated != null &&
        (stated.$2 ?? 0) > 0 &&
        _borderBox(a) &&
        (inset('left') == null || inset('right') == null)) {
      ratioW = Lit('${fmt(stated.$2!)} * (${_shareOf(h, 'box.maxHeight')})', k: false);
    }
    // Both insets and the size stated, and a margin on that axis `auto`:
    // the auto margins take what is left, equally where both are (CSS 2.1
    // 10.3.7, 10.6.4). The box keeps both insets and is aligned between them.
    bool isAuto(String s) => parseLen(a['margin-$s'])?.isAuto ?? false;
    double? alignY;
    X? centeredLeft, centeredRight, centeredTop;
    final marginWidth =
        boundedWidth ??
        (w != null && w.isFixed ? _lenX(w) : dynW?.expr);
    final marginHeight =
        boundedHeight ??
        (h != null && h.isFixed ? _lenX(h) : dynH?.expr);
    if (l != null && r != null && marginWidth != null && (isAuto('left') || isAuto('right'))) {
      if (isAuto('left') && isAuto('right')) {
        // CSS 2 §10.3.7: split positive free space; when the item
        // overflows, its inline-start margin is zero.
        final left = edgeExpr('left', l, 'box.maxWidth');
        final right = edgeExpr('right', r, 'box.maxWidth');
        final half =
            '((box.maxWidth - ($left) - ($right) - (${marginWidth.render(false)})) / 2).clamp(0.0, double.infinity).toDouble()';
        if (_rtl(cb)) {
          centeredRight = Lit('($right) + $half', k: false);
          l = null;
          shares.remove('left');
        } else {
          centeredLeft = Lit('($left) + $half', k: false);
          r = null;
          shares.remove('right');
        }
      } else if (isAuto('left')) {
        // The one auto margin absorbs even negative space (CSS 2.1
        // §10.3.7). Anchor at the opposite inset so the box keeps its width.
        l = null;
        shares.remove('left');
      } else {
        r = null;
        shares.remove('right');
      }
    }
    if (boundedWidth != null && l != null && r != null) {
      if (_rtl(cb)) {
        l = null;
        shares.remove('left');
      } else {
        r = null;
        shares.remove('right');
      }
    }
    if ((t != null || shares.containsKey('top')) &&
        (b != null || shares.containsKey('bottom')) &&
        marginHeight != null &&
        (isAuto('top') || isAuto('bottom'))) {
      if (t != null && b != null && h != null && h.isPx && !shares.containsKey('top') && !shares.containsKey('bottom') && boundedHeight == null) {
        alignY = isAuto('top') && isAuto('bottom') ? 0 : (isAuto('top') ? 1 : -1);
      } else if (isAuto('top') && isAuto('bottom')) {
        // CSS Position 3 §4.2 / CSS 2 §10.6.4: split remaining vertical space
        // equally between top and bottom auto margins (clamped at 0 on overflow).
        final topE = edgeExpr('top', t ?? 0, 'box.maxHeight');
        final botE = edgeExpr('bottom', b ?? 0, 'box.maxHeight');
        final half =
            '((box.maxHeight - ($topE) - ($botE) - (${marginHeight.render(false)})) / 2).clamp(0.0, double.infinity).toDouble()';
        centeredTop = Lit('($topE) + $half', k: false);
        b = null;
        shares.remove('bottom');
      } else if (isAuto('top')) {
        t = null;
        shares.remove('top');
      } else {
        b = null;
        shares.remove('bottom');
      }
    }
    if ((l != null || shares.containsKey('left')) &&
        (r != null || shares.containsKey('right')) &&
        ((w != null && (w.isFixed || wShare)) || wPercentExpr != null)) {
      if (_rtl(cb)) {
        l = null;
        shares.remove('left');
      } else {
        r = null;
        shares.remove('right');
      }
    }
    // A stated ratio with both sizes auto (css-position-3 6.1, css-sizing-4
    // 5.1): with both insets across, the width is theirs and the height comes
    // through the ratio, `bottom` giving way; with both insets down and not
    // across, the height is theirs and the width comes through the ratio.
    final ratioOnly =
        w == null &&
        h == null &&
        stated != null &&
        !stated.$1 &&
        (stated.$2 ?? 0) > 0 &&
        (_borderBox(a) || (_padding(a) + _border(a)).isZero);
    final across = (l != null || shares.containsKey('left')) && (r != null || shares.containsKey('right'));
    final down = (t != null || shares.containsKey('top')) && (b != null || shares.containsKey('bottom'));
    if (ratioOnly && across && down) {
      b = null;
      shares.remove('bottom');
    } else if (ratioOnly && down && !across && ratioW == null) {
      String part(String s, double? v) => edgeExpr(s, v ?? 0, 'box.maxHeight');

      ratioW = Lit('${fmt(stated.$2!)} * (box.maxHeight - (${part('top', t)}) - (${part('bottom', b)}))', k: false);
      shares.putIfAbsent('_ratio', () => 0);
    }
    if (alignY == null &&
        (t != null || shares.containsKey('top')) &&
        (b != null || shares.containsKey('bottom')) &&
        ((h != null && (h.isFixed || hShare)) || hPercentExpr != null)) {
      b = null;
      shares.remove('bottom');
    }

    // `width: stretch` / `height: stretch` fill the containing block less
    // the insets and margins, an `auto` inset counting as 0 (css-sizing-4
    // 3.1, css-position-3 6.1).
    bool stretches(String p) => const {'stretch', '-webkit-fill-available'}.contains(a[p]);
    if (stretches('width')) {
      if (l == null && !shares.containsKey('left')) l = mpx('left');
      if (r == null && !shares.containsKey('right')) r = mpx('right');
    }
    if (stretches('height')) {
      if (t == null && !shares.containsKey('top')) t = mpx('top');
      if (b == null && !shares.containsKey('bottom')) b = mpx('bottom');
    }

    // The static position, for an axis with both insets `auto` (CSS 2.1
    // 10.3.7; css-flexbox-1 4.1 for the child of a flex box).
    double ax = -1, ay = -1;
    var centre = false;
    if (l == null && r == null) {
      final where = _staticAlong(a, cb, horizontal: true);
      if (where == 0) {
        centre = true;
        ax = 0;
        l = pad.l;
        r = pad.r;
      } else if (where > 0) {
        r = pad.r + mpx('right');
        ax = 1;
      } else {
        l = pad.l + _staticBlockInset(a, cb) + mpx('left');
      }
    } else if (l == null) {
      ax = 1;
    }
    if (t == null && b == null) {
      final where = _staticAlong(a, cb, horizontal: false);
      if (where == 0) {
        centre = true;
        ay = 0;
        t = pad.t;
        b = pad.b;
      } else if (where > 0) {
        b = pad.b + mpx('bottom');
        ay = 1;
      } else {
        t = pad.t + mpx('top');
      }
    } else if (t == null) {
      ay = 1;
    }
    // Static-position flex centering (`ax == 0` / `ay == 0`, CSS Flexbox §4.1):
    // when the child has a dynamic, bounded, or overflowing definite size on a
    // centered axis, Flutter's `Align` would clamp the child's extent to the
    // containing block. Solve symmetric centering directly on `Positioned`
    // instead (`start = (extent + offset - size) / 2`, `extent = size`), which
    // allows symmetric overflow on both sides and emits a legal 2-arg axis.
    X staticCenteredStart(String extent, double offset, X sizeExpr) {
      final renderedSize = sizeExpr.render(false);
      final offStr = offset == 0 ? '' : (offset > 0 ? ' + ${fmt(offset)}' : ' - ${fmt(-offset)}');
      return Lit('($extent$offStr - ($renderedSize)) / 2', k: false);
    }

    final mlLen = parseLen(a['margin-left']);
    final mrLen = parseLen(a['margin-right']);
    final mtLen = parseLen(a['margin-top']);
    final mbLen = parseLen(a['margin-bottom']);
    final mlPx = mpx('left'), mrPx = mpx('right'), mtPx = mpx('top'), mbPx = mpx('bottom');

    var staticCenterSolvedX = false;
    var staticCenterSolvedY = false;
    if (centre && ax == 0 && centeredLeft == null && centeredRight == null) {
      final canDirectFullX =
          !options.referenceOnly &&
          (dynW?.isBareFullShare ?? false) &&
          pad.l == 0 &&
          pad.r == 0 &&
          (mlLen == null || (mlLen.isPx && mlLen.px == 0)) &&
          (mrLen == null || (mrLen.isPx && mrLen.px == 0));
      if (canDirectFullX) {
        // `width: 100%` centered with zero padding/margins fills `[0, maxWidth]`
        // directly via `left: 0, right: 0` without `Align` or `LayoutBuilder`.
        staticCenterSolvedX = true;
      } else if (boundedWidth != null ||
          dynW != null ||
          ((w?.isFixed ?? false) && _overflowsAlong(a, cb, horizontal: true))) {
        final sizeX = boundedWidth ?? dynW?.expr ?? _lenX(w!);
        centeredLeft = staticCenteredStart('box.maxWidth', pad.l - pad.r + mlPx - mrPx, sizeX);
        r = null;
        shares.remove('right');
        staticCenterSolvedX = true;
      }
    }
    if (centre && ay == 0 && centeredTop == null) {
      final canDirectFullY =
          !options.referenceOnly &&
          (dynH?.isBareFullShare ?? false) &&
          pad.t == 0 &&
          pad.b == 0 &&
          (mtLen == null || (mtLen.isPx && mtLen.px == 0)) &&
          (mbLen == null || (mbLen.isPx && mbLen.px == 0));
      if (canDirectFullY) {
        staticCenterSolvedY = true;
      } else if (boundedHeight != null ||
          dynH != null ||
          ((h?.isFixed ?? false) && _overflowsAlong(a, cb, horizontal: false))) {
        final sizeY = boundedHeight ?? dynH?.expr ?? _lenX(h!);
        centeredTop = staticCenteredStart('box.maxHeight', pad.t - pad.b + mtPx - mbPx, sizeY);
        b = null;
        shares.remove('bottom');
        staticCenterSolvedY = true;
      }
    }

    final alignCenterX = centre && ax == 0 && !staticCenterSolvedX;
    final alignCenterY = centre && ay == 0 && !staticCenterSolvedY;
    final needsAlign = alignCenterX || alignCenterY;

    // `left: 0; right: auto; width: 100%` (including LTR static `l == 0`,
    // zero margins, no min/max/frame clamp) fills the containing block
    // horizontally via `Positioned(left: 0, right: 0)` without needing a
    // `LayoutBuilder` + inner `Stack` wrapper.
    final directFullWidth =
        !options.referenceOnly &&
        !_rtl(cb) &&
        !needsAlign &&
        centeredLeft == null &&
        centeredRight == null &&
        boundedWidth == null &&
        ratioW == null &&
        l == 0 &&
        !shares.containsKey('left') &&
        !vpX.containsKey('left') &&
        r == null &&
        !shares.containsKey('right') &&
        !vpX.containsKey('right') &&
        (dynW?.isBareFullShare ?? false) &&
        (mlLen == null || (mlLen.isPx && mlLen.px == 0)) &&
        (mrLen == null || (mrLen.isPx && mrLen.px == 0));
    if (directFullWidth) {
      r = 0;
    }
    final directFullCenterX = staticCenterSolvedX && centeredLeft == null;
    final directFullCenterY = staticCenterSolvedY && centeredTop == null;
    final effHasDynamicW = hasDynamicW && !directFullWidth && !directFullCenterX;
    final effDynW = (directFullWidth || directFullCenterX) ? null : dynW;
    final effHasDynamicH = hasDynamicH && !directFullCenterY;
    final effDynH = directFullCenterY ? null : dynH;
    final tightW =
        (l != null && r != null && !alignCenterX) ||
        centeredLeft != null ||
        centeredRight != null ||
        (w?.isFixed ?? false) ||
        effHasDynamicW ||
        ratioW != null;
    final tightH =
        (t != null && b != null && !alignCenterY) ||
        centeredTop != null ||
        (h?.isFixed ?? false) ||
        effHasDynamicH;
    X child = _box(a, Ctx(Parent.stack, tightW: tightW, tightH: tightH));
    if (alignY != null) {
      child = Call(
        'Align',
        named: {
          'alignment': Call('Alignment', pos: [nx(-1), nx(alignY)]),
          'child': child,
        },
      );
    }
    X? len(double? v) => v == null ? null : nx(v);

    if (needsAlign) {
      // The Align that centres one axis loosens both: the other keeps the
      // length the Positioned gives it, a share or both insets, which the
      // box states no length for.
      final boxW = !alignCenterX && tightW && !(w?.isFixed ?? false) ? const Lit('double.infinity') : null;
      final boxH = !alignCenterY && tightH && !(h?.isFixed ?? false) ? const Lit('double.infinity') : null;
      if (boxW != null || boxH != null) {
        child = Call(
          'SizedBox',
          named: {
            if (boxW != null) 'width': boxW,
            if (boxH != null) 'height': boxH,
            'child': child,
          },
        );
      }
      child = Call(
        'Align',
        named: {
          'alignment': Call('Alignment', pos: [nx(ax), nx(ay)]),
          'child': child,
        },
      );
    }
    if (centeredLeft != null ||
        centeredRight != null ||
        centeredTop != null ||
        boundedWidth != null ||
        boundedHeight != null ||
        shares.isNotEmpty ||
        effHasDynamicW ||
        effHasDynamicH) {
      // A share of the containing block's padding box, which a Stack cannot
      // state: the box's size is read where it is laid out. If every share is 0
      // (e.g. `bottom: 0%`) and no dynamic/bounded/centered box-dependent term
      // is present, emit `Positioned` directly without a `LayoutBuilder`.
      var usesBox =
          centeredLeft != null ||
          centeredRight != null ||
          centeredTop != null ||
          boundedWidth != null ||
          boundedHeight != null ||
          (effDynW?.usesBox ?? false) ||
          (effDynH?.usesBox ?? false) ||
          ratioW != null;
      X side(String s, double? v) {
        final f = shares[s];
        final vx = v != null ? vpX[s] : null;
        if (f == null || f == 0) {
          if (vx != null) return vx;
          return len(v ?? (f == 0 ? 0 : null)) ?? const Lit('null');
        }
        usesBox = true;
        final extent = s == 'left' || s == 'right' ? 'box.maxWidth' : 'box.maxHeight';
        if (vx != null) {
          return Lit('${_sharePlus(f, 0, extent)} + (${vx.render(false)})', k: false);
        }
        return _sharePlusX(f, v ?? 0, extent);
      }

      final leftArg = (l != null || shares.containsKey('left')) ? (centeredLeft ?? side('left', l)) : null;
      final topArg = (t != null || shares.containsKey('top')) ? (centeredTop ?? side('top', t)) : null;
      final rightArg = (r != null || shares.containsKey('right')) ? (centeredRight ?? side('right', r)) : null;
      final bottomArg = (b != null || shares.containsKey('bottom')) ? side('bottom', b) : null;
      X? widthArg;
      if (centeredLeft != null || centeredRight != null) {
        widthArg = marginWidth;
      } else if (!alignCenterX) {
        if (boundedWidth != null) {
          widthArg = boundedWidth;
        } else if (effDynW != null) {
          widthArg = effDynW.expr;
        } else if (ratioW != null && !(leftArg != null && rightArg != null)) {
          widthArg = ratioW;
        }
      }
      X? heightArg;
      if (centeredTop != null) {
        heightArg = marginHeight;
      } else if (!alignCenterY) {
        if (boundedHeight != null) {
          heightArg = boundedHeight;
        } else if (effDynH != null) {
          heightArg = effDynH.expr;
        }
      }
      final xAxis = _PositionedAxis(start: leftArg, end: rightArg, extent: widthArg).normalize(
        dropStartOnTriple: _rtl(cb),
      );
      final yAxis = _PositionedAxis(start: topArg, end: bottomArg, extent: heightArg).normalize(
        dropStartOnTriple: false,
      );

      final placed = Call(
        'Positioned',
        named: {
          if (xAxis.start != null) 'left': xAxis.start,
          if (yAxis.start != null) 'top': yAxis.start,
          if (xAxis.end != null) 'right': xAxis.end,
          if (yAxis.end != null) 'bottom': yAxis.end,
          if (xAxis.extent != null) 'width': xAxis.extent,
          if (yAxis.extent != null) 'height': yAxis.extent,
          'child': child,
        },
      );
      if (!usesBox) return placed;
      final stack = Call(
        'Stack',
        named: {
          'clipBehavior': const Lit('Clip.none'),
          'children': ListX([placed]),
        },
      );
      return Call(
        'Positioned.fill',
        named: {
          'child': Call('LayoutBuilder', named: {'builder': Fn('context, box', stack)}),
        },
      );
    }
    X? edge(String s, double? v) => v == null ? null : (vpX[s] ?? len(v));
    final xAxis = _PositionedAxis(start: edge('left', l), end: edge('right', r)).normalize(
      dropStartOnTriple: _rtl(cb),
    );
    final yAxis = _PositionedAxis(start: edge('top', t), end: edge('bottom', b)).normalize(
      dropStartOnTriple: false,
    );
    return Call(
      'Positioned',
      named: {
        if (xAxis.start != null) 'left': xAxis.start,
        if (yAxis.start != null) 'top': yAxis.start,
        if (xAxis.end != null) 'right': xAxis.end,
        if (yAxis.end != null) 'bottom': yAxis.end,
        'child': child,
      },
    );
  }

  /// The inline-start of the static-position rectangle within intervening
  /// normal-flow blocks (CSS Position 3 §3.5.2). A common example is the
  /// initial containing block positioning a child of a body with margins.
  double _staticBlockInset(Node child, Node cb) {
    if (child['position'] != 'absolute' || _rtl(child) || _isFlexBox(child.parent ?? cb)) return 0;
    var offset = 0.0;
    for (var p = child.parent; p != cb; p = p.parent) {
      if (p == null ||
          p.parent == null ||
          _rtl(p) ||
          !_blockInFlow(p) ||
          _display(p) != 'block' ||
          _display(p.parent!) != 'block' ||
          _floatsIn(p.parent!)) {
        return 0;
      }
      final margin = parseLen(p['margin-left']), padding = parseLen(p['padding-left']);
      if ((margin != null && !margin.isPx) || (padding != null && !padding.isPx)) return 0;
      offset += (margin?.px ?? 0) + (padding?.px ?? 0) + _border(p).l;
    }
    return offset;
  }

  /// Absolutely positioned boxes their parent's own layout placed (a grid's
  /// out-of-flow item, a box at its static position in a block flow), which
  /// the Stack of their containing block leaves out. An extension holds no
  /// fields, so the mark hangs off the box.
  static final _inParentLayout = Expando<bool>('inParentLayout');

  bool _placedByParent(Node a) => _inParentLayout[a] ?? false;

  /// `f * of + px` for a share of [of] plus a length.
  String _shareOf(Len l, String of) => _sharePlus(l.share!, l.px, of);

  /// `f * of + px`: a whole [of] bare, none of it the length alone.
  String _sharePlus(double f, double px, String of) {
    if (f == 0) return fmt(px);
    final head = f == 1 ? of : '${fmt(f)} * $of';
    final tail = px == 0 ? '' : (px < 0 ? ' - ${fmt(-px)}' : ' + ${fmt(px)}');
    return '$head$tail';
  }

  /// Structured [X] form of [_sharePlus] exposing non-trivial scale factors
  /// (`0.92 * box.maxWidth`) as a parameterizable `double` leaf (`Then(Lit(f), ' * ...')`).
  X _sharePlusX(double f, double px, String of, {bool exposeOne = false}) {
    if (f == 0) return nx(px);
    final tail = px == 0 ? '' : (px < 0 ? ' - ${fmt(-px)}' : ' + ${fmt(px)}');
    if (f == 1 && !exposeOne) return Lit('$of$tail', k: false);
    return Then(nx(f), ' * $of$tail');
  }

  /// Where a box with both insets on an axis `auto` sits along it: -1 at
  /// the start of its containing block's content box, 0 centred, 1 at the
  /// end. Only its own flex parent moves it here; anything else is the
  /// start, and a box whose parent is not its containing block is a gap.
  int _staticAlong(Node a, Node cb, {required bool horizontal}) {
    if (a.parent != cb) {
      stats.gap('static position of a hoisted box');
      return -1;
    }
    if (!_isFlexBox(cb)) return horizontal && _rtl(cb) ? 1 : -1;
    // As the flex container's sole item (css-flexbox-1 4.1): its
    // `justify-content` along the main axis, which `flex-direction` and
    // `direction` orient; its `align-self` across, which `flex-wrap:
    // wrap-reverse` flips. A distribution falls back as for one item
    // (css-align-3 4.3): space-between to the start, around and evenly to the
    // centre. `safe` keeps the position along the main axis, as `unsafe`
    // does; across, an item that overflows goes to the start instead
    // (css-align-3 4.4), as Chrome places it.
    final dir = cb['flex-direction'] ?? 'row';
    final row = dir.startsWith('row');
    final mainAxis = row == horizontal;
    final cbRtl = _rtl(cb), selfRtl = _rtl(a);
    // The physical side a writing-mode start is on along this axis.
    final wmStart = horizontal && cbRtl ? 1 : -1;
    final flip = mainAxis ? dir.endsWith('-reverse') : cb['flex-wrap'] == 'wrap-reverse';
    final flexStart = flip ? -wmStart : wmStart;
    var v = mainAxis
        ? cb['justify-content'] ?? 'normal'
        : (a['align-self'] != null && a['align-self'] != 'auto' ? a['align-self']! : cb['align-items'] ?? 'normal');
    final safe = v.startsWith('safe ');
    v = v.replaceFirst(RegExp(r'^(safe|unsafe)\s+'), '');
    final at = switch (v) {
      'center' || 'space-around' || 'space-evenly' => 0,
      'flex-end' => -flexStart,
      'end' => -wmStart,
      'start' => wmStart,
      'self-end' => horizontal && selfRtl ? -1 : 1,
      // An out-of-flow box has no baseline-sharing group. CSS Align §5.4.
      'baseline' || 'first baseline' || 'self-start' => horizontal && selfRtl ? 1 : -1,
      'last baseline' => horizontal && selfRtl ? -1 : 1,
      'right' when horizontal => 1,
      'left' when horizontal => -1,
      _ => flexStart,
    };
    return safe && !mainAxis && at != wmStart && _overflowsAlong(a, cb, horizontal: horizontal) ? wmStart : at;
  }

  /// Whether [a]'s margin box is larger than [cb]'s content box along an
  /// axis, where the page states both lengths; false where it does not.
  bool _overflowsAlong(Node a, Node cb, {required bool horizontal}) {
    final p = horizontal ? 'width' : 'height';
    final own = _bb(a, p, horizontal: horizontal), room = _bb(cb, p, horizontal: horizontal);
    if (own == null || !own.isPx || room == null || !room.isPx) return false;
    final frame = _padding(cb) + _border(cb);
    double m(String s) {
      final l = parseLen(a['margin-$s']);
      return l == null || !l.isPx ? 0 : l.px;
    }

    final outer = own.px + (horizontal ? m('left') + m('right') : m('top') + m('bottom'));
    return outer > room.px - (horizontal ? frame.l + frame.r : frame.t + frame.b);
  }

  X? _offsetX(Node n, String a, String b) {
    // A share is of the containing block's content box: its width for
    // `left`/`right`, its height for `top`/`bottom`; of a height that is not
    // stated it is `auto` (CSS 2.1 9.3.2, 10.5), and the other side decides.
    // CSS 2.1 §9.4.3: when both `left` and `right` are non-auto, `left` wins
    // in LTR and `right` wins in RTL; vertically, `top` always wins.
    final horizontal = a == 'left';
    final cb = n.parent == null ? null : _cbContentPx(n.parent!, horizontal: horizontal);
    ({X expr, bool zero})? used(Len? l, {required bool negate}) {
      if (l == null || l.keyword != null) return null;
      if (l.share != null && cb == null) return null;
      final sharePx = l.share == null ? 0.0 : l.share! * cb!;
      if (!l.viewport) {
        final v = negate ? -(l.px + sharePx) : (l.px + sharePx);
        return (expr: nx(v), zero: v == 0);
      }
      if (l.dart case final d?) {
        final raw = sharePx == 0 ? d : '($d) + ${fmt(sharePx)}';
        return (expr: Lit(negate ? '-($raw)' : raw, k: false), zero: false);
      }
      final basePx = l.px + sharePx;
      final signed = negate ? Len(-basePx, null, -l.vw, -l.vh) : Len(basePx, null, l.vw, l.vh);
      return (expr: _lenX(signed), zero: false);
    }

    final rtlHoriz = horizontal && _rtl(n.parent ?? n);
    final first = rtlHoriz ? used(parseLen(n[b]), negate: true) : used(parseLen(n[a]), negate: false);
    if (first != null) return first.zero ? null : first.expr;
    final second = rtlHoriz ? used(parseLen(n[a]), negate: false) : used(parseLen(n[b]), negate: true);
    if (second != null) return second.zero ? null : second.expr;
    return null;
  }

  /// The width or height of [p]'s content box where [p] states it in px, so a
  /// share of it is known before layout; the page's root box is the viewport.
  double? _cbContentPx(Node p, {required bool horizontal}) {
    if (p == page.root) return horizontal ? page.width : page.height;
    final l = _bb(p, horizontal ? 'width' : 'height', horizontal: horizontal);
    if (l == null || !l.isPx) return null;
    final f = _padding(p) + _border(p);
    return math.max(0, l.px - (horizontal ? f.h : f.v));
  }

  int _z(Node n) => _cssInt(n['z-index']);

  int _orderOf(Node n) => _orderPatch?[n] ?? _order[n]!;

  /// Whether [a], placed in [n] at `z-index` auto or 0, paints under the
  /// box's flow. CSS paints positioned boxes of one level in tree order
  /// (CSS 2.1 Appendix E, step 8), so a backdrop written before a flow of
  /// relatively positioned boxes is under them. A Stack paints the flow as
  /// one child, so this holds only where every box of the flow that paints is
  /// positioned and comes after [a], or is raised over it (`z-index` 1 up).
  /// Where only bare text of the flow is not, [a] is still under the boxes
  /// raised after it: a map with the search bar of the page over it.
  bool _underFlow(Node n, Node a) {
    if (_z(a) != 0) return false;
    // A hidden child or a hook lowered to an empty box contributes no
    // paint phase. A visible tab-bar slot can paint app-provided content.
    final flow = n.elementKids.where(
      (k) =>
          !_isAbs(k) &&
          k['display'] != 'none' &&
          !(tagHooks.contains(k.tag) && k.tag != 'tab-bar') &&
          (options.referenceOnly || !_paintsNothing(k)),
    );
    if (flow.isEmpty) return false;
    final at = _orderOf(a);
    bool placed(Node k) => const {'relative', 'sticky'}.contains(k['position']);
    if (flow.every((k) => placed(k) && _orderOf(k) > at)) return true;
    if (options.referenceOnly) return false;
    // A flex or grid item has a level without being positioned
    // (css-flexbox-1 5.4, css-grid-1 9.5).
    final items = _isFlexBox(n) || _display(n).contains('grid');
    bool raised(Node k) => (placed(k) || items) && _z(k) > 0;
    if (!flow.any(raised)) return false;
    return flow.every(
      (k) =>
          raised(k) ||
          (placed(k) && _orderOf(k) > at) ||
          (!_paintsAsBox(k) && flow.any((r) => raised(r) && _orderOf(r) > at)),
    );
  }

  /// Whether [k] is a spacer: an empty box that draws nothing of its own, in
  /// any state.
  bool _paintsNothing(Node k) =>
      k.kids.every((c) => c is Run && c.text.trim().isEmpty) &&
      (_absAt[k] ?? const []).isEmpty &&
      !k.hasSlot &&
      !k.hasRepeat &&
      !_paintsAsBox(k);

  /// Whether [n], or a box in its flow, draws more than text: a background, a
  /// border, a shadow or a picture.
  bool _paintsAsBox(Node n) =>
      _paintsBox(n) ||
      _Flex._pictureTags.contains(n.tag) ||
      _Flex._formTags.contains(n.tag) ||
      _Flex._embedTags.contains(n.tag) ||
      n.tag == 'icon' ||
      n.hostSlot != null ||
      n.slotExpr != null ||
      (n['box-shadow'] ?? 'none') != 'none' ||
      (n['backdrop-filter'] ?? 'none') != 'none' ||
      (n['outline-style'] ?? 'none') != 'none' ||
      const [
        'border-top-width',
        'border-width',
        'background-image',
        'box-shadow',
        'outline-style',
      ].any((p) => _changes(n, p)) ||
      n.elementKids.any((k) => k['display'] != 'none' && _paintsAsBox(k));

  /// Whether nothing of the document stands beside [n] and its ancestors that
  /// a `z-index` 0 box in [n] would not paint under too: every other box of
  /// the flows on the way up is positioned and comes after.
  bool _firstInDocument(Node n) {
    for (var q = n; q.parent != null; q = q.parent!) {
      final beside = q.parent!.elementKids.where(
        (k) => !identical(k, q) && !_isAbs(k) && k['display'] != 'none' && !tagHooks.contains(k.tag),
      );
      if (!beside.every((k) => const {'relative', 'sticky'}.contains(k['position']) && _orderOf(k) > _orderOf(q))) {
        return false;
      }
    }
    return true;
  }

  /// The box in whose flow's back fixed [a] paints, though it is placed in the
  /// window: CSS paints a `z-index` 0 backdrop after the backgrounds of the
  /// boxes it is in and before the positioned boxes that follow it, and one
  /// under 0 at the back of its stacking context (CSS 2.1 Appendix E). Null
  /// where it paints over the document's flow.
  Node? _flowOver(Node a) {
    final z = _z(a);
    if (z > 0) return null;
    if (z == 0) {
      final p = a.parent!;
      return _underFlow(p, a) && _firstInDocument(p) ? p : null;
    }
    for (var p = a.parent!; p.parent != null; p = p.parent!) {
      if (_stacks(p) ||
          const {'fixed', 'sticky'}.contains(p['position']) ||
          _isPositioned(p) && (p['z-index'] ?? 'auto') != 'auto') {
        return p;
      }
    }
    return page.root;
  }

  /// Whether [n] draws a background or a border of its own.
  bool _paintsBox(Node n) =>
      (_paintColorArgb(n, n['background-color']) ?? 0) >>> 24 != 0 ||
      _changes(n, 'background-color') ||
      _hasLayers(n) ||
      !_border(n).isZero;

  /// Places a `position: fixed` box inside `FixedLayer` (or lifted root `Stack`).
  /// For a modal `<dialog>` with a visible `::backdrop`, wraps the full-viewport
  /// opaque scrim (`background-color`, `backdrop-filter`, `closedby="any"` tap
  /// close) beneath the centered/positioned dialog in a single top-layer `Stack`.
  X _positionedFixed(Node a, Node cb) {
    if (a.tag == 'dialog' && a.backdrop != null && a.backdrop!['display'] != 'none') {
      final bd = a.backdrop!;
      final bdFilter = _filterParts(bd['backdrop-filter']);
      final bdDecos = _decorations(bd, Edges.zero, shadows: false);
      X? bdWidget = _decorated(bd, bdDecos, null);
      if (bdFilter != null) {
        // `::backdrop` paints in the viewport top-layer Stack, not clipped by
        // `<dialog>`'s own `overflow: auto`, so pass `page.root` so
        // `_paintBackdrop` emits standard Flutter `BackdropFilter`.
        bdWidget = Call('ClipRect', named: {'child': _paintBackdrop(page.root, bdFilter, bdWidget)});
      }
      final bdOpacity = _opacity(bd['opacity']);
      if (bdOpacity != null && bdOpacity < 1) {
        bdWidget = Call('Opacity', named: {'opacity': nx(bdOpacity), 'child': bdWidget ?? Call('SizedBox.expand')});
      }
      bdWidget ??= Call('SizedBox.expand');
      final closedbyAny = (a.attrs['closedby'] ?? '').trim().toLowerCase() == 'any';
      final X scrim;
      if (closedbyAny && options.states && a.id != null) {
        _usesStates = true;
        scrim = Call(
          'StateToggle',
          named: {'toggle': Lit(str(_sk('${a.id}:modal'))), 'action': const Lit("'close'"), 'child': bdWidget},
        );
      } else {
        scrim = Call(
          'GestureDetector',
          named: {'behavior': const Lit('HitTestBehavior.opaque'), 'child': bdWidget},
          ctorConst: false,
        );
      }
      return Call(
        'Positioned.fill',
        named: {
          'child': Call(
            'Stack',
            named: {
              'clipBehavior': const Lit('Clip.none'),
              'children': ListX([
                Call('Positioned.fill', named: {'child': scrim}),
                _positionedDialog(a, cb),
              ]),
            },
          ),
        },
      );
    }
    return _positioned(a, cb);
  }

  /// Positions a modal `<dialog>` inside its viewport `Stack`.
  /// Handles CSS UA modal centering (`inset: 0; margin: auto; width/height: fit-content;
  /// max-width/height: calc(100% - 6px - 2em)`) without stretching shrink-to-fit axes
  /// to fill the viewport.
  X _positionedDialog(Node a, Node cb) {
    bool isSet(String s) => a[s] != null && a[s] != 'auto';
    bool isAutoMargin(String s) => parseLen(a['margin-$s'])?.isAuto ?? false;
    final autoCenterX = isSet('left') && isSet('right') && isAutoMargin('left') && isAutoMargin('right');
    final autoCenterY = isSet('top') && isSet('bottom') && isAutoMargin('top') && isAutoMargin('bottom');
    final w = _bb(a, 'width', horizontal: true);
    final h = _bb(a, 'height', horizontal: false);
    final shrinkW = w == null || w.isAuto || w.keyword != null;
    final shrinkH = h == null || h.isAuto || h.keyword != null;
    if (!((autoCenterX && shrinkW) || (autoCenterY && shrinkH))) {
      return _positioned(a, cb);
    }
    Len? insetLen(String s) {
      final l = parseLen(a[s]);
      return (l == null || l.keyword != null) ? null : l;
    }

    final lLen = insetLen('left');
    final rLen = insetLen('right');
    final tLen = insetLen('top');
    final bLen = insetLen('bottom');
    final maxW = _bb(a, 'max-width', horizontal: true);
    final maxH = _bb(a, 'max-height', horizontal: false);
    final minW = _bb(a, 'min-width', horizontal: true);
    final minH = _bb(a, 'min-height', horizontal: false);
    final wShare = w != null && w.keyword == null && w.share != null;
    final hShare = h != null && h.keyword == null && h.share != null;
    final needsBox =
        (maxW != null && maxW.share != null) ||
        (maxH != null && maxH.share != null) ||
        (minW != null && minW.share != null) ||
        (minH != null && minH.share != null) ||
        wShare ||
        hShare;

    X dialogBox = _box(a, Ctx(Parent.stack, tightW: w?.isPx ?? false, tightH: h?.isPx ?? false));
    final ax = autoCenterX ? 0.0 : (lLen == null && rLen != null ? 1.0 : -1.0);
    final ay = autoCenterY ? 0.0 : (tLen == null && bLen != null ? 1.0 : -1.0);

    X wrapAligned(X inner) {
      if (ax == 0.0 && ay == 0.0) {
        return Call('Center', named: {'child': inner});
      }
      return Call(
        'Align',
        named: {
          'alignment': Call('Alignment', pos: [nx(ax), nx(ay)]),
          'child': inner,
        },
      );
    }

    X content;
    if (needsBox) {
      String dimExpr(Len l, String extent) =>
          l.isFixed ? _nonNegLenX(l).render(false) : '(${_shareOf(l, extent)}).clamp(0.0, double.infinity).toDouble()';
      final cons = <String, X?>{};
      // A least size over the most wins (CSS 2.1 10.4), and `BoxConstraints`
      // of a most under the least throws.
      X most(Len max, Len? min, String extent) {
        final raw = dimExpr(max, extent);
        bool plain(Len l) => l.px == 0 && !l.viewport;
        final under =
            options.referenceOnly ||
            min == null ||
            min.keyword != null ||
            min.isZero ||
            (min.share != null && plain(min) && plain(max) && min.share! <= max.share!);
        return Lit(under ? raw : 'math.max<double>(${dimExpr(min, extent)}, $raw)', k: false);
      }

      if (minW != null && minW.share != null) cons['minWidth'] = Lit(dimExpr(minW, 'box.maxWidth'), k: false);
      if (maxW != null && maxW.share != null) cons['maxWidth'] = most(maxW, minW, 'box.maxWidth');
      if (minH != null && minH.share != null) cons['minHeight'] = Lit(dimExpr(minH, 'box.maxHeight'), k: false);
      if (maxH != null && maxH.share != null) cons['maxHeight'] = most(maxH, minH, 'box.maxHeight');
      if (wShare) {
        dialogBox = Call('SizedBox', named: {'width': Lit(dimExpr(w, 'box.maxWidth'), k: false), 'child': dialogBox});
      }
      if (hShare) {
        dialogBox = Call('SizedBox', named: {'height': Lit(dimExpr(h, 'box.maxHeight'), k: false), 'child': dialogBox});
      }
      if (cons.isNotEmpty) {
        dialogBox = Call(
          'ConstrainedBox',
          named: {
            'constraints': Call('BoxConstraints', named: cons),
            'child': dialogBox,
          },
        );
      }
      content = Call('LayoutBuilder', named: {'builder': Fn('context, box', wrapAligned(dialogBox))});
    } else {
      content = wrapAligned(dialogBox);
    }

    final allZero =
        (lLen == null || (lLen.isPx && lLen.px == 0)) &&
        (rLen == null || (rLen.isPx && rLen.px == 0)) &&
        (tLen == null || (tLen.isPx && tLen.px == 0)) &&
        (bLen == null || (bLen.isPx && bLen.px == 0));
    if (allZero) {
      return Call('Positioned.fill', named: {'child': content});
    }
    return Call(
      'Positioned',
      named: {
        'left': lLen != null && lLen.isFixed ? _lenX(lLen) : nx(0),
        'top': tLen != null && tLen.isFixed ? _lenX(tLen) : nx(0),
        'right': rLen != null && rLen.isFixed ? _lenX(rLen) : nx(0),
        'bottom': bLen != null && bLen.isFixed ? _lenX(bLen) : nx(0),
        'child': content,
      },
    );
  }

  /// The box that fixed [a] is built in: the root, whose layer lies over the
  /// document or under it, or the box [a] paints over the background of and
  /// under the flow of ([_flowOver]) where a background lies between them. The
  /// body's is the canvas's where the root has none, and is under every box.
  Node _fixedHost(Node a) {
    final root = page.root;
    final over = options.referenceOnly ? null : _flowOver(a);
    if (over == null) return root;
    final canvas = _canvasSource();
    final host = identical(over, root) ? canvas ?? root : over;
    if (tagHooks.contains(host.tag) || !const {'block', 'flow-root', 'flex', 'grid'}.contains(_display(host))) {
      return root;
    }
    for (Node? p = host; p != null; p = p.parent) {
      if (_paintsBox(p)) return host;
    }
    return root;
  }

  /// Whether fixed [a], built beside the document's flow, paints under it.
  bool _paintsUnderRoot(Node a) => !options.referenceOnly && _flowOver(a) != null;
}

/// Evaluates a CSS `<integer>` property value (`z-index`, `order`), folding
/// static `calc(...)`/`min(...)`/`max(...)`/`clamp(...)` expressions such as
/// Tailwind v4's `z-index: calc(-10)`.
int _cssInt(String? raw) {
  if (raw == null || raw.isEmpty) return 0;
  final trimmed = raw.trim();
  final direct = int.tryParse(trimmed);
  if (direct != null) return direct;
  final low = trimmed.toLowerCase();
  if (low.startsWith('calc(') || low.startsWith('min(') || low.startsWith('max(') || low.startsWith('clamp(')) {
    final v = _evalCssExpr(low, angle: false);
    if (v != null && v.isFinite) return v.round();
  }
  return 0;
}
