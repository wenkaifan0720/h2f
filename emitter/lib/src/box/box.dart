part of '../emitter.dart';

/// Core box lowering dispatch, display/edge helpers, host slots, and primitives.
extension _BoxDispatch on Emitter {
  bool _isAbs(Node n) => n['position'] == 'absolute' || n['position'] == 'fixed';

  bool _isPositioned(Node n) => (n['position'] ?? 'static') != 'static';

  String _display(Node n) {
    final known = _displays[n];
    if (known != null) return known;
    final d = _displayOf(n);
    _displays[n] = d;
    return d;
  }

  /// Whether inline [n] holds a block-level box in flow, as its child or
  /// through inline boxes in it (CSS 2.1 9.2.1.1). Read off the children's
  /// own `display`: [_display] of a child asks after its parent's.
  bool _holdsBlock(Node n) => n.kids.any((k) {
    if (k is! Node || _isAbs(k) || (k['float'] ?? 'none') != 'none') return false;
    if (k.pseudo != null && const {null, 'none', 'normal'}.contains(k['content'])) return false;
    final d = (k['display'] ?? (_blockTags.contains(k.tag) ? 'block' : 'inline')).trim();
    if (d == 'inline') return _holdsBlock(k);
    return d.startsWith('list-item') || const {'block', 'flex', 'grid', 'table', 'flow-root'}.contains(d);
  });

  String _displayOf(Node n) {
    // A pseudo-element that is there only in some state or range (FORMAT v2)
    // has `content: none` in the others, or none at all (`normal`).
    if (n.pseudo == 'marker') return 'inline';
    if (n.pseudo != null && const {null, 'none', 'normal'}.contains(n['content'])) return 'none';
    var d = (n['display'] ?? (_blockTags.contains(n.tag) ? 'block' : 'inline')).trim();
    if (d.startsWith('list-item')) d = 'block';
    // An inline box with a block-level box in it is broken round that block
    // into anonymous blocks (CSS 2.1 9.2.1.1): laid out as a block, its box
    // is the one the browser reports, the union of its pieces.
    if (d == 'inline' && n.pseudo == null && _holdsBlock(n)) d = 'block';
    final p = n.parent;
    final blockify = (p != null && _isFlexBox(p)) || _isAbs(n) || n == page.root;
    if (blockify) {
      d = switch (d) {
        'inline' || 'inline-block' || 'inline list-item' => 'block',
        'inline-flex' => 'flex',
        'inline-grid' => 'grid',
        '-webkit-inline-box' => '-webkit-box',
        _ => d,
      };
    }
    return d;
  }

  bool _isFlexBox(Node n) {
    final d = _display(n);
    return d == 'flex' || d == 'inline-flex';
  }

  bool _hidden(Node n) {
    for (Node? p = n; p != null; p = p.parent) {
      if (_display(p) == 'none') return true;
    }
    return false;
  }

  /// Whether [n] is a visually hidden (`opacity: 0` or `<= 1px × 1px`) radio or
  /// checkbox `<input>` that has an associated `<label>` acting as its control.
  bool _isSrHiddenInput(Node n) {
    if (options.keys || options.referenceOnly) return false;
    if (n.tag != 'input') return false;
    final type = (n.attrs['type'] ?? '').toLowerCase();
    if (type != 'radio' && type != 'checkbox') return false;
    final op = _opacity(n['opacity']);
    final w = parseLen(n['width']), h = parseLen(n['height']);
    final tiny = (w != null && w.isPx && w.px <= 1.5) && (h != null && h.isPx && h.px <= 1.5);
    final invisible = (op != null && op <= 0.001) || tiny;
    if (!invisible) return false;
    for (var p = n.parent; p != null; p = p.parent) {
      if (p.tag == 'label') return true;
    }
    final domId = n.attrs['id']?.trim();
    if (domId != null && domId.isNotEmpty) {
      return _labelForIds.contains(domId);
    }
    return false;
  }

  void _containingBlocks() {
    for (final n in _elements) {
      if (n == page.root || !_isAbs(n) || _hidden(n) || _isSrHiddenInput(n)) continue;
      var cb = n.parent;
      bool auto(String s) => n[s] == null || n[s] == 'auto';
      final parent = n.parent!;
      final staticOnly = const ['top', 'right', 'bottom', 'left'].every(auto);
      if (n['position'] == 'fixed') {
        cb = _fixedHost(n);
      } else if (staticOnly &&
          const {
            'block',
            'inline-block',
            'flex',
            'inline-flex',
            'grid',
            'inline-grid',
            'flow-root',
          }.contains(_display(parent))) {
        // With every inset `auto` the box stands where it would in its
        // parent (CSS 2.1 10.3.7, css-flexbox-1 4.1): it is laid out there.
        cb = parent;
      } else {
        while (cb != null && cb != page.root && !_isPositioned(cb)) {
          cb = cb.parent;
        }
      }
      _absAt.putIfAbsent(cb ?? page.root, () => []).add(n);
    }
  }

  double _pxOf(Node n, String p) {
    final v = n[p];
    if (v == null) return 0;
    final l = parseLen(_resolveCh(n, v));
    if (l == null || l.keyword != null) return 0;
    if (l.share != null) stats.gap('% $p');
    return l.px;
  }

  Edges _padding(Node n) {
    final stripH = _hoistedHorizPadNodes.contains(n);
    final x = <String, String>{};
    for (final s in const ['left', 'top', 'right', 'bottom']) {
      if (stripH && (s == 'left' || s == 'right')) continue;
      final raw = n['padding-$s'];
      if (raw == null) continue;
      final l = parseLen(_resolveCh(n, raw));
      if (l != null && l.isFixed && l.viewport) {
        x[s] = _nonNegLenX(l).render(false);
      }
    }
    return Edges(
      stripH ? 0 : math.max(0, _pxOf(n, 'padding-left')),
      math.max(0, _pxOf(n, 'padding-top')),
      stripH ? 0 : math.max(0, _pxOf(n, 'padding-right')),
      math.max(0, _pxOf(n, 'padding-bottom')),
      x: x.isEmpty ? null : x,
    );
  }

  /// Margin edges, preserving viewport-dependent Dart expressions (`vw`, `vh`,
  /// `clamp(...)`) so plain Flutter `Padding` widgets match `FlexCell` across
  /// viewport widths.
  Edges _marginEdges(Node n, {double? top, double? bottom, bool skipHorizontal = false}) {
    Len? len(String s) => parseLen(n['margin-$s']);
    double mpx(Len? l) {
      if (l == null || l.keyword != null) return 0;
      if (l.dart != null) return l.px;
      return l.px + l.vw * mathViewportWidth + l.vh * mathViewportHeight;
    }

    final ml = skipHorizontal ? null : len('left');
    final mr = skipHorizontal ? null : len('right');
    final mt = len('top');
    final mb = len('bottom');
    final mtPx = top ?? mpx(mt);
    final mbPx = bottom ?? mpx(mb);
    final x = <String, String>{
      if (ml != null && ml.isFixed && ml.viewport) 'left': _lenX(ml).render(false),
      if (mr != null && mr.isFixed && mr.viewport) 'right': _lenX(mr).render(false),
      if (mt != null && mt.isFixed && mt.viewport && (top == null || (mtPx - mpx(mt)).abs() < 1e-6))
        'top': _lenX(mt).render(false),
      if (mb != null && mb.isFixed && mb.viewport && (bottom == null || (mbPx - mpx(mb)).abs() < 1e-6))
        'bottom': _lenX(mb).render(false),
    };
    return Edges(mpx(ml), mtPx, mpx(mr), mbPx, x: x.isEmpty ? null : x);
  }

  double _borderSide(Node n, String side) {
    final style = n['border-$side-style'] ?? 'none';
    if (style == 'none' || style == 'hidden') return 0;
    return borderWidth(n['border-$side-width']);
  }

  Edges _border(Node n) {
    final e = Edges(_borderSide(n, 'left'), _borderSide(n, 'top'), _borderSide(n, 'right'), _borderSide(n, 'bottom'));
    if (n.id == null || !_collapsedCells.contains(n.id)) {
      final d = _display(n);
      if ((d == 'table' || d == 'inline-table') && n['border-collapse'] == 'collapse') {
        final c = _collapsed(n);
        return c == null ? e : Edges(c.$1.l / 2, c.$1.t / 2, c.$1.r / 2, c.$1.b / 2);
      }
      return e;
    }
    // A cell of a `border-collapse: collapse` table has half of each border
    // it shares in its own box (CSS 2.1 17.6.2): counting full 1px rules per
    // cell makes each row 0.5px taller than Chrome. The border on an edge is
    // the widest of the ones that meet there, the cell's or its neighbour's,
    // row's or table's (17.6.2.1): a rule on the top of each cell is the bottom of the cell
    // over it too, and half of it is in each.
    final c = _collapsed(n);
    return c == null ? e : Edges(c.$1.l / 2, c.$1.t / 2, c.$1.r / 2, c.$1.b / 2);
  }

  bool _borderBox(Node n) => n['box-sizing'] == 'border-box';

  /// Whether [n] is a non-replaced authored `display: inline` element that was
  /// promoted to `'block'` solely because it wraps an in-flow block child
  /// (CSS 2.1 §9.2.1.1 anonymous block splitting). `width`, `height`, `min-*`,
  /// `max-*`, and `overflow` do not apply to non-replaced inline elements
  /// (CSS 2.1 §10.2, §10.6.1, CSS Overflow §3).
  bool _isSplitInline(Node n) {
    if (n.pseudo != null || _isAbs(n) || identical(n, page.root)) return false;
    final p = n.parent;
    if (p != null) {
      final pd = _display(p);
      if (pd == 'flex' || pd == 'inline-flex' || pd == 'grid' || pd == 'inline-grid') return false;
    }
    final raw = (n['display'] ?? (_blockTags.contains(n.tag) ? 'block' : 'inline')).trim();
    return raw == 'inline' && _holdsBlock(n);
  }

  /// A declared size as the border box's: under `content-box` the padding and
  /// the border are added (CSS 2.1 10.2, css-sizing-3 3.1).
  Len? _bb(Node n, String prop, {required bool horizontal}) =>
      _bbOf(n, prop, _laid(n, prop), horizontal: horizontal);

  /// [_bb] of [raw], a value of [prop].
  Len? _bbOf(Node n, String prop, String? raw, {required bool horizontal}) {
    if (_isSplitInline(n)) return null;
    final l = parseLen(raw == null ? null : _resolveCh(n, raw));
    if (l == null) {
      if (raw != null) stats.gap('$prop: $raw'.split('(').first);
      return null;
    }
    if (l.keyword != null) return l.keyword == 'auto' || l.keyword == 'none' ? null : l;
    final f = horizontal ? (_padding(n) + _border(n)).h : (_padding(n) + _border(n)).v;
    // A border box is never thinner than its padding and border: the content
    // box under it floors at zero (css-sizing-3 3.1; an sr-only link's 1px
    // with 16px of padding a side is 32px).
    if (_borderBox(n)) return l.isPx && l.px < f ? Len(f) : l;
    if (l.dart case final d?) return Len.expr(l.px + f, f == 0 ? d : '$d + ${fmt(f)}', null, l.isNonNeg && f >= 0);
    return Len(l.px + f, l.share, l.vw, l.vh);
  }

  /// Convert a bounded percentage math expression (`width: clamp(120px, 44%, 200px)`)
  /// into border-box preferred/min/max lengths.
  ({Len preferred, Len? min, Len? max})? _bbBounded(Node n, String prop, {required bool horizontal}) {
    final raw = n[prop];
    if (raw == null) return null;
    final b = parseBoundedPercentLen(_resolveCh(n, raw));
    if (b == null) return null;
    final f = horizontal ? (_padding(n) + _border(n)).h : (_padding(n) + _border(n)).v;
    Len adjust(Len l) {
      if (_borderBox(n)) return l.isPx && l.px < f ? Len(f) : l;
      if (l.dart case final d?) {
        return Len.expr(l.px + f, f == 0 ? d : '($d + ${fmt(f)})', l.share, l.isNonNeg && f >= 0);
      }
      return Len(l.px + f, l.share, l.vw, l.vh);
    }

    return (
      preferred: adjust(b.preferred),
      min: b.min == null ? null : adjust(b.min!),
      max: b.max == null ? null : adjust(b.max!),
    );
  }

  /// HTML §15.5.8: the rendered `<legend>` of a `<fieldset>` (first in-flow
  /// `<legend>` child).
  Node? _renderedLegendOf(Node fs) {
    if (fs.tag != 'fieldset') return null;
    for (final k in fs.kids) {
      if (k is Node && !_isAbs(k) && _display(k) != 'none' && k.tag == 'legend') {
        return k;
      }
    }
    return null;
  }

  /// The rendered legend of [n], a bordered `<fieldset>`, that stands in its top
  /// border (HTML §15.5.8), and how far that sets the border down: the line is
  /// drawn through the middle of the legend, and what is in the box starts
  /// under it. Null where there is no legend or no top border, or the legend
  /// is not one line of text of a known height.
  ({Node legend, double drop})? _notchOf(Node n) {
    if (options.referenceOnly || n.tag != 'fieldset') return null;
    final legend = _renderedLegendOf(n), line = _border(n).t;
    if (legend == null || line <= 0 || (legend['float'] ?? 'none') != 'none' || _srOnly(legend)) return null;
    if (!(_bb(n, 'height', horizontal: false)?.isAuto ?? true)) return null;
    final high = _textHigh(legend), wide = _mostOuterWidth(legend), room = _lineRoomFloor(n);
    if (high == null || wide == null || (room != null && wide > room)) return null;
    final m = _marginEdges(legend);
    final all = high + m.t + m.b;
    return all > line ? (legend: legend, drop: (all - line) / 2) : null;
  }

  /// [drawn], the box of the fieldset [n] under its border, with its legend in
  /// the notch of that border ([_notchOf]) at the start of its content.
  X _notched(Node n, ({Node legend, double drop}) notch, X drawn) {
    final (:legend, :drop) = notch;
    final m = _marginEdges(legend), line = _border(n), start = line + _padding(n);
    // The border is left out behind the legend: what is behind the border
    // shows, the box's own background.
    final behind = _shownBehind(n.parent), own = behind == null ? null : _shownBehind(n);
    X child = _box(legend, const Ctx(Parent.stack));
    if (own != null && ((_paintColorArgb(legend, legend['background-color']) ?? 0) >>> 24) != 0xFF) {
      final cover = _color(_argbToCssRgba(own));
      child = own == behind
          ? Call('ColoredBox', named: {'color': cover, 'child': child})
          : Call(
              'Stack',
              named: {
                'children': ListX([
                  Call(
                    'Positioned',
                    named: {
                      'left': nx(0),
                      'top': nx(drop - m.t),
                      'right': nx(0),
                      'height': nx(line.t),
                      'child': Call('ColoredBox', named: {'color': cover}),
                    },
                  ),
                  child,
                ]),
              },
            );
    }
    final rtl = _rtl(n);
    return Call(
      'Stack',
      named: {
        'clipBehavior': const Lit('Clip.none'),
        'fit': const Lit('StackFit.passthrough'),
        'children': ListX([
          Call(
            'Padding',
            named: {
              'padding': Call('EdgeInsets.only', named: {'top': nx(drop)}),
              'child': drawn,
            },
          ),
          Call(
            'Positioned',
            named: {if (rtl) 'right': nx(start.r + m.r) else 'left': nx(start.l + m.l), 'top': nx(m.t), 'child': child},
          ),
        ]),
      },
    );
  }

  /// The one colour drawn over [n] and all it stands on, white under the
  /// page; null where a picture or a gradient is in it.
  int? _shownBehind(Node? n) {
    final over = <int>[];
    for (var p = n; p != null; p = p.parent) {
      if (_hasLayers(p) || (p['backdrop-filter'] ?? 'none') != 'none') return null;
      final c = _paintColorArgb(p, p['background-color']) ?? 0;
      if (c >>> 24 != 0) over.add(c);
      if (c >>> 24 == 0xFF) break;
    }
    return over.reversed.fold<int>(0xFFFFFFFF, (under, c) => _srcOverArgb(c, under));
  }

  /// HTML §15.5.10: the rendered `<legend>` of a `<fieldset>` (first in-flow
  /// `<legend>` child) is shrink-to-fit (`fit-content`) when `width: auto`.
  bool _isRenderedLegend(Node n) {
    if (n.tag != 'legend') return false;
    final p = _boxParent(n);
    if (p == null || p.tag != 'fieldset') return false;
    return identical(_renderedLegendOf(p), n);
  }

  double? _num(String? v) => v == null ? null : double.tryParse(v.trim());

  /// Parses CSS Color 4 `<alpha-value>` (`<number>` or `<percentage>`) for
  /// `opacity`, clamped to `[0.0, 1.0]`.
  double? _opacity(String? v) {
    final s = v?.trim();
    if (s == null) return null;
    if (s.endsWith('%')) {
      final n = double.tryParse(s.substring(0, s.length - 1).trim());
      return n == null ? null : (n / 100.0).clamp(0.0, 1.0).toDouble();
    }
    final n = double.tryParse(s);
    return n?.clamp(0.0, 1.0).toDouble();
  }

  static final _pageVisIndex = Expando<_PageVisIndex>('page visibility index');
  static final _emitterVisMemo = Expando<_EmitterVisMemo>('emitter visibility memo');

  _EmitterVisMemo _visMemo() => _emitterVisMemo[this] ??= _EmitterVisMemo();

  static bool _hides(String? visibility) => visibility == 'hidden' || visibility == 'collapse';

  /// What `visibility` hides anywhere on the page, read once for all its
  /// variants: on most pages nothing, and no box has more to ask.
  _PageVisIndex _visIndex() => _pageVisIndex[_origin] ??= () {
    var anyHidden = false;
    final mixed = <String>{};
    void mix(Node n) {
      if (n.id case final id? when !mixed.add(id)) return;
      n.elementKids.forEach(mix);
    }

    bool shows(Node n) {
      final at = (n.id == null ? null : _origin[n.id]) ?? n;
      final set = {
        for (final (style, states) in [(at.style, at.states), for (final r in at.ranges) (r.style, r.states)]) ...[
          style['visibility'],
          for (final d in states.values) d.style['visibility'],
        ],
      };
      final hidden = set.any(_hides);
      anyHidden = anyHidden || hidden;
      final shownInside = n.elementKids.map(shows).toList().contains(true);
      if (hidden && shownInside) mix(n);
      return shownInside || set.contains('visible');
    }

    shows(page.root);
    return _PageVisIndex(anyHidden: anyHidden, mixed: mixed);
  }();

  /// Whether [n] is hidden in this variant, itself or by what it is in:
  /// `visibility` is inherited (CSS 2.1 11.2). A hidden root waits for a script
  /// to show the page, and an animated `visibility` is not followed: both count
  /// as visible.
  bool _isHidden(Node n) {
    if (!_visIndex().anyHidden || n.tag == 'html' || n.tag == 'body') return false;
    return _visMemo().hidden[n] ??= switch (n['visibility']) {
      _ when _keyframesOf(n).any((f) => f.style.containsKey('visibility')) => false,
      null || '' || 'inherit' || 'unset' => n.parent != null && _isHidden(n.parent!),
      final v => _hides(v),
    };
  }

  /// Whether [n] is hidden with all that is drawn in its widget: what is in a
  /// hidden box can be visible again.
  bool _hiddenSubtree(Node n) {
    if (!_isHidden(n)) return false;
    return _visMemo().hiddenSubtree[n] ??= n.elementKids.every(
      (k) => !_staysInParentWidgetTree(k) || _display(k) == 'none' || _hiddenSubtree(k),
    );
  }

  /// Whether [n] sets a `visibility` that hides it, in some state or at some
  /// width, where its `opacity` does not already.
  bool _hiddenSomewhere(Node n) => _visMemo().hiddenSomewhere[n] ??= () {
    if (n.tag == 'html' || n.tag == 'body' || _keyframesOf(n).any((f) => f.style.containsKey('visibility'))) return false;
    return _everyStyle(n).any((s) => _hides(s['visibility']) && (_opacity(s['opacity']) ?? 1) > 0);
  }();

  /// The nearest element round [n] with a box of its own that [n] is drawn in.
  Node? _boxRound(Node n) {
    for (var at = n; at.parent != null && _staysInParentWidgetTree(at);) {
      at = at.parent!;
      if (!_boxless.contains(_display(at))) return at;
    }
    return null;
  }

  static const _boxless = {
    'contents', 'inline', 'table-row', 'table-row-group', 'table-header-group', 'table-footer-group', //
  };

  /// Whether the box [n] is drawn in is hidden with all it holds.
  bool _hiddenAround(Node n) {
    final box = _boxRound(n);
    return box != null && _hiddenSubtree(box);
  }

  /// Whether text in the style [t], of [n] or an inline box in it, is hidden
  /// while the box that draws it is not: then its own colour hides it.
  bool _hidesText(Map<String, String> t, Node? n) {
    if (!_hides(t['visibility']) || !_visIndex().anyHidden) return false;
    if (n == null) return true;
    if (_isHidden(n)) return !(_boxless.contains(_display(n)) ? _hiddenAround(n) : _hiddenSubtree(n));
    Node? sets = n;
    while (sets != null && const {null, '', 'inherit', 'unset'}.contains(sets['visibility'])) {
      sets = sets.parent;
    }
    return !_hides(sets?['visibility']);
  }

  /// [drawn], the box of [n], where `visibility` hides it: it keeps its room,
  /// paints nothing and takes no tap (CSS 2.1 11.2). A box that holds something
  /// visible drops its own paint and text instead ([_buildBox], [_hidesText]).
  X _applyVisibility(Node n, X drawn) {
    final index = _visIndex();
    if (!index.anyHidden) return drawn;
    // What is hidden round a box that shows again changes with that box.
    if (_recordBoxes case final record? when index.mixed.isNotEmpty && !record.unsafe.contains(index.mixed.first)) {
      record.unsafe.addAll(index.mixed);
    }
    final hidden = _hiddenSubtree(n);
    if (!_hiddenSomewhere(n) && (!hidden || _opacity(n['opacity']) == 0 || _hiddenAround(n))) return drawn;
    return Call(
      'Visibility',
      named: {
        'visible': Lit('${!hidden}'),
        'maintainState': const Lit('true'),
        'maintainAnimation': const Lit('true'),
        'maintainSize': const Lit('true'),
        'child': drawn,
      },
    );
  }

  bool _clips(Node n) {
    if (_isSplitInline(n)) return false;
    bool c(String? v) => v != null && v != 'visible';
    return c(n['overflow-x']) || c(n['overflow-y']) || c(n['overflow']);
  }

  /// The element's border box, keyed, moved by `position: relative`. Its
  /// parent adds what places it (FlexCell, Positioned, Expanded).
  X _box(Node n, Ctx ctx, {bool frame = false}) {
    if (_bandCaches == null) return _buildBox(n, ctx, frame);
    return _cachedBox(
      n,
      (ctx.parent, ctx.tightW, ctx.tightH, ctx.fillW, ctx.boundedH, ctx.measuredH, frame),
      () => _buildBox(n, ctx, frame),
      boxCtx: ctx,
      boxFrame: frame,
    );
  }

  X _buildBox(Node n, Ctx ctx, bool frame) {
    final was = _useNode;
    _useNode = n;
    final X box;
    try {
      box = _closedOrBox(n, ctx, frame: frame);
    } finally {
      _useNode = was;
    }
    final sized = _tableWidth(n, box);
    if (!(_Flex._lifts[n] ?? false)) return sized;
    // Painted with its line's positioned layer, out of the item round it.
    _usesCssBox = true;
    return _cssBox(Call('Lifted', named: {'child': sized}), 'a stacking context painted over a later flex item');
  }

  X _closedOrBox(Node n, Ctx ctx, {bool frame = false}) {
    final box = _boxOf(n, ctx, frame: frame);
    if (!_inClosedDetails(n)) return box;
    // Laid out in the room it would have, at no height, and not drawn.
    return Call(
      'SizedBox',
      named: {
        'height': nx(0),
        'child': Call(
          'OverflowBox',
          named: {
            'alignment': const Lit('Alignment.topLeft'),
            'maxHeight': const Lit('double.infinity'),
            if (!options.referenceOnly) 'fit': const Lit('.deferToChild'),
            'child': Call('Offstage', named: {'child': box}),
          },
        ),
      },
    );
  }

  // A block container can export a baseline from an in-flow line or a
  // block child with its own baseline set (CSS Align 3 §9.1). An empty
  // flex or grid container contributes none. A FlexLine used to lay out
  // normal flow would otherwise synthesize one from its first child.
  bool _withoutFlowBaseline(Node n) {
    if (_Flow._replacedTags.contains(n.tag) || n.control != null) return false;
    final display = _display(n);
    final kids = _inFlow(n);
    if (display == 'flex' || display == 'grid') return kids.isEmpty;
    if (display != 'block' && display != 'flow-root') return false;
    return kids.every((k) {
      if (k is Run) return k.text.trim().isEmpty && (n.text?['white-space'] ?? 'normal') == 'normal';
      final c = k as Node;
      return _floated(c) || (!_inlineLike(c) && _withoutFlowBaseline(c));
    });
  }

  /// Whether [n] is there for a screen reader alone, in every band and
  /// state: the `sr-only` pattern -- out of the flow, a pixel square,
  /// clipped to nothing -- round text and nothing else.
  bool _srOnly(Node n) {
    if (n.kids.any((k) => k is Node)) return false;
    for (final s in _everyStyle(n)) {
      if (s['position'] != 'absolute' || s['width'] != '1px' || s['height'] != '1px') return false;
      if (s['overflow-x'] != 'hidden' && s['overflow-x'] != 'clip') return false;
      final nothing = RegExp(r'^rect\(0(px)?,? 0(px)?,? 0(px)?,? 0(px)?\)$').hasMatch(s['clip'] ?? '');
      if (!nothing && s['clip-path'] != 'inset(50%)') return false;
    }
    return true;
  }

  /// Whether [n] is what a `details` that is not open holds past its
  /// summary: laid out where it would be, under the summary, and taking no
  /// room and drawing nothing (html 4.11.1; Chrome's slot for it is
  /// `content-visibility: hidden`, and measures it there). Without this check,
  /// closed `<details>` children would lay out and inflate the box height.
  bool _inClosedDetails(Node n) {
    final p = n.parent;
    if (p == null || p.tag != 'details' || p.attrs.containsKey('open')) return false;
    for (final k in p.kids) {
      if (k is Node && k.tag == 'summary') return !identical(k, n);
    }
    return true;
  }

  X _wrapSlotLoop(Node n, X item) {
    if (n.hostRepeat case final repeat?) {
      final collection = _binding(repeat.collection);
      final count = repeat.countExpr ?? '$collection.length';
      return ForX.indexed(_loopIndex(repeat), RegExp(r'^\d+$').hasMatch(count) ? count : _binding(count), item);
    }
    return n.slotLoop == null ? item : ForX.indexed(n.slotLoop!.varName, n.slotLoop!.countExpr, item);
  }

  X _hostWidget(HostSlot slot, HostRepeat? repeat) {
    X param(Object? v) => switch (v) {
      {'ref': final String ref} => Lit(_binding(ref), k: false, hostExpr: true),
      String value => Lit.string(value),
      bool() || num() || null => Lit('$v'),
      List values => ListX(values.map(param).toList()),
      _ => throw const FormatException('Invalid host parameter'),
    };
    final target = repeat?.templateRef ?? slot.role;
    final owner = slot.owner == null ? '' : '${_binding(slot.owner!)}.';
    final args = <String, X>{};
    if (repeat != null) {
      final index = _loopIndex(repeat);
      args['index'] = Lit(index, k: false, hostExpr: true);
      if (repeat.itemId case final id?) args['itemId'] = Lit(_binding(id), k: false, hostExpr: true);
      if (repeat.selectionPredicate case final predicate?) {
        final operands = predicate.split('==').map((s) => _binding(s.trim())).toList();
        if (operands.length > 2) throw const FormatException('Invalid host selection');
        args['selected'] = Lit(operands.join(' == '), k: false, hostExpr: true);
      }
      if (repeat.measuredBy case final ref?) args['key'] = Lit('${_binding(ref)}[$index]', k: false, hostExpr: true);
    }
    for (final e in slot.params.entries) {
      final name = _binding(e.key, identifier: true);
      if (args.containsKey(name) || (name == 'onTap' && slot.actionId != null)) {
        throw FormatException('Duplicate host parameter', name);
      }
      args[name] = param(e.value);
    }
    if (slot.actionId case final action?) {
      args['onTap'] = options.hostTarget.hasBindings && !action.contains('.')
          ? Tap(_useNode?.id ?? '', _binding(action, identifier: true), explicit: true)
          : Lit(_binding(action), k: false, hostExpr: true);
    }
    return Call(
      '$owner${_binding(target)}',
      pos: [const Lit('context', k: false)],
      named: args,
      ctorConst: false,
      hostCall: true,
    );
  }

  X _boxOf(Node n, Ctx ctx, {bool frame = false}) {
    stats.elements++;
    if (n.hostSlot case final slot?) return _hostWidget(slot, n.hostRepeat);
    if (n.hostRepeat?.templateRef case final role?) return _hostWidget(HostSlot(role: role), n.hostRepeat);
    if (n.slotExpr case final expr?) return Lit(expr, k: false, hostExpr: true);
    if (_srOnly(n)) {
      // Read out, not drawn: its text as a label on an empty box of its
      // size, where it is.
      final label = Emitter._textOf(n).replaceAll(RegExp(r'\s+'), ' ').trim();
      final box = Call(
        'SizedBox',
        named: {
          'key': options.keys && n.id != null ? Call('Key', pos: [Lit(str(n.id!))]) : null,
          'width': nx(_bb(n, 'width', horizontal: true)?.px ?? 1),
          'height': nx(_bb(n, 'height', horizontal: false)?.px ?? 1),
        },
      );
      if (label.isEmpty) return box;
      return Call('Semantics', named: {'label': Lit(str(label)), 'child': box}, ctorConst: false);
    }
    final tag = n.tag;
    final notch = _notchOf(n);
    final pad = notch == null ? _padding(n) : _padding(n) + Edges(0, notch.drop, 0, 0), bor = _border(n);
    final w = frame ? null : _bb(n, 'width', horizontal: true);
    final hoistedCellH = _hoistedTableCellHeight.contains(n);
    final h = frame || hoistedCellH ? null : (_bb(n, 'height', horizontal: false) ?? _svgHeightAttr(n));
    final tightW =
        ctx.tightW ||
        (w?.isPx ?? false) ||
        (!options.referenceOnly &&
            ((w?.isFixed ?? false) ||
                (ctx.parent != Parent.flexLine && ctx.fillW && (w == null || w.isAuto || _isFullWidthShare(n)))));
    final tightH = ctx.tightH || (h?.isPx ?? false);
    final statedH = h != null && h.isFixed;
    final boundedH = statedH || ctx.boundedH;
    final measuredH = !options.referenceOnly && !statedH && (ctx.measuredH || ctx.parent == Parent.flexLine);
    final display = _display(n);

    final cascade = n.id == null ? null : _cascadePlan?[n.id!];
    Call? cascadeMerge;
    final prevTextBase = _textBase;
    final prevTextBaseKey = _textBaseKey;
    if (cascade != null && _textBase != null) {
      if (_pushCascadeTextBase(n, cascade) case (final mergeStyle, final nextBase, final nextKey)) {
        cascadeMerge = mergeStyle;
        _textBase = nextBase;
        _textBaseKey = nextKey;
      }
    }

    X? content;
    X? body;
    var replaced = false;
    double? natW, natH;
    final _Sizes sizes;
    final outsideMarker = n.marker != null && n.marker!.markerPosition != 'inside' ? n.marker! : null;
    double markerTopOffset = 0;
    try {
      if (tagHooks.contains(tag)) {
        // The OS draws these, or the app: a placeholder of their height,
        // nothing inside.
        stats.placeholders++;
        replaced = true;
        natH = h != null && h.isPx ? h.px : (_staticHeight(n) ?? (tag == 'status-bar' ? options.statusBarHeight : 0));
      } else if (tag == 'icon') {
        // An icon of the design's set: a placeholder of its size.
        stats.placeholders++;
        replaced = true;
        final rawSize = {...n.attrs, ...n.hookAttrs}['size'];
        natW = natH = px(rawSize) ?? double.tryParse(rawSize ?? '') ?? 24;
      } else if (tag == 'svg') {
        replaced = true;
        (natW, natH) = _svgSize(n);
        content = _svg(n);
      } else if (tag == 'img') {
        replaced = true;
        content = _image(n);
        if (_natural[n] case (final nw, final nh, _)) (natW, natH) = (nw, nh);
        if (content case final Call c when c.name == 'Image' || c.name == 'Image.memory') {
          content = _snappedPicture(n, c);
        }
        // A replaced box's content is clipped to the curve inside its border
        // (css-backgrounds-3 5.3).
        final r = content == null ? null : _innerRadius(n, _border(n));
        if (r != null) content = Call('ClipRRect', named: {'borderRadius': r, 'child': content});
      } else if (_controlLine(n) case final line?) {
        content = line;
      } else if (display == 'flex' || display == 'inline-flex') {
        // HTML §15.5.8: a `<fieldset>`'s rendered `<legend>` sits above its
        // anonymous flex content box rather than participating as a flex item
        // (so `row-gap`/`column-gap` and flex row layout do not apply to it).
        final fsLegend = _renderedLegendOf(n);
        final prevHoisted = _hoistedLegend;
        if (fsLegend != null) _hoistedLegend = fsLegend;
        final X flexBody;
        try {
          // `Parent.flexLine` skips `_sized`'s `SizedBox(height: ...)` and queries
          // intrinsic height under unbounded constraints, so never emit vertical
          // `Spacer`/`Expanded` when `ctx.parent == Parent.flexLine`: whether the
          // cell is held to a height is another matter ([HeightFacts]). An auto-width
          // `inline-flex` box is shrink-to-fit, not stretched to a tight width.
          final childrenMayExpand =
              ctx.parent != Parent.flexLine &&
              (statedH ||
                  ((h == null || h.isAuto || (!options.referenceOnly && _isFullHeightShare(n))) &&
                      ctx.tightH &&
                      !measuredH)) &&
              fsLegend == null;
          final flexTightW =
              (w == null || w.isAuto) &&
                  (display == 'inline-flex' ||
                      (!options.referenceOnly && ctx.parent == Parent.column && !_widthFromAbove(n, forLayout: true)))
              ? false
              : tightW;
          flexBody = _flex(
            n,
            Ctx(
              ctx.parent == Parent.flexLine ? Parent.flexLine : Parent.root,
              tightW: flexTightW,
              tightH: childrenMayExpand,
              boundedH: boundedH,
              measuredH: measuredH,
            ),
          );
        } finally {
          _hoistedLegend = prevHoisted;
        }
        if (fsLegend != null) {
          final legW = notch != null
              ? null
              : _plainChild(fsLegend, _pxOf(fsLegend, 'margin-top'), _pxOf(fsLegend, 'margin-bottom'));
          content = legW == null
              ? flexBody
              : Call(
                  'Column',
                  named: {
                    'mainAxisSize': const Lit('MainAxisSize.min'),
                    'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                    'children': ListX([legW, flexBody]),
                  },
                );
        } else {
          content = flexBody;
        }
      } else if (display == 'grid' || display == 'inline-grid') {
        final fsLegend = _renderedLegendOf(n);
        final prevHoisted = _hoistedLegend;
        if (fsLegend != null) _hoistedLegend = fsLegend;
        final X gridBody;
        try {
          gridBody = _grid(n);
        } finally {
          _hoistedLegend = prevHoisted;
        }
        if (fsLegend != null) {
          final legW = notch != null
              ? null
              : _plainChild(fsLegend, _pxOf(fsLegend, 'margin-top'), _pxOf(fsLegend, 'margin-bottom'));
          content = legW == null
              ? gridBody
              : Call(
                  'Column',
                  named: {
                    'mainAxisSize': const Lit('MainAxisSize.min'),
                    'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                    'children': ListX([legW, gridBody]),
                  },
                );
        } else {
          content = gridBody;
        }
      } else if (display == 'table' ||
          display == 'inline-table' ||
          ((display == 'table-header-group' ||
                  display == 'table-row-group' ||
                  display == 'table-footer-group' ||
                  display == 'block') &&
              n.kids.any((k) => k is Node && _display(k) == 'table-row' && !_isAbs(k)))) {
        content = _table(n, tightW: tightW);
      } else if (display == 'ruby') {
        content = _ruby(n);
      } else {
        final prevHoisted = _hoistedLegend;
        if (notch != null) _hoistedLegend = notch.legend;
        try {
          content = _flow(n, tightW: tightW, tightH: tightH, boundedH: boundedH, measuredH: measuredH);
        } finally {
          _hoistedLegend = prevHoisted;
        }
        if (content != null && _onBaseline(n) && _withoutFlowBaseline(n)) {
          content = Call('IgnoreBaseline', named: {'child': content});
        }
        // A cell's content moves inside the cell, which fills its row: the
        // table says how far (`vertical-align`, CSS 2.1 17.5.3).
        if (display == 'table-cell') {
          if (ctx.parent != Parent.column) {
            content = Call('TableShift', named: {'child': content});
          } else if (content != null) {
            final va = n['vertical-align'] ?? 'middle';
            final ma = switch (va) {
              'top' => null,
              'bottom' => 'MainAxisAlignment.end',
              _ => 'MainAxisAlignment.center',
            };
            final isPlainText = content is Call && (content.name == 'Text' || content.name == 'Text.rich');
            if (ma != null || !isPlainText) {
              content = Call(
                'Column',
                named: {
                  'mainAxisSize': const Lit('MainAxisSize.min'),
                  'mainAxisAlignment': ma == null ? null : Lit(ma),
                  'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                  'children': ListX([content]),
                },
              );
            }
          }
        }
      }

      // Outside `::marker` baseline alignment: if the marker's ascent exceeds
      // the list item's first-line ascent, push content down so baselines align
      // (CSS Lists 3 §3.1).
      if (outsideMarker != null && !replaced) {
        final (contentShift, mkTop) = _outsideMarkerOffsets(n, outsideMarker);
        markerTopOffset = mkTop;
        if (contentShift > 0.25 && content != null) {
          content = Call(
            'Padding',
            named: {
              'padding': Call('EdgeInsets.only', named: {'top': nx(double.parse(contentShift.toStringAsFixed(2)))}),
              'child': content,
            },
          );
        }
      }

      // Percentage margins and padding (CSS 2.1 8.3, 8.4).
      content = _sharesRoom(n, content, display: display, width: w, replaced: replaced);

      sizes = _sizesOf(n, w, h, replaced: replaced, frame: frame, natW: natW, natH: natH);

      // The padding box: the border inside, then the clip, the absolutely
      // positioned children's Stack, the padding and the content.
      final abs = tagHooks.contains(tag)
          ? const <Node>[]
          : [
              for (final a in _absAt[n] ?? const <Node>[])
                if (!_placedByParent(a)) a,
            ];
      final clip = _clips(n) && !replaced;
      content = _sizedContent(n, ctx, content, sizes, replaced: replaced, inset: pad + bor);
      body = content;
      if (replaced && content == null) {
        // The size says it all; what the phone or the app draws there is a
        // slot for it, a plain stand-in until the app sets it
        // (placeholders.dart).
        if (_slot(n) case final slot?) body = slot;
      } else if (abs.isEmpty && !clip) {
        if (!(pad + bor).isZero) body = _pad(pad + bor, body);
      } else {
        // A flow with nothing in it is no widget: the Stack takes the size of
        // a box of a set width and height, and elsewhere is as wide as the
        // room and as tall as the padding.
        final emptyFlow =
            body is Call && body.name == 'FlexLine' && (body.named['children'] as ListX?)?.items.isEmpty == true;
        final sized = w != null && w.isFixed && h != null && h.isFixed && ctx.parent != Parent.flexLine;
        // As wide as the room, where there is one; a box that shrinks to fit
        // (no room across: an absolutely positioned box of auto width, a
        // float) has no content to be as wide as, so it is 0 wide (CSS 2.1
        // 10.3.5, 10.3.7). [LimitedBox] caps only an unbounded width.
        if (emptyFlow) {
          body = abs.isEmpty
              ? Call(
                  'LimitedBox',
                  named: {
                    'maxWidth': nx(0),
                    'child': Call('SizedBox', named: {'width': const Lit('double.infinity')}),
                  },
                )
              : null;
        }
        if (!pad.isZero && (body != null || abs.isEmpty)) body = _pad(pad, body);
        final flow = body;
        if (abs.isNotEmpty) {
          final sorted = [...abs]
            ..sort((a, b) {
              final z = _z(a).compareTo(_z(b));
              return z != 0 ? z : _orderOf(a).compareTo(_orderOf(b));
            });
          // `position: fixed` is placed in the viewport (CSS 2.1 10.1), which
          // at no scroll is the top of the page, as wide and as tall as the
          // window.
          bool isFixed(Node a) => a['position'] == 'fixed';
          bool isTopLayerModal(Node a) => a.tag == 'dialog' && a.backdrop != null && a.backdrop!['display'] != 'none';
          final fixed = sorted.where(isFixed).toList()
            ..sort((a, b) {
              final ta = isTopLayerModal(a) ? 1 : 0;
              final tb = isTopLayerModal(b) ? 1 : 0;
              if (ta != tb) return ta.compareTo(tb);
              final z = _z(a).compareTo(_z(b));
              return z != 0 ? z : _orderOf(a).compareTo(_orderOf(b));
            });
          final liftFixed = identical(n, page.root) && _liftedRootFixed != null && fixed.isNotEmpty;
          // A box that hosts a fixed one ([_fixedHost]) has it under its flow.
          bool under(Node a) => !identical(n, page.root) || _paintsUnderRoot(a);
          // Under the document, but over the root's own background.
          bool lifts(Node a) => liftFixed && !(under(a) && _paintsBox(n));
          for (final a in fixed.where(lifts)) {
            _liftedRootFixed!.add((under: under(a), box: _positionedFixed(a, n)));
          }
          X fixedLayer(Iterable<Node> boxes) => Call(
            'Positioned',
            named: {
              'left': const Lit('0'),
              'top': const Lit('0'),
              if (identical(n, page.root))
                'right': const Lit('0')
              else
                'width': const Lit('MediaQuery.sizeOf(context).width', k: false),
              'height': const Lit('MediaQuery.sizeOf(context).height', k: false),
              'child': Call(
                'FixedLayer',
                named: {
                  'child': Call(
                    'Stack',
                    named: {
                      'clipBehavior': const Lit('Clip.none'),
                      'children': ListX([for (final a in boxes) _positionedFixed(a, page.root)]),
                    },
                  ),
                },
              ),
            },
            ctorConst: false,
          );
          final layered = fixed.where((a) => !lifts(a)).toList();
          final underFixed = layered.where(under).toList();
          final overFixed = layered.where((a) => !under(a)).toList();
          final nonFixed = sorted.where((a) => !isFixed(a)).toList();
          if (layered.isNotEmpty) _usesCssBox = true;
          if (nonFixed.isNotEmpty || layered.isNotEmpty) {
            body = Call(
              'Stack',
              named: {
                'clipBehavior': const Lit('Clip.none'),
                'fit': const Lit('StackFit.passthrough'),
                'children': ListX([
                  if (underFixed.isNotEmpty) fixedLayer(underFixed),
                  for (final a in nonFixed.where((a) => _z(a) < 0 || _underFlow(n, a))) _positioned(a, n),
                  body ?? Call('SizedBox.shrink'),
                  for (final a in nonFixed.where((a) => _z(a) >= 0 && !_underFlow(n, a))) _positioned(a, n),
                  if (overFixed.isNotEmpty) fixedLayer(overFixed),
                ]),
              },
            );
            if (flow == null && !sized) {
              body = Call(
                'SizedBox',
                named: {
                  'width': emptyFlow ? const Lit('double.infinity') : nx(pad.l + pad.r),
                  'height': nx(pad.t + pad.b),
                  'child': body,
                },
              );
              if (emptyFlow) body = Call('LimitedBox', named: {'maxWidth': nx(pad.l + pad.r), 'child': body});
            }
          }
        }
        if (clip) body = _clip(n, bor, _scroller(n, body ?? Call('SizedBox')));
        if (!bor.isZero) body = _pad(bor, body);
      }
    } finally {
      _textBase = prevTextBase;
      _textBaseKey = prevTextBaseKey;
    }
    if (cascadeMerge != null && body != null) {
      body = Call('DefaultTextStyle.merge', named: {'style': cascadeMerge, 'child': body}, ctorConst: false);
    }

    // Paint; a placeholder paints nothing, nor does a hidden box round
    // something visible.
    final placeholder = replaced && content == null && tagHooks.contains(tag);
    final paintsNothing = placeholder || _isHidden(n) && !_hiddenSubtree(n);
    final backdrop = paintsNothing ? null : _filterParts(n['backdrop-filter']);
    final decos = paintsNothing ? const <X>[] : _decorations(n, bor, shadows: backdrop == null);
    if (body != null && (decos.isNotEmpty || backdrop != null)) {
      // Where the element's paint ends and its content begins: a widget of
      // its own if the paint layers leave the content too deep.
      final inner = Ref(
        body,
        hint: '${_hint(n)}Body',
        forced: false,
        id: n.id ?? '',
        extractable: false,
        paintBoundary: true,
      );
      _refs.add(inner);
      _refNode[inner] = n;
      body = inner;
    }
    if (!options.referenceOnly &&
        decos.isNotEmpty &&
        _effectivePointerEvents(n) == 'none' &&
        !_pointerEventsNoneSubtree(n)) {
      // Self is `pointer-events: none` while a descendant opts back in with
      // `pointer-events: auto`: keep this box's own painted background out of
      // hit-testing (even after `DecoratedBox` -> `ColoredBox` folding) while
      // leaving interactive descendants hit-testable (CSS UI 4 §5.2).
      final bg = _decorated(n, decos, null);
      body = Call(
        'Stack',
        named: {
          'clipBehavior': const Lit('Clip.none'),
          'fit': const Lit('StackFit.passthrough'),
          'children': ListX([
            Call('Positioned.fill', named: {'child': Call('IgnorePointer', named: {'child': bg})}),
            body ?? Call('SizedBox.shrink'),
          ]),
        },
      );
    } else {
      body = _decorated(n, decos, body);
    }
    final mask = _maskGradient(n);
    // An element filter and outer shadows are applied around the backdrop.
    final maskInBackdrop =
        mask != null && backdrop != null && (n['filter'] ?? 'none') == 'none' && (n['box-shadow'] ?? 'none') == 'none';
    if (backdrop != null) {
      // What is behind the box, filtered inside its border box (filter
      // effects 2, backdrop-filter), under its own paint; the shadows are
      // outside the clip.
      final (radius, _) = _radius(n);
      if (maskInBackdrop) body = _masked(mask, body ?? Call('SizedBox'), inBackdrop: true);
      // Filter Effects 2 §2.1 clips the filtered backdrop to the border
      // box before painting the element. Its descendants can overflow.
      final separateContent = body != null && mask == null && n.elementKids.isNotEmpty && !_clips(n);
      final filtered = _paintBackdrop(n, backdrop, separateContent ? null : body);
      final clipped = radius == null
          ? Call('ClipRect', named: {'child': filtered})
          : Call('ClipRRect', named: {'borderRadius': radius, 'child': filtered});
      body = separateContent
          ? Call(
              'Stack',
              named: {
                'clipBehavior': const Lit('Clip.none'),
                'fit': const Lit('StackFit.passthrough'),
                'children': ListX([
                  Call('Positioned.fill', named: {'child': clipped}),
                  body,
                ]),
              },
            )
          : clipped;
      body = _shadowsRound(n, radius, body);
    }

    if (_holdsSticky(n) && !_scrolls(n)) {
      // The containing block of the sticky children: the content box.
      final inset = pad + bor;
      _usesCssBox = true;
      body = Call(
        'StickyBlock',
        named: {'inset': inset.isZero ? null : _insets(inset), 'child': body ?? Call('SizedBox')},
      );
    }

    // A layout containment box has no baseline for its parent to align
    // with, even when its content supplies one (CSS Containment 2 §3.2).
    final containment = n['contain'];
    if (body != null &&
        containment != null &&
        containment.split(' ').any((v) => v == 'layout' || v == 'strict' || v == 'content')) {
      body = Call('IgnoreBaseline', named: {'child': body});
    }
    X drawn = _sized(n, ctx, body, sizes, replaced: replaced, inset: pad + bor);

    drawn = _keywordWidth(n, ctx, drawn, sizes);
    if (!paintsNothing || placeholder) drawn = _outline(n, drawn);
    if (notch != null) drawn = _notched(n, notch, drawn);

    final blend =
        _mixMode(n['mix-blend-mode']) ?? (n['isolation'] == 'isolate' && _containsBlend(n) ? 'srcOver' : null);
    // The root's is over the canvas too ([paintCanvas]).
    if (!identical(n, page.root) || n.tag != 'html') {
      drawn = _applyElementFilter(n, n['filter'], drawn, inBlend: blend != null);
    }

    final clipPath = n['clip-path'];
    if (_polygonClip(clipPath) case final clipper?) {
      drawn = Call('ClipPath', named: {'clipper': clipper, 'child': drawn});
    } else if (_insetClip(clipPath, drawn) case final clipped?) {
      drawn = clipped;
    } else if (clipPath != null &&
        !n.uaProperties.contains('clip-path') &&
        !const {'none', 'initial', 'unset', 'inherit', ''}.contains(clipPath)) {
      n.unsupportedCss.add(('clip-path', clipPath));
    }
    if (mask != null && !maskInBackdrop) drawn = _masked(mask, drawn, inBackdrop: blend != null);

    final opacity = _opacity(n['opacity']);
    if (blend != null) {
      _usesCssBox = true;
      drawn = Call('Blend', named: {'mode': Lit('BlendMode.$blend'), 'opacity': nx(opacity ?? 1), 'child': drawn});
    } else if (opacity != null && opacity < 1 || _changes(n, 'opacity')) {
      drawn = Call('Opacity', named: {'opacity': nx(opacity ?? 1), 'child': drawn});
    }

    X out = drawn;
    if (outsideMarker != null && !replaced && !paintsNothing) {
      out = _wrapOutsideMarker(n, outsideMarker, out, topOffset: bor.t + pad.t + markerTopOffset);
    }
    out = _applyVisibility(n, out);
    if (options.keys && n.id != null) {
      if (out case final Call c when c is! Sel && !c.named.containsKey('key')) {
        out = c.withFirst('key', Call('Key', pos: [Lit(str(n.id!))]));
      } else {
        out = Call(
          'KeyedSubtree',
          named: {
            'key': Call('Key', pos: [Lit(str(n.id!))]),
            'child': out,
          },
        );
      }
    }

    out = _transform(n, out);

    // `position: relative` moves what is painted, not the room (CSS 2.1 9.4.3).
    if (n['position'] == 'relative') {
      final dx = _offsetX(n, 'left', 'right'), dy = _offsetX(n, 'top', 'bottom');
      if (dx != null || dy != null) {
        out = Call(
          'Transform.translate',
          named: {
            'offset': Call('Offset', pos: [dx ?? nx(0), dy ?? nx(0)]),
            'child': out,
          },
          ctorConst: false,
        );
      }
    }
    if (options.names && n.name != null && n.name!.trim().isNotEmpty) {
      out = Named(n.name!, out);
    }
    var wrapped = _ownerOf(n, _tapOf(n, out));
    if (options.webLinks && !options.referenceOnly && n.tag == 'form' && _formHasSubmit(n)) {
      wrapped = Call('HtmlFormScope', named: {'child': wrapped}, ctorConst: false);
    }
    if (options.webLinks &&
        !options.referenceOnly &&
        n.tag == 'input' &&
        const {'checkbox', 'radio'}.contains(_controlKind(n))) {
      if (_formFieldMeta(n) case final meta?) {
        final c = n.control;
        final initChecked = c?['checked'] == true || n.attrs.containsKey('checked');
        final X activeExpr;
        if (options.states && !options.keys && n.id != null) {
          final flipKey = initChecked ? '${n.id}:not(:checked)' : '${n.id}:checked';
          final holder = _so(n.id!);
          _stateHolders.add(holder);
          _usesStates = true;
          activeExpr = Call(
            'context.stateOf',
            pos: [
              Lit.string(holder),
              Lit('$initChecked'),
              MapX([_sk(flipKey)], [Lit('${!initChecked}')]),
            ],
            ctorConst: false,
          );
        } else {
          activeExpr = Lit('$initChecked');
        }
        wrapped = Call(
          'HtmlFormField',
          named: {
            'name': Lit.string(meta.name),
            'value': Lit.string(n.attrs['value'] ?? 'on'),
            if (meta.order != 0) 'order': Lit('${meta.order}'),
            'active': activeExpr,
            'child': wrapped,
          },
          ctorConst: false,
        );
      }
    }
    if ((options.webLinks || _hasTargetPseudo) &&
        n.attrs['id'] != null &&
        n.attrs['id']!.isNotEmpty &&
        _fragmentTargets.contains(n.attrs['id'])) {
      wrapped = Call('HtmlAnchorTarget', named: {'id': Lit(str(n.attrs['id']!)), 'child': wrapped});
    }
    // Native label-bearing controls and _tapOf already set their semantics.
    final ownsLabel =
        const {'button', 'summary', 'meter', 'progress'}.contains(n.tag) ||
        (n.tag == 'a' && n.attrs.containsKey('href')) ||
        (n.tag == 'input' &&
            const {'button', 'submit', 'reset', 'image', 'checkbox', 'radio'}.contains(_controlKind(n)));
    final label = ownsLabel ? null : n.accessibleName;
    if (n.attrs['aria-hidden'] == 'true') {
      wrapped = Call('ExcludeSemantics', named: {'child': wrapped});
    } else if (n.accessibleDescription != null || (label?.isNotEmpty ?? false)) {
      wrapped = Call(
        'Semantics',
        named: {
          if (label?.isNotEmpty ?? false) 'label': Lit.string(label!),
          if (n.accessibleDescription != null) 'hint': Lit.string(n.accessibleDescription!),
          'child': wrapped,
        },
        ctorConst: false,
      );
    }
    if (!options.referenceOnly) {
      wrapped = _pointerGated(n, wrapped, none: _pointerEventsNoneSubtree(n), host: _boxRound(n));
    }
    var result = _candidate(n, wrapped);
    // `position: sticky` (css-position-3 3.4): laid out in the flow, drawn
    // shifted to stay inside the scrollport less its insets, and never out
    // of its containing block (the parent, a StickyBlock). Keep `Sticky` as
    // the outermost render box of the sticky element so parent layout boxes
    // (e.g. `SizedBox(width: 248)`) never clip its shifted hit-test region.
    if (_sticks(n)) {
      X? inset(String side) {
        final l = parseLen(n[side]);
        if (l == null || l.keyword != null) return null;
        if (l.share != null) return (l.px != 0 || l.viewport) ? _lenX(l) : null;
        return _lenX(l);
      }

      X? share(String side) {
        final l = parseLen(n[side]);
        return l == null || l.keyword != null || l.share == null ? null : nx(l.share!);
      }

      final m = Edges(
        _pxOf(n, 'margin-left'),
        _pxOf(n, 'margin-top'),
        _pxOf(n, 'margin-right'),
        _pxOf(n, 'margin-bottom'),
      );
      final sides = {
        'top': inset('top'),
        'right': inset('right'),
        'bottom': inset('bottom'),
        'left': inset('left'),
        'topShare': share('top'),
        'rightShare': share('right'),
        'bottomShare': share('bottom'),
        'leftShare': share('left'),
      };
      if (sides.values.any((v) => v != null)) {
        _usesCssBox = true;
        result = Call(
          'Sticky',
          named: {
            ...sides,
            'margin': m.isZero ? null : _insets(m, prop: 'margin'),
            'child': result,
          },
        );
      }
    }
    return result;
  }

  /// Wraps [x] with [wrap] while keeping any outermost `Sticky` outside
  /// layout-constraining boxes (`SizedBox`, `Padding`, `Align`, `IntrinsicWidth`)
  /// so `RenderSticky.hitTest` is never clipped once scrolled past its layout height.
  static X _wrapInsideSticky(X x, X Function(X inner) wrap) {
    if (x is Call && x.name == 'Sticky' && x.named['child'] != null) {
      return Call('Sticky', pos: x.pos, named: {...x.named, 'child': wrap(x.named['child']!)}, ctorConst: x.ctorConst)
        ..why = x.why;
    }
    return wrap(x);
  }

  Node? _enclosingForm(Node n) {
    final formId = n.attrs['form']?.trim();
    if (formId != null && formId.isNotEmpty) {
      for (final e in _elements) {
        if (e.tag == 'form' && e.attrs['id'] == formId) return e;
      }
    }
    for (var p = n.parent; p != null; p = p.parent) {
      if (p.tag == 'form') return p;
    }
    return null;
  }

  bool _formHasSubmit(Node form) {
    bool scan(Node cur) {
      final isSub =
          (cur.tag == 'input' && const {'submit', 'image'}.contains((cur.attrs['type'] ?? '').toLowerCase())) ||
          (cur.tag == 'button' && (cur.attrs['type'] == null || cur.attrs['type']!.toLowerCase() == 'submit'));
      if (isSub && !_isDisabled(cur) && identical(_enclosingForm(cur), form)) return true;
      for (final k in cur.elementKids) {
        if (scan(k)) return true;
      }
      return false;
    }

    if (scan(form)) return true;
    final id = form.attrs['id'];
    if (id != null && id.isNotEmpty) {
      for (final e in _elements) {
        if (e.attrs['form'] == id &&
            !_isDisabled(e) &&
            ((e.tag == 'input' && const {'submit', 'image'}.contains((e.attrs['type'] ?? '').toLowerCase())) ||
                (e.tag == 'button' && (e.attrs['type'] == null || e.attrs['type']!.toLowerCase() == 'submit')))) {
          return true;
        }
      }
    }
    return false;
  }

  ({String name, int order})? _formFieldMeta(Node n) {
    if (!options.webLinks || options.referenceOnly || _isDisabled(n)) return null;
    final name = n.attrs['name']?.trim();
    if (name == null || name.isEmpty) return null;
    final form = _enclosingForm(n);
    if (form == null || !_formHasSubmit(form)) return null;
    final map = _formFieldOrders.putIfAbsent(form, () {
      final out = <Node, int>{};
      var idx = 0;
      void walk(Node cur) {
        if (cur.tag == 'input' || cur.tag == 'textarea' || cur.tag == 'select') {
          out[cur] = idx++;
        }
        for (final k in cur.elementKids) {
          walk(k);
        }
      }

      walk(form);
      return out;
    });
    return (name: name, order: map[n] ?? 0);
  }

  bool _hasExplicitCallback(Node n) => n.callback != null && RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(n.callback!);

  Map<String, String> _staticFormFields(Node form, Node submitter) {
    final fields = <String, String>{};
    void walk(Node cur) {
      if (cur.attrs.containsKey('disabled')) return;
      final name = cur.attrs['name'];
      if (name != null && name.isNotEmpty) {
        if (cur.tag == 'input') {
          final type = (cur.attrs['type'] ?? 'text').toLowerCase();
          if (type == 'checkbox' || type == 'radio') {
            if (cur.attrs.containsKey('checked')) fields[name] = cur.attrs['value'] ?? 'on';
          } else if (type != 'submit' && type != 'button' && type != 'reset' && type != 'image') {
            fields[name] = cur.attrs['value'] ?? '';
          }
        } else if (cur.tag == 'textarea') {
          fields[name] = Emitter._textOf(cur);
        } else if (cur.tag == 'select') {
          String? chosen;
          for (final opt in cur.elementKids) {
            if (opt.tag == 'option' && opt.attrs.containsKey('selected')) {
              chosen = opt.attrs['value'] ?? Emitter._textOf(opt);
              break;
            }
          }
          chosen ??= cur.elementKids
              .where((o) => o.tag == 'option')
              .map((o) => o.attrs['value'] ?? Emitter._textOf(o))
              .firstOrNull;
          if (chosen != null) fields[name] = chosen;
        }
      }
      for (final k in cur.elementKids) {
        walk(k);
      }
    }

    walk(form);
    final subName = submitter.attrs['name'];
    if (subName != null && subName.isNotEmpty) {
      fields[subName] = submitter.attrs['value'] ?? '';
    }
    return fields;
  }

  bool _isDisabled(Node n) => n.attrs.containsKey('disabled') || n.control?['disabled'] == true;

  bool _variesProp(Node n, String prop) {
    final orig = (n.id == null ? null : _origin[n.id]) ?? n;
    bool hasIn(Node x) =>
        x.states.values.any((d) => d.style.containsKey(prop) || (d.text?.containsKey(prop) ?? false)) ||
        x.ranges.any(
          (r) =>
              r.style.containsKey(prop) ||
              (r.text?.containsKey(prop) ?? false) ||
              r.states.values.any((d) => d.style.containsKey(prop) || (d.text?.containsKey(prop) ?? false)),
        );
    if (hasIn(n)) return true;
    for (Node? cur = orig; cur != null; cur = cur.parent) {
      if (hasIn(cur)) return true;
    }
    return false;
  }

  /// [out] with what activating [n] does: typed [HtmlLink] for `<a href>` and
  /// form submit controls (Decision 9), or [GestureDetector] for other controls.
  static final _pagePeIndex = Expando<_PagePeIndex>('page pointer-events index');
  static final _emitterPeMemo = Expando<_EmitterPeMemo>('emitter pointer-events memo');

  _PagePeIndex _peIndex() {
    var idx = _pagePeIndex[_origin];
    if (idx != null) return idx;
    var anyPe = false;
    var anyNone = false;
    var anyChanging = false;
    bool scan(Node cur) {
      final raw = cur['pointer-events'];
      if (raw != null && raw.isNotEmpty) {
        anyPe = true;
        if (raw == 'none') anyNone = true;
      }
      if (_changes(cur, 'pointer-events') ||
          cur.ranges.any((r) => r.style.containsKey('pointer-events'))) {
        anyPe = true;
        anyChanging = true;
        if (cur.states.values.any((d) => d.style['pointer-events'] == 'none') ||
            cur.ranges.any((r) => r.style['pointer-events'] == 'none')) {
          anyNone = true;
        }
      }
      for (final k in cur.elementKids) {
        scan(k);
      }
      return anyPe;
    }

    scan(page.root);
    idx = _PagePeIndex(anyPe: anyPe, anyNone: anyNone, anyChanging: anyChanging);
    _pagePeIndex[_origin] = idx;
    return idx;
  }

  _EmitterPeMemo _peMemo() => _emitterPeMemo[this] ??= _EmitterPeMemo();

  /// Resolves the effective inherited CSS `pointer-events` value for [n]
  /// (CSS UI 4 §5.2: inherited property, defaults to `'auto'`).
  String _effectivePointerEvents(Node n) {
    if (!_peIndex().anyPe) return 'auto';
    final memo = _peMemo().effective;
    final hit = memo[n];
    if (hit != null) return hit;
    final raw = n['pointer-events'];
    final eff = (raw != null && raw.isNotEmpty && raw != 'inherit')
        ? raw
        : (n.parent != null ? _effectivePointerEvents(n.parent!) : 'auto');
    memo[n] = eff;
    return eff;
  }

  /// Whether [n] renders inside its DOM parent's Flutter widget subtree rather
  /// than being reparented into a higher containing block, `FixedLayer`, or
  /// lifted flex layer.
  bool _staysInParentWidgetTree(Node n) {
    final pos = n['position'];
    if (pos == 'fixed') return false;
    if (pos == 'absolute') {
      final p = n.parent;
      if (p == null) return false;
      final atParent = _absAt[p];
      if (atParent == null || !atParent.contains(n)) return false;
    }
    if (_Flex._lifts[n] ?? false) return false;
    return true;
  }

  /// Whether [n] and every descendant rendered inside [n]'s widget subtree
  /// have effective `pointer-events: none` in the current variant.
  bool _pointerEventsNoneSubtree(Node n) {
    if (!_peIndex().anyNone) return false;
    final memo = _peMemo().noneSubtree;
    final hit = memo[n];
    if (hit != null) return hit;
    if (_effectivePointerEvents(n) != 'none') {
      memo[n] = false;
      return false;
    }
    var allNone = true;
    for (final k in n.elementKids) {
      if (!_staysInParentWidgetTree(k)) continue;
      if (!_pointerEventsNoneSubtree(k)) {
        allNone = false;
        break;
      }
    }
    memo[n] = allNone;
    return allNone;
  }

  /// Whether [n] or any descendant in [n]'s widget subtree changes
  /// `pointer-events` across states, keyframes, or width bands.
  bool _subtreeChangesPointerEvents(Node n) {
    if (!_peIndex().anyChanging) return false;
    final memo = _peMemo().subtreeChanges;
    final hit = memo[n];
    if (hit != null) return hit;
    var changes = _ownPointerEventsChange(n);
    if (!changes) {
      for (final k in n.elementKids) {
        if (!_staysInParentWidgetTree(k)) continue;
        if (_subtreeChangesPointerEvents(k)) {
          changes = true;
          break;
        }
      }
    }
    memo[n] = changes;
    return changes;
  }

  /// [out], what [n] draws, out of the pointer's reach where [none] says so
  /// (`pointer-events`, CSS UI 4 §5.2), and with a gate to close where a state
  /// or a band does. [host], the box [n] is drawn in, spares it a gate of its
  /// own where it closes one round all it holds. Only a box that is emitted
  /// has one to close: a table row or a `display: contents` element is not
  /// one, and what it says of the pointer is said by each box in it.
  X _pointerGated(Node n, X out, {required bool none, required Node? host}) {
    if (host != null && _pointerEventsNoneSubtree(host) && !_subtreeChangesPointerEvents(host)) return out;
    if (none) return Call('IgnorePointer', named: {'child': out});
    var changes = _subtreeChangesPointerEvents(n);
    for (var p = n.parent; !changes && p != null && !identical(p, host); p = p.parent) {
      changes = _ownPointerEventsChange(p);
    }
    if (!changes || !_pointerEventsNoneInAnyState(n)) return out;
    return Call('IgnorePointer', named: {'ignoring': const Lit('false'), 'child': out});
  }

  /// Whether a state, a keyframe or a width band sets [n]'s own
  /// `pointer-events`.
  bool _ownPointerEventsChange(Node n) =>
      _changes(n, 'pointer-events') || n.ranges.any((r) => r.style.containsKey('pointer-events'));

  /// Whether [n] itself has `pointer-events: none` in its base style, any
  /// state/range, or inherited from an ancestor (used to emit reactive
  /// `IgnorePointer(ignoring: false, ...)` on variants where a child opts in).
  bool _pointerEventsNoneInAnyState(Node n) {
    if (!_peIndex().anyNone) return false;
    final memo = _peMemo().noneAnyState;
    final hit = memo[n];
    if (hit != null) return hit;
    final selfNone =
        n['pointer-events'] == 'none' ||
        n.states.values.any((d) => d.style['pointer-events'] == 'none') ||
        n.ranges.any((r) => r.style['pointer-events'] == 'none');
    final res = selfNone || (n.parent != null && _pointerEventsNoneInAnyState(n.parent!));
    memo[n] = res;
    return res;
  }

  X _tapOf(Node n, X out) {
    final ariaLabel = n.label?.trim();
    final labelArg = ariaLabel != null && ariaLabel.isNotEmpty ? Lit.string(ariaLabel) : null;

    if (_isDisabled(n)) {
      final isBtn =
          n.tag == 'button' ||
          n.tag == 'summary' ||
          (n.tag == 'input' && const {'button', 'submit', 'reset', 'image'}.contains(n.attrs['type']));
      if (isBtn) {
        return Call(
          'Semantics',
          named: {
            'button': const Lit('true'),
            'enabled': const Lit('false'),
            if (labelArg != null) 'label': labelArg,
            'child': labelArg != null ? Call('ExcludeSemantics', named: {'child': out}) : out,
          },
          ctorConst: false,
        );
      }
      return out;
    }
    final s = n.id == null ? null : _owned[n.id];
    if (s != null && s.any((t) => t == 'checked' || t == 'not(:checked)')) return out;

    if (n.tag == 'a' && n.attrs.containsKey('href')) {
      final href = (n.attrs['href'] ?? '').trim();
      final toggles = n.id != null && options.states ? _toggles[n.id] : null;
      X? toggleCall;
      if (toggles != null && toggles.isNotEmpty) {
        _usesStates = true;
        final t = toggles.first;
        toggleCall = Call(
          'CssStates.activate',
          pos: [const Lit('context'), Lit(str(_sk(t.key)))],
          named: {
            if (t.group != null) 'group': Lit(str(t.group!)),
            if (t.action != 'toggle') 'action': Lit(str(t.action)),
          },
          ctorConst: false,
        );
      }
      final keepWebLink = options.webLinks || (_hasTargetPseudo && href.startsWith('#') && href.length > 1);
      if (!keepWebLink) {
        final hasRoute = href.isNotEmpty && href != '#' && !href.toLowerCase().startsWith('javascript:');
        final X tapAction;
        if (hasRoute && toggleCall != null) {
          tapAction = Lit('() { ${toggleCall.render(false)}; RouteScope.go(context, ${str(href)}); }', k: false);
        } else if (hasRoute) {
          tapAction = Fn('', Call('RouteScope.go', pos: [const Lit('context'), Lit.string(href)], ctorConst: false));
        } else if (toggleCall != null) {
          tapAction = Fn('', toggleCall);
        } else {
          tapAction = Tap(n.id ?? '', _tapName(n), explicit: _hasExplicitCallback(n));
        }
        final selfPointerNone = !options.referenceOnly && _effectivePointerEvents(n) == 'none';
        final visualChild = labelArg != null ? Call('ExcludeSemantics', named: {'child': out}) : out;
        final gesture = Call(
          'GestureDetector',
          named: {
            'behavior': selfPointerNone
                ? const Lit('HitTestBehavior.deferToChild')
                : const Lit('HitTestBehavior.translucent'),
            'onTap': tapAction,
            'child': visualChild,
          },
          ctorConst: false,
        );
        X interactive = selfPointerNone
            ? gesture
            : Call(
                'MouseRegion',
                named: {
                  'cursor': const Lit('SystemMouseCursors.click'),
                  'opaque': const Lit('false'),
                  'child': gesture,
                },
                ctorConst: false,
              );
        if (labelArg != null) {
          interactive = Call(
            'Semantics',
            named: {'link': const Lit('true'), 'label': labelArg, 'child': interactive},
            ctorConst: false,
          );
        }
        return interactive;
      }
      final target = n.attrs['target']?.trim();
      final referrerPolicy = n.attrs['referrerpolicy']?.trim();
      final hasDownload = n.attrs.containsKey('download');
      final rel = n.attrs['rel']?.trim();
      final req = Call(
        'HtmlRequest.link',
        named: {
          'uri': Lit(str(n.attrs['href'] ?? '')),
          if (target != null && target.isNotEmpty) 'target': Lit(str(target)),
          if (referrerPolicy != null && referrerPolicy.isNotEmpty) 'referrerPolicy': Lit(str(referrerPolicy)),
          if (hasDownload) 'download': Lit(str(n.attrs['download'] ?? '')),
          if (rel != null && rel.isNotEmpty) 'rel': Lit(str(rel)),
        },
      );
      final onTap = toggleCall == null ? null : Fn('', toggleCall);
      // When `pointer-events: none` applies to the link itself while a
      // descendant opts back in with `pointer-events: auto`, use
      // `HitTestBehavior.deferToChild` so only bubbled clicks from `auto`
      // descendants activate the link and clicks on the link's own background
      // pass through (CSS UI 4 §5.2).
      if (!options.referenceOnly && _effectivePointerEvents(n) == 'none' && !_pointerEventsNoneSubtree(n)) {
        final dispatchCall = Call(
          'HtmlRequestScope.dispatch',
          pos: [const Lit('context'), req],
          ctorConst: false,
        );
        final nonTargetToggle =
            toggleCall != null && !(toggles != null && toggles.isNotEmpty && toggles.first.key.endsWith(':target'))
            ? toggleCall
            : null;
        final tapCb = nonTargetToggle == null
            ? Fn('', dispatchCall)
            : Lit('() { ${nonTargetToggle.render(false)}; ${dispatchCall.render(false)}; }', k: false);
        final gesture = Call(
          'GestureDetector',
          named: {
            'behavior': const Lit('HitTestBehavior.deferToChild'),
            'onTap': tapCb,
            'child': labelArg != null ? Call('ExcludeSemantics', named: {'child': out}) : out,
          },
          ctorConst: false,
        );
        return Call(
          'Semantics',
          named: {
            'link': const Lit('true'),
            if (labelArg != null) 'label': labelArg,
            'child': gesture,
          },
          ctorConst: false,
        );
      }
      return Call(
        'HtmlLink',
        named: {
          'request': req,
          if (labelArg != null) 'label': labelArg,
          if (onTap != null) 'onTap': onTap,
          'child': out,
        },
        ctorConst: onTap == null,
      );
    }

    // Non-link elements with real HTML5/ARIA toggle behavior are wrapped by
    // StateToggle in `_ownerOf`; do not place a dead GestureDetector inside.
    if (n.id != null && options.states && (_toggles[n.id]?.isNotEmpty ?? false)) {
      if (labelArg != null && (n.tag == 'button' || n.tag == 'summary')) {
        return Call('ExcludeSemantics', named: {'child': out});
      }
      return out;
    }

    final isFormSubmit =
        (n.tag == 'input' && const {'submit', 'image'}.contains((n.attrs['type'] ?? '').toLowerCase())) ||
        (n.tag == 'button' && (n.attrs['type'] == null || n.attrs['type']!.toLowerCase() == 'submit'));
    if (isFormSubmit) {
      final form = _enclosingForm(n);
      if (form != null) {
        final action = (n.attrs['formaction'] ?? form.attrs['action'] ?? '').trim();
        if (!options.webLinks) {
          final visualChild = labelArg != null ? Call('ExcludeSemantics', named: {'child': out}) : out;
          X interactive;
          if (action.isNotEmpty && action != '#') {
            interactive = Call(
              'MouseRegion',
              named: {
                'cursor': const Lit('SystemMouseCursors.click'),
                'opaque': const Lit('false'),
                'child': Call(
                  'GestureDetector',
                  named: {
                    'behavior': const Lit('HitTestBehavior.translucent'),
                    'onTap': Fn(
                      '',
                      Call('RouteScope.go', pos: [const Lit('context'), Lit.string(action)], ctorConst: false),
                    ),
                    'child': visualChild,
                  },
                  ctorConst: false,
                ),
              },
              ctorConst: false,
            );
          } else {
            interactive = Call(
              'GestureDetector',
              named: {
                'onTap': Tap(n.id ?? '', _tapName(n), explicit: _hasExplicitCallback(n)),
                'child': visualChild,
              },
              ctorConst: false,
            );
          }
          if (labelArg != null) {
            interactive = Call(
              'Semantics',
              named: {'button': const Lit('true'), 'label': labelArg, 'child': interactive},
              ctorConst: false,
            );
          }
          return interactive;
        }
        final method = (n.attrs['formmethod'] ?? form.attrs['method'] ?? 'GET').trim().toUpperCase();
        final target = (n.attrs['formtarget'] ?? form.attrs['target'])?.trim();
        final referrerPolicy = form.attrs['referrerpolicy']?.trim();
        final enctype = (n.attrs['formenctype'] ?? form.attrs['enctype'])?.trim();
        final fields = _staticFormFields(form, n);
        final req = Call(
          'HtmlRequest.form',
          named: {
            'uri': Lit(str(n.attrs['formaction'] ?? form.attrs['action'] ?? '')),
            if (method.isNotEmpty && method != 'GET') 'method': Lit(str(method)),
            if (target != null && target.isNotEmpty) 'target': Lit(str(target)),
            if (referrerPolicy != null && referrerPolicy.isNotEmpty) 'referrerPolicy': Lit(str(referrerPolicy)),
            if (enctype != null && enctype.isNotEmpty) 'enctype': Lit(str(enctype)),
            if (fields.isNotEmpty) 'fields': MapX(fields.keys.toList(), [for (final v in fields.values) Lit(str(v))]),
          },
        );
        return Call('HtmlLink', named: {'request': req, if (labelArg != null) 'label': labelArg, 'child': out});
      }
    }

    if (n.tag == 'select' && !options.referenceOnly && !_isDisabled(n)) {
      if (_selectOptions(n) case (final opts, final initIdx)) {
        final meta = _formFieldMeta(n);
        return Call(
          'HtmlSelect',
          named: {
            'options': TypedListX('HtmlSelectOption', [
              for (final o in opts)
                Call(
                  'HtmlSelectOption',
                  named: {
                    'label': Lit.string(o.label),
                    if (o.value != o.label) 'value': Lit.string(o.value),
                    if (o.disabled) 'disabled': const Lit('true'),
                  },
                ),
            ]),
            if (initIdx != 0 || opts.first.disabled) 'initialIndex': Lit('$initIdx'),
            if (meta != null) 'fieldName': Lit.string(meta.name),
            if (meta != null && meta.order != 0) 'fieldOrder': Lit('${meta.order}'),
            if (labelArg != null) 'label': labelArg,
            'child': out,
          },
          ctorConst: false,
        );
      }
    }

    final taps =
        (n.callback != null && n.callback!.isNotEmpty) ||
        switch (n.tag) {
          'button' || 'summary' => true,
          'input' => const {'button', 'submit', 'reset', 'image'}.contains(n.attrs['type']),
          _ => const {'button', 'link', 'tab', 'menuitem', 'option', 'switch'}.contains(n.attrs['role']),
        };
    if (!taps) return out;
    final isBtnRole =
        n.tag == 'button' ||
        n.tag == 'summary' ||
        n.tag == 'input' ||
        n.attrs['role'] == 'button' ||
        n.attrs['role'] == 'switch';
    final hasBtnLabel = labelArg != null && isBtnRole;
    final visualChild = hasBtnLabel ? Call('ExcludeSemantics', named: {'child': out}) : out;
    final tap = Tap(n.id ?? '', _tapName(n), explicit: _hasExplicitCallback(n));
    X interactive = Call('GestureDetector', named: {'onTap': tap, 'child': visualChild}, ctorConst: false);
    if (isBtnRole) {
      final ariaChecked = n.attrs['aria-checked'];
      interactive = Call(
        'Semantics',
        named: {
          'button': const Lit('true'),
          if (labelArg != null) 'label': labelArg,
          if (n.attrs['role'] == 'switch' && (ariaChecked == 'true' || ariaChecked == 'false'))
            'toggled': Lit(ariaChecked!),
          'child': interactive,
        },
        ctorConst: false,
      );
    }
    return interactive;
  }

  /// The name of what a tap on [n] does where a widget takes it: an explicit
  /// component callback (`onTap`, `onSelect`), an owner of states as its id is
  /// (`buyId`, `onBuy`), else for what the page calls it, else `onTap`.
  String _tapName(Node n) {
    if (n.callback case final cb? when RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(cb)) {
      return cb.startsWith('on') && cb.length > 2 ? cb : 'on${Emitter._cap(cb)}';
    }
    final owner = n.id == null || options.keys || !_ownerSet.contains(_so(n.id!)) ? null : _so(n.id!);
    final name = owner?.replaceFirst(RegExp(r'\d+$'), '') ?? _stableName(n);
    return 'on${Emitter._cap(name ?? 'tap')}';
  }

  /// The slot a placeholder's box holds (placeholders.dart).
  Call? _slot(Node n) {
    final a = {...n.attrs, ...n.hookAttrs};
    final rawColor = a['color'];
    final fromPage = rawColor != null && (rawColor.contains('var(') || rawColor.trim().toLowerCase() == 'currentcolor');
    final resolved = fromPage ? n.attrs['color'] : rawColor;
    final currentColor = n.tag == 'icon' && resolved?.trim().toLowerCase() == 'currentcolor';
    final color = currentColor
        ? const Lit('DefaultTextStyle.of(context).style.color ?? const Color(0xFF000000)', k: false)
        : _color(resolved);
    switch (n.tag) {
      case 'tab-bar':
        usesTabBar = true;
        final on = int.tryParse(a['on'] ?? '') ?? 0;
        return Call('TabBarSlot', named: {'selected': on == 0 ? null : Lit('$on')});
      case 'status-bar':
        return Call('StatusBarSlot', named: {'color': color});
      case 'home-indicator':
        return Call('HomeIndicatorSlot', named: {'color': color});
      case 'icon':
        _assetsOf(n).icons.add(a['name'] ?? '');
        final rawSize = a['size'];
        final iconSize = px(rawSize) ?? double.tryParse(rawSize ?? '') ?? 24;
        final iconWeight = double.tryParse(a['weight'] ?? '');
        final icon = Call(
          'IconSlot',
          pos: [_assetLiteral(n, a['name'] ?? '')],
          named: {
            'size': nx(iconSize),
            'color': color,
            'weight': iconWeight == null || iconWeight == 2 ? null : nx(iconWeight),
          },
        );
        // Read below any DefaultTextStyle emitted in the same build method.
        return currentColor ? Call('Builder', named: {'builder': Fn('context', icon)}) : icon;
    }
    return null;
  }

  /// The height a box comes to from what it states, without laying it out:
  /// its own height, else its children's (stacked down a column, the
  /// tallest across a row) and its frame. Null where text or a share
  /// decides it. Only for the placeholders of the tag hooks.
  double? _staticHeight(Node n) {
    final h = parseLen(n['height']);
    final frame = (_padding(n) + _border(n)).v;
    if (h != null && h.isPx) return _borderBox(n) ? h.px : h.px + frame;
    if (n.tag == 'svg') return _svgSize(n).$2;
    final kids = _inFlow(n).whereType<Node>().toList();
    if (_inFlow(n).any((k) => k is Run && k.text.trim().isNotEmpty)) {
      final lh = n.text?['line-height'];
      final size = px(n.text?['font-size']) ?? 16;
      return (lh == null || lh == 'normal' ? size * 1.21 : (px(lh) ?? size * 1.2)) + frame;
    }
    if (kids.isEmpty) return frame;
    final heights = [for (final k in kids) _staticHeight(k)];
    if (heights.any((v) => v == null)) return null;
    final column = _isFlexBox(n) && !(n['flex-direction'] ?? 'row').startsWith('row') || !_isFlexBox(n);
    if (column) {
      return heights.fold<double>(0, (a, v) => a + v!) + _gap(n['row-gap']) * (kids.length - 1) + frame;
    }
    return heights.fold<double>(0, (a, v) => a > v! ? a : v) + frame;
  }

  /// [n]'s key where the build asks for them (`--keys`).
  X? _key(Node n) => options.keys && n.id != null ? Call('Key', pos: [Lit(str(n.id!))]) : null;

  X _pad(Edges e, X? child) => Call('Padding', named: {'padding': _insets(e), 'child': child});

  /// [value] as a value the page's elements may share (FORMAT v1.2: what a
  /// class rule gives every element it matches): written once in
  /// tokens.dart, as `d<n>` (a decoration) or `p<n>` (insets), when the
  /// pages use it more than once.
  X _shared(String kind, Call value, {String? use}) => value.k ? Tok(tokens, kind, value, use: use) : value;

  T _asProp<T>(String prop, T Function() f) {
    final was = _colorProp;
    _colorProp = prop;
    try {
      return f();
    } finally {
      _colorProp = was;
    }
  }

  /// The name of a shared value [n] uses for [prop], from the page's own
  /// words, in this order: the custom property the value came from
  /// (FORMAT `vars`), the element's first class with the property, its
  /// `layer-name` with the property. Null where it has none of them: the
  /// value is then named for what it is (`insets3`, `textStyle2`).
  String? _useOf(Node? n, String prop) {
    if (n == null) return null;
    final longhands = switch (prop) {
      'background' => const ['background-color'],
      'color' => const ['color'],
      'border' ||
      'borderWidth' => const ['border-top-color', 'border-right-color', 'border-bottom-color', 'border-left-color'],
      'padding' => const ['padding-top', 'padding-right', 'padding-bottom', 'padding-left'],
      'margin' => const ['margin-top', 'margin-right', 'margin-bottom', 'margin-left'],
      _ => const <String>[],
    };
    final vars = {for (final l in longhands) ?n.vars[l]};
    if (vars.length == 1) {
      if (_Text._identifier(vars.single) case final id?) return id;
    }
    final base = _nameOf(n);
    return base == null ? null : '$base${prop[0].toUpperCase()}${prop.substring(1)}';
  }

  /// [s] as a lowerCamelCase Dart name (`Buy button` is `buyButton`), or
  /// null where it has no word or starts with a digit.
  static String? _words(String? s) {
    if (s == null) return null;
    final ws = s.split(RegExp(r'[^A-Za-z0-9]+')).where((w) => w.isNotEmpty).toList();
    if (ws.isEmpty || !RegExp(r'^[A-Za-z]').hasMatch(ws.first)) return null;
    String word(String w, bool first) {
      final low = w == w.toUpperCase() ? w.toLowerCase() : w;
      return first ? low[0].toLowerCase() + low.substring(1) : low[0].toUpperCase() + low.substring(1);
    }

    return [for (final (i, w) in ws.indexed) word(w, i == 0)].join();
  }

  /// A length known without its box: px, or an expression of the viewport
  /// for vw and vh (css-values-4 6.1.2), read where the widget is built.
  X _lenX(Len l) {
    if (l.dart case final d?) return Lit(d, k: false);
    if (!l.viewport) return nx(l.px);
    final terms = [
      if (l.vw != 0) l.vw == 1 ? 'MediaQuery.sizeOf(context).width' : 'MediaQuery.sizeOf(context).width * ${fmt(l.vw)}',
      if (l.vh != 0)
        l.vh == 1 ? 'MediaQuery.sizeOf(context).height' : 'MediaQuery.sizeOf(context).height * ${fmt(l.vh)}',
      if (l.px != 0) fmt(l.px),
    ];
    return Lit(terms.join(' + ').replaceAll('+ -', '- '), k: false);
  }

  /// Like [_lenX], clamped to `>= 0` for non-negative CSS length domains
  /// (widths, heights, min/max bounds, padding, gap, font-size, grid tracks)
  /// so dynamic viewport expressions never violate Flutter's non-negative
  /// constraint/spacing/fontSize assertions at smaller viewports.
  X _nonNegLenX(Len l) {
    if (!l.viewport) return nx(math.max(0.0, l.px));
    if (l.isNonNeg) return _lenX(l);
    final raw = _lenX(l).render(false);
    return Lit('math.max<double>(0.0, $raw)', k: false);
  }

  /// Returns a `const` per-screen length token (`<Screen>Tokens.<field>`) when
  /// [n]'s [prop] has CSS custom-property provenance matching [px], else `nx(px)`.
  X _lenTok(Node? n, String prop, double px) {
    if (options.sourceShapeOnly && px > 0) {
      final src = (n ?? _useNode)?.vars[prop];
      if (src != null) {
        final entry = screenVars.constLengths[src];
        if (entry != null && (entry.px - px).abs() < 1e-4) {
          return Tok(tokens, 'd', nx(px), cssVar: src, screenVars: screenVars);
        }
      }
    }
    return nx(px);
  }

  X _insets(Edges e, {String prop = 'padding', Node? of}) => _shared(
    'p',
    _edgeInsets(e, prop: prop, of: of ?? _useNode),
    use: _useOf(of ?? _useNode, prop),
  );

  Call _edgeInsets(Edges e, {String? prop, Node? of}) {
    X side(String s, double v) => prop == null ? nx(v) : _lenTok(of, '$prop-$s', v);
    if (e.x case final x?) {
      String? code(String s, double v) => x[s] ?? (v == 0 ? null : fmt(v));
      X expr(String s, double v) => x[s] != null ? Lit(x[s]!, k: false) : side(s, v);
      final cl = code('left', e.l), ct = code('top', e.t), cr = code('right', e.r), cb = code('bottom', e.b);
      if (cl == null && ct == null && cr == null && cb == null) return Call('EdgeInsets.all', pos: [nx(0)]);
      if (cl == cr && ct == cb) {
        if (cl == ct) return Call('EdgeInsets.all', pos: [expr('left', e.l)]);
        return Call(
          'EdgeInsets.symmetric',
          named: {
            'horizontal': cl == null ? null : expr('left', e.l),
            'vertical': ct == null ? null : expr('top', e.t),
          },
        );
      }
      final zeros = [cl, ct, cr, cb].where((v) => v == null).length;
      if (zeros >= 2) {
        return Call(
          'EdgeInsets.only',
          named: {
            'left': cl == null ? null : expr('left', e.l),
            'top': ct == null ? null : expr('top', e.t),
            'right': cr == null ? null : expr('right', e.r),
            'bottom': cb == null ? null : expr('bottom', e.b),
          },
        );
      }
      return Call(
        'EdgeInsets.fromLTRB',
        pos: [expr('left', e.l), expr('top', e.t), expr('right', e.r), expr('bottom', e.b)],
      );
    }
    if (e.l == e.r && e.t == e.b) {
      if (e.l == e.t) {
        final sL = side('left', e.l), sT = side('top', e.t), sR = side('right', e.r), sB = side('bottom', e.b);
        final allSameVar =
            sL is Tok &&
            sT is Tok &&
            sR is Tok &&
            sB is Tok &&
            sL.cssVar == sT.cssVar &&
            sL.cssVar == sR.cssVar &&
            sL.cssVar == sB.cssVar;
        return Call('EdgeInsets.all', pos: [allSameVar ? sL : nx(e.l)]);
      }
      final sL = side('left', e.l), sR = side('right', e.r);
      final sT = side('top', e.t), sB = side('bottom', e.b);
      final hSame = sL is Tok && sR is Tok && sL.cssVar == sR.cssVar;
      final vSame = sT is Tok && sB is Tok && sT.cssVar == sB.cssVar;
      return Call(
        'EdgeInsets.symmetric',
        named: {
          'horizontal': e.l == 0 ? null : (hSame ? sL : nx(e.l)),
          'vertical': e.t == 0 ? null : (vSame ? sT : nx(e.t)),
        },
      );
    }
    final zeros = [e.l, e.t, e.r, e.b].where((v) => v == 0).length;
    if (zeros >= 2) {
      return Call(
        'EdgeInsets.only',
        named: {
          'left': e.l == 0 ? null : side('left', e.l),
          'top': e.t == 0 ? null : side('top', e.t),
          'right': e.r == 0 ? null : side('right', e.r),
          'bottom': e.b == 0 ? null : side('bottom', e.b),
        },
      );
    }
    return Call(
      'EdgeInsets.fromLTRB',
      pos: [side('left', e.l), side('top', e.t), side('right', e.r), side('bottom', e.b)],
    );
  }

  /// An svg's `height` attribute in px: its CSS height where its CSS
  /// states none (svg2 8.2, presentation attributes), so a `width: 100%`
  /// chart of `height="132"` is 132 high whatever its viewBox's ratio.
  Len? _svgHeightAttr(Node n) {
    if (n.tag != 'svg' || n['height'] != null || !(_padding(n) + _border(n)).isZero) return null;
    final open = RegExp(r'<svg\b[^>]*>').firstMatch(n.svg ?? '')?[0] ?? '';
    final m = RegExp(r'''\sheight\s*=\s*["']\s*([0-9.]+)(px)?\s*["']''').firstMatch(open);
    final v = m == null ? null : double.tryParse(m[1]!);
    return v == null ? null : Len(v);
  }

  (double, double) _svgSize(Node n) {
    final (w, h) = _svgAttrSize(n, attrsOnly: false);
    return (w!, h!);
  }

  (double?, double?) _svgAttrSize(Node n, {required bool attrsOnly}) {
    final (w, h, _) = _svgDims(n.svg ?? '');
    if (attrsOnly) return (w, h);
    return (w ?? 300, h ?? 150);
  }

  /// An svg's natural width and height from its width and height
  /// attributes (one of them through the viewBox's ratio), and its natural
  /// ratio: the two attributes', else the viewBox's (svg2 8.2).
  (double?, double?, double?) _svgDims(String markup) {
    final open = RegExp(r'<svg\b[^>]*>').firstMatch(markup)?[0] ?? '';
    double? attr(String a) {
      final m = RegExp('\\s$a\\s*=\\s*["\']([^"\']*)["\']').firstMatch(open);
      return m == null ? null : px(m[1]!.trim().endsWith('px') ? m[1]! : '${m[1]}px');
    }

    final vb = RegExp(
      r'viewBox\s*=\s*["'
      "'"
      r']([^"'
      "'"
      r']*)',
    ).firstMatch(open)?[1];
    final box = vb?.trim().split(RegExp(r'[\s,]+')).map(double.tryParse).toList();
    var w = attr('width'), h = attr('height');
    double? ratio = w != null && h != null && w > 0 && h > 0 ? w / h : null;
    if (box != null && box.length == 4 && box[2] != null && box[3] != null && box[2]! > 0 && box[3]! > 0) {
      if (w == null && h != null) w = h * box[2]! / box[3]!;
      if (h == null && w != null) h = w * box[3]! / box[2]!;
      ratio ??= box[2]! / box[3]!;
    }
    return (w, h, ratio);
  }

  /// `aspect-ratio` (css-sizing-4 5.1): whether `auto` is in it, and the
  /// ratio it states.
  static (bool, double?)? _aspectRatio(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    final s = v.trim();
    final auto = s.contains('auto');
    final m = RegExp(r'([0-9.]+)\s*(?:/\s*([0-9.]+))?').firstMatch(s.replaceAll('auto', ''));
    if (m == null) return (auto, null);
    final a = double.tryParse(m[1]!), b = m[2] == null ? 1.0 : double.tryParse(m[2]!);
    if (a == null || b == null || a <= 0 || b <= 0) return (auto, null);
    return (auto, a / b);
  }
}

const _blockTags = {
  'div', 'p', 'section', 'header', 'footer', 'main', 'nav', 'article', 'aside', 'ul', 'ol', 'form', 'figure', //
  'figcaption', 'blockquote', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'address', 'dl', 'dt', 'dd', 'fieldset',
  'hr', 'pre', 'body', 'html', 'details', 'summary', 'dialog', 'menu', 'li',
};

// Host bindings are data. Only this backend supplies Flutter call syntax.
const _hostKeywords = {
  'assert',
  'await',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'default',
  'do',
  'else',
  'enum',
  'extends',
  'false',
  'final',
  'finally',
  'for',
  'if',
  'in',
  'is',
  'new',
  'null',
  'rethrow',
  'return',
  'super',
  'switch',
  'this',
  'throw',
  'true',
  'try',
  'var',
  'void',
  'while',
  'with',
  'yield',
};

String _binding(String name, {bool identifier = false}) {
  final valid = identifier
      ? RegExp(r'^[a-zA-Z_]\w*$')
      : RegExp(r'^[a-zA-Z_]\w*(?:\.[a-zA-Z_]\w*|\[(?:[a-zA-Z_]\w*|\d+)\])*$');
  if (!valid.hasMatch(name) || RegExp(r'[a-zA-Z_]\w*').allMatches(name).any((m) => _hostKeywords.contains(m[0]))) {
    throw FormatException('Invalid host reference', name);
  }
  return name;
}

String _loopIndex(HostRepeat repeat) {
  final index = _binding(repeat.itemVar, identifier: true);
  if (index == 'context' || index == '_') throw FormatException('Invalid host loop variable', index);
  return index;
}

class _PagePeIndex {
  const _PagePeIndex({required this.anyPe, required this.anyNone, required this.anyChanging});
  final bool anyPe;
  final bool anyNone;
  final bool anyChanging;
}

class _PageVisIndex {
  const _PageVisIndex({required this.anyHidden, required this.mixed});
  final bool anyHidden;

  /// Everything in a box that is hidden somewhere while something in it is set
  /// to be visible.
  final Set<String> mixed;
}

class _EmitterVisMemo {
  final hidden = Map<Node, bool>.identity();
  final hiddenSubtree = Map<Node, bool>.identity();
  final hiddenSomewhere = Map<Node, bool>.identity();
}

class _EmitterPeMemo {
  final effective = Map<Node, String>.identity();
  final noneSubtree = Map<Node, bool>.identity();
  final subtreeChanges = Map<Node, bool>.identity();
  final noneAnyState = Map<Node, bool>.identity();
}
