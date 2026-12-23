part of '../emitter.dart';

/// AST peephole simplifications, container fusion, and pure boolean/Sel helpers.
extension _Peephole on Emitter {
  /// One widget per element whatever the band or state: an element that
  /// two widgets draw side by side (not one inside the other, as an
  /// element's body is) is a subtree a fork copies. Counted in [stats].
  void _countCopies() {
    final copies = <String, Set<Ref>>{};
    final seen = Set<Ref>.identity();
    void walk(X x, Set<String> inside) {
      switch (x) {
        case Ref r:
          if (r.id.isNotEmpty && !inside.contains(r.id)) (copies[r.id] ??= Set.identity()).add(r);
          if (seen.add(r)) walk(r.body, r.id.isEmpty ? inside : {...inside, r.id});
        case Call c:
          for (final p in c.pos) {
            walk(p, inside);
          }
          for (final v in c.named.values) {
            walk(v, inside);
          }
        case MapX m:
          for (final i in m.items) {
            walk(i, inside);
          }
        case ListX l:
          for (final i in l.items) {
            walk(i, inside);
          }
        case Named nm:
          walk(nm.inner, inside);
        case Fn f:
          walk(f.body, inside);
        case Then t:
          walk(t.target, inside);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v, inside);
          }
        case Cond c:
          walk(c.item, inside);
        case ForX f:
          if (f.data != null) walk(f.data!, inside);
          walk(f.body, inside);
        default:
      }
    }

    walk(_tree!, const {});
    for (final MapEntry(:key, :value) in copies.entries) {
      if (value.length > 1) {
        stats.gap('an element that is more than one widget');
        copiedIds.add(key);
      }
    }
  }

  static double? _staticNum(X? x) => switch (x) {
    Tok t => _staticNum(t.value),
    Lit l => double.tryParse(l.code.trim()),
    _ => null,
  };

  /// [box], a `DecoratedBox` whose [decoration] (and [child]) are written for
  /// the state it is in, as the widget that animates it over [duration].
  ///
  /// `AnimatedContainer` pads its child by the decoration's border, which a
  /// `DecoratedBox` does not, and the box's own padding holds that border
  /// already. So a bordered box is an `AnimatedContainer` only where the
  /// border can be taken out of the padding under it, and else tweens its
  /// decoration around a child laid out as it was. Null where [box] is placed
  /// in a way neither can state.
  Call? _animatedDecoratedBox(
    Call box, {
    required X decoration,
    required X? child,
    required X duration,
    required X curve,
  }) {
    final pos = box.named['position'];
    final foreground = pos is Lit && (pos.code == 'DecorationPosition.foreground' || pos.code == '.foreground');
    if (pos != null && !foreground) return null;
    final key = box.named['key'];
    Call container({X? padding, required X? child}) => Call(
      'AnimatedContainer',
      named: {
        'key': key,
        'duration': duration,
        'curve': curve,
        'padding': padding,
        foreground ? 'foregroundDecoration' : 'decoration': decoration,
        'child': child,
      },
      ctorConst: false,
    );

    // A foreground decoration pads nothing (Container._paddingIncludingDecoration).
    if (foreground) return container(child: child);
    final insets = _decorationInsets(decoration);
    if (insets != null) {
      if (_sameQuad(insets, (0.0, 0.0, 0.0, 0.0))) return container(child: child);
      var inner = child;
      while (inner is Ref && !inner.forced && !inner.extractable && inner.call == null) {
        inner = inner.body;
      }
      if (_plainPadding(inner) case final pad?) {
        if (_subtractBorderFromInsets(pad.named['padding'], insets) case (final rest, final isZero)?) {
          return container(padding: isZero ? null : rest, child: pad.named['child']);
        }
      }
    }
    return Call(
      'TweenAnimationBuilder<Decoration>',
      named: {
        'key': key,
        'tween': Call('DecorationTween', named: {'end': decoration}, ctorConst: false),
        'duration': duration,
        'curve': curve,
        'builder': Fn(
          child == null ? '_, value, _' : '_, value, child',
          Call(
            'DecoratedBox',
            named: {'decoration': const Param('value'), 'child': child == null ? null : const Param('child')},
            ctorConst: false,
          ),
        ),
        'child': child,
      },
      ctorConst: false,
    );
  }

  Call _fuseContainer(Call c, {bool peelInlineRefs = false}) {
    if (options.referenceOnly || c.pos.isNotEmpty) return c;
    // Peel through an internal un-extracted `...Body` Ref sitting between
    // `_decorated` and `_pad` (emitter.dart:1275), or any inline (un-extracted)
    // Ref during the final post-extraction sweep.
    X? peel(X? x) {
      var cur = x;
      while (cur is Ref && ((peelInlineRefs && cur.call == null) || (!cur.forced && !cur.extractable))) {
        cur = cur.body;
      }
      return cur;
    }

    final inner = peel(c.named['child']);
    if (inner is! Call || inner.named['key'] != null) return c;
    final key = c.named['key'];
    // Fuse `SizedBox(width: W, height: H, child: SvgPicture.string(svg, ...))` into
    // `SvgPicture.string(svg, width: W, height: H, ...)` when finite dimensions aren't already set.
    // `vector_graphics`'s `VectorGraphic.build` overwrites `width` with
    // `height * pictureAspect` whenever `height != null`, so only fuse BOTH
    // `width` and `height` when `fit == null` AND the SVG's natural aspect ratio
    // matches `W / H` (otherwise keep `SizedBox` so tight constraints hold `W`).
    bool svgAspectMatches(X svgPos, X wX, X hX) {
      final w = _staticNum(wX), h = _staticNum(hX);
      if (w == null || h == null || w <= 0 || h <= 0) return false;
      if (svgPos is! Lit) return false;
      String? markup;
      for (final e in _svgs.entries) {
        if (e.value == svgPos.code) {
          markup = e.key;
          break;
        }
      }
      if (markup == null) return false;
      final open = RegExp(r'<svg\b[^>]*>', caseSensitive: false).firstMatch(markup)?[0];
      if (open == null) return false;
      final vb = RegExp(r'''viewBox\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(open)?[1];
      double? natW, natH;
      if (vb != null) {
        final parts = vb.trim().split(RegExp(r'[\s,]+'));
        if (parts.length == 4) {
          natW = double.tryParse(parts[2]);
          natH = double.tryParse(parts[3]);
        }
      }
      if (natW == null || natH == null || natW <= 0 || natH <= 0) {
        final wm = RegExp(r'''\bwidth\s*=\s*["']([0-9.]+)(?:px)?["']''', caseSensitive: false).firstMatch(open)?[1];
        final hm = RegExp(r'''\bheight\s*=\s*["']([0-9.]+)(?:px)?["']''', caseSensitive: false).firstMatch(open)?[1];
        natW = wm == null ? null : double.tryParse(wm);
        natH = hm == null ? null : double.tryParse(hm);
      }
      if (natW == null || natH == null || natW <= 0 || natH <= 0) return false;
      final natAspect = natW / natH;
      final boxAspect = w / h;
      return (boxAspect - natAspect).abs() / natAspect <= 0.005;
    }

    if (c.name == 'SizedBox' &&
        (c.named['width'] != null || c.named['height'] != null) &&
        c.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child' || k == 'key') &&
        inner.name == 'SvgPicture.string' &&
        inner.pos.length == 1 &&
        inner.named['width'] == null &&
        inner.named['height'] == null &&
        (c.named['width'] == null ||
            c.named['height'] == null ||
            (inner.named['fit'] == null && svgAspectMatches(inner.pos.first, c.named['width']!, c.named['height']!)))) {
      return Call(
        'SvgPicture.string',
        pos: inner.pos,
        named: {
          if (key != null) 'key': key,
          if (c.named['width'] != null) 'width': c.named['width']!,
          if (c.named['height'] != null) 'height': c.named['height']!,
          ...inner.named,
        },
        ctorConst: inner.ctorConst,
      )..why = c.why ?? inner.why;
    }
    if (inner.pos.isNotEmpty) return c;
    if (c.name == 'DecoratedBox' &&
        c.named['position'] == null &&
        c.named.keys.every((k) => k == 'decoration' || k == 'child' || k == 'key')) {
      final bw = _staticBorderWidths(c.named['decoration']);
      if (bw != null) {
        final borderless = _sameQuad(bw, (0.0, 0.0, 0.0, 0.0));
        if (borderless) {
          // Fuse `DecoratedBox(decoration: D, child: ClipRRect/ClipRect(child: ...))`
          // into `Container(decoration: D, clipBehavior: .antiAlias / .hardEdge, ...)`
          // when D has no border, matching borderRadius (or plain rect), and no
          // BackdropFilter inside (Flutter's Container clips inside DecoratedBox
          // and outside Padding, preserving boxShadow outside the clip).
          if ((inner.name == 'ClipRRect' || inner.name == 'ClipRect') &&
              inner.named['clipper'] == null &&
              inner.named['child'] != null &&
              !_containsBackdropFilter(inner.named['child'])) {
            final dec = c.named['decoration'];
            final matchRRect =
                inner.name == 'ClipRRect' &&
                inner.named['borderRadius'] != null &&
                _staticBoxDecorationRadius(dec) != null &&
                _same(_staticBoxDecorationRadius(dec)!, inner.named['borderRadius']!);
            final matchRect = inner.name == 'ClipRect' && _isPlainRectDecoration(dec);
            if (matchRRect || matchRect) {
              final clip =
                  inner.named['clipBehavior'] ??
                  (matchRRect ? const Lit('Clip.antiAlias') : const Lit('Clip.hardEdge'));
              final clipped = peel(inner.named['child']);
              if (clipped is Call && _plainPadding(clipped) != null) {
                final pad = _plainPadding(clipped)!;
                final child = pad.named['child']!;
                final align = _plainAlign(child);
                return Call(
                  'Container',
                  named: {
                    if (key != null) 'key': key,
                    if (align != null) 'alignment': align.alignment,
                    'padding': pad.named['padding'],
                    'decoration': dec,
                    'clipBehavior': clip,
                    'child': align != null ? align.child : child,
                  },
                  ctorConst: false,
                )..why = c.why;
              }
              if (clipped != null && _plainAlign(clipped) != null) {
                final align = _plainAlign(clipped)!;
                return Call(
                  'Container',
                  named: {
                    if (key != null) 'key': key,
                    'alignment': align.alignment,
                    'decoration': dec,
                    'clipBehavior': clip,
                    'child': align.child,
                  },
                  ctorConst: false,
                )..why = c.why;
              }
              return Call(
                'Container',
                named: {
                  if (key != null) 'key': key,
                  'decoration': dec,
                  'clipBehavior': clip,
                  'child': inner.named['child'],
                },
                ctorConst: false,
              )..why = c.why;
            }
          }
          if (_plainPadding(inner) case final pad?) {
            final child = pad.named['child']!;
            final align = _plainAlign(child);
            return Call(
              'Container',
              named: {
                if (key != null) 'key': key,
                if (align != null) 'alignment': align.alignment,
                'padding': pad.named['padding'],
                'decoration': c.named['decoration'],
                'child': align != null ? align.child : child,
              },
              ctorConst: false,
            )..why = c.why;
          }
          if (_plainAlign(inner) case final align?) {
            return Call(
              'Container',
              named: {
                if (key != null) 'key': key,
                'alignment': align.alignment,
                'decoration': c.named['decoration'],
                'child': align.child,
              },
              ctorConst: false,
            )..why = c.why;
          }
        } else if (_plainPadding(inner) case final borPad?) {
          // Flutter's Container automatically adds `decoration.padding` (the
          // border widths) on top of `Container.padding`, absorbing our
          // explicit `_pad(bor, ...)` or merged `_pad(bor + pad, ...)` wrapper.
          final sub = _subtractBorderFromInsets(borPad.named['padding'], bw);
          if (sub != null) {
            final (remPad, isZero) = sub;
            final afterBor = borPad.named['child']!;
            if (isZero) {
              if (_plainPadding(afterBor) case final pad?) {
                final child = pad.named['child']!;
                final align = _plainAlign(child);
                return Call(
                  'Container',
                  named: {
                    if (key != null) 'key': key,
                    if (align != null) 'alignment': align.alignment,
                    'padding': pad.named['padding'],
                    'decoration': c.named['decoration'],
                    'child': align != null ? align.child : child,
                  },
                  ctorConst: false,
                )..why = c.why;
              }
              if (_plainAlign(afterBor) case final align?) {
                return Call(
                  'Container',
                  named: {
                    if (key != null) 'key': key,
                    'alignment': align.alignment,
                    'decoration': c.named['decoration'],
                    'child': align.child,
                  },
                  ctorConst: false,
                )..why = c.why;
              }
              return Call(
                'Container',
                named: {if (key != null) 'key': key, 'decoration': c.named['decoration'], 'child': afterBor},
                ctorConst: false,
              )..why = c.why;
            }
            final align = _plainAlign(afterBor);
            return Call(
              'Container',
              named: {
                if (key != null) 'key': key,
                if (align != null) 'alignment': align.alignment,
                'padding': remPad,
                'decoration': c.named['decoration'],
                'child': align != null ? align.child : afterBor,
              },
              ctorConst: false,
            )..why = c.why;
          }
        }
      }
    }
    if (c.name == 'ColoredBox' && c.named.keys.every((k) => k == 'color' || k == 'child' || k == 'key')) {
      if (_plainPadding(inner) case final pad?) {
        final child = pad.named['child']!;
        final align = _plainAlign(child);
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (align != null) 'alignment': align.alignment,
            'padding': pad.named['padding'],
            'color': c.named['color'],
            'child': align != null ? align.child : child,
          },
          ctorConst: false,
        )..why = c.why;
      }
      if (_plainAlign(inner) case final align?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'alignment': align.alignment,
            'color': c.named['color'],
            'child': align.child,
          },
          ctorConst: false,
        )..why = c.why;
      }
    }
    if (c.name == 'SizedBox' &&
        (c.named['width'] != null || c.named['height'] != null) &&
        c.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child' || k == 'key')) {
      final w = c.named['width'], h = c.named['height'];
      if (inner.name == 'SizedBox' &&
          inner.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child') &&
          (w == null || inner.named['width'] == null || _same(w, inner.named['width'])) &&
          (h == null || inner.named['height'] == null || _same(h, inner.named['height']))) {
        return Call(
          'SizedBox',
          named: {
            if (key != null) 'key': key,
            if ((w ?? inner.named['width']) case final mw?) 'width': mw,
            if ((h ?? inner.named['height']) case final mh?) 'height': mh,
            if (inner.named['child'] != null) 'child': inner.named['child'],
          },
          ctorConst: c.ctorConst && inner.ctorConst,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'Container' &&
          (w == null || inner.named['width'] == null || _same(w, inner.named['width'])) &&
          (h == null || inner.named['height'] == null || _same(h, inner.named['height'])) &&
          inner.named['constraints'] == null &&
          inner.named['margin'] == null &&
          inner.named['child'] != null) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if ((w ?? inner.named['width']) case final mw?) 'width': mw,
            if ((h ?? inner.named['height']) case final mh?) 'height': mh,
            for (final e in inner.named.entries)
              if (e.key != 'width' && e.key != 'height') e.key: e.value,
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'DecoratedBox' &&
          inner.named['position'] == null &&
          inner.named.keys.every((k) => k == 'decoration' || k == 'child')) {
        final hasChild = inner.named['child'] != null;
        final bw = hasChild ? _staticBorderWidths(inner.named['decoration']) : (0.0, 0.0, 0.0, 0.0);
        if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
          return Call(
            'Container',
            named: {
              if (key != null) 'key': key,
              if (w != null) 'width': w,
              if (h != null) 'height': h,
              'decoration': inner.named['decoration'],
              if (hasChild) 'child': inner.named['child'],
            },
            ctorConst: false,
          )..why = c.why ?? inner.why;
        }
        // A tightly sized box (`width` + `height`) with a symmetric border and a
        // centered `Align` child (`Alignment.center`) has the exact same box size
        // and center point as `Container(width, height, alignment: .center, decoration)`.
        if (w != null &&
            h != null &&
            bw != null &&
            (bw.$1 - bw.$3).abs() < 1e-9 &&
            (bw.$2 - bw.$4).abs() < 1e-9 &&
            hasChild) {
          final align = _plainAlign(peel(inner.named['child']));
          final al = align?.alignment.render(true);
          if (align != null && (al == 'Alignment.center' || al == '.center')) {
            return Call(
              'Container',
              named: {
                if (key != null) 'key': key,
                'width': w,
                'height': h,
                'alignment': align.alignment,
                'decoration': inner.named['decoration'],
                'child': align.child,
              },
              ctorConst: false,
            )..why = c.why ?? inner.why;
          }
        }
        // Empty bordered box of fixed width & height (`SizedBox -> DecoratedBox -> Padding(bor)`
        // with no child): `Container(width, height, decoration)` renders the exact same box.
        if (w != null && h != null && bw != null && hasChild) {
          final maybePad = peel(inner.named['child']);
          if (maybePad is Call &&
              maybePad.name == 'Padding' &&
              maybePad.pos.isEmpty &&
              maybePad.named['child'] == null &&
              maybePad.named['key'] == null &&
              maybePad.named.keys.every((k) => k == 'padding')) {
            final sub = _subtractBorderFromInsets(maybePad.named['padding'], bw);
            if (sub != null && sub.$2) {
              return Call(
                'Container',
                named: {if (key != null) 'key': key, 'width': w, 'height': h, 'decoration': inner.named['decoration']},
                ctorConst: false,
              )..why = c.why ?? inner.why;
            }
          }
        }
      }
      if (inner.name == 'ColoredBox' &&
          inner.named.keys.every((k) => k == 'color' || k == 'child') &&
          (inner.named['child'] != null || (w != null && h != null))) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (w != null) 'width': w,
            if (h != null) 'height': h,
            'color': inner.named['color'],
            if (inner.named['child'] != null) 'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (_plainPadding(inner) case final pad?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (w != null) 'width': w,
            if (h != null) 'height': h,
            'padding': pad.named['padding'],
            'child': pad.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (_plainAlign(inner) case final align?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (w != null) 'width': w,
            if (h != null) 'height': h,
            'alignment': align.alignment,
            'child': align.child,
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
    }
    if (c.name == 'ConstrainedBox' && c.named.keys.every((k) => k == 'constraints' || k == 'child' || k == 'key')) {
      final cons = c.named['constraints'];
      // `Container(width: double.infinity, constraints: BoxConstraints(maxWidth: M))`
      // runs `constraints.tighten(width: double.infinity)` -> `minWidth: M, maxWidth: M`,
      // poisoning `computeMinIntrinsicWidth` to `M` instead of `min(child, M)`!
      // Keep `ConstrainedBox` outside `SizedBox`/`Container` whenever an axis is `double.infinity`.
      bool hasInfinity(X? x) => switch (x) {
        Lit l => l.code == 'double.infinity',
        Pick p => p.runs.any((r) => hasInfinity(r.$2)),
        _ => false,
      };
      if (inner.name == 'Container' &&
          inner.named['constraints'] == null &&
          inner.named['margin'] == null &&
          inner.named['child'] != null &&
          !hasInfinity(inner.named['width']) &&
          !hasInfinity(inner.named['height'])) {
        return Call(
          'Container',
          named: {if (key != null) 'key': key, 'constraints': cons, ...inner.named},
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'SizedBox' &&
          (inner.named['width'] != null || inner.named['height'] != null) &&
          inner.named['child'] != null &&
          inner.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child') &&
          !hasInfinity(inner.named['width']) &&
          !hasInfinity(inner.named['height'])) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (inner.named['width'] != null) 'width': inner.named['width'],
            if (inner.named['height'] != null) 'height': inner.named['height'],
            'constraints': cons,
            'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'ColoredBox' &&
          inner.named.keys.every((k) => k == 'color' || k == 'child') &&
          inner.named['child'] != null) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'constraints': cons,
            'color': inner.named['color'],
            'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'DecoratedBox' &&
          inner.named['position'] == null &&
          inner.named.keys.every((k) => k == 'decoration' || k == 'child') &&
          inner.named['child'] != null) {
        final bw = _staticBorderWidths(inner.named['decoration']);
        if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
          return Call(
            'Container',
            named: {
              if (key != null) 'key': key,
              'constraints': cons,
              'decoration': inner.named['decoration'],
              'child': inner.named['child'],
            },
            ctorConst: false,
          )..why = c.why ?? inner.why;
        }
      }
      if (_plainPadding(inner) case final pad?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'constraints': cons,
            'padding': pad.named['padding'],
            'child': pad.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (_plainAlign(inner) case final align?) {
        return Call(
          'Container',
          named: {if (key != null) 'key': key, 'constraints': cons, 'alignment': align.alignment, 'child': align.child},
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
    }
    if (c.name == 'Container' &&
        c.named['decoration'] != null &&
        c.named['color'] == null &&
        c.named['padding'] == null &&
        c.named['alignment'] == null &&
        c.named['clipBehavior'] == null &&
        (inner.name == 'ClipRRect' || inner.name == 'ClipRect') &&
        inner.named['clipper'] == null &&
        inner.named['child'] != null &&
        !_containsBackdropFilter(inner.named['child'])) {
      final dec = c.named['decoration'];
      final bw = _staticBorderWidths(dec);
      if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
        final matchRRect =
            inner.name == 'ClipRRect' &&
            inner.named['borderRadius'] != null &&
            _staticBoxDecorationRadius(dec) != null &&
            _same(_staticBoxDecorationRadius(dec)!, inner.named['borderRadius']!);
        final matchRect = inner.name == 'ClipRect' && _isPlainRectDecoration(dec);
        if (matchRRect || matchRect) {
          final clip =
              inner.named['clipBehavior'] ?? (matchRRect ? const Lit('Clip.antiAlias') : const Lit('Clip.hardEdge'));
          return Call(
            'Container',
            named: {
              for (final e in c.named.entries)
                if (e.key != 'child') e.key: e.value,
              'clipBehavior': clip,
              'child': inner.named['child'],
            },
            ctorConst: false,
          )..why = c.why ?? inner.why;
        }
      }
    }
    if (c.name == 'Container' && c.named['alignment'] == null && _plainAlign(inner) != null) {
      final align = _plainAlign(inner)!;
      return Call(
        'Container',
        named: {
          for (final e in c.named.entries)
            if (e.key != 'child') e.key: e.value,
          'alignment': align.alignment,
          'child': align.child,
        },
        ctorConst: false,
      )..why = c.why ?? inner.why;
    }
    if (c.name == 'Padding' &&
        c.named.keys.every((k) => k == 'padding' || k == 'child' || k == 'key') &&
        inner.name == 'Container' &&
        inner.named['margin'] == null &&
        inner.named['child'] != null) {
      return Call(
        'Container',
        named: {if (key != null) 'key': key, 'margin': c.named['padding'], ...inner.named},
        ctorConst: false,
      )..why = c.why ?? inner.why;
    }
    if (c.name == 'Padding' && c.named.keys.every((k) => k == 'padding' || k == 'child' || k == 'key')) {
      if (inner.name == 'SizedBox' &&
          (inner.named['width'] != null || inner.named['height'] != null) &&
          inner.named['child'] != null &&
          inner.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child')) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'margin': c.named['padding'],
            if (inner.named['width'] != null) 'width': inner.named['width'],
            if (inner.named['height'] != null) 'height': inner.named['height'],
            'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'ColoredBox' &&
          inner.named['child'] != null &&
          inner.named.keys.every((k) => k == 'color' || k == 'child')) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'margin': c.named['padding'],
            'color': inner.named['color'],
            'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'DecoratedBox' &&
          inner.named['position'] == null &&
          inner.named['child'] != null &&
          inner.named.keys.every((k) => k == 'decoration' || k == 'child')) {
        final bw = _staticBorderWidths(inner.named['decoration']);
        if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
          return Call(
            'Container',
            named: {
              if (key != null) 'key': key,
              'margin': c.named['padding'],
              'decoration': inner.named['decoration'],
              'child': inner.named['child'],
            },
            ctorConst: false,
          )..why = c.why ?? inner.why;
        }
      }
    }
    if (c.name == 'Padding' &&
        c.named.keys.every((k) => k == 'padding' || k == 'child' || k == 'key') &&
        _plainPadding(inner) != null) {
      final p1 = _staticEdgeInsets(c.named['padding']);
      final p2 = _staticEdgeInsets(inner.named['padding']);
      if (p1 != null && p2 != null) {
        return Call(
          'Padding',
          named: {
            if (key != null) 'key': key,
            'padding': _edgeInsets(Edges(p1.$1 + p2.$1, p1.$2 + p2.$2, p1.$3 + p2.$3, p1.$4 + p2.$4)),
            'child': inner.named['child'],
          },
        )..why = c.why ?? inner.why;
      }
    }
    return c;
  }

  /// Subtracts constant border widths [bw] from an [EdgeInsets] (or responsive
  /// [Pick] of static [EdgeInsets]) when every side is `>= bw`, returning the
  /// remaining `Container.padding` expression and whether all sides became zero.
  (X?, bool)? _subtractBorderFromInsets(X? x, (double, double, double, double) bw) {
    if (x == null) return null;
    // A parameter of a shared widget, which each use states for itself.
    if (_defs.any((d) => d.subst.containsKey(x))) return null;
    if (x is Tok) return _subtractBorderFromInsets(x.value, bw);
    if (x is Pick && x.runs.isNotEmpty) {
      final runs = <(int, X)>[];
      var allZero = true;
      for (final (from, v) in x.runs) {
        final sub = _subtractBorderFromInsets(v, bw);
        if (sub == null) return null;
        if (!sub.$2) allZero = false;
        runs.add((from, sub.$1 ?? const Lit('EdgeInsets.zero')));
      }
      return allZero ? (null, true) : (Pick(runs, x.tokens), false);
    }
    final pe = _staticEdgeInsets(x);
    if (pe == null) return null;
    const eps = 1e-6;
    if (pe.$1 + eps < bw.$1 || pe.$2 + eps < bw.$2 || pe.$3 + eps < bw.$3 || pe.$4 + eps < bw.$4) return null;
    double clamp0(double v) => v.abs() < eps ? 0.0 : v;
    final rem = Edges(clamp0(pe.$1 - bw.$1), clamp0(pe.$2 - bw.$2), clamp0(pe.$3 - bw.$3), clamp0(pe.$4 - bw.$4));
    if (rem.isZero) return (null, true);
    return (_edgeInsets(rem), false);
  }

  /// Strips constant no-op identity wrappers (e.g. `Transform.translate(0, 0)`,
  /// `Transform.scale(1)`, `Opacity(1)`, `Padding(EdgeInsets.zero)`, empty
  /// `SizedBox`/`DecoratedBox`/`ConstrainedBox`) in plain mode.
  X _pruneIdentity(Call c) {
    if (options.referenceOnly) return c;
    if (c.name == 'Text') {
      final rawStyle = c.named['style'];
      final ts = rawStyle is Tok ? rawStyle.value : rawStyle;
      if (ts is Call && ts.name == 'TextStyle' && ts.pos.isEmpty && ts.named.isEmpty) {
        return Call(
          c.name,
          pos: c.pos,
          named: {
            for (final e in c.named.entries)
              if (e.key != 'style') e.key: e.value,
          },
          ctorConst: c.ctorConst,
        )..why = c.why;
      }
    }
    if (c.pos.isNotEmpty || c.named['key'] != null) return c;
    final child = c.named['child'];
    if (child == null) return c;
    switch (c.name) {
      case 'Transform.translate':
        if (c.named.keys.every((k) => k == 'offset' || k == 'child') && _isZeroOffset(c.named['offset'])) {
          return child;
        }
      case 'Transform.scale':
        if (c.named.keys.every((k) => const {'scale', 'scaleX', 'scaleY', 'alignment', 'child'}.contains(k))) {
          final s = c.named['scale'], sx = c.named['scaleX'], sy = c.named['scaleY'];
          final okS = s == null || _staticNum(s) == 1.0;
          final okX = sx == null || _staticNum(sx) == 1.0;
          final okY = sy == null || _staticNum(sy) == 1.0;
          if ((s != null || sx != null || sy != null) && okS && okX && okY) return child;
        }
      case 'Opacity':
        if (c.named.keys.every((k) => k == 'opacity' || k == 'child') && _staticNum(c.named['opacity']) == 1.0) {
          return child;
        }
      case 'Padding':
        if (c.named.keys.every((k) => k == 'padding' || k == 'child')) {
          final pe = _staticEdgeInsets(c.named['padding']);
          if (pe != null && _sameQuad(pe, (0.0, 0.0, 0.0, 0.0))) return child;
        }
      case 'SizedBox' || 'FlexCell' || 'TrackCell':
        if (c.named.keys.every((k) => k == 'child')) return child;
      case 'IntrinsicWidth' || 'IntrinsicHeight':
        if (c.named.keys.every((k) => k == 'child') &&
            child is Call &&
            child.name == c.name &&
            child.pos.isEmpty &&
            child.named['key'] == null &&
            child.named.keys.every((k) => k == 'child')) {
          return child;
        }
      case 'DecoratedBox':
        if (c.named.keys.every((k) => k == 'decoration' || k == 'child')) {
          final d = c.named['decoration'];
          final innerD = d is Tok ? d.value : d;
          if (innerD is Call && innerD.name == 'BoxDecoration' && innerD.pos.isEmpty && innerD.named.isEmpty) {
            return child;
          }
        }
      case 'ClipRect':
        if (c.named.keys.every((k) => k == 'child') &&
            child is Call &&
            child.name == 'SingleChildScrollView' &&
            child.named['clipBehavior'] == null) {
          return child;
        }
      case 'ConstrainedBox':
        if (c.named.keys.every((k) => k == 'constraints' || k == 'child')) {
          final k = c.named['constraints'];
          final innerK = k is Tok ? k.value : k;
          if (innerK is Call && innerK.name == 'BoxConstraints' && innerK.pos.isEmpty && innerK.named.isEmpty) {
            return child;
          }
        }
    }
    return c;
  }

  void _tidy() {
    // Count references in O(N) so shared Refs are never specialized to one
    // branch's narrowed viewport width interval.
    final parentCount = Map<X, int>.identity();
    final visited = Set<X>.identity();
    void count(X x) {
      parentCount[x] = (parentCount[x] ?? 0) + 1;
      if (!visited.add(x)) return;
      for (final k in Emitter._kids(x)) {
        count(k);
      }
    }

    count(_tree!);
    final shared = Set<X>.identity();
    void markShared(X x) {
      if (!shared.add(x)) return;
      for (final k in Emitter._kids(x)) {
        markShared(k);
      }
    }

    for (final e in parentCount.entries) {
      if (e.value > 1) markShared(e.key);
    }

    final seenRef = Set<Ref>.identity();
    final memo = Map<X, Map<(int, int, bool?), X>>.identity();
    X walk(X x, int lo, int hi, bool? dark) {
      if (x is Ref) {
        if (seenRef.add(x)) {
          final useFull = shared.contains(x);
          x.body = walk(x.body, useFull ? 0 : lo, useFull ? _infWidth : hi, useFull ? null : dark);
        }
        return x;
      }
      final key = (lo, hi, dark);
      final byRange = memo[x];
      if (byRange != null && byRange.containsKey(key)) return byRange[key]!;
      final X out;
      switch (x) {
        case Call c when c.name == darkScheme && c.pos.length == 2:
          if (dark == false) {
            out = walk(c.pos[0], lo, hi, false);
          } else if (dark == true) {
            out = walk(c.pos[1], lo, hi, true);
          } else {
            final light = walk(c.pos[0], lo, hi, false);
            final dk = walk(c.pos[1], lo, hi, true);
            out = _same(light, dk) ? light : c.rebuild(pos: [light, dk]);
          }
        case Call c:
          var named = {for (final e in c.named.entries) e.key: walk(e.value, lo, hi, dark)};
          final sx = named['scaleX'], sy = named['scaleY'];
          if (c.name == 'Transform.scale' && sx != null && sy != null && named['scale'] == null && _same(sx, sy)) {
            named = {
              'scale': sx,
              for (final e in named.entries)
                if (e.key != 'scaleX' && e.key != 'scaleY' && e.key != 'scale') e.key: e.value,
            };
          }
          final rebuilt = c.rebuild(pos: [for (final p in c.pos) walk(p, lo, hi, dark)], named: named);
          final pruned = _pruneIdentity(rebuilt);
          if (pruned is Call) {
            var cur = pruned;
            for (var step = 0; step < 3; step++) {
              final next = _fuseContainer(cur);
              if (identical(next, cur)) break;
              cur = next;
            }
            out = cur;
          } else {
            out = pruned;
          }
        case ListX l:
          out = l.rebuild([for (final i in l.items) walk(i, lo, hi, dark)]);
        case Named nm:
          out = Named(nm.name, walk(nm.inner, lo, hi, dark));
        case Fn f:
          out = Fn(f.params, walk(f.body, lo, hi, dark));
        case Then t:
          out = Then(walk(t.target, lo, hi, dark), t.suffix);
        case Pick p:
          final kept = <(int, X)>[];
          for (var i = 0; i < p.runs.length; i++) {
            final runLo = p.runs[i].$1;
            final runHi = i + 1 < p.runs.length ? p.runs[i + 1].$1 : _infWidth;
            final ovLo = math.max(lo, runLo);
            final ovHi = math.min(hi, runHi);
            if (ovLo >= ovHi) continue;
            final val = walk(p.runs[i].$2, ovLo, ovHi, dark);
            if (kept.isNotEmpty && _same(kept.last.$2, val)) continue;
            kept.add((runLo, val));
          }
          if (kept.length == 1) {
            out = kept.single.$2;
          } else {
            final runs = kept.isEmpty ? [for (final (s, v) in p.runs) (s, walk(v, lo, hi, dark))] : kept;
            out = _factorStatePick(runs, p.tokens) ?? Pick(runs, p.tokens);
          }
        case Cond c:
          final narrowed = _narrowWidth(c.test, lo, hi);
          final nextDark = _narrowDark(c.test) ?? dark;
          out = c.withItem(walk(c.item, narrowed?.$1 ?? lo, narrowed?.$2 ?? hi, nextDark));
        case ForX f:
          out = f.withParts(f.data == null ? null : walk(f.data!, lo, hi, dark), walk(f.body, lo, hi, dark));
        default:
          out = x;
      }
      (memo[x] ??= {})[key] = out;
      return out;
    }

    _tree = walk(_tree!, 0, _infWidth, null);
    _collectRefs();
  }

  /// Factors an identical `context.state` / `context.stateOf` call out of a
  /// responsive `Pick` when every band reads the exact same state keys and
  /// transition timing, turning `N` nested `context.state(...)` branches into
  /// a single `context.state` whose base/state values use `.bp(...)`.
  X? _factorStatePick(List<(int, X)> runs, Tokens tokens) {
    if (runs.length < 2) return null;
    final calls = <(int, Call)>[];
    for (final (w, v) in runs) {
      if (v is! Call || (v.name != 'context.state' && v.name != 'context.stateOf')) return null;
      if (v.pos.length < 2 || v.pos.last is! MapX) return null;
      calls.add((w, v));
    }
    final first = calls.first.$2;
    final firstMap = first.pos.last as MapX;
    final keys = firstMap.keys;
    for (final (_, c) in calls.skip(1)) {
      if (c.name != first.name || c.pos.length != first.pos.length) return null;
      for (var i = 0; i < first.pos.length - 2; i++) {
        if (!_same(c.pos[i], first.pos[i])) return null;
      }
      if (c.named.length != first.named.length) return null;
      for (final e in first.named.entries) {
        if (!c.named.containsKey(e.key) || !_same(c.named[e.key]!, e.value)) return null;
      }
      final m = c.pos.last as MapX;
      if (m.keys.length != keys.length) return null;
      for (var i = 0; i < keys.length; i++) {
        if (m.keys[i] != keys[i]) return null;
      }
    }
    X collapse(List<(int, X)> arms) {
      final merged = <(int, X)>[];
      for (final (w, v) in arms) {
        if (merged.isNotEmpty && _same(merged.last.$2, v)) continue;
        merged.add((w, v));
      }
      return merged.length == 1 ? merged.single.$2 : Pick(merged, tokens);
    }

    final base = collapse([for (final (w, c) in calls) (w, c.pos[c.pos.length - 2])]);
    final items = [
      for (var j = 0; j < keys.length; j++) collapse([for (final (w, c) in calls) (w, (c.pos.last as MapX).items[j])]),
    ];
    return Call(
      first.name,
      pos: [...first.pos.take(first.pos.length - 2), base, MapX(keys, items)],
      named: first.named,
      ctorConst: false,
    );
  }

  /// Converts any `ForX(binder, data, body)` whose `body` no longer references
  /// `binder` (e.g. after stateful/pure-state passes drop all per-item id params)
  /// into `ForX.repeat(count, body)` and prunes now-unused `_dataDecls`.
  void _simplifyDeadLoops() {
    if (_tree == null) return;
    final dataByName = {for (final dd in _dataDecls) dd.name: dd};
    bool usesBinder(X node, String binder) {
      final rx = RegExp('\\b${RegExp.escape(binder)}\\b');
      bool walk(X x) => switch (x) {
        Lit l => rx.hasMatch(l.code),
        Param p => rx.hasMatch(p.name),
        Ref r => walk(r.call ?? r.body),
        Sel s => walk(s.flag) || walk(s.on) || walk(s.off),
        Call c => c.pos.any(walk) || c.named.values.any(walk),
        ListX l => l.items.any(walk),
        Named nm => walk(nm.inner),
        Fn fn => walk(fn.body),
        Then t => walk(t.target) || rx.hasMatch(t.suffix),
        Pick p => p.runs.any((r) => walk(r.$2)),
        Cond c => rx.hasMatch(c.test) || walk(c.item),
        ForX fx => (fx.data != null && walk(fx.data!)) || (fx.binder != binder && walk(fx.body)),
        RecordX r => r.fields.any((f) => walk(f.$2)),
        Tap _ || Tok _ => false,
      };
      return walk(node);
    }

    var changed = false;
    final memo = Map<X, X>.identity();
    X rewrite(X x) {
      if (memo[x] case final hit?) return hit;
      final X out;
      switch (x) {
        case Ref r:
          if (r.call != null) {
            final nc = rewrite(r.call!);
            if (!identical(nc, r.call) && nc is Call) r.call = nc;
            out = r;
          } else {
            final nb = rewrite(r.body);
            out = identical(nb, r.body) ? r : _withBody(r, nb);
          }
        case ForX f:
          final nb = rewrite(f.body);
          final nd = f.data == null ? null : rewrite(f.data!);
          if (f.count == null && f.countExpr == null && !usesBinder(nb, f.binder)) {
            if (nd is TypedListX) {
              changed = true;
              out = ForX.repeat(nd.items.length, nb);
              break;
            }
            if (nd is Lit) {
              final dd = dataByName[nd.code];
              if (dd != null) {
                changed = true;
                out = ForX.repeat(dd.items.length, nb);
                break;
              }
            }
          }
          out = identical(nb, f.body) && identical(nd, f.data) ? f : f.withParts(nd, nb);
        case Sel s:
          final nf = rewrite(s.flag), na = rewrite(s.on), nb = rewrite(s.off);
          out = identical(nf, s.flag) && identical(na, s.on) && identical(nb, s.off)
              ? s
              : Sel(s.attr, nf, na, nb, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = rewrite(p);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = rewrite(e.value);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          out = diff ? c.rebuild(pos: pos, named: named) : c;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = rewrite(i);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          out = diff ? l.rebuild(items) : l;
        case Named nm:
          final ni = rewrite(nm.inner);
          out = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn fn:
          final nb = rewrite(fn.body);
          out = identical(nb, fn.body) ? fn : Fn(fn.params, nb);
        case Then t:
          final nt = rewrite(t.target);
          out = identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (w, v) in p.runs)
              () {
                final nv = rewrite(v);
                if (!identical(nv, v)) diff = true;
                return (w, nv);
              }(),
          ];
          out = diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = rewrite(c.item);
          out = identical(ni, c.item) ? c : c.withItem(ni);
        case RecordX r:
          var diff = false;
          final fields = [
            for (final (k, v) in r.fields)
              () {
                final nv = rewrite(v);
                if (!identical(nv, v)) diff = true;
                return (k, nv);
              }(),
          ];
          out = diff ? RecordX(fields) : r;
        case Lit _ || Param _ || Tap _ || Tok _:
          out = x;
      }
      return memo[x] = out;
    }

    _tree = rewrite(_tree!);
    for (final d in _defs) {
      d.body = rewrite(d.body);
    }
    if (changed && _dataDecls.isNotEmpty) {
      final used = <String>{};
      final seen = Set<X>.identity();
      void collect(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Lit l when dataByName.containsKey(l.code):
            used.add(l.code);
          case Ref r:
            collect(r.call ?? r.body);
          case Sel s:
            collect(s.flag);
            collect(s.on);
            collect(s.off);
          case Call c:
            for (final p in c.pos) {
              collect(p);
            }
            for (final v in c.named.values) {
              collect(v);
            }
          case ListX l:
            for (final i in l.items) {
              collect(i);
            }
          case Named nm:
            collect(nm.inner);
          case Fn fn:
            collect(fn.body);
          case Then t:
            collect(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              collect(v);
            }
          case Cond c:
            collect(c.item);
          case ForX fx:
            if (fx.data != null) collect(fx.data!);
            collect(fx.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              collect(v);
            }
          case Lit _ || Param _ || Tap _ || Tok _:
            break;
        }
      }

      collect(_tree!);
      for (final d in _defs) {
        collect(d.body);
      }
      _dataDecls.removeWhere((dd) => !used.contains(dd.name));
    }
  }

  /// Final post-extraction widget cleanup sweep:
  /// 1) Unwraps nested `ListenableBuilder`s subscribing only to listenables
  ///    already active in an enclosing `ListenableBuilder` of the same widget.
  /// 2) Merges adjacent `MouseRegion -> MouseRegion` wrappers and drops
  ///    cursor-only `MouseRegion(cursor: click)` directly wrapping `HtmlLink`.
  /// 3) Bottom-up `Container` fusion peeling un-extracted inline `Ref`s while
  ///    preserving AST object identity for `subst`-keyed parameter nodes.
  void _fuseContainersFinal() {
    final protected = Set<X>.identity();
    for (final d in _defs) {
      protected.addAll(d.subst.keys);
    }

    Set<String>? listenableLeaves(X? x) {
      if (x == null) return null;
      if (x is Call && x.name == 'Listenable.merge' && x.pos.length == 1 && x.named.isEmpty) {
        final list = x.pos.single;
        if (list is ListX) {
          final out = <String>{};
          for (final item in list.items) {
            final sub = listenableLeaves(item);
            if (sub == null) return null;
            out.addAll(sub);
          }
          return out.isEmpty ? null : out;
        }
        return null;
      }
      final rendered = x.render(false).trim();
      return rendered.isEmpty ? null : {rendered};
    }

    X walk(X x, Set<String> activeListenables) {
      if (protected.contains(x)) return x;
      switch (x) {
        case Sel s:
          final on = walk(s.on, activeListenables), off = walk(s.off, activeListenables);
          if (identical(on, s.on) && identical(off, s.off)) return s;
          return Sel(s.attr, s.flag, on, off, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          // 1) Deduplicate nested ListenableBuilder subscribing to already-active listenables.
          if (c.name == 'ListenableBuilder' &&
              c.pos.isEmpty &&
              c.named['key'] == null &&
              c.named['child'] == null &&
              c.named['builder'] is Fn) {
            final fn = c.named['builder']! as Fn;
            final leaves = listenableLeaves(c.named['listenable']);
            if (leaves != null && fn.params.contains(',') && !protected.contains(fn) && !protected.contains(fn.body)) {
              if (leaves.every(activeListenables.contains)) {
                return walk(fn.body, activeListenables);
              }
              final remaining = [
                for (final l in leaves)
                  if (!activeListenables.contains(l)) l,
              ];
              final trimmedListenable = remaining.length < leaves.length
                  ? (remaining.length == 1
                        ? Lit(remaining.single, k: false)
                        : Call(
                            'Listenable.merge',
                            pos: [
                              ListX([for (final l in remaining) Lit(l, k: false)]),
                            ],
                            ctorConst: false,
                          ))
                  : c.named['listenable']!;
              final nextActive = {...activeListenables, ...leaves};
              final nb = walk(fn.body, nextActive);
              if (identical(nb, fn.body) && identical(trimmedListenable, c.named['listenable'])) return c;
              return Call(
                c.name,
                named: {...c.named, 'listenable': trimmedListenable, 'builder': Fn(fn.params, nb)},
                ctorConst: c.ctorConst,
              )..why = c.why;
            }
          }
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = walk(p, activeListenables);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          final baseCall = c.name.contains('<') ? c.name.substring(0, c.name.indexOf('<')) : c.name;
          final preservesListenables = const {
            '_Interact',
            '_FocusWithin',
            '_FocusState',
            'LayoutBuilder',
            'TweenAnimationBuilder',
            'AnimatedBuilder',
            'Builder',
          }.contains(baseCall);
          for (final e in c.named.entries) {
            final v = e.value;
            final nv = (e.key == 'builder' && preservesListenables && v is Fn && !protected.contains(v))
                ? () {
                    final nb = walk(v.body, activeListenables);
                    return identical(nb, v.body) ? v : Fn(v.params, nb);
                  }()
                : walk(v, activeListenables);
            if (!identical(nv, v)) diff = true;
            named[e.key] = nv;
          }
          var cur = diff ? c.rebuild(pos: pos, named: named) : c;
          final rawChild = cur.named['child'];
          if (rawChild != null && !protected.contains(rawChild)) {
            var peeled = rawChild;
            while (peeled is Ref && peeled.call == null) {
              peeled = peeled.body;
            }
            if (!protected.contains(peeled)) {
              // 2) Merge adjacent MouseRegion -> MouseRegion or drop cursor-only MouseRegion over HtmlLink.
              if (cur.name == 'MouseRegion' && cur.pos.isEmpty && cur.named['key'] == null && peeled is Call) {
                if (peeled.name == 'HtmlLink' &&
                    cur.named['onEnter'] == null &&
                    cur.named['onExit'] == null &&
                    cur.named['onHover'] == null &&
                    cur.named['hitTestBehavior'] == null &&
                    _same(cur.named['cursor'], const Lit('SystemMouseCursors.click'))) {
                  return peeled;
                }
                if (peeled.name == 'MouseRegion' &&
                    peeled.pos.isEmpty &&
                    peeled.named['key'] == null &&
                    cur.named['hitTestBehavior'] == null &&
                    peeled.named['hitTestBehavior'] == null &&
                    !(cur.named['onEnter'] != null && peeled.named['onEnter'] != null) &&
                    !(cur.named['onExit'] != null && peeled.named['onExit'] != null) &&
                    !(cur.named['onHover'] != null && peeled.named['onHover'] != null) &&
                    (cur.named['opaque'] == null ||
                        peeled.named['opaque'] == null ||
                        _same(cur.named['opaque'], peeled.named['opaque']))) {
                  final merged = <String, X>{
                    if (peeled.named['cursor'] != null)
                      'cursor': peeled.named['cursor']!
                    else if (cur.named['cursor'] != null)
                      'cursor': cur.named['cursor']!,
                    if (cur.named['opaque'] != null)
                      'opaque': cur.named['opaque']!
                    else if (peeled.named['opaque'] != null)
                      'opaque': peeled.named['opaque']!,
                    if (cur.named['onEnter'] != null)
                      'onEnter': cur.named['onEnter']!
                    else if (peeled.named['onEnter'] != null)
                      'onEnter': peeled.named['onEnter']!,
                    if (cur.named['onExit'] != null)
                      'onExit': cur.named['onExit']!
                    else if (peeled.named['onExit'] != null)
                      'onExit': peeled.named['onExit']!,
                    if (cur.named['onHover'] != null)
                      'onHover': cur.named['onHover']!
                    else if (peeled.named['onHover'] != null)
                      'onHover': peeled.named['onHover']!,
                    if (peeled.named['child'] != null) 'child': peeled.named['child']!,
                  };
                  cur = Call('MouseRegion', named: merged, ctorConst: cur.ctorConst && peeled.ctorConst)
                    ..why = cur.why ?? peeled.why;
                }
              }
              // 2b) Collapse redundant nested IntrinsicWidth/IntrinsicHeight wrappers,
              // redundant IntrinsicWidth around naturally content-wide Text, and
              // redundant IntrinsicWidth/IntrinsicHeight around fixed finite-size
              // SvgPicture.string (directly or through pure RenderProxyBox wrappers).
              if ((cur.name == 'IntrinsicWidth' || cur.name == 'IntrinsicHeight') &&
                  cur.pos.isEmpty &&
                  cur.named['key'] == null &&
                  cur.named.keys.every((k) => k == 'child') &&
                  peeled is Call &&
                  peeled.named['key'] == null) {
                if (peeled.name == cur.name && peeled.pos.isEmpty && peeled.named.keys.every((k) => k == 'child')) {
                  return peeled;
                }
                if (cur.name == 'IntrinsicWidth' &&
                    (peeled.name == 'Text' || peeled.name == 'Text.rich') &&
                    (peeled.named['softWrap'] == null || peeled.named['softWrap']!.render(true) == 'true')) {
                  return peeled;
                }
                if (_isFixedSizeSvgThroughProxy(peeled)) {
                  return peeled;
                }
              }
              // 2c) Fuse redundant back-to-back ClipRect / ClipRRect wrappers
              // (when no custom clipper is attached).
              if ((cur.name == 'ClipRect' || cur.name == 'ClipRRect') &&
                  cur.pos.isEmpty &&
                  cur.named['clipper'] == null &&
                  peeled is Call &&
                  peeled.pos.isEmpty &&
                  peeled.named['key'] == null &&
                  peeled.named['clipper'] == null &&
                  (peeled.name == 'ClipRect' || peeled.name == 'ClipRRect')) {
                if (cur.name == 'ClipRect' && cur.named['key'] == null && _isUnconditionalClip(peeled)) {
                  return peeled;
                }
                if (peeled.name == 'ClipRect' && peeled.named['child'] != null && _isUnconditionalClip(cur)) {
                  cur = Call(cur.name, named: {...cur.named, 'child': peeled.named['child']!}, ctorConst: cur.ctorConst)
                    ..why = cur.why ?? peeled.why;
                }
              }
              // 2d) Collapse `SizedBox(width: W, height: H, child: ClipRect(child: Container(width: W, height: H, ..., child: ClipRect/ClipRRect(...))))`
              // when the outer box has identical fixed dimensions and no extra paint/key.
              if (cur.name == 'SizedBox' &&
                  cur.pos.isEmpty &&
                  cur.named['key'] == null &&
                  cur.named['width'] != null &&
                  cur.named['height'] != null &&
                  cur.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child') &&
                  peeled is Call &&
                  peeled.name == 'ClipRect' &&
                  peeled.pos.isEmpty &&
                  peeled.named['key'] == null &&
                  peeled.named['clipper'] == null &&
                  peeled.named['child'] != null) {
                var box2 = peeled.named['child']!;
                while (box2 is Ref && box2.call == null) {
                  box2 = box2.body;
                }
                if (box2 is Call &&
                    box2.name == 'Container' &&
                    box2.pos.isEmpty &&
                    box2.named['margin'] == null &&
                    box2.named['transform'] == null &&
                    box2.named['width'] != null &&
                    box2.named['height'] != null &&
                    _same(cur.named['width']!, box2.named['width']!) &&
                    _same(cur.named['height']!, box2.named['height']!)) {
                  // Read-only probe through extracted Refs and DefaultTextStyle wrappers
                  // to detect when the Container's body already starts with a ClipRect/ClipRRect.
                  var innerClip = box2.named['child'];
                  for (var hops = 0; hops < 4; hops++) {
                    if (innerClip is Ref) {
                      innerClip = innerClip.body;
                    } else if (innerClip is Call &&
                        (innerClip.name == 'DefaultTextStyle' || innerClip.name == 'DefaultTextStyle.merge') &&
                        innerClip.named['child'] != null) {
                      innerClip = innerClip.named['child'];
                    } else {
                      break;
                    }
                  }
                  if (innerClip is Call &&
                      (innerClip.name == 'ClipRect' || innerClip.name == 'ClipRRect') &&
                      innerClip.named['clipper'] == null &&
                      _isUnconditionalClip(innerClip)) {
                    return box2;
                  }
                }
              }
              // 2e) Collapse duplicate nested ColoredBox(C) -> ColoredBox(C) and
              // ColoredBox(C) -> ClipRect -> ColoredBox(C) chains (pure proxy boxes
              // sharing identical layout bounds).
              if (cur.name == 'ColoredBox' &&
                  cur.pos.isEmpty &&
                  cur.named['key'] == null &&
                  cur.named['color'] != null &&
                  cur.named.keys.every((k) => k == 'color' || k == 'child') &&
                  peeled is Call &&
                  peeled.pos.isEmpty &&
                  peeled.named['key'] == null) {
                if (peeled.name == 'ColoredBox' &&
                    peeled.named['color'] != null &&
                    _same(cur.named['color']!, peeled.named['color']!) &&
                    peeled.named['child'] != null) {
                  cur = Call(
                    'ColoredBox',
                    named: {'color': cur.named['color']!, 'child': peeled.named['child']!},
                    ctorConst: cur.ctorConst,
                  )..why = cur.why ?? peeled.why;
                } else if (peeled.name == 'ClipRect' &&
                    peeled.named['clipper'] == null &&
                    peeled.named['child'] != null) {
                  var innerBox = peeled.named['child']!;
                  while (innerBox is Ref && innerBox.call == null) {
                    innerBox = innerBox.body;
                  }
                  if (innerBox is Call &&
                      innerBox.name == 'ColoredBox' &&
                      innerBox.pos.isEmpty &&
                      innerBox.named['key'] == null &&
                      innerBox.named['color'] != null &&
                      _same(cur.named['color']!, innerBox.named['color']!) &&
                      innerBox.named['child'] != null) {
                    var innerClip = innerBox.named['child']!;
                    while (innerClip is Ref && innerClip.call == null) {
                      innerClip = innerClip.body;
                    }
                    final nextChild =
                        (innerClip is Call &&
                            (innerClip.name == 'ClipRect' || innerClip.name == 'ClipRRect') &&
                            innerClip.pos.isEmpty &&
                            innerClip.named['key'] == null &&
                            innerClip.named['clipper'] == null &&
                            _isUnconditionalClip(innerClip))
                        ? innerClip
                        : Call(
                            'ClipRect',
                            named: {...peeled.named, 'child': innerBox.named['child']!},
                            ctorConst: peeled.ctorConst,
                          );
                    cur = Call(
                      'ColoredBox',
                      named: {'color': cur.named['color']!, 'child': nextChild},
                      ctorConst: cur.ctorConst,
                    )..why = cur.why ?? peeled.why;
                  }
                }
              }
              // 2f) Normalize `Padding(padding: Sel(f, p, zero), child: Sel(f, a, SizedBox(height: H, child: b)))`
              // into `Container(height: Sel(f, null, H), padding: Sel(f, p, zero), child: Sel(f, a, b))`
              // so `<details open>` matches `<details>` identically.
              if (cur.name == 'Padding' &&
                  cur.pos.isEmpty &&
                  cur.named['key'] == null &&
                  cur.named['padding'] is Sel &&
                  peeled is Sel) {
                final pSel = cur.named['padding']! as Sel;
                final cSel = peeled;
                if (pSel.renames.isEmpty &&
                    cSel.renames.isEmpty &&
                    pSel.flag.render(false) == cSel.flag.render(false)) {
                  bool isZeroInsets(X v) => v is Lit && v.code == 'EdgeInsets.zero';
                  (X height, X inner)? heightOnlyBox(X v) {
                    var n = v;
                    while (n is Ref && n.call == null) {
                      n = n.body;
                    }
                    if (n is Call &&
                        n.name == 'SizedBox' &&
                        n.pos.isEmpty &&
                        n.named['key'] == null &&
                        n.named['width'] == null &&
                        n.named['height'] != null &&
                        n.named['child'] != null &&
                        n.named.keys.every((k) => k == 'height' || k == 'child')) {
                      return (n.named['height']!, n.named['child']!);
                    }
                    return null;
                  }

                  if (isZeroInsets(pSel.off)) {
                    if (heightOnlyBox(cSel.off) case (final hOff, final innerOff)?) {
                      cur = Call(
                        'Container',
                        named: {
                          'height': Sel('', pSel.flag, const Lit('null'), hOff),
                          'padding': pSel,
                          'child': Sel('', cSel.flag, cSel.on, innerOff),
                        },
                        ctorConst: false,
                      )..why = cur.why;
                    }
                  } else if (isZeroInsets(pSel.on)) {
                    if (heightOnlyBox(cSel.on) case (final hOn, final innerOn)?) {
                      cur = Call(
                        'Container',
                        named: {
                          'height': Sel('', pSel.flag, hOn, const Lit('null')),
                          'padding': pSel,
                          'child': Sel('', cSel.flag, innerOn, cSel.off),
                        },
                        ctorConst: false,
                      )..why = cur.why;
                    }
                  }
                }
              }
              // 3) Bottom-up Container fusion.
              for (var step = 0; step < 3; step++) {
                final next = _fuseContainer(cur, peelInlineRefs: true);
                if (identical(next, cur)) break;
                cur = next;
              }
            }
          }
          return cur;
        case MapX m:
          var diff = false;
          final items = [
            for (final i in m.items)
              () {
                final ni = walk(i, activeListenables);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? MapX(m.keys, items) : m;
        case TypedListX tl:
          var diff = false;
          final items = [
            for (final i in tl.items)
              () {
                final ni = walk(i, activeListenables);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? TypedListX(tl.elementType, items) : tl;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = walk(i, activeListenables);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? ListX(items) : l;
        case Named nm:
          final ni = walk(nm.inner, activeListenables);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = walk(f.body, const {});
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target, activeListenables);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = walk(v, activeListenables);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = walk(c.item, activeListenables);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case ForX f:
          final nd = f.data == null ? null : walk(f.data!, activeListenables);
          final nb = walk(f.body, activeListenables);
          return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
        case Ref r:
          if (r.call == null) {
            r.body = walk(r.body, activeListenables);
          }
          return r;
        default:
          return x;
      }
    }

    if (_tree != null) _tree = walk(_tree!, const {});
    for (final d in _defs) {
      d.body = walk(d.body, const {});
    }
  }
}

/// What the merges leave longer than it need be: a scale the same on
/// both axes, under every state and band, is `scale:`.
const _infWidth = 1 << 30;

bool? _narrowDark(String test) {
  if (test.contains('||')) return null;
  for (final raw in test.split('&&')) {
    final p = raw.trim();
    if (p == 'context.isDark' || p == "context.isOn('scheme:dark')") return true;
    if (p == '!context.isDark' || p == "!context.isOn('scheme:dark')") return false;
  }
  return null;
}

(int, int)? _narrowWidth(String test, int lo, int hi) {
  if (test.contains('||')) return null;
  final parts = test.split('&&').map((s) => s.trim()).toList();
  var nLo = lo, nHi = hi;
  var matched = false;
  final ge = RegExp('^${RegExp.escape(viewportWidth)}\\s*>=\\s*(\\d+)\$');
  final lt = RegExp('^${RegExp.escape(viewportWidth)}\\s*<\\s*(\\d+)\$');
  for (final p in parts) {
    if (ge.firstMatch(p) case final m?) {
      nLo = math.max(nLo, int.parse(m[1]!));
      matched = true;
    } else if (lt.firstMatch(p) case final m?) {
      nHi = math.min(nHi, int.parse(m[1]!));
      matched = true;
    }
  }
  return matched ? (nLo, nHi) : null;
}

bool _sameQuad((double, double, double, double) a, (double, double, double, double) b) =>
    (a.$1 - b.$1).abs() < 1e-9 &&
    (a.$2 - b.$2).abs() < 1e-9 &&
    (a.$3 - b.$3).abs() < 1e-9 &&
    (a.$4 - b.$4).abs() < 1e-9;

(double, double, double, double)? _allSameQuad(Iterable<X?> xs) {
  (double, double, double, double)? first;
  for (final x in xs) {
    final q = _staticBorderWidths(x);
    if (q == null) return null;
    if (first == null) {
      first = q;
    } else if (!_sameQuad(first, q)) {
      return null;
    }
  }
  return first;
}

Iterable<X>? _stateValues(Call c) {
  if (c.pos.isEmpty || c.pos.last is! MapX) return null;
  final items = (c.pos.last as MapX).items;
  if (c.name == 'context.state') {
    if (c.pos.length == 1) return items;
    if (c.pos.length == 2) return [c.pos[0], ...items];
  } else if (c.name == 'context.stateOf') {
    if (c.pos.length == 2) return items;
    if (c.pos.length == 3) return [c.pos[1], ...items];
  }
  return null;
}

double? _staticBorderSideWidth(X? x) {
  if (x == null) return 0.0;
  if (x is Tok) return _staticBorderSideWidth(x.value);
  if (x is Lit && (x.code == 'BorderSide.none' || x.code == 'null')) return 0.0;
  if (x is Call && x.name == 'BorderSide' && x.pos.isEmpty) {
    if (!x.named.keys.every((k) => k == 'color' || k == 'width')) return null;
    if (!x.named.containsKey('width')) return 1.0;
    return Emitter._staticNum(x.named['width']);
  }
  if (x is Call && x.name == darkScheme && x.pos.length == 2) {
    final a = _staticBorderSideWidth(x.pos[0]), b = _staticBorderSideWidth(x.pos[1]);
    return a != null && b != null && (a - b).abs() < 1e-9 ? a : null;
  }
  if (x is Call && (x.name == 'context.state' || x.name == 'context.stateOf')) {
    final vals = _stateValues(x);
    if (vals == null || vals.isEmpty) return null;
    double? first;
    for (final v in vals) {
      final w = _staticBorderSideWidth(v);
      if (w == null) return null;
      if (first == null) {
        first = w;
      } else if ((w - first).abs() >= 1e-9) {
        return null;
      }
    }
    return first;
  }
  return null;
}

(double, double, double, double)? _staticBorderExpr(X? x) {
  if (x == null) return (0.0, 0.0, 0.0, 0.0);
  if (x is Tok) return _staticBorderExpr(x.value);
  if (x is Lit && x.code == 'null') return (0.0, 0.0, 0.0, 0.0);
  if (x is Call) {
    if ((x.name == 'Border.fromBorderSide' || x.name == 'DashedBorder.fromBorderSide') &&
        x.pos.length == 1 &&
        x.named.isEmpty) {
      final w = _staticBorderSideWidth(x.pos.single);
      return w == null ? null : (w, w, w, w);
    }
    if (x.name == 'Border.all' && x.pos.isEmpty && x.named.keys.every((k) => k == 'color' || k == 'width')) {
      final w = x.named.containsKey('width') ? Emitter._staticNum(x.named['width']) : 1.0;
      return w == null ? null : (w, w, w, w);
    }
    if ((x.name == 'Border' || x.name == 'DashedBorder') &&
        x.pos.isEmpty &&
        x.named.keys.every((k) => k == 'left' || k == 'top' || k == 'right' || k == 'bottom')) {
      final l = _staticBorderSideWidth(x.named['left']);
      final t = _staticBorderSideWidth(x.named['top']);
      final r = _staticBorderSideWidth(x.named['right']);
      final b = _staticBorderSideWidth(x.named['bottom']);
      if (l == null || t == null || r == null || b == null) return null;
      return (l, t, r, b);
    }
    if (x.name == darkScheme && x.pos.length == 2) {
      final a = _staticBorderExpr(x.pos[0]), b = _staticBorderExpr(x.pos[1]);
      return a != null && b != null && _sameQuad(a, b) ? a : null;
    }
    if (x.name == 'context.state' || x.name == 'context.stateOf') {
      final vals = _stateValues(x);
      if (vals == null || vals.isEmpty) return null;
      (double, double, double, double)? first;
      for (final v in vals) {
        final q = _staticBorderExpr(v);
        if (q == null) return null;
        if (first == null) {
          first = q;
        } else if (!_sameQuad(q, first)) {
          return null;
        }
      }
      return first;
    }
  }
  return null;
}

/// Exact static `(left, top, right, bottom)` border widths of a [Decoration]
/// expression when every state/scheme/band branch has the same constant
/// standard [Border] dimensions (or `(0, 0, 0, 0)` when borderless), or null
/// when border widths are unknown or vary across branches.
X? _staticBoxDecorationRadius(X? x) => switch (x) {
  Tok t => _staticBoxDecorationRadius(t.value),
  Call c when c.name == 'BoxDecoration' && c.named['shape'] == null => c.named['borderRadius'],
  _ => null,
};

bool _isPlainRectDecoration(X? x) => switch (x) {
  Tok t => _isPlainRectDecoration(t.value),
  Call c when c.name == 'BoxDecoration' => c.named['shape'] == null && c.named['borderRadius'] == null,
  _ => false,
};

bool _containsBackdropFilter(X? x) {
  if (x == null) return false;
  var found = false;
  final seen = Set<X>.identity();
  void walk(X cur) {
    if (found || !seen.add(cur)) return;
    if (cur is Ref) {
      if (cur.call == null) walk(cur.body);
      return;
    }
    if (cur is Call && (cur.name == 'BackdropFilter' || cur.name == 'ClippedBackdropBlur')) {
      found = true;
      return;
    }
    cur.visitChildren(walk);
  }

  walk(x);
  return found;
}

final _borderWidthCache = Expando<((double, double, double, double)?,)>();

(double, double, double, double)? _staticBorderWidths(X? x) {
  if (x == null) return (0.0, 0.0, 0.0, 0.0);
  if (x is Lit) return x.code == 'null' ? (0.0, 0.0, 0.0, 0.0) : null;
  if (_borderWidthCache[x] case final hit?) return hit.$1;
  final res = switch (x) {
    Tok t => _staticBorderWidths(t.value),
    Call c when c.name == 'BoxDecoration' => _staticBorderExpr(c.named['border']),
    Call c when c.name == darkScheme && c.pos.length == 2 => _allSameQuad(c.pos),
    Call c when c.name == 'context.state' || c.name == 'context.stateOf' => () {
      final vals = _stateValues(c);
      return vals == null || vals.isEmpty ? null : _allSameQuad(vals);
    }(),
    Pick p when p.runs.isNotEmpty => _allSameQuad([for (final r in p.runs) r.$2]),
    Sel s => _allSameQuad([s.on, s.off]),
    _ => null,
  };
  _borderWidthCache[x] = (res,);
  return res;
}

(double, double, double, double)? _staticEdgeInsets(X? x) {
  if (x == null) return null;
  if (x is Tok) return _staticEdgeInsets(x.value);
  if (x is Lit && x.code == 'EdgeInsets.zero') return (0.0, 0.0, 0.0, 0.0);
  if (x is! Call) return null;
  if (x.name == 'EdgeInsets.all' && x.pos.length == 1 && x.named.isEmpty) {
    final v = Emitter._staticNum(x.pos.single);
    return v == null ? null : (v, v, v, v);
  }
  if (x.name == 'EdgeInsets.symmetric' &&
      x.pos.isEmpty &&
      x.named.keys.every((k) => k == 'horizontal' || k == 'vertical')) {
    final h = x.named.containsKey('horizontal') ? Emitter._staticNum(x.named['horizontal']) : 0.0;
    final v = x.named.containsKey('vertical') ? Emitter._staticNum(x.named['vertical']) : 0.0;
    return h == null || v == null ? null : (h, v, h, v);
  }
  if (x.name == 'EdgeInsets.only' &&
      x.pos.isEmpty &&
      x.named.keys.every((k) => k == 'left' || k == 'top' || k == 'right' || k == 'bottom')) {
    final l = x.named.containsKey('left') ? Emitter._staticNum(x.named['left']) : 0.0;
    final t = x.named.containsKey('top') ? Emitter._staticNum(x.named['top']) : 0.0;
    final r = x.named.containsKey('right') ? Emitter._staticNum(x.named['right']) : 0.0;
    final b = x.named.containsKey('bottom') ? Emitter._staticNum(x.named['bottom']) : 0.0;
    return l == null || t == null || r == null || b == null ? null : (l, t, r, b);
  }
  if (x.name == 'EdgeInsets.fromLTRB' && x.pos.length == 4 && x.named.isEmpty) {
    final l = Emitter._staticNum(x.pos[0]);
    final t = Emitter._staticNum(x.pos[1]);
    final r = Emitter._staticNum(x.pos[2]);
    final b = Emitter._staticNum(x.pos[3]);
    return l == null || t == null || r == null || b == null ? null : (l, t, r, b);
  }
  return null;
}

/// The `Decoration.padding` a [Container] adds around its child for
/// [decoration]: the `(left, top, right, bottom)` border widths every arm
/// has in common, or null where they differ or cannot be read.
(double, double, double, double)? _decorationInsets(X decoration) {
  const none = (0.0, 0.0, 0.0, 0.0);
  // A decoration of css_box's own has no border, so no padding.
  const borderless = {'OuterShadow', 'InnerShadow', 'GradientBand'};
  (double, double, double, double)? common(Iterable<X> arms) {
    (double, double, double, double)? first;
    for (final arm in arms) {
      final q = _decorationInsets(arm);
      if (q == null || (first != null && !_sameQuad(first, q))) return null;
      first ??= q;
    }
    return first;
  }

  return switch (decoration) {
    Tok t => _decorationInsets(t.value),
    Sel s => common([s.on, s.off]),
    Pick p => common([for (final (_, v) in p.runs) v]),
    Call c when borderless.contains(c.name) => none,
    Call c when c.name == darkScheme => common(c.pos),
    Call c when c.name == 'context.state' || c.name == 'context.stateOf' => switch (_stateValues(c)) {
      final vals? => common(vals),
      null => null,
    },
    _ => _staticBorderWidths(decoration),
  };
}

({X alignment, X child})? _plainAlign(X? x) {
  if (x is! Call || x.pos.isNotEmpty) return null;
  if (x.named['key'] != null || x.named['widthFactor'] != null || x.named['heightFactor'] != null) return null;
  final child = x.named['child'];
  if (child == null) return null;
  if (x.name == 'Center' && x.named.keys.every((k) => k == 'child')) {
    return (alignment: const Lit('Alignment.center'), child: child);
  }
  if (x.name == 'Align' && x.named.keys.every((k) => k == 'alignment' || k == 'child')) {
    return (alignment: x.named['alignment'] ?? const Lit('Alignment.center'), child: child);
  }
  return null;
}

Call? _plainPadding(X? x) {
  if (x is! Call || x.name != 'Padding' || x.pos.isNotEmpty) return null;
  if (x.named['key'] != null) return null;
  if (!x.named.keys.every((k) => k == 'padding' || k == 'child')) return null;
  return x.named['child'] != null ? x : null;
}

bool _isZeroOffset(X? x) => switch (x) {
  Lit l when l.code == 'Offset.zero' => true,
  Call c when c.name == 'Offset' && c.pos.length == 2 && c.named.isEmpty =>
    Emitter._staticNum(c.pos[0]) == 0.0 && Emitter._staticNum(c.pos[1]) == 0.0,
  Tok t => _isZeroOffset(t.value),
  _ => false,
};

final _simpleFlagPathRx = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*$');

Set<String> _fnParamIdentifiers(String raw) {
  final out = <String>{};
  for (final m in RegExp(r'\b([A-Za-z_][A-Za-z0-9_]*)\b').allMatches(raw)) {
    final id = m[1]!;
    if (id == 'required' || id == 'final' || id == 'const' || id == 'var' || id == 'this' || id == 'super') {
      continue;
    }
    if (id.startsWith('_') || (id.codeUnitAt(0) >= 97 && id.codeUnitAt(0) <= 122)) {
      out.add(id);
    }
  }
  return out;
}

bool _atomShadowedOrPrivate(String atom, Set<String> shadowed, {required bool inClosure}) {
  if (_simpleFlagPathRx.hasMatch(atom)) {
    final root = atom.split('.').first;
    return shadowed.contains(root) || (inClosure && root.startsWith('_'));
  }
  final refs = dartCodeReferencedIdentifiers(atom);
  return refs.any((r) => shadowed.contains(r) || (inClosure && r.startsWith('_')));
}

Map<String, bool> _filterKnownFlags(Map<String, bool> known, Set<String> shadowed, {required bool inClosure}) {
  if (known.isEmpty) return known;
  final out = <String, bool>{};
  for (final e in known.entries) {
    if (!_atomShadowedOrPrivate(e.key, shadowed, inClosure: inClosure)) {
      out[e.key] = e.value;
    }
  }
  return out;
}

({bool? constVal, String? atom, bool valWhenTrue})? _classifyPureBoolFlag(
  X flag,
  Map<X, X> subst,
  Set<X> silent,
  Map<String, String> owners,
  Set<String> shadowed, {
  bool inClosure = false,
}) {
  final prevSubst = X.subst, prevSilent = X.silent, prevOwners = X.owners;
  X.subst = subst;
  X.silent = silent;
  X.owners = owners;
  final String raw;
  try {
    raw = flag.render(false).trim();
  } finally {
    X.subst = prevSubst;
    X.silent = prevSilent;
    X.owners = prevOwners;
  }
  final code = raw.startsWith('(') ? stripOuterDartParens(raw).trim() : raw;
  if (code == 'true') return (constVal: true, atom: null, valWhenTrue: true);
  if (code == 'false') return (constVal: false, atom: null, valWhenTrue: false);
  final negated = code.startsWith('!');
  final coreRaw = negated ? code.substring(1).trim() : code;
  final core = coreRaw.startsWith('(') ? stripOuterDartParens(coreRaw).trim() : coreRaw;
  if (_simpleFlagPathRx.hasMatch(core)) {
    final root = core.split('.').first;
    if (shadowed.contains(root)) return null;
    if (inClosure && root.startsWith('_')) return null;
    return (constVal: null, atom: core, valWhenTrue: !negated);
  }
  if (isPureDartBoolExpr(code)) {
    if (_atomShadowedOrPrivate(code, shadowed, inClosure: inClosure)) return null;
    if (code.startsWith('!')) {
      final negRaw = negateDartBoolExpr(code).trim();
      final neg = negRaw.startsWith('(') ? stripOuterDartParens(negRaw).trim() : negRaw;
      if (!neg.startsWith('!')) return (constVal: null, atom: neg, valWhenTrue: false);
    }
    return (constVal: null, atom: code, valWhenTrue: true);
  }
  return null;
}

bool? _evalKnownBoolFlag(({bool? constVal, String? atom, bool valWhenTrue})? info, Map<String, bool> known) {
  if (info == null) return null;
  if (info.constVal != null) return info.constVal;
  final atom = info.atom;
  if (atom == null) return null;
  final knownVal = known[atom];
  if (knownVal == null) return null;
  return info.valWhenTrue ? knownVal : !knownVal;
}

Map<String, String> _defParamPathTypes(_Def? def) {
  if (def == null) return const {};
  final out = <String, String>{};
  for (final (pName, pType) in def.params) {
    if (def.recordFields[pName] case final fields?) {
      for (final (fName, fType, _) in fields) {
        if (def.recordFields[fName] case final nested?) {
          for (final (nfName, nfType, _) in nested) {
            out['$pName.$fName.$nfName'] = nfType;
          }
        } else {
          out['$pName.$fName'] = fType;
        }
      }
    } else {
      out[pName] = pType;
    }
  }
  return out;
}

bool _isProvablyNonNullExpr(X x, Map<X, X> ownerSubst, Map<String, String> ownerTypes, {bool checkSubst = true}) {
  if (checkSubst && ownerSubst.containsKey(x)) {
    return _isProvablyNonNullExpr(ownerSubst[x]!, ownerSubst, ownerTypes, checkSubst: false);
  }
  return switch (x) {
    Lit l => () {
      final c = l.code.trim();
      if (c.isEmpty || c == 'null') return false;
      if (c.startsWith("'") || c.startsWith('"') || c.startsWith("r'") || c.startsWith('r"')) return true;
      if (c == 'true' || c == 'false' || num.tryParse(c) != null) return true;
      if (ownerTypes.containsKey(c)) return !ownerTypes[c]!.endsWith('?');
      if (c.contains('?') || RegExp(r'\bnull\b').hasMatch(c)) return false;
      return true;
    }(),
    Param p => ownerTypes[p.name] != null && !ownerTypes[p.name]!.endsWith('?'),
    Then t =>
      t.suffix == '!' ||
          (!t.suffix.startsWith('?') &&
              _isProvablyNonNullExpr(t.target, ownerSubst, ownerTypes, checkSubst: checkSubst)),
    Sel s =>
      _isProvablyNonNullExpr(s.on, ownerSubst, ownerTypes, checkSubst: checkSubst) &&
          _isProvablyNonNullExpr(s.off, ownerSubst, ownerTypes, checkSubst: checkSubst),
    Pick p =>
      p.runs.isNotEmpty &&
          p.runs.every((r) => _isProvablyNonNullExpr(r.$2, ownerSubst, ownerTypes, checkSubst: checkSubst)),
    Tok t => _isProvablyNonNullExpr(t.value, ownerSubst, ownerTypes, checkSubst: false),
    Named nm => _isProvablyNonNullExpr(nm.inner, ownerSubst, ownerTypes, checkSubst: checkSubst),
    Ref r => _isProvablyNonNullExpr(r.call ?? r.body, ownerSubst, ownerTypes, checkSubst: checkSubst),
    ListX _ || RecordX _ || Fn _ || Tap _ => true,
    Call c when c.name == darkScheme =>
      c.pos.length >= 2 &&
          _isProvablyNonNullExpr(c.pos[0], ownerSubst, ownerTypes, checkSubst: checkSubst) &&
          _isProvablyNonNullExpr(c.pos[1], ownerSubst, ownerTypes, checkSubst: checkSubst),
    Call c when c.name == paletteColorCall =>
      c.pos.length >= 3 &&
          _isProvablyNonNullExpr(c.pos[1], ownerSubst, ownerTypes, checkSubst: checkSubst) &&
          _isProvablyNonNullExpr(c.pos[2], ownerSubst, ownerTypes, checkSubst: checkSubst),
    Call c when c.name.isEmpty && c.pos.length == 1 => _isProvablyNonNullExpr(
      c.pos.single,
      ownerSubst,
      ownerTypes,
      checkSubst: checkSubst,
    ),
    Call c => () {
      final head = c.name.split('.').first;
      return (head.isNotEmpty && head.codeUnitAt(0) >= 65 && head.codeUnitAt(0) <= 90) ||
          c.name == 'pictures' ||
          c.name.startsWith('math.');
    }(),
    _ => false,
  };
}

X _simplifySelArgWithKnown(
  X expr,
  Map<String, bool> known,
  Map<X, X> ownerSubst,
  Set<X> ownerSilent,
  Map<String, String> ownerOwners,
  Set<String> shadowed, {
  bool inClosure = false,
}) {
  if (ownerSubst.containsKey(expr)) return expr;
  if (expr is Sel && expr.renames.isEmpty) {
    final info = _classifyPureBoolFlag(expr.flag, ownerSubst, ownerSilent, ownerOwners, shadowed, inClosure: inClosure);
    final ev = _evalKnownBoolFlag(info, known);
    if (ev == true) {
      return _simplifySelArgWithKnown(
        expr.on,
        known,
        ownerSubst,
        ownerSilent,
        ownerOwners,
        shadowed,
        inClosure: inClosure,
      );
    }
    if (ev == false) {
      return _simplifySelArgWithKnown(
        expr.off,
        known,
        ownerSubst,
        ownerSilent,
        ownerOwners,
        shadowed,
        inClosure: inClosure,
      );
    }
    final nextOnKnown = info?.atom == null ? known : {...known, info!.atom!: info.valWhenTrue};
    final nextOffKnown = info?.atom == null ? known : {...known, info!.atom!: !info.valWhenTrue};
    final no = _simplifySelArgWithKnown(
      expr.on,
      nextOnKnown,
      ownerSubst,
      ownerSilent,
      ownerOwners,
      shadowed,
      inClosure: inClosure,
    );
    final noff = _simplifySelArgWithKnown(
      expr.off,
      nextOffKnown,
      ownerSubst,
      ownerSilent,
      ownerOwners,
      shadowed,
      inClosure: inClosure,
    );
    if (identical(no, expr.on) && identical(noff, expr.off)) return expr;
    return Sel(expr.attr, expr.flag, no, noff, renames: expr.renames, otherOn: expr.otherOn);
  }
  return expr;
}
