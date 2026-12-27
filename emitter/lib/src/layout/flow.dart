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
    if (orig.tag == 'details' && orig.kids.any((k) => k is Run && k.text.trim().isNotEmpty)) return true;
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
      final closedDetails = parent.tag == 'details' && !parent.attrs.containsKey('open');
      for (final k in parent.kids) {
        if (k is Run) {
          if (closedDetails) continue;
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
    // HTML §4.11.1: the first direct `<summary>` child renders before all other `<details>` content.
    if (n.tag == 'details') {
      final sumIdx = kids.indexWhere((k) => k is Node && k.tag == 'summary' && identical(k.parent, n));
      if (sumIdx > 0) {
        kids.insert(0, kids.removeAt(sumIdx));
      }
    }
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
      final closedDetails = parent.tag == 'details' && !parent.attrs.containsKey('open');
      for (final k in parent.kids) {
        if (k is Run) {
          if (closedDetails) continue;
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
    if (n.tag == 'details') {
      final sumIdx = entries.indexWhere(
        (e) => e.$1 is Node && (e.$1 as Node).tag == 'summary' && identical((e.$1 as Node).parent, n),
      );
      if (sumIdx > 0) {
        entries.insert(0, entries.removeAt(sumIdx));
      }
    }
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
            if (!options.referenceOnly) 'fit': const Lit('.deferToChild'),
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
  X? _flow(Node n, {bool tightW = false, bool tightH = false, bool boundedH = true, bool measuredH = false}) {
    // Told again below, where [n] is lowered into another slot than before.
    if (_portFillers.isNotEmpty) n.kids.forEach(_portFillers.remove);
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
      if (n.tag == 'details') {
        final sumIdx = kids.indexWhere((k) => k is Node && k.tag == 'summary' && identical(k.parent, n));
        if (sumIdx > 0) {
          kids.insert(0, kids.removeAt(sumIdx));
        }
      }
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
        final minH = parseLen(_laid(n, 'min-height'));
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
      const why = 'block-flow: aligned-content';
      return _cssBox(
        Call(
          'FlexLine',
          named: {
            'direction': const Lit('Axis.vertical'),
            'textDirection': _columnRtl(n) ? const Lit('TextDirection.rtl') : null,
            'safeMainAxis': const {'safe end', 'safe center'}.contains(n['align-content']) ? const Lit('true') : null,
            'mainAxisAlignment': blockAlign,
            'children': ListX([
              _cssBox(Call('FlexCell', named: {'shrink': const Lit('0'), 'child': inline}), why),
            ]),
          },
        ),
        why,
      );
    }
    if (kids.any((k) => k is Node && _display(k) == 'inline-block')) stats.gap('inline-block in a block');
    final forcedFlowFlex = n.id != null && _forceFlexLineIds.contains(n.id);
    _flowWhy[n] = null;
    if ((!options.referenceOnly || _allowChecked(n, 'flow', 'C-COL', 'FlexLine', 'Column')) && !forcedFlowFlex) {
      if (_plainFlow(
        n,
        kids,
        tightW: tightW,
        tightH: tightH,
        boundedH: boundedH,
        measuredH: measuredH,
        blockAlign: blockAlign,
      ) case final column?) {
        if (n.id != null) _notePlainFlex(n.id!);
        return column;
      }
    }
    // Block children, each a cell of a column that stretches them: block
    // flow without margin collapsing.
    _usesCssBox = true;
    if (n.id != null) _noteFlexLine(n.id!);
    final why = forcedFlowFlex
        ? _acrossBands(_Flex._lineBandWhy, n)
        : 'block-flow: ${_flowWhy[n] ?? (options.referenceOnly ? 'reference-path' : 'no-items')}';
    if (!forcedFlowFlex) _Flex._lineBandWhy[_origin[n.id] ?? n] = why;
    final cells = <X>[];
    var run = <Kid>[];

    final margins = _flowMargins(n, kids);
    void flush() {
      if (run.any((k) => k is! Run || k.text.trim().isNotEmpty)) {
        cells.add(Call('FlexCell', named: {'shrink': const Lit('0'), 'child': _text(n, run)}));
      }
      run = [];
    }

    _Flex._measuring[n] = !options.referenceOnly;
    try {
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
    } finally {
      _Flex._measuring[n] = null;
    }
    stats.flexLines++;
    for (final c in cells) {
      if (c is Call) c.why ??= why;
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
    )..why = why;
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
  /// [boundedH], [measuredH]: what holds of the height [n] is handed
  /// ([Ctx.boundedH], [Ctx.measuredH]), which a child as tall as [n] takes.
  X? _plainFlow(
    Node n,
    List<Kid> kids, {
    bool tightW = false,
    bool tightH = false,
    bool boundedH = true,
    bool measuredH = false,
    Lit? blockAlign,
  }) {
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
    if (_childShares(n)) return no('percentage-spacing');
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
      if (!options.referenceOnly && normalTall && _srOnly(kn)) {
        parts.add((null, kn, 0, 0, true));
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
      return no(normalTall ? 'static-position-child' : _tallWhy(n));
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
          (_laid(node, 'min-height') ?? 'auto') == 'auto' &&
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
                (tightH && (hFrac == 1.0 || (!parentFlexLine && !measuredH))))
            : (h == null || h.isAuto || h.isFixed);
        if ((wFrac != null || hFrac != null) && okW && okH) {
          if ((wFrac == null || wFrac == 1.0) && hFrac == 1.0 && knownPxH == null) {
            stats.plainFlows++;
            return _box(
              node,
              Ctx(Parent.column, tightW: true, tightH: true, boundedH: boundedH, measuredH: measuredH),
            );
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

    // A box as wide and as deep as the text in it: a column that stretches
    // nothing.
    final shrinksInRow = _shrinksInSlot(n);
    final shrinkWrapped = !options.referenceOnly &&
        (shrinksInRow || (!normalTall && !tightH)) &&
        blockAlign == null &&
        !tightW &&
        parts.length > 1 &&
        _shrinkWrapped(n) &&
        parts.every((p) => p.$2 != null && !p.$5 && _startsInColumn(p.$2!, n));
    if (!normalTall && !shrinkWrapped) {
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
            final column = Call(
              'Column',
              named: {
                'mainAxisSize': const Lit('MainAxisSize.min'),
                'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                'children': ListX([for (final p in parts) buildMultiPart(p)]),
              },
            );
            // What is stretched to a row that grows round it has room for it all.
            if (_growsFreely(n) && !_pastAsked(n, column)) return column;
            return Call(
              'OverflowBox',
              named: {
                'alignment': const Lit('Alignment.topLeft'),
                'minHeight': const Lit('0'),
                'maxHeight': const Lit('double.infinity'),
                'fit': const Lit('.deferToChild'),
                'child': column,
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
      if (tightH && tightW && top == 0 && bottom == 0 && _fillsPort(n, node)) {
        _portFillers.add(node);
        if (_plainBlockWhy(node, 0, 0) == null) {
          stats.plainFlows++;
          return _buildPlainChild(node, 0, 0);
        }
        _portFillers.remove(node);
      }
      final nodeMaxW = parseLen(node['max-width']);
      final okNodeMaxW = nodeMaxW == null ||
          nodeMaxW.keyword == 'none' ||
          (!options.referenceOnly && nodeMaxW.share == 1 && nodeMaxW.px == 0 && !nodeMaxW.viewport);
      if (top == 0 &&
          bottom == 0 &&
          _isFullHeightShare(node) &&
          (tightH ||
              _statedRatio(n) != null ||
              (!options.referenceOnly && (_bb(n, 'height', horizontal: false)?.isFixed ?? false))) &&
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
          return _box(
            node,
            Ctx(Parent.column, tightW: true, tightH: true, boundedH: boundedH, measuredH: measuredH),
          );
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
      // Stretched to a height the content does not make, or held to a greatest.
      final most = options.referenceOnly ? null : _bb(n, 'max-height', horizontal: false);
      final capped = most != null && most.keyword == null && _viewHigh(most) != null;
      if (!options.referenceOnly && (tightH || capped) && _outgrowsAbove(node)) needsSingleOverflow = true;
      if (_plainBlockWhy(node, top, bottom, hasNegMargin: hasNegMargin) != null) return no(_tallWhy(n));
      if (_baselineAsked(n) && !_columnFirstBaselineNative(n, [node])) return no('baseline-asked');
      if (needsSingleOverflow) {
        if (options.referenceOnly ||
            !(tightH || capped || (parentH != null && parentH.isFixed) || _statedRatio(n) != null)) {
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
      return no('baseline-asked');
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
      if (isInline && _srOnly(kn!)) {
        return Call(
          'SizedBox',
          named: {
            'height': const Lit('0'),
            'child': Call(
              'OverflowBox',
              named: {
                'alignment': const Lit('Alignment.topLeft'),
                'minWidth': const Lit('0'),
                'minHeight': const Lit('0'),
                'maxHeight': const Lit('double.infinity'),
                if (!options.referenceOnly) 'fit': const Lit('.deferToChild'),
                'child': _box(kn, const Ctx(Parent.stack, tightW: true, tightH: true)),
              },
            ),
          },
        );
      }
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
            n['margin-bottom'] == 'auto' ||
            _standsAtOwnDepth(n));
    final column = Call(
      'Column',
      named: {
        'mainAxisSize': (aligned || shrinkWrapH || alignedInBoundedParent) ? const Lit('MainAxisSize.min') : null,
        // A button stretched past its lines sets them in the middle.
        'mainAxisAlignment': !options.referenceOnly && _stretchedFlow(n) ? blockAlign : null,
        'crossAxisAlignment': Lit(shrinkWrapped ? 'CrossAxisAlignment.start' : 'CrossAxisAlignment.stretch'),
        'children': ListX([for (final p in parts) buildPart(p)]),
      },
    );
    return tightH && (_pastAsked(n, column) || _outgrownFlow(n)) ? _standsPast(column) : column;
  }

  /// Whether the blocks of [n], stretched to a height its content does not
  /// make, are not known to stay within it, in their own size and with the text
  /// set larger.
  bool _outgrownFlow(Node n) {
    if (options.referenceOnly || (_bb(n, 'height', horizontal: false)?.isFixed ?? false)) return false;
    final held = _heldHeight(n);
    if (held == null) return false;
    bool fits() {
      final high = _estColumnItemHeight(n, availW: _wrapRoom(n) + (_padding(n) + _border(n)).h);
      return high != null && high <= held - 4;
    }

    return !fits() || !_larger(fits);
  }

  /// Whether [column], [n]'s, may be laid out deeper than it answers the
  /// `IntrinsicHeight` round the row it is stretched to. A `LineBox` of a
  /// stated line answers by the lines it has and is laid out by their baseline
  /// too: the same but where text is set larger than the line was stated for,
  /// where the second is up to a fifth of a pixel more. A `Column` held to the
  /// first overflows by that.
  bool _pastAsked(Node n, X column) {
    if (options.referenceOnly) return false;
    for (Node? c = n; ; c = c.parent) {
      if (c == null || _isAbs(c) || (_bb(c, 'height', horizontal: false)?.isFixed ?? false)) return false;
      final p = c.parent;
      if (p == null) return false;
      final d = _display(p);
      if (d.contains('grid') || (const {'flex', 'inline-flex'}.contains(d) && !_columnFlex(p))) {
        if (_bb(p, 'height', horizontal: false)?.isFixed ?? false) return false;
        break;
      }
    }
    return _pressedLines(column, lines: _linesIn(n));
  }

  /// Whether a `details` in [n], open or closed, holds a line of a fraction of
  /// a pixel: what is built of [n] is then one tree in either state.
  bool _linesIn(Node n, {bool inside = false}) =>
      (inside && n.text != null && (_lineHeightPx(n.text!) - _lineHeightPx(n.text!).roundToDouble()).abs() > 0.01) ||
      n.elementKids.any((k) => _linesIn(k, inside: inside || n.tag == 'details'));

  /// Whether [column] holds a `LineBox` of a stated line (one of none is as
  /// deep as its text) and parts none of its height among its items: laid out
  /// at the height it answers, it may be deeper ([_pastAsked]).
  static bool _pressedLines(X column, {bool lines = false}) {
    var parts = false;
    void walk(X x) {
      if (lines && parts) return;
      if (x is Ref) return walk(x.body);
      if (x is Call) {
        lines = lines || (x.name == 'LineBox' && (x.named['lineHeight'] ?? x.named['height']) != null);
        if (x.name == 'Positioned' || (x.name == 'SizedBox' && x.named['height'] != null)) return;
      }
      x.visitChildren(walk);
    }

    walk(column);
    if (column is Call && column.named['children'] is ListX) {
      parts = (column.named['children'] as ListX).items.any(
        (c) => c is Call && const {'Expanded', 'Flexible', 'Spacer'}.contains(c.name),
      );
    }
    return lines && !parts;
  }

  /// Whether [x] parts its height among what is in it, which it can only where
  /// that has an end.
  static bool _partsHeight(X x) => switch (x) {
    Ref(:final body) => _partsHeight(body),
    Call(name: 'Column', named: {'children': ListX(:final items)}) => items.any(
      (c) => c is Call && const {'Expanded', 'Flexible', 'Spacer'}.contains(c.name),
    ),
    Call(name: 'Container' || 'SizedBox', :final named) when named['height'] != null => false,
    Call(name: 'IntrinsicHeight' || 'OverflowBox' || 'SingleChildScrollView') => false,
    Call(named: {'child': final X child}) => _partsHeight(child),
    _ => false,
  };

  /// [column] no shorter than the room it is held to, and as deep as it is.
  static X _standsPast(X column) => Call(
    'OverflowBox',
    named: {
      'alignment': const Lit('Alignment.topLeft'),
      'maxHeight': const Lit('double.infinity'),
      'fit': const Lit('.deferToChild'),
      'child': column,
    },
  );

  /// Whether [n] is a box of `auto` size as wide and as deep as its content:
  /// an absolute one held at one edge or none on each axis (css-position-3
  /// 4.1), or one that shrinks in a `Row` (css-flexbox-1 9.7).
  bool _shrinkWrapped(Node n) {
    bool unset(String p, String none) => (n[p] ?? none) == none;
    final shrinks = _shrinksInSlot(n);
    if (!const ['width', 'height', 'min-height', 'aspect-ratio'].every((p) => unset(p, 'auto')) ||
        !(unset('min-width', 'auto') || (shrinks && !options.referenceOnly && (parseLen(n['min-width'])?.isZero ?? false))) ||
        !unset('max-width', 'none') ||
        !unset('max-height', 'none')) {
      return false;
    }
    return _isAbs(n)
        ? (unset('left', 'auto') || unset('right', 'auto')) && (unset('top', 'auto') || unset('bottom', 'auto'))
        : shrinks;
  }

  /// Whether [n] is an item that shrinks in a `Row`, or one of a `Wrap`: as
  /// wide as its content, or as the line lets it be.
  bool _shrinksInSlot(Node n) {
    if (_boundedFlexSlotNodes.contains(n)) return true;
    final p = n.parent;
    return !options.referenceOnly &&
        p != null &&
        !_isAbs(n) &&
        _plainRowNodes.contains(p) &&
        (p['flex-wrap'] ?? 'nowrap') != 'nowrap';
  }

  /// A flex column as tall as its items, or one that puts nothing in the
  /// room past them ([_startColumnWhy]), as a `Column` with `spacing`: with
  /// no free space to give there is nothing to grow, shrink or justify
  /// (css-flexbox-1 9.7), so where every item has an `auto` basis and is a
  /// plain column's child ([_plainBlockWhy]), with no auto margin, the column
  /// lays out as the FlexLine does: its items stretched, or each at its
  /// fit-content width where [align] does not stretch them ([_fitChild]).
  /// [measured]: whether an `IntrinsicHeight` round it gives it its depth.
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
    bool measured = false,
    bool inCell = false,
  }) {
    X? no(String why) {
      _Flex._lineWhy[n] = 'column: $why';
      return null;
    }

    if (kids.isEmpty) return null;
    final stretch = align == 'CrossAxisAlignment.stretch';
    if (!stretch && !_columnAligns.contains(align)) return no('cross-not-stretched');
    final contentTall = _contentTall(n, flex: true);
    final aligned = !contentTall && _alignedItem(n);
    final shrinkWrapH = !options.referenceOnly && (_isAbs(n) || n['position'] == 'sticky');
    // The depth of what [n] scrolls in is known where it is built.
    final minH = _portFillers.contains(n)
        ? const Len.expr(0, 'box.maxHeight', null, true)
        : parseLen(_laid(n, 'min-height'));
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
    final heldHForCol = hasFixedH ? null : _heldHeight(n);
    // A stretched cell of a line of a stated height is held to that height,
    // whatever widget the line became.
    final heldInLine = !options.referenceOnly && inCell && !tightH && heldHForCol != null;
    final height = HeightFacts(
      // A `TrackCell` first measures its child with no height.
      childrenMayExpand: safeFlexH && boundedH,
      heightIsFixed: hasFixedH || safeFlexH || heldInLine,
    );
    final canExpand = height.childrenMayExpand;
    if (measured) {
      if (_ratioAtContent(n, kids, row: false, stretch: stretch) || kids.whereType<Node>().any(_ratioLineIn)) {
        return no('ratio-at-content-width');
      }
      // Items stand out of a column narrower than they are, whole.
      bool cuts(Node c) =>
          (identical(c, n)
              ? !stretch
              : _columnFlex(c) && !const {'normal', 'stretch'}.contains(c['align-items'] ?? 'normal')) &&
          !_minContentFits(c);
      if ([n, ...kids.whereType<Node>()].any(cuts)) return no('item-wider-than-column');
      if (!_widthFromAbove(n, forLayout: true)) return no('content-width');
    }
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

    final hasFixedAncH = !hasFixedH && _hasFixedHeightAncestor(n);
    final canFlexGrow = !options.referenceOnly &&
        safeFlexH &&
        boundedH &&
        !_scrollsOn(n, 'y') &&
        (hasActiveGrow || (!reverse && (hasActiveAutoTop || hasActiveAutoBottom))) &&
        ((!hasFixedH && !tightH) ||
            (!hasFixedH && heldHForCol == null && !hasFixedAncH) ||
            (_fixedColumnFits(n, kids, gap, skipGrowing: true, fallbackMinH: heldHForCol) &&
                _larger(() => _fixedColumnFits(n, kids, gap, skipGrowing: true, fallbackMinH: heldHForCol))));
    final fixedJustify =
        !options.referenceOnly &&
        (safeFlexH || hasFixedH) &&
        !hasActiveGrow &&
        !hasActiveAutoTop &&
        !hasActiveAutoBottom &&
        // Of one that does not where it is narrow, what is over stands out.
        _fixedColumnFits(n, kids, gap, fallbackMinH: minH != null && minH.isPx ? minH.px : null, likely: true);
    // Items that text set larger makes taller than the column stand out of it,
    // as CSS has them, where none may be shorter than what is in it.
    final standsOut = fixedJustify && _outgrown(n, kids, gap, least: minH);
    final canFixedJustify = fixedJustify && (!standsOut || kids.every(unshrinkableColKid));
    // Flutter's RenderFlex applies `constraints.minHeight` even with
    // `MainAxisSize.min` (setting `mainAxisFreeSpace = max(0, minH - contentH)`),
    // so an auto-height non-clipping flex column with a definite `min-height`
    // and no growing/auto-margin items lowers directly to `Column` without
    // requiring finite `maxHeight`.
    final canMinHJustify =
        !options.referenceOnly &&
        !tightH &&
        !hasFixedH &&
        (n['max-height'] ?? 'none') == 'none' &&
        // Only a flex column makes an item that clips shorter than its content.
        (!_clips(n) || (n.parent != null && !_columnFlex(n.parent!))) &&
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
      fills: tightH && _fillsStretched(n),
    );
    // Grown by the column it is in to a height it is laid out at, and measured
    // in none: no taller than its items where it is asked, and they part what it
    // is given past them (RenderFlex holds to its least height).
    final cellJustified = !options.referenceOnly &&
        !contentTall &&
        !aligned &&
        startWhy == null &&
        justify != 'MainAxisAlignment.start' &&
        (_num(n['flex-grow']) ?? 0) > 0 &&
        n.parent != null &&
        _columnFlex(n.parent!);
    // The one item that may be shorter than its content, where all the others
    // keep theirs: a list that scrolls under a heading. It gives up what the
    // column is short of (css-flexbox-1 9.7), as a loose `Flexible` does.
    bool givesWay(Node k) =>
        !k.hasRepeat &&
        (_num(k['flex-grow']) ?? 0) == 0 &&
        (_num(k['flex-shrink']) ?? 1) > 0 &&
        _scrollsOn(k, 'y') &&
        _leastZero(k, row: false) &&
        (parseLen(k['flex-basis'])?.isAuto ?? true) &&
        (_bb(k, 'height', horizontal: false)?.isAuto ?? true) &&
        (k['max-height'] ?? 'none') == 'none';
    final shortened =
        !options.referenceOnly &&
            stretch &&
            safeFlexH &&
            boundedH &&
            !reverse &&
            !hasGrow &&
            !hasAutoTop &&
            !hasAutoBottom &&
            justify == 'MainAxisAlignment.start'
        ? kids.whereType<Node>().where(givesWay).firstOrNull
        : null;
    // An item of a stated height shrinks with it, down to its content (4.5).
    bool keepsHeight(Kid k) =>
        k is! Node ||
        (_num(k['flex-shrink']) ?? 1) == 0 ||
        (unshrinkableColKid(k) &&
            (parseLen(k['flex-basis'])?.isAuto ?? true) &&
            (_bb(k, 'height', horizontal: false)?.isAuto ?? true));
    final shortens = shortened != null &&
        kids.every((k) => identical(k, shortened) || keepsHeight(k)) &&
        (() {
          final others = [
            for (final k in kids)
              if (!identical(k, shortened)) k,
          ];
          if (others.isEmpty) return true;
          if (!hasFixedH && heldHForCol == null && !hasFixedAncH) return true;
          bool fitsOthers() => _fixedColumnFits(
                n,
                others,
                gap,
                fallbackMinH: heldHForCol,
                extraReservedH: gap,
              );
          return fitsOthers() && _larger(fitsOthers);
        })();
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
            (n['max-height'] ?? 'none') == 'none' &&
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
        !canOverflowUnstretchedRow &&
        !shortens) {
      if (startWhy != null) {
        return no(
          'held-height: ${_tallWhy(n)}${startWhy == 'not-a-cell' ? '' : ': $startWhy'}',
        );
      }
    }
    if (_baselineAsked(n) && !_columnFirstBaselineNative(n, kids, reverse: reverse)) {
      return no('baseline-asked');
    }
    if (_childShares(n)) return no('percentage-size');
    if (_columnRtl(n)) return no('right-to-left');
    final okMinH = !options.referenceOnly &&
        ((justify == 'MainAxisAlignment.start' && !hasGrow && !hasAutoTop && !hasAutoBottom && !_clips(n)) ||
            (safeFlexH && (canFlexGrow || canFixedJustify)) ||
            canMinHJustify ||
            canOverflowCol);
    if (minH != null && !minH.isZero && !minH.isAuto && !okMinH) return no('least-height');
    if ((n['row-gap'] ?? '').contains('%')) return no('percentage-gap');
    final j = n['justify-content'];
    if (canFlexGrow && j != null && !const {'normal', 'flex-start', 'start'}.contains(j)) {
      return no('justified');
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
        if (options.referenceOnly) return no('text-run-item');
        continue;
      }
      if (measured && parseLen(k['width'])?.share != null && (_isFullWidthShare(k) ? !_fillsWidth(k) : !stretch)) {
        return no('percentage-width');
      }
      final autoSides = [for (final side in const ['left', 'right']) if (k['margin-$side'] == 'auto') side];
      if (!options.referenceOnly &&
          !stretch &&
          autoSides.isNotEmpty &&
          !_isFullWidthShare(k) &&
          !(autoSides.length == 2 && align == 'CrossAxisAlignment.center')) {
        return no('cross-auto-margin');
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
      if (ownAlign && !okSelfAlign && !okSelfStretch) return no('mixed-cross-alignment');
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
        if (options.referenceOnly || !canExpand || !okGrowMin) return no('growing-item');
        if (lastClippingOverflowGrow &&
            !_leastZero(k, row: false) &&
            !stretchedSingleGrow &&
            !_fixedColumnFits(n, kids, gap, skipGrowing: emptySpacer)) {
          overflowGrowNodes.add(k);
        }
        if (grow != grow.roundToDouble() && options.referenceOnly) {
          return no('fractional-grow');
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
          return no('growing-item');
        }
      }
      if (b != null && !b.isAuto && !(grow > 0 && (inertGrow || zeroBasis))) return no('stated-basis');
      for (final side in ['top', 'bottom']) {
        final m = parseLen(k['margin-$side']);
        if (m != null && m.isAuto && !options.referenceOnly && !reverse && (noFreeSpaceGrow || (canExpand && !hasActiveGrow))) {
          continue;
        }
        if (m != null && m.keyword == null && m.share == null && m.px < 0 && hasCompensatedNegMargin) {
          continue;
        }
        if (m != null && (m.keyword != null || m.share != null || m.px < 0)) {
          return no('auto-or-negative-margin');
        }
      }
      if (_plainBlockWhy(
            k,
            0,
            0,
            flex: true,
            hasNegMargin: hasNegMargin,
            growsTightH: !options.referenceOnly && canExpand && ((grow > 0 && !inertGrow) || (shortens && identical(k, shortened))),
            allowAutoCenter: stretch || promoteColStretch,
          )
          case final why?) {
        return no(why);
      }
      // Auto side margins take a flex item's free space (8.1), which a
      // Column does not give where it does not stretch.
      if (!stretch && !okSelfStretch && _centredMax(k)) return no('centred-by-margins');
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
        return no('item-wider-than-column');
      }
    }
    final activeGrowPairs = [
      for (final k in kids)
        if (k is Node && (_num(k['flex-grow']) ?? 0) > 0 && !noFreeSpaceGrow && canExpand)
          (k, _num(k['flex-grow'])!),
    ];
    final totalActiveGrow = activeGrowPairs.fold<double>(0.0, (acc, e) => acc + e.$2);
    if (activeGrowPairs.isNotEmpty && totalActiveGrow < 1.0 - 1e-4) {
      return no('partial-grow-sum');
    }
    final colGrowFlex = activeGrowPairs.isEmpty ? const <Node, int>{} : _Flex._rationalFlexWeights(activeGrowPairs);
    if (colGrowFlex == null) return no('fractional-grow');
    // Auto margins take what a column has past its items (css-flexbox-1 8.1).
    // One held to a height that larger text may fill has nothing past them,
    // where a `Spacer` asks for a height there is an end to: its items are then
    // set apart by the least height it has, and stand out of it where they are
    // taller.
    final apart =
        !options.referenceOnly &&
            canExpand &&
            !hasActiveGrow &&
            (hasActiveAutoTop || hasActiveAutoBottom) &&
            !contentTall &&
            (hasFixedH || heldHForCol != null) &&
            _outgrown(n, kids, gap, least: minH)
        ? _setApart(kids)
        : null;
    if (apart == '') return no('uneven-auto-margins');
    final children = <X>[];
    // CSS Flexbox §8.1: `row-gap` sits only between adjacent flex items, never
    // between an item and an auto-margin `Spacer`. Flutter's `Column(spacing:)`
    // adds spacing on both sides of `Spacer()`, inflating the minimum height by
    // an extra `gap`, so emit explicit `SizedBox(height:)` gaps between items
    // whenever any item carries `margin-top/bottom: auto`.
    final explicitGap =
        !options.referenceOnly &&
        (hasCompensatedNegMargin || ((hasAutoTop || hasAutoBottom) && apart == null && (gapX != null || gap != 0)));
    final shrinkFullSvgNodes = <Node>{};
    if (!options.referenceOnly &&
        !reverse &&
        !hasActiveGrow &&
        !hasAutoTop &&
        !hasAutoBottom &&
        !canOverflowCol &&
        !canOverflowUnstretchedRow &&
        kids.length >= 2) {
      final candidates = <Node>[];
      for (final k in kids) {
        if (k is Node &&
            !k.hasRepeat &&
            _isShrinkableFullHeightItem(k)) {
          candidates.add(k);
        }
      }
      if (candidates.isNotEmpty && candidates.length < kids.length) {
        var otherH = gap * (kids.length - 1);
        var otherOk = true;
        for (final k in kids) {
          if (k is Node && candidates.contains(k)) continue;
          if (k is Run) {
            otherH += _lineHeightPx(n.text ?? _inheritedText(n));
          } else {
            final kn = k as Node;
            final eh = _estColumnItemHeight(kn);
            if (eh == null) {
              otherOk = false;
              break;
            }
            otherH += eh + _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom');
          }
        }
        if (otherOk && otherH <= mathViewportHeight - 48.0) {
          var candMinH = 0.0;
          var candOk = true;
          for (final c in candidates) {
            if (c.tag == 'svg') continue;
            final mh = _estShrinkableContainerMinHeight(c);
            if (mh == null) {
              candOk = false;
              break;
            }
            candMinH += mh + _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom');
          }
          if (candOk && otherH + candMinH <= mathViewportHeight - 48.0) {
            shrinkFullSvgNodes.addAll(candidates);
          }
        }
      }
    }
    final byHeight = shrinkFullSvgNodes.isNotEmpty && !(tightH && boundedH);
    if (byHeight && _askedItsSize(n)) return no('built-by-constraints');
    stats.plainFlows++;
    final autoChildren = byHeight ? <X>[] : null;
    for (var i = 0; i < kids.length; i++) {
      final k = kids[i];
      if (explicitGap && i > 0) {
        final X? gapWidget;
        if (hasCompensatedNegMargin) {
          final g = netGaps[i - 1];
          gapWidget = g > 0.01 ? Call('SizedBox', named: {'height': nx(g)}) : null;
        } else {
          gapWidget = Call('SizedBox', named: {'height': gapX ?? nx(gap)});
        }
        if (gapWidget != null) {
          children.add(gapWidget);
          autoChildren?.add(gapWidget);
        }
      }
      if (k is Run) {
        final tx = _text(n, [k]);
        children.add(tx);
        autoChildren?.add(tx);
        continue;
      }
      final kn = k as Node;
      final grow = _num(kn['flex-grow']) ?? 0;
      final autoTop = !options.referenceOnly && canExpand && !hasActiveGrow && !noFreeSpaceGrow && kn['margin-top'] == 'auto';
      final autoBottom = !options.referenceOnly && canExpand && !hasActiveGrow && !noFreeSpaceGrow && kn['margin-bottom'] == 'auto';
      if (autoTop) {
        children.add(Call('Spacer'));
        autoChildren?.add(Call('Spacer'));
      }
      final mt = (autoTop || (noFreeSpaceGrow && kn['margin-top'] == 'auto') || (hasCompensatedNegMargin && i > 0))
          ? 0.0
          : _pxOf(kn, 'margin-top');
      final mb = (autoBottom || (noFreeSpaceGrow && kn['margin-bottom'] == 'auto') || (hasCompensatedNegMargin && i < kids.length - 1))
          ? 0.0
          : _pxOf(kn, 'margin-bottom');
      final fullShare = _isFullWidthShare(kn);
      final growsTightH = !options.referenceOnly && canExpand && grow > 0 && !noFreeSpaceGrow;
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
        item = stretch
            ? _plainChild(kn, mt, mb, tightH: growsTightH || (shortens && identical(kn, shortened)))
            : _fitChild(kn, top: mt, bottom: mb);
      }
      final baseItem = item;
      if (growsTightH) {
        final f = colGrowFlex[kn] ?? grow.round();
        final overflowChild = overflowGrowNodes.contains(kn) && !_partsHeight(item)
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
      } else if (shrinkFullSvgNodes.contains(kn)) {
        item = Call('Expanded', named: {'child': item});
      } else if (shortens && identical(kn, shortened)) {
        item = Call('Flexible', named: {'child': item});
      }
      children.add(_wrapSlotLoop(kn, item));
      autoChildren?.add(_wrapSlotLoop(kn, growsTightH ? item : baseItem));
      if (autoBottom) {
        children.add(Call('Spacer'));
        autoChildren?.add(Call('Spacer'));
      }
    }
    if (apart != null) {
      final groups = <List<X>>[[]];
      for (final c in children) {
        if (c is Call && c.name == 'Spacer') {
          groups.add([]);
        } else {
          groups.last.add(c);
        }
      }
      groups.removeWhere((g) => g.isEmpty);
      X together(List<X> g) => g.length == 1 && g.single is! ForX
          ? g.single
          : Call(
              'Column',
              named: {
                'mainAxisSize': const Lit('MainAxisSize.min'),
                'crossAxisAlignment': Lit(promoteColStretch ? 'CrossAxisAlignment.stretch' : align),
                'spacing': gapX ?? (gap == 0 ? null : nx(gap)),
                'children': ListX(g),
              },
            );
      children
        ..clear()
        ..addAll(groups.length == 1 ? groups.single : groups.map(together));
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
        })() || !tightH && _standsAtOwnDepth(n);
    if (!options.referenceOnly &&
        !reverse &&
        children.length == 1 &&
        children.single is! ForX &&
        stretch &&
        !aligned &&
        !inUnstretchedRowFlex &&
        justify == 'MainAxisAlignment.start' &&
        ((!tightH && _contentTall(n, flex: true)) || singleMatchesH)) {
      // As deep as the column already, it needs no share of it.
      return switch (children.single) {
        Call(name: 'Expanded' || 'Flexible', named: {'child': final X child}) => child,
        final X only => only,
      };
    }
    X col = Call(
      'Column',
      named: {
        // Not stretched, it is as tall as its items, in more room.
        'mainAxisSize': shrinkFullSvgNodes.isEmpty &&
                (aligned ||
                    shrinkWrapH ||
                    canMinHJustify ||
                    canOverflowCol ||
                    canOverflowUnstretchedRow ||
                    inUnstretchedRowFlex ||
                    cellJustified)
            ? const Lit('MainAxisSize.min')
            : null,
        'mainAxisAlignment': switch (apart ?? justify) {
          'MainAxisAlignment.start' => null,
          // As deep as its items, it has nothing to part among them; at its
          // least height it may.
          final along => (aligned && !canMinHJustify) || canOverflowCol ? null : Lit(along),
        },
        'crossAxisAlignment': Lit(promoteColStretch ? 'CrossAxisAlignment.stretch' : align),
        'verticalDirection': reverse ? const Lit('VerticalDirection.up') : null,
        'spacing': explicitGap ? null : (gapX ?? (gap == 0 ? null : nx(gap))),
        'children': ListX(children, flexOrder: _flexOrderFor(n, children.length)),
      },
    );
    if (byHeight) {
      final autoCol = Call(
        'Column',
        named: {
          'mainAxisSize': (aligned || shrinkWrapH || canMinHJustify || canOverflowCol || canOverflowUnstretchedRow || inUnstretchedRowFlex)
              ? const Lit('MainAxisSize.min')
              : null,
          'mainAxisAlignment': (justify == 'MainAxisAlignment.start' || (aligned && !canMinHJustify) || canOverflowCol)
              ? null
              : Lit(justify),
          'crossAxisAlignment': Lit(promoteColStretch ? 'CrossAxisAlignment.stretch' : align),
          'verticalDirection': reverse ? const Lit('VerticalDirection.up') : null,
          'spacing': explicitGap ? null : (gapX ?? (gap == 0 ? null : nx(gap))),
          'children': ListX(autoChildren!, flexOrder: _flexOrderFor(n, autoChildren.length)),
        },
      );
      final boundedBox = Call(
        'SizedBox',
        named: {
          'height': const Lit(
            'constraints.maxHeight.isFinite ? constraints.maxHeight : constraints.minHeight',
            k: false,
          ),
          'child': col,
        },
        ctorConst: false,
      );
      col = Call(
        'LayoutBuilder',
        named: {
          'builder': Fn(
            'context, constraints',
            Sel(
              '',
              const Lit('(constraints.maxHeight.isFinite || constraints.minHeight > 0)', k: false),
              boundedBox,
              autoCol,
            ),
          ),
        },
        ctorConst: false,
      );
    }
    // A column held to a height, by itself or by the line it is an item of,
    // is no taller than that: what larger text makes of it stands out.
    var item = n;
    while (_besideOthers(item)) {
      item = item.parent!;
    }
    final inLine = inCell &&
        item.parent != null &&
        _columnFlex(item.parent!) &&
        (!(parseLen(item['flex-basis'])?.isAuto ?? true) ||
            !(parseLen(item['min-height'])?.isAuto ?? true) ||
            (item['max-height'] ?? 'none') != 'none' ||
            _isScrollContainer(item));
    final pressed =
        !options.referenceOnly &&
        (height.heightIsFixed || inLine || cellJustified) &&
        !canOverflowCol &&
        !canOverflowUnstretchedRow &&
        !children.any((c) => c is Call && const {'Expanded', 'Flexible', 'Spacer'}.contains(c.name)) &&
        (heldInLine || apart != null || (!_growsFreely(n) && _outgrown(n, kids, gap, least: minH)));
    if (standsOut || pressed) {
      // No shorter than the column, which leaves the items the room it has.
      col = Call(
        'OverflowBox',
        named: {
          'alignment': Lit(switch (justify) {
            'MainAxisAlignment.center' => 'Alignment.centerLeft',
            'MainAxisAlignment.end' => reverse ? 'Alignment.topLeft' : 'Alignment.bottomLeft',
            _ => reverse ? 'Alignment.bottomLeft' : 'Alignment.topLeft',
          }),
          'maxHeight': const Lit('double.infinity'),
          'fit': const Lit('.deferToChild'),
          'child': col,
        },
      );
    } else if (cellJustified ? _pressedLines(col, lines: !options.referenceOnly && _linesIn(n)) : tightH && !canOverflowCol && !canOverflowUnstretchedRow && _pastAsked(n, col)) {
      col = _standsPast(col);
    }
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

  /// How a `Column` of [kids] parts them as their auto margins do: groups with
  /// all it has past them between, or all together at an end or in the middle.
  /// Empty where the margins part it in shares no one alignment gives.
  static String _setApart(List<Kid> kids) {
    int auto(Kid k, String side) => k is Node && k['margin-$side'] == 'auto' ? 1 : 0;
    final top = auto(kids.first, 'top'), bottom = auto(kids.last, 'bottom');
    final between = {
      for (var i = 1; i < kids.length; i++)
        if (auto(kids[i - 1], 'bottom') + auto(kids[i], 'top') case final shares when shares > 0) shares,
    };
    if (between.isEmpty) return 'MainAxisAlignment.${top == 0 ? 'start' : bottom == 0 ? 'end' : 'center'}';
    return top + bottom == 0 && between.length == 1 ? 'MainAxisAlignment.spaceBetween' : '';
  }

  bool _isShrinkableFullHeightItem(Node k) {
    if (!_isFullHeightShare(k)) return false;
    if ((k['max-height'] ?? 'none') != 'none') return false;
    if ((_num(k['flex-shrink']) ?? 1) <= 0) return false;
    final mh = parseLen(k['min-height']);
    if (mh != null && !mh.isAuto && !mh.isZero) return false;
    if (k.tag == 'svg') return true;
    final d = _display(k);
    if (!const {'flex', 'block', 'flow-root'}.contains(d)) return false;
    if (_scrollsOn(k, 'y')) return false;
    if (k['aspect-ratio'] != null && k['aspect-ratio'] != 'auto') return false;
    return true;
  }

  double? _estShrinkableContainerMinHeight(Node k, {int depth = 0}) {
    if (depth > 6) return null;
    final frameV = (_padding(k) + _border(k)).v;
    final d = _display(k);
    final kids = [
      for (final c in _inFlow(k))
        if (c is Node || (c as Run).text.trim().isNotEmpty) c,
    ];
    if (kids.isEmpty) return frameV;
    final isCol = d == 'block' || d == 'flow-root' || (d == 'flex' && _columnFlex(k));
    final g = isCol && d == 'flex' ? _gap(k['row-gap']) : 0.0;
    var total = frameV + (isCol ? g * (kids.length - 1) : 0.0);
    for (final c in kids) {
      double ch;
      if (c is Run) {
        ch = _lineHeightPx(k.text ?? _inheritedText(k));
      } else {
        final cn = c as Node;
        if (cn.tag == 'svg' && _isShrinkableFullHeightItem(cn)) {
          ch = 0.0;
        } else {
          final eh = _estColumnItemHeight(cn, depth: depth + 1);
          if (eh == null) return null;
          ch = eh + _pxOf(cn, 'margin-top') + _pxOf(cn, 'margin-bottom');
        }
      }
      total = isCol ? total + ch : math.max(total, frameV + ch);
    }
    return total;
  }

  /// The least width text is reckoned to wrap in.
  double get _leastWide => _zoom == 1 ? 120.0 : 40.0;

  /// Whether [txt] in [n] stays on one line in a column of cards: a short
  /// label, or in larger text one of a single word. [wide], where given, is
  /// the width it has there: Flutter breaks a word no line holds over more of
  /// them, where CSS lets it stand out of the line.
  bool _oneLine(Node n, String txt, {double? wide}) {
    if (_unbreakable(n)) return true;
    if (_zoom == 1) return txt.length <= 24;
    if (txt.contains(RegExp(r'[\s-]'))) return false;
    if (wide == null) return true;
    final word = _longestWord(txt, n.text ?? _inheritedText(n), ignoreBreakAnywhere: true, node: n);
    return word * _zoom <= wide;
  }

  static const _columnAligns = {'CrossAxisAlignment.start', 'CrossAxisAlignment.center', 'CrossAxisAlignment.end'};

  double _charWidthFactor(Map<String, String> t, String txt) {
    if (_zoom > 1.0) return 1.0;
    final w = parseFontWeight(t['font-weight'] ?? '400');
    final tt = t['text-transform'];
    if (w >= 600 ||
        tt == 'uppercase' ||
        (txt.isNotEmpty && txt == txt.toUpperCase() && RegExp(r'[A-Z]').hasMatch(txt))) {
      return 1.0;
    }
    return 0.78;
  }

  /// Greedy word-wrap line count estimate modeling jagged line ends at narrow
  /// widths so fixed-height columns do not underestimate wrapped text heights.
  static int _estWrappedLines(String txt, double charW, double innerW) {
    if (txt.isEmpty || charW <= 0 || innerW <= 0) return 1;
    var lines = 0;
    for (final para in txt.split('\n')) {
      final words = para.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
      if (words.isEmpty) {
        lines++;
        continue;
      }
      lines++;
      var lineW = 0.0;
      for (final word in words) {
        final ww = word.length * charW;
        if (lineW == 0.0) {
          if (ww > innerW) {
            lines += (ww / innerW).ceil() - 1;
            lineW = ww % innerW;
            if (lineW == 0.0) lineW = innerW;
          } else {
            lineW = ww;
          }
        } else if (lineW + charW + ww <= innerW) {
          lineW += charW + ww;
        } else {
          lines++;
          if (ww > innerW) {
            lines += (ww / innerW).ceil() - 1;
            lineW = ww % innerW;
            if (lineW == 0.0) lineW = innerW;
          } else {
            lineW = ww;
          }
        }
      }
    }
    return lines.clamp(1, 32);
  }

  /// Whether [n] has a fixed-height ancestor bounding its vertical height.
  bool _hasFixedHeightAncestor(Node n) {
    for (var cur = n; ;) {
      final h = _bb(cur, 'height', horizontal: false);
      if (h != null && (h.isPx || (h.isFixed && h.viewport && h.vh > 0))) return true;
      final mh = _bb(cur, 'max-height', horizontal: false);
      if (mh != null && (mh.isPx || (mh.isFixed && mh.viewport && mh.vh > 0))) return true;
      final p = cur.parent;
      if (p == null || _isAbs(cur)) return false;
      if (_scrollsOn(p, 'y')) return false;
      cur = p;
    }
  }

  /// Conservative upper-bound height estimate for [k] when checking whether a
  /// fixed-height flex column fits inside its definite height without overflow.
  ///
  /// [asContent]: the height of what is in [k], whatever is stated on it.
  double? _estColumnItemHeight(Node k, {int depth = 0, double availW = 340.0, bool asContent = false}) {
    if (depth > 10) return null;
    final ch = asContent ? null : _bb(k, 'height', horizontal: false);
    if (ch != null && ch.isPx) return ch.px;
    if (ch != null && !ch.isAuto) return null;
    final least = asContent ? null : _bb(k, 'min-height', horizontal: false);
    if (least != null && !least.isZero) {
      if (!least.isPx) return null;
      final high = _estColumnItemHeight(k, depth: depth + 1, availW: availW, asContent: true);
      return high == null ? null : math.max(least.px, high);
    }
    final boxAr = asContent ? null : Emitter._aspectRatio(k['aspect-ratio'])?.$2;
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
    final innerW = math.max(_leastWide, boxW - (_padding(k) + _border(k)).h);
    final th = _textHigh(k);
    if (th != null) {
      final txt = Emitter._textOf(k).trim();
      if (_oneLine(k, txt, wide: innerW)) return th;
      final t = k.text ?? _inheritedText(k);
      final fs = (px(t['font-size']) ?? 14) * _zoom;
      final lh = _lineHeightPx(t) * _zoom;
      final lines = _estWrappedLines(txt, fs * _charWidthFactor(t, txt), innerW);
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
      fs *= _zoom;
      lh *= _zoom;
      if (_oneLine(k, txt, wide: innerW)) return lh + frameV;
      final lines = _estWrappedLines(txt, fs * _charWidthFactor(t, txt), innerW);
      return lines * lh + frameV;
    }
    double estRunH(Node host, String raw, double w) {
      final txt = raw.trim();
      final t = host.text ?? _inheritedText(host);
      final lh = _lineHeightPx(t) * _zoom;
      if (_oneLine(host, txt, wide: math.max(_leastWide, w))) return lh;
      final fs = (px(t['font-size']) ?? 14) * _zoom;
      final lines = _estWrappedLines(txt, fs * _charWidthFactor(t, txt), math.max(_leastWide, w));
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
      final slotW = math.max(_leastWide, (innerW - fixedSibW) / math.max(1, flexCount));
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
        final slotW = math.max(_leastWide, (innerW - _gap(k['column-gap']) * math.max(0, cols - 1)) / cols);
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
          final childW = math.max(_leastWide, innerW - _pxOf(cn, 'margin-left') - _pxOf(cn, 'margin-right'));
          final h = _estColumnItemHeight(cn, depth: depth + 1, availW: childW);
          if (h == null) return null;
          sumH += h + _pxOf(cn, 'margin-top') + _pxOf(cn, 'margin-bottom');
        }
      }
      return sumH + frameV;
    }
    return null;
  }

  /// [prop] of [n] as it is laid out. Where the policy lets a box grow round
  /// its text ([FixedHeightRule.grows]), the height stated on one that larger
  /// text would outgrow is its least height ([_growsFrom]).
  String? _laid(Node n, String prop) {
    final least = prop == 'height' || prop == 'min-height' ? _growsFrom(n) : null;
    return least == null
        ? n[prop]
        : prop == 'height'
        ? null
        : least;
  }

  /// The least height of [n] where the one stated on it is no more than that:
  /// text set larger, in as narrow a room as it may have in any window, takes
  /// more in it or in one of the boxes in its place in a list. Null where its
  /// height is as stated.
  String? _growsFrom(Node n) {
    if (n['height'] == null || _policy.fixedHeight != FixedHeightRule.grows) return null;
    final known = _growing[this] ??= Map.identity();
    if (known.containsKey(n)) return known[n];
    // Asked for while it is worked out, the height is the stated one.
    known[n] = null;
    if (!_mayGrow(n)) return null;
    bool outgrown(Node c) {
      if (!_mayGrow(c)) return false;
      // The narrowest, so that [c] is laid out alike in every width band.
      final high = _estColumnItemHeight(c, availW: 0, asContent: true);
      return high == null || high > _bbOf(c, 'height', c['height'], horizontal: false)!.px - 4;
    }

    if (!_larger(() => outgrown(n) || _boxesLike(n).any(outgrown))) return null;
    // Taller than what it stands in has room for, it stands out of its height.
    bool held(Node c) => _heldAbove(c) != null && _outgrowsAbove(c, asContent: true);
    if (held(n) || _boxesLike(n).any((c) => _mayGrow(c) && held(c))) return null;
    final own = n['height']!, least = parseLen(n['min-height']);
    return known[n] = least != null && least.isPx && least.px > parseLen(_resolveCh(n, own))!.px ? n['min-height'] : own;
  }

  static final _growing = Expando<Map<Node, String?>>('least heights');

  /// Whether [n], an item of a line across the page or of a grid, is as deep as
  /// it states and no deeper than that or what is in it ([_growsFrom]): only a
  /// height of `auto` is stretched to the line's or the row's (css-align-3 6.1).
  bool _standsAtOwnDepth(Node n) {
    final p = n.parent;
    if (p == null || _isAbs(n) || _growsFrom(n) == null) return false;
    return _display(p).contains('grid') || (_isFlexBox(p) && !_columnFlex(p));
  }

  /// Whether [n] is a box of a stated height with words in it that nothing
  /// keeps from being taller: it cuts nothing off, no other length holds its
  /// height, and nothing in it is a share of it or gives way to fit it.
  bool _mayGrow(Node n) {
    if (n.parent == null || identical(n, page.root) || n.tag == 'body' || _isAbs(n)) return false;
    // No height applies to an inline element, though it is drawn as a block for
    // the one it wraps (CSS 2.1 10.6.1).
    if (_isSplitInline(n)) return false;
    final high = parseLen(n['height'] == null ? null : _resolveCh(n, n['height']!));
    if (high == null || !high.isPx || high.px <= 0) return false;
    if (_replacedTags.contains(n.tag) || tagHooks.contains(n.tag) || _hasControlLine(n)) return false;
    if (_clips(n) || _scrolls(n) || _statedRatio(n) != null) return false;
    if ((n['max-height'] ?? 'none') != 'none') return false;
    final least = parseLen(n['min-height']);
    if (least != null && !least.isAuto && !least.isPx) return false;
    if (!const {'block', 'flow-root', 'list-item', 'inline-block', 'flex', 'inline-flex', 'grid'}.contains(_display(n))) {
      return false;
    }
    // Where a column breaks its items into lines.
    if (_columnFlex(n) && (n['flex-wrap'] ?? 'nowrap') != 'nowrap') return false;
    // As wide as it is tall, it keeps its shape: a round badge.
    final wide = _bb(n, 'width', horizontal: true);
    if (wide != null && wide.isPx && (wide.px - _bbOf(n, 'height', n['height'], horizontal: false)!.px).abs() < 1) {
      return false;
    }
    return Emitter._textOf(n).trim().isNotEmpty && !_sharesHeight(n);
  }

  /// Whether something in [n] is a share of its height, or gives way where [n]
  /// is short of it: what scrolls down a panel, or is cut at its end.
  bool _sharesHeight(Node n) {
    bool share(Node k, String p) => (parseLen(k[p])?.share ?? 0) != 0;
    if (_display(n).contains('grid')) {
      bool parts(String? rows) => rows != null && RegExp(r'fr\b|%').hasMatch(rows);
      if (parts(n['grid-template-rows']) || parts(n['grid-auto-rows'])) return true;
    }
    for (final k in _inFlow(n)) {
      if (k is! Node) continue;
      if (share(k, 'height') || share(k, 'min-height') || share(k, 'max-height') || _scrollsOn(k, 'y')) return true;
      if (_columnFlex(n) && (share(k, 'flex-basis') || (_leastZero(k, row: false) && k.kids.isNotEmpty))) return true;
      if (!(parseLen(k['height'])?.isPx ?? false) && _sharesHeight(k)) return true;
    }
    return false;
  }

  /// Whether the items [kids] of [n], or of a column like it in the list it is
  /// in, are taller than the column once their text is set larger.
  bool _outgrown(Node n, List<Kid> kids, double gap, {Len? least}) => _larger(() {
    final floor = least != null && least.isPx ? least.px : 0.0;
    bool fits(Node c, List<Kid> items) =>
        _fixedColumnFits(c, items, gap, fallbackMinH: math.max(floor, _heldHeight(c) ?? 0));
    return !fits(n, kids) || _linesLike(n).any((c) => _columnFlex(c) && !fits(c, _inFlow(c)));
  });

  /// Whether nothing holds [n] to less than what is in it, where the policy lets
  /// a box grow round its text: neither it nor a box it is laid out within has a
  /// height of its own.
  bool _growsFreely(Node n) =>
      _policy.fixedHeight == FixedHeightRule.grows &&
      (_bb(n, 'height', horizontal: false)?.isAuto ?? true) &&
      (n['max-height'] ?? 'none') == 'none' &&
      _heldAbove(n) == null;

  /// The height the boxes round [n] leave it where one of them is held to one
  /// and lays [n] out within it: 0 where it is not known how much that is, null
  /// where [n] may be as tall as what is in it.
  ///
  /// In CSS a box that is not stretched stands out of one too short for it; a
  /// Flutter parent hands its own height down as the most there is.
  double? _heldAbove(Node n) {
    double? room;
    var less = 0.0, part = false;
    double leaves(double high) => part ? 0 : math.max(0, math.min(room ?? double.infinity, high - less));
    for (var c = n; ;) {
      final p = c.parent;
      if (p == null || identical(c, page.root)) return room;
      less += _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom');
      if (_isAbs(c)) {
        final high = _placedHigh(c);
        return high == null ? room : leaves(high);
      }
      final display = _display(p);
      if (display.contains('table')) return room;
      final alone = _inFlow(p).where((k) => k is Node || (k as Run).text.trim().isNotEmpty).length == 1;
      if (display.contains('grid')) {
        final row = _rowsMayGrow(p) ? null : _rowRoom(c, p);
        if (row != null) return leaves(row);
      } else if (_columnFlex(p)) {
        final given = !(parseLen(c['flex-basis'])?.isAuto ?? true);
        final gives = _givesWay(c);
        if (given && gives) return 0;
        // What grows into the column, or gives way to it, is as tall as that
        // makes it. The others are as tall as they ask for.
        if (gives && (p['max-height'] ?? 'none') != 'none') return 0;
        if ((gives || (_num(c['flex-grow']) ?? 0) > 0) && (_statedHigh(p) != null || _heldAbove(p) != null)) return 0;
        if (!alone) return room;
      } else if (!_isFlexBox(p) && !alone) {
        return room;
      }
      if (_scrollsOn(p, 'y')) return room;
      less += (_padding(p) + _border(p)).v;
      final most = _bb(p, 'max-height', horizontal: false);
      if (most != null && most.keyword == null) {
        if (_viewHigh(most) case final high?) {
          room = leaves(high);
        } else if ((most.share ?? 0) == 0) {
          return 0;
        } else if (most.share! < 1) {
          part = true;
        }
      }
      final high = _statedHigh(p);
      if (high != null && high.keyword == null) {
        if (_viewHigh(high) case final high?) return leaves(high);
        if ((high.share ?? 0) == 0) return 0;
        if (high.share != 1 || high.px != 0) part = true;
      }
      if (_statedRatio(p) != null) return 0;
      c = p;
    }
  }

  /// The height stated on [n], null where the policy lets it grow round its
  /// text ([_mayGrow]) or it has none.
  Len? _statedHigh(Node n) {
    final high = _bbOf(n, 'height', n['height'], horizontal: false);
    return high == null || high.isAuto || (_policy.fixedHeight == FixedHeightRule.grows && _mayGrow(n)) ? null : high;
  }

  /// The height [n], out of the flow, takes of the box it is placed in: what
  /// its two insets leave it, or a share. 0 where that is not known, null where
  /// it is as tall as what is in it.
  double? _placedHigh(Node n) {
    if (!_isAbs(n)) return null;
    final part = parseLen(n['height']);
    final share = part != null && !part.viewport ? part.share ?? 0 : 0.0;
    final top = parseLen(n['top']), bottom = parseLen(n['bottom']);
    if (share == 0) {
      if (top == null || bottom == null || top.isAuto || bottom.isAuto) return null;
      if (!top.isPx || !bottom.isPx) return 0;
    }
    double? high;
    if (n['position'] == 'fixed') {
      high = 568;
    } else {
      Node? host = n.parent;
      while (host != null && !(_absAt[host]?.contains(n) ?? false)) {
        host = host.parent;
      }
      if (host == null) return 0;
      // Where it is let grow, that is the least it is.
      final own = _bbOf(host, 'height', host['height'], horizontal: false);
      final least = own ?? _bbOf(host, 'min-height', host['min-height'], horizontal: false);
      high = least == null || least.keyword != null ? null : _viewHigh(least);
      if (high != null) high -= _border(host).v;
    }
    if (high == null) return 0;
    return math.max(0, share == 0 ? high - top!.px - bottom!.px : high * share + part!.px);
  }

  /// [l] in px, in the lowest window; null for a share of what is round it.
  static double? _viewHigh(Len l) => l.isPx
      ? l.px
      : l.isFixed && l.viewport && l.vh > 0 && l.vw == 0
      ? l.px + l.vh * 568.0
      : null;

  /// Whether [n] is not known to have room in what the boxes round it are held
  /// to ([_heldAbove]), as it is and with its text set larger.
  bool _outgrowsAbove(Node n, {bool asContent = false}) {
    final room = _heldAbove(n);
    if (room == null) return false;
    bool fits() {
      final high = _estColumnItemHeight(n, availW: _wrapRoom(n.parent!), asContent: asContent);
      return high != null && high <= room - 4;
    }

    return !fits() || !_larger(fits);
  }

  /// Whether [n] is as tall as the line across the page it is an item of.
  bool _besideOthers(Node n) {
    final p = n.parent;
    if (p == null || _isAbs(n) || !_isFlexBox(p) || _columnFlex(p)) return false;
    if (!(_bb(n, 'height', horizontal: false)?.isAuto ?? true) || _growsFrom(n) != null) return false;
    final own = _Flex._bare(n['align-self']);
    final aligned = own == null || own == 'auto' ? _Flex._bare(p['align-items']) : own;
    return const {null, 'normal', 'stretch'}.contains(aligned);
  }

  /// [_heldHeight], within the padding and the border of [n].
  double? _heldInside(Node n) {
    final held = _heldHeight(n);
    return held == null ? null : held - (_padding(n) + _border(n)).v;
  }

  /// The height [n] is held to by the lines it is an item of, what stands
  /// beside it as tall as its content, or by its row of a grid: 0 where it is
  /// not known how much those leave it, null where none of them holds it.
  double? _heldHeight(Node n) {
    // [gives]: whether the box in turn is no taller than the one round it.
    var less = 0.0, known = true, gives = false;
    double? cap, most;
    double left(double high) => known ? math.min(cap ?? double.infinity, high - less) : 0;
    for (var c = n; ;) {
      final greatest = _bb(c, 'max-height', horizontal: false), h = _bb(c, 'height', horizontal: false);
      if (greatest != null) {
        if (_viewHigh(greatest) case final high?) {
          cap = math.min(cap ?? double.infinity, high - less);
          if (gives) most = left(high);
        }
      }
      if (h != null) {
        if (_viewHigh(h) case final high?) return left(high);
      }
      final p = c.parent;
      if (_isAbs(c)) {
        final high = _placedHigh(c);
        return high == null ? most : math.max(0, left(high));
      }
      if (p == null) return most;
      final sides = _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom');
      if (_display(p).contains('grid')) {
        final row = _heldRow(c, p);
        return row == null ? most : left(row - sides);
      }
      less += (_padding(p) + _border(p)).v + sides;
      if (h != null && h.share == 1 && h.px == 0) {
        gives = false;
        c = p;
        continue;
      }
      if (!_isFlexBox(p)) return most;
      if (_columnFlex(p)) {
        if ((_num(c['flex-grow']) ?? 0) == 0) return most;
        gives = _givesWay(c);
        final others = _inFlow(p).where((k) => !identical(k, c)).toList();
        less += _gap(p['row-gap']) * others.length;
        for (final k in others) {
          final high = k is Node && (_num(k['flex-grow']) ?? 0) == 0 ? _estColumnItemHeight(k) : null;
          if (high == null) {
            known = false;
          } else {
            less += high + _pxOf(k as Node, 'margin-top') + _pxOf(k, 'margin-bottom');
          }
        }
      } else {
        if (!_besideOthers(c)) return most;
        gives = true;
      }
      c = p;
    }
  }

  /// Whether [n], an item of a column, may be shorter than what is in it where
  /// the column is short of room (css-flexbox-1 4.5).
  bool _givesWay(Node n) => !(parseLen(n['min-height'])?.isAuto ?? true) || _isScrollContainer(n);

  /// The least room inside [n] for what wraps in it. A width nobody knows proves
  /// nothing about how text wraps: it counts as the least a column is.
  double _wrapRoom(Node n) {
    final room = _lineRoom(n, own: true, clampZero: true, shrunk: true);
    return room == null || room.isInfinite ? _leastWide : math.max(_leastWide, room);
  }

  /// Conservative check that every item in a fixed-height flex column fits
  /// within the container's inner height so `Column` cannot overflow; or by
  /// [likely], that they do in the room most windows leave it.
  bool _fixedColumnFits(
    Node n,
    List<Kid> kids,
    double gap, {
    double? fallbackMinH,
    bool skipGrowing = false,
    double extraReservedH = 0.0,
    bool likely = false,
  }) {
    final boxH = _bb(n, 'height', horizontal: false);
    double totalH;
    if (boxH != null && boxH.isPx) {
      totalH = boxH.px;
    } else if (boxH != null && boxH.isFixed && boxH.viewport && boxH.vh > 0 && boxH.vw == 0) {
      // Conservative mobile viewport height so `height: 100vh` app shells with
      // growing content keep native `Column`.
      totalH = boxH.px + boxH.vh * 568.0;
    } else if (fallbackMinH != null && fallbackMinH > 0) {
      totalH = fallbackMinH;
    } else {
      return false;
    }
    final maxH = _bb(n, 'max-height', horizontal: false);
    if (maxH != null && maxH.isPx) {
      totalH = math.min(totalH, maxH.px);
    } else if (maxH != null && maxH.isFixed && maxH.viewport && maxH.vh > 0 && maxH.vw == 0) {
      totalH = math.min(totalH, maxH.px + maxH.vh * 568.0);
    }
    final roomH = totalH - (_padding(n) + _border(n)).v - extraReservedH;
    final boxW = _bb(n, 'width', horizontal: true);
    final frameW = (_padding(n) + _border(n)).h;
    // Larger text wraps in the narrowest column [n] may be.
    final guess = likely || options.referenceOnly;
    final roomW = !guess || _zoom == 1 || (boxW != null && boxW.isPx)
        ? null
        : _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true);
    // Not known, a share of a narrow window for each of the columns it is in.
    final p = n.parent;
    final across = _zoom != 1 && p != null && _display(p).contains('grid')
        ? _Grid._plainGridTracks(p['grid-template-columns'], allowSingle: true)?.length ?? 1
        : 1;
    final innerW = !guess
        ? _wrapRoom(n)
        : roomW != null || across > 1
        ? math.max(_leastWide, (roomW ?? 300.0 / across) - frameW)
        : math.max(160.0, (boxW != null && boxW.isPx ? boxW.px : 320.0) - frameW);
    var estH = gap * (kids.length - 1);
    var allExplicitPx = true;
    for (final k in kids) {
      if (k is Run) {
        final t = n.text ?? _inheritedText(n);
        final txt = k.text.trim();
        final lh = _lineHeightPx(t) * _zoom;
        allExplicitPx = false;
        if (_oneLine(n, txt, wide: innerW)) {
          estH += lh;
        } else {
          final fs = (px(t['font-size']) ?? 14) * _zoom;
          final lines = _estWrappedLines(txt, fs * _charWidthFactor(t, txt), innerW);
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
        final childW = math.max(_leastWide, innerW - _pxOf(kn, 'margin-left') - _pxOf(kn, 'margin-right'));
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
      final canIntrinsic =
          !_Sizing._hasLayoutBuilderForIntrinsic(child) && !_Sizing._hasInfiniteWidthChild(child);
      child = !canIntrinsic ||
              (!options.referenceOnly && !_unbreakable(k) && _needsTrueMinIntrinsicWidth(k, across: _columnFlex(k.parent!)))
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
  ///
  /// [fills]: whether it is as tall as a box that is given its own height
  /// ([_fillsStretched]).
  String? _startColumnWhy(Node n, List<Kid> kids, {bool allowJustify = false, bool fills = false}) {
    final p = n.parent;
    if (p == null || identical(n, page.root)) return 'page-root';
    final pd = _display(p);
    final inRow = (pd == 'flex' || pd == 'inline-flex') && !(p['flex-direction'] ?? 'row').startsWith('column');
    final growingInCol = !options.referenceOnly &&
        _columnFlex(p) &&
        (_num(n['flex-grow']) ?? 0) > 0 &&
        !_clips(n) &&
        (parseLen(_laid(n, 'min-height'))?.isAuto ?? true);
    if (!inRow && !growingInCol && !fills && pd != 'grid' && pd != 'inline-grid') return 'not-a-cell';
    if (_display(n) != 'flex' || !_blockInFlowItem(n)) return 'out-of-flow';
    // Only a stretched item is given its line's (or area's) height; one the
    // parent aligns otherwise is as tall as its content, which a Column
    // given that room would not be.
    final fillsArea = _fillsArea(n);
    if (!growingInCol && !fills && !fillsArea) {
      final self = n['align-self'];
      final along = self == null || self == 'auto' ? (p['align-items'] ?? 'normal') : self;
      if (along != 'normal' && along != 'stretch') return 'not-stretched';
    }
    if (n['margin-top'] == 'auto' || n['margin-bottom'] == 'auto') return 'auto-margin';
    if (n['aspect-ratio'] != null && n['aspect-ratio'] != 'auto') return 'ratio';
    final h = _bb(n, 'height', horizontal: false);
    if (h != null && !h.isAuto && !fills && !fillsArea) return 'stated-height';
    final mh = parseLen(n['max-height']);
    if (mh != null && mh.keyword != 'none') return 'greatest-height';
    final j = n['justify-content'];
    if (!allowJustify && j != null && !const {'normal', 'flex-start', 'start'}.contains(j)) {
      return 'justified';
    }
    if (allowJustify && j != null && _Flex._isSafe(j)) return 'justified';
    if (!kids.every((k) => k is! Node || (_num(k['flex-grow']) ?? 0) == 0)) return 'growing-item';
    return null;
  }

  /// Whether [n], a grid's item, is as tall as its area by a height of 100%,
  /// however it is aligned there (css-grid-1 6.2): the row is sized as if it
  /// were `auto` (css-sizing-3 5.2.1), so that its content fits, and lays it
  /// out at the row's height, as a stretched item. An item of a flex row is not
  /// stretched by it (css-flexbox-1 8.3 asks for `auto`).
  bool _fillsArea(Node n) {
    final p = n.parent;
    return !options.referenceOnly &&
        p != null &&
        _display(p).contains('grid') &&
        // In a grid of a stated height the rows are what that leaves them.
        (_bb(p, 'height', horizontal: false)?.isAuto ?? true) &&
        (p['max-height'] ?? 'none') == 'none' &&
        _roomFits(p) &&
        _fillsWhole(n);
  }

  /// Whether [n] is the one box in a stretched one, and as tall by a height of
  /// 100%: a stretched item's height is definite (css-grid-1 6.2, css-flexbox-1
  /// 9.8), and no less than its content's.
  bool _fillsStretched(Node n) {
    final p = n.parent;
    return !options.referenceOnly &&
        p != null &&
        const {'block', 'flow-root'}.contains(_display(p)) &&
        _inFlow(p).every((k) => identical(k, n) || (k is Run && k.text.trim().isEmpty)) &&
        _fillsWhole(n) &&
        (_stretchedFlow(p) || (_fillsArea(p) && _blockInFlowItem(p)) || _fillsStretched(p));
  }

  /// Whether [n]'s border box is all of the height a share is of, by 100%.
  bool _fillsWhole(Node n) =>
      _isFullHeightShare(n) &&
      (_borderBox(n) || (_padding(n) + _border(n)).v == 0) &&
      _pxOf(n, 'margin-top') == 0 &&
      _pxOf(n, 'margin-bottom') == 0;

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
        // An item's display is blockified (css-display-3 2.7): a `<button>`.
        : options.referenceOnly
        ? const {'block', 'flow-root', 'list-item'}
        : const {'block', 'flow-root', 'list-item', 'inline-block'};
    if (!shapes.contains(_display(n))) return false;
    if (!_blockInFlowItem(n) || _inClosedDetails(n)) return false;
    final fillsArea = _fillsArea(n);
    final self = n['align-self'];
    final along = self == null || self == 'auto' ? (p['align-items'] ?? 'normal') : self;
    if (along != 'normal' && along != 'stretch' && !fillsArea) return false;
    if (n['margin-top'] == 'auto' || n['margin-bottom'] == 'auto') return false;
    if (n['aspect-ratio'] != null && n['aspect-ratio'] != 'auto') return false;
    if (_growsFrom(n) != null) return false;
    final h = _bb(n, 'height', horizontal: false);
    if (h != null && !h.isAuto && !fillsArea) return false;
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
        !(parseLen(_laid(p, 'min-height'))?.isZero ?? false) &&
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
    }.contains(along) &&
        _growsFrom(n) == null) {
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
          (p['max-height'] ?? 'none') == 'none') {
        final roomH = pBoxHPx - (_padding(p) + _border(p)).v - (_padding(n) + _border(n)).v - _pxOf(n, 'margin-top') - _pxOf(n, 'margin-bottom');
        final kids = [
          for (final k in _inFlow(n))
            if (k is Node || (k as Run).text.trim().isNotEmpty) k,
        ];
        final rowGap = _columnFlex(n) ? _gap(n['row-gap']) : 0.0;
        bool fitsAtZoom() {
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
          final tightPad = _zoom == 1 &&
              kids.every(
                (k) =>
                    k is Node &&
                    ((_bb(k, 'height', horizontal: false)?.isPx ?? false) ||
                        (Emitter._textOf(k).trim().length <= 12 && _textHigh(k) != null)),
              );
          return ok && estH + (tightPad ? 0.0 : 2.0) <= roomH;
        }
        if (fitsAtZoom() && _larger(fitsAtZoom)) return true;
      }
    }
    return false;
  }

  /// Whether [n] is an item in its parent's flow: not out of it, not stuck.
  bool _blockInFlowItem(Node n) => !const {'absolute', 'fixed', 'sticky'}.contains(n['position']);

  /// A block box of a plain column: a `Center` over its greatest width
  /// where its side margins are `auto`, its margins a `Padding`.
  X _plainChild(Node k, double top, double bottom, {bool tightH = false, String defaultAlign = 'Alignment.topLeft'}) {
    if (_atLeastItsContent(k)) {
      _Flex._hasItsWidth[k] = true;
      return _spilled(_buildPlainChild(k, top, bottom, tightH: tightH, defaultAlign: defaultAlign));
    }
    if (_bandCaches == null) return _buildPlainChild(k, top, bottom, tightH: tightH, defaultAlign: defaultAlign);
    return _cachedBox(
      k,
      (top, bottom, tightH, defaultAlign, _useNode?.id),
      () => _buildPlainChild(k, top, bottom, tightH: tightH, defaultAlign: defaultAlign),
    );
  }

  /// Whether [k] is a line no narrower than its items side by side, which
  /// stands out of a narrower box (`min-width: max-content`, css-sizing-3 5.1).
  bool _atLeastItsContent(Node k) =>
      !options.referenceOnly &&
      k['min-width'] == 'max-content' &&
      _isFlexBox(k) &&
      !_columnFlex(k) &&
      (k['flex-wrap'] ?? 'nowrap') == 'nowrap' &&
      _bb(k, 'max-width', horizontal: true) == null &&
      (_bb(k, 'width', horizontal: true)?.isAuto ?? true);

  /// [x] as it is, but a table that may run past its box ([_tableWidth]): the
  /// `Spill` round it gives it the box's width as a floor and no end, which a
  /// `SizedBox` as wide as its room would make an endless width.
  static X _heldToFloor(X x) {
    if (x is! Call || x.name != 'Spill' || x.named['fill'] == null || x.named['child'] == null) return x;
    X bare(X x) {
      if (x is! Ref) return _Sizing._stripOuterInfiniteWidth(x);
      final body = bare(x.body);
      return identical(body, x.body) ? x : _withBody(x, body);
    }

    final child = bare(x.named['child']!);
    return identical(child, x.named['child']) ? x : Call('Spill', named: {...x.named, 'child': child});
  }

  /// [x] given all the width it asks for, unless it takes that itself.
  X _spilled(X x) {
    for (X? c = x; c != null; c = c is Call ? c.named['child'] : null) {
      c = _Flex._drawn(c);
      if (c is Call && c.name == 'Spill') return x;
    }
    _usesCssBox = true;
    return Call('Spill', named: {'axis': const Lit('Axis.horizontal'), 'fill': const Lit('true'), 'child': x});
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
    // Neither is for an inline box, one round a block too (CSS 2.1 10.2).
    final split = !options.referenceOnly && _isSplitInline(k);
    final w = split ? null : parseLen(k['width']), maxW = split ? null : parseLen(k['max-width']);
    final fullShare = w != null && w.share == 1 && w.px == 0 && !w.viewport;
    final pctShare = !options.referenceOnly && w != null && w.share != null && w.share! > 0 && w.share! < 1 && w.px == 0 && !w.viewport;
    final legendFit = _isRenderedLegend(k) && (w == null || w.isAuto);
    final fitW =
        legendFit ||
        (!options.referenceOnly && w != null && (w.keyword == 'fit-content' || w.keyword == '-webkit-fit-content'));
    final hasRatioMaxW = (w == null || w.isAuto) &&
        Emitter._aspectRatio(k['aspect-ratio']) != null &&
        (() {
          final mh = parseLen(k['max-height']);
          final fh = parseLen(k['height']);
          return (mh != null && mh.isFixed) || (fh != null && fh.isFixed);
        })();
    final hasMaxW = hasRatioMaxW ||
        (maxW != null && (maxW.isFixed || (maxW.keyword == null && maxW.share != null && !maxW.viewport)));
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
    // [x] at a side of the room, its own width. An `Align` would also let go of
    // the least height the scroller holds it to ([_portFillers]).
    X beside(String side, X x) => _portFillers.contains(k)
        ? Call(
            'OverflowBox',
            named: {
              'alignment': Lit(side),
              'minWidth': const Lit('0'),
              'fit': const Lit('.deferToChild'),
              'child': x,
            },
          )
        : Call('Align', named: {'alignment': Lit(side), 'child': x});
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
    child = _heldToFloor(child);
    if (legendFit && !options.referenceOnly && !_contentWide(child)) {
      child = _shrinkWidth(child, node: k);
    }
    if (pctShare) {
      final side = alignCenter ? 'Alignment.topCenter' : (alignRight ? 'Alignment.topRight' : defaultAlign);
      if (w.share! == 0.0) {
        child = beside(side, Call('SizedBox', named: {'width': const Lit('0'), 'child': child}));
      } else {
        child = Call(
          'FractionallySizedBox',
          named: {
            'alignment': Lit(side),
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
      child = beside('Alignment.topCenter', child);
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
      child = beside('Alignment.topCenter', child);
    } else if (hasFixedW) {
      child = beside(alignRight ? 'Alignment.topRight' : defaultAlign, child);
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
      halfGutter = Len.expr(math.max(0.0, -pref.px / 2), 'math.max<double>(0, ($posExpr) / 2)', null, true);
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
      return 'closed-details';
    }
    if (_compressible(k) && (options.referenceOnly || !_isFullWidthShare(k))) {
      return 'percentage-picture';
    }
    if (_scrolls(k) &&
        (options.referenceOnly ||
            (!growsTightH && _scrollsOn(k, 'y') && !(_bb(k, 'height', horizontal: false)?.isFixed ?? false)))) {
      return 'clipping-item';
    }
    if (k['position'] == 'sticky' ||
        (_isPositioned(k) &&
            _z(k) != 0 &&
            (options.referenceOnly || hasNegMargin || (_absAt[k] ?? const []).isNotEmpty))) {
      return 'sticky-or-stacked-item';
    }
    if (options.referenceOnly && (_replacedTags.contains(k.tag) || _hasControlLine(k))) {
      return 'replaced-or-control';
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
    // A block `<svg>` that states no width is as wide as what it is in
    // (css-images-3 5.1).
    final fillsLine = !options.referenceOnly &&
        k.tag == 'svg' &&
        !flex &&
        _display(k) == 'block' &&
        svgAttrW == null &&
        (repW == null || repW.isAuto) &&
        (repMaxW == null || repMaxW.keyword == 'none') &&
        (_bb(k, 'height', horizontal: false)?.isAuto ?? true) &&
        _svgDims(k.svg ?? '').$3 != null;
    final okPlainReplaced = tagHooks.contains(k.tag) ||
        ((k.tag == 'img' || k.tag == 'svg') &&
            (_isFullWidthShare(k) ||
                fillsLine ||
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
      return 'replaced-or-control';
    }
    if (top < 0 || bottom < 0) return 'negative-margin';
    if (_centredBoundedMax(k) == null && !_centredMax(k)) {
      final w = parseLen(k['width']), minW = parseLen(k['min-width']), maxW = parseLen(k['max-width']);
      if (k['width'] != null && w == null) return 'bounded-percentage-width';
      if (k['max-width'] != null && maxW == null) return 'bounded-percentage-width';
      if (k['min-width'] != null && minW == null) return 'bounded-percentage-width';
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
      if (w != null && !w.isAuto && !okFixedW) return 'stated-width';
      final minRoom = !options.referenceOnly && minW?.keyword == 'min-content' ? _naturalRoom(k.parent!) : null;
      final idleMinW = minRoom != null &&
          (_contentLeastWidth(k) ?? double.infinity) <= minRoom - _pxOf(k, 'margin-left') - _pxOf(k, 'margin-right');
      if (minW != null && !minW.isZero && !minW.isAuto && !idleMinW && !_atLeastItsContent(k)) {
        return 'least-width';
      }
      if (maxW != null && maxW.keyword != 'none' && !okMaxW) return 'greatest-width';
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
          return 'auto-or-negative-margin';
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
    if (!okHeight) return 'height-not-px';
    for (final p in ['min-height', 'max-height']) {
      if (p == 'min-height' && _portFillers.contains(k)) continue;
      final l = _bb(k, p, horizontal: false);
      if (l != null && l.keyword == null && !l.isFixed) return 'bounded-height-not-px';
    }
    return null;
  }

  static final _flowWhy = Expando<String>('why a block flow is a FlexLine');

  /// Why [n] is not as tall as what is in it ([_contentTall]), for the
  /// emit stats; it reads as [_contentTall] does.
  String _tallWhy(Node n) {
    final p = n.parent;
    if (p == null || identical(n, page.root)) return 'page-root';
    if (n['aspect-ratio'] != null && n['aspect-ratio'] != 'auto') return 'ratio';
    if (_columnFlex(p)) {
      if ((_num(n['flex-grow']) ?? 0) != 0) return 'grown-by-column';
      if (_clips(n)) return 'clipping-column-item';
      final b = parseLen(n['flex-basis']);
      if (b != null && !b.isAuto) return 'column-item-basis';
      final mh = n['min-height'];
      if (mh != null && mh != 'auto') return 'column-item-least-height';
    } else {
      final d = _display(p);
      if (d == 'flex' || d == 'inline-flex') return 'row-item';
      if (d == 'grid' || d == 'inline-grid') return 'grid-item';
      if (!const {'block', 'flow-root', 'list-item', 'inline-block', 'table-cell'}.contains(d)) return 'in-$d';
    }
    if (_replacedTags.contains(p.tag) || _hasControlLine(p)) return 'in-control';
    if (!_blockInFlow(n)) return 'out-of-flow';
    if (n['position'] == 'sticky') return 'sticky';
    if (_inClosedDetails(n)) return 'closed-details';
    final h = _bb(n, 'height', horizontal: false);
    if (h != null && !h.isAuto) return 'stated-height';
    return 'greatest-height';
  }

  /// Whether [n] is as tall as what is in it: a block of `auto` height and
  /// no greatest one, in its parent's block flow, which lays it out at its
  /// content's height (or its least height, which is more).
  bool _contentTall(Node n, {bool flex = false, bool grid = false}) {
    final p = n.parent;
    if (p == null || identical(n, page.root)) {
      if (!grid && identical(n, page.root) && _plainRoot) {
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
        : {'block', 'flow-root', 'list-item', if (!options.referenceOnly) 'table-cell'};
    if (!shapes.contains(_display(n))) return false;
    if (options.referenceOnly && _inClosedDetails(n)) return false;
    // A cell's content keeps its own depth: the cell places it in the row's.
    if (_display(n) == 'table-cell') return true;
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
        // Centred, it has the width of what it is set in to stretch its blocks
        // to; at an edge there is no end to it.
        if (unpainted && alignSafe) {
          return _staticAlong(n, p, horizontal: true) == 0 ||
              _inFlow(n).where((k) => k is Node || (k as Run).text.trim().isNotEmpty).length < 2;
        }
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
                          (p['max-height'] ?? 'none') == 'none' &&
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
              (_Grid._plainGridTracks(p['grid-template-columns'], allowSingle: true)?.length == 1)) &&
          // Its rows share what it is deeper than them, and the item with them.
          !(_deeperThanRows(p) && _Grid._rowsShare(p, null) && _stretchedInRow(n, p));
      // CSS Flexbox §9.4: a non-stretched auto-height flex column in an
      // auto-height horizontal flex row is sized strictly to its content height
      // along the cross axis without risk of overflowing a shorter row height.
      final unstretchedRowFlexItem = !options.referenceOnly &&
          !grid &&
          const {'flex', 'inline-flex'}.contains(_display(p)) &&
          !(p['flex-direction'] ?? 'row').startsWith('column') &&
          (_bb(p, 'height', horizontal: false)?.isAuto ?? true) &&
          (p['max-height'] ?? 'none') == 'none' &&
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

  static final _baselineItems = Expando<bool>('alignsBaseline');

  /// Whether [p] sets any of its items on a baseline.
  bool _alignsBaseline(Node p) => _baselineItems[p] ??=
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
    final hasInlineNode = !options.referenceOnly && run.any((k) => k is Node && k.tag != 'br' && k.tag != 'wbr' && !_floated(k));
    final X spanExpr;
    final bool hasEmoji;
    if (!hasInlineNode) {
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
      List<X> buildSpans(List<Kid> items, Map<String, String> parentT, Node parentNode, {Node? activeLink}) {
        final out = <X>[];
        for (final k in items) {
          if (k is Run) {
            var part = k.text.replaceAll(RegExp(r'[ \n\r\t\f]+'), ' ');
            if (spaced && part.startsWith(' ')) part = part.substring(1);
            if (part.isEmpty) continue;
            spaced = part.endsWith(' ');
            if (_Text._emoji.hasMatch(part)) foundEmoji = true;
            out.add(Call('TextSpan', named: {'text': Lit(str(part))}));
            continue;
          }
          final kn = k as Node;
          if (kn.tag == 'br') {
            out.add(Call('TextSpan', named: {'text': Lit(str('\n'))}));
            spaced = true;
            continue;
          }
          if (kn.tag == 'wbr') {
            out.add(Call('TextSpan', named: {'text': Lit(str(_Text._zwsp))}));
            continue;
          }
          if (_floated(kn)) {
            out.add(Call('TextSpan', named: {'text': Lit(str('\uFFFC'))}));
            continue;
          }
          if (_atomic(kn)) {
            X child = _box(kn, const Ctx(Parent.row));
            if (!_contentWide(child)) {
              child = !_Sizing._hasLayoutBuilderForIntrinsic(child) && !_Sizing._hasInfiniteWidthChild(child)
                  ? Call('IntrinsicWidth', named: {'child': child})
                  : _shrinkWidth(child);
            }
            final va = kn['vertical-align'] ?? 'baseline';
            final (pa, pd, _, pxh) = _fontBox(parentT);
            final isBorderBottomInput =
                kn.tag == 'input' && const {'checkbox', 'radio', 'range'}.contains(_controlKind(kn));
            var m = _marginEdges(kn);
            if (isBorderBottomInput && va == 'baseline' && m.b > 0) {
              final plh = _lineHeightPx(parentT);
              final strutBelow = pd + (plh - pa - pd) / 2;
              if (m.b <= strutBelow + 0.01) {
                m = Edges(m.l, m.t, m.r, 0, x: m.x);
              }
            }
            if ([m.l, m.t, m.r, m.b].any((e) => e < 0)) {
              _usesCssBox = true;
              child = Call('Inset', named: {'insets': _insets(m, prop: 'margin', of: kn), 'child': child});
            } else if (!m.isZero) {
              child = _pad(m, child);
            }
            if (activeLink != null &&
                !(kn.tag == 'a' && kn.attrs.containsKey('href')) &&
                (kn.callback == null || kn.callback!.isEmpty)) {
              child = _interactiveInline(activeLink, child, runNode: kn);
            }
            var align = (_baselineAtBottom(kn) || kn.tag == 'img' || (kn.tag == 'svg' && _display(kn) == 'inline'))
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
                  'child': _inSpan(child),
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
          final nextLink = (!options.referenceOnly && kn.tag == 'a' && kn.attrs.containsKey('href')) ? kn : activeLink;
          final kidsOut = buildSpans(_inFlow(kn), kt, kn, activeLink: nextLink);
          if (kidsOut.isEmpty) continue;
          final Edges pad = _padding(kn), bor = _border(kn), mar = _marginEdges(kn);
          final prevUse = _useNode;
          _useNode = kn;
          final Tok? styleTok;
          final List<({Call dec, Edges? clip, bool hasBorder})> decs;
          try {
            styleTok = _spanStyle(kt, parentT, foundEmoji, node: kn, parentNode: parentNode);
            final bgRaw = kn['background-color'];
            final bgArgb = bgRaw == null ? null : _paintColorArgb(kn, bgRaw);
            final hasBg = !_bgColorClippedToText(kn) && bgArgb != null && (bgArgb >>> 24) > 0;
            final (radius, rounded) = _radius(kn);
            final border = bor.isZero ? null : _borderX(kn, bor, rounded);
            decs = _inlineFrameDecorations(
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
          final leadEdge = mar.l + bor.l + pad.l;
          final trailEdge = mar.r + bor.r + pad.r;
          if (decs.isNotEmpty) {
            final (ka, kd, _, _) = _fontBox(kt);
            final vert = Edges(0, pad.t + bor.t, 0, pad.b + bor.b);
            final horizMar = Edges(mar.l, 0, mar.r, 0);
            (Edges, Edges) frameEdges(Edges? layerClip) {
              if (layerClip == null) return (vert, horizMar);
              return (
                Edges(0, math.max(0.0, pad.t + bor.t - layerClip.t), 0, math.max(0.0, pad.b + bor.b - layerClip.b)),
                Edges(mar.l + layerClip.l, 0, mar.r + layerClip.r, 0),
              );
            }

            final frameKids = <X>[
              if (leadEdge > 0) Call('edgeSpan', pos: [nx(leadEdge)], ctorConst: false),
              ...kidsOut,
              if (trailEdge > 0) Call('edgeSpan', pos: [nx(trailEdge)], ctorConst: false),
            ];
            final (lastVert, lastMar) = frameEdges(decs.last.clip);
            Call frameSpan = Call(
              'InlineFrameSpan',
              named: {
                'decoration': decs.last.dec,
                'insets': lastVert.isZero ? null : _insets(lastVert, of: kn),
                'margin': lastMar.isZero ? null : _insets(lastMar, prop: 'margin', of: kn),
                'ascent': nx(ka),
                'descent': nx(kd),
                'style': styleTok,
                'children': ListX(frameKids),
              },
            );
            for (var j = decs.length - 2; j >= 0; j--) {
              final (layerVert, layerMar) = frameEdges(decs[j].clip);
              frameSpan = Call(
                'InlineFrameSpan',
                named: {
                  'decoration': decs[j].dec,
                  'insets': layerVert.isZero ? null : _insets(layerVert, of: kn),
                  'margin': layerMar.isZero ? null : _insets(layerMar, prop: 'margin', of: kn),
                  'ascent': nx(ka),
                  'descent': nx(kd),
                  'children': ListX([frameSpan]),
                },
              );
            }
            frameSpan.sourceNode = kn;
            out.add(frameSpan);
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
          } else if (kidsOut.length == 1 &&
              kidsOut.single is Call &&
              (kidsOut.single as Call).name == 'TextSpan' &&
              (kidsOut.single as Call).named['style'] == null &&
              (kidsOut.single as Call).named['children'] == null) {
            final single = kidsOut.single as Call;
            out.add(Call('TextSpan', named: {'text': single.named['text'], 'style': styleTok})..sourceNode = kn);
          } else {
            out.add(Call('TextSpan', named: {'style': styleTok, 'children': ListX(kidsOut)})..sourceNode = kn);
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
    final line = _lineHeightPx(t);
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
    // Hidden in a closed `details`: no room, its float and its margins with it.
    // On a line it is still what the line's anchor for it stands for.
    if (_inClosedDetails(c)) {
      _nestedFlows[c] = false;
      return Call(
        'FloatSlot',
        named: {
          'float': onLine && side != null ? Lit(side) : null,
          'onLine': onLine ? const Lit('true') : null,
          'child': _box(c, const Ctx(Parent.root)),
        },
      );
    }
    // A plain block is laid out by this flow, as a flow nested in it, where
    // this flow can walk through what frames it. Where it cannot, the block
    // is laid out by a flow of its own, which finds room beside the floats as
    // a formatting context does; its margins still collapse with its
    // children's, since CSS starts no context there.
    final plain = side == null && !_ownContext(c);
    final nests = plain && _nests(c);
    _nestedFlows[c] = nests && !_reframed(c);
    var child = _childOfCell(c);
    if (_nestedFlows[c]! && !_reachesNested(child)) {
      _nestedFlows[c] = false;
      child = _childOfCell(c);
    }
    final apart = nests && !_nestedFlows[c]!;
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
      final raw = parseLen(_laid(c, p));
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
    final (top, bottom) = apart ? _outer(c) : (mpx(mt), mpx(mb));
    final margin = Edges(mpx(ml), dropTop ? 0 : top, mpx(mr), dropBottom ? 0 : bottom);
    final share = Edges(msh(ml), dropTop ? 0 : msh(mt), msh(mr), dropBottom ? 0 : msh(mb));
    final frame = _padding(c) + _border(c);
    final anyShare = [wf, hf, minWf, maxWf, minHf, maxHf].any((x) => x != null);
    return Call(
      'FloatSlot',
      named: {
        'float': side == null ? null : Lit(side),
        'onLine': onLine ? const Lit('true') : null,
        'clear': clear == null ? null : Lit(clear),
        'bfc': apart || side == null && !plain ? const Lit('true') : null,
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
        'child': child,
      },
    );
  }

  /// Whether the plain block [c] of a FloatFlow holds lines or blocks for a
  /// flow nested in it to lay out.
  bool _nests(Node c) =>
      (c.marker?.markerPosition == 'inside' || _inFlow(c).any((k) => k is! Run || k.text.trim().isNotEmpty)) &&
      (_simpleFloatLines(c) || _inFlow(c).any((k) => k is Node && !_inlineLike(k)));

  /// The widgets a FloatFlow walks through to the flow nested in a child of
  /// it: css_box's `hostable`, by the widget that makes each render object it
  /// names. A widget not named here moves or measures what it holds.
  static const _hostedThrough = {
    // No render object of their own, or those of the widgets below.
    'DefaultTextStyle', 'DefaultTextStyle.merge', 'KeyedSubtree', 'HtmlAnchorTarget', 'HtmlFormScope', //
    'HtmlLink', 'StateOwner', 'StateToggle',
    'Padding', 'SizedBox', 'ConstrainedBox',
    'ColoredBox', 'DecoratedBox', 'SnappedBackground', 'CustomPaint', 'RepaintBoundary', 'BackdropFilter',
    'ClipRect', 'ClipRRect', 'ClipPath',
    'Transform', 'Transform.translate', 'Transform.scale', 'Transform.rotate', 'FractionalTranslation',
    'GestureDetector', 'MouseRegion', 'Listener', 'IgnorePointer', 'Semantics', 'ExcludeSemantics', 'Opacity',
  };

  /// Whether a FloatFlow round [x] walks through it to a flow nested in it.
  static bool _reachesNested(X? x) => switch (x) {
    Ref(:final body) => _reachesNested(body),
    Call(name: 'FloatFlow', :final named) => named.containsKey('nested'),
    // Its content is the first child that is not positioned.
    Call(name: 'Stack', :final named) => switch (named['children']) {
      ListX(:final items) => _reachesNested(
        items.where((k) => k is! Call || !k.name.startsWith('Positioned')).firstOrNull,
      ),
      _ => false,
    },
    Call(:final name, :final named) => _hostedThrough.contains(name) && _reachesNested(named['child']),
    _ => false,
  };

  /// Whether a state of [c] frames it with a widget a FloatFlow does not walk
  /// through: what filters, blends or masks it, or the `AnimatedOpacity` that
  /// fades it. It is laid out apart in every state then, so that none moves it.
  bool _reframed(Node c) =>
      const ['filter', 'mix-blend-mode', 'mask-image', '-webkit-mask-image'].any((p) => _changes(c, p)) ||
      _changes(c, 'opacity') && _everyStyle(c).any((s) => _timingOf(s, const {'opacity'}) != null);
}
