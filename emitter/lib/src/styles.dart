part of 'emitter.dart';

/// Cross-page shared stylesheet (`shared_styles.dart`), collecting identical
/// closed style constants and inline SVGs used across `>= 2` pages when
/// `emitPages` lowers multiple pages with `splitStyles: true`.
class SharedStyleSheet {
  SharedStyleSheet(Tokens tokens) {
    _taken
      ..addAll(_StyleSheet._reservedStyleNames)
      ..addAll(tokens.declaredNames)
      ..addAll(tokens.colorRoles.values)
      ..add('AppTokens')
      ..add('AppColors');
  }

  bool frozen = false;
  final Set<String> _taken = {};

  final Map<String, Set<String>> _featurePresetScreens = {};
  final Map<String, String> _promotedFeaturePresets = {};

  final Map<String, Set<String>> _svgScreens = {};
  final Map<String, String> _promotedSvgs = {};

  final Map<String, Set<String>> _constScreens = {};
  final Map<String, ({String expr, String? explicitType, String suggested, Set<String> usedTokens})> _constMeta = {};
  final Map<String, String> _promotedConsts = {};

  final Map<String, Set<String>> _fnScreens = {};
  final Map<
    String,
    ({
      String returnType,
      String sigParams,
      List<String> locals,
      String body,
      String suggested,
      Set<String> usedTokens,
    })
  >
  _fnMeta = {};
  final Map<String, String> _promotedFns = {};

  final manifestStyles = <String, (String, X)>{};
  final Set<String> usedTokens = {};

  bool get isEmpty =>
      _promotedFeaturePresets.isEmpty && _promotedSvgs.isEmpty && _promotedConsts.isEmpty && _promotedFns.isEmpty;

  Set<String> get promotedNames => {
    ..._promotedFeaturePresets.values,
    ..._promotedSvgs.values,
    ..._promotedConsts.values,
    ..._promotedFns.values,
  };

  void recordFeaturePreset(String screenId, String presetKey) {
    if (!frozen) _featurePresetScreens.putIfAbsent(presetKey, () => {}).add(screenId);
  }

  void recordSvg(String screenId, String rawSvg) {
    if (!frozen) _svgScreens.putIfAbsent(rawSvg, () => {}).add(screenId);
  }

  void recordConst(
    String screenId,
    String key,
    String expr,
    String? explicitType,
    String suggested,
    Set<String> tokensUsed,
  ) {
    if (frozen) return;
    _constScreens.putIfAbsent(key, () => {}).add(screenId);
    _constMeta.putIfAbsent(
      key,
      () => (expr: expr, explicitType: explicitType, suggested: suggested, usedTokens: Set<String>.from(tokensUsed)),
    );
  }

  void recordFn(
    String screenId,
    String key,
    String returnType,
    String sigParams,
    List<String> locals,
    String body,
    String suggested,
    Set<String> tokensUsed,
  ) {
    if (frozen) return;
    _fnScreens.putIfAbsent(key, () => {}).add(screenId);
    _fnMeta.putIfAbsent(
      key,
      () => (
        returnType: returnType,
        sigParams: sigParams,
        locals: List<String>.from(locals),
        body: body,
        suggested: suggested,
        usedTokens: Set<String>.from(tokensUsed),
      ),
    );
  }

  String _claim(String base) {
    var clean = base.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '');
    if (clean.isEmpty || !RegExp(r'^[a-z]').hasMatch(clean)) {
      clean = 'style${clean.isEmpty ? '' : clean[0].toUpperCase() + clean.substring(1)}';
    }
    if (RegExp(r'^c[0-9a-f]{6,8}$').hasMatch(clean) ||
        RegExp(r'^(?:insets|textStyle|decoration|bp)\d+$').hasMatch(clean)) {
      clean = '${clean}Style';
    }
    if (_taken.add(clean)) return clean;
    final alt = '${clean}Alt';
    if (_taken.add(alt)) return alt;
    for (var n = 1; ; n++) {
      final candidate = '$clean${_StyleSheet._alphaSuffix(n)}';
      if (_taken.add(candidate)) return candidate;
    }
  }

  void freeze() {
    if (frozen) return;
    frozen = true;
    for (final MapEntry(key: presetKey, value: screens) in _featurePresetScreens.entries) {
      if (screens.length < 2) continue;
      _promotedFeaturePresets[presetKey] = _claim(presetKey);
    }
    bool missingPreset(String code) {
      for (final presetKey in _StyleSheet._fontFeaturePresets.keys) {
        if (RegExp('\\b${RegExp.escape(presetKey)}\\b').hasMatch(code) &&
            !_promotedFeaturePresets.containsKey(presetKey)) {
          return true;
        }
      }
      return false;
    }

    for (final MapEntry(key: rawSvg, value: screens) in _svgScreens.entries) {
      if (screens.length < 2) continue;
      _promotedSvgs[rawSvg] = _claim('vectorSvg');
    }
    for (final MapEntry(key: key, value: screens) in _constScreens.entries) {
      if (screens.length < 2) continue;
      final meta = _constMeta[key]!;
      if (missingPreset(meta.expr)) continue;
      _promotedConsts[key] = _claim(meta.suggested);
      usedTokens.addAll(meta.usedTokens);
    }
    for (final MapEntry(key: key, value: screens) in _fnScreens.entries) {
      if (screens.length < 2) continue;
      final meta = _fnMeta[key]!;
      final full = '${meta.locals.join(' ')} ${meta.body}';
      if (missingPreset(full)) continue;
      _promotedFns[key] = _claim(meta.suggested);
      usedTokens.addAll(meta.usedTokens);
    }
  }

  String? promotedFeaturePreset(String presetKey) => frozen ? _promotedFeaturePresets[presetKey] : null;
  String? promotedSvg(String rawSvg) => frozen ? _promotedSvgs[rawSvg] : null;
  String? promotedConst(String key) => frozen ? _promotedConsts[key] : null;
  String? promotedFn(String key) => frozen ? _promotedFns[key] : null;

  /// Renders `shared_styles.dart` (at [paths.sharedStyles]), or null when nothing was shared.
  String? renderFile({SrcPaths paths = const SrcPaths(PackageLayout.flat)}) {
    if (isEmpty) return null;
    String fixPresets(String s) {
      var out = s;
      for (final MapEntry(key: presetKey, value: promoted) in _promotedFeaturePresets.entries) {
        if (promoted != presetKey) {
          out = out.replaceAll(RegExp('\\b${RegExp.escape(presetKey)}\\b'), promoted);
        }
      }
      return out;
    }

    final rawConsts = <String>[
      for (final MapEntry(key: key, value: name) in _promotedConsts.entries)
        () {
          final meta = _constMeta[key]!;
          final expr = fixPresets(meta.expr);
          return meta.explicitType != null ? 'const $name = ${meta.explicitType}$expr;' : 'const $name = $expr;';
        }(),
    ];
    final rawFns = <String>[
      for (final MapEntry(key: key, value: name) in _promotedFns.entries)
        () {
          final meta = _fnMeta[key]!;
          final body = fixPresets(meta.body);
          if (meta.locals.isEmpty) {
            return '${meta.returnType} $name(${meta.sigParams}) => $body;';
          }
          return [
            '${meta.returnType} $name(${meta.sigParams}) {',
            for (final l in meta.locals) '  ${fixPresets(l)}',
            '  return $body;',
            '}',
          ].join('\n');
        }(),
    ];
    final (baseDecls, factoredFns) = _StyleSheet._factorStyleCopyWith(rawConsts, rawFns, _taken);

    final bodyParts = <String>[
      for (final MapEntry(key: presetKey, value: name) in _promotedFeaturePresets.entries)
        'const $name = ${_StyleSheet._fontFeaturePresets[presetKey]!};',
      ...rawConsts,
      ...baseDecls,
      ...factoredFns,
      ..._StyleSheet._factorSvgTemplates(
        [for (final MapEntry(key: rawSvg, value: name) in _promotedSvgs.entries) (name, rawSvg)],
        _taken,
      ),
    ];
    final joined = bodyParts.join('\n');
    final usesMath = joined.contains('math.min<double>(') || joined.contains('math.max<double>(');
    final usesUi = joined.contains('ImageFilter.');
    final stripped = stripDartStringsAndComments(joined);
    final words = RegExp(r'[A-Z]\w*').allMatches(stripped).map((m) => m[0]).toSet();
    final usesCssBox = usesCssBoxCode(joined);
    final usesStates =
        Emitter._statesUse.hasMatch(joined) ||
        joined.contains('CssState(') ||
        joined.contains('Timing(') ||
        joined.contains('Steps(');
    final usesDark = joined.contains('context.isDark');
    final usesViewport = RegExp(r'\bcontext\.[wh]\b').hasMatch(joined);
    final usesBp = RegExp(r'\.bp(?:<[^>]+>)?\(').hasMatch(joined);
    final usesTokens =
        usedTokens.any((t) => RegExp('(?<![.\\w])${RegExp.escape(t)}\\b(?!\\s*:)').hasMatch(stripped)) ||
        usesDark ||
        usesViewport ||
        usesBp ||
        RegExp(r'\b(?:AppTokens|AppColors)\.').hasMatch(stripped) ||
        joined.contains('pictures(');
    final usesWidgets =
        usesStates ||
        usesDark ||
        usesViewport ||
        usesBp ||
        words.any(_StyleSheet._widgetTypeNames.contains);

    final foundationSymbols = <String>[
      if (RegExp(r'(?<![.\w])TargetPlatform\.').hasMatch(stripped)) 'TargetPlatform',
      if (RegExp(r'(?<![.\w])defaultTargetPlatform\b').hasMatch(stripped)) 'defaultTargetPlatform',
      if (RegExp(r'(?<![.\w])kIsWeb\b').hasMatch(stripped)) 'kIsWeb',
    ];
    final relImports = <String>[
      if (usesStates) "import '${SrcPaths.relativeUri(paths.sharedStyles, paths.cssStates)}';",
      if (usesTokens) "import '${SrcPaths.relativeUri(paths.sharedStyles, paths.tokens)}';",
    ]..sort();

    return [
      '// Generated by h2f: visual styles and assets shared across screens.',
      if (usesMath) "import 'dart:math' as math;",
      if (usesUi) "import 'dart:ui' show ImageFilter;",
      if (usesMath || usesUi) '',
      if (usesCssBox) "import 'package:css_box/css_box.dart';",
      if (foundationSymbols.isNotEmpty)
        "import 'package:flutter/foundation.dart' show ${foundationSymbols.join(', ')};",
      if (usesWidgets) "import 'package:flutter/widgets.dart';",
      if (relImports.isNotEmpty) '',
      ...relImports,
      '',
      for (final d in bodyParts) ...[d, ''],
    ].join('\n');
  }
}

/// Per-screen stylesheet extractor (`<screen>_styles.dart`).
///
/// Moves visual styling (`BoxDecoration`, `GradientBand`, `InnerShadow`,
/// `TextStyle`, `FaceMetrics`, `InlineFont`, `ColorFilter`), inline vector/data
/// assets (`_svg*`, `_img*`), and CSS transition/animation tables (`_motion`,
/// `_animations`, `_timingNames`) out of `<screen>.dart` into a dedicated
/// `<screen>_styles.dart` library imported `as styles;`.
///
/// Pure AST rewriter: leaves the emitter's lowered `_tree` and `_defs`
/// untouched so whole-tree verification and repeated renders stay pure.
class _StyleSheet {
  _StyleSheet(this._emitter, {this.sharedStyles, this.sharedOnly = false, this.recordScreenIds}) {
    _taken.addAll(_reservedStyleNames);
    // Reserve every name declared in tokens.dart so local declarations in
    // `<screen>_styles.dart` never shadow imported design tokens.
    _taken.addAll(_emitter.tokens.declaredNames);
    _taken.addAll(_emitter.tokens.colorRoles.values);
    _taken.add('AppTokens');
    _taken.add('AppColors');
    if (sharedStyles != null && sharedStyles!.frozen) {
      _taken.addAll(sharedStyles!.promotedNames);
    }
  }

  final Emitter _emitter;
  final SharedStyleSheet? sharedStyles;

  /// When true (rendering cross-screen components into `components.dart`),
  /// never emit screen-local declarations: record into [sharedStyles] under
  /// [recordScreenIds] before freeze, and rewrite only when promoted.
  final bool sharedOnly;
  final List<String>? recordScreenIds;

  final Set<String> _taken = {};
  final Map<String, String> _constByCode = {};
  final Map<String, String> _fnByKey = {};
  final List<String> _constDecls = [];
  final List<String> _finalDecls = [];
  final List<String> _fnDecls = [];
  final Map<String, String> _svgAliases = {};
  final Map<String, String> _svgRawByLocal = {};
  final Set<String> _sharedSvgLocalKeys = {};
  final Set<String> _usedSvgs = {};
  final Set<String> _usedSharedStyles = {};
  final Set<String> _repeatedPrimitives = {};
  final Map<String, String> _imgAliases = {};

  /// Identifies closed constant `EdgeInsets` and `BorderRadius` expressions
  /// repeated >= 3 times across [root] and [defs] so only genuinely recurring
  /// spacing/radius values are consolidated into `<screen>_styles.dart`.
  void prepareRepeatedPrimitives(X root, List<_Def> defs) {
    final counts = <String, int>{};
    final prevTokens = Set<String>.from(_emitter.tokens.used);
    final prevInStyles = ScreenVars.inStylesFile;
    ScreenVars.inStylesFile = true;

    void consider(X val, String kind, Map<X, X>? subst, Map<String, String>? owners) {
      if (subst != null && subst.containsKey(val)) return;
      final unwrapped = _unwrapTok(val);
      if (unwrapped is! Call || !unwrapped.k) return;
      if (kind == 'padding' && !unwrapped.name.startsWith('EdgeInsets.')) return;
      if (kind == 'radius' && !unwrapped.name.startsWith('BorderRadius.')) return;
      if (!_isClosed(val, subst, owners)) return;
      final code = unwrapped.render(true);
      if (code.length < 22) return;
      counts[code] = (counts[code] ?? 0) + 1;
    }

    void scan(X x, Map<X, X>? subst, Map<String, String>? owners, Set<X> seen) {
      if (!seen.add(x)) return;
      if (subst != null && subst.containsKey(x)) return;
      switch (x) {
        case Ref r:
          scan(r.call ?? r.body, subst, owners, seen);
        case Sel s:
          scan(s.flag, subst, owners, seen);
          scan(s.on, subst, owners, seen);
          scan(s.off, subst, owners, seen);
        case Call c:
          for (final p in c.pos) {
            scan(p, subst, owners, seen);
          }
          for (final e in c.named.entries) {
            final slot = _styleSlot(c.name, e.key);
            if (slot != null && (slot.$1 == 'padding' || slot.$1 == 'radius')) {
              consider(e.value, slot.$1, subst, owners);
            } else {
              scan(e.value, subst, owners, seen);
            }
          }
        case ListX l:
          for (final i in l.items) {
            scan(i, subst, owners, seen);
          }
        case Named nm:
          scan(nm.inner, subst, owners, seen);
        case Fn f:
          scan(f.body, subst, owners, seen);
        case Then t:
          scan(t.target, subst, owners, seen);
        case Pick p:
          for (final (_, v) in p.runs) {
            scan(v, subst, owners, seen);
          }
        case Cond c:
          scan(c.item, subst, owners, seen);
        case ForX f:
          if (f.data != null) scan(f.data!, subst, owners, seen);
          scan(f.body, subst, owners, seen);
        case RecordX r:
          for (final (_, v) in r.fields) {
            scan(v, subst, owners, seen);
          }
        case Lit _ || Param _ || Tap _ || Tok _:
      }
    }

    try {
      scan(root, null, null, Set<X>.identity());
      for (final d in defs) {
        scan(d.body, d.subst, d.owners, Set<X>.identity());
      }
    } finally {
      ScreenVars.inStylesFile = prevInStyles;
      _emitter.tokens.used
        ..clear()
        ..addAll(prevTokens);
    }
    for (final e in counts.entries) {
      if (e.value >= 3 && (e.key.contains(',') || e.key.contains('BorderRadius') || e.value >= 5)) {
        _repeatedPrimitives.add(e.key);
      }
    }
  }
  final Map<String, String> _timingAliases = {};
  final Map<String, String> _featurePresetNames = {};

  /// Extracted style functions whose body reads `CssStates`
  /// (`context.state`, `context.stateOf`, `context.isOn`, `context.keyframes`).
  final Set<String> stateReadingFns = {};

  /// Extracted style functions whose return type is nullable (e.g. `TextStyle?`).
  final Set<String> nullableFnNames = {};

  /// Token names referenced inside `<screen>_styles.dart`.
  final manifestStyles = <String, (String, X)>{};
  final Set<String> usedTokens = {};

  bool get isEmpty =>
      !_emitter.screenVars.hasUsed &&
      _usedSharedStyles.isEmpty &&
      _featurePresetNames.isEmpty &&
      _constDecls.isEmpty &&
      _finalDecls.isEmpty &&
      _fnDecls.isEmpty &&
      _usedSvgs.isEmpty &&
      _imgAliases.isEmpty &&
      _timingAliases.isEmpty &&
      _emitter._motion.isEmpty &&
      _emitter._anims.isEmpty;

  String _claim(String base) {
    var clean = base.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '');
    if (clean.isEmpty || !RegExp(r'^[a-z]').hasMatch(clean)) {
      clean = 'style${clean.isEmpty ? '' : clean[0].toUpperCase() + clean.substring(1)}';
    }
    // Never emit Exit-4 lint forbidden names (`c123456`, `textStyle1`, etc.).
    if (RegExp(r'^c[0-9a-f]{6,8}$').hasMatch(clean) ||
        RegExp(r'^(?:insets|textStyle|decoration|bp)\d+$').hasMatch(clean)) {
      clean = '${clean}Style';
    }
    if (_taken.add(clean)) return clean;
    // Disambiguate cleanly with alphabetic suffixes (`Alt`, `B`, `C`, ..., `Aa`, ...).
    final alt = '${clean}Alt';
    if (_taken.add(alt)) return alt;
    for (var n = 1; ; n++) {
      final candidate = '$clean${_alphaSuffix(n)}';
      if (_taken.add(candidate)) return candidate;
    }
  }

  static String _alphaSuffix(int n) {
    // 1 -> B, 2 -> C, ..., 25 -> Z, 26 -> Aa, 27 -> Ab, ...
    var v = n;
    final chars = <int>[];
    if (v < 26) {
      return String.fromCharCode(65 + v);
    }
    v -= 26;
    while (true) {
      chars.add(v % 26);
      v = v ~/ 26 - 1;
      if (v < 0) break;
    }
    final rev = chars.reversed.toList();
    return [
      String.fromCharCode(65 + rev.first),
      for (final c in rev.skip(1)) String.fromCharCode(97 + c),
    ].join();
  }

  static String _cleanCtx(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    var s = raw.replaceFirst(RegExp(r'^_+'), '').replaceAll(RegExp(r'\d+$'), '');
    final words = s.split(RegExp(r'[^A-Za-z0-9]+|(?<=[a-z])(?=[A-Z])')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '';
    final out = StringBuffer();
    for (final (i, w) in words.take(3).indexed) {
      final low = w.toLowerCase();
      if (i == 0) {
        out.write(low);
      } else {
        out.write(low[0].toUpperCase());
        out.write(low.substring(1));
      }
    }
    final res = out.toString();
    if (res.length > 26 || !RegExp(r'^[a-z]').hasMatch(res)) return '';
    return res;
  }

  static String _joinCamel(String prefix, String suffix) {
    if (prefix.isEmpty) return suffix;
    if (prefix.toLowerCase().endsWith(suffix.toLowerCase())) return prefix;
    return '$prefix${suffix[0].toUpperCase()}${suffix.substring(1)}';
  }

  /// Prepares SVG, embedded image, and timing constant aliases so AST rewriting
  /// can point directly at `<screen>_styles.dart`.
  void prepareAssets() {
    for (final e in _emitter._timingNames.entries) {
      final raw = e.value.replaceFirst(RegExp(r'^_+'), '');
      final base = RegExp(r'\d$').hasMatch(raw) ? '${raw}ms' : '${raw}Timing';
      _timingAliases[e.value] = _claim(base);
    }
    for (final e in _emitter._svgs.entries) {
      _svgRawByLocal[e.value] = e.key;
      if (sharedStyles?.promotedSvg(e.key) case final sharedName?) {
        _svgAliases[e.value] = sharedName;
        _sharedSvgLocalKeys.add(e.value);
      } else {
        _svgAliases[e.value] = _claim('vectorSvg');
      }
    }
    for (final e in _emitter._images.entries) {
      _imgAliases[e.value] = _claim('embeddedImage');
    }
  }

  static Map<String, String>? _mergeRenames(
    Map<String, String>? prev,
    bool other,
    Map<String, String> renames,
  ) {
    if (!other || renames.isEmpty) return prev;
    return {
      ...?prev,
      for (final e in renames.entries) e.key: prev?[e.value] ?? e.value,
    };
  }

  /// Collects owner parameter names referenced inside [x] from [owners] in
  /// deterministic encounter order. Returns null if [x] references any
  /// non-owner open variable (`Param`, `subst` hit, `Tap`, `Ref`, `ForX`, or
  /// non-const `Sel.flag`).
  List<String>? _ownerParamsIn(
    X x,
    Map<X, X>? subst,
    Map<String, String>? owners, {
    Map<String, String>? renames,
  }) {
    final used = <String>[];
    void addOwner(String p) {
      if (!used.contains(p)) used.add(p);
    }

    bool collectCode(String code, Map<String, String>? activeRenames) {
      if (owners == null || owners.isEmpty || !code.contains("'")) return true;
      for (final m in RegExp(r"'([^'\\$]*)'").allMatches(code)) {
        final body = m[1]!;
        final whole = activeRenames?[body] ?? body;
        if (owners[whole] case final p?) {
          addOwner(p);
          continue;
        }
        for (final part in body.split(' ')) {
          if (ownerOf(part) case (final name, _)) {
            final mapped = activeRenames?[name] ?? name;
            if (owners[mapped] case final p?) addOwner(p);
          }
        }
      }
      return true;
    }

    bool usesScreenPrivateState(String code) =>
        code.contains('HtmlRequestScope.') ||
        code.contains('StateScope.of(') ||
        code.contains('StateController.') ||
        code.contains('_state.') ||
        code.contains('_controller') ||
        RegExp(r'\bkf\d+\b').hasMatch(code) ||
        RegExp(r'\b(?:_?hovered|_?pressed|_?focusWithin|_?focused|_?focusVisible)(?:[A-Z][a-z]*|\d+)?\b').hasMatch(code) ||
        RegExp(r'\b_[a-zA-Z0-9]+\.value\b').hasMatch(code);

    bool isClosedCondTest(String test) {
      if (usesScreenPrivateState(test)) return false;
      for (final m in RegExp(r'\b([A-Za-z_]\w*)\b').allMatches(test)) {
        final id = m[1]!;
        if (!const {'context', 'isDark', 'w', 'h', 'true', 'false'}.contains(id)) return false;
      }
      return true;
    }

    bool walk(X n, Map<String, String>? activeRenames) {
      if (subst != null && subst.containsKey(n)) return false;
      return switch (n) {
        Param _ || Tap _ || Ref _ || ForX _ => false,
        Lit l => !usesScreenPrivateState(l.code) && collectCode(l.code, activeRenames),
        Tok t => walk(t.value, activeRenames),
        Sel s => () {
          final flagSubst = subst != null && subst.containsKey(s.flag);
          if (!flagSubst && s.flag is Lit && (s.flag as Lit).code == 'true') {
            return walk(s.on, _mergeRenames(activeRenames, s.otherOn, s.renames));
          }
          if (!flagSubst && s.flag is Lit && (s.flag as Lit).code == 'false') {
            return walk(s.off, _mergeRenames(activeRenames, !s.otherOn, s.renames));
          }
          return walk(s.flag, activeRenames) &&
              walk(s.on, _mergeRenames(activeRenames, s.otherOn, s.renames)) &&
              walk(s.off, _mergeRenames(activeRenames, !s.otherOn, s.renames));
        }(),
        Call c => c.pos.every((e) => walk(e, activeRenames)) && c.named.values.every((e) => walk(e, activeRenames)),
        MapX m =>
          m.keys.every((k) => collectCode(str(k), activeRenames)) && m.items.every((e) => walk(e, activeRenames)),
        ListX l => l.items.every((e) => walk(e, activeRenames)),
        Named nm => walk(nm.inner, activeRenames),
        Fn f => walk(f.body, activeRenames),
        Then t => collectCode(t.suffix, activeRenames) && walk(t.target, activeRenames),
        Pick p => p.runs.every((r) => walk(r.$2, activeRenames)),
        Cond c => isClosedCondTest(c.test) && collectCode(c.test, activeRenames) && walk(c.item, activeRenames),
        RecordX r => r.fields.every((f) => walk(f.$2, activeRenames)),
      };
    }

    return walk(x, renames) ? used : null;
  }

  /// Whether [x] is closed with respect to any widget parameters, owner
  /// parameters, or loop binders in the current scope.
  bool _isClosed(
    X x,
    Map<X, X>? subst,
    Map<String, String>? owners, {
    Map<String, String>? renames,
  }) {
    final p = _ownerParamsIn(x, subst, owners, renames: renames);
    return p != null && p.isEmpty;
  }

  static bool _containsNull(X x) => switch (x) {
    Lit l => l.code.trim() == 'null',
    Call c when c.name == darkScheme => c.pos.any(_containsNull),
    Call c when c.name == 'context.state' || c.name == 'context.stateOf' => c.pos.any(_containsNull),
    Call c when c.name == 'context.keyframes' => c.pos.any(_containsNull),
    MapX m => m.items.any(_containsNull),
    ListX l => l.items.any(_containsNull),
    Pick p => p.runs.any((r) => _containsNull(r.$2)),
    Sel s => _containsNull(s.on) || _containsNull(s.off),
    _ => false,
  };

  static bool _allBoxDecorations(X x) => switch (x) {
    Call c when c.name == 'BoxDecoration' => true,
    Call c when c.name == darkScheme => c.pos.every(_allBoxDecorations),
    Call c when c.name == 'context.state' || c.name == 'context.stateOf' =>
      c.pos.length >= 2 && _allBoxDecorations(c.pos[c.pos.length - 2]) && _allBoxDecorations(c.pos.last),
    Call c when c.name == 'context.keyframes' =>
      c.pos.length >= 4 && _allBoxDecorations(c.pos[1]) && _allBoxDecorations(c.pos[3]),
    MapX m => m.items.every(_allBoxDecorations),
    ListX l => l.items.every(_allBoxDecorations),
    Pick p => p.runs.every((r) => _allBoxDecorations(r.$2)),
    Sel s => _allBoxDecorations(s.on) && _allBoxDecorations(s.off),
    Tok t => _allBoxDecorations(t.value),
    _ => false,
  };

  bool _isTrivialStyle(X x) {
    if (x is Lit) return true;
    if (x is Tok) return _emitter.tokens.hasName(x);
    if (x is Call && x.pos.isEmpty && x.named.isEmpty && (x.name == 'BoxDecoration' || x.name == 'TextStyle')) {
      return true;
    }
    if (x is MapX && x.items.isEmpty) return true;
    return false;
  }

  /// Unwraps a [Tok] that `tokens.dart` will not declare (e.g. under `sourceOnly`).
  X _unwrapTok(X x) => x is Tok && !_emitter.tokens.hasName(x) ? x.value : x;

  static String _styleBaseName(String kind, String ctx, X val) {
    switch (kind) {
      case 'textStyle':
        if (ctx.isNotEmpty) return _joinCamel(ctx, 'text');
        if (val is Call && val.name == 'TextStyle') {
          final fam = val.named['fontFamily'];
          final fw = val.named['fontWeight'];
          final weight = switch (fw is Lit ? fw.code : null) {
            'FontWeight.w300' => 'Light',
            'FontWeight.w500' => 'Medium',
            'FontWeight.w600' => 'Semibold',
            'FontWeight.w700' => 'Bold',
            'FontWeight.w800' => 'Extrabold',
            _ => '',
          };
          final italic = val.named['fontStyle'] is Lit && (val.named['fontStyle']! as Lit).code == 'FontStyle.italic'
              ? 'Italic'
              : '';
          if (fam is Lit) {
            final words = fam.code
                .replaceAll(RegExp("['\"]"), '')
                .split(RegExp(r'[^A-Za-z]+'))
                .where((w) => w.isNotEmpty)
                .take(2)
                .toList();
            if (words.isNotEmpty) {
              final head = [
                words.first.toLowerCase(),
                for (final w in words.skip(1)) w[0].toUpperCase() + w.substring(1).toLowerCase(),
              ].join();
              return '$head$weight${italic}Text';
            }
          }
          if (weight.isNotEmpty || italic.isNotEmpty) {
            final w = '$weight$italic';
            return '${w[0].toLowerCase()}${w.substring(1)}Text';
          }
        }
        return 'bodyText';
      case 'decoration':
        if (ctx.isNotEmpty) return _joinCamel(ctx, 'surface');
        if (val is Call) {
          if (val.name == 'GradientBand') return 'gradientBandSurface';
          if (val.name == 'InnerShadow') return 'innerShadowSurface';
          if (val.name == 'BoxDecoration') {
            if (val.named.containsKey('gradient')) return 'gradientSurface';
            if (val.named.containsKey('boxShadow')) return 'elevatedSurface';
            if (val.named.containsKey('border')) return 'borderedSurface';
            if (val.named.containsKey('borderRadius')) return 'roundedSurface';
            return 'filledSurface';
          }
        }
        return 'boxSurface';
      case 'face':
        return _joinCamel(ctx, 'face');
      case 'strutStyle':
        return _joinCamel(ctx, 'strut');
      case 'font':
        return _joinCamel(ctx, 'font');
      case 'filter':
        return _joinCamel(ctx, 'colorFilter');
      case 'motion':
        return _joinCamel(ctx, 'motion');
      case 'duration':
        if (val is Call && val.name == 'Duration') {
          final ms = int.tryParse(val.named['milliseconds'] is Lit ? (val.named['milliseconds']! as Lit).code : '');
          if (ms != null) {
            if (ms <= 120) return 'instantDuration';
            if (ms <= 160) return 'quickDuration';
            if (ms <= 220) return 'fastDuration';
            if (ms <= 320) return 'mediumDuration';
            if (ms <= 500) return 'slowDuration';
            return 'longDuration';
          }
        }
        return 'motionDuration';
      case 'curve':
        return 'easeCurve';
      case 'padding':
        return _joinCamel(ctx, 'padding');
      case 'radius':
        return _joinCamel(ctx, 'radius');
      case 'svg':
        return _joinCamel(ctx, 'svg');
      default:
        return _joinCamel(ctx, 'style');
    }
  }

  bool _isShareableConstExpr(String expr) {
    final screenTokens = _emitter.screenVars.tokensClass;
    final screenColors = _emitter.screenVars.colorsClass;
    if (expr.contains('$screenTokens.') ||
        expr.contains('$screenColors.') ||
        expr.contains('_Tokens.') ||
        expr.contains('_Colors.') ||
        RegExp(r'\b_(?:svg|img)\d+\b').hasMatch(expr)) {
      return false;
    }
    for (final local in [
      ..._constByCode.values,
      ..._timingAliases.values,
      for (final e in _svgAliases.entries)
        if (!_sharedSvgLocalKeys.contains(e.key)) e.value,
      ..._imgAliases.values,
    ]) {
      if (RegExp('\\b${RegExp.escape(local)}\\b').hasMatch(expr)) return false;
    }
    return true;
  }

  /// Hoists a pure constant expression [val] into `<screen>_styles.dart` (or
  /// `shared_styles.dart` when [sharedOnly] is true) and returns its identifier
  /// (without `styles.` prefix), or null when [sharedOnly] declines hoisting.
  String? _hoistConst(
    String kind,
    String ctx,
    X val, {
    String? explicitType,
    Map<String, String>? renames,
  }) {
    final prevUsed = Set<String>.from(_emitter.tokens.used);
    final prevOwners = X.owners;
    final prevRenames = X.renames;
    _emitter.tokens.used.clear();
    X.owners = null;
    X.renames = renames;
    final prevInStyles = ScreenVars.inStylesFile;
    ScreenVars.inStylesFile = true;
    final rendered = val.render(true);
    ScreenVars.inStylesFile = prevInStyles;
    X.owners = prevOwners;
    X.renames = prevRenames;
    final localTokens = Set<String>.from(_emitter.tokens.used);
    _emitter.tokens.used
      ..clear()
      ..addAll(prevUsed);

    final key = '${explicitType ?? ''}|$rendered';
    final shared = sharedStyles;
    if (shared != null) {
      if (!shared.frozen) {
        if (_isShareableConstExpr(rendered)) {
          final screens = recordScreenIds ?? [_emitter.page.id];
          final suggested = _styleBaseName(kind, ctx, val);
          for (final sid in screens) {
            shared.manifestStyles[key] = (kind, val);
            shared.recordConst(sid, key, rendered, explicitType, suggested, localTokens);
          }
        }
        if (sharedOnly) return null;
      } else if (shared.promotedConst(key) case final sharedName?) {
        _usedSharedStyles.add(sharedName);
        return sharedName;
      } else if (sharedOnly) {
        return null;
      }
    } else if (sharedOnly) {
      return null;
    }
    usedTokens.addAll(localTokens);
    return _constByCode.putIfAbsent(key, () {
      final name = _claim(_styleBaseName(kind, ctx, val));
      manifestStyles[name] = (kind, val);
      if (explicitType != null) {
        _constDecls.add('const $name = $explicitType$rendered;');
      } else {
        _constDecls.add('const $name = $rendered;');
      }
      return name;
    });
  }

  /// Hoists a context-dependent style expression [val] into a top-level
  /// function `<returnType> <name>(BuildContext context[, String owner...])` in
  /// `<screen>_styles.dart` (or `shared_styles.dart` when [sharedOnly] is true)
  /// and returns its identifier (without `styles.`), or null when [sharedOnly]
  /// declines hoisting.
  String? _hoistFn(
    String kind,
    String ctx,
    X val,
    String returnType, {
    List<String> ownerParams = const [],
    Map<String, String>? owners,
    Map<String, String>? renames,
  }) {
    final prevUsed = Set<String>.from(_emitter.tokens.used);
    final prevOwners = X.owners;
    final prevRenames = X.renames;
    _emitter.tokens.used.clear();
    final formalOwners = <String>[
      for (var i = 0; i < ownerParams.length; i++) i == 0 ? 'owner' : 'owner${_alphaSuffix(i)}',
    ];
    if (ownerParams.isNotEmpty && owners != null) {
      final paramToFormal = {for (var i = 0; i < ownerParams.length; i++) ownerParams[i]: formalOwners[i]};
      X.owners = {
        for (final e in owners.entries)
          if (paramToFormal[e.value] case final f?) e.key: f,
      };
    } else {
      X.owners = null;
    }
    X.renames = renames;
    final prevMinW = Pick.activeMinWidth, prevMaxW = Pick.activeMaxWidth;
    final prevInStyles = ScreenVars.inStylesFile;
    Pick.activeMinWidth = null;
    Pick.activeMaxWidth = null;
    ScreenVars.inStylesFile = true;
    final raw = val.render(false);
    ScreenVars.inStylesFile = prevInStyles;
    Pick.activeMinWidth = prevMinW;
    Pick.activeMaxWidth = prevMaxW;
    X.owners = prevOwners;
    X.renames = prevRenames;
    final localTokens = Set<String>.from(_emitter.tokens.used);
    _emitter.tokens.used
      ..clear()
      ..addAll(prevUsed);

    final sigParams = [
      'BuildContext context',
      for (final f in formalOwners) 'String $f',
    ].join(', ');
    final (locals, body) = readSizeOnce(raw);
    final key = '$returnType|$sigParams|${locals.join(';')}|$body';
    final shared = sharedStyles;
    if (shared != null && ownerParams.isEmpty) {
      if (!shared.frozen) {
        final full = locals.isEmpty ? body : '${locals.join(' ')} $body';
        final readsCssState = RegExp(r'context\.(state|stateOf|isOn|keyframes)\b|CssStates\.').hasMatch(raw);
        if (!readsCssState &&
            _isShareableConstExpr(full) &&
            !_fnByKey.values.any((local) => RegExp('\\b${RegExp.escape(local)}\\b').hasMatch(full))) {
          final screens = recordScreenIds ?? [_emitter.page.id];
          final suggested = _styleBaseName(kind, ctx, val);
          for (final sid in screens) {
            shared.manifestStyles[key] = (kind, val);
            shared.recordFn(
              sid,
              key,
              returnType,
              sigParams,
              locals,
              body,
              suggested,
              localTokens,
            );
          }
        }
        if (sharedOnly) return null;
      } else if (shared.promotedFn(key) case final sharedName?) {
        _usedSharedStyles.add(sharedName);
        return sharedName;
      } else if (sharedOnly) {
        return null;
      }
    } else if (sharedOnly) {
      return null;
    }
    usedTokens.addAll(localTokens);
    return _fnByKey.putIfAbsent(key, () {
      final name = _claim(_styleBaseName(kind, ctx, val));
      manifestStyles[name] = (kind, val);
      if (returnType.endsWith('?')) nullableFnNames.add(name);
      if (RegExp(r'context\.(state|stateOf|isOn|keyframes)\b').hasMatch(raw)) {
        stateReadingFns.add(name);
      }
      if (locals.isEmpty) {
        _fnDecls.add('$returnType $name($sigParams) => $body;');
      } else {
        final lines = [
          '$returnType $name($sigParams) {',
          for (final l in locals) '  $l',
          '  return $body;',
          '}',
        ];
        _fnDecls.add(lines.join('\n'));
      }
      return name;
    });
  }

    X _rewriteChildrenOf(
      X node, {
      required String ctx,
      required Map<X, X>? subst,
      required Map<String, String>? owners,
      required Map<String, String>? renames,
      required bool insideStyles,
    }) => switch (node) {
      Call c => Call(
        c.name,
        pos: [
          for (final p in c.pos)
            rewrite(p, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: insideStyles),
        ],
        named: {
          for (final e in c.named.entries)
            e.key: rewrite(
              e.value,
              ctx: ctx,
              subst: subst,
              owners: owners,
              renames: renames,
              insideStyles: insideStyles,
            ),
        },
        ctorConst: c.ctorConst,
      )
        ..why = c.why
        ..sourceNode = c.sourceNode,
      MapX m => MapX(
        m.keys,
        [
          for (final i in m.items)
            rewrite(i, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: insideStyles),
        ],
      ),
      TypedListX l => TypedListX(
        l.elementType,
        [
          for (final i in l.items)
            rewrite(i, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: insideStyles),
        ],
      ),
      ListX l => ListX([
        for (final i in l.items)
          rewrite(i, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: insideStyles),
      ]),
      _ => rewrite(node, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: insideStyles),
    };

  /// Rewrites [x], hoisting eligible style sub-expressions into this
  /// stylesheet. When [insideStyles] is true, references omit `styles.` and
  /// only pure `const` sub-styles are hoisted (so dynamic functions inside
  /// `<screen>_styles.dart` share deduplicated base `const` decorations/styles).
  X rewrite(
    X x, {
    String ctx = '',
    Map<X, X>? subst,
    Map<String, String>? owners,
    Map<String, String>? renames,
    bool insideStyles = false,
  }) {
    if (subst != null && subst.containsKey(x)) return x;
    String ref(String name) => insideStyles ? name : 'styles.$name';
    X rec(X child, {String? nextCtx, Map<String, String>? nextRenames, bool? inner}) => rewrite(
      child,
      ctx: nextCtx ?? ctx,
      subst: subst,
      owners: owners,
      renames: nextRenames ?? renames,
      insideStyles: inner ?? insideStyles,
    );

    switch (x) {
      case Lit l:
        if (_svgAliases[l.code] case final name?) {
          if (_sharedSvgLocalKeys.contains(l.code)) {
            _usedSharedStyles.add(name);
            return Lit(ref(name), k: true);
          } else if (sharedOnly) {
            if (_svgRawByLocal[l.code] case final rawSvg?) {
              for (final sid in (recordScreenIds ?? [_emitter.page.id])) {
                sharedStyles?.recordSvg(sid, rawSvg);
              }
            }
            return l;
          } else {
            _usedSvgs.add(l.code);
            if (_svgRawByLocal[l.code] case final rawSvg?) {
              sharedStyles?.recordSvg(_emitter.page.id, rawSvg);
            }
            return Lit(ref(name), k: true);
          }
        }
        if (_imgAliases[l.code] case final name?) return Lit(ref(name), k: false);
        if (_timingAliases[l.code] case final name?) return Lit(ref(name), k: true);
        if (_timingAliases.isNotEmpty && l.code.contains('_')) {
          final rewritten = _rewriteTimingRef(l.code, prefix: insideStyles ? '' : 'styles.');
          if (rewritten != l.code) return Lit(rewritten, k: l.k);
        }
        return l;
      case Ref r:
        if (subst != null && subst.containsKey(r)) return subst[r]!;
        final nextCtx = _cleanCtx(r.name ?? r.hint);
        final resolved = r.call ?? r.body;
        return rec(resolved, nextCtx: nextCtx.isEmpty ? ctx : nextCtx);
      case Named n:
        final nextCtx = _cleanCtx(n.name);
        return Named(n.name, rec(n.inner, nextCtx: nextCtx.isEmpty ? ctx : nextCtx));
      case Tok t:
        if (!_emitter.tokens.hasName(t)) return rec(t.value);
        return t;
      case Param p:
        return p;
      case Tap t:
        return t;
      case Sel s:
        if (insideStyles) {
          final collapsed = _collapseStyleBranch(s);
          if (!identical(collapsed, s)) return rec(collapsed);
        }
        final flagSubst = subst != null && subst.containsKey(s.flag);
        final onRenames = _mergeRenames(renames, s.otherOn, s.renames);
        final offRenames = _mergeRenames(renames, !s.otherOn, s.renames);
        if (!flagSubst && s.flag is Lit && (s.flag as Lit).code == 'true' && (!s.otherOn || s.renames.isEmpty)) {
          return rec(s.on, nextRenames: onRenames);
        }
        if (!flagSubst && s.flag is Lit && (s.flag as Lit).code == 'false' && (s.otherOn || s.renames.isEmpty)) {
          return rec(s.off, nextRenames: offRenames);
        }
        return Sel(
          s.attr,
          rec(s.flag),
          rec(s.on, nextRenames: onRenames),
          rec(s.off, nextRenames: offRenames),
          renames: s.renames,
          otherOn: s.otherOn,
        );
      case Fn f:
        return Fn(f.params, rec(f.body));
      case Then t:
        return Then(rec(t.target), t.suffix);
      case Pick p:
        if (insideStyles) {
          final collapsed = _collapseStyleBranch(p);
          if (!identical(collapsed, p)) return rec(collapsed);
        }
        return Pick([for (final (w, v) in p.runs) (w, rec(v))], p.tokens);
      case Cond c:
        return Cond(c.test, rec(c.item));
      case ForX f:
        return f.withParts(f.data == null ? null : rec(f.data!), rec(f.body));
      case RecordX r:
        return RecordX([
          for (final (k, v) in r.fields) (k, _maybeHoistDataField(k, v, ctx, subst, owners, renames, insideStyles)),
        ]);
      case MapX m:
        return MapX(m.keys, [for (final item in m.items) rec(item)]);
      case TypedListX l:
        return TypedListX(l.elementType, [for (final item in l.items) rec(item)]);
      case ListX l:
        if (_fontFeaturePresetOf(l) case final presetKey?) {
          final screens = recordScreenIds ?? [_emitter.page.id];
          for (final sid in screens) {
            sharedStyles?.recordFeaturePreset(sid, presetKey);
          }
          if (sharedStyles?.promotedFeaturePreset(presetKey) case final sharedName?) {
            _usedSharedStyles.add(sharedName);
            return Lit(insideStyles ? sharedName : 'styles.$sharedName', k: true);
          }
          if (sharedOnly) return ListX([for (final item in l.items) rec(item)]);
          final name = _featurePresetNames.putIfAbsent(presetKey, () => _claim(presetKey));
          return Lit(insideStyles ? name : 'styles.$name', k: true);
        }
        return ListX([for (final item in l.items) rec(item)]);
      case Call c:
        if (insideStyles && c.name == darkScheme) {
          final collapsed = _collapseStyleBranch(c);
          if (!identical(collapsed, c)) return rec(collapsed);
        }
        return _rewriteCall(c, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: insideStyles);
    }
  }

  X _maybeHoistDataField(
    String fieldName,
    X val,
    String ctx,
    Map<X, X>? subst,
    Map<String, String>? owners,
    Map<String, String>? renames,
    bool insideStyles,
  ) {
    if (subst != null && subst.containsKey(val)) return val;
    final unwrapped = _unwrapTok(val);
    if (unwrapped.k &&
        _isClosed(val, subst, owners, renames: renames) &&
        !_isTrivialStyle(unwrapped) &&
        unwrapped is Call) {
      final kind = switch (unwrapped.name) {
        'TextStyle' => 'textStyle',
        'StrutStyle' => 'strutStyle',
        'BoxDecoration' || 'GradientBand' || 'InnerShadow' || 'OuterShadow' || 'OutlineRing' => 'decoration',
        'FaceMetrics' => 'face',
        'InlineFont' => 'font',
        'ColorFilter.matrix' || 'ColorFilter.mode' => 'filter',
        _ => null,
      };
      if (kind != null) {
        final inner = _rewriteChildrenOf(
          unwrapped,
          ctx: ctx,
          subst: subst,
          owners: owners,
          renames: renames,
          insideStyles: true,
        );
        final name = _hoistConst(
          kind,
          _cleanCtx(fieldName).isEmpty ? ctx : _cleanCtx(fieldName),
          inner,
          renames: renames,
        );
        if (name != null) return Lit(insideStyles ? name : 'styles.$name', k: true);
      }
    }
    return rewrite(val, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: insideStyles);
  }

  X _rewriteCall(
    Call c, {
    required String ctx,
    required Map<X, X>? subst,
    required Map<String, String>? owners,
    required Map<String, String>? renames,
    required bool insideStyles,
  }) {
    String ref(String name) => insideStyles ? name : 'styles.$name';

    // When rewriting inside a dynamic style expression (e.g. a `context.state`
    // map inside `<screen>_styles.dart`), hoist standalone `const` style objects
    // so identical hover/dark/rest decorations share one `const`.
    if (insideStyles && c.k && _isClosed(c, subst, owners, renames: renames) && !_isTrivialStyle(c)) {
      final innerKind = switch (c.name) {
        'BoxDecoration' || 'GradientBand' || 'InnerShadow' || 'OuterShadow' || 'OutlineRing' => 'decoration',
        'TextStyle' => 'textStyle',
        'StrutStyle' => 'strutStyle',
        'FaceMetrics' => 'face',
        'InlineFont' => 'font',
        'ColorFilter.matrix' || 'ColorFilter.mode' => 'filter',
        _ => null,
      };
      if (innerKind != null) {
        final inner = _rewriteChildrenOf(
          c,
          ctx: ctx,
          subst: subst,
          owners: owners,
          renames: renames,
          insideStyles: true,
        );
        final name = _hoistConst(innerKind, ctx, inner, renames: renames);
        if (name != null) return Lit(name, k: true);
      }
    }

    // Track `StateOwner(id: '...')` as semantic context for its children/motion.
    var callCtx = ctx;
    if (c.name == 'StateOwner') {
      final idArg = c.named['id'];
      if (idArg is Lit) {
        final cleaned = _cleanCtx(idArg.code.replaceAll("'", ''));
        if (cleaned.isNotEmpty) callCtx = cleaned;
      }
    }

    final newPos = <X>[];
    for (final (i, p) in c.pos.indexed) {
      if (c.name == 'DefaultTextStyle.of(context).style.merge' && i == 0 && !insideStyles) {
        final hoisted = _hoistSlotOrBranches(
          p,
          'textStyle',
          'TextStyle',
          true,
          callCtx,
          subst,
          owners,
          renames: renames,
        );
        if (hoisted != null) {
          newPos.add(hoisted);
          continue;
        }
      }
      if (c.name == 'SvgPicture.string' &&
          i == 0 &&
          !insideStyles &&
          !p.k &&
          _isClosed(p, subst, owners, renames: renames)) {
        final inner = rewrite(p, ctx: callCtx, subst: subst, owners: owners, renames: renames, insideStyles: true);
        if (!inner.k && !_containsNull(inner)) {
          final name = _hoistFn('svg', callCtx, inner, 'String', renames: renames);
          if (name != null) {
            newPos.add(Lit('styles.$name(context)', k: false));
            continue;
          }
        }
      }
      newPos.add(rewrite(p, ctx: callCtx, subst: subst, owners: owners, renames: renames, insideStyles: insideStyles));
    }

    final newNamed = <String, X>{};
    for (final e in c.named.entries) {
      var slot = _styleSlot(c.name, e.key);
      if (slot == null && !insideStyles && c.name == 'BackdropFilter' && e.key == 'filter') {
        final u = _unwrapTok(e.value);
        if (u is Call && (u.name == 'ColorFilter.matrix' || u.name == 'ColorFilter.mode')) {
          slot = ('filter', 'ColorFilter', false);
        }
      }
      if (slot == null &&
          !insideStyles &&
          (c.name.startsWith('_') || _emitter._isPromotedComponent(c.name))) {
        slot = _inferredValueSlot(e.value);
      }
      if (slot != null && !insideStyles) {
        final (kind, returnType, nullable) = slot;
        final hoisted = _hoistSlotOrBranches(
          e.value,
          kind,
          returnType,
          nullable,
          callCtx,
          subst,
          owners,
          renames: renames,
        );
        if (hoisted != null) {
          newNamed[e.key] = hoisted;
          continue;
        }
      }
      if (slot != null &&
          slot.$1 != 'padding' &&
          slot.$1 != 'radius' &&
          insideStyles &&
          e.value.k &&
          _isClosed(e.value, subst, owners, renames: renames)) {
        final inner = rewrite(
          e.value,
          ctx: callCtx,
          subst: subst,
          owners: owners,
          renames: renames,
          insideStyles: true,
        );
        if (inner.k && !_isTrivialStyle(inner)) {
          final name = _hoistConst(slot.$1, callCtx, inner, renames: renames);
          if (name != null) {
            newNamed[e.key] = Lit(ref(name), k: true);
            continue;
          }
        }
      }
      newNamed[e.key] = rewrite(
        e.value,
        ctx: callCtx,
        subst: subst,
        owners: owners,
        renames: renames,
        insideStyles: insideStyles,
      );
    }

    return Call(c.name, pos: newPos, named: newNamed, ctorConst: c.ctorConst, hostCall: c.hostCall)
      ..why = c.why
      ..sourceNode = c.sourceNode;
  }

  static (String kind, String returnType, bool nullable)? _styleSlot(String widget, String arg) {
    final base = widget.contains('<') ? widget.substring(0, widget.indexOf('<')) : widget;
    switch ((base, arg)) {
      case (
        'SnappedBackground' ||
            'DecoratedBox' ||
            'Container' ||
            'AnimatedContainer' ||
            'InlineFrame' ||
            'InlineFrameSpan',
        'decoration',
      ):
        return ('decoration', 'Decoration', false);
      case ('Container' || 'AnimatedContainer', 'foregroundDecoration'):
        return ('decoration', 'Decoration', true);
      case ('InlineBox', 'decoration'):
        return ('decoration', 'Decoration', true);
      case ('DefaultTextStyle' || 'DefaultTextStyle.merge' || 'HtmlTextInput' || 'HtmlSelectValue', 'style'):
        return ('textStyle', 'TextStyle', false);
      case (
        'Text' || 'Text.rich' || 'TextSpan' || 'InlineFrameSpan' || 'InlineText' || 'InlineBox' || 'InlineFlow' || 'LineBox',
        'style',
      ):
        return ('textStyle', 'TextStyle', true);
      case ('Text' || 'Text.rich', 'strutStyle'):
        return ('strutStyle', 'StrutStyle', true);
      case ('Padding' || 'Container' || 'AnimatedContainer' || 'AnimatedPadding', 'padding'):
        return ('padding', 'EdgeInsets', false);
      case ('Container' || 'AnimatedContainer' || 'InlineBox' || 'InlineFrameSpan', 'margin'):
        return ('padding', 'EdgeInsets', true);
      case ('InlineFrameSpan', 'insets'):
        return ('padding', 'EdgeInsets', false);
      case ('FlexCell', 'frame'):
        return ('padding', 'EdgeInsets', true);
      case ('ClipRRect' || 'OuterShadow', 'borderRadius'):
        return ('radius', 'BorderRadius', false);
      case ('InlineFlow' || 'LineBox' || 'InlineBox', 'face'):
        return ('face', 'FaceMetrics', true);
      case ('InlineFlow' || 'InlineBox', 'font'):
        return ('font', 'InlineFont', true);
      case ('ColorFiltered', 'colorFilter'):
        return ('filter', 'ColorFilter', false);
      case ('StateOwner', 'motion'):
        return ('motion', 'Map<String, Timing>', false);
      case (
        'AnimatedContainer' ||
            'AnimatedPadding' ||
            'AnimatedOpacity' ||
            'AnimatedScale' ||
            'AnimatedDefaultTextStyle' ||
            'AnimatedSlide' ||
            'AnimatedRotation' ||
            'AnimatedPositioned' ||
            'TweenAnimationBuilder',
        'duration',
      ):
        return ('duration', 'Duration', false);
      case (
        'AnimatedContainer' ||
            'AnimatedPadding' ||
            'AnimatedOpacity' ||
            'AnimatedScale' ||
            'AnimatedDefaultTextStyle' ||
            'AnimatedSlide' ||
            'AnimatedRotation' ||
            'AnimatedPositioned' ||
            'TweenAnimationBuilder',
        'curve',
      ):
        return ('curve', 'Curve', false);
      default:
        return null;
    }
  }

  /// Infers a hoistable style slot (`TextStyle` / `BoxDecoration` / `ShapeDecoration`)
  /// for style arguments passed directly to extracted private widgets (e.g.
  /// `_Card(labelStyle: TextStyle(...))`). Uses the concrete subtype so it stays
  /// assignable to both concrete (`BoxDecoration`) and abstract (`Decoration`) params.
  (String kind, String returnType, bool nullable)? _inferredValueSlot(X val) {
    final u = _unwrapTok(val);
    if (u is Call) {
      if (u.name == 'TextStyle') return ('textStyle', 'TextStyle', false);
      if (u.name == 'BoxDecoration') return ('decoration', 'BoxDecoration', false);
      if (u.name == 'ShapeDecoration') return ('decoration', 'ShapeDecoration', false);
    }
    if (u is Sel) {
      final a = _inferredValueSlot(u.on);
      final b = _inferredValueSlot(u.off);
      if (a != null && b != null && a.$1 == b.$1 && a.$2 == b.$2) {
        return (a.$1, a.$2, a.$3 || b.$3);
      }
      if (a != null && u.off is Lit && (u.off as Lit).code == 'null') {
        return (a.$1, a.$2, true);
      }
      if (b != null && u.on is Lit && (u.on as Lit).code == 'null') {
        return (b.$1, b.$2, true);
      }
    }
    if (u is Pick && u.runs.isNotEmpty) {
      (String, String, bool)? first;
      var nullable = false;
      for (final (_, value) in u.runs) {
        if (value is Lit && value.code == 'null') {
          nullable = true;
          continue;
        }
        final s = _inferredValueSlot(value);
        if (s == null) return null;
        if (first == null) {
          first = s;
        } else if (first.$1 != s.$1 || first.$2 != s.$2) {
          return null;
        }
        nullable = nullable || s.$3;
      }
      if (first != null) return (first.$1, first.$2, nullable);
    }
    return null;
  }

  /// Hoists [val] directly when closed (modulo owner params), or recurses into
  /// conditional `Sel`/`Pick` branches (e.g. `_hovered ? hoverStyle : restStyle`)
  /// so each closed style branch still hoists into `<screen>_styles.dart`.
  X? _hoistSlotOrBranches(
    X val,
    String kind,
    String returnType,
    bool nullable,
    String ctx,
    Map<X, X>? subst,
    Map<String, String>? owners, {
    Map<String, String>? renames,
  }) {
    final ownerParams = _ownerParamsIn(val, subst, owners, renames: renames);
    if (ownerParams != null && ownerParams.length <= 4) {
      return _hoistSlot(
        val,
        kind,
        returnType,
        nullable,
        ctx,
        subst,
        owners,
        renames: renames,
        ownerParams: ownerParams,
      );
    }
    if (val is Sel) {
      final onRenames = _mergeRenames(renames, val.otherOn, val.renames);
      final offRenames = _mergeRenames(renames, !val.otherOn, val.renames);
      final hoistedOn = _hoistSlotOrBranches(
        val.on,
        kind,
        returnType,
        nullable,
        ctx,
        subst,
        owners,
        renames: onRenames,
      );
      final hoistedOff = _hoistSlotOrBranches(
        val.off,
        kind,
        returnType,
        nullable,
        ctx,
        subst,
        owners,
        renames: offRenames,
      );
      if (hoistedOn == null && hoistedOff == null) return null;
      return Sel(
        val.attr,
        rewrite(val.flag, ctx: ctx, subst: subst, owners: owners, renames: renames),
        hoistedOn ?? rewrite(val.on, ctx: ctx, subst: subst, owners: owners, renames: onRenames),
        hoistedOff ?? rewrite(val.off, ctx: ctx, subst: subst, owners: owners, renames: offRenames),
        renames: val.renames,
        otherOn: val.otherOn,
      );
    }
    if (val is Pick) {
      var any = false;
      final runs = <(int, X)>[];
      for (final (w, v) in val.runs) {
        final hv = _hoistSlotOrBranches(v, kind, returnType, nullable, ctx, subst, owners, renames: renames);
        if (hv != null) any = true;
        runs.add((w, hv ?? rewrite(v, ctx: ctx, subst: subst, owners: owners, renames: renames)));
      }
      return any ? Pick(runs, val.tokens) : null;
    }
    return null;
  }

  X? _hoistSlot(
    X rawVal,
    String kind,
    String returnType,
    bool nullable,
    String ctx,
    Map<X, X>? subst,
    Map<String, String>? owners, {
    Map<String, String>? renames,
    List<String> ownerParams = const [],
  }) {
    final val = _unwrapTok(rawVal);
    if (_isTrivialStyle(val)) return null;
    if (kind == 'padding' || kind == 'radius') {
      if (ownerParams.isNotEmpty || !val.k || val is! Call) return null;
      final prevInStyles = ScreenVars.inStylesFile;
      final prevTokens = Set<String>.from(_emitter.tokens.used);
      ScreenVars.inStylesFile = true;
      final code = val.render(true);
      ScreenVars.inStylesFile = prevInStyles;
      _emitter.tokens.used
        ..clear()
        ..addAll(prevTokens);
      if (!_repeatedPrimitives.contains(code)) return null;
    }
    if (ownerParams.isEmpty && val.k) {
      // Rewrite children only (e.g., FaceMetrics inside InlineFont, timing
      // aliases inside StateOwner.motion) without collapsing `val` itself first.
      final inner = _rewriteChildrenOf(
        val,
        ctx: ctx,
        subst: subst,
        owners: owners,
        renames: renames,
        insideStyles: true,
      );
      if (_isTrivialStyle(inner) || !inner.k) return null;
      final explicitType = kind == 'motion' ? '<String, Timing>' : null;
      final name = _hoistConst(kind, ctx, inner, explicitType: explicitType, renames: renames);
      if (name == null) return null;
      return Lit('styles.$name', k: true);
    }
    // Dynamic style (`context.isDark`, `context.state`, `context.stateOf`, `Pick`, `context.keyframes`).
    if (kind == 'motion') return null;
    final hasNull = _containsNull(val);
    if (hasNull && !nullable) return null;
    final collapsed = _collapseStyleBranch(val);
    final inner = rewrite(collapsed, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: true);
    if (_isTrivialStyle(inner)) return null;
    if (ownerParams.isEmpty && inner.k) {
      final name = _hoistConst(kind, ctx, inner, renames: renames);
      if (name == null) return null;
      return Lit('styles.$name', k: true);
    }
    var type = returnType;
    if (kind == 'padding' && inner.render(false).contains('EdgeInsetsDirectional')) {
      type = 'EdgeInsetsGeometry';
    }
    if (kind == 'decoration' && !hasNull && _allBoxDecorations(val)) {
      type = 'BoxDecoration';
    }
    if (hasNull) type = '$type?';
    final name = _hoistFn(kind, ctx, inner, type, ownerParams: ownerParams, owners: owners, renames: renames);
    if (name == null) return null;
    final callArgs = ['context', ...ownerParams].join(', ');
    return Lit('styles.$name($callArgs)', k: false);
  }

  /// Collapses responsive `Pick` and light/dark `darkScheme`/`Sel(context.isDark)`
  /// branches whose arms construct the same style type (`TextStyle`, `InlineFont`,
  /// or `BoxDecoration`) and share common properties into a single constructor call
  /// with per-property responsive/themed expressions.
  X _collapseStyleBranch(X x) {
    final unwrapped = _unwrapTok(x);
    // 1. Light/dark theme branch: `darkScheme(light, dark)` or `Sel(context.isDark, dark, light)`.
    (X, X)? darkPair;
    if (unwrapped is Call && unwrapped.name == darkScheme && unwrapped.pos.length == 2) {
      darkPair = (unwrapped.pos[0], unwrapped.pos[1]);
    } else if (unwrapped is Sel &&
        unwrapped.renames.isEmpty &&
        ((unwrapped.flag is Param && (unwrapped.flag as Param).name == 'context.isDark') ||
            (unwrapped.flag is Lit && (unwrapped.flag as Lit).code == 'context.isDark'))) {
      darkPair = (unwrapped.off, unwrapped.on);
    }
    if (darkPair != null) {
      final l = _unwrapTok(_collapseStyleBranch(darkPair.$1));
      final d = _unwrapTok(_collapseStyleBranch(darkPair.$2));
      if (l is Call &&
          d is Call &&
          l.pos.isEmpty &&
          d.pos.isEmpty &&
          l.name == d.name &&
          (l.name == 'TextStyle' || l.name == 'InlineFont' || l.name == 'BoxDecoration')) {
        final ctor = l.name;
        final allKeys = <String>[...l.named.keys, for (final k in d.named.keys) if (!l.named.containsKey(k)) k];
        if (allKeys.isNotEmpty) {
          final common = <String, X>{};
          final varying = <String>[];
          var ok = true;
          for (final k in allKeys) {
            final lv = l.named[k];
            final dv = d.named[k];
            if (lv == null || dv == null) {
              if (ctor == 'InlineFont' || k == 'inherit') {
                ok = false;
                break;
              }
              varying.add(k);
            } else if (_emitter._same(lv, dv)) {
              common[k] = lv;
            } else {
              varying.add(k);
            }
          }
          if (ok && varying.isEmpty) return l;
          if (ok && (common.isNotEmpty || varying.length <= 2) && varying.length <= 3) {
            final mergedNamed = <String, X>{};
            for (final k in allKeys) {
              if (common.containsKey(k)) {
                mergedNamed[k] = common[k]!;
              } else {
                final lv = l.named[k];
                final dv = d.named[k];
                mergedNamed[k] = (lv != null && dv != null)
                    ? _emitter._dark(lv, dv)
                    : Call(darkScheme, pos: [lv ?? const Lit('null'), dv ?? const Lit('null')], ctorConst: false);
              }
            }
            return Call(ctor, named: mergedNamed, ctorConst: l.ctorConst);
          }
        }
      }
      return x;
    }

    // 2. Responsive `Pick` branch (collapsing inner dark branches first so width × theme
    //    styles collapse into a single `TextStyle`/`InlineFont`/`BoxDecoration`).
    if (unwrapped is! Pick || unwrapped.runs.length < 2) return x;
    final calls = <Call>[];
    String? ctor;
    for (final (_, runVal) in unwrapped.runs) {
      final v = _unwrapTok(_collapseStyleBranch(runVal));
      if (v is! Call || v.pos.isNotEmpty) return x;
      if (v.name != 'TextStyle' && v.name != 'InlineFont' && v.name != 'BoxDecoration') return x;
      if (ctor == null) {
        ctor = v.name;
      } else if (v.name != ctor) {
        return x;
      }
      calls.add(v);
    }
    if (ctor == null) return x;
    final allKeys = <String>[];
    for (final c in calls) {
      for (final k in c.named.keys) {
        if (!allKeys.contains(k)) allKeys.add(k);
      }
    }
    if (allKeys.isEmpty) return x;
    final common = <String, X>{};
    final varying = <String>[];
    for (final k in allKeys) {
      final allPresent = calls.every((c) => c.named.containsKey(k));
      if (!allPresent) {
        if (ctor == 'InlineFont' || k == 'inherit') return x;
        varying.add(k);
        continue;
      }
      final first = calls.first.named[k]!;
      if (calls.skip(1).every((c) => _emitter._same(c.named[k]!, first))) {
        common[k] = first;
      } else {
        varying.add(k);
      }
    }
    if (varying.isEmpty) return calls.first;
    if (common.isEmpty || varying.length > 3) return x;
    final mergedNamed = <String, X>{};
    for (final k in allKeys) {
      if (common.containsKey(k)) {
        mergedNamed[k] = common[k]!;
      } else {
        final propRuns = <(int, X)>[];
        for (var i = 0; i < unwrapped.runs.length; i++) {
          final bp = unwrapped.runs[i].$1;
          final propVal = calls[i].named[k] ?? const Lit('null');
          if (propRuns.isNotEmpty && _emitter._same(propRuns.last.$2, propVal)) continue;
          propRuns.add((bp, propVal));
        }
        mergedNamed[k] = propRuns.length == 1 ? propRuns.single.$2 : Pick(propRuns, unwrapped.tokens);
      }
    }
    return Call(ctor, named: mergedNamed, ctorConst: calls.first.ctorConst);
  }

  static const _fontFeaturePresets = <String, String>{
    'noLigatures': "[FontFeature('liga', 0), FontFeature('clig', 0), FontFeature('calt', 0)]",
    'tabularNoLigatures': "[FontFeature('tnum'), FontFeature('liga', 0), FontFeature('clig', 0), FontFeature('calt', 0)]",
    'tabularZeroNoLigatures':
        "[FontFeature('tnum'), FontFeature('liga', 0), FontFeature('clig', 0), FontFeature('calt', 0), FontFeature('zero', 0)]",
  };

  static String? _fontFeaturePresetOf(ListX l) {
    if (l is MapX || l is TypedListX || l.items.length < 3 || l.items.length > 5) return null;
    final parts = <String>[];
    for (final item in l.items) {
      if (item is! Call || item.name != 'FontFeature' || item.named.isNotEmpty) return null;
      if (item.pos.length == 1 && item.pos[0] is Lit) {
        parts.add((item.pos[0] as Lit).code);
      } else if (item.pos.length == 2 && item.pos[0] is Lit && item.pos[1] is Lit) {
        parts.add('${(item.pos[0] as Lit).code}:${(item.pos[1] as Lit).code}');
      } else {
        return null;
      }
    }
    final sorted = [...parts]..sort();
    return switch (sorted.join(',')) {
      "'calt':0,'clig':0,'liga':0" => 'noLigatures',
      "'calt':0,'clig':0,'liga':0,'tnum'" => 'tabularNoLigatures',
      "'calt':0,'clig':0,'liga':0,'tnum','zero':0" => 'tabularZeroNoLigatures',
      _ => null,
    };
  }

  /// Splits top-level comma-separated `key: value` named arguments inside [args].
  static List<(String key, String value)>? _splitNamedArgs(String args) {
    final out = <(String, String)>[];
    var paren = 0, bracket = 0, brace = 0;
    String? quote;
    var start = 0;
    bool flush(int end) {
      final chunk = args.substring(start, end).trim();
      start = end + 1;
      if (chunk.isEmpty) return true;
      // Find top-level colon separating key and value.
      var p = 0, b = 0, c = 0;
      String? q;
      var colon = -1;
      for (var j = 0; j < chunk.length; j++) {
        final ch = chunk[j];
        if (q != null) {
          if (ch == '\\' && j + 1 < chunk.length) {
            j++;
          } else if (ch == q) {
            q = null;
          }
          continue;
        }
        if (ch == "'" || ch == '"') {
          q = ch;
        } else if (ch == '(') {
          p++;
        } else if (ch == ')') {
          p--;
        } else if (ch == '[') {
          b++;
        } else if (ch == ']') {
          b--;
        } else if (ch == '{') {
          c++;
        } else if (ch == '}') {
          c--;
        } else if (ch == ':' && p == 0 && b == 0 && c == 0) {
          colon = j;
          break;
        }
      }
      if (colon <= 0) return false;
      final key = chunk.substring(0, colon).trim();
      final val = chunk.substring(colon + 1).trim();
      if (!RegExp(r'^[a-zA-Z_]\w*$').hasMatch(key) || val.isEmpty) return false;
      out.add((key, val));
      return true;
    }

    for (var i = 0; i < args.length; i++) {
      final ch = args[i];
      if (quote != null) {
        if (ch == '\\' && i + 1 < args.length) {
          i++;
        } else if (ch == quote) {
          quote = null;
        }
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(') {
        paren++;
      } else if (ch == ')') {
        paren--;
      } else if (ch == '[') {
        bracket++;
      } else if (ch == ']') {
        bracket--;
      } else if (ch == '{') {
        brace++;
      } else if (ch == '}') {
        brace--;
      } else if (ch == ',' && paren == 0 && bracket == 0 && brace == 0) {
        if (!flush(i)) return null;
      }
    }
    if (paren != 0 || bracket != 0 || brace != 0 || quote != null) return null;
    if (!flush(args.length)) return null;
    return out;
  }

  /// Strips `const ` keywords outside string literals so pure-const invariant
  /// expressions placed inside `const TextStyle(...)`/`const BoxDecoration(...)`
  /// never emit `unnecessary_const` lint warnings.
  static String _stripConstOutsideStrings(String src) {
    final out = StringBuffer();
    String? quote;
    var i = 0;
    while (i < src.length) {
      final ch = src[i];
      if (quote != null) {
        out.write(ch);
        if (ch == '\\' && i + 1 < src.length) {
          out.write(src[++i]);
        } else if (ch == quote) {
          quote = null;
        }
        i++;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
        out.write(ch);
        i++;
        continue;
      }
      if (ch == 'c' &&
          src.startsWith('const', i) &&
          (i == 0 || !RegExp(r'[A-Za-z0-9_.]').hasMatch(src[i - 1])) &&
          i + 5 < src.length &&
          src[i + 5] == ' ') {
        i += 6;
        while (i < src.length && src[i] == ' ') {
          i++;
        }
        continue;
      }
      out.write(ch);
      i++;
    }
    return out.toString();
  }

  static final _nonConstStyleValueRx = RegExp(
    r'\b(?:context|colors|AppColors|CssStates|width|height|size|owner|base64Decode|defaultTargetPlatform|kIsWeb)\b|\bmath\.|\?',
  );

  /// Factors shared invariant `TextStyle` / `BoxDecoration` base properties
  /// across `fnDecls` (and matching existing `constDecls`) into idiomatic
  /// `<base>.copyWith(...)` expressions. Base declarations only include
  /// strictly invariant non-color properties, so `.copyWith(...)` is 100%
  /// semantically identical even when a varying expression evaluates to `null`.
  static (List<String> baseDecls, List<String> fnDecls) _factorStyleCopyWith(
    List<String> constDecls,
    List<String> fnDecls,
    Set<String> taken,
  ) {
    if (fnDecls.isEmpty) return (const [], fnDecls);
    const varyingColorKeys = {'color', 'backgroundColor', 'decorationColor'};
    final fnHeadRx = RegExp(
      r'^(TextStyle|BoxDecoration|Decoration)\s+([A-Za-z_]\w*)\(BuildContext context\)\s*=>\s*(TextStyle|BoxDecoration)\(([\s\S]+)\);$',
    );
    final constHeadRx = RegExp(r'^const\s+([A-Za-z_]\w*)\s*=\s*(TextStyle|BoxDecoration)\(([\s\S]+)\);$');

    // Index pure existing `const TextStyle(...)` / `const BoxDecoration(...)` bases
    // that have no varying color keys so derived functions can reuse them directly.
    final existingBases = <String, String>{};
    for (final c in constDecls) {
      final m = constHeadRx.firstMatch(c.trim());
      if (m == null) continue;
      final name = m[1]!;
      final ctor = m[2]!;
      final args = _splitNamedArgs(m[3]!);
      if (args == null || args.length < 2) continue;
      if (args.any((a) => varyingColorKeys.contains(a.$1))) continue;
      final invCode = [for (final (k, v) in args) '$k: ${_stripConstOutsideStrings(v)}'].join(', ');
      if (invCode.length < 55) continue;
      existingBases.putIfAbsent('$ctor|$invCode', () => name);
    }

    final parsed =
        <
          int,
          ({
            String retType,
            String fnName,
            String ctor,
            String sig,
            String invCode,
            String varyCode,
          })
        >{};
    final groups = <String, List<int>>{};

    for (var i = 0; i < fnDecls.length; i++) {
      final m = fnHeadRx.firstMatch(fnDecls[i].trim());
      if (m == null) continue;
      final retType = m[1]!;
      final fnName = m[2]!;
      final ctor = m[3]!;
      final args = _splitNamedArgs(m[4]!);
      if (args == null || args.length < 3) continue;
      final inv = <(String, String)>[];
      final vary = <(String, String)>[];
      for (final (k, v) in args) {
        final isVarying = varyingColorKeys.contains(k) ||
            _nonConstStyleValueRx.hasMatch(v) ||
            (ctor == 'BoxDecoration' && (k == 'border' || k == 'boxShadow' || k == 'gradient') && v.contains('context'));
        if (isVarying) {
          vary.add((k, v));
        } else {
          inv.add((k, _stripConstOutsideStrings(v)));
        }
      }
      if (vary.isEmpty || inv.length < 2) continue;
      final invCode = [for (final (k, v) in inv) '$k: $v'].join(', ');
      if (invCode.length < 55) continue;
      final varyCode = [for (final (k, v) in vary) '$k: $v'].join(', ');
      final sig = '$ctor|$invCode';
      parsed[i] = (retType: retType, fnName: fnName, ctor: ctor, sig: sig, invCode: invCode, varyCode: varyCode);
      groups.putIfAbsent(sig, () => []).add(i);
    }

    if (groups.isEmpty) return (const [], fnDecls);

    final baseDecls = <String>[];
    final baseNameBySig = <String, String>{};
    final localTaken = {...taken};
    String claimPrivateBase(String seed) {
      var cand = '_${seed}Base';
      if (localTaken.add(cand)) return cand;
      for (var n = 2; ; n++) {
        cand = '_${seed}Base$n';
        if (localTaken.add(cand)) return cand;
      }
    }

    for (final MapEntry(key: sig, value: indices) in groups.entries) {
      if (existingBases[sig] case final existing?) {
        baseNameBySig[sig] = existing;
        continue;
      }
      if (indices.length < 2) continue;
      final first = parsed[indices.first]!;
      final baseName = claimPrivateBase(first.fnName);
      baseNameBySig[sig] = baseName;
      baseDecls.add('const $baseName = ${first.ctor}(${first.invCode});');
    }

    if (baseNameBySig.isEmpty) return (const [], fnDecls);
    final outFns = [
      for (var i = 0; i < fnDecls.length; i++)
        if (parsed[i] case final p? when baseNameBySig.containsKey(p.sig))
          '${p.retType} ${p.fnName}(BuildContext context) => ${baseNameBySig[p.sig]!}.copyWith(${p.varyCode});'
        else
          fnDecls[i],
    ];
    return (baseDecls, outFns);
  }

  /// Splits [markup] into alternating static chunks and quoted XML attribute
  /// values inside opening tags: `chunks[0] + vals[0] + ... + chunks[n] == markup`.
  static (List<String> chunks, List<String> vals) _splitSvgAttrSlots(String markup) {
    final chunks = <String>[];
    final vals = <String>[];
    final n = markup.length;
    var chunkStart = 0;
    var i = 0;
    while (i < n) {
      final lt = markup.indexOf('<', i);
      if (lt < 0) break;
      if (markup.startsWith('<!--', lt)) {
        final end = markup.indexOf('-->', lt + 4);
        if (end < 0) return ([markup], const []);
        i = end + 3;
        continue;
      }
      if (markup.startsWith('<![CDATA[', lt)) {
        final end = markup.indexOf(']]>', lt + 9);
        if (end < 0) return ([markup], const []);
        i = end + 3;
        continue;
      }
      if (lt + 1 >= n) return ([markup], const []);
      final c1 = markup.codeUnitAt(lt + 1);
      // Skip closing tags `</...>` and directives `<!...>`, `<?...>`.
      if (c1 == 0x2F || c1 == 0x21 || c1 == 0x3F) {
        final gt = markup.indexOf('>', lt + 2);
        if (gt < 0) return ([markup], const []);
        i = gt + 1;
        continue;
      }
      // Opening tag: advance past tag name.
      var p = lt + 1;
      while (p < n) {
        final cu = markup.codeUnitAt(p);
        if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0x3E || cu == 0x2F) break;
        p++;
      }
      while (p < n) {
        while (p < n) {
          final cu = markup.codeUnitAt(p);
          if (cu != 0x20 && cu != 0x09 && cu != 0x0A && cu != 0x0D) break;
          p++;
        }
        if (p >= n) return ([markup], const []);
        final cu = markup.codeUnitAt(p);
        if (cu == 0x3E) {
          p++;
          break;
        }
        if (cu == 0x2F && p + 1 < n && markup.codeUnitAt(p + 1) == 0x3E) {
          p += 2;
          break;
        }
        // Attribute name.
        final nameStart = p;
        while (p < n) {
          final ch = markup.codeUnitAt(p);
          if (ch == 0x3D || ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D || ch == 0x3E || ch == 0x2F) break;
          p++;
        }
        if (p == nameStart) return ([markup], const []);
        while (p < n && (markup.codeUnitAt(p) == 0x20 || markup.codeUnitAt(p) == 0x09 || markup.codeUnitAt(p) == 0x0A || markup.codeUnitAt(p) == 0x0D)) {
          p++;
        }
        if (p >= n || markup.codeUnitAt(p) != 0x3D) continue; // Boolean attr
        p++; // '='
        while (p < n && (markup.codeUnitAt(p) == 0x20 || markup.codeUnitAt(p) == 0x09 || markup.codeUnitAt(p) == 0x0A || markup.codeUnitAt(p) == 0x0D)) {
          p++;
        }
        if (p >= n) return ([markup], const []);
        final quote = markup.codeUnitAt(p);
        if (quote != 0x22 && quote != 0x27) return ([markup], const []);
        final valStart = p + 1;
        final valEnd = markup.indexOf(quote == 0x22 ? '"' : "'", valStart);
        if (valEnd < 0) return ([markup], const []);
        chunks.add(markup.substring(chunkStart, valStart));
        vals.add(markup.substring(valStart, valEnd));
        chunkStart = valEnd;
        p = valEnd + 1;
      }
      i = p;
    }
    chunks.add(markup.substring(chunkStart));
    return (chunks, vals);
  }

  static String _escapeDartSingleQuoted(String s) {
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      switch (ch) {
        case r'\':
          buf.write(r'\\');
        case "'":
          buf.write(r"\'");
        case r'$':
          buf.write(r'\$');
        case '\n':
          buf.write(r'\n');
        case '\r':
          buf.write(r'\r');
        case '\t':
          buf.write(r'\t');
        default:
          buf.write(ch);
      }
    }
    return buf.toString();
  }

  /// Factors groups of `>= 2` SVG constants sharing an identical XML tag and
  /// attribute skeleton into shared private `const _svgChunk*` pieces plus
  /// compile-time `const` interpolated string constants. Every exported SVG
  /// constant remains `const String` and evaluates byte-for-byte identically.
  static List<String> _factorSvgTemplates(List<(String name, String markup)> svgs, Set<String> taken) {
    if (svgs.length < 2) {
      return [for (final (name, markup) in svgs) 'const $name = ${_raw(markup)};'];
    }
    final parsed = [for (final (_, markup) in svgs) _splitSvgAttrSlots(markup)];
    final bySkeleton = <String, List<int>>{};
    for (var i = 0; i < svgs.length; i++) {
      final (chunks, vals) = parsed[i];
      if (vals.isEmpty) continue;
      final sk = chunks.join('\u0000');
      bySkeleton.putIfAbsent(sk, () => []).add(i);
    }

    final localTaken = <String>{...taken, for (final (name, _) in svgs) name};
    String claimChunk() {
      const base = '_svgChunk';
      if (localTaken.add(base)) return base;
      for (var n = 1;; n++) {
        final cand = '$base${_alphaSuffix(n)}';
        if (localTaken.add(cand)) return cand;
      }
    }

    final chunkDecls = <String>[];
    final chunkNameByText = <String, String>{};
    final exprByIndex = <int, String>{};

    for (final indices in bySkeleton.values) {
      if (indices.length < 2) continue;
      final (baseChunks, baseVals) = parsed[indices.first];
      final vary = <int>[];
      for (var s = 0; s < baseVals.length; s++) {
        final v0 = baseVals[s];
        if (indices.skip(1).any((idx) => parsed[idx].$2[s] != v0)) {
          vary.add(s);
        }
      }
      if (vary.isEmpty) continue;

      // Merge invariant attribute slots back into contiguous static pieces.
      final staticParts = <String>[];
      final sb = StringBuffer();
      var prevVary = 0;
      for (final slot in vary) {
        for (var k = prevVary; k < slot; k++) {
          sb
            ..write(baseChunks[k])
            ..write(baseVals[k]);
        }
        sb.write(baseChunks[slot]);
        staticParts.add(sb.toString());
        sb.clear();
        prevVary = slot + 1;
      }
      for (var k = prevVary; k < baseVals.length; k++) {
        sb
          ..write(baseChunks[k])
          ..write(baseVals[k]);
      }
      sb.write(baseChunks.last);
      staticParts.add(sb.toString());

      // Trial-assign chunk names only for static pieces >= 24 chars to check net savings.
      final pendingNames = <String, String>{};
      final trialTaken = <String>{...localTaken};
      String trialClaim() {
        const base = '_svgChunk';
        if (trialTaken.add(base)) return base;
        for (var n = 1;; n++) {
          final cand = '$base${_alphaSuffix(n)}';
          if (trialTaken.add(cand)) return cand;
        }
      }

      var sharedCount = 0;
      var newChunkDeclChars = 0;
      final partRefs = <String?>[];
      for (final part in staticParts) {
        if (part.length < 24) {
          partRefs.add(null);
          continue;
        }
        sharedCount++;
        final existing = chunkNameByText[part] ?? pendingNames[part];
        if (existing != null) {
          partRefs.add(existing);
        } else {
          final nm = trialClaim();
          pendingNames[part] = nm;
          partRefs.add(nm);
          newChunkDeclChars += 'const $nm = ${_raw(part)};\n'.length;
        }
      }
      if (sharedCount == 0) continue;

      String buildExpr(int svgIndex) {
        final vals = parsed[svgIndex].$2;
        // Build alternating segments of (isChunkRef, text).
        final segs = <(bool, String)>[];
        void pushLit(String raw) {
          if (raw.isEmpty) return;
          final esc = _escapeDartSingleQuoted(raw);
          if (segs.isNotEmpty && !segs.last.$1) {
            segs[segs.length - 1] = (false, '${segs.last.$2}$esc');
          } else {
            segs.add((false, esc));
          }
        }

        for (var p = 0; p < staticParts.length; p++) {
          final ref = partRefs[p];
          if (ref != null) {
            segs.add((true, ref));
          } else {
            pushLit(staticParts[p]);
          }
          if (p < vary.length) pushLit(vals[vary[p]]);
        }
        final out = StringBuffer("'");
        for (var i = 0; i < segs.length; i++) {
          final (isRef, text) = segs[i];
          if (!isRef) {
            out.write(text);
          } else {
            final nextLit = (i + 1 < segs.length && !segs[i + 1].$1) ? segs[i + 1].$2 : '';
            final needsBraces = nextLit.isNotEmpty && RegExp(r'^[A-Za-z0-9_]').hasMatch(nextLit);
            out.write(needsBraces ? '\${$text}' : '\$$text');
          }
        }
        out.write("'");
        return out.toString();
      }

      var beforeChars = 0;
      var afterChars = newChunkDeclChars;
      final candidateExprs = <int, String>{};
      for (final idx in indices) {
        final (name, markup) = svgs[idx];
        beforeChars += 'const $name = ${_raw(markup)};\n'.length;
        final expr = buildExpr(idx);
        candidateExprs[idx] = expr;
        afterChars += 'const $name = $expr;\n'.length;
      }
      if (beforeChars - afterChars < 240) continue;

      // Commit claimed chunk names in deterministic order.
      final committedMap = <String, String>{};
      for (final MapEntry(key: partText, value: trialName) in pendingNames.entries) {
        final realName = claimChunk();
        chunkNameByText[partText] = realName;
        committedMap[trialName] = realName;
        chunkDecls.add('const $realName = ${_raw(partText)};');
      }
      // Trial names match real names identically because trialClaim mirrors claimChunk.
      assert(committedMap.entries.every((e) => e.key == e.value));
      exprByIndex.addAll(candidateExprs);
    }

    return [
      ...chunkDecls,
      for (var i = 0; i < svgs.length; i++)
        'const ${svgs[i].$1} = ${exprByIndex[i] ?? _raw(svgs[i].$2)};',
    ];
  }

  /// Renders `<screen>_styles.dart`, or null if nothing was hoisted into it.
  String? renderFile({SrcPaths paths = const SrcPaths(PackageLayout.flat), String? fromFile}) {
    if (isEmpty) return null;
    final screenVarDecls = _emitter.screenVars.declarations();
    final (baseDecls, factoredFns) = _factorStyleCopyWith(_constDecls, _fnDecls, _taken);
    final bodyParts = <String>[
      for (final d in screenVarDecls) d,
      for (final MapEntry(key: presetKey, value: name) in _featurePresetNames.entries)
        'const $name = ${_fontFeaturePresets[presetKey]!};',
      for (final d in _constDecls) d,
      for (final d in baseDecls) d,
      for (final d in _finalDecls) d,
      for (final d in factoredFns) d,
      ..._factorSvgTemplates(
        [
          for (final e in _emitter._svgs.entries)
            if (_usedSvgs.contains(e.value)) (_svgAliases[e.value]!, e.key),
        ],
        _taken,
      ),
      for (final e in _emitter._images.entries) "final ${_imgAliases[e.value]!} = base64Decode('${e.key}');",
      for (final t in _emitter._timingNames.entries) 'const ${_timingAliases[t.value]!} = ${t.key};',
      if (_emitter._motion.isNotEmpty) ...[
        "/// Each element's transitions, going to a state (and coming back, where that differs).",
        'const motion = <String, Map<String, Timing>>{',
        for (final e in _emitter._motion.entries)
          "  ${str(_emitter._so(e.key))}: {${[for (final m in e.value.entries) "${str(Emitter._motionKey(_emitter._so(e.key), _emitter._sk(m.key)))}: ${_rewriteTimingRef(_emitter._bandTiming(m.value))}"].join(', ')}},",
        '};',
      ],
      if (_emitter._anims.isNotEmpty) ...[
        '/// The CSS @keyframes animations, by element.',
        'const animations = <String, CssAnimation>{',
        for (final e in _emitter._anims.entries) '  ${str(_emitter._sk(e.key))}: ${e.value},',
        '};',
      ],
    ];
    final joined = bodyParts.join('\n');
    final usesBase64 = _emitter._images.isNotEmpty;
    final usesMath = joined.contains('math.min<double>(') || joined.contains('math.max<double>(');
    final usesUi = joined.contains('ImageFilter.');
    final stripped = stripDartStringsAndComments(joined);
    final words = RegExp(r'[A-Z]\w*').allMatches(stripped).map((m) => m[0]).toSet();
    final usesCssBox = usesCssBoxCode(joined);
    final usesStates =
        _emitter._motion.isNotEmpty ||
        _emitter._anims.isNotEmpty ||
        _emitter._timingNames.isNotEmpty ||
        Emitter._statesUse.hasMatch(joined) ||
        joined.contains('CssState(') ||
        joined.contains('focusVisible') ||
        joined.contains('focusWithin');
    final usesDark = joined.contains('context.isDark');
    final usesViewport = RegExp(r'\bcontext\.[wh]\b').hasMatch(joined);
    final usesBp = RegExp(r'\.bp(?:<[^>]+>)?\(').hasMatch(joined);
    final usesPictures = joined.contains('pictures(');
    final usesAppVars = RegExp(r'\b(?:AppTokens|AppColors)\.').hasMatch(stripped);
    final nonVarStripped = stripDartStringsAndComments(bodyParts.skip(screenVarDecls.length).join('\n'));
    final usesTokens =
        usedTokens.any((t) => RegExp('(?<![.\\w])${RegExp.escape(t)}\\b(?!\\s*:)').hasMatch(nonVarStripped)) ||
        usesDark ||
        usesViewport ||
        usesBp ||
        usesPictures ||
        usesAppVars;
    final importedSharedInBody = _usedSharedStyles.any((name) => RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(joined));
    final usesWidgets =
        usesStates ||
        usesDark ||
        usesPictures ||
        usesAppVars ||
        _emitter.screenVars.hasUsed ||
        words.any(_widgetTypeNames.contains);
    final sortedShared = [..._usedSharedStyles]..sort();
    final selfPath = fromFile ?? _emitter.stylesFileName;
    final statesUri = SrcPaths.relativeUri(selfPath, paths.cssStates);
    final sharedUri = SrcPaths.relativeUri(selfPath, paths.sharedStyles);
    final tokensUri = SrcPaths.relativeUri(selfPath, paths.tokens);
    final foundationSymbols = <String>[
      if (RegExp(r'(?<![.\w])TargetPlatform\.').hasMatch(stripped)) 'TargetPlatform',
      if (RegExp(r'(?<![.\w])defaultTargetPlatform\b').hasMatch(stripped)) 'defaultTargetPlatform',
      if (RegExp(r'(?<![.\w])kIsWeb\b').hasMatch(stripped)) 'kIsWeb',
    ];
    final relImports = <String>[
      if (usesStates) "import '$statesUri';",
      if (importedSharedInBody) "import '$sharedUri';",
      if (usesTokens) "import '$tokensUri';",
    ]..sort();

    return [
      '// Generated by h2f: visual styles, motion and assets for ${_emitter.page.id}.',
      if (usesBase64) "import 'dart:convert' show base64Decode;",
      if (usesMath) "import 'dart:math' as math;",
      if (usesUi) "import 'dart:ui' show ImageFilter;",
      if (usesBase64 || usesMath || usesUi) '',
      if (usesCssBox) "import 'package:css_box/css_box.dart';",
      if (foundationSymbols.isNotEmpty)
        "import 'package:flutter/foundation.dart' show ${foundationSymbols.join(', ')};",
      if (usesWidgets) "import 'package:flutter/widgets.dart';",
      if (relImports.isNotEmpty) '',
      ...relImports,
      if (sortedShared.isNotEmpty) ...[
        '',
        "export '$sharedUri' show ${sortedShared.join(', ')};",
      ],
      '',
      for (final d in bodyParts) ...[d, ''],
    ].join('\n');
  }

  static const _widgetTypeNames = {
    'Alignment',
    'AlignmentDirectional',
    'AssetImage',
    'BlendMode',
    'Border',
    'BorderRadius',
    'BorderSide',
    'BorderStyle',
    'BoxDecoration',
    'BoxFit',
    'BoxShadow',
    'BoxShape',
    'BuildContext',
    'Color',
    'ColorFilter',
    'Container',
    'Cubic',
    'Curve',
    'Curves',
    'Decoration',
    'DecorationImage',
    'EdgeInsets',
    'EdgeInsetsDirectional',
    'EdgeInsetsGeometry',
    'FilterQuality',
    'FontFeature',
    'FontStyle',
    'FontVariation',
    'FontWeight',
    'Gradient',
    'GradientRotation',
    'ImageRepeat',
    'LinearGradient',
    'MediaQuery',
    'MemoryImage',
    'NetworkImage',
    'Offset',
    'RadialGradient',
    'Radius',
    'Rect',
    'Shadow',
    'Size',
    'StrutStyle',
    'SweepGradient',
    'TextDecoration',
    'TextDecorationStyle',
    'TextLeadingDistribution',
    'TextStyle',
    'TileMode',
    'WidgetState',
  };

  String _rewriteTimingRef(String expr, {String prefix = ''}) {
    var out = expr;
    for (final e in _timingAliases.entries) {
      out = out.replaceAll(RegExp('\\b${RegExp.escape(e.key)}\\b'), '$prefix${e.value}');
    }
    return out;
  }

  static const _reservedStyleNames = {
    'abstract', 'as', 'assert', 'async', 'await', 'base', 'break', 'case', 'catch', 'class', 'const', 'continue',
    'covariant', 'default', 'deferred', 'do', 'dynamic', 'else', 'enum', 'export', 'extends', 'extension', 'external',
    'factory', 'false', 'final', 'finally', 'for', 'Function', 'get', 'hide', 'if', 'implements', 'import', 'in',
    'interface', 'is', 'late', 'library', 'mixin', 'new', 'null', 'of', 'on', 'operator', 'part', 'required',
    'rethrow', 'return', 'sealed', 'set', 'show', 'static', 'super', 'switch', 'sync', 'this', 'throw', 'true',
    'try', 'type', 'typedef', 'var', 'void', 'when', 'while', 'with', 'yield',
    // Exported names in this file & imported libraries:
    'motion', 'animations', 'styles', 'pictures', 'pictureFiles', 'screens', 'math', 'base64Decode',
    'context', 'width', 'size',
    'String', 'int', 'double', 'bool', 'num', 'Object', 'List', 'Map', 'Set',
    'BuildContext', 'MediaQuery', 'WidgetState', 'CssState', 'Timing', 'Steps', 'CssAnimation',
    'focusVisible', 'focusWithin', 'BoxDecoration', 'Decoration', 'TextStyle', 'Color', 'EdgeInsets',
    'EdgeInsetsDirectional', 'EdgeInsetsGeometry', 'TargetPlatform', 'defaultTargetPlatform', 'kIsWeb',
    'FaceMetrics', 'InlineFont', 'ColorFilter', 'GradientBand', 'InnerShadow',
  };
}
