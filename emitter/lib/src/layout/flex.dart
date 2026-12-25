part of '../emitter.dart';

/// Flex containers: a FlexLine of FlexCells, or a Row or Column where it
/// lays out the same (css-flexbox-1).
extension _Flex on Emitter {
  /// Whether an alignment keyword is `safe` (css-align-3 4.3).
  static bool _isSafe(String? v) => v != null && v.trim().startsWith('safe ');

  /// The keyword without its overflow word, `safe` or `unsafe`.
  static String? _bare(String? v) => v?.replaceFirst(RegExp(r'^\s*(un)?safe\s+'), '').trim();

  static String _justify(String? v) => switch (_bare(v)) {
    'flex-end' || 'end' || 'right' => 'MainAxisAlignment.end',
    'center' => 'MainAxisAlignment.center',
    'space-between' => 'MainAxisAlignment.spaceBetween',
    'space-around' => 'MainAxisAlignment.spaceAround',
    'space-evenly' => 'MainAxisAlignment.spaceEvenly',
    _ => 'MainAxisAlignment.start',
  };

  static String _align(String? v) => switch (_bare(v)) {
    'flex-start' || 'start' || 'self-start' => 'CrossAxisAlignment.start',
    'flex-end' || 'end' || 'self-end' => 'CrossAxisAlignment.end',
    'center' => 'CrossAxisAlignment.center',
    'baseline' || 'first baseline' || 'last baseline' => 'CrossAxisAlignment.baseline',
    _ => 'CrossAxisAlignment.stretch',
  };

  /// `self-start` or `self-end` as the line's cross side it is (css-align-3
  /// 4.2): the item's own start or end, which is the line's other side across
  /// lines `wrap-reverse` flips, and across a column whose item runs the
  /// other way. Null for any other keyword.
  String? _selfSide(Node c, String? v, {required bool row}) {
    final side = _bare(v);
    if (side != 'self-start' && side != 'self-end') return null;
    final p = c.parent;
    var flip = p != null && (p['flex-wrap'] ?? '').split(' ').contains('wrap-reverse');
    if (!row && p != null && _rtl(c) != _rtl(p)) flip = !flip;
    final at = (side == 'self-start') != flip ? 'flex-start' : 'flex-end';
    return _isSafe(v) ? 'safe $at' : at;
  }

  double _gap(String? v) {
    final length = parseLen(v);
    final raw = px(v) ?? (length?.share == null ? 0.0 : length!.px);
    return math.max(0.0, raw);
  }

  X? _gapX(String? v) {
    final length = parseLen(v);
    if (length == null || length.keyword != null || length.share != null) return null;
    if (length.viewport) return _nonNegLenX(length);
    final clamped = math.max(0.0, length.px);
    return clamped == 0 ? null : nx(clamped);
  }

  /// The room in [n] as a share of the window's width and px on it, or [most]
  /// where that is less, in every window this band is for; null where
  /// something else has a say in it.
  ({double share, double px, double? most})? _roomOfWindow(Node n) {
    final p = identical(n, page.root) ? null : n.parent;
    final wide = _bb(n, 'width', horizontal: true);
    if (n['width'] != null && parseLen(n['width']) == null) return null;
    if (wide != null && (wide.keyword != null || wide.viewport)) return null;
    final margins = _pxOf(n, 'margin-left') + _pxOf(n, 'margin-right');
    ({double share, double px, double? most}) own;
    if (p == null) {
      if (wide != null && !wide.isPx) return null;
      own = wide == null ? (share: 1, px: -margins, most: null) : (share: 0, px: wide.px, most: null);
    } else {
      final d = _display(n), pd = _display(p);
      if (_isAbs(n) || _floated(n) || d.startsWith('inline') || d.startsWith('table') || d == 'contents') return null;
      final sides = [n['margin-left'], n['margin-right']];
      if (sides.any((m) => (m ?? '').contains('%'))) return null;
      final self = _bare(n['align-self']);
      final across = self == null || self == 'auto' ? _bare(p['align-items']) : self;
      final fills = switch (pd) {
        'block' || 'flow-root' || 'list-item' => true,
        'flex' when _columnFlex(p) =>
          const {null, 'normal', 'stretch'}.contains(across) &&
              (p['flex-wrap'] ?? 'nowrap') == 'nowrap' &&
              !sides.contains('auto'),
        'flex' => _inFlow(p).length == 1 && (_num(n['flex-grow']) ?? 0) >= 1 && !sides.contains('auto'),
        _ => false,
      };
      if (!fills) return null;
      final room = _roomOfWindow(p);
      if (room == null) return null;
      own = switch (wide) {
        null => (
          share: room.share,
          px: room.px - margins,
          most: room.most == null ? null : room.most! - margins,
        ),
        Len(isPx: true) => (share: 0, px: wide.px, most: null),
        _ => (
          share: room.share * wide.share!,
          px: room.px * wide.share! + wide.px,
          most: room.most == null ? null : room.most! * wide.share! + wide.px,
        ),
      };
    }
    final at = page.bands.lastIndexWhere((b) => b <= page.width);
    final from = at < 0 ? 0 : page.bands[at];
    final to = at + 1 < page.bands.length ? page.bands[at + 1] : null;
    double wideIn(num window) => own.share * window + own.px;
    final most = _bb(n, 'max-width', horizontal: true), least = _bb(n, 'min-width', horizontal: true);
    if (n['max-width'] != null && parseLen(n['max-width']) == null) return null;
    if (least != null && !least.isAuto && !least.isZero) return null;
    if (most != null && !(most.share == 1 && most.px == 0 && !most.viewport)) {
      if (!most.isPx) return null;
      if (own.share == 0) {
        own = (share: 0, px: math.min(own.px, most.px), most: null);
      } else if (wideIn(from) >= most.px && (own.most ?? most.px) >= most.px) {
        own = (share: 0, px: most.px, most: null);
      } else if ((to == null || wideIn(to) > most.px) && (own.most ?? double.infinity) > most.px) {
        own = (share: own.share, px: own.px, most: most.px);
      }
    }
    final frame = (_padding(n) + _border(n)).h;
    return (share: own.share, px: own.px - frame, most: own.most == null ? null : own.most! - frame);
  }

  /// States the percentages on the line [n] by the window's width where that
  /// alone gives the line's, as a `Row` hands its items no share of itself.
  /// Returns what puts them back; null where there are none, or where the
  /// items are all shares, which `Expanded`s are too.
  void Function()? _sizeByWindow(Node n) {
    if (options.referenceOnly || (n['flex-wrap'] ?? 'nowrap') != 'nowrap') return null;
    if (n.id == null || _forceFlexLineIds.contains(n.id)) return null;
    bool part(String? v) {
      final l = parseLen(v);
      return l != null && l.keyword == null && (l.share ?? 0) > 0 && l.share != 1 && !l.viewport;
    }

    final kids = _inFlow(n).whereType<Node>();
    final stated = [
      if (part(n['column-gap'])) (n, 'column-gap'),
      for (final k in kids)
        for (final p in const ['width', 'max-width'])
          if (part(k[p])) (k, p),
    ];
    if (stated.isEmpty || (kids.every((k) => part(k['width'])) && !part(n['column-gap']))) return null;
    // A state may reorder the items, which only a `FlexLine` does in place:
    // those it hides too.
    if ([n, ...n.kids.whereType<Node>()].any(
      (k) => k.states.isNotEmpty || k.hasRepeat || k.slotExpr != null,
    )) {
      return null;
    }
    // A `Row` holds its items to the height stated on it, which text broken
    // into lines may hang out of.
    final high = parseLen(_laid(n, 'height'));
    if (high != null && high.isPx && _inFlow(n).any((k) => _brokenHigh(k, n) > high.px - (_padding(n) + _border(n)).v)) {
      return null;
    }
    final room = _roomOfWindow(n);
    if (room == null) return null;
    // Under the name it is declared by, which may be a logical one.
    final keys = [for (final (e, p) in stated) e.sourceKey(p)];
    final was = [for (final (i, (e, _)) in stated.indexed) e.style[keys[i]]!];
    for (final (i, (e, _)) in stated.indexed) {
      final l = parseLen(was[i])!;
      String px(double of) => '${double.parse((of * l.share! + l.px).toStringAsFixed(4))}px';
      final wide = '${double.parse((room.share * l.share! * 100).toStringAsFixed(6))}vw + ${px(room.px)}';
      e.style[keys[i]] = room.share == 0
          ? px(room.px)
          : room.most == null
          ? 'calc($wide)'
          : 'min($wide, ${px(room.most!)})';
    }
    return () {
      for (final (i, (e, _)) in stated.indexed) {
        e.style[keys[i]] = was[i];
      }
    };
  }

  /// The depth of the text in [k], on the line [n], with each word on a line
  /// of its own: the most it may come to.
  double _brokenHigh(Kid k, Node n) {
    final t = k is Run ? n.text ?? _inheritedText(n) : (k as Node).text ?? _inheritedText(k);
    if (k is Run) {
      final words = k.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
      return words * _lineHeightPx(t);
    }
    if (_isAbs(k as Node) || _display(k) == 'none') return 0;
    if (_unbreakable(k)) return Emitter._textOf(k).trim().isEmpty ? 0 : _lineHeightPx(t);
    final beside = _isFlexBox(k) && !_columnFlex(k);
    var high = 0.0;
    for (final c in _inFlow(k)) {
      final h = _brokenHigh(c, k);
      high = beside ? math.max(high, h) : high + h;
    }
    return high + (_padding(k) + _border(k)).v;
  }

  X _flex(Node n, Ctx inner) {
    // The styles are the page's, which the states and the other bands are told
    // apart by, so they are as they were once the line is written.
    final restore = (n['flex-direction'] ?? 'row').startsWith('row') ? _sizeByWindow(n) : null;
    try {
      return _flexBox(n, inner, asStated: restore);
    } finally {
      restore?.call();
    }
  }

  /// The flex container [n]. A `FlexLine` resolves the percentages on it as
  /// they are stated, which [asStated] puts back.
  X _flexBox(Node n, Ctx inner, {void Function()? asStated}) {
    final dir = n['flex-direction'] ?? 'row';
    final row = dir.startsWith('row');
    final reverse = dir.endsWith('-reverse');
    // A column as deep as its items has one line, whatever `flex-wrap` says.
    final oneLine = !options.referenceOnly &&
        !row &&
        n['flex-wrap'] == 'wrap' &&
        !inner.tightH &&
        (n['max-height'] ?? 'none') == 'none' &&
        const {null, 'normal', 'stretch', 'flex-start', 'start'}.contains(n['align-content']) &&
        (_contentTall(n, flex: true) || _alignedItem(n));
    final wrap = oneLine ? 'nowrap' : n['flex-wrap'] ?? 'nowrap';
    final wrapWords = wrap.split(' ');
    final rawGap = row ? n['column-gap'] : n['row-gap'];
    final rawRunGap = row ? n['row-gap'] : n['column-gap'];
    final gap = _gap(rawGap);
    final runGap = _gap(rawRunGap);
    final gapX = _gapX(rawGap);
    final runGapX = _gapX(rawRunGap);
    final gapViewport = parseLen(rawGap)?.viewport ?? false;
    final runGapViewport = parseLen(rawRunGap)?.viewport ?? false;
    final gapShare = parseLen(rawGap)?.share;
    final runShare = wrap == 'nowrap' ? null : parseLen(rawRunGap)?.share;
    // CSS Align §4.2. Logical start/end follow the writing mode, whereas
    // FlexLine's start/end follow the (possibly reversed) flex direction.
    final mainAlign = n['justify-content'];
    final justify = switch (_bare(mainAlign)) {
      'start' when reverse => 'MainAxisAlignment.end',
      'end' when reverse => 'MainAxisAlignment.start',
      'left' when row => reverse != _rtl(n) ? 'MainAxisAlignment.end' : 'MainAxisAlignment.start',
      'right' when row => reverse != _rtl(n) ? 'MainAxisAlignment.start' : 'MainAxisAlignment.end',
      _ => _justify(mainAlign),
    };
    final align = _align(n['align-items']);
    final orderedKids = [
      for (final e in _inFlowOrdered(n))
        if (e.$1 is Node || (e.$1 as Run).text.trim().isNotEmpty) e,
    ];
    final kids = [for (final e in orderedKids) e.$1];
    final flexOrder = _hasStatefulFlexOrder(n) ? [for (final e in orderedKids) (e.$2, e.$3)] : null;
    if (!options.referenceOnly && kids.isEmpty) {
      stats.plainFlex++;
      return Call('SizedBox.shrink');
    }
    // A single anonymous item with default start alignment has no sibling
    // against which to distribute space. The paragraph itself establishes
    // its orthogonal intrinsic sizes (CSS Writing Modes 4 §§5.1, 7.3).
    // A box that scrolls its row in one band and stacks in another draws two
    // trees in any case, so neither settles how the other lowers.
    final apart = !options.referenceOnly && !row && n.id != null && _scrollsElsewhere(n);
    final lineId = apart ? '${n.id} stacked' : n.id;
    final forcedFlexLine = lineId != null && _forceFlexLineIds.contains(lineId);
    final allowFlex =
        (!options.referenceOnly || _allowChecked(n, 'flex', 'C-FLEX', 'FlexLine', 'Row/Column')) && !forcedFlexLine;
    _lineWhy[n] = null;
    if (allowFlex &&
        wrap == 'nowrap' &&
        !reverse &&
        justify == 'MainAxisAlignment.start' &&
        align == 'CrossAxisAlignment.stretch' &&
        kids.length == 1 &&
        kids.first is Run) {
      if (_textTurns(n, kids) != null) return _text(n, kids);
    }
    if (allowFlex && row && !reverse) {
      if (_flexText(n, kids, inner, justify: justify, align: align) case final text?) {
        if (lineId != null) _notePlainFlex(lineId);
        return text;
      }
    }
    final (late: latePaint, :lifts) = _shadowPaintItems(kids, row: row, gap: gap);
    for (final t in lifts) {
      _lifts[t] = true;
    }
    final hasSlotLoop = kids.any((k) => k is Node && k.hasRepeat);
    if (latePaint.isNotEmpty || lifts.isNotEmpty) {
      _lineWhy[n] = 'paint-order-lift';
    } else {
      final plain = !allowFlex || hasSlotLoop || gapShare != null || runShare != null || gapViewport || runGapViewport
          ? null
          : _plain(n, kids, row: row, reverse: reverse, wrap: wrap, gap: gap, justify: justify, align: align);
      if (plain != null) {
        if (lineId != null) _notePlainFlex(lineId);
        return plain;
      }
      if (reverse) {
        _lineWhy[n] = 'reversed-line';
        if (allowFlex && !options.referenceOnly && row && wrap == 'nowrap' && gapShare == null && !hasSlotLoop) {
          X? line({bool byWeight = false}) => _flexRow(
            n,
            kids,
            inner,
            gap: gap,
            gapX: gapX,
            gapViewport: gapViewport,
            justify: justify,
            align: align,
            reverse: true,
            byWeight: byWeight,
          );
          if (line() ?? (_policy.shares == ShareRule.byWeight ? line(byWeight: true) : null) case final r?) {
            if (lineId != null) _notePlainFlex(lineId);
            return r;
          }
        }
      } else if (wrap != 'nowrap') {
        if (allowFlex &&
            row &&
            wrap == 'wrap' &&
            gapShare == null &&
            runShare == null &&
            (!options.referenceOnly || (!gapViewport && !runGapViewport))) {
          if (_plainWrap(
            n,
            kids,
            inner,
            gap: gap,
            runGap: runGap,
            gapX: gapX,
            runGapX: runGapX,
            justify: justify,
            align: align,
          ) case final w?) {
            if (lineId != null) _notePlainFlex(lineId);
            return w;
          }
        }
        if (!(_lineWhy[n]?.startsWith('wrap') ?? false)) _lineWhy[n] = 'wrap';
      } else if (row) {
        if (allowFlex &&
            !hasSlotLoop &&
            !options.referenceOnly &&
            !reverse &&
            wrap == 'nowrap' &&
            kids.length == 1 &&
            kids.single is Node &&
            (_isFullWidthShare(kids.single as Node) ||
                ((_num((kids.single as Node)['flex-grow']) ?? 0) > 0 && _basisZero(kids.single as Node)) ||
                _display(n) == 'inline-flex')) {
          if (_singleFlexChild(n, kids.single as Node, inner, row: row, justify: justify, align: align)
              case final single?) {
            if (lineId != null) _notePlainFlex(lineId);
            return single;
          }
        }
        if (allowFlex && gapShare == null && (!options.referenceOnly || !gapViewport)) {
          X? line({bool ownFont = false, bool byWeight = false, bool inside = false}) => _flexRow(
            n,
            kids,
            inner,
            gap: gap,
            gapX: gapX,
            gapViewport: gapViewport,
            justify: justify,
            align: align,
            ownFont: ownFont,
            byWeight: byWeight,
            inside: inside,
          );
          // A word that only a font wider than its own would break.
          X? exact({bool inside = false}) =>
              line(inside: inside) ??
              (!options.referenceOnly && _lineWhy[n] == _heldToContent ? line(ownFont: true, inside: inside) : null);
          X? given() {
            if (_policy.shares != ShareRule.byWeight) return exact();
            final row = exact(inside: true);
            if (row != null) return row;
            final why = _lineWhy[n];
            if (_wrapsLarger(n, kids, gap, tightH: inner.tightH)) {
              final runs = runGap == 0 ? (gap, gapX) : (runGap, runGapX);
              final wraps = _plainWrap(
                n,
                kids,
                inner,
                gap: gap,
                runGap: runs.$1,
                gapX: gapX,
                runGapX: runs.$2,
                justify: justify,
                align: align,
              );
              if (wraps != null) return wraps;
            }
            final weighed = line(byWeight: true);
            if (weighed != null) return weighed;
            final still = _lineWhy[n], stands = exact();
            if (still != why) _lineWhy[n] = '$why: $still';
            return stands;
          }

          if (given() case final r?) {
            if (lineId != null) _notePlainFlex(lineId);
            return r;
          }
        }
      } else {
        _lineWhy[n] = 'column';
      }
      if (allowFlex && gapShare == null && (!options.referenceOnly || (!gapViewport && !reverse)) && !row && wrap == 'nowrap') {
        if (_contentColumn(
          n,
          kids,
          gap,
          gapX: gapX,
          align: align,
          justify: justify,
          tightH: inner.tightH,
          boundedH: inner.boundedH,
          reverse: reverse,
          inCell: inner.parent == Parent.flexLine,
        ) case final column?) {
          if (lineId != null) _notePlainFlex(lineId);
          return column;
        }
        if (!options.referenceOnly && !reverse && !inner.tightH && _stretchedToRow(n, kids)) {
          final why = _lineWhy[n];
          if (_contentColumn(n, kids, gap, gapX: gapX, align: align, justify: justify, tightH: true, measured: true)
              case final column? when _answersItsDepth(column)) {
            if (lineId != null) _notePlainFlex(lineId);
            return Call('IntrinsicHeight', named: {'child': column});
          }
          _lineWhy[n] = why;
        }
      } else if (!row && !reverse && wrap == 'nowrap') {
        _lineWhy[n] = allowFlex ? 'column: percentage-gap' : null;
      }
      if (allowFlex && !hasSlotLoop && !options.referenceOnly && !reverse && wrap == 'nowrap' && kids.length == 1 && kids.single is Node) {
        if (_singleFlexChild(n, kids.single as Node, inner, row: row, justify: justify, align: align)
            case final single?) {
          if (lineId != null) _notePlainFlex(lineId);
          return single;
        }
      }
    }
    asStated?.call();
    stats.flexLines++;
    _usesCssBox = true;
    if (lineId != null) _noteFlexLine(lineId);
    final why = forcedFlexLine
        ? _acrossBands(_lineBandWhy, n)
        : _lineWhy[n] ??
              (hasSlotLoop
                  ? 'repeated-items'
                  : gapShare != null || runShare != null
                  ? 'percentage-gap'
                  : 'reference-path');
    if (!forcedFlexLine) _lineBandWhy[_origin[n.id] ?? n] = why;
    X tagged(X c) => c is Call ? _cssBox(c, why) : c;
    _measuring[n] = !options.referenceOnly;
    final cells = <X>[
      for (final k in kids)
        if (k is Run)
          tagged(
            Call(
              'FlexCell',
              named: {
                'child': _text(n, [k]),
              },
            ),
          )
        else
          _wrapSlotLoop(k as Node, tagged(_cell(k, row: row, latePaint: latePaint.contains(k)))),
    ];
    _measuring[n] = null;
    // A wrapping column's automatic height depends on where max-height
    // breaks its items into lines (Flexbox §§9.3, 9.9.1). The parent cell
    // limits its final box; the line needs the same content-box limit for
    // its intrinsic measurement.
    final heightCap = !row && wrap != 'nowrap' && (n['height'] ?? 'auto') == 'auto'
        ? _bb(n, 'max-height', horizontal: false)
        : null;
    final content = n['align-content'];
    return _cssBox(
      Call(
        'FlexLine',
        named: {
          'direction': row ? null : const Lit('Axis.vertical'),
          'maxExtent': heightCap != null && heightCap.isPx
              ? nx(math.max(0, heightCap.px - (_padding(n) + _border(n)).v))
              : null,
          'reverse': reverse ? const Lit('true') : null,
          'mainAxisAlignment': justify == 'MainAxisAlignment.start' ? null : Lit(justify),
          'crossAxisAlignment': align == 'CrossAxisAlignment.stretch' ? null : Lit(align),
          'safeMainAxis': _isSafe(n['justify-content']) ? const Lit('true') : null,
          'safeCrossAxis': _isSafe(n['align-items']) ? const Lit('true') : null,
          'spacing': gapX ?? (gap == 0 ? null : nx(gap)),
          'wrap': wrap == 'nowrap' ? null : const Lit('true'),
          'spacingFraction': gapShare == null ? null : nx(gapShare),
          'runSpacingFraction': runShare == null ? null : nx(runShare),
          'reverseLines': wrapWords.contains('wrap-reverse') ? const Lit('true') : null,
          // `flex-wrap: balance` and the fewest lines it may take, `flex-line-count` (css-flexbox-2 5.2, 6.1).
          'balance': wrapWords.contains('balance') ? const Lit('true') : null,
          'lineCount': wrapWords.contains('balance') && (int.tryParse(n['flex-line-count'] ?? '') ?? 1) > 1
              ? Lit(n['flex-line-count']!)
              : null,
          'runSpacing': wrap == 'nowrap' ? null : (runGapX ?? (runGap == 0 ? null : nx(runGap))),
          'alignContent': wrap == 'nowrap' || content == null || content == 'normal' || content == 'stretch'
              ? null
              : Lit(switch (content) {
                  'center' => 'WrapAlignment.center',
                  'flex-end' || 'end' => 'WrapAlignment.end',
                  'space-between' => 'WrapAlignment.spaceBetween',
                  'space-around' => 'WrapAlignment.spaceAround',
                  'space-evenly' => 'WrapAlignment.spaceEvenly',
                  _ => 'WrapAlignment.start',
                }),
          'textDirection': _rtl(n) ? const Lit('TextDirection.rtl') : null,
          'liftScope': lifts.isEmpty ? null : const Lit('true'),
          'children': ListX(cells, flexOrder: flexOrder),
        },
      ),
      why,
    );
  }

  /// CSS 2.1 Appendix E, steps 7–8. A relatively positioned card's
  /// outer shadow can cover a later static item, even through a flex item
  /// that only sizes and aligns the card. FlexCell.z can move that whole
  /// item if all its paint belongs to the positioned phase. So does a
  /// static item that is a stacking context of z-index auto (an opacity
  /// under 1, a transform, a filter: css-color-4 15.1, css-transforms-1
  /// 3, filter-effects-1 4): it paints in the z-index 0 layer, over a later
  /// static item pulled back over it by a negative margin along the line.
  ///
  /// A stacking context inside a static item that paints (its background, a
  /// round wrapper) is lifted out of it on its own ([_lifts], css_box's
  /// Lifted), and the item's paint stays in its turn.
  ({Set<Node> late, Set<Node> lifts}) _shadowPaintItems(List<Kid> kids, {bool row = true, double gap = 0}) {
    const none = (late: <Node>{}, lifts: <Node>{});
    if (kids.length < 2) return none;
    // These declarations can size or place a wrapper but cannot paint it
    // or establish a stacking context. A decorated wrapper has two phases.
    bool onlyLayout(String key) =>
        const {
          'display',
          'box-sizing',
          'unicode-bidi',
          'scrollbar-width',
          'width',
          'height',
          'justify-content',
          'align-items',
          'align-self',
          'row-gap',
          'column-gap',
        }.contains(key) ||
        ['flex-', 'padding-', 'margin-', 'min-', 'max-'].any(key.startsWith);

    Node? late(Node item) {
      var n = item;
      while (true) {
        if (_isPositioned(n)) return n['position'] == 'relative' && _z(n) == 0 ? n : null;
        if (_stacks(n)) return (n['z-index'] ?? 'auto') == 'auto' ? n : null;
        if (n.tag != 'div' || n.kids.length != 1 || n.kids.first is! Node || !n.style.keys.every(onlyLayout)) {
          return null;
        }
        n = n.kids.first as Node;
      }
    }

    // The one stacking context of z-index auto down a chain of single
    // children that paint in place: no position, no clip, none a stacking
    // context itself.
    Node? liftable(Node item) {
      var n = item;
      while (true) {
        if (!identical(n, item) && _stacks(n) && !_isPositioned(n)) {
          return (n['z-index'] ?? 'auto') == 'auto' ? n : null;
        }
        if (_isPositioned(n) || _stacks(n) || _clips(n) || (n['z-index'] ?? 'auto') != 'auto') return null;
        final inside = [
          for (final k in n.kids)
            if (k is Node ? _display(k) != 'none' : (k as Run).text.trim().isNotEmpty) k,
        ];
        if (inside.length != 1 || inside.single is! Node) return null;
        n = inside.single as Node;
      }
    }

    double margin(Node n, String side) => parseLen(n['margin-$side'])?.px ?? 0;
    final lateItems = <Node>{}, liftItems = <Node, Node>{};
    var shadow = false, inversion = false, reach = false;
    for (final item in kids) {
      final box = item is Node ? late(item) : null;
      final lift = item is Node && box == null ? liftable(item) : null;
      if (box == null && lift == null) {
        // Pulled back over the item before it, or reached over by it.
        final back = item is Node && margin(item, row ? 'left' : 'top') < 0;
        inversion |= shadow || ((lateItems.isNotEmpty || liftItems.isNotEmpty) && (back || reach));
        reach = false;
      } else {
        if (box != null) {
          lateItems.add(item as Node);
          if (options.referenceOnly ||
              (_shadowReach(box['box-shadow'], row: row) > gap + 2.0 && _shadowShows(box['box-shadow'], row: row, gap: gap))) {
            shadow |= _drawsShadow(box['box-shadow'], inset: false);
          }
        } else {
          liftItems[item as Node] = lift!;
        }
        reach = margin(item, row ? 'right' : 'bottom') < 0;
      }
    }
    if (!inversion) return none;

    // A static sibling with independently stacked descendants cannot be
    // assigned one rank. Preserve existing z-index handling in that case.
    bool ordinary(Node n) =>
        !_isPositioned(n) && (n['z-index'] ?? 'auto') == 'auto' && !_stacks(n) && n.elementKids.every(ordinary);
    bool hasLevel(Node n) => _z(n) != 0 || n.elementKids.any(hasLevel);
    for (final item in kids.whereType<Node>()) {
      final bad = lateItems.contains(item)
          ? hasLevel(item)
          : liftItems.containsKey(item)
          ? hasLevel(item)
          : !ordinary(item);
      if (bad) return none;
    }
    return (late: lateItems, lifts: liftItems.values.toSet());
  }

  /// Whether a state makes an item of [kids] a stacking context whose shadow is
  /// seen on the item after it ([_shadowPaintItems]). The line is a `FlexLine`
  /// then, and one at rest as well, so that it stays one widget.
  bool _risesInState(List<Kid> kids, {required bool row, required double gap}) {
    const lifts = ['transform', 'scale', 'translate', 'rotate', 'filter', 'backdrop-filter', 'clip-path', 'perspective'];
    for (final k in kids.take(kids.length - 1)) {
      if (k is! Node || _isPositioned(k)) continue;
      for (final state in k.states.values) {
        final style = state.style;
        if (!lifts.any((p) => (style[p] ?? 'none') != 'none') && (_opacity(style['opacity']) ?? 1) >= 1) continue;
        final shadow = style['box-shadow'] ?? k['box-shadow'];
        if (_drawsShadow(shadow, inset: false) &&
            _shadowReach(shadow, row: row) > gap + 2.0 &&
            _shadowShows(shadow, row: row, gap: gap)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Whether a shadow of the `box-shadow` [v] is dark enough to be seen on the
  /// item [gap] past its box. A blur falls off as a Gaussian of half its radius
  /// (css-backgrounds-3 7.1.1): the last pixels it reaches hold next to none.
  static bool _shadowShows(String? v, {required bool row, required double gap}) {
    if (v == null || v == 'none') return false;
    for (final one in splitCommas(v)) {
      final parts = splitSpaces(one.trim());
      if (parts.contains('inset')) continue;
      final lens = [for (final p in parts) parseLen(p)].whereType<Len>().toList();
      if (lens.length < 2 || lens.any((l) => !l.isPx)) return true;
      final color = parts.where((p) => parseLen(p) == null).join(' ');
      final argb = color.isEmpty ? null : parseCssColor(color);
      final alpha = argb == null ? 1.0 : (argb >>> 24) / 255;
      final sigma = (lens.elementAtOrNull(2)?.px ?? 0) / 2;
      final past = gap - (row ? lens[0].px : lens[1].px) - (lens.elementAtOrNull(3)?.px ?? 0);
      // The share of the Gaussian past [past] (Abramowitz & Stegun 26.2.17).
      double tail(double z) {
        if (z < 0) return 1 - tail(-z);
        final t = 1 / (1 + 0.2316419 * z);
        return 0.3989423 *
            math.exp(-z * z / 2) *
            t *
            (0.3193815 + t * (-0.3565638 + t * (1.781478 + t * (-1.821256 + t * 1.330274))));
      }

      if (alpha * (sigma > 0 ? tail(past / sigma) : (past < 0 ? 1.0 : 0.0)) > 0.025) return true;
    }
    return false;
  }

  /// The boxes lifted out of their item to paint with the line's positioned
  /// layer (css_box's Lifted, [_shadowPaintItems]).
  static final _lifts = Expando<bool>('a stacking context lifted out of its item');

  /// Whether [n] is a stacking context by a declaration other than its
  /// position and z-index: an opacity under 1, a blend, isolation, a
  /// transform, a filter, a mask, a clip path, perspective or containment.
  bool _stacks(Node n) =>
      (_opacity(n['opacity']) ?? 1) < 1 ||
      (n['mix-blend-mode'] ?? 'normal') != 'normal' ||
      (n['isolation'] ?? 'auto') != 'auto' ||
      const [
        'transform',
        'scale',
        'translate',
        'rotate',
        'filter',
        'backdrop-filter',
        'mask-image',
        'clip-path',
        'perspective',
        'contain',
      ].any((p) => (n[p] ?? 'none') != 'none');

  /// Flexbox §9.8. A flexed column item has a definite height when either
  /// its flex basis or its container's height is definite. Carry a proven
  /// indefinite size through percentage heights and intervening block flow.
  bool _indefiniteFlexHeight(Node n) {
    final p = n.parent;
    if (p == null ||
        const {'absolute', 'fixed'}.contains(n['position']) ||
        (n['aspect-ratio'] ?? 'auto') != 'auto' ||
        _Flow._replacedTags.contains(n.tag)) {
      return false;
    }
    final h = parseLen(n['height']);
    if (h != null && !h.isAuto && h.share == null) return false;
    if (_isFlexBox(p)) {
      if (!(p['flex-direction'] ?? 'row').startsWith('column')) return false;
      final basis = parseLen(n['flex-basis']);
      if (basis != null && basis.isFixed) return false;
      return _autoBlockHeight(p) || _indefiniteFlexHeight(p);
    }
    return _display(p) == 'block' && _indefiniteFlexHeight(p);
  }

  /// A content-sized block-flow box. A min/max height does not itself
  /// establish a percentage basis (CSS Sizing §5.2).
  bool _autoBlockHeight(Node n) {
    if ((n['height'] ?? 'auto') != 'auto' || (n['aspect-ratio'] ?? 'auto') != 'auto') return false;
    // CSS 2 §10.6.4. Opposing insets can give an absolute box a definite
    // auto height. With either inset auto its height depends on content.
    if (_isAbs(n)) return (n['top'] ?? 'auto') == 'auto' || (n['bottom'] ?? 'auto') == 'auto';
    return n.parent != null && const {'block', 'flow-root', 'list-item'}.contains(_display(n.parent!));
  }

  /// A flex item: what the line needs to know about it, round its box.
  X _cell(
    Node c, {
    required bool row,
    bool block = false,
    bool latePaint = false,
    String? alignSelf,
    (double, double)? vMargin,
  }) {
    if (_bandCaches == null) return _buildCell(c, row, block, latePaint, alignSelf, vMargin);
    return _cachedBox(c, (
      row,
      block,
      latePaint,
      alignSelf,
      vMargin,
      _useNode?.id,
    ), () => _buildCell(c, row, block, latePaint, alignSelf, vMargin));
  }

  X _buildCell(Node c, bool row, bool block, bool latePaint, String? alignSelf, (double, double)? vMargin) {
    // Hidden in a closed `details`: no room, its frame and margins with it.
    if (_inClosedDetails(c)) {
      return Call('FlexCell', named: {'shrink': nx(0), 'child': _box(c, const Ctx(Parent.root))});
    }
    final grow = block ? 0.0 : (_num(c['flex-grow']) ?? 0);
    final shrink = block ? 0.0 : (_num(c['flex-shrink']) ?? 1);
    final frame = _padding(c) + _border(c);
    final frameMain = row ? frame.h : frame.v;
    var basis = block ? null : parseLen(c['flex-basis']);
    // Flexbox §7.2.3. A percentage basis in an indefinite column uses
    // content even when the item also declares a preferred height.
    if (!row && basis?.share != null && c.parent != null && _autoBlockHeight(c.parent!)) {
      basis = const Len.keyword('content');
    }
    Len? basisLen;
    double? basisShare;
    if (basis != null && basis.keyword == null) {
      final pad = _borderBox(c) ? 0.0 : frameMain;
      basisShare = basis.share;
      final sumPx = basis.px + pad;
      if (basisShare == null || sumPx != 0 || basis.viewport || basis.dart != null) {
        basisLen = basis.dart != null
            ? Len.expr(sumPx, pad == 0 ? basis.dart! : '(${basis.dart}) + ${nx(pad).render(false)}', null, basis.isNonNeg && pad >= 0)
            : Len(sumPx, null, basis.vw, basis.vh);
      }
    } else if (basis != null && basis.keyword != 'auto' && _flexKeyword(basis.keyword!) == null) {
      stats.gap('flex-basis: ${basis.keyword}');
    }
    // A sizing keyword as the basis (css-flexbox-1 7.2.3, css-sizing-3 3.2):
    // `content`, `min-content`, `max-content`, `fit-content` or `stretch`.
    var basisKw = basis?.keyword == null ? null : _flexKeyword(basis!.keyword!);
    var main = _bb(c, row ? 'width' : 'height', horizontal: row);
    var cross = _bb(c, row ? 'height' : 'width', horizontal: !row);
    // An svg's width and height attributes are its width and height
    // properties (svg2 presentation attributes), so a line does not stretch it.
    if (c.tag == 'svg') {
      // Author CSS, `auto` included, outranks the attributes.
      final (aw, ah) = _svgAttrSize(c, attrsOnly: true);
      final sw = c['width'] == null ? aw : null, sh = c['height'] == null ? ah : null;
      main ??= (row ? sw : sh) == null ? null : Len(row ? sw! : sh!);
      cross ??= (row ? sh : sw) == null ? null : Len(row ? sh! : sw!);
    }
    var minMain = _bb(c, row ? 'min-width' : 'min-height', horizontal: row);
    var maxMain = _bb(c, row ? 'max-width' : 'max-height', horizontal: row);
    var minCross = _bb(c, row ? 'min-height' : 'min-width', horizontal: !row);
    var maxCross = _bb(c, row ? 'max-height' : 'max-width', horizontal: !row);
    if (main == null) {
      if (_bbBounded(c, row ? 'width' : 'height', horizontal: row) case final bm?) {
        main = bm.preferred;
        if (bm.min != null && (minMain == null || (minMain.isPx && bm.min!.isPx && bm.min!.px > minMain.px))) {
          minMain = bm.min;
        }
        if (bm.max != null && (maxMain == null || (maxMain.isPx && bm.max!.isPx && bm.max!.px < maxMain.px))) {
          maxMain = bm.max;
        }
      }
    }
    if (cross == null) {
      if (_bbBounded(c, row ? 'height' : 'width', horizontal: !row) case final bc?) {
        cross = bc.preferred;
        if (bc.min != null && (minCross == null || (minCross.isPx && bc.min!.isPx && bc.min!.px > minCross.px))) {
          minCross = bc.min;
        }
        if (bc.max != null && (maxCross == null || (maxCross.isPx && bc.max!.isPx && bc.max!.px < maxCross.px))) {
          maxCross = bc.max;
        }
      }
    }
    final p = c.parent;
    // A content-sized row stays indefinite for its items' percentage heights
    // even when its min-height enlarges the line (CSS Sizing §5.2).
    final autoRowHeight = row && p != null && _autoBlockHeight(p);
    final unresolvedCrossSize = autoRowHeight && cross?.share != null;
    if (p != null &&
        [
          row ? cross : main,
          row ? minCross : minMain,
          row ? maxCross : maxMain,
          if (!row) basis,
        ].any((l) => l?.share != null) &&
        (autoRowHeight || _indefiniteFlexHeight(p))) {
      if (row) {
        if (cross?.share != null) cross = null;
        if (minCross?.share != null) minCross = null;
        if (maxCross?.share != null) maxCross = null;
      } else {
        if (main?.share != null) main = null;
        if (minMain?.share != null) minMain = null;
        if (maxMain?.share != null) maxMain = null;
        if (basisShare != null) {
          basisShare = null;
          basisLen = null;
        }
      }
    }
    // `min-width: 0` under content-box is the frame; the line floors the item
    // at its frame anyway, so 0 says the same.
    final explicitZeroMin = parseLen(_laid(c, row ? 'min-width' : 'min-height'))?.isZero ?? false;
    Len? margin(String s) => parseLen(c['margin-$s']);
    final ml = margin('left'), mt = margin('top'), mr = margin('right'), mb = margin('bottom');
    double mpx(Len? l) {
      if (l == null || l.keyword != null) return 0;
      if (l.dart != null) return l.px;
      return l.px + l.vw * mathViewportWidth + l.vh * mathViewportHeight;
    }
    final mtPx = vMargin?.$1 ?? mpx(mt);
    final mbPx = vMargin?.$2 ?? mpx(mb);
    final marginExprs = <String, String>{
      if (ml != null && ml.isFixed && ml.viewport) 'left': _lenX(ml).render(false),
      if (mr != null && mr.isFixed && mr.viewport) 'right': _lenX(mr).render(false),
      if (mt != null && mt.isFixed && mt.viewport && (vMargin == null || (mtPx - mpx(mt)).abs() < 1e-6))
        'top': _lenX(mt).render(false),
      if (mb != null && mb.isFixed && mb.viewport && (vMargin == null || (mbPx - mpx(mb)).abs() < 1e-6))
        'bottom': _lenX(mb).render(false),
    };
    final marginE = Edges(mpx(ml), mtPx, mpx(mr), mbPx, x: marginExprs.isEmpty ? null : marginExprs);
    // CSS Sizing 4 §3.1. Stretch fills the available dimension; a flex
    // basis of auto takes the preferred main size before flexing.
    if (main?.keyword == 'stretch' && (basis == null || basis.isAuto)) {
      if (block) {
        final container = c.parent!;
        final edge = _padding(container) + _border(container);
        // A block stretch height fills the containing block after margins
        // on edges that keep the margin inside its formatting context.
        final contained = _bfc(container);
        final top = contained || edge.t > 0;
        final bottom = contained || edge.b > 0;
        final inset = (top ? _vMargin(c, 'top') : 0.0) + (bottom ? _vMargin(c, 'bottom') : 0.0);
        main = Len(-inset, 1);
      } else {
        basisKw = 'stretch';
      }
    }
    if (cross?.keyword == 'stretch') {
      final before = row ? mt : ml, after = row ? mb : mr;
      // Horizontal percentage margins resolve against the same dimension.
      // Vertical percentage margins resolve against the containing width.
      if (!row || ((before?.share ?? 0) == 0 && (after?.share ?? 0) == 0)) {
        cross = Len(-mpx(before) - mpx(after), 1 - (before?.share ?? 0) - (after?.share ?? 0));
      }
    }
    final autoM = [ml, mt, mr, mb].map((l) => l?.isAuto ?? false).toList();
    // `text-align: -webkit-center` (and -webkit-right) on the block
    // container moves its block children as auto side margins would: the
    // legacy HTML alignment Chrome keeps (css-text-3 7.1, the -webkit- values).
    if (block && c.parent != null && (ml == null || ml.isZero) && (mr == null || mr.isZero)) {
      final p = c.parent!;
      switch ((p.text ?? _inheritedText(p))['text-align'] ?? p['text-align']) {
        case '-webkit-center':
          autoM[0] = autoM[2] = true;
        case '-webkit-right':
          autoM[0] = true;
      }
    }
    // In block flow an `auto` top or bottom margin is nothing (CSS 2.1 10.6.3).
    if (block) autoM[1] = autoM[3] = false;
    // `align-self` is a flex item's; a block box in block flow has none.
    var selfAlign = alignSelf ?? (block ? null : c['align-self']);
    if (unresolvedCrossSize) {
      final align = selfAlign == null || selfAlign == 'auto' ? p['align-items'] : selfAlign;
      // Flexbox §9.4 stretches only a computed auto cross size.
      if (align == null || align == 'normal' || align == 'stretch') selfAlign = 'flex-start';
    }
    // A width keyword (or HTML §15.5.10 rendered `<legend>`) is not stretched
    // across a column (css-flexbox-1 9.4 step 11 stretches `auto` only).
    final legendFit = !row && _isRenderedLegend(c) && (c['width'] ?? 'auto') == 'auto';
    if (!row &&
        (legendFit || const {'fit-content', '-webkit-fit-content', 'max-content', 'min-content'}.contains(c['width']))) {
      final a = selfAlign == null || selfAlign == 'auto'
          ? (block ? 'normal' : _boxParent(c)?['align-items'] ?? 'normal')
          : selfAlign;
      if (a == 'normal' || a == 'stretch') selfAlign = 'flex-start';
    }
    if (!block) {
      final own = selfAlign == null || selfAlign == 'auto' ? (_boxParent(c)?['align-items']) : selfAlign;
      if (_selfSide(c, own, row: row) case final side?) selfAlign = side;
    }
    // CSS Flexbox §4.5: only a scroll container (`overflow` hidden/scroll/auto,
    // NOT `overflow: clip` which is UA default on replaced `<img>`/`<svg>`)
    // zeroes out the automatic minimum main size.
    final clips = _isScrollContainer(c);
    X? len(double? v) => v == null ? null : nx(v);
    var child = _box(c, const Ctx(Parent.flexLine, tightW: true, tightH: true));
    if (legendFit || (!block && _shrinksAcross(c, row: row, alignSelf: alignSelf))) {
      child = _shrinkWidth(child, node: c, across: !block);
    }
    X? mainX = _cellPx(main);
    var crossX = _cellPx(cross);
    // A block of no width and a stated ratio is as wide as its height makes
    // it, or held to what its least and greatest height make (css-sizing-4
    // 5.2), rather than stretched across the column.
    X? ratioMin, ratioMax;
    final ownRatio = _statedRatio(c);
    final statedRatio = block && !row && cross == null ? ownRatio : null;
    final percentRatio =
        !row && main?.share != null && parseLen(c['height'])?.share != null && cross == null && ownRatio != null;
    if (percentRatio) {
      // While the percentage is indefinite, the block's available width
      // determines its intrinsic height through the same preferred ratio.
      child = _cssBox(
        Call('RatioBox', named: {'aspectRatio': nx(ownRatio), 'child': child}),
        'ratio-of-percentage-height',
      );
    }
    if (statedRatio != null) {
      final hh = _bb(c, 'height', horizontal: false);
      if (hh != null && hh.isPx) crossX ??= nx(hh.px * statedRatio);
      final mx = _bb(c, 'max-height', horizontal: false), mn = _bb(c, 'min-height', horizontal: false);
      // A bound the ratio transfers gives way to the box's own across
      // (css-sizing-4 5.2.1): the least width never passes `max-width`, the
      // greatest never falls under `min-width`.
      final ownMax = _bb(c, 'max-width', horizontal: true), ownMin = _bb(c, 'min-width', horizontal: true);
      final cap = ownMax != null && ownMax.isPx ? ownMax.px : double.infinity;
      final floor = ownMin != null && ownMin.isPx ? ownMin.px : 0.0;
      if (mx != null && mx.isPx) ratioMax = nx(math.max(mx.px * statedRatio, floor));
      if (mn != null && mn.isPx && mn.px > 0) ratioMin = nx(math.min(mn.px * statedRatio, cap));
    }
    // Percentage margins and padding: the line resolves them against its
    // width (frameFraction, marginFraction) and the child holds the margin
    // inside itself; a stated size along the width grows by the margin's
    // share, and by the padding's under content-box.
    var mShare = _shares(c, 'margin');
    final pShare = _shares(c, 'padding');
    // Down a block flow a percentage margin the flow has in px, collapsed
    // ([_sharePx]), is in [vMargin] already.
    if (vMargin != null) {
      mShare = Edges(
        mShare.l,
        _sharePx(c, 'top') != null ? 0 : mShare.t,
        mShare.r,
        _sharePx(c, 'bottom') != null ? 0 : mShare.b,
      );
    }
    // CSS Sizing §5.2.1: a cyclic percentage margin contributes zero
    // to intrinsic inline size, while any definite preferred width counts.
    // Resolve the inline margins outside that width, after it settles.
    final outerShare = block ? Edges(mShare.l, 0, mShare.r, 0) : mShare;
    mShare = block ? Edges(0, mShare.t, 0, mShare.b) : Edges.zero;
    final acrossShare = mShare.l + mShare.r + (_borderBox(c) ? 0 : pShare.l + pShare.r);
    double? plus(double? f, bool stated) => !stated || acrossShare == 0 ? f : (f ?? 0) + acrossShare;
    // CSS Flexbox §9.8: the cross size of a non-stretched item with
    // auto height remains indefinite for block percentage descendants.
    final line = p?.parent;
    final self = p?['align-self'];
    final alignment = self == null || self == 'auto' ? (line?['align-items'] ?? 'normal') : self;
    if (block &&
        !row &&
        main?.share != null &&
        p != null &&
        line != null &&
        !const {'absolute', 'fixed'}.contains(p['position']) &&
        _isFlexBox(line) &&
        (line['flex-direction'] ?? 'row').startsWith('row') &&
        (p['height'] ?? 'auto') == 'auto' &&
        (p['aspect-ratio'] ?? 'auto') == 'auto' &&
        alignment != 'stretch' &&
        alignment != 'normal') {
      main = null;
      mainX = null;
    }
    final mainFrac = row ? plus(main?.share, mainX != null || main?.share != null) : main?.share;
    final basisX = _cellPx(basisLen);
    final basisFrac = row ? plus(basisShare, basisX != null || basisShare != null) : basisShare;
    final crossFrac = row ? cross?.share : plus(cross?.share, crossX != null || cross?.share != null);
    // Along the line the child's own size is still asked where the cell may
    // shrink to its content (the automatic minimum, css-flexbox-1 4.5).
    final contentMin = shrink != 0 && !clips && !explicitZeroMin && !(minMain?.isFixed ?? false);
    // As narrow as an item gets that is all of one piece is as wide as it is
    // (css-flexbox-1 4.5). A `Row` of words that do not wrap answers with the
    // longest of them.
    final wholeMin =
        !options.referenceOnly &&
        row &&
        !block &&
        contentMin &&
        p != null &&
        (basis == null || basis.isAuto) &&
        main == null &&
        minMain == null &&
        maxMain == null &&
        _contentRigid(c, p, asItem: true) &&
        _holdsPhrase(c);
    // An item on a line that wraps is shorter than its content only where it
    // is alone on it. A line squeezed by less than Blink's 1/64 px layout unit
    // keeps its items together and takes the difference off each, which breaks
    // the words of one that is as wide as they are.
    final fitMin =
        row &&
        !block &&
        !wholeMin &&
        contentMin &&
        grow == 0 &&
        p != null &&
        (p['flex-wrap'] ?? 'nowrap') != 'nowrap' &&
        p.parent != null &&
        _isFlexBox(p.parent!) &&
        (basis == null || basis.isAuto) &&
        main == null &&
        minMain == null &&
        maxMain == null &&
        Emitter._textOf(c).trim().contains(RegExp(r'\s')) &&
        !_contentRigid(c, p, asItem: true);
    final saidMain = contentMin ? null : mainX;
    child = _unsized(child, width: row ? saidMain : crossX, height: row ? crossX : saidMain);
    return Call(
      'FlexCell',
      named: {
        'compressible': _compressible(c) ? const Lit('true') : null,
        'grow': grow == 0 ? null : nx(grow),
        'widthFromHeight': block && percentRatio ? const Lit('true') : null,
        // An unstretched column item with auto width gets that width from
        // its flexed height (Sizing §4.1). Stretched columns use the line's
        // width to determine their height in the child RatioBox.
        'ratio': percentRatio || !block && (row || (_shrinksAcross(c, row: row, alignSelf: alignSelf) && cross == null))
            ? len(ownRatio)
            : null,
        // As tall as its content, a column makes it no shorter.
        'shrink': wholeMin || (!row && !block && _growsFrom(c) != null)
            ? const Lit('0')
            : (shrink == 1 ? null : nx(shrink)),
        'basis': basisX,
        'basisFraction': len(basisFrac),
        'basisKeyword': basisKw == null ? null : Lit('FlexKeyword.$basisKw'),
        'mainSize': mainX,
        'mainSizeFraction': len(mainFrac),
        'crossSize': crossX,
        'crossSizeFraction': crossFrac != null
            ? nx(crossFrac)
            // A block box with auto side margins is as wide as its
            // container allows (CSS 2.1 10.3.3), the margins taking the rest.
            : (block && cross == null && (autoM[0] || autoM[2]) ? const Lit('1') : null),
        'min': explicitZeroMin ? const Lit('0') : (_cellPx(minMain)),
        'minFraction': len(minMain?.share),
        'minKeyword': fitMin ? const Lit('FlexKeyword.fitContent') : null,
        'max': _cellPx(maxMain),
        'maxFraction': len(maxMain?.share),
        'crossMin': minCross == null || minCross.isZero ? ratioMin : _cellPx(minCross),
        'crossMinFraction': len(minCross?.share),
        'crossMax': _cellPx(maxCross) ?? ratioMax,
        'crossMaxFraction': len(maxCross?.share),
        'margin': marginE.isZero ? null : _insets(marginE, prop: 'margin', of: c),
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
        'frame': frame.isZero ? null : _insets(frame, prop: 'frame', of: c),
        'frameFraction': (mShare + pShare).isZero ? null : _shareInsets(mShare + pShare),
        'marginShare': outerShare.isZero ? null : _shareInsets(outerShare),
        'marginFraction': mShare.isZero ? null : _shareInsets(mShare),
        'align': selfAlign == null || selfAlign == 'auto' ? null : Lit(_align(selfAlign)),
        'safe': _isSafe(selfAlign) ? const Lit('true') : null,
        'clips': clips ? const Lit('true') : null,
        'z': latePaint ? const Lit('1') : (_isPositioned(c) && _z(c) != 0 ? Lit('${_z(c)}') : null),
        'child': mShare.isZero
            ? child
            : Call(
                'Inset',
                named: {
                  'insets': const Lit('EdgeInsets.zero'),
                  'shares': _shareInsets(mShare),
                  'ofRoom': const Lit('true'),
                  'child': child,
                },
              ),
      },
    );
  }

  /// The ratio [c] states of its border box (`aspect-ratio` without `auto`,
  /// on a box that is no picture), where that box is the one the ratio is of:
  /// `border-box`, or no padding and border.
  double? _statedRatio(Node c) {
    if (c.tag == 'img' || c.tag == 'svg' || c.tag == 'video' || c.tag == 'canvas') return null;
    final stated = Emitter._aspectRatio(c['aspect-ratio']);
    if (stated == null || stated.$1 || (stated.$2 ?? 0) <= 0) return null;
    if (!_borderBox(c) && !(_padding(c) + _border(c)).isZero) return null;
    return stated.$2;
  }

  /// The [FlexKeyword] value a `flex-basis` keyword names, or null.
  static String? _flexKeyword(String k) => switch (k) {
    'content' => 'content',
    'min-content' => 'minContent',
    'max-content' => 'maxContent',
    'fit-content' || '-webkit-fit-content' => 'fitContent',
    'stretch' || '-webkit-fill-available' => 'stretch',
    _ => null,
  };

  /// A flex item's length in px: all of it, or the px part of a share and px
  /// (`calc(50% - 6px)`), which the line adds to the share of its room.
  X? _cellPx(Len? l) {
    if (l == null || l.keyword != null) return null;
    if (l.isFixed) return _nonNegLenX(l);
    if (l.dart != null || l.vw != 0 || l.vh != 0) return _lenX(l);
    return l.px != 0 ? nx(l.px) : null;
  }

  /// A `Row` or `Column` with `spacing`, where it provably lays out as the
  /// flex box does: one line, no reversal, every item rigid (shrink 0, no
  /// grow) with a stated length along the line, no margins, no baseline,
  /// and the items fit the box's stated length, so nothing overflows and
  /// nothing shrinks. Null where any of that is not so.
  /// Lowers a single-child non-wrapping flex wrapper (`width: 100%`, `width: auto`,
  /// `inline-flex`, or fixed-`px` child fitting inside its parent) directly to
  /// `Align`/`Center` (or bare child) without emitting `FlexLine` + `FlexCell`.
  X? _singleFlexChild(
    Node n,
    Node k,
    Ctx inner, {
    required bool row,
    required String justify,
    required String align,
  }) {
    if (identical(n, page.root) || _rtl(n) || _childShares(n)) return null;
    // Keep FlexLine/Row when another sibling can appear in another state or
    // responsive band so variant merging never forks Align vs FlexLine/Row.
    if (n.kids.any((c) => c is Node && !identical(c, k) && !_isPositioned(c) && (c.states.isNotEmpty || c.ranges.isNotEmpty))) {
      return null;
    }
    if (_inClosedDetails(k) || k['position'] == 'sticky') return null;
    if (_isPositioned(k) && _z(k) != 0) return null;
    if (k['aspect-ratio'] != null && k['aspect-ratio'] != 'auto') return null;
    if (_hasControlLine(k) || _formTags.contains(k.tag) || _embedTags.contains(k.tag)) return null;
    final overX = n['overflow-x'] ?? n['overflow'];
    final overY = n['overflow-y'] ?? n['overflow'];
    if (overX != null && !const {'visible', 'clip', 'hidden'}.contains(overX)) return null;
    if (overY != null && !const {'visible', 'clip', 'hidden'}.contains(overY)) return null;
    if (_isSafe(n['justify-content']) || _isSafe(n['align-items']) || _isSafe(k['align-self'])) return null;

    // Require non-negative px margins (auto/negative/percentage margins stay on FlexLine).
    for (final s in const ['left', 'top', 'right', 'bottom']) {
      final m = parseLen(k['margin-$s']);
      if (m == null) continue;
      if (m.keyword != null || m.share != null || m.px < 0) return null;
    }

    final maxW = parseLen(k['max-width']), minW = parseLen(k['min-width']);
    final h = parseLen(_laid(k, 'height')), maxH = parseLen(k['max-height']), minH = parseLen(_laid(k, 'min-height'));
    final fullW = _isFullWidthShare(k);
    final w = _bb(k, 'width', horizontal: true);
    final kw = parseLen(k['width']);
    final autoW = kw == null || kw.isAuto;
    final fixedPxW = w != null && w.isPx;
    final basis = parseLen(k['flex-basis']);
    final grow = _num(k['flex-grow']) ?? 0;
    if (!row && grow > 0) return null;
    if (basis != null && !basis.isAuto && !(row && grow > 0 && _basisZero(k))) return null;
    if (!fullW && !autoW && !fixedPxW) return null;
    if (row && grow > 0 && !inner.tightW && !_widthFromAbove(n, forLayout: true)) return null;

    final fullH = _isFullHeightShare(k);
    if (fullW &&
        fullH &&
        inner.tightW &&
        inner.tightH &&
        (maxW == null || maxW.keyword == 'none') &&
        (minW == null || minW.isZero || minW.isAuto) &&
        (maxH == null || maxH.keyword == 'none') &&
        (minH == null || minH.isZero || minH.isAuto) &&
        _marginEdges(k).isZero) {
      stats.plainFlows++;
      return _box(k, Ctx(Parent.column, tightW: true, tightH: true, boundedH: inner.boundedH));
    }
    if (h != null && !h.isAuto && !h.isFixed) return null;
    final fullMaxW = maxW != null && maxW.share == 1 && maxW.px == 0 && !maxW.viewport;
    if (_compressible(k) && !(fullW && h != null && h.isFixed)) return null;
    if (maxW != null && maxW.keyword != 'none' && !maxW.isFixed && !fullMaxW) return null;
    if (minW != null && !minW.isZero && !minW.isAuto) return null;
    if (maxH != null && maxH.keyword != 'none' && !maxH.isFixed) return null;
    if (minH != null && !minH.isZero && !minH.isAuto && !minH.isFixed) return null;
    if (_depthMisread(n) || _ratioLineIn(k)) return null;

    final selfRaw = _bare(k['align-self']);
    final crossEff = (selfRaw == null || selfRaw == 'auto' || selfRaw == 'normal') ? align : _align(selfRaw);
    if (crossEff == 'CrossAxisAlignment.baseline') return null;
    if (_baselineUsed(n) && !_hasRealTextBaseline(k)) return null;

    final knownW = inner.tightW || _widthFromAbove(n, forLayout: true);
    if (fullW && !knownW) return null;
    final expandW = inner.tightW || (_bb(n, 'width', horizontal: true)?.isFixed ?? false);

    // Fixed-px children (or SVGs with fixed intrinsic width) must fit inside a
    // narrower parent without clipping; otherwise CSS Flexbox lets them hang out
    // past the container rather than clamping to Align's parent width.
    final nPadBorH = (_padding(n) + _border(n)).h;
    final nW = _bb(n, 'width', horizontal: true);
    double? availRoomW() {
      if (nW != null && nW.isPx) return nW.px - nPadBorH;
      final anc = _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true);
      return anc == null ? null : anc - nPadBorH;
    }

    if (fixedPxW) {
      final outerW = w.px + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
      if (!_clips(n)) {
        final room = availRoomW();
        if (room == null || outerW > room + 0.01) return null;
      }
    } else if (autoW && k.tag == 'svg' && !_clips(n)) {
      final svgW = _svgSize(k).$1;
      if (svgW > 0) {
        final outerW = svgW + (_padding(k) + _border(k)).h + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
        final room = availRoomW();
        if (room != null && outerW > room + 0.01) return null;
      }
    } else if (autoW && row && grow == 0 && (_num(k['flex-shrink']) ?? 1) == 0 && !_clips(n) && expandW) {
      final estW = _widestItem(k, n, own: true);
      final room = availRoomW();
      if (estW == null || room == null || estW > room + 0.01) return null;
    }

    String? axisAlign(String a) => switch (a) {
      'MainAxisAlignment.start' || 'CrossAxisAlignment.start' => 'start',
      'MainAxisAlignment.center' || 'CrossAxisAlignment.center' => 'center',
      'MainAxisAlignment.end' || 'CrossAxisAlignment.end' => 'end',
      'MainAxisAlignment.spaceBetween' => 'start',
      'MainAxisAlignment.spaceAround' || 'MainAxisAlignment.spaceEvenly' => 'center',
      _ => null,
    };

    final hRaw = row ? axisAlign(justify) : (crossEff == 'CrossAxisAlignment.stretch' ? 'stretch' : axisAlign(crossEff));
    final vRaw = row ? (crossEff == 'CrossAxisAlignment.stretch' ? 'stretch' : axisAlign(crossEff)) : axisAlign(justify);
    if (hRaw == null || vRaw == null) return null;
    if (_ratioAtContent(n, [k], row: row, stretch: vRaw == 'stretch')) return null;
    // Do not drop vertical stretch when the parent has a min/fixed height and child has auto height.
    final nMinH = parseLen(_laid(n, 'min-height'));
    final nFixedH = _bb(n, 'height', horizontal: false);
    final nHasH = inner.tightH ||
        (nFixedH?.isFixed ?? false) ||
        (nMinH != null && !nMinH.isAuto && !nMinH.isZero);
    if (vRaw == 'stretch' && nHasH && (h == null || h.isAuto)) return null;

    // Guard fixed-height non-clipping parent so taller child content at 1.0x or
    // 1.5x Dynamic Type cannot cause RenderFlex/Align clipping or overflow.
    if (nFixedH != null && nFixedH.isPx && !_clips(n)) {
      final roomH = nFixedH.px - (_padding(n) + _border(n)).v;
      final minH1 = _minItemHeight(k);
      final minH15 = _larger(() => _minItemHeight(k));
      if (minH1 == null || minH1 > roomH + 0.01 || minH15 == null || minH15 > roomH + 0.01) return null;
    }

    final hPos = hRaw == 'stretch' ? 'start' : hRaw;
    final vPos = vRaw == 'stretch' ? 'start' : vRaw;
    final alignment = switch ((vPos, hPos)) {
      ('start', 'start') => 'Alignment.topLeft',
      ('start', 'center') => 'Alignment.topCenter',
      ('start', 'end') => 'Alignment.topRight',
      ('center', 'start') => 'Alignment.centerLeft',
      ('center', 'center') => 'Alignment.center',
      ('center', 'end') => 'Alignment.centerRight',
      ('end', 'start') => 'Alignment.bottomLeft',
      ('end', 'center') => 'Alignment.bottomCenter',
      ('end', 'end') => 'Alignment.bottomRight',
      _ => 'Alignment.topLeft',
    };

    final hasCapW = maxW != null && maxW.isFixed;
    final childFillsW =
        fullW ||
        (row && grow > 0 && expandW && !fixedPxW) ||
        (!row && crossEff == 'CrossAxisAlignment.stretch' && expandW && !fixedPxW);
    final childTightW = childFillsW && !hasCapW && alignment == 'Alignment.topLeft';
    _plainRowNodes.add(n);
    X child;
    try {
      child = _box(
        k,
        Ctx(
          childFillsW ? Parent.column : (row ? Parent.row : Parent.column),
          tightW: childTightW,
          fillW: childFillsW && !childTightW,
        ),
      );
    } finally {
      _plainRowNodes.remove(n);
    }
    if (!childFillsW && !fixedPxW && !_contentWide(child)) {
      if (_unmeasured(child)) return null;
      child = Emitter._wrapInsideSticky(child, (innerC) => Call('IntrinsicWidth', named: {'child': innerC}));
    }
    final m = _marginEdges(k);
    if (!m.isZero) {
      child = Call('Padding', named: {'padding': _insets(m, prop: 'margin', of: k), 'child': child});
    }
    stats.plainFlex++;
    final nMinW = parseLen(n['min-width']);
    final nHasMinW = nMinW != null && !nMinW.isAuto && !nMinW.isZero;
    if (!expandW &&
        !nHasH &&
        !nHasMinW &&
        alignment == 'Alignment.topLeft' &&
        _padding(n).isZero &&
        _border(n).isZero &&
        (childFillsW || fixedPxW || _contentWide(child))) {
      return child;
    }
    if (alignment == 'Alignment.topLeft' && childTightW && !nHasH) return child;
    if (alignment == 'Alignment.center' && expandW && nHasH) return Call('Center', named: {'child': child});
    return Call(
      'Align',
      named: {
        'alignment': Lit(alignment),
        if (!expandW) 'widthFactor': nx(1),
        if (!nHasH) 'heightFactor': nx(1),
        'child': child,
      },
    );
  }

  X? _plain(
    Node n,
    List<Kid> kids, {
    required bool row,
    required bool reverse,
    required String wrap,
    required double gap,
    required String justify,
    required String align,
  }) {
    if (reverse || wrap != 'nowrap' || kids.isEmpty) return null;
    if (align == 'CrossAxisAlignment.baseline') return null;
    // A Row reads the ambient Directionality, which the page does not set.
    if (_rtl(n)) return null;
    if (_childShares(n)) return null;
    if (n == page.root) return null;
    final box = _bb(n, row ? 'width' : 'height', horizontal: row);
    if (box == null || !box.isPx) return null;
    final frame = _padding(n) + _border(n);
    final room = box.px - (row ? frame.h : frame.v);
    // Flutter holds a child to the box across it, where CSS lets it hang out.
    final crossBox = _bb(n, row ? 'height' : 'width', horizontal: !row);
    final crossRoom = crossBox != null && crossBox.isPx ? crossBox.px - (row ? frame.v : frame.h) : null;
    var used = gap * (kids.length - 1);
    var allCross = true;
    for (final k in kids) {
      if (k is! Node) return null;
      if ((_num(k['flex-shrink']) ?? 1) != 0 || (_num(k['flex-grow']) ?? 0) != 0) return null;
      final basis = parseLen(k['flex-basis']);
      if (basis != null && !basis.isAuto) return null;
      for (final s in ['left', 'top', 'right', 'bottom']) {
        final m = parseLen(k['margin-$s']);
        if (m != null && !m.isZero) return null;
      }
      if (k['align-self'] != null && k['align-self'] != 'auto') return null;
      if (k['order'] != null && k['order'] != '0') return null;
      if (k['min-width'] != null || k['max-width'] != null || _laid(k, 'min-height') != null || k['max-height'] != null) {
        return null;
      }
      final replaced = k.tag == 'svg' || tagHooks.contains(k.tag);
      final svg = k.tag == 'svg' ? _svgSize(k) : null;
      final m = _bb(k, row ? 'width' : 'height', horizontal: row);
      final c = _bb(k, row ? 'height' : 'width', horizontal: !row);
      final mainPx = m != null && m.isPx ? m.px : (svg == null ? null : (row ? svg.$1 : svg.$2));
      if (mainPx == null) return null;
      if ((m != null && m.share != null) || (c != null && c.share != null)) return null;
      final crossPx = c != null && c.isPx ? c.px : (svg == null ? null : (row ? svg.$2 : svg.$1));
      if (crossPx != null && (crossRoom == null || crossPx > crossRoom + 0.01)) return null;
      if ((c == null || !c.isPx) && !replaced) allCross = false;
      used += mainPx;
    }
    if (used > room + 0.01) return null;
    var cross = align;
    if (align == 'CrossAxisAlignment.stretch') {
      if (!allCross) return null;
      cross = 'CrossAxisAlignment.start';
    }
    stats.plainFlex++;
    return Call(
      row ? 'Row' : 'Column',
      named: {
        'mainAxisAlignment': justify == 'MainAxisAlignment.start' ? null : Lit(justify),
        'crossAxisAlignment': cross == 'CrossAxisAlignment.center' ? null : Lit(cross),
        'spacing': gap == 0 ? null : nx(gap),
        'children': ListX(
          [for (final k in kids) _box(k as Node, Ctx(row ? Parent.row : Parent.column))],
          flexOrder: _hasStatefulFlexOrder(n)
              ? [
                  for (final e in _inFlowOrdered(n))
                    if (e.$1 is Node || (e.$1 as Run).text.trim().isNotEmpty) (e.$2, e.$3),
                ]
              : null,
        ),
      },
    );
  }

  /// A wrapping flex row whose items do not flex-grow/shrink into shared line
  /// space, emitted as standard Flutter [Wrap].
  X? _plainWrap(
    Node n,
    List<Kid> kids,
    Ctx inner, {
    required double gap,
    required double runGap,
    X? gapX,
    X? runGapX,
    required String justify,
    required String align,
  }) {
    Null no(String why) {
      _lineWhy[n] = 'wrap: $why';
      return null;
    }

    if (kids.isEmpty || identical(n, page.root)) return no('page-root');
    if (_rtl(n)) return no('right-to-left');
    if (_childShares(n)) return no('percentage-spacing');
    // Flutter's RenderWrap.computeMaxIntrinsicWidth omits `spacing`, so a Wrap
    // with non-zero spacing inside an IntrinsicWidth / FlexLine / auto Grid
    // track under-reports its width and wraps prematurely. `FlexCell` and
    // `TrackCell` pass `tightW: true` even when the cell is intrinsically sized,
    // so require `_widthFromAbove` for those parents.
    final knownW =
        (inner.tightW && inner.parent != Parent.flexLine) ||
        (!options.referenceOnly && _widthFromAbove(n, forLayout: true));
    // Flutter's `RenderWrap.computeMaxIntrinsicWidth` omits `spacing`: never
    // lower a wrapping flex row with non-zero gap to `Wrap` when `!knownW` and
    // an ancestor may measure its intrinsic width (or when its trailing edge
    // shows).
    if (!knownW &&
        (gap != 0 || gapX != null) &&
        (options.referenceOnly ||
            gap == 0 ||
            (_hasMaxIntrinsicAncestor(n) && !_widerBeside(n, kids, gap)) ||
            !_endsUnseen(n, kids, gap))) {
      return no(_hasMaxIntrinsicAncestor(n) ? 'wrap-gap-intrinsic' : 'visible-end');
    }
    // Nested wrapping flex inside a multi-item `Wrap`: Flutter's inner `Wrap`
    // shrink-wraps to its widest run after wrapping instead of reporting CSS
    // Flexbox §9.9.1's max-content hypothetical main size, letting siblings sit
    // beside a 2-line inner `Wrap` instead of wrapping below it.
    bool hasWrappingFlexChild(Node k) {
      var cur = k;
      for (var depth = 0; depth < 3; depth++) {
        final d = _display(cur);
        if ((d == 'flex' || d == 'inline-flex') && !_columnFlex(cur) && (cur['flex-wrap'] ?? 'nowrap') != 'nowrap') {
          return true;
        }
        final cw = _bb(cur, 'width', horizontal: true);
        if (cw != null && cw.isPx) return false;
        final flow = [
          for (final c in _inFlow(cur))
            if (c is Node || (c as Run).text.trim().isNotEmpty) c,
        ];
        if (flow.length != 1 || flow.single is! Node) return false;
        cur = flow.single as Node;
      }
      return false;
    }

    if (kids.length >= 2 && kids.any((k) => k is Node && hasWrappingFlexChild(k))) {
      return no('nested-wrap');
    }
    if (options.referenceOnly && _baselineUsed(n)) return no('baseline-used');
    final ac = n['align-content'] ?? 'normal';
    if (!const {'normal', 'stretch', 'flex-start', 'start'}.contains(ac)) return no('aligned-runs');
    final over = n['overflow-x'] ?? n['overflow'];
    if (over != null && !const {'visible', 'clip', 'hidden'}.contains(over)) return no('scrolls');
    if (_isSafe(n['justify-content']) || _isSafe(n['align-items'])) return no('safe-alignment');
    final wrapAlign = switch (justify) {
      'MainAxisAlignment.start' => 'WrapAlignment.start',
      'MainAxisAlignment.end' when knownW => 'WrapAlignment.end',
      'MainAxisAlignment.center' when knownW => 'WrapAlignment.center',
      'MainAxisAlignment.spaceBetween' when knownW => 'WrapAlignment.spaceBetween',
      'MainAxisAlignment.spaceAround' when knownW => 'WrapAlignment.spaceAround',
      'MainAxisAlignment.spaceEvenly' when knownW => 'WrapAlignment.spaceEvenly',
      _ => null,
    };
    if (wrapAlign == null) return no('justified-unknown-width');
    bool uniformWrapItem(Kid k) {
      if (k is Run) return true;
      final kn = k as Node;
      final h = _bb(kn, 'height', horizontal: false);
      if (h != null && h.isFixed) return true;
      final kd = _display(kn);
      if (const {'inline', 'inline-block', 'inline-flex', 'inline-grid'}.contains(kd)) return true;
      if (const {'button', 'a', 'span', 'img', 'svg', 'label'}.contains(kn.tag)) return true;
      return _shortRigid(kn);
    }

    final heightStated = [
      for (final k in kids) k is Node && (_bb(k, 'height', horizontal: false)?.isFixed ?? false),
    ];
    bool allSameStaticWrapHeight() {
      double? commonH;
      for (var i = 0; i < kids.length; i++) {
        final k = kids[i];
        double? ih;
        if (heightStated[i]) {
          final kn = k as Node;
          final kh = _bb(kn, 'height', horizontal: false);
          final baseH = kh != null && kh.isPx ? kh.px : (kn.tag == 'svg' ? _svgAttrSize(kn, attrsOnly: true).$2 : null);
          if (baseH != null) ih = baseH + _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom');
        } else if (k is Run) {
          if (!k.text.contains('\n')) ih = _lineHeightPx(n.text ?? _inheritedText(n));
        } else {
          final kn = k as Node;
          final th = _textHigh(kn);
          final txt = Emitter._textOf(kn).trim();
          if (th != null && (_unbreakable(kn) || (txt.length <= 24 && !txt.contains('\n')))) {
            ih = th + _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom');
          }
        }
        if (ih == null) return false;
        if (commonH == null) {
          commonH = ih;
        } else if ((ih - commonH).abs() > 0.1) {
          return false;
        }
      }
      return commonH != null;
    }

    final wrapCross = switch (align) {
      'CrossAxisAlignment.start' => 'WrapCrossAlignment.start',
      'CrossAxisAlignment.center' => 'WrapCrossAlignment.center',
      'CrossAxisAlignment.end' => 'WrapCrossAlignment.end',
      'CrossAxisAlignment.stretch'
          when !options.referenceOnly &&
              (kids.every(uniformWrapItem) ||
                  _stretchUnseen(n, kids, heightStated, tightH: false) ||
                  allSameStaticWrapHeight()) =>
        'WrapCrossAlignment.start',
      _ => null,
    };
    if (wrapCross == null) return no('cross-stretch-or-baseline');
    final children = <X>[];
    for (final k in kids) {
      if (k is Run) {
        if (options.referenceOnly) return no('text-run-item');
        children.add(_text(n, [k]));
        continue;
      }
      final kn = k as Node;
      // An item of the line's whole width has a line to itself.
      final whole = !options.referenceOnly &&
          knownW &&
          _fillsWidth(kn) &&
          _pxOf(kn, 'margin-left') == 0 &&
          _pxOf(kn, 'margin-right') == 0 &&
          (kn['max-width'] ?? 'none') == 'none' &&
          !kn.hasRepeat &&
          kn.slotExpr == null;
      if (_itemApart(kn, allowWholeWidth: whole) case final why?) return no(why);
      if (whole && align == 'CrossAxisAlignment.stretch' && !_stretchUnseen(n, kids, heightStated, tightH: false)) {
        return no('cross-stretch');
      }
      if ((_num(kn['flex-grow']) ?? 0) != 0) return no('growing-item');
      final basis = parseLen(kn['flex-basis']);
      if (basis != null && !basis.isAuto) return no('stated-basis');
      if ((_compressible(kn) && !whole) || kn['position'] == 'sticky') return no('percentage-picture-or-sticky');
      final w = parseLen(kn['width']);
      if (w != null && w.share != null && !whole) return no('percentage-size');
      final kd = _display(kn);
      final selfSized = (w != null && w.isPx) ||
          const {'inline', 'inline-block', 'inline-flex', 'inline-grid'}.contains(kd) ||
          const {'img', 'svg', 'button', 'input', 'select', 'label'}.contains(kn.tag);
      if (!selfSized && _Grid._hasStickyOrScroll(kn)) return no('scrolling-item');
      final m = _marginEdges(kn);
      for (final side in const ['left', 'top', 'right', 'bottom']) {
        final ml = parseLen(kn['margin-$side']);
        if (ml != null && (ml.keyword == 'auto' || ml.share != null || ml.px < 0)) return no('auto-or-negative-margin');
      }
      if (!options.referenceOnly) _plainRowNodes.add(n);
      X child;
      try {
        child = _box(kn, whole ? const Ctx(Parent.row, tightW: true) : const Ctx(Parent.row));
      } finally {
        _plainRowNodes.remove(n);
      }
      if (whole) {
        child = Call('SizedBox', named: {'width': const Lit('double.infinity'), 'child': child});
      } else if (!selfSized && kn.slotExpr == null && !_contentWide(child)) {
        if (_unmeasured(child)) return no('built-by-constraints');
        child = Emitter._wrapInsideSticky(child, (inner) => Call('IntrinsicWidth', named: {'child': inner}));
      }
      if (!m.isZero) child = Emitter._wrapInsideSticky(child, (inner) => _pad(m, inner));
      children.add(_wrapSlotLoop(kn, child));
    }
    stats.plainFlex++;
    return Call(
      'Wrap',
      named: {
        'alignment': wrapAlign == 'WrapAlignment.start' ? null : Lit(wrapAlign),
        'crossAxisAlignment': wrapCross == 'WrapCrossAlignment.start' ? null : Lit(wrapCross),
        'spacing': gapX ?? (gap == 0 ? null : nx(gap)),
        'runSpacing': runGapX ?? (runGap == 0 ? null : nx(runGap)),
        'children': ListX(
          children,
          flexOrder: _hasStatefulFlexOrder(n)
              ? () {
                  final ord = [
                    for (final e in _inFlowOrdered(n))
                      if (e.$1 is Node || (e.$1 as Run).text.trim().isNotEmpty) (e.$2, e.$3),
                  ];
                  return ord.length == children.length ? ord : null;
                }()
              : null,
        ),
      },
    );
  }

  static final _lineWhy = Expando<String>('why a line is a FlexLine');

  /// [_lineWhy] as another width band has it, by the element of every band.
  static final _lineBandWhy = Expando<String>('why a line is a FlexLine in a band');

  /// The boxes that are a `FlexLine`, while what is in them is built: it asks
  /// each of its cells for its size before it lays them out.
  static final _measuring = Expando<bool>('a FlexLine being built');

  /// A flex row whose one item is a run of text, as an `Align`: the
  /// anonymous item (css-flexbox-1 4) is as wide as its text, or as the line
  /// lets it be (9.2, 9.7), placed along the line by justify-content and
  /// across it by align-items, at the top where it is stretched (9.4 step
  /// 11), as FlexLine places it. A line handed no width or height is as long
  /// or as deep as its item, as a FlexLine is. A tab or a link of
  /// `display: flex; align-items: center`.
  X? _flexText(Node n, List<Kid> kids, Ctx inner, {required String justify, required String align}) {
    if (kids.length != 1 || kids.first is! Run) return null;
    if (identical(n, page.root) || _rtl(n)) return null;
    final turns = _textTurns(n, kids);
    if (turns == null && _writingMode(n) != 'horizontal-tb') return null;
    final over = n['overflow-x'] ?? n['overflow'];
    if (over != null && !const {'visible', 'clip', 'hidden'}.contains(over)) return null;
    if (_isSafe(n['justify-content']) || _isSafe(n['align-items'])) return null;
    // A row runs along its lines of text, and its cross axis the way they
    // follow one another (css-flexbox-1 5.1): down the page and to the left
    // under `vertical-rl`, up it and to the right under `sideways-lr`.
    final (mainStart, mainEnd) = turns == null ? ('left', 'right') : (turns == 3 ? ('bottom', 'top') : ('top', 'bottom'));
    final (crossStart, crossEnd) =
        turns == null ? ('top', 'bottom') : (_writingMode(n).endsWith('-lr') ? ('left', 'right') : ('right', 'left'));
    final main = switch (justify) {
      'MainAxisAlignment.center' || 'MainAxisAlignment.spaceAround' || 'MainAxisAlignment.spaceEvenly' => 'center',
      'MainAxisAlignment.end' => mainEnd,
      _ => mainStart,
    };
    final cross = switch (align) {
      'CrossAxisAlignment.center' => 'center',
      'CrossAxisAlignment.end' => crossEnd,
      _ => crossStart,
    };
    final (x, y) = turns == null ? (main, cross) : (cross, main);
    final name = y == 'center'
        ? (x == 'center' ? 'center' : 'center${x[0].toUpperCase()}${x.substring(1)}')
        : '$y${x[0].toUpperCase()}${x.substring(1)}';
    stats.plainFlex++;
    return Call(
      'Align',
      named: {
        'alignment': Lit('Alignment.$name'),
        'widthFactor': inner.tightW ? null : const Lit('1'),
        'heightFactor': inner.tightH ? null : const Lit('1'),
        // The item is as wide as its text, as FlexLine lays it out.
        'child': () {
          final txt = _text(n, [kids.first as Run]);
          return (!options.referenceOnly && _contentWide(txt)) || _unmeasured(txt)
              ? txt
              : Call('IntrinsicWidth', named: {'child': txt});
        }(),
      },
    );
  }

  /// A flex row as a `Row`, where its declarations alone say it lays out as
  /// a FlexLine does, whatever its content (css-flexbox-1 9.7):
  /// - each rigid item ([_Along.rigid]) is a plain child at its own width: an
  ///   `auto` one at its max-content width (9.2 step 3), [IntrinsicWidth];
  /// - one growing item among rigid ones takes what they leave, as an
  ///   [Expanded] does; several share it by their factors alone where each
  ///   has a basis of 0, a least width of 0 and no margin along the line;
  /// - one item that may shrink among rigid ones is [Flexible], loose: as
  ///   wide as its content, and no wider than what the others leave.
  /// Two items that may shrink, or one that grows beside one that shrinks,
  /// share the room by their sizes, which only a FlexLine does. Why a line
  /// stays one is kept for the emit stats ([_lineWhy]).
  X? _flexRow(
    Node n,
    List<Kid> kids,
    Ctx inner, {
    required double gap,
    X? gapX,
    bool gapViewport = false,
    required String justify,
    required String align,
    bool reverse = false,
    bool ownFont = false,
    bool byWeight = false,
    bool inside = false,
  }) {
    Null no(String why) {
      _lineWhy[n] = why;
      return null;
    }

    if (kids.isEmpty) return no('no-items');
    // Laid out from the right: what tells its two ends apart stays a FlexLine.
    if (reverse &&
        (const {'auto', 'scroll'}.contains(n['overflow-x']) ||
            kids.any(
              (k) =>
                  k is Node &&
                  (const {'left', 'right'}.any((s) => k['margin-$s'] == 'auto') || _pxOf(k, 'margin-left') < 0),
            ))) {
      return no('reversed-line');
    }
    if (identical(n, page.root)) return no('page-root');
    if (options.referenceOnly && align == 'CrossAxisAlignment.baseline') return no('baseline-aligned');
    if (_rtl(n)) return no('right-to-left');
    if (_childShares(n)) return no('percentage-spacing');
    if (_baselineUsed(n) &&
        (options.referenceOnly ||
            (kids.length >= 2 &&
                kids.first is Node &&
                align != 'CrossAxisAlignment.baseline' &&
                Emitter._textOf(kids.first as Node).trim().isEmpty))) {
      return no('first-item-baseline');
    }
    final overX = n['overflow-x'] ?? n['overflow'];
    final overY = n['overflow-y'] ?? n['overflow'];
    final horizScroll = !options.referenceOnly &&
        justify == 'MainAxisAlignment.start' &&
        const {'auto', 'scroll'}.contains(overX) &&
        !const {'auto', 'scroll'}.contains(overY) &&
        !_holdsSticky(n) &&
        !n.elementKids.any(_Grid._hasStickyOrScroll);
    if (!horizScroll && overX != null && !const {'visible', 'clip', 'hidden'}.contains(overX)) {
      return no('scrolls');
    }
    final cg = n['column-gap'];
    if (cg != null &&
        cg != 'normal' &&
        !(options.referenceOnly ? (parseLen(cg)?.isPx ?? false) : (parseLen(cg)?.isFixed ?? false))) {
      return no('gap-not-px');
    }
    // `FlexCell` passes `tightW: true` even when the cell is intrinsically sized,
    // so require `_widthFromAbove` for `Parent.flexLine` (matching `_plainWrap`).
    final wideAsItems = !options.referenceOnly && _wideAsItems(n);
    final knownW = !horizScroll &&
        !wideAsItems &&
        ((inner.tightW && inner.parent != Parent.flexLine) ||
            (!options.referenceOnly && _widthFromAbove(n, forLayout: true)));
    // Segmented percentage-width row (e.g. stacked progress/allocation bar:
    // `width: 24%`, `18%`, `14%`, ... summing to `<= 100%`):
    // - with zero gap: `Row(children: [Expanded(flex: ...), ..., Spacer(flex: ...)])`;
    // - with fixed gap and `totalShare <= 0.90`: `LayoutBuilder` + `Row(spacing: gap)`
    //   with exact `SizedBox(width: box.maxWidth * share)` segments.
    if (!options.referenceOnly &&
        !byWeight &&
        !reverse &&
        knownW &&
        !gapViewport &&
        !horizScroll &&
        (gap == 0 ||
            const {
              'MainAxisAlignment.start',
              'MainAxisAlignment.center',
              'MainAxisAlignment.end',
            }.contains(justify)) &&
        const {'CrossAxisAlignment.stretch', 'CrossAxisAlignment.start', 'CrossAxisAlignment.center', 'CrossAxisAlignment.end'}.contains(align)) {
      final shareNodes = <Node>[];
      final shares = <double>[];
      var totalShare = 0.0;
      var okShares = true;
      for (final k in kids) {
        if (k is! Node ||
            k.hasRepeat ||
            _pictureTags.contains(k.tag) ||
            _itemApart(k, allowUniformZ: kids.length == 1, allowWidthShare: true) != null ||
            (_num(k['flex-grow']) ?? 0) != 0 ||
            k['margin-left'] == 'auto' ||
            k['margin-right'] == 'auto' ||
            _pxOf(k, 'margin-left') != 0 ||
            _pxOf(k, 'margin-right') != 0 ||
            (!_borderBox(k) && (_padding(k) + _border(k)).h != 0)) {
          okShares = false;
          break;
        }
        final self = _bare(k['align-self']);
        if (self != null && self != 'auto' && self != 'normal' && _align(self) != align) {
          okShares = false;
          break;
        }
        final minW = parseLen(k['min-width']);
        final maxW = parseLen(k['max-width']);
        if ((minW != null && !minW.isAuto && !minW.isZero) || (maxW != null && maxW.keyword != 'none')) {
          okShares = false;
          break;
        }
        final b = parseLen(k['flex-basis']);
        final w = parseLen(k['width']);
        final Len? basisLen = (b != null && !b.isAuto) ? b : w;
        if (basisLen == null ||
            basisLen.keyword != null ||
            basisLen.share == null ||
            basisLen.px != 0 ||
            basisLen.viewport ||
            basisLen.share! <= 0) {
          okShares = false;
          break;
        }
        shareNodes.add(k);
        shares.add(basisLen.share!);
        totalShare += basisLen.share!;
      }
      final nw = _bb(n, 'width', horizontal: true);
      final hasFixedOwnW = nw != null && nw.isPx && !n.ranges.any((r) => r.style.containsKey('width'));
      final nMaxW = parseLen(n['max-width']);
      final hasOwnMaxW =
          (nMaxW != null && nMaxW.keyword != 'none') || n.ranges.any((r) => r.style.containsKey('max-width'));
      final ancestorMayShrink = () {
        for (Node? cur = n; cur != null; cur = cur.parent) {
          if (cur['position'] == 'fixed') break;
          final p = cur.parent;
          if (p == null) break;
          if (cur['position'] == 'absolute') {
            final cw = _bb(cur, 'width', horizontal: true);
            if (cw != null && cw.isPx && (cur['max-width'] ?? 'none') == 'none') break;
            continue;
          }
          final pd = _display(p);
          if ((_isFlexBox(p) && !_columnFlex(p) && (_num(cur['flex-shrink']) ?? 1) != 0) ||
              const {'grid', 'inline-grid', 'table', 'inline-table', 'table-cell'}.contains(pd)) {
            return true;
          }
          if (!identical(cur, n)) {
            final cmw = parseLen(cur['max-width']);
            if ((cmw != null && cmw.keyword != 'none') || cur.ranges.any((r) => r.style.containsKey('max-width'))) {
              return true;
            }
            if (cur.ranges.any((r) => r.style.containsKey('width'))) return true;
          }
        }
        return false;
      }();
      final ancCap = _ancestorRoomW(n, allowRootFloor: false, bandFloor: true);
      final safeFixedOwnW =
          hasFixedOwnW && !hasOwnMaxW && !ancestorMayShrink && (ancCap == null || ancCap >= nw.px - 0.5);
      final nMinW = parseLen(n['min-width']);
      final hasFixedMinW =
          nMinW != null && nMinW.isPx && !n.ranges.any((r) => r.style.containsKey('min-width'));
      final nInsetH = (_padding(n) + _border(n)).h;
      final totalGap = gap * math.max(0, shareNodes.length - 1);
      final double? guaranteedMinW = () {
        if (safeFixedOwnW) return nw.px - nInsetH;
        if (hasOwnMaxW || ancestorMayShrink) return null;
        if (hasFixedMinW) return nMinW.px - nInsetH;
        if (!_widthFromAbove(n, forLayout: true)) return null;
        final isFullW = nw == null || nw.isAuto || _isFullWidthShare(n);
        if (ancCap != null) {
          final double? ownShare = isFullW
              ? 1.0
              : (nw.share != null &&
                        nw.px == 0 &&
                        !nw.viewport &&
                        !n.ranges.any((r) => r.style.containsKey('width'))
                    ? nw.share
                    : null);
          return ownShare == null ? null : ancCap * ownShare - nInsetH;
        }
        if (!isFullW) return null;
        if (totalShare >= 1.0 - 1e-4 || totalGap / (1.0 - totalShare) > 32.0) return null;
        final rootFloor = _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true);
        return rootFloor == null ? null : rootFloor - nInsetH;
      }();
      // Shares that with the gaps come to more than the line give up what is
      // over by their inner sizes (css-flexbox-1 9.7), and keep their
      // proportions where their padding and borders are in proportion too.
      double frameOf(int i) => (_padding(shareNodes[i]) + _border(shareNodes[i])).h / shares[i];
      bool hasWiderFixedInner(Node k, double maxW, [int depth = 0]) {
        if (depth > 4 || _scrollsOn(k, 'x') || _clips(k)) return false;
        for (final c in _inFlow(k)) {
          if (c is! Node) continue;
          final cw = _bb(c, 'width', horizontal: true);
          final cmw = _bb(c, 'min-width', horizontal: true);
          final cMar = _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
          if (cw != null && cw.isPx && cw.px + cMar > maxW + 0.5) return true;
          if (cmw != null && cmw.isPx && cmw.px + cMar > maxW + 0.5) return true;
          if (c.tag == 'svg' && cw == null) {
            final sw = _svgSize(c).$1;
            if (sw > 0 && sw + (_padding(c) + _border(c)).h + cMar > maxW + 0.5) return true;
          }
          final innerMax = math.max(0.0, maxW - (_padding(c) + _border(c)).h - cMar);
          if (hasWiderFixedInner(c, innerMax, depth + 1)) return true;
        }
        return false;
      }
      final squeezedRowW = () {
        if (safeFixedOwnW) return nw.px - nInsetH;
        final anc = _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true);
        if (options.referenceOnly) return anc == null ? 320.0 - nInsetH : anc - nInsetH;
        // Of a line of no known width there are no shares to tell.
        final known = anc == null ? _lineRoom(n, own: true, shrunk: true) : anc - nInsetH;
        return known == null || known.isInfinite ? 0.0 : known;
      }();
      final squeezedShares = okShares &&
          totalShare >= 1.0 - 1e-4 &&
          squeezedRowW > totalGap &&
          shareNodes.indexed.every(
            (e) {
              if ((_num(e.$2['flex-shrink']) ?? 1) != 1) return false;
              if (!(_leastZero(e.$2, row: true) || _inFlow(e.$2).isEmpty)) return false;
              if ((frameOf(e.$1) - frameOf(0)).abs() >= 0.01) return false;
              if (_inFlow(e.$2).isEmpty) return true;
              final itemShareW = (squeezedRowW - totalGap) * (shares[e.$1] / totalShare) -
                  (_padding(e.$2) + _border(e.$2)).h;
              return itemShareW > 0 && !hasWiderFixedInner(e.$2, itemShareW);
            },
          );
      final gappedFits = gap > 0 &&
          totalShare <= 0.90 &&
          totalGap <= 24.0 &&
          guaranteedMinW != null &&
          guaranteedMinW > 0 &&
          guaranteedMinW * totalShare + totalGap <= guaranteedMinW - 0.5;
      final statedH = [
        for (final kn in shareNodes)
          (_bb(kn, 'height', horizontal: false)?.isFixed ?? false),
      ];
      final hasCrossLimit = shareNodes.any((kn) {
        final mh = parseLen(kn['max-height']);
        if (mh != null && mh.keyword != 'none') return true;
        final minh = parseLen(_laid(kn, 'min-height'));
        if (minh != null && !minh.isAuto && !minh.isZero) return true;
        if (kn.ranges.any(
          (r) =>
              r.style.containsKey('max-height') ||
              r.style.containsKey('min-height') ||
              r.style.containsKey('height'),
        )) {
          return true;
        }
        return false;
      });
      final stretchA = 'CrossAxisAlignment.stretch';
      final mixedStretchH = align == stretchA && (hasCrossLimit || (statedH.any((s) => s) && !statedH.every((s) => s)));
      if (okShares &&
          !mixedStretchH &&
          shareNodes.isNotEmpty &&
          ((gap == 0 && totalShare <= 1.0 + 1e-4) || squeezedShares || gappedFits)) {
        final high = _bb(n, 'height', horizontal: false);
        final hasOwnSizedH = inner.parent != Parent.flexLine && (high != null && high.isFixed);
        final rowAlign = (align == stretchA && statedH.every((s) => s)) ? 'CrossAxisAlignment.start' : align;
        final rowStretch = rowAlign == stretchA;
        if (gap == 0 || squeezedShares) {
          final rem = math.max(0.0, 1.0 - totalShare);
          final hasRem = rem > 1e-4;
          // What is left of the line stands before, after or between the items
          // (css-align-3 5.3), each part with its own weight.
          final count = shares.length;
          final (ends, between) = switch (justify) {
            'MainAxisAlignment.spaceBetween' when count > 1 => (0.0, rem / (count - 1)),
            'MainAxisAlignment.spaceAround' => (rem / count / 2, rem / count),
            'MainAxisAlignment.spaceEvenly' => (rem / (count + 1), rem / (count + 1)),
            _ => (0.0, 0.0),
          };
          final parted = hasRem && between > 0 && count > 1;
          final rawWeights = <double>[
            ...shares,
            if (parted) ...[
              between,
              if (ends > 0) ends,
            ] else if (hasRem)
              (const {
                    'MainAxisAlignment.center',
                    'MainAxisAlignment.spaceAround',
                    'MainAxisAlignment.spaceEvenly',
                  }.contains(justify)
                  ? rem / 2
                  : rem),
          ];
          final scaled = _rationalScale(rawWeights);
          if (scaled != null) {
            final rowKids = <X>[];
            final remFlex = hasRem ? scaled.last : 0;
            X spacer(int flex) => Call('Spacer', named: {'flex': flex == 1 ? null : Lit('$flex')});
            final before =
                (parted && ends > 0) ||
                (hasRem &&
                    !parted &&
                    const {
                      'MainAxisAlignment.end',
                      'MainAxisAlignment.center',
                      'MainAxisAlignment.spaceAround',
                      'MainAxisAlignment.spaceEvenly',
                    }.contains(justify));
            if (before) rowKids.add(spacer(remFlex));
            _plainRowNodes.add(n);
            try {
              for (var i = 0; i < shareNodes.length; i++) {
                if (parted && i > 0) rowKids.add(spacer(scaled[count]));
                final kn = shareNodes[i];
                final stretched = rowStretch && !statedH[i];
                _plainExpandedNodes.add(kn);
                X child;
                try {
                  child = _box(kn, Ctx(Parent.row, tightW: true, tightH: stretched));
                } finally {
                  _plainExpandedNodes.remove(kn);
                }
                if (!stretched && !statedH[i]) child = _contentHigh(child);
                final m = _marginEdges(kn, skipHorizontal: true);
                if (!m.isZero) {
                  child = Call('Padding', named: {'padding': _insets(m, prop: 'margin', of: kn), 'child': child});
                }
                final f = scaled[i];
                rowKids.add(Call('Expanded', named: {'flex': f == 1 ? null : Lit('$f'), 'child': child}));
              }
            } finally {
              _plainRowNodes.remove(n);
            }
            if ((parted && ends > 0) || (hasRem && !parted && justify != 'MainAxisAlignment.end')) rowKids.add(spacer(remFlex));
            if (rowStretch && !inner.tightH && !hasOwnSizedH && rowKids.any(_unmeasured)) {
              return no('built-by-constraints');
            }
            stats.plainFlex++;
            X row = Call(
              'Row',
              named: {
                'crossAxisAlignment': rowAlign == 'CrossAxisAlignment.center' ? null : Lit(rowAlign),
                'spacing': gapX ?? (gap == 0 ? null : nx(gap)),
                'children': ListX(rowKids),
              },
            );
            if (rowStretch && !inner.tightH && !hasOwnSizedH) {
              row = Call('IntrinsicHeight', named: {'child': row});
            }
            return row;
          }
        } else if ((!rowStretch || inner.tightH || hasOwnSizedH) &&
            (safeFixedOwnW || !_hasIntrinsicMeasuringAncestor(n))) {
          final rowKids = <X>[];
          _plainRowNodes.add(n);
          try {
            for (var i = 0; i < shareNodes.length; i++) {
              final kn = shareNodes[i];
              final stretched = rowStretch && !statedH[i];
              _plainExpandedNodes.add(kn);
              X child;
              try {
                child = _box(kn, Ctx(Parent.row, tightW: true, tightH: stretched));
              } finally {
                _plainExpandedNodes.remove(kn);
              }
              if (!stretched && !statedH[i]) child = _contentHigh(child);
              final m = _marginEdges(kn, skipHorizontal: true);
              if (!m.isZero) {
                child = Call('Padding', named: {'padding': _insets(m, prop: 'margin', of: kn), 'child': child});
              }
              final X segW = safeFixedOwnW
                  ? nx(double.parse(((nw.px - nInsetH) * shares[i]).toStringAsFixed(4)))
                  : Lit('box.maxWidth * ${nx(shares[i]).render(true)}', k: false);
              rowKids.add(Call('SizedBox', named: {'width': segW, 'child': child}));
            }
          } finally {
            _plainRowNodes.remove(n);
          }
          stats.plainFlex++;
          final row = Call(
            'Row',
            named: {
              'mainAxisAlignment': justify == 'MainAxisAlignment.start' ? null : Lit(justify),
              'crossAxisAlignment': rowAlign == 'CrossAxisAlignment.center' ? null : Lit(rowAlign),
              'spacing': nx(gap),
              'children': ListX(rowKids),
            },
          );
          return safeFixedOwnW ? row : Call('LayoutBuilder', named: {'builder': Fn('context, box', row)});
        }
      }
    }
    final hasGrowKid = kids.any((k) => k is Node && (_num(k['flex-grow']) ?? 0) > 0);
    final parentIsGrid = n.parent != null && (_display(n.parent!) == 'grid' || _display(n.parent!) == 'inline-grid');
    var inTableCell = false;
    for (var p = n.parent; p != null; p = p.parent) {
      final pw = _bb(p, 'width', horizontal: true);
      if (pw != null && pw.isPx) break;
      if (_display(p) == 'table-cell') {
        inTableCell = true;
        break;
      }
    }
    final parentSqueezes = n.parent != null &&
        _isFlexBox(n.parent!) &&
        !_columnFlex(n.parent!) &&
        (n.parent!['flex-wrap'] ?? 'nowrap') == 'nowrap' &&
        (_num(n['flex-shrink']) ?? 1) != 0;
    final parentWrapRoom = parentSqueezes &&
            !options.referenceOnly &&
            (n.parent!['flex-wrap'] ?? 'nowrap') != 'nowrap'
        ? (() {
            final pw = _bb(n.parent!, 'width', horizontal: true);
            final r = (pw != null && pw.isPx) ? pw.px : _roomForLine(n.parent!);
            return r == null ? null : r - (_padding(n.parent!) + _border(n.parent!)).h - 8;
          })()
        : null;
    final parentFitsNatural = (parentSqueezes &&
            !options.referenceOnly &&
            ((parentWrapRoom != null && !gapViewport && _estimatedRigidFit(n, kids, gap, maxLimit: parentWrapRoom)) ||
                _estimatedRigidFit(
                  n.parent!,
                  [
                    for (final pk in _inFlow(n.parent!))
                      if (pk is Node || (pk as Run).text.trim().isNotEmpty) pk,
                  ],
                  _gap(n.parent!['column-gap']),
                  maxLimit: _roomForLine(n.parent!) ?? 320.0,
                ))) ||
        (!options.referenceOnly && _fitRigidSlotNodes.contains(n));
    final squeezedAbove = !options.referenceOnly && !knownW && _squeezedAbove(n) && !_naturalFit(n, kids, gap);
    final inlineFlexNatural = !options.referenceOnly &&
        !knownW &&
        !squeezedAbove &&
        !hasGrowKid &&
        !parentIsGrid &&
        !inTableCell &&
        (_display(n) == 'inline-flex' || (_display(n) == 'flex' && (!parentSqueezes || parentFitsNatural))) &&
        (_bb(n, 'width', horizontal: true)?.isAuto ?? true) &&
        (n['max-width'] ?? 'none') == 'none' &&
        !gapViewport &&
        _estimatedRigidFit(n, kids, gap, maxLimit: _display(n) == 'inline-flex' ? 320.0 : 240.0);
    final fitRigidChild = !options.referenceOnly &&
        !knownW &&
        !hasGrowKid &&
        !inTableCell &&
        !gapViewport &&
        _fitRigidSlotNodes.contains(n) &&
        (_bb(n, 'width', horizontal: true)?.isAuto ?? true) &&
        (n['max-width'] ?? 'none') == 'none' &&
        !kids.any((k) => k is Node && k['text-overflow'] == 'ellipsis');
    final naturalSlot = !options.referenceOnly &&
        !knownW &&
        _naturalSlotNodes.contains(n) &&
        (n['max-width'] ?? 'none') == 'none' &&
        !_ratioAtContent(n, kids, row: true, stretch: false) &&
        (kids.every((k) => _contentRigid(k, n, asItem: true)) || _naturalFit(n, kids, gap));
    final squeezed =
        !horizScroll &&
        !inlineFlexNatural &&
        !fitRigidChild &&
        !naturalSlot &&
        (options.referenceOnly ||
            knownW ||
            inTableCell ||
            gapViewport ||
            !_estimatedRigidFit(n, kids, gap) ||
            (_slackSlotNodes.contains(n) && kids.any((k) => k is Node && _cutText(k)))) &&
        !_atMaxContent(n);
    final t = n.text ?? _inheritedText(n);
    final ws = t['white-space'] ?? 'normal';
    final runUnbreakable = ws == 'nowrap' || ws == 'pre' || t['text-wrap-mode'] == 'nowrap';
    final items = <Kid>[];
    final kinds = <_Along>[];
    var evenShrink = false;
    var hasAutoH = false;
    final rowHigh = _bb(n, 'height', horizontal: false);
    final rowRoomH = rowHigh != null && rowHigh.isPx ? rowHigh.px - (_padding(n) + _border(n)).v : null;
    final allowCrossNegSide = !options.referenceOnly &&
        rowRoomH != null &&
        inner.parent != Parent.flexLine &&
        !horizScroll &&
        !_isSafe(n['align-items'])
        ? (align == 'CrossAxisAlignment.start'
              ? 'top'
              : (align == 'CrossAxisAlignment.end' ? 'bottom' : null))
        : null;
    // `height: 100%` of a line whose own depth is stated or handed to it.
    final givenHigh = !options.referenceOnly &&
        inner.parent != Parent.flexLine &&
        (inner.tightH || (rowHigh != null && rowHigh.isFixed));
    bool wholeHigh(Node k) =>
        givenHigh && _isFullHeightShare(k) && _pxOf(k, 'margin-top') == 0 && _pxOf(k, 'margin-bottom') == 0;
    // A stack of avatars: each box of a stated size stands for less of the
    // line than it is wide, and the rest of it lies under or over the next.
    ({double wide, double takes, bool back})? overlap(Node k) {
      if (options.referenceOnly || gap != 0 || gapViewport || reverse) return null;
      final w = _bb(k, 'width', horizontal: true), h = _bb(k, 'height', horizontal: false);
      final l = parseLen(k['margin-left']), r = parseLen(k['margin-right']);
      if (w == null || !w.isPx || h == null || !h.isPx || !(l?.isPx ?? true) || !(r?.isPx ?? true)) return null;
      final before = l?.px ?? 0, after = r?.px ?? 0;
      if ((before < 0) == (after < 0)) return null;
      // The part drawn back over another box takes no press.
      if (before < 0 && (k.interactive || const {'a', 'button', 'label', 'summary'}.contains(k.tag))) return null;
      final takes = w.px + math.min(before, after);
      return takes <= 0 ? null : (wide: w.px, takes: takes, back: before < 0);
    }

    final lifts = !options.referenceOnly &&
        kids.length == 1 &&
        _isAbs(n) &&
        (rowHigh == null || rowHigh.isAuto) &&
        (n['bottom'] ?? 'auto') == 'auto' &&
        _unseenBox(n) &&
        !_clips(n);
    // `width: 100%` beside items that keep theirs: what they leave of the line
    // is its width (css-flexbox-1 9.7).
    final whole = !options.referenceOnly && knownW && !horizScroll && !gapViewport && !inTableCell
        ? _wholeOfLine(n, kids)
        : null;
    // Parts of the whole line, side by side: each has its share.
    final parted = !options.referenceOnly && knownW && !horizScroll && !gapViewport && !inTableCell && gap == 0
        ? _partsOfLine(kids)
        : const <Node, double>{};
    // A share of a depth that is known.
    final knownHigh = !options.referenceOnly && _definiteContentHeight(n) != null;
    // Items drawn back over part of the gap before them, which is then less.
    final drawnBack = Set<Node>.identity();
    for (final k in kids) {
      if (k is Run) {
        if (!squeezed || runUnbreakable) {
          items.add(k);
          kinds.add(_Along.rigid);
        } else if (!options.referenceOnly || _longestWord(k.text, t, node: n) <= _shortLeast) {
          items.add(k);
          kinds.add(_Along.shrinks);
        } else {
          return no('min-word-floor');
        }
        continue;
      }
      final kn = k as Node;
      final apart = _itemApart(
        kn,
        allowAutoH: !options.referenceOnly && knownW,
        allowUniformZ: !options.referenceOnly && kids.length == 1,
        // The gap before it is a `SizedBox` then, one more child for
        // `space-between` and its like to part.
        allowNegLeft: options.referenceOnly ||
                gapViewport ||
                horizScroll ||
                items.isEmpty ||
                !const {
                  'MainAxisAlignment.start',
                  'MainAxisAlignment.center',
                  'MainAxisAlignment.end',
                }.contains(justify)
            ? 0
            : gap,
        allowCrossNegRoomH: allowCrossNegSide != null ? rowRoomH : null,
        allowCrossNegSide: allowCrossNegSide,
        allowWholeHeight: wholeHigh(kn),
        // The one item of a line that nothing stands under is drawn higher.
        allowLift: lifts,
        allowOverlap: overlap(kn) != null,
        allowWidthShare: identical(kn, whole) || parted.containsKey(kn),
        allowHeightShare: knownHigh,
      );
      if (apart != null) return no(apart);
      if (kn['margin-left'] == 'auto' || kn['margin-right'] == 'auto') hasAutoH = true;
      if (_pxOf(kn, 'margin-left') < 0 && overlap(kn) == null) drawnBack.add(kn);
      final (kind, why) = identical(kn, whole) || parted.containsKey(kn)
          ? (_Along.grows, null)
          : _flexAlong(kn, row: true, squeezed: squeezed);
      if (kind == null) return no(why!);
      items.add(kn);
      kinds.add(kind);
    }
    final declared = [...kinds];
    // The one auto margin between two items is what the line leaves between
    // them, and beside an item that grows there is nothing left for any
    // (css-flexbox-1 8.1).
    var spent = false;
    _Shares? shares;
    if (byWeight) {
      if (horizScroll || gapViewport) return no(horizScroll ? 'scrolls' : 'gap-not-px');
      if (!knownW && !_widthEnds(n)) return no('unknown-width');
      if (!knownW && kinds.contains(_Along.grows)) {
        // As wide as its items, it leaves none of them more than that.
        if (inner.tightW || wideAsItems) return no('grow-at-unknown-width');
        for (final (i, k) in kinds.indexed) {
          if (k == _Along.grows) kinds[i] = _Along.shrinks;
        }
      }
      bool auto(Kid k, String side) => k is Node && k['margin-$side'] == 'auto';
      if (hasAutoH &&
          (kinds.contains(_Along.grows) ||
              (items.length == 2 && !auto(items[0], 'left') && !auto(items[1], 'right')))) {
        if (!kinds.contains(_Along.grows)) justify = 'MainAxisAlignment.spaceBetween';
        spent = true;
        hasAutoH = false;
      }
      final split = hasAutoH ? _autoSplit(items, align) : null;
      if (hasAutoH && split == null) return no('auto-margin-beside-shrink');
      final by = _sharesByWeight(n, items, kinds, gap, knownW: knownW, split: split);
      if (by.why case final why?) return no(why);
      shares = by;
      kinds.setAll(0, by.kinds);
    }
    if (!options.referenceOnly && !byWeight) {
      bool isShort(Kid k) => k is Run ? k.text.trim().length <= 20 : _shortRigid(k as Node);
      bool explicitShrink(Kid k) =>
          k is Node && (_leastZero(k, row: true) || k['text-overflow'] == 'ellipsis');
      final hasGrow = kinds.any((k) => k == _Along.grows);
      final shrinkIdx = [
        for (var i = 0; i < kinds.length; i++)
          if (kinds[i] == _Along.shrinks) i,
      ];
      if ((hasGrow || hasAutoH) && shrinkIdx.isNotEmpty) {
        final nBox = _bb(n, 'width', horizontal: true);
        final nMaxW = _bb(n, 'max-width', horizontal: true);
        final nMaxFull = nMaxW != null && nMaxW.share == 1 && nMaxW.px == 0 && !nMaxW.viewport;
        final isLowestBand = page.bands.length <= 1 || page.bands.lastIndexWhere((b) => b <= page.width) <= 0;
        final nonGrowItems = [
          for (var i = 0; i < items.length; i++)
            if (kinds[i] != _Along.grows) items[i],
        ];
        bool nonGrowFitsAtZoom({required bool ahemSafe}) {
          final was = _closeText;
          _closeText = !ahemSafe;
          try {
            final line = _lineRoom(n, own: !ahemSafe, clampZero: true);
            double? innerRoom;
            if (line != null) {
              if (line.isInfinite) return true;
              innerRoom = line;
            } else {
              final raw = (nBox != null && nBox.isPx && !nMaxFull) ? nBox.px : _roomForLine(n);
              if (raw == null) return false;
              final capped = (nBox != null && nBox.isPx && !nMaxFull) || !isLowestBand ? raw : math.min(raw, 320.0);
              innerRoom = capped - (_padding(n) + _border(n)).h;
            }
            return _estimatedRigidFit(
              n,
              nonGrowItems,
              gap,
              maxLimit: innerRoom - gap * (items.length - nonGrowItems.length) - (hasGrow ? 16 : 4),
              ahemSafe: ahemSafe,
            );
          } finally {
            _closeText = was;
          }
        }
        final roomFitsAll =
            !gapViewport && nonGrowFitsAtZoom(ahemSafe: true) && _larger(() => nonGrowFitsAtZoom(ahemSafe: false));
        for (final i in shrinkIdx) {
          if (roomFitsAll && (isShort(items[i]) || !explicitShrink(items[i]))) {
            kinds[i] = _Along.rigid;
          }
        }
      } else if (!knownW &&
          !squeezedAbove &&
          !hasGrow &&
          !hasAutoH &&
          !inTableCell &&
          (!parentSqueezes || parentFitsNatural) &&
          shrinkIdx.isNotEmpty &&
          (n['max-width'] ?? 'none') == 'none') {
        final singleFixed = items.length == 1 &&
            items.single is Node &&
            ((_bb(items.single as Node, 'width', horizontal: true)?.isPx ?? false) ||
                ((items.single as Node).tag == 'svg' && _svgSize(items.single as Node).$1 > 0));
        final fitParentSlot = _fitRigidSlotNodes.contains(n);
        final fitLimit = fitParentSlot ? (_roomForLine(n) ?? 320.0) : 240.0;
        final autoW = _bb(n, 'width', horizontal: true)?.isAuto ?? true;
        final noEllipsisShrink = shrinkIdx.every((i) => !(items[i] is Node && (items[i] as Node)['text-overflow'] == 'ellipsis'));
        if (singleFixed ||
            (fitParentSlot && autoW && noEllipsisShrink) ||
            (!gapViewport && _estimatedRigidFit(n, items, gap, maxLimit: fitLimit))) {
          for (final i in shrinkIdx) {
            final k = items[i];
            final hasEllipsis = k is Node && k['text-overflow'] == 'ellipsis';
            if (!explicitShrink(k) || (fitParentSlot && !hasEllipsis)) kinds[i] = _Along.rigid;
          }
        }
      } else if (shrinkIdx.length > 1) {
        final nBoxFit = _bb(n, 'width', horizontal: true);
        final nMaxFit = _bb(n, 'max-width', horizontal: true);
        final nMaxFullFit = nMaxFit != null && nMaxFit.share == 1 && nMaxFit.px == 0 && !nMaxFit.viewport;
        final isLowestBandFit = page.bands.length <= 1 || page.bands.lastIndexWhere((b) => b <= page.width) <= 0;
        final rawAncRoomFit = (nBoxFit != null && nBoxFit.isPx && !nMaxFullFit) ? nBoxFit.px : _roomForLine(n);
        final ancRoomFit = (nBoxFit != null && nBoxFit.isPx && !nMaxFullFit) || !isLowestBandFit || rawAncRoomFit == null
            ? rawAncRoomFit
            : math.min(rawAncRoomFit, 320.0);
        final canOverflowRow = knownW &&
            !hasAutoH &&
            !horizScroll &&
            !_isSafe(n['justify-content']) &&
            !_isSafe(n['align-items']) &&
            (justify == 'MainAxisAlignment.start' ||
                justify == 'MainAxisAlignment.center' ||
                justify == 'MainAxisAlignment.end');
        bool fitsMultiAtZoom({required bool ahemSafe}) {
          final was = _closeText;
          _closeText = !ahemSafe;
          try {
            final line = _lineRoom(n, own: !ahemSafe, clampZero: true);
            double? innerLimit;
            if (line != null) {
              if (line.isInfinite) return true;
              innerLimit = line - 4;
            } else if (ancRoomFit != null) {
              innerLimit = ancRoomFit - (_padding(n) + _border(n)).h - 4;
            }
            if (innerLimit == null) return false;
            return _estimatedRigidFit(n, items, gap, maxLimit: innerLimit, ahemSafe: ahemSafe);
          } finally {
            _closeText = was;
          }
        }
        final fitsComfortably = !gapViewport &&
            ancRoomFit != null &&
            (inner.parent != Parent.flexLine || !parentSqueezes || parentFitsNatural) &&
            fitsMultiAtZoom(ahemSafe: true) &&
            _larger(() => fitsMultiAtZoom(ahemSafe: false));
        if (fitsComfortably) {
          // On multi-band responsive pages with bounded width (`knownW == true`),
          // keep a single primary wrappable/shrinking text child consistently in
          // `Flexible` across bands when the row does not fit inside a narrow
          // budget, avoiding `width >= bp ? Text(...) : Flexible(child: Text(...))`
          // flips without ever turning a valid `Row` into a `FlexLine`.
          int? stabilizeKeep;
          if (knownW &&
              !hasGrow &&
              !hasAutoH &&
              !horizScroll &&
              page.bands.length > 1 &&
              !n.ranges.any((r) => r.style.containsKey('flex-direction')) &&
              !(nBoxFit != null && nBoxFit.isPx) &&
              !_estimatedRigidFit(
                n,
                items,
                gap,
                maxLimit: math.min(ancRoomFit - (_padding(n) + _border(n)).h - 16, 220.0),
              )) {
            final nonShortAll = [for (final i in shrinkIdx) if (!isShort(items[i])) i];
            int? cand;
            if (nonShortAll.length == 1) {
              cand = nonShortAll.single;
            } else if (nonShortAll.isEmpty) {
              var best = shrinkIdx.first;
              var bestLen = -1;
              for (final i in shrinkIdx) {
                final len = items[i] is Run
                    ? (items[i] as Run).text.trim().length
                    : Emitter._textOf(items[i] as Node).trim().length;
                if (len > bestLen) {
                  bestLen = len;
                  best = i;
                }
              }
              cand = best;
            }
            if (cand != null) {
              final ki = items[cand];
              final txt = ki is Run ? ki.text.trim() : Emitter._textOf(ki as Node).trim();
              final hasSpace = RegExp(r'\s').hasMatch(txt);
              final okFlexText = ki is Run
                  ? !runUnbreakable && hasSpace
                  : _leastZero(ki as Node, row: true) ||
                      ((!_isFlexBox(ki) || _columnFlex(ki)) &&
                          !_display(ki).contains('grid') &&
                          !_unbreakable(ki) &&
                          (_leastWidth(ki) ?? double.infinity) <= _shortLeast &&
                          hasSpace);
              if (okFlexText) stabilizeKeep = cand;
            }
          }
          for (final i in shrinkIdx) {
            if (i != stabilizeKeep && !explicitShrink(items[i])) kinds[i] = _Along.rigid;
          }
        }
        final remShrink = [for (final i in shrinkIdx) if (kinds[i] == _Along.shrinks) i];
        if (remShrink.length > 1) {
          final nonShort = [for (final i in remShrink) if (!isShort(items[i])) i];
          if (nonShort.length == 1) {
            final keep = nonShort.single;
            final keepItem = items[keep];
            final keepLeast = keepItem is Run
                ? _longestWord(keepItem.text, t, node: n)
                : ((_contentLeastWidth(keepItem as Node) ?? _leastWidth(keepItem)) ?? 40.0) +
                    _pxOf(keepItem, 'margin-left') +
                    _pxOf(keepItem, 'margin-right');
            final others = [
              for (var i = 0; i < items.length; i++)
                if (i != keep) items[i],
            ];
            final keepHasRoom = ancRoomFit != null &&
                !_allWrapShort(n, items, remShrink, gap) &&
                (others.isEmpty ||
                    _estimatedRigidFit(
                      n,
                      others,
                      gap,
                      maxLimit: ancRoomFit - (_padding(n) + _border(n)).h - keepLeast - gap - 4,
                    ));
            if (keepHasRoom) {
              for (final i in remShrink) {
                if (i != keep) kinds[i] = _Along.rigid;
              }
            }
          } else if (nonShort.isEmpty) {
            var keep = remShrink.first;
            var bestLen = -1;
            for (final i in remShrink) {
              final len = items[i] is Run
                  ? (items[i] as Run).text.trim().length
                  : Emitter._textOf(items[i] as Node).trim().length;
              if (len > bestLen) {
                bestLen = len;
                keep = i;
              }
            }
            final keepItem = items[keep];
            final keepLeast = keepItem is Run
                ? _longestWord(keepItem.text, t, node: n)
                : ((_contentLeastWidth(keepItem as Node) ?? _leastWidth(keepItem)) ?? 80.0) +
                    _pxOf(keepItem, 'margin-left') +
                    _pxOf(keepItem, 'margin-right');
            final others = [
              for (var i = 0; i < items.length; i++)
                if (i != keep) items[i],
            ];
            final keepHasRoom = ancRoomFit != null &&
                !_allWrapShort(n, items, remShrink, gap) &&
                (others.isEmpty ||
                    _estimatedRigidFit(
                      n,
                      others,
                      gap,
                      maxLimit: ancRoomFit - (_padding(n) + _border(n)).h - keepLeast - gap - 4,
                    ));
            final sized = [
              if (!options.referenceOnly)
                for (final i in remShrink)
                  if (_givesUpWidth(items[i])) i,
            ];
            final lineFits = rawAncRoomFit != null &&
                _estimatedRigidFit(n, items, gap, maxLimit: rawAncRoomFit - (_padding(n) + _border(n)).h);
            if (sized.length > 1 && !lineFits) {
              evenShrink = sized.length == remShrink.length && _shrinkEvenly([for (final i in sized) items[i] as Node]);
            } else if (keepHasRoom) {
              for (final i in remShrink) {
                if (i != keep) kinds[i] = _Along.rigid;
              }
            }
          }
        }
        // When Ahem-safe checks still leave >1 shrinking item, ONLY promote to
        // rigid `OverflowBox(child: Row)` when EVERY remaining shrinking item is
        // genuinely unshrinkable under CSS Flexbox §4.5 (single unbroken word
        // with `min-width: auto`, no clip, no break-word/break-all). Wrappable
        // default-shrink items (like multi-word nav labels) MUST retain
        // `FlexLine` so `TextScaler.linear(1.5)` / Ahem wraps instead of pushing
        // items offscreen.
        bool isUnshrinkableSingleWord(Kid k) {
          if (k is Run) {
            if (runUnbreakable) return true;
            if (const {'break-word', 'anywhere'}.contains(t['overflow-wrap']) || t['word-break'] == 'break-all') {
              return false;
            }
            final txt = k.text.trim();
            return txt.isNotEmpty && _wordToken.hasMatch(txt);
          }
          final kn = k as Node;
          if ((_num(kn['flex-shrink']) ?? 1) == 0) return true;
          if (_unbreakable(kn) && !_isScrollContainer(kn)) return true;
          if (_leastZero(kn, row: true) || kn['text-overflow'] == 'ellipsis') return false;
          final kt = kn.text ?? _inheritedText(kn);
          final ow = kn['overflow-wrap'] ?? kt['overflow-wrap'];
          final wb = kn['word-break'] ?? kt['word-break'];
          if (const {'break-word', 'anywhere'}.contains(ow) || wb == 'break-all') {
            return false;
          }
          final kw = _bb(kn, 'width', horizontal: true);
          if (kw != null && !kw.isAuto) return false;
          if (_display(kn).contains('grid')) return false;
          if (kn.elementKids.isNotEmpty) {
            if (kn.elementKids.length > 1) return false;
            final only = kn.elementKids.single;
            if (only.elementKids.isNotEmpty || _leastZero(only, row: true) || only['text-overflow'] == 'ellipsis') {
              return false;
            }
            final ot = only.text ?? _inheritedText(only);
            final oow = only['overflow-wrap'] ?? ot['overflow-wrap'];
            final owb = only['word-break'] ?? ot['word-break'];
            if (const {'break-word', 'anywhere'}.contains(oow) || owb == 'break-all') return false;
          }
          final txt = Emitter._textOf(kn).trim();
          return txt.isNotEmpty && _wordToken.hasMatch(txt);
        }

        final remAfterAhem = [for (final i in shrinkIdx) if (kinds[i] == _Along.shrinks) i];
        bool fitsProportional() {
          final was = _closeText;
          _closeText = true;
          try {
            return _estimatedRigidFit(
              n,
              items,
              gap,
              maxLimit: ancRoomFit! - (_padding(n) + _border(n)).h - 4,
              ahemSafe: false,
            );
          } finally {
            _closeText = was;
          }
        }
        if (remAfterAhem.length > 1 &&
            canOverflowRow &&
            !gapViewport &&
            ancRoomFit != null &&
            (inner.parent != Parent.flexLine || !parentSqueezes || parentFitsNatural) &&
            remAfterAhem.every((i) => isUnshrinkableSingleWord(items[i])) &&
            fitsProportional()) {
          for (final i in shrinkIdx) {
            if (!explicitShrink(items[i]) && isUnshrinkableSingleWord(items[i])) kinds[i] = _Along.rigid;
          }
        }
      }
    }
    final growing = kinds.where((k) => k == _Along.grows).length;
    if (hasAutoH && growing > 0) return no('auto-margin-beside-grow');
    // No room is left there to share out.
    if (wideAsItems && growing > 0) return no('grow-at-content-width');
    // A FlexLine row never makes this cell narrower than its min-content.
    // Items that all keep their width are laid out side by side there; others
    // may still give way, as text set larger asks for more than the line has.
    final heldToContent =
        !options.referenceOnly &&
        !knownW &&
        inner.parent == Parent.flexLine &&
        _heldToMinContent(n) &&
        items.every((k) => _contentRigid(k, n));
    final couldShrink = kinds.where((k) => k == _Along.shrinks).length;
    if (!options.referenceOnly && !byWeight && !horizScroll && !gapViewport && growing == 0) {
      _settleShrinking(
        n,
        items,
        kinds,
        gap,
        demoteAll: hasAutoH || heldToContent,
        demoteOne: !knownW,
        inTableCell: inTableCell,
      );
      if (hasAutoH && squeezed && !kinds.contains(_Along.shrinks) && !_estimatedRigidFit(n, items, gap)) {
        // The line may be short of the room its items ask for: those that
        // shrink give way, as declared.
        for (var i = 0; i < declared.length; i++) {
          if (declared[i] == _Along.shrinks && !_contentRigid(items[i], n, asItem: true)) kinds[i] = _Along.shrinks;
        }
      }
      if (squeezed && (knownW || heldToContent) && !kinds.contains(_Along.shrinks)) {
        // `Flexible` in another band: in all, so that the bands merge.
        final keep = items.indexWhere((k) => _forceFlexLineIds.contains(_flexibleNote(n, items, k)));
        if (keep != -1 && declared[keep] == _Along.shrinks) kinds[keep] = _Along.shrinks;
      }
    }
    var shrinking = kinds.where((k) => k == _Along.shrinks).length;
    bool sharesShrinking() => shrinking > 1
        ? !evenShrink || !items.indexed.every((e) => kinds[e.$1] == _Along.shrinks || _keepsWidth(e.$2, n))
        : (drawnBack.isNotEmpty || (shrinking == 1 && couldShrink > 1)) &&
              !(_loneShrinker(n, items, kinds) && (_minContentFits(n) || _naturalFit(n, items, gap)));
    // Items that all fit side by side in their own font share no shrinking:
    // each keeps its width there, and gives way ([_slack]) only in a wider one.
    final parts = !options.referenceOnly &&
        drawnBack.isEmpty &&
        !items.any((k) => k is Node && (k.hasRepeat || k.slotExpr != null));
    int? splitsAt() => byWeight
        ? (hasAutoH && parts ? _autoSplit(items, align) : null)
        : hasAutoH && shrinking == 1 && parts && _loneShrinker(n, items, kinds)
        ? _autoSplit(items, align)
        : null;
    var autoSplit = splitsAt();
    bool fitsAtAutoSplit() {
      if (autoSplit == null || !knownW || shrinking != 1 || options.referenceOnly) return false;
      final givesIdx = kinds.indexOf(_Along.shrinks);
      if (givesIdx < 0) return false;
      bool okAtZoom() {
        final room = _lineRoom(n, own: true, clampZero: true);
        if (room == null || room.isInfinite) return false;
        var rigid = gap * (items.length - 1);
        for (var i = 0; i < items.length; i++) {
          if (i == givesIdx) continue;
          final w = _widestItem(items[i], n, own: true);
          if (w == null) return false;
          rigid += w;
        }
        final gk = items[givesIdx];
        final minGives = (gk is Node && _leastZero(gk, row: true)) ? 0.0 : _leastItem(gk, n);
        if (!minGives.isFinite) return false;
        return rigid + minGives <= room - 1.0;
      }

      final anyRoom = _lineRoom(n, own: false, clampZero: true);
      if (anyRoom == null || anyRoom.isInfinite) return false;
      var anyRigid = gap * (items.length - 1);
      for (var i = 0; i < items.length; i++) {
        if (i == givesIdx) continue;
        final w = _widestItem(items[i], n, own: false);
        if (w == null) return false;
        anyRigid += w;
      }
      if (anyRigid > anyRoom - 1.0) return false;
      return okAtZoom() && _larger(okAtZoom);
    }

    bool givesAllAtSplit() =>
        _loneShrinker(n, items, kinds) && (_minContentFits(n) || _naturalFit(n, items, gap) || fitsAtAutoSplit());
    final fitsOwn = !options.referenceOnly &&
        !byWeight &&
        shrinking > 0 &&
        growing == 0 &&
        !horizScroll &&
        !gapViewport &&
        !inTableCell &&
        drawnBack.isEmpty &&
        (ownFont ||
            (hasAutoH && autoSplit == null) ||
            sharesShrinking() ||
            (shrinking == 1 && autoSplit != null && !givesAllAtSplit())) &&
        _keepsOwnFont(n, items) &&
        _fitsInOwnFont(n, items, gap);
    if (fitsOwn) {
      for (final (i, k) in items.indexed) {
        final cut = k is Node && (_leastZero(k, row: true) || k['text-overflow'] == 'ellipsis');
        if (kinds[i] == _Along.shrinks && (!cut || _wrapsToFit(k, n))) kinds[i] = _Along.rigid;
      }
      shrinking = kinds.where((k) => k == _Along.shrinks).length;
      autoSplit = splitsAt();
    }
    if (hasAutoH && shrinking > 0 && autoSplit == null) return no('auto-margin-beside-shrink');
    // Laid out in no given width, every item takes all it asks for.
    if (!options.referenceOnly &&
        !fitsOwn &&
        shrinking > 0 &&
        growing == 0 &&
        !hasAutoH &&
        !horizScroll &&
        !inTableCell &&
        !knownW &&
        drawnBack.isEmpty &&
        parts &&
        _lineRoom(n, own: true) == double.infinity) {
      kinds.fillRange(0, kinds.length, _Along.rigid);
      shrinking = 0;
    }
    // A label beside a short one gives up alone what the line is short of.
    final label = !options.referenceOnly &&
            !byWeight &&
            !fitsOwn &&
            shrinking > 0 &&
            growing == 0 &&
            !hasAutoH &&
            !horizScroll &&
            !gapViewport &&
            !inTableCell &&
            drawnBack.isEmpty &&
            !evenShrink &&
            (sharesShrinking() || (!knownW && !_loneShrinker(n, items, kinds)))
        ? _labelBesideShort(n, items, declared, gap)
        : null;
    if (label != null) {
      for (var i = 0; i < kinds.length; i++) {
        kinds[i] = i == label ? _Along.shrinks : _Along.rigid;
      }
      shrinking = 1;
    }
    if (growing > 0 && shrinking > 0 && !byWeight) {
      if (options.referenceOnly ||
          horizScroll ||
          gapViewport ||
          drawnBack.isNotEmpty ||
          !_growsPastWhole(n, items, kinds, gap)) {
        return no('grow-beside-shrink');
      }
      for (final (i, k) in kinds.indexed) {
        if (k == _Along.shrinks) kinds[i] = _Along.rigid;
      }
      shrinking = 0;
    }
    if (options.referenceOnly
        ? shrinking > 1
        : fitsOwn
        ? shrinking > 1
        : byWeight || label != null
        ? false
        : sharesShrinking() || (shrinking == 1 && autoSplit != null && !givesAllAtSplit())) {
      return no('proportional-shrink');
    }
    final ratioAtContent = !options.referenceOnly && _ratioAtContent(n, kids, row: true, stretch: false);
    if (ratioAtContent && (couldShrink > 1 || hasAutoH || drawnBack.isNotEmpty)) {
      return no('ratio-at-content-width');
    }
    // A shrinking item held to a short least width ([_leastWidth]) is a
    // Flexible only where what else is on the line leaves that width in
    // any line: items of a stated width, which with it and the gaps come to
    // no more than twice [_shortLeast]. In plain mode, still keep a non-text
    // shrinking box out of Flexible beside an unbounded rigid sibling so it
    // cannot be starved to 0px.
    for (final (i, k) in items.indexed) {
      if (byWeight || kinds[i] != _Along.shrinks) continue;
      if (k is Node && _leastZero(k, row: true)) continue;
      var selfLeast = k is Run ? _longestWord(k.text, t, node: n) : (_leastWidth(k as Node) ?? double.infinity);
      // CSS Flexbox §4.5: automatic minimum size of a specified-width flex item
      // is min(specified size, content min-size), not the specified width alone.
      if (!options.referenceOnly && k is Node) {
        final kw = _bb(k, 'width', horizontal: true);
        if (kw != null && kw.isPx && !_unbreakable(k) && (!_isFlexBox(k) || _columnFlex(k))) {
          final contentLeast = _contentLeastWidth(k);
          if (contentLeast != null && contentLeast < selfLeast) selfLeast = contentLeast;
        }
      }
      final rawTxt = k is Run ? k.text.trim() : Emitter._textOf(k as Node).trim();
      final hasSpace = RegExp(r'\s').hasMatch(rawTxt);
      final hasWrappableText = k is Run
          ? !runUnbreakable && hasSpace
          : (!_isFlexBox(k as Node) || _columnFlex(k)) &&
                !_display(k).contains('grid') &&
                !_unbreakable(k) &&
                selfLeast <= _shortLeast &&
                hasSpace;
      // CSS Flexbox §4.5: a single word with `overflow-wrap: normal` cannot
      // wrap (`min-content == max-content`). Never put it in Flutter's
      // `Flexible` unless the container's available width is known to fit it
      // alongside its siblings; otherwise Flutter mid-word breaks it.
      if (!options.referenceOnly &&
          !hasSpace &&
          rawTxt.isNotEmpty &&
          (k is Run ||
              ((!_isFlexBox(k as Node) || _columnFlex(k)) &&
                  !_display(k).contains('grid') &&
                  !const {'break-word', 'anywhere'}.contains(k['overflow-wrap']) &&
                  k['word-break'] != 'break-all'))) {
        final nBox = _bb(n, 'width', horizontal: true);
        var ancW = (nBox != null && nBox.isPx) ? nBox.px : _roomForLine(n);
        if (ancW == null &&
            (_num(n['flex-grow']) ?? 0) > 0 &&
            n.parent != null &&
            _isFlexBox(n.parent!) &&
            !_columnFlex(n.parent!)) {
          final p = n.parent!;
          final pW = _bb(p, 'width', horizontal: true);
          final pRoom = (pW != null && pW.isPx) ? pW.px : _roomForLine(p);
          final pKids = [for (final c in _inFlow(p)) if (c is Node || (c as Run).text.trim().isNotEmpty) c];
          if (pRoom != null && pKids.length <= 3 && pKids.every((c) => c is Node && (_num(c['flex-grow']) ?? 0) > 0)) {
            final share = (pRoom - (_padding(p) + _border(p)).h - _gap(p['column-gap']) * (pKids.length - 1)) / pKids.length;
            if (share >= 80.0) ancW = share;
          }
        }
        if (ancW == null && !heldToContent) return no('single-word-floor');
      }
      if (!options.referenceOnly && hasWrappableText) {
        // CSS Flexbox §4.5: even a short wrappable label must not be squeezed
        // below its `min-width: auto` (longest word) by wide rigid siblings.
        final nBox = _bb(n, 'width', horizontal: true);
        final nFrameH = (_padding(n) + _border(n)).h;
        final ancW = (nBox != null && nBox.isPx) ? nBox.px : _roomForLine(n);
        if (ancW != null) {
          final availRoom = ancW - nFrameH;
          var used = selfLeast + gap * (items.length - 1);
          for (final (j, o) in items.indexed) {
            if (j == i) continue;
            if (o is Node) {
              used += _estMinRigidSiblingW(o);
            } else {
              used += (o as Run).text.trim().length * (px(t['font-size']) ?? 14) * 0.5;
            }
          }
          // The page may be narrower than that room is reckoned for.
          final least = math.min(availRoom, _lineRoom(n) ?? double.infinity);
          if (used > least - 2.0) return no(_heldToContent);
        }
        continue;
      }
      if (!options.referenceOnly && selfLeast.isInfinite) {
        // CSS Flexbox §4.5: an unshrinkable min-width:auto horizontal/fixed
        // child with no `min-width: 0` or clip does not shrink below its
        // min-content; treat it as rigid so start/center/end rows can lower
        // cleanly via OverflowBox + Row without RenderFlex overflow.
        if (k is Node &&
            !hasAutoH &&
            !horizScroll &&
            growing == 0 &&
            !_isSafe(n['justify-content']) &&
            !_isSafe(n['align-items']) &&
            (justify == 'MainAxisAlignment.start' ||
                (knownW && (justify == 'MainAxisAlignment.center' || justify == 'MainAxisAlignment.end'))) &&
            (_isFlexBox(k) && !_columnFlex(k) || (_columnFlex(k) && items.length == 1))) {
          kinds[i] = _Along.rigid;
          shrinking--;
          continue;
        }
        return no(_heldToContent);
      }
      final nBox = _bb(n, 'width', horizontal: true);
      final nFrameH = (_padding(n) + _border(n)).h;
      final ancW = (nBox != null && nBox.isPx) ? nBox.px : _roomForLine(n);
      final availRoom = (ancW ?? 280.0) - nFrameH;
      var used = selfLeast + gap * (items.length - 1);
      var allOtherShort = !options.referenceOnly &&
          k is Node &&
          !_unbreakable(k) &&
          (_bb(k, 'width', horizontal: true)?.isAuto ?? true);
      for (final (j, o) in items.indexed) {
        if (j == i) continue;
        if (o is! Node) {
          if (allOtherShort && (o as Run).text.trim().length <= 20) {
            used += o.text.trim().length * (px(t['font-size']) ?? 14) * 0.72 + 8;
            continue;
          }
          return no(_heldToContent);
        }
        final w = _bb(o, 'width', horizontal: true);
        final svg = o.tag == 'svg' && w == null ? _svgAttrSize(o, attrsOnly: true).$1 : null;
        final pxW = w != null && w.isPx ? w.px : svg;
        if (pxW == null) {
          if (allOtherShort && _shortRigid(o)) {
            final txt = Emitter._textOf(o).trim();
            final fs = px((o.text ?? _inheritedText(o))['font-size']) ?? 14;
            final iconEst = o.elementKids.where((c) => c.tag == 'svg' || c.tag == 'img' || c.tag == 'icon').length * 24.0;
            used += txt.length * fs * 0.72 + iconEst + (_padding(o) + _border(o)).h + _pxOf(o, 'margin-left') + _pxOf(o, 'margin-right') + 12;
            continue;
          }
          return no(_heldToContent);
        }
        used += pxW + _pxOf(o, 'margin-left') + _pxOf(o, 'margin-right');
      }
      if (options.referenceOnly ? used > 2 * _shortLeast : used > availRoom - 4.0) {
        if (!options.referenceOnly &&
            items.length == 1 &&
            k is Node &&
            !hasAutoH &&
            !horizScroll &&
            growing == 0 &&
            !_isSafe(n['justify-content']) &&
            !_isSafe(n['align-items']) &&
            (justify == 'MainAxisAlignment.start' ||
                (knownW && (justify == 'MainAxisAlignment.center' || justify == 'MainAxisAlignment.end')))) {
          kinds[i] = _Along.rigid;
          shrinking--;
          continue;
        }
        return no(_heldToContent);
      }
    }
    // Words kept whole beside a cut label by their own font alone give way with
    // it where larger text would set them past the line.
    var wholeInOwn = true;
    if (!options.referenceOnly && !byWeight && shrinking > 0 && _rigidOutgrows(n, items, kinds, gap)) {
      wholeInOwn = false;
      if (_rigidOutgrows(n, items, kinds, gap, wholeInOwn: false)) {
        return no('rigid-past-line-at-large-text');
      }
    }
    // A Row that overflows draws Flutter's overflow stripes, and starts its
    // items at its start edge where CSS centres or ends them (9.5): rigid
    // items alone only where they cannot overflow it, OR wrapped in Flutter's
    // OverflowBox(fit: deferToChild, maxWidth: infinity) when alignment is
    // start/center/end (CSS Flexbox §9.5 without overflow stripes).
    // A line no narrower than its items stands out of a narrower box as well,
    // where the box round it has not made the room.
    final wideAsOwn = wideAsItems && n['min-width'] == 'max-content' && _hasItsWidth[n] != true;
    var overflowRow = wideAsOwn;
    if (growing == 0 && shrinking == 0 && squeezed && !fitsOwn && (gapViewport || !_rigidFit(n, items, gap))) {
      // In plain mode, short unbreakable / button / icon rows whose estimated
      // combined width comfortably fits inside narrow mobile viewports (no risk
      // of RenderFlex overflow stripes).
      final estGap = gapViewport ? math.max(gap, 16.0) : gap;
      if (options.referenceOnly ||
          !(_estimatedRigidFit(n, items, estGap) ||
              (!gapViewport &&
                  items.every((k) => _contentRigid(k, n) || _contentRigid(k, n, asItem: true)) &&
                  (heldToContent || _naturalFit(n, items, gap))))) {
        final canOverflowBox = !options.referenceOnly &&
            !reverse &&
            knownW &&
            !hasAutoH &&
            !horizScroll &&
            !_isSafe(n['justify-content']) &&
            !_isSafe(n['align-items']) &&
            (justify == 'MainAxisAlignment.start' ||
                (knownW && (justify == 'MainAxisAlignment.center' || justify == 'MainAxisAlignment.end')));
        if (canOverflowBox && !inside) {
          overflowRow = true;
        } else {
          return no('rigid-past-line');
        }
      }
    }
    // A Row's least and greatest widths are CSS's where every rigid item is
    // as narrow at its least as at its most and at most one item grows; a
    // Row whose widths are not must be one nothing measures: its width
    // comes from above (css-sizing-3 5.1, css-flexbox-1 9.9.1).
    final exact =
        shrinking == 0 &&
        growing <= 1 &&
        [
          for (final (i, k) in items.indexed)
            kinds[i] != _Along.rigid || (k is Run ? runUnbreakable : _oneWidth(k as Node)),
        ].every((e) => e);
    if (options.referenceOnly && !exact && !_widthFromAbove(n)) {
      return no('content-measured-widths');
    }
    // An intrinsically-sized row (`!knownW`) with no growing items and a single
    // non-ellipsis shrinking item measures to its content width in CSS Flexbox
    // (§9.2), so promote that item to rigid when the row fits comfortably.
    if (!options.referenceOnly &&
        !byWeight &&
        !knownW &&
        !squeezedAbove &&
        inner.parent != Parent.flexLine &&
        (!parentSqueezes || parentFitsNatural) &&
        growing == 0 &&
        shrinking == 1 &&
        !hasAutoH &&
        !inTableCell) {
      final si = kinds.indexOf(_Along.shrinks);
      final sk = items[si];
      final fitParentSlot = _fitRigidSlotNodes.contains(n);
      final hasEllipsis = sk is Node && sk['text-overflow'] == 'ellipsis';
      final explicit = sk is Node && (_leastZero(sk, row: true) || hasEllipsis);
      final short = sk is Run ? sk.text.trim().length <= 20 : _shortRigid(sk as Node);
      final fitLimit = fitParentSlot ? (_roomForLine(n) ?? 320.0) : 260.0;
      bool fitsSingleAtZoom({required bool ahemSafe}) {
        final was = _closeText;
        _closeText = !ahemSafe;
        try {
          final ancLine = _lineRoom(n, own: !ahemSafe, clampZero: true);
          if (ancLine == double.infinity) return true;
          final effLimit = ancLine != null ? math.min(fitLimit, ancLine) : fitLimit;
          return !gapViewport && _estimatedRigidFit(n, items, gap, maxLimit: effLimit, ahemSafe: ahemSafe);
        } finally {
          _closeText = was;
        }
      }
      if ((!explicit || (fitParentSlot && !hasEllipsis)) &&
          ((short && (couldShrink == 1 || _naturalFit(n, items, gap)) && _larger(() => fitsSingleAtZoom(ahemSafe: false))) ||
              (fitsSingleAtZoom(ahemSafe: true) && _larger(() => fitsSingleAtZoom(ahemSafe: false))))) {
        kinds[si] = _Along.rigid;
        shrinking = 0;
      }
    }
    // A row inside a stock outer Row's `Flexible` slot (`_boundedFlexSlotNodes`)
    // receives finite bounded `maxWidth`, so `Row(mainAxisSize: .min, children:
    // [..., Flexible(...)])` lowers cleanly with zero IntrinsicWidth and zero
    // overflow risk. Keep unpainted left-aligned/spaceBetween-head rows exact
    // even when the shrinking child is a stretched Column; require a naturally
    // content-wide shrinking child whenever `n` paints its own box or is centered/ended.
    final nestedFlexibleRow = !options.referenceOnly &&
        !knownW &&
        _boundedFlexSlotNodes.contains(n) &&
        growing == 0 &&
        shrinking == 1 &&
        !hasAutoH &&
        !inTableCell &&
        (() {
          // If a non-shrinking fixed sibling does not declare `flex-shrink: 0`
          // and the row can overflow, CSS shrinks that sibling proportionally
          // whereas `Row` keeps it fixed — keep `FlexLine` for exact shrink.
          if (!parentFitsNatural && !_loneShrinker(n, items, kinds)) {
            if (_contentFlexSlotNodes.contains(n)) return false;
            for (var i = 0; i < items.length; i++) {
              if (kinds[i] != _Along.rigid) continue;
              final ok = items[i];
              if (ok is Node && (_num(ok['flex-shrink']) ?? 1) != 0) {
                final kw = _bb(ok, 'width', horizontal: true);
                if (kw != null && kw.isPx) return false;
              }
            }
          }
          final p = n.parent;
          if (p == null) return false;
          final ownPaint = (n['background-color'] ?? 'rgba(0, 0, 0, 0)') != 'rgba(0, 0, 0, 0)' ||
              (n['background-image'] ?? 'none') != 'none' ||
              !(_padding(n) + _border(n)).isZero ||
              _drawsShadow(n['box-shadow'], inset: false);
          final pj = p['justify-content'] ?? 'normal';
          final pKids = [for (final c in _inFlow(p)) if (c is Node || (c as Run).text.trim().isNotEmpty) c];
          final safeStretchHost = !ownPaint &&
              (const {'normal', 'flex-start', 'start'}.contains(pj) ||
                  (pj == 'space-between' && pKids.length == 2 && identical(pKids.first, n)));
          if (safeStretchHost) return true;
          final si = kinds.indexOf(_Along.shrinks);
          final sk = items[si];
          return sk is Run || (sk is Node && sk.elementKids.isEmpty && !_isFlexBox(sk));
        })();
    // `Row(mainAxisSize: .min)` with one loose `Flexible` is as wide as its
    // content in any room, and gives up width there only: a content-sized line
    // with one item that shrinks (css-flexbox-1 9.7), in every slot that
    // leaves it its min-content.
    final contentSizedRow = !options.referenceOnly &&
        !knownW &&
        growing == 0 &&
        shrinking == 1 &&
        !horizScroll &&
        !gapViewport &&
        !inTableCell &&
        !_naturalSlotNodes.contains(n) &&
        !ratioAtContent &&
        !kids.whereType<Node>().any(_ratioLineIn) &&
        !_depthMisread(n) &&
        (items.length == 1 || !_baselineUsed(n)) &&
        (label != null || _loneShrinker(n, items, kinds)) &&
        ((((heldToContent || (inner.parent == Parent.flexLine && _heldToMinContent(n)))) &&
                items.indexed.every(
                  (e) =>
                      kinds[e.$1] != _Along.rigid ||
                      _contentRigid(e.$2, n, asItem: true) ||
                      (e.$2 is Node && _oneWidth(e.$2 as Node)),
                )) ||
            (inner.parent != Parent.flexLine &&
                (!parentSqueezes || _boundedFlexSlotNodes.contains(n)) &&
                _minContentFits(n)) ||
            (kids.every((k) => k is! Node || !(k.hasRepeat || k.hasSlot || k.slotExpr != null)) &&
                _leavesLabel(n, items, kinds.indexOf(_Along.shrinks), gap)));
    if ((growing > 0 || shrinking > 0) && !knownW && !nestedFlexibleRow && !contentSizedRow && !byWeight) {
      return no('flexible-unknown-width');
    }
    if (growing == 1 && !options.referenceOnly && !byWeight) {
      final gi = kinds.indexOf(_Along.grows);
      final kn = items[gi] as Node;
      if (!_leastZero(kn, row: true)) {
        final least = _leastWidth(kn);
        // CSS Flexbox §4.5: a growing horizontal flex row or grid item without
        // `min-width: 0` / scroll clipping has a non-zero automatic minimum
        // width (`min-content`); Flutter `Expanded` would squeeze it past that.
        final isHorizBox =
            (_isFlexBox(kn) && !_columnFlex(kn)) || _display(kn) == 'grid' || _display(kn) == 'inline-grid';
        if (isHorizBox && least == null) {
          return no('grow-content-floor');
        }
        if (least != null) {
          final nBox = _bb(n, 'width', horizontal: true);
          final nFrameH = (_padding(n) + _border(n)).h;
          final ancW = (nBox != null && nBox.isPx)
              ? null
              : _roomForLine(n);
          final rowRoomW = (nBox != null && nBox.isPx)
              ? nBox.px - nFrameH
              : (ancW != null ? math.min(ancW - nFrameH, _lineRoom(n) ?? double.infinity) : null);
          if (rowRoomW != null) {
            var nonGrowW = gap * (items.length - 1);
            for (final (j, o) in items.indexed) {
              if (j == gi) continue;
              if (o is Node) {
                nonGrowW += _estMinRigidSiblingW(o);
              } else {
                nonGrowW += (o as Run).text.trim().length * (px(t['font-size']) ?? 14) * 0.5;
              }
            }
            if (least + _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right') > rowRoomW - nonGrowW - 2.0) {
              return no('grow-content-floor');
            }
          } else if (isHorizBox && least > 80.0) {
            return no('grow-content-floor');
          }
        }
      }
    }
    final hoistHorizPadNodes = Set<Node>.identity();
    if (growing > 1 && !byWeight) {
      double? sharedFrameH;
      double? sharedGrow;
      final nBox = _bb(n, 'width', horizontal: true);
      final nFrameH = (_padding(n) + _border(n)).h;
      final ancW = (nBox != null && nBox.isPx)
          ? null
          : _ancestorRoomW(n, allowRootFloor: !options.referenceOnly, bandFloor: !options.referenceOnly);
      final rowRoomW = (nBox != null && nBox.isPx)
          ? nBox.px - nFrameH
          : (ancW != null ? ancW - nFrameH : null);
      var nonGrowW = gap * (items.length - 1);
      var allNonGrowKnown = true;
      for (final (i, k) in items.indexed) {
        if (kinds[i] == _Along.grows) continue;
        if (k is Node) {
          final kw = _bb(k, 'width', horizontal: true);
          if (kw != null && kw.isPx) {
            nonGrowW += kw.px + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
            continue;
          }
          if (k.tag == 'svg') {
            final sw = _svgAttrSize(k, attrsOnly: true).$1;
            if (sw != null) {
              nonGrowW += sw + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
              continue;
            }
          }
        }
        allNonGrowKnown = false;
      }
      final definiteShare = rowRoomW != null && allNonGrowKnown;
      final growShare = definiteShare
          ? (rowRoomW - nonGrowW) / growing
          : (280.0 / items.length) - gap - 8;
      bool canHoistHorizPad(Node kn) {
        if (options.referenceOnly || !_borderBox(kn) || !_basisZero(kn)) return false;
        if (kn.hasRepeat || kn.hasSlot) return false;
        if ((kn['position'] ?? 'static') != 'static' || (_absAt[kn]?.isNotEmpty ?? false)) return false;
        if ((kn['transform'] ?? 'none') != 'none' ||
            (kn['filter'] ?? 'none') != 'none' ||
            (kn['container-type'] ?? 'normal') != 'normal') {
          return false;
        }
        if (kn.attrs.containsKey('href') ||
            const {'a', 'button', 'summary', 'label', 'input', 'select', 'textarea'}.contains(kn.tag) ||
            const {'button', 'link', 'tab', 'menuitem', 'option'}.contains(kn.attrs['role']) ||
            (kn.id != null && (_owned.containsKey(kn.id) || (_toggles[kn.id]?.isNotEmpty ?? false)))) {
          return false;
        }
        final pad = _padding(kn);
        if (pad.h <= 0 || !_border(kn).isZero) return false;
        if (pad.x != null && (pad.x!.containsKey('left') || pad.x!.containsKey('right'))) return false;
        if ((kn['background-color'] ?? 'rgba(0, 0, 0, 0)') != 'rgba(0, 0, 0, 0)' ||
            (kn['background-image'] ?? 'none') != 'none' ||
            _drawsShadow(kn['box-shadow'], inset: false) ||
            (kn['backdrop-filter'] ?? 'none') != 'none' ||
            _clips(kn) ||
            _radius(kn).$1 != null ||
            kn.states.isNotEmpty ||
            kn.ranges.isNotEmpty) {
          return false;
        }
        return true;
      }

      for (final (i, k) in items.indexed) {
        if (kinds[i] != _Along.grows) continue;
        final kn = k as Node;
        final least = _leastWidth(kn) ?? double.infinity;
        final okZeroMin = _leastZero(kn, row: true) ||
            (!options.referenceOnly &&
                (least == 0 || ((definiteShare || items.length <= 4) && least <= growShare - (definiteShare ? 2 : 0))));
        if (parted.containsKey(kn)) continue;
        if (!_basisZero(kn) || !okZeroMin) return no('content-basis-grow');
        if (_pxOf(kn, 'margin-left') != 0 || _pxOf(kn, 'margin-right') != 0) {
          return no('grow-with-margins');
        }
        // Padding and borders stand outside the shares under content-box (9.7),
        // and under border-box they floor `flex-basis: 0` at `padding + border`,
        // so unequal horizontal frame widths — OR unequal `flex-grow` weights
        // with any non-zero horizontal frame — skew the distribution compared
        // to Flutter `Expanded(flex: grow)` shares. Unpainted border-box
        // horizontal padding can be hoisted into fixed `SizedBox` spacers
        // beside `Expanded` so every growing item shares exact free space.
        var frameH = (_padding(kn) + _border(kn)).h;
        final growW = _num(kn['flex-grow']) ?? 1.0;
        if (frameH != 0 && canHoistHorizPad(kn)) {
          hoistHorizPadNodes.add(kn);
          frameH = 0;
        }
        if (frameH != 0 && (options.referenceOnly || !_borderBox(kn))) {
          return no('grow-with-frame');
        }
        if (sharedFrameH == null) {
          sharedFrameH = frameH;
          sharedGrow = growW;
        } else if ((frameH - sharedFrameH).abs() > 0.5 ||
            ((frameH > 0.5 || sharedFrameH > 0.5) && (growW - sharedGrow!).abs() > 0.01)) {
          return no('grow-with-frame');
        }
      }
    }
    final rowGrowPairs = [
      for (var i = 0; i < items.length; i++)
        if (kinds[i] == _Along.grows)
          (items[i] as Node, parted[items[i]] ?? (identical(items[i], whole) ? 1.0 : _num((items[i] as Node)['flex-grow'])!)),
    ];
    final totalRowGrow = rowGrowPairs.fold<double>(0.0, (acc, e) => acc + e.$2);
    if (rowGrowPairs.isNotEmpty && parted.isEmpty && totalRowGrow < 1.0 - 1e-4) {
      return no('partial-grow-sum');
    }
    final Map<Node, int>? rowGrowFlex = shares != null
        ? {for (final (i, k) in items.indexed) if (kinds[i] == _Along.grows) k as Node: shares.flex[i]!}
        : rowGrowPairs.isEmpty
        ? const {}
        : _rationalFlexWeights(rowGrowPairs);
    if (rowGrowFlex == null) return no('fractional-grow');
    // Across the line: an item is stretched to the line's depth unless it
    // states its own (css-flexbox-1 9.4 step 11) or is aligned apart.
    const stretchA = 'CrossAxisAlignment.stretch';
    final crossOf = <String>[];
    final stated = <bool>[];
    var mixedCross = false;
    for (final k in items) {
      if (k is Run) {
        crossOf.add(align);
        stated.add(false);
        continue;
      }
      final kn = k as Node;
      final self = _bare(kn['align-self']);
      final own = self == null || self == 'auto' || self == 'normal' ? align : _align(self);
      if (align != stretchA && own != align) {
        if (options.referenceOnly ||
            align == 'CrossAxisAlignment.baseline' ||
            own == 'CrossAxisAlignment.baseline') {
          return no('mixed-cross-alignment');
        }
        mixedCross = true;
      }
      final h = _bb(kn, 'height', horizontal: false);
      final s =
          (h != null && (h.isFixed || (knownHigh && h.share != null && !_isFullHeightShare(kn)))) ||
          (kn.tag == 'svg' && h == null && _svgAttrSize(kn, attrsOnly: true).$2 != null);
      if (own == stretchA && !s && _pictureTags.contains(kn.tag)) return no('stretched-picture');
      crossOf.add(own);
      stated.add(s);
    }
    // Where every item states its depth and none is aligned apart, none is
    // stretched: each stands at the top.
    final high = _bb(n, 'height', horizontal: false);
    // When `n` is a FlexLine item, its stated height is hoisted onto `FlexCell`,
    // not a `SizedBox(height: ...)` around `Row`, so `FlexLine._measureMain`
    // probes `Row` with unbounded height and still needs `IntrinsicHeight`.
    final hasOwnSizedH = inner.parent != Parent.flexLine && (high != null && high.isFixed);
    var rowAlign = align;
    if (mixedCross) {
      if (!hasOwnSizedH && items.any((k) => k is Node && _Grid._hasStickyOrScroll(k))) {
        return no('mixed-cross-alignment');
      }
      rowAlign = stretchA;
    } else if (align == stretchA && crossOf.every((o) => o == stretchA)) {
      // Every item either states its own fixed height, OR every item is a
      // single-line non-wrapping unpainted leaf with the EXACT same line height
      // (so CrossAxisAlignment.start produces identical layout box heights AND
      // pixels without an IntrinsicHeight pass).
      if (stated.every((s) => s)) {
        rowAlign = 'CrossAxisAlignment.start';
      } else if (!options.referenceOnly &&
          !hasOwnSizedH &&
          (items.length == 1 || items.any((k) => k is Node && _hasNarrowConstrainedText(k, lines: _Lines.any))) &&
          _stretchUnseen(n, items, stated, tightH: inner.tightH)) {
        rowAlign = 'CrossAxisAlignment.start';
      } else if (!options.referenceOnly &&
          !hasOwnSizedH &&
          items.any(
            (k) => k is Node && (_hasNarrowConstrainedText(k, lines: _Lines.any) || _Grid._hasStickyOrScroll(k)),
          ) &&
          _itemsRestAt(items) != null) {
        rowAlign = _itemsRestAt(items)!;
      } else if (!options.referenceOnly && items.length >= 2) {
        final nBox = _bb(n, 'width', horizontal: true);
        final roomW = (nBox != null && nBox.isPx)
            ? nBox.px
            : _ancestorRoomW(n, allowRootFloor: true, bandFloor: page.bands.length <= 1);
        final rowFitsOneLine = !gapViewport &&
            roomW != null &&
            _estimatedRigidFit(n, items, gap, maxLimit: roomW - (_padding(n) + _border(n)).h - 8);
        double? commonH;
        var allEqualSingleLine = true;
        for (var i = 0; i < items.length; i++) {
          final k = items[i];
          double? ih;
          if (stated[i]) {
            final kn = k as Node;
            final kh = _bb(kn, 'height', horizontal: false);
            final baseH = kh != null && kh.isPx ? kh.px : (kn.tag == 'svg' ? _svgAttrSize(kn, attrsOnly: true).$2 : null);
            if (baseH != null) ih = baseH + _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom');
          } else if (k is Run) {
            if (rowFitsOneLine && k.text.trim().length <= 24 && !k.text.contains('\n')) {
              ih = _lineHeightPx(t);
            }
          } else {
            final kn = k as Node;
            final kh = _bb(kn, 'height', horizontal: false);
            final kMinH = parseLen(_laid(kn, 'min-height'));
            final kd = _display(kn);
            final isPlainLeaf = (_absAt[kn] ?? const []).isEmpty &&
                !_clips(kn) &&
                !_scrolls(kn) &&
                (kn['background-color'] ?? 'rgba(0, 0, 0, 0)') == 'rgba(0, 0, 0, 0)' &&
                (kn['background-image'] ?? 'none') == 'none' &&
                _border(kn).isZero &&
                !_drawsShadow(kn['box-shadow'], inset: false) &&
                (kn['outline-style'] ?? 'none') == 'none' &&
                (kn['backdrop-filter'] ?? 'none') == 'none' &&
                _pxOf(kn, 'margin-top') == 0 &&
                _pxOf(kn, 'margin-bottom') == 0 &&
                (kh == null || kh.isAuto) &&
                (kMinH == null || kMinH.isAuto || kMinH.isZero) &&
                kd != 'flex' &&
                kd != 'inline-flex' &&
                kd != 'grid' &&
                kd != 'inline-grid' &&
                !kd.startsWith('table') &&
                !_pictureTags.contains(kn.tag) &&
                !_formTags.contains(kn.tag) &&
                !_embedTags.contains(kn.tag) &&
                kn.elementKids.isEmpty;
            if (isPlainLeaf) {
              final th = _textHigh(kn);
              final txt = Emitter._textOf(kn).trim();
              if (th != null && (_unbreakable(kn) || (rowFitsOneLine && txt.length <= 24 && !txt.contains('\n')))) {
                ih = th;
              }
            }
          }
          if (ih == null) {
            allEqualSingleLine = false;
            break;
          }
          if (commonH == null) {
            commonH = ih;
          } else if ((ih - commonH).abs() > 0.1) {
            allEqualSingleLine = false;
            break;
          }
        }
        if (allEqualSingleLine && commonH != null) {
          rowAlign = 'CrossAxisAlignment.start';
        }
      }
    }
    final rowStretch = rowAlign == stretchA;
    // Flutter holds an item to the line's depth, where CSS lets a taller
    // one hang out of a line of a stated height: defer to `OverflowBox`
    // (`overflowCross`) only when every precondition for `overflowCross` holds.
    var forceOverflowCross = false;
    final perItemOverflowCross = <int>{};
    if (rowHigh != null && rowHigh.isPx) {
      final room = rowHigh.px - (_padding(n) + _border(n)).v;
      final tallItemIdx = <int>[];
      for (final (i, k) in items.indexed) {
        final h = k is Run
            ? _lineHeightPx(t)
            : (options.referenceOnly ? _textHigh(k as Node) : _minItemHeight(k as Node));
        // A line of text grows taller under larger text scales; check 1.5x too.
        final larger = options.referenceOnly
            ? h
            : _larger(() => k is Run ? _lineHeightPx(t) * _zoom : _minItemHeight(k as Node));
        if ((h != null && h > room + 0.01) || (larger != null && larger > room + 0.01)) {
          tallItemIdx.add(i);
        }
      }
      if (tallItemIdx.isNotEmpty) {
        final canOverflowCross = !options.referenceOnly &&
            hasOwnSizedH &&
            !n.ranges.any(
              (r) =>
                  r.style.containsKey('height') ||
                  r.style.containsKey('padding-top') ||
                  r.style.containsKey('padding-bottom'),
            ) &&
            !horizScroll &&
            !rowStretch &&
            !mixedCross &&
            rowAlign != 'CrossAxisAlignment.baseline' &&
            !_isSafe(n['align-items']) &&
            items.every((k) => k is! Node || (parseLen(k['height'])?.share ?? 0) == 0);
        final canPerItemOverflow = !options.referenceOnly &&
            !canOverflowCross &&
            mixedCross &&
            hasOwnSizedH &&
            !horizScroll &&
            rowAlign != 'CrossAxisAlignment.baseline' &&
            !_isSafe(n['align-items']) &&
            tallItemIdx.every(
              (i) =>
                  crossOf[i] != stretchA &&
                  (items[i] is! Node || (parseLen((items[i] as Node)['height'])?.share ?? 0) == 0),
            );
        if (!canOverflowCross && !canPerItemOverflow) return no('item-taller-than-line');
        if (canOverflowCross) forceOverflowCross = true;
        if (canPerItemOverflow) perItemOverflowCross.addAll(tallItemIdx);
      }
    }
    final synthBaselineH = <int, double>{};
    if (rowAlign == 'CrossAxisAlignment.baseline') {
      for (final (i, k) in items.indexed) {
        if (k is! Node || _hasRealTextBaseline(k)) continue;
        if (options.referenceOnly) return no('no-text-baseline');
        final isFixedIcon = k.tag == 'svg' ||
            k.tag == 'img' ||
            ((_num(k['flex-grow']) ?? 0) == 0 && (_bb(k, 'width', horizontal: true)?.isPx ?? false));
        final bh = isFixedIcon ? _fixedBaselineHeight(k) : null;
        if (bh == null || bh < 1.0) return no('no-text-baseline');
        synthBaselineH[i] = bh;
      }
    }
    if (rowStretch && !hasOwnSizedH && items.any((k) => k is Node && _Grid._hasStickyOrScroll(k))) {
      return no('sticky-or-scroll-in-intrinsic-height');
    }
    if (rowStretch &&
        !hasOwnSizedH &&
        items.any((k) => k is Node && _hasNarrowConstrainedText(k, lines: _Lines.held))) {
      return no('max-width-text-in-intrinsic-height');
    }
    if (!options.referenceOnly && rowStretch && !hasOwnSizedH && _risesInState(items, row: true, gap: gap)) {
      return no('state-paints-over-next');
    }
    if (!options.referenceOnly && !byWeight && growing > 0 && !horizScroll && _outgrowsGrowing(n, items, kinds, gap)) {
      return no('rigid-past-line-at-large-text');
    }
    final gives = shares != null
        ? {for (final (i, k) in kinds.indexed) if (k == _Along.shrinks) i: shares.flex[i]!}
        : options.referenceOnly || growing > 0 || horizScroll || overflowRow || autoSplit != null || wideAsItems || _atMaxContent(n)
        ? const <int, int>{}
        : _slack(n, items, kinds, gap, wholeInOwn: wholeInOwn, lone: label != null);
    if (gives == null) {
      // Items that all keep their width (including single unbroken words with
      // `overflow-wrap: normal` / `word-break: normal` that cannot wrap under
      // CSS Flexbox §4.5) stand out of the line, as CSS has them (§9.5).
      bool wrapsOnSpaceOrBreak(Kid k) {
        if (!_wrapsToFit(k, n)) return false;
        final txt = (k is Run ? k.text : Emitter._textOf(k as Node)).trim();
        if (RegExp(r'[\s-]').hasMatch(txt)) return true;
        final host = k is Node ? k : n;
        final kt = host.text ?? _inheritedText(host);
        final ow = host['overflow-wrap'] ?? kt['overflow-wrap'];
        final wb = host['word-break'] ?? kt['word-break'];
        return const {'break-word', 'anywhere'}.contains(ow) || wb == 'break-all';
      }

      final stands =
          knownW &&
          !reverse &&
          !hasAutoH &&
          !_isSafe(n['justify-content']) &&
          !_isSafe(n['align-items']) &&
          const {'MainAxisAlignment.start', 'MainAxisAlignment.center', 'MainAxisAlignment.end'}.contains(justify) &&
          shrinking == 0 &&
          items.every((k) => !wrapsOnSpaceOrBreak(k) && !_cutsToFit(k));
      if (!stands || inside) return no('proportional-shrink');
      overflowRow = true;
    }
    var slack = gives ?? const <int, int>{};
    // A Row of shares is measured as if each were as wide as the widest makes
    // it: wider than its items, where the line is as wide as they are.
    if (slack.length > 1 && _sharesMeasureWide(n, items, slack, gap, knownW: knownW)) {
      return no('shares-at-content-width');
    }
    if (hasAutoH && slack.isNotEmpty && !byWeight) {
      autoSplit = parts ? _autoSplit(items, align) : null;
      final widest = slack.entries.reduce((a, b) => b.value > a.value ? b : a);
      slack = autoSplit == null ? const {} : {widest.key: 1};
    }
    // A `Row` draws stripes where it is short of room, so that one is written
    // only of a line that is known to hold what keeps its width. Of one that is
    // not, a phrase beside the rest gives way, or the items stand out of the
    // line as CSS has them (css-flexbox-1 9.5).
    _Room? left;
    var leasts = false;
    // Why not, where it holds them only if each asks for its whole width also at
    // its least: which is told of what it is built as.
    String? unproven;
    if (!options.referenceOnly && !overflowRow && !horizScroll) {
      _Holds holds(Map<int, int> gives) =>
          _rowHolds(
            n,
            items,
            kinds,
            gives,
            gap,
            extra: hoistHorizPadNodes.fold(0, (a, k) => a + _padding(k).h),
            most: shares?.most ?? const {},
          );
      var held = holds(slack);
      final rigidOnly = growing == 0 && shrinking == 0 && slack.isEmpty && !hasAutoH;
      if (held.fact != FitFact.proven && rigidOnly) {
        final phrases = [
          for (final (i, k) in items.indexed)
            if (_wrapsToFit(k, n) && (k is Run || (_num((k as Node)['flex-shrink']) ?? 1) != 0)) i,
        ];
        if (phrases.length == 1) {
          final gives = {phrases.single: 1}, beside = holds(gives);
          if (beside.fact == FitFact.proven) {
            slack = gives;
            held = beside;
          }
        }
      }
      if (held.fact != FitFact.proven) {
        final standsOut =
            rigidOnly &&
            !inside &&
            !reverse &&
            !gapViewport &&
            !_isSafe(n['justify-content']) &&
            !_isSafe(n['align-items']) &&
            const {'MainAxisAlignment.start', 'MainAxisAlignment.center', 'MainAxisAlignment.end'}.contains(justify);
        if (standsOut) {
          overflowRow = true;
        } else {
          final why = held.fact == FitFact.refuted ? _pastTheLine : _roomUnknown;
          if (!_slotHoldsLeast(n)) return no(why);
          unproven = why;
        }
      }
      left = held.left;
      leasts = held.least;
    }
    // Each of those that give way, or grow, has its share of what is left.
    int weight(int i) => switch (kinds[i]) {
      _Along.grows => rowGrowFlex[items[i]] ?? (_num((items[i] as Node)['flex-grow']) ?? 1).round(),
      _Along.shrinks => slack[i] ?? 1,
      _ => slack[i] ?? 0,
    };
    var weights = 0;
    for (final (i, k) in items.indexed) {
      weights += weight(i);
      // An auto margin is a `Spacer`.
      if (k is Node && autoSplit == null && !spent) {
        weights += ['margin-left', 'margin-right'].where((m) => k[m] == 'auto').length;
      }
    }
    // The width of the item at [i], with its margins, where that is not all it
    // asks for.
    double? itemRoom(int i) {
      if (weight(i) == 0) return null;
      final room = left == null ? 0.0 : (_zoom == 1 ? left.now : left.large) * weight(i) / weights;
      final own = kinds[i] == _Along.grows ? null : _asksFor(items[i], n);
      return own != null && own <= room ? null : room;
    }

    final slotRooms = shares != null || (slack.isEmpty && shrinking != 1)
        ? const <Null>[]
        : _roomsBeside(n, items, slack, gap);
    final explicitGap =
        ((hasAutoH && autoSplit == null) || hoistHorizPadNodes.isNotEmpty || drawnBack.isNotEmpty) &&
        (gapX != null || gap != 0);
    // An `Align` takes the whole share a `Flexible` leaves it, which keeps
    // the next item, or the line's own alignment, off the item.
    bool ownWidth(int i) =>
        !options.referenceOnly && (kinds[i] == _Along.shrinks || slack.containsKey(i)) && items.length > 1;
    // Beside an item that grows, one that gives way has the whole of its share
    // and stands at the side of it that is away from what grows: the line ends
    // where its last item does.
    final grows = kinds.lastIndexOf(_Along.grows);
    X shared(int i, X child) {
      final flex = slack[i];
      if (grows == -1 || rowStretch) return _flexible(child, flex);
      return Call(
        'Expanded',
        named: {
          'flex': flex == null || flex == 1 ? null : Lit('$flex'),
          'child': Call(
            'Align',
            named: {
              'alignment': Lit((i > grows) == reverse ? 'Alignment.centerLeft' : 'Alignment.centerRight'),
              'heightFactor': const Lit('1'),
              'child': child,
            },
          ),
        },
      );
    }

    final children = <X>[];
    for (final (i, k) in items.indexed) {
      if (explicitGap && i > 0) {
        final room = gap + (drawnBack.contains(k) ? _pxOf(k as Node, 'margin-left') : 0);
        if (room > 0) children.add(Call('SizedBox', named: {'width': room == gap ? gapX ?? nx(gap) : nx(room)}));
      }
      if (k is Run) {
        X child = _text(n, [k]);
        if (rowStretch) {
          final itemAlign = switch (crossOf[i]) {
            'CrossAxisAlignment.center' => 'Alignment.centerLeft',
            'CrossAxisAlignment.end' => 'Alignment.bottomLeft',
            _ => 'Alignment.topLeft',
          };
          final innerChild = perItemOverflowCross.contains(i)
              ? Call(
                  'OverflowBox',
                  named: {
                    'alignment': Lit(itemAlign),
                    'minHeight': const Lit('0'),
                    'maxHeight': const Lit('double.infinity'),
                    'fit': const Lit('.deferToChild'),
                    'child': child,
                  },
                )
              : child;
          child = Call(
            'Align',
            named: {
              'alignment': Lit(itemAlign),
              'widthFactor': reverse || ownWidth(i) ? const Lit('1') : null,
              'child': innerChild,
            },
          );
        }
        if (kinds[i] == _Along.shrinks || slack.containsKey(i)) {
          child = byWeight ? shared(i, child) : _flexible(child, slack[i]);
        } else if (unproven != null && !_wholeAtLeast(child)) {
          return no(unproven);
        }
        children.add(_heldTo(shares?.most[i], child));
        continue;
      }
      final kn = k as Node;
      final autoL = kn['margin-left'] == 'auto';
      final autoR = kn['margin-right'] == 'auto';
      if (autoL && autoSplit == null && !spent) children.add(Call('Spacer'));
      final most = shares?.most[i];
      final stretched = rowStretch && crossOf[i] == stretchA && !stated[i];
      final isExpandedSlot = kinds[i] == _Along.grows;
      final isBoundedFlexSlot =
          !options.referenceOnly && ((knownW || contentSizedRow || byWeight) && kinds[i] == _Along.shrinks || most != null);
      final isFitRigidSlot = !options.referenceOnly &&
          (knownW || fitRigidChild || naturalSlot || heldToContent || contentSizedRow) &&
          kinds[i] == _Along.rigid &&
          most == null &&
          _isFlexBox(kn) &&
          !_columnFlex(kn) &&
          !overflowRow &&
          !gapViewport;
      final isNaturalSlot = !options.referenceOnly && kinds[i] == _Along.rigid && most == null;
      final hoistHPad = hoistHorizPadNodes.contains(kn);
      final hoistedPad = hoistHPad ? _padding(kn) : Edges.zero;
      if (isNaturalSlot) _naturalSlotNodes.add(kn);
      if (isExpandedSlot) _plainExpandedNodes.add(kn);
      if (isBoundedFlexSlot) _boundedFlexSlotNodes.add(kn);
      if (isBoundedFlexSlot && !knownW) _contentFlexSlotNodes.add(kn);
      if (isFitRigidSlot) _fitRigidSlotNodes.add(kn);
      if (hoistHPad) _hoistedHorizPadNodes.add(kn);
      final isSlackSlot = slack.containsKey(i);
      if (isSlackSlot) _slackSlotNodes.add(kn);
      if (most != null) {
        _stockSlots[kn] = (now: most, large: most, read: most);
      } else if (left != null && weight(i) > 0) {
        final part = weight(i) / weights;
        _stockSlots[kn] = (now: left.now * part, large: left.large * part, read: left.read * part);
      }
      final slot = shares == null ? null : _stockSlots[kn];
      final slotRoom = slot != null
          ? (any: math.min(slot.now, slot.large), own: slot.now)
          : isSlackSlot || isBoundedFlexSlot
          ? slotRooms.elementAtOrNull(i)
          : null;
      if (slotRoom != null) _slotRooms[kn] = slotRoom;
      _leastSlots[kn] = leasts && weight(i) > 0;
      _plainRowNodes.add(n);
      X child;
      try {
        child = _box(kn, Ctx(Parent.row, tightW: isExpandedSlot, tightH: stretched || wholeHigh(kn)));
        if (!stretched && wholeHigh(kn)) {
          child = Call('SizedBox', named: {'height': const Lit('double.infinity'), 'child': child});
        }
      } finally {
        _plainRowNodes.remove(n);
        if (hoistHPad) _hoistedHorizPadNodes.remove(kn);
        if (isExpandedSlot) _plainExpandedNodes.remove(kn);
        if (isBoundedFlexSlot) _boundedFlexSlotNodes.remove(kn);
        _contentFlexSlotNodes.remove(kn);
        if (isFitRigidSlot) _fitRigidSlotNodes.remove(kn);
        if (isNaturalSlot) _naturalSlotNodes.remove(kn);
        _slackSlotNodes.remove(kn);
        _slotRooms.remove(kn);
        _stockSlots[kn] = null;
        _leastSlots[kn] = null;
      }
      if (!stretched && !wholeHigh(kn)) {
        if (!stated[i]) child = _contentHigh(child);
        if (rowStretch) {
          final itemAlign = switch (crossOf[i]) {
            'CrossAxisAlignment.center' => 'Alignment.centerLeft',
            'CrossAxisAlignment.end' => 'Alignment.bottomLeft',
            _ => 'Alignment.topLeft',
          };
          child = Emitter._wrapInsideSticky(
            child,
            (inner) {
              var alignChild = kinds[i] == _Along.grows
                  ? Call('SizedBox', named: {'width': const Lit('double.infinity'), 'child': inner})
                  : inner;
              if (perItemOverflowCross.contains(i)) {
                alignChild = Call(
                  'OverflowBox',
                  named: {
                    'alignment': Lit(itemAlign),
                    'minHeight': const Lit('0'),
                    'maxHeight': const Lit('double.infinity'),
                    'fit': const Lit('.deferToChild'),
                    'child': alignChild,
                  },
                );
              }
              return Call(
                'Align',
                named: {
                  'alignment': Lit(itemAlign),
                  'widthFactor': (reverse && kinds[i] != _Along.grows) || ownWidth(i) ? const Lit('1') : null,
                  // `Align` loosens both axes; preserve `Expanded`'s tight main-axis
                  // width so growing empty/divider items do not collapse to `minWidth`.
                  'child': alignChild,
                },
              );
            },
          );
        }
      }
      final w = _bb(kn, 'width', horizontal: true);
      if (kinds[i] != _Along.grows &&
          kn.slotExpr == null &&
          !(w != null && w.isFixed) &&
          (!_contentWide(child) ||
              (isNaturalSlot && _partsWidth(child)) ||
              // A rigid item takes its whole width, also at its least.
              (!options.referenceOnly &&
                  kinds[i] == _Along.rigid &&
                  _columnFlex(kn) &&
                  !_contentRigid(kn, n, asItem: true) &&
                  _needsTrueMinIntrinsicWidth(n)))) {
        if (_unmeasured(child)) {
          return no('built-by-constraints');
        }
        final useShrink =
            !options.referenceOnly && kinds[i] == _Along.shrinks && !_unbreakable(kn) && _needsTrueMinIntrinsicWidth(n);
        child = Emitter._wrapInsideSticky(
          child,
          (inner) => useShrink ? _shrinkWidth(inner) : Call('IntrinsicWidth', named: {'child': inner}),
        );
      }
      if (unproven != null && weight(i) == 0 && !_wholeAtLeast(child)) return no(unproven);
      final rawMt = parseLen(kn['margin-top'])?.px ?? 0;
      final rawMb = parseLen(kn['margin-bottom'])?.px ?? 0;
      final crossShiftY = rawMt < 0 ? rawMt : (rawMb < 0 ? -rawMb : 0.0);
      var m = _marginEdges(
        kn,
        top: rawMt < 0 ? 0.0 : null,
        bottom: rawMb < 0 ? 0.0 : null,
        skipHorizontal: autoL || autoR,
      );
      if (drawnBack.contains(kn)) m = Edges(0, m.t, m.r, m.b, x: m.x);
      if (overlap(kn) case final over?) {
        m = Edges(math.max(0, m.l), m.t, math.max(0, m.r), m.b, x: m.x);
        child = Call(
          'Align',
          named: {
            'alignment': Lit(over.back ? 'Alignment.centerRight' : 'Alignment.centerLeft'),
            'widthFactor': Lit('${fmt(over.takes)} / ${fmt(over.wide)}'),
            'heightFactor': const Lit('1'),
            'child': child,
          },
        );
      }
      if (!m.isZero) {
        child = Emitter._wrapInsideSticky(
          child,
          (inner) => Call(
            'Padding',
            named: {
              'padding': _insets(m, prop: 'margin', of: kn),
              'child': inner,
            },
          ),
        );
      }
      if (crossShiftY != 0.0) {
        child = Emitter._wrapInsideSticky(
          child,
          (inner) => Call(
            'Transform.translate',
            named: {'offset': Call('Offset', pos: [const Lit('0'), nx(crossShiftY)]), 'child': inner},
            ctorConst: false,
          ),
        );
      }
      if (synthBaselineH[i] case final synthB?) {
        // Synthesize alphabetic baseline at the margin-box bottom edge (CSS
        // Flexbox §8.3) for replaced/empty/overflow-hidden boxes of fixed height
        // inside a stock `Row(crossAxisAlignment: CrossAxisAlignment.baseline)`.
        final baselineVal = double.parse((synthB + math.max(0.0, rawMt) + math.max(0.0, rawMb)).toStringAsFixed(4));
        child = Call(
          'Stack',
          named: {
            'alignment': const Lit('Alignment.topLeft'),
            'children': ListX([
              Call('IgnoreBaseline', named: {'child': child}),
              Call(
                'ExcludeSemantics',
                named: {
                  'child': Call(
                    'Baseline',
                    named: {
                      'baseline': nx(baselineVal),
                      'baselineType': const Lit('TextBaseline.alphabetic'),
                      'child': Call(
                        'Text',
                        pos: [Lit(str(_Text._zwsp))],
                        named: {
                          'textScaler': const Lit('TextScaler.noScaling'),
                          'style': Call('TextStyle', named: {'fontSize': nx(0.01), 'height': const Lit('1')}),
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
      if (kinds[i] == _Along.grows) {
        final f = rowGrowFlex[kn] ?? (_num(kn['flex-grow']) ?? 1).round();
        child = Call('Expanded', named: {'flex': f == 1 ? null : Lit('$f'), 'child': child});
      } else if (kinds[i] == _Along.shrinks || slack.containsKey(i)) {
        child = byWeight ? shared(i, child) : _flexible(child, slack[i]);
      } else {
        child = _heldTo(most, child);
      }
      // The line's own order: from the right in a reversed one.
      final (before, after) = reverse ? (hoistedPad.r, hoistedPad.l) : (hoistedPad.l, hoistedPad.r);
      if (before > 0) children.add(Call('SizedBox', named: {'width': nx(before)}));
      children.add(_wrapSlotLoop(kn, child));
      if (after > 0) children.add(Call('SizedBox', named: {'width': nx(after)}));
      if (autoR && autoSplit == null && !spent) children.add(Call('Spacer'));
    }
    if (autoSplit != null) {
      final gives = slack.isEmpty ? kinds.indexOf(_Along.shrinks) : slack.keys.first;
      _expandAutoSide(n, items, gives, children, autoSplit, align: rowAlign, gap: gap, gapX: gapX);
    }
    if (!options.referenceOnly &&
        rowStretch &&
        !hasOwnSizedH &&
        children.any((c) => Emitter._containsCallNamed(c, 'LayoutBuilder'))) {
      return no('built-by-constraints');
    }
    if (!options.referenceOnly &&
        rowStretch &&
        !hasOwnSizedH &&
        children.any((c) => _linesHeld(c) || _hasWrappingLineBox(c))) {
      return no('line-box-in-intrinsic-height');
    }
    // A box as tall as its share of the line makes it, beside an item that
    // takes its own width first: the line measures the share, and only then
    // how deep it is (css-flexbox-1 9.4 step 7). A line of shares alone, each
    // as wide as the next, stays a Row.
    bool isShare(X c) => c is Call && (c.name == 'Expanded' || c.name == 'Flexible');
    if (!options.referenceOnly &&
        rowStretch &&
        !hasOwnSizedH &&
        children.any((c) => !isShare(c)) &&
        children.any((c) => isShare(c) && _ratioByWidth(c))) {
      return no('ratio-in-share');
    }
    if (!options.referenceOnly && n.id != null && growing == 0) {
      for (final (i, k) in items.indexed) {
        final note = _flexibleNote(n, items, k);
        kinds[i] == _Along.shrinks ? _noteFlexLine(note) : _notePlainFlex(note);
        final gives = _slackNote(n, items, k);
        slack.length == 1 && slack.containsKey(i) ? _noteFlexLine(gives) : _notePlainFlex(gives);
      }
      final all = _slackNote(n, items, null);
      slack.length > 1 ? _noteFlexLine(all) : _notePlainFlex(all);
    }
    stats.plainFlex++;
    X row = Call(
      'Row',
      named: {
        // A line handed no width is as long as its items, as a FlexLine is.
        'mainAxisSize': (overflowRow || !knownW) ? const Lit('MainAxisSize.min') : null,
        'mainAxisAlignment':
            ((overflowRow && !wideAsOwn) || autoSplit != null || justify == 'MainAxisAlignment.start')
            ? null
            : Lit(justify),
        'crossAxisAlignment': rowAlign == 'CrossAxisAlignment.center' ? null : Lit(rowAlign),
        'textDirection': reverse ? const Lit('TextDirection.rtl') : null,
        'textBaseline': rowAlign == 'CrossAxisAlignment.baseline' ? const Lit('TextBaseline.alphabetic') : null,
        'spacing': explicitGap ? null : (gapX ?? (gap == 0 ? null : nx(gap))),
        'children': ListX(
          children,
          flexOrder: _hasStatefulFlexOrder(n)
              ? () {
                  final ord = [
                    for (final e in _inFlowOrdered(n))
                      if (e.$1 is Node || (e.$1 as Run).text.trim().isNotEmpty) (e.$2, e.$3),
                  ];
                  return ord.length == children.length ? ord : null;
                }()
              : null,
        ),
      },
    );
    // Stretched items need the line's depth: as deep as its deepest item.
    // Only a stated height kept on this box bounds it in every pass: css_box
    // measures a column's items with no height to come to (FlexLine._measureMain),
    // and hoists a FlexLine item's height onto its parent FlexCell.
    if (rowStretch && !hasOwnSizedH) row = Call('IntrinsicHeight', named: {'child': row});
    final crossRoomH = high != null && high.isPx ? math.max(0.0, high.px - (_padding(n) + _border(n)).v) : null;
    final overflowCross = !options.referenceOnly &&
        crossRoomH != null &&
        !rowStretch &&
        !items.any((k) => k is Node && (parseLen(k['height'])?.share ?? 0) > 0) &&
        (forceOverflowCross ||
            () {
              bool tallAtZoom() {
                final roomH = crossRoomH;
                for (final (i, k) in items.indexed) {
                  if (k is Run) {
                    if (_lineHeightPx(t) * _zoom > roomH + 0.01) return true;
                    continue;
                  }
                  final kn = k as Node;
                  if ((parseLen(kn['margin-top'])?.px ?? 0) < 0 || (parseLen(kn['margin-bottom'])?.px ?? 0) < 0) {
                    return true;
                  }
                  final kh = _bb(kn, 'height', horizontal: false);
                  if (kh != null && kh.isPx) {
                    if (kh.px + _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom') > roomH + 0.01) return true;
                    continue;
                  }
                  if (kn.tag == 'svg') {
                    final sh = _svgSize(kn).$2;
                    if (sh > 0 && sh + (_padding(kn) + _border(kn)).v <= roomH + 0.01) continue;
                  }
                  final th = _textHigh(kn);
                  final room = itemRoom(i);
                  final wide = room == null ? null : room - _pxOf(kn, 'margin-left') - _pxOf(kn, 'margin-right');
                  if (th != null &&
                      (_unbreakable(kn) ||
                          _oneLine(
                            kn,
                            Emitter._textOf(kn).trim(),
                            wide: wide == null ? null : wide - (_padding(kn) + _border(kn)).h,
                          )) &&
                      th + _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom') <= roomH + 0.01) {
                    continue;
                  }
                  final estH = wide == null
                      ? _estColumnItemHeight(kn)
                      : _estColumnItemHeight(kn, availW: math.max(_Flow._leastWide, wide));
                  if (estH == null || estH + _pxOf(kn, 'margin-top') + _pxOf(kn, 'margin-bottom') > roomH + 0.01) {
                    return true;
                  }
                }
                return false;
              }
              return tallAtZoom() || _larger(tallAtZoom);
            }());
    if (!options.referenceOnly &&
        !overflowRow &&
        !overflowCross &&
        !rowStretch &&
        knownW &&
        hasOwnSizedH &&
        items.length == 1 &&
        children.length == 1 &&
        kinds[0] != _Along.grows &&
        justify == 'MainAxisAlignment.center' &&
        rowAlign == 'CrossAxisAlignment.center') {
      final k = items.single;
      if (k is Node && k['position'] != 'sticky') {
        final nW = _bb(n, 'width', horizontal: true);
        final roomW = nW != null && nW.isPx ? math.max(0.0, nW.px - (_padding(n) + _border(n)).h) : null;
        final kW = _bb(k, 'width', horizontal: true);
        final itemW = k.tag == 'svg'
            ? _svgSize(k).$1 + (_padding(k) + _border(k)).h + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right')
            : (kW != null && kW.isPx ? kW.px + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right') : 0.0);
        if (roomW != null && itemW > 0 && itemW <= roomW + 0.01) {
          var single = children.single;
          if (single is Call && single.name == 'Flexible' && single.named.keys.every((key) => key == 'child')) {
            single = single.named['child']!;
          }
          return Call('Center', named: {'child': single});
        }
      }
    }
    if (overflowRow || overflowCross) {
      final hAl = overflowRow
          ? switch (justify) {
              'MainAxisAlignment.center' => 'center',
              'MainAxisAlignment.end' => 'right',
              _ => 'left',
            }
          : 'left';
      final vAl = switch (rowAlign) {
        'CrossAxisAlignment.center' => 'center',
        'CrossAxisAlignment.end' => 'bottom',
        _ => 'top',
      };
      final al = vAl == 'center' && hAl == 'center'
          ? 'center'
          : '$vAl${hAl[0].toUpperCase()}${hAl.substring(1)}';
      row = Call(
        'OverflowBox',
        named: {
          'alignment': Lit('Alignment.$al'),
          if (overflowRow && !wideAsOwn) 'minWidth': const Lit('0'),
          if (overflowRow) 'maxWidth': const Lit('double.infinity'),
          if (overflowCross) 'minHeight': nx(crossRoomH),
          if (overflowCross) 'maxHeight': const Lit('double.infinity'),
          'fit': const Lit('.deferToChild'),
          'child': row,
        },
      );
    }
    return row;
  }

  static const _pictureTags = {'img', 'svg', 'video', 'canvas'};
  static const _formTags = {'input', 'select', 'textarea'};
  static const _embedTags = {'iframe', 'object', 'embed', 'picture', ...tagHooks};

  /// Conservative upper bound on the width of a small rigid row (icons,
  /// badges, short labels) so plain mode promotes safe rows without risking
  /// RenderFlex overflow stripes on narrow viewports.
  /// [room], where given, is the width the items have, whatever is round [n].
  bool _estimatedRigidFit(
    Node n,
    List<Kid> items,
    double gap, {
    double? maxLimit,
    bool ahemSafe = true,
    double? room,
  }) {
    final allFixedPx = items.every(
      (k) =>
          k is Node &&
          ((_bb(k, 'width', horizontal: true)?.isPx ?? false) ||
              (k.tag == 'svg' && _svgSize(k).$1 > 0)),
    );
    if (items.length > (allFixedPx ? 12 : 8)) return false;
    final box = _bb(n, 'width', horizontal: true);
    double limit;
    final ancRoom = (room == null && !options.referenceOnly && !(box != null && box.isPx))
        ? _roomForLine(n)
        : null;
    if (room != null) {
      limit = room;
    } else if (box != null && box.isPx) {
      limit = box.px - (_padding(n) + _border(n)).h - (allFixedPx ? 0.5 : 6.0);
      if (maxLimit != null) limit = math.min(limit, maxLimit);
    } else if (ancRoom != null) {
      limit = ancRoom - (_padding(n) + _border(n)).h - (allFixedPx ? 0.5 : 4.0);
      if (maxLimit != null) limit = math.min(limit, maxLimit);
    } else {
      final selfChrome =
          (_padding(n) + _border(n)).h + _pxOf(n, 'margin-left') + _pxOf(n, 'margin-right');
      var avail = 320.0;
      var divisor = 1;
      for (var cur = n, p = n.parent; p != null; cur = p, p = p.parent) {
        if (cur['position'] == 'absolute') {
          final l = parseLen(cur['left']), r = parseLen(cur['right']);
          if (l != null && l.isPx && r != null && r.isPx) avail -= l.px + r.px;
        }
        final pw = identical(p, page.root) ? null : _bb(p, 'width', horizontal: true);
        final pFrame = (_padding(p) + _border(p)).h;
        if (pw != null && pw.isPx) {
          avail = math.min(avail, pw.px - pFrame);
        } else {
          avail -= pFrame;
        }
        final pd = _display(p);
        if (pd == 'table-cell' || pd == 'table' || pd == 'inline-table') {
          // Table column widths may be far narrower than 320px (e.g. `<col>` or
          // auto-table columns), so never assume viewport-floor room unless the
          // cell/table itself states a definite px width.
          if (pw == null || !pw.isPx) return false;
        }
        if (pd == 'grid' || pd == 'inline-grid') {
          final cols = _Grid._plainGridTracks(p['grid-template-columns'])?.length ?? 1;
          if (cols > 1) {
            avail -= _gap(p['column-gap']) * (cols - 1);
            divisor *= cols;
          }
        } else if ((pd == 'flex' || pd == 'inline-flex') &&
            !_columnFlex(p) &&
            (p['flex-wrap'] ?? 'nowrap') == 'nowrap') {
          final sibs = [
            for (final k in _inFlow(p))
              if (k is Node ? !identical(k, cur) : (k as Run).text.trim().isNotEmpty) k,
          ];
          if (sibs.isNotEmpty) {
            final pGap = _gap(p['column-gap']) * sibs.length;
            var fixedSibs = 0.0;
            var allFixedSib = true;
            for (final s in sibs) {
              if (s is! Node) {
                allFixedSib = false;
                break;
              }
              final sw = _bb(s, 'width', horizontal: true);
              final svgW = s.tag == 'svg' && sw == null ? _svgSize(s).$1 : null;
              final spx = sw != null && sw.isPx ? sw.px : svgW;
              if (spx == null) {
                allFixedSib = false;
                break;
              }
              fixedSibs += spx + _pxOf(s, 'margin-left') + _pxOf(s, 'margin-right');
            }
            if (allFixedSib) {
              avail -= fixedSibs + pGap;
            } else {
              // Equal-share growing siblings (e.g. a 5-tab bar of `flex: 1`)
              // divide the row evenly rather than squeezing `cur` to 0px.
              final curGrow = _num(cur['flex-grow']) ?? 0;
              final equalGrow = curGrow > 0 &&
                  _basisZero(cur) &&
                  sibs.every((s) => s is Node && _num(s['flex-grow']) == curGrow && _basisZero(s));
              if (equalGrow) {
                avail -= pGap;
                divisor *= sibs.length + 1;
              } else {
                // If every non-fixed sibling has a finite minimum content width
                // (e.g. a `flex: 1` heading beside a small icon-button group),
                // subtracting the siblings' conservative natural/min footprint
                // bounds the room left for `cur`.
                var sibEst = 0.0;
                var boundedSibs = true;
                for (final s in sibs) {
                  if (s is Run) {
                    final t = p.text ?? _inheritedText(p);
                    final txt = s.text.trim();
                    final fs = (px(t['font-size']) ?? 14) * _zoom;
                    sibEst += txt.length * fs * 0.62;
                  } else {
                    final sn = s as Node;
                    final sw = _bb(sn, 'width', horizontal: true);
                    if (sw != null && sw.isPx) {
                      sibEst += sw.px + _pxOf(sn, 'margin-left') + _pxOf(sn, 'margin-right');
                    } else if ((_num(sn['flex-grow']) ?? 0) > 0 &&
                        _leastZero(sn, row: true) &&
                        (_basisZero(sn) || (_num(cur['flex-shrink']) ?? 1) == 0)) {
                      // CSS Flexbox §4.5 & §9.7: a `min-width: 0` or clipping
                      // growing sibling with zero basis (or beside a rigid
                      // item) has minimum main size 0 and yields to `cur`.
                      sibEst += _pxOf(sn, 'margin-left') + _pxOf(sn, 'margin-right');
                    } else if ((_num(sn['flex-grow']) ?? 0) > 0 && _basisZero(sn)) {
                      final l = _leastWidth(sn);
                      if (l == null) {
                        boundedSibs = false;
                        break;
                      }
                      sibEst += l + _pxOf(sn, 'margin-left') + _pxOf(sn, 'margin-right');
                    } else if (_shortRigid(sn)) {
                      final txt = Emitter._textOf(sn).trim();
                      final fs = (px((sn.text ?? _inheritedText(sn))['font-size']) ?? 14) * _zoom;
                      sibEst += txt.length * fs * 0.62 + (_padding(sn) + _border(sn)).h + _pxOf(sn, 'margin-left') + _pxOf(sn, 'margin-right') + 12;
                    } else if (_estNaturalNodeW(sn, ahemSafe: ahemSafe) case final natW?) {
                      sibEst += natW + _pxOf(sn, 'margin-left') + _pxOf(sn, 'margin-right');
                    } else {
                      boundedSibs = false;
                      break;
                    }
                  }
                }
                if (boundedSibs) {
                  avail -= sibEst + pGap;
                } else {
                  // If `cur` is shrinkable beside a non-fixed-width sibling (e.g. a
                  // long nowrap label), the parent row can squeeze `cur` narrower
                  // than `avail / 2`, causing a rigid inner Row to overflow.
                  if ((_num(cur['flex-shrink']) ?? 1) != 0) return false;
                  divisor *= 2;
                }
              }
            }
          }
        }
        avail -= _pxOf(p, 'margin-left') + _pxOf(p, 'margin-right');
        if (divisor >= 4) break;
      }
      limit = (avail / divisor) - selfChrome - (allFixedPx ? 2.0 : 24.0);
      if (maxLimit != null) limit = math.min(limit, maxLimit);
    }
    if (limit <= 0) return false;
    var used = gap * (items.length - 1);
    for (final k in items) {
      if (k is Run) {
        final txt = k.text.trim();
        if (txt.length > 40) return false;
        final st = n.text ?? _inheritedText(n);
        var best = 0.0;
        for (final seg in txt.split('\n')) {
          final lw = _measureEstTextLine(seg.trim(), st, node: n, ahemSafe: ahemSafe);
          if (lw > best) best = lw;
        }
        used += best;
        if (used > limit) return false;
        continue;
      }
      final kn = k as Node;
      final w = _bb(kn, 'width', horizontal: true);
      final svg = kn.tag == 'svg' && w == null ? _svgSize(kn) : null;
      final padBor = (_padding(kn) + _border(kn)).h;
      final mar = _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right');
      if (w != null && w.isPx) {
        used += w.px + mar;
      } else if (svg != null) {
        used += svg.$1 + padBor + mar;
      } else {
        final est = _estNaturalNodeW(kn, ahemSafe: ahemSafe);
        if (est == null) return false;
        used += est + mar;
      }
      if (used > limit) return false;
    }
    return used <= limit;
  }

  /// Conservative single-line text width estimate honoring `text-transform`,
  /// `letter-spacing`, font glyph advances (with a `1.12x` safety margin for
  /// system fonts and `1.04x` for bundled fonts), and bold variable-font
  /// widening (since `hmtx` holds default-weight metrics). Falls back to
  /// `1.0 * fontSize` when no font file is available or under Ahem test mode so
  /// headless Flutter widget tests never overflow a lowered `Row`. Where text is
  /// reckoned in its own font ([_closeText]), one that is not at hand has the
  /// advances most have ([typicalAdvance]), so that a page is lowered alike
  /// whichever fonts the host has.
  double _measureEstTextLine(String raw, Map<String, String> st, {Node? node, bool ahemSafe = true}) {
    final s = switch (st['text-transform']) {
      'uppercase' => raw.toUpperCase(),
      'lowercase' => raw.toLowerCase(),
      'capitalize' => raw.replaceAllMapped(RegExp(r'\b[a-z]'), (m) => m[0]!.toUpperCase()),
      _ => raw,
    };
    final fs = px(st['font-size']) ?? 14;
    final ls =
        (st['letter-spacing'] == null || st['letter-spacing'] == 'normal' ? 0.0 : (px(st['letter-spacing']) ?? 0.0)) +
        _trak(st, fs, node: node);
    final face = _face(st);
    final isAhem = face?.family.toLowerCase() == 'ahem' ||
        (st['font-family'] ?? '').toLowerCase().contains('ahem');
    final bundled = face != null && !isAhem && !face.file.startsWith(systemFontsDir);
    final useMetrics = face != null && !isAhem && (!ahemSafe || bundled);
    final typical = _closeText && !isAhem && (face == null || fontMetrics(face.file) == null);
    final mono = typical && isMonoFamily(st['font-family'] ?? '');
    final weight = parseFontWeight(st['font-weight'] ?? '400');
    final hasHvar = useMetrics && face.variable && fontSupportsVariationMetrics(face.file);
    final axes = hasHvar ? _variationAxes(face, st, fs) : const <String, double>{};
    if (_exactText && !isAhem) {
      // A system font is another one on another system.
      var known = bundled &&
          !typical &&
          (!face.variable || hasHvar || isMonoFamily(face.family) || (weight - _Text._drawnWeight(face)).abs() < 1);
      if (known) {
        final runes = s.runes.toList();
        for (var i = 0; i < runes.length; i++) {
          final cp = runes[i];
          if (_Text._isZeroWidthFormat(cp)) continue;
          if (_Text._emoji.hasMatch(String.fromCharCode(cp)) || (i + 1 < runes.length && runes[i + 1] == 0xFE0F)) {
            continue;
          }
          if (glyphAdvance(face.file, cp, axes: axes) == null) {
            known = false;
            break;
          }
        }
      }
      if (!known) _roughText = true;
    }
    // `hmtx` has the advances of the file's own weight, 300 in some files.
    // When OpenType `HVAR` evaluates exact axis deltas, no heuristic weight fudge is needed.
    final heavier = useMetrics && face.variable && !hasHvar && !options.referenceOnly
        ? math.max(weight, 400 + weight - _Text._drawnWeight(face))
        : weight;
    final boldScale = _exactText && useMetrics
        ? (hasHvar ? 1.0 : _heavierAdvance(face, weight.toDouble()))
        : typical
        ? (!mono && weight > 450 ? 1.02 + ((weight - 400) / 500.0) * 0.14 : 1.02)
        : !useMetrics
        ? 1.0
        : _closeText
            ? (!hasHvar && face.variable && heavier > 450 ? 1.02 + ((heavier - 400) / 500.0) * 0.14 : 1.02)
        : bundled
            ? (!hasHvar && face.variable && heavier > 450 ? 1.0 + ((heavier - 400) / 500.0) * 0.14 : 1.04)
            : (!hasHvar && face.variable && heavier > 450 ? 1.12 + ((heavier - 400) / 500.0) * 0.14 : 1.12);
    var lineW = 0.0;
    for (final cp in s.runes) {
      if (_Text._isZeroWidthFormat(cp)) continue;
      if (typical) {
        lineW += typicalAdvance(cp, mono: mono) * fs * boldScale * _zoom + ls;
        continue;
      }
      final adv = useMetrics
          ? (hasHvar ? glyphAdvance(face.file, cp, axes: axes) : glyphAdvance(face.file, cp))
          : null;
      lineW += (adv == null ? fs * 1.0 : adv.$1 * fs / adv.$2 * boldScale) * _zoom + ls;
    }
    if (_exactText) return lineW;
    return lineW + (_closeText && (useMetrics || typical) ? 1.0 : 4.0);
  }

  /// Whether text is measured as it is drawn, with no margin for what is not
  /// known of its font, and whether any so measured was not known in full.
  static bool _exactText = false, _roughText = false;

  /// Conservative natural border-box width of [kn] for horizontal flex-fit
  /// estimation: measures each text run at its own font/size (summing exact
  /// glyph advances when the face is known), sums horizontal rows/inline runs,
  /// and takes the max across vertically stacked column/block children.
  ///
  /// [cell]: [kn] is a table's cell, measured for the column it is in.
  double? _estNaturalNodeW(Node kn, {int depth = 0, bool ahemSafe = true, bool cell = false}) {
    if (depth > 4) return null;
    final w = _bb(kn, 'width', horizontal: true);
    final padBor = (_padding(kn) + _border(kn)).h;
    if (!(cell && depth == 0)) {
      if (w != null && w.isPx) return w.px;
      if (w != null && !w.isAuto) return null;
    }
    if (kn.tag == 'svg') {
      final sw = _svgSize(kn).$1;
      return sw > 0 ? sw + padBor : null;
    }
    if (kn.tag == 'img' || kn.tag == 'icon') {
      final nw = kn.tag == 'img' ? _natural[kn]?.$1 : (px(kn.attrs['size']) ?? 24.0);
      return nw != null && nw <= 160 ? nw + padBor : null;
    }
    if (_verticalLineWidth(kn) case final line?) return line;
    final kd = _display(kn);
    if (_formTags.contains(kn.tag) ||
        _embedTags.contains(kn.tag) ||
        (kd.startsWith('table') && !(cell && kd == 'table-cell')) ||
        kd == 'grid' ||
        kd == 'inline-grid') {
      return null;
    }
    final inFlowKids = [
      for (final c in _inFlow(kn))
        if (c is Node || (c as Run).text.trim().isNotEmpty) c,
    ];
    if (inFlowKids.length > 6) return null;
    final t = kn.text ?? _inheritedText(kn);
    final isHorizFlex = (kd == 'flex' || kd == 'inline-flex') && !_columnFlex(kn);
    final allInline = !isHorizFlex && !_columnFlex(kn) && inFlowKids.every(_inlineLike);

    double measureTextLine(String s, Map<String, String> st) =>
        _measureEstTextLine(s, st, node: kn, ahemSafe: ahemSafe);

    var contentW = 0.0;
    if (isHorizFlex) {
      for (final c in inFlowKids) {
        if (c is Run) {
          final txt = c.text.trim();
          if (txt.length > 48) return null;
          var best = 0.0;
          for (final seg in txt.split('\n')) {
            final lw = measureTextLine(seg.trim(), t);
            if (lw > best) best = lw;
          }
          contentW += best;
        } else {
          final cn = c as Node;
          final cw = _estNaturalNodeW(cn, depth: depth + 1, ahemSafe: ahemSafe);
          if (cw == null) return null;
          contentW += cw + _pxOf(cn, 'margin-left') + _pxOf(cn, 'margin-right');
        }
      }
      if (inFlowKids.length > 1) contentW += _gap(kn['column-gap']) * (inFlowKids.length - 1);
    } else if (allInline) {
      var curLine = 0.0;
      for (final c in inFlowKids) {
        if (c is Node && c.tag == 'br') {
          if (curLine > contentW) contentW = curLine;
          curLine = 0;
          continue;
        }
        if (c is Run) {
          final raw = c.text;
          if (raw.length > 56) return null;
          final lines = raw.split('\n');
          for (var li = 0; li < lines.length; li++) {
            final seg = lines[li].replaceAll(RegExp(r'\s+'), ' ').trim();
            if (seg.isNotEmpty) curLine += measureTextLine(seg, t);
            if (li + 1 < lines.length) {
              if (curLine > contentW) contentW = curLine;
              curLine = 0;
            }
          }
        } else {
          final cn = c as Node;
          final cw = _estNaturalNodeW(cn, depth: depth + 1, ahemSafe: ahemSafe);
          if (cw == null) return null;
          curLine += cw + _pxOf(cn, 'margin-left') + _pxOf(cn, 'margin-right');
        }
      }
      if (curLine > contentW) contentW = curLine;
    } else {
      for (final c in inFlowKids) {
        if (c is Run) {
          final txt = c.text.trim();
          if (txt.length > 48) return null;
          for (final seg in txt.split('\n')) {
            final lw = measureTextLine(seg.trim(), t);
            if (lw > contentW) contentW = lw;
          }
        } else {
          final cn = c as Node;
          final cw = _estNaturalNodeW(cn, depth: depth + 1, ahemSafe: ahemSafe);
          if (cw == null) return null;
          final total = cw + _pxOf(cn, 'margin-left') + _pxOf(cn, 'margin-right');
          if (total > contentW) contentW = total;
        }
      }
    }
    final descW = _minDescendantFixedW(kn);
    return math.max(contentW + padBor, descW);
  }

  /// Lower bound on [k]'s minimum horizontal border-box width from explicit
  /// pixel-width descendants (e.g. a 358px scrubber bar inside an auto-width
  /// Column).
  double _minDescendantFixedW(Node k, {int depth = 0}) {
    if (depth > 6) return 0;
    var ownW = 0.0;
    final kw = _bb(k, 'width', horizontal: true);
    if (kw != null && kw.isPx) ownW = math.max(ownW, kw.px);
    final kMinW = _bb(k, 'min-width', horizontal: true);
    if (kMinW != null && kMinW.isPx) ownW = math.max(ownW, kMinW.px);
    if (_clips(k) && ownW > 0) return ownW;
    final isHorizFlex = _isFlexBox(k) && !_columnFlex(k) && (k['flex-wrap'] ?? 'nowrap') == 'nowrap';
    var childBest = 0.0;
    var rowSum = 0.0;
    var rowCount = 0;
    for (final c in k.elementKids) {
      if (_display(c) == 'none' || _isAbs(c)) continue;
      final cw = _minDescendantFixedW(c, depth: depth + 1) + _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
      if (isHorizFlex) {
        rowSum += cw;
        rowCount++;
      } else {
        childBest = math.max(childBest, cw);
      }
    }
    if (isHorizFlex && rowCount > 0) {
      rowSum += _gap(k['column-gap']) * (rowCount - 1);
      childBest = math.max(childBest, rowSum);
    }
    return math.max(ownW, childBest > 0 ? childBest + (_padding(k) + _border(k)).h : 0.0);
  }

  /// Text with no soft wrap opportunity in it (UAX #14): letters, digits and
  /// the marks no line breaks beside, a comma inside a number.
  static final _unbreakableToken = RegExp(r'^(?:[A-Za-z0-9À-ɏ._$%+&@#:]|,(?=\d)|/(?=[A-Za-z]))+$');

  /// As [_unbreakableToken], with the signs of prices, changes and counts:
  /// `(12)`, `−2.4%`, `€1,420`, `72°`. A line may break past an en dash and on
  /// either side of an em dash (UAX 14 BA, B2), and between two signs that stand
  /// before a number, so these are one word only where none of that is in it.
  static final _wordToken = RegExp(
    r'^(?:[A-Za-z0-9À-ɏ._$%+&@#:(·•→↑↓]|\)(?!\()|[−€£¥](?![−+$€£¥])|°(?![°%$€£¥])|,(?=\d)|/(?=[A-Za-z])|–$)+$',
  );

  /// Whether [k]'s min-content width is its max-content width, whatever font
  /// it is drawn in: one word, a picture of a stated size, or a box round
  /// nothing else. A flex line gives such an item its width and takes none of
  /// it back (css-flexbox-1 4.5), as a `Row` does a child that is not
  /// `Flexible`. [asItem]: whether [k] stands on the line itself, where a
  /// stated width gives way down to its content's; inside such an item it is
  /// the width the content asks for.
  bool _contentRigid(Kid k, Node line, {bool asItem = false, int depth = 0}) {
    bool oneWord(Run r, Node host) {
      final t = host.text ?? _inheritedText(host);
      final ws = t['white-space'] ?? 'normal';
      if (ws == 'nowrap' || ws == 'pre' || t['text-wrap-mode'] == 'nowrap') return true;
      if (const {'break-word', 'anywhere'}.contains(host['overflow-wrap'] ?? t['overflow-wrap']) ||
          (host['word-break'] ?? t['word-break']) == 'break-all' ||
          (host['hyphens'] ?? t['hyphens']) == 'auto') {
        return false;
      }
      final s = r.text.trim();
      return s.runes.length <= 1 || (options.referenceOnly ? _unbreakableToken : _wordToken).hasMatch(s);
    }

    if (k is Run) return oneWord(k, line);
    final kn = k as Node;
    if (depth > 5 || kn.hasRepeat || kn.hasSlot || _compressible(kn)) return false;
    for (final s in const ['margin-left', 'margin-right']) {
      final m = parseLen(kn[s]);
      if (m != null && !(asItem && m.isAuto) && (!m.isPx || (m.px < 0 && !asItem))) return false;
    }
    final w = _bb(kn, 'width', horizontal: true);
    if (w != null && w.isPx) return !asItem || _pictureTags.contains(kn.tag);
    if (w != null && !w.isAuto) return false;
    if (kn.tag == 'svg') return _svgAttrSize(kn, attrsOnly: true).$1 != null;
    if (_statedRatio(kn) != null) return false;
    if (_pictureTags.contains(kn.tag) || _formTags.contains(kn.tag) || _embedTags.contains(kn.tag)) return false;
    final least = parseLen(kn['min-width']), most = parseLen(kn['max-width']);
    if ((least != null && !least.isAuto) || (most != null && most.keyword != 'none') || _isScrollContainer(kn)) {
      return false;
    }
    final kids = [
      for (final c in _inFlow(kn))
        if (c is Node || (c as Run).text.trim().isNotEmpty) c,
    ];
    if (kids.isEmpty || _verticalLineWidth(kn) != null) return true;
    bool inside(Kid c) => _contentRigid(c, kn, depth: depth + 1);
    final d = _display(kn);
    if (_isFlexBox(kn)) {
      if ((kn['flex-wrap'] ?? 'nowrap') != 'nowrap') return false;
      final g = parseLen(kn['column-gap']);
      if (!_columnFlex(kn) && kids.length > 1 && g != null && g.keyword == null && !g.isPx) return false;
      return kids.every(
        (c) =>
            inside(c) &&
            (c is! Node || ((_num(c['flex-grow']) ?? 0) == 0 && (parseLen(c['flex-basis'])?.isAuto ?? true))),
      );
    }
    if (d == 'grid' || d == 'inline-grid') {
      return kids.length == 1 && (kn['grid-template-columns'] ?? 'none') == 'none' && inside(kids.single);
    }
    if (!const {'block', 'inline', 'inline-block', 'flow-root'}.contains(d)) return false;
    if (kids.length == 1) return inside(kids.single);
    return _unbreakable(kn) || kids.every((c) => !_inlineLike(c) && inside(c));
  }

  /// Whether text of several words that does not wrap stands beside something
  /// else on a line in [n].
  bool _holdsPhrase(Node n) {
    final row = _isFlexBox(n) && !_columnFlex(n);
    return _inFlow(n).any((k) {
      if (k is Node && _holdsPhrase(k)) return true;
      if (!row) return false;
      final t = k is Node ? k.text ?? _inheritedText(k) : n.text ?? _inheritedText(n);
      final s = k is Run ? k.text : Emitter._textOf(k as Node);
      return const {'nowrap', 'pre'}.contains(t['white-space']) && s.trim().contains(RegExp(r'\s'));
    });
  }

  /// Whether the slot [n] is in, a cell of a flex line or of a grid's content
  /// sized column, is never narrower than [n]'s min-content width: the
  /// automatic minimum size of a flex item (css-flexbox-1 4.5) and of a grid
  /// item in such a column (css-grid-1 6.6).
  bool _heldToMinContent(Node n) {
    final p = n.parent;
    if (p == null || _isAbs(n) || _isScrollContainer(n)) return false;
    bool unset(String prop, String none) => (n[prop] ?? none) == none;
    if (!unset('width', 'auto') || !unset('min-width', 'auto') || !unset('max-width', 'none')) return false;
    final d = _display(p);
    if (d == 'flex' || d == 'inline-flex') return !_columnFlex(p) && unset('flex-basis', 'auto');
    if (d != 'grid' && d != 'inline-grid') return false;
    final items = _inFlow(p).whereType<Node>().toList();
    final tracks = _Grid._plainGridTracks(p['grid-template-columns']);
    bool holds(({String kind, double val, bool minZero}) t) => t.kind == 'auto' || (t.kind == 'fr' && !t.minZero);
    if (tracks == null || !unset('grid-column-start', 'auto') || !unset('grid-column-end', 'auto')) return false;
    if (tracks.every(holds)) return true;
    // Where every item takes the next cell, [n]'s column is its turn's.
    final inTurn = (p['grid-auto-flow'] ?? 'row') == 'row' &&
        items.every(
          (k) => const ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end', 'order'].every(
            (at) => const {null, 'auto', '0'}.contains(k[at]),
          ),
        );
    return inTurn && items.contains(n) && holds(tracks[items.indexOf(n) % tracks.length]);
  }

  /// The least room inside [n], from the narrowest viewport of the band up,
  /// where every line round it holds its items at their natural widths; null
  /// where that is not known.
  double? _naturalRoom(Node n, {int depth = 0}) {
    final frame = (_padding(n) + _border(n)).h;
    final w = _bb(n, 'width', horizontal: true);
    if (w != null && w.isPx) return w.px - frame;
    double? room;
    if (w == null || w.isAuto || _fillsWidth(n)) {
      room = _ancestorRoomW(n, allowRootFloor: true, bandFloor: true);
      if (room == null) {
        room = _naturalRoomBeside(n, depth) ??
            (options.referenceOnly ? null : _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true));
      } else if (page.bands.length <= 1 || page.bands.lastIndexWhere((b) => b <= page.width) <= 0) {
        // The lowest band is reckoned at 375px, and a phone may be 320 wide.
        room -= 55;
        if (!options.referenceOnly) room -= _windowShares(n);
      } else if (!options.referenceOnly) {
        // A higher band is reckoned at the very width it starts at, where its
        // columns are at their narrowest: a fiftieth to spare, and more where
        // a length round the line follows the window.
        room -= _windowShares(n) + (_fluidRound(n) ? math.max(12.0, room * 0.08) : math.min(12.0, room * 0.02));
      }
    }
    final most = _bb(n, 'max-width', horizontal: true), least = _bb(n, 'min-width', horizontal: true);
    if (room != null && most != null && !most.isAuto && most.keyword != 'none') {
      room = most.isPx ? math.min(room, most.px) : null;
    }
    if (least != null && least.isPx && least.px > (room ?? 0)) room = least.px;
    return room == null ? null : room - frame;
  }

  /// What the paddings and margins round [n] stated in `vw` take at the
  /// narrowest window of the band: [_ancestorRoomW] counts only their px.
  double _windowShares(Node n) {
    const across = ['padding-left', 'padding-right', 'margin-left', 'margin-right'];
    var taken = 0.0;
    for (Node? c = n; c != null; c = c.parent) {
      for (final prop in across) {
        taken += math.max(0, parseLen(c[prop])?.vw ?? 0) * _narrowestWindow;
      }
      if (_isAbs(c) || (_bb(c, 'width', horizontal: true)?.isPx ?? false)) break;
    }
    return taken;
  }

  /// Whether a length [n]'s room or its text is reckoned by reads the window
  /// (`vw`, `clamp()`), and so is another at the other widths of the band.
  bool _fluidRound(Node n) {
    bool reads(Node c, String prop) => parseLen(c[prop])?.viewport ?? false;
    const across = ['width', 'max-width', 'padding-left', 'padding-right', 'margin-left', 'margin-right', 'column-gap'];
    bool text(Node c, int depth) =>
        (c.text != null && _fluidFontSize(c, c.text!) != null) ||
        (depth < 3 && c.elementKids.any((k) => text(k, depth + 1)));
    if (text(n, 0)) return true;
    for (Node? c = n; c != null && !_isAbs(c); c = c.parent) {
      if (across.any((p) => reads(c!, p))) return true;
    }
    return false;
  }

  /// How many of its grid's [columns] [n] takes; null where its lines do not
  /// say.
  static int? _columnSpan(Node n, int columns) {
    final from = n['grid-column-start'] ?? 'auto', to = n['grid-column-end'] ?? 'auto';
    if (from == '1' && to == '-1') return columns;
    final spans = RegExp(r'^span (\d+)$');
    final span = switch (spans.firstMatch(from) ?? spans.firstMatch(to)) {
      final m? => int.parse(m[1]!),
      _ when to == 'auto' => 1,
      _ => (int.tryParse(to) ?? 0) - (int.tryParse(from) ?? columns),
    };
    return span >= 1 && span <= columns ? span : null;
  }

  /// The least width [n]'s parent leaves its border box ([_naturalRoom]).
  double? _naturalRoomBeside(Node n, int depth) {
    final p = n.parent;
    if (p == null || depth > 8 || _isAbs(n)) return null;
    final around = _naturalRoom(p, depth: depth + 1);
    if (around == null) return null;
    var room = around - _pxOf(n, 'margin-left') - _pxOf(n, 'margin-right');
    final d = _display(p);
    if (d == 'grid' || d == 'inline-grid') {
      if ((p['grid-template-columns'] ?? 'none') == 'none') return room;
      final tracks = _Grid._plainGridTracks(p['grid-template-columns'], allowSingle: true);
      if (tracks == null || tracks.isEmpty || tracks.any((t) => t.kind == 'auto')) return null;
      var free = around - _gap(p['column-gap']) * (tracks.length - 1), shares = 0.0;
      for (final t in tracks) {
        t.kind == 'px' ? free -= t.val : shares += t.val;
      }
      final span = _columnSpan(n, tracks.length);
      if (span == null || free <= 0) return null;
      final widths = [for (final t in tracks) t.kind == 'px' ? t.val : free * t.val / shares];
      var narrowest = double.infinity;
      for (var i = 0; i + span <= widths.length; i++) {
        narrowest = math.min(narrowest, widths.skip(i).take(span).fold(0.0, (a, w) => a + w));
      }
      return narrowest + _gap(p['column-gap']) * (span - 1) - (around - room);
    }
    if (!_isFlexBox(p)) return const {'block', 'flow-root', 'list-item', 'inline-block'}.contains(d) ? room : null;
    if (_columnFlex(p)) return room;
    if ((p['flex-wrap'] ?? 'nowrap') != 'nowrap') {
      // One of several to a line, it may be no wider than it starts out.
      final basis = _bb(n, 'flex-basis', horizontal: true);
      if (options.referenceOnly || basis == null || basis.isAuto) return room;
      return basis.isPx && basis.px > 0 ? math.min(room, basis.px) : null;
    }
    for (final k in _inFlow(p)) {
      if (identical(k, n) || (k is Run && k.text.trim().isEmpty)) continue;
      if (k is Node && (_num(k['flex-grow']) ?? 0) > 0 && (_num(n['flex-grow']) ?? 0) > 0) return null;
      final natural = k is Run
          ? _measureEstTextLine(k.text.trim(), p.text ?? _inheritedText(p), node: p, ahemSafe: false)
          : _naturalItemW(k as Node);
      if (natural == null) return null;
      room -= natural + _gap(p['column-gap']);
      if (k is Node) room -= _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
    }
    return room;
  }

  /// Whether an item of [n] as wide as its content holds a ratio box of no
  /// stated size, which asks for no width (css-sizing-4 5.2.1): Flutter's
  /// `AspectRatio` asks for its height's worth, and an `IntrinsicWidth` gives
  /// it that.
  bool _ratioAtContent(Node n, List<Kid> kids, {required bool row, required bool stretch}) {
    bool contentSized(Node k) {
      if (!(_bb(k, 'width', horizontal: true)?.isAuto ?? true)) return false;
      if (row) return (_num(k['flex-grow']) ?? 0) == 0;
      final self = _Flex._bare(k['align-self']);
      return const {null, 'auto'}.contains(self) ? !stretch : !const {'stretch', 'normal'}.contains(self);
    }

    return kids.whereType<Node>().any((k) => contentSized(k) && _holdsRatio(k));
  }

  /// Whether [k] is or has a ratio box of no stated size.
  bool _holdsRatio(Node k, [int depth = 0]) {
    bool stated(String prop) => _bb(k, prop, horizontal: prop == 'width')?.isPx ?? false;
    if (depth > 8 || stated('width')) return false;
    if (_statedRatio(k) != null) return !stated('height');
    return _inFlow(k).whereType<Node>().any((c) => _holdsRatio(c, depth + 1));
  }

  /// Whether [x] draws a box of a ratio as wide as [x] lets it be, and so as
  /// tall as that width makes it: not one under a stated width or height, nor
  /// one placed over the rest.
  bool _ratioByWidth(X x) {
    var found = false;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (found || !seen.add(x)) return;
      if (x is Ref) return walk(x.body);
      if (x is Call) {
        if (x.name == 'AspectRatio' || x.name == 'RatioBox') {
          found = true;
          return;
        }
        if (x.name.startsWith('Positioned') || x.named['width'] != null || x.named['height'] != null) return;
      }
      x.visitChildren(walk);
    }

    walk(x);
    return found;
  }

  /// Whether a flex line in [n] has such an item ([_ratioAtContent]).
  bool _ratioLineIn(Node n, [int depth = 0]) {
    final kids = _inFlow(n);
    if (depth > 8 || kids.isEmpty) return false;
    return (_isFlexBox(n) && !_columnFlex(n) && kids.whereType<Node>().any(_holdsRatio)) ||
        kids.whereType<Node>().any((k) => _ratioLineIn(k, depth + 1));
  }

  /// The width of [k]'s border box on a flex line with room for it
  /// (css-flexbox-1 9.2): its content's, or its basis, and no less than its
  /// least; null where that is not known.
  double? _naturalItemW(Node k) {
    var w = _estNaturalNodeW(k, ahemSafe: false);
    if (_statedRatio(k) case final ratio? when !(_bb(k, 'width', horizontal: true)?.isPx ?? false)) {
      final high = _bb(k, 'height', horizontal: false);
      w = high != null && high.isPx ? high.px * ratio : null;
    }
    for (final p in const ['flex-basis', 'min-width']) {
      final l = _bb(k, p, horizontal: true);
      if (w == null || l == null || l.isAuto) continue;
      w = l.isPx ? math.max(w, l.px) : (l.isZero ? w : null);
    }
    return w;
  }

  /// Whether [items] take no more than their natural widths leave in [n]
  /// ([_naturalRoom]), reckoned from the font's own advances with a margin.
  bool _naturalFit(Node n, List<Kid> items, double gap, {double spare = 4, double scale = 1}) {
    var room = _naturalRoom(n);
    for (final k in items.whereType<Node>()) {
      final own = _estNaturalNodeW(k, ahemSafe: false), held = _naturalItemW(k);
      if (room == null || own == null || held == null) return false;
      room -= held - own;
    }
    return room != null && _estimatedRigidFit(n, items, gap, room: room / scale - spare, ahemSafe: false);
  }

  /// Text set at half as large again still leaves a line's one `Flexible` its
  /// longest word beside items that keep their width.
  static const _textScale = 1.5;

  /// How much larger than stated text is reckoned ([_larger]).
  static double _zoom = 1;

  /// What [measure] comes to with text set at [_textScale], in its own font, as
  /// a reader may have it: what is stated in px stays as it is.
  static T _larger<T>(T Function() measure, {double scale = _textScale}) {
    final was = _zoom;
    // A twentieth to spare: a font not at hand is reckoned as most are.
    _zoom = scale * 1.05;
    try {
      return measure();
    } finally {
      _zoom = was;
    }
  }

  /// Whether an item is reckoned as wide as itself, and not as the widest in
  /// its place in the list it is in ([_linesLike]).
  static bool _alone = false;

  static T _byItself<T>(T Function() measure) {
    final was = _alone;
    _alone = true;
    try {
      return measure();
    } finally {
      _alone = was;
    }
  }

  /// The narrowest window text is reckoned larger in.
  static const _largerWindow = 320.0;

  /// The narrowest window rooms are reckoned in.
  static double _window = 320;

  /// What [measure] comes to in a window as wide as the page was read in.
  static T _asRead<T>(T Function() measure) {
    final was = _window;
    _window = double.infinity;
    try {
      return measure();
    } finally {
      _window = was;
    }
  }

  /// Whether [n] is a label cut short beside rigid siblings whose widths take
  /// more than the line has once text is set at [_textScale], the label cut to
  /// nothing and the words that wrap then ([_slack]) as narrow as they go: a
  /// `Row` reports that as an overflow, where a `FlexLine` lets it stand out of
  /// the line as CSS does. [wholeInOwn] is as in [_slack].
  bool _rigidOutgrows(Node n, List<Kid> items, List<_Along> kinds, double gap, {bool wholeInOwn = true}) {
    for (final (i, k) in items.indexed) {
      if (kinds[i] == _Along.shrinks && (k is! Node || !_leastZero(k, row: true))) return false;
    }
    final natRoom = _naturalRoom(n);
    final lineRoom = _lineRoom(n, own: true, clampZero: true);
    final room = natRoom != null && lineRoom != null && !lineRoom.isInfinite
        ? math.min(natRoom, lineRoom)
        : (natRoom ?? (lineRoom != null && !lineRoom.isInfinite ? lineRoom : null));
    if (room == null) return false;
    final gives = _slack(n, items, kinds, gap, wholeInOwn: wholeInOwn) ?? const <int, int>{};
    var used = gap * (items.length - 1);
    for (final (i, k) in items.indexed) {
      if (kinds[i] == _Along.shrinks) {
        final kn = k as Node;
        used += (_padding(kn) + _border(kn)).h + _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right');
        continue;
      }
      if (kinds[i] != _Along.rigid) continue;
      if (gives.containsKey(i)) {
        used += _leastItem(k, n);
        continue;
      }
      if (k is Node && k.elementKids.isEmpty && !_pictureTags.contains(k.tag)) {
        final wide = _naturalItemW(k);
        if (wide != null) {
          final sized = _bb(k, 'width', horizontal: true)?.isPx ?? false;
          final frame = (_padding(k) + _border(k)).h;
          used += (sized ? wide : frame + (wide - frame) * _textScale) + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
          continue;
        }
      }
      final wide = _larger(() => _widestItem(k, n, own: true));
      if (wide == null) return false;
      used += wide;
    }
    return used > room;
  }

  /// Settles which of the [items] marked `shrinks` in [kinds] give up width:
  /// none whose content has no narrower width to go to ([_contentRigid]), and,
  /// where the line holds them all at their natural widths, only the one with
  /// the most text, which wraps should the text be set larger.
  void _settleShrinking(
    Node n,
    List<Kid> items,
    List<_Along> kinds,
    double gap, {
    required bool demoteAll,
    required bool demoteOne,
    required bool inTableCell,
  }) {
    List<int> shrinks() => [
      for (var i = 0; i < kinds.length; i++)
        if (kinds[i] == _Along.shrinks) i,
    ];
    final declared = shrinks();
    if (declared.isEmpty) return;
    final fits = !inTableCell && _naturalFit(n, items, gap, spare: 8);
    if (declared.length == 1 && !demoteAll && !(demoteOne && fits)) return;
    for (final i in declared) {
      if (_contentRigid(items[i], n, asItem: true)) kinds[i] = _Along.rigid;
    }
    final left = shrinks();
    // With little to spare, a face a hair wider than reckoned would set a line
    // of rigid items past its end.
    final roomy = fits && (options.referenceOnly || _naturalFit(n, items, gap, spare: 8, scale: 1.05));
    if (left.isEmpty && !demoteAll && !roomy) {
      // The line may be shorter than its items, and a Row draws that apart.
      for (final i in declared) {
        kinds[i] = _Along.shrinks;
      }
    }
    if (left.length < 2 || !fits) return;
    if (_allWrapShort(n, items, left, gap)) return;
    for (final keep in _wrapsMost(n, items, left)) {
      final kept = items[keep];
      final least = kept is Run
          ? _longestWord(kept.text, n.text ?? _inheritedText(n), node: n)
          : _leastWidth(kept as Node)! + _pxOf(kept, 'margin-left') + _pxOf(kept, 'margin-right');
      final others = [
        for (final (i, k) in items.indexed)
          if (i != keep) k,
      ];
      if (!_naturalFit(n, others, gap, spare: least + gap, scale: _textScale)) continue;
      for (final i in left) {
        if (i != keep) kinds[i] = _Along.rigid;
      }
      return;
    }
  }

  /// The label among the [items] of the line [n] that gives up all the width
  /// the line is short of, where all that stands beside it keeps its own: text
  /// that has no narrower width to go to, marks no wider than 24px, and at most
  /// one short label (a badge, a count, a time), which stays on its one line.
  /// The label is left room for its longest word in the narrowest window, and
  /// some with the text set larger, so that the `Row` never overflows. Null
  /// where no one item serves. [declared] is how each takes the room by its
  /// own declarations.
  int? _labelBesideShort(Node n, List<Kid> items, List<_Along> declared, double gap) {
    bool hasDynamic(Node nd) =>
        nd.hasRepeat || nd.hasSlot || nd.slotExpr != null || nd.elementKids.any(hasDynamic);
    if (items.length < 2 || items.any((k) => k is Node && hasDynamic(k))) return null;
    String text(int i) => switch (items[i]) {
      Run(:final text) => text,
      final k => Emitter._textOf(k as Node),
    }.trim();
    bool mark(Kid k) {
      if (k is! Node || _givesUpWidth(k)) return false;
      final w = _bb(k, 'width', horizontal: true)?.px ?? (k.tag == 'svg' ? _svgAttrSize(k, attrsOnly: true).$1 : null);
      return w != null && w > 0 && w <= 24;
    }

    final able = [
      for (var i = 0; i < items.length; i++)
        if (declared[i] == _Along.shrinks && !mark(items[i]) && !_contentRigid(items[i], n, asItem: true)) i,
    ];
    if (able.isEmpty || able.length > 3) return null;
    // A value keeps its line beside the words that name it.
    bool value(int i) => text(i).contains(RegExp(r'\d'));
    var keep = able.first;
    for (final i in able.skip(1)) {
      final longer = text(i).length - text(keep).length;
      if (longer > 6 || (value(i) == value(keep) ? longer > 0 : value(keep) && longer >= -6)) keep = i;
    }
    for (final i in able) {
      if (i == keep) continue;
      final s = text(i);
      if (s.isEmpty || s.length > 40 || s.contains('\n') || !_oneShortLine(items[i])) return null;
    }
    final kept = items[keep];
    if (!_wrapsToFit(kept, n) && !_cutsToFit(kept)) return null;
    // CSS takes its part off a short label too, which then wraps, and off a
    // mark: only where most windows hold the line whole does each keep its own.
    if (items.indexed.any((e) => e.$1 != keep && !_keepsWidth(e.$2, n)) && !_fitsMostWindows(n, items, gap)) {
      return null;
    }
    return _leavesLabel(n, items, keep, gap) && _fitsAnyFont(n, items, keep, gap) ? keep : null;
  }

  /// Whether [items] fit side by side on the line [n], each in its own font, in
  /// a window as wide as most phones are, or most tablets or laptops.
  bool _fitsMostWindows(Node n, List<Kid> items, double gap) {
    _window = 375;
    try {
      final room = _lineRoom(n, own: true) ?? _shrunkRoom(n);
      final own = [for (final k in items) _widestItem(k, n, own: true)];
      return room != null &&
          !own.contains(null) &&
          own.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w) <= room;
    } finally {
      _window = 320;
    }
  }

  /// Whether the [items] of the line [n] leave the one at [keep], which alone
  /// gives way, its longest word in the narrowest window, and some room with
  /// the text set larger: a `Row` of them never overflows.
  bool _leavesLabel(Node n, List<Kid> items, int keep, double gap) {
    final room = _lineRoom(n, own: true, clampZero: true) ?? _shrunkRoom(n);
    final largeRoom = _larger(() => _lineRoom(n, own: true, clampZero: true) ?? _shrunkRoom(n));
    if (room == null || largeRoom == null) return false;
    final keepFrame = items[keep] is Node
        ? (_padding(items[keep] as Node) + _border(items[keep] as Node)).h +
            _pxOf(items[keep] as Node, 'margin-left') +
            _pxOf(items[keep] as Node, 'margin-right')
        : 0.0;
    double? beside() {
      var used = gap * (items.length - 1);
      for (final (i, k) in items.indexed) {
        if (i == keep) continue;
        final w = _widestItem(k, n, own: true);
        if (w == null) return null;
        used += w;
      }
      return used;
    }

    final own = beside(), large = _larger(beside);
    final word = _leastLabel(items[keep], n);
    return own != null && large != null && word != null && own + word + 2 <= room && large + keepFrame + 24 <= largeRoom;
  }

  /// Whether what stands beside the one of [items] at [keep] on the line [n]
  /// fits there in any font, where the page brings none of its own: it is then
  /// drawn in whatever the system has, and measured alike on every host.
  bool _fitsAnyFont(Node n, List<Kid> items, int keep, double gap) {
    final keepFrame = items[keep] is Node
        ? (_padding(items[keep] as Node) + _border(items[keep] as Node)).h +
            _pxOf(items[keep] as Node, 'margin-left') +
            _pxOf(items[keep] as Node, 'margin-right')
        : 0.0;
    final room = _lineRoom(n, clampZero: true) ?? _shrunkRoom(n);
    if (room == null) return false;
    var used = gap * (items.length - 1) + keepFrame;
    for (final (i, k) in items.indexed) {
      if (i == keep) continue;
      final w = _widestItem(k, n);
      if (w == null) return false;
      used += w;
    }
    return used <= room;
  }

  /// The least width in which [k], an item of the line [n], keeps its words
  /// whole, or a little of a text cut at its edge.
  double? _leastLabel(Kid k, Node n) {
    if (k is Run) return _longestWord(k.text, n.text ?? _inheritedText(n), node: n);
    final kn = k as Node;
    final sides = _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right');
    if (_leastZero(kn, row: true)) return (_padding(kn) + _border(kn)).h + sides + 24;
    final least = _contentLeastWidth(kn) ?? _leastWidth(kn, measured: true);
    return least == null ? null : least + sides;
  }

  /// The room inside [n], an item of a line whose own room is known, once the
  /// items of that line have shrunk to it (css-flexbox-1 9.7), each in its own
  /// font; null where it is not known.
  double? _shrunkRoom(Node n, {bool shrunk = false}) {
    final p = n.parent;
    if (p == null || _isAbs(n) || !_isFlexBox(p) || _columnFlex(p) || (p['flex-wrap'] ?? 'nowrap') != 'nowrap') {
      return null;
    }
    // The width [k] starts from where that is a share of the line.
    double? shareOf(Node k, double around) {
      final w = _bb(k, 'width', horizontal: true), share = w?.share;
      if (share == null || w!.viewport || !(parseLen(k['flex-basis'])?.isAuto ?? true)) return null;
      return share * around + w.px + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
    }

    final fromNone = shrunk && (_num(n['flex-grow']) ?? 0) > 0 && _basisZero(n);
    final stated = _bb(n, 'width', horizontal: true);
    if (!((stated?.isAuto ?? true) || (shrunk && (fromNone || stated!.share != null))) ||
        !(fromNone || (parseLen(n['flex-basis'])?.isAuto ?? true))) {
      return null;
    }
    final around = _lineRoom(p, own: true, shrunk: shrunk);
    if (around == null || around.isInfinite) return null;
    final items = _lineItems(p);
    var room = around - _gap(p['column-gap']) * (items.length - 1);
    final wide = <double>[], least = <double>[], factor = <double>[];
    var open = false;
    for (final k in items) {
      if (k is Node && (k.hasRepeat || k.hasSlot)) return null;
      // One that starts from nothing takes only what is over.
      final none = k is Node && (_num(k['flex-grow']) ?? 0) > 0 && _basisZero(k);
      var w = !shrunk
          ? _widestItem(k, p, own: true)
          : (k is Node && !none ? shareOf(k, around) : null) ?? _asksFor(k, p);
      if (shrunk && w == null) {
        // Where its content is not known, one that starts from nothing is no
        // narrower than its frame, and [n] itself has what the others leave it.
        if (identical(k, n) || (none && _leastZero(k, row: true))) w = _sidesOf(k as Node);
        if (identical(k, n) && !none) open = true;
      }
      if (w == null) return null;
      final shrink = k is Node ? _num(k['flex-shrink']) ?? 1 : 1.0;
      final double stands;
      if (k is Node && _leastZero(k, row: true)) {
        stands = _sidesOf(k);
      } else if (open && identical(k, n)) {
        stands = w;
      } else if (shrunk) {
        // No more than [n] is sure to keep, and all that another may.
        final (low, high) = _leastBetween(k, p, asItem: true);
        stands = identical(k, n) ? low : high ?? w;
      } else {
        stands = _leastLabel(k, p) ?? w;
      }
      wide.add(none ? math.min(w, stands) : w);
      least.add(math.min(w, stands));
      factor.add(shrink * w);
    }
    final settled = List.filled(items.length, false);
    final at = items.indexOf(n);
    if (at == -1) return null;
    if (open) return room - wide.fold(0.0, (a, w) => a + w);
    if (fromNone) {
      // Each that grows from nothing has its part of what the others leave, or
      // its least where that is more (css-flexbox-1 9.7).
      final grows = [for (final k in items) k is Node ? _num(k['flex-grow']) ?? 0.0 : 0.0];
      final none = [for (final (i, k) in items.indexed) grows[i] > 0 && _basisZero(k as Node)];
      while (!settled[at]) {
        var free = room, parts = 0.0;
        for (var i = 0; i < items.length; i++) {
          free -= !none[i] || settled[i] ? wide[i] : 0;
          if (!settled[i]) parts += grows[i];
        }
        final short = [
          for (var i = 0; i < items.length; i++)
            if (none[i] && !settled[i] && free * grows[i] / math.max(1, parts) < wide[i]) i,
        ];
        if (short.isEmpty) return free * grows[at] / math.max(1, parts) - _sidesOf(n);
        for (final i in short) {
          settled[i] = true;
        }
      }
      settled.fillRange(0, settled.length, false);
    }
    for (var turn = 0; turn <= items.length; turn++) {
      var over = -room, parts = 0.0;
      for (var i = 0; i < items.length; i++) {
        over += settled[i] ? least[i] : wide[i];
        if (!settled[i]) parts += factor[i];
      }
      if (over <= 0 || parts <= 0) break;
      var held = false;
      for (var i = 0; i < items.length; i++) {
        if (settled[i] || wide[i] - over * factor[i] / parts >= least[i]) continue;
        settled[i] = held = true;
      }
      if (held) continue;
      _heldOpen |= settled[at];
      return (settled[at] ? least[at] : wide[at] - over * factor[at] / parts) - _sidesOf(n);
    }
    _heldOpen |= settled[at];
    return (settled[at] ? least[at] : wide[at]) - _sidesOf(n);
  }

  /// Whether a room found since this was unset is that which the words in it
  /// hold open ([_leastBetween]).
  static bool _heldOpen = false;

  double _sidesOf(Node n) => (_padding(n) + _border(n)).h + _pxOf(n, 'margin-left') + _pxOf(n, 'margin-right');

  /// How wide [k] on the [line] is at its least (css-sizing-3 5.1), with its
  /// margins and its text [_zoom] times as large: never under the first, and
  /// never over the second, which is null where that is not known. [asItem]: at
  /// the least a line makes it (css-flexbox-1 4.5).
  (double, double?) _leastBetween(Kid k, Node line, {bool asItem = false}) {
    if (k is Run) {
      final t = line.text ?? _inheritedText(line), s = k.text.trim();
      final word = _longestWord(s, t, node: line), whole = _onOneLine(t) ? _lineAdvance(s, t, line) : word;
      // A Text cut at its edge asks for the whole of its line; one that is not
      // broken, and not cut, for its longest word alone.
      final cut = line['text-overflow'] == 'ellipsis' && _isScrollContainer(line);
      return ((cut ? whole : word) * (_zoom == 1 ? 1 : _zoom / 1.05), whole * _zoom);
    }
    final n = k as Node;
    if (_display(n) == 'none' || _isAbs(n)) return (0, 0);
    final frame = (_padding(n) + _border(n)).h, sides = _pxOf(n, 'margin-left') + _pxOf(n, 'margin-right');
    final w = _bb(n, 'width', horizontal: true);
    var (low, high) = _leastInside(n, line);
    low += frame;
    if (high != null) high += frame;
    if (w != null && w.isPx) {
      low = asItem ? math.min(low, w.px) : w.px;
      high = w.px;
    } else if (w?.share case final share? when share > 0 && !w!.viewport) {
      // A share of a width that is asked of it (css-sizing-3 5.2.1).
      if (high != null) high = (high + w.px.abs()) / math.min(1, share);
    } else if (w != null && !w.isAuto && !const {'min-content', 'fit-content'}.contains(w.keyword)) {
      low = math.min(low, frame);
      high = null;
    }
    final least = _bb(n, 'min-width', horizontal: true), most = _bb(n, 'max-width', horizontal: true);
    if (least != null && !least.isAuto && !least.isZero) {
      if (least.isPx) low = math.max(low, least.px);
      high = high == null || !least.isPx ? null : math.max(high, least.px);
    }
    if (most != null && !most.isAuto && most.keyword != 'none') {
      low = math.min(low, most.isPx ? most.px : frame);
      if (most.isPx) high = math.min(high ?? most.px, most.px);
    }
    return (low + sides, high == null ? null : high + sides);
  }

  /// Whether text set in [t] is never broken into lines.
  static bool _onOneLine(Map<String, String> t) =>
      const {'nowrap', 'pre'}.contains(t['white-space']) || t['text-wrap-mode'] == 'nowrap';

  /// [_leastBetween] of what is in [n], which stands on the [line], whatever
  /// width [n] states. A `Row` that shares its room asks for the widest of its
  /// items once for each part, so what may be one is reckoned that way too.
  (double, double?) _leastInside(Node n, Node line) {
    if (_verticalLineWidth(n) case final high?) return (0, high);
    if (_pictureTags.contains(n.tag) || _formTags.contains(n.tag) || _embedTags.contains(n.tag)) {
      if (_compressible(n)) return (0, 0);
      final wide = _widestAlone(n, line, own: true);
      return (0, wide == null ? null : math.max(0, wide - _sidesOf(n)));
    }
    final d = _display(n);
    if (d.contains('table')) return (0, null);
    final kids = _lineItems(n);
    final lows = <double>[], highs = <double?>[];
    // Clipping ends the automatic least width of an item of a line or a grid.
    final items = (_isFlexBox(n) && !_columnFlex(n)) || d.contains('grid');
    for (final c in kids) {
      final (low, high) = _leastBetween(c, n);
      lows.add(c is Node && ((items && _leastZero(c, row: true)) || _scrollsOn(c, 'x')) ? 0 : low);
      highs.add(c is Node && (c.hasRepeat || c.hasSlot) && !_columnFlex(n) && _isFlexBox(n) ? null : high);
    }
    double? widest(Iterable<double?> all) => all.contains(null) ? null : all.nonNulls.fold<double>(0, math.max);
    // What [parts] shares of a line come to where each holds its own item.
    double? shared(Iterable<(double?, double)> items) {
      final each = widest([for (final (w, part) in items) w == null ? null : w / part]);
      return each == null ? null : each * items.fold(0.0, (a, i) => a + i.$2);
    }

    double? sum(Iterable<double?> all) => all.contains(null) ? null : all.nonNulls.fold<double>(0, (a, w) => a + w);
    double? more(double? a, double? b) => a == null || b == null ? null : math.max(a, b);
    final between = parseLen(n['column-gap']);
    final stated = between == null || between.keyword != null || between.isPx, gap = _gap(n['column-gap']);
    if (d.contains('grid')) {
      final columns = (n['grid-template-columns'] ?? 'none').trim();
      if (_fitColumns.firstMatch(columns) case final fit?) return (0, double.parse(fit[1] ?? fit[2]!));
      final tracks = columns == 'none'
          ? const [(kind: 'auto', val: 0.0, minZero: false)]
          : _Grid._plainGridTracks(columns, allowSingle: true);
      if (tracks == null || !stated || !_inTurn(n)) return (0, null);
      final least = List.filled(tracks.length, 0.0), most = List<double?>.filled(tracks.length, 0);
      for (final i in kids.indexed.map((k) => k.$1)) {
        final at = i % tracks.length;
        least[at] = math.max(least[at], lows[i]);
        most[at] = more(most[at], highs[i]);
      }
      final gaps = gap * (tracks.length - 1);
      final low = [for (final (i, t) in tracks.indexed) t.kind == 'px' ? t.val : (t.minZero ? 0.0 : least[i])];
      final px = [for (final t in tracks) if (t.kind == 'px') t.val];
      final auto = [for (final (i, t) in tracks.indexed) if (t.kind == 'auto') most[i]];
      final parts = [for (final (i, t) in tracks.indexed) if (t.kind == 'fr') (most[i], t.val)];
      final high = sum([gaps, ...px, ...auto, shared(parts)]);
      return (gaps + low.fold(0.0, (a, w) => a + w), high);
    }
    if (_isFlexBox(n) && !_columnFlex(n) && (n['flex-wrap'] ?? 'nowrap') == 'nowrap') {
      final gaps = stated ? gap * math.max(0, kids.length - 1) : 0.0;
      final parts = <(double?, double)>[], beside = <double?>[gaps];
      for (final (i, c) in kids.indexed) {
        final grow = c is Node ? _num(c['flex-grow']) ?? 0.0 : 0.0, basis = c is Node ? _bb(c, 'flex-basis', horizontal: true) : null;
        // One that gives nothing up is as wide as it asks to be.
        final whole = c is Node && _num(c['flex-shrink']) == 0 || (_policy.shares == ShareRule.byWeight && kids.length > 1);
        final own = whole ? more(_asksFor(c, n), highs[i]) : highs[i];
        final high = basis != null && basis.isPx ? more(own, basis.px) : own;
        grow > 0 ? parts.add((high, grow)) : beside.add(high);
      }
      return (
        gaps + lows.fold(0.0, (a, w) => a + w),
        !stated ? null : more(sum([...beside, for (final (w, _) in parts) w]), sum([...beside, shared(parts)])),
      );
    }
    // Words of one line, or with no space between them, stand side by side.
    final oneLine = _onOneLine(n.text ?? _inheritedText(n));
    String words(Kid c) => c is Run ? c.text : Emitter._textOf(c as Node);
    double? high = 0, run = 0;
    for (final (i, c) in kids.indexed) {
      final joined = i > 0 &&
          !_isFlexBox(n) &&
          _inlineLike(c) &&
          _inlineLike(kids[i - 1]) &&
          (oneLine || !(words(kids[i - 1]).endsWith(' ') || words(c).startsWith(' ')));
      run = joined ? sum([run, highs[i]]) : highs[i];
      high = more(high, run);
    }
    return (lows.fold(0.0, math.max), high);
  }

  /// Whether the items of the grid [n] stand one after another in its columns.
  bool _inTurn(Node n) =>
      !(n['grid-auto-flow'] ?? 'row').startsWith('column') &&
      _lineItems(n).every(
        (k) =>
            k is Node &&
            !k.hasRepeat &&
            !k.hasSlot &&
            const ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end'].every(
              (at) => (k[at] ?? 'auto') == 'auto',
            ),
      );

  /// The least width of the cell [c] of a grid whose columns, [tracks], stand in
  /// [inner] px: no column of `1fr` is narrower than what is in it, and the
  /// others have less than their share for it (css-grid-1 11.7.1). Null where
  /// that is not known.
  double? _leastColumn(Node c, List<({String kind, double val, bool minZero})> tracks, double inner) {
    final p = c.parent!, items = _lineItems(p), gap = _gap(p['column-gap']);
    final told = !(p['grid-auto-flow'] ?? 'row').contains('dense') &&
        items.every((k) => k is Node && !k.hasRepeat && !k.hasSlot);
    final starts = told ? _gridColStarts(p, tracks.length) : const <Node, int>{};
    // The columns [k] stands in, from the first to before the second, or may.
    (int, int) over(Kid k) => switch (starts[k]) {
      final from? => (from, math.min(tracks.length, from + _Grid._spanOf(k as Node, tracks.length))),
      null => (0, tracks.length),
    };
    final between = [
      for (final k in items) k is Node && _leastZero(k, row: true) ? (_sidesOf(k), _sidesOf(k)) : _leastBetween(k, p),
    ];
    double? most(int column) {
      var high = 0.0;
      for (final (i, (_, w)) in between.indexed) {
        final k = items[i];
        final (from, to) = over(k);
        if (column < from || column >= to) continue;
        final wide = tracks[column].kind == 'auto' ? _asksFor(k, p) : w;
        if (wide == null) return null;
        high = math.max(high, wide);
      }
      return high;
    }

    var left = inner - gap * (tracks.length - 1);
    final highs = [for (final (i, t) in tracks.indexed) t.kind == 'px' || t.minZero ? 0.0 : most(i)];
    if (highs.contains(null)) return null;
    for (final (i, t) in tracks.indexed) {
      left -= t.kind == 'px' ? t.val : (t.kind == 'auto' ? highs[i]! : 0);
    }
    // Of the columns from the first to before the second, which one another's
    // content cannot make narrower together.
    double least(int from, int to) {
      var room = left;
      final open = {
        for (final (i, t) in tracks.indexed)
          if (t.kind == 'fr') i,
      };
      while (true) {
        final each = math.max(0, room) / math.max(1, open.fold(0.0, (a, i) => a + tracks[i].val));
        final held = [
          for (final i in open)
            if ((i < from || i >= to) && highs[i]! > tracks[i].val * each) i,
        ];
        if (held.isEmpty) {
          return tracks
              .getRange(from, to)
              .fold(gap * (to - from - 1), (a, t) => a + (t.kind == 'px' ? t.val : (t.kind == 'fr' ? t.val * each : 0)));
        }
        for (final i in held) {
          room -= highs[i]!;
          open.remove(i);
        }
      }
    }

    final span = _Grid._spanOf(c, tracks.length);
    if (!starts.containsKey(c)) {
      return [for (var from = 0; from + span <= tracks.length; from++) least(from, from + span)].reduce(math.min);
    }
    final (from, to) = over(c);
    final share = least(from, to);
    final own = to - from == 1 && tracks[from].kind == 'fr' && !tracks[from].minZero ? between[items.indexOf(c)].$1 : 0.0;
    _heldOpen |= own > share;
    return math.max(share, own);
  }

  /// Whether [k] is a short label of bare text, which reads on one line.
  bool _oneShortLine(Kid k) {
    if (k is Run) return true;
    final kn = k as Node;
    final row = _isFlexBox(kn) && !_columnFlex(kn) && (kn['flex-wrap'] ?? 'nowrap') == 'nowrap';
    if (kn.elementKids.any(
      (c) =>
          !_pictureTags.contains(c.tag) &&
          !_isBareSpan(c) &&
          !(row && !c.hasRepeat && !c.hasSlot && !_isAbs(c) && _oneShortLine(c)),
    )) {
      return false;
    }
    return !_leastZero(kn, row: true) &&
        kn['text-overflow'] != 'ellipsis' &&
        (_bb(kn, 'width', horizontal: true)?.isAuto ?? true) &&
        (kn['max-width'] ?? 'none') == 'none' &&
        !_columnFlex(kn) &&
        !_display(kn).contains('grid') &&
        !_display(kn).startsWith('table') &&
        !_formTags.contains(kn.tag) &&
        !_embedTags.contains(kn.tag);
  }

  /// Whether [k] is an inline run of text alone.
  bool _isBareSpan(Node k) => _display(k) == 'inline' && k.elementKids.isEmpty;

  /// Whether those of [items] at [among] all wrap and the line is short of the
  /// room [items] ask for in their own font: each then gives up its share, by
  /// its size (css-flexbox-1 9.7).
  bool _allWrapShort(Node n, List<Kid> items, List<int> among, double gap) {
    if (options.referenceOnly || _wrapsMost(n, items, among).length < among.length) return false;
    final double? room;
    try {
      // In a window as wide as most phones.
      _window = 375;
      room = _lineRoom(n, own: true);
    } finally {
      _window = 320;
    }
    final own = [for (final k in items) _widestItem(k, n, own: true)];
    return room != null &&
        !own.contains(null) &&
        own.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w) > room;
  }

  /// Those of [items] at [among] whose text wraps and whose longest word is
  /// known, the one with the most text first.
  List<int> _wrapsMost(Node n, List<Kid> items, List<int> among) {
    String text(int i) => switch (items[i]) {
      Run(:final text) => text,
      final k => Emitter._textOf(k as Node),
    }.trim();
    return [
      for (final i in among)
        if (text(i).contains(RegExp(r'\s')) && (items[i] is Run || _leastWidth(items[i] as Node) != null)) i,
    ]..sort((a, b) => text(b).length - text(a).length);
  }

  /// Whether [k] is a box of a stated width over what is in it, which gives up
  /// its share of what a line is short of (css-flexbox-1 9.7).
  bool _givesUpWidth(Kid k) {
    if (k is! Node || _pictureTags.contains(k.tag)) return false;
    final w = _bb(k, 'width', horizontal: true);
    return w != null && w.isPx && w.px > 40 && (_contentLeastWidth(k) ?? w.px) < w.px - 0.5;
  }

  /// Whether the [boxes] of one stated width give up the same share each, as
  /// `Flexible` children of a `Row` do.
  bool _shrinkEvenly(List<Node> boxes) {
    (double, double, double) base(Node k) =>
        (_bb(k, 'width', horizontal: true)!.px, _num(k['flex-shrink']) ?? 1, (_padding(k) + _border(k)).h);
    return boxes.every(
      (k) =>
          base(k) == base(boxes.first) &&
          _pxOf(k, 'margin-left') == 0 &&
          _pxOf(k, 'margin-right') == 0 &&
          (_contentLeastWidth(k) ?? double.infinity) <= _shortLeast,
    );
  }

  /// Whether the one item of [items] that shrinks gives up all the width the
  /// line is short of: every other has no narrower width to go to, or the line
  /// is never short of any (css-flexbox-1 9.7).
  bool _loneShrinker(Node n, List<Kid> items, List<_Along> kinds) {
    double stated(Kid k) {
      final w = k is Node ? _bb(k, 'width', horizontal: true) : null;
      return w?.isPx ?? false ? w!.px : 0;
    }

    return items.indexed.every((e) => kinds[e.$1] == _Along.shrinks ? stated(e.$2) == 0 : _keepsWidth(e.$2, n)) ||
        _naturalFit(n, items, _gap(n['column-gap']));
  }

  /// Whether a line further up may hand what [n] stands in, a box as wide as
  /// its content, less than that (css-flexbox-1 9.7).
  bool _squeezedAbove(Node n) {
    for (var c = n.parent; c != null; c = c.parent) {
      final p = c.parent;
      if (p == null || _isAbs(c) || !(_bb(c, 'width', horizontal: true)?.isAuto ?? true)) return false;
      if (_display(p).contains('grid')) return false;
      if (_isFlexBox(p) && !_columnFlex(p)) {
        return (p['flex-wrap'] ?? 'nowrap') == 'nowrap' &&
            (_num(c['flex-shrink']) ?? 1) != 0 &&
            (_num(c['flex-grow']) ?? 0) == 0;
      }
    }
    return false;
  }

  /// Whether [k] gives up none of its width where [line] is short of room.
  bool _keepsWidth(Kid k, Node line) {
    if (k is! Node) return _contentRigid(k, line, asItem: true);
    if ((_num(k['flex-shrink']) ?? 1) == 0) return true;
    if (!options.referenceOnly && _smallMark(k, line)) return true;
    if (_pictureTags.contains(k.tag)) return false;
    final w = _bb(k, 'width', horizontal: true);
    return w != null && w.isPx && w.px > 0
        ? (_contentLeastWidth(k) ?? 0) >= w.px - 0.5
        : _contentRigid(k, line, asItem: true);
  }

  /// Whether [k] is an icon or an empty dot of a stated size, no wider than
  /// 64px, on a [line] with room for its items in their own font. Such a mark
  /// has no automatic minimum to speak of (css-flexbox-1 4.5: a dot holds
  /// nothing, and an `svg` clips), so a line short of room makes it narrower.
  bool _smallMark(Node k, Node line) {
    double? stated(String prop, bool horizontal) {
      final v = _bb(k, prop, horizontal: horizontal);
      return v != null && v.isPx ? v.px : null;
    }

    final svg = k.tag == 'svg' ? _svgAttrSize(k, attrsOnly: true).$1 : null;
    final wide = stated('width', true) ?? svg;
    if (wide == null || wide <= 0 || wide > 64 || k.hasRepeat || k.hasSlot || _compressible(k)) return false;
    if (k.tag != 'svg' && k.tag != 'img') {
      if (_inFlow(k).any((c) => c is Node || (c as Run).text.trim().isNotEmpty)) return false;
      if (stated('height', false) == null || (_padding(k) + _border(k)).h > wide) return false;
    }
    final items = _lineItems(line);
    final room = _lineRoom(line, own: true) ?? _naturalRoom(line);
    if (room == null) {
      // As wide as its content in a room not known.
      return Emitter._textOf(line).trim().length <= 20;
    }
    if (room.isInfinite) return true;
    final own = [for (final i in items) _widestItem(i, line, own: true)];
    return !own.contains(null) && own.nonNulls.fold(_gap(line['column-gap']) * (items.length - 1), (a, w) => a + w) <= room;
  }

  List<Kid> _lineItems(Node line) => [
    for (final k in _inFlow(line))
      if (k is Node || (k as Run).text.trim().isNotEmpty) k,
  ];

  /// Whether [n]'s longest word, beside what does not shrink, fits the
  /// narrowest room round it.
  bool _minContentFits(Node n) {
    var least = _leastWidth(n, measured: true, inside: true);
    final room = _naturalRoom(n);
    if (least == null || room == null || _leastHidden(n)) return false;
    if (_isFlexBox(n) && !_columnFlex(n)) {
      // An item cut at its edge gives up all but its padding.
      for (final k in _inFlow(n).whereType<Node>()) {
        if ((_num(k['flex-shrink']) ?? 1) == 0) {
          // An item that does not shrink takes the whole of its text.
          if (options.referenceOnly) continue;
          final wide = _widestItem(k, n, own: true), word = _leastWidth(k, measured: true);
          if (wide != null && word != null) least = least! + math.max(0, wide - word);
          continue;
        }
        if (!_leastZero(k, row: true)) continue;
        least = least! - math.max(0, (_leastWidth(k, measured: true) ?? 0) - (_padding(k) + _border(k)).h);
      }
    }
    return least! * 1.05 <= room + (_padding(n) + _border(n)).h - 4;
  }

  /// Whether [_leastWidth] of [n] leaves out an item of a column in it that
  /// may be cut to nothing on a line, and still holds the column open.
  bool _leastHidden(Node n, [int depth = 0]) {
    final line = _isFlexBox(n) && !_columnFlex(n);
    return depth < 8 &&
        _inFlow(n).whereType<Node>().any(
          (k) => (!line && _leastZero(k, row: true) && _inFlow(k).isNotEmpty) || _leastHidden(k, depth + 1),
        );
  }

  /// What stands for "[k], of the [items] of [n], is `Flexible`" where the
  /// bands are held to one lowering ([_forceFlexLineIds]).
  static String _flexibleNote(Node n, List<Kid> items, Kid k) =>
      '${k is Node && k.id != null ? k.id : '${n.id} ${items.indexOf(k)}'} Flexible';

  /// As [_flexibleNote], for "[k] gives way" ([_slack]), or where null for
  /// "all do".
  static String _slackNote(Node n, List<Kid> items, Kid? k) =>
      '${k == null ? n.id : _flexibleNote(n, items, k)} slack';

  /// [child], no wider than [most] px where that is given.
  static X _heldTo(double? most, X child) => most == null
      ? child
      : Call(
          'ConstrainedBox',
          named: {
            'constraints': Call('BoxConstraints', named: {'maxWidth': nx(most)}),
            'child': child,
          },
        );

  static X _flexible(X child, int? flex) =>
      Call('Flexible', named: {'flex': flex == null || flex == 1 ? null : Lit('$flex'), 'child': child});

  /// The least room inside [n], a line of a stock `Row`: infinite where the
  /// `Row` is laid out in no given width, null where it is not known. What
  /// stands beside it is reckoned in any font, or with [own] in its own.
  /// With [shrunk], an item of a `FlexLine` is reckoned at what the line
  /// shrinks it to, where the widths beside it are not stated.
  double? _lineRoom(Node n, {bool own = false, bool clampZero = false, bool shrunk = false}) {
    for (Node? c = n; c != null; c = c.parent) {
      if (_slackSlotNodes.contains(c) || _boundedFlexSlotNodes.contains(c)) break;
      if (shrunk && _stockSlots[c] != null) break;
      // A share of what is round it, whose room is still to be found.
      if (_bb(c, 'width', horizontal: true) case final w? when w.isPx || (!identical(c, n) && (w.share ?? 0) > 0)) break;
      if (_bb(c, 'max-width', horizontal: true) case final mw? when mw.isPx) break;
      if (_naturalSlotNodes.contains(c)) return double.infinity;
      if (!options.referenceOnly && _spillsOver(c)) return double.infinity;
      if (!identical(c, n) && const {'auto', 'scroll'}.contains(c['overflow-x'])) return double.infinity;
      if (_isRigidCell(c)) return double.infinity;
    }
    final stated = _bb(n, 'width', horizontal: true), most = _bb(n, 'max-width', horizontal: true);
    final mostFull = most != null && most.share == 1 && most.px == 0 && !most.viewport;
    var room = stated != null && stated.isPx && !mostFull
        ? (shrunk ? _heldWidth(n, stated.px) : stated.px)
        : _ancestorRoomW(
            n,
            allowRootFloor: true,
            bandFloor: true,
            least: true,
            own: own,
            clampZero: clampZero,
            shrunk: shrunk,
          );
    if (stated != null && stated.isPx && mostFull && room != null) room = math.min(room, stated.px);
    if (room != null && most != null && most.isPx) room = math.min(room, most.px);
    if (shrunk && room != null && !(most?.isPx ?? false) && (n['max-width'] ?? 'none') != 'none') {
      // A share of what is round it, or of the window.
      final share = most?.share;
      room = most == null || most.keyword != null || most.vh != 0
          ? null
          : most.viewport
          ? math.min(room, most.px + most.vw * _narrowestWindow)
          : share == null
          ? null
          : math.min(room, room * share + most.px);
    }
    if (shrunk && stated == null && n['width'] != null) room = null;
    if (room == null) return null;
    final avail = room - (_padding(n) + _border(n)).h;
    return clampZero ? math.max(0.0, avail) : avail;
  }

  /// Whether [c] is an item of a line that hands it all the width it asks for.
  bool _isRigidCell(Node c) {
    final p = c.parent;
    return p != null &&
        !_isAbs(c) &&
        _isFlexBox(p) &&
        !_columnFlex(p) &&
        (p['flex-wrap'] ?? 'nowrap') == 'nowrap' &&
        (_num(c['flex-shrink']) ?? 1) == 0 &&
        (_num(c['flex-grow']) ?? 0) == 0 &&
        (_bb(c, 'width', horizontal: true)?.isAuto ?? true) &&
        (c['max-width'] ?? 'none') == 'none';
  }

  static const _heldToContent = 'min-word-floor';
  static const _pastTheLine = 'rigid-past-line';
  static const _roomUnknown = 'rigid-unknown-width';

  /// What the line round it leaves a `Flexible` or `Expanded` child of a stock
  /// `Row` being written, with its margins ([_rowHolds]).
  static final _stockSlots = Expando<_Room>('stockSlot');

  static double _slotWidth(_Room slot) => _zoom != 1 ? slot.large : (_window.isInfinite ? slot.read : slot.now);

  /// The width of [n], a box of [stated] px, in the slot it has on a stock
  /// `Row`, which may leave it less.
  double _heldWidth(Node n, double stated) => switch (_stockSlots[n]) {
    final slot? => math.max(0, math.min(stated, _slotWidth(slot) - _pxOf(n, 'margin-left') - _pxOf(n, 'margin-right'))),
    null => stated,
  };

  /// Those children that are handed the least width their content asks for,
  /// whatever the room ([_slotHoldsLeast]).
  static final _leastSlots = Expando<bool>('leastSlot');

  /// The narrowest window the band this page is lowered for reaches down to.
  double get _narrowestWindow {
    if (_window.isInfinite && page.width > 0) return page.width;
    final at = page.bands.lastIndexWhere((b) => b <= page.width);
    return at > 0 ? page.bands[at].toDouble() : math.min(page.width > 0 ? page.width : 320.0, 320.0);
  }

  /// The width [k] asks for on the line [n], with its margins: in any font, or
  /// by [own] in the font it is set in.
  double? _widestItem(Kid k, Node n, {bool own = false}) {
    var most = _widestAlone(k, n, own: own);
    for (final line in _linesLike(n)) {
      if (most == null) return null;
      final like = _itemLike(k, n, line);
      if (like != null) most = math.max(most, _widestAlone(like, line, own: own) ?? 0);
    }
    return most;
  }

  /// The lines in the place of [n] in the other entries of the list it is in,
  /// so that all are laid out alike and stay one widget.
  List<Node> _linesLike(Node n) => [
    for (final k in _boxesLike(n))
      if (_isFlexBox(k)) k,
  ];

  /// The boxes in the place of [n] in the other entries of the list it is in.
  List<Node> _boxesLike(Node n) => _alone ? const [] : _alike[n] ??= () {
    final path = <int>[];
    var c = n;
    for (var up = 0; up < 5; up++) {
      final p = c.parent, kind = c.attrs['class'];
      if (p == null) break;
      final entries = [
        for (final k in p.elementKids)
          if (!identical(k, c) && kind != null && k.tag == c.tag && k.attrs['class'] == kind) k,
      ];
      if (entries.isNotEmpty) {
        final from = c;
        Node? at(Node entry) {
          var to = entry, of = from;
          for (final i in path) {
            if (to.elementKids.length != of.elementKids.length) return null;
            to = to.elementKids.elementAt(i);
            of = of.elementKids.elementAt(i);
            if (to.tag != of.tag) return null;
          }
          return to;
        }

        return [for (final e in entries.take(12)) ?at(e)];
      }
      path.insert(0, p.elementKids.toList().indexOf(c));
      c = p;
    }
    return const <Node>[];
  }();
  static final Expando<List<Node>> _alike = Expando();

  /// What stands in [line] where [k] stands in [n].
  Kid? _itemLike(Kid k, Node n, Node line) {
    final at = n.kids.indexOf(k);
    if (at == -1 || line.kids.length != n.kids.length) return null;
    final like = line.kids[at];
    return k is Node ? (like is Node && like.tag == k.tag ? like : null) : (like is Run ? like : null);
  }

  double? _widestAlone(Kid k, Node n, {required bool own}) {
    final was = _closeText;
    _closeText = own;
    try {
      if (k is Run) return _measureEstTextLine(k.text.trim(), n.text ?? _inheritedText(n), node: n, ahemSafe: !own);
      final stated = _bb(k as Node, 'width', horizontal: true);
      // At the narrowest window, where the line is closest to its items.
      var w = stated != null && stated.isFixed && stated.vw != 0 && stated.vh == 0
          ? stated.px + stated.vw * _narrowestWindow
          : _estNaturalNodeW(k, ahemSafe: !own);
      // It starts out at its basis, and is never under its least.
      for (final p in options.referenceOnly || w == null ? const <String>[] : const ['flex-basis', 'min-width']) {
        final from = _bb(k, p, horizontal: true);
        if (from != null && from.isPx) w = math.max(w!, from.px);
      }
      return w == null ? null : w + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
    } finally {
      _closeText = was;
    }
  }

  /// Whether [k] may be narrower than what it holds, text cut at its edge.
  bool _cutsToFit(Kid k) {
    if (options.referenceOnly || k is! Node || !_leastZero(k, row: true)) return false;
    if (!(_bb(k, 'width', horizontal: true)?.isAuto ?? true) || _isFlexBox(k) || _display(k).contains('grid')) {
      return false;
    }
    if (_pictureTags.contains(k.tag) || _formTags.contains(k.tag) || _embedTags.contains(k.tag)) return false;
    bool cut(Node c) => c['text-overflow'] == 'ellipsis' && _inFlow(c).isNotEmpty && _inFlow(c).every((r) => r is Run);
    return cut(k) || _inFlow(k).any((c) => c is Node && cut(c));
  }

  /// Whether [k] is no wider than its line leaves it for the text in it, which
  /// is cut at its edge.
  bool _cutsWithin(Node k) {
    if (!(_bb(k, 'width', horizontal: true)?.isAuto ?? true) || !(_bb(k, 'min-width', horizontal: true)?.isAuto ?? true)) {
      return _leastZero(k, row: true);
    }
    final held = _inFlow(k);
    return _leastZero(k, row: true) ||
        (k['text-overflow'] == 'ellipsis' && held.isNotEmpty && held.every((c) => c is Run)) ||
        (!(_isFlexBox(k) && !_columnFlex(k)) &&
            held.any((c) => c is Node && c['text-overflow'] == 'ellipsis' && _cutsWithin(c)) &&
            held.every((c) => c is Run || _cutsWithin(c as Node) || !_unbreakable(c)));
  }

  /// Whether [k] holds text alone, which is cut at its edge.
  bool _cutText(Node k) =>
      _leastZero(k, row: true) &&
      (_bb(k, 'width', horizontal: true)?.isAuto ?? true) &&
      _inFlow(k).isNotEmpty &&
      _inFlow(k).every((c) => c is Run);

  /// The width [k] on the line [n] still stands out of when all that gives way
  /// in it has.
  double _leastItem(Kid k, Node n) {
    if (k is Run) return 0;
    final kn = k as Node;
    final frame = (_padding(kn) + _border(kn)).h + _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right');
    if (!_wrapsToFit(k, n)) return _cutText(kn) ? frame : _widestItem(k, n) ?? 0;
    final kids = [
      for (final c in _inFlow(kn))
        if (c is Node || (c as Run).text.trim().isNotEmpty) c,
    ];
    if (!_isFlexBox(kn) || _columnFlex(kn)) {
      return frame + kids.fold(0.0, (a, c) => math.max(a, _leastItem(c, kn)));
    }
    // An item cut at its edge gives way alone.
    final cut = kids.any((c) => c is Node && _leastZero(c, row: true) && _wrapsToFit(c, kn));
    return kids.fold(
      frame + _gap(kn['column-gap']) * (kids.length - 1),
      (a, c) => a + (cut && !(c is Node && _leastZero(c, row: true)) ? _widestItem(c, kn) ?? 0 : _leastItem(c, kn)),
    );
  }

  /// The least whole shares of [room] that leave each of [widths] its own;
  /// null where it does not hold them all.
  static List<int>? _flexShares(List<double> widths, double room) {
    final sum = widths.fold(0.0, (a, w) => a + w);
    if (sum > room) return null;
    for (var parts = widths.length; parts <= 64; parts++) {
      final shares = [for (final w in widths) math.max(1, (w * parts / sum).round())];
      final all = shares.fold(0, (a, s) => a + s);
      if (shares.indexed.every((e) => room * e.$2 / all >= widths[e.$1])) return shares;
    }
    return [for (final w in widths) math.max(1, w.ceil())];
  }

  /// Whether [n] states no least width of its own: `min-width` is unset, or
  /// `0`, which only lets it be narrower still.
  bool _leastOpen(Node n) {
    final least = parseLen(n['min-width']);
    return least == null || least.isAuto || (!options.referenceOnly && least.isZero);
  }

  /// Whether [k], handed less width than its content asks for, wraps text in
  /// it instead of standing out of its slot.
  bool _wrapsToFit(Kid k, Node line, [int depth = 0]) {
    if (k is Run) {
      final t = line.text ?? _inheritedText(line);
      return k.text.trim().isNotEmpty &&
          !const {'nowrap', 'pre'}.contains(t['white-space']) &&
          t['text-wrap-mode'] != 'nowrap';
    }
    final kn = k as Node;
    final d = _display(kn);
    if (depth > 5 ||
        kn.hasRepeat ||
        kn.hasSlot ||
        kn.slotExpr != null ||
        _pictureTags.contains(kn.tag) ||
        _formTags.contains(kn.tag) ||
        _embedTags.contains(kn.tag) ||
        d.contains('grid') ||
        d.startsWith('table') ||
        !(_bb(kn, 'width', horizontal: true)?.isAuto ?? true) ||
        !_leastOpen(kn)) {
      return false;
    }
    return _inFlow(kn).any((c) => _wrapsToFit(c, kn, depth + 1));
  }

  /// The items of [n] that give way should the line be short of the width
  /// they ask for, each with its `flex`. A `Row` of items that all keep their
  /// width draws overflow stripes there, where CSS wraps their text
  /// (css-flexbox-1 9.7). A loose `Flexible` takes no more than its content, so
  /// that where the line holds them all, one looks as the item itself. Where
  /// one is not enough, all do, each with a share of the line no less than it
  /// asks for in its own font. Null where no shares serve ([_shortShares]).
  /// [wholeInOwn]: whether a word beside a cut label keeps its width where the
  /// line holds it in the font it is set in, and not only where in any.
  /// [lone]: whether the one that shrinks is to give way alone
  /// ([_labelBesideShort]).
  Map<int, int>? _slack(
    Node n,
    List<Kid> items,
    List<_Along> kinds,
    double gap, {
    bool wholeInOwn = true,
    bool lone = false,
  }) {
    final room = _lineRoom(n, clampZero: true);
    if (room == double.infinity) {
      // Blocks in a box that scrolls are as wide as that box.
      final held = _scrolledRoom(n);
      if (held == null) return const {};
      final large = _larger(() => [for (final k in items) _widestItem(k, n, own: true)]);
      return !large.contains(null) && large.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w) > held
          ? null
          : const {};
    }
    final wide = [for (final k in items) _widestItem(k, n)];
    final total = wide.contains(null) ? null : wide.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w);
    final able = [
      for (final (i, k) in items.indexed)
        if (kinds[i] == _Along.shrinks ||
            ((_wrapsToFit(k, n) || _cutsToFit(k)) && (k is Run || (_num((k as Node)['flex-shrink']) ?? 1) != 0)))
          i,
    ];
    final shared = _forceFlexLineIds.contains(_slackNote(n, items, null));
    // The same line with its text set larger.
    final largeRoom = _larger(() => _lineRoom(n, own: true, clampZero: true));
    final large = _larger(() => [for (final k in items) _widestItem(k, n, own: true)]);
    final largeTotal = large.contains(null) ? null : large.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w);

    bool phrase(int i) => switch (items[i]) {
      Run(:final text) => text,
      final k => Emitter._textOf(k as Node),
    }.trim().contains(RegExp(r'\s'));

    /// What [i] gives up of that, down to its longest word, or to nothing.
    double held(int i, {required bool words}) {
      final k = items[i];
      if (!words && k is Node && _leastZero(k, row: true)) {
        return (_padding(k) + _border(k)).h + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
      }
      if (kinds[i] == _Along.shrinks && _givesUpWidth(k)) {
        return _larger(() => _contentLeastWidth(k as Node)) ?? large[i]!;
      }
      final least = _larger(() => _leastItem(k, n));
      if (!words) return least;
      if (!phrase(i)) return large[i]!;
      final word = k is Run
          ? _longestWord(k.text, n.text ?? _inheritedText(n), node: n)
          : _contentLeastWidth(k as Node);
      return word == null ? least : math.max(least, math.min(large[i]!, word * _textScale));
    }

    bool outgrows(Iterable<int> giving, {bool words = false}) =>
        largeRoom != null &&
        largeTotal != null &&
        giving.fold(largeTotal, (a, i) => a - large[i]! + held(i, words: words)) > largeRoom;
    final fits = room != null && total != null && total <= room && !outgrows(const []);
    // Beside a label cut short, a single word has nothing to give: a share would
    // break it, and keep from the label what the word leaves.
    if (able.any((i) => items[i] is Node && _leastZero(items[i] as Node, row: true))) {
      final whole = [
        for (final i in able)
          if (kinds[i] == _Along.rigid && !phrase(i)) i,
      ];
      final cut = [for (final i in able) if (!whole.contains(i)) i];
      // In the font it is set in, where that is known, as in any.
      final own = [for (final k in items) _widestItem(k, n, own: true)], ownRoom = _lineRoom(n, own: true, clampZero: true);
      final holds = room != null &&
          total != null &&
          cut.fold(total, (a, i) => a - wide[i]! + _leastItem(items[i], n)) <= room;
      final holdsOwn = ownRoom != null &&
          !own.contains(null) &&
          own.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w) -
                  cut.fold(0.0, (a, i) => a + own[i]! - math.min(own[i]!, _leastItem(items[i], n))) <=
              ownRoom;
      if (whole.isNotEmpty && (holds || (wholeInOwn && holdsOwn))) {
        if (outgrows(cut)) return null;
        able.removeWhere(whole.contains);
      }
    }
    final forced = able.indexWhere((i) => _forceFlexLineIds.contains(_slackNote(n, items, items[i])));
    // Not even all that gives way makes room for it.
    if (outgrows(able)) return null;
    if (able.isEmpty && !fits) {
      final own = [for (final k in items) _widestItem(k, n, own: true)];
      final ownRoom = _lineRoom(n, own: true, clampZero: true) ?? _shrunkRoom(n);
      final largeOwnRoom = _larger(() => _lineRoom(n, own: true, clampZero: true) ?? _shrunkRoom(n));
      final ownTotal = own.contains(null) ? null : own.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w);
      if (ownRoom == null || largeOwnRoom == null || ownTotal == null || largeTotal == null) {
        if (!_widthFromAbove(n, forLayout: true) && largeTotal != null && largeTotal <= 120 && total != null && total <= 120) {
          // Tiny intrinsic badge/chip (e.g. icon + short tag) not stretched by parent.
        } else {
          return null;
        }
      } else if (ownTotal > ownRoom || largeTotal > largeOwnRoom) {
        return null;
      }
    }
    if (able.isEmpty || (fits && forced == -1 && !shared)) return const {};
    final shrinks = kinds.indexOf(_Along.shrinks);
    var keep = shrinks;
    if (keep == -1) {
      for (final i in able) {
        if (keep == -1 ||
            (phrase(i) && !phrase(keep)) ||
            (phrase(i) == phrase(keep) && (wide[i] ?? 0) > (wide[keep] ?? 0))) {
          keep = i;
        }
      }
    }
    if (forced != -1 && shrinks == -1) keep = able[forced];
    final one = shrinks == -1 ? {keep: 1} : const <int, int>{};
    if (able.length == 1) return one;
    if (room == null || total == null) {
      if (!shared) return one;
      // As in the band where the room is known.
      final own = [for (final i in able) _widestItem(items[i], n, own: true)];
      final shares = own.contains(null)
          ? null
          : _shortShares(n, [for (final i in able) items[i]], own.nonNulls.toList(), 0);
      return shares == null ? one : {for (final (s, i) in able.indexed) i: shares[s]};
    }
    // Items of one list give way alike, so that they stay one widget.
    if (able.length == items.length && _oneList(items)) {
      final each = (_lineRoom(n, own: true, clampZero: true)! - gap * (items.length - 1)) / items.length;
      // A font reckoned no closer than any (Ahem, or full-width glyphs) is taken
      // to be no wider than most are.
      bool holds((int, Kid) e) {
        final own = _widestItem(e.$2, n, own: true) ?? double.infinity, any = wide[e.$1]!;
        return (own < any ? own : any * 0.7) <= each;
      }

      if (items.indexed.every(holds)) return {for (final i in able) i: 1};
    }
    final oneHolds = total - wide[keep]! + _leastItem(items[keep], n) <= room;
    if (lone && !outgrows([keep])) return one;
    // So it is where no shares keep every word whole.
    if (!shared &&
        oneHolds &&
        (!outgrows([keep], words: true) || (outgrows(able, words: true) && !outgrows([keep])))) {
      return one;
    }
    final own = [for (final k in items) _widestItem(k, n, own: true)];
    if (own.contains(null)) return one;
    // A line measured by its content has no shares: it would be as wide as if
    // each were as wide as the widest makes it.
    if (oneHolds && !shared && !_widthFromAbove(n, forLayout: true)) return outgrows([keep]) ? null : one;
    // A badge beside a label keeps its width and leaves the label the rest: a
    // share would break the label with room to spare round the badge.
    bool badge(int i) {
      final k = items[i];
      final text = (k is Run ? k.text : Emitter._textOf(k as Node)).trim();
      return text.length <= 12 && own[i]! <= own[keep]! * 0.6;
    }

    if (!shared && oneHolds && phrase(keep) && able.every((i) => i == keep || badge(i)) && !outgrows([keep])) {
      return one;
    }
    var free = _lineRoom(n, own: true, clampZero: true)! - gap * (items.length - 1);
    for (final (i, w) in own.indexed) {
      if (!able.contains(i)) free -= w!;
    }
    final pair = _shareWithCut(items, able, own, keep, free);
    if (pair != null && pair.keys.fold(total, (a, i) => a - wide[i]! + _leastItem(items[i], n)) <= room) return pair;
    final widths = [for (final i in able) own[i]!];
    // The least [i] takes without breaking a word.
    double word(int i) {
      final k = items[i];
      if (k is Node && _leastZero(k, row: true)) return _leastItem(k, n);
      if (!phrase(i)) return own[i]!;
      return math.max(
        _leastItem(k, n),
        k is Run
            ? _longestWord(k.text, n.text ?? _inheritedText(n), node: n)
            : _contentLeastWidth(k as Node) ?? 0,
      );
    }

    // Short of room in their own font as well, they part what is missing by
    // their sizes, down to their longest words, which no shares do.
    if (pair == null &&
        widths.fold(0.0, (a, w) => a + w) > free &&
        able.fold(0.0, (a, i) => a + word(i)) <= free) {
      return null;
    }
    var shares = (oneHolds ? _flexShares([for (final w in widths) w * 1.06], free) : null) ?? _flexShares(widths, free);
    if (shares == null && pair != null) {
      // The text cut at its edge gives up all but its frame.
      final cut = items[keep] as Node;
      final frame = (_padding(cut) + _border(cut)).h + _pxOf(cut, 'margin-left') + _pxOf(cut, 'margin-right');
      final other = pair.keys.firstWhere((i) => i != keep);
      if (total - wide[keep]! + frame - wide[other]! + _leastItem(items[other], n) <= room) return pair;
    }
    shares ??= _shortShares(n, [for (final i in able) items[i]], widths, free);
    return shares == null ? null : {for (final (s, i) in able.indexed) i: shares[s]};
  }

  /// The shares, by their [own] widths, of [able], items of [n] in the room
  /// [free], too narrow for those: none stands out of the line, whatever the
  /// font. Null where some items keep their width on a CSS line and leave the
  /// others the rest (css-flexbox-1 9.7): shares that did so would break the
  /// others' text in wider room too, which holds them all.
  List<int>? _shortShares(Node n, List<Kid> able, List<double> own, double free) {
    var gives = 0.0, left = free;
    for (final (i, k) in able.indexed) {
      _keepsWidth(k, n) ? left -= own[i] : gives += own[i];
    }
    if (gives > 0 && left > 0 && left < free) return null;
    // The widths of [own] have a fiftieth to spare.
    return _flexShares(own, own.fold(0.0, (a, w) => a + w) * 1.02);
  }

  /// The room of [n], a line that blocks alone part from the box it scrolls
  /// sideways in; null where that is not so, or not known.
  double? _scrolledRoom(Node n) {
    if (!_widthFromAbove(n, forLayout: true)) return null;
    var frame = 0.0;
    for (Node? c = n; c != null; c = c.parent) {
      if (_naturalSlotNodes.contains(c) || _isAbs(c)) return null;
      if (!identical(c, n)) {
        if (const {'auto', 'scroll'}.contains(c['overflow-x'])) {
          final room = _lineRoom(c, own: true);
          return room == null || room.isInfinite ? null : room - frame;
        }
        if (!const {'block', 'inline', 'list-item', 'flow-root'}.contains(_display(c))) return null;
      }
      if (!(_bb(c, 'width', horizontal: true)?.isAuto ?? true) || !(parseLen(c['min-width'])?.isAuto ?? true)) {
        return null;
      }
      frame += (_padding(c) + _border(c)).h + _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
    }
    return null;
  }

  /// Whether each item of [n] that would shrink keeps its whole width beside
  /// those that grow in [kinds]: they start from nothing, so that a line that
  /// holds the others and the least of these is never short, and what grows
  /// takes the rest (css-flexbox-1 9.7). Known only of a known room, and so
  /// with larger text.
  bool _growsPastWhole(Node n, List<Kid> items, List<_Along> kinds, double gap) {
    bool holds({required bool own}) {
      final room = _lineRoom(n, own: own);
      if (room == null) return false;
      var used = gap * (items.length - 1);
      for (final (i, k) in items.indexed) {
        double? wide;
        if (kinds[i] != _Along.grows) {
          wide = _widestItem(k, n, own: own);
        } else if (k is Node && _basisZero(k)) {
          final frame = (_padding(k) + _border(k)).h + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
          wide = _leastZero(k, row: true) ? frame : _leastWidth(k, measured: true);
        }
        if (wide == null) return false;
        used += wide;
      }
      return used <= room;
    }

    return holds(own: false) && holds(own: true) && _larger(() => holds(own: true));
  }

  /// Whether the items of [n] that keep their width in [kinds], their text set
  /// larger, take more than the line has, those that grow as narrow as they go.
  bool _outgrowsGrowing(Node n, List<Kid> items, List<_Along> kinds, double gap) {
    bool outgrows({required bool own}) {
      final room = _lineRoom(n, own: own, clampZero: true);
      if (room == null || room.isInfinite) return false;
      var used = gap * (items.length - 1);
      for (final (i, k) in items.indexed) {
        if (kinds[i] == _Along.grows) {
          if (k is Node) used += (_padding(k) + _border(k)).h + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
          continue;
        }
        final wide = _widestItem(k, n, own: own);
        if (wide == null) return room <= 0;
        used += wide;
      }
      return used > room;
    }

    // Check any-font (Ahem-safe) at 1.0x as well as own-font at 1.0x and 1.5x
    // so an item growing beside a rigid sibling never overflows under Ahem or
    // larger Dynamic Type scales.
    return outgrows(own: false) || outgrows(own: true) || _larger(() => outgrows(own: true));
  }

  /// Whether [n] is in an item of a line that another as wide as the line, and
  /// keeping that, leaves nothing.
  bool _squeezedOut(Node n) {
    for (var c = n; ;) {
      final p = c.parent;
      if (p == null || _isAbs(c) || const {'auto', 'scroll'}.contains(c['overflow-x'])) return false;
      for (final prop in const ['width', 'min-width']) {
        final l = _bb(c, prop, horizontal: true);
        if (l != null && !l.isAuto && !l.isZero && !(l.share != null && l.px <= 0 && !l.viewport)) return false;
      }
      if (_isFlexBox(p) &&
          !_columnFlex(p) &&
          (p['flex-wrap'] ?? 'nowrap') == 'nowrap' &&
          _leastZero(c, row: true) &&
          _num(c['flex-shrink']) != 0 &&
          _lineItems(p).any(
            (k) =>
                k is Node &&
                !identical(k, c) &&
                _isFullWidthShare(k) &&
                _num(k['flex-shrink']) == 0 &&
                (parseLen(k['flex-basis'])?.isAuto ?? true) &&
                (k['max-width'] ?? 'none') == 'none',
          )) {
        return true;
      }
      c = p;
    }
  }

  /// Whether a `Row` of [items] is sure to hold in the line [n] what it cannot
  /// make narrower: those of [kinds] that keep their width and have no part of
  /// [slack], with the gaps and [extra] px beside them, in their own font and
  /// with their text set larger. What is `Flexible` or `Expanded` it makes as
  /// narrow as it must, and [_Holds] says what is left for it. [most] is the
  /// greatest width of an item that is held to one.
  _Holds _rowHolds(
    Node n,
    List<Kid> items,
    List<_Along> kinds,
    Map<int, int> slack,
    double gap, {
    double extra = 0,
    Map<int, double> most = const {},
  }) {
    final rigid = [
      for (final (i, k) in items.indexed)
        if (kinds[i] == _Along.rigid && !slack.containsKey(i)) (k, most[i]),
    ];
    final gaps = gap * (items.length - 1) + extra;
    var asked = double.infinity;
    (FitFact, double?) at() {
      final room = _lineRoom(n, own: true, clampZero: true, shrunk: true);
      if (room == double.infinity) return (FitFact.proven, null);
      final wide = [
        for (final (k, most) in rigid)
          if (most == null) _asksFor(k, n) else math.min(_asksFor(k, n) ?? most, most),
      ];
      final used = wide.nonNulls.fold(gaps, (a, w) => a + w);
      if (wide.contains(null)) return (room != null && used > room ? FitFact.refuted : FitFact.unknown, null);
      asked = used;
      return (FitFact.of(used, room), room == null ? null : math.max(0.0, room - used));
    }

    // A line with no width draws nothing, stripes or items.
    if (_squeezedOut(n)) return (fact: FitFact.proven, left: null, least: false);
    final (now, left) = at();
    _heldOpen = false;
    final (large, leftLarge) = _larger(at);
    final least = rigid.every((e) => e.$2 == null && _asksWhole(e.$1, n)) && _slotHoldsLeast(n, asked: asked);
    // What its words hold open is narrowest where they come to its share, at a
    // size between the two.
    final between = _heldOpen && !least && now.and(large) == FitFact.proven ? _larger(at, scale: 1.25).$1 : large;
    return (
      fact: least || (rigid.isEmpty && gaps == 0) ? FitFact.proven : now.and(large).and(between),
      left: left == null || leftLarge == null
          ? null
          : (now: left, large: leftLarge, read: _policy.shares == ShareRule.byWeight ? _asRead(at).$2 ?? left : left),
      least: least,
    );
  }

  /// How the [items] of the line [n] share its room under
  /// [ShareRule.byWeight]. One of a single width keeps it, one with a phrase in
  /// it gives way, by its size where several do, and what grows takes the rest;
  /// a word gives way only where the line is short of it without. The widths
  /// are those the items have in the window the page was read in, so that the
  /// line looks as Chrome draws it there. That it holds them in every other is
  /// for [_rowHolds] to say.
  ///
  /// [kinds] is how each takes its room by what it declares ([_flexAlong]).
  /// Where an auto margin parts the line at [split], one side alone gives way.
  /// [knownW] is whether the line's width comes from what is round it.
  _Shares _sharesByWeight(Node n, List<Kid> items, List<_Along> kinds, double gap, {required bool knownW, int? split}) {
    _Shares no(String why) => (kinds: kinds, flex: const {}, most: const {}, why: why);
    double? here() => _lineRoom(n, own: true, clampZero: true, shrunk: true);
    final now = here(), large = _larger(here);
    if (now == null || large == null || now.isInfinite || large.isInfinite) return no('unknown-width');
    final asked = _asRead(here) ?? now, read = asked.isInfinite ? now : asked;
    final t = n.text ?? _inheritedText(n), all = {for (var i = 0; i < items.length; i++) i};
    final gaps = gap * (items.length - 1);
    double margins(int i) => switch (items[i]) {
      final Node k => _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right'),
      _ => 0,
    };
    double sides(int i) => items[i] is Node ? _sidesOf(items[i] as Node) : 0;
    double? asks(int i) {
      final k = items[i], w = _asksFor(k, n);
      final most = k is Node ? _bb(k, 'max-width', horizontal: true) : null;
      return most != null && most.isPx ? math.min(w ?? double.infinity, most.px + margins(i)) : w;
    }

    // What gives up none of its width.
    bool fixed(int i) => switch (items[i]) {
      final Node k =>
        !_givesUpWidth(k) &&
            ((_bb(k, 'width', horizontal: true)?.isPx ?? false) ||
                _pictureTags.contains(k.tag) ||
                Emitter._textOf(k).trim().isEmpty),
      _ => false,
    };

    // The least the CSS line leaves it (css-flexbox-1 4.5).
    double floor(int i) => switch (items[i]) {
      _ when fixed(i) => double.infinity,
      final Node k when _leastZero(k, row: true) => sides(i),
      final Node k => (_leastWidth(k, measured: true) ?? _minContentFloor(k, flexOrGridItem: true)) + margins(i),
      final Run r => _longestWord(r.text, t, node: n),
    };

    // The width its longest word holds it open at, where text that is cut at
    // its edge is cut to nothing.
    double words(int i) => switch (items[i]) {
      _ when fixed(i) => double.infinity,
      final Node k when _cutsWithin(k) => sides(i),
      final Node k when _givesUpWidth(k) => (_contentLeastWidth(k) ?? 0) + margins(i),
      _ => floor(i),
    };

    List<double> under(List<double?> of, double Function(int i) least) => [
      for (final i in all) math.min(least(i), of[i] ?? double.infinity),
    ];
    final own = [for (final i in all) asks(i)], ownLarge = _larger(() => [for (final i in all) asks(i)]);
    final least = under(own, words);
    // The words are larger there, and the frame round them is not.
    final leastLarge = [
      for (final i in all)
        math.min(sides(i) + (least[i] - sides(i)) * _textScale * 1.05, ownLarge[i] ?? double.infinity),
    ];
    double sum(List<double?> of, Iterable<int> at) => at.fold(0, (a, i) => a + (of[i] ?? double.infinity));
    // In a cell as wide as its words, at the least, nothing stands out.
    final open = _slotHoldsLeast(n);
    bool whole(Iterable<int> at) => at.every((i) {
      final k = items[i];
      return _asksWhole(k, n) || (k is Node && _unbreakable(k));
    });
    // Chrome lets a line stand out of its box before it breaks a word.
    if (!open && gaps + sum(least, all) > read + 0.5) return no('words-past-line');
    bool phrase(int i) {
      final k = items[i];
      if (k is Run) return !_oneWordEach(k) && _wrapsToFit(k, n);
      final kn = k as Node;
      if ((_num(kn['flex-shrink']) ?? 1) == 0) return false;
      return _cutsToFit(kn) || _givesUpWidth(kn) || (!_oneWordEach(kn) && !_unbreakable(kn));
    }

    final mine = _byItself(() => [for (final i in all) asks(i)]);
    int widest(int a, int b) => (own[b] ?? double.infinity).compareTo(own[a] ?? double.infinity);
    final grow = {for (final i in all) if (kinds[i] == _Along.grows) i}, rest = all.difference(grow);
    final phrases = [for (final i in rest) if (!fixed(i) && phrase(i)) i]..sort(widest);
    final single = [for (final i in rest) if (!fixed(i) && !phrase(i)) i]..sort(widest);
    // The width of each in the window the page was read in (css-flexbox-1 9.7).
    double? base(int i, List<double?> own) {
      if (!grow.contains(i)) return own[i];
      final k = items[i] as Node;
      if (_basisZero(k)) return sides(i);
      final basis = _bb(k, 'flex-basis', horizontal: true);
      return basis != null && basis.isPx ? basis.px + margins(i) : own[i];
    }

    double factor(int i, String prop, double none) => switch (items[i]) {
      final Node k => _num(k[prop]) ?? none,
      _ => none,
    };
    List<double>? settled(List<double?> own) {
      final from = [for (final i in all) base(i, own)];
      if (from.contains(null)) return null;
      // Rather than stand out of the line, it cuts what it may.
      final floors = under(own, floor), cut = under(own, words);
      final short = sum(floors, all) - (read - gaps), able = sum(floors, all) - sum(cut, all);
      if (short > 0 && able > 0) return [for (final i in all) floors[i] - math.min(1, short / able) * (floors[i] - cut[i])];
      return _settledWidths(
        [for (final w in from) w!],
        floors,
        read - gaps,
        grow: [for (final i in all) grow.contains(i) ? factor(i, 'flex-grow', 0) : 0],
        shrink: [for (final i in all) factor(i, 'flex-shrink', 1)],
      );
    }

    // The weights are for the widths of this line alone, whatever the others of
    // its list hold.
    Map<int, int> weights(Iterable<int> of, List<double> widths) {
      final at = [...of]..sort();
      Map<int, int> as(List<int> shares) => {for (final (j, i) in at.indexed) i: shares[j]};
      final others = all.difference({...at}), kept = gaps + sum(mine, others), free = read - kept;
      // The part of the line its longest word takes: as it was read, in the
      // narrowest window, and with larger text.
      List<double> parts(List<double?> wide, double room, double zoom) {
        final open = room - gaps - sum(wide, others);
        return [
          for (final i in at) open <= 0 ? double.infinity : ((wide[i]! - sides(i)) * zoom + sides(i) + 0.5) / open,
        ];
      }

      final word = under(mine, words);
      final whole = [parts(word, read, 1), parts(word, now, 1), if (large > 0) parts(leastLarge, large, 1)];
      Map<int, int> near() {
        // Each has its longest word whole, there too where all can, and as good
        // as its width. A line as wide as its items is asked how wide that is,
        // to the pixel.
        for (var all = whole.length; knownW && all > 0; all--) {
          for (final slip in const [0.0, 0.01, 0.02, 0.05]) {
            final need = [
              for (final (j, i) in at.indexed)
                whole.take(all).fold(widths[i] * (1 - slip), (a, p) => math.max(a, p[j] * free)),
            ];
            if (need.fold(0.0, (a, w) => a + w) <= free * 0.997) return as(_flexShares(need, free)!);
          }
        }
        return as([for (final i in at) math.max(1, widths[i].ceil())]);
      }

      final shares = near();
      if (!open && !_inTableCell(n)) return shares;
      // A cell that is as wide as its words, at the least, asks the line for
      // that: its shares make as much of each as of the widest of them.
      final floors = under(mine, floor), weight = shares.values.fold(0, (a, w) => a + w);
      final asked = shares.entries.fold(0.0, (a, e) => math.max(a, floors[e.key] / e.value)) * weight;
      if (kept + asked <= math.max(read, kept + sum(floors, at)) + 1) return shares;
      return as([for (final i in at) math.max(1, floors[i].ceil())]);
    }

    List<_Along> giving(Set<int> gives) => [
      for (final i in all) grow.contains(i) ? _Along.grows : (gives.contains(i) ? _Along.shrinks : _Along.rigid),
    ];

    double frames(Iterable<int> at) => at.fold(0, (a, i) => a + sides(i));
    // Whether those of [keep] have room for their whole width beside what gives
    // way, which has half its longest word at the least. Better one word broken
    // in the narrowest window than all of them.
    bool kept(Set<int> keep, Set<int> gives) =>
        gaps + sum(own, keep) + (sum(least, gives) + frames(gives)) / 2 <= now &&
        gaps + sum(ownLarge, keep) + frames(gives) <= large;
    if (grow.isEmpty) {
      // [breaks] is whether a word of what gives way may be broken.
      bool holds(Set<int> gives, {bool breaks = false}) {
        final keep = all.difference(gives);
        if (breaks) return kept(keep, gives);
        return (open && whole(keep)) ||
            (gaps + sum(own, keep) + sum(least, gives) <= now &&
                gaps + sum(ownLarge, keep) + sum(leastLarge, gives) <= large);
      }

      bool oneSide(Set<int> gives) => split == null || gives.every((i) => i < split) || gives.every((i) => i >= split);
      final sets = [
        // Room for them all, so that one alone gives way where text is larger.
        if (gaps + sum(own, all) <= read)
          for (final i in phrases) {i},
        phrases.toSet(),
        for (var m = 1; m <= single.length; m++) {...phrases, ...single.take(m)},
        if (split != null) ...[
          {for (final i in all) if (i < split) i},
          {for (final i in all) if (i >= split) i},
        ],
      ].where((s) => s.isNotEmpty && oneSide(s));
      final gives = open && whole(all)
          ? const <int>{}
          : sets.where(holds).firstOrNull ??
                sets.where((s) => holds(s, breaks: true)).firstOrNull ??
                (split == null ? all : null);
      if (gives == null) return no('auto-margin-between');
      if (gives.length < 2) return (kinds: giving(gives), flex: {for (final i in gives) i: 1}, most: const {}, why: null);
      final widths = _byItself(() => settled(mine));
      if (widths == null) return no('unknown-item-width');
      return (kinds: giving(gives), flex: weights(gives, widths), most: const {}, why: null);
    }

    // Beside what grows the others keep their width, which is all they ask for
    // or, where larger text would leave the line short, the most there is for
    // them. Where they have less than that in the window the page was read in,
    // all give way.
    Map<int, double>? most;
    final asRead = settled(own);
    if (asRead != null && rest.any((i) => asRead[i] < own[i]! - 0.5)) {
      most = null;
    } else if ((open && whole(rest)) ||
        (gaps + sum(own, rest) + sum(least, grow) <= now && gaps + sum(ownLarge, rest) + sum(leastLarge, grow) <= large)) {
      most = const {};
    } else {
      for (final held in [phrases, [...phrases, ...single]]) {
        if (held.isEmpty || held.any((i) => own[i] == null)) continue;
        final keep = rest.difference(held.toSet());
        final free = math.min(now, large) - gaps - math.max(sum(own, keep), sum(ownLarge, keep)) - frames(grow);
        final wants = held.fold(0.0, (a, i) => a + own[i]!.ceilToDouble());
        if (free < wants) continue;
        final room = math.max(free - sum(leastLarge, grow) + frames(grow), wants);
        most = {
          for (final i in held) i: math.max(own[i]!.ceilToDouble(), (room * own[i]!.ceilToDouble() / wants).floorToDouble()),
        };
        break;
      }
    }
    // A word keeps its width still where there is room for it beside them.
    final gives = most != null
        ? const <int>{}
        : {...phrases, if (!kept(rest.difference(phrases.toSet()), {...phrases, ...grow})) ...single};
    if (gives.isEmpty && grow.length == 1) {
      return (kinds: giving(gives), flex: {grow.single: 1}, most: most ?? const {}, why: null);
    }
    final widths = _byItself(() => settled(mine));
    if (gives.isEmpty && grow.every((i) => _basisZero(items[i] as Node))) {
      final parts = {for (final i in grow) i: factor(i, 'flex-grow', 0)};
      final whole = _rationalFlexWeights([for (final e in parts.entries) (items[e.key] as Node, e.value)]);
      final one = widths == null ? null : widths[grow.first] / parts[grow.first]!;
      if (whole != null && (one == null || grow.every((i) => (widths![i] - one * parts[i]!).abs() < 1))) {
        return (kinds: giving(gives), flex: {for (final i in grow) i: whole[items[i]]!}, most: most ?? const {}, why: null);
      }
    }
    if (widths == null) return no('unknown-item-width');
    return (kinds: giving(gives), flex: weights({...grow, ...gives}, widths), most: most ?? const {}, why: null);
  }

  /// Whether the [items] of the line [n], words and marks that stand side by
  /// side in the window the page was read in, are to go on a second line where
  /// text is larger or the window narrower ([LongestWordRule.gives]). A line
  /// of a given depth has no room for a second.
  bool _wrapsLarger(Node n, List<Kid> items, double gap, {required bool tightH}) {
    if (_policy.longestWord != LongestWordRule.gives || tightH || items.length < 2 || _slotHoldsLeast(n)) return false;
    if (!(_bb(n, 'height', horizontal: false)?.isAuto ?? true)) return false;
    if (Emitter._textOf(n).trim().isEmpty) return false;
    bool stands(Kid k) =>
        k is! Node ||
        ((_num(k['flex-grow']) ?? 0) == 0 && k['margin-left'] != 'auto' && k['margin-right'] != 'auto' && !_cutsToFit(k));
    if (!items.every((k) => stands(k) && (_oneWordEach(k) || (k is Node && _unbreakable(k))))) return false;
    final room = _asRead(() => _lineRoom(n, own: true, clampZero: true, shrunk: true));
    if (room == null || room.isInfinite) return false;
    final own = [for (final k in items) _asksFor(k, n)];
    return !own.contains(null) && own.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w) <= room;
  }

  /// Whether [n] stands in a cell of a table, whose columns ask it how wide it
  /// is.
  static bool _inTableCell(Node n) {
    for (Node? c = n; c != null; c = c.parent) {
      if ((c['width'] ?? 'auto') != 'auto') return false;
      if (c['display'] == 'table-cell' || c.tag == 'td' || c.tag == 'th') return true;
    }
    return false;
  }

  /// Whether every run of text in [k] is one word.
  static bool _oneWordEach(Kid k) => k is Run
      ? !k.text.trim().contains(RegExp(r'\s'))
      : (k as Node).kids.every(_oneWordEach);

  /// The widths items of the [base] ones come to in [room]: what is left over
  /// goes by the factors of [grow], what is missing comes off by those of
  /// [shrink] and the size, and none is under its [least] (css-flexbox-1 9.7).
  static List<double> _settledWidths(
    List<double> base,
    List<double> least,
    double room, {
    required List<double> grow,
    required List<double> shrink,
  }) {
    final to = [for (final (i, w) in base.indexed) math.max(w, least[i])];
    final grows = to.fold(0.0, (a, w) => a + w) < room;
    final factor = [for (final (i, w) in base.indexed) grows ? grow[i] : shrink[i] * w];
    final open = {
      for (var i = 0; i < base.length; i++)
        if (factor[i] > 0 && (!grows || base[i] >= least[i])) i,
    };
    while (open.isNotEmpty) {
      var free = room, parts = 0.0;
      for (var i = 0; i < base.length; i++) {
        free -= open.contains(i) ? base[i] : to[i];
        if (open.contains(i)) parts += factor[i];
      }
      if (grows && parts < 1) free *= parts;
      final short = <int>{};
      for (final i in open) {
        to[i] = base[i] + free * factor[i] / parts;
        if (to[i] < least[i]) {
          to[i] = least[i];
          short.add(i);
        }
      }
      if (short.isEmpty) break;
      open.removeAll(short);
    }
    return to;
  }

  /// Whether the line [n] is laid out in a width that ends somewhere, which a
  /// `Flexible` in it has to have.
  bool _widthEnds(Node n) {
    for (var c = n; ;) {
      for (final p in const ['width', 'max-width']) {
        if (_bb(c, p, horizontal: true)?.isPx ?? false) return true;
      }
      if (_naturalSlotNodes.contains(c)) return false;
      if (_boundedFlexSlotNodes.contains(c) || _slackSlotNodes.contains(c) || _plainExpandedNodes.contains(c)) return true;
      final p = c.parent;
      if (p == null) return true;
      if (_isAbs(c)) return (c['left'] ?? 'auto') != 'auto' && (c['right'] ?? 'auto') != 'auto';
      if (const {'auto', 'scroll'}.contains(p['overflow-x'])) return false;
      // A cell is laid out in the width its line, grid or table settles on.
      if (_isFlexBox(p) && !_columnFlex(p) && (p['flex-wrap'] ?? 'nowrap') == 'nowrap') return true;
      if (_display(p).contains('grid') || _display(p).startsWith('table')) return true;
      c = p;
    }
  }

  /// The width [k] asks for on the [line], with its margins, in its own font:
  /// [_widestItem], and the most a grid, a long text or a box of many items may
  /// ask for. Null for what no text tells the width of.
  double? _asksFor(Kid k, Node line, [int depth = 0]) {
    final known = _widestItem(k, line, own: true);
    if (known != null || k is! Node || depth > 8) return known;
    final w = _bb(k, 'width', horizontal: true), d = _display(k);
    // As wide as a box that is as wide as what is in it (css-sizing-3 5.2.1).
    if (w != null && !w.isAuto && !(depth > 0 && _fillsWidth(k))) return null;
    if (_pictureTags.contains(k.tag) || _formTags.contains(k.tag) || _embedTags.contains(k.tag) || d.startsWith('table')) {
      return null;
    }
    final kids = _lineItems(k);
    final wide = [for (final c in kids) _asksFor(c, k, depth + 1)];
    if (wide.contains(null)) return null;
    final gaps = _gap(k['column-gap']);
    double? inside;
    if (d.contains('grid')) {
      final gtc = (k['grid-template-columns'] ?? 'none').trim();
      final tracks = gtc == 'none'
          ? const [(kind: 'auto', val: 0.0, minZero: false)]
          : _Grid._plainGridTracks(gtc, allowSingle: true);
      const placed = ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end'];
      if (tracks == null || kids.any((c) => c is! Node || placed.any((p) => (c[p] ?? 'auto') != 'auto'))) return null;
      if ((k['grid-auto-flow'] ?? 'row').startsWith('column')) return null;
      final columns = List.filled(tracks.length, 0.0);
      for (final (i, w) in wide.indexed) {
        final at = i % tracks.length;
        columns[at] = math.max(columns[at], w!);
      }
      // One share is as wide as the widest cell makes any (css-grid-1 11.7.1).
      var share = 0.0;
      for (final (i, t) in tracks.indexed) {
        if (t.kind == 'fr') share = math.max(share, columns[i] / math.max(1.0, t.val));
      }
      inside = gaps * (tracks.length - 1);
      for (final (i, t) in tracks.indexed) {
        inside = inside! + (t.kind == 'px' ? t.val : t.kind == 'fr' ? t.val * share : columns[i]);
      }
    } else if (_isFlexBox(k) && !_columnFlex(k)) {
      inside = wide.nonNulls.fold<double>(gaps * math.max(0, kids.length - 1), (a, w) => a + w);
    } else if (!_isFlexBox(k) && kids.every(_inlineLike)) {
      inside = wide.nonNulls.fold<double>(0, (a, w) => a + w);
    } else {
      inside = wide.nonNulls.fold<double>(0, math.max);
    }
    final most = _bb(k, 'max-width', horizontal: true), least = _bb(k, 'min-width', horizontal: true);
    var all = inside! + (_padding(k) + _border(k)).h;
    if (most != null && most.isPx) all = math.min(all, most.px);
    if (least != null && least.isPx) all = math.max(all, least.px);
    return all + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
  }

  /// Whether [k] on the [line] asks for its whole width also at its least, as a
  /// box of a stated size and a single word do: what is as wide as the least
  /// its content asks for has room for it.
  bool _asksWhole(Kid k, Node line) {
    bool word(String s) => !s.trim().contains(RegExp(r'\s'));
    if (k is Run) return word(k.text) && _contentRigid(k, line, asItem: true);
    final kn = k as Node;
    if (_bb(kn, 'width', horizontal: true) case final w? when w.isPx) return true;
    if (kn.tag == 'svg') return _svgAttrSize(kn, attrsOnly: true).$1 != null;
    bool words(Node c) => _inFlow(c).every((e) => e is Run ? word(e.text) : words(e as Node));
    return words(kn) && _contentRigid(kn, line, asItem: true);
  }

  /// Whether the slot [n] stands in is never narrower than the least width its
  /// content asks for: it is in a cell of a `FlexLine` or of `Tracks` whose
  /// least is its content's (css-flexbox-1 4.5, css-grid-1 6.6), with nothing
  /// between them that states a width. A stock `Row` in such a slot, of items
  /// that ask for all they are as wide as, asks as much for each that gives way
  /// ([_leastSlots]).
  /// [asked]: the px it is asked for inside [n], where they are known, which a
  /// greatest width may well leave it.
  bool _slotHoldsLeast(Node n, {double asked = double.infinity}) {
    for (var c = n; ;) {
      final p = c.parent;
      if (p == null || _isAbs(c) || _isScrollContainer(c)) return false;
      asked += (_padding(c) + _border(c)).h;
      for (final (prop, none) in const [('width', 'auto'), ('min-width', 'auto'), ('max-width', 'none')]) {
        if ((c[prop] ?? none) == none || (prop == 'width' && _fillsWidth(c))) continue;
        final most = prop == 'max-width' ? _bb(c, prop, horizontal: true) : null;
        if (most == null || !most.isPx || most.px < asked) return false;
      }
      asked += _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
      if (_leastSlots[c] ?? false) return true;
      if (_slackSlotNodes.contains(c) || _boundedFlexSlotNodes.contains(c) || _plainExpandedNodes.contains(c)) return false;
      final d = _display(p);
      if (_isFlexBox(p) && !_columnFlex(p)) return !_plainRowNodes.contains(p) && !_leastZero(c, row: true);
      if (d.contains('grid')) return !_plainGridNodes.contains(p) && _heldToMinContent(c);
      if (!_isFlexBox(p) && !const {'block', 'flow-root', 'list-item'}.contains(d)) return false;
      c = p;
    }
  }

  /// Whether [items] are three or more of one kind, as the entries of a list.
  static bool _oneList(List<Kid> items) {
    if (items.length < 3) return false;
    final first = items.first;
    return first is Node &&
        first.attrs['class'] != null &&
        items.every((k) => k is Node && k.tag == first.tag && k.attrs['class'] == first.attrs['class']);
  }

  /// The shares of an item cut at its edge, [keep], and of the widest other of
  /// [able] in the room [free] of all of those, too narrow for the [own] widths
  /// they ask for: the other its own, and the cut one what that leaves, as it
  /// has on the line. Null where the item is not one that is cut.
  Map<int, int>? _shareWithCut(List<Kid> items, List<int> able, List<double?> own, int keep, double free) {
    final cut = items[keep];
    if (cut is! Node || !_leastZero(cut, row: true)) return null;
    int? other;
    for (final i in able) {
      if (i != keep && (other == null || own[i]! > own[other]!)) other = i;
    }
    if (other == null) return null;
    var room = free;
    for (final i in able) {
      if (i != keep && i != other) room -= own[i]!;
    }
    final left = math.min(own[keep]!, room - own[other]! - 1);
    if (left <= 0) return null;
    final shares = _flexShares([left, own[other]!], room);
    return shares == null ? null : {keep: shares[0], other: shares[1]};
  }

  /// Whether [n] scrolls sideways in some bands and lays out down the page in
  /// others.
  bool _scrollsElsewhere(Node n) {
    final all = _everyStyle(n);
    return all.any((s) => const {'auto', 'scroll'}.contains(s['overflow-x'])) &&
        all.any((s) => !const {'auto', 'scroll'}.contains(s['overflow-x'] ?? 'visible')) &&
        all.any((s) => (s['flex-direction'] ?? 'row').startsWith('column')) &&
        all.any((s) => (s['flex-direction'] ?? 'row').startsWith('row'));
  }

  /// Whether [items] fit side by side on the line [n], each in the font it is
  /// set in.
  bool _fitsInOwnFont(Node n, List<Kid> items, double gap) {
    final room = _lineRoom(n, own: true);
    if (room == null || room.isInfinite) return false;
    final own = [for (final k in items) _widestItem(k, n, own: true)];
    return !own.contains(null) && own.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w) <= room;
  }

  /// Whether what a font wider than its own does to the line [n] may be left to
  /// [_slack], which shares what it is short of less evenly than CSS does: not
  /// where a column centres the line or a state lays its items out anew, nor
  /// where a word may break anywhere.
  bool _keepsOwnFont(Node n, List<Kid> items) {
    final p = n.parent;
    if (p != null && _columnFlex(p)) {
      final self = _bare(n['align-self']);
      final across = self == null || self == 'auto' ? _bare(p['align-items']) : self;
      if (!const {null, 'normal', 'stretch'}.contains(across)) return false;
    }
    bool broken(Node k) =>
        const {'break-word', 'anywhere'}.contains(k['overflow-wrap'] ?? k.text?['overflow-wrap']) ||
        (k['word-break'] ?? k.text?['word-break']) == 'break-all' ||
        k.elementKids.any(broken);
    bool painted(String p) =>
        const {'color', 'cursor', 'opacity', 'box-shadow', 'text-decoration-line'}.contains(p) ||
        p.startsWith('outline') ||
        p.startsWith('background') ||
        (p.startsWith('border') && p.endsWith('color'));
    return !broken(n) &&
        !items.any(
          (k) =>
              k is Node &&
              (k.hasRepeat || k.slotExpr != null || k.states.values.any((d) => !d.style.keys.every(painted))),
        );
  }

  /// Where the items of a stretched line all rest ([_Grid._restsAt]) where it
  /// is deeper than they are; null where one shows its depth.
  String? _itemsRestAt(List<Kid> items) {
    final at = _rowRestsAt([
      for (final k in items)
        if (k is Node) (k, 'CrossAxisAlignment.stretch'),
    ]);
    return at == null || (at != 'CrossAxisAlignment.start' && items.any((k) => k is Run)) ? null : at;
  }

  /// Whether a `Row` of the [slack] shares of [items] is asked for a width and
  /// answers with more than they take: each share is as wide there as the most
  /// any asks for (RenderFlex's intrinsic width). Taken to be so where a width
  /// is not known.
  bool _sharesMeasureWide(Node n, List<Kid> items, Map<int, int> slack, double gap, {required bool knownW}) {
    double? wide(double? Function(int i) of) {
      final own = {for (final i in slack.keys) i: of(i)};
      if (own.values.contains(null)) return null;
      final each = slack.entries.fold(0.0, (a, e) => math.max(a, own[e.key]! / e.value));
      return each * slack.values.fold(0, (a, w) => a + w);
    }

    final room = _lineRoom(n, own: true);
    final own = {for (final i in slack.keys) i: _widestItem(items[i], n, own: true)};
    if (!knownW && _hasMaxIntrinsicAncestor(n)) {
      final most = wide((i) => own[i]);
      if (most == null) return true;
      final takes = own.values.fold(0.0, (a, w) => a + w!);
      // A line that takes all its room is given no more.
      if (most > takes + 2 && (room == null || takes + gap * (items.length - 1) + 2 < room)) return true;
    }
    // A grid's one column is no narrower than the least its items take, and so
    // than the least the line answers with (css-grid-1 11.5).
    if (!_inAutoColumn(n)) return false;
    final least = wide((i) => math.min(_leastItem(items[i], n), own[i] ?? double.infinity));
    if (room == null || least == null) return true;
    return least + gap * (items.length - 1) > room;
  }

  /// Whether [n] is laid out in the one column of a grid that states none.
  bool _inAutoColumn(Node n) {
    for (Node? c = n; c != null; c = c.parent) {
      final p = c.parent;
      if (p == null || _isAbs(c) || (_bb(c, 'width', horizontal: true)?.isPx ?? false)) return false;
      if (_display(p) == 'grid' && (p['grid-template-columns'] ?? 'none').trim() == 'none') return true;
    }
    return false;
  }

  /// The room [items] leave each of those that give way ([_slack]) or shrink.
  List<({double any, double own})?> _roomsBeside(Node n, List<Kid> items, Map<int, int> slack, double gap) {
    final any = _roomsIn(n, items, slack, gap), own = _roomsIn(n, items, slack, gap, own: true);
    // Beside larger text there is less, which may be nothing.
    final large = _larger(() => _roomsIn(n, items, slack, gap, own: true));
    return [
      for (final (i, room) in any.indexed)
        room == null || own[i] == null ? null : (any: math.min(room, large.elementAtOrNull(i) ?? 0.0), own: own[i]!),
    ];
  }

  List<double?> _roomsIn(Node n, List<Kid> items, Map<int, int> slack, double gap, {bool own = false}) {
    final room = _lineRoom(n, own: own, clampZero: true);
    if (room == null || room.isInfinite) return const [];
    final wide = [for (final k in items) _widestItem(k, n, own: own)];
    final shares = slack.values.fold(0, (a, w) => a + w);
    double? beside(bool Function(int) keeps) {
      var left = room - gap * (items.length - 1);
      for (final (i, w) in wide.indexed) {
        if (!keeps(i)) continue;
        if (w == null) return null;
        left -= w;
      }
      return math.max(0.0, left);
    }

    return [
      for (var i = 0; i < items.length; i++)
        switch (beside((j) => slack.length > 1 ? !slack.containsKey(j) : j != i)) {
          final left? when slack.length > 1 => slack.containsKey(i) ? left * slack[i]! / shares : null,
          final left => left,
        },
    ];
  }

  /// Where a line with one auto margin parts: the index of the first item
  /// after it. All the room the items leave goes to that margin
  /// (css-flexbox-1 8.1), so the side that shrinks takes it as an `Expanded`.
  int? _autoSplit(List<Kid> items, String align) {
    if (!const {
      'CrossAxisAlignment.start',
      'CrossAxisAlignment.center',
      'CrossAxisAlignment.end',
    }.contains(align)) {
      return null;
    }
    int? at;
    for (final (i, k) in items.indexed) {
      if (k is! Node) continue;
      for (final right in const [false, true]) {
        if (k[right ? 'margin-right' : 'margin-left'] != 'auto') continue;
        if (at != null || _pxOf(k, right ? 'margin-left' : 'margin-right') != 0) return null;
        at = right ? i + 1 : i;
      }
    }
    return at == null || at == 0 || at == items.length ? null : at;
  }

  /// [children], one for each of [items], with the side of the auto margin
  /// ([_autoSplit]) whose item [gives] way in one `Expanded`.
  void _expandAutoSide(
    Node n,
    List<Kid> items,
    int gives,
    List<X> children,
    int split, {
    required String align,
    required double gap,
    X? gapX,
  }) {
    final before = gives < split;
    final from = before ? 0 : split, to = before ? split : children.length;
    X side;
    if (to - from == 1) {
      side = children[from];
      if (side is Call && side.name == 'Flexible') side = side.named['child']!;
      if (!before || !_fillsAsText(items[from], n)) {
        side = Call(
          'Align',
          named: {
            'alignment': Lit(before ? 'Alignment.centerLeft' : 'Alignment.centerRight'),
            'heightFactor': const Lit('1'),
            'child': side,
          },
        );
      }
    } else {
      side = Call(
        'Row',
        named: {
          'mainAxisAlignment': before ? null : const Lit('MainAxisAlignment.end'),
          'crossAxisAlignment': align == 'CrossAxisAlignment.center' ? null : Lit(align),
          'spacing': gapX ?? (gap == 0 ? null : nx(gap)),
          'children': ListX(children.sublist(from, to)),
        },
      );
    }
    children.replaceRange(from, to, [
      Call('Expanded', named: {'child': side}),
    ]);
  }

  /// Whether the items of [n], stretched to its depth, look as they do at
  /// their own: text set from the top of boxes that draw nothing, or the one
  /// item of a line no deeper than it.
  bool _stretchUnseen(Node n, List<Kid> items, List<bool> stated, {required bool tightH}) {
    final high = _bb(n, 'height', horizontal: false);
    if (high != null && !high.isAuto) return false;
    final nodes = items.whereType<Node>();
    if (_ratioAtContent(n, items, row: true, stretch: false) || nodes.any(_ratioLineIn)) return false;
    // A column with room to give out does so in the depth of the line.
    bool parts(Node k) => (_num(k['flex-grow']) ?? 0) > 0 || k['margin-top'] == 'auto' || k['margin-bottom'] == 'auto';
    if (nodes.any((k) => _columnFlex(k) && _inFlow(k).whereType<Node>().any(parts))) return false;
    if (items.length == 1) {
      return !tightH &&
          (parseLen(_laid(n, 'min-height'))?.isAuto ?? true) &&
          (_contentTall(n, flex: true) || _alignedItem(n));
    }
    for (final (i, k) in items.indexed) {
      if (k is Run || stated[i]) continue;
      final kn = k as Node;
      final h = _bb(kn, 'height', horizontal: false);
      if (!(h == null || h.isAuto) ||
          !_drawsOnlyText(kn, recolored: true) ||
          !const {'block', 'inline', 'inline-block'}.contains(_display(kn)) ||
          (_absAt[kn]?.isNotEmpty ?? false) ||
          _clips(kn)) {
        return false;
      }
    }
    return true;
  }

  /// Whether [n], a column with room to give out in it (an item that grows, or
  /// an auto margin), is as deep as its content and then stretched to its line
  /// or grid row, which is no shallower: an `IntrinsicHeight` round a `Column`
  /// with a `Spacer` or an `Expanded` answers the first and takes the second
  /// (css-flexbox-1 9.4, 9.8). Not where `IntrinsicHeight` cannot measure what
  /// is in it.
  bool _stretchedToRow(Node n, List<Kid> kids) {
    if (!_stretchedFlow(n, flex: true) || !(parseLen(_laid(n, 'min-height'))?.isAuto ?? true)) return false;
    var grows = 0;
    var autos = false;
    for (final k in kids) {
      if (k is! Node) continue;
      if ((_num(k['flex-grow']) ?? 0) > 0) grows++;
      if (k['margin-top'] == 'auto' || k['margin-bottom'] == 'auto') autos = true;
    }
    if (grows > 1 || (grows == 0 && !autos)) return false;
    return !_Grid._hasStickyOrScroll(n) && !_hasNarrowConstrainedText(n);
  }

  /// Whether [column] answers an `IntrinsicHeight` with the depth it is laid
  /// out at: it builds nothing by its constraints, which cannot answer, and has
  /// no box of a stated width, which asks its child at the width it is asked
  /// at itself, over a child as deep as its width makes it.
  static bool _answersItsDepth(X column) {
    var ok = true;
    final seen = <(X, bool)>{};
    void walk(X x, bool narrowed) {
      if (!ok || !seen.add((x, narrowed))) return;
      if (x is Ref) return walk(x.body, narrowed);
      var inside = narrowed;
      if (x is Call) {
        final width = x.named['width']?.render(true), most = x.named['constraints']?.render(true);
        const byWidth = {'AspectRatio', 'RatioBox', 'Text', 'Text.rich', 'InlineFlow', 'Wrap'};
        if (x.name == 'LayoutBuilder' || (narrowed && byWidth.contains(x.name))) {
          ok = false;
          return;
        }
        if (const {'SizedBox', 'Container', 'ConstrainedBox'}.contains(x.name)) {
          inside = x.named['height'] == null &&
              (narrowed ||
                  (width != null && !width.contains('double.infinity')) ||
                  (most != null && (most.contains('maxWidth') || most.contains('tightFor'))));
        }
      }
      x.visitChildren((c) => walk(c, inside));
    }

    walk(column, false);
    return ok;
  }

  /// Whether [k] holds runs of text alone, in a box that draws nothing and
  /// answers no pointer; or, [recolored], answers it with the text's color.
  bool _drawsOnlyText(Node k, {bool recolored = false}) =>
      k.elementKids.isEmpty &&
      !const {'button', 'label', 'summary'}.contains(k.tag) &&
      _unseenBox(k, recolored: recolored);

  /// Whether the box [k] itself draws nothing, whatever is in it; or,
  /// [recolored], a state changes the color of its text alone.
  bool _unseenBox(Node k, {bool recolored = false}) =>
      !_pictureTags.contains(k.tag) &&
      !_formTags.contains(k.tag) &&
      !_embedTags.contains(k.tag) &&
      (k.states.isEmpty ||
          (recolored &&
              k.states.values.every(
                (d) => d.style.keys.every((p) => p == 'color' || p == 'cursor' || p.startsWith('text-decoration')),
              ))) &&
      (k['background-color'] ?? 'rgba(0, 0, 0, 0)') == 'rgba(0, 0, 0, 0)' &&
      (k['background-image'] ?? 'none') == 'none' &&
      (k['backdrop-filter'] ?? 'none') == 'none' &&
      (k['outline-style'] ?? 'none') == 'none' &&
      _border(k).isZero &&
      !_drawsShadow(k['box-shadow'], inset: false) &&
      !_drawsShadow(k['box-shadow'], inset: true);

  /// Whether [k], text set from its start edge in a box that draws nothing
  /// and answers no pointer, looks the same in a wider box.
  bool _fillsAsText(Kid k, Node line) {
    final host = k is Node ? k : line;
    final t = host.text ?? _inheritedText(host);
    if (!const {null, 'start', 'left', '-webkit-auto'}.contains(t['text-align'] ?? host['text-align']) || _rtl(host)) {
      return false;
    }
    return k is! Node ||
        (k.tag != 'a' && !_isFlexBox(k) && !_display(k).contains('grid') && _drawsOnlyText(k));
  }

  /// Short fixed/icon/badge/label flex items that take their natural width in a
  /// Row without needing `Flexible` shrinking.
  bool _shortRigid(Node k) {
    final w = _bb(k, 'width', horizontal: true);
    if (w != null && w.isPx) return true;
    if (k.tag == 'svg' || k.tag == 'img' || k.tag == 'icon') return true;
    if (_unbreakable(k) || _verticalLineWidth(k) != null) return true;
    if (_minDescendantFixedW(k) > 180) return false;
    final txt = Emitter._textOf(k).trim();
    if (txt.isEmpty && k.elementKids.length <= 2) return true;
    final fs = px((k.text ?? _inheritedText(k))['font-size']) ?? 14;
    if (txt.length <= 20 && txt.length * fs * 0.62 <= 180 && k.elementKids.length <= 2) return true;
    return false;
  }

  /// The one of [kids] that is as wide as the whole line [n], and so has what
  /// the others leave, which all keep their width; null where there is none.
  Node? _wholeOfLine(Node n, List<Kid> kids) {
    final wide = [
      for (final k in kids)
        if (k is Node && _isFullWidthShare(k)) k,
    ];
    if (wide.length != 1) return null;
    final k = wide.single;
    final least = parseLen(k['min-width']);
    if (k.hasRepeat ||
        k.hasSlot ||
        k.slotExpr != null ||
        _pictureTags.contains(k.tag) ||
        _embedTags.contains(k.tag) ||
        (k['max-width'] ?? 'none') != 'none' ||
        (k['max-height'] ?? 'none') != 'none' ||
        !(least == null || least.isAuto || least.isZero) ||
        !(parseLen(k['flex-basis'])?.isAuto ?? true) ||
        !_borderBox(k) && !(_padding(k) + _border(k)).isZero ||
        _pxOf(k, 'margin-left') != 0 ||
        _pxOf(k, 'margin-right') != 0 ||
        (kids.length > 1 && (_num(k['flex-shrink']) ?? 1) < 1)) {
      return null;
    }
    // The others give nothing up beside it: no text among them wraps.
    final rest = [
      for (final o in kids)
        if (!identical(o, k)) o,
    ];
    return rest.every((o) => !(o is Node && (_num(o['flex-grow']) ?? 0) > 0) && _keepsWidth(o, n)) ? k : null;
  }

  /// The share each of [kids] has of the line, where they are parts of the
  /// whole of it and nothing in them holds one open past its own.
  Map<Node, double> _partsOfLine(List<Kid> kids) {
    final parts = <Node, double>{};
    for (final k in kids) {
      if (k is! Node || k.hasRepeat || k.hasSlot || k.slotExpr != null || _pictureTags.contains(k.tag)) return const {};
      final w = _bb(k, 'width', horizontal: true);
      if (w == null || w.keyword != null || w.share == null || w.px != 0 || w.viewport || w.dart != null) return const {};
      if (w.share! <= 0 ||
          (_num(k['flex-grow']) ?? 0) != 0 ||
          !(parseLen(k['flex-basis'])?.isAuto ?? true) ||
          (k['min-width'] ?? 'auto') != 'auto' ||
          (k['max-width'] ?? 'none') != 'none' ||
          // Stretched, it is not as high as the line.
          (k['max-height'] ?? 'none') != 'none' ||
          !(_padding(k) + _border(k)).isZero ||
          _pxOf(k, 'margin-left') != 0 ||
          _pxOf(k, 'margin-right') != 0 ||
          _inFlow(k).any((c) => c is Node || (c as Run).text.trim().isNotEmpty)) {
        return const {};
      }
      parts[k] = w.share!;
    }
    final all = parts.values.fold(0.0, (a, s) => a + s);
    return parts.length > 1 && (all - 1).abs() < 1e-6 && _rationalFlexWeights([for (final e in parts.entries) (e.key, e.value)]) != null
        ? parts
        : const {};
  }

  /// Why [k] can be no plain child of a Row or a Column, read off its
  /// declarations; null where it can.
  String? _itemApart(
    Node k, {
    bool allowAutoH = false,
    bool allowUniformZ = false,
    bool allowWidthShare = false,
    bool allowWholeWidth = false,
    double allowNegLeft = 0,
    double? allowCrossNegRoomH,
    String? allowCrossNegSide,
    bool allowWholeHeight = false,
    bool allowLift = false,
    bool allowOverlap = false,
    bool allowHeightShare = false,
  }) {
    if (_inClosedDetails(k)) return 'closed-details';
    if (_compressible(k) && !allowWholeWidth) return 'percentage-picture';
    if (k['position'] == 'sticky') return 'sticky-item';
    if (!allowUniformZ && _isPositioned(k) && _z(k) != 0) return 'stacked-item';
    if (k['order'] != null && k['order'] != '0') return 'ordered-item';
    if (k['aspect-ratio'] != null && k['aspect-ratio'] != 'auto') {
      final aw = _bb(k, 'width', horizontal: true), ah = _bb(k, 'height', horizontal: false);
      final fixedRatioBox = !options.referenceOnly && ((aw != null && aw.isFixed) || (ah != null && ah.isFixed));
      if (!fixedRatioBox) return 'ratio-item';
    }
    for (final s in const ['left', 'top', 'right', 'bottom']) {
      final m = k['margin-$s'];
      if (m == null) continue;
      final l = parseLen(m);
      if (allowAutoH && (s == 'left' || s == 'right') && (l?.isAuto ?? false)) continue;
      if (s == 'left' && l != null && l.isPx && l.px < 0 && -l.px <= allowNegLeft) continue;
      if (allowCrossNegRoomH != null && s == allowCrossNegSide && l != null && l.isPx && l.px < 0) {
        final kh = _bb(k, 'height', horizontal: false);
        final otherSide = s == 'top' ? 'bottom' : 'top';
        final otherPx = parseLen(k['margin-$otherSide'])?.px ?? 0;
        if (otherPx >= 0 && kh != null && kh.isPx && kh.px + otherPx <= allowCrossNegRoomH) continue;
      }
      if (allowLift && s == 'top' && l != null && l.isPx) continue;
      if (allowOverlap && (s == 'left' || s == 'right')) continue;
      if (l == null || !l.isPx || l.px < 0) return 'auto-or-negative-margin';
    }
    final self = _bare(k['align-self']);
    if (_isSafe(k['align-self']) ||
        (self != null &&
            !const {'auto', 'normal', 'stretch', 'flex-start', 'start', 'center', 'flex-end', 'end'}.contains(self))) {
      return 'unsupported-alignment';
    }
    for (final p in const ['width', 'min-width', 'max-width', 'height', 'min-height', 'max-height']) {
      final l = _bb(k, p, horizontal: p.endsWith('width'));
      if (l == null || l.isAuto || l.keyword == 'none') continue;
      if (!options.referenceOnly && p == 'max-width' && l.share == 1 && l.px == 0 && !l.viewport) continue;
      if (!options.referenceOnly &&
          p == 'width' &&
          (l.keyword == 'fit-content' || l.keyword == 'max-content') &&
          (_num(k['flex-grow']) ?? 0) == 0) {
        continue;
      }
      // No narrower than its content, which a `Row` or a `Wrap` gives it.
      if (!options.referenceOnly && p == 'min-width' && _leastItsContent(k)) continue;
      if (allowWholeWidth && p == 'width') continue;
      if (allowWholeHeight && p == 'height' && _isFullHeightShare(k)) continue;
      if (allowWidthShare && p == 'width' && l.keyword == null && l.share != null && l.px == 0 && !l.viewport) continue;
      if (allowHeightShare && p == 'height' && l.keyword == null && l.share != null && !l.viewport) continue;
      if (!l.isFixed) return 'percentage-or-keyword-size';
    }
    if (_hasControlLine(k) || _formTags.contains(k.tag) || _embedTags.contains(k.tag)) {
      final w = _bb(k, 'width', horizontal: true), h = _bb(k, 'height', horizontal: false);
      final wide = w != null && (w.isFixed || (allowWidthShare && _isFullWidthShare(k)));
      if (!wide || h == null || !h.isFixed) return 'unsized-control';
    }
    return null;
  }

  /// Whether [k], an item that does not grow and states no other width, is held
  /// open to what is in it (`min-width: fit-content` or `max-content`,
  /// css-sizing-3 5.1): it gives up nothing on a short line.
  bool _leastItsContent(Node k) =>
      const {'fit-content', '-webkit-fit-content', 'max-content'}.contains(parseLen(k['min-width'])?.keyword) &&
      (_num(k['flex-grow']) ?? 0) == 0 &&
      (_bb(k, 'width', horizontal: true)?.isAuto ?? true) &&
      (k['max-width'] ?? 'none') == 'none';

  /// How [k] takes the room along its line ([_Along]), from its
  /// declarations; null with the reason where it is none of the three.
  /// [squeezed]: whether the line may be shorter than its items.
  (_Along?, String?) _flexAlong(Node k, {required bool row, required bool squeezed}) {
    final grow = _num(k['flex-grow']) ?? 0, shrink = _num(k['flex-shrink']) ?? 1;
    final sz = row ? 'width' : 'height';
    final minMain = _bb(k, 'min-$sz', horizontal: row), maxMain = parseLen(k['max-$sz']);
    if (grow > 0) {
      if (grow != grow.roundToDouble() && (options.referenceOnly || _rationalFlexWeights([(k, grow)]) == null)) {
        return (null, 'fractional-grow');
      }
      if (maxMain != null && maxMain.keyword != 'none') return (null, 'grow-with-greatest-size');
      final rawMinMain = parseLen(k['min-$sz']);
      final okGrowMin = rawMinMain == null ||
          rawMinMain.isAuto ||
          rawMinMain.isZero ||
          (!options.referenceOnly && rawMinMain.isPx && rawMinMain.px <= 40);
      if (minMain != null && !minMain.isAuto && !minMain.isZero && !okGrowMin) {
        return (null, 'grow-with-least-size');
      }
      // Its content would hold it open past its share (4.5).
      if (options.referenceOnly && !_leastZero(k, row: row)) return (null, 'grow-content-floor');
      // CSS Flexbox §4.5: a replaced picture (`img`, `video`, `canvas`, `svg`)
      // with `flex: 1` and `min-width: auto` (no `min-width: 0` or clip) has a
      // hard transferred/intrinsic minimum main size (e.g. `height: 140px` +
      // 1:1 photo -> 140px min-width); Flutter `Expanded` would squeeze it.
      if (!options.referenceOnly && row && _pictureTags.contains(k.tag) && !_leastZero(k, row: row)) {
        return (null, 'grow-content-floor');
      }
      // From an auto basis it may only shrink where its factor lets it.
      if (!_basisZero(k) && shrink == 0) return (null, 'grow-without-shrink');
      return (_Along.grows, null);
    }
    final basis = parseLen(k['flex-basis']);
    if (basis != null && !basis.isAuto) return (null, 'stated-basis');
    if (shrink == 0 || !squeezed) return (_Along.rigid, null);
    final main = _bb(k, sz, horizontal: row);
    // A least size at its size, a picture of a stated size: nothing to give.
    if (main != null && main.isPx && minMain != null && minMain.isPx && minMain.px >= main.px) {
      return (_Along.rigid, null);
    }
    if (main != null && main.isFixed && _pictureTags.contains(k.tag)) return (_Along.rigid, null);
    if (!options.referenceOnly && row && k.tag == 'svg' && main == null && _svgAttrSize(k, attrsOnly: true).$1 != null) {
      return (_Along.rigid, null);
    }
    // CSS Flexbox §4.5: small fixed decorative boxes (`<= 48px`, empty),
    // non-clipping icon/emoji boxes (`<= 48px`), and non-clipping fixed-width
    // items whose content min-width + padding/border already meets their width
    // do not shrink in flex rows.
    if (!options.referenceOnly && row && main != null && main.isPx) {
      final rawTxt = Emitter._textOf(k).trim();
      if (main.px <= 48 && k.elementKids.isEmpty && rawTxt.isEmpty) {
        return (_Along.rigid, null);
      }
      if (!_leastZero(k, row: true)) {
        final padBorH = (_padding(k) + _border(k)).h;
        if (main.px <= 48 && !RegExp(r'\s').hasMatch(rawTxt) && rawTxt.runes.length <= 4 && k.elementKids.length <= 1) {
          return (_Along.rigid, null);
        }
        final contentMinW = _contentLeastWidth(k);
        if (contentMinW != null && contentMinW + padBorH >= main.px - 0.5) {
          return (_Along.rigid, null);
        }
      }
    }
    // Text that does not wrap is as narrow at its least as at its most,
    // unless it is a scroll container, which takes away its automatic least size (4.5).
    if (row && _unbreakable(k) && !_isScrollContainer(k)) return (_Along.rigid, null);
    if (!options.referenceOnly && row && _leastItsContent(k)) return (_Along.rigid, null);
    if (minMain != null && !minMain.isAuto && !minMain.isZero) return (null, 'shrink-with-least-size');
    // Its content would hold it open past what the line leaves it (4.5),
    // where a Flexible lets it narrow to nothing: alike where its least
    // content width is small enough for any line it is in to leave it.
    if (options.referenceOnly &&
        !_leastZero(k, row: row) &&
        !(row && (_leastWidth(k) ?? double.infinity) <= _shortLeast)) {
      return (null, _heldToContent);
    }
    return (_Along.shrinks, null);
  }

  /// Whether [k]'s least and greatest content widths are one: a stated
  /// width, a picture of a stated width, or text that does not wrap.
  bool _oneWidth(Node k) {
    final w = _bb(k, 'width', horizontal: true);
    if (w != null && w.isFixed) return true;
    if (k.tag == 'svg' && _svgAttrSize(k, attrsOnly: true).$1 != null) return true;
    return _unbreakable(k) && !_isScrollContainer(k);
  }

  /// Whether [n]'s width is set from above, whatever it holds, by its
  /// declarations and its ancestors' (CSS 2.1 10.3.3, css-flexbox-1 9.4,
  /// css-grid-1 11): a stated length, a block in a block flow, a stretched
  /// item of a column, a growing item of basis 0 and least size 0, a grid
  /// item stretched in px and `minmax(0, fr)` columns; through each, up to
  /// the page's root.
  bool _widthFromAbove(Node n, {bool forLayout = false}) {
    for (var c = n; ;) {
      final w = _bb(c, 'width', horizontal: true);
      if (w != null && w.isFixed) return true;
      if (w != null && !w.isAuto && w.share == null) return false;
      final p = c.parent;
      if (p == null) return true;
      if (_isAbs(c)) {
        if (forLayout &&
            (((c['left'] ?? 'auto') != 'auto' && (c['right'] ?? 'auto') != 'auto') ||
                (w != null && w.share != null && w.share! > 0))) {
          return true;
        }
        return false;
      }
      if (c['float'] == 'left' || c['float'] == 'right') return false;
      final d = _display(c);
      if ((d.startsWith('inline') || d.startsWith('table')) && (!forLayout || w == null || w.share == null)) {
        return false;
      }
      final pd = _display(p);
      if (const {'block', 'flow-root', 'list-item'}.contains(pd)) {
        if ((c['margin-left'] == 'auto' || c['margin-right'] == 'auto') &&
            (options.referenceOnly || !_centredMax(c))) {
          return false;
        }
      } else if (pd == 'flex' || pd == 'inline-flex') {
        if (_columnFlex(p)) {
          final self = _bare(c['align-self']);
          final own = self == null || self == 'auto' || self == 'normal' ? _bare(p['align-items']) : self;
          if (own != null && own != 'stretch' && own != 'normal' && (!forLayout || !_isFullWidthShare(c))) {
            return false;
          }
          if ((c['margin-left'] == 'auto' || c['margin-right'] == 'auto') &&
              (options.referenceOnly || !_centredMax(c))) {
            return false;
          }
          if ((p['flex-wrap'] ?? 'nowrap') != 'nowrap') return false;
        } else {
          final basis = parseLen(c['flex-basis']);
          final definiteShare = forLayout &&
              ((w != null && w.share != null && w.share! > 0) ||
                  (basis != null &&
                      (basis.isFixed || (basis.share ?? 0) > 0) &&
                      (_num(c['flex-shrink']) ?? 1) == 0));
          final growOk = (_num(c['flex-grow']) ?? 0) > 0 &&
              ((_basisZero(c) && _leastZero(c, row: true)) ||
                  (!options.referenceOnly && (_basisZero(c) || _leastZero(c, row: true))));
          if (!growOk && !definiteShare) return false;
        }
      } else if (pd == 'grid' || pd == 'inline-grid') {
        final gtc = (p['grid-template-columns'] ?? 'none').trim();
        final gridOk = _fixedColumns(gtc) ||
            (forLayout &&
                pd == 'grid' &&
                ((gtc == 'none' || gtc == 'auto') &&
                        ((p['grid-auto-flow'] ?? 'row').startsWith('row') || p['grid-auto-flow'] == 'dense') ||
                    _definiteLayoutColumns(gtc)));
        if (!gridOk) return false;
        final js = _bare(c['justify-self']) ?? _bare(p['justify-items']);
        if (js != null && js != 'stretch' && js != 'normal' && js != 'auto') return false;
      } else {
        return false;
      }
      c = p;
    }
  }

  /// Whether [template] gives every stretched grid item a definite width for
  /// layout (including `fr`, `minmax(..., fr)`, and `repeat(auto-fit/fill, ...)`).
  static bool _definiteLayoutColumns(String template) {
    if (template.isEmpty || template == 'none') return false;
    final tokens = <String>[];
    var depth = 0, start = 0;
    for (var i = 0; i <= template.length; i++) {
      final ch = i < template.length ? template[i] : ' ';
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch == ' ' && depth == 0) {
        if (i > start) tokens.add(template.substring(start, i));
        start = i + 1;
      }
    }
    final px = RegExp(r'^\d+(?:\.\d+)?px$');
    final fr = RegExp(r'^\d+(?:\.\d+)?fr$');
    final mmFr = RegExp(r'^minmax\([^,]+,\s*\d+(?:\.\d+)?fr\)$');
    final rep = RegExp(r'^repeat\((?:\d+|auto-fit|auto-fill),\s*(.+)\)$');
    bool ok(String t) {
      if (t.startsWith('[')) return true;
      if (rep.firstMatch(t) case final m?) return _definiteLayoutColumns(m[1]!.trim());
      return px.hasMatch(t) || fr.hasMatch(t) || mmFr.hasMatch(t);
    }

    return tokens.isNotEmpty && tokens.every(ok);
  }

  /// Whether grid columns are px and `minmax(0, fr)` only: tracks no item's
  /// content sizes.
  static bool _fixedColumns(String? template) {
    if (template == null || template == 'none') return false;
    final tokens = <String>[];
    var depth = 0, start = 0;
    for (var i = 0; i <= template.length; i++) {
      final ch = i < template.length ? template[i] : ' ';
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch == ' ' && depth == 0) {
        if (i > start) tokens.add(template.substring(start, i));
        start = i + 1;
      }
    }
    final px = RegExp(r'^\d+(\.\d+)?px$'), share = RegExp(r'^minmax\(0(px)?,\s*\d+(\.\d+)?fr\)$');
    bool ok(String t) {
      final rep = RegExp(r'^repeat\(\d+,\s*(.+)\)$').firstMatch(t);
      if (rep != null) return _fixedColumns(rep[1]);
      return px.hasMatch(t) || share.hasMatch(t);
    }

    return tokens.isNotEmpty && tokens.every(ok);
  }

  /// Whether an item of a line takes what the others leave of it (`flex: 1`).
  bool _takesRest(Node n) => (_num(n['flex-grow']) ?? 0) > 0 && _basisZero(n) && _leastZero(n, row: true);

  /// The width a line [n] has to stand in: [_ancestorRoomW], or the least it
  /// comes to in any window, where that is known to hold the items of [n] in
  /// their own font. One short of room parts what is missing by their sizes
  /// (css-flexbox-1 9.7), which a `Row` does not.
  double? _roomForLine(Node n) {
    final room = _ancestorRoomW(n, allowRootFloor: true, bandFloor: true);
    if (room != null || options.referenceOnly) return room;
    final line = _isFlexBox(n) && !_columnFlex(n);
    return line && _fitsInOwnFont(n, _lineItems(n), _gap(n['column-gap']))
        ? _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true)
        : null;
  }

  /// Definite inner width available to [n] from its nearest fixed-px ancestor
  /// (subtracting intermediate padding, borders, margins, fixed-width row
  /// siblings, and definite `px`/`fr` CSS Grid column tracks), capping
  /// `page.root` at 375px (or the active band floor when [bandFloor] is set).
  /// Tracks the exact affine transform `avail = ancestorInnerW * scale - offset`.
  double? _ancestorRoomW(
    Node n, {
    bool allowRootFloor = false,
    bool bandFloor = false,
    bool least = false,
    bool own = false,
    bool clampZero = false,
    bool shrunk = false,
  }) {
    final further = least && !options.referenceOnly;
    var scale = 1.0;
    var offset = _pxOf(n, 'margin-left') + _pxOf(n, 'margin-right');
    double? cap;
    double? within(double? room) {
      if (room == null) return null;
      final avail = math.min(room * scale - offset, cap ?? double.infinity);
      return avail > 0 ? avail : (clampZero ? 0.0 : null);
    }

    for (var cur = n, p = n.parent; p != null; cur = p, p = p.parent) {
      if (shrunk) {
        if (_stockSlots[cur] case final slot?) {
          final part = parseLen(cur['width']);
          if (part?.share case final share? when share < 1 && part!.px == 0 && !part.viewport) scale *= share;
          return within(_slotWidth(slot));
        }
      }
      if (least && (_slackSlotNodes.contains(cur) || _boundedFlexSlotNodes.contains(cur))) {
        final slot = _slotRooms[cur];
        if (slot == null) return null;
        final avail = math.min((own && _zoom == 1 ? slot.own : slot.any) * scale - offset, cap ?? double.infinity);
        return avail > 0 ? avail : (clampZero ? 0.0 : null);
      }
      final pos = cur['position'];
      if (pos == 'fixed') {
        // The window, less its insets, where nothing round it is moved.
        final l = parseLen(cur['left']), r = parseLen(cur['right']);
        double? inset(Len? v) => v == null || v.isAuto ? 0 : (v.isPx ? v.px : null);
        final left = inset(l), right = inset(r);
        if (!further ||
            !allowRootFloor ||
            left == null ||
            right == null ||
            ((l?.isAuto ?? true) && (r?.isAuto ?? true)) ||
            !(_bb(cur, 'width', horizontal: true)?.isAuto ?? true) ||
            _heldInAncestor(cur)) {
          return null;
        }
        return within(_rootRoom(n, bandFloor: bandFloor, least: true) - left - right);
      }
      final part = least ? parseLen(cur['width']) : null;
      final share = part != null && part.px == 0 && !part.viewport && (part.share ?? 1) < 1 ? part.share! : 0.0;
      if (share > 0) scale *= share;
      if (pos == 'absolute' && share > 0) {
        if (!identical(p, page.root) && !_isPositioned(p)) return null;
      } else if (pos == 'absolute') {
        final l = parseLen(cur['left']), r = parseLen(cur['right']);
        // As wide as its content, up to what is past the one edge it is held
        // at (css-position-3 4.1).
        bool open(Len? v) => further && (v == null || v.isAuto);
        // Px, and a share of the box it is set in.
        (double, double)? inset(Len? v) => v == null || v.keyword != null || v.viewport
            ? null
            : v.isPx
            ? (v.px, 0)
            : shrunk
            ? (v.px, v.share ?? 0)
            : null;
        final from = inset(l), to = inset(r);
        if ((from == null && !open(l)) || (to == null && !open(r)) || (from == null && to == null)) return null;
        if (!identical(p, page.root) && !_isPositioned(p)) return null;
        offset += ((from?.$1 ?? 0) + (to?.$1 ?? 0)) * scale;
        scale *= math.max(0, 1 - (from?.$2 ?? 0) - (to?.$2 ?? 0));
      }
      final pd = _display(p);
      // Columns of text, each as wide as there are of them.
      if (least && ((p['column-count'] ?? 'auto') != 'auto' || (p['column-width'] ?? 'auto') != 'auto')) {
        final columns = shrunk ? int.tryParse(p['column-count'] ?? '') : null, between = p['column-gap'] ?? 'normal';
        if (columns == null || columns < 1 || between == 'normal') return null;
        offset += _gap(between) * (columns - 1) / columns * scale;
        scale /= columns;
      }
      if (pd == 'table-cell' || pd == 'table' || pd == 'inline-table') {
        final pw = _bb(p, 'width', horizontal: true);
        if (pw == null || !pw.isPx) return null;
      }
      if (pd == 'grid' || pd == 'inline-grid') {
        final gtc = (p['grid-template-columns'] ?? 'none').trim();
        final tracks = _Grid._plainGridTracks(gtc, allowSingle: true);
        final cs = (cur['grid-column-start'] ?? 'auto').trim();
        final ce = (cur['grid-column-end'] ?? 'auto').trim();
        final fullSpan =
            (cs == '1' && ce == '-1') ||
            (least && tracks != null && _Grid._spanOf(cur, tracks.length) == tracks.length);
        final singleCol = fullSpan ||
            const {'none', 'auto', '1fr', 'minmax(0px, 1fr)', 'minmax(0, 1fr)'}.contains(gtc) ||
            (tracks != null && tracks.length == 1 && tracks.single.kind == 'fr');
        if (shrunk && !singleCol && tracks != null && !_plainGridNodes.contains(p) && tracks.any((t) => t.kind == 'fr' && !t.minZero)) {
          final inner = _leastInner(p, bandFloor: bandFloor, own: own, shrunk: true);
          return inner == null ? null : within(_leastColumn(cur, tracks, inner));
        } else if (least &&
            !singleCol &&
            tracks != null &&
            tracks.length > 1 &&
            tracks.every((t) => t.kind == 'fr' && (t.val - tracks.first.val).abs() < 0.01)) {
          // A cell over some of the columns, all of one width.
          final span = _Grid._spanOf(cur, tracks.length), all = tracks.length;
          offset += _gap(p['column-gap']) * (all - span) / all * scale;
          scale *= span / all;
        } else if (!singleCol) {
          double? inCell() {
            if (!further || !allowRootFloor) return null;
            final inner = _leastInner(p!, bandFloor: bandFloor, own: own, shrunk: shrunk);
            return inner == null ? null : within(_leastCell(p, cur, inner, own: own));
          }

          if (tracks == null ||
              tracks.isEmpty ||
              !tracks.every((t) => t.kind == 'px' || t.kind == 'fr' || (t.kind == 'auto' && _plainGridNodes.contains(p)))) {
            return inCell();
          }
          final colGap = _gap(p['column-gap']);
          final curSpan = _Grid._spanOf(cur, tracks.length);
          final equalFr = tracks.length >= 2 &&
              tracks.every((t) => t.kind == 'fr' && (t.val - tracks.first.val).abs() < 0.01);
          int? curCol;
          if (equalFr && cs == 'auto' && ce == 'auto') {
            curCol = 0;
          } else if (equalFr && curSpan > 1 && curSpan <= tracks.length) {
            curCol = 0;
          } else if (!options.referenceOnly && (p['grid-auto-flow'] ?? 'row').trim().startsWith('row')) {
            // Walk in-flow grid items up to `cur` when placement is simple row auto-flow.
            var col = 0;
            var ok = true;
            for (final k in _inFlow(p)) {
              if (k is Run) {
                if (k.text.trim().isNotEmpty) {
                  ok = false;
                  break;
                }
                continue;
              }
              final item = k as Node;
              if ((item['grid-row-start'] ?? 'auto') != 'auto' || (item['grid-row-end'] ?? 'auto') != 'auto') {
                ok = false;
                break;
              }
              final ics = (item['grid-column-start'] ?? 'auto').trim();
              final ice = (item['grid-column-end'] ?? 'auto').trim();
              final iSpan = _Grid._spanOf(item, tracks.length);
              int itemCol;
              if (ics == '1' && ice == '-1') {
                itemCol = 0;
                col = 0;
              } else if (ics == 'auto' || ics.startsWith('span ')) {
                if (col + iSpan > tracks.length) col = 0;
                itemCol = col;
                col = (col + iSpan) % tracks.length;
              } else if (int.tryParse(ics) case final sIdx? when sIdx >= 1 && sIdx - 1 + iSpan <= tracks.length) {
                itemCol = sIdx - 1;
                col = (itemCol + iSpan) % tracks.length;
              } else {
                ok = false;
                break;
              }
              if (identical(item, cur)) {
                curCol = itemCol;
                break;
              }
            }
            if (!ok) curCol = null;
          }
          if (curCol == null || curCol + curSpan > tracks.length) return inCell();
          var spanPx = 0.0;
          var spanFr = 0.0;
          var spanHasAuto = false;
          for (var j = curCol; j < curCol + curSpan; j++) {
            final tr = tracks[j];
            if (tr.kind == 'px') {
              spanPx += tr.val;
            } else if (tr.kind == 'fr') {
              spanFr += tr.val;
            } else {
              spanHasAuto = true;
            }
          }
          if (spanHasAuto) return null;
          final spanGaps = colGap * (curSpan - 1);
          if (spanFr == 0) {
            var avail = (spanPx + spanGaps) * scale - offset;
            if (cap != null) avail = math.min(avail, cap);
            return avail > 0 ? avail : (clampZero ? 0.0 : null);
          }
          var totalFr = 0.0;
          var fixedPx = colGap * (tracks.length - 1);
          for (final t in tracks) {
            if (t.kind == 'fr') {
              totalFr += t.val;
            } else if (t.kind == 'px') {
              fixedPx += t.val;
            }
          }
          if (tracks.any((t) => t.kind == 'auto')) {
            // The one row of such a grid: its `auto` cells are as wide as what
            // is in them.
            for (final (i, k) in _inFlow(p).whereType<Node>().indexed) {
              if (i >= tracks.length) return null;
              if (tracks[i].kind != 'auto') continue;
              final wide = _widestItem(k, p);
              if (wide == null) return null;
              fixedPx += wide;
            }
          }
          if (totalFr <= 0) return null;
          offset -= (spanPx + spanGaps) * scale;
          scale *= spanFr / totalFr;
          offset += fixedPx * scale;
        }
      }
      if ((pd == 'flex' || pd == 'inline-flex') && !_columnFlex(p)) {
        final sibs = [
          for (final k in _inFlow(p))
            if (k is Node ? !identical(k, cur) : (k as Run).text.trim().isNotEmpty) k,
        ];
        // An item too wide to stand beside the others has a line of its own;
        // one that takes what they leave is not too wide for any.
        final isWrapRow = (p['flex-wrap'] ?? 'nowrap') == 'wrap';
        if (least && isWrapRow) {
          final basis = _bb(cur, 'flex-basis', horizontal: true);
          if (basis != null && basis.isPx && basis.px > 0) {
            final c = basis.px * scale - offset;
            cap = cap == null ? c : math.min(cap, c);
          }
        }
        final alone =
            least && isWrapRow && !_takesRest(cur) ||
            // One as wide as the line that gives up none of that.
            shrunk && _isFullWidthShare(cur) && _num(cur['flex-shrink']) == 0 && (parseLen(cur['flex-basis'])?.isAuto ?? true);
        if (sibs.isNotEmpty && !alone && share == 0) {
          final pGap = _gap(p['column-gap']) * sibs.length;
          var fixedSibs = 0.0;
          double? squeezed() {
            if (!shrunk) return null;
            final inner = _shrunkRoom(cur, shrunk: true);
            return inner == null ? null : within(inner + _sidesOf(cur));
          }

          for (final s in sibs) {
            if (s is! Node) return squeezed();
            final sw = _bb(s, 'width', horizontal: true);
            final svgW = s.tag == 'svg' && sw == null ? _svgSize(s).$1 : null;
            final spx = sw != null && sw.isPx ? sw.px : svgW;
            if (spx == null && least && !options.referenceOnly && _takesRest(cur) && (_num(s['flex-grow']) ?? 0) == 0) {
              // What is left beside items as wide as what is in them.
              final wide = _widestItem(s, p, own: own);
              if (wide == null) return squeezed();
              fixedSibs += wide;
              continue;
            }
            if (spx == null) return squeezed();
            fixedSibs += spx + _pxOf(s, 'margin-left') + _pxOf(s, 'margin-right');
          }
          offset += (fixedSibs + pGap) * scale;
        }
      }
      final pFrame = (_padding(p) + _border(p)).h;
      final pMaxW = parseLen(p['max-width']);
      var pMaxFull = false;
      if (pMaxW != null && !pMaxW.isAuto && pMaxW.keyword != 'none') {
        if (pMaxW.isPx) {
          final c = (pMaxW.px - pFrame) * scale - offset;
          cap = cap == null ? c : math.min(cap, c);
        } else if (pMaxW.share == 1 && pMaxW.px == 0 && !pMaxW.viewport) {
          pMaxFull = true;
        } else if (pMaxW.viewport && pMaxW.vw > 0 && pMaxW.vh == 0 && allowRootFloor) {
          final vwPx = pMaxW.px + pMaxW.vw * _rootRoom(n, bandFloor: bandFloor, least: least);
          final c = (vwPx - pFrame) * scale - offset;
          cap = cap == null ? c : math.min(cap, c);
        } else {
          if (shrunk && further && allowRootFloor && !identical(p, page.root)) {
            return within(_lineRoom(p, own: own, clampZero: clampZero, shrunk: true));
          }
          // A share of what is round it: `max-width: 85%`.
          final auto = _bb(p, 'width', horizontal: true)?.isAuto ?? p['width'] == null;
          if (!further || !auto || identical(p, page.root) || pMaxW.viewport || pMaxW.keyword != null) return null;
          final most = pMaxW.share;
          if (most == null || most <= 0 || most >= 1 || pMaxW.px != 0) return null;
          offset += pFrame * scale;
          scale *= most;
          offset += (_pxOf(p, 'margin-left') + _pxOf(p, 'margin-right')) * scale;
          continue;
        }
      }
      if (identical(p, page.root)) {
        if (!allowRootFloor) return null;
        final floorW = _rootRoom(n, bandFloor: bandFloor, least: least);
        var avail = (floorW - pFrame) * scale - offset;
        if (cap != null) avail = math.min(avail, cap);
        return avail > 0 ? avail : (clampZero ? 0.0 : null);
      }
      if (least) {
        if (p['max-width'] != null && pMaxW == null) return null;
        if (p['width'] != null && parseLen(p['width']) == null) {
          // `min(100% - 36px, 1250px)`: a share, and the most it comes to.
          final held = _bbBounded(p, 'width', horizontal: true);
          if (held == null || held.preferred.viewport || !(held.max?.isPx ?? true)) return null;
          if (held.max case final most?) {
            final c = (most.px - pFrame) * scale - offset;
            cap = cap == null ? c : math.min(cap, c);
          }
          final share = held.preferred.share!;
          offset += (pFrame - held.preferred.px) * scale;
          scale *= share;
          continue;
        }
      }
      final pw = _bb(p, 'width', horizontal: true);
      if (pw != null && pw.isPx) {
        if (pMaxFull) {
          // `width: 400px; max-width: 100%` is bounded by both `pw.px` and parent/viewport.
          final c = (pw.px - pFrame) * scale - offset;
          cap = cap == null ? c : math.min(cap, c);
          offset += (pFrame + _pxOf(p, 'margin-left') + _pxOf(p, 'margin-right')) * scale;
          continue;
        }
        var avail = ((shrunk ? _heldWidth(p, pw.px) : pw.px) - pFrame) * scale - offset;
        if (cap != null) avail = math.min(avail, cap);
        return avail > 0 ? avail : (clampZero ? 0.0 : null);
      }
      if (pw != null && !pw.isAuto && !(pw.share == 1 && pw.px == 0 && !pw.viewport)) {
        final share = pw.share;
        if (!further || share == null || share <= 0 || share > 1 || pw.viewport) return null;
        // `calc(100% - 32px)`; a share alone is taken where [cur] comes to it.
        offset += (pFrame - pw.px) * scale;
        if (pw.px != 0) scale *= share;
        continue;
      }
      offset += (pFrame + _pxOf(p, 'margin-left') + _pxOf(p, 'margin-right')) * scale;
    }
    return null;
  }

  /// The width of the page in the narrowest window it is lowered for here:
  /// 375px, or with [least] the narrowest phone's; or with [bandFloor] where
  /// the band starts.
  double _rootRoom(Node n, {required bool bandFloor, required bool least}) {
    if (least && _zoom == 1 && _window.isInfinite && page.width > 0) {
      if (_recordBoxes != null) _BoxCache._ancestors(n, _recordBoxes!.bandSensitive);
      return page.width;
    }
    final lowest = !least ? 375.0 : (_zoom == 1 ? _window : _largerWindow);
    final floorW = page.width > 0 ? math.min(page.width, lowest) : lowest;
    if (!bandFloor) return floorW;
    final bs = page.bands;
    final idx = bs.lastIndexWhere((b) => b <= page.width);
    if (idx <= 0) return floorW;
    final bf = bs[idx].toDouble();
    if (bf != floorW && _recordBoxes != null) _BoxCache._ancestors(n, _recordBoxes!.bandSensitive);
    if (_window != 320 && _zoom == 1) {
      // The width a tablet or a laptop has in this band.
      final next = idx + 1 < bs.length ? bs[idx + 1].toDouble() : double.infinity;
      return const [820.0, 1280.0].firstWhere((w) => w >= bf && w < next, orElse: () => bf);
    }
    return bf;
  }

  /// Whether something round [n], which is `fixed`, may hold it in place of the
  /// window (css-transforms-1 3, filter-effects-1 5, css-contain-2 3).
  bool _heldInAncestor(Node n) {
    for (var p = n.parent; p != null; p = p.parent) {
      for (final (prop, none) in const [
        ('transform', 'none'),
        ('translate', 'none'),
        ('scale', 'none'),
        ('rotate', 'none'),
        ('perspective', 'none'),
        ('filter', 'none'),
        ('backdrop-filter', 'none'),
        ('contain', 'none'),
        ('will-change', 'auto'),
        ('container-type', 'normal'),
      ]) {
        if ((p[prop] ?? none) != none) return true;
      }
    }
    return false;
  }

  /// The least width inside the frame of [p], a grid, in any window.
  double? _leastInner(Node p, {required bool bandFloor, required bool own, bool shrunk = false}) {
    final frame = (_padding(p) + _border(p)).h;
    final w = _bb(p, 'width', horizontal: true), most = _bb(p, 'max-width', horizontal: true);
    if (w != null && w.isPx) return w.px - frame;
    if (w != null && !w.isAuto && !(w.share != null && w.share! <= 1 && w.px == 0 && !w.viewport)) return null;
    if (w == null && p['width'] != null && parseLen(p['width']) == null) return null;
    var room = identical(p, page.root)
        ? _rootRoom(p, bandFloor: bandFloor, least: true)
        : _ancestorRoomW(p, allowRootFloor: true, bandFloor: bandFloor, least: true, own: own, shrunk: shrunk);
    if (room == null) return null;
    if (most != null && most.keyword != 'none' && !most.isAuto) {
      if (most.isPx) {
        room = math.min(room, most.px);
      } else if (!(most.share == 1 && most.px == 0 && !most.viewport)) {
        return null;
      }
    }
    return room - frame;
  }

  static final _fitColumns = RegExp(
    r'^repeat\(\s*auto-fi(?:t|ll)\s*,\s*minmax\(\s*(?:min\(\s*100%\s*,\s*(\d+(?:\.\d+)?)px\s*\)|(\d+(?:\.\d+)?)px)\s*,\s*1fr\s*\)\s*\)$',
  );
  static final _shareColumn = RegExp(r'^(?:minmax\(\s*(\d+(?:\.\d+)?)(?:px)?\s*,\s*)?(\d+(?:\.\d+)?)fr\s*\)?$');
  static final _pxColumn = RegExp(r'^(?:minmax\(\s*(\d+(?:\.\d+)?)px\s*,\s*)?(\d+(?:\.\d+)?)px\s*\)?$');

  /// The least width of [cur], a cell of the grid [p] whose columns share
  /// [inner] px: of those it may stand in, the narrowest (css-grid-1 12).
  double? _leastCell(Node p, Node cur, double inner, {required bool own}) {
    final gtc = (p['grid-template-columns'] ?? 'none').trim();
    if (_fitColumns.firstMatch(gtc) case final fit?) return math.min(double.parse(fit[1] ?? fit[2]!), inner);
    // Each column's least and greatest px, and its share of what they leave.
    final columns = <({double least, double most, double fr, bool auto})>[];
    final repRe = RegExp(r'^repeat\(\s*(\d+)\s*,\s*(.+)\)$');
    final expanded = <String>[];
    for (final rawTok in _topLevelWords(gtc)) {
      if (rawTok.startsWith('[')) continue;
      if (repRe.firstMatch(rawTok) case final rm?) {
        final count = int.tryParse(rm[1]!);
        if (count == null || count < 1 || count > 24) return null;
        final innerToks = _topLevelWords(rm[2]!).where((w) => !w.startsWith('[')).toList();
        for (var i = 0; i < count; i++) {
          expanded.addAll(innerToks);
        }
      } else {
        expanded.add(rawTok);
      }
    }
    for (final t in expanded) {
      if (_shareColumn.firstMatch(t) case final m?) {
        final least = m[1] == null ? 0.0 : double.parse(m[1]!);
        columns.add((least: least, most: least, fr: double.parse(m[2]!), auto: false));
      } else if (_pxColumn.firstMatch(t) case final m?) {
        final most = double.parse(m[2]!);
        final least = m[1] == null ? most : double.parse(m[1]!);
        columns.add((least: least, most: math.max(least, most), fr: 0, auto: false));
      } else if (t == 'auto' || t == 'min-content' || t == 'max-content') {
        columns.add((least: 0, most: 0, fr: 0, auto: true));
      } else {
        return null;
      }
    }
    final count = columns.length;
    if (count == 0) return null;
    final items = [
      for (final k in _inFlow(p))
        if (k is Node || (k as Run).text.trim().isNotEmpty) k,
    ];
    bool turn(Kid k) => k is Node &&
        const ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end', 'order'].every(
          (at) => const {null, 'auto', '0'}.contains(k[at]),
        );
    final inTurn = (p['grid-auto-flow'] ?? 'row').startsWith('row') && items.length <= count && items.every(turn);
    final gap = _gap(p['column-gap']);
    var left = inner - gap * (count - 1), shares = 0.0;
    for (final (i, c) in columns.indexed) {
      if (c.auto) {
        // As wide as what is in it, which only a grid of one row tells.
        if (!inTurn) return null;
        final wide = i < items.length ? _widestItem(items[i], p, own: own) : 0.0;
        if (wide == null) return null;
        left -= wide;
      } else if (c.fr == 0) {
        left -= c.most;
      }
      shares += c.fr;
    }
    final widths = [for (final c in columns) c.least];
    final open = {
      for (final (i, c) in columns.indexed)
        if (c.fr > 0) i,
    };
    while (open.isNotEmpty) {
      final each = math.max(0.0, left) / shares;
      final held = [
        for (final i in open)
          if (columns[i].least > columns[i].fr * each) i,
      ];
      if (held.isEmpty) {
        for (final i in open) {
          widths[i] = columns[i].fr * each;
        }
        break;
      }
      for (final i in held) {
        left -= columns[i].least;
        shares -= columns[i].fr;
        open.remove(i);
      }
    }
    final at = inTurn ? items.indexOf(cur) : -1;
    if (at >= 0) return columns[at].auto ? null : widths[at];
    if (columns.any((c) => c.auto)) return null;
    final start = int.tryParse((cur['grid-column-start'] ?? '').trim());
    final end = int.tryParse((cur['grid-column-end'] ?? '').trim());
    final span = _Grid._spanOf(cur, count);
    double over(int from, int columnsOver) =>
        [for (var i = from; i < from + columnsOver; i++) widths[i]].fold(gap * (columnsOver - 1), (a, w) => a + w);
    if (start != null && start >= 1 && start + span - 1 <= count && (end == null || end == start + span)) {
      return over(start - 1, span);
    }
    return [for (var i = 0; i + span <= count; i++) over(i, span)].fold<double?>(null, (a, w) => a == null ? w : math.min(a, w));
  }

  /// The words of [value] with nothing in brackets split.
  static List<String> _topLevelWords(String value) {
    final words = <String>[];
    var depth = 0, start = 0;
    for (var i = 0; i <= value.length; i++) {
      final ch = i < value.length ? value[i] : ' ';
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch != ' ' || depth != 0) continue;
      if (i > start) words.add(value.substring(start, i));
      start = i + 1;
    }
    return words;
  }

  /// Whether [items], each of a stated width in px, fit [n]'s stated width
  /// (or nearest definite ancestor width in plain mode) with gaps and margins.
  bool _rigidFit(Node n, List<Kid> items, double gap) {
    final box = _bb(n, 'width', horizontal: true);
    double room;
    if (box != null && box.isPx) {
      room = box.px - (_padding(n) + _border(n)).h;
    } else if (!options.referenceOnly) {
      final anc = _roomForLine(n);
      if (anc == null) return false;
      room = anc - (_padding(n) + _border(n)).h;
    } else {
      return false;
    }
    var used = gap * (items.length - 1);
    for (final k in items) {
      if (k is! Node) return false;
      final w = _bb(k, 'width', horizontal: true);
      final svg = k.tag == 'svg' && w == null ? _svgSize(k) : null;
      final px = w != null && w.isPx ? w.px : svg?.$1;
      if (px == null) return false;
      used += px + _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
    }
    return used <= room + 1e-9;
  }

  /// Content min-content width of [n] ignoring its own stated `width`
  /// (CSS Flexbox §4.5: automatic minimum size is min(specified, content)).
  double? _contentLeastWidth(Node n) {
    final t = n.text ?? _inheritedText(n);
    final d = _display(n);
    final side =
        (d == 'flex' || d == 'inline-flex') &&
        (n['flex-direction'] ?? 'row').startsWith('row') &&
        (n['flex-wrap'] ?? 'nowrap') == 'nowrap';
    var least = 0.0;
    var count = 0;
    for (final k in _inFlow(n)) {
      double? kw;
      if (k is Run) {
        if (k.text.trim().isEmpty) continue;
        kw = _longestWord(k.text, t, node: n);
      } else {
        final kn = k as Node;
        final l = _leastWidth(kn);
        if (l == null) return null;
        kw = l + _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right');
      }
      count++;
      least = side ? least + kw : math.max(least, kw);
    }
    if (side && count > 1) {
      final g = parseLen(n['column-gap']);
      if (g != null && g.keyword == null && !g.isPx) return null;
      least += (g == null || g.keyword != null ? 0 : g.px) * (count - 1);
    }
    return least + (_padding(n) + _border(n)).h;
  }

  /// The least content width a shrinking item may be held to and still be
  /// a `Flexible` (the widest word [_Text._longestWord] reckons wide).
  static const _shortLeast = 120.0;

  /// Whether [root] contains an in-flow auto-height text container constrained
  /// by a definite pixel `max-width` (or nested fixed `width`), which Flutter's
  /// `RenderConstrainedBox.computeMaxIntrinsicHeight` mis-measures under
  /// `IntrinsicHeight` by passing the unclamped cell width to `Text`.
  ///
  /// [lines]: where a line of text a fraction of a pixel high counts. Any does
  /// for a row that lays out as well without one; [_Lines.wrapping], where
  /// what was built of it is looked at too ([_linesHeld]).
  bool _hasNarrowConstrainedText(Node root, {_Lines lines = _Lines.held}) {
    if (options.referenceOnly) lines = _Lines.any;
    final p = root.parent;
    if (lines == _Lines.held && p != null && _display(p).contains('grid')) {
      // Cells that look the same at their own depth are asked for none.
      final rest = _rowRestsAt([
        for (final k in _inFlow(p))
          if (k is Node) (k, 'CrossAxisAlignment.stretch'),
      ]);
      if (rest != null) lines = _Lines.any;
    }
    bool walk(Node cur, bool isRoot, _Depth depth) {
      if (_display(cur) == 'none' || _isAbs(cur)) return false;
      final hasFixedH = _bb(cur, 'height', horizontal: false)?.isFixed ?? false;
      final maxW = _bb(cur, 'max-width', horizontal: true);
      final fixedW = !isRoot ? _bb(cur, 'width', horizontal: true) : null;
      final narrowW = (maxW != null && (maxW.isPx || maxW.share != null)) || (fixedW != null && fixedW.isPx);
      if (narrowW && !hasFixedH && !_unbreakable(cur) && Emitter._textOf(cur).trim().isNotEmpty) {
        return true;
      }
      // `LineBox` computes `computeMaxIntrinsicHeight` in float64 with
      // `baseline = null`, while `performLayout` reads Skia float32 metrics
      // and baselines; the ~1e-5 px discrepancy overflows a stock `Column`
      // handed a tight height by `IntrinsicHeight`.
      // A line that stays one is `lh` high in both, but where text is set
      // larger: that counts only in a column held to the height it answered.
      if (!hasFixedH && cur.text != null && !_wholeLines) {
        final lh = _lineHeightPx(cur.text!);
        if ((lh - lh.roundToDouble()).abs() >= 0.15 &&
            (lines == _Lines.any || (lines == _Lines.wrapping && _maySetLines(cur)))) {
          return true;
        }
      }
      if (hasFixedH) return false;
      final kids = _inFlow(cur);
      for (final k in kids) {
        if (k is Node && walk(k, false, lines == _Lines.held ? _depthIn(cur, kids, k, depth) : depth)) return true;
      }
      return false;
    }

    final self = _bare(root['align-self']);
    final across = self == null || self == 'auto' || self == 'normal' ? _bare(p?['align-items']) : self;
    return walk(root, true, across == null || across == 'stretch' || across == 'normal' ? _Depth.tight : _Depth.most);
  }

  /// Whether [item] contains an emitted `LineBox` with an explicit fractional
  /// line height (`lineHeight` / `height`) whose inner text can wrap (no
  /// `softWrap: false`), which `IntrinsicHeight` can mis-measure across cards
  /// even when wrapped in `OverflowBox`.
  static bool _hasWrappingLineBox(X item) {
    final seen = Set<X>.identity();
    bool walk(X x) {
      if (!seen.add(x)) return false;
      if (x is Ref) return walk(x.body);
      if (x is Call) {
        if (x.name == 'LineBox' && (x.named['lineHeight'] != null || x.named['height'] != null)) {
          final child = x.named['child'];
          if (child != null && !_isNoWrapText(child)) return true;
        }
        final high = x.named['height']?.render(true);
        if (const {'IntrinsicHeight', 'FlexLine', 'Tracks', 'Positioned'}.contains(x.name) ||
            (x.name == 'SizedBox' && high != null && high != 'double.infinity')) {
          return false;
        }
      }
      var found = false;
      x.visitChildren((c) => found = found || walk(c));
      return found;
    }

    return walk(item);
  }

  static bool _isNoWrapText(X x) {
    if (x is Ref) return _isNoWrapText(x.body);
    if (x is Call && (x.name == 'Text' || x.name == 'Text.rich')) {
      return x.named['softWrap']?.render(true) == 'false';
    }
    if (x is Call && x.named['child'] != null) return _isNoWrapText(x.named['child']!);
    return false;
  }

  /// Whether [x], an item of a row in an `IntrinsicHeight`, has a `Column` no
  /// deeper than the depth it answered with a `LineBox` in it, which may be
  /// laid out deeper than that ([_Flow._pastAsked]).
  static bool _linesHeld(X item) {
    final seen = Set<X>.identity();
    bool walk(X x) {
      if (!seen.add(x)) return false;
      if (x is Ref) return walk(x.body);
      if (x is Call) {
        if (x.name == 'Column') {
          final kids = x.named['children'];
          bool grows(X c) => c is Call && (c.name == 'Expanded' || c.name == 'Flexible');
          if (kids is ListX && kids.items.where(grows).length == 1 && !kids.items.any((c) => c is Call && c.name == 'Spacer')) {
            // The words in the one that grows leave it room to give up.
            final grown = kids.items.firstWhere(grows);
            if (Emitter._containsCallNamed(grown, 'Text')) return walk(grown);
          }
          return Emitter._containsCallNamed(x, 'LineBox');
        }
        // Each asks anew, or gives what it holds no end.
        final high = x.named['height']?.render(true);
        if (const {'IntrinsicHeight', 'FlexLine', 'Tracks', 'Positioned'}.contains(x.name) ||
            (x.name == 'OverflowBox' && x.named['maxHeight'] != null) ||
            (x.name == 'SizedBox' && high != null && high != 'double.infinity')) {
          return false;
        }
      }
      var held = false;
      x.visitChildren((c) => held = held || walk(c));
      return held;
    }

    return walk(item);
  }

  /// What bounds [k], one of the items [kids] of [n], in depth, [n] itself
  /// bounded by [depth].
  _Depth _depthIn(Node n, List<Kid> kids, Node k, _Depth depth) {
    if (depth == _Depth.free || depth == _Depth.held) return depth;
    if (const {'flex', 'inline-flex'}.contains(_display(n)) && !_columnFlex(n)) {
      final across = _bare(n['align-items']);
      return across == null || across == 'stretch' || across == 'normal' ? depth : _Depth.most;
    }
    if (_display(n).contains('grid') || _display(n).startsWith('table')) return _Depth.most;
    if (depth == _Depth.most) return kids.length > 1 ? _Depth.held : depth;
    if (!_columnFlex(n)) return kids.length > 1 ? _Depth.free : depth;
    // It stands out ([_Flow._pastAsked]) but where it parts its room: then the
    // words in the one item that grows have some to give up, a gap has none.
    final nodes = kids.whereType<Node>();
    if (nodes.any((c) => c['margin-top'] == 'auto' || c['margin-bottom'] == 'auto')) return _Depth.held;
    final grown = nodes.where((c) => (_num(c['flex-grow']) ?? 0) > 0).toList();
    if (grown.isEmpty) return _Depth.free;
    if (grown.length > 1 || Emitter._textOf(grown.single).isEmpty) return _Depth.held;
    return identical(k, grown.single) ? _Depth.tight : _Depth.free;
  }

  /// Whether the text of [n] may take more than one line at some width of the
  /// active band, as [_Text._leafMayWrap] reckons it, or holds a box in its
  /// line, which measures the line by the box as well as by `line-height`.
  bool _maySetLines(Node n) {
    final t = n.text!;
    if ((int.tryParse(n['-webkit-line-clamp'] ?? n['line-clamp'] ?? '') ?? 1) > 1) return true;
    final raw = StringBuffer();
    var breaks = false;
    void walk(Node c) {
      for (final k in c.kids) {
        if (k is Run) {
          raw.write(k.text);
        } else if (k is Node && _display(k) != 'none' && !_isAbs(k)) {
          breaks = breaks || k.tag == 'br';
          walk(k);
        }
      }
    }

    walk(n);
    return breaks || _leafMayWrap(n, t, raw.toString().trim()) || _hasInlineWidgetSpan(n.kids, t);
  }

  /// The advance of [s] set in [t] on one line, about, from its words'.
  double _lineAdvance(String s, Map<String, String> t, Node n) {
    final words = s.split(RegExp(r'\s+'));
    final space = (px(t['font-size']) ?? 14) * 0.3;
    return words.fold(
      space * (words.length - 1),
      (sum, w) => sum + _longestWord(w, t, ignoreBreakAnywhere: true, node: n),
    );
  }

  /// [n]'s least content width (css-sizing-3 5.1), from its declarations:
  /// its widest word, a box of a stated width or a picture of a stated size
  /// (a flex row's items side by side, other boxes' one over another), in
  /// its padding, borders and its children's margins; null where text does
  /// not wrap or a box is sized by what is round it.
  ///
  /// [measured]: text that does not wrap counts by its glyphs' advances.
  /// [inside]: what is in [n], whatever width it states.
  double? _leastWidth(Node n, {bool measured = false, bool inside = false}) {
    if (_display(n) == 'none' || _isAbs(n)) return 0;
    final w = inside ? null : _bb(n, 'width', horizontal: true);
    if (w != null && w.isPx) return w.px;
    if (!options.referenceOnly && _compressible(n)) return (_padding(n) + _border(n)).h;
    if (n.tag == 'svg') return _svgAttrSize(n, attrsOnly: true).$1 ?? (options.referenceOnly ? null : _svgSize(n).$1);
    if (_pictureTags.contains(n.tag) || _formTags.contains(n.tag) || _embedTags.contains(n.tag)) return null;
    if (w != null &&
        !w.isAuto &&
        (options.referenceOnly ||
            (w.keyword != 'fit-content' && w.keyword != '-webkit-fit-content' && !_isFullWidthShare(n)))) {
      return null;
    }
    if (_verticalLineWidth(n) case final line?) return line;
    final t = n.text ?? _inheritedText(n);
    final ws = t['white-space'] ?? 'normal';
    final nowrap = ws == 'nowrap' || ws == 'pre' || t['text-wrap-mode'] == 'nowrap';
    final d = _display(n);
    final side =
        (d == 'flex' || d == 'inline-flex') &&
        (n['flex-direction'] ?? 'row').startsWith('row') &&
        (n['flex-wrap'] ?? 'nowrap') == 'nowrap';
    if (nowrap && (options.referenceOnly || !side)) {
      if (options.referenceOnly) return null;
      final txt = Emitter._textOf(n).trim();
      if (measured && n.elementKids.isEmpty) return _lineAdvance(txt, t, n) + (_padding(n) + _border(n)).h;
      if (n.elementKids.isEmpty && txt.length <= 20) {
        final fs = px(t['font-size']) ?? 14;
        return txt.length * fs * 0.65 + (_padding(n) + _border(n)).h;
      }
      // Text cut at the box's edge asks for all its width all the same
      // (css-sizing-3 5.1); it is an item's own `min-width: 0` or clipping that
      // lets a line make it narrower ([_leastZero]).
      if (n.elementKids.isEmpty && (_isScrollContainer(n) || n['text-overflow'] == 'ellipsis')) {
        return _lineAdvance(txt, t, n) + (_padding(n) + _border(n)).h;
      }
      return null;
    }
    var least = 0.0;
    var count = 0;
    for (final k in _inFlow(n)) {
      double? kw;
      if (k is Run) {
        if (k.text.trim().isEmpty) continue;
        kw = nowrap && measured
            ? _lineAdvance(k.text.trim(), t, n)
            : nowrap
            ? k.text.trim().length * (px(t['font-size']) ?? 14) * 0.65
            : _longestWord(k.text, t, node: n);
      } else {
        final kn = k as Node;
        final l = _leastWidth(kn, measured: measured);
        if (l == null) return null;
        kw = l + _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right');
      }
      count++;
      least = side ? least + kw : math.max(least, kw);
    }
    if (side && count > 1) {
      final g = parseLen(n['column-gap']);
      if (g != null && g.keyword == null && !g.isPx) return null;
      least += (g == null || g.keyword != null ? 0 : g.px) * (count - 1);
    }
    return least + (_padding(n) + _border(n)).h;
  }

  /// Conservative lower bound on [n]'s CSS min-content width that still
  /// traverses `<form>`/`<fieldset>`/`nowrap` subtrees (treating replaced,
  /// form, and horizontally clipped subtrees as 0 so it never over-estimates).
  double _minContentFloor(Node n, {bool flexOrGridItem = false}) {
    if (_display(n) == 'none' || _isAbs(n)) return 0;
    final ox = n['overflow-x'] ?? n['overflow'];
    final w = _bb(n, 'width', horizontal: true);
    if (flexOrGridItem) {
      final minW = parseLen(n['min-width']);
      final fb = parseLen(n['flex-basis']);
      if (minW != null && minW.isZero && fb != null && fb.isZero) {
        return (_padding(n) + _border(n)).h;
      }
    }
    if (ox != null &&
        ox != 'visible' &&
        (flexOrGridItem || (w != null && (w.isPx || w.share != null)))) {
      return (_padding(n) + _border(n)).h;
    }
    if (w != null && w.isPx) return w.px;
    if (n.tag == 'svg') return _svgAttrSize(n, attrsOnly: true).$1 ?? 0;
    if (_pictureTags.contains(n.tag) || _embedTags.contains(n.tag)) {
      return (_padding(n) + _border(n)).h;
    }
    if (_formTags.contains(n.tag) && n.tag != 'button') {
      final minW = parseLen(n['min-width']);
      if ((minW != null && minW.isZero) || (w != null && w.share != null)) {
        return (_padding(n) + _border(n)).h;
      }
      if (n.tag == 'input' || n.tag == 'textarea' || n.tag == 'select') {
        final type = (n.attrs['type'] ?? 'text').toLowerCase();
        if (n.tag == 'input' && const {'checkbox', 'radio', 'hidden', 'range', 'color'}.contains(type)) {
          return (_padding(n) + _border(n)).h + (type == 'hidden' ? 0 : 14);
        }
        final fs = px((n.text ?? _inheritedText(n))['font-size']) ?? 13.333;
        return (_padding(n) + _border(n)).h + (n.tag == 'select' ? fs * 6 : fs * 11);
      }
      return (_padding(n) + _border(n)).h;
    }
    if (_verticalLineWidth(n) case final line?) return line;
    final t = n.text ?? _inheritedText(n);
    final ws = t['white-space'] ?? 'normal';
    if (ws == 'nowrap' || ws == 'pre' || t['text-wrap-mode'] == 'nowrap') {
      final txt = Emitter._textOf(n).trim();
      if (txt.isEmpty) return (_padding(n) + _border(n)).h;
      final face = _face(t);
      final size = px(t['font-size']) ?? 14;
      final hasHvar = face != null && face.variable && fontSupportsVariationMetrics(face.file);
      final axes = hasHvar ? _variationAxes(face, t, size) : const <String, double>{};
      final spacing = (px(t['letter-spacing']) ?? 0) + _trak(t, size, node: n);
      var total = 0.0;
      for (final cp in txt.runes) {
        if (_Text._isZeroWidthFormat(cp)) continue;
        final adv = face == null ? null : glyphAdvance(face.file, cp, axes: axes);
        total += (adv == null ? size * 0.55 : adv.$1 * size / adv.$2) + spacing;
      }
      return total + (_padding(n) + _border(n)).h;
    }
    final d = _display(n);
    if ((d == 'grid' || d == 'inline-grid') && (n['grid-template-columns'] ?? 'none') != 'none') {
      final gtc = n['grid-template-columns']!;
      final tracks = _Grid._plainGridTracks(gtc);
      final flowKids = _inFlow(n);
      final hasExplicitPlacement = flowKids.any(
        (k) =>
            k is Node &&
            ((k['grid-column-start'] ?? 'auto') != 'auto' || (k['grid-column-end'] ?? 'auto') != 'auto'),
      );
      if (tracks != null && tracks.length >= 2 && !gtc.contains('minmax(0') && !hasExplicitPlacement) {
        final colMins = List<double>.filled(tracks.length, 0.0);
        var idx = 0;
        for (final k in flowKids) {
          if (k is Run) {
            if (k.text.trim().isEmpty) continue;
            colMins[idx % tracks.length] = math.max(colMins[idx % tracks.length], _longestWord(k.text, t, node: n));
            idx++;
          } else {
            final kn = k as Node;
            final kw = _minContentFloor(kn, flexOrGridItem: true) + _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right');
            colMins[idx % tracks.length] = math.max(colMins[idx % tracks.length], kw);
            idx++;
          }
        }
        final g = parseLen(n['column-gap']);
        final gapPx = (g != null && g.isPx) ? g.px : 0.0;
        final sum = colMins.fold<double>(0.0, (a, v) => a + v) + gapPx * (tracks.length - 1);
        return sum + (_padding(n) + _border(n)).h;
      }
    }
    final side =
        (d == 'flex' || d == 'inline-flex') &&
        (n['flex-direction'] ?? 'row').startsWith('row') &&
        (n['flex-wrap'] ?? 'nowrap') == 'nowrap';
    final childIsItem = d == 'flex' || d == 'inline-flex' || d == 'grid' || d == 'inline-grid';
    var least = 0.0;
    var count = 0;
    for (final k in _inFlow(n)) {
      double kw;
      if (k is Run) {
        if (k.text.trim().isEmpty) continue;
        kw = _longestWord(k.text, t, node: n);
      } else {
        final kn = k as Node;
        kw = _minContentFloor(kn, flexOrGridItem: childIsItem) + _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right');
      }
      count++;
      least = side ? least + kw : math.max(least, kw);
    }
    if (side && count > 1) {
      final g = parseLen(n['column-gap']);
      if (g != null && g.isPx) least += g.px * (count - 1);
    }
    final result = least + (_padding(n) + _border(n)).h;
    final maxW = _bb(n, 'max-width', horizontal: true);
    if (maxW != null && maxW.isPx) return math.min(result, maxW.px);
    return result;
  }

  /// The height of [k] where it holds one line of text and nothing else
  /// that takes room (its line height, in its padding and borders); null
  /// where it holds a box.
  double? _textHigh(Node k) {
    if (_bb(k, 'height', horizontal: false)?.isPx ?? false) return null;
    final kids = _inFlow(k);
    if (kids.isEmpty || !kids.every((c) => c is Run) || _textTurns(k, kids) != null) return null;
    return _lineHeightPx(k.text ?? _inheritedText(k)) * _zoom + (_padding(k) + _border(k)).v;
  }

  /// Lower bound on [k]'s natural vertical height (including nested vertical
  /// flex/block children) so a fixed-height `overflow: visible` Row does not
  /// clamp an item that CSS allows to protrude vertically (CSS 2.1 §11.1.1).
  double? _minItemHeight(Node k) {
    final high = _minContentHeight(k), least = _bb(k, 'min-height', horizontal: false);
    if (least == null || !least.isPx || least.isZero) return high;
    return math.max(high ?? 0, least.px + _pxOf(k, 'margin-top') + _pxOf(k, 'margin-bottom'));
  }

  /// [_minItemHeight], whatever its least height is.
  double? _minContentHeight(Node k) {
    final fh = _bb(k, 'height', horizontal: false);
    if (fh != null && fh.isPx) return fh.px + _pxOf(k, 'margin-top') + _pxOf(k, 'margin-bottom');
    if (_textHigh(k) case final th?) {
      var high = th + _pxOf(k, 'margin-top') + _pxOf(k, 'margin-bottom');
      if (_zoom != 1 && !_unbreakable(k) && Emitter._textOf(k).trim().contains(' ')) {
        // Set larger, it wraps where the line may be too narrow for it.
        final wide = _estNaturalNodeW(k);
        final room = _ancestorRoomW(k, allowRootFloor: true, bandFloor: true, least: true);
        if (wide != null && room != null && wide > room) {
          high += ((wide / room).ceil() - 1) * _lineHeightPx(k.text ?? _inheritedText(k)) * _zoom;
        }
      }
      return high;
    }
    if (_clips(k)) return null;
    final d = _display(k);
    final isCol = _columnFlex(k) || d == 'block' || d == 'flow-root';
    if (!isCol && _zoom != 1 && _isFlexBox(k)) {
      // As deep as the deepest child on the line (including text children at 1.5x).
      final deep = [
        for (final c in _inFlow(k))
          if (c is Run && c.text.trim().isNotEmpty)
            _lineHeightPx(k.text ?? _inheritedText(k)) * _zoom
          else if (c is Node)
            ?_minItemHeight(c),
      ];
      return deep.isEmpty
          ? null
          : deep.reduce(math.max) + (_padding(k) + _border(k)).v + _pxOf(k, 'margin-top') + _pxOf(k, 'margin-bottom');
    }
    if (!isCol) return null;
    final kids = _inFlow(k);
    if (kids.isEmpty) return (_padding(k) + _border(k)).v + _pxOf(k, 'margin-top') + _pxOf(k, 'margin-bottom');
    var sum = (_padding(k) + _border(k)).v + _pxOf(k, 'margin-top') + _pxOf(k, 'margin-bottom');
    if (_columnFlex(k) && kids.length > 1) {
      sum += _gap(k['row-gap']) * (kids.length - 1);
    }
    for (final c in kids) {
      if (c is Run) {
        if (c.text.trim().isNotEmpty) sum += _lineHeightPx(k.text ?? _inheritedText(k)) * _zoom;
      } else {
        sum += _minItemHeight(c as Node) ?? 0;
      }
    }
    return sum;
  }

  bool _basisZero(Node k) {
    final b = parseLen(k['flex-basis']);
    return b != null && b.keyword == null && b.px == 0 && (b.share ?? 0) == 0 && !b.viewport;
  }

  bool _isScrollContainer(Node n) {
    bool s(String? v) => v == 'hidden' || v == 'scroll' || v == 'auto' || v == 'overlay';
    return s(n['overflow-x']) || s(n['overflow-y']) || s(n['overflow']);
  }

  /// A least size of 0 along the line: stated, or that of a scroll container
  /// (css-flexbox-1 4.5: no automatic minimum for a scroll container; `overflow: clip`
  /// on replaced `<img>` does not create a scroll container).
  bool _leastZero(Node k, {required bool row}) {
    final m = parseLen(_laid(k, row ? 'min-width' : 'min-height'));
    if ((m != null && m.isZero) || _isScrollContainer(k)) return true;
    // CSS Flexbox §4.5: an empty non-replaced flex item with zero padding/border
    // along the main axis has content size 0, so its automatic minimum size is 0.
    if (!options.referenceOnly &&
        (m == null || m.isAuto) &&
        k.kids.isEmpty &&
        !_Flow._replacedTags.contains(k.tag) &&
        !_hasControlLine(k)) {
      final f = _padding(k) + _border(k);
      if ((row ? f.h : f.v) == 0) return true;
    }
    return false;
  }

  /// Whether [k] has a real alphabetic text baseline that Flutter's native
  /// `Row(crossAxisAlignment: CrossAxisAlignment.baseline)` can align against.
  /// Per CSS Flexbox §8.3 / Box Alignment §9.1, empty boxes, replaced elements,
  /// and scroll containers synthesize their baseline at their margin-box bottom
  /// edge instead (handled by `FlexLine`).
  bool _hasRealTextBaseline(Node k) {
    final ellipsisScroll = !options.referenceOnly &&
        k['text-overflow'] == 'ellipsis' &&
        !_scrollsOn(k, 'y') &&
        (_bb(k, 'height', horizontal: false)?.isAuto ?? true);
    if ((_isScrollContainer(k) && !ellipsisScroll) || _pictureTags.contains(k.tag) || k.tag == 'hr') return false;
    if (_hasTextControlLine(k)) return true;
    for (final c in _inFlow(k)) {
      if (c is Run && c.text.trim().isNotEmpty) return true;
      if (c is Node && _hasRealTextBaseline(c)) return true;
    }
    return false;
  }

  /// Definite border-box height of a non-text/replaced/overflow-hidden flex item
  /// whose CSS Flexbox §8.3 baseline is synthesized at its margin-box bottom edge.
  double? _fixedBaselineHeight(Node k) {
    if ((parseLen(k['margin-top'])?.px ?? 0) < 0 || (parseLen(k['margin-bottom'])?.px ?? 0) < 0) return null;
    if (_bb(k, 'height', horizontal: false) case final h? when h.isPx && h.px > 0) return h.px;
    if (k.tag == 'svg') {
      final sh = _svgSize(k).$2;
      if (sh > 0) return sh + (_padding(k) + _border(k)).v;
    }
    return null;
  }

  /// Whether [k] holds only text that does not wrap (`white-space: nowrap`
  /// or `pre`), in inline boxes: its min-content width is its max-content.
  bool _unbreakable(Node k) {
    final t = k.text ?? _inheritedText(k);
    final ws = t['white-space'] ?? 'normal';
    if (ws != 'nowrap' && ws != 'pre' && t['text-wrap-mode'] != 'nowrap') return false;
    bool inline(Node m) => _inFlow(
      m,
    ).every((c) => c is Run || (c is Node && _display(c) == 'inline' && !_pictureTags.contains(c.tag) && inline(c)));
    return inline(k);
  }

  /// Whether [n] is laid out at its items' max-content width: an item of a
  /// row that does not wrap, of no stated width or basis, that does not grow,
  /// and that does not shrink or lies in such a line itself (css-flexbox-1
  /// 9.2 step 3; 9.7: a line with no negative free space shrinks nothing).
  bool _atMaxContent(Node n) {
    final mx = n['max-width'];
    if (mx != null && mx != 'none') return false;
    if (n['width'] == 'max-content') return true;
    if (!options.referenceOnly && n['min-width'] == 'max-content') return true;
    final p = n.parent;
    if (p == null || _isAbs(n)) return false;
    final d = _display(p);
    if ((d != 'flex' && d != 'inline-flex') || (p['flex-direction'] ?? 'row') != 'row') return false;
    if ((p['flex-wrap'] ?? 'nowrap') != 'nowrap') return false;
    if ((_num(n['flex-grow']) ?? 0) != 0) return false;
    final b = parseLen(n['flex-basis']), w = parseLen(n['width']);
    if ((b != null && !b.isAuto) || (w != null && !w.isAuto)) return false;
    return (_num(n['flex-shrink']) ?? 1) == 0 || _atMaxContent(p);
  }

  /// The lines a box round them hands all the width they ask for.
  static final Expando<bool> _hasItsWidth = Expando();

  /// [x] past the element boundaries round it, which draw nothing.
  static X _drawn(X x) => switch (x) {
    Ref r => _drawn(r.body),
    Named m => _drawn(m.inner),
    _ => x,
  };

  /// Whether [c] is no narrower than its items side by side (`min-width:
  /// max-content`, or such a width in what scrolls sideways), and handed as
  /// much width as they ask for.
  bool _spillsOver(Node c) =>
      (c['min-width'] == 'max-content' || (c['width'] == 'max-content' && _inHorizontalScroll(c))) &&
      _bb(c, 'max-width', horizontal: true) == null;

  /// Whether [n] is, or is in, a box that [_spillsOver].
  bool _wideAsItems(Node n) {
    for (Node? c = n; c != null; c = c.parent) {
      if (_spillsOver(c)) return true;
      if (_isAbs(c) || _isScrollContainer(c) || (_bb(c, 'width', horizontal: true)?.isPx ?? false)) return false;
    }
    return false;
  }

  /// Whether an `IntrinsicWidth` or `IntrinsicHeight` round [x] would ask a
  /// `LayoutBuilder` for its size before it is laid out, which throws. (A box
  /// as wide as the line, `SizedBox(width: double.infinity)`, may be asked: it
  /// gives its child's width, and in a `Row` it needs one round it.)
  bool _unmeasured(X x) => !options.referenceOnly && _Sizing._hasLayoutBuilderForIntrinsic(x);

  /// [kid] as tall as its content under a loose height: a plain flow's
  /// `Column` told to take no more than its children, and a box not known to
  /// be as tall as its content held to it by an [IntrinsicHeight].
  X _contentHigh(X kid) {
    bool isFiniteWidth(X? w) => w != null && !(w is Lit && w.code == 'double.infinity');
    bool hasFiniteMaxWidth(Call c) {
      final cons = c.named['constraints'];
      if (cons is! Call || cons.name != 'BoxConstraints') return false;
      return isFiniteWidth(cons.named['maxWidth']);
    }

    bool walk(X? x, {bool boundedW = false}) => switch (x) {
      null => true,
      Ref r => walk(r.body, boundedW: boundedW),
      Named m when !options.referenceOnly => walk(m.inner, boundedW: boundedW),
      Call c when c.name == 'Column' => () {
        c.setNamed('mainAxisSize', const Lit('MainAxisSize.min'));
        return true;
      }(),
      // `AspectRatio` under a bounded finite width computes its exact height
      // `width / aspectRatio` natively without `IntrinsicHeight`. Wrapping
      // `SizedBox(width: W, child: AspectRatio(...))` in `IntrinsicHeight`
      // breaks sizing because Flutter's `RenderConstrainedBox.computeMaxIntrinsicHeight`
      // forwards `double.infinity` width without clamping to `W`, causing
      // `AspectRatio` to collapse to its child's natural SVG viewBox height.
      Call c when c.name == 'AspectRatio' || (!options.referenceOnly && c.name == 'RatioBox') => boundedW,
      Call c when c.name == 'SizedBox' =>
        c.named['height'] != null || walk(c.named['child'], boundedW: boundedW || isFiniteWidth(c.named['width'])),
      // Whichever of them is drawn.
      Sel s when !options.referenceOnly => walk(s.on, boundedW: boundedW) && walk(s.off, boundedW: boundedW),
      Pick p when !options.referenceOnly => p.runs.every((r) => walk(r.$2, boundedW: boundedW)),
      Call c
          when !options.referenceOnly &&
              (c.name == 'ListenableBuilder' || c.name.startsWith('TweenAnimationBuilder')) &&
              c.named['builder'] is Fn =>
        walk((c.named['builder'] as Fn).body, boundedW: boundedW),
      Call c when !options.referenceOnly && (c.name == 'Container' || c.name == 'AnimatedContainer') =>
        c.named['height'] != null ||
            (c.named['alignment'] == null &&
                walk(c.named['child'], boundedW: boundedW || isFiniteWidth(c.named['width']))),
      Call c when c.name == 'ConstrainedBox' =>
        walk(c.named['child'], boundedW: boundedW || hasFiniteMaxWidth(c)),
      Call c when !options.referenceOnly && c.name == 'Align' =>
        c.named['heightFactor'] != null && walk(c.named['child'], boundedW: boundedW),
      Call c when _heightThrough.contains(c.name) => walk(c.named['child'], boundedW: boundedW),
      // A box with its shadow under it is as tall as the box.
      Call c when !options.referenceOnly && c.name == 'Stack' && c.named['children'] is ListX => () {
        final sizing = [
          for (final x in (c.named['children'] as ListX).items)
            if (x is! Call || !x.name.startsWith('Positioned')) x,
        ];
        final fit = c.named['fit'];
        return sizing.isNotEmpty &&
            (fit == null || (fit is Lit && fit.code == 'StackFit.passthrough')) &&
            sizing.every((x) => walk(x, boundedW: boundedW));
      }(),
      Call c => _contentTallWidgets.contains(c.name),
      _ => false,
    };
    if (walk(kid) || _unmeasured(kid)) return kid;
    // A box of a stated width asks what is in it at the width it is asked at
    // itself: what is in it is held to its depth inside the box.
    final box = _drawn(kid);
    if (!options.referenceOnly &&
        box is Call &&
        const {'SizedBox', 'Container', 'ConstrainedBox'}.contains(box.name) &&
        box.named['height'] == null &&
        box.named['alignment'] == null &&
        (isFiniteWidth(box.named['width']) || hasFiniteMaxWidth(box))) {
      if (box.named['child'] case final child?) {
        box.setNamed('child', Call('IntrinsicHeight', named: {'child': child}));
        return kid;
      }
    }
    return Call('IntrinsicHeight', named: {'child': kid});
  }

  /// Conservative lower-bound width estimate of a rigid sibling in a `Row`
  /// (padding + border + margins + gaps + fixed sizes + conservative glyph width)
  /// so a tight row does not crush a `Flexible` wrappable sibling below its
  /// CSS Flexbox §4.5 `min-width: auto`.
  double _estMinRigidSiblingW(Node o) {
    final mH = _pxOf(o, 'margin-left') + _pxOf(o, 'margin-right');
    final w = _bb(o, 'width', horizontal: true);
    if (w != null && w.isPx) return w.px + mH;
    if (o.tag == 'svg') {
      final sw = _svgAttrSize(o, attrsOnly: true).$1;
      if (sw != null) return sw + mH;
    }
    if (_verticalLineWidth(o) case final line?) return line + mH;
    final frameH = (_padding(o) + _border(o)).h;
    final kids = _inFlow(o);
    if (kids.isEmpty) return frameH + mH;
    final d = _display(o);
    final isRow = (d == 'flex' || d == 'inline-flex') && !_columnFlex(o);
    if (isRow) {
      final g = _gap(o['column-gap']);
      var sum = frameH + g * math.max(0, kids.length - 1);
      for (final c in kids) {
        if (c is Node) {
          sum += _estMinRigidSiblingW(c);
        } else {
          final fs = px((o.text ?? _inheritedText(o))['font-size']) ?? 14;
          sum += (c as Run).text.trim().length * fs * 0.50;
        }
      }
      return sum + mH;
    }
    final txt = Emitter._textOf(o).trim();
    final fs = px((o.text ?? _inheritedText(o))['font-size']) ?? 14;
    final icons = o.elementKids.where((c) => c.tag == 'svg' || c.tag == 'img' || c.tag == 'icon').length * 16.0;
    return frameH + icons + txt.length * fs * 0.50 + mH;
  }

  static bool _verticalOnlyConstraints(X? constraints) {
    if (constraints is! Call || constraints.name != 'BoxConstraints' || constraints.pos.isNotEmpty) return false;
    return !constraints.named.containsKey('minWidth') && !constraints.named.containsKey('maxWidth');
  }

  /// Whether [kid] is as wide as its content whatever width it is offered:
  /// an [IntrinsicWidth], or a box of a stated width, under wrappers that
  /// pass the width through.
  bool _contentWide(X kid) => switch (kid) {
    Ref r => _contentWide(r.body),
    Named d when !options.referenceOnly => _contentWide(d.inner),
    Call c when c.name == 'IntrinsicWidth' || c.name == 'ShrinkWidth' => true,
    // As wide as it can be is as wide as the room.
    Call c
        when !options.referenceOnly &&
            const {'SizedBox', 'Container'}.contains(c.name) &&
            (c.named['width']?.render(true).contains('double.infinity') ?? false) =>
      false,
    Call c when c.name == 'SizedBox' =>
      c.named['width'] != null || (!options.referenceOnly && c.named['child'] != null && _contentWide(c.named['child']!)),
    Call c
        when !options.referenceOnly &&
            c.name == 'ConstrainedBox' &&
            c.named['child'] != null &&
            _verticalOnlyConstraints(c.named['constraints']) =>
      _contentWide(c.named['child']!),
    Call c when c.name == 'Container' =>
      c.named['width'] != null ||
          (!options.referenceOnly &&
              c.named['alignment'] == null &&
              c.named['child'] != null &&
              _contentWide(c.named['child']!)),
    Call c when !options.referenceOnly && c.name == 'Align' =>
      c.named['widthFactor'] != null && c.named['child'] != null && _contentWide(c.named['child']!),
    Call c when !options.referenceOnly && const {'Text', 'Text.rich', 'RotatedBox', 'Image', 'Image.memory', 'SvgPicture.string'}.contains(c.name) =>
      true,
    Call c when !options.referenceOnly && c.name == 'Row' && c.named['mainAxisSize']?.render(true) == 'MainAxisSize.min' =>
      true,
    // As wide as its widest line; and an `IntrinsicWidth` misses its spacing.
    Call c when !options.referenceOnly && c.name == 'Wrap' => c.named['spacing'] != null && c.named['alignment'] == null,
    Call c when !options.referenceOnly && c.name == 'ShaderMask' =>
      c.named['child'] != null && _contentWide(c.named['child']!),
    Call c
        when !options.referenceOnly &&
            c.name == 'Column' &&
            c.named['crossAxisAlignment']?.render(true) == 'CrossAxisAlignment.start' &&
            c.named['children'] is ListX =>
      // An `IntrinsicWidth` also asks for its depth at the width it takes.
      (c.named['children'] as ListX).items.every(_contentWide) && _answersItsDepth(c),
    Call c when !options.referenceOnly && c.name == 'Stack' && c.named['children'] is ListX =>
      () {
        final nonPos = [
          for (final item in (c.named['children'] as ListX).items)
            if (item is! Call || (item.name != 'Positioned' && item.name != 'Positioned.fill')) item,
        ];
        return nonPos.length == 1 && _contentWide(nonPos.single);
      }(),
    Call c when _widthThrough.contains(c.name) => c.named['child'] != null && _contentWide(c.named['child']!),
    _ => false,
  };

  /// Whether [kid] answers as its least width all it is as wide as: an
  /// [IntrinsicWidth], a box of a stated width or a single word, under wrappers
  /// that pass the width through.
  bool _wholeAtLeast(X kid) => switch (kid) {
    Ref r => _wholeAtLeast(r.body),
    Named d => _wholeAtLeast(d.inner),
    Call c when c.name == 'IntrinsicWidth' => true,
    Call c when c.name == 'Text' =>
      c.pos.length == 1 && c.pos.single is Lit && RegExp(r"^'[^\s\\$]*'$").hasMatch((c.pos.single as Lit).code),
    Call c when c.named['width'] != null => !c.named['width']!.render(true).contains('double.infinity'),
    Call c when const {'Row', 'Column'}.contains(c.name) && c.named['children'] is ListX =>
      (c.named['children'] as ListX).items.every(_wholeAtLeast),
    Call c
        when const {'Align', 'Container', 'SizedBox'}.contains(c.name) || _widthThrough.contains(c.name) =>
      c.named['child'] != null && _wholeAtLeast(c.named['child']!),
    _ => false,
  };

  /// Whether [x] has a `Row` that parts the width it is handed, and so cannot
  /// stand where that has no end, with nothing round it that gives it one.
  bool _partsWidth(X x) {
    if (x is Ref) return _partsWidth(x.body);
    if (x is Call) {
      if (const {'Flexible', 'Expanded', 'Spacer'}.contains(x.name)) return true;
      final width = x.named['width']?.render(true);
      if (const {'IntrinsicWidth', 'ShrinkWidth', 'FlexLine', 'Tracks', 'TableBox', 'InlineFlow', 'Positioned'}
              .contains(x.name) ||
          (width != null && !width.contains('double.infinity'))) {
        return false;
      }
      // A `Row` as wide as its content hands a loose `Flexible` no more than
      // it asks for, and in a width with no end just that.
      final loose = !options.referenceOnly &&
          x.name == 'Row' &&
          x.named['mainAxisSize']?.render(true) == 'MainAxisSize.min' &&
          !_hasTightFlex(x);
      if (x.name == 'Column' || loose) {
        // What parts a column's height is one of its own children.
        var found = false;
        (x.named['children'] ?? const Lit('')).visitChildren((c) {
          final own = c is Ref ? c.body : c;
          final flexes = own is Call && const {'Flexible', 'Expanded', 'Spacer'}.contains(own.name);
          found = found || (flexes ? own.named['child'] != null && _partsWidth(own.named['child']!) : _partsWidth(c));
        });
        return found;
      }
    }
    var found = false;
    x.visitChildren((c) => found = found || _partsWidth(c));
    return found;
  }

  /// Whether a child of the `Row` [x] fills its share of it.
  static bool _hasTightFlex(Call x) {
    var found = false;
    (x.named['children'] ?? const Lit('')).visitChildren((c) {
      final own = c is Ref ? c.body : c;
      found = found || own is! Call || const {'Expanded', 'Spacer'}.contains(own.name);
    });
    return found;
  }

  /// Whether [kid] is as wide as the room it is offered: a ratio, under
  /// wrappers that pass the width through.
  bool _takesOffer(X kid) => switch (kid) {
    Ref r => _takesOffer(r.body),
    Call c when c.name == 'AspectRatio' => true,
    Call c when c.name == 'SizedBox' && c.named['width']?.render(true) == 'double.infinity' => true,
    Call c
        when !options.referenceOnly &&
            c.name == 'ConstrainedBox' &&
            c.named['child'] != null &&
            _verticalOnlyConstraints(c.named['constraints']) =>
      _takesOffer(c.named['child']!),
    Call c when c.name == 'Compressible' || _widthThrough.contains(c.name) =>
      c.named['child'] != null && _takesOffer(c.named['child']!),
    _ => false,
  };

  static const _widthThrough = {
    'Padding', 'DecoratedBox', 'ClipRect', 'ClipRRect', 'ClipPath', 'Opacity', 'Semantics', 'ExcludeSemantics', //
    'KeyedSubtree', 'DefaultTextStyle', 'DefaultTextStyle.merge', 'ColoredBox', 'MouseRegion', 'Transform', //
    'Transform.translate', 'Transform.scale', 'Transform.rotate', 'FractionalTranslation', 'SnappedPicture', //
    'StateOwner', 'StateToggle', 'HtmlLink', 'HtmlAnchorTarget', 'HtmlFormScope', 'HtmlFormField', //
    'FocusableActionDetector', 'AnimatedScale', 'AnimatedOpacity', 'IntrinsicHeight', 'LineBox', 'GestureDetector',
  };

  static const _heightThrough = {
    'Padding', 'DecoratedBox', 'ClipRect', 'ClipRRect', 'ClipPath', 'Opacity', 'Semantics', 'ExcludeSemantics', //
    'KeyedSubtree', 'Transform', 'Transform.translate', 'Transform.scale', 'Transform.rotate', 'FractionalTranslation', //
    'ConstrainedBox', 'IntrinsicWidth', 'ShrinkWidth', 'Spill', 'DefaultTextStyle', 'DefaultTextStyle.merge', //
    'ColoredBox', 'MouseRegion', 'SnappedPicture', 'StateOwner', 'StateToggle', 'HtmlLink', 'HtmlAnchorTarget', //
    'HtmlFormScope', 'HtmlFormField', 'FocusableActionDetector', 'AnimatedScale', 'AnimatedOpacity', 'GestureDetector',
  };
  static const _contentTallWidgets = {
    'Text', 'Text.rich', 'RichText', 'InlineFlow', 'FlexLine', 'Row', 'Wrap', 'IntrinsicHeight', 'Tracks', 'LineBox', //
    'TableBox', 'TableCaptions', 'Table', 'SvgPicture.string', 'Image', 'Image.memory', 'RotatedBox',
  };

  /// Whether anything lays [n] out on its first baseline: up from [n] while
  /// its box is the one its parent's baseline is taken from (the first in a
  /// block flow, a flex or grid container's first item), a line of text it
  /// stands in, a flex or grid container that aligns items on baselines, or
  /// a table (css-align-3 9.1, css-flexbox-1 8.5).
  bool _baselineUsed(Node n) {
    for (var c = n; ;) {
      final p = c.parent;
      if (p == null) return false;
      final d = _display(p);
      final inFlow = _inFlow(p).where((k) => k is! Run || k.text.trim().isNotEmpty);
      if (const {'block', 'flow-root', 'list-item'}.contains(d) || _columnFlex(p)) {
        if (_display(c).startsWith('inline')) {
          // Inside a flex column, inline-level items are blockified (CSS
          // Flexbox §4) and never stand on an inline line baseline. Inside a
          // block container, a standalone `inline-flex` box with no adjacent
          // inline sibling whose own height meets/exceeds the parent strut is
          // lowered outside `InlineFlow` (`Align`), so its baseline is unused.
          if (options.referenceOnly) return true;
          if (!_columnFlex(p)) {
            final list = inFlow.toList();
            final idx = list.indexWhere((k) => identical(k, c));
            final prevInline = idx > 0 && _inlineLike(list[idx - 1]);
            final nextInline = idx >= 0 && idx + 1 < list.length && _inlineLike(list[idx + 1]);
            if (prevInline || nextInline) return true;
            // Standalone inline-flex in a block: `_text` emits `Align` (not
            // `InlineFlow`) only when both ascent and descent cover the parent
            // strut. A bottom-baseline atom or row inline-flex starting with a
            // replaced svg/img drops into `InlineFlow` and needs its true CSS
            // baseline (CSS Flexbox §8.5).
            if (_baselineAtBottom(c)) return true;
            if (_isFlexBox(c) &&
                !(c['flex-direction'] ?? 'row').startsWith('column') &&
                c['align-items'] != 'baseline') {
              final first = _inFlow(c).whereType<Node>().firstOrNull;
              if (first != null && (first.tag == 'svg' || first.tag == 'img')) return true;
              // So does one starting with a box that holds no text, a dot,
              // where its line is an `InlineFlow`.
              if (first != null &&
                  Emitter._textOf(first).trim().isEmpty &&
                  !_coversStrut(c, p.text ?? _inheritedText(p))) {
                return true;
              }
            }
            final pStrut = _lineHeightPx(p.text ?? _inheritedText(p));
            final cOwn = (_padding(c) + _border(c)).v + _lineHeightPx(c.text ?? _inheritedText(c));
            if (cOwn < pStrut - 0.5) return true;
          }
        }
      } else if (const {'flex', 'inline-flex', 'grid', 'inline-grid'}.contains(d)) {
        if ((p['align-items'] ?? '').contains('baseline')) return true;
        if (inFlow.any((k) => k is Node && (k['align-self'] ?? '').contains('baseline'))) return true;
      } else {
        return true;
      }
      if (!identical(inFlow.firstOrNull, c)) return false;
      c = p;
    }
  }

  /// Whether a box round [n] of a stated width stands where its depth is
  /// asked for at a greater one (a `ConstrainedBox` passes the question on as
  /// it is), so that it may be given less depth than its text takes.
  bool _depthMisread(Node n) {
    for (var c = n.parent; c != null; c = c.parent) {
      if (_isAbs(c) || (_bb(c, 'height', horizontal: false)?.isPx ?? false)) return false;
      final most = _bb(c, 'max-width', horizontal: true);
      if ((_bb(c, 'width', horizontal: true)?.isPx ?? false) || (most?.isPx ?? false)) {
        return _hasIntrinsicMeasuringAncestor(c, inCells: false);
      }
    }
    return false;
  }

  /// Whether any ancestor of [n] may query intrinsic width or height (where
  /// Flutter's `LayoutBuilder` throws). [inCells]: or is a `FlexLine`, which
  /// tries its cells before it lays them out, at the width they get.
  bool _hasIntrinsicMeasuringAncestor(Node n, {bool inCells = true}) {
    if (_baselineAsked(n)) return true;
    for (var c = n; ;) {
      if (_isAbs(c)) return false;
      final p = c.parent;
      if (p == null) return false;
      if (inCells && (_measuring[p] ?? false)) return true;
      final d = _display(p);
      if (d == 'table' ||
          d == 'table-row' ||
          d == 'table-cell' ||
          d == 'inline-block' ||
          d == 'inline-flex' ||
          d == 'inline-grid' ||
          d == 'grid') {
        return true;
      }
      if (d == 'flex') {
        if (!_columnFlex(p)) {
          // A horizontal flex container without a fixed px height may emit
          // `IntrinsicHeight` (when stretching) or stay `FlexLine` (querying
          // intrinsics); a non-plain flex row also queries intrinsics.
          final ph = _bb(p, 'height', horizontal: false);
          if (ph == null || !(options.referenceOnly ? ph.isPx : ph.isFixed) || !_plainRowNodes.contains(p)) return true;
        } else {
          final self = _bare(c['align-self']);
          final eff = (self == null || self == 'auto') ? _bare(p['align-items']) : self;
          if (eff != null && eff != 'normal' && eff != 'stretch') return true;
        }
      }
      final pw = _bb(p, 'width', horizontal: true);
      if (pw != null && const {'min-content', 'max-content', 'fit-content'}.contains(pw.keyword)) return true;
      c = p;
    }
  }

  /// Whether an ancestor of [n] may ask it for its greatest intrinsic width: a
  /// box as wide as its content (a table, an auto track, an inline box, a
  /// float, an item a column does not stretch) or a line that is no `Row`,
  /// which measures its items. Taken to be so of any box not known not to be.
  bool _hasMaxIntrinsicAncestor(Node n) {
    // An item as wide as its content is asked for that but where what is built
    // of it takes no more by itself ([_contentWide]).
    bool passes(Node c) => identical(c, n) || (identical(c, n.parent) && _holdsLineAlone(c, n));
    for (var c = n; ;) {
      final w = _bb(c, 'width', horizontal: true);
      if (w != null && w.isPx) return false;
      if (w != null && w.keyword != null && !w.isAuto) return true;
      final p = c.parent;
      if (p == null) return false;
      if (_isAbs(c)) return (c['left'] ?? 'auto') == 'auto' || (c['right'] ?? 'auto') == 'auto';
      final d = _display(c);
      if ((c['float'] ?? 'none') != 'none' || d.startsWith('inline') || d.startsWith('table')) return true;
      final pd = _display(p);
      // A block fills its container between auto margins; an item stretched
      // across a line, or in a grid's cell, no longer does.
      if ((c['margin-left'] == 'auto' || c['margin-right'] == 'auto') &&
          !const {'block', 'flow-root', 'list-item'}.contains(pd)) {
        return true;
      }
      if (pd == 'flex') {
        if (_columnFlex(p)) {
          final self = _bare(c['align-self']);
          final own = self == null || self == 'auto' || self == 'normal' ? _bare(p['align-items']) : self;
          if (own != null && own != 'stretch' && own != 'normal') return true;
        } else if ((p['flex-wrap'] ?? 'nowrap') != 'nowrap') {
          // A wrapping horizontal flex parent (whether `FlexLine` or stock
          // `Wrap` wrapping auto-width children in `IntrinsicWidth`) measures
          // children's max intrinsic width.
          return true;
        } else if (!_plainRowNodes.contains(p) || !(_plainExpandedNodes.contains(c) || passes(c))) {
          // A line given its own width measures no item that starts from
          // nothing and may come to nothing (css-flexbox-1 9.2 step 3 A, 4.5).
          return !((_num(c['flex-grow']) ?? 0) > 0 && _basisZero(c) && _leastZero(c, row: true) && _widthFromAbove(p));
        }
      } else if (pd == 'grid') {
        final js = _bare(c['justify-self']) ?? _bare(p['justify-items']);
        if (js != null && js != 'stretch' && js != 'normal' && js != 'auto') return true;
        final gtc = (p['grid-template-columns'] ?? 'none').trim();
        final tracks = _Grid._plainGridTracks(gtc, allowSingle: true);
        if (gtc != 'none' && (tracks == null || !tracks.every((t) => t.kind == 'px' || (t.kind == 'fr' && t.minZero)))) {
          return true;
        }
      } else if (!const {'block', 'flow-root', 'list-item'}.contains(pd)) {
        return true;
      }
      c = p;
    }
  }

  /// Whether something laid out over or under the wrapping line [n], in a box
  /// as wide as its content, asks for more width than [items] and the gaps
  /// between them: that box is then as wide with the gaps as without.
  bool _widerBeside(Node n, List<Kid> items, double gap) {
    final own = [for (final k in items) _widestItem(k, n, own: true)];
    if (own.contains(null)) return false;
    // A font reckoned a little too wide here and too narrow there.
    final takes = own.nonNulls.fold(gap * (items.length - 1), (a, w) => a + w) * 1.05 + 4;
    var frame = 0.0;
    for (var c = n; ;) {
      final p = c.parent;
      if (p == null || _isAbs(c)) return false;
      final blocks = const {'block', 'flow-root', 'list-item'}.contains(_display(p));
      if (!blocks && !_columnFlex(p)) return false;
      frame += (_padding(c) + _border(c)).h + _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
      for (final k in _inFlow(p)) {
        if (identical(k, c) || k is! Node || k.hasSlot || k.slotExpr != null || (blocks && _inlineLike(k))) continue;
        final w = _naturalItemW(k);
        if (w != null && w * 0.95 >= takes + frame) return true;
      }
      if (_isFlexBox(p) && !_columnFlex(p)) return false;
      c = p;
    }
  }

  /// Whether [c], a block shrinking in a `Row` round the wrapping line [line],
  /// is built as no more than the line, or as a column that stretches neither
  /// it nor the text beside it ([_Flow._plainFlow]).
  bool _holdsLineAlone(Node c, Node line) {
    if (_isFlexBox(c) || _display(c).contains('grid') || c.tag == 'button') return false;
    final kids = [
      for (final k in _inFlow(c))
        if (k is Node || (k as Run).text.trim().isNotEmpty) k,
    ];
    if (kids.length == 1) return (_absAt[c]?.isEmpty ?? true) && !_clips(c);
    return _shrinkWrapped(c) && kids.every((k) => k is Node && _startsInColumn(k, c));
  }

  /// Whether [k] looks the same in a box no wider than it takes as in the room
  /// of [box]: text, or a wrapping line, set from its start edge in a box that
  /// draws nothing.
  bool _startsInColumn(Node k, Node box) =>
      _fillsAsText(k, box) ||
      (_isFlexBox(k) &&
          !_columnFlex(k) &&
          k['flex-wrap'] == 'wrap' &&
          const {'normal', 'flex-start', 'start', 'left'}.contains(k['justify-content'] ?? 'normal') &&
          !_rtl(k) &&
          k.tag != 'a' &&
          !const {'button', 'label', 'summary'}.contains(k.tag) &&
          _unseenBox(k));

  /// Whether the line [n] of [items], as wide as its content, looks the same as
  /// a `Wrap`, which where it takes more than one line is as wide as the widest
  /// of them, and not as the room it was offered (css-flexbox-1 9.9.1): it
  /// takes one alone, or nothing shows where it ends.
  bool _endsUnseen(Node n, List<Kid> items, double gap) {
    if (_lineRoom(n, own: true) == double.infinity || _fitsInOwnFont(n, items, gap)) return true;
    for (var c = n; ;) {
      if (_widthFromAbove(c, forLayout: true)) return true;
      final p = c.parent;
      if (p == null || _isAbs(c) || !_unseenBox(c)) return false;
      if (_isFlexBox(p) && !_columnFlex(p)) {
        if ((p['flex-wrap'] ?? 'nowrap') != 'nowrap') return false;
        final beside = [
          for (final k in _inFlow(p))
            if (k is Node || (k as Run).text.trim().isNotEmpty) k,
        ];
        final along = p['justify-content'] ?? 'normal';
        if (const {'normal', 'flex-start', 'start', 'left'}.contains(along) || beside.length == 1) {
          if (!identical(beside.last, c)) return false;
        } else if (along == 'space-between' && beside.length == 2 && identical(beside.first, c)) {
          return _widthFromAbove(p, forLayout: true);
        } else {
          return false;
        }
      } else if (!_columnFlex(p) && !const {'block', 'flow-root', 'list-item'}.contains(_display(p))) {
        return false;
      }
      c = p;
    }
  }

  static int _gcd(int a, int b) => b == 0 ? a : _gcd(b, a % b);

  static List<int>? _rationalScale(List<double> weights) {
    if (weights.isEmpty) return const [];
    for (final g in weights) {
      if (g <= 0 || !g.isFinite) return null;
    }
    for (final scale in const [1, 2, 4, 5, 10, 20, 25, 50, 100]) {
      var ok = true;
      final raw = <int>[];
      for (final g in weights) {
        final v = g * scale;
        final r = v.round();
        if (r <= 0 || (v - r).abs() > 1e-4) {
          ok = false;
          break;
        }
        raw.add(r);
      }
      if (!ok) continue;
      var d = raw.first;
      for (final r in raw.skip(1)) {
        d = _gcd(d, r);
      }
      final reduced = [for (final r in raw) r ~/ d];
      if (reduced.every((r) => r <= 1000)) return reduced;
    }
    return null;
  }

  /// Scales positive rational flex weights (e.g. `1, 1, 1, 0.85` -> `20, 20, 20, 17`)
  /// to exact GCD-reduced positive integers for Flutter's `Expanded(flex: ...)`.
  /// Returns null if any weight is non-positive or cannot be represented within
  /// `1e-4` using a small denominator (max integer weight `<= 1000`).
  static Map<Node, int>? _rationalFlexWeights(Iterable<(Node, double)> pairs) {
    final list = pairs.toList();
    if (list.isEmpty) return const {};
    final reduced = _rationalScale([for (final (_, g) in list) g]);
    if (reduced == null) return null;
    return {for (var i = 0; i < list.length; i++) list[i].$1: reduced[i]};
  }
}

/// Whether a `Row` holds what it cannot make narrower, the room that leaves for
/// the rest, and whether each of those has the least its content asks for.
typedef _Holds = ({FitFact fact, _Room? left, bool least});

/// A width in the narrowest window, there with the text set larger, and in the
/// window the page was read in.
typedef _Room = ({double now, double large, double read});

/// How the items of a line share it by weights ([_Flex._sharesByWeight]): how
/// each takes its room, the `flex` of those that give way or grow, and the
/// most px of those that keep their width up to it; or why there is no telling.
typedef _Shares = ({List<_Along> kinds, Map<int, int> flex, Map<int, double> most, String? why});

/// Which lines of text a fraction of a pixel high keep a row from an
/// `IntrinsicHeight` ([_Flex._hasNarrowConstrainedText]).
enum _Lines { any, held, wrapping }

/// How the depth an `IntrinsicHeight` asked of an item of its row bounds a box
/// in it ([_Flex._hasNarrowConstrainedText]).
enum _Depth {
  /// Not at all: a column's child.
  free,

  /// It is laid out at just that: a column of it is left to stand out of it.
  tight,

  /// It is no deeper: an item its line does not stretch.
  most,

  /// In a column that is no deeper or gives what it has left to its items: a
  /// line laid out deeper than it answered overflows that.
  held,
}

/// How a flex item takes the room along its line, read off its declarations
/// alone (css-flexbox-1 9.7).
enum _Along {
  /// At its own size whatever the room: it does not grow, and does not shrink
  /// (`flex-shrink: 0`, a least size at its size, a picture of a stated size,
  /// text that does not wrap, or a line at its items' max-content width).
  rigid,

  /// Grows into a share of the room by its factor alone: a basis of 0 or a
  /// least size of 0.
  grows,

  /// May shrink from its own size.
  shrinks,
}
