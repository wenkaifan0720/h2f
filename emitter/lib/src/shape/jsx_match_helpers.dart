part of '../emitter.dart';

/// Estimates how many forwarded state parameters (`hovered`, `pressed`,
/// `focused`, `checked`, `onToggle`, `selectedIndex`, `onSelect`, ...)
/// `_lowerLocalStatefulWidgets` / `_eliminateCssStates` will append to a
/// widget extracted from [root] due to reading enclosing `StateOwner`s
/// (mirroring `pure_states.dart` ambient-atom & scoped-signal scanning).
int _estimatedForwardedStateParams(X root, Map<String, _Def> defsByName) {
  final ambientAtoms = <String>{};
  final scopedSignals = <String>{};
  final visitedDefs = <String>{};

  void recordFreeKey(String key, bool insideOwner, bool insideToggle, bool insideGroup) {
    for (final part in key.split(' ')) {
      if (part.startsWith(':')) {
        if (!insideOwner) {
          for (final raw in part.substring(1).split(':')) {
            final base = raw.startsWith('!') ? raw.substring(1) : raw;
            if (base.isEmpty || base == 'target' || base == 'target-within') continue;
            ambientAtoms.add(base);
          }
        }
      } else if (part.startsWith('~toggle:')) {
        if (!insideToggle) scopedSignals.add('~toggleRead');
      } else if (part.startsWith('~group:')) {
        if (!insideGroup) scopedSignals.add('~groupRead');
      }
    }
  }

  void walk(X x, bool insideOwner, bool insideToggle, bool insideGroup, Map<X, Set<int>> seen) {
    final mask = (insideOwner ? 1 : 0) | (insideToggle ? 2 : 0) | (insideGroup ? 4 : 0);
    if (!(seen[x] ??= <int>{}).add(mask)) return;
    switch (x) {
      case Call c when c.name == 'StateOwner':
        final inner = c.named['child'] ?? (c.named['builder'] is Fn ? (c.named['builder']! as Fn).body : null);
        if (c.named.containsKey('localToggle')) {
          if (inner != null) walk(inner, insideOwner, true, insideGroup, seen);
        } else if (c.named.containsKey('localGroup')) {
          if (inner != null) walk(inner, insideOwner, insideToggle, true, seen);
        } else {
          if (inner != null) walk(inner, true, insideToggle, insideGroup, seen);
        }
        return;
      case Call c when c.name == 'StateToggle':
        if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
          final raw = tLit.code.substring(1, tLit.code.length - 1);
          if (raw.startsWith('~toggle:') && !insideToggle) scopedSignals.add('~toggleWrite');
          if (raw.startsWith('~group:') && !insideGroup) scopedSignals.add('~groupWrite');
        }
      case Call c
          when (c.name == 'context.state' || c.name == 'context.stateOf') && c.pos.length >= 2 && c.pos.last is MapX:
        for (final k in (c.pos.last as MapX).keys) {
          recordFreeKey(k, c.name == 'context.stateOf' ? true : insideOwner, insideToggle, insideGroup);
        }
      case Call c when c.name == 'context.isOn' && c.pos.isNotEmpty:
        if (c.pos.first case final Lit kLit when kLit.code.length >= 2 && kLit.code.startsWith("'")) {
          recordFreeKey(kLit.code.substring(1, kLit.code.length - 1), insideOwner, insideToggle, insideGroup);
        }
      case Call c:
        if (!insideOwner && c.name.startsWith('_') && defsByName.containsKey(c.name) && visitedDefs.add(c.name)) {
          walk(defsByName[c.name]!.body, false, insideToggle, insideGroup, Map<X, Set<int>>.identity());
        }
      case Cond c:
        for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
          recordFreeKey(m[1]!, insideOwner, insideToggle, insideGroup);
        }
      case Tok _:
        return;
      default:
        break;
    }
    x.visitChildren((child) => walk(child, insideOwner, insideToggle, insideGroup, seen));
  }

  walk(root, false, false, false, Map<X, Set<int>>.identity());
  return ambientAtoms.length + scopedSignals.length;
}

/// A series is named only if a prop explains that column on every source
/// node of every instance. Try exact values before constant string affixes.
Map<String, String> _matchJsxSeries(
  List<List<Node>> sources,
  Map<String, int> seriesRep,
  String Function(int) typeAt,
  String Function(int) roleAt,
  X Function(int, int) valueAt,
) {
  if (seriesRep.isEmpty) return const {};
  final allPropKeys = {
    for (final group in sources)
      for (final n in group) ...n.component!.props.keys,
  }.toList()..sort();
  final result = <String, String>{};
  final claimedProps = <String>{};
  final matchesByProp = <String, Set<String>>{};
  final matchesBySeries = <String, List<String>>{};

  void match(String prop, String series) {
    (matchesByProp[prop] ??= {}).add(series);
    (matchesBySeries[series] ??= []).add(prop);
  }

  void claimUnique() {
    for (final MapEntry(key: series, value: props) in matchesBySeries.entries) {
      final unique = props.where((pk) => matchesByProp[pk]!.length == 1).toList();
      if (unique.isEmpty) continue;
      unique.sort((a, b) {
        final length = a.length.compareTo(b.length);
        return length != 0 ? length : a.compareTo(b);
      });
      result[series] = Emitter._words(unique.first)!;
      claimedProps.add(unique.first);
    }
    matchesByProp.clear();
    matchesBySeries.clear();
  }

  for (final pk in allPropKeys) {
    final clean = Emitter._words(pk);
    if (clean == null || clean.isEmpty || RegExp(r'\d+$').hasMatch(clean)) continue;
    final propValsPerCand = <List<Object?>>[
      for (final nodes in sources) [for (final n in nodes) n.component!.props[pk]],
    ];
    final flatProps = [for (final list in propValsPerCand) ...list];
    final hasBoolTrue = flatProps.any((v) => v == true) && flatProps.every((v) => v == null || v is bool);
    for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
      final leafType = typeAt(idx);
      final leafRole = roleAt(idx);
      var allMatch = true;
      for (var j = 0; j < sources.length; j++) {
        final scalar = _WidgetExtract._leafScalarValue(valueAt(j, idx), leafType);
        final cProps = propValsPerCand[j];
        if (cProps.isEmpty ||
            !cProps.every(
              (pv) => _WidgetExtract._propMatchesLeafScalar(
                pv,
                scalar,
                leafType,
                leafRole,
                allowOmittedBool: hasBoolTrue && leafType == 'bool',
              ),
            )) {
          allMatch = false;
          break;
        }
      }
      if (allMatch) match(pk, ser);
    }
  }
  claimUnique();

  // Constant-affix match for remaining unmatched string series/props.
  for (final pk in allPropKeys) {
    if (claimedProps.contains(pk)) continue;
    final clean = Emitter._words(pk);
    if (clean == null || clean.isEmpty || RegExp(r'\d+$').hasMatch(clean)) continue;
    final propVals = <Object?>[];
    var uniformPerCand = true;
    for (final nodes in sources) {
      final vals = {for (final n in nodes) n.component!.props[pk]};
      if (vals.length != 1) {
        uniformPerCand = false;
        break;
      }
      propVals.add(vals.single);
    }
    if (!uniformPerCand) continue;
    for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
      if (result.containsKey(ser) || typeAt(idx) != 'String') continue;
      final leafVals = [
        for (var j = 0; j < sources.length; j++) _WidgetExtract._leafScalarValue(valueAt(j, idx), 'String') as String?,
      ];
      if (_WidgetExtract._propAffixMatchesStringSeries(propVals, leafVals)) match(pk, ser);
    }
  }
  claimUnique();
  return result;
}

// A guard lives in raw Dart, outside the Param nodes seen by the normal
// substitution walk. Ignore strings, named labels and member selectors.
final _flagName = RegExp(r'^!?([a-z_]\w*)(?:\s*!=\s*null)?$');
Iterable<String> _condParams(String test) sync* {
  const builtins = {'true', 'false', 'null', 'context'};
  if (_flagName.firstMatch(test.trim()) case final m?) {
    if (!builtins.contains(m[1])) yield m[1]!;
    return;
  }
  for (final name in dartCodeReferencedIdentifiers(test)) {
    if (builtins.contains(name) || !RegExp(r'^[a-z_]').hasMatch(name)) continue;
    if (dartExprRefsIdentifier(test, name)) yield name;
  }
}

/// Check active guards in their lexical scope, including shared subtrees
/// reached under different binders. Cross-screen templates also check Param.
bool _hasUnboundParamCond(X root, Set<String> boundNames, {Map<X, X>? subst, bool checkParams = false}) {
  final seen = <(X, Set<String>)>{};
  var unbound = false;
  void walk(X x, Set<String> bound) {
    if (unbound || !seen.add((x, bound))) return;
    if (subst?[x] case final replacement? when !identical(x, replacement)) {
      walk(replacement, bound);
      return;
    }
    switch (x) {
      case Cond c:
        unbound = _condParams(c.test).any((id) => !bound.contains(id));
        walk(c.item, bound);
      case Param p when checkParams:
        unbound = !bound.contains(p.name.split('.').first);
      case Fn f:
        walk(f.body, {...bound, ..._extractFnParamNames(f.params)});
      case ForX f:
        if (f.data != null) walk(f.data!, bound);
        walk(f.body, {...bound, ..._loopBinders(f)});
      default:
        x.visitChildren((child) => walk(child, bound));
    }
  }

  walk(root, boundNames);
  return unbound;
}
