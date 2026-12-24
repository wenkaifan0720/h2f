/// CSS state keys as used by the emitter, before rendering Flutter states.
library;

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'code.dart';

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

  String rename(String? Function(String name) lookup) => mapOwners((c) {
    final name = lookup(c.owner!);
    return name == null ? null : '$name:${c.suffix}';
  });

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

String? quotedStateText(X? x) => x is Lit && x.code.length >= 2 && x.code.startsWith("'") && x.code.endsWith("'")
    ? x.code.substring(1, x.code.length - 1)
    : null;

/// Only actual method calls in a condition are state tests. A label, comment
/// or a string containing the same Dart source cannot produce a match.
final class _Tests extends RecursiveAstVisitor<void> {
  static const prefix = 'final _test = ';
  final reads = <({int start, int end, String key, bool negated})>[];
  bool nearest = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final args = node.argumentList.arguments;
    if (node.methodName.name == 'isOn' &&
        node.target is SimpleIdentifier &&
        (node.target as SimpleIdentifier).name == 'context' &&
        args.length == 1) {
      final arg = args.single;
      if (arg is SimpleStringLiteral) {
        final key = arg.value;
        final parent = node.parent;
        final negated = parent is PrefixExpression && parent.operator.lexeme == '!';
        reads.add((
          start: node.offset - prefix.length,
          end: node.end - prefix.length,
          key: key,
          negated: negated && parent.offset == node.offset - 1,
        ));
        nearest |= ParsedStateKey.parse(key).hasLocal;
      } else {
        final code = arg.toSource();
        nearest |= code.startsWith('WidgetState.') || code == 'focusVisible' || code == 'focusWithin';
      }
    }
    super.visitMethodInvocation(node);
  }
}

_Tests _tests(String test) {
  final result = _Tests();
  if (test.contains('isOn')) {
    parseString(content: '${_Tests.prefix}$test;', throwIfDiagnostics: false).unit.accept(result);
  }
  return result;
}

Iterable<String> stateTests(String test) => _tests(test).reads.map((r) => r.key);
bool readsNearestState(String test) => _tests(test).nearest;

/// Returning null keeps a call unchanged. Only consume a leading '!' when
/// the caller also supplies the negated replacement.
String rewriteStateTests(String test, String? Function(String) replace, {String? Function(String)? negated}) {
  final out = StringBuffer();
  var cursor = 0;
  for (final r in _tests(test).reads) {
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
