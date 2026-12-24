part of '../emitter.dart';

/// A hoisted top-level `const` data list backing a folded collection-`for` loop.
class _DataDecl {
  _DataDecl(this.name, this.elementType, this.items, this.params, this.sources);
  final List<(String, String, String)> params;
  final List<Node> sources;
  final String name;
  String elementType;
  final List<X> items;

  String render() {
    final allConst = items.every(_isConstDataExpr);
    final rendered = [for (final item in items) item.render(allConst)];
    final allSafe = allConst && rendered.every(_isConstSafeRenderedCode);
    if (!allSafe) {
      final nonConst = [for (final item in items) item.render(false)];
      return 'final $name = <$elementType>[${nonConst.join(', ')},];';
    }
    return 'const $name = <$elementType>[${rendered.join(', ')},];';
  }
}

final _nonConstDataCodeRx = RegExp(
  r'(?<![.\w])(?:context\b|MediaQuery\b|colors\.|MemoryImage\b|base64Decode\b|pictures\s*\(|_image\d+\b|styles\.[A-Za-z_]\w*\s*\(|(?:styles\.)?(?:img\d*|embeddedImage\w*)\b)',
);

bool _isConstSafeRenderedCode(String code) => !_nonConstDataCodeRx.hasMatch(stripDartStringsAndComments(code));

bool _isConstDataExpr(X x) {
  if (!x.k) return false;
  bool safe(X n) => switch (n) {
    Lit l =>
      l.k &&
          (l.stringValue != null ||
              (!l.code.contains('context') &&
                  !l.code.contains('MediaQuery') &&
                  !l.code.contains('colors.') &&
                  !l.code.contains('MemoryImage') &&
                  !l.code.contains('base64Decode') &&
                  !l.code.contains('pictures(') &&
                  !RegExp(r'\b_image\d+\b').hasMatch(l.code) &&
                  !RegExp(r'\bstyles\.[A-Za-z_]\w*\s*\(').hasMatch(l.code))),
    Tok t =>
      t.value.k &&
          !(t.screenVars != null && t.cssVar != null && t.screenVars!.themedColors.containsKey(t.cssVar)) &&
          safe(t.value),
    Call c =>
      c.ctorConst &&
          c.name != 'MemoryImage' &&
          c.name != paletteColorCall &&
          c.name != darkScheme &&
          c.name != 'context.state' &&
          c.name != 'context.stateOf' &&
          !c.name.startsWith('styles.') &&
          c.pos.every(safe) &&
          c.named.values.every(safe),
    ListX l => l.items.every(safe),
    RecordX r => r.fields.every((f) => safe(f.$2)),
    Named nm => safe(nm.inner),
    Ref r => r.call != null ? safe(r.call!) : safe(r.body),
    Param _ || Tap _ || Pick _ || Cond _ || ForX _ || Fn _ || Then _ => false,
  };
  return safe(x);
}

/// Outer single-child wrapper chain around an extracted `_Def` call
/// (e.g. `FlexCell(shrink: 0, child: _Slide(...))`).
class _WrapSpec {
  _WrapSpec(this.sig, this.wrappers);
  final String sig;
  final List<Call> wrappers;

  X wrap(X inner) {
    var out = inner;
    for (final w in wrappers.reversed) {
      out = Call(
        w.name,
        pos: w.pos,
        named: {
          for (final e in w.named.entries) e.key: e.key == 'child' ? out : e.value,
        },
        ctorConst: w.ctorConst,
      )
        ..why = w.why
        ..sourceNode = w.sourceNode;
    }
    return out;
  }
}

/// Structural identities shared by each expansion oracle. Encode fields as a
/// tuple so separators embedded in callback arguments or bounds stay distinct.
String tapExpansionKey(Tap t) => 'Tap(${jsonEncode([t.id, t.role, t.args, t.type, t.explicit])})';

String loopExpansionKey(ForX f) => jsonEncode([f.binder, f.indexBinder, f.count, f.countExpr]);

Set<String> _loopBinders(ForX f) => {f.binder, ?f.indexBinder}..removeAll(const ['', '_']);

/// Stage 7 contiguous sibling repeat-loop folding (`SHAPE.md`).
///
/// Folds contiguous sibling runs in `children` lists into idiomatic Dart
/// collection-`for` expressions:
/// 1. Contiguous runs of `>= 2` calls to the same extracted `_Def` widget
///    (optionally wrapped in an identical layout cell like `FlexCell`/`TrackCell`),
///    hoisting pure constant data tables to source-named `const` declarations.
/// 2. Contiguous runs of `>= 3` (or `>= 2` nontrivial) unextracted sibling subtrees
///    sharing an exact skeleton with unambiguous source-derived varying columns,
///    emitted inline with zero invented widget names.
extension _RepeatLoops on Emitter {
  static const _illegalRecordFields = {'hashCode', 'runtimeType', 'noSuchMethod', 'toString'};
  static const _fallbackBinders = ['item', 'entry', 'row', 'cell', 'value', 'el'];

  /// Whether [name] is a legal unnumbered Dart named record field / parameter.
  static bool _isLegalRecordField(String name) =>
      name.isNotEmpty &&
      RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(name) &&
      !Emitter._reservedParams.contains(name) &&
      !_illegalRecordFields.contains(name);

  /// Pure canonical expression key without calling `Tok.render` (zero side-effects
  /// on `Tokens` vote counting while `tokens.frozen == false`). When [subst] or
  /// [owners] are supplied (inside an extracted `_Def`), substituted leaves and
  /// rewritten owner strings resolve to their symbolic parameters so two siblings
  /// where only one is parameterized never compare equal.
  String _exprKey(X x, {Map<X, X>? subst, Map<String, String>? owners}) {
    if (subst != null && subst.containsKey(x)) {
      return _exprKey(subst[x]!);
    }
    String rec(X n) => _exprKey(n, subst: subst, owners: owners);
    return switch (x) {
      Lit l => 'L(${_rewriteOwners(l.code, owners)})',
      Tok t => subst != null && touches(t.value, subst) ? rec(t.value) : 'T(${t.kind}:${t.key})',
      Param p => 'P(${p.name})',
      Tap t => tapExpansionKey(t),
      Named nm => rec(nm.inner),
      Ref r => r.call != null ? rec(r.call!) : 'R(${rec(r.body)})',
      Call c =>
        'C(${c.name}|${c.pos.map(rec).join(',')}|'
            '${[for (final k in c.named.keys.toList()..sort()) '$k:${rec(c.named[k]!)}'].join(',')})',
      MapX m =>
        'M(${[for (var i = 0; i < m.items.length; i++) '${_rewriteOwners("'${m.keys[i]}'", owners)}:${rec(m.items[i])}'].join(',')})',
      ListX l => 'A(${l.items.map(rec).join(',')})',
      RecordX r => 'Rec(${r.fields.map((f) => '${f.$1}:${rec(f.$2)}').join(',')})',
      Fn f => 'Fn(${f.params}:${rec(f.body)})',
      Then t => 'Th(${rec(t.target)}${_rewriteOwners(t.suffix, owners)})',
      Pick p => 'Pk(${p.runs.map((r) => '${r.$1}:${rec(r.$2)}').join(',')})',
      Cond c => 'Cd(${_rewriteOwners(c.test, owners)}:${rec(c.item)})',
      ForX f => 'Fr(${loopExpansionKey(f)}:${f.data == null ? '' : rec(f.data!)}:${rec(f.body)})',
    };
  }

  /// Rewrites state-owner strings in [code] according to [owners] (for symbolic
  /// expansion checks without touching global [X.owners] / [X.renames]).
  static String _rewriteOwners(String code, Map<String, String>? owners) {
    if (owners == null || owners.isEmpty || !code.contains("'")) return code;
    return code.replaceAllMapped(RegExp(r"'((?:[^'\\$]|\\.)*)'"), (m) {
      final body = m[1]!;
      if (owners[body] case final repl?) return "'$repl'";
      final parts = body.split(' ');
      var hit = false;
      for (var i = 0; i < parts.length; i++) {
        if (ownerOf(parts[i]) case (final name, final at)) {
          if (owners[name] case final repl?) {
            parts[i] = '${parts[i].substring(0, at)}$repl${parts[i].substring(at + name.length)}';
            hit = true;
          }
        }
      }
      return hit ? "'${parts.join(' ')}'" : m[0]!;
    });
  }

  static bool? _evalIndexCond(String raw, Map<String, int> idxEnv) {
    if (idxEnv.isEmpty) return null;
    final s = raw.trim();
    if (s.contains('||')) {
      var anyUnknown = false;
      for (final part in s.split('||')) {
        final v = _evalIndexCond(part, idxEnv);
        if (v == true) return true;
        if (v == null) anyUnknown = true;
      }
      return anyUnknown ? null : false;
    }
    if (s.contains('&&')) {
      var anyUnknown = false;
      for (final part in s.split('&&')) {
        final v = _evalIndexCond(part, idxEnv);
        if (v == false) return false;
        if (v == null) anyUnknown = true;
      }
      return anyUnknown ? null : true;
    }
    final m = RegExp(r'^([A-Za-z_]\w*)\s*(==|!=|<=|>=|<|>)\s*(-?\d+)$').firstMatch(s);
    if (m == null) return null;
    final lhs = idxEnv[m[1]!];
    if (lhs == null) return null;
    final rhs = int.parse(m[3]!);
    return switch (m[2]!) {
      '==' => lhs == rhs,
      '!=' => lhs != rhs,
      '<' => lhs < rhs,
      '<=' => lhs <= rhs,
      '>' => lhs > rhs,
      '>=' => lhs >= rhs,
      _ => null,
    };
  }

  static bool _isDefaultNullArg(String callName, String argName) => switch ((callName, argName)) {
    ('TableRow', 'decoration') => true,
    ('Container', 'margin' || 'decoration' || 'padding' || 'foregroundDecoration') => true,
    ('BoxDecoration', 'border' || 'color' || 'boxShadow' || 'gradient') => true,
    _ => false,
  };

  /// Pure canonical structural key of [x] after symbolically substituting leaf
  /// [subst], parameter [env], and state [owners] (SHAPE.md Expansion Oracle).
  /// Never calls `Tok.render` so `Tokens` vote counts stay completely untouched.
  String _expandedKey(
    X x, {
    Map<X, X>? subst,
    Map<String, X>? env,
    Map<String, String>? owners,
    Map<X, String>? memo,
  }) {
    final activeMemo = memo ?? Map<X, String>.identity();
    if (subst != null && subst.containsKey(x)) {
      return _expandedKey(subst[x]!);
    }
    if (activeMemo[x] case final hit?) return hit;
    String rec(X n) => _expandedKey(n, subst: subst, env: env, owners: owners, memo: activeMemo);
    final String out;
    switch (x) {
      case Param p:
        if (env != null && env.containsKey(p.name)) {
          out = _expandedKey(env[p.name]!, subst: subst, owners: owners);
        } else {
          out = 'P(${p.name})';
        }
      case Lit l:
        out = 'L(${_rewriteOwners(l.code, owners)})';
      case Tok t:
        out = (subst != null && touches(t.value, subst)) ? rec(t.value) : _expandedKey(t.value);
      case Tap t:
        out = tapExpansionKey(t);
      case Named nm:
        out = rec(nm.inner);
      case Ref r:
        out = r.call != null ? rec(r.call!) : rec(r.body);
      case Sel s:
        var fk = rec(s.flag);
        if (fk != 'L(true)' && fk != 'L(false)' && env != null && (s.flag is Lit || s.flag is Param)) {
          final idxEnv = <String, int>{};
          for (final e in env.entries) {
            if (e.value is Lit) {
              if (int.tryParse((e.value as Lit).code.trim()) case final iv?) {
                idxEnv[e.key] = iv;
              }
            }
          }
          if (idxEnv.isNotEmpty) {
            final rawCond = s.flag is Lit ? (s.flag as Lit).code : (s.flag as Param).name;
            final ev = _evalIndexCond(rawCond, idxEnv);
            if (ev != null) fk = ev ? 'L(true)' : 'L(false)';
          }
        }
        Map<String, String>? mergeRenames(bool other) {
          if (!other || s.renames.isEmpty) return owners;
          return {
            ...?owners,
            for (final e in s.renames.entries) e.key: owners?[e.value] ?? e.value,
          };
        }
        if (fk == 'L(true)') {
          final mo = mergeRenames(s.otherOn);
          out = _expandedKey(
            s.on,
            subst: subst,
            env: env,
            owners: mo,
            memo: identical(mo, owners) ? activeMemo : Map<X, String>.identity(),
          );
        } else if (fk == 'L(false)') {
          final mo = mergeRenames(!s.otherOn);
          out = _expandedKey(
            s.off,
            subst: subst,
            env: env,
            owners: mo,
            memo: identical(mo, owners) ? activeMemo : Map<X, String>.identity(),
          );
        } else {
          final moOn = mergeRenames(s.otherOn);
          final moOff = mergeRenames(!s.otherOn);
          final onK = _expandedKey(
            s.on,
            subst: subst,
            env: env,
            owners: moOn,
            memo: identical(moOn, owners) ? activeMemo : Map<X, String>.identity(),
          );
          final offK = _expandedKey(
            s.off,
            subst: subst,
            env: env,
            owners: moOff,
            memo: identical(moOff, owners) ? activeMemo : Map<X, String>.identity(),
          );
          out = _compactDigest('Sel($fk?$onK:$offK)');
        }
      case Call c:
        final pos = c.pos.map(rec).join(',');
        final keys = c.named.keys.toList()..sort();
        final evalNamed = <String, String>{};
        for (final k in keys) {
          final v = rec(c.named[k]!);
          if (v == 'L(null)' && _isDefaultNullArg(c.name, k)) continue;
          evalNamed[k] = v;
        }
        if (c.pos.isEmpty &&
            evalNamed.length == 2 &&
            evalNamed.containsKey('child') &&
            ((c.name == 'Padding' && evalNamed['padding'] == 'L(EdgeInsets.zero)') ||
                (c.name == 'DecoratedBox' && evalNamed['decoration'] == 'C(BoxDecoration||)'))) {
          out = evalNamed['child']!;
        } else {
          final namedParts = <String>[for (final e in evalNamed.entries) '${e.key}:${e.value}'];
          if (_expandedDefsByName?[c.name] case final d?) {
            for (final (pName, pType) in d.params) {
              if (pType.endsWith('?') && !c.named.containsKey(pName)) {
                namedParts.add('$pName:L(null)');
              }
            }
            namedParts.sort();
          }
          out = _compactDigest('C(${c.name}|$pos|${namedParts.join(',')})');
        }
      case MapX m:
        out = _compactDigest(
          'M(${[for (var i = 0; i < m.items.length; i++) '${_rewriteOwners("'${m.keys[i]}'", owners)}:${rec(m.items[i])}'].join(',')})',
        );
      case ListX l:
        out = _compactDigest('A(${l.items.map(rec).join(',')})');
      case RecordX r:
        out = _compactDigest('Rec(${r.fields.map((f) => '${f.$1}:${rec(f.$2)}').join(',')})');
      case Fn f:
        out = _compactDigest('Fn(${f.params}:${rec(f.body)})');
      case Then t:
        out = _compactDigest('Th(${rec(t.target)}${_rewriteOwners(t.suffix, owners)})');
      case Pick p:
        out = _compactDigest('Pk(${p.runs.map((r) => '${r.$1}:${rec(r.$2)}').join(',')})');
      case Cond c:
        out = _compactDigest('Cd(${_rewriteOwners(c.test, owners)}:${rec(c.item)})');
      case ForX f:
        final innerEnv = env == null || (f.binder.isEmpty && f.indexBinder == null)
            ? env
            : {
                for (final e in env.entries)
                  if (e.key != f.binder && !e.key.startsWith('${f.binder}.') && e.key != f.indexBinder) e.key: e.value,
              };
        final dataK = f.data == null ? '' : rec(f.data!);
        final bodyK = _expandedKey(
          f.body,
          subst: subst,
          env: innerEnv,
          owners: owners,
          memo: identical(innerEnv, env) ? activeMemo : Map<X, String>.identity(),
        );
        out = _compactDigest('Fr(${loopExpansionKey(f)}:$dataK:$bodyK)');
    }
    return activeMemo[x] = out;
  }

  /// SHAPE.md Expansion Oracle for `_share`: verifies symbolically that calling
  /// the proposed `_Def` with each member's exact arguments expands to that
  /// member's exact pre-extraction widget tree.
  bool _verifyDefExpansion(
    List<Ref> g,
    Map<Ref, List<_Leaf>> leavesOf,
    List<int> differ,
    Map<int, String> names,
  ) {
    if (g.length <= 1) return true;
    final first = leavesOf[g.first]!;
    for (final r in g) {
      final leaves = leavesOf[r]!;
      final callArgs = <String, X>{for (final i in differ) names[i]!: leaves[i].x};
      final substForR = Map<X, X>.identity();
      final ownersForR = <String, String>{};
      for (final i in differ) {
        final argX = callArgs[names[i]!]!;
        substForR[first[i].x] = argX;
        if (first[i].owner case final o?) {
          if (leaves[i].owner case final ro?) ownersForR[o] = ro;
        }
      }
      final expanded = _expandedKey(g.first.body, subst: substForR, owners: ownersForR.isEmpty ? null : ownersForR);
      final actual = _expandedKey(r.body);
      if (expanded != actual) return false;
    }
    return true;
  }

  /// SHAPE.md Expansion Oracle for `ForX`: verifies symbolically that unrolling
  /// [loop] across all [rowEnvs] reproduces every original sibling in [original]
  /// under [enclosingDef]'s active parameter substitutions and state owners.
  bool _verifyForExpansion(
    ForX loop,
    List<X> original,
    List<Map<String, X>> rowEnvs, {
    _Def? enclosingDef,
  }) {
    if (original.length != rowEnvs.length) return false;
    final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
    final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
    for (var i = 0; i < original.length; i++) {
      final rowEnv = loop.indexBinder != null
          ? {...rowEnvs[i], loop.indexBinder!: Lit('$i')}
          : (loop.countExpr != null && loop.binder.isNotEmpty
              ? {...rowEnvs[i], loop.binder: Lit('$i')}
              : rowEnvs[i]);
      final unrolled = _expandedKey(loop.body, subst: subst, env: rowEnv, owners: owners);
      final expected = _expandedKey(original[i], subst: subst, owners: owners);
      if (unrolled != expected) {
        if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
          var p = 0;
          while (p < unrolled.length && p < expected.length && unrolled[p] == expected[p]) {
            p++;
          }
          final s = p > 40 ? p - 40 : 0;
          stderr.writeln(
            '  row $i mismatch at $p:\n'
            '    got: ${unrolled.substring(s, math.min(unrolled.length, p + 80))}\n'
            '    exp: ${expected.substring(s, math.min(expected.length, p + 80))}',
          );
        }
        return false;
      }
    }
    return true;
  }

  /// Compact 128-bit digest of [s] when longer than 80 chars, keeping short
  /// leaf strings verbatim for readable diagnostics and preventing DAG blowup.
  static String _compactDigest(String s) {
    if (s.length <= 80) return s;
    var h1 = 0x811c9dc5;
    var h2 = 0x243f6a88;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      h1 = ((h1 ^ c) * 0x01000193) & 0x7fffffff;
      h2 = ((h2 * 33) ^ (c + i)) & 0x7fffffff;
    }
    return '#${h1.toRadixString(16)}_${h2.toRadixString(16)}_${s.length}';
  }

  /// Whole-program symbolic expansion digest (SHAPE.md Expansion Oracle) that
  /// fully inlines every `_Def` call (proper caller->callee scoping) and
  /// unrolls every `ForX` loop (including hoisted `_dataDecls`). Memoized over
  /// the empty scope so responsive `Pick` DAGs run in linear time.
  String _wholeTreeKey(
    X root, {
    Map<String, _Def>? defs,
    Map<String, List<X>>? dataDecls,
    Map<String, RecordX>? toneDecls,
    Map<X, String>? memo,
    bool compact = true,
  }) {
    final emptyMemo = memo ?? Map<X, String>.identity();
    String wrap(String s) => compact ? _compactDigest(s) : s;

    String eval(
      X x, {
      Map<X, String>? substVal,
      Map<String, String>? envVal,
      Map<String, List<X>>? envLists,
      Map<String, String>? owners,
      Map<String, String>? renames,
      Map<X, String>? localMemo,
    }) {
      if (substVal != null && substVal.containsKey(x)) {
        return substVal[x]!;
      }
      final activeMemo = localMemo ?? emptyMemo;
      if (activeMemo[x] case final hit?) return hit;
      String rec(X n) => eval(
        n,
        substVal: substVal,
        envVal: envVal,
        envLists: envLists,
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
          out = tapExpansionKey(t);
        case Named nm:
          out = rec(nm.inner);
        case Ref r:
          out = r.call != null ? rec(r.call!) : rec(r.body);
        case Sel s:
          var fk = rec(s.flag);
          if (fk != 'L(true)' && fk != 'L(false)' && envVal != null && (s.flag is Lit || s.flag is Param)) {
            final idxEnv = <String, int>{};
            for (final e in envVal.entries) {
              if (e.value.startsWith('L(') && e.value.endsWith(')')) {
                if (int.tryParse(e.value.substring(2, e.value.length - 1).trim()) case final iv?) {
                  idxEnv[e.key] = iv;
                }
              }
            }
            if (idxEnv.isNotEmpty) {
              final rawCond = s.flag is Lit ? (s.flag as Lit).code : (s.flag as Param).name;
              final ev = _evalIndexCond(rawCond, idxEnv);
              if (ev != null) fk = ev ? 'L(true)' : 'L(false)';
            }
          }
          Map<String, String>? mergeRenames(bool other) {
            if (!other || s.renames.isEmpty) return renames;
            return {
              ...?renames,
              for (final e in s.renames.entries) e.key: renames?[e.value] ?? e.value,
            };
          }
          if (fk == 'L(true)') {
            final mr = mergeRenames(s.otherOn);
            out = eval(
              s.on,
              substVal: substVal,
              envVal: envVal,
              envLists: envLists,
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
              envLists: envLists,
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
              envLists: envLists,
              owners: owners,
              renames: mrOn,
              localMemo: identical(mrOn, renames) ? activeMemo : Map<X, String>.identity(),
            );
            final offK = eval(
              s.off,
              substVal: substVal,
              envVal: envVal,
              envLists: envLists,
              owners: owners,
              renames: mrOff,
              localMemo: identical(mrOff, renames) ? activeMemo : Map<X, String>.identity(),
            );
            out = wrap('Sel($fk?$onK:$offK)');
          }
        case Call c:
          if (defs?[c.name] case final d?) {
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
              } else if (val case final Param argP when envVal != null) {
                final pfx = '${argP.name}.';
                for (final ev in envVal.entries) {
                  if (ev.key.startsWith(pfx)) {
                    argVals['$prefix.${ev.key.substring(pfx.length)}'] = ev.value;
                  }
                }
              }
            }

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
              if (e.value case final Param p) {
                nextSubst[e.key] = argVals[p.name] ?? 'MISSING(${p.name})';
              } else if (e.value case Then(target: final Param p, suffix: '!')) {
                nextSubst[e.key] = argVals[p.name] ?? 'MISSING(${p.name})';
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
              owners: nextOwners.isEmpty ? null : nextOwners,
              localMemo: (nextSubst.isEmpty && nextOwners.isEmpty) ? emptyMemo : Map<X, String>.identity(),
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
              if (v == 'L(null)' && _isDefaultNullArg(c.name, e.key)) continue;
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
          void emitItem(X item, Map<String, String>? curEnv, Map<String, List<X>>? curLists) {
            final localMemo = identical(curEnv, envVal) && identical(curLists, envLists)
                ? activeMemo
                : Map<X, String>.identity();
            if (item is ForX) {
              void emitBody(X body, Map<String, String>? bodyEnv, Map<String, List<X>>? bodyLists) {
                if (body is ListX && body is! MapX) {
                  for (final part in body.items) {
                    emitItem(part, bodyEnv, bodyLists);
                  }
                } else {
                  emitItem(body, bodyEnv, bodyLists);
                }
              }

              if (item.count != null) {
                for (var i = 0; i < item.count!; i++) {
                  emitBody(item.body, curEnv, curLists);
                }
                return;
              }
              if (item.countExpr != null) {
                if (int.tryParse(item.countExpr!.trim()) case final n? when item.binder.isNotEmpty) {
                  for (var idx = 0; idx < n; idx++) {
                    final nextEnv = <String, String>{...?curEnv, item.binder: 'L($idx)'};
                    emitBody(item.body, nextEnv, curLists);
                  }
                  return;
                }
              }
              List<X>? rows;
              if (item.data case final ListX dl) {
                rows = dl.items;
              } else if (item.data case final Lit lit when dataDecls != null && dataDecls.containsKey(lit.code)) {
                rows = dataDecls[lit.code]!;
              } else if (item.data case final Param p when curLists != null && curLists.containsKey(p.name)) {
                rows = curLists[p.name]!;
              }
              if (rows == null) {
                expandedItems.add(
                  eval(
                    item,
                    substVal: substVal,
                    envVal: curEnv,
                    envLists: curLists,
                    owners: owners,
                    renames: renames,
                    localMemo: localMemo,
                  ),
                );
                return;
              }
              for (var rowIdx = 0; rowIdx < rows.length; rowIdx++) {
                final row = rows[rowIdx];
                final nextEnv = <String, String>{
                  ...?curEnv,
                  if (item.indexBinder != null && item.indexBinder!.isNotEmpty) item.indexBinder!: 'L($rowIdx)',
                };
                final nextLists = <String, List<X>>{...?curLists};
                void unpackRow(String prefix, X val) {
                  nextEnv[prefix] = eval(
                    val,
                    substVal: substVal,
                    envVal: curEnv,
                    envLists: curLists,
                    owners: owners,
                    renames: renames,
                    localMemo: localMemo,
                  );
                  if (val is ListX && val is! MapX) {
                    nextLists[prefix] = val.items;
                  } else if (val case final RecordX rx) {
                    for (final (fn, fv) in rx.fields) {
                      unpackRow('$prefix.$fn', fv);
                    }
                  } else if (val case final Lit lit when toneDecls != null && toneDecls.containsKey(lit.code)) {
                    final rx = toneDecls[lit.code]!;
                    for (final (fn, fv) in rx.fields) {
                      unpackRow('$prefix.$fn', fv);
                    }
                  }
                }

                unpackRow(item.binder, row);
                emitBody(item.body, nextEnv, nextLists);
              }
              return;
            }
            expandedItems.add(
              eval(
                item,
                substVal: substVal,
                envVal: curEnv,
                envLists: curLists,
                owners: owners,
                renames: renames,
                localMemo: localMemo,
              ),
            );
          }

          for (final item in l.items) {
            emitItem(item, envVal, envLists);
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
          out = wrap('Fr(${loopExpansionKey(f)}:${f.data == null ? '' : rec(f.data!)}:${rec(f.body)})');
      }
      activeMemo[x] = out;
      return out;
    }

    return eval(root);
  }

  /// Whether [x] can safely live inside a top-level `const` list declaration.
  bool _isHoistableConst(X x) => _isConstDataExpr(x);

  /// Whether [x] contains any `Tap`, `Key`, `StateOwner`, or live pure-state
  /// listener/callback that makes identical repetition unsafe.
  bool _hasUniqueIdentity(X x) => switch (x) {
    Tap _ => true,
    Lit l =>
      l.code.contains('state.') ||
          l.code.contains('_state.') ||
          l.code.contains('ValueNotifier') ||
          l.code.contains('.value ='),
    Call c
        when c.name == 'Key' ||
            c.name == 'ListenableBuilder' ||
            c.name == 'MouseRegion' ||
            c.name == 'Focus' ||
            (c.name == 'StateOwner' && c.named.containsKey('id')) =>
      true,
    Call c => c.pos.any(_hasUniqueIdentity) || c.named.values.any(_hasUniqueIdentity),
    ListX l => l.items.any(_hasUniqueIdentity),
    Named nm => _hasUniqueIdentity(nm.inner),
    Ref r => r.call != null ? _hasUniqueIdentity(r.call!) : _hasUniqueIdentity(r.body),
    Fn f => _hasUniqueIdentity(f.body),
    Then t => _hasUniqueIdentity(t.target),
    Pick p => p.runs.any((r) => _hasUniqueIdentity(r.$2)),
    Cond c => _hasUniqueIdentity(c.item),
    ForX f => _hasUniqueIdentity(f.body),
    RecordX r => r.fields.any((f) => _hasUniqueIdentity(f.$2)),
    _ => false,
  };

  /// Unwraps a direct `_Def` call or a single-child layout shell around one
  /// (e.g., `FlexCell(shrink: 0, child: _Slide(...))`).
  ({_Def def, Call call, _WrapSpec wrap})? _unwrapDefCall(
    X x,
    Map<String, _Def> byName, {
    _Def? enclosingDef,
  }) {
    final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
    final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
    final wrappers = <Call>[];
    final sig = StringBuffer();
    var cur = x;
    while (true) {
      if (cur is Named) {
        cur = cur.inner;
        continue;
      }
      if (cur is Ref) {
        final call = cur.call;
        if (call != null) {
          final def = byName[call.name];
          if (def != null) {
            return (def: def, call: call, wrap: _WrapSpec(sig.toString(), wrappers));
          }
          return null;
        }
        cur = cur.body;
        continue;
      }
      if (cur is Call && cur is! Sel) {
        final def = byName[cur.name];
        if (def != null) {
          return (def: def, call: cur, wrap: _WrapSpec(sig.toString(), wrappers));
        }
        if (!cur.named.containsKey('child') || wrappers.length >= 3) return null;
        wrappers.add(cur);
        sig
          ..write(cur.name)
          ..write('(')
          ..write(cur.pos.map((p) => _exprKey(p, subst: subst, owners: owners)).join(','))
          ..write('|');
        for (final k in cur.named.keys.toList()..sort()) {
          if (k == 'child') continue;
          sig
            ..write(k)
            ..write(':')
            ..write(_exprKey(cur.named[k]!, subst: subst, owners: owners))
            ..write(',');
        }
        sig.write(')>');
        cur = cur.named['child']!;
        continue;
      }
      return null;
    }
  }

  /// Pluralizes a private widget name (`_Card` -> `_cards`, `_IconBtn` -> `_iconBtns`,
  /// `_Category` -> `_categories`) for a hoisted `const` data list.
  static String? _pluralDataName(String widgetName, String? sectionPrefix) {
    var stem = widgetName.startsWith('_') ? widgetName.substring(1) : widgetName;
    if (stem.isEmpty || !RegExp(r'^[A-Za-z][A-Za-z0-9]*$').hasMatch(stem)) return null;
    if (RegExp(r'\d+$').hasMatch(stem)) return null;
    final lower = stem[0].toLowerCase() + stem.substring(1);
    String plural(String w) {
      if (w.endsWith('s') || w.endsWith('x') || w.endsWith('ch') || w.endsWith('sh')) return '${w}es';
      if (w.length >= 2 && w.endsWith('y') && !'aeiou'.contains(w[w.length - 2])) {
        return '${w.substring(0, w.length - 1)}ies';
      }
      return '${w}s';
    }

    final base = sectionPrefix == null || sectionPrefix.isEmpty
        ? plural(lower)
        : '$sectionPrefix${stem[0].toUpperCase()}${plural(lower).substring(1)}';
    final out = '_$base';
    return out.length <= 36 ? out : null;
  }

  /// Chooses a clean non-shadowing binder identifier for a collection-`for` loop.
  String? _pickBinder(String? preferred, Set<String> bound) {
    bool ok(String name) =>
        _isLegalRecordField(name) &&
        !bound.contains(name) &&
        !tokens.isTaken(name) &&
        name != 'width' &&
        name != 'size';
    if (preferred != null && preferred.isNotEmpty) {
      var stem = preferred.startsWith('_') ? preferred.substring(1) : preferred;
      if (stem.isNotEmpty) {
        final camel = stem[0].toLowerCase() + stem.substring(1);
        if (ok(camel)) return camel;
      }
    }
    for (final c in _fallbackBinders) {
      if (ok(c)) return c;
    }
    return null;
  }

  /// Collects inner `Ref.call?.name` sequence in deterministic walk order so two
  /// subtrees are only merged if inner extracted widgets agree.
  List<String?> _innerRefCalls(X root) {
    final out = <String?>[];
    void walk(X x) {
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

  /// Shallow copy of [x] replacing any node present by identity in [repl].
  /// Preserves identity of every unchanged subtree so `X.subst` / `X.silent` stay intact.
  X _substCopy(X x, Map<X, X> repl) {
    if (repl[x] case final sub?) return sub;
    switch (x) {
      case Sel s:
        final nf = _substCopy(s.flag, repl);
        final non = _substCopy(s.on, repl);
        final noff = _substCopy(s.off, repl);
        if (identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)) return s;
        return Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
      case Call c:
        var changed = false;
        final pos = [
          for (final p in c.pos)
            () {
              final np = _substCopy(p, repl);
              if (!identical(np, p)) changed = true;
              return np;
            }(),
        ];
        final named = <String, X>{};
        for (final e in c.named.entries) {
          final nv = _substCopy(e.value, repl);
          if (!identical(nv, e.value)) changed = true;
          named[e.key] = nv;
        }
        return changed ? c.rebuild(pos: pos, named: named) : c;
      case MapX m:
        var changed = false;
        final items = [
          for (final i in m.items)
            () {
              final ni = _substCopy(i, repl);
              if (!identical(ni, i)) changed = true;
              return ni;
            }(),
        ];
        return changed ? MapX(m.keys, items) : m;
      case TypedListX l:
        var changed = false;
        final items = [
          for (final i in l.items)
            () {
              final ni = _substCopy(i, repl);
              if (!identical(ni, i)) changed = true;
              return ni;
            }(),
        ];
        return changed ? TypedListX(l.elementType, items) : l;
      case ListX l:
        var changed = false;
        final items = [
          for (final i in l.items)
            () {
              final ni = _substCopy(i, repl);
              if (!identical(ni, i)) changed = true;
              return ni;
            }(),
        ];
        return changed ? ListX(items) : l;
      case Tok t:
        final nv = _substCopy(t.value, repl);
        return identical(nv, t.value) ? t : nv;
      case Named nm:
        final ni = _substCopy(nm.inner, repl);
        return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
      case Ref r:
        if (r.call != null) {
          final nc = _substCopy(r.call!, repl);
          if (identical(nc, r.call)) return r;
          return Ref(
            r.body,
            hint: r.hint,
            forced: r.forced,
            name: r.name,
            id: r.id,
            extractable: r.extractable,
            pinned: r.pinned,
            paintBoundary: r.paintBoundary,
          )..call = nc as Call;
        }
        final nb = _substCopy(r.body, repl);
        if (identical(nb, r.body)) return r;
        return Ref(
          nb,
          hint: r.hint,
          forced: r.forced,
          name: r.name,
          id: r.id,
          extractable: r.extractable,
          pinned: r.pinned,
          paintBoundary: r.paintBoundary,
        );
      case Fn f:
        final nb = _substCopy(f.body, repl);
        return identical(nb, f.body) ? f : Fn(f.params, nb);
      case Then t:
        final nt = _substCopy(t.target, repl);
        return identical(nt, t.target) ? t : Then(nt, t.suffix);
      case Pick p:
        var changed = false;
        final runs = [
          for (final (w, v) in p.runs)
            () {
              final nv = _substCopy(v, repl);
              if (!identical(nv, v)) changed = true;
              return (w, nv);
            }(),
        ];
        return changed ? Pick(runs, p.tokens) : p;
      case Cond c:
        final ni = _substCopy(c.item, repl);
        return identical(ni, c.item) ? c : c.withItem(ni);
      case ForX f:
        final nd = f.data == null ? null : _substCopy(f.data!, repl);
        final nb = _substCopy(f.body, repl);
        if (identical(nd, f.data) && identical(nb, f.body)) return f;
        return f.withParts(nd, nb);
      case RecordX r:
        var changed = false;
        final fields = [
          for (final (k, v) in r.fields)
            () {
              final nv = _substCopy(v, repl);
              if (!identical(nv, v)) changed = true;
              return (k, nv);
            }(),
        ];
        return changed ? RecordX(fields) : r;
      default:
        return x;
    }
  }

  /// Whether [x] already contains a folded `ForX` loop (never re-fold inline
  /// across a descendant `ForX` to avoid binder capture/shadowing).
  bool _containsForX(X x) => switch (x) {
    ForX _ => true,
    Call c => c.pos.any(_containsForX) || c.named.values.any(_containsForX),
    ListX l => l.items.any(_containsForX),
    Named nm => _containsForX(nm.inner),
    Ref r => r.call != null ? _containsForX(r.call!) : _containsForX(r.body),
    Fn f => _containsForX(f.body),
    Then t => _containsForX(t.target),
    Pick p => p.runs.any((r) => _containsForX(r.$2)),
    Cond c => _containsForX(c.item),
    RecordX r => r.fields.any((f) => _containsForX(f.$2)),
    _ => false,
  };

  /// Collects any `ForX` binder names nested inside [x] so enclosing loops
  /// never shadow a descendant binder.
  Set<String> _descendantBinders(X x) {
    final out = <String>{};
    void walk(X n) {
      switch (n) {
        case ForX f:
          if (f.binder.isNotEmpty) out.add(f.binder);
          if (f.indexBinder != null && f.indexBinder!.isNotEmpty) out.add(f.indexBinder!);
          if (f.data != null) walk(f.data!);
          walk(f.body);
        case Call c:
          c.pos.forEach(walk);
          c.named.values.forEach(walk);
        case ListX l:
          l.items.forEach(walk);
        case Named nm:
          walk(nm.inner);
        case Ref r:
          walk(r.call ?? r.body);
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
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v);
          }
        default:
      }
    }

    walk(x);
    return out;
  }

  /// Main Stage-7 repeat-loop pass: folds contiguous sibling runs in `_tree` and
  /// every extracted `_Def.body`.
  void _foldRepeats({bool postState = false, _Def? shared}) {
    final byName = {..._sharedCalls, for (final d in _defs) d.name: d};
    final expandedMemo = Expando<int>();
    final takenData = _libraryReservedNames();

    final dataByContent = <String, String>{
      for (final dd in _dataDecls) '${dd.elementType}\u001E${dd.items.map(_exprKey).join('\u001F')}': dd.name,
    };

    String? hoistData(
      String widgetName,
      String? sectionPrefix,
      String elemType,
      List<X> rows,
      List<(String, String)> columns,
    ) {
      if (shared != null) return null;
      final contentKey = '$elemType\u001E${rows.map(_exprKey).join('\u001F')}';
      if (dataByContent[contentKey] case final existing?) return existing;
      final def = byName[widgetName]!;
      final sources = _crossSources[widgetName]?.nodes ?? def.sources;
      String? repeatCand;
      final repNames = <String>{
        for (final src in sources)
          if ((src.component?.repeat ?? src.parent?.component?.repeat) case final rep?)
            if (Emitter._words(rep) case final w? when _isLegalRecordField(w)) '_$w',
      };
      if (repNames.length == 1) repeatCand = repNames.single;
      final base = _pluralDataName(widgetName, null);
      final prefixed = sectionPrefix == null ? null : _pluralDataName(widgetName, sectionPrefix);
      String? name;
      for (final cand in [?repeatCand, ?base, ?prefixed]) {
        if (!takenData.contains(cand) && !tokens.isTaken(cand)) {
          name = cand;
          break;
        }
      }
      if (name == null && (repeatCand ?? base) != null) {
        final fallbackBase = repeatCand ?? base!;
        for (var s = 1; s <= 52; s++) {
          final cand = '$fallbackBase${Emitter._alphaSuffix(s)}';
          if (cand.length <= 36 && !takenData.contains(cand) && !tokens.isTaken(cand)) {
            name = cand;
            break;
          }
        }
      }
      if (name == null) return null;
      takenData.add(name);
      final colSchemas =
          columns.length == 1 &&
              rows.isNotEmpty &&
              rows.first is RecordX &&
              def.recordFields[columns.single.$1] != null
          ? def.recordFields[columns.single.$1]!
          : [for (final (key, type) in columns) (key, type, def.roles[key] ?? key)];
      _dataDecls.add(_DataDecl(name, elemType, rows, colSchemas, sources));
      dataByContent[contentKey] = name;
      return name;
    }

    String? hoistAnonData(
      String baseWord,
      String? sectionPrefix,
      String elemType,
      List<X> rows,
      List<(String, String, String)> colSchemas,
    ) {
      if (shared != null) return null;
      final contentKey = '$elemType\u001E${rows.map(_exprKey).join('\u001F')}';
      if (dataByContent[contentKey] case final existing?) return existing;
      final base = '_$baseWord';
      final prefixed = sectionPrefix == null || sectionPrefix.isEmpty
          ? null
          : '_$sectionPrefix${baseWord[0].toUpperCase()}${baseWord.substring(1)}';
      String? name;
      for (final cand in [?prefixed, base]) {
        if (cand.length <= 36 && !takenData.contains(cand) && !tokens.isTaken(cand)) {
          name = cand;
          break;
        }
      }
      if (name == null) {
        for (var s = 1; s <= 52; s++) {
          final cand = '$base${Emitter._alphaSuffix(s)}';
          if (cand.length <= 36 && !takenData.contains(cand) && !tokens.isTaken(cand)) {
            name = cand;
            break;
          }
        }
      }
      if (name == null) return null;
      takenData.add(name);
      _dataDecls.add(_DataDecl(name, elemType, rows, colSchemas, const []));
      dataByContent[contentKey] = name;
      return name;
    }

    void visit(X x, _Def? enclosingDef, Set<String> bound, String? section) {
      if (shared != null && shared.subst.containsKey(x)) return;
      switch (x) {
        case Ref r:
          if (r.call != null) return;
          final n = _refNode[r];
          final nextSection = n == null ? section : (_structName(n) ?? section);
          visit(r.body, enclosingDef, bound, nextSection);
        case Call c:
          for (final p in c.pos) {
            visit(p, enclosingDef, bound, section);
          }
          for (final e in c.named.entries) {
            final v = e.value;
            if (e.key == 'children' &&
                v is ListX &&
                v is! MapX &&
                v.items.length >= 2 &&
                (enclosingDef == null || !enclosingDef.subst.containsKey(v))) {
              _foldChildrenList(
                v,
                byName,
                enclosingDef,
                bound,
                section,
                hoistData,
                hoistAnonData,
                expandedMemo,
                parentCallName: c.name,
                postState: postState,
              );
            }
            visit(v, enclosingDef, bound, section);
          }
        case ListX l:
          for (final item in l.items) {
            visit(item, enclosingDef, bound, section);
          }
        case Named nm:
          visit(nm.inner, enclosingDef, bound, section);
        case Fn f:
          visit(f.body, enclosingDef, bound, section);
        case Then t:
          visit(t.target, enclosingDef, bound, section);
        case Pick p:
          for (final (_, v) in p.runs) {
            visit(v, enclosingDef, bound, section);
          }
        case Cond c:
          visit(c.item, enclosingDef, bound, section);
        case ForX f:
          final nextBound = {
            ...bound,
            if (f.binder.isNotEmpty) f.binder,
            if (f.indexBinder != null && f.indexBinder!.isNotEmpty) f.indexBinder!,
          };
          visit(f.body, enclosingDef, nextBound, section);
        default:
      }
    }

    final prevExpandedDefs = _expandedDefsByName;
    _expandedDefsByName = byName;
    try {
      if (shared == null) visit(_tree!, null, const {}, null);
      for (final d in shared == null ? _defs : [shared]) {
        final paramBound = {for (final (p, _) in d.params) p};
        visit(d.body, d, paramBound, null);
      }
    } finally {
      _expandedDefsByName = prevExpandedDefs;
    }
  }

  void _foldChildrenList(
    ListX list,
    Map<String, _Def> byName,
    _Def? enclosingDef,
    Set<String> bound,
    String? section,
    String? Function(
      String widgetName,
      String? sectionPrefix,
      String elemType,
      List<X> rows,
      List<(String, String)> columns,
    )
    hoistData,
    String? Function(
      String baseWord,
      String? sectionPrefix,
      String elemType,
      List<X> rows,
      List<(String, String, String)> colSchemas,
    )
    hoistAnonData,
    Expando<int> expandedMemo, {
    String? parentCallName,
    bool postState = false,
  }) {
    final items = list.items;
    final out = <X>[];
    var changed = false;
    var i = 0;

    bool isNeutralizableOuterWrapper(Call w) =>
        w.pos.isEmpty &&
        w.named['key'] == null &&
        ((w.name == 'Padding' && w.named.keys.every((k) => k == 'padding' || k == 'child')) ||
            (w.name == 'DecoratedBox' &&
                w.named['position'] == null &&
                w.named.keys.every((k) => k == 'decoration' || k == 'child')));

    while (i < items.length) {
      // Priority 1: contiguous run of >= 2 calls to the same extracted `_Def`
      // (also allowing a trailing `last-child` item that omits a single outer
      // `Padding`/`DecoratedBox` wrapper when `len >= 3`).
      final firstDef = _unwrapDefCall(items[i], byName, enclosingDef: enclosingDef);
      if (firstDef != null) {
        final runCalls = <Call>[firstDef.call];
        var j = i + 1;
        while (j < items.length) {
          final next = _unwrapDefCall(items[j], byName, enclosingDef: enclosingDef);
          if (next == null || !identical(next.def, firstDef.def) || next.wrap.sig != firstDef.wrap.sig) break;
          runCalls.add(next.call);
          j++;
        }
        // Check if 1 trailing bare call to the same `_Def` omits an outer
        // `Padding`/`DecoratedBox` wrapper (`last-child` border/margin drop).
        if (runCalls.length >= 2 &&
            j < items.length &&
            firstDef.wrap.wrappers.length == 1 &&
            isNeutralizableOuterWrapper(firstDef.wrap.wrappers.single)) {
          final tail = _unwrapDefCall(items[j], byName, enclosingDef: enclosingDef);
          if (tail != null && identical(tail.def, firstDef.def) && tail.wrap.wrappers.isEmpty) {
            final allCalls = [...runCalls, tail.call];
            final allOrig = items.sublist(i, j + 1);
            final bareFold = _tryFoldDefRun(
              firstDef.def,
              _WrapSpec('', const []),
              allCalls,
              allCalls,
              enclosingDef,
              bound,
              section,
              hoistData,
            );
            if (bareFold != null && bareFold.count == null && bareFold.countExpr == null && bareFold.data != null) {
              final w = firstDef.wrap.wrappers.single;
              final idxBound = {...bound, bareFold.binder, ..._descendantBinders(bareFold.body)};
              final idxName = _pickIndexBinder(idxBound);
              if (idxName != null) {
                final cond = Param('$idxName < ${allCalls.length - 1}');
                final wrappedBody = w.name == 'Padding'
                    ? Call(
                        'Padding',
                        named: {
                          'padding': Sel('', cond, w.named['padding']!, const Lit('EdgeInsets.zero')),
                          'child': bareFold.body,
                        },
                        ctorConst: false,
                      )
                    : Call(
                        'DecoratedBox',
                        named: {
                          'decoration': Sel('', cond, w.named['decoration']!, Call('BoxDecoration')),
                          'child': bareFold.body,
                        },
                        ctorConst: false,
                      );
                final indexedLoop = ForX(bareFold.binder, bareFold.data, wrappedBody, indexBinder: idxName);
                // Reconstruct per-row envs from `bareFold` to run Expansion Oracle.
                final okOracle = _verifyDefIndexedWrap(
                  indexedLoop,
                  allOrig,
                  firstDef.def,
                  allCalls,
                  bareFold.binder,
                  enclosingDef: enclosingDef,
                );
                if (okOracle) {
                  out.add(indexedLoop);
                  changed = true;
                  i = j + 1;
                  continue;
                }
              }
            }
          }
        }
        if (runCalls.length >= 2) {
          final folded = _tryFoldDefRun(
            firstDef.def,
            firstDef.wrap,
            runCalls,
            items.sublist(i, j),
            enclosingDef,
            bound,
            section,
            hoistData,
          );
          if (folded != null) {
            out.add(folded);
            changed = true;
            i = j;
            continue;
          }
          for (var k = i; k < j; k++) {
            out.add(items[k]);
          }
          i = j;
          continue;
        }
        // Single wrapped `_Def` call (e.g. `Positioned(top: 76, child: _Hour(...))`):
        // fall through to Priority 2 so runs with varying wrapper properties fold cleanly.
      }

      // Priority 1b: interleaved divider + extracted `_Def` pairs (`[D, A1, D, A2, ...]`)
      // folded into `for (final item in data) ...[D, A(item)]`.
      if (i + 3 < items.length) {
        final sep = items[i];
        final firstPaired = _unwrapDefCall(items[i + 1], byName, enclosingDef: enclosingDef);
        if (firstPaired != null &&
            sep is! Cond &&
            sep is! ForX &&
            sep is! Pick &&
            !_containsForX(sep) &&
            !_hasUniqueIdentity(sep)) {
          final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
          final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
          final sepKey = _exprKey(sep, subst: subst, owners: owners);
          final sepCall = _unwrapDefCall(sep, byName, enclosingDef: enclosingDef);
          // Only treat `sep` as a divider when it is not itself the same `_Def` as the paired item.
          if (sepCall == null || !identical(sepCall.def, firstPaired.def)) {
            final runCalls = <Call>[firstPaired.call];
            final callItems = <X>[items[i + 1]];
            var j = i + 2;
            while (j + 1 < items.length) {
              if (_exprKey(items[j], subst: subst, owners: owners) != sepKey) break;
              final next = _unwrapDefCall(items[j + 1], byName, enclosingDef: enclosingDef);
              if (next == null || !identical(next.def, firstPaired.def) || next.wrap.sig != firstPaired.wrap.sig) {
                break;
              }
              runCalls.add(next.call);
              callItems.add(items[j + 1]);
              j += 2;
            }
            if (runCalls.length >= 2) {
              final folded = _tryFoldDefRun(
                firstPaired.def,
                firstPaired.wrap,
                runCalls,
                callItems,
                enclosingDef,
                bound,
                section,
                hoistData,
              );
              if (folded != null) {
                out.add(folded.withParts(folded.data, ListX([sep, folded.body])));
                changed = true;
                i = j;
                continue;
              }
            }
          }
        }
      }

      // Priority 2: contiguous run of unextracted sibling subtrees with identical
      // skeleton (plus uniform `TableRow` lists and relaxed 1-2 outlier wrappers).
      final foldedAnon = _tryFoldAnonymousRun(
        items,
        i,
        byName,
        enclosingDef,
        bound,
        expandedMemo,
        parentCallName: parentCallName,
        section: section,
        hoistAnonData: hoistAnonData,
        postState: postState,
      );
      if (foldedAnon != null) {
        out.add(foldedAnon.loop);
        changed = true;
        i = foldedAnon.nextIndex;
        continue;
      }

      // Priority 2b: interleaved divider + unextracted sibling pairs (`[D, row1, D, row2, ...]`).
      if (i + 3 < items.length) {
        final sep = items[i];
        if (sep is! Cond && sep is! ForX && sep is! Pick && !_containsForX(sep) && !_hasUniqueIdentity(sep)) {
          final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
          final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
          final sepKey = _exprKey(sep, subst: subst, owners: owners);
          if (_exprKey(items[i + 2], subst: subst, owners: owners) == sepKey) {
            final oddItems = <X>[];
            var j = i;
            while (j + 1 < items.length && _exprKey(items[j], subst: subst, owners: owners) == sepKey) {
              oddItems.add(items[j + 1]);
              j += 2;
            }
            if (oddItems.length >= 2) {
              final foldedOdd = _tryFoldAnonymousRun(
                oddItems,
                0,
                byName,
                enclosingDef,
                bound,
                expandedMemo,
                postState: postState,
              );
              if (foldedOdd != null && foldedOdd.nextIndex >= 2) {
                out.add(foldedOdd.loop.withParts(foldedOdd.loop.data, ListX([sep, foldedOdd.loop.body])));
                changed = true;
                i += foldedOdd.nextIndex * 2;
                continue;
              }
            }
          }
        }
      }

      // Priority 2c: stride-k contiguous `TableBox` row tuples (`[TableBand(row: r), TableSlot(row: r, ...), ...]`).
      if (parentCallName == 'TableBox') {
        final foldedRows = _tryFoldTableBoxRows(
          items,
          i,
          byName,
          enclosingDef,
          bound,
          expandedMemo,
          postState: postState,
        );
        if (foldedRows != null) {
          out.add(foldedRows.loop);
          changed = true;
          i = foldedRows.nextIndex;
          continue;
        }
      }

      out.add(items[i]);
      i++;
    }

    // Second pass: fold contiguous stride-2 `[A_i, ForX_i]` pairs (e.g. row
    // headers paired with folded row cell loops) into a nested `for` loop.
    if (out.length >= 4 && out.any((x) => x is ForX && x.count == null && x.countExpr == null && x.data is TypedListX)) {
      if (_foldStride2ForPairs(out, enclosingDef, bound, expandedMemo, postState: postState)) {
        changed = true;
      }
    }

    if (changed) {
      items
        ..clear()
        ..addAll(out);
    }
  }

  /// Second-pass stride-2 `[A_i, ForX_i]` folder: collapses `>= 3` contiguous
  /// pairs of a repeating header widget `A_i` followed by an identical-template
  /// `ForX_i` into a single nested `for (final row in ...) ...[A(row), for (final cell in row.items) B(cell)]`.
  bool _foldStride2ForPairs(
    List<X> items,
    _Def? enclosingDef,
    Set<String> bound,
    Expando<int> expandedMemo, {
    bool postState = false,
  }) {
    final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
    final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
    final out = <X>[];
    var changed = false;
    var i = 0;

    ({String sig, List<_Leaf> leaves, List<String?> innerCalls})? measureHeader(X item) {
      if (item is Cond || item is ForX || item is Pick || item is Lit || item is Param || item is Tap) {
        return null;
      }
      if (_expanded(item, expandedMemo) > 2000 || _containsForX(item) || _hasUniqueIdentity(item)) return null;
      final prevSlots = _slots, prevRenames = _renames;
      final prevWalkLen = _walkIn.length;
      _slots = {};
      _renames = null;
      final sig = StringBuffer();
      final leaves = <_Leaf>[];
      try {
        _walk(item, sig, leaves, '');
        if (_slots!.isNotEmpty) return null;
      } finally {
        _slots = prevSlots;
        _renames = prevRenames;
        while (_walkIn.length > prevWalkLen) {
          _walkIn.removeLast();
        }
      }
      return (sig: sig.toString(), leaves: leaves, innerCalls: _innerRefCalls(item));
    }

    bool eligibleInnerLoop(X x) =>
        x is ForX &&
        x.count == null &&
        x.countExpr == null &&
        x.binder.isNotEmpty &&
        x.data is TypedListX &&
        !_hasUniqueIdentity(x) &&
        !(postState && _hasUniqueIdentity(x.body));

    while (i < items.length) {
      if (i + 3 < items.length && eligibleInnerLoop(items[i + 1])) {
        final f0 = items[i + 1] as ForX;
        final d0 = f0.data! as TypedListX;
        final bodyKey0 = _exprKey(f0.body, subst: subst, owners: owners);
        final h0 = measureHeader(items[i]);
        if (h0 != null) {
          final headers = <X>[items[i]];
          final loops = <ForX>[f0];
          final headerLeaves = <List<_Leaf>>[h0.leaves];
          var j = i + 2;
          while (j + 1 < items.length) {
            final candF = items[j + 1];
            if (!eligibleInnerLoop(candF)) break;
            final fk = candF as ForX;
            final dk = fk.data! as TypedListX;
            if (fk.binder != f0.binder ||
                dk.elementType != d0.elementType ||
                _exprKey(fk.body, subst: subst, owners: owners) != bodyKey0) {
              break;
            }
            final hk = measureHeader(items[j]);
            if (hk == null || hk.sig != h0.sig || hk.leaves.length != h0.leaves.length) break;
            if (hk.innerCalls.length != h0.innerCalls.length) break;
            var sameCalls = true;
            for (var c = 0; c < h0.innerCalls.length; c++) {
              if (hk.innerCalls[c] != h0.innerCalls[c]) {
                sameCalls = false;
                break;
              }
            }
            if (!sameCalls) break;
            var sameMeta = true;
            for (var k = 0; k < h0.leaves.length; k++) {
              if (hk.leaves[k].type != h0.leaves[k].type || hk.leaves[k].role != h0.leaves[k].role) {
                sameMeta = false;
                break;
              }
            }
            if (!sameMeta) break;
            headers.add(items[j]);
            loops.add(fk);
            headerLeaves.add(hk.leaves);
            j += 2;
          }

          if (headers.length >= 3 || (headers.length >= 2 && _uiWidgetCount(f0.body) >= 3)) {
            final folded = _buildStride2NestedLoop(
              headers,
              loops,
              headerLeaves,
              enclosingDef,
              bound,
            );
            if (folded != null) {
              out.add(folded);
              changed = true;
              i = j;
              continue;
            }
          }
        }
      }
      out.add(items[i]);
      i++;
    }

    if (changed) {
      items
        ..clear()
        ..addAll(out);
    }
    return changed;
  }

  /// Whether [x] (or its enclosing `_Def.subst` replacement) contains a Dart
  /// null-assertion operator (`!`), which must never be eagerly hoisted out of
  /// a conditional arm into a `ForX.data` list literal.
  static bool _hasNullAssert(X x, [Map<X, X>? subst]) {
    final seen = Set<X>.identity();
    bool walk(X node) {
      if (!seen.add(node)) return false;
      final eff = subst?[node] ?? node;
      if (!identical(eff, node) && walk(eff)) return true;
      switch (eff) {
        case Then t:
          if (t.suffix.startsWith('!')) return true;
          return walk(t.target);
        case Param p:
          return p.name.contains('!');
        case Lit l:
          return !l.k && RegExp(r'\b[a-zA-Z_]\w*\s*!(?!=)').hasMatch(l.code);
        default:
          var found = false;
          eff.visitChildren((c) {
            if (!found && walk(c)) found = true;
          });
          return found;
      }
    }

    return walk(x);
  }

  ForX? _buildStride2NestedLoop(
    List<X> headers,
    List<ForX> loops,
    List<List<_Leaf>> headerLeaves,
    _Def? enclosingDef,
    Set<String> bound,
  ) {
    const scalarTypes = {'String', 'Color', 'TextStyle', 'bool', 'double', 'int', 'Size', 'IconData', 'EdgeInsets'};
    final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
    final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
    final firstH = headers.first;
    final f0 = loops.first;
    final d0 = f0.data! as TypedListX;
    final l0List = headerLeaves.first;

    final differ = <int>[];
    for (var k = 0; k < l0List.length; k++) {
      final l0 = l0List[k];
      final k0 = _exprKey(l0.x, subst: subst, owners: owners);
      var varies = false;
      for (var r = 1; r < headerLeaves.length; r++) {
        if (_exprKey(headerLeaves[r][k].x, subst: subst, owners: owners) != k0) {
          varies = true;
          break;
        }
      }
      if (!varies) continue;
      if (!scalarTypes.contains(l0.type) || l0.role == 'id') return null;
      if (enclosingDef != null && touches(l0.x, enclosingDef.subst)) return null;
      if (headerLeaves.any((ls) => _hasNullAssert(ls[k].x, subst))) return null;
      if (!touches(firstH, {l0.x: const Param('_')})) return null;
      differ.add(k);
    }

    final seriesGroups = <List<int>>[];
    final seriesIdx = <String, int>{};
    for (final k in differ) {
      final l0 = l0List[k];
      final sk =
          '${l0.type}::${[for (final ls in headerLeaves) _exprKey(ls[k].x, subst: subst, owners: owners)].join('|||')}';
      if (seriesIdx[sk] case final gi?) {
        seriesGroups[gi].add(k);
      } else {
        seriesIdx[sk] = seriesGroups.length;
        seriesGroups.add([k]);
      }
    }
    if (seriesGroups.length > 3) return null;

    final colNames = <int, String>{};
    final usedCols = <String>{};
    final roleCounts = <String, int>{};
    for (var gi = 0; gi < seriesGroups.length; gi++) {
      final r = l0List[seriesGroups[gi].first].role;
      roleCounts[r] = (roleCounts[r] ?? 0) + 1;
    }
    for (var gi = 0; gi < seriesGroups.length; gi++) {
      final k = seriesGroups[gi].first;
      final role = l0List[k].role;
      String? chosen;
      if (roleCounts[role]! > 1 || !_isLegalRecordField(role) || usedCols.contains(role)) {
        for (final c in _paramNames([for (final ls in headerLeaves) ls[k]], role)) {
          if (c.length <= 28 &&
              _isLegalRecordField(c) &&
              !usedCols.contains(c) &&
              !RegExp(r'\d+$').hasMatch(c)) {
            chosen = c;
            break;
          }
        }
      }
      var fieldName = chosen ?? role;
      if (!_isLegalRecordField(fieldName) || usedCols.contains(fieldName) || RegExp(r'\d+$').hasMatch(fieldName)) {
        final baseField = fieldName.replaceFirst(RegExp(r'\d+$'), '');
        if (_isLegalRecordField(baseField)) {
          for (var s = 1; s <= 52; s++) {
            final cand = '$baseField${Emitter._alphaSuffix(s)}';
            if (cand.length <= 28 && _isLegalRecordField(cand) && !usedCols.contains(cand)) {
              fieldName = cand;
              break;
            }
          }
        }
      }
      if (!_isLegalRecordField(fieldName) || usedCols.contains(fieldName) || RegExp(r'\d+$').hasMatch(fieldName)) {
        return null;
      }
      usedCols.add(fieldName);
      colNames[gi] = fieldName;
    }

    String? itemsField;
    for (final cand in const ['items', 'cells', 'values', 'entries', 'rows']) {
      if (!usedCols.contains(cand) && _isLegalRecordField(cand)) {
        itemsField = cand;
        break;
      }
    }
    if (itemsField == null) return null;

    final forbiddenBinders = {
      ...bound,
      f0.binder,
      ..._descendantBinders(firstH),
      ..._descendantBinders(f0.body),
    };
    final rowBinder = _pickBinder('row', forbiddenBinders);
    if (rowBinder == null) return null;

    final repl = Map<X, X>.identity();
    for (var gi = 0; gi < seriesGroups.length; gi++) {
      final param = Param('$rowBinder.${colNames[gi]!}');
      for (final k in seriesGroups[gi]) {
        repl[l0List[k].x] = param;
      }
    }
    final headerTemplate = _substCopy(firstH, repl);
    final innerLoop = ForX(f0.binder, Param('$rowBinder.$itemsField'), f0.body);
    final bodyList = ListX([headerTemplate, innerLoop]);
    final innerListType = 'List<${d0.elementType}>';
    final recordParts = [
      for (var gi = 0; gi < seriesGroups.length; gi++) '${l0List[seriesGroups[gi].first].type} ${colNames[gi]!}',
      '$innerListType $itemsField',
    ];
    final outerRecordType = '({${recordParts.join(', ')}})';
    final outerRows = <X>[
      for (var r = 0; r < headers.length; r++)
        RecordX([
          for (var gi = 0; gi < seriesGroups.length; gi++) (colNames[gi]!, headerLeaves[r][seriesGroups[gi].first].x),
          (itemsField, ListX((loops[r].data! as TypedListX).items)),
        ]),
    ];
    final nestedLoop = ForX(rowBinder, TypedListX(outerRecordType, outerRows), bodyList);

    // Symbolic Expansion Oracle verification for every (header_r, loop_r) pair.
    for (var r = 0; r < headers.length; r++) {
      final env = <String, X>{
        for (var gi = 0; gi < seriesGroups.length; gi++)
          '$rowBinder.${colNames[gi]!}': headerLeaves[r][seriesGroups[gi].first].x,
        '$rowBinder.$itemsField': loops[r].data!,
      };
      final gotH = _expandedKey(headerTemplate, subst: subst, env: env, owners: owners);
      final expH = _expandedKey(headers[r], subst: subst, owners: owners);
      if (gotH != expH) return null;
      final gotF = _expandedKey(innerLoop, subst: subst, env: env, owners: owners);
      final expF = _expandedKey(loops[r], subst: subst, owners: owners);
      if (gotF != expF) return null;
    }
    return nestedLoop;
  }

  /// Folds a contiguous run of `>= 2` calls to [def] (wrapped in [wrap]).
  ForX? _tryFoldDefRun(
    _Def def,
    _WrapSpec wrap,
    List<Call> runCalls,
    List<X> originalItems,
    _Def? enclosingDef,
    Set<String> bound,
    String? section,
    String? Function(
      String widgetName,
      String? sectionPrefix,
      String elemType,
      List<X> rows,
      List<(String, String)> columns,
    )
    hoistData,
  ) {
    final firstItem = originalItems.first;
    // Required params must appear on every call; optional nullable params default to `null`.
    X callArg(Call c, String pName) => c.named[pName] ?? const Lit('null');
    for (final (pName, pType) in def.params) {
      if (!pType.endsWith('?') && runCalls.any((c) => !c.named.containsKey(pName))) return null;
    }

    final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
    final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
    final varying = <(String, String)>[];
    for (final (pName, pType) in def.params) {
      final firstKey = _exprKey(callArg(runCalls.first, pName), subst: subst, owners: owners);
      if (runCalls.skip(1).any((c) => _exprKey(callArg(c, pName), subst: subst, owners: owners) != firstKey)) {
        varying.add((pName, pType));
      }
    }

    // 0 varying params: exact-count repetition when safe (no unique keys/taps/state owners).
    if (varying.isEmpty) {
      if (_hasUniqueIdentity(firstItem) || _hasUniqueIdentity(def.body)) return null;
      final loop = ForX.repeat(runCalls.length, firstItem);
      final envs = List<Map<String, X>>.filled(runCalls.length, const {});
      if (!_verifyForExpansion(loop, originalItems, envs, enclosingDef: enclosingDef)) {
        if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
          stderr.writeln('ORACLE DECLINED def-repeat ${page.id}: ${def.name}');
        }
        return null;
      }
      return loop;
    }

    final touchesDef =
        enclosingDef != null &&
        (enclosingDef.owners.isNotEmpty ||
            runCalls.any((c) => c.named.values.any((v) => touches(v, enclosingDef.subst))));

    final allBound = {...bound, ..._descendantBinders(firstItem)};

    // 1 varying param: plain typed scalar list (no record wrapper needed).
    if (varying.length == 1) {
      final (pName, pType) = varying.single;
      final binder = _pickBinder(pName, allBound);
      if (binder == null) return null;
      final rows = [for (final c in runCalls) callArg(c, pName)];
      final call = Call(
        def.name,
        named: {
          for (final (k, kt) in def.params)
            if (k == pName || !(kt.endsWith('?') && !runCalls.first.named.containsKey(k)))
              k: k == pName ? Param(binder) : callArg(runCalls.first, k),
        },
      );
      final body = wrap.wrap(call);
      final envs = [for (final r in rows) {binder: r}];
      final probe = ForX(binder, TypedListX(pType, rows), body);
      if (!_verifyForExpansion(probe, originalItems, envs, enclosingDef: enclosingDef)) {
        if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
          stderr.writeln('ORACLE DECLINED def-for(1) ${page.id}: ${def.name}');
        }
        return null;
      }
      final canHoist = !touchesDef && rows.every(_isHoistableConst);
      X dataX;
      if (canHoist) {
        final hoisted = hoistData(def.name, section, pType, rows, varying);
        dataX = hoisted != null ? Lit(hoisted, k: false) : TypedListX(pType, rows);
      } else {
        dataX = TypedListX(pType, rows);
      }
      return ForX(binder, dataX, body);
    }

    // 2+ varying params: immutable typed Dart record list.
    // Folding only 2 unwrapped calls with multiple varying fields adds record-type boilerplate
    // larger than keeping the 2 direct calls.
    if (runCalls.length < 3 && wrap.wrappers.isEmpty) return null;
    if (varying.any((p) => !_isLegalRecordField(p.$1))) return null;
    final binder = _pickBinder(def.name, allBound);
    if (binder == null) return null;
    final recordType = '({${varying.map((p) => '${p.$2} ${p.$1}').join(', ')}})';
    final rows = <X>[
      for (final c in runCalls) RecordX([for (final (pName, _) in varying) (pName, callArg(c, pName))]),
    ];
    final varyingNames = {for (final (pName, _) in varying) pName};
    final call = Call(
      def.name,
      named: {
        for (final (k, kt) in def.params)
          if (varyingNames.contains(k) || !(kt.endsWith('?') && !runCalls.first.named.containsKey(k)))
            k: varyingNames.contains(k) ? Param('$binder.$k') : callArg(runCalls.first, k),
      },
    );
    final body = wrap.wrap(call);
    final envs = [
      for (final c in runCalls) {for (final (pName, _) in varying) '$binder.$pName': callArg(c, pName)},
    ];
    final probe = ForX(binder, TypedListX(recordType, rows), body);
    if (!_verifyForExpansion(probe, originalItems, envs, enclosingDef: enclosingDef)) {
      if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
        stderr.writeln('ORACLE DECLINED def-for(${varying.length}) ${page.id}: ${def.name}');
      }
      return null;
    }
    final canHoist = !touchesDef && rows.every(_isHoistableConst);
    X dataX;
    if (canHoist) {
      final hoisted = hoistData(def.name, section, recordType, rows, varying);
      dataX = hoisted != null ? Lit(hoisted, k: false) : TypedListX(recordType, rows);
    } else {
      dataX = TypedListX(recordType, rows);
    }
    return ForX(binder, dataX, body);
  }

  String? _pickIndexBinder(Set<String> bound) {
    for (final cand in const ['i', 'idx', 'index', 'k', 'n']) {
      if (_isLegalRecordField(cand) && !bound.contains(cand) && !tokens.isTaken(cand)) {
        return cand;
      }
    }
    return null;
  }

  /// Verifies an indexed wrapper around a folded `_Def` loop against all
  /// [originalItems] using the Expansion Oracle.
  bool _verifyDefIndexedWrap(
    ForX loop,
    List<X> originalItems,
    _Def def,
    List<Call> runCalls,
    String binder, {
    _Def? enclosingDef,
  }) {
    X callArg(Call c, String pName) => c.named[pName] ?? const Lit('null');
    final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
    final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
    final varying = <(String, String)>[];
    for (final (pName, pType) in def.params) {
      final firstKey = _exprKey(callArg(runCalls.first, pName), subst: subst, owners: owners);
      if (runCalls.skip(1).any((c) => _exprKey(callArg(c, pName), subst: subst, owners: owners) != firstKey)) {
        varying.add((pName, pType));
      }
    }
    final List<Map<String, X>> envs;
    if (varying.isEmpty) {
      envs = List<Map<String, X>>.filled(runCalls.length, const {});
    } else if (varying.length == 1) {
      final pName = varying.single.$1;
      envs = [for (final c in runCalls) {binder: callArg(c, pName)}];
    } else {
      envs = [
        for (final c in runCalls) {for (final (pName, _) in varying) '$binder.$pName': callArg(c, pName)},
      ];
    }
    return _verifyForExpansion(loop, originalItems, envs, enclosingDef: enclosingDef);
  }

  /// Builds a clean index predicate for [idxName] that is `true` on the majority
  /// indices and `false` on [outliers] (length 1 or 2) in a run of length [len].
  static String _indexMajorityCond(String idxName, List<int> outliers, int len) {
    if (outliers.length == 1) {
      final k = outliers.single;
      if (k == len - 1) return '$idxName < ${len - 1}';
      if (k == 0) return '$idxName > 0';
      return '$idxName != $k';
    }
    return '$idxName != ${outliers[0]} && $idxName != ${outliers[1]}';
  }

  /// Tries to fold a contiguous run of unextracted sibling items starting at [start]
  /// into an inline (or hoisted `const _rows` for `TableRow`s) collection-`for`
  /// loop, supporting uniform `TableRow` lists and relaxed 1–2 outlier
  /// wrapper/border/margin diffs (e.g. `:last-child` / `:first-child`).
  ({ForX loop, int nextIndex})? _tryFoldAnonymousRun(
    List<X> items,
    int start,
    Map<String, _Def> byName,
    _Def? enclosingDef,
    Set<String> bound,
    Expando<int> expandedMemo, {
    String? parentCallName,
    String? section,
    String? Function(
      String baseWord,
      String? sectionPrefix,
      String elemType,
      List<X> rows,
      List<(String, String, String)> colSchemas,
    )?
    hoistAnonData,
    bool postState = false,
  }) {
    final firstRaw = items[start];
    if (firstRaw is Cond || firstRaw is ForX || firstRaw is Pick || firstRaw is Lit || firstRaw is Param || firstRaw is Tap) {
      return null;
    }
    if (_expanded(firstRaw, expandedMemo) > 4000 || _containsForX(firstRaw)) return null;
    if (postState && _hasUniqueIdentity(firstRaw)) return null;

    final subst = enclosingDef != null && enclosingDef.subst.isNotEmpty ? enclosingDef.subst : null;
    final owners = enclosingDef != null && enclosingDef.owners.isNotEmpty ? enclosingDef.owners : null;
    final isTable = parentCallName == 'Table';

    ({String sig, List<_Leaf> leaves, List<String?> innerCalls})? measure(X item) {
      if (item is Cond || item is ForX || item is Pick || item is Lit || item is Param || item is Tap) {
        return null;
      }
      final prevSlots = _slots, prevRenames = _renames, prevWalkDefs = _walkDefsByName;
      final prevWalkLen = _walkIn.length;
      _slots = {};
      _renames = null;
      _walkDefsByName = {for (final d in _defs) d.name: d};
      final sig = StringBuffer();
      final leaves = <_Leaf>[];
      try {
        _walk(item, sig, leaves, '');
        if (_slots!.isNotEmpty) return null; // State owners stay explicit unless extracted.
      } finally {
        _slots = prevSlots;
        _renames = prevRenames;
        _walkDefsByName = prevWalkDefs;
        while (_walkIn.length > prevWalkLen) {
          _walkIn.removeLast();
        }
      }
      return (sig: sig.toString(), leaves: leaves, innerCalls: _innerRefCalls(item));
    }

    bool sameMeasure(
      ({String sig, List<_Leaf> leaves, List<String?> innerCalls}) a,
      ({String sig, List<_Leaf> leaves, List<String?> innerCalls}) b,
    ) {
      if (a.sig != b.sig || a.leaves.length != b.leaves.length || a.innerCalls.length != b.innerCalls.length) {
        return false;
      }
      for (var c = 0; c < a.innerCalls.length; c++) {
        if (a.innerCalls[c] != b.innerCalls[c]) return false;
      }
      for (var k = 0; k < a.leaves.length; k++) {
        if (a.leaves[k].type != b.leaves[k].type || a.leaves[k].role != b.leaves[k].role) return false;
      }
      return true;
    }

    // Peel transparent inline `Ref` (`call == null`) only for inspecting outer
    // wrapper/TableRow/Container shape.
    X peelInline(X x) {
      var cur = x;
      while (cur is Ref && cur.call == null) {
        cur = cur.body;
      }
      return cur;
    }

    // Core folding engine given normalized [cores] (each matching structurally)
    // corresponding to [original] items, plus an optional lifted outer/arg
    // difference [extra] (for TableRow.decoration, outer Padding/DecoratedBox,
    // or Container.margin/decoration).
    ForX? foldCores(
      List<X> cores,
      List<X> original,
      List<List<_Leaf>> runLeaves, {
      required ({
        String kind, // 'tableRowDeco' | 'outerPadding' | 'outerDecorated' | 'containerArg'
        String? argName,
        String valueType,
        String fieldRole,
        List<X> values,
        X neutralVal,
        bool allowNullable,
      })?
      extra,
      ({int colIndex, List<X> values})? widgetCellSlot,
      required bool relaxed,
    }) {
      final len = cores.length;
      final firstCore = cores.first;
      final m0Leaves = runLeaves.first;
      final wCount = Emitter._widgets(original.first);
      if (relaxed && len < 3) return null;
      if (len < 3 && !(len >= 2 && wCount >= 4)) return null;
      if (widgetCellSlot != null && widgetCellSlot.values.any((v) => _hasNullAssert(v, subst))) return null;

      const scalarTypes = {
        'String',
        'Color',
        'TextStyle',
        'bool',
        'double',
        'int',
        'Size',
        'IconData',
        'EdgeInsets',
        'Decoration',
        'BoxDecoration',
      };
      bool isAllowedLeafType(String t) {
        if (scalarTypes.contains(t)) return true;
        if (t.endsWith('?') && scalarTypes.contains(t.substring(0, t.length - 1))) return true;
        // Typed value/tone records passed to extracted widgets (e.g. `({Color bg, Color fg})`).
        if (t.startsWith('({') && t.endsWith('})') && !t.contains('Widget') && !t.contains('Function')) {
          return true;
        }
        return false;
      }

      final differ = <int>[];
      for (var k = 0; k < m0Leaves.length; k++) {
        final l0 = m0Leaves[k];
        final k0 = _exprKey(l0.x, subst: subst, owners: owners);
        final varies = runLeaves.skip(1).any((ls) => _exprKey(ls[k].x, subst: subst, owners: owners) != k0);
        if (!varies) continue;
        if (!isAllowedLeafType(l0.type) || l0.role == 'id') return null;
        if (enclosingDef != null && touches(l0.x, enclosingDef.subst)) return null;
        if (runLeaves.any((ls) => _hasNullAssert(ls[k].x, subst))) return null;
        if (!touches(firstCore, {l0.x: const Param('_')})) return null;
        differ.add(k);
      }

      // Coalesce varying leaves that carry the exact same value series across
      // every item in the run.
      final seriesGroups = <List<int>>[];
      final seriesIdx = <String, int>{};
      for (final k in differ) {
        final l0 = m0Leaves[k];
        final sk =
            '${l0.type}::${[for (final ls in runLeaves) _exprKey(ls[k].x, subst: subst, owners: owners)].join('|||')}';
        if (seriesIdx[sk] case final gi?) {
          seriesGroups[gi].add(k);
        } else {
          seriesIdx[sk] = seriesGroups.length;
          seriesGroups.add([k]);
        }
      }

      // Check if an `EdgeInsets`/`Decoration`/`BoxDecoration` leaf series has
      // only 2 distinct values with 1–2 outlier indices (e.g. `:last-child`
      // zero margin/border) so we can represent it via index condition instead
      // of duplicating it into every row of the data table.
      const indexableStyleTypes = {'EdgeInsets', 'Decoration', 'BoxDecoration'};
      final indexedStyleGis = <int, ({List<int> outliers, X majX, X outX})>{};
      if (len >= 3) {
        for (var gi = 0; gi < seriesGroups.length; gi++) {
          final k0 = seriesGroups[gi].first;
          if (!indexableStyleTypes.contains(m0Leaves[k0].type)) continue;
          final byKey = <String, List<int>>{};
          for (var r = 0; r < len; r++) {
            final rk = _exprKey(runLeaves[r][k0].x, subst: subst, owners: owners);
            byKey.putIfAbsent(rk, () => []).add(r);
          }
          if (byKey.length != 2) continue;
          final entries = byKey.entries.toList()..sort((a, b) => a.value.length.compareTo(b.value.length));
          final minEntry = entries[0];
          final majEntry = entries[1];
          if (minEntry.value.length > 2 || majEntry.value.length < 2) continue;
          final majX = runLeaves[majEntry.value.first][k0].x;
          final outX = runLeaves[minEntry.value.first][k0].x;
          if (enclosingDef != null && (touches(majX, enclosingDef.subst) || touches(outX, enclosingDef.subst))) {
            continue;
          }
          indexedStyleGis[gi] = (outliers: minEntry.value, majX: majX, outX: outX);
        }
      }

      // Classify lifted `extra` (TableRow.decoration / optional outer wrapper / Container arg).
      // Modes: 'const' (all identical), 'indexed' (1-2 outliers), 'boolFlag' (2 vals, len>=4), 'col' (general column).
      String extraMode = 'none';
      List<int> extraOutliers = const [];
      X? extraMajX, extraOutX;
      String? extraBits;
      if (extra != null) {
        if (extra.values.any((v) => _hasNullAssert(v, subst))) return null;
        final byKey = <String, List<int>>{};
        for (var r = 0; r < len; r++) {
          final rk = _exprKey(extra.values[r], subst: subst, owners: owners);
          byKey.putIfAbsent(rk, () => []).add(r);
        }
        if (byKey.length == 1) {
          extraMode = 'const';
          extraMajX = extra.values.first;
        } else if (byKey.length == 2) {
          final entries = byKey.entries.toList()..sort((a, b) => a.value.length.compareTo(b.value.length));
          final minEntry = entries[0];
          final majEntry = entries[1];
          final majX = extra.values[majEntry.value.first];
          final outX = extra.values[minEntry.value.first];
          if (enclosingDef != null && (touches(majX, enclosingDef.subst) || touches(outX, enclosingDef.subst))) {
            return null;
          }
          if (len >= 3 && minEntry.value.length <= 2 && majEntry.value.length >= 2) {
            extraMode = 'indexed';
            extraOutliers = minEntry.value;
            extraMajX = majX;
            extraOutX = outX;
          } else if (len >= 4) {
            extraMode = 'boolFlag';
            extraMajX = majX;
            extraOutX = outX;
            final majKey = majEntry.key;
            extraBits = [
              for (var r = 0; r < len; r++)
                _exprKey(extra.values[r], subst: subst, owners: owners) == majKey ? '1' : '0',
            ].join();
          } else {
            extraMode = 'col';
          }
        } else {
          if (extra.kind == 'outerPadding' || extra.kind == 'outerDecorated') {
            // Only allow `<= 2` outliers for relaxed outer wrappers; >2 distinct wrappers is too noisy.
            if (relaxed) return null;
          }
          extraMode = 'col';
        }
        if (extraMode == 'col' && enclosingDef != null && extra.values.any((v) => touches(v, enclosingDef.subst))) {
          return null;
        }
      }

      // Detect correlated 2-value style partitions across >= 4 rows.
      const styleColTypes = {'TextStyle', 'Color', 'BoxDecoration', 'Decoration', 'EdgeInsets'};
      final partBuckets = <String, List<({int gi, String bits, X loX, X hiX})>>{};
      if (len >= 4) {
        for (var gi = 0; gi < seriesGroups.length; gi++) {
          if (indexedStyleGis.containsKey(gi)) continue;
          final k0 = seriesGroups[gi].first;
          if (!styleColTypes.contains(m0Leaves[k0].type)) continue;
          final rowKeys = <String>[];
          final firstIdxOf = <String, int>{};
          for (var r = 0; r < len; r++) {
            final rk = _exprKey(runLeaves[r][k0].x, subst: subst, owners: owners);
            rowKeys.add(rk);
            firstIdxOf[rk] ??= r;
          }
          if (firstIdxOf.length != 2) continue;
          final keys2 = firstIdxOf.keys.toList()..sort();
          final loKey = keys2[0];
          final hiKey = keys2[1];
          final loX = runLeaves[firstIdxOf[loKey]!][k0].x;
          final hiX = runLeaves[firstIdxOf[hiKey]!][k0].x;
          if (enclosingDef != null && (touches(loX, enclosingDef.subst) || touches(hiX, enclosingDef.subst))) {
            continue;
          }
          final bitsBuf = StringBuffer();
          final invBuf = StringBuffer();
          for (var r = 0; r < len; r++) {
            if (rowKeys[r] == loKey) {
              bitsBuf.write('1');
              invBuf.write('0');
            } else {
              bitsBuf.write('0');
              invBuf.write('1');
            }
          }
          final bits = bitsBuf.toString();
          final invBits = invBuf.toString();
          final canon = bits.compareTo(invBits) <= 0 ? bits : invBits;
          partBuckets.putIfAbsent(canon, () => []).add((gi: gi, bits: bits, loX: loX, hiX: hiX));
        }
      }

      final collapsedStyleGis = <int>{...indexedStyleGis.keys};
      final boolPartitions = <({String bits, List<({int gi, X trueX, X falseX})> cols})>[];
      for (final bucket in partBuckets.values) {
        if (bucket.length < 2) continue;
        final leadBits = bucket.first.bits;
        final cols = <({int gi, X trueX, X falseX})>[];
        for (final entry in bucket) {
          final samePol = entry.bits == leadBits;
          cols.add((gi: entry.gi, trueX: samePol ? entry.loX : entry.hiX, falseX: samePol ? entry.hiX : entry.loX));
          collapsedStyleGis.add(entry.gi);
        }
        boolPartitions.add((bits: leadBits, cols: cols));
      }
      final plainGroupIndices = [
        for (var gi = 0; gi < seriesGroups.length; gi++)
          if (!collapsedStyleGis.contains(gi)) gi,
      ];
      final extraAddsCol = extraMode == 'col' || extraMode == 'boolFlag';
      final effectiveColCount =
          plainGroupIndices.length +
          boolPartitions.length +
          (extraAddsCol ? 1 : 0) +
          (widgetCellSlot != null ? 1 : 0);
      final needsIndex = indexedStyleGis.isNotEmpty || extraMode == 'indexed';

      final uiWidgets = _uiWidgetCount(original.first);
      final isWrappedDef = () {
        final uw = _unwrapDefCall(firstCore, byName, enclosingDef: enclosingDef);
        return uw != null && uw.wrap.wrappers.isNotEmpty;
      }();
      final maxCols = isTable
          ? 16
          : ((len >= 4 && (uiWidgets >= 4 || isWrappedDef)) ? 8 : _maxExtractedParams);
      if (effectiveColCount > maxCols) return null;
      if (effectiveColCount >= 2 && uiWidgets < 2 && !(isWrappedDef && len >= 4) && !isTable) return null;

      X attachExtra(X innerTemplate, X? extraExpr) {
        if (extra == null || extraExpr == null) return innerTemplate;
        if (extraExpr is Lit && extraExpr.code == 'null' && extra.allowNullable) return innerTemplate;
        switch (extra.kind) {
          case 'tableRowDeco':
            if (innerTemplate is Call && innerTemplate.name == 'TableRow') {
              return innerTemplate.rebuild(named: {'decoration': extraExpr, ...innerTemplate.named});
            }
            return innerTemplate;
          case 'outerPadding':
            return Call('Padding', named: {'padding': extraExpr, 'child': innerTemplate}, ctorConst: false);
          case 'outerDecorated':
            return Call('DecoratedBox', named: {'decoration': extraExpr, 'child': innerTemplate}, ctorConst: false);
          case 'containerArg':
            if (innerTemplate is Call && innerTemplate.name == 'Container') {
              return innerTemplate.rebuild(named: {extra.argName!: extraExpr, ...innerTemplate.named});
            }
            return innerTemplate;
          default:
            return innerTemplate;
        }
      }

      X attachWidgetCell(X innerTemplate, X? cellExpr) {
        if (widgetCellSlot == null || cellExpr == null) return innerTemplate;
        if (innerTemplate is Call && innerTemplate.name == 'TableRow' && innerTemplate.named['children'] is ListX) {
          final kids = (innerTemplate.named['children']! as ListX).items;
          if (widgetCellSlot.colIndex >= 0 && widgetCellSlot.colIndex < kids.length) {
            final nextKids = [
              for (var ci = 0; ci < kids.length; ci++) ci == widgetCellSlot.colIndex ? cellExpr : kids[ci],
            ];
            return innerTemplate.rebuild(
              named: {...innerTemplate.named, 'children': (innerTemplate.named['children']! as ListX).rebuild(nextKids)},
            );
          }
        }
        return innerTemplate;
      }

      final descBinders = _descendantBinders(firstCore);
      final allBound = {...bound, ...descBinders};

      String? idxBinder;
      if (needsIndex) {
        idxBinder = _pickIndexBinder(allBound);
        if (idxBinder == null) return null;
      }

      X? resolveExtraExpr({String? extraFieldRef}) {
        if (extra == null) return null;
        return switch (extraMode) {
          'const' => extraMajX,
          'indexed' => Sel('', Param(_indexMajorityCond(idxBinder!, extraOutliers, len)), extraMajX!, extraOutX!),
          'boolFlag' => Sel('', Param(extraFieldRef!), extraMajX!, extraOutX!),
          'col' => Param(extraFieldRef!),
          _ => null,
        };
      }

      void applyIndexedStyleRepls(Map<X, X> repl) {
        for (final entry in indexedStyleGis.entries) {
          final cond = Param(_indexMajorityCond(idxBinder!, entry.value.outliers, len));
          for (final k in seriesGroups[entry.key]) {
            repl[m0Leaves[k].x] = Sel('', cond, entry.value.majX, entry.value.outX);
          }
        }
      }

      // 0 varying data columns: exact repeat or indexed loop `for (var i = 0; i < N; i++)`.
      if (effectiveColCount == 0) {
        if (_hasUniqueIdentity(original.first)) return null;
        final repl = Map<X, X>.identity();
        applyIndexedStyleRepls(repl);
        var template = repl.isEmpty ? firstCore : _substCopy(firstCore, repl);
        template = attachExtra(template, resolveExtraExpr());
        final loop = needsIndex ? ForX.indexed(idxBinder!, '$len', template) : ForX.repeat(len, template);
        final envs = List<Map<String, X>>.filled(len, const {});
        if (!_verifyForExpansion(loop, original, envs, enclosingDef: enclosingDef)) return null;
        return loop;
      }

      final touchesDef =
          enclosingDef != null &&
          (enclosingDef.owners.isNotEmpty ||
              runLeaves.any((ls) => ls.any((l) => touches(l.x, enclosingDef.subst))));

      X maybeHoistTableRows(String elemType, List<X> rows, List<(String, String, String)> colSchemas) {
        if (isTable &&
            hoistAnonData != null &&
            len >= 4 &&
            !touchesDef &&
            !elemType.contains('Widget') &&
            rows.every(_isHoistableConst)) {
          final hoisted = hoistAnonData('rows', section, elemType, rows, colSchemas);
          if (hoisted != null) return Lit(hoisted, k: false);
        }
        return TypedListX(elemType, rows);
      }

      // 1 distinct varying column (scalar, bool partition, or lifted extra).
      if (effectiveColCount == 1 && widgetCellSlot == null) {
        final boundWithIdx = idxBinder == null ? allBound : {...allBound, idxBinder};
        if (plainGroupIndices.length == 1) {
          final grp = seriesGroups[plainGroupIndices.single];
          final idx = grp.first;
          final l0 = m0Leaves[idx];
          final binder = _pickBinder(isTable ? 'row' : l0.role, boundWithIdx);
          if (binder == null) return null;
          final repl = Map<X, X>.identity();
          applyIndexedStyleRepls(repl);
          for (final k in grp) {
            repl[m0Leaves[k].x] = Param(binder);
          }
          var template = _substCopy(firstCore, repl);
          template = attachExtra(template, resolveExtraExpr());
          final rows = [for (final ls in runLeaves) ls[idx].x];
          final probe = ForX(binder, TypedListX(l0.type, rows), template, indexBinder: idxBinder);
          final envs = [for (final r in rows) {binder: r}];
          if (!_verifyForExpansion(probe, original, envs, enclosingDef: enclosingDef)) return null;
          final dataX = maybeHoistTableRows(l0.type, rows, [(l0.role, l0.type, l0.role)]);
          return ForX(binder, dataX, template, indexBinder: idxBinder);
        } else if (boolPartitions.length == 1) {
          final part = boolPartitions.single;
          final binder = _pickBinder('alt', boundWithIdx);
          if (binder == null) return null;
          final repl = Map<X, X>.identity();
          applyIndexedStyleRepls(repl);
          for (final col in part.cols) {
            for (final k in seriesGroups[col.gi]) {
              repl[m0Leaves[k].x] = Sel('', Param(binder), col.trueX, col.falseX);
            }
          }
          var template = _substCopy(firstCore, repl);
          template = attachExtra(template, resolveExtraExpr());
          final rows = [for (var r = 0; r < len; r++) Lit(part.bits[r] == '1' ? 'true' : 'false')];
          final probe = ForX(binder, TypedListX('bool', rows), template, indexBinder: idxBinder);
          final envs = [for (final r in rows) {binder: r}];
          if (!_verifyForExpansion(probe, original, envs, enclosingDef: enclosingDef)) return null;
          final dataX = maybeHoistTableRows('bool', rows, const [('alt', 'bool', 'alt')]);
          return ForX(binder, dataX, template, indexBinder: idxBinder);
        } else {
          // Single varying lifted `extra` column (`boolFlag` or `col`).
          final isBoolExtra = extraMode == 'boolFlag';
          final hasNullExtra = !isBoolExtra && extra!.values.any((v) => v is Lit && v.code == 'null');
          final colType = isBoolExtra ? 'bool' : '${extra!.valueType}${hasNullExtra ? '?' : ''}';
          final binder = _pickBinder(isBoolExtra ? 'alt' : extra!.fieldRole, boundWithIdx);
          if (binder == null) return null;
          final repl = Map<X, X>.identity();
          applyIndexedStyleRepls(repl);
          var template = repl.isEmpty ? firstCore : _substCopy(firstCore, repl);
          template = attachExtra(template, resolveExtraExpr(extraFieldRef: binder));
          final rows = isBoolExtra
              ? [for (var r = 0; r < len; r++) Lit(extraBits![r] == '1' ? 'true' : 'false')]
              : extra!.values;
          final probe = ForX(binder, TypedListX(colType, rows), template, indexBinder: idxBinder);
          final envs = [for (final r in rows) {binder: r}];
          if (!_verifyForExpansion(probe, original, envs, enclosingDef: enclosingDef)) return null;
          final dataX = maybeHoistTableRows(colType, rows, [(binder, colType, binder)]);
          return ForX(binder, dataX, template, indexBinder: idxBinder);
        }
      }

      // 2+ distinct varying columns: typed Dart record list.
      final colNames = <int, String>{};
      final usedCols = <String>{};
      final roleCounts = <String, int>{};
      for (final gi in plainGroupIndices) {
        final r = m0Leaves[seriesGroups[gi].first].role;
        roleCounts[r] = (roleCounts[r] ?? 0) + 1;
      }
      for (final gi in plainGroupIndices) {
        final k = seriesGroups[gi].first;
        final role = m0Leaves[k].role;
        String? chosen;
        if (roleCounts[role]! > 1 || !_isLegalRecordField(role) || usedCols.contains(role)) {
          for (final c in _paramNames([for (final ls in runLeaves) ls[k]], role)) {
            if (c.length <= 28 &&
                _isLegalRecordField(c) &&
                !usedCols.contains(c) &&
                !RegExp(r'\d+$').hasMatch(c)) {
              chosen = c;
              break;
            }
          }
        }
        var fieldName = chosen ?? role;
        if (!_isLegalRecordField(fieldName) || usedCols.contains(fieldName) || RegExp(r'\d+$').hasMatch(fieldName)) {
          final baseField = fieldName.replaceFirst(RegExp(r'\d+$'), '');
          if (_isLegalRecordField(baseField)) {
            for (var s = 1; s <= 52; s++) {
              final cand = '$baseField${Emitter._alphaSuffix(s)}';
              if (cand.length <= 28 && _isLegalRecordField(cand) && !usedCols.contains(cand)) {
                fieldName = cand;
                break;
              }
            }
          }
        }
        if (!_isLegalRecordField(fieldName) || usedCols.contains(fieldName) || RegExp(r'\d+$').hasMatch(fieldName)) {
          return null;
        }
        usedCols.add(fieldName);
        colNames[gi] = fieldName;
      }

      final partFlagNames = <String>[];
      for (var pi = 0; pi < boolPartitions.length; pi++) {
        String? flagName;
        for (final cand in const ['alt', 'accent', 'primary', 'active', 'highlighted']) {
          if (!usedCols.contains(cand) && _isLegalRecordField(cand)) {
            flagName = cand;
            break;
          }
        }
        if (flagName == null) return null;
        usedCols.add(flagName);
        partFlagNames.add(flagName);
      }

      String? extraFieldName;
      String? extraColType;
      if (extraAddsCol) {
        final isBoolExtra = extraMode == 'boolFlag';
        final hasNullExtra = !isBoolExtra && extra!.values.any((v) => v is Lit && v.code == 'null');
        extraColType = isBoolExtra ? 'bool' : '${extra!.valueType}${hasNullExtra ? '?' : ''}';
        final baseRole = isBoolExtra ? 'alt' : extra!.fieldRole;
        var cand = baseRole;
        if (!_isLegalRecordField(cand) || usedCols.contains(cand)) {
          cand = '';
          for (var s = 1; s <= 26; s++) {
            final c = '$baseRole${Emitter._alphaSuffix(s)}';
            if (_isLegalRecordField(c) && !usedCols.contains(c)) {
              cand = c;
              break;
            }
          }
        }
        if (cand.isEmpty) return null;
        usedCols.add(cand);
        extraFieldName = cand;
      }

      String? widgetCellFieldName;
      if (widgetCellSlot != null) {
        var cand = 'cellWidget';
        if (!_isLegalRecordField(cand) || usedCols.contains(cand)) {
          cand = '';
          for (var s = 1; s <= 26; s++) {
            final c = 'cellWidget${Emitter._alphaSuffix(s)}';
            if (_isLegalRecordField(c) && !usedCols.contains(c)) {
              cand = c;
              break;
            }
          }
        }
        if (cand.isEmpty) return null;
        usedCols.add(cand);
        widgetCellFieldName = cand;
      }

      final boundWithIdx = idxBinder == null ? allBound : {...allBound, idxBinder};
      final binder = _pickBinder(isTable ? 'row' : null, boundWithIdx);
      if (binder == null) return null;
      final repl = Map<X, X>.identity();
      applyIndexedStyleRepls(repl);
      for (final gi in plainGroupIndices) {
        final param = Param('$binder.${colNames[gi]!}');
        for (final k in seriesGroups[gi]) {
          repl[m0Leaves[k].x] = param;
        }
      }
      for (var pi = 0; pi < boolPartitions.length; pi++) {
        final part = boolPartitions[pi];
        final flagParam = Param('$binder.${partFlagNames[pi]}');
        for (final col in part.cols) {
          for (final k in seriesGroups[col.gi]) {
            repl[m0Leaves[k].x] = Sel('', flagParam, col.trueX, col.falseX);
          }
        }
      }
      var template = _substCopy(firstCore, repl);
      template = attachWidgetCell(
        template,
        widgetCellFieldName == null ? null : Param('$binder.$widgetCellFieldName'),
      );
      template = attachExtra(
        template,
        resolveExtraExpr(extraFieldRef: extraFieldName == null ? null : '$binder.$extraFieldName'),
      );
      final recordTypeParts = [
        for (final gi in plainGroupIndices) '${m0Leaves[seriesGroups[gi].first].type} ${colNames[gi]!}',
        for (var pi = 0; pi < boolPartitions.length; pi++) 'bool ${partFlagNames[pi]}',
        if (extraFieldName != null) '$extraColType $extraFieldName',
        if (widgetCellFieldName != null) 'Widget $widgetCellFieldName',
      ];
      final colSchemas = [
        for (final gi in plainGroupIndices)
          (colNames[gi]!, m0Leaves[seriesGroups[gi].first].type, m0Leaves[seriesGroups[gi].first].role),
        for (var pi = 0; pi < boolPartitions.length; pi++) (partFlagNames[pi], 'bool', partFlagNames[pi]),
        if (extraFieldName != null) (extraFieldName, extraColType!, extraFieldName),
        if (widgetCellFieldName != null) (widgetCellFieldName, 'Widget', widgetCellFieldName),
      ];
      final recordType = '({${recordTypeParts.join(', ')}})';
      final rows = <X>[
        for (var r = 0; r < len; r++)
          RecordX([
            for (final gi in plainGroupIndices) (colNames[gi]!, runLeaves[r][seriesGroups[gi].first].x),
            for (var pi = 0; pi < boolPartitions.length; pi++)
              (partFlagNames[pi], Lit(boolPartitions[pi].bits[r] == '1' ? 'true' : 'false')),
            if (extraFieldName != null)
              (
                extraFieldName,
                extraMode == 'boolFlag'
                    ? Lit(extraBits![r] == '1' ? 'true' : 'false')
                    : extra!.values[r],
              ),
            if (widgetCellFieldName != null) (widgetCellFieldName, widgetCellSlot!.values[r]),
          ]),
      ];
      final probe = ForX(binder, TypedListX(recordType, rows), template, indexBinder: idxBinder);
      final envs = [
        for (var r = 0; r < len; r++)
          {
            for (final gi in plainGroupIndices) '$binder.${colNames[gi]!}': runLeaves[r][seriesGroups[gi].first].x,
            for (var pi = 0; pi < boolPartitions.length; pi++)
              '$binder.${partFlagNames[pi]}': Lit(boolPartitions[pi].bits[r] == '1' ? 'true' : 'false'),
            if (extraFieldName != null)
              '$binder.$extraFieldName': extraMode == 'boolFlag'
                  ? Lit(extraBits![r] == '1' ? 'true' : 'false')
                  : extra!.values[r],
            if (widgetCellFieldName != null) '$binder.$widgetCellFieldName': widgetCellSlot!.values[r],
          },
      ];
      if (!_verifyForExpansion(probe, original, envs, enclosingDef: enclosingDef)) {
        if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
          stderr.writeln('ORACLE DECLINED anon-for($effectiveColCount) ${page.id} (len=$len)');
        }
        return null;
      }
      final dataX = maybeHoistTableRows(recordType, rows, colSchemas);
      return ForX(binder, dataX, template, indexBinder: idxBinder);
    }

    // 1) TableRow mode (`Table.children`): lift `TableRow.decoration` so uniform
    //    rows fold cleanly even when `:last-child` omits a bottom border or rows
    //    alternate zebra backgrounds.
    if (isTable) {
      final firstPeeled = peelInline(firstRaw);
      if (firstPeeled is Call && firstPeeled.name == 'TableRow' && firstPeeled.pos.isEmpty) {
        (Call core, X deco)? splitTableRow(X item) {
          final p = peelInline(item);
          if (p is! Call || p.name != 'TableRow' || p.pos.isEmpty == false || p.named['key'] != null) return null;
          final deco = p.named['decoration'] ?? const Lit('null');
          final stripped = p.rebuild(
            named: {
              for (final e in p.named.entries)
                if (e.key != 'decoration') e.key: e.value,
            },
          );
          return (stripped, deco);
        }

        if (splitTableRow(firstRaw) case (final core0, final deco0)?) {
          final m0 = measure(core0);
          if (m0 != null) {
            final cores = <X>[core0];
            final decos = <X>[deco0];
            final leaves = <List<_Leaf>>[m0.leaves];
            var j = start + 1;
            while (j < items.length) {
              if (postState && _hasUniqueIdentity(items[j])) break;
              final sp = splitTableRow(items[j]);
              if (sp == null) break;
              final mj = measure(sp.$1);
              if (mj == null || !sameMeasure(m0, mj)) break;
              cores.add(sp.$1);
              decos.add(sp.$2);
              leaves.add(mj.leaves);
              j++;
            }
            final exactLoop = foldCores(
              cores,
              items.sublist(start, j),
              leaves,
              extra: (
                kind: 'tableRowDeco',
                argName: 'decoration',
                valueType: 'Decoration',
                fieldRole: 'decoration',
                values: decos,
                neutralVal: const Lit('null'),
                allowNullable: true,
              ),
              relaxed: false,
            );
            // If exact column-for-column matching stopped early on a >= 4-column
            // Table, try allowing at most ONE structurally varying cell column
            // (e.g. mixed status badge / action cell) lifted as a `Widget` slot.
            if (j < items.length && core0.named['children'] is ListX) {
              final kids0 = (core0.named['children']! as ListX).items;
              if (kids0.length >= 4 && kids0.every((k) => k is! ForX && k is! Cond && k is! Pick)) {
                final colM0 = [for (final c in kids0) measure(c)];
                if (colM0.every((m) => m != null)) {
                  int? diffCol;
                  final extSplits = <(Call, X, List<X>)>[(core0, deco0, kids0)];
                  var k = start + 1;
                  while (k < items.length) {
                    if (postState && _hasUniqueIdentity(items[k])) break;
                    final sp = splitTableRow(items[k]);
                    if (sp == null || sp.$1.named['children'] is! ListX) break;
                    final kk = (sp.$1.named['children']! as ListX).items;
                    if (kk.length != kids0.length || kk.any((x) => x is ForX || x is Cond || x is Pick)) break;
                    int? rowDiff;
                    var tooMany = false;
                    for (var ci = 0; ci < kids0.length; ci++) {
                      final cm = measure(kk[ci]);
                      if (cm == null || !sameMeasure(colM0[ci]!, cm)) {
                        if (rowDiff != null || (diffCol != null && diffCol != ci)) {
                          tooMany = true;
                          break;
                        }
                        rowDiff = ci;
                      }
                    }
                    if (tooMany) break;
                    if (rowDiff != null) diffCol ??= rowDiff;
                    extSplits.add((sp.$1, sp.$2, kk));
                    k++;
                  }
                  if (diffCol != null && extSplits.length >= 3 && (exactLoop == null || k > j)) {
                    final diffCells = [for (final s in extSplits) s.$3[diffCol]];
                    final safeCells = diffCells.every(
                      (c) =>
                          !_containsForX(c) &&
                          !_hasUniqueIdentity(c) &&
                          (enclosingDef == null || !touches(c, enclosingDef.subst)),
                    );
                    if (safeCells) {
                      final placeholder = Call('SizedBox');
                      final normCores = <X>[];
                      final normDecos = <X>[];
                      final normLeaves = <List<_Leaf>>[];
                      ({String sig, List<_Leaf> leaves, List<String?> innerCalls})? baseM;
                      var normOk = true;
                      for (final (rowCore, rowDeco, rowKids) in extSplits) {
                        final repKids = [
                          for (var ci = 0; ci < rowKids.length; ci++) ci == diffCol ? placeholder : rowKids[ci],
                        ];
                        final nc = rowCore.rebuild(
                          named: {
                            ...rowCore.named,
                            'children': (rowCore.named['children']! as ListX).rebuild(repKids),
                          },
                        );
                        final nm = measure(nc);
                        if (nm == null || (baseM != null && !sameMeasure(baseM, nm))) {
                          normOk = false;
                          break;
                        }
                        baseM ??= nm;
                        normCores.add(nc);
                        normDecos.add(rowDeco);
                        normLeaves.add(nm.leaves);
                      }
                      if (normOk) {
                        final extLoop = foldCores(
                          normCores,
                          items.sublist(start, k),
                          normLeaves,
                          extra: (
                            kind: 'tableRowDeco',
                            argName: 'decoration',
                            valueType: 'Decoration',
                            fieldRole: 'decoration',
                            values: normDecos,
                            neutralVal: const Lit('null'),
                            allowNullable: true,
                          ),
                          widgetCellSlot: (colIndex: diffCol, values: diffCells),
                          relaxed: false,
                        );
                        if (extLoop != null) return (loop: extLoop, nextIndex: k);
                      }
                    }
                  }
                }
              }
            }
            if (exactLoop != null) return (loop: exactLoop, nextIndex: j);
          }
        }
      }
    }

    // 2) Exact structural anonymous run (fast path).
    final m0 = measure(firstRaw);
    var exactEnd = start + 1;
    final exactLeaves = <List<_Leaf>>[];
    if (m0 != null) {
      exactLeaves.add(m0.leaves);
      while (exactEnd < items.length) {
        final mj = measure(items[exactEnd]);
        if (mj == null || !sameMeasure(m0, mj)) break;
        exactLeaves.add(mj.leaves);
        exactEnd++;
      }
    }

    // 3) Check if a relaxed run extends PAST `exactEnd` (or starts with a
    //    bare `:first-child` before a wrapped sibling) by handling 1–2 rows
    //    with an optional outer `Padding` / `DecoratedBox` wrapper or optional
    //    `Container` `margin`/`decoration` arg!
    ({ForX loop, int nextIndex})? tryRelaxedOuterWrapper() {
      // Determine candidate wrapper from `items[start]` or `items[start + 1]`.
      Call? protoWrapper;
      final p0 = peelInline(firstRaw);
      final p1 = start + 1 < items.length ? peelInline(items[start + 1]) : null;
      bool isOptWrap(X x) =>
          x is Call &&
          x.pos.isEmpty &&
          x.named['key'] == null &&
          x.named['child'] != null &&
          ((x.name == 'Padding' && x.named.keys.every((k) => k == 'padding' || k == 'child')) ||
              (x.name == 'DecoratedBox' &&
                  x.named['position'] == null &&
                  x.named.keys.every((k) => k == 'decoration' || k == 'child')));
      if (isOptWrap(p0)) {
        protoWrapper = p0 as Call;
      } else if (p1 != null && isOptWrap(p1)) {
        protoWrapper = p1 as Call;
      }
      if (protoWrapper == null) return null;
      final isPad = protoWrapper.name == 'Padding';
      final neutralVal = isPad ? const Lit('EdgeInsets.zero') : Call('BoxDecoration');

      (X core, X val, bool wasBare) unwrapItem(X item) {
        final p = peelInline(item);
        if (p is Call && p.name == protoWrapper!.name && isOptWrap(p)) {
          return (p.named['child']!, p.named[isPad ? 'padding' : 'decoration']!, false);
        }
        return (item, neutralVal, true);
      }

      final u0 = unwrapItem(firstRaw);
      final mc0 = measure(u0.$1);
      if (mc0 == null) return null;
      final cores = <X>[u0.$1];
      final vals = <X>[u0.$2];
      final leaves = <List<_Leaf>>[mc0.leaves];
      var bareCount = u0.$3 ? 1 : 0;
      var j = start + 1;
      while (j < items.length) {
        if (postState && _hasUniqueIdentity(items[j])) break;
        final uj = unwrapItem(items[j]);
        if (uj.$3 && bareCount >= 2) break;
        final mj = measure(uj.$1);
        if (mj == null || !sameMeasure(mc0, mj)) break;
        cores.add(uj.$1);
        vals.add(uj.$2);
        leaves.add(mj.leaves);
        if (uj.$3) bareCount++;
        j++;
      }
      if (bareCount == 0 || j - start < 3 || j <= exactEnd) return null;
      final loop = foldCores(
        cores,
        items.sublist(start, j),
        leaves,
        extra: (
          kind: isPad ? 'outerPadding' : 'outerDecorated',
          argName: isPad ? 'padding' : 'decoration',
          valueType: isPad ? 'EdgeInsets' : 'Decoration',
          fieldRole: isPad ? 'padding' : 'decoration',
          values: vals,
          neutralVal: neutralVal,
          allowNullable: false,
        ),
        relaxed: true,
      );
      return loop == null ? null : (loop: loop, nextIndex: j);
    }

    ({ForX loop, int nextIndex})? tryRelaxedContainerArg() {
      final p0 = peelInline(firstRaw);
      final p1 = start + 1 < items.length ? peelInline(items[start + 1]) : null;
      if (p0 is! Call || p0.name != 'Container' || p0.pos.isEmpty == false || p0.named['key'] != null) return null;
      if (p1 is! Call || p1.name != 'Container' || p1.pos.isEmpty == false || p1.named['key'] != null) return null;
      for (final (argName, valType) in const [('margin', 'EdgeInsets'), ('decoration', 'Decoration')]) {
        if (!p0.named.containsKey(argName) && !p1.named.containsKey(argName)) continue;
        (Call core, X val, bool omitted)? splitContainer(X item) {
          final p = peelInline(item);
          if (p is! Call || p.name != 'Container' || p.pos.isNotEmpty || p.named['key'] != null) return null;
          final val = p.named[argName];
          final stripped = p.rebuild(
            named: {
              for (final e in p.named.entries)
                if (e.key != argName) e.key: e.value,
            },
          );
          return (stripped, val ?? const Lit('null'), val == null);
        }

        final s0 = splitContainer(firstRaw);
        if (s0 == null) continue;
        final mc0 = measure(s0.$1);
        if (mc0 == null) continue;
        final cores = <X>[s0.$1];
        final vals = <X>[s0.$2];
        final leaves = <List<_Leaf>>[mc0.leaves];
        var omittedCount = s0.$3 ? 1 : 0;
        var j = start + 1;
        while (j < items.length) {
          if (postState && _hasUniqueIdentity(items[j])) break;
          final sj = splitContainer(items[j]);
          if (sj == null) break;
          if (sj.$3 && omittedCount >= 2) break;
          final mj = measure(sj.$1);
          if (mj == null || !sameMeasure(mc0, mj)) break;
          cores.add(sj.$1);
          vals.add(sj.$2);
          leaves.add(mj.leaves);
          if (sj.$3) omittedCount++;
          j++;
        }
        // Only trigger when we actually extended past exactEnd (or captured differing decoration/margin).
        if (j - start < 3 || (j <= exactEnd && omittedCount == 0)) continue;
        final loop = foldCores(
          cores,
          items.sublist(start, j),
          leaves,
          extra: (
            kind: 'containerArg',
            argName: argName,
            valueType: valType,
            fieldRole: argName,
            values: vals,
            neutralVal: const Lit('null'),
            allowNullable: true,
          ),
          relaxed: true,
        );
        if (loop != null) return (loop: loop, nextIndex: j);
      }
      return null;
    }

    // Prefer a longer relaxed fold when it absorbs a trailing/leading outlier
    // (`:last-child` / `:first-child` omitting border or margin) cleanly.
    if (tryRelaxedOuterWrapper() case final rw?) return rw;
    if (tryRelaxedContainerArg() case final rc?) return rc;

    // Fallback to exact anonymous run.
    if (m0 == null) return null;
    final exactLoop = foldCores(
      items.sublist(start, exactEnd),
      items.sublist(start, exactEnd),
      exactLeaves,
      extra: null,
      relaxed: false,
    );
    return exactLoop == null ? null : (loop: exactLoop, nextIndex: exactEnd);
  }

  /// Detects contiguous stride-k `TableBox` row tuples
  /// (`[TableBand(row: r), TableSlot(row: r, column: 0), ...]`) starting at
  /// [start] and folds `>= 3` consecutive rows into a spread collection-`for`.
  ({ForX loop, int nextIndex})? _tryFoldTableBoxRows(
    List<X> items,
    int start,
    Map<String, _Def> byName,
    _Def? enclosingDef,
    Set<String> bound,
    Expando<int> expandedMemo, {
    bool postState = false,
  }) {
    int? rowIndexOf(X item) {
      if (item is! Call) return null;
      if (item.name != 'TableBand' && item.name != 'TableSlot') return null;
      if (item.name == 'TableBand') {
        final span = item.named['rows'];
        if (span is Lit && span.code != '1') return null;
      }
      final r = item.named['row'];
      if (r is! Lit) return null;
      return int.tryParse(r.code);
    }

    final r0 = rowIndexOf(items[start]);
    if (r0 == null) return null;
    var stride = 1;
    while (start + stride < items.length && stride <= 10 && rowIndexOf(items[start + stride]) == r0) {
      stride++;
    }
    if (stride < 2 || stride > 10) return null;

    final tuples = <X>[ListX(items.sublist(start, start + stride))];
    var nextRow = r0 + 1;
    var pos = start + stride;
    while (pos + stride <= items.length) {
      var ok = true;
      for (var k = 0; k < stride; k++) {
        if (rowIndexOf(items[pos + k]) != nextRow) {
          ok = false;
          break;
        }
      }
      if (!ok) break;
      tuples.add(ListX(items.sublist(pos, pos + stride)));
      nextRow++;
      pos += stride;
    }
    if (tuples.length < 3) return null;

    final folded = _tryFoldAnonymousRun(tuples, 0, byName, enclosingDef, bound, expandedMemo, postState: postState);
    if (folded == null || folded.nextIndex < 3) return null;
    return (loop: folded.loop, nextIndex: start + folded.nextIndex * stride);
  }
}
