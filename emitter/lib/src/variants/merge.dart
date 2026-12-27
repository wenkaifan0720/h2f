part of '../emitter.dart';

/// Sorted, disjoint half-open ranges of possible viewport widths in CSS px.
/// An unknown predicate may hold anywhere. A conjunction can still constrain
/// it, but only exact predicates can be complemented or replace a guard.
final class _Widths {
  const _Widths._(this.ranges, {this.exact = true});
  static const all = _Widths._([(0, double.infinity)]);
  static const none = _Widths._([]);
  static const unknown = _Widths._([(0, double.infinity)], exact: false);

  final List<(double, double)> ranges;
  final bool exact;
  bool get isEmpty => ranges.isEmpty;

  static _Widths band(num start, num end) {
    final lo = math.max(0.0, start.toDouble());
    return lo < end ? _Widths._([(lo, end.toDouble())]) : none;
  }

  _Widths intersect(_Widths other) {
    final result = <(double, double)>[];
    var i = 0, j = 0;
    while (i < ranges.length && j < other.ranges.length) {
      final (a, b) = ranges[i];
      final (c, d) = other.ranges[j];
      final lo = math.max(a, c), hi = math.min(b, d);
      if (lo < hi) result.add((lo, hi));
      if (b <= d) i++;
      if (d <= b) j++;
    }
    return _Widths._(result, exact: exact && other.exact);
  }

  _Widths union(_Widths other) {
    final sorted = [...ranges, ...other.ranges]..sort((a, b) => a.$1.compareTo(b.$1));
    final result = <(double, double)>[];
    for (final (lo, hi) in sorted) {
      if (result.isEmpty || lo > result.last.$2) {
        result.add((lo, hi));
      } else {
        final last = result.removeLast();
        result.add((last.$1, math.max(last.$2, hi)));
      }
    }
    return _Widths._(result, exact: exact && other.exact);
  }

  _Widths get complement {
    if (!exact) return unknown;
    final gaps = <(double, double)>[];
    var start = 0.0;
    for (final (lo, hi) in ranges) {
      if (start < lo) gaps.add((start, lo));
      start = hi;
    }
    if (start.isFinite) gaps.add((start, double.infinity));
    return _Widths._(gaps);
  }

  // A DAG scope depends on the widths still possible. The outer expression
  // itself need not be equivalent to that set.
  _Widths get domain => exact ? this : _Widths._(ranges);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _Widths &&
          exact == other.exact &&
          ranges.length == other.ranges.length &&
          ranges.indexed.every((r) => r.$2 == other.ranges[r.$1]);

  @override
  int get hashCode => Object.hash(exact, Object.hashAll(ranges));
}

/// Multi-band and multi-variant AST merging and wrapper unification.
extension _BandMerge on Emitter {
  // CondTest already preserves Dart precedence, including parenthesized
  // disjunctions and negation. Match only a complete comparison at a leaf.
  static final _widthComparison = RegExp(
    r'^(?:MediaQuery\.sizeOf\(context\)\.width|context\.w|width)\s*(>=|<)\s*(\S+)$',
  );

  _Widths _guardWidths(CondTest test) {
    switch (test) {
      case AndTest(:final terms):
        return terms.fold(_Widths.all, (w, t) => w.intersect(_guardWidths(t)));
      case OrTest(:final terms):
        return terms.fold(_Widths.none, (w, t) => w.union(_guardWidths(t)));
      case NotTest(:final inner):
        return _guardWidths(inner).complement;
      case RawTest(expr: 'true'):
        return _Widths.all;
      case RawTest(expr: 'false'):
        return _Widths.none;
      case MediaTest() || ParamExprTest() || RawTest():
        final match = _widthComparison.firstMatch(test.render());
        if (match == null) return _Widths.unknown;
        final rhs = match[2]!;
        final threshold = double.tryParse(rhs) ?? tokens.breakpointValue(rhs)?.toDouble();
        if (threshold == null || !threshold.isFinite) return _Widths.unknown;
        return match[1] == '<' ? _Widths.band(0, threshold) : _Widths.band(threshold, double.infinity);
      default:
        return _Widths.unknown;
    }
  }

  double _bandWidth(int key) => page.hasFractionalBands ? page.bandWidths[key] : key.toDouble();

  // A sample at the start of a band cannot prove a guard for the whole
  // band, in particular when a fractional threshold lies inside it.
  bool? _guardInBand(Cond cond, int index) {
    final widths = _guardWidths(cond.testExpr);
    if (!widths.exact) return null;
    final lo = _bandWidth(_bandStarts[index]);
    final hi = index + 1 < _bandStarts.length ? _bandWidth(_bandStarts[index + 1]) : double.infinity;
    final band = _Widths.band(lo, hi);
    final overlap = band.intersect(widths);
    return overlap.isEmpty
        ? false
        : overlap == band
        ? true
        : null;
  }

  // Pick, token breakpoints and the merge tables use integer keys. For
  // fractional schedules only, key runs by ordinal and lower them to exact
  // viewport comparisons before they can reach an integer Pick.
  List<int> get _mergeStarts => page.hasFractionalBands
      ? List.generate(page.bandWidths.length, (i) => i)
      : page.bands;

  String _threshold(int key) => page.hasFractionalBands ? page.bandWidths[key].toString() : tokens.breakpoint(key);

  X _pickRuns(List<(int, X)> runs) {
    if (runs.length == 1) return runs.single.$2;
    if (!page.hasFractionalBands) return Pick(runs, tokens);
    var value = runs.first.$2;
    for (final (key, arm) in runs.skip(1)) {
      value = _mediaSelect('$viewportWidth >= ${_threshold(key)}', arm, value);
    }
    return value;
  }

  // The base band's tree is already lowered directly at the page width.
  Map<num, Page> _otherBandPages(Page p, List<num> bands) {
    if (p.hasFractionalBands) bands = p.bandWidths;
    if (bands.length < 2) return const {};
    final base = bands.lastIndexWhere((from) => from <= p.width);
    return {
      for (final (i, b) in bands.indexed)
        if (i != base) b: p.atWidth(b),
    };
  }

  /// FORMAT v1.3: the page lowered once per band of widths its styles are
  /// the same over, and the trees merged into one -- a value that changes
  /// is one breakpoint expression where it is, a text style that changes is
  /// one responsive token, an element shown over some widths only is an
  /// \`if\` in its parent's list; only where the widget itself changes kind
  /// are its alternatives written side by side.
  void _mergeBands(List<num> bands, [Map<num, Page> pages = const {}, Set<String>? hintDirtyIds]) {
    if (page.hasFractionalBands) bands = page.bandWidths;
    _bandStarts = _mergeStarts;
    _baseBand = bands.lastIndexWhere((b) => b <= page.width);
    final trees = <X>[];
    final bandEmitters = List<Emitter?>.filled(bands.length, null);
    final recorded = List<bool>.filled(bands.length, false);
    final caches = _bandCaches;
    recorded[_baseBand] = _recordBoxes != null && caches != null;
    bandEmitters[_baseBand] = this;

    Emitter lowerBand(int i, {required bool fresh, required bool recordBox}) {
      final isBase = i == _baseBand;
      final from = bands[i];
      final record = recordBox && caches != null ? _BoxCache() : null;
      final v =
          Emitter(
              isBase ? page : (pages[from] ?? page.atWidth(from)),
              tokens,
              options: options,
              projection: projection,
              svgs: _svgs,
              origin: _origin,
              screenVars: screenVars,
              hintDirtyIds: record != null ? null : hintDirtyIds,
              rasterFiles: _rasterFiles,
              svgFiles: _svgFiles,
              pictureFiles: _pictureFiles,
              labelForIds: _labelForIds,
            )
            .._svgRefCache = _svgRefCache
            .._reuseBoxes = fresh ? null : (caches?.bands[from.toDouble()] ?? caches?.bands[page.width])
            .._bandCaches = caches
            .._recordBoxes = record
            .._rootHolds = _rootHolds
            .._textBase = _textBase
            .._cascadePlan = _cascadePlan
            .._forceFlexLineIds = _forceFlexLineIds
            .._forceTracksIds = _forceTracksIds
            .._forceTableBoxIds = _forceTableBoxIds
            .._lowerTree();
      _usesCssBox |= v._usesCssBox;
      _usesPictures |= v._usesPictures;
      usesTabBar |= v.usesTabBar;
      _usesUi |= v._usesUi;
      _usesStates |= v._usesStates;
      pictureIds.addAll(v.pictureIds);
      if (record != null) {
        caches!.bands[isBase ? page.width : from.toDouble()] = record;
        if (isBase) {
          _recordBoxes = record;
          _isFrameRoot = v._isFrameRoot;
        }
      }
      return v;
    }

    for (final (i, from) in bands.indexed) {
      if (i == _baseBand) {
        trees.add(_tree!);
        continue;
      }
      final shouldRecord = caches != null && !caches.bands.containsKey(from.toDouble());
      recorded[i] = shouldRecord;
      final v = lowerBand(i, fresh: false, recordBox: shouldRecord);
      bandEmitters[i] = v;
      trees.add(v._tree!);
    }

    // Band-consistent container lowering: if the same DOM container lowered to
    // `FlexLine` in one width band and plain `Row`/`Column`/`Wrap`/`Align` in
    // another (or `Tracks` vs plain `Column`/`IntrinsicHeight`), re-lower only
    // the bands taking the incompatible plain shortcut so `_mergeAll` emits one
    // unified widget with responsive properties instead of cloning the subtree.
    if (!options.referenceOnly) {
      for (var round = 0; round < 2; round++) {
        final allFlexLine = <String>{};
        final allPlainFlex = <String>{};
        final allTracks = <String>{};
        final allPlainGrid = <String>{};
        final allTableBox = <String>{};
        final allPlainTable = <String>{};
        for (final e in bandEmitters) {
          if (e == null) continue;
          allFlexLine.addAll(e._emittedFlexLineIds);
          allPlainFlex.addAll(e._emittedPlainFlexIds);
          allTracks.addAll(e._emittedTracksIds);
          allPlainGrid.addAll(e._emittedPlainGridIds);
          allTableBox.addAll(e._emittedTableBoxIds);
          allPlainTable.addAll(e._emittedPlainTableIds);
        }
        final needFlex = allFlexLine.intersection(allPlainFlex)..removeAll(_forceFlexLineIds);
        final needTracks = allTracks.intersection(allPlainGrid)..removeAll(_forceTracksIds);
        final needTableBox = allTableBox.intersection(allPlainTable)..removeAll(_forceTableBoxIds);
        if (needFlex.isEmpty && needTracks.isEmpty && needTableBox.isEmpty) break;
        _forceFlexLineIds = {..._forceFlexLineIds, ...needFlex};
        _forceTracksIds = {..._forceTracksIds, ...needTracks};
        _forceTableBoxIds = {..._forceTableBoxIds, ...needTableBox};
        if (caches != null && recorded.any((r) => r)) {
          caches.forceFlexLineIds.addAll(needFlex);
          caches.forceTracksIds.addAll(needTracks);
          caches.forceTableBoxIds.addAll(needTableBox);
        }

        bool needsRelower(Emitter e) =>
            e._emittedPlainFlexIds.any(_forceFlexLineIds.contains) ||
            e._emittedPlainGridIds.any(_forceTracksIds.contains) ||
            e._emittedPlainTableIds.any(_forceTableBoxIds.contains);

        final baseNeeds = needsRelower(bandEmitters[_baseBand]!);
        if (baseNeeds) {
          final v = lowerBand(_baseBand, fresh: true, recordBox: recorded[_baseBand]);
          bandEmitters[_baseBand] = v;
          trees[_baseBand] = v._tree!;
          _emittedFlexLineIds
            ..clear()
            ..addAll(v._emittedFlexLineIds);
          _emittedPlainFlexIds
            ..clear()
            ..addAll(v._emittedPlainFlexIds);
          _emittedTracksIds
            ..clear()
            ..addAll(v._emittedTracksIds);
          _emittedPlainGridIds
            ..clear()
            ..addAll(v._emittedPlainGridIds);
          _emittedTableBoxIds
            ..clear()
            ..addAll(v._emittedTableBoxIds);
          _emittedPlainTableIds
            ..clear()
            ..addAll(v._emittedPlainTableIds);
          stats
            ..elements = v.stats.elements
            ..flexLines = v.stats.flexLines
            ..plainFlex = v.stats.plainFlex
            ..plainFlows = v.stats.plainFlows
            ..texts = v.stats.texts
            ..placeholders = v.stats.placeholders
            ..positioned = v.stats.positioned
            ..inlineFlows = v.stats.inlineFlows
            ..grids = v.stats.grids;
          stats.gaps
            ..clear()
            ..addAll(v.stats.gaps);
          stats._locations
            ..clear()
            ..addAll(v.stats._locations);
          stats.cssBox
            ..clear()
            ..addAll(v.stats.cssBox);
        }
        for (var i = 0; i < bands.length; i++) {
          if (i == _baseBand) continue;
          if (!baseNeeds && !needsRelower(bandEmitters[i]!)) {
            bandEmitters[i]!
              .._forceFlexLineIds = _forceFlexLineIds
              .._forceTracksIds = _forceTracksIds
              .._forceTableBoxIds = _forceTableBoxIds;
            continue;
          }
          final v = lowerBand(i, fresh: true, recordBox: recorded[i]);
          bandEmitters[i] = v;
          trees[i] = v._tree!;
        }
      }
    }

    _mergingBands = true;
    try {
      _tree = _mergeAll(trees);
    } finally {
      _mergingBands = false;
    }
    stats.bands = bands.length;
    if (_bandCaches != null) {
      _tree = _fitMerged(_tree!);
    } else {
      _collectRefs();
    }
  }

  /// The widgets are the merged tree's: its Refs, each with its element.
  void _collectRefs({bool fit = true}) {
    final refs = Set<Ref>.identity();
    walkTree(_tree!, (x) {
      if (x is Ref) refs.add(x);
      return true;
    });
    final byId = {for (final e in _elements) e.id: e};
    // A copied use can have a more specific origin than an ID lookup
    // (including synthetic boundaries without an element ID).
    final origins = {
      for (final r in refs)
        if (_refNode[r] ?? byId[r.id] case final n?) r: n,
    };
    _refs
      ..clear()
      ..addAll(refs);
    _refNode
      ..clear()
      ..addAll(origins);
    if (fit && !options.sourceShapeOnly) {
      for (final r in _refs.reversed) {
        _fit(r.call ?? r.body);
      }
    }
  }

  /// One expression for [xs], the same thing over each band (null where it
  /// is not there).
  X _merge(List<X?> given) {
    final first = given.first;
    if (first != null) {
      var allIdent = true;
      for (var i = 1; i < given.length; i++) {
        if (!identical(given[i], first)) {
          allIdent = false;
          break;
        }
      }
      if (allIdent) return first;
    }
    final cache = _bandCaches;
    final variants = _variants;
    if (variants != null && given.first != null) {
      // A state with the same input as the base cannot change anything in this
      // subtree. Likewise, a `scheme:dark <rest>` variant equal to `scheme:dark`
      // cannot change anything in this subtree when none of `<rest>`'s atoms
      // differ in light mode. Keep every animation frame.
      var darkIdx = -1;
      for (var i = 1; i < given.length; i++) {
        final g = variants.groups[i - 1];
        if (!g.anim && g.key == 'scheme:dark') {
          darkIdx = i;
          break;
        }
      }
      final darkBase = darkIdx > 0 ? given[darkIdx] : null;
      final keep = List<bool>.filled(given.length, true);
      final activeNonDarkSets = <Set<String>>[];
      var pruned = false;
      for (var i = 1; i < given.length; i++) {
        final g = variants.groups[i - 1];
        if (g.anim || g.isDark) continue;
        final hasActiveSubset = activeNonDarkSets.any((s) => s.length < g.atoms.length && s.every(g.atoms.contains));
        if (!hasActiveSubset && (given[i] == null || _sameInput(given[i], given.first!))) {
          keep[i] = false;
          pruned = true;
        } else {
          activeNonDarkSets.add(g.atoms);
        }
      }
      if (darkBase != null) {
        if (_sameInput(darkBase, given.first!)) {
          keep[darkIdx] = false;
          pruned = true;
        }
        final activeDarkSets = <Set<String>>[];
        for (var i = 1; i < given.length; i++) {
          if (i == darkIdx) continue;
          final g = variants.groups[i - 1];
          if (g.anim || !g.isDark) continue;
          final hasActiveSubset =
              activeNonDarkSets.any((s) => s.length <= g.nonDarkAtoms.length && s.every(g.nonDarkAtoms.contains)) ||
              activeDarkSets.any((s) => s.length < g.nonDarkAtoms.length && s.every(g.nonDarkAtoms.contains));
          if (!hasActiveSubset && (given[i] == null || _sameInput(given[i], darkBase))) {
            keep[i] = false;
            pruned = true;
          } else {
            activeDarkSets.add(g.nonDarkAtoms);
          }
        }
      }
      if (pruned) {
        final changed = <X?>[given.first];
        final groups = <_Group>[];
        for (var i = 1; i < given.length; i++) {
          if (keep[i]) {
            changed.add(given[i]);
            groups.add(variants.groups[i - 1]);
          }
        }
        if (changed.length == 1) return given.first!;
        _variants = _Variants(groups);
        try {
          return _mergeValues(changed);
        } finally {
          _variants = variants;
        }
      }
    }
    // Record the reference projection's band inputs, including wrappers and
    // lists around element Refs. Identical inputs in another variant produce
    // the very same responsive subtree.
    if (cache != null && _mergingBands) {
      final node = given[_baseBand] ?? given.first;
      if (node is Ref || node is Call || node is ListX) {
        final entry = cache.merges[node!];
        if (_recordBoxes == null && entry != null && _sameInputs(entry.$1, given)) return entry.$2;
        final merged = _mergeValues(given);
        if (_recordBoxes != null) cache.merges[node] = (given, merged);
        return merged;
      }
    }
    return _mergeValues(given);
  }

  X _mergeValues(List<X?> given) {
    final firstIdx = given.indexWhere((x) => x != null);
    final first = given[firstIdx]!;
    final prevStrip = _revealStripKey;
    if (_variants != null && given[0] == null && firstIdx > 0 && !_variants!.groups[firstIdx - 1].anim) {
      final k = _variants!.groups[firstIdx - 1].key;
      if (!k.contains(' ') && k != 'scheme:dark') {
        var guaranteed = true;
        for (var i = firstIdx + 1; i < given.length; i++) {
          final gi = _variants!.groups[i - 1];
          if (gi.anim || given[i] == null) continue;
          if (!gi.atoms.contains(k)) {
            guaranteed = false;
            break;
          }
        }
        if (guaranteed) _revealStripKey = k;
      }
    }
    try {
      return _mergeValuesBody(given, first);
    } finally {
      _revealStripKey = prevStrip;
    }
  }

  X _mergeValuesBody(List<X?> given, X first) {
    final variants = _variants;
    X? darkFill;
    if (variants != null && given.any((x) => x == null)) {
      for (var i = 1; i < given.length; i++) {
        final g = variants.groups[i - 1];
        if (!g.anim && g.key == 'scheme:dark' && given[i] != null) {
          darkFill = given[i];
          break;
        }
      }
      darkFill ??= () {
        for (var i = 1; i < given.length; i++) {
          final g = variants.groups[i - 1];
          if (!g.anim && g.isDark && given[i] != null) return given[i];
        }
        return null;
      }();
    }
    var xs = [
      for (var i = 0; i < given.length; i++)
        given[i] ??
            (i > 0 && variants != null && !variants.groups[i - 1].anim && variants.groups[i - 1].isDark
                ? (darkFill ?? first)
                : first),
    ];
    final base = xs[_baseIndex];
    if (xs.every((x) => _same(x, base))) return base;
    // A value the bands pick under the variants: merged only at the distinct
    // breakpoint boundaries present in `xs` (never redundantly re-merging
    // identical bands across nested Picks).
    if (_variants != null && _bandStarts.length > 1 && xs.any((x) => x is Pick)) {
      final starts = <int>{_bandStarts.first};
      for (final x in xs) {
        if (x is Pick) {
          for (final (s, _) in x.runs) {
            starts.add(s);
          }
        }
      }
      final sorted = starts.toList()..sort();
      var per = [
        for (final s in sorted) _merge([for (final x in xs) _pickAt(x, s)]),
      ];
      // Each element under the fork one widget over the bands, as a band
      // fork has it (_hoist): merged band by band, the sides of a fork would
      // each hold their own copy of it.
      if (per.any(_holdsElement)) {
        final variants = _variants;
        final prevBandStarts = _bandStarts;
        final prevBaseBand = _baseBand;
        _variants = null;
        _bandStarts = sorted;
        final bi = sorted.lastIndexWhere((s) => (page.hasFractionalBands ? page.bandWidths[s] : s) <= page.width);
        _baseBand = bi < 0 ? 0 : bi;
        try {
          per = _hoist(per);
        } finally {
          _variants = variants;
          _bandStarts = prevBandStarts;
          _baseBand = prevBaseBand;
        }
      }
      final runs = <(int, X)>[(sorted.first, per.first)];
      for (var j = 1; j < per.length; j++) {
        if (!_same(per[j], runs.last.$2)) runs.add((sorted[j], per[j]));
      }
      return _pickRuns(runs);
    }
    if (_byProperty(xs) case final calls?) return _mergeValues(calls);
    switch (base) {
      // Always handle `Cond` (list-level `if (cond) item`) BEFORE peeling
      // non-extractable `Ref`s so a `Cond` is never wrapped inside `Ref.body`
      // and later hoisted into a non-list named argument (e.g. `FlexCell(child: ...)`).
      case Cond b when xs.every((x) => x is Cond && x.testExpr == b.testExpr):
        final inner = _merge([for (final x in xs) (x as Cond).item]);
        final allEmitter = xs.every((x) => (x as Cond).emitterOwned);
        final commonTags = [
          for (final t in b.disjointTags)
            if (xs.every((x) => (x as Cond).disjointTags.any((u) => identical(u.$1, t.$1) && u.$2 == t.$2))) t,
        ];
        if (inner case final Cond c) {
          final combined = _andBool(b.test, c.test);
          return combined == 'true'
              ? c.item
              : Cond(
                  combined,
                  c.item,
                  disjointTags: Cond.mergeTags(commonTags, c.disjointTags),
                  emitterOwned: allEmitter && c.emitterOwned,
                );
        }
        return Cond(b.testExpr, inner, disjointTags: commonTags, emitterOwned: allEmitter);
      case _ when xs.any((x) => x is Cond):
        return _mergeCond(given, xs);
      case Ref b when b.id.isNotEmpty && xs.every((x) => x is Ref && x.id == b.id):
        final rs = xs.cast<Ref>();
        final owner = _mergeOwner;
        _mergeOwner = b.id;
        final body = _merge([for (final r in rs) r.body]);
        _mergeOwner = owner;
        return Ref(
          body,
          hint: b.hint,
          forced: rs.any((r) => r.forced),
          name: b.name,
          id: b.id,
          extractable: b.extractable,
          pinned: b.pinned,
          paintBoundary: b.paintBoundary,
        );
      // Unforced/forced non-extractable `...Body` paint-boundary Refs are only
      // wrapped around an element's content when that band/state paints
      // decorations (or when an element has no HTML id). Peel them before
      // merging so a decoration present only in `:hover` or `:focus-visible`
      // merges its shared child in place instead of cloning it.
      case _ when xs.any((x) => x is Ref && !x.extractable) && xs.every((x) => x is! Ref || !x.extractable):
        final sample = xs.firstWhere((x) => x is Ref && !x.extractable) as Ref;
        final peeled = [for (final x in xs) x is Ref && !x.extractable ? x.body : x];
        final owner = _mergeOwner;
        if (sample.id.isNotEmpty) _mergeOwner = sample.id;
        final body = _merge(peeled);
        _mergeOwner = owner;
        return Ref(
          body,
          hint: sample.hint,
          forced: xs.any((x) => x is Ref && !x.extractable && x.forced),
          name: sample.name,
          id: sample.id,
          extractable: false,
          pinned: sample.pinned,
          paintBoundary: sample.paintBoundary,
        );
      case Named b when xs.every((x) => x is Named && x.name == b.name):
        return Named(b.name, _merge([for (final x in xs) (x as Named).inner]));
      case Call b when _mergeableCalls(xs):
        final calls = xs.cast<Call>();
        final args = [for (final c in calls) c.named];
        final keys = <String>[];
        for (final a in [args[_baseIndex], ...args]) {
          for (final k in a.keys) {
            if (!keys.contains(k)) keys.add(k);
          }
        }
        final named = <String, X?>{};
        for (final k in keys) {
          final omitted = k == 'children' ? ListX(const []) : Lit(omittedArg(b.name, k) ?? 'null');
          named[k] = _merge([for (final a in args) a[k] ?? omitted]);
        }
        final preserveSource = b.name == 'TableRow' || _persistentStatefulWidgets.contains(b.name);
        final sharedSource =
            preserveSource &&
                b.sourceNode is Node &&
                (b.sourceNode as Node).id != null &&
                (b.sourceNode as Node).id!.isNotEmpty &&
                calls.every((c) => _sameSourceNodeId(b.sourceNode, c.sourceNode))
            ? b.sourceNode
            : null;
        return Call(
            b.name,
            pos: [
              for (var i = 0; i < b.pos.length; i++) _merge([for (final c in calls) c.pos[i]]),
            ],
            named: named,
            ctorConst: b.ctorConst,
            hostCall: b.hostCall || calls.any((c) => c.hostCall),
          )
          ..why = b.why ?? calls.map((c) => c.why).nonNulls.firstOrNull
          ..sourceNode = sharedSource;
      case MapX b when xs.every((x) => x is MapX && _sameStrings(x.keys, b.keys)):
        final maps = xs.cast<MapX>();
        return MapX(b.keys, [
          for (var i = 0; i < b.keys.length; i++) _merge([for (final m in maps) m.items[i]]),
        ]);
      case ListX _ when base is! MapX && xs.every((x) => x is ListX && x is! MapX):
        return _mergeList(xs.cast<ListX>());
      case Fn b when xs.every((x) => x is Fn && x.params == b.params):
        return Fn(b.params, _merge([for (final x in xs) (x as Fn).body]));
      case ForX b when xs.every((x) => x is ForX && _sameForHeader(x, b)):
        return b.withParts(b.data, _merge([for (final x in xs) (x as ForX).body]));
      case Then b when xs.every((x) => x is Then && x.suffix == b.suffix):
        return Then(_merge([for (final x in xs) (x as Then).target]), b.suffix);
      default:
        // Unify SnappedBackground / DecoratedBox / ColoredBox across states and
        // bands so changing ancestor transforms or hover paints merges decoration
        // in place instead of forking the entire subtree.
        if (_unifyPaintWrappers(xs) case final unified?) return _mergeValues(unified);
        // Unify Row/Column -> Flex(direction: ...) and ClipRRect/ClipRect ->
        // ClipRRect(borderRadius: ...) so responsive direction or radius changes
        // merge their children in place instead of duplicating whole subtrees.
        if (_unifyLayoutWrappers(xs) case final layoutUnified?) return _mergeValues(layoutUnified);
        // Unify Stack([body, Positioned...]) vs bare `body` across states/bands
        // (e.g. `:aria-current::before` / `:hover::after` overlays) so the shared
        // flow body is not duplicated per state.
        if (_unifyStackOverlay(xs) case final stacked?) return _mergeValues(stacked);
        // A wrapper some bands have and others not, where it has a value that
        // does nothing: the others get it at that value, and the bands
        // change the value in place rather than fork the subtree under it
        // (a toast at `translate-x: -50%` from 640 only).
        if (_neutralWrap(xs) case final wrapped?) return _mergeValues(wrapped);
        // Elements under a fork are one widget each, shared by its sides.
        if (xs.any(_holdsElement)) {
          xs = _hoist(xs);
          if (_variants == null) stats.bandForks++;
        }
        if (_variants != null) return _variantLeaf(xs);
        // When 3+ bands do not all share one outer widget, merge any contiguous
        // sub-runs that share a mergeable widget family instead of cloning
        // every band separately (e.g. `Column | Text.rich | Text.rich`).
        if (xs.length >= 3) {
          if (_mergePartialBandRuns(xs) case final partial?) return partial;
        }
        final runs = <(int, X)>[(_bandStarts.first, xs.first)];
        for (var i = 1; i < xs.length; i++) {
          if (!_same(xs[i], runs.last.$2)) runs.add((_bandStarts[i], xs[i]));
        }
        return _pickRuns(runs);
    }
  }

  /// The kinds of shared value ([Tok.kind]) that are one value, a colour or a
  /// face's metrics, whose arguments mean nothing apart.
  static const _singleValueKinds = {'c', 'f'};

  /// [xs] as calls of one constructor, whose properties merge one by one, where
  /// two states that may hold at once each change the value in a way of its own:
  /// given whole, the later value would take back what the earlier changed. Null
  /// where no two do, or where the values are not of the same properties.
  List<X>? _byProperty(List<X> xs) {
    final variants = _variants;
    if (variants == null || xs.length < 3) return null;
    var calls = [for (final x in xs) x is Tok && !_singleValueKinds.contains(x.kind) ? x.value : x];
    if (_mergeableCalls(calls)) {
      if (!xs.any((x) => x is Tok)) return null;
    } else {
      calls = [for (final x in calls) ?_eachSide(x)];
      if (calls.length != xs.length || !_mergeableCalls(calls)) return null;
    }
    final changing = [
      for (var i = 1; i < xs.length; i++)
        if (!variants.groups[i - 1].anim && !_same(calls[i], calls.first)) (variants.groups[i - 1].atoms, calls[i]),
    ];
    final apart = changing.indexed.any((one) {
      final (at, (atoms, value)) = one;
      return changing.skip(at + 1).any((other) {
        final both = atoms.union(other.$1);
        return !_same(value, other.$2) &&
            both.length > atoms.length &&
            both.length > other.$1.length &&
            !changing.any((c) => c.$1.length == both.length && c.$1.containsAll(both));
      });
    });
    return apart ? calls : null;
  }

  /// The insets, border or radius [x] with each side or corner given by itself,
  /// however few arguments it is written with. Null for anything else.
  static Call? _eachSide(X x) {
    const sides = ['left', 'top', 'right', 'bottom'];
    const corners = ['topLeft', 'topRight', 'bottomRight', 'bottomLeft'];
    X arg(Call c, String name, [String? pair]) =>
        c.named[name] ?? c.named[pair] ?? Lit(omittedArg(c.name, pair ?? name)!);
    return switch (x) {
      Lit(code: 'EdgeInsets.zero') => Call('EdgeInsets.fromLTRB', pos: [for (final _ in sides) const Lit('0')]),
      Call(name: 'EdgeInsets.fromLTRB') => x,
      Call(name: 'EdgeInsets.all', :final pos) => Call('EdgeInsets.fromLTRB', pos: [for (final _ in sides) pos.single]),
      Call(name: 'EdgeInsets.only') => Call('EdgeInsets.fromLTRB', pos: [for (final side in sides) arg(x, side)]),
      Call(name: 'EdgeInsets.symmetric') => Call(
        'EdgeInsets.fromLTRB',
        pos: [for (final side in sides) arg(x, side == 'left' || side == 'right' ? 'horizontal' : 'vertical')],
      ),
      Call(name: 'Border') => x,
      Call(name: 'Border.fromBorderSide', :final pos) => Call(
        'Border',
        named: {for (final side in sides) side: pos.single},
      ),
      Lit(code: 'BorderRadius.zero') => Call(
        'BorderRadius.only',
        named: {for (final corner in corners) corner: const Lit('Radius.zero')},
      ),
      Call(name: 'BorderRadius.only') => x,
      Call(name: 'BorderRadius.all', :final pos) => Call(
        'BorderRadius.only',
        named: {for (final corner in corners) corner: pos.single},
      ),
      _ => null,
    };
  }

  /// Whether [xs] are all calls of one constructor that one call can stand for,
  /// each argument of it merged by itself.
  bool _mergeableCalls(List<X> xs) {
    final b = xs[_baseIndex];
    return b is Call &&
        b.name != paletteColorCall &&
        xs.every(
          (x) =>
              x is Call &&
              x.name == b.name &&
              x.pos.length == b.pos.length &&
              x.ctorConst == b.ctorConst &&
              (b.name != 'StateOwner' || _same(b.named['id'], x.named['id'])) &&
              (b.name != 'TableRow' || _sameSourceNodeId(b.sourceNode, x.sourceNode)) &&
              (!(b.name == 'context.state' || b.name == 'context.stateOf') ||
                  (b.pos.isNotEmpty &&
                      b.pos.last is MapX &&
                      x.pos.last is MapX &&
                      (b.name == 'context.state' || (b.pos.length >= 2 && _same(b.pos.first, x.pos.first))) &&
                      _sameStrings((b.pos.last as MapX).keys, (x.pos.last as MapX).keys))),
        ) &&
        (b.name != 'LineBox' || _canMergeLineBoxes(xs.cast<Call>())) &&
        _omissionsKnown(xs.cast<Call>());
  }

  /// Whether it is known what each of [calls], all of one constructor, says by
  /// leaving out an argument that another has. Where it is not, the calls stay
  /// apart: `null` may be no value the argument takes, nor what it is left out.
  static bool _omissionsKnown(List<Call> calls) {
    final names = {for (final c in calls) ...c.named.keys};
    return names.every(
      (arg) => calls.every((c) => c.named.containsKey(arg) || (!c.hostCall && omittedArg(c.name, arg) != null)),
    );
  }

  static String _andBool(String a, String b) {
    final ta = stripOuterDartParens(a), tb = stripOuterDartParens(b);
    if (ta == 'false') return 'false';
    if (tb == 'false' && isPureDartBoolExpr(ta)) return 'false';
    if (ta == 'true') return tb;
    if (tb == 'true') return ta;
    if (ta == tb && isPureDartBoolExpr(ta)) return ta;
    if (_isSimpleBoolAtom(ta) &&
        _isSimpleBoolAtom(tb) &&
        isPureDartBoolExpr(ta) &&
        ta == stripOuterDartParens(_negAtom(tb))) {
      return 'false';
    }
    String? simplifyDisjAndAtom(String disjExpr, String atom) {
      if (!_isSimpleBoolAtom(atom) || !isPureDartBoolExpr(atom) || !isPureDartBoolExpr(disjExpr)) return null;
      final disj = splitDartTopLevelBinary(disjExpr, '||');
      if (disj == null) return null;
      final normAtom = stripOuterDartParens(atom);
      final neg = stripOuterDartParens(_negAtom(atom));
      final remaining = <String>[];
      for (final d in disj) {
        if (d == normAtom) return normAtom;
        final conj = splitDartTopLevelBinary(d, '&&') ?? <String>[d];
        if (conj.contains(neg)) continue;
        remaining.add(d);
      }
      if (remaining.isEmpty) return 'false';
      if (remaining.length < disj.length) {
        var rem = remaining.first;
        for (var i = 1; i < remaining.length; i++) {
          rem = _orBool(rem, remaining[i]);
        }
        return _andBool(normAtom, rem);
      }
      return null;
    }

    if (simplifyDisjAndAtom(ta, tb) case final simplified?) return simplified;
    if (simplifyDisjAndAtom(tb, ta) case final simplified?) return simplified;
    return '${_wrapForAnd(ta)} && ${_wrapForAnd(tb)}';
  }

  /// Merges list items where at least one variant/band is a `Cond(test, item)`
  /// and others have different band tests or are unconditional (`true`),
  /// combining both the inner item and the exact state+width predicate.
  X _mergeCond(List<X?> given, List<X> xs) {
    final inner = _merge([
      for (var i = 0; i < given.length; i++) given[i] == null ? null : (xs[i] is Cond ? (xs[i] as Cond).item : xs[i]),
    ]);
    String testAt(int i) => xs[i] is Cond ? (xs[i] as Cond).test : 'true';
    final allEmitter = xs.every((x) => x is! Cond || x.emitterOwned);
    X wrapCond(String expr, X item) {
      if (item case final Cond c) {
        final combined = _andBool(expr, c.test);
        final keepTags = isValidDartExpr(expr) && isValidDartExpr(c.test) ? c.disjointTags : const <(Object, int)>[];
        return combined == 'true'
            ? c.item
            : c.withParts(combined, c.item, disjointTags: keepTags, emitterOwned: allEmitter && c.emitterOwned);
      }
      return expr == 'true' ? item : Cond(expr, item, emitterOwned: allEmitter);
    }

    final variants = _variants;
    if (variants == null) {
      var expr = 'false';
      for (var i = 0; i < xs.length; i++) {
        final x = xs[i];
        final t = x is Cond ? _guardInBand(x, i)?.toString() ?? x.test : 'true';
        if (t == 'false') continue;
        final mask = List<bool>.filled(xs.length, false)..[i] = true;
        expr = _orBool(expr, _andBool(_test(mask), t));
      }
      return wrapCond(expr, inner);
    }

    final baseTest = testAt(0);
    String? darkTest;
    final emitted = <(Set<String>, String)>[];
    final overrides = <(String, String)>[];
    for (var i = 1; i < xs.length; i++) {
      final g = variants.groups[i - 1];
      if (g.anim || given[i] == null) continue;
      final t = testAt(i);
      if (g.key == 'scheme:dark') {
        if (t != baseTest) darkTest = t;
        continue;
      }
      final atoms = g.atoms;
      var effective = g.isDark && darkTest != null ? darkTest : baseTest;
      for (final (subAtoms, subT) in emitted) {
        if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
          effective = subT;
        }
      }
      if (effective == t) continue;
      emitted.add((atoms, t));
      var effKey = g.key;
      if (_revealStripKey != null && effKey.startsWith('$_revealStripKey ')) {
        effKey = effKey.substring(_revealStripKey!.length + 1);
      }
      overrides.add((effKey, t));
    }
    var expr = baseTest;
    if (darkTest != null && darkTest != baseTest) {
      expr = _boolIf('context.isDark', darkTest, expr);
    }
    for (final (k, t) in overrides) {
      final cond = k == 'scheme:dark' ? 'context.isDark' : 'context.isOn(${str(_sk(k))})';
      expr = _boolIf(cond, t, expr);
    }
    return wrapCond(expr, inner);
  }

  /// Unifies isomorphic Flutter layout/clip widget pairs across bands/states so
  /// their shared children merge in place instead of cloning entire subtrees:
  /// - `Row` <-> `Column` -> `Flex(direction: Axis.horizontal | Axis.vertical)`
  /// - `ClipRRect` <-> `ClipRect` -> `ClipRRect(borderRadius: ... | BorderRadius.zero)`
  /// - `Expanded(child: x)` <-> `x` -> `Expanded(flex: 1 | 0, child: x)`
  List<X>? _unifyLayoutWrappers(List<X> xs) {
    if (_unifyExpanded(xs) case final items?) return items;
    if (xs.every((x) => x is Call && x.pos.isEmpty && (x.name == 'Row' || x.name == 'Column' || x.name == 'Flex'))) {
      final calls = xs.cast<Call>();
      final hasRow = calls.any((c) => c.name == 'Row');
      final hasCol = calls.any((c) => c.name == 'Column');
      final hasFlex = calls.any((c) => c.name == 'Flex');
      if ((hasRow && hasCol) || (hasFlex && (hasRow || hasCol))) {
        final ctorConst = calls.every((c) => c.ctorConst);
        return [
          for (final c in calls)
            c.name == 'Flex'
                ? c
                : (Call(
                    'Flex',
                    named: {'direction': Lit(c.name == 'Row' ? 'Axis.horizontal' : 'Axis.vertical'), ...c.named},
                    ctorConst: ctorConst,
                  )..why = c.why),
        ];
      }
    }
    // Unify `LineBox(..., child: text)` with `ConstrainedBox(constraints: BoxConstraints(minHeight: h), child: text)`
    // across responsive bands so `Text`/`Text.rich` stays directly under `LineBox`
    // (preserving `RenderLineBox`'s `RenderParagraph` requirement) without
    // duplicating the entire `Text` subtree across `Pick` arms!
    if (xs.any((x) => x is Call && x.name == 'LineBox') &&
        xs.any((x) => x is Call && x.name == 'ConstrainedBox')) {
      const allowedLb = {'keepWords', 'anywhere', 'lineHeight', 'height', 'ascent', 'child', 'key'};
      var hasLineH = false, hasRatioH = false, hasAnywhere = false, hasKeepWords = false;
      var okAlign = true;
      for (final y in xs) {
        if (y is Call && y.name == 'LineBox' && y.pos.isEmpty && !y.named.keys.any((k) => !allowedLb.contains(k))) {
          if (y.named['lineHeight'] != null) hasLineH = true;
          if (y.named['height'] != null) hasRatioH = true;
          final aw = y.named['anywhere'];
          if (aw != null && (aw is! Lit || aw.code != 'false')) hasAnywhere = true;
          final kw = y.named['keepWords'];
          if (kw == null || kw is! Lit || kw.code != 'false') hasKeepWords = true;
        } else if (y is Call &&
            y.name == 'ConstrainedBox' &&
            y.pos.isEmpty &&
            y.named['key'] == null &&
            y.named.keys.every((k) => k == 'constraints' || k == 'child')) {
          final bc = y.named['constraints'];
          final ch = y.named['child'];
          if (bc is! Call ||
              bc.name != 'BoxConstraints' ||
              bc.pos.isNotEmpty ||
              bc.named.keys.any((k) => k != 'minHeight')) {
            okAlign = false;
            break;
          }
          var direct = ch;
          while (direct is Ref && direct.paintBoundary) {
            direct = direct.body;
          }
          if (direct is! Call ||
              (direct.name != 'Text' && direct.name != 'Text.rich' && direct.name != 'RichText')) {
            okAlign = false;
            break;
          }
          if (direct.named['softWrap'] is Lit && (direct.named['softWrap']! as Lit).code == 'false') {
            okAlign = false;
            break;
          }
          final ov = direct.named['overflow'];
          if (ov != null &&
              direct.named['maxLines'] == null &&
              (ov is! Lit || (ov.code != 'TextOverflow.visible' && ov.code != '.visible'))) {
            okAlign = false;
            break;
          }
        } else {
          okAlign = false;
          break;
        }
      }
      if (okAlign && !(hasLineH && hasRatioH) && !(_variants != null && hasAnywhere && hasKeepWords)) {
        return [
          for (final y in xs)
            if (y is Call && y.name == 'LineBox')
              Call(
                'ConstrainedBox',
                named: {'constraints': Call('BoxConstraints'), 'child': y},
              )
            else
              () {
                final cb = y as Call;
                return Call(
                  'ConstrainedBox',
                  named: {
                    'constraints': cb.named['constraints']!,
                    'child': Call(
                      'LineBox',
                      named: {'keepWords': const Lit('false'), 'child': cb.named['child']!},
                    ),
                  },
                )..why = cb.why;
              }(),
        ];
      }
    }
    if (xs.every(
      (x) =>
          x is Call &&
          x.pos.isEmpty &&
          (x.name == 'ClipRRect' || x.name == 'ClipRect') &&
          !x.named.containsKey('clipper'),
    )) {
      final calls = xs.cast<Call>();
      if (calls.any((c) => c.name == 'ClipRRect') && calls.any((c) => c.name == 'ClipRect')) {
        final ctorConst = calls.every((c) => c.ctorConst);
        return [
          for (final c in calls)
            c.name == 'ClipRRect'
                ? c
                : (Call(
                    'ClipRRect',
                    named: {'borderRadius': const Lit('BorderRadius.zero'), ...c.named},
                    ctorConst: ctorConst,
                  )..why = c.why),
        ];
      }
    }
    return null;
  }

  /// An item of a line that is `Expanded` or `Flexible` in some bands and as
  /// wide as its content, or of a stated width, in others: that widget in all of
  /// them, with a flex of 0 where it is not, which a `Flex` lays out as it does
  /// an item that is not flexible. Null where the bands do not share its content.
  List<X>? _unifyExpanded(List<X> xs) {
    if (options.referenceOnly || _variants != null) return null;
    final name = xs.whereType<Call>().map((c) => c.name).where((s) => s == 'Expanded' || s == 'Flexible').firstOrNull;
    if (name == null) return null;
    bool flexible(X x) => x is Call && x.name == name && x.pos.isEmpty && x.named['key'] == null;
    if (xs.every(flexible)) return null;
    if (xs.any((x) => !flexible(x) && ((x is! Call && x is! Ref) || _isParentDataWidget(x)))) return null;
    X content(X x) => flexible(x) ? (x as Call).named['child']! : x;
    X held(X x) =>
        x is Call && x.name == 'SizedBox' && x.pos.isEmpty && x.named['width'] != null && x.named['height'] == null
        ? x.named['child'] ?? x
        : x;
    final first = held(content(xs.first)), ids = _outerIds(first);
    for (final x in xs.skip(1)) {
      final own = held(content(x));
      if (!_same(own, first) && !_outerIds(own).any(ids.contains)) return null;
    }
    final sized = xs.any((x) => !flexible(x) && !identical(held(x), x));
    return [
      for (final x in xs)
        Call(
          name,
          named: {
            if (x case final Call c when flexible(x)) ...c.named else 'flex': const Lit('0'),
            if (flexible(x) && (x as Call).named['flex'] == null) 'flex': const Lit('1'),
            'child': sized && identical(held(content(x)), content(x))
                ? Call('SizedBox', named: {'child': content(x)})
                : content(x),
          },
        ),
    ];
  }

  bool _sameForHeader(ForX a, ForX b) =>
      a.binder == b.binder &&
      a.indexBinder == b.indexBinder &&
      a.count == b.count &&
      a.countExpr == b.countExpr &&
      _same(a.data, b.data);

  /// Whether merging [calls] of `LineBox` field-by-field preserves `LineBox`'s
  /// constructor invariants (`!anywhere || !keepWords` and
  /// `lineHeight == null || height == null`) even when independent state
  /// variants are active simultaneously.
  bool _canMergeLineBoxes(List<Call> calls) {
    if (_variants == null) return true;
    final base = calls[_baseIndex];
    final sameKwAw = calls.every(
      (c) => _same(c.named['keepWords'], base.named['keepWords']) && _same(c.named['anywhere'], base.named['anywhere']),
    );
    if (!sameKwAw) {
      var hasAnywhere = false;
      var hasKeepWords = false;
      for (final c in calls) {
        final aw = c.named['anywhere'];
        if (aw != null && (aw is! Lit || aw.code != 'false')) hasAnywhere = true;
        final kw = c.named['keepWords'];
        if (kw == null || kw is! Lit || kw.code != 'false') hasKeepWords = true;
      }
      if (hasAnywhere && hasKeepWords) return false;
    }
    final sameLh = calls.every(
      (c) => _same(c.named['lineHeight'], base.named['lineHeight']) && _same(c.named['height'], base.named['height']),
    );
    if (!sameLh) {
      var hasLineH = false;
      var hasRatioH = false;
      for (final c in calls) {
        if (c.named['lineHeight'] != null) hasLineH = true;
        if (c.named['height'] != null) hasRatioH = true;
      }
      if (hasLineH && hasRatioH) return false;
    }
    return true;
  }

  /// Normalizes a mix of `Stack(children: [body, Positioned...])` and bare
  /// `body` widgets across states/bands (e.g. a `::before` or `::after`
  /// indicator that only exists in `:aria-current` or `:hover`) into matching
  /// `Stack`s with `SizedBox.shrink()` in absent overlay slots, so `_mergeValues`
  /// merges the shared `body` once instead of duplicating it per state.
  List<X>? _unifyStackOverlay(List<X> xs) {
    final stacks = <Call>[];
    var hasBare = false;
    for (final x in xs) {
      if (x is Call && x.name == 'Stack' && x.pos.isEmpty && x.named['children'] is ListX) {
        stacks.add(x);
      } else {
        hasBare = true;
      }
    }
    if (stacks.isEmpty || !hasBare) return null;
    final ref = stacks.first;
    final refKids = (ref.named['children'] as ListX).items;
    if (refKids.length < 2) return null;
    bool isOverlay(X c) => c is Call && (c.name == 'Positioned' || c.name == 'Positioned.fill');
    int? flowIdx;
    for (var i = 0; i < refKids.length; i++) {
      if (!isOverlay(refKids[i])) {
        if (flowIdx != null) return null;
        flowIdx = i;
      }
    }
    if (flowIdx == null) return null;
    for (final s in stacks.skip(1)) {
      if (!_same(s.named['clipBehavior'], ref.named['clipBehavior']) ||
          !_same(s.named['fit'], ref.named['fit']) ||
          !_same(s.named['alignment'], ref.named['alignment']) ||
          !_same(s.named['textDirection'], ref.named['textDirection'])) {
        return null;
      }
      final kids = (s.named['children'] as ListX).items;
      if (kids.length != refKids.length) return null;
      for (var i = 0; i < kids.length; i++) {
        if (i == flowIdx ? isOverlay(kids[i]) : !isOverlay(kids[i])) return null;
      }
    }
    final out = <X>[];
    for (final x in xs) {
      if (x is Call && x.name == 'Stack') {
        out.add(x);
      } else {
        final children = <X>[for (var i = 0; i < refKids.length; i++) i == flowIdx ? x : Call('SizedBox.shrink')];
        out.add(
          Call(
            'Stack',
            named: {
              if (ref.named['clipBehavior'] case final v?) 'clipBehavior': v,
              if (ref.named['fit'] case final v?) 'fit': v,
              if (ref.named['alignment'] case final v?) 'alignment': v,
              if (ref.named['textDirection'] case final v?) 'textDirection': v,
              'children': ListX(children),
            },
          ),
        );
      }
    }
    return out;
  }

  /// Normalizes a heterogeneous list of paint wrappers (`SnappedBackground`,
  /// `DecoratedBox`, `ColoredBox`) to one wrapper type so `_mergeValues` can
  /// merge `decoration` and `child` in place without cloning the child subtree.
  List<X>? _unifyPaintWrappers(List<X> xs) {
    var hasSnapped = false, hasDecor = false, hasColored = false;
    var hasOther = false;
    for (final x in xs) {
      if (x is Call && x.pos.isEmpty && _paintWrapperNames.contains(x.name)) {
        if (x.name == 'DecoratedBox' && x.named.containsKey('position')) return null;
        if ((x.name == 'SnappedBackground' || x.name == 'DecoratedBox') && !_isDecorationExpr(x.named['decoration'])) {
          return null;
        }
        if (x.name == 'SnappedBackground') hasSnapped = true;
        if (x.name == 'DecoratedBox') hasDecor = true;
        if (x.name == 'ColoredBox') hasColored = true;
      } else {
        hasOther = true;
      }
    }
    final kinds = (hasSnapped ? 1 : 0) + (hasDecor ? 1 : 0) + (hasColored ? 1 : 0);
    if (kinds < 2) return null;
    final target = hasSnapped ? 'SnappedBackground' : 'DecoratedBox';
    Call convert(Call c) {
      if (c.name == target) return c;
      if (c.name == 'DecoratedBox' && target == 'SnappedBackground') {
        _usesCssBox = true;
        return Call('SnappedBackground', named: {...c.named, 'snap': const Lit('false')}, ctorConst: c.ctorConst)
          ..why = c.why ?? 'the border and background share pixel-aligned paint edges';
      }
      if (c.name == 'ColoredBox') {
        if (target == 'SnappedBackground') _usesCssBox = true;
        return Call(
          target,
          named: {
            if (c.named['key'] case final k?) 'key': k,
            'decoration': Call('BoxDecoration', named: {'color': c.named['color']}),
            if (target == 'SnappedBackground') 'snap': const Lit('false'),
            if (c.named['child'] case final ch?) 'child': ch,
          },
          ctorConst: c.ctorConst,
        )..why = c.why;
      }
      return c;
    }

    // If all entries are paint wrappers, unify directly. If some entries lack a
    // paint wrapper altogether (e.g., transparent at rest, painted on hover),
    // unify the painted entries first so `_neutralWrap` can wrap the bare ones.
    if (!hasOther) {
      return [for (final x in xs) convert(x as Call)];
    }
    if (xs.any((x) => x is Call && _paintWrapperNames.contains(x.name) && x.named['child'] == null)) {
      return null;
    }
    final normalized = [for (final x in xs) x is Call && _paintWrapperNames.contains(x.name) ? convert(x) : x];
    return _neutralWrap(normalized);
  }

  /// The wrappers with a value at which they do nothing, by name: the
  /// argument and that value.
  static const _neutralWrappers = {
    'FractionalTranslation': ('translation', 'Offset.zero'),
    'Transform.translate': ('offset', 'Offset.zero'),
    'Transform.rotate': ('angle', '0'),
    'Transform.scale': ('scale', '1'),
    'Opacity': ('opacity', '1'),
    'Padding': ('padding', 'EdgeInsets.zero'),
    'ConstrainedBox': ('constraints', 'BoxConstraints()'),
    'DecoratedBox': ('decoration', 'BoxDecoration()'),
    'SnappedBackground': ('decoration', 'BoxDecoration()'),
    'ColoredBox': ('color', 'Color(0x00000000)'),
    'ColorFiltered': ('colorFilter', 'ColorFilter.mode(Color(0x00000000), BlendMode.dst)'),
    'ClipRect': ('clipBehavior', 'Clip.none'),
  };

  static bool _containsCallNamed(X root, String name) {
    var found = false;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (found || !seen.add(x)) return;
      if (x is Call && x.name == name) {
        found = true;
        return;
      }
      if (x is Ref) {
        walk(x.body);
        return;
      }
      x.forEachChild(walk);
    }

    walk(root);
    return found;
  }

  /// Merges contiguous merge-compatible sub-runs inside a 3+ band `Pick` when
  /// full-list merging failed because another band genuinely switched widgets
  /// (e.g. `Column | Text.rich | Text.rich` merges the two `Text.rich` bands).
  X? _mergePartialBandRuns(List<X> xs) {
    String? mergeKey(X x) => switch (x) {
      Call c when c.pos.isEmpty && (c.name == 'Row' || c.name == 'Column' || c.name == 'Flex') => 'Flex:${c.ctorConst}',
      Call c when c.pos.isEmpty && (c.name == 'ClipRRect' || c.name == 'ClipRect') && !c.named.containsKey('clipper') =>
        'Clip:${c.ctorConst}',
      Call c
          when c.pos.isEmpty &&
              _paintWrapperNames.contains(c.name) &&
              !(c.name == 'DecoratedBox' && c.named.containsKey('position')) =>
        'Paint:${c.ctorConst}',
      Call c when c.name == 'StateOwner' =>
        c.named['id'] == null
            ? 'StateOwner:null:${c.ctorConst}'
            : (c.named['id'] is Lit ? 'StateOwner:${(c.named['id']! as Lit).code}:${c.ctorConst}' : null),
      Call c when c.name == 'context.state' || c.name == 'context.stateOf' => null,
      Call c => 'Call:${c.name}:${c.pos.length}:${c.ctorConst}',
      Ref r when r.id.isNotEmpty => 'Ref:${r.id}',
      Named nm => 'Named:${nm.name}',
      ListX l when l is! MapX => 'List',
      _ => null,
    };

    final slices = <(int, int)>[];
    var i = 0;
    while (i < xs.length) {
      final k = mergeKey(xs[i]);
      var j = i;
      if (k != null) {
        while (j + 1 < xs.length && mergeKey(xs[j + 1]) == k) {
          j++;
        }
      }
      slices.add((i, j));
      i = j + 1;
    }
    if (slices.length <= 1 || slices.every((s) => s.$1 == s.$2)) return null;

    final origBandStarts = _bandStarts;
    final origBaseBand = _baseBand;
    final origMergingBands = _mergingBands;
    final runs = <(int, X)>[];
    for (final (lo, hi) in slices) {
      final X val;
      if (lo == hi) {
        val = xs[lo];
      } else {
        _bandStarts = origBandStarts.sublist(lo, hi + 1);
        _baseBand = (origBaseBand >= lo && origBaseBand <= hi) ? origBaseBand - lo : 0;
        _mergingBands = false;
        try {
          val = _mergeValues(xs.sublist(lo, hi + 1));
        } finally {
          _bandStarts = origBandStarts;
          _baseBand = origBaseBand;
          _mergingBands = origMergingBands;
        }
      }
      if (runs.isEmpty || !_same(val, runs.last.$2)) {
        runs.add((origBandStarts[lo], val));
      }
    }
    return _pickRuns(runs);
  }

  /// [xs] with a wrapper that some of them have round the others too, at
  /// its neutral value ([_neutralWrappers]); null where none fits.
  List<X>? _neutralWrap(List<X> xs) {
    // ParentDataWidgets must remain direct children of their Flex/Stack/Tracks
    // parent; never wrap them inside a neutral paint/transform wrapper.
    if (xs.any(_isParentDataWidget)) return null;
    bool isExtraNeutral(String name) =>
        name == 'SizedBox' || name == 'LineBox' || name == 'StickyBlock' || name == 'Inset';
    // The neutral wrappers [x] starts with, outermost first.
    List<String> chain(X x) {
      final names = <String>[];
      while (x is Call &&
          (_neutralWrappers.containsKey(x.name) || isExtraNeutral(x.name)) &&
          x.named['child'] != null) {
        names.add(x.name);
        x = x.named['child']!;
      }
      return names;
    }

    X peelNeutral(X node) {
      var cur = node;
      while (true) {
        if (cur is Ref && cur.paintBoundary) {
          cur = cur.body;
          continue;
        }
        if (cur is Call &&
            cur.pos.isEmpty &&
            (_neutralWrappers.containsKey(cur.name) || isExtraNeutral(cur.name)) &&
            cur.named['child'] != null) {
          cur = cur.named['child']!;
          continue;
        }
        return cur;
      }
    }

    bool childAligns(Call wrapper) {
      final xCore = peelNeutral(wrapper.named['child']!);
      final xIds = _outerIds(xCore);
      return xs.any((y) {
        if (y is Call && y.name == wrapper.name) return false;
        final yCore = peelNeutral(y);
        if (xCore is Call && yCore is Call && xCore.name == yCore.name) return true;
        if (xIds.isNotEmpty && _outerIds(yCore).any(xIds.contains)) return true;
        return false;
      });
    }

    final chains = [for (final x in xs) chain(x)];
    // Prefer outer CSS transform/opacity/padding wrappers before paint wrappers
    // so `Transform.scale` wraps `SnappedBackground` (matching CSS stacking order)
    // and paint wrappers inside merge into a single widget.
    for (final wantPaint in const [false, true]) {
      for (final x in xs) {
        if (x is! Call || x.pos.isNotEmpty || x.named['child'] == null) continue;
        final isPaint = _paintWrapperNames.contains(x.name);
        if (isPaint != wantPaint) continue;
        final isSized = x.name == 'SizedBox';
        final isLineBox = x.name == 'LineBox';
        final isStickyBlock = x.name == 'StickyBlock';
        final isInset = x.name == 'Inset';
        final n = _neutralWrappers[x.name];
        if (n == null && !isSized && !isLineBox && !isStickyBlock && !isInset) continue;
        if (xs.every((y) => y is Call && y.name == x.name)) return null;
        // Only where the others lack it altogether: one that has it further in
        // has other wrappers round it first, which go round this one.
        if (chains.any((c) => c.isNotEmpty && c.first != x.name && c.contains(x.name))) continue;
        // Nor between a flow nested in a FloatFlow and that one, which would
        // not walk through it to the flow it lays out.
        if (!_Flow._hostedThrough.contains(x.name) && xs.any(_Flow._reachesNested)) continue;
        // Transform.scale uses scaleX/scaleY (before _tidy collapses them) plus
        // optional alignment/origin; Transform.rotate also carries alignment/origin.
        // Identity scale (1, 1) and rotation (0) are no-ops for any alignment/origin.
        final neutralArgs = <String, X>{};
        if (x.name == 'Transform.scale') {
          if (x.named.keys.any(
            (k) =>
                k != 'scale' &&
                k != 'scaleX' &&
                k != 'scaleY' &&
                k != 'alignment' &&
                k != 'origin' &&
                k != 'child' &&
                k != 'key',
          )) {
            continue;
          }
          if (x.named.containsKey('scale')) {
            neutralArgs['scale'] = const Lit('1');
          } else {
            neutralArgs['scaleX'] = const Lit('1');
            neutralArgs['scaleY'] = const Lit('1');
          }
          if (x.named['alignment'] case final a?) neutralArgs['alignment'] = a;
          if (x.named['origin'] case final o?) neutralArgs['origin'] = o;
        } else if (x.name == 'Transform.rotate') {
          if (x.named.keys.any(
            (k) => k != 'angle' && k != 'alignment' && k != 'origin' && k != 'child' && k != 'key',
          )) {
            continue;
          }
          neutralArgs['angle'] = const Lit('0');
          if (x.named['alignment'] case final a?) neutralArgs['alignment'] = a;
          if (x.named['origin'] case final o?) neutralArgs['origin'] = o;
        } else if (x.name == 'SnappedBackground') {
          if (x.named.keys.any(
            (k) => k != 'decoration' && k != 'beforeScale' && k != 'snap' && k != 'child' && k != 'key',
          )) {
            continue;
          }
          if (!_isDecorationExpr(x.named['decoration'])) continue;
          neutralArgs['decoration'] = Call('BoxDecoration');
          if (x.named['beforeScale'] case final b?) neutralArgs['beforeScale'] = b;
          if (x.named['snap'] case final s?) neutralArgs['snap'] = s;
        } else if (x.name == 'DecoratedBox') {
          if (x.named.keys.any((k) => k != 'decoration' && k != 'position' && k != 'child' && k != 'key')) continue;
          if (!_isDecorationExpr(x.named['decoration'], anyDecoration: true)) continue;
          final pos = x.named['position'];
          if (xs.any((y) => y is Call && y.name == 'DecoratedBox' && !_same(y.named['position'], pos))) continue;
          neutralArgs['decoration'] = Call('BoxDecoration');
          if (pos != null) neutralArgs['position'] = pos;
        } else if (x.name == 'ColoredBox') {
          if (x.named.keys.any((k) => k != 'color' && k != 'child' && k != 'key')) continue;
          neutralArgs['color'] = Call('Color', pos: [const Lit('0x00000000')]);
        } else if (x.name == 'ColorFiltered') {
          if (x.named.keys.any((k) => k != 'colorFilter' && k != 'child' && k != 'key')) continue;
          neutralArgs['colorFilter'] = Call(
            'ColorFilter.mode',
            pos: [
              Call('Color', pos: [const Lit('0x00000000')]),
              const Lit('BlendMode.dst'),
            ],
          );
        } else if (x.name == 'ConstrainedBox') {
          if (x.named.keys.any((k) => k != 'constraints' && k != 'child' && k != 'key')) continue;
          neutralArgs['constraints'] = Call('BoxConstraints');
        } else if (isSized) {
          if (x.named.keys.any((k) => k != 'width' && k != 'height' && k != 'child' && k != 'key')) continue;
          if (!childAligns(x)) continue;
        } else if (isLineBox) {
          const allowed = {'keepWords', 'anywhere', 'lineHeight', 'height', 'ascent', 'child', 'key'};
          if (x.named.keys.any((k) => !allowed.contains(k))) continue;
          var hasLineH = false;
          var hasRatioH = false;
          var hasAnywhere = false;
          var hasKeepWords = false;
          var invalidOther = false;
          for (final y in xs) {
            if (y is Call && y.name == 'LineBox') {
              if (y.named.keys.any((k) => !allowed.contains(k))) {
                invalidOther = true;
                break;
              }
              if (y.named['lineHeight'] != null) hasLineH = true;
              if (y.named['height'] != null) hasRatioH = true;
              final aw = y.named['anywhere'];
              if (aw != null && (aw is! Lit || aw.code != 'false')) hasAnywhere = true;
              final kw = y.named['keepWords'];
              if (kw == null || kw is! Lit || kw.code != 'false') hasKeepWords = true;
            } else {
              var direct = y;
              while (direct is Ref && direct.paintBoundary) {
                direct = direct.body;
              }
              if (direct is! Call ||
                  (direct.name != 'Text' && direct.name != 'Text.rich' && direct.name != 'RichText')) {
                invalidOther = true;
                break;
              }
              if (direct.named['softWrap'] is Lit && (direct.named['softWrap']! as Lit).code == 'false') {
                invalidOther = true;
                break;
              }
              final ov = direct.named['overflow'];
              if (ov != null &&
                  direct.named['maxLines'] == null &&
                  (ov is! Lit || (ov.code != 'TextOverflow.visible' && ov.code != '.visible'))) {
                invalidOther = true;
                break;
              }
            }
          }
          if (invalidOther ||
              (hasLineH && hasRatioH) ||
              (_variants != null && hasAnywhere && hasKeepWords) ||
              !childAligns(x)) {
            continue;
          }
          neutralArgs['keepWords'] = const Lit('false');
        } else if (isStickyBlock) {
          if (x.named.keys.any((k) => k != 'inset' && k != 'child' && k != 'key')) continue;
          if (xs.any((y) => !(y is Call && y.name == 'StickyBlock') && _containsCallNamed(y, 'Sticky'))) continue;
          if (!childAligns(x)) continue;
          if (x.named['inset'] case final ins?) neutralArgs['inset'] = ins;
        } else if (isInset) {
          const allowed = {
            'insets',
            'shares',
            'least',
            'most',
            'mostShares',
            'room',
            'fits',
            'ofRoom',
            'keepsHeight',
            'height',
            'child',
            'key',
          };
          if (x.named.keys.any((k) => !allowed.contains(k))) continue;
          if (!childAligns(x)) continue;
          neutralArgs['insets'] = const Lit('EdgeInsets.zero');
        } else {
          if (x.named.keys.any((k) => k != n!.$1 && k != 'child' && k != 'key')) continue;
          neutralArgs[n!.$1] = Lit(n.$2);
        }
        return [
          for (final y in xs)
            y is Call && y.name == x.name
                ? y
                : (Call(x.name, named: {...neutralArgs, 'child': y}, ctorConst: x.ctorConst)..why = x.why),
        ];
      }
    }
    // Align childless `DecoratedBox(decoration: ...)` (e.g., an empty element's
    // inset-shadow layer present only in keyframe/hover states) with `null` so
    // the decorations merge into a typed `Decoration` track instead of falling
    // back to a `Widget`-valued leaf (`ConstantTween<dynamic>(DecoratedBox)`).
    Call? leafDecorSample;
    var hasNullLeaf = false;
    var allLeafDecorOrNull = true;
    for (final x in xs) {
      if (x is Lit && x.code == 'null') {
        hasNullLeaf = true;
      } else if (x is Call &&
          x.name == 'DecoratedBox' &&
          x.pos.isEmpty &&
          x.named['child'] == null &&
          x.named.keys.every((k) => k == 'decoration' || k == 'position' || k == 'key') &&
          _isDecorationExpr(x.named['decoration'], anyDecoration: true)) {
        if (leafDecorSample != null && !_same(leafDecorSample.named['position'], x.named['position'])) {
          allLeafDecorOrNull = false;
          break;
        }
        leafDecorSample ??= x;
      } else {
        allLeafDecorOrNull = false;
        break;
      }
    }
    if (allLeafDecorOrNull && hasNullLeaf && leafDecorSample != null) {
      final pos = leafDecorSample.named['position'];
      return [
        for (final y in xs)
          y is Call
              ? y
              : (Call(
                  'DecoratedBox',
                  named: {'decoration': Call('BoxDecoration'), if (pos != null) 'position': pos},
                  ctorConst: leafDecorSample.ctorConst,
                )..why = leafDecorSample.why),
      ];
    }
    return null;
  }

  X _pickAt(X x, int from) => x is Pick ? x.runs.lastWhere((r) => r.$1 <= from, orElse: () => x.runs.first).$2 : x;

  /// [xs] with each element subtree they hold made one widget: its bodies
  /// merged over the bands or variants, the same widget wherever a side of
  /// the fork holds it, so a fork copies only what is around elements.
  ///
  /// One side can itself hold an element more than once, each over other
  /// widths (a root that is one scroller below 1024 and another from there).
  /// Those are the element's forms over the widths each is shown at, and its
  /// one widget is them merged over those widths ([_mergeForms]).
  List<X> _hoist(List<X> xs, {Set<String>? only}) {
    // Memoize by AST object identity so shared subtrees across hundreds of
    // variants are scanned and rewritten at most once, preserving object
    // identity (and all structural-id caches) everywhere nothing is hoisted.
    // Each element is found with the widths the forks inside [x] show it over.
    final refsOf = Map<X, Map<Ref, _Widths>>.identity();
    Map<Ref, _Widths> scanRefs(X x) {
      if (refsOf[x] case final cached?) return cached;
      final result = Map<Ref, _Widths>.identity();
      void include(X child, [_Widths widths = _Widths.all]) {
        for (final MapEntry(key: ref, value: seen) in scanRefs(child).entries) {
          final active = identical(widths, _Widths.all) ? seen : seen.intersect(widths);
          if (active.isEmpty) continue;
          result[ref] = result[ref]?.union(active) ?? active;
        }
      }

      switch (x) {
        case Ref r when r.id.isNotEmpty && !r.pinned && !r.paintBoundary && (only == null || only.contains(r.id)):
          result[r] = _Widths.all;
        case Ref r:
          return refsOf[x] = scanRefs(r.body);
        case Pick p:
          for (final (i, (from, v)) in p.runs.indexed) {
            final end = i + 1 < p.runs.length ? p.runs[i + 1].$1 : double.infinity;
            include(v, _Widths.band(i == 0 ? 0 : from, end));
          }
        case Sel s when page.hasFractionalBands && s.renames.isEmpty && s.flag is Lit:
          final widths = _guardWidths(CondTest.parse((s.flag as Lit).code));
          include(s.on, widths);
          include(s.off, widths.complement);
        case Cond c:
          include(c.item, _guardWidths(c.testExpr));
        default:
          x.forEachChild(include);
      }
      return refsOf[x] = result.isEmpty ? const {} : result;
    }

    final overBands = _variants == null && xs.length == _bandStarts.length;
    final found = <String, List<Map<Ref, _Widths>>>{};
    for (final (i, x) in xs.indexed) {
      final lo = overBands && i > 0 ? _bandWidth(_bandStarts[i]) : 0;
      final hi = overBands && i + 1 < xs.length ? _bandWidth(_bandStarts[i + 1]) : double.infinity;
      final band = _Widths.band(lo, hi);
      for (final MapEntry(key: ref, value: widths) in scanRefs(x).entries) {
        final active = widths.intersect(band);
        if (active.isEmpty) continue;
        final sides = found[ref.id] ??= [for (final _ in xs) Map.identity()];
        sides[i][ref] = active;
      }
    }
    if (found.isEmpty) return xs;
    final shared = <String, Ref>{};
    for (final MapEntry(key: id, value: sides) in found.entries) {
      final rs = [for (final side in sides) side.keys.firstOrNull];
      final b = rs.firstWhere((r) => r != null)!;
      final forked = sides.any((side) => side.length > 1);
      if (!forked && rs.every((r) => r == null || identical(r, b))) {
        shared[id] = _bandCaches != null ? _withBody(b, b.body, forced: true) : (b..forced = true);
        continue;
      }
      final owner = _mergeOwner;
      _mergeOwner = id;
      final body = forked ? _mergeForms(sides) : _merge([for (final r in rs) r?.body]);
      _mergeOwner = owner;
      if (body == null) continue;
      shared[id] = Ref(
        body,
        hint: b.hint,
        forced: true,
        name: b.name,
        id: id,
        extractable: b.extractable,
        paintBoundary: b.paintBoundary,
      );
    }
    final swapped = Map<X, X>.identity();
    X swap(X x) {
      if (swapped[x] case final cached?) return cached;
      final refs = refsOf[x];
      if (refs == null || refs.isEmpty) return x;
      if (x is Ref && refs.containsKey(x)) return shared[x.id] ?? x;
      return swapped[x] = _mapChildren(x, swap);
    }

    return [for (final x in xs) swap(x)];
  }

  /// One body for an element that a side of a fork holds in more than one form,
  /// each [sides] entry being (the form, the widths it is shown over): merged
  /// over the sides at each run of widths, and those merged as bands are.
  X? _mergeForms(List<Map<Ref, _Widths>> sides) {
    // Keep the original forks when widths alone cannot distinguish their
    // bodies, or a boundary cannot be represented on this page's schedule.
    final edges = {
      for (final side in sides)
        for (final widths in side.values)
          for (final (lo, hi) in widths.ranges) ...[lo, if (hi.isFinite) hi],
    }.toList()..sort();
    final forms = <(int, List<Ref?>)>[];
    for (final edge in edges) {
      final row = <Ref?>[];
      for (final side in sides) {
        Ref? match;
        for (final MapEntry(key: ref, value: widths) in side.entries) {
          if (!widths.ranges.any((r) => r.$1 <= edge && edge < r.$2)) continue;
          if (match != null) return null;
          match = ref;
        }
        row.add(match);
      }
      if (row.every((r) => r == null)) continue;
      if (forms.isNotEmpty && row.indexed.every((r) => identical(r.$2, forms.last.$2[r.$1]))) continue;
      final from = page.hasFractionalBands ? page.bandWidths.indexOf(edge) : edge.toInt();
      if (from < 0 || _bandWidth(from) != edge) return null;
      forms.add((from, row));
    }
    X over(List<Ref?> row) {
      final there = [for (final r in row) ?r];
      return there.length == 1 && _variants == null ? there.single.body : _merge([for (final r in row) r?.body]);
    }

    final bodies = [for (final (_, row) in forms) over(row)];
    if (bodies.length == 1) return bodies.single;
    final variants = _variants, bandStarts = _bandStarts, baseBand = _baseBand;
    _variants = null;
    _bandStarts = [for (final (from, _) in forms) from];
    _baseBand = math.max(
      0,
      _bandStarts.lastIndexWhere((s) => (page.hasFractionalBands ? page.bandWidths[s] : s) <= page.width),
    );
    try {
      return _merge(bodies);
    } finally {
      _variants = variants;
      _bandStarts = bandStarts;
      _baseBand = baseBand;
    }
  }

  /// The ids of the outermost element widgets in [x].
  Set<String> _outerIds(X x) {
    final cache = _bandCaches;
    return cache == null ? _readOuterIds(x) : cache.outerIds[x] ??= _readOuterIds(x);
  }

  Set<String> _readOuterIds(X x) {
    if (x is Ref) return x.id.isNotEmpty && !x.paintBoundary ? {x.id} : _outerIds(x.body);
    Set<String>? out;
    x.forEachChild((c) {
      final ids = _outerIds(c);
      if (ids.isNotEmpty) (out ??= <String>{}).addAll(ids);
    });
    return out ?? const {};
  }

  bool _holdsElement(X x) {
    if (x is Ref) return true;
    if (x is Lit || x is Param || x is Tap) return false;
    var hit = false;
    void visit(X child) {
      if (hit) return;
      if (child is Ref) {
        hit = true;
      } else if (child is! Lit && child is! Param && child is! Tap) {
        child.forEachChild(visit);
      }
    }

    x.forEachChild(visit);
    return hit;
  }

  /// A list's items matched across the bands by element id (else by kind
  /// and place), each merged; one missing over some bands is an \`if\`.
  X _mergeList(List<ListX> ls) {
    String forPrefix(X x) {
      var cur = x;
      while (cur is Cond) {
        cur = cur.item;
      }
      if (cur is! ForX) return '';
      final dataKey = cur.data == null ? '' : (_sameIds != null ? '${_sameId(cur.data!)}' : cur.data!.render(false));
      return 'for:${cur.binder}:${cur.indexBinder}:${cur.count ?? ''}:${cur.countExpr ?? ''}:$dataKey:';
    }

    String baseItemKey(X x, Map<String, int> seen) {
      final fp = forPrefix(x);
      final id = _idOf(x);
      if (id != null) return '$fp$id';
      final kind = x is Call ? x.name : x.runtimeType.toString();
      final n = seen['$fp#$kind'] = (seen['$fp#$kind'] ?? 0) + 1;
      return '$fp#$kind#$n';
    }

    // Fast path for position-aligned lists with no inserts, removals, or order
    // changes (e.g., hundreds of sibling rows where each `:hover` variant only
    // patches one row). Avoids O(N * V) map construction and full-variant scans
    // while preserving exact subset/dark/anim semantics.
    final baseList = ls[_baseIndex];
    final itemCount = baseList.items.length;
    if (itemCount >= 2 && ls.length >= 2) {
      var sameLen = true;
      final baseOrder = baseList.flexOrder;
      final hasOrder = baseOrder != null && baseOrder.length == itemCount;
      var sameOrder = true;
      for (var i = 0; i < ls.length; i++) {
        if (i == _baseIndex) continue;
        final l = ls[i];
        if (l.items.length != itemCount) {
          sameLen = false;
          break;
        }
        final fo = l.flexOrder;
        if (hasOrder) {
          if (fo == null || fo.length != itemCount) {
            sameOrder = false;
            break;
          }
          for (var j = 0; j < itemCount; j++) {
            if (fo[j] != baseOrder[j]) {
              sameOrder = false;
              break;
            }
          }
          if (!sameOrder) break;
        } else if (fo != null) {
          sameOrder = false;
          break;
        }
      }
      if (sameLen && sameOrder) {
        final baseIds = List<String?>.filled(itemCount, null);
        final seenBaseIds = <String>{};
        var distinctBaseIds = true;
        for (var j = 0; j < itemCount; j++) {
          final item = baseList.items[j];
          if (item is Cond || item is ForX) {
            distinctBaseIds = false;
            break;
          }
          final id = _idOf(item);
          if (id == null || !seenBaseIds.add(id)) {
            distinctBaseIds = false;
            break;
          }
          baseIds[j] = id;
        }
        if (distinctBaseIds) {
          final changedAt = List<List<int>?>.filled(itemCount, null);
          var aligned = true;
          for (var i = 0; i < ls.length && aligned; i++) {
            if (i == _baseIndex) continue;
            final items = ls[i].items;
            for (var j = 0; j < itemCount; j++) {
              final cur = items[j];
              final baseItem = baseList.items[j];
              if (identical(cur, baseItem)) continue;
              if (cur is Cond || cur is ForX || _idOf(cur) != baseIds[j]) {
                aligned = false;
                break;
              }
              final oids = _outerIds(cur);
              if (oids.length != 1 || oids.single != baseIds[j]) {
                aligned = false;
                break;
              }
              (changedAt[j] ??= <int>[]).add(i);
            }
          }
          if (aligned) {
            // Verify base items at changed positions also have single matching outerId
            // so no cross-slot element hoisting (`across`) could ever be missed.
            for (var j = 0; j < itemCount; j++) {
              if (changedAt[j] == null) continue;
              final boids = _outerIds(baseList.items[j]);
              if (boids.length != 1 || boids.single != baseIds[j]) {
                aligned = false;
                break;
              }
            }
          }
          if (aligned) {
            final variants = _variants;
            if (variants == null) {
              final out = List<X>.generate(itemCount, (j) {
                if (changedAt[j] == null) return baseList.items[j];
                return _merge([for (final l in ls) l.items[j]]);
              });
              return ListX(out, flexOrder: hasOrder ? baseOrder : null);
            }
            var darkIdx = -1;
            final animIndices = <int>[];
            final compoundByAtom = <String, List<int>>{};
            for (var i = 1; i < ls.length; i++) {
              final g = variants.groups[i - 1];
              if (g.anim) {
                animIndices.add(i);
              } else if (g.key == 'scheme:dark') {
                darkIdx = i;
              } else if (g.atoms.length > 1 || g.isDark) {
                for (final a in g.atoms) {
                  (compoundByAtom[a] ??= <int>[]).add(i);
                }
              }
            }
            final simpleIndependent = darkIdx == -1 && animIndices.isEmpty && compoundByAtom.isEmpty;
            final out = List<X>.generate(itemCount, (j) {
              final changed = changedAt[j];
              if (changed == null) return baseList.items[j];
              if (simpleIndependent) {
                final subVals = <X?>[baseList.items[j], for (final i in changed) ls[i].items[j]];
                final subGroups = <_Group>[for (final i in changed) variants.groups[i - 1]];
                _variants = _Variants(subGroups);
                try {
                  return _merge(subVals);
                } finally {
                  _variants = variants;
                }
              }
              if (darkIdx > 0 && changed.contains(darkIdx)) {
                return _merge([for (final l in ls) l.items[j]]);
              }
              final keepSet = <int>{...changed, ...animIndices};
              for (final i in changed) {
                for (final a in variants.groups[i - 1].atoms) {
                  if (compoundByAtom[a] case final extra?) keepSet.addAll(extra);
                }
              }
              if (keepSet.length * 2 >= ls.length) {
                return _merge([for (final l in ls) l.items[j]]);
              }
              final keepList = keepSet.toList()..sort();
              final subVals = <X?>[baseList.items[j], for (final i in keepList) ls[i].items[j]];
              final subGroups = <_Group>[for (final i in keepList) variants.groups[i - 1]];
              _variants = _Variants(subGroups);
              try {
                return _merge(subVals);
              } finally {
                _variants = variants;
              }
            });
            return ListX(out, flexOrder: hasOrder ? baseOrder : null);
          }
        }
      }
    }

    // When every input list carries CSS `(order, docIndex)` metadata from a
    // flex/grid container whose children reorder across states, merge directly
    // by `(order, docIndex, baseKey)` buckets sorted in `(order ASC, doc ASC)`.
    // For each source item appearing across multiple `order` buckets under
    // `_variants`, compute a single mutually exclusive cascade over its order
    // profiles so independent states (e.g. `:active` + `:focus`) never render
    // duplicate copies of one item, while keeping distinct items independent.
    if (ls.every((l) => l.flexOrder != null && l.flexOrder!.length == l.items.length)) {
      const keyableWidgets = <String>{
        'FlexCell',
        'TrackCell',
        'Expanded',
        'Flexible',
        'Positioned',
        'Align',
        'Center',
        'Container',
        'ColoredBox',
        'DecoratedBox',
        'Padding',
        'SizedBox',
        'ConstrainedBox',
        'FractionallySizedBox',
        'IntrinsicWidth',
        'IntrinsicHeight',
        'Opacity',
        'Transform',
        'ClipRect',
        'ClipRRect',
        'ClipPath',
        'ClipOval',
        'Focus',
        'Listener',
        'MouseRegion',
        'GestureDetector',
        'Semantics',
        'DefaultTextStyle',
        'Text',
        'RichText',
        'Row',
        'Column',
        'Flex',
        'Wrap',
        'Stack',
        'FlexLine',
        'Tracks',
        'StickyBlock',
        'LineBox',
        'KeyedSubtree',
      };

      X attachKeyToWidget(X w, Call keyExpr) {
        if (w case final Cond c) {
          return c.withItem(attachKeyToWidget(c.item, keyExpr));
        }
        if (w case final Pick p) {
          return Pick([for (final (bp, v) in p.runs) (bp, attachKeyToWidget(v, keyExpr))], p.tokens);
        }
        if (w is Call && keyableWidgets.contains(w.name)) {
          if (w.named.containsKey('key')) return w;
          return Call(
              w.name,
              pos: w.pos,
              named: {'key': keyExpr, ...w.named},
              ctorConst: w.ctorConst,
              hostCall: w.hostCall,
            )
            ..why = w.why
            ..sourceNode = w.sourceNode;
        }
        if (w is Call && w.named.containsKey('key')) return w;
        if (_isParentDataWidget(w)) return w;
        return Call('KeyedSubtree', named: {'key': keyExpr, 'child': w}, ctorConst: true);
      }

      // Attach a deferred emitter-owned private `_Sk(slot)` key; loop binder
      // tuples are materialized AFTER `_scopeStates` and `alphaRenameShadowingForX`
      // inside `_keyDynamicStatefulBoundaries` so nested shadowing binders are
      // disambiguated first and keys never collide with host `ValueKey`s.
      X attachSiblingKey(X x, int skSlot) {
        if (x case final Cond c) {
          return c.withItem(attachSiblingKey(c.item, skSlot));
        }
        if (x case final ForX f) {
          if (f.countExpr == null && f.count == null) return f;
          return f.withParts(f.data, attachSiblingKey(f.body, skSlot));
        }
        final keyExpr = Call(_skClassName, pos: [Lit('$skSlot')], ctorConst: true);
        return attachKeyToWidget(x, keyExpr);
      }

      final keyMeta = <String, (int, int, int, String, bool)>{};
      List<(String, X)> ordKeyList(ListX l, {bool record = false}) {
        final seen = <String, int>{};
        final occs = <String, int>{};
        final fo = l.flexOrder!;
        return [
          for (var j = 0; j < l.items.length; j++)
            () {
              final x = l.items[j];
              final (ord, doc) = fo[j];
              final hasId = _idOf(x) != null;
              final bk = baseItemKey(x, seen);
              final raw = '$bk@ord:$ord:$doc';
              final occ = occs[raw] = (occs[raw] ?? 0) + 1;
              final key = occ == 1 ? raw : '$raw#$occ';
              if (record) keyMeta[key] = (ord, doc, occ, bk, hasId);
              return (key, x);
            }(),
        ];
      }

      final holders = <String, Set<String>>{};
      for (final l in ls) {
        for (final (key, x) in ordKeyList(l)) {
          for (final id in _outerIds(x)) {
            (holders[id] ??= {}).add(key);
          }
        }
      }
      final across = {
        for (final MapEntry(:key, :value) in holders.entries)
          if (value.length > 1) key,
      };
      if (across.isNotEmpty) ls = _hoist(ls, only: across).cast<ListX>();
      final ordKeyed = [for (final l in ls) ordKeyList(l, record: true)];
      final ordByKey = [
        for (final list in ordKeyed) {for (final e in list.reversed) e.$1: e.$2},
      ];
      final sortedKeys = keyMeta.keys.toList()
        ..sort((a, b) {
          final ma = keyMeta[a]!;
          final mb = keyMeta[b]!;
          final c1 = ma.$1.compareTo(mb.$1);
          if (c1 != 0) return c1;
          final c2 = ma.$2.compareTo(mb.$2);
          if (c2 != 0) return c2;
          final c3 = ma.$3.compareTo(mb.$3);
          return c3 != 0 ? c3 : a.compareTo(b);
        });

      final bucketsByItem = <String, List<String>>{};
      final itemOfKey = <String, String>{};
      final itemKeySlot = <String, int>{};
      for (final k in sortedKeys) {
        final m = keyMeta[k]!;
        final occSuffix = m.$3 == 1 ? '' : '#${m.$3}';
        final itemId = m.$5 ? '${m.$4}$occSuffix' : '${m.$4}@${m.$2}$occSuffix';
        itemOfKey[k] = itemId;
        (bucketsByItem[itemId] ??= <String>[]).add(k);
      }
      final anyReorderingItem = bucketsByItem.values.any((b) => b.length > 1);
      final bucketGuard = <String, String>{};
      final bandFactoredItems = <String>{};
      final hoverReorderedItems = <String>{};

      if (_variants != null) {
        final v = _variants!;
        bool sameProfile(List<String> a, List<String> b) {
          if (a.length != b.length) return false;
          for (var i = 0; i < a.length; i++) {
            if (a[i] != b[i]) return false;
          }
          return true;
        }

        String stripRevealKey(String key) {
          if (_revealStripKey != null && key.startsWith('$_revealStripKey ')) {
            return key.substring(_revealStripKey!.length + 1);
          }
          return key;
        }

        String stateCond(String k) => k == 'scheme:dark' ? 'context.isDark' : 'context.isOn(${str(_sk(k))})';

        for (final entry in bucketsByItem.entries) {
          final itemId = entry.key;
          final buckets = entry.value;
          if (buckets.length <= 1) continue;

          // Separate independent item visibility (`display: none` vs present)
          // from `order` bucket selection per width band so an order-only
          // state (e.g. `:active { order: 1 }`) never clobbers an independent
          // visibility state (e.g. `:hover { display: none }`), while explicit
          // compound overrides (e.g. `:hover:active { display: block }`) win
          // via standard subset precedence.
          final bandGuards = <List<String>>[];
          var bandFactoredOk = true;
          final bandHoverReordered = <String>{};
          for (final (band, _) in _bandStarts.indexed) {
            final vis = <bool>[];
            final ordBucket = <int?>[];
            for (var i = 0; i < ls.length; i++) {
              int? hitBucket;
              for (var b = 0; b < buckets.length; b++) {
                final x = ordByKey[i][buckets[b]];
                if (x == null) continue;
                final activeAtW = x is Cond ? _guardInBand(x, band) : true;
                if (activeAtW == null) {
                  bandFactoredOk = false;
                  break;
                }
                if (activeAtW) {
                  if (hitBucket != null) {
                    bandFactoredOk = false;
                    break;
                  }
                  hitBucket = b;
                }
              }
              if (!bandFactoredOk) break;
              vis.add(hitBucket != null);
              ordBucket.add(hitBucket);
            }
            if (!bandFactoredOk) break;

            // 1. Visibility cascade for this band.
            final baseVis = vis[0];
            bool? darkVis;
            final emittedVis = <(Set<String>, bool)>[];
            final visOverrides = <(String, bool)>[];
            for (var i = 1; i < vis.length; i++) {
              final g = v.groups[i - 1];
              if (g.anim) continue;
              final cur = vis[i];
              if (g.key == 'scheme:dark') {
                if (cur != baseVis) darkVis = cur;
                continue;
              }
              final atoms = g.atoms;
              var effective = g.isDark && darkVis != null ? darkVis : baseVis;
              for (final (subAtoms, subVal) in emittedVis) {
                if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
                  effective = subVal;
                }
              }
              if (cur == effective) continue;
              emittedVis.add((atoms, cur));
              visOverrides.add((stripRevealKey(g.key), cur));
            }
            var visExpr = baseVis ? 'true' : 'false';
            if (darkVis != null && darkVis != baseVis) {
              visExpr = _boolIf('context.isDark', darkVis ? 'true' : 'false', visExpr);
            }
            for (final (k, val) in visOverrides) {
              visExpr = _boolIf(stateCond(k), val ? 'true' : 'false', visExpr);
            }

            if (visExpr == 'false') {
              bandGuards.add(List<String>.filled(buckets.length, 'false'));
              continue;
            }

            // 2. Order-bucket cascade for this band (ignoring absent variants
            //    so `display: none` never acts as an `order` override).
            final firstVisOrd = ordBucket.firstWhere((o) => o != null)!;
            final baseOrd = ordBucket[0] ?? firstVisOrd;
            int? darkOrd;
            final emittedOrd = <(Set<String>, int)>[];
            final ordOverrides = <(String, int)>[];
            for (var i = 1; i < ordBucket.length; i++) {
              final g = v.groups[i - 1];
              if (g.anim) continue;
              final cur = ordBucket[i];
              if (cur == null) continue;
              if (g.key == 'scheme:dark') {
                if (cur != baseOrd) darkOrd = cur;
                continue;
              }
              final atoms = g.atoms;
              var effective = g.isDark && darkOrd != null ? darkOrd : baseOrd;
              for (final (subAtoms, subOrd) in emittedOrd) {
                if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
                  effective = subOrd;
                }
              }
              if (cur == effective) continue;
              emittedOrd.add((atoms, cur));
              if (atoms.any((a) => a.endsWith(':hover'))) {
                bandHoverReordered.add(itemId);
              }
              ordOverrides.add((stripRevealKey(g.key), cur));
            }

            bandGuards.add([
              for (var b = 0; b < buckets.length; b++)
                () {
                  var ordExpr = baseOrd == b ? 'true' : 'false';
                  if (darkOrd != null && (darkOrd == b) != (baseOrd == b)) {
                    ordExpr = _boolIf('context.isDark', darkOrd == b ? 'true' : 'false', ordExpr);
                  }
                  for (final (k, targetB) in ordOverrides) {
                    ordExpr = _boolIf(stateCond(k), targetB == b ? 'true' : 'false', ordExpr);
                  }
                  return _andBool(visExpr, ordExpr);
                }(),
            ]);
          }

          if (bandFactoredOk) {
            bandFactoredItems.add(itemId);
            hoverReorderedItems.addAll(bandHoverReordered);
            for (var b = 0; b < buckets.length; b++) {
              final byExpr = <String, List<bool>>{};
              for (var bi = 0; bi < _bandStarts.length; bi++) {
                final gExpr = bandGuards[bi][b];
                if (gExpr == 'false') continue;
                (byExpr[gExpr] ??= List<bool>.filled(_bandStarts.length, false))[bi] = true;
              }
              var combined = 'false';
              for (final MapEntry(key: gExpr, value: mask) in byExpr.entries) {
                combined = _orBool(combined, _andBool(_test(mask), gExpr));
              }
              bucketGuard[buckets[b]] = combined;
            }
            continue;
          }

          // Fallback when an unparseable `Cond.test` prevents per-band factoring.
          final profiles = <List<String>>[
            for (var i = 0; i < ls.length; i++)
              [
                for (final bk in buckets)
                  switch (ordByKey[i][bk]) {
                    null => 'false',
                    final Cond c => c.test,
                    _ => 'true',
                  },
              ],
          ];
          final baseProf = profiles[0];
          List<String>? darkProf;
          final emitted = <(Set<String>, List<String>)>[];
          final overrides = <(String, List<String>)>[];
          for (var i = 1; i < profiles.length; i++) {
            final g = v.groups[i - 1];
            if (g.anim) continue;
            final p = profiles[i];
            if (g.key == 'scheme:dark') {
              if (!sameProfile(p, baseProf)) darkProf = p;
              continue;
            }
            final atoms = g.atoms;
            var effective = g.isDark && darkProf != null ? darkProf : baseProf;
            for (final (subAtoms, subProf) in emitted) {
              if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
                effective = subProf;
              }
            }
            if (sameProfile(p, effective)) continue;
            emitted.add((atoms, p));
            if (atoms.any((a) => a.endsWith(':hover'))) {
              hoverReorderedItems.add(itemId);
            }
            overrides.add((stripRevealKey(g.key), p));
          }
          for (var b = 0; b < buckets.length; b++) {
            var expr = baseProf[b];
            if (darkProf != null && darkProf[b] != baseProf[b]) {
              expr = _boolIf('context.isDark', darkProf[b], expr);
            }
            for (final (k, p) in overrides) {
              expr = _boolIf(stateCond(k), p[b], expr);
            }
            bucketGuard[buckets[b]] = expr;
          }
        }
      }

      // For each reordering logical item under `_variants`, assemble its
      // layout widget across ALL variants (regardless of which `order` bucket
      // each variant placed it in) so independent layout overrides such as
      // `:hover { width: 150px }` are preserved when `:active` or `:focus`
      // moves the item to another `order` position.
      final itemValsByItem = <String, List<X?>?>{};
      if (_variants != null) {
        for (final entry in bucketsByItem.entries) {
          final buckets = entry.value;
          if (buckets.length <= 1) continue;
          final vals = <X?>[];
          var usable = true;
          for (var i = 0; i < ls.length; i++) {
            final byK = ordByKey[i];
            final hits = <X>[
              for (final bk in buckets)
                if (byK[bk] case final x?) x,
            ];
            if (hits.isEmpty) {
              vals.add(null);
            } else if (hits.length == 1) {
              final x = hits.single;
              vals.add(x is Cond ? x.item : x);
            } else if (_bandStarts.length > 1) {
              final perBand = <X?>[];
              var ok = true;
              for (final (band, _) in _bandStarts.indexed) {
                X? match;
                for (final h in hits) {
                  if (h is Cond) {
                    final v = _guardInBand(h, band);
                    if (v == null) {
                      ok = false;
                      break;
                    }
                    if (v) {
                      match = h.item;
                      break;
                    }
                  } else {
                    match = h;
                    break;
                  }
                }
                if (!ok) break;
                perBand.add(match);
              }
              if (ok && perBand.any((x) => x != null)) {
                final savedVariants = _variants;
                _variants = null;
                try {
                  vals.add(_merge(perBand));
                } finally {
                  _variants = savedVariants;
                }
              } else {
                usable = false;
                break;
              }
            } else {
              usable = false;
              break;
            }
          }
          if (usable && vals.any((x) => x != null)) {
            itemValsByItem[entry.key] = vals;
          }
        }
      }

      final guardOwnerRx = RegExp(r"context\.isOn\('([^':]+):");
      bool disableEnclosingOwnerRefs(X x, Set<String> owners, Set<X> seen) {
        if (!seen.add(x)) return false;
        if (x is Ref) {
          final hit = disableEnclosingOwnerRefs(x.call ?? x.body, owners, seen);
          if (hit) {
            x.extractable = false;
            x.forced = false;
          }
          return hit;
        }
        var hit = false;
        if (x is Sel) {
          if (disableEnclosingOwnerRefs(x.on, owners, seen)) hit = true;
          if (disableEnclosingOwnerRefs(x.off, owners, seen)) hit = true;
          return hit;
        }
        if (x is Call && x.name == 'StateOwner') {
          if (x.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
            if (owners.contains(idLit.code.substring(1, idLit.code.length - 1))) hit = true;
          }
        }
        x.forEachChild((c) {
          if (disableEnclosingOwnerRefs(c, owners, seen)) hit = true;
        });
        return hit;
      }

      X wrapGuardOnForX(String guard, X item, [List<(Object, int)> tags = const [], bool emitterOwned = true]) {
        final cleanGuard = cleanDartExpr(guard);
        if (item case final Cond inner) {
          return wrapGuardOnForX(
            _andBool(cleanGuard, inner.test),
            inner.item,
            Cond.mergeTags(tags, inner.disjointTags),
            emitterOwned && inner.emitterOwned,
          );
        }
        if (!options.referenceOnly && item is ForX && (item.countExpr != null || item.count != null)) {
          final lb = item.countExpr != null ? item.binder : 'i';
          final canPush = (!options.keys && options.states) || !dartExprRefsIdentifier(cleanGuard, lb);
          final owners = canPush ? {for (final m in guardOwnerRx.allMatches(cleanGuard)) m[1]!} : const <String>{};
          if (owners.isNotEmpty && disableEnclosingOwnerRefs(item.body, owners, Set<X>.identity())) {
            return item.withParts(item.data, wrapGuardOnForX(cleanGuard, item.body, tags, emitterOwned));
          }
        }
        return Cond(cleanGuard, item, disjointTags: tags, emitterOwned: emitterOwned);
      }

      bool condPairProvenDisjoint(X a, X b) {
        if (a is! Cond || b is! Cond) return false;
        if (a.disjointTags.isNotEmpty && b.disjointTags.isNotEmpty) {
          for (final ta in a.disjointTags) {
            for (final tb in b.disjointTags) {
              if (identical(ta.$1, tb.$1) && ta.$2 != tb.$2) return true;
            }
          }
        }
        return dartBoolExprsDisjoint(
          a.test,
          b.test,
          resolveThreshold: (name) => tokens.breakpointValue(name)?.toDouble(),
        );
      }

      // Tag mutually exclusive order/band buckets of the same logical flex item
      // with structural provenance ONLY when every source band/variant selects
      // at most one bucket (either proven by `bandFactoredItems`, single
      // occurrence per source list, or pairwise independent disjointness proof)
      // and every source Cond guard parses cleanly as a valid Dart expression.
      final itemDisjointGroup = <String, Object>{};
      final itemDisjointArm = <String, int>{};
      for (final entry in bucketsByItem.entries) {
        final buckets = entry.value;
        if (buckets.length <= 1) continue;
        var allGuardsValid = true;
        for (var i = 0; i < ls.length && allGuardsValid; i++) {
          for (final bk in buckets) {
            if (ordByKey[i][bk] case final Cond c when !isValidDartExpr(c.test)) {
              allGuardsValid = false;
              break;
            }
          }
        }
        if (!allGuardsValid) continue;
        var provenExclusive = _variants != null && bandFactoredItems.contains(entry.key);
        if (!provenExclusive) {
          provenExclusive = true;
          for (var i = 0; i < ls.length; i++) {
            final active = <X>[
              for (final bk in buckets)
                if (ordByKey[i][bk] case final v?) v,
            ];
            if (active.length <= 1) continue;
            for (var p = 0; p < active.length && provenExclusive; p++) {
              for (var q = p + 1; q < active.length; q++) {
                if (!condPairProvenDisjoint(active[p], active[q])) {
                  provenExclusive = false;
                  break;
                }
              }
            }
            if (!provenExclusive) break;
          }
        }
        if (provenExclusive) {
          itemDisjointGroup[entry.key] = Object();
        }
      }

      final outItems = <X>[];
      final outOrders = <(int, int)>[];
      for (final k in sortedKeys) {
        final m = keyMeta[k]!;
        final itemId = itemOfKey[k]!;
        final group = itemDisjointGroup[itemId];
        final tags = group == null
            ? const <(Object, int)>[]
            : <(Object, int)>[(group, itemDisjointArm[itemId] = (itemDisjointArm[itemId] ?? 0) + 1)];
        final multiBucket = bucketsByItem[itemId]!.length > 1;
        final shouldKey =
            !options.keys &&
            _variants != null &&
            anyReorderingItem &&
            !hoverReorderedItems.contains(itemId) &&
            (!multiBucket || group != null) &&
            (hoverReorderedItems.isEmpty || multiBucket);
        if (bucketGuard.containsKey(k)) {
          final guard = bucketGuard[k]!;
          if (guard == 'false') continue;
          final innerVals =
              itemValsByItem[itemId] ??
              [
                for (final byK in ordByKey)
                  switch (byK[k]) {
                    null => null,
                    final Cond c => c.item,
                    final x => x,
                  },
              ];
          var merged = _merge(innerVals);
          if (shouldKey) merged = attachSiblingKey(merged, itemKeySlot.putIfAbsent(itemId, () => _nextSkId++));
          if (guard == 'true') {
            outItems.add(merged);
          } else {
            final bucketAllEmitter = bucketsByItem[itemId]!.every(
              (bk) => ordByKey.every((byK) {
                final v = byK[bk];
                return v is! Cond || v.emitterOwned;
              }),
            );
            outItems.add(wrapGuardOnForX(guard, merged, tags, bucketAllEmitter));
          }
          outOrders.add((m.$1, m.$2));
          continue;
        }
        final vals = [for (final byK in ordByKey) byK[k]];
        var merged = _merge(vals);
        if (shouldKey) merged = attachSiblingKey(merged, itemKeySlot.putIfAbsent(itemId, () => _nextSkId++));
        final on = [for (final v in vals) v != null];
        if (on.every((v) => v)) {
          outItems.add(merged);
        } else {
          final outer = _variants != null ? _variantTest(on) : _test(on);
          outItems.add(wrapGuardOnForX(outer, merged, tags));
        }
        outOrders.add((m.$1, m.$2));
      }
      return ListX(outItems, flexOrder: outOrders);
    }

    // When a single list contains multiple conditional/split copies of the same
    // base key (e.g. a responsive-order `Cond(ForX)` split before and after a
    // stationary sibling), disambiguate that key across all lists by its
    // preceding non-duplicate anchor so same-position items merge instead of
    // splitting an unchanged band into separate loops.
    final dupBaseKeys = <String>{};
    for (final l in ls) {
      final seen = <String, int>{};
      final counts = <String, int>{};
      for (final x in l.items) {
        final bk = baseItemKey(x, seen);
        final c = (counts[bk] = (counts[bk] ?? 0) + 1);
        if (c > 1) dupBaseKeys.add(bk);
      }
    }

    List<(String, X)> keyList(ListX l) {
      final seen = <String, int>{};
      final dupSeen = <String, int>{};
      var anchor = '^';
      return [
        for (final x in l.items)
          () {
            final bk = baseItemKey(x, seen);
            if (!dupBaseKeys.contains(bk)) {
              anchor = bk;
              return (bk, x);
            }
            final tagged = '$bk@$anchor';
            final occ = dupSeen[tagged] = (dupSeen[tagged] ?? 0) + 1;
            return (occ == 1 ? tagged : '$tagged#$occ', x);
          }(),
      ];
    }

    // An element that different items hold over different bands (a toast
    // positioned by its insets under 640 and by a share of the width from
    // there) is one widget, shared by the items.
    final holders = <String, Set<String>>{};
    for (final l in ls) {
      for (final (key, x) in keyList(l)) {
        for (final id in _outerIds(x)) {
          (holders[id] ??= {}).add(key);
        }
      }
    }
    final across = {
      for (final MapEntry(:key, :value) in holders.entries)
        if (value.length > 1) key,
    };
    if (across.isNotEmpty) ls = _hoist(ls, only: across).cast<ListX>();
    final keyed = [for (final l in ls) keyList(l)];
    // Preserve the first occurrence when a list repeats an element id.
    final byKey = [
      for (final list in keyed) {for (final e in list.reversed) e.$1: e.$2},
    ];
    final baseKeys = [for (final e in keyed[_baseIndex]) e.$1];
    final baseKeySet = baseKeys.toSet();
    // Items in another order over some states/widths (e.g. a hovered Stack pin
    // raising `z-index` or a responsive `order` change): first try splitting the
    // small set of moved keys by their preceding stationary anchor so the rest
    // of the list stays merged in place instead of N-way forking the entire list.
    var hasOrderConflict = false;
    for (final (i, list) in keyed.indexed) {
      final ks = [
        for (final e in list)
          if (baseKeySet.contains(e.$1)) e.$1,
      ];
      final bs = [
        for (final k in baseKeys)
          if (byKey[i].containsKey(k)) k,
      ];
      if (ks.join('|') != bs.join('|')) {
        hasOrderConflict = true;
        break;
      }
    }
    var activeKeyed = keyed;
    var activeByKey = byKey;
    var activeBaseKeys = baseKeys;
    if (hasOrderConflict) {
      bool isForItem(X? x) {
        var cur = x;
        while (cur is Cond) {
          cur = cur.item;
        }
        return cur is ForX;
      }

      Set<String> deepOwnerIds(X? root) {
        if (root == null) return const {};
        final ids = <String>{};
        walkTree(root, (x) {
          if (x is Ref && x.id.isNotEmpty) ids.add(x.id);
          if (x is Call && x.name == 'StateOwner') {
            final idLit = x.named['id'];
            if (idLit is Lit && idLit.code.length >= 2 && idLit.code.startsWith("'")) {
              ids.add(idLit.code.substring(1, idLit.code.length - 1));
            }
          }
          return true;
        }, followRefCall: false);
        return ids;
      }

      // Per-variant LCS against `baseKeys`: keep items in each variant's LCS
      // under their original key and re-key only the items that actually moved
      // out of base order in that variant by their preceding LCS anchor (e.g.
      // a hovered Stack pin raised to the top becomes `pin@@moved@lastPin`).
      // This merges N-way hover z-index stacks cleanly into one flat list even
      // when every sibling raises itself in its own hover state.
      final rekeyed = <List<(String, X)>>[];
      var anyMoved = false;
      for (final (i, list) in keyed.indexed) {
        final ks = [
          for (final e in list)
            if (baseKeySet.contains(e.$1)) e.$1,
        ];
        final bs = [
          for (final k in baseKeys)
            if (byKey[i].containsKey(k)) k,
        ];
        if (ks.join('|') == bs.join('|')) {
          rekeyed.add(list);
          continue;
        }
        // When a variant moves a `ForX` loop that owns one of the variant's
        // state owners (e.g. `tile:hover` setting `order: +1` on `[ForX(tile), S]`),
        // or when responsive bands reorder a stateful `ForX` loop, force the
        // owning `ForX` loop to be split rather than the static sibling so
        // per-iteration guards stay inside `ForX` and move items independently.
        final forceMove = <String>{};
        final preferMove = <String>{};
        final ksPos = {for (var idx = 0; idx < ks.length; idx++) ks[idx]: idx};
        final bsPos = {for (var idx = 0; idx < bs.length; idx++) bs[idx]: idx};
        if (_variants != null && i > 0) {
          final g = _variants!.groups[i - 1];
          final varOwners = <String>{
            for (final a in g.atoms)
              if (a != 'scheme:dark' && !a.startsWith('media:') && a.contains(':')) a.substring(0, a.indexOf(':')),
          };
          if (varOwners.isNotEmpty) {
            for (final k in ks) {
              final item = byKey[i][k] ?? byKey[_baseIndex][k];
              if (!deepOwnerIds(item).any(varOwners.contains)) continue;
              preferMove.add(k);
              if (!isForItem(item)) continue;
              final kp = ksPos[k]!;
              final bp = bsPos[k]!;
              final inverted = ks.any(
                (other) => other != k && !forceMove.contains(other) && (bp < bsPos[other]!) != (kp < ksPos[other]!),
              );
              if (inverted) forceMove.add(k);
            }
          }
        } else if (_variants == null) {
          // Prioritize loops whose states or ranges actually change `order`/`z-index`
          // and never force-move both sides of an inversion pair so a stationary
          // anchor loop (e.g. adjacent stateful loop B) stays unguarded.
          final cands = <(int, String)>[];
          for (final k in ks) {
            final item = byKey[i][k] ?? byKey[_baseIndex][k];
            if (!isForItem(item)) continue;
            preferMove.add(k);
            final ids = deepOwnerIds(item);
            if (ids.any(_stateReorderIds.contains)) {
              cands.add((2, k));
            } else if (ids.any(_rangeReorderIds.contains)) {
              cands.add((1, k));
            }
          }
          cands.sort((a, b) => b.$1.compareTo(a.$1));
          for (final (_, k) in cands) {
            final kp = ksPos[k]!;
            final bp = bsPos[k]!;
            final inverted = ks.any(
              (other) => other != k && !forceMove.contains(other) && (bp < bsPos[other]!) != (kp < ksPos[other]!),
            );
            if (inverted) forceMove.add(k);
          }
        }
        final ksLcs = forceMove.isEmpty
            ? ks
            : [
                for (final k in ks)
                  if (!forceMove.contains(k)) k,
              ];
        final bsLcs = forceMove.isEmpty
            ? bs
            : [
                for (final k in bs)
                  if (!forceMove.contains(k)) k,
              ];
        final n = ksLcs.length, m = bsLcs.length;
        final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
        for (var a = n - 1; a >= 0; a--) {
          for (var b = m - 1; b >= 0; b--) {
            dp[a][b] = ksLcs[a] == bsLcs[b] ? dp[a + 1][b + 1] + 1 : math.max(dp[a + 1][b], dp[a][b + 1]);
          }
        }
        final inLcs = <String>{};
        var a = 0, b = 0;
        while (a < n && b < m) {
          if (ksLcs[a] == bsLcs[b]) {
            inLcs.add(ksLcs[a]);
            a++;
            b++;
          } else if (dp[a + 1][b] > dp[a][b + 1]) {
            a++;
          } else if (dp[a][b + 1] > dp[a + 1][b]) {
            b++;
          } else if (preferMove.contains(ksLcs[a]) && !preferMove.contains(bsLcs[b])) {
            a++;
          } else if (preferMove.contains(bsLcs[b]) && !preferMove.contains(ksLcs[a])) {
            b++;
          } else {
            a++;
          }
        }
        var anchor = '^';
        final out = <(String, X)>[];
        for (final (k, x) in list) {
          if (baseKeySet.contains(k) && !inLcs.contains(k)) {
            anyMoved = true;
            out.add(('$k@@moved@$anchor', x));
          } else {
            if (inLcs.contains(k)) anchor = k;
            out.add((k, x));
          }
        }
        rekeyed.add(out);
      }
      var resolvedByAnchor = false;
      if (anyMoved) {
        final rByKey = [
          for (final list in rekeyed) {for (final e in list.reversed) e.$1: e.$2},
        ];
        final rBaseKeys = [for (final e in rekeyed[_baseIndex]) e.$1];
        final rBaseSet = rBaseKeys.toSet();
        // Verify all lists now agree on relative order (no remaining pairwise inversions).
        var stillConflicts = false;
        final rOrder = [...rBaseKeys];
        for (final (i, list) in rekeyed.indexed) {
          final ks = [
            for (final e in list)
              if (rBaseSet.contains(e.$1)) e.$1,
          ];
          final bs = [
            for (final k in rBaseKeys)
              if (rByKey[i].containsKey(k)) k,
          ];
          if (ks.join('|') != bs.join('|')) {
            stillConflicts = true;
            break;
          }
          if (i == _baseIndex) continue;
          String? prev;
          for (final (k, _) in list) {
            if (!rOrder.contains(k)) rOrder.insert(prev == null ? 0 : rOrder.indexOf(prev) + 1, k);
            prev = k;
          }
        }
        if (!stillConflicts) {
          // Verify every variant's exact subsequence matches `rOrder`.
          final posOf = {for (var i = 0; i < rOrder.length; i++) rOrder[i]: i};
          for (final list in rekeyed) {
            var last = -1;
            for (final (k, _) in list) {
              final p = posOf[k]!;
              if (p < last) {
                stillConflicts = true;
                break;
              }
              last = p;
            }
            if (stillConflicts) break;
          }
        }
        if (!stillConflicts) {
          // Any element split across two keys (its base slot and a `@@moved@` slot)
          // must first be hoisted into one shared `Ref` across all variants/bands
          // (just like `across` above and the `_hoist(ls)` fallback below), so
          // band/state-specific decorations on the moved element are merged into
          // that shared `Ref` and never clobbered by an enclosing `_hoist`.
          final movedIds = <String>{};
          for (var i = 0; i < rekeyed.length; i++) {
            for (final (k, x) in rekeyed[i]) {
              if (k.contains('@@moved@')) movedIds.addAll(_outerIds(x));
            }
          }
          if (movedIds.isNotEmpty) {
            final hoistedLs = _hoist(ls, only: movedIds).cast<ListX>();
            final mergedRekeyed = [
              for (var i = 0; i < rekeyed.length; i++)
                [for (var j = 0; j < rekeyed[i].length; j++) (rekeyed[i][j].$1, hoistedLs[i].items[j])],
            ];
            activeKeyed = mergedRekeyed;
            activeByKey = [
              for (final list in mergedRekeyed) {for (final e in list.reversed) e.$1: e.$2},
            ];
          } else {
            activeKeyed = rekeyed;
            activeByKey = rByKey;
          }
          activeBaseKeys = rBaseKeys;
          resolvedByAnchor = true;
        }
      }
      if (!resolvedByAnchor) {
        final hs = _hoist(ls);
        if (_variants != null) return _variantLeaf(hs);
        stats.bandForks++;
        final runs = <(int, X)>[(_bandStarts.first, hs.first)];
        for (var i = 1; i < hs.length; i++) {
          if (!_same(hs[i], runs.last.$2)) runs.add((_bandStarts[i], hs[i]));
        }
        return _pickRuns(runs);
      }
    }
    final order = [...activeBaseKeys];
    for (final (i, list) in activeKeyed.indexed) {
      if (i == _baseIndex) continue;
      String? prev;
      for (final (k, _) in list) {
        if (!order.contains(k)) order.insert(prev == null ? 0 : order.indexOf(prev) + 1, k);
        prev = k;
      }
    }
    // Validate that every input list's unique key sequence is an exact
    // subsequence of `order` (including keys absent at `_baseIndex` that
    // invert order between non-base bands/variants).
    final posOfOrder = {for (var i = 0; i < order.length; i++) order[i]: i};
    var orderValid = true;
    for (final list in activeKeyed) {
      var last = -1;
      final seen = <String>{};
      for (final (k, _) in list) {
        if (!seen.add(k)) continue;
        final p = posOfOrder[k];
        if (p == null || p < last) {
          orderValid = false;
          break;
        }
        last = p;
      }
      if (!orderValid) break;
    }
    if (!orderValid) {
      final hs = _hoist(ls);
      if (_variants != null) return _variantLeaf(hs);
      stats.bandForks++;
      final runs = <(int, X)>[(_bandStarts.first, hs.first)];
      for (var i = 1; i < hs.length; i++) {
        if (!_same(hs[i], runs.last.$2)) runs.add((_bandStarts[i], hs[i]));
      }
      return _pickRuns(runs);
    }
    final items = <X>[];
    for (final k in order) {
      final vals = [for (final items in activeByKey) items[k]];
      final merged = _merge(vals);
      final on = [for (final v in vals) v != null];
      if (on.every((v) => v)) {
        items.add(merged);
      } else {
        final outer = _variants != null ? _variantTest(on) : _test(on);
        if (merged case final Cond inner) {
          final keepTags = isValidDartExpr(outer) && isValidDartExpr(inner.test)
              ? inner.disjointTags
              : const <(Object, int)>[];
          items.add(
            inner.withParts(
              _andBool(outer, inner.test),
              inner.item,
              disjointTags: keepTags,
              emitterOwned: inner.emitterOwned,
            ),
          );
        } else {
          items.add(Cond(outer, merged, emitterOwned: true));
        }
      }
    }
    return ListX(items);
  }

  String? _idOf(X x) => switch (x) {
    Ref r when r.id.isNotEmpty => r.id,
    Named nm => _idOf(nm.inner),
    Cond c => _idOf(c.item),
    ForX f => _idOf(f.body),
    Call c
        when c.name == 'TableRow' &&
            c.sourceNode is Node &&
            (c.sourceNode as Node).id != null &&
            (c.sourceNode as Node).id!.isNotEmpty =>
      (c.sourceNode as Node).id,
    Call c when c.named['child'] != null => _idOf(c.named['child']!),
    Call c when c.name == 'LayoutBuilder' && c.named['builder'] is Fn => _idOf((c.named['builder'] as Fn).body),
    Call c when c.name == 'Stack' && c.named['children'] is ListX && (c.named['children'] as ListX).items.length == 1 =>
      _idOf((c.named['children'] as ListX).items.single),
    _ => null,
  };

  /// The width test true over the bands [on] marks.
  String _test(List<bool> on) {
    const w = viewportWidth;
    final parts = <String>[];
    for (var i = 0; i < on.length; i++) {
      if (!on[i]) continue;
      var j = i;
      while (j + 1 < on.length && on[j + 1]) {
        j++;
      }
      final lo = _bandStarts[i];
      final hi = j + 1 < _bandStarts.length ? _bandStarts[j + 1] : null;
      final from = lo == 0 ? null : _threshold(lo), to = hi == null ? null : _threshold(hi);
      parts.add(
        from == null ? (to == null ? 'true' : '$w < $to') : (to == null ? '$w >= $from' : '$w >= $from && $w < $to'),
      );
      i = j;
    }
    return parts.length == 1 ? parts.single : parts.map((p) => '($p)').join(' || ');
  }

  /// [child] without the width and height a SizedBox round it says again
  /// after its cell: a FlexLine lays each child out at its cell's size
  /// (`RenderFlexLine`, tight), so a cell's stated size is the child's.
  X _unsized(X child, {X? width, X? height}) {
    if (child is Ref) {
      return child.mapActive(
        (active) => _unsized(active, width: width, height: height),
        onCopyRef: _inheritRefOrigin,
      );
    }
    if (child is! Call || child.name != 'SizedBox' || child.pos.isNotEmpty) return child;
    final w = child.named['width'], h = child.named['height'];
    final dropW = width != null && _same(w, width), dropH = height != null && _same(h, height);
    if (!dropW && !dropH) return child;
    final rest = {...child.named}
      ..remove(dropW ? 'width' : '')
      ..remove(dropH ? 'height' : '');
    // A key (`--keys`) stays on the box it names.
    final bare = !rest.containsKey('width') && !rest.containsKey('height') && !rest.containsKey('key');
    if (bare && rest['child'] != null) return rest['child']!;
    return child.rebuild(named: rest);
  }

  /// Whether two expressions are the same code.
  bool _same(X? a, X? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    if (_sameIds != null) return _sameId(a) == _sameId(b);
    switch ((a, b)) {
      case (Lit x, Lit y):
        return x.code == y.code && x.k == y.k && x.hostExpr == y.hostExpr;
      case (Tok x, Tok y):
        return x.key == y.key;
      case (Call x, Call y):
        if (x.name != y.name ||
            x.ctorConst != y.ctorConst ||
            x.hostCall != y.hostCall ||
            x.pos.length != y.pos.length) {
          return false;
        }
        for (var i = 0; i < x.pos.length; i++) {
          if (!_same(x.pos[i], y.pos[i])) return false;
        }
        if (x.named.length != y.named.length) return false;
        for (final e in x.named.entries) {
          if (!_same(e.value, y.named[e.key])) return false;
        }
        return true;
      case (ListX x, ListX y):
        if ((x is MapX ? x.keys.join('|') : null) != (y is MapX ? y.keys.join('|') : null)) return false;
        if (x.flexOrder?.length != y.flexOrder?.length) return false;
        if (x.flexOrder != null) {
          for (var i = 0; i < x.flexOrder!.length; i++) {
            if (x.flexOrder![i] != y.flexOrder![i]) return false;
          }
        }
        if (x.items.length != y.items.length) return false;
        for (var i = 0; i < x.items.length; i++) {
          if (!_same(x.items[i], y.items[i])) return false;
        }
        return true;
      case (Named x, Named y):
        return x.name == y.name && _same(x.inner, y.inner);
      case (Ref x, Ref y):
        return x.id == y.id && x.name == y.name && _same(x.body, y.body);
      case (Fn x, Fn y):
        return x.params == y.params && _same(x.body, y.body);
      case (Then x, Then y):
        return x.suffix == y.suffix && _same(x.target, y.target);
      case (Param x, Param y):
        return x.name == y.name;
      case (Cond x, Cond y):
        return x.testExpr == y.testExpr && _same(x.item, y.item);
      case (ForX x, ForX y):
        return _sameForHeader(x, y) && _same(x.body, y.body);
      case (Pick x, Pick y):
        if (x.runs.length != y.runs.length) return false;
        for (var i = 0; i < x.runs.length; i++) {
          if (x.runs[i].$1 != y.runs[i].$1 || !_same(x.runs[i].$2, y.runs[i].$2)) return false;
        }
        return true;
      default:
        return false;
    }
  }

  /// [_merge] of [trees], with [_same] by structural ids.
  X _mergeAll(List<X> trees) {
    _sameIds = _bandCaches?.ids ?? Expando();
    try {
      return _merge(trees);
    } finally {
      _sameIds = null;
      _sameKeys.clear();
    }
  }

  int _sameId(X x) {
    final keys = _bandCaches?.shapes ?? _sameKeys;
    return _sameIds![x] ??= keys.putIfAbsent(_sameKey(x), () => keys.length);
  }

  // A variant equal to the base can be omitted only if it also carries the
  // same extraction flags, token hints and source order.
  bool _sameInput(X? x, X base) => identical(x, base) || x != null && _same(x, base) && _inputId(x) == _inputId(base);

  int _inputId(X x) {
    final cache = _bandCaches!;
    return cache.inputIds[x] ??= cache.inputShapes.putIfAbsent(
      _sameKey(x, exact: true),
      () => cache.inputShapes.length,
    );
  }

  /// What [_same] compares of [x], its parts by their ids.
  String _sameKey(X x, {bool exact = false}) {
    final id = exact ? _inputId : _sameId;
    String s(String? v) => v == null ? '~' : '${v.length}:$v';
    String ids(Iterable<X> xs) => xs.map(id).join(',');
    String refFlags(Ref r) => exact ? '${s(r.hint)}:${r.forced}:${r.extractable}:${r.pinned}:' : '';
    return switch (x) {
      Lit l => 'L${l.k ? 1 : 0}${l.hostExpr ? 1 : 0}${s(l.code)}',
      Tok t when exact => 'T${s(t.kind)}${s(t.use)}${id(t.value)}',
      Tok t => 'T${s(t.key)}',
      MapX m when exact => 'M${m.keys.map(s).join()}:${ids(m.items)}',
      MapX m => 'M${s(m.keys.join('|'))}${ids(m.items)}',
      ListX l =>
        'A${l.flexOrder == null ? '' : '#${l.flexOrder!.map((o) => '${o.$1}:${o.$2}').join(',')}'}${ids(l.items)}',
      Call c =>
        'C${s(c.name)}${c.ctorConst ? 1 : 0}${c.hostCall ? 1 : 0}(${ids(c.pos)})'
            '${(exact ? c.named.keys : ([...c.named.keys]..sort())).map((k) => '${s(k)}=${switch (c.named[k]) {
              final v? => id(v),
              null => -1,
            }}').join(';')}',
      Named n => 'N${s(n.name)}${id(n.inner)}',
      Ref r => 'R${s(r.id)}${s(r.name)}${refFlags(r)}${id(r.body)}',
      Fn f => 'F${s(f.params)}${id(f.body)}',
      Then t => 'H${s(t.suffix)}${id(t.target)}',
      Param p => 'P${s(p.name)}',
      Cond c => 'D${s(c.test)}${id(c.item)}',
      Pick p => 'K${p.runs.map((r) => '${r.$1}:${id(r.$2)}').join(',')}',
      Tap t => 'G${s(t.id)}${s(t.role)}${s(t.args)}${s(t.bindingKey)}',
      ForX f =>
        'O${s(f.indexBinder)}${f.count ?? (f.countExpr != null ? '${s(f.binder)}<${s(f.countExpr!)}' : s(f.binder))}${f.data == null ? '' : id(f.data!)}${id(f.body)}',
      RecordX r => 'Q${r.fields.map((f) => '${s(f.$1)}=${id(f.$2)}').join(';')}',
    };
  }
}

String _wrapForAnd(String e) => wrapDartExprForAnd(e);

String _wrapForOr(String e) => wrapDartExprForOr(e);

bool _isSimpleBoolAtom(String s) => isSimpleDartBoolAtom(s);

String _orBool(String a, String b) {
  final ta = cleanDartExpr(a), tb = cleanDartExpr(b);
  if (ta == 'true') return 'true';
  if (tb == 'true' && isPureDartBoolExpr(ta)) return 'true';
  if (ta == 'false') return tb;
  if (tb == 'false') return ta;
  if (ta == tb && isPureDartBoolExpr(ta)) return ta;
  return '${_wrapForOr(ta)} || ${_wrapForOr(tb)}';
}

String _negAtom(String c) => negateDartBoolExpr(c);

String _boolIf(String cond, String whenTrue, String whenFalse) {
  final c = cleanDartExpr(cond);
  final t = cleanDartExpr(whenTrue), f = cleanDartExpr(whenFalse);
  if (t == f && isPureDartBoolExpr(c)) return f;
  if (t == 'true' && f == 'false') return c;
  if (t == 'false' && f == 'true') return _negAtom(c);
  if (t == 'true') return _orBool(c, f);
  if (f == 'true') return _orBool(_negAtom(c), t);
  if (t == 'false') return Emitter._andBool(_negAtom(c), f);
  if (f == 'false') return Emitter._andBool(c, t);
  if (!isPureDartBoolExpr(c)) return '(${_wrapForOr(c)} ? $t : $f)';
  return _orBool(Emitter._andBool(c, t), Emitter._andBool(_negAtom(c), f));
}

bool _isUnconditionalClip(Call w) {
  final cb = w.named['clipBehavior'];
  return cb == null || (cb is Lit && cb.code != 'Clip.none' && cb.code != '.none');
}

const _pureLayoutProxyWrappers = {
  'ExcludeSemantics',
  'Semantics',
  'IgnorePointer',
  'MouseRegion',
  'GestureDetector',
  'Opacity',
  'Transform.rotate',
  'Transform.translate',
  'Transform.scale',
};

/// Whether [x] is a `SvgPicture.string` with explicit finite non-negative
/// literal `width` and `height`, directly or through pure `RenderProxyBox`
/// pass-through wrappers (or plain `Align(alignment: .topLeft)` without
/// non-unit factors) that never alter layout constraints or intrinsics.
bool _isFixedSizeSvgThroughProxy(X x) {
  X? cur = x;
  while (cur != null) {
    if (cur is Ref && cur.call == null) {
      cur = cur.body;
      continue;
    }
    if (cur is Named) {
      cur = cur.inner;
      continue;
    }
    if (cur is! Call) return false;
    if (cur.name == 'SvgPicture.string') {
      final w = cur.named['width'];
      final h = cur.named['height'];
      if (w is! Lit || h is! Lit) return false;
      final wv = double.tryParse(w.code);
      final hv = double.tryParse(h.code);
      return wv != null && wv.isFinite && wv >= 0 && hv != null && hv.isFinite && hv >= 0;
    }
    if (_pureLayoutProxyWrappers.contains(cur.name) && cur.named['child'] != null) {
      cur = cur.named['child'];
      continue;
    }
    if (cur.name == 'Align' &&
        cur.pos.isEmpty &&
        cur.named['key'] == null &&
        cur.named['child'] != null &&
        cur.named.keys.every((k) => k == 'alignment' || k == 'widthFactor' || k == 'heightFactor' || k == 'child')) {
      final alignX = cur.named['alignment'];
      final alignCode = alignX is Lit ? alignX.code.trim() : null;
      final wf = cur.named['widthFactor'];
      final hf = cur.named['heightFactor'];
      final wfOk = wf == null || Emitter._staticNum(wf) == 1.0;
      final hfOk = hf == null || Emitter._staticNum(hf) == 1.0;
      if ((alignCode == 'Alignment.topLeft' || alignCode == '.topLeft') && wfOk && hfOk) {
        cur = cur.named['child'];
        continue;
      }
    }
    return false;
  }
  return false;
}

bool _sameStrings(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

const _paintWrapperNames = {'SnappedBackground', 'DecoratedBox', 'ColoredBox'};

const _anyDecorationNames = {'BoxDecoration', 'GradientBand', 'InnerShadow', 'OuterShadow'};

// Only `BoxDecoration` fits `SnappedBackground`; `DecoratedBox` accepts any
// `Decoration` (`BoxDecoration`, `GradientBand`, `InnerShadow`, `OuterShadow`)
// alongside `const BoxDecoration()`.
bool _isDecorationExpr(X? d, {bool anyDecoration = false}) => switch (d) {
  Tok t => _isDecorationExpr(t.value, anyDecoration: anyDecoration),
  Call c when c.name == 'BoxDecoration' || (anyDecoration && _anyDecorationNames.contains(c.name)) => true,
  Call c when c.name == darkScheme && c.pos.length == 2 => c.pos.every(
    (e) => _isDecorationExpr(e, anyDecoration: anyDecoration),
  ),
  Call c when c.name == 'context.state' || c.name == 'context.stateOf' => () {
    final vals = _stateValues(c);
    return vals != null && vals.isNotEmpty && vals.every((e) => _isDecorationExpr(e, anyDecoration: anyDecoration));
  }(),
  Pick p when p.runs.isNotEmpty => p.runs.every((r) => _isDecorationExpr(r.$2, anyDecoration: anyDecoration)),
  Sel s =>
    _isDecorationExpr(s.on, anyDecoration: anyDecoration) && _isDecorationExpr(s.off, anyDecoration: anyDecoration),
  _ => false,
};

/// Paint wrappers with a value at which they paint nothing, for uses of
/// one widget where only some have one ([_unite]).
const _neutralPaint = {'DecoratedBox': ('decoration', 'BoxDecoration()'), 'ColoredBox': ('color', 'Color(0x00000000)')};

bool _isParentDataWidget(X x) {
  var cur = x;
  while (cur is Ref && cur.call == null) {
    cur = cur.body;
  }
  return cur is Call && _parentDataWidgets.contains(cur.name);
}
