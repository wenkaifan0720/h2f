import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// Scope-aware capture-avoiding alpha-renaming of free references to [oldId]
/// into [newId] inside an emitted Dart expression [code], parsed with the
/// official Dart parser (`package:analyzer`).
///
/// Preserves property names, method names on explicit/cascaded receivers,
/// named argument labels, record field labels, pattern field labels, type
/// annotations, constructor names, symbols, labels, comments, raw/plain string
/// literals, and all inner lexical declarations (closure parameters, local
/// variables/functions, pattern variables, `for` loop bindings, `catch`
/// parameters, and type parameters).
///
/// If [code] fails to parse as an expression, falls back to parsing it as a
/// collection element (`[...]`). Returns [code] unchanged when [oldId] does not
/// appear or produces no free-reference edits.
String renameDartExpression(String code, String oldId, String newId) {
  if (oldId.isEmpty || oldId == newId || !code.contains(oldId)) return code;
  final fnName = oldId == '__h2f_expr__' ? '__h2f_expr2__' : '__h2f_expr__';
  final exprPrefix = 'Object? $fnName() => (\n';
  const exprSuffix = '\n);';
  final exprWrapped = '$exprPrefix$code$exprSuffix';
  final exprParsed = parseString(content: exprWrapped, throwIfDiagnostics: false);
  if (exprParsed.errors.isEmpty) {
    return _applyRenames(
      code: code,
      unit: exprParsed.unit,
      baseOffset: exprPrefix.length,
      endOffset: exprPrefix.length + code.length,
      oldId: oldId,
      newId: newId,
    );
  }
  final elemPrefix = 'Object? $fnName() => [\n';
  const elemSuffix = '\n];';
  final elemWrapped = '$elemPrefix$code$elemSuffix';
  final elemParsed = parseString(content: elemWrapped, throwIfDiagnostics: false);
  if (elemParsed.errors.isEmpty) {
    return _applyRenames(
      code: code,
      unit: elemParsed.unit,
      baseOffset: elemPrefix.length,
      endOffset: elemPrefix.length + code.length,
      oldId: oldId,
      newId: newId,
    );
  }
  // Best-effort even on partial syntax using the expression parse tree.
  return _applyRenames(
    code: code,
    unit: exprParsed.unit,
    baseOffset: exprPrefix.length,
    endOffset: exprPrefix.length + code.length,
    oldId: oldId,
    newId: newId,
  );
}

/// Returns whether Dart expression or statement-block snippet [code] contains a
/// free value reference to identifier [name], parsed with `package:analyzer`.
///
/// Ignores comments, string literals (unless interpolated via `$name`/`${name}`),
/// member accesses (`.name`), named-argument / record-field labels, and shadowed
/// local declarations, while accurately detecting map keys (`{b: 1, name: 2}`),
/// ternary arms, and string interpolations.
bool dartExprRefsIdentifier(String code, String name) {
  if (name.isEmpty || !code.contains(name)) return false;
  final fnName = name == '__h2f_ref__' ? '__h2f_ref2__' : '__h2f_ref__';
  for (final (prefix, suffix) in [
    ('Object? $fnName() => (\n', '\n);'),
    ('Object? $fnName() {\n', '\n}'),
    ('Object? $fnName() {\n', ';\n}'),
    ('Object? $fnName() => [\n', '\n];'),
  ]) {
    final parsed = parseString(content: '$prefix$code$suffix', throwIfDiagnostics: false);
    if (parsed.errors.isEmpty) {
      final collector = _FreeVarRenamer(
        oldId: name,
        newId: name,
        baseOffset: prefix.length,
        endOffset: prefix.length + code.length,
      );
      parsed.unit.accept(collector);
      return collector.edits.isNotEmpty;
    }
  }
  return true;
}

/// Scope-aware alpha-renaming of free references to [oldId] into [newId] inside
/// a postfix expression suffix [suffix] (e.g. `.foo`, `[i]`, `.bar(i)`,
/// `..x = i`), parsed as `<sentinel>$suffix`.
String renameDartSuffix(String suffix, String oldId, String newId) {
  if (oldId.isEmpty || oldId == newId || !suffix.contains(oldId)) return suffix;
  final fnName = oldId == '__h2f_expr__' ? '__h2f_expr2__' : '__h2f_expr__';
  final recv = oldId == '__h2f_recv__' ? '__h2f_recv2__' : '__h2f_recv__';
  final prefix = 'Object? $fnName() => (\n$recv';
  const trailer = '\n);';
  final wrapped = '$prefix$suffix$trailer';
  final parsed = parseString(content: wrapped, throwIfDiagnostics: false);
  return _applyRenames(
    code: suffix,
    unit: parsed.unit,
    baseOffset: prefix.length,
    endOffset: prefix.length + suffix.length,
    oldId: oldId,
    newId: newId,
  );
}

typedef _TextEdit = ({int start, int end, String replacement});

String _applyRenames({
  required String code,
  required CompilationUnit unit,
  required int baseOffset,
  required int endOffset,
  required String oldId,
  required String newId,
}) {
  final visitor = _FreeVarRenamer(
    oldId: oldId,
    newId: newId,
    baseOffset: baseOffset,
    endOffset: endOffset,
  );
  unit.accept(visitor);
  final edits = visitor.edits;
  if (edits.isEmpty) return code;
  edits.sort((a, b) {
    final c = a.start.compareTo(b.start);
    return c != 0 ? c : a.end.compareTo(b.end);
  });
  final out = StringBuffer();
  var cursor = 0;
  for (final e in edits) {
    final s = e.start - baseOffset;
    final end = e.end - baseOffset;
    if (s < cursor || s < 0 || end > code.length || end < s) continue;
    out.write(code.substring(cursor, s));
    out.write(e.replacement);
    cursor = end;
  }
  out.write(code.substring(cursor));
  return out.toString();
}

bool _patternDeclares(DartPattern pattern, String name) {
  final finder = _PatternDeclFinder(name);
  pattern.accept(finder);
  return finder.found;
}

final class _PatternDeclFinder extends RecursiveAstVisitor<void> {
  _PatternDeclFinder(this.name);

  final String name;
  bool found = false;

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) {
    if (node.name.lexeme == name) found = true;
  }
}

bool _statementsDeclare(List<Statement> statements, String name) {
  for (final raw in statements) {
    Statement s = raw;
    while (s is LabeledStatement) {
      s = s.statement;
    }
    switch (s) {
      case VariableDeclarationStatement v:
        if (v.variables.variables.any((d) => d.name.lexeme == name)) return true;
      case PatternVariableDeclarationStatement p:
        if (_patternDeclares(p.declaration.pattern, name)) return true;
      case FunctionDeclarationStatement f:
        if (f.functionDeclaration.name.lexeme == name) return true;
      default:
        break;
    }
  }
  return false;
}

final class _FreeVarRenamer extends RecursiveAstVisitor<void> {
  _FreeVarRenamer({
    required this.oldId,
    required this.newId,
    required this.baseOffset,
    required this.endOffset,
  });

  final String oldId;
  final String newId;
  final int baseOffset;
  final int endOffset;
  final List<_TextEdit> edits = [];

  void _record(int start, int end, String replacement) {
    if (start >= baseOffset && end <= endOffset) {
      edits.add((start: start, end: end, replacement: replacement));
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == oldId) {
      _record(node.offset, node.end, newId);
    }
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) {
    if (node.name.lexeme != oldId) return;
    // Unwrap unary pattern wrappers (`CastPattern`, `NullAssertPattern`,
    // `NullCheckPattern`, `ParenthesizedPattern`) matching Dart's
    // `PatternField.effectiveName` / `DartPattern.variablePattern` rules so
    // shorthand assignments like `(:width as int)`, `(:width!)`, and
    // `(:(width))` keep the inferred field name explicit when renamed.
    AstNode? ancestor = node.parent;
    while (ancestor is CastPattern ||
        ancestor is NullAssertPattern ||
        ancestor is NullCheckPattern ||
        ancestor is ParenthesizedPattern) {
      ancestor = ancestor?.parent;
    }
    if (ancestor is PatternField && ancestor.name != null && ancestor.name!.name == null) {
      final colonOffset = ancestor.name!.colon.offset;
      if (colonOffset + 1 == node.name.offset) {
        _record(colonOffset, node.name.end, '$oldId: $newId');
        return;
      }
      _record(colonOffset, colonOffset, oldId);
    }
    _record(node.name.offset, node.name.end, newId);
  }

  // Non-variable identifier positions: skip property/member names, type
  // annotations, constructors, labels, symbols, annotations, and comments.
  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    node.prefix.accept(this);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    node.target?.accept(this);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    node.target?.accept(this);
    if (node.target == null && !node.isCascaded) {
      node.methodName.accept(this);
    }
    node.argumentList.accept(this);
  }

  @override
  void visitDotShorthandPropertyAccess(DotShorthandPropertyAccess node) {}

  @override
  void visitDotShorthandInvocation(DotShorthandInvocation node) {
    node.argumentList.accept(this);
  }

  @override
  void visitDotShorthandConstructorInvocation(DotShorthandConstructorInvocation node) {
    node.argumentList.accept(this);
  }

  @override
  void visitExtensionOverride(ExtensionOverride node) {
    node.argumentList.accept(this);
  }

  @override
  void visitConstructorName(ConstructorName node) {}

  @override
  void visitConstructorSelector(ConstructorSelector node) {}

  @override
  void visitNamedType(NamedType node) {}

  @override
  void visitGenericFunctionType(GenericFunctionType node) {}

  @override
  void visitRecordTypeAnnotation(RecordTypeAnnotation node) {}

  @override
  void visitTypeArgumentList(TypeArgumentList node) {}

  @override
  void visitTypeParameterList(TypeParameterList node) {}

  @override
  void visitFunctionTypedFormalParameterSuffix(FunctionTypedFormalParameterSuffix node) {}

  @override
  void visitSymbolLiteral(SymbolLiteral node) {}

  @override
  void visitLabel(Label node) {}

  @override
  void visitLabeledStatement(LabeledStatement node) {
    node.statement.accept(this);
  }

  @override
  void visitBreakStatement(BreakStatement node) {}

  @override
  void visitContinueStatement(ContinueStatement node) {}

  @override
  void visitAnnotation(Annotation node) {}

  @override
  void visitComment(Comment node) {}

  @override
  void visitCommentReference(CommentReference node) {}

  // Lexical scope-introducing constructs:
  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.name.lexeme == oldId) return;
    node.functionExpression.accept(this);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    if (node.typeParameters?.typeParameters.any((t) => t.name.lexeme == oldId) ?? false) return;
    final params = node.parameters?.parameters;
    if (params != null) {
      for (final p in params) {
        p.defaultClause?.accept(this);
      }
      if (params.any((p) => p.name?.lexeme == oldId)) return;
    }
    node.body.accept(this);
  }

  @override
  void visitBlock(Block node) {
    if (_statementsDeclare(node.statements, oldId)) return;
    for (final s in node.statements) {
      s.accept(this);
    }
  }

  void _visitForLoop(ForLoopParts parts, AstNode body) {
    switch (parts) {
      case ForPartsWithDeclarations p:
        if (p.variables.variables.any((v) => v.name.lexeme == oldId)) return;
        p.accept(this);
        body.accept(this);
      case ForPartsWithPattern p:
        if (_patternDeclares(p.variables.pattern, oldId)) return;
        p.accept(this);
        body.accept(this);
      case ForPartsWithExpression p:
        p.accept(this);
        body.accept(this);
      case ForEachPartsWithDeclaration p:
        p.iterable.accept(this);
        if (p.loopVariable.name.lexeme != oldId) {
          body.accept(this);
        }
      case ForEachPartsWithPattern p:
        p.iterable.accept(this);
        p.pattern.accept(this);
        if (!_patternDeclares(p.pattern, oldId)) {
          body.accept(this);
        }
      case ForEachPartsWithIdentifier p:
        p.identifier.accept(this);
        p.iterable.accept(this);
        body.accept(this);
    }
  }

  @override
  void visitForStatement(ForStatement node) {
    _visitForLoop(node.forLoopParts, node.body);
  }

  @override
  void visitForElement(ForElement node) {
    _visitForLoop(node.forLoopParts, node.body);
  }

  @override
  void visitIfStatement(IfStatement node) {
    node.expression.accept(this);
    final cc = node.caseClause;
    if (cc != null) {
      cc.guardedPattern.pattern.accept(this);
      if (!_patternDeclares(cc.guardedPattern.pattern, oldId)) {
        cc.guardedPattern.whenClause?.accept(this);
        node.thenStatement.accept(this);
      }
    } else {
      node.thenStatement.accept(this);
    }
    node.elseStatement?.accept(this);
  }

  @override
  void visitIfElement(IfElement node) {
    node.expression.accept(this);
    final cc = node.caseClause;
    if (cc != null) {
      cc.guardedPattern.pattern.accept(this);
      if (!_patternDeclares(cc.guardedPattern.pattern, oldId)) {
        cc.guardedPattern.whenClause?.accept(this);
        node.thenElement.accept(this);
      }
    } else {
      node.thenElement.accept(this);
    }
    node.elseElement?.accept(this);
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    node.expression.accept(this);
    for (final c in node.cases) {
      c.guardedPattern.pattern.accept(this);
      if (!_patternDeclares(c.guardedPattern.pattern, oldId)) {
        c.guardedPattern.whenClause?.accept(this);
        c.expression.accept(this);
      }
    }
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    node.expression.accept(this);
    var sharedShadows = false;
    for (final member in node.members) {
      switch (member) {
        case SwitchPatternCase c:
          c.guardedPattern.pattern.accept(this);
          final patShadows = _patternDeclares(c.guardedPattern.pattern, oldId);
          if (!patShadows) {
            c.guardedPattern.whenClause?.accept(this);
          }
          if (patShadows) sharedShadows = true;
        case SwitchCase c:
          c.expression.accept(this);
        case SwitchDefault _:
          break;
      }
      if (member.statements.isNotEmpty) {
        if (!sharedShadows && !_statementsDeclare(member.statements, oldId)) {
          for (final s in member.statements) {
            s.accept(this);
          }
        }
        sharedShadows = false;
      }
    }
  }

  @override
  void visitCatchClause(CatchClause node) {
    final shadows =
        node.exceptionParameter?.name.lexeme == oldId || node.stackTraceParameter?.name.lexeme == oldId;
    if (!shadows) {
      node.body.accept(this);
    }
  }
}
