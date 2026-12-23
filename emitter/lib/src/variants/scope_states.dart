part of '../emitter.dart';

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
        for (final part in key.split(' ')) {
          if (ownerOf(part) case (final name, _)) blocked.add(name);
        }
      }

      for (final k in _anims.keys) {
        blockKey(_sk(k));
      }
      for (final slots in _stateGroups.values) {
        for (final slot in slots) {
          for (final part in slot.split('|')) {
            blockKey(part);
          }
        }
      }

      final toggleAtoms = <String, Set<String>>{};
      final ownerAtoms = <String, Set<String>>{};
      final ownerFlags = <String, Set<String>>{};
      final refScopes = <String, Set<Call?>>{};
      final callOwnerName = Map<Call, String>.identity();
      final ownSoCall = <String, Call?>{};
      final ownSoParent = <String, Call?>{};
      final hasNestedSo = <String>{};

      void recordOwnerKey(String key, Call? curOwner, String? curOwnerName) {
        for (final part in key.split(' ')) {
          if (part.startsWith(':')) {
            if (curOwnerName != null) {
              ownerAtoms.putIfAbsent(curOwnerName, () => {}).addAll(cssStateAtoms(part.substring(1)));
            }
            continue;
          }
          if (ownerOf(part) case (final name, final at) when at == 0 && name != 'scheme' && name != 'media') {
            final atoms = cssStateAtoms(part.substring(name.length + 1));
            ownerAtoms.putIfAbsent(name, () => {}).addAll(atoms);
            refScopes.putIfAbsent(name, () => <Call?>{}).add(curOwner);
          }
        }
      }

      for (final e in _motion.entries) {
        for (final rawK in e.value.keys) {
          for (final part in _sk(rawK).split(' ')) {
            if (ownerOf(part) case (final name, final at) when at == 0 && name != 'scheme' && name != 'media') {
              ownerAtoms.putIfAbsent(name, () => {}).addAll(cssStateAtoms(part.substring(name.length + 1)));
            }
          }
        }
      }

      final visitedMerge = <(X, Call?)>{};
      void scanMerge(X x, Call? curOwner, String? curOwnerName) {
        if (!visitedMerge.add((x, curOwner))) return;
        switch (x) {
          case Ref r:
            scanMerge(r.body, curOwner, curOwnerName);
          case Call c when c.name == 'StateOwner':
            final idLit = c.named['id'] as Lit?;
            final rawId = idLit?.code;
            final name = rawId?.substring(1, rawId.length - 1);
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
            for (final e in c.named.entries) {
              if (e.key == 'id') continue;
              if (e.key == 'child') {
                scanMerge(e.value, name == null ? curOwner : c, name ?? curOwnerName);
              } else {
                scanMerge(e.value, curOwner, curOwnerName);
              }
            }
          case Call c when c.name == 'StateToggle':
            final act = c.named['action'];
            final isToggle = act == null || (act is Lit && act.code == "'toggle'");
            final rawLit = c.named['toggle'];
            if (rawLit is Lit && rawLit.code.length >= 2 && rawLit.code.startsWith("'")) {
              final raw = rawLit.code.substring(1, rawLit.code.length - 1);
              if (c.named['group'] != null || !isToggle || raw.contains(' ')) {
                blockKey(raw);
              } else if (ownerOf(raw) case (final name, final at) when at == 0 && name != 'scheme' && name != 'media') {
                final atom = raw.substring(name.length + 1);
                if (atom == 'popover-open' ||
                    atom == 'not(:popover-open)' ||
                    atom == 'modal' ||
                    atom == 'not(:modal)') {
                  blocked.add(name);
                } else {
                  toggleAtoms.putIfAbsent(name, () => {}).add(atom);
                }
                recordOwnerKey(raw, curOwner, curOwnerName);
              }
            }
            for (final e in c.named.entries) {
              if (e.key != 'toggle') scanMerge(e.value, curOwner, curOwnerName);
            }
          case Call c
              when (c.name == 'CssStates.activate' || c.name == 'CssStates.setOwnerState') &&
                  c.pos.length >= 2 &&
                  c.pos[1] is Lit:
            final lit = (c.pos[1] as Lit).code;
            if (lit.length >= 2 && lit.startsWith("'")) {
              final body = lit.substring(1, lit.length - 1);
              blocked.add(body);
              blockKey(body);
            }
            for (final p in c.pos) {
              scanMerge(p, curOwner, curOwnerName);
            }
            for (final v in c.named.values) {
              scanMerge(v, curOwner, curOwnerName);
            }
          case Call c
              when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                  c.pos.length >= 2 &&
                  c.pos.last is MapX:
            final map = c.pos.last as MapX;
            final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            for (final k in map.keys) {
              if (k.startsWith(':') || k.contains(' :')) {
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
              scanMerge(c.pos[i], curOwner, curOwnerName);
            }
            for (final item in map.items) {
              scanMerge(item, curOwner, curOwnerName);
            }
            for (final v in c.named.values) {
              scanMerge(v, curOwner, curOwnerName);
            }
          case Call c:
            for (final p in c.pos) {
              scanMerge(p, curOwner, curOwnerName);
            }
            for (final v in c.named.values) {
              scanMerge(v, curOwner, curOwnerName);
            }
          case Lit l:
            if (l.code.contains("'")) {
              for (final m in RegExp(r"'([^'\\$]*)'").allMatches(l.code)) {
                blockKey(m[1]!);
                if (_isStateOwner(m[1]!)) blocked.add(m[1]!);
              }
            }
          case MapX m:
            for (final k in m.keys) {
              blockKey(k);
            }
            for (final i in m.items) {
              scanMerge(i, curOwner, curOwnerName);
            }
          case ListX l:
            for (final i in l.items) {
              scanMerge(i, curOwner, curOwnerName);
            }
          case Named nm:
            scanMerge(nm.inner, curOwner, curOwnerName);
          case Fn f:
            scanMerge(f.body, curOwner, curOwnerName);
          case Then t:
            if (t.suffix.contains("'")) {
              for (final m in RegExp(r"'([^'\\$]*)'").allMatches(t.suffix)) {
                blockKey(m[1]!);
                if (_isStateOwner(m[1]!)) blocked.add(m[1]!);
              }
            }
            scanMerge(t.target, curOwner, curOwnerName);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanMerge(v, curOwner, curOwnerName);
            }
          case Cond c:
            for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
              recordOwnerKey(m[1]!, curOwner, curOwnerName);
            }
            scanMerge(c.item, curOwner, curOwnerName);
          case ForX f:
            if (f.data != null) scanMerge(f.data!, curOwner, curOwnerName);
            scanMerge(f.body, curOwner, curOwnerName);
          default:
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
        if (blocked.contains(cand)) continue;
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
        String remapMergedKey(String key) => [
          for (final part in key.split(' '))
            if (ownerOf(part) case (final name, final at) when at == 0 && mergeTo.containsKey(name))
              '${mergeTo[name]}${part.substring(name.length)}'
            else
              part,
        ].join(' ');

        final rawByName = <String, String>{for (final e in _ownerNames.entries) e.value: e.key};
        final rawMerge = <String, String>{
          for (final e in mergeTo.entries) (rawByName[e.key] ?? e.key): (rawByName[e.value] ?? e.value),
        };
        for (final elemId in _motion.keys.toList()) {
          final table = _motion[elemId]!;
          final next = <String, Map<int, (String?, String?)>>{};
          for (final e in table.entries) {
            final nk = [
              for (final part in e.key.split(' '))
                if (ownerOf(part) case (final rawName, final at) when at == 0 && rawMerge.containsKey(rawName))
                  '${rawMerge[rawName]}${part.substring(rawName.length)}'
                else
                  part,
            ].join(' ');
            next.putIfAbsent(nk, () => e.value);
          }
          _motion[elemId] = next;
        }

        final seenRewrite = Set<Ref>.identity();
        X rewriteMerged(X x) {
          switch (x) {
            case Ref r:
              if (seenRewrite.add(r)) r.body = rewriteMerged(r.body);
              return r;
            case Call c when c.name == 'StateOwner' && unwrapSoCalls.contains(c) && c.named['child'] != null:
              return rewriteMerged(c.named['child']!);
            case Call c when c.name == 'StateOwner' && addFlagsByTarget.containsKey(c):
              final added = addFlagsByTarget[c]!;
              return Call(
                'StateOwner',
                named: {
                  for (final e in c.named.entries) e.key: rewriteMerged(e.value),
                  for (final f in added) f: const Lit('true'),
                },
                ctorConst: c.ctorConst,
              )..why = c.why;
            case Call c when c.name == 'StateToggle' && c.named['group'] == null:
              final rawLit = c.named['toggle'];
              if (rawLit is Lit && rawLit.code.length >= 2 && rawLit.code.startsWith("'")) {
                final raw = rawLit.code.substring(1, rawLit.code.length - 1);
                final next = remapMergedKey(raw);
                if (next != raw) {
                  return Call(
                    'StateToggle',
                    named: {
                      for (final e in c.named.entries)
                        e.key: e.key == 'toggle' ? Lit(str(next)) : rewriteMerged(e.value),
                    },
                    ctorConst: c.ctorConst,
                  )..why = c.why;
                }
              }
              return Call(
                c.name,
                pos: [for (final p in c.pos) rewriteMerged(p)],
                named: {for (final e in c.named.entries) e.key: rewriteMerged(e.value)},
                ctorConst: c.ctorConst,
                hostCall: c.hostCall,
              )..why = c.why;
            case Call c
                when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                    c.pos.length >= 2 &&
                    c.pos.last is MapX:
              final map = c.pos.last as MapX;
              final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                  ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                  : null;
              final nextKeys = [
                for (final k in map.keys)
                  remapMergedKey(
                    holder != null && mergeTo.containsKey(holder) ? Emitter._expandShortKey(holder, k) : k,
                  ),
              ];
              final nextItems = [for (final item in map.items) rewriteMerged(item)];
              return c.rebuild(
                pos: [for (var i = 0; i < c.pos.length - 1; i++) rewriteMerged(c.pos[i]), MapX(nextKeys, nextItems)],
                named: {for (final e in c.named.entries) e.key: rewriteMerged(e.value)},
              );
            case Call c:
              return c.rebuild(
                pos: [for (final p in c.pos) rewriteMerged(p)],
                named: {for (final e in c.named.entries) e.key: rewriteMerged(e.value)},
              );
            case ListX l:
              return l.rebuild([for (final i in l.items) rewriteMerged(i)]);
            case Named nm:
              return Named(nm.name, rewriteMerged(nm.inner));
            case Fn f:
              return Fn(f.params, rewriteMerged(f.body));
            case Then t:
              return Then(rewriteMerged(t.target), t.suffix);
            case Pick p:
              return Pick([for (final (s, v) in p.runs) (s, rewriteMerged(v))], p.tokens);
            case Cond c:
              final nextTest = c.test.replaceAllMapped(
                RegExp(r"context\.isOn\('([^']*)'\)"),
                (m) => "context.isOn('${remapMergedKey(m[1]!)}')",
              );
              return c.withParts(
                nextTest,
                rewriteMerged(c.item),
                disjointTags: c.disjointTags,
                emitterOwned: c.emitterOwned,
              );
            case ForX f:
              return f.withParts(f.data == null ? null : rewriteMerged(f.data!), rewriteMerged(f.body));
            default:
              return x;
          }
        }

        _tree = rewriteMerged(_tree!);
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

    final taken = <(String, List<String>)>[];
    final seen = Set<Ref>.identity();
    X walk(X x, String? owner) {
      switch (x) {
        case Ref r:
          if (seen.add(r)) r.body = walk(r.body, owner);
          return r;
        case Call c when c.name == 'StateOwner':
          final code = (c.named['id'] as Lit).code;
          final name = code.substring(1, code.length - 1);
          MapX? motion;
          final element = elementOf[name];
          final table = element == null ? null : _motion[element];
          if (table != null) {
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
          var child = walk(c.named['child']!, name);
          if (dynamicCursor) {
            child = Call(
              'MouseRegion',
              named: {'cursor': walk(cursor, name), 'opaque': const Lit('false'), 'child': child},
            );
          }
          return Call(
            'StateOwner',
            named: {
              for (final e in c.named.entries)
                if (e.key != 'child' && !(e.key == 'cursor' && dynamicCursor)) e.key: e.value,
              'motion': motion,
              'child': child,
            },
            ctorConst: c.ctorConst,
          );
        case Call c when c.name == 'StateToggle' && owner != null && c.named['group'] == null:
          final act = c.named['action'];
          final isToggle = act == null || (act is Lit && act.code == "'toggle'");
          if (isToggle) {
            if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
              final raw = tLit.code.substring(1, tLit.code.length - 1);
              final short = Emitter._motionKey(owner, raw);
              if (short.startsWith(':') && !short.contains(' ')) {
                return Call(
                  'StateToggle',
                  named: {
                    for (final e in c.named.entries) e.key: e.key == 'toggle' ? Lit(str(short)) : walk(e.value, owner),
                  },
                  ctorConst: c.ctorConst,
                )..why = c.why;
              }
            }
          }
          return Call(
            c.name,
            pos: [for (final p in c.pos) walk(p, owner)],
            named: {for (final e in c.named.entries) e.key: walk(e.value, owner)},
            ctorConst: c.ctorConst,
            hostCall: c.hostCall,
          )..why = c.why;
        case Call c when c.name == 'context.stateOf' && owner != null && c.pos.length == 3 && c.pos[0] is Lit:
          final holderCode = (c.pos[0] as Lit).code;
          if (holderCode == str(owner)) {
            final nextMap = c.pos[2] is MapX
                ? MapX(
                    [for (final k in (c.pos[2] as MapX).keys) Emitter._motionKey(owner, k)],
                    [for (final item in (c.pos[2] as MapX).items) walk(item, owner)],
                  )
                : walk(c.pos[2], owner);
            return Call('context.state', pos: [walk(c.pos[1], owner), nextMap], ctorConst: false);
          }
          if (c.pos[2] case final MapX map when map.keys.isNotEmpty) {
            final holder = holderCode.substring(1, holderCode.length - 1);
            if (map.keys.every(
              (k) => !k.startsWith(':') && !k.contains(' :') && _isOwnLocalKey(Emitter._motionKey(owner, k)),
            )) {
              final shortKeys = [for (final k in map.keys) Emitter._motionKey(owner, k)];
              final ownerTimings = [for (final k in map.keys) motionByKey[owner]?[k]];
              final holderTimings = [for (final k in map.keys) motionByKey[holder]?[k]];
              final walkedBase = walk(c.pos[1], owner);
              final walkedMap = MapX(shortKeys, [for (final item in map.items) walk(item, owner)]);
              var sameAsOwner = true;
              for (var i = 0; i < shortKeys.length; i++) {
                if (holderTimings[i] != ownerTimings[i]) {
                  sameAsOwner = false;
                  break;
                }
              }
              if (sameAsOwner) {
                return Call('context.state', pos: [walkedBase, walkedMap], ctorConst: false);
              }
              if (holderTimings.toSet().length == 1) {
                final t = holderTimings.first;
                return Call(
                  'context.state',
                  pos: [walkedBase, walkedMap],
                  named: {'timing': t == null ? const Lit('Timing.none') : timingLit(t)},
                  ctorConst: false,
                );
              }
              final mKeys = <String>[];
              final mVals = <X>[];
              for (var i = 0; i < shortKeys.length; i++) {
                if (holderTimings[i] case final t?) {
                  mKeys.add(shortKeys[i]);
                  mVals.add(timingLit(t, standalone: false));
                }
              }
              return Call(
                'context.state',
                pos: [walkedBase, walkedMap],
                named: {'motion': MapX(mKeys, mVals)},
                ctorConst: false,
              );
            }
          }
          return c.rebuild(
            pos: [for (final p in c.pos) walk(p, owner)],
            named: {for (final e in c.named.entries) e.key: walk(e.value, owner)},
          );
        case Call c:
          return c.rebuild(
            pos: [for (final p in c.pos) walk(p, owner)],
            named: {for (final e in c.named.entries) e.key: walk(e.value, owner)},
          );
        case ListX l:
          return l.rebuild([for (final i in l.items) walk(i, owner)]);
        case Named nm:
          return Named(nm.name, walk(nm.inner, owner));
        case Fn f:
          return Fn(f.params, walk(f.body, owner));
        case Then t:
          return Then(walk(t.target, owner), t.suffix);
        case Pick p:
          return Pick([for (final (s, v) in p.runs) (s, walk(v, owner))], p.tokens);
        case Cond c:
          final test = owner == null
              ? c.test
              : c.test.replaceAllMapped(
                  RegExp(r"context\.isOn\('([^']*)'\)"),
                  (m) => "context.isOn('${Emitter._motionKey(owner, m[1]!)}')",
                );
          return c.withParts(test, walk(c.item, owner), disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
        case ForX f:
          return f.withParts(f.data == null ? null : walk(f.data!, owner), walk(f.body, owner));
        default:
          return x;
      }
    }

    _tree = walk(_tree!, null);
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
      final seenM = Set<Ref>.identity();
      void scanMotion(X x, String? owner) {
        switch (x) {
          case Ref r:
            if (seenM.add(r)) scanMotion(r.body, owner);
          case Call c when c.name == 'StateOwner':
            final idLit = c.named['id'] as Lit?;
            final next = idLit == null ? owner : idLit.code.substring(1, idLit.code.length - 1);
            for (final e in c.named.entries) {
              if (e.key != 'id') scanMotion(e.value, e.key == 'child' ? next : owner);
            }
          case Call c when c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit && c.pos[2] is MapX:
            final hc = (c.pos[0] as Lit).code;
            final h = hc.substring(1, hc.length - 1);
            final map = c.pos[2] as MapX;
            for (final k in map.keys) {
              usedMotion.add((h, Emitter._expandShortKey(h, k)));
            }
            for (final p in c.pos) {
              scanMotion(p, owner);
            }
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
            for (final p in c.pos) {
              scanMotion(p, owner);
            }
          case Call c:
            for (final p in c.pos) {
              scanMotion(p, owner);
            }
            for (final v in c.named.values) {
              scanMotion(v, owner);
            }
          case MapX m:
            for (final i in m.items) {
              scanMotion(i, owner);
            }
          case ListX l:
            for (final i in l.items) {
              scanMotion(i, owner);
            }
          case Named nm:
            scanMotion(nm.inner, owner);
          case Fn f:
            scanMotion(f.body, owner);
          case Then t:
            scanMotion(t.target, owner);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanMotion(v, owner);
            }
          case Cond c:
            scanMotion(c.item, owner);
          case ForX f:
            if (f.data != null) scanMotion(f.data!, owner);
            scanMotion(f.body, owner);
          default:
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
      void addLiveKey(String key) {
        for (final part in key.split(' ')) {
          if (ownerOf(part) case (final name, _)) liveOwners.add(name);
        }
      }

      for (final k in _anims.keys) {
        addLiveKey(_sk(k));
      }
      for (final slots in _stateGroups.values) {
        for (final slot in slots) {
          for (final part in slot.split('|')) {
            addLiveKey(part);
          }
        }
      }
      final seenLive = Set<Ref>.identity();
      void scanLive(X x) {
        switch (x) {
          case Ref r:
            if (seenLive.add(r)) scanLive(r.body);
          case Call c when c.name == 'StateOwner':
            if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
              liveOwners.add(idLit.code.substring(1, idLit.code.length - 1));
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case Call c when c.name == 'StateToggle':
            if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
              addLiveKey(tLit.code.substring(1, tLit.code.length - 1));
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case Call c when c.name == 'CssStates.activate' && c.pos.length >= 2 && c.pos[1] is Lit:
            final t = (c.pos[1] as Lit).code;
            if (t.length >= 2 && t.startsWith("'")) addLiveKey(t.substring(1, t.length - 1));
            for (final p in c.pos) {
              scanLive(p);
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case Call c when c.name == 'CssStates.setOwnerState' && c.pos.length >= 2 && c.pos[1] is Lit:
            final o = (c.pos[1] as Lit).code;
            if (o.length >= 2 && o.startsWith("'")) liveOwners.add(o.substring(1, o.length - 1));
            for (final p in c.pos) {
              scanLive(p);
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case Call c:
            for (final p in c.pos) {
              scanLive(p);
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case MapX m:
            for (final i in m.items) {
              scanLive(i);
            }
          case ListX l:
            for (final i in l.items) {
              scanLive(i);
            }
          case Named nm:
            scanLive(nm.inner);
          case Fn f:
            scanLive(f.body);
          case Then t:
            scanLive(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanLive(v);
            }
          case Cond c:
            scanLive(c.item);
          case ForX f:
            if (f.data != null) scanLive(f.data!);
            scanLive(f.body);
          default:
        }
      }

      scanLive(_tree!);

      // 2. Prune state keys referencing unmounted/unreferenced owners (e.g. TextSpan links).
      bool keyOwnersLive(String key, [String? holder]) {
        for (final part in key.split(' ')) {
          if (part.startsWith(':')) {
            if (holder != null && !liveOwners.contains(holder)) return false;
            continue;
          }
          if (ownerOf(part) case (final name, _)) {
            if (!liveOwners.contains(name)) return false;
          }
        }
        return true;
      }

      final seenPruneDead = Set<Ref>.identity();
      X pruneUnmounted(X x) {
        switch (x) {
          case Ref r:
            if (seenPruneDead.add(r)) r.body = pruneUnmounted(r.body);
            return r;
          case Call c
              when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                  c.pos.length >= 2 &&
                  c.pos.last is MapX:
            final holder =
                c.name == 'context.stateOf' &&
                    c.pos.length >= 3 &&
                    c.pos[0] is Lit &&
                    (c.pos[0] as Lit).code.length >= 2 &&
                    (c.pos[0] as Lit).code.startsWith("'")
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            final map = c.pos.last as MapX;
            final keptK = <String>[];
            final keptV = <X>[];
            for (var i = 0; i < map.keys.length; i++) {
              if (keyOwnersLive(map.keys[i], holder)) {
                keptK.add(map.keys[i]);
                keptV.add(pruneUnmounted(map.items[i]));
              }
            }
            final base = pruneUnmounted(c.pos[c.pos.length - 2]);
            if (keptK.isEmpty) return base;
            final lead = [for (final p in c.pos.take(c.pos.length - 2)) pruneUnmounted(p)];
            final newNamed = <String, X>{};
            for (final e in c.named.entries) {
              if (e.key == 'motion' && e.value is MapX) {
                final mm = e.value as MapX;
                final mk = <String>[], mv = <X>[];
                for (var i = 0; i < mm.keys.length; i++) {
                  if (keptK.contains(mm.keys[i])) {
                    mk.add(mm.keys[i]);
                    mv.add(mm.items[i]);
                  }
                }
                if (mk.isNotEmpty) newNamed['motion'] = MapX(mk, mv);
              } else {
                newNamed[e.key] = pruneUnmounted(e.value);
              }
            }
            return c.rebuild(pos: [...lead, base, MapX(keptK, keptV)], named: newNamed, ctorConst: false);
          case Call c:
            return c.rebuild(
              pos: [for (final p in c.pos) pruneUnmounted(p)],
              named: {for (final e in c.named.entries) e.key: pruneUnmounted(e.value)},
            );
          case ListX l:
            return l.rebuild([for (final i in l.items) pruneUnmounted(i)]);
          case Named nm:
            return Named(nm.name, pruneUnmounted(nm.inner));
          case Fn f:
            return Fn(f.params, pruneUnmounted(f.body));
          case Then t:
            return Then(pruneUnmounted(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (s, v) in p.runs) (s, pruneUnmounted(v))], p.tokens);
          case Cond c:
            return c.withItem(pruneUnmounted(c.item));
          case ForX f:
            return f.withParts(f.data == null ? null : pruneUnmounted(f.data!), pruneUnmounted(f.body));
          default:
            return x;
        }
      }

      _tree = pruneUnmounted(_tree!);
      for (final elemId in _motion.keys.toList()) {
        final table = _motion[elemId]!;
        table.removeWhere((rawK, _) => !keyOwnersLive(_sk(rawK)));
        if (table.isEmpty) _motion.remove(elemId);
      }

      // 3. Drop `id:` from purely local `StateOwner`s.
      final externalRefs = <String>{};
      void addOwnersInKey(String key) {
        for (final part in key.split(' ')) {
          if (ownerOf(part) case (final name, _)) externalRefs.add(name);
        }
      }

      void addOwnersInCode(String code) {
        if (!code.contains("'")) return;
        for (final m in RegExp(r"'([^'\\$]*)'").allMatches(code)) {
          final body = m[1]!;
          if (_isStateOwner(body)) externalRefs.add(body);
          addOwnersInKey(body);
        }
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
      for (final slots in _stateGroups.values) {
        for (final slot in slots) {
          for (final part in slot.split('|')) {
            addOwnersInKey(part);
          }
        }
      }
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
      final seenRef = Set<Ref>.identity();
      void scanRefs(X x) {
        switch (x) {
          case Ref r:
            if (seenRef.add(r)) scanRefs(r.body);
          case Lit l:
            addOwnersInCode(l.code);
          case Call c when c.name == 'StateOwner':
            for (final p in c.pos) {
              scanRefs(p);
            }
            for (final e in c.named.entries) {
              if (e.key != 'id') scanRefs(e.value);
            }
          case Call c:
            for (final p in c.pos) {
              scanRefs(p);
            }
            for (final v in c.named.values) {
              scanRefs(v);
            }
          case MapX m:
            for (final k in m.keys) {
              addOwnersInKey(k);
            }
            for (final i in m.items) {
              scanRefs(i);
            }
          case ListX l:
            for (final i in l.items) {
              scanRefs(i);
            }
          case Named nm:
            scanRefs(nm.inner);
          case Fn f:
            scanRefs(f.body);
          case Then t:
            addOwnersInCode(t.suffix);
            scanRefs(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanRefs(v);
            }
          case Cond c:
            addOwnersInCode(c.test);
            scanRefs(c.item);
          case ForX f:
            if (f.data != null) scanRefs(f.data!);
            scanRefs(f.body);
          default:
        }
      }

      scanRefs(_tree!);
      final seenDrop = Set<Ref>.identity();
      void dropLocalIds(X x) {
        switch (x) {
          case Ref r:
            if (seenDrop.add(r)) dropLocalIds(r.body);
          case Call c:
            if (c.name == 'StateOwner' && c.named['id'] is Lit) {
              final raw = (c.named['id']! as Lit).code;
              final name = raw.substring(1, raw.length - 1);
              if (!externalRefs.contains(name)) c.setNamed('id', null);
            }
            for (final p in c.pos) {
              dropLocalIds(p);
            }
            for (final v in c.named.values) {
              dropLocalIds(v);
            }
          case MapX m:
            for (final i in m.items) {
              dropLocalIds(i);
            }
          case ListX l:
            for (final i in l.items) {
              dropLocalIds(i);
            }
          case Named nm:
            dropLocalIds(nm.inner);
          case Fn f:
            dropLocalIds(f.body);
          case Then t:
            dropLocalIds(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              dropLocalIds(v);
            }
          case Cond c:
            dropLocalIds(c.item);
          case ForX f:
            if (f.data != null) dropLocalIds(f.data!);
            dropLocalIds(f.body);
          default:
        }
      }

      dropLocalIds(_tree!);

      // 4. Prune unreachable local state keys and unwrap dead anonymous `StateOwner`s.
      bool localKeyReachable(String key, Set<String> producible) {
        for (final part in key.split(' ')) {
          if (!part.startsWith(':')) continue;
          if (!cssStateAtoms(part.substring(1)).every(producible.contains)) return false;
        }
        return true;
      }

      X unwrapRefNamed(X x) => switch (x) {
        Ref r => unwrapRefNamed(r.body),
        Named nm => unwrapRefNamed(nm.inner),
        _ => x,
      };

      // Count Ref references so shared Refs are never mutated in place for one owner's scope.
      final refCounts = Map<Ref, int>.identity();
      final seenCount = Set<X>.identity();
      void countRefs(X x) {
        if (x is Ref) refCounts[x] = (refCounts[x] ?? 0) + 1;
        if (!seenCount.add(x)) return;
        for (final k in Emitter._kids(x)) {
          countRefs(k);
        }
      }

      countRefs(_tree!);

      X pruneOwnScope(X x, Set<String> producible, {String? activeToggle}) {
        switch (x) {
          case Ref r:
            final next = pruneOwnScope(r.body, producible, activeToggle: activeToggle);
            if (identical(next, r.body)) return r;
            if ((refCounts[r] ?? 0) <= 1) {
              r.body = next;
              return r;
            }
            return _withBody(r, next);
          case Call c when c.name == 'StateOwner':
            return c; // Stop at nested StateOwner boundary.
          case Call c when c.name == 'StateToggle' && c.named['group'] == null:
            final act = c.named['action'];
            final isToggle = act == null || (act is Lit && act.code == "'toggle'");
            final rawLit = c.named['toggle'];
            final keyCode = isToggle && rawLit is Lit && rawLit.code.startsWith("':") ? rawLit.code : null;
            final onCh = c.named['onChanged'];
            final noOpCb = onCh == null || (options.sourceShapeOnly && onCh is Tap);
            if (keyCode != null && activeToggle == keyCode && noOpCb && c.named['child'] != null) {
              return pruneOwnScope(c.named['child']!, producible, activeToggle: activeToggle);
            }
            final nextToggle = keyCode ?? activeToggle;
            return Call(
              c.name,
              pos: [for (final p in c.pos) pruneOwnScope(p, producible, activeToggle: nextToggle)],
              named: {
                for (final e in c.named.entries)
                  e.key: pruneOwnScope(e.value, producible, activeToggle: e.key == 'child' ? nextToggle : activeToggle),
              },
              ctorConst: c.ctorConst,
            )..why = c.why;
          case Call c when c.name == 'context.state' && c.pos.length == 2 && c.pos[1] is MapX:
            final map = c.pos[1] as MapX;
            final keptK = <String>[], keptV = <X>[];
            for (var i = 0; i < map.keys.length; i++) {
              if (localKeyReachable(map.keys[i], producible)) {
                keptK.add(map.keys[i]);
                keptV.add(pruneOwnScope(map.items[i], producible, activeToggle: activeToggle));
              }
            }
            final base = pruneOwnScope(c.pos[0], producible, activeToggle: activeToggle);
            if (keptK.isEmpty) return base;
            final newNamed = <String, X>{};
            for (final e in c.named.entries) {
              if (e.key == 'motion' && e.value is MapX) {
                final mm = e.value as MapX;
                final mk = <String>[], mv = <X>[];
                for (var i = 0; i < mm.keys.length; i++) {
                  if (keptK.contains(mm.keys[i])) {
                    mk.add(mm.keys[i]);
                    mv.add(mm.items[i]);
                  }
                }
                if (mk.isNotEmpty) newNamed['motion'] = MapX(mk, mv);
              } else {
                newNamed[e.key] = pruneOwnScope(e.value, producible, activeToggle: activeToggle);
              }
            }
            return Call('context.state', pos: [base, MapX(keptK, keptV)], named: newNamed, ctorConst: false);
          case Call c:
            final rebuilt = c.rebuild(
              pos: [for (final p in c.pos) pruneOwnScope(p, producible, activeToggle: activeToggle)],
              named: {
                for (final e in c.named.entries) e.key: pruneOwnScope(e.value, producible, activeToggle: activeToggle),
              },
            );
            if (rebuilt is! Sel &&
                rebuilt.name == 'MouseRegion' &&
                rebuilt.pos.isEmpty &&
                rebuilt.named.length == 3 &&
                rebuilt.named['cursor'] is Lit &&
                (rebuilt.named['cursor']! as Lit).code == 'MouseCursor.defer' &&
                rebuilt.named['opaque'] is Lit &&
                (rebuilt.named['opaque']! as Lit).code == 'false' &&
                rebuilt.named['child'] != null) {
              return rebuilt.named['child']!;
            }
            return rebuilt;
          case ListX l:
            return l.rebuild([for (final i in l.items) pruneOwnScope(i, producible, activeToggle: activeToggle)]);
          case Named nm:
            return Named(nm.name, pruneOwnScope(nm.inner, producible, activeToggle: activeToggle));
          case Fn f:
            return Fn(f.params, pruneOwnScope(f.body, producible, activeToggle: activeToggle));
          case Then t:
            return Then(pruneOwnScope(t.target, producible, activeToggle: activeToggle), t.suffix);
          case Pick p:
            return Pick([
              for (final (s, v) in p.runs) (s, pruneOwnScope(v, producible, activeToggle: activeToggle)),
            ], p.tokens);
          case Cond c:
            return c.withItem(pruneOwnScope(c.item, producible, activeToggle: activeToggle));
          case ForX f:
            return f.withParts(
              f.data == null ? null : pruneOwnScope(f.data!, producible, activeToggle: activeToggle),
              pruneOwnScope(f.body, producible, activeToggle: activeToggle),
            );
          default:
            return x;
        }
      }

      ({bool anyRead, Set<String> atoms}) scanOwnReads(X root) {
        var anyRead = false;
        final atoms = <String>{};
        final seen = Set<X>.identity();
        void addLocalKey(String k) {
          for (final part in k.split(' ')) {
            if (part.startsWith(':')) atoms.addAll(cssStateAtoms(part.substring(1)));
          }
        }

        void go(X x) {
          if (!seen.add(x)) return;
          switch (x) {
            case Ref r:
              go(r.body);
            case Call c when c.name == 'StateOwner':
              return;
            case Call c when c.name == 'context.state':
              anyRead = true;
              if (c.pos.length == 2 && c.pos[1] is MapX) {
                for (final k in (c.pos[1] as MapX).keys) {
                  addLocalKey(k);
                }
              }
              for (final p in c.pos) {
                go(p);
              }
              for (final v in c.named.values) {
                go(v);
              }
            case Call c:
              for (final p in c.pos) {
                go(p);
              }
              for (final v in c.named.values) {
                go(v);
              }
            case ListX l:
              for (final i in l.items) {
                go(i);
              }
            case Named nm:
              go(nm.inner);
            case Fn f:
              go(f.body);
            case Then t:
              go(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                go(v);
              }
            case Cond c:
              for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
                final k = m[1]!;
                if (k.startsWith(':') || k.contains(' :')) {
                  anyRead = true;
                  addLocalKey(k);
                }
              }
              go(c.item);
            case ForX f:
              if (f.data != null) go(f.data!);
              go(f.body);
            default:
          }
        }

        go(root);
        return (anyRead: anyRead, atoms: atoms);
      }

      ({Set<String> atoms, bool hasLocal}) scanOwnToggles(X root) {
        final atoms = <String>{};
        var hasLocal = false;
        final seen = Set<X>.identity();
        void go(X x) {
          if (!seen.add(x)) return;
          switch (x) {
            case Ref r:
              go(r.body);
            case Call c when c.name == 'StateOwner':
              return;
            case Call c when c.name == 'StateToggle':
              if (c.named['group'] == null) {
                final act = c.named['action'];
                if (act == null || (act is Lit && act.code == "'toggle'")) {
                  if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
                    final raw = tLit.code.substring(1, tLit.code.length - 1);
                    if (raw.startsWith(':') && !raw.contains(' ')) {
                      hasLocal = true;
                      atoms.addAll(cssStateAtoms(raw.substring(1)));
                    }
                  }
                }
              }
              for (final v in c.named.values) {
                go(v);
              }
            case Call c:
              for (final p in c.pos) {
                go(p);
              }
              for (final v in c.named.values) {
                go(v);
              }
            case ListX l:
              for (final i in l.items) {
                go(i);
              }
            case Named nm:
              go(nm.inner);
            case Fn f:
              go(f.body);
            case Then t:
              go(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                go(v);
              }
            case Cond c:
              go(c.item);
            case ForX f:
              if (f.data != null) go(f.data!);
              go(f.body);
            default:
          }
        }

        go(root);
        return (atoms: atoms, hasLocal: hasLocal);
      }

      final seenClean = Set<Ref>.identity();
      X cleanLocalOwners(X x) {
        switch (x) {
          case Ref r:
            if (seenClean.add(r)) r.body = cleanLocalOwners(r.body);
            return r;
          case Call c when c.name == 'StateOwner' && !c.named.containsKey('id') && !c.named.containsKey('controller'):
            var child = cleanLocalOwners(c.named['child']!);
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
            return Call('StateOwner', named: named, ctorConst: c.ctorConst);
          case Call c:
            return c.rebuild(
              pos: [for (final p in c.pos) cleanLocalOwners(p)],
              named: {for (final e in c.named.entries) e.key: cleanLocalOwners(e.value)},
            );
          case ListX l:
            return l.rebuild([for (final i in l.items) cleanLocalOwners(i)]);
          case Named nm:
            return Named(nm.name, cleanLocalOwners(nm.inner));
          case Fn f:
            return Fn(f.params, cleanLocalOwners(f.body));
          case Then t:
            return Then(cleanLocalOwners(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (s, v) in p.runs) (s, cleanLocalOwners(v))], p.tokens);
          case Cond c:
            return c.withItem(cleanLocalOwners(c.item));
          case ForX f:
            return f.withParts(f.data == null ? null : cleanLocalOwners(f.data!), cleanLocalOwners(f.body));
          default:
            return x;
        }
      }

      _tree = cleanLocalOwners(_tree!);

      // 4b. Canonicalize subtree-local checkboxes (`~toggle:checked`) and
      //     subtree-local radio groups (`~group:N`) onto their minimal enclosing
      //     non-root `Ref` BEFORE `_finishWidgets`, so repeated cards carrying
      //     per-card expand toggles or per-card radio pickers unify into one
      //     clean parameterized widget instead of exploding into N copies.
      if (!options.referenceOnly) {
        final blockedLocalOwners = <String>{'scheme'};
        for (final spec in _animSpecs.values) {
          blockedLocalOwners.add(spec.ownerName);
          for (final k in [...spec.pauseKeys, ...spec.resumeKeys]) {
            for (final part in _sk(k).split(' ')) {
              if (ownerOf(part) case (final name, _)) blockedLocalOwners.add(name);
            }
          }
        }
        for (final k in _anims.keys) {
          for (final part in _sk(k).split(' ')) {
            if (ownerOf(part) case (final name, _)) blockedLocalOwners.add(name);
          }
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
          final slots = e.value;
          if (slots.length < 2) continue;
          if (slots.any((s) => s.contains('|') || s.contains(' '))) continue;
          var ok = true;
          var initIdx = -1;
          final owners = <String>[];
          for (var i = 0; i < slots.length; i++) {
            final at = slots[i].indexOf(':');
            if (at <= 0) {
              ok = false;
              break;
            }
            final o = slots[i].substring(0, at);
            final a = slots[i].substring(at + 1);
            if (a != 'checked' && a != 'not(:checked)') {
              ok = false;
              break;
            }
            if (a == 'not(:checked)' && initIdx == -1) initIdx = i;
            owners.add(o);
          }
          if (!ok) continue;
          for (final o in owners) {
            if (groupMemberOwners.containsKey(o)) {
              ok = false;
              break;
            }
          }
          if (!ok) continue;
          for (final o in owners) {
            groupMemberOwners[o] = e.key;
          }
          validLocalGroups[e.key] = (owners: owners, initIdx: initIdx);
        }

        // Recount Ref occurrences after cleanLocalOwners.
        final refUseCnt = Map<Ref, int>.identity();
        final seenCnt = Set<X>.identity();
        void recountRefs(X x) {
          if (x is Ref) refUseCnt[x] = (refUseCnt[x] ?? 0) + 1;
          if (!seenCnt.add(x)) return;
          for (final k in Emitter._kids(x)) {
            recountRefs(k);
          }
        }

        recountRefs(_tree!);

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
          for (final part in key.split(' ')) {
            if (part.isEmpty || part == 'scheme:dark' || part.startsWith('media:') || part.startsWith(':')) continue;
            if (ownerOf(part) case (final name, final at) when at == 0) {
              recordOwnerPath(name, stack);
              final atoms = cssStateAtoms(part.substring(name.length + 1));
              ownerAtomsSeen.putIfAbsent(name, () => <String>{}).addAll(atoms);
              if (atoms.contains('not(:checked)')) ownerInitChecked[name] = true;
              if (isRead) ownerReadCount[name] = (ownerReadCount[name] ?? 0) + 1;
            }
          }
        }

        final seenScanSub = Set<X>.identity();
        void scanSubtreeOwners(X x, List<Ref> stack) {
          switch (x) {
            case Ref r:
              if (refUseCnt[r] != 1) {
                // Shared Ref across multiple branches: record all owners under current stack without pushing r.
                if (!seenScanSub.add(r)) return;
                scanSubtreeOwners(r.body, stack);
                return;
              }
              stack.add(r);
              scanSubtreeOwners(r.body, stack);
              stack.removeLast();
            case Call c when c.name == 'StateOwner':
              if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
                final o = idLit.code.substring(1, idLit.code.length - 1);
                ownerHasOwnStateOwner.add(o);
                recordOwnerPath(o, stack);
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case Call c when c.name == 'StateToggle':
              if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
                final raw = tLit.code.substring(1, tLit.code.length - 1);
                if (!raw.startsWith(':') && !raw.contains(' ')) {
                  if (ownerOf(raw) case (final name, final at) when at == 0) {
                    recordOwnerPath(name, stack);
                    final atoms = cssStateAtoms(raw.substring(name.length + 1));
                    ownerAtomsSeen.putIfAbsent(name, () => <String>{}).addAll(atoms);
                    if (atoms.contains('not(:checked)')) ownerInitChecked[name] = true;
                    ownerToggleCount[name] = (ownerToggleCount[name] ?? 0) + 1;
                    final act = c.named['action'];
                    final isGroupToggle = c.named['group'] != null;
                    if (act != null &&
                        (act is! Lit ||
                            (isGroupToggle
                                ? (act.code != "'toggle'" && act.code != "'set'" && act.code != "'open'")
                                : act.code != "'toggle'"))) {
                      blockedLocalOwners.add(name);
                    }
                    final onCh = c.named['onChanged'];
                    if (onCh != null && !(options.sourceShapeOnly && onCh is Tap)) {
                      blockedLocalOwners.add(name);
                    }
                  }
                }
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case Call c
                when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                    c.pos.length >= 2 &&
                    c.pos.last is MapX:
              final map = c.pos.last as MapX;
              for (final k in map.keys) {
                recordKeyRefs(k, stack, isRead: true);
              }
              for (final p in c.pos) {
                scanSubtreeOwners(p, stack);
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case Call c when c.name == 'CssStates.activate' || c.name == 'CssStates.setOwnerState':
              if (c.pos.length >= 2 && c.pos[1] is Lit) {
                final raw = (c.pos[1] as Lit).code;
                if (raw.length >= 2 && raw.startsWith("'")) {
                  final body = raw.substring(1, raw.length - 1);
                  if (ownerOf(body) case (final name, _)) {
                    blockedLocalOwners.add(name);
                  } else if (_isStateOwner(body)) {
                    blockedLocalOwners.add(body);
                  }
                }
              }
              for (final p in c.pos) {
                scanSubtreeOwners(p, stack);
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case Call c:
              for (final p in c.pos) {
                scanSubtreeOwners(p, stack);
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case MapX m:
              for (final i in m.items) {
                scanSubtreeOwners(i, stack);
              }
            case ListX l:
              for (final i in l.items) {
                scanSubtreeOwners(i, stack);
              }
            case Named nm:
              scanSubtreeOwners(nm.inner, stack);
            case Fn f:
              scanSubtreeOwners(f.body, stack);
            case Then t:
              scanSubtreeOwners(t.target, stack);
            case Pick p:
              for (final (_, v) in p.runs) {
                scanSubtreeOwners(v, stack);
              }
            case Cond c:
              for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
                recordKeyRefs(m[1]!, stack, isRead: true);
              }
              scanSubtreeOwners(c.item, stack);
            case ForX f:
              if (f.data != null) scanSubtreeOwners(f.data!, stack);
              scanSubtreeOwners(f.body, stack);
            default:
          }
        }

        scanSubtreeOwners(_tree!, <Ref>[]);

        // Select non-overlapping subtree-local checkboxes (`~toggle:checked`).
        final refAncestors = Map<Ref, Set<Ref>>.identity();
        void indexAncestors(X x, List<Ref> stack) {
          if (x is Ref) {
            if (refUseCnt[x] != 1) return;
            refAncestors[x] = Set<Ref>.identity()..addAll(stack);
            stack.add(x);
            indexAncestors(x.body, stack);
            stack.removeLast();
            return;
          }
          for (final k in Emitter._kids(x)) {
            indexAncestors(k, stack);
          }
        }

        indexAncestors(_tree!, <Ref>[]);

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
          if (identical(targetRef, rootRef) || refUseCnt[targetRef] != 1) continue;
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
          if (identical(targetRef, rootRef) || refUseCnt[targetRef] != 1) continue;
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

          String rewriteScopedKey(String key, String? toggleOwner, Map<String, int>? groupSlotByOwner) {
            final parts = key.split(' ');
            var changed = false;
            for (var i = 0; i < parts.length; i++) {
              final part = parts[i];
              if (part.isEmpty || part == 'scheme:dark' || part.startsWith('media:') || part.startsWith(':')) continue;
              if (ownerOf(part) case (final name, final at) when at == 0) {
                final rest = part.substring(name.length + 1);
                if (toggleOwner != null && name == toggleOwner) {
                  parts[i] = '~toggle:$rest';
                  changed = true;
                } else if (groupSlotByOwner != null && groupSlotByOwner.containsKey(name)) {
                  final idx = groupSlotByOwner[name]!;
                  final isNeg = rest.startsWith('not(:') && rest.endsWith(')');
                  parts[i] = isNeg ? '~group:not(:$idx)' : '~group:$idx';
                  changed = true;
                }
              }
            }
            return changed ? parts.join(' ') : key;
          }

          final seenRewrite = Map<Ref, Set<(String?, Map<String, int>?)>>.identity();
          final wrappedToggleRefs = Set<Ref>.identity();
          final wrappedGroupRefs = Set<Ref>.identity();
          X rewriteSubtree(X x, String? toggleOwner, Map<String, int>? groupSlotByOwner) {
            switch (x) {
              case Ref r:
                final tInfo = localToggleByRef[r];
                final gInfo = localGroupByRef[r];
                final nextToggle = tInfo?.owner ?? toggleOwner;
                final nextGroup = gInfo == null
                    ? groupSlotByOwner
                    : {for (var i = 0; i < gInfo.owners.length; i++) gInfo.owners[i]: i};
                if (!(seenRewrite[r] ??= <(String?, Map<String, int>?)>{}).add((nextToggle, nextGroup))) {
                  return r;
                }
                if (nextToggle != null || nextGroup != null) {
                  var body = rewriteSubtree(r.body, nextToggle, nextGroup);
                  if (gInfo != null && wrappedGroupRefs.add(r)) {
                    body = Call(
                      'StateOwner',
                      named: {'localGroup': Lit("'${gInfo.owners.length}:${gInfo.initIdx}'"), 'child': body},
                      ctorConst: false,
                    );
                  }
                  if (tInfo != null && wrappedToggleRefs.add(r)) {
                    body = Call(
                      'StateOwner',
                      named: {'localToggle': Lit('${tInfo.initChecked}'), 'child': body},
                      ctorConst: false,
                    );
                  }
                  r.body = body;
                } else {
                  r.body = rewriteSubtree(r.body, toggleOwner, groupSlotByOwner);
                }
                return r;
              case Call c when c.name == 'StateToggle' && (toggleOwner != null || groupSlotByOwner != null):
                final rawLit = c.named['toggle'];
                if (rawLit is Lit && rawLit.code.length >= 2 && rawLit.code.startsWith("'")) {
                  final raw = rawLit.code.substring(1, rawLit.code.length - 1);
                  final nextRaw = rewriteScopedKey(raw, toggleOwner, groupSlotByOwner);
                  if (nextRaw != raw) {
                    final newNamed = <String, X>{};
                    for (final e in c.named.entries) {
                      if (e.key == 'toggle') {
                        newNamed['toggle'] = Lit(str(nextRaw));
                      } else if (e.key == 'group' && nextRaw.startsWith('~group:')) {
                        continue;
                      } else {
                        newNamed[e.key] = rewriteSubtree(e.value, toggleOwner, groupSlotByOwner);
                      }
                    }
                    return c.rebuild(named: newNamed);
                  }
                }
                return c.rebuild(
                  pos: [for (final p in c.pos) rewriteSubtree(p, toggleOwner, groupSlotByOwner)],
                  named: {
                    for (final e in c.named.entries) e.key: rewriteSubtree(e.value, toggleOwner, groupSlotByOwner),
                  },
                );
              case Call c
                  when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                      c.pos.length >= 2 &&
                      c.pos.last is MapX &&
                      (toggleOwner != null || groupSlotByOwner != null):
                final map = c.pos.last as MapX;
                final newKeys = [for (final k in map.keys) rewriteScopedKey(k, toggleOwner, groupSlotByOwner)];
                final anyKeyChanged = [for (var i = 0; i < map.keys.length; i++) newKeys[i] != map.keys[i]]
                    .any((b) => b);
                final newItems = [for (final it in map.items) rewriteSubtree(it, toggleOwner, groupSlotByOwner)];
                final baseVal = rewriteSubtree(c.pos[c.pos.length - 2], toggleOwner, groupSlotByOwner);
                // When rewriting `context.stateOf(holder, base, map)` to scoped keys,
                // inline any `_motion` timing from `holder` onto `context.state` so
                // transitions stay intact AND `holder` no longer splits widget shapes.
                if (anyKeyChanged &&
                    c.name == 'context.stateOf' &&
                    c.pos.length == 3 &&
                    c.pos[0] is Lit &&
                    c.named.isEmpty) {
                  final hc = (c.pos[0] as Lit).code;
                  final holder = hc.length >= 2 && hc.startsWith("'") ? hc.substring(1, hc.length - 1) : '';
                  final holderTimings = [for (final k in map.keys) motionByKey[holder]?[k]];
                  final unique = holderTimings.toSet();
                  if (unique.length == 1) {
                    final t = unique.first;
                    return Call(
                      'context.state',
                      pos: [baseVal, MapX(newKeys, newItems)],
                      named: t == null ? const {} : {'timing': timingLit(t)},
                      ctorConst: false,
                    )..why = c.why;
                  }
                  final mk = <String>[];
                  final mv = <X>[];
                  for (var i = 0; i < newKeys.length; i++) {
                    if (holderTimings[i] case final t?) {
                      mk.add(newKeys[i]);
                      mv.add(timingLit(t, standalone: false));
                    }
                  }
                  return Call(
                    'context.state',
                    pos: [baseVal, MapX(newKeys, newItems)],
                    named: mk.isEmpty ? const {} : {'motion': MapX(mk, mv)},
                    ctorConst: false,
                  )..why = c.why;
                }
                final newPos = [
                  for (var i = 0; i < c.pos.length - 1; i++) rewriteSubtree(c.pos[i], toggleOwner, groupSlotByOwner),
                  MapX(newKeys, newItems),
                ];
                final newNamed = <String, X>{};
                for (final e in c.named.entries) {
                  if (e.key == 'motion' && e.value is MapX) {
                    final mm = e.value as MapX;
                    newNamed['motion'] = MapX([
                      for (final k in mm.keys) rewriteScopedKey(k, toggleOwner, groupSlotByOwner),
                    ], mm.items);
                  } else {
                    newNamed[e.key] = rewriteSubtree(e.value, toggleOwner, groupSlotByOwner);
                  }
                }
                return c.rebuild(pos: newPos, named: newNamed);
              case Call c:
                return c.rebuild(
                  pos: [for (final p in c.pos) rewriteSubtree(p, toggleOwner, groupSlotByOwner)],
                  named: {
                    for (final e in c.named.entries) e.key: rewriteSubtree(e.value, toggleOwner, groupSlotByOwner),
                  },
                );
              case ListX l:
                return l.rebuild([for (final i in l.items) rewriteSubtree(i, toggleOwner, groupSlotByOwner)]);
              case Named nm:
                return Named(nm.name, rewriteSubtree(nm.inner, toggleOwner, groupSlotByOwner));
              case Fn f:
                return Fn(f.params, rewriteSubtree(f.body, toggleOwner, groupSlotByOwner));
              case Then t:
                return Then(rewriteSubtree(t.target, toggleOwner, groupSlotByOwner), t.suffix);
              case Pick p:
                return Pick([
                  for (final (s, v) in p.runs) (s, rewriteSubtree(v, toggleOwner, groupSlotByOwner)),
                ], p.tokens);
              case Cond c:
                final nextTest = (toggleOwner != null || groupSlotByOwner != null)
                    ? c.test.replaceAllMapped(
                        RegExp(r"context\.isOn\('([^']*)'\)"),
                        (m) => "context.isOn('${rewriteScopedKey(m[1]!, toggleOwner, groupSlotByOwner)}')",
                      )
                    : c.test;
                return c.withParts(
                  nextTest,
                  rewriteSubtree(c.item, toggleOwner, groupSlotByOwner),
                  disjointTags: c.disjointTags,
                  emitterOwned: c.emitterOwned,
                );
              case ForX f:
                return f.withParts(
                  f.data == null ? null : rewriteSubtree(f.data!, toggleOwner, groupSlotByOwner),
                  rewriteSubtree(f.body, toggleOwner, groupSlotByOwner),
                );
              default:
                return x;
            }
          }

          _tree = rewriteSubtree(_tree!, null, null);
        }
      }

      // 5. Allow repeated leaf interactive elements whose root is an active
      // anonymous `StateOwner` (e.g. hoverable `<a>`/`<button>` links) to share one widget.
      if (!options.referenceOnly) {
        final seenEx = Set<Ref>.identity();
        void markExtractable(X x) {
          switch (x) {
            case Ref r:
              if (!seenEx.add(r)) return;
              if (!r.pinned && !r.extractable) {
                final b = r.body is Named ? (r.body as Named).inner : r.body;
                if (b is Call &&
                    b.name == 'StateOwner' &&
                    !b.named.containsKey('id') &&
                    !b.named.containsKey('controller')) {
                  r.extractable = true;
                }
              }
              markExtractable(r.body);
            case Call c:
              for (final p in c.pos) {
                markExtractable(p);
              }
              for (final v in c.named.values) {
                markExtractable(v);
              }
            case ListX l:
              for (final i in l.items) {
                markExtractable(i);
              }
            case Named nm:
              markExtractable(nm.inner);
            case Fn f:
              markExtractable(f.body);
            case Then t:
              markExtractable(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                markExtractable(v);
              }
            case Cond c:
              markExtractable(c.item);
            case ForX f:
              if (f.data != null) markExtractable(f.data!);
              markExtractable(f.body);
            default:
          }
        }

        markExtractable(_tree!);
      }
      _pruneUnusedTimingNames();
    }
    _collectRefs();
  }
}
