part of '../emitter.dart';

/// `filter`, `backdrop-filter` (filter-effects-1, 2) and `mask`.
extension _Filters on Emitter {
  /// Compositing 1 §5.1. BlendMode's separable and non-separable modes use
  /// the CSS equations, including the alpha composite of translucent colors.
  String? _mixMode(String? value) => switch (value) {
    'multiply' || 'screen' || 'overlay' || 'darken' || 'lighten' ||
    'difference' || 'exclusion' || 'hue' || 'saturation' || 'color' || 'luminosity' => value,
    'color-burn' => 'colorBurn',
    'color-dodge' => 'colorDodge',
    'soft-light' => 'softLight',
    'hard-light' => 'hardLight',
    'plus-lighter' => 'plus',
    _ => null,
  };

  bool _containsBlend(Node n) =>
      n.elementKids.any((child) => _mixMode(child['mix-blend-mode']) != null || _containsBlend(child));

  /// A `filter` or `backdrop-filter` list (filter-effects-1 13): a blur
  /// as [ImageFilter.blur] and the colour functions as one matrix, the
  /// functions applied in the order written. Null for `none`, or where
  /// nothing in it is drawn.
  (double, List<double>?)? _filterParts(String? v) {
    if (v == null || v == 'none') return null;
    double blur = 0;
    // An affine map of (r, g, b): three rows of three and an offset in 0..255.
    var m = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0];
    var colour = false;
    var alpha = 1.0;
    void then(List<double> a) {
      // a after m: rows of a times m, offsets a·o + a's own.
      final out = List<double>.filled(12, 0);
      for (var r = 0; r < 3; r++) {
        for (var c = 0; c < 3; c++) {
          out[r * 4 + c] = a[r * 4] * m[c] + a[r * 4 + 1] * m[4 + c] + a[r * 4 + 2] * m[8 + c];
        }
        out[r * 4 + 3] = a[r * 4] * m[3] + a[r * 4 + 1] * m[7] + a[r * 4 + 2] * m[11] + a[r * 4 + 3];
      }
      m = out;
      colour = true;
    }

    double amount(String a, double initial) {
      if (a.isEmpty) return initial;
      if (a.endsWith('%')) return (double.tryParse(a.substring(0, a.length - 1)) ?? initial * 100) / 100;
      return double.tryParse(a) ?? initial;
    }

    for (final f in RegExp(r'([a-z-]+)\(([^()]*(?:\([^()]*\)[^()]*)*)\)').allMatches(v)) {
      final name = f[1]!, arg = f[2]!.trim();
      switch (name) {
        case 'blur':
          blur = px(arg.isEmpty ? '0px' : arg) ?? 0;
        case 'brightness':
          final b = amount(arg, 1);
          then([b, 0, 0, 0, 0, b, 0, 0, 0, 0, b, 0]);
        case 'contrast':
          final c = amount(arg, 1), o = 127.5 * (1 - c);
          then([c, 0, 0, o, 0, c, 0, o, 0, 0, c, o]);
        case 'saturate':
          final s = amount(arg, 1);
          then([
            0.213 + 0.787 * s, 0.715 - 0.715 * s, 0.072 - 0.072 * s, 0, //
            0.213 - 0.213 * s, 0.715 + 0.285 * s, 0.072 - 0.072 * s, 0,
            0.213 - 0.213 * s, 0.715 - 0.715 * s, 0.072 + 0.928 * s, 0,
          ]);
        case 'grayscale':
          final a = 1 - amount(arg, 1).clamp(0, 1);
          then([
            0.2126 + 0.7874 * a, 0.7152 - 0.7152 * a, 0.0722 - 0.0722 * a, 0, //
            0.2126 - 0.2126 * a, 0.7152 + 0.2848 * a, 0.0722 - 0.0722 * a, 0,
            0.2126 - 0.2126 * a, 0.7152 - 0.7152 * a, 0.0722 + 0.9278 * a, 0,
          ]);
        case 'invert':
          final a = amount(arg, 1).clamp(0, 1).toDouble(), d = 1 - 2 * a, o = 255 * a;
          then([d, 0, 0, o, 0, d, 0, o, 0, 0, d, o]);
        case 'sepia':
          final a = 1 - amount(arg, 1).clamp(0, 1);
          then([
            0.393 + 0.607 * a, 0.769 - 0.769 * a, 0.189 - 0.189 * a, 0, //
            0.349 - 0.349 * a, 0.686 + 0.314 * a, 0.168 - 0.168 * a, 0,
            0.272 - 0.272 * a, 0.534 - 0.534 * a, 0.131 + 0.869 * a, 0,
          ]);
        case 'hue-rotate':
          final t = _angle(arg.isEmpty ? '0deg' : arg), c = math.cos(t), s = math.sin(t);
          then([
            0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0, //
            0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0,
            0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0,
          ]);
        case 'opacity':
          alpha *= amount(arg, 1).clamp(0, 1);
          colour = true;
        default:
          stats.gap('filter: $name');
      }
    }
    List<double>? matrix;
    if (colour) {
      matrix = [
        for (var r = 0; r < 3; r++) ...[m[r * 4], m[r * 4 + 1], m[r * 4 + 2], 0, m[r * 4 + 3]],
        ...[0, 0, 0, alpha, 0],
      ];
    }
    if (blur <= 0 && matrix == null) return null;
    return (blur, matrix);
  }

  X _blur(double sigma, {bool backdrop = false}) {
    _usesUi = true;
    return Call('ImageFilter.blur', named: {
      'sigmaX': nx(sigma), 'sigmaY': nx(sigma),
      'tileMode': Lit(backdrop ? 'TileMode.mirror' : 'TileMode.decal'),
    }, ctorConst: false);
  }

  X _matrix(List<double> m) => Call(
    'ColorFilter.matrix',
    pos: [
      ListX([for (final v in m) nx(_round6(v))]),
    ],
  );

  /// Filter Effects 2 §2.1. A backdrop blur mirrors input at the edge of
  /// the border box. A clip alone restricts output, but Flutter's blur can
  /// still sample siblings outside it. Copy the clipped backdrop into a
  /// layer first. Keep the blur as a separate filter: Skia takes the edge
  /// mode from the backdrop blur itself, including when colors follow it.
  X _paintBackdrop(Node n, (double, List<double>?) parts, X? child) {
    final (blur, matrix) = parts;
    X layer(X filter, X body, {bool replace = false}) => Call(
      'BackdropFilter',
      named: {'filter': filter, 'blendMode': replace ? const Lit('BlendMode.src') : null, 'child': body},
    );
    X body = child ?? Call('SizedBox');
    if (matrix != null) body = layer(_matrix(matrix), body, replace: blur > 0);
    if (blur <= 0) return body;
    for (var p = n.parent; p != null && p != page.root; p = p.parent) {
      if (_clips(p)) {
        // A sole full-viewport root frame chain (e.g. `html > body > #h2f-board > .screen`)
        // has no exterior siblings that BackdropFilter could sample, so standard
        // Flutter `BackdropFilter` matches identically.
        final pw = _bb(p, 'width', horizontal: true);
        final ph = _bb(p, 'height', horizontal: false);
        final fullW = p.tag == 'body' || (pw?.isAuto ?? true) || (pw!.isPx && pw.px >= page.width - 1);
        final fullH = p.tag == 'body' || (ph?.isAuto ?? true) || (ph!.isPx && ph.px >= page.height - 1);
        var soleRootFrame = !options.referenceOnly && fullW && fullH;
        if (soleRootFrame) {
          for (var a = p.parent; a != null; a = a.parent) {
            final visKids = a.elementKids.where((c) {
              if (_display(c) == 'none') return false;
              if (const {'style', 'script', 'link', 'meta', 'title', 'head'}.contains(c.tag)) return false;
              return true;
            }).length;
            if (visKids != 1) {
              soleRootFrame = false;
              break;
            }
            if (identical(a, page.root)) break;
          }
        }
        if (soleRootFrame) continue;
        _usesCssBox = true;
        return _cssBox(Call('ClippedBackdropBlur', named: {'sigma': nx(blur), 'child': body}),
            'a backdrop blur clipped by an ancestor');
      }
    }
    body = layer(_blur(blur, backdrop: true), body, replace: true);
    // A no-op blend mode or identity transform is elided by the engine.
    return layer(_matrix([1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]), body);
  }

  /// The element's own `filter`: (the filter, whether it is an ImageFilter).
  (X, bool)? _elementFilter(String? v) {
    final parts = _filterParts(v);
    if (parts == null) return null;
    final (blur, matrix) = parts;
    if (blur <= 0) return (_matrix(matrix!), false);
    final image = _blur(blur);
    if (matrix == null) return (image, true);
    return (Call('ImageFilter.compose', named: {'outer': _matrix(matrix), 'inner': image}, ctorConst: false), true);
  }

  /// A polygon's length-percentage pairs resolve against the border box's
  /// width and height independently (CSS Shapes 1 §3.1 and CSS Masking 1 §5).
  X? _polygonClip(String? value) {
    if (value == null || !value.contains('polygon(')) return null;
    final shape = splitSpaces(value).where((part) => part != 'border-box').toList();
    if (shape.length != 1 || !shape.single.startsWith('polygon(') || !shape.single.endsWith(')')) return null;
    final pairs = splitCommas(shape.single.substring(8, shape.single.length - 1)).toList();
    final evenOdd = pairs.firstOrNull?.trim() == 'evenodd';
    if (evenOdd || pairs.firstOrNull?.trim() == 'nonzero') pairs.removeAt(0);
    final points = <X>[];
    for (final pair in pairs) {
      final axes = splitSpaces(pair.trim());
      if (axes.length != 2) return null;
      final coordinates = <String, X?>{};
      for (final (i, axis) in ['x', 'y'].indexed) {
        final length = parseLen(axes[i]);
        if (length != null && length.keyword == null) {
          if (length.px != 0 || length.viewport) coordinates[axis] = _lenX(length);
          if (length.share != null) coordinates['${axis}Share'] = nx(length.share!);
        } else {
          final expr = shapeLengthExpression(axes[i]);
          if (expr == null) return null;
          coordinates[axis == 'x' ? 'resolveX' : 'resolveY'] = Fn('extent', Lit(expr, k: false));
        }
      }
      points.add(Call('ClipPoint', named: coordinates));
    }
    if (points.isEmpty) return null;
    _usesCssBox = true;
    return Call('PolygonClip', pos: [ListX(points)], named: {'evenOdd': evenOdd ? const Lit('true') : null});
  }

  /// CSS Masking 1 §5 & CSS Shapes 1 §3.1.1: `clip-path: inset(t [r [b [l]]] [round <radius>])`.
  /// Supports fixed/viewport lengths (including negative outsets like `inset(0px -100vmax)`)
  /// and percentage box shares via `css_box`'s `InsetClip` / `RoundInsetClip`.
  X? _insetClip(String? value, X child) {
    if (value == null || !value.contains('inset(')) return null;
    final parts = splitSpaces(value).where((p) => p != 'border-box').toList();
    if (parts.length != 1 || !parts.single.startsWith('inset(') || !parts.single.endsWith(')')) return null;
    final inner = parts.single.substring(6, parts.single.length - 1).trim();
    if (inner.isEmpty) return null;
    final tokens = splitSpaces(inner);
    final roundIdx = tokens.indexOf('round');
    final sideTokens = roundIdx < 0 ? tokens : tokens.sublist(0, roundIdx);
    if (sideTokens.isEmpty || sideTokens.length > 4) return null;

    final parsed = [for (final t in sideTokens) parseLen(t)];
    if (parsed.any((l) => l == null || l.keyword != null)) return null;
    final lens = [for (final l in parsed) l!];
    final top = lens[0];
    final right = lens.length > 1 ? lens[1] : top;
    final bottom = lens.length > 2 ? lens[2] : top;
    final left = lens.length > 3 ? lens[3] : right;

    final hasPx = [left, top, right, bottom].any((l) => l.px != 0 || l.viewport);
    final hasShare = [left, top, right, bottom].any((l) => (l.share ?? 0) != 0);
    X? edgeX(List<Len> sides, {required bool share}) {
      if (share) {
        final s = [for (final l in sides) l.share ?? 0.0];
        if (s.every((v) => v == 0)) return null;
        return Call('EdgeInsets.fromLTRB', pos: [for (final v in s) nx(v)]);
      }
      if (!hasPx) return null;
      return Call('EdgeInsets.fromLTRB', pos: [for (final l in sides) _lenX(l)]);
    }

    final pxInsets = edgeX([left, top, right, bottom], share: false);
    final shareInsets = hasShare ? edgeX([left, top, right, bottom], share: true) : null;

    if (roundIdx < 0) {
      _usesCssBox = true;
      return Call(
        'ClipRect',
        named: {
          'clipper': Call('InsetClip', named: {'px': pxInsets, 'share': shareInsets}),
          'child': child,
        },
      );
    }

    final radTokens = tokens.sublist(roundIdx + 1);
    if (radTokens.isEmpty || radTokens.contains('/')) return null;
    final radLens = [for (final t in radTokens) parseLen(t)];
    if (radLens.any((l) => l == null || l.keyword != null || l.viewport)) return null;
    final r0 = radLens[0]!;
    final r1 = radLens.length > 1 ? radLens[1]! : r0;
    final r2 = radLens.length > 2 ? radLens[2]! : r0;
    final r3 = radLens.length > 3 ? radLens[3]! : r1;
    X? radiusExpr(List<Len> cs, {required bool share}) {
      final vals = [for (final c in cs) share ? (c.share ?? 0.0) : c.px];
      if (vals.every((v) => v == 0)) return null;
      if (vals.every((v) => v == vals.first)) {
        return Call('BorderRadius.all', pos: [Call('Radius.circular', pos: [nx(vals.first)])]);
      }
      return Call(
        'BorderRadius.only',
        named: {
          'topLeft': vals[0] == 0 ? null : Call('Radius.circular', pos: [nx(vals[0])]),
          'topRight': vals[1] == 0 ? null : Call('Radius.circular', pos: [nx(vals[1])]),
          'bottomRight': vals[2] == 0 ? null : Call('Radius.circular', pos: [nx(vals[2])]),
          'bottomLeft': vals[3] == 0 ? null : Call('Radius.circular', pos: [nx(vals[3])]),
        },
      );
    }

    _usesCssBox = true;
    return Call(
      'ClipRRect',
      named: {
        'clipper': Call(
          'RoundInsetClip',
          named: {
            'px': pxInsets,
            'share': shareInsets,
            'borderRadius': radiusExpr([r0, r1, r2, r3], share: false),
            'borderRadiusShare': radiusExpr([r0, r1, r2, r3], share: true),
          },
        ),
        'child': child,
      },
    );
  }

  /// `mask-image` of one gradient (css-masking-1 7.1): what the box paints
  /// kept as far as the gradient's alpha says, over its border box.
  X? _maskGradient(Node n) {
    final v = n['mask-image'] ?? n['-webkit-mask-image'];
    if (v == null || v == 'none') return null;
    final layers = splitCommas(v).map((s) => s.trim()).toList();
    final layer = layers.first;
    X? g;
    if (layers.length == 1 && layer.startsWith('linear-gradient(')) g = _linearGradient(n, layer);
    if (layers.length == 1 && layer.startsWith('radial-gradient(')) g = _radialGradient(n, layer);
    if (layers.length == 1 && layer.startsWith('conic-gradient(')) g = _conicGradient(n, layer);
    if (g == null) {
      stats.gap('mask-image: ${layer.split('(').first}');
    }
    return g;
  }

  X _masked(X gradient, X body, {bool inBackdrop = false}) {
    if (inBackdrop) {
      // An enclosing backdrop or Blend already owns an isolated saveLayer
      // containing this element. Paint the mask directly into that layer via
      // BlendMode.dstIn rather than pushing a ShaderMaskLayer, which would
      // split the PaintingContext and drop the enclosing Blend / Backdrop.
      return Call('DecoratedBox', named: {
        'position': const Lit('DecorationPosition.foreground'),
        'decoration': Call('BoxDecoration', named: {
          'gradient': gradient,
          'backgroundBlendMode': const Lit('BlendMode.dstIn'),
        }),
        'child': body,
      });
    }
    return Call(
      'ShaderMask',
      named: {
        'blendMode': const Lit('BlendMode.dstIn'),
        'shaderCallback': Fn('rect', Then(gradient, '.createShader(rect)')),
        'child': body,
      },
      ctorConst: false,
    );
  }
}
