part of '../emitter.dart';

typedef _SubtreeScope = ({String? toggle, Map<String, int>? group});

/// Scoping CSS states onto widgets and localizing state ownership.
extension _ScopeStates on Emitter {
  /// What reads the states of the nearest owner reads them from it
  /// (`context.state(base, {':hover': x})`, `context.isOn(':focus')`) and
  /// the owner carries its own transitions (descendants with their own
  /// transition timing pass `timing:` / `motion:` directly on `context.state`);
  /// purely local owners drop their global `id:` so repeated widgets share
  /// cleanly without fake ID parameters.
  void _scopeStates() {
    if (!options.states || !_usesStates) return;
    _timingCode(null, null);

    // Pre-pass (non-keyed builds): merge single-owner local toggle owners that
    // have no `StateOwner` of their own (e.g. a hidden `<input type="checkbox">`
    // inside its `<label>`'s `StateOwner`) onto their unique enclosing
    // `StateOwner`, so descendants fold cleanly onto `context.state`.
    if (!options.keys && !options.referenceOnly) {
      final blocked = <String>{'scheme', 'media'};
      void blockKey(String key) {
        blocked.addAll(ParsedStateKey.parse(key).names);
      }

      for (final k in _anims.keys) {
        blockKey(_sk(k));
      }
      blocked.addAll(stateGroupOwners(_stateGroups.values));

      final toggleAtoms = <String, Set<String>>{};
      final ownerAtoms = <String, Set<String>>{};
      final ownerFlags = <String, Set<String>>{};
      final refScopes = <String, Set<Call?>>{};
      final callOwnerName = Map<Call, String>.identity();
      final ownSoCall = <String, Call?>{};
      final ownSoParent = <String, Call?>{};
      final hasNestedSo = <String>{};

      void recordOwnerKey(String key, Call? curOwner, String? curOwnerName) {
        for (final c in ParsedStateKey.parse(key).owners) {
          final name = c.owner ?? curOwnerName;
          if (name == null) continue;
          ownerAtoms.putIfAbsent(name, () => {}).addAll(c.atoms);
          if (!c.local) refScopes.putIfAbsent(name, () => <Call?>{}).add(curOwner);
        }
      }

      for (final table in _motion.values) {
        for (final rawK in table.keys) {
          for (final c in ParsedStateKey.parse(_sk(rawK)).owners) {
            if (c.owner case final name?) ownerAtoms.putIfAbsent(name, () => {}).addAll(c.atoms);
          }
        }
      }

      // Toggles inside an element that may become a widget of its own under the
      // owner round it: the state that owner holds is out of their reach there.
      final apartToggles = <String>{};
      final visitedMerge = <(X, Call?, bool)>{};
      void scanMerge(X x, Call? curOwner, String? curOwnerName, {bool apart = false}) {
        if (!visitedMerge.add((x, curOwner, apart))) return;
        void scanInner(X child) => scanMerge(child, curOwner, curOwnerName, apart: apart);
        switch (x) {
          case Ref r when curOwner != null && r.extractable && r.id.isNotEmpty:
            r.forEachChild((child) => scanMerge(child, curOwner, curOwnerName, apart: true));
          case Call c when c.name == 'StateOwner':
            final name = quotedStateText(c.named['id']);
            if (curOwnerName != null) hasNestedSo.add(curOwnerName);
            if (name != null) {
              callOwnerName[c] = name;
              final flags = ownerFlags.putIfAbsent(name, () => {});
              if (c.named['hover'] != null) flags.add('hover');
              if (c.named['press'] != null) flags.add('active');
              if (c.named['focus'] != null) flags.addAll(const ['focus', 'focus-visible', 'focus-within']);
              if (c.named['within'] != null) flags.add('focus-within');
              final cursor = c.named['cursor'];
              final parentCursor = curOwner?.named['cursor'];
              final cursorOk =
                  cursor == null ||
                  (cursor is Lit &&
                      (cursor.code == 'MouseCursor.defer' ||
                          (cursor.code == 'SystemMouseCursors.click' &&
                              parentCursor is Lit &&
                              parentCursor.code == 'SystemMouseCursors.click')));
              if (c.named.containsKey('controller') || !cursorOk || ownSoCall.containsKey(name)) {
                ownSoCall[name] = null;
                blocked.add(name);
              } else {
                ownSoCall[name] = c;
                ownSoParent[name] = curOwner;
              }
            }
            if (c.named['motion'] case MapX motion) motion.keys.forEach(blockKey);
            for (final e in c.named.entries) {
              if (e.key == 'id') continue;
              if (e.key == 'child' || e.key == 'cursor' && !e.value.k) {
                scanMerge(e.value, c, name);
              } else {
                scanInner(e.value);
              }
            }
          case Call c when c.name == 'StateToggle':
            final act = c.named['action'];
            final isToggle = act == null || quotedStateText(act) == 'toggle';
            if (quotedStateText(c.named['toggle']) case final raw?) {
              if (c.named['group'] != null || !isToggle || raw.contains(' ')) {
                blockKey(raw);
              } else if (StateClause.parse(raw) case OwnerClause(owner: final name?, suffix: final atom)) {
                if (atom == 'popover-open' ||
                    atom == 'not(:popover-open)' ||
                    atom == 'modal' ||
                    atom == 'not(:modal)') {
                  blocked.add(name);
                } else {
                  toggleAtoms.putIfAbsent(name, () => {}).add(atom);
                  if (apart) apartToggles.add(name);
                }
                recordOwnerKey(raw, curOwner, curOwnerName);
              }
            }
            for (final e in c.named.entries) {
              if (e.key != 'toggle') scanInner(e.value);
            }
          case Call c when c.stateMap != null:
            final map = c.pos.last as MapX;
            final holder = c.stateHolder;
            for (final k in map.keys) {
              if (ParsedStateKey.parse(k).hasLocal) {
                if (holder != null) {
                  recordOwnerKey(Emitter._expandShortKey(holder, k), curOwner, curOwnerName);
                } else {
                  recordOwnerKey(k, curOwner, curOwnerName);
                }
              } else {
                recordOwnerKey(k, curOwner, curOwnerName);
              }
            }
            for (var i = 0; i < c.pos.length - 1; i++) {
              if (i == 0 && c.name == 'context.stateOf') continue;
              scanInner(c.pos[i]);
            }
            map.items.forEach(scanInner);
            c.named.values.forEach(scanInner);
          case Cond c:
            for (final stateKey in stateTests(c.test)) {
              recordOwnerKey(stateKey, curOwner, curOwnerName);
            }
            c.forEachChild(scanInner);
          default:
            for (final key in stateReferences(x)) {
              blockKey(key);
              blocked.add(key);
            }
            x.forEachChild(scanInner);
        }
      }

      scanMerge(_tree!, null, null);
      for (final el in _elements) {
        if (el.id != null && (el.attrs.containsKey('popover') || el.tag == 'dialog')) {
          blocked.add(_so(el.id!));
        }
      }
      for (final spec in _animSpecs.values) {
        blocked.add(spec.ownerName);
        for (final k in [...spec.pauseKeys, ...spec.resumeKeys]) {
          blockKey(_sk(k));
        }
      }

      final mergeTo = <String, String>{};
      final unwrapSoCalls = Set<Call>.identity();
      final addFlagsByTarget = Map<Call, Set<String>>.identity();
      final claimedAtomsByTarget = <String, Set<String>>{};
      bool isConstTrueFlag(Call so, String key) => so.named[key] is Lit && (so.named[key]! as Lit).code == 'true';
      for (final e in toggleAtoms.entries) {
        final cand = e.key;
        if (blocked.contains(cand) || apartToggles.contains(cand)) continue;
        if (e.value.length != 1) continue;
        final scopes = refScopes[cand];
        if (scopes == null || scopes.isEmpty) continue;
        final candAtoms = ownerAtoms[cand] ?? const <String>{};
        Call? targetCall;
        final candSo = ownSoCall[cand];
        final neededFlags = <String>{};
        final flagAtoms = <String>{};
        if (candSo == null) {
          // Candidate has no StateOwner of its own (e.g. display:none checkbox inside <label>).
          if (scopes.length != 1 || scopes.single == null) continue;
          targetCall = scopes.single;
        } else {
          // Candidate has a nested StateOwner inside its container (e.g. hidden/styled
          // `<input type="checkbox">` inside `<label>`). Merge if all references stay
          // inside the parent owner and any needed pointer/focus flags are disjoint.
          if (hasNestedSo.contains(cand)) continue;
          final parentSo = ownSoParent[cand];
          if (parentSo == null) continue;
          if (!scopes.every((s) => identical(s, parentSo) || identical(s, candSo))) continue;
          if (candAtoms.contains('hover')) {
            if (!isConstTrueFlag(candSo, 'hover')) continue;
            neededFlags.add('hover');
            flagAtoms.add('hover');
          }
          if (candAtoms.contains('active')) {
            if (!isConstTrueFlag(candSo, 'press')) continue;
            neededFlags.add('press');
            flagAtoms.add('active');
          }
          if (candAtoms.contains('focus') || candAtoms.contains('focus-visible')) {
            if (!isConstTrueFlag(candSo, 'focus')) continue;
            neededFlags.add('focus');
            flagAtoms.addAll(const ['focus', 'focus-visible', 'focus-within']);
          } else if (candAtoms.contains('focus-within')) {
            if (!isConstTrueFlag(candSo, 'within') && !isConstTrueFlag(candSo, 'focus')) continue;
            neededFlags.add('within');
            flagAtoms.add('focus-within');
          }
          targetCall = parentSo;
        }
        final target = targetCall == null ? null : callOwnerName[targetCall];
        if (target == null || target == cand) continue;
        final allCandAtoms = {...candAtoms, ...flagAtoms};
        final targetUsed = {
          ...(ownerAtoms[target] ?? const <String>{}),
          ...(ownerFlags[target] ?? const <String>{}),
          ...(claimedAtomsByTarget[target] ?? const <String>{}),
        };
        if (allCandAtoms.any(targetUsed.contains)) continue;
        mergeTo[cand] = target;
        if (candSo != null) unwrapSoCalls.add(candSo);
        if (neededFlags.isNotEmpty) {
          addFlagsByTarget.putIfAbsent(targetCall!, () => {}).addAll(neededFlags);
        }
        claimedAtomsByTarget.putIfAbsent(target, () => {}).addAll(allCandAtoms);
      }

      if (mergeTo.isNotEmpty) {
        String remapMergedKey(String key) => ParsedStateKey.parse(key).rename((name) => mergeTo[name]);

        final rawByName = <String, String>{for (final e in _ownerNames.entries) e.value: e.key};
        final rawMerge = <String, String>{
          for (final e in mergeTo.entries) (rawByName[e.key] ?? e.key): (rawByName[e.value] ?? e.value),
        };
        for (final elemId in _motion.keys.toList()) {
          final table = _motion[elemId]!;
          final next = <String, Map<int, (String?, String?)>>{};
          for (final e in table.entries) {
            final nk = ParsedStateKey.parse(e.key).rename((name) => rawMerge[name]);
            next.putIfAbsent(nk, () => e.value);
          }
          _motion[elemId] = next;
        }

        X rewriteMerged(X before, X mapped) {
          switch (mapped) {
            case Call c when unwrapSoCalls.contains(before) && c.named['child'] != null:
              return c.named['child']!;
            case Call c when addFlagsByTarget.containsKey(before):
              return c.rebuild(
                named: {...c.named, for (final flag in addFlagsByTarget[before]!) flag: const Lit('true')},
              );
            case Call c when c.name == 'StateToggle' && c.named['group'] == null:
              final raw = quotedStateText(c.named['toggle']);
              if (raw == null) return c;
              final next = remapMergedKey(raw);
              return next == raw ? c : c.rebuild(named: {...c.named, 'toggle': Lit.string(next)});
            case Call c when c.stateMap != null:
              final holder = c.stateHolder;
              return c.mapStateKeys(
                (k) => remapMergedKey(
                  holder != null && mergeTo.containsKey(holder) ? Emitter._expandShortKey(holder, k) : k,
                ),
              );
            case Cond c:
              return c.withParts(
                mapStateTests(c.test, remapMergedKey),
                c.item,
                disjointTags: c.disjointTags,
                emitterOwned: c.emitterOwned,
              );
            default:
              return mapped;
          }
        }

        _tree = rewriteTree(_tree!, (_) => null, after: rewriteMerged, onCopyRef: _inheritRefOrigin);
      }
    }

    final elementOf = {for (final id in _motion.keys) _so(id): id};
    final motionByKey = <String, Map<String, String>>{};
    for (final e in _motion.entries) {
      final elName = _so(e.key);
      final map = motionByKey[elName] = {};
      for (final entry in e.value.entries) {
        final sk = _sk(entry.key);
        final timing = _bandTiming(entry.value);
        map[sk] = timing;
        final short = Emitter._motionKey(elName, sk);
        if (short != sk) map[short] = timing;
      }
    }
    X timingLit(String code, {bool standalone = true}) =>
        standalone && (code.startsWith('Timing(') || code.startsWith('Timing.widths('))
        ? Lit('const $code')
        : Lit(code);

    Call localState(Call source, List<X> pos, Map<String, X> named) =>
        Call('context.state', pos: pos, named: named, ctorConst: false, hostCall: source.hostCall)
          ..why = source.why
          ..sourceNode = source.sourceNode;

    final taken = <(String, List<String>)>[];
    // A state read is relative to the nearest owner of this occurrence.
    // The same active edge can also appear outside that owner, or under a
    // sibling whose state must stay explicitly qualified.
    X? walk(X x, String? owner, X Function(X, String?) visit) {
      switch (x) {
        case Call c when c.name == 'StateOwner':
          final name = quotedStateText(c.named['id']);
          MapX? motion;
          final element = elementOf[name];
          final table = element == null ? null : _motion[element];
          if (name != null && table != null) {
            final own = [
              for (final k in table.keys)
                if (_isOwnLocalKey(Emitter._motionKey(name, _sk(k)))) k,
            ];
            if (own.isNotEmpty) {
              motion = MapX(
                [for (final k in own) Emitter._motionKey(name, _sk(k))],
                [for (final k in own) Lit(_bandTiming(table[k]!))],
              );
              taken.add((element!, own));
            }
          }
          final cursor = c.named['cursor'];
          final dynamicCursor = cursor != null && !cursor.k;
          final child = c.named['child'];
          if (child == null) return null;
          var scoped = visit(child, name);
          if (dynamicCursor) {
            scoped = Call(
              'MouseRegion',
              named: {'cursor': visit(cursor, name), 'opaque': const Lit('false'), 'child': scoped},
            );
          }
          // Arguments evaluated outside the new owner keep the enclosing
          // scope. A dynamic cursor moves inside, next to the child.
          final named = <String, X>{
            for (final e in c.named.entries)
              if (e.key != 'child' && !(e.key == 'cursor' && dynamicCursor)) e.key: visit(e.value, owner),
            if (motion != null) 'motion': motion,
            'child': scoped,
          };
          if (named.length == c.named.length && named.entries.every((e) => identical(e.value, c.named[e.key]))) {
            return c;
          }
          return c.rebuild(named: named);
        case Call c when c.name == 'StateToggle' && owner != null && c.named['group'] == null:
          final act = c.named['action'];
          if (act != null && quotedStateText(act) != 'toggle') return null;
          final raw = quotedStateText(c.named['toggle']);
          if (raw == null) return null;
          final short = Emitter._motionKey(owner, raw);
          if (short == raw || !short.startsWith(':') || short.contains(' ')) return null;
          return c.rebuild(
            named: {
              for (final e in c.named.entries) e.key: e.key == 'toggle' ? Lit.string(short) : visit(e.value, owner),
            },
          );
        case Call c when c.name == 'context.stateOf' && owner != null && c.stateHolder != null:
          final holder = c.stateHolder!;
          final map = c.stateMap;
          if (holder != owner &&
              (map == null ||
                  map.keys.isEmpty ||
                  !map.keys.every(
                    (k) => !ParsedStateKey.parse(k).hasLocal && _isOwnLocalKey(Emitter._motionKey(owner, k)),
                  ))) {
            return null;
          }
          final mapped = (c.mapChildren((child) => visit(child, owner)) as Call).mapStateKeys(
            (k) => Emitter._motionKey(owner, k),
          );
          final pos = mapped.pos.sublist(1);
          final named = mapped.named;
          if (holder == owner || named.containsKey('timing') || named.containsKey('motion')) {
            return localState(c, pos, named);
          }
          final keys = map!.keys;
          if (keys.every((k) => motionByKey[holder]?[k] == motionByKey[owner]?[k])) {
            return localState(c, pos, named);
          }
          final timings = [for (final k in keys) motionByKey[holder]?[k]];
          if (timings.toSet().length == 1) {
            final t = timings.first;
            return localState(c, pos, {...named, 'timing': t == null ? const Lit('Timing.none') : timingLit(t)});
          }
          final mKeys = <String>[], mVals = <X>[];
          for (final (i, timing) in timings.indexed) {
            if (timing == null) continue;
            mKeys.add(mapped.stateMap!.keys[i]);
            mVals.add(timingLit(timing, standalone: false));
          }
          return localState(c, pos, {...named, 'motion': MapX(mKeys, mVals)});
        case Cond c:
          final test = owner == null ? c.test : mapStateTests(c.test, (key) => Emitter._motionKey(owner, key));
          return c.withParts(test, visit(c.item, owner), disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
        default:
          return null;
      }
    }

    _tree = rewriteActiveDag<String?>(_tree!, null, walk, onCopyRef: _inheritRefOrigin);
    // Out of the page's table once every owner that carries them has them:
    // an owner a band fork holds twice carries them on both sides.
    for (final (element, keys) in taken) {
      final table = _motion[element];
      if (table == null) continue;
      keys.forEach(table.remove);
      if (table.isEmpty) _motion.remove(element);
    }

    // Prune any remaining page-level `_motion` entries whose `context.stateOf`
    // reads were folded onto descendant `context.state(..., timing: ...)` calls.
    if (_motion.isNotEmpty) {
      final usedMotion = <(String, String)>{};
      final seenM = <(X, String?)>{};
      void scanMotion(X x, String? owner) {
        if (!seenM.add((x, owner))) return;
        switch (x) {
          case Call c when c.name == 'StateOwner':
            final next = quotedStateText(c.named['id']);
            for (final e in c.named.entries) {
              if (e.key != 'id') scanMotion(e.value, e.key == 'child' ? next : owner);
            }
          case Call c when c.stateHolder != null && c.stateMap != null:
            final h = c.stateHolder!, map = c.stateMap!;
            for (final k in map.keys) {
              usedMotion.add((h, Emitter._expandShortKey(h, k)));
            }
            c.forEachChild((child) => scanMotion(child, owner));
          case Call c
              when c.name == 'context.state' &&
                  owner != null &&
                  c.named.isEmpty &&
                  c.pos.length == 2 &&
                  c.pos[1] is MapX:
            final map = c.pos[1] as MapX;
            for (final k in map.keys) {
              if (!_isOwnLocalKey(k)) usedMotion.add((owner, k));
            }
            c.forEachChild((child) => scanMotion(child, owner));
          default:
            x.forEachChild((child) => scanMotion(child, owner));
        }
      }

      scanMotion(_tree!, null);
      for (final elemId in _motion.keys.toList()) {
        final elName = _so(elemId);
        final table = _motion[elemId]!;
        table.removeWhere((rawK, _) => !usedMotion.contains((elName, _sk(rawK))));
        if (table.isEmpty) _motion.remove(elemId);
      }
    }

    // Drop unmounted-owner state reads, local `StateOwner.id`s, unreachable
    // local state keys, and dead anonymous `StateOwner`s.
    // `--keys` builds keep IDs and all keys so the guard harness can force states by element ID.
    if (!options.keys) {
      // 1. Collect all owners that can actually mutate state at runtime.
      final liveOwners = <String>{'scheme', 'media'};
      var hasNamedToggle = false;
      void addLiveKey(String key) {
        liveOwners.addAll(ParsedStateKey.parse(key).names);
      }

      for (final k in _anims.keys) {
        addLiveKey(_sk(k));
      }
      liveOwners.addAll(stateGroupOwners(_stateGroups.values));
      walkTree(_tree!, (x) {
        if (x is Call && x.name == 'StateOwner') {
          if (quotedStateText(x.named['id']) case final id?) liveOwners.add(id);
        } else if (x is Call && x.name == 'StateToggle') {
          if (quotedStateText(x.named['toggle']) case final key?) {
            if (!key.startsWith(':')) hasNamedToggle = true;
            addLiveKey(key);
          }
        } else {
          for (final key in imperativeStateReferences(x)) {
            liveOwners.add(key);
            addLiveKey(key);
          }
        }
        return true;
      });

      // 2. Prune state keys referencing unmounted/unreferenced owners (e.g. TextSpan links).
      bool keyOwnersLive(String key, [String? holder]) {
        final parsed = ParsedStateKey.parse(key);
        return (!parsed.hasLocal || holder == null || liveOwners.contains(holder)) && parsed.names.every(liveOwners.contains);
      }

      // State values and their optional timing map must lose the same keys.
      // Run after mapping the children so surviving entries share their results.
      X filterState(Call c, bool Function(String) keep) {
        MapX filter(MapX map, bool Function(String) accept) {
          final keys = <String>[], items = <X>[];
          for (final (i, key) in map.keys.indexed) {
            if (!accept(key)) continue;
            keys.add(key);
            items.add(map.items[i]);
          }
          return keys.length == map.keys.length ? map : MapX(keys, items);
        }

        final map = filter(c.stateMap!, keep);
        if (map.keys.isEmpty) return c.pos[c.pos.length - 2];
        final motion = c.named['motion'];
        final nextMotion = motion is MapX ? filter(motion, map.keys.toSet().contains) : motion;
        if (identical(map, c.stateMap) && identical(nextMotion, motion)) return c;
        return c.rebuild(
          pos: [...c.pos.take(c.pos.length - 1), map],
          named: {...c.named, if (nextMotion is MapX) 'motion': nextMotion.keys.isEmpty ? null : nextMotion},
          ctorConst: false,
        );
      }

      X pruneUnmounted(X _, X mapped) {
        if (mapped is! Call || mapped.stateMap == null) return mapped;
        final holder = mapped.stateHolder;
        return filterState(mapped, (key) => keyOwnersLive(key, holder));
      }

      _tree = rewriteTree(_tree!, (_) => null, after: pruneUnmounted, onCopyRef: _inheritRefOrigin);
      for (final elemId in _motion.keys.toList()) {
        final table = _motion[elemId]!;
        table.removeWhere((rawK, _) => !keyOwnersLive(_sk(rawK)));
        if (table.isEmpty) _motion.remove(elemId);
      }

      // 3. Drop `id:` from purely local `StateOwner`s.
      final externalRefs = <String>{};
      void addOwnersInKey(String key) {
        externalRefs.addAll(ParsedStateKey.parse(key).names);
      }

      for (final e in _motion.entries) {
        externalRefs.add(_so(e.key));
        for (final k in e.value.keys) {
          addOwnersInKey(_sk(k));
        }
      }
      for (final k in _anims.keys) {
        addOwnersInKey(_sk(k));
      }
      externalRefs.addAll(stateGroupOwners(_stateGroups.values));
      // Preserve `StateOwner.id` on initially-checked inputs and initially-open
      // disclosures so `pure_states` resolves their initial boolean value from
      // `ownerInitialChecked` / `ownerInitialOpen` instead of a synthetic `_elN`.
      for (final e in _elements) {
        if (e.id == null) continue;
        if (e.tag == 'input' && (e.control?['checked'] == true || e.attrs.containsKey('checked'))) {
          externalRefs.add(_so(e.id!));
        } else if ((e.tag == 'details' || e.tag == 'dialog') && e.attrs.containsKey('open')) {
          externalRefs.add(_so(e.id!));
        }
      }
      final seenRef = Set<X>.identity();
      void scanRefs(X x) {
        if (!seenRef.add(x)) return;
        if (x is Call && x.name == 'StateOwner') {
          if (x.named['motion'] case MapX motion) motion.keys.forEach(addOwnersInKey);
          x.pos.forEach(scanRefs);
          for (final e in x.named.entries) {
            if (e.key != 'id') scanRefs(e.value);
          }
          return;
        }
        for (final key in stateReferences(x)) {
          externalRefs.add(key);
          addOwnersInKey(key);
        }
        x.forEachChild(scanRefs);
      }

      scanRefs(_tree!);

      // 4. Prune unreachable local state keys and unwrap dead anonymous `StateOwner`s.
      bool localKeyReachable(String key, Set<String> producible) =>
          ParsedStateKey.parse(key).localAtoms.every(producible.contains);

      X unwrapRefNamed(X x) => switch (x) {
        Ref r => unwrapRefNamed(r.call ?? r.body),
        Named nm => unwrapRefNamed(nm.inner),
        _ => x,
      };

      X pruneOwnScope(X root, Set<String> producible) {
        // Each owner has its own producible atoms. Within it, a toggle is
        // redundant only along paths that already pass through that toggle.
        X? prune(X x, String? activeToggle, X Function(X, String?) visit) {
          switch (x) {
            case Call c when c.name == 'StateOwner':
              return c;
            case Call c when c.name == 'StateToggle' && c.named['group'] == null:
              final act = c.named['action'];
              final isToggle = act == null || quotedStateText(act) == 'toggle';
              final key = quotedStateText(c.named['toggle']);
              if (!isToggle || key == null || !key.startsWith(':')) return null;
              final onCh = c.named['onChanged'];
              final noOpCb = onCh == null || (options.sourceShapeOnly && onCh is Tap && !onCh.explicit);
              if (activeToggle == key && noOpCb && c.named['child'] != null) {
                return visit(c.named['child']!, key);
              }
              return c.rebuild(
                pos: [for (final p in c.pos) visit(p, key)],
                named: {for (final e in c.named.entries) e.key: visit(e.value, e.key == 'child' ? key : activeToggle)},
              );
            case Call c when c.name == 'context.state' && c.stateMap != null:
              final mapped = c.mapChildren((child) => visit(child, activeToggle)) as Call;
              return filterState(mapped, (key) => localKeyReachable(key, producible));
            case Call c when c.name == 'MouseRegion':
              final mapped = c.mapChildren((child) => visit(child, activeToggle)) as Call;
              if (mapped.pos.isEmpty &&
                  mapped.named.length == 3 &&
                  mapped.named['cursor'] is Lit &&
                  (mapped.named['cursor']! as Lit).code == 'MouseCursor.defer' &&
                  mapped.named['opaque'] is Lit &&
                  (mapped.named['opaque']! as Lit).code == 'false' &&
                  mapped.named['child'] != null) {
                return mapped.named['child']!;
              }
              return mapped;
            default:
              return null;
          }
        }

        return rewriteActiveDag<String?>(root, null, prune, onCopyRef: _inheritRefOrigin);
      }

      ({bool anyRead, Set<String> atoms}) scanOwnReads(X root) {
        var anyRead = false;
        final atoms = <String>{};
        void addLocalKey(String key) => atoms.addAll(ParsedStateKey.parse(key).localAtoms);

        walkTree(root, (x) {
          if (x is Call && x.name == 'StateOwner') return false;
          if (x is Call && x.name == 'context.state') {
            anyRead = true;
            if (x.pos.length == 2 && x.pos[1] is MapX) {
              (x.pos[1] as MapX).keys.forEach(addLocalKey);
            }
          } else if (x is Cond) {
            for (final stateKey in stateTests(x.test)) {
              if (ParsedStateKey.parse(stateKey).hasLocal) {
                anyRead = true;
                addLocalKey(stateKey);
              }
            }
          }
          return true;
        });
        return (anyRead: anyRead, atoms: atoms);
      }

      ({Set<String> atoms, bool hasLocal}) scanOwnToggles(X root) {
        final atoms = <String>{};
        var hasLocal = false;
        walkTree(root, (x) {
          if (x is Call && x.name == 'StateOwner') return false;
          if (x is Call && x.name == 'StateToggle' && x.named['group'] == null) {
            final act = x.named['action'];
            if (act == null || quotedStateText(act) == 'toggle') {
              final raw = quotedStateText(x.named['toggle']);
              if (raw != null && !raw.contains(' ')) {
                if (StateClause.parse(raw) case OwnerClause(local: true, atoms: final localAtoms)) {
                  hasLocal = true;
                  atoms.addAll(localAtoms);
                }
              }
            }
          }
          return true;
        });
        return (atoms: atoms, hasLocal: hasLocal);
      }

      X cleanLocalOwners(X _, X mapped) {
        if (mapped is! Call || mapped.name != 'StateOwner') return mapped;
        final name = quotedStateText(mapped.named['id']);
        if (name != null && externalRefs.contains(name)) return mapped;
        final c = name == null ? mapped : mapped.rebuild(named: {...mapped.named, 'id': null});
        if (c.named.containsKey('id') || c.named.containsKey('controller') || c.named['child'] == null) return c;
        var child = c.named['child']!;
        bool isTrueOrDynamic(String key) =>
            c.named[key] != null && (c.named[key] is! Lit || (c.named[key]! as Lit).code == 'true');
        bool isConstTrue(String key) => c.named[key] is Lit && (c.named[key]! as Lit).code == 'true';
        final toggles = scanOwnToggles(child);
        final producible = <String>{
          if (isTrueOrDynamic('hover')) 'hover',
          if (isTrueOrDynamic('press')) 'active',
          if (isTrueOrDynamic('focus')) ...['focus', 'focus-visible', 'focus-within'],
          if (isTrueOrDynamic('within')) 'focus-within',
          ...toggles.atoms,
        };
        child = pruneOwnScope(child, producible);
        var cursor = c.named['cursor'];
        // Fold a collapsed constant inner MouseRegion cursor back onto StateOwner.
        if (cursor == null &&
            child is Call &&
            child.name == 'MouseRegion' &&
            child.pos.isEmpty &&
            child.named.length == 3 &&
            child.named['cursor'] is Lit &&
            child.named['opaque'] is Lit &&
            (child.named['opaque']! as Lit).code == 'false' &&
            child.named['child'] != null) {
          cursor = child.named['cursor'];
          child = child.named['child']!;
        }
        final reads = scanOwnReads(child);
        if (!reads.anyRead && !toggles.hasLocal) {
          final inner = unwrapRefNamed(child);
          final childHasClick = inner is Call && (inner.name == 'HtmlLink' || inner.name == 'StateToggle');
          if (cursor == null ||
              (cursor is Lit &&
                  (cursor.code == 'MouseCursor.defer' ||
                      (cursor.code == 'SystemMouseCursors.click' && childHasClick)))) {
            return child;
          }
          return Call('MouseRegion', named: {'cursor': cursor, 'opaque': const Lit('false'), 'child': child});
        }
        final named = <String, X>{};
        for (final e in c.named.entries) {
          if (e.key == 'child' || e.key == 'cursor' || e.key == 'motion') continue;
          if (e.key == 'hover' && isConstTrue('hover') && !reads.atoms.contains('hover')) continue;
          if (e.key == 'press' && isConstTrue('press') && !reads.atoms.contains('active')) continue;
          if (e.key == 'focus' &&
              isConstTrue('focus') &&
              !reads.atoms.contains('focus') &&
              !reads.atoms.contains('focus-visible')) {
            if (reads.atoms.contains('focus-within')) named['within'] = const Lit('true');
            continue;
          }
          if (e.key == 'within' && isConstTrue('within') && !reads.atoms.contains('focus-within')) continue;
          named[e.key] = e.value;
        }
        if (cursor != null && !(cursor is Lit && cursor.code == 'MouseCursor.defer')) {
          named['cursor'] = cursor;
        }
        if (c.named['motion'] case final MapX mm) {
          final mk = <String>[], mv = <X>[];
          for (var i = 0; i < mm.keys.length; i++) {
            if (localKeyReachable(mm.keys[i], reads.atoms)) {
              mk.add(mm.keys[i]);
              mv.add(mm.items[i]);
            }
          }
          if (mk.isNotEmpty) named['motion'] = MapX(mk, mv);
        }
        named['child'] = child;
        return c.rebuild(named: named);
      }

      _tree = rewriteTree(_tree!, (_) => null, after: cleanLocalOwners, onCopyRef: _inheritRefOrigin);

      // 4b. Canonicalize subtree-local checkboxes (`~toggle:checked`) and
      //     subtree-local radio groups (`~group:N`) onto their minimal enclosing
      //     non-root `Ref` BEFORE `_finishWidgets`, so repeated cards carrying
      //     per-card expand toggles or per-card radio pickers unify into one
      //     clean parameterized widget instead of exploding into N copies.
      if (hasNamedToggle && !options.referenceOnly) {
        final blockedLocalOwners = <String>{'scheme'};
        for (final spec in _animSpecs.values) {
          blockedLocalOwners.add(spec.ownerName);
          for (final k in [...spec.pauseKeys, ...spec.resumeKeys]) {
            blockedLocalOwners.addAll(ParsedStateKey.parse(_sk(k)).names);
          }
        }
        for (final k in _anims.keys) {
          blockedLocalOwners.addAll(ParsedStateKey.parse(_sk(k)).names);
        }
        // Any owner that is an element with `popover`, `<dialog>`, or `:target` or has pointer states stays global/named.
        for (final el in _elements) {
          if (el.id == null) continue;
          final oName = _so(el.id!);
          if (el.attrs.containsKey('popover') || el.tag == 'dialog') blockedLocalOwners.add(oName);
        }
        final groupMemberOwners = <String, String>{}; // owner -> groupName
        final validLocalGroups = <String, ({List<String> owners, int initIdx})>{};
        for (final e in _stateGroups.entries) {
          final slots = parseStateSlots(e.value);
          if (slots == null || slots.any((s) => s.pseudo.name != 'checked')) continue;
          final owners = [for (final s in slots) s.owner];
          if (owners.any(groupMemberOwners.containsKey)) continue;
          final initIdx = slots.indexWhere((s) => s.pseudo.negated);
          for (final o in owners) {
            groupMemberOwners[o] = e.key;
          }
          validLocalGroups[e.key] = (owners: owners, initIdx: initIdx);
        }

        // A Ref reached through a shared parent also has multiple uses. Only
        // unique occurrences can be the common enclosing widget.
        final shared = sharedDagNodes([_tree!]);

        // Track lowest common ancestor Ref chain, read/write counts, and atoms per owner.
        final ownerRefPath = <String, List<Ref>>{};
        final ownerAtomsSeen = <String, Set<String>>{};
        final ownerReadCount = <String, int>{};
        final ownerToggleCount = <String, int>{};
        final ownerHasOwnStateOwner = <String>{};
        final ownerInitChecked = <String, bool>{};
        for (final el in _elements) {
          if (el.id == null) continue;
          final oName = _so(el.id!);
          if (el.control?['checked'] == true || el.attrs.containsKey('checked')) {
            ownerInitChecked[oName] = true;
          }
        }
        final rootRef = _tree is Ref ? _tree! as Ref : null;

        void recordOwnerPath(String owner, List<Ref> stack) {
          if (owner == 'scheme' || owner.isEmpty) return;
          final existing = ownerRefPath[owner];
          if (existing == null) {
            ownerRefPath[owner] = List<Ref>.of(stack);
          } else {
            var n = 0;
            while (n < existing.length && n < stack.length && identical(existing[n], stack[n])) {
              n++;
            }
            if (n < existing.length) existing.length = n;
          }
        }

        void recordKeyRefs(String key, List<Ref> stack, {required bool isRead}) {
          for (final c in ParsedStateKey.parse(key).owners) {
            if (c.owner case final name?) {
              recordOwnerPath(name, stack);
              final atoms = c.atoms;
              ownerAtomsSeen.putIfAbsent(name, () => <String>{}).addAll(atoms);
              if (atoms.contains('not(:checked)')) ownerInitChecked[name] = true;
              if (isRead) ownerReadCount[name] = (ownerReadCount[name] ?? 0) + 1;
            }
          }
        }

        final refAncestors = Map<Ref, Set<Ref>>.identity();
        final seenScanSub = <(X, Ref?)>{};
        void scanSubtreeOwners(X x, List<Ref> stack) {
          // The nearest unique Ref identifies its whole ancestor chain. A
          // diamond crossing two chains must contribute both to the LCA.
          if (shared.contains(x) && !seenScanSub.add((x, stack.lastOrNull))) return;
          switch (x) {
            case Ref r when !shared.contains(r):
              refAncestors[r] = Set<Ref>.identity()..addAll(stack);
              stack.add(r);
              scanSubtreeOwners(r.call ?? r.body, stack);
              stack.removeLast();
            case Call c when c.name == 'StateOwner':
              if (quotedStateText(c.named['id']) case final o?) {
                ownerHasOwnStateOwner.add(o);
                recordOwnerPath(o, stack);
              }
              c.forEachChild((child) => scanSubtreeOwners(child, stack));
            case Call c when c.name == 'StateToggle':
              if (quotedStateText(c.named['toggle']) case final raw?) {
                if (!raw.startsWith(':') && !raw.contains(' ')) {
                  if (StateClause.parse(raw) case OwnerClause(owner: final name?, :final atoms)) {
                    recordOwnerPath(name, stack);
                    ownerAtomsSeen.putIfAbsent(name, () => <String>{}).addAll(atoms);
                    if (atoms.contains('not(:checked)')) ownerInitChecked[name] = true;
                    ownerToggleCount[name] = (ownerToggleCount[name] ?? 0) + 1;
                    final act = c.named['action'];
                    final isGroupToggle = c.named['group'] != null;
                    final action = quotedStateText(act);
                    if (act != null && action != 'toggle' && !(isGroupToggle && (action == 'set' || action == 'open'))) {
                      blockedLocalOwners.add(name);
                    }
                    final onCh = c.named['onChanged'];
                    if (onCh != null && !(options.sourceShapeOnly && onCh is Tap && !onCh.explicit)) {
                      blockedLocalOwners.add(name);
                    }
                  }
                }
              }
              c.forEachChild((child) => scanSubtreeOwners(child, stack));
            case Call c when c.stateMap != null:
              final map = c.pos.last as MapX;
              for (final k in map.keys) {
                recordKeyRefs(k, stack, isRead: true);
              }
              c.forEachChild((child) => scanSubtreeOwners(child, stack));
            case Call c when c.name == 'CssStates.activate' || c.name == 'CssStates.setOwnerState':
            case Lit():
            case Then():
              for (final key in stateReferences(x)) {
                blockedLocalOwners.add(key);
                blockedLocalOwners.addAll(ParsedStateKey.parse(key).names);
              }
              x.forEachChild((child) => scanSubtreeOwners(child, stack));
            case Cond c:
              for (final stateKey in stateTests(c.test)) {
                recordKeyRefs(stateKey, stack, isRead: true);
              }
              c.forEachChild((child) => scanSubtreeOwners(child, stack));
            default:
              x.forEachChild((child) => scanSubtreeOwners(child, stack));
          }
        }

        scanSubtreeOwners(_tree!, <Ref>[]);

        // Select non-overlapping subtree-local checkboxes (`~toggle:checked`).
        final localToggleByRef = Map<Ref, ({String owner, bool initChecked})>.identity();
        final toggleCandidates = <(Ref, String, bool, int)>[]; // (ref, owner, init, depth)
        for (final e in ownerRefPath.entries) {
          final o = e.key;
          if (blockedLocalOwners.contains(o) || groupMemberOwners.containsKey(o) || ownerHasOwnStateOwner.contains(o)) {
            continue;
          }
          if ((ownerToggleCount[o] ?? 0) == 0 || (ownerReadCount[o] ?? 0) == 0) continue;
          final atoms = ownerAtomsSeen[o] ?? const <String>{};
          if (atoms.isEmpty || !atoms.every((a) => a == 'checked' || a == 'not(:checked)')) continue;
          final path = e.value;
          // Need a non-root Ref (depth >= 2 when root is a Ref, or depth >= 1 otherwise).
          final minLen = rootRef != null ? 2 : 1;
          if (path.length < minLen) continue;
          final targetRef = path.last;
          if (identical(targetRef, rootRef)) continue;
          toggleCandidates.add((targetRef, o, ownerInitChecked[o] ?? false, path.length));
        }
        String? repeatKey(Ref r) {
          if (_identity(r) case final id?) return 'id:$id';
          final n = _refNode[r];
          if (n?.parent case final p?) return 'sib:${identityHashCode(p)}:${n!.tag}';
          return null;
        }

        // Only canonicalize toggles/radio-groups that appear on repeated (>= 2)
        // distinct same-identity or sibling subtrees, and skip any container
        // `targetRef` that collects multiple checkboxes (since a single
        // `StateOwner(localToggle: ...)` can only hold one toggle and hijacking
        // one sibling out of a multi-checkbox container breaks symmetry/factoring).
        final toggleCandidatesPerRef = Map<Ref, int>.identity();
        for (final (targetRef, _, _, _) in toggleCandidates) {
          toggleCandidatesPerRef[targetRef] = (toggleCandidatesPerRef[targetRef] ?? 0) + 1;
        }
        final toggleKeyCounts = <String, int>{};
        final countedToggleRefs = Set<Ref>.identity();
        for (final (targetRef, _, _, _) in toggleCandidates) {
          if ((toggleCandidatesPerRef[targetRef] ?? 0) != 1) continue;
          if (!countedToggleRefs.add(targetRef)) continue;
          if (repeatKey(targetRef) case final rk?) {
            toggleKeyCounts[rk] = (toggleKeyCounts[rk] ?? 0) + 1;
          }
        }
        // Prefer deepest (most tightly scoped) candidates first; skip overlapping Refs.
        toggleCandidates.sort((a, b) => b.$4.compareTo(a.$4));
        for (final (targetRef, owner, initChecked, _) in toggleCandidates) {
          if ((toggleCandidatesPerRef[targetRef] ?? 0) != 1) continue;
          final rk = repeatKey(targetRef);
          if (rk == null || (toggleKeyCounts[rk] ?? 0) < 2) continue;
          if (localToggleByRef.containsKey(targetRef)) continue;
          final ancs = refAncestors[targetRef] ?? const <Ref>{};
          final overlaps = localToggleByRef.keys.any(
            (existing) => ancs.contains(existing) || (refAncestors[existing]?.contains(targetRef) ?? false),
          );
          if (overlaps) continue;
          localToggleByRef[targetRef] = (owner: owner, initChecked: initChecked);
        }

        // Select non-overlapping subtree-local radio groups (`~group:N`).
        final localGroupByRef = Map<Ref, ({String groupName, List<String> owners, int initIdx})>.identity();
        final groupCandidates = <(Ref, String, List<String>, int, int)>[];
        for (final e in validLocalGroups.entries) {
          final gName = e.key;
          final owners = e.value.owners;
          final initIdx = e.value.initIdx;
          if (owners.any(
            (o) =>
                blockedLocalOwners.contains(o) ||
                ownerHasOwnStateOwner.contains(o) ||
                !ownerRefPath.containsKey(o) ||
                !(ownerAtomsSeen[o] ?? const <String>{}).every((a) => a == 'checked' || a == 'not(:checked)'),
          )) {
            continue;
          }
          if (!owners.any((o) => (ownerToggleCount[o] ?? 0) > 0)) continue;
          if (!owners.any((o) => (ownerReadCount[o] ?? 0) > 0)) continue;
          // LCA path across all owners in the radio group.
          final common = List<Ref>.of(ownerRefPath[owners.first]!);
          for (var i = 1; i < owners.length; i++) {
            final p = ownerRefPath[owners[i]]!;
            var n = 0;
            while (n < common.length && n < p.length && identical(common[n], p[n])) {
              n++;
            }
            common.length = n;
          }
          final minLen = rootRef != null ? 2 : 1;
          if (common.length < minLen) continue;
          final targetRef = common.last;
          if (identical(targetRef, rootRef)) continue;
          groupCandidates.add((targetRef, gName, owners, initIdx, common.length));
        }
        final groupKeyCounts = <String, int>{};
        for (final (targetRef, _, _, _, _) in groupCandidates) {
          if (repeatKey(targetRef) case final rk?) {
            groupKeyCounts[rk] = (groupKeyCounts[rk] ?? 0) + 1;
          }
        }
        groupCandidates.sort((a, b) => b.$5.compareTo(a.$5));
        for (final (targetRef, gName, owners, initIdx, _) in groupCandidates) {
          final rk = repeatKey(targetRef);
          if (rk == null || (groupKeyCounts[rk] ?? 0) < 2) continue;
          if (localGroupByRef.containsKey(targetRef)) continue;
          final ancs = refAncestors[targetRef] ?? const <Ref>{};
          final overlaps = localGroupByRef.keys.any(
            (existing) => ancs.contains(existing) || (refAncestors[existing]?.contains(targetRef) ?? false),
          );
          if (overlaps) continue;
          localGroupByRef[targetRef] = (groupName: gName, owners: owners, initIdx: initIdx);
        }

        if (localToggleByRef.isNotEmpty || localGroupByRef.isNotEmpty) {
          for (final g in localGroupByRef.values) {
            _stateGroups.remove(g.groupName);
          }

          String rewriteScopedKey(String key, String? toggleOwner, Map<String, int>? groupSlotByOwner) =>
              ParsedStateKey.parse(key).mapOwners((c) {
                if (c.owner == toggleOwner) return '~toggle:${c.suffix}';
                final index = groupSlotByOwner?[c.owner];
                if (index == null) return null;
                return c.single?.negated == true ? '~group:not(:$index)' : '~group:$index';
              });

          X? rewriteSubtree(X x, _SubtreeScope scope, X Function(X, _SubtreeScope) visit) {
            if (x is Ref) {
              final toggle = localToggleByRef[x];
              final group = localGroupByRef[x];
              if (toggle == null && group == null) return null;
              final nextScope = (
                toggle: toggle?.owner ?? scope.toggle,
                group: group == null ? scope.group : {for (final (i, owner) in group.owners.indexed) owner: i},
              );
              return x.mapActive((active) {
                var body = visit(active, nextScope);
                if (group != null) {
                  body = Call(
                    'StateOwner',
                    named: {'localGroup': Lit("'${group.owners.length}:${group.initIdx}'"), 'child': body},
                    ctorConst: false,
                  );
                }
                if (toggle != null) {
                  body = Call(
                    'StateOwner',
                    named: {'localToggle': Lit('${toggle.initChecked}'), 'child': body},
                    ctorConst: false,
                  );
                }
                return body;
              }, onCopyRef: _inheritRefOrigin);
            }
            if (scope.toggle == null && scope.group == null) return null;
            X descend(X child) => visit(child, scope);
            String rewriteKey(String key) => rewriteScopedKey(key, scope.toggle, scope.group);
            switch (x) {
              case Call c when c.name == 'StateToggle':
                final raw = quotedStateText(c.named['toggle']);
                if (raw == null) return null;
                final nextRaw = rewriteKey(raw);
                if (nextRaw == raw) return null;
                return c.rebuild(
                  named: {
                    for (final e in c.named.entries)
                      if (e.key != 'group' || !nextRaw.startsWith('~group:'))
                        e.key: e.key == 'toggle' ? Lit.string(nextRaw) : descend(e.value),
                  },
                );
              case Call c when c.stateMap != null:
                final map = c.stateMap!;
                final mapped = (c.mapChildren(descend) as Call).mapStateKeys(rewriteKey);
                final newKeys = mapped.stateMap!.keys;
                final anyKeyChanged = map.keys.indexed.any((e) => e.$2 != newKeys[e.$1]);
                // When rewriting `context.stateOf(holder, base, map)` to scoped keys,
                // inline any `_motion` timing from `holder` onto `context.state` so
                // transitions stay intact AND `holder` no longer splits widget shapes.
                if (c.stateHolder case final holder? when anyKeyChanged && c.named.isEmpty) {
                  final nextPos = [mapped.pos[1], mapped.stateMap!];
                  final holderTimings = [for (final k in map.keys) motionByKey[holder]?[k]];
                  final unique = holderTimings.toSet();
                  if (unique.length == 1) {
                    final t = unique.first;
                    return localState(c, nextPos, t == null ? const {} : {'timing': timingLit(t)});
                  }
                  final mk = <String>[];
                  final mv = <X>[];
                  for (var i = 0; i < newKeys.length; i++) {
                    if (holderTimings[i] case final t?) {
                      mk.add(newKeys[i]);
                      mv.add(timingLit(t, standalone: false));
                    }
                  }
                  return localState(c, nextPos, mk.isEmpty ? const {} : {'motion': MapX(mk, mv)});
                }
                return mapped;
              case Cond c:
                return c.withParts(
                  mapStateTests(c.test, rewriteKey),
                  descend(c.item),
                  disjointTags: c.disjointTags,
                  emitterOwned: c.emitterOwned,
                );
              default:
                return null;
            }
          }

          _tree = rewriteActiveDag<_SubtreeScope>(
            _tree!,
            (toggle: null, group: null),
            rewriteSubtree,
            onCopyRef: _inheritRefOrigin,
          );
        }
      }

      // 5. Allow repeated leaf interactive elements whose root is an active
      // anonymous `StateOwner` (e.g. hoverable `<a>`/`<button>` links) to share one widget.
      if (!options.referenceOnly) {
        _tree = rewriteTree(
          _tree!,
          (_) => null,
          onCopyRef: _inheritRefOrigin,
          after: (_, x) {
            if (x is! Ref || x.pinned || x.extractable || x.call != null) return x;
            final b = x.body is Named ? (x.body as Named).inner : x.body;
            if (b is! Call ||
                b.name != 'StateOwner' ||
                b.named.containsKey('id') ||
                b.named.containsKey('controller')) {
              return x;
            }
            final copy = x.copy(x.body, null)..extractable = true;
            _inheritRefOrigin(x, copy);
            return copy;
          },
        );
      }
      _pruneUnusedTimingNames();
    }
    _collectRefs();
  }
}
