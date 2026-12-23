part of '../emitter.dart';

/// Sel parameter optimization across extracted widget definitions.
extension _SelParamOpt on Emitter {
  /// Optimizes branch-exclusive parameters on `Sel`-unified `_Def` widgets:
  /// 1. Pairs mutually-exclusive same-type parameters (`on`-only + `off`-only
  ///    under the same boolean `Sel` flag) into one shared parameter so call
  ///    sites drop dead dummy placeholders.
  /// 2. Makes remaining unpaired branch-exclusive scalar parameters nullable
  ///    (`T?`, optional `this.p`) so dead call sites omit them (or pass `null`
  ///    inside records) instead of dummy placeholder literals.
  void _optimizeSelDefParams() {
    const nullableTypes = {'String', 'Color', 'TextStyle', 'double', 'int', 'Size', 'IconData', 'EdgeInsets'};

    X rewriteExpr(X x, X Function(X) fn) {
      final mapped = fn(x);
      if (!identical(mapped, x)) return mapped;
      return switch (x) {
        Ref r => () {
          if (r.call != null) {
            r.call = rewriteExpr(r.call!, fn) as Call;
          } else {
            r.body = rewriteExpr(r.body, fn);
          }
          return r;
        }(),
        Sel s => () {
          final nf = rewriteExpr(s.flag, fn);
          final no = rewriteExpr(s.on, fn);
          final noff = rewriteExpr(s.off, fn);
          return identical(nf, s.flag) && identical(no, s.on) && identical(noff, s.off)
              ? s
              : Sel(s.attr, nf, no, noff, renames: s.renames, otherOn: s.otherOn);
        }(),
        Call c => () {
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = rewriteExpr(p, fn);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = rewriteExpr(e.value, fn);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          return diff ? c.rebuild(pos: pos, named: named) : c;
        }(),
        ListX l => () {
          var diff = false;
          final items = [
            for (final it in l.items)
              () {
                final ni = rewriteExpr(it, fn);
                if (!identical(ni, it)) diff = true;
                return ni;
              }(),
          ];
          return diff ? l.rebuild(items) : l;
        }(),
        Named nm => () {
          final ni = rewriteExpr(nm.inner, fn);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        }(),
        Fn f => () {
          final nb = rewriteExpr(f.body, fn);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        }(),
        Then t => () {
          final nt = rewriteExpr(t.target, fn);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        }(),
        Pick p => () {
          var diff = false;
          final runs = [
            for (final (w, v) in p.runs)
              () {
                final nv = rewriteExpr(v, fn);
                if (!identical(nv, v)) diff = true;
                return (w, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        }(),
        Cond c => () {
          final ni = rewriteExpr(c.item, fn);
          return identical(ni, c.item) ? c : c.withItem(ni);
        }(),
        ForX f => () {
          final nd = f.data == null ? null : rewriteExpr(f.data!, fn);
          final nb = rewriteExpr(f.body, fn);
          return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
        }(),
        RecordX r => () {
          var diff = false;
          final fields = [
            for (final (k, v) in r.fields)
              () {
                final nv = rewriteExpr(v, fn);
                if (!identical(nv, v)) diff = true;
                return (k, nv);
              }(),
          ];
          return diff ? RecordX(fields) : r;
        }(),
        _ => x,
      };
    }

    String? substParamPath(X x, Map<X, X> subst) {
      if (subst[x] case final mapped?) {
        if (mapped is Param) return mapped.name;
        if (mapped is Then && mapped.suffix == '!' && mapped.target is Param) {
          return (mapped.target as Param).name;
        }
      }
      if (x is Param) return x.name;
      return null;
    }

    for (var pass = 0; pass < 4; pass++) {
      var anyChanged = false;
      for (final d in _defs) {
        if (d.isStateful || d.owners.isNotEmpty || d.params.isEmpty) continue;

        // Enumerate direct params and top-level record fields (excluding nested tone records).
        final pathType = <String, String>{};
        final pathContainer = <String, String>{}; // '' for direct param, or record param name
        final pathOrder = <String>[];
        for (final (pName, pType) in d.params) {
          if (d.recordFields[pName] case final fields?) {
            for (final (fName, fType, _) in fields) {
              if (d.recordFields.containsKey(fName)) continue; // skip nested tone record
              final full = '$pName.$fName';
              pathType[full] = fType;
              pathContainer[full] = pName;
              pathOrder.add(full);
            }
          } else {
            pathType[pName] = pType;
            pathContainer[pName] = '';
            pathOrder.add(pName);
          }
        }
        final boolFlagPaths = {
          for (final p in pathOrder)
            if (pathType[p] == 'bool') p,
        };
        if (boolFlagPaths.isEmpty) continue;

        // Collect all call sites to `d.name` along with their enclosing `_Def?`.
        final callSites = <({Call call, _Def? owner})>[];
        void collectCalls(X root, _Def? owner) {
          final seen = Set<X>.identity();
          void walk(X x) {
            if (!seen.add(x)) return;
            switch (x) {
              case Ref r:
                walk(r.call ?? r.body);
              case Sel s:
                walk(s.flag);
                walk(s.on);
                walk(s.off);
              case Call c:
                if (c.name == d.name) callSites.add((call: c, owner: owner));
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
        }

        if (_tree != null) collectCalls(_tree!, null);
        for (final other in _defs) {
          collectCalls(other.body, other);
        }
        if (callSites.isEmpty) continue;
        // Require every call site to pass RecordX for any bundled record param of `d`.
        var sitesCompatible = true;
        for (final site in callSites) {
          if (site.call.pos.isNotEmpty) {
            sitesCompatible = false;
            break;
          }
          for (final recName in d.recordFields.keys) {
            if (d.params.any((p) => p.$1 == recName) && site.call.named[recName] is! RecordX) {
              sitesCompatible = false;
              break;
            }
          }
          if (!sitesCompatible) break;
        }
        if (!sitesCompatible) continue;

        // Compute branch-exclusivity guards for every path referenced in `d.body`.
        final pathGuards = <String, Map<String, bool>>{};
        final visitedPaths = <String>{};
        void recordPathUse(String path, Map<String, bool> active) {
          if (!pathType.containsKey(path)) return;
          visitedPaths.add(path);
          if (!pathGuards.containsKey(path)) {
            pathGuards[path] = Map<String, bool>.from(active);
          } else {
            final cur = pathGuards[path]!;
            cur.removeWhere((k, v) => active[k] != v);
          }
        }

        void analyze(X x, Map<String, bool> active) {
          if (d.subst[x] case final mapped?) {
            final p = substParamPath(x, d.subst);
            if (p != null) {
              recordPathUse(p, active);
            } else {
              analyze(mapped, active);
            }
            return;
          }
          switch (x) {
            case Ref r:
              analyze(r.call ?? r.body, active);
            case Param p:
              recordPathUse(p.name, active);
            case Sel s:
              analyze(s.flag, active);
              final fp = s.renames.isEmpty ? substParamPath(s.flag, d.subst) : null;
              if (fp != null && boolFlagPaths.contains(fp)) {
                if (!active.containsKey(fp)) {
                  analyze(s.on, {...active, fp: true});
                  analyze(s.off, {...active, fp: false});
                } else if (active[fp]!) {
                  analyze(s.on, active);
                } else {
                  analyze(s.off, active);
                }
              } else {
                analyze(s.on, active);
                analyze(s.off, active);
              }
            case Call c:
              for (final p in c.pos) {
                analyze(p, active);
              }
              for (final v in c.named.values) {
                analyze(v, active);
              }
            case ListX l:
              for (final it in l.items) {
                analyze(it, active);
              }
            case Named nm:
              analyze(nm.inner, active);
            case Fn f:
              analyze(f.body, active);
            case Then t:
              analyze(t.target, active);
            case Pick p:
              for (final (_, v) in p.runs) {
                analyze(v, active);
              }
            case Cond c:
              analyze(c.item, active);
            case ForX f:
              if (f.data != null) analyze(f.data!, active);
              analyze(f.body, active);
            case RecordX r:
              for (final (_, v) in r.fields) {
                analyze(v, active);
              }
            default:
          }
        }

        analyze(d.body, const {});

        // 1. Greedily pair mutually-exclusive same-type paths under the same bool flag.
        final onBuckets = <(String container, String flag, String type), List<String>>{};
        final offBuckets = <(String container, String flag, String type), List<String>>{};
        for (final p in pathOrder) {
          if (boolFlagPaths.contains(p) || !visitedPaths.contains(p)) continue;
          final guards = pathGuards[p];
          if (guards == null || guards.isEmpty) continue;
          final cont = pathContainer[p]!;
          final ty = pathType[p]!;
          if (ty.endsWith('?')) continue;
          // Use the first deterministic flag guarding this path in `pathOrder`.
          for (final fp in pathOrder) {
            if (guards[fp] case final dir?) {
              if (pathContainer[fp] != cont) continue;
              final key = (cont, fp, ty);
              (dir ? onBuckets : offBuckets).putIfAbsent(key, () => []).add(p);
              break;
            }
          }
        }

        final pairedOffToOn = <String, ({String onPath, String flagPath})>{};
        final pairedOnPaths = <String>{};
        for (final entry in onBuckets.entries) {
          final offList = offBuckets[entry.key];
          if (offList == null || offList.isEmpty) continue;
          final onList = entry.value;
          final nPairs = math.min(onList.length, offList.length);
          for (var k = 0; k < nPairs; k++) {
            pairedOffToOn[offList[k]] = (onPath: onList[k], flagPath: entry.key.$2);
            pairedOnPaths.add(onList[k]);
          }
        }

        // 2. Identify remaining unpaired branch-exclusive scalar paths that have
        //    at least one dead call site (or forwarding call site) and can become `T?`.
        X? readCallPath(Call c, String path) {
          final dot = path.indexOf('.');
          if (dot < 0) return c.named[path];
          final rec = c.named[path.substring(0, dot)];
          if (rec is! RecordX) return null;
          final field = path.substring(dot + 1);
          for (final (k, v) in rec.fields) {
            if (k == field) return v;
          }
          return null;
        }

        bool? staticBoolOf(X? x, _Def? owner) {
          if (x == null) return null;
          if (owner != null && owner.subst.containsKey(x)) return null;
          if (x is Lit && x.code == 'true') return true;
          if (x is Lit && x.code == 'false') return false;
          return null;
        }

        final makeNullable = <String, ({String flagPath, bool activeDir})>{};
        for (final p in pathOrder) {
          if (boolFlagPaths.contains(p) || pairedOnPaths.contains(p) || pairedOffToOn.containsKey(p)) continue;
          if (!visitedPaths.contains(p)) continue;
          final ty = pathType[p]!;
          if (!nullableTypes.contains(ty)) continue;
          final guards = pathGuards[p];
          if (guards == null || guards.isEmpty) continue;
          String? chosenFlag;
          bool? activeDir;
          for (final fp in pathOrder) {
            if (guards[fp] case final dir?) {
              chosenFlag = fp;
              activeDir = dir;
              break;
            }
          }
          if (chosenFlag == null || activeDir == null) continue;
          // Only make nullable if at least one call site (directly or transitively
          // through forwarding outer `_Def`s) is provably dead.
          bool hasTransitiveDead(_Def curD, String flagPath, bool wantActive, Set<String> visiting) {
            if (!visiting.add('${curD.name}:$flagPath')) return false;
            final sites = <({Call call, _Def? owner})>[];
            void findCalls(X root, _Def? owner) {
              final seenC = Set<X>.identity();
              void w(X x) {
                if (!seenC.add(x)) return;
                switch (x) {
                  case Ref r:
                    w(r.call ?? r.body);
                  case Sel s:
                    w(s.flag);
                    w(s.on);
                    w(s.off);
                  case Call c:
                    if (c.name == curD.name) sites.add((call: c, owner: owner));
                    c.pos.forEach(w);
                    c.named.values.forEach(w);
                  case ListX l:
                    l.items.forEach(w);
                  case Named nm:
                    w(nm.inner);
                  case Fn f:
                    w(f.body);
                  case Then t:
                    w(t.target);
                  case Pick p:
                    for (final (_, v) in p.runs) {
                      w(v);
                    }
                  case Cond c:
                    w(c.item);
                  case ForX f:
                    if (f.data != null) w(f.data!);
                    w(f.body);
                  case RecordX r:
                    for (final (_, v) in r.fields) {
                      w(v);
                    }
                  default:
                }
              }

              w(root);
            }

            if (_tree != null) findCalls(_tree!, null);
            for (final o in _defs) {
              findCalls(o.body, o);
            }
            for (final s in sites) {
              final arg = readCallPath(s.call, flagPath);
              final fVal = staticBoolOf(arg, s.owner);
              if (fVal != null && fVal != wantActive) return true;
              if (fVal == null && arg != null && s.owner != null) {
                final outerPath = substParamPath(arg, s.owner!.subst);
                if (outerPath != null && hasTransitiveDead(s.owner!, outerPath, wantActive, visiting)) {
                  return true;
                }
              }
            }
            return false;
          }

          if (!hasTransitiveDead(d, chosenFlag, activeDir, <String>{})) continue;
          makeNullable[p] = (flagPath: chosenFlag, activeDir: activeDir);
        }

        if (pairedOffToOn.isEmpty && makeNullable.isEmpty) continue;
        anyChanged = true;

        // Build lookup from `onPath -> (offPath, flagPath)`.
        final pairedOnInfo = <String, ({String offPath, String flagPath})>{
          for (final e in pairedOffToOn.entries) e.value.onPath: (offPath: e.key, flagPath: e.value.flagPath),
        };

        // Update `d.subst` for paired & nullable paths.
        final nextSubst = Map<X, X>.identity();
        for (final e in d.subst.entries) {
          final v = e.value;
          if (v is Param) {
            if (pairedOffToOn[v.name] case final pair?) {
              nextSubst[e.key] = Param(pair.onPath);
            } else if (makeNullable.containsKey(v.name)) {
              nextSubst[e.key] = Then(Param(v.name), '!');
            } else {
              nextSubst[e.key] = v;
            }
          } else {
            nextSubst[e.key] = v;
          }
        }
        d.subst
          ..clear()
          ..addAll(nextSubst);

        // Update any direct `Param` references in `d.body` (e.g. created by earlier iterations).
        d.body = rewriteExpr(d.body, (node) {
          if (node is Param) {
            if (pairedOffToOn[node.name] case final pair?) return Param(pair.onPath);
            if (makeNullable.containsKey(node.name)) return Then(Param(node.name), '!');
          }
          return node;
        });

        // Update `d.recordFields` and `d.params`.
        final nextParams = <(String, String)>[];
        for (final (pName, pType) in d.params) {
          if (d.recordFields[pName] case final fields?) {
            final nextFields = <(String, String, String)>[];
            for (final (fName, fType, fRole) in fields) {
              final full = '$pName.$fName';
              if (pairedOffToOn.containsKey(full)) continue;
              final newType = makeNullable.containsKey(full) ? '$fType?' : fType;
              nextFields.add((fName, newType, fRole));
            }
            d.recordFields[pName] = nextFields;
            final recType = '({${nextFields.map((f) => '${f.$2} ${f.$1}').join(', ')}})';
            nextParams.add((pName, recType));
          } else {
            if (pairedOffToOn.containsKey(pName)) continue;
            final newType = makeNullable.containsKey(pName) ? '$pType?' : pType;
            nextParams.add((pName, newType));
          }
        }
        d.params
          ..clear()
          ..addAll(nextParams);

        // Update every call site to `d.name`.
        Call updateCall(Call c, _Def? owner) {
          X? makeMerged(X flagArg, X onArg, X offArg) {
            final sb = staticBoolOf(flagArg, owner);
            if (sb == true) return onArg;
            if (sb == false) return offArg;
            final ownerSubst = owner?.subst;
            final sameExpr =
                (ownerSubst == null || (!ownerSubst.containsKey(onArg) && !ownerSubst.containsKey(offArg))) &&
                _exprKey(onArg) == _exprKey(offArg);
            if (sameExpr) return onArg;
            if (ownerSubst != null &&
                ownerSubst[onArg] is Param &&
                ownerSubst[offArg] is Param &&
                (ownerSubst[onArg]! as Param).name == (ownerSubst[offArg]! as Param).name) {
              return onArg;
            }
            return Sel('', flagArg, onArg, offArg);
          }

          final nextNamed = <String, X>{};
          for (final e in c.named.entries) {
            final k = e.key;
            final v = e.value;
            if (d.recordFields.containsKey(k) && v is RecordX) {
              final fieldMap = {for (final (fk, fv) in v.fields) fk: fv};
              final nextFields = <(String, X)>[];
              for (final (fk, fv) in v.fields) {
                final full = '$k.$fk';
                if (pairedOffToOn.containsKey(full)) continue;
                if (pairedOnInfo[full] case final info?) {
                  final offField = info.offPath.substring(k.length + 1);
                  final flagArg = readCallPath(c, info.flagPath)!;
                  final merged = makeMerged(flagArg, fv, fieldMap[offField]!)!;
                  nextFields.add((fk, merged));
                } else if (makeNullable[full] case final nul?) {
                  final flagArg = readCallPath(c, nul.flagPath)!;
                  final sb = staticBoolOf(flagArg, owner);
                  if (sb != null) {
                    nextFields.add((fk, sb == nul.activeDir ? fv : const Lit('null')));
                  } else {
                    nextFields.add((
                      fk,
                      nul.activeDir ? Sel('', flagArg, fv, const Lit('null')) : Sel('', flagArg, const Lit('null'), fv),
                    ));
                  }
                } else {
                  nextFields.add((fk, fv));
                }
              }
              nextNamed[k] = RecordX(nextFields);
            } else {
              if (pairedOffToOn.containsKey(k)) continue;
              if (pairedOnInfo[k] case final info?) {
                final flagArg = readCallPath(c, info.flagPath)!;
                nextNamed[k] = makeMerged(flagArg, v, c.named[info.offPath]!)!;
              } else if (makeNullable[k] case final nul?) {
                final flagArg = readCallPath(c, nul.flagPath)!;
                final sb = staticBoolOf(flagArg, owner);
                if (sb != null) {
                  if (sb == nul.activeDir) nextNamed[k] = v;
                  // Else omit optional nullable named argument!
                } else {
                  nextNamed[k] = nul.activeDir
                      ? Sel('', flagArg, v, const Lit('null'))
                      : Sel('', flagArg, const Lit('null'), v);
                }
              } else {
                nextNamed[k] = v;
              }
            }
          }
          return c.rebuild(named: nextNamed);
        }

        final updatedCalls = Set<Call>.identity();
        Call updateOnce(Call c, _Def? owner) {
          if (updatedCalls.contains(c)) return c;
          final next = updateCall(c, owner);
          updatedCalls.add(next);
          return next;
        }

        if (_tree != null) {
          _tree = rewriteExpr(_tree!, (n) => n is Call && n.name == d.name ? updateOnce(n, null) : n);
        }
        for (final other in _defs) {
          other.body = rewriteExpr(other.body, (n) => n is Call && n.name == d.name ? updateOnce(n, other) : n);
        }
        for (final r in _refs) {
          if (r.call != null && r.call!.name == d.name && !updatedCalls.contains(r.call)) {
            final matchingOwner = callSites.where((s) => identical(s.call, r.call)).firstOrNull?.owner;
            r.call = updateOnce(r.call!, matchingOwner);
          }
        }
      }
      if (!anyChanged) break;
    }

    // Unwrap any single-record `_Def` whose record shrank to <= `_maxExtractedParams`
    // fields (e.g. after pairing mutually-exclusive `Sel` params) into clean direct params.
    for (final d in _defs) {
      if (d.isStateful || d.owners.isNotEmpty || d.params.length != 1) continue;
      final recName = d.params.single.$1;
      final fields = d.recordFields[recName];
      if (fields == null || fields.isEmpty || fields.length > _maxExtractedParams) continue;
      final binders = _lexicalBinders(d.body);
      final seenF = <String>{};
      final canUnwrap = fields.every(
        (f) =>
            _RepeatLoops._isLegalRecordField(f.$1) &&
            seenF.add(f.$1) &&
            !Emitter._reservedParams.contains(f.$1) &&
            !binders.contains(f.$1) &&
            !tokens.isTaken(f.$1),
      );
      if (!canUnwrap) continue;

      final sites = <Call>[];
      void collectU(X root) {
        final seenC = Set<X>.identity();
        void w(X x) {
          if (!seenC.add(x)) return;
          switch (x) {
            case Ref r:
              w(r.call ?? r.body);
            case Sel s:
              w(s.flag);
              w(s.on);
              w(s.off);
            case Call c:
              if (c.name == d.name) sites.add(c);
              c.pos.forEach(w);
              c.named.values.forEach(w);
            case ListX l:
              l.items.forEach(w);
            case Named nm:
              w(nm.inner);
            case Fn f:
              w(f.body);
            case Then t:
              w(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                w(v);
              }
            case Cond c:
              w(c.item);
            case ForX f:
              if (f.data != null) w(f.data!);
              w(f.body);
            case RecordX r:
              for (final (_, v) in r.fields) {
                w(v);
              }
            default:
          }
        }

        w(root);
      }

      if (_tree != null) collectU(_tree!);
      for (final o in _defs) {
        collectU(o.body);
      }
      if (sites.isEmpty || sites.any((c) => c.pos.isNotEmpty || c.named[recName] is! RecordX)) continue;

      final prefix = '$recName.';
      for (final f in fields) {
        tokens.reserve(f.$1);
      }
      final nextSubst = Map<X, X>.identity();
      for (final e in d.subst.entries) {
        final v = e.value;
        if (v is Param && v.name.startsWith(prefix)) {
          nextSubst[e.key] = Param(v.name.substring(prefix.length));
        } else if (v is Then && v.suffix == '!' && v.target is Param && (v.target as Param).name.startsWith(prefix)) {
          nextSubst[e.key] = Then(Param((v.target as Param).name.substring(prefix.length)), '!');
        } else {
          nextSubst[e.key] = v;
        }
      }
      d.subst
        ..clear()
        ..addAll(nextSubst);
      d.body = rewriteExpr(d.body, (node) {
        if (node is Param && node.name.startsWith(prefix)) {
          return Param(node.name.substring(prefix.length));
        }
        return node;
      });
      final nullableFieldNames = {
        for (final f in fields)
          if (f.$2.endsWith('?')) f.$1,
      };
      d.params
        ..clear()
        ..addAll([for (final f in fields) (f.$1, f.$2)]);
      d.recordFields.remove(recName);

      final unwrappedCalls = Set<Call>.identity();
      Call unwrapCall(Call c) {
        if (unwrappedCalls.contains(c)) return c;
        final rx = c.named[recName]! as RecordX;
        final nextNamed = <String, X>{
          for (final (fk, fv) in rx.fields)
            if (!(nullableFieldNames.contains(fk) && fv is Lit && fv.code == 'null')) fk: fv,
        };
        final next = c.rebuild(named: nextNamed);
        unwrappedCalls.add(next);
        return next;
      }

      if (_tree != null) {
        _tree = rewriteExpr(_tree!, (n) => n is Call && n.name == d.name ? unwrapCall(n) : n);
      }
      for (final o in _defs) {
        o.body = rewriteExpr(o.body, (n) => n is Call && n.name == d.name ? unwrapCall(n) : n);
      }
      for (final r in _refs) {
        if (r.call != null && r.call!.name == d.name && !unwrappedCalls.contains(r.call)) {
          r.call = unwrapCall(r.call!);
        }
      }
    }

    // Optimize hoisted tone record fields on `_Def`s:
    //  a) Pair mutually-exclusive same-type tone fields under opposite branches
    //     of a boolean `Sel` param (when every call site passes a literal bool).
    //  b) Collapse duplicate tone fields that always evaluate identically across
    //     every call site.
    //  c) Re-intern and prune unused `_toneDecls`.
    if (_toneDecls.isNotEmpty) {
      final toneDeclsMap = <String, RecordX>{for (final (nm, rec) in _toneDecls) nm: rec};
      final toneUseCounts = <String, int>{};
      void countToneUses(X root) {
        final seen = Set<X>.identity();
        void walk(X x) {
          if (x is Lit) {
            if (toneDeclsMap.containsKey(x.code)) {
              toneUseCounts[x.code] = (toneUseCounts[x.code] ?? 0) + 1;
            }
            return;
          }
          if (!seen.add(x)) return;
          switch (x) {
            case Ref r:
              walk(r.call ?? r.body);
            case Sel s:
              walk(s.flag);
              walk(s.on);
              walk(s.off);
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
      }

      if (_tree != null) countToneUses(_tree!);
      for (final o in _defs) {
        countToneUses(o.body);
      }

      final removedToneNames = <String>{};
      final updatedToneDecls = <String, RecordX>{};

      for (final d in _defs) {
        if (d.isStateful || d.owners.isNotEmpty || d.recordFields.isEmpty) continue;

        // Locate this `_Def`'s tone parameter (either direct `tone` or nested `data.tone`).
        String? bundleParam;
        String? toneParam;
        for (final (pName, _) in d.params) {
          if (d.recordFields[pName] case final fields?) {
            final nestedTone = fields.where((f) => d.recordFields.containsKey(f.$1)).firstOrNull;
            if (nestedTone != null) {
              bundleParam = pName;
              toneParam = nestedTone.$1;
              break;
            }
          }
        }
        if (toneParam == null) {
          for (final (pName, _) in d.params) {
            if (d.recordFields.containsKey(pName)) {
              toneParam = pName;
              break;
            }
          }
        }
        if (toneParam == null) continue;
        final toneFields = d.recordFields[toneParam];
        if (toneFields == null || toneFields.length < 2) continue;
        final tonePrefix = bundleParam != null ? '$bundleParam.$toneParam' : toneParam;

        // Collect all call sites to `d.name` and verify every call passes a known tone Lit.
        final sites = <({Call call, _Def? owner})>[];
        void collectToneCalls(X root, _Def? owner) {
          final seen = Set<X>.identity();
          void walk(X x) {
            if (!seen.add(x)) return;
            switch (x) {
              case Ref r:
                walk(r.call ?? r.body);
              case Sel s:
                walk(s.flag);
                walk(s.on);
                walk(s.off);
              case Call c:
                if (c.name == d.name) sites.add((call: c, owner: owner));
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
        }

        if (_tree != null) collectToneCalls(_tree!, null);
        for (final o in _defs) {
          collectToneCalls(o.body, o);
        }
        if (sites.isEmpty) continue;

        X? readSitePath(Call c, String path) {
          final dot = path.indexOf('.');
          if (dot < 0) return c.named[path];
          final rec = c.named[path.substring(0, dot)];
          if (rec is! RecordX) return null;
          final field = path.substring(dot + 1);
          for (final (k, v) in rec.fields) {
            if (k == field) return v;
          }
          return null;
        }

        final siteToneNames = <String>[];
        final localToneCounts = <String, int>{};
        var allLiteralTones = true;
        for (final s in sites) {
          if (s.call.pos.isNotEmpty) {
            allLiteralTones = false;
            break;
          }
          final tArg = readSitePath(s.call, tonePrefix);
          if (tArg is! Lit || !toneDeclsMap.containsKey(tArg.code)) {
            allLiteralTones = false;
            break;
          }
          siteToneNames.add(tArg.code);
          localToneCounts[tArg.code] = (localToneCounts[tArg.code] ?? 0) + 1;
        }
        if (!allLiteralTones) continue;
        // Require every referenced tone constant to belong exclusively to `d`'s call sites.
        if (localToneCounts.entries.any((e) => (toneUseCounts[e.key] ?? 0) != e.value)) continue;

        // Gather boolean flag paths on `d` that are static bool literals at EVERY call site.
        final staticBoolFlagPaths = <String>[];
        final siteFlagVals = <String, List<bool>>{};
        for (final (pName, pType) in d.params) {
          if (bundleParam != null && pName == bundleParam) {
            for (final (fName, fType, _) in d.recordFields[bundleParam]!) {
              if (fType != 'bool') continue;
              final full = '$bundleParam.$fName';
              final vals = <bool>[];
              var ok = true;
              for (final s in sites) {
                final arg = readSitePath(s.call, full);
                if (arg is Lit &&
                    (arg.code == 'true' || arg.code == 'false') &&
                    !(s.owner?.subst.containsKey(arg) ?? false)) {
                  vals.add(arg.code == 'true');
                } else {
                  ok = false;
                  break;
                }
              }
              if (ok) {
                staticBoolFlagPaths.add(full);
                siteFlagVals[full] = vals;
              }
            }
          } else if (pType == 'bool') {
            final vals = <bool>[];
            var ok = true;
            for (final s in sites) {
              final arg = readSitePath(s.call, pName);
              if (arg is Lit &&
                  (arg.code == 'true' || arg.code == 'false') &&
                  !(s.owner?.subst.containsKey(arg) ?? false)) {
                vals.add(arg.code == 'true');
              } else {
                ok = false;
                break;
              }
            }
            if (ok) {
              staticBoolFlagPaths.add(pName);
              siteFlagVals[pName] = vals;
            }
          }
        }

        final toneFieldSet = {for (final f in toneFields) f.$1};
        final toneGuards = <String, Map<String, bool>>{};
        final visitedToneFields = <String>{};
        final boolFlagSet = staticBoolFlagPaths.toSet();

        void recordToneUse(String path, Map<String, bool> active) {
          final prefixDot = '$tonePrefix.';
          if (!path.startsWith(prefixDot)) return;
          final fName = path.substring(prefixDot.length);
          if (!toneFieldSet.contains(fName)) return;
          visitedToneFields.add(fName);
          if (!toneGuards.containsKey(fName)) {
            toneGuards[fName] = Map<String, bool>.from(active);
          } else {
            toneGuards[fName]!.removeWhere((k, v) => active[k] != v);
          }
        }

        void analyzeTone(X x, Map<String, bool> active) {
          if (d.subst[x] case final mapped?) {
            final p = substParamPath(x, d.subst);
            if (p != null) {
              recordToneUse(p, active);
            } else {
              analyzeTone(mapped, active);
            }
            return;
          }
          switch (x) {
            case Ref r:
              analyzeTone(r.call ?? r.body, active);
            case Param p:
              recordToneUse(p.name, active);
            case Sel s:
              analyzeTone(s.flag, active);
              final fp = s.renames.isEmpty ? substParamPath(s.flag, d.subst) : null;
              if (fp != null && boolFlagSet.contains(fp)) {
                if (!active.containsKey(fp)) {
                  analyzeTone(s.on, {...active, fp: true});
                  analyzeTone(s.off, {...active, fp: false});
                } else if (active[fp]!) {
                  analyzeTone(s.on, active);
                } else {
                  analyzeTone(s.off, active);
                }
              } else {
                analyzeTone(s.on, active);
                analyzeTone(s.off, active);
              }
            case Call c:
              for (final p in c.pos) {
                analyzeTone(p, active);
              }
              for (final v in c.named.values) {
                analyzeTone(v, active);
              }
            case ListX l:
              for (final it in l.items) {
                analyzeTone(it, active);
              }
            case Named nm:
              analyzeTone(nm.inner, active);
            case Fn f:
              analyzeTone(f.body, active);
            case Then t:
              analyzeTone(t.target, active);
            case Pick p:
              for (final (_, v) in p.runs) {
                analyzeTone(v, active);
              }
            case Cond c:
              analyzeTone(c.item, active);
            case ForX f:
              if (f.data != null) analyzeTone(f.data!, active);
              analyzeTone(f.body, active);
            case RecordX r:
              for (final (_, v) in r.fields) {
                analyzeTone(v, active);
              }
            default:
          }
        }

        analyzeTone(d.body, const {});

        // 1. Pair mutually-exclusive same-type tone fields under the same static bool flag.
        final onBuckets = <(String flag, String type), List<String>>{};
        final offBuckets = <(String flag, String type), List<String>>{};
        for (final (fName, fType, _) in toneFields) {
          if (!visitedToneFields.contains(fName)) continue;
          final guards = toneGuards[fName];
          if (guards == null || guards.isEmpty) continue;
          for (final fp in staticBoolFlagPaths) {
            if (guards[fp] case final dir?) {
              (dir ? onBuckets : offBuckets).putIfAbsent((fp, fType), () => []).add(fName);
              break;
            }
          }
        }

        final pairedOffToOn = <String, ({String onField, String flagPath})>{};
        final pairedOnInfo = <String, ({String offField, String flagPath})>{};
        for (final entry in onBuckets.entries) {
          final offList = offBuckets[entry.key];
          if (offList == null || offList.isEmpty) continue;
          final onList = entry.value;
          final nPairs = math.min(onList.length, offList.length);
          for (var k = 0; k < nPairs; k++) {
            pairedOffToOn[offList[k]] = (onField: onList[k], flagPath: entry.key.$1);
            pairedOnInfo[onList[k]] = (offField: offList[k], flagPath: entry.key.$1);
          }
        }

        // Compute per-site resolved values for every surviving tone field.
        final siteFieldMaps = <Map<String, X>>[];
        for (var si = 0; si < sites.length; si++) {
          final rec = toneDeclsMap[siteToneNames[si]]!;
          final orig = {for (final (k, v) in rec.fields) k: v};
          final next = <String, X>{};
          for (final (fName, _, _) in toneFields) {
            if (pairedOffToOn.containsKey(fName)) continue;
            if (pairedOnInfo[fName] case final info?) {
              final flagVal = siteFlagVals[info.flagPath]![si];
              next[fName] = flagVal ? orig[fName]! : orig[info.offField]!;
            } else {
              next[fName] = orig[fName]!;
            }
          }
          siteFieldMaps.add(next);
        }

        // 2. Collapse any remaining tone fields with identical type + identical values across all sites.
        final dupToKeep = <String, String>{};
        final seriesByKey = <String, String>{};
        for (final (fName, fType, _) in toneFields) {
          if (pairedOffToOn.containsKey(fName)) continue;
          final sk = '$fType::${[for (final fm in siteFieldMaps) _exprKey(fm[fName]!)].join('|||')}';
          if (seriesByKey[sk] case final keep?) {
            dupToKeep[fName] = keep;
          } else {
            seriesByKey[sk] = fName;
          }
        }

        if (pairedOffToOn.isEmpty && dupToKeep.isEmpty) continue;

        final fieldRemap = <String, String>{
          for (final e in pairedOffToOn.entries) e.key: dupToKeep[e.value.onField] ?? e.value.onField,
          for (final e in dupToKeep.entries) e.key: e.value,
        };
        final keptFields = <(String, String, String)>[
          for (final f in toneFields)
            if (!fieldRemap.containsKey(f.$1)) f,
        ];
        if (keptFields.isEmpty) continue;

        // Compute and intern the complete projected tone set BEFORE mutating
        // `d.subst`, `d.body`, `_toneDecls`, or call sites. Projecting opposite
        // `Sel` arms of a shared original tone can produce more distinct tone
        // records than existed originally; skip when the tone count would grow.
        final existingNamesInOrder = <String>[];
        for (final (nm, _) in _toneDecls) {
          if (localToneCounts.containsKey(nm)) existingNamesInOrder.add(nm);
        }
        final projectedKeyToIdx = <String, int>{};
        final projectedRecords = <RecordX>[];
        final siteNewIdx = <int>[];
        for (var si = 0; si < sites.length; si++) {
          final fm = siteFieldMaps[si];
          final rec = RecordX([for (final (fn, _, _) in keptFields) (fn, fm[fn]!)]);
          final rk = [for (final (_, v) in rec.fields) _exprKey(v)].join('|||');
          var idx = projectedKeyToIdx[rk];
          if (idx == null) {
            idx = projectedRecords.length;
            projectedKeyToIdx[rk] = idx;
            projectedRecords.add(rec);
          }
          siteNewIdx.add(idx);
        }
        if (projectedRecords.length > existingNamesInOrder.length) continue;

        // Update `d.subst` and `d.body` tone field references.
        final prefixDot = '$tonePrefix.';
        final nextSubst = Map<X, X>.identity();
        for (final e in d.subst.entries) {
          final v = e.value;
          if (v is Param && v.name.startsWith(prefixDot)) {
            final fn = v.name.substring(prefixDot.length);
            final keep = fieldRemap[fn];
            nextSubst[e.key] = keep != null ? Param('$prefixDot$keep') : v;
          } else {
            nextSubst[e.key] = v;
          }
        }
        d.subst
          ..clear()
          ..addAll(nextSubst);
        d.body = rewriteExpr(d.body, (node) {
          if (node is Param && node.name.startsWith(prefixDot)) {
            final fn = node.name.substring(prefixDot.length);
            if (fieldRemap[fn] case final keep?) return Param('$prefixDot$keep');
          }
          return node;
        });

        // Commit deduplicated tone records reusing existing tone names for `d`.
        for (var k = 0; k < projectedRecords.length; k++) {
          updatedToneDecls[existingNamesInOrder[k]] = projectedRecords[k];
        }
        for (var k = projectedRecords.length; k < existingNamesInOrder.length; k++) {
          removedToneNames.add(existingNamesInOrder[k]);
        }
        final siteNewToneName = <String>[for (final idx in siteNewIdx) existingNamesInOrder[idx]];

        // Update `d.recordFields` and `d.params`.
        final newToneType = '({${keptFields.map((f) => '${f.$2} ${f.$1}').join(', ')}})';
        d.recordFields[toneParam] = keptFields;
        if (bundleParam != null) {
          final nextBundleFields = <(String, String, String)>[
            for (final f in d.recordFields[bundleParam]!)
              if (f.$1 == toneParam) (f.$1, newToneType, f.$3) else f,
          ];
          d.recordFields[bundleParam] = nextBundleFields;
          final newBundleType = '({${nextBundleFields.map((f) => '${f.$2} ${f.$1}').join(', ')}})';
          for (var pi = 0; pi < d.params.length; pi++) {
            if (d.params[pi].$1 == bundleParam) d.params[pi] = (bundleParam, newBundleType);
          }
        } else {
          for (var pi = 0; pi < d.params.length; pi++) {
            if (d.params[pi].$1 == toneParam) d.params[pi] = (toneParam, newToneType);
          }
        }

        // Update call sites with new deduplicated tone constant names.
        final callToNewTone = Map<Call, String>.identity();
        for (var si = 0; si < sites.length; si++) {
          callToNewTone[sites[si].call] = siteNewToneName[si];
        }
        final rewrittenToneCalls = Set<Call>.identity();
        final bp = bundleParam;
        final tp = toneParam;
        Call rewriteToneCall(Call c) {
          if (rewrittenToneCalls.contains(c)) return c;
          final tn = callToNewTone[c];
          if (tn == null) return c;
          final nextNamed = Map<String, X>.from(c.named);
          if (bp != null && nextNamed[bp] is RecordX) {
            final rx = nextNamed[bp]! as RecordX;
            nextNamed[bp] = RecordX([for (final (fk, fv) in rx.fields) (fk, fk == tp ? Lit(tn, k: true) : fv)]);
          } else {
            nextNamed[tp] = Lit(tn, k: true);
          }
          final next = c.rebuild(named: nextNamed);
          rewrittenToneCalls.add(next);
          return next;
        }

        if (_tree != null) {
          _tree = rewriteExpr(_tree!, (n) => n is Call && callToNewTone.containsKey(n) ? rewriteToneCall(n) : n);
        }
        for (final o in _defs) {
          o.body = rewriteExpr(o.body, (n) => n is Call && callToNewTone.containsKey(n) ? rewriteToneCall(n) : n);
        }
        for (final r in _refs) {
          if (r.call != null && callToNewTone.containsKey(r.call) && !rewrittenToneCalls.contains(r.call)) {
            r.call = rewriteToneCall(r.call!);
          }
        }
      }

      if (updatedToneDecls.isNotEmpty || removedToneNames.isNotEmpty) {
        final nextTones = <(String, RecordX)>[
          for (final (nm, rec) in _toneDecls)
            if (!removedToneNames.contains(nm)) (nm, updatedToneDecls[nm] ?? rec),
        ];
        _toneDecls
          ..clear()
          ..addAll(nextTones);
      }
    }
  }
}
