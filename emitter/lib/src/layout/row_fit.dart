part of '../emitter.dart';

/// What widths are reckoned under for now. Each is set for one measurement
/// alone, and put back after it ([_RowFit._larger] and those beside it).
class _LayoutProbe {
  /// How much larger than stated text is reckoned.
  double zoom = 1;

  /// The narrowest window rooms are reckoned in.
  double window = 320;

  /// Whether an item is reckoned as wide as itself, and not as the widest in
  /// its place in the list it is in ([_Flex._linesLike]).
  bool alone = false;

  /// Whether text is measured as it is drawn, with no margin for what is not
  /// known of its font.
  bool exactText = false;

  /// Whether a text was so measured of whose font not all is known.
  bool roughText = false;

  /// Whether a room was found that the words in it hold open
  /// ([_RowFit._leastBetween]).
  bool heldOpen = false;

  /// What [_Flex._shrunkRoom] found for an item, by how it was asked: with the
  /// slots round it as they were then, and whether words hold it open.
  final shrunkRooms = Expando<Map<Object, ({Object? round, double? room, bool open})>>('shrunkRoom');

  /// Binding provenance is immutable for a variant. Cache the subtree walk
  /// because a row can be measured at several widths and text sizes.
  final boundText = Expando<bool>('boundText');

  /// The items being lowered as the child of a cell ([_Flex._childOfCell]).
  final cells = Set<Node>.identity();
}

/// Whether a `Row` holds what it cannot make narrower, the room that leaves for
/// the rest, and whether each of those has the least its content asks for.
typedef _Holds = ({FitFact fact, _Room? left, bool least});

/// A width in the narrowest window, there with the text set larger, and in the
/// window the page was read in.
typedef _Room = ({double now, double large, double read});

/// How the items of a line share it by weights ([_RowFit._sharesByWeight]): how
/// each takes its room, the `flex` of those that give way or grow, and the
/// most px of those that keep their width up to it; or why there is no telling.
typedef _Shares = ({List<_Along> kinds, Map<int, int> flex, Map<int, double> most, String? why});

/// Whether a stock `Row` is sure to hold the items of a line: what each asks
/// for, what it is at its least and what they come to together, in the
/// narrowest window and with their text set larger.
extension _RowFit on Emitter {
  /// The reader measured a sample for this subtree. Its live contents may
  /// take any width and may include a LayoutBuilder without intrinsic sizes.
  bool _hasBoundText(Node n) => _probe.boundText[n] ??=
      (n.component?.bind.containsKey('text') ?? false) || n.elementKids.any(_hasBoundText);

  bool _liveRowItem(Kid k) {
    if (_policy.shares != ShareRule.byWeight || k is! Node) return false;
    if (k.hasSlot || k.hasRepeat) return true;
    if (!k.hasSlots && !_hasBoundText(k)) return false;
    return _num(k['flex-shrink']) != 0 || !(_bb(k, 'width', horizontal: true)?.isPx ?? false);
  }

  bool _inHostShell(Node n) => projection?.rootIds.contains(n.id) ?? false;

  /// Reserve the shell's own padding before proving a line fits. Breakpoints
  /// still refer to the viewport, even when a slot has less usable space.
  double _shellRoom(double viewport) {
    final regions = options.hostTarget.regions;
    if (regions == null || _policy.shares != ShareRule.byWeight) return viewport;
    return math.max(0, viewport - math.max(0, _largerWindow - regions.minimumWidth));
  }

  /// Text set at half as large again still leaves a line's one `Flexible` its
  /// longest word beside items that keep their width.
  static const _textScale = 1.5;

  /// The narrowest window text is reckoned larger in.
  static const _largerWindow = 320.0;

  /// How much larger than stated text is reckoned ([_larger]).
  double get _zoom => _probe.zoom;

  /// The narrowest window rooms are reckoned in.
  double get _window => _probe.window;

  /// What [measure] comes to with text set at [_textScale], in its own font, as
  /// a reader may have it: what is stated in px stays as it is.
  T _larger<T>(T Function() measure, {double scale = _textScale}) {
    final was = _probe.zoom;
    // A twentieth to spare: a font not at hand is reckoned as most are.
    _probe.zoom = scale * 1.05;
    try {
      return measure();
    } finally {
      _probe.zoom = was;
    }
  }

  /// What [measure] comes to where the narrowest window is [wide] px.
  T _inWindow<T>(double wide, T Function() measure) {
    final was = _probe.window;
    _probe.window = wide;
    try {
      return measure();
    } finally {
      _probe.window = was;
    }
  }

  /// What [measure] comes to in a window as wide as the page was read in.
  T _asRead<T>(T Function() measure) => _inWindow(double.infinity, measure);

  /// What [measure] comes to with each item as wide as itself, whatever is in
  /// its place in the other entries of the list it is in.
  T _byItself<T>(T Function() measure) {
    final was = _probe.alone;
    _probe.alone = true;
    try {
      return measure();
    } finally {
      _probe.alone = was;
    }
  }

  /// What [measure] comes to with every text as wide as it is drawn, with
  /// nothing to spare; null where the font of one does not say how wide.
  T? _asDrawn<T extends Object>(T Function() measure) {
    final exact = _probe.exactText, rough = _probe.roughText;
    _probe
      ..exactText = true
      ..roughText = false;
    try {
      final found = measure();
      return _probe.roughText ? null : found;
    } finally {
      _probe
        ..exactText = exact
        ..roughText = rough;
    }
  }

  /// What [measure] comes to, and whether a room it found is that which the
  /// words in it hold open ([_leastBetween]).
  (T, bool) _heldOpenIn<T>(T Function() measure) {
    final was = _probe.heldOpen;
    _probe.heldOpen = false;
    try {
      final found = measure();
      return (found, _probe.heldOpen);
    } finally {
      _probe.heldOpen = was;
    }
  }

  /// What [measure] says of [k], an item on the [line], which rests on what is
  /// in it alone, whatever is lowered round it: each room is asked of every
  /// line in it, in every state, so it is kept.
  /// [at]: what else it was asked with that it may rest on.
  T _ofItem<T>(String what, Kid k, Object? at, T Function() measure) {
    final known = _ofItems[k] ??= {};
    final how = (what, at, options, _zoom, _closeText, _probe.exactText);
    final was = _probe.roughText;
    if (known[how] case final kept?) {
      _probe.roughText = was || kept.rough;
      return kept.found as T;
    }
    _probe.roughText = false;
    final found = measure(), rough = _probe.roughText;
    known[how] = (found: found, rough: rough);
    _probe.roughText = was || rough;
    return found;
  }

  static final _ofItems = Expando<Map<Object, ({Object? found, bool rough})>>('ofItem');

  /// The width [k] asks for on the [line], with its margins, in its own font:
  /// [_Flex._widestItem], and the most a grid, a long text or a box of many items may
  /// ask for. Null for what no text tells the width of.
  double? _asksFor(Kid k, Node line, [int depth = 0]) {
    final known = _widestItem(k, line, own: true);
    if (known != null || k is! Node || depth > 8) return known;
    final w = _bb(k, 'width', horizontal: true), d = _display(k);
    // As wide as a box that is as wide as what is in it (css-sizing-3 5.2.1).
    if (w != null && !w.isAuto && !(depth > 0 && _fillsWidth(k))) return null;
    if (_Flex._pictureTags.contains(k.tag) || _Flex._formTags.contains(k.tag) || _Flex._embedTags.contains(k.tag) || d.startsWith('table')) {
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
  (double, double?) _leastInside(Node n, Node line) =>
      _ofItem('least', n, (line, _window, _narrowestWindow, _probe.alone), () => _measureInside(n, line));

  (double, double?) _measureInside(Node n, Node line) {
    if (_verticalLineWidth(n) case final high?) return (0, high);
    if (_Flex._pictureTags.contains(n.tag) || _Flex._formTags.contains(n.tag) || _Flex._embedTags.contains(n.tag)) {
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
      if (_Flex._fitColumns.firstMatch(columns) case final fit?) return (0, double.parse(fit[1] ?? fit[2]!));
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
    (int, int)? stands(Kid k) => switch ((_areaColumns(k, p), starts[k])) {
      (final area?, _) when area.$2 <= tracks.length => area,
      (_, final from?) => (from, math.min(tracks.length, from + _Grid._spanOf(k as Node, tracks.length))),
      _ => null,
    };
    (int, int) over(Kid k) => stands(k) ?? (0, tracks.length);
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

    if (stands(c) == null) {
      final span = _Grid._spanOf(c, tracks.length);
      return [for (var from = 0; from + span <= tracks.length; from++) least(from, from + span)].reduce(math.min);
    }
    final (from, to) = over(c);
    final share = least(from, to);
    final own = to - from == 1 && tracks[from].kind == 'fr' && !tracks[from].minZero ? between[items.indexOf(c)].$1 : 0.0;
    _probe.heldOpen |= own > share;
    return math.max(share, own);
  }

  /// Whether every run of text in [k] is one word.
  static bool _oneWordEach(Kid k) => k is Run
      ? !k.text.trim().contains(RegExp(r'\s'))
      : (k as Node).kids.every(_oneWordEach);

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

  /// What the line round it leaves a `Flexible` or `Expanded` child of a stock
  /// `Row` being written, with its margins ([_rowHolds]).
  static final _stockSlots = Expando<_Room>('stockSlot');

  double _slotWidth(_Room slot) => _zoom != 1 ? slot.large : (_window.isInfinite ? slot.read : slot.now);

  /// The width of [n], a box of [stated] px, in the slot it has on a stock
  /// `Row`, which may leave it less.
  double _heldWidth(Node n, double stated) => switch (_stockSlots[n]) {
    final slot? => math.max(0, math.min(stated, _slotWidth(slot) - _pxOf(n, 'margin-left') - _pxOf(n, 'margin-right'))),
    null => stated,
  };

  /// Those children that are handed the least width their content asks for,
  /// whatever the room ([_slotHoldsLeast]).
  static final _leastSlots = Expando<bool>('leastSlot');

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
      if (p == null || _inHostShell(c) || _isAbs(c) || _isScrollContainer(c)) return false;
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

  /// Whether the line [n] is laid out in a width that ends somewhere, which a
  /// `Flexible` in it has to have.
  bool _widthEnds(Node n) {
    for (var c = n; ;) {
      for (final p in const ['width', 'max-width']) {
        if (_bb(c, p, horizontal: true)?.isPx ?? false) return true;
      }
      if (_inHostShell(c)) return true;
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

  /// Whether [n] stands in a cell of a table, whose columns ask it how wide it
  /// is.
  static bool _inTableCell(Node n) {
    for (Node? c = n; c != null; c = c.parent) {
      if ((c['width'] ?? 'auto') != 'auto') return false;
      if (c['display'] == 'table-cell' || c.tag == 'td' || c.tag == 'th') return true;
    }
    return false;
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
    if (rigid.any((entry) => _liveRowItem(entry.$1))) {
      return (fact: FitFact.unknown, left: null, least: false);
    }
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
    final ((large, leftLarge), open) = _heldOpenIn(() => _larger(at));
    final least = rigid.every((e) => e.$2 == null && _asksWhole(e.$1, n)) && _slotHoldsLeast(n, asked: asked);
    // What its words hold open is narrowest where they come to its share, at a
    // size between the two.
    final between = open && !least && now.and(large) == FitFact.proven ? _larger(at, scale: 1.25).$1 : large;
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
  /// [kinds] is how each takes its room by what it declares ([_Flex._flexAlong]).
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
      final wide = most != null && most.isPx ? math.min(w ?? double.infinity, most.px + margins(i)) : w;
      return wide == null || wide.isFinite ? wide : null;
    }

    // What gives up none of its width.
    bool fixed(int i) => switch (items[i]) {
      final Node k =>
        !_givesUpWidth(k) &&
            ((_bb(k, 'width', horizontal: true)?.isPx ?? false) ||
                _Flex._pictureTags.contains(k.tag) ||
                Emitter._textOf(k).trim().isEmpty),
      _ => false,
    };

    if (items.any(_liveRowItem)) {
      // Prove the fixed siblings first. A Flutter Flexible receives the
      // *remaining* constraints on each build, including after rotation.
      final next = [
        for (final i in all)
          if (kinds[i] == _Along.grows) _Along.grows
          else if (_liveRowItem(items[i])) _Along.shrinks
          else _Along.rigid,
      ];
      if (_rowHolds(n, items, next, const {}, gap).fact != FitFact.proven) {
        for (final i in all) {
          if (next[i] == _Along.rigid && !fixed(i)) next[i] = _Along.shrinks;
        }
        if (_rowHolds(n, items, next, const {}, gap).fact != FitFact.proven) {
          return no('rigid-overflow');
        }
      }
      return (
        kinds: next,
        flex: {
          for (final i in all)
            if (next[i] == _Along.grows)
              i: math.max(1, (_num((items[i] as Node)['flex-grow']) ?? 1).round())
            else if (next[i] == _Along.shrinks) i: 1,
        },
        most: const {},
        why: null,
      );
    }

    // The least the CSS line leaves it: no more than what is in it, whatever
    // width it states (css-flexbox-1 4.5).
    double floor(int i) => switch (items[i]) {
      _ when fixed(i) => double.infinity,
      final Node k when _leastZero(k, row: true) => sides(i),
      final Node k when _givesUpWidth(k) && (_bb(k, 'min-width', horizontal: true)?.isAuto ?? true) =>
        (_contentLeastWidth(k) ?? 0) + margins(i),
      final Node k => (_leastWidth(k, measured: true) ?? _minContentFloor(k, flexOrGridItem: true)) + margins(i),
      final Run r => _longestWord(r.text, t, node: n),
    };

    // The least it asks for when it is measured, whatever the line leaves it.
    double told(int i) => switch (items[i]) {
      final Node k when !fixed(i) && _leastZero(k, row: true) =>
        math.max(sides(i), (_contentLeastWidth(k) ?? 0) + margins(i)),
      _ => floor(i),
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
    // The width of each of its [own] before the line shares its room
    // (css-flexbox-1 9.7).
    double? base(int i, List<double?> own) {
      if (!grow.contains(i)) return own[i];
      final k = items[i] as Node;
      if (_basisZero(k)) return sides(i);
      final basis = _bb(k, 'flex-basis', horizontal: true);
      return basis != null && basis.isPx ? basis.px + margins(i) : own[i];
    }

    // What each asks for in the window the page was read in, where a share of it
    // is more than in the narrowest. A line with no room for the little more its
    // text is reckoned at than it is drawn may have room for the text.
    List<double?> asksRead() {
      List<double?> each() => _asRead(() => [for (final i in all) asks(i)]);
      final spared = each();
      return gaps + sum([for (final i in all) base(i, spared)], all) <= read ? spared : _asDrawn(each) ?? spared;
    }

    final ownRead = asksRead(), mineRead = _byItself(asksRead);

    double factor(int i, String prop, double none) => switch (items[i]) {
      final Node k => _num(k[prop]) ?? none,
      _ => none,
    };
    List<double>? settled(List<double?> own) {
      final from = [for (final i in all) base(i, own)];
      if (from.contains(null)) return null;
      final floors = under(own, floor), cut = under(own, words);
      // One that keeps a width no text tells of.
      if (floors.any((w) => w.isInfinite)) return null;
      // Rather than stand out of the line, it cuts what it may.
      final short = sum(floors, all) - (read - gaps), able = sum(floors, all) - sum(cut, all);
      if (short > 0 && able > 0) return [for (final i in all) floors[i] - math.min(1, short / able) * (floors[i] - cut[i])];
      return _settledWidths(
        [for (final w in from) w!],
        floors,
        read - gaps,
        grow: [for (final i in all) grow.contains(i) ? factor(i, 'flex-grow', 0) : 0],
        shrink: [for (final i in all) factor(i, 'flex-shrink', 1)],
        frames: [for (final i in all) sides(i)],
      );
    }

    // The weights are for the widths of this line alone, whatever the others of
    // its list hold.
    Map<int, int> weights(Iterable<int> of, List<double> widths) {
      final at = [...of]..sort();
      Map<int, int> as(List<int> shares) => {for (final (j, i) in at.indexed) i: shares[j]};
      final others = all.difference({...at}), kept = gaps + sum(mineRead, others), free = read - kept;
      // The part of the line its longest word takes: as it was read, in the
      // narrowest window, and with larger text.
      List<double> parts(List<double?> wide, double room, double zoom) {
        final open = room - gaps - sum(wide, others);
        return [
          for (final i in at) open <= 0 ? double.infinity : ((wide[i]! - sides(i)) * zoom + sides(i) + 0.5) / open,
        ];
      }

      // One that has all the width it asks for would wrap in any less.
      bool full(int i) => !grow.contains(i) && widths[i] >= mineRead[i]! - 0.01;
      final word = under(mine, words);
      final whole = [parts(word, read, 1), parts(word, now, 1), if (large > 0) parts(leastLarge, large, 1)];
      Map<int, int> near() {
        // Each has its longest word whole, there too where all can, and its
        // width, or as good as that where it is short of what it asks for. A
        // line as wide as its items is asked how wide that is, to the pixel.
        for (var all = whole.length; knownW && all > 0; all--) {
          for (final slip in const [0.0, 0.01, 0.02, 0.05]) {
            final need = [
              for (final (j, i) in at.indexed)
                whole.take(all).fold(widths[i] * (full(i) ? 1 : 1 - slip), (a, p) => math.max(a, p[j] * free)),
            ];
            if (need.fold(0.0, (a, w) => a + w) <= free * 0.997) return as(_Flex._flexShares(need, free)!);
          }
        }
        return as([for (final i in at) math.max(1, widths[i].ceil())]);
      }

      final shares = near();
      if (!open && !_inTableCell(n)) return shares;
      // A cell that is as wide as its words, at the least, asks the line for
      // that: its shares make as much of each as of the widest of them, one the
      // line may leave less than its words too.
      final floors = under(mine, told), weight = shares.values.fold(0, (a, w) => a + w);
      if (at.any((i) => floors[i].isInfinite)) return shares;
      final asked = shares.entries.fold(0.0, (a, e) => math.max(a, floors[e.key] / e.value)) * weight;
      if (kept + asked <= math.max(read, kept + sum(floors, at)) + 1) return shares;
      return as([for (final i in at) math.max(1, floors[i].ceil())]);
    }

    List<_Along> giving(Set<int> gives) => [
      for (final i in all) grow.contains(i) ? _Along.grows : (gives.contains(i) ? _Along.shrinks : _Along.rigid),
    ];

    final asRead = settled(ownRead);
    // One of a stated width that the line makes narrower as it is read gives way
    // too.
    final squeezed = {
      if (asRead != null && split == null)
        for (final i in single)
          if (asRead[i] < ownRead[i]! - 0.5) i,
    };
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
        if (gaps + sum(ownRead, all) <= read)
          for (final i in phrases) {i},
        phrases.toSet(),
        for (var m = 1; m <= single.length; m++) {...phrases, ...single.take(m)},
        if (split != null) ...[
          {for (final i in all) if (i < split) i},
          {for (final i in all) if (i >= split) i},
        ],
      ].map((s) => {...s, ...squeezed}).where((s) => s.isNotEmpty && oneSide(s));
      final gives = open && whole(all)
          ? const <int>{}
          : sets.where(holds).firstOrNull ??
                sets.where((s) => holds(s, breaks: true)).firstOrNull ??
                (split == null ? all : null);
      if (gives == null) return no('auto-margin-between');
      if (gives.length < 2) return (kinds: giving(gives), flex: {for (final i in gives) i: 1}, most: const {}, why: null);
      final widths = _byItself(() => settled(mineRead));
      if (widths == null) return no('unknown-item-width');
      return (kinds: giving(gives), flex: weights(gives, widths), most: const {}, why: null);
    }

    // Beside what grows the others keep their width, which is all they ask for
    // or, where larger text would leave the line short, the most there is for
    // them. Where they have less than that in the window the page was read in,
    // all give way.
    Map<int, double>? most;
    if (asRead != null && rest.any((i) => asRead[i] < ownRead[i]! - 0.5)) {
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
        : {
            ...phrases,
            ...squeezed,
            if (!kept(rest.difference({...phrases, ...squeezed}), {...phrases, ...squeezed, ...grow})) ...single,
          };
    if (gives.isEmpty && grow.length == 1) {
      return (kinds: giving(gives), flex: {grow.single: 1}, most: most ?? const {}, why: null);
    }
    final widths = _byItself(() => settled(mineRead));
    if (gives.isEmpty && grow.every((i) => _basisZero(items[i] as Node))) {
      final parts = {for (final i in grow) i: factor(i, 'flex-grow', 0)};
      final whole = _Flex._rationalFlexWeights([for (final e in parts.entries) (items[e.key] as Node, e.value)]);
      final one = widths == null ? null : widths[grow.first] / parts[grow.first]!;
      if (whole != null && (one == null || grow.every((i) => (widths![i] - one * parts[i]!).abs() < 1))) {
        return (kinds: giving(gives), flex: {for (final i in grow) i: whole[items[i]]!}, most: most ?? const {}, why: null);
      }
    }
    if (widths == null) return no('unknown-item-width');
    return (kinds: giving(gives), flex: weights({...grow, ...gives}, widths), most: most ?? const {}, why: null);
  }

  /// The widths items of the [base] ones come to in [room]: what is left over
  /// goes by the factors of [grow], what is missing comes off by those of
  /// [shrink] and the size within the [frames], and none is under its [least]
  /// (css-flexbox-1 9.7).
  static List<double> _settledWidths(
    List<double> base,
    List<double> least,
    double room, {
    required List<double> grow,
    required List<double> shrink,
    required List<double> frames,
  }) {
    final to = [for (final (i, w) in base.indexed) math.max(w, least[i])];
    final grows = to.fold(0.0, (a, w) => a + w) < room;
    final factor = [for (final (i, w) in base.indexed) grows ? grow[i] : shrink[i] * math.max(0.0, w - frames[i])];
    // What is held open at its least is out of the shrinking from the start; it
    // grows with the others, from its base.
    final open = {
      for (var i = 0; i < base.length; i++)
        if (factor[i] > 0 && (grows || base[i] >= least[i])) i,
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
}
