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

/// Collects all Dart identifiers referenced in executable code inside [code]
/// (including string interpolations such as `'${_Sk.label}'` and `'$_Sk'`, type
/// annotations, variable/class/function declarations, and expressions), while
/// excluding plain string literal text, raw strings (`r'$_Sk'`), and comments.
///
/// Falls back conservatively to a word scan if [code] fails to parse cleanly in
/// all modes so callers never miss a conflicting identifier.
Set<String> dartCodeReferencedIdentifiers(String code) {
  if (code.trim().isEmpty) return const {};
  final fnName = code.contains('__h2f_id__') ? '__h2f_id2__' : '__h2f_id__';
  for (final (prefix, suffix) in [
    ('Object? $fnName() => (\n', '\n);'),
    ('Object? $fnName() => [\n', '\n];'),
    ('void $fnName() {\n', '\n}'),
    ('', ''),
  ]) {
    final parsed = parseString(content: '$prefix$code$suffix', throwIfDiagnostics: false);
    if (parsed.errors.isEmpty) {
      final out = <String>{};
      parsed.unit.accept(_AllIdentCollector(out));
      out.remove(fnName);
      return out;
    }
  }
  return {for (final m in RegExp(r'\b[A-Za-z_]\w*\b').allMatches(code)) m[0]!};
}

/// Returns whether Dart snippet [code] (unit, expression, collection element,
/// or statements) has an unshadowed `BuildContext` property read `context.<prop>`
/// for any name in [props].
///
/// Uses a scoped AST visitor that keeps walking inside shadowed subtrees so a
/// nested `Builder(builder: (context) => context.w)` or `(BuildContext context)`
/// inside `for (var context = 0; ...)` is still detected, while `(int context) =>
/// context.w`, `for (var context = 0; context < context.w; ...)`, comments, and
/// plain string literals are not misclassified.
bool dartCodeRefsUnshadowedContextProp(String code, Set<String> props) {
  if (props.isEmpty || !code.contains('context')) return false;
  if (!props.any(code.contains)) return false;
  final fnName = code.contains('__h2f_ctx__') ? '__h2f_ctx2__' : '__h2f_ctx__';
  for (final (prefix, suffix) in [
    ('', ''),
    ('Object? $fnName() => (\n', '\n);'),
    ('Object? $fnName() => [\n', '\n];'),
    ('void $fnName() {\n', '\n}'),
  ]) {
    final parsed = parseString(content: '$prefix$code$suffix', throwIfDiagnostics: false);
    if (parsed.errors.isEmpty) {
      final finder = _ContextPropRefFinder(props);
      parsed.unit.accept(finder);
      return finder.found;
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

/// Returns `true` iff [code] parses with zero errors as a single postfix-safe
/// Dart primary/postfix expression so `$code.indexed` binds to the entire
/// expression (never splitting across `+`, `?:`, cascades, comments, etc.).
bool isSimplePostfixReceiver(String code) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null || parsed.source != code.trim()) return false;
  return switch (parsed.expr) {
    SimpleIdentifier _ || PrefixedIdentifier _ || ListLiteral _ || SetOrMapLiteral _ || ParenthesizedExpression _ =>
      true,
    PropertyAccess p => !p.isCascaded,
    IndexExpression idx => !idx.isCascaded,
    MethodInvocation m => !m.isCascaded,
    _ => false,
  };
}

/// Formats [code] safely as the RHS of `<` (e.g. `i < $bound` in a `for` loop).
/// Preserves primary, postfix, prefix, and arithmetic/bitwise expressions as-is
/// (stripping outer trivia), and wraps lower-precedence expressions (`?:`, `??`,
/// relational/equality/logical operators, cascades, etc.) in `(...)`.
String formatLessThanRhs(String code) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null) {
    return code.contains('//') ? '($code\n)' : '($code)';
  }
  final src = parsed.source;
  final safe = switch (parsed.expr) {
    SimpleIdentifier _ ||
    IntegerLiteral _ ||
    DoubleLiteral _ ||
    PrefixedIdentifier _ ||
    ParenthesizedExpression _ ||
    FunctionExpressionInvocation _ ||
    PostfixExpression _ ||
    PrefixExpression _ =>
      true,
    PropertyAccess p => !p.isCascaded,
    IndexExpression idx => !idx.isCascaded,
    MethodInvocation m => !m.isCascaded,
    BinaryExpression b => const {
      '*',
      '/',
      '~/',
      '%',
      '+',
      '-',
      '<<',
      '>>',
      '>>>',
      '&',
      '^',
      '|',
    }.contains(b.operator.lexeme),
    _ => false,
  };
  return safe ? src : '($src)';
}

({Expression expr, String wrapped, String source})? _parseSingleDartExpr(String code) {
  if (code.trim().isEmpty) return null;
  const prefix = 'final Object? __h2f_e__ = (';
  final wrapped = '$prefix$code);';
  final parsed = parseString(content: wrapped, throwIfDiagnostics: false);
  if (parsed.errors.isNotEmpty) return null;
  if (parsed.unit.declarations.length != 1) return null;
  final decl = parsed.unit.declarations.single;
  if (decl is! TopLevelVariableDeclaration) return null;
  if (decl.variables.variables.length != 1) return null;
  final init = decl.variables.variables.single.initializer;
  if (init is! ParenthesizedExpression) return null;
  if (init.leftParenthesis.offset != prefix.length - 1 ||
      init.rightParenthesis.offset != prefix.length + code.length) {
    return null;
  }
  final expr = init.expression;
  return (expr: expr, wrapped: wrapped, source: wrapped.substring(expr.offset, expr.end));
}

/// Returns `true` iff [code] parses with zero diagnostics as a single Dart
/// expression occupying the full sentinel parenthesis span.
bool isValidDartExpr(String code) => _parseSingleDartExpr(code) != null;

/// Returns the comment-safe source span of [code] (dropping leading/trailing
/// trivia such as trailing `// comment\n` while keeping internal comments and
/// string literals intact). Falls back to `code.trim()` if unparseable.
String cleanDartExpr(String code) => _parseSingleDartExpr(code)?.source ?? code.trim();

/// Strips outer AST [ParenthesizedExpression] groupings from [code] and drops
/// outer trivia (including trailing `// ...\n` comments). Falls back to
/// `code.trim()` if [code] is not a valid single expression.
String stripOuterDartParens(String code) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null) return code.trim();
  var e = parsed.expr;
  while (e is ParenthesizedExpression) {
    e = e.expression;
  }
  return parsed.wrapped.substring(e.offset, e.end);
}

/// Splits [code] into top-level operands of binary operator [op] (`'||'` or
/// `'&&'`), recursing ONLY through grouping [ParenthesizedExpression]s and
/// matching [BinaryExpression]s — NEVER splitting inside `?:`, `??`, or any
/// other expression. Returns `null` if [code] is invalid or its top-level AST
/// node is not a binary [op].
List<String>? splitDartTopLevelBinary(String code, String op) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null) return null;
  Expression unwrap(Expression e) {
    while (e is ParenthesizedExpression) {
      e = e.expression;
    }
    return e;
  }

  final root = unwrap(parsed.expr);
  if (root is! BinaryExpression || root.operator.lexeme != op) return null;
  final out = <String>[];
  void collect(Expression e) {
    final u = unwrap(e);
    if (u is BinaryExpression && u.operator.lexeme == op) {
      collect(u.leftOperand);
      collect(u.rightOperand);
    } else {
      out.add(parsed.wrapped.substring(u.offset, u.end));
    }
  }

  collect(root);
  return out;
}

/// Wraps [code] in `(...)` unless it parses cleanly as a single Dart expression
/// whose top-level precedence is strictly `>= &&` (never leaving ungrouped `?:`,
/// `||`, `??`, cascades, assignments, throws, or unparseable syntax inside `&&`).
String wrapDartExprForAnd(String code) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null) return '(${code.trim()})';
  final e = parsed.expr;
  final s = parsed.source;
  final safe = switch (e) {
    BooleanLiteral _ || SimpleIdentifier _ || PrefixedIdentifier _ || ParenthesizedExpression _ => true,
    PropertyAccess p => !p.isCascaded,
    MethodInvocation m => !m.isCascaded,
    IndexExpression idx => !idx.isCascaded,
    PrefixExpression _ || PostfixExpression _ => true,
    BinaryExpression b => b.operator.lexeme != '||' && b.operator.lexeme != '??',
    _ => false,
  };
  return safe ? s : '($s)';
}

/// Wraps [code] in `(...)` unless it parses cleanly as a single Dart expression
/// whose top-level precedence is `> &&` or `||` (keeping `&&` grouped for clarity
/// and always grouping `?:`, `??`, cascades, assignments, throws, or bad syntax).
String wrapDartExprForOr(String code) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null) return '(${code.trim()})';
  final e = parsed.expr;
  final s = parsed.source;
  final safe = switch (e) {
    BooleanLiteral _ || SimpleIdentifier _ || PrefixedIdentifier _ || ParenthesizedExpression _ => true,
    PropertyAccess p => !p.isCascaded,
    MethodInvocation m => !m.isCascaded,
    IndexExpression idx => !idx.isCascaded,
    PrefixExpression _ || PostfixExpression _ => true,
    BinaryExpression b => b.operator.lexeme != '&&' && b.operator.lexeme != '??',
    _ => false,
  };
  return safe ? s : '($s)';
}

/// AST-aware boolean negation of [code]: unwraps a top-level unary `!` only
/// when `!` applies to the entire expression, and parenthesizes compound
/// expressions before prefixing `!`.
String negateDartBoolExpr(String code) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null) return '!(${code.trim()})';
  final e = parsed.expr;
  final s = parsed.source;
  if (e is PrefixExpression && e.operator.lexeme == '!') {
    return parsed.wrapped.substring(e.operand.offset, e.operand.end);
  }
  final simpleUnaryOperand = switch (e) {
    BooleanLiteral _ || SimpleIdentifier _ || PrefixedIdentifier _ || ParenthesizedExpression _ => true,
    PropertyAccess p => !p.isCascaded,
    MethodInvocation m => !m.isCascaded,
    IndexExpression idx => !idx.isCascaded,
    _ => false,
  };
  return simpleUnaryOperand ? '!$s' : '!($s)';
}

/// Returns `true` iff [code] parses cleanly as a single atomic boolean
/// expression (primary/postfix or unary `!` thereof, never `&&`, `||`, `?:`,
/// or relational comparisons).
bool isSimpleDartBoolAtom(String code) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null) return false;
  final e = parsed.expr;
  final inner = (e is PrefixExpression && e.operator.lexeme == '!') ? e.operand : e;
  return switch (inner) {
    BooleanLiteral _ || SimpleIdentifier _ || PrefixedIdentifier _ => true,
    PropertyAccess p => !p.isCascaded,
    MethodInvocation m => !m.isCascaded,
    IndexExpression idx => !idx.isCascaded,
    _ => false,
  };
}

/// Returns `true` ONLY when [code] parses cleanly as a single Dart boolean
/// expression whose evaluation is proven side-effect-free and stable across
/// repeated reads in one build: boolean literals, `context.isDark`,
/// `context.isOn(<string>)`, `context.isOn(WidgetState.<id>, <string>)`,
/// finite numeric-literal comparisons against `context.w` or
/// `MediaQuery.sizeOf(context).width`, and `!`/`&&`/`||`/`?:`/parens over those.
bool isPureDartBoolExpr(String code) {
  final parsed = _parseSingleDartExpr(code);
  if (parsed == null) return false;

  bool isWidthRecv(Expression e) {
    while (e is ParenthesizedExpression) {
      e = e.expression;
    }
    if (e is PrefixedIdentifier) return e.prefix.name == 'context' && e.identifier.name == 'w';
    if (e is PropertyAccess && !e.isCascaded && e.propertyName.name == 'width') {
      final t = e.target;
      if (t is MethodInvocation &&
          !t.isCascaded &&
          t.methodName.name == 'sizeOf' &&
          t.argumentList.arguments.length == 1) {
        final tgt = t.target;
        final arg = t.argumentList.arguments.single;
        return tgt is SimpleIdentifier &&
            tgt.name == 'MediaQuery' &&
            arg is SimpleIdentifier &&
            arg.name == 'context';
      }
    }
    return false;
  }

  bool isFiniteNumLit(Expression e) {
    while (e is ParenthesizedExpression) {
      e = e.expression;
    }
    if (e is PrefixExpression && (e.operator.lexeme == '-' || e.operator.lexeme == '+')) {
      return isFiniteNumLit(e.operand);
    }
    if (e is IntegerLiteral) return e.value != null;
    if (e is DoubleLiteral) return e.value.isFinite;
    return false;
  }

  bool isPure(Expression e) {
    while (e is ParenthesizedExpression) {
      e = e.expression;
    }
    if (e is BooleanLiteral) return true;
    if (e is PrefixExpression && e.operator.lexeme == '!') return isPure(e.operand);
    if (e is BinaryExpression) {
      final op = e.operator.lexeme;
      if (op == '&&' || op == '||') return isPure(e.leftOperand) && isPure(e.rightOperand);
      if (op == '<' || op == '<=' || op == '>' || op == '>=' || op == '==' || op == '!=') {
        return (isWidthRecv(e.leftOperand) && isFiniteNumLit(e.rightOperand)) ||
            (isFiniteNumLit(e.leftOperand) && isWidthRecv(e.rightOperand));
      }
      return false;
    }
    if (e is ConditionalExpression) {
      return isPure(e.condition) && isPure(e.thenExpression) && isPure(e.elseExpression);
    }
    if (e is PrefixedIdentifier) return e.prefix.name == 'context' && e.identifier.name == 'isDark';
    if (e is PropertyAccess && !e.isCascaded) {
      final t = e.target;
      return t is SimpleIdentifier && t.name == 'context' && e.propertyName.name == 'isDark';
    }
    if (e is MethodInvocation && !e.isCascaded && e.methodName.name == 'isOn') {
      final t = e.target;
      if (t is! SimpleIdentifier || t.name != 'context') return false;
      final args = e.argumentList.arguments;
      if (args.length == 1 && args.single is SimpleStringLiteral) return true;
      if (args.length == 2 &&
          args[0] is PrefixedIdentifier &&
          (args[0] as PrefixedIdentifier).prefix.name == 'WidgetState' &&
          args[1] is SimpleStringLiteral) {
        return true;
      }
      return false;
    }
    return false;
  }

  return isPure(parsed.expr);
}

/// Conservatively returns `true` ONLY when Dart boolean expressions [rawA] and
/// [rawB] are proven mutually exclusive (can never evaluate to `true` at the
/// same time), parsed with `package:analyzer` so operator precedence (`!` vs
/// `&&` vs `||` vs `?:`) and bounded DNF expansion are always exact.
///
/// Unqualified identifiers (which in Dart may invoke stateful getters) are
/// rejected unless explicitly listed in [knownStableVars] (for bool atoms),
/// [knownWidthVars] / [knownFiniteWidthVars] (for width receivers), or
/// [normalizedLoopVars] (exact synthetic counted-loop integer placeholders).
/// Numeric width thresholds are parsed only from finite AST numeric literals
/// within the exact IEEE-754 integer range `[-2^53+1, 2^53-1]`, while identifier
/// thresholds are resolved exclusively via [resolveThreshold]. Negated width
/// comparisons (`!(w >= T)`) are inverted to intervals only for receivers in
/// [knownFiniteWidthVars], keeping general `double` comparisons NaN-safe.
bool dartBoolExprsDisjoint(
  String rawA,
  String rawB, {
  required double? Function(String) resolveThreshold,
  Set<String> knownStableVars = const {},
  Set<String> knownWidthVars = const {},
  Set<String> knownFiniteWidthVars = const {},
  Set<String> normalizedLoopVars = const {},
}) {
  Expression? parseBoolExpr(String raw) => _parseSingleDartExpr(raw)?.expr;

  Expression unwrap(Expression e) {
    var cur = e;
    while (cur is ParenthesizedExpression) {
      cur = cur.expression;
    }
    return cur;
  }

  const maxSafeInt = 9007199254740991; // 2^53 - 1: exact IEEE-754 integer bound

  String? widthReceiverOf(Expression raw) {
    final e = unwrap(raw);
    if (e is SimpleIdentifier) {
      return (knownWidthVars.contains(e.name) || knownFiniteWidthVars.contains(e.name)) ? e.name : null;
    }
    final src = e.toSource();
    if (src == 'context.w' || src == 'MediaQuery.sizeOf(context).width') return src;
    return null;
  }

  int? parseSafeIntLit(IntegerLiteral n) {
    final v = n.value;
    if (v == null || v < -maxSafeInt || v > maxSafeInt) return null;
    return v;
  }

  double? parseThresholdExpr(Expression rawThr) {
    final e = unwrap(rawThr);
    double? v;
    if (e is IntegerLiteral) {
      v = parseSafeIntLit(e)?.toDouble();
    } else if (e is DoubleLiteral) {
      v = e.value.isFinite ? e.value : null;
    } else if (e is PrefixExpression && (e.operator.lexeme == '-' || e.operator.lexeme == '+')) {
      final inner = unwrap(e.operand);
      if (inner is IntegerLiteral) {
        final iv = parseSafeIntLit(inner);
        if (iv != null) v = (e.operator.lexeme == '-' ? -iv : iv).toDouble();
      } else if (inner is DoubleLiteral && inner.value.isFinite) {
        v = e.operator.lexeme == '-' ? -inner.value : inner.value;
      }
    } else if (e is SimpleIdentifier) {
      final tv = resolveThreshold(e.name);
      if (tv != null && tv.isFinite && tv.abs() <= maxSafeInt) v = tv;
    }
    return v != null && v.isFinite ? v : null;
  }

  ({String receiver, String op, double thr})? parseWidthCmp(Expression raw) {
    final e = unwrap(raw);
    if (e is! BinaryExpression) return null;
    var op = e.operator.lexeme;
    if (op != '<' && op != '<=' && op != '>' && op != '>=') return null;
    final leftRecv = widthReceiverOf(e.leftOperand);
    if (leftRecv != null) {
      final thr = parseThresholdExpr(e.rightOperand);
      if (thr != null) return (receiver: leftRecv, op: op, thr: thr);
    }
    final rightRecv = widthReceiverOf(e.rightOperand);
    if (rightRecv != null) {
      final thr = parseThresholdExpr(e.leftOperand);
      if (thr != null) {
        final flipped = switch (op) {
          '<' => '>',
          '<=' => '>=',
          '>' => '<',
          '>=' => '<=',
          _ => op,
        };
        return (receiver: rightRecv, op: flipped, thr: thr);
      }
    }
    return null;
  }

  bool isLoopIntOperand(Expression raw) {
    final e = unwrap(raw);
    if (e is IntegerLiteral) return parseSafeIntLit(e) != null;
    if (e is PrefixExpression && e.operator.lexeme == '-') {
      final inner = unwrap(e.operand);
      return inner is IntegerLiteral && parseSafeIntLit(inner) != null;
    }
    return e is SimpleIdentifier && normalizedLoopVars.contains(e.name);
  }

  bool isLoopIntCmp(BinaryExpression b) {
    if (normalizedLoopVars.isEmpty) return false;
    final op = b.operator.lexeme;
    if (op != '==' && op != '!=' && op != '<' && op != '<=' && op != '>' && op != '>=') return false;
    if (!isLoopIntOperand(b.leftOperand) || !isLoopIntOperand(b.rightOperand)) return false;
    final l = unwrap(b.leftOperand);
    final r = unwrap(b.rightOperand);
    return (l is SimpleIdentifier && normalizedLoopVars.contains(l.name)) ||
        (r is SimpleIdentifier && normalizedLoopVars.contains(r.name));
  }

  bool isPureBoolExpr(Expression raw) {
    final e = unwrap(raw);
    return switch (e) {
      BooleanLiteral _ => true,
      SimpleIdentifier id => knownStableVars.contains(id.name),
      PrefixedIdentifier p => p.toSource() == 'context.isDark',
      MethodInvocation m =>
        !m.isCascaded &&
            m.target != null &&
            unwrap(m.target!).toSource() == 'context' &&
            m.methodName.name == 'isOn' &&
            m.argumentList.arguments.length == 1 &&
            m.argumentList.arguments.single is SimpleStringLiteral,
      PrefixExpression p => p.operator.lexeme == '!' && isPureBoolExpr(p.operand),
      BinaryExpression b =>
        ((b.operator.lexeme == '&&' || b.operator.lexeme == '||') &&
                isPureBoolExpr(b.leftOperand) &&
                isPureBoolExpr(b.rightOperand)) ||
            parseWidthCmp(b) != null ||
            isLoopIntCmp(b),
      ConditionalExpression c =>
        isPureBoolExpr(c.condition) && isPureBoolExpr(c.thenExpression) && isPureBoolExpr(c.elseExpression),
      _ => false,
    };
  }

  const maxDnfClauses = 16;

  // Bounded DNF expansion (`||` of `&&` clauses) with De Morgan normalization
  // so nested `(a || b)` inside `&&` and `!(a || b)` are handled uniformly.
  List<List<({bool neg, Expression atom})>>? toDnf(Expression raw, {required bool neg}) {
    final e = unwrap(raw);
    if (e is PrefixExpression && e.operator.lexeme == '!') {
      return toDnf(e.operand, neg: !neg);
    }
    if (e is BooleanLiteral) {
      final truth = neg ? !e.value : e.value;
      return truth ? [const []] : const [];
    }
    if (e is BinaryExpression && (e.operator.lexeme == '||' || e.operator.lexeme == '&&')) {
      final op = e.operator.lexeme;
      final isOr = (!neg && op == '||') || (neg && op == '&&');
      final left = toDnf(e.leftOperand, neg: neg);
      if (left == null) return null;
      final right = toDnf(e.rightOperand, neg: neg);
      if (right == null) return null;
      if (isOr) {
        if (left.length + right.length > maxDnfClauses) return null;
        return [...left, ...right];
      }
      if (left.isEmpty || right.isEmpty) return const [];
      if (left.length * right.length > maxDnfClauses) return null;
      final out = <List<({bool neg, Expression atom})>>[];
      for (final lc in left) {
        for (final rc in right) {
          out.add([...lc, ...rc]);
        }
      }
      return out;
    }
    return [
      [(neg: neg, atom: e)],
    ];
  }

  bool conjUnsatisfiable(List<({bool neg, Expression atom})> lits) {
    final posSources = <String>{};
    final negSources = <String>{};
    // Track width intervals independently per canonical width receiver so
    // `width >= 501` and `context.w < 501` are NEVER assumed to refer to the
    // same value! Positive inequalities are always NaN-safe (NaN makes every
    // `<`/`<=`/`>`/`>=` false), while negated inequalities invert only when the
    // receiver is explicitly in [knownFiniteWidthVars].
    final boundsByRecv = <String, ({double lo, bool loIncl, double hi, bool hiIncl})>{};
    for (final lit in lits) {
      final src = lit.atom.toSource();
      if (lit.neg) {
        if (posSources.contains(src)) return true;
        negSources.add(src);
      } else {
        if (negSources.contains(src)) return true;
        posSources.add(src);
      }
      if (parseWidthCmp(lit.atom) case final wc? when !lit.neg || knownFiniteWidthVars.contains(wc.receiver)) {
        final effOp = lit.neg
            ? switch (wc.op) {
                '<' => '>=',
                '<=' => '>',
                '>' => '<=',
                '>=' => '<',
                _ => wc.op,
              }
            : wc.op;
        final prev =
            boundsByRecv[wc.receiver] ??
            (lo: double.negativeInfinity, loIncl: false, hi: double.infinity, hiIncl: false);
        var lo = prev.lo;
        var loIncl = prev.loIncl;
        var hi = prev.hi;
        var hiIncl = prev.hiIncl;
        switch (effOp) {
          case '>=':
            if (wc.thr > lo) {
              lo = wc.thr;
              loIncl = true;
            }
          case '>':
            if (wc.thr > lo || (wc.thr == lo && loIncl)) {
              lo = wc.thr;
              loIncl = false;
            }
          case '<=':
            if (wc.thr < hi) {
              hi = wc.thr;
              hiIncl = true;
            }
          case '<':
            if (wc.thr < hi || (wc.thr == hi && hiIncl)) {
              hi = wc.thr;
              hiIncl = false;
            }
        }
        if (lo > hi || (lo == hi && (!loIncl || !hiIncl))) return true;
        boundsByRecv[wc.receiver] = (lo: lo, loIncl: loIncl, hi: hi, hiIncl: hiIncl);
      }
    }
    return false;
  }

  final exprA = parseBoolExpr(rawA);
  final exprB = parseBoolExpr(rawB);
  if (exprA == null || exprB == null) return false;
  if (!isPureBoolExpr(exprA) || !isPureBoolExpr(exprB)) return false;
  final dnfA = toDnf(exprA, neg: false);
  final dnfB = toDnf(exprB, neg: false);
  if (dnfA == null || dnfB == null) return false;
  for (final ca in dnfA) {
    for (final cb in dnfB) {
      if (!conjUnsatisfiable([...ca, ...cb])) return false;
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

  final Map<String, Set<String>> _typeOwnMembers = {};
  final Map<String, Set<String>> _typeStaticMembers = {};
  final Map<String, Set<String>> _typeInstanceMembers = {};
  final Map<String, List<String>> _typeSupers = {};

  void _visitMetadata(NodeList<Annotation> metadata) {
    for (final a in metadata) {
      if (found) return;
      a.accept(this);
    }
  }

  void _visitTypeParams(TypeParameterList? tpl, Set<String> outScope) {
    if (tpl == null) return;
    for (final p in tpl.typeParameters) {
      _visitMetadata(p.metadata);
      if (found) return;
      outScope.add(p.name.lexeme);
    }
  }

  void _visitFormalParams(FormalParameterList? pl, Set<String> outScope) {
    if (pl == null) return;
    for (final p in pl.parameters) {
      _visitMetadata(p.metadata);
      if (found) return;
      p.defaultClause?.accept(this);
      if (found) return;
      if (p.name case final tok?) outScope.add(tok.lexeme);
    }
  }

  ({Set<String> all, Set<String> statics, Set<String> instance}) _collectClassMemberNames(ClassBody body) {
    final all = <String>{};
    final statics = <String>{};
    final instance = <String>{};
    if (body case final BlockClassBody b) {
      for (final m in b.members) {
        switch (m) {
          case FieldDeclaration f:
            for (final v in f.fields.variables) {
              all.add(v.name.lexeme);
              if (f.isStatic) {
                statics.add(v.name.lexeme);
              } else {
                instance.add(v.name.lexeme);
              }
            }
          case MethodDeclaration md:
            all.add(md.name.lexeme);
            if (md.isStatic) {
              statics.add(md.name.lexeme);
            } else {
              instance.add(md.name.lexeme);
            }
          default:
            break;
        }
      }
    }
    return (all: all, statics: statics, instance: instance);
  }

  void _addInheritedInstanceMembers(String typeName, Set<String> into, Set<String> seen) {
    if (!seen.add(typeName)) return;
    if (_typeInstanceMembers[typeName] case final inst?) into.addAll(inst);
    for (final sup in _typeSupers[typeName] ?? const <String>[]) {
      _addInheritedInstanceMembers(sup, into, seen);
    }
  }

  void _addTypeScopeMembers(String typeName, Set<String> into) {
    if (_typeOwnMembers[typeName] case final own?) into.addAll(own);
    final seen = <String>{typeName};
    for (final sup in _typeSupers[typeName] ?? const <String>[]) {
      _addInheritedInstanceMembers(sup, into, seen);
    }
  }

  bool _isStaticClassMember(ClassMember m) => switch (m) {
    FieldDeclaration f => f.isStatic,
    MethodDeclaration md => md.isStatic,
    _ => false,
  };

  void _visitClassMembers(List<ClassMember> members, Set<String> instanceScope, Set<String> staticScope) {
    for (final m in members) {
      if (found) return;
      _withScope(_isStaticClassMember(m) ? staticScope : instanceScope, () => m.accept(this));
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
          final mem = _collectClassMemberNames(c.body);
          _typeOwnMembers[name] = mem.all;
          _typeStaticMembers[name] = mem.statics;
          _typeInstanceMembers[name] = mem.instance;
          final supers = <String>[];
          if (c.extendsClause case final ext? when ext.superclass.importPrefix == null) {
            supers.add(ext.superclass.name.lexeme);
          }
          if (c.withClause case final w?) {
            for (final t in w.mixinTypes) {
              if (t.importPrefix == null) supers.add(t.name.lexeme);
            }
          }
          if (c.implementsClause case final imp?) {
            for (final t in imp.interfaces) {
              if (t.importPrefix == null) supers.add(t.name.lexeme);
            }
          }
          _typeSupers[name] = supers;
        case MixinDeclaration m:
          final name = m.name.lexeme;
          top.add(name);
          final mem = _collectClassMemberNames(m.body);
          _typeOwnMembers[name] = mem.all;
          _typeStaticMembers[name] = mem.statics;
          _typeInstanceMembers[name] = mem.instance;
          final supers = <String>[];
          if (m.onClause case final on?) {
            for (final t in on.superclassConstraints) {
              if (t.importPrefix == null) supers.add(t.name.lexeme);
            }
          }
          if (m.implementsClause case final imp?) {
            for (final t in imp.interfaces) {
              if (t.importPrefix == null) supers.add(t.name.lexeme);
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
    final name = node.namePart.typeName.lexeme;
    final staticScope = <String>{...?_typeStaticMembers[name]};
    final instanceScope = <String>{};
    _visitTypeParams(node.namePart.typeParameters, instanceScope);
    if (found) return;
    _addTypeScopeMembers(name, instanceScope);
    final members = switch (node.body) {
      final BlockClassBody b => b.members,
      _ => const <ClassMember>[],
    };
    _visitClassMembers(members, instanceScope, staticScope);
  }

  @override
  void visitMixinDeclaration(MixinDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final name = node.name.lexeme;
    final staticScope = <String>{...?_typeStaticMembers[name]};
    final instanceScope = <String>{};
    _visitTypeParams(node.typeParameters, instanceScope);
    if (found) return;
    _addTypeScopeMembers(name, instanceScope);
    final members = switch (node.body) {
      final BlockClassBody b => b.members,
      _ => const <ClassMember>[],
    };
    _visitClassMembers(members, instanceScope, staticScope);
  }

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final staticScope = <String>{};
    final instanceScope = <String>{};
    _visitTypeParams(node.namePart.typeParameters, instanceScope);
    if (found) return;
    if (node.withClause case final w?) {
      for (final t in w.mixinTypes) {
        if (t.importPrefix == null) _addInheritedInstanceMembers(t.name.lexeme, instanceScope, <String>{});
      }
    }
    if (node.implementsClause case final imp?) {
      for (final t in imp.interfaces) {
        if (t.importPrefix == null) _addInheritedInstanceMembers(t.name.lexeme, instanceScope, <String>{});
      }
    }
    if (node.body case final BlockEnumBody b) {
      for (final c in b.constants) {
        staticScope.add(c.name.lexeme);
        instanceScope.add(c.name.lexeme);
      }
      for (final m in b.members) {
        switch (m) {
          case FieldDeclaration f:
            for (final v in f.fields.variables) {
              instanceScope.add(v.name.lexeme);
              if (f.isStatic) staticScope.add(v.name.lexeme);
            }
          case MethodDeclaration md:
            instanceScope.add(md.name.lexeme);
            if (md.isStatic) staticScope.add(md.name.lexeme);
          default:
            break;
        }
      }
      _withScope(staticScope, () {
        for (final c in b.constants) {
          if (found) return;
          _visitMetadata(c.metadata);
          if (found) return;
          c.arguments?.argumentList.accept(this);
        }
      });
      _visitClassMembers(b.members, instanceScope, staticScope);
    }
  }

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    if (found) return;
    _visitMetadata(node.metadata);
    if (found) return;
    final mem = _collectClassMemberNames(node.body);
    final staticScope = <String>{...mem.statics};
    final instanceScope = <String>{...mem.all};
    _visitTypeParams(node.typeParameters, instanceScope);
    if (found) return;
    if (node.onClause?.extendedType case final NamedType nt when nt.importPrefix == null) {
      _addInheritedInstanceMembers(nt.name.lexeme, instanceScope, <String>{});
    }
    final members = switch (node.body) {
      final BlockClassBody b => b.members,
      _ => const <ClassMember>[],
    };
    _visitClassMembers(members, instanceScope, staticScope);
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
    _visitFormalParams(node.parameters, paramNames);
    if (found) return;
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
    _visitTypeParams(node.typeParameters, scope);
    if (found) return;
    _visitFormalParams(node.parameters, scope);
    if (found) return;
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
    _visitTypeParams(node.typeParameters, scope);
    if (found) return;
    _visitFormalParams(node.parameters, scope);
    if (found) return;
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

final class _AllIdentCollector extends RecursiveAstVisitor<void> {
  _AllIdentCollector(this.out);

  final Set<String> out;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    out.add(node.name);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    out.add(node.name.lexeme);
    super.visitNamedType(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    out.add(node.name.lexeme);
    super.visitVariableDeclaration(node);
  }

  @override
  void visitDeclaredIdentifier(DeclaredIdentifier node) {
    out.add(node.name.lexeme);
    super.visitDeclaredIdentifier(node);
  }

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) {
    out.add(node.name.lexeme);
    super.visitDeclaredVariablePattern(node);
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) {
    out.add(node.name.lexeme);
    super.visitAssignedVariablePattern(node);
  }

  @override
  void visitFormalParameterList(FormalParameterList node) {
    for (final p in node.parameters) {
      if (p.name case final tok?) out.add(tok.lexeme);
    }
    super.visitFormalParameterList(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    out.add(node.name.lexeme);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    out.add(node.name.lexeme);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    out.add(node.namePart.typeName.lexeme);
    super.visitClassDeclaration(node);
  }

  @override
  void visitCatchClauseParameter(CatchClauseParameter node) {
    out.add(node.name.lexeme);
    super.visitCatchClauseParameter(node);
  }

  @override
  void visitTypeParameter(TypeParameter node) {
    out.add(node.name.lexeme);
    super.visitTypeParameter(node);
  }

  @override
  void visitImportPrefixReference(ImportPrefixReference node) {
    out.add(node.name.lexeme);
    super.visitImportPrefixReference(node);
  }

  @override
  void visitComment(Comment node) {}

  @override
  void visitCommentReference(CommentReference node) {}
}

final class _ContextPropRefFinder extends RecursiveAstVisitor<void> {
  _ContextPropRefFinder(this.targets);

  final Set<String> targets;
  final List<bool> _ctxIsBuildContext = [true];
  bool found = false;

  bool get _isBuildContext => _ctxIsBuildContext.last;

  void _withCtx(bool isBuildCtx, void Function() fn) {
    _ctxIsBuildContext.add(isBuildCtx);
    try {
      fn();
    } finally {
      _ctxIsBuildContext.removeLast();
    }
  }

  static bool _typeIsBuildContext(TypeAnnotation? type, {required bool untypedValue}) {
    if (type == null) return untypedValue;
    if (type is NamedType) return type.name.lexeme == 'BuildContext';
    return false;
  }

  static bool? _formalParamContextState(FormalParameterList? params) {
    if (params == null) return null;
    for (final p in params.parameters) {
      if (p.name?.lexeme != 'context') continue;
      TypeAnnotation? type;
      for (final child in p.childEntities) {
        if (child is FormalParameterList || child is FunctionTypedFormalParameterSuffix) {
          return false;
        }
        if (child is TypeAnnotation && type == null) {
          type = child;
        }
      }
      return _typeIsBuildContext(type, untypedValue: true);
    }
    return null;
  }

  static bool? _patternContextState(DartPattern pattern) {
    bool? state;
    void scan(AstNode n) {
      if (n is DeclaredVariablePattern && n.name.lexeme == 'context') {
        state = _typeIsBuildContext(n.type, untypedValue: false);
        return;
      }
      for (final child in n.childEntities) {
        if (child is AstNode) scan(child);
      }
    }

    scan(pattern);
    return state;
  }

  static Expression? _unwrapParens(Expression? e) {
    var cur = e;
    while (cur is ParenthesizedExpression) {
      cur = cur.expression;
    }
    return cur;
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (found) return;
    if (_isBuildContext && node.prefix.name == 'context' && targets.contains(node.identifier.name)) {
      found = true;
      return;
    }
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (found) return;
    if (!node.isCascaded && _isBuildContext && targets.contains(node.propertyName.name)) {
      final t = _unwrapParens(node.target);
      if (t is SimpleIdentifier && t.name == 'context') {
        found = true;
        return;
      }
    }
    node.target?.accept(this);
  }

  @override
  void visitCascadeExpression(CascadeExpression node) {
    if (found) return;
    final t = _unwrapParens(node.target);
    if (_isBuildContext && t is SimpleIdentifier && t.name == 'context') {
      for (final sec in node.cascadeSections) {
        if (sec is PropertyAccess && sec.isCascaded && targets.contains(sec.propertyName.name)) {
          found = true;
          return;
        }
      }
    }
    super.visitCascadeExpression(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (found) return;
    if (node.parameters case final pl?) {
      for (final p in pl.parameters) {
        p.defaultClause?.accept(this);
        if (found) return;
      }
    }
    final next = _formalParamContextState(node.parameters);
    if (next != null) {
      _withCtx(next, () => node.body.accept(this));
    } else {
      node.body.accept(this);
    }
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    if (found) return;
    if (node.parameters case final pl?) {
      for (final p in pl.parameters) {
        p.defaultClause?.accept(this);
        if (found) return;
      }
    }
    final next = _formalParamContextState(node.parameters);
    if (next != null) {
      _withCtx(next, () => node.body.accept(this));
    } else {
      node.body.accept(this);
    }
  }

  void _visitStatements(NodeList<Statement> statements) {
    _withCtx(_isBuildContext, () {
      for (final stmt in statements) {
        if (found) return;
        if (stmt is VariableDeclarationStatement) {
          for (final v in stmt.variables.variables) {
            v.initializer?.accept(this);
            if (found) return;
            if (v.name.lexeme == 'context') {
              _ctxIsBuildContext[_ctxIsBuildContext.length - 1] = _typeIsBuildContext(
                stmt.variables.type,
                untypedValue: false,
              );
            }
          }
        } else if (stmt is PatternVariableDeclarationStatement) {
          stmt.declaration.expression.accept(this);
          if (found) return;
          if (_patternContextState(stmt.declaration.pattern) case final next?) {
            _ctxIsBuildContext[_ctxIsBuildContext.length - 1] = next;
          }
        } else if (stmt is FunctionDeclarationStatement && stmt.functionDeclaration.name.lexeme == 'context') {
          _ctxIsBuildContext[_ctxIsBuildContext.length - 1] = false;
          stmt.accept(this);
        } else {
          stmt.accept(this);
        }
      }
    });
  }

  @override
  void visitBlock(Block node) {
    if (found) return;
    _visitStatements(node.statements);
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    if (found) return;
    node.expression.accept(this);
    if (found) return;
    bool? sharedNext;
    for (final member in node.members) {
      if (found) return;
      switch (member) {
        case SwitchPatternCase c:
          final next = _patternContextState(c.guardedPattern.pattern);
          if (next != null) {
            _withCtx(next, () => c.guardedPattern.whenClause?.accept(this));
            sharedNext = next;
          } else {
            c.guardedPattern.whenClause?.accept(this);
          }
        case SwitchCase c:
          c.expression.accept(this);
        case SwitchDefault _:
          break;
      }
      if (found) return;
      if (member.statements.isNotEmpty) {
        if (sharedNext != null) {
          _withCtx(sharedNext, () => _visitStatements(member.statements));
        } else {
          _visitStatements(member.statements);
        }
        sharedNext = null;
      }
    }
  }

  void _visitForLoop(ForLoopParts parts, AstNode body) {
    if (found) return;
    switch (parts) {
      case ForPartsWithDeclarations p:
        bool? next;
        for (final v in p.variables.variables) {
          if (next != null) {
            _withCtx(next, () => v.initializer?.accept(this));
          } else {
            v.initializer?.accept(this);
          }
          if (found) return;
          if (v.name.lexeme == 'context') {
            next = _typeIsBuildContext(p.variables.type, untypedValue: false);
          }
        }
        void visitRest() {
          p.condition?.accept(this);
          if (found) return;
          for (final u in p.updaters) {
            u.accept(this);
            if (found) return;
          }
          body.accept(this);
        }

        if (next != null) {
          _withCtx(next, visitRest);
        } else {
          visitRest();
        }
      case ForPartsWithPattern p:
        p.variables.expression.accept(this);
        if (found) return;
        final next = _patternContextState(p.variables.pattern);
        void visitRest() {
          p.condition?.accept(this);
          if (found) return;
          for (final u in p.updaters) {
            u.accept(this);
            if (found) return;
          }
          body.accept(this);
        }

        if (next != null) {
          _withCtx(next, visitRest);
        } else {
          visitRest();
        }
      case ForEachPartsWithDeclaration p:
        p.iterable.accept(this);
        if (found) return;
        if (p.loopVariable.name.lexeme == 'context') {
          _withCtx(_typeIsBuildContext(p.loopVariable.type, untypedValue: false), () => body.accept(this));
        } else {
          body.accept(this);
        }
      case ForEachPartsWithPattern p:
        p.iterable.accept(this);
        if (found) return;
        final next = _patternContextState(p.pattern);
        if (next != null) {
          _withCtx(next, () => body.accept(this));
        } else {
          body.accept(this);
        }
      case ForPartsWithExpression p:
        p.accept(this);
        if (!found) body.accept(this);
      case ForEachPartsWithIdentifier p:
        p.iterable.accept(this);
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
    final cc = node.caseClause;
    final next = cc == null ? null : _patternContextState(cc.guardedPattern.pattern);
    void visitThen() {
      cc?.guardedPattern.whenClause?.accept(this);
      if (!found) node.thenStatement.accept(this);
    }

    if (next != null) {
      _withCtx(next, visitThen);
    } else {
      visitThen();
    }
    if (!found) node.elseStatement?.accept(this);
  }

  @override
  void visitIfElement(IfElement node) {
    if (found) return;
    node.expression.accept(this);
    if (found) return;
    final cc = node.caseClause;
    final next = cc == null ? null : _patternContextState(cc.guardedPattern.pattern);
    void visitThen() {
      cc?.guardedPattern.whenClause?.accept(this);
      if (!found) node.thenElement.accept(this);
    }

    if (next != null) {
      _withCtx(next, visitThen);
    } else {
      visitThen();
    }
    if (!found) node.elseElement?.accept(this);
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    if (found) return;
    node.expression.accept(this);
    for (final c in node.cases) {
      if (found) return;
      final next = _patternContextState(c.guardedPattern.pattern);
      void visitArm() {
        c.guardedPattern.whenClause?.accept(this);
        if (!found) c.expression.accept(this);
      }

      if (next != null) {
        _withCtx(next, visitArm);
      } else {
        visitArm();
      }
    }
  }

  @override
  void visitCatchClause(CatchClause node) {
    if (found) return;
    final shadows =
        node.exceptionParameter?.name.lexeme == 'context' || node.stackTraceParameter?.name.lexeme == 'context';
    if (shadows) {
      _withCtx(false, () => node.body.accept(this));
    } else {
      node.body.accept(this);
    }
  }

  @override
  void visitComment(Comment node) {}

  @override
  void visitCommentReference(CommentReference node) {}

  @override
  void visitAnnotation(Annotation node) {}
}
