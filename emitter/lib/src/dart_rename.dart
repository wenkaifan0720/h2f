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

/// Returns whether Dart compilation unit [unitSource] contains a free value
/// reference to any identifier in [names], parsed with `package:analyzer`.
///
/// Respects top-level declarations, class members, constructor/method/closure
/// parameters, local variables, named-argument / record-field labels, member
/// accesses (`.name`), types, strings (except interpolations), and comments.
/// Falls back conservatively to a word-boundary scan if [unitSource] fails to
/// parse cleanly.
bool dartUnitRefsAnyIdentifier(String unitSource, Set<String> names) {
  if (names.isEmpty) return false;
  final candidates = <String>{
    for (final n in names)
      if (n.isNotEmpty && unitSource.contains(n)) n,
  };
  if (candidates.isEmpty) return false;
  final parsed = parseString(content: unitSource, throwIfDiagnostics: false);
  if (parsed.errors.isEmpty) {
    final finder = _UnitFreeRefFinder(candidates);
    parsed.unit.accept(finder);
    return finder.found;
  }
  return candidates.any((n) => RegExp('(?<![.\\w])${RegExp.escape(n)}\\b').hasMatch(unitSource));
}

/// Conservatively returns `true` ONLY when Dart boolean expressions [rawA] and
/// [rawB] are proven mutually exclusive (can never evaluate to `true` at the
/// same time), parsed with `package:analyzer` so operator precedence (`!` vs
/// `&&` vs `||` vs `?:`) is always exact.
bool dartBoolExprsDisjoint(
  String rawA,
  String rawB, {
  required double? Function(String) resolveThreshold,
}) {
  Expression? parseBoolExpr(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = parseString(content: 'bool __h2f_cond__() => (\n$trimmed\n);', throwIfDiagnostics: false);
    if (parsed.errors.isNotEmpty) return null;
    final decl = parsed.unit.declarations.firstOrNull;
    if (decl is! FunctionDeclaration) return null;
    final body = decl.functionExpression.body;
    if (body is! ExpressionFunctionBody) return null;
    return body.expression;
  }

  Expression unwrap(Expression e) {
    var cur = e;
    while (cur is ParenthesizedExpression) {
      cur = cur.expression;
    }
    return cur;
  }

  late bool Function(Expression) isPureBoolExpr;
  late bool Function(Expression) isPureValueExpr;

  bool isPureEmitterCall(MethodInvocation m, {required bool boolOnly}) {
    if (m.isCascaded) return false;
    final args = m.argumentList.arguments;
    if (args.any((a) => a is! Expression || !isPureValueExpr(a))) return false;
    final name = m.methodName.name;
    final target = m.target;
    if (target == null) {
      return name == 'identical' && args.length == 2;
    }
    final tSrc = unwrap(target).toSource();
    if (!boolOnly && tSrc == 'MediaQuery' && name == 'sizeOf' && args.length == 1) return true;
    if (tSrc == 'context' && name == 'isOn' && args.length == 1) return true;
    if ((name == 'contains' || name == 'startsWith' || name == 'endsWith') &&
        args.length == 1 &&
        isPureValueExpr(target)) {
      return true;
    }
    return false;
  }

  isPureValueExpr = (Expression raw) {
    final e = unwrap(raw);
    return switch (e) {
      BooleanLiteral _ || IntegerLiteral _ || DoubleLiteral _ || NullLiteral _ || SimpleStringLiteral _ => true,
      StringInterpolation si => si.elements.every((el) => el is! InterpolationExpression || isPureValueExpr(el.expression)),
      SimpleIdentifier _ || PrefixedIdentifier _ => true,
      PropertyAccess p => !p.isCascaded && (p.target == null || isPureValueExpr(p.target!)),
      IndexExpression idx =>
        !idx.isCascaded && (idx.target == null || isPureValueExpr(idx.target!)) && isPureValueExpr(idx.index),
      PrefixExpression p =>
        (p.operator.lexeme == '!' && isPureBoolExpr(p.operand)) ||
            ((p.operator.lexeme == '-' || p.operator.lexeme == '~') && isPureValueExpr(p.operand)),
      BinaryExpression b =>
        const {
              '+',
              '-',
              '*',
              '/',
              '~/',
              '%',
              '<<',
              '>>',
              '>>>',
              '&',
              '|',
              '^',
              '==',
              '!=',
              '<',
              '<=',
              '>',
              '>=',
              '??',
            }.contains(b.operator.lexeme) &&
            isPureValueExpr(b.leftOperand) &&
            isPureValueExpr(b.rightOperand) ||
            ((b.operator.lexeme == '&&' || b.operator.lexeme == '||') &&
                isPureBoolExpr(b.leftOperand) &&
                isPureBoolExpr(b.rightOperand)),
      ConditionalExpression c =>
        isPureBoolExpr(c.condition) && isPureValueExpr(c.thenExpression) && isPureValueExpr(c.elseExpression),
      MethodInvocation m => isPureEmitterCall(m, boolOnly: false),
      _ => false,
    };
  };

  isPureBoolExpr = (Expression raw) {
    final e = unwrap(raw);
    return switch (e) {
      BooleanLiteral _ => true,
      SimpleIdentifier _ || PrefixedIdentifier _ => true,
      PropertyAccess p => !p.isCascaded && (p.target == null || isPureValueExpr(p.target!)),
      IndexExpression idx =>
        !idx.isCascaded && (idx.target == null || isPureValueExpr(idx.target!)) && isPureValueExpr(idx.index),
      PrefixExpression p => p.operator.lexeme == '!' && isPureBoolExpr(p.operand),
      BinaryExpression b =>
        ((b.operator.lexeme == '&&' || b.operator.lexeme == '||') &&
                isPureBoolExpr(b.leftOperand) &&
                isPureBoolExpr(b.rightOperand)) ||
            (const {'==', '!=', '<', '<=', '>', '>='}.contains(b.operator.lexeme) &&
                isPureValueExpr(b.leftOperand) &&
                isPureValueExpr(b.rightOperand)),
      ConditionalExpression c =>
        isPureBoolExpr(c.condition) && isPureBoolExpr(c.thenExpression) && isPureBoolExpr(c.elseExpression),
      MethodInvocation m => isPureEmitterCall(m, boolOnly: true),
      _ => false,
    };
  };

  bool sameExpr(Expression a, Expression b) => unwrap(a).toSource() == unwrap(b).toSource();

  bool atomsOpposite(Expression rawA, Expression rawB) {
    final a = unwrap(rawA);
    final b = unwrap(rawB);
    if (a is PrefixExpression && a.operator.lexeme == '!' && sameExpr(a.operand, b) && isPureBoolExpr(b)) return true;
    if (b is PrefixExpression && b.operator.lexeme == '!' && sameExpr(b.operand, a) && isPureBoolExpr(a)) return true;
    return false;
  }

  void collectBinary(Expression e, String op, List<Expression> out) {
    final u = unwrap(e);
    if (u is BinaryExpression && u.operator.lexeme == op) {
      collectBinary(u.leftOperand, op, out);
      collectBinary(u.rightOperand, op, out);
    } else {
      out.add(u);
    }
  }

  bool isWidthExpr(String src) =>
      src == 'width' || src == 'context.w' || src == 'MediaQuery.sizeOf(context).width';

  ({double lo, bool loIncl, double hi, bool hiIncl})? parseWidthInterval(List<Expression> conjuncts) {
    var lo = double.negativeInfinity;
    var loIncl = false;
    var hi = double.infinity;
    var hiIncl = false;
    var any = false;
    for (final rawPart in conjuncts) {
      final part = unwrap(rawPart);
      if (part is! BinaryExpression) continue;
      var op = part.operator.lexeme;
      if (op != '<' && op != '<=' && op != '>' && op != '>=') continue;
      final leftSrc = unwrap(part.leftOperand).toSource();
      final rightSrc = unwrap(part.rightOperand).toSource();
      double? thr;
      if (isWidthExpr(leftSrc)) {
        thr = resolveThreshold(rightSrc);
      } else if (isWidthExpr(rightSrc)) {
        thr = resolveThreshold(leftSrc);
        op = switch (op) {
          '<' => '>',
          '<=' => '>=',
          '>' => '<',
          '>=' => '<=',
          _ => op,
        };
      }
      if (thr == null) continue;
      any = true;
      switch (op) {
        case '>=':
          if (thr > lo) {
            lo = thr;
            loIncl = true;
          }
        case '>':
          if (thr > lo || (thr == lo && loIncl)) {
            lo = thr;
            loIncl = false;
          }
        case '<=':
          if (thr < hi) {
            hi = thr;
            hiIncl = true;
          }
        case '<':
          if (thr < hi || (thr == hi && hiIncl)) {
            hi = thr;
            hiIncl = false;
          }
      }
    }
    return any ? (lo: lo, loIncl: loIncl, hi: hi, hiIncl: hiIncl) : null;
  }

  bool intervalsDisjoint(
    ({double lo, bool loIncl, double hi, bool hiIncl}) a,
    ({double lo, bool loIncl, double hi, bool hiIncl}) b,
  ) {
    if (a.lo > a.hi || (a.lo == a.hi && (!a.loIncl || !a.hiIncl))) return true;
    if (b.lo > b.hi || (b.lo == b.hi && (!b.loIncl || !b.hiIncl))) return true;
    if (a.hi < b.lo || (a.hi == b.lo && (!a.hiIncl || !b.loIncl))) return true;
    if (b.hi < a.lo || (b.hi == a.lo && (!b.hiIncl || !a.loIncl))) return true;
    return false;
  }

  bool disjoint(Expression rawX, Expression rawY) {
    final a = unwrap(rawX);
    final b = unwrap(rawY);
    if (atomsOpposite(a, b)) return true;

    final aOrs = <Expression>[];
    collectBinary(a, '||', aOrs);
    if (aOrs.length > 1) {
      return aOrs.every((part) => disjoint(part, b));
    }
    final bOrs = <Expression>[];
    collectBinary(b, '||', bOrs);
    if (bOrs.length > 1) {
      return bOrs.every((part) => disjoint(a, part));
    }

    final aAnds = <Expression>[];
    collectBinary(a, '&&', aAnds);
    final bAnds = <Expression>[];
    collectBinary(b, '&&', bAnds);
    for (final ac in aAnds) {
      for (final bc in bAnds) {
        if (atomsOpposite(ac, bc)) return true;
      }
    }
    final ia = parseWidthInterval(aAnds);
    final ib = parseWidthInterval(bAnds);
    if (ia != null && ib != null && intervalsDisjoint(ia, ib)) return true;
    return false;
  }

  final exprA = parseBoolExpr(rawA);
  final exprB = parseBoolExpr(rawB);
  if (exprA == null || exprB == null) return false;
  if (!isPureBoolExpr(exprA) || !isPureBoolExpr(exprB)) return false;
  return disjoint(exprA, exprB);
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

void _collectPatternDeclNames(DartPattern pattern, Set<String> out) {
  final finder = _AllPatternDeclCollector(out);
  pattern.accept(finder);
}

final class _AllPatternDeclCollector extends RecursiveAstVisitor<void> {
  _AllPatternDeclCollector(this.out);

  final Set<String> out;

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) {
    out.add(node.name.lexeme);
  }
}

final class _UnitFreeRefFinder extends RecursiveAstVisitor<void> {
  _UnitFreeRefFinder(this.targets);

  final Set<String> targets;
  final List<Set<String>> _scopes = [];
  bool found = false;

  bool _isBound(String name) {
    for (var i = _scopes.length - 1; i >= 0; i--) {
      if (_scopes[i].contains(name)) return true;
    }
    return false;
  }

  void _withScope(Set<String> names, void Function() fn) {
    if (names.isEmpty) {
      fn();
      return;
    }
    _scopes.add(names);
    try {
      fn();
    } finally {
      _scopes.removeLast();
    }
  }

  final Map<String, Set<String>> _typeMembers = {};
  final Map<String, List<String>> _typeSupers = {};

  void _visitMetadata(NodeList<Annotation> metadata) {
    for (final a in metadata) {
      if (found) return;
      a.accept(this);
    }
  }

  Set<String> _collectClassMemberNames(ClassBody body) {
    final out = <String>{};
    if (body case final BlockClassBody b) {
      for (final m in b.members) {
        switch (m) {
          case FieldDeclaration f:
            for (final v in f.fields.variables) {
              out.add(v.name.lexeme);
            }
          case MethodDeclaration md:
            out.add(md.name.lexeme);
          default:
            break;
        }
      }
    }
    return out;
  }

  void _addInheritedMembers(String typeName, Set<String> into, Set<String> seen) {
    if (!seen.add(typeName)) return;
    if (_typeMembers[typeName] case final own?) into.addAll(own);
    for (final sup in _typeSupers[typeName] ?? const <String>[]) {
      _addInheritedMembers(sup, into, seen);
    }
  }

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final top = <String>{};
    for (final d in node.directives) {
      if (d is ImportDirective && d.prefix != null) {
        top.add(d.prefix!.name);
      }
    }
    for (final d in node.declarations) {
      switch (d) {
        case ClassDeclaration c:
          final name = c.namePart.typeName.lexeme;
          top.add(name);
          _typeMembers[name] = _collectClassMemberNames(c.body);
          final supers = <String>[];
          if (c.extendsClause case final ext?) supers.add(ext.superclass.name.lexeme);
          if (c.withClause case final w?) {
            for (final t in w.mixinTypes) {
              supers.add(t.name.lexeme);
            }
          }
          if (c.implementsClause case final imp?) {
            for (final t in imp.interfaces) {
              supers.add(t.name.lexeme);
            }
          }
          _typeSupers[name] = supers;
        case MixinDeclaration m:
          final name = m.name.lexeme;
          top.add(name);
          _typeMembers[name] = _collectClassMemberNames(m.body);
          final supers = <String>[];
          if (m.onClause case final on?) {
            for (final t in on.superclassConstraints) {
              supers.add(t.name.lexeme);
            }
          }
          if (m.implementsClause case final imp?) {
            for (final t in imp.interfaces) {
              supers.add(t.name.lexeme);
            }
          }
          _typeSupers[name] = supers;
        case EnumDeclaration e:
          top.add(e.namePart.typeName.lexeme);
        case ExtensionDeclaration ext:
          if (ext.name case final tok?) top.add(tok.lexeme);
        case FunctionDeclaration f:
          top.add(f.name.lexeme);
        case TopLevelVariableDeclaration v:
          for (final vd in v.variables.variables) {
            top.add(vd.name.lexeme);
          }
        case GenericTypeAlias t:
          top.add(t.name.lexeme);
        case FunctionTypeAlias t:
          top.add(t.name.lexeme);
        default:
          break;
      }
    }
    _withScope(top, () {
      for (final d in node.directives) {
        if (found) return;
        _visitMetadata(d.metadata);
      }
      for (final d in node.declarations) {
        if (found) return;
        d.accept(this);
      }
    });
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final classScope = <String>{};
    if (node.namePart.typeParameters case final tp?) {
      for (final p in tp.typeParameters) {
        classScope.add(p.name.lexeme);
      }
    }
    _addInheritedMembers(node.namePart.typeName.lexeme, classScope, <String>{});
    final members = switch (node.body) {
      final BlockClassBody b => b.members,
      _ => const <ClassMember>[],
    };
    _withScope(classScope, () {
      for (final m in members) {
        if (found) return;
        m.accept(this);
      }
    });
  }

  @override
  void visitMixinDeclaration(MixinDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final scope = <String>{};
    if (node.typeParameters case final tp?) {
      for (final p in tp.typeParameters) {
        scope.add(p.name.lexeme);
      }
    }
    _addInheritedMembers(node.name.lexeme, scope, <String>{});
    final members = switch (node.body) {
      final BlockClassBody b => b.members,
      _ => const <ClassMember>[],
    };
    _withScope(scope, () {
      for (final m in members) {
        if (found) return;
        m.accept(this);
      }
    });
  }

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final scope = <String>{};
    if (node.namePart.typeParameters case final tp?) {
      for (final p in tp.typeParameters) {
        scope.add(p.name.lexeme);
      }
    }
    if (node.implementsClause case final imp?) {
      for (final t in imp.interfaces) {
        _addInheritedMembers(t.name.lexeme, scope, <String>{});
      }
    }
    if (node.body case final BlockEnumBody b) {
      for (final c in b.constants) {
        scope.add(c.name.lexeme);
      }
      for (final m in b.members) {
        switch (m) {
          case FieldDeclaration f:
            for (final v in f.fields.variables) {
              scope.add(v.name.lexeme);
            }
          case MethodDeclaration md:
            scope.add(md.name.lexeme);
          default:
            break;
        }
      }
      _withScope(scope, () {
        for (final c in b.constants) {
          if (found) return;
          _visitMetadata(c.metadata);
          if (found) return;
          c.arguments?.argumentList.accept(this);
        }
        for (final m in b.members) {
          if (found) return;
          m.accept(this);
        }
      });
    }
  }

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final scope = <String>{};
    if (node.typeParameters case final tp?) {
      for (final p in tp.typeParameters) {
        scope.add(p.name.lexeme);
      }
    }
    scope.addAll(_collectClassMemberNames(node.body));
    final members = switch (node.body) {
      final BlockClassBody b => b.members,
      _ => const <ClassMember>[],
    };
    _withScope(scope, () {
      for (final m in members) {
        if (found) return;
        m.accept(this);
      }
    });
  }

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    _visitMetadata(node.metadata);
    for (final v in node.fields.variables) {
      if (found) return;
      v.initializer?.accept(this);
    }
  }

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) {
    _visitMetadata(node.metadata);
    for (final v in node.variables.variables) {
      if (found) return;
      v.initializer?.accept(this);
    }
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final paramNames = <String>{};
    for (final p in node.parameters.parameters) {
      p.defaultClause?.accept(this);
      if (found) return;
      if (p.name case final tok?) paramNames.add(tok.lexeme);
    }
    _withScope(paramNames, () {
      for (final init in node.initializers) {
        if (found) return;
        init.accept(this);
      }
      if (!found) node.body.accept(this);
    });
  }

  @override
  void visitConstructorFieldInitializer(ConstructorFieldInitializer node) {
    node.expression.accept(this);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final scope = <String>{};
    if (node.typeParameters case final tp?) {
      for (final p in tp.typeParameters) {
        scope.add(p.name.lexeme);
      }
    }
    if (node.parameters case final pl?) {
      for (final p in pl.parameters) {
        p.defaultClause?.accept(this);
        if (found) return;
        if (p.name case final tok?) scope.add(tok.lexeme);
      }
    }
    _withScope(scope, () => node.body.accept(this));
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    node.functionExpression.accept(this);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    if (found) return;
    final scope = <String>{};
    if (node.typeParameters case final tp?) {
      for (final p in tp.typeParameters) {
        scope.add(p.name.lexeme);
      }
    }
    if (node.parameters case final pl?) {
      for (final p in pl.parameters) {
        p.defaultClause?.accept(this);
        if (found) return;
        if (p.name case final tok?) scope.add(tok.lexeme);
      }
    }
    _withScope(scope, () => node.body.accept(this));
  }

  @override
  void visitBlock(Block node) {
    if (found) return;
    final local = <String>{};
    for (final raw in node.statements) {
      Statement s = raw;
      while (s is LabeledStatement) {
        s = s.statement;
      }
      switch (s) {
        case VariableDeclarationStatement v:
          for (final vd in v.variables.variables) {
            local.add(vd.name.lexeme);
          }
        case PatternVariableDeclarationStatement p:
          _collectPatternDeclNames(p.declaration.pattern, local);
        case FunctionDeclarationStatement f:
          local.add(f.functionDeclaration.name.lexeme);
        default:
          break;
      }
    }
    _withScope(local, () {
      for (final s in node.statements) {
        if (found) return;
        s.accept(this);
      }
    });
  }

  void _visitForLoop(ForLoopParts parts, AstNode body) {
    if (found) return;
    switch (parts) {
      case ForPartsWithDeclarations p:
        final local = <String>{for (final v in p.variables.variables) v.name.lexeme};
        _withScope(local, () {
          p.accept(this);
          if (!found) body.accept(this);
        });
      case ForPartsWithPattern p:
        final local = <String>{};
        _collectPatternDeclNames(p.variables.pattern, local);
        _withScope(local, () {
          p.accept(this);
          if (!found) body.accept(this);
        });
      case ForPartsWithExpression p:
        p.accept(this);
        if (!found) body.accept(this);
      case ForEachPartsWithDeclaration p:
        p.iterable.accept(this);
        if (!found) _withScope({p.loopVariable.name.lexeme}, () => body.accept(this));
      case ForEachPartsWithPattern p:
        p.iterable.accept(this);
        final local = <String>{};
        _collectPatternDeclNames(p.pattern, local);
        if (!found) _withScope(local, () => body.accept(this));
      case ForEachPartsWithIdentifier p:
        p.identifier.accept(this);
        if (!found) p.iterable.accept(this);
        if (!found) body.accept(this);
    }
  }

  @override
  void visitForStatement(ForStatement node) => _visitForLoop(node.forLoopParts, node.body);

  @override
  void visitForElement(ForElement node) => _visitForLoop(node.forLoopParts, node.body);

  @override
  void visitIfStatement(IfStatement node) {
    if (found) return;
    node.expression.accept(this);
    if (found) return;
    if (node.caseClause case final cc?) {
      cc.guardedPattern.pattern.accept(this);
      final local = <String>{};
      _collectPatternDeclNames(cc.guardedPattern.pattern, local);
      _withScope(local, () {
        cc.guardedPattern.whenClause?.accept(this);
        if (!found) node.thenStatement.accept(this);
      });
    } else {
      node.thenStatement.accept(this);
    }
    if (!found) node.elseStatement?.accept(this);
  }

  @override
  void visitIfElement(IfElement node) {
    if (found) return;
    node.expression.accept(this);
    if (found) return;
    if (node.caseClause case final cc?) {
      cc.guardedPattern.pattern.accept(this);
      final local = <String>{};
      _collectPatternDeclNames(cc.guardedPattern.pattern, local);
      _withScope(local, () {
        cc.guardedPattern.whenClause?.accept(this);
        if (!found) node.thenElement.accept(this);
      });
    } else {
      node.thenElement.accept(this);
    }
    if (!found) node.elseElement?.accept(this);
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    if (found) return;
    node.expression.accept(this);
    for (final c in node.cases) {
      if (found) return;
      c.guardedPattern.pattern.accept(this);
      final local = <String>{};
      _collectPatternDeclNames(c.guardedPattern.pattern, local);
      _withScope(local, () {
        c.guardedPattern.whenClause?.accept(this);
        if (!found) c.expression.accept(this);
      });
    }
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    if (found) return;
    node.expression.accept(this);
    final shared = <String>{};
    for (final member in node.members) {
      if (found) return;
      switch (member) {
        case SwitchPatternCase c:
          c.guardedPattern.pattern.accept(this);
          final local = <String>{};
          _collectPatternDeclNames(c.guardedPattern.pattern, local);
          shared.addAll(local);
          _withScope(local, () => c.guardedPattern.whenClause?.accept(this));
        case SwitchCase c:
          c.expression.accept(this);
        case SwitchDefault _:
          break;
      }
      if (member.statements.isNotEmpty) {
        final local = <String>{...shared};
        for (final raw in member.statements) {
          Statement s = raw;
          while (s is LabeledStatement) {
            s = s.statement;
          }
          if (s is VariableDeclarationStatement) {
            for (final vd in s.variables.variables) {
              local.add(vd.name.lexeme);
            }
          } else if (s is PatternVariableDeclarationStatement) {
            _collectPatternDeclNames(s.declaration.pattern, local);
          } else if (s is FunctionDeclarationStatement) {
            local.add(s.functionDeclaration.name.lexeme);
          }
        }
        _withScope(local, () {
          for (final s in member.statements) {
            if (found) return;
            s.accept(this);
          }
        });
        shared.clear();
      }
    }
  }

  @override
  void visitCatchClause(CatchClause node) {
    if (found) return;
    final local = <String>{
      if (node.exceptionParameter case final e?) e.name.lexeme,
      if (node.stackTraceParameter case final st?) st.name.lexeme,
    };
    _withScope(local, () => node.body.accept(this));
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (found) return;
    final name = node.name;
    if (targets.contains(name) && !_isBound(name)) {
      found = true;
    }
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) {
    if (found) return;
    final name = node.name.lexeme;
    if (targets.contains(name) && !_isBound(name)) {
      found = true;
    }
  }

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
    if (!found && node.target == null && !node.isCascaded) {
      node.methodName.accept(this);
    }
    if (!found) node.argumentList.accept(this);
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
  void visitAnnotation(Annotation node) {
    if (found) return;
    if (node.arguments case final args?) {
      args.accept(this);
    } else if (node.constructorName == null) {
      node.name.accept(this);
    }
  }

  @override
  void visitComment(Comment node) {}

  @override
  void visitCommentReference(CommentReference node) {}
}
