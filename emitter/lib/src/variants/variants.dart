part of '../emitter.dart';

typedef _StateWrite = ({String key, String? group, String action, bool emitOnChanged});

/// State/media/dark/animation variant lowering, motion tables, and toggles.
extension _VariantLowering on Emitter {
  int get _baseIndex => _variants != null ? 0 : _baseBand;

  Map<String, Set<String>> _readOwners() {
    final out = <String, Set<String>>{};
    final keys = projection?.keys.values ?? page.stateIndex.keys.map(ParsedStateKey.parse);
    for (final key in keys) {
      for (final clause in key.owners) {
        if (clause.owner case final owner?) {
          out.putIfAbsent(owner, () => {}).addAll(clause.atoms);
        }
      }
    }
    return out;
  }

  /// `hover:not(:checked)` as hover and not(:checked).
  static List<String> _statesOf(String s) {
    final out = <String>[];
    var depth = 0, from = 0;
    for (var i = 0; i < s.length; i++) {
      if (s[i] == '(') depth++;
      if (s[i] == ')') depth--;
      if (s[i] == ':' && depth == 0) {
        out.add(s.substring(from, i));
        from = i + 1;
      }
    }
    out.add(s.substring(from));
    return out;
  }

  /// The page's state keys, the ones that win where two change one value
  /// last: the dark scheme first, then by state (hover, focus, ..., the
  /// toggles), keys of several states or owners after keys of one.
  List<String> _stateKeys() {
    const order = [
      'hover',
      'focus',
      'focus-visible',
      'focus-within',
      'active',
      'not(:checked)',
      'checked',
      'not(:disabled)',
      'disabled',
      'not(:placeholder-shown)',
      'placeholder-shown',
      'not(:open)',
      'open',
      'not(:modal)',
      'modal',
      'not(:popover-open)',
      'popover-open',
      'target-within',
      'target',
    ];
    int rank(String key) {
      if (key == 'scheme:dark') return 0;
      if (Emitter.isPureMediaStateKey(key)) {
        final hasDark = key.startsWith('scheme:dark ') || key.contains(' scheme:dark');
        return hasDark ? 2 : 1;
      }
      final parts = key.split(' ');
      var states = 0, top = -1, ownerParts = 0;
      for (final p in parts) {
        if (p.startsWith('scheme:') || p.startsWith('media:')) continue;
        ownerParts++;
        for (final s in _statesOf(p.substring(p.indexOf(':') + 1))) {
          states++;
          top = math.max(top, order.indexOf(s));
        }
      }
      return (math.max(parts.length - 1, ownerParts)) * 10000 + math.max(states - 1, 0) * 1000 + (top + 1) * 10 + 10;
    }

    final keys = [
      for (final k in page.stateIndex.keys)
        if (options.keys || (!k.contains(':disabled') && !k.contains(':not(:disabled)'))) k,
    ];
    // A transaction can change the shape of a shared ancestor (a single
    // child can become a column, for example). In that case merging the
    // one-cell trees as alternatives would display only the last write.
    // Lower the joint projection through the ordinary compound-key path.
    final known = keys.toSet();
    bool activeAfterTap(_StateWrite write) {
      if (!known.contains(write.key)) return false;
      if (write.group == null && write.action == 'toggle') return true;
      final initiallyChecked = write.key.endsWith(':not(:checked)');
      return initiallyChecked ? write.action == 'close' : write.action != 'close';
    }

    for (final writes in _toggles.values) {
      if (writes.length < 2) continue;
      final active = [
        for (final w in _LocalStatefulWidgets._pendingWrites(writes))
          if (activeAfterTap(w)) w.key,
      ]..sort();
      if (active.length < 2) continue;
      final joint = active.join(' ');
      if (known.add(joint)) keys.add(joint);
    }
    // If both `scheme:dark` and a pure light `media:...` key touch the same
    // element, synthesize `scheme:dark media:...` when absent so dark-mode
    // styling is preserved even if structural widget changes prevent per-arg
    // merging.
    final darkIds = page.stateIndex['scheme:dark']?.toSet();
    if (darkIds != null && darkIds.isNotEmpty) {
      final seen = keys.toSet();
      final extras = <String>[];
      for (final k in keys) {
        if (!Emitter.isPureMediaStateKey(k) || k.startsWith('scheme:dark ') || k.contains(' scheme:dark')) continue;
        final dk = 'scheme:dark $k';
        if (seen.contains(dk)) continue;
        final kIds = page.stateIndex[k];
        if (kIds != null && kIds.any(darkIds.contains)) {
          seen.add(dk);
          extras.add(dk);
        }
      }
      keys.addAll(extras);
    }
    final at = {for (final (i, k) in keys.indexed) k: i};
    keys.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : at[a]!.compareTo(at[b]!);
    });
    // Topologically order pure media keys within each rank bucket (light vs
    // dark) so looser predicates always precede stricter ones they are implied
    // by (e.g. `media:h<=920` before `media:h<=680`), even when a range-only
    // media predicate appeared later in `stateIndex`.
    List<String> topoMedia(List<String> bucket) {
      if (bucket.length <= 1) return bucket;
      final n = bucket.length;
      final inDeg = List<int>.filled(n, 0);
      final adj = List.generate(n, (_) => <int>[]);
      for (var i = 0; i < n; i++) {
        for (var j = 0; j < n; j++) {
          if (i == j) continue;
          if (Emitter.mediaStateKeyImplies(bucket[i], bucket[j]) &&
              !Emitter.mediaStateKeyImplies(bucket[j], bucket[i])) {
            adj[j].add(i);
            inDeg[i]++;
          }
        }
      }
      final used = List<bool>.filled(n, false);
      final out = <String>[];
      while (out.length < n) {
        var pick = -1;
        for (var i = 0; i < n; i++) {
          if (!used[i] && inDeg[i] == 0) {
            pick = i;
            break;
          }
        }
        if (pick < 0) {
          for (var i = 0; i < n; i++) {
            if (!used[i]) {
              pick = i;
              break;
            }
          }
        }
        used[pick] = true;
        out.add(bucket[pick]);
        for (final next in adj[pick]) {
          inDeg[next]--;
        }
      }
      return out;
    }

    for (var i = 0; i < keys.length;) {
      final r = rank(keys[i]);
      if (r != 1 && r != 2) {
        i++;
        continue;
      }
      var j = i + 1;
      while (j < keys.length && rank(keys[j]) == r) {
        j++;
      }
      if (j - i > 1) {
        final ordered = topoMedia(keys.sublist(i, j));
        keys.setRange(i, j, ordered);
      }
      i = j;
    }
    return keys;
  }

  /// Whether a state entry or a keyframe of [n]'s animation sets [property].
  bool _changes(Node n, String property) {
    if (!options.states) return false;
    if (n.states.values.any((d) => d.style.containsKey(property))) return true;
    for (final f in _keyframesOf(n)) {
      if (f.style.containsKey(property)) return true;
    }
    return false;
  }

  List<Keyframe> _keyframesOf(Node n) {
    final name = splitCommas(n['animation-name'] ?? 'none').first.trim();
    if (name == 'none') return const [];
    return page.keyframes['$name@${n.id}'] ?? page.keyframes[name] ?? const [];
  }

  /// The identity of the first transform [n]'s states or keyframes set: each
  /// function at its neutral value (css-transforms-1 9, `none` as the
  /// identity of the other's functions).
  String? _neutral(Node n) {
    bool sets(Map<String, String> s) => _transformKeys.any(s.containsKey);
    final set = [
      _transformValue((p) => n.style[p]),
      for (final d in n.states.values)
        if (sets(d.style)) _transformValue((p) => d.style.containsKey(p) ? d.style[p] : n.style[p]),
      for (final f in _keyframesOf(n))
        if (sets(f.style)) _transformValue((p) => f.style[p] ?? n.style[p]),
    ].nonNulls.where((v) => v.trim() != 'none');
    if (set.isEmpty) return null;
    return set.first.replaceAllMapped(RegExp(r'([a-zA-Z0-9]+)\(([^()]*(?:\([^()]*\)[^()]*)*)\)'), (m) {
      final name = m[1]!;
      final count = splitCommas(m[2]!).length;
      final zero = name.startsWith('scale')
          ? '1'
          : (name.startsWith('rotate') || name.startsWith('skew') ? '0deg' : '0px');
      if (name == 'matrix') return 'matrix(1, 0, 0, 1, 0, 0)';
      return '$name(${List.filled(count, zero).join(', ')})';
    });
  }

  /// The keyframes of each animated element, a track per property: the
  /// frames that set it (the element's own value at 0 and 1 where none
  /// does), each with its easing to the next; its CssAnimation in [_anims].
  List<(String, List<_Track>)> _animations() {
    final out = <(String, List<_Track>)>[];
    for (final e in _elements) {
      final id = e.id;
      final names = splitCommas(e['animation-name'] ?? 'none').map((s) => s.trim()).toList();
      if (id == null || names.isEmpty || names.first == 'none') continue;
      final frames = page.keyframes['${names.first}@$id'] ?? page.keyframes[names.first];
      if (frames == null || frames.isEmpty) continue;
      if (names.length > 1) stats.gap('several animations on one element');
      String first(String p, String d) => splitCommas(e[p] ?? d).first.trim();
      final count = first('animation-iteration-count', '1');
      final curve = _curve(first('animation-timing-function', 'ease'));
      final ms = _ms(first('animation-duration', '0s'));
      final delay = _ms(first('animation-delay', '0s'));
      final direction = first('animation-direction', 'normal');
      final fill = first('animation-fill-mode', 'none');
      final iterations = count == 'infinite' ? -1.0 : (double.tryParse(count) ?? 1.0);
      final pausedAtRest = first('animation-play-state', 'running') == 'paused';
      final pauseKeys = <String>[];
      final resumeKeys = <String>[];
      for (final se in e.states.entries) {
        final ps = se.value.style['animation-play-state'];
        if (ps == null) continue;
        final psFirst = splitCommas(ps).first.trim();
        if (psFirst == 'paused') pauseKeys.add(se.key);
        if (psFirst == 'running') resumeKeys.add(se.key);
      }
      _animSpecs['anim:$id'] = _AnimSpec(
        animKey: 'anim:$id',
        source: e,
        ownerName: _so(id),
        ms: ms,
        delay: delay,
        iterations: iterations,
        direction: direction,
        fill: fill,
        curve: curve,
        pausedAtRest: pausedAtRest,
        pauseKeys: pauseKeys,
        resumeKeys: resumeKeys,
      );
      _anims['anim:$id'] = [
        'CssAnimation(',
        'ms: $ms, ',
        'delay: $delay, ',
        if (count != '1') 'iterations: ${count == 'infinite' ? '-1' : fmt(iterations)}, ',
        if (direction != 'normal') "direction: '$direction', ",
        if (fill != 'none') "fill: '$fill', ",
        if (curve != 'Curves.ease') 'curve: $curve, ',
        ')',
      ].join();
      final sorted = [...frames]..sort((a, b) => a.offset.compareTo(b.offset));
      final props = {for (final f in sorted) ...f.style.keys};
      final tracks = <_Track>[];
      for (final p in props) {
        final at = [
          for (final f in sorted)
            if (f.style.containsKey(p)) (f.offset, <String, String>{p: f.style[p]!}, f.easing),
        ];
        if (at.first.$1 > 0) at.insert(0, (0, const <String, String>{}, null));
        if (at.last.$1 < 1) at.add((1, const <String, String>{}, null));
        tracks.add(_Track(p, at));
      }
      out.add((id, tracks));
    }
    return out;
  }

  void _mergeVariants(List<num> bands) {
    if (page.hasFractionalBands) bands = page.bandWidths;
    if (!options.states) return;
    final keys = _stateKeys();
    final anims = _animations();
    if (keys.isEmpty && anims.isEmpty) return;
    final groups = <_Group>[];
    final trees = <X>[_tree!];
    _clock.reset();
    _clock.start();
    // A combined key applies its component overlays wherever it has no
    // explicit entry. Keep one more reference tree for the component with
    // the most repeated work (typically the page-wide dark scheme).
    final component = _sharedComponent(keys, page.stateIndex);
    _LoweringCache? shared;
    // Pre-scan exact element IDs touched by every state key (including ranges &
    // placeholders) and precompute per-band projected base pages ONCE so each
    // state key only overlays its ~2-5 affected nodes instead of re-projecting
    // the entire DOM across all bands.
    final exactIdsByStateKey = <String, Set<String>>{};
    for (final n in _elements) {
      final id = n.id;
      if (id == null) continue;
      for (final sk in n.states.keys) {
        (exactIdsByStateKey[sk] ??= {}).add(id);
      }
      for (final r in n.ranges) {
        for (final sk in r.states.keys) {
          (exactIdsByStateKey[sk] ??= {}).add(id);
        }
      }
      if (n.placeholder case final ph?) {
        for (final sk in ph.states.keys) {
          (exactIdsByStateKey[sk] ??= {}).add(id);
        }
        for (final r in ph.ranges) {
          for (final sk in r.states.keys) {
            (exactIdsByStateKey[sk] ??= {}).add(id);
          }
        }
      }
    }

    Map<String, Node> indexById(Page p) => {
      for (final n in p.elements)
        if (n.id != null) n.id!: n,
    };

    final baseOtherBands = _otherBandPages(page, bands);
    final baseBandById = <num, Map<String, Node>>{
      -1: _byId,
      for (final e in baseOtherBands.entries) e.key: indexById(e.value),
    };
    Page? sharedBasePage;
    Map<num, Page>? sharedOtherBands;
    final prefixCaches = <String, _LoweringCache>{};
    final prefixBasePages = <String, Page>{};
    final prefixOtherBands = <String, Map<num, Page>>{};
    final prefixRevealers = <String>{};

    Set<String> deltaIdsFor(String key, {String? skipPart}) {
      final out = <String>{};
      void addKey(String k) {
        if (exactIdsByStateKey[k] case final ids?) out.addAll(ids);
      }

      addKey(key);
      final parts = key.split(' ');
      final dark = parts.first == 'scheme:dark';
      for (final part in parts) {
        if (skipPart != null && part == skipPart) continue;
        addKey(part);
        if (dark && part != 'scheme:dark') addKey('scheme:dark $part');
        final at = part.indexOf(':');
        if (at > 0 && !part.startsWith('scheme:') && !part.startsWith('media:')) {
          final owner = part.substring(0, at);
          for (final a in _statesOf(part.substring(at + 1))) {
            final ak = '$owner:$a';
            addKey(ak);
            if (dark) addKey('scheme:dark $ak');
          }
        }
      }
      if (dark && skipPart != 'scheme:dark') {
        final chain = parts.sublist(1).join(' ');
        if (chain.isNotEmpty) addKey(chain);
      }
      return out;
    }

    // For any state key whose affected elements all live inside an ancestor that
    // is `display: none` at rest (e.g. a switch or hover state inside a hidden
    // tab panel or closed popover), pair it with the key(s) that reveal that
    // ancestor so its descendants are actually lowered when active.
    if (!options.keys) {
      final keySet = keys.toSet();
      final revealersOf = <Node, List<String>>{};
      for (final el in _elements) {
        if (_display(el) != 'none') continue;
        final revs = <String>[];
        for (final entry in el.states.entries) {
          final d = entry.value.style['display'];
          if (d != null &&
              d != 'none' &&
              !entry.key.contains(' ') &&
              entry.key != 'scheme:dark' &&
              !entry.key.startsWith('media:')) {
            revs.add(entry.key);
          }
        }
        if (revs.isNotEmpty) revealersOf[el] = revs;
      }
      final revUseCount = <String, int>{};
      if (revealersOf.isNotEmpty) {
        for (final k in keys.toList()) {
          if (k == 'scheme:dark' || k.startsWith('media:') || k.contains(' ')) continue;
          if (k.contains(':disabled') ||
              k.contains(':focus-visible') ||
              k.contains(':focus-within') ||
              k.endsWith(':focus')) {
            continue;
          }
          final ids = page.stateIndex[k];
          if (ids == null || ids.isEmpty) continue;
          Set<String>? commonRevealers;
          var allHidden = true;
          for (final id in ids) {
            final node = _byId[id];
            if (node == null) continue;
            final nodeRevs = <String>{};
            var hiddenAncestor = false;
            for (var p = node.parent; p != null; p = p.parent) {
              if (_display(p) == 'none') {
                hiddenAncestor = true;
                if (revealersOf[p] case final rs?) nodeRevs.addAll(rs);
              }
            }
            if (!hiddenAncestor) {
              allHidden = false;
              break;
            }
            commonRevealers = commonRevealers == null ? nodeRevs : commonRevealers.intersection(nodeRevs);
          }
          if (allHidden && commonRevealers != null && commonRevealers.isNotEmpty) {
            for (final rev in commonRevealers) {
              if (rev == k) continue;
              final combined = '$rev $k';
              if (keySet.add(combined)) {
                keys.add(combined);
                revUseCount[rev] = (revUseCount[rev] ?? 0) + 1;
              }
            }
          }
        }
      }
      for (final e in revUseCount.entries) {
        if (e.value >= 2 && e.key != component) prefixRevealers.add(e.key);
      }
    }

    // atWidth, inState and atFrame use projected nodes. If projection changes
    // token hints, use a projected reference at the original width too. Under
    // sourceOnly token hints are unused, so the pristine base cache is reused
    // directly without polluting every later key with local dirty IDs.
    var needsProjectedBase = !tokens.sourceOnly && _elements.any((n) => n.vars.isNotEmpty);
    final local = needsProjectedBase ? _smallestLocalState(keys, component) : null;
    Set<String> projectedBaseDirtyIds = const {};
    final svgRefs = _svgRefTargets();
    final variantTableBoxIds = <String>{};
    if (_emittedTableBoxIds.isNotEmpty) {
      _forceTableBoxIds = {..._forceTableBoxIds, ..._emittedTableBoxIds};
      _bandCaches?.forceTableBoxIds.addAll(_emittedTableBoxIds);
    }

    X? tryPatchBand(
      String key,
      num bandWidth,
      _BoxCache? reuse,
      Map<String, Node> bandBaseById,
      Set<String> effHints,
      X? expectedTextBase, {
      ({
        Set<String> patchedIds,
        Set<String> flexLine,
        Set<String> plainFlex,
        Set<String> tracks,
        Set<String> plainGrid,
        Set<String> tableBox,
        Set<String> plainTable,
      })?
      kinds,
    }) {
      if (!tokens.sourceOnly ||
          reuse == null ||
          reuse.rootTree == null ||
          !reuse.indexed ||
          reuse.reference._hasFloats) {
        return null;
      }
      if (!identical(reuse.reference._textBase, expectedTextBase)) return null;
      final ref = reuse.reference;
      final changedIds = <String>{};
      final patchTargets = <String, Node>{};
      final dirtyDescIds = <String>{};
      for (final id in effHints) {
        final old = ref._byId[id];
        if (old == null) return null;
        final baseNode = bandBaseById[id] ?? old;
        if (baseNode.hasContentChange(key, bandWidth)) return null;
        final nextSelf = old.overlaySelfOnBand(key, bandWidth, old.parent, bandBaseById);
        final same =
            _BoxCache._mapsEqual(old.style, nextSelf.style) &&
            _BoxCache._mapsEqual(old.text, nextSelf.text) &&
            _BoxCache._mapsEqual(old.attrs, nextSelf.attrs) &&
            _BoxCache._mapsEqual(old.vars, nextSelf.vars) &&
            old.svg == nextSelf.svg &&
            old.control == nextSelf.control &&
            old.parts == nextSelf.parts &&
            _BoxCache._mapsEqual(old.placeholder?.style, nextSelf.placeholder?.style) &&
            _BoxCache._mapsEqual(old.placeholder?.text, nextSelf.placeholder?.text);
        if (same) continue;
        // Any change on a node that remains inside a `display: none` subtree
        // both before and after this state has zero effect on the lowered tree.
        if (old.tag != 'html' && old.tag != 'body' && old.tag != 'svg' && old['float'] == nextSelf['float']) {
          var stillHidden = false;
          for (Node? a = old; a != null; a = a.parent) {
            if (ref._display(a) != 'none') continue;
            final nextDisp = identical(a, old)
                ? (nextSelf['display'] ?? ref._display(old))
                : (a.id != null && effHints.contains(a.id)
                      ? (a.overlaySelfOnBand(key, bandWidth, a.parent, bandBaseById)['display'] ?? ref._display(a))
                      : 'none');
            if (nextDisp == 'none') {
              stillHidden = true;
              break;
            }
          }
          if (stillHidden) continue;
        }
        final match = reuse.localPatchTarget(old, nextSelf);
        if (match == null) return null;
        changedIds.add(id);
        patchTargets[id] = match.target;
        if (match.dirtyDescendants) dirtyDescIds.add(id);
      }
      if (changedIds.isEmpty) {
        return reuse.rootTree!;
      }

      // Resolve each changed node to its enclosing lowered `_box` host:
      // pseudo-elements (`::before`/`::after`), inline text spans, and flex
      // shadow-lift candidates promote up to the nearest ancestor with a live
      // `_box` entry.
      final promotedIds = <String>{};
      for (final id in changedIds) {
        Node? cur = patchTargets[id] ?? ref._byId[id];
        if (cur?.pseudo != null) cur = cur!.parent;
        while (cur != null) {
          final cid = cur.id;
          if (cid != null && cur.tag != 'html' && cur.tag != 'body') {
            final entries = reuse.boxEntriesById[cid];
            if (entries != null &&
                entries.isNotEmpty &&
                entries.every(
                  (saved) =>
                      saved.boxCtx != null &&
                      (identical(saved.tree, reuse.rootTree) || reuse.parentMap.containsKey(saved.tree)),
                )) {
              promotedIds.add(cid);
              break;
            }
          }
          cur = cur.parent;
        }
        if (cur == null) return null;
      }
      final patchRoots = <String>[];
      for (final id in promotedIds) {
        var hasAnc = false;
        for (var p = ref._byId[id]?.parent; p != null; p = p.parent) {
          if (p.id != null && promotedIds.contains(p.id)) {
            hasAnc = true;
            break;
          }
        }
        if (!hasAnc) patchRoots.add(id);
      }

      final rootEntries = <(String, List<_SavedBox>)>[for (final rid in patchRoots) (rid, reuse.boxEntriesById[rid]!)];

      // Build dirty set covering changedIds, any dirty-descendant subtrees, and
      // their ancestors up to each patch root.
      final dirtyIds = <String>{...changedIds, ...promotedIds};
      void addDesc(Node n) {
        if (n.id case final nid?) dirtyIds.add(nid);
        for (final k in n.kids) {
          if (k is Node) addDesc(k);
        }
      }

      for (final id in dirtyDescIds) {
        if (ref._byId[id] case final n?) addDesc(n);
      }
      for (final id in changedIds) {
        for (var p = ref._byId[id]?.parent; p != null; p = p.parent) {
          if (p.id case final pid?) {
            dirtyIds.add(pid);
            if (patchRoots.contains(pid)) break;
          }
        }
      }

      final replacements = Map<X, X>.identity();
      final patchedAllIds = <String>{};
      final patchFlexLine = <String>{};
      final patchPlainFlex = <String>{};
      final patchTracks = <String>{};
      final patchPlainGrid = <String>{};
      final patchTableBox = <String>{};
      final patchPlainTable = <String>{};
      final wasVp = (mathViewportWidth, mathViewportHeight);
      mathViewportWidth = ref.page.width;
      mathViewportHeight = ref.page.height;
      try {
        for (final (rid, entries) in rootEntries) {
          final oldRoot = ref._byId[rid]!;
          final patchedSubtree = oldRoot.overlaySubtreeOnBand(key, bandWidth, oldRoot.parent, bandBaseById, effHints);
          final patchedById = <String, Node>{};
          final oldToNew = Map<Node, Node>.identity();
          final orderPatch = Map<Node, int>.identity();
          void pairSub(Node o, Node n) {
            oldToNew[o] = n;
            orderPatch[n] = ref._orderOf(o);
            if (n.id case final nid?) patchedById[nid] = n;
            var oi = 0, ni = 0;
            while (oi < o.kids.length && ni < n.kids.length) {
              while (oi < o.kids.length && o.kids[oi] is! Node) {
                oi++;
              }
              while (ni < n.kids.length && n.kids[ni] is! Node) {
                ni++;
              }
              if (oi < o.kids.length && ni < n.kids.length) {
                pairSub(o.kids[oi++] as Node, n.kids[ni++] as Node);
              }
            }
          }

          pairSub(oldRoot, patchedSubtree);
          final patcher = Emitter._forPatch(ref, patchedById, dirtyIds, oldToNew: oldToNew, orderPatch: orderPatch);
          final parent = oldRoot.parent;
          final swapIdx = parent == null ? -1 : parent.kids.indexOf(oldRoot);
          if (parent != null && swapIdx >= 0) parent.kids[swapIdx] = patchedSubtree;
          try {
            for (final saved in entries) {
              _Flow._nestedFlows[patchedSubtree] = saved.boxNestedFlow;
              _Flex._lifts[patchedSubtree] = saved.boxLifted;
              _Positioned._inParentLayout[patchedSubtree] = saved.boxInParentLayout;
              patcher._textBase = saved.boxTextBase;
              patcher._restoreSlots(patchedSubtree, saved.boxSlots);
              replacements[saved.tree] = patcher._buildBox(patchedSubtree, saved.boxCtx!, saved.boxFrame);
            }
          } finally {
            if (parent != null && swapIdx >= 0) parent.kids[swapIdx] = oldRoot;
          }
          _usesCssBox |= patcher._usesCssBox;
          _usesPictures |= patcher._usesPictures;
          usesTabBar |= patcher.usesTabBar;
          _usesUi |= patcher._usesUi;
          pictureIds.addAll(patcher.pictureIds);
          variantTableBoxIds.addAll(patcher._emittedTableBoxIds);
          if (kinds != null) {
            patchedAllIds.addAll(patchedById.keys);
            patchFlexLine.addAll(patcher._emittedFlexLineIds);
            patchPlainFlex.addAll(patcher._emittedPlainFlexIds);
            patchTracks.addAll(patcher._emittedTracksIds);
            patchPlainGrid.addAll(patcher._emittedPlainGridIds);
            patchTableBox.addAll(patcher._emittedTableBoxIds);
            patchPlainTable.addAll(patcher._emittedPlainTableIds);
          }
        }
      } finally {
        mathViewportWidth = wasVp.$1;
        mathViewportHeight = wasVp.$2;
      }
      if (kinds != null && patchedAllIds.isNotEmpty) {
        kinds.patchedIds.addAll(patchedAllIds);
        kinds.flexLine.addAll(patchFlexLine);
        kinds.plainFlex.addAll(patchPlainFlex);
        kinds.tracks.addAll(patchTracks);
        kinds.plainGrid.addAll(patchPlainGrid);
        kinds.tableBox.addAll(patchTableBox);
        kinds.plainTable.addAll(patchPlainTable);
      }
      return reuse.patchTree(replacements);
    }

    X? tryPatchFrameBand(
      String targetId,
      Map<String, String> frameStyle,
      _BoxCache? reuse, {
      ({
        Set<String> flexLine,
        Set<String> plainFlex,
        Set<String> tracks,
        Set<String> plainGrid,
        Set<String> tableBox,
        Set<String> plainTable,
      })?
      kinds,
    }) {
      if (!tokens.sourceOnly ||
          reuse == null ||
          reuse.rootTree == null ||
          !reuse.indexed ||
          reuse.reference._hasFloats) {
        return null;
      }
      final ref = reuse.reference;
      final old = ref._byId[targetId];
      if (old == null) return null;
      if (old.tag != 'html' &&
          old.tag != 'body' &&
          old.tag != 'svg' &&
          (frameStyle['float'] == null || frameStyle['float'] == old['float'])) {
        final parentHidden = old.parent != null && ref._hidden(old.parent!);
        final selfStillHidden = ref._display(old) == 'none' && (frameStyle['display'] ?? 'none') == 'none';
        if (parentHidden || selfStillHidden) {
          if (kinds != null) {
            kinds.flexLine.addAll(ref._emittedFlexLineIds);
            kinds.plainFlex.addAll(ref._emittedPlainFlexIds);
            kinds.tracks.addAll(ref._emittedTracksIds);
            kinds.plainGrid.addAll(ref._emittedPlainGridIds);
            kinds.tableBox.addAll(ref._emittedTableBoxIds);
            kinds.plainTable.addAll(ref._emittedPlainTableIds);
          }
          return reuse.rootTree!;
        }
      }
      final nextSelf =
          Node(
              id: old.id,
              tag: old.tag,
              name: old.name,
              attrs: old.attrs,
              style: {...old.style, ...frameStyle},
              vars: old.vars,
              logicalStyle: old.logicalStyle,
              uaProperties: old.uaProperties,
              text: old.text,
              svg: old.svg,
              parent: old.parent,
              ranges: old.ranges,
              states: old.states,
              starting: old.starting,
              control: old.control,
              hookAttrs: old.hookAttrs,
              natural: old.natural,
              slotExpr: old.slotExpr,
              slotLoop: old.slotLoop,
              hostSlot: old.hostSlot,
              hostRepeat: old.hostRepeat,
              hostHook: old.hostHook,
              component: old.component,
              callback: old.callback,
              events: old.events,
              parts: old.parts,
              originalTag: old.originalTag,
              accessibleName: old.accessibleName,
              accessibleDescription: old.accessibleDescription,
              interactive: old.interactive,
            )
            ..pseudo = old.pseudo
            ..active = old.active
            ..frame = frameStyle
            ..placeholder = old.placeholder;
      final match = reuse.localPatchTarget(old, nextSelf);
      if (match == null) return null;
      final target = match.target;
      Node? cur = target.pseudo != null ? target.parent : target;
      String? patchRootId;
      List<_SavedBox>? entries;
      while (cur != null) {
        final cid = cur.id;
        if (cid != null && cur.tag != 'html' && cur.tag != 'body') {
          final cand = reuse.boxEntriesById[cid];
          if (cand != null &&
              cand.isNotEmpty &&
              cand.every(
                (saved) =>
                    saved.boxCtx != null &&
                    (identical(saved.tree, reuse.rootTree) || reuse.parentMap.containsKey(saved.tree)),
              )) {
            patchRootId = cid;
            entries = cand;
            break;
          }
        }
        cur = cur.parent;
      }
      if (patchRootId == null || entries == null) return null;
      final oldRoot = ref._byId[patchRootId]!;
      final patchedSubtree = oldRoot.atFrame(targetId, frameStyle, oldRoot.parent);
      final patchedById = <String, Node>{};
      final oldToNew = Map<Node, Node>.identity();
      final orderPatch = Map<Node, int>.identity();
      void pairSub(Node o, Node n) {
        oldToNew[o] = n;
        orderPatch[n] = ref._orderOf(o);
        if (n.id case final nid?) patchedById[nid] = n;
        var oi = 0, ni = 0;
        while (oi < o.kids.length && ni < n.kids.length) {
          while (oi < o.kids.length && o.kids[oi] is! Node) {
            oi++;
          }
          while (ni < n.kids.length && n.kids[ni] is! Node) {
            ni++;
          }
          if (oi < o.kids.length && ni < n.kids.length) {
            pairSub(o.kids[oi++] as Node, n.kids[ni++] as Node);
          }
        }
      }

      pairSub(oldRoot, patchedSubtree);
      final dirtyIds = <String>{targetId, patchRootId};
      if (match.dirtyDescendants) {
        void addDesc(Node n) {
          if (n.id case final nid?) dirtyIds.add(nid);
          for (final k in n.kids) {
            if (k is Node) addDesc(k);
          }
        }

        addDesc(old);
      }
      for (var p = old.parent; p != null; p = p.parent) {
        if (p.id case final pid?) {
          dirtyIds.add(pid);
          if (pid == patchRootId) break;
        }
      }
      final patcher = Emitter._forPatch(ref, patchedById, dirtyIds, oldToNew: oldToNew, orderPatch: orderPatch);
      final replacements = Map<X, X>.identity();
      final wasVp = (mathViewportWidth, mathViewportHeight);
      mathViewportWidth = ref.page.width;
      mathViewportHeight = ref.page.height;
      final parent = oldRoot.parent;
      final swapIdx = parent == null ? -1 : parent.kids.indexOf(oldRoot);
      if (parent != null && swapIdx >= 0) parent.kids[swapIdx] = patchedSubtree;
      try {
        for (final saved in entries) {
          _Flow._nestedFlows[patchedSubtree] = saved.boxNestedFlow;
          _Flex._lifts[patchedSubtree] = saved.boxLifted;
          _Positioned._inParentLayout[patchedSubtree] = saved.boxInParentLayout;
          patcher._textBase = saved.boxTextBase;
          patcher._restoreSlots(patchedSubtree, saved.boxSlots);
          replacements[saved.tree] = patcher._buildBox(patchedSubtree, saved.boxCtx!, saved.boxFrame);
        }
      } finally {
        if (parent != null && swapIdx >= 0) parent.kids[swapIdx] = oldRoot;
        mathViewportWidth = wasVp.$1;
        mathViewportHeight = wasVp.$2;
      }
      _usesCssBox |= patcher._usesCssBox;
      _usesPictures |= patcher._usesPictures;
      usesTabBar |= patcher.usesTabBar;
      _usesUi |= patcher._usesUi;
      pictureIds.addAll(patcher.pictureIds);
      variantTableBoxIds.addAll(patcher._emittedTableBoxIds);
      if (kinds != null) {
        for (final id in ref._emittedFlexLineIds) {
          if (!patchedById.containsKey(id)) kinds.flexLine.add(id);
        }
        for (final id in ref._emittedPlainFlexIds) {
          if (!patchedById.containsKey(id)) kinds.plainFlex.add(id);
        }
        for (final id in ref._emittedTracksIds) {
          if (!patchedById.containsKey(id)) kinds.tracks.add(id);
        }
        for (final id in ref._emittedPlainGridIds) {
          if (!patchedById.containsKey(id)) kinds.plainGrid.add(id);
        }
        for (final id in ref._emittedTableBoxIds) {
          if (!patchedById.containsKey(id)) kinds.tableBox.add(id);
        }
        for (final id in ref._emittedPlainTableIds) {
          if (!patchedById.containsKey(id)) kinds.plainTable.add(id);
        }
        kinds.flexLine.addAll(patcher._emittedFlexLineIds);
        kinds.plainFlex.addAll(patcher._emittedPlainFlexIds);
        kinds.tracks.addAll(patcher._emittedTracksIds);
        kinds.plainGrid.addAll(patcher._emittedPlainGridIds);
        kinds.tableBox.addAll(patcher._emittedTableBoxIds);
        kinds.plainTable.addAll(patcher._emittedPlainTableIds);
      }
      return reuse.patchTree(replacements);
    }

    X lowerSingleBandFallback(
      Page bp,
      _LoweringCache? cache,
      _BoxCache? previous,
      Set<String>? effHints,
      Call? expectedTextBase,
      bool hasSvgDefChange, {
      ({
        Set<String> patchedIds,
        Set<String> flexLine,
        Set<String> plainFlex,
        Set<String> tracks,
        Set<String> plainGrid,
        Set<String> tableBox,
        Set<String> plainTable,
      })?
      kinds,
    }) {
      final v =
          Emitter(
              bp,
              tokens,
              options: options,
              projection: projection,
              svgs: _svgs,
              origin: _origin,
              screenVars: screenVars,
              hintDirtyIds: effHints,
              rasterFiles: _rasterFiles,
              svgFiles: _svgFiles,
              pictureFiles: _pictureFiles,
              labelForIds: _labelForIds,
            )
            .._svgRefCache = hasSvgDefChange ? null : svgRefs
            .._bandCaches = cache
            .._reuseBoxes = previous
            .._recordBoxes = null
            .._rootHolds = _rootHolds
            .._textBase = expectedTextBase
            .._cascadePlan = _cascadePlan
            .._forceFlexLineIds = cache?.forceFlexLineIds ?? _forceFlexLineIds
            .._forceTracksIds = cache?.forceTracksIds ?? _forceTracksIds
            .._forceTableBoxIds = cache?.forceTableBoxIds ?? _forceTableBoxIds
            .._lowerTree();
      _usesCssBox |= v._usesCssBox;
      _usesPictures |= v._usesPictures;
      usesTabBar |= v.usesTabBar;
      _usesUi |= v._usesUi;
      _usesStates |= v._usesStates;
      pictureIds.addAll(v.pictureIds);
      if (kinds != null) {
        kinds.flexLine.addAll(v._emittedFlexLineIds);
        kinds.plainFlex.addAll(v._emittedPlainFlexIds);
        kinds.tracks.addAll(v._emittedTracksIds);
        kinds.plainGrid.addAll(v._emittedPlainGridIds);
        kinds.tableBox.addAll(v._emittedTableBoxIds);
        kinds.plainTable.addAll(v._emittedPlainTableIds);
      }
      variantTableBoxIds.addAll(v._emittedTableBoxIds);
      return v._tree!;
    }

    X lowered(Page p, {String? key, Map<num, Page>? bandPages, Set<String>? hintIds, String? prefixKey}) {
      final captureShared = key != null && key == component;
      final capturePrefix = key != null && !captureShared && prefixRevealers.contains(key);
      if (captureShared) {
        shared = _LoweringCache(_owned, this)
          ..forceFlexLineIds.addAll(_bandCaches?.forceFlexLineIds ?? _forceFlexLineIds)
          ..forceTracksIds.addAll(_bandCaches?.forceTracksIds ?? _forceTracksIds)
          ..forceTableBoxIds.addAll(_bandCaches?.forceTableBoxIds ?? _forceTableBoxIds);
      }
      if (capturePrefix) {
        prefixCaches[key] = _LoweringCache(_owned, this)
          ..forceFlexLineIds.addAll(_bandCaches?.forceFlexLineIds ?? _forceFlexLineIds)
          ..forceTracksIds.addAll(_bandCaches?.forceTracksIds ?? _forceTracksIds)
          ..forceTableBoxIds.addAll(_bandCaches?.forceTableBoxIds ?? _forceTableBoxIds);
      }
      final useShared = !capturePrefix && component != null && (key?.split(' ').contains(component) ?? false);
      final _LoweringCache? cache;
      final _BoxCache? previous;
      if (captureShared) {
        cache = shared;
        previous = _bandCaches?.bands[p.width];
      } else if (capturePrefix) {
        cache = prefixCaches[key];
        previous = _bandCaches?.bands[p.width];
      } else if (prefixKey != null && prefixCaches[prefixKey] != null) {
        cache = prefixCaches[prefixKey];
        previous = cache!.bands[p.width];
      } else {
        cache = useShared ? shared ?? _bandCaches : _bandCaches;
        previous = cache?.bands[p.width];
      }
      final projectBase =
          !captureShared &&
          !capturePrefix &&
          prefixKey == null &&
          (key != null && key == local ||
              needsProjectedBase && !useShared && (key == null || !key.startsWith('scheme:') && !key.contains(' ')));
      if (projectBase) {
        needsProjectedBase = false;
        if (key != null) projectedBaseDirtyIds = deltaIdsFor(key);
      }
      final record = captureShared || capturePrefix || projectBase ? _BoxCache() : null;
      if (record != null) cache!.bands[p.width] = record;
      final pages = bandPages ?? _otherBandPages(p, bands);
      if (captureShared) {
        sharedBasePage = p;
        sharedOtherBands = pages;
      } else if (capturePrefix) {
        prefixBasePages[key] = p;
        prefixOtherBands[key] = pages;
      }
      final effHints = captureShared || capturePrefix || projectBase || hintIds == null
          ? null
          : (!useShared && prefixKey == null && projectedBaseDirtyIds.isNotEmpty
                ? {...hintIds, ...projectedBaseDirtyIds}
                : hintIds);
      final isDarkKey = key != null && (key == 'scheme:dark' || key.split(' ').contains('scheme:dark'));
      final hasSvgDefChange =
          effHints == null ||
          effHints.any((id) {
            final orig = _byId[id];
            return orig != null &&
                orig.states.values.any(
                  (d) => d.svg != null && (d.svg!.contains('<symbol') || d.svg!.contains('<defs')),
                );
          });
      final v =
          Emitter(
              p,
              tokens,
              options: options,
              projection: projection,
              svgs: _svgs,
              origin: _origin,
              screenVars: screenVars,
              hintDirtyIds: effHints,
              rasterFiles: _rasterFiles,
              svgFiles: _svgFiles,
              pictureFiles: _pictureFiles,
              labelForIds: _labelForIds,
            )
            .._svgRefCache = hasSvgDefChange ? null : svgRefs
            .._bandCaches = cache
            .._reuseBoxes = previous
            .._recordBoxes = record
            .._rootHolds = _holdsOver([p, ...pages.values])
            .._textBase = (isDarkKey ? _textBaseDark : null) ?? _textBase
            .._cascadePlan = _cascadePlan
            .._forceFlexLineIds = cache?.forceFlexLineIds ?? _forceFlexLineIds
            .._forceTracksIds = cache?.forceTracksIds ?? _forceTracksIds
            .._forceTableBoxIds = cache?.forceTableBoxIds ?? _forceTableBoxIds
            .._lowerTree();
      if (bands.length > 1) {
        v._mergeBands(bands, pages, effHints);
      }
      variantTableBoxIds.addAll(v._emittedTableBoxIds);
      variantTableBoxIds.addAll(v._forceTableBoxIds);
      _usesCssBox |= v._usesCssBox;
      _usesPictures |= v._usesPictures;
      usesTabBar |= v.usesTabBar;
      _usesUi |= v._usesUi;
      _usesStates |= v._usesStates;
      pictureIds.addAll(v.pictureIds);
      return v._tree!;
    }

    // HTML radio groups: when a node hides on `initId:not(:checked)`
    // (`display: none`) and a sibling radio `otherId` in the same `name` group
    // doesn't explicitly override it, checking `otherId` unchecks `initId`, so
    // propagate `display: none` to `otherId:checked` (matching h2f/reader).
    for (final members in _radioGroups().values) {
      if (members.length < 2) continue;
      String? initCheckedId;
      for (final m in members) {
        if (m.attrs.containsKey('checked')) initCheckedId = m.id;
      }
      if (initCheckedId == null) continue;
      final neg = '$initCheckedId:not(:checked)';
      final hideIds = exactIdsByStateKey[neg];
      if (hideIds == null || hideIds.isEmpty) continue;
      for (final id in hideIds.toList()) {
        final node = _byId[id];
        final negDiff = node?.states[neg];
        if (node == null || negDiff == null || negDiff.style['display'] != 'none') continue;
        for (final m in members) {
          if (m.id == initCheckedId) continue;
          final sibKey = '${m.id}:checked';
          if (!node.states.containsKey(sibKey)) {
            node.states[sibKey] = negDiff;
            (exactIdsByStateKey[sibKey] ??= {}).add(id);
          }
        }
      }
    }

    // Reuse the merged tree whenever every band resolves to its exact base tree.
    X? sharedMergedTree;
    final prefixMergedTrees = <String, X>{};

    for (final k in keys) {
      final isCapture = k == component || prefixRevealers.contains(k);
      final parts = k.contains(' ') ? k.split(' ') : const <String>[];
      final useShared = !isCapture && component != null && parts.contains(component) && sharedBasePage != null;
      final prefixKey = !isCapture && !useShared && parts.length == 2 && prefixBasePages.containsKey(parts.first)
          ? parts.first
          : null;
      final isProject =
          !isCapture &&
          prefixKey == null &&
          (k == local ||
              (needsProjectedBase &&
                  !useShared &&
                  !k.startsWith('scheme:') &&
                  !k.startsWith('media:') &&
                  !k.contains(' ')));
      if (isCapture || isProject) {
        final t = lowered(page.inState(k), key: k);
        if (k == component) sharedMergedTree = t;
        if (prefixRevealers.contains(k)) prefixMergedTrees[k] = t;
        trees.add(t);
      } else {
        final skipPart = useShared ? component : prefixKey;
        final delta = deltaIdsFor(k, skipPart: skipPart);
        final refBase = useShared ? sharedBasePage! : (prefixKey != null ? prefixBasePages[prefixKey]! : page);
        final refBands = useShared
            ? sharedOtherBands!
            : (prefixKey != null ? prefixOtherBands[prefixKey]! : baseOtherBands);
        final refMergedTree = useShared
            ? sharedMergedTree
            : (prefixKey != null ? prefixMergedTrees[prefixKey] : trees.first);
        final cache = prefixKey != null && prefixCaches[prefixKey] != null
            ? prefixCaches[prefixKey]!
            : (useShared ? (shared ?? _bandCaches) : _bandCaches);
        final effHints = (!useShared && prefixKey == null && projectedBaseDirtyIds.isNotEmpty)
            ? {...delta, ...projectedBaseDirtyIds}
            : delta;
        final isDarkKey = k == 'scheme:dark' || k.split(' ').contains('scheme:dark');
        final expectedTextBase = (isDarkKey ? _textBaseDark : null) ?? _textBase;
        final hasSvgDefChange = effHints.any((id) {
          final orig = _byId[id];
          return orig != null &&
              orig.states.values.any((d) => d.svg != null && (d.svg!.contains('<symbol') || d.svg!.contains('<defs')));
        });

        X? patchedMerged;
        if (!hasSvgDefChange && cache != null) {
          final baseBoxCache = cache.bands[refBase.width];
          final kinds = bands.length > 1 && !options.referenceOnly
              ? (
                  patchedIds: <String>{},
                  flexLine: <String>{},
                  plainFlex: <String>{},
                  tracks: <String>{},
                  plainGrid: <String>{},
                  tableBox: <String>{},
                  plainTable: <String>{},
                )
              : null;
          final basePatched = tryPatchBand(
            k,
            -1,
            baseBoxCache,
            baseBandById[-1]!,
            effHints,
            expectedTextBase,
            kinds: kinds,
          );
          if (bands.length <= 1) {
            patchedMerged = basePatched;
          } else {
            // Hybrid per-band patching: reuse fast local patches for every band
            // that qualifies and fall back to single-band lowering only for
            // bands that actually have layout/structural changes.
            final bandTrees = <X>[];
            final patchedRefs = <Emitter>[];
            var allUnchanged = refMergedTree != null;
            final baseBandIdx = bands.lastIndexWhere((b) => b <= refBase.width);
            for (final (bi, from) in bands.indexed) {
              if (bi == baseBandIdx) {
                if (basePatched != null && baseBoxCache != null) patchedRefs.add(baseBoxCache.reference);
                final bt =
                    basePatched ??
                    lowerSingleBandFallback(
                      page.overlayStateOnBand(k, -1, refBase, baseBandById[-1]!, delta),
                      cache,
                      baseBoxCache,
                      effHints,
                      expectedTextBase,
                      hasSvgDefChange,
                      kinds: kinds,
                    );
                if (allUnchanged && !identical(bt, baseBoxCache?.rootTree)) allUnchanged = false;
                bandTrees.add(bt);
                continue;
              }
              final bCache = cache.bands[from.toDouble()];
              final bp = tryPatchBand(k, from, bCache, baseBandById[from]!, effHints, expectedTextBase, kinds: kinds);
              if (bp != null && bCache != null) patchedRefs.add(bCache.reference);
              final bt =
                  bp ??
                  lowerSingleBandFallback(
                    page.overlayStateOnBand(k, from, refBands[from]!, baseBandById[from]!, delta),
                    cache,
                    bCache ?? baseBoxCache,
                    effHints,
                    expectedTextBase,
                    hasSvgDefChange,
                    kinds: kinds,
                  );
              if (allUnchanged && !identical(bt, bCache?.rootTree)) allUnchanged = false;
              bandTrees.add(bt);
            }
            // Check container-kind conflicts in O(patchedIds) instead of copying
            // every untouched element ID across every band on every variant.
            var hasContainerConflict = false;
            if (kinds != null) {
              for (final id in kinds.patchedIds) {
                for (final r in patchedRefs) {
                  if (r._emittedFlexLineIds.contains(id)) kinds.flexLine.add(id);
                  if (r._emittedPlainFlexIds.contains(id)) kinds.plainFlex.add(id);
                  if (r._emittedTracksIds.contains(id)) kinds.tracks.add(id);
                  if (r._emittedPlainGridIds.contains(id)) kinds.plainGrid.add(id);
                  if (r._emittedTableBoxIds.contains(id)) kinds.tableBox.add(id);
                  if (r._emittedPlainTableIds.contains(id)) kinds.plainTable.add(id);
                }
              }
              hasContainerConflict =
                  kinds.flexLine.intersection(kinds.plainFlex).isNotEmpty ||
                  kinds.tracks.intersection(kinds.plainGrid).isNotEmpty ||
                  kinds.tableBox.intersection(kinds.plainTable).isNotEmpty;
              if (!hasContainerConflict && patchedRefs.length < bands.length) {
                for (final r in patchedRefs) {
                  if (kinds.flexLine.any(r._emittedPlainFlexIds.contains) ||
                      kinds.plainFlex.any(r._emittedFlexLineIds.contains) ||
                      kinds.tracks.any(r._emittedPlainGridIds.contains) ||
                      kinds.plainGrid.any(r._emittedTracksIds.contains) ||
                      kinds.tableBox.any(r._emittedPlainTableIds.contains) ||
                      kinds.plainTable.any(r._emittedTableBoxIds.contains)) {
                    hasContainerConflict = true;
                    break;
                  }
                }
              }
            }
            if (allUnchanged) {
              patchedMerged = refMergedTree;
            } else if (!hasContainerConflict) {
              final prevCaches = _bandCaches;
              final prevRecord = _recordBoxes;
              final prevBandStarts = _bandStarts;
              final prevBaseBand = _baseBand;
              _bandCaches = cache;
              _recordBoxes = null;
              _bandStarts = _mergeStarts;
              _baseBand = baseBandIdx;
              _mergingBands = true;
              try {
                final merged = _mergeAll(bandTrees);
                patchedMerged = options.sourceShapeOnly ? merged : _fitMerged(merged);
              } finally {
                _mergingBands = false;
                _bandCaches = prevCaches;
                _recordBoxes = prevRecord;
                _bandStarts = prevBandStarts;
                _baseBand = prevBaseBand;
              }
            }
          }
        }
        if (patchedMerged != null) {
          trees.add(patchedMerged);
        } else {
          final p = page.overlayStateOnBand(k, -1, refBase, baseBandById[-1]!, delta);
          final bPages = bands.length > 1
              ? {
                  for (final e in refBands.entries)
                    e.key: page.overlayStateOnBand(k, e.key, e.value, baseBandById[e.key]!, delta),
                }
              : const <num, Page>{};
          trees.add(lowered(p, key: k, bandPages: bPages, hintIds: delta, prefixKey: prefixKey));
        }
      }
      groups.add(_Group(k, anim: false));
    }
    for (final (id, tracks) in anims) {
      for (final t in tracks) {
        for (final (offset, style, easing) in t.frames) {
          X? patchedFrame;
          if (_bandCaches != null) {
            final baseBandIdx = bands.lastIndexWhere((b) => b <= page.width);
            final baseBoxCache = _bandCaches!.bands[page.width];
            final frameKinds = bands.length > 1 && !options.referenceOnly
                ? (
                    flexLine: <String>{},
                    plainFlex: <String>{},
                    tracks: <String>{},
                    plainGrid: <String>{},
                    tableBox: <String>{},
                    plainTable: <String>{},
                  )
                : null;
            final basePatched = tryPatchFrameBand(id, style, baseBoxCache, kinds: frameKinds);
            if (bands.length <= 1) {
              patchedFrame = basePatched;
            } else if (basePatched != null) {
              final bandTrees = <X>[];
              var ok = true;
              var allUnchanged = identical(basePatched, baseBoxCache?.rootTree);
              for (final (bi, from) in bands.indexed) {
                if (bi == baseBandIdx) {
                  bandTrees.add(basePatched);
                  continue;
                }
                final bCache = _bandCaches!.bands[from.toDouble()];
                final bp = tryPatchFrameBand(id, style, bCache, kinds: frameKinds);
                if (bp == null) {
                  ok = false;
                  break;
                }
                if (allUnchanged && !identical(bp, bCache?.rootTree)) allUnchanged = false;
                bandTrees.add(bp);
              }
              final hasContainerConflict =
                  frameKinds != null &&
                  (frameKinds.flexLine.intersection(frameKinds.plainFlex).isNotEmpty ||
                      frameKinds.tracks.intersection(frameKinds.plainGrid).isNotEmpty ||
                      frameKinds.tableBox.intersection(frameKinds.plainTable).isNotEmpty);
              if (ok) {
                if (allUnchanged) {
                  patchedFrame = trees.first;
                } else if (!hasContainerConflict) {
                  final prevRecord = _recordBoxes;
                  final prevBandStarts = _bandStarts;
                  final prevBaseBand = _baseBand;
                  _recordBoxes = null;
                  _bandStarts = _mergeStarts;
                  _baseBand = baseBandIdx;
                  _mergingBands = true;
                  try {
                    patchedFrame = _fitMerged(_mergeAll(bandTrees));
                  } finally {
                    _mergingBands = false;
                    _recordBoxes = prevRecord;
                    _bandStarts = prevBandStarts;
                    _baseBand = prevBaseBand;
                  }
                }
              }
            }
          }
          if (patchedFrame != null) {
            trees.add(patchedFrame);
          } else {
            final bPages = bands.length > 1
                ? {for (final e in baseOtherBands.entries) e.key: e.value.atFrame(id, style)}
                : const <num, Page>{};
            trees.add(lowered(page.atFrame(id, style), bandPages: bPages, hintIds: {id}));
          }
          groups.add(_Group('anim:$id', anim: true, track: t.property, offset: offset, easing: easing));
        }
      }
    }
    if (!options.referenceOnly && _emittedPlainTableIds.isNotEmpty) {
      final needTableBox = variantTableBoxIds.intersection(_emittedPlainTableIds)..removeAll(_forceTableBoxIds);
      if (needTableBox.isNotEmpty) {
        _pendingVariantTableBoxIds.addAll(needTableBox);
        return;
      }
    }
    if (Platform.environment.containsKey('H2F_TIMING')) {
      stderr.writeln(
        '${page.id} variants: ${keys.length} keys, ${trees.length - 1 - keys.length} frames, lowered in ${_clock.elapsedMilliseconds} ms',
      );
      _clock.reset();
    }
    _variants = _Variants(groups);
    _tree = _mergeAll(trees);
    _variants = null;
    if (Platform.environment.containsKey('H2F_TIMING')) {
      stderr.writeln('${page.id} variants merged in ${_clock.elapsedMilliseconds} ms');
    }
    _motionTables(keys);
    _usesStates = true;
  }

  /// A value the variants change: the base's under each state key that
  /// changes it (`sv`), the frames' through each animation (`kv`).
  X _variantLeaf(List<X> xs) {
    final v = _variants!;
    var out = xs[0];
    // One `sv` per run of keys with one holder: its own keys short
    // (`:hover`), in the order they apply.
    final runs = <(String, List<String>, List<X>)>[];
    // Track what the runtime already evaluates to from the emitted keys when
    // all atoms of a higher-rank key are active. If the existing subset keys
    // already yield the same value, the compound key is provably redundant
    // (e.g., `scheme:dark card:hover btn:hover` where `btn:hover` changes nothing).
    X? darkVal;
    final emittedMedia = <(String, X)>[];
    final emitted = <(Set<String>, X)>[];
    bool redundantMedia(String key, bool isDark, X val) {
      var effective = isDark && darkVal != null ? darkVal : xs[0];
      for (final (prevKey, prevVal) in emittedMedia) {
        if (Emitter.mediaStateKeyImplies(key, prevKey)) effective = prevVal;
      }
      return identical(effective, val) || _same(effective, val);
    }

    bool redundant(int idx, X val) {
      final g = v.groups[idx];
      final atoms = g.atoms;
      var effective = g.isDark && darkVal != null ? darkVal : xs[0];
      for (final (prevKey, prevVal) in emittedMedia) {
        if (Emitter.mediaStateKeyImplies(g.key, prevKey)) effective = prevVal;
      }
      for (final (subAtoms, subVal) in emitted) {
        if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) effective = subVal;
      }
      return identical(effective, val) || _same(effective, val);
    }

    for (var i = 1; i < xs.length; i++) {
      final g = v.groups[i - 1];
      if (g.anim) continue;
      if (g.key == 'scheme:dark') {
        if (identical(xs[i], xs[0]) || _same(xs[i], xs[0])) continue;
        // The platform's brightness, no element's state. It is the first
        // key (_stateKeys), so the base it changes is what the others
        // change in turn.
        out = _dark(out, xs[i]);
        darkVal = xs[i];
        continue;
      }
      if (g.isPureMedia) {
        if (redundantMedia(g.key, g.isDark, xs[i])) continue;
        final cond = Emitter.pureMediaStateKeyToDart(g.key);
        if (cond == null) continue;
        emittedMedia.add((g.key, xs[i]));
        out = _mediaSelect(cond, xs[i], out);
        continue;
      }
      if (redundant(i - 1, xs[i])) continue;
      emitted.add((g.atoms, xs[i]));
      var effKey = g.key;
      if (_revealStripKey != null && effKey.startsWith('$_revealStripKey ')) {
        effKey = effKey.substring(_revealStripKey!.length + 1);
      }
      final holder = _so(_holderOf(effKey));
      _stateHolders.add(holder);
      final key = _sk(effKey);
      final short = _motionKey(holder, key);
      if (runs.isEmpty || runs.last.$1 != holder) runs.add((holder, [], []));
      runs.last.$2.add(short);
      runs.last.$3.add(xs[i]);
    }
    for (final (holder, keys, values) in runs) {
      out = Call('context.stateOf', pos: [Lit.string(holder), out, MapX(keys, values)], ctorConst: false);
    }
    final tracks = <String, List<(X, _Group)>>{};
    for (var i = 1; i < xs.length; i++) {
      final g = v.groups[i - 1];
      if (g.anim) tracks.putIfAbsent('${g.key}|${g.track}', () => []).add((xs[i], g));
    }
    for (final frames in tracks.values) {
      if (frames.every((f) => _same(f.$1, xs[0]))) continue;
      final eased = frames.any((f) => f.$2.easing != null);
      out = Call(
        'context.keyframes',
        pos: [
          Lit(str(_sk(frames.first.$2.key))),
          out,
          ListX([for (final f in frames) Lit(fmt(f.$2.offset))]),
          ListX([for (final f in frames) f.$1]),
          if (eased) ListX([for (final f in frames) Lit(f.$2.easing == null ? 'null' : _curve(f.$2.easing))]),
        ],
        ctorConst: false,
      );
    }
    return out;
  }

  /// [onVal] when viewport media predicate [condExpr] holds, else [offVal].
  /// Pushes the ternary down when both sides are the same constructor call
  /// differing in a single argument (mirroring [_dark]).
  X _mediaSelect(String condExpr, X onVal, X offVal) {
    X open(X x) => x is Tok && x.kind != 'c' && (options.sourceShapeOnly || x.kind != 't') ? x.value : x;
    final on = open(onVal), off = open(offVal);
    if (on.runtimeType == Call &&
        off.runtimeType == Call &&
        on is Call &&
        off is Call &&
        on.name == off.name &&
        on.name != darkScheme &&
        on.name != paletteColorCall &&
        on.pos.length == off.pos.length &&
        on.named.length == off.named.length &&
        on.named.keys.every(off.named.containsKey)) {
      final pos = [
        for (var i = 0; i < on.pos.length; i++)
          if (!_same(on.pos[i], off.pos[i])) i,
      ];
      final named = [
        for (final k in on.named.keys)
          if (!_same(on.named[k]!, off.named[k]!)) k,
      ];
      if (pos.length + named.length == 1) {
        return Call(
          on.name,
          pos: [
            for (var i = 0; i < on.pos.length; i++)
              pos.contains(i) ? _mediaSelect(condExpr, on.pos[i], off.pos[i]) : on.pos[i],
          ],
          named: {
            for (final e in on.named.entries)
              e.key: named.contains(e.key) ? _mediaSelect(condExpr, e.value, off.named[e.key]!) : e.value,
          },
          ctorConst: on.ctorConst,
        );
      }
    }
    return Sel('', Lit(condExpr, k: false), onVal, offVal);
  }

  /// [light] in the light scheme, [dark] in the dark: the test as deep as
  /// one argument of theirs is all that differs
  /// (`BoxDecoration(color: context.isDark ? a : b, ...)`).
  X _dark(X light, X dark) {
    // A shared value other than a colour or a text style is looked into: a
    // decoration whose colour alone differs.
    X open(X x) => x is Tok && x.kind != 'c' && (options.sourceShapeOnly || x.kind != 't') ? x.value : x;
    final l = open(light), d = open(dark);
    if (l.runtimeType == Call &&
        d.runtimeType == Call &&
        l is Call &&
        d is Call &&
        l.name == d.name &&
        l.name != darkScheme &&
        l.name != paletteColorCall &&
        l.pos.length == d.pos.length &&
        l.named.length == d.named.length &&
        l.named.keys.every(d.named.containsKey)) {
      final pos = [
        for (var i = 0; i < l.pos.length; i++)
          if (!_same(l.pos[i], d.pos[i])) i,
      ];
      final named = [
        for (final k in l.named.keys)
          if (!_same(l.named[k]!, d.named[k]!)) k,
      ];
      const multiDiffDarkStyles = {
        'BoxDecoration',
        'Border',
        'Border.all',
        'Border.fromBorderSide',
        'BorderSide',
        'BoxShadow',
        'TextStyle',
        'LinearGradient',
        'RadialGradient',
        'SweepGradient',
        'GradientBand',
        'InnerShadow',
        'OuterShadow',
        'ColorFilter.mode',
        'SvgTheme',
      };
      if (pos.length + named.length == 1 ||
          (options.sourceShapeOnly &&
              screenVars.themedColors.isNotEmpty &&
              pos.length + named.length > 1 &&
              multiDiffDarkStyles.contains(l.name))) {
        final mergedPos = [
          for (var i = 0; i < l.pos.length; i++) pos.contains(i) ? _dark(l.pos[i], d.pos[i]) : l.pos[i],
        ];
        final mergedNamed = {
          for (final e in l.named.entries) e.key: named.contains(e.key) ? _dark(e.value, d.named[e.key]!) : e.value,
        };
        if (pos.length + named.length == 1 ||
            !_containsDarkTernary(mergedPos) && !_containsDarkTernary(mergedNamed.values)) {
          return Call(l.name, pos: mergedPos, named: mergedNamed, ctorConst: l.ctorConst);
        }
      }
    }
    if (options.sourceShapeOnly && screenVars.themedColors.isNotEmpty) {
      final themed = _matchThemedColor(light, dark);
      if (themed != null) {
        return Call(paletteColorCall, pos: [Lit(themed), light, dark], ctorConst: false);
      }
    }
    return Call(darkScheme, pos: [light, dark], ctorConst: false);
  }

  String? _matchThemedColor(X light, X dark) {
    int? argbOf(X x) {
      final inner = x is Tok ? x.value : x;
      if (inner is! Call || inner.name != 'Color' || inner.pos.length != 1) return null;
      final lit = inner.pos.single;
      if (lit is! Lit) return null;
      final m = RegExp(r'^0x([0-9A-Fa-f]{8})$').firstMatch(lit.code.trim());
      return m == null ? null : int.tryParse(m[1]!, radix: 16);
    }

    final la = argbOf(light), da = argbOf(dark);
    if (la == null || da == null || la == da) return null;
    final lv = light is Tok ? light.cssVar : null;
    final dv = dark is Tok ? dark.cssVar : null;
    if (lv != null) {
      final entry = screenVars.themedColors[lv];
      if (entry != null && entry.light == la && entry.dark == da) return lv;
    }
    if (dv != null) {
      final entry = screenVars.themedColors[dv];
      if (entry != null && entry.light == la && entry.dark == da) return dv;
    }
    return screenVars.uniqueThemedColorByPair[(la, da)];
  }

  /// The element whose entry under [key] a value in the merge's element
  /// comes from: one the key changes, in it or under it (an inline box is
  /// part of the flow that holds it); the element itself where none is.
  String _holderOf(String key) {
    final ids = page.stateIndex[key] ?? const <String>[];
    if (ids.contains(_mergeOwner)) return _mergeOwner;
    bool under(Node? n) {
      for (var c = n; c != null; c = c.parent) {
        if (c.id == _mergeOwner) return true;
      }
      return false;
    }

    final inside = [
      for (final id in ids)
        if (under(_byId[id])) id,
    ];
    return inside.length == 1 ? inside.single : _mergeOwner;
  }

  /// The test an item of a list is there under, folding specificity-ordered
  /// variant overrides so compound states (e.g. hover+focus) override subset
  /// states accurately even when they restore the base presence value.
  String _variantTest(List<bool> on) {
    final v = _variants!;
    final baseTest = on[0] ? 'true' : 'false';
    String? darkTest;
    final emittedMedia = <(String, String)>[];
    final emitted = <(Set<String>, String)>[];
    final overrides = <(String, String)>[];
    for (var i = 1; i < on.length; i++) {
      final g = v.groups[i - 1];
      if (g.anim) continue;
      final t = on[i] ? 'true' : 'false';
      if (g.key == 'scheme:dark') {
        if (t != baseTest) darkTest = t;
        continue;
      }
      if (g.isPureMedia) {
        var effective = g.isDark && darkTest != null ? darkTest : baseTest;
        for (final (prevKey, prevT) in emittedMedia) {
          if (Emitter.mediaStateKeyImplies(g.key, prevKey)) effective = prevT;
        }
        if (effective == t) continue;
        emittedMedia.add((g.key, t));
        overrides.add((g.key, t));
        continue;
      }
      final atoms = g.atoms;
      var effective = g.isDark && darkTest != null ? darkTest : baseTest;
      for (final (prevKey, prevT) in emittedMedia) {
        if (Emitter.mediaStateKeyImplies(g.key, prevKey)) effective = prevT;
      }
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
      final cond = k == 'scheme:dark'
          ? 'context.isDark'
          : Emitter.isPureMediaStateKey(k)
          ? (Emitter.pureMediaStateKeyToDart(k) ?? 'false')
          : 'context.isOn(${str(_sk(k))})';
      expr = _boolIf(cond, t, expr);
    }
    return expr;
  }

  /// Each element's transitions under each key: the destination style's
  /// `transition-*` going there, the base's coming back (FORMAT v2), in
  /// each band of widths whose ranges set them differently (from the width
  /// each starts at).
  void _motionTables(List<String> keys) {
    final bands = page.bands;
    for (final k in keys) {
      if (Emitter.isPureMediaStateKey(k)) continue;
      for (final id in page.stateIndex[k] ?? const <String>[]) {
        final n = _byId[id];
        if (n == null) continue;
        final byBand = <int, (String?, String?)>{};
        (String?, String?)? last;
        for (final b in bands) {
          final t = _timingAt(n, k, b, n.changedAt(b, k));
          if (t != last) byBand[b] = t;
          last = t;
        }
        if (byBand.values.every((t) => t.$1 == null && t.$2 == null)) continue;
        (_motion[id] ??= {})[k] = byBand;
      }
    }
  }

  /// [n]'s transitions on [changed] under [key] at [width], going and coming
  /// back. A property it has from its parent and runs no transition of its
  /// own on follows the parent's: an svg's currentColor changes as the
  /// button's colour does.
  (String?, String?) _timingAt(Node n, String key, int width, Set<String> changed) {
    final (on, onText) = n.at(width, key);
    var into = _timingOf(on, changed), back = _timingOf(n.at(width).$1, changed);
    final parent = n.parent;
    if (parent == null || (into != null && back != null)) return (into, back);
    final (up, upText) = parent.at(width, key);
    final follow = {
      for (final p in changed)
        if (_inherited.contains(p) && _timingOf(on, {p}) == null && (on[p] ?? onText?[p]) == (up[p] ?? upText?[p])) p,
    };
    if (follow.isEmpty) return (into, back);
    final (pi, pb) = _timingAt(parent, key, width, follow);
    return (into ?? pi, back ?? pb);
  }

  /// The Timing code of the transition [style] runs on [changed], the
  /// longest of the ones that cover any of them; null for none.
  String? _timingOf(Map<String, String> style, Set<String> changed) {
    List<String> list(String p, String d) => [for (final s in splitCommas(style[p] ?? d)) s.trim()];
    final props = list('transition-property', 'all');
    final durs = list('transition-duration', '0s');
    final fns = list('transition-timing-function', 'ease');
    final delays = list('transition-delay', '0s');
    bool covers(String p, String c) =>
        p == 'all' ||
        p == c ||
        c.startsWith('$p-') ||
        (p == 'border-color' && c.startsWith('border-') && c.endsWith('-color')) ||
        (p == 'border-width' && c.startsWith('border-') && c.endsWith('-width')) ||
        (p == 'border-radius' && c.startsWith('border-') && c.endsWith('-radius')) ||
        (p == 'inset' && const {'top', 'right', 'bottom', 'left'}.contains(c));
    String? best;
    var longest = 0;
    for (var i = 0; i < props.length; i++) {
      final p = props[i];
      if (p == 'none' || !changed.any((c) => covers(p, c))) continue;
      final ms = _ms(durs[i % durs.length]), delay = _ms(delays[i % delays.length]);
      if (ms <= 0 && delay <= 0) continue;
      if (ms + delay <= longest) continue;
      longest = ms + delay;
      final curve = _curve(fns[i % fns.length]);
      best = delay == 0 ? 'Timing($ms, $curve)' : 'Timing($ms, $curve, delay: $delay)';
    }
    return best;
  }

  /// Expands owner-relative `:...` parts in [key] with [owner].
  static String _expandShortKey(String owner, String key) {
    if (key.startsWith(':')) return '$owner$key';
    if (!key.contains(' :')) return key;
    return key.replaceAll(' :', ' $owner:');
  }

  /// A key of [element]'s own in the motion table, short: `:hover` or
  /// `scheme:dark :hover`.
  static String _motionKey(String element, String key) {
    if (key.startsWith('$element:') && !key.contains(' ')) return key.substring(element.length);
    if (!key.contains(' ')) return key;
    final parts = key.split(' ');
    if (parts.any((p) => p.startsWith('$element:')) &&
        parts.every((p) => p == 'scheme:dark' || p.startsWith('media:') || p.startsWith('$element:'))) {
      return [for (final p in parts) p.startsWith('$element:') ? p.substring(element.length) : p].join(' ');
    }
    return key;
  }

  /// One way's timing as the motion table writes it: a name where the page
  /// uses it more than once; the way back only where it differs.
  String _timingCode(String? into, String? back) {
    final counts = _timingCounts ??= () {
      final counts = <String, int>{};
      for (final m in _motion.values) {
        for (final (a, b) in m.values.expand((bands) => bands.values)) {
          for (final t in {?a, ?b}) {
            counts[t] = (counts[t] ?? 0) + 1;
          }
        }
      }
      return counts;
    }();
    String name(String t) {
      if ((counts[t] ?? 0) < 2) return t;
      return _timingNames.putIfAbsent(t, () {
        final ms = RegExp(r'^Timing\((\d+)').firstMatch(t)?[1] ?? '';
        final delay = RegExp(r'delay: (\d+)').firstMatch(t)?[1];
        final curve = RegExp(r'^Timing\(\d+, Curves\.(\w+)').firstMatch(t)?[1] ?? 'cubic';
        final base = '_$curve$ms${delay == null ? '' : 'After$delay'}';
        var n = base;
        for (var i = 2; _timingNames.containsValue(n); i++) {
          n = '$base${String.fromCharCode(96 + i)}';
        }
        return n;
      });
    }

    if (into == back) return name(into ?? 'Timing.none');
    final to = into ?? 'Timing.none';
    final inner = to.substring(0, to.length - 1);
    final ret = name(back ?? 'Timing.none');
    return to == 'Timing.none' ? 'Timing(0, Curves.linear, back: $ret)' : '$inner, back: $ret)';
  }

  /// One key's timing in each band of widths: `Timing.widths` where a
  /// range sets it differently.
  String _bandTiming(Map<int, (String?, String?)> bands) {
    if (bands.length == 1) return _timingCode(bands.values.first.$1, bands.values.first.$2);
    return 'Timing.widths({${[for (final e in bands.entries) '${e.key}: ${_timingCode(e.value.$1, e.value.$2)}'].join(', ')}})';
  }

  /// A CSS easing function as a Flutter curve.
  String _curve(String? f) {
    final s = (f ?? 'ease').trim();
    switch (s) {
      case 'ease':
        return 'Curves.ease';
      case 'linear':
        return 'Curves.linear';
      case 'ease-in':
        return 'Curves.easeIn';
      case 'ease-out':
        return 'Curves.easeOut';
      case 'ease-in-out':
        return 'Curves.easeInOut';
      case 'step-start':
        return 'Steps(1, start: true)';
      case 'step-end':
        return 'Steps(1)';
    }
    final m = RegExp(r'^(cubic-bezier|steps)\((.*)\)$').firstMatch(s);
    if (m != null) {
      final args = [for (final a in splitCommas(m[2]!)) a.trim()];
      if (m[1] == 'cubic-bezier' && args.length == 4) {
        return 'Cubic(${args.map((a) => fmt(double.tryParse(a) ?? 0)).join(', ')})';
      }
      if (m[1] == 'steps' && args.isNotEmpty) {
        final start = args.length > 1 && (args[1] == 'start' || args[1] == 'jump-start');
        return 'Steps(${int.tryParse(args[0]) ?? 1}${start ? ', start: true' : ''})';
      }
    }
    stats.gap('easing $s');
    return 'Curves.linear';
  }

  /// [id]'s name in a state key ([_ownerNames]).
  String _so(String id) => options.keys ? id : (_ownerNames[id] ?? id);

  /// [key] with its owners named ([_so]): `e4:hover e5:focus` is
  /// `buyButton:hover email:focus`.
  String _sk(String key) {
    if (options.keys) return key;
    return [
      for (final part in key.split(' '))
        if (part.startsWith('scheme:') || part.startsWith('media:'))
          part
        else if (part.startsWith('anim:'))
          'anim:${_so(part.substring(5))}'
        else if (part.indexOf(':') case final at when at > 0)
          '${_so(part.substring(0, at))}${part.substring(at)}'
        else
          part,
    ].join(' ');
  }

  // Resolve form ownership once per radio in either pass. Node identity also
  // separates unnamed forms and avoids delimiter collisions in authored names.
  Map<(Node?, String), List<Node>> _radioGroups() {
    final groups = <(Node?, String), List<Node>>{};
    for (final e in _elements) {
      if (e.id == null || e.tag != 'input' || e.attrs['type']?.toLowerCase() != 'radio') continue;
      final name = e.attrs['name']?.trim();
      if (name != null && name.isNotEmpty) (groups[(_enclosingForm(e), name)] ??= []).add(e);
    }
    return groups;
  }

  Map<String, List<_StateWrite>> _buildToggles() {
    final out = <String, List<_StateWrite>>{};
    if (!options.states) return out;
    final byId = <String, Node>{
      for (final e in _elements)
        if (e.id != null) e.id!: e,
    };
    final byDomId = <String, Node>{
      for (final e in _elements)
        if (e.attrs['id'] case final d? when d.isNotEmpty) d: e,
    };

    final nextGroup = <String, int>{};
    String addGroup(String base, List<String> slots) {
      var index = nextGroup[base] ?? 1;
      String name;
      do {
        name = index == 1 ? base : '$base$index';
        index++;
      } while (_stateGroups.containsKey(name));
      nextGroup[base] = index;
      _stateGroups[name] = slots;
      return name;
    }

    void add(String id, String key, {String? group, String action = 'toggle', bool emitOnChanged = false}) {
      final list = out.putIfAbsent(id, () => []);
      if (list.any((e) => e.key == key)) return;
      list.add((key: key, group: group, action: action, emitOnChanged: emitOnChanged));
    }

    // 1. HTML5 declared openers and closers (`<details>/<summary>`,
    // `popovertarget`, `commandfor`, `<form method="dialog">`).
    final detailsGroups = <String, String>{};
    final detailsByName = <String, List<(Node, String)>>{};
    for (final k in page.openers.keys) {
      final targetId = k.split(':').first;
      final target = byId[targetId];
      if (target != null && target.tag == 'details') {
        final name = target.attrs['name']?.trim();
        if (name != null && name.isNotEmpty) {
          detailsByName.putIfAbsent(name, () => []).add((target, k));
        }
      }
    }
    for (final entry in detailsByName.entries) {
      if (entry.value.length >= 2) {
        final gName = addGroup('details', [for (final (_, k) in entry.value) _sk(k)]);
        for (final (_, k) in entry.value) {
          detailsGroups[k] = gName;
        }
      }
    }
    final checkedKeys = {
      for (final s in page.componentStates)
        for (final v in s.values) v.key,
    };
    final allOpenKeys = {...page.openers.keys, ...page.closers.keys}.difference(checkedKeys);
    for (final key in allOpenKeys) {
      final openers = (page.openers[key] ?? const <String>[]).toSet();
      final closers = (page.closers[key] ?? const <String>[]).toSet();
      for (final actor in {...openers, ...closers}) {
        final action = openers.contains(actor) && closers.contains(actor)
            ? 'toggle'
            : (openers.contains(actor) ? 'open' : 'close');
        add(actor, key, group: action == 'toggle' ? detailsGroups[key] : null, action: action);
      }
    }

    // 2. HTML5 checkboxes & radio groups (`:checked` / `:not(:checked)`), plus
    // associated `<label for="...">` and enclosing `<label>` elements.
    // HTML §4.10.5.1.13: every radio button sharing `(form, name)` belongs to the
    // same mutually-exclusive radio group whenever any member is styled on
    // `:checked` or rendered as a visible native control.
    final checkKeyOf = <String, String>{};
    bool isVisibleNativeCheck(Node e) =>
        !options.referenceOnly &&
        !options.keys &&
        !_isDisabled(e) &&
        e.tag == 'input' &&
        const {'checkbox', 'radio'}.contains((e.attrs['type'] ?? '').toLowerCase()) &&
        (e['appearance'] ?? 'auto') != 'none' &&
        !_isSrHiddenInput(e);

    for (final e in _elements) {
      final id = e.id;
      if (id == null) continue;
      final isRadio = e.tag == 'input' && (e.attrs['type'] ?? '').toLowerCase() == 'radio';
      final disabledInput = e.tag == 'input' && _isDisabled(e);
      if (disabledInput && !isRadio) continue;
      final s = _owned[id];
      if (s != null) {
        for (final t in s) {
          if (t != 'checked' && t != 'not(:checked)') continue;
          checkKeyOf[id] = '$id:$t';
        }
      }
      if (!disabledInput && !checkKeyOf.containsKey(id) && isVisibleNativeCheck(e)) {
        final initChecked = e.control?['checked'] == true || e.attrs.containsKey('checked');
        checkKeyOf[id] = initChecked ? '$id:not(:checked)' : '$id:checked';
      }
    }
    final radioGroupOf = <String, String>{};
    for (final members in _radioGroups().values) {
      if (members.length < 2) continue;
      if (!members.any((m) => !_isDisabled(m))) continue;
      if (!members.any((m) => m.id != null && checkKeyOf.containsKey(m.id))) continue;
      final slots = <String>[];
      for (final m in members) {
        final id = m.id!;
        final key = checkKeyOf.putIfAbsent(id, () {
          final initChecked = m.control?['checked'] == true || m.attrs.containsKey('checked');
          return initChecked ? '$id:not(:checked)' : '$id:checked';
        });
        slots.add(_sk(key));
      }
      final gName = addGroup(_stateGroupName(members) ?? 'radio', slots);
      for (final m in members) {
        radioGroupOf[m.id!] = gName;
      }
    }
    for (final entry in checkKeyOf.entries) {
      final target = byId[entry.key];
      if (target != null && _isDisabled(target)) continue;
      final isRadio = target != null && target.tag == 'input' && (target.attrs['type'] ?? '').toLowerCase() == 'radio';
      final group = radioGroupOf[entry.key];
      add(
        entry.key,
        entry.value,
        group: group,
        action: (isRadio && group == null) ? 'open' : 'toggle',
        emitOnChanged: true,
      );
    }
    // A JSX handler is an ordered list. Reconstructing it from the inverse
    // opener and closer indexes would both sort by target and lose duplicates.
    final orderedActors = <String>{};
    for (final actor in _elements) {
      final raw = actor.attrs['data-h2f-set'];
      final actorId = actor.id;
      if (raw == null || actorId == null || _isDisabled(actor)) continue;
      final Object? actions;
      try {
        actions = jsonDecode(raw);
      } on FormatException {
        continue;
      }
      if (actions is! List) continue;
      final writes = <_StateWrite>[];
      for (final entry in actions) {
        if (entry is! Map) continue;
        final target = byDomId[entry['control']];
        final id = target?.id;
        final key = checkKeyOf[id];
        // Chrome can carry the declaration on the control itself.
        if (key == null || (!checkedKeys.contains(key) && target?.control?['componentState'] == null)) continue;
        final group = radioGroupOf[id];
        final action = switch (entry['op']) {
          'check' => group == null ? 'open' : 'toggle',
          'uncheck' => 'close',
          'toggle' => entry['snapshot'] == true && writes.isNotEmpty ? 'invert' : 'toggle',
          _ => null,
        };
        if (action != null) writes.add((key: key, group: group, action: action, emitOnChanged: false));
      }
      if (writes.isEmpty) continue;
      orderedActors.add(actorId);
      final list = out.putIfAbsent(actorId, () => []);
      // A controlled checkbox's authored write replaces its native toggle.
      if (writes.any((w) => w.key == checkKeyOf[actorId])) list.removeWhere((w) => w.emitOnChanged);
      list.addAll(writes);
    }
    // Older pages carry only the inverse indexes.
    // What sets a component state is an opener or a closer of its control: of
    // a radio button, either one picks it. A check box is asked for by what it
    // becomes, also where its key is for being off.
    for (final key in checkedKeys) {
      final id = key.split(':').first;
      final own = checkKeyOf[id];
      if (own == null) continue;
      final openers = {...?page.openers[key]}, closers = {...?page.closers[key]};
      final group = radioGroupOf[id];
      for (final actor in {...openers, ...closers}) {
        if (orderedActors.contains(actor)) continue;
        final both = openers.contains(actor) && closers.contains(actor);
        final checks = openers.contains(actor) != key.endsWith(':not(:checked)');
        add(actor, own, group: group, action: group != null || both ? 'toggle' : (checks ? 'open' : 'close'));
      }
    }
    for (final e in _elements) {
      if (e.tag != 'label' || e.id == null) continue;
      Node? target;
      final forId = e.attrs['for']?.trim();
      if (forId != null && forId.isNotEmpty) {
        target = byDomId[forId];
      } else {
        // Find a single descendant checkable input inside this `<label>`.
        final found = <Node>[];
        void scan(Node cur) {
          for (final k in cur.elementKids) {
            if (k.tag == 'label') continue;
            if (k.id != null && checkKeyOf.containsKey(k.id)) found.add(k);
            scan(k);
          }
        }

        scan(e);
        if (found.length == 1) target = found.single;
      }
      if (target != null && target.id != null && !_isDisabled(target) && checkKeyOf.containsKey(target.id)) {
        final isRadio = target.tag == 'input' && (target.attrs['type'] ?? '').toLowerCase() == 'radio';
        final group = radioGroupOf[target.id!];
        add(e.id!, checkKeyOf[target.id!]!, group: group, action: (isRadio && group == null) ? 'open' : 'toggle');
      }
    }

    // 3. CSS `:target` links (`<a href="#id">` -> `<section id="...">:target`).
    final targetSlots = <String>[];
    final targetByDomId = <String, String>{};
    for (final e in _elements) {
      final id = e.id;
      final domId = e.attrs['id']?.trim();
      if (id == null || domId == null || domId.isEmpty) continue;
      final s = _owned[id];
      if (s == null || !s.contains('target')) continue;
      final key = '$id:target';
      targetByDomId[domId] = key;
      targetSlots.add(_sk(key));
    }
    if (targetSlots.isNotEmpty) {
      final gName = targetSlots.length >= 2 ? addGroup('target', targetSlots) : null;
      for (final e in _elements) {
        if (e.tag != 'a' || e.id == null) continue;
        final href = e.attrs['href']?.trim();
        if (href == null || !href.startsWith('#') || href.length <= 1) continue;
        final targetKey = targetByDomId[href.substring(1)];
        if (targetKey != null) {
          add(e.id!, targetKey, group: gName, action: 'open');
        }
      }
    }

    return out;
  }

  /// [out] as the owner of the states the page keys on its id: the pointer
  /// over it, a press, focus, a tap that toggles it.
  X _ownerOf(Node n, X out) {
    final s = n.id == null || !options.states ? null : _owned[n.id];
    final linkHandled = n.tag == 'a' && n.attrs.containsKey('href');
    final toggles = n.id == null || !options.states || linkHandled ? null : _toggles[n.id];
    if ((s == null || s.isEmpty) && (toggles == null || toggles.isEmpty)) return out;
    _usesStates = true;
    final pointer = s != null && s.any(const {'hover', 'active', 'focus', 'focus-visible', 'focus-within'}.contains);
    var w = out;
    if (toggles != null) {
      final ariaLabel = (n.tag == 'button' || n.tag == 'summary') ? n.label?.trim() : null;
      final hasBtnAriaLabel = ariaLabel != null && ariaLabel.isNotEmpty;
      if (hasBtnAriaLabel) {
        w = Call('ExcludeSemantics', named: {'child': w});
      }
      if (toggles.length > 1) {
        w = _transactionPress(n, toggles, w);
      } else {
        final t = toggles.single;
        w = Call(
          'StateToggle',
          named: {
            'toggle': Lit(str(_sk(t.key))),
            if (t.group != null) 'group': Lit(str(t.group!)),
            if (t.action != 'toggle') 'action': Lit(str(t.action)),
            'onChanged': ?(_toggleTap(n, t.key) ?? (t.emitOnChanged ? _changePlaceholder(n) : null)),
            'child': w,
          },
        );
      }
      if (hasBtnAriaLabel || n.tag == 'button' && toggles.any((t) => _setsComponentState(t.key))) {
        w = Call(
          'Semantics',
          named: {
            'button': const Lit('true'),
            if (hasBtnAriaLabel) 'label': Lit.string(ariaLabel),
            'child': w,
          },
          ctorConst: false,
        );
      }
    }
    if (!pointer) return w;
    final cursor = switch (n['cursor']) {
      'pointer' => const Lit('SystemMouseCursors.click'),
      'not-allowed' => const Lit('SystemMouseCursors.forbidden'),
      'text' => const Lit('SystemMouseCursors.text'),
      'grab' => const Lit('SystemMouseCursors.grab'),
      'grabbing' => const Lit('SystemMouseCursors.grabbing'),
      _ => null,
    };
    return Call(
      'StateOwner',
      named: {
        'id': Lit(str(_so(n.id!))),
        'hover': s.contains('hover') ? const Lit('true') : null,
        'press': s.contains('active') ? const Lit('true') : null,
        'focus': s.contains('focus') || s.contains('focus-visible') ? const Lit('true') : null,
        'within': s.contains('focus-within') ? const Lit('true') : null,
        'cursor': cursor,
        'child': w,
      },
    );
  }
}

final _slotUse = RegExp(r'\b(StatusBar|TabBar|HomeIndicator|Icon)Slot\(');

bool _containsDarkTernary(Iterable<X> xs) {
  var found = false;
  final seen = Set<X>.identity();
  void walk(X x) {
    if (found || !seen.add(x)) return;
    if (x is Call && x.name == darkScheme) {
      found = true;
      return;
    }
    x.forEachChild(walk);
  }

  for (final x in xs) {
    walk(x);
    if (found) return true;
  }
  return false;
}

/// The properties a child has from its parent where it sets none.
const _inherited = {
  'color', 'fill', 'fill-opacity', 'stroke', 'stroke-opacity', 'stroke-width', 'font-size', 'font-weight', //
  'font-style', 'letter-spacing', 'word-spacing', 'line-height', 'text-shadow', 'visibility',
};

/// Whether [shortKey] references only the nearest owner (optionally paired
/// with `scheme:dark`), e.g. `:hover` or `scheme:dark :aria-pressed`.
bool _isOwnLocalKey(String shortKey) {
  var hasLocal = false;
  for (final part in shortKey.split(' ')) {
    if (part.startsWith(':')) {
      hasLocal = true;
    } else if (part != 'scheme:dark' && !part.startsWith('media:')) {
      return false;
    }
  }
  return hasLocal;
}

/// A CSS time in whole milliseconds.
int _ms(String v) {
  final s = v.trim();
  if (s.endsWith('ms')) return (double.tryParse(s.substring(0, s.length - 2)) ?? 0).round();
  if (s.endsWith('s')) return ((double.tryParse(s.substring(0, s.length - 1)) ?? 0) * 1000).round();
  return 0;
}
