part of '../emitter.dart';

/// Per emitter, the element whose background layers the canvas paints
/// ([_BoxPaint.claimCanvas]).
final _canvasLayers = Expando<Node>('canvas layers');

/// Per emitter, the canvas-source element (`html`/`body`) whose solid
/// `background-color` is suppressed on its in-scroll box because [paintCanvas]
/// already paints it behind a lifted `background-attachment: fixed` wrapper.
final _canvasSuppressedColor = Expando<Node>('canvas suppressed color');

/// A box's own paint (css-backgrounds-3): its background colour, borders
/// and corners, shadows, and the clip inside its border.
extension _BoxPaint on Emitter {
  /// An outline paints above the border without changing the box constraints.
  X _outline(Node n, X child) {
    final style = n['outline-style'];
    // A UA focus-visible ring delegates painting to the native control.
    if (style == null || style == 'none' || style == 'hidden' || style == 'auto') return child;
    final width = switch (n['outline-width']) {
      'thin' => 1.0,
      'thick' => 5.0,
      'medium' || null => 3.0,
      final w => px(w) ?? 0.0,
    };
    if (width <= 0) return child;
    if (style != 'solid') stats.gap('outline-style: $style as solid');
    final edge = -(width + (px(n['outline-offset']) ?? 0));
    final radius = _radius(n, Edges(edge, edge, edge, edge)).$1;
    final color =
        (n['outline-color'] == null ? null : _paintColor(n, n['outline-color'])) ??
        _color(n['color']) ??
        _color(_inheritedText(n)['color']) ??
        _color('black');
    final overlay = Call(
      'DecoratedBox',
      named: {
        'decoration': Call(
          'BoxDecoration',
          named: {
            'borderRadius': radius,
            'border': Call(
              'Border.fromBorderSide',
              pos: [
                Call('BorderSide', named: {'width': nx(width), 'color': color}),
              ],
            ),
          },
        ),
      },
    );
    return Call(
      'Stack',
      named: {
        'clipBehavior': const Lit('Clip.none'),
        'fit': const Lit('StackFit.passthrough'),
        'children': ListX([
          child,
          Call(
            'Positioned.fill',
            named: {
              for (final side in const ['left', 'top', 'right', 'bottom']) side: nx(edge),
              'child': Call('IgnorePointer', named: {'child': overlay}),
            },
          ),
        ]),
      },
    );
  }

  /// A corner's radii in px. A share is of the border box's width
  /// (horizontal) and height (vertical) (css-backgrounds-3 5.1); where the
  /// size is not stated, half or more is a pill, which Flutter gets by
  /// scaling a radius too big for the box down to it (5.5).
  (double, double)? _corner(Node n, String c) {
    final v = n['border-$c-radius'];
    if (v == null) return null;
    final parts = splitSpaces(v);
    final a = parseRadiusLen(parts[0]), b = parts.length > 1 ? parseRadiusLen(parts[1]) : a;
    if (a == null || b == null || a.keyword != null || b.keyword != null) return null;
    double? resolve(Len l, bool horizontal) {
      if (l.isPx) return l.px;
      // Viewport units: the radius at the band's width.
      if (l.share == null) return l.px;
      final box = _bb(n, horizontal ? 'width' : 'height', horizontal: horizontal);
      if (box != null && box.isPx) return l.px + l.share! * box.px;
      final minBox = _bb(n, horizontal ? 'min-width' : 'min-height', horizontal: horizontal);
      if (minBox != null && minBox.isPx && minBox.px > 0) return l.px + l.share! * minBox.px;
      if (l.share! >= 0.5) return 9999;
      stats.gap('% border-radius of an unstated size');
      return null;
    }

    final x = resolve(a, true), y = resolve(b, false);
    if (x == null || y == null || (x == 0 && y == 0)) return null;
    return (x, y);
  }

  (X?, bool) _radius(Node n, [Edges inset = Edges.zero]) {
    X? corner(String c, double horizontal, double vertical) {
      final r = _corner(n, c);
      if (r == null) return null;
      final x = r.$1 - horizontal, y = r.$2 - vertical;
      if (x <= 0 || y <= 0) return null;
      return x == y
          ? Call('Radius.circular', pos: [horizontal == 0 && vertical == 0 ? _lenTok(n, 'border-$c-radius', x) : nx(x)])
          : Call('Radius.elliptical', pos: [nx(x), nx(y)]);
    }

    final tl = corner('top-left', inset.l, inset.t), tr = corner('top-right', inset.r, inset.t);
    final br = corner('bottom-right', inset.r, inset.b), bl = corner('bottom-left', inset.l, inset.b);
    if (tl == null && tr == null && br == null && bl == null) return (null, false);
    final all = [tl, tr, br, bl].map((x) => x?.render(true)).toSet();
    if (all.length == 1) return (Call('BorderRadius.all', pos: [tl!]), true);
    return (
      Call('BorderRadius.only', named: {'topLeft': tl, 'topRight': tr, 'bottomRight': br, 'bottomLeft': bl}),
      true,
    );
  }

  /// The two radii of the padding edge exclude the adjacent border widths
  /// on their respective axes (CSS Backgrounds 3, Corner Shaping).
  X? _innerRadius(Node n, Edges bor) => _radius(n, bor).$1;

  /// What runs past [n]'s padding box cut off there, along the inside of
  /// its border's corners.
  X _clip(Node n, Edges bor, X child) {
    final r = _innerRadius(n, bor);
    // CSS Align §9.1.1. A scroll container exports its content baseline
    // clamped to the scrollport. Its parent's native clip cannot convey
    // that adjustment through an intervening block.
    final p = n.parent;
    if (p != null &&
        const {'block', 'flow-root', 'list-item'}.contains(_display(p)) &&
        (n['overflow-y'] ?? n['overflow']) == 'hidden' &&
        _baselineUsed(n)) {
      _usesCssBox = true;
      return Call('ClipBox', named: {'borderRadius': r, 'floors': const Lit('false'), 'child': child});
    }
    if (r == null) {
      if (options.referenceOnly && !_allowChecked(n, 'clip', 'C-CLIP', 'ClipBox', 'ClipRect')) {
        _usesCssBox = true;
        return _cssBox(Call('ClipBox', named: {'floors': const Lit('false'), 'child': child}), 'reference path: rectangular clip');
      }
      if (!options.referenceOnly && _isSelfClippingText(n, child)) return child;
      return Call('ClipRect', named: {'child': child});
    }
    if (options.referenceOnly &&
        (!_allowChecked(n, 'clip', 'C-CLIP', 'SnappedClipRRect', 'ClipRRect') ||
            (!_backgroundTransform(n).beforeScale && n.elementKids.any((k) => _backgroundTransform(k).beforeScale)))) {
      _usesCssBox = true;
      return _cssBox(
        Call('SnappedClipRRect', named: {'borderRadius': r, 'child': child}),
        'the scaled child shares the rounded overflow edge of the background',
      );
    }
    return Call('ClipRRect', named: {'borderRadius': r, 'child': child});
  }

  /// Whether [child] is a single-line or line-clamped `Text` / `Text.rich` that
  /// already clips horizontally via `TextOverflow.ellipsis` or `TextOverflow.clip`
  /// and needs no vertical box clipping on [n] (`height`/`max-height` unconstrained),
  /// making a surrounding `ClipRect` redundant.
  bool _isSelfClippingText(Node n, X child) {
    final ox = n['overflow-x'] ?? n['overflow'];
    final oy = n['overflow-y'] ?? n['overflow'];
    if (ox != 'hidden' && ox != 'clip' && oy != 'hidden' && oy != 'clip') return false;
    if (const {'auto', 'scroll'}.contains(ox) || const {'auto', 'scroll'}.contains(oy)) return false;
    final h = _bb(n, 'height', horizontal: false);
    final mh = parseLen(n['max-height']);
    if ((h != null && !h.isAuto) || (mh != null && mh.keyword != 'none')) return false;
    if (n.ranges.any((r) => r.style.containsKey('height') || r.style.containsKey('max-height'))) return false;
    // Peel at most one tiny sub-pixel paint-only `Transform.translate` (tracking/baseline nudge).
    var cur = child;
    if (cur is Call && cur.name == 'Transform.translate' && cur.named['child'] != null) {
      final off = cur.named['offset'];
      if (off is! Call || off.name != 'Offset' || off.pos.length != 2) return false;
      final dx = off.pos[0] is Lit ? double.tryParse((off.pos[0] as Lit).code) : null;
      final dy = off.pos[1] is Lit ? double.tryParse((off.pos[1] as Lit).code) : null;
      if (dx == null || dy == null || dx.abs() > 1.0 || dy.abs() > 1.5) return false;
      cur = cur.named['child']!;
    }
    if (cur is! Call || (cur.name != 'Text' && cur.name != 'Text.rich')) return false;
    final ov = cur.named['overflow']?.render(true);
    if (ov != 'TextOverflow.ellipsis' && ov != 'TextOverflow.clip') return false;
    final sw = cur.named['softWrap']?.render(true);
    final ml = cur.named['maxLines'];
    return sw == 'false' || ml != null;
  }

  /// The element whose background is the canvas's (css-backgrounds-3
  /// 2.11.2): the root's where it paints one, else its body's; null where
  /// neither does, or the page's root is not a document's html (a component
  /// captured on its own paints its box).
  Node? _canvasSource({bool layers = true}) {
    final root = page.root;
    if (root.tag != 'html') return null;
    bool paints(Node n) =>
        (_paintColorArgb(n, n['background-color']) ?? 0) >>> 24 != 0 ||
        _changes(n, 'background-color') ||
        (layers && _hasLayers(n));
    final body = root.elementKids.where((k) => k.tag == 'body').firstOrNull;
    return paints(root) ? root : (body != null && paints(body) ? body : null);
  }

  bool _hasLayers(Node n) {
    final v = n['background-image'];
    return v != null && v != 'none';
  }

  /// Called before the root's box is built: the background layers of the
  /// element the canvas takes its background from ([_canvasSource]) are the
  /// canvas's, painted by [paintCanvas] over the whole window and not in
  /// that element's box ([_decorations]). A body's dotted pattern covers the
  /// page, not the body's box less its margins.
  // Called from emitter.dart once E applies the call site
  // (c3/patches/canvas-layers.emitter.patch); the ignore goes with it.
  void claimCanvas() {
    final root = page.root;
    bool none(String k, Node n) {
      final v = n[k];
      return v == null || v == 'auto' || v == '0px' || v == '0';
    }

    bool canSuppressBgOnCanvas(Node n) {
      if (!_border(n).isZero) return false;
      if (_radius(n).$1 != null) return false;
      if (_shadowList(n, inset: false).isNotEmpty || _shadowList(n, inset: true).isNotEmpty) return false;
      if ((n['transform'] ?? 'none') != 'none' || (n['scale'] ?? 'none') != 'none' ||
          (n['rotate'] ?? 'none') != 'none' || (n['translate'] ?? 'none') != 'none') {
        return false;
      }
      if ((n['filter'] ?? 'none') != 'none' || (n['backdrop-filter'] ?? 'none') != 'none') return false;
      if ((n['clip-path'] ?? 'none') != 'none' || (n['mask-image'] ?? 'none') != 'none') return false;
      if ((_opacity(n['opacity']) ?? 1) < 1) return false;
      if (_clips(n)) {
        // An `html`/`body` root frame with rectangular `ClipRect` (no rounded
        // corners, verified above) and a solid opaque or transparent canvas
        // color paints identically behind its clip, so suppressing its duplicate
        // solid background-color is exact.
        final bgArgb = _paintColorArgb(n, n['background-color']) ?? 0;
        final isRootSolidRectClip = (n.tag == 'html' || n.tag == 'body') && (bgArgb == 0 || (bgArgb >>> 24) == 0xFF);
        if (!isRootSolidRectClip) return false;
      }
      if (n['position'] == 'fixed' || n['position'] == 'absolute') return false;
      return true;
    }

    bool unstyledBox(Node n, {bool checkPadding = false}) {
      if (!['margin-top', 'margin-right', 'margin-bottom', 'margin-left'].every((k) => none(k, n))) return false;
      if (checkPadding &&
          !['padding-top', 'padding-right', 'padding-bottom', 'padding-left'].every((k) => none(k, n))) {
        return false;
      }
      return canSuppressBgOnCanvas(n);
    }

    bool fillsViewportHeight(String? raw) {
      if (raw == null) return false;
      final t = raw.trim().toLowerCase();
      final vhRx = RegExp(r'^([+-]?(?:\d+\.?\d*|\.\d+))(?:vh|dvh|svh|lvh)$');
      if (vhRx.firstMatch(t) case final m?) {
        final v = double.tryParse(m[1]!);
        return v != null && v >= 100;
      }
      final l = parseLen(raw);
      if (l == null || l.keyword != null || l.share != null || l.dart != null) return false;
      return l.vh >= 1.0 && l.vw >= 0 && l.px >= 0;
    }

    List<String> all(Node n, String k, String initial) =>
        splitCommas(n[k] ?? initial).map((s) => s.trim()).toList();

    final from = _canvasSource();
    // A colour that lets the canvas through is laid on it once ([_canvasColor]),
    // not again in the element's own box; nor is the body's under its filter,
    // which the canvas is not in.
    if (from != null && !_changes(from, 'background-color')) {
      final alpha = (_paintColorArgb(from, from['background-color']) ?? 0) >>> 24;
      final filtered = from.tag == 'body' && (from['filter'] ?? 'none') != 'none';
      if (alpha > 0 && (filtered || alpha < 0xFF && canSuppressBgOnCanvas(from))) _canvasSuppressedColor[this] = from;
    }
    if (from != null && _hasLayers(from)) {
      // The layers are sized and placed in the root's box (2.11.2: "as if
      // painted for that element alone"), here the window: so only where
      // the root's box is the window's width and the page's height -- no
      // margin, no stated size, in the flow. A root 100x50 at
      // `background-size: 100%` is a 100x50 picture, not one the window wide
      // (background-size-percentage-root); there the layers stay the box's.
      if (!['margin-top', 'margin-right', 'margin-bottom', 'margin-left', 'width', 'height'].every((k) => none(k, root))) {
        return;
      }
      if (root['position'] == 'fixed' || root['position'] == 'absolute') return;
      // And the root's box is as tall as the page, which may be taller than
      // the window: only tiles of a size of their own, placed from the box's
      // corner, OR `background-attachment: fixed` layers (css-backgrounds-3
      // §3.5: fixed to the viewport regardless of gradient/percentage size)
      // are painted on the viewport canvas.
      final images = all(from, 'background-image', 'none'), sizes = all(from, 'background-size', 'auto');
      final xs = all(from, 'background-position-x', '0%'), ys = all(from, 'background-position-y', '0%');
      final atts = all(from, 'background-attachment', 'scroll');
      final clips = all(from, 'background-clip', 'border-box');
      bool length(String t) {
        final l = parseLen(t);
        return l != null && l.keyword == null && l.share == null && !l.viewport;
      }

      bool fromCorner(String p) => splitSpaces(p).every((t) {
        if (t == 'left' || t == 'top') return true;
        final l = parseLen(t);
        return l != null && l.keyword == null && (l.share ?? 0) == 0;
      });
      var anyFixed = false;
      for (var i = 0; i < images.length; i++) {
        if (images[i] == 'none') continue;
        if (clips[i % clips.length] == 'text') return;
        if (atts[i % atts.length] == 'fixed') {
          anyFixed = true;
          continue;
        }
        final s = splitSpaces(sizes[i % sizes.length]);
        final picture = images[i].startsWith('url(');
        final sized = picture
            ? s.every((t) => t == 'auto' || length(t))
            : s.length == 2 && s.every(length);
        if (!sized || !fromCorner(xs[i % xs.length]) || !fromCorner(ys[i % ys.length])) return;
      }
      if (anyFixed) {
        // CSS Backgrounds 3 §2.11.2: when propagating `from`'s fixed layers to
        // the viewport canvas, its own background-color must move with them (so
        // an opaque in-scroll `body` fill never paints over the canvas layers,
        // even when `body` keeps its UA 8px margin). If `from` has borders,
        // radius, shadows, or clip that prevent suppressing its own box color,
        // decline the lift.
        if (!canSuppressBgOnCanvas(from)) return;
        _canvasLayers[this] = from;
        _canvasSuppressedColor[this] = from;
        return;
      }
      // Nor does its colour cover the tiles on the canvas.
      if ((_paintColorArgb(from, from['background-color']) ?? 0) >>> 24 != 0 || _changes(from, 'background-color')) {
        if (!canSuppressBgOnCanvas(from)) return;
        _canvasSuppressedColor[this] = from;
      }
      _canvasLayers[this] = from;
      return;
    }

    // CSS Backgrounds 3 §3.5: when `html` and `body` have no background-image
    // layers of their own, and `body`'s single full-bleed root wrapper element
    // (common in React/JSX apps, e.g. `<div className="weather min-h-screen">`)
    // sets `background-attachment: fixed` on every image layer AND is proven to
    // cover the full viewport with no intervening opaque `body` paint, lift its
    // fixed background onto the viewport canvas behind `SingleChildScrollView`.
    bool autoOrUnset(String k, Node n) {
      final v = n[k];
      return v == null || v == 'auto';
    }

    bool noneOrUnset(String k, Node n) {
      final v = n[k];
      return v == null || v == 'none';
    }

    bool unconstrainedAncestor(Node n) =>
        const {'block', 'flow-root'}.contains(_display(n)) &&
        autoOrUnset('width', n) &&
        autoOrUnset('height', n) &&
        noneOrUnset('max-width', n) &&
        noneOrUnset('max-height', n) &&
        !_changes(n, 'display') &&
        !_changes(n, 'width') &&
        !_changes(n, 'height') &&
        !_changes(n, 'max-width') &&
        !_changes(n, 'max-height') &&
        !_changes(n, 'margin-top') &&
        !_changes(n, 'margin-right') &&
        !_changes(n, 'margin-bottom') &&
        !_changes(n, 'margin-left') &&
        !_changes(n, 'padding-top') &&
        !_changes(n, 'padding-right') &&
        !_changes(n, 'padding-bottom') &&
        !_changes(n, 'padding-left') &&
        unstyledBox(n, checkPadding: true);

    if (root.tag != 'html') return;
    if (!unconstrainedAncestor(root)) return;
    final body = root.elementKids.where((k) => k.tag == 'body').firstOrNull;
    if (body == null || !unconstrainedAncestor(body)) return;
    if (_hasLayers(root) ||
        _changes(root, 'background-image') ||
        _hasLayers(body) ||
        _changes(body, 'background-image') ||
        _changes(root, 'background-color') ||
        _changes(body, 'background-color')) {
      return;
    }
    final baseColorSrc = _canvasSource(layers: false);
    final bodyPaintsBg = (_paintColorArgb(body, body['background-color']) ?? 0) >>> 24 != 0;
    if (bodyPaintsBg && !identical(body, baseColorSrc)) return;
    if (baseColorSrc != null && !canSuppressBgOnCanvas(baseColorSrc)) return;
    final inFlow = <Node>[];
    for (final k in body.kids) {
      if (k is Run && k.text.trim().isNotEmpty) return;
      if (k is Node && _display(k) != 'none' && !_isAbs(k)) inFlow.add(k);
    }
    if (inFlow.length != 1) return;
    final shell = inFlow.single;
    if (!_hasLayers(shell) || !unstyledBox(shell)) return;
    if (!const {'block', 'flow-root', 'flex', 'grid'}.contains(_display(shell))) return;
    final sw = shell['width'];
    if (sw != null && sw != 'auto' && sw != '100%' && sw != '100vw') return;
    if (!noneOrUnset('max-width', shell) || !noneOrUnset('max-height', shell)) return;
    final sh = shell['height'];
    if (sh != null && sh != 'auto' && !fillsViewportHeight(sh)) return;
    if (!fillsViewportHeight(shell['min-height']) && !fillsViewportHeight(sh)) return;
    final imgs = all(shell, 'background-image', 'none');
    final atts = all(shell, 'background-attachment', 'scroll');
    final clips = all(shell, 'background-clip', 'border-box');
    var hasVisibleLayer = false;
    for (var i = 0; i < imgs.length; i++) {
      if (imgs[i] == 'none') continue;
      if (clips[i % clips.length] == 'text') return;
      if (atts[i % atts.length] != 'fixed') return;
      hasVisibleLayer = true;
    }
    if (!hasVisibleLayer) return;
    if (_changes(shell, 'display') ||
        _changes(shell, 'background-attachment') ||
        _changes(shell, 'background-clip') ||
        _changes(shell, 'border-top-left-radius') ||
        _changes(shell, 'transform') ||
        _changes(shell, 'width') ||
        _changes(shell, 'max-width') ||
        _changes(shell, 'height') ||
        _changes(shell, 'min-height') ||
        _changes(shell, 'max-height')) {
      return;
    }
    _canvasLayers[this] = shell;
    if (baseColorSrc != null) {
      _canvasSuppressedColor[this] = baseColorSrc;
    }
  }

  /// The colour of the canvas under what [from] paints on it. The browser
  /// starts it white, or dark grey where the root's used colour scheme is dark
  /// (css-color-adjust-1 2.3), so no page is see-through.
  X _canvasColor(Node? from) {
    final own = from?['background-color'];
    final top = from == null || own == null ? 0 : _paintColorArgb(from, own) ?? 0;
    if (top >>> 24 == 0xFF) return _paintColor(from!, own)!;
    X on(int under) {
      final a = (top >>> 24) / 255;
      int mix(int shift) => ((top >>> shift & 0xFF) * a + (under >>> shift & 0xFF) * (1 - a)).round() << shift;
      return _color(_hex(0xFF000000 | mix(16) | mix(8) | mix(0)))!;
    }

    final schemes = (page.root['color-scheme'] ?? 'normal').split(' ');
    if (!schemes.contains('dark')) return on(0xFFFFFFFF);
    return schemes.contains('light')
        ? Call(darkScheme, pos: [on(0xFFFFFFFF), on(0xFF121212)], ctorConst: false)
        : on(0xFF121212);
  }

  /// The canvas (css-backgrounds-3 2.11.2) round [tree]: the root's
  /// background, or the body's where the root has none, fills the window
  /// round and below the page, as the browser paints it. Its colour; and
  /// where [claimCanvas] has claimed them, its layers too, laid in the
  /// window (the root's box, at a page as tall as the window or taller).
  X paintCanvas(X tree) {
    final root = page.root;
    if (root.tag != 'html') return tree;
    X filtered(X of) => _applyElementFilter(root, root['filter'], of, inBlend: false);
    final from = _canvasSource(layers: false), whole = _canvasSource();
    final shows = _canvasLayers[this] == null && (whole == null || !_hasOpaqueBoxBackground(whole));
    if (!shows || (root['filter'] ?? 'none') == 'none') return filtered(_onCanvas(tree));
    // The root's filter takes in the canvas, and not the window that shows
    // through it (filter-effects-1 5).
    final own = from == null ? null : _paintColor(from, from['background-color']);
    X on(X color, X child) => Call('ColoredBox', named: {'color': color, 'child': child});
    return on(_canvasColor(null), filtered(own == null ? tree : on(own, tree)));
  }

  X _onCanvas(X tree) {
    final base = _canvasSource(layers: false);
    X on(X child, Node? from) => Call('ColoredBox', named: {'color': _canvasColor(from), 'child': child});
    if (_canvasLayers[this] case final from?) {
      final out = _decorated(from, _decorations(from, Edges.zero, shadows: false, canvas: true), tree, canvas: true) ?? tree;
      if (_hasOpaqueBoxBackground(from)) return out;
      // The colour of the root's or body's own background is in [out].
      return on(out, from.tag == 'html' || from.tag == 'body' ? null : base);
    }
    final source = _canvasSource();
    final color = source == null ? 0 : _paintColorArgb(source, source['background-color']) ?? 0;
    if (source == null || color >>> 24 == 0xFF || !_hasOpaqueBoxBackground(source)) {
      return on(tree, identical(source, base) ? base : null);
    }
    // Layers of no size of their own are as tall as the page, in the box of
    // [source] ([claimCanvas]). The browser repeats them where the page ends
    // above the foot of the window; here the window has them once, under it.
    final shows = [page.root, source].any((n) => !_marginEdges(n).isZero) || !_fillsWindow(source);
    final changes = _everyStyle(source).any(
      (s) => const ['background-image', 'background-color'].any((p) => s[p] != source[p]),
    );
    if (!shows && !changes) return tree;
    return _decorated(source, _decorations(source, Edges.zero, shadows: false, canvas: true), tree, canvas: true) ?? tree;
  }

  /// Whether the box of [n] is at least as tall as the window, by what it or
  /// something in its flow states.
  bool _fillsWindow(Node n) {
    bool tall(String? v) {
      final l = parseLen(v);
      if (l == null || l.keyword != null || l.dart != null || l.px < 0 || l.vw < 0) return false;
      if (l.share == null) return l.vh >= 1;
      final p = n.parent;
      return l.share! >= 1 && (p == null || p.tag == 'html' && parseLen(p['height'])?.share == 1);
    }

    if (tall(n['min-height'])) return true;
    if ((n['max-height'] ?? 'none') != 'none') return false;
    if (!(parseLen(n['height'])?.isAuto ?? true)) return tall(n['height']);
    return _inFlow(n).any((k) => k is Node && _fillsWindow(k));
  }

  /// [body] in [n]'s paint: its content drawn in a `background-clip: text`
  /// layer ([_textClip]), any upper non-`text` box layers painted once on the
  /// foreground (followed by any deferred innerShadow/border), then [decos]
  /// ([_decorations]) round it, the one painted first outermost.
  X? _decorated(Node n, List<X> decos, X? body, {bool canvas = false}) {
    body = _textClip(n, body);
    if (!canvas && _hasUpperBoxOverWholeBoxText(n)) {
      final firstTextIdx = _firstUnoccludedTextLayerIndex(n)!;
      final (radius, rounded) = _radius(n);
      final bor = _border(n);
      final upperLayers = _backgroundLayers(n, maxIndex: firstTextIdx);
      for (final (kind, x) in upperLayers.reversed) {
        if (kind == 'tile') {
          final tileX = (x is Call && x.name == 'Positioned.fill' && x.named['child'] != null)
              ? Call(
                  'Positioned.fill',
                  named: {'child': Call('IgnorePointer', named: {'child': x.named['child']})},
                )
              : Call('IgnorePointer', named: {'child': x});
          body = Call(
            'Stack',
            named: {
              'clipBehavior': const Lit('Clip.none'),
              'fit': const Lit('StackFit.passthrough'),
              'children': ListX([body ?? Call('SizedBox.shrink'), tileX]),
            },
          );
        } else if (kind == 'band') {
          body = Call(
            'DecoratedBox',
            named: {'position': const Lit('DecorationPosition.foreground'), 'decoration': x, 'child': body},
          );
        } else {
          final dec = _shared(
            'd',
            Call('BoxDecoration', named: {kind: x, 'borderRadius': radius}),
            use: _useOf(n, 'decoration'),
          );
          body = Call(
            'DecoratedBox',
            named: {'position': const Lit('DecorationPosition.foreground'), 'decoration': dec, 'child': body},
          );
        }
      }
      final inner = _shadowList(n, inset: true);
      final border = _asProp('border', () => _borderX(n, bor, rounded));
      X? insetRingBorder;
      if (inner.isNotEmpty) {
        if (!options.referenceOnly &&
            bor.isZero &&
            border == null &&
            !_everyStyle(n).any(_drawsBorder) &&
            !_everyStyle(n).any((s) => _hasNonRingInsetShadow(s['box-shadow']))) {
          insetRingBorder = _insetRingBorder(inner);
        }
        if (insetRingBorder == null) {
          _usesCssBox = true;
          final innerShadow = Call(
            'InnerShadow',
            named: {
              'shadows': ListX(inner),
              'inset': bor.isZero ? null : _insets(bor),
              'borderRadius': _innerRadius(n, bor),
            },
          );
          body = Call(
            'DecoratedBox',
            named: {'position': const Lit('DecorationPosition.foreground'), 'decoration': innerShadow, 'child': body},
          );
        }
      }
      final effectiveBorder = border ?? insetRingBorder;
      if (effectiveBorder != null) {
        final borderDec = _shared(
          'd',
          Call('BoxDecoration', named: {'border': effectiveBorder, 'borderRadius': radius}),
          use: _useOf(n, 'border'),
        );
        body = Call(
          'DecoratedBox',
          named: {'position': const Lit('DecorationPosition.foreground'), 'decoration': borderDec, 'child': body},
        );
      }
    }
    final transform = _backgroundTransform(n);
    for (final deco in decos.reversed) {
      if (deco is Call && deco.name == 'Positioned.fill') {
        // A picture tile ([_svgTile]): a widget under what is over it,
        // the size of the box (the content's; none, the box's least).
        body = Call(
          'Stack',
          named: {
            'clipBehavior': const Lit('Clip.none'),
            'fit': const Lit('StackFit.passthrough'),
            'children': ListX([deco, body ?? Call('SizedBox.shrink')]),
          },
        );
        continue;
      }
      final fill = deco is Tok ? deco.value : deco;
      // CSS borders use the snapped border box for straight edges and arcs
      // alike. A rectangular gradient shares its edge with its backing.
      final fields = fill is Call && fill.name == 'BoxDecoration' ? fill.named.keys : const <String>[];
      final bordered = fields.contains('border');
      final filled = (fields.contains('color') || fields.contains('gradient')) &&
          fields.every((k) => k == 'color' || k == 'gradient' || k == 'borderRadius') &&
          ((fields.contains('gradient') && !fields.contains('borderRadius')) || transform.canSnap);
      final insetTile = fill is Call && fill.name == 'GradientBand' && fill.named.containsKey('inset') &&
          !['width', 'widthFactor', 'height', 'heightFactor'].any(fill.named.containsKey) &&
          transform.canSnap;
      // An inset shadow without blur has a hard edge at the padding box.
      final insetShadows = fill is Call && fill.name == 'InnerShadow' ? fill.named['shadows'] : null;
      final hardInset = transform.canSnap && insetShadows is ListX &&
          insetShadows.items.every((s) => s is Call && !s.named.containsKey('blurRadius'));
      final args = {'decoration': deco, 'child': body};
      final canTryDecor =
          (filled || bordered || (!options.referenceOnly && (insetTile || hardInset))) &&
          (!options.referenceOnly || (!insetTile && !hardInset && !transform.beforeScale));
      final useDecor = canTryDecor && (!options.referenceOnly || _allowChecked(n, 'paint', 'C-DECOR', 'SnappedBackground', 'DecoratedBox'));
      if (!useDecor && (bordered || filled || insetTile || hardInset)) {
        if (transform.beforeScale) args['beforeScale'] = const Lit('true');
        _usesCssBox = true;
        body = _cssBox(Call('SnappedBackground', named: args), 'the border and background share pixel-aligned paint edges');
      } else if (useDecor &&
          fill is Call &&
          fill.name == 'BoxDecoration' &&
          fill.named.length == 1 &&
          fill.named.containsKey('color')) {
        body = Call('ColoredBox', named: {'color': fill.named['color'], 'child': body});
      } else {
        body = Call('DecoratedBox', named: args);
      }
    }
    return body;
  }

  /// A CSS transform moves pixels after the box has been painted. Snapping
  /// an independently translated fill in viewport space would undo part of
  /// that translation, including for descendants of the transformed box.
  ({bool canSnap, bool beforeScale}) _backgroundTransform(Node n) {
    var scaled = false;
    for (Node? box = n; box != null; box = box.parent) {
      if ((box['translate'] ?? 'none') != 'none' || (box['rotate'] ?? 'none') != 'none') {
        return (canSnap: false, beforeScale: false);
      }
      final transform = box['transform'] ?? 'none';
      final individual = (box['scale'] ?? 'none') != 'none';
      if (transform == 'none' && !individual) continue;
      if (scaled ||
          (transform != 'none' && (individual || !RegExp(r'^scale(?:X|Y)?\([^()]+\)$').hasMatch(transform)))) {
        return (canSnap: false, beforeScale: false);
      }
      scaled = true;
    }
    return (canSnap: true, beforeScale: scaled);
  }

  /// The box's paint as decorations, the one painted first first: the
  /// background colour and the shadows, then the background layers from the
  /// bottom one up (CSS backgrounds 3, 2.3: the first layer written is on
  /// top), then the border over them all. A [BoxDecoration] holds one fill
  /// and one picture over it, so a layer that cannot go into the one below
  /// it starts another.
  List<X> _decorations(Node n, Edges bor, {bool shadows = true, bool canvas = false}) {
    final (radius, rounded) = _radius(n);
    final border = canvas ? null : _asProp('border', () => _borderX(n, bor, rounded));
    final outer = shadows ? _asProp('shadow', () => _shadowList(n, inset: false)) : const <X>[];
    final suppressBg =
        !canvas &&
        (_bgColorClippedToText(n) ||
            identical(_canvasSuppressedColor[this], n) ||
            (identical(_canvasLayers[this], n) && n.tag != 'html' && n.tag != 'body'));
    final bgRaw = n['background-color'];
    final bg = suppressBg || bgRaw == null ? null : _asProp('background', () => _paintColor(n, bgRaw));
    final argb = suppressBg ? 0 : (_paintColorArgb(n, bgRaw) ?? 0);
    final transparent = bg == null || argb == 0;
    // The layers the canvas paints ([claimCanvas]) are not the box's too.
    // When whole-box text-clip has non-`text` layers painted ABOVE it, only
    // layers below the text-clipped layer paint behind `body` here; upper
    // layers and border/insetShadow paint once on the foreground in `_decorated`.
    final splitUpper = !canvas && _hasUpperBoxOverWholeBoxText(n);
    final firstTextIdx = splitUpper ? _firstUnoccludedTextLayerIndex(n)! : 0;
    final layers = canvas || !identical(_canvasLayers[this], n)
        ? _backgroundLayers(n, minIndex: firstTextIdx)
        : const <(String, X)>[];
    // What any style the element takes paints is there, empty, in the
    // others: a state or a band changes the decoration, not the widgets.
    final (_, anyBox) = _paints(n, shadows);
    final cut = shadows && _cutsShadows(n, outer);
    final decos = <Map<String, X?>>[
      {'color': transparent ? null : bg, 'boxShadow': outer.isEmpty || cut ? null : ListX(outer)},
    ];
    final first = <X>[];
    if (cut) first.add(_outerShadow(outer, radius));
    for (final (kind, x) in layers.reversed) {
      final top = decos.last;
      if (kind == 'band' || kind == 'tile') {
        // A tile of its own: a decoration of its own ([GradientBand]), or a
        // widget ([_svgTile]).
        decos.add({kind: x});
      } else if (kind == 'gradient' &&
          !top.containsKey('band') &&
          !top.containsKey('tile') &&
          top['color'] == null &&
          top['gradient'] == null &&
          top['image'] == null) {
        top['gradient'] = x;
      } else if (kind == 'image' && !top.containsKey('band') && !top.containsKey('tile') && top['image'] == null) {
        top['image'] = x;
      } else {
        decos.add({kind: x});
      }
    }
    // Inset shadows are over the background and under the border and the
    // content (css-backgrounds-3 7.1.1), cut to the padding box. A single
    // uniform zero-blur, zero-offset positive-spread inset ring (`inset 0 0 0 Wpx c`)
    // on a borderless box paints identically as a native `BoxDecoration.border`.
    final inner = (canvas || splitUpper) ? const <X>[] : _shadowList(n, inset: true);
    X? innerShadow;
    X? insetRingBorder;
    if (inner.isNotEmpty) {
      if (!options.referenceOnly &&
          bor.isZero &&
          border == null &&
          !_everyStyle(n).any(_drawsBorder) &&
          !_everyStyle(n).any((s) => _hasNonRingInsetShadow(s['box-shadow']))) {
        insetRingBorder = _insetRingBorder(inner);
      }
      if (insetRingBorder == null) {
        _usesCssBox = true;
        innerShadow = Call(
          'InnerShadow',
          named: {
            'shadows': ListX(inner),
            'inset': bor.isZero ? null : _insets(bor),
            'borderRadius': _innerRadius(n, bor),
          },
        );
      }
    }
    final effectiveBorder = splitUpper ? null : (border ?? insetRingBorder);
    if (effectiveBorder != null && innerShadow == null) {
      if (decos.length > 1) stats.gap('border over several background layers');
      if (decos.last.containsKey('band') || decos.last.containsKey('tile')) {
        decos.add({'border': effectiveBorder});
      } else {
        decos.last['border'] = effectiveBorder;
      }
    }
    final out = <X>[...first];
    for (final d in decos) {
      if (d['band'] ?? d['tile'] case final band?) {
        if (!options.referenceOnly && bor.isZero && !rounded && d['band'] != null) {
          if (_hairlineBorderFromBand(band) case final hairline?) {
            out.add(_shared('d', Call('BoxDecoration', named: {'border': hairline}), use: _useOf(n, 'decoration')));
            continue;
          }
        }
        out.add(band);
        continue;
      }
      final needsEmptyBase = anyBox && identical(d, decos.first) && (options.referenceOnly || _hasPaintVariants(n));
      if (d.values.every((v) => v == null) && !needsEmptyBase) continue;
      out.add(_shared('d', Call('BoxDecoration', named: {...d, 'borderRadius': radius}), use: _useOf(n, 'decoration')));
    }
    if (innerShadow != null) {
      out.add(innerShadow);
      if (border != null) {
        out.add(
          _shared(
            'd',
            Call('BoxDecoration', named: {'border': border, 'borderRadius': radius}),
            use: _useOf(n, 'border'),
          ),
        );
      }
    }
    return out;
  }

  /// Whether any responsive range, interactive state, or keyframe on [n]
  /// modifies box paint properties (so an empty rest `BoxDecoration` slot must
  /// remain present for branch/state merging).
  bool _hasPaintVariants(Node n) {
    final o = (n.id == null ? null : _origin[n.id]) ?? n;
    bool touchesPaint(Map<String, String> st) => st.keys.any(
      (k) =>
          k == 'background-color' ||
          k == 'background-image' ||
          k == 'box-shadow' ||
          k.startsWith('border-'),
    );
    if (o.ranges.any((r) => touchesPaint(r.style))) return true;
    if (options.states) {
      if (o.states.values.any((d) => touchesPaint(d.style))) return true;
      for (final r in o.ranges) {
        if (r.states.values.any((d) => touchesPaint(d.style))) return true;
      }
      if (_keyframesOf(o).any((f) => touchesPaint(f.style))) return true;
    }
    return false;
  }

  X? _borderX(Node n, Edges bor, bool rounded) {
    if (bor.isZero) return null;
    final sides = <String, (double, int, String)>{};
    final from = _collapsed(n)?.$2 ?? const <String, (Node, String)>{};
    final collapsedTable =
        const {'table', 'inline-table'}.contains(_display(n)) && n['border-collapse'] == 'collapse';
    for (final (s, w) in [('top', bor.t), ('right', bor.r), ('bottom', bor.b), ('left', bor.l)]) {
      if (w == 0) continue;
      if (collapsedTable && !from.containsKey(s)) {
        sides[s] = (w, 0x00000000, 'solid');
        continue;
      }
      final (b, bs) = from[s] ?? (n, s);
      final color = _paintColorArgb(b, b['border-$bs-color'] ?? 'currentcolor') ?? 0xFF000000;
      final style = b['border-$bs-style'] ?? 'solid';
      if (style != 'solid' && style != 'dashed' && style != 'dotted') stats.gap('border-style: $style');
      sides[s] = (w, color, style);
    }
    final colors = sides.values.map((s) => s.$2).toSet();
    X side((double, int, String) s) {
      final c = s.$2;
      return Call(
        'BorderSide',
        named: {'color': c == 0xFF000000 ? null : _color(_hex(c)), 'width': s.$1 == 1 ? null : nx(s.$1)},
      );
    }

    // Dashes and dots are Blink's, through css_box (Flutter's BorderStyle
    // has only solid).
    final styles = sides.values.map((s) => s.$3).toSet();
    if (styles.contains('dashed') || styles.contains('dotted')) {
      if (styles.length > 1) stats.gap('border sides of several styles');
      _usesCssBox = true;
      final dotted = styles.contains('dotted') && !styles.contains('dashed');
      final all = sides.length == 4 && sides.values.map((s) => '${s.$1} ${s.$2}').toSet().length == 1;
      if (all) {
        return Call(
          'DashedBorder.fromBorderSide',
          pos: [side(sides['top']!)],
          named: {'dotted': dotted ? const Lit('true') : null},
        );
      }
      return Call(
        'DashedBorder',
        named: {
          for (final s in ['top', 'right', 'bottom', 'left'])
            if (sides[s] != null) s: side(sides[s]!),
          'dotted': dotted ? const Lit('true') : null,
        },
      );
    }
    final uniform = sides.length == 4 && sides.values.map((s) => '${s.$1} ${s.$2}').toSet().length == 1;
    if (uniform) return Call('Border.fromBorderSide', pos: [side(sides['top']!)]);
    // The two colors meet along the diagonal through the outer and inner
    // corners (CSS Backgrounds 3 §5.4). Flutter's Border only accepts one
    // color when given a radius. MiteredBorder paints these curved joins.
    final mitered = rounded && colors.length > 1;
    if (mitered) _usesCssBox = true;
    return Call(
      mitered ? 'MiteredBorder' : 'Border',
      named: {
        for (final s in ['top', 'right', 'bottom', 'left'])
          if (sides[s] != null) s: side(sides[s]!),
      },
    );
  }

  /// Whether any style [n] takes cuts its outer shadow out of a box that is
  /// not opaque, and whether any paints a box at all.
  (bool, bool) _paints(Node n, bool shadows) {
    final o = (n.id == null ? null : _origin[n.id]) ?? n;
    final key = '$shadows|${n.style['box-shadow']}|${n.style['background-color']}|${n.style['color']}';
    final cache = _paintsOf[o] ??= {};
    return cache[key] ??= () {
      final every = _everyStyle(n);
      final anyCut = shadows && every.any((s) => _needsOuterCut(s, n));
      final anyBox = every.any(
        (s) =>
            ((_paintColorArgb(n, s['background-color'], style: s) ?? 0) >>> 24) != 0 ||
            _drawsBorder(s) ||
            (shadows && !anyCut && _drawsShadow(s['box-shadow'], inset: false)) ||
            (s['background-image'] ?? 'none') != 'none',
      );
      return (anyCut, anyBox);
    }();
  }

  /// The shadows of [n]'s list of [count] that draw nothing in every style
  /// it takes, by place.
  Set<int> _quietShadows(Node n, int count) {
    final o = (n.id == null ? null : _origin[n.id]) ?? n;
    final cache = _quietOf[o] ??= {};
    return cache['$count|${n.style['box-shadow']}'] ??= () {
      final every = [
        for (final s in _everyStyle(n))
          if (s['box-shadow'] case final b? when b != 'none') splitCommas(b),
      ];
      if (!every.every((e) => e.length == count)) return const <int>{};
      return {
        for (var i = 0; i < count; i++)
          if (every.every((e) => _drawsNothing(e[i]))) i,
      };
    }();
  }

  /// Whether a `box-shadow` value draws an outer (or an inset) shadow.
  bool _drawsShadow(String? v, {required bool inset}) {
    if (v == null || v == 'none') return false;
    return splitCommas(v).any((one) => splitSpaces(one).contains('inset') == inset && !_drawsNothing(one));
  }

  /// Maximum forward reach (px along the flex main axis: `offset + blur + spread`)
  /// of visible outer shadows (alpha >= 10%) so flex containers only preserve
  /// late stacking order when a shadow actually crosses the gap onto later siblings.
  double _shadowReach(String? v, {required bool row}) {
    if (v == null || v == 'none') return 0;
    var best = 0.0;
    for (final one in splitCommas(v)) {
      final parts = splitSpaces(one.trim());
      if (parts.contains('inset') || _drawsNothing(one)) continue;
      final lens = [for (final p in parts) parseLen(p)].whereType<Len>().where((l) => l.isFixed).toList();
      if (lens.length < 2) continue;
      final color = parts.where((p) => parseLen(p) == null).join(' ');
      final argb = color.isEmpty ? null : parseCssColor(color);
      if (argb != null && (argb >>> 24) < 25) continue;
      final offset = row ? lens[0].px : lens[1].px;
      final blur = lens.length >= 3 ? lens[2].px : 0.0;
      final spread = lens.length >= 4 ? lens[3].px : 0.0;
      best = math.max(best, offset + blur + spread);
    }
    return best;
  }

  /// Whether a shadow draws nothing: no colour, or no size.
  bool _drawsNothing(String one) {
    final parts = splitSpaces(one.trim())..remove('inset');
    final lens = [for (final p in parts) parseLen(p)].whereType<Len>().where((l) => l.isFixed).toList();
    final color = parts.where((p) => parseLen(p) == null).join(' ');
    final argb = color.isEmpty ? null : parseCssColor(color);
    return (argb != null && argb >>> 24 == 0) || (lens.length >= 2 && lens.every((l) => !l.viewport && l.px == 0));
  }

  /// Whether a style draws a border on some side.
  bool _drawsBorder(Map<String, String> s) => const ['top', 'right', 'bottom', 'left'].any((side) {
    final w = parseLen(s['border-$side-width'] ?? '0')?.px ?? 0;
    final style = s['border-$side-style'] ?? 'none';
    return w > 0 && style != 'none' && style != 'hidden';
  });

  /// Whether every outer shadow in [v] is a zero-spread drop shadow whose
  /// combined Porter-Duff interior bleed under a background of alpha [bgAlpha]
  /// (`sum((1 - bgAlpha/255) * shAlpha/255) <= 0.055`) is imperceptible,
  /// allowing native `BoxDecoration(boxShadow: ...)`.
  bool _subtleDropShadows(String? v, {int bgAlpha = 0xCC}) {
    if (v == null || v == 'none') return true;
    final transmit = 1.0 - (bgAlpha / 255.0);
    var bleed = 0.0;
    for (final one in splitCommas(v)) {
      final parts = splitSpaces(one.trim());
      if (parts.contains('inset')) continue;
      if (_drawsNothing(one)) continue;
      final lens = [for (final p in parts) parseLen(p)].whereType<Len>().where((l) => l.isFixed).toList();
      final spread = lens.length >= 4 ? lens[3].px : 0.0;
      if (spread > 0.01) return false;
      final color = parts.where((p) => parseLen(p) == null).join(' ');
      final argb = color.isEmpty ? null : parseCssColor(color);
      if (argb == null) return false;
      final shA = (argb >>> 24) / 255.0;
      if (bgAlpha < 0xE6 && (argb >>> 24) > 0x45) return false;
      bleed += transmit * shA;
      if (bleed > 0.055) return false;
    }
    return true;
  }

  /// Whether a `box-shadow` string contains any inset shadow that is NOT a
  /// single uniform zero-blur, zero-offset positive-spread ring (`inset 0 0 0 Wpx c`).
  bool _hasNonRingInsetShadow(String? v) {
    if (v == null || v == 'none') return false;
    var rings = 0;
    for (final one in splitCommas(v)) {
      final parts = splitSpaces(one.trim());
      if (!parts.contains('inset') || _drawsNothing(one)) continue;
      parts.remove('inset');
      final lens = [for (final p in parts) parseLen(p)].whereType<Len>().toList();
      if (lens.length < 4 || !lens.every((l) => l.isPx)) return true;
      if (lens[0].px != 0 || lens[1].px != 0 || lens[2].px > 1 || lens[3].px <= 0) return true;
      rings++;
      if (rings > 1) return true;
    }
    return false;
  }

  /// Converts a single zero-blur, zero-offset positive-spread inset `BoxShadow`
  /// into a native `Border.fromBorderSide(...)`, or null if not a ring.
  X? _insetRingBorder(List<X> inner) {
    if (inner.length != 1) return null;
    final s = inner.single;
    if (s is! Call || s.name != 'BoxShadow') return null;
    if (s.named['offset'] != null || s.named['blurRadius'] != null) return null;
    final spread = Emitter._staticNum(s.named['spreadRadius']);
    if (spread == null || spread <= 0) return null;
    return Call(
      'Border.fromBorderSide',
      pos: [
        Call('BorderSide', named: {'color': s.named['color'], 'width': spread == 1 ? null : nx(spread)}),
      ],
    );
  }

  /// Lowers a solid single-color full-width top/bottom hairline `GradientBand`
  /// (`background: linear-gradient(c, c) 0 100% / 100% 1px no-repeat`) into a
  /// native `Border(top/bottom: BorderSide(...))`.
  X? _hairlineBorderFromBand(X band) {
    if (band is! Call || band.name != 'GradientBand') return null;
    if (band.named['repeatX'] != null || band.named['repeatY'] != null || band.named['clip'] != null) return null;
    if (Emitter._staticNum(band.named['widthFactor']) != 1.0) return null;
    final h = Emitter._staticNum(band.named['height']);
    if (h == null || h <= 0 || h > 4) return null;
    if ((Emitter._staticNum(band.named['x']) ?? 0) != 0) return null;
    if ((Emitter._staticNum(band.named['dx']) ?? 0) != 0 || (Emitter._staticNum(band.named['dy']) ?? 0) != 0) return null;
    final y = Emitter._staticNum(band.named['y']);
    if (y != 0.0 && y != 1.0) return null;
    final g = band.named['gradient'];
    if (g is! Call || g.name != 'LinearGradient') return null;
    final colors = g.named['colors'];
    if (colors is! ListX || colors.items.isEmpty) return null;
    final first = colors.items.first;
    if (!colors.items.every((c) => _same(c, first))) return null;
    return Call(
      'Border',
      named: {
        y == 1.0 ? 'bottom' : 'top': Call('BorderSide', named: {'color': first, 'width': h == 1 ? null : nx(h)}),
      },
    );
  }

  /// Whether [s] paints an opaque CSS gradient covering the whole border box.
  bool _hasOpaqueGradient(Map<String, String> s) {
    final v = s['background-image'];
    if (v == null || v == 'none') return false;
    final sz = (s['background-size'] ?? 'auto').trim();
    if (sz != 'auto' && sz != 'cover' && sz != '100% 100%' && sz != '100%') return false;
    if ((s['background-clip'] ?? 'border-box').contains('text')) return false;
    for (final layer in splitCommas(v)) {
      final t = layer.trim();
      if (!t.startsWith('linear-gradient(') && !t.startsWith('radial-gradient(')) continue;
      final open = t.indexOf('('), close = t.lastIndexOf(')');
      if (open < 0 || close <= open) continue;
      final args = splitCommas(t.substring(open + 1, close));
      var foundColor = false;
      var allOpaque = true;
      for (final a in args) {
        final parts = splitSpaces(a.trim());
        for (final p in parts) {
          final c = parseCssColor(p);
          if (c != null) {
            foundColor = true;
            if ((c >>> 24) != 0xFF) allOpaque = false;
            break;
          }
        }
      }
      if (foundColor && allOpaque) return true;
    }
    return false;
  }

  /// Whether [s] has a non-zero `border-radius` on any corner.
  bool _hasNonZeroRadius(Map<String, String> s) {
    for (final corner in const ['top-left', 'top-right', 'bottom-right', 'bottom-left']) {
      final raw = s['border-$corner-radius'];
      if (raw == null) continue;
      for (final part in splitSpaces(raw.trim())) {
        final l = parseRadiusLen(part);
        if (l != null && (l.px > 0 || (l.share ?? 0) > 0)) return true;
      }
    }
    return false;
  }

  /// Whether [v] contains an outer `box-shadow` with non-zero spread distance.
  ///
  /// CSS Backgrounds Level 3 §7.1.1 adjusts a rounded box's shadow corner radii
  /// with `spread`, whereas Flutter's `BoxDecoration.boxShadow` calls
  /// `RRect.inflate(spreadRadius)` without adjusting corner radii. Such shadows
  /// need [OuterShadow] even over an opaque background.
  bool _hasSpreadShadow(String? v) {
    if (v == null || v == 'none') return false;
    for (final one in splitCommas(v)) {
      final parts = splitSpaces(one.trim());
      if (parts.contains('inset') || _drawsNothing(one)) continue;
      final lens = [for (final p in parts) parseLen(p)].whereType<Len>().where((l) => l.isFixed).toList();
      if (lens.length >= 4 && lens[3].px.abs() > 0.01) return true;
    }
    return false;
  }

  /// Whether every corner of [s] is a full pill/circle radius (`>= 999px` or
  /// `>= 50%` on a fixed square box), where Flutter's `RRect.inflate(spread)`
  /// already produces exact concentric circles/pills without [OuterShadow].
  bool _isFullPillRadius(Map<String, String> s) {
    final w = parseLen(s['width']), h = parseLen(s['height']);
    final isFixedSquare = w != null && w.isPx && h != null && h.isPx && (w.px - h.px).abs() <= 0.5;
    for (final corner in const ['top-left', 'top-right', 'bottom-right', 'bottom-left']) {
      final raw = s['border-$corner-radius'];
      if (raw == null) return false;
      final parts = splitSpaces(raw.trim());
      if (parts.isEmpty) return false;
      for (final part in parts) {
        final l = parseRadiusLen(part);
        if (l == null) return false;
        final isHugePx = l.isPx && l.px >= 999;
        final isHalfPct = isFixedSquare && l.share != null && l.share! >= 0.5 && l.px == 0;
        if (!isHugePx && !isHalfPct) return false;
      }
    }
    return true;
  }

  bool _needsOuterCut(Map<String, String> s, Node n) {
    if (!_drawsShadow(s['box-shadow'], inset: false)) return false;
    final bgAlpha = (_paintColorArgb(n, s['background-color'], style: s) ?? 0) >>> 24;
    if (_hasSpreadShadow(s['box-shadow']) && _hasNonZeroRadius(s)) {
      if (options.referenceOnly || bgAlpha != 0xFF || !_isFullPillRadius(s)) return true;
    }
    if (bgAlpha == 0xFF) return false;
    if (!options.referenceOnly && _hasOpaqueGradient(s)) return false;
    if (!options.referenceOnly && bgAlpha >= 0xCC && _subtleDropShadows(s['box-shadow'], bgAlpha: bgAlpha)) return false;
    return true;
  }

  /// Whether [n]'s outer shadows ([outer], in this style) are cut out of
  /// its border box: a shadow falls only OUTSIDE it (css-backgrounds-3
  /// 7.1.1), where a [BoxDecoration]'s fills the box too, which only an
  /// opaque background hides -- in this style, or in any the element takes,
  /// so that a state or a band changes the decoration, not the widgets.
  bool _cutsShadows(Node n, List<X> outer) {
    if (outer.isNotEmpty && _needsOuterCut(n.style, n)) return true;
    return _paints(n, true).$1;
  }

  /// [outer] cut out of the border box [radius] rounds ([OuterShadow]).
  X _outerShadow(List<X> outer, X? radius) {
    _usesCssBox = true;
    return Call('OuterShadow', named: {'shadows': ListX(outer), 'borderRadius': radius});
  }

  /// [body] with [n]'s outer shadows round it, where its own paint is apart
  /// from them: a `backdrop-filter` box, whose paint is clipped to its
  /// border box. Cut out of the box as [_decorations] cuts them
  /// ([_cutsShadows]): a frosted card, white at 62% over what it blurs, is
  /// not drawn grey by a shadow 26% dark under all of it.
  X? _shadowsRound(Node n, X? radius, X? body) {
    final out = _shadowList(n, inset: false);
    final cut = _cutsShadows(n, out);
    if (out.isEmpty && !cut) return body;
    return Call(
      'DecoratedBox',
      named: {
        'decoration': cut
            ? _outerShadow(out, radius)
            : _shared(
                'd',
                Call('BoxDecoration', named: {'borderRadius': radius, 'boxShadow': ListX(out)}),
                use: _useOf(n, 'shadow'),
              ),
        'child': body,
      },
    );
  }

  /// The outer or the `inset` shadows, in Flutter's paint order (the last
  /// on top, which is the first CSS names).
  List<X> _shadowList(Node n, {required bool inset}) {
    final v = n['box-shadow'];
    if (v == null || v == 'none') return const [];
    final out = <X>[];
    final mine = splitCommas(v);
    // A shadow that draws nothing in every style the element takes (no
    // colour, or no size): Tailwind's `0 0 #0000` ring and shadow slots.
    final quiet = _quietShadows(n, mine.length);
    for (final (i, one) in mine.indexed) {
      if (quiet.contains(i)) continue;
      final parts = splitSpaces(one);
      if (parts.contains('inset') != inset) continue;
      parts.remove('inset');
      final lens = <Len>[];
      String? color;
      for (final p in parts) {
        final l = parseLen(p);
        if (l != null && l.isFixed) {
          lens.add(l);
        } else {
          color = p;
        }
      }
      if (lens.length < 2) continue;
      final ox = lens[0], oy = lens[1];
      final blurLen = lens.length > 2 ? lens[2] : const Len(0);
      final spreadLen = lens.length > 3 ? lens[3] : const Len(0);
      final blur = blurLen.dart != null ? blurLen.px : (blurLen.px + blurLen.vw * page.width + blurLen.vh * page.height);
      // CSS blurs by a Gaussian of sigma blur / 2 (css-backgrounds-3 7.1);
      // Flutter's BoxShadow turns its radius into sigma as r * 0.57735 + 0.5.
      final radius = blur <= 1 ? 0.0 : (blur / 2 - 0.5) / 0.57735;
      out.add(
        Call(
          'BoxShadow',
          named: {
            'color': _paintColor(n, color),
            'offset': (!ox.viewport && ox.px == 0 && !oy.viewport && oy.px == 0)
                ? null
                : Call('Offset', pos: [_lenX(ox), _lenX(oy)]),
            'blurRadius': radius == 0 ? null : nx(double.parse(radius.toStringAsFixed(3))),
            'spreadRadius': (!spreadLen.viewport && spreadLen.px == 0) ? null : _lenX(spreadLen),
          },
        ),
      );
    }
    // CSS paints the first shadow on top; Flutter paints them in order.
    return out.reversed.toList();
  }

  /// Resolves [color] (including `currentcolor` and `color-mix(..., currentcolor, ...)`)
  /// to an ARGB int in [n]'s foreground-color scope (using [style]'s own `color`
  /// first when provided for state/band style maps).
  int? _paintColorArgb(Node n, String? color, {Map<String, String>? style}) {
    if (color == null) return null;
    if (!color.toLowerCase().contains('currentcolor')) return cssColor(color);
    // CSS Color 4 §6.4. A non-text box need not have a text record.
    // Walk the color declarations, including inherited or mixed currentColor.
    int foreground(Node? box) {
      if (box == null) return 0xFF000000;
      final ink = box['color'] ?? box.text?['color'];
      if (ink != null && !ink.toLowerCase().contains('currentcolor')) {
        if (cssColor(ink) case final argb?) return argb;
      }
      final inherited = foreground(box.parent);
      return cssColor(ink, currentColor: inherited) ?? inherited;
    }

    int current;
    if (style != null) {
      final sInk = style['color'];
      if (sInk != null && !sInk.toLowerCase().contains('currentcolor')) {
        current = cssColor(sInk) ?? foreground(n);
      } else {
        current = cssColor(sInk, currentColor: foreground(n.parent)) ?? foreground(n);
      }
    } else {
      current = foreground(n);
    }
    return cssColor(color, currentColor: current);
  }

  X? _paintColor(Node n, String? color) {
    final value = color ?? 'currentcolor';
    if (!value.toLowerCase().contains('currentcolor')) return _color(value);
    final argb = _paintColorArgb(n, value);
    return argb == null ? null : _color(_hex(argb));
  }
}

String _hex(int argb) {
  final h = argb.toRadixString(16).padLeft(8, '0');
  return '#${h.substring(2)}${h.substring(0, 2)}';
}

final _paintsOf = Expando<Map<String, (bool, bool)>>();

final _quietOf = Expando<Map<String, Set<int>>>();
