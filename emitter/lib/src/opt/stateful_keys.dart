part of '../emitter.dart';

/// Dynamic stateful boundary keying and unit test hooks.
extension _StatefulKeys on Emitter {
  /// Attaches stable DOM-identity private keys (`_Sk(0)`, `_Sk((0, row))`) at
  /// dynamic Flutter reconciliation boundaries (multi-child widget/table lists
  /// containing conditional or reordering children, and `Pick`/`Sel` branch
  /// swaps) whenever persistent stateful controls (form inputs, `<details>`
  /// disclosures, or local-toggle switches) could otherwise shift slot indices
  /// or swap identities across viewport resizes or CSS state transitions.
  ///
  /// Uses a single Emitter-wide collision-free private `LocalKey` type (`_Sk`)
  /// keyed by stable source DOM identity so alternate disjoint responsive
  /// positions of the same control reuse one key, distinct active siblings
  /// (including adjacent `Pick`/`Sel` groups and overlapping `Cond`s) never
  /// collide, and generated keys can never collide with any host `Key`/`ValueKey`.
  ///
  /// Runs right after `_tidy()` (before `_finishWidgets` and `_foldRepeats`) so
  /// keys live at the exact reconciliation boundary, survive extraction and
  /// repeat folding, and are verified by `H2F_VERIFY_WHOLE_TREE=1`.
  void _keyDynamicStatefulBoundaries({
    Set<String> knownStableVars = const {},
    Set<String> knownWidthVars = const {},
    Set<String> knownFiniteWidthVars = const {},
    bool onlyUpgradeExistingSk = false,
  }) {
    if (_tree == null) return;
    _pickSkClassName();

    const multiChildWidgets = {
      'Row',
      'Column',
      'Flex',
      'Wrap',
      'Stack',
      'FlexLine',
      'Tracks',
      'MultiColumn',
      'ListView',
      'SliverList',
      'Table',
      'TableRow',
      'TableBox',
    };
    const keyableDirectWidgets = {
      'FlexCell',
      'TrackCell',
      'TableRow',
      'TableSlot',
      'Expanded',
      'Flexible',
      'Positioned',
      'Positioned.fill',
      'Padding',
      'Container',
      'Align',
      'Center',
      'SizedBox',
      'ConstrainedBox',
      'DecoratedBox',
      'ColoredBox',
      'ClipRect',
      'ClipRRect',
      'Opacity',
      'Transform',
      'Transform.translate',
      'Transform.scale',
      'Transform.rotate',
      'MouseRegion',
      'GestureDetector',
      'Focus',
      'Semantics',
      'ExcludeSemantics',
      'IgnorePointer',
      'Row',
      'Column',
      'Flex',
      'Wrap',
      'Stack',
      'FlexLine',
      'Tracks',
      'StickyBlock',
      'Inset',
      'LineBox',
      'KeyedSubtree',
    };

    final domKey = <String, int>{};
    var nextKeyId = _nextSkId;
    int allocFreshId() => nextKeyId++;

    int keyIdFor(String? domId) {
      if (domId != null && domId.isNotEmpty) {
        return domKey.putIfAbsent(domId, allocFreshId);
      }
      return allocFreshId();
    }

    final generatedKeyBase = Map<Call, int>.identity();
    final generatedKeyBinders = Map<Call, List<String>>.identity();
    final skScalarRx = RegExp(r'^(\d+)$');
    final skTupleRx = RegExp(r'^\((\d+),\s*(.+)\)$');
    void seedExistingSkKeys(X root) {
      final seen = Set<X>.identity();
      void visit(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Sel s:
            visit(s.flag);
            visit(s.on);
            visit(s.off);
          case Call c:
            if (c.name == _skClassName && c.pos.length == 1 && c.pos.first is Lit) {
              final code = (c.pos.first as Lit).code.trim();
              if (skScalarRx.firstMatch(code) case final m?) {
                final id = int.parse(m[1]!);
                generatedKeyBase[c] = id;
                generatedKeyBinders[c] = const <String>[];
                if (id >= nextKeyId) nextKeyId = id + 1;
              } else if (skTupleRx.firstMatch(code) case final m?) {
                final id = int.parse(m[1]!);
                final bs = [
                  for (final p in m[2]!.split(','))
                    if (p.trim().isNotEmpty) p.trim(),
                ];
                generatedKeyBase[c] = id;
                generatedKeyBinders[c] = List<String>.unmodifiable(bs);
                if (id >= nextKeyId) nextKeyId = id + 1;
              }
            }
            for (final a in c.pos) {
              visit(a);
            }
            for (final v in c.named.values) {
              visit(v);
            }
          case Ref r:
            visit(r.call ?? r.body);
          case ListX l:
            for (final it in l.items) {
              visit(it);
            }
          case Pick p:
            for (final (_, v) in p.runs) {
              visit(v);
            }
          case Cond c:
            visit(c.item);
          case Named nm:
            visit(nm.inner);
          case ForX f:
            if (f.data case final d?) visit(d);
            visit(f.body);
          case Fn f:
            visit(f.body);
          case Then t:
            visit(t.target);
          case RecordX r:
            for (final (_, v) in r.fields) {
              visit(v);
            }
          default:
            break;
        }
      }

      visit(root);
    }

    seedExistingSkKeys(_tree!);

    final emitterSkMemo = Map<X, bool>.identity();
    bool hasEmitterSk(X x) {
      if (emitterSkMemo[x] case final cached?) return cached;
      emitterSkMemo[x] = false;
      final res = switch (x) {
        Sel s => hasEmitterSk(s.on) || hasEmitterSk(s.off),
        Call c => generatedKeyBase.containsKey(c) || c.pos.any(hasEmitterSk) || c.named.values.any(hasEmitterSk),
        Ref r => hasEmitterSk(r.call ?? r.body),
        ListX l => l.items.any(hasEmitterSk),
        Pick p => p.runs.any((r) => hasEmitterSk(r.$2)),
        Cond c => hasEmitterSk(c.item),
        Named nm => hasEmitterSk(nm.inner),
        ForX f => hasEmitterSk(f.body),
        Fn f => hasEmitterSk(f.body),
        Then t => hasEmitterSk(t.target),
        RecordX r => r.fields.any((e) => hasEmitterSk(e.$2)),
        _ => false,
      };
      return emitterSkMemo[x] = res;
    }

    Call makeKeyCall(int baseId, List<String> binders) {
      final Call k;
      if (binders.isEmpty) {
        k = Call(_skClassName, pos: [Lit('$baseId')], ctorConst: true);
      } else {
        k = Call(
          _skClassName,
          pos: [Lit('($baseId, ${binders.join(', ')})', k: false, hostExpr: true)],
          ctorConst: true,
        );
      }
      generatedKeyBase[k] = baseId;
      generatedKeyBinders[k] = List<String>.unmodifiable(binders);
      return k;
    }

    bool subtreeUsesAnyBinder(X root, Set<String> targetBinders) {
      if (targetBinders.isEmpty) return false;
      bool codeUses(String code) => targetBinders.any((b) => code.contains(b) && dartExprRefsIdentifier(code, b));
      final seen = Set<X>.identity();
      bool go(X x) {
        if (!seen.add(x)) return false;
        return switch (x) {
          Lit l => !l.k && codeUses(l.code),
          Param p => codeUses(p.name),
          Sel s => go(s.flag) || go(s.on) || go(s.off),
          Ref r => go(r.call ?? r.body),
          Call c =>
            (generatedKeyBinders[c]?.any(targetBinders.contains) ?? false) ||
                (c.hostCall && codeUses(c.name)) ||
                c.pos.any(go) ||
                c.named.values.any(go),
          ListX l => l.items.any(go),
          Pick p => p.runs.any((r) => go(r.$2)),
          Cond c => codeUses(c.test) || go(c.item),
          Named nm => go(nm.inner),
          ForX f => (f.data != null && go(f.data!)) || (f.countExpr != null && codeUses(f.countExpr!)) || go(f.body),
          Fn f => go(f.body),
          Then t => go(t.target) || codeUses(t.suffix),
          RecordX r => r.fields.any((e) => go(e.$2)),
          _ => false,
        };
      }

      return go(root);
    }

    // Resolve width-threshold identifiers ONLY through registered breakpoint
    // tokens in [tokens] (never calling `double.tryParse` on identifiers like
    // `Infinity` or `NaN`; finite numeric literals are parsed directly from AST).
    double? resolveBreakpointToken(String name) => tokens.breakpointValue(name)?.toDouble();

    /// Conservatively returns `true` ONLY when predicates [rawA] and [rawB] are
    /// proven mutually exclusive (can never both hold simultaneously), parsed
    /// with `package:analyzer` so unary `!` vs `&&` / `||` precedence is exact.
    bool condsProvenDisjoint(String rawA, String rawB, {Set<String> normalizedLoopVars = const {}}) =>
        dartBoolExprsDisjoint(
          rawA,
          rawB,
          resolveThreshold: resolveBreakpointToken,
          knownStableVars: knownStableVars,
          knownWidthVars: knownWidthVars,
          knownFiniteWidthVars: knownFiniteWidthVars,
          normalizedLoopVars: normalizedLoopVars,
        );

    String? loopBinderOf(ForX f) {
      if (f.countExpr != null) return f.binder.isNotEmpty ? f.binder : null;
      if (f.count != null) return 'i';
      return f.binder.isNotEmpty ? f.binder : null;
    }

    String? keyBinderOf(ForX f) {
      if (f.countExpr != null) return f.binder.isNotEmpty ? f.binder : null;
      if (f.count != null) return 'i';
      return f.indexBinder ?? (f.binder.isNotEmpty ? f.binder : null);
    }

    bool isWidgetTypedList(TypedListX tl) => tl.elementType == 'Widget' || tl.elementType == 'TableRow';

    ListX rebuildListLike(ListX orig, List<X> items) =>
        orig is TypedListX ? TypedListX(orig.elementType, items) : ListX(items, flexOrder: orig.flexOrder);

    final identWordRx = RegExp(r'\b[A-Za-z_]\w*\b');
    void collectBodyWords(X x, Set<String> out, Set<X> seen) {
      if (!seen.add(x)) return;
      void addWords(String s) {
        for (final m in identWordRx.allMatches(s)) {
          out.add(m[0]!);
        }
      }

      switch (x) {
        case Lit l:
          addWords(l.code);
        case Param p:
          addWords(p.name);
        case Cond c:
          addWords(c.test);
          collectBodyWords(c.item, out, seen);
        case Named nm:
          collectBodyWords(nm.inner, out, seen);
        case ForX f:
          if (f.binder.isNotEmpty) out.add(f.binder);
          if (f.indexBinder case final ib?) out.add(ib);
          if (f.countExpr case final ce?) addWords(ce);
          if (f.data case final d?) collectBodyWords(d, out, seen);
          collectBodyWords(f.body, out, seen);
        case Fn f:
          addWords(f.params);
          collectBodyWords(f.body, out, seen);
        case Then t:
          collectBodyWords(t.target, out, seen);
          addWords(t.suffix);
        case Ref r:
          collectBodyWords(r.call ?? r.body, out, seen);
        case Sel s:
          collectBodyWords(s.flag, out, seen);
          collectBodyWords(s.on, out, seen);
          collectBodyWords(s.off, out, seen);
        case Call c:
          addWords(c.name);
          for (final a in c.pos) {
            collectBodyWords(a, out, seen);
          }
          for (final v in c.named.values) {
            collectBodyWords(v, out, seen);
          }
        case ListX l:
          for (final it in l.items) {
            collectBodyWords(it, out, seen);
          }
        case Pick p:
          for (final (_, v) in p.runs) {
            collectBodyWords(v, out, seen);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            collectBodyWords(v, out, seen);
          }
        default:
          break;
      }
    }

    final bracketIdxRx = RegExp(r'\[([A-Za-z_$][A-Za-z0-9_$]*)\]');

    X renameBinderInX(X root, String oldId, String newId) {
      final memo = Map<X, X>.identity();
      X visit(X x) {
        if (memo[x] case final cached?) return cached;
        memo[x] = x;
        final X out;
        switch (x) {
          case Lit l:
            if (l.k || !l.code.contains(oldId)) {
              out = l;
            } else {
              final nc = renameDartExpression(l.code, oldId, newId);
              out = nc == l.code ? l : Lit(nc, k: false, hostExpr: l.hostExpr);
            }
          case Param p:
            if (!p.name.contains(oldId)) {
              out = p;
            } else {
              final nn = renameDartExpression(p.name, oldId, newId);
              out = nn == p.name ? p : Param(nn);
            }
          case Cond c:
            final nt = !c.emitterOwned && c.test.contains(oldId) ? renameDartExpression(c.test, oldId, newId) : c.test;
            final ni = visit(c.item);
            final keepTags = (nt == c.test || (isValidDartExpr(c.test) && isValidDartExpr(nt)))
                ? c.disjointTags
                : const <(Object, int)>[];
            out = nt == c.test && identical(ni, c.item)
                ? c
                : c.withParts(nt, ni, disjointTags: keepTags, emitterOwned: c.emitterOwned);
          case Named nm:
            final ni = visit(nm.inner);
            out = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case ForX f:
            final nd = f.data == null ? null : visit(f.data!);
            final curB = loopBinderOf(f);
            final shadows = curB == oldId || f.indexBinder == oldId;
            final nc = f.countExpr != null && !shadows && f.countExpr!.contains(oldId)
                ? renameDartExpression(f.countExpr!, oldId, newId)
                : f.countExpr;
            final nb = shadows ? f.body : visit(f.body);
            if (identical(nd, f.data) && nc == f.countExpr && identical(nb, f.body)) {
              out = f;
            } else {
              out = f.countExpr != null
                  ? ForX.indexed(f.binder, nc!, nb)
                  : f.count != null
                  ? ForX.repeat(f.count, nb)
                  : ForX(f.binder, nd, nb, indexBinder: f.indexBinder);
            }
          case Fn f:
            final bound = {for (final m in identWordRx.allMatches(f.params)) m[0]!};
            if (bound.contains(oldId)) {
              out = f;
            } else {
              final nb = visit(f.body);
              out = identical(nb, f.body) ? f : Fn(f.params, nb);
            }
          case Then t:
            final nt = visit(t.target);
            final ns = t.suffix.contains(oldId) ? renameDartSuffix(t.suffix, oldId, newId) : t.suffix;
            out = identical(nt, t.target) && ns == t.suffix ? t : Then(nt, ns);
          case Ref r:
            if (r.call != null) {
              out = r;
            } else {
              final nb = visit(r.body);
              if (identical(nb, r.body)) {
                out = r;
              } else {
                final cloned = Ref(
                  nb,
                  hint: r.hint,
                  forced: r.forced,
                  name: r.name,
                  id: r.id,
                  extractable: r.extractable,
                  pinned: r.pinned,
                  paintBoundary: r.paintBoundary,
                );
                if (_refNode[r] case final rn?) _refNode[cloned] = rn;
                _refs.add(cloned);
                out = cloned;
              }
            }
          case Sel s:
            final nf = visit(s.flag);
            final non = visit(s.on);
            final noff = visit(s.off);
            out = identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
          case Call c:
            var diff = false;
            var nextName = c.name;
            if (c.hostCall && c.name.contains(oldId)) {
              nextName = nextName.replaceAllMapped(bracketIdxRx, (m) => m[1] == oldId ? '[$newId]' : m[0]!);
              if (nextName == oldId || nextName.startsWith('$oldId.') || nextName.startsWith('$oldId[')) {
                nextName = '$newId${nextName.substring(oldId.length)}';
              }
              if (nextName != c.name) diff = true;
            }
            final pos = <X>[];
            for (final a in c.pos) {
              final na = visit(a);
              if (!identical(na, a)) diff = true;
              pos.add(na);
            }
            final named = <String, X>{};
            for (final e in c.named.entries) {
              final X nv;
              if (c.name == 'StateOwner' && e.key == 'builder' && e.value is Fn) {
                final fn = e.value as Fn;
                final nb = visit(fn.body);
                nv = identical(nb, fn.body) ? fn : Fn(fn.params, nb);
              } else {
                nv = visit(e.value);
              }
              if (!identical(nv, e.value)) diff = true;
              named[e.key] = nv;
            }
            if (!diff) {
              out = c;
            } else {
              final nc = Call(nextName, pos: pos, named: named, ctorConst: c.ctorConst, hostCall: c.hostCall)
                ..why = c.why
                ..sourceNode = c.sourceNode;
              if (generatedKeyBase[c] case final b?) {
                generatedKeyBase[nc] = b;
                generatedKeyBinders[nc] = [
                  for (final binder in generatedKeyBinders[c] ?? const <String>[]) binder == oldId ? newId : binder,
                ];
              }
              out = nc;
            }
          case MapX m:
            var diff = false;
            final items = <X>[];
            for (final it in m.items) {
              final ni = visit(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? MapX(m.keys, items) : m;
          case TypedListX tl:
            var diff = false;
            final items = <X>[];
            for (final it in tl.items) {
              final ni = visit(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? TypedListX(tl.elementType, items) : tl;
          case ListX l:
            var diff = false;
            final items = <X>[];
            for (final it in l.items) {
              final ni = visit(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? ListX(items, flexOrder: l.flexOrder) : l;
          case Pick p:
            var diff = false;
            final runs = <(int, X)>[];
            for (final (bp, v) in p.runs) {
              final nv = visit(v);
              if (!identical(nv, v)) diff = true;
              runs.add((bp, nv));
            }
            out = diff ? Pick(runs, p.tokens) : p;
          case RecordX r:
            var diff = false;
            final fields = <(String, X)>[];
            for (final (k, v) in r.fields) {
              final nv = visit(v);
              if (!identical(nv, v)) diff = true;
              fields.add((k, nv));
            }
            out = diff ? RecordX(fields) : r;
          default:
            out = x;
        }
        return memo[x] = out;
      }

      return visit(root);
    }

    ForX alphaRenameShadowingForX(ForX f, List<String> activeBinders, {bool needOrdinal = false}) {
      var cur = f;
      final lb = loopBinderOf(cur);
      if (lb != null && activeBinders.contains(lb)) {
        final avoid = <String>{...activeBinders, _skClassName, 'i'};
        if (cur.indexBinder case final ib?) avoid.add(ib);
        if (cur.countExpr case final ce?) {
          for (final m in identWordRx.allMatches(ce)) {
            avoid.add(m[0]!);
          }
        }
        if (cur.data case final d?) collectBodyWords(d, avoid, Set<X>.identity());
        collectBodyWords(cur.body, avoid, Set<X>.identity());
        var suffix = 1;
        while (avoid.contains('$lb$suffix')) {
          suffix++;
        }
        final fresh = '$lb$suffix';
        final nextCount = cur.countExpr != null ? renameDartExpression(cur.countExpr!, lb, fresh) : null;
        final renamedBody = renameBinderInX(cur.body, lb, fresh);
        cur = nextCount != null
            ? ForX.indexed(fresh, nextCount, renamedBody)
            : cur.count != null
            ? ForX.indexed(fresh, '${cur.count!}', renamedBody)
            : ForX(fresh, cur.data, renamedBody, indexBinder: cur.indexBinder);
      }
      // Data-backed loops can contain duplicate element values (e.g. `const [7, 7]`
      // or equal records), so key stateful iterations by a fresh ordinal index
      // via `.indexed` while keeping the value binder intact for the body!
      if (cur.data != null && (needOrdinal || cur.indexBinder != null)) {
        final curIdx = cur.indexBinder;
        final badIdx =
            curIdx == null ||
            curIdx == cur.binder ||
            activeBinders.contains(curIdx) ||
            curIdx == _skClassName ||
            curIdx.startsWith('_');
        if (badIdx) {
          final avoid = <String>{
            ...activeBinders,
            cur.binder,
            _skClassName,
            'i',
            'context',
            'width',
            'box',
            'styles',
            'tokens',
          };
          collectBodyWords(cur.data!, avoid, Set<X>.identity());
          collectBodyWords(cur.body, avoid, Set<X>.identity());
          var freshIdx = 'idx';
          if (avoid.contains(freshIdx)) {
            var n = 1;
            while (avoid.contains('idx$n')) {
              n++;
            }
            freshIdx = 'idx$n';
          }
          final nextBody = curIdx != null && curIdx != cur.binder
              ? renameBinderInX(cur.body, curIdx, freshIdx)
              : cur.body;
          cur = ForX(cur.binder, cur.data, nextBody, indexBinder: freshIdx);
        }
      }
      return cur;
    }

    void collectTopLevelKeyBases(X x, Set<int> out, Set<X> seen) {
      if (!seen.add(x)) return;
      switch (x) {
        case Cond c:
          collectTopLevelKeyBases(c.item, out, seen);
        case Pick p:
          for (final (_, v) in p.runs) {
            collectTopLevelKeyBases(v, out, seen);
          }
        case Sel s:
          collectTopLevelKeyBases(s.on, out, seen);
          collectTopLevelKeyBases(s.off, out, seen);
        case ForX f:
          collectTopLevelKeyBases(f.body, out, seen);
        case Named nm:
          collectTopLevelKeyBases(nm.inner, out, seen);
        case ListX lx:
          for (final it in lx.items) {
            collectTopLevelKeyBases(it, out, seen);
          }
        case Ref r:
          collectTopLevelKeyBases(r.call ?? r.body, out, seen);
        case Call c:
          if (c.named['key'] case final Call k) {
            if (generatedKeyBase[k] case final b?) out.add(b);
          }
        default:
          break;
      }
    }

    X rebaseTopLevelKeys(X root, Map<int, int> remap) {
      if (remap.isEmpty) return root;
      final memo = Map<X, X>.identity();
      X visit(X x) {
        if (memo[x] case final cached?) return cached;
        memo[x] = x;
        final X out;
        switch (x) {
          case Cond c:
            final ni = visit(c.item);
            out = identical(ni, c.item) ? c : c.withItem(ni);
          case Pick p:
            var diff = false;
            final runs = <(int, X)>[];
            for (final (bp, v) in p.runs) {
              final nv = visit(v);
              if (!identical(nv, v)) diff = true;
              runs.add((bp, nv));
            }
            out = diff ? Pick(runs, p.tokens) : p;
          case Sel s:
            final non = visit(s.on);
            final noff = visit(s.off);
            out = identical(non, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, s.flag, non, noff, renames: s.renames, otherOn: s.otherOn);
          case ForX f:
            final nb = visit(f.body);
            out = identical(nb, f.body) ? f : f.withParts(f.data, nb);
          case Named nm:
            final ni = visit(nm.inner);
            out = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case ListX lx:
            var diff = false;
            final items = <X>[];
            for (final it in lx.items) {
              final ni = visit(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? rebuildListLike(lx, items) : lx;
          case Ref r:
            if (r.call != null) {
              out = r;
            } else {
              final nb = visit(r.body);
              if (identical(nb, r.body)) {
                out = r;
              } else {
                // Clone shared Ref cleanly rather than mutating r.body in place.
                final cloned = Ref(
                  nb,
                  hint: r.hint,
                  forced: r.forced,
                  name: r.name,
                  id: r.id,
                  extractable: r.extractable,
                  pinned: r.pinned,
                  paintBoundary: r.paintBoundary,
                );
                if (_refNode[r] case final rn?) _refNode[cloned] = rn;
                _refs.add(cloned);
                out = cloned;
              }
            }
          case Call c:
            if (c.named['key'] case final Call k) {
              final b = generatedKeyBase[k];
              final nb = b == null ? null : remap[b];
              if (nb != null) {
                final nk = makeKeyCall(nb, generatedKeyBinders[k] ?? const <String>[]);
                out =
                    Call(
                        c.name,
                        pos: c.pos,
                        named: {...c.named, 'key': nk},
                        ctorConst: c.ctorConst,
                        hostCall: c.hostCall,
                      )
                      ..why = c.why
                      ..sourceNode = c.sourceNode;
              } else {
                out = c;
              }
            } else {
              out = c;
            }
          default:
            out = x;
        }
        return memo[x] = out;
      }

      return visit(root);
    }

    /// Extracts the enclosing counted-loop signature, structural disjointness
    /// provenance tags, and lexically depth-normalized `Cond` guards for a
    /// sibling item. Two siblings are mutually exclusive iff:
    /// 1) They share a counted-loop signature and carry distinct arms of the
    ///    same structural `disjointTags` group constructed by `_mergeList`, OR
    /// 2) Their outer `Cond` guards (at loop depth 0) are proven disjoint, OR
    /// 3) They share the exact same counted-loop path/binders/counts (`loopSig`)
    ///    and their depth-normalized combined guards (with each loop-bound
    ///    binder alpha-tagged by its exact binding depth so outer host vars and
    ///    inner loop counters never alias!) are proven disjoint.
    ({
      String outerCond,
      String loopSig,
      String innerCond,
      bool untaggedSafe,
      Set<String> normLoopVars,
      List<(Object, int)> tags,
    })
    extractSiblingGuard(X item) {
      final outerConds = <String>[];
      final loops = <String>[];
      final boundDepth = <String, int>{};
      final normLoopVars = <String>{};
      final innerConds = <String>[];
      final tags = <(Object, int)>[];
      var untaggedSafe = true;
      X cur = item;
      while (true) {
        if (cur case final Cond c) {
          if (c.disjointTags.isNotEmpty) tags.addAll(c.disjointTags);
          var normTest = c.test;
          if (normTest.contains('__h2f_loop_')) {
            untaggedSafe = false;
          } else if (boundDepth.isNotEmpty) {
            for (final entry in boundDepth.entries) {
              if (normTest.contains(entry.key)) {
                final placeholder = '__h2f_loop_${entry.value}__';
                final renamed = renameDartExpression(normTest, entry.key, placeholder);
                if (renamed != normTest) {
                  normTest = renamed;
                  normLoopVars.add(placeholder);
                }
              }
            }
          }
          if (loops.isEmpty) {
            outerConds.add(normTest);
          } else {
            innerConds.add(normTest);
          }
          cur = c.item;
        } else if (cur case final Named nm) {
          cur = nm.inner;
        } else if (cur case final ForX f when f.countExpr != null || f.count != null) {
          final b = loopBinderOf(f);
          if (b == null) break;
          if (b.startsWith('__h2f_loop_')) untaggedSafe = false;
          final depth = loops.length;
          loops.add('$b:${f.countExpr ?? f.count}');
          boundDepth[b] = depth;
          cur = f.body;
        } else {
          break;
        }
      }
      String joinAnd(List<String> parts) {
        if (parts.isEmpty) return '';
        if (parts.length == 1) return parts.single;
        return parts.map((p) => '($p)').join(' && ');
      }

      return (
        outerCond: joinAnd(outerConds),
        loopSig: loops.join('|'),
        innerCond: joinAnd(innerConds),
        untaggedSafe: untaggedSafe,
        normLoopVars: normLoopVars,
        tags: tags,
      );
    }

    bool siblingGuardsDisjoint(
      ({
        String outerCond,
        String loopSig,
        String innerCond,
        bool untaggedSafe,
        Set<String> normLoopVars,
        List<(Object, int)> tags,
      })
      a,
      ({
        String outerCond,
        String loopSig,
        String innerCond,
        bool untaggedSafe,
        Set<String> normLoopVars,
        List<(Object, int)> tags,
      })
      b,
    ) {
      if (a.loopSig == b.loopSig && a.tags.isNotEmpty && b.tags.isNotEmpty) {
        for (final ta in a.tags) {
          for (final tb in b.tags) {
            if (identical(ta.$1, tb.$1) && ta.$2 != tb.$2) return true;
          }
        }
      }
      if (!a.untaggedSafe || !b.untaggedSafe) return false;
      if (a.outerCond.isNotEmpty && b.outerCond.isNotEmpty && condsProvenDisjoint(a.outerCond, b.outerCond)) {
        return true;
      }
      if (a.loopSig.isNotEmpty && a.loopSig == b.loopSig) {
        final fullA = a.outerCond.isEmpty
            ? a.innerCond
            : (a.innerCond.isEmpty ? a.outerCond : '(${a.outerCond}) && (${a.innerCond})');
        final fullB = b.outerCond.isEmpty
            ? b.innerCond
            : (b.innerCond.isEmpty ? b.outerCond : '(${b.outerCond}) && (${b.innerCond})');
        if (fullA.isNotEmpty &&
            fullB.isNotEmpty &&
            condsProvenDisjoint(fullA, fullB, normalizedLoopVars: {...a.normLoopVars, ...b.normLoopVars})) {
          return true;
        }
      }
      return false;
    }

    ListX deduplicateSiblingKeys(ListX l) {
      if (l is MapX || (l is TypedListX && !isWidgetTypedList(l)) || l.items.length < 2) return l;
      final usedGuardsForBase =
          <
            int,
            List<
              ({
                String outerCond,
                String loopSig,
                String innerCond,
                bool untaggedSafe,
                Set<String> normLoopVars,
                List<(Object, int)> tags,
              })
            >
          >{};
      var changed = false;
      final out = <X>[];
      for (final item in l.items) {
        final bases = <int>{};
        collectTopLevelKeyBases(item, bases, Set<X>.identity());
        if (bases.isEmpty) {
          out.add(item);
          continue;
        }
        final guard = extractSiblingGuard(item);
        final remap = <int, int>{};
        for (final b in bases) {
          final prevGuards = usedGuardsForBase[b];
          if (prevGuards != null && !prevGuards.every((pg) => siblingGuardsDisjoint(pg, guard))) {
            remap[b] = allocFreshId();
          }
        }
        final nextItem = remap.isEmpty ? item : rebaseTopLevelKeys(item, remap);
        if (!identical(nextItem, item)) changed = true;
        for (final b in bases) {
          final eff = remap[b] ?? b;
          usedGuardsForBase
              .putIfAbsent(
                eff,
                () =>
                    <
                      ({
                        String outerCond,
                        String loopSig,
                        String innerCond,
                        bool untaggedSafe,
                        Set<String> normLoopVars,
                        List<(Object, int)> tags,
                      })
                    >[],
              )
              .add(guard);
        }
        out.add(nextItem);
      }
      return changed ? rebuildListLike(l, out) : l;
    }

    bool hasTopLevelCond(X x) => switch (x) {
      Cond _ => true,
      ForX f => hasTopLevelCond(f.body),
      Named nm => hasTopLevelCond(nm.inner),
      _ => false,
    };

    final stateMemo = Map<X, bool>.identity();
    bool hasPersistentState(X x) {
      if (stateMemo[x] case final cached?) return cached;
      // Guard cycles defensively.
      stateMemo[x] = false;
      final res = switch (x) {
        Sel s => hasPersistentState(s.on) || hasPersistentState(s.off),
        Ref r => (_refNode[r]?.tag == 'details') || hasPersistentState(r.call ?? r.body),
        Call c =>
          _persistentStatefulWidgets.contains(c.name) ||
              (c.name == 'StateOwner' && c.named['localToggle'] != null) ||
              c.pos.any(hasPersistentState) ||
              c.named.values.any(hasPersistentState),
        ListX l => l.items.any(hasPersistentState),
        Pick p => p.runs.any((r) => hasPersistentState(r.$2)),
        Cond c => hasPersistentState(c.item),
        Named nm => hasPersistentState(nm.inner),
        ForX f => hasPersistentState(f.body),
        Fn f => hasPersistentState(f.body),
        Then t => hasPersistentState(t.target),
        RecordX r => r.fields.any((e) => hasPersistentState(e.$2)),
        _ => false,
      };
      return stateMemo[x] = res;
    }

    void collectSourceIds(X x, Set<String> out, Set<X> seen) {
      if (!seen.add(x)) return;
      switch (x) {
        case Ref r:
          if (r.id.isNotEmpty) {
            out.add(r.id);
          } else if (_refNode[r]?.id case final nid? when nid.isNotEmpty) {
            out.add(nid);
          } else {
            collectSourceIds(r.call ?? r.body, out, seen);
          }
        case Sel s:
          collectSourceIds(s.on, out, seen);
          collectSourceIds(s.off, out, seen);
        case Call c:
          if (c.sourceNode case final Node sn when sn.id != null && sn.id!.isNotEmpty) {
            out.add(sn.id!);
          }
          for (final p in c.pos) {
            collectSourceIds(p, out, seen);
          }
          for (final v in c.named.values) {
            collectSourceIds(v, out, seen);
          }
        case ListX l:
          for (final it in l.items) {
            collectSourceIds(it, out, seen);
          }
        case Pick p:
          for (final (_, v) in p.runs) {
            collectSourceIds(v, out, seen);
          }
        case Cond c:
          collectSourceIds(c.item, out, seen);
        case Named nm:
          collectSourceIds(nm.inner, out, seen);
        case ForX f:
          collectSourceIds(f.body, out, seen);
        case Fn f:
          collectSourceIds(f.body, out, seen);
        case Then t:
          collectSourceIds(t.target, out, seen);
        default:
          break;
      }
    }

    String? stableNodeId(X x) {
      X? cur = x;
      final visited = Set<X>.identity();
      while (cur != null && visited.add(cur)) {
        switch (cur) {
          case Cond c:
            cur = c.item;
          case Named nm:
            cur = nm.inner;
          case ForX f:
            final b = stableNodeId(f.body);
            if (b == null) return null;
            final binder = loopBinderOf(f) ?? '';
            return 'for($binder|$b)';
          case ListX l:
            final ids = <String>[];
            for (final it in l.items) {
              final id = stableNodeId(it);
              if (id != null) ids.add(id);
            }
            return ids.isEmpty ? null : 'list(${ids.join(',')})';
          case Pick p:
            String? shared;
            for (final (_, v) in p.runs) {
              if (!hasPersistentState(v)) continue;
              final id = stableNodeId(v);
              if (id == null) return null;
              if (shared == null) {
                shared = id;
              } else if (shared != id) {
                return null;
              }
            }
            return shared;
          case Sel s:
            final onState = hasPersistentState(s.on);
            final offState = hasPersistentState(s.off);
            if (onState && offState) {
              final idOn = stableNodeId(s.on);
              final idOff = stableNodeId(s.off);
              return (idOn != null && idOn == idOff) ? idOn : null;
            }
            return onState ? stableNodeId(s.on) : (offState ? stableNodeId(s.off) : null);
          case Ref r:
            if (r.id.isNotEmpty) return r.id;
            if (_refNode[r]?.id case final nid? when nid.isNotEmpty) return nid;
            cur = r.call ?? r.body;
          case Call c:
            if (c.sourceNode case final Node sn when sn.id != null && sn.id!.isNotEmpty) return sn.id;
            if (!c.named.containsKey('children') && c.named['child'] != null) {
              cur = c.named['child'];
            } else {
              final ids = _outerIds(c).toList()..sort();
              if (ids.isNotEmpty) return ids.join('|');
              final srcIds = <String>{};
              collectSourceIds(c, srcIds, Set<X>.identity());
              if (srcIds.isEmpty) return null;
              final sorted = srcIds.toList()..sort();
              return sorted.join('|');
            }
          default:
            return null;
        }
      }
      return null;
    }

    bool isWrappedParentData(X x) {
      var cur = x;
      while (cur is Ref || cur is Named) {
        cur = cur is Ref ? (cur.call ?? cur.body) : (cur as Named).inner;
      }
      return _isParentDataWidget(cur) || (cur is Call && cur.name == 'TableRow');
    }

    X attachBoundaryKey(X w, int baseId, List<String> binders) {
      switch (w) {
        case Cond c:
          return c.withItem(attachBoundaryKey(c.item, baseId, binders));
        case Pick p:
          return Pick([
            for (final (bp, v) in p.runs) (bp, hasPersistentState(v) ? attachBoundaryKey(v, baseId, binders) : v),
          ], p.tokens);
        case Sel s:
          return Sel(
            s.attr,
            s.flag,
            hasPersistentState(s.on) ? attachBoundaryKey(s.on, baseId, binders) : s.on,
            hasPersistentState(s.off) ? attachBoundaryKey(s.off, baseId, binders) : s.off,
            renames: s.renames,
            otherOn: s.otherOn,
          );
        case ForX f:
          final rf = alphaRenameShadowingForX(f, binders, needOrdinal: true);
          final keyBinder = keyBinderOf(rf);
          if (keyBinder == null) return rf;
          final nextBinders = [...binders, keyBinder];
          final nb = attachBoundaryKey(rf.body, baseId, nextBinders);
          if (rf.data != null &&
              f.indexBinder == null &&
              rf.indexBinder != null &&
              !subtreeUsesAnyBinder(nb, {rf.indexBinder!})) {
            return ForX(rf.binder, rf.data, nb);
          }
          return rf.withParts(rf.data, nb);
        case ListX l:
          final usedIds = <int>{};
          return rebuildListLike(l, [
            for (final it in l.items)
              if (!hasPersistentState(it))
                it
              else
                () {
                  var id = keyIdFor(stableNodeId(it));
                  if (!usedIds.add(id)) id = allocFreshId();
                  return attachBoundaryKey(it, id, binders);
                }(),
          ]);
        case Named nm:
          return Named(nm.name, attachBoundaryKey(nm.inner, baseId, binders));
        case Call c:
          if (c.named['key'] case final Call existingKey) {
            if (generatedKeyBase[existingKey] case final existingBase?) {
              final existingBinders = generatedKeyBinders[existingKey] ?? const <String>[];
              final missing = [
                for (final b in binders)
                  if (!existingBinders.contains(b)) b,
              ];
              if (missing.isEmpty) return c;
              final composed = makeKeyCall(existingBase, [...missing, ...existingBinders]);
              return Call(
                  c.name,
                  pos: c.pos,
                  named: {...c.named, 'key': composed},
                  ctorConst: c.ctorConst,
                  hostCall: c.hostCall,
                )
                ..why = c.why
                ..sourceNode = c.sourceNode;
            }
            // Preserve existing author/host/Wave-3 keys untouched.
            return c;
          }
          if (c.named.containsKey('key')) return c;
          final keyExpr = makeKeyCall(baseId, binders);
          if (keyableDirectWidgets.contains(c.name)) {
            return Call(
                c.name,
                pos: c.pos,
                named: {'key': keyExpr, ...c.named},
                ctorConst: c.ctorConst,
                hostCall: c.hostCall,
              )
              ..why = c.why
              ..sourceNode = c.sourceNode;
          }
          if (_isParentDataWidget(c)) return c;
          return Call('KeyedSubtree', named: {'key': keyExpr, 'child': c}, ctorConst: true);
        case Ref r:
          if (r.call == null && isWrappedParentData(r)) {
            r.body = attachBoundaryKey(r.body, baseId, binders);
            if (binders.isNotEmpty && subtreeUsesAnyBinder(r.body, binders.toSet())) {
              r.extractable = false;
              r.forced = false;
            }
            return r;
          }
          return Call('KeyedSubtree', named: {'key': makeKeyCall(baseId, binders), 'child': r}, ctorConst: true);
        default:
          return Call('KeyedSubtree', named: {'key': makeKeyCall(baseId, binders), 'child': w}, ctorConst: true);
      }
    }

    final visitedByBinders = Map<X, Map<String, X>>.identity();
    final refOrigBody = Map<Ref, X>.identity();
    final refFirstBinder = Map<Ref, String>.identity();
    X walk(X x, {List<String> directBinders = const [], List<String> enclosingBinders = const []}) {
      final binderKey = directBinders.isEmpty && enclosingBinders.isEmpty
          ? ''
          : '${directBinders.join('\x00')}\x01${enclosingBinders.join('\x00')}';
      if (x is! Ref) {
        final byB = visitedByBinders.putIfAbsent(x, () => <String, X>{});
        if (byB[binderKey] case final cached?) return cached;
        // Cycle guard before recursing.
        byB[binderKey] = x;
      }
      late final X result;
      switch (x) {
        case Sel s:
          final nf = walk(s.flag, enclosingBinders: enclosingBinders);
          var non = walk(s.on, directBinders: directBinders, enclosingBinders: enclosingBinders);
          var noff = walk(s.off, directBinders: directBinders, enclosingBinders: enclosingBinders);
          if (!onlyUpgradeExistingSk && s.renames.isEmpty && hasPersistentState(non) && hasPersistentState(noff)) {
            final idOn = stableNodeId(non);
            final idOff = stableNodeId(noff);
            if (idOn == null || idOff == null || idOn != idOff) {
              final kidOn = keyIdFor(idOn);
              var kidOff = keyIdFor(idOff);
              if (kidOff == kidOn) kidOff = allocFreshId();
              non = attachBoundaryKey(non, kidOn, directBinders);
              noff = attachBoundaryKey(noff, kidOff, directBinders);
            }
          }
          result = identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
              ? s
              : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
        case Ref r:
          if (r.call != null) return r;
          final byB = visitedByBinders.putIfAbsent(r, () => <String, X>{});
          if (byB[binderKey] case final cached?) return cached;
          final origBody = refOrigBody.putIfAbsent(r, () => r.body);
          final allScopeBinders = directBinders.isEmpty && enclosingBinders.isEmpty
              ? const <String>{}
              : {...directBinders, ...enclosingBinders};
          if (!refFirstBinder.containsKey(r)) {
            refFirstBinder[r] = binderKey;
            byB[binderKey] = r;
            r.body = walk(origBody, directBinders: directBinders, enclosingBinders: enclosingBinders);
            if (allScopeBinders.isNotEmpty && subtreeUsesAnyBinder(r.body, allScopeBinders)) {
              r.extractable = false;
              r.forced = false;
            }
            return r;
          }
          // Shared `Ref` visited under a different binder context:
          // clone cleanly rather than mutating the original `Ref` in place.
          final clonedBody = walk(origBody, directBinders: directBinders, enclosingBinders: enclosingBinders);
          final usesBinder = allScopeBinders.isNotEmpty && subtreeUsesAnyBinder(clonedBody, allScopeBinders);
          final cloned = Ref(
            clonedBody,
            hint: r.hint,
            forced: usesBinder ? false : r.forced,
            name: r.name,
            id: r.id,
            extractable: usesBinder ? false : r.extractable,
            pinned: r.pinned,
            paintBoundary: r.paintBoundary,
          );
          if (_refNode[r] case final rn?) _refNode[cloned] = rn;
          _refs.add(cloned);
          byB[binderKey] = cloned;
          return cloned;
        case Call c:
          var diff = false;
          final pos = <X>[];
          for (final p in c.pos) {
            final np = walk(p, enclosingBinders: enclosingBinders);
            if (!identical(np, p)) diff = true;
            pos.add(np);
          }
          final named = <String, X>{};
          for (final e in c.named.entries) {
            if (e.key == 'key' && e.value is Call && enclosingBinders.isNotEmpty) {
              final existingKey = e.value as Call;
              if (generatedKeyBase[existingKey] case final existingBase?) {
                final existingBinders = generatedKeyBinders[existingKey] ?? const <String>[];
                final missing = [
                  for (final b in enclosingBinders)
                    if (!existingBinders.contains(b)) b,
                ];
                if (missing.isNotEmpty) {
                  named['key'] = makeKeyCall(existingBase, [...missing, ...existingBinders]);
                  diff = true;
                  continue;
                }
              }
            }
            var nv = walk(e.value, enclosingBinders: enclosingBinders);
            if (!onlyUpgradeExistingSk &&
                e.key == 'children' &&
                multiChildWidgets.contains(c.name) &&
                nv is ListX &&
                nv is! MapX &&
                (nv is! TypedListX || isWidgetTypedList(nv)) &&
                nv.items.length >= 2) {
              final kids = nv.items;
              var sawDynamic = false;
              var needsKeys = false;
              for (final item in kids) {
                final isDyn = item is Cond || item is Pick || item is Sel || (item is ForX && hasTopLevelCond(item));
                final isState = hasPersistentState(item);
                if (isDyn) sawDynamic = true;
                if (sawDynamic && isState) {
                  needsKeys = true;
                  break;
                }
              }
              if (needsKeys) {
                final usedGuardsForId =
                    <
                      int,
                      List<
                        ({
                          String outerCond,
                          String loopSig,
                          String innerCond,
                          bool untaggedSafe,
                          Set<String> normLoopVars,
                          List<(Object, int)> tags,
                        })
                      >
                    >{};
                final keyedKids = <X>[];
                for (final item in kids) {
                  if (!hasPersistentState(item)) {
                    keyedKids.add(item);
                    continue;
                  }
                  final guard = extractSiblingGuard(item);
                  var kid = keyIdFor(stableNodeId(item));
                  final prevGuards = usedGuardsForId[kid];
                  if (prevGuards != null && !prevGuards.every((pg) => siblingGuardsDisjoint(pg, guard))) {
                    kid = allocFreshId();
                  }
                  usedGuardsForId
                      .putIfAbsent(
                        kid,
                        () =>
                            <
                              ({
                                String outerCond,
                                String loopSig,
                                String innerCond,
                                bool untaggedSafe,
                                Set<String> normLoopVars,
                                List<(Object, int)> tags,
                              })
                            >[],
                      )
                      .add(guard);
                  keyedKids.add(attachBoundaryKey(item, kid, const []));
                }
                nv = deduplicateSiblingKeys(rebuildListLike(nv, keyedKids));
              } else {
                nv = deduplicateSiblingKeys(nv);
              }
            }
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          result = diff ? c.rebuild(pos: pos, named: named) : c;
        case Pick p:
          var diff = false;
          final runs = <(int, X)>[];
          for (final (bp, v) in p.runs) {
            final nv = walk(v, directBinders: directBinders, enclosingBinders: enclosingBinders);
            if (!identical(nv, v)) diff = true;
            runs.add((bp, nv));
          }
          var statefulCount = 0;
          final distinctIds = <String>{};
          var anyNullId = false;
          if (!onlyUpgradeExistingSk) {
            for (final (_, v) in runs) {
              if (!hasPersistentState(v)) continue;
              statefulCount++;
              final nid = stableNodeId(v);
              if (nid == null) {
                anyNullId = true;
              } else {
                distinctIds.add(nid);
              }
            }
          }
          if (!onlyUpgradeExistingSk && statefulCount >= 2 && (anyNullId || distinctIds.length >= 2)) {
            final keyedRuns = <(int, X)>[];
            for (final (bp, v) in runs) {
              if (!hasPersistentState(v)) {
                keyedRuns.add((bp, v));
                continue;
              }
              final kid = keyIdFor(stableNodeId(v));
              keyedRuns.add((bp, attachBoundaryKey(v, kid, directBinders)));
            }
            result = Pick(keyedRuns, p.tokens);
          } else {
            result = diff ? Pick(runs, p.tokens) : p;
          }
        case Cond c:
          final ni = walk(c.item, directBinders: directBinders, enclosingBinders: enclosingBinders);
          result = identical(ni, c.item) ? c : c.withItem(ni);
        case Named nm:
          final ni = walk(nm.inner, directBinders: directBinders, enclosingBinders: enclosingBinders);
          result = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final bound = {for (final m in identWordRx.allMatches(f.params)) m[0]!};
          final nextEnclosing = bound.isEmpty
              ? enclosingBinders
              : [
                  for (final b in enclosingBinders)
                    if (!bound.contains(b)) b,
                ];
          final nb = walk(f.body, enclosingBinders: nextEnclosing);
          result = identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target, enclosingBinders: enclosingBinders);
          result = identical(nt, t.target) ? t : Then(nt, t.suffix);
        case ForX f:
          final nd = f.data == null ? null : walk(f.data!, enclosingBinders: enclosingBinders);
          final bodyHasSk = hasEmitterSk(f.body);
          final needOrd = f.data != null && ((!onlyUpgradeExistingSk && hasPersistentState(f.body)) || bodyHasSk);
          final scopeBinders = bodyHasSk ? enclosingBinders : directBinders;
          final rf = alphaRenameShadowingForX(f, scopeBinders, needOrdinal: needOrd);
          final kb = keyBinderOf(rf);
          final nextDirect = kb != null ? [...directBinders, kb] : directBinders;
          final nextEnclosing = kb != null ? [...enclosingBinders, kb] : enclosingBinders;
          final nb = walk(rf.body, directBinders: nextDirect, enclosingBinders: nextEnclosing);
          final dropUnusedIdx =
              rf.data != null &&
              f.indexBinder == null &&
              rf.indexBinder != null &&
              !subtreeUsesAnyBinder(nb, {rf.indexBinder!});
          result = identical(rf, f) && identical(nd, f.data) && identical(nb, f.body) && !dropUnusedIdx
              ? f
              : (dropUnusedIdx ? ForX(rf.binder, nd, nb) : rf.withParts(nd, nb));
        case MapX m:
          var diff = false;
          final items = <X>[];
          for (final it in m.items) {
            final ni = walk(it, enclosingBinders: enclosingBinders);
            if (!identical(ni, it)) diff = true;
            items.add(ni);
          }
          result = diff ? MapX(m.keys, items) : m;
        case TypedListX tl:
          final isWidgetList = isWidgetTypedList(tl);
          var diff = false;
          final items = <X>[];
          for (final it in tl.items) {
            final ni = isWidgetList
                ? walk(it, directBinders: directBinders, enclosingBinders: enclosingBinders)
                : walk(it, enclosingBinders: enclosingBinders);
            if (!identical(ni, it)) diff = true;
            items.add(ni);
          }
          final nextTyped = diff ? TypedListX(tl.elementType, items) : tl;
          result = isWidgetList ? deduplicateSiblingKeys(nextTyped) : nextTyped;
        case ListX l:
          var diff = false;
          final items = <X>[];
          for (final it in l.items) {
            final ni = walk(it, directBinders: directBinders, enclosingBinders: enclosingBinders);
            if (!identical(ni, it)) diff = true;
            items.add(ni);
          }
          final nextList = diff ? ListX(items, flexOrder: l.flexOrder) : l;
          result = deduplicateSiblingKeys(nextList);
        case RecordX r:
          var diff = false;
          final fields = <(String, X)>[];
          for (final (k, v) in r.fields) {
            final nv = walk(v, enclosingBinders: enclosingBinders);
            if (!identical(nv, v)) diff = true;
            fields.add((k, nv));
          }
          result = diff ? RecordX(fields) : r;
        default:
          result = x;
      }
      visitedByBinders[x]![binderKey] = result;
      return result;
    }

    _tree = walk(_tree!);
    _nextSkId = nextKeyId;
  }

  /// Runs [_inlineTrivialSingleUseDefs] and [_pruneDegenerateSelsAndDeadLocalStates]
  /// on a synthetic `(root, defs)` setup and returns the rendered declarations
  /// (used by unit tests to verify nullable-ternary and non-null `!` invariants).
  ({String root, Map<String, String> defs}) _inlineAndPruneDefsForTestImpl({
    required X root,
    required List<
      ({
        String name,
        List<(String, String)> params,
        Map<String, List<(String, String, String)>> recordFields,
        X body,
        Map<X, X> subst,
      })
    >
    defs,
  }) {
    final prevTree = _tree;
    final prevDefs = List<_Def>.of(_defs);
    _tree = root;
    _defs
      ..clear()
      ..addAll([
        for (final d in defs)
          _Def(
            d.name,
            d.params,
            d.body,
            Map<X, X>.identity()..addAll(d.subst),
            Set<X>.identity(),
            recordFields: d.recordFields,
          ),
      ]);
    try {
      if (!options.keys && !options.referenceOnly) {
        _inlineTrivialSingleUseDefs();
      }
      _pruneDegenerateSelsAndDeadLocalStates();
      return (root: _tree!.render(false), defs: {for (final d in _defs) d.name: _renderDef(d)});
    } finally {
      _tree = prevTree;
      _defs
        ..clear()
        ..addAll(prevDefs);
    }
  }

  /// Runs [_keyDynamicStatefulBoundaries] on an arbitrary synthetic widget AST
  /// (used by unit tests to exercise direct `Pick`/`Sel`/`ForX` boundaries).
  X _keyDynamicStatefulBoundariesForTestImpl(
    X root, {
    Set<String> knownStableVars = const {},
    Set<String> knownWidthVars = const {},
    Set<String> knownFiniteWidthVars = const {},
    bool onlyUpgradeExistingSk = false,
  }) {
    final prev = _tree;
    final prevSk = _skClassName;
    final prevHostIds = Set<String>.from(_hostPageIds);
    _tree = root;
    _skClassName = '_Sk';
    _hostPageIds.clear();
    try {
      _keyDynamicStatefulBoundaries(
        onlyUpgradeExistingSk: onlyUpgradeExistingSk,
        knownStableVars: knownStableVars,
        knownWidthVars: knownWidthVars,
        knownFiniteWidthVars: knownFiniteWidthVars,
      );
      return _tree!;
    } finally {
      _tree = prev;
      _skClassName = prevSk;
      _hostPageIds
        ..clear()
        ..addAll(prevHostIds);
    }
  }

  /// Runs [_lowerLocalStatefulWidgets] on an arbitrary synthetic widget AST
  /// (used by unit tests to give it trees no page has).
  X _lowerLocalStatesForTestImpl(X root) {
    final prev = _tree, prevStates = _usesStates;
    _tree = root;
    _usesStates = true;
    try {
      _lowerLocalStatefulWidgets();
      return _tree!;
    } finally {
      _tree = prev;
      _usesStates = prevStates;
    }
  }

  /// Exercises `_mergeAll` / `_mergeList` directly on synthetic `flexOrder`
  /// lists (used by unit tests to verify structural `disjointTags` provenance
  /// in band and variant fallback modes).
  ListX _mergeFlexOrderListsForTestImpl(List<ListX> lists, {bool state = true}) {
    final prevBands = _bandStarts;
    final prevBase = _baseBand;
    final prevVars = _variants;
    final prevCaches = _bandCaches;
    _bandStarts = state ? const [0] : const [0, 501];
    _baseBand = 0;
    _variants = state ? _Variants([_Group('a:hover', anim: false)]) : null;
    _bandCaches ??= _LoweringCache(_owned, this);
    try {
      return _mergeAll(lists) as ListX;
    } finally {
      _bandStarts = prevBands;
      _baseBand = prevBase;
      _variants = prevVars;
      _bandCaches = prevCaches;
    }
  }

  /// Runs [_hoist] on the trees of a page at rest and in one state (used by
  /// unit tests to verify that an element a tree holds over two runs of widths
  /// keeps its form over each).
  List<X> _hoistForTestImpl(X rest, X state) {
    final prevVars = _variants, prevCaches = _bandCaches;
    _variants = _Variants([_Group('a:checked', anim: false)]);
    _bandCaches ??= _LoweringCache(_owned, this);
    try {
      return _hoist([rest, state]);
    } finally {
      _variants = prevVars;
      _bandCaches = prevCaches;
    }
  }
}

const _persistentStatefulWidgets = {
  'HtmlTextInput',
  'HtmlCheckbox',
  'HtmlRadio',
  'HtmlSelect',
  'HtmlDateField',
  'HtmlRangeInput',
  'HtmlColorInput',
  'EditableText',
};

bool _sameSourceNodeId(Object? a, Object? b) {
  if (identical(a, b)) return true;
  final aid = a is Node && a.id != null && a.id!.isNotEmpty ? a.id : null;
  final bid = b is Node && b.id != null && b.id!.isNotEmpty ? b.id : null;
  return aid == bid;
}
