/// A small Dart expression tree that knows where `const` goes.
library;

import 'dart_rename.dart' show dartExprRefsIdentifier, formatLessThanRhs, isSimplePostfixReceiver;
import 'defaults.dart' show argDefaults;
import 'names.dart';

/// A Dart expression being built.
sealed class X {
  const X();

  /// Whether the whole expression can be a constant.
  bool get k;

  /// The code, inside a constant context or not.
  String render(bool inConst);

  /// Calls [f] for every direct child [X] expression of this node.
  void visitChildren(void Function(X) f);

  /// Rebuilds this node with each direct child mapped through [f], returning
  /// `this` unchanged when every child is [identical] and preserving subclass
  /// identity and metadata (`Sel`, `TypedListX`, `MapX`, `flexOrder`, `why`,
  /// `sourceNode`, `hostCall`, `disjointTags`, `emitterOwned`, etc.).
  X mapChildren(X Function(X) f);

  /// While a shared widget's body is written: the leaves of its first use
  /// that are parameters, by identity, and the parameter each one is.
  static Map<X, X>? subst;

  /// While a shared widget's body is written: the layer-name comments in
  /// it its uses disagree on, which are left out.
  static Set<X>? silent;

  /// While a shared widget's body is written: the owners of states (the
  /// names state keys start with) its uses differ in, and the parameter
  /// each one is ([ownedCode]).
  static Map<String, String>? owners;

  /// While a branch of a [Sel] that is another use's is written: its owners
  /// of states by the names this use's have.
  static Map<String, String>? renames;
}

/// The render under way, counted. What [Call.k] and [ListX.k] work out is kept
/// for one render and no longer: a tree is changed in place between renders.
var _pass = 0;
var _rendering = false;

/// Whether a node's [X.k] may be kept for the rest of the render: not outside
/// one, nor while a shared body or one arm of a [Pick] is written, where it
/// depends on what the parameters and the arm's widths are.
bool get _keepsK =>
    _rendering &&
    X.subst == null &&
    X.owners == null &&
    Pick.activeMinWidth == null &&
    Pick.activeMaxWidth == null;

final _quoted = RegExp(r"'((?:[^'\\$]|\\.)*)'");
final _identStart = RegExp(r'^[A-Za-z0-9_]');
final _tokHexRx = RegExp(r'0x([0-9A-Fa-f]{8})');

/// [code] with the owners of states its strings name as their parameters
/// ([X.owners]), after [X.renames]: `'tab2:hover'` is `'$id:hover'`,
/// `'tab2'` is `id`.
String ownedCode(String code) => owned(code).$1;

/// [ownedCode], and whether it put a parameter in.
(String, bool) owned(String code) {
  final owners = X.owners ?? const {}, renames = X.renames ?? const {};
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
String _stateRead(Call c) {
  final map = _StateMap.of(c.pos.last, c.pos[c.pos.length - 2])!;
  final lead = [for (final p in c.pos.take(c.pos.length - 2)) p.render(false)];
  final named = [for (final e in c.named.entries) '${e.key}: ${e.value.render(false)}'];
  return '${c.name}(${[...lead, map.render(false), ...named].join(', ')})';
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

  List<(String, bool)> get _keys => [for (final k in map.keys) stateKeyCode(k)];

  @override
  bool get k => base.k && map.items.every((x) => x.k) && _keys.every((k) => k.$2);

  @override
  void visitChildren(void Function(X) f) {
    f(base);
    f(map);
  }

  @override
  X mapChildren(X Function(X) f) {
    final nb = f(base);
    final nm = f(map);
    if (identical(nb, base) && identical(nm, map)) return this;
    return nm is MapX ? _StateMap(nm, nb) : this;
  }

  @override
  String render(bool inConst) {
    final keys = _keys;
    final konst = base.k && map.items.every((x) => x.k) && keys.every((k) => k.$2);
    final inner = inConst || konst;
    final entries = [
      for (var i = map.items.length - 1; i >= 0; i--) '${keys[i].$1}: ${map.items[i].render(inner)}',
      'WidgetState.any: ${base.render(inner)}',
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
(String, bool) stateKeyCode(String key) {
  if (key.startsWith(':') && !key.contains(' ')) {
    final parts = [for (final a in cssStateAtoms(key.substring(1))) _flutterStates[a]];
    if (parts.length == 1 && parts.single != null) return (parts.single!, !parts.single!.startsWith('~'));
    if (parts.length == 2 && parts.every((p) => p != null && (p.startsWith('WidgetState.') || p.startsWith('~')))) {
      return (parts.join(' & '), false);
    }
  }
  final (code, param) = owned(str(key));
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
  bool get k => _isConst && !(X.subst?.containsKey(this) ?? false) && !owned(code).$2;
  @override
  void visitChildren(void Function(X) f) {}

  @override
  X mapChildren(X Function(X) f) => this;

  @override
  String render(bool inConst) => X.subst?[this]?.render(inConst) ?? ownedCode(code);
}

/// Whether [x] holds any of [subst]'s keys.
bool touches(X x, Map<X, X> subst) {
  if (subst.containsKey(x)) return true;
  var found = false;
  void walk(X child) {
    if (found) return;
    if (subst.containsKey(child)) {
      found = true;
      return;
    }
    child.visitChildren(walk);
  }

  x.visitChildren(walk);
  return found;
}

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

(List<String>, String) _hoistPaletteColors(
  List<String> locals,
  String body, {
  Set<String> reserved = const {},
}) {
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

(List<String>, String) _hoistStateScope(
  List<String> locals,
  String body, {
  Set<String> reserved = const {},
}) {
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
  if (s.codeUnitAt(i) == 46 /* . */) return false;
  var angle = 0;
  while (i < s.length) {
    final ch = s.codeUnitAt(i);
    if (ch == 60 /* < */) {
      angle++;
    } else if (ch == 62 /* > */) {
      if (angle == 0) return false;
      angle--;
    } else if (angle == 0 && (ch == 40 /* ( */ || ch == 91 /* [ */ || ch == 123 /* { */)) {
      break;
    }
    i++;
  }
  if (i >= s.length) return false;
  // Untyped dot-shorthands (`const .all(8)`) have no context type on a
  // standalone `const x = ...;` local declaration.
  if (s.codeUnitAt(i) == 46 /* . */) return false;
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
      } else if (!rawStr && ch == 92 /* \ */) {
        esc = true;
      } else if (ch == inStr) {
        inStr = 0;
        rawStr = false;
      }
      continue;
    }
    if (ch == 39 /* ' */ || ch == 34 /* " */) {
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

  /// Active enclosing viewport width bounds `[min, max)` while rendering
  /// inside an outer [Pick] arm, so dominated width tests fold away.
  static int? activeMinWidth;
  static int? activeMaxWidth;

  @override
  bool get k {
    final active = _activeRuns();
    return active.length == 1 && active.single.$3.k;
  }

  List<(int, int?, X)> _activeRuns() {
    final loBound = activeMinWidth ?? 0;
    final hiBound = activeMaxWidth;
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

  static bool _isBpValue(X x) => switch (x) {
    Lit l => l.k,
    Tok t => t.k,
    Call c when c.k => _bpValueCall(c.name),
    ListX l when l.k => l.items.every(_isBpValue),
    _ => false,
  };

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
  void visitChildren(void Function(X) f) {
    for (final (_, v) in runs) {
      f(v);
    }
  }

  @override
  X mapChildren(X Function(X) f) {
    var changed = false;
    final next = <(int, X)>[];
    for (final (from, v) in runs) {
      final nv = f(v);
      if (!identical(nv, v)) changed = true;
      next.add((from, nv));
    }
    return changed ? Pick(next, tokens) : this;
  }

  @override
  String render(bool inConst) => renderTyped(inConst, null);

  String renderTyped(bool inConst, String? expectedType) {
    final active = _activeRuns();
    if (active.length == 1) {
      final (lo, hi, v) = active.single;
      final prevMin = activeMinWidth, prevMax = activeMaxWidth;
      activeMinWidth = lo;
      activeMaxWidth = hi;
      try {
        return _renderWithType(v, inConst, expectedType);
      } finally {
        activeMinWidth = prevMin;
        activeMaxWidth = prevMax;
      }
    }
    if (activeMinWidth == null &&
        activeMaxWidth == null &&
        !tokens.sourceOnly &&
        runs.every((r) => r.$2 is Tok && (r.$2 as Tok).kind == 't' && r.$2.k)) {
      return '${tokens.responsive(this)}(context)';
    }
    final armType = active.any((a) => _isNullExpr(a.$3)) ? null : expectedType;
    String renderArm(int lo, int? hi, X v, {bool armConst = false, String? typeOverride}) {
      final prevMin = activeMinWidth, prevMax = activeMaxWidth;
      activeMinWidth = lo;
      activeMaxWidth = hi;
      try {
        return _renderWithType(v, armConst, typeOverride);
      } finally {
        activeMinWidth = prevMin;
        activeMaxWidth = prevMax;
      }
    }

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

    if (active.length >= 3 && active.every((a) => _isBpValue(a.$3) && !_isNullExpr(a.$3))) {
      // Disable dot-shorthands inside `.bp(...)` when the target Flutter
      // parameter is a supertype (e.g. `EdgeInsetsGeometry`, `AlignmentGeometry`,
      // `BoxBorder`, `BorderRadiusGeometry`, `Decoration`) where Dart 3.10
      // generic `T` inference cannot resolve subtype dot-shorthands.
      final bpArmType = _bpSupertypeArms.contains(armType) ? null : armType;
      final base = renderArm(active.first.$1, active.first.$2, active.first.$3, armConst: false, typeOverride: bpArmType);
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

/// An item of a list that is only there over some widths: `if (cond) item`.
class Cond extends X {
  Cond(this.test, this.item, {this.disjointTags = const [], this.emitterOwned = false});
  final String test;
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

  Cond withItem(X nextItem) => Cond(test, nextItem, disjointTags: disjointTags, emitterOwned: emitterOwned);

  /// Rebuilds this `Cond` with a new [nextTest] and [nextItem].
  ///
  /// Clears [disjointTags] and [emitterOwned] whenever [nextTest] differs from
  /// [test] unless the caller explicitly passes them (verified rename,
  /// equivalent transform, or guard strengthening).
  Cond withParts(String nextTest, X nextItem, {List<(Object, int)>? disjointTags, bool? emitterOwned}) => Cond(
    nextTest,
    nextItem,
    disjointTags: disjointTags ?? (nextTest == test ? this.disjointTags : const []),
    emitterOwned: emitterOwned ?? (nextTest == test && this.emitterOwned),
  );

  @override
  void visitChildren(void Function(X) f) => f(item);

  @override
  X mapChildren(X Function(X) f) {
    final ni = f(item);
    return identical(ni, item) ? this : withItem(ni);
  }

  @override
  bool get k => false;
  @override
  String render(bool inConst) => 'if (${ownedCode(typedIsOn(test))}) ${item.render(false)}';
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

  /// Rebuilds this loop preserving its kind (indexed, fixed repeat, or data-backed).
  ForX withParts(X? nextData, X nextBody) => countExpr != null
      ? ForX.indexed(binder, countExpr!, nextBody)
      : count != null
      ? ForX.repeat(count, nextBody)
      : ForX(binder, nextData, nextBody, indexBinder: indexBinder);

  @override
  void visitChildren(void Function(X) f) {
    if (data case final d?) f(d);
    f(body);
  }

  @override
  X mapChildren(X Function(X) f) {
    final nd = data == null ? null : f(data!);
    final nb = f(body);
    return identical(nd, data) && identical(nb, body) ? this : withParts(nd, nb);
  }

  @override
  bool get k => false;

  @override
  String render(bool inConst) {
    final bodyCode = body is ListX
        ? '...[${(body as ListX).items.map((x) => x.render(false)).join(', ')}]'
        : body.render(false);
    if (countExpr != null) {
      return 'for (var $binder = 0; $binder < ${formatLessThanRhs(countExpr!)}; $binder++) $bodyCode';
    }
    if (count != null) return 'for (var i = 0; i < $count; i++) $bodyCode';
    final dataCode = data!.render(false);
    if (indexBinder case final idx?) {
      final idxUsed = idx.isNotEmpty && idx != '_' && dartExprRefsIdentifier(bodyCode, idx);
      final valUsed =
          binder.isNotEmpty && binder != '_' && binder != idx && dartExprRefsIdentifier(bodyCode, binder);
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
  void visitChildren(void Function(X) f) {
    for (final (_, val) in fields) {
      f(val);
    }
  }

  @override
  X mapChildren(X Function(X) f) {
    var changed = false;
    final next = <(String, X)>[];
    for (final (name, val) in fields) {
      final nv = f(val);
      if (!identical(nv, val)) changed = true;
      next.add((name, nv));
    }
    return changed ? RecordX(next) : this;
  }

  @override
  bool get k => fields.every((f) => f.$2.k);

  @override
  String render(bool inConst) {
    final parts = [for (final (name, val) in fields) '$name: ${val.render(inConst)}'];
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
  bool get k =>
      flag.k &&
      switch (flag.render(false)) {
        'true' => on.k,
        'false' => off.k,
        _ => on.k && off.k,
      };

  /// [x] written, as the other use's branch where [other] says.
  String _side(X x, bool other, bool inConst, [String? expectedType]) {
    if (!other || renames.isEmpty) return _renderWithType(x, inConst, expectedType);
    final prev = X.renames;
    X.renames = {...?prev, for (final e in renames.entries) e.key: prev?[e.value] ?? e.value};
    try {
      return _renderWithType(x, inConst, expectedType);
    } finally {
      X.renames = prev;
    }
  }

  @override
  String render(bool inConst) => renderTyped(inConst, null);

  static final _simpleNegTarget = RegExp(r'^[A-Za-z_][A-Za-z0-9_.]*$');

  String _renderChain(bool inConst, String? expectedType) {
    final f = flag.render(inConst);
    if (f == 'true') return _side(on, otherOn, inConst, expectedType);
    if (f == 'false') return _side(off, !otherOn, inConst, expectedType);
    final armType = _isNullExpr(on) || _isNullExpr(off) ? null : expectedType;
    final a = _side(on, otherOn, inConst, armType);
    final String b;
    if (off is Sel && (renames.isEmpty || otherOn)) {
      b = (off as Sel)._renderChain(inConst, armType);
    } else {
      b = _side(off, !otherOn, inConst, armType);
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
  String renderTyped(bool inConst, String? expectedType) {
    final f = flag.render(inConst);
    if (f == 'true') return _side(on, otherOn, inConst, expectedType);
    if (f == 'false') return _side(off, !otherOn, inConst, expectedType);
    final res = _renderChain(inConst, expectedType);
    return res.contains(' ? ') ? '($res)' : res;
  }
}

/// A parameter of a shared widget, as its body reads it.
class Param extends X {
  const Param(this.name);
  final String name;
  @override
  void visitChildren(void Function(X) f) {}

  @override
  X mapChildren(X Function(X) f) => this;

  @override
  bool get k => false;
  @override
  String render(bool inConst) => name;
}

/// [target] with code after it: a method call on it, `.createShader(rect)`.
class Then extends X {
  Then(this.target, this.suffix);
  final X target;
  final String suffix;
  @override
  void visitChildren(void Function(X) f) => f(target);
  @override
  X mapChildren(X Function(X) f) {
    final nt = f(target);
    return identical(nt, target) ? this : Then(nt, suffix);
  }
  @override
  bool get k => false;
  @override
  String render(bool inConst) => '${target.render(false)}${ownedCode(suffix)}';
}

/// A function literal: `(params) => body`.
class Fn extends X {
  Fn(this.params, this.body);
  final String params;
  final X body;
  @override
  void visitChildren(void Function(X) f) => f(body);
  @override
  X mapChildren(X Function(X) f) {
    final nb = f(body);
    return identical(nb, body) ? this : Fn(params, nb);
  }
  @override
  bool get k => false;
  @override
  String render(bool inConst) => '($params) => ${body.render(false)}';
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

  @override
  void visitChildren(void Function(X) f) => f(call ?? body);

  @override
  X mapChildren(X Function(X) f) {
    if (call case final c?) {
      final nc = f(c);
      if (identical(nc, c)) return this;
      if (nc is Call) {
        return Ref(
          body,
          hint: hint,
          forced: forced,
          name: name,
          id: id,
          extractable: extractable,
          pinned: pinned,
          paintBoundary: paintBoundary,
        )..call = nc;
      }
      return nc;
    }
    final nb = f(body);
    if (identical(nb, body)) return this;
    return Ref(
      nb,
      hint: hint,
      forced: forced,
      name: name,
      id: id,
      extractable: extractable,
      pinned: pinned,
      paintBoundary: paintBoundary,
    );
  }

  @override
  bool get k => (X.subst?.containsKey(this) ?? false) ? X.subst![this]!.k : (call?.k ?? body.k);

  @override
  String render(bool inConst) {
    if (X.subst?[this] case final p?) return p.render(inConst);
    return call?.render(inConst) ?? body.render(inConst);
  }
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

  bool _k = false;
  int _kPass = 0;

  @override
  bool get k {
    if (!_keepsK) return !(X.subst?.containsKey(this) ?? false) && _konst;
    if (_kPass != _pass) {
      _k = _konst;
      _kPass = _pass;
    }
    return _k;
  }

  bool get _konst => ctorConst && pos.every((x) => x.k) && named.values.every((x) => x.k);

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

  @override
  void visitChildren(void Function(X) f) {
    for (final p in pos) {
      f(p);
    }
    for (final v in named.values) {
      f(v);
    }
  }

  @override
  X mapChildren(X Function(X) f) {
    var changed = false;
    final nextPos = pos.isEmpty
        ? pos
        : [
            for (final p in pos)
              () {
                final np = f(p);
                if (!identical(np, p)) changed = true;
                return np;
              }(),
          ];
    final nextNamed = named.isEmpty
        ? named
        : {
            for (final e in named.entries)
              e.key: () {
                final nv = f(e.value);
                if (!identical(nv, e.value)) changed = true;
                return nv;
              }(),
          };
    return changed ? rebuild(pos: nextPos, named: nextNamed) : this;
  }

  /// The same call with [arg] added first among the named arguments.
  Call withFirst(String key, X arg) => rebuild(named: {key: arg, ...named});

  @override
  String render(bool inConst) => renderTyped(inConst, null);

  static bool _hasActiveSubst(X x) {
    final sub = X.subst;
    if (sub == null || sub.isEmpty) return false;
    return touches(x, sub);
  }

  String renderTyped(bool inConst, String? expectedType) {
    if (_rendering) return _write(inConst, expectedType);
    _rendering = true;
    _pass++;
    try {
      return _write(inConst, expectedType);
    } finally {
      _rendering = false;
    }
  }

  String _write(bool inConst, String? expectedType) {
    if (X.subst?[this] case final p?) return p.render(inConst);
    if (name.isEmpty && pos.length == 1 && named.isEmpty) {
      return '(${pos.single.render(inConst)})';
    }
    if (name == paletteColorCall && pos.length >= 3) {
      final cssVar = pos[0] is Lit ? (pos[0] as Lit).code : null;
      final sv = ScreenVars.active;
      if (cssVar != null &&
          sv != null &&
          sv.themedColors.containsKey(cssVar) &&
          !_hasActiveSubst(pos[1]) &&
          !_hasActiveSubst(pos[2])) {
        return sv.referThemed(cssVar, inStyles: ScreenVars.inStylesFile);
      }
      final armType = _isNullExpr(pos[1]) || _isNullExpr(pos[2]) ? null : expectedType;
      return '(context.isDark ? ${_renderWithType(pos[2], false, armType)} : ${_renderWithType(pos[1], false, armType)})';
    }
    if (name == darkScheme) {
      final armType = _isNullExpr(pos[0]) || _isNullExpr(pos[1]) ? null : expectedType;
      return '(context.isDark ? ${_renderWithType(pos[1], false, armType)} : ${_renderWithType(pos[0], false, armType)})';
    }
    if (name == '?' && pos.length == 3 && named.isEmpty) {
      return Sel('', pos[0], pos[1], pos[2]).renderTyped(inConst, expectedType);
    }
    if ((name == 'context.state' || name == 'context.stateOf') &&
        pos.length >= 2 &&
        _StateMap.of(pos.last, pos[pos.length - 2]) != null) {
      return _stateRead(this);
    }
    var callName = name;
    var skipWidthHeight = false;
    if (name == 'SizedBox' &&
        pos.isEmpty &&
        named.containsKey('width') &&
        named.containsKey('height') &&
        named.keys.every((k) => k == 'width' || k == 'height' || k == 'child' || k == 'key')) {
      final w = named['width']!, h = named['height']!;
      if (w is Lit && h is Lit && !(X.subst?.containsKey(w) ?? false) && !(X.subst?.containsKey(h) ?? false)) {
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
    final c = k;
    final inner = inConst || c;
    // `child` and `children` go last (sort_child_properties_last).
    final keys = [
      ...named.keys.where((n) => n != 'child' && n != 'children' && (!skipWidthHeight || (n != 'width' && n != 'height'))),
      ...named.keys.where((n) => n == 'child' || n == 'children'),
    ];
    final defaults = hostCall ? null : (argDefaults[name] ?? _runtimeArgDefaults[name]);
    final args = <String>[
      for (var i = 0; i < pos.length; i++) _renderWithType(pos[i], inner, _posArgType(name, i)),
    ];
    for (final n in keys) {
      final argVal = named[n]!;
      final argType = _namedArgType(name, n);
      final rendered = _renderWithType(argVal, inner, argType);
      if (defaults != null &&
          argVal.k &&
          !(X.subst?.containsKey(argVal) ?? false) &&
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

/// Renders [x] using Dart 3.10 dot shorthands when [expectedType] is a
/// statically known parameter type on the enclosing constructor call.
String _renderWithType(X x, bool inConst, String? expectedType) {
  if (expectedType == null) return x.render(inConst);
  if (X.subst?[x] case final p?) return p.render(inConst);
  switch (x) {
    case Lit l:
      final code = ownedCode(l.code);
      if (expectedType != 'double' && code.startsWith('$expectedType.')) {
        final member = code.substring(expectedType.length + 1);
        if (_staticMemberName.hasMatch(member)) return '.$member';
      }
      return code;
    case Pick p:
      return p.renderTyped(inConst, expectedType);
    case Call c:
      return c.renderTyped(inConst, expectedType);
    case Tok t:
      if (X.subst case final s? when touches(t.value, s)) return _renderWithType(t.value, inConst, expectedType);
      if (t.screenVars != null && t.cssVar != null) {
        if (!t.tokens.frozen) return _renderWithType(t.value, inConst, expectedType);
        final sv = ScreenVars.active ?? t.screenVars!;
        if (sv.constColors.containsKey(t.cssVar) || sv.constLengths.containsKey(t.cssVar)) {
          return sv.referConst(t.cssVar!, inStyles: ScreenVars.inStylesFile);
        }
      }
      if (!t.tokens.frozen) {
        t.tokens.count(t);
        return _renderWithType(t.value, inConst, expectedType);
      }
      final name = t.tokens.nameOf(t);
      if (name == null) return _renderWithType(t.value, inConst, expectedType);
      t.tokens.used.add(name);
      return name;
    default:
      return x.render(inConst);
  }
}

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
  ('Column' || 'Row' || 'Flex' || 'FlexLine' || 'Wrap' || 'Stack' || 'Text' || 'RichText' || 'InlineFlow' || 'Directionality' || 'Tracks' || 'FractionalConstraints' || 'MultiColumn', 'textDirection') => 'TextDirection',
  ('Column' || 'Row' || 'Flex' || 'FlexLine' || 'TextStyle' || 'StrutStyle', 'textBaseline') => 'TextBaseline',
  ('Baseline', 'baselineType') => 'TextBaseline',
  ('Wrap', 'alignment' || 'runAlignment') => 'WrapAlignment',
  ('Wrap', 'crossAxisAlignment') => 'WrapCrossAlignment',
  ('Stack', 'fit') => 'StackFit',
  ('Stack' || 'Align' || 'Container' || 'AnimatedContainer' || 'OverflowBox' || 'FractionallySizedBox' || 'FittedBox' || 'Transform' || 'Transform.scale' || 'AnimatedScale' || 'Transform.rotate' || 'AnimatedRotate' || 'Image' || 'DecorationImage' || 'SnappedPicture' || 'SvgPicture.string' || 'FractionalWidth', 'alignment') => 'Alignment',
  ('LinearGradient', 'begin' || 'end') => 'Alignment',
  ('RadialGradient' || 'SweepGradient', 'center' || 'focal') => 'Alignment',
  ('LinearGradient' || 'RadialGradient' || 'SweepGradient' || 'ImageFilter.blur', 'tileMode') => 'TileMode',
  ('Padding' || 'AnimatedPadding' || 'Container' || 'AnimatedContainer' || 'SingleChildScrollView' || 'ListView' || 'InlineBox', 'padding') => 'EdgeInsets',
  ('Container' || 'AnimatedContainer' || 'FlexCell' || 'TrackCell' || 'InlineFrameSpan' || 'InlineBox' || 'InlineAtom' || 'FloatSlot', 'margin') => 'EdgeInsets',
  ('InlineFrameSpan', 'insets') => 'EdgeInsets',
  ('FlexCell' || 'FloatSlot', 'frame') => 'EdgeInsets',
  ('FlexCell', 'marginFraction' || 'frameFraction') => 'EdgeInsets',
  ('TrackCell' || 'FloatSlot', 'marginShare' || 'frameShare') => 'EdgeInsets',
  ('Tracks', 'subgridFrame') => 'EdgeInsets',
  ('StickyBlock' || 'InnerShadow', 'inset') => 'EdgeInsets',
  ('InsetClip' || 'RoundInsetClip', 'px' || 'share') => 'EdgeInsets',
  ('FlexCell' || 'TrackCell', 'autoMargin') => 'AutoEdges',
  ('Column' || 'Row' || 'Flex' || 'Wrap' || 'Stack' || 'Container' || 'AnimatedContainer' || 'ClipRRect' || 'ClipPath' || 'ClipRect' || 'ClipOval' || 'SingleChildScrollView' || 'FittedBox', 'clipBehavior') => 'Clip',
  ('ClipRRect' || 'BoxDecoration' || 'RoundInsetClip' || 'SnappedBackground' || 'InnerShadow', 'borderRadius') => 'BorderRadius',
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
  ('Text' || 'AnimatedDefaultTextStyle' || 'RichText' || 'InlineFlow' || 'LineBox' || 'EditableText' || 'HtmlTextInput', 'textAlign') => 'TextAlign',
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
  ) => 'double',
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
  bool _k = false;
  int _kPass = 0;

  /// Rebuilds this list with replaced [items], preserving [flexOrder] and
  /// concrete subclasses ([TypedListX], [MapX]).
  ListX rebuild(List<X> items) => ListX(items, flexOrder: flexOrder);

  @override
  void visitChildren(void Function(X) f) {
    for (final i in items) {
      f(i);
    }
  }

  @override
  X mapChildren(X Function(X) f) {
    var changed = false;
    final next = [
      for (final i in items)
        () {
          final ni = f(i);
          if (!identical(ni, i)) changed = true;
          return ni;
        }(),
    ];
    return changed ? rebuild(next) : this;
  }

  @override
  bool get k {
    if (!_keepsK) return X.subst?[this]?.k ?? items.every((x) => x.k);
    if (_kPass != _pass) {
      _k = items.every((x) => x.k);
      _kPass = _pass;
    }
    return _k;
  }

  @override
  String render(bool inConst) {
    if (_rendering) return _write(inConst);
    _rendering = true;
    _pass++;
    try {
      return _write(inConst);
    } finally {
      _rendering = false;
    }
  }

  String _write(bool inConst) {
    // A list whose items a shared widget is given ([Emitter._share]).
    if (X.subst?[this] case final s?) return s.render(inConst);
    final c = k;
    final prefix = !inConst && c ? 'const ' : '';
    return '$prefix[${items.map((x) => x.render(inConst || c)).join(', ')}${items.length > 1 ? ',' : ''}]';
  }
}

/// A typed list literal `<T>[...]` for repeat-loop data.
class TypedListX extends ListX {
  TypedListX(this.elementType, super.items);
  final String elementType;

  @override
  TypedListX rebuild(List<X> items) => TypedListX(elementType, items);

  @override
  String _write(bool inConst) {
    if (X.subst?[this] case final s?) return s.render(inConst);
    final c = k;
    final prefix = !inConst && c ? 'const ' : '';
    return '$prefix<$elementType>[${items.map((x) => x.render(inConst || c)).join(', ')}${items.length > 1 ? ',' : ''}]';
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
  bool get k => super.k && !keys.any((key) => owned(str(key)).$2);
  @override
  String _write(bool inConst) {
    final c = k;
    final prefix = !inConst && c ? 'const ' : '';
    final entries = [
      for (var i = 0; i < items.length; i++) '${ownedCode(str(keys[i]))}: ${items[i].render(inConst || c)}',
    ];
    return '$prefix{${entries.join(', ')}${items.length > 1 ? ',' : ''}}';
  }
}

/// A value that may become a constant in `tokens.dart`, by its kind
/// ([Tokens.nameOf]).
class Tok extends X {
  Tok(this.tokens, this.kind, this.value, {this.use, this.cssVar, this.screenVars}) : key = value.render(true);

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
  void visitChildren(void Function(X) f) => f(value);

  @override
  X mapChildren(X Function(X) f) {
    final nv = f(value);
    return identical(nv, value)
        ? this
        : Tok(tokens, kind, nv, use: use, cssVar: cssVar, screenVars: screenVars);
  }

  @override
  bool get k => value.k && !(X.subst?.containsKey(this) ?? false) && (X.subst == null || !touches(value, X.subst!));

  @override
  String render(bool inConst) {
    if (X.subst?[this] case final p?) return p.render(inConst);
    // A shared value with a parameter of a widget in it is that widget's own.
    if (X.subst case final s? when touches(value, s)) return value.render(inConst);
    if (screenVars != null && cssVar != null) {
      if (!tokens.frozen) return value.render(inConst);
      final sv = ScreenVars.active ?? screenVars!;
      if (sv.constColors.containsKey(cssVar) || sv.constLengths.containsKey(cssVar)) {
        return sv.referConst(cssVar!, inStyles: ScreenVars.inStylesFile);
      }
    }
    if (!tokens.frozen) {
      tokens.count(this);
      return value.render(inConst);
    }
    final name = tokens.nameOf(this);
    if (name == null) return value.render(inConst);
    tokens.used.add(name);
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

  static bool inStylesFile = false;
  static ScreenVars? active;

  /// Monotonic counter incremented whenever [referConst] or [referThemed]
  /// emits a reference to a screen-local (non-shared) token, allowing
  /// `_StyleSheet` to structurally block cross-screen style promotion.
  static int localRefCounter = 0;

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

  String referConst(String cssVar, {required bool inStyles}) {
    final s = shared;
    if (s != null) {
      final myC = constColors[cssVar];
      final shC = s.constColors[cssVar];
      if (myC != null && shC != null && myC.argb == shC.argb) {
        s.usedConst.add(cssVar);
        usedSharedClasses.add(s.tokensClass);
        return '${s.tokensClass}.${shC.field}';
      }
      final myL = constLengths[cssVar];
      final shL = s.constLengths[cssVar];
      if (myL != null && shL != null && (myL.px - shL.px).abs() <= 1e-6) {
        s.usedConst.add(cssVar);
        usedSharedClasses.add(s.tokensClass);
        return '${s.tokensClass}.${shL.field}';
      }
    }
    usedConst.add(cssVar);
    if (!isAppShared) localRefCounter++;
    if (emitInStyles && flatConstInStyles) {
      final name = flatConstNameOf(cssVar);
      return inStyles ? name : 'styles.$name';
    }
    final field = constColors[cssVar]?.field ?? constLengths[cssVar]!.field;
    final prefix = emitInStyles && !inStyles ? 'styles.' : '';
    return '$prefix$tokensClass.$field';
  }

  String referThemed(String cssVar, {required bool inStyles}) {
    final s = shared;
    if (s != null) {
      final myT = themedColors[cssVar];
      final shT = s.themedColors[cssVar];
      if (myT != null && shT != null && myT.light == shT.light && myT.dark == shT.dark) {
        s.usedThemed.add(cssVar);
        usedSharedClasses.add(s.colorsClass);
        return '${s.colorsClass}.of(context).${shT.field}';
      }
    }
    usedThemed.add(cssVar);
    if (!isAppShared) localRefCounter++;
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
            '      MediaQuery.platformBrightnessOf(context) == Brightness.dark ? dark : light;',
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
  static List<Tok>? _active;

  static T record<T>(List<Tok> log, T Function() build) {
    final previous = _active;
    _active = log;
    try {
      return build();
    } finally {
      _active = previous;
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

  void count(Tok t) {
    if (sourceOnly) {
      if (t.kind == 'c') _first.putIfAbsent(t.key, () => t);
      return;
    }
    TokenTrace._active?.add(t);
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
          'TextStyle $name(BuildContext context) => ${p.chain('context.w', (v) => v.render(true))};'
        else ...[
          'TextStyle $name(BuildContext context) {',
          '  final width = context.w;',
          '  return ${p.chain('width', (v) => v.render(true))};',
          '}',
        ],
    ];
    // A declaration can name another token for the first time, so the list
    // grows while it is written.
    for (var i = 0; i < _names.length; i++) {
      final e = _names.entries.elementAt(i);
      out.add('const ${e.value} = ${_first[e.key]!.value.render(true)};');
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
        RegExp(
          r"\[FontFeature\('liga',\s*0,?\),\s*FontFeature\('clig',\s*0,?\),\s*FontFeature\('calt',\s*0,?\),?\]",
        ),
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
  const Tap(this.id, this.role, {this.args = '', this.type = 'VoidCallback?', this.explicit = false});
  final String id, role;

  /// What it is called with (`checked`), and the parameter's type.
  final String args, type;

  /// True when the tap originated from an explicit authored JSX callback (e.g. `onClick={onSave}`).
  final bool explicit;
  @override
  void visitChildren(void Function(X) f) {}

  @override
  X mapChildren(X Function(X) f) => this;

  @override
  bool get k => false;
  @override
  String render(bool inConst) => X.subst?[this]?.render(inConst) ?? '($args) {}';
}

/// An expression with the element's `layer-name`: the name of the widget
/// it becomes, and its doc comment, where it becomes one.
class Named extends X {
  Named(this.name, this.inner);
  final String name;
  final X inner;
  @override
  void visitChildren(void Function(X) f) => f(inner);
  @override
  X mapChildren(X Function(X) f) {
    final ni = f(inner);
    return identical(ni, inner) ? this : Named(name, ni);
  }
  @override
  bool get k => inner.k;
  @override
  String render(bool inConst) => inner.render(inConst);
}
