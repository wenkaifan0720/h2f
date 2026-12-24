part of '../emitter.dart';

/// Widget extraction, naming, structural sharing, and build-depth enforcement.
extension _WidgetExtract on Emitter {
  /// How many elements deep one build method may nest: elements, not
  /// widgets, so a value that adds a widget or takes one away (a padding
  /// from zero) moves no class boundary.
  static const _maxDepth = 3;

  /// The element's subtree as a [Ref]: a private widget if it is
  /// layer-named or too deep, or if the page repeats its shape.
  X _candidate(Node n, X out) {
    String? name;
    var body = out;
    if (body is Named) {
      name = body.name;
      body = body.inner;
    }
    final extractable = n != page.root && n.elementKids.isNotEmpty && !_hasParentDataRoot(body);
    final named = n.name != null && n.name!.trim().isNotEmpty;
    if (!options.sourceShapeOnly) {
      if (_bandCaches != null) {
        body = _fitCached(body);
      } else {
        _fit(body);
      }
    }
    final hint = _hint(n);
    final hasSlots = n.hasSlots;
    final canExtract = extractable && !hasSlots;
    final sourceLandmark =
        options.sourceShapeOnly &&
        canExtract &&
        const {'header', 'nav', 'footer', 'aside', 'form'}.contains(n.tag) &&
        _widgets(body) >= 8;
    final forced = options.sourceShapeOnly
        ? ((canExtract && named && !RegExp(r'\d+$').hasMatch(hint)) || sourceLandmark)
        : (canExtract && named);
    final ref = Ref(
      body,
      hint: hint,
      forced: forced,
      name: name,
      id: n.id ?? '',
      extractable: canExtract,
      pinned: n == page.root,
    );
    _refs.add(ref);
    _refNode[ref] = n;
    return ref;
  }

  /// Widgets in a subtree, to tell whether sharing it saves code.
  static int _widgets(X x) => switch (x) {
    Call c =>
      1 + c.pos.fold<int>(0, (s, i) => s + _widgets(i)) + c.named.values.fold<int>(0, (s, i) => s + _widgets(i)),
    ListX l => l.items.fold<int>(0, (s, i) => s + _widgets(i)),
    Named nm => _widgets(nm.inner),
    Ref r => _widgets(r.body),
    Fn f => _widgets(f.body),
    Pick p => p.runs.fold<int>(0, (s, r) => s + _widgets(r.$2)),
    Cond c => _widgets(c.item),
    ForX f => _widgets(f.body),
    _ => 0,
  };

  /// An `EdgeInsets` call's left, top, right and bottom as Dart, or null.
  static List<String>? _insetSides(Call c) {
    String r(X? x) => x == null ? '0' : x.render(true);
    final p = c.pos, n = c.named;
    return switch (c.name) {
      'EdgeInsets.all' when p.length == 1 => [r(p[0]), r(p[0]), r(p[0]), r(p[0])],
      'EdgeInsets.symmetric' => [r(n['horizontal']), r(n['vertical']), r(n['horizontal']), r(n['vertical'])],
      'EdgeInsets.only' => [r(n['left']), r(n['top']), r(n['right']), r(n['bottom'])],
      'EdgeInsets.fromLTRB' when p.length == 4 => [r(p[0]), r(p[1]), r(p[2]), r(p[3])],
      _ => null,
    };
  }

  /// What the page calls the element as one of a kind: its tag and class
  /// attribute, else its tag and layer-name. Null where it has neither.
  String? _groupIdentity(Ref r) {
    final id = _identity(r);
    if (!options.sourceShapeOnly || id == null) return id;
    final n = _refNode[r];
    final cls = n?.attrs['class']?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n != null && cls != null && cls.contains(' ')) {
      // Group modifier-class variants (`flex pill ok` vs `flex pill warn`,
      // `card active` vs `card`) under their first non-utility semantic class
      // (`span.pill`, `div.card`); `sigOf` still requires identical widget
      // structure before unifying.
      final semantic = cls.split(' ').firstWhere((c) => c.isNotEmpty && !_isUtility(c), orElse: () => '');
      if (semantic.isNotEmpty) return '${n.tag}.$semantic';
    }
    return id;
  }

  String? _identity(Ref r) {
    final n = _refNode[r];
    if (n == null) return null;
    final comp = n.component?.name?.trim();
    if (comp != null && comp.isNotEmpty) return '${n.tag}|comp:$comp';
    final cls = n.attrs['class']?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cls != null && cls.isNotEmpty) {
      final parts = cls.split(' ').where((c) => c.isNotEmpty).toList();
      // Multi-token utility-only class lists (e.g. `flex flex-col p-4`) or
      // single pure utility tokens (`flex`, `p-4`, `w-1/2`) are anonymous
      // styling rather than semantic component identities. Keep single
      // hyphenated semantic names like `shadow-card`.
      final isUtilityOnly = parts.length > 1
          ? parts.every(_isUtility)
          : (_utilityWords.contains(parts.single) || RegExp(r'[:\[\]/!.%#()]|-\d').hasMatch(parts.single));
      if (!isUtilityOnly) return '${n.tag}.$cls';
    }
    final layer = n.name?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (layer != null && layer.isNotEmpty) return '${n.tag}|$layer';
    if (n.tag == 'div' && n.parent?.tag == 'dl') {
      final parentName = _nameOf(n.parent!);
      if (parentName != null) return 'dl.$parentName>div';
    }
    if (_repeatOf(n) case final rep?) return '${n.tag}|rep:$rep';
    return null;
  }

  /// A class name from the layer-name, else the tag and the element's index.
  String _hint(Node n) {
    if (n.tag == 'div' && n.parent?.tag == 'dl' && _nameOf(n) == null) {
      final parentName = _nameOf(n.parent!);
      if (parentName != null) return '${parentName[0].toUpperCase()}${parentName.substring(1)}Item';
    }
    var w = _nameOf(n) ?? _textName(n);
    if (w == null) {
      // A box with no name of its own: its tag in what it is part of.
      String? owner;
      for (var p = n.parent; p != null && owner == null; p = p.parent) {
        owner = _nameOf(p);
      }
      final tag = _generic.contains(n.tag) ? _role(n) : Emitter._words(n.tag) ?? 'box';
      w = owner == null ? tag : '$owner${tag[0].toUpperCase()}${tag.substring(1)}';
    }
    return w[0].toUpperCase() + w.substring(1);
  }

  static String _cap(String w) => w.isEmpty ? '' : w[0].toUpperCase() + w.substring(1);

  /// The class name of uses named apart that are all one [_role]: `_Pill`.
  String? _roleOfAll(List<Ref> g) {
    final roles = {
      for (final r in g)
        if (_refNode[r] case final n?) _generic.contains(n.tag) ? _role(n) : Emitter._words(n.tag) ?? 'box',
    };
    return roles.length == 1 ? '_${_cap(roles.single)}' : null;
  }

  /// What a box the page gives no name is, by how it looks and what it
  /// holds, in lowerCamelCase: `pill` (text in a rounded paint), `avatar`
  /// (a picture in a circle), `card` (boxes in a paint), `row`.
  String _role(Node n) {
    if (n.tag == 'img' || n.tag == 'picture') return 'picture';
    if (n.tag == 'svg') return 'icon';
    final kids = [
      for (final k in _inFlow(n))
        if (k is Node && k.pseudo == null) k,
    ];
    final text = _inFlow(n).any((k) => k is Run && k.text.trim().isNotEmpty);
    final bg = n['background-color'];
    final painted =
        (bg != null && bg != 'transparent' && !RegExp(r'[,/]\s*0\)$').hasMatch(bg)) ||
        ((parseLen(n['border-top-width'])?.px ?? 0) > 0 && (n['border-top-style'] ?? 'none') != 'none') ||
        (n['box-shadow'] ?? 'none') != 'none';
    final picture = (n['background-image'] ?? '').contains('url(');
    final r = parseRadiusLen(n['border-top-left-radius']);
    final w = parseLen(n['width']), h = parseLen(n['height']);
    final hPx = h != null && h.isPx ? h.px : null, wPx = w != null && w.isPx ? w.px : null;
    final half = r != null && ((r.share ?? 0) >= 0.5 || (r.isPx && (r.px >= 999 || (hPx != null && r.px * 2 >= hPx))));
    final round = half && (wPx == null || hPx == null ? (r.share ?? 0) >= 0.5 : wPx == hPx);
    final pill = half && !round;
    if (kids.isEmpty && !text) {
      if (picture) return round ? 'avatar' : 'picture';
      if ((hPx != null && hPx <= 2) || (wPx != null && wPx <= 2)) return 'rule';
      if (round) return 'dot';
      if (pill) return 'bar';
      return painted ? 'block' : 'spacer';
    }
    if (kids.isEmpty) {
      if (round) return 'badge';
      if (pill) return 'pill';
      return painted ? 'tag' : 'label';
    }
    if (kids.length == 1 && !text && const {'img', 'svg', 'picture'}.contains(kids.single.tag)) {
      if (round) return 'avatar';
      return kids.single.tag == 'svg' ? 'iconBox' : 'frame';
    }
    if (painted) {
      if (round) return 'badge';
      return pill ? 'pill' : 'card';
    }
    if (_isFlexBox(n)) {
      if ((n['flex-wrap'] ?? 'nowrap') != 'nowrap') return 'wrap';
      return (n['flex-direction'] ?? 'row').startsWith('row') ? 'row' : 'column';
    }
    if ((n['display'] ?? '').contains('grid')) return 'grid';
    if (text || kids.every((k) => (k['display'] ?? 'inline').startsWith('inline'))) return 'text';
    return 'group';
  }

  /// What the page calls an element, in lowerCamelCase: its first class
  /// that says what it is (not a utility class such as Tailwind's), its
  /// `id`, its `aria-label` or `role`, a landmark's tag with its heading
  /// (`menuSection`), its `layer-name`. Null where it has none.
  String? _nameOf(Node n) => _names.putIfAbsent(n, () {
    if (Emitter._words(n.component?.name) case final w?) return w;
    for (final c in (n.attrs['class'] ?? '').trim().split(RegExp(r'\s+'))) {
      if (c.isNotEmpty && !_isUtility(c)) {
        if (Emitter._words(c) case final w?) return w;
      }
    }
    if (Emitter._words(n.attrs['id']) case final w?) return w;
    if (Emitter._words(_few(n.attrs['aria-label'])) case final w?) return w;
    final role = n.attrs['role'];
    if (role != null && role != 'presentation' && role != 'none') {
      if (Emitter._words(role) case final w?) return w;
    }
    if (_repeatOf(n) case final rep?) {
      if (_singularizeRepeat(rep) case final w?) return w;
    }
    if (const {'header', 'nav', 'main', 'footer', 'section', 'article', 'aside', 'form', 'dialog'}.contains(n.tag)) {
      final heading = _headingOf(n);
      final w = heading == null ? null : Emitter._words('${_few(heading)} ${n.tag}');
      return w ?? n.tag;
    }
    return Emitter._words(n.name);
  });

  /// A control's or a heading's words with its tag: `addToCartButton`.
  String? _textName(Node n) {
    if (!const {
      'button',
      'a',
      'label',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
      'li',
      'summary',
      'legend',
      'th',
    }.contains(n.tag)) {
      return null;
    }
    final text = _few(_textOf(n));
    if (text == null) return null;
    final tag = switch (n.tag) {
      'a' => 'link',
      'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => 'heading',
      'li' => 'item',
      'th' => 'header',
      _ => n.tag,
    };
    return Emitter._words('$text $tag');
  }

  /// The first heading under [n] (its own sections' aside), its text.
  String? _headingOf(Node n) {
    for (final k in n.elementKids) {
      if (RegExp(r'^h[1-6]$').hasMatch(k.tag)) return _textOf(k);
      if (const {'section', 'article', 'nav', 'aside'}.contains(k.tag)) continue;
      if (_headingOf(k) case final h?) return h;
    }
    return null;
  }

  /// [n]'s text, its runs in order.
  static String _textOf(Node n) {
    final out = StringBuffer();
    void walk(Node n) {
      for (final k in n.kids) {
        if (out.length > 60) return;
        if (k is Run) out.write('${k.text} ');
        if (k is Node && k.pseudo == null) walk(k);
      }
    }

    walk(n);
    return out.toString().trim();
  }

  /// Makes widgets of [body]'s subtrees until it nests no more than
  /// [_maxDepth] elements: each time, the outermost subtree on its deepest
  /// path that is still written in place.
  void _fit(X body, [int limit = _maxDepth]) {
    for (var (d, r) = _deep(body); d > limit && r != null; (d, r) = _deep(body)) {
      r.forced = true;
      _fit(r.body);
    }
  }

  /// How many elements [x] nests, down its `child` and `children` (a
  /// widget of its own counts one), and the outermost subtree on the
  /// deepest path that is written in place.
  (int, Ref?) _deep(X x) {
    final cache = _bandCaches;
    return cache == null ? _deepOf(x) : cache.depths[x] ??= _deepOf(x);
  }

  (int, Ref?) _deepOf(X x) {
    switch (x) {
      case Ref r:
        if (r.forced) return (1, null);
        final (d, inner) = _deep(r.body);
        if (r.pinned) return (d, inner);
        final n = _refNode[r];
        final isSingleChildWrapper =
            n != null &&
            n.elementKids.length == 1 &&
            !n.kids.any((k) => k is Run && k.text.trim().isNotEmpty) &&
            _widgets(r.body) <= 8;
        return isSingleChildWrapper ? (d, inner ?? r) : (d + 1, r);
      case Pick p:
        var best = (0, null as Ref?);
        for (final (_, v) in p.runs) {
          final d = _deep(v);
          if (d.$1 > best.$1) best = d;
        }
        return best;
      case Cond c:
        return _deep(c.item);
      case ForX f:
        return _deep(f.body);
      case Named nm:
        return _deep(nm.inner);
      case Fn f:
        return _deep(f.body);
      case ListX l:
        var best = (0, null as Ref?);
        for (final i in l.items) {
          final d = _deep(i);
          if (d.$1 > best.$1) best = d;
        }
        return best;
      case Sel s:
        final (a, b) = (_deep(s.on), _deep(s.off));
        return a.$1 >= b.$1 ? a : b;
      case Call c:
        var best = (0, null as Ref?);
        for (final e in c.named.entries) {
          if (e.key == 'child' || e.key == 'children' || e.value is Fn) {
            final d = _deep(e.value);
            if (d.$1 > best.$1) best = d;
          }
        }
        return best;
      default:
        return (0, null);
    }
  }

  /// When a shape group exceeds our parameter budget (`> _maxExtractedParams`
  /// distinct non-Key varying leaves) or mixes many distinct TextStyle/Color
  /// variants, split by look (`Color|TextStyle`) so cohesive visual subgroups
  /// still extract cleanly instead of aborting on parameter bloat.
  ///
  /// Extracted out of `_finishWidgets` with plain `for` loops (avoiding
  /// collection-`for` closures capturing loop counters, which trigger a
  /// Dart 3.13 VM JIT bug once `_finishWidgets` warms up across batch jobs).
  void _splitOversizedGroups(
    Map<String, List<Ref>> groups,
    Map<String, String> bucket,
    Map<String, bool> isNamedBucket,
    Map<Ref, List<_Leaf>> leavesOf,
    Set<Ref> insideMultiGroup,
    List<Ref> alone,
  ) {
    const styleTypes = {'Color', 'TextStyle', 'EdgeInsets', 'Decoration', 'BoxDecoration'};
    final splitGroups = <String, List<Ref>>{};
    final splitBucket = <String, String>{};
    final splitNamed = <String, bool>{};
    for (final MapEntry(key: k, value: g) in groups.entries) {
      if (g.length >= 2) {
        final first = leavesOf[g.first]!;
        var styleDiffs = 0;
        final varyingSeries = <String>{};
        final distinctOwners = <String>{};
        final styleSeries = <String>{};
        final styleColIndices = <int>[];
        for (var i = 0; i < first.length; i++) {
          final firstLeaf = first[i];
          final firstKey = firstLeaf.key;
          var varies = false;
          for (final r in g) {
            final ls = leavesOf[r]!;
            if (ls.length <= i || ls[i].key != firstKey) {
              varies = true;
              break;
            }
          }
          if (!varies) continue;
          if (firstLeaf.type == 'TextStyle') styleDiffs++;
          final keysBuf = StringBuffer()
            ..write(firstLeaf.type)
            ..write('::');
          for (var j = 0; j < g.length; j++) {
            if (j > 0) keysBuf.write('|||');
            final ls = leavesOf[g[j]]!;
            if (i < ls.length) keysBuf.write(ls[i].key);
          }
          final seriesKey = keysBuf.toString();
          if (firstLeaf.owner != null) {
            distinctOwners.add(seriesKey);
          } else {
            final isGuardKey = options.keys && firstLeaf.role == 'id';
            if (!isGuardKey) {
              varyingSeries.add(seriesKey);
              if (styleTypes.contains(firstLeaf.type) && styleSeries.add(seriesKey)) {
                styleColIndices.add(i);
              }
            }
          }
        }
        final forwardedEst = (options.states && _usesStates && !options.keys && !options.referenceOnly)
            ? _estimatedForwardedStateParams(g.first.body, const {})
            : 0;
        final uiCount = _uiWidgetCount(g.first.body);
        var effectiveVarying = varyingSeries.length;
        var hasMultiDescendant = false;
        for (final r in g) {
          if (insideMultiGroup.contains(r)) {
            hasMultiDescendant = true;
            break;
          }
        }
        final isExplicitJsx = g.every((r) => _refNode[r]?.component?.name?.trim().isNotEmpty ?? false);
        const maxParams = _maxExtractedParams;
        if (!hasMultiDescendant &&
            g.length >= 4 &&
            (styleColIndices.length >= 3 ||
                (styleColIndices.length >= 2 && varyingSeries.length + forwardedEst > maxParams))) {
          final tones = <String>{};
          var allHoistable = true;
          for (final r in g) {
            final ls = leavesOf[r]!;
            final toneBuf = StringBuffer();
            for (var s = 0; s < styleColIndices.length; s++) {
              final idx = styleColIndices[s];
              if (s > 0) toneBuf.write('|||');
              if (idx < ls.length) {
                final x = ls[idx].x;
                toneBuf.write(_exprKey(x));
                if (allHoistable && !_isHoistableConst(x)) allHoistable = false;
              } else {
                allHoistable = false;
              }
            }
            tones.add(toneBuf.toString());
          }
          if (allHoistable && tones.length >= 2 && tones.length * 2 <= g.length) {
            effectiveVarying = varyingSeries.length - styleColIndices.length + 1;
          }
        }
        final canBundleData =
            effectiveVarying >= 2 &&
            effectiveVarying <= 12 &&
            1 + distinctOwners.length + forwardedEst <= maxParams &&
            uiCount >= 5 &&
            (g.length - 1) * uiCount >= 12 + effectiveVarying &&
            (isNamedBucket[k]! || g.length >= 3);
        if (!canBundleData &&
            ((!isExplicitJsx && styleDiffs > 3) || effectiveVarying + forwardedEst > maxParams)) {
          final byLook = <String, List<Ref>>{};
          for (final r in g) {
            final lkBuf = StringBuffer();
            var firstLook = true;
            for (final l in leavesOf[r]!) {
              if (l.type == 'Color' || l.type == 'TextStyle') {
                if (!firstLook) lkBuf.write('|');
                firstLook = false;
                lkBuf.write(l.key);
              }
            }
            byLook.putIfAbsent(lkBuf.toString(), () => []).add(r);
          }
          if (byLook.length > 1) {
            for (final MapEntry(key: lk, value: sub) in byLook.entries) {
              if (sub.length < 2) {
                if (sub.single.forced) alone.add(sub.single);
                continue;
              }
              final sk = '$k\n$lk';
              splitGroups[sk] = sub;
              splitBucket[sk] = bucket[k]!;
              splitNamed[sk] = isNamedBucket[k]!;
            }
            continue;
          }
        }
      }
      splitGroups[k] = g;
      splitBucket[k] = bucket[k]!;
      splitNamed[k] = isNamedBucket[k]!;
    }
    groups
      ..clear()
      ..addAll(splitGroups);
    bucket
      ..clear()
      ..addAll(splitBucket);
    isNamedBucket
      ..clear()
      ..addAll(splitNamed);
  }

  /// Gives out the private widgets once the page is lowered: every
  /// candidate's shape (its code with the text, ids, pictures and colours
  /// left out) is grouped with the same shapes on the page; a group of two
  /// or more is one widget, with parameters where its uses differ, and a
  /// forced candidate is a widget alone.
  void _finishWidgets() {
    // The screen's own build puts CssStates and a Builder round the tree,
    // and the page's text style.
    final timing = Platform.environment.containsKey('H2F_TIMING');
    final clock = Stopwatch()..start();
    void lap(String what) {
      if (!timing) return;
      stderr.writeln('${page.id} $what ${clock.elapsedMilliseconds} ms');
      clock.reset();
    }

    _liftedSlotInfo.clear();
    _condBoolFlags.clear();
    if (!options.sourceShapeOnly) _fit(_tree!);
    lap('fit');
    final preMemo = Map<X, String>.identity();
    final preDigest = {
      for (final r in _refs)
        if (r.extractable || r.forced) r: _wholeTreeKey(r.body, memo: preMemo),
    };
    final condHistory = <({Map<Ref, Map<Ref, X>> prevByRoot, String condIdent})>[];
    _uniteByAttribute();
    _uniteByComponent(condHistory);
    lap('unite');
    final groups = <String, List<Ref>>{};
    final leavesOf = Map<Ref, List<_Leaf>>.identity();
    final namesOf = Map<Ref, List<(X, String)>>.identity();
    final expanded = Expando<int>();
    if (timing) {
      final sizes = [for (final r in _refs) _expanded(r.body, expanded)]..sort();
      stderr.writeln('${page.id} shapes: ${sizes.length}, largest ${sizes.reversed.take(3).toList()}');
    }
    // Elements are one widget where the page says they are one thing: the
    // elements of a class (its tag and class attribute), else of a
    // layer-name ([_identity]), that are drawn alike. Whether they are, and
    // what each passes, depends on how many elements have the name, never
    // on which happen to be equal: an edit to one element of a widget makes
    // it a widget of its own and leaves the others as they were.
    final idNodes = <String, Set<Node>>{};
    for (final r in _refs) {
      if (!r.extractable && !r.forced) continue;
      if (_groupIdentity(r) case final id?) (idNodes[id] ??= Set.identity()).add(_refNode[r]!);
    }
    final sigOf = Map<Ref, String>.identity();
    for (final (i, r) in _refs.indexed) {
      if (!r.extractable && !r.forced) continue;
      final sig = StringBuffer();
      final leaves = <_Leaf>[];
      final names = <(X, String)>[];
      if (_expanded(r.body, expanded) > _shapeCap) {
        // Spelled out, the subtree is past any shape worth comparing: a Ref
        // shared by every side of forks nested deep is read on each side,
        // so the shape grows with the sides to the power of the depth. It
        // is a shape of its own.
        stats.gap('widget shape past ${_shapeCap ~/ 1000}k nodes');
        sig.write('#$i');
      } else {
        _slots = {};
        _walk(r.body, sig, leaves, '', names);
        _slots = null;
      }
      leavesOf[r] = leaves;
      namesOf[r] = names;
      sigOf[r] = sig.toString();
    }
    // The order, and the words that name a class apart, are read from the
    // shape with its numbers left out, and from every instance of that: an
    // edit to a number moves no class and renames none.
    final skelMemo = <String, String>{};
    String skeleton(String k) => skelMemo[k] ??= k.replaceAll(Emitter._skelNumRx, '#');
    bool named(Ref r) {
      final id = _groupIdentity(r);
      return id != null && idNodes[id]!.length >= 2;
    }

    // Anonymous / utility-styled elements with no shared semantic class unify
    // ONLY on exact lowered structural signature (`sigOf`), repeated >= 3
    // times, and substantial (non-trivial multi-widget / multi-child subtree,
    // never a 1-line leaf or ParentDataWidget root).
    bool isSubstantialAnonymous(Ref r) {
      if (_hasParentDataRoot(r.body)) return false;
      final uiCount = _uiWidgetCount(r.body);
      if (uiCount >= 4) return true;
      return uiCount >= 3 && (_refNode[r]?.elementKids.length ?? 0) >= 2;
    }

    final shapes = <String, Set<Node>>{};
    for (final r in _refs) {
      if ((r.extractable || r.forced) && !named(r)) {
        if (_refNode[r] case final node?) {
          (shapes['~${sigOf[r]!}'] ??= Set.identity()).add(node);
        }
      }
    }
    final alone = <Ref>[];
    final bucket = <String, String>{};
    final isNamedBucket = <String, bool>{};
    final pending2x = <Ref>[];
    for (final r in _refs) {
      if (!r.extractable && !r.forced) continue;
      if (_refNode[r] == null) continue;
      var id = _groupIdentity(r);
      final isNamed = named(r);
      if (!isNamed) {
        final shape = '~${sigOf[r]!}';
        final count = shapes[shape]?.length ?? 0;
        final uiCount = _uiWidgetCount(r.body);
        if (count == 2 && uiCount >= 10) {
          pending2x.add(r);
          if (r.forced) alone.add(r);
          continue;
        }
        if (count < 3 || !isSubstantialAnonymous(r) || (count - 1) * uiCount < 6) {
          if (r.forced) alone.add(r);
          continue;
        }
        id = shape;
      }
      final k = '$id\n${sigOf[r]}';
      groups.putIfAbsent(k, () => []).add(r);
      bucket[k] = id!;
      isNamedBucket[k] = isNamed;
    }
    // Track every Ref strictly inside a multi-instance group so tone-hoisting
    // never replaces raw style AST leaves inside an enclosing repeated widget
    // (which would prevent outer `touches` from reaching those leaves), AND so
    // inner 2x repeats never fragment an enclosing >= 3x repeated row/card!
    final insideMultiGroup = Set<Ref>.identity();
    void markMultiDescendants(X x, {required bool root}) {
      if (x is Ref) {
        if (!root && !insideMultiGroup.add(x)) return;
        markMultiDescendants(x.body, root: false);
        return;
      }
      if (x is Sel) {
        markMultiDescendants(x.on, root: false);
        markMultiDescendants(x.off, root: false);
        return;
      }
      for (final k in _kids(x)) {
        markMultiDescendants(k, root: false);
      }
    }

    for (final g in groups.values) {
      if (g.length >= 2) {
        for (final r in g) {
          markMultiDescendants(r, root: true);
        }
      }
    }
    // Now add substantial 2x anonymous repeats ONLY when neither member sits
    // inside an enclosing >= 3x / named group.
    if (pending2x.isNotEmpty) {
      final by2x = <String, List<Ref>>{};
      for (final r in pending2x) {
        if (insideMultiGroup.contains(r)) continue;
        final shape = '~${sigOf[r]!}';
        by2x.putIfAbsent(shape, () => []).add(r);
      }
      for (final MapEntry(key: shape, value: pair) in by2x.entries) {
        if (pair.length != 2) continue;
        final k = '$shape\n${sigOf[pair.first]}';
        groups[k] = pair;
        bucket[k] = shape;
        isNamedBucket[k] = false;
        alone.removeWhere(pair.contains);
        for (final r in pair) {
          markMultiDescendants(r, root: true);
        }
      }
    }
    _splitOversizedGroups(groups, bucket, isNamedBucket, leavesOf, insideMultiGroup, alone);
    final taken = _libraryReservedNames();
    // A name's classes are named in the order of their shapes, never of
    // their elements, the first plainly and the others apart
    // (`_StepsSeparator`): an element an edit takes out of a class leaves
    // that class, and every other, its name.
    final byId = <String, List<(String, List<Ref>)>>{};
    for (final MapEntry(key: k, value: g) in groups.entries) {
      (byId[bucket[k]!] ??= []).add((k, g));
    }
    final flatTasks = <(int, int, List<Ref>, List<Ref>?, bool)>[];
    final depthMemo = Expando<int>();
    int refDepth(X x) {
      if (depthMemo[x] case final d?) return d;
      var maxChild = 0;
      for (final k in _kids(x)) {
        final d = refDepth(k);
        if (d > maxChild) maxChild = d;
      }
      return depthMemo[x] = (x is Ref ? 1 : 0) + maxChild;
    }

    var seq = 0;
    for (final gs in byId.values) {
      final family = <String, List<Ref>>{};
      final kin = <String, List<List<Ref>>>{};
      for (final (k, g) in gs) {
        (family[skeleton(k)] ??= []).addAll(g);
        (kin[skeleton(k)] ??= []).add(g);
      }
      // A shape that stands among siblings of a kin shape before it (an
      // instance an edit made other than its siblings) comes after every
      // shape of its kin.
      final keyOf = Map<List<Ref>, String>.identity();
      for (final (k, g) in gs) {
        keyOf[g] = k;
      }
      bool odd((String, List<Ref>) e) {
        final parents = {for (final r in e.$2) _refNode[r]?.parent};
        return kin[skeleton(e.$1)]!.any(
          (o) =>
              !identical(o, e.$2) &&
              _naturalOrder(keyOf[o]!, e.$1) < 0 &&
              o.any((r) => parents.contains(_refNode[r]?.parent)),
        );
      }

      gs.sort((a, b) {
        final c = skeleton(a.$1).compareTo(skeleton(b.$1));
        if (c != 0) return c;
        final o = (odd(a) ? 1 : 0).compareTo(odd(b) ? 1 : 0);
        return o != 0 ? o : _naturalOrder(a.$1, b.$1);
      });
      for (final (k, g) in gs) {
        flatTasks.add((refDepth(g.first.body), seq++, g, family[skeleton(k)], isNamedBucket[k]!));
      }
    }
    // Strict bottom-up extraction by Ref nesting depth guarantees inner
    // widgets are always extracted before any enclosing outer widget while
    // preserving deterministic intra-class tie-breaking.
    flatTasks.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    for (final (_, _, g, fam, isNamed) in flatTasks) {
      _share(
        g,
        leavesOf,
        namesOf,
        taken,
        instances: true,
        family: fam,
        isNamedGroup: isNamed,
        allowToneHoist: !g.any(insideMultiGroup.contains),
      );
    }
    lap('shapes and share');
    // Never let a single-use `alone` widget hijack a subtree inside an already
    // extracted parameterized `_Def` (which would swallow its `subst`/`owners`).
    final protectedRefs = Set<Ref>.identity();
    void markProtected(X x) {
      if (x is Ref) {
        if (!protectedRefs.add(x)) return;
        if (x.call != null) {
          markProtected(x.call!);
          return;
        }
        markProtected(x.body);
        return;
      }
      for (final k in _kids(x)) {
        markProtected(k);
      }
    }

    for (final d in _defs) {
      if (d.params.isNotEmpty || d.owners.isNotEmpty) {
        markProtected(d.body);
      }
    }
    for (final r in alone) {
      if (protectedRefs.contains(r)) continue;
      if (options.sourceShapeOnly && (r.paintBoundary || _widgets(r.body) < 6 || !_hasSourceName(_refNode[r]))) {
        continue;
      }
      final beforeCount = _defs.length;
      _share([r], leavesOf, namesOf, taken);
      if (_defs.length > beforeCount) {
        final added = _defs.last;
        if (added.params.isNotEmpty || added.owners.isNotEmpty) {
          markProtected(added.body);
        }
      }
    }
    lap('alone');
    // Post-extraction whole-tree safety net: verify every extracted widget
    // expands identically to its pre-extraction subtree and never retains an
    // unbound `Cond` parameter; unwind any unextracted or rolled-back `Cond`
    // mutations back to their pristine pre-`Cond` bodies to a fixpoint.
    // Crucially, defer `_retainUsedWidgets()` until AFTER this fixpoint loop
    // completes so rolling back an outer `_Def` (or restoring `condHistory`)
    // can never expose a `Ref.call` whose inner `_Def` was already pruned.
    void clearCallsTo(Set<String> names) {
      for (final r in _refs) {
        if (r.call != null && names.contains(r.call!.name)) r.call = null;
      }
      final seen = Set<X>.identity();
      void walk(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            if (r.call != null && names.contains(r.call!.name)) r.call = null;
            if (r.call != null) walk(r.call!);
            walk(r.body);
          case Call c:
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
          default:
            for (final k in _kids(x)) {
              walk(k);
            }
        }
      }

      if (_tree != null) walk(_tree!);
      for (final d in _defs) {
        walk(d.body);
      }
    }

    void runRollbackFixpoint() {
      if (_defs.isEmpty && condHistory.isEmpty) return;
      final toneMap = {for (final (nm, rec) in _toneDecls) nm: rec};
      while (true) {
        final defMap = {for (final d in _defs) d.name: d};
        final afterMemo = Map<X, String>.identity();
        final badNames = <String>{};
        var clearedDangling = false;
        for (final d in _defs) {
          final bound = {for (final p in d.params) p.$1};
          if (_hasUnboundParamCond(d.body, bound)) {
            badNames.add(d.name);
          }
        }
        for (final r in _refs) {
          final call = r.call;
          if (call == null) continue;
          if (!defMap.containsKey(call.name)) {
            r.call = null;
            clearedDangling = true;
            continue;
          }
          if (badNames.contains(call.name)) continue;
          if (_wholeTreeKeySlotAware(call, defs: defMap, toneDecls: toneMap, memo: afterMemo) != preDigest[r]) {
            badNames.add(call.name);
          }
        }
        final seenSweep = Set<X>.identity();
        void sweepDangling(X x) {
          if (!seenSweep.add(x)) return;
          switch (x) {
            case Ref r:
              if (r.call != null && !defMap.containsKey(r.call!.name)) {
                r.call = null;
                clearedDangling = true;
              }
              if (r.call != null) sweepDangling(r.call!);
              sweepDangling(r.body);
            case Call c:
              c.pos.forEach(sweepDangling);
              c.named.values.forEach(sweepDangling);
            default:
              for (final k in _kids(x)) {
                sweepDangling(k);
              }
          }
        }

        if (_tree != null) sweepDangling(_tree!);
        for (final d in _defs) {
          sweepDangling(d.body);
        }
        if (badNames.isNotEmpty) {
          if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
            stderr.writeln('POST-EXTRACT ROLLBACK ${page.id}: $badNames');
          }
          clearCallsTo(badNames);
          _defs.removeWhere((d) => badNames.contains(d.name));
          _ownerBuilders();
        } else if (clearedDangling) {
          _ownerBuilders();
        }
        var restored = false;
        final liveDefs = {for (final d in _defs) d.name: d};
        for (var i = condHistory.length - 1; i >= 0; i--) {
          final entry = condHistory[i];
          final toRemove = <Ref>[];
          for (final MapEntry(key: root, value: prevMap) in entry.prevByRoot.entries) {
            final call = root.call;
            final extractedLive = call != null && liveDefs.containsKey(call.name);
            if (!extractedLive) {
              for (final MapEntry(key: ref, value: origBody) in prevMap.entries) {
                if (!identical(ref.body, origBody)) {
                  ref.body = origBody;
                  restored = true;
                }
              }
              toRemove.add(root);
            }
          }
          for (final r in toRemove) {
            entry.prevByRoot.remove(r);
          }
        }
        if (badNames.isEmpty && !restored && !clearedDangling) break;
      }
    }

    _ownerBuilders();
    runRollbackFixpoint();
    _retainUsedWidgets();
    if (!options.keys && !options.referenceOnly && _defs.isNotEmpty) {
      _optimizeSelDefParams();
      runRollbackFixpoint();
      _retainUsedWidgets();
    }
    // Which widgets the elements of each CSS class are (an element's own
    // body, a widget inside it, left out).
    void classes(X x, Set<String> inside) {
      if (x is Ref && x.id.isNotEmpty && !inside.contains(x.id)) {
        final n = _refNode[x], call = x.call;
        final cls = n?.attrs['class']?.trim() ?? '';
        if (n != null && call != null && cls.isNotEmpty) (widgetsOfClass['${n.tag}.$cls'] ??= {}).add(call.name);
        inside = {...inside, x.id};
      }
      for (final k in _kids(x)) {
        classes(k, inside);
      }
    }

    classes(_tree!, const {});
    _liftedSlotInfo.clear();
    _condBoolFlags.clear();
  }

  /// Sharing a parent keeps one build body. A widget extracted inside a
  /// different instance may consequently have no call from the screen.
  void _retainUsedWidgets() {
    final byName = {for (final d in _defs) d.name: d};
    final dataByName = {for (final dd in _dataDecls) dd.name: dd};
    final toneByName = {for (final (nm, rec) in _toneDecls) nm: rec};
    final animByName = {for (final ad in _animWidgetDefs) ad.cls: ad};
    final used = <_Def>{};
    final visitedData = <String>{};
    final visitedTone = <String>{};
    final visitedAnim = <String>{};
    final seen = Set<X>.identity();
    void visit(X x) {
      if (!seen.add(x)) return;
      switch (x) {
        case Ref r:
          visit(r.call ?? r.body);
        case Sel s:
          visit(s.flag);
          visit(s.on);
          visit(s.off);
        case Call c:
          final d = byName[c.name];
          if (d != null && used.add(d)) visit(d.body);
          final ad = animByName[c.name];
          if (ad != null && !ad.usesBuilder && visitedAnim.add(c.name)) visit(ad.builderBody);
          c.pos.forEach(visit);
          c.named.values.forEach(visit);
        case Lit l:
          final dd = dataByName[l.code];
          if (dd != null && visitedData.add(l.code)) {
            dd.items.forEach(visit);
          }
          final tone = toneByName[l.code];
          if (tone != null && visitedTone.add(l.code)) visit(tone);
        case Tok t:
          visit(t.value);
        case ForX f:
          if (f.data != null) visit(f.data!);
          visit(f.body);
        default:
          for (final child in _kids(x)) {
            visit(child);
          }
      }
    }

    visit(_tree!);
    final prunedNames = <String>{
      for (final d in _defs)
        if (!used.contains(d)) d.name,
    };
    if (prunedNames.isEmpty) return;
    _defs.removeWhere((d) => !used.contains(d));
    // Clear any shadowed `Ref.call` still pointing to a pruned `_Def` so a
    // later rollback or AST unwrap can never expose a dangling widget call.
    for (final r in _refs) {
      if (r.call != null && prunedNames.contains(r.call!.name)) r.call = null;
    }
  }

  /// The uses of one CSS class (one tag and class attribute) that come in
  /// two shapes, as a tab that is selected and tabs that are not: each made
  /// the one shape, `(selected ? this : that)` where the two differ, the
  /// flag a parameter ([Sel]). They are one widget after ([_share]). Where
  /// the two differ in most of what they hold, they stay two.
  void _uniteByAttribute() {
    // An element the bands fork is more than one widget where it stands
    // (its body may be a widget of its own too, inside it): left as it is.
    final widgetsOf = <String, Set<Ref>>{};
    void find(X x, Set<String> inside) {
      if (x is Ref && x.id.isNotEmpty && !inside.contains(x.id)) {
        (widgetsOf[x.id] ??= Set.identity()).add(x);
        inside = {...inside, x.id};
      }
      for (final k in _kids(x)) {
        find(k, inside);
      }
    }

    find(_tree!, const {});
    final byClass = <String, List<Ref>>{};
    for (final r in _refs) {
      final n = _refNode[r];
      final cls = n?.attrs['class']?.trim();
      if (n == null || cls == null || cls.isEmpty || (!r.extractable && !r.forced)) continue;
      if (widgetsOf[r.id]?.length != 1 || !widgetsOf[r.id]!.contains(r)) continue;
      final list = byClass.putIfAbsent('${n.tag} $cls', () => []);
      if (!list.any((x) => identical(x, r))) list.add(r);
    }
    final sizes = Expando<int>();
    for (final rs in byClass.values) {
      if (rs.length < 2) continue;
      final descCache = Map<Ref, Set<Ref>>.identity();
      final shapes = <String, List<Ref>>{};
      for (final r in rs) {
        shapes.putIfAbsent(_shapeOf(r.body, '', {}), () => []).add(r);
      }
      if (shapes.length != 2) continue;
      final [a, b] = shapes.values.toList();
      if (_groupsNest(a, b, descCache)) continue;
      if (!_samePopoverModeShape(a.first.body, b.first.body)) continue;
      if (_expanded(a.first.body, sizes) + _expanded(b.first.body, sizes) > 20000) continue;
      final (attr, aOn) = _stateBetween(a, b) ?? (null, false);
      if (attr == null) continue;
      final on = aOn ? a : b, off = aOn ? b : a;
      // The two shapes side by side, once, to tell whether they are worth
      // one widget: what differs no more than half of them.
      final trial = Map<Ref, X>.identity(), memo = <(X, String), String>{};
      var cost = 0;
      final whole = _unite(on.first.body, off.first.body, true, attr, '', trial, memo, (n) => cost += n, sizes, {});
      if (whole is Sel || cost * 2 > _expanded(on.first.body, sizes) + _expanded(off.first.body, sizes)) continue;
      final onBodies = Map<Ref, X>.identity();
      for (final r in on) {
        onBodies[r] = _unite(r.body, off.first.body, true, attr, '', onBodies, memo, (_) {}, sizes, {});
      }
      final offBodies = Map<Ref, X>.identity();
      for (final r in off) {
        offBodies[r] = _unite(r.body, on.first.body, false, attr, '', offBodies, memo, (_) {}, sizes, {});
      }
      if (onBodies.keys.any(offBodies.containsKey)) continue;
      final bodies = Map<Ref, X>.identity()
        ..addAll(onBodies)
        ..addAll(offBodies);
      final prev = <Ref, X>{for (final r in bodies.keys) r: r.body};
      for (final MapEntry(key: r, value: body) in bodies.entries) {
        r.body = body;
      }
      final visited = Set<Ref>.identity();
      final visiting = Set<Ref>.identity();
      final cyclic = [...on, ...off].any((r) => _hasRefCycle(r, visiting, visited));
      if (cyclic) {
        for (final MapEntry(key: r, value: body) in prev.entries) {
          r.body = body;
        }
      }
    }
    _ownerOrder.clear();
  }

  /// Unifies compatible structural shapes of the same JSX component
  /// (`Node.component.name`) or `.map()` repeat siblings (`_repeatOf`) into a
  /// shared widget parameterized by its distinguishing boolean JSX prop (or a
  /// clean variant boolean when both shapes share `>= 50%` of structure).
  void _uniteByComponent(List<({Map<Ref, Map<Ref, X>> prevByRoot, String condIdent})> condHistory) {
    final widgetsOf = <String, Set<Ref>>{};
    void find(X x, Set<String> inside) {
      if (x is Ref && x.id.isNotEmpty && !inside.contains(x.id)) {
        (widgetsOf[x.id] ??= Set.identity()).add(x);
        inside = {...inside, x.id};
      }
      for (final k in _kids(x)) {
        find(k, inside);
      }
    }

    find(_tree!, const {});
    final byComp = <String, List<Ref>>{};
    for (final r in _refs) {
      final n = _refNode[r];
      if (n == null || (!r.extractable && !r.forced)) continue;
      if (widgetsOf[r.id]?.length != 1 || !widgetsOf[r.id]!.contains(r)) continue;
      String? key;
      final comp = n.component?.name?.trim();
      if (comp != null && comp.isNotEmpty) {
        key = '${n.tag}|comp:$comp';
      } else if (_repeatOf(n) case final rep?) {
        key = '${n.tag}|rep:${n.parent!.id}:$rep';
      }
      if (key == null) continue;
      final list = byComp.putIfAbsent(key, () => []);
      if (!list.any((x) => identical(x, r))) list.add(r);
    }

    Set<String> selAttrsOf(X root) {
      final out = <String>{};
      void walk(X x) {
        if (x is Sel) {
          out.add(x.attr);
          walk(x.on);
          walk(x.off);
          return;
        }
        for (final k in _kids(x)) {
          walk(k);
        }
      }

      walk(root);
      return out;
    }

    bool hasListSel(X root, Set<X> seen) {
      if (!seen.add(root)) return false;
      if (root is Ref) return hasListSel(root.body, seen);
      if (root is Sel) {
        if (root.on is ListX || root.off is ListX) return true;
        return hasListSel(root.on, seen) || hasListSel(root.off, seen);
      }
      for (final k in _kids(root)) {
        if (hasListSel(k, seen)) return true;
      }
      return false;
    }

    bool mergeWithinBudget(List<Ref> merged, Map<Ref, X> bodies) {
      final prev = <Ref, X>{for (final r in bodies.keys) r: r.body};
      for (final MapEntry(key: r, value: body) in bodies.entries) {
        r.body = body;
      }
      final leavesByRef = Map<Ref, List<_Leaf>>.identity();
      String? firstSig;
      var uiCount = 0;
      var forwardedEst = 0;
      try {
        final visited = Set<Ref>.identity();
        final visiting = Set<Ref>.identity();
        for (final r in merged) {
          if (_hasRefCycle(r, visiting, visited)) return false;
        }
        final selSeen = Set<X>.identity();
        for (final r in merged) {
          if (hasListSel(r, selSeen)) return false;
        }
        for (final r in merged) {
          final sig = StringBuffer();
          final leaves = <_Leaf>[];
          _slots = {};
          _walk(r.body, sig, leaves, '');
          _slots = null;
          final s = sig.toString();
          if (firstSig == null) {
            firstSig = s;
          } else if (s != firstSig) {
            return false;
          }
          leavesByRef[r] = leaves;
        }
        uiCount = _uiWidgetCount(merged.first.body);
        if (options.states && _usesStates && !options.keys && !options.referenceOnly) {
          forwardedEst = _estimatedForwardedStateParams(merged.first.body, const {});
        }
      } finally {
        for (final MapEntry(key: r, value: body) in prev.entries) {
          r.body = body;
        }
      }
      final first = leavesByRef[merged.first]!;
      if (merged.any((r) => leavesByRef[r]!.length != first.length)) return false;
      final contentSeries = <String>{};
      final ownerSeries = <String>{};
      const styleTypes = {'Color', 'TextStyle', 'EdgeInsets', 'Decoration', 'BoxDecoration'};
      final styleSeries = <String>{};
      final styleIndices = <int>[];
      for (var i = 0; i < first.length; i++) {
        final varies = merged.any((r) => leavesByRef[r]!.length <= i || leavesByRef[r]![i].key != first[i].key);
        if (!varies) continue;
        final sk = '${first[i].type}::${[for (final r in merged) leavesByRef[r]![i].key].join('|||')}';
        if (first[i].owner != null) {
          ownerSeries.add(sk);
          continue;
        }
        if (options.keys && first[i].role == 'id') continue;
        contentSeries.add(sk);
        if (styleTypes.contains(first[i].type) && styleSeries.add(sk)) styleIndices.add(i);
      }
      const maxParams = _maxExtractedParams;
      var effective = contentSeries.length;
      if (merged.length >= 4 &&
          (styleIndices.length >= 3 ||
              (styleIndices.length >= 2 && contentSeries.length + forwardedEst > maxParams))) {
        final tones = <String>{
          for (final r in merged) [for (final i in styleIndices) _exprKey(leavesByRef[r]![i].x)].join('|||'),
        };
        if (tones.length >= 2 &&
            tones.length * 2 <= merged.length &&
            merged.every((r) => styleIndices.every((i) => _isHoistableConst(leavesByRef[r]![i].x)))) {
          effective = contentSeries.length - styleIndices.length + 1;
        }
      }
      if (effective + forwardedEst <= maxParams) return true;
      return effective <= 12 &&
          1 + ownerSeries.length + forwardedEst <= maxParams &&
          uiCount >= 5 &&
          (merged.length - 1) * uiCount >= 12 + effective;
    }

    final sizes = Expando<int>();
    for (final MapEntry(key: compKey, value: rs) in byComp.entries) {
      if (rs.length < 2) continue;
      if (compKey.contains('|comp:')) {
        _prepareComponentSlots(rs, condHistory);
      }
      final allowCondListAlign = compKey.contains('|comp:');
      final usedFlags = <String>{for (final r in rs) ...selAttrsOf(r.body)};
      for (var round = 0; round < 3; round++) {
        _ownerOrder.clear();
        final descCache = Map<Ref, Set<Ref>>.identity();
        final shapes = <String, List<Ref>>{};
        for (final r in rs) {
          shapes.putIfAbsent(_shapeOf(r.body, '', {}), () => []).add(r);
        }
        if (shapes.length < 2 || shapes.length > 8) break;
        final shapeList = shapes.values.toList();
        (
          List<Ref> on,
          List<Ref> off,
          String propName,
          bool explicitProp,
          double ratio,
          Map<Ref, X> bodies,
          Map<Ref, Map<Ref, X>> perRoot,
          bool usedCond,
        )?
        best;
        for (var i = 0; i < shapeList.length; i++) {
          final a = shapeList[i];
          if (selAttrsOf(a.first.body).length >= 2) continue;
          final sizeA = _expanded(a.first.body, sizes);
          for (var j = i + 1; j < shapeList.length; j++) {
            final b = shapeList[j];
            if (selAttrsOf(b.first.body).length >= 2) continue;
            // Never unify an ancestor component instance with a nested instance
            // of the same component (e.g. recursive TreeCard inside TreeCard),
            // which would otherwise introduce a cyclic Ref graph.
            if (_groupsNest(a, b, descCache)) continue;
            if (!_samePopoverModeShape(a.first.body, b.first.body)) continue;
            final sizeB = _expanded(b.first.body, sizes);
            if (sizeA + sizeB > 20000) continue;

            // Prefer an explicit distinguishing boolean JSX prop from `component.props`
            // (treating omitted prop as `false` when the other shape explicitly sets `true`).
            String? propName;
            var aOn = true;
            var explicitProp = false;
            final propKeys = <String>{
              for (final r in a) ...?_refNode[r]?.component?.props.keys,
              for (final r in b) ...?_refNode[r]?.component?.props.keys,
            }.toList()
              ..sort();
            for (final pk in propKeys) {
              final rawA = [for (final r in a) _refNode[r]?.component?.props[pk]];
              final rawB = [for (final r in b) _refNode[r]?.component?.props[pk]];
              if (rawA.any((v) => v != null && v is! bool) || rawB.any((v) => v != null && v is! bool)) continue;
              if (!rawA.any((v) => v == true) && !rawB.any((v) => v == true)) continue;
              final va = {for (final v in rawA) v == true};
              final vb = {for (final v in rawB) v == true};
              if (va.length == 1 && vb.length == 1 && va.single != vb.single) {
                final clean = Emitter._words(pk);
                if (clean != null &&
                    clean.isNotEmpty &&
                    !usedFlags.contains(clean) &&
                    !_reservedParams.contains(clean) &&
                    !tokens.isTaken(clean) &&
                    _RepeatLoops._isLegalRecordField(clean)) {
                  propName = clean;
                  aOn = va.single;
                  explicitProp = true;
                  break;
                }
              }
            }
            if (propName == null) {
              final candidates = sizeA != sizeB
                  ? const ['detailed', 'alt', 'variant', 'compact']
                  : const ['alt', 'variant', 'detailed', 'compact'];
              for (final c in candidates) {
                if (!usedFlags.contains(c)) {
                  propName = c;
                  aOn = c == 'detailed' ? sizeA > sizeB : a.length <= b.length;
                  break;
                }
              }
            }
            if (propName == null) continue;

            final on = aOn ? a : b, off = aOn ? b : a;
            final canCond =
                allowCondListAlign &&
                !_hasAnyInteractiveState(on.first.body) &&
                !_hasAnyInteractiveState(off.first.body);
            final trial = Map<Ref, X>.identity(), memo = <(X, String), String>{};
            var cost = 0;
            var emittedCond = false;
            final onProps = _refNode[on.first]?.component?.props;
            final offProps = _refNode[off.first]?.component?.props;
            final whole = _unite(
              on.first.body,
              off.first.body,
              true,
              propName,
              '',
              trial,
              memo,
              (n) => cost += n,
              sizes,
              {},
              allowCondListAlign: canCond,
              onCondEmitted: () => emittedCond = true,
              ownProps: onProps,
              otherProps: offProps,
            );
            if (whole is Sel || cost * 2 > sizeA + sizeB) continue;
            final onBodies = Map<Ref, X>.identity();
            final perRoot = Map<Ref, Map<Ref, X>>.identity();
            var overlap = false;
            for (final r in on) {
              final local = Map<Ref, X>.identity();
              local[r] = _unite(
                r.body,
                off.first.body,
                true,
                propName,
                '',
                local,
                memo,
                (_) {},
                sizes,
                {},
                allowCondListAlign: canCond,
                onCondEmitted: () => emittedCond = true,
                ownProps: _refNode[r]?.component?.props,
                otherProps: offProps,
              );
              if (local.keys.any(onBodies.containsKey)) {
                overlap = true;
                break;
              }
              perRoot[r] = local;
              onBodies.addAll(local);
            }
            if (overlap) continue;
            final offBodies = Map<Ref, X>.identity();
            for (final r in off) {
              final local = Map<Ref, X>.identity();
              local[r] = _unite(
                r.body,
                on.first.body,
                false,
                propName,
                '',
                local,
                memo,
                (_) {},
                sizes,
                {},
                allowCondListAlign: canCond,
                onCondEmitted: () => emittedCond = true,
                ownProps: _refNode[r]?.component?.props,
                otherProps: onProps,
              );
              if (local.keys.any(offBodies.containsKey) || local.keys.any(onBodies.containsKey)) {
                overlap = true;
                break;
              }
              perRoot[r] = local;
              offBodies.addAll(local);
            }
            if (overlap) continue;
            final candBodies = Map<Ref, X>.identity()
              ..addAll(onBodies)
              ..addAll(offBodies);
            if (!mergeWithinBudget([...on, ...off], candBodies)) continue;
            final ratio = cost / (sizeA + sizeB);
            final better = best == null || (explicitProp && !best.$4) || (explicitProp == best.$4 && ratio < best.$5);
            if (better) best = (on, off, propName, explicitProp, ratio, candBodies, perRoot, emittedCond);
          }
        }
        if (best == null) break;
        final (on, off, propName, _, _, bodies, perRoot, usedCond) = best;
        usedFlags.add(propName);
        Map<Ref, Map<Ref, X>>? prevByRoot;
        if (usedCond) {
          prevByRoot = Map<Ref, Map<Ref, X>>.identity();
          for (final MapEntry(key: root, value: local) in perRoot.entries) {
            prevByRoot[root] = {for (final ref in local.keys) ref: ref.body};
          }
        }
        for (final MapEntry(key: r, value: body) in bodies.entries) {
          r.body = body;
        }
        if (usedCond) {
          condHistory.add((prevByRoot: prevByRoot!, condIdent: propName));
          for (final r in on) {
            (_condBoolFlags[r] ??= {})[propName] = true;
          }
          for (final r in off) {
            (_condBoolFlags[r] ??= {})[propName] = false;
          }
        }
      }
    }
    _ownerOrder.clear();
  }

  /// The state that sets [a]'s elements apart from [b]'s, as a parameter
  /// name, and whether [a]'s are the ones in it: the attribute they differ
  /// in ([_stateAttrs]), else their role's state ([_roleStates]) held by
  /// the fewer. Null where neither says: elements that differ for no state
  /// stay apart.
  (String, bool)? _stateBetween(List<Ref> a, List<Ref> b) {
    bool isOn(String? v) => v != null && v != 'false';
    for (final MapEntry(key: attr, value: name) in _stateAttrs.entries) {
      final va = {for (final r in a) _refNode[r]!.attrs[attr]}, vb = {for (final r in b) _refNode[r]!.attrs[attr]};
      if (va.length != 1 || vb.length != 1 || va.first == vb.first) continue;
      if (attr == 'data-state') {
        final fewer = a.length <= b.length ? va.first : vb.first;
        final word = fewer == null ? null : Emitter._words(fewer);
        if (word != null && word.isNotEmpty) return (word, a.length <= b.length);
        continue;
      }
      if (isOn(va.first) != isOn(vb.first)) return (name, isOn(va.first));
    }
    final state = _roleStates[_refNode[a.first]!.attrs['role']];
    return state == null ? null : (state, a.length <= b.length);
  }

  /// [x]'s shape as [_walk] writes it, its owners of states numbered from
  /// it ([_ownedSig]).
  String _shapeOf(X x, String ctx, Map<(X, String), String> memo) => memo[(x, ctx)] ??= () {
    final slots = _slots, renames = _renames;
    _slots = {};
    _renames = null;
    final b = StringBuffer();
    _walk(x, b, <_Leaf>[], ctx);
    _ownerOrder[(x, ctx)] = _slots!.keys.toList();
    _slots = slots;
    _renames = renames;
    return b.toString();
  }();

  /// The expressions [x] holds.
  static Iterable<X> _kids(X x) => switch (x) {
    Ref r => [r.body],
    Call c => [...c.pos, ...c.named.values],
    ListX l => l.items,
    Named nm => [nm.inner],
    Fn f => [f.body],
    Then t => [t.target],
    Pick p => [for (final (_, v) in p.runs) v],
    Cond c => [c.item],
    ForX f => [if (f.data != null) f.data!, f.body],
    RecordX r => [for (final (_, v) in r.fields) v],
    _ => const [],
  };

  /// [s] with the owners of states it names numbered from it.
  String _ownerless(String s) {
    final slots = _slots;
    _slots = {};
    final out = _ownedSig(s, <_Leaf>[]);
    _slots = slots;
    return out;
  }

  /// [own] in the one shape of itself and [other]: the same where they are
  /// alike, `(attr ? on : off)` where they are not, [own] the side [ownOn]
  /// says. The element widgets in both at one place are made so in turn,
  /// their bodies into [bodies]; [spent] is told the size of each side by
  /// side.
  X _unite(
    X own,
    X other,
    bool ownOn,
    String attr,
    String ctx,
    Map<Ref, X> bodies,
    Map<(X, String), String> memo,
    void Function(int) spent,
    Expando<int> sizes,
    Map<String, String> renames, {
    bool allowCondListAlign = false,
    void Function()? onCondEmitted,
    Map<String, Object?>? ownProps,
    Map<String, Object?>? otherProps,
  }) {
    if (identical(own, other)) return own;
    if (_shapeOf(own, ctx, memo) == _shapeOf(other, ctx, memo)) {
      // Alike, the two name owners of states in one order: the other's by
      // this use's names, for what of the other's is written here.
      final mine = _ownerOrder[(own, ctx)]!, theirs = _ownerOrder[(other, ctx)]!;
      for (var i = 0; i < mine.length; i++) {
        if (theirs[i] != mine[i]) renames.putIfAbsent(theirs[i], () => mine[i]);
      }
      return own;
    }
    X apart() {
      spent(_expanded(own, sizes) + _expanded(other, sizes));
      return Sel(attr, Lit('$ownOn'), ownOn ? own : other, ownOn ? other : own, renames: renames, otherOn: !ownOn);
    }

    X go(X x, X y, String ctx) => _unite(
      x,
      y,
      ownOn,
      attr,
      ctx,
      bodies,
      memo,
      spent,
      sizes,
      renames,
      allowCondListAlign: allowCondListAlign,
      onCondEmitted: onCondEmitted,
      ownProps: ownProps,
      otherProps: otherProps,
    );
    switch ((own, other)) {
      case (Ref a, Ref b) when a.id.isNotEmpty && b.id.isNotEmpty:
        bodies[a] = go(a.body, b.body, '');
        return a;
      case (Named a, Named b) when a.name == b.name:
        return Named(a.name, go(a.inner, b.inner, ctx));
      case (Sel _, _) || (_, Sel _):
        return apart();
      case (Call a, Call b)
          when a.name == b.name &&
              a.name != paletteColorCall &&
              a.pos.length == b.pos.length &&
              a.ctorConst == b.ctorConst:
        final named = <String, X>{};
        // In one order whichever side is this use's, so the uses are one shape.
        final (first, second) = ownOn ? (a, b) : (b, a);
        for (final k in {...first.named.keys, ...second.named.keys}) {
          final d = argDefaults[a.name]?[k];
          final x = a.named[k] ?? (d == null ? null : Lit(d)), y = b.named[k] ?? (d == null ? null : Lit(d));
          if (x == null || y == null) return apart();
          named[k] = go(x, y, '${a.name}.$k');
        }
        return Call(
          a.name,
          pos: [for (var i = 0; i < a.pos.length; i++) go(a.pos[i], b.pos[i], a.name)],
          named: named,
          ctorConst: a.ctorConst,
        )..why = a.why ?? b.why;
      case (MapX a, MapX b) when a.keys.map(_ownerless).join('|') == b.keys.map(_ownerless).join('|'):
        return MapX(a.keys, [for (var i = 0; i < a.items.length; i++) go(a.items[i], b.items[i], ctx)]);
      case (MapX _, _) || (_, MapX _):
        return apart();
      case (ListX a, ListX b) when a.items.length == b.items.length:
        final merged = [for (var i = 0; i < a.items.length; i++) go(a.items[i], b.items[i], ctx)];
        if (merged.any((m) => m is Sel && (m.on is Cond || m.off is Cond))) return apart();
        return ListX(merged);
      case (ListX a, ListX b) when allowCondListAlign && a.items.length != b.items.length:
        final ownLonger = a.items.length > b.items.length;
        final longer = ownLonger ? a.items : b.items;
        final shorter = ownLonger ? b.items : a.items;
        final longerProps = ownLonger ? ownProps : otherProps;
        final shorterProps = ownLonger ? otherProps : ownProps;
        final itemLeaves = Map<X, List<_Leaf>>.identity();
        List<_Leaf> leavesFor(X item) => itemLeaves.putIfAbsent(item, () {
          final prevSlots = _slots, prevRenames = _renames;
          _slots = {};
          _renames = null;
          final out = <_Leaf>[];
          _walk(item, StringBuffer(), out, ctx);
          _slots = prevSlots;
          _renames = prevRenames;
          return out;
        });
        int scorePair(X longItem, X shortItem) {
          var score = 0;
          if (_wholeTreeKey(longItem) == _wholeTreeKey(shortItem)) score += 1000;
          final ll = leavesFor(longItem);
          final sl = leavesFor(shortItem);
          const styleTypes = {'TextStyle', 'Color', 'BoxDecoration', 'Decoration', 'EdgeInsets', 'IconData', 'double', 'int'};
          final sharedPropKeys = (longerProps != null && shorterProps != null)
              ? [for (final k in longerProps.keys) if (k != attr && shorterProps.containsKey(k)) k]
              : const <String>[];
          for (var k = 0; k < ll.length && k < sl.length; k++) {
            final lLeaf = ll[k], sLeaf = sl[k];
            if (lLeaf.key == sLeaf.key) {
              score += styleTypes.contains(lLeaf.type) ? 120 : 80;
            }
            if (sharedPropKeys.isNotEmpty && lLeaf.type == sLeaf.type) {
              final lv = _leafScalarValue(lLeaf.x, lLeaf.type);
              final sv = _leafScalarValue(sLeaf.x, sLeaf.type);
              if (lv != null && sv != null) {
                var matchedProp = false;
                for (final pk in sharedPropKeys) {
                  if (_propMatchesLeafScalar(longerProps![pk], lv, lLeaf.type, lLeaf.role) &&
                      _propMatchesLeafScalar(shorterProps![pk], sv, sLeaf.type, sLeaf.role)) {
                    score += 500;
                    matchedProp = true;
                    break;
                  }
                }
                if (!matchedProp && lLeaf.type == 'String') {
                  for (final pk in sharedPropKeys) {
                    if (_propAffixMatchesStringSeries([longerProps![pk], shorterProps![pk]], [lv as String?, sv as String?])) {
                      score += 450;
                      break;
                    }
                  }
                }
              }
            }
          }
          final lRef = longItem is Named ? longItem.inner : longItem;
          final sRef = shortItem is Named ? shortItem.inner : shortItem;
          if (lRef is Ref && sRef is Ref) {
            final ln = _refNode[lRef], sn = _refNode[sRef];
            if (ln != null && sn != null) {
              final ls = ln.component?.slot?.trim();
              final ss = sn.component?.slot?.trim();
              if (ls != null && ls.isNotEmpty && ls == ss) score += 400;
              final lc = ln.attrs['class']?.trim();
              final sc = sn.attrs['class']?.trim();
              if (lc != null && lc.isNotEmpty && lc == sc) score += 40;
              if (ln.name != null && ln.name!.isNotEmpty && ln.name == sn.name) score += 20;
              if (ln.tag == sn.tag) score += 10;
            }
          }
          return score;
        }

        final mapping = _alignUnequalList(
          longerLen: longer.length,
          shorterLen: shorter.length,
          canMatch: (i, j) => _shapeOf(longer[i], ctx, memo) == _shapeOf(shorter[j], ctx, memo),
          canSkip: (i) => longer[i] is! Cond && !_hasAnyInteractiveState(longer[i]),
          pairScore: (i, j) => scorePair(longer[i], shorter[j]),
        );
        if (mapping != null) {
          final condTest = (ownLonger == ownOn) ? attr : '!$attr';
          final merged = <X>[];
          var j = 0;
          for (var i = 0; i < longer.length; i++) {
            if (j < mapping.length && mapping[j] == i) {
              final aItem = ownLonger ? longer[i] : shorter[j];
              final bItem = ownLonger ? shorter[j] : longer[i];
              merged.add(go(aItem, bItem, ctx));
              j++;
            } else {
              final extra = longer[i];
              spent(_expanded(extra, sizes));
              merged.add(Cond(condTest, extra));
            }
          }
          onCondEmitted?.call();
          return a.rebuild(merged);
        }
        return apart();
      case (Fn a, Fn b) when a.params == b.params:
        return Fn(a.params, go(a.body, b.body, ctx));
      case (Then a, Then b) when _ownerless(a.suffix) == _ownerless(b.suffix):
        return Then(go(a.target, b.target, ctx), a.suffix);
      case (Cond a, Cond b) when _ownerless(a.test) == _ownerless(b.test):
        return a.withItem(go(a.item, b.item, ctx));
      case (Pick a, Pick b) when a.runs.map((r) => r.$1).join(',') == b.runs.map((r) => r.$1).join(','):
        return Pick([
          for (var i = 0; i < a.runs.length; i++) (a.runs[i].$1, go(a.runs[i].$2, b.runs[i].$2, ctx)),
        ], tokens);
      default:
        // A wrapper one has and the other not: round the other too, at a
        // value that does nothing (a hover background only the tabs that
        // are not selected have).
        for (final (x, y) in [(own, other), (other, own)]) {
          if (x is! Call || (y is Call && y.name == x.name) || _isParentDataWidget(y)) continue;
          final n = Emitter._neutralWrappers[x.name] ?? _neutralPaint[x.name];
          if (n == null || x.pos.isNotEmpty || x.named.keys.any((k) => k != n.$1 && k != 'child')) continue;
          final neutral = n.$2.endsWith('()') ? Call(n.$2.substring(0, n.$2.length - 2)) : Lit(n.$2);
          final wrapped = Call(x.name, named: {n.$1: neutral, 'child': y}, ctorConst: x.ctorConst)..why = x.why;
          return identical(x, own) ? go(own, wrapped, ctx) : go(wrapped, other, ctx);
        }
        return apart();
    }
  }

  /// Whether [n] has genuine source provenance (used for single-use `alone`
  /// forced landmarks under `sourceShapeOnly`).
  bool _hasSourceName(Node? n) =>
      n != null &&
      (_nameOf(n) != null ||
          _sourceNamedTags.contains(n.tag) ||
          (n.tag == 'div' && n.parent?.tag == 'dl' && _nameOf(n.parent!) != null));

  /// [g]'s uses as one widget: what differs between them its parameters.
  ///
  /// Enforces exact structural equivalence (matching inner extracted widget
  /// calls, parameter reachability, Expansion Oracle verification), bounded
  /// parameter counts (`<= _maxExtractedParams`), and non-trivial thresholds
  /// for anonymous structural groups (`>= 3` uses, `_uiWidgetCount >= 3`).
  void _share(
    List<Ref> g,
    Map<Ref, List<_Leaf>> leavesOf,
    Map<Ref, List<(X, String)>> namesOf,
    Set<String> taken, {
    bool instances = false,
    List<Ref>? family,
    bool isNamedGroup = true,
    bool allowToneHoist = false,
  }) {
    if (_hasParentDataRoot(g.first.body)) return;
    // What names it, read from [family] where given: the instances of its
    // shape with the numbers left out, whichever of them an edit takes out.
    final named = family ?? g;
    final first = leavesOf[g.first]!;
    if (g.length > 1) {
      // Every member must invoke the exact same inner extracted widgets in order
      // (excluding lifted JSX Widget slot subtrees passed from the call site).
      Set<X> slotSkipOf(Ref r) => Set<X>.identity()
        ..addAll([
          for (final l in leavesOf[r]!)
            if (l.type == 'Widget' || l.type == 'Widget?') l.x,
        ]);
      final baseCalls = _innerRefCallsSkipping(g.first.body, slotSkipOf(g.first));
      for (final r in g.skip(1)) {
        final otherCalls = _innerRefCallsSkipping(r.body, slotSkipOf(r));
        if (otherCalls.length != baseCalls.length) return;
        for (var c = 0; c < baseCalls.length; c++) {
          if (otherCalls[c] != baseCalls[c]) return;
        }
      }
    }
    // Detect explicit JSX component-scoped callbacks (`component.callbacks` matching
    // explicit descendant `Tap` leaves) so extracted components lift `VoidCallback?`
    // parameters rather than leaking them onto the screen or dropping them to `() {}`.
    final compCallbackIndices = <int>{};
    final sharedCompCallbacks = <String>{};
    if (g.every((r) => _refNode[r]?.component?.callbacks.isNotEmpty ?? false)) {
      sharedCompCallbacks.addAll(_refNode[g.first]!.component!.callbacks);
      for (final r in g.skip(1)) {
        sharedCompCallbacks.retainAll(_refNode[r]!.component!.callbacks);
      }
      for (var i = 0; i < first.length; i++) {
        if (first[i].x is! Tap) continue;
        if (!touches(g.first.body, {first[i].x: const Param('_')})) continue;
        final allMatch = g.every((r) {
          final ls = leavesOf[r]!;
          if (ls.length <= i || ls[i].x is! Tap) return false;
          final t = ls[i].x as Tap;
          return t.explicit &&
              t.type == 'VoidCallback?' &&
              _matchesComponentCallback(_refNode[r]!.component!.callbacks, t);
        });
        if (allMatch) compCallbackIndices.add(i);
      }
    }
    // Parameterize leaves that actually differ across `g` PLUS declared
    // component-scoped callback leaves (never dead constant String/SVG params).
    final differ = [
      for (var i = 0; i < first.length; i++)
        if (compCallbackIndices.contains(i) ||
            g.any((r) => leavesOf[r]!.length <= i || leavesOf[r]![i].key != first[i].key))
          i,
    ];
    String seriesOf(int i) => compCallbackIndices.contains(i)
        ? 'cb::$i::${[for (final r in g) (leavesOf[r]![i].x as Tap).role].join('|||')}'
        : '${first[i].type}::${[for (final r in g) leavesOf[r]![i].key].join('|||')}';

    // Detect boolean flags required solely by `Cond('<flag>', ...)` items emitted
    // in `_uniteByComponent` (not already parameterized via a `Sel` bool leaf).
    final condOnlyBoolFlags = <String>[];
    if (g.length > 1 && g.every(_condBoolFlags.containsKey)) {
      final selFlagRoles = {
        for (final i in differ)
          if (first[i].type == 'bool') first[i].role,
      };
      final allFlags = _condBoolFlags[g.first]!.keys.toList()..sort();
      for (final flag in allFlags) {
        if (selFlagRoles.contains(flag)) continue;
        if (!g.every((r) => _condBoolFlags[r]!.containsKey(flag))) continue;
        final vals = {for (final r in g) _condBoolFlags[r]![flag]!};
        if (vals.length >= 2 && _bodyUsesCondFlag(g.first.body, flag)) {
          condOnlyBoolFlags.add(flag);
        }
      }
    }

    // Cap extracted widget parameters at `_maxExtractedParams` (excluding
    // synthetic `--keys` guard `Key` ids when `options.keys == true` and
    // temporary internal `StateOwner` IDs that `_lowerLocalStatefulWidgets`
    // eliminates into local `State` fields immediately after extraction, while
    // budgeting for forwarded ambient/scoped state params like `hovered`).
    final distinctContentSeries = {
      for (final i in differ)
        if (first[i].owner == null && !(options.keys && first[i].role == 'id')) seriesOf(i),
    };
    final distinctOwnerSeries = {
      for (final i in differ)
        if (first[i].owner != null) seriesOf(i),
    };
    final distinctNonKeySeries = {
      for (final i in differ)
        if (!(options.keys && first[i].role == 'id' && first[i].owner == null)) seriesOf(i),
    };
    final forwardedStateParams = (options.states && _usesStates && !options.keys && !options.referenceOnly)
        ? _estimatedForwardedStateParams(g.first.body, {for (final d in _defs) d.name: d})
        : 0;
    final uiCount = _uiWidgetCount(g.first.body);

    // Detect correlated visual style palettes (Color/TextStyle/EdgeInsets/Decoration)
    // that repeat across >= 4 instances with <= half as many unique tones.
    const styleLeafTypes = {'Color', 'TextStyle', 'EdgeInsets', 'Decoration', 'BoxDecoration'};
    final styleSeriesSet = <String>{};
    final styleRepIndices = <int>[];
    for (final i in differ) {
      if (first[i].owner != null || (options.keys && first[i].role == 'id')) continue;
      if (!styleLeafTypes.contains(first[i].type)) continue;
      if (styleSeriesSet.add(seriesOf(i))) styleRepIndices.add(i);
    }
    const maxParams = _maxExtractedParams;
    var canHoistTones = false;
    if (allowToneHoist &&
        g.length >= 4 &&
        (styleRepIndices.length >= 3 ||
            (styleRepIndices.length >= 2 &&
                distinctContentSeries.length + forwardedStateParams > maxParams))) {
      final toneKeys = <String>{
        for (final r in g) [for (final i in styleRepIndices) _exprKey(leavesOf[r]![i].x)].join('|||'),
      };
      if (toneKeys.length >= 2 &&
          toneKeys.length * 2 <= g.length &&
          g.every((r) => styleRepIndices.every((i) => _isHoistableConst(leavesOf[r]![i].x)))) {
        canHoistTones = true;
      }
    }
    final effectiveContentCount =
        (canHoistTones ? distinctContentSeries.length - styleRepIndices.length + 1 : distinctContentSeries.length) +
        condOnlyBoolFlags.length;
    final hasSlotOrCallback = differ.any(
      (i) => first[i].type == 'Widget' || first[i].type == 'Widget?' || compCallbackIndices.contains(i),
    );

    final bundleContent =
        !hasSlotOrCallback &&
        condOnlyBoolFlags.isEmpty &&
        g.length > 1 &&
        effectiveContentCount + forwardedStateParams > maxParams &&
        effectiveContentCount >= 2 &&
        effectiveContentCount <= 12 &&
        1 + distinctOwnerSeries.length + forwardedStateParams <= maxParams &&
        uiCount >= 5 &&
        (g.length - 1) * uiCount >= 12 + effectiveContentCount &&
        (isNamedGroup || g.length >= 3);
    if (!bundleContent &&
        (effectiveContentCount + forwardedStateParams > maxParams ||
            (!canHoistTones && distinctNonKeySeries.length + forwardedStateParams > maxParams + 3))) {
      return;
    }

    // Anonymous structural repeats require >= 3 uses (or >= 2 when substantial
    // with uiCount >= 10), non-trivial multi-part structure, and a genuine net
    // reduction after accounting for call-site args.
    if (g.length > 1 && !isNamedGroup) {
      final uiCount = _uiWidgetCount(g.first.body);
      final substantial = uiCount >= 4 || (uiCount >= 3 && (_refNode[g.first]?.elementKids.length ?? 0) >= 2);
      final substantial2x = g.length == 2 && uiCount >= 10 && uiCount >= 10 + distinctContentSeries.length;
      if (!substantial2x &&
          (g.length < 3 || !substantial || (g.length - 1) * uiCount < 6 + distinctContentSeries.length)) {
        return;
      }
    }

    if (differ.isNotEmpty) {
      final reachableSeries = <String>{
        for (final i in differ)
          if (first[i].owner != null || touches(g.first.body, {first[i].x: const Param('_')})) seriesOf(i),
      };
      for (final i in differ) {
        if (!reachableSeries.contains(seriesOf(i))) return;
      }
    }
    final names = <int, String>{};
    final used = <String>{..._lexicalBinders(g.first.body)};
    // Reserve any `Cond`-only boolean flags upfront so leaf params never collide.
    final pendingReserve = <String>[];
    for (final flag in condOnlyBoolFlags) {
      if (!_isValidParamName(flag, used)) return;
      used.add(flag);
      pendingReserve.add(flag);
    }
    // Match varying scalar/bool/color/number leaves against authored JSX
    // `component.props` values as the highest-priority Dart parameter names.
    final jsxPropNames = _matchJsxPropNames(g, differ, leavesOf, seriesOf);
    // Leaves that are alike in every use are one parameter.
    final bySeries = <String, String>{};
    final roles = <String, Set<String>>{};
    for (final i in differ) {
      roles.putIfAbsent(first[i].role, () => {}).add(seriesOf(i));
    }
    final namingUses = g;
    final claimedCompCbs = <String>{};
    for (final i in differ) {
      final series = seriesOf(i);
      if (bySeries[series] case final p?) {
        names[i] = p;
        continue;
      }
      final role = first[i].role;
      final isWidgetSlot = first[i].type == 'Widget' || first[i].type == 'Widget?';
      String? p;
      // 1. Component-scoped JSX callback (`component.callbacks`): prefer the
      //    shared declared callback prop name (e.g. `onSelect`).
      if (compCallbackIndices.contains(i)) {
        final tapRoles = {for (final r in g) (leavesOf[r]![i].x as Tap).role};
        final alreadyClaimed = tapRoles.length == 1 && claimedCompCbs.contains(tapRoles.single);
        if (tapRoles.length == 1 && _isValidParamName(tapRoles.single, used)) {
          p = tapRoles.single;
          claimedCompCbs.add(p);
        } else if (!alreadyClaimed) {
          final avail = sharedCompCallbacks.where((cb) => !claimedCompCbs.contains(cb)).toList()..sort();
          for (final cb in avail) {
            final norm = cb.startsWith('on') && cb.length > 2 ? cb : 'on${_cap(cb)}';
            if (_isValidParamName(norm, used)) {
              p = norm;
              claimedCompCbs
                ..add(cb)
                ..add(norm);
              break;
            }
          }
        }
      }
      // 2. Authored JSX prop-value match (`<PricingCard title="Pro" price="$29" />`).
      if (p == null) {
        if (jsxPropNames[series] case final matchedProp?) {
          if (_isValidParamName(matchedProp, used, isWidgetSlot: isWidgetSlot, isJsxExplicit: true)) {
            p = matchedProp;
          }
        }
      }
      // 3. Slot parameter name (`icon`, `footer`, `child`) when lifting Widget slots.
      if (p == null && isWidgetSlot && _isValidParamName(role, used, isWidgetSlot: true)) {
        p = role;
      }
      // 4. Heuristic role / contextual naming (`priceText`, `badgeColor`),
      //    alphabetic suffix as clean fallback.
      if (p == null &&
          (roles[role]!.length > 1 || !_isValidParamName(role, used, isWidgetSlot: isWidgetSlot))) {
        for (final c in _paramNames([for (final r in namingUses) leavesOf[r]![i]], role)) {
          if (c.length <= 28 && _isValidParamName(c, used, isWidgetSlot: isWidgetSlot)) {
            p = c;
            break;
          }
        }
      }
      var name = p ?? role;
      if (!_isValidParamName(name, used, isWidgetSlot: isWidgetSlot)) {
        final baseParam = name.replaceFirst(RegExp(r'\d+$'), '');
        if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(baseParam)) {
          for (var s = 1; s <= 52; s++) {
            final cand = '$baseParam${Emitter._alphaSuffix(s)}';
            if (_isValidParamName(cand, used, isWidgetSlot: isWidgetSlot)) {
              name = cand;
              break;
            }
          }
        }
      }
      if (!_isValidParamName(name, used, isWidgetSlot: isWidgetSlot)) {
        return;
      }
      used.add(name);
      pendingReserve.add(name);
      names[i] = name;
      bySeries[series] = name;
    }
    final base = _baseName(namingUses).replaceFirst(RegExp(r'\d+$'), '');
    if (base.length < 2 || !RegExp(r'^_[A-Z]').hasMatch(base)) return;
    var name = base;
    // A name a class of the page has taken: this one is named for what it
    // holds as well (`_SeatRow`), alphabetic suffix as clean fallback.
    if (taken.contains(base)) {
      final held = _holds(namingUses, base), at = _within(namingUses, base);
      final made = options.sourceShapeOnly ? null : _madeOf(namingUses, base);
      for (final w in [
        ?held,
        ?at,
        ?made,
        if (held != null && at != null) '$at$held',
        if (made != null && at != null) '$at$made',
      ]) {
        final c = '_$w${base.substring(1)}'.replaceFirst(RegExp(r'\d+$'), '');
        if (c.length > 32 || c.length < 2) continue;
        name = c;
        if (!taken.contains(name)) break;
      }
    }
    if (taken.contains(name)) {
      for (var s = 1; s <= 52; s++) {
        final cand = '$base${Emitter._alphaSuffix(s)}';
        if (!taken.contains(cand)) {
          name = cand;
          break;
        }
      }
    }
    if (taken.contains(name) || RegExp(r'\d+$').hasMatch(name)) return;
    if (!_verifyDefExpansion(g, leavesOf, differ, names)) {
      if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
        stderr.writeln('ORACLE DECLINED _share ${page.id}: $name (${g.length} uses)');
      }
      return;
    }
    String? toneParam;
    if (canHoistTones) {
      final okToneFields = styleRepIndices.every((i) => _RepeatLoops._isLegalRecordField(names[i]!));
      if (okToneFields) {
        for (final cand in const ['tone', 'palette', 'look', 'theme']) {
          if (!used.contains(cand) && !_reservedParams.contains(cand) && !tokens.isTaken(cand)) {
            toneParam = cand;
            break;
          }
        }
      }
      if (toneParam == null) {
        // Fallback: if we depended on tone collapsing to stay within budget, bail cleanly.
        if (distinctContentSeries.length + forwardedStateParams > maxParams && !bundleContent) return;
        if (bundleContent && distinctContentSeries.length > 12) return;
      } else {
        pendingReserve.add(toneParam);
      }
    }
    String? bundleParam;
    if (bundleContent) {
      final isContent = [for (final i in differ) first[i].owner == null && !(options.keys && first[i].role == 'id')];
      for (var k = 0; k < differ.length; k++) {
        if (!isContent[k]) continue;
        final fn = names[differ[k]]!;
        if (!_RepeatLoops._isLegalRecordField(fn)) return;
      }
      for (final cand in const ['data', 'props', 'item', 'entry']) {
        if (!used.contains(cand) && cand != toneParam && !_reservedParams.contains(cand) && !tokens.isTaken(cand)) {
          bundleParam = cand;
          break;
        }
      }
      if (bundleParam == null) return;
      pendingReserve.add(bundleParam);
    }
    // Commit reserved parameter names only after full validation succeeds.
    for (final p in pendingReserve) {
      tokens.reserve(p);
    }
    taken.add(name);
    final subst = Map<X, X>.identity();
    final comments = namesOf[g.first]!;
    final silent = Set<X>.identity()
      ..addAll([
        for (var i = 0; i < comments.length; i++)
          if (named.any((r) => namesOf[r]!.length != comments.length || namesOf[r]![i].$2 != comments[i].$2))
            comments[i].$1,
      ]);
    final layer = g.first.name?.replaceAll(RegExp(r'\s+'), ' ').trim();
    final doc =
        layer != null && layer.isNotEmpty && named.every((r) => r.name?.replaceAll(RegExp(r'\s+'), ' ').trim() == layer)
        ? layer
        : null;
    final owners = {
      for (final i in differ)
        if (first[i].owner case final o?) o: names[i]!,
    };

    // Hoist unique style-tone records when `toneParam != null`.
    String? toneRecordType;
    final toneFields = <(String, String, int)>[];
    final toneConstByRef = Map<Ref, Lit>.identity();
    final styleSeriesKeys = toneParam == null ? const <String>{} : styleSeriesSet;
    if (toneParam != null) {
      final seenToneF = <String>{};
      for (final i in styleRepIndices) {
        final fn = names[i]!;
        if (seenToneF.add(fn)) toneFields.add((fn, first[i].type, i));
      }
      toneRecordType = '({${toneFields.map((f) => '${f.$2} ${f.$1}').join(', ')}})';
      final rawStem = name.replaceFirst(RegExp(r'^_+'), '');
      final toneBase = '_${rawStem[0].toLowerCase()}${rawStem.substring(1)}Tone';
      final usedToneNames = <String>{...taken, ..._libraryReservedNames()};
      String claimToneName() {
        if (!usedToneNames.contains(toneBase) && !tokens.isTaken(toneBase)) {
          usedToneNames.add(toneBase);
          return toneBase;
        }
        for (var s = 1; ; s++) {
          final cand = '$toneBase${Emitter._alphaSuffix(s)}';
          if (!usedToneNames.contains(cand) && !tokens.isTaken(cand)) {
            usedToneNames.add(cand);
            return cand;
          }
        }
      }

      final toneByKey = <String, Lit>{};
      for (final r in g) {
        final tk = [for (final (_, _, idx) in toneFields) _exprKey(leavesOf[r]![idx].x)].join('|||');
        toneConstByRef[r] = toneByKey.putIfAbsent(tk, () {
          final tn = claimToneName();
          final rec = RecordX([for (final (fn, _, idx) in toneFields) (fn, leavesOf[r]![idx].x)]);
          _toneDecls.add((tn, rec));
          return Lit(tn, k: true);
        });
      }
    }

    if (bundleParam != null) {
      final contentFields = <(String, String, int)>[];
      final seenFields = <String>{};
      final nonContentParams = <String, String>{};
      final nonContentIndices = <int>[];
      for (final i in differ) {
        final isContent = first[i].owner == null && !(options.keys && first[i].role == 'id');
        if (isContent) {
          final fn = names[i]!;
          if (toneParam != null && styleSeriesKeys.contains(seriesOf(i))) {
            subst[first[i].x] = Param('$bundleParam.$toneParam.$fn');
          } else {
            subst[first[i].x] = Param('$bundleParam.$fn');
            if (seenFields.add(fn)) contentFields.add((fn, first[i].type, i));
          }
        } else {
          final pn = names[i]!;
          subst[first[i].x] = Param(pn);
          nonContentParams[pn] = first[i].type;
          nonContentIndices.add(i);
        }
      }
      final recordParts = [
        for (final f in contentFields) '${f.$2} ${f.$1}',
        if (toneParam != null) '$toneRecordType $toneParam',
      ];
      final recordType = '({${recordParts.join(', ')}})';
      final paramsList = <(String, String)>[
        (bundleParam, recordType),
        for (final e in nonContentParams.entries) (e.key, e.value),
      ];
      _defs.add(
        _Def(
          name,
          paramsList,
          g.first.body,
          subst,
          silent,
          doc: doc,
          owners: owners,
          sources: [
            for (final r in g)
              if (_refNode[r] case final node?) node,
          ],
          roles: {bundleParam: bundleParam, for (final i in nonContentIndices) names[i]!: first[i].role},
          recordFields: {
            bundleParam: [
              for (final f in contentFields) (f.$1, f.$2, first[f.$3].role),
              if (toneParam != null) (toneParam, toneRecordType!, toneParam),
            ],
            if (toneParam != null) toneParam: [for (final f in toneFields) (f.$1, f.$2, first[f.$3].role)],
          },
        ),
      );
      for (final r in g) {
        for (final i in differ) {
          _dynamicLeaf(leavesOf[r]![i].x, first[i].role);
        }
        r.call = Call(
          name,
          named: {
            bundleParam: RecordX([
              for (final (fn, _, idx) in contentFields) (fn, leavesOf[r]![idx].x),
              if (toneParam != null) (toneParam, toneConstByRef[r]!),
            ]),
            for (final i in nonContentIndices) names[i]!: leavesOf[r]![i].x,
          },
        );
      }
      return;
    }

    if (toneParam != null) {
      final paramsMap = <String, String>{};
      final directIndices = <int>[];
      var defBody = g.first.body;
      for (final i in differ) {
        final isContent = first[i].owner == null && !(options.keys && first[i].role == 'id');
        if (isContent && styleSeriesKeys.contains(seriesOf(i))) {
          subst[first[i].x] = Param('$toneParam.${names[i]!}');
        } else {
          final pn = names[i]!;
          final slotMeta = _liftedSlotInfo[first[i].x];
          if (slotMeta != null && slotMeta.bang) {
            if (pn != slotMeta.slot) {
              defBody = _rewriteCondNullName(defBody, slotMeta.slot, pn);
            }
            subst[first[i].x] = Then(Param(pn), '!');
          } else {
            subst[first[i].x] = Param(pn);
          }
          paramsMap[pn] = first[i].type;
          directIndices.add(i);
        }
      }
      for (final flag in condOnlyBoolFlags) {
        paramsMap[flag] = 'bool';
      }
      paramsMap[toneParam] = toneRecordType!;
      _defs.add(
        _Def(
          name,
          [for (final e in paramsMap.entries) (e.key, e.value)],
          defBody,
          subst,
          silent,
          doc: doc,
          owners: owners,
          sources: [
            for (final r in g)
              if (_refNode[r] case final node?) node,
          ],
          roles: {
            for (final i in directIndices) names[i]!: first[i].role,
            for (final flag in condOnlyBoolFlags) flag: flag,
            toneParam: toneParam,
          },
          recordFields: {
            toneParam: [for (final f in toneFields) (f.$1, f.$2, first[f.$3].role)],
          },
        ),
      );
      for (final r in g) {
        for (final i in differ) {
          _dynamicLeaf(leavesOf[r]![i].x, first[i].role);
        }
        final callNamed = <String, X>{};
        for (final i in directIndices) {
          final pn = names[i]!;
          final argX = leavesOf[r]![i].x;
          if (first[i].type == 'Widget?' && argX is Lit && argX.code == 'null') continue;
          if (compCallbackIndices.contains(i) &&
              argX is Tap &&
              (argX.role == pn ||
                  (claimedCompCbs.contains(argX.role) &&
                      g.every((m) => (leavesOf[m]![i].x as Tap).role == argX.role)))) {
            continue;
          }
          callNamed[pn] = argX;
        }
        for (final flag in condOnlyBoolFlags) {
          callNamed[flag] = Lit('${_condBoolFlags[r]![flag]}');
        }
        callNamed[toneParam] = toneConstByRef[r]!;
        r.call = Call(name, named: callNamed);
      }
      return;
    }
    var defBody = g.first.body;
    for (final i in differ) {
      final pn = names[i]!;
      final slotMeta = _liftedSlotInfo[first[i].x];
      if (slotMeta != null && slotMeta.bang) {
        if (pn != slotMeta.slot) {
          defBody = _rewriteCondNullName(defBody, slotMeta.slot, pn);
        }
        subst[first[i].x] = Then(Param(pn), '!');
      } else {
        subst[first[i].x] = Param(pn);
      }
    }
    final params = <String, String>{
      for (final i in differ) names[i]!: first[i].type,
      for (final flag in condOnlyBoolFlags) flag: 'bool',
    };
    _defs.add(
      _Def(
        name,
        [for (final e in params.entries) (e.key, e.value)],
        defBody,
        subst,
        silent,
        doc: doc,
        owners: owners,
        sources: [
          for (final r in g)
            if (_refNode[r] case final node?) node,
        ],
        roles: {
          for (final i in differ) names[i]!: first[i].role,
          for (final flag in condOnlyBoolFlags) flag: flag,
        },
      ),
    );
    for (final r in g) {
      for (final i in differ) {
        _dynamicLeaf(leavesOf[r]![i].x, first[i].role);
      }
      final callNamed = <String, X>{};
      for (final i in differ) {
        final pn = names[i]!;
        final argX = leavesOf[r]![i].x;
        if (first[i].type == 'Widget?' && argX is Lit && argX.code == 'null') continue;
        if (compCallbackIndices.contains(i) &&
            argX is Tap &&
            (argX.role == pn ||
                (claimedCompCbs.contains(argX.role) &&
                    g.every((m) => (leavesOf[m]![i].x as Tap).role == argX.role)))) {
          continue;
        }
        callNamed[pn] = argX;
      }
      for (final flag in condOnlyBoolFlags) {
        callNamed[flag] = Lit('${_condBoolFlags[r]![flag]}');
      }
      r.call = Call(name, named: callNamed);
    }
  }

  /// A StateOwner whose content reads its states in the same build method
  /// builds it with its own context, under it.
  void _ownerBuilders() {
    bool reads(X x) => switch (x) {
      Call c when c.name == 'context.state' => true,
      Call c when c.name == 'StateOwner' => false,
      Call c => c.pos.any(reads) || c.named.values.any(reads),
      Ref r => r.call != null ? reads(r.call!) : reads(r.body),
      ListX l => l.items.any(reads),
      Named nm => reads(nm.inner),
      Fn f => !f.params.contains('context') && reads(f.body),
      Then t => reads(t.target),
      Pick p => p.runs.any((r) => reads(r.$2)),
      Cond c => c.test.contains("context.isOn(':") || reads(c.item),
      ForX f => (f.data != null && reads(f.data!)) || reads(f.body),
      _ => false,
    };
    final seen = Set<X>.identity();
    void visit(X x) {
      if (!seen.add(x)) return;
      switch (x) {
        case Call c:
          final child = c.named['child'];
          if (c.name == 'StateOwner' && child != null && reads(child)) {
            c.setNamed('child', null);
            c.setNamed('builder', Fn('context', child));
          }
          c.pos.forEach(visit);
          c.named.values.forEach(visit);
        case Ref r:
          visit(r.body);
        case ListX l:
          l.items.forEach(visit);
        case Named nm:
          visit(nm.inner);
        case Fn f:
          visit(f.body);
        case Then t:
          visit(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            visit(v);
          }
        case Cond c:
          visit(c.item);
        case ForX f:
          if (f.data != null) visit(f.data!);
          visit(f.body);
        default:
      }
    }

    visit(_tree!);
  }

  /// A shared widget's class name before it is made unique: one use is
  /// named for itself; uses named alike for what they share; uses named
  /// apart are items of what holds them.
  String _baseName(List<Ref> g) {
    if (g.every((r) => r.hint == g.first.hint)) {
      return '_${g.first.hint}';
    } else {
      final parents = {for (final r in g) _refNode[r]?.parent};
      final p = parents.length == 1 ? parents.first : null;
      final common = _common(g);
      return p != null && p.name != null && p.name!.trim().isNotEmpty
          ? '_${_hint(p)}Item'
          : common.length >= 3
          ? '_$common'
          : _roleOfAll(g) ?? '_${_cap(_role(_refNode[g.first]!))}Item';
    }
  }

  /// A word for what a group's uses hold, the same in each: the name of
  /// the first element in them the page names (`Seat`). Null where they
  /// hold nothing alike.
  String? _holds(List<Ref> g, String base) {
    final own = base.toLowerCase();
    final word = own.replaceAll('_', '');
    String? fresh(String? w) => w == null || own.contains(w.toLowerCase()) || w.toLowerCase().contains(word) ? null : w;
    String? of(Node n) {
      // The first element in it the page names, nearest first.
      final queue = [...n.elementKids];
      while (queue.isNotEmpty) {
        final k = queue.removeAt(0);
        if (k.pseudo != null) continue;
        if (fresh(_stableName(k)) case final w?) return w;
        queue.addAll(k.elementKids);
      }
      // Not its text: a name from a label would change with the label.
      return null;
    }

    final words = {
      for (final r in g)
        if (_refNode[r] case final n?) of(n),
    };
    if (words.length != 1 || words.single == null) return null;
    final w = _cap(words.single!);
    return w.length > 24 ? null : w;
  }

  /// A word for where a group's uses are, the same for each: the class or
  /// id of the nearest element around them that has one (`Settings`).
  /// Not a label or a heading, which an edit to the text would change.
  String? _within(List<Ref> g, String base) {
    final own = base.toLowerCase();
    final words = <String?>{};
    for (final r in g) {
      final n = _refNode[r];
      if (n == null) return null;
      String? w;
      final word = own.replaceAll('_', '');
      for (var p = n.parent; p != null && w == null; p = p.parent) {
        final name = _stableName(p);
        if (name != null && !own.contains(name.toLowerCase()) && !name.toLowerCase().contains(word)) w = name;
      }
      words.add(w);
    }
    if (words.length != 1 || words.single == null) return null;
    final w = _cap(words.single!);
    return w.length > 24 ? null : w;
  }

  /// A word for what a group's uses are made of, the same for each: the
  /// first two kinds of thing in them, through the boxes that only hold
  /// others (`IconText`).
  String? _madeOf(List<Ref> g, String base) {
    const boxes = {'block', 'frame', 'card', 'wrap', 'row', 'column', 'grid', 'group'};
    final own = base.toLowerCase();
    String? of(Node n) {
      final kinds = <String>[];
      void walk(Node m) {
        if (m.kids.any((k) => k is Run && k.text.trim().isNotEmpty) && !kinds.contains('text')) kinds.add('text');
        for (final k in m.elementKids) {
          if (kinds.length >= 2) return;
          if (k.pseudo != null) continue;
          final r = _role(k);
          if (boxes.contains(r)) {
            walk(k);
          } else if (!kinds.contains(r) && !own.contains(r.toLowerCase())) {
            kinds.add(r);
          }
        }
      }

      walk(n);
      return kinds.isEmpty ? null : kinds.take(2).map(_cap).join();
    }

    final words = {
      for (final r in g)
        if (_refNode[r] case final n?) of(n),
    };
    if (words.length != 1 || words.single == null) return null;
    final w = words.single!;
    return w.length > 24 ? null : w;
  }

  /// What the page's author calls an element: an explicit component name
  /// (JSX/design-tool provenance), else its class or id, else its layer-name.
  /// Not its label, heading or text, which an edit to the words would change.
  String? _stableName(Node n) => Emitter._words(n.component?.name) ?? _structName(n) ?? Emitter._words(n.name);

  /// An element's first class that says what it is, else its id.
  String? _structName(Node n) {
    for (final c in (n.attrs['class'] ?? '').trim().split(RegExp(r'\s+'))) {
      if (c.isNotEmpty && !_isUtility(c)) {
        if (Emitter._words(c) case final w?) return w;
      }
    }
    return Emitter._words(n.attrs['id']);
  }

  /// A class name the group's uses share: their layer-names' common
  /// leading words, else the first use's.
  String _common(List<Ref> g) {
    final words = [for (final r in g) RegExp(r'[A-Z][a-z0-9]*|[0-9]+').allMatches(r.hint).map((m) => m[0]!).toList()];
    var n = 0;
    while (n < words.first.length && words.every((w) => w.length > n && w[n] == words.first[n])) {
      n++;
    }
    var out = words.first.take(n).join();
    if (out.isEmpty) {
      // The words they end on, where they begin differently.
      var m = 0;
      while (m < words.first.length &&
          words.every((w) => w.length > m && w[w.length - 1 - m] == words.first[words.first.length - 1 - m])) {
        m++;
      }
      out = words.first.skip(words.first.length - m).join();
    }
    return RegExp(r'^[0-9]').hasMatch(out) ? '' : out;
  }

  /// Widgets nested in one build method: a use of a private widget counts
  /// one.
  int _buildDepth(X x) => switch (x) {
    Ref r => r.call != null ? 1 : _buildDepth(r.body),
    Pick p => p.runs.fold(0, (m, r) => math.max(m, _buildDepth(r.$2))),
    Cond c => _buildDepth(c.item),
    ForX f => _buildDepth(f.body),
    Named nm => _buildDepth(nm.inner),
    ListX l => l.items.fold(0, (m, i) => math.max(m, _buildDepth(i))),
    Fn f => _buildDepth(f.body),
    Sel s => math.max(_buildDepth(s.on), _buildDepth(s.off)),
    Call c =>
      1 +
          [
            for (final e in c.named.entries)
              if (e.key == 'child' || e.key == 'children' || e.value is Fn) e.value,
          ].fold(0, (m, i) => math.max(m, _buildDepth(i))),
    _ => 0,
  };

  /// Safety ceiling on nested widget expressions in any single `build()` method
  /// so pathological 100+ level DOM chains (e.g. deeply nested flex containers)
  /// never exceed Dart's parser nesting limit (`too many nested expressions`),
  /// while leaving all normal UI trees completely untouched.
  void _enforceSafeBuildDepth({int maxDepth = 64}) {
    if (_tree == null) return;
    var exceeds = _buildDepth(_tree!) > maxDepth;
    if (!exceeds) {
      for (final d in _defs) {
        if (_buildDepth(d.body) > maxDepth) {
          exceeds = true;
          break;
        }
      }
    }
    if (!exceeds) return;

    const nonWidgetCalls = {
      'TextSpan',
      'WidgetSpan',
      'TableRow',
      'InlineSpan',
      'BoxDecoration',
      'TextStyle',
      'StrutStyle',
      'EdgeInsets',
      'EdgeInsets.all',
      'EdgeInsets.only',
      'EdgeInsets.symmetric',
      'EdgeInsets.fromLTRB',
      'BoxConstraints',
      'BoxConstraints.tightFor',
      'BorderRadius.circular',
      'BorderRadius.only',
      'BorderRadius.all',
      'Border',
      'Border.all',
      'BorderSide',
      'BoxShadow',
      'Color',
      'LinearGradient',
      'RadialGradient',
      'SweepGradient',
      'Matrix4',
      'Offset',
      'Size',
    };
    final localRefRx = RegExp(r'\bwidget\.|(?<![A-Za-z0-9_.])_[a-z][A-Za-z0-9_]*\b');
    final taken = DartNames(_libraryReservedNames());
    for (final d in _defs) {
      taken.claim(d.name);
    }

    bool isSafeExtractableCall(Call c) {
      if (c is Sel) return false;
      if (_parentDataWidgets.contains(c.name) || nonWidgetCalls.contains(c.name)) return false;
      if (c.name.startsWith('context.') || c.name.contains('(')) return false;
      return c.named.containsKey('child') || c.named.containsKey('children');
    }

    X splitRoot(X root, Map<X, X> activeSubst, Set<String> forbiddenVars) {
      final forbiddenRx = forbiddenVars.isEmpty
          ? null
          : RegExp('\\b(?:${forbiddenVars.map(RegExp.escape).join('|')})\\b');
      var curRoot = root;
      for (var guard = 0; guard < 256; guard++) {
        final depthMemo = Map<X, int>.identity();
        int depthOf(X x) {
          if (depthMemo[x] case final hit?) return hit;
          final int d = switch (x) {
            Ref r => r.call != null ? 1 : depthOf(r.body),
            Pick p => p.runs.fold(0, (m, r) => math.max(m, depthOf(r.$2))),
            Cond c => depthOf(c.item),
            ForX f => depthOf(f.body),
            Named nm => depthOf(nm.inner),
            ListX l => l.items.fold(0, (m, i) => math.max(m, depthOf(i))),
            Fn f => depthOf(f.body),
            Sel s => math.max(depthOf(s.on), depthOf(s.off)),
            Call c =>
              1 +
                  [
                    for (final e in c.named.entries)
                      if (e.key == 'child' || e.key == 'children' || e.value is Fn) e.value,
                  ].fold(0, (m, i) => math.max(m, depthOf(i))),
            _ => 0,
          };
          return depthMemo[x] = d;
        }

        if (depthOf(curRoot) <= maxDepth) break;

        final closedMemo = Map<X, bool>.identity();
        bool isClosed(X x) {
          if (closedMemo[x] case final hit?) return hit;
          if (activeSubst.containsKey(x)) return closedMemo[x] = false;
          bool ok = true;
          switch (x) {
            case Param _ || Tap _:
              ok = false;
            case Lit l:
              if (!l.k) {
                if (localRefRx.hasMatch(l.code)) ok = false;
                if (ok && forbiddenRx != null && forbiddenRx.hasMatch(l.code)) ok = false;
              }
            case Cond c:
              if (localRefRx.hasMatch(c.test) || (forbiddenRx != null && forbiddenRx.hasMatch(c.test))) {
                ok = false;
              } else {
                ok = isClosed(c.item);
              }
            case ForX f:
              if (f.countExpr != null &&
                  (localRefRx.hasMatch(f.countExpr!) || (forbiddenRx != null && forbiddenRx.hasMatch(f.countExpr!)))) {
                ok = false;
              } else {
                ok = (f.data == null || isClosed(f.data!)) && isClosed(f.body);
              }
            case Ref r:
              ok = r.call != null ? isClosed(r.call!) : isClosed(r.body);
            default:
              x.visitChildren((child) {
                if (ok && !isClosed(child)) ok = false;
              });
          }
          return closedMemo[x] = ok;
        }

        // Walk down the deepest branch (without entering `ForX` or multi-param
        // `Fn` closures that bind new locals) to find a closed non-parent-data
        // widget `Call` whose subtree depth sits in `[12, maxDepth - 4]`.
        Call? pickTarget(X x) {
          if (x is Call && isSafeExtractableCall(x)) {
            final d = depthOf(x);
            if (d >= 12 && d <= maxDepth - 4 && isClosed(x)) return x;
          }
          X? deepestChild;
          var bestD = -1;
          void consider(X child) {
            final d = depthOf(child);
            if (d > bestD) {
              bestD = d;
              deepestChild = child;
            }
          }

          switch (x) {
            case Ref r:
              if (r.call == null) consider(r.body);
            case Sel s:
              consider(s.on);
              consider(s.off);
            case Call c:
              for (final e in c.named.entries) {
                if (e.key == 'child' || e.key == 'children') consider(e.value);
              }
            case ListX l:
              l.items.forEach(consider);
            case Pick p:
              for (final (_, v) in p.runs) {
                consider(v);
              }
            case Cond c:
              consider(c.item);
            case Named nm:
              consider(nm.inner);
            case Fn f when f.params.trim() == 'context' || f.params.trim() == '_':
              consider(f.body);
            default:
          }
          if (deepestChild == null || bestD < 12) return null;
          return pickTarget(deepestChild!);
        }

        final target = pickTarget(curRoot);
        if (target == null) break;

        final defName = taken.claim('_Section');
        _defs.add(_Def(defName, const [], target, const {}, const {}));
        final callExpr = Call(defName, ctorConst: target.k);

        final replMemo = Map<X, X>.identity();
        X replaceTarget(X x) {
          if (identical(x, target)) return callExpr;
          if (replMemo[x] case final hit?) return hit;
          if (x is Ref) {
            if (x.call != null) return replMemo[x] = x;
            final nb = replaceTarget(x.body);
            if (!identical(nb, x.body)) x.body = nb;
            return replMemo[x] = x;
          }
          return replMemo[x] = x.mapChildren(replaceTarget);
        }

        curRoot = replaceTarget(curRoot);
      }
      return curRoot;
    }

    _tree = splitRoot(_tree!, const {}, const {});
    for (var i = 0; i < _defs.length; i++) {
      final d = _defs[i];
      if (_buildDepth(d.body) <= maxDepth) continue;
      final forbidden = <String>{for (final (p, _) in d.params) p, ...d.owners.values};
      d.body = splitRoot(d.body, d.subst, forbidden);
    }
  }

  /// How many nodes [x] comes to with every Ref spelled out where it
  /// stands, as [_walk] reads it, counted once a node into [memo]; it stops
  /// counting past twice [_shapeCap].
  int _expanded(X x, Expando<int> memo) {
    if (memo[x] case final n?) return n;
    int sum(Iterable<X> xs) => xs.fold(1, (a, k) => math.min(a + _expanded(k, memo), 2 * _shapeCap));
    final n = switch (x) {
      Tok t when t.kind == 'd' || t.kind == 'p' => sum([t.value]),
      Call c => sum([...c.pos, ...c.named.values]),
      ListX l => sum(l.items),
      Named nm => sum([nm.inner]),
      Ref r => sum([r.body]),
      Fn f => sum([f.body]),
      Then t => sum([t.target]),
      Pick p => sum([for (final run in p.runs) run.$2]),
      Cond c => sum([c.item]),
      ForX f => sum([if (f.data != null) f.data!, f.body]),
      RecordX r => sum([for (final (_, v) in r.fields) v]),
      _ => 1,
    };
    return memo[x] = n;
  }

  static final _colorLit = RegExp(r'^Color\(0x[0-9A-Fa-f]{8}\)$');

  bool _isStateOwner(String name) => _ownerSet.contains(name) || _stateHolders.contains(name);

  /// Whether two shapes have identical auto-vs-manual popover and dialog-escape
  /// ownership across their state-owner slots (so `_uniteByAttribute`/`_uniteByComponent`
  /// never merge incompatible dismissal modes).
  bool _samePopoverModeShape(X a, X b) {
    final oa = _ownerOrder[(a, '')] ?? const <String>[];
    final ob = _ownerOrder[(b, '')] ?? const <String>[];
    final aHasSpecial = oa.any((o) => _autoPopoverOwners.contains(o) || _escapeDialogOwners.contains(o));
    final bHasSpecial = ob.any((o) => _autoPopoverOwners.contains(o) || _escapeDialogOwners.contains(o));
    if (!aHasSpecial && !bHasSpecial) return true;
    if (oa.length != ob.length) return false;
    for (var i = 0; i < oa.length; i++) {
      if (_autoPopoverOwners.contains(oa[i]) != _autoPopoverOwners.contains(ob[i])) return false;
      if (_escapeDialogOwners.contains(oa[i]) != _escapeDialogOwners.contains(ob[i])) return false;
    }
    return true;
  }

  /// [code] with each owner of states its strings name as its slot in the
  /// use [_walk] reads, a leaf of [leaves] where the use names it first.
  String _ownedSig(String code, List<_Leaf> leaves) {
    final slots = _slots;
    if (slots == null || !code.contains("'")) return code;
    String slot(String name) {
      final idx = slots.putIfAbsent(name, () {
        leaves.add(
          _Leaf(
            Lit(str(name)),
            'owner:$name',
            'String',
            _ownerParam(name),
            owner: name,
            at: _leafAt(),
            label: _linkLabel(),
          ),
        );
        return slots.length;
      });
      final popTag = _autoPopoverOwners.contains(name) ? '!auto' : (_escapeDialogOwners.contains(name) ? '!esc' : '');
      return '⟨$idx$popTag⟩';
    }

    final renames = _renames ?? const {};
    return code.replaceAllMapped(RegExp(r"'([^'\\$]*)'"), (m) {
      final body = m[1]!;
      if (_isStateOwner(body)) return slot(renames[body] ?? body);
      final parts = body.split(' ');
      var hit = false;
      for (var i = 0; i < parts.length; i++) {
        if (ownerOf(parts[i]) case (final name, final at) when _isStateOwner(name)) {
          parts[i] =
              '${parts[i].substring(0, at)}${slot(renames[name] ?? name)}${parts[i].substring(at + name.length)}';
          hit = true;
        }
      }
      return hit ? "'${parts.join(' ')}'" : m[0]!;
    });
  }

  /// Names for a parameter of a [role] others take too, the first free one
  /// wins: for where it is in every use (`priceText`), what it paints
  /// (`borderColor`), both, or two places.
  Iterable<String> _paramNames(List<_Leaf> uses, String role) sync* {
    final low = role.toLowerCase();
    final first = uses.first;
    final at = [
      for (final (d, w) in first.at.indexed)
        if (!low.contains(w.toLowerCase()) && uses.every((u) => u.at.length > d && u.at[d] == w)) w,
    ];
    final tail = role == 'text' ? '' : _cap(role);
    final kind = first.kind;
    if (first.label != null &&
        first.label!.isNotEmpty &&
        !low.contains(first.label!.toLowerCase()) &&
        uses.every((u) => u.label == first.label)) {
      yield '${first.label}$tail';
    }
    if (at.isNotEmpty) yield '${at[0]}$tail';
    if (kind != null && !low.contains(kind.toLowerCase()) && uses.every((u) => u.kind == kind)) {
      yield '$kind${_cap(role)}';
      if (at.isNotEmpty) yield '${at[0]}${_cap(kind)}${_cap(role)}';
    }
    if (at.isNotEmpty && role == 'text' && !at[0].toLowerCase().contains('text')) {
      yield '${at[0]}Text';
    }
    if (at.length > 1) yield '${at[1]}${_cap(at[0])}$tail';
    if (at.length > 2) yield '${at[2]}${_cap(at[1])}${_cap(at[0])}$tail';
  }

  /// What a colour at [ctx] paints, where it says more than a colour:
  /// `background`, `border`, `shadow`, the named argument's own word.
  static String? _kindOf(String ctx) {
    final dot = ctx.lastIndexOf('.');
    final key = dot < 0 ? '' : ctx.substring(dot + 1);
    final call = (dot < 0 ? ctx : ctx.substring(0, dot)).toLowerCase();
    if (key.isNotEmpty && !const {'color', 'value', 'text', 'child', 'style'}.contains(key)) return Emitter._words(key);
    if (call.contains('border')) return 'border';
    if (call.contains('shadow')) return 'shadow';
    if (call.contains('decoration') || call.contains('coloredbox') || call.contains('container')) return 'background';
    if (call.contains('textstyle')) return 'text';
    if (call.contains('svg') || call.contains('icon')) return 'icon';
    return null;
  }

  /// What a leaf's elements are, the nearest first and at most three: what
  /// the page calls each, else its semantic HTML tag or [_role] where that
  /// says more than a box.
  List<String> _leafAt() {
    final out = <String>[];
    for (final n in _walkIn.reversed) {
      final w = _leafWords.putIfAbsent(n, () {
        final role = _role(n);
        final w = _stableName(n) ?? _semanticLeafTags[n.tag] ?? (_boxRoles.contains(role) ? null : role);
        final bare = w?.replaceFirst(RegExp(r'\d+$'), '');
        return bare == null || bare.isEmpty ? null : bare[0].toLowerCase() + bare.substring(1);
      });
      if (w == null || out.contains(w)) continue;
      out.add(w);
      if (out.length == 3) break;
    }
    return out;
  }

  /// Names a widget's parameter may not take (Dart keywords plus all inherited
  /// `Object` / `Diagnosticable` / `DiagnosticableTree` / `Widget` / `State`
  /// members and common h2f local names).
  static const _reservedParams = {
    'activate', 'build', 'canUpdate', 'child', 'children', 'context', 'createElement', 'createState',
    'deactivate', 'debugDescribeChildren', 'debugFillProperties', 'didChangeDependencies', 'didUpdateWidget',
    'dispose', 'hashCode', 'initState', 'key', 'math', 'mounted', 'noSuchMethod', 'pictures', 'reassemble',
    'runtimeType', 'setState', 'styles', 'toDiagnosticsNode', 'toString', 'toStringDeep', 'toStringShallow',
    'toStringShort', 'widget', //
    'abstract', 'as', 'assert', 'async', 'await', 'base', 'break', 'case', 'catch', 'class', 'const', 'continue',
    'covariant', 'default', 'deferred', 'do', 'dynamic', 'else', 'enum', 'export', 'extends', 'extension',
    'external', 'factory', 'false', 'final', 'finally', 'for', 'Function', 'function', 'get', 'hide', 'if',
    'implements', 'import', 'in', 'interface', 'is', 'late', 'library', 'mixin', 'new', 'null', 'of', 'on',
    'operator', 'part', 'required', 'rethrow', 'return', 'sealed', 'set', 'show', 'static', 'super', 'switch',
    'sync', 'this', 'throw', 'true', 'try', 'typedef', 'var', 'void', 'when', 'while', 'with', 'yield',
  };

  /// Constant accessible label of the nearest `<a>` or `<button>` ancestor for
  /// naming invariant link URL parameters (`liveGalleryHref`, `sourceHref`).
  String? _linkLabel() {
    for (final n in _walkIn.reversed) {
      if (n.tag == 'a' || n.tag == 'button') {
        final raw = _few(_textOf(n));
        if (raw == null) return null;
        final w = Emitter._words(raw);
        return w != null && w.isNotEmpty && !RegExp(r'\d+$').hasMatch(w) ? w : null;
      }
    }
    return null;
  }

  static const _numericLeafRoleMap = {
    'FractionallySizedBox.widthFactor': 'widthFactor',
    'FractionallySizedBox.heightFactor': 'heightFactor',
    'SizedBox.width': 'width',
    'SizedBox.height': 'height',
    'Container.width': 'width',
    'Container.height': 'height',
    'Positioned.left': 'left',
    'Positioned.top': 'top',
    'Positioned.right': 'right',
    'Positioned.bottom': 'bottom',
    'Positioned.width': 'width',
    'Positioned.height': 'height',
    'Positioned.leftFraction': 'leftFraction',
    'Positioned.topFraction': 'topFraction',
    'Positioned.rightFraction': 'rightFraction',
    'Positioned.bottomFraction': 'bottomFraction',
    'Positioned.widthFraction': 'widthFraction',
    'Positioned.heightFraction': 'heightFraction',
    'IconSlot.size': 'size',
    'SvgPicture.string.width': 'width',
    'SvgPicture.string.height': 'height',
    'Opacity.opacity': 'opacity',
    'Transform.rotate.angle': 'angle',
    'FlexCell.mainSize': 'mainSize',
    'FlexCell.crossSize': 'crossSize',
    'FlexCell.mainSizeFraction': 'mainSizeFraction',
    'FlexCell.crossSizeFraction': 'crossSizeFraction',
    'TrackCell.width': 'width',
    'TrackCell.height': 'height',
  };

  static const _insetLeafCtx = {
    'Padding.padding',
    'Container.padding',
    'Container.margin',
    'FlexCell.margin',
    'FlexCell.frame',
  };

  void _walk(X x, StringBuffer sig, List<_Leaf> leaves, String ctx, [List<(X, String)>? names]) {
    void leaf(X x, String key, String type, String role, {String? label}) {
      sig.write('¤');
      leaves.add(
        _Leaf(
          x,
          key,
          type,
          _darkSide ? (role.isEmpty ? 'darkFlag' : 'dark${role[0].toUpperCase()}${role.substring(1)}') : role,
          at: _leafAt(),
          kind: _kindOf(ctx),
          label: label,
        ),
      );
    }

    switch (x) {
      case Tap t:
        // Under sourceShapeOnly, identical no-op taps (`() {}`) are invariant
        // literals rather than per-instance parameters.
        leaf(t, options.sourceShapeOnly ? 'tap:${t.args}' : 'tap:${t.id}:${t.args}', t.type, t.role);
      case Lit l:
        if (_liftedSlotInfo[l] case final slotInfo?) {
          leaf(l, 'slot:null', 'Widget?', slotInfo.slot);
          return;
        }
        final c = l.code;
        if (_colorLit.hasMatch(c)) {
          leaf(l, c, 'Color', 'color');
        } else if (c.startsWith("'") && (ctx == 'Text' || ctx == 'TextSpan.text' || ctx == 'InlineText')) {
          leaf(l, c, 'String', 'text');
        } else if (c.startsWith("'") && (ctx == 'HtmlTextInput.initialValue' || ctx == 'HtmlTextInput.placeholder')) {
          leaf(l, c, 'String', ctx == 'HtmlTextInput.placeholder' ? 'placeholder' : 'initialValue');
        } else if (c.startsWith("'") && ctx == 'IconSlot') {
          leaf(l, c, 'String', 'icon');
        } else if (CrossScreenFactorer._iconDataRx.hasMatch(c)) {
          leaf(l, c, 'IconData', 'icon');
        } else if (_ownedSig(c, leaves) case final owned when owned != c) {
          sig.write(owned);
        } else if (c.startsWith("'") && (ctx == 'Key' || ctx == 'StateOwner.id')) {
          leaf(l, c, 'String', 'id');
        } else if (c.startsWith("'") && ctx == 'pictures') {
          leaf(l, c, 'String', 'picture');
        } else if (c.startsWith("'") &&
            (ctx == 'HtmlRequest.link.uri' || ctx == 'HtmlRequest.form.uri' || ctx == 'RouteScope.go')) {
          leaf(l, c, 'String', ctx == 'RouteScope.go' ? 'route' : 'href', label: _linkLabel());
        } else if (c.startsWith("'") && ctx == 'HtmlRequest.link.download') {
          leaf(l, c, 'String', 'download', label: _linkLabel());
        } else if (c.startsWith("'") && (ctx == 'HtmlRequest.link.target' || ctx == 'HtmlRequest.form.target')) {
          leaf(l, c, 'String', 'target', label: _linkLabel());
        } else if (c.startsWith("'") && (ctx == 'HtmlLink.label' || ctx == 'Semantics.label')) {
          leaf(l, c, 'String', 'ariaLabel');
        } else if (c.startsWith("'") && (ctx == 'Image.semanticLabel' || ctx == 'SvgPicture.string.semanticsLabel')) {
          leaf(l, c, 'String', 'alt');
        } else if ((ctx == 'Compressible.natural' || ctx == 'Compressible.naturalHeight') &&
            double.tryParse(c) != null) {
          leaf(l, c, 'double', ctx == 'Compressible.natural' ? 'naturalWidth' : 'naturalHeight');
        } else if (double.tryParse(c) != null && _numericLeafRoleMap.containsKey(ctx)) {
          leaf(l, c, 'double', _numericLeafRoleMap[ctx]!);
        } else if (int.tryParse(c) != null && (ctx == 'TableBand.row' || ctx == 'TableSlot.row')) {
          leaf(l, c, 'int', 'row');
        } else if (c == 'EdgeInsets.zero' && _insetLeafCtx.contains(ctx)) {
          leaf(l, '‹0,0,0,0›', 'EdgeInsets', ctx.endsWith('.margin') ? 'margin' : 'padding');
        } else if (ctx == 'StateOwner.localToggle' && (c == 'true' || c == 'false')) {
          leaf(l, c, 'bool', 'initialChecked');
        } else if (ctx == 'SvgPicture.string' && RegExp(r'^_svg\d+$').hasMatch(c)) {
          leaf(l, c, 'String', 'svg');
        } else {
          sig.write(c);
        }
      case Tok t:
        if (t.kind == 'c') {
          leaf(t, t.key, 'Color', 'color');
        } else if (t.kind == 't' && t.key.startsWith('TextStyle(')) {
          leaf(t, t.key, 'TextStyle', 'style');
        } else if (t.kind == 'p' &&
            _insetLeafCtx.contains(ctx) &&
            t.value is Call &&
            _insetSides(t.value as Call) != null &&
            t.value.k) {
          leaf(
            t,
            '‹${_insetSides(t.value as Call)!.join(',')}›',
            'EdgeInsets',
            ctx.endsWith('.margin') ? 'margin' : 'padding',
          );
        } else if (t.kind == 'd' || t.kind == 'p') {
          // A shared decoration or inset is its structure here: the colours
          // in it may differ between uses of one widget.
          _walk(t.value, sig, leaves, ctx, names);
        } else {
          sig
            ..write('T{')
            ..write(t.key)
            ..write('}');
        }
      case Sel s:
        sig.write('?(');
        leaf(s.flag, s.flag.render(false), 'bool', s.attr);
        // The other use's branch with its owners of states named as this
        // use's are.
        void side(X x, bool other) {
          final prev = _renames;
          if (other && s.renames.isNotEmpty) {
            _renames = {...?prev, for (final e in s.renames.entries) e.key: prev?[e.value] ?? e.value};
          }
          _walk(x, sig, leaves, ctx, names);
          _renames = prev;
        }

        side(s.on, s.otherOn);
        sig.write(':');
        side(s.off, !s.otherOn);
        sig.write(')');
      case Call c when c.name == darkScheme:
        // What the dark scheme gives is named for it: `darkColor`.
        sig.write('dark(');
        _walk(c.pos[0], sig, leaves, ctx, names);
        sig.write(':');
        final prev = _darkSide;
        _darkSide = true;
        _walk(c.pos[1], sig, leaves, ctx, names);
        _darkSide = prev;
        sig.write(')');
      case Call c when c.name == paletteColorCall && c.pos.length >= 3:
        // Keep the CSS var key in `pos[0]` opaque (never parameterize it);
        // compare and walk only the light/dark color arms.
        sig.write('pal(');
        _walk(c.pos[1], sig, leaves, ctx, names);
        sig.write(':');
        final prev = _darkSide;
        _darkSide = true;
        _walk(c.pos[2], sig, leaves, ctx, names);
        _darkSide = prev;
        sig.write(')');
      case Call c
          when (c.name == 'context.state' || c.name == 'context.stateOf') && c.pos.length >= 2 && c.pos.last is MapX:
        final pushed = c.sourceNode is Node;
        if (pushed) _walkIn.add(c.sourceNode! as Node);
        sig
          ..write(c.name)
          ..write('(');
        for (var i = 0; i < c.pos.length; i++) {
          final argCtx = i >= c.pos.length - 2 ? ctx : c.name;
          _walk(c.pos[i], sig, leaves, argCtx, names);
          sig.write(',');
        }
        for (final e in c.named.entries) {
          sig
            ..write(e.key)
            ..write(':');
          _walk(e.value, sig, leaves, '${c.name}.${e.key}', names);
          sig.write(',');
        }
        sig.write(')');
        if (pushed) _walkIn.removeLast();
      case Call c when c.name == 'Size' && ctx == 'SnappedPicture.natural' && c.k:
        leaf(c, _exprKey(c), 'Size', 'naturalSize');
      case Call c when _insetSides(c) != null:
        if (c.k && _insetLeafCtx.contains(ctx)) {
          leaf(c, '‹${_insetSides(c)!.join(',')}›', 'EdgeInsets', ctx.endsWith('.margin') ? 'margin' : 'padding');
        } else {
          // An inset by its sides, whichever constructor writes it: an edit
          // to a side changes its numbers, never its shape.
          sig.write('‹${_insetSides(c)!.join(',')}›');
        }
      case Call c when c.name.isEmpty && c.pos.length == 1 && c.named.isEmpty:
        sig.write('(');
        _walk(c.pos.single, sig, leaves, ctx, names);
        sig.write(')');
      case Call c:
        final pushed = c.sourceNode is Node;
        if (pushed) _walkIn.add(c.sourceNode! as Node);
        final def = _walkDefsByName?[c.name];
        const defScalarTypes = {
          'String',
          'Color',
          'TextStyle',
          'bool',
          'double',
          'int',
          'Size',
          'IconData',
          'EdgeInsets',
        };
        void walkDefArg(X val, String pType, String role) {
          final baseType = pType.endsWith('?') ? pType.substring(0, pType.length - 1) : pType;
          final isLeafVal =
              val is Lit ||
              val is Tok ||
              (val is Call &&
                  val.k &&
                  (baseType == 'Color' || baseType == 'TextStyle' || baseType == 'EdgeInsets' || baseType == 'Size'));
          if (defScalarTypes.contains(baseType) && isLeafVal && !(val is Lit && val.code == 'null')) {
            leaf(val, _exprKey(val), pType, role);
          } else {
            _walk(val, sig, leaves, '${c.name}.$role', names);
          }
        }

        sig
          ..write(c.name)
          ..write('(');
        for (final p in c.pos) {
          _walk(p, sig, leaves, c.name, names);
          sig.write(',');
        }
        final defParamTypes = def == null ? null : {for (final p in def.params) p.$1: p.$2};
        for (final e in c.named.entries) {
          sig
            ..write(e.key)
            ..write(':');
          if (def != null && defParamTypes != null && defParamTypes.containsKey(e.key)) {
            if (def.recordFields[e.key] case final fields? when e.value is RecordX) {
              final rx = e.value as RecordX;
              final fieldTypeMap = {for (final f in fields) f.$1: (f.$2, f.$3)};
              sig.write('Rec(');
              for (final (fk, fv) in rx.fields) {
                sig
                  ..write(fk)
                  ..write(':');
                if (fieldTypeMap[fk] case (final ft, final fr)?) {
                  walkDefArg(fv, ft, fr);
                } else {
                  _walk(fv, sig, leaves, '${c.name}.${e.key}.$fk', names);
                }
                sig.write(',');
              }
              sig.write(')');
            } else {
              walkDefArg(e.value, defParamTypes[e.key]!, def.roles[e.key] ?? e.key);
            }
          } else {
            _walk(e.value, sig, leaves, '${c.name}.${e.key}', names);
          }
          sig.write(',');
        }
        sig.write(')');
        if (pushed) _walkIn.removeLast();
      case ListX l:
        sig.write(l is MapX ? '{${l.keys.map((k) => _ownedSig(str(k), leaves)).join('|')}' : '[');
        for (final i in l.items) {
          _walk(i, sig, leaves, ctx, names);
          sig.write(',');
        }
        sig.write(']');
      case Named nm:
        // A comment is not the shape: uses that differ in it are one widget.
        sig.write('//');
        names?.add((nm, nm.name));
        _walk(nm.inner, sig, leaves, ctx, names);
      case Ref r:
        if (_liftedSlotInfo[r] case final slotInfo?) {
          leaf(r, 'slot:${_wholeTreeKey(r)}', slotInfo.nullable ? 'Widget?' : 'Widget', slotInfo.slot);
          return;
        }
        if (_walkDefsByName != null && r.call != null) {
          final n = _refNode[r];
          if (n != null) _walkIn.add(n);
          _walk(r.call!, sig, leaves, ctx, names);
          if (n != null) _walkIn.removeLast();
          return;
        }
        sig.write('R(');
        if (r.name != null) names?.add((r, r.name!));
        final n = _refNode[r];
        if (n != null) _walkIn.add(n);
        _walk(r.body, sig, leaves, ctx, names);
        if (n != null) _walkIn.removeLast();
        sig.write(')');
      case Fn f:
        sig
          ..write('Fn(')
          ..write(f.params)
          ..write(')');
        _walk(f.body, sig, leaves, ctx, names);
      case Then t:
        final targetCtx = (t.suffix.startsWith(' * box.maxWidth') || t.suffix.startsWith(' * box.maxHeight'))
            ? '${ctx}Fraction'
            : ctx;
        _walk(t.target, sig, leaves, targetCtx, names);
        sig.write(_ownedSig(t.suffix, leaves));
      case Param p:
        sig.write(p.name);
      case Pick p:
        // Collect leaves across responsive runs so repeated responsive
        // components unify cleanly (verified by the expansion oracle).
        sig.write('P[');
        for (final (from, v) in p.runs) {
          sig.write('$from:');
          _walk(v, sig, leaves, ctx, names);
          sig.write(',');
        }
        sig.write(']');
      case Cond c:
        sig
          ..write('C(')
          ..write(_ownedSig(c.test, leaves))
          ..write(')');
        _walk(c.item, sig, leaves, ctx, names);
      case ForX f:
        sig
          ..write('F(')
          ..write(f.count ?? f.binder)
          ..write(')');
        if (f.data != null) _walk(f.data!, sig, leaves, ctx, names);
        _walk(f.body, sig, leaves, ctx, names);
      case RecordX r:
        sig.write('(');
        for (final (k, v) in r.fields) {
          sig
            ..write(k)
            ..write(':');
          _walk(v, sig, leaves, ctx, names);
          sig.write(',');
        }
        sig.write(')');
    }
  }

  /// Top-level callback hooks declared in `placeholders.dart` that are pre-seeded
  /// into `tokens.namespace` but never referenced directly inside emitted widget
  /// bodies (which instantiate `IconSlot`/`StatusBarSlot`/etc.). Allowing them as
  /// explicit JSX prop or slot fields (`final Widget icon;`) never shadows any
  /// token or referenced symbol.
  static const _unreferencedPlaceholderCallbacks = {'icon', 'statusBar', 'tabBar', 'homeIndicator'};

  /// Validates a candidate Dart parameter name, permitting `child` specifically
  /// for lifted Flutter `Widget` / `Widget?` slot parameters, and permitting
  /// unreferenced placeholder callback names (such as `icon`) for explicit JSX
  /// slots/props when no CSS custom property claims that name.
  bool _isValidParamName(String name, Set<String> used, {bool isWidgetSlot = false, bool isJsxExplicit = false}) {
    if (name.isEmpty ||
        !RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(name) ||
        RegExp(r'\d+$').hasMatch(name) ||
        used.contains(name)) {
      return false;
    }
    final allowPlaceholderCb =
        (isWidgetSlot || isJsxExplicit) &&
        _unreferencedPlaceholderCallbacks.contains(name) &&
        !tokens.colorRoles.containsValue(name);
    if (!allowPlaceholderCb && tokens.isTaken(name)) return false;
    if (isWidgetSlot && name == 'child') return true;
    return !_reservedParams.contains(name);
  }

  /// Inner extracted widget calls in walk order, skipping lifted JSX slot nodes
  /// whose subtrees are passed at the call site rather than inside the body.
  static List<String?> _innerRefCallsSkipping(X root, Set<X> skip) {
    final out = <String?>[];
    void walk(X x) {
      if (skip.contains(x)) return;
      switch (x) {
        case Ref r:
          out.add(r.call?.name);
          if (r.call == null) walk(r.body);
        case Call c:
          c.pos.forEach(walk);
          c.named.values.forEach(walk);
        case ListX l:
          l.items.forEach(walk);
        case Named nm:
          walk(nm.inner);
        case Fn f:
          walk(f.body);
        case Then t:
          walk(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v);
          }
        case Cond c:
          walk(c.item);
        case ForX f:
          if (f.data != null) walk(f.data!);
          walk(f.body);
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v);
          }
        default:
      }
    }

    walk(root);
    return out;
  }

  static bool _matchesComponentCallback(List<String> callbacks, Tap tap) {
    for (final cb in callbacks) {
      final norm = cb.startsWith('on') && cb.length > 2 ? cb : 'on${_cap(cb)}';
      if (cb == tap.role || norm == tap.role) return true;
    }
    return false;
  }

  static String _slotParamName(String rawSlot) => rawSlot == 'children' ? 'child' : (Emitter._words(rawSlot) ?? 'slot');

  /// Whether [root] contains any interactive CSS state / StateOwner machinery
  /// that could turn an extracted component into a `StatefulWidget` or capture
  /// component-internal state owners.
  bool _hasAnyInteractiveState(X root) {
    var found = false;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (found || !seen.add(x)) return;
      switch (x) {
        case Ref r:
          walk(r.call ?? r.body);
        case Sel s:
          if (s.renames.isNotEmpty) {
            found = true;
            return;
          }
          walk(s.flag);
          walk(s.on);
          walk(s.off);
        case Call c:
          if (c.name == 'StateOwner' ||
              c.name == 'StateToggle' ||
              c.name == 'CssStates' ||
              c.name == 'context.state' ||
              c.name == 'context.stateOf' ||
              c.name == 'context.isOn' ||
              c.name == 'context.keyframes') {
            found = true;
            return;
          }
          c.pos.forEach(walk);
          c.named.values.forEach(walk);
        case Lit l:
          if (l.code.contains("'") && _ownerSet.isNotEmpty) {
            for (final m in RegExp(r"'([^'\\$]*)'").allMatches(l.code)) {
              final body = m[1]!;
              final hasOwner =
                  _isStateOwner(body) ||
                  body.split(' ').any((part) {
                    final o = ownerOf(part);
                    return o != null && _isStateOwner(o.$1);
                  });
              if (hasOwner) {
                found = true;
                return;
              }
            }
          }
        case Cond c:
          if (c.test.contains('context.isOn(')) {
            found = true;
            return;
          }
          walk(c.item);
        case ListX l:
          l.items.forEach(walk);
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v);
          }
        case Named nm:
          walk(nm.inner);
        case Fn f:
          walk(f.body);
        case Then t:
          walk(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v);
          }
        case ForX f:
          if (f.data != null) walk(f.data!);
          walk(f.body);
        case Tok t:
          walk(t.value);
        case Param _ || Tap _:
      }
    }

    walk(root);
    return found;
  }

  /// Checks that a slot subtree [x] can safely be passed as a `Widget` / `Widget?`
  /// argument from the call site without capturing component-local binders or
  /// state owners.
  bool _isJsxSlotLiftable(X x, Set<String> enclosingBinders) {
    if (_hasParentDataRoot(x)) return false;
    if (_hasAnyInteractiveState(x)) return false;
    if (enclosingBinders.isEmpty) return true;
    final rx = RegExp('\\b(?:${enclosingBinders.map(RegExp.escape).join('|')})\\b');
    var ok = true;
    final seen = Set<X>.identity();
    void walk(X n, Set<String> shadowed) {
      if (!ok || !seen.add(n)) return;
      switch (n) {
        case Param p:
          final root = p.name.split('.').first;
          if (enclosingBinders.contains(root) && !shadowed.contains(root)) ok = false;
        case Lit l:
          if (!l.k && l.stringValue == null) {
            final code = stripDartStringsAndComments(l.code);
            for (final m in rx.allMatches(code)) {
              if (!shadowed.contains(m[0]!)) {
                ok = false;
                return;
              }
            }
          }
        case Ref r:
          walk(r.call ?? r.body, shadowed);
        case Sel s:
          walk(s.flag, shadowed);
          walk(s.on, shadowed);
          walk(s.off, shadowed);
        case Call c:
          for (final p in c.pos) {
            walk(p, shadowed);
          }
          for (final v in c.named.values) {
            walk(v, shadowed);
          }
        case ListX l:
          for (final i in l.items) {
            walk(i, shadowed);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v, shadowed);
          }
        case Named nm:
          walk(nm.inner, shadowed);
        case Fn f:
          final next = {...shadowed, ..._extractFnParamNames(f.params)};
          walk(f.body, next);
        case Then t:
          walk(t.target, shadowed);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v, shadowed);
          }
        case Cond c:
          walk(c.item, shadowed);
        case ForX f:
          if (f.data != null) walk(f.data!, shadowed);
          walk(f.body, {...shadowed, f.binder});
        case Tok t:
          walk(t.value, shadowed);
        case Tap _:
      }
    }

    walk(x, const {});
    return ok;
  }

  static bool _isGapSpacer(X x) {
    final inner = x is Named ? x.inner : x;
    if (inner is! Call || inner.name != 'SizedBox' || inner.pos.isNotEmpty) return false;
    if (inner.named.containsKey('child')) return false;
    return inner.named.keys.isNotEmpty && inner.named.keys.every((k) => k == 'width' || k == 'height');
  }

  static const _nullableChildWidgets = {
    'Container',
    'SizedBox',
    'Padding',
    'DecoratedBox',
    'Align',
    'Center',
    'ColoredBox',
    'ConstrainedBox',
    'ClipRRect',
    'ClipRect',
    'Opacity',
    'Transform',
    'Semantics',
    'ExcludeSemantics',
    'GestureDetector',
    'MouseRegion',
    'CssBox',
    'FlexCell',
    'TrackCell',
  };

  /// Collects direct JSX slot `Ref`s belonging to component instance [compRoot],
  /// stopping at slot roots and at nested child components so inner components'
  /// own slots are never attributed to the outer component.
  List<({Ref ref, String slot, Set<String> binders})> _collectComponentSlotRefs(Ref compRoot) {
    final out = <({Ref ref, String slot, Set<String> binders})>[];
    final seen = Set<X>.identity();
    void walk(X x, Set<String> binders, {required bool isRoot}) {
      if (!seen.add(x)) return;
      switch (x) {
        case Ref r:
          if (!isRoot) {
            final node = _refNode[r];
            final slot = node?.component?.slot?.trim();
            if (slot != null && slot.isNotEmpty) {
              out.add((ref: r, slot: slot, binders: Set<String>.of(binders)));
              return;
            }
            final comp = node?.component?.name?.trim();
            if (comp != null && comp.isNotEmpty) return;
          }
          walk(r.call ?? r.body, binders, isRoot: false);
        case Sel s:
          walk(s.on, binders, isRoot: false);
          walk(s.off, binders, isRoot: false);
        case Call c:
          for (final p in c.pos) {
            walk(p, binders, isRoot: false);
          }
          for (final v in c.named.values) {
            walk(v, binders, isRoot: false);
          }
        case ListX l:
          for (final i in l.items) {
            walk(i, binders, isRoot: false);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v, binders, isRoot: false);
          }
        case Named nm:
          walk(nm.inner, binders, isRoot: false);
        case Fn f:
          final next = {...binders, ..._extractFnParamNames(f.params)};
          walk(f.body, next, isRoot: false);
        case Then t:
          walk(t.target, binders, isRoot: false);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v, binders, isRoot: false);
          }
        case Cond c:
          walk(c.item, binders, isRoot: false);
        case ForX f:
          if (f.data != null) walk(f.data!, binders, isRoot: false);
          walk(f.body, {...binders, f.binder}, isRoot: false);
        case Tok t:
          walk(t.value, binders, isRoot: false);
        case Lit _ || Param _ || Tap _:
      }
    }

    walk(compRoot, const {}, isRoot: true);
    return out;
  }

  /// Prepares JSX `data-h2f-slot` subtrees across instances [rs] of the same
  /// explicit component for lifting into `Widget` (mandatory varying slot) or
  /// `Widget?` (optional slot present in some instances and absent in others).
  void _prepareComponentSlots(
    List<Ref> rs,
    List<({Map<Ref, Map<Ref, X>> prevByRoot, String condIdent})> condHistory,
  ) {
    final slotsByRef = Map<Ref, List<({Ref ref, String slot, Set<String> binders})>>.identity();
    final slotNames = <String>[];
    final seenSlotNames = <String>{};
    for (final r in rs) {
      final list = _collectComponentSlotRefs(r);
      slotsByRef[r] = list;
      for (final item in list) {
        if (seenSlotNames.add(item.slot)) slotNames.add(item.slot);
      }
    }
    if (slotNames.isEmpty) return;

    for (final slotName in slotNames) {
      // Never lift an inherited inner wrapper's `children` slot (e.g.
      // `SurfaceCard`'s `children` inside `FeatureCard > SurfaceCard`) as
      // the outer domain component's own `Widget child` slot.
      if (slotName == 'children' && rs.any((r) => (_refNode[r]?.component?.chain.length ?? 0) > 1)) {
        continue;
      }
      final perRef = <Ref, List<({Ref ref, String slot, Set<String> binders})>>{};
      final withSlot = <Ref>[];
      final withoutSlot = <Ref>[];
      for (final r in rs) {
        final hits = [for (final s in slotsByRef[r]!) if (s.slot == slotName) s];
        perRef[r] = hits;
        if (hits.isNotEmpty) {
          withSlot.add(r);
        } else {
          withoutSlot.add(r);
        }
      }

      if (withSlot.isNotEmpty && withoutSlot.isNotEmpty) {
        // Optional slot (`Widget?`): require single occurrence per present instance
        // and stateless component instances so `Cond('<slot> != null', ...)` is safe.
        if (!withSlot.every((r) => perRef[r]!.length == 1)) continue;
        if (rs.any((r) => _hasAnyInteractiveState(r.body))) continue;
        if (!withSlot.every((r) => _isJsxSlotLiftable(perRef[r]!.single.ref, perRef[r]!.single.binders))) {
          continue;
        }
        final slotRefByInstance = Map<Ref, Ref>.identity();
        for (final r in withSlot) {
          slotRefByInstance[r] = perRef[r]!.single.ref;
        }
        _alignOptionalSlotInGroup(rs, withSlot, withoutSlot, slotName, slotRefByInstance, condHistory);
        continue;
      }

      // Mandatory slot present in all instances (`Widget`).
      final occCount = perRef[rs.first]!.length;
      if (occCount == 0 || !rs.every((r) => perRef[r]!.length == occCount)) continue;
      for (var occ = 0; occ < occCount; occ++) {
        final entries = [for (final r in rs) perRef[r]![occ]];
        if (!entries.every((e) => _isJsxSlotLiftable(e.ref, e.binders))) continue;
        final digests = {for (final e in entries) _wholeTreeKey(e.ref)};
        if (digests.length <= 1) continue; // Invariant across all instances.
        final shapes = {for (final e in entries) _shapeOf(e.ref, '', {})};
        var shouldLift = shapes.length > 1 || slotName != 'children';
        if (!shouldLift && slotName == 'children') {
          final isDirectComponent = rs.every((r) => (_refNode[r]?.component?.chain.length ?? 0) <= 1);
          if (isDirectComponent && !_slotMatchedByScalarProp(rs, [for (final e in entries) e.ref])) {
            shouldLift = true;
          }
        }
        if (!shouldLift) continue;
        final pName = _slotParamName(slotName);
        for (final e in entries) {
          _liftedSlotInfo[e.ref] = (slot: pName, nullable: false, bang: false);
        }
      }
    }
  }

  /// Whether [slotRefs]' sole varying text leaf matches a scalar prop on [rs]
  /// (so wrapper components passing `{title}` as inner `children` keep `String title`).
  bool _slotMatchedByScalarProp(List<Ref> rs, List<Ref> slotRefs) {
    final texts = <String>[];
    for (final s in slotRefs) {
      final n = _refNode[s];
      if (n == null) return false;
      final t = _textOf(n).trim().replaceAll(RegExp(r'\s+'), ' ');
      if (t.isEmpty) return false;
      texts.add(t);
    }
    final keys = _refNode[rs.first]?.component?.props.keys ?? const <String>[];
    for (final k in keys) {
      var allMatch = true;
      for (var i = 0; i < rs.length; i++) {
        final pv = _refNode[rs[i]]?.component?.props[k];
        if (pv is! String || pv.trim().replaceAll(RegExp(r'\s+'), ' ') != texts[i]) {
          allMatch = false;
          break;
        }
      }
      if (allMatch) return true;
    }
    return false;
  }

  static bool _containsRefIdentity(X root, Ref target) {
    if (identical(root, target)) return true;
    var hit = false;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (hit || !seen.add(x)) return;
      if (identical(x, target)) {
        hit = true;
        return;
      }
      if (x is Ref) {
        walk(x.call ?? x.body);
        return;
      }
      if (x is Sel) {
        walk(x.flag);
        walk(x.on);
        walk(x.off);
        return;
      }
      for (final k in _kids(x)) {
        walk(k);
      }
    }

    walk(root);
    return hit;
  }

  /// Replaces [target] inside [root] with [replacement], copying only the spine
  /// along the path (so sibling/unrelated subtrees keep exact identity).
  static X _replaceRefInExpr(X root, Ref target, X replacement) {
    X walk(X x) {
      if (identical(x, target)) return replacement;
      if (x is Ref) {
        if (x.call != null) return x;
        final nb = walk(x.body);
        return identical(nb, x.body)
            ? x
            : Ref(
                nb,
                hint: x.hint,
                forced: x.forced,
                name: x.name,
                id: x.id,
                extractable: x.extractable,
                pinned: x.pinned,
                paintBoundary: x.paintBoundary,
              );
      }
      return x.mapChildren(walk);
    }

    return walk(root);
  }

  /// Aligns an optional JSX slot (`Widget?`) that is present in [withSlot]
  /// instances and omitted in [withoutSlot] instances, either inside a `ListX`
  /// (`children: [..., if (slot != null) ...]`) or as a nullable `child:` arg.
  void _alignOptionalSlotInGroup(
    List<Ref> rs,
    List<Ref> withSlot,
    List<Ref> withoutSlot,
    String slotName,
    Map<Ref, Ref> slotRefByInstance,
    List<({Map<Ref, Map<Ref, X>> prevByRoot, String condIdent})> condHistory,
  ) {
    final paramName = _slotParamName(slotName);
    if (!_isValidParamName(paramName, const {}, isWidgetSlot: true)) return;

    final repWith = withSlot.first;
    final repSlot = slotRefByInstance[repWith]!;
    final repWithout = withoutSlot.first;

    // Locate the container path from `repWith.body` to the `ListX` or nullable-child
    // `Call` hosting `repSlot`, and align every `withSlot` and `withoutSlot` body.
    final prevBodies = Map<Ref, X>.identity()..addAll({for (final r in rs) r: r.body});
    final newSlotEntries = <X, ({String slot, bool nullable, bool bang})>{};
    var aligned = false;

    X? alignPair(
      X withExpr,
      X withoutExpr,
      Ref targetSlot, {
      required bool returnWith,
      required bool recordMeta,
    }) {
      switch ((withExpr, withoutExpr)) {
        case (Ref a, Ref b) when a.call == null && b.call == null:
          final inner = alignPair(a.body, b.body, targetSlot, returnWith: returnWith, recordMeta: recordMeta);
          if (inner == null) return null;
          return Ref(
            inner,
            hint: (returnWith ? a : b).hint,
            forced: (returnWith ? a : b).forced,
            name: (returnWith ? a : b).name,
            id: (returnWith ? a : b).id,
            extractable: (returnWith ? a : b).extractable,
            pinned: (returnWith ? a : b).pinned,
            paintBoundary: (returnWith ? a : b).paintBoundary,
          );
        case (Named a, Named b):
          final inner = alignPair(a.inner, b.inner, targetSlot, returnWith: returnWith, recordMeta: recordMeta);
          if (inner == null) return null;
          return Named((returnWith ? a : b).name, inner);
        case (Call a, Call b) when a.name == b.name && a.pos.length == b.pos.length:
          // Case 1: Single-child nullable container (`child: slot` vs omitted `child`).
          if (_nullableChildWidgets.contains(a.name) &&
              a.named.containsKey('child') &&
              !b.named.containsKey('child') &&
              identical(a.named['child'], targetSlot)) {
            if (recordMeta) {
              newSlotEntries[targetSlot] = (slot: paramName, nullable: true, bang: false);
            }
            if (returnWith) return a;
            final nullLit = Lit('null');
            if (recordMeta) {
              newSlotEntries[nullLit] = (slot: paramName, nullable: true, bang: false);
            }
            return b.rebuild(named: {...b.named, 'child': nullLit});
          }
          // Recurse into whichever single named/pos arg contains `targetSlot`.
          for (var i = 0; i < a.pos.length; i++) {
            if (_containsRefIdentity(a.pos[i], targetSlot)) {
              final next = alignPair(a.pos[i], b.pos[i], targetSlot, returnWith: returnWith, recordMeta: recordMeta);
              if (next == null) return null;
              final base = returnWith ? a : b;
              final nextPos = List<X>.of(base.pos)..[i] = next;
              return base.rebuild(pos: nextPos);
            }
          }
          for (final k in a.named.keys) {
            if (b.named.containsKey(k) && _containsRefIdentity(a.named[k]!, targetSlot)) {
              final next = alignPair(a.named[k]!, b.named[k]!, targetSlot, returnWith: returnWith, recordMeta: recordMeta);
              if (next == null) return null;
              final base = returnWith ? a : b;
              return base.rebuild(named: {...base.named, k: next});
            }
          }
          return null;
        case (ListX a, ListX b) when a.items.length > b.items.length:
          final slotIdx = a.items.indexWhere((it) => _containsRefIdentity(it, targetSlot));
          if (slotIdx < 0) return null;
          final extraCount = a.items.length - b.items.length;
          if (extraCount < 1 || extraCount > 2) return null;
          var startIdx = slotIdx;
          var endIdx = slotIdx + 1;
          if (extraCount == 2) {
            if (slotIdx > 0 && _isGapSpacer(a.items[slotIdx - 1])) {
              startIdx = slotIdx - 1;
            } else if (slotIdx + 1 < a.items.length && _isGapSpacer(a.items[slotIdx + 1])) {
              endIdx = slotIdx + 2;
            } else {
              return null;
            }
          }
          // Verify remaining items match in count.
          if (a.items.length - (endIdx - startIdx) != b.items.length) return null;
          final condTest = '$paramName != null';
          if (returnWith) {
            if (recordMeta) {
              newSlotEntries[targetSlot] = (slot: paramName, nullable: true, bang: true);
            }
            final nextItems = <X>[
              for (var i = 0; i < a.items.length; i++)
                if (i >= startIdx && i < endIdx) Cond(condTest, a.items[i]) else a.items[i],
            ];
            return a.rebuild(nextItems);
          } else {
            final nullLit = Lit('null');
            if (recordMeta) {
              newSlotEntries[nullLit] = (slot: paramName, nullable: true, bang: true);
            }
            final nextItems = <X>[
              ...b.items.take(startIdx),
              for (var i = startIdx; i < endIdx; i++)
                i == slotIdx
                    ? Cond(condTest, _replaceRefInExpr(a.items[i], targetSlot, nullLit))
                    : Cond(condTest, a.items[i]),
              ...b.items.skip(startIdx),
            ];
            return b.rebuild(nextItems);
          }
        default:
          return null;
      }
    }

    final proposed = Map<Ref, X>.identity();
    aligned = true;
    for (final r in withSlot) {
      final res = alignPair(r.body, repWithout.body, slotRefByInstance[r]!, returnWith: true, recordMeta: true);
      if (res == null) {
        aligned = false;
        break;
      }
      proposed[r] = res;
    }
    if (aligned) {
      for (final r in withoutSlot) {
        final res = alignPair(repWith.body, r.body, repSlot, returnWith: false, recordMeta: true);
        if (res == null) {
          aligned = false;
          break;
        }
        proposed[r] = res;
      }
    }
    if (!aligned) return;

    for (final MapEntry(key: r, value: body) in proposed.entries) {
      r.body = body;
    }
    final visited = Set<Ref>.identity();
    final visiting = Set<Ref>.identity();
    if (rs.any((r) => _hasRefCycle(r, visiting, visited))) {
      for (final MapEntry(key: r, value: body) in prevBodies.entries) {
        r.body = body;
      }
      return;
    }
    _liftedSlotInfo.addAll(newSlotEntries);
    condHistory.add((
      prevByRoot: {
        for (final r in proposed.keys) r: {r: prevBodies[r]!},
      },
      condIdent: paramName,
    ));
  }

  static final _simpleCondFlagRx = RegExp(r'^!?([a-z][A-Za-z0-9_]*)$');
  static final _simpleCondNullRx = RegExp(r'^([a-z][A-Za-z0-9_]*)\s*!=\s*null$');

  /// Whether [root] contains a parameterized `Cond` (`if (flag)` / `if (!flag)` /
  /// `if (slot != null)`) whose identifier is not declared in [boundNames] (or
  /// an enclosing `ForX` / `Fn` binder).
  static bool _hasUnboundParamCond(X root, Set<String> boundNames) {
    var unbound = false;
    final seen = Set<X>.identity();
    void walk(X x, Set<String> bound) {
      if (unbound || !seen.add(x)) return;
      switch (x) {
        case Cond c:
          final m = _simpleCondFlagRx.firstMatch(c.test) ?? _simpleCondNullRx.firstMatch(c.test);
          if (m != null && !bound.contains(m[1]!)) {
            unbound = true;
            return;
          }
          walk(c.item, bound);
        case Ref r:
          if (r.call != null) {
            walk(r.call!, bound);
          } else {
            walk(r.body, bound);
          }
        case Sel s:
          walk(s.flag, bound);
          walk(s.on, bound);
          walk(s.off, bound);
        case Call c:
          for (final p in c.pos) {
            walk(p, bound);
          }
          for (final v in c.named.values) {
            walk(v, bound);
          }
        case ListX l:
          for (final i in l.items) {
            walk(i, bound);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v, bound);
          }
        case Named nm:
          walk(nm.inner, bound);
        case Fn f:
          walk(f.body, {...bound, ..._extractFnParamNames(f.params)});
        case Then t:
          walk(t.target, bound);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v, bound);
          }
        case ForX f:
          if (f.data != null) walk(f.data!, bound);
          walk(f.body, {...bound, f.binder});
        case Tok t:
          walk(t.value, bound);
        case Lit _ || Param _ || Tap _:
      }
    }

    walk(root, boundNames);
    return unbound;
  }

  /// Weighted order-preserving DP alignment between two unequal-length `ListX`
  /// child lists (`longerLen > shorterLen`). Returns `mapping[j] = i` mapping
  /// every item `j` of the shorter list to a strictly increasing index `i` of
  /// the longer list maximizing `pairScore(i, j)` subject to `canMatch(i, j)`
  /// and `canSkip(i)` for every skipped extra item, preferring fewer contiguous
  /// skip gaps (and trailing skips on exact ties). Returns `null` when no valid
  /// alignment exists within [maxDiff].
  static List<int>? _alignUnequalList({
    required int longerLen,
    required int shorterLen,
    required bool Function(int i, int j) canMatch,
    required bool Function(int i) canSkip,
    required int Function(int i, int j) pairScore,
    int maxDiff = 3,
  }) {
    final diff = longerLen - shorterLen;
    if (diff <= 0 || diff > maxDiff || longerLen > 48) return null;
    if (shorterLen == 0) {
      for (var i = 0; i < longerLen; i++) {
        if (!canSkip(i)) return null;
      }
      return const [];
    }
    const negInf = -1000000000;
    const strideK = 2;
    final strideJ = (diff + 1) * strideK;
    final totalStates = (shorterLen + 1) * strideJ;
    final dp = List<int>.filled(totalStates, negInf);
    final backChoice = List<int>.filled(totalStates, -1);

    int stateIdx(int j, int k, int ps) => j * strideJ + k * strideK + ps;
    dp[stateIdx(0, 0, 0)] = 0;

    for (var j = 0; j <= shorterLen; j++) {
      for (var k = 0; k <= diff; k++) {
        final i = j + k;
        if (i >= longerLen) continue;
        for (var ps = 0; ps < 2; ps++) {
          final cur = dp[stateIdx(j, k, ps)];
          if (cur <= negInf ~/ 2) continue;
          if (j < shorterLen && canMatch(i, j)) {
            final nextScore = cur + pairScore(i, j);
            final dst = stateIdx(j + 1, k, 0);
            if (nextScore > dp[dst]) {
              dp[dst] = nextScore;
              backChoice[dst] = ps;
            }
          }
          if (k < diff && canSkip(i)) {
            final gapPenalty = ps == 1 ? 0 : -4;
            final nextScore = cur + gapPenalty;
            final dst = stateIdx(j, k + 1, 1);
            if (nextScore > dp[dst]) {
              dp[dst] = nextScore;
              backChoice[dst] = 2 | ps;
            }
          }
        }
      }
    }

    final s0 = dp[stateIdx(shorterLen, diff, 0)];
    final s1 = dp[stateIdx(shorterLen, diff, 1)];
    var ps = s1 >= s0 ? 1 : 0;
    if (dp[stateIdx(shorterLen, diff, ps)] <= negInf ~/ 2) return null;

    final mapping = List<int>.filled(shorterLen, -1);
    var j = shorterLen;
    var k = diff;
    while (j > 0 || k > 0) {
      final code = backChoice[stateIdx(j, k, ps)];
      if (code < 0) return null;
      final action = code >> 1;
      final prevPs = code & 1;
      if (action == 0) {
        j--;
        mapping[j] = j + k;
      } else {
        k--;
      }
      ps = prevPs;
    }
    return mapping;
  }

  static bool _bodyUsesCondFlag(X root, String flag) {
    var hit = false;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (hit || !seen.add(x)) return;
      if (x is Cond && (x.test == flag || x.test == '!$flag')) {
        hit = true;
        return;
      }
      if (x is Ref) {
        walk(x.call ?? x.body);
        return;
      }
      if (x is Sel) {
        walk(x.on);
        walk(x.off);
        return;
      }
      for (final k in _kids(x)) {
        walk(k);
      }
    }

    walk(root);
    return hit;
  }

  static X _rewriteCondNullName(X root, String oldName, String newName) {
    final oldTest = '$oldName != null';
    final newTest = '$newName != null';
    X walk(X x) {
      if (x is Cond && x.test == oldTest) {
        return x.withParts(newTest, walk(x.item));
      }
      if (x is Ref) {
        if (x.call != null) return x;
        final nb = walk(x.body);
        if (!identical(nb, x.body)) x.body = nb;
        return x;
      }
      return x.mapChildren(walk);
    }

    return walk(root);
  }

  static String? _unquoteDartString(String code) {
    if (code.length < 2 || !code.startsWith("'") || !code.endsWith("'")) return null;
    final body = code.substring(1, code.length - 1);
    return body
        .replaceAll(r'${_wordJoiner}', '')
        .replaceAll(r'$_wordJoiner', '')
        .replaceAll(r'\u2060', '')
        .replaceAll(r'\u200B', '')
        .replaceAll(r'\u200b', '')
        .replaceAll('\u2060', '')
        .replaceAll('\u200B', '')
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\t', '\t')
        .replaceAll(r'\r', '\r')
        .replaceAll(r"\'", "'")
        .replaceAll(r'\$', r'$')
        .replaceAll(r'\\', '\\');
  }

  /// Extracts a normalized scalar value (`String`, `bool`, `num`, or ARGB `int`
  /// for `Color`) from leaf AST [x] of declared Dart [type], or `null`.
  static Object? _leafScalarValue(X x, String type) {
    var cur = x;
    while (cur is Tok || cur is Named) {
      cur = cur is Tok ? cur.value : (cur as Named).inner;
    }
    final baseType = type.endsWith('?') ? type.substring(0, type.length - 1) : type;
    if (baseType == 'String') {
      if (cur is Lit) return cur.stringValue ?? _unquoteDartString(cur.code);
      return null;
    }
    if (baseType == 'bool') {
      if (cur is Lit && (cur.code == 'true' || cur.code == 'false')) return cur.code == 'true';
      return null;
    }
    if (baseType == 'double' || baseType == 'int') {
      if (cur is Lit) return num.tryParse(cur.code);
      return null;
    }
    if (baseType == 'Color') {
      if (cur is Lit) {
        final m = RegExp(r'^(?:const\s+)?Color\(0x([0-9A-Fa-f]{8})\)$').firstMatch(cur.code);
        if (m != null) return int.parse(m[1]!, radix: 16);
      } else if (cur is Call && cur.name == 'Color' && cur.pos.length == 1 && cur.pos.first is Lit) {
        final hex = (cur.pos.first as Lit).code;
        final m = RegExp(r'^0x([0-9A-Fa-f]{8})$').firstMatch(hex);
        if (m != null) return int.parse(m[1]!, radix: 16);
      }
      return null;
    }
    return null;
  }

  static bool _propMatchesLeafScalar(Object? propVal, Object? leafVal, String type, String role, {bool allowOmittedBool = false}) {
    if (leafVal == null) return false;
    final baseType = type.endsWith('?') ? type.substring(0, type.length - 1) : type;
    if (baseType == 'String' && leafVal is String) {
      if (propVal is String) {
        if (propVal == leafVal) return true;
        final np = propVal.replaceAll(RegExp(r'[\u2060\u200B]'), '').trim().replaceAll(RegExp(r'\s+'), ' ');
        final nl = leafVal.replaceAll(RegExp(r'[\u2060\u200B]'), '').trim().replaceAll(RegExp(r'\s+'), ' ');
        if (np == nl || np.toLowerCase() == nl.toLowerCase()) return true;
        if (role == 'picture' && (propVal == 'picture:$leafVal' || propVal.endsWith('/$leafVal'))) return true;
        return false;
      }
      if (propVal is num) {
        final intStr = propVal == propVal.toInt() ? '${propVal.toInt()}' : '$propVal';
        return leafVal.trim() == '$propVal' || leafVal.trim() == intStr;
      }
      return false;
    }
    if (baseType == 'bool' && leafVal is bool) {
      if (propVal is bool) return propVal == leafVal;
      if (allowOmittedBool && propVal == null) return !leafVal;
      return false;
    }
    if ((baseType == 'double' || baseType == 'int') && leafVal is num) {
      if (propVal is num) return (propVal.toDouble() - leafVal.toDouble()).abs() < 1e-4;
      if (propVal is String) {
        final cleaned = propVal.trim().replaceFirst(RegExp(r'(?:px|%)$'), '');
        final parsed = double.tryParse(cleaned);
        if (parsed != null) return (parsed - leafVal.toDouble()).abs() < 1e-4;
      }
      return false;
    }
    if (baseType == 'Color' && leafVal is int) {
      if (propVal is String) {
        final parsed = parseCssColor(propVal);
        return parsed != null && parsed == leafVal;
      }
      return false;
    }
    return false;
  }

  /// Fallback string match for `Text.rich` slash/word-joiner splits (e.g.
  /// `price="$29/mo"` -> leaf `"$29/"` with constant suffix `"mo"`) or wrapped
  /// scalar templates (`count={42}` -> leaf `"42 items"`): requires every item
  /// in the series to share the exact same constant `(prefix, suffix)`.
  static bool _propAffixMatchesStringSeries(List<Object?> propVals, List<String?> leafVals) {
    if (propVals.length < 2 || propVals.length != leafVals.length) return false;
    String? normScalar(Object? v) {
      if (v is String) {
        final s = v.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
        return s.isEmpty ? null : s;
      }
      if (v is num) {
        return v == v.toInt() ? '${v.toInt()}' : '$v';
      }
      return null;
    }

    final ps = <String>[];
    final ls = <String>[];
    for (var i = 0; i < propVals.length; i++) {
      final p = normScalar(propVals[i]);
      final l = normScalar(leafVals[i]);
      if (p == null || l == null) return false;
      ps.add(p);
      ls.add(l);
    }
    // Direction A: prop wraps leaf with constant (prefix, suffix), e.g. "$29/mo" wraps "$29/".
    final idxA = ps.first.indexOf(ls.first);
    if (idxA >= 0) {
      final prefix = ps.first.substring(0, idxA);
      final suffix = ps.first.substring(idxA + ls.first.length);
      if (prefix.isNotEmpty || suffix.isNotEmpty) {
        var ok = true;
        for (var i = 0; i < ps.length; i++) {
          if (ps[i] != '$prefix${ls[i]}$suffix') {
            ok = false;
            break;
          }
        }
        if (ok) return true;
      }
    }
    // Direction B: leaf wraps prop with constant (prefix, suffix), e.g. "42 items" wraps "42".
    final idxB = ls.first.indexOf(ps.first);
    if (idxB >= 0) {
      final prefix = ls.first.substring(0, idxB);
      final suffix = ls.first.substring(idxB + ps.first.length);
      if (prefix.isNotEmpty || suffix.isNotEmpty) {
        var ok = true;
        for (var i = 0; i < ls.length; i++) {
          if (ls[i] != '$prefix${ps[i]}$suffix') {
            ok = false;
            break;
          }
        }
        if (ok) return true;
      }
    }
    return false;
  }

  /// Matches differing leaf series across component instances [g] against
  /// authored JSX `component.props` values, returning `seriesKey -> cleanDartParamName`
  /// for every uniquely matched prop.
  Map<String, String> _matchJsxPropNames(
    List<Ref> g,
    List<int> differ,
    Map<Ref, List<_Leaf>> leavesOf,
    String Function(int) seriesOf,
  ) {
    final nodes = [for (final r in g) _refNode[r]];
    if (nodes.any((n) => n?.component == null)) return const {};
    final allPropKeys = <String>{
      for (final n in nodes) ...n!.component!.props.keys,
    }.toList()
      ..sort();
    if (allPropKeys.isEmpty) return const {};

    final first = leavesOf[g.first]!;
    final seriesRep = <String, int>{};
    for (final i in differ) {
      if (first[i].owner != null) continue;
      if (options.keys && first[i].role == 'id') continue;
      if (first[i].type == 'Widget' || first[i].type == 'Widget?' || first[i].type == 'VoidCallback?') continue;
      seriesRep.putIfAbsent(seriesOf(i), () => i);
    }
    if (seriesRep.isEmpty) return const {};

    final matchesByProp = <String, Set<String>>{};
    final matchesBySeries = <String, List<String>>{};
    for (final pk in allPropKeys) {
      final clean = Emitter._words(pk);
      if (clean == null || clean.isEmpty || RegExp(r'\d+$').hasMatch(clean)) continue;
      final propVals = [for (final n in nodes) n!.component!.props[pk]];
      final hasBoolTrue = propVals.any((v) => v == true) && propVals.every((v) => v == null || v is bool);
      for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
        final leafType = first[idx].type;
        final leafRole = first[idx].role;
        var allMatch = true;
        for (var j = 0; j < g.length; j++) {
          final scalar = _leafScalarValue(leavesOf[g[j]]![idx].x, leafType);
          if (!_propMatchesLeafScalar(
            propVals[j],
            scalar,
            leafType,
            leafRole,
            allowOmittedBool: hasBoolTrue && leafType == 'bool',
          )) {
            allMatch = false;
            break;
          }
        }
        if (allMatch) {
          (matchesByProp[pk] ??= {}).add(ser);
          (matchesBySeries[ser] ??= []).add(pk);
        }
      }
    }

    final result = <String, String>{};
    final claimedProps = <String>{};
    for (final MapEntry(key: ser, value: pks) in matchesBySeries.entries) {
      final unique = [
        for (final pk in pks)
          if (matchesByProp[pk]!.length == 1) pk,
      ];
      if (unique.isEmpty) continue;
      unique.sort((a, b) {
        final lc = a.length.compareTo(b.length);
        return lc != 0 ? lc : a.compareTo(b);
      });
      final clean = Emitter._words(unique.first);
      if (clean != null && clean.isNotEmpty) {
        result[ser] = clean;
        claimedProps.add(unique.first);
      }
    }
    // Pass 2: constant-affix match for remaining unmatched String series/props
    // (handles word-joiner slash splits like "$29/mo" -> "$29/" + "mo").
    final affixByProp = <String, Set<String>>{};
    final affixBySeries = <String, List<String>>{};
    for (final pk in allPropKeys) {
      if (claimedProps.contains(pk)) continue;
      final clean = Emitter._words(pk);
      if (clean == null || clean.isEmpty || RegExp(r'\d+$').hasMatch(clean)) continue;
      final propVals = [for (final n in nodes) n!.component!.props[pk]];
      for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
        if (result.containsKey(ser) || first[idx].type != 'String') continue;
        final leafVals = [
          for (var j = 0; j < g.length; j++) _leafScalarValue(leavesOf[g[j]]![idx].x, 'String') as String?,
        ];
        if (_propAffixMatchesStringSeries(propVals, leafVals)) {
          (affixByProp[pk] ??= {}).add(ser);
          (affixBySeries[ser] ??= []).add(pk);
        }
      }
    }
    for (final MapEntry(key: ser, value: pks) in affixBySeries.entries) {
      final unique = [
        for (final pk in pks)
          if (affixByProp[pk]!.length == 1) pk,
      ];
      if (unique.isEmpty) continue;
      unique.sort((a, b) {
        final lc = a.length.compareTo(b.length);
        return lc != 0 ? lc : a.compareTo(b);
      });
      final clean = Emitter._words(unique.first);
      if (clean != null && clean.isNotEmpty) result[ser] = clean;
    }
    return result;
  }

  /// Slot-, Cond-, and callback-aware whole-tree expansion verifier used by
  /// `_finishWidgets` post-extraction rollback so lifted `Widget?` slots,
  /// `Cond('<flag>', ...)` items, and component-scoped `VoidCallback?` params
  /// are verified bit-for-bit against pre-extraction `preDigest[r]`.
  String _wholeTreeKeySlotAware(
    X root, {
    Map<String, _Def>? defs,
    Map<String, RecordX>? toneDecls,
    Map<X, String>? memo,
  }) {
    final hasSpecialDef =
        defs != null &&
        defs.values.any(
          (d) =>
              d.params.any((p) => p.$2 == 'Widget?' || p.$2 == 'VoidCallback?') ||
              d.params.any((p) => p.$2 == 'bool' && _bodyUsesCondFlag(d.body, p.$1)),
        );
    if (!hasSpecialDef) {
      return _wholeTreeKey(root, defs: defs, toneDecls: toneDecls, memo: memo);
    }

    final emptyMemo = memo ?? Map<X, String>.identity();
    String wrap(String s) => _RepeatLoops._compactDigest(s);

    String eval(
      X x, {
      Map<X, String>? substVal,
      Map<String, String>? envVal,
      Map<String, String>? owners,
      Map<String, String>? renames,
      Map<X, String>? localMemo,
    }) {
      if (substVal != null && substVal.containsKey(x)) return substVal[x]!;
      final activeMemo = localMemo ?? emptyMemo;
      if (activeMemo[x] case final hit?) return hit;
      String rec(X n) => eval(
        n,
        substVal: substVal,
        envVal: envVal,
        owners: owners,
        renames: renames,
        localMemo: activeMemo,
      );
      String rewriteBody(String body) {
        final whole = renames?[body] ?? body;
        if (owners?[whole] case final repl?) return repl;
        if (whole != body) return whole;
        final parts = body.split(' ');
        var hit = false;
        for (var i = 0; i < parts.length; i++) {
          if (ownerOf(parts[i]) case (final name, final at)) {
            final to = renames?[name] ?? name;
            final repl = owners?[to] ?? to;
            if (repl != name) {
              parts[i] = '${parts[i].substring(0, at)}$repl${parts[i].substring(at + name.length)}';
              hit = true;
            }
          }
        }
        return hit ? parts.join(' ') : body;
      }

      String rewrite(String code) {
        if ((owners == null || owners.isEmpty) && (renames == null || renames.isEmpty)) return code;
        if (!code.contains("'")) return code;
        return code.replaceAllMapped(RegExp(r"'((?:[^'\\$]|\\.)*)'"), (m) => "'${rewriteBody(m[1]!)}'");
      }

      final String out;
      switch (x) {
        case Param p:
          out = (envVal != null && envVal.containsKey(p.name)) ? envVal[p.name]! : 'P(${p.name})';
        case Lit l:
          out = 'L(${rewrite(l.code)})';
        case Tok t:
          out = rec(t.value);
        case Tap t:
          out = 'Tap(${t.args})';
        case Named nm:
          out = rec(nm.inner);
        case Ref r:
          out = r.call != null ? rec(r.call!) : rec(r.body);
        case Sel s:
          final fk = rec(s.flag);
          Map<String, String>? mergeRenames(bool other) {
            if (!other || s.renames.isEmpty) return renames;
            return {...?renames, for (final e in s.renames.entries) e.key: renames?[e.value] ?? e.value};
          }
          if (fk == 'L(true)') {
            final mr = mergeRenames(s.otherOn);
            out = eval(
              s.on,
              substVal: substVal,
              envVal: envVal,
              owners: owners,
              renames: mr,
              localMemo: identical(mr, renames) ? activeMemo : Map<X, String>.identity(),
            );
          } else if (fk == 'L(false)') {
            final mr = mergeRenames(!s.otherOn);
            out = eval(
              s.off,
              substVal: substVal,
              envVal: envVal,
              owners: owners,
              renames: mr,
              localMemo: identical(mr, renames) ? activeMemo : Map<X, String>.identity(),
            );
          } else {
            final mrOn = mergeRenames(s.otherOn);
            final mrOff = mergeRenames(!s.otherOn);
            final onK = eval(
              s.on,
              substVal: substVal,
              envVal: envVal,
              owners: owners,
              renames: mrOn,
              localMemo: identical(mrOn, renames) ? activeMemo : Map<X, String>.identity(),
            );
            final offK = eval(
              s.off,
              substVal: substVal,
              envVal: envVal,
              owners: owners,
              renames: mrOff,
              localMemo: identical(mrOff, renames) ? activeMemo : Map<X, String>.identity(),
            );
            out = wrap('Sel($fk?$onK:$offK)');
          }
        case Call c:
          if (defs[c.name] case final d?) {
            final argVals = <String, String>{};
            void unpackArg(String prefix, X val) {
              argVals[prefix] = rec(val);
              if (val case final RecordX rx) {
                for (final (fn, fv) in rx.fields) {
                  unpackArg('$prefix.$fn', fv);
                }
              } else if (val case final Lit lit when toneDecls != null && toneDecls.containsKey(lit.code)) {
                final rx = toneDecls[lit.code]!;
                for (final (fn, fv) in rx.fields) {
                  unpackArg('$prefix.$fn', fv);
                }
              }
            }

            final paramTypeMap = {for (final (pn, pt) in d.params) pn: pt};
            for (final (pName, pType) in d.params) {
              if (pType.endsWith('?') && !c.named.containsKey(pName)) {
                argVals[pName] = 'L(null)';
              }
            }
            for (final e in c.named.entries) {
              unpackArg(e.key, e.value);
            }
            final nextSubst = Map<X, String>.identity();
            for (final e in d.subst.entries) {
              String? pName;
              if (e.value case final Param p) {
                pName = p.name;
              } else if (e.value case Then(target: final Param p, suffix: '!')) {
                pName = p.name;
              }
              if (pName != null) {
                final v = argVals[pName] ?? 'MISSING($pName)';
                if (e.key is Tap && paramTypeMap[pName] == 'VoidCallback?' && v == 'L(null)') {
                  nextSubst[e.key] = 'Tap(${(e.key as Tap).args})';
                } else {
                  nextSubst[e.key] = v;
                }
              }
            }
            final nextOwners = <String, String>{};
            for (final e in d.owners.entries) {
              final raw = argVals[e.value] ?? '';
              final m = RegExp(r"^L\('(.*)'\)$").firstMatch(raw);
              if (m != null) nextOwners[e.key] = m[1]!;
            }
            out = eval(
              d.body,
              substVal: nextSubst.isEmpty ? null : nextSubst,
              envVal: argVals.isEmpty ? null : argVals,
              owners: nextOwners.isEmpty ? null : nextOwners,
              localMemo: Map<X, String>.identity(),
            );
          } else {
            final normNamed = (c.name == 'StateOwner' && c.named['builder'] is Fn)
                ? {
                    for (final e in c.named.entries)
                      if (e.key != 'builder') e.key: e.value,
                    'child': (c.named['builder']! as Fn).body,
                  }
                : c.named;
            final defaults = argDefaults[c.name];
            final evalNamed = <String, String>{};
            for (final e in normNamed.entries) {
              final v = rec(e.value);
              if (defaults?[e.key] case final def? when v == 'L($def)') continue;
              if (e.key == 'child' && v == 'L(null)' && _nullableChildWidgets.contains(c.name)) continue;
              evalNamed[e.key] = v;
            }
            String? unwrappedNeutral;
            if (c.name == 'SizedBox' &&
                c.pos.isEmpty &&
                evalNamed.containsKey('child') &&
                evalNamed.entries.every(
                  (e) => e.key == 'child' || ((e.key == 'width' || e.key == 'height') && e.value == 'L(null)'),
                )) {
              unwrappedNeutral = evalNamed['child'];
            } else if (c.name == 'Inset' &&
                c.pos.isEmpty &&
                evalNamed.length == 2 &&
                evalNamed.containsKey('child') &&
                evalNamed['insets'] == 'L(EdgeInsets.zero)') {
              unwrappedNeutral = evalNamed['child'];
            } else if (Emitter._neutralWrappers[c.name] case (final prop, final def)?
                when c.pos.isEmpty && evalNamed.length == 2 && evalNamed.containsKey('child')) {
              final pv = evalNamed[prop];
              final isNeutral = def.endsWith('()')
                  ? pv == 'C(${def.substring(0, def.length - 2)}||)'
                  : (pv == 'L($def)' ||
                        (def == 'Color(0x00000000)' && pv == 'C(Color|L(0x00000000)|)') ||
                        (def == 'ColorFilter.mode(Color(0x00000000), BlendMode.dst)' &&
                            pv == 'C(ColorFilter.mode|C(Color|L(0x00000000)|),L(BlendMode.dst)|)'));
              if (isNeutral) unwrappedNeutral = evalNamed['child'];
            }
            if (unwrappedNeutral != null) {
              out = unwrappedNeutral;
            } else {
              final pos = c.pos.map(rec).join(',');
              final keys = evalNamed.keys.toList()..sort();
              final named = [for (final k in keys) '$k:${evalNamed[k]}'].join(',');
              out = wrap('C(${c.name}|$pos|$named)');
            }
          }
        case MapX m:
          out = wrap(
            'M(${[for (var i = 0; i < m.items.length; i++) '${rewriteBody(m.keys[i])}:${rec(m.items[i])}'].join(',')})',
          );
        case ListX l:
          final expandedItems = <String>[];
          for (final item in l.items) {
            if (item is Cond && envVal != null) {
              final t = item.test;
              if (t.endsWith(' != null')) {
                final pName = t.substring(0, t.length - 8);
                if (envVal.containsKey(pName)) {
                  if (envVal[pName] == 'L(null)') continue;
                  expandedItems.add(rec(item.item));
                  continue;
                }
              } else if (t.startsWith('!') && envVal.containsKey(t.substring(1))) {
                final v = envVal[t.substring(1)];
                if (v == 'L(true)') continue;
                if (v == 'L(false)') {
                  expandedItems.add(rec(item.item));
                  continue;
                }
              } else if (envVal.containsKey(t)) {
                final v = envVal[t];
                if (v == 'L(false)') continue;
                if (v == 'L(true)') {
                  expandedItems.add(rec(item.item));
                  continue;
                }
              }
            }
            expandedItems.add(rec(item));
          }
          out = wrap('A(${expandedItems.join(',')})');
        case RecordX r:
          out = wrap('Rec(${r.fields.map((f) => '${f.$1}:${rec(f.$2)}').join(',')})');
        case Fn f:
          out = wrap('Fn(${f.params}:${rec(f.body)})');
        case Then t:
          out = wrap('Th(${rec(t.target)}${rewrite(t.suffix)})');
        case Pick p:
          out = wrap('Pk(${p.runs.map((r) => '${r.$1}:${rec(r.$2)}').join(',')})');
        case Cond c:
          out = wrap('Cd(${rewrite(c.test)}:${rec(c.item)})');
        case ForX f:
          out = wrap(
            'Fr(${f.count ?? (f.countExpr != null ? '${f.binder}<${f.countExpr}' : f.binder)}:${f.data == null ? '' : rec(f.data!)}:${rec(f.body)})',
          );
      }
      activeMemo[x] = out;
      return out;
    }

    return eval(root);
  }
}

/// [a] against [b] with their runs of digits read as numbers: `9` before
/// `10`.
int _naturalOrder(String a, String b) {
  final ra = RegExp(r'\d+|\D+').allMatches(a).map((m) => m[0]!).toList();
  final rb = RegExp(r'\d+|\D+').allMatches(b).map((m) => m[0]!).toList();
  for (var i = 0; i < ra.length && i < rb.length; i++) {
    final (x, y) = (ra[i], rb[i]);
    final (nx, ny) = (int.tryParse(x), int.tryParse(y));
    final c = nx != null && ny != null && nx != ny ? nx.compareTo(ny) : x.compareTo(y);
    if (c != 0) return c;
  }
  return ra.length.compareTo(rb.length);
}

/// JSX `.map()` repeat provenance inherited from [n]'s parent when [n] shares
/// its tag with at least one sibling inside that repeat container.
String? _repeatOf(Node n) {
  final parent = n.parent;
  final rep = parent?.component?.repeat?.trim();
  if (parent == null || rep == null || rep.isEmpty) return null;
  var sameTag = 0;
  for (final k in parent.elementKids) {
    if (k.tag == n.tag && ++sameTag >= 2) return rep;
  }
  return null;
}

String? _singularizeRepeat(String? raw) {
  final w = Emitter._words(raw);
  if (w == null || w.length < 3) return w;
  if (w.endsWith('ies') && w.length > 4) return '${w.substring(0, w.length - 3)}y';
  if (w.endsWith('ses') || w.endsWith('xes') || w.endsWith('ches') || w.endsWith('shes')) {
    return w.substring(0, w.length - 2);
  }
  if (w.endsWith('s') && !w.endsWith('ss') && !w.endsWith('us') && !w.endsWith('is')) {
    return w.substring(0, w.length - 1);
  }
  return w;
}

/// The tags that say nothing of what their element is: it is named for
/// its role ([_role]).
const _generic = {'div', 'span', 'img', 'svg', 'picture'};

/// The first few words of [s] (at most three), or null.
String? _few(String? s) {
  if (s == null) return null;
  final ws = s.split(RegExp(r'[^A-Za-z0-9]+')).where((w) => w.isNotEmpty).take(3).toList();
  return ws.isEmpty ? null : ws.join(' ');
}

/// Whether a class is a utility (Tailwind's `flex`, `px-4`, `md:grid`,
/// Bootstrap's `d-flex`, `mt-3`) rather than a name for what the
/// element is.
bool _isUtility(String c) {
  if (RegExp(r'[:\[\]/!.%#()]').hasMatch(c) || c.startsWith('-')) return true;
  if (_utilityWords.contains(c)) return true;
  return _utilityPrefix.hasMatch(c);
}

const _utilityWords = {
  'flex', 'grid', 'block', 'inline', 'hidden', 'contents', 'table', 'relative', 'absolute', 'fixed', 'sticky', //
  'static', 'container', 'truncate', 'uppercase', 'lowercase', 'capitalize', 'italic', 'underline', 'antialiased',
  'shrink', 'grow', 'isolate', 'transform', 'transition', 'filter', 'ring', 'border', 'rounded', 'shadow',
  'outline', 'invisible', 'visible', 'group', 'peer', 'resize', 'grayscale', 'invert', 'sepia', 'dark', 'row',
  'col', 'clearfix', 'ordinal', 'tabular-nums', 'sr-only', 'not-sr-only', 'prose', 'blur', 'snap',
};

final _utilityPrefix = RegExp(
  r'^(m|p)[trblxyse]?-|^(w|h|size|min-w|max-w|min-h|max-h|gap|gap-x|gap-y|space-x|space-y|inset|inset-x|inset-y|'
  r'top|right|bottom|left|start|end|z|order|col|row|basis|grow|shrink|flex|grid|text|font|leading|tracking|bg|from|'
  r'via|to|border|rounded|shadow|opacity|ring|outline|fill|stroke|items|justify|content|self|place|overflow|'
  r'overscroll|object|aspect|translate|rotate|scale|skew|origin|transition|duration|ease|delay|animate|cursor|'
  r'select|pointer-events|decoration|underline-offset|list|divide|backdrop|brightness|contrast|drop-shadow|'
  r'hue-rotate|saturate|line-clamp|whitespace|break|columns|float|clear|mix-blend|bg-blend|accent|caret|scroll|'
  r'touch|will-change|appearance|align|indent|auto-cols|auto-rows|d|display|sr|not|peer|group|has|aria|data|'
  r'sm|md|lg|xl|2xl|fw|fs|lh|ms|me|ps|pe|mx|my|px|py|g|gx|gy|position|visually|is|js|u|ui|tw)-',
);

/// The state attributes a widget of a class takes as a parameter where
/// its elements differ in one, and the parameter each is.
const _stateAttrs = {
  'aria-selected': 'selected',
  'aria-pressed': 'pressed',
  'aria-expanded': 'expanded',
  'aria-current': 'current',
  'aria-checked': 'checked',
  'aria-disabled': 'disabled',
  'checked': 'checked',
  'disabled': 'disabled',
  'selected': 'selected',
  'open': 'open',
  'data-state': 'state',
};

/// The state of an ARIA role (WAI-ARIA 1.2) whose elements of one class
/// differ in it alone, for where the page keeps no attribute that says
/// how: a tab is selected, a switch checked, a tree item expanded. (Two
/// buttons or links of a class may differ in what they hold.)
const _roleStates = {
  'tab': 'selected',
  'option': 'selected',
  'checkbox': 'checked',
  'radio': 'checked',
  'switch': 'checked',
  'menuitemcheckbox': 'checked',
  'menuitemradio': 'checked',
  'treeitem': 'expanded',
};

bool _hasRefCycle(X root, Set<Ref> visiting, Set<Ref> visited) {
  if (root is Ref) {
    if (visiting.contains(root)) return true;
    if (!visited.add(root)) return false;
    visiting.add(root);
    final cyclic = _hasRefCycle(root.body, visiting, visited);
    visiting.remove(root);
    return cyclic;
  }
  if (root is Sel) {
    return _hasRefCycle(root.on, visiting, visited) || _hasRefCycle(root.off, visiting, visited);
  }
  for (final k in Emitter._kids(root)) {
    if (_hasRefCycle(k, visiting, visited)) return true;
  }
  return false;
}

Set<Ref> _descendantsOfRef(Ref start, Map<Ref, Set<Ref>> cache) {
  if (cache[start] case final hit?) return hit;
  final out = Set<Ref>.identity();
  final seen = Set<X>.identity();
  void walk(X x) {
    if (!seen.add(x)) return;
    if (x is Ref) {
      if (!identical(x, start)) out.add(x);
      walk(x.body);
      return;
    }
    if (x is Sel) {
      walk(x.on);
      walk(x.off);
      return;
    }
    for (final k in Emitter._kids(x)) {
      walk(k);
    }
  }

  walk(start.body);
  return cache[start] = out;
}

bool _groupsNest(List<Ref> a, List<Ref> b, Map<Ref, Set<Ref>> descCache) => a.any(
  (ra) => b.any(
    (rb) =>
        identical(ra, rb) ||
        _descendantsOfRef(ra, descCache).contains(rb) ||
        _descendantsOfRef(rb, descCache).contains(ra),
  ),
);

/// HTML tags carrying semantic provenance (not anonymous `div`/`span`/`body` wrappers).
const _sourceNamedTags = {
  'header',
  'nav',
  'main',
  'footer',
  'section',
  'article',
  'aside',
  'form',
  'dialog',
  'figure',
  'figcaption',
  'fieldset',
  'details',
  'summary',
  'table',
  'thead',
  'tbody',
  'tfoot',
  'tr',
  'th',
  'td',
  'ul',
  'ol',
  'li',
  'button',
  'a',
  'label',
  'blockquote',
  'pre',
  'code',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
};

/// The most nodes a candidate's subtree may come to, spelled out as
/// [_walk] reads it, for its shape to be compared with others'.
const _shapeCap = 2000000;

/// The parameter an owner of states is, named for its kind of element:
/// `tab2` is a `tabId`, `e7::after` (`--keys`) an `afterId`.
String _ownerParam(String name) {
  final pseudo = RegExp(r'::([a-z-]+)$').firstMatch(name)?[1];
  final base = name.replaceFirst(RegExp(r'::[a-z-]+$'), '');
  final words = [
    if (!RegExp(r'^e\d+$').hasMatch(base)) base.replaceFirst(RegExp(r'\d+$'), ''),
    ?pseudo,
  ].join(' ').replaceAll(RegExp(r'[^A-Za-z0-9]+'), ' ').trim().split(' ').where((w) => w.isNotEmpty).toList();
  final camel = [
    for (final (i, w) in words.indexed)
      i == 0 ? w[0].toLowerCase() + w.substring(1) : w[0].toUpperCase() + w.substring(1),
  ].join();
  return RegExp(r'^[a-z]').hasMatch(camel) ? '${camel}Id' : 'id';
}

const _semanticLeafTags = {
  'h1': 'heading',
  'h2': 'heading',
  'h3': 'heading',
  'h4': 'heading',
  'h5': 'heading',
  'h6': 'heading',
  'figcaption': 'caption',
  'strong': 'strong',
  'b': 'strong',
  'em': 'emphasis',
  'i': 'emphasis',
  'code': 'code',
  'a': 'link',
  'button': 'button',
  'p': 'paragraph',
  'time': 'time',
  'label': 'label',
  'small': 'note',
  'blockquote': 'quote',
  'dt': 'term',
  'dd': 'detail',
  'th': 'header',
  'td': 'cell',
  'li': 'item',
  'summary': 'summary',
  'legend': 'legend',
  'img': 'image',
  'svg': 'icon',
  'cite': 'cite',
  'abbr': 'abbr',
  'mark': 'mark',
};

const _boxRoles = {'block', 'frame', 'row', 'column', 'wrap', 'grid', 'group', 'text', 'spacer'};
