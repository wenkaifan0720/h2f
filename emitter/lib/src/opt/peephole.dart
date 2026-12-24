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

  /// [kept] are what a widget's parameters stand for, by identity: none is
  /// opened, or what the parameter gives would be lost with it.
  Call _fuseContainer(Call c, {bool peelInlineRefs = false, Set<X> kept = const {}}) {
    if (options.referenceOnly || c.pos.isNotEmpty) return c;
    // Peel through an internal un-extracted `...Body` Ref sitting between
    // `_decorated` and `_pad` (emitter.dart:1275), or any inline (un-extracted)
    // Ref during the final post-extraction sweep.
    X? peel(X? x) {
      var cur = x;
      while (cur is Ref &&
          !kept.contains(cur) &&
          ((peelInlineRefs && cur.call == null) || (!cur.forced && !cur.extractable))) {
        cur = cur.body;
      }
      return cur;
    }

    final inner = peel(c.named['child']);
    if (inner is! Call || kept.contains(inner) || inner.named['key'] != null) return c;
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
    if (c.name == 'Padding' &&
        c.named['padding'] != null &&
        c.named.keys.every((k) => k == 'padding' || k == 'child' || k == 'key')) {
      // Fuse `Padding(padding: M, child: Container(...))` into `Container(margin: M, ...)`
      // when `Container` has no existing `margin` (strictly preserving `kept` subst keys!).
      if (inner.name == 'Container' &&
          inner.named['margin'] == null &&
          inner.named['transform'] == null) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'margin': c.named['padding']!,
            ...inner.named,
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      // Fuse `Padding(padding: M, child: DecoratedBox(decoration: D, child: Padding(padding: P, child: X)))`
      // directly into `Container(margin: M, padding: P', decoration: D, child: X)`!
      if (inner.name == 'DecoratedBox' &&
          inner.named['position'] == null &&
          inner.named.keys.every((k) => k == 'decoration' || k == 'child')) {
        final fusedDec = _fuseContainer(inner, peelInlineRefs: peelInlineRefs, kept: kept);
        if (!identical(fusedDec, inner) && fusedDec.name == 'Container' && fusedDec.named['margin'] == null) {
          return Call(
            'Container',
            named: {
              if (key != null) 'key': key,
              'margin': c.named['padding']!,
              ...fusedDec.named,
            },
            ctorConst: false,
          )..why = c.why ?? fusedDec.why;
        }
      }
    }
    if (c.name == 'Container' &&
        c.named['padding'] == null &&
        c.named['alignment'] == null &&
        c.named['clipBehavior'] == null &&
        c.named['transform'] == null &&
        (c.named['decoration'] != null || c.named['color'] != null) &&
        (c.named['decoration'] == null || !kept.contains(c.named['decoration']))) {
      final bw = c.named['decoration'] == null ? (0.0, 0.0, 0.0, 0.0) : _staticBorderWidths(c.named['decoration']);
      if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
        if (_plainPadding(inner) case final pad?) {
          final child = pad.named['child']!;
          final peeledChild = peel(child);
          final align = (peeledChild != null && !kept.contains(child) && !kept.contains(peeledChild))
              ? _plainAlign(peeledChild)
              : null;
          return Call(
            'Container',
            named: {
              for (final e in c.named.entries)
                if (e.key != 'child') e.key: e.value,
              if (align != null) 'alignment': align.alignment,
              'padding': pad.named['padding']!,
              'child': align != null ? align.child : child,
            },
            ctorConst: false,
          )..why = c.why;
        }
        if (_plainAlign(inner) case final align?) {
          return Call(
            'Container',
            named: {
              for (final e in c.named.entries)
                if (e.key != 'child') e.key: e.value,
              'alignment': align.alignment,
              'child': align.child,
            },
            ctorConst: false,
          )..why = c.why;
        }
      }
    }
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
            final align = !kept.contains(child) ? _plainAlign(child) : null;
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
        } else if (!kept.contains(c.named['decoration']) && _plainPadding(inner) != null) {
          final borPad = _plainPadding(inner)!;
          if (kept.contains(borPad.named['padding'])) return c;
          // Flutter's Container automatically adds `decoration.padding` (the
          // border widths) on top of `Container.padding`, absorbing our
          // explicit `_pad(bor, ...)` or merged `_pad(bor + pad, ...)` wrapper.
          final sub = _subtractBorderFromInsets(borPad.named['padding'], bw);
          if (sub != null) {
            final (remPad, isZero) = sub;
            final afterBor = borPad.named['child']!;
            if (isZero && !kept.contains(afterBor)) {
              if (_plainPadding(afterBor) case final pad?) {
                final child = pad.named['child']!;
                final align = !kept.contains(child) ? _plainAlign(child) : null;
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
            if (isZero) {
              return Call(
                'Container',
                named: {if (key != null) 'key': key, 'decoration': c.named['decoration'], 'child': afterBor},
                ctorConst: false,
              )..why = c.why;
            }
            final align = !kept.contains(afterBor) ? _plainAlign(afterBor) : null;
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

  bool _hasProtectedNode(X? x, Set<X> protected) {
    if (x == null || protected.isEmpty) return false;
    if (protected.contains(x)) return true;
    var hit = false;
    void walk(X n) {
      if (hit) return;
      if (protected.contains(n)) {
        hit = true;
        return;
      }
      n.visitChildren(walk);
    }

    x.visitChildren(walk);
    return hit;
  }

  /// Strips constant no-op identity wrappers (e.g. `Transform.translate(0, 0)`,
  /// `Transform.scale(1)`, `Opacity(1)`, `Padding(EdgeInsets.zero)`, empty
  /// `SizedBox`/`DecoratedBox`/`ConstrainedBox`) in plain mode.
  X _pruneIdentity(Call c, {Set<X> protected = const {}}) {
    if (options.referenceOnly || protected.contains(c)) return c;
    if (c.name == 'Text') {
      final rawStyle = c.named['style'];
      if (!_hasProtectedNode(rawStyle, protected)) {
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
    }
    if (c.pos.isNotEmpty || c.named['key'] != null) return c;
    final child = c.named['child'];
    if (child == null) return c;
    switch (c.name) {
      case 'Transform.translate':
        if (c.named.keys.every((k) => k == 'offset' || k == 'child') &&
            !_hasProtectedNode(c.named['offset'], protected) &&
            _isZeroOffset(c.named['offset'])) {
          return child;
        }
      case 'Transform.scale':
        if (c.named.keys.every((k) => const {'scale', 'scaleX', 'scaleY', 'alignment', 'child'}.contains(k))) {
          final s = c.named['scale'], sx = c.named['scaleX'], sy = c.named['scaleY'];
          if (_hasProtectedNode(s, protected) || _hasProtectedNode(sx, protected) || _hasProtectedNode(sy, protected)) {
            return c;
          }
          final okS = s == null || _staticNum(s) == 1.0;
          final okX = sx == null || _staticNum(sx) == 1.0;
          final okY = sy == null || _staticNum(sy) == 1.0;
          if ((s != null || sx != null || sy != null) && okS && okX && okY) return child;
        }
      case 'Opacity':
        if (c.named.keys.every((k) => k == 'opacity' || k == 'child') &&
            !_hasProtectedNode(c.named['opacity'], protected) &&
            _staticNum(c.named['opacity']) == 1.0) {
          return child;
        }
      case 'Padding':
        if (c.named.keys.every((k) => k == 'padding' || k == 'child') &&
            !_hasProtectedNode(c.named['padding'], protected)) {
          final pe = _staticEdgeInsets(c.named['padding']);
          if (pe != null && _sameQuad(pe, (0.0, 0.0, 0.0, 0.0))) return child;
        }
      case 'SizedBox' || 'FlexCell' || 'TrackCell':
        if (c.named.keys.every((k) => k == 'child')) return child;
      case 'IntrinsicWidth' || 'IntrinsicHeight':
        if (c.named.keys.every((k) => k == 'child') &&
            child is Call &&
            !protected.contains(child) &&
            child.name == c.name &&
            child.pos.isEmpty &&
            child.named['key'] == null &&
            child.named.keys.every((k) => k == 'child')) {
          return child;
        }
      case 'DecoratedBox':
        if (c.named.keys.every((k) => k == 'decoration' || k == 'child') &&
            !_hasProtectedNode(c.named['decoration'], protected)) {
          final d = c.named['decoration'];
          final innerD = d is Tok ? d.value : d;
          if (innerD is Call && innerD.name == 'BoxDecoration' && innerD.pos.isEmpty && innerD.named.isEmpty) {
            return child;
          }
          if (innerD is Call &&
              innerD.name == 'LayeredDecoration' &&
              innerD.pos.length == 1 &&
              innerD.named.isEmpty &&
              innerD.pos.single is ListX) {
            final layers = (innerD.pos.single as ListX).items;
            if (layers.isEmpty) return child;
            if (layers.length == 1) {
              return _pruneIdentity(c.rebuild(named: {...c.named, 'decoration': layers.single}), protected: protected);
            }
          }
        }
      case 'ClipRect':
        if (c.named.keys.every((k) => k == 'child') &&
            child is Call &&
            !protected.contains(child) &&
            child.name == 'SingleChildScrollView' &&
            child.named['clipBehavior'] == null) {
          return child;
        }
      case 'ConstrainedBox':
        if (c.named.keys.every((k) => k == 'constraints' || k == 'child') &&
            !_hasProtectedNode(c.named['constraints'], protected) &&
            _isIdentityBoxConstraints(c.named['constraints'])) {
          return child;
        }
      case 'Container':
        if (c.named.keys.every((k) => k == 'child')) return child;
        if (c.named['constraints'] != null &&
            !_hasProtectedNode(c.named['constraints'], protected) &&
            _isIdentityBoxConstraints(c.named['constraints'])) {
          final nextNamed = {
            for (final e in c.named.entries)
              if (e.key != 'constraints') e.key: e.value,
          };
          if (nextNamed.keys.every((k) => k == 'child')) return child;
          return c.rebuild(named: nextNamed);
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
    var changed = false;
    X rewriteAll(X root, Map<X, X> subst) {
      bool usesBinder(X node, String binder) => _readsCode(
        node,
        RegExp('\\b${RegExp.escape(binder)}\\b').hasMatch,
        shadow: binder,
        subst: subst,
      );
      final memo = Map<X, X>.identity();
      X rewrite(X x) {
        // What a parameter stands for is found by identity.
        if (subst.containsKey(x)) return x;
        if (memo[x] case final hit?) return hit;
        final X out;
        switch (x) {
          case Ref(call: final call?):
            final next = rewrite(call);
            if (!identical(next, call) && next is Call) x.call = next;
            out = x;
          case ForX f:
            final nb = rewrite(f.body);
            final nd = f.data == null ? null : rewrite(f.data!);
            final rows = switch (nd) {
              TypedListX l => l.items.length,
              Lit l => dataByName[l.code]?.items.length,
              _ => null,
            };
            if (rows != null &&
                f.count == null &&
                f.countExpr == null &&
                !usesBinder(nb, f.binder) &&
                (f.indexBinder == null || !usesBinder(nb, f.indexBinder!))) {
              changed = true;
              out = ForX.repeat(rows, nb);
            } else {
              out = identical(nb, f.body) && identical(nd, f.data) ? f : f.withParts(nd, nb);
            }
          default:
            out = x.mapChildren(rewrite);
        }
        return memo[x] = out;
      }

      return rewrite(root);
    }

    _tree = rewriteAll(_tree!, const {});
    for (final d in _defs) {
      d.body = rewriteAll(d.body, d.subst);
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
  /// 2) Top-down propagation of provably opaque background color & same-bounds
  ///    rectangular clip status to strip duplicate `ColoredBox`/`ClipRect`.
  /// 3) Post-state `_pruneIdentity` (including default `BoxConstraints`, no-op
  ///    `Opacity(1)`, `Padding(zero)`, `Transform.translate(zero)`).
  /// 4) Collapses nested `DecoratedBox` chains (non-overlapping `BoxDecoration`
  ///    merge + `LayeredDecoration([d1, d2, ...])` + `DecoratedBox->Padding`).
  /// 5) Safe single-child `Stack`/`Row`/`Column`/`FlexLine` unwrapping and
  ///    `IntrinsicWidth/IntrinsicHeight -> Align(.topLeft) -> SvgPicture` cleanup.
  /// 6) Complementary responsive branch prefix/suffix factoring in `ListX`.
  /// 7) Bottom-up `Container` fusion peeling un-extracted inline `Ref`s while
  ///    preserving AST object identity for `subst`-keyed parameter nodes.
  void _fuseContainersFinal() {
    final protected = Set<X>.identity();
    final defsByName = <String, _Def>{};
    for (final d in _defs) {
      protected.addAll(d.subst.keys);
      defsByName[d.name] = d;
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

    bool isDefaultBgPosition(X? pos) =>
        pos == null || (pos is Lit && (pos.code == 'DecorationPosition.background' || pos.code == '.background'));

    bool isNonPositionedWidget(X item, {int depth = 0}) {
      if (depth > 4) return false;
      if (item is Cond || item is ForX || item is Pick || item is Sel) return false;
      var cur = item;
      while ((cur is Ref && cur.call == null) || cur is Named) {
        cur = cur is Ref ? cur.body : (cur as Named).inner;
      }
      if (cur is Ref && cur.call != null) {
        final def = defsByName[cur.call!.name];
        return def != null && isNonPositionedWidget(def.body, depth: depth + 1);
      }
      if (cur is Call) {
        if (defsByName[cur.name] case final def?) {
          return isNonPositionedWidget(def.body, depth: depth + 1);
        }
        if (const {
          'Positioned',
          'Positioned.fill',
          'Positioned.directional',
          'Positioned.fromRect',
          'Positioned.fromRelativeRect',
          'AnimatedPositioned',
          'PositionedDirectional',
        }.contains(cur.name)) {
          return false;
        }
        return true;
      }
      return false;
    }

    bool isFlexItemWrapper(X item, {int depth = 0}) {
      if (depth > 4) return true;
      var cur = item;
      while ((cur is Ref && cur.call == null) || cur is Named) {
        cur = cur is Ref ? cur.body : (cur as Named).inner;
      }
      if (cur is Ref && cur.call != null) {
        final def = defsByName[cur.call!.name];
        return def == null || isFlexItemWrapper(def.body, depth: depth + 1);
      }
      if (cur is Call) {
        if (defsByName[cur.name] case final def?) {
          return isFlexItemWrapper(def.body, depth: depth + 1);
        }
        return const {'Expanded', 'Flexible', 'FlexCell', 'Sticky', 'Lifted'}.contains(cur.name);
      }
      return true;
    }

    bool isBoundedNonExpandingChild(X item) {
      var cur = item;
      while ((cur is Ref && cur.call == null) || cur is Named) {
        cur = cur is Ref ? cur.body : (cur as Named).inner;
      }
      if (cur is! Call) return false;
      if (cur.name == 'SizedBox' || cur.name == 'Container') {
        final w = cur.named['width'];
        if (w != null && Emitter._staticNum(w) != null) return true;
      }
      if (cur.name == 'SvgPicture.string') {
        return Emitter._staticNum(cur.named['width']) != null && Emitter._staticNum(cur.named['height']) != null;
      }
      if (cur.name == 'IntrinsicWidth') return true;
      if ((cur.name == 'Text' || cur.name == 'Text.rich') && cur.named['softWrap']?.render(true) == 'false') {
        return true;
      }
      return false;
    }

    bool isFixedSizeChild(X item) {
      var cur = item;
      while ((cur is Ref && cur.call == null) || cur is Named) {
        cur = cur is Ref ? cur.body : (cur as Named).inner;
      }
      if (cur is! Call) return false;
      if (cur.name == 'SizedBox' || cur.name == 'Container' || cur.name == 'SvgPicture.string') {
        final w = Emitter._staticNum(cur.named['width']);
        final h = Emitter._staticNum(cur.named['height']);
        return w != null && w.isFinite && h != null && h.isFinite;
      }
      return false;
    }

    bool isLitOneOf(X? x, Set<String> vals) => x is Lit && vals.contains(x.code.trim());
    bool isNullOrFalse(X? x) => x == null || (x is Lit && x.code.trim() == 'false');

    // Merges two background `BoxDecoration`s into ONE stock `BoxDecoration`
    // when they have identical shape/borderRadius, disjoint paint keys, and
    // strictly increasing Flutter BoxDecoration paint order:
    //   1: boxShadow < 2: color/gradient (mutually exclusive!) < 3: image < 4: border.
    Call? tryMergeBoxDecorations(X rawOuter, X rawInner) {
      if (_hasProtectedNode(rawOuter, protected) || _hasProtectedNode(rawInner, protected)) return null;
      final dOuter = rawOuter is Tok ? rawOuter.value : rawOuter;
      final dInner = rawInner is Tok ? rawInner.value : rawInner;
      if (dOuter is! Call || dOuter.name != 'BoxDecoration' || dOuter.pos.isNotEmpty) return null;
      if (dInner is! Call || dInner.name != 'BoxDecoration' || dInner.pos.isNotEmpty) return null;
      if (dOuter.named['backgroundBlendMode'] != null || dInner.named['backgroundBlendMode'] != null) return null;
      final s1 = dOuter.named['shape'], s2 = dInner.named['shape'];
      if ((s1 == null) != (s2 == null) || (s1 != null && !_same(s1, s2))) return null;
      final r1 = dOuter.named['borderRadius'], r2 = dInner.named['borderRadius'];
      if ((r1 == null) != (r2 == null) || (r1 != null && !_same(r1, r2))) return null;

      int? stageOf(String key) => switch (key) {
        'boxShadow' => 1,
        'color' || 'gradient' => 2,
        'image' => 3,
        'border' => 4,
        'borderRadius' || 'shape' => 0,
        _ => null,
      };
      var maxOuter = 0;
      var minInner = 99;
      for (final k in dOuter.named.keys) {
        final st = stageOf(k);
        if (st == null) return null;
        if (st > 0 && st > maxOuter) maxOuter = st;
      }
      for (final k in dInner.named.keys) {
        final st = stageOf(k);
        if (st == null) return null;
        if (st > 0) {
          if (dOuter.named.containsKey(k)) return null;
          if (st < minInner) minInner = st;
        }
      }
      if (maxOuter == 0 || minInner == 99) {
        // One of them only has shape/borderRadius (no paint).
        return Call('BoxDecoration', named: {...dOuter.named, ...dInner.named}, ctorConst: dOuter.ctorConst && dInner.ctorConst);
      }
      if (maxOuter >= minInner) return null;
      return Call('BoxDecoration', named: {...dOuter.named, ...dInner.named}, ctorConst: dOuter.ctorConst && dInner.ctorConst);
    }

    List<X> flattenDecorationLayers(X deco) {
      if (deco is Call &&
          deco.name == 'LayeredDecoration' &&
          deco.pos.length == 1 &&
          deco.named.isEmpty &&
          deco.pos.single is ListX) {
        return [...(deco.pos.single as ListX).items];
      }
      return [deco];
    }

    // Collapses a list of stacked background decorations into minimal layers:
    // merges adjacent compatible `BoxDecoration`s, and emits `LayeredDecoration`
    // when >= 2 layers remain.
    X combineBackgroundDecorations(X dOuter, X dInner) {
      final raw = [...flattenDecorationLayers(dOuter), ...flattenDecorationLayers(dInner)];
      final merged = <X>[];
      for (final layer in raw) {
        if (merged.isNotEmpty) {
          if (tryMergeBoxDecorations(merged.last, layer) case final combined?) {
            merged[merged.length - 1] = combined;
            continue;
          }
        }
        merged.add(layer);
      }
      if (merged.length == 1) return merged.single;
      _usesCssBox = true;
      return _cssBox(Call('LayeredDecoration', pos: [ListX(merged)]), 'layered decorations');
    }

    // Peels `IntrinsicWidth`/`IntrinsicHeight` off `Align(alignment: .topLeft)`
    // wrapping a fixed-size SVG by stamping unit `widthFactor`/`heightFactor`
    // onto the `Align` so loose parents never expand the `Align` past the SVG.
    Call? stampAlignUnitFactor(Call root, {required bool setWidth, required bool setHeight}) {
      if (root.name == 'Align' &&
          root.pos.isEmpty &&
          root.named['key'] == null &&
          root.named['child'] != null &&
          root.named.keys.every((k) => k == 'alignment' || k == 'widthFactor' || k == 'heightFactor' || k == 'child')) {
        final alignX = root.named['alignment'];
        final alignCode = alignX is Lit ? alignX.code.trim() : null;
        if (alignCode == 'Alignment.topLeft' || alignCode == '.topLeft') {
          return root.rebuild(
            named: {
              ...root.named,
              if (setWidth && root.named['widthFactor'] == null) 'widthFactor': const Lit('1'),
              if (setHeight && root.named['heightFactor'] == null) 'heightFactor': const Lit('1'),
            },
          );
        }
        return null;
      }
      if (_pureLayoutProxyWrappers.contains(root.name) && root.named['child'] is Call) {
        final inner = stampAlignUnitFactor(root.named['child']! as Call, setWidth: setWidth, setHeight: setHeight);
        if (inner != null) return root.rebuild(named: {...root.named, 'child': inner});
      }
      return null;
    }

    bool containsPlainAlign(X x) {
      X? cur = x;
      while (cur != null) {
        if (cur is Ref && cur.call == null) {
          cur = cur.body;
          continue;
        }
        if (cur is Named) {
          cur = cur.inner;
          continue;
        }
        if (cur is! Call) return false;
        if (cur.name == 'Align') return true;
        if (_pureLayoutProxyWrappers.contains(cur.name)) {
          cur = cur.named['child'];
          continue;
        }
        return false;
      }
      return false;
    }

    // Checks if two `Cond.test` strings are mutually exclusive & exhaustive
    // complementary responsive width guards (e.g. `width >= 768` vs
    // `width < 768`, optionally sharing a leading `P && ...` guard).
    ({String? sharedGuard})? complementaryCondTests(Cond a, Cond b) {
      final t1 = a.test.trim();
      final t2 = b.test.trim();
      if (t1 == t2 || t1.contains('||') || t2.contains('||')) return null;

      bool isWidthComplement(String x, String y) {
        final geRx = RegExp(r'^([A-Za-z_][A-Za-z0-9_.]*)\s*>=\s*(\d+(?:\.\d+)?)$');
        final ltRx = RegExp(r'^([A-Za-z_][A-Za-z0-9_.]*)\s*<\s*(\d+(?:\.\d+)?)$');
        final gtRx = RegExp(r'^([A-Za-z_][A-Za-z0-9_.]*)\s*>\s*(\d+(?:\.\d+)?)$');
        final leRx = RegExp(r'^([A-Za-z_][A-Za-z0-9_.]*)\s*<=\s*(\d+(?:\.\d+)?)$');
        bool pair(RegExp r1, RegExp r2) {
          if (r1.firstMatch(x) case final m1?) {
            if (r2.firstMatch(y) case final m2?) {
              return m1[1] == m2[1] && m1[2] == m2[2];
            }
          }
          if (r2.firstMatch(x) case final m1?) {
            if (r1.firstMatch(y) case final m2?) {
              return m1[1] == m2[1] && m1[2] == m2[2];
            }
          }
          return false;
        }

        return pair(geRx, ltRx) || pair(gtRx, leRx);
      }

      if (isWidthComplement(t1, t2)) return (sharedGuard: null);

      final p1 = t1.split('&&').map((s) => s.trim()).toList();
      final p2 = t2.split('&&').map((s) => s.trim()).toList();
      if (p1.length == p2.length && p1.length >= 2) {
        final diffIdx = <int>[];
        for (var k = 0; k < p1.length; k++) {
          if (p1[k] != p2[k]) diffIdx.add(k);
        }
        if (diffIdx.length == 1 && isWidthComplement(p1[diffIdx.single], p2[diffIdx.single])) {
          final shared = [
            for (var k = 0; k < p1.length; k++)
              if (k != diffIdx.single) p1[k],
          ].join(' && ');
          return (sharedGuard: shared);
        }
      }
      return null;
    }

    // Factors common prefixes/suffixes (or identical children) across adjacent
    // complementary `if (w >= X)` / `if (w < X)` Cond runs inside a `ListX`.
    List<X>? factorComplementaryBranches(List<X> items, Map<X, X>? subst, Map<String, String>? owners) {
      if (items.length < 2) return null;
      var current = items;
      var anyChanged = false;
      var passChanged = true;
      while (passChanged) {
        passChanged = false;
        final out = <X>[];
        var i = 0;
        while (i < current.length) {
          if (current[i] is! Cond) {
            out.add(current[i++]);
            continue;
          }
          final c1 = current[i] as Cond;
          final run1 = <Cond>[c1];
          var j = i + 1;
          while (j < current.length && current[j] is Cond && (current[j] as Cond).test == c1.test) {
            run1.add(current[j] as Cond);
            j++;
          }
          if (j >= current.length || current[j] is! Cond) {
            out.addAll(run1);
            i = j;
            continue;
          }
          final c2 = current[j] as Cond;
          final comp = complementaryCondTests(c1, c2);
          if (comp == null) {
            out.addAll(run1);
            i = j;
            continue;
          }
          final run2 = <Cond>[c2];
          var k = j + 1;
          while (k < current.length && current[k] is Cond && (current[k] as Cond).test == c2.test) {
            run2.add(current[k] as Cond);
            k++;
          }

          bool sameItem(Cond x, Cond y) =>
              !protected.contains(x) &&
              !protected.contains(y) &&
              !protected.contains(x.item) &&
              !protected.contains(y.item) &&
              _exprKey(x.item, subst: subst, owners: owners) == _exprKey(y.item, subst: subst, owners: owners);

          var pref = 0;
          while (pref < run1.length && pref < run2.length && sameItem(run1[pref], run2[pref])) {
            pref++;
          }
          var suff = 0;
          while (suff < run1.length - pref &&
              suff < run2.length - pref &&
              sameItem(run1[run1.length - 1 - suff], run2[run2.length - 1 - suff])) {
            suff++;
          }
          if (pref == 0 && suff == 0) {
            out.addAll(run1);
            i = j;
            continue;
          }

          X wrapFactored(Cond src) =>
              comp.sharedGuard == null ? src.item : Cond(comp.sharedGuard!, src.item, emitterOwned: src.emitterOwned);

          for (var p = 0; p < pref; p++) {
            out.add(wrapFactored(run1[p]));
          }
          for (var p = pref; p < run1.length - suff; p++) {
            out.add(run1[p]);
          }
          for (var p = pref; p < run2.length - suff; p++) {
            out.add(run2[p]);
          }
          for (var s = suff - 1; s >= 0; s--) {
            out.add(wrapFactored(run1[run1.length - 1 - s]));
          }
          passChanged = true;
          anyChanged = true;
          i = k;
        }
        current = out;
      }
      return anyChanged ? current : null;
    }

    const bgPassthroughWrappers = {
      'SingleChildScrollView',
      'Align',
      'Center',
      'FractionallySizedBox',
      'DefaultTextStyle',
      'DefaultTextStyle.merge',
      'ConstrainedBox',
      'SizedBox',
      'Padding',
      'ClipRect',
      'ClipRRect',
      'ClipBox',
      'MouseRegion',
      'Listener',
      'GestureDetector',
      'Focus',
      'Semantics',
      'ExcludeSemantics',
      'IgnorePointer',
      'MediaQuery',
      'Directionality',
      'SafeArea',
      'ScrollBox',
      'KeyedSubtree',
    };

    const sameBoundsClipWrappers = {
      'ColoredBox',
      'DecoratedBox',
      'DefaultTextStyle',
      'DefaultTextStyle.merge',
      'MouseRegion',
      'Listener',
      'GestureDetector',
      'Focus',
      'Semantics',
      'ExcludeSemantics',
      'IgnorePointer',
      'MediaQuery',
      'Directionality',
      'KeyedSubtree',
    };

    const layoutPassthroughWrappers = {
      'Padding',
      'DecoratedBox',
      'ColoredBox',
      'ClipRect',
      'ClipRRect',
      'MouseRegion',
      'Listener',
      'GestureDetector',
      'Focus',
      'DefaultTextStyle',
      'DefaultTextStyle.merge',
      'Opacity',
      'Semantics',
      'ExcludeSemantics',
      'IgnorePointer',
      'KeyedSubtree',
    };

    X walk(
      X x,
      Set<String> activeListenables, {
      Map<X, X>? subst,
      Map<String, String>? owners,
      X? enclosingOpaqueBg,
      bool enclosingClipRect = false,
      bool tightWidth = false,
      bool looseWidth = false,
      bool unboundedHeight = false,
    }) {
      if (protected.contains(x)) return x;
      switch (x) {
        case Sel s:
          final on = walk(
            s.on,
            activeListenables,
            subst: subst,
            owners: owners,
            enclosingOpaqueBg: enclosingOpaqueBg,
            enclosingClipRect: enclosingClipRect,
            tightWidth: tightWidth,
            looseWidth: looseWidth,
            unboundedHeight: unboundedHeight,
          );
          final off = walk(
            s.off,
            activeListenables,
            subst: subst,
            owners: owners,
            enclosingOpaqueBg: enclosingOpaqueBg,
            enclosingClipRect: enclosingClipRect,
            tightWidth: tightWidth,
            looseWidth: looseWidth,
            unboundedHeight: unboundedHeight,
          );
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
                return walk(
                  fn.body,
                  activeListenables,
                  subst: subst,
                  owners: owners,
                  enclosingOpaqueBg: enclosingOpaqueBg,
                  enclosingClipRect: enclosingClipRect,
                  tightWidth: tightWidth,
                  looseWidth: looseWidth,
                  unboundedHeight: unboundedHeight,
                );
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
              final nb = walk(fn.body, nextActive, subst: subst, owners: owners);
              if (identical(nb, fn.body) && identical(trimmedListenable, c.named['listenable'])) return c;
              return Call(
                c.name,
                named: {...c.named, 'listenable': trimmedListenable, 'builder': Fn(fn.params, nb)},
                ctorConst: c.ctorConst,
              )..why = c.why;
            }
          }

          // 1b) Top-down opaque root ColoredBox & same-bounds ClipRect stripping.
          if (!options.referenceOnly && c.pos.isEmpty && c.named['key'] == null) {
            if (c.name == 'ColoredBox' &&
                c.named['color'] != null &&
                !_hasProtectedNode(c.named['color'], protected) &&
                c.named['child'] != null &&
                c.named.keys.every((k) => k == 'color' || k == 'child') &&
                enclosingOpaqueBg != null &&
                _same(enclosingOpaqueBg, c.named['color']!)) {
              return walk(
                c.named['child']!,
                activeListenables,
                subst: subst,
                owners: owners,
                enclosingOpaqueBg: enclosingOpaqueBg,
                enclosingClipRect: enclosingClipRect,
                tightWidth: tightWidth,
                looseWidth: looseWidth,
                unboundedHeight: unboundedHeight,
              );
            }
            if (c.name == 'ClipRect' &&
                c.named['clipper'] == null &&
                !_hasProtectedNode(c.named['clipBehavior'], protected) &&
                c.named['child'] != null &&
                enclosingClipRect &&
                _isUnconditionalClip(c)) {
              return walk(
                c.named['child']!,
                activeListenables,
                subst: subst,
                owners: owners,
                enclosingOpaqueBg: enclosingOpaqueBg,
                enclosingClipRect: true,
                tightWidth: tightWidth,
                looseWidth: looseWidth,
                unboundedHeight: unboundedHeight,
              );
            }
          }

          // Compute child propagation state for `child` / `children`.
          X? childBg;
          if (c.name == 'ColoredBox' &&
              c.pos.isEmpty &&
              c.named['color'] != null &&
              !_hasProtectedNode(c.named['color'], protected)) {
            childBg = _isProvablyOpaqueColor(c.named['color']) ? c.named['color'] : null;
          } else if (bgPassthroughWrappers.contains(c.name)) {
            childBg = enclosingOpaqueBg;
          }

          bool childClip = false;
          if ((c.name == 'ClipRect' || c.name == 'ClipRRect') &&
              c.pos.isEmpty &&
              c.named['clipper'] == null &&
              !_hasProtectedNode(c.named['clipBehavior'], protected) &&
              _isUnconditionalClip(c)) {
            childClip = true;
          } else if (sameBoundsClipWrappers.contains(c.name)) {
            childClip = enclosingClipRect;
          }

          var childTightW = false;
          var childLooseW = false;
          var childUnboundedH = false;
          if (c.name == 'Column' && c.pos.isEmpty) {
            final cross = c.named['crossAxisAlignment'];
            if (isLitOneOf(cross, const {'CrossAxisAlignment.stretch', '.stretch'})) {
              childTightW = true;
            } else if (cross == null ||
                isLitOneOf(cross, const {
                  'CrossAxisAlignment.start',
                  '.start',
                  'CrossAxisAlignment.center',
                  '.center',
                  'CrossAxisAlignment.end',
                  '.end',
                })) {
              childLooseW = true;
            }
            childUnboundedH = true;
          } else if (c.name == 'SingleChildScrollView' && c.pos.isEmpty) {
            final dir = c.named['scrollDirection'];
            if (dir == null || isLitOneOf(dir, const {'Axis.vertical', '.vertical'})) {
              childUnboundedH = true;
            }
          } else if (layoutPassthroughWrappers.contains(c.name)) {
            childTightW = tightWidth;
            childLooseW = looseWidth;
            childUnboundedH = unboundedHeight;
          } else if ((c.name == 'SizedBox' || c.name == 'Container') &&
              c.pos.isEmpty &&
              c.named['alignment'] == null &&
              c.named['height'] == null &&
              Emitter._staticNum(c.named['width']) != null) {
            childTightW = true;
            childUnboundedH = unboundedHeight;
          } else if ((c.name == 'Align' || c.name == 'Center') &&
              c.pos.isEmpty &&
              c.named['widthFactor'] == null &&
              c.named['heightFactor'] == null) {
            childLooseW = true;
            childUnboundedH = unboundedHeight;
          }

          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = walk(p, activeListenables, subst: subst, owners: owners);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          final baseCall = c.name.contains('<') ? c.name.substring(0, c.name.indexOf('<')) : c.name;
          final preservesListenables = const {
            '_Interact',
            'Interact',
            '_FocusWithin',
            'FocusWithin',
            '_FocusState',
            'FocusState',
            'LayoutBuilder',
            'TweenAnimationBuilder',
            'AnimatedBuilder',
            'Builder',
          }.contains(baseCall);
          for (final e in c.named.entries) {
            final v = e.value;
            final X nv;
            if (e.key == 'builder' && preservesListenables && v is Fn && !protected.contains(v)) {
              final nb = walk(v.body, activeListenables, subst: subst, owners: owners);
              nv = identical(nb, v.body) ? v : Fn(v.params, nb);
            } else if (e.key == 'child') {
              nv = walk(
                v,
                activeListenables,
                subst: subst,
                owners: owners,
                enclosingOpaqueBg: childBg,
                enclosingClipRect: childClip,
                tightWidth: childTightW,
                looseWidth: childLooseW,
                unboundedHeight: childUnboundedH,
              );
            } else if (e.key == 'children') {
              nv = walk(
                v,
                activeListenables,
                subst: subst,
                owners: owners,
                tightWidth: childTightW,
                looseWidth: childLooseW,
                unboundedHeight: childUnboundedH,
              );
            } else {
              nv = walk(v, activeListenables, subst: subst, owners: owners);
            }
            if (!identical(nv, v)) diff = true;
            named[e.key] = nv;
          }
          var cur = diff ? c.rebuild(pos: pos, named: named) : c;

          // 1c) Post-state identity pruning (`Opacity(1)`, `Padding(zero)`,
          //     `Transform.translate(zero)`, default `ConstrainedBox`, etc.).
          final prePruned = _pruneIdentity(cur, protected: protected);
          if (prePruned is! Call) return prePruned;
          cur = prePruned;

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
              // SvgPicture.string (directly, through pure RenderProxyBox wrappers,
              // or through Align(alignment: .topLeft) with unit factors).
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
                  if (containsPlainAlign(peeled)) {
                    final stamped = stampAlignUnitFactor(
                      peeled,
                      setWidth: cur.name == 'IntrinsicWidth',
                      setHeight: cur.name == 'IntrinsicHeight',
                    );
                    if (stamped != null) return stamped;
                  } else {
                    return peeled;
                  }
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
              // ColoredBox(C) -> ClipRect -> ColoredBox(C) chains (provably opaque).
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
                    _isProvablyOpaqueColor(cur.named['color']) &&
                    _same(cur.named['color']!, peeled.named['color']!) &&
                    peeled.named['child'] != null) {
                  cur = Call(
                    'ColoredBox',
                    named: {'color': cur.named['color']!, 'child': peeled.named['child']!},
                    ctorConst: cur.ctorConst,
                  )..why = cur.why ?? peeled.why;
                } else if (peeled.name == 'ClipRect' &&
                    peeled.named['clipper'] == null &&
                    peeled.named['child'] != null &&
                    _isProvablyOpaqueColor(cur.named['color'])) {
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
              // 2g) Collapse nested background decoration stacks into either a
              // single merged `BoxDecoration` (when disjoint & order-preserving)
              // or `LayeredDecoration([...])`, covering `DecoratedBox -> DecoratedBox`,
              // `DecoratedBox -> Container`, `Container -> DecoratedBox`,
              // `Container -> Container`, and `ColoredBox -> DecoratedBox` with
              // strict border-padding equivalence.
              bool isZeroBorderDeco(X? d) {
                if (d == null || _hasProtectedNode(d, protected)) return false;
                final bw = _staticBorderWidths(d);
                return bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0));
              }

              Call collapseLayeredStacks(Call start) {
                var out = start;
                if (options.referenceOnly || out.pos.isNotEmpty || out.named['key'] != null) return out;
                for (var iter = 0; iter < 6; iter++) {
                  final rawC = out.named['child'];
                  if (rawC == null || protected.contains(rawC)) break;
                  var inner = rawC;
                  while (inner is Ref && inner.call == null) {
                    inner = inner.body;
                  }
                  if (protected.contains(inner) || inner is! Call || inner.pos.isNotEmpty || inner.named['key'] != null) {
                    break;
                  }
                  // Case 1: DecoratedBox(bg) -> DecoratedBox(bg)
                  if (out.name == 'DecoratedBox' &&
                      isDefaultBgPosition(out.named['position']) &&
                      out.named['decoration'] != null &&
                      !_hasProtectedNode(out.named['decoration'], protected) &&
                      inner.name == 'DecoratedBox' &&
                      isDefaultBgPosition(inner.named['position']) &&
                      inner.named['decoration'] != null &&
                      !_hasProtectedNode(inner.named['decoration'], protected)) {
                    final combined = combineBackgroundDecorations(out.named['decoration']!, inner.named['decoration']!);
                    out = Call(
                      'DecoratedBox',
                      named: {
                        'decoration': combined,
                        if (inner.named['child'] != null) 'child': inner.named['child']!,
                      },
                      ctorConst: out.ctorConst && inner.ctorConst,
                    )..why = out.why ?? inner.why;
                    continue;
                  }
                  // Case 2: DecoratedBox(zero-border bg) -> Container(no margin/transform/clip/fg)
                  if (out.name == 'DecoratedBox' &&
                      isDefaultBgPosition(out.named['position']) &&
                      isZeroBorderDeco(out.named['decoration']) &&
                      inner.name == 'Container' &&
                      inner.named['margin'] == null &&
                      inner.named['transform'] == null &&
                      inner.named['transformAlignment'] == null &&
                      inner.named['clipBehavior'] == null &&
                      inner.named['foregroundDecoration'] == null &&
                      (inner.named['decoration'] != null || inner.named['color'] != null)) {
                    final innerDeco = inner.named['decoration'] ??
                        Call('BoxDecoration', named: {'color': inner.named['color']!});
                    if (!_hasProtectedNode(innerDeco, protected)) {
                      final combined = combineBackgroundDecorations(out.named['decoration']!, innerDeco);
                      final nextNamed = <String, X>{
                        for (final e in inner.named.entries)
                          if (e.key != 'color' && e.key != 'decoration') e.key: e.value,
                        'decoration': combined,
                      };
                      out = Call('Container', named: nextNamed, ctorConst: false)..why = out.why ?? inner.why;
                      continue;
                    }
                  }
                  // Case 3: Container(no pad/align/fg/transform/clip, zero-border deco) -> Container(no margin/size/constraints/fg/transform/clip)
                  if (out.name == 'Container' &&
                      out.named['padding'] == null &&
                      out.named['alignment'] == null &&
                      out.named['foregroundDecoration'] == null &&
                      out.named['transform'] == null &&
                      out.named['transformAlignment'] == null &&
                      out.named['clipBehavior'] == null &&
                      out.named['color'] == null &&
                      isZeroBorderDeco(out.named['decoration']) &&
                      inner.name == 'Container' &&
                      inner.named['margin'] == null &&
                      inner.named['width'] == null &&
                      inner.named['height'] == null &&
                      inner.named['constraints'] == null &&
                      inner.named['foregroundDecoration'] == null &&
                      inner.named['transform'] == null &&
                      inner.named['transformAlignment'] == null &&
                      inner.named['clipBehavior'] == null &&
                      (inner.named['decoration'] != null || inner.named['color'] != null)) {
                    final innerDeco = inner.named['decoration'] ??
                        Call('BoxDecoration', named: {'color': inner.named['color']!});
                    if (!_hasProtectedNode(innerDeco, protected)) {
                      final combined = combineBackgroundDecorations(out.named['decoration']!, innerDeco);
                      final nextNamed = <String, X>{
                        for (final e in out.named.entries)
                          if (e.key != 'child' && e.key != 'decoration') e.key: e.value,
                        for (final e in inner.named.entries)
                          if (e.key != 'color' && e.key != 'decoration') e.key: e.value,
                        'decoration': combined,
                      };
                      out = Call('Container', named: nextNamed, ctorConst: false)..why = out.why ?? inner.why;
                      continue;
                    }
                  }
                  // Case 4: Container(no pad/align/fg/transform/clip, zero-border deco) -> DecoratedBox(zero-border bg)
                  if (out.name == 'Container' &&
                      out.named['padding'] == null &&
                      out.named['alignment'] == null &&
                      out.named['foregroundDecoration'] == null &&
                      out.named['transform'] == null &&
                      out.named['transformAlignment'] == null &&
                      out.named['clipBehavior'] == null &&
                      out.named['color'] == null &&
                      isZeroBorderDeco(out.named['decoration']) &&
                      inner.name == 'DecoratedBox' &&
                      isDefaultBgPosition(inner.named['position']) &&
                      isZeroBorderDeco(inner.named['decoration'])) {
                    final combined = combineBackgroundDecorations(out.named['decoration']!, inner.named['decoration']!);
                    final nextNamed = <String, X>{
                      for (final e in out.named.entries)
                        if (e.key != 'child' && e.key != 'decoration') e.key: e.value,
                      'decoration': combined,
                      if (inner.named['child'] != null) 'child': inner.named['child']!,
                    };
                    out = Call('Container', named: nextNamed, ctorConst: false)..why = out.why ?? inner.why;
                    continue;
                  }
                  // Case 5: ColoredBox -> DecoratedBox(bg)
                  if (out.name == 'ColoredBox' &&
                      out.named['color'] != null &&
                      !_hasProtectedNode(out.named['color'], protected) &&
                      out.named.keys.every((k) => k == 'color' || k == 'child') &&
                      inner.name == 'DecoratedBox' &&
                      isDefaultBgPosition(inner.named['position']) &&
                      inner.named['decoration'] != null &&
                      !_hasProtectedNode(inner.named['decoration'], protected)) {
                    final colorBoxDeco = Call('BoxDecoration', named: {'color': out.named['color']!});
                    final innerDeco = inner.named['decoration']!;
                    if (tryMergeBoxDecorations(colorBoxDeco, innerDeco) case final merged?) {
                      out = Call(
                        'DecoratedBox',
                        named: {
                          'decoration': merged,
                          if (inner.named['child'] != null) 'child': inner.named['child']!,
                        },
                        ctorConst: out.ctorConst && inner.ctorConst,
                      )..why = out.why ?? inner.why;
                      continue;
                    } else {
                      final unwrappedInner = innerDeco is Tok ? innerDeco.value : innerDeco;
                      if (unwrappedInner is Call &&
                          const {'LayeredDecoration', 'GradientBand', 'InnerShadow', 'OuterShadow'}.contains(
                            unwrappedInner.name,
                          )) {
                        final combined = combineBackgroundDecorations(colorBoxDeco, innerDeco);
                        out = Call(
                          'DecoratedBox',
                          named: {
                            'decoration': combined,
                            if (inner.named['child'] != null) 'child': inner.named['child']!,
                          },
                          ctorConst: out.ctorConst && inner.ctorConst,
                        )..why = out.why ?? inner.why;
                        continue;
                      }
                    }
                  }
                  break;
                }
                return out;
              }

              cur = collapseLayeredStacks(cur);
              // 3) Bottom-up Container fusion + second layered-stack sweep for
              //    newly fused `Container` wrappers.
              for (var step = 0; step < 3; step++) {
                final next = _fuseContainer(cur, peelInlineRefs: true, kept: protected);
                if (identical(next, cur)) break;
                cur = collapseLayeredStacks(next);
              }
            }
          }

          // 4) Safe single-child layout unwrapping (`Stack`, `Row`, `Column`, `FlexLine`).
          if (!options.referenceOnly && cur.pos.isEmpty && cur.named['key'] == null && cur.named['children'] is ListX) {
            final kidsList = cur.named['children']! as ListX;
            if (!protected.contains(kidsList) && kidsList.items.length == 1) {
              final sole = kidsList.items.single;
              if (!protected.contains(sole) && sole is! Cond && sole is! ForX && sole is! Pick && sole is! Sel) {
                if (cur.name == 'Stack' &&
                    cur.named['alignment'] == null &&
                    cur.named['textDirection'] == null &&
                    isLitOneOf(cur.named['clipBehavior'], const {'Clip.none', '.none'}) &&
                    isLitOneOf(cur.named['fit'], const {'StackFit.passthrough', '.passthrough'}) &&
                    isNonPositionedWidget(sole)) {
                  return sole;
                }
                if (cur.name == 'Row' &&
                    cur.named['textBaseline'] == null &&
                    cur.named['verticalDirection'] == null &&
                    cur.named['textDirection'] == null &&
                    (cur.named['clipBehavior'] == null ||
                        isLitOneOf(cur.named['clipBehavior'], const {'Clip.none', '.none'}))) {
                  final mainA = cur.named['mainAxisAlignment'];
                  final crossA = cur.named['crossAxisAlignment'];
                  final mainS = cur.named['mainAxisSize'];
                  final crossSafe = crossA == null ||
                      isLitOneOf(crossA, const {
                        'CrossAxisAlignment.start',
                        '.start',
                        'CrossAxisAlignment.center',
                        '.center',
                      });
                  var solePeeled = sole;
                  while (solePeeled is Ref && solePeeled.call == null) {
                    solePeeled = solePeeled.body;
                  }
                  // Row(children: [Expanded(child: inner)]) under tightWidth + unboundedHeight -> inner.
                  if (tightWidth &&
                      unboundedHeight &&
                      crossSafe &&
                      (mainA == null || isLitOneOf(mainA, const {'MainAxisAlignment.start', '.start'})) &&
                      (mainS == null || isLitOneOf(mainS, const {'MainAxisSize.max', '.max'})) &&
                      solePeeled is Call &&
                      solePeeled.name == 'Expanded' &&
                      solePeeled.pos.isEmpty &&
                      solePeeled.named['key'] == null &&
                      solePeeled.named['child'] != null) {
                    return solePeeled.named['child']!;
                  }
                  if (!isFlexItemWrapper(sole)) {
                    // Row(mainAxisAlignment: .center, children: [c]) in Column -> Center(child: c).
                    if (unboundedHeight &&
                        (tightWidth || looseWidth) &&
                        isLitOneOf(mainA, const {'MainAxisAlignment.center', '.center'}) &&
                        (crossA == null || isLitOneOf(crossA, const {'CrossAxisAlignment.center', '.center'})) &&
                        (mainS == null || isLitOneOf(mainS, const {'MainAxisSize.max', '.max'})) &&
                        isBoundedNonExpandingChild(sole)) {
                      return Call('Center', named: {'child': sole}, ctorConst: cur.ctorConst)..why = cur.why;
                    }
                    // Row(mainAxisSize: .min, children: [fixedBox]) under looseWidth + unboundedHeight -> fixedBox.
                    if (looseWidth &&
                        unboundedHeight &&
                        crossSafe &&
                        isLitOneOf(mainS, const {'MainAxisSize.min', '.min'}) &&
                        (mainA == null || isLitOneOf(mainA, const {'MainAxisAlignment.start', '.start'})) &&
                        isFixedSizeChild(sole)) {
                      return sole;
                    }
                  }
                }
                if (cur.name == 'Column' &&
                    cur.named['textBaseline'] == null &&
                    cur.named['verticalDirection'] == null &&
                    cur.named['textDirection'] == null &&
                    (cur.named['clipBehavior'] == null ||
                        isLitOneOf(cur.named['clipBehavior'], const {'Clip.none', '.none'})) &&
                    (cur.named['mainAxisAlignment'] == null ||
                        isLitOneOf(cur.named['mainAxisAlignment'], const {'MainAxisAlignment.start', '.start'})) &&
                    !isFlexItemWrapper(sole)) {
                  final crossA = cur.named['crossAxisAlignment'];
                  final isStretch = isLitOneOf(crossA, const {'CrossAxisAlignment.stretch', '.stretch'});
                  final isLooseCross = crossA == null ||
                      isLitOneOf(crossA, const {
                        'CrossAxisAlignment.start',
                        '.start',
                        'CrossAxisAlignment.center',
                        '.center',
                      });
                  if (unboundedHeight && ((isStretch && tightWidth) || (isLooseCross && looseWidth))) {
                    return sole;
                  }
                }
                if (cur.name == 'FlexLine' &&
                    isNullOrFalse(cur.named['reverse']) &&
                    cur.named['maxExtent'] == null &&
                    isNullOrFalse(cur.named['wrap']) &&
                    isNullOrFalse(cur.named['reverseLines']) &&
                    isNullOrFalse(cur.named['balance']) &&
                    isNullOrFalse(cur.named['liftScope']) &&
                    cur.named['alignContent'] == null &&
                    isNullOrFalse(cur.named['safeMainAxis']) &&
                    isNullOrFalse(cur.named['safeCrossAxis']) &&
                    (cur.named['mainAxisAlignment'] == null ||
                        isLitOneOf(cur.named['mainAxisAlignment'], const {'MainAxisAlignment.start', '.start'}))) {
                  final dir = cur.named['direction'];
                  final crossA = cur.named['crossAxisAlignment'];
                  final isVert = isLitOneOf(dir, const {'Axis.vertical', '.vertical'});
                  final isHoriz = dir == null || isLitOneOf(dir, const {'Axis.horizontal', '.horizontal'});
                  final isStretch = crossA == null || isLitOneOf(crossA, const {'CrossAxisAlignment.stretch', '.stretch'});
                  if (isVert && !isFlexItemWrapper(sole)) {
                    if (unboundedHeight &&
                        ((isStretch && tightWidth) ||
                            (isLitOneOf(crossA, const {'CrossAxisAlignment.start', '.start'}) && looseWidth))) {
                      return sole;
                    }
                  } else if (isHoriz && tightWidth && unboundedHeight && isStretch) {
                    var solePeeled = sole;
                    while (solePeeled is Ref && solePeeled.call == null) {
                      solePeeled = solePeeled.body;
                    }
                    if (solePeeled is Call &&
                        solePeeled.name == 'FlexCell' &&
                        solePeeled.pos.isEmpty &&
                        solePeeled.named['key'] == null &&
                        solePeeled.named['child'] != null &&
                        Emitter._staticNum(solePeeled.named['grow']) == 1.0 &&
                        solePeeled.named.keys.every((k) => k == 'grow' || k == 'shrink' || k == 'child') &&
                        !isFlexItemWrapper(solePeeled.named['child']!)) {
                      return solePeeled.named['child']!;
                    }
                  }
                }
              }
            }
          }

          final postPruned = _pruneIdentity(cur);
          return postPruned;
        case MapX m:
          var diff = false;
          final items = [
            for (final i in m.items)
              () {
                final ni = walk(i, activeListenables, subst: subst, owners: owners);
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
                final ni = walk(
                  i,
                  activeListenables,
                  subst: subst,
                  owners: owners,
                  tightWidth: tightWidth,
                  looseWidth: looseWidth,
                  unboundedHeight: unboundedHeight,
                );
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? TypedListX(tl.elementType, items) : tl;
        case ListX l:
          var diff = false;
          final walkedItems = [
            for (final i in l.items)
              () {
                final ni = walk(
                  i,
                  activeListenables,
                  subst: subst,
                  owners: owners,
                  tightWidth: tightWidth,
                  looseWidth: looseWidth,
                  unboundedHeight: unboundedHeight,
                );
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          final factored = !options.referenceOnly
              ? factorComplementaryBranches(walkedItems, subst, owners)
              : null;
          if (factored != null) return l.rebuild(factored);
          return diff ? l.rebuild(walkedItems) : l;
        case Named nm:
          final ni = walk(
            nm.inner,
            activeListenables,
            subst: subst,
            owners: owners,
            enclosingOpaqueBg: enclosingOpaqueBg,
            enclosingClipRect: enclosingClipRect,
            tightWidth: tightWidth,
            looseWidth: looseWidth,
            unboundedHeight: unboundedHeight,
          );
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = walk(f.body, const {}, subst: subst, owners: owners);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target, activeListenables, subst: subst, owners: owners);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = walk(
                  v,
                  activeListenables,
                  subst: subst,
                  owners: owners,
                  enclosingOpaqueBg: enclosingOpaqueBg,
                  enclosingClipRect: enclosingClipRect,
                  tightWidth: tightWidth,
                  looseWidth: looseWidth,
                  unboundedHeight: unboundedHeight,
                );
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = walk(
            c.item,
            activeListenables,
            subst: subst,
            owners: owners,
            tightWidth: tightWidth,
            looseWidth: looseWidth,
            unboundedHeight: unboundedHeight,
          );
          return identical(ni, c.item) ? c : c.withItem(ni);
        case ForX f:
          final nd = f.data == null ? null : walk(f.data!, activeListenables, subst: subst, owners: owners);
          final nb = walk(
            f.body,
            activeListenables,
            subst: subst,
            owners: owners,
            tightWidth: tightWidth,
            looseWidth: looseWidth,
            unboundedHeight: unboundedHeight,
          );
          return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
        case Ref r:
          if (r.call == null) {
            r.body = walk(
              r.body,
              activeListenables,
              subst: subst,
              owners: owners,
              enclosingOpaqueBg: enclosingOpaqueBg,
              enclosingClipRect: enclosingClipRect,
              tightWidth: tightWidth,
              looseWidth: looseWidth,
              unboundedHeight: unboundedHeight,
            );
          }
          return r;
        default:
          return x;
      }
    }

    if (_tree != null) _tree = walk(_tree!, const {});
    for (final d in _defs) {
      d.body = walk(
        d.body,
        const {},
        subst: d.subst.isEmpty ? null : d.subst,
        owners: d.owners.isEmpty ? null : d.owners,
      );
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
    if (cur is Call &&
        (cur.name == 'BackdropFilter' || cur.name == 'ClippedBackdropBlur' || cur.name == 'CssBackdropFilter')) {
      found = true;
      return;
    }
    cur.visitChildren(walk);
  }

  walk(x);
  return found;
}

final _borderWidthCache = Expando<((double, double, double, double)?,)>();

(double, double, double, double)? _maxLayerQuads(Iterable<X> layers, (double, double, double, double)? Function(X) measure) {
  var l = 0.0, t = 0.0, r = 0.0, b = 0.0;
  for (final layer in layers) {
    final q = measure(layer);
    if (q == null) return null;
    if (q.$1 > l) l = q.$1;
    if (q.$2 > t) t = q.$2;
    if (q.$3 > r) r = q.$3;
    if (q.$4 > b) b = q.$4;
  }
  return (l, t, r, b);
}

bool _isIdentityBoxConstraints(X? x) {
  if (x == null) return false;
  if (x is Tok) return _isIdentityBoxConstraints(x.value);
  if (x is! Call || x.name != 'BoxConstraints' || x.pos.isNotEmpty) return false;
  for (final e in x.named.entries) {
    final v = e.value is Tok ? (e.value as Tok).value : e.value;
    switch (e.key) {
      case 'minWidth' || 'minHeight':
        if (Emitter._staticNum(v) != 0.0) return false;
      case 'maxWidth' || 'maxHeight':
        if (v is! Lit || v.code.trim() != 'double.infinity') return false;
      default:
        return false;
    }
  }
  return true;
}

bool _isProvablyOpaqueColor(X? x) => switch (x) {
  Tok t => _isProvablyOpaqueColor(t.value),
  Lit l => () {
    final c = l.code.trim();
    if (c == 'Colors.white' || c == 'Colors.black') return true;
    final m = RegExp(r'^Color\(0x([0-9A-Fa-f]{8})\)$').firstMatch(c);
    if (m != null) return m[1]!.substring(0, 2).toUpperCase() == 'FF';
    return false;
  }(),
  Call c when c.name == 'Color' && c.pos.length == 1 && c.named.isEmpty => () {
    final arg = c.pos.single;
    if (arg is! Lit) return false;
    final m = RegExp(r'^0x([0-9A-Fa-f]{8})$').firstMatch(arg.code.trim());
    return m != null && m[1]!.substring(0, 2).toUpperCase() == 'FF';
  }(),
  Call c when c.name == 'Color.fromARGB' && c.pos.length == 4 => Emitter._staticNum(c.pos[0]) == 255.0,
  Call c when c.name == 'Color.fromRGBO' && c.pos.length == 4 => Emitter._staticNum(c.pos[3]) == 1.0,
  Call c when c.name == darkScheme && c.pos.length == 2 =>
    _isProvablyOpaqueColor(c.pos[0]) && _isProvablyOpaqueColor(c.pos[1]),
  Call c when c.name == paletteColorCall && c.pos.length >= 3 =>
    _isProvablyOpaqueColor(c.pos[1]) && _isProvablyOpaqueColor(c.pos[2]),
  _ => false,
};

(double, double, double, double)? _staticBorderWidths(X? x) {
  if (x == null) return (0.0, 0.0, 0.0, 0.0);
  if (x is Lit) return x.code == 'null' ? (0.0, 0.0, 0.0, 0.0) : null;
  if (_borderWidthCache[x] case final hit?) return hit.$1;
  final res = switch (x) {
    Tok t => _staticBorderWidths(t.value),
    Call c when c.name == 'BoxDecoration' => _staticBorderExpr(c.named['border']),
    Call c when const {'OuterShadow', 'InnerShadow', 'GradientBand'}.contains(c.name) => (0.0, 0.0, 0.0, 0.0),
    Call c when c.name == 'LayeredDecoration' && c.pos.length == 1 && c.pos.single is ListX =>
      _maxLayerQuads((c.pos.single as ListX).items, _staticBorderWidths),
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
    Call c when c.name == 'LayeredDecoration' && c.pos.length == 1 && c.pos.single is ListX =>
      _maxLayerQuads((c.pos.single as ListX).items, _decorationInsets),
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
