/// Cross-page shared runtime helpers and self-contained extracted UI components
/// (`components.dart`), emitted when `emitPages` lowers `>= 2` pages together.
library;

import 'code.dart' show hasBidiControlChars, str;
import 'codegen/runtime_names.dart';
import 'dart_rename.dart' show dartUnitRefsAnyIdentifier;
import 'defaults.dart' show cssBoxImportsFor, stripDartStringsAndComments;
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
    this.tokenNames = const {},
    this.webLinks = false,
    this.useCssBoxRuntime = true,
  });

  /// Identifiers exported by `shared_styles.dart` (safe to reference via `styles.<name>`).
  final Set<String> sharedStyleNames;

  /// Identifiers declared in `tokens.dart` so `components.dart` imports `tokens.dart`
  /// whenever any promoted component references a token or breakpoint.
  Set<String> tokenNames;

  /// Whether the conversion runs in web-links mode (`html_request.dart` hosts
  /// form controls and `HtmlSelect` popups instead of `form_controls.dart`).
  final bool webLinks;

  /// Whether runtime/state helpers come from `package:css_box/runtime.dart` / `states.dart`.
  final bool useCssBoxRuntime;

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
  static final _stylesRefRx = RegExp(r'\bstyles\.([A-Za-z_][A-Za-z0-9_]*)(\s*\(([^)]*)\))?');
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
      styleTypes: styleTypes,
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

  static (String baseType, String paramSeed)? _inferStyleTypeFromName(String styleIdent) {
    // Strip `_alphaSuffix` / `Alt` disambiguator from style identifiers emitted by `_StyleSheet`.
    var base = styleIdent;
    if (base.endsWith('Alt') && base.length > 3) {
      base = base.substring(0, base.length - 3);
    } else if (RegExp(r'[a-z][B-Z]$').hasMatch(base)) {
      base = base.substring(0, base.length - 1);
    } else if (RegExp(r'[a-z][A-Z][a-z]$').hasMatch(base) && !base.endsWith('Text') && !base.endsWith('Font')) {
      base = base.substring(0, base.length - 2);
    }
    if (base.endsWith('Text')) return ('TextStyle', 'textStyle');
    if (base.endsWith('Surface')) return ('Decoration', 'surface');
    if (base.endsWith('Padding')) return ('EdgeInsets', 'padding');
    if (base.endsWith('Radius')) return ('BorderRadius', 'borderRadius');
    if (base.endsWith('Face')) return ('FaceMetrics', 'face');
    if (base.endsWith('Font')) return ('InlineFont', 'font');
    if (base.endsWith('ColorFilter')) return ('ColorFilter', 'colorFilter');
    if (base.endsWith('Duration')) return ('Duration', 'duration');
    if (base.endsWith('Curve')) return ('Curve', 'curve');
    if (base.endsWith('Border')) return ('BoxBorder', 'border');
    if (base.endsWith('Shadow')) return ('List<BoxShadow>', 'boxShadow');
    if (base.endsWith('Svg')) return ('String', 'svg');
    if (base.endsWith('Strut')) return ('StrutStyle', 'strutStyle');
    return null;
  }

  /// The widest type that holds what a style of [type] is used as.
  static String _styleSupertype(String type) => switch (type) {
    'EdgeInsets' || 'EdgeInsetsDirectional' => 'EdgeInsetsGeometry',
    'BorderRadius' || 'BorderRadiusDirectional' => 'BorderRadiusGeometry',
    'GradientBand' || 'InnerShadow' || 'OuterShadow' || 'PictureTile' || 'GlyphBackgrounds' => 'Decoration',
    _ when type.endsWith('Decoration') => 'Decoration',
    _ => type,
  };

  /// What a parameter for a style of the type [a] in one screen and [b] in
  /// another is: that type, or the one both have above them.
  static String _joinStyleTypes(String a, String b) => a == b ? a : _styleSupertype(a);

  /// Returns the start offsets of enclosing expression-level `const ` keywords
  /// inside `Widget build(` wrapping [pos], or `null` if [pos] lies inside a
  /// `const <ident> =` local variable declaration or outside `Widget build(`.
  static List<int>? _enclosingConstOffsets(String src, int pos) {
    final buildIdx = src.indexOf('Widget build(');
    if (buildIdx < 0 || pos <= buildIdx) return null;
    final constStack = <(int depth, int offset, bool isDecl)>[];
    var depth = 0;
    String? quote;
    for (var i = buildIdx; i < pos; i++) {
      final ch = src[i];
      if (quote != null) {
        if (ch == '\\' && i + 1 < pos) {
          i++;
        } else if (ch == quote) {
          quote = null;
        }
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
        continue;
      }
      if (ch == '/' && i + 1 < pos && src[i + 1] == '/') {
        while (i < pos && src[i] != '\n') {
          i++;
        }
        continue;
      }
      if (ch == 'c' &&
          src.startsWith('const', i) &&
          (i == 0 || !RegExp(r'[A-Za-z0-9_.]').hasMatch(src[i - 1])) &&
          i + 5 < src.length &&
          src[i + 5].trim().isEmpty) {
        final constStart = i;
        var k = i + 5;
        while (k < pos && (src[k] == ' ' || src[k] == '\n' || src[k] == '\t')) {
          k++;
        }
        // Check if this is a local `const name = ...` declaration (unsafe to strip).
        final afterConst = src.substring(k, pos < k + 64 ? pos : k + 64);
        final isLocalDecl = RegExp(r'^(?:[A-Za-z_]\w*(?:<[^>\n]+>)?\??\s+)?[a-z_][A-Za-z0-9_]*\s*=').hasMatch(afterConst);
        constStack.add((depth, constStart, isLocalDecl));
        i += 5;
        while (k < pos && RegExp(r'[A-Za-z0-9_.]').hasMatch(src[k])) {
          k++;
        }
        if (k < pos && src[k] == '<') {
          var ang = 0;
          String? q;
          while (k < pos) {
            final c = src[k];
            if (q != null) {
              if (c == '\\' && k + 1 < pos) {
                k++;
              } else if (c == q) {
                q = null;
              }
            } else if (c == "'" || c == '"') {
              q = c;
            } else if (c == '<') {
              ang++;
            } else if (c == '>') {
              ang--;
              if (ang == 0) {
                k++;
                break;
              }
            }
            k++;
          }
          i = k - 1;
        }
        continue;
      }
      if (ch == '(' || ch == '[' || ch == '{') {
        depth++;
      } else if (ch == ')' || ch == ']' || ch == '}') {
        depth--;
        while (constStack.isNotEmpty && depth <= constStack.last.$1) {
          constStack.removeLast();
        }
      } else if (ch == ',' || ch == ';') {
        while (constStack.isNotEmpty && depth <= constStack.last.$1) {
          constStack.removeLast();
        }
      }
    }
    if (constStack.any((e) => e.$3)) return null;
    return [for (final e in constStack) e.$2];
  }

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

  static int _ctorParamCount(String decl, String className) {
    final cleaned = stripDartStringsAndComments(decl);
    final m = RegExp('(?:const\\s+)?${RegExp.escape(className)}\\s*\\(([^)]*)\\)').firstMatch(cleaned);
    if (m == null) return 0;
    final raw = m[1]!.replaceAll('{', '').replaceAll('}', '').replaceAll('[', '').replaceAll(']', '');
    var count = 0;
    for (final part in raw.split(',')) {
      final p = part.trim();
      if (p.isEmpty) continue;
      if (p.contains('super.key') || RegExp(r'\bkey\b').hasMatch(p)) continue;
      count++;
    }
    return count;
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
  ({String decl, List<({String baseType, String wrap, String paramSeed, String callExpr})> slots})?
  _extractLocalStyleSlots(
    String decl,
    String localName,
    Set<String> nullableStyleNames, {
    required bool isStateful,
    Map<String, String> styleTypes = const {},
  }) {
    final existingParams = _ctorParamCount(decl, localName);
    if (existingParams > 8) return null;
    final matches = _stylesRefRx.allMatches(decl).toList();
    final localMatches = <RegExpMatch>[];
    for (final m in matches) {
      if (!sharedStyleNames.contains(m[1]!)) localMatches.add(m);
    }
    if (localMatches.isEmpty) return (decl: decl, slots: const []);
    final stateClassIdx = isStateful ? decl.indexOf('class ${localName}State extends State<') : -1;
    if (isStateful && stateClassIdx < 0) return null;

    final slotByKey = <String, int>{};
    final slots = <({String baseType, String wrap, String paramSeed, String callExpr})>[];
    final edits = <(int, int, String)>[];
    final constStripOffsets = <int>{};

    for (final m in localMatches) {
      if (isStateful && m.start <= stateClassIdx) return null;
      final ident = m[1]!;
      final hasCall = m[2] != null;
      final argsText = m[3]?.trim() ?? '';
      if (hasCall && argsText != 'context') return null;
      if (!hasCall) {
        final constOffsets = _enclosingConstOffsets(decl, m.start);
        if (constOffsets == null) return null;
        constStripOffsets.addAll(constOffsets);
      }
      final inferred = _inferStyleTypeFromName(ident);
      if (inferred == null) return null;
      final (namedType, seed) = inferred;
      final baseType = styleTypes[ident] ?? namedType;
      final isNullable = hasCall && nullableStyleNames.contains(ident);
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
      edits.add((m.start, m.end, hasCall ? '$refExpr(context)' : refExpr));
    }
    for (final off in constStripOffsets) {
      var end = off + 5;
      while (end < decl.length && (decl[end] == ' ' || decl[end] == '\t')) {
        end++;
      }
      edits.add((off, end, ''));
    }
    final rewritten = _applyTextEdits(decl, edits);
    if (rewritten == null) return null;
    return (decl: rewritten, slots: slots);
  }

  /// Rewrites calls to promoted local widgets in [code], injecting any lifted
  /// style arguments cleanly while keeping `const` calls valid `const`.
  static String rewriteCallSites(String code, Map<String, PromotedComponentRef> promoted) {
    var out = code;
    for (final MapEntry(key: localName, value: ref) in promoted.entries) {
      if (ref.extraArgs.isEmpty) {
        out = out.replaceAll(RegExp('\\b${RegExp.escape(localName)}\\b'), ref.pubName);
      } else {
        final argPrefix = [for (final (p, expr) in ref.extraArgs) '$p: $expr'].join(', ');
        final callRx = RegExp('\\b${RegExp.escape(localName)}\\s*\\(');
        final buf = StringBuffer();
        var cursor = 0;
        for (final m in callRx.allMatches(out)) {
          buf.write(out.substring(cursor, m.start));
          var next = m.end;
          while (next < out.length && (out[next] == ' ' || out[next] == '\n' || out[next] == '\t')) {
            next++;
          }
          if (next < out.length && out[next] == ')') {
            buf.write('${ref.pubName}($argPrefix');
          } else {
            buf.write('${ref.pubName}($argPrefix, ');
          }
          cursor = m.end;
        }
        buf.write(out.substring(cursor));
        out = buf.toString();
      }
    }
    return out;
  }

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
    var out = decl;
    if (isStateful) {
      out = out.replaceAll(RegExp('\\b${RegExp.escape('${localName}State')}\\b'), '__COMP_STATE__');
    }
    out = out.replaceAll(RegExp('\\b${RegExp.escape(localName)}\\b'), '__COMP__');
    return out;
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
          existingParams: seen?.existingParams ?? _ctorParamCount(decl, c.localName),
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
        var pubDecl = info.norm
            .replaceAll('__COMP_STATE__', '_${pubName}State')
            .replaceAll('__COMP__', pubName);

        // Claim collision-free parameter names for any lifted screen-local style slots.
        final paramNames = <String>[];
        if (info.slotDefs.isNotEmpty) {
          final usedIdents = {
            ..._reservedFieldMembers,
            for (final m in RegExp(r'\b([A-Za-z_]\w*)\b').allMatches(pubDecl)) m[1]!,
          };
          for (var i = 0; i < info.slotDefs.length; i++) {
            final seed = info.slotDefs[i].paramSeed;
            var cand = seed;
            if (!usedIdents.add(cand)) {
              cand = '${seed}Alt';
              if (!usedIdents.add(cand)) {
                for (var n = 2; ; n++) {
                  cand = '$seed$n';
                  if (usedIdents.add(cand)) break;
                }
              }
            }
            paramNames.add(cand);
            pubDecl = pubDecl.replaceAll('__EXTRA_${i}__', cand);
          }
        }

        // Public widget constructors must accept `super.key` (`use_key_in_widget_constructors`)
        // plus any lifted screen-local style parameters.
        final fieldTypes = [for (final s in info.slotDefs) '${s.baseType}${s.wrap}'];
        final extraFields = [
          for (final (i, p) in paramNames.indexed) '  final ${fieldTypes[i]} $p;',
        ].join('\n');

        pubDecl = pubDecl.replaceFirstMapped(
          RegExp('((?:const\\s+)?${RegExp.escape(pubName)}\\()(?:\\{([^{}]*)\\})?\\);'),
          (m) {
            final own = [
              for (final arg in (m[2] ?? '').split(','))
                if (arg.trim() case final a when a.isNotEmpty && a != 'super.key') a,
            ];
            final args = ['super.key', for (final p in paramNames) 'required this.$p', ...own];
            return '${m[1]}{${args.join(', ')}});';
          },
        );
        if (extraFields.isNotEmpty) {
          final ctorStmtRx = RegExp('((?:const\\s+)?${RegExp.escape(pubName)}\\([^;]*\\);)');
          pubDecl = pubDecl.replaceFirstMapped(ctorStmtRx, (m) => '${m[1]}\n\n$extraFields');
        }

        liftedFields[pubName] = [for (final (i, p) in paramNames.indexed) (p, fieldTypes[i])];
        final reqs = _directRequirements(pubDecl);
        _promoted.add((name: pubName, decl: pubDecl, isAuthoredJsx: info.isAuthoredJsx));
        _navByName[pubName] = reqs.nav;
        _reqByName[pubName] = reqs.req;
        _formsByName[pubName] = reqs.forms;
        _selectByName[pubName] = reqs.select;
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
    final leafRx = RegExp(
      r"\bColor\(0x[0-9A-Fa-f]{8}\)"
      r"|\bEdgeInsets\.(?:all|symmetric|only|fromLTRB)\([^()]*\)"
      r"|\bstyles\.([A-Za-z_][A-Za-z0-9_]*)(?!\s*\()"
      r"|(?<=\bText\(\s*)'(?:[^'\\$]|\\.)*'",
    );

    ({
      String skel,
      String baseDecl,
      List<({int start, int end, String raw, String baseType, String paramSeed})> leaves,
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
      final existing = _ctorParamCount(decl, localName);
      if (existing + extracted.slots.length > 5) return null;
      final norm = _normalizeDecl(extracted.decl, localName, isStateful: false);
      final buildIdx = norm.indexOf('Widget build(');
      if (buildIdx < 0) return null;
      final leaves = <({int start, int end, String raw, String baseType, String paramSeed})>[];
      final out = StringBuffer(norm.substring(0, buildIdx));
      var cursor = buildIdx;
      for (final m in leafRx.allMatches(norm, buildIdx)) {
        final raw = m[0]!;
        String baseType;
        String seed;
        if (raw.startsWith('Color(')) {
          baseType = 'Color';
          seed = 'color';
        } else if (raw.startsWith('EdgeInsets.')) {
          baseType = 'EdgeInsets';
          seed = 'padding';
        } else if (raw.startsWith('styles.')) {
          final ident = m[1]!;
          final inf = _inferStyleTypeFromName(ident);
          if (inf == null) continue;
          baseType = styleTypes[ident] ?? inf.$1;
          seed = inf.$2;
        } else {
          baseType = 'String';
          seed = 'text';
        }
        out.write(norm.substring(cursor, m.start));
        out.write('@@LEAF_${leaves.length}:$baseType@@');
        leaves.add((start: m.start, end: m.end, raw: raw, baseType: baseType, paramSeed: seed));
        cursor = m.end;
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
              List<({int start, int end, String raw, String baseType, String paramSeed})> leaves,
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
      final edits = <(int, int, String)>[];
      final constOffsets = <int>{};
      var constOk = true;
      for (var k = 0; k < extraLeafSlots.length; k++) {
        final slotNum = first.styleSlots.length + k;
        for (final li in extraLeafSlots[k].leafIndices) {
          final leaf = first.leaves[li];
          final offs = _enclosingConstOffsets(first.baseDecl, leaf.start);
          if (offs == null) {
            constOk = false;
            break;
          }
          constOffsets.addAll(offs);
          edits.add((leaf.start, leaf.end, '__EXTRA_${slotNum}__'));
        }
        if (!constOk) break;
      }
      if (!constOk) continue;
      for (final off in constOffsets) {
        var end = off + 5;
        while (end < first.baseDecl.length && (first.baseDecl[end] == ' ' || first.baseDecl[end] == '\t')) {
          end++;
        }
        edits.add((off, end, ''));
      }
      final templated = _applyTextEdits(first.baseDecl, edits);
      if (templated == null) continue;

      final rawSuggested = first.localName.substring(1);
      final strippedSuggested = rawSuggested.replaceFirst(RegExp(r'\d+$'), '');
      final suggested = strippedSuggested.isNotEmpty && RegExp(r'^[A-Z]').hasMatch(strippedSuggested)
          ? strippedSuggested
          : rawSuggested;
      final pubName = names.claim(suggested, alternative: '${suggested}Widget', avoid: flutterSdkPublicNames);
      var pubDecl = templated.replaceAll('__COMP__', pubName);

      final paramNames = <String>[];
      final usedIdents = {
        ..._reservedFieldMembers,
        for (final m in RegExp(r'\b([A-Za-z_]\w*)\b').allMatches(pubDecl)) m[1]!,
      };
      for (var i = 0; i < combinedSlotDefs.length; i++) {
        final seed = combinedSlotDefs[i].paramSeed;
        var cand = seed;
        if (!usedIdents.add(cand)) {
          cand = '${seed}Alt';
          if (!usedIdents.add(cand)) {
            for (var n = 2; ; n++) {
              cand = '$seed$n';
              if (usedIdents.add(cand)) break;
            }
          }
        }
        paramNames.add(cand);
        pubDecl = pubDecl.replaceAll('__EXTRA_${i}__', cand);
      }

      final fieldTypes = [for (final s in combinedSlotDefs) '${s.baseType}${s.wrap}'];
      final extraFields = [for (final (i, p) in paramNames.indexed) '  final ${fieldTypes[i]} $p;'].join('\n');
      pubDecl = pubDecl.replaceFirstMapped(
        RegExp('((?:const\\s+)?${RegExp.escape(pubName)}\\()(?:\\{([^{}]*)\\})?\\);'),
        (m) {
          final own = [
            for (final arg in (m[2] ?? '').split(','))
              if (arg.trim() case final a when a.isNotEmpty && a != 'super.key') a,
          ];
          final args = ['super.key', for (final p in paramNames) 'required this.$p', ...own];
          return '${m[1]}{${args.join(', ')}});';
        },
      );
      if (extraFields.isNotEmpty) {
        final ctorStmtRx = RegExp('((?:const\\s+)?${RegExp.escape(pubName)}\\([^;]*\\);)');
        pubDecl = pubDecl.replaceFirstMapped(ctorStmtRx, (m) => '${m[1]}\n\n$extraFields');
      }

      liftedFields[pubName] = [for (final (i, p) in paramNames.indexed) (p, fieldTypes[i])];
      final reqs = _directRequirements(pubDecl);
      _promoted.add((name: pubName, decl: pubDecl, isAuthoredJsx: isAuthored));
      _navByName[pubName] = reqs.nav;
      _reqByName[pubName] = reqs.req;
      _formsByName[pubName] = reqs.forms;
      _selectByName[pubName] = reqs.select;

      for (final site in group) {
        final siteExprs = <String>[
          for (final s in site.styleSlots) s.callExpr,
          for (final s in extraLeafSlots) site.leaves[s.repIdx].raw.replaceFirst(RegExp(r'^const\s+'), ''),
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
      if (usesUi) "import 'dart:ui' show ImageFilter;",
      if (usesAsync || usesMath || usesUi) '',
      ...cssBoxImports,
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

  /// Renders `components.dart` (at [paths.components]), or null when nothing was shared.
  String? renderFile({SrcPaths paths = const SrcPaths(PackageLayout.flat)}) {
    if (isEmpty) return null;
    importsMaterial = false;
    importsCssBox = false;
    final hoverClassName = useCssBoxRuntime ? 'NotifierHoverRegion' : 'HoverRegion';
    final bodyParts = <String>[
      if (shareInteract) _publicInteractSource,
      if (shareFocusWithin) _publicFocusWithinSource,
      if (shareFocusState) _publicFocusStateSource,
      if (shareKeyframeDriver) _publicKeyframeDriverSource,
      if (shareLocalHover)
        _publicLocalHoverSource(
          className: hoverClassName,
          withNotifier: shareLocalHoverNotifier,
          withCursor: shareLocalHoverCursor,
        ),
      if (shareUnfocus) '/// Dismisses the active focus node.\nvoid unfocus() => FocusManager.instance.primaryFocus?.unfocus();',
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
    final hoverClassName = useCssBoxRuntime ? 'NotifierHoverRegion' : 'HoverRegion';
    final helperParts = <String>[
      if (shareInteract) _publicInteractSource,
      if (shareFocusWithin) _publicFocusWithinSource,
      if (shareFocusState) _publicFocusStateSource,
      if (shareKeyframeDriver) _publicKeyframeDriverSource,
      if (shareLocalHover)
        _publicLocalHoverSource(
          className: hoverClassName,
          withNotifier: shareLocalHoverNotifier,
          withCursor: shareLocalHoverCursor,
        ),
      if (shareUnfocus) '/// Dismisses the active focus node.\nvoid unfocus() => FocusManager.instance.primaryFocus?.unfocus();',
    ];
    final helperSymbols = <String>[
      if (shareInteract) 'Interact',
      if (shareFocusWithin) 'FocusWithin',
      if (shareFocusState) 'FocusState',
      if (shareKeyframeDriver) 'KeyframeDriver',
      if (shareLocalHover) hoverClassName,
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

  static const _publicInteractSource = '''
/// Tracks hover and pointer-press state for interactive elements.
class Interact extends StatefulWidget {
  const Interact({super.key, this.cursor = MouseCursor.defer, required this.builder});

  final MouseCursor cursor;
  final Widget Function(BuildContext context, bool hovered, bool pressed) builder;

  @override
  State<Interact> createState() => _InteractState();
}

class _InteractState extends State<Interact> {
  var _hovered = false;
  var _pressed = false;
  final _devices = <int>{};
  final _pointers = <int>{};
  var _disposed = false;

  void _releasePointer(int pointer) {
    if (!_pointers.remove(pointer) || _disposed || !mounted) {
      return;
    }
    if (_pointers.isEmpty) {
      setState(() => _pressed = false);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _devices.clear();
    _pointers.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.cursor,
      opaque: false,
      onEnter: (event) {
        if (_disposed || !mounted) {
          return;
        }
        if (_devices.add(event.device) && _devices.length == 1) {
          setState(() => _hovered = true);
        }
      },
      onExit: (event) {
        if (!_devices.remove(event.device) || _disposed || !mounted) {
          return;
        }
        if (_devices.isEmpty) {
          setState(() => _hovered = false);
        }
      },
      child: Listener(
        behavior: .translucent,
        onPointerDown: (event) {
          if (_disposed || !mounted) {
            return;
          }
          if (_pointers.add(event.pointer) && _pointers.length == 1) {
            setState(() => _pressed = true);
          }
        },
        onPointerUp: (event) => _releasePointer(event.pointer),
        onPointerCancel: (event) => _releasePointer(event.pointer),
        child: widget.builder(context, _hovered, _pressed),
      ),
    );
  }
}''';

  static const _publicFocusWithinSource = '''
/// Tracks whether any descendant currently holds focus (`:focus-within`).
class FocusWithin extends StatefulWidget {
  const FocusWithin({super.key, required this.builder});

  final Widget Function(BuildContext context, bool focusWithin) builder;

  @override
  State<FocusWithin> createState() => _FocusWithinState();
}

class _FocusWithinState extends State<FocusWithin> {
  var _focusWithin = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) => setState(() => _focusWithin = hasFocus),
      child: widget.builder(context, _focusWithin),
    );
  }
}''';

  static const _publicFocusStateSource = '''
/// Tracks `:focus` and `:focus-visible` state for focusable elements.
class FocusState extends StatefulWidget {
  const FocusState({super.key, required this.builder});

  final Widget Function(BuildContext context, bool focused, bool focusVisible) builder;

  @override
  State<FocusState> createState() => _FocusStateState();
}

class _FocusStateState extends State<FocusState> {
  var _focused = false;
  var _focusVisible = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (hasFocus) => setState(() {
        _focused = hasFocus;
        _focusVisible = hasFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
      }),
      child: widget.builder(context, _focused, _focusVisible),
    );
  }
}''';

  static const _publicKeyframeDriverSource = '''
/// Drives a CSS `@keyframes` animation timeline with delay, repeat, and reduced-motion support.
class KeyframeDriver extends StatefulWidget {
  const KeyframeDriver({
    super.key,
    required this.duration,
    this.delay = Duration.zero,
    this.iterations = -1,
    this.reverse = false,
    this.alternate = false,
    this.paused = false,
    this.restValue = 0.0,
    this.child,
    required this.builder,
  });

  final Duration duration;
  final Duration delay;
  final int iterations;
  final bool reverse;
  final bool alternate;
  final bool paused;
  final double restValue;
  final Widget? child;
  final Widget Function(BuildContext context, Animation<double> anim, Widget? child) builder;

  @override
  State<KeyframeDriver> createState() => _KeyframeDriverState();
}

class _KeyframeDriverState extends State<KeyframeDriver> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _delayTimer;
  var _remaining = 0;
  var _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration, value: widget.reverse ? 1.0 : 0.0);
    if (widget.iterations > 1) {
      _controller.addStatusListener((status) {
        if ((status != AnimationStatus.completed && status != AnimationStatus.dismissed) || --_remaining <= 0) return;
        if (widget.alternate) {
          status == AnimationStatus.completed ? _controller.reverse() : _controller.forward();
        } else {
          widget.reverse ? _controller.reverse(from: 1.0) : _controller.forward(from: 0.0);
        }
      });
    }
  }

  void _start() {
    if (widget.paused) return;
    if (widget.iterations < 0) {
      _controller.repeat(reverse: widget.alternate);
      return;
    }
    _remaining = widget.iterations;
    widget.reverse ? _controller.reverse(from: 1.0) : _controller.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _delayTimer?.cancel();
      _controller
        ..stop()
        ..value = widget.restValue;
      return;
    }
    if (_started) return;
    _started = true;
    if (widget.delay > Duration.zero) {
      _delayTimer = Timer(widget.delay, () {
        if (mounted) _start();
      });
    } else {
      _start();
    }
  }

  @override
  void didUpdateWidget(covariant KeyframeDriver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.paused == oldWidget.paused) return;
    if (widget.paused) {
      _controller.stop(canceled: false);
    } else if (!MediaQuery.disableAnimationsOf(context)) {
      _start();
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) => widget.builder(context, _controller, child),
    );
  }
}''';

  static String _publicLocalHoverSource({
    String className = 'HoverRegion',
    required bool withNotifier,
    required bool withCursor,
  }) {
    final stateName = '_${className}State';
    final params = [
      'super.key',
      if (withNotifier) 'this.notifier',
      'required this.onChanged',
      if (withCursor) 'this.cursor = MouseCursor.defer',
      'required this.child',
    ].join(', ');
    if (withNotifier) {
      return [
        '/// Tracks pointer hover state per device across rebuilds.',
        'class $className extends StatefulWidget {',
        '  const $className({$params});',
        '',
        '  final ValueNotifier<Object?>? notifier;',
        '  final void Function(bool) onChanged;',
        if (withCursor) '  final MouseCursor cursor;',
        '  final Widget child;',
        '',
        '  static final _active = Expando<Set<Object>>();',
        '  static final _pending = Expando<Set<void Function(PointerEvent)>>();',
        '  static final _disposed = Expando<bool>();',
        '',
        '  static void cancel(ValueNotifier<Object?> notifier) {',
        '    _disposed[notifier] = true;',
        '    final routes = _pending[notifier];',
        '    if (routes != null) {',
        '      for (final r in routes.toList()) {',
        '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(r);',
        '      }',
        '      routes.clear();',
        '    }',
        '    _active[notifier]?.clear();',
        '  }',
        '',
        '  @override',
        '  State<$className> createState() => $stateName();',
        '}',
        '',
        'class $stateName extends State<$className> {',
        '  final _devices = <int, (ValueNotifier<Object?>?, void Function(bool))>{};',
        '  var _stateDisposed = false;',
        '',
        '  void _releaseDevice(int device) {',
        '    final prev = _devices.remove(device);',
        '    if (prev == null) return;',
        '    final (notifier, onChanged) = prev;',
        '    if (notifier != null) {',
        '      if ($className._disposed[notifier] == true) return;',
        '      final active = $className._active[notifier];',
        '      active?.remove((this, device));',
        '      if (active == null || active.isEmpty) onChanged(false);',
        '      return;',
        '    }',
        '    if (_stateDisposed || !mounted) return;',
        '    if (_devices.isEmpty) onChanged(false);',
        '  }',
        '',
        '  @override',
        '  void dispose() {',
        '    _stateDisposed = true;',
        '    final entries = _devices.entries.toList();',
        '    _devices.clear();',
        '    for (final entry in entries) {',
        '      final device = entry.key;',
        '      final (notifier, onChanged) = entry.value;',
        '      if (notifier == null) continue;',
        '      final token = (this, device);',
        '      if ($className._disposed[notifier] == true) {',
        '        $className._active[notifier]?.remove(token);',
        '        continue;',
        '      }',
        '      final routes = $className._pending[notifier] ??= <void Function(PointerEvent)>{};',
        '      late final void Function(PointerEvent) route;',
        '      route = (event) {',
        '        if (event.device != device) return;',
        '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(route);',
        '        routes.remove(route);',
        '        Future<void>.microtask(() {',
        '          if ($className._disposed[notifier] == true) return;',
        '          final active = $className._active[notifier];',
        '          active?.remove(token);',
        '          if (active == null || active.isEmpty) onChanged(false);',
        '        });',
        '      };',
        '      routes.add(route);',
        '      WidgetsBinding.instance.pointerRouter.addGlobalRoute(route);',
        '    }',
        '    super.dispose();',
        '  }',
        '',
        '  @override',
        '  Widget build(BuildContext context) {',
        '    return MouseRegion(',
        if (withCursor) '      cursor: widget.cursor,',
        '      opaque: false,',
        '      onEnter: (event) {',
        '        if (_stateDisposed || !mounted) return;',
        '        final device = event.device;',
        '        if (_devices.containsKey(device)) _releaseDevice(device);',
        '        final notifier = widget.notifier;',
        '        if (notifier != null) {',
        '          if ($className._disposed[notifier] == true) return;',
        '          final active = $className._active[notifier] ??= <Object>{};',
        '          final wasEmpty = active.isEmpty;',
        '          active.add((this, device));',
        '          _devices[device] = (notifier, widget.onChanged);',
        '          if (wasEmpty) widget.onChanged(true);',
        '          return;',
        '        }',
        '        final wasEmpty = _devices.isEmpty;',
        '        _devices[device] = (null, widget.onChanged);',
        '        if (wasEmpty) widget.onChanged(true);',
        '      },',
        '      onExit: (event) => _releaseDevice(event.device),',
        '      child: widget.child,',
        '    );',
        '  }',
        '}',
      ].join('\n');
    }
    return [
      '/// Tracks pointer hover state per device.',
      'class $className extends StatefulWidget {',
      '  const $className({$params});',
      '',
      '  final void Function(bool) onChanged;',
      if (withCursor) '  final MouseCursor cursor;',
      '  final Widget child;',
      '',
      '  @override',
      '  State<$className> createState() => $stateName();',
      '}',
      '',
      'class $stateName extends State<$className> {',
      '  final _devices = <int>{};',
      '  var _disposed = false;',
      '',
      '  @override',
      '  void dispose() {',
      '    _disposed = true;',
      '    _devices.clear();',
      '    super.dispose();',
      '  }',
      '',
      '  @override',
      '  Widget build(BuildContext context) {',
      '    return MouseRegion(',
      if (withCursor) '      cursor: widget.cursor,',
      '      opaque: false,',
      '      onEnter: (event) {',
      '        if (_disposed || !mounted) return;',
      '        final wasEmpty = _devices.isEmpty;',
      '        _devices.add(event.device);',
      '        if (wasEmpty) widget.onChanged(true);',
      '      },',
      '      onExit: (event) {',
      '        if (!_devices.remove(event.device) || _disposed || !mounted) return;',
      '        if (_devices.isEmpty) widget.onChanged(false);',
      '      },',
      '      child: widget.child,',
      '    );',
      '  }',
      '}',
    ].join('\n');
  }
}
