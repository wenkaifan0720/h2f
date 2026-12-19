part of '../emitter.dart';

/// Block flow: a column of block boxes, the plain Column where it lays
/// out the same, floats among them (CSS 2.1 9.4.1, 9.5), and replaced
/// boxes in it.
extension _Flow on Emitter {
  /// Nearest ancestor that actually generates a box (skipping `display: contents`,
  /// css-display-3 §2.1).
  Node? _boxParent(Node n) {
    var p = n.parent;
    while (p != null && _display(p) == 'contents') {
      p = p.parent;
    }
    return p;
  }

  /// Whether [n] has children whose `display` toggles between `none` and
  /// non-`none` across states or responsive ranges (e.g. tab panels or filter
  /// grids), with at least two children that are visible in some state.
  bool _hasConditionalChildren(Node n) {
    final orig = (n.id == null ? null : _origin[n.id]) ?? n;
    var dynamicKids = 0;
    var everVisible = 0;
    for (final k in orig.kids) {
      if (k is! Node || _isAbs(k) || _isSrHiddenInput(k)) continue;
      final styles = _everyStyle(k);
      final someNone = styles.any((s) => s['display'] == 'none');
      final someShown = styles.any((s) => s['display'] != 'none');
      if (someShown) everVisible++;
      if (someNone && someShown) dynamicKids++;
    }
    return dynamicKids > 0 && everVisible >= 2;
  }

  /// Children that take room: not absolutely positioned, not `display: none`,
  /// with `display: contents` wrappers flattened (css-display-3 §2.1).
  /// A flex or grid container's are in `order`, then in the document's
  /// (css-flexbox-1 5.4, css-grid-1 4.2).
  List<Kid> _inFlow(Node n) {
    final kids = <Kid>[];
    void collect(Node parent) {
      for (final k in parent.kids) {
        if (k is Run) {
          kids.add(k);
        } else if (k is Node && !_isAbs(k) && !_isSrHiddenInput(k)) {
          if (identical(k, _hoistedLegend)) continue;
          final d = _display(k);
          if (d == 'none') continue;
          if (d == 'contents') {
            collect(k);
          } else {
            kids.add(k);
          }
        }
      }
    }

    collect(n);
    int order(Kid k) => k is Node ? (int.tryParse(k['order'] ?? '') ?? 0) : 0;
    if (!const {'flex', 'inline-flex', 'grid', 'inline-grid'}.contains(_display(n)) ||
        kids.every((k) => order(k) == 0)) {
      return kids;
    }
    final at = {for (final (i, k) in kids.indexed) k: i};
    return kids..sort((a, b) {
      final o = order(a).compareTo(order(b));
      return o != 0 ? o : at[a]!.compareTo(at[b]!);
    });
  }

  int _domOrderOf(Kid k) {
    var map = _domOrder;
    if (map == null) {
      map = Map<Kid, int>.identity();
      var next = 0;
      void walk(Node node) {
        map![node] = next++;
        for (final c in node.kids) {
          if (c is Node) {
            walk(c);
          } else {
            map[c] = next++;
          }
        }
      }

      walk(page.root);
      _domOrder = map;
    }
    return map[k] ?? -1;
  }

  /// Like [_inFlow], returning each visible item paired with its `(cssOrder, docIndex)`
  /// where `docIndex` is the variant-invariant DOM pre-order index in [page.root]
  /// so document positions stay invariant when siblings toggle `display: none` or
  /// `display: contents`.
  List<(Kid, int, int)> _inFlowOrdered(Node n) {
    final entries = <(Kid, int, int)>[];
    var fallback = 1000000;
    int docOf(Kid k) {
      final d = _domOrderOf(k);
      return d >= 0 ? d : fallback++;
    }

    void collect(Node parent) {
      for (final k in parent.kids) {
        if (k is Run) {
          entries.add((k, 0, docOf(k)));
        } else if (k is Node && !_isAbs(k) && !_isSrHiddenInput(k)) {
          if (identical(k, _hoistedLegend)) continue;
          final d = _display(k);
          if (d == 'contents') {
            collect(k);
          } else {
            if (d == 'none') continue;
            entries.add((k, int.tryParse(k['order'] ?? '') ?? 0, docOf(k)));
          }
        }
      }
    }

    collect(n);
    if (!const {'flex', 'inline-flex', 'grid', 'inline-grid'}.contains(_display(n)) ||
        entries.every((e) => e.$2 == 0)) {
      return entries;
    }
    return entries..sort((a, b) {
      final o = a.$2.compareTo(b.$2);
      return o != 0 ? o : a.$3.compareTo(b.$3);
    });
  }

  /// Whether any direct/flattened child of [n] has a stateful CSS `order` change.
  bool _hasStatefulFlexOrder(Node n) {
    if (_stateReorderIds.isEmpty) return false;
    bool check(Node parent) {
      for (final k in parent.kids) {
        if (k is! Node || _isAbs(k) || _isSrHiddenInput(k)) continue;
        if (identical(k, _hoistedLegend)) continue;
        if (k.id != null && _stateReorderIds.contains(k.id)) return true;
        if (_display(k) == 'contents' && check(k)) return true;
      }
      return false;
    }

    return check(n);
  }

  /// Returns per-child `(cssOrder, docIndex)` pairs for [n] when any direct/flattened
  /// child has stateful `order` changes and the lowered list length matches [count].
  List<(int, int)>? _flexOrderFor(Node n, int count) {
    if (!_hasStatefulFlexOrder(n)) return null;
    final ord = [
      for (final e in _inFlowOrdered(n))
        if (e.$1 is Node || (e.$1 as Run).text.trim().isNotEmpty) (e.$2, e.$3),
    ];
    return ord.length == count ? ord : null;
  }

  /// An atomic inline: one unbreakable box on a line (CSS 2.1 9.2.2).
  bool _atomic(Node k) {
    final d = _display(k);
    return const {'inline-block', 'inline-flex', 'inline-grid', 'ruby'}.contains(d) ||
        ((k.tag == 'svg' || k.tag == 'img' || k.tag == 'icon') && d == 'inline') ||
        (d == 'inline' &&
            k['position'] == 'relative' &&
            k.kids.any((c) => c is Node && _isAbs(c)) &&
            (_unbreakable(k) || Emitter._textOf(k).trim().split(RegExp(r'\s+')).length <= 1));
  }

  /// Content of a line: text, inline boxes round inline content, atomic
  /// inlines and forced breaks.
  bool _inlineLike(Kid k) {
    if (k is Run) return true;
    final n = k as Node;
    if (tagHooks.contains(n.tag) || _isAbs(n) || _display(n) == 'none') return false;
    if (n.tag == 'br' || n.tag == 'wbr' || _atomic(n)) return true;
    // An absolutely positioned child is out of the flow (CSS 2.1 9.3.1): it
    // leaves the inline box inline, and its containing block places it. A
    // positioned inline box is that containing block itself (CSS 2.1 10.1),
    // which inline layout has no place for: such a box is laid out as before.
    return _display(n) == 'inline' &&
        n.kids.every(
          (k) =>
              (k is Node &&
                  (_display(k) == 'none' || (_isAbs(k) && (k['position'] == 'fixed' || !_isPositioned(n))))) ||
              _inlineLike(k),
        );
  }

  /// Whether [a] is an absolutely positioned box with every inset `auto`
  /// whose parent is a block container: it stands where it would in that
  /// flow (CSS 2.1 10.3.7, 10.6.4) -- under the boxes before it, not at the
  /// top of its parent -- and nothing inline beside it would put it on a line.
  /// Whether [a] is an absolutely positioned box with all four insets `auto`
  /// and no percentage height (suitable for static-position placement).
  bool _isAutoStaticAbs(Node a) {
    if (a['position'] != 'absolute' || _hidden(a) || _isSrHiddenInput(a)) return false;
    if (!const ['top', 'right', 'bottom', 'left'].every((s) => a[s] == null || a[s] == 'auto')) return false;
    for (final s in const ['height', 'min-height', 'max-height']) {
      final l = parseLen(a[s]);
      if (l != null && l.keyword == null && l.share != null) return false;
    }
    return true;
  }

  bool _staticInFlow(Node a) {
    if (!_isAutoStaticAbs(a)) return false;
    final p = a.parent;
    if (p == null ||
        tagHooks.contains(p.tag) ||
        !const {'block', 'list-item', 'flow-root', 'table-cell'}.contains(_display(p))) {
      return false;
    }
    final kids = [
      for (final k in p.kids)
        if (k is Node ? (_display(k) != 'none' && !_isSrHiddenInput(k)) : (k as Run).text.trim().isNotEmpty) k,
    ];
    final i = kids.indexOf(a);
    bool inline(int j) => j >= 0 && j < kids.length && _inlineLike(kids[j]);
    return !inline(i - 1) && !inline(i + 1);
  }

  /// [a] at its static position: a cell of no height in its parent's flow,
  /// the box hanging from its top at the start, its top and left margins
  /// An out-of-flow absolutely positioned box with all-auto insets at its
  /// static position (CSS 2.1 §10.3.7), without a [FlexCell] wrapper so it can
  /// be placed inside `TableCaptions` or a plain `Column`.
  X _staticBox(Node a, {bool zeroWidth = false}) {
    _markPlaced(a);
    final w = _bb(a, 'width', horizontal: true), h = _bb(a, 'height', horizontal: false);
    X child = _box(a, Ctx(Parent.stack, tightW: w?.isPx ?? false, tightH: h?.isPx ?? false));
    double mpx(String s) {
      final l = parseLen(a['margin-$s']);
      return l == null || l.keyword != null ? 0 : l.px;
    }

    final ml = mpx('left'), mt = mpx('top');
    if (ml != 0 || mt != 0) {
      _usesCssBox = true;
      child = Call(
        'Inset',
        named: {
          'insets': Call('EdgeInsets.only', named: {'left': ml == 0 ? null : nx(ml), 'top': mt == 0 ? null : nx(mt)}),
          'child': child,
        },
      );
    }
    return Call(
      'SizedBox',
      named: {
        'width': zeroWidth ? const Lit('0') : null,
        'height': const Lit('0'),
        'child': Call(
          'OverflowBox',
          named: {
            'alignment': const Lit('AlignmentDirectional.topStart'),
            'minWidth': const Lit('0'),
            'maxWidth': zeroWidth ? const Lit('double.infinity') : null,
            'minHeight': const Lit('0'),
            'maxHeight': const Lit('double.infinity'),
            'child': child,
          },
        ),
      },
    );
  }

  /// moving it there as they would (CSS 2.1 10.3.7).
  X _staticCell(Node a) {
    _usesCssBox = true;
    return Call(
      'FlexCell',
      named: {
        'shrink': const Lit('0'),
        'child': _staticBox(a),
      },
    );
  }

  /// A block container: its text, or its block children stacked.
  X? _flow(Node n, {bool tightW = false, bool tightH = false}) {
    // The boxes at their static position, in the document's order among the rest.
    final statics = <Node>{};
    void collectStatics(Node parent) {
      for (final k in parent.kids) {
        if (k is Node) {
          if (_display(k) == 'contents') {
            collectStatics(k);
          } else if (_staticInFlow(k)) {
            statics.add(k);
          }
        }
      }
    }

    collectStatics(n);
    final inFlow = [
      if (n.marker != null && n.marker!.markerPosition == 'inside') n.marker!,
      ..._inFlow(n),
    ];
    if (inFlow.isEmpty || inFlow.every((k) => k is Run && k.text.trim().isEmpty)) {
      if (statics.isNotEmpty) {
        if (statics.length == 1) return _staticBox(statics.single);
        return Call(
          'Column',
          named: {
            'mainAxisSize': const Lit('MainAxisSize.min'),
            'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
            'children': ListX([for (final a in statics) _staticBox(a)]),
          },
        );
      }
      if (!options.referenceOnly && _hasConditionalChildren(n)) {
        return Call(
          'Column',
          named: {
            'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
            'children': ListX(const []),
          },
        );
      }
      return null;
    }
    final kids = <Kid>[];
    if (statics.isEmpty) {
      kids.addAll(inFlow);
    } else {
      final inFlowSet = inFlow.toSet();
      void collectAll(Node parent) {
        for (final k in parent.kids) {
          if (k is Node && _display(k) == 'contents') {
            collectAll(k);
          } else if (inFlowSet.contains(k) || (k is Node && statics.contains(k))) {
            kids.add(k);
          }
        }
      }

      collectAll(n);
    }
    if (_multiColumn(n, kids) case final columns?) return columns;
    // A flow that places floats, or a plain block in one: css_box's FloatFlow.
    if ((_nestedFlows[n] ?? false)) return _floatFlow(n, kids, nested: true);
    if (n != page.root && _floatsIn(n)) return _floatFlow(n, kids, nested: false);
    final blockAlign = _blockMainAlign(n);
    if (kids.every(_inlineLike)) {
      final p = n.parent;
      if (p != null && _ownContext(n) && _floatsIn(p) && _simpleFloatLines(n)) return _floatParagraph(n, kids);
      final inline = _text(n, kids);
      if (blockAlign == null) return inline;
      if (!options.referenceOnly &&
          (n.id == null || !_forceFlexLineIds.contains(n.id)) &&
          !_columnRtl(n) &&
          !const {'safe end', 'safe center'}.contains(n['align-content'])) {
        final h = _bb(n, 'height', horizontal: false);
        final minH = parseLen(n['min-height']);
        final autoH = !tightH && (h == null || h.isAuto) && (minH == null || minH.isAuto || minH.isZero);
        if (autoH) {
          if (n.id != null) _notePlainFlex(n.id!);
          return inline;
        }
        final t = n.text ?? _inheritedText(n);
        final fits = h == null || !h.isPx || _lineHeightPx(t) <= h.px - (_padding(n) + _border(n)).v + 0.01;
        if (fits && t['text-align'] != 'justify') {
          final isCenter = blockAlign.code == 'MainAxisAlignment.center';
          final alignName = switch (t['text-align'] ?? n['text-align']) {
            'center' || '-webkit-center' => isCenter ? 'Alignment.center' : 'Alignment.bottomCenter',
            'right' || 'end' || '-webkit-right' => isCenter ? 'Alignment.centerRight' : 'Alignment.bottomRight',
            _ => isCenter ? 'Alignment.centerLeft' : 'Alignment.bottomLeft',
          };
          if (n.id != null) _notePlainFlex(n.id!);
          return Call(
            'Align',
            named: {
              'alignment': Lit(alignName),
              'widthFactor': tightW ? null : const Lit('1'),
              'heightFactor': tightH ? null : const Lit('1'),
              'child': inline,
            },
          );
        }
      }
      _usesCssBox = true;
      if (n.id != null) _noteFlexLine(n.id!);
      return Call(
        'FlexLine',
        named: {
          'direction': const Lit('Axis.vertical'),
          'textDirection': _columnRtl(n) ? const Lit('TextDirection.rtl') : null,
          'safeMainAxis': const {'safe end', 'safe center'}.contains(n['align-content']) ? const Lit('true') : null,
          'mainAxisAlignment': blockAlign,
          'children': ListX([Call('FlexCell', named: {'shrink': const Lit('0'), 'child': inline})]),
        },
      )..why = _flowWhy[n] == null ? 'a block flow' : 'a block flow: ${_flowWhy[n]}';
    }
    if (kids.any((k) => k is Node && _display(k) == 'inline-block')) stats.gap('inline-block in a block');
    final forcedFlowFlex = n.id != null && _forceFlexLineIds.contains(n.id);
    if ((!options.referenceOnly || _allowChecked(n, 'flow', 'C-COL', 'FlexLine', 'Column')) && !forcedFlowFlex) {
      if (_plainFlow(n, kids, tightW: tightW, tightH: tightH, blockAlign: blockAlign) case final column?) {
        if (n.id != null) _notePlainFlex(n.id!);
        return column;
      }
    }
    // Block children, each a cell of a column that stretches them: block
    // flow without margin collapsing.
    _usesCssBox = true;
    if (n.id != null) _noteFlexLine(n.id!);
    final cells = <X>[];
    var run = <Kid>[];

    final margins = _flowMargins(n, kids);
    void flush() {
      if (run.any((k) => k is! Run || k.text.trim().isNotEmpty)) {
        cells.add(Call('FlexCell', named: {'shrink': const Lit('0'), 'child': _text(n, run)}));
      }
      run = [];
    }

    for (final k in kids) {
      if (_inlineLike(k)) {
        run.add(k);
        continue;
      }
      flush();
      final kn = k as Node;
      if (statics.contains(kn)) {
        cells.add(_staticCell(kn));
        continue;
      }
      if (_blockInFlow(kn)) {
        final (top, bottom) = margins[kn]!;
        cells.add(_cell(kn, row: false, block: true, vMargin: (top, bottom)));
        continue;
      }
      final atomic = const {'inline-block', 'inline-flex', 'inline-grid', 'inline'}.contains(_display(kn));
      String? along;
      if (atomic) {
        stats.gap('inline-level box in a block (one per line)');
        along = switch ((n.text ?? _inheritedText(n))['text-align'] ?? n['text-align']) {
          'center' || '-webkit-center' => 'center',
          'right' || 'end' || '-webkit-right' => 'flex-end',
          _ => 'flex-start',
        };
      }
      cells.add(_cell(kn, row: false, block: true, alignSelf: along));
    }
    flush();
    stats.flexLines++;
    for (final c in cells) {
      if (c is Call) c.why ??= _flowWhy[n] == null ? 'a block flow' : 'a block flow: ${_flowWhy[n]}';
    }
    return Call(
      'FlexLine',
      named: {
        'direction': const Lit('Axis.vertical'),
        // In rtl a block's children start at its right edge.
        'textDirection': _columnRtl(n) ? const Lit('TextDirection.rtl') : null,
        // `align-content` on a block container (css-align-3 5.4): the content
        // as a whole moves down the box; a distribution falls back to `safe
        // center` (space-around, space-evenly) or to `start` (space-between).
        'safeMainAxis': const {'safe end', 'safe center'}.contains(n['align-content']) ? const Lit('true') : null,
        'mainAxisAlignment': blockAlign,
        'children': ListX(cells),
      },
    )..why = _flowWhy[n] == null ? 'a block flow' : 'a block flow: ${_flowWhy[n]}';
  }

  /// Block-container `align-content` (CSS Align 3 §5.4), plus Blink's HTML
  /// §15.5.4 UA default (`button { -internal-align-content-block: center }`).
  static Lit? _blockMainAlign(Node n) {
    final raw = n['align-content'];
    final ac = (raw == null || raw == 'normal') && n.tag == 'button' ? 'center' : raw;
    return switch (ac) {
      'center' || 'safe center' || 'unsafe center' || 'space-around' || 'space-evenly' => const Lit('MainAxisAlignment.center'),
      'end' || 'flex-end' || 'safe end' || 'unsafe end' => const Lit('MainAxisAlignment.end'),
      _ => null,
    };
  }

  /// A multi-column container (css-multicol-1) whose in-flow children are
  /// blocks that do not break: `break-inside: avoid`, or monolithic (a
  /// replaced box, a box that clips; css-break-3 4.4). css_box's
  /// `MultiColumn` balances them. The container is a formatting context of
  /// its own (css-multicol-1 2), so margins collapse between its children
  /// and not through it; the first child's top margin is the space above it.
  X? _multiColumn(Node n, List<Kid> kids) {
    final count = int.tryParse(n['column-count'] ?? '');
    final width = px(n['column-width']);
    if ((count == null || count < 2) && width == null) return null;
    final pieces = <Node>[];
    for (final k in kids) {
      if (k is Run) {
        if (k.text.trim().isEmpty) continue;
        stats.gap('multi-column text');
        return null;
      }
      final kn = k as Node;
      final w = parseLen(kn['width']);
      final whole =
          const {'avoid', 'avoid-column'}.contains(kn['break-inside']) || _replacedTags.contains(kn.tag) || _clips(kn);
      final fills = w == null || w.keyword == 'auto' || (w.share == 1 && w.px == 0 && w.vw == 0 && w.vh == 0);
      if (!_blockInFlow(kn) || !whole || !fills || kn['margin-left'] == 'auto' || kn['margin-right'] == 'auto') {
        stats.gap('multi-column flow that breaks');
        return null;
      }
      pieces.add(kn);
    }
    if (pieces.isEmpty) return null;
    _usesCssBox = true;
    final t = n.text ?? _inheritedText(n);
    final gap = (n['column-gap'] ?? 'normal') == 'normal' ? (px(t['font-size']) ?? 16) : (px(n['column-gap']) ?? 0);
    return Call(
      'MultiColumn',
      named: {
        'count': count == null || count < 1 ? null : Lit('$count'),
        'width': width == null ? null : nx(width),
        'gap': gap == 0 ? null : nx(gap),
        'spaces': ListX([
          for (final (i, k) in pieces.indexed)
            nx(i == 0 ? _outer(k).$1 : _Margins._collapse([_outer(pieces[i - 1]).$2, _outer(k).$1])),
        ]),
        'end': _outer(pieces.last).$2 == 0 ? null : nx(_outer(pieces.last).$2),
        'children': ListX([for (final k in pieces) _plainChild(k, 0, 0)]),
      },
    );
  }

  /// A block flow as a `Column` that stretches its children, where it lays
  /// out as the FlexLine does: [n] is as tall as what is in it (a block of
  /// `auto` height in a block flow, so nothing overflows the column), and
  /// every child is a run of text or a block box of `auto` width with no
  /// least or greatest width, no negative margin, nothing it clips, shrinks
  /// or stacks -- or a box of `auto` width and a greatest one, both side
  /// margins `auto` (CSS 2.1 10.3.3), which is a `Center` over its
  /// `ConstrainedBox`. The margins, collapsed as the FlexLine has them, are
  /// `Padding`. A column stands on its first child with a baseline and a
  /// FlexLine on its first child, so a first child with none is a FlexLine's
  /// where anything asks.
  X? _plainFlow(Node n, List<Kid> kids, {bool tightW = false, bool tightH = false, Lit? blockAlign}) {
    X? no(String why) {
      _flowWhy[n] = why;
      return null;
    }

    final aligned = !_contentTall(n) && !_stretchedFlow(n) && _alignedItem(n);
    final shrinkWrapH = !options.referenceOnly && (_isAbs(n) || n['position'] == 'sticky');
    final normalTall = _contentTall(n) || _stretchedFlow(n) || aligned;
    if (!normalTall && (options.referenceOnly || blockAlign != null || _childShares(n))) {
      return no(_tallWhy(n));
    }
    if (_childShares(n)) return no('a child with a percentage margin or padding');
    final parts = <(List<Kid>?, Node?, double, double, bool)>[];
    var run = <Kid>[];
    final margins = _flowMargins(n, kids);
    final hasNegMargin = margins.values.any((m) => m.$1 < 0 || m.$2 < 0);
    void flush() {
      if (run.any((k) => k is! Run || k.text.trim().isNotEmpty)) {
        parts.add((run, null, 0, 0, false));
      }
      run = [];
    }

    for (final k in kids) {
      if (_inlineLike(k)) {
        run.add(k);
        continue;
      }
      flush();
      final kn = k as Node;
      if (_blockInFlow(kn)) {
        final (top, bottom) = margins[kn]!;
        parts.add((null, kn, top, bottom, false));
        continue;
      }
      // CSS 2.1 §9.2.1.1: a standalone inline-level box on its own line in a
      // block flow is aligned horizontally by the parent's `text-align`.
      final standaloneInline = !options.referenceOnly &&
          normalTall &&
          !_isAbs(kn) &&
          const {'inline-block', 'inline-flex', 'inline-grid'}.contains(_display(kn)) &&
          !_inClosedDetails(kn) &&
          !_scrolls(kn) &&
          !_compressible(kn) &&
          kn['position'] != 'sticky' &&
          !(_isPositioned(kn) && _z(kn) != 0);
      if (standaloneInline) {
        var badM = false;
        for (final s in const ['left', 'top', 'right', 'bottom']) {
          final ml = parseLen(kn['margin-$s']);
          if (ml != null && (ml.keyword != null || ml.share != null || ml.px < 0)) badM = true;
        }
        final iw = parseLen(kn['width']);
        if (!badM && (iw == null || iw.isAuto || iw.isFixed)) {
          parts.add((null, kn, 0, 0, true));
          continue;
        }
      }
      return no(normalTall ? 'a child at its static position or of its own line' : _tallWhy(n));
    }
    flush();
    if (parts.isEmpty) return null;

    if (!options.referenceOnly &&
        !identical(n, page.root) &&
        !_hasConditionalChildren(n) &&
        parts.length == 1 &&
        parts.single.$2 != null &&
        !parts.single.$5 &&
        blockAlign == null) {
      final (_, node0, top0, bottom0, _) = parts.single;
      final node = node0!;
      if (top0 == 0 &&
          bottom0 == 0 &&
          !_inClosedDetails(node) &&
          !_scrolls(node) &&
          node['position'] != 'sticky' &&
          !(_isPositioned(node) && _z(node) != 0) &&
          node['margin-left'] != 'auto' &&
          node['margin-right'] != 'auto' &&
          (node['max-width'] ?? 'none') == 'none' &&
          (node['min-width'] ?? 'auto') == 'auto' &&
          (node['max-height'] ?? 'none') == 'none' &&
          (node['min-height'] ?? 'auto') == 'auto' &&
          _marginEdges(node).isZero &&
          (_borderBox(node) || (_padding(node) + _border(node)).isZero) &&
          _statedRatio(node) == null &&
          (node.tag != 'img' && node.tag != 'svg' || _isFullWidthShare(node))) {
        final w = parseLen(node['width']);
        final h = parseLen(node['height']);
        final wFrac = w != null && w.keyword == null && w.share != null && w.px == 0 && !w.viewport && w.share! >= 0 && w.share! <= 1
            ? w.share!
            : null;
        final hFrac = h != null && h.keyword == null && h.share != null && h.px == 0 && !h.viewport && h.share! >= 0 && h.share! <= 1
            ? h.share!
            : null;
        final okW = wFrac != null ? tightW : (w == null || w.isAuto);
        final nBoxH = _bb(n, 'height', horizontal: false);
        final knownPxH = hFrac != null && nBoxH != null && nBoxH.isPx
            ? math.max(0.0, nBoxH.px - (_padding(n) + _border(n)).v) * hFrac
            : null;
        // Inside a FlexLine, `_measureMain` probes dry layout with unbounded
        // `maxHeight`, which crashes `Stack` if a child emits
        // `FractionallySizedBox(heightFactor: ...)`. Resolve a definite pixel
        // parent height to `SizedBox(height: ...)` instead, and only emit a
        // bare `heightFactor` when a local aspect-ratio or non-FlexLine parent
        // guarantees finite dry-layout height.
        final parentFlexLine = n.parent != null && (_isFlexBox(n.parent!) || _display(n.parent!) == 'block');
        final okH = hFrac != null
            ? (knownPxH != null ||
                _statedRatio(n) != null ||
                (tightH && (hFrac == 1.0 || !parentFlexLine)))
            : (h == null || h.isAuto || h.isFixed);
        if ((wFrac != null || hFrac != null) && okW && okH) {
          if ((wFrac == null || wFrac == 1.0) && hFrac == 1.0 && knownPxH == null) {
            stats.plainFlows++;
            return _box(node, const Ctx(Parent.column, tightW: true, tightH: true));
          }
          if ((wFrac != null && wFrac < 1.0) || (hFrac != null && (hFrac < 1.0 || knownPxH != null))) {
            stats.plainFlows++;
            X innerBox = _box(node, Ctx(Parent.column, tightW: wFrac != null || tightW, tightH: hFrac != null));
            if (knownPxH != null) {
              innerBox = Call('SizedBox', named: {'height': nx(knownPxH), 'child': innerBox});
              if (wFrac == null || wFrac == 1.0) return innerBox;
              if (wFrac == 0.0) {
                return Call(
                  'Align',
                  named: {
                    'alignment': const Lit('Alignment.topLeft'),
                    'child': Call('SizedBox', named: {'width': const Lit('0'), 'child': innerBox}),
                  },
                );
              }
              return Call(
                'FractionallySizedBox',
                named: {
                  'alignment': const Lit('Alignment.topLeft'),
                  'widthFactor': nx(wFrac),
                  'child': innerBox,
                },
              );
            }
            if (wFrac == 0.0 || hFrac == 0.0) {
              X zeroed = Call(
                'SizedBox',
                named: {
                  if (wFrac == 0.0) 'width': const Lit('0'),
                  if (hFrac == 0.0) 'height': const Lit('0'),
                  'child': innerBox,
                },
              );
              final remW = wFrac != null && wFrac > 0.0 && wFrac < 1.0 ? nx(wFrac) : null;
              final remH = hFrac != null && hFrac > 0.0 && hFrac < 1.0 ? nx(hFrac) : null;
              if (remW != null || remH != null) {
                return Call(
                  'FractionallySizedBox',
                  named: {
                    'alignment': const Lit('Alignment.topLeft'),
                    'widthFactor': remW,
                    'heightFactor': remH,
                    'child': zeroed,
                  },
                );
              }
              return Call('Align', named: {'alignment': const Lit('Alignment.topLeft'), 'child': zeroed});
            }
            return Call(
              'FractionallySizedBox',
              named: {
                'alignment': const Lit('Alignment.topLeft'),
                'widthFactor': wFrac == null || wFrac == 1.0 ? null : nx(wFrac),
                'heightFactor': hFrac == null ? null : nx(hFrac),
                'child': innerBox,
              },
            );
          }
        }
      }
    }

    if (!normalTall) {
      // Single-child block container (e.g. aspect-ratio photo wrapper or
      // fixed-height card): avoids FlexLine/FlexCell with zero RenderFlex
      // overflow risk. Never rewrite the page root itself.
      if (identical(n, page.root)) return no(_tallWhy(n));
      if (parts.length != 1) {
        // CSS 2.1 §10.6.3 & §11.1.1: a multi-child definite-height block flow
        // stacks its children downward from top-left and lets overflow protrude
        // past its bottom edge (clipped by parent ClipRect if overflow clips).
        final hasDefiniteH = tightH || (_bb(n, 'height', horizontal: false)?.isFixed ?? false) || _statedRatio(n) != null;
        if (!options.referenceOnly &&
            hasDefiniteH &&
            tightW &&
            blockAlign == null &&
            !(parts.first.$1 == null &&
                _baselineAsked(n) &&
                !_columnFirstBaselineNative(n, [if (parts.first.$2 != null) parts.first.$2!]))) {
          var okMulti = true;
          for (final (partRun, kn, top, bottom, isInline) in parts) {
            if (partRun == null && !isInline && _plainBlockWhy(kn!, top, bottom, hasNegMargin: hasNegMargin) != null) {
              okMulti = false;
              break;
            }
          }
          if (okMulti) {
            final ta = (n.text ?? _inheritedText(n))['text-align'] ?? n['text-align'];
            final inlineAlign = switch (ta) {
              'center' || '-webkit-center' => 'Alignment.topCenter',
              'right' || 'end' || '-webkit-right' => 'Alignment.topRight',
              _ => 'Alignment.topLeft',
            };
            X buildMultiPart((List<Kid>?, Node?, double, double, bool) p) {
              final (partRun, kn, top, bottom, isInline) = p;
              if (partRun != null) return _text(n, partRun);
              if (isInline) {
                return Call('Align', named: {'alignment': Lit(inlineAlign), 'child': _fitChild(kn!)});
              }
              return _plainChild(kn!, top, bottom);
            }

            stats.plainFlows++;
            return Call(
              'OverflowBox',
              named: {
                'alignment': const Lit('Alignment.topLeft'),
                'minHeight': const Lit('0'),
                'maxHeight': const Lit('double.infinity'),
                'fit': const Lit('.deferToChild'),
                'child': Call(
                  'Column',
                  named: {
                    'mainAxisSize': const Lit('MainAxisSize.min'),
                    'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                    'children': ListX([for (final p in parts) buildMultiPart(p)]),
                  },
                ),
              },
            );
          }
        }
        return no(_tallWhy(n));
      }
      final (onlyRun, kn, top, bottom, _) = parts.single;
      if (onlyRun != null) {
        if (!tightW) return no(_tallWhy(n));
        stats.plainFlows++;
        final txt = _text(n, onlyRun);
        return (tightH || _statedRatio(n) != null)
            ? Call('Align', named: {'alignment': const Lit('Alignment.topLeft'), 'child': txt})
            : txt;
      }
      final node = kn!;
      final nodeMaxW = parseLen(node['max-width']);
      final okNodeMaxW = nodeMaxW == null ||
          nodeMaxW.keyword == 'none' ||
          (!options.referenceOnly && nodeMaxW.share == 1 && nodeMaxW.px == 0 && !nodeMaxW.viewport);
      if (top == 0 &&
          bottom == 0 &&
          _isFullHeightShare(node) &&
          (tightH || _statedRatio(n) != null) &&
          !_inClosedDetails(node) &&
          !_scrolls(node) &&
          node['position'] != 'sticky' &&
          !(_isPositioned(node) && _z(node) != 0) &&
          node['margin-left'] != 'auto' &&
          node['margin-right'] != 'auto' &&
          okNodeMaxW &&
          (node['min-width'] ?? 'auto') == 'auto' &&
          _marginEdges(node).isZero) {
        final w = parseLen(node['width']);
        if (w == null || w.isAuto || _isFullWidthShare(node)) {
          stats.plainFlows++;
          return _box(node, const Ctx(Parent.column, tightW: true, tightH: true));
        }
      }
      if (!tightW || _centredMax(node)) return no(_tallWhy(n));
      // Flutter's Align clamps a child taller than a fixed-height parent,
      // whereas CSS overflow:visible lets it protrude (CSS 2.1 §11.1.1) and
      // overflow:hidden/clip clips it via the outer box's ClipRect/ClipRRect.
      final parentH = _bb(n, 'height', horizontal: false);
      var needsSingleOverflow = _clips(n);
      if (parentH != null && parentH.isPx) {
        final roomH = parentH.px - (_padding(n) + _border(n)).v;
        final childH = _bb(node, 'height', horizontal: false);
        if (childH == null || !childH.isPx || childH.px + top + bottom > roomH + 0.01) {
          needsSingleOverflow = true;
        }
      }
      if (_plainBlockWhy(node, top, bottom, hasNegMargin: hasNegMargin) != null) return no(_tallWhy(n));
      if (_baselineAsked(n) && !_columnFirstBaselineNative(n, [node])) return no('a baseline asked of it');
      if (needsSingleOverflow) {
        if (options.referenceOnly || !(tightH || (parentH != null && parentH.isFixed) || _statedRatio(n) != null)) {
          return no(_tallWhy(n));
        }
        stats.plainFlows++;
        return Call(
          'OverflowBox',
          named: {
            'alignment': const Lit('Alignment.topLeft'),
            'minHeight': const Lit('0'),
            'maxHeight': const Lit('double.infinity'),
            'fit': const Lit('.deferToChild'),
            'child': _buildPlainChild(node, top, bottom, forceFillW: true),
          },
        );
      }
      stats.plainFlows++;
      if (tightH || _statedRatio(n) != null) {
        final built = _buildPlainChild(node, top, bottom, forceFillW: true);
        if (built is Call &&
            built.name == 'Align' &&
            (built.named['alignment']?.render(true).startsWith('Alignment.top') ?? false)) {
          return built;
        }
        return Call('Align', named: {'alignment': const Lit('Alignment.topLeft'), 'child': built});
      }
      return _plainChild(node, top, bottom);
    }

    for (final (partRun, kn, top, bottom, isInline) in parts) {
      if (partRun == null && !isInline) {
        if (_plainBlockWhy(kn!, top, bottom, hasNegMargin: hasNegMargin) case final why?) return no(why);
      }
    }
    if (parts.first.$1 == null &&
        _baselineAsked(n) &&
        !_columnFirstBaselineNative(n, [if (parts.first.$2 != null) parts.first.$2!])) {
      return no('a baseline asked of it');
    }
    final ta = (n.text ?? _inheritedText(n))['text-align'] ?? n['text-align'];
    final inlineAlign = switch (ta) {
      'center' || '-webkit-center' => 'Alignment.topCenter',
      'right' || 'end' || '-webkit-right' => 'Alignment.topRight',
      _ => 'Alignment.topLeft',
    };
    X buildPart((List<Kid>?, Node?, double, double, bool) p) {
      final (partRun, kn, top, bottom, isInline) = p;
      if (partRun != null) return _text(n, partRun);
      if (isInline) {
        return Call('Align', named: {'alignment': Lit(inlineAlign), 'child': _fitChild(kn!)});
      }
      return _plainChild(kn!, top, bottom);
    }

    stats.plainFlows++;
    if (!options.referenceOnly &&
        !_hasConditionalChildren(n) &&
        parts.length == 1 &&
        !aligned &&
        !tightH &&
        blockAlign == null) {
      return buildPart(parts.single);
    }
    final pNode = n.parent;
    final pAlign = (n['align-self'] == null || n['align-self'] == 'auto')
        ? (pNode?['align-items'] ?? 'normal')
        : n['align-self'];
    final alignedInBoundedParent = !options.referenceOnly &&
        !tightH &&
        pNode != null &&
        (const {'center', 'start', 'end', 'flex-start', 'flex-end', 'self-start', 'self-end'}.contains(pAlign) ||
            n['margin-top'] == 'auto' ||
            n['margin-bottom'] == 'auto');
    return Call(
      'Column',
      named: {
        'mainAxisSize': (aligned || shrinkWrapH || alignedInBoundedParent) ? const Lit('MainAxisSize.min') : null,
        'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
        'children': ListX([for (final p in parts) buildPart(p)]),
      },
    );
  }

  /// A flex column as tall as its items, or one that puts nothing in the
  /// room past them ([_startColumnWhy]), as a `Column` with `spacing`: with
  /// no free space to give there is nothing to grow, shrink or justify
  /// (css-flexbox-1 9.7), so where every item has an `auto` basis and is a
  /// plain column's child ([_plainBlockWhy]), with no auto margin, the column
  /// lays out as the FlexLine does: its items stretched, or each at its
  /// fit-content width where [align] does not stretch them ([_fitChild]).
  X? _contentColumn(
    Node n,
    List<Kid> kids,
    double gap, {
    X? gapX,
    String align = 'CrossAxisAlignment.stretch',
    String justify = 'MainAxisAlignment.start',
    bool tightH = false,
    bool boundedH = true,
    bool reverse = false,
  }) {
    X? no(String why) {
      _Flex._lineWhy[n] = 'a column: $why';
      return null;
    }

    if (kids.isEmpty) return null;
    final stretch = align == 'CrossAxisAlignment.stretch';
    if (!stretch && !_columnAligns.contains(align)) return no('items not stretched');
    final contentTall = _contentTall(n, flex: true);
    final aligned = !contentTall && _alignedItem(n);
    final shrinkWrapH = !options.referenceOnly && (_isAbs(n) || n['position'] == 'sticky');
    final minH = parseLen(n['min-height']);
    final noFreeSpaceGrow = !options.referenceOnly &&
        contentTall &&
        !tightH &&
        (minH == null || minH.isZero || minH.isAuto);
    final hasGrow = kids.any((k) => k is Node && (_num(k['flex-grow']) ?? 0) > 0);
    final hasActiveGrow = hasGrow && !noFreeSpaceGrow;
    final hasAutoTop = kids.any((k) => k is Node && k['margin-top'] == 'auto');
    final hasAutoBottom = kids.any((k) => k is Node && k['margin-bottom'] == 'auto');
    final hasActiveAutoTop = hasAutoTop && !noFreeSpaceGrow;
    final hasActiveAutoBottom = hasAutoBottom && !noFreeSpaceGrow;
    final hasFixedH = _bb(n, 'height', horizontal: false)?.isFixed ?? false;
    // `tightH` is already gated on `ctx.parent != Parent.flexLine` in `_buildBox`,
    // so when `tightH` is true the column's height is guaranteed finite and tight
    // (fixed height, page root, or stretched inside a native Row/IntrinsicHeight).
    final safeFlexH = tightH && (!options.referenceOnly || hasFixedH || identical(n, page.root));
    // CSS Flexbox §9.7 / §4.5: a single-child definite-height flex column whose
    // sole unshrinkable child grows (`flex-grow > 0`, `min-height: auto`) takes
    // `max(innerHeight, contentHeight)` starting at `topLeft`. Flutter's
    // `OverflowBox(maxHeight: double.infinity)` preserves `minHeight` from the
    // parent while allowing vertical overflow past the container's bottom.
    final singleOverflowGrow = !options.referenceOnly &&
        !reverse &&
        safeFlexH &&
        stretch &&
        kids.length == 1 &&
        kids.single is Node &&
        justify == 'MainAxisAlignment.start' &&
        !_baselineAsked(n) &&
        !_childShares(n) &&
        !_columnRtl(n) &&
        () {
          final kn = kids.single as Node;
          if (kn.hasRepeat) return false;
          final g = _num(kn['flex-grow']) ?? 0;
          if (g < 1.0 - 1e-4 || noFreeSpaceGrow || _leastZero(kn, row: false)) return false;
          final b = parseLen(kn['flex-basis']);
          if (b != null && !b.isAuto && !(b.keyword == null && b.px == 0 && (b.share ?? 0) == 0 && !b.viewport)) {
            return false;
          }
          final s = _Flex._bare(kn['align-self']);
          if (s != null && s != 'auto' && s != 'normal' && s != 'stretch') return false;
          if (_bb(kn, 'height', horizontal: false) != null || (kn['max-height'] ?? 'none') != 'none') return false;
          for (final side in ['top', 'bottom']) {
            final m = parseLen(kn['margin-$side']);
            if (m != null && (m.keyword != null || m.share != null || m.px < 0)) return false;
          }
          return _plainBlockWhy(kn, 0, 0, flex: true) == null;
        }();
    if (singleOverflowGrow) {
      final kn = kids.single as Node;
      final mt = _pxOf(kn, 'margin-top');
      final mb = _pxOf(kn, 'margin-bottom');
      stats.plainFlows++;
      return Call(
        'OverflowBox',
        named: {
          'alignment': const Lit('Alignment.topLeft'),
          'maxHeight': const Lit('double.infinity'),
          'fit': const Lit('.deferToChild'),
          'child': _plainChild(kn, mt, mb, tightH: false),
        },
      );
    }
    // Single child with `height: 100%` filling a definite-height column (e.g.
    // a full-height tab bar row inside a fixed-height nav pill) lowers directly
    // to that child with tight height.
    if (!options.referenceOnly &&
        !reverse &&
        safeFlexH &&
        boundedH &&
        stretch &&
        kids.length == 1 &&
        kids.single is Node &&
        justify == 'MainAxisAlignment.start' &&
        !_baselineAsked(n) &&
        !_columnRtl(n)) {
      final kn = kids.single as Node;
      final s = _Flex._bare(kn['align-self']);
      if (!kn.hasRepeat &&
          _isFullHeightShare(kn) &&
          (s == null || s == 'auto' || s == 'normal' || s == 'stretch') &&
          (_pxOf(kn, 'margin-top') == 0 && _pxOf(kn, 'margin-bottom') == 0) &&
          (kn['margin-top'] != 'auto' && kn['margin-bottom'] != 'auto') &&
          _plainBlockWhy(kn, 0, 0, flex: true, growsTightH: true, allowFullHeightShare: true) == null) {
        stats.plainFlows++;
        return _plainChild(kn, 0, 0, tightH: true);
      }
    }
    // Stacked fixed-height proportional-shrink flex column (CSS Flexbox §9.7
    // step 4.5): when every child is an empty fixed-px box with equal
    // `flex-shrink: 1`, zero vertical chrome, and `sum(h_i) + gaps > roomH`,
    // CSS shrinks each bar proportionally to `roomH * (h_i / sum(h_j))`, which
    // matches `Expanded(flex: h_i)` inside a stock `Column`.
    if (!options.referenceOnly &&
        safeFlexH &&
        boundedH &&
        hasFixedH &&
        stretch &&
        !hasGrow &&
        !hasAutoTop &&
        !hasAutoBottom &&
        justify == 'MainAxisAlignment.start' &&
        !_baselineAsked(n) &&
        !_childShares(n) &&
        !_columnRtl(n) &&
        kids.length >= 2) {
      final nh = _bb(n, 'height', horizontal: false);
      final totalGap = gap * (kids.length - 1);
      if (nh != null && nh.isPx && gapX == null) {
        final roomH = nh.px - (_padding(n) + _border(n)).v;
        if (roomH > 0 && totalGap < roomH - 0.01) {
          final shrinkPairs = <(Node, double)>[];
          var totalH = totalGap;
          var okProp = true;
          for (final k in kids) {
            final kb = k is Node ? parseLen(k['flex-basis']) : null;
            if (k is! Node ||
                k.hasRepeat ||
                k.kids.isNotEmpty ||
                _hasControlLine(k) ||
                k.tag == 'svg' ||
                k.tag == 'img' ||
                (kb != null && !kb.isAuto) ||
                (_num(k['flex-shrink']) ?? 1) != 1 ||
                _pxOf(k, 'margin-top') != 0 ||
                _pxOf(k, 'margin-bottom') != 0 ||
                (_padding(k) + _border(k)).v != 0 ||
                !(_bb(k, 'width', horizontal: true)?.isAuto ?? true) ||
                _plainBlockWhy(k, 0, 0, flex: true) != null) {
              okProp = false;
              break;
            }
            final kh = _bb(k, 'height', horizontal: false);
            final kmh = parseLen(k['min-height']);
            final kxh = parseLen(k['max-height']);
            if (kh == null ||
                !kh.isPx ||
                kh.px <= 0 ||
                (kmh != null && !kmh.isAuto && !kmh.isZero) ||
                (kxh != null && kxh.keyword != 'none')) {
              okProp = false;
              break;
            }
            shrinkPairs.add((k, kh.px));
            totalH += kh.px;
          }
          if (okProp && totalH > roomH + 0.01) {
            final flexMap = _Flex._rationalFlexWeights(shrinkPairs);
            if (flexMap != null) {
              stats.plainFlows++;
              return Call(
                'Column',
                named: {
                  'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                  'verticalDirection': reverse ? const Lit('VerticalDirection.up') : null,
                  'spacing': gapX ?? (gap == 0 ? null : nx(gap)),
                  'children': ListX(
                    [
                      for (final (kn, _) in shrinkPairs)
                        Call(
                          'Expanded',
                          named: {
                            'flex': flexMap[kn] == 1 ? null : Lit('${flexMap[kn]}'),
                            'child': _box(kn, const Ctx(Parent.column, tightH: true), frame: true),
                          },
                        ),
                    ],
                    flexOrder: _flexOrderFor(n, shrinkPairs.length),
                  ),
                },
              );
            }
          }
        }
      }
    }
    final canFlexGrow = !options.referenceOnly &&
        safeFlexH &&
        boundedH &&
        !_scrollsOn(n, 'y') &&
        (hasActiveGrow || (!reverse && (hasActiveAutoTop || hasActiveAutoBottom))) &&
        (!hasFixedH || _fixedColumnFits(n, kids, gap, skipGrowing: true));
    final canFixedJustify =
        !options.referenceOnly &&
        (safeFlexH || hasFixedH) &&
        !hasActiveGrow &&
        !hasActiveAutoTop &&
        !hasActiveAutoBottom &&
        _fixedColumnFits(n, kids, gap, fallbackMinH: minH != null && minH.isPx ? minH.px : null);
    // Flutter's RenderFlex applies `constraints.minHeight` even with
    // `MainAxisSize.min` (setting `mainAxisFreeSpace = max(0, minH - contentH)`),
    // so an auto-height non-clipping flex column with a definite `min-height`
    // and no growing/auto-margin items lowers directly to `Column` without
    // requiring finite `maxHeight`.
    final canMinHJustify =
        !options.referenceOnly &&
        !tightH &&
        !hasFixedH &&
        (parseLen(n['max-height'])?.keyword ?? 'none') == 'none' &&
        !_clips(n) &&
        !hasGrow &&
        !hasAutoTop &&
        !hasAutoBottom &&
        minH != null &&
        minH.isFixed &&
        !minH.isZero &&
        !_Flex._isSafe(n['justify-content']);
    final startWhy = _startColumnWhy(
      n,
      kids,
      allowJustify: !options.referenceOnly && !hasActiveGrow && !hasActiveAutoTop && !hasActiveAutoBottom,
      tightH: safeFlexH && boundedH,
    );
    bool unshrinkableColKid(Kid k) {
      if (k is Run) return true;
      final kn = k as Node;
      if ((_num(kn['flex-shrink']) ?? 1) == 0) return true;
      if (_leastZero(kn, row: false)) return false;
      // CSS Flexbox §4.5: in a flex column, a non-clipping item with
      // `min-height: auto` has automatic minimum height = min(specified, content),
      // so without an explicit `min-height: 0` or clip it never shrinks below its
      // natural height.
      return (kn['max-height'] ?? 'none') == 'none';
    }

    final canOverflowCol = !options.referenceOnly &&
        !contentTall &&
        !aligned &&
        !canFlexGrow &&
        !canFixedJustify &&
        !canMinHJustify &&
        startWhy != null &&
        !hasGrow &&
        !hasAutoTop &&
        !hasAutoBottom &&
        (safeFlexH || hasFixedH) &&
        !_Flex._isSafe(n['justify-content']) &&
        const {'MainAxisAlignment.start', 'MainAxisAlignment.center', 'MainAxisAlignment.end'}.contains(justify) &&
        kids.every(unshrinkableColKid);
    // CSS Flexbox §9.4: a non-stretched auto-height vertical flex column inside
    // a fixed-height horizontal flex row is sized to its own content height and
    // aligned against the row's cross edge (overflowing upward for `flex-end`,
    // downward for `flex-start`, symmetrically for `center`).
    final String? unstretchedFixedRowAlign = !options.referenceOnly &&
            !contentTall &&
            !aligned &&
            !canFlexGrow &&
            !canFixedJustify &&
            !canMinHJustify &&
            !canOverflowCol &&
            !tightH &&
            !hasGrow &&
            !hasAutoTop &&
            !hasAutoBottom &&
            !_clips(n) &&
            !_isAbs(n) &&
            (_bb(n, 'height', horizontal: false)?.isAuto ?? true) &&
            (parseLen(n['max-height'])?.keyword ?? 'none') == 'none' &&
            n.parent != null &&
            const {'flex', 'inline-flex'}.contains(_display(n.parent!)) &&
            !(n.parent!['flex-direction'] ?? 'row').startsWith('column')
        ? (() {
            final self = _Flex._bare(n['align-self']);
            final eff = (self == null || self == 'auto') ? _Flex._bare(n.parent!['align-items']) : self;
            return switch (eff) {
              'flex-start' || 'start' || 'self-start' => 'Alignment.topCenter',
              'center' => 'Alignment.center',
              'flex-end' || 'end' || 'self-end' => 'Alignment.bottomCenter',
              _ => null,
            };
          })()
        : null;
    final canOverflowUnstretchedRow = unstretchedFixedRowAlign != null;
    if (!contentTall &&
        !aligned &&
        !canFlexGrow &&
        !canFixedJustify &&
        !canMinHJustify &&
        !canOverflowCol &&
        !canOverflowUnstretchedRow) {
      if (startWhy != null) {
        return no(
          'not as tall as its content: ${_tallWhy(n)}${startWhy == 'not in a flex row or a grid' ? '' : ': $startWhy'}',
        );
      }
    }
    if (_baselineAsked(n) && !_columnFirstBaselineNative(n, kids, reverse: reverse)) {
      return no('a baseline asked of it');
    }
    if (_childShares(n)) return no('an item sized by a share');
    if (_columnRtl(n)) return no('right to left');
    final okMinH = !options.referenceOnly &&
        ((justify == 'MainAxisAlignment.start' && !hasGrow && !hasAutoTop && !hasAutoBottom && !_clips(n)) ||
            (safeFlexH && (canFlexGrow || canFixedJustify)) ||
            canMinHJustify ||
            canOverflowCol);
    if (minH != null && !minH.isZero && !minH.isAuto && !okMinH) return no('a least height');
    if ((n['row-gap'] ?? '').contains('%')) return no('a percentage gap');
    final j = n['justify-content'];
    if (canFlexGrow && j != null && !const {'normal', 'flex-start', 'start'}.contains(j)) {
      return no('items justified');
    }
    final hasNegMargin = kids.any(
      (k) =>
          k is Node &&
          ((parseLen(k['margin-top'])?.px ?? 0) < 0 || (parseLen(k['margin-bottom'])?.px ?? 0) < 0),
    );
    // In plain mode, a small negative margin between consecutive items that is
    // fully offset by the column's `row-gap` (`gap + prevMb + mt >= 0`) still
    // produces a non-negative `SizedBox(height: netGap)` in a stock `Column`.
    var hasCompensatedNegMargin = false;
    final netGaps = <double>[];
    if (!options.referenceOnly &&
        hasNegMargin &&
        !reverse &&
        gap > 0 &&
        !(parseLen(n['row-gap'])?.viewport ?? false) &&
        !(n['row-gap'] ?? '').contains('%') &&
        !hasAutoTop &&
        !hasAutoBottom &&
        !hasActiveGrow) {
      var ok = true;
      for (var i = 0; i < kids.length; i++) {
        final k = kids[i];
        final mt = k is Node ? (parseLen(k['margin-top'])?.px ?? 0) : 0.0;
        final mb = k is Node ? (parseLen(k['margin-bottom'])?.px ?? 0) : 0.0;
        if (i == 0 && mt < 0) ok = false;
        if (i == kids.length - 1 && mb < 0) ok = false;
        if (i > 0) {
          final prev = kids[i - 1];
          final prevMb = prev is Node ? (parseLen(prev['margin-bottom'])?.px ?? 0) : 0.0;
          final net = gap + prevMb + mt;
          if (net < -0.01) ok = false;
          netGaps.add(math.max(0.0, net));
        }
      }
      hasCompensatedNegMargin = ok;
    }
    var promoteColStretch = false;
    final overflowGrowNodes = <Node>{};
    final colWidthBounded = !options.referenceOnly && _widthFromAbove(n, forLayout: true);
    for (final k in kids) {
      if (k is! Node) {
        if (options.referenceOnly) return no('a run of text as an item');
        continue;
      }
      final s = _Flex._bare(k['align-self']);
      // Where the column does not stretch, an item's own `normal` or
      // `stretch` does (css-align-3 6.1): a Column aligns all alike. In plain
      // mode, a stretched Column (or bounded-width Column promoted to stretch)
      // can align individual items via Align.
      final ownAlign = stretch
          ? s != null && s != 'auto' && s != 'normal' && s != 'stretch'
          : s != null && s != 'auto';
      final okSelfAlign = !options.referenceOnly &&
          (stretch || colWidthBounded) &&
          !_Flex._isSafe(k['align-self']) &&
          const {'start', 'flex-start', 'center', 'end', 'flex-end'}.contains(s);
      final okSelfStretch = !options.referenceOnly &&
          !stretch &&
          !_Flex._isSafe(k['align-self']) &&
          (s == 'stretch' || s == 'normal') &&
          colWidthBounded;
      if (ownAlign && !okSelfAlign && !okSelfStretch) return no('an item aligned on its own');
      if (!stretch && ownAlign && okSelfAlign) promoteColStretch = true;
      final grow = _num(k['flex-grow']) ?? 0;
      final b = parseLen(k['flex-basis']);
      final zeroBasis = b != null && b.keyword == null && b.px == 0 && (b.share ?? 0) == 0 && !b.viewport;
      // Under CSS Flexbox §9.7 & §7.2.3, an unconstrained auto-height column
      // has zero free space, and a percentage `flex-basis` (e.g. `flex: 1` ->
      // `0%`) resolves to `content` against an indefinite height, so
      // `flex-grow > 0` distributes 0px.
      final pctZeroBasis = !options.referenceOnly &&
          b != null &&
          b.share != null &&
          b.px == 0 &&
          !b.viewport &&
          (_bb(k, 'height', horizontal: false)?.isAuto ?? true);
      final inertGrow = grow > 0 && noFreeSpaceGrow && (b == null || b.isAuto || pctZeroBasis);
      final activeGrowCount = kids.where((c) => c is Node && (_num(c['flex-grow']) ?? 0) > 0).length;
      if (grow > 0 && !inertGrow) {
        final emptySpacer = k.kids.every((c) => c is Run && c.text.trim().isEmpty) && (_padding(k) + _border(k)).v == 0;
        final stretchedSingleGrow = !options.referenceOnly &&
            activeGrowCount == 1 &&
            _stretchedFlow(n, flex: true);
        bool inflexiblePreceding(Kid s) {
          if (s is! Node) return true;
          if ((_num(s['flex-shrink']) ?? 1) == 0) return true;
          final sh = _bb(s, 'height', horizontal: false);
          final smh = parseLen(s['min-height']);
          return sh != null && sh.isPx && smh != null && smh.isPx && smh.px >= sh.px - 0.01;
        }

        final lastClippingOverflowGrow = !options.referenceOnly &&
            !reverse &&
            safeFlexH &&
            boundedH &&
            _clips(n) &&
            activeGrowCount == 1 &&
            identical(k, kids.last) &&
            !_scrollsOn(k, 'y') &&
            kids.take(kids.length - 1).every(inflexiblePreceding) &&
            _fixedColumnFits(n, kids, gap, skipGrowing: true);
        final okGrowMin =
            _leastZero(k, row: false) ||
            (!options.referenceOnly &&
                !k.hasRepeat &&
                (stretchedSingleGrow ||
                    _fixedColumnFits(n, kids, gap, skipGrowing: emptySpacer) ||
                    lastClippingOverflowGrow));
        if (options.referenceOnly || !safeFlexH || !okGrowMin) return no('an item that grows');
        if (lastClippingOverflowGrow &&
            !_leastZero(k, row: false) &&
            !stretchedSingleGrow &&
            !_fixedColumnFits(n, kids, gap, skipGrowing: emptySpacer)) {
          overflowGrowNodes.add(k);
        }
        if (grow != grow.roundToDouble() && options.referenceOnly) {
          return no('a fractional flex-grow');
        }
        // An Align wrapper around a fixed-width growing child would loosen its
        // tight height from Expanded, unless its width matches the parent's.
        final kw = parseLen(k['width']);
        final kMaxW = parseLen(k['max-width']);
        final pW = identical(n, page.root) ? null : _bb(n, 'width', horizontal: true);
        final pRoomW = pW != null && pW.isPx ? pW.px - (_padding(n) + _border(n)).h : null;
        final matchesParentW = kw != null && kw.isPx && pRoomW != null && (kw.px - pRoomW).abs() <= 0.01;
        if ((kMaxW != null && kMaxW.isFixed) ||
            (kw != null && kw.isFixed && !matchesParentW && !_isFullWidthShare(k))) {
          return no('an item that grows');
        }
      }
      if (b != null && !b.isAuto && !(grow > 0 && (inertGrow || zeroBasis))) return no('an item with a stated basis');
      for (final side in ['top', 'bottom']) {
        final m = parseLen(k['margin-$side']);
        if (m != null && m.isAuto && !options.referenceOnly && !reverse && (noFreeSpaceGrow || (safeFlexH && !hasActiveGrow))) {
          continue;
        }
        if (m != null && m.keyword == null && m.share == null && m.px < 0 && hasCompensatedNegMargin) {
          continue;
        }
        if (m != null && (m.keyword != null || m.share != null || m.px < 0)) {
          return no('an item with an auto, percentage or negative margin');
        }
      }
      if (_plainBlockWhy(
            k,
            0,
            0,
            flex: true,
            hasNegMargin: hasNegMargin,
            growsTightH: !options.referenceOnly && safeFlexH && grow > 0 && !inertGrow,
            allowAutoCenter: stretch || promoteColStretch,
          )
          case final why?) {
        return no(why);
      }
      // Auto side margins take a flex item's free space (8.1), which a
      // Column does not give where it does not stretch.
      if (!stretch && !okSelfStretch && _centredMax(k)) return no('an item centred by its margins');
      // A fit-content width is never under the least content width
      // (css-sizing-3 5.1), which an IntrinsicWidth under the column's room
      // would cut: a line of rigid items is that wide. Block flow only, or
      // fixed/inline-level/non-wrapping column or short flex items in plain mode.
      final kd = _display(k);
      final okUnstretched =
          const {'block', 'flow-root', 'list-item'}.contains(kd) ||
          (!options.referenceOnly &&
              (k['flex-wrap'] ?? 'nowrap') == 'nowrap' &&
              (const {'inline-block', 'inline-flex', 'inline-grid'}.contains(kd) ||
                  _isFullWidthShare(k) ||
                  (_bb(k, 'width', horizontal: true)?.isFixed ?? false) ||
                  (kd == 'flex' &&
                      (_columnFlex(k) ||
                          _shortRigid(k) ||
                          _estimatedRigidFit(
                            k,
                            [
                              for (final ck in _inFlow(k))
                                if (ck is Node || (ck as Run).text.trim().isNotEmpty) ck,
                            ],
                            _gap(k['column-gap']),
                            maxLimit: 320.0,
                          )))));
      if (((!stretch && !okSelfStretch) || okSelfAlign) && !okUnstretched) {
        return no('an item that may be wider than the column');
      }
    }
    final activeGrowPairs = [
      for (final k in kids)
        if (k is Node && (_num(k['flex-grow']) ?? 0) > 0 && !noFreeSpaceGrow && safeFlexH)
          (k, _num(k['flex-grow'])!),
    ];
    final totalActiveGrow = activeGrowPairs.fold<double>(0.0, (acc, e) => acc + e.$2);
    if (activeGrowPairs.isNotEmpty && totalActiveGrow < 1.0 - 1e-4) {
      return no('partial flex-grow sum < 1');
    }
    final colGrowFlex = activeGrowPairs.isEmpty ? const <Node, int>{} : _Flex._rationalFlexWeights(activeGrowPairs);
    if (colGrowFlex == null) return no('a fractional flex-grow');
    stats.plainFlows++;
    final children = <X>[];
    // CSS Flexbox §8.1: `row-gap` sits only between adjacent flex items, never
    // between an item and an auto-margin `Spacer`. Flutter's `Column(spacing:)`
    // adds spacing on both sides of `Spacer()`, inflating the minimum height by
    // an extra `gap`, so emit explicit `SizedBox(height:)` gaps between items
    // whenever any item carries `margin-top/bottom: auto`.
    final explicitGap =
        !options.referenceOnly &&
        (hasCompensatedNegMargin || ((hasAutoTop || hasAutoBottom) && (gapX != null || gap != 0)));
    for (var i = 0; i < kids.length; i++) {
      final k = kids[i];
      if (explicitGap && i > 0) {
        if (hasCompensatedNegMargin) {
          final g = netGaps[i - 1];
          if (g > 0.01) children.add(Call('SizedBox', named: {'height': nx(g)}));
        } else {
          children.add(Call('SizedBox', named: {'height': gapX ?? nx(gap)}));
        }
      }
      if (k is Run) {
        children.add(_text(n, [k]));
        continue;
      }
      final kn = k as Node;
      final grow = _num(kn['flex-grow']) ?? 0;
      final autoTop = !options.referenceOnly && safeFlexH && !hasActiveGrow && !noFreeSpaceGrow && kn['margin-top'] == 'auto';
      final autoBottom = !options.referenceOnly && safeFlexH && !hasActiveGrow && !noFreeSpaceGrow && kn['margin-bottom'] == 'auto';
      if (autoTop) children.add(Call('Spacer'));
      final mt = (autoTop || (noFreeSpaceGrow && kn['margin-top'] == 'auto') || (hasCompensatedNegMargin && i > 0))
          ? 0.0
          : _pxOf(kn, 'margin-top');
      final mb = (autoBottom || (noFreeSpaceGrow && kn['margin-bottom'] == 'auto') || (hasCompensatedNegMargin && i < kids.length - 1))
          ? 0.0
          : _pxOf(kn, 'margin-bottom');
      final fullShare = _isFullWidthShare(kn);
      final growsTightH = !options.referenceOnly && safeFlexH && grow > 0 && !noFreeSpaceGrow;
      final s = _Flex._bare(kn['align-self']);
      final autoCenterAutoW = !options.referenceOnly &&
          (stretch || promoteColStretch) &&
          kn['margin-left'] == 'auto' &&
          kn['margin-right'] == 'auto' &&
          (_bb(kn, 'width', horizontal: true)?.isAuto ?? true) &&
          ((_bb(kn, 'max-width', horizontal: true)?.keyword ?? 'none') == 'none') &&
          !(kn.tag == 'svg' && _svgAttrSize(kn, attrsOnly: true).$1 != null);
      final customSelfAlign = !options.referenceOnly &&
          (stretch || promoteColStretch) &&
          const {'start', 'flex-start', 'center', 'end', 'flex-end'}.contains(s);
      final customSelfStretch = !options.referenceOnly && !stretch && (s == 'stretch' || s == 'normal');
      X item;
      final colAl = switch (align) {
        'CrossAxisAlignment.center' => 'Alignment.topCenter',
        'CrossAxisAlignment.end' => 'Alignment.topRight',
        _ => 'Alignment.topLeft',
      };
      if (autoCenterAutoW) {
        X fit = _fitChild(kn, top: mt, bottom: mb);
        if (growsTightH) fit = Call('SizedBox', named: {'height': const Lit('double.infinity'), 'child': fit});
        item = Call('Align', named: {'alignment': const Lit('Alignment.topCenter'), 'child': fit});
      } else if (customSelfAlign) {
        final al = switch (s) {
          'center' => 'Alignment.topCenter',
          'end' || 'flex-end' => 'Alignment.topRight',
          _ => 'Alignment.topLeft',
        };
        if (!options.referenceOnly && fullShare) {
          item = _plainChild(kn, mt, mb, tightH: growsTightH, defaultAlign: al);
        } else {
          X fit = _fitChild(kn, top: mt, bottom: mb);
          if (growsTightH) fit = Call('SizedBox', named: {'height': const Lit('double.infinity'), 'child': fit});
          item = Call('Align', named: {'alignment': Lit(al), 'child': fit});
        }
      } else if (promoteColStretch && !customSelfStretch && !fullShare) {
        X fit = _fitChild(kn, top: mt, bottom: mb);
        if (growsTightH) fit = Call('SizedBox', named: {'height': const Lit('double.infinity'), 'child': fit});
        item = Call('Align', named: {'alignment': Lit(colAl), 'child': fit});
      } else if (promoteColStretch && (customSelfStretch || fullShare)) {
        item = _plainChild(kn, mt, mb, tightH: growsTightH, defaultAlign: customSelfStretch ? 'Alignment.topLeft' : colAl);
      } else if (customSelfStretch || (!options.referenceOnly && !stretch && fullShare)) {
        item = Call(
          'SizedBox',
          named: {
            'width': const Lit('double.infinity'),
            'child': _plainChild(kn, mt, mb, tightH: growsTightH, defaultAlign: customSelfStretch ? 'Alignment.topLeft' : colAl),
          },
        );
      } else {
        item = stretch ? _plainChild(kn, mt, mb, tightH: growsTightH) : _fitChild(kn, top: mt, bottom: mb);
      }
      if (growsTightH) {
        final f = colGrowFlex[kn] ?? grow.round();
        final overflowChild = overflowGrowNodes.contains(kn)
            ? Call(
                'OverflowBox',
                named: {
                  'alignment': const Lit('Alignment.topLeft'),
                  'maxHeight': const Lit('double.infinity'),
                  'fit': const Lit('.deferToChild'),
                  'child': item,
                },
              )
            : item;
        item = Call('Expanded', named: {'flex': f == 1 ? null : Lit('$f'), 'child': overflowChild});
      }
      children.add(_wrapSlotLoop(kn, item));
      if (autoBottom) children.add(Call('Spacer'));
    }
    final singleMatchesH = !options.referenceOnly &&
        tightH &&
        kids.length == 1 &&
        kids.single is Node &&
        () {
          final kn = kids.single as Node;
          final nh = _bb(n, 'height', horizontal: false);
          final kh = _bb(kn, 'height', horizontal: false);
          if (nh == null || !nh.isPx || kh == null || !kh.isPx) return false;
          final nRoomH = nh.px - (_padding(n) + _border(n)).v;
          return (kh.px - nRoomH).abs() <= 0.01 && _pxOf(kn, 'margin-top') == 0 && _pxOf(kn, 'margin-bottom') == 0;
        }();
    final inUnstretchedRowFlex = !options.referenceOnly &&
        !tightH &&
        n.parent != null &&
        const {'flex', 'inline-flex'}.contains(_display(n.parent!)) &&
        !(n.parent!['flex-direction'] ?? 'row').startsWith('column') &&
        (() {
          final self = _Flex._bare(n['align-self']);
          final eff = (self == null || self == 'auto') ? _Flex._bare(n.parent!['align-items']) : self;
          return const {'flex-start', 'start', 'center', 'flex-end', 'end', 'self-start', 'self-end'}.contains(eff);
        })();
    if (!options.referenceOnly &&
        !reverse &&
        children.length == 1 &&
        children.single is! ForX &&
        stretch &&
        !aligned &&
        !inUnstretchedRowFlex &&
        justify == 'MainAxisAlignment.start' &&
        ((!tightH && _contentTall(n, flex: true)) || singleMatchesH)) {
      return children.single;
    }
    X col = Call(
      'Column',
      named: {
        // Not stretched, it is as tall as its items, in more room.
        'mainAxisSize': (aligned || shrinkWrapH || canMinHJustify || canOverflowCol || canOverflowUnstretchedRow || inUnstretchedRowFlex)
            ? const Lit('MainAxisSize.min')
            : null,
        'mainAxisAlignment': (justify == 'MainAxisAlignment.start' || aligned || canOverflowCol) ? null : Lit(justify),
        'crossAxisAlignment': Lit(promoteColStretch ? 'CrossAxisAlignment.stretch' : align),
        'verticalDirection': reverse ? const Lit('VerticalDirection.up') : null,
        'spacing': explicitGap ? null : (gapX ?? (gap == 0 ? null : nx(gap))),
        'children': ListX(children, flexOrder: _flexOrderFor(n, children.length)),
      },
    );
    if (canOverflowCol || canOverflowUnstretchedRow) {
      final vAl = canOverflowCol
          ? switch (justify) {
              'MainAxisAlignment.center' => 'Alignment.centerLeft',
              'MainAxisAlignment.end' => reverse ? 'Alignment.topLeft' : 'Alignment.bottomLeft',
              _ => reverse ? 'Alignment.bottomLeft' : 'Alignment.topLeft',
            }
          : unstretchedFixedRowAlign!;
      col = Call(
        'OverflowBox',
        named: {
          'alignment': Lit(vAl),
          'minHeight': const Lit('0'),
          'maxHeight': const Lit('double.infinity'),
          'fit': const Lit('.deferToChild'),
          'child': col,
        },
      );
    }
    return col;
  }

  static const _columnAligns = {'CrossAxisAlignment.start', 'CrossAxisAlignment.center', 'CrossAxisAlignment.end'};

  /// Conservative upper-bound height estimate for [k] when checking whether a
  /// fixed-height flex column fits inside its definite height without overflow.
  double? _estColumnItemHeight(Node k, {int depth = 0, double availW = 340.0}) {
    if (depth > 10) return null;
    final ch = _bb(k, 'height', horizontal: false);
    if (ch != null && ch.isPx) return ch.px;
    if (ch != null && !ch.isAuto) return null;
    final boxAr = Emitter._aspectRatio(k['aspect-ratio'])?.$2;
    if (boxAr != null && boxAr > 0 && k.tag != 'img' && k.tag != 'svg') {
      final kw = _bb(k, 'width', horizontal: true);
      final wPx = kw != null && kw.isPx ? kw.px : availW;
      if (wPx > 0) return wPx / boxAr;
    }
    if (k.tag == 'svg') {
      final sh = _svgSize(k).$2;
      return sh > 0 ? sh + (_padding(k) + _border(k)).v : null;
    }
    if (k.tag == 'img') {
      final kw = _bb(k, 'width', horizontal: true);
      final ar = Emitter._aspectRatio(k['aspect-ratio'])?.$2 ?? _natural[k]?.$3;
      if (kw != null && kw.isPx && ar != null && ar > 0) {
        return kw.px / ar + (_padding(k) + _border(k)).v;
      }
      return null;
    }
    final kw = _bb(k, 'width', horizontal: true);
    final boxW = kw != null && kw.isPx ? kw.px : availW;
    final innerW = math.max(120.0, boxW - (_padding(k) + _border(k)).h);
    final th = _textHigh(k);
    if (th != null) {
      final txt = Emitter._textOf(k).trim();
      if (_unbreakable(k) || txt.length <= 24) return th;
      final t = k.text ?? _inheritedText(k);
      final fs = px(t['font-size']) ?? 14;
      final lh = _lineHeightPx(t);
      final lines = ((txt.length * fs * 0.56) / innerW).ceil().clamp(1, 24);
      return lines * lh + (_padding(k) + _border(k)).v;
    }
    final d = _display(k);
    final frameV = (_padding(k) + _border(k)).v;
    final flowKids = [
      for (final c in _inFlow(k))
        if (c is Node || (c as Run).text.trim().isNotEmpty) c,
    ];
    if (flowKids.isEmpty) return frameV;
    // Inline-only block (e.g. `<p>About <span>$264</span> free until payday.</p>`):
    // all children share one inline formatting context rather than stacking vertically.
    if (flowKids.every((c) => c is Run || (_display(c as Node) == 'inline' && _inFlow(c).every((gc) => gc is Run)))) {
      final txt = Emitter._textOf(k).trim();
      final t = k.text ?? _inheritedText(k);
      var fs = px(t['font-size']) ?? 14;
      var lh = _lineHeightPx(t);
      for (final c in flowKids) {
        if (c is Node) {
          final ct = c.text ?? _inheritedText(c);
          fs = math.max(fs, px(ct['font-size']) ?? fs);
          lh = math.max(lh, _lineHeightPx(ct));
        }
      }
      if (_unbreakable(k) || txt.length <= 24) return lh + frameV;
      final lines = ((txt.length * fs * 0.56) / innerW).ceil().clamp(1, 24);
      return lines * lh + frameV;
    }
    double estRunH(Node host, String raw, double w) {
      final txt = raw.trim();
      final t = host.text ?? _inheritedText(host);
      final lh = _lineHeightPx(t);
      if (_unbreakable(host) || txt.length <= 24) return lh;
      final fs = px(t['font-size']) ?? 14;
      final lines = ((txt.length * fs * 0.56) / math.max(120.0, w)).ceil().clamp(1, 24);
      return lines * lh;
    }

    if ((d == 'flex' || d == 'inline-flex') && !(k['flex-direction'] ?? 'row').startsWith('column')) {
      if ((k['flex-wrap'] ?? 'nowrap') != 'nowrap') return null;
      var maxH = 0.0;
      var fixedSibW = _gap(k['column-gap']) * math.max(0, flowKids.length - 1);
      var flexCount = 0;
      for (final c in flowKids) {
        if (c is Node) {
          final cw = _bb(c, 'width', horizontal: true);
          if (cw != null && cw.isPx) {
            fixedSibW += cw.px + _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
            continue;
          }
          if (c.tag == 'svg') {
            final sw = _svgSize(c).$1;
            if (sw > 0) {
              fixedSibW += sw + _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
              continue;
            }
          }
        }
        flexCount++;
      }
      final slotW = math.max(120.0, (innerW - fixedSibW) / math.max(1, flexCount));
      for (final c in flowKids) {
        if (c is Run) {
          maxH = math.max(maxH, estRunH(k, c.text, slotW));
        } else {
          final cn = c as Node;
          final h = _estColumnItemHeight(cn, depth: depth + 1, availW: slotW);
          if (h == null) return null;
          maxH = math.max(maxH, h + _pxOf(cn, 'margin-top') + _pxOf(cn, 'margin-bottom'));
        }
      }
      return maxH + frameV;
    }
    if (d == 'grid' || d == 'inline-grid') {
      final tracks = _Grid._plainGridTracks(k['grid-template-columns'], allowSingle: true);
      final cols = tracks?.length ?? 1;
      if (flowKids.every((c) => c is Node && (c['grid-row-start'] ?? 'auto') == 'auto' && (c['grid-column-start'] ?? 'auto') == 'auto')) {
        final rowGap = _gap(k['row-gap']);
        final slotW = math.max(120.0, (innerW - _gap(k['column-gap']) * math.max(0, cols - 1)) / cols);
        var sumH = 0.0;
        var rowCount = 0;
        for (var i = 0; i < flowKids.length; i += cols) {
          var rowMax = 0.0;
          for (var j = i; j < math.min(flowKids.length, i + cols); j++) {
            final cn = flowKids[j] as Node;
            final h = _estColumnItemHeight(cn, depth: depth + 1, availW: slotW);
            if (h == null) return null;
            rowMax = math.max(rowMax, h + _pxOf(cn, 'margin-top') + _pxOf(cn, 'margin-bottom'));
          }
          sumH += rowMax;
          rowCount++;
        }
        return sumH + rowGap * math.max(0, rowCount - 1) + frameV;
      }
    }
    if (const {'block', 'flow-root', 'list-item', 'inline-block'}.contains(d) || _columnFlex(k)) {
      if (_columnFlex(k) && (k['flex-wrap'] ?? 'nowrap') != 'nowrap') return null;
      if (_floatsIn(k)) return null;
      final rowGap = _columnFlex(k) ? _gap(k['row-gap']) : 0.0;
      var sumH = rowGap * math.max(0, flowKids.length - 1);
      for (final c in flowKids) {
        if (c is Run) {
          sumH += estRunH(k, c.text, innerW);
        } else {
          final cn = c as Node;
          final childW = math.max(120.0, innerW - _pxOf(cn, 'margin-left') - _pxOf(cn, 'margin-right'));
          final h = _estColumnItemHeight(cn, depth: depth + 1, availW: childW);
          if (h == null) return null;
          sumH += h + _pxOf(cn, 'margin-top') + _pxOf(cn, 'margin-bottom');
        }
      }
      return sumH + frameV;
    }
    return null;
  }

  /// Conservative check that every item in a fixed-height flex column fits
  /// within the container's inner height so `Column` cannot overflow.
  bool _fixedColumnFits(Node n, List<Kid> kids, double gap, {double? fallbackMinH, bool skipGrowing = false}) {
    final boxH = _bb(n, 'height', horizontal: false);
    final double totalH;
    if (boxH != null && boxH.isPx) {
      totalH = boxH.px;
    } else if (boxH != null && boxH.isFixed && boxH.viewport && boxH.vh > 0 && boxH.vw == 0) {
      // Conservative mobile viewport height so `height: 100vh` app shells with
      // growing content keep native `Column`.
      totalH = boxH.px + boxH.vh * 667.0;
    } else if (fallbackMinH != null && fallbackMinH > 0) {
      totalH = fallbackMinH;
    } else {
      return false;
    }
    final roomH = totalH - (_padding(n) + _border(n)).v;
    final boxW = _bb(n, 'width', horizontal: true);
    final innerW = math.max(160.0, (boxW != null && boxW.isPx ? boxW.px : 360.0) - (_padding(n) + _border(n)).h);
    var estH = gap * (kids.length - 1);
    var allExplicitPx = true;
    for (final k in kids) {
      if (k is Run) {
        final t = n.text ?? _inheritedText(n);
        final txt = k.text.trim();
        final lh = _lineHeightPx(t);
        allExplicitPx = false;
        if (_unbreakable(n) || txt.length <= 24) {
          estH += lh;
        } else {
          final fs = px(t['font-size']) ?? 14;
          final lines = ((txt.length * fs * 0.56) / innerW).ceil().clamp(1, 24);
          estH += lines * lh;
        }
        continue;
      }
      final kn = k as Node;
      if (skipGrowing && (_num(kn['flex-grow']) ?? 0) > 0) {
        // A flex-grow spacer or zero-min-height growing item shrinks to 0 when
        // non-growing siblings fill the fixed height; a non-zero min-height or
        // unshrinkable growing item still contributes its minimum height.
        final mh = _bb(kn, 'min-height', horizontal: false);
        if (mh != null && mh.isPx) estH += mh.px;
        estH += _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom');
        continue;
      }
      final ch = _bb(kn, 'height', horizontal: false);
      final double? hPx;
      if (ch != null && ch.isPx) {
        hPx = ch.px;
        if ((ch.px - ch.px.roundToDouble()).abs() > 1e-4) allExplicitPx = false;
      } else if (_textHigh(kn) case final th? when _unbreakable(kn)) {
        // Text height is computed at runtime in float32 by Skia/LineBox and can
        // exceed CSS double height by ~1e-5 px, overflowing a tight Column.
        allExplicitPx = false;
        hPx = th;
      } else {
        allExplicitPx = false;
        final childW = math.max(120.0, innerW - _pxOf(kn, 'margin-left') - _pxOf(kn, 'margin-right'));
        hPx = _estColumnItemHeight(kn, availW: childW);
      }
      if (hPx == null) return false;
      estH += hPx + _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom');
    }
    if ((roomH - roomH.roundToDouble()).abs() > 1e-4) allExplicitPx = false;
    return estH <= roomH + (allExplicitPx ? 0.0 : -4.0);
  }

  /// An item of a column that does not stretch it: as wide as its content
  /// allows, its fit-content width (css-flexbox-1 9.4, css-sizing-3 5.1),
  /// in its margins.
  X _fitChild(Node k, {double? top, double? bottom}) {
    X child = _box(k, const Ctx(Parent.column, tightW: true));
    if (options.referenceOnly || !_contentWide(child)) {
      child = !options.referenceOnly && !_unbreakable(k) && _needsTrueMinIntrinsicWidth(k)
          ? _shrinkWidth(child)
          : Call('IntrinsicWidth', named: {'child': child});
    }
    final m = _marginEdges(k, top: top, bottom: bottom);
    if (!m.isZero) {
      child = Call(
        'Padding',
        named: {
          'padding': _insets(m, prop: 'margin', of: k),
          'child': child,
        },
      );
    }
    return child;
  }

  /// Why [n], a flex column in a flex row, grid, or growing flex column slot
  /// that may make it taller than its content, does not lay its items out as a
  /// `Column` does, or null where it does: it states no height of its own, no
  /// item grows and they start at its top, so the room it has past them is left
  /// empty below them (css-flexbox-1 9.7, 9.5). Its items are never pressed
  /// shorter than their content, the least an item takes (4.5).
  String? _startColumnWhy(Node n, List<Kid> kids, {bool allowJustify = false, bool tightH = false}) {
    final p = n.parent;
    if (p == null || identical(n, page.root)) return 'the page root';
    final pd = _display(p);
    final inRow = (pd == 'flex' || pd == 'inline-flex') && !(p['flex-direction'] ?? 'row').startsWith('column');
    final growingInCol = !options.referenceOnly &&
        _columnFlex(p) &&
        (_num(n['flex-grow']) ?? 0) > 0 &&
        !_clips(n) &&
        (parseLen(n['min-height'])?.isAuto ?? true);
    if (!inRow && !growingInCol && pd != 'grid' && pd != 'inline-grid') return 'not in a flex row or a grid';
    if (_display(n) != 'flex' || !_blockInFlowItem(n)) return 'out of the flow';
    // Only a stretched item is given its line's (or area's) height; one the
    // parent aligns otherwise is as tall as its content, which a Column
    // given that room would not be.
    if (!growingInCol) {
      final self = n['align-self'];
      final along = self == null || self == 'auto' ? (p['align-items'] ?? 'normal') : self;
      if (along != 'normal' && along != 'stretch') return 'not stretched';
    }
    if (n['margin-top'] == 'auto' || n['margin-bottom'] == 'auto') return 'an auto margin';
    if (n['aspect-ratio'] != null && n['aspect-ratio'] != 'auto') return 'a ratio';
    final h = _bb(n, 'height', horizontal: false);
    if (h != null && !h.isAuto) return 'a stated height';
    final mh = parseLen(n['max-height']);
    if (mh != null && mh.keyword != 'none') return 'a greatest height';
    final j = n['justify-content'];
    if ((!allowJustify || (growingInCol && !tightH)) && j != null && !const {'normal', 'flex-start', 'start'}.contains(j)) {
      return 'items justified';
    }
    if (allowJustify && j != null && _Flex._isSafe(j)) return 'items justified';
    if (!kids.every((k) => k is! Node || (_num(k['flex-grow']) ?? 0) == 0)) return 'an item that grows';
    return null;
  }

  /// Whether [n], a block container that is a flex row's or a grid's item,
  /// is stretched to a height its content fits in: the parent gives it its
  /// line's or area's height, which is no less than its content's -- a grid
  /// row sized by its items (css-grid-1 12.5), or the line of a flex row
  /// that is as tall as its content ([_contentTall]), so as tall as its
  /// tallest item (css-flexbox-1 9.4). The content starts at its top and
  /// the room past it stays empty, as in a `Column`.
  bool _stretchedFlow(Node n, {bool flex = false, bool grid = false}) {
    final p = n.parent;
    if (p == null || identical(n, page.root)) return false;
    final shapes = flex
        ? const {'flex'}
        : grid
        ? const {'grid'}
        : const {'block', 'flow-root', 'list-item'};
    if (!shapes.contains(_display(n))) return false;
    if (!_blockInFlowItem(n) || _inClosedDetails(n)) return false;
    final self = n['align-self'];
    final along = self == null || self == 'auto' ? (p['align-items'] ?? 'normal') : self;
    if (along != 'normal' && along != 'stretch') return false;
    if (n['margin-top'] == 'auto' || n['margin-bottom'] == 'auto') return false;
    if (n['aspect-ratio'] != null && n['aspect-ratio'] != 'auto') return false;
    final h = _bb(n, 'height', horizontal: false);
    if (h != null && !h.isAuto) return false;
    final mh = parseLen(n['max-height']);
    if (mh != null && mh.keyword != 'none') return false;
    final ac = n['align-content'];
    if (ac != null && ac != 'normal' && ac != 'start' && ac != 'flex-start') return false;
    return _roomFits(p);
  }

  /// Whether [p], a grid or a flex row, gives each item a height its
  /// content fits in: a grid whose rows are sized by their items (css-grid-1
  /// 12.5), or a flex row that wraps or is as tall as its content, whose
  /// line is as tall as its tallest item (css-flexbox-1 9.4).
  bool _roomFits(Node p) {
    final pd = _display(p);
    if (pd == 'grid' || pd == 'inline-grid') {
      bool sized(String? v) =>
          v == null ||
          v == 'none' ||
          v.split(RegExp(r'\s+')).every((t) => const {'auto', 'min-content', 'max-content', ''}.contains(t));
      return sized(p['grid-template-rows']) && sized(p['grid-auto-rows']);
    }
    if (pd != 'flex' && pd != 'inline-flex') return false;
    if ((p['flex-direction'] ?? 'row').startsWith('column')) return false;
    final pmh = parseLen(p['max-height']);
    if (pmh != null && pmh.keyword != 'none') return false;
    // CSS Flexbox §4.5: a flex row with auto height and max-height: none never
    // shrinks shorter than its items' cross-axis height unless it scrolls
    // vertically or is itself compressed by a fixed-height ancestor.
    final gp = p.parent;
    final uncompressedClip = _clips(p) &&
        !_scrollsOn(p, 'y') &&
        gp != null &&
        (const {'block', 'flow-root', 'list-item'}.contains(_display(gp)) ||
            (_columnFlex(gp) && ((_num(p['flex-shrink']) ?? 1) == 0 || _contentTall(gp, flex: true))));
    final autoHeightRow = !options.referenceOnly &&
        (_bb(p, 'height', horizontal: false)?.isAuto ?? true) &&
        (!_clips(p) || uncompressedClip) &&
        !(parseLen(p['min-height'])?.isZero ?? false) &&
        (!_isAbs(p) || (p['top'] ?? 'auto') == 'auto' || (p['bottom'] ?? 'auto') == 'auto');
    return p['flex-wrap'] == 'wrap' ||
        _contentTall(p, flex: true) ||
        autoHeightRow ||
        (!options.referenceOnly && (_stretchedFlow(p, flex: true) || _alignedItem(p)));
  }

  /// Whether [n], an item of a grid or a flex row ([_roomFits]) that aligns
  /// it at its start, centre or end rather than stretching it, is as tall
  /// as its content: its height is `auto`, which there is its fit-content
  /// height (css-align-3 6.1, css-flexbox-1 9.4), placed in its row or line.
  bool _alignedItem(Node n) {
    final p = n.parent;
    if (p == null || identical(n, page.root)) return false;
    if (!_blockInFlowItem(n) || _inClosedDetails(n)) return false;
    final self = n['align-self'];
    final along = self == null || self == 'auto' ? (p['align-items'] ?? 'normal') : self;
    if (!const {
      'start',
      'end',
      'center',
      'flex-start',
      'flex-end',
      'self-start',
      'self-end',
      'baseline',
      'first baseline',
      'last baseline',
    }.contains(along)) {
      return false;
    }
    if (n['aspect-ratio'] != null && n['aspect-ratio'] != 'auto') return false;
    final h = _bb(n, 'height', horizontal: false);
    if (h != null && !h.isAuto) return false;
    final mh = parseLen(n['max-height']);
    if (mh != null && mh.keyword != 'none') return false;
    if (_roomFits(p)) return true;
    // A fixed-height flex row still fits a non-stretched auto-height flex
    // column or block flow whose conservative child heights + gaps fit inside
    // the row's inner height without clipping or overflowing.
    final nd = _display(n);
    if (!options.referenceOnly && (_columnFlex(n) || const {'block', 'flow-root', 'list-item'}.contains(nd))) {
      final pd = _display(p);
      double? resolveFixedH(Node x) {
        var cur = x;
        var inset = 0.0;
        for (var d = 0; d < 4; d++) {
          final h = _bb(cur, 'height', horizontal: false);
          if (h != null && h.isPx) return h.px - inset;
          if (!_isFullHeightShare(cur)) return null;
          final par = _boxParent(cur);
          if (par == null) return null;
          inset += (_padding(par) + _border(par)).v + _pxOf(cur, 'margin-top') + _pxOf(cur, 'margin-bottom');
          cur = par;
        }
        return null;
      }

      final pBoxHPx = resolveFixedH(p);
      if ((pd == 'flex' || pd == 'inline-flex') &&
          !(p['flex-direction'] ?? 'row').startsWith('column') &&
          pBoxHPx != null &&
          (parseLen(p['max-height'])?.keyword ?? 'none') == 'none') {
        final roomH = pBoxHPx - (_padding(p) + _border(p)).v - (_padding(n) + _border(n)).v - _pxOf(n, 'margin-top') - _pxOf(n, 'margin-bottom');
        final kids = [
          for (final k in _inFlow(n))
            if (k is Node || (k as Run).text.trim().isNotEmpty) k,
        ];
        final rowGap = _columnFlex(n) ? _gap(n['row-gap']) : 0.0;
        var estH = rowGap * math.max(0, kids.length - 1);
        var ok = kids.isNotEmpty && roomH > 0;
        for (final k in kids) {
          if (!ok) break;
          if (k is! Node) {
            final lh = _textHigh(n);
            if (lh == null) {
              ok = false;
              break;
            }
            estH += lh;
            continue;
          }
          final ch = _bb(k, 'height', horizontal: false);
          final hPx = ch != null && ch.isPx ? ch.px : _estColumnItemHeight(k);
          if (hPx == null) {
            ok = false;
            break;
          }
          estH += hPx + _pxOf(k, 'margin-top') + _pxOf(k, 'margin-bottom');
        }
        final tightPad = kids.every(
          (k) =>
              k is Node &&
              ((_bb(k, 'height', horizontal: false)?.isPx ?? false) ||
                  (Emitter._textOf(k).trim().length <= 12 && _textHigh(k) != null)),
        );
        if (ok && estH + (tightPad ? 0.0 : 2.0) <= roomH) return true;
      }
    }
    return false;
  }

  /// Whether [n] is an item in its parent's flow: not out of it, not stuck.
  bool _blockInFlowItem(Node n) => !const {'absolute', 'fixed', 'sticky'}.contains(n['position']);

  /// A block box of a plain column: a `Center` over its greatest width
  /// where its side margins are `auto`, its margins a `Padding`.
  X _plainChild(Node k, double top, double bottom, {bool tightH = false, String defaultAlign = 'Alignment.topLeft'}) {
    if (_bandCaches == null) return _buildPlainChild(k, top, bottom, tightH: tightH, defaultAlign: defaultAlign);
    return _cachedBox(
      k,
      (top, bottom, tightH, defaultAlign, _useNode?.id),
      () => _buildPlainChild(k, top, bottom, tightH: tightH, defaultAlign: defaultAlign),
    );
  }

  X _buildPlainChild(
    Node k,
    double top,
    double bottom, {
    bool forceFillW = false,
    bool tightH = false,
    String defaultAlign = 'Alignment.topLeft',
  }) {
    final boundedMax = _centredBoundedMax(k);
    final centred = boundedMax != null || _centredMax(k);
    final w = parseLen(k['width']), maxW = parseLen(k['max-width']);
    final fullShare = w != null && w.share == 1 && w.px == 0 && !w.viewport;
    final pctShare = !options.referenceOnly && w != null && w.share != null && w.share! > 0 && w.share! < 1 && w.px == 0 && !w.viewport;
    final legendFit = _isRenderedLegend(k) && (w == null || w.isAuto);
    final fitW =
        legendFit ||
        (!options.referenceOnly && w != null && (w.keyword == 'fit-content' || w.keyword == '-webkit-fit-content'));
    final hasMaxW =
        maxW != null && (maxW.isFixed || (maxW.keyword == null && maxW.share != null && !maxW.viewport));
    final intrinsicReplacedW =
        !options.referenceOnly &&
        (k.tag == 'icon' ||
            ((k.tag == 'svg' || k.tag == 'img') &&
                (w == null || w.isAuto) &&
                (k.tag == 'svg' ? _svgAttrSize(k, attrsOnly: true).$1 != null : _natural[k]?.$1 != null)));
    final pW = (k.parent == null || identical(k.parent, page.root)) ? null : _bb(k.parent!, 'width', horizontal: true);
    final pRoomW = pW != null && pW.isPx ? pW.px - (_padding(k.parent!) + _border(k.parent!)).h : null;
    final matchesParentW = (tightH || !options.referenceOnly) &&
        !centred &&
        !(maxW != null && maxW.isFixed) &&
        w != null &&
        w.isPx &&
        pRoomW != null &&
        (w.px - pRoomW).abs() <= 0.01;
    final hasFixedW = !centred && !matchesParentW && !pctShare && (hasMaxW || fitW || (!fullShare && w != null && w.isFixed) || intrinsicReplacedW);
    final alignRight = (hasFixedW || pctShare) && k['margin-left'] == 'auto' && k['margin-right'] != 'auto';
    final alignCenter = (hasFixedW || pctShare) && k['margin-left'] == 'auto' && k['margin-right'] == 'auto';
    final fixedCheckW = (w != null && w.isPx)
        ? w.px
        : (k.tag == 'svg' && (w == null || w.isAuto) ? _svgAttrSize(k, attrsOnly: true).$1 : null);
    final overflowsParentW = !options.referenceOnly &&
        hasFixedW &&
        !tightH &&
        !hasMaxW &&
        !fitW &&
        fixedCheckW != null &&
        (() {
          final room = pRoomW ?? _ancestorRoomW(k, allowRootFloor: true);
          return room == null ? fixedCheckW > 240 : fixedCheckW > room + 0.01;
        })();
    X child = _box(
      k,
      Ctx(
        Parent.column,
        tightW: pctShare || (!forceFillW && !centred && !hasFixedW),
        tightH: tightH,
        fillW: !pctShare &&
            (forceFillW ||
                centred ||
                (hasFixedW && !fitW && !intrinsicReplacedW && (w == null || w.isAuto || fullShare))),
      ),
    );
    if (legendFit && !options.referenceOnly && !_contentWide(child)) {
      child = _shrinkWidth(child, node: k);
    }
    if (pctShare) {
      final alignLit = Lit(alignCenter ? 'Alignment.topCenter' : (alignRight ? 'Alignment.topRight' : defaultAlign));
      if (w.share! == 0.0) {
        child = Call(
          'Align',
          named: {
            'alignment': alignLit,
            'child': Call('SizedBox', named: {'width': const Lit('0'), 'child': child}),
          },
        );
      } else {
        child = Call(
          'FractionallySizedBox',
          named: {
            'alignment': alignLit,
            'widthFactor': nx(w.share!),
            'child': child,
          },
        );
      }
    } else if (overflowsParentW) {
      child = Call(
        'OverflowBox',
        named: {
          'alignment': Lit(alignCenter ? 'Alignment.topCenter' : (alignRight ? 'Alignment.topRight' : defaultAlign)),
          'minWidth': const Lit('0'),
          'maxWidth': const Lit('double.infinity'),
          'fit': const Lit('.deferToChild'),
          'child': child,
        },
      );
    } else if (boundedMax != null) {
      child = Call(
        'ConstrainedBox',
        named: {
          'constraints': Call('BoxConstraints', named: {'maxWidth': _lenX(boundedMax.maxW)}),
          'child': child,
        },
        ctorConst: false,
      );
      child = Call('Align', named: {'alignment': const Lit('Alignment.topCenter'), 'child': child});
      if (boundedMax.halfGutter case final hg?) {
        child = Call(
          'Padding',
          named: {
            'padding': Call('EdgeInsets.symmetric', named: {'horizontal': _lenX(hg)}),
            'child': child,
          },
        );
      }
    } else if (centred || alignCenter) {
      child = Call('Align', named: {'alignment': const Lit('Alignment.topCenter'), 'child': child});
    } else if (hasFixedW) {
      child = Call(
        'Align',
        named: {'alignment': Lit(alignRight ? 'Alignment.topRight' : defaultAlign), 'child': child},
      );
    }
    final m = (!options.referenceOnly && _inClosedDetails(k))
        ? Edges.zero
        : _marginEdges(k, top: top, bottom: bottom, skipHorizontal: centred || alignCenter || alignRight);
    if (!m.isZero) {
      child = Call(
        'Padding',
        named: {
          'padding': _insets(m, prop: 'margin', of: k),
          'child': child,
        },
      );
    }
    return child;
  }

  /// Centered `width: min(100% - X, MAX); margin-left: auto; margin-right: auto;`
  /// (with `X >= 0` fixed/viewport and `MAX` fixed), lowered idiomatically as
  /// horizontal gutter `Padding` + `Center` + `ConstrainedBox(maxWidth: MAX)`.
  ({Len maxW, Len? halfGutter})? _centredBoundedMax(Node k) {
    if (options.referenceOnly) return null;
    if (k['margin-left'] != 'auto' || k['margin-right'] != 'auto') return null;
    final bw = _bbBounded(k, 'width', horizontal: true);
    if (bw == null || bw.min != null || bw.max == null || !bw.max!.isFixed) return null;
    final pref = bw.preferred;
    if (pref.share == null || (pref.share! - 1.0).abs() > 1e-6) return null;
    final minW = parseLen(k['min-width']);
    if (minW != null && !minW.isZero && !minW.isAuto) return null;
    final ownMax = _bb(k, 'max-width', horizontal: true);
    if (k['max-width'] != null && ownMax == null) return null;
    if (ownMax != null && !ownMax.isFixed && !ownMax.isAuto && ownMax.keyword != 'none') return null;
    var cap = bw.max!;
    if (ownMax != null && ownMax.isPx && cap.isPx && ownMax.px < cap.px) cap = ownMax;
    if (pref.px > 0.01) return null;
    Len? halfGutter;
    if (pref.dart != null) {
      final raw = pref.dart!.trim();
      final posExpr = raw.startsWith('-(') && raw.endsWith(')') ? raw.substring(2, raw.length - 1) : '-($raw)';
      halfGutter = Len.expr(math.max(0.0, -pref.px / 2), 'math.max<double>(0, ($posExpr) / 2)');
    } else if (pref.vw != 0 || pref.vh != 0) {
      if (pref.vw > 0 || pref.vh > 0) return null;
      halfGutter = Len(-pref.px / 2, null, -pref.vw / 2, -pref.vh / 2);
    } else if (pref.px < -0.01) {
      halfGutter = Len(-pref.px / 2);
    }
    return (maxW: cap, halfGutter: halfGutter);
  }

  /// `max-width` and `margin: 0 auto` on a box of `auto` (or `100%` in plain
  /// mode) width.
  bool _centredMax(Node k) {
    final maxW = _bb(k, 'max-width', horizontal: true);
    final w = parseLen(k['width']), minW = parseLen(k['min-width']);
    final okW = w == null || w.isAuto || (!options.referenceOnly && _isFullWidthShare(k));
    return k['margin-left'] == 'auto' &&
        k['margin-right'] == 'auto' &&
        maxW != null &&
        maxW.isFixed &&
        okW &&
        (minW == null || minW.isZero || minW.isAuto);
  }

  static const _replacedTags = {
    'img', 'svg', 'video', 'canvas', 'iframe', 'picture', 'object', 'embed', 'input', 'select', 'textarea', //
    'button', ...tagHooks,
  };

  /// Why [k], a block box in block flow, is no plain column's child (see
  /// [_plainFlow]), or null where it is one.
  String? _plainBlockWhy(
    Node k,
    double top,
    double bottom, {
    bool flex = false,
    bool hasNegMargin = false,
    bool growsTightH = false,
    bool allowFullHeightShare = false,
    bool allowAutoCenter = false,
  }) {
    if (_inClosedDetails(k) && (options.referenceOnly || (flex && _gap(k.parent?['row-gap']) != 0))) {
      return 'an item in closed details';
    }
    if (_compressible(k) && (options.referenceOnly || !_isFullWidthShare(k))) {
      return 'a picture of a percentage width';
    }
    if (_scrolls(k) &&
        (options.referenceOnly ||
            (!growsTightH && _scrollsOn(k, 'y') && !(_bb(k, 'height', horizontal: false)?.isFixed ?? false)))) {
      return 'an item that clips';
    }
    if (k['position'] == 'sticky' ||
        (_isPositioned(k) &&
            _z(k) != 0 &&
            (options.referenceOnly || hasNegMargin || (_absAt[k] ?? const []).isNotEmpty))) {
      return 'a sticky or stacked item';
    }
    if (options.referenceOnly && (_replacedTags.contains(k.tag) || _hasControlLine(k))) {
      return 'a replaced item or control';
    }
    final parentW =
        (k.parent == null || identical(k.parent, page.root)) ? null : _bb(k.parent!, 'width', horizontal: true);
    final parentRoomW = parentW != null && parentW.isPx
        ? parentW.px - (_padding(k.parent!) + _border(k.parent!)).h
        : (options.referenceOnly ? null : _ancestorRoomW(k, allowRootFloor: true));
    bool fitsColW(double px) => parentRoomW == null ? px <= 240 : px <= parentRoomW + 0.01;
    final repW = _bb(k, 'width', horizontal: true);
    final repMaxW = parseLen(k['max-width']);
    final svgAttrW = k.tag == 'svg' ? _svgAttrSize(k, attrsOnly: true).$1 : null;
    final okPlainReplaced = tagHooks.contains(k.tag) ||
        ((k.tag == 'img' || k.tag == 'svg') &&
            (_isFullWidthShare(k) ||
                (repW != null &&
                    repW.isFixed &&
                    (!repW.isPx ||
                        fitsColW(repW.px) ||
                        (!growsTightH && (repMaxW == null || repMaxW.keyword == 'none')))) ||
                (svgAttrW != null &&
                    (fitsColW(svgAttrW) ||
                        (!growsTightH && (repMaxW == null || repMaxW.keyword == 'none'))))));
    if (!options.referenceOnly &&
        _replacedTags.contains(k.tag) &&
        k.tag != 'button' &&
        !_hasControlLine(k) &&
        !okPlainReplaced) {
      return 'a replaced item or control';
    }
    if (top < 0 || bottom < 0) return 'a negative margin';
    if (_centredBoundedMax(k) == null && !_centredMax(k)) {
      final w = parseLen(k['width']), minW = parseLen(k['min-width']), maxW = parseLen(k['max-width']);
      if (k['width'] != null && w == null) return 'an item of a bounded percentage width';
      if (k['max-width'] != null && maxW == null) return 'an item with a bounded percentage max-width';
      if (k['min-width'] != null && minW == null) return 'an item with a bounded percentage min-width';
      final fullShare = w != null && w.share == 1 && w.px == 0 && !w.viewport;
      final pctShare = w != null && w.share != null && w.share! > 0 && w.share! < 1 && w.px == 0 && !w.viewport && (maxW == null || maxW.keyword == 'none');
      final legendFit = _isRenderedLegend(k) && (w == null || w.isAuto);
    final fitW =
        legendFit ||
        (!options.referenceOnly && w != null && (w.keyword == 'fit-content' || w.keyword == '-webkit-fit-content'));
      final okFixedW = !options.referenceOnly &&
          ((w != null && w.isFixed && (!w.isPx || fitsColW(w.px) || (!growsTightH && (maxW == null || maxW.keyword == 'none')))) ||
              fullShare ||
              pctShare ||
              fitW);
      final fullMaxShare = maxW != null && maxW.share == 1 && maxW.px == 0 && !maxW.viewport;
      final okMaxW = !options.referenceOnly && maxW != null && (maxW.isFixed || fullMaxShare);
      if (w != null && !w.isAuto && !okFixedW) return 'an item of a stated width';
      if (minW != null && !minW.isZero && !minW.isAuto) return 'an item with a least width';
      if (maxW != null && maxW.keyword != 'none' && !okMaxW) return 'an item with a greatest width';
      final hasW = okFixedW || (maxW != null && maxW.isFixed) || svgAttrW != null;
      final autoCenterFlex = !options.referenceOnly &&
          flex &&
          allowAutoCenter &&
          k['margin-left'] == 'auto' &&
          k['margin-right'] == 'auto' &&
          (w == null || w.isAuto) &&
          (maxW == null || maxW.keyword == 'none') &&
          !growsTightH;
      for (final s in ['left', 'right']) {
        final m = parseLen(k['margin-$s']);
        if (m != null && m.isAuto && (hasW || autoCenterFlex) && !options.referenceOnly) continue;
        if (m != null && (m.keyword != null || m.share != null || m.px < 0)) {
          return 'an item with an auto, percentage or negative side margin';
        }
      }
    }
    final h = _bb(k, 'height', horizontal: false);
    final frameV = (_padding(k) + _border(k)).v;
    final fitContentH = !options.referenceOnly &&
        h != null &&
        (h.keyword == 'fit-content' || h.keyword == '-webkit-fit-content');
    final pctHeightIndefinite = !options.referenceOnly &&
        !growsTightH &&
        h != null &&
        h.share != null &&
        !h.viewport &&
        k.parent != null &&
        _contentTall(k.parent!, flex: _columnFlex(k.parent!));
    final okHeight =
        h == null ||
        h.isAuto ||
        fitContentH ||
        pctHeightIndefinite ||
        (allowFullHeightShare && _isFullHeightShare(k)) ||
        (h.isPx && h.px >= frameV) ||
        (!options.referenceOnly && h.isFixed && h.viewport);
    if (!okHeight) return 'an item of a height not in px';
    for (final p in ['min-height', 'max-height']) {
      final l = _bb(k, p, horizontal: false);
      if (l != null && l.keyword == null && !l.isFixed) return 'an item with a least or greatest height not fixed';
    }
    return null;
  }

  static final _flowWhy = Expando<String>('why a block flow is a FlexLine');

  /// Why [n] is not as tall as what is in it ([_contentTall]), for the
  /// emit stats; it reads as [_contentTall] does.
  String _tallWhy(Node n) {
    final p = n.parent;
    if (p == null || identical(n, page.root)) return 'the page root';
    if (n['aspect-ratio'] != null && n['aspect-ratio'] != 'auto') return 'a ratio';
    if (_columnFlex(p)) {
      if ((_num(n['flex-grow']) ?? 0) != 0) return 'an item a flex column grows';
      if (_clips(n)) return 'an item of a flex column that clips';
      final b = parseLen(n['flex-basis']);
      if (b != null && !b.isAuto) return 'an item of a flex column with a basis';
      final mh = n['min-height'];
      if (mh != null && mh != 'auto') return 'an item of a flex column with a least height';
    } else {
      final d = _display(p);
      if (d == 'flex' || d == 'inline-flex') return 'an item of a flex row';
      if (d == 'grid' || d == 'inline-grid') return 'a grid item';
      if (!const {'block', 'flow-root', 'list-item', 'inline-block', 'table-cell'}.contains(d)) return 'in a $d';
    }
    if (_replacedTags.contains(p.tag) || _hasControlLine(p)) return 'in a control';
    if (!_blockInFlow(n)) return 'out of the flow';
    if (n['position'] == 'sticky') return 'sticky';
    if (_inClosedDetails(n)) return 'in closed details';
    final h = _bb(n, 'height', horizontal: false);
    if (h != null && !h.isAuto) return 'a stated height';
    return 'a greatest height';
  }

  /// Whether [n] is as tall as what is in it: a block of `auto` height and
  /// no greatest one, in its parent's block flow, which lays it out at its
  /// content's height (or its least height, which is more).
  bool _contentTall(Node n, {bool flex = false, bool grid = false}) {
    final p = n.parent;
    if (p == null || identical(n, page.root)) {
      if (!options.referenceOnly &&
          !grid &&
          identical(n, page.root) &&
          !_isFrameRoot &&
          _plainDocRoot(n, allowFixed: !_elements.any((e) => e['position'] == 'sticky' && !_hidden(e)))) {
        final rh = _bb(n, 'height', horizontal: false);
        if (rh == null || rh.isAuto) return true;
      }
      return false;
    }
    // A ratio gives the height from the width.
    if (n['aspect-ratio'] != null && n['aspect-ratio'] != 'auto') return false;
    final shapes = flex
        ? const {'flex'}
        : grid
        ? const {'grid'}
        : const {'block', 'flow-root', 'list-item'};
    if (!shapes.contains(_display(n))) return false;
    if (_inClosedDetails(n)) return false;
    final h = _bb(n, 'height', horizontal: false);
    final fitContentH = !options.referenceOnly &&
        h != null &&
        (h.keyword == 'fit-content' || h.keyword == '-webkit-fit-content');
    final pctHeightIndefinite = !options.referenceOnly &&
        h != null &&
        h.share != null &&
        !h.viewport &&
        !_isAbs(n) &&
        _contentTall(p, flex: _columnFlex(p));
    if (h != null && !h.isAuto && !fitContentH && !pctHeightIndefinite) return false;
    final mh = parseLen(n['max-height']);
    if (mh != null && mh.keyword != 'none') return false;
    if (!options.referenceOnly && _isAbs(n)) {
      // Out-of-flow box (popover, dropdown, tooltip) with auto height and at
      // most one vertical inset is shrink-to-fit vertically (CSS 2.1 §10.6.4).
      final hasTop = n['top'] != null && n['top'] != 'auto';
      final hasBottom = n['bottom'] != null && n['bottom'] != 'auto';
      if (hasTop && hasBottom) return false;
      final w = _bb(n, 'width', horizontal: true);
      final hasL = n['left'] != null && n['left'] != 'auto';
      final hasR = n['right'] != null && n['right'] != 'auto';
      if ((w != null && w.isFixed) || (hasL && hasR)) return true;
      // Floating auto-width flex columns (e.g. vertical map control pills) with
      // non-stretched cross alignment are shrink-to-fit vertically.
      if (flex && _columnFlex(n)) {
        final ai = n['align-items'] ?? 'normal';
        if (ai != 'normal' && ai != 'stretch') return true;
      }
      // Static-position unpainted auto-width block overlays inside a flex box
      // (e.g. centered ring/gauge text stacks with `text-align: center`).
      if (!flex && !grid && !hasL && !hasR && !hasTop && !hasBottom && _isFlexBox(p)) {
        final unpainted = (n['background-color'] ?? 'rgba(0, 0, 0, 0)') == 'rgba(0, 0, 0, 0)' &&
            (n['background-image'] ?? 'none') == 'none' &&
            _border(n).isZero &&
            !_drawsShadow(n['box-shadow'], inset: false) &&
            (n['backdrop-filter'] ?? 'none') == 'none';
        final ta = (n.text ?? _inheritedText(n))['text-align'] ?? n['text-align'];
        final pj = p['justify-content'] ?? 'normal';
        final alignSafe = ta == 'center' ||
            ta == '-webkit-center' ||
            const {'normal', 'flex-start', 'start'}.contains(pj);
        if (unpainted && alignSafe) return true;
      }
      return false;
    }
    if (_columnFlex(p)) {
      // A flex column's item that does not grow, with no basis, no least
      // height and nothing it clips, is as tall as its content: it shrinks no
      // further than its automatic minimum, which is its content's height
      // (css-flexbox-1 4.5, 9.7). When the parent column itself has auto height
      // (no negative free space), a clipped item never shrinks either.
      if ((_num(n['flex-grow']) ?? 0) != 0 ||
          n['aspect-ratio'] != null ||
          (_clips(n) &&
              (options.referenceOnly ||
                  _scrollsOn(n, 'y') ||
                  ((_num(n['flex-shrink']) ?? 1) != 0 &&
                      !_contentTall(p, flex: true) &&
                      !_stretchedFlow(p, flex: true) &&
                      !_alignedItem(p) &&
                      !_fixedColumnFits(
                        p,
                        [
                          for (final pk in _inFlow(p))
                            if (pk is Node || (pk as Run).text.trim().isNotEmpty) pk,
                        ],
                        _gap(p['row-gap']),
                      ) &&
                      !(p.parent != null &&
                          _columnFlex(p.parent!) &&
                          (_num(p['flex-grow']) ?? 0) > 0 &&
                          (_bb(p, 'height', horizontal: false)?.isAuto ?? true) &&
                          (parseLen(p['max-height'])?.keyword ?? 'none') == 'none' &&
                          _fixedColumnFits(
                            p.parent!,
                            [
                              for (final gk in _inFlow(p.parent!))
                                if (gk is Node || (gk as Run).text.trim().isNotEmpty) gk,
                            ],
                            _gap(p.parent!['row-gap']),
                          )))))) {
        return false;
      }
      final b = parseLen(n['flex-basis']);
      if (b != null && !b.isAuto) return false;
      final mh = n['min-height'];
      if (mh != null && mh != 'auto') return false;
    } else if (!const {'block', 'flow-root', 'list-item', 'inline-block', 'table-cell'}.contains(_display(p))) {
      // A 1-column auto-row CSS Grid stacks each item in its own auto-height row
      // (CSS Grid §11.5), so an auto-height item has no cross-row sibling stretch.
      final singleColAutoGrid = !options.referenceOnly &&
          _display(p) == 'grid' &&
          (p['grid-template-areas'] ?? 'none') == 'none' &&
          ((p['grid-auto-flow'] ?? 'row').trim().startsWith('row') || (p['grid-auto-flow'] ?? '').trim() == 'dense') &&
          const {'none', 'auto'}.contains((p['grid-template-rows'] ?? 'none').trim()) &&
          (p['grid-auto-rows'] ?? 'auto').trim() == 'auto' &&
          (const {'none', 'auto', '1fr', 'minmax(0px, 1fr)', 'minmax(0, 1fr)'}.contains((p['grid-template-columns'] ?? 'none').trim()) ||
              (_Grid._plainGridTracks(p['grid-template-columns'], allowSingle: true)?.length == 1));
      // CSS Flexbox §9.4: a non-stretched auto-height flex column in an
      // auto-height horizontal flex row is sized strictly to its content height
      // along the cross axis without risk of overflowing a shorter row height.
      final unstretchedRowFlexItem = !options.referenceOnly &&
          !grid &&
          const {'flex', 'inline-flex'}.contains(_display(p)) &&
          !(p['flex-direction'] ?? 'row').startsWith('column') &&
          (_bb(p, 'height', horizontal: false)?.isAuto ?? true) &&
          (parseLen(p['max-height'])?.keyword ?? 'none') == 'none' &&
          (() {
            final self = _Flex._bare(n['align-self']);
            final eff = (self == null || self == 'auto') ? _Flex._bare(p['align-items']) : self;
            return const {'flex-start', 'start', 'center', 'flex-end', 'end', 'self-start', 'self-end'}.contains(eff);
          })();
      if (!singleColAutoGrid && !unstretchedRowFlexItem) return false;
    }
    final okButtonParent = !options.referenceOnly && p.tag == 'button' && !_hasControlLine(p) && (_bb(p, 'height', horizontal: false)?.isAuto ?? true);
    if ((_replacedTags.contains(p.tag) && !okButtonParent) || _hasControlLine(p)) return false;
    if (!_blockInFlow(n)) return false;
    if (options.referenceOnly && n['position'] == 'sticky') return false;
    return true;
  }

  /// A flex column, not reversed, that sets nothing on a baseline: its
  /// first baseline is its first item's (css-flexbox-1 8.5).
  bool _columnFlex(Node p) {
    final d = _display(p), dir = p['flex-direction'] ?? 'row';
    if ((d != 'flex' && d != 'inline-flex') || !dir.startsWith('column') || dir.endsWith('-reverse')) return false;
    if ((p['align-items'] ?? '').contains('baseline')) return false;
    return !p.elementKids.any((k) => (k['align-self'] ?? '').contains('baseline'));
  }

  /// Whether Flutter's native `Column` (`RenderFlex(Axis.vertical)`) reports
  /// the exact same first alphabetic baseline as CSS 2.1 §10.8.1 / Flexbox §8.5:
  /// non-reversed, non-clipping, with a first child that has a real text baseline.
  bool _columnFirstBaselineNative(Node n, List<Kid> kids, {bool reverse = false}) {
    if (options.referenceOnly || reverse || _clips(n) || kids.isEmpty) return false;
    final first = kids.first;
    if (first is Run) return first.text.trim().isNotEmpty;
    return _hasRealTextBaseline(first as Node);
  }

  /// Whether a box's first baseline may be asked of [n]'s: [n] is first in
  /// each block flow up to a parent that is no block flow of its own (a
  /// flex or grid line, a table, a line of text), which may stand on it.
  bool _baselineAsked(Node n) {
    for (var c = n; ;) {
      final p = c.parent;
      if (p == null) return false;
      final d = _display(p);
      // A flex row or grid that sets nothing on a baseline asks none of its
      // items; its own first baseline is its first item's (css-flexbox-1
      // 8.5, css-grid-1 11.8), asked only where its parent asks for it.
      final quiet = (d == 'flex' || d == 'grid') && !_alignsBaseline(p);
      if (!const {'block', 'flow-root', 'list-item'}.contains(d) && !_columnFlex(p) && !quiet) return true;
      final first = _inFlow(p).where((k) => k is! Run || k.text.trim().isNotEmpty).firstOrNull;
      if (!identical(first, c)) return false;
      c = p;
    }
  }

  /// Whether [p] sets any of its items on a baseline.
  bool _alignsBaseline(Node p) =>
      (p['align-items'] ?? '').contains('baseline') ||
      (p['justify-items'] ?? '').contains('baseline') ||
      p.elementKids.any(
        (k) => (k['align-self'] ?? '').contains('baseline') || (k['justify-self'] ?? '').contains('baseline'),
      );

  /// Whether [n]'s block children are laid out from the right: [n]'s own
  /// direction, but for an inline box laid out as a block because it holds
  /// one (CSS 2.1 9.2.1.1) its block container's. Its children are in that
  /// container's anonymous block boxes, which inherit from the container,
  /// and a block's over-constrained margins follow its containing block's
  /// direction (10.3.3), not the inline's.
  bool _columnRtl(Node n) {
    var c = n;
    for (Node? p = c.parent; p != null; p = c.parent) {
      if ((c['display'] ?? 'inline') != 'inline' || c.pseudo != null || _isAbs(c) || _isFlexBox(p)) break;
      c = p;
    }
    return _rtl(c);
  }

  /// Whether the element's `direction` is rtl. It is inherited
  /// (css-writing-modes-4 2.1), and page.json states it only where it is set,
  /// so the nearest element that states it decides.
  bool _rtl(Node n) => n.direction == 'rtl';

  // ---------------------------------------------------------------- floats

  /// Whether [k] starts a block formatting context of its own as a child of a
  /// flow (CSS 2.1 9.4.1): a float, a box that clips, one that is not a plain
  /// block, one whose layout or paint is contained.
  bool _ownContext(Node k) {
    if (_floated(k) || _isAbs(k) || _clips(k)) return true;
    if (!const {'block', 'list-item'}.contains(_display(k))) return true;
    final c = k['contain'] ?? '';
    return c.contains('layout') || c.contains('paint') || c == 'strict' || c == 'content';
  }

  // An extension holds no fields: what it keeps per box hangs off the box.
  static final _floatsInCache = Expando<bool>('floatsIn');

  /// Whether [k] floats: `float` applies to the box [k] generates, and one
  /// with `display: contents` generates none (css-display-3 2.5).
  bool _floated(Node k) => (k['float'] ?? 'none') != 'none' && k['display'] != 'contents';

  /// Whether [n]'s formatting context places floats that a [FloatFlow] lays
  /// out: a float is a child of [n], or of a plain block in it (CSS 2.1 9.5),
  /// and no line there comes after one or shares a run with one. Lines a
  /// float shortens are a `FloatText`'s, which is not emitted, so such a
  /// context keeps the column.
  bool _floatsIn(Node n) =>
      _hasFloats && (_floatsInCache[n] ??= _floatPlaced(n) && (!_linesBesideFloats(n) || _simpleFloatLines(n)));

  bool _floatPlaced(Node n) =>
      _inFlow(n).any((k) => k is Node && (_floated(k) || (!_ownContext(k) && _floatPlaced(k))));

  /// Whether a line in [n]'s formatting context, through the plain blocks in
  /// it, comes after a float or stands in the run a float is in.
  bool _linesBesideFloats(Node n) {
    bool line(Kid k) => k is Run ? k.text.trim().isNotEmpty : _inlineLike(k) && !_floated(k as Node);
    var afterFloat = false;
    bool walk(Node b) {
      final kids = _inFlow(b);
      final lines = kids.any(line);
      for (final k in kids) {
        if (k is Node && _floated(k)) {
          if (lines) return true;
          afterFloat = true;
        } else if (line(k)) {
          if (afterFloat) return true;
        } else if (k is Node && !_ownContext(k) && walk(k)) {
          return true;
        }
      }
      return false;
    }

    return walk(n);
  }

  // FloatText handles a plain paragraph and hard breaks, including floats
  // anchored between words. In plain mode, it also handles inline elements
  // (styled TextSpans and atomic inline-block/inline-flex/img/svg WidgetSpans)
  // so rich editorial paragraphs wrap cleanly beside CSS floats.
  bool _simpleFloatLines(Node n) {
    final t = n.text ?? _inheritedText(n);
    if ((t['white-space'] ?? 'normal') != 'normal' || (t['text-transform'] ?? 'none') != 'none') return false;
    return _inFlow(n).every(
      (k) =>
          k is Run ||
          k is Node &&
              (_floated(k) ||
                  k.tag == 'br' ||
                  k.tag == 'wbr' ||
                  (!options.referenceOnly && _inlineLike(k)) ||
                  (!_inlineLike(k) && (_ownContext(k) || _simpleFloatLines(k)))),
    );
  }

  X _floatParagraph(Node n, List<Kid> run) {
    final t = n.text ?? _inheritedText(n);
    final line = _lineHeightPx(t);
    final hasInlineNode = !options.referenceOnly && run.any((k) => k is Node && k.tag != 'br' && k.tag != 'wbr' && !_floated(k));
    final pClip = !options.referenceOnly ? _nearestTextClip(n) : null;
    final hasRichSpans = hasInlineNode || (pClip != null && !pClip.wholeBox);
    final X spanExpr;
    final bool hasEmoji;
    if (!hasRichSpans) {
      final buffer = StringBuffer();
      var spaced = true;
      for (final k in run) {
        if (k is Run) {
          var part = k.text.replaceAll(RegExp(r'[ \n\r\t\f]+'), ' ');
          if (spaced && part.startsWith(' ')) part = part.substring(1);
          if (part.isEmpty) continue;
          buffer.write(part);
          spaced = part.endsWith(' ');
        } else if ((k as Node).tag == 'br') {
          buffer.write('\n');
          spaced = true;
        } else if (k.tag == 'wbr') {
          buffer.write(_Text._zwsp);
        } else {
          buffer.write('\uFFFC');
        }
      }
      // Out-of-flow anchors do not preserve a collapsible space at the end
      // of a line. Keep their order while removing that space (CSS Text 3 §4.1).
      final text = buffer.toString().replaceAllMapped(RegExp(r' [ \uFFFC]*(?=\n|$)'), (m) => m[0]!.replaceAll(' ', ''));
      hasEmoji = _Text._emoji.hasMatch(text);
      spanExpr = Call('TextSpan', named: {'text': Lit(str(text))});
    } else {
      var spaced = true;
      var foundEmoji = false;
      Call? tailLinkSpan;
      var tailLinkEndedWordChar = false;
      Call? mergedPrefixSpan;
      final plainTrail =
          <({List<X> list, int index, String text, Map<String, String> styleT, Node node, bool hasEmoji, bool canWrap})>[];

      bool isCjk(int c) =>
          (c >= 0x2E80 && c <= 0x9FFF) ||
          (c >= 0xAC00 && c <= 0xD7AF) ||
          (c >= 0xF900 && c <= 0xFAFF) ||
          (c >= 0xFF00 && c <= 0xFFEF);

      bool isWordChar(int cu) =>
          cu != 0x20 && cu != 0x09 && cu != 0x0A && cu != 0x0D && cu != 0x0C && cu != 0x2D && cu != 0x200B;

      bool trailEndsWordChar(
        List<({List<X> list, int index, String text, Map<String, String> styleT, Node node, bool hasEmoji, bool canWrap})>
            trail,
      ) {
        for (var i = trail.length - 1; i >= 0; i--) {
          final s = trail[i].text;
          if (s.isEmpty) continue;
          final cu = s.codeUnitAt(s.length - 1);
          return isWordChar(cu) && !isCjk(cu);
        }
        return false;
      }

      int lastSoftBreakEnd(String s) {
        for (var i = s.length - 1; i >= 0; i--) {
          final cu = s.codeUnitAt(i);
          if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0x0C || cu == 0x200B || isCjk(cu)) {
            return i + 1;
          }
          if (cu == 0x2D && i > 0 && isWordChar(s.codeUnitAt(i - 1))) return i + 1;
        }
        return -1;
      }

      (int, bool)? firstSoftBreak(String s, {required bool prevWordChar}) {
        var hadWord = prevWordChar;
        for (var i = 0; i < s.length; i++) {
          final cu = s.codeUnitAt(i);
          if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0x0C || cu == 0x200B) return (i, false);
          if (isCjk(cu)) return (i, false);
          if (cu == 0x2D) {
            if (hadWord) return (i + 1, true);
            continue;
          }
          hadWord = true;
        }
        return null;
      }

      ({List<String> pieces, bool trailingBreak, bool endsWordChar}) splitSoftWord(
        String tok, {
        required bool prevWordChar,
      }) {
        final pieces = <String>[];
        var start = 0;
        var hadWord = prevWordChar;
        var lastWasTrailingBreak = false;
        for (var i = 0; i < tok.length; i++) {
          final cu = tok.codeUnitAt(i);
          if (cu == 0x2D) {
            if (hadWord) {
              pieces.add(tok.substring(start, i + 1));
              start = i + 1;
              hadWord = false;
              lastWasTrailingBreak = i == tok.length - 1;
            }
            continue;
          }
          if (isCjk(cu)) {
            if (i > start) pieces.add(tok.substring(start, i));
            pieces.add(tok.substring(i, i + 1));
            start = i + 1;
            hadWord = false;
            lastWasTrailingBreak = false;
            continue;
          }
          hadWord = isWordChar(cu);
          lastWasTrailingBreak = false;
        }
        if (start < tok.length) pieces.add(tok.substring(start));
        return (pieces: pieces, trailingBreak: lastWasTrailingBreak, endsWordChar: hadWord);
      }

      bool containsLinkDescendant(Node root) {
        for (final kid in _inFlow(root)) {
          if (kid is! Node) continue;
          if (kid.tag == 'a' && kid.attrs.containsKey('href')) return true;
          if (kid.tag == 'br' || kid.tag == 'wbr' || _floated(kid) || _atomic(kid)) continue;
          if (containsLinkDescendant(kid)) return true;
        }
        return false;
      }

      ({List<({String text, Map<String, String> styleT, Node node, bool hasEmoji, bool canWrap})> frags, bool endedHyphen})
      popPlainPrefix(
        List<({List<X> list, int index, String text, Map<String, String> styleT, Node node, bool hasEmoji, bool canWrap})>
            trail,
        List<X> curOut,
      ) {
        final prefixFrags = <({String text, Map<String, String> styleT, Node node, bool hasEmoji, bool canWrap})>[];
        var endedHyphen = false;
        while (trail.isNotEmpty) {
          final e = trail.last;
          if (e.index < 0 || e.index >= e.list.length) {
            trail.removeLast();
            continue;
          }
          final old = e.list[e.index];
          if (old is! Call || old.name != 'TextSpan') {
            trail.removeLast();
            break;
          }
          if (!e.canWrap) {
            trail.removeLast();
            if (e.index == e.list.length - 1 && (e.list.length > 1 || identical(e.list, curOut))) {
              e.list.removeLast();
            } else {
              e.list[e.index] = Call('TextSpan', named: {'text': const Lit("''")});
            }
            prefixFrags.insert(0, (
              text: e.text,
              styleT: e.styleT,
              node: e.node,
              hasEmoji: e.hasEmoji,
              canWrap: e.canWrap,
            ));
            continue;
          }
          final brk = lastSoftBreakEnd(e.text);
          if (prefixFrags.isEmpty && e.text.endsWith('-') && brk < 0 && trail.length >= 2) {
            final prev = trail[trail.length - 2];
            if (prev.text.isNotEmpty && isWordChar(prev.text.codeUnitAt(prev.text.length - 1))) {
              endedHyphen = true;
              break;
            }
          }
          if (brk == e.text.length) {
            if (e.text.endsWith('-')) endedHyphen = true;
            break;
          }
          if (brk >= 0) {
            final keep = e.text.substring(0, brk);
            final tail = e.text.substring(brk);
            final kept = Call('TextSpan', named: {...old.named, 'text': Lit(str(keep))})..sourceNode = old.sourceNode;
            e.list[e.index] = kept;
            prefixFrags.insert(0, (
              text: tail,
              styleT: e.styleT,
              node: e.node,
              hasEmoji: _Text._emoji.hasMatch(tail),
              canWrap: e.canWrap,
            ));
            break;
          }
          trail.removeLast();
          if (e.index == e.list.length - 1 && (e.list.length > 1 || identical(e.list, curOut))) {
            e.list.removeLast();
          } else {
            e.list[e.index] = Call('TextSpan', named: {'text': const Lit("''")});
          }
          prefixFrags.insert(0, (
            text: e.text,
            styleT: e.styleT,
            node: e.node,
            hasEmoji: e.hasEmoji,
            canWrap: e.canWrap,
          ));
        }
        return (frags: prefixFrags, endedHyphen: endedHyphen);
      }

      Map<String, String> linkTextStyleMap(Map<String, String> st) =>
          _lineHeightPx(st) <= line + 0.01 ? _stripPositiveLeading(st) : st;

      bool isBaselineWidgetSpan(X x) =>
          x is Call &&
          x.name == 'WidgetSpan' &&
          x.named['alignment'] is Lit &&
          (x.named['alignment'] as Lit).code == 'PlaceholderAlignment.baseline' &&
          x.named['child'] != null;

      void mergeIntoWidgetSpan(Call ws, X extra, {required bool prepend, required bool rtl}) {
        final cur = ws.named['child'];
        if (cur == null) return;
        if (cur is Call && cur.name == 'Row' && cur.named['children'] is ListX) {
          final oldKids = (cur.named['children'] as ListX).items;
          final nextKids = prepend ? <X>[extra, ...oldKids] : <X>[...oldKids, extra];
          ws.setNamed('child', Call('Row', named: {...cur.named, 'children': ListX(nextKids)}));
          return;
        }
        ws.setNamed(
          'child',
          Call(
            'Row',
            named: {
              'mainAxisSize': const Lit('MainAxisSize.min'),
              'crossAxisAlignment': const Lit('CrossAxisAlignment.baseline'),
              'textBaseline': const Lit('TextBaseline.alphabetic'),
              'textDirection': rtl ? const Lit('TextDirection.rtl') : null,
              'children': ListX(prepend ? [extra, cur] : [cur, extra]),
            },
          ),
        );
      }

      X buildWordWidget(
        List<({String text, Map<String, String> styleT, Node node, bool hasEmoji})> frags, {
        required bool wrapsWord,
      }) {
        final first = frags.first;
        final baseSt = linkTextStyleMap(first.styleT);
        final rtl = _rtl(first.node);
        final anyEmoji = frags.any((f) => f.hasEmoji);
        final named = <String, X?>{
          'style': _textStyle(baseSt, emoji: anyEmoji, node: first.node),
          'textDirection': rtl ? const Lit('TextDirection.rtl') : null,
          'softWrap': wrapsWord ? null : const Lit('false'),
          'overflow': wrapsWord ? null : const Lit('TextOverflow.visible'),
        };
        if (frags.length == 1) {
          final parts = _Text._emojiParts(first.text, primary: _face(baseSt));
          final hasEm = parts.any((p) => p.$2);
          if (!hasEm) {
            return Call('Text', pos: [_Text._paragraphLiteral(first.text)], named: named);
          }
          final runs = <(String, Map<String, String>)>[];
          final runNodes = <Map<String, String>, Node>{};
          final rc = _nearestTextClip(first.node);
          final fillArgb = _effectiveTextFillArgb(first.styleT, node: first.node);
          for (final (sub, isEm) in parts) {
            var st = isEm ? _inEmojiFace(baseSt) : baseSt;
            if (isEm && rc != null && fillArgb != null && (fillArgb >>> 24) == 0) {
              st = {...st, 'color': '#000000', '_raw-fill': '1'}..remove('-webkit-text-fill-color');
            }
            runNodes[st] = first.node;
            runs.add((sub, st));
          }
          return _rich(runs, baseSt, named, true, runNodes, first.node);
        }
        final runs = <(String, Map<String, String>)>[];
        final runNodes = <Map<String, String>, Node>{};
        for (final f in frags) {
          final fBaseSt = identical(f.styleT, first.styleT) ? baseSt : linkTextStyleMap(f.styleT);
          final parts = _Text._emojiParts(f.text, primary: _face(fBaseSt));
          final rc = _nearestTextClip(f.node);
          final fillArgb = _effectiveTextFillArgb(f.styleT, node: f.node);
          for (final (sub, isEm) in parts) {
            var st = isEm ? _inEmojiFace(fBaseSt) : fBaseSt;
            if (isEm && rc != null && fillArgb != null && (fillArgb >>> 24) == 0) {
              st = {...st, 'color': '#000000', '_raw-fill': '1'}..remove('-webkit-text-fill-color');
            }
            runNodes[st] = f.node;
            runs.add((sub, st));
          }
        }
        return _rich(runs, baseSt, named, anyEmoji, runNodes, first.node);
      }

      bool canFlattenLinkKids(Node root) {
        if (_nearestTextClip(root) case final rc? when !rc.wholeBox) return false;
        bool walk(Node cur) {
          final curT = cur.text ?? _inheritedText(cur);
          final ws = curT['white-space'] ?? 'normal';
          if (ws != 'normal' && ws != 'nowrap') return false;
          for (final kid in _inFlow(cur)) {
            if (kid is Run) continue;
            final child = kid as Node;
            if (child.tag == 'br' || child.tag == 'wbr' || _floated(child) || _atomic(child)) return false;
            if (child.tag == 'a' && child.attrs.containsKey('href')) return false;
            if (child.callback != null && child.callback!.isNotEmpty) return false;
            if (!_padding(child).isZero || !_border(child).isZero || !_marginEdges(child).isZero) return false;
            if (_nearestTextClip(child) case final rc? when !rc.wholeBox) return false;
            final bgRaw = child['background-color'];
            final bgArgb = bgRaw == null ? null : _paintColorArgb(child, bgRaw);
            if (bgArgb != null && (bgArgb >>> 24) > 0) return false;
            final bgImg = child['background-image'];
            if (bgImg != null && bgImg.isNotEmpty && bgImg != 'none') return false;
            if (!walk(child)) return false;
          }
          return true;
        }

        return walk(root);
      }

      ({List<X> spans, bool lastEndedWordChar}) buildFlattenedLinkSpans(
        Node linkNode,
        Map<String, String> linkT, {
        bool prevWordChar = false,
      }) {
        final rawFrags = <({String text, Map<String, String> styleT, Node node, bool hasEmoji, bool canWrap})>[];
        void collect(Node cur, Map<String, String> curT) {
          final ws = curT['white-space'] ?? 'normal';
          final curCanWrap = ws != 'nowrap' && ws != 'pre' && curT['text-wrap-mode'] != 'nowrap';
          for (final kid in _inFlow(cur)) {
            if (kid is Run) {
              var part = kid.text.replaceAll(RegExp(r'[ \n\r\t\f]+'), ' ');
              if (spaced && part.startsWith(' ')) part = part.substring(1);
              if (part.isEmpty) continue;
              spaced = part.endsWith(' ');
              final sh = _transformText(part, curT);
              final em = _Text._emoji.hasMatch(sh);
              if (em) foundEmoji = true;
              rawFrags.add((text: sh, styleT: curT, node: cur, hasEmoji: em, canWrap: curCanWrap));
            } else if (kid is Node) {
              collect(kid, kid.text ?? curT);
            }
          }
        }

        collect(linkNode, linkT);
        final res = <X>[];
        final curWord = <({String text, Map<String, String> styleT, Node node, bool hasEmoji, bool canWrap})>[];
        var curWordEndsWordChar = prevWordChar;
        var lastFlushedWordChar = false;
        void flushWord() {
          if (curWord.isEmpty) return;
          final wrapsWord = curWord.every((f) => f.canWrap);
          final lastText = curWord.last.text;
          lastFlushedWordChar = lastText.isNotEmpty &&
              isWordChar(lastText.codeUnitAt(lastText.length - 1)) &&
              !isCjk(lastText.codeUnitAt(lastText.length - 1));
          final w = _ownerOf(
            linkNode,
            _tapOf(
              linkNode,
              buildWordWidget(
                [for (final f in curWord) (text: f.text, styleT: f.styleT, node: f.node, hasEmoji: f.hasEmoji)],
                wrapsWord: wrapsWord,
              ),
            ),
          );
          res.add(
            Call(
              'WidgetSpan',
              named: {
                'alignment': const Lit('PlaceholderAlignment.baseline'),
                'baseline': const Lit('TextBaseline.alphabetic'),
                'child': w,
              },
            )..sourceNode = linkNode,
          );
          curWord.clear();
          curWordEndsWordChar = false;
        }

        for (final f in rawFrags) {
          if (!f.canWrap) {
            curWord.add(f);
            if (f.text.isNotEmpty) {
              final cu = f.text.codeUnitAt(f.text.length - 1);
              curWordEndsWordChar = isWordChar(cu) && !isCjk(cu);
            }
            continue;
          }
          for (final m in RegExp(r'[ \t\n]+|\u200B+|[^ \t\n\u200B]+').allMatches(f.text)) {
            final tok = m[0]!;
            if (tok.startsWith('\u200B')) {
              flushWord();
              curWordEndsWordChar = false;
              lastFlushedWordChar = false;
              res.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
            } else if (tok.trim().isEmpty) {
              flushWord();
              curWordEndsWordChar = false;
              lastFlushedWordChar = false;
              res.add(Call('TextSpan', named: {'text': Lit(str(tok))}));
            } else {
              final sp = splitSoftWord(tok, prevWordChar: curWordEndsWordChar);
              for (var pi = 0; pi < sp.pieces.length; pi++) {
                final piece = sp.pieces[pi];
                curWord.add((
                  text: piece,
                  styleT: f.styleT,
                  node: f.node,
                  hasEmoji: _Text._emoji.hasMatch(piece),
                  canWrap: f.canWrap,
                ));
                if (pi < sp.pieces.length - 1 || sp.trailingBreak) {
                  flushWord();
                  lastFlushedWordChar = false;
                  res.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
                } else {
                  curWordEndsWordChar = sp.endsWordChar;
                }
              }
            }
          }
        }
        flushWord();
        return (spans: res, lastEndedWordChar: lastFlushedWordChar);
      }

      X wrapDecoratedSlice(
        X child,
        Node kn,
        List<Call> decs,
        Edges pad,
        Edges bor, {
        required bool isFirst,
        required bool isLast,
      }) {
        final vertTop = pad.t + bor.t;
        final vertBot = pad.b + bor.b;
        final pieceBor = Edges(isFirst ? bor.l : 0, bor.t, isLast ? bor.r : 0, bor.b);
        final List<Call> pieceDecs;
        if (bor.isZero) {
          pieceDecs = decs;
        } else {
          final bgRaw = kn['background-color'];
          final bgArgb = bgRaw == null ? null : _paintColorArgb(kn, bgRaw);
          final hasBg = !_bgColorClippedToText(kn) && bgArgb != null && (bgArgb >>> 24) > 0;
          final (radius, rounded) = _radius(kn);
          final pieceBorder = pieceBor.isZero ? null : _borderX(kn, pieceBor, rounded);
          pieceDecs = _inlineBoxDecorations(
            kn,
            paintColor: hasBg,
            bgRaw: bgRaw,
            border: pieceBorder,
            radius: radius,
            asPropColor: true,
          );
        }
        if (vertTop == 0 && vertBot == 0) {
          final piecePad = Edges(isFirst ? pad.l : 0, 0, isLast ? pad.r : 0, 0);
          X res = piecePad.isZero ? child : Call('Padding', named: {'padding': _insets(piecePad, of: kn), 'child': child});
          for (var j = pieceDecs.length - 1; j >= 0; j--) {
            res = Call('DecoratedBox', named: {'decoration': pieceDecs[j], 'child': res});
          }
          return res;
        }
        // Non-inflating vertical inline box paint: CSS inline vertical padding
        // and borders extend visually above/below the glyph content box without
        // expanding the line-box height (CSS 2.1 §10.6.1).
        final horizInset = Edges(isFirst ? (pad.l + bor.l) : 0, 0, isLast ? (pad.r + bor.r) : 0, 0);
        final inner =
            horizInset.isZero ? child : Call('Padding', named: {'padding': _insets(horizInset, of: kn), 'child': child});
        X bg = Call('SizedBox.expand');
        for (var j = pieceDecs.length - 1; j >= 0; j--) {
          bg = Call('DecoratedBox', named: {'decoration': pieceDecs[j], 'child': bg});
        }
        return Call(
          'Stack',
          named: {
            'clipBehavior': const Lit('Clip.none'),
            'children': ListX([
              Call(
                'Positioned',
                named: {
                  'left': const Lit('0'),
                  'right': const Lit('0'),
                  'top': vertTop == 0 ? const Lit('0') : nx(-vertTop),
                  'bottom': vertBot == 0 ? const Lit('0') : nx(-vertBot),
                  'child': bg,
                },
              ),
              inner,
            ]),
          },
        );
      }

      Call? peekFirstWidgetSpan(List<X> list) {
        if (list.isEmpty) return null;
        final first = list.first;
        if (isBaselineWidgetSpan(first)) return first as Call;
        if (first is Call && first.name == 'TextSpan' && first.named['children'] is ListX) {
          return peekFirstWidgetSpan((first.named['children'] as ListX).items);
        }
        return null;
      }

      Call? removeFirstWidgetSpan(List<X> list) {
        if (list.isEmpty) return null;
        final first = list.first;
        if (isBaselineWidgetSpan(first)) return list.removeAt(0) as Call;
        if (first is Call && first.name == 'TextSpan' && first.named['children'] is ListX) {
          final inner = (first.named['children'] as ListX).items;
          final got = removeFirstWidgetSpan(inner);
          if (got != null) {
            if (inner.isEmpty) {
              list.removeAt(0);
            } else {
              first.setNamed('children', ListX(inner));
            }
          }
          return got;
        }
        return null;
      }

      Call? removeLastWidgetSpan(List<X> list) {
        if (list.isEmpty) return null;
        final last = list.last;
        if (isBaselineWidgetSpan(last)) return list.removeLast() as Call;
        if (last is Call && last.name == 'TextSpan' && last.named['children'] is ListX) {
          final inner = (last.named['children'] as ListX).items;
          final got = removeLastWidgetSpan(inner);
          if (got != null) {
            if (inner.isEmpty) {
              list.removeLast();
            } else {
              last.setNamed('children', ListX(inner));
            }
          }
          return got;
        }
        return null;
      }

      List<X> buildSpans(
        List<Kid> items,
        Map<String, String> parentT,
        Node parentNode, {
        Node? activeLink,
        bool prevWordChar = false,
      }) {
        final out = <X>[];
        var leadWordChar = prevWordChar;
        for (var itemIdx = 0; itemIdx < items.length; itemIdx++) {
          final k = items[itemIdx];
          if (k is Run) {
            var part = k.text.replaceAll(RegExp(r'[ \n\r\t\f]+'), ' ');
            if (spaced && part.startsWith(' ')) part = part.substring(1);
            if (part.isEmpty) continue;
            final runLeadWc = leadWordChar;
            leadWordChar = false;
            spaced = part.endsWith(' ');
            final partHasEmoji = _Text._emoji.hasMatch(part);
            if (partHasEmoji) foundEmoji = true;
            final runClip = _nearestTextClip(parentNode);
            final runFillArgb = _effectiveTextFillArgb(parentT, node: parentNode);
            if (runClip != null &&
                !runClip.wholeBox &&
                runFillArgb != null &&
                (runFillArgb >>> 24) == 0 &&
                part.trim().isNotEmpty) {
              tailLinkSpan = null;
              tailLinkEndedWordChar = false;
              plainTrail.clear();
              final grads = _textClipGradients(runClip.owner, runClip.layers);
              final emojiParts = _Text._emojiParts(part, primary: _face(parentT));
              final hasNonEmoji = emojiParts.any((p) => !p.$2 && p.$1.trim().isNotEmpty);
              if (grads.isNotEmpty && hasNonEmoji) {
                final ws = parentT['white-space'] ?? 'normal';
                final canWrap = ws != 'nowrap' && ws != 'pre' && parentT['text-wrap-mode'] != 'nowrap';
                final ownerSlices = _ownerClipSlices(runClip.owner, parentT);
                final partLeadStr = part.substring(0, part.length - part.trimLeft().length);
                final partLeadAdv = _runAdvance(partLeadStr, parentT, node: parentNode);
                final fallbackAdv = _runAdvance(part.trim(), parentT, node: parentNode);
                final ownerTotal = ownerSlices.totalAdv > 0 ? ownerSlices.totalAdv : fallbackAdv;
                final runVisStart = ownerSlices.runVisStart[k] ?? 0.0;
                final stripClipLh = _lineHeightPx(parentT) <= line + 0.01;
                if (canWrap && RegExp(r'[ \t\n]').hasMatch(part)) {
                  var advOffset = 0.0;
                  for (final m in RegExp(r'[ \t\n]+|[^ \t\n]+').allMatches(part)) {
                    final tok = m[0]!;
                    final tokStartAdv = advOffset;
                    final tokAdv = _runAdvance(tok, parentT, node: parentNode);
                    advOffset += tokAdv;
                    if (tok.trim().isEmpty) {
                      out.add(Call('TextSpan', named: {'text': Lit(str(tok))}));
                      continue;
                    }
                    final tokEmoji = _Text._emojiParts(tok, primary: _face(parentT));
                    final tokHasNonEmoji = tokEmoji.any((p) => !p.$2 && p.$1.trim().isNotEmpty);
                    if (!tokHasNonEmoji) {
                      final emojiSt = {..._inEmojiFace(parentT), 'color': '#000000', '_raw-fill': '1'}
                        ..remove('-webkit-text-fill-color');
                      if (activeLink != null) {
                        final w = _ownerOf(
                          activeLink,
                          _tapOf(
                            activeLink,
                            Call(
                              'Text',
                              pos: [Lit(str(tok))],
                              named: {'style': _textStyle(linkTextStyleMap(emojiSt), emoji: true, node: parentNode)},
                            ),
                          ),
                        );
                        out.add(
                          Call(
                            'WidgetSpan',
                            named: {
                              'alignment': const Lit('PlaceholderAlignment.baseline'),
                              'baseline': const Lit('TextBaseline.alphabetic'),
                              'child': w,
                            },
                          ),
                        );
                      } else {
                        out.add(
                          Call(
                            'TextSpan',
                            named: {
                              'text': Lit(str(tok)),
                              'style': _spanStyle(emojiSt, parentT, true, node: parentNode, parentNode: parentNode),
                            },
                          ),
                        );
                      }
                      continue;
                    }
                    final runParts = <(String, Map<String, String>)>[];
                    final runNodes = <Map<String, String>, Node>{};
                    for (final (sub, isEmoji) in tokEmoji) {
                      final st = isEmoji ? _inEmojiFace(parentT) : parentT;
                      runNodes[st] = parentNode;
                      runParts.add((sub, st));
                    }
                    final absStart = runVisStart + (tokStartAdv - partLeadAdv);
                    final sa = ownerTotal > 0 ? (absStart / ownerTotal).clamp(0.0, 1.0) : 0.0;
                    final sb = ownerTotal > 0 ? ((absStart + tokAdv) / ownerTotal).clamp(0.0, 1.0) : 1.0;
                    X masked = _buildClippedRunWidget(
                      runClip.owner,
                      grads,
                      runParts,
                      parentT,
                      emoji: partHasEmoji,
                      runNodes: runNodes,
                      parentNode: parentNode,
                      wraps: true,
                      sliceStart: sa,
                      sliceEnd: sb,
                      stripLineHeight: stripClipLh,
                      rawLayers: runClip.layers,
                    );
                    if (activeLink != null) masked = _ownerOf(activeLink, _tapOf(activeLink, masked));
                    out.add(
                      Call(
                        'WidgetSpan',
                        named: {
                          'alignment': const Lit('PlaceholderAlignment.baseline'),
                          'baseline': const Lit('TextBaseline.alphabetic'),
                          'child': masked,
                        },
                      ),
                    );
                  }
                  continue;
                }
                final runParts = <(String, Map<String, String>)>[];
                final runNodes = <Map<String, String>, Node>{};
                for (final (sub, isEmoji) in emojiParts) {
                  final st = isEmoji ? _inEmojiFace(parentT) : parentT;
                  runNodes[st] = parentNode;
                  runParts.add((sub, st));
                }
                final visAdv = _runAdvance(part.trim(), parentT, node: parentNode);
                final sa = ownerTotal > 0 ? (runVisStart / ownerTotal).clamp(0.0, 1.0) : 0.0;
                final sb = ownerTotal > 0 ? ((runVisStart + visAdv) / ownerTotal).clamp(0.0, 1.0) : 1.0;
                X masked = _buildClippedRunWidget(
                  runClip.owner,
                  grads,
                  runParts,
                  parentT,
                  emoji: partHasEmoji,
                  runNodes: runNodes,
                  parentNode: parentNode,
                  wraps: canWrap,
                  sliceStart: sa,
                  sliceEnd: sb,
                  stripLineHeight: stripClipLh,
                  rawLayers: runClip.layers,
                );
                if (activeLink != null) masked = _ownerOf(activeLink, _tapOf(activeLink, masked));
                out.add(
                  Call(
                    'WidgetSpan',
                    named: {
                      'alignment': const Lit('PlaceholderAlignment.baseline'),
                      'baseline': const Lit('TextBaseline.alphabetic'),
                      'child': masked,
                    },
                  ),
                );
                continue;
              }
              if (!hasNonEmoji && partHasEmoji) {
                final emojiSt = {..._inEmojiFace(parentT), 'color': '#000000', '_raw-fill': '1'}
                  ..remove('-webkit-text-fill-color');
                if (activeLink != null) {
                  final w = _ownerOf(
                    activeLink,
                    _tapOf(
                      activeLink,
                      Call(
                        'Text',
                        pos: [Lit(str(part))],
                        named: {'style': _textStyle(linkTextStyleMap(emojiSt), emoji: true, node: parentNode)},
                      ),
                    ),
                  );
                  out.add(
                    Call(
                      'WidgetSpan',
                      named: {
                        'alignment': const Lit('PlaceholderAlignment.baseline'),
                        'baseline': const Lit('TextBaseline.alphabetic'),
                        'child': w,
                      },
                    ),
                  );
                } else {
                  out.add(
                    Call(
                      'TextSpan',
                      named: {
                        'text': Lit(str(part)),
                        'style': _spanStyle(emojiSt, parentT, true, node: parentNode, parentNode: parentNode),
                      },
                    ),
                  );
                }
                continue;
              }
            }
            if (activeLink != null && part.trim().isNotEmpty) {
              final ws = parentT['white-space'] ?? 'normal';
              final canWrap = ws != 'nowrap' && ws != 'pre' && parentT['text-wrap-mode'] != 'nowrap';
              X linkedWord(String tok, {required bool wrapsWord}) => _ownerOf(
                activeLink,
                _tapOf(
                  activeLink,
                  buildWordWidget(
                    [(text: tok, styleT: parentT, node: parentNode, hasEmoji: _Text._emoji.hasMatch(tok))],
                    wrapsWord: wrapsWord,
                  ),
                ),
              );

              if (canWrap) {
                var firstTok = true;
                for (final m in RegExp(r'[ \t\n]+|\u200B+|[^ \t\n\u200B]+').allMatches(part)) {
                  final tok = m[0]!;
                  if (tok.startsWith('\u200B')) {
                    tailLinkSpan = null;
                    tailLinkEndedWordChar = false;
                    plainTrail.clear();
                    out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
                    firstTok = false;
                    continue;
                  }
                  if (tok.trim().isEmpty) {
                    tailLinkSpan = null;
                    tailLinkEndedWordChar = false;
                    plainTrail.clear();
                    out.add(Call('TextSpan', named: {'text': Lit(str(tok))}));
                    firstTok = false;
                    continue;
                  }
                  final prevWc = firstTok
                      ? (tailLinkSpan != null ? tailLinkEndedWordChar : (runLeadWc || trailEndsWordChar(plainTrail)))
                      : false;
                  final sp = splitSoftWord(tok, prevWordChar: prevWc);
                  for (var pi = 0; pi < sp.pieces.length; pi++) {
                    final piece = sp.pieces[pi];
                    final w = linkedWord(piece, wrapsWord: true);
                    final breakAfter = pi < sp.pieces.length - 1 || sp.trailingBreak;
                    if (firstTok && pi == 0 && tailLinkSpan != null) {
                      mergeIntoWidgetSpan(tailLinkSpan!, w, prepend: false, rtl: _rtl(parentNode));
                      if (breakAfter) {
                        out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
                        tailLinkSpan = null;
                        tailLinkEndedWordChar = false;
                      } else {
                        tailLinkEndedWordChar = sp.endsWordChar;
                      }
                    } else {
                      final wsCall = Call(
                        'WidgetSpan',
                        named: {
                          'alignment': const Lit('PlaceholderAlignment.baseline'),
                          'baseline': const Lit('TextBaseline.alphabetic'),
                          'child': w,
                        },
                      )..sourceNode = activeLink;
                      if (firstTok && pi == 0 && plainTrail.isNotEmpty) {
                        final popped = popPlainPrefix(plainTrail, out);
                        plainTrail.clear();
                        if (popped.frags.isNotEmpty) {
                          final prefixW = buildWordWidget(
                            [for (final f in popped.frags) (text: f.text, styleT: f.styleT, node: f.node, hasEmoji: f.hasEmoji)],
                            wrapsWord: popped.frags.every((f) => f.canWrap),
                          );
                          mergeIntoWidgetSpan(wsCall, prefixW, prepend: true, rtl: _rtl(parentNode));
                          mergedPrefixSpan = wsCall;
                        } else if (popped.endedHyphen) {
                          out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
                        }
                      } else {
                        plainTrail.clear();
                      }
                      out.add(wsCall);
                      if (breakAfter) {
                        out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
                        tailLinkSpan = null;
                        tailLinkEndedWordChar = false;
                      } else {
                        tailLinkSpan = wsCall;
                        tailLinkEndedWordChar = sp.endsWordChar;
                      }
                    }
                  }
                  firstTok = false;
                }
                continue;
              }
              final w = linkedWord(part, wrapsWord: false);
              if (tailLinkSpan != null && !part.startsWith(' ')) {
                plainTrail.clear();
                mergeIntoWidgetSpan(tailLinkSpan!, w, prepend: false, rtl: _rtl(parentNode));
                final cu = part.isNotEmpty ? part.codeUnitAt(part.length - 1) : 0;
                tailLinkEndedWordChar = part.isNotEmpty && isWordChar(cu) && !isCjk(cu);
              } else {
                final wsCall = Call(
                  'WidgetSpan',
                  named: {
                    'alignment': const Lit('PlaceholderAlignment.baseline'),
                    'baseline': const Lit('TextBaseline.alphabetic'),
                    'child': w,
                  },
                )..sourceNode = activeLink;
                if (!part.startsWith(' ') && plainTrail.isNotEmpty) {
                  final popped = popPlainPrefix(plainTrail, out);
                  plainTrail.clear();
                  if (popped.frags.isNotEmpty) {
                    final prefixW = buildWordWidget(
                      [for (final f in popped.frags) (text: f.text, styleT: f.styleT, node: f.node, hasEmoji: f.hasEmoji)],
                      wrapsWord: popped.frags.every((f) => f.canWrap),
                    );
                    mergeIntoWidgetSpan(wsCall, prefixW, prepend: true, rtl: _rtl(parentNode));
                    mergedPrefixSpan = wsCall;
                  }
                } else {
                  plainTrail.clear();
                }
                out.add(wsCall);
                tailLinkSpan = wsCall;
                final cu = part.isNotEmpty ? part.codeUnitAt(part.length - 1) : 0;
                tailLinkEndedWordChar = part.isNotEmpty && isWordChar(cu) && !isCjk(cu);
              }
              continue;
            }
            if (activeLink != null) {
              // Whitespace-only run inside activeLink.
              tailLinkSpan = null;
              tailLinkEndedWordChar = false;
              plainTrail.clear();
              out.add(Call('TextSpan', named: {'text': Lit(str(part))}));
              continue;
            }
            final runWs = parentT['white-space'] ?? 'normal';
            final runCanWrap = runWs != 'nowrap' && runWs != 'pre' && parentT['text-wrap-mode'] != 'nowrap';
            if (tailLinkSpan != null) {
              if (part.startsWith(' ')) {
                tailLinkSpan = null;
                tailLinkEndedWordChar = false;
              } else {
                final brk = runCanWrap ? firstSoftBreak(part, prevWordChar: tailLinkEndedWordChar) : null;
                final leadWord = brk == null ? part : part.substring(0, brk.$1);
                final rest = brk == null ? '' : part.substring(brk.$1);
                if (leadWord.isNotEmpty) {
                  final suffixW = buildWordWidget(
                    [(text: leadWord, styleT: parentT, node: parentNode, hasEmoji: _Text._emoji.hasMatch(leadWord))],
                    wrapsWord: runCanWrap,
                  );
                  mergeIntoWidgetSpan(tailLinkSpan!, suffixW, prepend: false, rtl: _rtl(parentNode));
                }
                if (brk != null && brk.$2) {
                  // Ended on a legal intra-word hyphen break: detach tailLinkSpan and keep break opportunity.
                  out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
                  tailLinkSpan = null;
                  tailLinkEndedWordChar = false;
                  if (rest.isEmpty) continue;
                  part = rest;
                } else if (rest.isEmpty) {
                  if (leadWord.isNotEmpty) {
                    tailLinkEndedWordChar = isWordChar(leadWord.codeUnitAt(leadWord.length - 1));
                  }
                  continue;
                } else {
                  tailLinkSpan = null;
                  tailLinkEndedWordChar = false;
                  part = rest;
                }
              }
            }
            if (part.startsWith(' ')) plainTrail.clear();
            final plainSpan = Call('TextSpan', named: {'text': Lit(str(part))});
            out.add(plainSpan);
            plainTrail.add((
              list: out,
              index: out.length - 1,
              text: part,
              styleT: parentT,
              node: parentNode,
              hasEmoji: _Text._emoji.hasMatch(part),
              canWrap: runCanWrap,
            ));
            continue;
          }
          final kn = k as Node;
          if (kn.tag == 'br') {
            tailLinkSpan = null;
            tailLinkEndedWordChar = false;
            plainTrail.clear();
            out.add(Call('TextSpan', named: {'text': Lit(str('\n'))}));
            spaced = true;
            continue;
          }
          if (kn.tag == 'wbr') {
            tailLinkSpan = null;
            tailLinkEndedWordChar = false;
            plainTrail.clear();
            out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
            continue;
          }
          if (_floated(kn)) {
            tailLinkSpan = null;
            tailLinkEndedWordChar = false;
            plainTrail.clear();
            out.add(Call('TextSpan', named: {'text': Lit(str('\uFFFC'))}));
            continue;
          }
          if (_atomic(kn)) {
            tailLinkSpan = null;
            tailLinkEndedWordChar = false;
            plainTrail.clear();
            X child = _box(kn, const Ctx(Parent.row));
            if (!_contentWide(child)) child = Call('IntrinsicWidth', named: {'child': child});
            final m = _marginEdges(kn);
            if (!m.isZero) child = _pad(m, child);
            if (activeLink != null &&
                !(kn.tag == 'a' && kn.attrs.containsKey('href')) &&
                (kn.callback == null || kn.callback!.isEmpty)) {
              child = _ownerOf(activeLink, _tapOf(activeLink, child));
            }
            final va = kn['vertical-align'] ?? 'baseline';
            final (pa, _, _, pxh) = _fontBox(parentT);
            var align = (_baselineAtBottom(kn) || kn.tag == 'img')
                ? 'PlaceholderAlignment.aboveBaseline'
                : 'PlaceholderAlignment.baseline';
            if (va == 'middle') {
              align = 'PlaceholderAlignment.baseline';
              final halfX = double.parse(((pxh ?? (px(parentT['font-size']) ?? 16) / 2) / 2).toStringAsFixed(3));
              child = Call('MiddleBaseline', named: {'over': nx(halfX), 'child': child});
            } else if (va == 'text-top') {
              align = 'PlaceholderAlignment.baseline';
              child = Call('TopBaseline', named: {'at': nx(pa), 'child': child});
            } else if (va == 'top') {
              align = 'PlaceholderAlignment.top';
            } else if (va == 'bottom' || va == 'text-bottom') {
              align = 'PlaceholderAlignment.bottom';
            }
            out.add(
              Call(
                'WidgetSpan',
                named: {
                  'alignment': Lit(align),
                  'baseline': (align == 'PlaceholderAlignment.baseline' || align == 'PlaceholderAlignment.aboveBaseline')
                      ? const Lit('TextBaseline.alphabetic')
                      : null,
                  'child': child,
                },
              ),
            );
            spaced = false;
            continue;
          }
          // Inline element (`<span>`, `<a>`, `<mark>`, `<code>`, etc.): preserve
          // style deltas and box frames (`InlineFrameSpan` + `edgeSpan`) across
          // wrapped lines.
          final kt = kn.text ?? parentT;
          final isLinkEl = !options.referenceOnly && kn.tag == 'a' && kn.attrs.containsKey('href');
          final nextLink = isLinkEl ? kn : activeLink;
          final Edges pad = _padding(kn), bor = _border(kn), mar = _marginEdges(kn);
          final prevSpaced = spaced;
          final prevUse = _useNode;
          _useNode = kn;
          final Tok? styleTok;
          final List<Call> decs;
          var liftedUpper = false;
          List<X>? liftedKids;
          try {
            final bgRaw = kn['background-color'];
            final bgArgb = bgRaw == null ? null : _paintColorArgb(kn, bgRaw);
            final hasBg = !_bgColorClippedToText(kn) && bgArgb != null && (bgArgb >>> 24) > 0;
            final (radius, rounded) = _radius(kn);
            final border = bor.isZero ? null : _borderX(kn, bor, rounded);
            final selfMasked = !options.referenceOnly && _canInlineSelfMaskedSpan(kn, parentT);
            final firstTextIdx = selfMasked ? _firstUnoccludedTextLayerIndex(kn) : null;
            final canLiftUpper = selfMasked &&
                pad.t == 0 &&
                pad.b == 0 &&
                bor.t == 0 &&
                bor.b == 0 &&
                firstTextIdx != null &&
                firstTextIdx > 0;
            final upperDecs = canLiftUpper
                ? _inlineBoxDecorations(
                    kn,
                    paintColor: false,
                    bgRaw: null,
                    border: null,
                    radius: radius,
                    maxIndex: firstTextIdx,
                  )
                : const <Call>[];
            if (upperDecs.isNotEmpty) {
              final layers = _textClipLayers(kn, includeUpper: false)!;
              final grads = _textClipGradients(kn, layers);
              if (grads.isNotEmpty) {
                final spanRuns = <(String, Map<String, String>)>[];
                final spanNodes = <Map<String, String>, Node>{};
                var spanEmoji = false;
                void collectRuns(Node cur, Map<String, String> curT) {
                  for (final kid in _inFlow(cur)) {
                    if (kid is Run) {
                      var part = kid.text.replaceAll(RegExp(r'[ \n\r\t\f]+'), ' ');
                      if (spaced && part.startsWith(' ')) part = part.substring(1);
                      if (part.isEmpty) continue;
                      spaced = part.endsWith(' ');
                      final sh = _transformText(part, curT);
                      if (_Text._emoji.hasMatch(sh)) {
                        spanEmoji = true;
                        foundEmoji = true;
                      }
                      for (final (sub, isEm) in _Text._emojiParts(sh, primary: _face(curT))) {
                        final st = isEm ? _inEmojiFace(curT) : curT;
                        spanNodes[st] = cur;
                        spanRuns.add((sub, st));
                      }
                    } else if (kid is Node) {
                      collectRuns(kid, kid.text ?? curT);
                    }
                  }
                }

                collectRuns(kn, kt);
                if (spanRuns.isNotEmpty) {
                  final kWs = kt['white-space'] ?? 'normal';
                  final kWraps = kWs != 'nowrap' && kWs != 'pre' && kt['text-wrap-mode'] != 'nowrap';
                  X masked = _buildClippedRunWidget(
                    kn,
                    grads,
                    spanRuns,
                    kt,
                    emoji: spanEmoji,
                    runNodes: spanNodes,
                    parentNode: kn,
                    wraps: kWraps,
                    stripLineHeight: _lineHeightPx(kt) <= line + 0.01,
                    rawLayers: layers,
                  );
                  final horizInset = pad + bor;
                  if (!horizInset.isZero) {
                    masked = Call('Padding', named: {'padding': _insets(horizInset, of: kn), 'child': masked});
                  }
                  for (final d in upperDecs) {
                    masked = Call(
                      'DecoratedBox',
                      named: {'position': const Lit('DecorationPosition.foreground'), 'decoration': d, 'child': masked},
                    );
                  }
                  if (border != null) {
                    masked = Call(
                      'DecoratedBox',
                      named: {
                        'position': const Lit('DecorationPosition.foreground'),
                        'decoration': Call('BoxDecoration', named: {'border': border, 'borderRadius': radius}),
                        'child': masked,
                      },
                    );
                  }
                  if (nextLink != null) {
                    masked = _ownerOf(nextLink, _tapOf(nextLink, masked));
                  }
                  liftedKids = [
                    Call(
                      'WidgetSpan',
                      named: {
                        'alignment': const Lit('PlaceholderAlignment.baseline'),
                        'baseline': const Lit('TextBaseline.alphabetic'),
                        'child': masked,
                      },
                    ),
                  ];
                  liftedUpper = true;
                }
              }
            }
            decs = liftedUpper
                ? _inlineBoxDecorations(
                    kn,
                    paintColor: hasBg,
                    bgRaw: bgRaw,
                    border: null,
                    radius: radius,
                    asPropColor: true,
                    minIndex: firstTextIdx ?? 0,
                  )
                : _inlineBoxDecorations(
                    kn,
                    paintColor: hasBg,
                    bgRaw: bgRaw,
                    border: border,
                    radius: radius,
                    asPropColor: true,
                  );
          } finally {
            _useNode = prevUse;
          }
          final unframed = decs.isEmpty && pad.isZero && bor.isZero && mar.isZero && !liftedUpper;
          final hasLinkChild = !options.referenceOnly && !isLinkEl && activeLink == null && containsLinkDescendant(kn);
          final canSliceDecorated = !liftedUpper &&
              decs.isNotEmpty &&
              mar.isZero &&
              !decs.any((d) => d.name == 'GradientBand');
          final willFlattenLink = isLinkEl && activeLink == null && canFlattenLinkKids(kn);
          final nodeLeadWc = leadWordChar;
          leadWordChar = false;
          final startsAfterWordChar = !prevSpaced &&
              (tailLinkSpan != null
                  ? tailLinkEndedWordChar
                  : (nodeLeadWc || trailEndsWordChar(plainTrail)));
          final isolateTrail = !unframed || willFlattenLink;
          final savedTail = tailLinkSpan;
          final savedTailWc = tailLinkEndedWordChar;
          final savedPlainTrail = isolateTrail ? List.of(plainTrail) : null;
          if (isolateTrail) {
            tailLinkSpan = null;
            tailLinkEndedWordChar = false;
            plainTrail.clear();
          }
          var flatLastWc = false;
          final List<X> kidsOut;
          if (liftedKids != null) {
            kidsOut = liftedKids;
          } else if (willFlattenLink) {
            final flat = buildFlattenedLinkSpans(kn, kt, prevWordChar: startsAfterWordChar);
            kidsOut = flat.spans;
            flatLastWc = flat.lastEndedWordChar;
          } else {
            kidsOut = buildSpans(_inFlow(kn), kt, kn, activeLink: nextLink, prevWordChar: startsAfterWordChar);
            flatLastWc = tailLinkEndedWordChar;
          }
          if (kidsOut.isEmpty) {
            if (isolateTrail) {
              tailLinkSpan = savedTail;
              tailLinkEndedWordChar = savedTailWc;
              if (savedPlainTrail != null) plainTrail.addAll(savedPlainTrail);
            }
            continue;
          }
          final prevUseStyle = _useNode;
          _useNode = kn;
          try {
            styleTok = _spanStyle(kt, parentT, foundEmoji, node: kn, parentNode: parentNode);
          } finally {
            _useNode = prevUseStyle;
          }
          var leadEdge = liftedUpper ? mar.l : (mar.l + bor.l + pad.l);
          var trailEdge = liftedUpper ? mar.r : (mar.r + bor.r + pad.r);
          var remDecs = decs;
          if (isLinkEl && activeLink == null && unframed && leadEdge == 0 && trailEdge == 0) {
            if (mergedPrefixSpan != null && identical(kidsOut.first, mergedPrefixSpan)) {
              final hoistedFirst = (kidsOut.removeAt(0) as Call)..sourceNode = kn;
              mergedPrefixSpan = null;
              out.add(hoistedFirst);
              if (kidsOut.isEmpty) {
                tailLinkSpan = spaced ? null : hoistedFirst;
                tailLinkEndedWordChar = spaced ? false : flatLastWc;
                continue;
              }
            } else if (!prevSpaced && isBaselineWidgetSpan(kidsOut.first)) {
              if (savedTail != null && isolateTrail) {
                final firstChild = (kidsOut.removeAt(0) as Call).named['child']!;
                mergeIntoWidgetSpan(savedTail, firstChild, prepend: false, rtl: _rtl(parentNode));
                if (kidsOut.isEmpty) {
                  tailLinkSpan = spaced ? null : savedTail;
                  tailLinkEndedWordChar = spaced ? false : flatLastWc;
                  continue;
                }
              } else if (savedPlainTrail != null && savedPlainTrail.isNotEmpty) {
                final popped = popPlainPrefix(savedPlainTrail, out);
                if (popped.frags.isNotEmpty) {
                  final prefixW = buildWordWidget(
                    [for (final f in popped.frags) (text: f.text, styleT: f.styleT, node: f.node, hasEmoji: f.hasEmoji)],
                    wrapsWord: popped.frags.every((f) => f.canWrap),
                  );
                  final firstWs = (kidsOut.removeAt(0) as Call)..sourceNode = kn;
                  mergeIntoWidgetSpan(firstWs, prefixW, prepend: true, rtl: _rtl(parentNode));
                  out.add(firstWs);
                  if (kidsOut.isEmpty) {
                    tailLinkSpan = spaced ? null : firstWs;
                    tailLinkEndedWordChar = spaced ? false : flatLastWc;
                    continue;
                  }
                } else if (popped.endedHyphen) {
                  out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
                }
              }
            }
            if (kidsOut.isEmpty) {
              if (spaced) {
                tailLinkSpan = null;
                tailLinkEndedWordChar = false;
              }
              continue;
            }
            Call? hoistedTail;
            if (!spaced && isBaselineWidgetSpan(kidsOut.last)) {
              hoistedTail = (kidsOut.removeLast() as Call)..sourceNode = kn;
            }
            if (kidsOut.isNotEmpty) {
              out.add(Call('TextSpan', named: {'style': styleTok, 'children': ListX(kidsOut)})..sourceNode = kn);
            }
            if (hoistedTail != null) {
              out.add(hoistedTail);
              tailLinkSpan = hoistedTail;
              tailLinkEndedWordChar = flatLastWc;
            } else {
              tailLinkSpan = null;
              tailLinkEndedWordChar = false;
            }
            continue;
          }
          // Decorated `<a href>`, decorated inner `<span>` inside `<a href>`,
          // or decorated `<span>` wrapping `<a href>`: preserve word continuity
          // across start/end boundaries by wrapping boundary & remaining link
          // `WidgetSpan`s with sliced `DecoratedBox` (non-inflating vertical
          // `Stack` when vertical padding/border is present) while keeping
          // inter-word spaces inside `InlineFrameSpan` for continuous highlights.
          if (canSliceDecorated && (isLinkEl || activeLink != null || hasLinkChild)) {
            var slicedStart = false;
            final firstWsPeek = peekFirstWidgetSpan(kidsOut);
            if (!prevSpaced && firstWsPeek != null) {
              final onlyOne = kidsOut.length == 1 && identical(kidsOut.single, firstWsPeek);
              if (savedTail != null) {
                final firstWs = removeFirstWidgetSpan(kidsOut)!;
                final decChild = wrapDecoratedSlice(firstWs.named['child']!, kn, decs, pad, bor, isFirst: true, isLast: onlyOne);
                mergeIntoWidgetSpan(savedTail, decChild, prepend: false, rtl: _rtl(parentNode));
                slicedStart = true;
                if (kidsOut.isEmpty) {
                  tailLinkSpan = spaced ? null : savedTail;
                  tailLinkEndedWordChar = spaced ? false : flatLastWc;
                  continue;
                }
              } else if (savedPlainTrail != null && savedPlainTrail.isNotEmpty) {
                final popped = popPlainPrefix(savedPlainTrail, out);
                if (popped.frags.isNotEmpty) {
                  final prefixW = buildWordWidget(
                    [for (final f in popped.frags) (text: f.text, styleT: f.styleT, node: f.node, hasEmoji: f.hasEmoji)],
                    wrapsWord: popped.frags.every((f) => f.canWrap),
                  );
                  final firstWs = removeFirstWidgetSpan(kidsOut)!..sourceNode = kn;
                  final decChild =
                      wrapDecoratedSlice(firstWs.named['child']!, kn, decs, pad, bor, isFirst: true, isLast: onlyOne);
                  firstWs.setNamed('child', decChild);
                  mergeIntoWidgetSpan(firstWs, prefixW, prepend: true, rtl: _rtl(parentNode));
                  mergedPrefixSpan = firstWs;
                  out.add(firstWs);
                  slicedStart = true;
                  if (kidsOut.isEmpty) {
                    tailLinkSpan = spaced ? null : firstWs;
                    tailLinkEndedWordChar = spaced ? false : flatLastWc;
                    continue;
                  }
                } else if (popped.endedHyphen) {
                  out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
                }
              }
            }
            Call? hoistedDecTail;
            if (!spaced && kidsOut.isNotEmpty) {
              final wasOnly = !slicedStart && kidsOut.length == 1 && isBaselineWidgetSpan(kidsOut.single);
              final tailWs = removeLastWidgetSpan(kidsOut);
              if (tailWs != null) {
                hoistedDecTail = tailWs..sourceNode = kn;
                final decChild =
                    wrapDecoratedSlice(hoistedDecTail.named['child']!, kn, decs, pad, bor, isFirst: wasOnly, isLast: true);
                hoistedDecTail.setNamed('child', decChild);
                trailEdge = 0;
              }
            }
            if (slicedStart) leadEdge = 0;
            // In `css_box` FloatText, `InlineFrameSpan` paints via `getBoxesForSelection`,
            // which skips `WidgetSpan` placeholders (painting only text/spaces). Wrap each
            // remaining link `WidgetSpan` with its own sliced `DecoratedBox` so every word
            // keeps exact background/border paint while `InlineFrameSpan` bridges spaces!
            var wrappedFirstInFrame = slicedStart;
            var wrappedLastInFrame = hoistedDecTail != null;
            void wrapNestedWidgetSpans(List<X> list, {required bool atStart, required bool atEnd}) {
              for (var ki = 0; ki < list.length; ki++) {
                final item = list[ki];
                final itemAtStart = atStart && ki == 0;
                final itemAtEnd = atEnd && ki == list.length - 1;
                if (isBaselineWidgetSpan(item)) {
                  final ws = item as Call;
                  final isFirstPiece = !slicedStart && itemAtStart;
                  final isLastPiece = hoistedDecTail == null && itemAtEnd;
                  ws.setNamed(
                    'child',
                    wrapDecoratedSlice(ws.named['child']!, kn, decs, pad, bor, isFirst: isFirstPiece, isLast: isLastPiece),
                  );
                  if (isFirstPiece) {
                    leadEdge = 0;
                    wrappedFirstInFrame = true;
                  }
                  if (isLastPiece) {
                    trailEdge = 0;
                    wrappedLastInFrame = true;
                  }
                } else if (item is Call && item.name == 'TextSpan' && item.named['children'] is ListX) {
                  wrapNestedWidgetSpans(
                    (item.named['children'] as ListX).items,
                    atStart: itemAtStart,
                    atEnd: itemAtEnd,
                  );
                }
              }
            }

            wrapNestedWidgetSpans(kidsOut, atStart: true, atEnd: true);
            final vert = Edges(0, pad.t + bor.t, 0, pad.b + bor.b);
            if ((wrappedFirstInFrame || wrappedLastInFrame) && !bor.isZero && kidsOut.isNotEmpty) {
              final bgRaw = kn['background-color'];
              final bgArgb = bgRaw == null ? null : _paintColorArgb(kn, bgRaw);
              final hasBg = !_bgColorClippedToText(kn) && bgArgb != null && (bgArgb >>> 24) > 0;
              final (radius, rounded) = _radius(kn);
              final remBor = Edges(wrappedFirstInFrame ? 0 : bor.l, bor.t, wrappedLastInFrame ? 0 : bor.r, bor.b);
              remDecs = _inlineBoxDecorations(
                kn,
                paintColor: hasBg,
                bgRaw: bgRaw,
                border: remBor.isZero ? null : _borderX(kn, remBor, rounded),
                radius: radius,
                asPropColor: true,
              );
            }
            if (kidsOut.isNotEmpty) {
              if (remDecs.isEmpty) {
                out.add(Call('TextSpan', named: {'style': styleTok, 'children': ListX(kidsOut)})..sourceNode = kn);
              } else {
                final (ka, kd, _, _) = _fontBox(kt);
                final frameKids = <X>[
                  if (leadEdge > 0) Call('edgeSpan', pos: [nx(leadEdge)], ctorConst: false),
                  ...kidsOut,
                  if (trailEdge > 0) Call('edgeSpan', pos: [nx(trailEdge)], ctorConst: false),
                ];
                Call frameSpan = Call(
                  'InlineFrameSpan',
                  named: {
                    'decoration': remDecs.last,
                    'insets': vert.isZero ? null : _insets(vert, of: kn),
                    'ascent': nx(ka),
                    'descent': nx(kd),
                    'style': styleTok,
                    'children': ListX(frameKids),
                  },
                );
                for (var j = remDecs.length - 2; j >= 0; j--) {
                  frameSpan = Call(
                    'InlineFrameSpan',
                    named: {
                      'decoration': remDecs[j],
                      'insets': vert.isZero ? null : _insets(vert, of: kn),
                      'ascent': nx(ka),
                      'descent': nx(kd),
                      'children': ListX([frameSpan]),
                    },
                  );
                }
                frameSpan.sourceNode = kn;
                out.add(frameSpan);
              }
            }
            if (hoistedDecTail != null) {
              out.add(hoistedDecTail);
              tailLinkSpan = hoistedDecTail;
              tailLinkEndedWordChar = flatLastWc;
            } else {
              tailLinkSpan = null;
              tailLinkEndedWordChar = false;
            }
            continue;
          }
          if (decs.isNotEmpty) {
            final (ka, kd, _, _) = _fontBox(kt);
            final vert = liftedUpper ? Edges.zero : Edges(0, pad.t + bor.t, 0, pad.b + bor.b);
            final horizMar = Edges(mar.l, 0, mar.r, 0);
            final frameKids = <X>[
              if (leadEdge > 0) Call('edgeSpan', pos: [nx(leadEdge)], ctorConst: false),
              ...kidsOut,
              if (trailEdge > 0) Call('edgeSpan', pos: [nx(trailEdge)], ctorConst: false),
            ];
            Call frameSpan = Call(
              'InlineFrameSpan',
              named: {
                'decoration': decs.last,
                'insets': vert.isZero ? null : _insets(vert, of: kn),
                'margin': horizMar.isZero ? null : _insets(horizMar, prop: 'margin', of: kn),
                'ascent': nx(ka),
                'descent': nx(kd),
                'style': styleTok,
                'children': ListX(frameKids),
              },
            );
            for (var j = decs.length - 2; j >= 0; j--) {
              frameSpan = Call(
                'InlineFrameSpan',
                named: {
                  'decoration': decs[j],
                  'insets': vert.isZero ? null : _insets(vert, of: kn),
                  'margin': horizMar.isZero ? null : _insets(horizMar, prop: 'margin', of: kn),
                  'ascent': nx(ka),
                  'descent': nx(kd),
                  'children': ListX([frameSpan]),
                },
              );
            }
            frameSpan.sourceNode = kn;
            out.add(frameSpan);
            tailLinkSpan = null;
            tailLinkEndedWordChar = false;
            plainTrail.clear();
          } else if (leadEdge > 0 || trailEdge > 0) {
            out.add(
              Call(
                'TextSpan',
                named: {
                  'style': styleTok,
                  'children': ListX([
                    if (leadEdge > 0) Call('edgeSpan', pos: [nx(leadEdge)], ctorConst: false),
                    ...kidsOut,
                    if (trailEdge > 0) Call('edgeSpan', pos: [nx(trailEdge)], ctorConst: false),
                  ]),
                },
              )..sourceNode = kn,
            );
            tailLinkSpan = null;
            tailLinkEndedWordChar = false;
            plainTrail.clear();
          } else if (kidsOut.length == 1 &&
              kidsOut.single is Call &&
              (kidsOut.single as Call).name == 'TextSpan' &&
              (kidsOut.single as Call).named['style'] == null &&
              (kidsOut.single as Call).named['children'] == null) {
            final single = kidsOut.single as Call;
            final collapsed = Call('TextSpan', named: {'text': single.named['text'], 'style': styleTok})..sourceNode = kn;
            out.add(collapsed);
            if (plainTrail.isNotEmpty && identical(plainTrail.last.list, kidsOut) && plainTrail.last.index == 0) {
              final prev = plainTrail.last;
              plainTrail[plainTrail.length - 1] = (
                list: out,
                index: out.length - 1,
                text: prev.text,
                styleT: prev.styleT,
                node: prev.node,
                hasEmoji: prev.hasEmoji,
                canWrap: prev.canWrap,
              );
            }
          } else if (liftedUpper && kidsOut.length == 1 && styleTok == null) {
            out.add(kidsOut.single);
            tailLinkSpan = null;
            tailLinkEndedWordChar = false;
            plainTrail.clear();
          } else {
            out.add(Call('TextSpan', named: {'style': styleTok, 'children': ListX(kidsOut)})..sourceNode = kn);
            if (liftedUpper) {
              tailLinkSpan = null;
              tailLinkEndedWordChar = false;
              plainTrail.clear();
            }
          }
        }
        return out;
      }

      final built = buildSpans(run, t, n);
      // Strip trailing collapsible space on the final text span.
      if (built.isNotEmpty && built.last is Call) {
        final last = built.last as Call;
        if (last.name == 'TextSpan' && last.named['text'] is Lit && last.named['children'] == null) {
          final raw = (last.named['text'] as Lit).code;
          if (raw.endsWith(" '") || raw.endsWith(' "')) {
            final trimmed = raw.substring(0, raw.length - 2) + raw[raw.length - 1];
            built[built.length - 1] = Call('TextSpan', named: {...last.named, 'text': Lit(trimmed)});
          }
        }
      }
      hasEmoji = foundEmoji;
      spanExpr = Call('TextSpan', named: {'children': ListX(built)});
    }
    final (a, d, _, _) = _fontBox(t);
    return Call(
      'FloatText',
      pos: [spanExpr],
      named: {
        'style': _textStyle(t, emoji: hasEmoji, node: options.referenceOnly ? null : n),
        'lineHeight': nx(line),
        'ascent': nx(a + ((line - a - d) / 2).floorToDouble()),
        'textDirection': _rtl(n) ? const Lit('TextDirection.rtl') : null,
        'textAlign': switch (t['text-align']) {
          'center' => const Lit('TextAlign.center'),
          'end' => const Lit('TextAlign.end'),
          'right' => const Lit('TextAlign.right'),
          'justify' => const Lit('TextAlign.justify'),
          _ => null,
        },
      },
    );
  }

  /// Plain blocks laid out by the FloatFlow above them, as flows nested in it.
  static final _nestedFlows = Expando<bool>('nestedFlow');

  /// A block container whose formatting context places floats, as a css_box
  /// FloatFlow: the floats taken out of the stack, clearance, the room a
  /// context of its own finds beside them, and the margins that collapse
  /// between the blocks, through empty ones and through the blocks nested in it.
  X _floatFlow(Node n, List<Kid> kids, {required bool nested}) {
    _usesCssBox = true;
    final slots = <X>[];
    var run = <Kid>[];
    final simple = _simpleFloatLines(n);
    void flush() {
      final words = run.any(
        (k) => k is Run ? k.text.trim().isNotEmpty : (options.referenceOnly ? (k as Node).tag == 'br' : !_floated(k as Node)),
      );
      if (simple && words) {
        slots.add(Call('FloatSlot', named: {'child': _floatParagraph(n, run)}));
        for (final k in run.whereType<Node>().where(_floated)) {
          slots.add(_floatSlot(k, onLine: true));
        }
      } else if (simple) {
        for (final k in run.whereType<Node>().where(_floated)) {
          slots.add(_floatSlot(k));
        }
      } else if (run.any((k) => k is! Run || k.text.trim().isNotEmpty)) {
        slots.add(Call('FloatSlot', named: {'child': _text(n, run)}));
      }
      run = [];
    }

    // At the root of a context the first and last blocks' margins that
    // collapse with the box's own are the box's ([_edgeChild]).
    final first = nested ? null : _edgeChild(n, true), last = nested ? null : _edgeChild(n, false);
    for (final k in kids) {
      if (k is Run || (k is Node && (_floated(k) ? simple : _inlineLike(k)))) {
        run.add(k);
        continue;
      }
      flush();
      slots.add(_floatSlot(k as Node, dropTop: k == first, dropBottom: k == last));
    }
    flush();
    return Call('FloatFlow', named: {'nested': nested ? const Lit('true') : null, 'children': ListX(slots)});
  }

  /// One child of a FloatFlow: how it floats or clears, its sizes and its
  /// margins, which the flow places and collapses rather than the child.
  X _floatSlot(Node c, {bool dropTop = false, bool dropBottom = false, bool onLine = false}) {
    final side = switch (c['float']) {
      'left' || 'inline-start' => 'FloatSide.left',
      'right' || 'inline-end' => 'FloatSide.right',
      _ => null,
    };
    final clear = switch (c['clear']) {
      'left' || 'inline-start' => 'FloatClear.left',
      'right' || 'inline-end' => 'FloatClear.right',
      'both' => 'FloatClear.both',
      _ => null,
    };
    final own = side == null && _ownContext(c);
    if (side == null && !own && (_simpleFloatLines(c) || _inFlow(c).any((k) => k is Node && !_inlineLike(k)))) {
      _nestedFlows[c] = true;
    }
    final keyword = switch (c['width']) {
      'min-content' => 'FloatWidth.minContent',
      'max-content' => 'FloatWidth.maxContent',
      'fit-content' || '-webkit-fit-content' => 'FloatWidth.fitContent',
      'stretch' || '-webkit-fill-available' => 'FloatWidth.stretch',
      _ => null,
    };
    // A length is the border box; a share is of the flow's content width,
    // the child's content box under `content-box` (FloatSlot.contentBox).
    (X?, X?) size(String p, bool horizontal) {
      final raw = parseLen(c[p]);
      if (raw == null || raw.keyword != null) return (null, null);
      if (raw.share != null) return (raw.px == 0 ? null : nx(raw.px), nx(raw.share!));
      final b = _bb(c, p, horizontal: horizontal);
      return (b == null || !b.isFixed ? null : _lenX(b), null);
    }

    final (w, wf) = size('width', true);
    final (h, hf) = size('height', false);
    final (minW, minWf) = size('min-width', true);
    final (maxW, maxWf) = size('max-width', true);
    final (minH, minHf) = size('min-height', false);
    final (maxH, maxHf) = size('max-height', false);
    Len? m(String s) => parseLen(c['margin-$s']);
    double mpx(Len? l) => l == null || l.keyword != null ? 0 : l.px;
    double msh(Len? l) => l == null || l.keyword != null ? 0 : (l.share ?? 0);
    final ml = m('left'), mt = m('top'), mr = m('right'), mb = m('bottom');
    final margin = Edges(mpx(ml), dropTop ? 0 : mpx(mt), mpx(mr), dropBottom ? 0 : mpx(mb));
    final share = Edges(msh(ml), dropTop ? 0 : msh(mt), msh(mr), dropBottom ? 0 : msh(mb));
    final frame = _padding(c) + _border(c);
    final anyShare = [wf, hf, minWf, maxWf, minHf, maxHf].any((x) => x != null);
    return Call(
      'FloatSlot',
      named: {
        'float': side == null ? null : Lit(side),
        'onLine': onLine ? const Lit('true') : null,
        'clear': clear == null ? null : Lit(clear),
        'bfc': own ? const Lit('true') : null,
        'width': keyword == null ? w : null,
        'widthFraction': keyword == null ? wf : null,
        'widthKeyword': keyword == null ? null : Lit(keyword),
        'height': h,
        'heightFraction': hf,
        'minWidth': minW,
        'maxWidth': maxW,
        'minHeight': minH,
        'maxHeight': maxH,
        'minWidthFraction': minWf,
        'maxWidthFraction': maxWf,
        'minHeightFraction': minHf,
        'maxHeightFraction': maxHf,
        'margin': margin.isZero ? null : _insets(margin, prop: 'margin', of: c),
        'marginShare': share.isZero
            ? null
            : Call('EdgeInsets.fromLTRB', pos: [nx(share.l), nx(share.t), nx(share.r), nx(share.b)]),
        'autoLeft': (ml?.isAuto ?? false) ? const Lit('true') : null,
        'autoRight': (mr?.isAuto ?? false) ? const Lit('true') : null,
        'contentBox': anyShare && !_borderBox(c) ? const Lit('true') : null,
        'frame': frame.isZero ? null : _insets(frame, prop: 'frame', of: c),
        'lifted': _isPositioned(c) ? const Lit('true') : null,
        'child': _box(c, const Ctx(Parent.flexLine, tightW: true, tightH: true)),
      },
    );
  }
}
