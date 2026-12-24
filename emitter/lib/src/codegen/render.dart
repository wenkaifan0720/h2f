part of '../emitter.dart';

/// Screen Dart file rendering, part-file partitioning, and local hoisting.
extension _ScreenRender on Emitter {
  String _renderBody(bool split) {
    final (root, definitions, data) = _prepareForPrint();
    _StyleSheet? sheet;
    if (split) {
      sheet = _StyleSheet(this, sharedStyles: sharedStyles)
        ..prepareAssets()
        ..prepareRepeatedPrimitives(root, definitions);
    }
    final base = _textBase;
    final baseStyle = (base != null && _textBaseDark != null) ? _dark(base, _textBaseDark!) : base;
    final screenIsStateful = _screenControllerClass != null || _screenStateFields.isNotEmpty;
    // Collect explicit authored JSX callbacks (e.g. `onClick={onSave}`) reachable
    // in the lowered screen tree and lift them to optional named screen parameters.
    final explicitTaps = <Tap>[];
    {
      final seen = <X>{};
      void scanTaps(X? x) {
        if (x == null || !seen.add(x)) return;
        switch (x) {
          case Tap t:
            if (t.explicit) explicitTaps.add(t);
          case Call c:
            c.pos.forEach(scanTaps);
            c.named.values.forEach(scanTaps);
          case ListX l:
            l.items.forEach(scanTaps);
          case Ref r:
            if (r.call != null) {
              scanTaps(r.call);
            } else {
              scanTaps(r.body);
            }
          case Named nm:
            scanTaps(nm.inner);
          case Fn f:
            scanTaps(f.body);
          case Then t:
            scanTaps(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanTaps(v);
            }
          case Cond c:
            scanTaps(c.item);
          case ForX f:
            scanTaps(f.data);
            scanTaps(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              scanTaps(v);
            }
          case Tok t:
            scanTaps(t.value);
          default:
        }
      }

      scanTaps(root);
    }
    final screenCallbacks = <(String, String)>[];
    final tapSubst = Map<X, X>.identity();
    if (explicitTaps.isNotEmpty) {
      final takenCb = <String>{
        'key',
        'context',
        'width',
        'height',
        'size',
        'styles',
        'pictures',
        'onRequest',
        'onNavigate',
        'widget',
        ...Emitter._reservedParams,
      };
      final byKey = <(String, String), String>{};
      for (final t in explicitTaps) {
        final key = (t.role, t.type);
        final param = byKey.putIfAbsent(key, () {
          var cand = t.role;
          if (!RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(cand)) cand = 'onTap';
          var out = cand;
          var n = 2;
          while (!takenCb.add(out)) {
            out = '$cand${n++}';
          }
          screenCallbacks.add((out, t.type));
          return out;
        });
        tapSubst[t] = Lit(screenIsStateful ? 'widget.$param' : param, k: false);
      }
    }
    final (rootLocals, tree) = _renderWithHoistedLocals(
      root,
      sheet: sheet,
      subst: tapSubst.isEmpty ? null : tapSubst,
      reserved: {
        'context',
        'width',
        'height',
        'size',
        'styles',
        'pictures',
        'onRequest',
        'onNavigate',
        for (final (nm, _) in screenCallbacks) nm,
      },
    );
    final treeChildLit = tree.startsWith('const ') ? Lit(tree.substring(6), k: true) : Lit(tree, k: false);
    // The page's text style, which each text is stated over.
    final text = baseStyle == null
        ? tree
        : (sheet == null
                  ? Call('DefaultTextStyle', named: {'style': baseStyle, 'child': treeChildLit})
                  : sheet.rewrite(Call('DefaultTextStyle', named: {'style': baseStyle, 'child': treeChildLit})))
              .render(false);
    final scopeRead = _screenControllerClass != null && _screenScopeClass != null
        ? '$_screenScopeClass.of(context)'
        : null;
    String normalizeScope(String value) => scopeRead == null
        ? value
        : SharedComponents.rewriteCallSites(value, const {}, expressions: {scopeRead: '_state'});
    final normRootLocals = [for (final (k, v) in rootLocals) (k, normalizeScope(v))];
    final normText = normalizeScope(text);
    final screenReservedSize = {
      'context',
      'styles',
      'pictures',
      'onRequest',
      'onNavigate',
      for (final (nm, _) in screenCallbacks) nm,
    };
    final (sizeLocals, bodyWithSize, hoistedWithSizeRaw) = _readSizeOnceSplit(
      normRootLocals,
      normText,
      reserved: screenReservedSize,
    );
    var body = bodyWithSize;
    var hoistedWithSize = hoistedWithSizeRaw;
    final sc = sharedComponents;
    final promotedComponents = (sc != null && sc.frozen)
        ? sc.promotedFor(page.id)
        : const <String, PromotedComponentRef>{};
    final ss = sharedStyles;
    final canPrunePrivateOptionalParams = (sc == null || sc.frozen) && (ss == null || ss.frozen);
    final unusedOptionalByDef = canPrunePrivateOptionalParams
        ? _computeUnusedPrivateOptionalParams(promotedComponents.keys.toSet())
        : const <String, Set<String>>{};
    final claimedDefStateClasses = <String>{};
    var defs = [
      for (final d in definitions)
        _renderDef(
          d,
          sheet: sheet,
          claimedStateClasses: claimedDefStateClasses,
          prunedParams: unusedOptionalByDef[d.name] ?? const {},
          allPrunedParams: unusedOptionalByDef,
        ),
    ];
    var animDefs = [for (final ad in _animWidgetDefs) _renderAnimWidgetDef(ad, sheet: sheet)];
    var dataDecls = [
      for (final (nm, rec) in _toneDecls) _renderToneDecl(nm, rec, sheet: sheet),
    ];
    final finalTones = {
      for (final (i, (nm, _)) in _toneDecls.indexed)
        if (dataDecls[i].startsWith('final ')) nm,
    };
    for (final d in data) {
      dataDecls.add(_renderDataDecl(d, sheet: sheet, finalTones: finalTones));
    }
    const unfocusStmt = 'FocusManager.instance.primaryFocus?.unfocus();';
    final useRuntime = options.useCssBoxRuntime;
    final unfocusParts = [body, ...hoistedWithSize, ...defs, ...animDefs, ...dataDecls];
    final unfocusCount = unfocusParts
        .where((s) => s.contains(unfocusStmt))
        .fold<int>(0, (acc, s) => acc + unfocusStmt.allMatches(stripDartStringsAndComments(s)).length);
    final useUnfocusHelper = useRuntime
        ? (unfocusCount >= 1 && !unfocusParts.any((s) => RegExp(r'(?<![.\w])unfocus\b').hasMatch(s)))
        : (unfocusCount >= 3 && !unfocusParts.any((s) => s.contains('_unfocus')));
    usesUnfocusHelper = useUnfocusHelper;
    final runtimeInteract = useRuntime && _usesInteractHelper;
    final runtimeFocusWithin = useRuntime && _usesFocusWithinHelper;
    final runtimeFocusState = useRuntime && _usesFocusStateHelper;
    final runtimeKeyframeDriver = useRuntime && animDefs.isNotEmpty;
    final runtimeHover = useRuntime && _usesLocalHoverHelper && !_localHoverHasNotifier;
    final runtimeUnfocus = useRuntime && useUnfocusHelper;
    final shareInteract = !useRuntime && sc != null && sc.shareInteract && _usesInteractHelper;
    final shareFocusWithin = !useRuntime && sc != null && sc.shareFocusWithin && _usesFocusWithinHelper;
    final shareFocusState = !useRuntime && sc != null && sc.shareFocusState && _usesFocusStateHelper;
    final shareKeyframeDriver = !useRuntime && sc != null && sc.shareKeyframeDriver && animDefs.isNotEmpty;
    final shareLocalHover =
        sc != null && sc.shareLocalHover && _usesLocalHoverHelper && (!useRuntime || _localHoverHasNotifier);
    final sharedHoverName = useRuntime ? 'NotifierHoverRegion' : 'HoverRegion';
    final shareUnfocus = !useRuntime && sc != null && sc.shareUnfocus && useUnfocusHelper;
    final helperNames = {
      if (runtimeInteract || shareInteract) '_Interact': const PromotedComponentRef('Interact'),
      if (runtimeFocusWithin || shareFocusWithin) '_FocusWithin': const PromotedComponentRef('FocusWithin'),
      if (runtimeFocusState || shareFocusState) '_FocusState': const PromotedComponentRef('FocusState'),
      if (runtimeKeyframeDriver || shareKeyframeDriver) '_KeyframeDriver': const PromotedComponentRef('KeyframeDriver'),
      if (runtimeHover || shareLocalHover)
        '_LocalHoverRegion': PromotedComponentRef(runtimeHover ? 'HoverRegion' : sharedHoverName),
    };
    String rewriteSharedHelpers(String s) => SharedComponents.rewriteCallSites(s, helperNames, expressions: {
      if (useUnfocusHelper) unfocusStmt: (runtimeUnfocus || shareUnfocus) ? 'unfocus();' : '_unfocus();',
    });

    var stateDecls = List<String>.of(_pureStateDecls);
    var screenStateFields = List<String>.of(_screenStateFields);
    var screenStateDisposes = List<String>.of(_screenStateDisposes);
    if (useUnfocusHelper || helperNames.isNotEmpty) {
      body = rewriteSharedHelpers(body);
      hoistedWithSize = [for (final s in hoistedWithSize) rewriteSharedHelpers(s)];
      defs = [for (final s in defs) rewriteSharedHelpers(s)];
      animDefs = [for (final s in animDefs) rewriteSharedHelpers(s)];
      stateDecls = [for (final s in stateDecls) rewriteSharedHelpers(s)];
      screenStateFields = [for (final s in screenStateFields) rewriteSharedHelpers(s)];
      screenStateDisposes = [for (final s in screenStateDisposes) rewriteSharedHelpers(s)];
      dataDecls = [for (final s in dataDecls) rewriteSharedHelpers(s)];
    }

    final defNames = [for (final d in _defs) d.name];
    final animNames = [for (final a in _animWidgetDefs) a.cls];
    if (sc != null) {
      final nullableStyles = sheet?.nullableFnNames ?? const <String>{};
      final styleTypes = sheet?.declaredTypes ?? const <String, String>{};
      if (!sc.frozen) {
        for (final (i, d) in _defs.indexed) {
          if (!options.factorInteractiveComponents &&
              d.sources.any((n) => n.controlTags.isNotEmpty && !CrossScreenFactorer._isCallbackOnlyJsxNode(n))) {
            continue;
          }
          final authoredJsx = d.sources.isNotEmpty &&
              d.sources.every((n) => n.component?.name?.trim().isNotEmpty ?? false);
          sc.recordDef(
            page.id,
            defs[i],
            nullableStyleNames: nullableStyles,
            styleTypes: styleTypes,
            isAuthoredJsx: authoredJsx,
          );
        }
        for (final (i, d) in _animWidgetDefs.indexed) {
          if (!options.factorInteractiveComponents &&
              d.sources.any((n) => n.controlTags.isNotEmpty && !CrossScreenFactorer._isCallbackOnlyJsxNode(n))) {
            continue;
          }
          final authoredJsx = d.sources.isNotEmpty &&
              d.sources.every((n) => n.component?.name?.trim().isNotEmpty ?? false);
          sc.recordDef(
            page.id,
            animDefs[i],
            nullableStyleNames: nullableStyles,
            styleTypes: styleTypes,
            isAuthoredJsx: authoredJsx,
          );
        }
      } else {
        if (promotedComponents.isNotEmpty) {
          defs = [
            for (final (i, d) in defs.indexed)
              if (!promotedComponents.containsKey(defNames[i])) d,
          ];
          animDefs = [
            for (final (i, d) in animDefs.indexed)
              if (!promotedComponents.containsKey(animNames[i])) d,
          ];
          defNames.removeWhere(promotedComponents.containsKey);
          animNames.removeWhere(promotedComponents.containsKey);
          String replacePromoted(String s) => SharedComponents.rewriteCallSites(s, promotedComponents);

          body = replacePromoted(body);
          hoistedWithSize = [for (final s in hoistedWithSize) replacePromoted(s)];
          defs = [for (final s in defs) replacePromoted(s)];
          animDefs = [for (final s in animDefs) replacePromoted(s)];
          dataDecls = [for (final s in dataDecls) replacePromoted(s)];
        }
      }
    }
    final declaredNames = Map<String, String>.identity();
    // Prune any unreachable private widget / animation / data declarations left
    // orphaned by late pure-state, disclosure, or component rewrites so
    // `dart analyze` never emits `unused_element` warnings.
    {
      // Pair declarations with their defining IR entries before pruning and
      // partitioning. No name recovery from generated declarations is needed.
      final defEntries = [for (final (i, d) in defs.indexed) (defNames[i], d)];
      final animEntries = [for (final (i, d) in animDefs.indexed) (animNames[i], d)];
      final dataDeclNames = [for (final (nm, _) in _toneDecls) nm, for (final d in _dataDecls) d.name];
      final dataEntries = [for (final (i, d) in dataDecls.indexed) (dataDeclNames[i], d)];
      final reachable = <String>{};
      final queue = <String>[
        ...sizeLocals,
        ...hoistedWithSize,
        body,
        ...stateDecls,
        ...screenStateFields,
        ...screenStateDisposes,
      ];
      void scanSource(String src, List<(String?, String)> pool, Set<String> seen) {
        for (final (name, code) in pool) {
          if (name == null || seen.contains(name)) continue;
          if (RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(src)) {
            seen.add(name);
            queue.add(code);
          }
        }
      }

      final allPool = [...defEntries, ...animEntries, ...dataEntries];
      for (var i = 0; i < queue.length; i++) {
        scanSource(queue[i], allPool, reachable);
      }
      for (final (name, code) in allPool) {
        if (reachable.contains(name)) declaredNames[code] = name;
      }
      defs = [
        for (final (name, code) in defEntries)
          if (reachable.contains(name)) code,
      ];
      animDefs = [
        for (final (name, code) in animEntries)
          if (reachable.contains(name)) code,
      ];
      dataDecls = [
        for (final (name, code) in dataEntries)
          if (reachable.contains(name)) code,
      ];
    }

    final screenTokensUsed = Set<String>.from(tokens.used);
    final totalSplitItems = defs.length + animDefs.length + stateDecls.length + dataDecls.length;
    final estLines = [
      body,
      ...defs,
      ...animDefs,
      ...stateDecls,
      ...dataDecls,
    ].fold<int>(0, (acc, s) => acc + _estDeclLines(s));
    final usesSkKey = [
      ...sizeLocals,
      ...hoistedWithSize,
      body,
      ...defs,
      ...animDefs,
      ...stateDecls,
      ...screenStateFields,
      ...screenStateDisposes,
      ...dataDecls,
    ].any((s) => s.contains(_skClassName) && dartCodeReferencedIdentifiers(s).contains(_skClassName));
    final emitLocalInteract = _usesInteractHelper && !shareInteract && !runtimeInteract;
    final emitLocalFocusWithin = _usesFocusWithinHelper && !shareFocusWithin && !runtimeFocusWithin;
    final emitLocalFocusState = _usesFocusStateHelper && !shareFocusState && !runtimeFocusState;
    final emitLocalHover = _usesLocalHoverHelper && !shareLocalHover && !runtimeHover;
    final emitLocalKeyframeDriver = animDefs.isNotEmpty && !shareKeyframeDriver && !runtimeKeyframeDriver;
    final emitLocalUnfocus = useUnfocusHelper && !shareUnfocus && !runtimeUnfocus;
    final hasHelperParts =
        emitLocalInteract ||
        emitLocalFocusWithin ||
        emitLocalFocusState ||
        emitLocalHover ||
        emitLocalKeyframeDriver ||
        emitLocalUnfocus ||
        usesSkKey;
    final paths = SrcPaths(options.layout);
    final stem = fileName.replaceFirst(RegExp(r'\.dart$'), '');
    final autoSplitModular = options.layout == PackageLayout.modular && defs.length >= 2 && estLines >= 800;
    final autoSplitThreshold = options.autoSplitSectionLines;
    final autoSplitByLines =
        autoSplitThreshold != null &&
        autoSplitThreshold > 0 &&
        estLines >= autoSplitThreshold &&
        (defs.length >= 2 ||
            (defs.isNotEmpty &&
                (animDefs.isNotEmpty || stateDecls.isNotEmpty || dataDecls.isNotEmpty || hasHelperParts)) ||
            totalSplitItems >= 2);
    final splitIntoDir =
        tokens.frozen &&
        ((options.splitSections &&
                (defs.length >= 2 ||
                    (defs.isNotEmpty &&
                        (animDefs.isNotEmpty || stateDecls.isNotEmpty || dataDecls.isNotEmpty || hasHelperParts)) ||
                    (totalSplitItems >= 2 && estLines >= 120))) ||
            autoSplitModular ||
            autoSplitByLines);
    final entryRelPath = paths.screenEntry(stem, fileName, splitIntoDir: splitIntoDir);
    final stylesRelPath = paths.screenStyles(stem, stylesFileName, splitIntoDir: splitIntoDir);
    final allParts = [
      ...sizeLocals,
      ...hoistedWithSize,
      body,
      ...defs,
      ...animDefs,
      ...stateDecls,
      ...screenStateFields,
      ...screenStateDisposes,
      ...dataDecls,
    ];
    final screenCodeOnly = stripDartStringsAndComments(allParts.join('\n'));
    final referencedStyleIds = <String>{
      for (final m in RegExp(r'(?<![.\w])styles\.([A-Za-z_][A-Za-z0-9_]*)\b').allMatches(screenCodeOnly)) m[1]!,
      if (_motion.isNotEmpty) 'motion',
      if (_anims.isNotEmpty) 'animations',
    };
    final screenRefsStyles = RegExp(r'(?<![.\w])styles\.').hasMatch(screenCodeOnly);
    final constRequiredSvgs = sheet == null
        ? const <String>{}
        : _StyleSheet._findConstReferencedIds(allParts, {
            for (final e in _svgs.entries)
              if (sheet._usedSvgs.contains(e.value)) sheet._svgAliases[e.value]!,
          }, qualifierPrefix: 'styles.');
    final hardConstParts = <String>[
      ...stateDecls,
      ...screenStateFields,
      ...screenStateDisposes,
      ...dataDecls,
    ];
    final defaultParamStyleRx = RegExp(r'=\s*styles\.([A-Za-z_][A-Za-z0-9_]*)\b');
    final staticConstRx = RegExp(r'\bstatic\s+const\b[\s\S]*?;');
    final constRequiredStyleIds = <String>{
      if (sheet != null)
        ..._StyleSheet._findConstReferencedIds(
          hardConstParts,
          sheet._constByCode.values.toSet(),
          qualifierPrefix: 'styles.',
        ),
      if (sheet != null)
        for (final part in [...defs, ...animDefs]) ...[
          for (final m in defaultParamStyleRx.allMatches(part)) m[1]!,
          for (final sm in staticConstRx.allMatches(part))
            for (final rm in RegExp(r'(?<![.\w])styles\.([A-Za-z_][A-Za-z0-9_]*)\b').allMatches(sm[0]!)) rm[1]!,
        ],
    };
    final rawStylesCode = sheet?.renderFile(
      paths: paths,
      fromFile: stylesRelPath,
      constRequiredSvgs: constRequiredSvgs,
      referencedIds: referencedStyleIds,
      constRequiredStyleIds: constRequiredStyleIds,
    );
    if (sheet != null && sheet.finalizedConstNames.isNotEmpty) {
      final fin = sheet.finalizedConstNames;
      final localConstRx = RegExp(r'^\s*const\s+([A-Za-z_][A-Za-z0-9_]*)\s*=');
      final demotedLocals = <String>{};
      String stripLocal(String stmt, Set<String> refs, {String prefix = 'styles.'}) {
        final m = localConstRx.firstMatch(stmt);
        final next = _StyleSheet.stripConstAroundRefs(stmt, refs, qualifierPrefix: prefix);
        if (m != null && !next.trimLeft().startsWith('const ')) {
          demotedLocals.add(m[1]!);
        }
        return next;
      }

      for (var i = 0; i < sizeLocals.length; i++) {
        sizeLocals[i] = stripLocal(sizeLocals[i], fin);
      }
      hoistedWithSize = [for (final h in hoistedWithSize) stripLocal(h, fin)];
      body = _StyleSheet.stripConstAroundRefs(body, fin);
      // Fixed-point propagate any hoisted local `const x = ...` demoted to
      // `final x = ...` into subsequent locals and the build return `body`.
      for (var pass = 0; pass < 4 && demotedLocals.isNotEmpty; pass++) {
        final prevCount = demotedLocals.length;
        final snap = Set<String>.of(demotedLocals);
        for (var i = 0; i < sizeLocals.length; i++) {
          sizeLocals[i] = stripLocal(sizeLocals[i], snap, prefix: '');
        }
        hoistedWithSize = [for (final h in hoistedWithSize) stripLocal(h, snap, prefix: '')];
        body = _StyleSheet.stripConstAroundRefs(body, snap, qualifierPrefix: '');
        if (demotedLocals.length == prevCount) break;
      }
      defs = [for (final d in defs) _StyleSheet.stripConstAroundRefs(d, fin)];
      animDefs = [for (final d in animDefs) _StyleSheet.stripConstAroundRefs(d, fin)];
    }
    final hasStyles =
        rawStylesCode != null &&
        (screenRefsStyles || _motion.isNotEmpty || _anims.isNotEmpty || screenVars.hasUsed);
    final stylesCode = hasStyles ? rawStylesCode : null;
    stylesSource = stylesCode;
    _emittedStyles = hasStyles ? sheet : null;
    if (hasStyles && sheet != null) {
      tokens.used.addAll(sheet.usedTokens);
    }
    final stylesCodeOnly = hasStyles ? stripDartStringsAndComments(stylesCode!) : '';
    final combinedCodeOnly = hasStyles ? '$screenCodeOnly\n$stylesCodeOnly' : screenCodeOnly;
    // The width tests the lowering wrote (`if (width >= sm)`) name their
    // breakpoints in tokens.dart.
    for (final b in _bandStarts.skip(1)) {
      final name = tokens.declaredBreakpoint(b);
      if (name != null) {
        final pat = RegExp('(?:[<>]=? |[{,]\\s*)${RegExp.escape(name)}\\b');
        if (pat.hasMatch(screenCodeOnly)) {
          screenTokensUsed.add(name);
          tokens.used.add(name);
        } else if (hasStyles && pat.hasMatch(stylesCodeOnly)) {
          tokens.used.add(name);
        }
      }
    }
    final appVarsRx = RegExp(r'\b(?:AppTokens|AppColors)\.');
    final screenUsesAppVars = appVarsRx.hasMatch(screenCodeOnly);
    final screenUsesTokens = screenTokensUsed.isNotEmpty || screenUsesAppVars;
    usesPlaceholders = _slotUse.hasMatch(screenCodeOnly);
    final screenUsesDark = screenCodeOnly.contains('context.isDark');
    usesDark = combinedCodeOnly.contains('context.isDark');
    final viewportRx = RegExp(r'\bcontext\.[wh]\b');
    final bpRx = RegExp(r'\.bp(?:<[^>]+>)?\(');
    final screenUsesViewport = viewportRx.hasMatch(screenCodeOnly);
    usesViewport = viewportRx.hasMatch(combinedCodeOnly);
    final screenUsesBp = bpRx.hasMatch(screenCodeOnly);
    usesBp = bpRx.hasMatch(combinedCodeOnly);
    final hasFormControlWidgets = htmlFormControlCallRx.hasMatch(screenCodeOnly);
    final activePublicNames = <String>{..._promotedPublicNames, for (final p in promotedComponents.values) p.pubName};
    final usedPublicNames = [
      for (final pubName in activePublicNames)
        if (RegExp('(?<![.\\w])${RegExp.escape(pubName)}\\b').hasMatch(screenCodeOnly)) pubName,
    ];
    final usesComponents =
        (sc != null &&
        ((shareInteract && RegExp(r'(?<![.\w])Interact\s*\(').hasMatch(screenCodeOnly)) ||
            (shareFocusWithin && RegExp(r'(?<![.\w])FocusWithin\s*\(').hasMatch(screenCodeOnly)) ||
            (shareFocusState && RegExp(r'(?<![.\w])FocusState\s*\(').hasMatch(screenCodeOnly)) ||
            (shareKeyframeDriver && RegExp(r'(?<![.\w])KeyframeDriver\s*\(').hasMatch(screenCodeOnly)) ||
            (shareLocalHover &&
                RegExp('(?<![.\\w])${RegExp.escape(sharedHoverName)}(?:\\s*\\(|\\.cancel\\s*\\()').hasMatch(
                  screenCodeOnly,
                )) ||
            (shareUnfocus && RegExp(r'(?<![.\w])unfocus\s*\(\s*\)\s*;').hasMatch(screenCodeOnly)) ||
            usedPublicNames.isNotEmpty));
    final hasPromotedForms = sc != null && usedPublicNames.any(sc.componentUsesFormControls);
    final hasPromotedSelect = sc != null && usedPublicNames.any(sc.componentUsesSelectPopup);
    _hasControls = hasFormControlWidgets || hasPromotedForms;
    final needsRequestForForms = sc != null && sc.useRequestRuntimeForForms && hasPromotedForms;
    usesNavigation =
        routeScopeGoRx.hasMatch(screenCodeOnly) || (sc != null && usedPublicNames.any(sc.componentUsesNavigation));
    usesRequests =
        _usesTargetFragment ||
        (options.webLinks && hasFormControlWidgets) ||
        needsRequestForForms ||
        htmlRequestRuntimeRx.hasMatch(screenCodeOnly) ||
        (sc != null && usedPublicNames.any(sc.componentUsesRequests));
    final wrapFormOverlay = !usesRequests && (htmlSelectCallRx.hasMatch(screenCodeOnly) || hasPromotedSelect);
    usesFormControls = !usesRequests && (hasFormControlWidgets || wrapFormOverlay);
    // The states runtime where the code reads it: the dark scheme alone is
    // MediaQuery's. The styles' own answer decides for them, so the file they
    // import is written.
    _statesNeeded =
        (_usesStates && (_motion.isNotEmpty || _anims.isNotEmpty)) ||
        readsCssStates(screenCodeOnly) ||
        (hasStyles && screenRefsStyles && sheet!.importsCssStates);
    final screenImportsStyles =
        hasStyles && (screenRefsStyles || (_statesNeeded && (_motion.isNotEmpty || _anims.isNotEmpty)));
    final title = stripBidiControlChars(page.root.name ?? page.id);
    final usesMath = RegExp(r'(?<![.\w])math\.').hasMatch(screenCodeOnly);
    final screenUsesUi = RegExp(r'(?<![.\w])ImageFilter\b').hasMatch(screenCodeOnly);
    final screenUsesSvg = RegExp(r'(?<![.\w])(?:SvgPicture\.|SvgTheme\s*\()').hasMatch(screenCodeOnly);
    final usedInlineImages = [
      for (final e in _images.entries)
        if (!hasStyles && RegExp('(?<![.\\w])${RegExp.escape(e.value)}\\b').hasMatch(screenCodeOnly)) e,
    ];
    final screenUsesBase64 = !hasStyles && usedInlineImages.isNotEmpty;
    final screenCssBoxImports = cssBoxImportsFor(screenCodeOnly);
    final rootBodyText = [...hoistedWithSize, body].join('\n');
    final rootBodyCodeOnly = stripDartStringsAndComments(rootBodyText);
    final bodyReadsState =
        RegExp(r'context\.(state|stateOf|isOn|keyframes)\b|CssStates\.(activate|setOwnerState)\b')
            .hasMatch(rootBodyCodeOnly) ||
        (sheet != null && sheet.stateReadingFns.any((fn) => rootBodyCodeOnly.contains('styles.$fn(')));
    final motionArg = _motion.isEmpty ? '' : (hasStyles ? 'motion: styles.motion, ' : 'motion: _motion, ');
    final animsArg = _anims.isEmpty
        ? ''
        : (hasStyles ? 'animations: styles.animations, ' : 'animations: _animations, ');
    final usedGroups = {
      for (final e in _stateGroups.entries)
        if (allParts.any((s) => s.contains("group: ${str(e.key)}"))) e.key: e.value,
    };
    final groupsArg = usedGroups.isEmpty
        ? ''
        : 'groups: const {${[for (final e in usedGroups.entries) '${str(e.key)}: [${e.value.map(str).join(', ')}]'].join(', ')}}, ';
    final navNeedsBuilder =
        usesNavigation &&
        !(_statesNeeded && bodyReadsState) &&
        routeScopeGoRx.hasMatch(stripDartStringsAndComments(rootBodyText));
    final useBuilderBlock = _statesNeeded && bodyReadsState && hoistedWithSize.isNotEmpty;
    final locals = (useBuilderBlock || (navNeedsBuilder && hoistedWithSize.isNotEmpty))
        ? sizeLocals
        : [...sizeLocals, ...hoistedWithSize];
    final innerReturn = useBuilderBlock
        ? 'CssStates($motionArg$animsArg${groupsArg}child: Builder(builder: (context) { ${hoistedWithSize.join(' ')} return $body; }))'
        : _statesNeeded && bodyReadsState
        ? 'CssStates($motionArg$animsArg${groupsArg}child: Builder(builder: (context) => $body))'
        : _statesNeeded
        ? 'CssStates($motionArg$animsArg${groupsArg}child: $body)'
        : body;
    final scopedReturn = _screenUsesScope ? '$_screenScopeClass(controller: _state, child: $innerReturn)' : innerReturn;
    final tapRegionReturn = _usesTapRegionSurface ? 'TapRegionSurface(child: $scopedReturn)' : scopedReturn;
    final navArg = screenIsStateful ? 'widget.onNavigate' : 'onNavigate';
    final reqArg = screenIsStateful ? 'widget.onRequest' : 'onRequest';
    var wrappedReturn = tapRegionReturn;
    if (usesNavigation) {
      final navChild = navNeedsBuilder
          ? (hoistedWithSize.isNotEmpty
                ? 'Builder(builder: (context) { ${hoistedWithSize.join(' ')} return $wrappedReturn; })'
                : 'Builder(builder: (context) => $wrappedReturn)')
          : wrappedReturn;
      wrappedReturn = 'RouteScope(onNavigate: $navArg, child: $navChild)';
    }
    if (usesRequests) {
      final darkArg = useRuntime && _hasControls && !effectiveHasDarkScheme ? ', hasDarkStyles: false' : '';
      wrappedReturn = 'HtmlRequestScope(onRequest: $reqArg$darkArg, child: $wrappedReturn)';
    }
    if (wrapFormOverlay) {
      final darkArg = useRuntime && !effectiveHasDarkScheme ? 'hasDarkStyles: false, ' : '';
      wrappedReturn = 'FormOverlay(${darkArg}child: $wrappedReturn)';
    }
    final screenUsesPictures = RegExp(r'(?<![.\w])pictures\s*\(').hasMatch(screenCodeOnly);
    final screenUsesAsync = emitLocalKeyframeDriver || RegExp(r'(?<![.\w])Timer\b').hasMatch(screenCodeOnly);
    final screenUsesServices = _usesServicesImport || RegExp(r'(?<![.\w])LogicalKeyboardKey\.').hasMatch(screenCodeOnly);
    final screenImportsTokens =
        screenUsesTokens ||
        screenUsesPictures ||
        (!useRuntime && (screenUsesDark || screenUsesViewport || screenUsesBp));
    final screenStateClass = '_${screenClass}State';
    final interactUsesCursor =
        emitLocalInteract && (options.referenceOnly || interactCallsPassCursor(allParts));
    final helperDecls = <String>[
      if (emitLocalKeyframeDriver) keyframeDriverSource,
      if (emitLocalInteract) interactHelperSource(withCursor: interactUsesCursor),
      if (emitLocalFocusWithin) focusWithinHelperSource,
      if (emitLocalFocusState) focusStateHelperSource,
      if (emitLocalHover && _localHoverHelperSource != null) _localHoverHelperSource!,
      if (emitLocalUnfocus) 'void _unfocus() => FocusManager.instance.primaryFocus?.unfocus();',
      if (usesSkKey) 'final class $_skClassName extends ValueKey<Object> {\n  const $_skClassName(super.value);\n}',
      if (allParts.any(usesWordJoinerInterpolation))
        "/// Keeps a slash and the next letter together at a line break.\nconst _wordJoiner = r'\\u2060';".replaceAll(
          r"r'\u2060'",
          r"'\u2060'",
        ),
    ];

    _screenHelpers
      ..clear()
      ..addAll([
        if (emitLocalKeyframeDriver) '_KeyframeDriver',
        if (emitLocalInteract) '_Interact',
        if (emitLocalFocusWithin) '_FocusWithin',
        if (emitLocalFocusState) '_FocusState',
        if (emitLocalHover) '_LocalHoverRegion',
        if (emitLocalUnfocus) '_unfocus',
        if (usesSkKey) _skClassName,
        if (allParts.any(usesWordJoinerInterpolation)) '_wordJoiner',
      ]);
    for (final (i, name) in _screenHelpers.indexed) {
      declaredNames[helperDecls[i]] = name;
    }
    _declarationModules
      ..clear()
      ..addEntries(declaredNames.values.map((name) => MapEntry(name, entryRelPath)));
    partFiles.clear();
    final partNames = <String>[];
    relativePath = entryRelPath;
    stylesRelativePath = stylesRelPath;
    if (splitIntoDir) {
      final builtParts = _partitionPartFiles(
        stem: stem,
        defs: defs,
        animDefs: animDefs,
        stateDecls: stateDecls,
        dataDecls: dataDecls,
        helperDecls: helperDecls,
      );
      for (final MapEntry(key: partFile, value: decls) in builtParts.entries) {
        for (final decl in decls) {
          if (declaredNames[decl] case final name?) _declarationModules[name] = paths.screenPart(stem, partFile);
        }
        partNames.add(partFile);
        partFiles[paths.screenPart(stem, partFile)] = [
          "part of '$fileName';",
          for (final d in decls) ...['', d],
          '',
        ].join('\n');
      }
      partNames.sort();
    }

    final ctorParams = [
      'super.key',
      if (usesRequests) 'this.onRequest',
      if (usesNavigation) 'this.onNavigate',
      for (final (nm, _) in screenCallbacks) 'this.$nm',
    ].join(', ');
    String imp(String to) => "import '${SrcPaths.relativeUri(entryRelPath, to)}';";
    final screenUsesCssBoxRuntime =
        useRuntime &&
        (usesRequests ||
            usesNavigation ||
            wrapFormOverlay ||
            hasFormControlWidgets ||
            screenUsesDark ||
            screenUsesViewport ||
            screenUsesBp ||
            usesCssBoxRuntime(screenCodeOnly, stripped: true));
    final screenUsesCssBoxStates = useRuntime && _statesNeeded;
    final allScreenCssBoxImports = <String>[
      ...screenCssBoxImports,
      if (screenUsesCssBoxRuntime) "import 'package:css_box/runtime.dart';",
      if (screenUsesCssBoxStates) "import 'package:css_box/states.dart';",
    ];
    final relImports = <String>[
      if (usesComponents) imp(paths.components),
      if (!useRuntime && _statesNeeded) imp(paths.cssStates),
      if (!useRuntime && usesFormControls) imp(paths.formControls),
      if (!useRuntime && usesRequests) imp(paths.htmlRequest),
      if (!useRuntime && usesNavigation) imp(paths.navigation),
      if (usesPlaceholders) imp(paths.placeholders),
      if (screenImportsStyles) "import '${SrcPaths.relativeUri(entryRelPath, stylesRelPath)}' as styles;",
      if (screenImportsTokens) imp(paths.tokens),
    ]..sort();
    final screenFoundationSymbols = <String>[
      if (RegExp(r'(?<![.\w])TargetPlatform\.').hasMatch(screenCodeOnly)) 'TargetPlatform',
      if (RegExp(r'(?<![.\w])defaultTargetPlatform\b').hasMatch(screenCodeOnly)) 'defaultTargetPlatform',
      if (RegExp(r'(?<![.\w])kIsWeb\b').hasMatch(screenCodeOnly)) 'kIsWeb',
    ];
    final screenMaterialSymbols = <String>[
      if (RegExp(r'(?<![.\w])Checkbox\s*\(').hasMatch(screenCodeOnly)) 'Checkbox',
      if (RegExp(r'(?<![.\w])Icons\.').hasMatch(screenCodeOnly)) 'Icons',
      if (RegExp(r'(?<![.\w])LinearProgressIndicator\s*\(').hasMatch(screenCodeOnly)) 'LinearProgressIndicator',
      if (RegExp(r'(?<![.\w])Radio\s*\(').hasMatch(screenCodeOnly)) 'Radio',
    ];
    _importsCssBox = screenCssBoxImports.isNotEmpty;
    _importsCssBoxRuntime = screenUsesCssBoxRuntime;
    _importsMaterial = screenMaterialSymbols.isNotEmpty;
    return [
      '// Generated by h2f from ${page.id}.',
      if (screenUsesAsync) "import 'dart:async' show Timer;",
      if (usesMath) "import 'dart:math' as math;",
      if (screenUsesBase64) "import 'dart:convert' show base64Decode;",
      if (screenUsesUi) "import 'dart:ui' show ImageFilter;",
      if (screenUsesAsync || usesMath || screenUsesUi || screenUsesBase64) '',
      ...allScreenCssBoxImports,
      if (screenFoundationSymbols.isNotEmpty)
        "import 'package:flutter/foundation.dart' show ${screenFoundationSymbols.join(', ')};",
      if (screenMaterialSymbols.isNotEmpty) '// ignore: deprecated_member_use',
      if (screenMaterialSymbols.isNotEmpty)
        "import 'package:flutter/material.dart' show ${screenMaterialSymbols.join(', ')};",
      if (screenUsesServices) "import 'package:flutter/services.dart' show LogicalKeyboardKey;",
      "import 'package:flutter/widgets.dart';",
      if (screenUsesSvg) "import 'package:flutter_svg/flutter_svg.dart';",
      if (relImports.isNotEmpty) '',
      ...relImports,
      if (partNames.isNotEmpty) '',
      for (final p in partNames) "part '$p';",
      '',
      '/// ${title.replaceAll(RegExp(r'\s+'), ' ').trim()}.',
      if (!screenIsStateful) ...[
        'class $screenClass extends StatelessWidget {',
        '  const $screenClass({$ctorParams});',
        if (usesRequests || usesNavigation || screenCallbacks.isNotEmpty) '',
        if (usesRequests) '  final HtmlRequestHandler? onRequest;',
        if (usesNavigation) '  final RouteHandler? onNavigate;',
        for (final (nm, ty) in screenCallbacks) '  final $ty $nm;',
        '',
        '  @override',
        '  Widget build(BuildContext context) {',
        for (final l in locals) '    $l',
        '    return $wrappedReturn;',
        '  }',
        '}',
      ] else ...[
        'class $screenClass extends StatefulWidget {',
        '  const $screenClass({$ctorParams});',
        if (usesRequests || usesNavigation || screenCallbacks.isNotEmpty) '',
        if (usesRequests) '  final HtmlRequestHandler? onRequest;',
        if (usesNavigation) '  final RouteHandler? onNavigate;',
        for (final (nm, ty) in screenCallbacks) '  final $ty $nm;',
        '',
        '  @override',
        '  State<$screenClass> createState() => $screenStateClass();',
        '}',
        '',
        'class $screenStateClass extends State<$screenClass> {',
        if (_screenControllerClass != null) '  late final _state = $_screenControllerClass();',
        for (final f in screenStateFields) '  $f',
        '',
        '  @override',
        '  void dispose() {',
        if (_screenControllerClass != null) '    _state.dispose();',
        for (final d in screenStateDisposes) '    $d',
        '    super.dispose();',
        '  }',
        '',
        '  @override',
        '  Widget build(BuildContext context) {',
        for (final l in locals) '    $l',
        '    return $wrappedReturn;',
        '  }',
        '}',
      ],
      if (!splitIntoDir) ...[
        for (final d in defs) ...['', d],
        for (final h in helperDecls) ...['', h],
        for (final d in animDefs) ...['', d],
        for (final d in stateDecls) ...['', d],
        for (final d in dataDecls) ...['', d],
      ],
      if (!hasStyles) ...[
        for (final d in screenVars.declarations()) ...['', d],
        for (final d in _StyleSheet._factorSvgTemplates(
          [
            for (final e in _svgs.entries)
              if (RegExp('(?<![.\\w])${RegExp.escape(e.value)}\\b').hasMatch(screenCodeOnly)) (e.value, e.key),
          ],
          _libraryReservedNames(),
          constRequired: _StyleSheet._findConstReferencedIds(allParts, {
            for (final e in _svgs.entries)
              if (RegExp('(?<![.\\w])${RegExp.escape(e.value)}\\b').hasMatch(screenCodeOnly)) e.value,
          }),
          allowLoops: !options.referenceOnly,
        )) ...['', d],
        for (final e in usedInlineImages) ...['', "final ${e.value} = base64Decode('${e.key}');"],
        if (_motion.isNotEmpty) ...[
          '',
          '/// Each element\'s transitions, going to a state (and coming back,',
          '/// where that differs).',
          'const _motion = <String, Map<String, Timing>>{',
          for (final e in _motion.entries)
            "  ${str(_so(e.key))}: {${[for (final m in e.value.entries) "${str(Emitter._motionKey(_so(e.key), _sk(m.key)))}: ${_bandTiming(m.value)}"].join(', ')}},",
          '};',
        ],
        ...() {
          final motionText = [
            for (final e in _motion.entries)
              for (final m in e.value.entries) _bandTiming(m.value),
          ].join(' ');
          final usedTimings = [
            for (final t in _timingNames.entries)
              if (RegExp('(?<![.\\w])${RegExp.escape(t.value)}\\b').hasMatch(screenCodeOnly) ||
                  motionText.contains(t.value))
                'const ${t.value} = ${t.key};',
          ];
          return [if (usedTimings.isNotEmpty) '', ...usedTimings];
        }(),
        if (_anims.isNotEmpty) ...[
          '',
          '/// The animations, by element.',
          'const _animations = <String, CssAnimation>{',
          for (final e in _anims.entries) '  ${str(_sk(e.key))}: ${e.value},',
          '};',
        ],
      ],
      '',
    ].join('\n');
  }

  Map<String, List<String>> _partitionPartFiles({
    required String stem,
    required List<String> defs,
    required List<String> animDefs,
    required List<String> stateDecls,
    required List<String> dataDecls,
    required List<String> helperDecls,
  }) {
    final usedNames = <String>{stem, '${stem}_styles'};
    String claimPart(String base) {
      var name = base;
      if (usedNames.add(name)) return '$name.dart';
      for (var i = 0; ; i++) {
        final suffix = _StyleSheet._alphaSuffix(i + 1).toLowerCase();
        name = '${base}_$suffix';
        if (usedNames.add(name)) return '$name.dart';
      }
    }

    // Reserve role part filenames dynamically BEFORE section parts so a screen
    // named `state.html`, `data.html`, `animations.html`, or `helpers.html`
    // never collides with its own entry file (`part of 'state.dart'`).
    final statePart = stateDecls.isNotEmpty ? claimPart('state') : null;
    final animPart = animDefs.isNotEmpty ? claimPart('animations') : null;
    final dataPart = dataDecls.isNotEmpty ? claimPart('data') : null;
    final helpersPart = helperDecls.isNotEmpty ? claimPart('helpers') : null;

    String nameForDecl(String decl) {
      final m = RegExp(r'\bclass\s+_?([A-Za-z][A-Za-z0-9]*)').firstMatch(decl);
      return m == null ? 'section' : _camelToSnake(m[1]!);
    }

    final parts = <String, List<String>>{};
    final groups = <List<String>>[];
    var cur = <String>[];
    var curLines = 0;
    for (final d in defs) {
      final dLines = _estDeclLines(d);
      if (cur.isNotEmpty && (curLines + dLines > 280 || (dLines >= 100 && curLines >= 60))) {
        groups.add(cur);
        cur = <String>[];
        curLines = 0;
      }
      cur.add(d);
      curLines += dLines;
    }
    if (cur.isNotEmpty) groups.add(cur);

    for (final g in groups) {
      final base = nameForDecl(g.first);
      parts[claimPart(base)] = g;
    }
    if (statePart != null) parts[statePart] = stateDecls;
    if (animPart != null) parts[animPart] = animDefs;
    if (dataPart != null) parts[dataPart] = dataDecls;
    if (helpersPart != null) parts[helpersPart] = helperDecls;
    return parts;
  }

  /// Makes every read of a hoisted list or tone that cannot be `const` a
  /// variable's, so that nothing around it is written `const` either.
  (X, List<_Def>, List<_DataDecl>) _prepareForPrint() {
    bool isConst(X x) => _isConstDataExpr(x) && _isConstSafeRenderedCode(x.render(true));
    final names = {
      for (final (name, rec) in _toneDecls)
        if (!isConst(rec)) name,
      for (final d in _dataDecls)
        if (!d.items.every(isConst)) d.name,
    };
    if (names.isEmpty) return (_tree!, _defs, _dataDecls);

    X asVariables(X root, Map<X, X> kept) {
      final memo = Map<X, X>.identity();
      X walk(X x) {
        if (kept.containsKey(x)) return x;
        return memo[x] ??= x is Lit && x.stringValue == null && names.contains(x.code)
            ? Param(x.code)
            : x.mapChildren(walk);
      }

      return walk(root);
    }

    // Renders run multiple times for token discovery and promotion. Keep
    // the lowered IR and substitution identities intact across these passes.
    _Def prepareDef(_Def d) {
      final body = asVariables(d.body, d.subst);
      if (identical(body, d.body)) return d;
      return _Def(d.name, d.params, body, d.subst, d.silent,
          doc: d.doc, sources: d.sources, roles: d.roles, recordFields: d.recordFields, owners: d.owners)
        ..acceptKey = d.acceptKey
        ..localStates.addAll(d.localStates)
        ..localGroups.addAll(d.localGroups)
        ..localDisclosures.addAll(d.localDisclosures);
    }
    return (
      asVariables(_tree!, const {}),
      _defs.map(prepareDef).toList(),
      [for (final d in _dataDecls)
        _DataDecl(d.name, d.elementType, [for (final row in d.items) asVariables(row, const {})], d.params, d.sources)],
    );
  }

  String _renderDataDecl(_DataDecl d, {_StyleSheet? sheet, Set<String> finalTones = const {}}) {
    final ctx = _StyleSheet._cleanCtx(d.name);
    final items = sheet == null ? d.items : [for (final item in d.items) sheet.rewrite(item, ctx: ctx)];
    bool readsFinal(String code) => finalTones.any((t) => RegExp('\\b${RegExp.escape(t)}\\b').hasMatch(code));
    if (items.every(_isConstDataExpr)) {
      final rendered = [for (final item in items) item.render(true)];
      if (rendered.every((code) => _isConstSafeRenderedCode(code) && !readsFinal(code))) {
        return 'const ${d.name} = <${d.elementType}>[${rendered.join(', ')},];';
      }
    }
    final rendered = [for (final item in items) item.render(false)];
    return 'final ${d.name} = <${d.elementType}>[${rendered.join(', ')},];';
  }

  String _renderToneDecl(String name, RecordX rec, {_StyleSheet? sheet}) {
    final target = sheet == null ? rec : sheet.rewrite(rec, ctx: _StyleSheet._cleanCtx(name));
    if (_isConstDataExpr(target)) {
      final rendered = target.render(true);
      if (_isConstSafeRenderedCode(rendered)) return 'const $name = $rendered;';
    }
    return 'final $name = ${target.render(false)};';
  }

  static String _alphaSuffix(int index) {
    if (index == 1) return 'Alt';
    var n = index - 1;
    final chars = <int>[];
    while (n > 0) {
      chars.add(97 + (n % 26));
      n ~/= 26;
    }
    final raw = String.fromCharCodes(chars.reversed);
    return raw[0].toUpperCase() + raw.substring(1);
  }

  /// Renders [root], hoisting any unextracted [Ref] (`call == null`) shared
  /// across `>= 2` sites in this lexical scope (e.g. both sides of a responsive
  /// `width >= X` `bandFork`) into a single `final <name> = ...;` local.
  (List<(String, String)>, String) _renderWithHoistedLocals(
    X root, {
    required Set<String> reserved,
    _StyleSheet? sheet,
    String ctx = '',
    Map<X, X>? subst,
    Map<String, String>? owners,
  }) {
    final counts = Map<Ref, int>.identity();
    final unguardedRef = Set<Ref>.identity();
    final postOrder = <Ref>[];
    // What stands here for a parameter is written as the parameter: made a local
    // of its own, every use of the widget would show what the first one gave it.
    final initSubst = subst ?? const <X, X>{};

    void scan(X x, {required bool inGuard}) {
      if (initSubst.containsKey(x)) return;
      switch (x) {
        case Ref r:
          if (r.call != null) {
            scan(r.call!, inGuard: inGuard);
            return;
          }
          if (r.pinned) {
            scan(r.body, inGuard: inGuard);
            return;
          }
          if (!inGuard) unguardedRef.add(r);
          final prev = counts[r];
          if (prev != null) {
            counts[r] = prev + 1;
            return; // Stop: don't over-count inner Refs of an already-shared Ref.
          }
          counts[r] = 1;
          scan(r.body, inGuard: inGuard);
          postOrder.add(r);
        case Fn _ || ForX _:
          return; // Separate lexical scope (`builder: (context) =>` or loop binder).
        case Sel s:
          scan(s.flag, inGuard: inGuard);
          scan(s.on, inGuard: true);
          scan(s.off, inGuard: true);
        case Call c:
          for (final p in c.pos) {
            scan(p, inGuard: inGuard);
          }
          for (final v in c.named.values) {
            scan(v, inGuard: inGuard);
          }
        case MapX m:
          for (final i in m.items) {
            scan(i, inGuard: inGuard);
          }
        case ListX l:
          for (final i in l.items) {
            scan(i, inGuard: inGuard);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            scan(v, inGuard: inGuard);
          }
        case Named nm:
          scan(nm.inner, inGuard: inGuard);
        case Then t:
          scan(t.target, inGuard: inGuard);
        case Pick p:
          final guarded = inGuard || p.runs.length > 1;
          for (final (_, v) in p.runs) {
            scan(v, inGuard: guarded);
          }
        case Cond c:
          scan(c.item, inGuard: true);
        case Lit _ || Tok _ || Param _ || Tap _:
          return;
      }
    }

    scan(root, inGuard: false);
    final shared = [
      for (final r in postOrder)
        if (counts[r]! >= 2 &&
            Emitter._widgets(r.body) >= 3 &&
            (unguardedRef.contains(r) || !_hasNullAssertion(r.body, initSubst)))
          r,
    ];
    final usedNames = Set<String>.from(reserved)..addAll(Emitter._reservedParams);

    bool hasSharedRefsInScope(X bodyRoot) {
      final innerCounts = Map<Ref, int>.identity();
      var found = false;
      void scanInner(X x) {
        if (found || initSubst.containsKey(x)) return;
        switch (x) {
          case Ref r:
            if (r.call != null) {
              scanInner(r.call!);
              return;
            }
            if (r.pinned) {
              scanInner(r.body);
              return;
            }
            final prev = innerCounts[r];
            if (prev != null) {
              if (Emitter._widgets(r.body) >= 3) found = true;
              return;
            }
            innerCounts[r] = 1;
            scanInner(r.body);
          case Fn _ || ForX _:
            return;
          case Call c:
            c.pos.forEach(scanInner);
            c.named.values.forEach(scanInner);
          case MapX m:
            m.items.forEach(scanInner);
          case ListX l:
            l.items.forEach(scanInner);
          case RecordX r:
            for (final (_, v) in r.fields) {
              scanInner(v);
            }
          case Named nm:
            scanInner(nm.inner);
          case Then t:
            scanInner(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanInner(v);
            }
          case Cond c:
            scanInner(c.item);
          case Lit _ || Tok _ || Param _ || Tap _:
            return;
        }
      }

      scanInner(bodyRoot);
      return found;
    }

    bool hasBranchingInScope(X bodyRoot) {
      var found = false;
      void walk(X x) {
        if (found || initSubst.containsKey(x)) return;
        switch (x) {
          case Sel _ || Pick _ || Cond _:
            found = true;
          case Ref r:
            walk(r.call ?? r.body);
          case Call c:
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
          case MapX m:
            m.items.forEach(walk);
          case ListX l:
            l.items.forEach(walk);
          case Named nm:
            walk(nm.inner);
          case Then t:
            walk(t.target);
          case Fn _ || ForX _ || Lit _ || Param _ || Tap _ || Tok _ || RecordX _:
            return;
        }
      }

      walk(bodyRoot);
      return found;
    }

    X hoistBuilderFns(X x, Map<X, X> activeSubst) {
      if (activeSubst.containsKey(x)) return x;
      switch (x) {
        case Sel s:
          final on = hoistBuilderFns(s.on, activeSubst), off = hoistBuilderFns(s.off, activeSubst);
          return identical(on, s.on) && identical(off, s.off)
              ? s
              : Sel(s.attr, s.flag, on, off, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = hoistBuilderFns(p, activeSubst);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final v = e.value;
            if (e.key == 'builder' && v is Fn && !activeSubst.containsKey(v)) {
              if (hasSharedRefsInScope(v.body) || hasBranchingInScope(v.body)) {
                final fnParams = {
                  for (final p in v.params.split(','))
                    if (p.trim().isNotEmpty && p.trim() != '_') p.trim(),
                };
                final (innerLocals, innerBody) = _renderWithHoistedLocals(
                  v.body,
                  reserved: {...usedNames, ...fnParams},
                  sheet: sheet,
                  ctx: ctx,
                  subst: activeSubst,
                  owners: owners,
                );
                if (innerLocals.isNotEmpty) {
                  final stmts = [for (final (k, rhs) in innerLocals) localDecl(k, rhs)];
                  named[e.key] = Lit('(${v.params}) { ${stmts.join(' ')} return $innerBody; }', k: false);
                  diff = true;
                  continue;
                }
              }
              final nb = hoistBuilderFns(v.body, activeSubst);
              if (!identical(nb, v.body)) {
                named[e.key] = Fn(v.params, nb);
                diff = true;
                continue;
              }
              named[e.key] = v;
              continue;
            }
            final nv = hoistBuilderFns(v, activeSubst);
            if (!identical(nv, v)) diff = true;
            named[e.key] = nv;
          }
          return diff ? c.rebuild(pos: pos, named: named) : c;
        case MapX m:
          var diff = false;
          final items = [
            for (final i in m.items)
              () {
                final ni = hoistBuilderFns(i, activeSubst);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? MapX(m.keys, items) : m;
        case TypedListX tl:
          var diff = false;
          final items = [
            for (final i in tl.items)
              () {
                final ni = hoistBuilderFns(i, activeSubst);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? TypedListX(tl.elementType, items) : tl;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = hoistBuilderFns(i, activeSubst);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? ListX(items) : l;
        case Named nm:
          final ni = hoistBuilderFns(nm.inner, activeSubst);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = hoistBuilderFns(f.body, activeSubst);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = hoistBuilderFns(t.target, activeSubst);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = hoistBuilderFns(v, activeSubst);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = hoistBuilderFns(c.item, activeSubst);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case Ref r:
          if (r.call != null) return r;
          final nb = hoistBuilderFns(r.body, activeSubst);
          return identical(nb, r.body)
              ? r
              : Ref(
                  nb,
                  hint: r.hint,
                  forced: r.forced,
                  name: r.name,
                  id: r.id,
                  extractable: r.extractable,
                  pinned: r.pinned,
                  paintBoundary: r.paintBoundary,
                );
        default:
          return x;
      }
    }

    bool isHoistableWidgetCall(Call c) {
      final base = c.name.contains('.') ? c.name.split('.').first : c.name;
      if (base.isEmpty) return false;
      final firstCh = base.codeUnitAt(0);
      // Allow private widget classes (`_Card`, `_Pin`) and uppercase Flutter/css_box widgets.
      final isWidgetName =
          (firstCh == 95 && base.length > 1 && base.codeUnitAt(1) >= 65 && base.codeUnitAt(1) <= 90) ||
          (firstCh >= 65 && firstCh <= 90);
      if (!isWidgetName) return false;
      const nonWidgets = {
        'TextStyle',
        'BoxDecoration',
        'ShapeDecoration',
        'OuterShadow',
        'InnerShadow',
        'EdgeInsets',
        'EdgeInsetsDirectional',
        'BorderRadius',
        'Border',
        'BorderSide',
        'Radius',
        'BoxConstraints',
        'Color',
        'Offset',
        'Size',
        'Alignment',
        'AlignmentDirectional',
        'LinearGradient',
        'RadialGradient',
        'SweepGradient',
        'GradientRotation',
        'BoxShadow',
        'Shadow',
        'FontFeature',
        'FontVariation',
        'Duration',
        'Cubic',
        'Matrix4',
        'Rect',
        'HtmlRequest',
        'Key',
        'ValueKey',
        '_Sk',
        'GlobalKey',
        'ObjectKey',
        'UniqueKey',
        'TextSpan',
        'WidgetSpan',
        'InlineFont',
        'FaceMetrics',
        'TrackSize',
        'AutoEdges',
        'SvgTheme',
        'SingleActivator',
        'Listenable',
        'Timing',
        'Steps',
        'CssState',
        'StateOwner',
        'StateToggle',
        'CssStates',
        'MediaQueryData',
      };
      if (nonWidgets.contains(base) || base == _skClassName) return false;
      return true;
    }

    String claimHintLocal(String hint) {
      final raw = hint.replaceAll(RegExp(r'[^A-Za-z0-9]+'), ' ').trim();
      final words = raw.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      var base = words.isEmpty
          ? 'section'
          : [
              words.first.toLowerCase(),
              for (final w in words.skip(1)) w[0].toUpperCase() + w.substring(1).toLowerCase(),
            ].join();
      base = base.replaceFirst(RegExp(r'\d+$'), '');
      if (base.isEmpty || !RegExp(r'^[a-z]').hasMatch(base)) base = 'section';
      if (base.length > 26) base = base.substring(0, 26);
      var cand = base;
      for (var s = 1; usedNames.contains(cand) || tokens.isTaken(cand); s++) {
        cand = '$base${_alphaSuffix(s)}';
      }
      usedNames.add(cand);
      return cand;
    }

    /// Structurally hoists repeated identical widget subtrees (e.g. a
    /// `Positioned.fill(LayoutBuilder(...))` placed in two z-index slots or
    /// repeated `_Card(...)` calls across a responsive breakpoint ternary) into
    /// `final <name> = ...;` locals within this scope.
    X hoistStructuralDuplicates(X node, List<(String, String)> hoistedOut, Map<X, X> activeSubst) {
      // Pass 1: render candidate widget Calls and count identical code occurrences
      // within this lexical scope (never descending into ForX, Fn bodies, or
      // already-substituted Refs).
      final codeOf = Map<Call, String>.identity();
      final codeCounts = <String, int>{};
      final unguardedCode = <String>{};
      final codeOrder = <String>[];
      final sampleCall = <String, Call>{};

      bool hasUnsafeKey(String code) =>
          code.contains('GlobalKey(') ||
          code.contains('ValueKey(') ||
          code.contains('$_skClassName(') ||
          code.contains('Key(');

      void collect(X x, {required bool inGuard}) {
        if (activeSubst.containsKey(x)) return;
        switch (x) {
          case Sel s:
            collect(s.on, inGuard: true);
            collect(s.off, inGuard: true);
          case Call c:
            if (isHoistableWidgetCall(c)) {
              final code = c.render(false);
              final isFlexWrapper = c.name == 'Flexible' || c.name == 'Expanded';
              final minLen = c.name.startsWith('_') ? 65 : (isFlexWrapper ? 110 : 75);
              if (code.length >= minLen && !hasUnsafeKey(code)) {
                codeOf[c] = code;
                if (!inGuard) unguardedCode.add(code);
                final prev = codeCounts[code];
                if (prev == null) {
                  codeCounts[code] = 1;
                  codeOrder.add(code);
                  sampleCall[code] = c;
                } else {
                  codeCounts[code] = prev + 1;
                  return; // Don't double-count descendants of an already-repeated subtree.
                }
              }
            }
            for (final p in c.pos) {
              collect(p, inGuard: inGuard);
            }
            for (final v in c.named.values) {
              collect(v, inGuard: inGuard);
            }
          case MapX m:
            for (final i in m.items) {
              collect(i, inGuard: inGuard);
            }
          case ListX l:
            for (final i in l.items) {
              collect(i, inGuard: inGuard);
            }
          case Named nm:
            collect(nm.inner, inGuard: inGuard);
          case Then t:
            collect(t.target, inGuard: inGuard);
          case Pick p:
            final guarded = inGuard || p.runs.length > 1;
            for (final (_, v) in p.runs) {
              collect(v, inGuard: guarded);
            }
          case Cond c:
            collect(c.item, inGuard: true);
          case Ref r:
            collect(r.call ?? r.body, inGuard: inGuard);
          case Fn _ || ForX _ || Lit _ || Tok _ || Param _ || Tap _ || RecordX _:
            return;
        }
      }

      collect(node, inGuard: false);

      // Keep only outer repeated candidates (if a smaller repeated code only occurs
      // strictly inside a larger repeated code, skip it by recounting after
      // stopping at repeated calls). Never hoist a branch-guarded expression
      // containing a postfix null-check `!` above its guarding `Sel`/`Cond`.
      final repeated = <String>{
        for (final code in codeOrder)
          if ((codeCounts[code] ?? 0) >= 2 &&
              (unguardedCode.contains(code) ||
                  (!_codeHasNullAssertion(code) && !_hasNullAssertion(sampleCall[code]!, activeSubst))))
            code,
      };
      if (repeated.isEmpty) return node;

      final topCounts = <String, int>{};
      final topOrder = <String>[];
      void countTop(X x) {
        if (activeSubst.containsKey(x)) return;
        switch (x) {
          case Sel s:
            countTop(s.on);
            countTop(s.off);
          case Call c:
            final code = codeOf[c];
            if (code != null && repeated.contains(code)) {
              if (!topCounts.containsKey(code)) topOrder.add(code);
              topCounts[code] = (topCounts[code] ?? 0) + 1;
              return;
            }
            c.pos.forEach(countTop);
            c.named.values.forEach(countTop);
          case MapX m:
            m.items.forEach(countTop);
          case ListX l:
            l.items.forEach(countTop);
          case Named nm:
            countTop(nm.inner);
          case Then t:
            countTop(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              countTop(v);
            }
          case Cond c:
            countTop(c.item);
          case Ref r:
            countTop(r.call ?? r.body);
          case Fn _ || ForX _ || Lit _ || Tok _ || Param _ || Tap _ || RecordX _:
            return;
        }
      }

      countTop(node);
      final nameByCode = <String, String>{};
      for (final code in topOrder) {
        if ((topCounts[code] ?? 0) < 2) continue;
        final c = sampleCall[code]!;
        final rawHint = c.name.startsWith('_') ? c.name.substring(1) : c.name.split('.').first;
        final localName = claimHintLocal(rawHint);
        hoistedOut.add((localName, code));
        nameByCode[code] = localName;
      }
      if (nameByCode.isEmpty) return node;

      X replaceDup(X x) {
        if (activeSubst.containsKey(x)) return x;
        switch (x) {
          case Sel s:
            final on = replaceDup(s.on), off = replaceDup(s.off);
            return identical(on, s.on) && identical(off, s.off)
                ? s
                : Sel(s.attr, s.flag, on, off, renames: s.renames, otherOn: s.otherOn);
          case Call c:
            final code = codeOf[c];
            if (code != null && nameByCode.containsKey(code)) {
              final localName = nameByCode[code]!;
              return c.k && isWholeConstExpr(code) ? Lit(localName, k: true) : Param(localName);
            }
            var diff = false;
            final pos = [
              for (final p in c.pos)
                () {
                  final np = replaceDup(p);
                  if (!identical(np, p)) diff = true;
                  return np;
                }(),
            ];
            final named = <String, X>{};
            for (final e in c.named.entries) {
              final nv = replaceDup(e.value);
              if (!identical(nv, e.value)) diff = true;
              named[e.key] = nv;
            }
            return diff ? c.rebuild(pos: pos, named: named) : c;
          case ListX l:
            var diff = false;
            final items = [
              for (final i in l.items)
                () {
                  final ni = replaceDup(i);
                  if (!identical(ni, i)) diff = true;
                  return ni;
                }(),
            ];
            return diff ? l.rebuild(items) : l;
          case Named nm:
            final ni = replaceDup(nm.inner);
            return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case Then t:
            final nt = replaceDup(t.target);
            return identical(nt, t.target) ? t : Then(nt, t.suffix);
          case Pick p:
            var diff = false;
            final runs = [
              for (final (bp, v) in p.runs)
                () {
                  final nv = replaceDup(v);
                  if (!identical(nv, v)) diff = true;
                  return (bp, nv);
                }(),
            ];
            return diff ? Pick(runs, p.tokens) : p;
          case Cond c:
            final ni = replaceDup(c.item);
            return identical(ni, c.item) ? c : c.withItem(ni);
          case Ref r:
            if (r.call != null) {
              final nc = replaceDup(r.call!);
              return identical(nc, r.call) ? r : nc;
            }
            final nb = replaceDup(r.body);
            return identical(nb, r.body)
                ? r
                : Ref(
                    nb,
                    hint: r.hint,
                    forced: r.forced,
                    name: r.name,
                    id: r.id,
                    extractable: r.extractable,
                    pinned: r.pinned,
                    paintBoundary: r.paintBoundary,
                  );
          case Fn _ || ForX _ || Lit _ || Tok _ || Param _ || Tap _ || RecordX _:
            return x;
        }
      }

      return replaceDup(node);
    }

    /// Collapses consecutive `Positioned.fill(child: LayoutBuilder(builder:
    /// (context, box) => Stack(clipBehavior: Clip.none, children: [...]))`
    /// siblings inside a `Stack` (including conditional `if (cond) Positioned.fill(...)`
    /// items) into a single shared `LayoutBuilder` + inner `Stack`, cutting 9 lines
    /// of boilerplate per percentage-positioned sibling while preserving exact
    /// paint order, constraints, and hit-testing.
    List<X>? unwrapPosFill(X item, Map<X, X> activeSubst) {
      if (activeSubst.containsKey(item)) return null;
      if (item is Ref) {
        if (item.call != null) return null;
        return unwrapPosFill(item.body, activeSubst);
      }
      if (item is Cond) {
        final inner = unwrapPosFill(item.item, activeSubst);
        if (inner == null) return null;
        return [for (final c in inner) item.withItem(c)];
      }
      if (item is Call && item.name == 'Positioned.fill' && item.pos.isEmpty && item.named.length == 1) {
        var lb = item.named['child'];
        while (lb is Ref && lb.call == null && !activeSubst.containsKey(lb)) {
          lb = lb.body;
        }
        if (lb is Call && lb.name == 'LayoutBuilder' && lb.pos.isEmpty && lb.named.length == 1) {
          final fn = lb.named['builder'];
          if (fn is Fn && fn.params == 'context, box') {
            var st = fn.body;
            while (st is Ref && st.call == null && !activeSubst.containsKey(st)) {
              st = st.body;
            }
            if (st is Call &&
                st.name == 'Stack' &&
                st.pos.isEmpty &&
                st.named.length == 2 &&
                st.named['clipBehavior'] is Lit &&
                (st.named['clipBehavior'] as Lit).code == 'Clip.none' &&
                st.named['children'] is ListX) {
              return (st.named['children'] as ListX).items;
            }
          }
        }
      }
      return null;
    }

    X mergeAdjacentPosBuilders(X x, Map<X, X> activeSubst) {
      if (activeSubst.containsKey(x)) return x;
      switch (x) {
        case Sel s:
          final on = mergeAdjacentPosBuilders(s.on, activeSubst);
          final off = mergeAdjacentPosBuilders(s.off, activeSubst);
          return identical(on, s.on) && identical(off, s.off)
              ? s
              : Sel(s.attr, s.flag, on, off, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = mergeAdjacentPosBuilders(p, activeSubst);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            var nv = mergeAdjacentPosBuilders(e.value, activeSubst);
            if (c.name == 'Stack' && e.key == 'children' && nv is ListX && nv.items.length >= 2) {
              final items = nv.items;
              final out = <X>[];
              var mergedAny = false;
              var i = 0;
              while (i < items.length) {
                final first = unwrapPosFill(items[i], activeSubst);
                if (first == null) {
                  out.add(items[i++]);
                  continue;
                }
                final runInner = <X>[...first];
                var j = i + 1;
                while (j < items.length) {
                  final next = unwrapPosFill(items[j], activeSubst);
                  if (next == null) break;
                  runInner.addAll(next);
                  j++;
                }
                if (j - i >= 2) {
                  mergedAny = true;
                  out.add(
                    Call(
                      'Positioned.fill',
                      named: {
                        'child': Call(
                          'LayoutBuilder',
                          named: {
                            'builder': Fn(
                              'context, box',
                              Call(
                                'Stack',
                                named: {'clipBehavior': const Lit('Clip.none'), 'children': ListX(runInner)},
                              ),
                            ),
                          },
                        ),
                      },
                    ),
                  );
                } else {
                  out.add(items[i]);
                }
                i = j;
              }
              if (mergedAny) {
                nv = ListX(out);
                diff = true;
              }
            }
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          return diff ? c.rebuild(pos: pos, named: named) : c;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = mergeAdjacentPosBuilders(i, activeSubst);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? l.rebuild(items) : l;
        case Named nm:
          final ni = mergeAdjacentPosBuilders(nm.inner, activeSubst);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = mergeAdjacentPosBuilders(f.body, activeSubst);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = mergeAdjacentPosBuilders(t.target, activeSubst);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = mergeAdjacentPosBuilders(v, activeSubst);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = mergeAdjacentPosBuilders(c.item, activeSubst);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case Ref r:
          if (r.call != null) return r;
          final nb = mergeAdjacentPosBuilders(r.body, activeSubst);
          return identical(nb, r.body)
              ? r
              : Ref(
                  nb,
                  hint: r.hint,
                  forced: r.forced,
                  name: r.name,
                  id: r.id,
                  extractable: r.extractable,
                  pinned: r.pinned,
                  paintBoundary: r.paintBoundary,
                );
        default:
          return x;
      }
    }

    final activeSubst = Map<X, X>.identity();
    if (subst != null) activeSubst.addAll(subst);
    final prevSubst = X.subst;
    X.subst = activeSubst;
    final hoisted = <(String, String)>[];
    try {
      for (final r in shared) {
        final localName = claimHintLocal(r.name ?? r.hint);
        final localCtx = _StyleSheet._cleanCtx(r.name ?? r.hint);
        final preparedLocal = hoistBuilderFns(mergeAdjacentPosBuilders(r.body, activeSubst), activeSubst);
        final localNode = sheet == null
            ? preparedLocal
            : sheet.rewrite(preparedLocal, ctx: localCtx.isEmpty ? ctx : localCtx, subst: activeSubst, owners: owners);
        final localIsConst = localNode.k;
        final localCode = localNode.render(false);
        hoisted.add((localName, localCode));
        activeSubst[r] = localIsConst && isWholeConstExpr(localCode) ? Lit(localName, k: true) : Param(localName);
      }
      final preparedRoot = hoistBuilderFns(mergeAdjacentPosBuilders(root, activeSubst), activeSubst);
      final bodyNode = sheet == null
          ? preparedRoot
          : sheet.rewrite(preparedRoot, ctx: ctx, subst: activeSubst, owners: owners);
      final finalBody = hoistStructuralDuplicates(bodyNode, hoisted, activeSubst);
      final renderedBody = finalBody.render(false);
      // Prune any hoisted local left unreferenced after `Pick` active-width
      // folding or outer structural hoisting (reverse order preserves chains).
      if (hoisted.isNotEmpty) {
        final kept = <(String, String)>[];
        final activeText = StringBuffer(renderedBody);
        for (var i = hoisted.length - 1; i >= 0; i--) {
          final entry = hoisted[i];
          if (RegExp('\\b${RegExp.escape(entry.$1)}\\b').hasMatch(activeText.toString())) {
            kept.add(entry);
            activeText
              ..write('\n')
              ..write(entry.$2);
          }
        }
        hoisted
          ..clear()
          ..addAll(kept.reversed);
      }
      return (hoisted, renderedBody);
    } finally {
      X.subst = prevSubst;
    }
  }

  /// Computes optional (`T?`) parameters declared on private screen-local `_Def`
  /// widgets that are never supplied at any live call site in this screen library
  /// (fixed-point over forwarded private-def optional parameters), so private
  /// widgets never emit Dart `unused_element_parameter` warnings while public
  /// promoted components keep their full callback/slot API.
  Map<String, Set<String>> _computeUnusedPrivateOptionalParams(Set<String> promotedNames) {
    final privateDefs = <String, _Def>{
      for (final d in _defs)
        if (d.name.startsWith('_') && !promotedNames.contains(d.name)) d.name: d,
    };
    if (privateDefs.isEmpty) return const {};

    final pruned = <String, Set<String>>{};
    for (final MapEntry(key: name, value: d) in privateDefs.entries) {
      final optParams = <String>{
        for (final (pn, pt) in d.params)
          if (pt.endsWith('?')) pn,
      };
      if (optParams.isEmpty) continue;
      // Exclude optional params referenced via owners, disclosures, `Cond.test`,
      // postfix `!`, record field access, or raw code literals.
      optParams.removeAll(d.owners.values);
      for (final dis in d.localDisclosures) {
        for (final p in optParams.toList()) {
          if (RegExp('\\b${RegExp.escape(p)}\\b').hasMatch(dis.initialExpr)) optParams.remove(p);
        }
      }
      if (optParams.isEmpty) continue;
      final unsafe = <String>{};
      for (final v in d.subst.values) {
        if (v is Param) {
          final dot = v.name.indexOf('.');
          if (dot > 0) {
            final root = v.name.substring(0, dot);
            if (root != 'widget' && optParams.contains(root)) unsafe.add(root);
          }
        } else if (v is Then && v.target is Param) {
          final root = (v.target as Param).name.split('.').first;
          if (optParams.contains(root)) unsafe.add(root);
        }
      }
      final seen = Set<X>.identity();
      void scanUnsafe(X x) {
        if (d.subst.containsKey(x)) return;
        if (!seen.add(x)) return;
        switch (x) {
          case Param p:
            final raw = p.name.startsWith('widget.') ? p.name.substring(7) : p.name;
            final dot = raw.indexOf('.');
            if (dot > 0) {
              final root = raw.substring(0, dot);
              if (optParams.contains(root)) unsafe.add(root);
            }
          case Lit l:
            if (l.stringValue == null) {
              final stripped = stripDartStringsAndComments(l.code);
              for (final p in optParams) {
                if (!unsafe.contains(p) && RegExp('\\b${RegExp.escape(p)}\\b').hasMatch(stripped)) {
                  unsafe.add(p);
                }
              }
            }
          case Cond c:
            for (final p in optParams) {
              if (!unsafe.contains(p) && RegExp('\\b${RegExp.escape(p)}\\b').hasMatch(c.test)) {
                unsafe.add(p);
              }
            }
            scanUnsafe(c.item);
          case Then t:
            for (final p in optParams) {
              if (!unsafe.contains(p) && RegExp('\\b${RegExp.escape(p)}\\b').hasMatch(t.suffix)) {
                unsafe.add(p);
              }
            }
            if (t.target is Param) {
              final raw = (t.target as Param).name;
              final base = raw.startsWith('widget.') ? raw.substring(7) : raw;
              if (optParams.contains(base)) unsafe.add(base);
            }
            scanUnsafe(t.target);
          case Ref r:
            scanUnsafe(r.call ?? r.body);
          case Sel s:
            scanUnsafe(s.flag);
            scanUnsafe(s.on);
            scanUnsafe(s.off);
          case Call c:
            c.pos.forEach(scanUnsafe);
            c.named.values.forEach(scanUnsafe);
          case ListX l:
            l.items.forEach(scanUnsafe);
          case RecordX r:
            for (final (_, v) in r.fields) {
              scanUnsafe(v);
            }
          case Named nm:
            scanUnsafe(nm.inner);
          case Fn f:
            scanUnsafe(f.body);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanUnsafe(v);
            }
          case ForX f:
            if (f.data != null) scanUnsafe(f.data!);
            scanUnsafe(f.body);
          case Tok t:
            scanUnsafe(t.value);
          case Tap _:
        }
      }

      scanUnsafe(d.body);
      optParams.removeAll(unsafe);
      if (optParams.isNotEmpty) pruned[name] = optParams;
    }
    if (pruned.isEmpty) return const {};

    bool isForwardedPrunedParam(_Def? enclosingDef, X arg) {
      if (enclosingDef == null) return false;
      final encPruned = pruned[enclosingDef.name];
      if (encPruned == null || encPruned.isEmpty) return false;
      final eff = enclosingDef.subst[arg] ?? arg;
      if (eff is Param) {
        final raw = eff.name.startsWith('widget.') ? eff.name.substring(7) : eff.name;
        return encPruned.contains(raw);
      }
      return false;
    }

    var changed = true;
    while (changed) {
      changed = false;
      void scanCalls(X root, _Def? enclosingDef) {
        final seen = Set<X>.identity();
        void walk(X x) {
          if (enclosingDef?.subst[x] case final mapped?) {
            walk(mapped);
            return;
          }
          if (!seen.add(x)) return;
          switch (x) {
            case Ref r:
              walk(r.call ?? r.body);
            case Sel s:
              walk(s.flag);
              walk(s.on);
              walk(s.off);
            case Call c:
              if (pruned[c.name] case final cand? when cand.isNotEmpty) {
                for (final entry in c.named.entries) {
                  if (cand.contains(entry.key) && !isForwardedPrunedParam(enclosingDef, entry.value)) {
                    cand.remove(entry.key);
                    changed = true;
                  }
                }
              }
              c.pos.forEach(walk);
              c.named.values.forEach(walk);
            case ListX l:
              l.items.forEach(walk);
            case RecordX r:
              for (final (_, v) in r.fields) {
                walk(v);
              }
            case Named nm:
              walk(nm.inner);
            case Fn f:
              walk(f.body);
            case Then t:
              walk(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                walk(v);
              }
            case Cond c:
              walk(c.item);
            case ForX f:
              if (f.data != null) walk(f.data!);
              walk(f.body);
            case Tok t:
              walk(t.value);
            case Lit _ || Param _ || Tap _:
          }
        }

        walk(root);
      }

      if (_tree != null) scanCalls(_tree!, null);
      for (final d in _defs) {
        if (!promotedNames.contains(d.name)) scanCalls(d.body, privateDefs[d.name]);
      }
      for (final ad in _animWidgetDefs) {
        if (!ad.usesBuilder) scanCalls(ad.builderBody, null);
      }
      for (final dd in _dataDecls) {
        for (final item in dd.items) {
          scanCalls(item, null);
        }
      }
      for (final (_, rec) in _toneDecls) {
        scanCalls(rec, null);
      }
    }
    pruned.removeWhere((_, v) => v.isEmpty);
    return pruned;
  }

  String _renderDef(
    _Def d, {
    _StyleSheet? sheet,
    Set<String>? claimedStateClasses,
    Set<String> prunedParams = const {},
    Map<String, Set<String>> allPrunedParams = const {},
  }) {
    final stateful = d.isStateful;
    final effectiveParams = [
      for (final p in d.params)
        if (!prunedParams.contains(p.$1)) p,
    ];
    final paramTypes = {for (final p in d.params) p.$1: p.$2};
    final paramNames = {for (final p in effectiveParams) p.$1};
    final renderSubst = Map<X, X>.identity();
    for (final e in d.subst.entries) {
      final rootName = switch (e.value) {
        Param p => p.name.startsWith('widget.') ? p.name.substring(7).split('.').first : p.name.split('.').first,
        Then(target: Param p) =>
          p.name.startsWith('widget.') ? p.name.substring(7).split('.').first : p.name.split('.').first,
        _ => null,
      };
      if (rootName != null && !paramNames.contains(rootName)) {
        if (prunedParams.contains(rootName) && e.key is! Tap) {
          final isCb = paramTypes[rootName] == 'VoidCallback?';
          renderSubst[e.key] = isCb ? const Lit('() {}', k: false) : const Lit('null', k: false);
        }
        continue;
      }
      renderSubst[e.key] = stateful ? _prefixWidgetParams(e.value, paramNames) : e.value;
    }
    X renderBody = d.body;
    final silent = Set<X>.identity()..addAll(d.silent);
    if (prunedParams.isNotEmpty || allPrunedParams.isNotEmpty) {
      final memo = Map<X, X>.identity();
      X stripPruned(X x) {
        if (renderSubst.containsKey(x)) return x;
        if (memo[x] case final hit?) return hit;
        final X out;
        switch (x) {
          case Param p:
            final raw = p.name.startsWith('widget.') ? p.name.substring(7) : p.name;
            if (prunedParams.contains(raw)) {
              out = paramTypes[raw] == 'VoidCallback?' ? const Lit('() {}', k: false) : const Lit('null', k: false);
            } else {
              out = p;
            }
          case Call c:
            final calleePruned = allPrunedParams[c.name];
            var diff = false;
            final pos = [
              for (final p in c.pos)
                () {
                  final np = stripPruned(p);
                  if (!identical(np, p)) diff = true;
                  return np;
                }(),
            ];
            final named = <String, X>{};
            for (final entry in c.named.entries) {
              if (calleePruned != null && calleePruned.contains(entry.key)) {
                diff = true;
                continue;
              }
              final nv = stripPruned(entry.value);
              if (!identical(nv, entry.value)) diff = true;
              named[entry.key] = nv;
            }
            out = diff ? c.rebuild(pos: pos, named: named) : c;
          case Ref r:
            if (r.call != null) {
              final nc = stripPruned(r.call!);
              out = identical(nc, r.call)
                  ? r
                  : (Ref(
                      r.body,
                      hint: r.hint,
                      forced: r.forced,
                      name: r.name,
                      id: r.id,
                      extractable: r.extractable,
                      pinned: r.pinned,
                      paintBoundary: r.paintBoundary,
                    )..call = nc as Call);
            } else {
              final nb = stripPruned(r.body);
              out = identical(nb, r.body)
                  ? r
                  : Ref(
                      nb,
                      hint: r.hint,
                      forced: r.forced,
                      name: r.name,
                      id: r.id,
                      extractable: r.extractable,
                      pinned: r.pinned,
                      paintBoundary: r.paintBoundary,
                    );
            }
          default:
            out = x.mapChildren(stripPruned);
            if (silent.contains(x)) silent.add(out);
        }
        return memo[x] = out;
      }

      renderBody = stripPruned(d.body);
    }
    // A `State` reads the parameters off its `widget`, wherever a lowering
    // wrote one by its bare name.
    if (stateful) renderBody = _prefixWidgetParams(renderBody, paramNames, kept: renderSubst, silent: silent);
    final renderOwners = stateful ? {for (final e in d.owners.entries) e.key: 'widget.${e.value}'} : d.owners;
    final prev = X.subst, prevSilent = X.silent, prevOwners = X.owners;
    X.subst = renderSubst;
    X.silent = silent;
    X.owners = renderOwners;
    final defMemberNames = {
      'context',
      'styles',
      'pictures',
      for (final p in effectiveParams) p.$1,
      for (final s in d.localStates) ...s.fieldNames,
      for (final g in d.localGroups) g.fieldName,
      for (final dis in d.localDisclosures) dis.fieldName,
    };
    final reservedDefNames = {...defMemberNames, 'width', 'height', 'size'};
    final (hoistedLocals, body) = _renderWithHoistedLocals(
      renderBody,
      reserved: reservedDefNames,
      sheet: sheet,
      ctx: _StyleSheet._cleanCtx(d.name),
      subst: renderSubst,
      owners: renderOwners,
    );
    X.subst = prev;
    X.silent = prevSilent;
    X.owners = prevOwners;
    final (locals, ret) = readSizeOnceBlock(hoistedLocals, body, reserved: defMemberNames);
    final ctorArgs = [
      if (d.acceptKey) 'super.key',
      for (final p in effectiveParams) p.$2.endsWith('?') ? 'this.${p.$1}' : 'required this.${p.$1}',
    ];
    final ctor = ctorArgs.isEmpty ? 'const ${d.name}();' : 'const ${d.name}({${ctorArgs.join(', ')}});';
    final doc = d.doc;
    if (!stateful) {
      return [
        if (doc != null) '/// ${doc.endsWith('.') ? doc : '$doc.'}',
        'class ${d.name} extends StatelessWidget {',
        '  $ctor',
        if (effectiveParams.isNotEmpty) '',
        for (final p in effectiveParams) '  final ${p.$2} ${p.$1};',
        '',
        '  @override',
        '  Widget build(BuildContext context) {',
        for (final l in locals) '    $l',
        '    return $ret;',
        '  }',
        '}',
      ].join('\n');
    }
    final existingNames = {..._libraryReservedNames(excludeStateOf: d), ...?claimedStateClasses};
    var stateClass = '${d.name}State';
    if (existingNames.contains(stateClass)) {
      stateClass = '${d.name}WidgetState';
      for (var n = 2; existingNames.contains(stateClass); n++) {
        stateClass = '${d.name}WidgetState$n';
      }
    }
    claimedStateClasses?.add(stateClass);
    final focusNodes = [
      for (final s in d.localStates)
        if (s.needsFocusNode) s.focusNodeField,
    ];
    final trackedSets = [
      for (final s in d.localStates) ...[if (s.hover) s.hoverDevicesField, if (s.press) s.pressPointersField],
    ];
    return [
      if (doc != null) '/// ${doc.endsWith('.') ? doc : '$doc.'}',
      'class ${d.name} extends StatefulWidget {',
      '  $ctor',
      if (effectiveParams.isNotEmpty) '',
      for (final p in effectiveParams) '  final ${p.$2} ${p.$1};',
      '',
      '  @override',
      '  State<${d.name}> createState() => $stateClass();',
      '}',
      '',
      'class $stateClass extends State<${d.name}> {',
      for (final g in d.localGroups) '  var ${g.fieldName} = ${g.initialIndex};',
      for (final dis in d.localDisclosures)
        '  ${dis.isLate ? 'late ' : ''}${dis.isFinal ? 'final' : 'var'} ${dis.fieldName} = ${dis.initialExpr};',
      for (final s in d.localStates) ...[
        if (s.hover) '  var ${s.hoverField} = false;',
        if (s.hover) '  final ${s.hoverDevicesField} = <int>{};',
        if (s.press) '  var ${s.pressField} = false;',
        if (s.press) '  final ${s.pressPointersField} = <int>{};',
        if (s.focus) '  var ${s.focusField} = false;',
        if (s.focusVisible) '  var ${s.focusVisibleField} = false;',
        if (s.focusWithin) '  var ${s.focusWithinField} = false;',
        if (s.toggleAtom != null) '  var ${s.toggleField} = false;',
        if (s.needsFocusNode) '  late final ${s.focusNodeField} = FocusNode();',
      ],
      if (focusNodes.isNotEmpty || trackedSets.isNotEmpty) ...[
        '',
        '  @override',
        '  void dispose() {',
        for (final ts in trackedSets) '    $ts.clear();',
        for (final fn in focusNodes) '    $fn.dispose();',
        '    super.dispose();',
        '  }',
      ],
      '',
      '  @override',
      '  Widget build(BuildContext context) {',
      for (final l in locals) '    $l',
      '    return $ret;',
      '  }',
      '}',
    ].join('\n');
  }
}

int _estDeclLines(String s) => '\n'.allMatches(s).length + (s.length ~/ 90) + 2;

String _camelToSnake(String name) {
  final clean = name.replaceFirst(RegExp(r'^_+'), '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  if (clean.isEmpty) return 'section';
  final s = clean
      .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]}_${m[2]}')
      .replaceAllMapped(RegExp(r'([A-Z]+)([A-Z][a-z])'), (m) => '${m[1]}_${m[2]}')
      .toLowerCase();
  return RegExp(r'^[a-z]').hasMatch(s) ? s : 'part_$s';
}

/// Prefixes every read of one of [paramNames] in [root] with `widget.`, in a
/// [Param], the test of a [Cond], the count of a loop, or the code after a
/// [Then], unless a closure or a loop around it has a variable of that name.
///
/// The nodes of [kept] stay as they are, being looked up by identity, and one
/// rewritten for a node of [silent] joins them.
X _prefixWidgetParams(
  X root,
  Set<String> paramNames, {
  Map<X, X> kept = const {},
  Set<X>? silent,
}) {
  if (paramNames.isEmpty) return root;

  String prefixed(String code, Set<String> shadowed, {bool suffix = false}) {
    var out = code;
    for (final name in paramNames) {
      if (shadowed.contains(name) || !out.contains(name)) continue;
      // `$name` in a string can only be a whole identifier.
      out = out.replaceAll(RegExp('(?<!\\\\)\\\$${RegExp.escape(name)}\\b'), '\${$name}');
      out = suffix ? renameDartSuffix(out, name, 'widget.$name') : renameDartExpression(out, name, 'widget.$name');
    }
    return out;
  }

  X scope(X top, Set<String> shadowed) {
    // By identity, so that what is shared stays shared.
    final memo = Map<X, X>.identity();
    X walk(X x) {
      if (kept.containsKey(x)) return x;
      if (memo[x] case final hit?) return hit;
      final X out;
      switch (x) {
        case Param p:
          final name = prefixed(p.name, shadowed);
          out = name == p.name ? p : Param(name);
        case Fn f:
          final params = {
            for (final raw in f.params.split(','))
              if (raw.trim().isNotEmpty) raw.trim().split(RegExp(r'\s+')).last,
          };
          final body = scope(f.body, {...shadowed, ...params});
          out = identical(body, f.body) ? f : Fn(f.params, body);
        case ForX f:
          final data = f.data == null ? null : walk(f.data!);
          final body = scope(f.body, {...shadowed, f.binder, ?f.indexBinder, if (f.count != null) 'i'});
          final count = f.countExpr == null ? null : prefixed(f.countExpr!, shadowed);
          out = count != f.countExpr
              ? ForX.indexed(f.binder, count!, body)
              : identical(data, f.data) && identical(body, f.body)
              ? f
              : f.withParts(data, body);
        case Cond c:
          final test = prefixed(c.test, shadowed);
          final item = walk(c.item);
          out = test == c.test
              ? (identical(item, c.item) ? c : c.withItem(item))
              : c.withParts(test, item, disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
        case Then t:
          final suffix = prefixed(t.suffix, shadowed, suffix: true);
          final target = walk(t.target);
          out = suffix == t.suffix && identical(target, t.target) ? t : Then(target, suffix);
        default:
          out = x.mapChildren(walk);
      }
      if (silent != null && silent.contains(x)) silent.add(out);
      return memo[x] = out;
    }

    return walk(top);
  }

  return scope(root, const {});
}

/// Splits `readSizeOnceBlock` into `(sizeLocals, body, hoistedLocals)` so the
/// screen root can place `sizeLocals` at the top of `build` and keep
/// state-reading hoisted widget locals inside `CssStates(child: Builder(...))`.
(List<String>, String, List<String>) _readSizeOnceSplit(
  List<(String, String)> hoisted,
  String body, {
  Set<String> reserved = const {},
}) {
  final (all, ret) = readSizeOnceBlock(hoisted, body, reserved: reserved);
  final nSize = all.length - hoisted.length;
  return (all.sublist(0, nSize), ret, all.sublist(nSize));
}

final _postfixBangRx = RegExp(r'(?:[A-Za-z0-9_$\)\]])!(?!=)');

bool _codeHasNullAssertion(String code) => _postfixBangRx.hasMatch(stripDartStringsAndComments(code));

bool _hasNullAssertion(X root, Map<X, X> activeSubst) {
  final seen = Set<X>.identity();
  bool walk(X x) {
    if (activeSubst[x] case final mapped?) return _hasNullAssertion(mapped, const {});
    if (!seen.add(x)) return false;
    return switch (x) {
      Then t => _postfixBangRx.hasMatch(stripDartStringsAndComments('x${t.suffix}')) || walk(t.target),
      Param p => _postfixBangRx.hasMatch(p.name),
      Lit l => l.stringValue == null && _codeHasNullAssertion(l.code),
      Ref r => walk(r.call ?? r.body),
      Tok t => walk(t.value),
      Sel s => walk(s.flag) || walk(s.on) || walk(s.off),
      Call c => c.pos.any(walk) || c.named.values.any(walk),
      MapX m => m.items.any(walk),
      ListX l => l.items.any(walk),
      RecordX r => r.fields.any((f) => walk(f.$2)),
      Named nm => walk(nm.inner),
      Fn f => walk(f.body),
      Pick p => p.runs.any((r) => walk(r.$2)),
      Cond c => walk(c.item),
      ForX f => (f.data != null && walk(f.data!)) || walk(f.body),
      Tap _ => false,
    };
  }

  return walk(root);
}
