/// P1 Converter Source Lint (`PROCESS.md#the-converter-s-source`, `PLAN.md` rule 4).
///
/// Enforces that converter source under `h2f/emitter/lib/`, `h2f/emitter/bin/`, and
/// `h2f/reader/src/` contains zero fixture names, page IDs, site names,
/// or branches on input identity. Resolved Dart ASTs also enforce the IR
/// mutation inventory across all of the emitter's lib/src, including code.dart.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

final _forbiddenPatterns = <(String, RegExp)>[
  ('fixture-path', RegExp(r'fixtures/(?:v2/)?(?:dev|heldout|bench|catalog|general|states|wild|tags|taffy|wpt)\b')),
  ('heldout-name', RegExp(r'\b(?:heldout|bench-heldout|wild-heldout|tags-heldout)\b', caseSensitive: false)),
  ('page-id-branch', RegExp(r'\bpage\.id\s*==|\bscreenId\s*==')),
  ('local-machine-path', RegExp(r'/Users/|/Volumes/')),
  (
    'example-page-name',
    RegExp(r'\b(?:kitebase|skylark|harbor_gallery|streaks\.html|study3-try)\b', caseSensitive: false),
  ),
];

/// Structural AST safety checks for emitter Dart source files (excluding `code.dart`
/// itself where `Call.rebuild` and `ListX.rebuild` are defined).
final _emitterAstLintPatterns = <(String, RegExp)>[
  ('unsafe-listx-rebuild', RegExp(r'\bListX\(\[\s*for\s*\([^)]*\bin\s+[a-zA-Z_]\w*\.items\b')),
  (
    'unsafe-call-rebuild',
    RegExp(r'\bCall\([a-zA-Z_]\w*\.name,\s*pos:\s*(?:pos|newPos|c\.pos),\s*named:\s*(?:named|newNamed|nextNamed)\b'),
  ),
  ('catastrophic-paren-regex', RegExp(r'\(\?:[^)]*\[\^\(\)\]\*\|')),
];

typedef MutationSite = (String file, String member, String operation);

// Shrink this inventory when migrating a legacy writer. No file-wide or
// class-wide exemptions, and a deleted write cannot leave spare capacity.
const _legacyWrites = <MutationSite, int>{};

String _member(AstNode node) {
  final names = <String>[];
  for (var p = node.parent; p != null; p = p.parent) {
    if (p is FunctionDeclaration) {
      names.add(p.name.lexeme);
    } else if (p is MethodDeclaration) {
      names.add(p.name.lexeme);
    } else if (p is ConstructorDeclaration) {
      names.add(p.name?.lexeme ?? 'new');
    } else if (p is CompilationUnitMember) {
      if (p.declaredFragment?.element.name case final name?) names.add(name);
    }
  }
  return names.reversed.join('.');
}

/// Use resolved setters so a cascade, promoted variable or inferred alias
/// gets the same check as an explicit Ref. Definition setters and unrelated
/// properties named body or call have different declaring elements.
final class _MutationVisitor extends RecursiveAstVisitor<void> {
  _MutationVisitor(this.record);
  final void Function(AstNode, String) record;

  // Remember direct aliases of child collections. Resolve the getter on the
  // original receiver so a fresh copy or an unrelated Map stays writable.
  final _aliases = <Element, String>{};
  String? _children(Expression? receiver) {
    if (receiver is ParenthesizedExpression) return _children(receiver.expression);
    if (receiver is SimpleIdentifier) return _aliases[receiver.element];
    final getter = switch (receiver) {
      PrefixedIdentifier p => p.identifier.element,
      PropertyAccess p => p.propertyName.element,
      _ => null,
    };
    if (getter is! GetterElement) return null;
    return switch ((getter.enclosingElement.name, getter.name)) {
      ('Call', 'named') => 'Call.named',
      ('ListX', 'items') => 'ListX.items',
      ('RecordX', 'fields') => 'RecordX.fields',
      ('MapX', 'keys') => 'MapX.keys',
      _ => null,
    };
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.declaredFragment?.element case final element?) {
      if (_children(node.initializer) case final collection?) _aliases[element] = collection;
    }
    super.visitVariableDeclaration(node);
  }

  void _write(CompoundAssignmentExpression node, Expression lhs) {
    if (lhs is IndexExpression) {
      if (_children(lhs.realTarget) case final collection?) record(node, '$collection[]=');
      return;
    }
    final target = node.writeElement;
    if (target == null) {
      // An untyped receiver must not be a loophole. A typed unrelated
      // property has a resolved setter and will be excluded below.
      final name = switch (lhs) {
        PropertyAccess p => p.propertyName.name,
        PrefixedIdentifier p => p.identifier.name,
        _ => null,
      };
      if (name == 'body' || name == 'call') record(node, 'unresolved.$name');
      return;
    }
    if (target is! SetterElement) return;
    final name = target.displayName;
    if (name != 'body' && name != 'call') return;
    final owner = target.enclosingElement;
    if (owner is InterfaceElement && (owner.name == 'Ref' || owner.allSupertypes.any((t) => t.element.name == 'Ref'))) {
      record(node, 'Ref.$name');
    }
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _write(node, node.leftHandSide);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    if (node.operator.type.isIncrementOperator) _write(node, node.operand);
    super.visitPostfixExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    if (node.operator.type.isIncrementOperator) _write(node, node.operand);
    super.visitPrefixExpression(node);
  }

  @override
  void visitComment(Comment node) {}

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (const {
      'add',
      'addAll',
      'addEntries',
      'clear',
      'fillRange',
      'insert',
      'insertAll',
      'putIfAbsent',
      'remove',
      'removeAt',
      'removeLast',
      'removeRange',
      'removeWhere',
      'replaceRange',
      'retainWhere',
      'setAll',
      'setRange',
      'shuffle',
      'sort',
      'update',
      'updateAll',
    }.contains(node.name)) {
      final target = switch (node.parent) {
        MethodInvocation m when identical(m.methodName, node) => m.realTarget,
        PropertyAccess p when identical(p.propertyName, node) => p.realTarget,
        PrefixedIdentifier p when identical(p.identifier, node) => p.prefix,
        _ => null,
      };
      if (_children(target) case final collection?) record(node, '$collection.${node.name}');
    }
    // Count tear-offs too, including callbacks passed as rewriteTree.after.
    if ((node.name == '_updateUse' || node.name == 'setNamed') &&
        !node.inDeclarationContext() &&
        (node.element is ExecutableElement || node.element == null || node.parent is MethodInvocation)) {
      record(node, node.name);
    }
    super.visitSimpleIdentifier(node);
  }
}

/// Resolve each library once, including its parts. Paths in [allowed] are
/// relative to [source]. An explicit subset of files can omit other members.
Future<List<String>> lintIrMutations(
  Directory source,
  Iterable<File> files, {
  Map<MutationSite, int> allowed = const {},
  bool requireExact = true,
}) async {
  final root = source.absolute.uri.normalizePath().toFilePath();
  final pending = {for (final file in files) file.absolute.uri.normalizePath().toFilePath()};
  final counts = <MutationSite, int>{};
  final errors = <String>[];
  final collection = AnalysisContextCollection(
    includedPaths: [
      source.absolute.path,
      for (final path in pending)
        if (!path.startsWith(root)) path,
    ],
  );
  try {
    while (pending.isNotEmpty) {
      final path = pending.first;
      final session = collection.contextFor(path).currentSession;
      final library = await session.getResolvedLibraryContaining(path);
      if (library is! ResolvedLibraryResult || library.unitWithPath(path) == null) {
        errors.add('$path: [ir-mutation] could not resolve Dart library');
        pending.remove(path);
        continue;
      }
      for (final unit in library.units) {
        if (!pending.remove(unit.path)) continue;
        final file = unit.path.startsWith(root) ? unit.path.substring(root.length) : unit.path;
        unit.unit.accept(
          _MutationVisitor((node, operation) {
            final site = (file, _member(node), operation);
            final count = counts.update(site, (value) => value + 1, ifAbsent: () => 1);
            if (count <= (allowed[site] ?? 0)) return;
            final line = unit.lineInfo.getLocation(node.offset).lineNumber;
            errors.add('$file:$line: [ir-mutation] ${site.$2} $operation #$count');
          }),
        );
      }
    }
  } finally {
    await collection.dispose();
  }
  if (requireExact) {
    for (final MapEntry(key: site, value: limit) in allowed.entries) {
      final count = counts[site] ?? 0;
      if (count < limit) errors.add('$site: [ir-mutation] shrink legacy allowance from $limit to $count');
    }
  }
  return errors;
}

Future<void> main(List<String> args) async {
  final emitterDir = File(Platform.script.toFilePath()).parent.parent;
  final source = Directory('${emitterDir.path}/lib/src');
  final dartSources = <File>[];
  final targets = args.isNotEmpty
      ? [for (final a in args) Directory(a)]
      : [
          Directory('${emitterDir.path}/lib'),
          Directory('${emitterDir.path}/bin'),
          Directory('${emitterDir.parent.path}/reader/src'),
        ];

  final violations = <String>[];
  var scanned = 0;

  for (final dir in targets) {
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('.dart') && !entity.path.endsWith('.ts')) continue;
      if (entity.path.endsWith('.dart') && (args.isNotEmpty || entity.path.startsWith('${source.path}/'))) {
        dartSources.add(entity);
      }
      scanned++;
      final isEmitterDart = entity.path.endsWith('.dart') && !entity.path.endsWith('/code.dart');
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        for (final (name, rx) in _forbiddenPatterns) {
          if (rx.hasMatch(line)) {
            violations.add('${entity.path}:${i + 1}: [$name] ${line.trim()}');
          }
        }
        if (isEmitterDart) {
          for (final (name, rx) in _emitterAstLintPatterns) {
            if (rx.hasMatch(line)) {
              violations.add('${entity.path}:${i + 1}: [$name] ${line.trim()}');
            }
          }
        }
      }
    }
  }

  violations.addAll(await lintIrMutations(source, dartSources, allowed: _legacyWrites, requireExact: args.isEmpty));
  if (violations.isNotEmpty) {
    stderr.writeln('source_lint FAILED (${violations.length} violations across $scanned files):');
    for (final v in violations) {
      stderr.writeln('  $v');
    }
    exitCode = 1;
    return;
  }

  stdout.writeln('source_lint PASSED: 0 violations across $scanned pipeline source files.');
}
