part of 'emitter.dart';

/// Cross-page shared stylesheet (`shared_styles.dart`), collecting identical
/// closed style constants and inline SVGs used across `>= 2` pages when
/// `emitPages` lowers multiple pages with `splitStyles: true`.
class SharedStyleSheet {
  SharedStyleSheet(Tokens tokens, {this.useCssBoxRuntime = true}) {
    _taken
      ..addAll(_StyleSheet._reservedStyleNames)
      ..addAll(tokens.declaredNames)
      ..addAll(tokens.colorRoles.values)
      ..add('AppTokens')
      ..add('AppColors');
  }

  final bool useCssBoxRuntime;
  bool frozen = false;
  final Set<String> _taken = {};

  /// Returns whether Dart expression [expr] contains a free value reference to
  /// identifier [name] (ignoring string literals, `.name` member accesses, and
  /// parenthesized named-argument / record-field labels).
  static bool exprRefsIdentifier(String expr, String name) => _StyleSheet.exprRefsIdentifier(expr, name);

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
  final Set<String> finalizedConstNames = {};

  /// Strips enclosing expression-level `const ` modifiers (and converts local
  /// `const x = ...;` declarations to `final x = ...;`) around any reference
  /// to `[qualifierPrefix]<id>` where `<id>` is in [refs].
  static String stripConstAroundRefs(
    String code,
    Set<String> refs, {
    String qualifierPrefix = 'styles.',
  }) => _StyleSheet.stripConstAroundRefs(code, refs, qualifierPrefix: qualifierPrefix);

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
  String? renderFile({
    SrcPaths paths = const SrcPaths(PackageLayout.flat),
    Set<String> constRequired = const {},
  }) {
    finalizedConstNames.clear();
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
    final promotedConstNames = _promotedConsts.values.toSet();
    final constRhsProbes = <String>[
      for (final d in rawConsts)
        if (d.indexOf('=') case final eq when eq >= 0) 'const _ = ${d.substring(eq + 1)}',
    ];
    final internalConstRequired = _StyleSheet._findConstReferencedIds(
      [...constRhsProbes, ...baseDecls, ...factoredFns],
      promotedConstNames,
    );
    for (final fn in factoredFns) {
      for (final m in RegExp(r'\b([A-Za-z_]\w*)\.copyWith\(').allMatches(stripDartStringsAndComments(fn))) {
        if (promotedConstNames.contains(m[1]!)) internalConstRequired.add(m[1]!);
      }
    }
    final factoredConsts = _StyleSheet._factorConstDeclsCopyWith(
      rawConsts,
      {
        ..._taken,
        for (final d in baseDecls)
          for (final m in _StyleSheet._wordIdentRx.allMatches(stripDartStringsAndComments(d))) m[1]!,
      },
      constRequired: {...constRequired, ...internalConstRequired},
    );
    finalizedConstNames.addAll(factoredConsts.finalizedNames);
    final hoisted = _StyleSheet._hoistStyleLiterals(
      [
        factoredConsts.constDecls,
        baseDecls,
        factoredConsts.extraBases,
        factoredConsts.derivedFinals,
        factoredFns,
      ],
      _taken,
    );
    final hConsts = hoisted.groups[0];
    final hBases = hoisted.groups[1];
    final hExtraBases = hoisted.groups[2];
    final hDerivedFinals = hoisted.groups[3];
    final hFns = hoisted.groups[4];

    final bodyParts = <String>[
      ...hoisted.decls,
      for (final MapEntry(key: presetKey, value: name) in _promotedFeaturePresets.entries)
        'const $name = ${_StyleSheet._fontFeaturePresets[presetKey]!};',
      ...hExtraBases,
      ...hConsts,
      ...hBases,
      ...hDerivedFinals,
      ...hFns,
      ..._StyleSheet._factorSvgTemplates(
        [for (final MapEntry(key: rawSvg, value: name) in _promotedSvgs.entries) (name, rawSvg)],
        _taken,
        constRequired: _promotedSvgs.values.toSet(),
      ),
    ];
    final joined = bodyParts.join('\n');
    final stripped = stripDartStringsAndComments(joined);
    final usesMath = RegExp(r'(?<![.\w])math\.').hasMatch(stripped);
    final usesUi = RegExp(r'(?<![.\w])ImageFilter\b').hasMatch(stripped);
    final words = RegExp(r'[A-Z]\w*').allMatches(stripped).map((m) => m[0]).toSet();
    final usesStates = readsCssStates(stripped, library: true);
    final usesDark = stripped.contains('context.isDark');
    final usesViewport = RegExp(r'\bcontext\.[wh]\b').hasMatch(stripped);
    final usesBp = RegExp(r'\.bp(?:<[^>]+>)?\(').hasMatch(stripped);
    final usesRuntime =
        useCssBoxRuntime && (usesDark || usesViewport || usesBp || usesCssBoxRuntime(stripped, stripped: true));
    final cssBoxImports = <String>[
      ...cssBoxImportsFor(stripped),
      if (usesRuntime) "import 'package:css_box/runtime.dart';",
      if (useCssBoxRuntime && usesStates) "import 'package:css_box/states.dart';",
    ];
    final usesPictures = RegExp(r'(?<![.\w])pictures\s*\(').hasMatch(stripped);
    final usesTokens =
        usedTokens.any((t) => RegExp('(?<![.\\w])${RegExp.escape(t)}\\b(?!\\s*:)').hasMatch(stripped)) ||
        (!useCssBoxRuntime && (usesDark || usesViewport || usesBp)) ||
        RegExp(r'\b(?:AppTokens|AppColors)\.').hasMatch(stripped) ||
        usesPictures;
    final usesWidgets =
        usesStates ||
        usesDark ||
        usesViewport ||
        usesBp ||
        usesPictures ||
        words.any(_StyleSheet._widgetTypeNames.contains);

    final foundationSymbols = <String>[
      if (RegExp(r'(?<![.\w])TargetPlatform\.').hasMatch(stripped)) 'TargetPlatform',
      if (RegExp(r'(?<![.\w])defaultTargetPlatform\b').hasMatch(stripped)) 'defaultTargetPlatform',
      if (RegExp(r'(?<![.\w])kIsWeb\b').hasMatch(stripped)) 'kIsWeb',
    ];
    final relImports = <String>[
      if (!useCssBoxRuntime && usesStates) "import '${SrcPaths.relativeUri(paths.sharedStyles, paths.cssStates)}';",
      if (usesTokens) "import '${SrcPaths.relativeUri(paths.sharedStyles, paths.tokens)}';",
    ]..sort();

    return [
      '// Generated by h2f: visual styles and assets shared across screens.',
      if (usesMath) "import 'dart:math' as math;",
      if (usesUi) "import 'dart:ui' show ImageFilter;",
      if (usesMath || usesUi) '',
      ...cssBoxImports,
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
    if (!sharedOnly && !_emitter.screenVars.isAppShared && _emitter.screenVars.emitInStyles) {
      _emitter.screenVars.bindStylesNamespace(_taken);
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
  final Map<String, int> _constStyleCounts = {};
  final Map<String, int> _fnStyleCounts = {};
  final Map<String, String> _imgAliases = {};

  static bool _isShortInlineConst(X val, String rendered) =>
      val is Call &&
      (val.name == 'TextStyle' || val.name == 'BoxDecoration') &&
      val.pos.isEmpty &&
      val.named.length <= 3 &&
      rendered.length <= 120 &&
      !val.named.containsKey('boxShadow') &&
      !val.named.containsKey('gradient') &&
      !val.named.containsKey('image') &&
      !val.named.containsKey('fontFeatures');

  static final _nonInlineArrowStyleRx = RegExp(
    r'context\.(?:state|stateOf|isOn|keyframes|isDark)\b|CssStates\.|Colors\.of\(|AppColors\.of\(|pictures\(',
  );

  /// Identifies closed constant `EdgeInsets` and `BorderRadius` expressions
  /// repeated >= 3 times across [root] and [defs] so only genuinely recurring
  /// spacing/radius values are consolidated into `<screen>_styles.dart`, and
  /// pre-counts constant/arrow `TextStyle` & `BoxDecoration` occurrences so
  /// single-use short styles can remain cleanly inline.
  void prepareRepeatedPrimitives(X root, List<_Def> defs) {
    final counts = <String, int>{};
    final prevTokens = Set<String>.from(_emitter.tokens.used);
    final prevInStyles = ScreenVars.inStylesFile;
    final sv = _emitter.screenVars;
    final prevSvConst = Set<String>.from(sv.usedConst);
    final prevSvThemed = Set<String>.from(sv.usedThemed);
    final prevSvShared = Set<String>.from(sv.usedSharedClasses);
    final prevSharedConst = sv.shared == null ? null : Set<String>.from(sv.shared!.usedConst);
    final prevSharedThemed = sv.shared == null ? null : Set<String>.from(sv.shared!.usedThemed);
    final prevMinW = Pick.activeMinWidth, prevMaxW = Pick.activeMaxWidth;
    ScreenVars.inStylesFile = true;
    Pick.activeMinWidth = null;
    Pick.activeMaxWidth = null;

    void considerPrimitive(X val, String kind, Map<X, X>? subst, Map<String, String>? owners) {
      if (subst != null && subst.containsKey(val)) return;
      final unwrapped = _unwrapTok(val);
      if (!unwrapped.k) return;
      if (kind == 'padding' && (unwrapped is! Call || !unwrapped.name.startsWith('EdgeInsets.'))) return;
      if (kind == 'radius' && (unwrapped is! Call || !unwrapped.name.startsWith('BorderRadius.'))) return;
      if (kind == 'border' &&
          (unwrapped is! Call || (unwrapped.name != 'Border' && !unwrapped.name.startsWith('Border.')))) {
        return;
      }
      if (kind == 'shadow' &&
          (unwrapped is! ListX ||
              unwrapped is MapX ||
              unwrapped.items.isEmpty ||
              !unwrapped.items.every((i) => i is Call && i.name == 'BoxShadow'))) {
        return;
      }
      if (!_isClosed(val, subst, owners)) return;
      final code = unwrapped.render(true);
      if (code.length < 22) return;
      counts[code] = (counts[code] ?? 0) + 1;
    }

    void considerStyle(X rawVal, Map<X, X>? subst, Map<String, String>? owners) {
      if (_emitter.options.referenceOnly || sharedOnly) return;
      if (subst != null && subst.containsKey(rawVal)) return;
      final val = _unwrapTok(rawVal);
      if (_isTrivialStyle(val)) return;
      if (!_isClosed(rawVal, subst, owners)) {
        if (val is Sel) {
          considerStyle(val.on, subst, owners);
          considerStyle(val.off, subst, owners);
        } else if (val is Pick) {
          for (final (_, v) in val.runs) {
            considerStyle(v, subst, owners);
          }
        }
        return;
      }
      if (val.k) {
        if (val is Call && (val.name == 'TextStyle' || val.name == 'BoxDecoration')) {
          final code = val.render(true);
          _constStyleCounts[code] = (_constStyleCounts[code] ?? 0) + 1;
        }
        return;
      }
      final collapsed = _collapseStyleBranch(val);
      if (collapsed is Call && (collapsed.name == 'TextStyle' || collapsed.name == 'BoxDecoration')) {
        if (collapsed.k) {
          final code = collapsed.render(true);
          _constStyleCounts[code] = (_constStyleCounts[code] ?? 0) + 1;
        } else {
          final raw = collapsed.render(false);
          final (locals, body) = readSizeOnce(raw);
          if (locals.isEmpty) {
            _fnStyleCounts[body] = (_fnStyleCounts[body] ?? 0) + 1;
          }
        }
      } else if (collapsed is Sel) {
        considerStyle(collapsed.on, subst, owners);
        considerStyle(collapsed.off, subst, owners);
      } else if (collapsed is Call && collapsed.name == darkScheme && collapsed.pos.length == 2) {
        considerStyle(collapsed.pos[0], subst, owners);
        considerStyle(collapsed.pos[1], subst, owners);
      }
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
            if (slot != null &&
                (slot.$1 == 'padding' || slot.$1 == 'radius' || slot.$1 == 'border' || slot.$1 == 'shadow')) {
              considerPrimitive(e.value, slot.$1, subst, owners);
            } else if (slot != null && (slot.$1 == 'textStyle' || slot.$1 == 'decoration')) {
              considerStyle(e.value, subst, owners);
              scan(e.value, subst, owners, seen);
            } else {
              final inferred = _inferredValueSlot(e.value);
              if (inferred != null && (inferred.$1 == 'textStyle' || inferred.$1 == 'decoration')) {
                considerStyle(e.value, subst, owners);
              }
              scan(e.value, subst, owners, seen);
            }
          }
        case ListX l:
          for (final i in l.items) {
            final inferred = _inferredValueSlot(i);
            if (inferred != null && (inferred.$1 == 'textStyle' || inferred.$1 == 'decoration')) {
              considerStyle(i, subst, owners);
            }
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
            final inferred = _inferredValueSlot(v);
            if (inferred != null && (inferred.$1 == 'textStyle' || inferred.$1 == 'decoration')) {
              considerStyle(v, subst, owners);
            }
            scan(v, subst, owners, seen);
          }
        case Lit _ || Param _ || Tap _ || Tok _:
      }
    }

    try {
      scan(root, null, null, Set<X>.identity());
      final tb = _emitter._textBase;
      if (tb != null) {
        final baseStyle = _emitter._textBaseDark != null ? _emitter._dark(tb, _emitter._textBaseDark!) : tb;
        considerStyle(baseStyle, null, null);
      }
      for (final d in defs) {
        scan(d.body, d.subst, d.owners, Set<X>.identity());
      }
      for (final ad in _emitter._animWidgetDefs) {
        scan(ad.builderBody, null, null, Set<X>.identity());
      }
      for (final (_, rec) in _emitter._toneDecls) {
        scan(rec, null, null, Set<X>.identity());
      }
      for (final d in _emitter._dataDecls) {
        for (final item in d.items) {
          scan(item, null, null, Set<X>.identity());
        }
      }
    } finally {
      ScreenVars.inStylesFile = prevInStyles;
      Pick.activeMinWidth = prevMinW;
      Pick.activeMaxWidth = prevMaxW;
      _emitter.tokens.used
        ..clear()
        ..addAll(prevTokens);
      sv.usedConst
        ..clear()
        ..addAll(prevSvConst);
      sv.usedThemed
        ..clear()
        ..addAll(prevSvThemed);
      sv.usedSharedClasses
        ..clear()
        ..addAll(prevSvShared);
      if (sv.shared != null && prevSharedConst != null && prevSharedThemed != null) {
        sv.shared!.usedConst
          ..clear()
          ..addAll(prevSharedConst);
        sv.shared!.usedThemed
          ..clear()
          ..addAll(prevSharedThemed);
      }
    }
    for (final e in counts.entries) {
      if (e.value >= 3 &&
          (e.key.contains(',') ||
              e.key.contains('BorderRadius') ||
              e.key.contains('Border') ||
              e.key.contains('BoxShadow') ||
              e.value >= 5)) {
        _repeatedPrimitives.add(e.key);
      }
    }
  }
  final Map<String, String> _timingAliases = {};
  final Map<String, String> _featurePresetNames = {};

  /// Extracted style functions whose body reads `CssStates`
  /// (`context.state`, `context.stateOf`, `context.isOn`, `context.keyframes`).
  final Set<String> stateReadingFns = {};

  /// The type each hoisted style is declared with, by its name; none for one that
  /// starts with no constructor.
  Map<String, String> get declaredTypes => {
    for (final decl in [..._constDecls, ..._finalDecls])
      if (_valueDeclRx.firstMatch(decl) case final m?) m[1]!: m[2]!,
    for (final decl in _fnDecls)
      if (_fnDeclRx.firstMatch(decl) case final m?) m[2]!: m[1]!,
  };
  static final _valueDeclRx = RegExp(r'^(?:const|final) (\w+) = (?:const )?([A-Z]\w*)[.(]');
  static final _fnDeclRx = RegExp(r'^([A-Z]\w*)\??\s+(\w+)\(BuildContext ');

  /// Extracted style functions whose return type is nullable (e.g. `TextStyle?`).
  final Set<String> nullableFnNames = {};

  /// Token names referenced inside `<screen>_styles.dart`.
  final manifestStyles = <String, (String, X)>{};
  final Set<String> usedTokens = {};
  Set<String> get finalizedConstNames => _finalizedConstNames;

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
        RegExp(r'\b_[a-zA-Z0-9]+\.value\b').hasMatch(code) ||
        _screenStateRx.hasMatch(code);

    // The variables of the loops around: `stripped` of strings, where a word is
    // just a word.
    bool readsLoop(String code) =>
        _loopBinderRx != null && _loopBinderRx.hasMatch(stripDartStringsAndComments(code));

    bool isClosedCondTest(String test) {
      if (usesScreenPrivateState(test)) return false;
      for (final m in RegExp(r'\b([A-Za-z_]\w*)\b').allMatches(test)) {
        final id = m[1]!;
        if (!const {'context', 'isDark', 'w', 'h', 'true', 'false', 'MediaQuery', 'sizeOf', 'width', 'height', 'abs'}.contains(id)) {
          return false;
        }
      }
      return true;
    }

    bool walk(X n, Map<String, String>? activeRenames) {
      if (subst != null && subst.containsKey(n)) return false;
      return switch (n) {
        Param _ || Tap _ || Ref _ || ForX _ => false,
        Lit l =>
          !l.hostExpr &&
              (l.stringValue != null || (!usesScreenPrivateState(l.code) && !readsLoop(l.code))) &&
              collectCode(l.code, activeRenames),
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
        Call c =>
          !c.hostCall &&
              c.pos.every((e) => walk(e, activeRenames)) &&
              c.named.values.every((e) => walk(e, activeRenames)),
        MapX m =>
          m.keys.every((k) => collectCode(str(k), activeRenames)) && m.items.every((e) => walk(e, activeRenames)),
        ListX l => l.items.every((e) => walk(e, activeRenames)),
        Named nm => walk(nm.inner, activeRenames),
        Fn f => walk(f.body, activeRenames),
        Then t =>
          !usesScreenPrivateState(t.suffix) &&
              !readsLoop(t.suffix) &&
              collectCode(t.suffix, activeRenames) &&
              walk(t.target, activeRenames),
        Pick p => p.runs.every((r) => walk(r.$2, activeRenames)),
        Cond c => isClosedCondTest(c.test) && collectCode(c.test, activeRenames) && walk(c.item, activeRenames),
        RecordX r => r.fields.every((f) => walk(f.$2, activeRenames)),
      };
    }

    return walk(x, renames) ? used : null;
  }

  /// What only a widget's own `State` has: the fields of a lowered state, and
  /// `widget`.
  static final _screenStateRx = RegExp(r'(?<![.\w])(?:_(?:selected|open|checked|expanded|toggled)(?![a-z])\w*|widget\.)');

  /// Every loop variable of the screen, as a word of code.
  late final RegExp? _loopBinderRx = () {
    final names = <String>{};
    final seen = Set<X>.identity();
    void scan(X x) {
      if (!seen.add(x)) return;
      if (x is ForX) names.addAll([x.binder, ?x.indexBinder, if (x.count != null) 'i']);
      x.visitChildren(scan);
    }

    if (_emitter._tree case final tree?) scan(tree);
    for (final d in _emitter._defs) {
      scan(d.body);
    }
    names.remove('');
    return names.isEmpty ? null : RegExp('(?<![.\\w])(?:${names.map(RegExp.escape).join('|')})\\b(?!\\s*:)');
  }();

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
      case 'border':
        return _joinCamel(ctx, 'border');
      case 'shadow':
        return _joinCamel(ctx, 'shadow');
      case 'svg':
        return _joinCamel(ctx, 'svg');
      default:
        return _joinCamel(ctx, 'style');
    }
  }

  /// Whether [expr] contains a free value reference to [name], parsed via
  /// `package:analyzer` (`dartExprRefsIdentifier`) so comments, triple-quoted /
  /// raw strings, interpolations, map keys, ternary arms, named-argument
  /// labels, and record field labels are all classified accurately.
  static bool exprRefsIdentifier(String expr, String name) => dartExprRefsIdentifier(expr, name);

  static bool _exprRefsIdentifier(String expr, String name) => exprRefsIdentifier(expr, name);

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
    for (final flat in _emitter.screenVars.flatConstNames) {
      if (_exprRefsIdentifier(expr, flat)) return false;
    }
    for (final local in [
      ..._constByCode.values,
      ..._timingAliases.values,
      for (final e in _svgAliases.entries)
        if (!_sharedSvgLocalKeys.contains(e.key)) e.value,
      ..._imgAliases.values,
    ]) {
      if (_exprRefsIdentifier(expr, local)) return false;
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
    bool skipSingleUseShort = false,
    bool skipSingleUseInside = false,
  }) {
    final prevUsed = Set<String>.from(_emitter.tokens.used);
    final prevOwners = X.owners;
    final prevRenames = X.renames;
    final sv = _emitter.screenVars;
    final prevSvConst = Set<String>.from(sv.usedConst);
    final prevSvThemed = Set<String>.from(sv.usedThemed);
    final prevSvShared = Set<String>.from(sv.usedSharedClasses);
    final prevSharedConst = sv.shared == null ? null : Set<String>.from(sv.shared!.usedConst);
    final prevSharedThemed = sv.shared == null ? null : Set<String>.from(sv.shared!.usedThemed);
    _emitter.tokens.used.clear();
    X.owners = null;
    X.renames = renames;
    final prevInStyles = ScreenVars.inStylesFile;
    final prevLocalRefs = ScreenVars.localRefCounter;
    ScreenVars.inStylesFile = true;
    final rendered = val.render(true);
    final usedLocalVar = ScreenVars.localRefCounter != prevLocalRefs;
    ScreenVars.inStylesFile = prevInStyles;
    X.owners = prevOwners;
    X.renames = prevRenames;
    final localTokens = Set<String>.from(_emitter.tokens.used);
    _emitter.tokens.used
      ..clear()
      ..addAll(prevUsed);

    void restoreSvUsed() {
      sv.usedConst
        ..clear()
        ..addAll(prevSvConst);
      sv.usedThemed
        ..clear()
        ..addAll(prevSvThemed);
      sv.usedSharedClasses
        ..clear()
        ..addAll(prevSvShared);
      if (sv.shared != null && prevSharedConst != null && prevSharedThemed != null) {
        sv.shared!.usedConst
          ..clear()
          ..addAll(prevSharedConst);
        sv.shared!.usedThemed
          ..clear()
          ..addAll(prevSharedThemed);
      }
    }

    final key = '${explicitType ?? ''}|$rendered';
    final shared = sharedStyles;
    if (shared != null) {
      final shareable = !usedLocalVar && _isShareableConstExpr(rendered);
      if (!shared.frozen) {
        if (shareable) {
          final screens = recordScreenIds ?? [_emitter.page.id];
          final suggested = _styleBaseName(kind, ctx, val);
          for (final sid in screens) {
            shared.manifestStyles[key] = (kind, val);
            shared.recordConst(sid, key, rendered, explicitType, suggested, localTokens);
          }
        }
        if (sharedOnly) {
          restoreSvUsed();
          return null;
        }
      } else if (shareable && shared.promotedConst(key) != null) {
        final sharedName = shared.promotedConst(key)!;
        restoreSvUsed();
        _usedSharedStyles.add(sharedName);
        return sharedName;
      } else if (sharedOnly) {
        restoreSvUsed();
        return null;
      }
    } else if (sharedOnly) {
      restoreSvUsed();
      return null;
    }
    if (skipSingleUseInside &&
        !_emitter.options.referenceOnly &&
        !_constByCode.containsKey(key) &&
        explicitType == null &&
        (kind == 'textStyle' || kind == 'decoration') &&
        (_constStyleCounts[rendered] ?? 0) <= 1) {
      restoreSvUsed();
      return null;
    }
    if (skipSingleUseShort &&
        !_emitter.options.referenceOnly &&
        !_constByCode.containsKey(key) &&
        explicitType == null &&
        (kind == 'textStyle' || kind == 'decoration') &&
        (_constStyleCounts[rendered] ?? 2) <= 1 &&
        _isShortInlineConst(val, rendered)) {
      restoreSvUsed();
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
  /// declines hoisting (or when [skipSingleUseArrow] keeps a single-use pure
  /// width-only arrow expression inline).
  String? _hoistFn(
    String kind,
    String ctx,
    X val,
    String returnType, {
    List<String> ownerParams = const [],
    Map<String, String>? owners,
    Map<String, String>? renames,
    bool skipSingleUseArrow = false,
  }) {
    final prevUsed = Set<String>.from(_emitter.tokens.used);
    final prevOwners = X.owners;
    final prevRenames = X.renames;
    final sv = _emitter.screenVars;
    final prevSvConst = Set<String>.from(sv.usedConst);
    final prevSvThemed = Set<String>.from(sv.usedThemed);
    final prevSvShared = Set<String>.from(sv.usedSharedClasses);
    final prevSharedConst = sv.shared == null ? null : Set<String>.from(sv.shared!.usedConst);
    final prevSharedThemed = sv.shared == null ? null : Set<String>.from(sv.shared!.usedThemed);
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
    final prevLocalRefs = ScreenVars.localRefCounter;
    Pick.activeMinWidth = null;
    Pick.activeMaxWidth = null;
    ScreenVars.inStylesFile = true;
    final raw = val.render(false);
    final usedLocalVar = ScreenVars.localRefCounter != prevLocalRefs;
    ScreenVars.inStylesFile = prevInStyles;
    Pick.activeMinWidth = prevMinW;
    Pick.activeMaxWidth = prevMaxW;
    X.owners = prevOwners;
    X.renames = prevRenames;
    final localTokens = Set<String>.from(_emitter.tokens.used);
    _emitter.tokens.used
      ..clear()
      ..addAll(prevUsed);

    void restoreSvUsed() {
      sv.usedConst
        ..clear()
        ..addAll(prevSvConst);
      sv.usedThemed
        ..clear()
        ..addAll(prevSvThemed);
      sv.usedSharedClasses
        ..clear()
        ..addAll(prevSvShared);
      if (sv.shared != null && prevSharedConst != null && prevSharedThemed != null) {
        sv.shared!.usedConst
          ..clear()
          ..addAll(prevSharedConst);
        sv.shared!.usedThemed
          ..clear()
          ..addAll(prevSharedThemed);
      }
    }

    final sigParams = [
      'BuildContext context',
      for (final f in formalOwners) 'String $f',
    ].join(', ');
    final (locals, body) = readSizeOnce(raw);
    final key = '$returnType|$sigParams|${locals.join(';')}|$body';
    final shared = sharedStyles;
    if (shared != null && ownerParams.isEmpty) {
      final full = locals.isEmpty ? body : '${locals.join(' ')} $body';
      final readsCssState = RegExp(r'context\.(state|stateOf|isOn|keyframes)\b|CssStates\.').hasMatch(raw);
      final shareable = !usedLocalVar &&
          !readsCssState &&
          _isShareableConstExpr(full) &&
          !_fnByKey.values.any((local) => _exprRefsIdentifier(full, local));
      if (!shared.frozen) {
        if (shareable) {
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
        if (sharedOnly) {
          restoreSvUsed();
          return null;
        }
      } else if (shareable && shared.promotedFn(key) != null) {
        final sharedName = shared.promotedFn(key)!;
        restoreSvUsed();
        _usedSharedStyles.add(sharedName);
        return sharedName;
      } else if (sharedOnly) {
        restoreSvUsed();
        return null;
      }
    } else if (sharedOnly) {
      restoreSvUsed();
      return null;
    }
    if (skipSingleUseArrow &&
        !_emitter.options.referenceOnly &&
        ownerParams.isEmpty &&
        locals.isEmpty &&
        !_fnByKey.containsKey(key) &&
        (kind == 'textStyle' || kind == 'decoration') &&
        val is Call &&
        (val.name == 'TextStyle' || val.name == 'BoxDecoration') &&
        body.length <= 160 &&
        !_nonInlineArrowStyleRx.hasMatch(raw) &&
        (_fnStyleCounts[body] ?? 2) <= 1) {
      restoreSvUsed();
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
      ListX l => l.rebuild([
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
        return c.withItem(rec(c.item));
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
          if (sharedOnly) return l.rebuild([for (final item in l.items) rec(item)]);
          final name = _featurePresetNames.putIfAbsent(presetKey, () => _claim(presetKey));
          return Lit(insideStyles ? name : 'styles.$name', k: true);
        }
        return l.rebuild([for (final item in l.items) rec(item)]);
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
        'BoxDecoration' || 'GradientBand' || 'InnerShadow' || 'OuterShadow' => 'decoration',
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
        'BoxDecoration' || 'GradientBand' || 'InnerShadow' || 'OuterShadow' => 'decoration',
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
        final name = _hoistConst(innerKind, ctx, inner, renames: renames, skipSingleUseInside: true);
        if (name != null) return Lit(name, k: true);
        return inner;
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
          slot.$1 != 'border' &&
          slot.$1 != 'shadow' &&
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

    return c.rebuild(pos: newPos, named: newNamed);
  }

  static (String kind, String returnType, bool nullable)? _styleSlot(String widget, String arg) {
    final base = widget.contains('<') ? widget.substring(0, widget.indexOf('<')) : widget;
    switch ((base, arg)) {
      case (
        'SnappedBackground' ||
            'DecoratedBox' ||
            'AnimatedDecoratedBox' ||
            'Container' ||
            'AnimatedContainer' ||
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
      case ('BoxDecoration', 'border'):
        return ('border', 'BoxBorder', true);
      case ('BoxDecoration', 'boxShadow'):
        return ('shadow', 'List<BoxShadow>', true);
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
            'AnimatedDecoratedBox' ||
            'AnimatedPadding' ||
            'AnimatedOpacity' ||
            'AnimatedRotate' ||
            'AnimatedScale' ||
            'AnimatedTranslate' ||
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
            'AnimatedDecoratedBox' ||
            'AnimatedPadding' ||
            'AnimatedOpacity' ||
            'AnimatedRotate' ||
            'AnimatedScale' ||
            'AnimatedTranslate' ||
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
    if (kind == 'padding' || kind == 'radius' || kind == 'border' || kind == 'shadow') {
      if (ownerParams.isNotEmpty || !val.k || (kind == 'shadow' ? (val is! ListX || val is MapX) : val is! Call)) {
        return null;
      }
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
      final name = _hoistConst(
        kind,
        ctx,
        inner,
        explicitType: explicitType,
        renames: renames,
        skipSingleUseShort: true,
      );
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
      final name = _hoistConst(kind, ctx, inner, renames: renames, skipSingleUseShort: true);
      if (name == null) return null;
      return Lit('styles.$name', k: true);
    }
    var type = returnType;
    if (kind == 'decoration' && !hasNull && _allBoxDecorations(val)) {
      type = 'BoxDecoration';
    }
    if (hasNull) type = '$type?';
    final name = _hoistFn(
      kind,
      ctx,
      inner,
      type,
      ownerParams: ownerParams,
      owners: owners,
      renames: renames,
      skipSingleUseArrow: true,
    );
    if (name == null) {
      if (!sharedOnly && !_emitter.options.referenceOnly && ownerParams.isEmpty && !identical(collapsed, val)) {
        return rewrite(collapsed, ctx: ctx, subst: subst, owners: owners, renames: renames, insideStyles: false);
      }
      return null;
    }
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
          if (ok && (common.isNotEmpty || varying.length <= 2) && varying.length <= 5) {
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
    if (common.isEmpty || varying.length > 5) return x;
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

  /// Whether [code], without its strings, reads [name] and does not only label an
  /// argument with it. The middle of a `? :` has a colon after it too.
  static bool _readsName(String code, String name) {
    final word = '(?<![.\\w])${RegExp.escape(name)}\\b';
    return RegExp('$word(?!\\s*:)|\\?\\s*$word').hasMatch(code);
  }

  static final _nonConstStyleValueRx = RegExp(
    r'\b(?:context|colors|AppColors|CssStates|width|height|size|owner|base64Decode|defaultTargetPlatform|kIsWeb)\b|\bmath\.|\?'
    r'|\bpictures\(|\bMemoryImage\(|\bembeddedImage|\.withValues\(|\.copyWith\(',
  );

  /// Factors a repeated fluid `fontSize` expression inside a block-bodied
  /// `TextStyle` function (e.g. `fontSize: (width >= 741 ? math.min(...) : ...)`,
  /// `letterSpacing: (width >= 741 ? (math.min(...) * -0.059) : (... * -0.059))`)
  /// into a shared `final fs = ...;` local with exact IEEE-754 identity.
  static String _factorFluidFontSizeLocal(String decl) {
    final blockRx = RegExp(
      r'^TextStyle\s+([A-Za-z_]\w*)\(BuildContext context\)\s*\{\n((?:  final [^\n]+\n)+)  return TextStyle\(([\s\S]+)\);\n\}$',
    );
    final m = blockRx.firstMatch(decl.trim());
    if (m == null) return decl;
    final fnName = m[1]!;
    final localsBlock = m[2]!;
    final args = _splitNamedArgs(m[3]!);
    if (args == null || args.length < 2) return decl;
    if (RegExp(r'\bfs\b').hasMatch(decl)) return decl;

    int fsIdx = -1;
    for (var i = 0; i < args.length; i++) {
      if (args[i].$1 == 'fontSize') {
        fsIdx = i;
        break;
      }
    }
    if (fsIdx < 0) return decl;
    final fsExpr = args[fsIdx].$2.trim();
    if (fsExpr.length < 18 || !fsExpr.contains('width')) return decl;

    // Optional ternary decomposition `(cond ? e1 : e2)` for `fsExpr`.
    (String cond, String e1, String e2)? splitTernary(String expr) {
      var s = expr.trim();
      if (s.startsWith('(') && s.endsWith(')')) {
        // Verify outer parens actually match each other.
        var depth = 0;
        var matchesOuter = true;
        for (var i = 0; i < s.length; i++) {
          final cu = s.codeUnitAt(i);
          if (cu == 0x28) {
            depth++;
          } else if (cu == 0x29) {
            depth--;
            if (depth == 0 && i < s.length - 1) {
              matchesOuter = false;
              break;
            }
          }
        }
        if (matchesOuter) s = s.substring(1, s.length - 1).trim();
      }
      var depth = 0;
      var qPos = -1;
      var cPos = -1;
      for (var i = 0; i < s.length; i++) {
        final cu = s.codeUnitAt(i);
        if (cu == 0x28 || cu == 0x5B || cu == 0x7B) {
          depth++;
        } else if (cu == 0x29 || cu == 0x5D || cu == 0x7D) {
          depth--;
        } else if (depth == 0) {
          if (cu == 0x3F && qPos < 0) {
            qPos = i;
          } else if (cu == 0x3A && qPos >= 0 && cPos < 0) {
            cPos = i;
            break;
          }
        }
      }
      if (qPos < 0 || cPos < 0) return null;
      return (s.substring(0, qPos).trim(), s.substring(qPos + 1, cPos).trim(), s.substring(cPos + 1).trim());
    }

    String? extractMulFactor(String expr, String target) {
      var s = expr.trim();
      while (s.startsWith('(') && s.endsWith(')')) {
        var depth = 0;
        var outer = true;
        for (var i = 0; i < s.length; i++) {
          final cu = s.codeUnitAt(i);
          if (cu == 0x28) {
            depth++;
          } else if (cu == 0x29) {
            depth--;
            if (depth == 0 && i < s.length - 1) {
              outer = false;
              break;
            }
          }
        }
        if (!outer) break;
        s = s.substring(1, s.length - 1).trim();
      }
      final prefix = '$target * ';
      if (s.startsWith(prefix)) {
        final rest = s.substring(prefix.length).trim();
        if (RegExp(r'^-?(?:\d+\.\d+|\d+)$').hasMatch(rest)) return rest;
      }
      final parenPrefix = '($target) * ';
      if (s.startsWith(parenPrefix)) {
        final rest = s.substring(parenPrefix.length).trim();
        if (RegExp(r'^-?(?:\d+\.\d+|\d+)$').hasMatch(rest)) return rest;
      }
      return null;
    }

    final fsTern = splitTernary(fsExpr);
    var changed = false;
    final newArgs = <(String, String)>[];
    for (var i = 0; i < args.length; i++) {
      final (k, v) = args[i];
      if (i == fsIdx) {
        newArgs.add((k, 'fs'));
        continue;
      }
      if (k == 'letterSpacing' || k == 'wordSpacing') {
        final directK = extractMulFactor(v, fsExpr);
        if (directK != null) {
          newArgs.add((k, 'fs * $directK'));
          changed = true;
          continue;
        }
        if (fsTern != null) {
          final vTern = splitTernary(v);
          if (vTern != null && vTern.$1 == fsTern.$1) {
            final k1 = extractMulFactor(vTern.$2, fsTern.$2);
            final k2 = extractMulFactor(vTern.$3, fsTern.$3);
            if (k1 != null && k2 != null) {
              newArgs.add((k, k1 == k2 ? 'fs * $k1' : '(${fsTern.$1} ? fs * $k1 : fs * $k2)'));
              changed = true;
              continue;
            }
          }
        }
      }
      newArgs.add((k, v));
    }
    if (!changed) return decl;
    final argsCode = [for (final (k, v) in newArgs) '$k: $v'].join(', ');
    return 'TextStyle $fnName(BuildContext context) {\n$localsBlock  final fs = $fsExpr;\n  return TextStyle($argsCode);\n}';
  }

  static bool _isProvablyNonNullStyleExpr(String v) {
    final s = v.trim();
    if (s.isEmpty || s == 'null' || s.contains('?') || RegExp(r'\bnull\b').hasMatch(s)) return false;
    if (s.startsWith('const Color(') || s.startsWith('Color(')) return true;
    if ((s.startsWith("'") && s.endsWith("'")) || (s.startsWith('"') && s.endsWith('"'))) return true;
    if (RegExp(r'^(?:FontWeight)?\.w[1-9]00$').hasMatch(s)) return true;
    // A bare name or property read can resolve to a nullable value. Passing
    // null to copyWith would retain a non-null base field instead of clearing it.
    return false;
  }

  // A const field can itself refer to a nullable const. Only a base with
  // no value for that field may safely receive a possibly-null reference.
  static bool _unsafeCopyOverride(String? base, String value) =>
      value == 'null' ||
      (base != null &&
          base != 'null' &&
          RegExp(r'^[a-zA-Z_]\w*(?:\.\w+)*$').hasMatch(value) &&
          !_isProvablyNonNullStyleExpr(value));

  /// Factors shared invariant `TextStyle` / `BoxDecoration` base properties
  /// across `fnDecls` (and matching existing `constDecls`) into idiomatic
  /// `<base>.copyWith(...)` expressions — covering BOTH arrow-bodied functions
  /// and block-bodied responsive `TextStyle` functions. Base declarations only
  /// include strictly invariant or shared core properties so `.copyWith(...)`
  /// is 100% semantically identical even when a varying expression is `null`.
  static (List<String> baseDecls, List<String> fnDecls) _factorStyleCopyWith(
    List<String> constDecls,
    List<String> fnDecls,
    Set<String> taken,
  ) {
    if (fnDecls.isEmpty) return (const [], fnDecls);
    final preFns = [for (final d in fnDecls) _factorFluidFontSizeLocal(d)];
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

    for (var i = 0; i < preFns.length; i++) {
      final m = fnHeadRx.firstMatch(preFns[i].trim());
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

    final outFns = [
      for (var i = 0; i < preFns.length; i++)
        if (parsed[i] case final p? when baseNameBySig.containsKey(p.sig))
          '${p.retType} ${p.fnName}(BuildContext context) => ${baseNameBySig[p.sig]!}.copyWith(${p.varyCode});'
        else
          preFns[i],
    ];

    // Pass 2: Factor block-bodied responsive `TextStyle` functions sharing
    // identical locals + core responsive properties (differing only by
    // color/fontFamily/fontWeight) via `baseFn(context).copyWith(...)`.
    const blockOverrideKeys = {'color', 'backgroundColor', 'decorationColor', 'fontFamily', 'fontWeight'};
    final blockTsRx = RegExp(
      r'^TextStyle\s+([A-Za-z_]\w*)\(BuildContext context\)\s*\{\n((?:  final [^\n]+\n)+)  return TextStyle\(([\s\S]+)\);\n\}$',
    );
    final blockParsed =
        <
          int,
          ({
            String fnName,
            String localsBlock,
            String coreCode,
            Map<String, String> overrides,
          })
        >{};
    final blockGroups = <String, List<int>>{};
    for (var i = 0; i < outFns.length; i++) {
      final m = blockTsRx.firstMatch(outFns[i].trim());
      if (m == null) continue;
      final fnName = m[1]!;
      final localsBlock = m[2]!;
      final args = _splitNamedArgs(m[3]!);
      if (args == null || args.length < 3) continue;
      final declaredLocals = <String>{
        for (final lm in RegExp(r'\bfinal\s+(?:[A-Za-z_][\w<>?]*\s+)?([A-Za-z_]\w*)\s*=').allMatches(localsBlock))
          lm[1]!,
      };
      final core = <(String, String)>[];
      final overrides = <String, String>{};
      for (final (k, v) in args) {
        final usesLocal = declaredLocals.any((id) => RegExp('\\b${RegExp.escape(id)}\\b').hasMatch(v));
        if (blockOverrideKeys.contains(k) && !usesLocal) {
          overrides[k] = v;
        } else {
          core.add((k, v));
        }
      }
      if (core.length < 2) continue;
      final coreCode = [for (final (k, v) in core) '$k: $v'].join(', ');
      if (coreCode.length < 55) continue;
      final sig = '$localsBlock|$coreCode';
      blockParsed[i] = (fnName: fnName, localsBlock: localsBlock, coreCode: coreCode, overrides: overrides);
      blockGroups.putIfAbsent(sig, () => []).add(i);
    }

    final extraBaseFns = <String>[];
    for (final indices in blockGroups.values) {
      if (indices.length < 2) continue;
      final members = [for (final idx in indices) (idx, blockParsed[idx]!)];
      // Can an existing member serve as the exact base (its overrides are a
      // subset of every sibling, and any differing key it carries is provably
      // non-null in every overriding sibling)?
      (int, ({String fnName, String localsBlock, String coreCode, Map<String, String> overrides}))? directBase;
      for (final cand in members) {
        var ok = true;
        for (final other in members) {
          if (other.$1 == cand.$1) continue;
          for (final e in cand.$2.overrides.entries) {
            final ov = other.$2.overrides[e.key];
            if (ov == null) {
              // copyWith cannot reset a non-null base property back to null.
              ok = false;
              break;
            }
            if (ov != e.value && !_isProvablyNonNullStyleExpr(ov)) {
              ok = false;
              break;
            }
          }
          if (!ok) break;
        }
        if (ok && (directBase == null || cand.$2.overrides.length < directBase.$2.overrides.length)) {
          directBase = cand;
        }
      }

      String baseFnName;
      Map<String, String> baseOverrides;
      if (directBase != null) {
        baseFnName = directBase.$2.fnName;
        baseOverrides = directBase.$2.overrides;
      } else {
        // Synthesize a private base function holding core + any override key
        // identical across every member of the group (omitting all varying keys).
        final first = members.first.$2;
        baseOverrides = <String, String>{};
        for (final e in first.overrides.entries) {
          if (members.every((m) => m.$2.overrides[e.key] == e.value)) {
            baseOverrides[e.key] = e.value;
          }
        }
        baseFnName = claimPrivateBase(first.fnName);
        final allBaseArgs = [
          for (final e in baseOverrides.entries) '${e.key}: ${e.value}',
          first.coreCode,
        ].join(', ');
        extraBaseFns.add(
          'TextStyle $baseFnName(BuildContext context) {\n${first.localsBlock}  return TextStyle($allBaseArgs);\n}',
        );
      }

      for (final (idx, m) in members) {
        if (directBase != null && idx == directBase.$1) continue;
        final diff = [
          for (final e in m.overrides.entries)
            if (baseOverrides[e.key] != e.value) '${e.key}: ${e.value}',
        ];
        if (diff.isEmpty) {
          outFns[idx] = 'TextStyle ${m.fnName}(BuildContext context) => $baseFnName(context);';
        } else {
          final diffCode = diff.join(', ');
          if (!RegExp(r'\b(?:width|height|size|fs)\b').hasMatch(diffCode)) {
            outFns[idx] = 'TextStyle ${m.fnName}(BuildContext context) => $baseFnName(context).copyWith($diffCode);';
          } else {
            outFns[idx] =
                'TextStyle ${m.fnName}(BuildContext context) {\n${m.localsBlock}  return $baseFnName(context).copyWith($diffCode);\n}';
          }
        }
      }
    }

    return (baseDecls, [...extraBaseFns, ...outFns]);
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
          if (hasBidiControlChars(ch)) {
            buf.write('\\u${ch.codeUnitAt(0).toRadixString(16).toUpperCase().padLeft(4, '0')}');
          } else {
            buf.write(ch);
          }
      }
    }
    return buf.toString();
  }

  static String _safeRaw(String s) => hasBidiControlChars(s) ? str(s) : _raw(s);

  /// Scans Dart [sources] for references to identifiers in [candidates] (optionally
  /// qualified by [qualifierPrefix], e.g. `'styles.'`) that occur inside a `const`
  /// context (`const [...]`, `const {...}`, `const Ctor(...)`, or `const x = ...;`).
  static Set<String> _findConstReferencedIds(
    Iterable<String> sources,
    Set<String> candidates, {
    String? qualifierPrefix,
  }) {
    final result = <String>{};
    if (candidates.isEmpty) return result;
    final prefixIdent = qualifierPrefix != null && qualifierPrefix.endsWith('.')
        ? qualifierPrefix.substring(0, qualifierPrefix.length - 1)
        : null;

    bool isIdentStart(int cu) =>
        (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A) || cu == 0x5F || cu == 0x24;
    bool isIdentPart(int cu) => isIdentStart(cu) || (cu >= 0x30 && cu <= 0x39);
    bool isWs(int cu) => cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D;

    for (final src in sources) {
      if (qualifierPrefix != null && !src.contains(qualifierPrefix)) continue;
      final n = src.length;
      final delimStack = <({bool isConst, String? resumeQuote, bool resumeRaw})>[];
      var constDepth = 0;
      var inConstDecl = false;
      var constDeclDepth = 0;
      var pendingConst = false;
      var i = 0;
      var prevDot = false;

      // Skips a balanced `<...>` type argument list starting at `pos` (including
      // Dart 3 named record types `<({String a})>` and function types with named
      // parameters `<void Function({int a})>`); returns the index after `>` or -1.
      int skipTypeArgs(int pos) {
        var depth = 0;
        var paren = 0;
        var brace = 0;
        for (var j = pos; j < n; j++) {
          final cu = src.codeUnitAt(j);
          if (cu == 0x3C) {
            depth++;
          } else if (cu == 0x3E) {
            depth--;
            if (depth == 0) return (paren == 0 && brace == 0) ? j + 1 : -1;
          } else if (cu == 0x28) {
            paren++;
          } else if (cu == 0x29) {
            if (paren == 0) return -1;
            paren--;
          } else if (cu == 0x7B) {
            if (paren == 0) return -1;
            brace++;
          } else if (cu == 0x7D) {
            if (brace == 0) return -1;
            brace--;
          } else if (cu == 0x3B) {
            return -1;
          }
        }
        return -1;
      }

      // Peeks ahead from `pos` (just after `const`) to check whether this is a
      // `const [Type] name = ...;` declaration rather than a const expression.
      bool looksLikeConstDecl(int pos) {
        var j = pos;
        var seenIdent = false;
        while (j < n) {
          while (j < n && isWs(src.codeUnitAt(j))) {
            j++;
          }
          if (j >= n) return false;
          final cu = src.codeUnitAt(j);
          if (cu == 0x3D) {
            // `=` (not `==` or `=>`)
            final next = j + 1 < n ? src.codeUnitAt(j + 1) : 0;
            return seenIdent && next != 0x3D && next != 0x3E;
          }
          if (cu == 0x28 || cu == 0x5B || cu == 0x7B || cu == 0x3B || cu == 0x2C || cu == 0x29) {
            return false;
          }
          if (cu == 0x3C) {
            final after = skipTypeArgs(j);
            if (after < 0) return false;
            j = after;
            continue;
          }
          if (isIdentStart(cu)) {
            seenIdent = true;
            j++;
            while (j < n && isIdentPart(src.codeUnitAt(j))) {
              j++;
            }
            continue;
          }
          if (cu == 0x2E || cu == 0x3F) {
            j++;
            continue;
          }
          return false;
        }
        return false;
      }

      // Advances through a string body until its closing quote or `${` interp.
      void scanStringBody(String quote, bool isRaw) {
        final qLen = quote.length;
        while (i < n) {
          if (!isRaw && src.codeUnitAt(i) == 0x5C && i + 1 < n) {
            i += 2;
            continue;
          }
          if (!isRaw && src.codeUnitAt(i) == 0x24 && i + 1 < n) {
            final nextCu = src.codeUnitAt(i + 1);
            if (nextCu == 0x7B) {
              // Enter `${...}` interpolation while keeping current const context.
              delimStack.add((isConst: false, resumeQuote: quote, resumeRaw: false));
              i += 2;
              prevDot = false;
              return;
            }
            if (isIdentStart(nextCu) && nextCu != 0x24) {
              final idStart = i + 1;
              var j = idStart + 1;
              while (j < n && isIdentPart(src.codeUnitAt(j)) && src.codeUnitAt(j) != 0x24) {
                j++;
              }
              final ident = src.substring(idStart, j);
              if (prefixIdent == null && candidates.contains(ident) && (constDepth > 0 || inConstDecl)) {
                result.add(ident);
              }
              i = j;
              continue;
            }
          }
          if (src.startsWith(quote, i)) {
            i += qLen;
            return;
          }
          i++;
        }
      }

      while (i < n) {
        final cu = src.codeUnitAt(i);
        if (isWs(cu)) {
          i++;
          continue;
        }
        // Comments
        if (cu == 0x2F && i + 1 < n) {
          final c2 = src.codeUnitAt(i + 1);
          if (c2 == 0x2F) {
            final nl = src.indexOf('\n', i + 2);
            i = nl < 0 ? n : nl + 1;
            continue;
          }
          if (c2 == 0x2A) {
            final end = src.indexOf('*/', i + 2);
            i = end < 0 ? n : end + 2;
            continue;
          }
        }
        // Raw strings `r'...'` / `r"..."` / `r'''...'''` / `r"""..."""`
        if (cu == 0x72 && i + 1 < n && (src.codeUnitAt(i + 1) == 0x27 || src.codeUnitAt(i + 1) == 0x22) && !prevDot) {
          final qch = src[i + 1];
          final triple = src.startsWith('$qch$qch$qch', i + 1);
          final quote = triple ? '$qch$qch$qch' : qch;
          i += 1 + quote.length;
          scanStringBody(quote, true);
          prevDot = false;
          continue;
        }
        // Normal strings `'...'` / `"..."` / `'''...'''` / `"""..."""`
        if (cu == 0x27 || cu == 0x22) {
          final qch = src[i];
          final triple = src.startsWith('$qch$qch$qch', i);
          final quote = triple ? '$qch$qch$qch' : qch;
          i += quote.length;
          scanStringBody(quote, false);
          prevDot = false;
          continue;
        }
        if (cu == 0x28 || cu == 0x5B || cu == 0x7B) {
          final entersConst = pendingConst;
          pendingConst = false;
          delimStack.add((isConst: entersConst, resumeQuote: null, resumeRaw: false));
          if (entersConst) constDepth++;
          prevDot = false;
          i++;
          continue;
        }
        if (cu == 0x29 || cu == 0x5D || cu == 0x7D) {
          pendingConst = false;
          prevDot = false;
          i++;
          if (delimStack.isNotEmpty) {
            final popped = delimStack.removeLast();
            if (popped.isConst) constDepth--;
            if (cu == 0x7D && popped.resumeQuote != null) {
              scanStringBody(popped.resumeQuote!, popped.resumeRaw);
            }
          }
          continue;
        }
        if (cu == 0x3B) {
          pendingConst = false;
          prevDot = false;
          if (inConstDecl && delimStack.length <= constDeclDepth) {
            inConstDecl = false;
          }
          i++;
          continue;
        }
        if (cu == 0x3C && pendingConst) {
          final after = skipTypeArgs(i);
          if (after > 0) {
            i = after;
            prevDot = false;
            continue;
          }
        }
        if (cu == 0x2E) {
          prevDot = true;
          i++;
          continue;
        }
        if (isIdentStart(cu)) {
          final start = i;
          i++;
          while (i < n && isIdentPart(src.codeUnitAt(i))) {
            i++;
          }
          final ident = src.substring(start, i);
          final wasDot = prevDot;
          prevDot = false;
          if (!wasDot && ident == 'const') {
            if (looksLikeConstDecl(i)) {
              inConstDecl = true;
              constDeclDepth = delimStack.length;
              pendingConst = false;
            } else {
              pendingConst = true;
            }
            continue;
          }
          if (prefixIdent != null) {
            if (!wasDot && ident == prefixIdent && i < n && src.codeUnitAt(i) == 0x2E) {
              var j = i + 1;
              if (j < n && isIdentStart(src.codeUnitAt(j))) {
                final mStart = j;
                j++;
                while (j < n && isIdentPart(src.codeUnitAt(j))) {
                  j++;
                }
                final member = src.substring(mStart, j);
                if (candidates.contains(member) && (constDepth > 0 || inConstDecl)) {
                  result.add(member);
                }
                i = j;
              }
            }
          } else {
            if (!wasDot && candidates.contains(ident) && (constDepth > 0 || inConstDecl)) {
              result.add(ident);
            }
          }
          continue;
        }
        if (cu == 0x2C) pendingConst = false;
        prevDot = false;
        i++;
      }
    }
    return result;
  }

  /// Factors contiguous runs of `>= 4` sibling SVG primitives or small `<g>`
  /// groups sharing an identical number-normalized XML skeleton into compact
  /// `[for (var i = 0; i < N; i++) '...'].join()` or
  /// `[for (final ... in const [...]) '...'].join()` expressions.
  ///
  /// When [isDartTemplate] is `false` (static SVG markup), static parts are
  /// Dart-escaped and every synthesized loop is verified byte-for-byte against
  /// the original XML before acceptance. When [isDartTemplate] is `true`
  /// (dynamic `LayoutBuilder` SVG template from `_flattenResponsiveSvg`),
  /// static parts are preserved as already-escaped Dart template text and
  /// dynamic `${(w * <coeff>).toStringAsFixed(2)}` coefficients participate in
  /// slot factoring.
  static ({String expr, bool usesSvgNum})? _factorSvgLoops(
    String input, {
    bool isDartTemplate = false,
    bool allowSvgNumHelper = true,
    String svgNumName = '_svgNum',
    Set<String> reservedBinders = const {},
  }) {
    const leafRunTags = {'path', 'ellipse', 'rect', 'circle', 'line', 'polygon', 'polyline'};
    const groupRunTags = {'g', 'text'};
    const recurseContainerTags = {'svg', 'g'};
    const skipContainerTags = {
      'defs',
      'style',
      'clippath',
      'mask',
      'lineargradient',
      'radialgradient',
      'pattern',
      'filter',
      'symbol',
    };
    const skipAttrNames = {'id', 'href', 'xlink:href', 'xmlns', 'font-family', 'clip-path', 'mask'};
    final hexColorRx = RegExp(r'^#[0-9a-fA-F]{3,8}$');
    final numTokenRx = RegExp(r'-?(?:\d+\.\d+|\d+)');
    final dynCoeffRx = RegExp(r'^\$\{\(([wh]) \* (-?(?:\d+\.\d+|\d+))\)\.toStringAsFixed\(2\)\}');
    final textNumSplitRx = RegExp(r'^(.*?)(\d+)(.*)$');
    final identRx = RegExp(r'^[A-Za-z_]\w*$');

    String escStatic(String s) => isDartTemplate ? s : _escapeDartSingleQuoted(s);

    // Finds the index of the matching `>` for an opening tag starting at `lt`.
    int findTagEnd(String s, int lt) {
      String? quote;
      for (var p = lt + 1; p < s.length; p++) {
        final cu = s.codeUnitAt(p);
        if (quote != null) {
          if (isDartTemplate && cu == 0x5C && p + 1 < s.length) {
            p++;
            continue;
          }
          if (isDartTemplate && cu == 0x24 && p + 1 < s.length && s.codeUnitAt(p + 1) == 0x7B) {
            var depth = 1;
            p += 2;
            while (p < s.length && depth > 0) {
              final c2 = s.codeUnitAt(p);
              if (c2 == 0x7B) {
                depth++;
              } else if (c2 == 0x7D) {
                depth--;
              }
              if (depth > 0) p++;
            }
            continue;
          }
          if (s[p] == quote) quote = null;
          continue;
        }
        if (cu == 0x22 || cu == 0x27) {
          quote = s[p];
        } else if (cu == 0x3E) {
          return p;
        }
      }
      return -1;
    }

    // Parses top-level sibling XML elements inside `s[start..end)`.
    List<({String tag, int start, int end, int innerStart, int innerEnd, bool selfClosing})> parseSiblings(
      String s,
      int start,
      int end,
    ) {
      final out = <({String tag, int start, int end, int innerStart, int innerEnd, bool selfClosing})>[];
      var p = start;
      while (p < end) {
        final lt = s.indexOf('<', p);
        if (lt < 0 || lt >= end) break;
        if (s.startsWith('<!--', lt)) {
          final ce = s.indexOf('-->', lt + 4);
          if (ce < 0 || ce + 3 > end) break;
          p = ce + 3;
          continue;
        }
        if (s.startsWith('<![CDATA[', lt)) {
          final ce = s.indexOf(']]>', lt + 9);
          if (ce < 0 || ce + 3 > end) break;
          p = ce + 3;
          continue;
        }
        if (lt + 1 >= end) break;
        final c1 = s.codeUnitAt(lt + 1);
        if (c1 == 0x2F) break; // closing tag of parent
        if (c1 == 0x21 || c1 == 0x3F) {
          final gt = findTagEnd(s, lt);
          if (gt < 0 || gt >= end) break;
          p = gt + 1;
          continue;
        }
        final gt = findTagEnd(s, lt);
        if (gt < 0 || gt >= end) break;
        var nameEnd = lt + 1;
        while (nameEnd < gt) {
          final cu = s.codeUnitAt(nameEnd);
          if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0x2F) break;
          nameEnd++;
        }
        if (nameEnd == lt + 1) break;
        final tag = s.substring(lt + 1, nameEnd).toLowerCase();
        final selfClosing = s.codeUnitAt(gt - 1) == 0x2F;
        if (selfClosing) {
          out.add((tag: tag, start: lt, end: gt + 1, innerStart: -1, innerEnd: -1, selfClosing: true));
          p = gt + 1;
          continue;
        }
        // Find matching closing `</tag>` tracking nested `<tag>` occurrences.
        var depth = 1;
        var scan = gt + 1;
        var closeStart = -1;
        var closeEnd = -1;
        while (scan < end && depth > 0) {
          final nextLt = s.indexOf('<', scan);
          if (nextLt < 0 || nextLt >= end) break;
          if (s.startsWith('<!--', nextLt)) {
            final ce = s.indexOf('-->', nextLt + 4);
            if (ce < 0 || ce + 3 > end) break;
            scan = ce + 3;
            continue;
          }
          if (s.startsWith('<![CDATA[', nextLt)) {
            final ce = s.indexOf(']]>', nextLt + 9);
            if (ce < 0 || ce + 3 > end) break;
            scan = ce + 3;
            continue;
          }
          final nextGt = findTagEnd(s, nextLt);
          if (nextGt < 0 || nextGt >= end) break;
          final isClose = nextLt + 1 < end && s.codeUnitAt(nextLt + 1) == 0x2F;
          final isSelf = !isClose && s.codeUnitAt(nextGt - 1) == 0x2F;
          var tStart = isClose ? nextLt + 2 : nextLt + 1;
          var tEnd = tStart;
          while (tEnd < nextGt) {
            final cu = s.codeUnitAt(tEnd);
            if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0x2F) break;
            tEnd++;
          }
          final tName = s.substring(tStart, tEnd).toLowerCase();
          if (tName == tag) {
            if (isClose) {
              depth--;
              if (depth == 0) {
                closeStart = nextLt;
                closeEnd = nextGt + 1;
                break;
              }
            } else if (!isSelf) {
              depth++;
            }
          }
          scan = nextGt + 1;
        }
        if (closeEnd < 0) break;
        out.add((tag: tag, start: lt, end: closeEnd, innerStart: gt + 1, innerEnd: closeStart, selfClosing: false));
        p = closeEnd;
      }
      return out;
    }

    // Tokenizes a single SVG element into alternating static chunks and slots:
    // `statics[0] + slots[0].raw + ... + statics[k] == el`.
    ({List<String> statics, List<({String raw, int kind})> slots})? tokenizeEl(String el) {
      // kind: 0 = num, 1 = color, 2 = text, 3 = exprNum (inside `${(w * <SLOT>).toStringAsFixed(2)}`)
      final statics = <String>[];
      final slots = <({String raw, int kind})>[];
      final sb = StringBuffer();
      void pushSlot(String raw, int kind) {
        statics.add(sb.toString());
        sb.clear();
        slots.add((raw: raw, kind: kind));
      }

      var pos = 0;
      final n = el.length;
      while (pos < n) {
        final lt = el.indexOf('<', pos);
        if (lt < 0) {
          final txt = el.substring(pos);
          if (txt.isNotEmpty) pushSlot(txt, 2);
          break;
        }
        if (lt > pos) {
          final txt = el.substring(pos, lt);
          if (txt.isNotEmpty) pushSlot(txt, 2);
        }
        final gt = findTagEnd(el, lt);
        if (gt < 0) return null;
        if (lt + 1 < n && (el.codeUnitAt(lt + 1) == 0x2F || el.codeUnitAt(lt + 1) == 0x21 || el.codeUnitAt(lt + 1) == 0x3F)) {
          sb.write(el.substring(lt, gt + 1));
          pos = gt + 1;
          continue;
        }
        // Opening / self-closing tag: scan attributes carefully.
        var p = lt + 1;
        while (p < gt) {
          final cu = el.codeUnitAt(p);
          if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0x2F) break;
          p++;
        }
        sb.write(el.substring(lt, p));
        var wroteClose = false;
        while (p < gt) {
          final wsStart = p;
          while (p < gt && (el.codeUnitAt(p) == 0x20 || el.codeUnitAt(p) == 0x09 || el.codeUnitAt(p) == 0x0A || el.codeUnitAt(p) == 0x0D)) {
            p++;
          }
          if (p >= gt || el.codeUnitAt(p) == 0x2F) {
            sb.write(el.substring(wsStart, gt + 1));
            wroteClose = true;
            break;
          }
          final nameStart = p;
          while (p < gt) {
            final cu = el.codeUnitAt(p);
            if (cu == 0x3D || cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0x2F) break;
            p++;
          }
          final attrName = el.substring(nameStart, p).toLowerCase();
          while (p < gt && (el.codeUnitAt(p) == 0x20 || el.codeUnitAt(p) == 0x09 || el.codeUnitAt(p) == 0x0A || el.codeUnitAt(p) == 0x0D)) {
            p++;
          }
          if (p >= gt || el.codeUnitAt(p) != 0x3D) {
            sb.write(el.substring(wsStart, p));
            continue;
          }
          p++; // '='
          while (p < gt && (el.codeUnitAt(p) == 0x20 || el.codeUnitAt(p) == 0x09 || el.codeUnitAt(p) == 0x0A || el.codeUnitAt(p) == 0x0D)) {
            p++;
          }
          if (p >= gt) return null;
          final qch = el[p];
          if (qch != '"' && qch != "'") return null;
          final valStart = p + 1;
          var valEnd = valStart;
          while (valEnd < gt) {
            final cu = el.codeUnitAt(valEnd);
            if (isDartTemplate && cu == 0x5C && valEnd + 1 < gt) {
              valEnd += 2;
              continue;
            }
            if (isDartTemplate && cu == 0x24 && valEnd + 1 < gt && el.codeUnitAt(valEnd + 1) == 0x7B) {
              var depth = 1;
              valEnd += 2;
              while (valEnd < gt && depth > 0) {
                final c2 = el.codeUnitAt(valEnd);
                if (c2 == 0x7B) {
                  depth++;
                } else if (c2 == 0x7D) {
                  depth--;
                }
                if (depth > 0) valEnd++;
              }
              valEnd++;
              continue;
            }
            if (el[valEnd] == qch) break;
            valEnd++;
          }
          if (valEnd >= gt) return null;
          sb.write(el.substring(wsStart, valStart));
          final val = el.substring(valStart, valEnd);
          if (skipAttrNames.contains(attrName) || val.startsWith('url(')) {
            sb.write(val);
          } else if (hexColorRx.hasMatch(val)) {
            pushSlot(val, 1);
          } else {
            var vp = 0;
            while (vp < val.length) {
              if (isDartTemplate && val.codeUnitAt(vp) == 0x24 && vp + 1 < val.length && val.codeUnitAt(vp + 1) == 0x7B) {
                final sub = val.substring(vp);
                final dm = dynCoeffRx.firstMatch(sub);
                if (dm != null) {
                  sb.write('\${(${dm[1]} * ');
                  pushSlot(dm[2]!, 3);
                  sb.write(').toStringAsFixed(2)}');
                  vp += dm[0]!.length;
                  continue;
                }
                // Keep any other `${...}` interpolation static as a unit.
                var depth = 1;
                var endI = vp + 2;
                while (endI < val.length && depth > 0) {
                  final c2 = val.codeUnitAt(endI);
                  if (c2 == 0x7B) {
                    depth++;
                  } else if (c2 == 0x7D) {
                    depth--;
                  }
                  endI++;
                }
                sb.write(val.substring(vp, endI));
                vp = endI;
                continue;
              }
              if (val.codeUnitAt(vp) == 0x23) {
                // Skip hex color inside `style="fill:#3b82f6"`.
                var endH = vp + 1;
                while (endH < val.length) {
                  final c2 = val.codeUnitAt(endH);
                  if (!((c2 >= 0x30 && c2 <= 0x39) || (c2 >= 0x41 && c2 <= 0x46) || (c2 >= 0x61 && c2 <= 0x66))) break;
                  endH++;
                }
                sb.write(val.substring(vp, endH));
                vp = endH;
                continue;
              }
              final nm = numTokenRx.matchAsPrefix(val, vp);
              if (nm != null) {
                pushSlot(nm[0]!, 0);
                vp = nm.end;
                continue;
              }
              sb.write(val[vp]);
              vp++;
            }
          }
          sb.write(qch);
          p = valEnd + 1;
        }
        if (!wroteClose) sb.write(el.substring(p, gt + 1));
        pos = gt + 1;
      }
      statics.add(sb.toString());
      final verify = StringBuffer();
      for (var k = 0; k < slots.length; k++) {
        verify
          ..write(statics[k])
          ..write(slots[k].raw);
      }
      verify.write(statics.last);
      if (verify.toString() != el) return null;
      return (statics: statics, slots: slots);
    }

    String fmtLinear(int a, int d, String idxVar) {
      if (a == 0) {
        if (d == 1) return idxVar;
        if (d == -1) return '-$idxVar';
        return d > 0 ? '$idxVar * $d' : '-$idxVar * ${-d}';
      }
      if (d == 1) return '$a + $idxVar';
      if (d == -1) return '$a - $idxVar';
      return d > 0 ? '$a + $idxVar * $d' : '$a - $idxVar * ${-d}';
    }

    String fmtModDiv(int a, int p, int d, String op, String idxVar) {
      final term = d.abs() == 1 ? '$idxVar $op $p' : '$idxVar $op $p * ${d.abs()}';
      if (a == 0) return d > 0 ? term : '-($term)';
      return d > 0 ? '$a + $term' : '$a - $term';
    }

    String fmtCoeff(double v) {
      final s = v.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
      return s.isEmpty ? '0' : s;
    }

    var anyUsedSvgNum = false;

    // Attempts to factor a contiguous run of `>= 4` tokenized elements into a
    // single `${[for (...) '...'].join()}` expression.
    ({String expr, bool usesSvgNum})? synthesizeRun(
      List<String> rawEls,
      List<({List<String> statics, List<({String raw, int kind})> slots})> toks,
    ) {
      final m = rawEls.length;
      if (m < 4) return null;
      final baseStatics = toks.first.statics;
      final slotCount = toks.first.slots.length;
      final varyIdx = <int>[];
      for (var s = 0; s < slotCount; s++) {
        final v0 = toks.first.slots[s].raw;
        if (toks.skip(1).any((t) => t.slots[s].raw != v0)) {
          varyIdx.add(s);
        }
      }

      // Merge constant slots back into statics.
      final mergedStatics = <String>[];
      final sb = StringBuffer();
      var prev = 0;
      for (final s in varyIdx) {
        for (var k = prev; k < s; k++) {
          sb
            ..write(baseStatics[k])
            ..write(toks.first.slots[k].raw);
        }
        sb.write(baseStatics[s]);
        mergedStatics.add(sb.toString());
        sb.clear();
        prev = s + 1;
      }
      for (var k = prev; k < slotCount; k++) {
        sb
          ..write(baseStatics[k])
          ..write(toks.first.slots[k].raw);
      }
      sb.write(baseStatics.last);
      mergedStatics.add(sb.toString());

      final colVals = [
        for (final s in varyIdx) [for (var i = 0; i < m; i++) toks[i].slots[s].raw],
      ];
      final colKinds = [for (final s in varyIdx) toks.first.slots[s].kind];

      // Lift invariant prefix/suffix around an integer inside text slots (e.g. `\$16k`..`\$4k`).
      for (var c = 0; c < colVals.length; c++) {
        if (colKinds[c] != 2) continue;
        final m0 = textNumSplitRx.firstMatch(colVals[c].first);
        if (m0 == null) continue;
        final pre = m0[1]!;
        final suf = m0[3]!;
        final nums = <String>[];
        var ok = true;
        for (final v in colVals[c]) {
          final mv = textNumSplitRx.firstMatch(v);
          if (mv == null || mv[1] != pre || mv[3] != suf) {
            ok = false;
            break;
          }
          final digits = mv[2]!;
          final parsed = int.tryParse(digits);
          if (parsed == null || parsed.toString() != digits) {
            ok = false;
            break;
          }
          nums.add(digits);
        }
        if (ok) {
          mergedStatics[c] = '${mergedStatics[c]}$pre';
          mergedStatics[c + 1] = '$suf${mergedStatics[c + 1]}';
          colVals[c] = nums;
          colKinds[c] = 0;
        }
      }

      // Pick non-shadowing binder names.
      const idxPool = ['i', 'j', 'k', 'n', 'm'];
      final idxVar = idxPool.firstWhere((nm) => !reservedBinders.contains(nm), orElse: () => '_i');
      const dataPool = ['a', 'b', 'c', 'd', 'e', 'x', 'y', 'z', 't', 'u', 'p', 'q'];
      final freeBinders = [
        for (final nm in dataPool)
          if (!reservedBinders.contains(nm) && nm != idxVar) nm,
      ];

      // Analyze each varying column: index formula, derived from earlier column, or data field.
      final colExpr = List<String?>.filled(colVals.length, null);
      final colEval = List<String Function(int)?>.filled(colVals.length, null);
      final colEvalDbl = List<double Function(int)?>.filled(colVals.length, null);
      final colIntVals = List<List<int>?>.filled(colVals.length, null);
      final colDblVals = List<List<double>?>.filled(colVals.length, null);
      final colUsesIdx = List<bool>.filled(colVals.length, false);
      var runUsesSvgNum = false;
      final dataCols = <int>[];

      for (var c = 0; c < colVals.length; c++) {
        final vals = colVals[c];
        final kind = colKinds[c];
        if (kind == 0 || kind == 3) {
          final ints = <int>[];
          var allExactInt = true;
          for (final raw in vals) {
            final iv = int.tryParse(raw);
            if (iv == null || iv.toString() != raw) {
              allExactInt = false;
              break;
            }
            ints.add(iv);
          }
          if (allExactInt) colIntVals[c] = ints;
          final dbls = <double>[];
          var allDbl = true;
          for (final raw in vals) {
            final dv = double.tryParse(raw);
            if (dv == null || !dv.isFinite) {
              allDbl = false;
              break;
            }
            dbls.add(dv);
          }
          if (allDbl) colDblVals[c] = dbls;
        }

        // 1. Exact integer arithmetic progression `a + i * d`.
        if (colIntVals[c] case final ints?) {
          final a = ints[0];
          final d = ints[1] - a;
          var ok = d != 0;
          for (var i = 2; ok && i < m; i++) {
            if (ints[i] != a + i * d) ok = false;
          }
          if (ok) {
            colExpr[c] = fmtLinear(a, d, idxVar);
            colEval[c] = (i) => '${a + i * d}';
            if (kind == 3) colEvalDbl[c] = (i) => (a + i * d).toDouble();
            colUsesIdx[c] = true;
            continue;
          }
          // 2. Periodic integer progression `a + (i % p) * d` or `a + (i ~/ p) * d`.
          var matchedPeriodic = false;
          for (var p = 2; !matchedPeriodic && p <= 6 && m >= p + 2; p++) {
            // Try mod `i % p`
            final dm = ints[1] - a;
            if (dm != 0) {
              var okM = true;
              for (var i = 0; okM && i < m; i++) {
                if (ints[i] != a + (i % p) * dm) okM = false;
              }
              if (okM) {
                final period = p;
                colExpr[c] = fmtModDiv(a, period, dm, '%', idxVar);
                colEval[c] = (i) => '${a + (i % period) * dm}';
                if (kind == 3) colEvalDbl[c] = (i) => (a + (i % period) * dm).toDouble();
                colUsesIdx[c] = true;
                matchedPeriodic = true;
                break;
              }
            }
            // Try div `i ~/ p`
            final dd = ints[p] - a;
            if (dd != 0) {
              var okD = true;
              for (var i = 0; okD && i < m; i++) {
                if (ints[i] != a + (i ~/ p) * dd) okD = false;
              }
              if (okD) {
                final period = p;
                colExpr[c] = fmtModDiv(a, period, dd, '~/', idxVar);
                colEval[c] = (i) => '${a + (i ~/ period) * dd}';
                if (kind == 3) colEvalDbl[c] = (i) => (a + (i ~/ period) * dd).toDouble();
                colUsesIdx[c] = true;
                matchedPeriodic = true;
                break;
              }
            }
          }
          if (matchedPeriodic) continue;
        }

        // 3. Exact scaled decimal arithmetic progression `(a + i * d) / S` or `_svgNum(a + i * d, S)`.
        if (kind == 0 && colDblVals[c] != null && colIntVals[c] == null) {
          final dbls = colDblVals[c]!;
          var matchedScaled = false;
          for (final scale in const [10, 100, 1000]) {
            final scaled = [for (final v in dbls) (v * scale).round()];
            final a = scaled[0];
            final d = scaled[1] - a;
            if (d == 0) continue;
            var okArith = true;
            for (var i = 2; okArith && i < m; i++) {
              if (scaled[i] != a + i * d) okArith = false;
            }
            if (!okArith) continue;
            // Verify direct Dart division `(a + i * d) / scale` reproduces exact strings.
            var exactDirect = true;
            for (var i = 0; exactDirect && i < m; i++) {
              if (((a + i * d) / scale).toString() != vals[i]) exactDirect = false;
            }
            if (exactDirect) {
              colExpr[c] = '(${fmtLinear(a, d, idxVar)}) / $scale';
              colEval[c] = (i) => '${(a + i * d) / scale}';
              colUsesIdx[c] = true;
              matchedScaled = true;
              break;
            }
            // Otherwise verify `_svgNum(a + i * d, scale)` reproduces exact strings.
            if (allowSvgNumHelper) {
              var exactHelper = true;
              for (var i = 0; exactHelper && i < m; i++) {
                final v = a + i * d;
                final s = v % scale == 0 ? '${v ~/ scale}' : '${v / scale}';
                if (s != vals[i]) exactHelper = false;
              }
              if (exactHelper) {
                colExpr[c] = '$svgNumName(${fmtLinear(a, d, idxVar)}, $scale)';
                colEval[c] = (i) {
                  final v = a + i * d;
                  return v % scale == 0 ? '${v ~/ scale}' : '${v / scale}';
                };
                colUsesIdx[c] = true;
                runUsesSvgNum = true;
                matchedScaled = true;
                break;
              }
            }
          }
          if (matchedScaled) continue;
        }

        // 4. Derived from an earlier column `p < c`.
        var matchedDerived = false;
        for (var p = 0; !matchedDerived && p < c; p++) {
          if (colExpr[p] == null) continue;
          // Exact equality
          var eq = true;
          for (var i = 0; eq && i < m; i++) {
            if (vals[i] != colVals[p][i]) eq = false;
          }
          if (eq) {
            colExpr[c] = colExpr[p];
            colEval[c] = colEval[p];
            colEvalDbl[c] = colEvalDbl[p];
            colUsesIdx[c] = colUsesIdx[p];
            matchedDerived = true;
            break;
          }
          // Integer offset / complement
          if (colIntVals[c] != null && colIntVals[p] != null) {
            final ci = colIntVals[c]!;
            final pi = colIntVals[p]!;
            final pExpr = colExpr[p]!;
            final wrapP = identRx.hasMatch(pExpr) ? pExpr : '($pExpr)';
            final diff = ci[0] - pi[0];
            var okDiff = true;
            for (var i = 1; okDiff && i < m; i++) {
              if (ci[i] - pi[i] != diff) okDiff = false;
            }
            if (okDiff) {
              colExpr[c] = diff > 0 ? '$wrapP + $diff' : '$wrapP - ${-diff}';
              colEval[c] = (i) => '${pi[i] + diff}';
              if (kind == 3) colEvalDbl[c] = (i) => (pi[i] + diff).toDouble();
              colUsesIdx[c] = colUsesIdx[p];
              matchedDerived = true;
              break;
            }
            final sum = ci[0] + pi[0];
            var okSum = true;
            for (var i = 1; okSum && i < m; i++) {
              if (ci[i] + pi[i] != sum) okSum = false;
            }
            if (okSum) {
              colExpr[c] = '$sum - $wrapP';
              colEval[c] = (i) => '${sum - pi[i]}';
              if (kind == 3) colEvalDbl[c] = (i) => (sum - pi[i]).toDouble();
              colUsesIdx[c] = colUsesIdx[p];
              matchedDerived = true;
              break;
            }
          }
          // Dynamic template coefficient offset (`w * (a + 0.0264)`): require
          // exact IEEE-754 double round-trip equality for every iteration so
          // expressions like `0.55 + 0.025` never drift across rounding boundaries.
          if (isDartTemplate && kind == 3 && colKinds[p] == 3 && colDblVals[c] != null && colEvalDbl[p] != null) {
            final cd = colDblVals[c]!;
            final pEvalDbl = colEvalDbl[p]!;
            final rawDiff = cd[0] - pEvalDbl(0);
            final add = rawDiff >= 0;
            final diffLit = fmtCoeff(rawDiff.abs());
            final parsedDiff = double.tryParse(diffLit);
            var okDiff = parsedDiff != null && parsedDiff.isFinite;
            for (var i = 0; okDiff && i < m; i++) {
              final computed = add ? (pEvalDbl(i) + parsedDiff!) : (pEvalDbl(i) - parsedDiff!);
              if (computed != cd[i]) okDiff = false;
            }
            if (okDiff) {
              final pExpr = colExpr[p]!;
              final wrapP = identRx.hasMatch(pExpr) ? pExpr : '($pExpr)';
              final step = parsedDiff!;
              colExpr[c] = add ? '($wrapP + $diffLit)' : '($wrapP - $diffLit)';
              colEval[c] = (i) => fmtCoeff(add ? (pEvalDbl(i) + step) : (pEvalDbl(i) - step));
              colEvalDbl[c] = (i) => add ? (pEvalDbl(i) + step) : (pEvalDbl(i) - step);
              colUsesIdx[c] = colUsesIdx[p];
              matchedDerived = true;
              break;
            }
          }
        }
        if (matchedDerived) continue;

        // 5. Independent data slot.
        if (dataCols.length >= 5 || dataCols.length >= freeBinders.length) return null;
        final binder = freeBinders[dataCols.length];
        dataCols.add(c);
        colExpr[c] = binder;
        colEval[c] = (i) => vals[i];
        if (colDblVals[c] != null) {
          final cd = colDblVals[c]!;
          colEvalDbl[c] = (i) => cd[i];
        }
      }

      // Build the loop body template.
      bool hasBalancedOuterParens(String s) {
        if (!s.startsWith('(') || !s.endsWith(')')) return false;
        var depth = 0;
        for (var i = 0; i < s.length; i++) {
          final cu = s.codeUnitAt(i);
          if (cu == 0x28) {
            depth++;
          } else if (cu == 0x29) {
            depth--;
            if (depth == 0 && i < s.length - 1) return false;
          }
        }
        return depth == 0;
      }

      final bodyBuf = StringBuffer("'");
      for (var c = 0; c < mergedStatics.length; c++) {
        bodyBuf.write(escStatic(mergedStatics[c]));
        if (c < colExpr.length) {
          final expr = colExpr[c]!;
          if (colKinds[c] == 3) {
            // Already inside `${(w * <SLOT>).toStringAsFixed(2)}`! Parenthesize
            // any non-atomic expression (`+`, `-`, `%`, `~/`, etc.) so `*` binds
            // to the entire coefficient.
            final needsParens = !identRx.hasMatch(expr) && !hasBalancedOuterParens(expr);
            bodyBuf.write(needsParens ? '($expr)' : expr);
          } else {
            final nextStatic = escStatic(mergedStatics[c + 1]);
            final needsBraces =
                !identRx.hasMatch(expr) || (nextStatic.isNotEmpty && RegExp(r'^[A-Za-z0-9_]').hasMatch(nextStatic));
            bodyBuf.write(needsBraces ? '\${$expr}' : '\$$expr');
          }
        }
      }
      bodyBuf.write("'");

      final usesIndex = colUsesIdx.any((u) => u);
      String loopCode;
      if (dataCols.isEmpty) {
        loopCode = '[for (var $idxVar = 0; $idxVar < $m; $idxVar++) $bodyBuf].join()';
      } else {
        String litFor(int colIdx, int rowIdx) {
          final raw = colVals[colIdx][rowIdx];
          if (colIntVals[colIdx] != null) return raw;
          if (colKinds[colIdx] == 3 && colDblVals[colIdx] != null) return raw;
          if (colDblVals[colIdx] != null && colDblVals[colIdx]![rowIdx].toString() == raw) return raw;
          return isDartTemplate ? "'$raw'" : "'${_escapeDartSingleQuoted(raw)}'";
        }

        final rows = <String>[
          for (var i = 0; i < m; i++)
            dataCols.length == 1
                ? litFor(dataCols.single, i)
                : '(${[for (final c in dataCols) litFor(c, i)].join(', ')})',
        ];
        final pattern = dataCols.length == 1
            ? colExpr[dataCols.single]!
            : '(${[for (final c in dataCols) colExpr[c]!].join(', ')})';
        if (usesIndex) {
          loopCode = '[for (final ($idxVar, $pattern) in const [${rows.join(', ')}].indexed) $bodyBuf].join()';
        } else {
          loopCode = '[for (final $pattern in const [${rows.join(', ')}]) $bodyBuf].join()';
        }
      }

      // Runtime byte-for-byte / exact IEEE-754 double verification.
      final originalSlice = rawEls.join();
      if (!isDartTemplate) {
        final check = StringBuffer();
        for (var i = 0; i < m; i++) {
          for (var c = 0; c < mergedStatics.length; c++) {
            check.write(mergedStatics[c]);
            if (c < colEval.length) {
              check.write(colEval[c]!(i));
            }
          }
        }
        if (check.toString() != originalSlice) return null;
      } else {
        for (var i = 0; i < m; i++) {
          for (var c = 0; c < colVals.length; c++) {
            if (colKinds[c] == 3) {
              if (colDblVals[c] == null || colEvalDbl[c] == null || colEvalDbl[c]!(i) != colDblVals[c]![i]) {
                return null;
              }
            } else if (colEval[c]!(i) != colVals[c][i]) {
              return null;
            }
          }
        }
      }

      if (originalSlice.length - (loopCode.length + 3) < 60) return null;
      return (expr: '\${$loopCode}', usesSvgNum: runUsesSvgNum);
    }

    // Recursively collects non-overlapping `(start, end, replacement)` edits.
    final edits = <({int start, int end, String replacement})>[];
    void scanContainer(int start, int end) {
      final sibs = parseSiblings(input, start, end);
      if (sibs.isEmpty) return;

      bool isRunCandidate(({String tag, int start, int end, int innerStart, int innerEnd, bool selfClosing}) el) {
        if (leafRunTags.contains(el.tag) && el.selfClosing) return true;
        if (groupRunTags.contains(el.tag) && !el.selfClosing && el.end - el.start <= 800) {
          final slice = input.substring(el.start, el.end).toLowerCase();
          for (final bad in skipContainerTags) {
            if (slice.contains('<$bad')) return false;
          }
          return true;
        }
        return false;
      }

      var idx = 0;
      while (idx < sibs.length) {
        final el = sibs[idx];
        if (skipContainerTags.contains(el.tag)) {
          idx++;
          continue;
        }
        if (isRunCandidate(el)) {
          // Try extending a contiguous run of elements sharing the exact same skeleton.
          final raw0 = input.substring(el.start, el.end);
          final tok0 = tokenizeEl(raw0);
          if (tok0 != null) {
            final runRaws = <String>[raw0];
            final runToks = [tok0];
            var endIdx = idx + 1;
            while (endIdx < sibs.length) {
              final next = sibs[endIdx];
              if (next.start != sibs[endIdx - 1].end || next.tag != el.tag || !isRunCandidate(next)) break;
              final rawN = input.substring(next.start, next.end);
              final tokN = tokenizeEl(rawN);
              if (tokN == null ||
                  tokN.statics.length != tok0.statics.length ||
                  tokN.slots.length != tok0.slots.length) {
                break;
              }
              var sameSk = true;
              for (var k = 0; sameSk && k < tok0.statics.length; k++) {
                if (tokN.statics[k] != tok0.statics[k]) sameSk = false;
              }
              for (var k = 0; sameSk && k < tok0.slots.length; k++) {
                if (tokN.slots[k].kind != tok0.slots[k].kind) sameSk = false;
              }
              if (!sameSk) break;
              runRaws.add(rawN);
              runToks.add(tokN);
              endIdx++;
            }
            if (runRaws.length >= 4) {
              final synth = synthesizeRun(runRaws, runToks);
              if (synth != null) {
                edits.add((start: el.start, end: sibs[endIdx - 1].end, replacement: synth.expr));
                if (synth.usesSvgNum) anyUsedSvgNum = true;
                idx = endIdx;
                continue;
              }
            }
          }
        }
        // Not consumed by a sibling run: recurse into `<svg>` / `<g>` bodies.
        if (!el.selfClosing && recurseContainerTags.contains(el.tag) && el.innerStart >= 0 && el.innerEnd > el.innerStart) {
          scanContainer(el.innerStart, el.innerEnd);
        }
        idx++;
      }
    }

    scanContainer(0, input.length);
    if (edits.isEmpty) return null;

    edits.sort((a, b) => a.start.compareTo(b.start));
    final out = StringBuffer("'");
    var cursor = 0;
    for (final e in edits) {
      if (e.start > cursor) out.write(escStatic(input.substring(cursor, e.start)));
      out.write(e.replacement);
      cursor = e.end;
    }
    if (cursor < input.length) out.write(escStatic(input.substring(cursor)));
    out.write("'");
    final expr = out.toString();
    final baselineLen = isDartTemplate ? input.length + 2 : _safeRaw(input).length;
    if (baselineLen - expr.length < 80) return null;
    return (expr: expr, usesSvgNum: anyUsedSvgNum);
  }

  /// Factors SVG declarations into:
  /// 1. Cross-SVG shared `const _svgChunk*` pieces for groups of `>= 2` SVGs
  ///    sharing an identical XML attribute skeleton (all remain `const String`),
  /// 2. Intra-SVG repeated-element loops (`final <name> = '...${[for (...)].join()}...';`)
  ///    for SVGs not referenced inside any `const` context, and
  /// 3. Intra-SVG `const _svgChunk*` sharing for `const`-required SVGs containing
  ///    repeated sibling primitives.
  /// Every declaration evaluates byte-for-byte identically at runtime.
  static List<String> _factorSvgTemplates(
    List<(String name, String markup)> svgs,
    Set<String> taken, {
    Set<String> constRequired = const {},
    bool allowLoops = true,
  }) {
    if (svgs.isEmpty) return const [];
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
    final isFinalByIndex = <int>{};

    // Pass 1: Cross-SVG identical-skeleton factoring (`>= 2` SVGs, keeps `const`).
    if (svgs.length >= 2) {
      final parsed = [for (final (_, markup) in svgs) _splitSvgAttrSlots(markup)];
      final bySkeleton = <String, List<int>>{};
      for (var i = 0; i < svgs.length; i++) {
        final (chunks, vals) = parsed[i];
        if (vals.isEmpty) continue;
        final sk = chunks.join('\u0000');
        bySkeleton.putIfAbsent(sk, () => []).add(i);
      }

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
            newChunkDeclChars += 'const $nm = ${_safeRaw(part)};\n'.length;
          }
        }
        if (sharedCount == 0) continue;

        String buildExpr(int svgIndex) {
          final vals = parsed[svgIndex].$2;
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
          beforeChars += 'const $name = ${_safeRaw(markup)};\n'.length;
          final expr = buildExpr(idx);
          candidateExprs[idx] = expr;
          afterChars += 'const $name = $expr;\n'.length;
        }
        if (beforeChars - afterChars < 240) continue;

        final committedMap = <String, String>{};
        for (final MapEntry(key: partText, value: trialName) in pendingNames.entries) {
          final realName = claimChunk();
          chunkNameByText[partText] = realName;
          committedMap[trialName] = realName;
          chunkDecls.add('const $realName = ${_raw(partText)};');
        }
        assert(committedMap.entries.every((e) => e.key == e.value));
        exprByIndex.addAll(candidateExprs);
      }
    }

    // Pass 2: Intra-SVG repeated-element loop factoring for non-const SVGs.
    var svgNumName = '_svgNum';
    if (localTaken.contains(svgNumName)) {
      for (var n = 2;; n++) {
        final cand = '_svgNum$n';
        if (!localTaken.contains(cand)) {
          svgNumName = cand;
          break;
        }
      }
    }
    var usesSvgNumHelper = false;
    final constFallbackIndices = <int>[];
    for (var i = 0; i < svgs.length; i++) {
      if (exprByIndex.containsKey(i)) continue;
      final (name, markup) = svgs[i];
      if (!allowLoops || constRequired.contains(name)) {
        if (allowLoops) constFallbackIndices.add(i);
        continue;
      }
      final looped = _factorSvgLoops(markup, svgNumName: svgNumName);
      if (looped != null) {
        exprByIndex[i] = looped.expr;
        isFinalByIndex.add(i);
        if (looped.usesSvgNum) usesSvgNumHelper = true;
      }
    }

    // Pass 3: Const-safe intra-SVG repeated-element chunk sharing (e.g. sun rays
    // inside SVGs referenced by `const` data lists). Merges invariant numbers
    // within runs of `>= 4` contiguous sibling leaf elements before counting.
    if (constFallbackIndices.isNotEmpty) {
      final elemRx = RegExp(r'<(?:path|ellipse|rect|circle|line|polygon|polyline)\b[^>]*/>');
      final numRx = RegExp(r'-?(?:\d+\.\d+|\d+)');
      final partCounts = <String, int>{};
      for (final idx in constFallbackIndices) {
        final markup = svgs[idx].$2;
        final matches = elemRx.allMatches(markup).toList();
        if (matches.length < 4) continue;
        final tokenized = matches.map((m) {
          final tag = m[0]!;
          final statics = <String>[];
          final nums = <String>[];
          var pos = 0;
          for (final nm in numRx.allMatches(tag)) {
            statics.add(tag.substring(pos, nm.start));
            nums.add(nm[0]!);
            pos = nm.end;
          }
          statics.add(tag.substring(pos));
          return (start: m.start, end: m.end, statics: statics, nums: nums);
        }).toList();

        var i = 0;
        while (i < tokenized.length) {
          final t0 = tokenized[i];
          var j = i + 1;
          while (j < tokenized.length &&
              tokenized[j].start == tokenized[j - 1].end &&
              tokenized[j].statics.length == t0.statics.length &&
              tokenized[j].nums.length == t0.nums.length) {
            var same = true;
            for (var k = 0; same && k < t0.statics.length; k++) {
              if (tokenized[j].statics[k] != t0.statics[k]) same = false;
            }
            if (!same) break;
            j++;
          }
          final runLen = j - i;
          if (runLen >= 4) {
            final merged = <String>[];
            final sb = StringBuffer();
            for (var s = 0; s < t0.nums.length; s++) {
              sb.write(t0.statics[s]);
              final v0 = t0.nums[s];
              var constant = true;
              for (var r = i + 1; constant && r < j; r++) {
                if (tokenized[r].nums[s] != v0) constant = false;
              }
              if (constant) {
                sb.write(v0);
              } else {
                merged.add(sb.toString());
                sb.clear();
              }
            }
            sb.write(t0.statics.last);
            merged.add(sb.toString());
            if (merged.length >= 2) {
              final sep = '${merged.last}${merged.first}';
              if (sep.length >= 24) {
                partCounts[sep] = (partCounts[sep] ?? 0) + (runLen - 1);
              }
            }
            for (final seg in merged) {
              if (seg.length >= 24) partCounts[seg] = (partCounts[seg] ?? 0) + runLen;
            }
          }
          i = j;
        }
      }
      final hotParts = [
        for (final e in partCounts.entries)
          if (e.value >= 4) e.key,
      ]..sort((a, b) => (b.length * partCounts[b]!).compareTo(a.length * partCounts[a]!));

      final committedPass3 = <String>[];
      for (final part in hotParts) {
        // Skip substrings already covered by a longer committed separator chunk.
        if (committedPass3.any((longer) => longer.contains(part))) continue;
        final count = partCounts[part]!;
        final estNameLen = 12;
        final existing = chunkNameByText[part];
        final declCost = existing == null ? 'const _svgChunkA = ${_raw(part)};\n'.length : 0;
        final netGain = count * (part.length - estNameLen) - declCost;
        if (netGain < 160) continue;
        final chunkName = existing ?? claimChunk();
        if (existing == null) {
          chunkNameByText[part] = chunkName;
          chunkDecls.add('const $chunkName = ${_raw(part)};');
        }
        committedPass3.add(part);
      }

      if (chunkNameByText.isNotEmpty) {
        final activeChunks = chunkNameByText.entries.toList()..sort((a, b) => b.key.length.compareTo(a.key.length));
        for (final idx in constFallbackIndices) {
          final markup = svgs[idx].$2;
          // Partition markup by longest matching committed chunk occurrences.
          final segs = <(bool, String)>[];
          var pos = 0;
          var replacedAny = false;
          while (pos < markup.length) {
            var bestAt = -1;
            MapEntry<String, String>? bestEntry;
            for (final entry in activeChunks) {
              final at = markup.indexOf(entry.key, pos);
              if (at < 0) continue;
              if (bestAt < 0 || at < bestAt || (at == bestAt && entry.key.length > bestEntry!.key.length)) {
                bestAt = at;
                bestEntry = entry;
              }
            }
            if (bestAt < 0 || bestEntry == null) {
              segs.add((false, _escapeDartSingleQuoted(markup.substring(pos))));
              break;
            }
            if (bestAt > pos) {
              segs.add((false, _escapeDartSingleQuoted(markup.substring(pos, bestAt))));
            }
            segs.add((true, bestEntry.value));
            pos = bestAt + bestEntry.key.length;
            replacedAny = true;
          }
          if (!replacedAny) continue;
          final out = StringBuffer("'");
          for (var s = 0; s < segs.length; s++) {
            final (isRef, text) = segs[s];
            if (!isRef) {
              out.write(text);
            } else {
              final nextLit = (s + 1 < segs.length && !segs[s + 1].$1) ? segs[s + 1].$2 : '';
              final needsBraces = nextLit.isNotEmpty && RegExp(r'^[A-Za-z0-9_]').hasMatch(nextLit);
              out.write(needsBraces ? '\${$text}' : '\$$text');
            }
          }
          out.write("'");
          final expr = out.toString();
          if (expr.length + 20 < _safeRaw(markup).length) {
            exprByIndex[idx] = expr;
          }
        }
      }
    }

    if (usesSvgNumHelper) localTaken.add(svgNumName);
    final usedChunkNames = <String>{};
    if (chunkDecls.isNotEmpty) {
      final allExprs = exprByIndex.values.join('\n');
      for (final name in chunkNameByText.values) {
        if (RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(allExprs)) {
          usedChunkNames.add(name);
        }
      }
    }
    final liveChunkDecls = [
      for (final d in chunkDecls)
        if (RegExp(r'^const (_svgChunk[A-Za-z0-9_]*)\b').firstMatch(d)?[1] case final nm?
            when usedChunkNames.contains(nm))
          d,
    ];
    return [
      if (usesSvgNumHelper) "String $svgNumName(int v, int d) => v % d == 0 ? '\${v ~/ d}' : '\${v / d}';",
      ...liveChunkDecls,
      for (var i = 0; i < svgs.length; i++)
        '${isFinalByIndex.contains(i) ? 'final' : 'const'} ${svgs[i].$1} = ${exprByIndex[i] ?? _safeRaw(svgs[i].$2)};',
    ];
  }

  /// Whether the file last rendered imports `css_states.dart` / `css_box/states.dart`.
  bool importsCssStates = false;

  /// Exported names that survived dead-style pruning in the last [renderFile].
  Set<String>? _liveDeclaredNames;

  /// Top-level `const` style declarations lowered to `final ...copyWith(...)`.
  final Set<String> _finalizedConstNames = {};

  bool _isLiveDecl(String name) => _liveDeclaredNames == null || _liveDeclaredNames!.contains(name);

  static final _constDeclNameRx = RegExp(r'^const\s+(?:[A-Za-z_]\w*\s+)?([A-Za-z_]\w*)\s*=');
  static final _finalDeclNameRx = RegExp(r'^final\s+(?:[A-Za-z_]\w*\s+)?([A-Za-z_]\w*)\s*=');
  static final _fnDeclNameRx = RegExp(r'^[A-Za-z_][\w<>?,\s]*\s+([A-Za-z_]\w*)\s*\(');
  static final _wordIdentRx = RegExp(r'(?<!\.)\b([A-Za-z_]\w*)\b');

  static int _estFormattedLines(String decl) {
    if (decl.length <= 120 && !decl.contains('\n')) return 1;
    return 2 + ','.allMatches(decl).length;
  }

  static String _reconstConstArg(String v) {
    final s = v.trim();
    if (s.startsWith('const ')) return s;
    if (s.startsWith('[') || s.startsWith('{') || RegExp(r'^<[^>]+>[\[\{]').hasMatch(s)) {
      return 'const $s';
    }
    if (RegExp(r'^(?:[A-Z][A-Za-z0-9_]*(?:\.[a-z][A-Za-z0-9_]*)?|\.[a-z][A-Za-z0-9_]*)\s*\(').hasMatch(s)) {
      return 'const $s';
    }
    return s;
  }

  static const _tsCopyWithKeys = {
    'color',
    'backgroundColor',
    'fontSize',
    'fontWeight',
    'fontStyle',
    'letterSpacing',
    'wordSpacing',
    'textBaseline',
    'height',
    'leadingDistribution',
    'shadows',
    'fontFeatures',
    'fontVariations',
    'decoration',
    'decorationColor',
    'decorationStyle',
    'decorationThickness',
    'overflow',
    'inherit',
  };

  static const _bdCopyWithKeys = {
    'color',
    'image',
    'border',
    'borderRadius',
    'boxShadow',
    'gradient',
    'backgroundBlendMode',
  };

  /// Factors non-const-required near-duplicate `const TextStyle(...)` and
  /// `const BoxDecoration(...)` declarations into `final foo = base.copyWith(...)`
  /// whenever doing so saves >= 2 formatted lines while keeping every
  /// [constRequired] style strictly `const`.
  static ({
    List<String> constDecls,
    List<String> extraBases,
    List<String> derivedFinals,
    Set<String> finalizedNames,
  })
  _factorConstDeclsCopyWith(
    List<String> constDecls,
    Set<String> taken, {
    required Set<String> constRequired,
  }) {
    if (constDecls.length < 2) {
      return (constDecls: constDecls, extraBases: const [], derivedFinals: const [], finalizedNames: const {});
    }
    final headRx = RegExp(r'^const\s+([A-Za-z_]\w*)\s*=\s*(TextStyle|BoxDecoration)\(([\s\S]+)\);$');
    final parsed =
        <
          int,
          ({
            String name,
            String ctor,
            List<(String, String)> args,
            Map<String, String> map,
            String decl,
          })
        >{};

    for (var i = 0; i < constDecls.length; i++) {
      final raw = constDecls[i].trim();
      final m = headRx.firstMatch(raw);
      if (m == null) continue;
      final args = _splitNamedArgs(m[3]!);
      final ctor = m[2]!;
      if (args == null || args.length < (ctor == 'BoxDecoration' ? 2 : 3)) continue;
      final map = <String, String>{for (final (k, v) in args) k: _stripConstOutsideStrings(v)};
      parsed[i] = (name: m[1]!, ctor: ctor, args: args, map: map, decl: raw);
    }
    if (parsed.length < 2) {
      return (constDecls: constDecls, extraBases: const [], derivedFinals: const [], finalizedNames: const {});
    }

    final localTaken = <String>{
      ...taken,
      for (final d in constDecls)
        for (final m in _wordIdentRx.allMatches(stripDartStringsAndComments(d))) m[1]!,
    };
    String claimPrivateBase(String seed) {
      var cand = '_${seed}Base';
      if (localTaken.add(cand)) return cand;
      for (var n = 2; ; n++) {
        cand = '_${seed}Base$n';
        if (localTaken.add(cand)) return cand;
      }
    }

    final converted = <int, String>{};
    final pinnedConst = <int>{};
    final extraBases = <String>[];
    final finalizedNames = <String>{};

    void processGroup(List<int> indices, String ctor, Set<String> allowedKeys, int minSharedArgs) {
      final active = [for (final idx in indices) if (!converted.containsKey(idx)) idx];
      if (active.length < 2) return;

      // Step 1: Try reusing an existing member as a const base (preferring one
      // already const-required or with the fewest named arguments).
      final baseOrder = [...active]..sort((a, b) {
        final aReq = constRequired.contains(parsed[a]!.name) ? 0 : 1;
        final bReq = constRequired.contains(parsed[b]!.name) ? 0 : 1;
        if (aReq != bReq) return aReq.compareTo(bReq);
        return parsed[a]!.args.length.compareTo(parsed[b]!.args.length);
      });
      for (final bIdx in baseOrder) {
        if (converted.containsKey(bIdx)) continue;
        final base = parsed[bIdx]!;
        final derived = <(int, String)>[];
        for (final dIdx in active) {
          if (dIdx == bIdx || converted.containsKey(dIdx) || pinnedConst.contains(dIdx)) continue;
          final cand = parsed[dIdx]!;
          if (constRequired.contains(cand.name)) continue;
          // Every key in base must exist in cand (copyWith cannot reset to null).
          var ok = true;
          for (final bk in base.map.keys) {
            if (!cand.map.containsKey(bk)) {
              ok = false;
              break;
            }
          }
          if (!ok) continue;
          final diff = <String>[];
          for (final (k, _) in cand.args) {
            final cv = cand.map[k]!;
            if (base.map[k] == cv) continue;
            if (!allowedKeys.contains(k) || _unsafeCopyOverride(base.map[k], cv)) {
              ok = false;
              break;
            }
            diff.add('$k: ${_reconstConstArg(cv)}');
          }
          if (!ok || diff.isEmpty) continue;
          final outDecl = 'final ${cand.name} = ${base.name}.copyWith(${diff.join(', ')});';
          if (_estFormattedLines(cand.decl) - _estFormattedLines(outDecl) >= 2) {
            derived.add((dIdx, outDecl));
          }
        }
        if (derived.isNotEmpty) {
          pinnedConst.add(bIdx);
          for (final (dIdx, outDecl) in derived) {
            converted[dIdx] = outDecl;
            finalizedNames.add(parsed[dIdx]!.name);
          }
        }
      }

      // Step 2: Synthesize a private const base for remaining non-const members
      // sharing a large common property subset.
      final rem = [
        for (final idx in active)
          if (!converted.containsKey(idx) && !pinnedConst.contains(idx) && !constRequired.contains(parsed[idx]!.name))
            idx,
      ];
      if (rem.length < 2) return;
      final first = parsed[rem.first]!;
      final shared = <(String, String)>[];
      for (final (k, _) in first.args) {
        final v0 = first.map[k]!;
        if (rem.skip(1).every((idx) => parsed[idx]!.map[k] == v0)) {
          shared.add((k, v0));
        }
      }
      if (shared.length < minSharedArgs) return;
      final sharedMap = {for (final (k, v) in shared) k: v};
      final baseArgsCode = [for (final (k, v) in shared) '$k: $v'].join(', ');
      if (baseArgsCode.length < 45) return;

      final trialBaseName = '_${first.name}Base';
      final trialBaseDecl = 'const $trialBaseName = $ctor($baseArgsCode);';
      var beforeLines = 0;
      var afterLines = _estFormattedLines(trialBaseDecl);
      final pending = <(int, String)>[];
      for (final idx in rem) {
        final m = parsed[idx]!;
        var ok = true;
        final diff = <String>[];
        for (final (k, _) in m.args) {
          final mv = m.map[k]!;
          if (sharedMap[k] == mv) continue;
          if (!allowedKeys.contains(k) || mv == 'null') {
            ok = false;
            break;
          }
          diff.add('$k: ${_reconstConstArg(mv)}');
        }
        if (!ok || diff.isEmpty) return;
        final trialDecl = 'final ${m.name} = $trialBaseName.copyWith(${diff.join(', ')});';
        beforeLines += _estFormattedLines(m.decl);
        afterLines += _estFormattedLines(trialDecl);
        pending.add((idx, diff.join(', ')));
      }
      if (beforeLines - afterLines < 2) return;

      final baseName = claimPrivateBase(first.name);
      extraBases.add('const $baseName = $ctor($baseArgsCode);');
      for (final (idx, diffCode) in pending) {
        final m = parsed[idx]!;
        converted[idx] = 'final ${m.name} = $baseName.copyWith($diffCode);';
        finalizedNames.add(m.name);
      }
    }

    // Pass 1 (Wave 21): Greedy family-base `TextStyle.copyWith` factoring —
    // group non-`constRequired` TextStyles by `(fontFamily, package)`, synthesize
    // a dominant private `const _<family>Base` over the majority key subset (or
    // all-common keys), and immediately derive every compatible style in the
    // family from existing/synthesized bases before falling back to strict
    // 5-tuple grouping. Keeps every `constRequired` style strictly `const`.
    final synthTsBases = <({String name, String? fam, String? pkg, Map<String, String> map})>[];

    bool tryDeriveFromSynthBase(int idx, ({String name, String? fam, String? pkg, Map<String, String> map}) base) {
      if (converted.containsKey(idx) || pinnedConst.contains(idx)) return false;
      final cand = parsed[idx]!;
      if (constRequired.contains(cand.name)) return false;
      if (cand.map['fontFamily'] != base.fam || cand.map['package'] != base.pkg) return false;
      for (final bk in base.map.keys) {
        if (!cand.map.containsKey(bk) || cand.map[bk] == 'null') return false;
      }
      final diff = <String>[];
      for (final (k, _) in cand.args) {
        final cv = cand.map[k]!;
        if (base.map[k] == cv) continue;
        if (!_tsCopyWithKeys.contains(k) || _unsafeCopyOverride(base.map[k], cv)) return false;
        diff.add('$k: ${_reconstConstArg(cv)}');
      }
      if (diff.isEmpty) {
        // Exact match with base — reuse base directly as `const`!
        return false;
      }
      final outDecl = 'final ${cand.name} = ${base.name}.copyWith(${diff.join(', ')});';
      if (_estFormattedLines(cand.decl) - _estFormattedLines(outDecl) < 1) return false;
      converted[idx] = outDecl;
      finalizedNames.add(cand.name);
      return true;
    }

    void processFamilyGroup(List<int> indices) {
      for (var round = 0; round < 4; round++) {
        // First reuse any already-synthesized family base for stragglers.
        for (final idx in indices) {
          if (converted.containsKey(idx) || pinnedConst.contains(idx)) continue;
          for (final b in synthTsBases) {
            if (tryDeriveFromSynthBase(idx, b)) break;
          }
        }
        final rem = [
          for (final idx in indices)
            if (!converted.containsKey(idx) && !pinnedConst.contains(idx) && !constRequired.contains(parsed[idx]!.name))
              idx,
        ];
        if (rem.length < 2) return;

        // Compute per-key presence & mode value across `rem`.
        final keyFreq = <String, int>{};
        final keyValFreq = <String, Map<String, int>>{};
        final keyOrder = <String>[];
        for (final idx in rem) {
          final m = parsed[idx]!;
          for (final (k, _) in m.args) {
            final v = m.map[k]!;
            if (v == 'null') continue;
            if (k != 'package' && k != 'fontFamily' && !_tsCopyWithKeys.contains(k)) continue;
            if (!keyFreq.containsKey(k)) keyOrder.add(k);
            keyFreq[k] = (keyFreq[k] ?? 0) + 1;
            final vf = keyValFreq.putIfAbsent(k, () => {});
            vf[v] = (vf[v] ?? 0) + 1;
          }
        }
        // Build candidate key sets: first keys present in >= 65% of `rem`,
        // falling back to keys present in 100% of `rem`.
        List<int> bestPendingIdx = const [];
        List<(int, String)> bestPending = const [];
        List<(String, String)> bestBaseArgs = const [];
        Map<String, String> bestBaseMap = const {};
        var bestSavings = 1;

        for (final minRatio in const [0.65, 1.0]) {
          final minPres = math.max(2, (rem.length * minRatio).ceil());
          final chosenKeys = <String>[];
          for (final k in keyOrder) {
            if ((keyFreq[k] ?? 0) < minPres) continue;
            if ((k == 'package' || k == 'fontFamily') && keyFreq[k] != rem.length) continue;
            chosenKeys.add(k);
          }
          if (chosenKeys.length < 2) continue;
          final sub = [
            for (final idx in rem)
              if (chosenKeys.every((k) => parsed[idx]!.map.containsKey(k) && parsed[idx]!.map[k] != 'null')) idx,
          ];
          if (sub.length < 2) continue;
          final baseArgs = <(String, String)>[];
          final baseMap = <String, String>{};
          for (final k in chosenKeys) {
            final freq = <String, int>{};
            for (final idx in sub) {
              final v = parsed[idx]!.map[k]!;
              freq[v] = (freq[v] ?? 0) + 1;
            }
            String? modeV;
            var modeC = 0;
            for (final e in freq.entries) {
              if (e.value > modeC) {
                modeC = e.value;
                modeV = e.key;
              }
            }
            if (modeV == null) continue;
            if ((k == 'package' || k == 'fontFamily') && freq.length != 1) continue;
            if (modeC < 2) continue;
            baseArgs.add((k, modeV));
            baseMap[k] = modeV;
          }
          if (baseArgs.length < 2) continue;
          final baseArgsCode = [for (final (k, v) in baseArgs) '$k: $v'].join(', ');
          if (baseArgsCode.length < 28) continue;

          final trialBaseName = '_${parsed[sub.first]!.name}Base';
          final trialBaseDecl = 'const $trialBaseName = TextStyle($baseArgsCode);';
          var beforeLines = 0;
          var afterLines = _estFormattedLines(trialBaseDecl);
          final pending = <(int, String)>[];
          final pendingIdx = <int>[];
          for (final idx in rem) {
            final m = parsed[idx]!;
            if (!baseMap.keys.every((bk) => m.map.containsKey(bk) && m.map[bk] != 'null')) continue;
            var ok = true;
            final diff = <String>[];
            for (final (k, _) in m.args) {
              final mv = m.map[k]!;
              if (baseMap[k] == mv) continue;
              if (!_tsCopyWithKeys.contains(k) || _unsafeCopyOverride(baseMap[k], mv)) {
                ok = false;
                break;
              }
              diff.add('$k: ${_reconstConstArg(mv)}');
            }
            if (!ok || diff.isEmpty) continue;
            final trialDecl = 'final ${m.name} = $trialBaseName.copyWith(${diff.join(', ')});';
            final bL = _estFormattedLines(m.decl);
            final aL = _estFormattedLines(trialDecl);
            if (aL >= bL) continue;
            beforeLines += bL;
            afterLines += aL;
            pending.add((idx, diff.join(', ')));
            pendingIdx.add(idx);
          }
          final savings = beforeLines - afterLines;
          if (pending.length >= 2 && savings > bestSavings) {
            bestSavings = savings;
            bestPending = pending;
            bestPendingIdx = pendingIdx;
            bestBaseArgs = baseArgs;
            bestBaseMap = baseMap;
          }
        }
        if (bestPending.length < 2) break;
        final seed = parsed[bestPendingIdx.first]!.name;
        final baseName = claimPrivateBase(seed);
        final baseArgsCode = [for (final (k, v) in bestBaseArgs) '$k: $v'].join(', ');
        extraBases.add('const $baseName = TextStyle($baseArgsCode);');
        synthTsBases.add((
          name: baseName,
          fam: parsed[bestPendingIdx.first]!.map['fontFamily'],
          pkg: parsed[bestPendingIdx.first]!.map['package'],
          map: bestBaseMap,
        ));
        for (final (idx, diffCode) in bestPending) {
          final m = parsed[idx]!;
          converted[idx] = 'final ${m.name} = $baseName.copyWith($diffCode);';
          finalizedNames.add(m.name);
        }
      }
    }

    // Group TextStyles by `(fontFamily, package)` first for compact family bases.
    final tsFamGroups = <String, List<int>>{};
    for (final entry in parsed.entries) {
      if (entry.value.ctor != 'TextStyle') continue;
      final m = entry.value.map;
      final famPkg = '${m['fontFamily'] ?? ''}|${m['package'] ?? ''}';
      tsFamGroups.putIfAbsent(famPkg, () => []).add(entry.key);
    }
    for (final indices in tsFamGroups.values) {
      processFamilyGroup(indices);
    }

    // Pass 2: Fall back to strict 5-tuple grouping for any leftovers (e.g.
    // reusing a `constRequired` style as a base for a single leftover style).
    final tsGroups = <String, List<int>>{};
    for (final entry in parsed.entries) {
      if (entry.value.ctor != 'TextStyle') continue;
      if (converted.containsKey(entry.key)) continue;
      final m = entry.value.map;
      final coreHits =
          (m.containsKey('fontFamily') ? 1 : 0) +
          (m.containsKey('fontSize') ? 1 : 0) +
          (m.containsKey('fontWeight') ? 1 : 0) +
          (m.containsKey('height') ? 1 : 0);
      if (coreHits < 2) continue;
      final sig =
          '${m['fontFamily'] ?? ''}|${m['package'] ?? ''}|${m['fontSize'] ?? ''}|${m['fontWeight'] ?? ''}|${m['height'] ?? ''}';
      tsGroups.putIfAbsent(sig, () => []).add(entry.key);
    }
    for (final indices in tsGroups.values) {
      processGroup(indices, 'TextStyle', _tsCopyWithKeys, 3);
    }

    // Group BoxDecorations sharing shape (`borderRadius` + border/shadow/gradient).
    final bdStrict = <String, List<int>>{};
    final bdShadow = <String, List<int>>{};
    final bdBorder = <String, List<int>>{};
    final bdGradient = <String, List<int>>{};
    for (final entry in parsed.entries) {
      if (entry.value.ctor != 'BoxDecoration') continue;
      final m = entry.value.map;
      final shape = m['shape'] ?? '';
      final rad = m['borderRadius'] ?? '';
      final hasHeavy = m.containsKey('border') || m.containsKey('boxShadow') || m.containsKey('gradient');
      if (!hasHeavy) continue;
      final strictKey = '$shape|$rad|${m['border'] ?? ''}|${m['boxShadow'] ?? ''}|${m['gradient'] ?? ''}';
      bdStrict.putIfAbsent(strictKey, () => []).add(entry.key);
      if (m.containsKey('boxShadow')) {
        bdShadow.putIfAbsent('$shape|$rad|${m['boxShadow']!}', () => []).add(entry.key);
      }
      if (m.containsKey('border') && rad.isNotEmpty) {
        bdBorder.putIfAbsent('$shape|$rad|${m['border']!}', () => []).add(entry.key);
      }
      if (m.containsKey('gradient')) {
        bdGradient.putIfAbsent('$shape|$rad|${m['gradient']!}', () => []).add(entry.key);
      }
    }
    for (final indices in bdStrict.values) {
      processGroup(indices, 'BoxDecoration', _bdCopyWithKeys, 2);
    }
    for (final indices in bdShadow.values) {
      processGroup(indices, 'BoxDecoration', _bdCopyWithKeys, 2);
    }
    for (final indices in bdBorder.values) {
      processGroup(indices, 'BoxDecoration', _bdCopyWithKeys, 2);
    }
    for (final indices in bdGradient.values) {
      processGroup(indices, 'BoxDecoration', _bdCopyWithKeys, 2);
    }

    // Pass 2 (Wave 21): Family-base `BoxDecoration.copyWith` over remaining
    // non-const decorations sharing `(shape, hasBorder, hasShadow, hasGradient)`.
    void processBdFamilyGroup(List<int> indices) {
      final rem = [
        for (final idx in indices)
          if (!converted.containsKey(idx) && !pinnedConst.contains(idx) && !constRequired.contains(parsed[idx]!.name))
            idx,
      ];
      if (rem.length < 2) return;
      final first = parsed[rem.first]!;
      final commonKeys = <String>[
        for (final (k, _) in first.args)
          if (rem.skip(1).every((idx) => parsed[idx]!.map.containsKey(k)) &&
              rem.every((idx) => parsed[idx]!.map[k] != 'null') &&
              (k == 'shape' || _bdCopyWithKeys.contains(k)))
            k,
      ];
      if (commonKeys.length < 2) return;
      final baseArgs = <(String, String)>[];
      final baseMap = <String, String>{};
      for (final k in commonKeys) {
        final freq = <String, int>{};
        for (final idx in rem) {
          final v = parsed[idx]!.map[k]!;
          freq[v] = (freq[v] ?? 0) + 1;
        }
        String? modeV;
        var modeC = 0;
        for (final e in freq.entries) {
          if (e.value > modeC) {
            modeC = e.value;
            modeV = e.key;
          }
        }
        if (modeV == null) continue;
        if (k == 'shape' && freq.length != 1) continue;
        if (modeC < 2) continue;
        baseArgs.add((k, modeV));
        baseMap[k] = modeV;
      }
      if (baseArgs.length < 2) return;
      final baseArgsCode = [for (final (k, v) in baseArgs) '$k: $v'].join(', ');
      if (baseArgsCode.length < 25) return;

      final trialBaseName = '_${first.name}Base';
      final trialBaseDecl = 'const $trialBaseName = BoxDecoration($baseArgsCode);';
      var beforeLines = 0;
      var afterLines = _estFormattedLines(trialBaseDecl);
      final pending = <(int, String)>[];
      for (final idx in rem) {
        final m = parsed[idx]!;
        var ok = true;
        final diff = <String>[];
        for (final (k, _) in m.args) {
          final mv = m.map[k]!;
          if (baseMap[k] == mv) continue;
          if (!_bdCopyWithKeys.contains(k) || _unsafeCopyOverride(baseMap[k], mv)) {
            ok = false;
            break;
          }
          diff.add('$k: ${_reconstConstArg(mv)}');
        }
        if (!ok || diff.isEmpty) continue;
        final trialDecl = 'final ${m.name} = $trialBaseName.copyWith(${diff.join(', ')});';
        final bL = _estFormattedLines(m.decl);
        final aL = _estFormattedLines(trialDecl);
        if (aL > bL) continue;
        beforeLines += bL;
        afterLines += aL;
        pending.add((idx, diff.join(', ')));
      }
      if (pending.length < 2 || beforeLines - afterLines < 2) return;

      final baseName = claimPrivateBase(first.name);
      extraBases.add('const $baseName = BoxDecoration($baseArgsCode);');
      for (final (idx, diffCode) in pending) {
        final m = parsed[idx]!;
        converted[idx] = 'final ${m.name} = $baseName.copyWith($diffCode);';
        finalizedNames.add(m.name);
      }
    }

    final bdFamGroups = <String, List<int>>{};
    for (final entry in parsed.entries) {
      if (entry.value.ctor != 'BoxDecoration') continue;
      if (converted.containsKey(entry.key) || pinnedConst.contains(entry.key)) continue;
      final m = entry.value.map;
      final sig =
          '${m['shape'] ?? ''}|${m.containsKey('borderRadius') ? 1 : 0}|${m.containsKey('border') ? 1 : 0}|${m.containsKey('boxShadow') ? 1 : 0}|${m.containsKey('gradient') ? 1 : 0}';
      bdFamGroups.putIfAbsent(sig, () => []).add(entry.key);
    }
    for (final indices in bdFamGroups.values) {
      processBdFamilyGroup(indices);
    }

    if (converted.isEmpty) {
      return (constDecls: constDecls, extraBases: const [], derivedFinals: const [], finalizedNames: const {});
    }
    final remainingConsts = <String>[];
    final derivedFinals = <String>[];
    for (var i = 0; i < constDecls.length; i++) {
      if (converted[i] case final f?) {
        derivedFinals.add(f);
      } else {
        remainingConsts.add(constDecls[i]);
      }
    }
    return (
      constDecls: remainingConsts,
      extraBases: extraBases,
      derivedFinals: derivedFinals,
      finalizedNames: finalizedNames,
    );
  }

  /// Hoists repeated `package: '<pkg>'` (>= 4 uses), `fontFamily: '<fam>'`
  /// (>= 4 uses), `[FontVariation('wght', N)]` (>= 3 uses), constant
  /// `Border(...)` (>= 3 uses), and constant `[BoxShadow(...)]` (>= 3 uses)
  /// literals across style declaration groups into private `const` helpers.
  static ({List<String> decls, List<List<String>> groups}) _hoistStyleLiterals(
    List<List<String>> groups,
    Set<String> taken,
  ) {
    final pkgRx = RegExp(r"(?<=[\(,]\s*)package:\s*'([^'\\]+)'");
    final famRx = RegExp(r"(?<=[\(,]\s*)fontFamily:\s*'([^'\\]+)'");
    final wghtRx = RegExp(r"(?:const\s+)?\[FontVariation\('wght',\s*(\d+(?:\.\d+)?)\s*,?\)\s*,?\]");
    final multiVarRx = RegExp(
      r"(?:const\s+)?(\[FontVariation\('[^']+',\s*[\d.]+\)(?:,\s*FontVariation\('[^']+',\s*[\d.]+\))+\s*,?\])",
    );
    final borderRx = RegExp(
      r"(?<=border:\s*)(?:const\s+)?((?:Border(?:\.(?:all|fromBorderSide|symmetric))?|\.(?:all|fromBorderSide|symmetric))\((?:[^()]*|\([^()]*\))*\))",
    );
    final radiusRx = RegExp(
      r"(?<=borderRadius:\s*)(?:const\s+)?((?:BorderRadius)?\.all\((?:Radius)?\.circular\([^()]+\)\))",
    );
    final shadowRx = RegExp(
      r"(?<=boxShadow:\s*)(?:const\s+)?(\[(?:\s*(?:const\s+)?BoxShadow\((?:[^()]*|\([^()]*\))*\)\s*,?)+\s*\])",
    );
    final nonConstExprRx = RegExp(
      r'\b(?:context|colors|dark|isDark|theme|width|height|size|_state|widget|hover|active|focus|checked|disabled|selected|pressed|open|expanded|w|h|bp)\b|\?|\.with(?:Values|Opacity|Alpha)\b|\.lerp\b|\.of\(',
    );

    String normKey(String expr) => expr.replaceAll(RegExp(r'\s+'), ' ').trim();
    String expandRadius(String raw) {
      var s = raw.trim();
      if (s.startsWith('.all(')) s = 'BorderRadius$s';
      s = s.replaceFirst('.all(.circular(', '.all(Radius.circular(');
      return s;
    }

    final pkgCounts = <String, int>{};
    final famCounts = <String, int>{};
    final wghtCounts = <String, int>{};
    final multiVarCounts = <String, int>{};
    final multiVarSample = <String, String>{};
    final borderCounts = <String, int>{};
    final borderSample = <String, String>{};
    final radiusCounts = <String, int>{};
    final radiusSample = <String, String>{};
    final shadowCounts = <String, int>{};
    final shadowSample = <String, String>{};
    final usedIdents = <String>{...taken};
    for (final g in groups) {
      for (final d in g) {
        for (final m in _wordIdentRx.allMatches(stripDartStringsAndComments(d))) {
          usedIdents.add(m[1]!);
        }
        for (final m in pkgRx.allMatches(d)) {
          pkgCounts[m[1]!] = (pkgCounts[m[1]!] ?? 0) + 1;
        }
        for (final m in famRx.allMatches(d)) {
          if (m[1]!.length >= 5) {
            famCounts[m[1]!] = (famCounts[m[1]!] ?? 0) + 1;
          }
        }
        for (final m in wghtRx.allMatches(d)) {
          wghtCounts[m[1]!] = (wghtCounts[m[1]!] ?? 0) + 1;
        }
        for (final m in multiVarRx.allMatches(d)) {
          final raw = m[1]!;
          final k = normKey(raw);
          multiVarCounts[k] = (multiVarCounts[k] ?? 0) + 1;
          multiVarSample.putIfAbsent(k, () => raw);
        }
        for (final m in borderRx.allMatches(d)) {
          final raw = m[1]!;
          if (raw.length < 28 || nonConstExprRx.hasMatch(raw)) continue;
          final k = normKey(raw.startsWith('.') ? 'Border$raw' : raw);
          borderCounts[k] = (borderCounts[k] ?? 0) + 1;
          borderSample.putIfAbsent(k, () => raw.startsWith('.') ? 'Border$raw' : raw);
        }
        for (final m in radiusRx.allMatches(d)) {
          final raw = m[1]!;
          if (raw.length < 24 || nonConstExprRx.hasMatch(raw)) continue;
          final exp = expandRadius(raw);
          final k = normKey(exp);
          radiusCounts[k] = (radiusCounts[k] ?? 0) + 1;
          radiusSample.putIfAbsent(k, () => exp);
        }
        for (final m in shadowRx.allMatches(d)) {
          final raw = m[1]!;
          if (raw.length < 32 || nonConstExprRx.hasMatch(raw)) continue;
          final k = normKey(raw);
          shadowCounts[k] = (shadowCounts[k] ?? 0) + 1;
          shadowSample.putIfAbsent(k, () => raw);
        }
      }
    }

    String claimPrivate(String seed) {
      if (usedIdents.add(seed)) return seed;
      for (var n = 2; ; n++) {
        final cand = '$seed$n';
        if (usedIdents.add(cand)) return cand;
      }
    }

    final hoistedDecls = <String>[];
    final pkgMap = <String, String>{};
    for (final entry in pkgCounts.entries) {
      if (entry.value < 4) continue;
      final name = claimPrivate('_pkg');
      pkgMap[entry.key] = name;
      hoistedDecls.add("const $name = '${entry.key}';");
    }

    final famMap = <String, String>{};
    final hotFams = [
      for (final e in famCounts.entries)
        if (e.value >= 4 || (e.value >= 3 && e.key.length >= 16)) e.key,
    ]..sort();
    for (final fam in hotFams) {
      final slug = fam.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
      final seed = slug.isEmpty
          ? '_fam'
          : '_fam${slug[0].toUpperCase()}${slug.substring(1, slug.length > 14 ? 14 : slug.length)}';
      final name = claimPrivate(seed);
      famMap[fam] = name;
      hoistedDecls.add("const $name = '$fam';");
    }

    final wghtMap = <String, String>{};
    final hotWeights = [
      for (final e in wghtCounts.entries)
        if (e.value >= 3) e.key,
    ]..sort((a, b) => (double.tryParse(a) ?? 0).compareTo(double.tryParse(b) ?? 0));
    for (final w in hotWeights) {
      final slug = w.replaceAll('.', '_');
      final name = claimPrivate('_w$slug');
      wghtMap[w] = name;
      hoistedDecls.add("const $name = [FontVariation('wght', $w)];");
    }

    final multiVarMap = <String, String>{};
    final hotMultiVars = [
      for (final e in multiVarCounts.entries)
        if (e.value >= 3) e.key,
    ]..sort();
    for (final k in hotMultiVars) {
      final name = claimPrivate('_fv');
      multiVarMap[k] = name;
      hoistedDecls.add('const $name = ${multiVarSample[k]!};');
    }

    final borderMap = <String, String>{};
    final hotBorders = [
      for (final e in borderCounts.entries)
        if (e.value >= 3) e.key,
    ]..sort();
    for (final k in hotBorders) {
      final name = claimPrivate('_border');
      borderMap[k] = name;
      final cleanExpr = borderSample[k]!.replaceAll(RegExp(r'\bconst\s+'), '');
      hoistedDecls.add('const $name = $cleanExpr;');
    }

    final radiusMap = <String, String>{};
    final hotRadii = [
      for (final e in radiusCounts.entries)
        if (e.value >= 3) e.key,
    ]..sort();
    for (final k in hotRadii) {
      final name = claimPrivate('_radius');
      radiusMap[k] = name;
      final cleanExpr = radiusSample[k]!.replaceAll(RegExp(r'\bconst\s+'), '');
      hoistedDecls.add('const $name = $cleanExpr;');
    }

    final shadowMap = <String, String>{};
    final hotShadows = [
      for (final e in shadowCounts.entries)
        if (e.value >= 3) e.key,
    ]..sort();
    for (final k in hotShadows) {
      final name = claimPrivate('_shadow');
      shadowMap[k] = name;
      final cleanExpr = shadowSample[k]!.replaceAll(RegExp(r'\bconst\s+'), '');
      hoistedDecls.add('const $name = $cleanExpr;');
    }

    if (hoistedDecls.isEmpty) return (decls: const [], groups: groups);

    String rewrite(String d) {
      var out = d;
      if (pkgMap.isNotEmpty) {
        out = out.replaceAllMapped(pkgRx, (m) {
          final name = pkgMap[m[1]!];
          return name == null ? m[0]! : 'package: $name';
        });
      }
      if (famMap.isNotEmpty) {
        out = out.replaceAllMapped(famRx, (m) {
          final name = famMap[m[1]!];
          return name == null ? m[0]! : 'fontFamily: $name';
        });
      }
      if (wghtMap.isNotEmpty) {
        out = out.replaceAllMapped(wghtRx, (m) => wghtMap[m[1]!] ?? m[0]!);
      }
      if (multiVarMap.isNotEmpty) {
        out = out.replaceAllMapped(multiVarRx, (m) => multiVarMap[normKey(m[1]!)] ?? m[0]!);
      }
      if (borderMap.isNotEmpty) {
        out = out.replaceAllMapped(borderRx, (m) {
          final raw = m[1]!;
          final k = normKey(raw.startsWith('.') ? 'Border$raw' : raw);
          return borderMap[k] ?? m[0]!;
        });
      }
      if (radiusMap.isNotEmpty) {
        out = out.replaceAllMapped(radiusRx, (m) {
          final k = normKey(expandRadius(m[1]!));
          return radiusMap[k] ?? m[0]!;
        });
      }
      if (shadowMap.isNotEmpty) {
        out = out.replaceAllMapped(shadowRx, (m) {
          final k = normKey(m[1]!);
          return shadowMap[k] ?? m[0]!;
        });
      }
      return out;
    }

    return (
      decls: hoistedDecls,
      groups: [
        for (final g in groups) [for (final d in g) rewrite(d)],
      ],
    );
  }

  /// Strips enclosing expression-level `const ` modifiers (and converts local
  /// `const x = ...;` declarations to `final x = ...;`) around any reference
  /// to `[qualifierPrefix]<id>` where `<id>` is in [refs], so `const Text(...)`
  /// widgets referencing newly `final` `.copyWith(...)` styles compile with 0
  /// analyzer errors without touching unrelated `const` expressions or `const`
  /// constructor declarations.
  static String stripConstAroundRefs(
    String code,
    Set<String> refs, {
    String qualifierPrefix = 'styles.',
  }) {
    if (refs.isEmpty || (qualifierPrefix.isNotEmpty && !code.contains(qualifierPrefix))) return code;
    final n = code.length;
    bool isWord(int ch) =>
        (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || (ch >= 48 && ch <= 57) || ch == 95;
    bool isWs(int ch) => ch == 32 || ch == 9 || ch == 10 || ch == 13;

    final stack = <({int openCh, int? constStart, int? constEnd})>[];
    final constLocalStack = <({int depth, int constStart, int constEnd, String name})>[];
    final taintedExpr = <(int, int)>{};
    final taintedLocal = <(int, int)>{};
    final convertedLocalNames = <String>{};

    ({int start, int end})? pendingConst;
    int? pendingConstDepth;

    void taintActive() {
      for (final f in stack) {
        if (f.constStart case final cs?) taintedExpr.add((cs, f.constEnd!));
      }
      for (final loc in constLocalStack) {
        taintedLocal.add((loc.constStart, loc.constEnd));
        convertedLocalNames.add(loc.name);
      }
      if (pendingConst case final pc?) {
        taintedExpr.add((pc.start, pc.end));
      }
    }

    var i = 0;
    while (i < n) {
      final ch = code.codeUnitAt(i);
      if (ch == 47 && i + 1 < n && code.codeUnitAt(i + 1) == 47) {
        i += 2;
        while (i < n && code.codeUnitAt(i) != 10) {
          i++;
        }
        continue;
      }
      if (ch == 47 && i + 1 < n && code.codeUnitAt(i + 1) == 42) {
        i += 2;
        while (i + 1 < n && !(code.codeUnitAt(i) == 42 && code.codeUnitAt(i + 1) == 47)) {
          i++;
        }
        i = math.min(n, i + 2);
        continue;
      }
      if (ch == 39 ||
          ch == 34 ||
          (ch == 114 && i + 1 < n && (code.codeUnitAt(i + 1) == 39 || code.codeUnitAt(i + 1) == 34))) {
        final isRaw = ch == 114;
        if (isRaw) i++;
        final q = code.codeUnitAt(i);
        final isTriple = i + 2 < n && code.codeUnitAt(i + 1) == q && code.codeUnitAt(i + 2) == q;
        i += isTriple ? 3 : 1;
        while (i < n) {
          final c = code.codeUnitAt(i);
          if (!isRaw && c == 92) {
            i += 2;
            continue;
          }
          if (isTriple) {
            if (c == q && i + 2 < n && code.codeUnitAt(i + 1) == q && code.codeUnitAt(i + 2) == q) {
              i += 3;
              break;
            }
          } else if (c == q) {
            i++;
            break;
          }
          i++;
        }
        continue;
      }

      if (ch == 99 &&
          i + 5 <= n &&
          code.startsWith('const', i) &&
          (i == 0 || !isWord(code.codeUnitAt(i - 1))) &&
          (i + 5 == n || !isWord(code.codeUnitAt(i + 5)))) {
        var j = i + 5;
        while (j < n && isWs(code.codeUnitAt(j))) {
          j++;
        }
        if (j > i + 5 && j < n) {
          var k = j;
          if (isWord(code.codeUnitAt(k))) {
            while (k < n && isWord(code.codeUnitAt(k))) {
              k++;
            }
            final word = code.substring(j, k);
            var m = k;
            while (m < n && isWs(code.codeUnitAt(m))) {
              m++;
            }
            if (m < n && code.codeUnitAt(m) == 61 && (m + 1 >= n || code.codeUnitAt(m + 1) != 61)) {
              constLocalStack.add((depth: stack.length, constStart: i, constEnd: j, name: word));
              i = j;
              continue;
            }
            if (m < n && code.codeUnitAt(m) == 40) {
              var p = i - 1;
              while (p >= 0 && isWs(code.codeUnitAt(p))) {
                p--;
              }
              final prevCh = p >= 0 ? code.codeUnitAt(p) : -1;
              if (prevCh == 123 || prevCh == 59 || prevCh == 125 || prevCh == -1) {
                final ahead = code.substring(m, math.min(n, m + 120));
                if (ahead.contains('super.key') || ahead.contains('this.')) {
                  i = j;
                  continue;
                }
              }
            }
          }
          pendingConst = (start: i, end: j);
          pendingConstDepth = stack.length;
        }
        i = j;
        continue;
      }

      if (qualifierPrefix.isNotEmpty) {
        if (code.startsWith(qualifierPrefix, i) && (i == 0 || !isWord(code.codeUnitAt(i - 1)))) {
          final idStart = i + qualifierPrefix.length;
          var idEnd = idStart;
          while (idEnd < n && isWord(code.codeUnitAt(idEnd))) {
            idEnd++;
          }
          if (idEnd > idStart && refs.contains(code.substring(idStart, idEnd))) {
            taintActive();
          }
          i = idEnd;
          continue;
        }
      } else if (isWord(ch) &&
          (i == 0 || (!isWord(code.codeUnitAt(i - 1)) && code.codeUnitAt(i - 1) != 46))) {
        var idEnd = i + 1;
        while (idEnd < n && isWord(code.codeUnitAt(idEnd))) {
          idEnd++;
        }
        final ident = code.substring(i, idEnd);
        var nextWs = idEnd;
        while (nextWs < n && isWs(code.codeUnitAt(nextWs))) {
          nextWs++;
        }
        final isNamedLabel = nextWs < n && code.codeUnitAt(nextWs) == 58;
        final isDeclLhs = nextWs < n &&
            code.codeUnitAt(nextWs) == 61 &&
            (nextWs + 1 >= n || code.codeUnitAt(nextWs + 1) != 61);
        if (!isNamedLabel && !isDeclLhs && refs.contains(ident)) {
          taintActive();
        }
        i = idEnd;
        continue;
      }

      if (ch == 60 && pendingConst != null && pendingConstDepth == stack.length) {
        // Skip generic type arguments on `const <({ ... })>[...]` or
        // `const Foo<...>(...)` so `pendingConst` attaches to `[`/`{`/`(`.
        var depth = 1;
        var j = i + 1;
        while (j < n && depth > 0) {
          final c = code.codeUnitAt(j);
          if (c == 60) {
            depth++;
          } else if (c == 62) {
            depth--;
          }
          j++;
        }
        if (depth == 0) {
          i = j;
          continue;
        }
      }

      if (ch == 40 || ch == 91 || ch == 123) {
        final pc = pendingConst;
        final attach = pc != null && pendingConstDepth == stack.length;
        stack.add((
          openCh: ch,
          constStart: attach ? pc.start : null,
          constEnd: attach ? pc.end : null,
        ));
        if (attach) {
          pendingConst = null;
          pendingConstDepth = null;
        }
        i++;
        continue;
      }
      if (ch == 41 || ch == 93 || ch == 125) {
        if (stack.isNotEmpty) stack.removeLast();
        while (constLocalStack.isNotEmpty && constLocalStack.last.depth > stack.length) {
          constLocalStack.removeLast();
        }
        if (pendingConstDepth != null && pendingConstDepth > stack.length) {
          pendingConst = null;
          pendingConstDepth = null;
        }
        i++;
        continue;
      }
      if (ch == 59) {
        while (constLocalStack.isNotEmpty && constLocalStack.last.depth == stack.length) {
          constLocalStack.removeLast();
        }
        if (pendingConstDepth == stack.length) {
          pendingConst = null;
          pendingConstDepth = null;
        }
        i++;
        continue;
      }
      if (ch == 44 && pendingConstDepth == stack.length) {
        pendingConst = null;
        pendingConstDepth = null;
      }
      i++;
    }

    if (taintedExpr.isEmpty && taintedLocal.isEmpty) return code;
    final edits = <(int start, int end, String repl)>[
      for (final (s, e) in taintedExpr) (s, e, ''),
      for (final (s, e) in taintedLocal) (s, e, 'final '),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    var out = code;
    var lastStart = n + 1;
    for (final (s, e, repl) in edits) {
      if (e > lastStart) continue;
      out = out.substring(0, s) + repl + out.substring(e);
      lastStart = s;
    }
    if (convertedLocalNames.isNotEmpty) {
      out = stripConstAroundRefs(out, convertedLocalNames, qualifierPrefix: '');
    }
    return out;
  }

  /// Renders `<screen>_styles.dart`, or null if nothing was hoisted into it.
  String? renderFile({
    SrcPaths paths = const SrcPaths(PackageLayout.flat),
    String? fromFile,
    Set<String> constRequiredSvgs = const {},
    Set<String>? referencedIds,
    Set<String> constRequiredStyleIds = const {},
  }) {
    _liveDeclaredNames = null;
    _finalizedConstNames.clear();
    if (isEmpty) return null;

    // 1. Prune unreachable style declarations (dead styles orphaned when
    //    private widgets were pruned or promoted into `components.dart`).
    final motionCode = _emitter._motion.isEmpty
        ? null
        : [
            "/// Each element's transitions, going to a state (and coming back, where that differs).",
            'const motion = <String, Map<String, Timing>>{',
            for (final e in _emitter._motion.entries)
              "  ${str(_emitter._so(e.key))}: {${[for (final m in e.value.entries) "${str(Emitter._motionKey(_emitter._so(e.key), _emitter._sk(m.key)))}: ${_rewriteTimingRef(_emitter._bandTiming(m.value))}"].join(', ')}},",
            '};',
          ].join('\n');
    final animsCode = _emitter._anims.isEmpty
        ? null
        : [
            '/// The CSS @keyframes animations, by element.',
            'const animations = <String, CssAnimation>{',
            for (final e in _emitter._anims.entries) '  ${str(_emitter._sk(e.key))}: ${e.value},',
            '};',
          ].join('\n');

    var liveConstDecls = List<String>.of(_constDecls);
    var liveFinalDecls = List<String>.of(_finalDecls);
    var liveFnDecls = List<String>.of(_fnDecls);
    var liveFeaturePresets = Map<String, String>.of(_featurePresetNames);
    var liveSvgEntries = [
      for (final e in _emitter._svgs.entries)
        if (_usedSvgs.contains(e.value)) (_svgAliases[e.value]!, e.key),
    ];
    var liveImageEntries = [for (final e in _emitter._images.entries) (_imgAliases[e.value]!, e.key)];
    var liveTimingEntries = [for (final t in _emitter._timingNames.entries) (_timingAliases[t.value]!, t.key)];
    var liveSharedStyles = Set<String>.from(_usedSharedStyles);
    var emitMotion = motionCode != null;
    var emitAnims = animsCode != null;

    if (referencedIds != null) {
      final codeByName = <String, String>{};
      for (final d in liveConstDecls) {
        if (_constDeclNameRx.firstMatch(d)?[1] case final nm?) codeByName[nm] = d;
      }
      for (final d in liveFinalDecls) {
        if (_finalDeclNameRx.firstMatch(d)?[1] case final nm?) codeByName[nm] = d;
      }
      for (final d in liveFnDecls) {
        if (_fnDeclNameRx.firstMatch(d)?[1] case final nm?) codeByName[nm] = d;
      }
      for (final MapEntry(key: presetKey, value: name) in liveFeaturePresets.entries) {
        codeByName[name] = 'const $name = ${_fontFeaturePresets[presetKey]!};';
      }
      for (final (name, _) in liveSvgEntries) {
        codeByName[name] = '';
      }
      for (final (name, _) in liveImageEntries) {
        codeByName[name] = '';
      }
      for (final (name, expr) in liveTimingEntries) {
        codeByName[name] = 'const $name = $expr;';
      }
      if (motionCode != null) codeByName['motion'] = motionCode;
      if (animsCode != null) codeByName['animations'] = animsCode;
      final sv = _emitter.screenVars;
      if (sv.emitInStyles && sv.flatConstInStyles) {
        for (final k in sv.usedConst) {
          codeByName[sv.flatConstNameOf(k)] = '';
        }
      } else if (sv.usedConst.isNotEmpty) {
        codeByName[sv.tokensClass] = '';
      }
      if (sv.usedThemed.isNotEmpty) {
        codeByName[sv.colorsClass] = '';
      }

      final live = <String>{...referencedIds};
      final queue = <String>[
        for (final id in live)
          if (codeByName.containsKey(id)) id,
      ];
      for (var i = 0; i < queue.length; i++) {
        final code = codeByName[queue[i]] ?? '';
        if (code.isEmpty) continue;
        final strippedCode = stripDartStringsAndComments(code);
        for (final m in _wordIdentRx.allMatches(strippedCode)) {
          final id = m[1]!;
          if (live.add(id) && codeByName.containsKey(id)) {
            queue.add(id);
          }
        }
      }

      if (sv.emitInStyles && sv.flatConstInStyles) {
        sv.usedConst.removeWhere((k) => !live.contains(sv.flatConstNameOf(k)));
      } else if (!live.contains(sv.tokensClass)) {
        sv.usedConst.clear();
      }
      if (!live.contains(sv.colorsClass)) {
        sv.usedThemed.clear();
      }

      liveConstDecls = [
        for (final d in liveConstDecls)
          if (_constDeclNameRx.firstMatch(d)?[1] case final nm? when live.contains(nm)) d,
      ];
      liveFinalDecls = [
        for (final d in liveFinalDecls)
          if (_finalDeclNameRx.firstMatch(d)?[1] case final nm? when live.contains(nm)) d,
      ];
      liveFnDecls = [
        for (final d in liveFnDecls)
          if (_fnDeclNameRx.firstMatch(d)?[1] case final nm? when live.contains(nm)) d,
      ];
      liveFeaturePresets = {
        for (final e in liveFeaturePresets.entries)
          if (live.contains(e.value)) e.key: e.value,
      };
      liveSvgEntries = [
        for (final s in liveSvgEntries)
          if (live.contains(s.$1)) s,
      ];
      liveImageEntries = [
        for (final img in liveImageEntries)
          if (live.contains(img.$1)) img,
      ];
      liveTimingEntries = [
        for (final t in liveTimingEntries)
          if (live.contains(t.$1)) t,
      ];
      liveSharedStyles = {
        for (final name in liveSharedStyles)
          if (live.contains(name)) name,
      };
      emitMotion = emitMotion && live.contains('motion');
      emitAnims = emitAnims && live.contains('animations');
      _liveDeclaredNames = live;
    }

    final screenVarDecls = _emitter.screenVars.declarations();
    if (screenVarDecls.isEmpty &&
        liveFeaturePresets.isEmpty &&
        liveConstDecls.isEmpty &&
        liveFinalDecls.isEmpty &&
        liveFnDecls.isEmpty &&
        liveSvgEntries.isEmpty &&
        liveImageEntries.isEmpty &&
        liveTimingEntries.isEmpty &&
        liveSharedStyles.isEmpty &&
        !emitMotion &&
        !emitAnims) {
      importsCssStates = false;
      return null;
    }

    // 2. Factor function styles & non-const-required const styles via `.copyWith`.
    final (baseDecls, factoredFns) = _factorStyleCopyWith(liveConstDecls, liveFnDecls, _taken);

    final liveConstNames = <String>{
      for (final d in liveConstDecls)
        if (_constDeclNameRx.firstMatch(d)?[1] case final nm?) nm,
    };
    final constRhsProbes = <String>[
      for (final d in liveConstDecls)
        if (d.indexOf('=') case final eq when eq >= 0) 'const _ = ${d.substring(eq + 1)}',
    ];
    final internalConstRequired = _findConstReferencedIds(
      [
        ...constRhsProbes,
        ...baseDecls,
        ...factoredFns,
        if (emitMotion && motionCode != null) motionCode,
        if (emitAnims && animsCode != null) animsCode,
      ],
      liveConstNames,
    );
    // Keep any existing `const` style reused directly as a `.copyWith` receiver by `factoredFns`.
    for (final fn in factoredFns) {
      for (final m in RegExp(r'\b([A-Za-z_]\w*)\.copyWith\(').allMatches(stripDartStringsAndComments(fn))) {
        if (liveConstNames.contains(m[1]!)) internalConstRequired.add(m[1]!);
      }
    }
    final allConstRequiredStyles = {...constRequiredStyleIds, ...internalConstRequired};
    final factoredConsts = _factorConstDeclsCopyWith(
      liveConstDecls,
      {
        ..._taken,
        for (final d in baseDecls)
          for (final m in _wordIdentRx.allMatches(stripDartStringsAndComments(d))) m[1]!,
      },
      constRequired: allConstRequiredStyles,
    );
    _finalizedConstNames.addAll(factoredConsts.finalizedNames);

    // 3. Hoist repeated `package: '<pkg>'` and `[FontVariation('wght', N)]`.
    final hoisted = _hoistStyleLiterals(
      [
        factoredConsts.constDecls,
        baseDecls,
        factoredConsts.extraBases,
        liveFinalDecls,
        factoredConsts.derivedFinals,
        factoredFns,
      ],
      {
        ..._taken,
        for (final d in screenVarDecls)
          for (final m in _wordIdentRx.allMatches(stripDartStringsAndComments(d))) m[1]!,
      },
    );
    final hConsts = hoisted.groups[0];
    final hFnBases = hoisted.groups[1];
    final hConstBases = hoisted.groups[2];
    final hFinals = hoisted.groups[3];
    final hDerivedFinals = hoisted.groups[4];
    final hFns = hoisted.groups[5];

    final localSvgNames = <String>{for (final (name, _) in liveSvgEntries) name};
    final allConstRequiredSvgs = <String>{
      ...constRequiredSvgs,
      ..._findConstReferencedIds([...hConsts, ...hFnBases, ...hConstBases], localSvgNames),
    };
    final bodyParts = <String>[
      for (final d in screenVarDecls) d,
      for (final d in hoisted.decls) d,
      for (final MapEntry(key: presetKey, value: name) in liveFeaturePresets.entries)
        'const $name = ${_fontFeaturePresets[presetKey]!};',
      for (final d in hConsts) d,
      for (final d in hFnBases) d,
      for (final d in hConstBases) d,
      for (final d in hFinals) d,
      for (final d in hDerivedFinals) d,
      for (final d in hFns) d,
      ..._factorSvgTemplates(
        liveSvgEntries,
        _taken,
        constRequired: allConstRequiredSvgs,
        allowLoops: !_emitter.options.referenceOnly,
      ),
      for (final (name, rawB64) in liveImageEntries) "final $name = base64Decode('$rawB64');",
      for (final (name, expr) in liveTimingEntries) 'const $name = $expr;',
      if (emitMotion && motionCode != null) motionCode,
      if (emitAnims && animsCode != null) animsCode,
    ];
    final joined = bodyParts.join('\n');
    final stripped = stripDartStringsAndComments(joined);
    final useRuntime = _emitter.options.useCssBoxRuntime;
    final usesBase64 = liveImageEntries.isNotEmpty;
    final usesMath = RegExp(r'(?<![.\w])math\.').hasMatch(stripped);
    final usesUi = RegExp(r'(?<![.\w])ImageFilter\b').hasMatch(stripped);
    final words = RegExp(r'[A-Z]\w*').allMatches(stripped).map((m) => m[0]).toSet();
    final usesStates = importsCssStates = readsCssStates(stripped, library: true);
    final usesDark = stripped.contains('context.isDark');
    final usesViewport = RegExp(r'\bcontext\.[wh]\b').hasMatch(stripped);
    final usesBp = RegExp(r'\.bp(?:<[^>]+>)?\(').hasMatch(stripped);
    final usesRuntime =
        useRuntime && (usesDark || usesViewport || usesBp || usesCssBoxRuntime(stripped, stripped: true));
    final cssBoxImports = <String>[
      ...cssBoxImportsFor(stripped),
      if (usesRuntime) "import 'package:css_box/runtime.dart';",
      if (useRuntime && usesStates) "import 'package:css_box/states.dart';",
    ];
    final usesPictures = RegExp(r'(?<![.\w])pictures\s*\(').hasMatch(stripped);
    final usesAppVars = RegExp(r'\b(?:AppTokens|AppColors)\.').hasMatch(stripped);
    final nonVarStripped = stripDartStringsAndComments(bodyParts.skip(screenVarDecls.length).join('\n'));
    usedTokens.removeWhere((t) => !_readsName(nonVarStripped, t));
    final usesTokens =
        usedTokens.isNotEmpty ||
        (!useRuntime && (usesDark || usesViewport || usesBp)) ||
        usesPictures ||
        usesAppVars;
    final importedSharedInBody = liveSharedStyles.any((name) => _readsName(stripped, name));
    final usesWidgets =
        usesStates ||
        usesDark ||
        usesViewport ||
        usesBp ||
        usesPictures ||
        usesAppVars ||
        _emitter.screenVars.hasUsed ||
        words.any(_widgetTypeNames.contains);
    final sortedShared = [...liveSharedStyles]..sort();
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
      if (!useRuntime && usesStates) "import '$statesUri';",
      if (importedSharedInBody) "import '$sharedUri';",
      if (usesTokens) "import '$tokensUri';",
    ]..sort();

    return [
      '// Generated by h2f: visual styles, motion and assets for ${_emitter.page.id}.',
      if (usesBase64) "import 'dart:convert' show base64Decode;",
      if (usesMath) "import 'dart:math' as math;",
      if (usesUi) "import 'dart:ui' show ImageFilter;",
      if (usesBase64 || usesMath || usesUi) '',
      ...cssBoxImports,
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
    'AlignmentGeometry',
    'AssetImage',
    'Axis',
    'BlendMode',
    'BlurStyle',
    'Border',
    'BorderDirectional',
    'BorderRadius',
    'BorderRadiusDirectional',
    'BorderRadiusGeometry',
    'BorderSide',
    'BorderStyle',
    'BoxBorder',
    'BoxConstraints',
    'BoxDecoration',
    'BoxFit',
    'BoxShadow',
    'BoxShape',
    'BuildContext',
    'Clip',
    'Color',
    'ColorFilter',
    'Container',
    'CrossAxisAlignment',
    'Cubic',
    'Curve',
    'Curves',
    'Decoration',
    'DecorationImage',
    'DecorationPosition',
    'EdgeInsets',
    'EdgeInsetsDirectional',
    'EdgeInsetsGeometry',
    'FilterQuality',
    'FontFeature',
    'FontStyle',
    'FontVariation',
    'FontWeight',
    'FractionalOffset',
    'Gradient',
    'GradientRotation',
    'HitTestBehavior',
    'ImageRepeat',
    'LinearGradient',
    'MainAxisAlignment',
    'MainAxisSize',
    'MediaQuery',
    'MemoryImage',
    'NetworkImage',
    'Offset',
    'RadialGradient',
    'Radius',
    'Rect',
    'Shadow',
    'Size',
    'StackFit',
    'StrutStyle',
    'SweepGradient',
    'TextAlign',
    'TextBaseline',
    'TextDecoration',
    'TextDecorationStyle',
    'TextDirection',
    'TextLeadingDistribution',
    'TextOverflow',
    'TextStyle',
    'TileMode',
    'WidgetState',
    'WrapAlignment',
    'WrapCrossAlignment',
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
