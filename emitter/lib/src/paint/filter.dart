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

  /// Splits a CSS `filter` / `backdrop-filter` value into `(name, arg)` pairs
  /// supporting arbitrarily nested parentheses (e.g. `drop-shadow(0 4px 8px color-mix(...))`).
  static List<(String name, String arg)> _splitFilterFunctions(String v) {
    final out = <(String, String)>[];
    var i = 0;
    while (i < v.length) {
      while (i < v.length && v.codeUnitAt(i) <= 32) {
        i++;
      }
      if (i >= v.length) break;
      final nameStart = i;
      while (i < v.length) {
        final c = v.codeUnitAt(i);
        final isIdent = (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 45;
        if (!isIdent) break;
        i++;
      }
      final name = v.substring(nameStart, i).toLowerCase();
      if (i >= v.length || v.codeUnitAt(i) != 40 /* ( */) {
        i++;
        continue;
      }
      final argStart = ++i;
      var depth = 1;
      while (i < v.length && depth > 0) {
        final c = v.codeUnitAt(i);
        if (c == 40) {
          depth++;
        } else if (c == 41) {
          depth--;
        }
        i++;
      }
      if (depth == 0 && name.isNotEmpty) {
        out.add((name, v.substring(argStart, i - 1).trim()));
      }
    }
    return out;
  }

  /// A `filter` or `backdrop-filter` list (filter-effects-1 13): a blur
  /// as [ImageFilter.blur] and the colour functions as one matrix, the
  /// functions applied in the order written. Null for `none`, or where
  /// nothing in it is drawn.
  (double, List<double>?)? _filterParts(String? v) {
    if (v == null || v == 'none') return null;
    return _filterPartsOf(_splitFilterFunctions(v), allowDropShadowSkip: false);
  }

  (double, List<double>?)? _filterPartsOf(
    List<(String name, String arg)> funcs, {
    bool allowDropShadowSkip = true,
  }) {
    if (funcs.isEmpty) return null;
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

    for (final (name, arg) in funcs) {
      switch (name) {
        case 'blur':
          final b = px(arg.isEmpty ? '0px' : arg) ?? 0;
          if (b > 0) blur = blur <= 0 ? b : math.sqrt(blur * blur + b * b);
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
        case 'drop-shadow' when allowDropShadowSkip:
          break;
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

  /// Whether [n] is a Backdrop Root (Filter Effects 2 §2.2): a
  /// `backdrop-filter` in it sees what is painted in [n] and nothing under it.
  bool _isBackdropRoot(Node n) {
    bool set(String p) => (n[p] ?? 'none') != 'none' && !n.uaProperties.contains(p);
    return set('clip-path') ||
        set('filter') ||
        set('backdrop-filter') ||
        set('mask-image') ||
        set('-webkit-mask-image') ||
        (_opacity(n['opacity']) ?? 1) < 1 ||
        _mixMode(n['mix-blend-mode']) != null;
  }

  /// The nearest Backdrop Root round [n]; null where that is the page.
  Node? _backdropRoot(Node n) {
    for (var p = n.parent; p != null && !identical(p, page.root); p = p.parent) {
      if (_isBackdropRoot(p)) return p;
    }
    return null;
  }

  /// Whether nothing is painted between [n] and its Backdrop Root, so that its
  /// `backdrop-filter` has nothing to filter: each box from the root down to
  /// [n] draws nothing itself and holds nothing else.
  bool _nothingBehind(Node n) {
    final root = _backdropRoot(n);
    if (root == null) return false;
    for (var c = n; !identical(c, root); c = c.parent!) {
      final p = c.parent!;
      if (!_unseenBox(p) || _display(p) == 'list-item') return false;
      if (p.kids.any((k) => k is Run ? k.text.trim().isNotEmpty : !identical(k, c) && _display(k as Node) != 'none')) {
        return false;
      }
    }
    return true;
  }

  /// Whether a `backdrop-filter` in [n] is to see what [n] paints and no more,
  /// and nothing else [n] is drawn in keeps the page out of it: an `Opacity`,
  /// a filter and a mask are layers already.
  bool _groupsBackdrop(Node n) {
    if (identical(n, page.root) || !_isBackdropRoot(n)) return false;
    if (_mixMode(n['mix-blend-mode']) == null &&
        ((_opacity(n['opacity']) ?? 1) < 1 ||
            (n['filter'] ?? 'none') != 'none' ||
            (n['mask-image'] ?? n['-webkit-mask-image'] ?? 'none') != 'none')) {
      return false;
    }
    bool sees(Node k) {
      if (_display(k) == 'none') return false;
      if (_filterParts(k['backdrop-filter']) != null && !_nothingBehind(k)) return true;
      return !_isBackdropRoot(k) && k.elementKids.any(sees);
    }

    return n.elementKids.any(sees);
  }

  /// [body] painted in a layer of its own, which is all a `BackdropFilter` in
  /// it reads. The engine draws an `Opacity` of 1 in none.
  X _backdropGroup(X body) => Call(
    'ColorFiltered',
    named: {
      'colorFilter': _matrix([1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]),
      'child': body,
    },
  );

  /// The layer that filters the backdrop of a box apart from its content, and
  /// whether anything is behind it to filter.
  static final _backdropLayers = Expando<bool>('backdrop layer');

  /// [body] of [n] with its backdrop settled: the layer under it left out
  /// where nothing is behind [n], and what [n] paints over it grouped where a
  /// `backdrop-filter` in it sees only that.
  X? _settleBackdrop(Node n, X? body) {
    if (body == null) return null;
    final own = (n['backdrop-filter'] ?? 'none') != 'none';
    if (!own) return _groupsBackdrop(n) ? _backdropGroup(body) : body;
    X settle(X x) {
      if (x is! Call) return x;
      if (x.named['children'] case final ListX children when x.name == 'Stack') {
        final items = children.items;
        if (items.length != 2) return x;
        final under = items.first;
        final clip = under is Call && under.name == 'Positioned.fill' ? under.named['child'] : null;
        final layer = clip is Call ? clip.named['child'] : null;
        final drawn = layer == null ? null : _backdropLayers[layer];
        if (drawn == null) return x;
        final content = _groupsBackdrop(n) ? _backdropGroup(items.last) : items.last;
        if (!drawn) return content;
        if (identical(content, items.last)) return x;
        return x.rebuild(
          named: {
            ...x.named,
            'children': children.rebuild([under, content]),
          },
        );
      }
      final child = x.named['child'];
      if (child == null) return x;
      final next = settle(child);
      return identical(next, child) ? x : x.rebuild(named: {...x.named, 'child': next});
    }

    return settle(body);
  }

  /// Filter Effects 2 §2.1. A backdrop blur mirrors input at the edge of
  /// the border box. A clip alone restricts output, but Flutter's blur can
  /// still sample siblings outside it. Copy the clipped backdrop into a
  /// layer first. Keep the blur as a separate filter: Skia takes the edge
  /// mode from the backdrop blur itself, including when colors follow it.
  X _paintBackdrop(Node n, (double, List<double>?) parts, X? child) {
    final empty = _nothingBehind(n);
    if (child != null && _groupsBackdrop(n)) child = _backdropGroup(child);
    final layer = empty ? child ?? Call('SizedBox') : _filterBackdrop(n, parts, child);
    if (child == null) _backdropLayers[layer] = !empty;
    return layer;
  }

  X _filterBackdrop(Node n, (double, List<double>?) parts, X? child) {
    final (blur, matrix) = parts;
    X layer(X filter, X body, {bool replace = false}) => Call(
      'BackdropFilter',
      named: {'filter': filter, 'blendMode': replace ? const Lit('BlendMode.src') : null, 'child': body},
    );
    if (blur <= 0) {
      X body = child ?? Call('SizedBox');
      if (matrix != null) body = layer(_matrix(matrix), body);
      return body;
    }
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
        return _cssBox(
          Call(
            'CssBackdropFilter',
            named: {
              'sigma': nx(blur),
              if (matrix != null) 'matrix': ListX([for (final v in matrix) nx(_round6(v))]),
              'clipped': const Lit('true'),
              'child': child,
            },
          ),
          'a backdrop blur clipped by an ancestor',
        );
      }
    }
    _usesCssBox = true;
    return _cssBox(
      Call(
        'CssBackdropFilter',
        named: {
          'sigma': nx(blur),
          if (matrix != null) 'matrix': ListX([for (final v in matrix) nx(_round6(v))]),
          'child': child,
        },
      ),
      'a backdrop blur',
    );
  }

  /// Maps a drop-shadow wrapper `Stack` to its non-shadow base child so deep
  /// nested/chained `drop-shadow` clones can peel inner shadow layers instead
  /// of expanding exponentially (`O(2^d)`).
  static final _dropShadowBase = Expando<X>('drop-shadow base child');

  /// Parses a single `drop-shadow(dx dy [blur] [color])` argument list
  /// (CSS Filter Effects 1 §9.2: color may appear before or after lengths,
  /// defaulting to `currentcolor`; blur defaults to `0`).
  static ({double dx, double dy, double blur, String? color})? _parseOneDropShadow(String arg) {
    final parts = splitSpaces(arg);
    final lens = <double>[];
    final colorParts = <String>[];
    for (final p in parts) {
      final l = parseLen(p);
      if (l != null && l.isFixed) {
        lens.add(l.px);
      } else {
        colorParts.add(p);
      }
    }
    if (lens.length < 2 || lens.length > 3) return null;
    final dx = lens[0];
    final dy = lens[1];
    final blur = lens.length >= 3 ? math.max(0.0, lens[2]) : 0.0;
    if (dx == 0 && dy == 0 && blur == 0) return null;
    final color = colorParts.isEmpty ? null : colorParts.join(' ');
    return (dx: dx, dy: dy, blur: blur, color: color);
  }

  X _wrapFilterStage((double, List<double>?) parts, X drawn, {required bool inBlend}) {
    final (blur, matrix) = parts;
    final (X filter, bool isImage) = blur <= 0
        ? (_matrix(matrix!), false)
        : matrix == null
        ? (_blur(blur), true)
        : (Call('ImageFilter.compose', named: {'outer': _matrix(matrix), 'inner': _blur(blur)}, ctorConst: false), true);
    if (inBlend) {
      return Call('CanvasFiltered', named: {'imageFilter': filter, 'child': drawn});
    }
    return isImage
        ? Call('ImageFiltered', named: {'imageFilter': filter, 'child': drawn})
        : Call('ColorFiltered', named: {'colorFilter': filter, 'child': drawn});
  }

  /// Applies [v] (`filter`) to [drawn] in exact CSS Filter Effects 1 left-to-right
  /// source order, interleaving color/blur filter stages and `drop-shadow(...)`
  /// layers while strictly bounding shadow clone expansion.
  X _applyElementFilter(Node n, String? v, X drawn, {required bool inBlend}) {
    if (v == null || v == 'none') return drawn;
    final funcs = _splitFilterFunctions(v);
    if (funcs.isEmpty) return drawn;

    var out = drawn;
    var pending = <(String, String)>[];
    var pendingHasBlur = false;
    var pendingHasColor = false;
    bool? interactiveChecked;

    void flushPending() {
      if (pending.isEmpty) return;
      final parts = _filterPartsOf(pending, allowDropShadowSkip: false);
      pending = <(String, String)>[];
      pendingHasBlur = false;
      pendingHasColor = false;
      if (parts != null) {
        out = _wrapFilterStage(parts, out, inBlend: inBlend);
      }
    }

    for (final fn in funcs) {
      if (fn.$1 != 'drop-shadow') {
        if (fn.$1 == 'blur') {
          // A repeated blur (`blur(3px) blur(4px)`) or a blur after a color
          // stage (`brightness(...) blur(...)`) cannot collapse into the prior
          // pending stage without discarding the earlier blur or reversing order.
          if (pendingHasBlur || pendingHasColor) flushPending();
          pending.add(fn);
          pendingHasBlur = true;
        } else {
          pending.add(fn);
          pendingHasColor = true;
        }
        continue;
      }
      flushPending();
      final shadow = _parseOneDropShadow(fn.$2);
      if (shadow == null) continue;
      interactiveChecked ??= _hasInteractiveDescendant(n);
      if (interactiveChecked) {
        stats.gap('filter: drop-shadow on interactive subtree');
        continue;
      }
      out = _wrapDropShadow(n, shadow, out);
    }
    flushPending();
    return out;
  }

  static const _dropShadowBlockedCalls = {
    'StateOwner',
    'CssStates',
    'HtmlLink',
    'HtmlAnchorTarget',
    'HtmlFormScope',
    'HtmlFormField',
    'HtmlRequestScope',
    'RouteScope',
    'HtmlTextInput',
    'HtmlSelect',
    'HtmlSelectValue',
    'HtmlCheckbox',
    'HtmlRadio',
    'HtmlRangeInput',
    'HtmlDateField',
    'HtmlDatePickerIcon',
    'Checkbox',
    'Radio',
    'TextField',
    'EditableText',
    'GestureDetector',
    'MouseRegion',
    'Listener',
    'Focus',
    'FocusableActionDetector',
    'FocusScope',
    'TapRegion',
    'TapRegionSurface',
    'SingleChildScrollView',
    'ListView',
    'CustomScrollView',
    'Interact',
    '_Interact',
    '_FocusWithin',
    '_FocusState',
    'FormOverlay',
    'context.state',
    'context.stateOf',
    'context.keyframes',
    'context.isOn',
  };

  bool _hasInteractiveDescendant(Node n) {
    bool scan(Node cur) {
      for (final child in cur.elementKids) {
        if (child.control != null) return true;
        if (child.callback != null && child.callback!.isNotEmpty) return true;
        if (child.id != null && (_owned.containsKey(child.id) || (_toggles[child.id]?.isNotEmpty ?? false))) {
          return true;
        }
        if (child.states.keys.any((k) => k != 'scheme:dark')) return true;
        if (const {'input', 'select', 'textarea', 'button', 'summary'}.contains(child.tag)) return true;
        if (child.tag == 'a' && child.attrs['href'] != null) return true;
        if (_scrolls(child)) return true;
        if (scan(child)) return true;
      }
      return false;
    }

    return scan(n);
  }

  /// Deep-clones [x] into a pure key-free, ref-free, non-semantic paint copy
  /// for `filter: drop-shadow(...)`, returning null if any interactive,
  /// stateful, scrollable, or over-budget subtree is encountered.
  X? _shadowClone(
    X x, {
    required bool stripInnerShadows,
    required List<int> budget, // [remainingNodes, remainingShadowDepth]
  }) {
    if (budget[0] <= 0) return null;
    budget[0]--;
    switch (x) {
      case Tap _ || Param _ || ForX _:
        return null;
      case Named nm:
        return _shadowClone(nm.inner, stripInnerShadows: stripInnerShadows, budget: budget);
      case Ref r:
        return _shadowClone(r.body, stripInnerShadows: stripInnerShadows, budget: budget);
      case Tok t:
        return t;
      case Lit l:
        if (l.code.contains('HtmlRequestScope.') ||
            l.code.contains('RouteScope.') ||
            l.code.contains('CssStates.') ||
            l.code.contains('context.state') ||
            l.code.contains('context.keyframes') ||
            l.code.contains('context.isOn')) {
          return null;
        }
        return Lit(l.code, k: l.k, stringValue: l.stringValue, hostExpr: l.hostExpr);
      case Sel s:
        final flag = _shadowClone(s.flag, stripInnerShadows: stripInnerShadows, budget: budget);
        final on = _shadowClone(s.on, stripInnerShadows: stripInnerShadows, budget: budget);
        final off = _shadowClone(s.off, stripInnerShadows: stripInnerShadows, budget: budget);
        if (flag == null || on == null || off == null) return null;
        return Sel(s.attr, flag, on, off, renames: s.renames, otherOn: s.otherOn);
      case Call c:
        if (_dropShadowBase[c] case final baseChild?) {
          if (stripInnerShadows) {
            return _shadowClone(baseChild, stripInnerShadows: true, budget: budget);
          }
          if (budget[1] <= 0) return null;
          budget[1]--;
        }
        if (_dropShadowBlockedCalls.contains(c.name)) return null;
        if (c.name == 'KeyedSubtree' || c.name == 'Semantics' || c.name == 'ExcludeSemantics') {
          final inner = c.named['child'];
          return inner == null ? null : _shadowClone(inner, stripInnerShadows: stripInnerShadows, budget: budget);
        }
        final newPos = <X>[];
        for (final p in c.pos) {
          final cp = _shadowClone(p, stripInnerShadows: stripInnerShadows, budget: budget);
          if (cp == null) return null;
          newPos.add(cp);
        }
        final newNamed = <String, X>{};
        for (final e in c.named.entries) {
          if (e.key == 'key') continue;
          if ((c.name == 'SvgPicture.string' || c.name.startsWith('Image')) &&
              (e.key == 'semanticsLabel' || e.key == 'excludeFromSemantics')) {
            continue;
          }
          final cv = _shadowClone(e.value, stripInnerShadows: stripInnerShadows, budget: budget);
          if (cv == null) return null;
          newNamed[e.key] = cv;
        }
        return c.rebuild(pos: newPos, named: newNamed);
      case MapX m:
        final items = <X>[];
        for (final i in m.items) {
          final ci = _shadowClone(i, stripInnerShadows: stripInnerShadows, budget: budget);
          if (ci == null) return null;
          items.add(ci);
        }
        return MapX(m.keys, items);
      case TypedListX l:
        final items = <X>[];
        for (final i in l.items) {
          final ci = _shadowClone(i, stripInnerShadows: stripInnerShadows, budget: budget);
          if (ci == null) return null;
          items.add(ci);
        }
        return TypedListX(l.elementType, items);
      case ListX l:
        final items = <X>[];
        for (final i in l.items) {
          final ci = _shadowClone(i, stripInnerShadows: stripInnerShadows, budget: budget);
          if (ci == null) return null;
          items.add(ci);
        }
        return ListX(items);
      case Fn f:
        final body = _shadowClone(f.body, stripInnerShadows: stripInnerShadows, budget: budget);
        return body == null ? null : Fn(f.params, body);
      case Then t:
        final target = _shadowClone(t.target, stripInnerShadows: stripInnerShadows, budget: budget);
        return target == null ? null : Then(target, t.suffix);
      case Pick p:
        final runs = <(int, X)>[];
        for (final (w, v) in p.runs) {
          final cv = _shadowClone(v, stripInnerShadows: stripInnerShadows, budget: budget);
          if (cv == null) return null;
          runs.add((w, cv));
        }
        return Pick(runs, p.tokens);
      case Cond c:
        if (c.test.contains('context.isOn')) return null;
        final item = _shadowClone(c.item, stripInnerShadows: stripInnerShadows, budget: budget);
        return item == null ? null : c.withItem(item);
      case RecordX r:
        final fields = <(String, X)>[];
        for (final (k, v) in r.fields) {
          final cv = _shadowClone(v, stripInnerShadows: stripInnerShadows, budget: budget);
          if (cv == null) return null;
          fields.add((k, cv));
        }
        return RecordX(fields);
    }
  }

  /// Wraps [drawn] with a single behind-child `drop-shadow(...)` layer inside a
  /// `Stack`. Preserves secondary shadows for shallow chains/nesting within a
  /// strict AST node budget (`<= 64` nodes, `<= 1` inner shadow level), and
  /// strips nested shadow layers beyond that bound so deep nesting stays
  /// strictly linear (`O(d)`) rather than exponential (`O(2^d)`).
  X _wrapDropShadow(Node n, ({double dx, double dy, double blur, String? color}) s, X drawn) {
    final colorArgb = _paintColorArgb(n, s.color ?? 'currentcolor');
    if (colorArgb != null && (colorArgb >>> 24) == 0) return drawn;
    final colorX = _paintColor(n, s.color);
    if (colorX == null) return drawn;

    // First try cloning with 1 level of inner drop-shadow intact (preserves
    // chained `drop-shadow(10px 0) drop-shadow(0 10px)` secondary shadows);
    // on deeper nesting or larger trees, peel inner shadows to stay O(d).
    final clone =
        _shadowClone(drawn, stripInnerShadows: false, budget: [64, 1]) ??
        _shadowClone(drawn, stripInnerShadows: true, budget: [256, 0]);
    if (clone == null) {
      stats.gap('filter: drop-shadow on stateful or large subtree');
      return drawn;
    }

    X layer = Call(
      'ColorFiltered',
      named: {
        'colorFilter': Call('ColorFilter.mode', pos: [colorX, const Lit('BlendMode.srcIn')]),
        'child': clone,
      },
    );
    if (s.blur > 0) {
      layer = Call(
        'ImageFiltered',
        named: {'imageFilter': _blur(s.blur), 'child': layer},
        ctorConst: false,
      );
    }
    if (s.dx != 0 || s.dy != 0) {
      layer = Call(
        'Transform.translate',
        named: {
          'offset': Call('Offset', pos: [nx(s.dx), nx(s.dy)]),
          'child': layer,
        },
        ctorConst: false,
      );
    }
    final shadowLayer = Call(
      'Positioned.fill',
      named: {
        'child': Call(
          'ExcludeSemantics',
          named: {
            'child': Call('IgnorePointer', named: {'child': layer}),
          },
        ),
      },
    );
    final stack = Call(
      'Stack',
      named: {
        'clipBehavior': const Lit('Clip.none'),
        'fit': const Lit('StackFit.passthrough'),
        'children': ListX([shadowLayer, drawn]),
      },
    );
    // Point directly to the base non-shadowed child so outer levels peel in O(1).
    _dropShadowBase[stack] = (drawn is Call ? _dropShadowBase[drawn] : null) ?? drawn;
    return stack;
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
