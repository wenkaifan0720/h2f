part of '../emitter.dart';

/// Table lowering, collapsed border resolution, list markers, and ruby layout.
extension _TableAndRuby on Emitter {
  /// The resolved borders of a cell of a collapsed-border table, or of the
  /// table itself, on each edge, with the box each is from (whose colour
  /// and style it is drawn in). The table's are its outer cells' (CSS 2.1
  /// 17.6.2: half of them is in its box).
  (Edges, Map<String, (Node, String)>)? _collapsed(Node n) {
    if (_collapsedOf.containsKey(n)) return _collapsedOf[n];
    return _collapsedOf[n] = _resolveCollapsed(n);
  }

  (Edges, Map<String, (Node, String)>)? _resolveCollapsed(Node n) {
    final d = _display(n);
    final isTable = d == 'table' || d == 'inline-table';
    if (isTable ? n['border-collapse'] != 'collapse' : (n.id == null || !_collapsedCells.contains(n.id))) return null;
    Node? table;
    if (isTable) {
      table = n;
    } else {
      for (Node? p = n.parent; p != null && table == null; p = p.parent) {
        final pd = _display(p);
        if (pd == 'table' || pd == 'inline-table') table = p;
      }
    }
    if (table == null) return null;
    final rows = _tableRows(table);
    List<Node> cells(Node tr) => [
      for (final k in tr.kids)
        if (k is Node && _display(k) == 'table-cell') k,
    ];
    (double, Node?, String) pick(List<(Node?, String)> from) {
      var best = (0.0, null as Node?, '');
      for (final (b, side) in from) {
        if (b == null) continue;
        final w = _borderSide(b, side);
        if (w > best.$1) best = (w, b, side);
      }
      return best;
    }

    final src = <String, (Node, String)>{};
    double put(String side, (double, Node?, String) r) {
      if (r.$2 != null) src[side] = (r.$2!, r.$3);
      return r.$1;
    }

    if (isTable) {
      if (rows.isEmpty) return null;
      final first = cells(rows.first), last = cells(rows.last);
      final leftEdge = [
        for (final row in rows)
          if (cells(row) case [final c, ...]) c,
      ];
      final rightEdge = [
        for (final row in rows)
          if (cells(row) case [..., final c]) c,
      ];
      (double, Node?, String) widest(List<Node> cs, String side) {
        var best = (0.0, null as Node?, '');
        var allUniform = cs.isNotEmpty;
        double? firstW;
        int? firstColor;
        String? firstStyle;
        for (final c in cs) {
          final r = _collapsed(c);
          final w = r?.$1.side(side) ?? 0;
          final from = r?.$2[side];
          final col = from == null
              ? null
              : (_paintColorArgb(from.$1, from.$1['border-${from.$2}-color'] ?? 'currentcolor') ?? 0xFF000000);
          final st = from == null ? 'none' : (from.$1['border-${from.$2}-style'] ?? 'solid');
          if (firstW == null) {
            firstW = w;
            firstColor = col;
            firstStyle = st;
          } else if ((w - firstW).abs() > 0.01 || col != firstColor || st != firstStyle) {
            allUniform = false;
          }
          if (w > best.$1 && from != null) best = (w, from.$1, from.$2);
        }
        // Only supply a paint source for the table's outer half-border when
        // every cell along that edge shares the same border; otherwise reserve
        // the widest half-border width in layout without smearing one cell's
        // accent color down unrelated rows.
        return allUniform ? best : (best.$1, null, '');
      }

      final t = put('top', widest(first, 'top')), b = put('bottom', widest(last, 'bottom'));
      final l = put('left', widest(leftEdge, 'left'));
      final r = put('right', widest(rightEdge, 'right'));
      return (Edges(l, t, r, b), src);
    }
    final tr = n.parent!;
    final ri = rows.indexWhere((r) => identical(r, tr));
    final mine = cells(tr);
    final ci = mine.indexWhere((c) => identical(c, n));
    Node? at(int r, int c) {
      if (r < 0 || r >= rows.length) return null;
      final cs = cells(rows[r]);
      return c >= 0 && c < cs.length ? cs[c] : null;
    }

    Node? group(Node row) => identical(row.parent, table) ? null : row.parent;
    final g = group(tr);
    final firstInGroup = ri <= 0 || !identical(group(rows[ri - 1]), g);
    final lastInGroup = ri < 0 || ri + 1 >= rows.length || !identical(group(rows[ri + 1]), g);
    final up = ri > 0 ? rows[ri - 1] : null, down = ri >= 0 && ri + 1 < rows.length ? rows[ri + 1] : null;
    final t = put(
      'top',
      pick([
        (n, 'top'),
        (at(ri - 1, ci), 'bottom'),
        (tr, 'top'),
        (up, 'bottom'),
        if (firstInGroup) (g, 'top'),
        if (firstInGroup && up != null) (group(up), 'bottom'),
        if (ri == 0) (table, 'top'),
      ]),
    );
    final b = put(
      'bottom',
      pick([
        (n, 'bottom'),
        (at(ri + 1, ci), 'top'),
        (tr, 'bottom'),
        (down, 'top'),
        if (lastInGroup) (g, 'bottom'),
        if (lastInGroup && down != null) (group(down), 'top'),
        if (ri == rows.length - 1) (table, 'bottom'),
      ]),
    );
    final l = put(
      'left',
      pick([
        (n, 'left'),
        (ci > 0 ? mine[ci - 1] : null, 'right'),
        if (ci == 0) ...[(tr, 'left'), (g, 'left'), (table, 'left')],
      ]),
    );
    final r = put(
      'right',
      pick([
        (n, 'right'),
        (ci + 1 < mine.length ? mine[ci + 1] : null, 'left'),
        if (ci == mine.length - 1) ...[(tr, 'right'), (g, 'right'), (table, 'right')],
      ]),
    );
    return (Edges(l, t, r, b), src);
  }

  /// A table's rows in the order it lays them out: its header group's
  /// first, its footer group's last (CSS 2.1 17.2).
  List<Node> _tableRows(Node table) => _rowsOf.putIfAbsent(table, () => _orderRows(table));

  List<Node> _orderRows(Node table) {
    final parts = [
      for (final k in table.kids)
        if (k is Node && _display(k) != 'none') k,
    ];
    final head = parts.where((g) => _display(g) == 'table-header-group').take(1).toList();
    final foot = parts.where((g) => _display(g) == 'table-footer-group').take(1).toList();
    final ordered = [
      ...head,
      for (final g in parts)
        if (!head.contains(g) && !foot.contains(g)) g,
      ...foot,
    ];
    return [
      for (final g in ordered)
        if (_display(g) == 'table-row')
          g
        else
          for (final k in g.kids)
            if (k is Node && _display(k) == 'table-row') k,
    ];
  }

  /// CSS Ruby Layout 1: renders `<ruby>` base + `<rt>` annotation pairs inline
  /// with each `<rt>` stacked over (or under, for `ruby-position: under`) its
  /// base run, overlapping the base's half-leading on the annotation side
  /// (§4.2) and stretching `<rt>` across its base column, skipping `<rp>`.
  X? _ruby(Node n) {
    final pairs = <(List<Kid>, Node?)>[];
    var curBase = <Kid>[];
    for (final k in n.kids) {
      if (k is Node && _display(k) == 'none') continue;
      if (k is Node && (k.tag == 'rt' || _display(k) == 'ruby-text')) {
        pairs.add((curBase, k));
        curBase = <Kid>[];
      } else {
        curBase.add(k);
      }
    }
    if (curBase.isNotEmpty && curBase.any((k) => k is Node || (k as Run).text.trim().isNotEmpty)) {
      pairs.add((curBase, null));
    }
    if (pairs.isEmpty) return null;
    final under = (n['ruby-position'] ?? '').trim().contains('under');
    final rAlign = (n['ruby-align'] ?? 'space-around').trim();
    final centerRt = rAlign != 'start';
    final baseT = n.text ?? _inheritedText(n);
    final baseFs = px(baseT['font-size'] ?? '') ?? 16.0;
    final baseLh = _lineHeightPx(baseT);
    final (baseA, baseD, _, _) = _fontBox(baseT);
    // CSS Ruby §4.2 / Blink RubyColumn: `<rt>` sits above the base's em-box
    // top (`min(baseA, 0.88 * fs)`) for `ruby-position: over`, or below the
    // base's em-box bottom (`min(baseD, 0.12 * fs)`) for `ruby-position: under`,
    // and the line box grows only by the portion of `<rt>` extending past the
    // base's half-leading.
    final baseEmAscent = math.min(baseA, baseFs * 0.88);
    final baseEmDescent = math.min(baseD, baseFs * 0.12);
    final baseLineAscent = baseA + (baseLh - baseA - baseD) / 2;
    final baseLineDescent = baseD + (baseLh - baseA - baseD) / 2;
    final cells = <X>[];
    for (final (baseKids, rtNode) in pairs) {
      final hasBase = baseKids.any((k) => k is Node || (k as Run).text.trim().isNotEmpty);
      X? baseW;
      var extra = 0.0;
      if (hasBase) {
        if (rtNode != null) {
          final rtT = rtNode.text ?? baseT;
          final rtFs = px(rtT['font-size'] ?? '') ?? baseFs * 0.5;
          final rtLh = _lineHeightPx(rtT);
          final (rtA, rtD, _, _) = _fontBox(rtT);
          final rtContent = rtA + rtD;
          final rtEff =
              math.max(rtContent, rtLh) - math.max(0.0, (rtLh - rtFs) / 2) - math.max(0.0, (rtContent - rtLh) / 2);
          final targetH = math.max(
            baseLh,
            (under ? baseLineAscent + baseEmDescent : baseEmAscent + baseLineDescent) + rtEff,
          );
          extra = double.parse(math.max(0.0, targetH - baseLh).toStringAsFixed(2));
        }
        // Keep baseW at its full `baseLh` so its alphabetic baseline never
        // shifts relative to baseline-aligned siblings; `<rt>` overlaps baseW's
        // annotation-side half-leading via a `SizedBox(height: extra)` +
        // `OverflowBox` slot.
        final origBaseAlign = n.text?['text-align'];
        if (centerRt && rtNode != null && (origBaseAlign == null || origBaseAlign == 'start')) {
          n.text?['text-align'] = 'center';
        }
        baseW = _text(n, baseKids);
        if (centerRt && rtNode != null && (origBaseAlign == null || origBaseAlign == 'start')) {
          if (origBaseAlign == null) {
            n.text?.remove('text-align');
          } else {
            n.text?['text-align'] = origBaseAlign;
          }
        }
      }
      X? rtW;
      if (rtNode != null) {
        final origAlign = rtNode.text?['text-align'];
        if (centerRt && (origAlign == null || origAlign == 'start')) {
          rtNode.text?['text-align'] = 'center';
        }
        rtW = _box(rtNode, const Ctx(Parent.column));
        if (centerRt && (origAlign == null || origAlign == 'start')) {
          if (origAlign == null) {
            rtNode.text?.remove('text-align');
          } else {
            rtNode.text?['text-align'] = origAlign;
          }
        }
      }
      if (baseW != null && rtW != null) {
        final rtSlot = Call(
          'SizedBox',
          named: {
            'height': nx(extra),
            'child': Call(
              'OverflowBox',
              named: {
                'alignment': Lit(under ? 'Alignment.bottomCenter' : 'Alignment.topCenter'),
                'minHeight': const Lit('0'),
                'maxHeight': const Lit('double.infinity'),
                if (!options.referenceOnly) 'fit': const Lit('.deferToChild'),
                'child': rtW,
              },
            ),
          },
        );
        final colKids = under ? [baseW, rtSlot] : [rtSlot, baseW];
        cells.add(
          Call(
            'IntrinsicWidth',
            named: {
              'child': Call(
                'Column',
                named: {
                  'mainAxisSize': const Lit('MainAxisSize.min'),
                  'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                  'children': ListX(colKids),
                },
              ),
            },
          ),
        );
      } else if (baseW != null) {
        cells.add(baseW);
      } else if (rtW != null) {
        cells.add(rtW);
      }
    }
    if (cells.isEmpty) return null;
    final X inner = cells.length == 1
        ? cells.single
        : Call(
            'Row',
            named: {
              'mainAxisSize': const Lit('MainAxisSize.min'),
              'crossAxisAlignment': Lit(under ? 'CrossAxisAlignment.start' : 'CrossAxisAlignment.end'),
              'children': ListX(cells),
            },
          );
    if (under) return inner;
    // Align inline `<ruby>` on its base text's baseline (bottom child), not `<rt>`'s.
    _usesCssBox = true;
    return Call('LastBaseline', named: {'child': inner});
  }

  /// First-line baseline ascent of [n]'s in-flow content (for aligning an
  /// outside `::marker` pseudo-element, CSS Lists 3 §3.1).
  double? _firstLineAscent(Node n) {
    final ownT = n.text ?? _inheritedText(n);
    final ownLh = _lineHeightPx(ownT);
    final (oa, od, _, _) = _fontBox(ownT);
    final ownAscent = oa + (ownLh - oa - od) / 2;
    final kids = _inFlow(n);
    for (final k in kids) {
      if (k is Run) {
        if (k.text.trim().isEmpty) continue;
        return ownAscent;
      }
      final kn = k as Node;
      final kd = _display(kn);
      if (kd == 'none' || _isAbs(kn)) continue;
      if (_inlineLike(kn)) {
        final t = kn.text ?? ownT;
        final lh = _lineHeightPx(t);
        final (a, d, _, _) = _fontBox(t);
        // CSS 2.1 §10.8.1: every line box in `n` starts with `n`'s own strut.
        return math.max(ownAscent, a + (lh - a - d) / 2);
      }
      final pad = _padding(kn), bor = _border(kn);
      final inner = _firstLineAscent(kn);
      if (inner != null) return math.max(0.0, _vMargin(kn, 'top')) + pad.t + bor.t + inner;
    }
    return null;
  }

  /// Returns `(contentShiftDown, markerTopOffset)` to baseline-align an
  /// outside `::marker` with the first line of [li].
  (double, double) _outsideMarkerOffsets(Node li, Node mk) {
    // Painted symbol bullets (`disc`/`circle`/`square`/disclosure) center on
    // the first line without pushing list item content down.
    if (mk.markerSymbol != null) return (0, 0);
    final liT = li.text ?? _inheritedText(li);
    final liLh = _lineHeightPx(liT);
    final (la, ld, _, _) = _fontBox(liT);
    final liAscent = la + (liLh - la - ld) / 2;
    final mt = mk.text ?? liT;
    final mlh = _lineHeightPx(mt);
    final (ma, md, _, _) = _fontBox(mt);
    final markerAscent = ma + (mlh - ma - md) / 2;
    final firstAscent = _firstLineAscent(li);
    if (firstAscent == null) return (0, 0);
    // Only push list-item content down when the marker itself has a taller
    // ascent than both the list item's own strut and its first line.
    if (markerAscent > liAscent + 0.25 && markerAscent > firstAscent + 0.25) {
      return (markerAscent - firstAscent, 0);
    }
    return (0, math.max(0.0, firstAscent - markerAscent));
  }

  /// Builds the visual widget for a `::marker` pseudo-element (text counter,
  /// custom string, or painted `disc`/`circle`/`square`/disclosure symbol).
  X? _buildMarkerWidget(Node li, Node mk, {required bool outside}) {
    final mt = mk.text ?? li.text ?? _inheritedText(li);
    final fs = px(mt['font-size']) ?? 16.0;
    final lh = _lineHeightPx(mt);
    final col = _color(mt['color'] ?? 'rgb(0, 0, 0)');
    final sym = switch (li['list-style-type']) {
      final s? when const {'disc', 'circle', 'square', 'disclosure-open', 'disclosure-closed'}.contains(s) => s,
      _ => mk.markerSymbol,
    };
    X? widget;
    double outsideGap = 0;
    if (sym != null) {
      final symW = (fs * 0.45).roundToDouble().clamp(4.0, 14.0);
      final dot = (fs * 0.36).roundToDouble().clamp(4.0, 12.0);
      outsideGap = outside
          ? (fs * 0.65).roundToDouble().clamp(6.0, 16.0)
          : (fs * 0.35).roundToDouble().clamp(4.0, 10.0);
      final X shape = switch (sym) {
        'circle' => Call(
          'SizedBox',
          named: {
            'width': nx(dot),
            'height': nx(dot),
            'child': Call(
              'DecoratedBox',
              named: {
                'decoration': Call(
                  'BoxDecoration',
                  named: {
                    'shape': const Lit('BoxShape.circle'),
                    'border': Call(
                      'Border.fromBorderSide',
                      pos: [
                        Call('BorderSide', named: {'color': col, 'width': const Lit('1')}),
                      ],
                    ),
                  },
                ),
              },
            ),
          },
        ),
        'square' => Call(
          'SizedBox',
          named: {
            'width': nx(dot),
            'height': nx(dot),
            'child': Call('ColoredBox', named: {'color': col}),
          },
        ),
        'disclosure-open' || 'disclosure-closed' => Call(
          'Text',
          pos: [Lit(str(sym == 'disclosure-open' ? '▾' : '▸'))],
          named: {
            'softWrap': const Lit('false'),
            'style': Call(
              'TextStyle',
              named: {
                'color': col,
                'fontSize': nx(double.parse((fs * 0.75).toStringAsFixed(2))),
                'height': const Lit('1'),
              },
            ),
          },
        ),
        _ => Call(
          'SizedBox',
          named: {
            'width': nx(dot),
            'height': nx(dot),
            'child': Call(
              'DecoratedBox',
              named: {
                'decoration': Call('BoxDecoration', named: {'color': col, 'shape': const Lit('BoxShape.circle')}),
              },
            ),
          },
        ),
      };
      widget = Call(
        'SizedBox',
        named: {
          'key': options.keys && mk.id != null ? Call('Key', pos: [Lit(str(mk.id!))]) : null,
          'width': nx(symW),
          'height': nx(double.parse(lh.toStringAsFixed(2))),
          'child': Call('Center', named: {'child': shape}),
        },
      );
    } else {
      final buf = StringBuffer();
      for (final k in mk.kids) {
        if (k is Run) buf.write(k.text);
      }
      final text = buf.toString();
      if (text.isEmpty) return null;
      final emoji = _Text._emoji.hasMatch(text);
      widget = Call(
        'Text',
        pos: [Lit.string(text)],
        named: {
          'key': options.keys && mk.id != null ? Call('Key', pos: [Lit(str(mk.id!))]) : null,
          'softWrap': const Lit('false'),
          'overflow': const Lit('TextOverflow.visible'),
          'style': _textStyle(mt, emoji: emoji, node: mk),
        },
      );
    }
    if (outsideGap > 0) {
      final rtl = _rtl(li);
      widget = Call(
        'Padding',
        named: {
          'padding': Call('EdgeInsets.only', named: {rtl ? 'left' : 'right': nx(outsideGap)}),
          'child': widget,
        },
      );
    }
    return widget;
  }

  /// Wraps a list item's border box with its outside `::marker` anchored to
  /// its inline-start edge without affecting the list item's width.
  X _wrapOutsideMarker(Node li, Node mk, X child, {required double topOffset}) {
    final markerW = _buildMarkerWidget(li, mk, outside: true);
    if (markerW == null) return child;
    final rtl = _rtl(li);
    return Call(
      'Stack',
      named: {
        'clipBehavior': const Lit('Clip.none'),
        'fit': const Lit('StackFit.passthrough'),
        'children': ListX([
          child,
          Call(
            'Positioned',
            named: {
              rtl ? 'right' : 'left': const Lit('0'),
              'top': nx(double.parse(topOffset.toStringAsFixed(2))),
              'child': Call(
                'SizedBox',
                named: {
                  'width': const Lit('0'),
                  'height': const Lit('0'),
                  'child': Call(
                    'OverflowBox',
                    named: {
                      'alignment': Lit(rtl ? 'Alignment.topLeft' : 'Alignment.topRight'),
                      'minWidth': const Lit('0'),
                      'maxWidth': const Lit('double.infinity'),
                      'minHeight': const Lit('0'),
                      'maxHeight': const Lit('double.infinity'),
                      'child': markerW,
                    },
                  ),
                },
              ),
            },
          ),
        ]),
      },
    );
  }

  static final _tableWhy = Expando<String>('why a table is a TableBox');

  /// [_tableWhy] as another width band has it, by the element of every band.
  static final _tableBandWhy = Expando<String>('why a table is a TableBox in a band');

  X _table(Node n, {bool tightW = false}) {
    _plainSpillTables.remove(n);
    final trackTableConsistency =
        n.id != null && (_hasStatefulTableControl(n) || page.bands.length >= 2);
    final forcedTable = trackTableConsistency && _forceTableBoxIds.contains(n.id);
    _tableWhy[n] = null;
    if (!options.referenceOnly && !forcedTable) {
      if (_plainTable(n, tightW: tightW) case final plain?) {
        _plainTables.add(n);
        if (trackTableConsistency) _notePlainTable(n.id!);
        return plain;
      }
    }
    if (trackTableConsistency) _noteTableBox(n.id!);
    final why = forcedTable ? _acrossBands(_tableBandWhy, n) : _tableWhy[n] ?? 'reference-path';
    if (!forcedTable) _tableBandWhy[_origin[n.id] ?? n] = why;
    _usesCssBox = true;
    final kids = <X>[];
    final above = <X>[], below = <X>[];
    var row = 0;
    final parts = [
      for (final k in n.kids)
        if (k is Node && _display(k) != 'none') k,
    ];
    final head = parts.where((g) => _display(g) == 'table-header-group').take(1).toList();
    final foot = parts.where((g) => _display(g) == 'table-footer-group').take(1).toList();
    final ordered = [
      ...head,
      for (final g in parts)
        if (!head.contains(g) && !foot.contains(g)) g,
      ...foot,
    ];
    final collapse = n['border-collapse'] == 'collapse';
    final gaps = collapse ? const <String>[] : splitSpaces(n['border-spacing'] ?? '0px');
    final sx = gaps.isEmpty ? 0.0 : (px(gaps[0]) ?? 0), sy = gaps.length > 1 ? (px(gaps[1]) ?? 0) : sx;
    X? band(Node b, {bool over = false}) {
      final bg = _isHidden(b) ? null : b['background-color'];
      final fill = (!over && bg != null && bg != 'transparent' && bg != 'rgba(0, 0, 0, 0)')
          ? Call('ColoredBox', named: {'color': _color(bg)})
          : null;
      final abs = [
        for (final a in _absAt[b] ?? const <Node>[])
          if (!_placedByParent(a) && a['position'] != 'fixed' && (over ? _z(a) > 0 : _z(a) <= 0)) a,
      ];
      if (abs.isEmpty) return fill;
      final sorted = [...abs]
        ..sort((a, b) {
          final z = _z(a).compareTo(_z(b));
          return z != 0 ? z : _orderOf(a).compareTo(_orderOf(b));
        });
      return Call(
        'Stack',
        named: {
          'clipBehavior': const Lit('Clip.none'),
          'fit': const Lit('StackFit.expand'),
          'children': ListX([fill ?? Call('SizedBox.expand'), for (final a in sorted) _positioned(a, b)]),
        },
      );
    }

    final tableW = parseLen(n['width']);
    final hasDefiniteTableW = tableW != null && tableW.keyword == null && (tableW.isFixed || (tableW.share ?? 0) > 0);
    final fixedLayout = n['table-layout'] == 'fixed' && hasDefiniteTableW;
    final (:slots, :columns) = _tableGrid(ordered, fixed: fixedLayout);
    final oneLine = options.referenceOnly || fixedLayout ? const <Node>{} : _keptOnOneLine(slots, sx);

    void addRow(Node tr) {
      final h = _bb(tr, 'height', horizontal: false);
      double? rowFloor = h != null && h.isPx && h.px > 0 ? h.px : null;
      // CSS 2.1 §17.5.3: a single-row table cell's stated px `height` /
      // `min-height` acts as a minimum height floor on the row while its
      // content still vertically aligns (`top`/`middle`/`bottom`/`baseline`)
      // inside the final row height via `TableShift`. Hoist the floor onto
      // `TableBand.height` so `TableSlot` measures the cell's natural content
      // height instead of clamping `shift` to 0.
      final hoistedCells = <Node>[];
      for (final td in tr.kids) {
        if (td is! Node || slots[td]?.rows != 1) continue;
        if ((td['max-height'] ?? 'none') != 'none') continue;
        final ch = _bb(td, 'height', horizontal: false);
        final cmin = _bb(td, 'min-height', horizontal: false);
        final okH = ch == null || ch.isPx;
        final okMin = cmin == null || cmin.isPx;
        if (!okH || !okMin) continue;
        final floorPx = math.max(ch?.px ?? 0.0, cmin?.px ?? 0.0);
        if (floorPx > 0) {
          rowFloor = rowFloor == null ? floorPx : math.max(rowFloor, floorPx);
          hoistedCells.add(td);
        }
      }
      kids.add(
        Call(
          'TableBand',
          named: {
            'key': _key(tr),
            'row': row == 0 ? null : Lit('$row'),
            'rows': const Lit('1'),
            'height': rowFloor != null ? nx(rowFloor) : null,
            'child': band(tr),
          },
        ),
      );
      _hoistedTableCellHeight.addAll(hoistedCells);
      try {
        for (final td in tr.kids) {
          if (td is! Node) continue;
          final slot = slots[td];
          if (slot == null) continue;
          final cell = _box(td, const Ctx(Parent.root));
          final emitColW = !(fixedLayout && row > 0);
          final w = emitColW ? _bb(td, 'width', horizontal: true) : null;
          final align = switch (td['vertical-align'] ?? 'middle') {
            'top' => 'TableAlign.top',
            'middle' => 'TableAlign.middle',
            'bottom' => 'TableAlign.bottom',
            _ => null,
          };
          kids.add(
            Call(
              'TableSlot',
              named: {
                'row': Lit('$row'),
                'column': Lit('${slot.column}'),
                'rowSpan': slot.rows == 1 ? null : Lit('${slot.rows}'),
                'colSpan': slot.columns == 1 ? null : Lit('${slot.columns}'),
                'align': align == null ? null : Lit(align),
                'width': w != null && w.isPx && w.px > 0
                    ? nx(w.px + (_borderBox(td) ? 0 : (_padding(td) + _border(td)).h))
                    : null,
                'widthFactor': w != null && w.share != null && w.px == 0 ? nx(w.share!) : null,
                'child': oneLine.contains(td) && !_unmeasured(cell) ? Call('IntrinsicWidth', named: {'child': cell}) : cell,
              },
            )..sourceNode = td,
          );
        }
      } finally {
        _hoistedTableCellHeight.removeAll(hoistedCells);
      }
      if (band(tr, over: true) case final overlay?) {
        kids.add(
          Call('TableBand', named: {'row': row == 0 ? null : Lit('$row'), 'rows': const Lit('1'), 'child': overlay}),
        );
      }
      row++;
    }

    final colBands = <X>[];
    for (final c in columns) {
      final w = c.sized ? _bb(c.node, 'width', horizontal: true) : null;
      final wPx = w != null && w.isPx && w.px > 0 ? nx(w.px) : null;
      final wShare = w != null && w.share != null && w.px == 0 && w.share! > 0 ? nx(w.share!) : null;
      colBands.add(
        Call(
          'TableBand',
          named: {
            'key': _key(c.node),
            'column': c.at == 0 ? null : Lit('${c.at}'),
            'columns': Lit('${c.columns}'),
            'width': c.columns == 1 ? wPx : null,
            'widthFactor': c.columns == 1 ? wShare : null,
            'child': band(c.node),
          },
        ),
      );
      if (c.columns > 1 && (wPx != null || wShare != null)) {
        for (var at = c.at; at < c.at + c.columns; at++) {
          colBands.add(
            Call(
              'TableBand',
              named: {
                'column': at == 0 ? null : Lit('$at'),
                'columns': const Lit('1'),
                'width': wPx,
                'widthFactor': wShare,
              },
            ),
          );
        }
      }
    }

    for (var idx = 0; idx < ordered.length; idx++) {
      final g = ordered[idx];
      if (_isAbs(g)) {
        // CSS 2.1 §10.3.7 / §10.6.4: an absolutely positioned table child (e.g.
        // `<caption class="sr-only">`) with all-auto insets sits at its static
        // position at the table's start edge without occupying table height.
        if (g['position'] == 'absolute' &&
            (g['top'] ?? 'auto') == 'auto' &&
            (g['bottom'] ?? 'auto') == 'auto' &&
            (g['left'] ?? 'auto') == 'auto' &&
            (g['right'] ?? 'auto') == 'auto') {
          ((g['caption-side'] ?? 'top') == 'bottom' ? below : above).add(_staticBox(g));
        }
        continue;
      }
      switch (_display(g)) {
        case 'table-row':
          final run = <Node>[g];
          while (idx + 1 < ordered.length && !_isAbs(ordered[idx + 1]) && _display(ordered[idx + 1]) == 'table-row') {
            run.add(ordered[++idx]);
          }
          run.forEach(addRow);
        case 'table-caption':
          var cap = _box(g, const Ctx(Parent.root));
          final capM = _marginEdges(g);
          if (!capM.isZero) {
            cap = Call(
              'Padding',
              named: {
                'padding': _insets(capM, prop: 'margin', of: g),
                'child': cap,
              },
            );
          }
          ((g['caption-side'] ?? 'top') == 'bottom' ? below : above).add(cap);
        case 'table-column-group' || 'table-column':
          break;
        case 'table-header-group' || 'table-row-group' || 'table-footer-group':
          final at = kids.length, start = row;
          final groupRows = [
            for (final tr in g.kids)
              if (tr is Node && _display(tr) == 'table-row') tr,
          ];
          groupRows.forEach(addRow);
          kids.insert(
            at,
            Call(
              'TableBand',
              named: {
                'key': _key(g),
                'row': start == 0 ? null : Lit('$start'),
                'rows': Lit('${row - start}'),
                'child': band(g),
              },
            ),
          );
          if (band(g, over: true) case final overlay?) {
            kids.add(
              Call(
                'TableBand',
                named: {'row': start == 0 ? null : Lit('$start'), 'rows': Lit('${row - start}'), 'child': overlay},
              ),
            );
          }
        default:
          stats.gap('${_display(g)} in a table');
      }
    }
    if (colBands.isNotEmpty) kids.insertAll(0, colBands);
    final table = _cssBox(
      Call(
        'TableBox',
        named: {
          'spacing': sx == 0 && sy == 0 ? null : Call('Size', pos: [nx(sx), nx(sy)]),
          'fixed': fixedLayout ? const Lit('true') : null,
          'children': ListX(kids),
        },
      ),
      why,
    );
    if (above.isEmpty && below.isEmpty) return table;
    return Call(
      'TableCaptions',
      named: {
        'above': above.isEmpty ? null : ListX(above),
        'below': below.isEmpty ? null : ListX(below),
        'table': table,
      },
      // css_box joins the lists in its constructor.
      ctorConst: false,
    );
  }

  /// Where each cell of a table of these [parts] stands, and its `<col>`s and
  /// their groups, in the columns that are laid out ([laidColumns]): all that
  /// a cell or a `<col>` spans where the layout is [fixed], which shares its
  /// width by their number, and otherwise those a cell starts in or a `<col>`
  /// gives a width. A `<col>` over none of them is left out.
  ({Map<Node, _TableSlotAt> slots, List<_TableColumnsAt> columns}) _tableGrid(List<Node> parts, {required bool fixed}) {
    final slots = _cellSlots(parts), columns = _columnParts(parts);
    final ends = [for (final s in slots.values) s.column + s.columns, for (final c in columns) c.at + c.columns];
    final laid = laidColumns({for (final s in slots.values) s.column}, [
      if (fixed)
        (at: 0, columns: ends.fold(0, math.max))
      else
        for (final c in columns)
          if (c.sized && _bb(c.node, 'width', horizontal: true)?.isAuto == false) (at: c.at, columns: c.columns),
    ]);
    // How many of the columns laid out come before [column].
    int before(int column) {
      var low = 0, high = laid.length;
      while (low < high) {
        final mid = (low + high) >> 1;
        laid[mid] < column ? low = mid + 1 : high = mid;
      }
      return low;
    }

    return (
      slots: Map.identity()
        ..addAll({
          for (final MapEntry(key: td, value: s) in slots.entries)
            td: (
              group: s.group,
              column: before(s.column),
              columns: before(s.column + s.columns) - before(s.column),
              rows: s.rows,
            ),
        }),
      columns: [
        for (final c in columns)
          if ((before(c.at), before(c.at + c.columns)) case (final from, final to) when from < to)
            (node: c.node, at: from, columns: to - from, sized: c.sized),
      ],
    );
  }

  /// The `<col>`s among the [parts] of a table and their groups, each group
  /// ahead of its own, by the columns they are over (HTML 4.9.12.1).
  List<_TableColumnsAt> _columnParts(List<Node> parts) {
    final out = <_TableColumnsAt>[];
    var at = 0;
    void column(Node c) {
      final columns = tableSpan(c.attrs['span'], mostColumnSpan);
      out.add((node: c, at: at, columns: columns, sized: true));
      at += columns;
    }

    for (final g in parts) {
      if (_isAbs(g)) continue;
      if (_display(g) == 'table-column') column(g);
      if (_display(g) != 'table-column-group') continue;
      final cols = [
        for (final c in g.kids)
          if (c is Node && _display(c) == 'table-column') c,
      ];
      if (cols.isEmpty) {
        column(g);
        continue;
      }
      final start = at, index = out.length;
      cols.forEach(column);
      out.insert(index, (node: g, at: start, columns: at - start, sized: false));
    }
    return out;
  }

  /// Where each cell of a table of these [parts] stands, and how many columns
  /// and rows it is over: after what the cells of the rows above it hold, and
  /// in no more rows than its group has left (HTML 4.9.12.1).
  Map<Node, _TableSlotAt> _cellSlots(List<Node> parts) {
    final slots = Map<Node, _TableSlotAt>.identity();
    // The runs of columns that cells of the rows above hold, from the first,
    // each until the row it is free in.
    var held = <({int from, int to, int until})>[];
    var row = 0;
    void place(Node group, List<Node> rows) {
      for (final (i, tr) in rows.indexed) {
        held.removeWhere((h) => h.until <= row);
        final holds = <({int from, int to, int until})>[];
        var column = 0, next = 0;
        for (final td in tr.kids) {
          if (td is! Node || _display(td) == 'none') continue;
          for (; next < held.length && held[next].from <= column; next++) {
            column = math.max(column, held[next].to);
          }
          final columns = tableSpan(td.attrs['colspan'], mostColumnSpan), left = rows.length - i;
          final over = math.min(left, tableSpan(td.attrs['rowspan'], mostRowSpan, zero: left));
          if (over > 1) holds.add((from: column, to: column + columns, until: row + over));
          slots[td] = (group: group, column: column, columns: columns, rows: over);
          column += columns;
        }
        if (holds.isNotEmpty) {
          final runs = [...held, ...holds]..sort((a, b) => a.from.compareTo(b.from));
          held = [];
          for (final h in runs) {
            final last = held.lastOrNull;
            if (last != null && last.until == h.until && h.from <= last.to) {
              held.last = (from: last.from, to: math.max(last.to, h.to), until: h.until);
            } else {
              held.add(h);
            }
          }
        }
        row++;
      }
    }

    bool isRow(Kid k) => k is Node && _display(k) == 'table-row';
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (_isAbs(part)) continue;
      if (isRow(part)) {
        final run = parts.skip(i).takeWhile((k) => !_isAbs(k) && isRow(k)).toList();
        place(part, run);
        i += run.length - 1;
      } else if (const {'table-header-group', 'table-row-group', 'table-footer-group'}.contains(_display(part))) {
        place(part, part.kids.where(isRow).cast<Node>().toList());
      }
    }
    return slots;
  }

  /// The cells of one column that have to be kept on one line, in a table with
  /// [gap] px between its columns, for `TableBox` to make their columns as wide
  /// as CSS does under a cell of several.
  ///
  /// CSS widens those columns for it up to where each has its own text on one
  /// line, and then by how wide that is ([spannedColumns]). `TableBox` widens
  /// each by its longest word instead, which leaves a column of short words too
  /// little for its phrases and gives one of long words more than it can fill.
  Set<Node> _keptOnOneLine(Map<Node, _TableSlotAt> slots, double gap) {
    if (slots.values.every((s) => s.columns == 1)) return const {};
    final count = slots.values.fold(0, (a, s) => math.max(a, s.column + s.columns));
    final columns = List<TableColumnAsk?>.filled(count, (min: 0, max: 0, stated: null));
    final asks = Map<Node, double>.identity();
    final spans = <TableSpanAsk>[];
    for (final MapEntry(key: td, value: slot) in slots.entries) {
      final (wide, least, exact) = _cellAsks(td);
      final max = wide == null ? null : (exact ? wide : wide * 1.04 + 1), min = math.min(least ?? wide ?? 0.0, wide ?? 0.0);
      if (slot.columns > 1) {
        final between = gap * (slot.columns - 1);
        if (wide != null) spans.add((at: slot.column, columns: slot.columns, min: min - between, max: wide - between));
        continue;
      }
      final to = columns[slot.column], stated = _bb(td, 'width', horizontal: true);
      if (max != null) asks[td] = max;
      columns[slot.column] = to == null || max == null || (stated?.share ?? 0) != 0
          ? null
          : (
              min: math.max(to.min, min),
              max: math.max(to.max, max),
              stated: stated == null || !stated.isPx || stated.px <= 0 ? to.stated : math.max(to.stated ?? 0, stated.px),
            );
    }
    // A cell over a column of unknown width says nothing of the others.
    spans.removeWhere((s) => columns.getRange(s.at, s.at + s.columns).contains(null));
    if (spans.isEmpty) return const {};
    final known = [for (final c in columns) c ?? (min: 0.0, max: 0.0, stated: null)];
    final css = spannedColumns(known, spans), box = tableBoxColumns(known, spans);
    final short = {
      for (final (i, c) in known.indexed)
        if (css[i] >= c.max - 0.5 && box[i] < c.max - 0.5) i,
    };
    // All of a column's in one group, so that its rows stay alike.
    final cut = {
      for (final MapEntry(key: td, value: slot) in slots.entries)
        if (slot.columns == 1 && short.contains(slot.column) && asks[td]! > box[slot.column] + 0.5) (slot.group, slot.column),
    };
    return Set<Node>.identity()
      ..addAll([
        for (final MapEntry(key: td, value: slot) in slots.entries)
          if (slot.columns == 1 && cut.contains((slot.group, slot.column))) td,
      ]);
  }

  /// Lowers a uniform HTML `<table>` (no colspan/rowspan, no cell spacing, no
  /// RTL or baseline cell alignment) directly to Flutter's standard [Table] /
  /// [TableRow].
  X? _plainTable(Node n, {bool tightW = false}) {
    X? no(String why) {
      _tableWhy[n] = why;
      return null;
    }

    bool refuse(String why) => no(why) != null;
    if (_rtl(n)) return no('right-to-left');
    if (_display(n) != 'table') return no(_display(n) == 'inline-table' ? 'inline-table' : 'loose-table-part');
    final collapse = n['border-collapse'] == 'collapse';
    final gaps = collapse ? const <String>[] : splitSpaces(n['border-spacing'] ?? '0px');
    final sx = gaps.isEmpty ? 0.0 : (px(gaps[0]) ?? 0), sy = gaps.length > 1 ? (px(gaps[1]) ?? 0) : sx;
    if (sx != 0 || sy != 0) return no('border-spacing');
    final parts = [
      for (final k in n.kids)
        if (k is Node && _display(k) != 'none') k,
    ];
    final head = parts.where((g) => _display(g) == 'table-header-group').take(1).toList();
    final foot = parts.where((g) => _display(g) == 'table-footer-group').take(1).toList();
    final ordered = [
      ...head,
      for (final g in parts)
        if (!head.contains(g) && !foot.contains(g)) g,
      ...foot,
    ];
    final tableW = parseLen(n['width']);
    final hasDefiniteW = tableW != null && tableW.keyword == null && (tableW.isFixed || (tableW.share ?? 0) > 0);
    final fixedLayout = n['table-layout'] == 'fixed';
    final effectiveFixed = fixedLayout && hasDefiniteW;
    final allowFixedSplit = !options.referenceOnly && effectiveFixed;

    final rows = <({Node tr, String? bg, List<Node> cells, int bannerColspan, List<Node> absKids})>[];
    final above = <({Node node, bool abs})>[], below = <({Node node, bool abs})>[];
    final colSpec = <({int at, int columns, Len width})>[];
    var colCursor = 0;
    String? bgOf(Node m) {
      final bg = m['background-color'];
      if (bg == null || _isHidden(m) || bg == 'transparent' || bg == 'rgba(0, 0, 0, 0)') return null;
      return bg;
    }

    bool hasUnsupportedRowDecor(Node m) {
      if ((m['background-image'] ?? 'none') != 'none') return true;
      if ((m['box-shadow'] ?? 'none') != 'none') return true;
      if ((m['transform'] ?? 'none') != 'none') return true;
      if ((m['filter'] ?? 'none') != 'none') return true;
      if ((m['clip-path'] ?? 'none') != 'none') return true;
      if ((m['mix-blend-mode'] ?? 'normal') != 'normal') return true;
      final op = _opacity(m['opacity']);
      if ((op != null && op < 1.0) || _changes(m, 'opacity')) return true;
      return false;
    }

    bool collectCol(Node colNode, int span) {
      if (bgOf(colNode) != null || _drawsBorder(colNode.style) || hasUnsupportedRowDecor(colNode)) {
        return refuse('column-decoration');
      }
      if ((_absAt[colNode] ?? const []).any((a) => !_placedByParent(a) && a['position'] != 'fixed')) {
        return refuse('positioned-in-column');
      }
      final w = _bb(colNode, 'width', horizontal: true);
      if (w != null && !w.isAuto) {
        final okPx = w.isPx && w.px > 0;
        final okShare = w.share != null && w.px == 0 && !w.viewport && w.share! > 0 && w.share! <= 1;
        if (!okPx && !okShare) return refuse('cell-width-unit');
        colSpec.add((at: colCursor, columns: span, width: w));
      }
      colCursor += span;
      return true;
    }

    bool nodeTogglesNone(Node el) {
      final curNone = _display(el) == 'none';
      final baseNode = el.id == null ? null : _origin[el.id!];
      if (baseNode != null && (_display(baseNode) == 'none') != curNone) return true;
      for (final r in el.ranges) {
        final rd = r.style['display'];
        if (rd != null) {
          if ((rd == 'none') != curNone) return true;
          if (rd == 'none' && (r.min > 0 || r.max != null)) return true;
          if (rd != 'none' && rd != 'unset' && curNone) return true;
        }
        for (final s in r.states.values) {
          final sd = s.style['display'];
          if (sd != null && (sd == 'none') != curNone) return true;
        }
      }
      for (final s in el.states.values) {
        final sd = s.style['display'];
        if (sd != null && (sd == 'none') != curNone) return true;
      }
      return false;
    }

    final hiddenBandRowCellCounts = <int>[];

    bool checkHiddenRow(Node tr) {
      if (!nodeTogglesNone(tr)) return true;
      var count = 0;
      for (final td in tr.kids) {
        if (td is! Node) continue;
        if (nodeTogglesNone(td)) return refuse('cells-toggled-by-band');
        if (_display(td) == 'none') continue;
        final cs = tableSpan(td.attrs['colspan'], mostColumnSpan);
        final rs = tableSpan(td.attrs['rowspan'], mostRowSpan, zero: 0);
        if (cs > 1 || rs == 0 || rs > 1) return refuse('irregular-table-span');
        count++;
      }
      if (count > 0) hiddenBandRowCellCounts.add(count);
      return true;
    }

    bool collectRow(Node tr, String? groupBg) {
      // In `border-collapse: collapse`, `_resolveCollapsed` folds `tr`/`thead`/
      // `tbody`/`tfoot` borders into `_cellBox(td)` exactly as `_tableBox` does.
      // In `border-collapse: separate`, CSS 2.1 §17.6.1 ignores row/group borders.
      if (options.referenceOnly && _drawsBorder(tr.style)) return refuse('reference-path');
      if (hasUnsupportedRowDecor(tr)) return refuse('row-decoration');
      final rowAbs = [
        for (final a in _absAt[tr] ?? const <Node>[])
          if (!_placedByParent(a) && a['position'] != 'fixed') a,
      ];
      if (rowAbs.isNotEmpty && !allowFixedSplit) return refuse('positioned-in-row');
      final h = _bb(tr, 'height', horizontal: false);
      if (h != null && !h.isAuto) return refuse('stated-row-height');
      final cells = <Node>[];
      var bannerColspan = 0;
      for (final td in tr.kids) {
        if (td is! Node) continue;
        // RE-4: If any cell toggles `display: none` across responsive bands or
        // CSS states, merging bands can produce irregular `TableRow` child
        // counts at a breakpoint. Fall back cleanly to `TableBox`.
        if (nodeTogglesNone(td)) return refuse('cells-toggled-by-band');
        if (_display(td) == 'none') continue;
        if (_isAbs(td)) return refuse('positioned-cell');
        if (td['vertical-align'] == 'baseline') return refuse('baseline-cell');
        final cs = tableSpan(td.attrs['colspan'], mostColumnSpan);
        final rs = tableSpan(td.attrs['rowspan'], mostRowSpan, zero: 0);
        if (rs == 0 || rs > 1) return refuse('irregular-table-span');
        if (cs > 1) {
          if (!allowFixedSplit || bannerColspan > 0) return refuse('irregular-table-span');
          bannerColspan = cs;
        }
        cells.add(td);
      }
      if (cells.isEmpty) return refuse('empty-row');
      if (bannerColspan > 0 && cells.length != 1) return refuse('irregular-table-span');
      rows.add((tr: tr, bg: bgOf(tr) ?? groupBg, cells: cells, bannerColspan: bannerColspan, absKids: rowAbs));
      return true;
    }

    for (final g in ordered) {
      if (_isAbs(g)) {
        // CSS 2.1 §10.3.7 / §10.6.4: an absolutely positioned table child (e.g.
        // `<caption class="sr-only">`) with all-auto insets sits at its static
        // position without occupying table height.
        if (g['position'] == 'absolute' &&
            (g['top'] ?? 'auto') == 'auto' &&
            (g['bottom'] ?? 'auto') == 'auto' &&
            (g['left'] ?? 'auto') == 'auto' &&
            (g['right'] ?? 'auto') == 'auto') {
          ((g['caption-side'] ?? 'top') == 'bottom' ? below : above).add((node: g, abs: true));
        }
        continue;
      }
      switch (_display(g)) {
        case 'table-row':
          if (!collectRow(g, null)) return null;
        case 'table-caption':
          ((g['caption-side'] ?? 'top') == 'bottom' ? below : above).add((node: g, abs: false));
        case 'table-column-group':
          if (options.referenceOnly) return no('reference-path');
          if (bgOf(g) != null || _drawsBorder(g.style) || hasUnsupportedRowDecor(g)) return no('column-decoration');
          if ((_absAt[g] ?? const []).any((a) => !_placedByParent(a) && a['position'] != 'fixed')) return no('positioned-in-column');
          final colsInGroup = [
            for (final c in g.kids)
              if (c is Node && _display(c) == 'table-column') c,
          ];
          if (colsInGroup.isEmpty) {
            final span = tableSpan(g.attrs['span'], mostColumnSpan);
            if (!collectCol(g, span)) return null;
          } else {
            for (final col in colsInGroup) {
              final span = tableSpan(col.attrs['span'], mostColumnSpan);
              if (!collectCol(col, span)) return null;
            }
          }
        case 'table-column':
          if (options.referenceOnly) return no('reference-path');
          final span = tableSpan(g.attrs['span'], mostColumnSpan);
          if (!collectCol(g, span)) return null;
        case 'table-header-group' || 'table-row-group' || 'table-footer-group':
          if (options.referenceOnly && _drawsBorder(g.style)) return no('reference-path');
          if (hasUnsupportedRowDecor(g)) return no('row-decoration');
          if ((_absAt[g] ?? const []).any((a) => !_placedByParent(a) && a['position'] != 'fixed')) return no('positioned-in-row');
          final gBg = bgOf(g);
          for (final tr in g.kids) {
            if (tr is! Node) continue;
            if (_display(tr) == 'none') {
              if (!checkHiddenRow(tr)) return null;
              continue;
            }
            if (_display(tr) != 'table-row') return no('loose-table-part');
            if (!collectRow(tr, gBg)) return null;
          }
        default:
          return no('loose-table-part');
      }
    }
    for (final k in n.kids) {
      if (k is Node && _display(k) == 'none' && !checkHiddenRow(k)) return null;
    }
    if (rows.isEmpty) return no('no-rows');
    final normalRows = [
      for (final r in rows)
        if (r.bannerColspan == 0) r,
    ];
    if (normalRows.isEmpty) return no('irregular-table-span');
    final cols = normalRows.first.cells.length;
    for (final r in rows) {
      if (r.bannerColspan > 0) {
        if (cols < 2 || r.bannerColspan != cols || r.cells.length != 1) return no('irregular-table-span');
      } else if (r.cells.length != cols) {
        return no('irregular-table-span');
      }
    }
    if (hiddenBandRowCellCounts.any((c) => c != cols)) return no('irregular-table-span');

    final hasBannerRows = rows.any((r) => r.bannerColspan > 0);
    final hasAbsRows = rows.any((r) => r.absKids.isNotEmpty);
    if (hasAbsRows &&
        !hasBannerRows &&
        rows.length == 1 &&
        rows.single.cells.any((td) => _bb(td, 'height', horizontal: false)?.isPx ?? false)) {
      return no('positioned-in-row');
    }
    final needsSplit = hasBannerRows || hasAbsRows;

    final fillsWidth = (tableW?.share ?? 0) > 0;
    final scanRows = effectiveFixed
        ? (rows.first.bannerColspan == 0 ? [rows.first] : const <({Node tr, String? bg, List<Node> cells, int bannerColspan, List<Node> absKids})>[])
        : normalRows;
    var hasFixedCol = false;
    var hasFracCol = false;
    final fixedPxCols = <int, double>{};
    final fracShareCols = <int, double>{};
    final colWidth = {
      for (final s in colSpec)
        for (var c = s.at; c < math.min(s.at + s.columns, cols); c++) c: s.width,
    };
    for (var c = 0; c < cols; c++) {
      if (colWidth[c] case final cw?) {
        if (cw.isPx && cw.px > 0) {
          fixedPxCols[c] = cw.px;
          hasFixedCol = true;
          continue;
        }
        if (cw.share != null && cw.px == 0 && !cw.viewport && cw.share! > 0 && cw.share! <= 1) {
          fracShareCols[c] = cw.share!;
          hasFracCol = true;
          continue;
        }
      }
      for (final r in scanRows) {
        final td = r.cells[c];
        final w = _bb(td, 'width', horizontal: true);
        if (w != null && w.isPx && w.px > 0) {
          final totalW = w.px + (_borderBox(td) ? 0 : (_padding(td) + _border(td)).h);
          fixedPxCols[c] = totalW;
          hasFixedCol = true;
          break;
        }
        if (w != null && w.share != null && w.px == 0 && !w.viewport && w.share! > 0 && w.share! <= 1) {
          fracShareCols[c] = w.share!;
          hasFracCol = true;
          break;
        }
        if (w != null && !w.isAuto && w.keyword == null) return no('cell-width-unit');
      }
    }
    final sizedColCount = fixedPxCols.length + fracShareCols.length;
    // CSS 2.1 §17.5.2.1: mixed fixed + percentage columns scale percentages
    // into remaining space after fixed columns — keep on `TableBox`.
    if (effectiveFixed && hasFixedCol && hasFracCol) return no('mixed-column-widths');
    final colWidths = <int, X>{};
    double? minTableContentW;
    var allFixedFlexCols = false;
    if (effectiveFixed && cols >= 1 && sizedColCount == cols) {
      if (options.referenceOnly) return no('reference-path');
      if (hasFracCol && !hasFixedCol) {
        final sumShare = fracShareCols.values.fold<double>(0.0, (a, b) => a + b);
        if ((sumShare - 1.0).abs() > 0.02) return no('column-shares-not-whole');
        for (var c = 0; c < cols; c++) {
          final s = fracShareCols[c]!;
          // Under `fillsWidth` (including `Spill(fill: true)` with `min-width`),
          // `FlexColumnWidth(s)` distributes width proportionally for both
          // finite and infinite `maxWidth`, whereas `FractionColumnWidth` returns
          // 0 when `maxWidth` is infinite.
          colWidths[c] = Call(fillsWidth ? 'FlexColumnWidth' : 'FractionColumnWidth', pos: [nx(s)]);
        }
        if (fillsWidth) allFixedFlexCols = true;
      } else if (hasFixedCol && !hasFracCol) {
        final sumPx = fixedPxCols.values.fold<double>(0.0, (a, b) => a + b);
        if (sumPx <= 0) return no('columns-past-table');
        if (!fillsWidth && tableW.isPx && tableW.px < sumPx - 0.5) return no('columns-past-table');
        for (var c = 0; c < cols; c++) {
          colWidths[c] = Call('FlexColumnWidth', pos: [nx(fixedPxCols[c]!)]);
        }
        allFixedFlexCols = true;
        if (fillsWidth) minTableContentW = sumPx;
      } else {
        return no('mixed-column-widths');
      }
    } else {
      if (effectiveFixed && hasFracCol && fracShareCols.values.fold<double>(0.0, (a, b) => a + b) > 1.0 + 1e-4) {
        return no('column-shares-not-whole');
      }
      for (final e in fixedPxCols.entries) {
        colWidths[e.key] = Call('FixedColumnWidth', pos: [nx(e.value)]);
      }
      for (final e in fracShareCols.entries) {
        colWidths[e.key] = Call('FractionColumnWidth', pos: [nx(e.value)]);
      }
    }
    final inHorizScroll = () {
      for (Node? p = n.parent; p != null; p = p.parent) {
        if (_scrollsOn(p, 'x')) return true;
        if (_bb(p, 'width', horizontal: true)?.isPx ?? false) return false;
      }
      return false;
    }();
    // CSS Tables 3 §8.2: Flutter's `Table` with `IntrinsicColumnWidth` does not
    // distribute a definite table width across unsized columns proportionally to
    // each column's intrinsic max-content width. Keep `TableBox` for multi-column
    // `table-layout: auto` tables with a definite width and unsized columns.
    // Unsized columns share out a given width by what is in them, which here is
    // their `flex`.
    if (!effectiveFixed && (fillsWidth || hasDefiniteW) && cols >= 2 && colWidths.length < cols) {
      final asked = options.referenceOnly || fracShareCols.isNotEmpty
          ? null
          : _askedColumns(
              n,
              [for (final r in normalRows) r.cells],
              fixedPxCols,
              spills: fillsWidth && (fixedPxCols.isNotEmpty || (_bb(n, 'min-width', horizontal: true)?.px ?? 0) > 0),
              inHorizScroll: inHorizScroll,
            );
      if (asked == null) return no('content-sized-columns');
      for (final MapEntry(key: c, value: w) in asked.entries) {
        colWidths[c] = Call(
          'IntrinsicColumnWidth',
          named: {'flex': w == 0 ? null : nx(double.parse(w.toStringAsFixed(1)))},
        );
      }
    }
    final cssMinW = _bb(n, 'min-width', horizontal: true);
    final fixedColFloor = allFixedFlexCols
        ? (minTableContentW ?? 0.0)
        : fixedPxCols.values.fold<double>(0.0, (a, b) => a + b);
    final outerFloorW = math.max(fixedColFloor, cssMinW != null && cssMinW.isPx ? cssMinW.px : 0.0);
    // Split tables emit `Column(crossAxisAlignment: CrossAxisAlignment.stretch)`
    // across Table chunks and full-width banner/positioned rows, which requires
    // finite maxWidth (never under `Spill(fill: true)` or unbounded horizontal scroll).
    if (needsSplit) {
      if (!allowFixedSplit) return no('irregular-table-span');
      if (fillsWidth && outerFloorW > 0) return no('split-table-width');
      if (!(tableW.isPx || tightW || _widthFromAbove(n, forLayout: true))) return no('split-table-width');
    }
    final X? defaultColW = effectiveFixed
        ? null // Flutter Table defaults to FlexColumnWidth()
        : (fillsWidth ? Call('IntrinsicColumnWidth', named: {'flex': const Lit('1')}) : Call('IntrinsicColumnWidth'));

    // Snapshot `_inParentLayout` for cell descendants so if any cell lowers
    // with a `LayoutBuilder` (incompatible with `Table`'s intrinsic queries)
    // and we fall back to `TableBox`, no stale placement flags leak.
    void walkCellNodes(Node node, void Function(Node) visit) {
      visit(node);
      for (final k in node.kids) {
        if (k is Node) walkCellNodes(k, visit);
      }
    }

    final prePlaced = <Node>{};
    for (final r in rows) {
      for (final td in r.cells) {
        walkCellNodes(td, (m) {
          if (_placedByParent(m)) prePlaced.add(m);
        });
      }
      for (final a in r.absKids) {
        walkCellNodes(a, (m) {
          if (_placedByParent(m)) prePlaced.add(m);
        });
      }
    }

    void rollbackPlaced() {
      for (final r in rows) {
        for (final td in r.cells) {
          walkCellNodes(td, (m) {
            if (!prePlaced.contains(m) && _placedByParent(m)) {
              _Positioned._inParentLayout[m] = false;
            }
          });
        }
        for (final a in r.absKids) {
          walkCellNodes(a, (m) {
            if (!prePlaced.contains(m) && _placedByParent(m)) {
              _Positioned._inParentLayout[m] = false;
            }
          });
        }
      }
    }

    final X? colWidthsExpr = colWidths.isEmpty
        ? null
        : Lit('const {${[for (final e in colWidths.entries) '${e.key}: ${e.value.render(true)}'].join(', ')}}');

    X buildTableChunk(List<X> chunkRows) => Call(
      'Table',
      named: {
        'columnWidths': colWidthsExpr,
        'defaultColumnWidth': defaultColW,
        'defaultVerticalAlignment': const Lit('TableCellVerticalAlignment.intrinsicHeight'),
        'children': ListX(chunkRows),
      },
      ctorConst: false,
    );

    final hasIntrinsicAnc = needsSplit && _hasMaxIntrinsicAncestor(n);
    var hasLayoutBuilderCell = false;
    X table;

    if (!needsSplit) {
      final tableRows = <X>[];
      for (final r in rows) {
        final rowCells = <X>[];
        for (final td in r.cells) {
          final cell = _cellBox(td, stripFixedW: allFixedFlexCols);
          if (_Sizing._hasLayoutBuilderForIntrinsic(cell)) {
            hasLayoutBuilderCell = true;
            break;
          }
          rowCells.add(cell);
        }
        if (hasLayoutBuilderCell) break;
        tableRows.add(
          Call(
            'TableRow',
            named: {
              'decoration': r.bg == null ? null : Call('BoxDecoration', named: {'color': _color(r.bg)}),
              'children': ListX(rowCells),
            },
          )..sourceNode = r.tr,
        );
      }
      if (hasLayoutBuilderCell) {
        rollbackPlaced();
        return no('built-by-constraints');
      }
      table = buildTableChunk(tableRows);
    } else {
      final segments = <X>[];
      final pendingRows = <X>[];
      void flushChunk() {
        if (pendingRows.isEmpty) return;
        segments.add(buildTableChunk(List<X>.of(pendingRows)));
        pendingRows.clear();
      }

      X? buildAbsLayer(Node tr, List<Node> absNodes, {String? bgColor}) {
        if (absNodes.isEmpty) return null;
        final sorted = [...absNodes]
          ..sort((a, b) {
            final z = _z(a).compareTo(_z(b));
            return z != 0 ? z : _orderOf(a).compareTo(_orderOf(b));
          });
        final layer = Call(
          'Positioned.fill',
          named: {
            'child': Call(
              'Stack',
              named: {
                'clipBehavior': const Lit('Clip.none'),
                'fit': const Lit('StackFit.expand'),
                'children': ListX([
                  if (bgColor != null) Call('ColoredBox', named: {'color': _color(bgColor)}),
                  for (final a in sorted) _positioned(a, tr),
                ]),
              },
            ),
          },
        );
        if (hasIntrinsicAnc && _Sizing._hasLayoutBuilderForIntrinsic(layer)) {
          hasLayoutBuilderCell = true;
          return null;
        }
        return layer;
      }

      for (final r in rows) {
        if (r.bannerColspan > 0) {
          flushChunk();
          final td = r.cells.single;
          var banner = _cellBox(td, stripFixedW: allFixedFlexCols);
          if (hasIntrinsicAnc && _Sizing._hasLayoutBuilderForIntrinsic(banner)) {
            hasLayoutBuilderCell = true;
            break;
          }
          final bgAbs = [for (final a in r.absKids) if (_z(a) <= 0) a];
          final fgAbs = [for (final a in r.absKids) if (_z(a) > 0) a];
          final tdOpaqueBg = ((_paintColorArgb(td, td['background-color']) ?? 0) >>> 24) == 0xFF;
          if (bgAbs.isEmpty && fgAbs.isEmpty) {
            if (r.bg != null && !tdOpaqueBg) {
              banner = Call('ColoredBox', named: {'color': _color(r.bg), 'child': banner});
            }
            segments.add(banner);
          } else {
            final bgLayer = buildAbsLayer(r.tr, bgAbs, bgColor: tdOpaqueBg ? null : r.bg);
            final fgLayer = buildAbsLayer(r.tr, fgAbs);
            if (hasLayoutBuilderCell) break;
            if (bgLayer == null && r.bg != null && !tdOpaqueBg) {
              banner = Call('ColoredBox', named: {'color': _color(r.bg), 'child': banner});
            }
            segments.add(
              Call(
                'Stack',
                named: {
                  'clipBehavior': const Lit('Clip.none'),
                  'fit': const Lit('StackFit.passthrough'),
                  'children': ListX([?bgLayer, banner, ?fgLayer]),
                },
              )..sourceNode = r.tr,
            );
          }
          continue;
        }

        final rowCells = <X>[];
        for (final td in r.cells) {
          final cell = _cellBox(td, stripFixedW: allFixedFlexCols);
          if (_Sizing._hasLayoutBuilderForIntrinsic(cell)) {
            hasLayoutBuilderCell = true;
            break;
          }
          rowCells.add(cell);
        }
        if (hasLayoutBuilderCell) break;

        if (r.absKids.isEmpty) {
          pendingRows.add(
            Call(
              'TableRow',
              named: {
                'decoration': r.bg == null ? null : Call('BoxDecoration', named: {'color': _color(r.bg)}),
                'children': ListX(rowCells),
              },
            )..sourceNode = r.tr,
          );
        } else {
          flushChunk();
          final bgAbs = [for (final a in r.absKids) if (_z(a) <= 0) a];
          final fgAbs = [for (final a in r.absKids) if (_z(a) > 0) a];
          final bgLayer = buildAbsLayer(r.tr, bgAbs, bgColor: r.bg);
          final fgLayer = buildAbsLayer(r.tr, fgAbs);
          if (hasLayoutBuilderCell) break;
          final singleRow = buildTableChunk([
            Call(
              'TableRow',
              named: {
                'decoration': bgLayer == null && r.bg != null ? Call('BoxDecoration', named: {'color': _color(r.bg)}) : null,
                'children': ListX(rowCells),
              },
            ),
          ]);
          segments.add(
            Call(
              'Stack',
              named: {
                'clipBehavior': const Lit('Clip.none'),
                'fit': const Lit('StackFit.passthrough'),
                'children': ListX([?bgLayer, singleRow, ?fgLayer]),
              },
            )..sourceNode = r.tr,
          );
        }
      }
      if (hasLayoutBuilderCell) {
        rollbackPlaced();
        return no('built-by-constraints');
      }
      flushChunk();
      table = segments.length == 1
          ? segments.single
          : Call(
              'Column',
              named: {
                'mainAxisSize': const Lit('MainAxisSize.min'),
                'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                'children': ListX(segments),
              },
            );
    }
    // Match `RenderTableBox implements HoldsSticky`: wrap a stock `Table` with
    // sticky cells in a single `StickyBlock` so `Sticky` cells stay bounded to
    // the table box without falling back to 100+ `TableSlot`/`TableShift` nodes.
    final hasStickyCell = !options.referenceOnly && rows.any((r) => r.cells.any((td) => _sticks(td) && !_hidden(td)));
    if (hasStickyCell) {
      _usesCssBox = true;
      table = Call('StickyBlock', named: {'child': table});
    }
    final cssMinInnerPx = cssMinW != null && cssMinW.isPx
        ? math.max(0.0, cssMinW.px - (_padding(n) + _border(n)).h)
        : 0.0;
    if (minTableContentW != null && minTableContentW > cssMinInnerPx + 0.5) {
      table = Call(
        'ConstrainedBox',
        named: {
          'constraints': Call('BoxConstraints', named: {'minWidth': nx(minTableContentW)}),
          'child': table,
        },
      );
    }
    // When a fixed-column or fixed-min-width table exceeds a non-scrolling
    // parent's available width, keep `TableBox` (+ `Spill`) so Flutter's stock
    // `Table` cannot overflow or trigger unbounded flex assertions. Percentage
    // fixed-layout tables (`allFixedFlexCols`) with `fillsWidth` already wrap
    // in `Spill(fill: true)` with purely proportional `FlexColumnWidth`s.
    if (!options.referenceOnly && outerFloorW > 0 && !(fillsWidth && allFixedFlexCols)) {
      var inHorizScroll = false;
      for (Node? p = n.parent; p != null; p = p.parent) {
        if (_scrollsOn(p, 'x')) {
          inHorizScroll = true;
          break;
        }
        if (_bb(p, 'width', horizontal: true)?.isPx ?? false) break;
      }
      if (!inHorizScroll) {
        final parentRoom =
            _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true) ??
            _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true, own: true, shrunk: true);
        if (parentRoom == null) return no('unknown-room');
        if (outerFloorW > math.max(0.0, parentRoom - (_padding(n) + _border(n)).h) + 0.5) return no('columns-past-room');
      }
    }
    if (!options.referenceOnly && fillsWidth && outerFloorW > 0) {
      _plainSpillTables.add(n);
    }
    if (above.isEmpty && below.isEmpty) return table;
    X buildCap(({Node node, bool abs}) cap) {
      if (!cap.abs) {
        var box = _box(cap.node, const Ctx(Parent.column, tightW: true));
        final capM = _marginEdges(cap.node);
        if (!capM.isZero) {
          box = Call(
            'Padding',
            named: {
              'padding': _insets(capM, prop: 'margin', of: cap.node),
              'child': box,
            },
          );
        }
        return box;
      }
      if (_srOnly(cap.node)) {
        _markPlaced(cap.node);
        return Call(
          'SizedBox',
          named: {
            'width': const Lit('0'),
            'height': const Lit('0'),
            'child': Call(
              'OverflowBox',
              named: {
                'alignment': const Lit('Alignment.topLeft'),
                'maxWidth': const Lit('double.infinity'),
                'maxHeight': const Lit('double.infinity'),
                'child': _box(cap.node, const Ctx(Parent.stack, tightW: true, tightH: true)),
              },
            ),
          },
        );
      }
      return _staticBox(cap.node);
    }

    final needsStretchCap = tightW && [...above, ...below].any((c) => !c.abs);
    return Call(
      'Column',
      named: {
        'mainAxisSize': const Lit('MainAxisSize.min'),
        'crossAxisAlignment': Lit(needsStretchCap ? 'CrossAxisAlignment.stretch' : 'CrossAxisAlignment.start'),
        'children': ListX([for (final cap in above) buildCap(cap), table, for (final cap in below) buildCap(cap)]),
      },
    );
  }

  /// The `flex` of each column of the table [n] that is not [stated] with which
  /// `Table` shares out the width as CSS does (17.5.2.2), from the cells of
  /// [rows] in the fonts they are set in; null where that is not known, or a
  /// column's widest cell may be other than it measures.
  ///
  /// Where the table has room for every text on one line, a column has of the
  /// width its share of what they ask for in all. Where it has not, each gives
  /// up of what the table is short of by how much narrower its words could be,
  /// which is how `Table` takes it from its flexible columns; one of a single
  /// word (0 here) gives nothing up.
  ///
  /// A table that [spills] is given no most width to share out: it stands at
  /// its least width, which has to have room for every text on one line.
  Map<int, double>? _askedColumns(
    Node n,
    List<List<Node>> rows,
    Map<int, double> stated, {
    required bool spills,
    bool inHorizScroll = false,
  }) {
    Map<int, double>? measure() {
      double? room() {
        final w = _bb(n, 'width', horizontal: true), least = _bb(n, 'min-width', horizontal: true);
        final room = w != null && w.isPx
            ? w.px
            : _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true, own: true);
        if (room == null) return least != null && least.isPx ? least.px : null;
        return math.max(room, least != null && least.isPx ? least.px : 0) - (_padding(n) + _border(n)).h;
      }

      final least = _inWindow(320, room), most = _inWindow(390, room);
      if (least == null || most == null) return null;
      final whole = <int, double>{}, words = <int, double>{};
      var taken = 0.0;
      for (var c = 0; c < rows.first.length; c++) {
        var wide = 0.0, narrow = 0.0, rough = 0.0;
        for (final r in rows) {
          final (w, l, exact) = _cellAsks(r[c]);
          if (w == null) return null;
          if (!exact) rough = math.max(rough, w * 1.06);
          wide = math.max(wide, w);
          narrow = math.max(narrow, math.min(w, l ?? w));
        }
        if (stated[c] case final px?) {
          if (wide > px) return null;
          taken += px;
        } else {
          if (rough >= wide) return null;
          whole[c] = wide;
          words[c] = narrow;
        }
      }
      if (whole.values.any((w) => w <= 0)) return null;
      final asked = taken + whole.values.fold(0.0, (a, w) => a + w);
      if (least >= asked) return whole;
      final wordsSum = words.values.fold(0.0, (a, w) => a + w);
      // Inside a horizontal scroller (`overflow-x: auto|scroll`), `Spill(fill: true)`
      // gives `Table` `minWidth = viewportW, maxWidth = infinity`:
      // - under Dynamic Type (`_zoom > 1`), the table expands and scrolls smoothly
      //   past its CSS width with zero overflow;
      // - at `1.0x`, when all unsized columns are unbreakable (`asked == wordsSum`,
      //   e.g. `whitespace-nowrap` data tables), CSS also sizes the table to `asked`
      //   and scrolls horizontally without shrinking any column.
      if (inHorizScroll && stated.isEmpty && (_zoom > 1 || (!spills && (asked - wordsSum).abs() < 2.0))) {
        return whole;
      }
      if (spills) return null;
      if (most >= asked) return stated.isEmpty ? whole : null;
      if (stated.isNotEmpty || least < wordsSum) return null;
      final gives = {for (final c in whole.keys) c: whole[c]! - words[c]! < 1.5 ? 0.0 : whole[c]! - words[c]!};
      return gives.values.every((g) => g == 0) ? null : gives;
    }

    final base = measure();
    if (base == null) return null;
    if (_larger(measure) == null) return null;
    return base;
  }

  /// The width [td]'s border box has with every text in it on one line, the
  /// least it has with every word of it whole, and whether the fonts of its
  /// text say just how wide it is drawn: a variable one does at its own weight.
  (double?, double?, bool) _cellAsks(Node td) {
    final close = _closeText, exact = _probe.exactText, rough = _probe.roughText;
    _closeText = _probe.exactText = true;
    _probe.roughText = false;
    try {
      final whole = _estNaturalNodeW(td, ahemSafe: false, cell: true), words = _leastWidth(td, measured: true);
      return (whole, words, !_probe.roughText);
    } finally {
      _closeText = close;
      _probe.exactText = exact;
      _probe.roughText = rough;
    }
  }

  /// The box of [td], a cell of a stock `Table`. Its height is the least its
  /// row may be, which its content deepens (CSS 2.1 17.5.3).
  X _cellBox(Node td, {bool stripFixedW = false}) {
    var box = _box(td, const Ctx(Parent.column, tightW: true));
    if (stripFixedW && !options.referenceOnly) {
      X withoutOuterWidth(X x) {
        if (x is Ref) return _withBody(x, withoutOuterWidth(x.body));
        if (x is Call && x.name == 'Sticky' && x.named['child'] != null) {
          return Call(
            'Sticky',
            pos: x.pos,
            named: {...x.named, 'child': withoutOuterWidth(x.named['child']!)},
            ctorConst: x.ctorConst,
          )..why = x.why;
        }
        if (x is Call && x.name == 'SizedBox' && x.named['width'] != null && x.named['child'] != null) {
          final rest = {...x.named}..remove('width');
          if (rest.length == 1 && rest.containsKey('child')) return rest['child']!;
          return Call('SizedBox', named: rest, ctorConst: x.ctorConst)..why = x.why;
        }
        if (x is Call && x.name == 'Container' && x.named['width'] != null && x.named['constraints'] == null) {
          final rest = {...x.named}..remove('width');
          return Call('Container', named: rest, ctorConst: x.ctorConst)..why = x.why;
        }
        return x;
      }

      box = withoutOuterWidth(box);
    }
    final high = _bb(td, 'height', horizontal: false);
    if (options.referenceOnly || high == null || !high.isPx) return box;
    X deepened(X x) {
      if (x is Ref) return _withBody(x, deepened(x.body));
      if (x is! Call || x.named['constraints'] != null) return x;
      final stated = x.named['height'];
      if (stated == null || !(x.name == 'Container' || (x.name == 'SizedBox' && x.named['width'] == null))) return x;
      return Call(
        x.name == 'Container' ? 'Container' : 'ConstrainedBox',
        named: {
          for (final MapEntry(:key, :value) in x.named.entries)
            if (key == 'height') 'constraints': Call('BoxConstraints', named: {'minHeight': value}) else key: value,
        },
      );
    }

    return deepened(box);
  }
}

/// A cell's place in its table: the row group it is in, its first column, and
/// how many columns and rows it is over.
typedef _TableSlotAt = ({Node group, int column, int columns, int rows});

/// The columns that a `<col>` or a group of them is over, and whether its width
/// is one of each of them: a group's is where it holds no `<col>`.
typedef _TableColumnsAt = ({Node node, int at, int columns, bool sized});

/// The most columns and rows an attribute has a cell or a `<col>` span (HTML
/// 4.9.11, 4.9.4).
const mostColumnSpan = 1000, mostRowSpan = 65534;

/// The tracks that the attribute [value] spans, no more than [most]: its leading
/// digits (HTML 2.3.4.2), and 1 where it has none. A 0 is [zero].
int tableSpan(String? value, int most, {int zero = 1}) {
  final digits = RegExp(r'^[ \t\n\f\r]*\+?([0-9]+)').firstMatch(value ?? '')?[1];
  if (digits == null) return 1;
  // One that is no int is past every bound.
  final n = int.tryParse(digits) ?? most;
  return n == 0 ? zero : math.min(n, most);
}

/// The most columns a table lays out for being spanned alone, with no cell that
/// starts in them.
const mostSpannedColumns = 1000;

/// The columns of a table that are laid out, in order: those that cells start in
/// ([starts]), and of those that are only [spanned] the first
/// [mostSpannedColumns].
///
/// A track that no cell starts in is one with the track before it
/// (css-tables-3, "track merging"), so what it takes to lay a table out goes
/// with its cells and not with the numbers they are written with.
List<int> laidColumns(Set<int> starts, Iterable<({int at, int columns})> spanned) {
  final laid = {...starts};
  for (final s in spanned) {
    for (var c = s.at; c < s.at + s.columns; c++) {
      if (laid.length - starts.length == mostSpannedColumns) return laid.toList()..sort();
      laid.add(c);
    }
  }
  return laid.toList()..sort();
}

/// What the cells of one column ask for: the least that keeps each word whole,
/// what they take on one line each, and the px one of them states.
typedef TableColumnAsk = ({double min, double max, double? stated});

/// What a cell over [columns] columns from [at] asks for, the space between
/// them taken off.
typedef TableSpanAsk = ({int at, int columns, double min, double max});

/// The least width of each of [columns] under the cells [spans], as Chrome has
/// it (css-tables-3 3.8.3): those over fewer columns come first, and a cell is
/// shared over its columns as the width of a table is. Stated widths fill up
/// first, then the others as far as their text on one line, then what is left
/// goes to the others by how wide that is.
List<double> spannedColumns(List<TableColumnAsk> columns, List<TableSpanAsk> spans) {
  final least = [for (final c in columns) c.min];
  final most = [for (final c in columns) math.max(c.min, c.stated ?? c.max)];
  double sum(Iterable<double> of) => of.fold(0, (a, w) => a + w);
  List<double> shared(List<int> at, double room) {
    final low = [for (final i in at) least[i]], high = [for (final i in at) math.max(least[i], most[i])];
    final held = [for (final (j, i) in at.indexed) columns[i].stated == null ? low[j] : high[j]];
    List<double> between(List<double> from, List<double> to) {
      final all = sum(to) - sum(from), part = all <= 0 ? 0.0 : (room - sum(from)) / all;
      return [for (final (j, w) in from.indexed) w + (to[j] - w) * part];
    }

    if (room <= sum(low)) return low;
    if (room <= sum(held)) return between(low, held);
    if (room <= sum(high)) return between(held, high);
    final open = [for (final i in at) if (columns[i].stated == null) i], takes = open.isEmpty ? at : open;
    final all = sum([for (final (j, i) in at.indexed) if (takes.contains(i)) high[j]]), over = room - sum(high);
    return [
      for (final (j, i) in at.indexed)
        high[j] + (takes.contains(i) ? (all > 0 ? over * high[j] / all : over / takes.length) : 0),
    ];
  }

  final byColumns = <int, List<TableSpanAsk>>{};
  for (final s in spans) {
    if (s.columns > 1) (byColumns[s.columns] ??= []).add(s);
  }
  for (final many in byColumns.keys.toList()..sort()) {
    for (final s in byColumns[many]!) {
      final at = [for (var i = s.at; i < s.at + many; i++) i];
      for (final (j, w) in shared(at, s.min).indexed) {
        least[at[j]] = math.max(least[at[j]], w);
      }
      for (final (j, w) in shared(at, s.max).indexed) {
        most[at[j]] = [least[at[j]], most[at[j]], w].reduce(math.max);
      }
    }
  }
  return least;
}

/// [spannedColumns] as `TableBox` of css_box has it: in the order they are
/// written, each cell widens its columns by how wide they are at the least.
List<double> tableBoxColumns(List<TableColumnAsk> columns, List<TableSpanAsk> spans) {
  final least = [for (final c in columns) c.min];
  for (final s in spans) {
    final under = least.getRange(s.at, s.at + s.columns).toList(), have = under.fold(0.0, (a, w) => a + w);
    if (s.min <= have) continue;
    for (final (j, w) in under.indexed) {
      least[s.at + j] = have > 0 ? w * s.min / have : s.min / s.columns;
    }
  }
  return least;
}

bool _hasStatefulTableControl(Node n) {
  if (n.tag == 'input' || n.tag == 'select' || n.tag == 'textarea' || n.tag == 'details') return true;
  for (final k in n.kids) {
    if (k is Node && _hasStatefulTableControl(k)) return true;
  }
  return false;
}
