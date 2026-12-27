/// A small Dart expression tree that knows where `const` goes.
library;

import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:analyzer/dart/ast/ast.dart' as ast;

import 'dart_rename.dart'
    show
        dartUnitFreeRefs,
        dartExprRefsIdentifier,
        formatLessThanRhs,
        isSimplePostfixReceiver,
        wrapDartExprForAnd,
        wrapDartExprForOr;
import 'defaults.dart' show argDefaults;
import 'ir/authored_component.dart' show EventBinding;
import 'names.dart';

/// Inputs to one render. Derive a new scope when entering a branch or a
/// definition. No part of the renderer installs or restores ambient bindings.
final class RenderContext {
  const RenderContext({
    this.subst,
    this.silent,
    this.owners,
    this.renames,
    this.activeMinWidth,
    this.activeMaxWidth,
    this.inStylesFile = false,
    this.screenVars,
    this.activeTokens,
    this.inConst = false,
  });

  static const empty = RenderContext();

  /// Bind only compiler-owned brightness reads. Embedded Dart predicates can
  /// also contain string literals and member names with the same spelling.
  String theme(String expr) {
    final test = screenVars?.darkExpression;
    if (test == null || !expr.contains(darkScheme)) return expr;
    if (expr == darkScheme) return '($test)';
    const prefix = 'final _condition = (';
    final unit = parseString(content: '$prefix$expr);', throwIfDiagnostics: false).unit;
    final reads = <(int, int)>[];
    void visit(ast.AstNode node) {
      if (node is ast.PrefixedIdentifier && node.toSource() == darkScheme) {
        reads.add((node.offset - prefix.length, node.end - prefix.length));
        return;
      }
      for (final child in node.childEntities.whereType<ast.AstNode>()) {
        visit(child);
      }
    }
    visit(unit);
    for (final (offset, end) in reads.reversed) {
      expr = expr.replaceRange(offset, end, '($test)');
    }
    return expr;
  }

  final Map<X, X>? subst;
  final Set<X>? silent;
  final Map<String, String>? owners, renames;
  final int? activeMinWidth, activeMaxWidth;
  final bool inStylesFile, inConst;
  final ScreenVars? screenVars;
  final List<Tok>? activeTokens;

  RenderContext copyWith({
    Map<X, X>? subst,
    Set<X>? silent,
    Map<String, String>? owners,
    Map<String, String>? renames,
    int? activeMinWidth,
    int? activeMaxWidth,
    bool? inStylesFile,
    ScreenVars? screenVars,
    List<Tok>? activeTokens,
    bool? inConst,
  }) => RenderContext(
    subst: subst ?? this.subst,
    silent: silent ?? this.silent,
    owners: owners ?? this.owners,
    renames: renames ?? this.renames,
    activeMinWidth: activeMinWidth ?? this.activeMinWidth,
    activeMaxWidth: activeMaxWidth ?? this.activeMaxWidth,
    inStylesFile: inStylesFile ?? this.inStylesFile,
    screenVars: screenVars ?? this.screenVars,
    activeTokens: activeTokens ?? this.activeTokens,
    inConst: inConst ?? this.inConst,
  );

  RenderContext withSubst(Map<X, X>? bindings) => copyWith(subst: bindings ?? const {});
  RenderContext withOwners(Map<String, String>? names) => copyWith(owners: names ?? const {});
  RenderContext withBounds(int? min, int? max) => RenderContext(
    subst: subst,
    silent: silent,
    owners: owners,
    renames: renames,
    activeMinWidth: min,
    activeMaxWidth: max,
    inStylesFile: inStylesFile,
    screenVars: screenVars,
    activeTokens: activeTokens,
    inConst: inConst,
  );
}

/// Const decisions depend on substitutions, owner renames and the active
/// breakpoint. Each nested scope gets its own memo. Only an explicit emission
/// records usage in the package's token and palette tables.
final class _Printer {
  _Printer(this.ctx, {this.record = false, this.onLocalRef});
  final RenderContext ctx;
  final bool record;
  final void Function()? onLocalRef;
  late final _constants = Map<X, bool>.identity();
  late Map<Tokens, Tokens> _tables = Map.identity();

  _Printer scope(RenderContext next) => _Printer(next, record: record, onLocalRef: onLocalRef).._tables = _tables;
  Tokens table(Tokens source) => record ? source : _tables[source] ??= source._preview();

  bool isConst(X x) {
    if (ctx.subst?[x] case final replacement? when !identical(x, replacement)) {
      return (x is Ref || x is ListX) && isConst(replacement);
    }
    if (x is Call || x is ListX) return _constants[x] ??= x._constant(this);
    return x._constant(this);
  }

  String write(X x, bool inConst, [String? expectedType]) {
    if (ctx.subst?[x] case final replacement? when !identical(x, replacement)) {
      return write(replacement, inConst);
    }
    return x._write(this, inConst, expectedType);
  }
}

/// A Dart expression being built.
sealed class X {
  const X();

  bool get k => isConst();
  bool isConst([RenderContext ctx = RenderContext.empty]) => _Printer(ctx).isConst(this);
  bool _constant(_Printer p);
  String _write(_Printer p, bool inConst, String? expectedType);

  /// Pure preview. The bool form is retained for older lowering code that
  /// passes only the enclosing const flag.
  String render([Object context = RenderContext.empty]) {
    final ctx = context is bool ? RenderContext(inConst: context) : context as RenderContext;
    return _Printer(ctx).write(this, ctx.inConst);
  }

  String renderTyped(bool inConst, String? expectedType, [RenderContext ctx = RenderContext.empty]) =>
      _Printer(ctx).write(this, inConst, expectedType);

  /// Package emission also registers declarations and usage for imports.
  String emit(RenderContext ctx, {void Function()? onLocalRef}) =>
      _Printer(ctx, record: true, onLocalRef: onLocalRef).write(this, ctx.inConst);

  /// Active edges in source order. A Ref's dormant body is not an occurrence
  /// of an expression in the generated widget. Count expressions are Dart
  /// source metadata on indexed loops, not child X nodes.
  void forEachChild(void Function(X child) visit) {
    switch (this) {
      case _StateMap s:
        visit(s.base);
        visit(s.map);
      case Lit() || Param() || Tap():
        break;
      case Pick p:
        for (final (_, value) in p.runs) {
          visit(value);
        }
      case Cond c:
        visit(c.item);
      case ForX f:
        if (f.data case final data?) visit(data);
        visit(f.body);
      case RecordX r:
        for (final (_, value) in r.fields) {
          visit(value);
        }
      case Then t:
        visit(t.target);
      case Fn f:
        visit(f.body);
      case Ref r:
        visit(r.call ?? r.body);
      case Call c:
        c.pos.forEach(visit);
        c.named.values.forEach(visit);
      case ListX l:
        l.items.forEach(visit);
      case Tok t:
        visit(t.value);
      case Named n:
        visit(n.inner);
    }
  }

  /// Compatibility for lowering code using the original visitor name.
  void visitChildren(void Function(X) visit) => forEachChild(visit);

  /// Copy only changed paths. Rebuild via the concrete subtype so a Sel,
  /// typed list, map or flex order can never be erased by a generic pass.
  X mapChildren(X Function(X child) fn) {
    switch (this) {
      case _StateMap s:
        final base = fn(s.base), map = fn(s.map) as MapX;
        return identical(base, s.base) && identical(map, s.map) ? s : _StateMap(map, base);
      case Lit() || Param() || Tap():
        return this;
      case Pick p:
        final runs = _mapPairs(p.runs, fn);
        return identical(runs, p.runs) ? p : Pick(runs, p.tokens);
      case Cond c:
        return c.withItem(fn(c.item));
      case ForX f:
        final data = f.data == null ? null : fn(f.data!), body = fn(f.body);
        return identical(data, f.data) && identical(body, f.body) ? f : f.withParts(data, body);
      case RecordX r:
        final fields = _mapPairs(r.fields, fn);
        return identical(fields, r.fields) ? r : RecordX(fields);
      case Then t:
        final target = fn(t.target);
        return identical(target, t.target) ? t : Then(target, t.suffix);
      case Fn f:
        final body = fn(f.body);
        return identical(body, f.body) ? f : Fn(f.params, body);
      case Ref r:
        return r.mapActive(fn);
      case Call c:
        final pos = _mapItems(c.pos, fn);
        Map<String, X>? named;
        for (final MapEntry(:key, :value) in c.named.entries) {
          final next = fn(value);
          if (!identical(value, next)) (named ??= Map.of(c.named))[key] = next;
        }
        return identical(pos, c.pos) && named == null ? c : c.rebuild(pos: pos, named: named);
      case ListX l:
        final items = _mapItems(l.items, fn);
        return identical(items, l.items) ? l : l.rebuild(items);
      case Tok t:
        final value = fn(t.value);
        return identical(value, t.value) ? t : Tok._mapped(t, value);
      case Named n:
        final inner = fn(n.inner);
        return identical(inner, n.inner) ? n : Named(n.name, inner);
    }
  }
}

List<X> _mapItems(List<X> items, X Function(X) fn) {
  List<X>? out;
  for (var i = 0; i < items.length; i++) {
    final next = fn(items[i]);
    if (!identical(items[i], next)) (out ??= List.of(items))[i] = next;
  }
  return out ?? items;
}

List<(K, X)> _mapPairs<K>(List<(K, X)> pairs, X Function(X) fn) {
  List<(K, X)>? out;
  for (var i = 0; i < pairs.length; i++) {
    final (key, value) = pairs[i];
    final next = fn(value);
    if (!identical(value, next)) (out ??= List.of(pairs))[i] = (key, next);
  }
  return out ?? pairs;
}

/// Preorder, once per identity. Returning false prunes this node's children.
/// Set [followRefCall] to false to inspect the original inlined bodies.
void walkTree(X root, bool Function(X node) visit, {bool followRefCall = true}) {
  final seen = Set<X>.identity();
  void walk(X x) {
    if (!seen.add(x) || !visit(x)) return;
    if (!followRefCall && x is Ref) {
      walk(x.body);
    } else {
      x.forEachChild(walk);
    }
  }

  walk(root);
}

// Mutable edge labels and child identities in source order. Keep the labels
// separate from the children so that, for example, moving an argument from
// positional to named cannot leave an identical sequence.
List<Object?> _irEdges(X node, {void Function(X)? visit}) {
  final edges = <Object?>[
    if (node is Ref) ...[node.call != null, node.forced, node.extractable],
    if (node is Call) ...[
      node.pos.length,
      ...node.named.keys,
      if (node is Sel)
        for (final e in node.renames.entries) (e.key, e.value),
    ],
    if (node is ListX) ...[node.items.length, ...?node.flexOrder, if (node is MapX) ...node.keys],
    if (node is Pick) ...[node.runs.length, for (final (width, _) in node.runs) width],
    if (node is RecordX) ...[node.fields.length, for (final (name, _) in node.fields) name],
    if (node is Cond) ...node.disjointTags,
  ];
  node.forEachChild((child) {
    edges.add(child);
    visit?.call(child);
  });
  return edges;
}

/// Exact active structure under one owner's bindings. No rendering, token
/// allocation, or expansion of a shared diamond for each incoming path.
bool sameActiveExpression(X left, X right, {Map<X, X> subst = const {}}) {
  Object attributes(X node) => switch (node) {
    Lit l => (l.code, l._isConst, l.stringValue, l.hostExpr),
    Param p => p.name,
    Tap t => (t.id, t.role, t.args, t.type, t.explicit, t.bindingKey),
    Pick p => p.tokens,
    Cond c => (c.testExpr, c.emitterOwned),
    ForX f => (f.binder, f.indexBinder, f.count, f.countExpr),
    RecordX() => (),
    Then t => t.suffix,
    Fn f => f.params,
    Ref r => (r.id, r.name, r.hint, r.pinned, r.paintBoundary),
    Sel s => (s.attr, s.otherOn),
    Call c => (c.name, c.ctorConst, c.hostCall),
    TypedListX l => l.elementType,
    ListX() => (),
    Tok t => (t.kind, t.key, t.use, t.cssVar, t.screenVars, t.tokens),
    Named n => n.name,
  };

  final seen = <(X, X)>{};
  bool same(X a, X b) {
    if (identical(a, b) || !seen.add((a, b))) return true;
    final av = subst[a] ?? a, bv = subst[b] ?? b;
    if (!identical(av, a) || !identical(bv, b)) {
      return !identical(av, a) && !identical(bv, b) && same(av, bv);
    }
    if (a.runtimeType != b.runtimeType || attributes(a) != attributes(b)) return false;
    final l = _irEdges(a), r = _irEdges(b);
    if (l.length != r.length) return false;
    for (var i = 0; i < l.length; i++) {
      final x = l[i], y = r[i];
      if (x is X && y is X ? !same(x, y) : x != y) return false;
    }
    return true;
  }

  return same(left, right);
}

/// An identity snapshot for checking that a persistent pass left its inputs
/// alone. Retain the original nodes, not a digest of their rendered values.
/// A fresh but equal child is still an edge change. Only the active edge of
/// a Ref is traversed, but both slots on the Ref itself are checked.
final class IrGraphFingerprint {
  IrGraphFingerprint.capture(Iterable<X> roots, {Map<X, X>? subst})
    : _subst = subst,
      _bindings = subst == null ? null : (Map<X, X>.identity()..addAll(subst)) {
    final seen = Set<X>.identity();
    void capture(X node) {
      if (!seen.add(node)) return;
      final slots = _slots(node, capture);
      if (slots.isNotEmpty) _nodes.add((node, slots));
    }

    roots.forEach(capture);
    subst?.keys.forEach(capture);
    subst?.values.forEach(capture);
  }

  final List<(X, List<Object?>)> _nodes = [];
  final Map<X, X>? _subst, _bindings;

  static List<Object?> _slots(X node, [void Function(X)? visit]) {
    final slots = _irEdges(node, visit: visit);
    if (node is Ref && node.call != null) slots.add(node.body);
    if (node is Call) slots.addAll([node.why, node.sourceNode]);
    return slots;
  }

  /// Throws [StateError] on the first changed binding or node in input order.
  void verifyUnchanged() {
    if (_bindings case final before?) {
      final current = _subst!;
      if (current.length != before.length || current.entries.any((e) => !identical(before[e.key], e.value))) {
        throw StateError('IR substitution bindings changed');
      }
    }
    for (final (index, (node, before)) in _nodes.indexed) {
      final after = _slots(node);
      if (after.length != before.length ||
          before.indexed.any((e) => e.$2 is X ? !identical(e.$2, after[e.$1]) : e.$2 != after[e.$1])) {
        throw StateError('IR ${node.runtimeType} at index $index changed');
      }
    }
  }
}

/// Every active node reached via more than one path across [roots] (including
/// descendants of shared nodes), compared strictly by object identity.
///
/// Path-sensitive passes that mutate [Ref.body] in place (narrowing viewport
/// bounds, propagating boolean branch facts, or forwarding enclosing layout
/// constraints) must reset those facts for any [Ref] in this set and visit
/// each [Ref] at most once, so one branch never corrupts another.
Set<X> sharedDagNodes(Iterable<X> roots, {bool followRefCall = true}) {
  final parentCount = Map<X, int>.identity();
  final visited = Set<X>.identity();
  void count(X x) {
    parentCount[x] = (parentCount[x] ?? 0) + 1;
    if (!visited.add(x)) return;
    if (!followRefCall && x is Ref) {
      count(x.body);
    } else {
      x.forEachChild(count);
    }
  }

  for (final root in roots) {
    count(root);
  }
  final shared = Set<X>.identity();
  void markShared(X x) {
    if (!shared.add(x)) return;
    if (!followRefCall && x is Ref) {
      markShared(x.body);
    } else {
      x.forEachChild(markShared);
    }
  }

  for (final e in parentCount.entries) {
    if (e.value > 1) markShared(e.key);
  }
  return shared;
}

/// Visit expression occurrences in their lexical scope. Memoizing just the
/// node here would lose an unbound occurrence of a shared guard reached both
/// inside and outside a loop. Data and counts are evaluated outside the loop.
void walkBindings(X root, Set<String> names, void Function(X, Set<String>) visit, {Map<X, X>? subst}) {
  final seen = <(X, Set<String>)>{};
  void walk(X x, Set<String> scope) {
    if (!seen.add((x, scope))) return;
    if (subst?[x] case final replacement? when !identical(x, replacement)) {
      walk(replacement, scope);
      return;
    }
    visit(x, scope);
    if (x is Fn) {
      walk(x.body, {...scope, ...x.binders});
    } else if (x is ForX) {
      if (x.data case final data?) walk(data, scope);
      walk(x.body, {...scope, ...x.binders});
    } else {
      x.forEachChild((child) => walk(child, scope));
    }
  }

  walk(root, names);
}

/// Keys absent from the active graph, compared strictly by object identity.
Set<X> unreachableKeys(X root, Iterable<X> keys, {bool followRefCall = true}) {
  final missing = Set<X>.identity()..addAll(keys);
  if (missing.isNotEmpty) {
    walkTree(root, (x) {
      missing.remove(x);
      return missing.isNotEmpty;
    }, followRefCall: followRefCall);
  }
  return missing;
}

/// A verified fold may replace several reads of the same parameter with a
/// single template read. Return just the old keys it consumes. A copied key
/// or a different parameter is not evidence of a surviving binding. A null
/// result means the fold would lose a binding and must be declined.
Set<X>? coalescedKeys(X before, X after, Map<X, X> subst, {bool beforeCalls = true}) {
  if (subst.isEmpty) return const {};
  final gone = unreachableKeys(after, subst.keys);
  if (gone.isEmpty) return gone;
  final removed = gone.difference(unreachableKeys(before, gone, followRefCall: beforeCalls));
  if (removed.isEmpty) return removed;
  (String, String)? binding(X? x) => switch (x) {
    Param p => (p.name, ''),
    Then(target: Param p, :final suffix) => (p.name, suffix),
    _ => null,
  };
  final live = {
    for (final e in subst.entries)
      if (!gone.contains(e.key))
        if (binding(e.value) case final path?) path,
  };
  return removed.every((key) => live.contains(binding(subst[key]))) ? removed : null;
}

/// Rewrite active edges once per (node identity, context key). Use a fresh
/// invocation per owner. [transform] can visit children in a different scope
/// or prune edges. Returning null maps the children in the current scope.
/// Context keys must remain stable throughout a pass.
X rewriteActiveDag<C>(
  X root,
  C initial,
  X? Function(X node, C context, X Function(X node, C context) visit) transform, {
  void Function(Ref oldRef, Ref newRef)? onCopyRef,
}) {
  final results = <C, Map<X, X>>{};
  X visit(X node, C context) {
    final memo = results.putIfAbsent(context, Map<X, X>.identity);
    if (memo[node] case final hit?) return hit;
    final next = transform(node, context, visit);
    if (next != null) return memo[node] = next;
    X descend(X child) => visit(child, context);
    return memo[node] = node is Ref ? node.mapActive(descend, onCopyRef: onCopyRef) : node.mapChildren(descend);
  }

  return visit(root, initial);
}

/// Preorder replacement. Null means descend, a replacement ends the visit.
/// [after] is called only on descended nodes, with their original and mapped
/// identities. A protected node is opaque. Remaps are committed only after successful
/// traversal and collision checks, including when a key is a rebuilt parent.
X rewriteTree(
  X root,
  X? Function(X node) transform, {
  Set<X>? protected,
  Map<X, X>? substToRemap,
  X Function(X before, X mapped)? after,
  void Function(Ref oldRef, Ref newRef)? onCopyRef,
  bool followRefCall = true,
}) {
  final memo = Map<X, X>.identity();
  X rewrite(X x) {
    if (protected?.contains(x) ?? false) return x;
    if (memo[x] case final cached?) return cached;
    final replacement = transform(x);
    if (replacement != null) return memo[x] = replacement;
    final X mapped;
    if (x is Ref && followRefCall) {
      mapped = x.mapActive(rewrite, onCopyRef: onCopyRef);
    } else if (x is Ref) {
      final body = rewrite(x.body);
      final next = identical(body, x.body) ? x : x.copy(body, x.call);
      if (!identical(next, x)) onCopyRef?.call(x, next);
      mapped = next;
    } else {
      mapped = x.mapChildren(rewrite);
    }
    return memo[x] = after?.call(x, mapped) ?? mapped;
  }

  final result = rewrite(root);
  if (identical(root, result)) return result;
  if ((protected != null && protected.isNotEmpty) || (substToRemap != null && substToRemap.isNotEmpty)) {
    // A replacement of an ancestor must not silently orphan a binding. A
    // caller may supply a larger map shared by several roots, so check only
    // keys that were actually reachable here.
    final remaining = Set<X>.identity()
      ..addAll(protected ?? const {})
      ..addAll(substToRemap?.keys ?? const []);
    final needed = Set<X>.identity();
    walkTree(root, (x) {
      if (remaining.remove(x)) needed.add(memo[x] ?? x);
      return remaining.isNotEmpty;
    }, followRefCall: followRefCall);
    if (unreachableKeys(result, needed, followRefCall: followRefCall).isNotEmpty) {
      throw StateError('Rewrite dropped a substitution key');
    }
  }
  if (substToRemap != null && substToRemap.keys.any((key) => !identical(memo[key] ?? key, key))) {
    final next = Map<X, X>.identity();
    for (final MapEntry(:key, :value) in substToRemap.entries) {
      final mapped = memo[key] ?? key;
      if (next.containsKey(mapped)) throw StateError('Two substitution keys mapped to the same node');
      next[mapped] = value;
    }
    substToRemap
      ..clear()
      ..addAll(next);
  }
  return result;
}

final _quoted = RegExp(r"'((?:[^'\\$]|\\.)*)'");
final _identStart = RegExp(r'^[A-Za-z0-9_]');
final _tokHexRx = RegExp(r'0x([0-9A-Fa-f]{8})');

/// [code] with the owners of states its strings name as their parameters
/// ([RenderContext.owners]), after [RenderContext.renames]: `'tab2:hover'` is `'$id:hover'`,
/// `'tab2'` is `id`.
String ownedCode(String code, [RenderContext ctx = RenderContext.empty]) => owned(code, ctx).$1;

/// [ownedCode], and whether it put a parameter in.
(String, bool) owned(String code, [RenderContext ctx = RenderContext.empty]) {
  final owners = ctx.owners ?? const {}, renames = ctx.renames ?? const {};
  if ((owners.isEmpty && renames.isEmpty) || !code.contains("'")) return (code, false);
  var param = false;
  final out = code.replaceAllMapped(_quoted, (m) {
    final body = m[1]!;
    final whole = renames[body] ?? body;
    if (owners[whole] case final p?) {
      param = true;
      return p;
    }
    if (whole != body) return "'$whole'";
    var hit = false;
    final parts = body.split(' ');
    for (var i = 0; i < parts.length; i++) {
      if (ownerOf(parts[i]) case (final name, final at)) {
        final to = renames[name] ?? name;
        final p = owners[to];
        if (p == null && to == name) continue;
        final after = parts[i].substring(at + name.length);
        // `${p}` where an identifier letter follows it or `p` is a property access (e.g. `widget.id`).
        final ref = ((p != null && p.contains('.')) || _identStart.hasMatch(after)) ? '\${$p}' : '\$$p';
        parts[i] = '${parts[i].substring(0, at)}${p == null ? to : ref}$after';
        param |= p != null;
        hit = true;
      }
    }
    return hit ? "'${parts.join(' ')}'" : m[0]!;
  });
  return (out, param);
}

/// A state read as the emitter holds it (`context.state(base, {':hover':
/// x})`) written with Flutter's states: a [WidgetStateMap] whose first key
/// that is on wins, the most specific first and `WidgetState.any`, the
/// base, last, as `WidgetStateProperty.fromMap` resolves it.
String _stateRead(Call c, _Printer p) {
  final map = _StateMap.of(c.pos.last, c.pos[c.pos.length - 2])!;
  final lead = [for (final arg in c.pos.take(c.pos.length - 2)) p.write(arg, false)];
  final named = [for (final e in c.named.entries) '${e.key}: ${p.write(e.value, false)}'];
  return '${c.name}(${[...lead, p.write(map, false), ...named].join(', ')})';
}

/// A state read's map with its base, as Flutter's `WidgetStateMap`
/// ([_stateRead]); a choice between two maps of one widget's uses ([Sel])
/// a choice between two such.
class _StateMap extends Lit {
  _StateMap(this.map, this.base) : super('');
  final MapX map;
  final X base;

  static X? of(X x, X base) => switch (x) {
    MapX m => _StateMap(m, base),
    Sel s => switch ((of(s.on, base), of(s.off, base))) {
      (final on?, final off?) => Sel(s.attr, s.flag, on, off, renames: s.renames, otherOn: s.otherOn),
      _ => null,
    },
    _ => null,
  };

  List<(String, bool)> _keys(_Printer p) => [for (final k in map.keys) stateKeyCode(k, p.ctx)];

  @override
  bool _constant(_Printer p) => p.isConst(base) && map.items.every(p.isConst) && _keys(p).every((k) => k.$2);

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final keys = _keys(p);
    final konst = p.isConst(this);
    final inner = inConst || konst;
    final entries = [
      for (var i = map.items.length - 1; i >= 0; i--) '${keys[i].$1}: ${p.write(map.items[i], inner)}',
      'WidgetState.any: ${p.write(base, inner)}',
    ];
    return '${!inConst && konst ? 'const ' : ''}{${entries.join(', ')},}';
  }
}

/// The Flutter state a CSS state key is, and whether it is a constant: an
/// element's own (`:hover`) a [WidgetState] (`WidgetState.hovered`), two
/// at once both (`WidgetState.hovered & WidgetState.pressed`),
/// `:focus-visible` and `:focus-within` the runtime's `focusVisible` and
/// `focusWithin`; any other (another element's, the colour scheme's,
/// `:placeholder-shown`) a `CssState` of the key.
(String, bool) stateKeyCode(String key, [RenderContext ctx = RenderContext.empty]) {
  if (key.startsWith(':') && !key.contains(' ')) {
    final parts = [for (final a in cssStateAtoms(key.substring(1))) _flutterStates[a]];
    if (parts.length == 1 && parts.single != null) return (parts.single!, !parts.single!.startsWith('~'));
    if (parts.length == 2 && parts.every((p) => p != null && (p.startsWith('WidgetState.') || p.startsWith('~')))) {
      return (parts.join(' & '), false);
    }
  }
  final (code, param) = owned(str(key), ctx);
  return ('CssState($code)', !param);
}

const _flutterStates = {
  'hover': 'WidgetState.hovered',
  'active': 'WidgetState.pressed',
  'focus': 'WidgetState.focused',
  'checked': 'WidgetState.selected',
  'disabled': 'WidgetState.disabled',
  'not(:checked)': '~WidgetState.selected',
  'not(:disabled)': '~WidgetState.disabled',
  'focus-visible': 'focusVisible',
  'focus-within': 'focusWithin',
};

/// `hover:not(:checked)` as `hover` and `not(:checked)`.
List<String> cssStateAtoms(String s) {
  final out = <String>[];
  var depth = 0, start = 0;
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (ch == '(') depth++;
    if (ch == ')') depth--;
    if (ch == ':' && depth == 0) {
      out.add(s.substring(start, i));
      start = i + 1;
    }
  }
  out.add(s.substring(start));
  return out.where((a) => a.isNotEmpty).toList();
}

/// [test] with each `context.isOn('key')` in it written with Flutter's
/// states: the nearest owner's `context.isOn(WidgetState.focused)`,
/// another's `context.isOn(WidgetState.hovered, 'card')`, a key of
/// several or none an element's `context.isOn(CssState('...'))`.
String typedIsOn(String test) => test.replaceAllMapped(RegExp(r"context\.isOn\('([^']*)'\)"), (m) {
  final key = m[1]!;
  if (key.startsWith(':') && !key.contains(' ')) return 'context.isOn(${stateKeyCode(key).$1})';
  final at = key.indexOf(':');
  if (!key.contains(' ') && at > 0 && !key.startsWith('scheme:')) {
    return "context.isOn(${stateKeyCode(key.substring(at)).$1}, '${key.substring(0, at)}')";
  }
  return 'context.isOn(CssState(${str(key)}))';
});

/// The owner a part of a state key names, and where: `tab2` in
/// `tab2:hover` and in `anim:tab2`.
(String, int)? ownerOf(String part) {
  if (part.startsWith('anim:')) return (part.substring(5), 5);
  final at = part.indexOf(':');
  return at > 0 ? (part.substring(0, at), 0) : null;
}

/// Code written as it is: a number, a string, a name.
class Lit extends X {
  const Lit(this.code, {bool k = true, this.stringValue, this.hostExpr = false}) : _isConst = k;
  Lit.string(String value) : this(str(value), stringValue: value);
  // Keep the underlying string for record schemas and asset references.
  final String? stringValue;
  final String code;
  final bool _isConst;
  final bool hostExpr;
  @override
  bool _constant(_Printer p) => _isConst && !owned(code, p.ctx).$2;

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final owned = ownedCode(code, p.ctx);
    final text = hostExpr || stringValue != null ? owned : p.ctx.theme(owned);
    if (expectedType != null && expectedType != 'double' && text.startsWith('$expectedType.')) {
      final member = text.substring(expectedType.length + 1);
      if (_staticMemberName.hasMatch(member)) return '.$member';
    }
    return text;
  }
}

/// Whether an active node matches [test], excluding subtrees rooted at [skip].
bool anyInTree(X root, bool Function(X) test, {bool Function(X)? skip}) {
  var found = false;
  walkTree(root, (x) {
    if (found || (skip?.call(x) ?? false)) return false;
    found = test(x);
    return !found;
  });
  return found;
}

/// Whether [x] holds any of [subst]'s keys.
bool touches(X x, Map<X, X> subst) => subst.isNotEmpty && anyInTree(x, subst.containsKey);

/// The viewport's width where a widget is built; a build reads it once
/// ([readSizeOnce]).
const viewportWidth = 'MediaQuery.sizeOf(context).width';

/// The name of the breakpoint at [from] px: Tailwind's where it is one of
/// its screens (`sm` 640, `lg` 1024), else `bp900`.
String breakpointName(int from) => const {640: 'sm', 768: 'md', 1024: 'lg', 1280: 'xl', 1536: 'xxl'}[from] ?? 'bp$from';

/// [body], a build's return expression, with the viewport's size read once
/// before it: (the locals, the expression reading them). The size is the
/// same under every context of one build.
(List<String>, String) readSizeOnce(String body) => readSizeOnceBlock(const [], body);

/// Hoists `MediaQuery.sizeOf(context)`, theme color palette lookups, and screen
/// state-scope lookups once across [hoistedLocals] (`(name, rhs)`) and [body].
(List<String>, String) readSizeOnceBlock(
  List<(String, String)> hoistedLocals,
  String body, {
  Set<String> reserved = const {},
}) {
  final (sizeLocals, sizeBody) = _readSizeOnceCore(hoistedLocals, body, reserved: reserved);
  final (colLocals, colBody) = _hoistPaletteColors(sizeLocals, sizeBody, reserved: reserved);
  return _hoistStateScope(colLocals, colBody, reserved: reserved);
}

final _paletteReadRx = RegExp(r'\b((?:styles\.)?(?:_Colors|[A-Z][A-Za-z0-9_]*Colors)\.of\(context\))\.');
final _stateScopeReadRx = RegExp(r'\b(_[A-Za-z0-9_]*StateScope\.of\(context\))\.');

(List<String>, String) _hoistPaletteColors(List<String> locals, String body, {Set<String> reserved = const {}}) {
  final allText = [...locals, body].join('\n');
  final matches = _paletteReadRx.allMatches(allText).toList();
  if (matches.length < 2) return (locals, body);
  final expr = matches.first[1]!;
  final count = matches.where((m) => m[1] == expr).length;
  if (count < 2) return (locals, body);
  String free(String base) {
    for (var n = base, i = 2; ; n = '$base$i', i++) {
      if (!reserved.contains(n) &&
          !RegExp(r'(?<![\w.$])' + RegExp.escape(n) + r'(?![\w$]|\s*:(?!:))').hasMatch(allText)) {
        return n;
      }
    }
  }

  final name = free('colors');
  return (
    ['final $name = $expr;', for (final l in locals) l.replaceAll('$expr.', '$name.')],
    body.replaceAll('$expr.', '$name.'),
  );
}

(List<String>, String) _hoistStateScope(List<String> locals, String body, {Set<String> reserved = const {}}) {
  final allText = [...locals, body].join('\n');
  final matches = _stateScopeReadRx.allMatches(allText).toList();
  if (matches.length < 2) return (locals, body);
  final expr = matches.first[1]!;
  final scopeClass = expr.substring(0, expr.indexOf('.'));
  if (body.contains('$scopeClass(')) return (locals, body);
  final count = matches.where((m) => m[1] == expr).length;
  if (count < 2) return (locals, body);
  String free(String base) {
    for (var n = base, i = 2; ; n = '$base$i', i++) {
      if (!reserved.contains(n) &&
          !RegExp(r'(?<![\w.$])' + RegExp.escape(n) + r'(?![\w$]|\s*:(?!:))').hasMatch(allText)) {
        return n;
      }
    }
  }

  final name = free('state');
  return (
    ['final $name = $expr;', for (final l in locals) l.replaceAll('$expr.', '$name.')],
    body.replaceAll('$expr.', '$name.'),
  );
}

/// Whether [expr] is a single `const ...` constructor/collection literal
/// with no trailing member access, operator, or cascade.
bool isWholeConstExpr(String expr) {
  final s = expr.trim();
  if (!s.startsWith('const ')) return false;
  var i = 6;
  while (i < s.length && s.codeUnitAt(i) == 32) {
    i++;
  }
  if (i >= s.length) return false;
  // Untyped dot-shorthands (`const .all(8)`) have no context type on a
  // standalone `const x = ...;` local declaration.
  if (s.codeUnitAt(i) == 46 /* . */ ) return false;
  var angle = 0;
  while (i < s.length) {
    final ch = s.codeUnitAt(i);
    if (ch == 60 /* < */ ) {
      angle++;
    } else if (ch == 62 /* > */ ) {
      if (angle == 0) return false;
      angle--;
    } else if (angle == 0 && (ch == 40 /* ( */ || ch == 91 /* [ */ || ch == 123 /* { */ )) {
      break;
    }
    i++;
  }
  if (i >= s.length) return false;
  // Untyped dot-shorthands (`const .all(8)`) have no context type on a
  // standalone `const x = ...;` local declaration.
  if (s.codeUnitAt(i) == 46 /* . */ ) return false;
  final open = s.codeUnitAt(i);
  final close = open == 40 ? 41 : (open == 91 ? 93 : 125);
  var depth = 0;
  var inStr = 0;
  var rawStr = false;
  var esc = false;
  for (; i < s.length; i++) {
    final ch = s.codeUnitAt(i);
    if (inStr != 0) {
      if (esc) {
        esc = false;
      } else if (!rawStr && ch == 92 /* \ */ ) {
        esc = true;
      } else if (ch == inStr) {
        inStr = 0;
        rawStr = false;
      }
      continue;
    }
    if (ch == 39 /* ' */ || ch == 34 /* " */ ) {
      inStr = ch;
      rawStr = i > 0 && s.codeUnitAt(i - 1) == 114 /* r */;
      continue;
    }
    if (ch == open) {
      depth++;
    } else if (ch == close) {
      depth--;
      if (depth == 0) return i == s.length - 1;
    }
  }
  return false;
}

String localDecl(String name, String expr, {String? type}) {
  final trimmed = expr.trimLeft();
  if (type != null) {
    if (isWholeConstExpr(trimmed) ||
        (trimmed.startsWith('const .') && isWholeConstExpr('const _${trimmed.substring(6)}'))) {
      return 'const $type $name = ${trimmed.substring(6)};';
    }
    return 'final $type $name = $expr;';
  }
  if (isWholeConstExpr(trimmed)) return 'const $name = ${trimmed.substring(6)};';
  return 'final $name = $expr;';
}

(List<String>, String) _readSizeOnceCore(
  List<(String, String)> hoistedLocals,
  String body, {
  Set<String> reserved = const {},
}) {
  const w = viewportWidth, h = 'MediaQuery.sizeOf(context).height';
  final reads = w.split('.width').first;
  final allText = [for (final (n, e) in hoistedLocals) '$n = $e', body].join('\n');
  if (!allText.contains(reads)) {
    return ([for (final (n, e) in hoistedLocals) localDecl(n, e)], body);
  }
  final hasH = allText.contains(h);
  final takenNames = {...reserved, for (final (n, _) in hoistedLocals) n};
  // A name the expression already uses for something else is left to it.
  String free(String name) {
    for (var n = name, i = 2; ; n = '$name$i', i++) {
      if (!takenNames.contains(n) &&
          !RegExp(r'(?<![\w.$])' + RegExp.escape(n) + r'(?![\w$]|\s*:(?!:))').hasMatch(allText)) {
        return n;
      }
    }
  }

  if (!hasH && allText.split(reads).length - 1 == allText.split(w).length - 1) {
    final wCount = allText.split(w).length - 1;
    if (wCount == 1) {
      return (
        [for (final (n, e) in hoistedLocals) localDecl(n, e.replaceAll(w, 'context.w'))],
        body.replaceAll(w, 'context.w'),
      );
    }
    final name = free('width');
    return (
      ['final $name = context.w;', for (final (n, e) in hoistedLocals) localDecl(n, e.replaceAll(w, name))],
      body.replaceAll(w, name),
    );
  }
  if (hasH && allText.split(reads).length - 1 == allText.split(h).length - 1) {
    final hCount = allText.split(h).length - 1;
    if (hCount == 1) {
      return (
        [for (final (n, e) in hoistedLocals) localDecl(n, e.replaceAll(h, 'context.h'))],
        body.replaceAll(h, 'context.h'),
      );
    }
    final name = free('height');
    return (
      ['final $name = context.h;', for (final (n, e) in hoistedLocals) localDecl(n, e.replaceAll(h, name))],
      body.replaceAll(h, name),
    );
  }
  final name = free('size');
  return (
    ['final $name = $reads;', for (final (n, e) in hoistedLocals) localDecl(n, e.replaceAll(reads, name))],
    body.replaceAll(reads, name),
  );
}

/// A value that changes with the viewport's width (FORMAT v1.3 ranges):
/// [runs] are (the width a run starts at, its value), in order; the first
/// starts at 0. A text style that changes is one responsive token of
/// [tokens], named once and called with the context.
class Pick extends X {
  Pick(this.runs, this.tokens);
  final List<(int, X)> runs;
  final Tokens tokens;

  @override
  bool _constant(_Printer p) {
    final active = _activeRuns(p.ctx);
    return active.length == 1 && p.isConst(active.single.$3);
  }

  List<(int, int?, X)> _activeRuns(RenderContext ctx) {
    final loBound = ctx.activeMinWidth ?? 0;
    final hiBound = ctx.activeMaxWidth;
    final out = <(int, int?, X)>[];
    for (var i = 0; i < runs.length; i++) {
      final lo = runs[i].$1;
      final hi = i + 1 < runs.length ? runs[i + 1].$1 : null;
      if (hi != null && hi <= loBound) continue;
      if (hiBound != null && lo >= hiBound) continue;
      final effLo = lo < loBound ? loBound : lo;
      final effHi = hiBound == null ? hi : (hi == null || hiBound < hi ? hiBound : hi);
      out.add((effLo, effHi, runs[i].$2));
    }
    return out.isEmpty ? [(runs.first.$1, null, runs.first.$2)] : out;
  }

  /// The width test chain, `w >= 1024 ? b : a`, over [w], or `w.bp(base, const {...})`
  /// when 3+ pure-constant breakpoints exist.
  String chain(String w, String Function(X) r) {
    if (runs.length >= 3 && runs.every((run) => _isBpValue(run.$2))) {
      final base = r(runs.first.$2);
      final entries = [for (final (from, v) in runs.skip(1)) '${tokens.breakpoint(from)}: ${r(v)}'];
      return '$w.bp($base, const {${entries.join(', ')}})';
    }
    var out = r(runs.first.$2);
    for (final (from, v) in runs.skip(1)) {
      out = '$w >= ${tokens.breakpoint(from)} ? ${r(v)} : $out';
    }
    return out;
  }

  static bool _isBpValue(X x, [_Printer? p]) {
    if (!(p?.isConst(x) ?? x.k)) return false;
    return switch (x) {
      Lit() || Tok() => true,
      Call c => _bpValueCall(c.name),
      ListX l => l.items.every((item) => _isBpValue(item, p)),
      _ => false,
    };
  }

  static bool _bpValueCall(String name) {
    final head = name.split('.').first;
    return const {
      'EdgeInsets',
      'EdgeInsetsDirectional',
      'TextStyle',
      'BoxDecoration',
      'GradientBand',
      'InnerShadow',
      'Color',
      'Offset',
      'Size',
      'Alignment',
      'AlignmentDirectional',
      'FractionalOffset',
      'BorderRadius',
      'Radius',
      'Border',
      'BorderSide',
      'BoxConstraints',
      'BoxShadow',
      'Shadow',
      'LinearGradient',
      'RadialGradient',
      'SweepGradient',
      'GradientRotation',
      'ColorFilter',
      'DecorationImage',
      'FaceMetrics',
      'InlineFont',
      'Timing',
      'Steps',
      'Cubic',
      'AutoEdges',
      'FontFeature',
      'FontVariation',
    }.contains(head);
  }

  static final _numLit = RegExp(r'^-?(?:\d+(?:\.\d+)?|double\.infinity)$');

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final active = _activeRuns(p.ctx);
    String renderArm(int lo, int? hi, X v, {bool armConst = false, String? typeOverride}) =>
        p.scope(p.ctx.withBounds(lo, hi)).write(v, armConst, typeOverride);

    if (active.length == 1) {
      final (lo, hi, v) = active.single;
      return renderArm(lo, hi, v, armConst: inConst, typeOverride: expectedType);
    }
    final tokens = p.table(this.tokens);
    if (p.ctx.activeMinWidth == null &&
        p.ctx.activeMaxWidth == null &&
        !tokens.sourceOnly &&
        runs.every((r) => r.$2 is Tok && (r.$2 as Tok).kind == 't' && p.isConst(r.$2))) {
      return '${tokens.responsive(this)}(context)';
    }
    final armType = active.any((a) => _isNullExpr(a.$3)) ? null : expectedType;
    if (active.length == 2) {
      final a0 = renderArm(active[0].$1, active[0].$2, active[0].$3, typeOverride: armType);
      final a1 = renderArm(active[1].$1, active[1].$2, active[1].$3, typeOverride: armType);
      final bp = tokens.breakpoint(active[1].$1);
      if (a0 == 'false' && a1 == 'true') return '($viewportWidth >= $bp)';
      if (a0 == 'true' && a1 == 'false') return '($viewportWidth < $bp)';
      return '($viewportWidth >= $bp ? $a1 : $a0)';
    }

    // When 3+ active bands take only 2 distinct rendered values (e.g.
    // alternating `A, B, A, B` or `A, B, A`), emit a single boolean interval
    // predicate `((w >= b1 && w < b2) || w >= b3 ? A : B)` (or bare `(cond)`
    // for `bool` arms) whenever shorter than `.bp(...)` / nested ternaries.
    final renderedArms = [for (final (lo, hi, v) in active) renderArm(lo, hi, v, typeOverride: armType)];
    String? compactTwoVal;
    final distinctVals = renderedArms.toSet().toList();
    if (distinctVals.length == 2) {
      String intervalCond(String target) {
        final clauses = <String>[];
        var idx = 0;
        while (idx < active.length) {
          if (renderedArms[idx] != target) {
            idx++;
            continue;
          }
          var end = idx;
          while (end + 1 < active.length && renderedArms[end + 1] == target) {
            end++;
          }
          final hasLow = idx > 0;
          final hasHigh = end + 1 < active.length;
          if (hasLow && hasHigh) {
            clauses.add(
              '($viewportWidth >= ${tokens.breakpoint(active[idx].$1)} && $viewportWidth < ${tokens.breakpoint(active[end + 1].$1)})',
            );
          } else if (hasLow) {
            clauses.add('$viewportWidth >= ${tokens.breakpoint(active[idx].$1)}');
          } else if (hasHigh) {
            clauses.add('$viewportWidth < ${tokens.breakpoint(active[end + 1].$1)}');
          }
          idx = end + 1;
        }
        if (clauses.length == 1 && clauses.single.startsWith('(') && clauses.single.endsWith(')')) {
          return clauses.single.substring(1, clauses.single.length - 1);
        }
        return clauses.join(' || ');
      }

      final v0 = distinctVals[0], v1 = distinctVals[1];
      if (v0 == 'true' && v1 == 'false') {
        compactTwoVal = '(${intervalCond('true')})';
      } else if (v0 == 'false' && v1 == 'true') {
        compactTwoVal = '(${intervalCond('true')})';
      } else {
        final c0 = intervalCond(v0);
        final c1 = intervalCond(v1);
        final opt0 = '($c0 ? $v0 : $v1)';
        final opt1 = '($c1 ? $v1 : $v0)';
        compactTwoVal = opt0.length <= opt1.length ? opt0 : opt1;
      }
    }

    int hoistedLen(String s) => s.replaceAll(viewportWidth, 'width').length;

    if (active.length >= 3 && active.every((a) => _isBpValue(a.$3, p) && !_isNullExpr(a.$3))) {
      // Disable dot-shorthands inside `.bp(...)` when the target Flutter
      // parameter is a supertype (e.g. `EdgeInsetsGeometry`, `AlignmentGeometry`,
      // `BoxBorder`, `BorderRadiusGeometry`, `Decoration`) where Dart 3.10
      // generic `T` inference cannot resolve subtype dot-shorthands.
      final bpArmType = _bpSupertypeArms.contains(armType) ? null : armType;
      final base = renderArm(
        active.first.$1,
        active.first.$2,
        active.first.$3,
        armConst: false,
        typeOverride: bpArmType,
      );
      final vals = [
        for (final (lo, hi, v) in active.skip(1)) (lo, renderArm(lo, hi, v, armConst: true, typeOverride: bpArmType)),
      ];
      final allRendered = [base, for (final (_, s) in vals) s];
      final allNum = allRendered.every(_numLit.hasMatch);
      final hasFloat = allNum && allRendered.any((s) => s.contains('.'));
      final typeArg = (hasFloat || (allNum && expectedType == 'double')) ? '<double>' : '';
      final entries = [for (final (lo, s) in vals) '${tokens.breakpoint(lo)}: $s'];
      final bpOut = '$viewportWidth.bp$typeArg($base, const {${entries.join(', ')}})';
      if (compactTwoVal != null && hoistedLen(compactTwoVal) < hoistedLen(bpOut)) {
        return compactTwoVal;
      }
      return bpOut;
    }

    var out = renderedArms.first;
    for (var i = 1; i < active.length; i++) {
      out = '$viewportWidth >= ${tokens.breakpoint(active[i].$1)} ? ${renderedArms[i]} : $out';
    }
    final ternaryOut = '($out)';
    if (compactTwoVal != null && hoistedLen(compactTwoVal) < hoistedLen(ternaryOut)) {
      return compactTwoVal;
    }
    return ternaryOut;
  }
}

/// Parameter-bearing guards are represented by identifiers, never by matches
/// in emitted source. Only the compatibility boundary parses Dart.
sealed class CondTest {
  const CondTest();

  /// State lowering can introduce an explicit parameter, for example
  /// focusVisible forwarded from an enclosing StateOwner. A private field
  /// or notifier expression without such a read stays a state predicate.
  static CondTest loweredState(String source, Set<String> params) {
    if (params.isNotEmpty) {
      final parsed = parse(source);
      if (parsed.referencedParams.any(params.contains)) return parsed;
    }
    return StateExprTest(source);
  }

  static CondTest parse(String source) {
    final code = source.trim();
    if (code == 'true' || code == 'false') return RawTest(code);
    if (code == 'context.isDark') return MediaTest(code);
    const prefix = 'bool guard() => ';
    final result = parseString(content: '$prefix$code\n;', throwIfDiagnostics: false);
    if (result.errors.isNotEmpty || result.unit.declarations.length != 1) return RawTest(code);
    final body = (result.unit.declarations.single as ast.FunctionDeclaration).functionExpression.body;
    if (body is! ast.ExpressionFunctionBody) return RawTest(code);

    String text(ast.Expression e) => code.substring(e.offset - prefix.length, e.end - prefix.length);
    String? param(ast.Expression e) => switch (e) {
      ast.SimpleIdentifier(:final name) when name != 'context' => name,
      ast.PrefixedIdentifier(:final prefix, :final identifier) when prefix.name == 'widget' => 'widget.${identifier.name}',
      _ => null,
    };

    // For compound value expressions outside the small boolean grammar
    // (e.g. rows.any((row) => row.visible) or count > 0), retain the exact
    // ranges of free reads. A member, a local and a quoted word are not reads.
    late final free = dartUnitFreeRefs(result.unit);
    // The free-reference walker correctly sees only the receiver of a
    // member access. For widget.foo it is the field we have to rename.
    late final widgetFields = () {
      final fields = <int, ast.PrefixedIdentifier>{};
      void collect(ast.AstNode node) {
        if (node is ast.PrefixedIdentifier && node.prefix.name == 'widget') fields[node.offset] = node;
        for (final child in node.childEntities.whereType<ast.AstNode>()) {
          collect(child);
        }
      }
      collect(body.expression);
      return fields;
    }();
    CondTest read(ast.Expression e) {
      if (e is ast.ParenthesizedExpression) return read(e.expression);
      if (e is ast.PrefixExpression && e.operator.lexeme == '!') {
        return NotTest._parsed(read(e.operand), e.operand is ast.ParenthesizedExpression);
      }
      if (param(e) case final id?) return BoolParamTest(id);
      if (e is ast.BinaryExpression) {
        final op = e.operator.lexeme, lhs = e.leftOperand, rhs = e.rightOperand;
        if (op == '&&' || op == '||') {
          final parts = <CondTest>[];
          final gaps = <String>[];
          var start = e.offset;
          // Keep the original grouping and operator spelling. State-key
          // proofs compare the source of each guard with its exact negation.
          void collect(ast.Expression child) {
            if (child is ast.BinaryExpression && child.operator.lexeme == op) {
              collect(child.leftOperand);
              collect(child.rightOperand);
            } else {
              final term = child.unParenthesized;
              gaps.add(code.substring(start - prefix.length, term.offset - prefix.length));
              parts.add(read(term));
              start = term.end;
            }
          }

          collect(e);
          gaps.add(code.substring(start - prefix.length, e.end - prefix.length));
          return op == '&&' ? AndTest._parsed(parts, gaps) : OrTest._parsed(parts, gaps);
        }
        if ((op == '==' || op == '!=') && param(lhs) != null) {
          final name = param(lhs)!;
          if (rhs is ast.NullLiteral) return op == '!=' ? NotNullTest(name) : IsNullTest(name);
          if (rhs is ast.SimpleStringLiteral ||
              rhs is ast.IntegerLiteral ||
              rhs is ast.DoubleLiteral ||
              rhs is ast.BooleanLiteral) {
            final eq = EqTest(name, text(rhs));
            return op == '==' ? eq : NotTest(eq);
          }
        }
      }
      final s = text(e);
      if (s.startsWith('context.isOn(') ||
          s.startsWith('context.state') ||
          s.contains('StateScope.of(') ||
          (e is ast.PrefixedIdentifier && e.prefix.name.startsWith('_') && e.identifier.name == 'value')) {
        return StateExprTest(s);
      }
      final media = e.beginToken.lexeme == 'width' ||
          e.beginToken.lexeme == 'height' ||
          s.startsWith('MediaQuery.') ||
          s == 'context.isDark' ||
          s.startsWith('context.w') ||
          s.startsWith('context.h');
      final reads = <(int, int, String)>[];
      for (final r in free) {
        if (r.offset < e.offset || r.offset >= e.end || r.name == 'context') continue;
        final start = r.offset - e.offset;
        if (r.name == 'widget') {
          if (widgetFields[r.offset] case final field?) {
            reads.add((start, field.end - e.offset, 'widget.${field.identifier.name}'));
          }
        } else if (!media || !const {'MediaQuery', 'Orientation', 'Brightness', 'width', 'height'}.contains(r.name)) {
          reads.add((start, start + r.name.length, r.name));
        }
      }
      if (media && reads.isEmpty) return MediaTest(s);
      return reads.isEmpty ? RawTest(s) : ParamExprTest._(s, reads);
    }

    return read(body.expression);
  }

  Set<String> get referencedParams => switch (this) {
    _ParamTest(:final name) => {_unqualified(name)},
    ParamExprTest(:final _reads) => {for (final (_, _, name) in _reads) _unqualified(name)},
    NotTest(:final inner) => inner.referencedParams,
    _Terms(:final terms) => {for (final term in terms) ...term.referencedParams},
    StateExprTest() || MediaTest() || RawTest() => const {},
  };

  static String _unqualified(String name) => name.startsWith('widget.') ? name.substring(7) : name;

  CondTest renameParams(Map<String, String> renames) {
    if (renames.isEmpty) return this;
    String renamed(String name) {
      if (renames[name] case final changed?) return changed;
      final next = renames[_unqualified(name)];
      if (name.startsWith('widget.') && next != null) {
        return next.startsWith('widget.') ? next : 'widget.$next';
      }
      return name;
    }

    switch (this) {
      case ParamExprTest(:final expr, :final _reads):
        final out = StringBuffer();
        final next = <(int, int, String)>[];
        var offset = 0;
        for (final (at, end, name) in _reads) {
          final target = renamed(name);
          out.write(expr.substring(offset, at));
          final interpolation = target.contains('.') && at > 0 && expr[at - 1] == r'$';
          if (interpolation) out.write('{');
          final start = out.length;
          out.write(target == name ? expr.substring(at, end) : target);
          next.add((start, out.length, target));
          if (interpolation) out.write('}');
          offset = end;
        }
        out.write(expr.substring(offset));
        final text = out.toString();
        return text == expr ? this : ParamExprTest._(text, next);
      case _ParamTest p:
        final to = renamed(p.name);
        if (to == p.name) return this;
        return switch (p) {
          BoolParamTest() => BoolParamTest(to),
          IsNullTest() => IsNullTest(to),
          NotNullTest() => NotNullTest(to),
          EqTest(:final valueLiteral) => EqTest(to, valueLiteral),
        };
      case NotTest(:final inner):
        final next = inner.renameParams(renames);
        return identical(inner, next) ? this : NotTest._parsed(next, (this as NotTest)._grouped);
      case _Terms(:final terms):
        final next = [for (final t in terms) t.renameParams(renames)];
        if (next.indexed.every((pair) => identical(pair.$2, terms[pair.$1]))) return this;
        final gaps = (this as _Terms)._gaps;
        return this is AndTest ? AndTest._parsed(next, gaps) : OrTest._parsed(next, gaps);
      case StateExprTest() || MediaTest() || RawTest():
        return this;
    }
  }

  /// Rewrite state and media code without ever changing a parameter literal.
  CondTest mapExpressions(String Function(String) fn) => switch (this) {
    _ParamTest() || ParamExprTest() => this,
    NotTest(:final inner) => NotTest(inner.mapExpressions(fn)),
    AndTest(:final terms) => AndTest([for (final t in terms) t.mapExpressions(fn)]),
    OrTest(:final terms) => OrTest([for (final t in terms) t.mapExpressions(fn)]),
    StateExprTest(:final rawStateExpr) => StateExprTest(fn(rawStateExpr)),
    MediaTest(:final rawMediaExpr) => MediaTest(fn(rawMediaExpr)),
    RawTest(:final expr) => RawTest(fn(expr)),
  };

  CondTest negate() => switch (this) {
    NotTest(:final inner) => inner,
    IsNullTest(:final name) => NotNullTest(name),
    NotNullTest(:final name) => IsNullTest(name),
    _ => NotTest(this),
  };

  String render([RenderContext? ctx]) {
    String join(List<CondTest> terms, String op) => terms
        .map((t) {
          final value = t.render(ctx);
          if (op == '&&' && t is OrTest) return '($value)';
          if (t is RawTest || t is StateExprTest || t is MediaTest || t is ParamExprTest) {
            return op == '&&' ? wrapDartExprForAnd(value) : wrapDartExprForOr(value);
          }
          return value;
        })
        .join(' $op ');
    return switch (this) {
      ParamExprTest(:final expr) => expr,
      BoolParamTest(:final name) => name,
      IsNullTest(:final name) => '$name == null',
      NotNullTest(:final name) => '$name != null',
      EqTest(:final name, :final valueLiteral) => '$name == $valueLiteral',
      NotTest(:final inner, _grouped: true) => '!(${inner.render(ctx)})',
      NotTest(:final inner, _grouped: false) => '!${inner.render(ctx)}',
      _Terms(:final terms, _gaps: final gaps?) => [
        for (final (i, term) in terms.indexed) '${gaps[i]}${term.render(ctx)}',
        gaps.last,
      ].join(),
      NotTest(inner: EqTest(:final name, :final valueLiteral)) => '$name != $valueLiteral',
      NotTest(inner: BoolParamTest(:final name)) => '!$name',
      NotTest(inner: StateExprTest s) when isSimplePostfixReceiver(s.rawStateExpr) => '!${s.render(ctx)}',
      NotTest(inner: RawTest r) when isSimplePostfixReceiver(r.expr) => '!${r.render(ctx)}',
      NotTest(inner: MediaTest m) when m.rawMediaExpr == 'context.isDark' => '!context.isDark',
      NotTest(:final inner) => '!(${inner.render(ctx)})',
      AndTest(:final terms) => terms.isEmpty ? 'true' : join(terms, '&&'),
      OrTest(:final terms) => terms.isEmpty ? 'false' : join(terms, '||'),
      StateExprTest(:final rawStateExpr) => ctx == null ? rawStateExpr : ownedCode(typedIsOn(rawStateExpr), ctx),
      MediaTest(:final rawMediaExpr) => rawMediaExpr,
      RawTest(:final expr) => ctx == null ? expr : ownedCode(typedIsOn(expr), ctx),
    };
  }

  Object get _key => switch (this) {
    EqTest(:final name, :final valueLiteral) => (name, valueLiteral),
    _ParamTest(:final name) => name,
    ParamExprTest(:final expr) => expr,
    NotTest(:final inner) => inner,
    _Terms(:final terms) => terms,
    StateExprTest(:final rawStateExpr) => rawStateExpr,
    MediaTest(:final rawMediaExpr) => rawMediaExpr,
    RawTest(:final expr) => expr,
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! CondTest || runtimeType != other.runtimeType) return false;
    if (this case _Terms(:final terms)) {
      final b = (other as _Terms).terms;
      return b.length == terms.length && b.indexed.every((e) => e.$2 == terms[e.$1]);
    }
    return _key == other._key;
  }

  @override
  int get hashCode => Object.hash(runtimeType, this is _Terms ? Object.hashAll((this as _Terms).terms) : _key);
}

sealed class _ParamTest extends CondTest {
  const _ParamTest(this.name);
  final String name;
}

final class BoolParamTest extends _ParamTest {
  const BoolParamTest(super.name);
}

final class NotNullTest extends _ParamTest {
  const NotNullTest(super.name);
}

final class IsNullTest extends _ParamTest {
  const IsNullTest(super.name);
}

final class EqTest extends _ParamTest {
  const EqTest(super.name, this.valueLiteral);
  final String valueLiteral;
}

final class NotTest extends CondTest {
  const NotTest(this.inner) : _grouped = null;
  const NotTest._parsed(this.inner, this._grouped);
  final bool? _grouped;
  final CondTest inner;
}

sealed class _Terms extends CondTest {
  _Terms(List<CondTest> terms, [List<String>? gaps]) : _gaps = gaps, terms = List.unmodifiable(terms);
  final List<String>? _gaps;
  final List<CondTest> terms;
}

final class AndTest extends _Terms {
  AndTest(super.terms);
  AndTest._parsed(super.terms, super.gaps);
}

final class OrTest extends _Terms {
  OrTest(super.terms);
  OrTest._parsed(super.terms, super.gaps);
}

final class StateExprTest extends CondTest {
  const StateExprTest(this.rawStateExpr);
  final String rawStateExpr;
}

final class MediaTest extends CondTest {
  const MediaTest(this.rawMediaExpr);
  final String rawMediaExpr;
}

/// A value expression with parameter reads that the boolean forms cannot
/// express directly, such as a test on a field of a loop's record.
final class ParamExprTest extends CondTest {
  ParamExprTest._(this.expr, this._reads);
  final String expr;
  final List<(int, int, String)> _reads;
}

final class RawTest extends CondTest {
  const RawTest(this.expr);
  final String expr;
}

/// An item present when its guard is true.
class Cond extends X {
  Cond(Object test, this.item, {this.disjointTags = const [], this.emitterOwned = false})
    : testExpr = test is CondTest ? test : CondTest.parse(test as String);
  final CondTest testExpr;
  String get test => testExpr.render();
  final X item;

  /// Optional provenance tags shared by sibling `Cond` buckets constructed as
  /// mutually exclusive order/band alternatives for the same DOM item.
  final List<(Object, int)> disjointTags;

  /// `true` when [test] was constructed strictly by `h2f` (band width / dark /
  /// CSS-state guards) rather than a host/user condition.
  final bool emitterOwned;

  static List<(Object, int)> mergeTags(List<(Object, int)> a, List<(Object, int)> b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    return [...a, ...b];
  }

  Cond withItem(X nextItem) => identical(item, nextItem)
      ? this
      : Cond(testExpr, nextItem, disjointTags: disjointTags, emitterOwned: emitterOwned);

  /// A different guard invalidates exclusivity evidence unless a pass has
  /// explicitly proved that the new test preserves it.
  Cond withParts(Object nextTest, X nextItem, {List<(Object, int)>? disjointTags, bool? emitterOwned}) {
    final expr = nextTest is CondTest ? nextTest : CondTest.parse(nextTest as String);
    final same = expr == testExpr;
    final tags = disjointTags ?? (same ? this.disjointTags : const <(Object, int)>[]);
    final generated = emitterOwned ?? (same && this.emitterOwned);
    if (same && identical(tags, this.disjointTags) && generated == this.emitterOwned) return withItem(nextItem);
    return Cond(expr, nextItem, disjointTags: tags, emitterOwned: generated);
  }

  @override
  bool _constant(_Printer p) => false;
  @override
  String _write(_Printer p, bool inConst, String? expectedType) =>
      'if (${p.ctx.theme(testExpr.render(p.ctx))}) ${p.write(item, false)}';
}

/// A repeated contiguous run of sibling items folded into a Dart collection-`for`:
/// `for (final binder in data) body`, `for (var i = 0; i < count; i++) body`, or
/// `for (var binder = 0; binder < countExpr; binder++) body`.
class ForX extends X {
  ForX(this.binder, this.data, this.body, {this.indexBinder}) : count = null, countExpr = null;
  ForX.repeat(this.count, this.body) : binder = '', data = null, countExpr = null, indexBinder = null;
  ForX.indexed(this.binder, this.countExpr, this.body) : data = null, count = null, indexBinder = null;

  final String binder;
  final X? data;
  final int? count;
  final String? countExpr;
  final String? indexBinder;
  final X body;

  Set<String> get binders => {binder, ?indexBinder, if (count != null) 'i'}..removeAll(const ['', '_']);

  /// Rebuilds this loop preserving its kind (indexed, fixed repeat, or data-backed).
  ForX withParts(X? nextData, X nextBody) => countExpr != null
      ? ForX.indexed(binder, countExpr!, nextBody)
      : count != null
      ? ForX.repeat(count, nextBody)
      : ForX(binder, nextData, nextBody, indexBinder: indexBinder);

  @override
  bool _constant(_Printer p) => false;

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final bodyCode = body is ListX
        ? '...[${(body as ListX).items.map((x) => p.write(x, false)).join(', ')}]'
        : p.write(body, false);
    if (countExpr != null) {
      return 'for (var $binder = 0; $binder < ${formatLessThanRhs(countExpr!)}; $binder++) $bodyCode';
    }
    if (count != null) return 'for (var i = 0; i < $count; i++) $bodyCode';
    final dataCode = p.write(data!, false);
    if (indexBinder case final idx?) {
      final idxUsed = idx.isNotEmpty && idx != '_' && dartExprRefsIdentifier(bodyCode, idx);
      final valUsed = binder.isNotEmpty && binder != '_' && binder != idx && dartExprRefsIdentifier(bodyCode, binder);
      if (!idxUsed) {
        final pat = valUsed ? binder : '_';
        return 'for (final $pat in $dataCode) $bodyCode';
      }
      final target = isSimplePostfixReceiver(dataCode) ? dataCode : '($dataCode)';
      final valPat = valUsed ? binder : '_';
      return 'for (final ($idx, $valPat) in $target.indexed) $bodyCode';
    }
    return 'for (final $binder in $dataCode) $bodyCode';
  }
}

/// A Dart named record literal `(field1: v1, field2: v2)` for a repeat-loop row.
class RecordX extends X {
  RecordX(this.fields);
  final List<(String, X)> fields;

  @override
  bool _constant(_Printer p) => fields.every((f) => p.isConst(f.$2));

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final parts = [for (final (name, val) in fields) '$name: ${p.write(val, inConst)}'];
    final trailing = fields.length == 1 ? ',' : '';
    return '(${parts.join(', ')}$trailing)';
  }
}

/// `(flag ? on : off)`: what differs between uses of one widget whose
/// elements differ in a state attribute (`aria-selected`), [flag] the
/// parameter named for it, [attr]. Where [flag] is written as it is, the
/// one side it picks.
class Sel extends Call {
  Sel(this.attr, X flag, X on, X off, {this.renames = const {}, this.otherOn = false})
    : super('?', pos: [flag, on, off], ctorConst: false);
  final String attr;

  /// The owners of states the branch that is another use's names, by the
  /// names this use's have; [otherOn]: that branch is [on].
  final Map<String, String> renames;
  final bool otherOn;
  X get flag => pos[0];
  X get on => pos[1];
  X get off => pos[2];

  @override
  bool _constant(_Printer p) =>
      p.isConst(flag) &&
      switch (p.write(flag, false)) {
        'true' => _sidePrinter(p, otherOn).isConst(on),
        'false' => _sidePrinter(p, !otherOn).isConst(off),
        _ => _sidePrinter(p, otherOn).isConst(on) && _sidePrinter(p, !otherOn).isConst(off),
      };

  _Printer _sidePrinter(_Printer p, bool other) {
    if (!other || renames.isEmpty) return p;
    final prev = p.ctx.renames;
    return p.scope(
      p.ctx.copyWith(renames: {...?prev, for (final e in renames.entries) e.key: prev?[e.value] ?? e.value}),
    );
  }

  static final _simpleNegTarget = RegExp(r'^[A-Za-z_][A-Za-z0-9_.]*$');

  String _renderChain(_Printer p, bool inConst, String? expectedType) {
    final f = p.write(flag, inConst);
    if (f == 'true') return _sidePrinter(p, otherOn).write(on, inConst, expectedType);
    if (f == 'false') return _sidePrinter(p, !otherOn).write(off, inConst, expectedType);
    final armType = _isNullExpr(on) || _isNullExpr(off) ? null : expectedType;
    final a = _sidePrinter(p, otherOn).write(on, inConst, armType);
    final String b;
    if (off is Sel && (renames.isEmpty || otherOn)) {
      b = (off as Sel)._renderChain(p, inConst, armType);
    } else {
      b = _sidePrinter(p, !otherOn).write(off, inConst, armType);
    }
    if (a == b) return a;
    if (a == 'true' && b == 'false') return f;
    if (a == 'false' && b == 'true') {
      if (f.startsWith('!') && _simpleNegTarget.hasMatch(f.substring(1))) return f.substring(1);
      return _simpleNegTarget.hasMatch(f) || (f.startsWith('(') && f.endsWith(')')) ? '!$f' : '!($f)';
    }
    return '$f ? $a : $b';
  }

  @override
  Sel rebuild({List<X>? pos, Map<String, X?>? named, bool? ctorConst, bool? hostCall}) {
    final nextPos = pos ?? this.pos;
    return Sel(attr, nextPos[0], nextPos[1], nextPos[2], renames: renames, otherOn: otherOn)
      ..why = why
      ..sourceNode = sourceNode;
  }

  @override
  Call withFirst(String key, X arg) {
    if (key == 'key') {
      return Call('KeyedSubtree', named: {'key': arg, 'child': this})
        ..why = why
        ..sourceNode = sourceNode;
    }
    throw UnsupportedError('Cannot attach named argument "$key" directly to Sel ternary');
  }

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final f = p.write(flag, inConst);
    if (f == 'true') return _sidePrinter(p, otherOn).write(on, inConst, expectedType);
    if (f == 'false') return _sidePrinter(p, !otherOn).write(off, inConst, expectedType);
    final res = _renderChain(p, inConst, expectedType);
    return res.contains(' ? ') ? '($res)' : res;
  }
}

/// A parameter of a shared widget, as its body reads it.
class Param extends X {
  const Param(this.name);
  final String name;
  @override
  bool _constant(_Printer p) => false;
  @override
  String _write(_Printer p, bool inConst, String? expectedType) => p.ctx.theme(name);
}

/// [target] with code after it: a method call on it, `.createShader(rect)`.
class Then extends X {
  Then(this.target, this.suffix);
  final X target;
  final String suffix;
  @override
  bool _constant(_Printer p) => false;
  @override
  String _write(_Printer p, bool inConst, String? expectedType) =>
      '${p.write(target, false)}${ownedCode(suffix, p.ctx)}';
}

/// A function literal: `(params) => body`.
class Fn extends X {
  Fn(this.params, this.body);
  final String params;
  final X body;

  Set<String> get binders {
    final unit = parseString(content: 'void bind($params) {}', throwIfDiagnostics: false).unit;
    final fn = unit.declarations.firstOrNull;
    if (fn is! ast.FunctionDeclaration) return const {};
    return {
      for (final param in fn.functionExpression.parameters!.parameters)
        if (param.name case final name? when name.lexeme != '_') name.lexeme,
    };
  }

  @override
  bool _constant(_Printer p) => false;
  @override
  String _write(_Printer p, bool inConst, String? expectedType) => switch (body) {
    Call(name: invokeCallback, pos: [final target], :final named)
        when params.isEmpty && named.isEmpty && _isRequiredCallback(target, p) =>
      p.write(target, false),
    Call(name: callbackSequence, :final pos) => '($params) { ${pos.map((x) => '${p.write(x, false)};').join(' ')} }',
    _ => '($params) => ${p.write(body, false)}',
  };
}

/// An element's subtree that may become a private widget of its own: a
/// layer-named subtree, one nested too deep to read, or one whose shape the
/// page repeats. [call] is set once the page is lowered and the widgets are
/// known; until then, and where it stays null, the subtree is written where
/// it is.
class Ref extends X {
  Ref(
    this.body, {
    required this.hint,
    required this.forced,
    this.call,
    this.name,
    this.id = '',
    this.extractable = true,
    this.pinned = false,
    this.paintBoundary = false,
  });

  /// The element's id: what a subtree is matched by across widths.
  final String id;

  /// Whether it may be shared with others of its shape (an element with
  /// element children); any Ref but a [pinned] one may be made a widget of
  /// its own to keep a build method shallow.
  bool extractable;

  /// The page's root: never a widget of its own.
  final bool pinned;

  /// Synthetic inner paint-boundary `...Body` Ref created between an element's
  /// decorations and its content. Never treated as a child element boundary by
  /// `_hoist` or `_outerIds` so responsive/state forks still descend into and
  /// share the real child elements underneath.
  final bool paintBoundary;

  /// The subtree, without the element's layer-name comment ([name]).
  X body;

  /// What the widget is called where nothing better is known.
  final String hint;

  /// Whether it is a widget of its own whatever else the page holds.
  bool forced;

  /// The element's layer-name, written over the call.
  final String? name;

  Call? call;

  /// Map the active use without touching the dormant template. Replacing an
  /// active call with a non-call expression removes this use altogether.
  X mapActive(X Function(X) rewrite, {void Function(Ref oldRef, Ref newRef)? onCopyRef}) {
    final activeCall = call;
    final active = activeCall ?? body;
    final next = rewrite(active);
    if (identical(next, active)) return this;
    final Ref mapped;
    if (activeCall == null) {
      mapped = copy(next, null);
    } else {
      if (next is! Call) return next;
      mapped = copy(body, next);
    }
    onCopyRef?.call(this, mapped);
    return mapped;
  }

  Ref copy(X nextBody, Call? nextCall) => Ref(
    nextBody,
    hint: hint,
    forced: forced,
    call: nextCall,
    name: name,
    id: id,
    extractable: extractable,
    pinned: pinned,
    paintBoundary: paintBoundary,
  );

  @override
  bool _constant(_Printer p) => p.isConst(call ?? body);

  @override
  String _write(_Printer p, bool inConst, String? expectedType) => p.write(call ?? body, inConst);
}

/// The name of a [Call] that resolves a light/dark CSS custom property through
/// the screen's typed `<Screen>Colors.of(context).<field>` palette.
const paletteColorCall = '__paletteColor';

/// The name of a [Call] that is what the dark scheme changes
/// (`prefers-color-scheme: dark`): `(context.isDark ? dark : light)` of
/// its two positional arguments, light first. The platform's brightness,
/// read through MediaQuery (tokens.dart's `isDark`).
const darkScheme = 'context.isDark';

/// Constructors in Flutter that are never `const` (e.g. they assert on non-const
/// methods like `constraints.debugAssertIsValid()` or perform runtime checks).
const _neverConstCtors = {'ConstrainedBox', 'Container', 'Semantics'};

/// A constructor or function call.
class Call extends X {
  Call(this.name, {List<X>? pos, Map<String, X?>? named, bool ctorConst = true, this.hostCall = false})
    : ctorConst = ctorConst && !_neverConstCtors.contains(name),
      pos = pos ?? const [],
      named = {
        for (final e in (named ?? const <String, X?>{}).entries)
          if (e.value != null) e.key: e.value!,
      };

  final String name;
  final List<X> pos;
  final Map<String, X> named;
  final bool ctorConst;
  final bool hostCall;

  /// Why this css_box widget is one rather than a built-in widget, for the
  /// emit stats (M1); kept by every copy of the call.
  String? why;

  /// Optional originating DOM node for inline spans (used by Stage 7 parameter
  /// naming; never emitted into Dart code).
  Object? sourceNode;

  @override
  bool _constant(_Printer p) => ctorConst && pos.every(p.isConst) && named.values.every(p.isConst);

  /// Sets (or, with null, takes away) a named argument.
  void setNamed(String key, X? value) {
    if (value == null) {
      named.remove(key);
    } else {
      named[key] = value;
    }
  }

  /// Rebuilds this call with replaced arguments while preserving subclasses
  /// such as [Sel] and metadata ([why], [sourceNode]).
  Call rebuild({List<X>? pos, Map<String, X?>? named, bool? ctorConst, bool? hostCall}) =>
      Call(
          name,
          pos: pos ?? this.pos,
          named: named ?? this.named,
          ctorConst: ctorConst ?? this.ctorConst,
          hostCall: hostCall ?? this.hostCall,
        )
        ..why = why
        ..sourceNode = sourceNode;

  /// The same call with [arg] added first among the named arguments.
  Call withFirst(String key, X arg) => rebuild(named: {key: arg, ...named});

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    bool hasSubst(X x) => p.ctx.subst != null && touches(x, p.ctx.subst!);
    if (name.isEmpty && pos.length == 1 && named.isEmpty) {
      return '(${p.write(pos.single, inConst)})';
    }
    if (name == paletteColorCall && pos.length >= 3) {
      final cssVar = pos[0] is Lit ? (pos[0] as Lit).code : null;
      final sv = p.ctx.screenVars;
      if (cssVar != null &&
          sv != null &&
          sv.themedColors.containsKey(cssVar) &&
          !hasSubst(pos[1]) &&
          !hasSubst(pos[2])) {
        return sv.referThemed(cssVar, inStyles: p.ctx.inStylesFile, record: p.record, onLocalRef: p.onLocalRef);
      }
      final armType = _isNullExpr(pos[1]) || _isNullExpr(pos[2]) ? null : expectedType;
      return '(${p.ctx.theme(darkScheme)} ? ${p.write(pos[2], false, armType)} : ${p.write(pos[1], false, armType)})';
    }
    if (name == darkScheme) {
      final armType = _isNullExpr(pos[0]) || _isNullExpr(pos[1]) ? null : expectedType;
      return '(${p.ctx.theme(darkScheme)} ? ${p.write(pos[1], false, armType)} : ${p.write(pos[0], false, armType)})';
    }
    if (name == invokeCallback) {
      final target = pos.first;
      if (target is Tap && !(p.ctx.subst?.containsKey(target) ?? false)) return 'null';
      final args = named.values.map((v) => p.write(v, false)).join(', ');
      return '${p.write(target, false)}${_isRequiredCallback(target, p) ? '' : '?.call'}($args)';
    }
    if (name == '?' && pos.length == 3 && named.isEmpty) {
      return Sel('', pos[0], pos[1], pos[2])._write(p, inConst, expectedType);
    }
    if ((name == 'context.state' || name == 'context.stateOf') &&
        pos.length >= 2 &&
        _StateMap.of(pos.last, pos[pos.length - 2]) != null) {
      return _stateRead(this, p);
    }
    var callName = name;
    var skipWidthHeight = false;
    if (name == 'SizedBox' &&
        pos.isEmpty &&
        named.containsKey('width') &&
        named.containsKey('height') &&
        named.keys.every((k) => k == 'width' || k == 'height' || k == 'child' || k == 'key')) {
      final w = named['width']!, h = named['height']!;
      if (w is Lit && h is Lit && !(p.ctx.subst?.containsKey(w) ?? false) && !(p.ctx.subst?.containsKey(h) ?? false)) {
        if ((w.code == '0' || w.code == '0.0') && (h.code == '0' || h.code == '0.0')) {
          callName = 'SizedBox.shrink';
          skipWidthHeight = true;
        } else if (w.code == 'double.infinity' && h.code == 'double.infinity') {
          callName = 'SizedBox.expand';
          skipWidthHeight = true;
        }
      }
    }
    if (expectedType != null && callName.startsWith('$expectedType.')) {
      final ctor = callName.substring(expectedType.length + 1);
      if (_shortenableCtors[expectedType]?.contains(ctor) == true) {
        callName = '.$ctor';
      }
    }
    final c = p.isConst(this);
    final inner = inConst || c;
    // `child` and `children` go last (sort_child_properties_last).
    final keys = [
      ...named.keys.where(
        (n) => n != 'child' && n != 'children' && (!skipWidthHeight || (n != 'width' && n != 'height')),
      ),
      ...named.keys.where((n) => n == 'child' || n == 'children'),
    ];
    final defaults = hostCall ? null : (argDefaults[name] ?? _runtimeArgDefaults[name]);
    final args = <String>[for (var i = 0; i < pos.length; i++) p.write(pos[i], inner, _posArgType(name, i))];
    for (final n in keys) {
      final argVal = named[n]!;
      final argType = _namedArgType(name, n);
      final rendered = p.write(argVal, inner, argType);
      if (defaults != null &&
          p.isConst(argVal) &&
          !(p.ctx.subst?.containsKey(argVal) ?? false) &&
          defaults[n] != null &&
          _matchesArgDefault(rendered, defaults[n]!, argType)) {
        continue;
      }
      args.add('$n: $rendered');
    }
    final prefix = !inConst && c ? 'const ' : '';
    final multi = args.length > 1 || args.any((a) => a.length > 40);
    return '$prefix$callName(${args.join(', ')}${multi ? ',' : ''})';
  }
}

const Map<String, Map<String, String>> _runtimeArgDefaults = {
  'AnimatedDecoratedBox': {'position': 'DecorationPosition.background', 'curve': 'Curves.linear'},
  'AnimatedTranslate': {'transformHitTests': 'true', 'curve': 'Curves.linear'},
  'AnimatedRotate': {'alignment': 'Alignment.center', 'transformHitTests': 'true', 'curve': 'Curves.linear'},
  'TapAction': {'cursor': 'SystemMouseCursors.click', 'autofocus': 'false', 'canRequestFocus': 'true'},
  'HoverRegion': {'cursor': 'MouseCursor.defer'},
  'Interact': {'cursor': 'MouseCursor.defer'},
  'HtmlTextInput': {
    'initialValue': "''",
    'placeholder': "''",
    'textAlign': 'TextAlign.start',
    'obscureText': 'false',
    'multiline': 'false',
    'fieldOrder': '0',
  },
  'HtmlSelect': {'fieldOrder': '0'},
  'HtmlSelectOption': {'disabled': 'false'},
  'HtmlSelectValue': {'showChevron': 'false'},
  'HtmlFormField': {'order': '0', 'active': 'true'},
  'HtmlRequest.form': {'method': "'GET'"},
};

String _stripLeadingConst(String s) => s.startsWith('const ') ? s.substring(6) : s;

bool _matchesArgDefault(String rendered, String expectedDefault, String? expectedType) {
  if (rendered == expectedDefault) return true;
  final r = _stripLeadingConst(rendered);
  final d = _stripLeadingConst(expectedDefault);
  if (r == d) return true;
  if (d == '0' && r == '0.0') return true;
  if (d == '1' && r == '1.0') return true;
  if (d == '-1' && r == '-1.0') return true;
  if (expectedType != null && d.startsWith('$expectedType.') && r == '.${d.substring(expectedType.length + 1)}') {
    return true;
  }
  return false;
}

final _staticMemberName = RegExp(r'^[a-z][A-Za-z0-9_]*$');

bool _isNullExpr(X x) => x is Lit && x.code.trim() == 'null';

/// Target types whose Flutter parameter types are supertypes (`EdgeInsetsGeometry`,
/// `AlignmentGeometry`, `BoxBorder`, `BorderRadiusGeometry`, `Decoration`) where
/// Dart 3.10 generic `T` inference on `.bp<T>(...)` fails dot-shorthand resolution.
const _bpSupertypeArms = <String>{
  'EdgeInsets',
  'EdgeInsetsGeometry',
  'Alignment',
  'AlignmentGeometry',
  'Border',
  'BoxBorder',
  'BorderRadius',
  'BorderRadiusGeometry',
  'BoxDecoration',
  'Decoration',
};

/// Named constructors verified to resolve via Dart 3.10 dot shorthands on
/// Flutter 3.47 (including `EdgeInsetsGeometry`, `BorderRadiusGeometry`, and `BoxBorder`).
const _shortenableCtors = <String, Set<String>>{
  'EdgeInsets': {'all', 'symmetric', 'only', 'fromLTRB'},
  'BorderRadius': {'all', 'only', 'circular', 'horizontal', 'vertical'},
  'Radius': {'circular', 'elliptical'},
  'Border': {'all', 'fromBorderSide'},
  'BoxConstraints': {'tightFor', 'expand', 'loose', 'tight'},
  'ColorFilter': {'mode', 'matrix'},
};

String? _posArgType(String callee, int index) => switch ((callee, index)) {
  ('BorderRadius.all', 0) => 'Radius',
  ('ColorFilter.mode', 1) => 'BlendMode',
  _ => null,
};

String? _namedArgType(String callee, String arg) => switch ((callee, arg)) {
  ('Column' || 'Row' || 'Flex' || 'FlexLine', 'mainAxisAlignment') => 'MainAxisAlignment',
  ('Column' || 'Row' || 'Flex' || 'FlexLine', 'crossAxisAlignment') => 'CrossAxisAlignment',
  ('Column' || 'Row' || 'Flex', 'mainAxisSize') => 'MainAxisSize',
  ('Flex' || 'FlexLine' || 'Wrap', 'direction') => 'Axis',
  ('SingleChildScrollView' || 'ListView', 'scrollDirection') => 'Axis',
  (
    'Column' ||
        'Row' ||
        'Flex' ||
        'FlexLine' ||
        'Wrap' ||
        'Stack' ||
        'Text' ||
        'RichText' ||
        'InlineFlow' ||
        'Directionality' ||
        'Tracks' ||
        'FractionalConstraints' ||
        'MultiColumn',
    'textDirection',
  ) =>
    'TextDirection',
  ('Column' || 'Row' || 'Flex' || 'FlexLine' || 'TextStyle' || 'StrutStyle', 'textBaseline') => 'TextBaseline',
  ('Baseline', 'baselineType') => 'TextBaseline',
  ('Wrap', 'alignment' || 'runAlignment') => 'WrapAlignment',
  ('Wrap', 'crossAxisAlignment') => 'WrapCrossAlignment',
  ('Stack', 'fit') => 'StackFit',
  (
    'Stack' ||
        'Align' ||
        'Container' ||
        'AnimatedContainer' ||
        'OverflowBox' ||
        'FractionallySizedBox' ||
        'FittedBox' ||
        'Transform' ||
        'Transform.scale' ||
        'AnimatedScale' ||
        'Transform.rotate' ||
        'AnimatedRotate' ||
        'Image' ||
        'DecorationImage' ||
        'SnappedPicture' ||
        'SvgPicture.string' ||
        'FractionalWidth',
    'alignment',
  ) =>
    'Alignment',
  ('LinearGradient', 'begin' || 'end') => 'Alignment',
  ('RadialGradient' || 'SweepGradient', 'center' || 'focal') => 'Alignment',
  ('LinearGradient' || 'RadialGradient' || 'SweepGradient' || 'ImageFilter.blur', 'tileMode') => 'TileMode',
  (
    'Padding' ||
        'AnimatedPadding' ||
        'Container' ||
        'AnimatedContainer' ||
        'SingleChildScrollView' ||
        'ListView' ||
        'InlineBox',
    'padding',
  ) =>
    'EdgeInsets',
  (
    'Container' ||
        'AnimatedContainer' ||
        'FlexCell' ||
        'TrackCell' ||
        'InlineFrameSpan' ||
        'InlineBox' ||
        'InlineAtom' ||
        'FloatSlot',
    'margin',
  ) =>
    'EdgeInsets',
  ('InlineFrameSpan', 'insets') => 'EdgeInsets',
  ('FlexCell' || 'FloatSlot', 'frame') => 'EdgeInsets',
  ('FlexCell', 'marginFraction' || 'frameFraction') => 'EdgeInsets',
  ('TrackCell' || 'FloatSlot', 'marginShare' || 'frameShare') => 'EdgeInsets',
  ('Tracks', 'subgridFrame') => 'EdgeInsets',
  ('StickyBlock' || 'InnerShadow', 'inset') => 'EdgeInsets',
  ('InsetClip' || 'RoundInsetClip', 'px' || 'share') => 'EdgeInsets',
  ('FlexCell' || 'TrackCell', 'autoMargin') => 'AutoEdges',
  (
    'Column' ||
        'Row' ||
        'Flex' ||
        'Wrap' ||
        'Stack' ||
        'Container' ||
        'AnimatedContainer' ||
        'ClipRRect' ||
        'ClipPath' ||
        'ClipRect' ||
        'ClipOval' ||
        'SingleChildScrollView' ||
        'FittedBox',
    'clipBehavior',
  ) =>
    'Clip',
  ('ClipRRect' || 'BoxDecoration' || 'RoundInsetClip' || 'SnappedBackground' || 'InnerShadow', 'borderRadius') =>
    'BorderRadius',
  ('RoundInsetClip', 'borderRadiusShare') => 'BorderRadius',
  ('BorderRadius.only', 'topLeft' || 'topRight' || 'bottomLeft' || 'bottomRight') => 'Radius',
  ('BoxDecoration', 'border') => 'Border',
  ('BoxDecoration', 'shape') => 'BoxShape',
  ('BoxDecoration', 'backgroundBlendMode') => 'BlendMode',
  ('Border' || 'DashedBorder', 'top' || 'right' || 'bottom' || 'left') => 'BorderSide',
  ('BorderSide', 'style') => 'BorderStyle',
  ('DecoratedBox' || 'AnimatedDecoratedBox', 'position') => 'DecorationPosition',
  ('ConstrainedBox' || 'Container' || 'AnimatedContainer', 'constraints') => 'BoxConstraints',
  ('ColorFiltered', 'colorFilter') => 'ColorFilter',
  ('ShaderMask' || 'InlineBox', 'blendMode') => 'BlendMode',
  ('Image', 'colorBlendMode') => 'BlendMode',
  ('Image' || 'DecorationImage' || 'FittedBox' || 'SnappedPicture' || 'SvgPicture.string', 'fit') => 'BoxFit',
  ('Image' || 'DecorationImage', 'repeat') => 'ImageRepeat',
  (
    'Text' ||
        'AnimatedDefaultTextStyle' ||
        'RichText' ||
        'InlineFlow' ||
        'LineBox' ||
        'EditableText' ||
        'HtmlTextInput',
    'textAlign',
  ) =>
    'TextAlign',
  ('Text' || 'AnimatedDefaultTextStyle' || 'RichText' || 'TextStyle', 'overflow') => 'TextOverflow',
  ('TextStyle' || 'StrutStyle' || 'InlineFont', 'fontWeight') => 'FontWeight',
  ('TextStyle' || 'StrutStyle' || 'InlineFont', 'fontStyle') => 'FontStyle',
  ('TextStyle' || 'StrutStyle', 'fontSize' || 'letterSpacing' || 'height' || 'decorationThickness') => 'double',
  ('InlineFont', 'size' || 'lineHeight') => 'double',
  ('Row' || 'Column' || 'Flex', 'spacing') => 'double',
  ('Wrap', 'spacing' || 'runSpacing') => 'double',
  ('SizedBox' || 'Container' || 'AnimatedContainer', 'width' || 'height') => 'double',
  (
    'Positioned' || 'AnimatedPositioned' || 'Positioned.directional' || 'PositionedDirectional',
    'left' || 'top' || 'right' || 'bottom' || 'width' || 'height' || 'start' || 'end',
  ) =>
    'double',
  ('FlexCell', 'mainSize' || 'crossSize' || 'min' || 'max') => 'double',
  ('BoxConstraints' || 'OverflowBox', 'minWidth' || 'maxWidth' || 'minHeight' || 'maxHeight') => 'double',
  ('LimitedBox', 'maxWidth' || 'maxHeight') => 'double',
  ('AspectRatio', 'aspectRatio') => 'double',
  ('Opacity', 'opacity') => 'double',
  ('TextStyle', 'decoration') => 'TextDecoration',
  ('TextStyle', 'decorationStyle') => 'TextDecorationStyle',
  ('TextStyle' || 'StrutStyle', 'leadingDistribution') => 'TextLeadingDistribution',
  ('GestureDetector' || 'Listener', 'behavior') => 'HitTestBehavior',
  ('Table', 'defaultVerticalAlignment') => 'TableCellVerticalAlignment',
  ('TableCell', 'verticalAlignment') => 'TableCellVerticalAlignment',
  ('Tracks', 'flow') => 'TrackFlow',
  ('Tracks', 'align' || 'justify') => 'CellAlign',
  ('InlineFlow', 'whiteSpace') => 'WhiteSpace',
  ('InlineFlow', 'wordBreak') => 'WordBreak',
  ('InlineFlow', 'overflowWrap') => 'OverflowWrap',
  ('InlineFlow', 'textWrap') => 'TextWrapStyle',
  ('InlineBox' || 'InlineAtom', 'verticalAlign') => 'VerticalAlign',
  ('FloatSlot', 'float') => 'FloatSide',
  ('FloatSlot', 'clear') => 'FloatClear',
  _ => null,
};

/// A list literal.
class ListX extends X {
  ListX(this.items, {this.flexOrder});
  final List<X> items;

  /// Optional per-item `(cssOrder, docIndex)` metadata attached to flex/grid
  /// children lists whose items reorder across interactive states so `_mergeList`
  /// can merge per-order buckets without cross-loop state contamination.
  final List<(int, int)>? flexOrder;

  /// Rebuilds this list with replaced [items], preserving [flexOrder] and
  /// concrete subclasses ([TypedListX], [MapX]).
  ListX rebuild(List<X> items) => ListX(items, flexOrder: flexOrder);

  @override
  bool _constant(_Printer p) => items.every(p.isConst);

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final c = p.isConst(this);
    final prefix = !inConst && c ? 'const ' : '';
    return '$prefix[${items.map((x) => p.write(x, inConst || c)).join(', ')}${items.length > 1 ? ',' : ''}]';
  }
}

/// A typed list literal `<T>[...]` for repeat-loop data.
class TypedListX extends ListX {
  TypedListX(this.elementType, super.items);
  final String elementType;

  @override
  TypedListX rebuild(List<X> items) => TypedListX(elementType, items);

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final c = p.isConst(this);
    final prefix = !inConst && c ? 'const ' : '';
    return '$prefix<$elementType>[${items.map((x) => p.write(x, inConst || c)).join(', ')}${items.length > 1 ? ',' : ''}]';
  }
}

/// A map literal with string keys: its values are [items], so whatever
/// walks a list walks them.
class MapX extends ListX {
  MapX(this.keys, super.items);
  final List<String> keys;

  @override
  MapX rebuild(List<X> items) => MapX(keys, items);

  @override
  bool _constant(_Printer p) => super._constant(p) && !keys.any((key) => owned(str(key), p.ctx).$2);
  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    final c = p.isConst(this);
    final prefix = !inConst && c ? 'const ' : '';
    final entries = [
      for (var i = 0; i < items.length; i++) '${ownedCode(str(keys[i]), p.ctx)}: ${p.write(items[i], inConst || c)}',
    ];
    return '$prefix{${entries.join(', ')}${items.length > 1 ? ',' : ''}}';
  }
}

/// A value that may become a constant in `tokens.dart`, by its kind
/// ([Tokens.nameOf]).
class Tok extends X {
  Tok(this.tokens, this.kind, this.value, {this.use, this.cssVar, this.screenVars})
    : key = value.emit(const RenderContext(inConst: true));
  Tok._mapped(Tok original, this.value)
    : tokens = original.tokens,
      kind = original.kind,
      use = original.use,
      cssVar = original.cssVar,
      screenVars = original.screenVars,
      key = value.render(true);

  final Tokens tokens;

  /// The name of where the value is used (the element's custom property,
  /// class or layer-name and the property), or null.
  final String? use;

  /// Source CSS custom property provenance (e.g. `--accent`), when known.
  final String? cssVar;

  /// Per-screen Flutter token table owning this invariant CSS variable, if any.
  final ScreenVars? screenVars;

  /// `c` for colours, `t` for text styles, `d` for double lengths, `s` for other shared values.
  final String kind;
  final X value;
  final String key;

  @override
  bool _constant(_Printer p) => p.isConst(value) && (p.ctx.subst == null || !touches(value, p.ctx.subst!));

  @override
  String _write(_Printer p, bool inConst, String? expectedType) {
    String inline() => p.write(value, inConst, expectedType);
    if (p.ctx.subst case final s? when touches(value, s)) return inline();
    if (screenVars != null && cssVar != null) {
      if (!tokens.frozen) return inline();
      final sv = p.ctx.screenVars ?? screenVars!;
      if (sv.constColors.containsKey(cssVar) || sv.constLengths.containsKey(cssVar)) {
        return sv.referConst(cssVar!, inStyles: p.ctx.inStylesFile, record: p.record, onLocalRef: p.onLocalRef);
      }
    }
    if (!tokens.frozen) {
      if (p.record) tokens.count(this, p.ctx.activeTokens);
      return inline();
    }
    final table = p.table(tokens);
    final name = p.isConst(value) ? table.nameOf(this) : null;
    if (name == null) return inline();
    table.used.add(name);
    return name;
  }
}

/// Per-screen Flutter variables converted from `:root` CSS custom properties:
/// scheme-invariant tokens live on an `abstract final class` (`static const`),
/// and light/dark tokens live on an immutable `<Screen>Colors` palette with
/// `static const light` / `dark` and `of(BuildContext context)`.
class ScreenVars {
  ScreenVars({
    required this.screenClass,
    required this.constColors,
    required this.constLengths,
    required this.themedColors,
    required this.uniqueConstColorByArgb,
    required this.uniqueThemedColorByPair,
    this.isAppShared = false,
  });

  final String screenClass;
  String? darkExpression;
  final Map<String, ({String field, int argb})> constColors;
  final Map<String, ({String field, double px})> constLengths;
  final Map<String, ({String field, int light, int dark})> themedColors;
  final Map<int, String> uniqueConstColorByArgb;
  final Map<(int, int), String> uniqueThemedColorByPair;

  /// Whether this table represents the app-wide `AppTokens`/`AppColors` in
  /// `tokens.dart` shared across multiple pages.
  final bool isAppShared;

  /// Optional cross-page shared theme table to delegate matching CSS vars to.
  ScreenVars? shared;

  /// Whether the current render pass splits styles into `<screen>_styles.dart`.
  bool emitInStyles = false;

  /// Whether screen-local `const` tokens are emitted as flat top-level `const`
  /// declarations inside `<screen>_styles.dart` (collision-checked against
  /// `_StyleSheet._taken`) instead of `abstract final class ${screenClass}Tokens`.
  bool flatConstInStyles = false;
  final Map<String, String> _flatConstNames = {};

  /// CSS custom property keys referenced in the current render pass.
  final Set<String> usedConst = {};
  final Set<String> usedThemed = {};

  /// Shared app-level token classes (`AppTokens`/`AppColors`) referenced in the
  /// current render pass.
  final Set<String> usedSharedClasses = {};

  String get tokensClass => isAppShared ? 'AppTokens' : (emitInStyles ? '${screenClass}Tokens' : '_Tokens');
  String get colorsClass => isAppShared ? 'AppColors' : (emitInStyles ? '${screenClass}Colors' : '_Colors');

  Iterable<String> get flatConstNames => _flatConstNames.values;

  String flatConstNameOf(String cssVar) =>
      _flatConstNames[cssVar] ?? constColors[cssVar]?.field ?? constLengths[cssVar]!.field;

  /// Reserves collision-free top-level `const` names in [taken] for all
  /// screen-local `constColors` and `constLengths` so `<screen>_styles.dart`
  /// emits compact top-level constants (`colorSlate200` / `styles.colorSlate200`)
  /// instead of `Dev...Tokens.colorSlate200`.
  void bindStylesNamespace(Set<String> taken) {
    flatConstInStyles = true;
    _flatConstNames.clear();
    String claimFlat(String base) {
      var cand = base;
      if (RegExp(r'^c[0-9a-f]{6,8}$').hasMatch(cand) ||
          RegExp(r'^(?:insets|textStyle|decoration|bp)\d+$').hasMatch(cand)) {
        cand = '${cand}Token';
      }
      if (taken.add(cand)) return cand;
      final suffixed = '${cand}Token';
      if (taken.add(suffixed)) return suffixed;
      for (var n = 2; ; n++) {
        final next = '${cand}Token$n';
        if (taken.add(next)) return next;
      }
    }

    for (final e in constColors.entries) {
      _flatConstNames[e.key] = claimFlat(e.value.field);
    }
    for (final e in constLengths.entries) {
      _flatConstNames[e.key] = claimFlat(e.value.field);
    }
  }

  bool get hasUsed => usedConst.isNotEmpty || usedThemed.isNotEmpty;

  void resetUsed() {
    usedConst.clear();
    usedThemed.clear();
    usedSharedClasses.clear();
    flatConstInStyles = false;
    _flatConstNames.clear();
  }

  String referConst(String cssVar, {required bool inStyles, bool record = true, void Function()? onLocalRef}) {
    final s = shared;
    if (s != null) {
      final myC = constColors[cssVar];
      final shC = s.constColors[cssVar];
      if (myC != null && shC != null && myC.argb == shC.argb) {
        if (record) s.usedConst.add(cssVar);
        if (record) usedSharedClasses.add(s.tokensClass);
        return '${s.tokensClass}.${shC.field}';
      }
      final myL = constLengths[cssVar];
      final shL = s.constLengths[cssVar];
      if (myL != null && shL != null && (myL.px - shL.px).abs() <= 1e-6) {
        if (record) s.usedConst.add(cssVar);
        if (record) usedSharedClasses.add(s.tokensClass);
        return '${s.tokensClass}.${shL.field}';
      }
    }
    if (record) usedConst.add(cssVar);
    if (!isAppShared) onLocalRef?.call();
    if (emitInStyles && flatConstInStyles) {
      final name = flatConstNameOf(cssVar);
      return inStyles ? name : 'styles.$name';
    }
    final field = constColors[cssVar]?.field ?? constLengths[cssVar]!.field;
    final prefix = emitInStyles && !inStyles ? 'styles.' : '';
    return '$prefix$tokensClass.$field';
  }

  String referThemed(String cssVar, {required bool inStyles, bool record = true, void Function()? onLocalRef}) {
    final s = shared;
    if (s != null) {
      final myT = themedColors[cssVar];
      final shT = s.themedColors[cssVar];
      if (myT != null && shT != null && myT.light == shT.light && myT.dark == shT.dark) {
        if (record) s.usedThemed.add(cssVar);
        if (record) usedSharedClasses.add(s.colorsClass);
        return '${s.colorsClass}.of(context).${shT.field}';
      }
    }
    if (record) usedThemed.add(cssVar);
    if (!isAppShared) onLocalRef?.call();
    final field = themedColors[cssVar]!.field;
    final prefix = emitInStyles && !inStyles ? 'styles.' : '';
    return '$prefix$colorsClass.of(context).$field';
  }

  static String _colorLit(int argb) => 'Color(0x${argb.toRadixString(16).padLeft(8, '0').toUpperCase()})';

  List<String> declarations() {
    final out = <String>[];
    if (usedConst.isNotEmpty) {
      if (emitInStyles && flatConstInStyles) {
        final lines = <String>[];
        for (final e in constColors.entries) {
          if (!usedConst.contains(e.key)) continue;
          lines.add('const ${flatConstNameOf(e.key)} = ${_colorLit(e.value.argb)};');
        }
        for (final e in constLengths.entries) {
          if (!usedConst.contains(e.key)) continue;
          lines.add('const double ${flatConstNameOf(e.key)} = ${fmt(e.value.px)};');
        }
        if (lines.isNotEmpty) out.add(lines.join('\n'));
      } else {
        final fields = <String>[];
        for (final e in constColors.entries) {
          if (!usedConst.contains(e.key)) continue;
          fields.add('  static const ${e.value.field} = ${_colorLit(e.value.argb)};');
        }
        for (final e in constLengths.entries) {
          if (!usedConst.contains(e.key)) continue;
          fields.add('  static const double ${e.value.field} = ${fmt(e.value.px)};');
        }
        if (fields.isNotEmpty) {
          out.add(['abstract final class $tokensClass {', ...fields, '}'].join('\n'));
        }
      }
    }
    if (usedThemed.isNotEmpty) {
      final entries = [
        for (final e in themedColors.entries)
          if (usedThemed.contains(e.key)) e.value,
      ];
      if (entries.isNotEmpty) {
        out.add(
          [
            '@immutable',
            'final class $colorsClass {',
            '  const $colorsClass({',
            for (final e in entries) '    required this.${e.field},',
            '  });',
            '',
            for (final e in entries) '  final Color ${e.field};',
            '',
            '  static const light = $colorsClass(',
            for (final e in entries) '    ${e.field}: ${_colorLit(e.light)},',
            '  );',
            '',
            '  static const dark = $colorsClass(',
            for (final e in entries) '    ${e.field}: ${_colorLit(e.dark)},',
            '  );',
            '',
            '  static $colorsClass of(BuildContext context) =>',
            '      ${darkExpression ?? 'MediaQuery.platformBrightnessOf(context) == Brightness.dark'} ? dark : light;',
            '}',
          ].join('\n'),
        );
      }
    }
    return out;
  }
}

/// Token votes cast while building a box (including nested token literals).
/// Reusing the box must cast the same votes in the same order.
class TokenTrace {
  // The box-cache callback predates explicit rendering. Only construction
  // votes use this lexical scope, never render inputs or substitutions.
  static T record<T>(List<Tok> log, T Function() build) => runZoned(build, zoneValues: {TokenTrace: log});
}

/// A preview may claim new names without reserving them in the package.
class _PreviewNames extends DartNames {
  _PreviewNames(this.source);
  final DartNames source;
  @override
  bool contains(String name) => source.contains(name) || super.contains(name);

  @override
  String claim(String preferred, {String? alternative, Set<String> avoid = const {}}) {
    for (var i = 1; ; i++) {
      final name = i == 1 ? preferred : '$preferred$i';
      if (!contains(name) && !avoid.contains(name)) return super.claim(name);
    }
  }
}

/// The page's constants: its colours, text styles and faces' metrics.
class Tokens {
  Tokens({DartNames? names}) : namespace = names ?? DartNames();

  /// The package's public declarations share a single name allocator.
  final DartNames namespace;
  final Map<String, (String, Pick)> _responsive = {};

  /// The widths the layout changes at, each a constant ([breakpointName]).
  final Map<int, String> _breakpoints = {};

  String? declaredBreakpoint(int from) => _breakpoints[from];

  /// The constant that names the breakpoint at [from] px.
  String breakpoint(int from) {
    if (sourceOnly) return '$from';
    final name = _breakpoints.putIfAbsent(from, () => namespace.claim(breakpointName(from), avoid: _kept));
    used.add(name);
    return name;
  }

  /// Resolves a breakpoint token identifier (e.g. `sm`, `bp501`) back to its
  /// numeric width threshold when claimed by this [Tokens] table.
  int? breakpointValue(String name) {
    for (final e in _breakpoints.entries) {
      if (e.value == name) return e.key;
    }
    return null;
  }

  /// The name of the responsive text style [p] picks, given out the first
  /// time it is asked for.
  String responsive(Pick p) {
    final key = [for (final (from, v) in p.runs) '$from:${(v as Tok).key}'].join('|');
    final name = _responsive.putIfAbsent(key, () => (namespace.claim('rt${_responsive.length}', avoid: _kept), p)).$1;
    used.add(name);
    return name;
  }

  /// The kinds of value that are constants: colours, text styles and
  /// faces' metrics.
  static const _named = {'c', 't', 'f'};

  final Map<String, Tok> _first = {};
  final Map<String, String> _names = {};

  Iterable<(String, X?, bool)> get declarationValues sync* {
    for (final e in _names.entries) {
      yield (e.value, _first[e.key]?.value, true);
    }
    for (final name in _breakpoints.values) {
      yield (name, null, true);
    }
    for (final (name, value) in _responsive.values) {
      yield (name, value, false);
    }
  }

  /// Top-level identifiers already declared in `tokens.dart`.
  Iterable<String> get declaredNames => [
    ..._names.values,
    ..._breakpoints.values,
    for (final (name, _) in _responsive.values) name,
  ];

  /// Whether [name] is a constant's, kept from them ([reserve]), or a
  /// custom property's colour.
  bool isTaken(String name) => namespace.contains(name) || colorRoles.containsValue(name);

  /// Keeps [name] from the constants: a widget's parameter has it, and a
  /// constant of that name would be hidden in the widget.
  void reserve(String name) => _kept.add(name);

  final Set<String> _kept = {};

  /// Names for colours, by their ARGB in eight lowercase hex digits: the
  /// page's custom properties'. A colour with none is named where it is
  /// used, else for its hex.
  final Map<String, String> colorRoles = {};

  /// The names the last rendered page used.
  final Set<String> used = {};

  /// When true (P1 Exit Item 4), only source CSS custom properties (`colorRoles`)
  /// become named tokens; values the source did not name stay inline with zero
  /// hex-value, value-derived, or numbered names.
  bool sourceOnly = false;

  /// Whether names are given out: false while the page is still being
  /// lowered and counted.
  bool frozen = false;

  Tokens _preview() {
    final copy = Tokens(names: _PreviewNames(namespace))
      ..sourceOnly = sourceOnly
      ..frozen = frozen;
    copy._responsive.addAll(_responsive);
    copy._breakpoints.addAll(_breakpoints);
    copy._names.addAll(_names);
    copy._hints.addAll(_hints);
    copy._kept.addAll(_kept);
    copy._neutral.addAll(_neutral);
    copy.colorRoles.addAll(colorRoles);
    return copy;
  }

  void count(Tok t, [List<Tok>? log]) {
    if (sourceOnly) {
      if (t.kind == 'c') _first.putIfAbsent(t.key, () => t);
      return;
    }
    (log ?? Zone.current[TokenTrace] as List<Tok>?)?.add(t);
    _first.putIfAbsent(t.key, () => t);
    final votes = _hints.putIfAbsent(t.key, () => {});
    votes[t.use ?? ''] = (votes[t.use ?? ''] ?? 0) + 1;
  }

  /// The names the uses of each value give it, with how many give each (''
  /// for a use with none).
  final Map<String, Map<String, int>> _hints = {};

  /// The name more than half of a value's uses give it: a name the first
  /// use gave a value the page uses elsewhere for other things misleads
  /// (`tabColor` for the body's background).
  String? _agreed(String key) {
    final votes = _hints[key];
    if (votes == null) return null;
    final total = votes.values.fold(0, (a, b) => a + b);
    MapEntry<String, int>? best;
    for (final e in votes.entries) {
      if (e.key.isNotEmpty && (best == null || e.value > best.value)) best = e;
    }
    return best != null && best.value * 2 > total ? best.key : null;
  }

  final Map<String, int> _neutral = {};

  /// Pure predicate: whether [t] would resolve to a named token (without
  /// mutating [_names] or [namespace]).
  bool hasName(Tok t) {
    if (t.screenVars != null && t.cssVar != null) return true;
    if (!frozen || !t.value.k || !_named.contains(t.kind)) return false;
    if (_names.containsKey(t.key)) return true;
    if (sourceOnly) {
      if (t.kind != 'c') return false;
      final hex = _tokHexRx.firstMatch(t.key)?[1]?.toLowerCase();
      final role = hex == null ? null : colorRoles[hex];
      if (role == null || role.isEmpty) return false;
      return !namespace.contains(role) && !_kept.contains(role);
    }
    return true;
  }

  String? nameOf(Tok t) {
    // Whether a value is a constant depends on its kind alone, never on how
    // many times it is used, which an edit to the page can change: colours,
    // text styles and faces' metrics always are; insets and decorations,
    // what one element is drawn with, are written where it is.
    if (!frozen || !t.value.k || !_named.contains(t.kind)) return null;
    if (_names[t.key] case final existing?) return existing;
    if (sourceOnly) {
      if (t.kind != 'c') return null;
      final hex = _tokHexRx.firstMatch(t.key)?[1]?.toLowerCase();
      final role = hex == null ? null : colorRoles[hex];
      if (role == null || role.isEmpty) return null;
      if (namespace.contains(role) || _kept.contains(role)) return null;
      _first.putIfAbsent(t.key, () => t);
      return _names.putIfAbsent(t.key, () => namespace.claim(role, avoid: _kept));
    }
    // A responsive text style's picks are first rendered as its declaration
    // is written, after the pages are counted: declared all the same.
    _first.putIfAbsent(t.key, () => t);
    return _names.putIfAbsent(t.key, () {
      final base = switch (t.kind) {
        'c' =>
          colorRoles[RegExp(r'0x([0-9A-Fa-f]{8})').firstMatch(t.key)?[1]?.toLowerCase()] ??
              _agreed(t.key) ??
              _colorName(t.key),
        'f' => _hints[t.key]?.keys.where((k) => k.isNotEmpty).firstOrNull ?? _neutralName(t.kind),
        _ => _agreed(t.key) ?? _valueName(t) ?? _neutralName(t.kind),
      };
      return namespace.claim(base, avoid: _kept);
    });
  }

  /// A value no use names, by what it is where that reads short: insets by
  /// their sides (`insetX24Y12`, `insetT8`), a text style by its face, size
  /// and weight (`dmSans15Semibold`). Null for any other.
  static String? _valueName(Tok t) {
    String? n(X? x) {
      if (x is! Lit || double.tryParse(x.code) == null) return null;
      final v = x.code;
      return v.startsWith('-') ? 'Neg${v.substring(1).replaceAll('.', 'p')}' : v.replaceAll('.', 'p');
    }

    final v = t.value;
    if (v is! Call) return null;
    switch ((t.kind, v.name)) {
      case ('p', 'EdgeInsets.all'):
        final a = n(v.pos.single);
        return a == null ? null : 'inset$a';
      case ('p', 'EdgeInsets.symmetric'):
        final h = v.named['horizontal'], vv = v.named['vertical'];
        final x = h == null ? '' : n(h), y = vv == null ? '' : n(vv);
        return x == null || y == null ? null : 'inset${x.isEmpty ? '' : 'X$x'}${y.isEmpty ? '' : 'Y$y'}';
      case ('p', 'EdgeInsets.only'):
        final parts = <String>[];
        for (final (side, letter) in const [('top', 'T'), ('right', 'R'), ('bottom', 'B'), ('left', 'L')]) {
          final s = v.named[side];
          if (s == null) continue;
          final a = n(s);
          if (a == null) return null;
          parts.add('$letter$a');
        }
        return 'inset${parts.join()}';
      case ('p', 'EdgeInsets.fromLTRB'):
        final s = [for (final p in v.pos) n(p)];
        if (s.any((x) => x == null)) return null;
        return 'insetT${s[1]}R${s[2]}B${s[3]}L${s[0]}';
      case ('t', 'TextStyle'):
        final family = v.named['fontFamily'], size = n(v.named['fontSize']) ?? '';
        final words = family is Lit
            ? family.code.replaceAll(RegExp("['\"]"), '').split(RegExp(r'[^A-Za-z0-9]+')).where((w) => w.isNotEmpty)
            : const <String>[];
        final face = words.isEmpty || !RegExp(r'^[A-Za-z]').hasMatch(words.first)
            ? 'text'
            : [
                for (final (i, w) in words.indexed)
                  i == 0 ? w.toLowerCase() : w[0].toUpperCase() + w.substring(1).toLowerCase(),
              ].join();
        final fw = v.named['fontWeight'];
        final weight = switch (fw is Lit ? fw.code : null) {
          'FontWeight.w100' => 'Thin',
          'FontWeight.w200' => 'ExtraLight',
          'FontWeight.w300' => 'Light',
          'FontWeight.w500' => 'Medium',
          'FontWeight.w600' => 'Semibold',
          'FontWeight.w700' => 'Bold',
          'FontWeight.w800' => 'ExtraBold',
          'FontWeight.w900' => 'Black',
          _ => '',
        };
        final italic = v.named['fontStyle'] is Lit && (v.named['fontStyle']! as Lit).code == 'FontStyle.italic'
            ? 'Italic'
            : '';
        if (face == 'text' && size.isEmpty && weight.isEmpty && italic.isEmpty) return null;
        return '$face$size$weight$italic';
    }
    return null;
  }

  /// A value no use names, for what it is: `insets3`, `textStyle2`,
  /// `decoration4`.
  String _neutralName(String kind) {
    final word = switch (kind) {
      'p' => 'insets',
      't' => 'textStyle',
      'd' => 'decoration',
      _ => kind,
    };
    final i = _neutral[kind] = (_neutral[kind] ?? 0) + 1;
    return '$word$i';
  }

  static String _colorName(String code) {
    final m = RegExp(r'0x([0-9A-Fa-f]{8})').firstMatch(code);
    if (m == null) return 'color';
    final hex = m[1]!.toLowerCase();
    return hex.startsWith('ff') ? 'c${hex.substring(2)}' : 'c$hex';
  }

  /// The `const` declarations, in the order the names were given.
  List<String> declarations() {
    final out = <String>[];
    // The responsive text styles first: they can name a token for the first
    // time.
    final responsive = [
      for (final (name, p) in _responsive.values)
        if (p.runs.length == 2 || p.runs.every((r) => Pick._isBpValue(r.$2)))
          'TextStyle $name(BuildContext context) => ${p.chain('context.w', (v) => v.emit(const RenderContext(inConst: true)))};'
        else ...[
          'TextStyle $name(BuildContext context) {',
          '  final width = context.w;',
          '  return ${p.chain('width', (v) => v.emit(const RenderContext(inConst: true)))};',
          '}',
        ],
    ];
    // A declaration can name another token for the first time, so the list
    // grows while it is written.
    for (var i = 0; i < _names.length; i++) {
      final e = _names.entries.elementAt(i);
      out.add('const ${e.value} = ${_first[e.key]!.value.emit(const RenderContext(inConst: true))};');
    }
    // Hoist repeated common FontFeature lists inside tokens.dart when they
    // appear at least twice across shared TextStyle tokens.
    final featurePresets = <(String, RegExp, String)>[
      (
        '_tabularZeroNoLigatures',
        RegExp(
          r"\[FontFeature\('tnum'\),\s*FontFeature\('zero',\s*0,?\),\s*FontFeature\('liga',\s*0,?\),\s*FontFeature\('clig',\s*0,?\),\s*FontFeature\('calt',\s*0,?\),?\]",
        ),
        "[FontFeature('tnum'), FontFeature('zero', 0), FontFeature('liga', 0), FontFeature('clig', 0), FontFeature('calt', 0)]",
      ),
      (
        '_tabularNoLigatures',
        RegExp(
          r"\[FontFeature\('tnum'\),\s*FontFeature\('liga',\s*0,?\),\s*FontFeature\('clig',\s*0,?\),\s*FontFeature\('calt',\s*0,?\),?\]",
        ),
        "[FontFeature('tnum'), FontFeature('liga', 0), FontFeature('clig', 0), FontFeature('calt', 0)]",
      ),
      (
        '_noLigatures',
        RegExp(r"\[FontFeature\('liga',\s*0,?\),\s*FontFeature\('clig',\s*0,?\),\s*FontFeature\('calt',\s*0,?\),?\]"),
        "[FontFeature('liga', 0), FontFeature('clig', 0), FontFeature('calt', 0)]",
      ),
    ];
    final hoistedPresets = <String>[];
    for (final (presetName, pattern, literal) in featurePresets) {
      var hits = 0;
      for (final d in out) {
        if (pattern.hasMatch(d)) hits++;
      }
      if (hits >= 2) {
        hoistedPresets.add('const $presetName = $literal;');
        for (var i = 0; i < out.length; i++) {
          out[i] = out[i].replaceAll(pattern, presetName);
        }
      }
    }
    final breakpoints = [
      if (_breakpoints.isNotEmpty) '/// The viewport widths the layout changes at.',
      for (final b in [..._breakpoints.keys]..sort()) 'const ${_breakpoints[b]} = $b;',
    ];
    return [...breakpoints, ...hoistedPresets, ...out, ...responsive];
  }
}

/// A number as Dart writes it short: `46`, `-1.75`, `14.33`.
String fmt(double v) {
  if (v.isNaN) return '0';
  // Dart has no literal for it; the constant is one wherever a number is.
  if (v.isInfinite) return v > 0 ? 'double.infinity' : '-double.infinity';
  if (v == v.roundToDouble() && v.abs() < 1e15) return v.toInt().toString();
  var s = v.toStringAsFixed(4);
  s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return s == '-0' ? '0' : s;
}

final _bidiControlRx = RegExp(r'[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]');

/// Whether [s] contains Unicode bidirectional control characters that trigger
/// Dart analyzer's `text_direction_code_points` warning in raw strings/comments.
bool hasBidiControlChars(String s) => _bidiControlRx.hasMatch(s);

/// Strips Unicode bidirectional control characters for safe doc comments.
String stripBidiControlChars(String s) => s.replaceAll(_bidiControlRx, '');

/// A Dart string literal.
String str(String s) {
  final escaped = s
      .replaceAll('\\', '\\\\')
      .replaceAll("'", "\\'")
      .replaceAll('\$', '\\\$')
      .replaceAll('\n', '\\n')
      .replaceAll('\t', '\\t')
      .replaceAll('\r', '\\r')
      .replaceAll(String.fromCharCode(0x200B), r'\u200B')
      .replaceAllMapped(
        _bidiControlRx,
        (m) => '\\u${m[0]!.codeUnitAt(0).toRadixString(16).toUpperCase().padLeft(4, '0')}',
      );
  return "'$escaped'";
}

Lit nx(double v) => Lit(fmt(v));

/// What a tap on a control does: nothing until the app says
/// (`onTap: () {}`). Each control's is its own, so the uses of one widget
/// take theirs as a parameter ([role] its name there).
class Tap extends X {
  const Tap(this.id, this.role, {this.args = '', this.type = 'VoidCallback?', this.explicit = false, this.binding});
  final String id, role;

  /// What it is called with (`checked`), and the parameter's type.
  final String args, type;

  /// True when the tap originated from an explicit authored JSX callback (e.g. `onClick={onSave}`).
  final bool explicit;

  /// What the control was authored to call. Its arguments are here until
  /// [_wireCallbacks] writes them as code.
  final EventBinding? binding;

  /// [binding] as part of what tells one callback from another.
  String get bindingKey => binding == null ? '' : jsonEncode(binding!.toJson());

  @override
  bool _constant(_Printer p) => false;
  @override
  String _write(_Printer p, bool inConst, String? expectedType) => '($args) {}';
}

/// The name of a [Call] of a callback nothing may be listening to: the
/// callback, then what it is called with, by the name of each parameter.
const invokeCallback = 'h2f.invoke';

/// Whether the host of the screen always gives the callback [target].
bool _isRequiredCallback(X target, _Printer p) => switch (p.ctx.subst?[target]) {
  Lit(hostExpr: true) => true,
  _ => false,
};

/// The name of a [Call] that is the body of a [Fn] running one after another.
const callbackSequence = 'h2f.sequence';

/// An expression with the element's `layer-name`: the name of the widget
/// it becomes, and its doc comment, where it becomes one.
class Named extends X {
  Named(this.name, this.inner);
  final String name;
  final X inner;
  @override
  bool _constant(_Printer p) => p.isConst(inner);
  @override
  String _write(_Printer p, bool inConst, String? expectedType) => p.write(inner, inConst);
}
