part of '../emitter.dart';

/// Background layers (css-backgrounds-3 2, css-images-3 3): pictures,
/// their size and place, and linear and radial gradients.
extension _Backgrounds on Emitter {
  /// The background layers, top one first: a picture (`url("picture:ID")`)
  /// as a [DecorationImage] and a `linear-gradient()` as a [LinearGradient].
  /// Whether a `background-size` states a zero length (`0px` or `0%`).
  /// CSS Backgrounds 3 §3.9: an image with zero width or height is not rendered.
  static bool _zeroSize(String size) => splitSpaces(size).any((t) {
    final l = parseLen(t);
    return l != null && ((l.isPx && l.px <= 0) || (l.share != null && l.share == 0 && l.px == 0));
  });

  /// Whether a `background-size` states a length under half a pixel.
  static bool _noPixel(String size) => splitSpaces(size).any((t) {
    final l = parseLen(t);
    return l != null && l.isPx && l.px < 0.5;
  });

  String _resolveStopColor(Node n, String color) {
    if (!color.toLowerCase().contains('currentcolor')) return color;
    final argb = _paintColorArgb(n, color);
    if (argb != null) return _hex(argb);
    final fg = _paintColorArgb(n, 'currentcolor');
    final rep = fg == null ? '#000000' : _hex(fg);
    return color.replaceAll(RegExp('currentcolor', caseSensitive: false), rep);
  }

  List<(String, X)> _backgroundLayers(Node n, {int minIndex = 0, int? maxIndex}) {
    final v = n['background-image'];
    if (v == null || v == 'none') return const [];
    final out = <(String, X)>[];
    final layers = splitCommas(v).map((s) => s.trim()).toList();
    String nth(String property, int i, String initial) {
      final all = splitCommas(n[property] ?? initial).map((s) => s.trim()).toList();
      return all.isEmpty ? initial : all[i % all.length];
    }

    final hi = maxIndex == null ? layers.length : math.min(maxIndex, layers.length);
    for (var i = minIndex; i < hi; i++) {
      final layer = layers[i];
      if (layer == 'none') continue;
      // Cut to the text, not the box: [_textClip].
      if (nth('background-clip', i, 'border-box') == 'text') continue;
      final url = RegExp(r'''^url\(\s*["']?picture:([^"')\s]+)["']?\s*\)$''').firstMatch(layer);
      if (url != null) {
        // A picture's tile that rounds to no pixel on a side paints nothing,
        // as Chrome has it (background-size-near-zero-png: 0.2px tiles over
        // a 100px box are white there, where the layer was drawn whole).
        if (_noPixel(nth('background-size', i, 'auto'))) continue;
        final id = url[1]!;
        _assetsOf(n).pictures.add(id);
        final path = _pictureFile(id);
        if (path != null && path.endsWith('.svg')) {
          final tile = _svgTile(
            n,
            path,
            origin: nth('background-origin', i, 'padding-box'),
            clip: nth('background-clip', i, 'border-box'),
            size: nth('background-size', i, 'auto'),
            x: nth('background-position-x', i, '0%'),
            y: nth('background-position-y', i, '0%'),
            repeat: nth('background-repeat', i, 'repeat'),
          );
          if (tile != null) {
            out.add(('tile', tile));
            continue;
          }
        } else if (path != null) {
          final tile = _rasterTile(
            n,
            id,
            origin: nth('background-origin', i, 'padding-box'),
            clip: nth('background-clip', i, 'border-box'),
            size: nth('background-size', i, 'auto'),
            x: nth('background-position-x', i, '0%'),
            y: nth('background-position-y', i, '0%'),
            repeat: nth('background-repeat', i, 'repeat'),
          );
          if (tile != null) {
            out.add(('tile', tile));
            continue;
          }
        }
        pictureIds.add(id);
        _usesPictures = true;
        final size = nth('background-size', i, 'auto');
        final image = _decorationImage(
          n,
          id,
          origin: nth('background-origin', i, 'padding-box'),
          size: size,
          x: nth('background-position-x', i, '0%'),
          y: nth('background-position-y', i, '0%'),
          repeat: nth('background-repeat', i, 'repeat'),
        );
        final parent = n.parent;
        if (size == 'cover' && parent != null && _isFlexBox(parent) &&
            (parent['justify-content'] == 'center' || (n['align-self'] ?? parent['align-items']) == 'center')) {
          // A centered flex item can start at half a CSS pixel. Blink snaps
          // the image's destination independently of the layout rectangle.
          // Paint the cover crop at its own origin, then place it as one tile.
          final (radius, _) = _radius(n);
          final decoration = Call('BoxDecoration', named: {'image': image, 'borderRadius': radius});
          final tile = _cssBox(Call('PictureTile', named: {
            'repeatX': const Lit('false'), 'repeatY': const Lit('false'),
            'child': Call('DecoratedBox', named: {'decoration': decoration}),
          }), 'a centered background picture snapped to its paint rectangle');
          _usesCssBox = true;
          out.add(('tile', Call('Positioned.fill', named: {'child': tile})));
        } else {
          out.add(('image', image));
        }
      } else if (layer.startsWith('linear-gradient(') ||
          layer.startsWith('repeating-linear-gradient(') ||
          layer.startsWith('radial-gradient(') ||
          layer.startsWith('repeating-radial-gradient(') ||
          layer.startsWith('conic-gradient(') ||
          layer.startsWith('repeating-conic-gradient(')) {
        // A gradient's is drawn over the whole area instead, as it was before
        // its tiles were laid ([_band]).
        final size = nth('background-size', i, 'auto');
        // CSS Backgrounds 3 §3.9: a zero width or height background image paints nothing.
        if (_zeroSize(size)) continue;
        final x = nth('background-position-x', i, '0%');
        final y = nth('background-position-y', i, '0%');
        final repeat = nth('background-repeat', i, 'repeat');
        final origin = nth('background-origin', i, 'padding-box');
        final clip = nth('background-clip', i, 'border-box');
        final info = _clipOriginInfo(n, repeat: repeat, origin: origin, clip: clip);
        final band = _band(
          n,
          size: _noPixel(size) ? 'auto' : size,
          x: x,
          y: y,
          repeat: repeat,
          origin: origin,
          clip: clip,
          omitBorderRadius: info.spacedClipMismatch,
        );
        final g = layer.contains('linear-gradient(')
            ? _linearGradient(n, layer, tile: band != null)
            : layer.contains('conic-gradient(')
            ? _conicGradient(n, layer)
            : _radialGradient(n, layer, tile: band != null);
        if (g != null) {
          if (band == null) {
            out.add(('gradient', g));
          } else if (info.spacedClipMismatch) {
            _usesCssBox = true;
            final decBox = Call(
              'DecoratedBox',
              named: {'decoration': Call('GradientBand', named: {'gradient': g, ...band})},
            );
            final (_, rounded) = _radius(n);
            final X clipped = rounded
                ? Call(
                    'ClipRRect',
                    named: {
                      'clipper': Call(
                        'RoundInsetClip',
                        named: {
                          'px': _insets(info.clipEdges),
                          'borderRadius': _innerRadius(n, info.clipEdges) ?? const Lit('BorderRadius.zero'),
                        },
                      ),
                      'child': decBox,
                    },
                  )
                : Call(
                    'ClipRect',
                    named: {
                      'clipper': Call('InsetClip', named: {'px': _insets(info.clipEdges)}),
                      'child': decBox,
                    },
                  );
            out.add(('tile', Call('Positioned.fill', named: {'child': clipped})));
          } else {
            _usesCssBox = true;
            out.add(('band', Call('GradientBand', named: {'gradient': g, ...band})));
          }
        }
      } else {
        stats.gap('background-image: ${layer.split('(').first}');
      }
    }
    return out;
  }

  static bool _isResetTextFill(String? v) {
    if (v == null) return false;
    final low = v.trim().toLowerCase();
    return low == 'initial' || low == 'revert' || low == 'revert-layer' || low == 'currentcolor';
  }

  static bool _isExplicitTextFill(String? v) {
    if (v == null) return false;
    final low = v.trim().toLowerCase();
    return low.isNotEmpty && low != 'inherit' && low != 'unset' && !_isResetTextFill(low);
  }

  /// Resolves the effective CSS glyph fill declaration for text run [t] at [node],
  /// honoring `-webkit-text-fill-color` inheritance, reset keywords (`initial` /
  /// `revert` / `currentcolor`), and precedence over `color`.
  ({String value, bool fromColor}) _effectiveTextFill(Map<String, String> t, {Node? node}) {
    if (t['_raw-fill'] == '1') return (value: t['color'] ?? '#000000', fromColor: true);
    final fromRun = t['-webkit-text-fill-color'];
    if (_isExplicitTextFill(fromRun)) return (value: fromRun!, fromColor: false);
    if (!_isResetTextFill(fromRun)) {
      for (Node? cur = node; cur != null; cur = cur.parent) {
        final styleFill = cur['-webkit-text-fill-color'];
        if (_isExplicitTextFill(styleFill)) return (value: styleFill!, fromColor: false);
        if (_isResetTextFill(styleFill)) break;
        final textFill = cur.text?['-webkit-text-fill-color'];
        if (_isExplicitTextFill(textFill)) return (value: textFill!, fromColor: false);
        if (_isResetTextFill(textFill)) break;
      }
    }
    return (value: t['color'] ?? node?['color'] ?? '#000000', fromColor: true);
  }

  /// Resolves the effective glyph fill ARGB for [t] at [node] without double-resolving
  /// `color-mix(..., currentcolor, ...)` declared on the `color` property itself.
  int? _effectiveTextFillArgb(Map<String, String> t, {Node? node}) {
    final fill = _effectiveTextFill(t, node: node);
    if (node == null) return cssColor(fill.value);
    if (fill.fromColor) {
      if (!fill.value.toLowerCase().contains('currentcolor')) return cssColor(fill.value);
      // On `color`, `currentcolor` refers to the parent's computed color; passing
      // `'currentcolor'` with `style: t` evaluates `t['color']` against `node.parent` once.
      return _paintColorArgb(node, 'currentcolor', style: t);
    }
    return _paintColorArgb(node, fill.value, style: t);
  }

  static const _solidTextClipLayer = '__bg_color_clip__';
  static const _upperOverlayPrefix = '__upper_overlay__:';
  static const _partialUpperPrefix = '__partial_upper__:';

  /// CSS Backgrounds 4: `background-color` is clipped by the final background
  /// layer's `background-clip` value (`clips[(imageCount - 1) % clips.length]`,
  /// where `imageCount` is the number of declared `background-image` layers, or
  /// `1` when none is declared).
  bool _bgColorClippedToText(Node n) {
    final rawClip = n['background-clip'];
    if (rawClip == null) return false;
    final clips = splitCommas(rawClip).map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty).toList();
    if (clips.isEmpty) return false;
    final v = n['background-image']?.trim();
    final layerCount = (v == null || v.isEmpty) ? 1 : splitCommas(v).length;
    return clips[(layerCount - 1) % clips.length] == 'text';
  }

  /// Summarizes stop opacities (and uniform constant ARGB if all stops are
  /// identical) for a supported CSS gradient [layer] on [n].
  /// Conservative on unresolvable stops (returns neither allTransparent nor allOpaque).
  ({bool allTransparent, bool allOpaque, int? uniformArgb}) _gradientAlphaSummary(Node n, String layer) {
    final open = layer.indexOf('(');
    if (open < 0 || !layer.endsWith(')')) return (allTransparent: false, allOpaque: false, uniformArgb: null);
    final args = splitCommas(layer.substring(open + 1, layer.length - 1)).map((s) => s.trim()).toList();
    if (args.isEmpty) return (allTransparent: false, allOpaque: false, uniformArgb: null);
    final isConic = layer.contains('conic-gradient(');
    final isRadial = !isConic && layer.contains('radial-gradient(');
    final (tokens, method) = _gradientPrelude(args.first);
    final head = tokens.join(' ');
    bool isHead;
    if (isConic) {
      isHead = method != null ||
          (tokens.isNotEmpty &&
              (tokens.first == 'from' || tokens.first == 'at') &&
              tokens.every((t) => cssColor(_resolveStopColor(n, t)) == null));
    } else if (isRadial) {
      isHead = method != null || tokens.every((t) => cssColor(_resolveStopColor(n, t)) == null);
    } else {
      isHead = method != null ||
          head.startsWith('to ') ||
          RegExp(r'^-?[\d.]+(deg|rad|turn|grad)$').hasMatch(head) ||
          head.isEmpty;
    }
    final stopArgs = isHead ? args.sublist(1) : args;
    final angleRe = RegExp(r'^-?(?:\d+\.?\d*|\.\d+)(?:deg|rad|grad|turn)$');
    var allTransparent = true;
    var allOpaque = true;
    var uniform = true;
    int? firstArgb;
    var stopCount = 0;
    for (final s in stopArgs) {
      final parts = splitSpaces(s);
      String? color;
      for (final p in parts) {
        if (isConic) {
          if (p.endsWith('%') || angleRe.hasMatch(p) || p == '0' || p == '0px') continue;
          color = p;
        } else {
          final l = parseLen(p);
          if (l != null && l.keyword == null) continue;
          color = p;
        }
      }
      if (color == null) continue;
      final argb = cssColor(_resolveStopColor(n, color));
      if (argb == null) return (allTransparent: false, allOpaque: false, uniformArgb: null);
      final a = (argb >>> 24) & 0xFF;
      if (a != 0) allTransparent = false;
      if (a != 0xFF) allOpaque = false;
      if (firstArgb == null) {
        firstArgb = argb;
      } else if (firstArgb != argb) {
        uniform = false;
      }
      stopCount++;
    }
    if (stopCount < 2) return (allTransparent: false, allOpaque: false, uniformArgb: null);
    return (allTransparent: allTransparent, allOpaque: allOpaque, uniformArgb: uniform ? firstArgb : null);
  }

  static bool _isSupportedGradientLayer(String layer) =>
      layer.contains('linear-gradient(') || layer.contains('radial-gradient(') || layer.contains('conic-gradient(');

  /// Whether a gradient layer covers 100% of its positioning area, accounting
  /// for `background-size`, `background-repeat`, and `background-position`
  /// (gradients have no intrinsic aspect ratio, so `auto`, `cover`, `contain`,
  /// and `>= 100%` all fill the box; repeating non-zero tiles also fill it).
  static bool _isFullBoxGradientCoverage({
    required String size,
    required String repeat,
    required String posX,
    required String posY,
  }) {
    final reps = splitSpaces(repeat.trim().toLowerCase());
    final (rx, ry) = switch (reps) {
      ['repeat-x'] => ('repeat', 'no-repeat'),
      ['repeat-y'] => ('no-repeat', 'repeat'),
      [final one] => (one, one),
      [final a, final b, ...] => (a, b),
      _ => ('repeat', 'repeat'),
    };
    final tokens = splitSpaces(size.trim().toLowerCase());
    final sx = tokens.isEmpty ? 'auto' : tokens[0];
    final sy = tokens.length > 1 ? tokens[1] : (sx == 'cover' || sx == 'contain' ? sx : 'auto');
    bool axisCovers(String s, String r, String pos, String near) {
      if (r == 'repeat' || r == 'round') return true;
      final sl = parseLen(s);
      final full = s == 'auto' || s == 'cover' || s == 'contain' || (sl != null && (sl.share ?? 0) >= 1.0 && sl.px >= 0);
      if (!full) return false;
      final p = pos.trim().toLowerCase();
      if (p.isEmpty || p == near || p == '0' || p == '0px' || p == '0%') return true;
      final exact100 = s == 'auto' || s == 'cover' || s == 'contain' || (sl != null && sl.share == 1.0 && sl.px == 0);
      if (exact100) {
        final pl = parseLen(p);
        if (p == 'center' || p == 'right' || p == 'bottom' || (pl != null && pl.share != null && pl.px == 0)) {
          return true;
        }
      }
      return false;
    }

    return axisCovers(sx, rx, posX, 'left') && axisCovers(sy, ry, posY, 'top');
  }

  /// Whether [cur] paints a fully opaque non-`text` box background (either an
  /// unclipped opaque `background-color` or an opaque full-box gradient) that
  /// occludes ancestor backgrounds behind it.
  bool _hasOpaqueBoxBackground(Node cur) {
    if (!_bgColorClippedToText(cur) && ((_paintColorArgb(cur, cur['background-color']) ?? 0) >>> 24) == 0xFF) {
      return true;
    }
    final v = cur['background-image']?.trim();
    if (v == null || v.isEmpty || v == 'none') return false;
    final layers = splitCommas(v).map((s) => s.trim()).toList();
    final clips = splitCommas(cur['background-clip'] ?? 'border-box').map((s) => s.trim().toLowerCase()).toList();
    final sizes = splitCommas(cur['background-size'] ?? 'auto').map((s) => s.trim().toLowerCase()).toList();
    final repeats = splitCommas(cur['background-repeat'] ?? 'repeat').map((s) => s.trim().toLowerCase()).toList();
    final posXs = splitCommas(cur['background-position-x'] ?? '0%').map((s) => s.trim().toLowerCase()).toList();
    final posYs = splitCommas(cur['background-position-y'] ?? '0%').map((s) => s.trim().toLowerCase()).toList();
    for (var i = 0; i < layers.length; i++) {
      final layer = layers[i];
      if (layer == 'none' || !_isSupportedGradientLayer(layer)) continue;
      final size = sizes.isEmpty ? 'auto' : sizes[i % sizes.length];
      if (_zeroSize(size)) continue;
      final repeat = repeats.isEmpty ? 'repeat' : repeats[i % repeats.length];
      final posX = posXs.isEmpty ? '0%' : posXs[i % posXs.length];
      final posY = posYs.isEmpty ? '0%' : posYs[i % posYs.length];
      if (!_isFullBoxGradientCoverage(size: size, repeat: repeat, posX: posX, posY: posY)) continue;
      final clip = clips.isEmpty ? 'border-box' : clips[i % clips.length];
      if (clip == 'text') continue;
      if (_gradientAlphaSummary(cur, layer).allOpaque) return true;
    }
    return false;
  }

  /// Returns the index in `background-image` of the topmost unoccluded visible
  /// `background-clip: text` layer (or `layers.length` when only
  /// `background-color` is clipped to text and unoccluded), or `null` if none
  /// exists or an opaque full-box non-`text` layer occludes it.
  int? _firstUnoccludedTextLayerIndex(Node n) {
    final v = n['background-image']?.trim();
    final layers = (v == null || v.isEmpty || v == 'none') ? const <String>[] : splitCommas(v).map((s) => s.trim()).toList();
    final clips = splitCommas(n['background-clip'] ?? 'border-box').map((s) => s.trim().toLowerCase()).toList();
    final sizes = splitCommas(n['background-size'] ?? 'auto').map((s) => s.trim().toLowerCase()).toList();
    final repeats = splitCommas(n['background-repeat'] ?? 'repeat').map((s) => s.trim().toLowerCase()).toList();
    final posXs = splitCommas(n['background-position-x'] ?? '0%').map((s) => s.trim().toLowerCase()).toList();
    final posYs = splitCommas(n['background-position-y'] ?? '0%').map((s) => s.trim().toLowerCase()).toList();
    for (var i = 0; i < layers.length; i++) {
      final layer = layers[i];
      if (layer == 'none') continue;
      final size = sizes.isEmpty ? 'auto' : sizes[i % sizes.length];
      if (_zeroSize(size)) continue;
      final clip = clips.isEmpty ? 'border-box' : clips[i % clips.length];
      if (clip != 'text') {
        final repeat = repeats.isEmpty ? 'repeat' : repeats[i % repeats.length];
        final posX = posXs.isEmpty ? '0%' : posXs[i % posXs.length];
        final posY = posYs.isEmpty ? '0%' : posYs[i % posYs.length];
        if (_isSupportedGradientLayer(layer) &&
            _isFullBoxGradientCoverage(size: size, repeat: repeat, posX: posX, posY: posY) &&
            _gradientAlphaSummary(n, layer).allOpaque) {
          return null;
        }
        continue;
      }
      if (!_isSupportedGradientLayer(layer)) return null;
      if (_gradientAlphaSummary(n, layer).allTransparent) continue;
      return i;
    }
    if (_bgColorClippedToText(n) && ((_paintColorArgb(n, n['background-color']) ?? 0) >>> 24) > 0) {
      return layers.length;
    }
    return null;
  }

  /// Whether [n] is a whole-box text-clipped element that also has non-`text`
  /// background layers painted ABOVE its text-clipped layer(s). Those upper box
  /// layers are emitted once on foreground `DecoratedBox`es in `_decorated`
  /// instead of being baked into `_textClip` (which would double-apply alpha!).
  bool _hasUpperBoxOverWholeBoxText(Node n) {
    if (identical(_canvasLayers[this], n)) return false;
    final firstIdx = _firstUnoccludedTextLayerIndex(n);
    if (firstIdx == null || firstIdx <= 0) return false;
    if (!_canWholeBoxTextClip(n)) return false;
    return _backgroundLayers(n, maxIndex: firstIdx).isNotEmpty;
  }

  /// Builds ALL visible non-`text` `Decoration`s (`BoxDecoration` /
  /// `GradientBand`) for an inline box (`InlineBox` / `InlineFrameSpan`) in
  /// **bottom-to-top** paint order:
  /// 1. Bottom solid `background-color` (if [paintColor] and not occluded by an
  ///    opaque full-box gradient above it),
  /// 2. Every visible non-`text` gradient layer in `[minIndex, maxIndex)` from
  ///    bottom to top (using `GradientBand` for partial/shifted/origin-inset
  ///    layers and `BoxDecoration` for full border-box layers),
  /// 3. Top [border] (merged onto the topmost unclipped `BoxDecoration` when
  ///    possible, or appended as a separate `BoxDecoration(border: ...)` above
  ///    `GradientBand`s), tagged with `hasBorder: true`.
  ///
  /// When a `background-repeat: space` gradient has `background-clip` differing
  /// from `background-origin`, tags that layer with its `clip` inset:
  /// - When [useFrameClip] is true (`InlineFrameSpan` / `InlineBox` telescoping),
  ///   passes `frameClip: clip` to `_band` so `GradientBand` spaces tiles over
  ///   `originInset - clip` while the frame box clips to `clip`.
  /// - When [useFrameClip] is false (foreground overlay widget stack), keeps
  ///   `bandInset = originInset` and omits `borderRadius` so the caller can clip
  ///   independently via `InsetClip` / `RoundInsetClip`.
  List<({Call dec, Edges? clip, bool hasBorder})> _inlineFrameDecorations(
    Node kn, {
    required bool paintColor,
    required String? bgRaw,
    required X? border,
    required X? radius,
    bool asPropColor = false,
    int minIndex = 0,
    int? maxIndex,
    bool useFrameClip = true,
  }) {
    final topDownGrads = <({X grad, Map<String, X?>? band, Edges? clip})>[];
    var occludedBelow = false;
    final v = kn['background-image']?.trim();
    if (v != null && v.isNotEmpty && v != 'none') {
      final layers = splitCommas(v).map((s) => s.trim()).toList();
      String nth(String prop, int i, String initial) {
        final raw = kn[prop];
        if (raw == null || raw.isEmpty) return initial;
        final all = splitCommas(raw).map((s) => s.trim().toLowerCase()).toList();
        return all.isEmpty ? initial : all[i % all.length];
      }

      final bor = _border(kn);
      final pad = _padding(kn);
      final hi = maxIndex == null ? layers.length : math.min(maxIndex, layers.length);
      for (var i = minIndex; i < hi; i++) {
        final layer = layers[i];
        if (layer == 'none' || !_isSupportedGradientLayer(layer)) continue;
        final size = nth('background-size', i, 'auto');
        if (_zeroSize(size)) continue;
        final clip = nth('background-clip', i, 'border-box');
        if (clip == 'text') continue;
        final alpha = _gradientAlphaSummary(kn, layer);
        if (alpha.allTransparent) continue;
        final repeat = nth('background-repeat', i, 'repeat');
        final posX = nth('background-position-x', i, '0%');
        final posY = nth('background-position-y', i, '0%');
        final origin = nth('background-origin', i, 'padding-box');
        final info = _clipOriginInfo(kn, repeat: repeat, origin: origin, clip: clip);
        final Edges? mismatchClip = info.spacedClipMismatch ? info.clipEdges : null;
        final Edges? frameClip = useFrameClip ? mismatchClip : null;
        final layerBand = _band(
          kn,
          size: _noPixel(size) ? 'auto' : size,
          x: posX,
          y: posY,
          repeat: repeat,
          origin: origin,
          clip: clip,
          frameClip: frameClip,
          omitBorderRadius: !useFrameClip && mismatchClip != null,
        );
        final g = layer.contains('linear-gradient(')
            ? _linearGradient(kn, layer, tile: layerBand != null)
            : layer.contains('radial-gradient(')
            ? _radialGradient(kn, layer, tile: layerBand != null)
            : _conicGradient(kn, layer);
        if (g == null) continue;
        topDownGrads.add((grad: g, band: layerBand, clip: mismatchClip));
        final fullBox = _isFullBoxGradientCoverage(size: size, repeat: repeat, posX: posX, posY: posY);
        final originInset = info.originInset;
        final reps = splitSpaces(repeat);
        final (rx, ry) = switch (reps) {
          ['repeat-x'] => ('repeat', 'no-repeat'),
          ['repeat-y'] => ('no-repeat', 'repeat'),
          [final one] => (one, one),
          [final a, final b, ...] => (a, b),
          _ => ('repeat', 'repeat'),
        };
        final coversOriginInset =
            ((originInset.l == 0 && originInset.r == 0) || rx == 'repeat' || rx == 'round') &&
            ((originInset.t == 0 && originInset.b == 0) || ry == 'repeat' || ry == 'round');
        final coversBorderBox =
            clip == 'border-box' || (clip == 'padding-box' && bor.isZero) || (clip == 'content-box' && bor.isZero && pad.isZero);
        if (alpha.allOpaque && fullBox && coversBorderBox && coversOriginInset) {
          occludedBelow = true;
          break;
        }
      }
    }
    final out = <({Call dec, Edges? clip, bool hasBorder})>[];
    if (!occludedBelow && paintColor && bgRaw != null) {
      final colorX = asPropColor ? _asProp('background-color', () => _paintColor(kn, bgRaw)) : _paintColor(kn, bgRaw);
      if (topDownGrads.isEmpty) {
        return [
          (
            dec: Call('BoxDecoration', named: {'color': colorX, 'border': border, 'borderRadius': radius}),
            clip: null,
            hasBorder: border != null,
          ),
        ];
      }
      out.add((dec: Call('BoxDecoration', named: {'color': colorX, 'borderRadius': radius}), clip: null, hasBorder: false));
    }
    for (final item in topDownGrads.reversed) {
      if (item.band != null) {
        _usesCssBox = true;
        out.add((
          dec: Call('GradientBand', named: {'gradient': item.grad, ...item.band!}),
          clip: item.clip,
          hasBorder: false,
        ));
      } else {
        out.add((dec: Call('BoxDecoration', named: {'gradient': item.grad, 'borderRadius': radius}), clip: null, hasBorder: false));
      }
    }
    if (border != null) {
      if (out.isNotEmpty &&
          out.last.clip == null &&
          out.last.dec.name == 'BoxDecoration' &&
          out.last.dec.named['border'] == null) {
        out[out.length - 1] = (
          dec: Call('BoxDecoration', named: {...out.last.dec.named, 'border': border}),
          clip: null,
          hasBorder: true,
        );
      } else {
        out.add((dec: Call('BoxDecoration', named: {'border': border, 'borderRadius': radius}), clip: null, hasBorder: true));
      }
    }
    return out;
  }

  /// Returns the visible top-to-bottom stack of `background-clip: text` layers
  /// on [n], respecting CSS Backgrounds 4 painting order across mixed
  /// `background-clip` values and skipping zero-size (`background-size: 0px`)
  /// and fully transparent layers:
  /// - An opaque full-box non-`text` layer (e.g. `border-box`) above a `text`
  ///   layer occludes every lower layer (returning `null` if no `text` layer
  ///   sat above it).
  /// - When [includeUpper] is true (non-whole-box fallback), any translucent
  ///   full-box non-`text` layer(s) above the text-clipped layer(s) are tagged
  ///   with [_upperOverlayPrefix] so [_textClipGradients] applies exact
  ///   Porter-Duff upper-overlay compensation (avoiding reversed z-order or
  ///   double-applied alpha for both opaque and translucent text layers).
  /// - When [includeUpper] is false (whole-box split path), upper non-`text`
  ///   layers are omitted here because `_decorated` paints them once on top.
  List<String>? _textClipLayers(Node n, {bool includeUpper = true}) {
    final topDown = <String>[];
    final pendingUpper = <String>[];
    var hasTextLayer = false;
    var occluded = false;
    final v = n['background-image']?.trim();
    if (v != null && v.isNotEmpty && v != 'none') {
      final layers = splitCommas(v).map((s) => s.trim()).toList();
      final clips = splitCommas(n['background-clip'] ?? 'border-box').map((s) => s.trim().toLowerCase()).toList();
      final sizes = splitCommas(n['background-size'] ?? 'auto').map((s) => s.trim().toLowerCase()).toList();
      final repeats = splitCommas(n['background-repeat'] ?? 'repeat').map((s) => s.trim().toLowerCase()).toList();
      final posXs = splitCommas(n['background-position-x'] ?? '0%').map((s) => s.trim().toLowerCase()).toList();
      final posYs = splitCommas(n['background-position-y'] ?? '0%').map((s) => s.trim().toLowerCase()).toList();
      for (var i = 0; i < layers.length; i++) {
        final layer = layers[i];
        if (layer == 'none') continue;
        final size = sizes.isEmpty ? 'auto' : sizes[i % sizes.length];
        if (_zeroSize(size)) continue;
        final clip = clips.isEmpty ? 'border-box' : clips[i % clips.length];
        if (clip != 'text') {
          if (_isSupportedGradientLayer(layer)) {
            final alpha = _gradientAlphaSummary(n, layer);
            if (alpha.allTransparent) continue;
            final repeat = repeats.isEmpty ? 'repeat' : repeats[i % repeats.length];
            final posX = posXs.isEmpty ? '0%' : posXs[i % posXs.length];
            final posY = posYs.isEmpty ? '0%' : posYs[i % posYs.length];
            final fullBox = _isFullBoxGradientCoverage(size: size, repeat: repeat, posX: posX, posY: posY);
            if (alpha.allOpaque && fullBox) {
              occluded = true;
              break;
            }
            if (includeUpper || hasTextLayer) {
              if (fullBox) {
                pendingUpper.add('$_upperOverlayPrefix$layer');
              } else {
                pendingUpper.add('$_partialUpperPrefix$i');
              }
            }
          }
          continue;
        }
        if (!_isSupportedGradientLayer(layer)) return null;
        final alpha = _gradientAlphaSummary(n, layer);
        if (alpha.allTransparent) continue;
        if (pendingUpper.isNotEmpty) {
          topDown.addAll(pendingUpper);
          pendingUpper.clear();
        }
        hasTextLayer = true;
        topDown.add(layer);
        if (alpha.allOpaque) {
          occluded = true;
          break;
        }
      }
    }
    final bgArgb = _bgColorClippedToText(n) ? (_paintColorArgb(n, n['background-color']) ?? 0) : 0;
    if (!occluded && (bgArgb >>> 24) > 0) {
      if (pendingUpper.isNotEmpty) {
        topDown.addAll(pendingUpper);
        pendingUpper.clear();
      }
      hasTextLayer = true;
      topDown.add(_solidTextClipLayer);
    }
    if (!hasTextLayer || topDown.isEmpty) return null;
    // Keep `_partialUpperPrefix` entries only when an opaque text layer sits
    // somewhere BELOW them (so an offscreen `Blend(srcOver)` + `Blend(dstIn)`
    // glyph composite has alpha == 1.0 with zero double alpha over InlineBox).
    if (topDown.any((l) => l.startsWith(_partialUpperPrefix))) {
      var seenOpaqueTextBelow = false;
      final filtered = <String>[];
      for (var i = topDown.length - 1; i >= 0; i--) {
        final l = topDown[i];
        if (l.startsWith(_partialUpperPrefix)) {
          if (seenOpaqueTextBelow) filtered.add(l);
          continue;
        }
        filtered.add(l);
        if (l == _solidTextClipLayer) {
          if ((bgArgb >>> 24) == 0xFF) seenOpaqueTextBelow = true;
        } else if (!l.startsWith(_upperOverlayPrefix)) {
          if (_gradientAlphaSummary(n, l).allOpaque) seenOpaqueTextBelow = true;
        }
      }
      return filtered.reversed.toList();
    }
    return topDown;
  }

  /// Whether every painted background layer on [n] clips strictly to `text`
  /// with supported gradients / solid `background-color` (so a plain inline
  /// `<span>` can stay in `Text.rich` without dropping into `InlineFlow`).
  bool _isPureTextClipBg(Node n) {
    final v = n['background-image']?.trim();
    if (v != null && v.isNotEmpty && v != 'none') {
      final layers = splitCommas(v).map((s) => s.trim()).toList();
      final clips = splitCommas(n['background-clip'] ?? 'border-box').map((s) => s.trim().toLowerCase()).toList();
      final sizes = splitCommas(n['background-size'] ?? 'auto').map((s) => s.trim().toLowerCase()).toList();
      for (var i = 0; i < layers.length; i++) {
        final layer = layers[i];
        if (layer == 'none') continue;
        final size = sizes.isEmpty ? 'auto' : sizes[i % sizes.length];
        if (_zeroSize(size)) continue;
        if (clips[i % clips.length] != 'text') return false;
        if (!_isSupportedGradientLayer(layer)) return false;
      }
    }
    if (((_paintColorArgb(n, n['background-color']) ?? 0) >>> 24) > 0 && !_bgColorClippedToText(n)) {
      return false;
    }
    return _textClipLayers(n) != null;
  }

  static bool _hasPartialUpperLayers(List<String> layers) =>
      layers.any((l) => l.startsWith(_partialUpperPrefix));

  /// Parses a non-repeating `linear-gradient(...)` with percentage stops into
  /// normalized `(head, angle, stops)` for exact multi-layer stop compensation.
  ({String head, double angle, List<(double pos, int argb)> stops})? _parseLinearGradientStops(Node n, String v) {
    if (!v.startsWith('linear-gradient(') || !v.endsWith(')')) return null;
    final args = splitCommas(v.substring(v.indexOf('(') + 1, v.length - 1)).map((s) => s.trim()).toList();
    if (args.isEmpty) return null;
    var angle = 180.0;
    var headStr = 'to bottom';
    final (tokens, method) = _gradientPrelude(args.first);
    if (method != null && _polar(method)) return null;
    final head = tokens.join(' ');
    var isHead = method != null;
    if (head.startsWith('to ')) {
      final sides = head.substring(3).split(RegExp(r'\s+')).toSet();
      final dx = sides.contains('left') ? -1.0 : (sides.contains('right') ? 1.0 : 0.0);
      final dy = sides.contains('top') ? -1.0 : (sides.contains('bottom') ? 1.0 : 0.0);
      angle = switch ((dx, dy)) {
        (0.0, -1.0) => 0,
        (1.0, 0.0) => 90,
        (0.0, 1.0) => 180,
        (-1.0, 0.0) => 270,
        (1.0, -1.0) => 45,
        (1.0, 1.0) => 135,
        (-1.0, 1.0) => 225,
        _ => 315,
      };
      headStr = head;
      isHead = true;
    } else if (RegExp(r'^-?[\d.]+(deg|rad|turn|grad)$').hasMatch(head)) {
      final d = double.parse(head.replaceAll(RegExp(r'[a-z]+$'), ''));
      angle = head.endsWith('grad')
          ? d * 0.9
          : head.endsWith('rad') && !head.endsWith('grad')
          ? d * 180 / 3.141592653589793
          : head.endsWith('turn')
          ? d * 360
          : d;
      headStr = head;
      isHead = true;
    } else if (head.isEmpty) {
      isHead = true;
    }
    angle = ((angle % 360) + 360) % 360;
    final stopArgs = isHead ? args.sublist(1) : args;
    final colors = <int>[];
    final given = <(double, double)?>[];
    for (final s in stopArgs) {
      final parts = splitSpaces(s);
      final lens = <Len>[];
      String? color;
      for (final p in parts) {
        final l = parseLen(p);
        if (l != null && l.keyword == null) {
          lens.add(l);
        } else {
          color = p;
        }
      }
      if (color == null) return null;
      final argb = cssColor(_resolveStopColor(n, color));
      if (argb == null) return null;
      if (lens.isEmpty) {
        colors.add(argb);
        given.add(null);
      } else {
        for (final l in lens.take(2)) {
          if (l.viewport || l.px != 0) return null;
          colors.add(argb);
          given.add((l.share ?? 0.0, 0.0));
        }
      }
    }
    if (colors.length < 2) return null;
    final filled = _fillStopsAt(given);
    return (
      head: headStr,
      angle: angle,
      stops: [for (var i = 0; i < colors.length; i++) (filled[i].$1, colors[i])],
    );
  }

  /// Evaluates premultiplied sRGB color along normalized linear stops at [t].
  /// When multiple stops coincide at [t] (CSS hard transition), returns the
  /// left-side color (`firstMatch`) when [fromRight] is `false` and the
  /// right-side color (`lastMatch`) when [fromRight] is `true`.
  static int _evalLinearStopsAt(List<(double pos, int argb)> stops, double t, {bool fromRight = false}) {
    int? firstMatch;
    int? lastMatch;
    for (final (p, c) in stops) {
      if ((p - t).abs() <= 1e-6) {
        firstMatch ??= c;
        lastMatch = c;
      }
    }
    if (firstMatch != null) return fromRight ? lastMatch! : firstMatch;
    if (t < stops.first.$1) return stops.first.$2;
    if (t > stops.last.$1) return stops.last.$2;

    var leftIdx = 0;
    for (var i = 0; i < stops.length; i++) {
      if (stops[i].$1 < t) {
        leftIdx = i;
      } else {
        break;
      }
    }
    final rightIdx = (leftIdx + 1).clamp(0, stops.length - 1);
    final (p0, c0) = stops[leftIdx];
    final (p1, c1) = stops[rightIdx];
    final span = p1 - p0;
    if (span <= 1e-6) return fromRight ? c1 : c0;
    final u = ((t - p0) / span).clamp(0.0, 1.0);
    final a0 = ((c0 >>> 24) & 0xFF) / 255.0;
    final a1 = ((c1 >>> 24) & 0xFF) / 255.0;
    final a = a0 + (a1 - a0) * u;
    if (a <= 1e-6) return 0;
    int ch(int shift) {
      final v0 = ((c0 >>> shift) & 0xFF) / 255.0;
      final v1 = ((c1 >>> shift) & 0xFF) / 255.0;
      return (((v0 * a0 * (1.0 - u) + v1 * a1 * u) / a) * 255.0).round().clamp(0, 255);
    }

    return ((a * 255.0).round().clamp(0, 255) << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0);
  }

  /// Algebraically compensates a bottom text layer (solid color, uniform
  /// gradient, or co-axial `linear-gradient`) under one or more full-box upper
  /// layers (containing at least one non-uniform `linear-gradient`), emitting
  /// one exact `LinearGradient` over the union of all stop positions.
  X? _compensateLinearGradientStack(
    Node n, {
    required String bottomLayer,
    int? bottomSolidArgb,
    required List<String> upperLayers,
  }) {
    double? refAngle;
    String? refHead;
    final parsedUppers = <({int? uniform, List<(double pos, int argb)>? stops})>[];
    for (final u in upperLayers) {
      final sum = _gradientAlphaSummary(n, u);
      if (sum.uniformArgb != null) {
        parsedUppers.add((uniform: sum.uniformArgb, stops: null));
        continue;
      }
      final parsed = _parseLinearGradientStops(n, u);
      if (parsed == null) return null;
      if (refAngle == null) {
        refAngle = parsed.angle;
        refHead = parsed.head;
        parsedUppers.add((uniform: null, stops: parsed.stops));
      } else if ((parsed.angle - refAngle).abs() <= 1e-3) {
        parsedUppers.add((uniform: null, stops: parsed.stops));
      } else if (((parsed.angle - refAngle).abs() - 180.0).abs() <= 1e-3) {
        parsedUppers.add((
          uniform: null,
          stops: [for (final s in parsed.stops.reversed) (1.0 - s.$1, s.$2)],
        ));
      } else {
        return null;
      }
    }
    if (refAngle == null || refHead == null) return null;

    int? bottomUniform;
    List<(double pos, int argb)>? bottomStops;
    if (bottomLayer == _solidTextClipLayer) {
      if (bottomSolidArgb == null || (bottomSolidArgb >>> 24) == 0) return null;
      bottomUniform = bottomSolidArgb;
    } else {
      final sum = _gradientAlphaSummary(n, bottomLayer);
      if (sum.uniformArgb != null) {
        bottomUniform = (bottomSolidArgb != null && (bottomSolidArgb >>> 24) > 0)
            ? _srcOverArgb(sum.uniformArgb!, bottomSolidArgb)
            : sum.uniformArgb!;
      } else {
        final parsed = _parseLinearGradientStops(n, bottomLayer);
        if (parsed == null) return null;
        if ((parsed.angle - refAngle).abs() <= 1e-3) {
          bottomStops = parsed.stops;
        } else if (((parsed.angle - refAngle).abs() - 180.0).abs() <= 1e-3) {
          bottomStops = [for (final s in parsed.stops.reversed) (1.0 - s.$1, s.$2)];
        } else {
          return null;
        }
      }
    }

    // Collect sorted stop positions across all layers (including 0.0 and 1.0,
    // plus midpoints of intervals where alpha changes so linear interpolation stays tight).
    final posSet = <double>[0.0, 1.0];
    void addPos(double p) {
      final clamped = p.clamp(0.0, 1.0);
      if (posSet.every((e) => (e - clamped).abs() > 1e-5)) posSet.add(clamped);
    }

    for (final u in parsedUppers) {
      if (u.stops case final st?) {
        for (final (p, _) in st) {
          addPos(p);
        }
      }
    }
    if (bottomStops != null) {
      for (final (p, _) in bottomStops) {
        addPos(p);
      }
    }
    posSet.sort();

    int evalUpper(double t, {bool fromRight = false}) {
      var acc = 0;
      for (var i = parsedUppers.length - 1; i >= 0; i--) {
        final u = parsedUppers[i];
        final c = u.uniform ?? _evalLinearStopsAt(u.stops!, t, fromRight: fromRight);
        acc = acc == 0 ? c : _srcOverArgb(c, acc);
      }
      return acc;
    }

    int evalBottom(double t, {bool fromRight = false}) {
      if (bottomUniform != null) return bottomUniform;
      final c = _evalLinearStopsAt(bottomStops!, t, fromRight: fromRight);
      return (bottomSolidArgb != null && (bottomSolidArgb >>> 24) > 0) ? _srcOverArgb(c, bottomSolidArgb) : c;
    }

    final synthStops = <String>[];
    for (var i = 0; i < posSet.length; i++) {
      final t = posSet[i];
      final xL = _compensateUpperOverlayArgb(evalBottom(t, fromRight: false), evalUpper(t, fromRight: false));
      final xR = _compensateUpperOverlayArgb(evalBottom(t, fromRight: true), evalUpper(t, fromRight: true));
      final pct = '${double.parse((t * 100.0).toStringAsFixed(4))}%';
      synthStops.add('${_argbToCssRgba(xL)} $pct');
      if (xR != xL) {
        synthStops.add('${_argbToCssRgba(xR)} $pct');
      }
      if (i + 1 < posSet.length) {
        final tNext = posSet[i + 1];
        final a0 = (evalUpper(t, fromRight: true) >>> 24) & 0xFF;
        final a1 = (evalUpper(tNext, fromRight: false) >>> 24) & 0xFF;
        if ((a0 - a1).abs() > 2 && (tNext - t) > 0.05) {
          final mid = (t + tNext) * 0.5;
          final xMid = _compensateUpperOverlayArgb(evalBottom(mid), evalUpper(mid));
          synthStops.add('${_argbToCssRgba(xMid)} ${double.parse((mid * 100.0).toStringAsFixed(4))}%');
        }
      }
    }
    return _linearGradient(n, 'linear-gradient($refHead, ${synthStops.join(', ')})');
  }

  /// Builds a word-sliced `Decoration` (`BoxDecoration` or `GradientBand`) for
  /// partial non-`text` background-image layer [layerIdx] on [owner], mapped
  /// onto the word's horizontal range `[sliceStart, sliceEnd]` (returns `null`
  /// when a non-repeating partial tile does not overlap this word at all).
  Call? _slicedPartialLayerDecoration(
    Node owner,
    int layerIdx, {
    required double sliceStart,
    required double sliceEnd,
    required bool rtl,
  }) {
    final v = owner['background-image']?.trim();
    if (v == null || v.isEmpty || v == 'none') return null;
    final layers = splitCommas(v).map((s) => s.trim()).toList();
    if (layerIdx < 0 || layerIdx >= layers.length) return null;
    final layer = layers[layerIdx];
    if (layer == 'none' || !_isSupportedGradientLayer(layer)) return null;
    String nth(String prop, String initial) {
      final raw = owner[prop];
      if (raw == null || raw.isEmpty) return initial;
      final all = splitCommas(raw).map((s) => s.trim().toLowerCase()).toList();
      return all.isEmpty ? initial : all[layerIdx % all.length];
    }

    final size = nth('background-size', 'auto');
    if (_zeroSize(size)) return null;
    final repeat = nth('background-repeat', 'repeat');
    final posX = nth('background-position-x', '0%');
    final posY = nth('background-position-y', '0%');
    final origin = nth('background-origin', 'padding-box');
    final clip = nth('background-clip', 'border-box');
    final pad = _padding(owner), bor = _border(owner);
    final reps = splitSpaces(repeat);
    final (rx, ry) = switch (reps) {
      ['repeat-x'] => ('repeat', 'no-repeat'),
      ['repeat-y'] => ('no-repeat', 'repeat'),
      [final one] => (one, one),
      [final a, final b, ...] => (a, b),
      _ => ('repeat', 'repeat'),
    };
    final tokens = splitSpaces(size);
    final sx = tokens.isEmpty ? 'auto' : tokens[0];
    final sy = tokens.length > 1 ? tokens[1] : (sx == 'cover' || sx == 'contain' ? sx : 'auto');
    (double?, double?) parseSide(String s) {
      if (s == 'auto' || s == 'cover' || s == 'contain') return (null, 1.0);
      final l = parseLen(s);
      if (l == null || l.keyword != null) return (null, null);
      return (l.share == null || l.px != 0 ? l.px : null, l.share);
    }

    final wSpec = parseSide(sx);
    final hSpec = (sy == 'auto' || sy == 'cover' || sy == 'contain') ? (null, 1.0) : parseSide(sy);
    final px = _tilePlace(posX, 'left', 'right') ?? (0.0, 0.0);
    final py = _tilePlace(posY, 'top', 'bottom') ?? (0.0, 0.0);
    final isSlice = (sliceStart > 1e-4 || sliceEnd < 1.0 - 1e-4) && (sliceEnd - sliceStart) > 1e-4;
    final sa = isSlice ? (rtl ? (1.0 - sliceEnd) : sliceStart) : 0.0;
    final sb = isSlice ? (rtl ? (1.0 - sliceStart) : sliceEnd) : 1.0;
    final sliceW = sb - sa;
    final g = layer.contains('linear-gradient(')
        ? _linearGradient(owner, layer, tile: true)
        : layer.contains('radial-gradient(')
        ? _radialGradient(owner, layer, tile: true)
        : _conicGradient(owner, layer);
    if (g == null) return null;

    X? b(bool flag) => flag ? const Lit('true') : null;
    final originInset = switch (origin) {
      'border-box' => Edges.zero,
      'content-box' => bor + pad,
      _ => bor,
    };

    // Universal exact owner-to-word `GradientBand` coordinate transform matching
    // `css_box`'s `GradientBand.bandOf`: maps the owner's positioning area
    // `(W_content + extraW, H_content + extraH)` (offset `(-leadX, -leadY)`
    // from content-box origin) directly onto word slice `[sa, sb]` of width
    // `W_word = sliceW * W_content` for any combination of fixed-px / percentage
    // sizes, positions, padding, borders, origins, and repeat modes.
    if ((wSpec.$1 != null || wSpec.$2 != null) && (hSpec.$1 != null || hSpec.$2 != null)) {
      final leadX = (pad.l + bor.l) - originInset.l;
      final extraW = (pad.h + bor.h) - originInset.h;
      final leadY = (pad.t + bor.t) - originInset.t;
      final extraH = (pad.v + bor.v) - originInset.v;

      final wf = wSpec.$2 ?? 0.0;
      final pxW = wSpec.$1 ?? 0.0;
      final x0 = px.$1;
      final dx0 = px.$2;

      final hf = hSpec.$2 ?? 0.0;
      final pxH = hSpec.$1 ?? 0.0;
      final y0 = py.$1;
      final dy0 = py.$2;

      // Exact conservative disjointness short-circuit for pure-percentage
      // `no-repeat` tiles so non-overlapping words stay on lightweight ShaderMask.
      if (isSlice && rx == 'no-repeat' && wf > 0 && pxW == 0 && dx0 == 0) {
        final origLeft = (1.0 - wf) * x0;
        final origRight = origLeft + wf;
        if (origRight <= sa + 1e-4 && origRight * extraW - leadX <= 1e-4) return null;
        if (origLeft >= sb - 1e-4 && origLeft * extraW - leadX >= -1e-4) return null;
        final fullVert = hf >= 1.0 && pxH == 0 && dy0 == 0 && leadY == 0 && extraH == 0;
        final isUniform = _gradientAlphaSummary(owner, layer).uniformArgb != null;
        if (origLeft <= sa + 1e-4 &&
            origRight >= sb - 1e-4 &&
            extraW == 0 &&
            leadX == 0 &&
            fullVert &&
            isUniform) {
          return Call('BoxDecoration', named: {'gradient': g});
        }
      }

      double? newWf = wf == 0.0 ? null : wf / sliceW;
      final newPxW = extraW * wf + pxW;
      final double xNew;
      final double dxNew;
      if ((sliceW - wf).abs() > 1e-4) {
        xNew = ((1.0 - wf) * x0 - sa) / (sliceW - wf);
        dxNew = dx0 - leadX + (extraW * (1.0 - wf) - pxW) * x0 + newPxW * xNew;
      } else if (((1.0 - wf) * x0 - sa).abs() < 1e-4) {
        // Exact percentage alignment (`origLeft == sa` with `wf == sliceW`):
        // the `W_word` linear term vanishes identically.
        newWf = 1.0;
        xNew = 0.0;
        dxNew = dx0 - leadX + (extraW * (1.0 - wf) - pxW) * x0;
      } else {
        // Equal-width tile (`sliceW == wf`) with non-zero proportional shift
        // (`origLeft != sa`, for ANY `dx0`, `pxW`, `extraW`, `leadX`): nudge
        // `newWf = 0.999` so `1 - newWf = 0.001` cleanly carries both the
        // exact `W_word` linear shift and constant pixel offset via `GradientBand`.
        newWf = 0.999;
        xNew = ((1.0 - wf) * x0 - sa) / (sliceW * 0.001);
        dxNew = dx0 - leadX + (extraW * (1.0 - wf) - pxW) * x0 + newPxW * xNew;
      }

      final double? newHf = hf == 0.0 ? null : hf;
      final newPxH = extraH * hf + pxH;
      final double yNew;
      final double dyNew;
      if ((1.0 - hf).abs() > 1e-4) {
        yNew = y0;
        dyNew = dy0 - leadY + (extraH * (1.0 - hf) - pxH) * y0 + newPxH * yNew;
      } else {
        yNew = 0.0;
        dyNew = dy0 - leadY - pxH * y0;
      }

      _usesCssBox = true;
      return Call(
        'GradientBand',
        named: {
          'gradient': g,
          'width': newPxW == 0 && newWf != null ? null : nx(_round6(newPxW)),
          'height': newPxH == 0 && newHf != null ? null : nx(_round6(newPxH)),
          'widthFactor': newWf == null ? null : nx(_round6(newWf)),
          'heightFactor': newHf == null ? null : nx(_round6(newHf)),
          'x': nx(_round6(xNew)),
          'y': nx(_round6(yNew)),
          'dx': nx(_round6(dxNew)),
          'dy': nx(_round6(dyNew)),
          'repeatX': b(rx == 'repeat' || rx == 'round'),
          'repeatY': b(ry == 'repeat' || ry == 'round'),
          'spaceX': b(rx == 'space'),
          'spaceY': b(ry == 'space'),
        },
      );
    }

    final band = _band(
      owner,
      size: _noPixel(size) ? 'auto' : size,
      x: posX,
      y: posY,
      repeat: repeat,
      origin: origin,
      clip: clip,
    );
    if (band == null) return Call('BoxDecoration', named: {'gradient': g});
    _usesCssBox = true;
    return Call('GradientBand', named: {'gradient': g, ...band});
  }

  /// Lowers a top-to-bottom [layers] list from [_textClipLayers] into Flutter
  /// `Gradient` expressions in **bottom-to-top** paint order, preserving exact
  /// per-layer CSS interleaving across arbitrary `text` and non-`text` box
  /// overlays:
  /// - Each `text` layer is compensated via [_compensateUpperOverlayArgb] ONLY
  ///   against the non-`text` box overlays sitting strictly ABOVE it in the
  ///   background stack (never against box overlays sitting below it).
  /// - When [_solidTextClipLayer] sits immediately below a `text` gradient with
  ///   no intervening box overlay, its ARGB is folded into that gradient's stops.
  /// - When one or more non-uniform translucent upper `linear-gradient`s sit
  ///   above a solid, uniform, or co-axial `linear-gradient` text layer,
  ///   [_compensateLinearGradientStack] evaluates exact compensated stops across
  ///   the union of all stop positions.
  List<X> _textClipGradients(Node n, List<String> layers) {
    if (layers.isEmpty) return const [];
    final runningUpper = <String>[];
    final entries = <({String layer, List<String> upperAbove})>[];
    for (final l in layers) {
      if (l.startsWith(_partialUpperPrefix)) {
        continue;
      }
      if (l.startsWith(_upperOverlayPrefix)) {
        runningUpper.add(l.substring(_upperOverlayPrefix.length));
      } else {
        entries.add((layer: l, upperAbove: List<String>.of(runningUpper)));
      }
    }
    if (entries.isEmpty) return const [];

    // Fold trailing `_solidTextClipLayer` into the preceding text gradient only
    // when no box overlay sits between them (`upperAbove.length` matches).
    int? foldedSolidUnderlay;
    if (entries.length >= 2 &&
        entries.last.layer == _solidTextClipLayer &&
        entries[entries.length - 2].upperAbove.length == entries.last.upperAbove.length) {
      foldedSolidUnderlay = _paintColorArgb(n, n['background-color']);
      entries.removeLast();
    }

    int? uniformUpperArgb(List<String> uppers) {
      if (uppers.isEmpty) return null;
      int? acc;
      for (var i = uppers.length - 1; i >= 0; i--) {
        final u = _gradientAlphaSummary(n, uppers[i]).uniformArgb;
        if (u == null) return null;
        acc = acc == null ? u : _srcOverArgb(u, acc);
      }
      return acc;
    }

    X? emitGradLayer(
      String layer, {
      int? underlayArgb,
      int? overlayArgb,
      int? solidBottomArgb,
    }) =>
        layer.contains('linear-gradient(')
            ? _linearGradient(
                n,
                layer,
                underlayArgb: underlayArgb,
                overlayArgb: overlayArgb,
                solidBottomArgb: solidBottomArgb,
              )
            : layer.contains('radial-gradient(')
            ? _radialGradient(
                n,
                layer,
                underlayArgb: underlayArgb,
                overlayArgb: overlayArgb,
                solidBottomArgb: solidBottomArgb,
              )
            : layer.contains('conic-gradient(')
            ? _conicGradient(
                n,
                layer,
                underlayArgb: underlayArgb,
                overlayArgb: overlayArgb,
                solidBottomArgb: solidBottomArgb,
              )
            : null;

    final bottomUp = <X>[];
    for (var i = entries.length - 1; i >= 0; i--) {
      final entry = entries[i];
      final uppers = entry.upperAbove;
      final overlayArgb = uniformUpperArgb(uppers);
      if (entry.layer == _solidTextClipLayer) {
        final underlay = _paintColorArgb(n, n['background-color']);
        if (underlay == null || (underlay >>> 24) == 0) continue;
        if (uppers.isNotEmpty && overlayArgb == null) {
          if (_compensateLinearGradientStack(n, bottomLayer: _solidTextClipLayer, bottomSolidArgb: underlay, upperLayers: uppers)
              case final g?) {
            bottomUp.add(g);
            continue;
          }
          if (uppers.length == 1) {
            final g = emitGradLayer(uppers.single, solidBottomArgb: underlay);
            if (g != null) {
              bottomUp.add(g);
              continue;
            }
          }
          if ((underlay >>> 24) == 0xFF) {
            final c = _color(_argbToCssRgba(underlay)) ??
                Lit('Color(0x${underlay.toRadixString(16).padLeft(8, '0').toUpperCase()})');
            bottomUp.add(Call('LinearGradient', named: {'colors': ListX([c, c])}));
            for (var j = uppers.length - 1; j >= 0; j--) {
              final g = emitGradLayer(uppers[j]);
              if (g != null) bottomUp.add(g);
            }
            continue;
          }
        }
        final eff = overlayArgb != null ? _compensateUpperOverlayArgb(underlay, overlayArgb) : underlay;
        final c = _color(_argbToCssRgba(eff)) ??
            Lit('Color(0x${eff.toRadixString(16).padLeft(8, '0').toUpperCase()})');
        bottomUp.add(Call('LinearGradient', named: {'colors': ListX([c, c])}));
        continue;
      }

      final bg = i == entries.length - 1 ? foldedSolidUnderlay : null;
      if (uppers.isNotEmpty && overlayArgb == null) {
        if (_compensateLinearGradientStack(n, bottomLayer: entry.layer, bottomSolidArgb: bg, upperLayers: uppers)
            case final g?) {
          bottomUp.add(g);
          continue;
        }
        final summary = _gradientAlphaSummary(n, entry.layer);
        int? entryUniform = summary.uniformArgb;
        if (entryUniform != null && bg != null && (bg >>> 24) > 0) {
          entryUniform = _srcOverArgb(entryUniform, bg);
        }
        if (entryUniform != null && uppers.length == 1) {
          final g = emitGradLayer(uppers.single, solidBottomArgb: entryUniform);
          if (g != null) {
            bottomUp.add(g);
            continue;
          }
        }
        final g = emitGradLayer(entry.layer, underlayArgb: bg);
        if (g != null) bottomUp.add(g);
        if (summary.allOpaque || (bg != null && (bg >>> 24) == 0xFF)) {
          for (var j = uppers.length - 1; j >= 0; j--) {
            final ug = emitGradLayer(uppers[j]);
            if (ug != null) bottomUp.add(ug);
          }
        }
        continue;
      }

      final g = emitGradLayer(entry.layer, underlayArgb: bg, overlayArgb: overlayArgb);
      if (g != null) bottomUp.add(g);
    }
    return bottomUp;
  }

  /// Whether [n]'s entire content body can safely be wrapped in a single
  /// whole-box `ShaderMask(BlendMode.srcIn)`: true only when [n] declares a
  /// single-layer `background-clip: text` gradient, contains transparent-fill
  /// text, and has zero child boxes/backgrounds/text-clips, replaced elements,
  /// color emoji runs, or non-transparent text runs that a whole-box
  /// `ShaderMask` would erroneously tint.
  bool _canWholeBoxTextClip(Node n) {
    final layers = _textClipLayers(n, includeUpper: false);
    if (layers == null || _hasPartialUpperLayers(layers) || _textClipGradients(n, layers).length != 1) return false;
    if (_display(n) == 'inline') return false;
    var hasTransparentText = false;

    bool checkSubtree(Node cur, {required bool isRoot}) {
      if (!isRoot) {
        if (_display(cur) == 'none') return true;
        if (cur.control != null ||
            const {'img', 'svg', 'canvas', 'video', 'hr', 'input', 'select', 'textarea', 'meter', 'progress'}
                .contains(cur.tag)) {
          return false;
        }
        // Any visible background-color or nested text-clip on a descendant
        // (including its own solid `background-clip: text`!) must NOT be
        // overwritten by an ancestor's whole-box ShaderMask.
        if ((_paintColorArgb(cur, cur['background-color']) ?? 0) >>> 24 != 0) {
          return false;
        }
        if (_textClipLayers(cur) != null) return false;
        final bgImg = cur['background-image'];
        if (bgImg != null && bgImg != 'none') return false;
        if (!_border(cur).isZero) return false;
        if (_drawsShadow(cur['box-shadow'], inset: false) || _drawsShadow(cur['box-shadow'], inset: true)) {
          return false;
        }
        final outStyle = cur['outline-style'];
        if (outStyle != null && outStyle != 'none' && outStyle != 'hidden' && outStyle != 'auto') return false;
      }
      var hasDirectText = false;
      for (final kid in cur.kids) {
        if (kid is Run) {
          if (_Text._emoji.hasMatch(kid.text)) return false;
          if (kid.text.trim().isNotEmpty) hasDirectText = true;
        } else if (kid is Node) {
          if (!checkSubtree(kid, isRoot: false)) return false;
        }
      }
      if (hasDirectText) {
        final argb = _effectiveTextFillArgb(cur.text ?? _inheritedText(cur), node: cur);
        if (argb == null || (argb >>> 24) != 0) return false;
        hasTransparentText = true;
      }
      return true;
    }

    final rootFill = _effectiveTextFillArgb(n.text ?? _inheritedText(n), node: n);
    final rootTransparent = rootFill != null && (rootFill >>> 24) == 0;
    return checkSubtree(n, isRoot: true) && (hasTransparentText || rootTransparent);
  }

  /// Nearest ancestor (or self) declaring visible supported `background-clip: text`
  /// layers, and whether that ancestor applies a whole-box `ShaderMask`.
  ({Node owner, List<String> layers, bool wholeBox})? _nearestTextClip(Node? node) {
    for (Node? cur = node; cur != null; cur = cur.parent) {
      if (_textClipLayers(cur) case final layers?) {
        return (owner: cur, layers: layers, wholeBox: _canWholeBoxTextClip(cur));
      }
      // An opaque intermediate box background (solid color or opaque full-box
      // gradient) paints over ancestor backgrounds.
      if (_hasOpaqueBoxBackground(cur)) {
        return null;
      }
    }
    return null;
  }

  /// `background-clip: text` (css-backgrounds-4 4.2.1): a layer cut to the
  /// box's text, painted under it. Where every painted descendant is
  /// transparent-fill text ([_canWholeBoxTextClip]), wrap [body] in a single
  /// `ClipRect(ShaderMask(srcIn))`. Where opaque child spans, nested
  /// text-clips, multi-layer translucent stacks, or opaque child boxes coexist
  /// with transparent text, leave [body] unmasked here so opaque descendants
  /// keep their real colors while `_buildPlainText` / `_inlineFlow` masks only
  /// the transparent text runs.
  X? _textClip(Node n, X? body) {
    if (body == null) return body;
    final splitUpper = _hasUpperBoxOverWholeBoxText(n);
    final layers = _textClipLayers(n, includeUpper: !splitUpper);
    if (layers == null) {
      final v = n['background-image'];
      if (v != null && v != 'none') {
        final imgLayers = splitCommas(v).map((s) => s.trim()).toList();
        final clips = splitCommas(n['background-clip'] ?? 'border-box').map((s) => s.trim().toLowerCase()).toList();
        final sizes = splitCommas(n['background-size'] ?? 'auto').map((s) => s.trim().toLowerCase()).toList();
        final i = [
          for (var i = 0; i < imgLayers.length; i++) i,
        ].firstWhere(
          (i) =>
              imgLayers[i] != 'none' &&
              !_zeroSize(sizes.isEmpty ? 'auto' : sizes[i % sizes.length]) &&
              clips[i % clips.length] == 'text' &&
              !_isSupportedGradientLayer(imgLayers[i]),
          orElse: () => -1,
        );
        if (i >= 0) {
          final fill = _effectiveTextFillArgb(n.text ?? _inheritedText(n), node: n);
          if (fill != null && (fill >>> 24) != 0xFF) {
            stats.gap('background-clip: text of ${imgLayers[i].split('(').first}');
          }
        }
      }
      return body;
    }
    final fill = _effectiveTextFillArgb(n.text ?? _inheritedText(n), node: n);
    if (fill != null && (fill >>> 24) != 0 && (fill >>> 24) != 0xFF) {
      stats.gap('background-clip: text under a fill not clear');
    }
    final grads = _textClipGradients(n, layers);
    if (grads.isEmpty) {
      if (fill != null && (fill >>> 24) != 0xFF) {
        stats.gap('background-clip: text of ${layers.first.split('(').first}');
      }
      return body;
    }
    if (!_canWholeBoxTextClip(n)) return body;
    final glyphs = Call(
      'ShaderMask',
      named: {
        'blendMode': const Lit('BlendMode.srcIn'),
        'shaderCallback': Fn('rect', Then(grads.single, '.createShader(rect)')),
        'child': body,
      },
      ctorConst: false,
    );
    // The background paints only inside this box. A glyph in a descendant
    // can overflow the border box even with a transparent text fill.
    return Call('ClipRect', named: {'child': glyphs});
  }

  /// A gradient layer whose `background-size` states a size on some axis
  /// (css-backgrounds-3 3.9): the named arguments of the [GradientBand]
  /// that lays it out as that TILE -- where `background-position` puts it
  /// (3.6), repeated as `background-repeat` says (3.4), in the box
  /// `background-origin` names (3.7) and cut to the one `background-clip`
  /// does (3.8). Null where the tile is the box: a gradient has no size of
  /// its own, so `auto`, `cover` and `contain` are the positioning area,
  /// which a [BoxDecoration] gradient covers already.
  ({Edges originInset, Edges clipEdges, bool needClip, bool spacedClipMismatch}) _clipOriginInfo(
    Node n, {
    required String repeat,
    required String origin,
    required String clip,
  }) {
    final bor = _border(n);
    final pad = _padding(n);
    final o = origin.toLowerCase();
    final c = clip.toLowerCase();
    final originInset = switch (o) {
      'border-box' => Edges.zero,
      'content-box' => bor + pad,
      _ => bor,
    };
    final clipEdges = switch (c) {
      'border-box' => Edges.zero,
      'content-box' => bor + pad,
      'padding-box' => bor,
      _ => Edges.zero,
    };
    final needClip = (c == 'padding-box' || c == 'content-box') && !clipEdges.isZero;
    final reps = splitSpaces(repeat.toLowerCase());
    final (rx, ry) = switch (reps) {
      ['repeat-x'] => ('repeat', 'no-repeat'),
      ['repeat-y'] => ('no-repeat', 'repeat'),
      [final one] => (one, one),
      [final a, final b, ...] => (a, b),
      _ => ('repeat', 'repeat'),
    };
    final clipDiffers =
        clipEdges.l != originInset.l ||
        clipEdges.t != originInset.t ||
        clipEdges.r != originInset.r ||
        clipEdges.b != originInset.b;
    final spacedClipMismatch = needClip && (rx == 'space' || ry == 'space') && clipDiffers;
    return (
      originInset: originInset,
      clipEdges: clipEdges,
      needClip: needClip,
      spacedClipMismatch: spacedClipMismatch,
    );
  }

  /// `background-size: 100% 1px; background-repeat: no-repeat` is a
  /// hairline along the top of a card, not the whole card in its colours.
  Map<String, X?>? _band(
    Node n, {
    required String size,
    required String x,
    required String y,
    required String repeat,
    required String origin,
    required String clip,
    Edges? frameClip,
    bool omitBorderRadius = false,
  }) {
    var sizes = splitSpaces(size);
    bool fills(String s) => s == 'auto' || s == 'cover' || s == 'contain';
    final info = _clipOriginInfo(n, repeat: repeat, origin: origin, clip: clip);
    final originInset = info.originInset;
    final clipEdges = info.clipEdges;
    final needClip = info.needClip;
    final spacedClipMismatch = info.spacedClipMismatch;
    if (sizes.every(fills)) {
      // A gradient fills the positioning area. Where that area is smaller
      // than the painting area, clipped to a smaller box (e.g. `background-clip:
      // content-box`), or displaced by a non-zero px background-position
      // (e.g. `background-size: contain; background-position: 100px 0`), a
      // full-box BoxDecoration shader cannot represent the offset/clipped tile.
      final pxCheck = _tilePlace(x, 'left', 'right');
      final pyCheck = _tilePlace(y, 'top', 'bottom');
      final shifted = (pxCheck != null && pxCheck.$2 != 0) || (pyCheck != null && pyCheck.$2 != 0);
      if (originInset.isZero && !needClip && !shifted) return null;
      sizes = ['auto'];
    }
    // One value: the height is `auto`, which for a gradient is the area's.
    (double?, double?)? side(String s) {
      if (s == 'auto') return (null, null);
      final l = parseLen(s);
      if (l == null || l.keyword != null) return null;
      return (l.share == null || l.px != 0 ? l.px : null, l.share);
    }

    final w = side(sizes[0]), h = side(sizes.length > 1 ? sizes[1] : 'auto');
    if (w == null || h == null) {
      stats.gap('background-size: $size');
      return null;
    }
    final px = _tilePlace(x, 'left', 'right'), py = _tilePlace(y, 'top', 'bottom');
    if (px == null || py == null) {
      stats.gap('background-position: $x $y');
      return null;
    }
    final reps = splitSpaces(repeat);
    final (rx, ry) = switch (reps) {
      ['repeat-x'] => ('repeat', 'no-repeat'),
      ['repeat-y'] => ('no-repeat', 'repeat'),
      [final one] => (one, one),
      [final a, final b, ...] => (a, b),
      _ => ('repeat', 'repeat'),
    };
    if (rx == 'round' || ry == 'round') stats.gap('background-repeat: round on a gradient');
    var (wPx, wShare) = w;
    var (hPx, hShare) = h;
    var (xFrac, dxVal) = px;
    var (yFrac, dyVal) = py;
    var bandInset = originInset;
    var clipInset = false;
    X? bandRadius;
    if (frameClip != null) {
      // InlineFrameSpan already insets the painted frame box to `frameClip`,
      // so expressing `originInset` relative to `frameClip` gives the exact
      // positioning area (including negative edges when origin is larger than
      // clip) while the frame box and GradientBand clip to `frameClip`.
      bandInset = Edges(
        originInset.l - frameClip.l,
        originInset.t - frameClip.t,
        originInset.r - frameClip.r,
        originInset.b - frameClip.b,
      );
      clipInset = false;
      bandRadius = omitBorderRadius ? null : _innerRadius(n, frameClip);
    } else if (spacedClipMismatch) {
      // Keep `bandInset = originInset` and `clipInset = false` so
      // `GradientBand.copies` distributes spaced tiles across `originInset`;
      // the caller clips the painted band independently to `clipEdges`.
      bandInset = originInset;
      clipInset = false;
      bandRadius = omitBorderRadius ? null : _radius(n).$1;
    } else if (needClip) {
      clipInset = true;
      bandInset = clipEdges;
      final dL = clipEdges.l - originInset.l;
      final dR = clipEdges.r - originInset.r;
      final dH = dL + dR;
      final dT = clipEdges.t - originInset.t;
      final dB = clipEdges.b - originInset.b;
      final dV = dT + dB;
      if (dL != 0 || dR != 0 || dT != 0 || dB != 0) {
        if (dH != 0) {
          if (wPx == null && wShare == null) {
            wShare = 1.0;
            wPx = dH;
          } else if (wShare != null) {
            final nextW = (wPx ?? 0.0) + wShare * dH;
            wPx = nextW.abs() < 1e-6 ? null : nextW;
          }
        }
        if (dV != 0) {
          if (hPx == null && hShare == null) {
            hShare = 1.0;
            hPx = dV;
          } else if (hShare != null) {
            final nextH = (hPx ?? 0.0) + hShare * dV;
            hPx = nextH.abs() < 1e-6 ? null : nextH;
          }
        }
        dxVal = dxVal + dH * xFrac - dL;
        dyVal = dyVal + dV * yFrac - dT;
      }
      bandRadius = omitBorderRadius ? null : _radius(n).$1;
    } else {
      if (clip != 'border-box' && clip != 'padding-box' && clip != 'content-box') {
        stats.gap('background-clip: $clip over background-origin: $origin');
      }
      bandRadius = omitBorderRadius ? null : _radius(n).$1;
    }
    X? b(bool v) => v ? const Lit('true') : null;
    return {
      'width': wPx == null ? null : nx(_round6(wPx)),
      'height': hPx == null ? null : nx(_round6(hPx)),
      'widthFactor': wShare == null ? null : nx(_round6(wShare)),
      'heightFactor': hShare == null ? null : nx(_round6(hShare)),
      'x': nx(_round6(xFrac)),
      'y': nx(_round6(yFrac)),
      'dx': nx(_round6(dxVal)),
      'dy': nx(_round6(dyVal)),
      'inset': bandInset.isZero ? null : _insets(bandInset),
      'borderRadius': bandRadius,
      'repeatX': b(rx == 'repeat' || rx == 'round'),
      'repeatY': b(ry == 'repeat' || ry == 'round'),
      'spaceX': b(rx == 'space'),
      'spaceY': b(ry == 'space'),
      'clipInset': b(clipInset),
    };
  }

  /// A tile's position on one axis (css-backgrounds-3 3.6): a share of the
  /// room the tile leaves and a length on top; from the far side with
  /// `right` or `bottom` and an offset. Null where it is neither.
  (double, double)? _tilePlace(String p, String near, String far) {
    final t = splitSpaces(p);
    double? key(String k) => k == near ? 0 : (k == far ? 1 : (k == 'center' ? 0.5 : null));
    if (t.length == 1) {
      final k = key(t[0]);
      if (k != null) return (k, 0);
      final l = parseLen(t[0]);
      if (l == null || l.keyword != null) return null;
      return (l.share ?? 0, l.px);
    }
    if (t.length == 2) {
      final k = key(t[0]), l = parseLen(t[1]);
      if (k == null || l == null || l.keyword != null) return null;
      return k == 1 ? (1 - (l.share ?? 0), -l.px) : ((l.share ?? 0), l.px);
    }
    return null;
  }

  /// A picture layer drawn from an svg file (`background-image:
  /// url(pattern.svg)`, css-backgrounds-3 3): the svg as the page's other
  /// svgs are drawn, in a [PictureTile] laid over the box under its content
  /// ([_decorated]). A [DecorationImage] draws an [ImageProvider], which an
  /// svg is not, so the layer was not drawn at all. The tile is css-images-3
  /// 5.3's default sizing (css-backgrounds-3 3.9): `auto` is the svg's
  /// natural size where its width and height attributes give one, else its
  /// shape at the largest the area holds (`contain`), else the area; a
  /// side stated with the other `auto` takes the other through the shape,
  /// else the natural length, else the area's. It is placed (3.6), repeated
  /// (3.4) and laid in the box `background-origin` names (3.7), a
  /// [Positioned] that box's insets in. Null where it cannot be said here,
  /// and the layer is read as any other picture's.
  X? _svgTile(
    Node n,
    String path, {
    required String size,
    required String x,
    required String y,
    required String repeat,
    required String origin,
    required String clip,
  }) {
    final markup = _svgFiles.putIfAbsent(path, () => File(path).readAsStringSync());
    if (markup == null) return null;
    return _pictureTile(
      n,
      () => _svgPicture(markup),
      _svgDims(markup),
      size: size,
      x: x,
      y: y,
      repeat: repeat,
      origin: origin,
      clip: clip,
    );
  }

  /// A raster picture layer that a [DecorationImage] cannot place, drawn
  /// as [_svgTile] draws an svg's, from the file's natural size: a
  /// DecorationImage lays its picture in the BORDER box and places it by a
  /// share alone, where CSS lays it in the box `background-origin` names
  /// (3.7, the padding box unless stated: under a 1px border a picture
  /// starts a pixel in) and moves it by a length too (3.6); it has no
  /// `round` or `space` (3.4), nor a size two shares of the box
  /// ([_tileScale]). Null where none of those is so, or the size is not
  /// known, and the layer stays a DecorationImage.
  X? _rasterTile(
    Node n,
    String id, {
    required String size,
    required String x,
    required String y,
    required String repeat,
    required String origin,
    required String clip,
  }) {
    final cut = switch (origin) {
      'border-box' => Edges.zero,
      'content-box' => _border(n) + _padding(n),
      _ => _border(n),
    };
    bool byLength(String p) => splitSpaces(p).any((t) {
      final l = parseLen(t);
      return l != null && l.keyword == null && l.px != 0;
    });
    final placed = !cut.isZero || byLength(x) || byLength(y) || RegExp(r'round|space').hasMatch(repeat);
    final sized = !const {'cover', 'contain', '100% 100%', '100%', '100% auto', 'auto 100%', 'auto', 'auto auto'}.contains(size) &&
        _tileScale(n, id, size, origin) == null;
    if (!placed && !sized) return null;
    final natural = _pictureSize(id);
    if (natural == null || natural.$1 <= 0 || natural.$2 <= 0) return null;
    final tile = _pictureTile(
      n,
      () => Call(
        'Image',
        named: {
          'image': Call('pictures', pos: [_assetLiteral(n, id)], ctorConst: false),
          'fit': const Lit('BoxFit.fill'),
        },
        ctorConst: false,
      ),
      (natural.$1, natural.$2, natural.$1 / natural.$2),
      size: size,
      x: x,
      y: y,
      repeat: repeat,
      origin: origin,
      clip: clip,
    );
    if (tile != null) {
      pictureIds.add(id);
      _usesPictures = true;
    }
    return tile;
  }

  /// A picture layer as a [PictureTile] of [child] (built only when the
  /// tile is: an svg's markup is kept in the file once drawn), [natural]
  /// its natural width, height and ratio where known: see [_svgTile].
  X? _pictureTile(
    Node n,
    X? Function() child,
    (double?, double?, double?) natural, {
    required String size,
    required String x,
    required String y,
    required String repeat,
    required String origin,
    required String clip,
  }) {
    final (nw, nh, ratio) = natural;
    final bor = _border(n);
    final inset = switch (origin) {
      'border-box' => Edges.zero,
      'content-box' => bor + _padding(n),
      _ => bor,
    };
    final sizes = splitSpaces(size);
    double? w, h, wf, hf;
    if (sizes.length == 1 && (sizes[0] == 'contain' || sizes[0] == 'cover')) {
      if (sizes[0] == 'cover' && ratio != null) {
        // The shape at the smallest size that covers the area: which side
        // the area fills is the area's shape against the picture's.
        final bw = _bb(n, 'width', horizontal: true), bh = _bb(n, 'height', horizontal: false);
        if (bw == null || bh == null || !bw.isPx || !bh.isPx) return null;
        final aw = bw.px - inset.h, ah = bh.px - inset.v;
        if (aw <= 0 || ah <= 0) return null;
        if (aw / ah > ratio) {
          w = aw;
          h = aw / ratio;
        } else {
          h = ah;
          w = ah * ratio;
        }
      }
      // `contain` (or `cover` of a picture with no shape): the tile's own
      // contain, through the ratio, else the area.
    } else {
      (double?, double?)? side(String s) {
        if (s == 'auto') return (null, null);
        final l = parseLen(s);
        if (l == null || l.keyword != null || l.viewport) return null;
        return (l.share == null || l.px != 0 ? l.px : null, l.share);
      }

      final a = side(sizes[0]), b = side(sizes.length > 1 ? sizes[1] : 'auto');
      if (a == null || b == null) return null;
      (w, wf) = a;
      (h, hf) = b;
      final autoW = w == null && wf == null, autoH = h == null && hf == null;
      if (autoW && autoH) {
        w = nw;
        h = nh;
      } else if (autoH && ratio == null) {
        h = nh;
      } else if (autoW && ratio == null) {
        w = nw;
      }
    }
    // A tile less than a pixel on a side: Chrome draws none
    // (background-size-near-zero-svg, 0.2px), where the tile would draw the
    // picture at its own size; the layer is read as before.
    if ((w != null && w < 1) || (h != null && h < 1)) return null;
    final px = _tilePlace(x, 'left', 'right'), py = _tilePlace(y, 'top', 'bottom');
    if (px == null || py == null) return null;
    final reps = splitSpaces(repeat);
    final (rx, ry) = switch (reps) {
      ['repeat-x'] => ('repeat', 'no-repeat'),
      ['repeat-y'] => ('no-repeat', 'repeat'),
      [final one] => (one, one),
      [final a, final b, ...] => (a, b),
      _ => ('repeat', 'repeat'),
    };
    // Drawn in the box `background-clip` names, laid out in the origin's
    // inside it (PictureTile.inset): a picture covering the padding box
    // shows under a clear border too. `border-area` (css-backgrounds-4) and
    // the like are read as before.
    final Edges clipBox;
    switch (clip) {
      case 'border-box':
        clipBox = Edges.zero;
      case 'padding-box':
        clipBox = bor;
      case 'content-box':
        clipBox = bor + _padding(n);
      default:
        return null;
    }
    // A rounded box cuts its layers to its curve (css-backgrounds-3 5.3):
    // the border box's here; an inner box's curve is not, and is read as
    // before.
    final (radius, rounded) = _radius(n);
    if (rounded && !clipBox.isZero) return null;
    final svg = child();
    if (svg == null) return null;
    final area = Edges(inset.l - clipBox.l, inset.t - clipBox.t, inset.r - clipBox.r, inset.b - clipBox.b);
    _usesCssBox = true;
    X? b(bool v) => v ? const Lit('true') : null;
    X? d(double? v) => v == null ? null : nx(_round6(v));
    final tile = Call(
      'PictureTile',
      named: {
        'width': d(w),
        'height': d(h),
        'widthFactor': d(wf),
        'heightFactor': d(hf),
        'ratio': d(ratio),
        'x': px.$1 == 0 ? null : d(px.$1),
        'y': py.$1 == 0 ? null : d(py.$1),
        'dx': px.$2 == 0 ? null : d(px.$2),
        'dy': py.$2 == 0 ? null : d(py.$2),
        'repeatX': rx == 'no-repeat' ? const Lit('false') : null,
        'repeatY': ry == 'no-repeat' ? const Lit('false') : null,
        'roundX': b(rx == 'round'),
        'roundY': b(ry == 'round'),
        'spaceX': b(rx == 'space'),
        'spaceY': b(ry == 'space'),
        'inset': area.isZero ? null : _insets(area),
        'child': svg,
      },
    );
    return Call(
      'Positioned.fill',
      named: {
        'left': clipBox.l == 0 ? null : nx(clipBox.l),
        'top': clipBox.t == 0 ? null : nx(clipBox.t),
        'right': clipBox.r == 0 ? null : nx(clipBox.r),
        'bottom': clipBox.b == 0 ? null : nx(clipBox.b),
        'child': rounded ? Call('ClipRRect', named: {'borderRadius': radius, 'child': tile}) : tile,
      },
    );
  }

  /// A position along one axis (`left`, `42%`) as an alignment, -1 to 1.
  double? _along(String p) => switch (p) {
    'left' || 'top' => -1,
    'center' => 0,
    'right' || 'bottom' => 1,
    _ => () {
      final l = parseLen(p);
      if (l == null || l.keyword != null) return null;
      if (l.px != 0) stats.gap('position in px');
      return (l.share ?? 0) * 2 - 1;
    }(),
  };

  X _decorationImage(
    Node n,
    String id, {
    required String size,
    required String x,
    required String y,
    required String repeat,
    required String origin,
  }) {
    var fit = switch (size) {
      'cover' => 'BoxFit.cover',
      'contain' => 'BoxFit.contain',
      '100% 100%' => 'BoxFit.fill',
      '100%' || '100% auto' => 'BoxFit.fitWidth',
      'auto 100%' => 'BoxFit.fitHeight',
      'auto' || 'auto auto' => 'BoxFit.none',
      _ => null,
    };
    double? scale;
    if (fit == null) {
      scale = _tileScale(n, id, size, origin);
      if (scale != null) {
        fit = 'BoxFit.none';
      } else {
        stats.gap('background-size: $size');
      }
    }
    final ax = _along(x) ?? -1, ay = _along(y) ?? -1;
    final rep = switch (repeat) {
      'repeat' || 'repeat repeat' => 'ImageRepeat.repeat',
      'repeat-x' || 'repeat no-repeat' => 'ImageRepeat.repeatX',
      'repeat-y' || 'no-repeat repeat' => 'ImageRepeat.repeatY',
      _ => null,
    };
    return Call(
      'DecorationImage',
      named: {
        'image': Call('pictures', pos: [_assetLiteral(n, id)], ctorConst: false),
        'fit': Lit(fit ?? 'BoxFit.cover'),
        'scale': scale == null || scale == 1 ? null : nx(_round6(scale)),
        'alignment': _alignment(ax, ay),
        'repeat': fit == 'BoxFit.cover' || fit == 'BoxFit.fill' || rep == null ? null : Lit(rep),
        'filterQuality': size == 'cover' && _coverUsesFullImage(n, id) ? const Lit('FilterQuality.low') : null,
      },
    );
  }

  // A cover image scales by the larger axis. If either known side exceeds
  // half the source, Blink samples the original with bilinear filtering.
  // Flutter's medium sampling also blends in a half-resolution mip level.
  bool _coverUsesFullImage(Node n, String id) {
    if ((n['image-rendering'] ?? 'auto') != 'auto') return false;
    final natural = _pictureSize(id);
    if (natural == null) return false;
    final width = _bb(n, 'width', horizontal: true);
    final height = _bb(n, 'height', horizontal: false);
    return (width != null && width.isPx && width.px > natural.$1 / 2) ||
        (height != null && height.isPx && height.px > natural.$2 / 2);
  }

  /// A picture tile of [size] (css-backgrounds-3 3.9) as the
  /// [DecorationImage.scale] that draws it so, natural px over drawn px:
  /// one side stated and the other `auto`, which keeps the picture's shape,
  /// or both in that shape. A share is of the box the background is
  /// positioned in (3.7), where the box's size is known here. Null where
  /// not: `background-size: 180% auto` on a 52px avatar is the face, not
  /// the whole photo [BoxFit.cover] gives.
  double? _tileScale(Node n, String id, String size, String origin) {
    // The scale is of the file's pixels, which the picture is drawn from.
    final path = _pictureFile(id);
    final natural = path == null || path.endsWith('.svg')
        ? null
        : _rasterFiles.putIfAbsent(path, () => _readRaster(path));
    if (natural == null || natural.$1 <= 0 || natural.$2 <= 0) return null;
    final s = splitSpaces(size);
    final cut = switch (origin) {
      'border-box' => Edges.zero,
      'content-box' => _border(n) + _padding(n),
      _ => _border(n),
    };
    double? side(String t, {required bool horizontal}) {
      if (t == 'auto') return null;
      final l = parseLen(t);
      if (l == null || l.keyword != null || l.viewport) return double.nan;
      if (l.share == null) return l.px;
      final box = _bb(n, horizontal ? 'width' : 'height', horizontal: horizontal);
      if (box == null || !box.isPx) return double.nan;
      return l.share! * (box.px - (horizontal ? cut.h : cut.v)) + l.px;
    }

    final w = side(s[0], horizontal: true), h = side(s.length > 1 ? s[1] : 'auto', horizontal: false);
    if ((w?.isNaN ?? false) || (h?.isNaN ?? false)) return null;
    if (w == null && h == null) return 1;
    final byW = w == null ? null : natural.$1 / w, byH = h == null ? null : natural.$2 / h;
    if (byW != null && byH != null && (byW - byH).abs() > 1e-3 * byW) return null;
    final scale = byW ?? byH!;
    return scale > 0 && scale.isFinite ? scale : null;
  }

  /// Remove an interpolation method from the prelude. An `in` nested in
  /// a color-mix() stop belongs to that color (CSS Images 4, gradients).
  (List<String>, String?) _gradientPrelude(String first) {
    final words = splitSpaces(first);
    final i = words.indexOf('in');
    if (i < 0 || i + 1 >= words.length) return (words, null);
    final end = i + 3 < words.length && words[i + 3] == 'hue' ? i + 4 : i + 2;
    final method = words.sublist(i, end).join(' ');
    if (_polar(method)) stats.gap('gradient interpolation $method');
    words.removeRange(i, end);
    return (words, method);
  }

  /// `linear-gradient()` (css-images-3 3.1). The gradient line runs through
  /// the centre at the angle (0deg up, clockwise) and is as long as the box
  /// is across it, so the corners get the first and the last stop; Flutter's
  /// line is begin to end in the box's own units, which is the same line
  /// where the box's size is known (and a right angle on any box), and the
  /// one for a square box elsewhere.
  X? _linearGradient(Node n, String v, {bool tile = false, int? underlayArgb, int? overlayArgb, int? solidBottomArgb}) {
    final repeating = v.startsWith('repeating-');
    final args = splitCommas(v.substring(v.indexOf('(') + 1, v.length - 1)).map((s) => s.trim()).toList();
    if (args.isEmpty) return null;
    var angle = 180.0;
    X? toward;
    final (tokens, method) = _gradientPrelude(args.first);
    final head = tokens.join(' ');
    var isHead = method != null;
    if (head.startsWith('to ')) {
      final sides = head.substring(3).split(RegExp(r'\s+')).toSet();
      final dx = sides.contains('left') ? -1.0 : (sides.contains('right') ? 1.0 : 0.0);
      final dy = sides.contains('top') ? -1.0 : (sides.contains('bottom') ? 1.0 : 0.0);
      angle = switch ((dx, dy)) {
        (0.0, -1.0) => 0,
        (1.0, 0.0) => 90,
        (0.0, 1.0) => 180,
        (-1.0, 0.0) => 270,
        (1.0, -1.0) => 45,
        (1.0, 1.0) => 135,
        (-1.0, 1.0) => 225,
        _ => 315,
      };
      if (dx != 0 && dy != 0) toward = _alignment(dx, dy);
      isHead = true;
    } else if (RegExp(r'^-?[\d.]+(deg|rad|turn|grad)$').hasMatch(head)) {
      final d = double.parse(head.replaceAll(RegExp(r'[a-z]+$'), ''));
      angle = head.endsWith('grad')
          ? d * 0.9
          : head.endsWith('rad') && !head.endsWith('grad')
          ? d * 180 / 3.141592653589793
          : head.endsWith('turn')
          ? d * 360
          : d;
      isHead = true;
    } else if (head.isEmpty) {
      isHead = true;
    }
    final stopArgs = isHead ? args.sublist(1) : args;

    // The stops: a colour and up to two positions; a lone position is a hint.
    // A position is a share of the gradient line and px along it.
    final colors = <String>[];
    final given = <(double, double)?>[];
    for (final s in stopArgs) {
      final parts = splitSpaces(s);
      final lens = <Len>[];
      String? color;
      for (final p in parts) {
        final l = parseLen(p);
        if (l != null && l.keyword == null) {
          lens.add(l);
        } else {
          color = p;
        }
      }
      if (color == null) {
        stats.gap('gradient colour hint');
        continue;
      }
      final resolvedColor = _resolveStopColor(n, color);
      (double, double)? at(Len l) {
        if (!l.viewport) return (l.share ?? 0, l.px);
        stats.gap('gradient stop in viewport units');
        return null;
      }

      if (lens.isEmpty) {
        colors.add(resolvedColor);
        given.add(null);
      }
      for (final l in lens.take(2)) {
        colors.add(resolvedColor);
        given.add(at(l));
      }
    }
    if (colors.length < 2) return null;
    final clear = _premultiplied(
      _compensateStops(
        _compositeStopsOverBg(
          _inSpace([for (final (i, p) in _fillStopsAt(given).indexed) (colors[i], p)], method),
          underlayArgb,
        ),
        overlayArgb: overlayArgb,
        solidBottomArgb: solidBottomArgb,
      ),
      polar: _polar(method),
    );
    colors
      ..clear()
      ..addAll([for (final s in clear) s.$1]);
    final at = [for (final s in clear) s.$2];
    final pos = [for (final p in at) p.$1];
    final lengths = at.any((p) => p.$2 != 0);

    // A line at a slant, toward a corner or over a border is css_box's: it
    // works the CSS line out from the box it is painted in.
    // A tile is laid out in a rect of its own ([GradientBand]), past any border.
    final bor = tile ? Edges.zero : _border(n);
    final inks = ListX([for (final c in colors) _color(c) ?? Lit('Color(0x00000000)')]);

    // A repeating gradient of px stops (css-images-3 3.6): one period, from
    // the first stop to the last, laid along the line where the first stop
    // is and repeated both ways ([GradientStripe]).
    if (repeating && at.every((p) => p.$1 == 0) && at.last.$2 > at.first.$2) {
      _usesCssBox = true;
      final start = at.first.$2, period = at.last.$2 - start;
      final named = {'start': nx(start), 'period': nx(period), 'inset': bor.isZero ? null : _insets(bor)};
      return Call(
        'LinearGradient',
        named: {
          'transform': toward != null
              ? Call('GradientStripe.toward', pos: [toward], named: named)
              : Call('GradientStripe', named: {'degrees': nx(angle), ...named}),
          'colors': inks,
          'stops': ListX([for (final p in at) nx(_round6((p.$2 - start) / period))]),
          'tileMode': const Lit('TileMode.repeated'),
        },
      );
    }
    if (repeating) stats.gap(lengths ? 'repeating-linear-gradient of shares and px' : 'repeating-linear-gradient');

    X? transform;
    if (toward != null || (angle % 90).abs() > 1e-9 || !bor.isZero) {
      _usesCssBox = true;
      final inset = bor.isZero ? null : _insets(bor);
      transform = toward != null
          ? Call('GradientAngle.toward', pos: [toward], named: {'inset': inset})
          : Call('GradientAngle', pos: [nx(angle)], named: {'inset': inset});
    }

    // The line, in the box's units.
    final rad = angle * 3.141592653589793 / 180;
    var sin = _round6(_sin(rad)), cos = _round6(_cos(rad));
    final w = tile ? null : _bb(n, 'width', horizontal: true), h = tile ? null : _bb(n, 'height', horizontal: false);
    double ex, ey;
    if (w != null && w.isPx && h != null && h.isPx && w.px > 0 && h.px > 0) {
      final len = (w.px * sin).abs() + (h.px * cos).abs();
      ex = sin * len / w.px;
      ey = -cos * len / h.px;
    } else {
      final len = sin.abs() + cos.abs();
      ex = sin * len;
      ey = -cos * len;
    }
    ex = _round6(ex);
    ey = _round6(ey);
    // Flutter's line runs from centerLeft to centerRight unless told.
    final begin = transform != null || (ex == 1 && ey == 0) ? null : _alignment(-ex, -ey);
    final end = transform != null || (ex == 1 && ey == 0) ? null : _alignment(ex, ey);
    // A stop in px: a share of a line only the box decides the length of
    // (css-images-3 3.5.1), placed at paint time ([LengthStopsGradient]).
    if (lengths && !repeating) {
      _usesCssBox = true;
      return Call(
        'LengthStopsGradient',
        named: {
          'begin': begin,
          'end': end,
          'transform': transform,
          'colors': inks,
          'stops': ListX([for (final p in pos) nx(p)]),
          'lengths': ListX([for (final p in at) nx(p.$2)]),
        },
      );
    }
    if (lengths) stats.gap('gradient stop in px');
    final even = [for (var i = 0; i < pos.length; i++) i / (pos.length - 1)];
    final stops = [for (var i = 0; i < pos.length; i++) (pos[i] - even[i]).abs() < 1e-9];
    return Call(
      'LinearGradient',
      named: {
        'begin': begin,
        'end': end,
        'transform': transform,
        'colors': inks,
        'stops': stops.every((s) => s) ? null : ListX([for (final p in pos) nx(p)]),
        'tileMode': repeating ? const Lit('TileMode.repeated') : null,
      },
    );
  }

  /// `radial-gradient()` (css-images-3 3.2) as a [RadialGradient] css_box's
  /// [GradientOval] maps onto the ending shape the box says, at paint time;
  /// stops in px through [LengthStopsRadialGradient].
  X? _radialGradient(Node n, String v, {bool tile = false, int? underlayArgb, int? overlayArgb, int? solidBottomArgb}) {
    final repeating = v.startsWith('repeating-');
    if (repeating) stats.gap('repeating-radial-gradient');
    final args = splitCommas(v.substring(v.indexOf('(') + 1, v.length - 1)).map((s) => s.trim()).toList();
    if (args.isEmpty) return null;
    final (tokens, method) = _gradientPrelude(args.first);
    final isHead = method != null || tokens.every((t) => cssColor(t) == null);
    var circle = false, ellipse = false;
    String? extent;
    final sizes = <Len>[];
    double x = 0, xShare = 0.5, y = 0, yShare = 0.5;
    if (isHead) {
      final at = tokens.indexOf('at');
      for (final t in at < 0 ? tokens : tokens.sublist(0, at)) {
        switch (t) {
          case 'circle':
            circle = true;
          case 'ellipse':
            ellipse = true;
          case 'closest-side' || 'closest-corner' || 'farthest-side' || 'farthest-corner':
            extent = switch (t) {
              'closest-side' => 'closestSide',
              'closest-corner' => 'closestCorner',
              'farthest-side' => 'farthestSide',
              _ => 'farthestCorner',
            };
          default:
            final l = parseLen(t);
            if (l != null && l.keyword == null) sizes.add(l);
        }
      }
      if (sizes.length == 1 && !ellipse) circle = true;
      if (at >= 0) {
        var p = tokens.sublist(at + 1);
        (double, double)? one(String t) => switch (t) {
          'left' || 'top' => (0, 0),
          'center' => (0, 0.5),
          'right' || 'bottom' => (0, 1),
          _ => () {
            final l = parseLen(t);
            return l == null || l.keyword != null ? null : (l.px, l.share ?? 0);
          }(),
        };
        if (p.length == 1) p = p[0] == 'top' || p[0] == 'bottom' ? ['center', p[0]] : [p[0], 'center'];
        if (p.length > 2) stats.gap('radial-gradient position of four values');
        if (p.length >= 2) {
          if (p[0] == 'top' || p[0] == 'bottom' || p[1] == 'left' || p[1] == 'right') p = [p[1], p[0]];
          final a = one(p[0]), b = one(p[1]);
          if (a != null) (x, xShare) = a;
          if (b != null) (y, yShare) = b;
        }
      }
    }
    final stopArgs = isHead ? args.sublist(1) : args;
    final colors = <String>[];
    final shares = <double?>[];
    final lengths = <double>[];
    for (final s in stopArgs) {
      final parts = splitSpaces(s);
      final lens = <Len>[];
      String? color;
      for (final p in parts) {
        final l = parseLen(p);
        if (l != null && l.keyword == null) {
          lens.add(l);
        } else {
          color = p;
        }
      }
      if (color == null) {
        stats.gap('gradient colour hint');
        continue;
      }
      final resolvedColor = _resolveStopColor(n, color);
      if (lens.isEmpty) {
        colors.add(resolvedColor);
        shares.add(null);
        lengths.add(0);
      }
      for (final l in lens.take(2)) {
        colors.add(resolvedColor);
        shares.add(l.share ?? 0);
        lengths.add(l.px);
      }
    }
    if (colors.length < 2) return null;
    final clear = _premultiplied(
      _compensateStops(
        _compositeStopsOverBg(
          _inSpace([for (final (i, p) in _fillStops(shares).indexed) (colors[i], (p, lengths[i]))], method),
          underlayArgb,
        ),
        overlayArgb: overlayArgb,
        solidBottomArgb: solidBottomArgb,
      ),
      polar: _polar(method),
    );
    colors
      ..clear()
      ..addAll([for (final s in clear) s.$1]);
    final pos = [for (final s in clear) s.$2.$1];
    lengths
      ..clear()
      ..addAll([for (final s in clear) s.$2.$2]);
    _usesCssBox = true;
    final bor = tile ? Edges.zero : _border(n);
    final oval = Call(
      'GradientOval',
      named: {
        'x': x == 0 ? null : nx(x),
        'xShare': xShare == 0.5 ? null : nx(xShare),
        'y': y == 0 ? null : nx(y),
        'yShare': yShare == 0.5 ? null : nx(yShare),
        'extent': extent == null || extent == 'farthestCorner' ? null : Lit('OvalExtent.$extent'),
        'circle': circle ? const Lit('true') : null,
        'rx': sizes.isNotEmpty && sizes[0].px != 0 ? nx(sizes[0].px) : null,
        'rxShare': sizes.isNotEmpty && sizes[0].share != null ? nx(sizes[0].share!) : null,
        'ry': sizes.length > 1 && sizes[1].px != 0 ? nx(sizes[1].px) : null,
        'ryShare': sizes.length > 1 && sizes[1].share != null ? nx(sizes[1].share!) : null,
        'inset': bor.isZero ? null : _insets(bor),
      },
    );
    final inks = ListX([for (final c in colors) _color(c) ?? Lit('Color(0x00000000)')]);
    if (lengths.any((l) => l != 0)) {
      return Call(
        'LengthStopsRadialGradient',
        named: {
          'colors': inks,
          'stops': ListX([for (final p in pos) nx(p)]),
          'lengths': ListX([for (final l in lengths) nx(l)]),
          'transform': oval,
        },
      );
    }
    final even = [for (var i = 0; i < pos.length; i++) i / (pos.length - 1)];
    final plain = [for (var i = 0; i < pos.length; i++) (pos[i] - even[i]).abs() < 1e-9].every((s) => s);
    return Call(
      'RadialGradient',
      named: {
        'colors': inks,
        'stops': plain ? null : ListX([for (final p in pos) nx(p)]),
        'tileMode': repeating ? const Lit('TileMode.repeated') : null,
        'transform': oval,
      },
    );
  }

  /// `conic-gradient()` (css-images-4 3.4) as a Flutter [SweepGradient].
  /// CSS starts at 12 o'clock (`0deg`) clockwise whereas Flutter's
  /// [SweepGradient] starts at 3 o'clock (`0 rad`), so `from <angle>` maps to
  /// `GradientRotation(fromRad - pi / 2)`.
  X? _conicGradient(Node n, String v, {int? underlayArgb, int? overlayArgb, int? solidBottomArgb}) {
    final repeating = v.startsWith('repeating-');
    if (repeating) stats.gap('repeating-conic-gradient');
    final args = splitCommas(v.substring(v.indexOf('(') + 1, v.length - 1)).map((s) => s.trim()).toList();
    if (args.isEmpty) return null;
    final (tokens, method) = _gradientPrelude(args.first);
    final isHead = method != null ||
        (tokens.isNotEmpty && (tokens.first == 'from' || tokens.first == 'at') && tokens.every((t) => cssColor(t) == null));
    var fromRad = 0.0;
    double xShare = 0.5, yShare = 0.5;
    if (isHead) {
      final at = tokens.indexOf('at');
      final headPart = at < 0 ? tokens : tokens.sublist(0, at);
      for (var i = 0; i < headPart.length; i++) {
        if (headPart[i] == 'from' && i + 1 < headPart.length) {
          fromRad = _angle(headPart[i + 1]);
          i++;
        }
      }
      if (at >= 0) {
        var p = tokens.sublist(at + 1);
        double? one(String t) => switch (t) {
          'left' || 'top' => 0.0,
          'center' => 0.5,
          'right' || 'bottom' => 1.0,
          _ => parseLen(t)?.share,
        };
        if (p.length == 1) p = p[0] == 'top' || p[0] == 'bottom' ? ['center', p[0]] : [p[0], 'center'];
        if (p.length >= 2) {
          if (p[0] == 'top' || p[0] == 'bottom' || p[1] == 'left' || p[1] == 'right') p = [p[1], p[0]];
          xShare = one(p[0]) ?? xShare;
          yShare = one(p[1]) ?? yShare;
        }
      }
    }
    final stopArgs = isHead ? args.sublist(1) : args;
    final colors = <String>[];
    final shares = <double?>[];
    final angleRe = RegExp(r'^-?(?:\d+\.?\d*|\.\d+)(?:deg|rad|grad|turn)$');
    double? stopFrac(String p) {
      if (p.endsWith('%')) {
        final v = double.tryParse(p.substring(0, p.length - 1));
        return v == null ? null : v / 100;
      }
      if (angleRe.hasMatch(p)) return _angle(p) / (2 * math.pi);
      if (p == '0' || p == '0px') return 0.0; // Legacy readers wrote unitless zero as a length.
      return null;
    }

    for (final s in stopArgs) {
      final parts = splitSpaces(s);
      final fracs = <double>[];
      String? color;
      for (final p in parts) {
        final f = stopFrac(p);
        if (f != null) {
          fracs.add(f);
        } else {
          color = p;
        }
      }
      if (color == null) {
        stats.gap('gradient colour hint');
        continue;
      }
      final resolvedColor = _resolveStopColor(n, color);
      if (fracs.isEmpty) {
        colors.add(resolvedColor);
        shares.add(null);
      } else {
        for (final f in fracs.take(2)) {
          colors.add(resolvedColor);
          shares.add(f);
        }
      }
    }
    if (colors.length < 2) return null;
    final clear = _premultiplied(
      _compensateStops(
        _compositeStopsOverBg(
          _inSpace([for (final (i, p) in _fillStops(shares).indexed) (colors[i], (p, 0.0))], method),
          underlayArgb,
        ),
        overlayArgb: overlayArgb,
        solidBottomArgb: solidBottomArgb,
      ),
      polar: _polar(method),
    );
    final pos = [for (final s in clear) s.$2.$1];
    final inks = ListX([for (final s in clear) _color(s.$1) ?? Lit('Color(0x00000000)')]);
    final even = [for (var i = 0; i < pos.length; i++) i / (pos.length - 1)];
    final plain = [for (var i = 0; i < pos.length; i++) (pos[i] - even[i]).abs() < 1e-9].every((s) => s);
    final rot = fromRad - math.pi / 2;
    final offCenter = (xShare - 0.5).abs() > 1e-6 || (yShare - 0.5).abs() > 1e-6;
    if (!repeating && offCenter && rot.abs() >= 1e-9 && clear.length >= 2) {
      // Flutter's `GradientRotation` rotates around the box center rather than
      // `SweepGradient.center`, which displaces off-center conic gradients.
      // Cyclically shift stops in [0, 1] around `center` so `transform` is null.
      final shift = ((rot / (2 * math.pi)) % 1.0 + 1.0) % 1.0;
      if (shift > 1e-9 && (1.0 - shift) > 1e-9) {
        final seam = 1.0 - shift;
        String lerpColorAt(double t) {
          for (var i = 0; i + 1 < clear.length; i++) {
            final t0 = clear[i].$2.$1, t1 = clear[i + 1].$2.$1;
            if (t >= t0 - 1e-9 && t <= t1 + 1e-9) {
              if ((t1 - t0).abs() < 1e-9) return clear[i].$1;
              final f = ((t - t0) / (t1 - t0)).clamp(0.0, 1.0);
              final c0 = cssColor(clear[i].$1), c1 = cssColor(clear[i + 1].$1);
              if (c0 != null && c1 != null) {
                final a0 = ((c0 >> 24) & 0xFF) / 255.0, a1 = ((c1 >> 24) & 0xFF) / 255.0;
                final r0 = (c0 >> 16) & 0xFF, g0 = (c0 >> 8) & 0xFF, b0 = c0 & 0xFF;
                final r1 = (c1 >> 16) & 0xFF, g1 = (c1 >> 8) & 0xFF, b1 = c1 & 0xFF;
                final al = a0 + (a1 - a0) * f;
                final r = (r0 + (r1 - r0) * f).round().clamp(0, 255);
                final g = (g0 + (g1 - g0) * f).round().clamp(0, 255);
                final b = (b0 + (b1 - b0) * f).round().clamp(0, 255);
                return al >= 0.999 ? 'rgb($r, $g, $b)' : 'rgba($r, $g, $b, ${fmt(al)})';
              }
              return f < 0.5 ? clear[i].$1 : clear[i + 1].$1;
            }
          }
          return t <= clear.first.$2.$1 ? clear.first.$1 : clear.last.$1;
        }

        final seamColor = lerpColorAt(seam);
        final rotated = <(String, double)>[
          (seamColor, 0.0),
          for (final s in clear)
            if (s.$2.$1 > seam + 1e-9) (s.$1, (s.$2.$1 - seam).clamp(0.0, 1.0)),
          for (final s in clear)
            if (s.$2.$1 < seam - 1e-9) (s.$1, (s.$2.$1 + shift).clamp(0.0, 1.0)),
          (seamColor, 1.0),
        ];
        final rPos = [for (final s in rotated) s.$2];
        final rInks = ListX([for (final s in rotated) _color(s.$1) ?? Lit('Color(0x00000000)')]);
        return Call(
          'SweepGradient',
          named: {
            'center': _alignment(2 * xShare - 1, 2 * yShare - 1, center: true),
            'colors': rInks,
            'stops': ListX([for (final p in rPos) nx(double.parse(p.toStringAsFixed(5)))]),
          },
        );
      }
    }
    return Call(
      'SweepGradient',
      named: {
        'center': _alignment(2 * xShare - 1, 2 * yShare - 1, center: true),
        'colors': inks,
        'stops': plain ? null : ListX([for (final p in pos) nx(p)]),
        'tileMode': repeating ? const Lit('TileMode.repeated') : null,
        'transform': rot.abs() < 1e-9 ? null : Call('GradientRotation', pos: [nx(double.parse(rot.toStringAsFixed(5)))]),
      },
    );
  }
}

X? _alignment(double x, double y, {bool center = false}) {
  String? side(double v, List<String> words) => v == -1 ? words[0] : (v == 0 ? words[1] : (v == 1 ? words[2] : null));
  if (x == 0 && y == 0) return center ? null : const Lit('Alignment.center');
  final row = side(y, const ['top', 'center', 'bottom']), col = side(x, const ['Left', 'Center', 'Right']);
  if (row != null && col != null) return Lit('Alignment.$row$col');
  return Call('Alignment', pos: [nx(x), nx(y)]);
}

/// An angle in radians: deg, rad, grad, turn, or a bare number of degrees.
double _angle(String a) {
  final d = double.tryParse(a.replaceAll(RegExp(r'[a-z]+$'), '')) ?? 0;
  if (a.endsWith('grad')) return d * math.pi / 200;
  if (a.endsWith('rad')) return d;
  if (a.endsWith('turn')) return d * 2 * math.pi;
  return d * math.pi / 180;
}

/// Stops as the gradient's interpolation space blends them (css-images-4
/// 3.5.2, css-color-4 12): Chrome blends `in oklab` (and lab, xyz,
/// srgb-linear, display-p3 ...) premultiplied in that space, and Flutter
/// blends the stops' sRGB channels. Between two stops of different colours
/// the colour the space gives is added where a straight sRGB run would be
/// off by more than a level, halving each part up to 32 parts: a red to
/// blue `160deg in oklab` band passes violet, not sRGB's dark purple.
/// Each added stop is at the same share and px of the line between its
/// stops. sRGB and the polar spaces keep their stops.
List<(String, (double, double))> _inSpace(List<(String, (double, double))> stops, String? method) {
  if (method == null || _polar(method)) return stops;
  final space = splitSpaces(method);
  if (space.length < 2 || space[1] == 'srgb') return stops;
  String rgba(int c) =>
      'rgba(${(c >> 16) & 0xFF}, ${(c >> 8) & 0xFF}, ${c & 0xFF}, ${_round6(((c >>> 24) & 0xFF) / 255)})';
  final out = <(String, (double, double))>[stops.first];
  for (var i = 1; i < stops.length; i++) {
    final (a, pa) = stops[i - 1];
    final (b, pb) = stops[i];
    final ca = cssColor(a), cb = cssColor(b);
    if (ca != null && cb != null && ca != cb && pa != pb) {
      int? mix(double t) => t == 0
          ? ca
          : t == 1
          ? cb
          : cssColor('color-mix(${space.take(2).join(' ')}, $a ${((1 - t) * 100).toStringAsFixed(4)}%, $b)');
      final added = <(double, int)>[];
      void part(double t0, int c0, double t1, int c1, int depth) {
        final t = (t0 + t1) / 2, c = mix(t);
        if (c == null) return;
        var off = 0;
        for (final shift in const [24, 16, 8, 0]) {
          final lerp = (((c0 >> shift) & 0xFF) + ((c1 >> shift) & 0xFF)) / 2;
          off = math.max(off, (((c >> shift) & 0xFF) - lerp).abs().ceil());
        }
        if (off <= 1 || depth == 5) return;
        part(t0, c0, t, c, depth + 1);
        added.add((t, c));
        part(t, c, t1, c1, depth + 1);
      }

      part(0, ca, 1, cb, 0);
      for (final (t, c) in added) {
        out.add((rgba(c), (pa.$1 + (pb.$1 - pa.$1) * t, pa.$2 + (pb.$2 - pa.$2) * t)));
      }
    }
    out.add(stops[i]);
  }
  return out;
}

/// Whether a gradient's `in <space>` is a polar one, whose hue is blended.
bool _polar(String? space) => space != null && RegExp(r'\bin\s+(hsl|hwb|lch|oklch)\b').hasMatch(space);

double _sin(double r) => math.sin(r);

double _cos(double r) => math.cos(r);

/// Porter-Duff `srcOver` of [fg] over [bg] in sRGB ARGB.
int _srcOverArgb(int fg, int bg) {
  final fa = ((fg >>> 24) & 0xFF) / 255.0;
  if (fa >= 1.0) return fg;
  final ba = ((bg >>> 24) & 0xFF) / 255.0;
  if (ba <= 0.0) return fg;
  if (fa <= 0.0) return bg;
  final invFa = 1.0 - fa;
  final outA = fa + ba * invFa;
  if (outA <= 0.0) return 0;
  int ch(int shift) {
    final fc = ((fg >>> shift) & 0xFF) / 255.0;
    final bc = ((bg >>> shift) & 0xFF) / 255.0;
    return (((fc * fa + bc * ba * invFa) / outA) * 255.0).round().clamp(0, 255);
  }

  return ((outA * 255.0).round().clamp(0, 255) << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0);
}

String _argbToCssRgba(int c) {
  final a = ((c >>> 24) & 0xFF) / 255.0;
  final r = (c >>> 16) & 0xFF;
  final g = (c >>> 8) & 0xFF;
  final b = c & 0xFF;
  return a >= 1.0 ? 'rgb($r, $g, $b)' : 'rgba($r, $g, $b, ${a.toStringAsFixed(4)})';
}

/// Composites each gradient stop over [bgArgb] when `background-color` is
/// clipped into the same `background-clip: text` foreground layer.
List<(String, P)> _compositeStopsOverBg<P>(List<(String, P)> stops, int? bgArgb) {
  if (bgArgb == null || (bgArgb >>> 24) == 0) return stops;
  return [
    for (final (c, p) in stops)
      if (cssColor(c) case final fg?) (_argbToCssRgba(_srcOverArgb(fg, bgArgb)), p) else (c, p),
  ];
}

/// Exact Porter-Duff compensation when a full-box translucent upper layer
/// [upperArgb] is already painted behind the glyphs on `DecoratedBox` /
/// `InlineBox` / `InlineFrameSpan`. Painting the returned ARGB with `srcOver`
/// inside glyphs yields exact CSS `upper srcOver (bottom srcOver backdrop)`
/// for every backdrop color, transparent canvas, and anti-aliased glyph edge:
///   alpha = bottom.alpha
///   rgb   = upper.alpha * upper.rgb + (1 - upper.alpha) * bottom.rgb
int _compensateUpperOverlayArgb(int bottomArgb, int upperArgb) {
  final ba = (bottomArgb >>> 24) & 0xFF;
  if (ba == 0) return 0;
  final uaf = ((upperArgb >>> 24) & 0xFF) / 255.0;
  if (uaf <= 0.0) return bottomArgb;
  final invUa = 1.0 - uaf;
  int ch(int shift) {
    final uc = (upperArgb >>> shift) & 0xFF;
    final bc = (bottomArgb >>> shift) & 0xFF;
    return (uaf * uc + invUa * bc).round().clamp(0, 255);
  }

  return (ba << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0);
}

/// Applies [_compensateUpperOverlayArgb] to gradient stops under a uniform
/// upper box layer [overlayArgb], or to stops of an upper gradient over a solid
/// text-clipped color [solidBottomArgb].
List<(String, P)> _compensateStops<P>(List<(String, P)> stops, {int? overlayArgb, int? solidBottomArgb}) {
  if (overlayArgb != null && (overlayArgb >>> 24) > 0) {
    return [
      for (final (c, p) in stops)
        if (cssColor(c) case final b?) (_argbToCssRgba(_compensateUpperOverlayArgb(b, overlayArgb)), p) else (c, p),
    ];
  }
  if (solidBottomArgb != null && (solidBottomArgb >>> 24) > 0) {
    return [
      for (final (c, p) in stops)
        if (cssColor(c) case final u?) (_argbToCssRgba(_compensateUpperOverlayArgb(solidBottomArgb, u)), p) else (c, p),
    ];
  }
  return stops;
}

/// Stops as CSS blends them, premultiplied (css-images-3 3.5.2): toward a
/// clear stop a colour keeps its hue and only fades. Flutter blends the
/// colours as written, toward the clear stop's own channels -- `transparent`
/// is clear black, so a glow fades through dark. A clear stop is written as
/// its neighbours' colours made clear, in two at one place where the two
/// differ. (study3's `#632479 0%, transparent 62%` card glow came out a
/// third darker halfway.)
///
/// Between two stops that both show, of different colours and alphas, the
/// colour CSS passes is added wherever the straight run would draw it off by
/// more than a level, halving each part up to 8 parts: white at 90% to blue at
/// 10% stays whiter than its channels halfway between.
///
/// Not in a [polar] space (`in hsl`, `hwb`, `lch`, `oklch`): there the hue
/// is not premultiplied (css-color-4 12.3) and a clear stop's own hue is
/// blended toward, `red` to a clear `hwb(120deg ...)` passing yellow
/// (gradient-powerless-hue-hwb); the stops are left as written.
List<(String, (double, double))> _premultiplied(List<(String, (double, double))> stops, {bool polar = false}) {
  if (polar) return stops;
  int? argb(String c) => cssColor(c);
  String clear(int c) => 'rgba(${(c >> 16) & 0xFF}, ${(c >> 8) & 0xFF}, ${c & 0xFF}, 0)';
  final out = <(String, (double, double))>[];
  for (var i = 0; i < stops.length; i++) {
    final (c, p) = stops[i];
    final v = argb(c);
    if (v == null || (v >>> 24) != 0) {
      if (i > 0) out.addAll(_fadedBetween(stops[i - 1], stops[i]));
      out.add(stops[i]);
      continue;
    }
    final before = i > 0 ? argb(stops[i - 1].$1) : null, after = i < stops.length - 1 ? argb(stops[i + 1].$1) : null;
    final l = before == null ? null : before & 0xFFFFFF, r = after == null ? null : after & 0xFFFFFF;
    if (l == null && r == null) {
      out.add(stops[i]);
    } else if (l == null || r == null || l == r) {
      out.add((clear(l ?? r!), p));
    } else {
      out
        ..add((clear(l), p))
        ..add((clear(r), p));
    }
  }
  return out;
}

/// The stops [_premultiplied] adds between [from] and [to].
List<(String, (double, double))> _fadedBetween(
  (String, (double, double)) from,
  (String, (double, double)) to,
) {
  final (a, pa) = from;
  final (b, pb) = to;
  final ca = cssColor(a), cb = cssColor(b);
  if (ca == null || cb == null || pa == pb) return const [];
  final a0 = ca >>> 24, a1 = cb >>> 24;
  if (a0 == 0 || a1 == 0 || a0 == a1 || (ca & 0xFFFFFF) == (cb & 0xFFFFFF)) return const [];
  int channel(int c, int shift) => (c >> shift) & 0xFF;
  int mix(double t) {
    final alpha = a0 + (a1 - a0) * t;
    var c = alpha.round() << 24;
    for (final shift in const [16, 8, 0]) {
      final drawn = channel(ca, shift) * a0 * (1 - t) + channel(cb, shift) * a1 * t;
      c |= (drawn / alpha).round().clamp(0, 255) << shift;
    }
    return c;
  }

  final added = <(String, (double, double))>[];
  void part(double t0, int c0, double t1, int c1, int depth) {
    if (depth == 3) return;
    final t = (t0 + t1) / 2, c = mix(t);
    // How far off it is where it is drawn, faint as it is there.
    final off = [
      for (final shift in const [16, 8, 0])
        (channel(c, shift) - (channel(c0, shift) + channel(c1, shift)) / 2).abs() * (c >>> 24) / 255,
    ].reduce(math.max);
    if (off <= 1) return;
    part(t0, c0, t, c, depth + 1);
    added.add((
      'rgba(${channel(c, 16)}, ${channel(c, 8)}, ${channel(c, 0)}, ${_round6((c >>> 24) / 255)})',
      (pa.$1 + (pb.$1 - pa.$1) * t, pa.$2 + (pb.$2 - pa.$2) * t),
    ));
    part(t, c, t1, c1, depth + 1);
  }

  part(0, ca, 1, cb, 0);
  return added;
}

/// Stop positions, each a share of the line and px along it, with the
/// missing ones filled in (css-images-3 3.5.3): the first at 0, the last at
/// 1, a run of missing ones spread evenly, and none before the one before
/// it -- moved up to it here only where the two are in the same units, the
/// rest at paint time, where the line's length is known
/// ([LengthStopsGradient]).
List<(double, double)> _fillStopsAt(List<(double, double)?> given) {
  final pos = [...given];
  pos[0] ??= (0, 0);
  pos[pos.length - 1] ??= (1, 0);
  var most = pos[0]!;
  for (var i = 1; i < pos.length; i++) {
    final p = pos[i];
    if (p == null) continue;
    if ((p.$2 == 0 && most.$2 == 0 && p.$1 < most.$1) || (p.$1 == most.$1 && p.$2 < most.$2)) pos[i] = most;
    most = pos[i]!;
  }
  for (var i = 1; i < pos.length; i++) {
    if (pos[i] != null) continue;
    var j = i;
    while (pos[j] == null) {
      j++;
    }
    final from = pos[i - 1]!, to = pos[j]!;
    for (var k = i; k < j; k++) {
      final t = (k - i + 1) / (j - i + 1);
      pos[k] = (from.$1 + (to.$1 - from.$1) * t, from.$2 + (to.$2 - from.$2) * t);
    }
  }
  return [for (final p in pos) p!];
}

/// Stop positions with the missing ones filled in (css-images-3 3.5.3):
/// the first at 0, the last at 1, none before the one before it, and a
/// run of missing ones spread evenly.
List<double> _fillStops(List<double?> given) {
  final pos = [...given];
  pos[0] ??= 0;
  pos[pos.length - 1] ??= 1;
  var most = pos[0]!;
  for (var i = 1; i < pos.length; i++) {
    if (pos[i] != null) {
      if (pos[i]! < most) pos[i] = most;
      most = pos[i]!;
    }
  }
  for (var i = 1; i < pos.length; i++) {
    if (pos[i] != null) continue;
    var j = i;
    while (pos[j] == null) {
      j++;
    }
    final from = pos[i - 1]!, to = pos[j]!;
    for (var k = i; k < j; k++) {
      pos[k] = from + (to - from) * (k - i + 1) / (j - i + 1);
    }
  }
  return [for (final p in pos) p!];
}

double _round6(double v) {
  final r = (v * 1e6).roundToDouble() / 1e6;
  return r == 0 ? 0 : r;
}
