/// Cross-page shared runtime helpers and self-contained extracted UI components
/// (`components.dart`), emitted when `emitPages` lowers `>= 2` pages together.
library;

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'code.dart' show hasBidiControlChars, str;
import 'codegen/runtime_names.dart';
import 'codegen/templates.dart';
import 'dart_rename.dart' show dartUnitRefsAnyIdentifier;
import 'defaults.dart' show cssBoxImportsFor, stripDartStringsAndComments;
import 'host_target.dart';
import 'layout_paths.dart';
import 'names.dart';
import 'sdk_names.dart' show flutterSdkPublicNames;

/// Top-level helper names reserved for `components.dart` when shared across pages.
const sharedComponentHelperNames = {
  'Interact',
  'FocusWithin',
  'FocusState',
  'KeyframeDriver',
  'HoverRegion',
  'unfocus',
};

/// Whole-word detectors for generated h2f runtime widgets/helpers (applied to
/// comment/string-stripped Dart code so CSS-derived component names like
/// `PromoHtmlLink` or `CustomHtmlTextInput` never false-match).
final routeScopeGoRx = RegExp(r'(?<![.\w])RouteScope\.go\s*\(');
final htmlRequestRuntimeRx = RegExp(
  r'(?<![.\w])(?:HtmlLink\s*\(|HtmlAnchorTarget\s*\(|HtmlFormScope\s*\(|HtmlFormField\s*\(|HtmlRequestScope\.)',
);
final htmlSelectCallRx = RegExp(r'(?<![.\w])HtmlSelect\s*\(');
final htmlFormControlCallRx = RegExp(
  r'(?<![.\w])(?:HtmlTextInput|HtmlRangeInput|HtmlSelect|HtmlSelectValue|HtmlCheckbox|HtmlRadio|HtmlDatePickerIcon|HtmlDateField)\s*\(',
);

/// Returns true iff [src] contains an actual unescaped Dart string interpolation
/// referencing `_wordJoiner` (`${_wordJoiner}` or `$_wordJoiner`) inside a
/// non-raw string literal (ignoring comments, raw strings, and escaped `\$`).
bool usesWordJoinerInterpolation(String src) {
  final n = src.length;
  var i = 0;
  while (i < n) {
    final c = src[i];
    // Skip line comments.
    if (c == '/' && i + 1 < n && src[i + 1] == '/') {
      i += 2;
      while (i < n && src[i] != '\n') {
        i++;
      }
      continue;
    }
    // Skip block comments.
    if (c == '/' && i + 1 < n && src[i + 1] == '*') {
      i += 2;
      while (i + 1 < n && !(src[i] == '*' && src[i + 1] == '/')) {
        i++;
      }
      i += 2;
      continue;
    }
    // Check raw vs non-raw string literal.
    final isRaw = c == 'r' && i + 1 < n && (src[i + 1] == "'" || src[i + 1] == '"');
    if (isRaw || c == "'" || c == '"') {
      if (isRaw) i++;
      final q = src[i];
      final triple = i + 2 < n && src[i + 1] == q && src[i + 2] == q;
      final delim = triple ? '$q$q$q' : q;
      i += delim.length;
      while (i < n) {
        if (!isRaw && src[i] == '\\') {
          i += 2;
          continue;
        }
        if (src.startsWith(delim, i)) {
          i += delim.length;
          break;
        }
        if (!isRaw && src[i] == r'$') {
          if (src.startsWith(r'${_wordJoiner}', i)) return true;
          if (src.startsWith(r'$_wordJoiner', i)) {
            final after = i + r'$_wordJoiner'.length;
            if (after >= n || !RegExp(r'[A-Za-z0-9_]').hasMatch(src[after])) return true;
          }
        }
        i++;
      }
      continue;
    }
    i++;
  }
  return false;
}

/// How a screen-local private widget maps to a promoted public widget in
/// `components.dart`, including any screen-local style tear-off / const args
/// lifted as constructor parameters.
class PromotedComponentRef {
  const PromotedComponentRef(this.pubName, [this.extraArgs = const []]);

  final String pubName;
  final List<(String paramName, String callExpr)> extraArgs;
}

/// Collects identical (or style-parameterized) self-contained extracted widgets
/// and recurring interaction helpers across `>= 2` pages in a multi-page
/// conversion and emits them once in `lib/src/components.dart`.
class SharedComponents {
  SharedComponents({
    required this.sharedStyleNames,
    this.declaredTypes = const {},
    this.tokenNames = const {},
    this.webLinks = false,
    this.useCssBoxRuntime = true,
    this.hostTarget = HostTarget.standalone,
  });

  /// Identifiers exported by `shared_styles.dart` (safe to reference via `styles.<name>`).
  final Set<String> sharedStyleNames;
  final Map<String, String> declaredTypes;

  /// Identifiers declared in `tokens.dart` so `components.dart` imports `tokens.dart`
  /// whenever any promoted component references a token or breakpoint.
  Set<String> tokenNames;

  /// Whether the conversion runs in web-links mode (`html_request.dart` hosts
  /// form controls and `HtmlSelect` popups instead of `form_controls.dart`).
  final bool webLinks;

  /// Whether runtime/state helpers come from `package:css_box/runtime.dart` / `states.dart`.
  final bool useCssBoxRuntime;
  final HostTarget hostTarget;

  /// Package-wide runtime selection for form controls inside `components.dart`,
  /// ensuring screens and promoted components always share the same runtime.
  bool useRequestRuntimeForForms = false;

  bool frozen = false;

  bool importsMaterial = false, importsCssBox = false;
  Iterable<String> get privateSvgNames => _privateSvgs.values;

  bool shareInteract = false;
  bool shareFocusWithin = false;
  bool shareFocusState = false;
  bool shareKeyframeDriver = false;
  bool shareLocalHover = false;
  bool shareLocalHoverNotifier = false;
  bool shareLocalHoverCursor = false;
  bool shareUnfocus = false;

  /// Candidate declarations collected across screens before iterative bottom-up
  /// cross-screen promotion in [freeze].
  final List<
    ({
      String screenId,
      String localName,
      bool isStateful,
      bool isAuthoredJsx,
      String decl,
      Set<String> nullableStyleNames,
      Map<String, String> styleTypes,
    })
  >
  _candidates = [];

  /// Maps `(screenId, localPrivateClassName)` -> promoted public class mapping.
  final Map<String, Map<String, PromotedComponentRef>> _screenMap = {};

  /// Promoted public widget declarations, ordered deterministically.
  final List<({String name, String decl, bool isAuthoredJsx})> _promoted = [];
  final liftedFields = <String, List<(String, String)>>{};
  final Map<String, bool> _navByName = {};
  final Map<String, bool> _reqByName = {};
  final Map<String, bool> _formsByName = {};
  final Map<String, bool> _selectByName = {};

  /// Private raw SVG constants owned directly by `components.dart` when
  /// `splitStyles: false` and a cross-screen AST component has invariant SVGs.
  final Map<String, String> _privateSvgs = {};

  Set<String> get publicNames => _navByName.keys.toSet();
  bool hasPublicComponent(String name) => _navByName.containsKey(name);
  bool get anyComponentUsesRequests => _reqByName.values.any((v) => v);

  static ({bool nav, bool req, bool forms, bool select}) _directRequirements(String decl) {
    final codeOnly = stripDartStringsAndComments(decl);
    final nav = routeScopeGoRx.hasMatch(codeOnly);
    final req = htmlRequestRuntimeRx.hasMatch(codeOnly);
    final select = htmlSelectCallRx.hasMatch(codeOnly);
    final forms = select || htmlFormControlCallRx.hasMatch(codeOnly);
    return (nav: nav, req: req, forms: forms, select: select);
  }

  /// Registers an already-rendered cross-screen AST component directly in `components.dart`.
  void addPublicComponent(String pubName, String decl, {bool isAuthoredJsx = false}) {
    if (_navByName.containsKey(pubName)) return;
    final reqs = _directRequirements(decl);
    _promoted.add((name: pubName, decl: decl, isAuthoredJsx: isAuthoredJsx));
    _navByName[pubName] = reqs.nav;
    _reqByName[pubName] = reqs.req;
    _formsByName[pubName] = reqs.forms;
    _selectByName[pubName] = reqs.select;
  }

  /// Propagates navigation, request, and form/popup runtime requirements
  /// transitively across nested promoted components in `components.dart`.
  void _computeTransitiveRequirements() {
    if (_promoted.length <= 1) return;
    final names = [for (final p in _promoted) p.name];
    final refsByComp = <String, List<String>>{};
    for (final p in _promoted) {
      final code = stripDartStringsAndComments(p.decl);
      refsByComp[p.name] = [
        for (final other in names)
          if (other != p.name && RegExp('\\b${RegExp.escape(other)}\\b').hasMatch(code)) other,
      ];
    }
    var changed = true;
    while (changed) {
      changed = false;
      for (final p in _promoted) {
        final self = p.name;
        for (final callee in refsByComp[self]!) {
          if ((_navByName[callee] ?? false) && !(_navByName[self] ?? false)) {
            _navByName[self] = true;
            changed = true;
          }
          if ((_reqByName[callee] ?? false) && !(_reqByName[self] ?? false)) {
            _reqByName[self] = true;
            changed = true;
          }
          if ((_formsByName[callee] ?? false) && !(_formsByName[self] ?? false)) {
            _formsByName[self] = true;
            changed = true;
          }
          if ((_selectByName[callee] ?? false) && !(_selectByName[self] ?? false)) {
            _selectByName[self] = true;
            changed = true;
          }
        }
      }
    }
  }

  /// Registers a private SVG string constant inside `components.dart` (used when
  /// `splitStyles: false`) and returns its identifier (`_compSvgN`).
  String addPrivateSvg(String markup) =>
      _privateSvgs.putIfAbsent(markup, () => '_compSvg${_privateSvgs.length}');

  static String _rawLiteral(String s) =>
      s.contains("'''") || s.endsWith("'") || hasBidiControlChars(s) ? str(s) : "r'''$s'''";

  static final _classDeclRx = RegExp(
    r'^((?:///[^\n]*\n)*)class\s+(_[A-Za-z][A-Za-z0-9]*)\s+extends\s+(StatelessWidget|StatefulWidget)\b',
  );
  static final _privateClassRefRx = RegExp(r'\b(_[A-Z][A-Za-z0-9]*)\b');
  static final _privateValueRefRx = RegExp(r'(?<![.\w])(_[a-z][A-Za-z0-9_]*)\b');
  static final _localPrivateDeclRx = RegExp(
    r'(?:(?:late\s+)?(?:final|var|const)\s+(?:[A-Za-z_][A-Za-z0-9_?]*(?:<[^>\n]+>)?\??\s+)?|(?:^|\n)\s*(?:static\s+)?(?:[A-Z][A-Za-z0-9_?]*(?:<[^>\n]+>)?\??|int|double|bool|num|String|void)\s+|this\.)(_[a-z][A-Za-z0-9_]*)\b',
  );
  static final _screenVarClassRx = RegExp(r'\b(?:[A-Z][A-Za-z0-9]*Tokens|[A-Z][A-Za-z0-9]*Colors|_Tokens|_Colors)\.');

  bool get isEmpty =>
      !shareInteract &&
      !shareFocusWithin &&
      !shareFocusState &&
      !shareKeyframeDriver &&
      !shareLocalHover &&
      !shareUnfocus &&
      _promoted.isEmpty;

  /// Records a rendered widget declaration [decl] from [screenId] if it has no
  /// screen-local state/token dependencies (screen-local `styles.*` refs on
  /// `StatelessWidget`s and nested private widget refs are resolved during [freeze]).
  /// [styleTypes] are the types that the screen's styles are declared with.
  void recordDef(
    String screenId,
    String decl, {
    Set<String> nullableStyleNames = const {},
    Map<String, String> styleTypes = const {},
    bool isAuthoredJsx = false,
  }) {
    if (frozen) return;
    final m = _classDeclRx.firstMatch(decl.trimLeft());
    if (m == null) return;
    final localName = m[2]!;
    final isStateful = m[3]! == 'StatefulWidget';
    if (!_hasOnlySharedDeps(decl, isStateful: isStateful)) return;
    _candidates.add((
      screenId: screenId,
      localName: localName,
      isStateful: isStateful,
      isAuthoredJsx: isAuthoredJsx,
      decl: decl,
      nullableStyleNames: nullableStyleNames,
      styleTypes: {...declaredTypes, ...styleTypes},
    ));
  }

  bool _hasOnlySharedDeps(String decl, {required bool isStateful}) {
    if (decl.contains('_state.') ||
        decl.contains('StateScope.of(') ||
        decl.contains('StateController') ||
        decl.contains('_unfocus(') ||
        decl.contains('_Interact(') ||
        decl.contains('_FocusWithin(') ||
        decl.contains('_FocusState(') ||
        decl.contains('_KeyframeDriver(') ||
        decl.contains('CssStates.') ||
        decl.contains('StateOwner(') ||
        decl.contains('StateToggle(') ||
        decl.contains('context.state(') ||
        decl.contains('context.stateOf(') ||
        decl.contains('context.isOn(') ||
        decl.contains('context.keyframes(')) {
      return false;
    }
    // Reject references to per-screen token classes (only AppTokens/AppColors allowed).
    for (final m in _screenVarClassRx.allMatches(decl)) {
      final cls = m[0]!;
      if (cls != 'AppTokens.' && cls != 'AppColors.') return false;
    }
    return true;
  }

  static String _paramSeed(String type) => switch (_styleSupertype(type)) {
    'Decoration' => 'surface',
    'EdgeInsetsGeometry' => 'padding',
    'BorderRadiusGeometry' => 'borderRadius',
    'FaceMetrics' => 'face',
    'InlineFont' => 'font',
    'Border' || 'BoxBorder' => 'border',
    'List<BoxShadow>' => 'boxShadow',
    'String' => 'svg',
    'StrutStyle' => 'strutStyle',
    _ => type[0].toLowerCase() + type.substring(1).split('<').first,
  };

  /// The widest type that holds what a style of [type] is used as.
  static String _styleSupertype(String type) => switch (type) {
    'EdgeInsets' || 'EdgeInsetsDirectional' => 'EdgeInsetsGeometry',
    'BorderRadius' || 'BorderRadiusDirectional' => 'BorderRadiusGeometry',
    'GradientBand' || 'InnerShadow' || 'OuterShadow' || 'PictureTile' || 'GlyphBackgrounds' => 'Decoration',
    'BoxDecoration' || 'ShapeDecoration' || 'FlutterLogoDecoration' => 'Decoration',
    _ => type,
  };

  /// What a parameter for a style of the type [a] in one screen and [b] in
  /// another is: that type, or the one both have above them.
  static String _joinStyleTypes(String a, String b) => a == b ? a : _styleSupertype(a);

  /// Applies non-overlapping `(start, end, replacement)` edits to [src].
  static String? _applyTextEdits(String src, List<(int start, int end, String repl)> edits) {
    if (edits.isEmpty) return src;
    final sorted = List.of(edits)..sort((a, b) => a.$1.compareTo(b.$1));
    final out = StringBuffer();
    var cursor = 0;
    for (final (start, end, repl) in sorted) {
      if (start < cursor || end < start || end > src.length) return null;
      out.write(src.substring(cursor, start));
      out.write(repl);
      cursor = end;
    }
    out.write(src.substring(cursor));
    return out.toString();
  }

  /// Rejects promoting unauthored anonymous fragments whose majority of
  /// parameters are synthetic `TextStyle` slots (`style`, `textStyle`, `*Style`).
  static bool _isNoisyTextStyleFragment(
    String normDecl,
    int existingParams,
    List<({String baseType, String wrap, String paramSeed})> slotDefs, {
    required bool isAuthoredJsx,
  }) {
    if (isAuthoredJsx) return false;
    final totalParams = existingParams + slotDefs.length;
    if (totalParams == 0) return false;
    var textStyleParams = 0;
    for (final s in slotDefs) {
      if (s.baseType == 'TextStyle') textStyleParams++;
    }
    final cleaned = stripDartStringsAndComments(normDecl);
    for (final m in RegExp(r'\bfinal\s+TextStyle\??\s+([A-Za-z_]\w*)\s*;').allMatches(cleaned)) {
      final nm = m[1]!;
      if (nm == 'style' || nm.endsWith('Style') || nm.startsWith('textStyle')) {
        textStyleParams++;
      }
    }
    if (textStyleParams >= 2 && textStyleParams * 2 >= totalParams) return true;
    // Allow substantial structural components (e.g. a multi-row sidebar) that only
    // lift a single TextStyle tear-off, while still rejecting tiny 1-style wrappers.
    if (textStyleParams == 1 && totalParams == 1) {
      final buildIdx = cleaned.indexOf('Widget build(');
      final buildBody = buildIdx >= 0 ? cleaned.substring(buildIdx) : cleaned;
      final widgetCalls = RegExp(r'\b[A-Z][A-Za-z0-9_]*\s*\(').allMatches(buildBody).length;
      if (widgetCalls <= 4) return true;
    }
    return false;
  }

  static ConstructorDeclaration? _constructor(CompilationUnit unit) {
    for (final c in unit.declarations.whereType<ClassDeclaration>()) {
      if (c.body case BlockClassBody body) {
        return body.members.whereType<ConstructorDeclaration>().where((m) => m.name == null).firstOrNull;
      }
    }
    return null;
  }

  /// Both exact and near-duplicate promotions need the same constructor
  /// edits. Insert fields and parameters at AST boundaries, so nested
  /// defaults, records, trailing commas and comments keep their spelling.
  List<String> _publish(
    String pubName,
    String normalized,
    List<({String baseType, String wrap, String paramSeed})> slots,
    bool authored,
  ) {
    final unit = parseString(content: normalized).unit;
    final ctor = _constructor(unit)!;
    final used = <String>{..._reservedFieldMembers, pubName};
    for (var t = unit.beginToken; !t.isEof; t = t.next!) {
      if (t.isIdentifier) used.add(t.lexeme);
    }
    String claim(String seed) {
      if (used.add(seed)) return seed;
      if (used.add('${seed}Alt')) return '${seed}Alt';
      for (var n = 2; ; n++) {
        if (used.add('$seed$n')) return '$seed$n';
      }
    }

    final names = [for (final s in slots) claim(s.paramSeed)];
    final fields = [for (final (i, s) in slots.indexed) (names[i], '${s.baseType}${s.wrap}')];
    final params = ctor.parameters.parameters;
    final args = [
      if (!params.any((p) => p.name?.lexeme == 'key')) 'super.key',
      for (final name in names) 'required this.$name',
    ].join(', ');
    var decl = normalized;
    if (fields.isNotEmpty) {
      final body = fields.map((f) => '  final ${f.$2} ${f.$1};').join('\n');
      decl = decl.replaceRange(ctor.end, ctor.end, '\n\n$body');
    }
    if (args.isNotEmpty) {
      final at = params.isEmpty ? ctor.parameters.leftParenthesis.end : params.first.offset;
      decl = decl.replaceRange(at, at, params.isEmpty ? '{$args}' : '$args, ');
    }
    liftedFields[pubName] = fields;
    addPublicComponent(pubName, _replaceIdentifiers(decl, {
      '__COMP_STATE__': '_${pubName}State',
      '__COMP__': pubName,
      for (final (i, name) in names.indexed) '__EXTRA_${i}__': name,
    }), isAuthoredJsx: authored);
    return names;
  }

  /// Inherited `Widget`/`StatelessWidget`/`StatefulWidget`/`State`/`Object`
  /// member names that a lifted parameter field must never collide with.
  static const _reservedFieldMembers = {
    'activate',
    'build',
    'canUpdate',
    'child',
    'children',
    'context',
    'createElement',
    'createState',
    'deactivate',
    'debugDescribeChildren',
    'debugFillProperties',
    'didChangeDependencies',
    'didUpdateWidget',
    'dispose',
    'hashCode',
    'initState',
    'key',
    'mounted',
    'noSuchMethod',
    'reassemble',
    'runtimeType',
    'setState',
    'styles',
    'toDiagnosticsNode',
    'toString',
    'toStringDeep',
    'toStringShallow',
    'toStringShort',
    'widget',
  };

  /// Normalizes screen-local `styles.*` references in a widget [decl]
  /// (`StatelessWidget` or `StatefulWidget`) into typed `__EXTRA_k__` slots
  /// (`<= 6` distinct slots, `<= 10` total params), cleanly stripping enclosing
  /// expression-level `const ` modifiers inside `build` when needed.
  ({String decl, int existingParams, List<({String baseType, String wrap, String paramSeed, String callExpr})> slots})?
  _extractLocalStyleSlots(
    String decl,
    String localName,
    Set<String> nullableStyleNames, {
    required bool isStateful,
    Map<String, String> styleTypes = const {},
  }) {
    final plan = DartConstPlan(decl);
    final ctor = plan._unit == null ? null : _constructor(plan._unit!);
    if (ctor == null || ctor.parameters.parameters.any((p) => !p.isNamed)) return null;
    final existingParams = ctor.parameters.parameters.where((p) => p.name?.lexeme != 'key').length;
    if (existingParams > 8) return null;
    final localMatches = plan._styles.where((m) => !sharedStyleNames.contains(m.$1));
    if (localMatches.isEmpty) return (decl: decl, existingParams: existingParams, slots: const []);
    final stateClassIdx = isStateful ? decl.indexOf('class ${localName}State extends State<') : -1;
    if (isStateful && stateClassIdx < 0) return null;

    final slotByKey = <String, int>{};
    final slots = <({String baseType, String wrap, String paramSeed, String callExpr})>[];
    final edits = <(int, int, String)>{};
    for (final (ident, node) in localMatches) {
      if (isStateful && node.offset <= stateClassIdx) return null;
      final hasCall = node is MethodInvocation;
      if (hasCall && node.argumentList.toSource() != '(context)') return null;
      if (!DartConstPlan._lift(node, edits)) return null;
      final type = styleTypes[ident];
      // No declaration means there is no safe type for a lifted field.
      if (type == null || type.isEmpty) return null;
      final isNullable = hasCall && (type.endsWith('?') || nullableStyleNames.contains(ident));
      final baseType = hasCall && type.endsWith('?') ? type.substring(0, type.length - 1) : type;
      final seed = _paramSeed(baseType);
      final wrap = hasCall ? '${isNullable ? '?' : ''} Function(BuildContext)' : '';
      final key = '$ident|$hasCall';
      var idx = slotByKey[key];
      if (idx == null) {
        if (slots.length >= 6 || existingParams + slots.length >= 10) return null;
        idx = slots.length;
        slotByKey[key] = idx;
        slots.add((baseType: baseType, wrap: wrap, paramSeed: seed, callExpr: 'styles.$ident'));
      }
      final refExpr = isStateful ? 'widget.__EXTRA_${idx}__' : '__EXTRA_${idx}__';
      edits.add((node.offset, node.end, hasCall ? '$refExpr(context)' : refExpr));
    }
    final rewritten = _applyTextEdits(decl, edits.toList());
    if (rewritten == null) return null;
    return (decl: rewritten, existingParams: existingParams, slots: slots);
  }

  /// Apply edits to real Dart tokens, including interpolations. The wrapper
  /// keeps expression fragments and declarations on the same token stream.
  /// Comments and literal text never produce identifier tokens.
  static String rewriteCallSites(String code, Map<String, PromotedComponentRef> promoted, {
    Map<String, String> expressions = const {},
    bool includeMembers = false,
  }) {
    if (!promoted.keys.any(code.contains) && !expressions.keys.any(code.contains)) return code;
    const prefix = 'void __scope() {\n';
    final unit = parseString(content: '$prefix$code\n;}', throwIfDiagnostics: false).unit;
    final edits = <(int, int, String)>[];
    for (var token = unit.beginToken; !token.isEof; token = token.next!) {
      if (token.isSynthetic || !token.isIdentifier) continue;
      final start = token.offset - prefix.length;
      if (start < 0 || start >= code.length) continue;
      if (token.next?.lexeme == ':') continue;
      if (!includeMembers && const {'.', '?.', '..', '?..', '#'}.contains(token.previous?.lexeme)) continue;
      for (final MapEntry(key: expr, value: replacement) in expressions.entries) {
        if (code.startsWith(expr, start)) edits.add((start, start + expr.length, replacement));
      }
      final ref = promoted[token.lexeme];
      if (ref == null) continue;
      edits.add((start, token.end - prefix.length, ref.pubName));
      final open = token.next;
      if (ref.extraArgs.isEmpty || open == null || open.lexeme != '(') continue;
      final args = [for (final (p, expr) in ref.extraArgs) '$p: $expr'].join(', ');
      final at = open.end - prefix.length;
      edits.add((at, at, open.next?.lexeme == ')' ? args : '$args, '));
    }
    return _applyTextEdits(code, edits) ?? code;
  }

  static String _replaceIdentifiers(String code, Map<String, String> names) => rewriteCallSites(
    code, {for (final e in names.entries) e.key: PromotedComponentRef(e.value)}, includeMembers: true,
  );

  static bool _hasOnlyOwnPrivateRefs(String decl, String localName, {required bool isStateful}) {
    final code = stripDartStringsAndComments(decl);
    final allowedPrivate = <String>{localName, if (isStateful) '${localName}State'};
    for (final m in _privateClassRefRx.allMatches(code)) {
      if (!allowedPrivate.contains(m[1]!)) return false;
    }
    final localPrivates = <String>{
      for (final m in _localPrivateDeclRx.allMatches(code)) m[1]!,
    };
    for (final m in _privateValueRefRx.allMatches(code)) {
      if (!localPrivates.contains(m[1]!)) return false;
    }
    return true;
  }

  static String _normalizeDecl(String decl, String localName, {required bool isStateful}) {
    return _replaceIdentifiers(decl, {
      if (isStateful) '${localName}State': '__COMP_STATE__',
      localName: '__COMP__',
    });
  }

  /// Freezes cross-page components seen in `>= 2` distinct screens using
  /// iterative bottom-up promotion (leaf widgets first, then parent widgets that
  /// compose already-promoted shared widgets) and claims collision-free public
  /// names from [names].
  void freeze(DartNames names) {
    if (frozen) return;
    frozen = true;
    var remaining = List.of(_candidates);
    while (remaining.isNotEmpty) {
      final screensByKey = <String, Set<String>>{};
      final sitesByKey = <String, List<({String screenId, String localName, List<String> callExprs})>>{};
      final keyInfo =
          <
            String,
            ({
              String norm,
              String suggestedName,
              int existingParams,
              bool isAuthoredJsx,
              List<({String baseType, String wrap, String paramSeed})> slotDefs,
            })
          >{};

      for (final c in remaining) {
        var decl = c.decl;
        final promotedForScreen = _screenMap[c.screenId];
        if (promotedForScreen != null && promotedForScreen.isNotEmpty) {
          decl = rewriteCallSites(decl, promotedForScreen);
        }
        if (!_hasOnlyOwnPrivateRefs(decl, c.localName, isStateful: c.isStateful)) continue;
        final extracted = _extractLocalStyleSlots(decl, c.localName, c.nullableStyleNames,
          isStateful: c.isStateful,
          styleTypes: c.styleTypes,
        );
        if (extracted == null) continue;
        final norm = _normalizeDecl(extracted.decl, c.localName, isStateful: c.isStateful);
        final slotTypes = [for (final s in extracted.slots) '${_styleSupertype(s.baseType)}${s.wrap}'];
        final key = slotTypes.isEmpty ? norm : '$norm\n@@SLOTS:${slotTypes.join(',')}';
        screensByKey.putIfAbsent(key, () => {}).add(c.screenId);
        sitesByKey.putIfAbsent(key, () => []).add((
          screenId: c.screenId,
          localName: c.localName,
          callExprs: [for (final s in extracted.slots) s.callExpr],
        ));
        final rawSuggested = c.localName.substring(1);
        final strippedSuggested = rawSuggested.replaceFirst(RegExp(r'\d+$'), '');
        final suggested = strippedSuggested.isNotEmpty && RegExp(r'^[A-Z]').hasMatch(strippedSuggested)
            ? strippedSuggested
            : rawSuggested;
        final seen = keyInfo[key];
        keyInfo[key] = (
          norm: norm,
          suggestedName: seen?.suggestedName ?? suggested,
          existingParams: extracted.existingParams,
          isAuthoredJsx: (seen?.isAuthoredJsx ?? false) || c.isAuthoredJsx,
          slotDefs: [
            for (final (i, s) in extracted.slots.indexed)
              (
                baseType: seen == null ? s.baseType : _joinStyleTypes(seen.slotDefs[i].baseType, s.baseType),
                wrap: s.wrap,
                paramSeed: seen?.slotDefs[i].paramSeed ?? s.paramSeed,
              ),
          ],
        );
      }

      var promotedAny = false;
      for (final MapEntry(key: key, value: screens) in screensByKey.entries) {
        if (screens.length < 2) continue;
        final info = keyInfo[key]!;
        if (_isNoisyTextStyleFragment(
          info.norm,
          info.existingParams,
          info.slotDefs,
          isAuthoredJsx: info.isAuthoredJsx,
        )) {
          continue;
        }
        promotedAny = true;
        final pubName = names.claim(
          info.suggestedName,
          alternative: '${info.suggestedName}Widget',
          avoid: flutterSdkPublicNames,
        );
        final paramNames = _publish(pubName, info.norm, info.slotDefs, info.isAuthoredJsx);
        for (final site in sitesByKey[key]!) {
          final extraArgs = [
            for (var i = 0; i < paramNames.length; i++) (paramNames[i], site.callExprs[i]),
          ];
          (_screenMap[site.screenId] ??= {})[site.localName] = PromotedComponentRef(pubName, extraArgs);
        }
      }
      if (!promotedAny) break;
      remaining = [
        for (final c in remaining)
          if (!(_screenMap[c.screenId]?.containsKey(c.localName) ?? false)) c,
      ];
    }
    _unifyNearDuplicateCandidates(remaining, names);
    _computeTransitiveRequirements();
  }

  /// Safe near-duplicate unification across remaining unpromoted stateless
  /// candidates spanning `>= 2` screens: merges identical-structure widgets
  /// differing in `<= 3` typed scalar/color/style/EdgeInsets leaves instead of
  /// leaving duplicated private widgets or emitting `_alt`/`_b`/`_widget` copies.
  void _unifyNearDuplicateCandidates(
    List<
      ({
        String screenId,
        String localName,
        bool isStateful,
        bool isAuthoredJsx,
        String decl,
        Set<String> nullableStyleNames,
        Map<String, String> styleTypes,
      })
    >
    remaining,
    DartNames names,
  ) {
    if (remaining.length < 2) return;
    final color = RegExp(r'^Color\(0x[0-9A-Fa-f]{8}\)$');
    final padding = RegExp(r'^EdgeInsets\.(?:all|symmetric|only|fromLTRB)\([^()]*\)$');

    ({
      String skel,
      String baseDecl,
      List<({Expression node, String raw, String baseType, String paramSeed})> leaves,
      List<({String baseType, String wrap, String paramSeed, String callExpr})> styleSlots,
      int existingParams,
    })?
    abstractCand(String decl, String localName, Set<String> nullableStyles, Map<String, String> styleTypes) {
      final extracted = _extractLocalStyleSlots(
        decl,
        localName,
        nullableStyles,
        isStateful: false,
        styleTypes: styleTypes,
      );
      if (extracted == null) return null;
      final existing = extracted.existingParams;
      if (existing + extracted.slots.length > 5) return null;
      final norm = _normalizeDecl(extracted.decl, localName, isStateful: false);
      final plan = DartConstPlan(norm);
      final leaves = <({Expression node, String raw, String baseType, String paramSeed})>[];
      final out = StringBuffer();
      var cursor = 0;
      final candidates = [...plan._leaves, for (final (_, node) in plan._styles) node]
        ..sort((a, b) => a.offset.compareTo(b.offset));
      for (final node in candidates) {
        if (node.offset < cursor) continue;
        final start = DartConstPlan._constToken(node)?.next?.offset ?? node.offset;
        final raw = norm.substring(start, node.end);
        final type = switch (node) {
          SimpleStringLiteral() => 'String',
          PrefixedIdentifier() => styleTypes[node.identifier.name],
          _ when color.hasMatch(raw) => 'Color',
          _ when padding.hasMatch(raw) => 'EdgeInsets',
          _ => null,
        };
        if (type == null || !DartConstPlan._lift(node, {})) continue;
        final seed = node is SimpleStringLiteral ? 'text' : _paramSeed(type);
        out.write(norm.substring(cursor, node.offset));
        out.write('@@LEAF_${leaves.length}:$type@@');
        leaves.add((node: node, raw: raw, baseType: type, paramSeed: seed));
        cursor = node.end;
      }
      if (leaves.isEmpty) return null;
      out.write(norm.substring(cursor));
      final slotSig = [for (final s in extracted.slots) '${_styleSupertype(s.baseType)}${s.wrap}'].join(',');
      return (
        skel: '${out.toString()}\n@@SLOTS:$slotSig',
        baseDecl: norm,
        leaves: leaves,
        styleSlots: extracted.slots,
        existingParams: existing,
      );
    }

    final bySkel =
        <
          String,
          List<
            ({
              String screenId,
              String localName,
              bool isAuthoredJsx,
              String baseDecl,
              List<({Expression node, String raw, String baseType, String paramSeed})> leaves,
              List<({String baseType, String wrap, String paramSeed, String callExpr})> styleSlots,
              int existingParams,
            })
          >
        >{};

    for (final c in remaining) {
      if (c.isStateful) continue;
      if (_screenMap[c.screenId]?.containsKey(c.localName) ?? false) continue;
      var decl = c.decl;
      final promotedForScreen = _screenMap[c.screenId];
      if (promotedForScreen != null && promotedForScreen.isNotEmpty) {
        decl = rewriteCallSites(decl, promotedForScreen);
      }
      if (!_hasOnlyOwnPrivateRefs(decl, c.localName, isStateful: false)) continue;
      final abs = abstractCand(decl, c.localName, c.nullableStyleNames, c.styleTypes);
      if (abs == null) continue;
      bySkel.putIfAbsent(abs.skel, () => []).add((
        screenId: c.screenId,
        localName: c.localName,
        isAuthoredJsx: c.isAuthoredJsx,
        baseDecl: abs.baseDecl,
        leaves: abs.leaves,
        styleSlots: abs.styleSlots,
        existingParams: abs.existingParams,
      ));
    }

    for (final group in bySkel.values) {
      final screens = {for (final g in group) g.screenId};
      if (screens.length < 2) continue;
      final first = group.first;
      final leafCount = first.leaves.length;
      final differ = <int>[
        for (var i = 0; i < leafCount; i++)
          if (group.any((g) => g.leaves[i].raw != first.leaves[i].raw)) i,
      ];
      if (differ.isEmpty) continue;
      // Group identical value series across differing leaves into single parameters.
      final seriesIdx = <String, int>{};
      final extraLeafSlots = <({String baseType, String paramSeed, int repIdx, List<int> leafIndices})>[];
      for (final i in differ) {
        final ser = '${first.leaves[i].baseType}::${[for (final g in group) g.leaves[i].raw].join('|||')}';
        if (seriesIdx[ser] case final idx?) {
          extraLeafSlots[idx].leafIndices.add(i);
        } else {
          seriesIdx[ser] = extraLeafSlots.length;
          extraLeafSlots.add((
            baseType: first.leaves[i].baseType,
            paramSeed: first.leaves[i].paramSeed,
            repIdx: i,
            leafIndices: [i],
          ));
        }
      }
      if (extraLeafSlots.length > 3) continue;
      final totalSlots = first.styleSlots.length + extraLeafSlots.length;
      if (first.existingParams + totalSlots > 8) continue;

      final combinedSlotDefs = <({String baseType, String wrap, String paramSeed})>[
        for (var i = 0; i < first.styleSlots.length; i++)
          (
            baseType: group.fold<String>(
              first.styleSlots[i].baseType,
              (acc, g) => _joinStyleTypes(acc, g.styleSlots[i].baseType),
            ),
            wrap: first.styleSlots[i].wrap,
            paramSeed: first.styleSlots[i].paramSeed,
          ),
        for (final s in extraLeafSlots) (baseType: s.baseType, wrap: '', paramSeed: s.paramSeed),
      ];
      final isAuthored = group.any((g) => g.isAuthoredJsx);
      if (_isNoisyTextStyleFragment(
        first.baseDecl,
        first.existingParams,
        combinedSlotDefs,
        isAuthoredJsx: isAuthored,
      )) {
        continue;
      }

      // Build edits on `first.baseDecl` for the newly abstracted leaf slots + strip enclosing `const `.
      final edits = <(int, int, String)>{};
      for (var k = 0; k < extraLeafSlots.length; k++) {
        final slotNum = first.styleSlots.length + k;
        for (final li in extraLeafSlots[k].leafIndices) {
          final node = first.leaves[li].node;
          DartConstPlan._lift(node, edits);
          edits.add((node.offset, node.end, '__EXTRA_${slotNum}__'));
        }
      }
      final templated = _applyTextEdits(first.baseDecl, edits.toList());
      if (templated == null) continue;

      final rawSuggested = first.localName.substring(1);
      final strippedSuggested = rawSuggested.replaceFirst(RegExp(r'\d+$'), '');
      final suggested = strippedSuggested.isNotEmpty && RegExp(r'^[A-Z]').hasMatch(strippedSuggested)
          ? strippedSuggested
          : rawSuggested;
      final pubName = names.claim(suggested, alternative: '${suggested}Widget', avoid: flutterSdkPublicNames);
      final paramNames = _publish(pubName, templated, combinedSlotDefs, isAuthored);
      for (final site in group) {
        final siteExprs = <String>[
          for (final s in site.styleSlots) s.callExpr,
          for (final s in extraLeafSlots) site.leaves[s.repIdx].raw,
        ];
        final extraArgs = [for (var i = 0; i < paramNames.length; i++) (paramNames[i], siteExprs[i])];
        (_screenMap[site.screenId] ??= {})[site.localName] = PromotedComponentRef(pubName, extraArgs);
      }
    }
  }

  /// Map of `localPrivateClass -> PromotedComponentRef` promoted out of [screenId].
  Map<String, PromotedComponentRef> promotedFor(String screenId) => _screenMap[screenId] ?? const {};

  bool componentUsesNavigation(String pubName) => _navByName[pubName] ?? false;

  bool componentUsesRequests(String pubName) => _reqByName[pubName] ?? false;

  bool componentUsesFormControls(String pubName) => _formsByName[pubName] ?? false;

  bool componentUsesSelectPopup(String pubName) => _selectByName[pubName] ?? false;

  static String _camelToSnakeComponent(String name) {
    final clean = name.replaceFirst(RegExp(r'^_+'), '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    if (clean.isEmpty) return 'component';
    final s = clean
        .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]}_${m[2]}')
        .replaceAllMapped(RegExp(r'([A-Z]+)([A-Z][a-z])'), (m) => '${m[1]}_${m[2]}')
        .toLowerCase();
    return RegExp(r'^[a-z]').hasMatch(s) ? s : 'component_$s';
  }

  /// Renders a single Dart library unit at [fromFile] with exact minimal imports
  /// derived from [bodyParts], updating aggregate [importsMaterial] / [importsCssBox].
  String _renderUnit(
    String fromFile,
    List<String> bodyParts, {
    required SrcPaths paths,
    required String header,
    List<String> extraRelImports = const [],
  }) {
    final parts = List<String>.of(bodyParts);
    if (parts.any(usesWordJoinerInterpolation)) {
      parts.add(
        "/// Keeps a slash and the next letter together at a line break.\nconst _wordJoiner = '\\u2060';",
      );
    }
    final joined = parts.join('\n');
    final codeOnly = stripDartStringsAndComments(joined);
    final usesAsync = RegExp(r'(?<![.\w])Timer\b').hasMatch(codeOnly);
    final usesMath = RegExp(r'(?<![.\w])math\.').hasMatch(codeOnly);
    final usesUi = RegExp(r'(?<![.\w])ImageFilter\b').hasMatch(codeOnly);
    final coreCssBoxImports = cssBoxImportsFor(codeOnly);
    final usesRuntime = useCssBoxRuntime && usesCssBoxRuntime(codeOnly, stripped: true);
    final usesStates = useCssBoxRuntime && usesCssBoxStates(codeOnly, library: true);
    final cssBoxImports = <String>[
      ...coreCssBoxImports,
      if (usesRuntime) "import 'package:css_box/runtime.dart';",
      if (usesStates) "import 'package:css_box/states.dart';",
    ];
    final foundationSymbols = <String>[
      if (RegExp(r'(?<![.\w])TargetPlatform\.').hasMatch(codeOnly)) 'TargetPlatform',
      if (RegExp(r'(?<![.\w])defaultTargetPlatform\b').hasMatch(codeOnly)) 'defaultTargetPlatform',
      if (RegExp(r'(?<![.\w])kIsWeb\b').hasMatch(codeOnly)) 'kIsWeb',
    ];
    final materialSymbols = <String>[
      if (RegExp(r'(?<![.\w])Checkbox\s*\(').hasMatch(codeOnly)) 'Checkbox',
      if (RegExp(r'(?<![.\w])Icons\.').hasMatch(codeOnly)) 'Icons',
      if (RegExp(r'(?<![.\w])LinearProgressIndicator\s*\(').hasMatch(codeOnly)) 'LinearProgressIndicator',
      if (RegExp(r'(?<![.\w])Radio\s*\(').hasMatch(codeOnly)) 'Radio',
    ];
    if (materialSymbols.isNotEmpty) importsMaterial = true;
    if (coreCssBoxImports.isNotEmpty) importsCssBox = true;
    final usesBytes = codeOnly.contains('Uint8List') && DartConstPlan.hasIdentifier(joined, 'Uint8List');
    final usesServices = RegExp(r'(?<![.\w])LogicalKeyboardKey\.').hasMatch(codeOnly);
    final usesSvg = RegExp(r'(?<![.\w])(?:SvgPicture\.|SvgTheme\s*\()').hasMatch(codeOnly);
    final usesNav = routeScopeGoRx.hasMatch(codeOnly);
    final hasFormWidgets = htmlFormControlCallRx.hasMatch(codeOnly);
    final directReq = htmlRequestRuntimeRx.hasMatch(codeOnly);
    final usesReq = directReq || (hasFormWidgets && (webLinks || useRequestRuntimeForForms));
    final usesForms = hasFormWidgets && !usesReq;
    final usesPlaceholders = RegExp(r'(?<![.\w])(?:StatusBar|TabBar|HomeIndicator|Icon)Slot\s*\(').hasMatch(codeOnly);
    final usesSharedStyles = RegExp(r'(?<![.\w])styles\.').hasMatch(codeOnly);
    final usesTokens =
        RegExp(r'\b(?:AppTokens|AppColors)\.').hasMatch(codeOnly) ||
        codeOnly.contains('pictures(') ||
        (!useCssBoxRuntime &&
            (codeOnly.contains('context.isDark') ||
                RegExp(r'\bcontext\.[wh]\b').hasMatch(codeOnly) ||
                RegExp(r'\.bp(?:<[^>]+>)?\(').hasMatch(codeOnly))) ||
        dartUnitRefsAnyIdentifier(parts.join('\n\n'), tokenNames);
    final relImports = <String>[
      if (!useCssBoxRuntime && usesForms) "import '${SrcPaths.relativeUri(fromFile, paths.formControls)}';",
      if (!useCssBoxRuntime && usesReq) "import '${SrcPaths.relativeUri(fromFile, paths.htmlRequest)}';",
      if (!useCssBoxRuntime && usesNav) "import '${SrcPaths.relativeUri(fromFile, paths.navigation)}';",
      if (usesPlaceholders) "import '${SrcPaths.relativeUri(fromFile, paths.placeholders)}';",
      if (usesSharedStyles) "import '${SrcPaths.relativeUri(fromFile, paths.sharedStyles)}' as styles;",
      if (usesTokens) "import '${SrcPaths.relativeUri(fromFile, paths.tokens)}';",
      for (final rel in extraRelImports) "import '$rel';",
    ]..sort();

    return [
      header,
      if (usesAsync) "import 'dart:async' show Timer;",
      if (usesMath) "import 'dart:math' as math;",
      if (usesBytes) "import 'dart:typed_data' show Uint8List;",
      if (usesUi) "import 'dart:ui' show ImageFilter;",
      if (usesAsync || usesMath || usesUi || usesBytes) '',
      ...cssBoxImports,
      ...hostTarget.importsFor(codeOnly),
      if (foundationSymbols.isNotEmpty)
        "import 'package:flutter/foundation.dart' show ${foundationSymbols.join(', ')};",
      if (materialSymbols.isNotEmpty) '// ignore: deprecated_member_use',
      if (materialSymbols.isNotEmpty) "import 'package:flutter/material.dart' show ${materialSymbols.join(', ')};",
      if (usesServices) "import 'package:flutter/services.dart' show LogicalKeyboardKey;",
      "import 'package:flutter/widgets.dart';",
      if (usesSvg) "import 'package:flutter_svg/flutter_svg.dart';",
      if (relImports.isNotEmpty) '',
      ...relImports,
      for (final p in parts) ...['', p],
      '',
    ].join('\n');
  }

  String get _hoverClassName => useCssBoxRuntime ? 'NotifierHoverRegion' : 'HoverRegion';

  List<String> get _helperParts => [
      if (shareInteract) interactHelperSource(withCursor: true, public: true),
      if (shareFocusWithin) focusWithinHelperSource(public: true),
      if (shareFocusState) focusStateHelperSource(public: true),
      if (shareKeyframeDriver) publicKeyframeDriverSource,
      if (shareLocalHover)
        hoverRegionSource(
          className: _hoverClassName,
          withNotifier: shareLocalHoverNotifier,
          withCursor: shareLocalHoverCursor,
        ),
      if (shareUnfocus) '/// Dismisses the active focus node.\nvoid unfocus() => FocusManager.instance.primaryFocus?.unfocus();',
  ];

  /// Renders `components.dart` (at [paths.components]), or null when nothing was shared.
  String? renderFile({SrcPaths paths = const SrcPaths(PackageLayout.flat)}) {
    if (isEmpty) return null;
    importsMaterial = false;
    importsCssBox = false;
    final bodyParts = <String>[
      ..._helperParts,
      for (final p in _promoted) p.decl,
      for (final e in _privateSvgs.entries) "const ${e.value} = ${_rawLiteral(e.key)};",
    ];
    return _renderUnit(
      paths.components,
      bodyParts,
      paths: paths,
      header: '// Generated by h2f: UI components and helpers shared across screens.',
    );
  }

  /// Renders promoted public components as individual files under
  /// `lib/src/components/<snake_name>.dart`, optional `components/helpers.dart`
  /// when local runtime helpers are needed, and a barrel `components/components.dart`
  /// (plus a thin flat `components.dart` re-export when `paths.layout == PackageLayout.flat`).
  Map<String, String> renderSplitFiles({SrcPaths paths = const SrcPaths(PackageLayout.flat)}) {
    if (isEmpty) return const {};
    if (_promoted.isEmpty) {
      final single = renderFile(paths: paths);
      return single == null ? const {} : {paths.components: single};
    }

    importsMaterial = false;
    importsCssBox = false;
    final out = <String, String>{};
    final helperParts = _helperParts;
    final helperSymbols = <String>[
      if (shareInteract) 'Interact',
      if (shareFocusWithin) 'FocusWithin',
      if (shareFocusState) 'FocusState',
      if (shareKeyframeDriver) 'KeyframeDriver',
      if (shareLocalHover) _hoverClassName,
      if (shareUnfocus) 'unfocus',
    ];
    final hasHelpers = helperParts.isNotEmpty;
    if (hasHelpers) {
      out[paths.componentHelpers] = _renderUnit(
        paths.componentHelpers,
        helperParts,
        paths: paths,
        header: '// Generated by h2f: shared runtime helpers for components.',
      );
    }

    // Assign collision-free snake_case filenames under `components/`, coalescing
    // tiny unauthored non-JSX leaf helper components (< 35 LOC, when >= 2 exist)
    // into `components/parts.dart` to avoid repeated import-header boilerplate
    // while keeping dedicated files for all authored JSX and >= 35 LOC components.
    final tinyUnauthored = [
      for (final p in _promoted)
        if (!p.isAuthoredJsx && p.decl.split('\n').length < 35) p,
    ];
    final coalesceTiny = tinyUnauthored.length >= 2;
    final tinyNames = coalesceTiny ? {for (final p in tinyUnauthored) p.name} : const <String>{};
    final usedStems = <String>{'components', 'helpers', if (coalesceTiny) 'parts'};
    final fileByComp = <String, String>{};
    for (final p in _promoted) {
      if (tinyNames.contains(p.name)) {
        fileByComp[p.name] = 'parts.dart';
        continue;
      }
      var stem = _camelToSnakeComponent(p.name);
      if (usedStems.contains(stem)) {
        final alt = '${stem}_widget';
        if (!usedStems.contains(alt)) {
          stem = alt;
        } else {
          for (var n = 2; ; n++) {
            final cand = '${stem}_$n';
            if (!usedStems.contains(cand)) {
              stem = cand;
              break;
            }
          }
        }
      }
      usedStems.add(stem);
      fileByComp[p.name] = '$stem.dart';
    }

    for (final p in _promoted) {
      if (tinyNames.contains(p.name)) continue;
      final fileName = fileByComp[p.name]!;
      final relPath = paths.componentFile(fileName);
      final codeOnly = stripDartStringsAndComments(p.decl);
      final extraRelImports = <String>{
        if (hasHelpers && helperSymbols.any((h) => RegExp('(?<![.\\w])${RegExp.escape(h)}\\b').hasMatch(codeOnly)))
          'helpers.dart',
        for (final other in _promoted)
          if (other.name != p.name && RegExp('(?<![.\\w])${RegExp.escape(other.name)}\\b').hasMatch(codeOnly))
            fileByComp[other.name]!,
      }.toList();
      final localSvgs = <String>[
        for (final e in _privateSvgs.entries)
          if (RegExp('(?<![.\\w])${RegExp.escape(e.value)}\\b').hasMatch(codeOnly))
            "const ${e.value} = ${_rawLiteral(e.key)};",
      ];
      out[relPath] = _renderUnit(
        relPath,
        [p.decl, ...localSvgs],
        paths: paths,
        header: '// Generated by h2f: shared ${p.name} component.',
        extraRelImports: extraRelImports,
      );
    }

    if (coalesceTiny) {
      final relPath = paths.componentFile('parts.dart');
      final partsCode = stripDartStringsAndComments([for (final p in tinyUnauthored) p.decl].join('\n'));
      final extraRelImports = <String>{
        if (hasHelpers && helperSymbols.any((h) => RegExp('(?<![.\\w])${RegExp.escape(h)}\\b').hasMatch(partsCode)))
          'helpers.dart',
        for (final other in _promoted)
          if (!tinyNames.contains(other.name) &&
              RegExp('(?<![.\\w])${RegExp.escape(other.name)}\\b').hasMatch(partsCode))
            fileByComp[other.name]!,
      }.toList();
      final localSvgs = <String>[
        for (final e in _privateSvgs.entries)
          if (RegExp('(?<![.\\w])${RegExp.escape(e.value)}\\b').hasMatch(partsCode))
            "const ${e.value} = ${_rawLiteral(e.key)};",
      ];
      out[relPath] = _renderUnit(
        relPath,
        [for (final p in tinyUnauthored) p.decl, ...localSvgs],
        paths: paths,
        header: '// Generated by h2f: shared leaf helper components.',
        extraRelImports: extraRelImports,
      );
    }

    final barrelExports = <String>{
      if (hasHelpers) 'helpers.dart',
      ...fileByComp.values,
    }.toList()..sort();
    out[paths.componentsBarrel] = [
      '// Generated by h2f: UI components and helpers shared across screens.',
      for (final f in barrelExports) "export '$f';",
      '',
    ].join('\n');

    if (paths.components != paths.componentsBarrel) {
      out[paths.components] = [
        '// Generated by h2f: UI components and helpers shared across screens.',
        "export '${SrcPaths.relativeUri(paths.components, paths.componentsBarrel)}';",
        '',
      ].join('\n');
    }
    return out;
  }
}

/// Index constant uses once, then follow the edges from a changed style to
/// the declarations and expressions that depend on it. Variable lists are
/// keyed by their AST nodes, so a local name in one build never leaks to
/// another. Hard requirements travel in the reverse direction.
final class DartConstPlan extends RecursiveAstVisitor<void> {
  DartConstPlan(this.source, {String qualifierPrefix = 'styles.'})
      : _prefix = qualifierPrefix.endsWith('.') ? qualifierPrefix.substring(0, qualifierPrefix.length - 1) : qualifierPrefix {
    var parsed = parseString(content: source, throwIfDiagnostics: false);
    if (parsed.errors.isNotEmpty) {
      // The public helper also accepts a statement list or a single expression.
      const wrapper = 'void _fragment() {\n';
      parsed = parseString(content: '$wrapper$source\n;}', throwIfDiagnostics: false);
      if (parsed.errors.isNotEmpty) return;
      _offset = wrapper.length;
    }
    _unit = parsed.unit;
    parsed.unit.accept(this);
    for (final (name, node) in _reads) {
      _index(name, node);
    }
    _reads.clear();
    _bindings.clear();
  }

  final String source, _prefix;
  CompilationUnit? _unit;
  int _offset = 0;
  final _reads = <(String, Expression)>[];
  final _bindings = <AstNode, Map<String, Object>>{};
  final _uses = <Object, Set<Token>>{};
  final _dependents = <Object, Set<VariableDeclarationList>>{};
  final _dependencies = <Object, Set<Object>>{};
  final _pinned = <Object>{};
  final _external = <Object>{};
  final _styles = <(String, Expression)>[];
  final _leaves = <Expression>[];

  @override
  void visitVariableDeclarationList(VariableDeclarationList node) {
    final scope = node.parent?.parent;
    if (scope != null) {
      final names = _bindings[scope] ??= {};
      for (final v in node.variables) {
        names[v.name.lexeme] = node;
      }
    }
    super.visitVariableDeclarationList(node);
  }

  @override
  void visitFormalParameterList(FormalParameterList node) {
    final names = _bindings[node.parent!] ??= {};
    for (final p in node.parameters) {
      if (p.name case final n?) names[n.lexeme] = p;
    }
    super.visitFormalParameterList(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (!node.isQualified && !node.inDeclarationContext() && node.parent is! Label) {
      _reads.add((node.name, node));
    }
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (node.prefix.name == _prefix) {
      _reads.add((node.identifier.name, node));
    } else {
      super.visitPrefixedIdentifier(node);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target case SimpleIdentifier(name: final name) when name == _prefix) {
      _reads.add((node.methodName.name, node));
      node.argumentList.accept(this);
    } else {
      if (node.methodName.name == 'Color' || node.target?.toSource() == 'EdgeInsets') _leaves.add(node);
      super.visitMethodInvocation(node);
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.type.name.lexeme;
    if (type == 'Color' || type == 'EdgeInsets') _leaves.add(node);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    final parent = node.parent;
    if (parent is ArgumentList && parent.arguments.first == node) {
      final call = parent.parent;
      if (call is MethodInvocation && call.methodName.name == 'Text' ||
          call is InstanceCreationExpression && call.constructorName.toSource() == 'Text') {
        _leaves.add(node);
      }
    }
  }

  Object? _binding(AstNode node, String name) {
    for (var cur = node.parent; cur != null; cur = cur.parent) {
      if (_bindings[cur]?[name] case final binding?) return binding;
    }
    return null;
  }

  static Token? _constToken(AstNode node) => switch (node) {
    InstanceCreationExpression n when n.keyword?.keyword == Keyword.CONST => n.keyword,
    TypedLiteral n => n.constKeyword,
    RecordLiteral n => n.constKeyword,
    DotShorthandConstructorInvocation n => n.constKeyword,
    _ => null,
  };

  void _index(String name, Expression node) {
    final Object key;
    if (node is SimpleIdentifier) {
      final local = _binding(node, name);
      if (local == null && _prefix.isNotEmpty) return;
      key = local ?? name;
    } else {
      if (_binding(node, _prefix) != null) return;
      _styles.add((name, node));
      key = name;
    }
    for (var cur = node.parent; cur != null; cur = cur.parent) {
      if (_constToken(cur) case final t?) (_uses[key] ??= {}).add(t);
      if (cur is VariableDeclarationList && cur.isConst) {
        (_dependents[key] ??= {}).add(cur);
        (_dependencies[cur] ??= {}).add(key);
        if (cur.parent is FieldDeclaration || cur.parent is TopLevelVariableDeclaration) _external.add(cur);
        break;
      }
      if (cur is FormalParameterDefaultClause || cur is Annotation ||
          cur is ConstructorDeclaration && cur.constKeyword != null) {
        _pinned.add(key);
        break;
      }
      if (cur is FunctionBody) break;
    }
  }

  Set<Object> _closure(Iterable<Object> roots, Map<Object, Set<Object>> edges) {
    final seen = Set<Object>.of(roots);
    final queue = seen.toList();
    for (var i = 0; i < queue.length; i++) {
      final next = edges[queue[i]];
      if (next != null) queue.addAll(next.where(seen.add));
    }
    return seen;
  }

  /// Fields and file constants may have consumers in a different part.
  Set<String> get requiredNames =>
      _closure({..._pinned, ..._external}, _dependencies).whereType<String>().toSet();

  Set<String> get constantNames => {
    for (final key in {..._uses.keys, ..._dependents.keys, ..._pinned})
      if (key is String) key
      else if (_prefix.isEmpty && key is VariableDeclarationList && key.parent is TopLevelVariableDeclaration)
        for (final v in key.variables) v.name.lexeme,
  };

  static (int, int, String) _remove(Token token, int offset) {
    final next = token.next!;
    final end = next.precedingComments == null ? next.offset : token.end;
    return (token.offset - offset, end - offset, '');
  }

  String rewrite(Set<String> finalized) {
    final protected = _closure(_pinned, _dependencies);
    final edits = <(int, int, String)>{};
    for (final key in _closure(finalized.where((k) => !protected.contains(k)), _dependents)) {
      if (key is VariableDeclarationList) {
        final keyword = key.keyword!;
        edits.add((keyword.offset - _offset, keyword.end - _offset, 'final'));
      }
      for (final t in _uses[key] ?? const <Token>{}) {
        edits.add(_remove(t, _offset));
      }
    }
    return SharedComponents._applyTextEdits(source, edits.toList()) ?? source;
  }

  static Expression? _expression(String code) {
    final result = parseString(content: 'final _value = $code;', throwIfDiagnostics: false);
    if (result.errors.isNotEmpty || result.unit.declarations.length != 1) return null;
    final decl = result.unit.declarations.single;
    return decl is TopLevelVariableDeclaration && decl.variables.variables.length == 1
        ? decl.variables.variables.single.initializer
        : null;
  }

  /// Standalone style records may have no originating IR node.
  static String? constructorType(String expr) => switch (_expression(expr)) {
    InstanceCreationExpression c => c.constructorName.type.toSource(),
    MethodInvocation(target: null, :final methodName) => methodName.name,
    MethodInvocation(target: SimpleIdentifier t) => t.name,
    SimpleStringLiteral() => 'String',
    IntegerLiteral() => 'int',
    DoubleLiteral() => 'double',
    BooleanLiteral() => 'bool',
    _ => null,
  };

  static bool hasIdentifier(String code, String name) {
    final unit = parseString(content: code, throwIfDiagnostics: false).unit;
    for (var t = unit.beginToken; !t.isEof; t = t.next!) {
      if (t.isIdentifier && t.lexeme == name) return true;
    }
    return false;
  }

  /// A literal-hoist candidate must begin on a token, never inside the
  /// payload of another string or a comment.
  static Set<int> tokenStarts(String code) {
    final parsed = parseString(content: code, throwIfDiagnostics: false);
    if (parsed.errors.isNotEmpty) return const {};
    return {for (var t = parsed.unit.beginToken; !t.isEof; t = t.next!) t.offset};
  }

  /// Keep the original spelling of arguments shared by both copyWith
  /// passes. Comments stay attached to their original declaration.
  static ({String name, String ctor, List<(String, String)> args})? styleDeclaration(String source) {
    final parsed = parseString(content: source, throwIfDiagnostics: false);
    if (parsed.errors.isNotEmpty || parsed.unit.declarations.length != 1) return null;
    final decl = parsed.unit.declarations.single;
    if (decl is! TopLevelVariableDeclaration || !decl.variables.isConst || decl.variables.variables.length != 1) {
      return null;
    }
    final variable = decl.variables.variables.single;
    final expr = variable.initializer;
    if (expr is! MethodInvocation || expr.target != null) return null;
    final ctor = expr.methodName.name;
    if (ctor != 'BoxDecoration' && ctor != 'TextStyle') return null;
    for (var t = parsed.unit.beginToken; ; t = t.next!) {
      if (t.precedingComments != null) return null;
      if (t.isEof) break;
    }
    final args = _arguments(expr, source, 0);
    return args == null ? null : (name: variable.name.lexeme, ctor: ctor, args: args);
  }

  static List<(String, String)>? namedArgs(String args) {
    final expr = _expression('_ctor($args)');
    return expr is MethodInvocation ? _arguments(expr, args, 'final _value = _ctor('.length) : null;
  }

  static List<(String, String)>? _arguments(MethodInvocation expr, String source, int offset) {
    for (var t = expr.beginToken; t.offset <= expr.endToken.offset; t = t.next!) {
      if (t.precedingComments != null) return null;
    }
    final result = <(String, String)>[];
    for (final arg in expr.argumentList.arguments) {
      if (arg is! NamedArgument) return null;
      final value = arg.argumentExpression;
      result.add((arg.name.lexeme, source.substring(value.offset - offset, value.end - offset)));
    }
    return result;
  }

  /// Drop only actual const tokens inside a new enclosing constant.
  static String implicitConst(String code) {
    if (!code.contains('const')) return code;
    final expr = _expression(code);
    if (expr == null) return code;
    final edits = <(int, int, String)>[];
    for (var t = expr.beginToken; t.offset < expr.end; t = t.next!) {
      if (t.keyword == Keyword.CONST) edits.add(_remove(t, 'final _value = '.length));
    }
    return SharedComponents._applyTextEdits(code, edits) ?? code;
  }

  /// An override moves from an implicit constant context to a copyWith call.
  static String explicitConst(String code) {
    final expr = _expression(code);
    if (expr == null || _constToken(expr) != null) return code;
    if (expr is TypedLiteral || expr is RecordLiteral || expr is MethodInvocation ||
        expr is DotShorthandInvocation) {
      return 'const $code';
    }
    return code;
  }

  /// Lift only values in build. A declaration or default cannot acquire a
  /// dependency on an instance field while remaining a constant.
  static bool _lift(Expression node, Set<(int, int, String)> edits) {
    for (var cur = node.parent; cur != null; cur = cur.parent) {
      if (cur is VariableDeclarationList && cur.isConst || cur is FormalParameterDefaultClause) return false;
      if (cur is MethodDeclaration) return cur.name.lexeme == 'build';
      if (_constToken(cur) case final token?) edits.add(_remove(token, 0));
    }
    return false;
  }
}
