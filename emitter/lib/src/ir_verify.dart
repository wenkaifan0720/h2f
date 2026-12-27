/// Checks what every lowered page keeps, whatever it was lowered from:
///
/// - **I2, closed terms**: a widget reads its own parameters, its state's
///   fields, what is bound round it, and what its library declares or imports.
/// - **I3, guarded `!`**: no local worked out before a build's return asserts a
///   nullable parameter that nothing has tested by then.
/// - **I4, constants and imports**: nothing `const` holds a value that is not one,
///   and `css_states.dart` is imported where it is read, and written where it is
///   imported.
/// - **I5, wiring**: what a widget puts its parameters in the place of
///   (`subst`) is still in its body; a widget reads what it requires; and a use
///   gives a widget all it requires and nothing it does not take.
/// - **I6, values**: no `null` for an argument that takes none, and no
///   `Decoration` for a `BoxDecoration`.
/// - **I7, constraints**: no flexible item along an axis without end or in
///   anything but a line, and no `Positioned` outside a `Stack` or with both
///   offsets and an extent on one axis. No reversed bounds and no box that is to
///   fill an axis without end, and no `OverflowBox` as large as one; no width,
///   height or padding below 0; and no `LayoutBuilder` where its size is asked
///   before it is laid out.
/// - **I8, one of each**: no two declarations of a name in a library or a class.
/// - **I9, styles**: a styles file reads no widget and no field of a state.
/// - **I10, states**: every read and mutation has a known interpretation.
///
/// The passes that lower a page keep these by construction; this reads the
/// result back. Conversion enables it by default. Library callers can opt in
/// with Options.verifyIr or H2F_VERIFY_IR=1.
library;

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'code.dart';
import 'dart_rename.dart';
import 'defaults.dart' show argDefaults, cssBoxNames;
import 'runtime.dart' show readsCssStates;
import 'sdk_names.dart' show flutterSdkPublicNames;

/// One place that breaks an invariant.
final class IrViolation {
  const IrViolation(this.invariant, this.where, this.message, {this.code = ''});

  /// `I2` to `I10`.
  final String invariant;

  /// The widget or the file it is in.
  final String where;
  final String message;

  /// The code there, cut short.
  final String code;

  @override
  String toString() => '$invariant $where: $message${code.isEmpty ? '' : ' | $code'}';
}

/// An output that breaks an invariant, where it was asked to be checked.
final class IrInvariantError extends StateError {
  IrInvariantError(this.violations)
    : super('the lowered IR breaks its invariants in ${violations.length} place(s):\n${violations.join('\n')}');
  final List<IrViolation> violations;
}

/// A widget of the screen's own, as the emitter holds it.
final class IrDef {
  const IrDef(
    this.name,
    this.body, {
    this.params = const [],
    this.fields = const [],
    this.locals = const [],
    this.subst = const {},
    this.silent = const {},
    this.owners = const {},
  });

  final String name;
  final X body;

  /// Its parameters and its state's fields: (name, type).
  final List<(String, String)> params, fields;

  /// The statements before its build's return.
  final List<String> locals;

  /// Active substitutions, silenced comments and owner parameters.
  final Map<X, X> subst;
  final Set<X> silent;
  final Map<String, String> owners;
  RenderContext get context => RenderContext(subst: subst, silent: silent, owners: owners);
}

/// What a screen's [tree] and the widgets it is made of ([defs]) break.
///
/// [sources] is the Dart written for them, by path ([verifyLibraries]). Left
/// out, they are written here as they stand, over [styles], the declarations of
/// their styles file. [proxies] are widgets of the screen's own that lay their
/// child out in the room they are given.
List<IrViolation> verifyIrInvariants({
  required X tree,
  List<IrDef> defs = const [],
  Set<String> proxies = const {},
  Map<String, String>? sources,
  String? styles,
  bool referenceOnly = false,
  Iterable<String> unresolvedStateKeys = const [],
}) => [
  for (final key in unresolvedStateKeys) IrViolation('I10', 'the screen', 'unresolved state key', code: key),
  ..._constness('the screen', tree),
  for (final d in defs) ..._constness(d.name, d.body, d.context),
  ..._nulls('the screen', tree),
  for (final d in defs) ...[..._bindings(d), ..._nulls(d.name, d.body, d.context), ..._forDataNullAsserts(d)],
  ..._Constraints({for (final d in defs) d.name: d}, proxies, referenceOnly: referenceOnly).check(tree),
  ...verifyLibraries(sources ?? _written(tree, defs, styles)),
];

Map<String, String> _written(X tree, List<IrDef> defs, String? styles) {
  String widget(String name, X body, List<(String, String)> fields, List<String> locals, [RenderContext ctx = RenderContext.empty]) => [
    'class $name extends StatelessWidget {',
    // An IrDef stands for a generated widget with a const constructor. The
    // synthetic declaration has no requiredness information about its fields.
    if (fields.isEmpty)
      '  const $name();'
    else ...[
      '  const $name({',
      for (final (n, _) in fields) '    this.$n,',
      '  });',
    ],
    for (final (n, type) in fields) '  final $type $n;',
    '  Widget build(BuildContext context) {',
    for (final l in locals) '    $l',
    '    return ${body.render(ctx)};',
    '  }',
    '}',
  ].join('\n');
  final screen = [
    widget('Screen', tree, const [], const []),
    for (final d in defs) widget(d.name, d.body, [...d.params, ...d.fields], d.locals, d.context),
  ].join('\n');
  final reads = readsCssStates(screen);
  return {
    'screen.dart': [
      if (reads) "import 'css_states.dart';",
      if (styles != null) "import 'styles.dart' as styles;",
      screen,
    ].join('\n'),
    'styles.dart': ?styles,
    if (reads) 'css_states.dart': '',
  };
}

// ------------------------------------------------------------------ constants

/// The nodes of [root] that say they are constant and hold one that does not.
List<IrViolation> _constness(String where, X root, [RenderContext ctx = RenderContext.empty]) {
  final out = <IrViolation>[];
  walkTree(root, (x) {
    if (ctx.subst?.containsKey(x) ?? false) return false;
    final loose = switch (x) {
      Sel s when s.isConst(ctx) && !const {'true', 'false'}.contains(s.flag.render(ctx)) => [
        s.flag,
        s.on,
        s.off,
      ].where((c) => !c.isConst(ctx)).firstOrNull,
      Sel _ => null,
      Call _ || ListX _ || RecordX _ || ForX _ when x.isConst(ctx) => () {
        X? bad;
        x.forEachChild((c) => bad ??= c.isConst(ctx) ? null : c);
        return bad;
      }(),
      _ => null,
    };
    if (loose != null) {
      out.add(
        IrViolation(
          'I4',
          where,
          'a constant ${x is Call ? x.name : x.runtimeType} holds a value that is not one',
          code: _short(loose.render(ctx)),
        ),
      );
    }
    return true;
  });
  return out;
}

/// Checks that no unguarded `ForX.data` expression in [d] eagerly evaluates
/// `<param>!` on a nullable parameter or state field of [d] before any branch
/// guard inside the loop body runs.
List<IrViolation> _forDataNullAsserts(IrDef d) {
  final nullable = {
    for (final (name, type) in [...d.params, ...d.fields])
      if (type.endsWith('?')) name,
  };
  if (nullable.isEmpty) return const [];
  final out = <IrViolation>[];
  // Read the active, substituted expression under the same branch facts as
  // the emitted Dart. A Pick arm, unrelated flag or enclosing loop says
  // nothing about whether a particular nullable value is present.
  final seen = Set<X>.identity();
  var hasLoop = false;
  void scan(X x) {
    if (hasLoop || !seen.add(x)) return;
    final active = d.subst[x] ?? x;
    if (active is ForX && active.data != null) {
      hasLoop = true;
    } else {
      active.forEachChild(scan);
    }
  }
  scan(d.body);
  if (!hasLoop) return const [];
  final code = d.body.render(d.context);
  final unit = parseString(content: 'void check() => [$code];', throwIfDiagnostics: false).unit;
  final guards = _Guards(nullable, (local, name, _) {
    if (local == _Guards.iterable) {
      out.add(IrViolation('I3', d.name, 'for-loop data asserts nullable parameter $name! before a guard',
          code: _short(code)));
    }
  });
  guards.body((unit.declarations.first as FunctionDeclaration).functionExpression.body, const {});
  return out;
}

String _short(String code) {
  final line = code.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.length <= 120 ? line : '${line.substring(0, 117)}...';
}

// --------------------------------------------------------- parameters, values

/// I5 is an identity invariant, independent of the spelling or value of a
/// replacement. In particular a dormant Ref body cannot satisfy a live key.
List<IrViolation> _bindings(IrDef d) {
  final out = <IrViolation>[];
  if (d.subst.isNotEmpty) {
    for (final key in unreachableKeys(d.body, d.subst.keys)) {
      final name = d.subst[key]!.render();
      final code = key.render();
      var copied = false;
      walkTree(d.body, (x) {
        copied |= x.runtimeType == key.runtimeType && x.render() == code;
        return !copied;
      });
      final reason = copied ? 'a node that its body has a copy of' : 'a node missing from its body';
      out.add(IrViolation('I5', d.name, '$name stands for $reason', code: _short(code)));
    }
  }
  final bound = {for (final (name, _) in [...d.params, ...d.fields]) name};
  walkBindings(d.body, bound, (x, scope) {
    if (x is! Cond) return;
    for (final name in x.testExpr.referencedParams.difference(scope)) {
      out.add(IrViolation('I2', d.name, 'unbound condition parameter $name', code: _short(x.test)));
    }
  }, subst: d.subst);
  return out;
}

/// The arguments of [root] that may be `null` and have a default that is not:
/// the parameter takes no `null`.
List<IrViolation> _nulls(String where, X root, [RenderContext ctx = RenderContext.empty]) {
  bool mayBeNull(X x) => switch (x) {
    _ when ctx.subst?.containsKey(x) ?? false => false,
    Lit l => l.code == 'null',
    Named n => mayBeNull(n.inner),
    Tok t => mayBeNull(t.value),
    Sel s => mayBeNull(s.on) || mayBeNull(s.off),
    Pick p => p.runs.any((r) => mayBeNull(r.$2)),
    Call c when c.name == darkScheme || c.name == 'context.state' => c.pos.any(mayBeNull),
    _ => false,
  };
  final out = <IrViolation>[];
  walkTree(root, (x) {
    if (ctx.subst?.containsKey(x) ?? false) return false;
    if (x is Call) {
      final defaults = argDefaults[x.name];
      for (final MapEntry(:key, :value) in x.named.entries) {
        if (defaults?[key] case final d? when d != 'null' && mayBeNull(value)) {
          out.add(
            IrViolation(
              'I6',
              where,
              '${x.name} is given null for $key, which takes none',
              code: _short(value.render(ctx)),
            ),
          );
        }
      }
    }
    return true;
  });
  return out;
}

// ---------------------------------------------------------------- constraints

/// Whether a box is handed an end to an axis on every pass it is laid out in.
enum _Room { bounded, unbounded, unknown }

enum _Along { row, column }

/// The widgets a function literal returns for the arguments it is [given], as
/// terms: a parameter or a local stands for what it holds, an element of a list
/// for any of the list's.
final class _Built {
  _Built(FunctionExpression function, List<X> given) {
    for (final (i, p) in (function.parameters?.parameters ?? const <FormalParameter>[]).indexed) {
      if (p.name?.lexeme case final name? when i < given.length) _held[name] = given[i];
    }
    switch (function.body) {
      case ExpressionFunctionBody(:final expression):
        returned.add(_term(expression));
      case BlockFunctionBody(:final block):
        _statement(block);
      default:
        break;
    }
  }

  final _held = <String, X>{};
  final returned = <X>[];

  void _statement(Statement? x) {
    switch (x) {
      case Block b:
        b.statements.forEach(_statement);
      case IfStatement i:
        _statement(i.thenStatement);
        _statement(i.elseStatement);
      case ReturnStatement(:final expression?):
        returned.add(_term(expression));
      case VariableDeclarationStatement v:
        for (final variable in v.variables.variables) {
          if (variable.initializer case final value?) _held[variable.name.lexeme] = _term(value);
        }
      default:
        break;
    }
  }

  X _term(Expression x) {
    switch (x) {
      case ParenthesizedExpression p:
        return _term(p.expression);
      case SimpleIdentifier i when _held[i.name] != null:
        return _held[i.name]!;
      case MethodInvocation(:final target?, methodName: SimpleIdentifier(name: 'cast' || 'toList')):
        return _term(target);
      case IndexExpression(:final target?):
        if (_term(target) case ListX(:final items) when items.isNotEmpty) return _oneOf(items);
      case PrefixedIdentifier(:final prefix, identifier: SimpleIdentifier(name: 'first' || 'last' || 'single')):
        if (_term(prefix) case ListX(:final items) when items.isNotEmpty) return _oneOf(items);
      case ConditionalExpression c:
        return _either(c.condition, _term(c.thenExpression), _term(c.elseExpression));
      case ListLiteral l:
        return ListX([for (final element in l.elements) _element(element)]);
      case MethodInvocation m when m.target == null || m.target is Identifier || m.target is TypeLiteral:
        return _call([?m.target, m.methodName].map((part) => part.toSource()).join('.'), m.argumentList);
      case InstanceCreationExpression c:
        return _call(c.constructorName.toSource(), c.argumentList);
      default:
        break;
    }
    return Lit(x.toSource(), k: false);
  }

  static final _copied = RegExp(r'^List(?:<.*>)?\.(?:from|of)$');

  X _call(String name, ArgumentList arguments) {
    final pos = <X>[], named = <String, X>{};
    for (final argument in arguments.arguments) {
      final value = _term(argument.argumentExpression);
      argument is NamedArgument ? named[argument.name.lexeme] = value : pos.add(value);
    }
    return _copied.hasMatch(name) && pos.isNotEmpty ? pos.first : Call(name, pos: pos, named: named, ctorConst: false);
  }

  X _element(CollectionElement x) => switch (x) {
    Expression e => _term(e),
    ForElement f => ForX.repeat(1, _element(f.body)),
    IfElement(:final elseElement?) && final i => _either(i.expression, _element(i.thenElement), _element(elseElement)),
    IfElement i => Cond(i.expression.toSource(), _element(i.thenElement)),
    SpreadElement s => _term(s.expression),
    _ => Lit(x.toSource(), k: false),
  };

  X _either(Expression test, X yes, X no) =>
      Call('?', pos: [Lit(test.toSource(), k: false), yes, no], ctorConst: false);

  X _oneOf(List<X> items) {
    if (items.length == 1) return items.single;
    final half = items.length ~/ 2;
    return Call(
      '?',
      pos: [Lit('at < $half', k: false), _oneOf(items.sublist(0, half)), _oneOf(items.sublist(half))],
      ctorConst: false,
    );
  }
}

/// What a widget is laid out in. [asked]: the box over it that asks its size,
/// or its intrinsic one, before laying it out; [zero]: its parent is a
/// `SizedBox` of no width or no height; [endless]: the box over it that took the
/// end off an axis; [under]: the box it is a child of, where that is sure.
final class _Space {
  const _Space(this.w, this.h, {this.asked, this.zero = false, this.endless, this.under});
  final _Room w, h;
  final String? asked, endless, under;
  final bool zero;

  _Space copy({_Room? w, _Room? h, String? endless}) =>
      _Space(w ?? this.w, h ?? this.h, asked: asked, endless: endless ?? this.endless, under: under);

  _Space within(String? under) => _Space(w, h, asked: asked, zero: zero, endless: endless, under: under);

  static const unknown = _Space(_Room.unknown, _Room.unknown);
}

/// The viewport widths of a case, in order: each from its first px to its
/// second, without end where that is null.
typedef _Widths = List<(num, num?)>;

_Widths _both(_Widths a, _Widths b) => [
  for (final (from, to) in a)
    for (final (lo, hi) in b)
      if ((from > lo ? from : lo, to == null ? hi : (hi == null || to < hi ? to : hi)) case (final l, final h)
          when h == null || l < h)
        (l, h),
];

/// The widths [test] is [value] at; null where it asks more than the width.
_Widths? _widthsOf(String test, bool value) {
  final t = stripOuterDartParens(test.trim());
  if (_widthTest.firstMatch(t) case final m?) {
    final at = num.parse(m[2]!);
    return (m[1] == '>=') == value ? [(at, null)] : [if (at > 0) (0, at)];
  }
  if (_notTest.firstMatch(t) case final m? when stripOuterDartParens(m[1]!) != m[1]) return _widthsOf(m[1]!, !value);
  for (final op in const ['||', '&&']) {
    final parts = splitDartTopLevelBinary(t, op);
    if (parts == null || parts.length < 2) continue;
    final each = [for (final p in parts) _widthsOf(p, value)];
    if (each.any((w) => w == null)) return null;
    if ((op == '&&') == value) return each.nonNulls.reduce(_both);
    // Either: what is left when neither is.
    var left = <(num, num?)>[(0, null)];
    for (final w in each.nonNulls) {
      left = _both(left, _except(w));
    }
    return _except(left);
  }
  return null;
}

/// Every width but [widths].
_Widths _except(_Widths widths) {
  final out = <(num, num?)>[];
  num? from = 0;
  for (final (lo, hi) in widths) {
    if (from != null && lo > from) out.add((from, lo));
    from = hi;
  }
  if (from != null) out.add((from, null));
  return out;
}

final _widthTest = RegExp(r'^(?:MediaQuery\.sizeOf\(context\)\.width|context\.w|width) (>=|<) (\d+(?:\.\d+)?(?:e[+-]?\d+)?)$');
final _notTest = RegExp(r'^!([\w.$]+|\(.*\))$');

/// Where a node is read: the widget it is in, what that widget was given and by
/// whom, and what is known there of the viewport's width and the flags.
final class _Env {
  const _Env({
    this.def,
    this.args = const {},
    this.caller,
    this.widths = const [(0, null)],
    this.facts = const {},
    this.round = const {},
    this.held,
  });
  final IrDef? def;
  final Map<String, X> args;
  final _Env? caller;
  final _Widths widths;
  final Map<String, bool> facts;

  /// The elements round this place that a flag says the pointer is on.
  final Set<String> round;
  final _Held? held;

  _Env _copy({_Widths? widths, Map<String, bool>? facts, Set<String>? round, _Env? caller, required _Held? held}) =>
      _Env(
        def: def,
        args: args,
        caller: caller ?? this.caller,
        widths: widths ?? this.widths,
        facts: facts ?? this.facts,
        round: round ?? this.round,
        held: held,
      );

  /// In the code of a builder that was given [child].
  _Env holding(X child) => _copy(held: _Held(child, held));

  /// In the element [notifier] tells the pointer is on.
  _Env inside(X? notifier) {
    final of = notifier is Lit ? pointed('${named(notifier.code)}.value') : null;
    return of == null ? this : _copy(round: {...round, of}, held: held);
  }

  static final _pointer = RegExp(r'^(?:_state\.)?_?(\w+)(?:Hovered|Pressed)\.value$');

  /// The element [flag] says the pointer is on.
  static String? pointed(String flag) => _pointer.firstMatch(flag)?.group(1);

  /// Whether [flag] may be up here: the pointer is on one element at a time, and
  /// on those round that one.
  bool mayBe(String flag) {
    final of = pointed(flag);
    if (of == null) return true;
    final on = [for (final f in facts.entries) if (f.value) ?pointed(f.key)];
    return on.every((o) => o == of || round.contains(o));
  }

  /// What the builder round here was given as its child, where [x] is that, and
  /// what is known of it here.
  (X, _Env)? given(X x) => switch (held) {
    final held? when _Held.names(x) => (held.child, _copy(held: held.outer)),
    _ => null,
  };

  /// At [these] widths alone; null where the viewport is never so wide here.
  _Env? at(_Widths these) {
    final both = _both(widths, these);
    if (both.isEmpty) return null;
    return _copy(widths: both, held: held);
  }

  /// Where what this widget was given is read: where it stands, at the widths
  /// and with the page's flags as they are known here.
  _Env get outside {
    final there = caller!.at(widths) ?? caller!;
    final flags = pageFlags(facts.keys);
    return flags.isEmpty ? there : there._copy(facts: {...there.facts, ...flags}, held: there.held);
  }

  /// Resume in this widget after choosing a branch of one argument. Subsequent
  /// arguments see the same caller facts, including its local flags. Only
  /// viewport widths and page flags are shared across the two scopes.
  _Env afterArgument(_Env at) {
    final flags = at.pageFlags(at.facts.keys);
    return _copy(caller: at, widths: at.widths, facts: flags.isEmpty ? facts : {...facts, ...flags}, held: held);
  }

  /// What is known here of the page's flags among [names].
  Map<String, bool> pageFlags(Iterable<String> names) => {
    for (final name in names)
      if (name.startsWith('_state.'))
        if (facts[name] case final known?) name: known,
  };

  /// [code] with the page's flags by the name the page has for them.
  static String named(String code) => code.contains('StateScope.of(') ? code.replaceAll(_scope, '_state.') : code;
  static final _scope = RegExp(r'\b\w+StateScope\.of\(context\)\.');

  /// Where [test] is [value]; null where it never is.
  _Env? when(String test, bool value) {
    final t = stripOuterDartParens(named(test.trim()));
    if (t == 'true' || t == 'false') return (t == 'true') == value ? this : null;
    if (_widthsOf(t, value) case final these?) return at(these);
    if (_notTest.firstMatch(t) case final m? when isSimpleDartBoolAtom(m[1]!) || stripOuterDartParens(m[1]!) != m[1]) {
      return when(m[1]!, !value);
    }
    for (final op in const ['||', '&&']) {
      final parts = splitDartTopLevelBinary(t, op);
      if (parts == null || parts.length < 2) continue;
      if ((op == '&&') == value) {
        _Env? e = this;
        for (final p in parts) {
          e = e?.when(p, value);
        }
        return e;
      }
      // One of them is, which none may be of those that are known.
      final open = [for (final p in parts) if (when(p, value) != null) p];
      if (open.length < 2) return open.isEmpty ? null : when(open.single, value);
      break;
    }
    if (facts[t] case final known?) return known == value ? this : null;
    if (value && !mayBe(t)) return null;
    if (args[t] case final arg?) {
      final outer = outside;
      final at = outer.when(outer.text(arg), value);
      if (at == null) return null;
      final here = afterArgument(at);
      return here._copy(facts: {...here.facts, t: value}, held: held);
    }
    return _copy(facts: {...facts, t: value}, held: held);
  }

  X read(X x) => def?.subst[x] ?? x;
  String text(X x) => x.render(def?.context ?? RenderContext.empty);
}

/// The child a builder is given, by its name in the builder's code.
final class _Held {
  const _Held(this.child, this.outer);
  final X child;
  final _Held? outer;

  static bool names(X x) => switch (x) {
    Param p => p.name == 'child',
    Lit l => l.code == 'child' || l.code == 'child!',
    _ => false,
  };
}

final class _Constraints {
  _Constraints(this.defs, this.proxies, {required this.referenceOnly});
  final Map<String, IrDef> defs;
  final Set<String> proxies;
  final bool referenceOnly;
  final out = <IrViolation>[];
  final _told = <String>{};
  final _walked = <Object>{};
  var _steps = 0;

  /// A page of some 5000 elements takes a few hundred thousand.
  static const _most = 20000000;

  List<IrViolation> check(X tree) {
    _walk(tree, const _Space(_Room.bounded, _Room.bounded), const _Env());
    if (_steps > _most) {
      out.add(const IrViolation('I7', 'the screen', 'too many cases to follow: its constraints were not all read'));
    }
    return out;
  }

  void _tell(_Env e, String message, X at) {
    final where = e.def?.name ?? 'the screen';
    if (_told.add('$where $message')) out.add(IrViolation('I7', where, message, code: _short(e.text(at))));
  }

  void _walk(X? node, _Space s, _Env e) {
    if (node == null || ++_steps > _most) return;
    final x = e.read(node);
    if (e.given(x) case (final child, final at)) return _walk(child, s, at);
    switch (x) {
      case Param p:
        if (e.args[p.name] case final arg?) _walk(arg, s, e.outside);
      case Ref r:
        _walk(r.call ?? r.body, s, e);
      case Named n:
        _walk(n.inner, s, e);
      case Pick p:
        _runs(p, e, (v, at) => _walk(v, s, at));
      case Cond c:
        if (e.when(c.test, true) case final at?) _walk(c.item, s, at);
      case Call c when c.name == '?' && c.pos.length == 3:
        _arms(c, e, (v, at) => _walk(v, s, at));
      case Call c:
        _call(c, s, e);
      case Lit _ || Tok _ || Tap _:
        break;
      default:
        x.forEachChild((c) => _walk(c, s, e));
    }
  }

  void _runs(Pick p, _Env e, void Function(X, _Env) f) {
    for (final (i, (from, v)) in p.runs.indexed) {
      if (e.at([(from, i + 1 < p.runs.length ? p.runs[i + 1].$1 : null)]) case final at?) f(v, at);
    }
  }

  /// A flag can itself be selected by breakpoint or supplied by the caller.
  /// Keep the facts that selected it when visiting the corresponding arm.
  void _arms(Call choice, _Env e, void Function(X, _Env) f) {
    final flag = choice.pos.first;
    for (final (value, branch) in _cases(flag, e)) {
      if (value == 'true' || value == 'false') {
        f(choice.pos[value == 'true' ? 1 : 2], branch);
        continue;
      }
      final test = branch.text(flag);
      if (branch.when(test, true) case final at?) f(choice.pos[1], at);
      if (branch.when(test, false) case final at?) f(choice.pos[2], at);
    }
  }

  /// The code [x] is in each case it is written for; null where it is not a
  /// plain value.
  List<(String?, _Env)> _cases(X node, _Env e) {
    final x = e.read(node);
    switch (x) {
      case Lit l:
        return [(l.code, e)];
      case Param p when e.args[p.name] != null:
        final caller = e.outside;
        return [
          for (final (code, at) in _cases(e.args[p.name]!, caller))
            (code, identical(at, caller) ? e : e.afterArgument(at)),
        ];
      case Tok t:
        return _cases(t.value, e);
      case Named n:
        return _cases(n.inner, e);
      case Pick p:
        final all = <(String?, _Env)>[];
        _runs(p, e, (v, at) => all.addAll(_cases(v, at)));
        return all;
      case Call c when c.name == '?' && c.pos.length == 3:
        final all = <(String?, _Env)>[];
        _arms(c, e, (v, at) => all.addAll(_cases(v, at)));
        return all;
      default:
        return [(null, e)];
    }
  }

  /// The room inside a box whose extent along an axis is stated as [v], in
  /// [room]: (the room, whether it is none at all, where).
  List<(_Room, bool, _Env)> _extent(X? v, _Room room, _Env e) {
    if (v == null) return [(room, false, e)];
    if (room == _Room.bounded) return [(room, _zero(v), e)];
    return _merged(e, [
      for (final (code, at) in _cases(v, e))
        switch (code) {
          null => (_Room.unknown, false, at),
          'null' || 'double.infinity' => (room, false, at),
          final c => (_Room.bounded, c == '0' || c == '0.0', at),
        },
    ]);
  }

  /// [cases] of a box at [e], as one where they are all alike.
  static List<(_Room, bool, _Env)> _merged(_Env e, List<(_Room, bool, _Env)> cases) =>
      cases.length > 1 && cases.every((c) => c.$1 == cases.first.$1 && c.$2 == cases.first.$2)
      ? [(cases.first.$1, cases.first.$2, e)]
      : cases;

  static bool _zero(X v) => v is Lit && (v.code == '0' || v.code == '0.0');

  void _sized(X? w, X? h, _Space s, _Env e, void Function(_Space, _Env) f) {
    for (final (rh, zh, eh) in _extent(h, s.h, e)) {
      for (final (rw, zw, at) in _extent(w, s.w, eh)) {
        // A stated height answers an intrinsic one before the child is asked.
        final asked = s.asked == 'IntrinsicHeight' && h != null && rh == _Room.bounded ? null : s.asked;
        f(_Space(rw, rh, asked: asked, zero: zh || zw, endless: s.endless), at);
      }
    }
  }

  /// Widgets that lay their child out in the room they are given.
  static const _hands = {
    'Align',
    'AnimatedAlign',
    'AnimatedBuilder',
    'AnimatedDefaultTextStyle',
    'AnimatedOpacity',
    'AnimatedPadding',
    'AnimatedRotation',
    'AnimatedScale',
    'AnimatedSlide',
    'BackdropFilter',
    'Builder',
    'Center',
    'ClipOval',
    'ClipPath',
    'ClipRRect',
    'ClipRSuperellipse',
    'ClipRect',
    'ColorFiltered',
    'CssBackdropFilter',
    'CustomPaint',
    'DecoratedBox',
    'DefaultTextStyle',
    'Directionality',
    'ExcludeSemantics',
    'FaceMetrics',
    'Focus',
    'FractionalTranslation',
    'GestureDetector',
    'IgnorePointer',
    'ImageFiltered',
    'IndexedStack',
    'KeyedSubtree',
    'ListenableBuilder',
    'MediaQuery',
    'MergeSemantics',
    'MouseRegion',
    'Offstage',
    'Opacity',
    'Padding',
    'PhysicalModel',
    'RepaintBoundary',
    'SafeArea',
    'ScrollBox',
    'Semantics',
    'ShaderMask',
    'Stack',
    'StateOwner',
    'StateToggle',
    'TrackCell',
    'FlexCell',
    'TableRow',
    'TableCell',
    'Transform',
    'TweenAnimationBuilder',
    'ValueListenableBuilder',
    'Visibility',
    '_FocusState',
    '_FocusWithin',
    '_Interact',
    '_LocalHoverRegion',
  };

  /// Widgets that make no render box of their own: what is in one has its place
  /// in the box round it.
  static const _passes = {
    'AnimatedBuilder',
    'AnimatedDefaultTextStyle',
    'Builder',
    'DefaultTextStyle',
    'Directionality',
    'KeyedSubtree',
    'ListenableBuilder',
    'MediaQuery',
    'TweenAnimationBuilder',
    'ValueListenableBuilder',
  };

  /// Widgets that surely make one, or that give their child's place themselves.
  static const _boxes = {
    ..._flexible,
    'Align',
    'AnimatedAlign',
    'AnimatedContainer',
    'AnimatedOpacity',
    'AnimatedPadding',
    'AnimatedPositioned',
    'AspectRatio',
    'BackdropFilter',
    'Center',
    'ClipOval',
    'ClipPath',
    'ClipRRect',
    'ClipRSuperellipse',
    'ClipRect',
    'ColorFiltered',
    'ConstrainedBox',
    'Container',
    'CustomPaint',
    'DecoratedBox',
    'FittedBox',
    'FlexCell',
    'FlexLine',
    'FractionalTranslation',
    'FractionallySizedBox',
    'GestureDetector',
    'IgnorePointer',
    'ImageFiltered',
    'IntrinsicHeight',
    'IntrinsicWidth',
    'LayoutBuilder',
    'LimitedBox',
    'MergeSemantics',
    'MouseRegion',
    'Offstage',
    'Opacity',
    'OverflowBox',
    'Padding',
    'PhysicalModel',
    'Positioned',
    'Positioned.fill',
    'RepaintBoundary',
    'ScrollBox',
    'Semantics',
    'ShaderMask',
    'SingleChildScrollView',
    'SizedBox',
    'SizedBox.expand',
    'Spill',
    'Stack',
    'Table',
    'TableBox',
    'TrackCell',
    'Tracks',
    'Transform',
    'Transform.rotate',
    'Transform.scale',
    'Transform.translate',
    'UnconstrainedBox',
    'Wrap',
  };

  /// Widgets that tell their place to the box they are in, and which take it.
  static const _places = {
    'Expanded': _lines,
    'Flexible': _lines,
    'Spacer': _lines,
    'Positioned': _stacks,
    'Positioned.fill': _stacks,
    'Positioned.directional': _stacks,
    'Positioned.fromRect': _stacks,
    'PositionedDirectional': _stacks,
    'AnimatedPositioned': _stacks,
    'FlexCell': {'FlexLine'},
    'TrackCell': {'Tracks'},
  };
  static const _lines = {'Flex', 'Row', 'Column'}, _stacks = {'Stack', 'IndexedStack'};

  void _call(Call c, _Space s, _Env e) {
    if (c.name.startsWith('(')) return _literal(c, s, e);
    final angle = c.name.indexOf('<');
    final name = angle > 0 ? c.name.substring(0, angle) : c.name;
    final dot = name.indexOf('.');
    final type = dot > 0 ? name.substring(0, dot) : name;
    final passes = _passes.contains(name) || (name == 'Container' && c.named.keys.every((k) => k == 'child' || k == 'key'));
    final under = passes ? s.under : (_boxes.contains(name) ? name : null);
    if (_places[name] case final own? when s.under != null && !own.contains(s.under)) {
      _tell(e, '$name in ${s.under}, which is no ${own.first}', c);
    }
    void inside(_Space room, [_Env? at]) {
      final to = room.within(under), here = (at ?? e).inside(c.named['notifier']);
      c.forEachChild((x) => _walk(x, to, here));
    }

    final plain = s.zero ? s.copy() : s;
    switch (name) {
      case _ when defs[name] != null:
        _def(defs[name]!, c, s, e);
      case 'AnimatedBuilder' || 'ListenableBuilder' || 'TweenAnimationBuilder' || 'ValueListenableBuilder'
          when c.named['child'] != null && _takesChild(c.named['builder']):
        // Its child stands where its builder puts it.
        _walk((c.named['builder']! as Fn).body, plain.within(under), e.holding(c.named['child']!));
      case 'Column' || 'Row' || 'Flex':
        _flex(c, plain, e);
      case 'SizedBox' || 'Container' || 'AnimatedContainer':
        _stated(c, c, const ['width'], const ['height'], s, e);
        _insets(c, e);
        _sized(c.named['width'], c.named['height'], s, e, (room, at) {
          _constrained(c.named['constraints'], room, at, inside);
        });
      case 'ConstrainedBox':
        _constrained(c.named['constraints'], plain, e, inside);
      case 'BoxConstraints':
        // Check the value where it is reached, including a whole set of
        // constraints selected by a flag, a breakpoint or a widget argument.
        _limits(c, e, 'minWidth', 'maxWidth');
        _limits(c, e, 'minHeight', 'maxHeight');
        inside(_Space.unknown);
      case 'LimitedBox':
        inside(
          plain.copy(
            w: s.w == _Room.unbounded && c.named['maxWidth'] != null ? _Room.bounded : null,
            h: s.h == _Room.unbounded && c.named['maxHeight'] != null ? _Room.bounded : null,
          ),
        );
      case 'AspectRatio' || 'SizedBox.shrink' || 'SizedBox.square' || 'SizedBox.fromSize':
        if (name == 'AspectRatio' && s.w == _Room.unbounded && s.h == _Room.unbounded) {
          _tell(e, 'an AspectRatio of two axes without end, in ${s.endless}', c);
        }
        inside(_Space(_Room.bounded, _Room.bounded, asked: s.asked));
      case 'SizedBox.expand':
        if (s.w == _Room.unbounded || s.h == _Room.unbounded) {
          _tell(e, 'a SizedBox.expand as large as an axis without end, in ${s.endless}', c);
        }
        inside(plain);
      case 'SingleChildScrollView' || 'ListView':
        for (final (way, at) in _directions(c.named['scrollDirection'], _Along.column, e)) {
          inside(
            plain.copy(
              w: switch (way) {
                _Along.row => _Room.unbounded,
                null => _Room.unknown,
                _ => null,
              },
              h: switch (way) {
                _Along.column => _Room.unbounded,
                null => _Room.unknown,
                _ => null,
              },
              endless: name,
            ),
            at,
          );
        }
      case 'Spill':
        // css_box's: no end along its axis, or along both, whatever room it has.
        for (final (way, at) in c.named['axis'] == null ? [(null, e)] : _directions(c.named['axis'], _Along.row, e)) {
          inside(
            plain.copy(
              w: way == _Along.column ? null : _Room.unbounded,
              h: way == _Along.row ? null : _Room.unbounded,
              endless: name,
            ),
            at,
          );
        }
      case 'OverflowBox':
        _overflow(c, s, e);
      case 'UnconstrainedBox' || 'FittedBox':
        final kept = c.named['constrainedAxis'];
        inside(
          kept == null
              ? _Space(_Room.unbounded, _Room.unbounded, asked: s.asked, endless: name)
              : _Space(_Room.unknown, _Room.unknown, asked: s.asked),
        );
      case 'Positioned' || 'AnimatedPositioned' || 'Positioned.directional' || 'PositionedDirectional':
        // What a stack places it asks nothing before.
        final directional = name == 'Positioned.directional' || name == 'PositionedDirectional';
        inside(
          _Space(
            _between(c, e, directional ? 'start' : 'left', directional ? 'end' : 'right', 'width'),
            _between(c, e, 'top', 'bottom', 'height'),
            endless: name,
          ),
        );
      case 'Positioned.fill' || 'Positioned.fromRect':
        inside(const _Space(_Room.bounded, _Room.bounded));
      case 'IntrinsicHeight':
        inside(_Space(s.w, _Room.bounded, asked: name, endless: s.endless));
      case 'IntrinsicWidth':
        inside(_Space(_Room.bounded, s.h, asked: name, endless: s.endless));
      case 'Tracks':
        // A row as tall as what stands in it is measured first, without end.
        inside(_Space(_Room.unknown, _statedRows(c) ? _Room.bounded : _Room.unbounded, asked: name, endless: name));
      case 'FlexLine':
        inside(
          _Space(
            _Room.unknown,
            s.h == _Room.unbounded ? _Room.unbounded : _Room.unknown,
            asked: name,
            endless: s.endless,
          ),
        );
      case 'Table':
        final asksIntrinsic = _tableAsksIntrinsic(c);
        inside(_Space(_Room.bounded, _Room.unbounded, asked: asksIntrinsic ? name : s.asked, endless: name));
      case 'TableCell':
        final asksIntrinsic = _xMentionsToken(c.named['verticalAlignment'], 'intrinsicHeight');
        inside(asksIntrinsic ? _Space(plain.w, plain.h, asked: name, zero: plain.zero, endless: plain.endless) : plain);
      case 'LayoutBuilder':
        if (s.asked case final by?) {
          _tell(e, 'a LayoutBuilder in $by, which asks its size before it is laid out', c);
        }
        inside(plain);
      default:
        if (name == 'Padding' || name == 'AnimatedPadding') _insets(c, e);
        inside(_hands.contains(type) || proxies.contains(type) ? plain : _Space.unknown);
    }
  }

  final _literals = <String, FunctionExpression?>{};

  /// A function that is called where it is written: each widget it may return
  /// stands in its place, and what it is given may be anywhere else too.
  void _literal(Call c, _Space s, _Env e) {
    if (_literals.putIfAbsent(c.name, () => _functionOf(c.name)) case final function?) {
      for (final x in _Built(function, c.pos).returned) {
        _walk(x, s, e);
      }
    }
    c.forEachChild((x) => _walk(x, _Space.unknown, e));
  }

  static FunctionExpression? _functionOf(String code) {
    final unit = parseString(content: 'final f = $code;', throwIfDiagnostics: false).unit;
    var made = switch (unit.declarations.firstOrNull) {
      TopLevelVariableDeclaration(:final variables) => variables.variables.single.initializer,
      _ => null,
    };
    while (made is ParenthesizedExpression) {
      made = made.expression;
    }
    return made is FunctionExpression ? made : null;
  }

  static bool _takesChild(X? builder) => builder is Fn && builder.params.split(',').last.trim() == 'child';

  /// What [box] or its [limits] state of [widths] and [heights]: one that is to
  /// fill an axis needs an end there, and none is below 0.
  void _stated(Call box, Call limits, List<String> widths, List<String> heights, _Space s, _Env e) {
    for (final (names, room) in [(widths, s.w), (heights, s.h)]) {
      for (final name in names) {
        final v = limits.named[name];
        if (v == null) continue;
        for (final (code, at) in _cases(v, e)) {
          if (code == 'double.infinity' && room == _Room.unbounded) {
            _tell(at, '${box.name} of $name $code, which has no end in ${s.endless}', box);
          } else if (code != null && (num.tryParse(code) ?? 0) < 0) {
            _tell(at, '${box.name} of $name $code', box);
          }
        }
      }
    }
  }

  static final _below = RegExp(r'[(,:]\s*-(?:\d*\.)?\d');

  /// Whether the padding or the margin of [c] is below 0, which Flutter has none of.
  void _insets(Call c, _Env e) {
    for (final name in const ['padding', 'margin']) {
      if (c.named[name] case final v? when _below.hasMatch(e.text(v))) {
        _tell(e, '${c.name} of a $name below 0: ${_short(e.text(v))}', c);
      }
    }
  }

  void _def(IrDef d, Call c, _Space s, _Env e) {
    final args = c.named.isEmpty ? const <String, X>{} : c.named;
    final facts = _known(d, args, e);
    final round = _round(d, e);
    final flags = [for (final f in facts.entries) '${f.key}:${f.value}', ...round].join(' ');
    final under = s.under != null && _isOf(_places.keys, d.body, 0) ? s.under : null;
    // Scalar arguments, including null, can change the validity of a layout.
    // A forwarded argument also depends on which caller supplied it.
    final key = (d, s.w, s.h, s.asked, s.zero, under, '${e.widths}', flags, args.isEmpty ? null : (c, e));
    if (!_walked.add(key)) return;
    if (args.isNotEmpty) {
      for (_Env? parent = e; parent != null; parent = parent.caller) {
        if (identical(parent.args, args)) return; // Recursive use of this call site.
      }
    }
    _walk(d.body, s, _Env(def: d, args: args, caller: e, widths: e.widths, facts: facts, round: round));
  }

  static bool _xMentionsToken(X? root, String token) {
    if (root == null) return false;
    final seen = Set<X>.identity();
    bool walk(X x) {
      if (!seen.add(x)) return false;
      if (x is Lit && x.code.contains(token)) return true;
      if (x is Call && x.name.contains(token)) return true;
      var found = false;
      x.forEachChild((child) {
        if (!found && walk(child)) found = true;
      });
      return found;
    }

    return walk(root);
  }

  static bool _tableAsksIntrinsic(Call c) =>
      _xMentionsToken(c.named['defaultVerticalAlignment'], 'intrinsicHeight') ||
      _xMentionsToken(c.named['defaultColumnWidth'], 'IntrinsicColumnWidth') ||
      _xMentionsToken(c.named['columnWidths'], 'IntrinsicColumnWidth');

  /// The code [x] is wherever it is read, if it is a plain value.
  String? _plain(X x, _Env e) => switch (e.read(x)) {
    Lit l => '${e.facts[_Env.named(l.code)] ?? l.code}',
    Param p when e.facts[p.name] != null => '${e.facts[p.name]}',
    Param p when e.args[p.name] != null => _plain(e.args[p.name]!, e.caller!),
    _ => null,
  };

  /// What is known in [d], given [args] by [e]: the parameters that are plain
  /// `true` or `false`, and those of the page's flags it reads.
  Map<String, bool> _known(IrDef d, Map<String, X> args, _Env e) => {
    if (e.facts.isNotEmpty) ...{
      for (final name in _reads(d))
        if (!e.mayBe(name)) name: false,
      ...e.pageFlags(_reads(d)),
    },
    for (final MapEntry(key: name, value: arg) in args.entries)
      if (_plain(arg, e) case final code? when code == 'true' || code == 'false') name: code == 'true',
  };

  /// The elements round [e] whose flags [d] reads.
  Set<String> _round(IrDef d, _Env e) => e.round.isEmpty
      ? const {}
      : {
          for (final name in _reads(d))
            if (_Env.pointed(name) case final of? when e.round.contains(of)) of,
        };

  final _read = Map<IrDef, Set<String>>.identity();
  static final _pageFlag = RegExp(r'\b_state\.\w+\.value\b'), _made = RegExp(r'\b_?[A-Z]\w*(?=\()');

  /// The page's flags [d] is written by, or a widget in it.
  Set<String> _reads(IrDef d) {
    if (_read[d] case final known?) return known;
    final out = _read[d] = {};
    final code = _Env.named(d.body.render(d.context));
    out.addAll([for (final m in _pageFlag.allMatches(code)) m[0]!]);
    for (final name in {for (final m in _made.allMatches(code)) m[0]!}) {
      if (defs[name] case final inner?) out.addAll(_reads(inner));
    }
    return out;
  }

  _Room _between(Call box, _Env e, String from, String to, String size) {
    final start = box.named[from], end = box.named[to], extent = box.named[size];
    if (start != null && end != null && extent != null) {
      // Follow all three values on the same path. A null case or an
      // unresolved expression cannot prove that the axis is over-specified.
      final lengths = [start, end, extent];
      bool allPresent(int i, _Env at) =>
          i == lengths.length ||
          _cases(lengths[i], at).any((entry) {
            final (code, branch) = entry;
            return code != null && stripOuterDartParens(code.trim()) != 'null' && allPresent(i + 1, branch);
          });
      if (allPresent(0, e)) _tell(e, '${box.name} specifies all of $from, $to, $size on one axis', box);
    }
    bool sure(X? x) => x is Lit && x.code != 'null';
    if (sure(extent) || (sure(start) && sure(end))) return _Room.bounded;
    if (extent == null && (start == null || end == null)) return _Room.unbounded;
    return _Room.unknown;
  }

  static bool _statedRows(Call tracks) {
    bool stated(X? rows) =>
        rows is ListX &&
        rows.items.isNotEmpty &&
        rows.items.every((r) => r is Call && (r.name == 'TrackSize.fixed' || r.name == '.fixed'));
    return stated(tracks.named['rows']) && stated(tracks.named['autoRows']);
  }

  /// The space a widget gives its child after applying its constraints.
  void _constrained(X? constraints, _Space s, _Env e, void Function(_Space, _Env) f) {
    if (constraints == null) return f(s, e);
    final x = e.read(constraints);
    if (x is! Call) return f(s.copy(w: _soft(s.w), h: _soft(s.h)), e);
    switch (x.name) {
      case 'BoxConstraints':
        _stated(x, x, const ['minWidth'], const ['minHeight'], s, e);
        _sized(x.named['maxWidth'], x.named['maxHeight'], s, e, (room, at) => f(room.copy(), at));
      case 'BoxConstraints.tightFor':
        _stated(x, x, const ['width'], const ['height'], s, e);
        _sized(x.named['width'], x.named['height'], s, e, (room, at) => f(room.copy(), at));
      case 'BoxConstraints.expand':
        f(s, e);
      default:
        f(s.copy(w: _soft(s.w), h: _soft(s.h)), e);
    }
  }

  /// Compare concrete limits on the same reachable branch, even if the
  /// enclosing widget already gives the child a finite extent.
  void _limits(Call box, _Env e, String min, String max) {
    final lo = box.named[min], hi = box.named[max];
    if (lo == null || hi == null) return;
    num? value(String? code) => switch (code) {
      null => null,
      'double.infinity' => double.infinity,
      _ => num.tryParse(stripOuterDartParens(code.trim())),
    };
    for (final (lower, at) in _cases(lo, e)) {
      final a = value(lower);
      if (a == null) continue;
      for (final (upper, branch) in _cases(hi, at)) {
        final b = value(upper);
        if (b != null && a > b) {
          _tell(branch, '${box.name} has $min $lower greater than $max $upper', box);
          return;
        }
      }
    }
  }

  static _Room _soft(_Room r) => r == _Room.bounded ? r : _Room.unknown;

  void _overflow(Call c, _Space s, _Env e) {
    final fit = c.named['fit'];
    if (!referenceOnly && !(fit is Lit && fit.code.endsWith('deferToChild'))) {
      final endless = s.w == _Room.unbounded || s.h == _Room.unbounded;
      if (endless || (s.zero && (s.w != _Room.bounded || s.h != _Room.bounded))) {
        _tell(
          e,
          endless
              ? 'an OverflowBox as large as an axis without end: it needs fit: .deferToChild'
              : 'an OverflowBox in a box of no size, along an axis that may have no end: it needs fit: .deferToChild',
          c,
        );
      }
    }
    for (final (w, h, at) in [
      for (final (h, _, eh) in _open(c.named['maxHeight'], s.h, e))
        for (final (w, _, at) in _open(c.named['maxWidth'], s.w, eh)) (w, h, at),
    ]) {
      final endless = c.named['maxWidth'] == null && c.named['maxHeight'] == null ? s.endless : 'OverflowBox';
      _walk(c.named['child'], _Space(w, h, asked: s.asked, endless: endless, under: 'OverflowBox'), at);
    }
  }

  /// [_extent] where infinity is an extent of its own, not the parent's.
  List<(_Room, bool, _Env)> _open(X? v, _Room room, _Env e) => v == null
      ? [(room, false, e)]
      : _merged(e, [
          for (final (code, at) in _cases(v, e))
            switch (code) {
              null => (_Room.unknown, false, at),
              'null' => (room, false, at),
              'double.infinity' => (_Room.unbounded, false, at),
              _ => (_Room.bounded, false, at),
            },
        ]);

  List<(_Along?, _Env)> _directions(X? direction, _Along by, _Env e) => direction == null
      ? [(by, e)]
      : [
          for (final (code, at) in _cases(direction, e))
            switch (code) {
              'Axis.horizontal' || '.horizontal' => (_Along.row, at),
              'Axis.vertical' || '.vertical' => (_Along.column, at),
              _ => (null, at),
            },
        ];

  void _flex(Call c, _Space s, _Env e) {
    final ways = switch (c.name) {
      'Row' => [(_Along.row, e)],
      'Column' => [(_Along.column, e)],
      _ => _directions(c.named['direction'], _Along.row, e),
    };
    for (final (way, at) in ways) {
      final along = switch (way) {
        _Along.row => s.w,
        _Along.column => s.h,
        null => _Room.unknown,
      };
      _Space item(_Room main, [String? under]) => switch (way) {
        _Along.row => s.copy(w: main, endless: main == _Room.unbounded && along != main ? c.name : null),
        _Along.column => s.copy(h: main, endless: main == _Room.unbounded && along != main ? c.name : null),
        null => s.copy(w: _Room.unknown, h: _Room.unknown),
      }.within(under ?? c.name);
      if (way != null && (way == _Along.row ? s.h : s.w) == _Room.unbounded) {
        for (final (code, at) in c.named['crossAxisAlignment'] == null ? const <(String?, _Env)>[] : _cases(c.named['crossAxisAlignment']!, at)) {
          if (!(code?.endsWith('.stretch') ?? false)) continue;
          final axis = way == _Along.row ? 'height' : 'width';
          _tell(at, 'a ${c.name} stretched along a $axis without end, in ${s.endless}', c);
        }
      }
      _items(c.named['children'], at, (x, at) {
        if (x is! Call || !_flexible.contains(x.name)) {
          return _walk(x, item(way == null ? _Room.unknown : _Room.unbounded), at);
        }
        final flex = x.named['flex'];
        for (final (code, at) in flex == null ? [('1', at)] : _cases(flex, at)) {
          final n = code == null ? null : num.tryParse(code);
          if (n != null && n > 0 && along == _Room.unbounded && !(way == _Along.row && _asItIs(c, x, at))) {
            final axis = way == _Along.row ? 'width' : 'height';
            _tell(at, '${x.name} of flex $code in a ${c.name} whose $axis has no end, in ${s.endless}', c);
          }
          _walk(
            x.named['child'],
            item(
              n == null
                  ? _Room.unknown
                  : n == 0
                  ? _Room.unbounded
                  : along,
              x.name,
            ),
            at,
          );
        }
      });
    }
  }

  /// Whether Flutter lays [item] of [line] out as an item that does not flex
  /// where the line has no end, and does not throw: a loose one of a line as
  /// long as its items. Up a page that is no way to write it all the same.
  bool _asItIs(Call line, Call item, _Env e) {
    final size = line.named['mainAxisSize'];
    return item.name == 'Flexible' &&
        item.named['fit'] == null &&
        size != null &&
        _cases(size, e).every((c) => c.$1 != null && c.$1!.endsWith('.min'));
  }

  static const _flexible = {'Expanded', 'Flexible', 'Spacer'};

  /// The items a line's [children] are, each where it stands.
  void _items(X? children, _Env e, void Function(X, _Env) f) {
    if (children == null || ++_steps > _most) return;
    final x = e.read(children);
    switch (x) {
      case ListX l:
        for (final i in l.items) {
          _items(i, e, f);
        }
      case ForX l:
        _items(l.body, e, f);
      case Cond c:
        if (e.when(c.test, true) case final at?) _items(c.item, at, f);
      case Pick p:
        _runs(p, e, (v, at) => _items(v, at, f));
      case Ref r:
        _items(r.call ?? r.body, e, f);
      case Named n:
        _items(n.inner, e, f);
      case Param p when e.args[p.name] != null:
        _items(e.args[p.name], e.outside, f);
      case Call c when c.name == '?' && c.pos.length == 3:
        _arms(c, e, (v, at) => _items(v, at, f));
      case Call c when defs[c.name] != null && _isOf(_flexible, defs[c.name]!.body, 0):
        final d = defs[c.name]!;
        final facts = _known(d, c.named, e);
        _items(d.body, _Env(def: d, args: c.named, caller: e, widths: e.widths, facts: facts, round: _round(d, e)), f);
      default:
        f(x, e);
    }
  }

  /// Whether a widget whose body is [x] is one of [names].
  bool _isOf(Iterable<String> names, X x, int depth) => switch (x) {
    _ when depth > 50 => false,
    Ref r => _isOf(names, r.call ?? r.body, depth + 1),
    Named n => _isOf(names, n.inner, depth + 1),
    Pick p => p.runs.any((r) => _isOf(names, r.$2, depth + 1)),
    Call c when c.name == '?' && c.pos.length == 3 =>
      _isOf(names, c.pos[1], depth + 1) || _isOf(names, c.pos[2], depth + 1),
    Call c => names.contains(c.name) || (defs[c.name] != null && _isOf(names, defs[c.name]!.body, depth + 1)),
    _ => false,
  };
}

// ------------------------------------------------------------- what is written

/// What the Dart in [sources], one package's files by path, breaks of I2 to I6,
/// I8 and I9. A file that is `part of` another is read with it. The runtime files,
/// which are written as they stand, are read for what they declare alone.
List<IrViolation> verifyLibraries(Map<String, String> sources) {
  final out = <IrViolation>[];
  final libraries = <String, _Library>{};
  final parts = <String, List<_Unit>>{};
  String beside(String from, String uri) {
    final at = Uri(path: '/$from').resolve(uri).path;
    return at.substring(1);
  }

  for (final MapEntry(key: path, value: code) in sources.entries) {
    final parsed = parseString(content: code, throwIfDiagnostics: false);
    if (parsed.errors.isNotEmpty) {
      out.add(IrViolation('I2', path, 'does not parse: ${parsed.errors.first.message}'));
      continue;
    }
    final unit = _Unit(path, code, parsed.unit);
    final of = parsed.unit.directives.whereType<PartOfDirective>().firstOrNull?.uri?.stringValue;
    if (of == null) {
      libraries[path] = _Library(path, unit);
    } else {
      parts.putIfAbsent(beside(path, of), () => []).add(unit);
    }
  }
  for (final e in parts.entries) {
    libraries[e.key]?.units.addAll(e.value);
  }
  for (final l in libraries.values) {
    l.declare();
  }
  const runtime = {
    'css_states.dart',
    'form_controls.dart',
    'html_request.dart',
    'navigation.dart',
    'placeholders.dart',
  };
  final statesFile = sources.keys.where((p) => p.split('/').last == 'css_states.dart').firstOrNull;
  var statesRead = false;
  for (final l in libraries.values) {
    if (l.path == statesFile) continue;
    var imports = false;
    for (final d in l.units.first.unit.directives.whereType<NamespaceDirective>()) {
      final uri = d.uri.stringValue;
      if (uri == null) continue;
      if (uri.contains(':')) {
        // External package members belong to the Dart analyzer. Its prefix
        // is nevertheless a real declaration in this library and its parts.
        if (d is ImportDirective && d.prefix != null) l.names.add(d.prefix!.name);
        continue;
      }
      final path = beside(l.path, uri);
      if (!sources.containsKey(path)) {
        out.add(
          IrViolation('I4', l.path, '${d is ExportDirective ? 'exports' : 'imports'} $uri, which is not written'),
        );
      }
      if (uri.split('/').last == 'css_states.dart') imports = true;
      if (libraries[path] case final to?) {
        if (d is ExportDirective) {
          l.exports.add((to, d.combinators));
        } else if (d is ImportDirective && d.prefix != null) {
          l.prefixes[d.prefix!.name] = to;
        } else {
          l.imported.add(to);
        }
      }
    }
    final reads = l.units.any((u) => readsCssStates(u.body, library: true));
    if (imports != reads) {
      out.add(
        IrViolation(
          'I4',
          l.path,
          imports ? 'imports css_states.dart and reads nothing of it' : 'reads css_states.dart and does not import it',
        ),
      );
    }
    statesRead = statesRead || imports;
  }
  if (statesFile != null && !statesRead) {
    out.add(IrViolation('I4', statesFile, 'is written and nothing imports it'));
  }
  for (final l in libraries.values) {
    l.isRuntime = runtime.contains(l.path.split('/').last);
  }
  for (final l in libraries.values) {
    if (!l.isRuntime) l.check(out);
  }
  return out;
}

/// What a class's constructor without a name takes: every named parameter, those
/// it requires, and the fields it sets.
typedef _Takes = ({Set<String> named, Set<String> required, Set<String> fields});

final class _Unit {
  _Unit(this.path, this.code, this.unit);
  final String path, code;
  final CompilationUnit unit;

  /// The code after the directives.
  String get body => unit.directives.isEmpty ? code : code.substring(unit.directives.last.end);

  String at(int offset) {
    final from = code.lastIndexOf('\n', offset) + 1, to = code.indexOf('\n', offset);
    // A line may be a whole build: what stands round the offset.
    final start = offset - from > 60 ? offset - 60 : from;
    return _short(code.substring(start, to < 0 ? code.length : to));
  }
}

/// A class of a library: its instance fields, by name, and their types.
typedef _Fields = Map<String, String>;

final class _Library {
  _Library(this.path, _Unit entry) : units = [entry];
  final String path;
  final List<_Unit> units;
  final Map<String, _Library> prefixes = {};
  final List<_Library> imported = [];
  final List<(_Library, List<Combinator>)> exports = [];

  /// Every name declared at the top, those of them that are values a constant
  /// may not read, and each class.
  final Set<String> names = {};
  final Set<String> values = {};
  // A top-level function tear-off is constant. Calling it is not.
  final Set<String> nonConstCalls = {};
  final Map<String, ClassDeclaration> classes = {};
  final Map<String, _Fields> fields = {};
  final Map<String, _Takes> takes = {};

  /// The type each top-level value or function is written with, or made by.
  final Map<String, String> types = {};

  /// Whether this is a file of the runtime's, written as it stands or stood in
  /// for by a stub.
  bool isRuntime = false;

  void declare() {
    for (final d in units.expand((u) => u.unit.declarations)) {
      switch (d) {
        case ClassDeclaration c:
          final name = c.namePart.typeName.lexeme;
          names.add(name);
          classes[name] = c;
          var hasConstructor = false;
          for (final m in _membersOf(c)) {
            if (m is! ConstructorDeclaration) continue;
            hasConstructor = true;
            if (m.constKeyword == null) nonConstCalls.add(m.name == null ? name : '$name.${m.name!.lexeme}');
            if (m.name != null || m.factoryKeyword != null) continue;
            final all = m.parameters.parameters;
            takes[name] = (
              named: {
                for (final p in all)
                  if (p.isNamed) ?p.name?.lexeme,
              },
              required: {
                for (final p in all)
                  if (p.isRequiredNamed) ?p.name?.lexeme,
              },
              fields: {
                for (final p in all)
                  if (p.toSource().contains('this.')) ?p.name?.lexeme,
              },
            );
          }
          if (!hasConstructor) nonConstCalls.add(name);
          fields[name] = {
            for (final m in _membersOf(c))
              if (m is FieldDeclaration && !m.isStatic)
                for (final v in m.fields.variables) v.name.lexeme: m.fields.type?.toSource() ?? '',
          };
        case MixinDeclaration m:
          names.add(m.name.lexeme);
        case EnumDeclaration e:
          names.add(e.namePart.typeName.lexeme);
        case ExtensionDeclaration e:
          if (e.name case final n?) names.add(n.lexeme);
        case FunctionDeclaration f:
          names.add(f.name.lexeme);
          (f.isGetter || f.isSetter ? values : nonConstCalls).add(f.name.lexeme);
          types[f.name.lexeme] = f.returnType?.toSource() ?? '';
        case TopLevelVariableDeclaration v:
          for (final one in v.variables.variables) {
            names.add(one.name.lexeme);
            if (!v.variables.isConst) values.add(one.name.lexeme);
            types[one.name.lexeme] = v.variables.type?.toSource() ?? _madeBy(one.initializer);
          }
        case TypeAlias t:
          names.add(t.name.lexeme);
        default:
          break;
      }
    }
  }

  /// The class whose constructor [made] is a call of; empty for any other.
  static String _madeBy(Expression? made) => switch (made) {
    InstanceCreationExpression i when i.constructorName.name == null => i.constructorName.type.name.lexeme,
    MethodInvocation m when m.target == null => m.methodName.name,
    _ => '',
  };

  /// The type that [name] of this is written with, its own or one it passes on.
  String? typeOf(String name) =>
      types[name] ??
      [
        for (final (l, _) in exports)
          if (gives(name)) l.typeOf(name),
      ].nonNulls.firstOrNull;

  /// The library that declares the class [name] here: this, or one it imports.
  _Library? declaring(String name) =>
      classes.containsKey(name) ? this : imported.where((l) => l.classes.containsKey(name)).firstOrNull;

  /// Tells of each name that is declared twice: at the top, or in a class.
  void _twice(_Tell tell) {
    final top = <String>{};
    void one(Set<String> seen, String? owner, Token? name) {
      if (name != null && !seen.add(name.lexeme)) {
        tell('I8', owner, 'declares ${name.lexeme} twice', name.offset);
      }
    }

    for (final d in units.expand((u) => u.unit.declarations)) {
      switch (d) {
        case TopLevelVariableDeclaration v:
          for (final n in v.variables.variables) {
            one(top, null, n.name);
          }
        case FunctionDeclaration f when !f.isSetter:
          one(top, null, f.name);
        case ClassDeclaration c:
          one(top, null, c.namePart.typeName);
          final own = <String>{};
          for (final m in _membersOf(c)) {
            switch (m) {
              case FieldDeclaration f:
                for (final n in f.fields.variables) {
                  one(own, c.namePart.typeName.lexeme, n.name);
                }
              case MethodDeclaration f when !f.isSetter && !f.isOperator:
                one(own, c.namePart.typeName.lexeme, f.name);
              default:
                break;
            }
          }
        default:
          break;
      }
    }
  }

  /// Tells of what a widget [c] requires and neither it nor its state reads.
  void _unread(ClassDeclaration c, Set<String> misread, _Tell tell) {
    final name = c.namePart.typeName.lexeme;
    final own = takes[name];
    // One that reads what is not there is told of for that.
    if (own == null ||
        misread.contains(name) ||
        classes.values.any((s) => _widgetOf(s) == name && misread.contains(s.namePart.typeName.lexeme))) {
      return;
    }
    if (!name.startsWith('_') || !_ofWidgets.contains(c.extendsClause?.superclass.name.lexeme)) return;
    final read = _Reads();
    for (final m in [
      ..._membersOf(c),
      for (final s in classes.values)
        if (_widgetOf(s) == name) ..._membersOf(s),
    ]) {
      if (m is! ConstructorDeclaration) m.accept(read);
    }
    for (final p in own.required.intersection(own.fields).difference(read.names)) {
      tell('I5', name, 'requires $p and never reads it', c.offset);
    }
  }

  static const _ofWidgets = {'StatelessWidget', 'StatefulWidget'};

  /// Whether one that imports this can read [name] of it: its own, or one it
  /// passes on. Check [value] for a non-constant read and [call] for a
  /// non-constant invocation, as distinct from a tear-off.
  bool gives(String name, {bool value = false, bool call = false}) =>
      (call ? nonConstCalls : value ? values : names).contains(name) ||
      (!names.contains(name) &&
          exports.any(
            (e) =>
                e.$2.every(
                  (c) => switch (c) {
                    ShowCombinator() => c.shownNames.any((n) => n.name == name),
                    HideCombinator() => c.hiddenNames.every((n) => n.name != name),
                  },
                ) &&
                e.$1.gives(name, value: value, call: call),
          ));

  static List<ClassMember> _membersOf(ClassDeclaration c) => switch (c.body) {
    final BlockClassBody b => b.members,
    _ => const [],
  };

  static const _ofObject = {'hashCode', 'runtimeType', 'toString', 'noSuchMethod'};
  static const _ofState = {
    ..._ofObject,
    'activate',
    'build',
    'context',
    'deactivate',
    'didChangeDependencies',
    'didUpdateWidget',
    'dispose',
    'initState',
    'mounted',
    'reassemble',
    'setState',
    'widget',
  };
  static const _ofNotifier = {
    ..._ofObject,
    'addListener',
    'dispose',
    'hasListeners',
    'notifyListeners',
    'removeListener',
  };
  static const _ofWidget = {..._ofObject, 'createElement', 'createState', 'key', 'toStringShort'};

  /// What a class has of its superclass, by its name; null where it is not one
  /// of those a screen is made of.
  static Set<String>? _inherited(ClassDeclaration c) => switch (c.extendsClause?.superclass.name.lexeme) {
    'StatelessWidget' || 'StatefulWidget' => _ofWidget,
    'State' => _ofState,
    'ChangeNotifier' => _ofNotifier,
    null => c.withClause == null && c.implementsClause == null ? _ofObject : null,
    _ => null,
  };

  /// The widget a state class is the state of: `State<_Card>`.
  String? _widgetOf(ClassDeclaration c) {
    final up = c.extendsClause?.superclass;
    if (up == null || up.name.lexeme != 'State') return null;
    final of = up.typeArguments?.arguments.firstOrNull;
    return of is NamedType && classes.containsKey(of.name.lexeme) ? of.name.lexeme : null;
  }

  void check(List<IrViolation> out) {
    final known = {...names, ...prefixes.keys};
    for (final u in units) {
      final told = <String>{}, misread = <String>{};
      void tell(String invariant, String? owner, String message, int offset) {
        final where = '$path ${owner ?? ''}'.trim();
        if (invariant == 'I2' && owner != null) misread.add(owner);
        if (told.add('$invariant $where $message')) {
          out.add(IrViolation(invariant, where, message, code: u.at(offset)));
        }
      }

      for (final ref in dartUnitFreeRefs(u.unit)) {
        if (known.contains(ref.name) || flutterSdkPublicNames.contains(ref.name) || cssBoxNames.contains(ref.name)) {
          continue;
        }
        if (imported.any((l) => l.gives(ref.name))) continue;
        if (ref.owner case final owner?) {
          final has = _inherited(classes[owner]!);
          if (has == null || has.contains(ref.name)) continue;
        }
        tell('I2', ref.owner, 'reads ${ref.name}, which nothing there declares', ref.offset);
      }
      u.unit.accept(_Members(this, tell));
      u.unit.accept(_Constants(this, tell));
      u.unit.accept(_Uses(this, tell));
      if (identical(u, units.first)) _twice(tell);
      if (u.path.endsWith('styles.dart')) u.unit.accept(_ScreenReads(this, tell));
      for (final c in u.unit.declarations.whereType<ClassDeclaration>()) {
        final name = c.namePart.typeName.lexeme;
        final widget = _widgetOf(c);
        _unread(c, misread, tell);
        final nullable = {
          for (final f in fields[name]!.entries)
            if (f.value.endsWith('?')) f.key,
          if (widget != null)
            for (final f in fields[widget]!.entries)
              if (f.value.endsWith('?')) 'widget.${f.key}',
        };
        if (nullable.isEmpty) continue;
        final guards = _Guards(nullable, (local, asserted, offset) {
          tell('I3', name, 'the local $local asserts $asserted!, which nothing has tested there', offset);
        });
        for (final m in _membersOf(c).whereType<MethodDeclaration>()) {
          guards.body(m.body, const {});
        }
      }
    }
  }
}

typedef _Tell = void Function(String invariant, String? owner, String message, int offset);

/// Members read of a name whose declaration is at hand: `widget.title` of the
/// widget's own fields, `styles.card` of the styles file.
final class _Members extends RecursiveAstVisitor<void> {
  _Members(this.library, this.tell);
  final _Library library;
  final _Tell tell;
  String? _owner, _widget;

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    _owner = node.namePart.typeName.lexeme;
    _widget = library._widgetOf(node);
    super.visitClassDeclaration(node);
    _owner = _widget = null;
  }

  void _read(String of, String member, int offset) {
    if (of == 'widget' && _widget != null) {
      final widget = library.classes[_widget]!;
      final has =
          library.fields[_widget]!.containsKey(member) ||
          _Library._ofWidget.contains(member) ||
          _Library._membersOf(widget).any((m) => m is MethodDeclaration && m.name.lexeme == member);
      if (!has) tell('I2', _owner, 'reads widget.$member, which $_widget does not declare', offset);
    } else if (library.prefixes[of] case final l? when !l.gives(member)) {
      tell('I2', _owner, 'reads $of.$member, which ${l.path} does not declare', offset);
    }
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    _read(node.prefix.name, node.identifier.name, node.offset);
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (node.target case final SimpleIdentifier of) _read(of.name, node.propertyName.name, node.offset);
    super.visitPropertyAccess(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target case final SimpleIdentifier of) _read(of.name, node.methodName.name, node.offset);
    super.visitMethodInvocation(node);
  }
}

/// Every name that is read somewhere, whatever of.
final class _Reads extends RecursiveAstVisitor<void> {
  final Set<String> names = {};
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => names.add(node.name);
  @override
  void visitLabel(Label node) {}
}

/// The uses of the package's own widgets, against what each takes.
final class _Uses extends RecursiveAstVisitor<void> {
  _Uses(this.library, this.tell);
  final _Library library;
  final _Tell tell;
  String? _owner, _widget;

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    _owner = node.namePart.typeName.lexeme;
    _widget = library._widgetOf(node);
    super.visitClassDeclaration(node);
    _owner = _widget = null;
  }

  /// The type of [value] as far as its declaration is at hand.
  String? _typeOf(Expression value) => switch (value) {
    SimpleIdentifier i => library.fields[_owner]?[i.name] ?? library.typeOf(i.name),
    PrefixedIdentifier p when p.prefix.name == 'widget' => library.fields[_widget]?[p.identifier.name],
    PrefixedIdentifier p => library.prefixes[p.prefix.name]?.typeOf(p.identifier.name),
    MethodInvocation m => switch (m.target) {
      null => library.typeOf(m.methodName.name),
      final SimpleIdentifier of => library.prefixes[of.name]?.typeOf(m.methodName.name),
      _ => null,
    },
    ParenthesizedExpression p => _typeOf(p.expression),
    _ => null,
  };

  void _use(_Library? of, String name, ArgumentList given) {
    final declaring = of?.declaring(name);
    if (declaring == null || declaring.isRuntime) return;
    final takes = declaring.takes[name];
    if (takes == null) return;
    final args = {
      for (final a in given.arguments)
        if (a is NamedArgument) a.name.lexeme: a.argumentExpression,
    };
    for (final p in takes.required.difference(args.keys.toSet())) {
      tell('I5', _owner, 'uses $name without $p, which it requires', given.offset);
    }
    for (final MapEntry(:key, :value) in args.entries) {
      if (!takes.named.contains(key)) {
        tell('I5', _owner, 'gives $name $key, which it does not take', given.offset);
        continue;
      }
      final type = declaring.fields[name]?[key] ?? '';
      if (value is NullLiteral && type.isNotEmpty && !type.endsWith('?')) {
        tell('I6', _owner, 'gives $name null for $key, a $type', given.offset);
      }
      if (type.replaceFirst('?', '') == 'BoxDecoration') {
        final has = _typeOf(value)?.replaceFirst('?', '');
        if (has == 'Decoration') tell('I6', _owner, 'gives $name a Decoration for $key, a BoxDecoration', given.offset);
      }
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    switch (node.target) {
      case null when !node.isCascaded:
        _use(library, node.methodName.name, node.argumentList);
      case final SimpleIdentifier of:
        _use(library.prefixes[of.name], node.methodName.name, node.argumentList);
      default:
        break;
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final made = node.constructorName;
    if (made.name == null) {
      final prefix = made.type.importPrefix?.name.lexeme;
      _use(prefix == null ? library : library.prefixes[prefix], made.type.name.lexeme, node.argumentList);
    }
    super.visitInstanceCreationExpression(node);
  }
}

/// What a styles file reads that only a screen's own classes have.
final class _ScreenReads extends RecursiveAstVisitor<void> {
  _ScreenReads(this.library, this.tell);
  final _Library library;
  final _Tell tell;
  static final _ofState = RegExp(r'^_(selected|open|checked|expanded|toggled)(?![a-z])');

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final name = node.name;
    if ((name == 'widget' || _ofState.hasMatch(name)) && !library.names.contains(name)) {
      tell('I9', null, 'reads $name, which only a screen has', node.offset);
    }
  }

  @override
  void visitLabel(Label node) {}
}

/// What stands under a `const` and reads a value that is not constant: a
/// parameter, a field, a local, a `final` of this file or of the styles'.
final class _Constants extends RecursiveAstVisitor<void> {
  _Constants(this.library, this.tell);
  final _Library library;
  final _Tell tell;
  String? _owner;
  bool _inConst = false;

  /// The names bound round here, innermost last: whether each is a constant.
  final List<Map<String, bool>> _bound = [];

  void _scope(Map<String, bool> names, void Function() run) {
    _bound.add(names);
    run();
    _bound.removeLast();
  }

  void _const(void Function() run) {
    final was = _inConst;
    _inConst = true;
    run();
    _inConst = was;
  }

  void _read(String name, int offset) {
    if (!_inConst) return;
    for (final names in _bound.reversed) {
      if (names[name] case final constant?) {
        if (!constant) tell('I4', _owner, 'a constant reads $name, which is not one', offset);
        return;
      }
    }
    final declared = library.names.contains(name);
    if (library.values.contains(name) || (!declared && library.imported.any((l) => l.gives(name, value: true)))) {
      tell('I4', _owner, 'a constant reads $name, which is not one', offset);
    }
  }

  void _readOf(Expression target, SimpleIdentifier member) {
    if (target is SimpleIdentifier) {
      if (library.prefixes[target.name] case final l?) {
        if (_inConst && l.gives(member.name, value: true)) {
          tell('I4', _owner, 'a constant reads ${target.name}.${member.name}, which is not one', target.offset);
        }
        return;
      }
    }
    target.accept(this);
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    _owner = node.namePart.typeName.lexeme;
    _scope({
      for (final m in _Library._membersOf(node))
        if (m is FieldDeclaration)
          for (final v in m.fields.variables) v.name.lexeme: m.fields.isConst,
    }, () => super.visitClassDeclaration(node));
    _owner = null;
  }

  Map<String, bool> _params(FormalParameterList? list) => {
    for (final p in list?.parameters ?? const <FormalParameter>[])
      if (p.name case final n?) n.lexeme: false,
  };

  @override
  void visitMethodDeclaration(MethodDeclaration node) => _scope(_params(node.parameters), () => node.body.accept(this));

  // Defaults must be compile-time constants even on a non-const constructor.
  // Initializers and the body run in a different scope.
  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    for (final p in node.parameters.parameters) {
      if (p.defaultClause case final clause?) _const(() => clause.value.accept(this));
    }
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    if (_inConst) tell('I4', _owner, 'a constant holds a function', node.offset);
    _scope(_params(node.parameters), () => node.body.accept(this));
  }

  @override
  void visitBlock(Block node) => _scope({
    for (final s in node.statements)
      if (s is VariableDeclarationStatement)
        for (final v in s.variables.variables) v.name.lexeme: s.variables.isConst
      else if (s is FunctionDeclarationStatement)
        s.functionDeclaration.name.lexeme: false,
  }, () => super.visitBlock(node));

  void _loop(ForLoopParts parts, AstNode body) {
    if (_inConst) tell('I4', _owner, 'a constant holds a loop', parts.offset);
    final names = switch (parts) {
      ForPartsWithDeclarations p => {for (final v in p.variables.variables) v.name.lexeme},
      ForEachPartsWithDeclaration p => {p.loopVariable.name.lexeme},
      ForEachPartsWithPattern p => _patternNames(p.pattern),
      _ => const <String>{},
    };
    if (parts is ForEachParts) parts.iterable.accept(this);
    _scope({for (final n in names) n: false}, () {
      if (parts is! ForEachParts) parts.accept(this);
      body.accept(this);
    });
  }

  static Set<String> _patternNames(DartPattern pattern) {
    final found = _PatternNames();
    pattern.accept(found);
    return found.names;
  }

  @override
  void visitForElement(ForElement node) => _loop(node.forLoopParts, node.body);
  @override
  void visitForStatement(ForStatement node) => _loop(node.forLoopParts, node.body);

  @override
  void visitVariableDeclarationList(VariableDeclarationList node) {
    void values() {
      for (final v in node.variables) {
        v.initializer?.accept(this);
      }
    }

    node.isConst ? _const(values) : values();
  }

  // Unresolved syntax represents implicit constructors as method calls.
  // Check known declarations and core types with no constant constructors.
  static const _runtimeTypes = {'DateTime', 'RegExp', 'StringBuffer', 'Stopwatch'};

  void _checkCall(String name, int offset) {
    final dot = name.indexOf('.');
    final prefix = dot < 0 ? null : library.prefixes[name.substring(0, dot)];
    final bad = prefix != null
        ? prefix.gives(name.substring(dot + 1), call: true)
        : library.nonConstCalls.contains(name) ||
            library.imported.any((l) => l.gives(name, call: true)) ||
            _runtimeTypes.contains(dot < 0 ? name : name.substring(0, dot));
    if (bad) tell('I4', _owner, 'a constant invokes non-constant $name', offset);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (_inConst && node.keyword?.keyword == Keyword.NEW) {
      tell('I4', _owner, 'a constant invokes new', node.offset);
    } else if (_inConst || node.keyword?.keyword == Keyword.CONST) {
      _checkCall(node.constructorName.toSource(), node.offset);
    }
    node.keyword?.keyword == Keyword.CONST
        ? _const(() => node.argumentList.accept(this))
        : node.argumentList.accept(this);
  }

  @override
  void visitDotShorthandConstructorInvocation(DotShorthandConstructorInvocation node) {
    node.constKeyword != null ? _const(() => node.argumentList.accept(this)) : node.argumentList.accept(this);
  }

  @override
  void visitDotShorthandInvocation(DotShorthandInvocation node) => node.argumentList.accept(this);
  @override
  void visitDotShorthandPropertyAccess(DotShorthandPropertyAccess node) {}

  @override
  void visitListLiteral(ListLiteral node) =>
      node.constKeyword != null ? _const(() => node.elements.accept(this)) : node.elements.accept(this);
  @override
  void visitSetOrMapLiteral(SetOrMapLiteral node) =>
      node.constKeyword != null ? _const(() => node.elements.accept(this)) : node.elements.accept(this);
  @override
  void visitRecordLiteral(RecordLiteral node) =>
      node.constKeyword != null ? _const(() => super.visitRecordLiteral(node)) : super.visitRecordLiteral(node);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_inConst) {
      final target = node.target;
      if (target == null || target is SimpleIdentifier || target is PrefixedIdentifier) {
        final prefix = target == null ? '' : '${target.toSource()}.';
        _checkCall('$prefix${node.methodName.name}', node.offset);
      }
    }
    if (node.target case final target?) {
      _readOf(target, node.methodName);
    } else if (!node.isCascaded) {
      node.methodName.accept(this);
    }
    node.argumentList.accept(this);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) => _readOf(node.prefix, node.identifier);
  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (node.target case final target?) _readOf(target, node.propertyName);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => _read(node.name, node.offset);
  @override
  void visitLabel(Label node) {}
  @override
  void visitNamedType(NamedType node) {}
  @override
  void visitTypeArgumentList(TypeArgumentList node) {}
  @override
  void visitAnnotation(Annotation node) {}
  @override
  void visitComment(Comment node) {}
}

final class _PatternNames extends RecursiveAstVisitor<void> {
  final Set<String> names = {};
  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) => names.add(node.name.lexeme);
}

/// What a condition says of nullable names: those that are something, and those
/// that are null.
typedef _Facts = ({Set<String> some, Set<String> none});

/// Reads a build in the order it runs, for the locals it works out first: one
/// that asserts a nullable name (`icon!`) that no test has passed by then.
///
/// A name asserted under some other test is let be: which flags go with which
/// parameters is the emitter's to know.
final class _Guards {
  _Guards(this.nullable, this.report);
  static const iterable = 'for-loop iterable';
  final Set<String> nullable;
  final void Function(String local, String asserted, int offset) report;

  void body(FunctionBody body, Set<String> some) {
    switch (body) {
      case BlockFunctionBody b:
        _statements(b.block.statements, some);
      case ExpressionFunctionBody b:
        _read(b.expression, some, const {}, null, sure: false);
      default:
        break;
    }
  }

  void _statements(List<Statement> statements, Set<String> before) {
    var some = before;
    for (final s in statements) {
      switch (s) {
        case VariableDeclarationStatement v:
          for (final one in v.variables.variables) {
            if (one.initializer case final value?) {
              _read(value, some, const {}, one.name.lexeme, sure: v.variables.lateKeyword == null);
            }
          }
        case IfStatement i when i.caseClause == null:
          _read(i.expression, some, const {}, null, sure: true);
          final then = _facts(i.expression, true), other = _facts(i.expression, false);
          _statements([i.thenStatement], {...some, ...then.some});
          if (i.elseStatement case final e?) _statements([e], {...some, ...other.some});
          if (_leaves(i.thenStatement)) some = {...some, ...other.some};
        case Block b:
          _statements(b.statements, some);
        default:
          _read(s, some, const {}, null, sure: true);
      }
    }
  }

  static bool _leaves(Statement s) => switch (s) {
    ReturnStatement _ => true,
    ExpressionStatement e => e.expression is ThrowExpression,
    Block b => b.statements.isNotEmpty && _leaves(b.statements.last),
    _ => false,
  };

  String? _name(Expression e) {
    final name = switch (e) {
      SimpleIdentifier i => i.name,
      PrefixedIdentifier p => '${p.prefix.name}.${p.identifier.name}',
      PropertyAccess p when p.target is SimpleIdentifier =>
        '${(p.target! as SimpleIdentifier).name}.${p.propertyName.name}',
      ParenthesizedExpression p => _name(p.expression),
      _ => null,
    };
    return nullable.contains(name) ? name : null;
  }

  _Facts _facts(Expression test, bool holds) {
    const nothing = (some: <String>{}, none: <String>{});
    switch (test) {
      case ParenthesizedExpression p:
        return _facts(p.expression, holds);
      case PrefixExpression p when p.operator.lexeme == '!':
        return _facts(p.operand, !holds);
      case BinaryExpression b when b.operator.lexeme == (holds ? '&&' : '||'):
        final l = _facts(b.leftOperand, holds), r = _facts(b.rightOperand, holds);
        return (some: {...l.some, ...r.some}, none: {...l.none, ...r.none});
      case BinaryExpression b when b.operator.lexeme == '!=' || b.operator.lexeme == '==':
        final name = b.rightOperand is NullLiteral
            ? _name(b.leftOperand)
            : b.leftOperand is NullLiteral
            ? _name(b.rightOperand)
            : null;
        if (name == null) return nothing;
        return (b.operator.lexeme == '!=') == holds ? (some: {name}, none: {}) : (some: {}, none: {name});
      default:
        return nothing;
    }
  }

  /// Reads [node], a part of the local [local] or of no local. [sure]: whether
  /// it is worked out whatever the tests over it say.
  void _read(AstNode node, Set<String> some, Set<String> none, String? local, {required bool sure}) {
    void arm(AstNode? part, _Facts told) {
      if (part != null) _read(part, {...some, ...told.some}, {...none, ...told.none}, local, sure: false);
    }

    switch (node) {
      case ConditionalExpression c:
        _read(c.condition, some, none, local, sure: sure);
        arm(c.thenExpression, _facts(c.condition, true));
        arm(c.elseExpression, _facts(c.condition, false));
      case IfElement i when i.caseClause == null:
        _read(i.expression, some, none, local, sure: sure);
        arm(i.thenElement, _facts(i.expression, true));
        arm(i.elseElement, _facts(i.expression, false));
      case BinaryExpression b when const {'&&', '||'}.contains(b.operator.lexeme):
        _read(b.leftOperand, some, none, local, sure: sure);
        arm(b.rightOperand, _facts(b.leftOperand, b.operator.lexeme == '&&'));
      case BinaryExpression b when b.operator.lexeme == '??':
        _read(b.leftOperand, some, none, local, sure: sure);
        _read(b.rightOperand, some, none, local, sure: false);
      case PostfixExpression p when p.operator.lexeme == '!':
        if (_name(p.operand) case final name? when local != null && !some.contains(name)) {
          if (local == iterable || sure || none.contains(name)) report(local, name, p.offset);
        }
        _read(p.operand, some, none, local, sure: sure);
      case FunctionExpression f:
        switch (f.body) {
          case BlockFunctionBody b:
            _statements(b.block.statements, some);
          case ExpressionFunctionBody b:
            _read(b.expression, some, none, null, sure: false);
          default:
            break;
        }
      case ForElement f:
        final parts = f.forLoopParts;
        if (parts is ForEachParts) {
          _read(parts.iterable, some, none, iterable, sure: sure);
        } else {
          _read(parts, some, none, local, sure: sure);
        }
        _read(f.body, some, none, local, sure: false);
      case SwitchExpression s:
        _read(s.expression, some, none, local, sure: sure);
        for (final c in s.cases) {
          _read(c, some, none, local, sure: false);
        }
      case MethodInvocation m when m.isNullAware:
        if (m.target case final target?) _read(target, some, none, local, sure: sure);
        _read(m.argumentList, some, none, local, sure: false);
      default:
        for (final c in node.childEntities) {
          if (c is AstNode) _read(c, some, none, local, sure: sure);
        }
    }
  }
}
