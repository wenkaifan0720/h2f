/// CSS state keys as used by the emitter, before rendering Flutter states.
library;

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'code.dart';

// The emitter's state and style passes share this Dart syntax boundary.
// Expose only the analyzer API needed by the stylesheet part.
export 'package:analyzer/dart/analysis/utilities.dart' show parseString;
export 'package:analyzer/dart/ast/ast.dart'
    show
        ArgumentList,
        BooleanLiteral,
        CompilationUnit,
        DotShorthandConstructorInvocation,
        DotShorthandInvocation,
        DotShorthandPropertyAccess,
        DoubleLiteral,
        Expression,
        ExpressionFunctionBody,
        FunctionDeclaration,
        InstanceCreationExpression,
        IntegerLiteral,
        ListLiteral,
        MethodInvocation,
        NamedArgument,
        NullLiteral,
        ParenthesizedExpression,
        PrefixedIdentifier,
        PrefixExpression,
        SimpleIdentifier,
        SimpleStringLiteral,
        StringInterpolation;
export 'package:analyzer/dart/ast/visitor.dart' show RecursiveAstVisitor;

/// One predicate, retaining the spelling used by motion and group tables.
final class PseudoClause {
  const PseudoClause(this.source);
  final String source;
  bool get negated => source.startsWith('not(:') && source.endsWith(')');
  String get name => negated ? source.substring(5, source.length - 1) : source;
  bool get isTarget => name == 'target' || name == 'target-within';
  bool get recognized => const {
    'hover',
    'active',
    'focus',
    'focus-within',
    'focus-visible',
    'checked',
    'open',
    'modal',
    'popover-open',
    'disabled',
    'placeholder-shown',
    'target',
    'target-within',
    'indeterminate',
    'user-invalid',
    'enabled',
    'aria-pressed',
    'aria-expanded',
    'aria-selected',
  }.contains(name);

  @override
  String toString() => source;
}

sealed class StateClause {
  const StateClause(this.source);
  final String source;

  static StateClause parse(String part) {
    if (part == 'scheme:dark') return const SchemeClause();
    if (part.startsWith('media:')) return MediaClause(part);
    if (part.startsWith('anim:')) return AnimationClause(part);
    final at = part.indexOf(':');
    if (at < 0 || part.startsWith('scheme:')) return UnknownClause(part);
    return OwnerClause._(part, at == 0 ? null : part.substring(0, at), part.substring(at + 1));
  }

  @override
  String toString() => source;
}

final class SchemeClause extends StateClause {
  const SchemeClause() : super('scheme:dark');
}

final class MediaClause extends StateClause {
  const MediaClause(super.source);
}

final class AnimationClause extends StateClause {
  const AnimationClause(super.source);
  String get owner => source.substring(5);
}

final class UnknownClause extends StateClause {
  const UnknownClause(super.source);
}

final class OwnerClause extends StateClause {
  OwnerClause._(super.source, this.owner, this.suffix)
    : pseudos = List.unmodifiable(cssStateAtoms(suffix).map(PseudoClause.new));

  /// Null means the nearest owner. Scoped toggles and radio groups keep
  /// their reserved owner names until their local storage is resolved.
  final String? owner;
  final String suffix;
  final List<PseudoClause> pseudos;
  bool get local => owner == null;
  Iterable<String> get atoms => pseudos.map((a) => a.source);
  PseudoClause? get single => pseudos.length == 1 ? pseudos.single : null;
  int? get groupIndex {
    if (owner != '~group' || single == null) return null;
    final name = single!.name;
    final index = int.tryParse(name, radix: 10);
    return index != null && index >= 0 && index.toString() == name ? index : null;
  }

  bool get recognized =>
      pseudos.isNotEmpty &&
      atoms.join(':') == suffix &&
      switch (owner) {
        '~group' => groupIndex != null,
        '~toggle' => single?.name == 'checked',
        _ => owner?.startsWith('~') != true && pseudos.every((p) => p.recognized),
      };
}

Iterable<String> stateGroupOwners(Iterable<List<String>> groups) sync* {
  for (final slots in groups) {
    for (final slot in slots) {
      for (final key in slot.split('|')) {
        yield* ParsedStateKey.parse(key).names;
      }
    }
  }
}

/// Group storage needs one owner and one predicate for each choice.
/// Alternatives and compound states stay in the general state path.
List<({String owner, PseudoClause pseudo})>? parseStateSlots(List<String> slots) {
  if (slots.length < 2) return null;
  final result = <({String owner, PseudoClause pseudo})>[];
  for (final slot in slots) {
    if (slot.contains('|') || slot.contains(' ')) return null;
    if (StateClause.parse(slot) case OwnerClause(owner: final owner?, single: final pseudo?, recognized: true)) {
      result.add((owner: owner, pseudo: pseudo));
    } else {
      return null;
    }
  }
  return result;
}

final class ParsedStateKey {
  ParsedStateKey.parse(String source)
    : clauses = List.unmodifiable(source.split(' ').where((s) => s.isNotEmpty).map(StateClause.parse));

  final List<StateClause> clauses;
  Iterable<OwnerClause> get owners => clauses.whereType<OwnerClause>();
  Iterable<String> get names sync* {
    for (final clause in clauses) {
      if (clause case OwnerClause(owner: final name?)) yield name;
      if (clause is AnimationClause) yield clause.owner;
    }
  }

  bool get hasLocal => owners.any((c) => c.local);
  Iterable<String> get localAtoms => owners.where((c) => c.local).expand((c) => c.atoms);

  String mapOwners(String? Function(OwnerClause clause) rewrite) =>
      [for (final c in clauses) c is OwnerClause && !c.local ? rewrite(c) ?? c.source : c.source].join(' ');

  String rename(String? Function(String name) lookup, {bool animations = false}) => [
    for (final c in clauses)
      switch (c) {
        OwnerClause(owner: final name?) => '${lookup(name) ?? name}:${c.suffix}',
        AnimationClause() when animations => 'anim:${lookup(c.owner) ?? c.owner}',
        _ => c.source,
      },
  ].join(' ');

  @override
  String toString() => clauses.join(' ');
}

/// A context.state(base, map) or context.stateOf(holder, base, map) IR call.
/// Keep the original node when rebuilding to preserve its emission metadata.
extension StateRead on Call {
  bool get isStateRead => name == 'context.state' || name == 'context.stateOf';
  MapX? get stateMap =>
      isStateRead && pos.length == (name == 'context.state' ? 2 : 3) && pos.last is MapX ? pos.last as MapX : null;
  String? get stateHolder => name == 'context.stateOf' && pos.length == 3 ? quotedStateText(pos.first) : null;
  Call mapStateKeys(String Function(String) rewrite) {
    MapX remap(MapX m) => MapX(m.keys.map(rewrite).toList(), m.items);
    final map = stateMap;
    if (map == null) return this;
    return rebuild(
      pos: [...pos.take(pos.length - 1), remap(map)],
      named: {...named, if (named['motion'] case MapX motion) 'motion': remap(motion)},
    );
  }
}

/// Decode only a whole literal. Most untyped emitter IDs need no parser.
/// Let Dart handle escapes, raw strings and ambiguous boundaries.
String? dartStringValue(String code) {
  if (code.length < 2) return null;
  final quote = code[0];
  if (quote == "'" || quote == '"') {
    if (code.indexOf(quote, 1) == code.length - 1 &&
        !code.contains('\\') &&
        !code.contains(r'$') &&
        !code.contains('\n') &&
        !code.contains('\r')) {
      return code.substring(1, code.length - 1);
    }
  } else if (!code.startsWith("r'") && !code.startsWith('r"')) {
    return null;
  }
  final expr = _expression(code);
  return expr is SimpleStringLiteral ? expr.value : null;
}

String? quotedStateText(X? x) => x is Lit ? x.stringValue ?? dartStringValue(x.code) : null;

/// Only these arguments denote state. The second argument to stateOf is a
/// value, even when it spells exactly the same text as the ID.
const _stateArguments = <String, List<Object>>{
  'StateOwner': ['id', 'motion'],
  'context.state': [1, 'motion'],
  'context.stateOf': [0, 2, 'motion'],
  'context.keyframes': [0],
  'context.isOn': [0, 1],
  'CssState': [0],
  'StateToggle': ['toggle', 'group'],
  'CssStates.activate': [1, 'group'],
  'CssStates.setOwnerState': [1],
};

bool isStateArgument(String call, Object argument) => _stateArguments[call]?.contains(argument) ?? false;

Iterable<String> _stateValues(X value, [Set<Sel>? seen]) sync* {
  if (value is MapX) {
    yield* value.keys;
  } else if (value is Sel) {
    seen ??= Set<Sel>.identity();
    if (!seen.add(value)) return;
    yield* _stateValues(value.on, seen);
    yield* _stateValues(value.off, seen);
  } else if (quotedStateText(value) case final text?) {
    yield text;
  }
}

/// Direct references at one IR node. The caller owns traversal so a shared
/// literal used both as a label and as a toggle is classified at each use.
Iterable<String> stateReferences(X node, {Iterable<String> ownerParams = const []}) {
  return switch (node) {
    Call c when !c.hostCall && (_stateArguments.containsKey(c.name) || ownerParams.isNotEmpty) => _callReferences(
      c,
      ownerParams,
    ),
    Cond c => stateCodeReferences(c.test),
    Lit l when l.stringValue == null && !l.hostExpr => stateCodeReferences(l.code),
    Then t => stateCodeReferences(t.suffix, suffix: true),
    _ => const [],
  };
}

const _stateWrites = {'CssStates.activate', 'CssStates.setOwnerState'};

/// Only the write target can keep an otherwise unmounted owner live. A
/// state read in the same callback does not mount its owner.
Iterable<String> imperativeStateReferences(X node) {
  if (node is Call && !node.hostCall && _stateWrites.contains(node.name) && node.pos.length >= 2) {
    return _stateValues(node.pos[1]);
  }
  final code = switch (node) {
    Lit l when l.stringValue == null && !l.hostExpr => l.code,
    Then t => t.suffix,
    _ => null,
  };
  if (code == null || !code.contains('CssStates')) return const [];
  return _stateExpressions(code, suffix: node is Then, writesOnly: true)?.literals.map((l) => l.value) ?? const [];
}

Iterable<String> _callReferences(Call call, Iterable<String> ownerParams) sync* {
  for (var i = 0; i < call.pos.length; i++) {
    if (isStateArgument(call.name, i)) yield* _stateValues(call.pos[i]);
  }
  for (final entry in call.named.entries) {
    if (isStateArgument(call.name, entry.key) || ownerParams.contains(entry.key)) {
      yield* _stateValues(entry.value);
    }
  }
}

const _prefix = 'final _value = (';
Expression? _expression(String code) {
  final result = parseString(content: '$_prefix$code\n);', throwIfDiagnostics: false);
  if (result.errors.isNotEmpty || result.unit.declarations.length != 1) return null;
  final decl = result.unit.declarations.single;
  if (decl is! TopLevelVariableDeclaration || decl.variables.variables.length != 1) return null;
  final init = decl.variables.variables.single.initializer;
  if (init is! ParenthesizedExpression || init.rightParenthesis.offset != _prefix.length + code.length + 1) {
    return null;
  }
  return init.expression;
}

/// A callback can contain both state calls and unrelated labels or URLs.
/// Keep the literal's span for owner rewrites and the whole isOn call's span
/// for lowering a condition, including its optional leading negation.
final class _StateExpressions extends RecursiveAstVisitor<void> {
  _StateExpressions(this.offset, this.writesOnly);

  final int offset;
  final bool writesOnly;
  final literals = <SimpleStringLiteral>[];
  final reads = <({int start, int end, String key, bool negated})>[];
  bool nearest = false;

  @override
  void visitStringInterpolation(StringInterpolation node) {}

  void _arguments(String call, ArgumentList arguments) {
    if (writesOnly && !_stateWrites.contains(call)) return;
    final positions = _stateArguments[call];
    if (positions == null) return;
    for (final (i, arg) in arguments.arguments.indexed) {
      final position = arg is NamedArgument ? arg.name.lexeme : i;
      if (writesOnly ? position != 1 : !positions.contains(position)) continue;
      switch (arg.argumentExpression) {
        case SimpleStringLiteral literal:
          literals.add(literal);
        case SetOrMapLiteral map:
          for (final entry in map.elements.whereType<MapLiteralEntry>()) {
            if (entry.key case SimpleStringLiteral key) literals.add(key);
          }
        default:
      }
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _arguments(node.constructorName.toSource(), node.argumentList);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    final call = switch (node.target) {
      SimpleIdentifier target => '${target.name}.$name',
      null when !node.isCascaded => name,
      _ => null,
    };
    if (call != null) _arguments(call, node.argumentList);
    final args = node.argumentList.arguments;
    if (call == 'context.isOn' && args.length == 1 && !node.isNullAware && node.typeArguments == null) {
      final arg = args.single;
      if (arg is SimpleStringLiteral) {
        final parent = node.parent;
        reads.add((
          start: node.offset - offset,
          end: node.end - offset,
          key: arg.value,
          negated: parent is PrefixExpression && parent.operator.lexeme == '!' && parent.offset == node.offset - 1,
        ));
      } else {
        nearest |= switch (arg) {
          PrefixedIdentifier(prefix: SimpleIdentifier(name: 'WidgetState')) ||
          SimpleIdentifier(name: 'focusVisible' || 'focusWithin') => true,
          _ => false,
        };
      }
    }
    super.visitMethodInvocation(node);
  }
}

_StateExpressions? _stateExpressions(String code, {bool suffix = false, bool writesOnly = false}) {
  if (!code.contains('isOn') &&
      !code.contains('state') &&
      !code.contains('keyframes') &&
      !code.contains('CssState') &&
      !code.contains('StateOwner') &&
      !code.contains('StateToggle')) {
    return null;
  }
  final receiver = suffix ? '_receiver' : '';
  final expr = _expression(suffix ? '$receiver$code' : code);
  if (expr == null) return null;
  final result = _StateExpressions(_prefix.length + receiver.length, writesOnly);
  expr.accept(result);
  return result;
}

_StateExpressions? _stateStrings(String code, bool suffix) =>
    code.contains("'") || code.contains('"') ? _stateExpressions(code, suffix: suffix) : null;

Iterable<String> stateCodeReferences(String code, {bool suffix = false}) =>
    _stateStrings(code, suffix)?.literals.map((l) => l.value) ?? const [];

/// Replace only state argument strings. Returning null keeps original trivia.
String rewriteStateArguments(String code, String? Function(String) replace, {bool suffix = false}) {
  final parsed = _stateStrings(code, suffix);
  if (parsed == null || parsed.literals.isEmpty) return code;
  final out = StringBuffer();
  var cursor = 0;
  for (final literal in parsed.literals..sort((a, b) => a.offset.compareTo(b.offset))) {
    final next = replace(literal.value);
    if (next == null) continue;
    out
      ..write(code.substring(cursor, literal.offset - parsed.offset))
      ..write(next);
    cursor = literal.end - parsed.offset;
  }
  return cursor == 0 ? code : (out..write(code.substring(cursor))).toString();
}

_StateExpressions? _tests(String test) => test.contains('isOn') ? _stateExpressions(test) : null;

Iterable<String> stateTests(String test) => _tests(test)?.reads.map((r) => r.key) ?? const [];

bool readsNearestState(String test) {
  final parsed = _tests(test);
  return parsed != null && (parsed.nearest || parsed.reads.any((r) => ParsedStateKey.parse(r.key).hasLocal));
}

/// Returning null keeps a call unchanged. Only consume a leading '!' when
/// the caller also supplies the negated replacement.
String rewriteStateTests(String test, String? Function(String) replace, {String? Function(String)? negated}) {
  final reads = _tests(test)?.reads;
  if (reads == null || reads.isEmpty) return test;
  final out = StringBuffer();
  var cursor = 0;
  for (final r in reads) {
    final invert = negated != null && r.negated;
    final next = invert ? negated(r.key) : replace(r.key);
    if (next == null) continue;
    out
      ..write(test.substring(cursor, r.start - (invert ? 1 : 0)))
      ..write(next);
    cursor = r.end;
  }
  return cursor == 0 ? test : (out..write(test.substring(cursor))).toString();
}

String mapStateTests(String test, String Function(String) rewrite) =>
    rewriteStateTests(test, (key) => 'context.isOn(${str(rewrite(key))})');
