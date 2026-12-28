part of '../emitter.dart';

/// Grid containers: Tracks of TrackCells (css-grid-1), and the track
/// lists, areas and spans that place them.
extension _Grid on Emitter {
  /// A grid container (css-grid-1) as a css_box Tracks: its track lists,
  /// areas, gaps and alignment, each item a TrackCell.
  X _grid(Node n) {
    stats.grids++;
    if (!options.referenceOnly && (_absAt[n] ?? const []).isEmpty && !_isAbs(n) && _rowsFoldAway(n)) {
      stats.plainFlows++;
      return Call('SizedBox', named: {'height': nx(0)});
    }
    final forcedTracks = n.id != null && _forceTracksIds.contains(n.id);
    final condKids = _hasConditionalChildren(n) && (options.referenceOnly || _hasStateToggledChildren(n));
    _gridWhy[n] = null;
    if ((!options.referenceOnly || _allowChecked(n, 'grid', 'C-GRID', 'Tracks', 'Column')) && !forcedTracks) {
      if ((condKids ? null : _gridColumn(n)) ??
              (condKids ? null : _gridCell(n)) ??
              (!options.referenceOnly && !condKids ? _gridRows(n) : null) ??
              (!options.referenceOnly && !condKids ? _autoFitGrid(n) : null)
          case final plain?) {
        if (n.id != null) _notePlainGrid(n.id!);
        return plain;
      }
    }
    final why = forcedTracks
        ? _acrossBands(_gridBandWhy, n)
        : _gridWhy[n] ?? (condKids ? 'state-toggled-items' : 'reference-path');
    if (!forcedTracks) _gridBandWhy[_origin[n.id] ?? n] = why;
    _usesCssBox = true;
    _plainGridNodes.remove(n);
    final areas = _areas(n['grid-template-areas']);
    // The absolutely positioned boxes this grid is the containing block of
    // are its items too, out of the flow (css-grid-1 9.1): their containing
    // block is the area their lines name. Not `fixed`: the viewport is its.
    final pad = _padding(n);
    final outOfFlow = [
      for (final a in _absAt[n] ?? const <Node>[])
        if (a['position'] != 'fixed' && !tagHooks.contains(n.tag) && _areaInTracks(n, a, pad, areas)) a,
    ];
    for (final a in outOfFlow) {
      _markPlaced(a);
    }
    final columns = _trackList(n, n['grid-template-columns']);
    final grown = _rowsGrow(n);
    String? down(String? tracks) => grown ? _leastRows(tracks) : tracks;
    final rows = _trackList(n, down(n['grid-template-rows']));
    final autoColumns = _trackList(n, n['grid-auto-columns']);
    final autoRows = _trackList(n, down(n['grid-auto-rows']));
    final flow = n['grid-auto-flow'] ?? 'row';
    final cg = _gridGap(n, n['column-gap']), rg = _gridGap(n, n['row-gap']);
    final (floorW, floorH) = _repeatFloors(n);
    // In tree order, the absolutely positioned items among the rest:
    // Tracks paints its children by [_paintLevel], ties in the order given
    // (CSS 2.1 Appendix E), and places only those in the flow.
    final children = <X>[];
    final childOrders = <(int, int)>[];
    final trackFlexOrder = outOfFlow.isEmpty && _hasStatefulFlexOrder(n);
    final later = [...outOfFlow]..sort((a, b) => _orderOf(a).compareTo(_orderOf(b)));
    var next = 0;
    for (final (k, ord, doc) in _inFlowOrdered(n)) {
      if (k is Run) {
        if (k.text.trim().isNotEmpty) {
          // An anonymous grid item (css-grid-1 6.1) is placed by the grid's
          // justify-items: anything but stretch shrinks it to its content,
          // as it does an element ([_shrinksInArea]).
          final along = n['justify-items'] ?? 'normal';
          final text = _text(n, [k]);
          children.add(along == 'stretch' || along == 'normal' || along == 'legacy' ? text : _shrinkWidth(text));
          if (trackFlexOrder) childOrders.add((ord, doc));
        }
        continue;
      }
      while (next < later.length && _orderOf(later[next]) < _orderOf(k as Node)) {
        children.add(_trackCell(later[next++], areas, grid: n, positionedIn: pad));
      }
      children.add(_trackCell(k as Node, areas, grid: n));
      if (trackFlexOrder) childOrders.add((ord, doc));
    }
    for (final a in later.skip(next)) {
      children.add(_trackCell(a, areas, grid: n, positionedIn: pad));
    }
    for (final c in children) {
      if (c is Call && c.name == 'TrackCell') _cssBox(c, why);
    }
    if (!options.referenceOnly && children.isEmpty && !_hasConditionalChildren(n)) {
      return Call('SizedBox.shrink');
    }
    if (n.id != null) _noteTracks(n.id!);
    final tracks = Call(
      'Tracks',
      named: {
        'containerPadding': outOfFlow.isEmpty || pad.isZero ? null : _insets(pad, prop: 'padding', of: n),
        'columns': columns == null || columns.isEmpty ? null : ListX(columns),
        'rows': rows == null || rows.isEmpty ? null : ListX(rows),
        'flow': switch (flow.replaceAll(' ', '')) {
          'column' => const Lit('TrackFlow.column'),
          'rowdense' || 'dense' || 'denserow' => const Lit('TrackFlow.rowDense'),
          'columndense' || 'densecolumn' => const Lit('TrackFlow.columnDense'),
          _ => null,
        },
        'autoColumns': autoColumns == null || autoColumns.isEmpty ? null : ListX(autoColumns),
        'autoRows': autoRows == null || autoRows.isEmpty ? null : ListX(autoRows),
        'spacing': cg.$1,
        'runSpacing': rg.$1,
        'spacingFraction': cg.$2 == null ? null : nx(cg.$2!),
        'runSpacingFraction': rg.$2 == null ? null : nx(rg.$2!),
        'align': _cellAlign(n['align-items']),
        'justify': _cellAlign(n['justify-items']),
        'alignContent': grown && !_asTallAsRows(n) && const {'normal', 'stretch'}.contains(n['align-content'] ?? 'normal')
            ? const Lit('TrackContent.start')
            : _trackContent(n['align-content']),
        'justifyContent': _trackContent(n['justify-content']),
        'textDirection': _rtl(n) ? const Lit('TextDirection.rtl') : null,
        'minWidth': floorW == null ? null : nx(floorW),
        'minHeight': floorH == null ? null : nx(floorH),
        'children': ListX(children, flexOrder: trackFlexOrder && childOrders.length == children.length ? childOrders : null),
      },
    );
    return _cssBox(tracks, why);
  }

  /// Whether [n], a grid of one `0fr` row, is no taller than nothing: every
  /// item is in that row, no other row is made for one, and none of them holds
  /// it open or is seen out of it. The row of an accordion that is shut.
  bool _rowsFoldAway(Node n) {
    if ((n['grid-template-rows'] ?? '').trim() != '0fr') return false;
    final items = <Node>[];
    for (final k in _inFlow(n)) {
      if (k is Node) {
        if (!_foldsInRow(k, n)) return false;
        items.add(k);
      } else if (k is Run && k.text.trim().isNotEmpty) {
        // An anonymous item (css-grid-1 6.1) is as tall as its text at least.
        return false;
      }
    }
    return _inFirstRow(n, items);
  }

  /// Whether [k], an item of [grid], leaves a `0fr` row without a height: its
  /// least height is 0 (css-grid-1 6.6), nothing of its own adds to that
  /// (12.5), and what it holds is clipped.
  bool _foldsInRow(Node k, Node grid) {
    // What the host puts there is as tall, and as many, as it likes.
    if (k.hasRepeat || k.hasSlot || _statedRatio(k) != null) return false;
    final least = parseLen(k['min-height']);
    if (!(least == null || least.isAuto ? _isScrollContainer(k) : least.isZero)) return false;
    // A share of a height that is `auto` is `auto` (CSS 2.1 10.5).
    final high = parseLen(k['height']);
    if (high != null && !high.isAuto && (high.share == null || high.px != 0 || high.viewport)) return false;
    bool flat(Edges e) => e.t == 0 && e.b == 0;
    return flat(_padding(k)) &&
        flat(_border(k)) &&
        flat(_shares(k, 'padding')) &&
        flat(_shares(k, 'margin')) &&
        _pxOf(k, 'margin-top') == 0 &&
        _pxOf(k, 'margin-bottom') == 0 &&
        (_clips(k) || _clips(grid));
  }

  static final _zeroFrRx = RegExp(r'(?:^|[\s(,])0(?:\.0+)?fr\b');

  /// The height of [c]'s own padding and border, where nothing else keeps a
  /// `0fr` row of [grid] open: what it holds is clipped (css-grid-1 12.5).
  X? _leastInFoldedRow(Node c, Node grid) {
    if (!_zeroFrRx.hasMatch(grid['grid-template-rows'] ?? '') || !_isScrollContainer(c)) return null;
    final edges = (_padding(c) + _border(c)).v;
    return edges > 0 ? nx(edges) : null;
  }

  /// Whether [items], those of a grid [n] with one explicit row, are all placed
  /// in it (css-grid-1 8.5), so that there is no implicit row.
  bool _inFirstRow(Node n, List<Node> items) {
    final template = n['grid-template-areas'] ?? 'none';
    final areas = _areas(template);
    if ('"'.allMatches(template).length > 2) return false;
    var across = 0, anyColumnNamed = false, allRowsNamed = true;
    for (final k in items) {
      final lines = [
        for (final p in const ['grid-row-start', 'grid-row-end', 'grid-column-start', 'grid-column-end'])
          (k[p] ?? 'auto').trim(),
      ];
      // A line no one named is after the explicit ones (8.3).
      if (lines.any((l) => l != 'auto' && !l.startsWith('span') && int.tryParse(l) == null && !areas.containsKey(l))) {
        return false;
      }
      final (row, rowEnd, rows) = _placement(lines[0], lines[1], areas, false, n['grid-template-rows']);
      final (column, columnEnd, columns) = _placement(lines[2], lines[3], areas, true, n['grid-template-columns']);
      final named = row != null || rowEnd != null;
      // Lines are counted from 0 here, and the last one is -1.
      if (rows != 1 || named && !((row == null || row == 0) && (rowEnd == null || rowEnd == 1 || rowEnd == -1))) {
        return false;
      }
      if (!named) allRowsNamed = false;
      if (column != null || columnEnd != null) anyColumnNamed = true;
      across += columns;
    }
    // Each goes to a free column of the row it names, and one alone is first.
    if (allRowsNamed || items.length == 1) return true;
    // Two that name one column are placed one below the other.
    if (anyColumnNamed) return false;
    return (n['grid-auto-flow'] ?? 'row').startsWith('column') || across <= _leastColumns(n, areas);
  }

  /// How many explicit columns [n] has at least: `auto-fill` makes one or more.
  int _leastColumns(Node n, Map<String, (int, int, int, int)> areas) {
    int count(String tracks) {
      var out = 0;
      for (final t in _topLevel(tracks.replaceAll(RegExp(r'\[[^\]]*\]'), ' '))) {
        final repeated = RegExp(r'^repeat\(\s*([\w-]+)\s*,(.*)\)$').firstMatch(t);
        out += repeated == null ? 1 : (int.tryParse(repeated[1]!) ?? 1) * count(repeated[2]!);
      }
      return out;
    }

    final template = (n['grid-template-columns'] ?? 'none').trim();
    return [1, if (template != 'none') count(template), ...areas.values.map((a) => a.$4)].reduce(math.max);
  }

  static final _gridWhy = Expando<String>('why a grid is Tracks');

  /// [_gridWhy] as another width band has it, by the element of every band.
  static final _gridBandWhy = Expando<String>('why a grid is Tracks in a band');

  /// What about [n]'s column tracks no `Row` of cells lays out.
  static String _unevenTracksWhy(Node n) {
    final raw = n['grid-template-columns'] ?? 'none';
    if (raw == 'none') return 'implicit-columns';
    if (raw.contains('auto-fit') || raw.contains('auto-fill')) return 'auto-repeat-tracks';
    if (RegExp('min-content|max-content|fit-content').hasMatch(raw)) return 'content-sized-tracks';
    if (raw.contains('%')) return 'percentage-tracks';
    return raw.contains('minmax(') ? 'bounded-tracks' : 'uneven-tracks';
  }

  static const _gridShapeKeys = {
    'display', 'grid-template-columns', 'grid-auto-columns', 'grid-auto-flow', 'grid-template-rows', //
    'grid-auto-rows', 'grid-template-areas', 'justify-content', 'justify-items',
  };

  /// A grid of one column whose rows are as tall as their items, as a
  /// `Column` with `spacing`: its items placed down the column one to a
  /// row (css-grid-1 8.5), each stretched across it (11.6), with no free
  /// space for its `auto` rows to share (11.8), as the grid is as tall as
  /// its content ([_contentTall]). Where each item is a plain column's child
  /// ([_plainBlockWhy]) it lays out as Tracks does. Why a one-column grid
  /// stays Tracks is kept for the emit stats.
  X? _gridColumn(Node n) {
    X? no(String why) {
      _gridWhy[n] = 'one-column: $why';
      return null;
    }

    final display = _display(n);
    if (display != 'grid' && (options.referenceOnly || display != 'inline-grid')) return null;
    const fills = {'1fr', 'minmax(0px, 1fr)', 'minmax(0, 1fr)', '100%'};
    var columns = (n['grid-template-columns'] ?? 'none').trim();
    if (!options.referenceOnly) columns = _repeatOnce.firstMatch(columns)?[1]?.trim() ?? columns;
    final implicit = (n['grid-auto-columns'] ?? 'auto').trim();
    if (columns != 'none' && columns != 'auto' && !fills.contains(columns)) return null;
    if (columns == 'none' && implicit != 'auto' && !fills.contains(implicit)) return null;
    if (!(n['grid-auto-flow'] ?? 'row').startsWith('row') && n['grid-auto-flow'] != 'dense') return null;
    // An `auto` column fills the grid only where the content is stretched (11.8).
    final j = n['justify-content'];
    final okJustify = j == null || j == 'normal' || j == 'stretch' || (!options.referenceOnly && j == 'center');
    if (!fills.contains(columns) && !okJustify) return no('column-not-stretched');
    final rawRows = (n['grid-template-rows'] ?? 'none').trim();
    final explicitColRows = !options.referenceOnly &&
            rawRows != 'none' &&
            rawRows != '1fr' &&
            (n['grid-auto-rows'] ?? 'auto') == 'auto'
        ? _plainGridTracks(rawRows, allowSingle: true)
        : null;
    if ((rawRows != 'none' && (options.referenceOnly || (rawRows != '1fr' && explicitColRows == null))) ||
        (n['grid-auto-rows'] ?? 'auto') != 'auto') {
      return no('stated-row-tracks');
    }
    if ((n['grid-template-areas'] ?? 'none') != 'none') return no('named-areas');
    if (options.referenceOnly && n.ranges.any((r) => r.style.keys.any(_gridShapeKeys.contains))) {
      return no('shape-changes-with-width');
    }
    if ((_absAt[n] ?? const []).isNotEmpty) return no('positioned-boxes');
    final ac = n['align-content'];
    final mainAlign = switch (ac) {
      'center' => 'MainAxisAlignment.center',
      'end' || 'flex-end' => 'MainAxisAlignment.end',
      'space-between' => 'MainAxisAlignment.spaceBetween',
      'space-around' => 'MainAxisAlignment.spaceAround',
      'space-evenly' => 'MainAxisAlignment.spaceEvenly',
      _ => 'MainAxisAlignment.start',
    };
    final hasExplicitFrRows = explicitColRows != null && explicitColRows.any((t) => t.kind == 'fr');
    final boxHCol = _bb(n, 'height', horizontal: false);
    final explicitFixedH = !options.referenceOnly &&
        explicitColRows != null &&
        boxHCol != null &&
        (boxHCol.isPx || (boxHCol.isFixed && boxHCol.viewport && boxHCol.vh > 0 && boxHCol.vw == 0));
    final fixedBoxAlign = !options.referenceOnly &&
        (boxHCol?.isFixed ?? false) &&
        !_clips(n) &&
        mainAlign != 'MainAxisAlignment.start';
    final aligned = !options.referenceOnly && !_contentTall(n, grid: true) && !_stretchedFlow(n, grid: true) && _alignedItem(n);
    if (!_contentTall(n, grid: true) &&
        (options.referenceOnly || (!_stretchedFlow(n, grid: true) && !aligned && !fixedBoxAlign && !explicitFixedH))) {
      return no('held-height');
    }
    if (_baselineAsked(n)) return no('baseline-asked');
    if (_childShares(n)) return no('percentage-size');
    if (_columnRtl(n)) return no('right-to-left');
    final minH = parseLen(_laid(n, 'min-height'));
    final okMinH = !options.referenceOnly && mainAlign == 'MainAxisAlignment.start' && !_clips(n);
    if (minH != null && !minH.isZero && !minH.isAuto && !okMinH) return no('least-height');
    final (gap, gapShare) = _gridGap(n, n['row-gap']);
    if (gapShare != null) return no('percentage-gap');
    final ji = n['justify-items'];
    final cross = switch (ji ?? 'stretch') {
      'normal' || 'stretch' || 'legacy' => 'CrossAxisAlignment.stretch',
      'start' || 'flex-start' || 'left' => 'CrossAxisAlignment.start',
      'center' => 'CrossAxisAlignment.center',
      'end' || 'flex-end' || 'right' => 'CrossAxisAlignment.end',
      _ => null,
    };
    if (cross == null) return no('cross-not-stretched');
    final items = <Node>[];
    for (final k in _inFlow(n)) {
      if (k is Run) {
        if (k.text.trim().isNotEmpty) return no('text-run-item');
        continue;
      }
      final c = k as Node;
      for (final p in const ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end']) {
        final v = c[p];
        if (v != null &&
            v != 'auto' &&
            !(p == 'grid-column-start' && v == '1') &&
            !(p == 'grid-column-end' && v == '-1')) {
          return no('placed-on-lines');
        }
      }
      final js = c['justify-self'];
      final okJs =
          js == null ||
          js == 'auto' ||
          js == 'normal' ||
          js == 'stretch' ||
          (!options.referenceOnly && const {'start', 'flex-start', 'left', 'center', 'end', 'flex-end', 'right'}.contains(js));
      if (!okJs) return no('mixed-cross-alignment');
      if (c['z-index'] != null &&
          c['z-index'] != 'auto' &&
          (options.referenceOnly || (_absAt[c] ?? const []).isNotEmpty)) {
        return no('stacked-item');
      }
      for (final side in ['top', 'bottom']) {
        final m = parseLen(c['margin-$side']);
        if (m != null && (m.share != null || m.px < 0)) return no('percentage-or-negative-margin');
      }
      if (_plainBlockWhy(c, 0, 0) case final why?) return no(why);
      items.add(c);
    }
    if (items.isEmpty) return null;
    if (explicitColRows != null) {
      if (explicitColRows.length != items.length) return no('stated-row-tracks');
      if (hasExplicitFrRows && !explicitFixedH) return no('stated-row-tracks');
      final rowGapPx = parseLen(n['row-gap'])?.px ?? 0;
      double? colRoomH() {
        if (boxHCol == null) return null;
        double? tot;
        if (boxHCol.isPx) {
          tot = boxHCol.px;
        } else if (boxHCol.isFixed && boxHCol.viewport && boxHCol.vh > 0 && boxHCol.vw == 0) {
          tot = boxHCol.px + boxHCol.vh * 568.0;
        }
        if (tot == null) return null;
        final mh = _bb(n, 'max-height', horizontal: false);
        if (mh != null && mh.isPx) tot = math.min(tot, mh.px);
        return tot - (_padding(n) + _border(n)).v;
      }

      final roomH = colRoomH();
      final colAvailW = math.max(_leastWide, _gridMinAvailW(n));
      bool colTracksFit() {
        var fixedH = rowGapPx * (items.length - 1);
        var totalFr = 0.0;
        final itemEsts = <double>[];
        final itemAllPx = <bool>[];
        for (var i = 0; i < items.length; i++) {
          final c = items[i];
          final tr = explicitColRows[i];
          final mV = _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom');
          final ch = _bb(c, 'height', horizontal: false);
          double? hPx;
          var isPx = false;
          if (ch != null && ch.isPx) {
            hPx = ch.px;
            isPx = (ch.px - ch.px.roundToDouble()).abs() <= 1e-4;
          } else if (c.tag == 'svg') {
            hPx = _svgSize(c).$2 + (_padding(c) + _border(c)).v;
            isPx = true;
          } else if (_textHigh(c) case final th? when _unbreakable(c)) {
            hPx = th;
          } else {
            final cw = math.max(_leastWide, colAvailW - _pxOf(c, 'margin-left') - _pxOf(c, 'margin-right'));
            hPx = _estColumnItemHeight(c, availW: cw);
          }
          if (hPx == null) return false;
          final outer = hPx + mV;
          itemEsts.add(outer);
          itemAllPx.add(isPx);
          if (tr.kind == 'px') {
            if (outer > tr.val + (isPx ? 0.01 : -4.0)) return false;
            fixedH += tr.val;
          } else if (tr.kind == 'auto') {
            fixedH += outer;
          } else {
            totalFr += tr.val;
          }
        }
        if (hasExplicitFrRows) {
          if (roomH == null || totalFr <= 0) return false;
          final rem = roomH - fixedH;
          if (rem <= 0) return false;
          for (var i = 0; i < items.length; i++) {
            final tr = explicitColRows[i];
            if (tr.kind == 'fr') {
              final budget = rem * tr.val / totalFr;
              if (itemEsts[i] > budget + (itemAllPx[i] ? 0.01 : -4.0)) return false;
            }
          }
        } else if (roomH != null && !_contentTall(n, grid: true)) {
          if (fixedH > roomH + (itemAllPx.every((b) => b) ? 0.01 : -4.0)) return false;
        }
        return true;
      }

      if (!colTracksFit() || !_larger(colTracksFit)) return no('stated-row-tracks');
    }
    // CSS Grid §7.2.3 / §12.5: a single `1fr` or `auto` column (`minZero ==
    // false`) means `minmax(auto, 1fr)`, so the track expands past the grid's
    // width when an item's proven CSS min-content exceeds the container. Keep
    // `Tracks` only when `_leastWidth` proves the item's min-content exceeds
    // `_gridMinAvailW` (never speculatively on arbitrary subtrees whose Flutter
    // `minIntrinsicWidth` may over-report past CSS min-content).
    final singleMinZero = columns == 'minmax(0px, 1fr)' || columns == 'minmax(0, 1fr)' || columns == '100%';
    if (!options.referenceOnly && !singleMinZero) {
      final availW = _gridMinAvailW(n);
      for (final c in items) {
        if (_leastZero(c, row: true)) continue;
        final least = _leastWidth(c) ?? _minContentFloor(c);
        final marginH = _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
        if (least + marginH > availW - 2.0) {
          return no('min-word-floor');
        }
      }
    }
    // CSS Grid §11.8 / Box Alignment §5.2: honor `align-items` and item
    // `align-self` on a 1-column grid whose height may exceed its content.
    var effectiveMainAlign = mainAlign;
    final ai = n['align-items'];
    // An `auto` column that is not stretched is as wide as its widest item,
    // and the others with it.
    final centredColumn = j == 'center' && !fills.contains(columns) && !(columns == 'none' && fills.contains(implicit));
    // What a grid is deeper than its rows, the `auto` ones share (css-grid-1
    // 11.8) and a `1fr` one takes (11.7), where a `Column` leaves it under the
    // last. One row has it all, and an item stretched in it is as deep as the
    // grid: its only child.
    var fillsAlone = false;
    if (!hasExplicitFrRows && _deeperThanRows(n) && _rowsShare(n, explicitColRows)) {
      if (items.length > 1) return no('rows-share-the-height');
      final c = items.single;
      if (_stretchedInRow(c, n)) {
        if (_restsAt(c) case final rest?) {
          effectiveMainAlign = 'MainAxisAlignment.$rest';
        } else {
          final cw = _bb(c, 'width', horizontal: true);
          final js = c['justify-self'] ?? 'auto';
          fillsAlone =
              display == 'grid' &&
              cross == 'CrossAxisAlignment.stretch' &&
              !centredColumn &&
              const {'auto', 'normal', 'stretch'}.contains(js) &&
              (cw == null || cw.isAuto || _isFullWidthShare(c)) &&
              (c['max-width'] ?? 'none') == 'none' &&
              c['margin-left'] != 'auto' &&
              c['margin-right'] != 'auto' &&
              !_Flow._replacedTags.contains(c.tag);
          if (!fillsAlone) return no('stretched-in-free-height');
        }
      }
    }
    if (items.length == 1 && (ac == null || ac == 'normal' || ac == 'stretch')) {
      final cSelf = items.single['align-self'];
      final singleAi = (cSelf != null && cSelf != 'auto') ? cSelf : ai;
      if (singleAi == 'center') {
        effectiveMainAlign = 'MainAxisAlignment.center';
      } else if (singleAi == 'end' || singleAi == 'flex-end') {
        effectiveMainAlign = 'MainAxisAlignment.end';
      } else if (singleAi != null && !const {'normal', 'stretch', 'start', 'flex-start'}.contains(singleAi)) {
        return no('cross-alignment');
      }
    } else if (items.length > 1 &&
        (!_contentTall(n, grid: true) || (minH != null && !minH.isZero && !minH.isAuto) || rawRows == '1fr')) {
      final nonStartAi = ai != null && !const {'normal', 'stretch', 'start', 'flex-start'}.contains(ai);
      final nonStartSelf = items.any((c) {
        final cs = c['align-self'];
        return cs != null && !const {'auto', 'normal', 'stretch', 'start', 'flex-start'}.contains(cs);
      });
      if (nonStartAi || nonStartSelf) return no('cross-alignment-over-rows');
    }
    if (centredColumn && items.length > 1 && cross != 'CrossAxisAlignment.center' && _deeperThanRows(n)) {
      return no('column-not-stretched');
    }
    if (fixedBoxAlign && !_contentTall(n, grid: true) && !_stretchedFlow(n, grid: true) && !aligned) {
      if (items.length < 2) return no('held-height');
      final boxH = _bb(n, 'height', horizontal: false);
      if (boxH != null && boxH.isPx) {
        final roomH = boxH.px - (_padding(n) + _border(n)).v;
        final rowGapPx = parseLen(n['row-gap'])?.px ?? 0;
        var estH = rowGapPx * (items.length - 1);
        for (final c in items) {
          final ch = _bb(c, 'height', horizontal: false);
          final hPx = ch != null && ch.isPx ? ch.px : _textHigh(c);
          if (hPx == null) return no('held-height');
          estH += hPx + _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom');
        }
        if (estH > roomH + 0.01) return no('held-height');
      }
    }
    stats.plainFlows++;
    if (fillsAlone) {
      final c = items.single;
      return _plainChild(c, _pxOf(c, 'margin-top'), _pxOf(c, 'margin-bottom'));
    }
    final effectiveCross = centredColumn && items.length == 1 ? 'CrossAxisAlignment.center' : cross;
    final gridAl = switch (effectiveCross) {
      'CrossAxisAlignment.center' => 'Alignment.topCenter',
      'CrossAxisAlignment.end' => 'Alignment.topRight',
      _ => 'Alignment.topLeft',
    };
    final promoteGridStretch =
        !options.referenceOnly &&
        !(centredColumn && items.length == 1) &&
        effectiveCross != 'CrossAxisAlignment.stretch' &&
        items.any((c) => !_shrinksInArea(c));
    final colFrFlexes = explicitColRows == null
        ? const <int>[]
        : [
            for (final tr in explicitColRows)
              if (tr.kind == 'fr') (tr.val * 100).round(),
          ];
    final colFrGcd = colFrFlexes.isEmpty ? 1 : colFrFlexes.reduce(_gcd);
    final colWidget = Call(
      'Column',
      named: {
        'mainAxisSize': (!hasExplicitFrRows && (aligned || display == 'inline-grid')) ? const Lit('MainAxisSize.min') : null,
        'mainAxisAlignment': effectiveMainAlign == 'MainAxisAlignment.start' ||
                hasExplicitFrRows ||
                (aligned && mainAlign == effectiveMainAlign)
            ? null
            : Lit(effectiveMainAlign),
        'crossAxisAlignment': Lit(promoteGridStretch ? 'CrossAxisAlignment.stretch' : effectiveCross),
        'spacing': gap,
        'children': ListX([
          for (final (idx, c) in items.indexed) () {
            final js = c['justify-self'];
            final customJ = !options.referenceOnly &&
                js != null &&
                js != 'auto' &&
                js != 'normal' &&
                js != 'stretch';
            final mt = _pxOf(c, 'margin-top'), mb = _pxOf(c, 'margin-bottom');
            X built;
            if (customJ) {
              final al = switch (js) {
                'center' => 'Alignment.topCenter',
                'end' || 'flex-end' || 'right' => 'Alignment.topRight',
                _ => 'Alignment.topLeft',
              };
              if (!_shrinksInArea(c)) {
                built = _plainChild(c, mt, mb, defaultAlign: al);
              } else {
                built = Call('Align', named: {'alignment': Lit(al), 'child': _fitChild(c)});
              }
            } else if (effectiveCross == 'CrossAxisAlignment.stretch') {
              built = _plainChild(c, mt, mb);
            } else if (promoteGridStretch) {
              built = _shrinksInArea(c)
                  ? Call('Align', named: {'alignment': Lit(gridAl), 'child': _fitChild(c)})
                  : _plainChild(c, mt, mb, defaultAlign: gridAl);
            } else {
              built = _fitChild(c);
            }
            if (explicitColRows != null) {
              final tr = explicitColRows[idx];
              if (tr.kind == 'px') {
                return Call('SizedBox', named: {'height': nx(tr.val), 'child': built});
              }
              if (tr.kind == 'fr') {
                final f = (tr.val * 100).round() ~/ colFrGcd;
                return Call('Expanded', named: {'flex': f == 1 ? null : Lit('$f'), 'child': built});
              }
            }
            return built;
          }(),
        ]),
      },
    );
    if (centredColumn && items.length > 1 && cross != 'CrossAxisAlignment.center') {
      if (_Sizing._hasLayoutBuilderForIntrinsic(colWidget)) {
        stats.plainFlows--;
        return no('built-by-constraints');
      }
      return Call(
        'Align',
        named: {
          'alignment': const Lit('Alignment.topCenter'),
          'heightFactor': const Lit('1'),
          'child': Call('IntrinsicWidth', named: {'child': colWidget}),
        },
      );
    }
    return display == 'inline-grid' && (_bb(n, 'width', horizontal: true)?.isAuto ?? true)
        ? Call('IntrinsicWidth', named: {'child': colWidget})
        : colWidget;
  }

  /// Whether [x] is as deep as it may be: a `Column`, or a box round one.
  static bool _takesDepth(X x) {
    for (X? c = x; c != null;) {
      c = _Flex._drawn(c);
      if (c is! Call) return false;
      if (c.name == 'Column') return c.named['mainAxisSize'] == null;
      if (const {'SizedBox', 'Container'}.contains(c.name) && c.named['height'] != null) {
        return c.named['height']!.render(true) == 'double.infinity';
      }
      if (!const {
        'Container', 'ColoredBox', 'DecoratedBox', 'Padding', 'ClipRRect', 'ClipRect', 'IntrinsicWidth', 'DefaultTextStyle', //
        'Semantics', 'GestureDetector', 'InkWell', 'MouseRegion', 'SizedBox', 'ConstrainedBox', 'DefaultTextStyle.merge',
      }.contains(c.name)) {
        return false;
      }
      if (c.named['alignment'] != null) return true;
      c = c.named['child'];
    }
    return false;
  }

  /// Whether the grid [n] may be deeper than its rows are with what is in
  /// them: it is held to a height or to a least one, or stretched to the depth
  /// of a row or a line it is in itself.
  bool _deeperThanRows(Node n) {
    if (options.referenceOnly) return false;
    final least = parseLen(_laid(n, 'min-height'));
    if (least != null && !least.isAuto && !least.isZero) return true;
    if (_contentTall(n, grid: true) || _alignedItem(n)) return false;
    if (_display(n) != 'inline-grid') return true;
    final high = _bb(n, 'height', horizontal: false);
    final up = n.parent;
    return (high != null && !high.isAuto) || (up != null && const {'flex', 'inline-flex', 'grid', 'inline-grid'}.contains(_display(up)));
  }

  /// Whether the rows of the grid [n], [rows] where it states tracks no plain
  /// template has, take what it is deeper than them: an `fr` one (css-grid-1
  /// 11.7), or the `auto` ones where `align-content` lets them stretch (11.8).
  static bool _rowsShare(Node n, List<({String kind, double val, bool minZero})>? rows) {
    if (rows == null ? (n['grid-template-rows'] ?? 'none').contains('fr') : rows.any((t) => t.kind == 'fr')) return true;
    return const {'normal', 'stretch'}.contains(n['align-content'] ?? 'normal') &&
        (rows == null || rows.any((t) => t.kind == 'auto'));
  }

  /// A grid of one area that holds one item, as an `Align`: where the grid
  /// is of a stated height its one `auto` row is stretched to it, as its one
  /// column is to its width (css-grid-1 11.8, `align-content` and
  /// `justify-content: normal`), and the item, of a stated size or a run of
  /// text, is placed in that area by its own alignment or the grid's
  /// (css-align-3 6.1), or by its `auto` margins (8.2). An icon button's
  /// `place-items: center`. Why such a grid stays Tracks is kept for the emit
  /// stats.
  X? _gridCell(Node n) {
    X? no(String why) {
      _gridWhy[n] = 'one-cell: $why';
      return null;
    }

    final display = _display(n);
    if (display != 'grid' && display != 'inline-grid') return null;
    const fills = {'none', 'auto', '1fr', 'minmax(0px, 1fr)', 'minmax(0, 1fr)', '100%'};
    for (final p in const ['grid-template-columns', 'grid-template-rows']) {
      if (!fills.contains((n[p] ?? 'none').trim())) return null;
    }
    for (final p in const ['grid-auto-columns', 'grid-auto-rows']) {
      if (!fills.contains((n[p] ?? 'auto').trim())) return null;
    }
    if ((n['grid-template-areas'] ?? 'none') != 'none') return null;
    final kids = [
      for (final k in _inFlow(n))
        if (k is Node || (k as Run).text.trim().isNotEmpty) k,
    ];
    if (kids.length != 1) return null;
    // A share of a container of a stated size is a size too.
    Len? given(String axis) {
      final own = _bb(n, axis, horizontal: axis == 'width');
      final share = own?.share;
      if (options.referenceOnly || own == null || own.isPx || share == null || own.viewport || own.px != 0) return own;
      final room = axis == 'width' ? _definiteContentWidth(n.parent) : _definiteContentHeight(n.parent);
      return room == null ? own : Len(room * share);
    }

    final h = given('height');
    if (options.referenceOnly && (h == null || !h.isPx)) return null;
    if (h != null && !h.isAuto && !h.isPx) return null;
    for (final p in const ['min-height', 'max-height']) {
      final l = parseLen(_laid(n, p));
      // As tall as its item, an `Align` stands in a box held to a least height
      // with the item placed in all of it.
      if (!options.referenceOnly && p == 'min-height' && l != null && l.isPx && (h == null || h.isAuto)) continue;
      if (l != null && l.keyword == null && !l.isZero) return no('bounded-height');
    }
    final w = given('width');
    final p = n.parent;
    final blockWide =
        display == 'grid' &&
        p != null &&
        const {'block', 'flow-root', 'list-item'}.contains(_display(p)) &&
        !_isAbs(n) &&
        (n['float'] ?? 'none') == 'none' &&
        (w == null || w.isAuto);
    if (options.referenceOnly && !(w != null && w.isPx) && !blockWide) return no('content-width');
    if (w != null && !w.isAuto && !w.isPx) return no('content-width');
    for (final c in const ['align-content', 'justify-content']) {
      final v = n[c];
      if (v != null && v != 'normal' && v != 'stretch' && (options.referenceOnly || v != 'center')) {
        return no('aligned-track');
      }
    }
    if (options.referenceOnly && n.ranges.any((r) => r.style.keys.any(_gridShapeKeys.contains))) {
      return no('shape-changes-with-width');
    }
    for (final a in _absAt[n] ?? const <Node>[]) {
      for (final q in const ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end']) {
        if (a[q] != null && a[q] != 'auto') return no('positioned-in-area');
      }
    }
    if (_baselineAsked(n)) return no('baseline-asked');
    if (_rtl(n)) return no('right-to-left');
    final frame = _padding(n) + _border(n);
    final roomW = w != null && w.isPx ? w.px - frame.h : null;
    final roomH = h != null && h.isPx ? h.px - frame.v : null;

    // -1, 0 or 1 along an axis: start, center or end; null where it is no
    // one of those.
    double? along(String? v, {required bool sized}) => switch (v ?? 'normal') {
      'center' => 0.0,
      'start' || 'flex-start' || 'self-start' || 'left' || 'top' => -1.0,
      'end' || 'flex-end' || 'self-end' || 'right' || 'bottom' => 1.0,
      'normal' || 'stretch' when sized => -1.0,
      _ => null,
    };
    String? own(Node? c, String axis) {
      final s = c?['$axis-self'];
      return s == null || s == 'auto' ? n['$axis-items'] : s;
    }

    final k = kids.single;
    X child;
    double? x, y;
    if (k is Run) {
      // An anonymous item: stretched, its text sits at its start.
      final ta = n['text-align'] ?? 'start';
      final stretchedX = along(own(null, 'justify'), sized: false) == null;
      if (stretchedX && !const {'start', 'left', 'justify', '-webkit-left'}.contains(ta)) {
        return no('text-in-stretched-item');
      }
      x = along(own(null, 'justify'), sized: true);
      y = along(own(null, 'align'), sized: true);
      child = _text(n, [k]);
      // Not stretched, the item is as wide as its text (css-grid-1 6.1).
      if ((x != -1 || !stretchedX) && (options.referenceOnly || !_contentWide(child))) {
        child = Call('IntrinsicWidth', named: {'child': child});
      }
    } else {
      final c = k as Node;
      if (c['position'] == 'sticky' || (c['z-index'] ?? 'auto') != 'auto') return no('stacked-item');
      if (_inClosedDetails(c)) return no('closed-details');
      var cw = _bb(c, 'width', horizontal: true), ch = _bb(c, 'height', horizontal: false);
      if (c.tag == 'svg') {
        final (aw, ah) = _svgAttrSize(c, attrsOnly: true);
        if (c['width'] == null && aw != null) cw = Len(aw);
        if (c['height'] == null && ah != null) ch = Len(ah);
      }
      // Of the whole size of an area of a stated one, it is that size.
      bool fills(Len? l) => l != null && l.keyword == null && !l.viewport && l.share == 1 && l.px == 0;
      if (!options.referenceOnly &&
          roomW != null &&
          roomH != null &&
          roomW > 0 &&
          roomH > 0 &&
          fills(cw) &&
          fills(ch) &&
          _marginEdges(c).isZero &&
          (_absAt[n] ?? const []).isEmpty) {
        stats.plainFlows++;
        return _box(c, const Ctx(Parent.stack, tightW: true, tightH: true));
      }
      if (cw == null || !cw.isPx || ch == null || !ch.isPx) {
        if (options.referenceOnly) return no('unsized-item');
        if ((cw != null && cw.share != null) || (ch != null && ch.share != null)) {
          return no('percentage-size');
        }
      }
      Len? m(String s) => parseLen(c['margin-$s']);
      final ml = m('left'), mr = m('right'), mt = m('top'), mb = m('bottom');
      double px(Len? l) => l == null || l.keyword != null ? 0 : l.px;
      for (final l in [ml, mr, mt, mb]) {
        if (l != null && l.keyword == null && (l.share != null || l.px < 0)) {
          return no('percentage-or-negative-margin');
        }
      }
      bool auto(Len? l) => l?.isAuto ?? false;
      final sizedW = cw != null && cw.isPx;
      final sizedH = ch != null && ch.isPx;
      x = auto(ml) && auto(mr)
          ? 0
          : auto(ml)
          ? 1
          : auto(mr)
          ? -1
          : along(own(c, 'justify'), sized: sizedW);
      y = auto(mt) && auto(mb)
          ? 0
          : auto(mt)
          ? 1
          : auto(mb)
          ? -1
          : along(own(c, 'align'), sized: sizedH);
      final outerW = sizedW ? cw.px + px(ml) + px(mr) : null;
      final outerH = sizedH ? ch.px + px(mt) + px(mb) : null;
      // Align holds its child inside; CSS lets a larger one hang out of the area.
      if ((roomW != null && outerW != null && outerW > roomW + 0.01) ||
          (roomH != null && outerH != null && outerH > roomH + 0.01)) {
        return no('item-past-area');
      }
      child = _box(c, const Ctx(Parent.stack));
      if (!sizedW && !_contentWide(child)) child = Call('IntrinsicWidth', named: {'child': child});
      final margin = _marginEdges(c, skipHorizontal: auto(ml) || auto(mr));
      if (!margin.isZero) {
        child = Call(
          'Padding',
          named: {
            'padding': _insets(margin, prop: 'margin', of: c),
            'child': child,
          },
        );
      }
    }
    if (x == null || y == null) return no('unsupported-alignment');
    const names = {
      (-1, -1): 'topLeft', (0, -1): 'topCenter', (1, -1): 'topRight', //
      (-1, 0): 'centerLeft', (0, 0): 'center', (1, 0): 'centerRight',
      (-1, 1): 'bottomLeft', (0, 1): 'bottomCenter', (1, 1): 'bottomRight',
    };
    stats.plainFlows++;
    return Call(
      'Align',
      named: {
        'alignment': Lit('Alignment.${names[(x.round(), y.round())]}'),
        'widthFactor': roomW == null && !blockWide ? const Lit('1') : null,
        'heightFactor': roomH == null ? const Lit('1') : null,
        'child': child,
      },
    );
  }

  static final _repeatOnce = RegExp(r'^repeat\(\s*1\s*,\s*(.+)\)$');

  /// Whether a state (a hover, an open panel) shows or hides a child of [n] at
  /// this width, so that its items are not the same ones in every state.
  bool _hasStateToggledChildren(Node n) {
    for (final k in n.elementKids) {
      if (_isAbs(k) || _isSrHiddenInput(k)) continue;
      final shown = _display(k) != 'none';
      for (final state in k.states.values) {
        final d = state.style['display'];
        if (d != null && (d != 'none') != shown) return true;
      }
    }
    return false;
  }

  /// The columns of a grid whose tracks and gaps are all shares of its width,
  /// as the weights of a `Row`: `20% 10% 1fr` with a gap of 5% is 20, 10 and
  /// the 60 left, with 5 between them. Null where a length in px is among them
  /// or the shares are not the whole width.
  ({List<({String kind, double val, bool minZero})> tracks, double gap})? _weightedTracks(Node n) {
    final raw = (n['grid-template-columns'] ?? 'none').trim();
    if (!raw.contains('%') || raw.contains('(') || !_widthFromAbove(n, forLayout: true)) return null;
    final gapLen = parseLen(n['column-gap']);
    if (gapLen != null && gapLen.keyword == null && (gapLen.px != 0 || gapLen.viewport)) return null;
    final gap = (gapLen?.share ?? 0) * 100;
    final parts = <({bool share, double val})>[];
    for (final t in raw.split(RegExp(r'\s+'))) {
      final m = RegExp(r'^(\d+(?:\.\d+)?)(%|fr)$').firstMatch(t);
      final v = m == null ? 0.0 : double.parse(m[1]!);
      if (m == null || v <= 0) return null;
      parts.add((share: m[2] == '%', val: v));
    }
    if (parts.length < 2) return null;
    final fr = parts.where((p) => !p.share).fold(0.0, (sum, p) => sum + p.val);
    final left = 100 - gap * (parts.length - 1) - parts.where((p) => p.share).fold(0.0, (sum, p) => sum + p.val);
    if (fr > 0 ? left <= 0 || fr < 1 : left.abs() > 0.01) return null;
    return (
      tracks: [for (final p in parts) (kind: 'fr', val: p.share ? p.val : left * p.val / fr, minZero: p.share)],
      gap: gap,
    );
  }

  /// Where [k], a grid item that draws nothing, keeps its content when its
  /// area is deeper than it: at the `start`, `center` or `end`, as an item not
  /// stretched would stand. Null where its depth shows, or something in it is
  /// sized or placed by that depth.
  String? _restsAt(Node k) {
    final high = _bb(k, 'height', horizontal: false);
    if ((high != null && !high.isAuto) || _statedRatio(k) != null || _clips(k) || _holdsSticky(k)) return null;
    if (const {'a', 'button', 'summary'}.contains(k.tag) || !_unseenBox(k, recolored: true)) return null;
    for (final a in _absAt[k] ?? const <Node>[]) {
      if ((a['bottom'] ?? 'auto') != 'auto' || (a['top'] ?? 'auto') == 'auto') return null;
      if ((parseLen(a['top'])?.share ?? 0) != 0 || (parseLen(a['height'])?.share ?? 0) != 0) return null;
    }
    final kids = _inFlow(k);
    final items = kids.whereType<Node>();
    if (items.any((c) => (parseLen(c['height'])?.share ?? 0) != 0)) return null;
    String? side(String? v) => switch (v ?? 'normal') {
      'normal' || 'start' || 'flex-start' => 'start',
      'center' => 'center',
      'end' || 'flex-end' => 'end',
      _ => null,
    };
    final d = _display(k);
    if (const {'block', 'flow-root', 'list-item', 'inline', 'inline-block'}.contains(d)) return 'start';
    if (d != 'flex' || (k['flex-wrap'] ?? 'nowrap') != 'nowrap') return null;
    if (_columnFlex(k)) {
      final parts = items.any(
        (c) => (_num(c['flex-grow']) ?? 0) > 0 || c['margin-top'] == 'auto' || c['margin-bottom'] == 'auto',
      );
      return parts || (k['flex-direction'] ?? '').endsWith('reverse') ? null : side(k['justify-content']);
    }
    final across = k['align-items'];
    if (across == null || across == 'normal' || across == 'stretch') return null;
    if (items.any((c) => (c['align-self'] ?? 'auto') != 'auto' || c['margin-top'] == 'auto' || c['margin-bottom'] == 'auto')) {
      return null;
    }
    return side(across);
  }

  /// Parses an explicit `grid-template-columns` list into native track specs
  /// (`fr`, `px`, or `auto`), expanding fixed `repeat(N, ...)` counts. Returns
  /// null if the template uses `auto-fit`/`auto-fill`, percentages, or non-zero
  /// `minmax(min, max)` bounds.
  static List<({String kind, double val, bool minZero})>? _plainGridTracks(String? raw, {bool allowSingle = false}) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.isEmpty || s == 'none') return null;
    final tokens = <String>[];
    var depth = 0, start = 0;
    for (var i = 0; i <= s.length; i++) {
      final ch = i < s.length ? s[i] : ' ';
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch == ' ' && depth == 0) {
        if (i > start) tokens.add(s.substring(start, i));
        start = i + 1;
      }
    }
    if (tokens.isEmpty) return null;
    final out = <({String kind, double val, bool minZero})>[];
    final pxRe = RegExp(r'^(\d+(?:\.\d+)?)px$');
    final frRe = RegExp(r'^(\d+(?:\.\d+)?)fr$');
    final mmFrRe = RegExp(r'^minmax\(\s*0(?:px)?\s*,\s*(\d+(?:\.\d+)?)fr\s*\)$');
    final repRe = RegExp(r'^repeat\(\s*(\d+)\s*,\s*(.+)\)$');
    for (final t in tokens) {
      if (t.startsWith('[')) continue; // named grid lines
      if (repRe.firstMatch(t) case final m?) {
        final count = int.tryParse(m[1]!);
        if (count == null || count < 1 || count > 24) return null;
        final inner = _plainGridTracks(m[2], allowSingle: true);
        if (inner == null) return null;
        for (var i = 0; i < count; i++) {
          out.addAll(inner);
        }
      } else if (pxRe.firstMatch(t) case final m?) {
        out.add((kind: 'px', val: double.parse(m[1]!), minZero: false));
      } else if (frRe.firstMatch(t) case final m?) {
        final v = double.parse(m[1]!);
        if (v < 0.005) return null; // No whole part of a hundredth.
        out.add((kind: 'fr', val: v, minZero: false));
      } else if (mmFrRe.firstMatch(t) case final m?) {
        final v = double.parse(m[1]!);
        if (v < 0.005) return null;
        out.add((kind: 'fr', val: v, minZero: true));
      } else if (t == 'auto' || t == 'min-content' || t == 'max-content') {
        out.add((kind: 'auto', val: 0, minZero: false));
      } else {
        return null;
      }
    }
    return (allowSingle ? out.isNotEmpty : out.length >= 2) ? out : null;
  }

  /// The columns of [n] where some are `minmax(Npx, Mfr)` and the narrowest
  /// [n] is leaves each of those its share of N or more, so that no column's
  /// floor is ever what it is as wide as (css-grid-1 11.7).
  List<({String kind, double val, bool minZero})>? _flooredTracks(Node n) {
    final raw = n['grid-template-columns'];
    if (options.referenceOnly || raw == null || !raw.contains('minmax(')) return null;
    final floored = RegExp(r'minmax\(\s*(\d+(?:\.\d+)?)px\s*,\s*(\d+(?:\.\d+)?)fr\s*\)');
    final least = [for (final m in floored.allMatches(raw)) double.parse(m[1]!) / double.parse(m[2]!)];
    if (least.isEmpty || least.any((l) => !l.isFinite)) return null;
    final tracks = _plainGridTracks(raw.replaceAllMapped(floored, (m) => 'minmax(0px, ${m[2]}fr)'));
    if (tracks == null || tracks.any((t) => t.kind == 'auto' || (t.kind == 'fr' && !t.minZero))) return null;
    if (!(parseLen(n['column-gap'])?.isPx ?? true)) return null;
    final perFr = _leastShares(n, tracks);
    return least.every((l) => l <= perFr) ? tracks : null;
  }

  /// What one `fr` of [tracks] comes to at the narrowest [n] is.
  double _leastShares(Node n, List<({String kind, double val, bool minZero})> tracks) {
    var fixed = _gap(n['column-gap']) * (tracks.length - 1), all = 0.0;
    for (final t in tracks) {
      if (t.kind == 'px') fixed += t.val;
      if (t.kind == 'fr') all += t.val;
    }
    return all == 0 ? 0 : math.max(0, _gridMinAvailW(n) - fixed) / all;
  }

  static bool _hasStickyOrScroll(Node n) {
    if (n['position'] == 'sticky') return true;
    for (final s in const ['overflow', 'overflow-x', 'overflow-y']) {
      if (n[s] == 'auto' || n[s] == 'scroll') return true;
    }
    for (final k in n.elementKids) {
      if (_hasStickyOrScroll(k)) return true;
    }
    return false;
  }

  /// Conservative lower bound on [n]'s available content width across the
  /// viewport widths covered by the active media band.
  double _gridMinAvailW(Node n) {
    final selfW = _bb(n, 'width', horizontal: true);
    if (selfW != null && selfW.isPx) {
      return math.max(0.0, selfW.px - (_padding(n) + _border(n)).h);
    }
    var bandFloor = 0;
    final pwInt = page.width.round();
    for (final b in page.bands) {
      if (b <= pwInt && b > bandFloor) bandFloor = b;
    }
    // The narrowest phone still in use, where a column is closest to its words.
    final baseFloor = page.width > 0 ? math.min(page.width, 320.0) : 320.0;
    if (bandFloor > 0 && bandFloor.toDouble() != baseFloor && _recordBoxes != null) {
      _BoxCache._ancestors(n, _recordBoxes!.bandSensitive);
    }
    var avail = bandFloor > 0 ? bandFloor.toDouble() : baseFloor;
    final selfChrome = (_padding(n) + _border(n)).h + _pxOf(n, 'margin-left') + _pxOf(n, 'margin-right');
    var innerChrome = 0.0;
    var divisor = 1.0;
    for (var cur = n, p = n.parent; p != null; cur = p, p = p.parent) {
      final pw = identical(p, page.root) ? null : _bb(p, 'width', horizontal: true);
      final pFrame = (_padding(p) + _border(p)).h;
      if (pw != null && pw.isPx) {
        avail = math.min(avail, pw.px - pFrame - innerChrome);
        if ((p['max-width'] ?? 'none') == 'none') break;
        innerChrome += pFrame;
      } else {
        avail -= pFrame;
        innerChrome += pFrame;
      }
      final pd = _display(p);
      if (pd == 'grid' || pd == 'inline-grid') {
        final pTracks = _plainGridTracks(p['grid-template-columns']);
        if (pTracks != null && pTracks.length > 1) {
          avail -= _gap(p['column-gap']) * (pTracks.length - 1);
          var fixedPx = 0.0;
          var frCount = 0;
          for (final tr in pTracks) {
            if (tr.kind == 'px') {
              fixedPx += tr.val;
            } else if (tr.kind == 'fr') {
              frCount++;
            }
          }
          avail -= fixedPx;
          if (frCount > 1) divisor *= frCount / (options.referenceOnly ? 1 : _spanOf(cur, pTracks.length));
        }
      } else if ((pd == 'flex' || pd == 'inline-flex') && !(p['flex-direction'] ?? 'row').startsWith('column')) {
        for (final s in _inFlow(p)) {
          if (s is Node && !identical(s, cur)) {
            final sw = _bb(s, 'width', horizontal: true);
            if (sw != null && sw.isPx) {
              avail -= sw.px + _pxOf(s, 'margin-left') + _pxOf(s, 'margin-right') + _gap(p['column-gap']);
            }
          }
        }
      }
      final pmH = _pxOf(p, 'margin-left') + _pxOf(p, 'margin-right');
      avail -= pmH;
      innerChrome += pmH;
    }
    return math.max(0.0, avail / divisor - selfChrome);
  }

  /// The columns [c], an item of the grid [p] placed by the name of an area, is
  /// over, from the first to before the second. Null where no area places it.
  (int, int)? _areaColumns(Kid c, Node p) {
    final name = c is Node ? c['grid-column-start']?.trim() : null;
    if (name == null || (c as Node)['grid-column-end']?.trim() != name) return null;
    final area = _areas(p['grid-template-areas'])[name];
    return area == null ? null : (area.$2, area.$4);
  }

  /// How many of the [cols] columns of its grid [k] spans, by its lines.
  static int _spanOf(Node k, int cols) {
    final from = (k['grid-column-start'] ?? 'auto').trim(), to = (k['grid-column-end'] ?? 'auto').trim();
    if (from == '1' && to == '-1') return cols;
    int? spans(String v) => v.startsWith('span ') ? int.tryParse(v.substring(5).trim()) : null;
    final a = int.tryParse(from), b = int.tryParse(to);
    final span = spans(from) ?? spans(to) ?? (a != null && b != null && b > a ? b - a : 1);
    return span.clamp(1, cols);
  }

  /// The height of the row [c], an item of the grid [p], is stretched to where
  /// what is in it makes that row no deeper (css-grid-1 11.4): a stated one, or
  /// a share of the grid's height that may be less than its content. Null where
  /// the row is as deep as what is in it.
  double? _heldRow(Node c, Node p) => _stretchedInRow(c, p) && !_rowsMayGrow(p) ? _rowRoom(c, p) : null;

  /// The height of the row of [c], an item of the grid [p], where what is in it
  /// makes it no deeper; the least of them where it is not known which row.
  double? _rowRoom(Node c, Node p) {
    final raw = (p['grid-template-rows'] ?? 'none').trim();
    final rows = const {'none', 'auto'}.contains(raw) ? const [] : _plainGridTracks(raw, allowSingle: true);
    // Rows not read may each be shorter than what is in them.
    if (rows == null) return raw.contains('px') || raw.contains('minmax(0') ? 0 : null;
    final gap = _gap(p['row-gap']);
    double? high(int row) {
      if (row >= rows.length) {
        final auto = parseLen(p['grid-auto-rows']);
        return auto != null && auto.isPx ? auto.px : null;
      }
      final (:kind, :val, :minZero) = rows[row];
      if (kind == 'px') return val;
      if (kind != 'fr' || !minZero) return null;
      final all = _heldInside(p);
      if (all == null || rows.any((t) => t.kind == 'auto')) return all == null ? null : 0;
      final stated = rows.fold(gap * (rows.length - 1), (a, t) => a + (t.kind == 'px' ? t.val : 0.0));
      return math.max(0, all - stated) * val / rows.fold(0.0, (a, t) => a + (t.kind == 'fr' ? t.val : 0.0));
    }

    final start = (c['grid-row-start'] ?? 'auto').trim(), end = (c['grid-row-end'] ?? 'auto').trim();
    final columns = _plainGridTracks(p['grid-template-columns'], allowSingle: true)?.length;
    final items = _inFlow(p).whereType<Node>().toList();
    const placed = ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end'];
    final simple = columns != null && items.every((k) => placed.every((s) => (k[s] ?? 'auto') == 'auto'));
    final at = simple && !(p['grid-auto-flow'] ?? 'row').startsWith('column')
        ? items.indexOf(c) ~/ columns
        : int.tryParse(start) != null && (end == 'auto' || int.tryParse(end) == int.parse(start) + 1)
        ? int.parse(start) - 1
        : null;
    if (at != null && at >= 0) return high(at);
    // In which of them is not known: the least it may be held to.
    double? least;
    for (var i = 0; i <= rows.length; i++) {
      if (high(i) case final h?) least = least == null ? h : math.min(least, h);
    }
    return least;
  }

  /// Whether the rows of a stated height of the grid [n] may be deeper where
  /// what is in them is, as the policy lets a box grow round its text
  /// ([FixedHeightRule.grows]): nothing holds [n] itself to a height, and
  /// nothing but text would make a row deeper than it was read.
  bool _rowsMayGrow(Node n) {
    if (_policy.fixedHeight != FixedHeightRule.grows) return false;
    final known = _growingRows[this] ??= Map.identity();
    if (known[n] case final may?) return may;
    known[n] = false;
    final raw = (n['grid-template-rows'] ?? 'none').trim();
    final rows = const {'none', 'auto'}.contains(raw) ? const [] : _plainGridTracks(raw, allowSingle: true);
    final more = parseLen(n['grid-auto-rows'])?.isPx ?? false;
    if (rows == null || !(more || rows.any((t) => t.kind == 'px'))) return false;
    if (_statedHigh(n) != null || (n['max-height'] ?? 'none') != 'none') return false;
    if (_statedRatio(n) != null || _heldAbove(n) != null) return false;
    // An `auto` row alone takes what a taller grid has over.
    if (!_asTallAsRows(n) && !rows.any((t) => t.kind == 'fr') && !(more && rows.every((t) => t.kind == 'px'))) {
      return false;
    }
    bool share(Node k, String p) => (parseLen(k[p])?.share ?? 0) != 0;
    // A picture is as tall as its width makes it.
    bool pictured(Node k) => _Flow._replacedTags.contains(k.tag)
        ? !(parseLen(k['height'])?.isPx ?? false)
        : !(parseLen(k['width'])?.isPx ?? false) && _inFlow(k).whereType<Node>().any(pictured);
    for (final c in _inFlow(n).whereType<Node>()) {
      if (_scrolls(c) || share(c, 'height') || share(c, 'min-height') || share(c, 'max-height')) return false;
      if (_sharesHeight(c) || pictured(c)) return false;
      // What a cell cuts off is not to show.
      if (_clips(c)) {
        final room = _rowRoom(c, n), high = _estColumnItemHeight(c, availW: _wrapRoom(c));
        if (room != null && (high == null || high > room)) return false;
      }
    }
    return known[n] = true;
  }

  static final _growingRows = Expando<Map<Node, bool>>('grids whose rows grow');

  /// Whether the grid [n] is as tall as its rows, with nothing over.
  bool _asTallAsRows(Node n) {
    final least = parseLen(n['min-height']);
    return _contentTall(n, grid: true) && (least == null || least.isAuto || least.isZero);
  }

  /// Whether a row of the grid [n] is to grow ([_rowsMayGrow]): what is in one
  /// of its cells is not known to fit with the text set larger.
  bool _rowsGrow(Node n) =>
      _rowsMayGrow(n) &&
      _larger(
        () => _inFlow(n).any((c) {
          if (c is! Node) return (c as Run).text.trim().isNotEmpty;
          final room = Emitter._textOf(c).trim().isEmpty ? null : _rowRoom(c, n);
          if (room == null) return false;
          final high = _estColumnItemHeight(c, availW: 0);
          return high == null || high + _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom') > room - 4;
        }),
      );

  /// The track list [rows] with each of its heights the least of a row.
  static String? _leastRows(String? rows) {
    if (rows == null) return null;
    String least(String t) {
      if (RegExp(r'^\d*\.?\d+px$').hasMatch(t)) return 'minmax($t, auto)';
      if (!t.startsWith('repeat(') || !t.endsWith(')')) return t;
      final args = splitCommas(t.substring(7, t.length - 1));
      return args.length != 2 ? t : 'repeat(${args[0].trim()}, ${_topLevel(args[1].trim()).map(least).join(' ')})';
    }

    return _topLevel(rows).map(least).join(' ');
  }

  /// Whether [c], an item of the grid [p], is as deep as its row.
  bool _stretchedInRow(Node c, Node p) {
    if (_standsAtOwnDepth(c)) return false;
    final high = _bb(c, 'height', horizontal: false);
    if (high != null && !high.isAuto) return high.share == 1 && high.px == 0;
    if (c['margin-top'] == 'auto' || c['margin-bottom'] == 'auto') return false;
    final own = _Flex._bare(c['align-self']);
    final aligned = own == null || own == 'auto' ? _Flex._bare(p['align-items']) : own;
    return const {null, 'normal', 'stretch'}.contains(aligned);
  }

  /// Whether [c], an item the grid [p] would stretch to its row, stands at its
  /// own depth at the start of it ([_standsAtOwnDepth]).
  bool _keepsDepthIn(Node c, Node p) {
    final own = _Flex._bare(c['align-self']);
    final aligned = own == null || own == 'auto' ? _Flex._bare(p['align-items']) : own;
    return const {null, 'normal', 'stretch'}.contains(aligned) && _standsAtOwnDepth(c);
  }

  /// Where the cells of a row all rest ([_restsAt]) where it is deeper than
  /// they are, as the `CrossAxisAlignment` that keeps them there.
  String? _rowRestsAt(List<(Node?, String)> cells) {
    String? all;
    for (final (k, cross) in cells) {
      if (k == null) continue;
      final own = cross != 'CrossAxisAlignment.stretch'
          ? cross
          : (_bb(k, 'height', horizontal: false)?.isFixed ?? false)
          ? 'CrossAxisAlignment.start'
          : _restsAt(k) == null
          ? null
          : 'CrossAxisAlignment.${_restsAt(k)}';
      if (own == null || (all != null && own != all)) return null;
      all = own;
    }
    return all;
  }

  /// Whether the positioned boxes of [k] stay between its sides where it is
  /// [wide] or wider.
  bool _heldBetweenSides(Node k, double wide) {
    bool cuts(String side) => (k['overflow-$side'] ?? k['overflow'] ?? 'visible') != 'visible';
    if (cuts('x') && cuts('y')) return true;
    for (final a in _absAt[k] ?? const <Node>[]) {
      final ends = [parseLen(a['left']), parseLen(a['right'])].where((l) => l != null && l.keyword == null);
      final width = parseLen(a['width']);
      final both = ends.length == 2 && (width == null || width.isAuto);
      if (ends.isEmpty || (!both && (width == null || width.keyword != null))) return false;
      if (ends.any((l) => l!.viewport || l.px < 0 || (l.share ?? 0) < 0)) return false;
      if (both) {
        if (_drawsShadow(a['box-shadow'], inset: false) || (a['transform'] ?? 'none') != 'none') return false;
        continue;
      }
      final left = ends.first!;
      if (width!.viewport) return false;
      if (_drawsShadow(a['box-shadow'], inset: false) || (a['transform'] ?? 'none') != 'none') return false;
      final share = (left.share ?? 0) + (width.share ?? 0);
      if (share > 1 || left.px + width.px > (1 - share) * wide) return false;
    }
    return true;
  }

  static int _gcd(int a, int b) => b == 0 ? a : _gcd(b, a % b);

  /// Multi-column explicit CSS Grids lowered to native Flutter [Row] (for
  /// single-row grids like `248px 1fr` or `44px 1fr auto` or `repeat(3, 1fr)`)
  /// or [Column] of [Row]s (for uniform multi-row card grids and bento grids
  /// with `grid-column: span K` / `1 / -1`).
  X? _gridRows(Node n) {
    // What a grid of one column, or of one cell, said of itself is nearer.
    X? no(String why) {
      _gridWhy[n] ??= why;
      return null;
    }

    final display = _display(n);
    if (display != 'grid' && (options.referenceOnly || display != 'inline-grid')) return no('inline-grid');
    if ((n['grid-template-areas'] ?? 'none') != 'none') return no('named-areas');
    const singleRowTemplates = {'none', 'auto', '1fr', 'minmax(0px, 1fr)', 'minmax(0, 1fr)'};
    final rawRows = (n['grid-template-rows'] ?? 'none').trim();
    final explicitRowTracks = !options.referenceOnly && !singleRowTemplates.contains(rawRows)
        ? _plainGridTracks(rawRows, allowSingle: true)
        : null;
    if ((!singleRowTemplates.contains(rawRows) && explicitRowTracks == null) ||
        (explicitRowTracks != null && (n['grid-auto-columns'] ?? 'auto').trim() != 'auto') ||
        (n['grid-auto-rows'] ?? 'auto') != 'auto') {
      return no('stated-row-tracks');
    }
    final flow = (n['grid-auto-flow'] ?? 'row').trim();
    final isColFlow = flow == 'column' && (n['grid-template-columns'] ?? 'none').trim() == 'none';
    if (!isColFlow && !flow.startsWith('row') && flow != 'dense') return no('column-flow');
    if ((_absAt[n] ?? const []).any(
      (a) =>
          options.referenceOnly ||
          (a['grid-column-start'] ?? 'auto') != 'auto' ||
          (a['grid-column-end'] ?? 'auto') != 'auto' ||
          (a['grid-row-start'] ?? 'auto') != 'auto' ||
          (a['grid-row-end'] ?? 'auto') != 'auto',
    )) {
      return no('positioned-in-area');
    }
    if (_rtl(n) || _baselineAsked(n) || _childShares(n)) return no(_rtl(n) ? 'right-to-left' : (_baselineAsked(n) ? 'baseline-asked' : 'percentage-spacing'));
    final List<({String kind, double val, bool minZero})>? rawTracks;
    if (isColFlow) {
      final autoCol = (n['grid-auto-columns'] ?? 'auto').trim();
      final itemCount = _inFlow(n).where((k) => k is Node || (k as Run).text.trim().isNotEmpty).length;
      if (itemCount < 2 || itemCount > 24) return no('column-flow');
      final single = _plainGridTracks(autoCol == 'none' ? 'auto' : autoCol, allowSingle: true);
      if (single == null || single.length != 1) return no('column-flow');
      rawTracks = List.filled(itemCount, single.single);
    } else {
      rawTracks = _plainGridTracks(n['grid-template-columns']) ?? _flooredTracks(n);
    }
    // Columns that are all shares of the width are the weights of a `Row`,
    // and so are the gaps between them.
    final weighted = rawTracks == null && !options.referenceOnly && !isColFlow ? _weightedTracks(n) : null;
    final stated = rawTracks ?? weighted?.tracks;
    if (stated == null) return no(_unevenTracksWhy(n));
    var sharing = false;
    // Where no `fr` track takes what the grid is wider than its columns, its
    // `auto` ones share it (css-grid-1 11.8). One of them has it all, as `1fr`
    // would; more are each their content and an equal part, which no `Row` is.
    final template = isColFlow ? (n['grid-auto-columns'] ?? 'auto') : (n['grid-template-columns'] ?? 'none');
    if (!options.referenceOnly &&
        stated.every((t) => t.kind != 'fr') &&
        const {'normal', 'stretch'}.contains(n['justify-content'] ?? 'normal') &&
        !(display == 'inline-grid' && (_bb(n, 'width', horizontal: true)?.isAuto ?? true))) {
      final growing = isColFlow
          ? (template.trim() == 'auto' ? stated.length : 0)
          : RegExp(r'(^|[\s,(])auto(?=$|[\s,)])').allMatches(template).length;
      sharing = growing > 0;
      if (sharing && stated.where((t) => t.kind == 'auto').length > 1) return no('auto-tracks-share-the-width');
    }
    final tracks = [for (final t in stated) sharing && t.kind == 'auto' ? (kind: 'fr', val: 1.0, minZero: false) : t];
    final gapWeight = weighted?.gap ?? 0.0;
    final cols = tracks.length;
    final (colGapX, colGapShare) = weighted == null ? _gridGap(n, n['column-gap']) : (null, null);
    final (rowGapX, rowGapShare) = _gridGap(n, n['row-gap']);
    if (colGapShare != null) return no('percentage-gap');
    final hasFr = tracks.any((t) => t.kind == 'fr');
    final selfW = _bb(n, 'width', horizontal: true);
    final fixedOwnW = selfW != null && selfW.isPx;
    if (display == 'inline-grid' && hasFr && !fixedOwnW) return no('shares-at-content-width');
    // One out of the flow, held at one edge or none, is no wider than its content either.
    if (hasFr && _isAbs(n) && !_widthFromAbove(n, forLayout: true)) return no('shares-at-content-width');
    final jc = n['justify-content'];
    final rowMainAlign = switch (jc) {
      null || 'normal' || 'stretch' || 'start' || 'flex-start' || 'left' => 'MainAxisAlignment.start',
      'center' when !options.referenceOnly => 'MainAxisAlignment.center',
      'end' || 'flex-end' || 'right' when !options.referenceOnly => 'MainAxisAlignment.end',
      'space-between' when !options.referenceOnly => 'MainAxisAlignment.spaceBetween',
      'space-around' when !options.referenceOnly => 'MainAxisAlignment.spaceAround',
      'space-evenly' when !options.referenceOnly => 'MainAxisAlignment.spaceEvenly',
      _ => null,
    };
    if (rowMainAlign == null) return no('unsupported-alignment');
    final ac = n['align-content'];
    final colMainAlign = switch (ac) {
      null || 'normal' || 'stretch' || 'start' || 'flex-start' => 'MainAxisAlignment.start',
      'center' when !options.referenceOnly => 'MainAxisAlignment.center',
      'end' || 'flex-end' when !options.referenceOnly => 'MainAxisAlignment.end',
      'space-between' when !options.referenceOnly => 'MainAxisAlignment.spaceBetween',
      'space-around' when !options.referenceOnly => 'MainAxisAlignment.spaceAround',
      'space-evenly' when !options.referenceOnly => 'MainAxisAlignment.spaceEvenly',
      _ => null,
    };
    if (colMainAlign == null) return no('unsupported-alignment');
    final ji = n['justify-items'];
    if (ji != null &&
        !const {'normal', 'stretch', 'legacy', 'start', 'flex-start', 'center', 'end', 'flex-end'}.contains(ji)) {
      return no('unsupported-alignment');
    }
    final ai = n['align-items'];
    final rowCross = switch (ai ?? 'stretch') {
      'normal' || 'stretch' => 'CrossAxisAlignment.stretch',
      'start' || 'flex-start' || 'top' => 'CrossAxisAlignment.start',
      'center' => 'CrossAxisAlignment.center',
      'end' || 'flex-end' || 'bottom' => 'CrossAxisAlignment.end',
      _ => null,
    };
    if (rowCross == null) return no('unsupported-alignment');

    final items = <({Node node, int? fixedStart, int span, String cellCross})>[];
    for (final k in _inFlow(n)) {
      if (k is Run) {
        if (k.text.trim().isNotEmpty) return no('text-run-item');
        continue;
      }
      final c = k as Node;
      if (_inClosedDetails(c)) return no('closed-details');
      if ((c['grid-row-start'] ?? 'auto') != 'auto' || (c['grid-row-end'] ?? 'auto') != 'auto') return no('placed-on-rows');
      final cs = (c['grid-column-start'] ?? 'auto').trim();
      final ce = (c['grid-column-end'] ?? 'auto').trim();
      int? fixedStart;
      int span = 1;
      if (cs == 'auto' && ce == 'auto') {
        span = 1;
      } else if (cs == '1' && ce == '-1') {
        fixedStart = 0;
        span = cols;
      } else if (cs.startsWith('span ') && (ce == 'auto' || (!options.referenceOnly && ce.startsWith('span ')))) {
        // Two spans: the end line's is dropped (css-grid-1 8.3.1).
        final kSpan = int.tryParse(cs.substring(5).trim());
        if (kSpan == null || kSpan < 1 || kSpan > cols) return no('span-past-grid');
        span = kSpan;
      } else if (cs == 'auto' && ce.startsWith('span ')) {
        final kSpan = int.tryParse(ce.substring(5).trim());
        if (kSpan == null || kSpan < 1 || kSpan > cols) return no('span-past-grid');
        span = kSpan;
      } else if (int.tryParse(cs) case final sLine? when sLine >= 1 && sLine <= cols) {
        fixedStart = sLine - 1;
        if (ce == 'auto') {
          span = 1;
        } else if (ce == '-1') {
          span = cols - fixedStart;
        } else if (ce.startsWith('span ')) {
          final kSpan = int.tryParse(ce.substring(5).trim());
          if (kSpan == null || kSpan < 1 || fixedStart + kSpan > cols) return no('span-past-grid');
          span = kSpan;
        } else if (int.tryParse(ce) case final eLine? when eLine > sLine && eLine <= cols + 1) {
          span = eLine - sLine;
        } else {
          return no('placed-on-lines');
        }
      } else {
        return no('placed-on-lines');
      }
      for (final side in const ['left', 'top', 'right', 'bottom']) {
        final m = parseLen(c['margin-$side']);
        if (m != null && (m.keyword == 'auto' || m.share != null || m.px < 0)) return no('auto-or-negative-margin');
      }
      final aself = c['align-self'];
      final cellCross = switch (aself == null || aself == 'auto' ? (ai ?? 'stretch') : aself) {
        'normal' || 'stretch' => 'CrossAxisAlignment.stretch',
        'start' || 'flex-start' || 'top' => 'CrossAxisAlignment.start',
        'center' => 'CrossAxisAlignment.center',
        'end' || 'flex-end' || 'bottom' => 'CrossAxisAlignment.end',
        _ => null,
      };
      if (cellCross == null) return no('unsupported-alignment');
      final w = parseLen(c['width']);
      if (w != null && w.share != null && !_isFullWidthShare(c)) return no('percentage-size');
      items.add((node: c, fixedStart: fixedStart, span: span, cellCross: cellCross));
    }
    if (items.isEmpty) return no('no-items');
    // Monotonically non-decreasing paint levels in document order preserve
    // exact CSS Appendix E paint order inside Row/Column; only bail when an
    // earlier cell has a strictly higher paint level than a later cell.
    var maxPaintLevel = -0x7fffffff;
    var paintReordered = false;
    for (final it in items) {
      final lvl = _paintLevel(it.node);
      if (lvl < maxPaintLevel) {
        paintReordered = true;
        break;
      }
      maxPaintLevel = lvl;
    }
    if (paintReordered && items.any((it) => _paintLevel(it.node) != 0 && (_absAt[it.node] ?? const []).isNotEmpty)) {
      // In one row, a cell's positioned boxes cover no other cell while they
      // stay between its sides.
      final oneRow = items.fold(0, (sum, it) => sum + it.span) <= cols && items.every((it) => it.fixedStart == null);
      final weights = tracks.fold(gapWeight * (cols - 1), (sum, t) => sum + t.val);
      final perWeight = weighted == null ? _leastShares(n, tracks) : _gridMinAvailW(n) / weights;
      var at = 0;
      for (final it in items) {
        final own = tracks.skip(at).take(it.span).fold(0.0, (sum, t) => sum + (t.kind == 'fr' ? t.val : 0.0));
        at += it.span;
        if (_paintLevel(it.node) == 0 || (_absAt[it.node] ?? const []).isEmpty) continue;
        if (options.referenceOnly || !oneRow || !_heldBetweenSides(it.node, own * perWeight)) {
          return no('paint-order');
        }
      }
    }

    // Pack items into rows (supporting explicit `grid-column: start / end`).
    final rows = <List<({Node? node, int start, int span, String cellCross})>>[];
    var cur = <({Node? node, int start, int span, String cellCross})>[];
    var col = 0;
    for (final it in items) {
      if (it.fixedStart case final fs?) {
        if (col > fs) {
          rows.add(cur);
          cur = [];
          col = 0;
        }
        while (col < fs) {
          cur.add((node: null, start: col, span: 1, cellCross: rowCross));
          col++;
        }
      } else if (col > 0 && col + it.span > cols) {
        rows.add(cur);
        cur = [];
        col = 0;
      }
      cur.add((node: it.node, start: col, span: it.span, cellCross: it.cellCross));
      col += it.span;
      if (col >= cols) {
        rows.add(cur);
        cur = [];
        col = 0;
      }
    }
    if (cur.isNotEmpty) rows.add(cur);
    if (rowGapShare != null && rows.length > 1) return no('percentage-gap');

    // Non-default `grid-template-rows` or sticky shell grids only apply cleanly
    // to single-row grids (e.g. sidebar + main shell), unless explicit
    // `grid-template-rows` tracks match `rows.length`.
    final hasStickyChild = items.any((it) => it.node['position'] == 'sticky') || _holdsSticky(n);
    if (explicitRowTracks != null) {
      if (explicitRowTracks.length != rows.length || hasStickyChild) return no(hasStickyChild ? 'sticky-item' : 'stated-row-tracks');
    } else if ((rawRows != 'none' || hasStickyChild) && rows.length != 1) {
      return no(hasStickyChild ? 'sticky-item' : 'stated-row-tracks');
    }

    final colGapPx0 = weighted == null ? _gap(n['column-gap']) : 0.0;
    final rowGapPx = parseLen(n['row-gap'])?.px ?? 0.0;
    final totalTrackFr = tracks.fold<double>(gapWeight * (cols - 1), (s, t) => s + (t.kind == 'fr' ? t.val : 0.0));
    if (rowMainAlign != 'MainAxisAlignment.start') {
      if (hasFr) {
        if (totalTrackFr < 1.0 - 1e-6) return no('partial-fr-sum');
      } else {
        final availW = _gridMinAvailW(n);
        bool fixedTracksFit() {
          var sumW = colGapPx0 * (cols - 1);
          for (var j = 0; j < cols; j++) {
            final tr = tracks[j];
            if (tr.kind == 'px') {
              sumW += tr.val;
            } else if (rows.length == 1) {
              for (final cell in rows.single) {
                if (cell.start == j && cell.node != null) {
                  sumW += _asksFor(cell.node!, n) ?? double.infinity;
                }
              }
            }
          }
          return sumW <= availW + 0.01;
        }
        if (!fixedTracksFit() || !_larger(fixedTracksFit)) return no('cells-past-room');
      }
    }
    final effectiveRowMainAlign = hasFr ? 'MainAxisAlignment.start' : rowMainAlign;

    // Multi-row grids with `auto` tracks would not align column widths across
    // independent Rows; allow `auto` tracks only in a single-row grid.
    final hasAuto = tracks.any((t) => t.kind == 'auto');
    if (rows.length > 1 && hasAuto) return no('content-sized-tracks-over-rows');
    // A cell stands in a `Row` at its whole content's width, which is that of a
    // `min-content` track where nothing in it wraps.
    if (!options.referenceOnly &&
        hasAuto &&
        template.contains('min-content') &&
        rows.single.any((cell) => cell.node != null && tracks[cell.start].kind == 'auto' && !_unbreakable(cell.node!))) {
      return no('content-sized-tracks');
    }
    // A cell of an `auto` track is as wide as its content in a `Row`, where the
    // track gives way in a grid short of room (css-grid-1 11.5).
    if (hasAuto && !options.referenceOnly) {
      if (_lineRoom(n) case final room?) {
        // In any font the `auto` cells fit, and in their own so do the words
        // beside them, at both 1.0x and 1.5x text scale.
        bool autoFits() {
          var rigid = _gap(n['column-gap']) * (cols - 1), words = rigid;
          for (final cell in rows.single) {
            final track = tracks[cell.start], c = cell.node;
            if (track.kind == 'px') {
              rigid += track.val;
              words += track.val;
            } else if (c != null && track.kind == 'auto') {
              rigid += _widestItem(c, n) ?? _asksFor(c, n) ?? double.infinity;
              words += _asksFor(c, n) ?? double.infinity;
            } else if (c != null && !track.minZero && !_leastZero(c, row: true)) {
              words += _leastWidth(c) ?? 0;
            }
          }
          return rigid <= room && words <= room;
        }
        if (!autoFits() || !_larger(autoFits)) return no('cells-past-room');
      }
    }
    // A `Row` of these columns draws stripes where it is short of room for what
    // none of them gives up: the gaps, the stated columns, and the cells of
    // `auto` ones, each at its own width. So it is written only of a grid known
    // to hold those.
    _Room? left;
    var leasts = false, unproven = false;
    if (!options.referenceOnly && weighted == null && rows.any((r) => r.length > 1 || r.single.span < cols)) {
      final own = [
        if (hasAuto)
          for (final cell in rows.single)
            if (cell.node != null && tracks[cell.start].kind == 'auto') cell.node!,
      ];
      final stated = tracks.fold(0.0, (a, t) => a + (t.kind == 'px' ? t.val : 0));
      final held = _rowHolds(
        n,
        own,
        List.filled(own.length, _Along.rigid),
        const {},
        0,
        extra: colGapPx0 * (cols - 1) + stated,
      );
      if (held.fact != FitFact.proven) {
        if (!_slotHoldsLeast(n)) return no(held.fact == FitFact.refuted ? 'cells-past-room' : 'unknown-room');
        unproven = true;
      }
      left = held.left;
      leasts = held.least;
    }

    final boxH = _bb(n, 'height', horizontal: false);
    double? definiteRoomH() {
      if (boxH == null) return null;
      double? tot;
      if (boxH.isPx) {
        tot = boxH.px;
      } else if (boxH.isFixed && boxH.viewport && boxH.vh > 0 && boxH.vw == 0) {
        tot = boxH.px + boxH.vh * 568.0;
      }
      if (tot == null) return null;
      final mh = _bb(n, 'max-height', horizontal: false);
      if (mh != null && mh.isPx) tot = math.min(tot, mh.px);
      return tot - (_padding(n) + _border(n)).v;
    }

    final roomH = definiteRoomH();
    double cellWidthEst(({Node? node, int start, int span, String cellCross}) cell) {
      // A width nobody knows proves nothing about how text wraps.
      final sure = options.referenceOnly ? _gridMinAvailW(n) : _lineRoom(n, own: true, clampZero: true, shrunk: true);
      final availW = sure == null || sure.isInfinite ? 0.0 : sure;
      var fixedPx = colGapPx0 * (cols - 1);
      for (final tr in tracks) {
        if (tr.kind == 'px') fixedPx += tr.val;
      }
      final perFr = totalTrackFr > 0 ? math.max(0.0, availW - fixedPx) / totalTrackFr : 0.0;
      var w = colGapPx0 * (cell.span - 1);
      for (var j = cell.start; j < math.min(cols, cell.start + cell.span); j++) {
        final tr = tracks[j];
        if (tr.kind == 'px') {
          w += tr.val;
        } else if (tr.kind == 'fr') {
          w += tr.val * perFr;
        } else {
          w += math.max(0.0, availW - fixedPx);
        }
      }
      return math.max(_leastWide, w);
    }

    (double, bool)? estRowHeight(List<({Node? node, int start, int span, String cellCross})> r) {
      var maxH = 0.0;
      var allPx = true;
      for (final cell in r) {
        final c = cell.node;
        if (c == null) continue;
        final mV = _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom');
        final ch = _bb(c, 'height', horizontal: false);
        double? hPx;
        if (ch != null && ch.isPx) {
          hPx = ch.px;
          if ((ch.px - ch.px.roundToDouble()).abs() > 1e-4) allPx = false;
        } else if (c.tag == 'svg') {
          hPx = _svgSize(c).$2 + (_padding(c) + _border(c)).v;
        } else if (_textHigh(c) case final th? when _unbreakable(c)) {
          allPx = false;
          hPx = th;
        } else {
          allPx = false;
          final cw = math.max(_leastWide, cellWidthEst(cell) - _pxOf(c, 'margin-left') - _pxOf(c, 'margin-right'));
          hPx = _estColumnItemHeight(c, availW: cw);
        }
        if (hPx == null) return null;
        maxH = math.max(maxH, hPx + mV);
      }
      return (maxH, allPx);
    }

    // CSS Grid §11.5: under `align-content: normal/stretch` (default), a
    // multi-row grid whose height comes from its container (`flex: 1`, fixed
    // `height`, etc.) stretches its `auto` row tracks equally to fill free
    // block space. Lower fixed-height uniform multi-row grids to `Expanded`
    // rows when every row fits its equal share at both 1.0x and 1.5x; lower
    // explicit `grid-template-rows` when every track budget fits at 1.0x/1.5x.
    final stretchesAutoRows = ac == null || ac == 'normal' || ac == 'stretch';
    // Of more rows than one, held to a least height or stretched, each `auto`
    // one has an equal part of what is over on top of its own content.
    final deeper = _deeperThanRows(n), rowsShare = _rowsShare(n, explicitRowTracks);
    if (deeper && rowsShare && rows.length > 1 && !(explicitRowTracks?.any((t) => t.kind == 'fr') ?? false)) {
      if (explicitRowTracks != null || _contentTall(n, grid: true)) return no('rows-share-the-height');
    }
    // One row over all of the columns is its item, which stands in the depth of
    // the grid as it is: one not stretched to it is a cell to be placed.
    if (deeper && rowsShare && rows.length == 1 && rows.single.length == 1 && rows.single.single.span == cols) {
      final c = rows.single.single.node!;
      final js = c['justify-self'] ?? 'auto';
      final along = js == 'auto' ? (ji ?? 'normal') : js;
      if (!_stretchedInRow(c, n) ||
          !const {'normal', 'stretch', 'legacy'}.contains(along) ||
          !(_bb(c, 'width', horizontal: true)?.isAuto ?? true) ||
          (c['max-width'] ?? 'none') != 'none') {
        return no('spanning-item-in-free-height');
      }
    }
    var expandUniformRows = false;
    final hasExplicitRowFr = explicitRowTracks != null && explicitRowTracks.any((t) => t.kind == 'fr');
    if (explicitRowTracks != null) {
      if (hasExplicitRowFr && (roomH == null || boxH == null || !boxH.isFixed)) return no('row-shares-of-unknown-height');
      bool explicitRowsFit() {
        var fixedH = rowGapPx * (rows.length - 1);
        var totalFrH = 0.0;
        final ests = <(double, bool)>[];
        for (var i = 0; i < rows.length; i++) {
          final e = estRowHeight(rows[i]);
          if (e == null) return false;
          ests.add(e);
          final tr = explicitRowTracks[i];
          if (tr.kind == 'px') {
            if (e.$1 > tr.val + (e.$2 ? 0.01 : -4.0)) return false;
            fixedH += tr.val;
          } else if (tr.kind == 'auto') {
            fixedH += e.$1;
          } else {
            totalFrH += tr.val;
          }
        }
        if (hasExplicitRowFr) {
          if (roomH == null || totalFrH <= 0) return false;
          final rem = roomH - fixedH;
          if (rem <= 0) return false;
          for (var i = 0; i < rows.length; i++) {
            final tr = explicitRowTracks[i];
            if (tr.kind == 'fr') {
              final budget = rem * tr.val / totalFrH;
              if (ests[i].$1 > budget + (ests[i].$2 ? 0.01 : -4.0)) return false;
            }
          }
        } else if (roomH != null && !_contentTall(n, grid: true)) {
          final allPx = ests.every((e) => e.$2);
          if (fixedH > roomH + (allPx ? 0.01 : -4.0)) return false;
        }
        return true;
      }
      if (!explicitRowsFit() || !_larger(explicitRowsFit)) return no('row-past-its-track');
    } else if (rows.length > 1 && stretchesAutoRows && !_contentTall(n, grid: true)) {
      if (options.referenceOnly || boxH == null || !boxH.isPx || roomH == null || roomH <= 0) return no('stretched-rows-of-unknown-height');
      final slotH = (roomH - rowGapPx * (rows.length - 1)) / rows.length;
      if (slotH <= 0) return no('row-past-its-track');
      bool uniformFits() {
        for (final r in rows) {
          final e = estRowHeight(r);
          if (e == null) return false;
          if (e.$1 > slotH + (e.$2 ? 0.01 : -4.0)) return false;
        }
        return true;
      }
      if (!uniformFits() || !_larger(uniformFits)) return no('row-past-its-track');
      expandUniformRows = true;
    } else if (!stretchesAutoRows && !_contentTall(n, grid: true)) {
      if (options.referenceOnly || boxH == null || !boxH.isPx || roomH == null || roomH <= 0) return no('aligned-rows-of-unknown-height');
      bool alignedFits() {
        var sumH = rowGapPx * (rows.length - 1);
        var allPx = true;
        for (final r in rows) {
          final e = estRowHeight(r);
          if (e == null) return false;
          sumH += e.$1;
          if (!e.$2) allPx = false;
        }
        return sumH <= roomH + (allPx ? 0.01 : -4.0);
      }
      if (!alignedFits() || !_larger(alignedFits)) return no('row-past-its-track');
    }
    // Flutter's `Row` sums every `Expanded` child's `minIntrinsicWidth` (even
    // for `softWrap: false, overflow: ellipsis` text), violating CSS Grid's
    // `minmax(0, Nfr)` zero min-content contribution when an enclosing grid,
    // flex, or shrink-wrap container measures our min-content width. Keep
    // `Tracks` whenever a `minmax(0, Nfr)` item holds unbreakable/clipped text
    // inside such an ancestor so auto tracks never stretch past their card.
    if (tracks.any((t) => t.minZero)) {
      bool hasNowrapOrEllipsis(Node nd) {
        final ws = nd.text?['white-space'] ?? nd['white-space'];
        if (ws == 'nowrap' || ws == 'pre') return true;
        final twm = nd.text?['text-wrap-mode'] ?? nd['text-wrap-mode'];
        if (twm == 'nowrap') return true;
        final to = nd['text-overflow'];
        if (to != null && to != 'clip') return true;
        for (final k in nd.elementKids) {
          if (hasNowrapOrEllipsis(k)) return true;
        }
        return false;
      }

      var hasIntrinsicAncestor = false;
      for (Node cur = n, p = n; ; cur = p) {
        // Held to both sides of its containing block, it is as wide as that.
        if (!options.referenceOnly &&
            _isAbs(cur) &&
            (cur['left'] ?? 'auto') != 'auto' &&
            (cur['right'] ?? 'auto') != 'auto') {
          break;
        }
        final up = cur.parent;
        if (up == null) break;
        p = up;
        final pd = _display(p);
        // A `Row` of `Expanded` cells asks none of them for its least width.
        if (_plainGridNodes.contains(p) || (_isPlainRowParent(p) && _isPlainExpandedSlot(cur, p))) {
          // Its own container may still ask it.
        } else if (pd == 'grid' || pd == 'inline-grid') {
          // Only a grid with `auto` / `min-content` / `max-content` / non-minZero `fr`
          // tracks queries its children's min-content intrinsic width. A grid of all
          // `px` / `minmax(0, Nfr)` tracks never stretches past its track budget.
          final pTracks = _plainGridTracks(p['grid-template-columns'], allowSingle: true);
          final definiteParentGrid = pd == 'grid' &&
              pTracks != null &&
              pTracks.every((t) => t.kind == 'px' || (t.kind == 'fr' && t.minZero));
          if (!definiteParentGrid) {
            hasIntrinsicAncestor = true;
            break;
          }
        } else if (pd == 'inline-flex' ||
            pd == 'inline-block' ||
            pd == 'table' ||
            pd == 'table-cell' ||
            (pd == 'flex' &&
                !(p['flex-direction'] ?? 'row').startsWith('column') &&
                // An item of basis 0 that may be narrower than its content
                // has its share of the line, whatever is in it.
                (options.referenceOnly ||
                    !(_basisZero(cur) && _leastZero(cur, row: true) && (_num(cur['flex-grow']) ?? 0) > 0)))) {
          hasIntrinsicAncestor = true;
          break;
        }
        final pw = _bb(p, 'width', horizontal: true);
        if (pw != null && pw.isPx) break;
      }
      if (hasIntrinsicAncestor) {
        if (cols >= 2 && tracks.any((t) => t.minZero)) return no('measured-by-ancestor');
        for (final r in rows) {
          for (final cell in r) {
            if (cell.node != null && tracks[cell.start].minZero && hasNowrapOrEllipsis(cell.node!)) {
              return no('measured-by-ancestor');
            }
          }
        }
      }
    }
    // CSS Grid §7.2.3: a bare `Nfr` track (`minZero == false`) means
    // `minmax(auto, Nfr)`, so a column never shrinks below its items'
    // min-content width. Lowering to `Row([Expanded, ...])` forces equal
    // `minmax(0, Nfr)` shares and crushes words (e.g. "Emerald" -> "Emera\nld")
    // or causes RenderFlex overflows whenever min-content exceeds the share at
    // the active band's narrowest width. Keep `Tracks` in that case.
    if (tracks.any((t) => t.kind == 'fr' && !t.minZero)) {
      final availW = _gridMinAvailW(n);
      final colGap = weighted == null ? _gap(n['column-gap']) : 0.0;
      var fixedPx = colGap * (cols - 1);
      var totalFr = gapWeight * (cols - 1);
      for (final tr in tracks) {
        if (tr.kind == 'px') {
          fixedPx += tr.val;
        } else if (tr.kind == 'fr') {
          totalFr += tr.val;
        }
      }
      if (hasAuto && rows.length == 1) {
        for (final cell in rows.single) {
          if (cell.node != null && tracks[cell.start].kind == 'auto') {
            fixedPx += _asksFor(cell.node!, n) ?? double.infinity;
          }
        }
      }
      if (totalFr > 0) {
        final perFr = (availW - fixedPx) / totalFr;
        for (final r in rows) {
          for (final cell in r) {
            final c = cell.node;
            if (c == null) continue;
            var hasNonZeroFr = false;
            var spanFr = 0.0;
            var spanPx = 0.0;
            for (var j = cell.start; j < cell.start + cell.span; j++) {
              final tr = tracks[j];
              if (tr.kind == 'fr') {
                spanFr += tr.val;
                if (!tr.minZero) hasNonZeroFr = true;
              } else if (tr.kind == 'px') {
                spanPx += tr.val;
              }
            }
            if (!hasNonZeroFr) continue;
            if (_leastZero(c, row: true)) continue;
            final cellShare = spanPx + perFr * spanFr + colGap * (cell.span - 1);
            final least = _leastWidth(c);
            if (least == null || least + _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right') > cellShare - 2.0) {
              return no('min-word-floor');
            }
          }
        }
      }
    }
    for (final r in rows) {
      for (final cell in r) {
        if (cell.node != null && _statedRatio(cell.node!) != null && tracks[cell.start].kind == 'auto') {
          return no('ratio-in-auto-track');
        }
      }
    }

    // In a multi-item row with spanning items, require every spanned track to be
    // `fr` and no `column-gap`: CSS Grid adds `(span - 1)` internal column gaps
    // to a spanning item's width, whereas `Expanded(flex: span)` in a `Row`
    // distributes only the post-gap width by flex ratio.
    // Items of one span that fill the row are as wide as each other either way.
    // Over equal tracks each cell has its part of the gaps as its own padding
    // ([buildRow]), which comes to the same.
    final colGapPx = weighted == null ? _gap(n['column-gap']) : 0.0;
    final equalTracks = !options.referenceOnly && tracks.every((t) => t.kind == 'fr' && t.val == tracks.first.val);
    final partsGap = equalTracks && weighted == null && (parseLen(n['column-gap'])?.isPx ?? false);
    // What an `IntrinsicHeight` asks the height of and is not told CSS's: a box
    // as high as its width makes it, and a picture of no stated size.
    bool highByWidth(Node k) =>
        _display(k) != 'none' &&
        !_isAbs(k) &&
        !(_bb(k, 'height', horizontal: false)?.isFixed ?? false) &&
        (_statedRatio(k) != null ||
            (_Flex._pictureTags.contains(k.tag) && !(k.tag == 'svg' && _svgAttrSize(k, attrsOnly: true).$2 != null)) ||
            k.elementKids.any(highByWidth));
    for (final (at, r) in rows.indexed) {
      if (r.length == 1 && r.single.span == cols) continue;
      final alike = equalTracks && r.every((c) => c.span == r.first.span) && r.length * r.first.span == cols;
      for (final cell in r) {
        if (cell.span > 1) {
          if (gapWeight > 0) return no('span-over-weighted-gaps');
          if (colGapPx > 0 && !alike) {
            final stretch = r.any((c) => c.cellCross == 'CrossAxisAlignment.stretch');
            if (!partsGap) return no('span-over-uneven-tracks');
            if (stretch && r.any((c) => c.node != null && highByWidth(c.node!))) {
              final rest = _rowRestsAt([for (final c in r) (c.node, c.cellCross)]);
              if (rest == null) return no('ratio-in-share');
              rows[at] = [for (final c in r) (node: c.node, start: c.start, span: c.span, cellCross: rest)];
              break;
            }
          }
          for (var j = cell.start; j < cell.start + cell.span; j++) {
            if (tracks[j].kind != 'fr') return no('span-over-uneven-tracks');
          }
        }
      }
    }

    // Check whether stretched rows can safely use IntrinsicHeight (never wrap Sticky/Scroll
    // or auto-height max-width/fixed-width text boxes that Flutter's RenderConstrainedBox
    // mis-measures in computeMaxIntrinsicHeight).
    for (final (at, r) in rows.indexed) {
      final rowHasStickyOrScroll = r.length > 1 && r.any((cell) => cell.node != null && _hasStickyOrScroll(cell.node!));
      final rowWantsStretch = r.any((cell) => cell.cellCross == 'CrossAxisAlignment.stretch');
      if (rowWantsStretch &&
          r.length > 1 &&
          r.any((cell) => cell.node != null && _hasNarrowConstrainedText(cell.node!, lines: _Lines.held))) {
        // Cells that look the same at their own depth need no `IntrinsicHeight`
        // to ask them for it.
        final rest = options.referenceOnly ? null : _rowRestsAt([for (final cell in r) (cell.node, cell.cellCross)]);
        if (rest == null) return no('max-width-text-in-intrinsic-height');
        rows[at] = [for (final cell in r) (node: cell.node, start: cell.start, span: cell.span, cellCross: rest)];
        continue;
      }
      if (rowWantsStretch && rowHasStickyOrScroll) {
        // Single-row sticky shell (e.g. `248px 1fr` with `height: 100vh` sticky
        // sidebar + auto-height main): safe with `CrossAxisAlignment.start` when
        // every sticky cell has a stated fixed height (no stretch needed).
        final stickyShellOk =
            rows.length == 1 &&
            r.every((cell) {
              final nd = cell.node;
              if (nd != null && nd['position'] == 'sticky') {
                final h = _bb(nd, 'height', horizontal: false);
                return h != null && h.isFixed;
              }
              return true;
            });
        if (!stickyShellOk) return no('sticky-or-scroll-in-intrinsic-height');
      }
    }

    _plainGridNodes.add(n);

    X buildItem(
      Node c, {
      required bool tightW,
      required bool tightH,
      required bool alignJustify,
      String? crossAlignInStretchedRow,
      String? cross,
      double? cellShareW,
    }) {
      final ch = _bb(c, 'height', horizontal: false);
      final statedH = (ch != null && ch.isFixed) ||
          (c.tag == 'svg' && ch == null && _svgAttrSize(c, attrsOnly: true).$2 != null) ||
          _standsAtOwnDepth(c);
      final cw = _bb(c, 'width', horizontal: true);
      final cMaxW = _bb(c, 'max-width', horizontal: true);
      final hasShareMaxW = cMaxW != null && cMaxW.keyword == null && cMaxW.share != null && !cMaxW.viewport;
      final hasBoundedMaxW = (cMaxW != null && cMaxW.isFixed) || hasShareMaxW;
      final statedW = (cw != null && cw.isFixed) || (c.tag == 'svg' && cw == null && _svgAttrSize(c, attrsOnly: true).$1 != null);
      final js = c['justify-self'];
      final ownJ = (js == null || js == 'auto') ? (ji ?? 'stretch') : js;
      final explicitJustify = alignJustify && ownJ != 'stretch' && ownJ != 'normal' && ownJ != 'legacy';
      // CSS Grid §11.3 / CSS Align §6.1: `justify-self: stretch` only applies
      // to `width: auto` items; an item with a definite fixed `width` (or a
      // definite transferred width from `height` + `aspect-ratio`, e.g.
      // `aspect-ratio: 2/3; height: 186px`) aligns to `start` inside its `1fr`
      // cell and may overflow the track rather than being clamped to it.
      final ratio = _statedRatio(c);
      final transferredW = !statedW && statedH && ch != null && ch.isPx && ratio != null && ratio > 0
          ? (_borderBox(c) ? ch.px * ratio : math.max(0.0, ch.px - (_padding(c) + _border(c)).v) * ratio + (_padding(c) + _border(c)).h)
          : null;
      final effectiveFixedW = (cw != null && cw.isPx) ? cw.px : transferredW;
      final fixedWJustify =
          alignJustify && tightW && (statedW || transferredW != null || hasBoundedMaxW) && !explicitJustify;
      final needsJustifyAlign = explicitJustify || fixedWJustify;
      final nonStretchedInStretch = crossAlignInStretchedRow != null && crossAlignInStretchedRow != 'CrossAxisAlignment.stretch';
      final itemTightH = tightH && !statedH && !nonStretchedInStretch;
      final wrapAlign = tightH && (statedH || nonStretchedInStretch);
      // Check if an item with a definite fixed/transferred width overflows its
      // `1fr` track (possible when `overflow: hidden` zeroes min-content track
      // contribution). Inside `Expanded`, `Align` clamps `maxWidth` to the track
      // width, whereas CSS Grid lets the item paint at its true width.
      final overflowsTrack = !options.referenceOnly &&
          tightW &&
          effectiveFixedW != null &&
          cellShareW != null &&
          effectiveFixedW + _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right') > cellShareW + 0.5;
      X child = _box(
        c,
        Ctx(
          Parent.row,
          tightW: tightW && !wrapAlign && !needsJustifyAlign && !overflowsTrack,
          tightH: itemTightH,
          fillW: (tightW && wrapAlign && !needsJustifyAlign && !overflowsTrack) ||
              (tightW && hasBoundedMaxW && !statedW && transferredW == null && !explicitJustify && !overflowsTrack),
        ),
      );
      if (wrapAlign || needsJustifyAlign || overflowsTrack) {
        final hAlign = (needsJustifyAlign || overflowsTrack)
            ? (fixedWJustify || !explicitJustify
                  ? (_rtl(n) ? 'Right' : 'Left')
                  : switch (ownJ) {
                      'center' => 'Center',
                      'end' || 'flex-end' || 'right' => 'Right',
                      _ => 'Left',
                    })
            : 'Left';
        // An `Align` is as deep as it may be, and lets go of that depth: an item
        // stretched to its row's asks for it again, unless it looks the same at
        // its own depth.
        final rests = !options.referenceOnly && itemTightH && !overflowsTrack ? _restsAt(c) : null;
        final down = rests != null ? 'CrossAxisAlignment.$rests' : crossAlignInStretchedRow ?? cross;
        final vAlign = options.referenceOnly && !wrapAlign
            ? 'center'
            : switch (down) {
                'CrossAxisAlignment.center' => 'center',
                'CrossAxisAlignment.end' => 'bottom',
                _ => 'top',
              };
        final align = switch ((vAlign, hAlign)) {
          ('center', 'Center') => 'Alignment.center',
          ('top', 'Center') => 'Alignment.topCenter',
          ('bottom', 'Center') => 'Alignment.bottomCenter',
          _ => 'Alignment.$vAlign$hAlign',
        };
        if (needsJustifyAlign && !statedW && !hasBoundedMaxW && transferredW == null && !_contentWide(child)) {
          child = Emitter._wrapInsideSticky(child, (inner) => Call('IntrinsicWidth', named: {'child': inner}));
        }
        if (!options.referenceOnly && itemTightH && !overflowsTrack && rests == null && !_takesDepth(child)) {
          child = Emitter._wrapInsideSticky(
            child,
            (inner) => Call('SizedBox', named: {'height': const Lit('double.infinity'), 'child': inner}),
          );
        }
        child = Emitter._wrapInsideSticky(
          child,
          (inner) => overflowsTrack
              ? Call(
                  'OverflowBox',
                  named: {
                    'alignment': Lit(align),
                    'minWidth': const Lit('0'),
                    'maxWidth': const Lit('double.infinity'),
                    'fit': const Lit('.deferToChild'),
                    'child': inner,
                  },
                )
              : Call('Align', named: {'alignment': Lit(align), 'child': inner}),
        );
      }
      final m = _marginEdges(c);
      if (!m.isZero) {
        child = Emitter._wrapInsideSticky(
          child,
          (inner) => Call('Padding', named: {'padding': _insets(m, prop: 'margin', of: c), 'child': inner}),
        );
      }
      return child;
    }

    X? buildRow(List<({Node? node, int start, int span, String cellCross})> r, {bool tightRowH = false}) {
      if (r.length == 1 && r.single.span == cols) {
        return buildItem(
          r.single.node!,
          tightW: true,
          tightH: tightRowH,
          alignJustify: true,
          crossAlignInStretchedRow: tightRowH && !options.referenceOnly ? r.single.cellCross : null,
          cross: r.single.cellCross,
        );
      }
      final rowHasStickyOrScroll = r.length > 1 && r.any((cell) => cell.node != null && _hasStickyOrScroll(cell.node!));
      final allSameCross = r.every((cell) => cell.cellCross == r.first.cellCross);
      var effectiveRowCross = rowHasStickyOrScroll
          ? 'CrossAxisAlignment.start'
          : (allSameCross ? r.first.cellCross : 'CrossAxisAlignment.stretch');
      if (effectiveRowCross == 'CrossAxisAlignment.stretch' &&
          allSameCross &&
          r.every((cell) {
            final c = cell.node;
            if (c == null) return true;
            final ch = _bb(c, 'height', horizontal: false);
            return (ch != null && ch.isFixed) ||
                (c.tag == 'svg' && ch == null && _svgAttrSize(c, attrsOnly: true).$2 != null) ||
                _standsAtOwnDepth(c);
          })) {
        effectiveRowCross = 'CrossAxisAlignment.start';
      }
      final rowStretch = effectiveRowCross == 'CrossAxisAlignment.stretch';
      // N equal tracks and the gaps between them are N parts of the row and one
      // gap more: a cell over tracks s to e starts s parts in and ends a gap
      // short of e. So `Expanded` cells of those parts, each padded by what of
      // that one gap lies before and after it, are as wide as the grid's.
      final gapInCells =
          partsGap &&
          colGapPx > 0 &&
          r.any((cell) => cell.span > 1) &&
          !(r.every((cell) => cell.span == r.first.span) && r.length * r.first.span == cols);

      // Compute simplified integer flex weights for `fr` cells in this row.
      final flexes = <int>[];
      var usedCols = 0;
      for (final cell in r) {
        usedCols = cell.start + cell.span;
        if (tracks[cell.start].kind == 'fr') {
          var sum = 0.0;
          for (var j = cell.start; j < cell.start + cell.span; j++) {
            sum += tracks[j].val;
          }
          flexes.add((sum * 100).round());
        }
      }
      // Trailing empty cells in a partial final row (e.g. 5 items in a 3-col grid).
      final trailing = <({String kind, double val, bool minZero})>[];
      for (var j = usedCols; j < cols; j++) {
        trailing.add(tracks[j]);
        if (tracks[j].kind == 'fr') flexes.add((tracks[j].val * 100).round());
      }
      final gapFlex = (gapWeight * 100).round();
      final g = flexes.isEmpty ? 1 : [...flexes, if (gapFlex > 0) gapFlex].reduce(_gcd);

      final rowChildren = <X>[];
      void gapBefore() {
        if (gapFlex == 0 || rowChildren.isEmpty) return;
        rowChildren.add(Call('Spacer', named: {'flex': gapFlex ~/ g == 1 ? null : Lit('${gapFlex ~/ g}')}));
      }

      var frIdx = 0;
      for (final cell in r) {
        gapBefore();
        final c = cell.node;
        final tr = tracks[cell.start];
        if (c == null) {
          if (tr.kind == 'fr') {
            final f = flexes[frIdx++] ~/ g;
            rowChildren.add(
              Call('Expanded', named: {'flex': f == 1 ? null : Lit('$f'), 'child': Call('SizedBox.shrink')}),
            );
          } else if (tr.kind == 'px') {
            rowChildren.add(Call('SizedBox', named: {'width': nx(tr.val)}));
          } else {
            rowChildren.add(Call('SizedBox.shrink'));
          }
          continue;
        }
        final cellAlign = rowStretch ? cell.cellCross : null;
        if (tr.kind == 'fr') {
          final f = flexes[frIdx++] ~/ g;
          double? shareW;
          final availW = _gridMinAvailW(n);
          var fixedPx = colGapPx * (cols - 1);
          var totalFr = gapWeight * (cols - 1);
          for (final t0 in tracks) {
            if (t0.kind == 'px') {
              fixedPx += t0.val;
            } else if (t0.kind == 'fr') {
              totalFr += t0.val;
            }
          }
          if (totalFr > 0 && availW > 0) {
            final endCol = math.min(cols, cell.start + cell.span);
            var spanFr = 0.0, spanPx = 0.0;
            for (var j = cell.start; j < endCol; j++) {
              if (tracks[j].kind == 'fr') spanFr += tracks[j].val;
              if (tracks[j].kind == 'px') spanPx += tracks[j].val;
            }
            shareW = spanPx +
                math.max(0.0, availW - fixedPx) * (spanFr / totalFr) +
                colGapPx * math.max(0, endCol - cell.start - 1);
          }
          _plainExpandedNodes.add(c);
          if (left case final room? when totalTrackFr > 0) {
            final part = flexes[frIdx - 1] / 100 / totalTrackFr, gaps = colGapPx * (cell.span - 1);
            _RowFit._stockSlots[c] = (
              now: room.now * part + gaps,
              large: room.large * part + gaps,
              read: room.read * part + gaps,
            );
          }
          _RowFit._leastSlots[c] = leasts;
          X child;
          try {
            child = buildItem(
              c,
              tightW: true,
              tightH: rowStretch,
              alignJustify: true,
              crossAlignInStretchedRow: cellAlign,
              cross: effectiveRowCross,
              cellShareW: shareW,
            );
          } finally {
            _plainExpandedNodes.remove(c);
            _RowFit._stockSlots[c] = null;
            _RowFit._leastSlots[c] = null;
          }
          if (gapInCells) {
            final endCol = math.min(cols, cell.start + cell.span);
            final part = Edges(
              math.max(0.0, colGapPx * cell.start / cols),
              0,
              math.max(0.0, colGapPx * (1 - endCol / cols)),
              0,
            );
            if (!part.isZero) child = Emitter._wrapInsideSticky(child, (inner) => _pad(part, inner));
          }
          rowChildren.add(Call('Expanded', named: {'flex': f == 1 ? null : Lit('$f'), 'child': child}));
        } else if (tr.kind == 'px') {
          _plainExpandedNodes.add(c);
          if (!options.referenceOnly) _RowFit._stockSlots[c] = (now: tr.val, large: tr.val, read: tr.val);
          X child;
          try {
            child = buildItem(
              c,
              tightW: true,
              tightH: rowStretch,
              alignJustify: true,
              crossAlignInStretchedRow: cellAlign,
              cross: effectiveRowCross,
            );
          } finally {
            _plainExpandedNodes.remove(c);
            _RowFit._stockSlots[c] = null;
          }
          child = Emitter._wrapInsideSticky(child, (inner) => Call('SizedBox', named: {'width': nx(tr.val), 'child': inner}));
          rowChildren.add(child);
        } else {
          // `auto` track: size to item's intrinsic width.
          final natural = !options.referenceOnly && _naturalSlotNodes.add(c);
          X child;
          try {
            child = buildItem(
              c,
              tightW: false,
              tightH: rowStretch,
              alignJustify: false,
              crossAlignInStretchedRow: cellAlign,
              cross: effectiveRowCross,
            );
          } finally {
            if (natural) _naturalSlotNodes.remove(c);
          }
          final w = _bb(c, 'width', horizontal: true);
          if (!(w != null && w.isFixed) && !_contentWide(child)) {
            child = Emitter._wrapInsideSticky(child, (inner) => Call('IntrinsicWidth', named: {'child': inner}));
          }
          if (unproven && !_wholeAtLeast(child)) return no('unknown-room');
          rowChildren.add(child);
        }
      }
      for (final tr in trailing) {
        gapBefore();
        if (tr.kind == 'fr') {
          final f = flexes[frIdx++] ~/ g;
          rowChildren.add(
            Call('Expanded', named: {'flex': f == 1 ? null : Lit('$f'), 'child': Call('SizedBox.shrink')}),
          );
        } else if (tr.kind == 'px') {
          rowChildren.add(Call('SizedBox', named: {'width': nx(tr.val)}));
        }
      }

      if (rowStretch &&
          (rowChildren.length > 1 || (!options.referenceOnly && _heldInside(n) == null)) &&
          !tightRowH &&
          rowChildren.any((c) => _Sizing._hasLayoutBuilderForIntrinsic(c))) {
        return no('built-by-constraints');
      }
      X row = Call(
        'Row',
        named: {
          'mainAxisSize': display == 'inline-grid' && !hasFr && !fixedOwnW ? const Lit('MainAxisSize.min') : null,
          'mainAxisAlignment': effectiveRowMainAlign == 'MainAxisAlignment.start' ? null : Lit(effectiveRowMainAlign),
          'crossAxisAlignment': effectiveRowCross == 'CrossAxisAlignment.center' ? null : Lit(effectiveRowCross),
          'spacing': gapInCells ? null : colGapX,
          'children': ListX(rowChildren),
        },
      );
      // One item alone is stretched too: to a height with no end, where nothing
      // holds the grid to one.
      if (rowStretch && !tightRowH && (rowChildren.length > 1 || (!options.referenceOnly && _heldInside(n) == null))) {
        row = Call('IntrinsicHeight', named: {'child': row});
      }
      // CSS Grid §11.1 / CSS Overflow: a single-row fixed-height grid whose
      // non-stretched cells can wrap taller than the fixed height protrudes
      // smoothly instead of causing Flutter RenderFlex bottom overflow stripes.
      if (rows.length == 1 && !rowStretch && (options.referenceOnly || !deeper || rowsShare)) {
        final high = _bb(n, 'height', horizontal: false);
        if (high != null && high.isPx) {
          final crossRoomH = math.max(0.0, high.px - (_padding(n) + _border(n)).v);
          bool cellMayOverflowV(Node c) {
            final ch = _bb(c, 'height', horizontal: false);
            if (ch != null && ch.isPx) {
              return ch.px + _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom') > crossRoomH + 0.01;
            }
            if (c.tag == 'svg') {
              final sh = _svgSize(c).$2;
              return sh + (_padding(c) + _border(c)).v > crossRoomH + 0.01;
            }
            final th = _textHigh(c);
            final wide = options.referenceOnly
                ? null
                : cellWidthEst(r.firstWhere((cell) => identical(cell.node, c))) -
                      _pxOf(c, 'margin-left') -
                      _pxOf(c, 'margin-right');
            if (th != null &&
                (_unbreakable(c) ||
                    _oneLine(
                      c,
                      Emitter._textOf(c).trim(),
                      wide: wide == null ? null : wide - (_padding(c) + _border(c)).h,
                    )) &&
                th + _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom') <= crossRoomH + 0.01) {
              return false;
            }
            if (!_unbreakable(c) && (c.elementKids.length >= 2 || Emitter._textOf(c).trim().length > 20)) {
              return true;
            }
            final estH = wide == null ? _estColumnItemHeight(c) : _estColumnItemHeight(c, availW: math.max(_leastWide, wide));
            return estH == null || estH + _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom') > crossRoomH + 0.01;
          }
          final mayOverflowV = r.any((cell) {
            final c = cell.node;
            if (c == null) return false;
            return cellMayOverflowV(c) || _larger(() => cellMayOverflowV(c));
          });
          if (mayOverflowV) {
            final vAl = switch (effectiveRowCross) {
              'CrossAxisAlignment.center' => 'centerLeft',
              'CrossAxisAlignment.end' => 'bottomLeft',
              _ => 'topLeft',
            };
            row = Call(
              'OverflowBox',
              named: {
                'alignment': Lit('Alignment.$vAl'),
                'minHeight': nx(crossRoomH),
                'maxHeight': const Lit('double.infinity'),
                'fit': const Lit('.deferToChild'),
                'child': row,
              },
            );
          }
        }
      }
      return row;
    }

    if (rows.length == 1) {
      final explicitSinglePx = explicitRowTracks != null && explicitRowTracks.single.kind == 'px'
          ? explicitRowTracks.single.val
          : null;
      final builtSingle = buildRow(rows.single, tightRowH: explicitSinglePx != null);
      if (builtSingle == null) {
        _plainGridNodes.remove(n);
        return null;
      }
      stats.plainFlows++;
      var single = builtSingle;
      if (explicitSinglePx != null) {
        single = Call('SizedBox', named: {'height': nx(explicitSinglePx), 'child': single});
      }
      // A row that takes nothing of what the grid is deeper than it is placed
      // in that by `align-content` (css-grid-1 10.5).
      if (options.referenceOnly ? colMainAlign != 'MainAxisAlignment.start' && !_contentTall(n, grid: true) : deeper && !rowsShare) {
        return Call(
          'Column',
          named: {
            'mainAxisAlignment': colMainAlign == 'MainAxisAlignment.start' ? null : Lit(colMainAlign),
            'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
            'children': ListX([single]),
          },
        );
      }
      if (boxH != null &&
          boxH.isPx &&
          explicitSinglePx == null &&
          rowCross != 'CrossAxisAlignment.stretch' &&
          !items.any((it) => (parseLen(it.node['height'])?.share ?? 0) > 0)) {
        final singleRoomH = boxH.px - (_padding(n) + _border(n)).v;
        var mayExceedH = false;
        for (final it in items) {
          final c = it.node;
          if ((parseLen(c['margin-top'])?.px ?? 0) < 0 || (parseLen(c['margin-bottom'])?.px ?? 0) < 0) {
            mayExceedH = true;
            break;
          }
          final ch = _bb(c, 'height', horizontal: false);
          if (ch != null && ch.isPx) {
            if (ch.px + _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom') > singleRoomH + 0.01) {
              mayExceedH = true;
              break;
            }
            continue;
          }
          final estH = _estColumnItemHeight(c);
          if (estH == null || estH + _pxOf(c, 'margin-top') + _pxOf(c, 'margin-bottom') > singleRoomH + 0.01) {
            mayExceedH = true;
            break;
          }
        }
        if (mayExceedH) {
          // CSS Grid §11.5: an `auto` row track expands from the grid's block
          // start (`topLeft`) to `max(roomH, maxChildH)` under `align-content:
          // normal/stretch` (or `maxChildH` under `start`), then `align-items`
          // aligns every item inside that row track.
          final stretchesTrack = ac == null || ac == 'normal' || ac == 'stretch';
          single = Call(
            'OverflowBox',
            named: {
              'alignment': const Lit('Alignment.topLeft'),
              'minHeight': stretchesTrack ? nx(math.max(0.0, singleRoomH)) : const Lit('0'),
              'maxHeight': const Lit('double.infinity'),
              'fit': const Lit('.deferToChild'),
              'child': single,
            },
          );
        }
      }
      // An `auto` row is as deep as what is in it, also past the height the
      // grid is held to (css-grid-1 11.5), and its cells with it. One of a least
      // of nothing is as deep as the grid, and what is in it stands out of it.
      final givesWay = explicitRowTracks?.single.minZero ?? rawRows.startsWith('minmax(0');
      final heldH =
          options.referenceOnly || explicitSinglePx != null || givesWay || rowCross != 'CrossAxisAlignment.stretch'
          ? null
          : roomH ?? _heldInside(n);
      if (heldH != null) {
        bool fits() {
          final e = estRowHeight(rows.single);
          return e != null && e.$1 <= heldH + (e.$2 ? 0.01 : -4.0);
        }

        if (!fits() || !_larger(fits)) {
          // A `Row` stretches its cells in a height that has an end.
          if (single is Call && single.name == 'Row' && single.named['crossAxisAlignment']?.render(true) == 'CrossAxisAlignment.stretch') {
            if (_Sizing._hasLayoutBuilderForIntrinsic(single)) {
              _plainGridNodes.remove(n);
              return no('built-by-constraints');
            }
            single = Call('IntrinsicHeight', named: {'child': single});
          }
          single = _Flow._standsPast(single);
        }
      }
      return single;
    }
    final rowFrFlexes = explicitRowTracks == null
        ? const <int>[]
        : [
            for (final tr in explicitRowTracks)
              if (tr.kind == 'fr') (tr.val * 100).round(),
          ];
    final rowFrGcd = rowFrFlexes.isEmpty ? 1 : rowFrFlexes.reduce(_gcd);
    final builtRows = <X>[];
    for (final (idx, r) in rows.indexed) {
      final tr = explicitRowTracks?[idx];
      final tightR = expandUniformRows || (tr != null && (tr.kind == 'px' || tr.kind == 'fr'));
      final built = buildRow(r, tightRowH: tightR);
      if (built == null) {
        _plainGridNodes.remove(n);
        return null;
      }
      if (expandUniformRows) {
        builtRows.add(Call('Expanded', named: {'child': built}));
      } else if (tr != null && tr.kind == 'px') {
        builtRows.add(Call('SizedBox', named: {'height': nx(tr.val), 'child': built}));
      } else if (tr != null && tr.kind == 'fr') {
        final f = (tr.val * 100).round() ~/ rowFrGcd;
        builtRows.add(Call('Expanded', named: {'flex': f == 1 ? null : Lit('$f'), 'child': built}));
      } else {
        builtRows.add(built);
      }
    }
    stats.plainFlows++;
    final hasExpandedRow = expandUniformRows || hasExplicitRowFr;
    return Call(
      'Column',
      named: {
        'mainAxisSize': display == 'inline-grid' && !hasExpandedRow && !fixedOwnW ? const Lit('MainAxisSize.min') : null,
        'mainAxisAlignment': colMainAlign == 'MainAxisAlignment.start' || hasExpandedRow ? null : Lit(colMainAlign),
        'crossAxisAlignment': Lit(display == 'inline-grid' && !hasFr && !fixedOwnW ? 'CrossAxisAlignment.start' : 'CrossAxisAlignment.stretch'),
        'spacing': rowGapX,
        'children': ListX(builtRows),
      },
    );
  }

  static final _autoRepeatRe = RegExp(
    r'^repeat\(\s*(auto-fit|auto-fill)\s*,\s*minmax\(\s*(?:min\(\s*(?:100%\s*,\s*(\d+(?:\.\d+)?)px|(\d+(?:\.\d+)?)px\s*,\s*100%)\s*\)|(\d+(?:\.\d+)?)px)\s*,\s*1fr\s*\)\s*\)$',
  );

  /// Responsive `repeat(auto-fit | auto-fill, minmax(Mpx, 1fr))` CSS Grid
  /// lowered to a stock Flutter `LayoutBuilder` computing exact column count
  /// `max(1, floor((maxWidth + gap) / (M + gap)))` (capped to `items.length`
  /// for `auto-fit`, padded with `Spacer()` on partial rows).
  X? _autoFitGrid(Node n) {
    X? no(String why) {
      _gridWhy[n] = 'auto-fit: $why';
      return null;
    }

    if (options.referenceOnly) return null;
    if (_display(n) != 'grid') return null;
    if ((n['grid-template-areas'] ?? 'none') != 'none') return null;
    final rawRows = (n['grid-template-rows'] ?? 'none').trim();
    if ((rawRows != 'none' && rawRows != 'auto') || (n['grid-auto-rows'] ?? 'auto').trim() != 'auto') return null;
    final flow = (n['grid-auto-flow'] ?? 'row').trim();
    if (!flow.startsWith('row') && flow != 'dense') return null;
    final gtc = _resolveCh(n, (n['grid-template-columns'] ?? 'none').trim()).trim();
    final m = _autoRepeatRe.firstMatch(gtc);
    if (m == null) return null;
    final isAutoFit = m[1] == 'auto-fit';
    final hasMin100 = m[2] != null || m[3] != null;
    final minPx = double.tryParse(m[2] ?? m[3] ?? m[4] ?? '');
    if (minPx == null || minPx <= 0) return no('percentage-tracks');
    if ((_absAt[n] ?? const []).any(
      (a) =>
          (a['grid-column-start'] ?? 'auto') != 'auto' ||
          (a['grid-column-end'] ?? 'auto') != 'auto' ||
          (a['grid-row-start'] ?? 'auto') != 'auto' ||
          (a['grid-row-end'] ?? 'auto') != 'auto',
    )) {
      return no('positioned-in-area');
    }
    if (_rtl(n) || _baselineAsked(n) || _childShares(n)) return no(_rtl(n) ? 'right-to-left' : (_baselineAsked(n) ? 'baseline-asked' : 'percentage-spacing'));
    if (!_contentTall(n, grid: true)) return no('held-height');
    // As many rows as the width makes share what it is deeper than them.
    if (_deeperThanRows(n) && _rowsShare(n, null)) return no('rows-share-the-height');
    if (!_widthFromAbove(n, forLayout: true)) return no('content-width');
    if (_hasIntrinsicMeasuringAncestor(n) || _hasMaxIntrinsicAncestor(n) || _hasIntrinsicWidthAncestor(n)) return no('measured-by-ancestor');
    final selfW = _bb(n, 'width', horizontal: true);
    if (selfW != null && selfW.isPx && !hasMin100 && minPx > selfW.px - (_padding(n) + _border(n)).h + 0.5) {
      return no('cells-past-room');
    }
    final jc = n['justify-content'];
    if (jc != null && !const {'normal', 'stretch', 'start', 'flex-start', 'left'}.contains(jc)) return no('unsupported-alignment');
    final ac = n['align-content'];
    if (ac != null && !const {'normal', 'stretch', 'start', 'flex-start'}.contains(ac)) return no('unsupported-alignment');
    final ji = n['justify-items'];
    if (ji != null &&
        !const {'normal', 'stretch', 'legacy', 'start', 'flex-start', 'center', 'end', 'flex-end'}.contains(ji)) {
      return no('unsupported-alignment');
    }
    final ai = n['align-items'];
    final rowCross = switch (ai ?? 'stretch') {
      'normal' || 'stretch' => 'CrossAxisAlignment.stretch',
      'start' || 'flex-start' || 'top' => 'CrossAxisAlignment.start',
      'center' => 'CrossAxisAlignment.center',
      'end' || 'flex-end' || 'bottom' => 'CrossAxisAlignment.end',
      _ => null,
    };
    if (rowCross == null) return no('unsupported-alignment');
    final colGapLen = parseLen(n['column-gap']);
    if (colGapLen != null && colGapLen.keyword == null && !colGapLen.isPx) return no('percentage-gap');
    final colGapPx = colGapLen?.px ?? 0.0;
    final (rowGapX, rowGapShare) = _gridGap(n, n['row-gap']);
    if (rowGapShare != null) return no('percentage-gap');

    final items = <Node>[];
    String? uniformCross;
    for (final k in _inFlow(n)) {
      if (k is Run) {
        if (k.text.trim().isNotEmpty) return no('text-run-item');
        continue;
      }
      final c = k as Node;
      if (_inClosedDetails(c) || c['position'] == 'sticky') return no('sticky-item');
      for (final p in const ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end']) {
        if ((c[p] ?? 'auto').trim() != 'auto') return no('placed-on-lines');
      }
      for (final side in const ['left', 'top', 'right', 'bottom']) {
        final ml = parseLen(c['margin-$side']);
        if (ml != null && (ml.keyword == 'auto' || ml.share != null || ml.px < 0)) return no('auto-or-negative-margin');
      }
      final aself = c['align-self'];
      final cellCross = switch (aself == null || aself == 'auto' ? (ai ?? 'stretch') : aself) {
        'normal' || 'stretch' => 'CrossAxisAlignment.stretch',
        'start' || 'flex-start' || 'top' => 'CrossAxisAlignment.start',
        'center' => 'CrossAxisAlignment.center',
        'end' || 'flex-end' || 'bottom' => 'CrossAxisAlignment.end',
        _ => null,
      };
      if (cellCross == null) return no('unsupported-alignment');
      if (uniformCross != null && uniformCross != cellCross) return no('mixed-cross-alignment');
      uniformCross = cellCross;
      final w = parseLen(c['width']);
      if (w != null && w.share != null && !_isFullWidthShare(c)) return no('percentage-size');
      items.add(c);
    }
    if (items.length < 2) return no('one-item');
    if (!hasMin100 && items.length < 3) return no('one-item');
    var maxPaintLevel = -0x7fffffff;
    for (final c in items) {
      final lvl = _paintLevel(c);
      if (lvl < maxPaintLevel) return no('paint-order');
      maxPaintLevel = lvl;
    }

    var effectiveCross = uniformCross ?? rowCross;
    if (effectiveCross == 'CrossAxisAlignment.stretch') {
      final allFixedH = items.every((c) {
        final ch = _bb(c, 'height', horizontal: false);
        return (ch != null && ch.isFixed) ||
            (c.tag == 'svg' && ch == null && _svgAttrSize(c, attrsOnly: true).$2 != null) ||
            _standsAtOwnDepth(c);
      });
      if (allFixedH) {
        effectiveCross = 'CrossAxisAlignment.start';
      } else if (_rowRestsAt([for (final c in items) (c, effectiveCross)]) case final rest?) {
        effectiveCross = rest;
      } else if (items.any((c) => _hasStickyOrScroll(c) || _hasNarrowConstrainedText(c, lines: _Lines.held))) {
        return no('max-width-text-in-intrinsic-height');
      }
    }
    final rowStretch = effectiveCross == 'CrossAxisAlignment.stretch';

    _plainGridNodes.add(n);
    final builtItems = <X>[];
    try {
      for (final c in items) {
        final cw = _bb(c, 'width', horizontal: true);
        final cMaxW = _bb(c, 'max-width', horizontal: true);
        final hasShareMaxW = cMaxW != null && cMaxW.keyword == null && cMaxW.share != null && !cMaxW.viewport;
        final hasBoundedMaxW = (cMaxW != null && cMaxW.isFixed) || hasShareMaxW;
        final statedW =
            (cw != null && cw.isFixed) || (c.tag == 'svg' && cw == null && _svgAttrSize(c, attrsOnly: true).$1 != null);
        final js = c['justify-self'];
        final ownJ = (js == null || js == 'auto') ? (ji ?? 'stretch') : js;
        final explicitJustify = ownJ != 'stretch' && ownJ != 'normal' && ownJ != 'legacy';
        final needsJustifyAlign = explicitJustify || statedW || hasBoundedMaxW;
        _plainExpandedNodes.add(c);
        X child;
        try {
          child = _box(
            c,
            Ctx(
              Parent.row,
              tightW: !needsJustifyAlign,
              tightH: false,
              fillW: hasBoundedMaxW && !statedW && !explicitJustify,
            ),
          );
        } finally {
          _plainExpandedNodes.remove(c);
        }
        if (needsJustifyAlign) {
          final hAlign = !explicitJustify
              ? 'Left'
              : switch (ownJ) {
                  'center' => 'Center',
                  'end' || 'flex-end' || 'right' => 'Right',
                  _ => 'Left',
                };
          final align = hAlign == 'Center' ? 'Alignment.topCenter' : 'Alignment.top$hAlign';
          if (!statedW && !hasBoundedMaxW && !_contentWide(child)) {
            child = Call('IntrinsicWidth', named: {'child': child});
          }
          if (rowStretch && _stretchedInRow(c, n) && _restsAt(c) == null && !_takesDepth(child)) {
            child = Call('SizedBox', named: {'height': const Lit('double.infinity'), 'child': child});
          }
          child = Call('Align', named: {'alignment': Lit(align), 'child': child});
        }
        final mEdges = _marginEdges(c);
        if (!mEdges.isZero) {
          child = Call('Padding', named: {'padding': _insets(mEdges, prop: 'margin', of: c), 'child': child});
        }
        if (rowStretch && (_Flex._linesHeld(child) || _Sizing._hasLayoutBuilderForIntrinsic(child))) {
          _plainGridNodes.remove(n);
          return no('built-by-constraints');
        }
        builtItems.add(child);
      }
    } catch (_) {
      _plainGridNodes.remove(n);
      rethrow;
    }

    stats.plainFlows++;
    final denom = fmt(minPx + colGapPx);
    final rawCols = colGapPx == 0 ? '(w / $denom).floor()' : '((w + ${fmt(colGapPx)}) / $denom).floor()';
    final colsExpr = isAutoFit
        ? 'w.isFinite ? math.max(1, math.min(list.length, $rawCols)) : list.length'
        : 'w.isFinite ? math.max(1, $rawCols) : list.length';
    final rowGapArg = rowGapX == null ? '' : 'spacing: ${rowGapX.render(false)}, ';
    final colGapArg = colGapPx == 0 ? '' : 'spacing: ${nx(colGapPx).render(false)}, ';
    final rowCrossArg = effectiveCross == 'CrossAxisAlignment.center' ? '' : 'crossAxisAlignment: $effectiveCross, ';
    final rowExpr =
        'Row($rowCrossArg${colGapArg}children: [for (var j = 0; j < cols; j++) i + j < list.length ? Expanded(child: list[i + j]) : const Spacer()])';
    final wrappedRow = rowStretch ? 'IntrinsicHeight(child: $rowExpr)' : rowExpr;
    // A single column is the items down it, but not where they fill the depth of
    // their row: a column has none to give them, so each keeps a row of its own.
    final oneColumn = rowStretch
        ? ''
        : 'if (cols == 1) { return Column(${rowGapArg}crossAxisAlignment: CrossAxisAlignment.stretch, children: list); } ';
    final iife =
        '((List items) { '
        'final list = items.cast<Widget>().toList(); '
        'final w = box.maxWidth; '
        'final cols = $colsExpr; '
        '$oneColumn'
        'return Column(${rowGapArg}crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < list.length; i += cols) $wrappedRow]); '
        '})';
    return Call(
      'LayoutBuilder',
      named: {
        'builder': Fn('context, box', Call(iife, pos: [ListX(builtItems)], ctorConst: false)),
      },
      ctorConst: false,
    );
  }

  /// The grid's own min-size, as its content box's, along each axis where
  /// its template repeats `auto-fill` or `auto-fit` and its size and
  /// max-size are `auto`: the repeat comes as FEW times as meet it
  /// (css-grid-1 7.2.3.2). Its `min-width`, or a `min-height` carried
  /// through `aspect-ratio` (css-sizing-4 5.2): an inline grid of
  /// `repeat(auto-fill, 50px)` at `min-height: 60px; aspect-ratio: 1` is
  /// two columns, 100 square, where it was read as one in a box held to 60.
  /// Px only.
  (double?, double?) _repeatFloors(Node n) {
    final auto = RegExp(r'repeat\(\s*auto-fi(ll|t)\b');
    bool open(String size, String max) {
      final s = parseLen(n[size]), m = n[max];
      return (s == null || s.keyword == 'auto') && (m == null || m == 'none');
    }

    double? px(String p, bool h) {
      final l = _bb(n, p, horizontal: h);
      return l != null && l.isPx && l.px > 0 ? l.px : null;
    }

    final pad = _padding(n), bor = _border(n);
    final frameW = pad.l + pad.r + bor.l + bor.r, frameH = pad.t + pad.b + bor.t + bor.b;
    double? content(double? v, double frame) => v == null || v - frame <= 0 ? null : v - frame;
    double? w, h;
    if (auto.hasMatch(n['grid-template-columns'] ?? '') && open('width', 'max-width')) {
      var lo = px('min-width', true);
      // Through the ratio only where it is of a box with no frame, as
      // [_ratioBounds] reads it, and the height is `auto` too.
      final ratio = Emitter._aspectRatio(n['aspect-ratio'])?.$2;
      if (lo == null && ratio != null && ratio > 0 && frameW == 0 && frameH == 0 && open('height', 'max-height')) {
        lo = _ratioBounds(n, ratio).$1;
      }
      w = content(lo, frameW);
    }
    if (auto.hasMatch(n['grid-template-rows'] ?? '') && open('height', 'max-height')) {
      h = content(px('min-height', false), frameH);
    }
    return (w, h);
  }

  /// Where a grid item paints among its siblings (CSS 2.1 Appendix E; a
  /// grid item's z-index applies though it is not positioned, css-grid-1
  /// 9.5): under the items in the flow at a negative z-index, with them at
  /// 0, and over them from 1 -- positioned and at `z-index` auto or 0 at 1,
  /// in tree order, and a positive z-index one higher.
  int _paintLevel(Node c) {
    final stated = int.tryParse(c['z-index'] ?? '');
    if (!_isPositioned(c) && stated == null) return 0;
    final z = stated ?? 0;
    return z < 0 ? z : z + 1;
  }

  /// Whether Tracks has the containing block of [a], an absolutely
  /// positioned box of the grid [n]. Where [a] names no line, that block's
  /// edge is [n]'s padding edge (css-grid-1 9.1), out past Tracks' own edge
  /// by the padding [pad]: an inset in px moves by it ([_trackCell]), but a
  /// percentage along that axis is of the larger block (and a percentage
  /// margin or padding is of its width), and an inset that is a percentage
  /// and a length at once (`calc(50% + 4px)`) is no one inset a TrackCell
  /// takes. Nor is a padding that is a percentage or reads the viewport one
  /// number to move by. Such a box stays in [n]'s Stack, which has the
  /// padding box.
  bool _areaInTracks(Node n, Node a, Edges pad, Map<String, (int, int, int, int)> areas) {
    bool share(Node m, String p) {
      final l = parseLen(m[p]);
      return l != null && l.keyword == null && (l.share ?? 0) != 0;
    }

    const sides = ['left', 'right', 'top', 'bottom'];
    if (pad.x != null || sides.any((s) => share(n, 'padding-$s'))) return false;
    for (final s in sides) {
      final l = parseLen(a[s]);
      if (l != null && l.keyword == null && l.share != null && l.px != 0 && _calcInset(n, a, s, areas) == null) {
        return false;
      }
    }
    final (column, columnEnd, _) = _placement(
      a['grid-column-start'],
      a['grid-column-end'],
      areas,
      true,
      n['grid-template-columns'],
      positioned: true,
    );
    final (row, rowEnd, _) = _placement(
      a['grid-row-start'],
      a['grid-row-end'],
      areas,
      false,
      n['grid-template-rows'],
      positioned: true,
    );
    // CSS Grid §9.1 / CSS 2.1 §10.3.7: an out-of-flow grid child with no
    // explicit grid lines and all-auto insets sits at its static position
    // inside the grid's content box (offset by `pad`), whereas `Tracks`
    // anchors auto-line positioned cells at the grid's padding edge.
    if (column == null &&
        columnEnd == null &&
        row == null &&
        rowEnd == null &&
        !pad.isZero &&
        sides.every((s) => (a[s] ?? 'auto') == 'auto')) {
      return false;
    }
    final wider = (column == null && pad.l != 0) || (columnEnd == null && pad.r != 0);
    final taller = (row == null && pad.t != 0) || (rowEnd == null && pad.b != 0);
    const across = [
      'width', 'min-width', 'max-width', 'left', 'right', 'margin-left', 'margin-right', 'margin-top', //
      'margin-bottom', 'padding-left', 'padding-right', 'padding-top', 'padding-bottom',
    ];
    const down = ['height', 'min-height', 'max-height', 'top', 'bottom'];
    return !(wider && across.any((p) => share(a, p))) && !(taller && down.any((p) => share(a, p)));
  }

  /// An inset of [a], an absolutely positioned box of the grid [n], that is
  /// a share and a length at once (`calc(50% - 18px)`), in px: where [a]
  /// names no line along its axis its containing block is [n]'s padding box
  /// (css-grid-1 9.1), whose size is known where [n] states it in px and
  /// nothing sizes it otherwise. Null where it is not so.
  double? _calcInset(Node n, Node a, String side, Map<String, (int, int, int, int)> areas) {
    final l = parseLen(a[side]);
    if (l == null || l.keyword != null || l.share == null || l.px == 0 || l.viewport) return null;
    final across = side == 'left' || side == 'right';
    final (start, end, _) = across
        ? _placement(a['grid-column-start'], a['grid-column-end'], areas, true, n['grid-template-columns'])
        : _placement(a['grid-row-start'], a['grid-row-end'], areas, false, n['grid-template-rows']);
    if (start != null || end != null) return null;
    final dim = across ? 'width' : 'height';
    final size = _bb(n, dim, horizontal: across);
    if (size == null || !size.isPx) return null;
    for (final bound in ['min-$dim', 'max-$dim']) {
      final b = parseLen(n[bound]);
      if (b != null && b.keyword == null && !b.isZero) return null;
    }
    // A flex item's size along its line is the flex base size, grown or shrunk.
    final p = n.parent;
    if (p != null && (_display(p) == 'flex' || _display(p) == 'inline-flex')) {
      final row = !(p['flex-direction'] ?? 'row').startsWith('column');
      final basis = parseLen(n['flex-basis']);
      final flexes =
          (_num(n['flex-grow']) ?? 0) != 0 || (_num(n['flex-shrink']) ?? 1) != 0 || (basis != null && !basis.isAuto);
      if (row == across && flexes) return null;
    }
    final b = _border(n);
    return l.share! * (size.px - (across ? b.l + b.r : b.t + b.b)) + l.px;
  }

  /// One grid item: where it is placed and how it sits in its area.
  ///
  /// [positionedIn] makes it an absolutely positioned box of the grid, the
  /// grid's padding: a line it does not name is the grid's PADDING edge
  /// (css-grid-1 9.1), where Tracks has its own edge, inside that padding.
  X _trackCell(Node c, Map<String, (int, int, int, int)> areas, {required Node grid, Edges? positionedIn}) {
    final (column, columnEnd, columnSpan) = _placement(
      c['grid-column-start'],
      c['grid-column-end'],
      areas,
      true,
      grid['grid-template-columns'],
      positioned: positionedIn != null,
    );
    final (row, rowEnd, rowSpan) = _placement(
      c['grid-row-start'],
      c['grid-row-end'],
      areas,
      false,
      grid['grid-template-rows'],
      positioned: positionedIn != null,
    );
    final positioned = positionedIn != null;
    final atHeight = !positioned && _childRatioReadsHeight(c);
    // Its insets, inward from the area; a side with no line is out at the padding edge.
    final insets = <String, X?>{};
    if (positioned) {
      // Tracks resolves missing and out-of-range lines after implicit
      // tracks exist, against the grid container's padding box.
      for (final side in const ['left', 'right', 'top', 'bottom']) {
        final l = parseLen(c[side]);
        if (l == null || l.keyword != null) continue;
        if (l.share == null) {
          insets[side] = nx(l.px);
        } else if (l.px == 0) {
          insets['${side}Fraction'] = nx(l.share!);
        } else if (_calcInset(grid, c, side, areas) case final at?) {
          insets[side] = nx(at);
        }
      }
    }
    var sw = _bb(c, 'width', horizontal: true), sh = _bb(c, 'height', horizontal: false);
    var minW = _bb(c, 'min-width', horizontal: true), maxW = _bb(c, 'max-width', horizontal: true);
    var minH = _bb(c, 'min-height', horizontal: false), maxH = _bb(c, 'max-height', horizontal: false);
    if (sw == null) {
      if (_bbBounded(c, 'width', horizontal: true) case final bw?) {
        sw = bw.preferred;
        if (bw.min != null && (minW == null || (minW.isPx && bw.min!.isPx && bw.min!.px > minW.px))) minW = bw.min;
        if (bw.max != null && (maxW == null || (maxW.isPx && bw.max!.isPx && bw.max!.px < maxW.px))) maxW = bw.max;
      }
    }
    if (sh == null) {
      if (_bbBounded(c, 'height', horizontal: false) case final bh?) {
        sh = bh.preferred;
        if (bh.min != null && (minH == null || (minH.isPx && bh.min!.isPx && bh.min!.px > minH.px))) minH = bh.min;
        if (bh.max != null && (maxH == null || (maxH.isPx && bh.max!.isPx && bh.max!.px < maxH.px))) maxH = bh.max;
      }
    }
    Len? margin(String s) => parseLen(c['margin-$s']);
    final ml = margin('left'), mt = margin('top'), mr = margin('right'), mb = margin('bottom');
    double mpx(Len? l) => l == null || l.keyword != null ? 0 : l.px;
    final marginE = Edges(mpx(ml), mpx(mt), mpx(mr), mpx(mb));
    final autoM = [ml, mt, mr, mb].map((l) => l?.isAuto ?? false).toList();
    X? px1(Len? l) => l != null && l.isFixed
        ? _lenX(l)
        : (l != null && l.keyword == null && l.share != null && !l.viewport && l.px != 0 ? nx(l.px) : null);
    X? share(Len? l) => l != null && l.keyword == null && l.share != null && !l.viewport ? nx(l.share!) : null;
    if (c.tag == 'svg') {
      final (aw, ah) = _svgAttrSize(c, attrsOnly: true);
      if (c['width'] == null) sw ??= aw == null ? null : Len(aw);
      if (c['height'] == null) sh ??= ah == null ? null : Len(ah);
    }
    return Call(
      'TrackCell',
      named: {
        'compressible': _compressible(c) ? const Lit('true') : null,
        'column': column == null ? null : Lit('$column'),
        'columnEnd': columnEnd == null ? null : Lit('$columnEnd'),
        'columnSpan': columnSpan == 1 ? null : Lit('$columnSpan'),
        'row': row == null ? null : Lit('$row'),
        'rowEnd': rowEnd == null ? null : Lit('$rowEnd'),
        'rowSpan': rowSpan == 1 ? null : Lit('$rowSpan'),
        'align': _keywordSized(c, 'height', 'align') || _keepsDepthIn(c, grid)
            ? const Lit('CellAlign.start')
            : _cellAlign(c['align-self']),
        'justify': _keywordSized(c, 'width', 'justify') ? const Lit('CellAlign.start') : _gridJustify(c, grid),
        'margin': marginE.isZero ? null : _insets(marginE, prop: 'margin', of: c),
        'marginShare': _shares(c, 'margin').isZero ? null : _shareInsets(_shares(c, 'margin')),
        'autoMargin': autoM.any((a) => a)
            ? Call(
                'AutoEdges',
                named: {
                  'left': autoM[0] ? const Lit('true') : null,
                  'top': autoM[1] ? const Lit('true') : null,
                  'right': autoM[2] ? const Lit('true') : null,
                  'bottom': autoM[3] ? const Lit('true') : null,
                },
              )
            : null,
        'width': px1(sw),
        'widthFraction': share(sw),
        'atHeight': atHeight ? const Lit('true') : null,
        'room': _shares(c, 'padding').isZero ? null : const Lit('true'),
        'height': px1(sh),
        'heightFraction': share(sh),
        'minWidth': px1(minW),
        'minWidthFraction': share(minW),
        'maxWidth': px1(maxW),
        'maxWidthFraction': share(maxW),
        'minHeight': px1(minH) ?? (positioned ? null : _leastInFoldedRow(c, grid)),
        'maxHeight': px1(maxH),
        'clips': _isScrollContainer(c) ? const Lit('true') : null,
        'z': _paintLevel(c) == 0 ? null : Lit('${_paintLevel(c)}'),
        'positioned': positioned ? const Lit('true') : null,
        ...insets,
        // A stated ratio (css-sizing-4 4.1) leaves the item no auto size for
        // its area to stretch on both axes: a 50px-wide `aspect-ratio: 2` item
        // is 25 tall in a 100px row, not stretched to 100.
        'ratio': _statedRatio(c) == null || _ratioIgnored(c, width: sw, height: sh) ? null : nx(_statedRatio(c)!),
        'child': switch ((_shrinksInArea(c), _childOfCell(c))) {
          (true, final child) when options.referenceOnly || atHeight => _cssBox(
            Call('ShrinkWidth', named: {'atHeight': atHeight ? const Lit('true') : null, 'child': child}),
            atHeight && !options.referenceOnly ? 'fit-content-at-a-height' : _shrinkWhy(child, node: c),
          ),
          (true, final child) => _shrinkWidth(child, node: c, measured: true),
          (_, final child) => child,
        },
      },
    );
  }

  /// An in-flow child whose resolved percentage height transfers to its
  /// automatic inline size (CSS Sizing §4.1). The grid can supply the row
  /// height while measuring the item's intrinsic width.
  bool _childRatioReadsHeight(Node item) => _inFlow(item).whereType<Node>().any(
    (child) =>
        parseLen(child['height'])?.share != null && (child['width'] ?? 'auto') == 'auto' && _statedRatio(child) != null,
  );

  /// Self-relative inline alignment uses the item's direction (CSS Align §4.2).
  /// Tracks positions start/end in the grid's direction.
  Lit? _gridJustify(Node c, Node grid) {
    final own = c['justify-self'];
    final value = own == null || own == 'auto' ? grid['justify-items'] : own;
    final opposite = _rtl(c) != _rtl(grid);
    if (opposite && (value?.endsWith('self-start') ?? false)) {
      return _cellAlign(value!.replaceFirst('self-start', 'end'));
    }
    if (opposite && (value?.endsWith('self-end') ?? false)) {
      return _cellAlign(value!.replaceFirst('self-end', 'start'));
    }
    return _cellAlign(own);
  }

  /// Whether a grid item's size along an axis is a content keyword
  /// (`min-content`, `max-content`, `fit-content`) where its alignment would
  /// stretch it: a size that is not `auto` is not stretched (css-align-3
  /// 6.1, css-grid-1 11.3), and `normal` then behaves as `start`.
  bool _keywordSized(Node c, String prop, String axis) {
    final legendFit = prop == 'width' && _isRenderedLegend(c) && (c['width'] ?? 'auto') == 'auto';
    if (!legendFit && !const {'fit-content', '-webkit-fit-content', 'min-content', 'max-content'}.contains(c[prop])) {
      return false;
    }
    final own = c['$axis-self'];
    final a = own == null || own == 'auto' ? (_boxParent(c)?['$axis-items'] ?? 'normal') : own;
    return a == 'normal' || a == 'stretch';
  }

  /// A grid line pair as TrackCell's zero-based start, end (exclusive,
  /// negative from the end) and span.
  (int?, int?, int) _placement(
    String? s,
    String? e,
    Map<String, (int, int, int, int)> areas,
    bool col,
    String? template, {
    bool positioned = false,
  }) {
    int? start, end;
    var span = 1;
    (int, int)? area(String v) {
      final a = areas[v.trim()];
      if (a == null) return null;
      return col ? (a.$2, a.$4) : (a.$1, a.$3);
    }

    // The explicit line names of a nonrepeating track list. Repetitions
    // require the expanded line list (auto-repeat is layout-dependent).
    final names = <String, List<int>>{};
    if (template != null && template.contains('[') && !template.contains('repeat(')) {
      var index = 1, at = 0;
      for (final group in RegExp(r'\[([^\]]*)\]').allMatches(template)) {
        index += _topLevel(template.substring(at, group.start).trim()).length;
        for (final name in group[1]!.trim().split(RegExp(r'\s+')).toSet()) {
          names.putIfAbsent(name, () => []).add(index);
        }
        at = group.end;
      }
    }
    String resolveName(String? raw) {
      final value = (raw ?? 'auto').trim();
      if (value == 'auto' || value.startsWith('span ') || areas.containsKey(value)) return value;
      final words = value.split(RegExp(r'\s+'));
      final name = words.where((w) => int.tryParse(w) == null).singleOrNull;
      final lines = names[name];
      final occurrence = words.map(int.tryParse).nonNulls.firstOrNull ?? 1;
      final matches = lines ?? const <int>[];
      final index = occurrence < 0 ? matches.length + occurrence : occurrence - 1;
      if (index >= 0 && index < matches.length) return '${matches[index]}';
      // CSS Grid §§8.3.1, 8.3.3, 9.3. Search implicit lines for the
      // remaining name occurrences. Order the endpoints before an absent
      // line becomes an automatic edge in the out-of-flow layout.
      if (!positioned ||
          name == null ||
          (template ?? '').contains('repeat(') ||
          areas.containsKey(name.replaceFirst(RegExp(r'-(start|end)$'), ''))) {
        return value;
      }
      final tracks = (template ?? '').replaceAll(RegExp(r'\[[^\]]*\]'), ' ').trim();
      var explicit = tracks == 'none' ? 0 : _topLevel(tracks).length;
      for (final a in areas.values) {
        explicit = math.max(explicit, col ? a.$4 : a.$3);
      }
      final remaining = occurrence.abs() - matches.length;
      final line = explicit + 1 + remaining;
      return occurrence < 0 ? '${-line}' : '$line';
    }

    final sv = resolveName(s), ev = resolveName(e);
    if (sv.startsWith('span')) {
      span = int.tryParse(sv.substring(4).trim()) ?? 1;
    } else if (int.tryParse(sv) case final i?) {
      start = i > 0 ? i - 1 : (i < -1 ? i + 1 : null);
    } else if (sv != 'auto') {
      final a = area(sv.replaceAll(RegExp(r'-start$'), ''));
      if (a != null) {
        start = a.$1;
        if (ev == 'auto' || ev == sv) end = a.$2;
      } else {
        stats.gap('grid line name');
      }
    }
    if (ev.startsWith('span')) {
      span = int.tryParse(ev.substring(4).trim()) ?? 1;
    } else if (int.tryParse(ev) case final i?) {
      end = i > 0 ? i - 1 : i;
    } else if (ev != 'auto' && ev != sv) {
      final a = area(ev.replaceAll(RegExp(r'-end$'), ''));
      if (a != null) {
        end = a.$2;
      } else {
        stats.gap('grid line name');
      }
    }
    return (start, end, span);
  }

  /// grid-template-areas: each named area's first row, first column, row
  /// after it and column after it.
  Map<String, (int, int, int, int)> _areas(String? v) {
    if (v == null || v == 'none') return const {};
    final rows = RegExp(r'"([^"]*)"').allMatches(v).map((m) => m[1]!.trim().split(RegExp(r'\s+'))).toList();
    final out = <String, (int, int, int, int)>{};
    for (final (r, cells) in rows.indexed) {
      for (final (c, name) in cells.indexed) {
        if (name.startsWith('.')) continue;
        final a = out[name];
        out[name] = a == null
            ? (r, c, r + 1, c + 1)
            : (math.min(a.$1, r), math.min(a.$2, c), math.max(a.$3, r + 1), math.max(a.$4, c + 1));
      }
    }
    return out;
  }

  /// A track list (css-grid-1 7.2) as TrackSizes; null for none.
  List<X>? _trackList(Node n, String? v) {
    if (v == null || v == 'none') return null;
    final s = _resolveCh(n, v.replaceAll(RegExp(r'\[[^\]]*\]'), ' ')).trim();
    if (s.isEmpty || s == 'none') return null;
    final out = <X>[];
    for (final t in _topLevel(s)) {
      final x = _trackSize(t);
      if (x == null) {
        stats.gap('grid track ${t.split('(').first}');
        return null;
      }
      out.add(x);
    }
    return out;
  }

  /// [s] split at spaces outside parentheses.
  static List<String> _topLevel(String s) {
    final out = <String>[];
    var depth = 0, start = 0;
    for (var i = 0; i <= s.length; i++) {
      final ch = i < s.length ? s[i] : ' ';
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch == ' ' && depth == 0) {
        final t = s.substring(start, i).trim();
        if (t.isNotEmpty) out.add(t);
        start = i + 1;
      }
    }
    return out;
  }

  X? _trackSize(String t) {
    switch (t) {
      case 'auto':
        return const Lit('TrackSize.auto');
      case 'min-content':
        return const Lit('TrackSize.minContent');
      case 'max-content':
        return const Lit('TrackSize.maxContent');
    }
    final fr = RegExp(r'^(\d*\.?\d+)fr$').firstMatch(t);
    if (fr != null) return Call('TrackSize.flex', pos: [nx(double.parse(fr[1]!))]);
    String inner(String name) => t.substring(name.length + 1, t.length - 1);
    if (t.startsWith('minmax(') && t.endsWith(')')) {
      final args = splitCommas(inner('minmax'));
      if (args.length != 2) return null;
      final a = _trackSize(args[0].trim()), b = _trackSize(args[1].trim());
      return a == null || b == null ? null : Call('TrackSize.between', pos: [a, b]);
    }
    if (t.startsWith('min(') && t.endsWith(')')) {
      final args = splitCommas(inner('min'));
      if (args.length < 2) return null;
      final parts = [for (final a in args) _trackLengthSize(a.trim())];
      if (parts.any((p) => p == null)) return null;
      return parts.cast<X>().reduce((a, b) => Call('TrackSize.least', pos: [a, b]));
    }
    if (t.startsWith('max(') && t.endsWith(')')) {
      final args = splitCommas(inner('max'));
      if (args.length < 2) return null;
      final parts = [for (final a in args) _trackLengthSize(a.trim())];
      if (parts.any((p) => p == null)) return null;
      return parts.cast<X>().reduce((a, b) => Call('TrackSize.most', pos: [a, b]));
    }
    if (t.startsWith('clamp(') && t.endsWith(')')) {
      final args = splitCommas(inner('clamp'));
      if (args.length != 3) return null;
      final lo = _trackLengthSize(args[0].trim());
      final v = _trackLengthSize(args[1].trim());
      final hi = _trackLengthSize(args[2].trim());
      if (lo == null || v == null || hi == null) return null;
      return Call('TrackSize.clamp', pos: [lo, v, hi]);
    }
    if (t.startsWith('fit-content(') && t.endsWith(')')) {
      final l = parseLen(inner('fit-content'));
      if (l == null || l.keyword != null) return null;
      if (l.share == null) return Call('TrackSize.upTo', pos: [_nonNegLenX(l)]);
      return l.px == 0 && !l.viewport ? Call('TrackSize.upToFraction', pos: [nx(math.max(0.0, l.share!))]) : null;
    }
    if (t.startsWith('repeat(') && t.endsWith(')')) {
      final args = splitCommas(inner('repeat'));
      if (args.length != 2) return null;
      final inside = <X>[];
      for (final p in _topLevel(args[1].trim())) {
        final x = _trackSize(p);
        if (x == null) return null;
        inside.add(x);
      }
      final count = args[0].trim();
      if (count == 'auto-fill') return Call('TrackSize.fill', pos: [ListX(inside)]);
      if (count == 'auto-fit') return Call('TrackSize.fit', pos: [ListX(inside)]);
      final c = int.tryParse(count);
      return c == null ? null : Call('TrackSize.repeat', pos: [Lit('$c'), ListX(inside)]);
    }
    final l = parseLen(t);
    if (l == null || l.keyword != null) return null;
    if (l.isPx) return Call('TrackSize.fixed', pos: [nx(math.max(0.0, l.px))]);
    // Viewport units, a clamp() of them: a length where the widget is built.
    if (l.share == null) return Call('TrackSize.fixed', pos: [_nonNegLenX(l)]);
    if (l.viewport) return null;
    if (l.px == 0) return Call('TrackSize.fraction', pos: [nx(math.max(0.0, l.share!))]);
    return Call('TrackSize.affine', pos: [nx(l.px), nx(l.share!)]);
  }

  /// A `<length-percentage>` track breadth valid inside `TrackSize.least`,
  /// `TrackSize.most`, or `TrackSize.clamp` (css-grid-2 §7.2.1).
  X? _trackLengthSize(String t) {
    final s = _trackSize(t);
    if (s is! Call) return null;
    const ok = {
      'TrackSize.fixed',
      'TrackSize.fraction',
      'TrackSize.affine',
      'TrackSize.least',
      'TrackSize.most',
      'TrackSize.clamp',
    };
    return ok.contains(s.name) ? s : null;
  }

  /// A gap as an expression (px or viewport-reactive) and an optional share of the box.
  (X?, double?) _gridGap(Node n, String? v) {
    if (v == null || v == 'normal') return (null, null);
    final l = parseLen(_resolveCh(n, v));
    if (l == null || l.keyword != null) return (null, null);
    final share = l.share == null || l.share == 0 ? null : l.share;
    if (l.viewport && share == null) return (_lenX(l), null);
    return (l.px == 0 ? null : nx(l.px), share);
  }

  /// `safe` (css-align-3 4.3): an item that overflows its area is aligned
  /// to the start instead; `unsafe` is the keyword as it is.
  Lit? _cellAlign(String? v) => switch (v?.replaceAll('unsafe ', '').trim()) {
    'safe end' || 'safe flex-end' || 'safe self-end' || 'safe right' => const Lit('CellAlign.safeEnd'),
    'safe center' => const Lit('CellAlign.safeCenter'),
    final s? when s.startsWith('safe ') => _cellAlign(s.substring(5)),
    'start' || 'flex-start' || 'self-start' || 'left' => const Lit('CellAlign.start'),
    'end' || 'flex-end' || 'self-end' || 'right' => const Lit('CellAlign.end'),
    'center' => const Lit('CellAlign.center'),
    'baseline' || 'first baseline' => const Lit('CellAlign.baseline'),
    'stretch' => const Lit('CellAlign.stretch'),
    _ => null,
  };

  Lit? _trackContent(String? v) => switch (v?.replaceAll('unsafe ', '').trim()) {
    'safe end' || 'safe flex-end' || 'safe right' => const Lit('TrackContent.safeEnd'),
    'safe center' => const Lit('TrackContent.safeCenter'),
    final s? when s.startsWith('safe ') => _trackContent(s.substring(5)),
    'start' || 'flex-start' || 'left' => const Lit('TrackContent.start'),
    'end' || 'flex-end' || 'right' => const Lit('TrackContent.end'),
    'center' => const Lit('TrackContent.center'),
    'stretch' => const Lit('TrackContent.stretch'),
    'space-between' => const Lit('TrackContent.spaceBetween'),
    'space-around' => const Lit('TrackContent.spaceAround'),
    'space-evenly' => const Lit('TrackContent.spaceEvenly'),
    _ => null,
  };

  /// [v] with each \`ch\` as px: the advance of "0" in the element's face.
  String _resolveCh(Node n, String v) {
    if (!v.contains('ch')) return v;
    final t = n.text ?? _inheritedText(n);
    final size = px(t['font-size']) ?? 16;
    final face = _face(t);
    final adv = face == null ? null : glyphAdvance(face.file, 0x30);
    final ch = adv == null ? size / 2 : adv.$1 * size / adv.$2;
    return v.replaceAllMapped(RegExp(r'(-?\d*\.?\d+)ch\b'), (m) => '${double.parse(m[1]!) * ch}px');
  }

  /// Whether a grid item's stated ratio has no say (css-grid-1 6.6,
  /// css-align-3 6.1): each axis is stretched (`stretch` itself, not
  /// `normal`) or has a length of its own.
  bool _ratioIgnored(Node c, {required Len? width, required Len? height}) {
    final parent = _boxParent(c);
    String self(String own, String items) {
      final v = c[own];
      return v == null || v == 'auto' ? (parent?[items] ?? 'normal') : v;
    }

    bool definite(Len? l, {bool down = false}) {
      if (l == null || l.keyword != null) return false;
      if (l.share == null || !down) return true;
      // A share of the area's height is a length only where the rows have
      // one; an auto row is sized by its items (css-grid-1 6.5).
      final rows = (parent?['grid-template-rows'] ?? 'none').trim();
      return rows != 'none' && rows.split(RegExp(r'\s+')).every((t) => parseLen(t)?.isPx ?? false);
    }

    return (self('justify-self', 'justify-items') == 'stretch' || definite(width)) &&
        (self('align-self', 'align-items') == 'stretch' || definite(height, down: true));
  }
}
