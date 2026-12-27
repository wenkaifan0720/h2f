/// h2f: an exact HTML/CSS to Flutter transpiler's second stage.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'src/code.dart';
import 'src/codegen/runtime_names.dart';
import 'src/components.dart';
import 'src/defaults.dart';
import 'src/emitter.dart';
import 'src/form_controls.dart';
import 'src/html_request.dart';
import 'src/ir_verify.dart';
import 'src/layout_paths.dart';
import 'src/names.dart';
import 'src/manifest.dart';
import 'src/navigation.dart';
import 'src/page.dart';
import 'src/placeholders.dart';
import 'src/runtime.dart';
import 'src/sdk_names.dart';

export 'src/host_target.dart';
export 'src/manifest.dart';
export 'src/target_capabilities.dart';
export 'src/layout/policy.dart';
export 'src/code.dart' show Tokens, X, Call, Lit, Param;
export 'src/defaults.dart' show cssBoxCoreNames, cssBoxLegacyNames, cssBoxNames;
export 'src/emitter.dart' show Emitter, Options, Stats, fileNameOf, screenClassOf;
export 'src/ir_verify.dart' show IrInvariantError, IrViolation;
export 'src/layout_paths.dart' show PackageLayout;
export 'src/package.dart' show Converted, cssBoxVersion, packageNameOf, writePackage;
export 'src/ir/authored_component.dart'
    show
        CallbackHop,
        CallbackParam,
        ComponentState,
        EventArg,
        EventBinding,
        EventTrigger,
        ItemKey,
        PropKind,
        callbackType;
export 'src/page.dart'
    show
        Face,
        Node,
        Page,
        Run,
        Band,
        StyleDiff,
        HostSlot,
        HostRepeat,
        HostHook,
        ComponentMeta,
        ComponentDeclaration,
        PageResources,
        PictureResource,
        SlotLoop;

/// The file of picture [id] in [picsDir], where there is one.
File? pictureFile(String? picsDir, String id, {String? sourcePath}) {
  if (sourcePath != null && File(sourcePath).existsSync()) return File(sourcePath);
  if (picsDir == null) return null;
  for (final ext in const ['png', 'jpg', 'jpeg', 'gif', 'webp', 'svg']) {
    final f = File('$picsDir/$id.$ext');
    if (f.existsSync()) return f;
  }
  return null;
}

/// What [emitPages] wrote.
class Emitted {
  Emitted(
    this.files,
    this.emitters, [
    EmittedManifest? manifest,
    this.pictureAssets = const {},
    this.sources = const {},
    this.diagnostics = const [],
  ]) : manifest = manifest ?? EmittedManifest.empty;
  final EmittedManifest manifest;
  final List<String> files;

  /// The Dart written, by its path in the folder it was written to.
  final Map<String, String> sources;
  final List<Emitter> emitters;

  /// Deterministic collision-free picture asset mapping (`pictureId -> (source file, asset filename)`).
  final Map<String, ({File file, String assetName})> pictureAssets;

  /// Structured pipeline diagnostics (e.g., when a shared-component IR
  /// verification failure triggered an unpromoted retry).
  final List<String> diagnostics;

  /// Whether cross-screen component promotion failed IR verification and was
  /// retried cleanly without promotion.
  bool get promotionRetried => diagnostics.isNotEmpty;
}

/// Lowers [pages] together, so they share `tokens.dart`, and writes them to
/// [dir].
Emitted emitPages(List<Page> pages, String dir, Options options) => emitPagesDetailed(pages, dir, options);

/// Enforce verification without a promotion retry throughout a conversion,
/// including nested package builds that copy the emitter options.
T withStrictIrVerification<T>(T Function() emit) => runZoned(emit, zoneValues: {_strictIr: true});

final _strictIr = Object();
final _verifyHook = Object();

/// Overrides IR invariant verification within [fn] for tests exercising
/// promotion retry isolation and strict failure propagation.
T withIrVerifierForTest<T>(List<IrViolation> Function(Emitted emitted) verify, T Function() fn) =>
    runZoned(fn, zoneValues: {_verifyHook: verify});

Emitted emitPagesDetailed(List<Page> pages, String dir, Options options) =>
    _emitPages(pages, dir, options, promote: pages.length >= 2);

Emitted _emitPages(
  List<Page> pages,
  String dir,
  Options options, {
  required bool promote,
  List<String> diagnostics = const [],
}) {
  final strict = Zone.current[_strictIr] == true || Platform.environment['H2F_VERIFY_IR'] == '1';
  // Snapshot mutable base styles before lowering writes resolved lengths in
  // place (`Emitter.lower`), so a non-strict promotion retry starts from
  // pristine styles while preserving node identities.
  final styleSnapshots = !strict && promote && options.verifiesIr
      ? [for (final p in pages) p.snapshotStyles()]
      : null;
  // A family clashes only when two pages bind the same face slot
  // (weight, style, stretch) to different font files — NOT when one page
  // simply uses a subset of weights (e.g. 400 vs 400+700).
  final slotFiles = <String, Map<String, Set<String>>>{};
  for (final p in pages) {
    for (final f in p.fonts) {
      if (p.isSystemFamily(f)) continue;
      final slot = '${f.weight}|${f.style}|${f.stretch}';
      slotFiles.putIfAbsent(f.loadFamily, () => {}).putIfAbsent(slot, () => {}).add(f.fileIdentity);
    }
  }
  final clashing = {
    for (final e in slotFiles.entries)
      if (e.value.values.any((files) => files.length > 1)) e.key,
  };
  if (clashing.isNotEmpty) options = options.withKeyedFamilies(clashing);
  // Reserve the fixed package API and all Dart/Flutter/flutter_svg/css_box
  // exported symbols before assigning page, component, extension and token names.
  final names = DartNames({
    ...options.reservedNames,
    ...options.hostTarget.imports.keys,
    ...options.hostTarget.parameters.keys,
    'screens',
    'pictures',
    'pictureFiles',
    ...placeholderNames,
    ...cssStateNames,
    ...htmlRequestNames,
    ...navigationNames,
    ...formControlNames,
    if (options.useCssBoxRuntime) ...cssBoxRuntimeNames,
    if (options.useCssBoxRuntime) ...cssBoxStatesNames,
    if (pages.length >= 2) ...sharedComponentHelperNames,
    if (options.useCssBoxRuntime && pages.length >= 2) 'NotifierHoverRegion',
    if (pages.length >= 2) 'AppTokens',
    if (pages.length >= 2) 'AppColors',
    // The classes of a screen's own custom properties, whichever of its two
    // names the screen gets: another screen may be called just that.
    for (final p in pages)
      for (final screen in [screenClassOf(p.id), '${screenClassOf(p.id)}Screen']) ...[
        '${screen}Tokens',
        '${screen}Colors',
      ],
    ...flutterSdkPublicNames,
    for (final call in argDefaults.keys) call.split('.').first,
    ...cssBoxNames,
  });
  final filesByStem = DartNames([
    'tokens',
    'placeholders',
    'css_states',
    'html_request',
    'navigation',
    'form_controls',
    'shared_styles',
    'components',
  ]);
  final tokens = Tokens(names: names);
  final emitters = <Emitter>[];
  for (final p in pages) {
    final preferred = screenClassOf(p.id);
    final screen = names.claim(preferred, alternative: '${preferred}Screen');
    final stem = fileNameOf(p.id).replaceFirst(RegExp(r'\.dart$'), '');
    final file = filesByStem.claim(stem, alternative: '${stem}_screen');
    final stylesStem = options.splitStyles ? filesByStem.claim('${file}_styles') : null;
    emitters.add(
      Emitter(
        p,
        tokens,
        options: options,
        screenClass: screen,
        fileName: '$file.dart',
        stylesFileName: stylesStem == null ? null : '$stylesStem.dart',
      ),
    );
  }
  final darkExtension = options.useCssBoxRuntime
      ? 'DarkScheme'
      : names.claim('DarkScheme', alternative: 'DarkSchemeContext');
  final viewportExtension = options.useCssBoxRuntime
      ? 'ResponsiveContext'
      : names.claim('ResponsiveContext', alternative: 'ViewportContext');
  final bpExtension = options.useCssBoxRuntime
      ? 'ResponsiveWidth'
      : names.claim('ResponsiveWidth', alternative: 'BreakpointWidth');
  final share = promote && !options.keys && !options.referenceOnly;
  if (share) Emitter.prepareSharedTextBase(emitters);
  for (final e in emitters) {
    e.lowerLayout();
  }
  final sharedVars = emitters.length >= 2 ? _buildSharedScreenVars(emitters) : null;
  if (sharedVars != null) {
    sharedVars.darkExpression = options.hostTarget.isDark;
    for (final e in emitters) {
      e.screenVars.shared = sharedVars;
    }
  }
  final crossFactorer = share ? CrossScreenFactorer.factor(emitters, names, sharedVars) : null;
  crossFactorer?.settleInterfaces();
  for (final e in emitters) {
    e.finishLowering();
  }
  // Count what is used more than once, then name it.
  for (final e in emitters) {
    e.collectPrintFacts();
  }
  crossFactorer?.countTokens();
  tokens.frozen = true;
  final anyDarkScheme = emitters.any((e) => e.hasDarkScheme);
  for (final e in emitters) {
    e.packageHasDarkScheme = anyDarkScheme;
  }

  // Multi-page cross-screen sharing: promote identical styles/SVGs to
  // `shared_styles.dart` and identical helpers/self-contained widgets to
  // `components.dart` before writing final screen files.
  SharedStyleSheet? sharedStyles;
  SharedComponents? sharedComponents;
  if (emitters.length >= 2 && options.splitStyles) {
    sharedStyles = SharedStyleSheet(tokens, useCssBoxRuntime: options.useCssBoxRuntime, hostTarget: options.hostTarget);
    for (final e in emitters) {
      e.sharedStyles = sharedStyles;
    }
    for (final e in emitters) {
      e.collectStyleUses();
    }
    crossFactorer?.recordSharedStyles(sharedStyles);
    sharedStyles.freeze();
  }
  if (promote) {
    sharedComponents = SharedComponents(
      hostTarget: options.hostTarget,
      sharedStyleNames: sharedStyles?.promotedNames ?? const {},
      declaredTypes: sharedStyles?.declaredTypes ?? const {},
      tokenNames: {...tokens.declaredNames, ...tokens.colorRoles.values},
      webLinks: options.webLinks,
      useCssBoxRuntime: options.useCssBoxRuntime,
    );
    var interactCount = 0,
        focusWithinCount = 0,
        focusStateCount = 0,
        keyframeDriverCount = 0,
        localHoverCount = 0,
        unfocusCount = 0;
    var localHoverNotifier = false, localHoverCursor = false;
    for (final e in emitters) {
      if (e.usesInteractHelper) interactCount++;
      if (e.usesFocusWithinHelper) focusWithinCount++;
      if (e.usesFocusStateHelper) focusStateCount++;
      if (e.usesKeyframeDriverHelper) keyframeDriverCount++;
      if (e.usesLocalHoverHelper && (!options.useCssBoxRuntime || e.localHoverHasNotifier)) {
        localHoverCount++;
        if (e.localHoverHasNotifier) localHoverNotifier = true;
        if (e.localHoverHasCursor) localHoverCursor = true;
      }
      if (e.usesUnfocusHelper) unfocusCount++;
    }
    sharedComponents
      ..shareInteract = !options.useCssBoxRuntime && interactCount >= 2
      ..shareFocusWithin = !options.useCssBoxRuntime && focusWithinCount >= 2
      ..shareFocusState = !options.useCssBoxRuntime && focusStateCount >= 2
      ..shareKeyframeDriver = !options.useCssBoxRuntime && keyframeDriverCount >= 1
      ..shareLocalHover = localHoverCount >= 2
      ..shareLocalHoverNotifier = localHoverNotifier
      ..shareLocalHoverCursor = localHoverCursor
      ..shareUnfocus = !options.useCssBoxRuntime && unfocusCount >= 2;
    crossFactorer?.emitInto(sharedComponents, sharedStyles);
    for (final e in emitters) {
      e.sharedComponents = sharedComponents;
    }
  }
  sharedVars?.resetUsed();
  final screens = [for (final e in emitters) e.stagePrint()];
  if (sharedComponents != null) {
    sharedComponents.tokenNames = {...tokens.declaredNames, ...tokens.colorRoles.values};
    sharedComponents.freeze(names);
    sharedComponents.useRequestRuntimeForForms =
        options.webLinks || sharedComponents.anyComponentUsesRequests || emitters.any((e) => e.usesRequests);
  }

  final pendingFiles = <String, String>{};
  final paths = SrcPaths(options.layout);
  final files = <String>[];
  final modules = <String>{};
  final writtenNormalized = <String>{};
  final sources = <String, String>{};
  void writeSrc(String relPath, String contents) {
    final norm = relPath.replaceAll('\\', '/').toLowerCase();
    if (!writtenNormalized.add(norm)) {
      throw StateError('Duplicate emitted source file path: $relPath');
    }
    final full = '$dir/$relPath';
    pendingFiles[full] = contents;
    files.add(full);
    modules.add(relPath);
    sources[relPath] = contents;
  }

  var pictures = false;
  final screenFiles = <(String, String)>[];
  if (sharedStyles != null && !sharedStyles.isEmpty) sharedStyles.beginFiles();
  for (final (i, e) in emitters.indexed) {
    final rendered = screens[i]();
    screenFiles.add((e.relativePath, rendered));
    for (final part in e.partFiles.entries) {
      screenFiles.add((part.key, part.value));
    }
    if (e.stylesSource case final stylesCode?) {
      sharedStyles?.stageFile(e.stylesRelativePath, stylesCode, bare: true);
      screenFiles.add((e.stylesRelativePath, stylesCode));
    }
    pictures = pictures || e.pictureIds.isNotEmpty;
  }

  final componentFiles = <String, String>{};
  if (sharedComponents != null) {
    sharedComponents.tokenNames = {...tokens.declaredNames, ...tokens.colorRoles.values};
    if (options.splitComponents) {
      componentFiles.addAll(sharedComponents.renderSplitFiles(paths: paths));
    } else {
      final componentsCode = sharedComponents.renderFile(paths: paths);
      if (componentsCode != null) componentFiles[paths.components] = componentsCode;
    }
  }
  componentFiles.forEach((path, code) => sharedStyles?.stageFile(path, code));
  final sharedStylesCode = sharedStyles?.renderFile(paths: paths);
  void writeFinal(String path, String code) => writeSrc(path, sharedStyles?.finishFile(path, code) ?? code);
  for (final (path, code) in screenFiles) {
    writeFinal(path, code);
  }
  if (sharedStylesCode != null) writeSrc(paths.sharedStyles, sharedStylesCode);
  componentFiles.forEach(writeFinal);
  // Ensure any AppTokens/AppColors fields or declared tokens referenced by
  // `shared_styles.dart` or component files remain declared in `tokens.dart`.
  final sharedJoined = [?sharedStylesCode, ...componentFiles.values].join('\n');
  if (sharedStyles != null) {
    tokens.used.addAll(sharedStyles.usedTokens);
  }
  if (sharedJoined.isNotEmpty) {
    for (final name in tokens.declaredNames) {
      if (RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(sharedJoined)) {
        tokens.used.add(name);
      }
    }
    for (final name in tokens.colorRoles.values) {
      if (RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(sharedJoined)) {
        tokens.used.add(name);
      }
    }
  }
  if (sharedVars != null && sharedJoined.isNotEmpty) {
    final usesAppColors = sharedJoined.contains('AppColors.of(context)');
    for (final e in sharedVars.constColors.entries) {
      if (RegExp('\\bAppTokens\\.${RegExp.escape(e.value.field)}\\b').hasMatch(sharedJoined)) {
        sharedVars.usedConst.add(e.key);
      }
    }
    for (final e in sharedVars.constLengths.entries) {
      if (RegExp('\\bAppTokens\\.${RegExp.escape(e.value.field)}\\b').hasMatch(sharedJoined)) {
        sharedVars.usedConst.add(e.key);
      }
    }
    for (final e in sharedVars.themedColors.entries) {
      final fieldRx = RegExp('\\b(?:AppColors\\.of\\(context\\)|colors)\\.${RegExp.escape(e.value.field)}\\b');
      if (usesAppColors && fieldRx.hasMatch(sharedJoined)) {
        sharedVars.usedThemed.add(e.key);
      }
    }
  }
  final sharedVarDecls = sharedVars?.declarations() ?? const <String>[];
  final decls = [...sharedVarDecls, ...tokens.declarations()];
  final declsJoined = decls.join('\n');
  final cssBoxImports = [
    ...cssBoxImportsFor(declsJoined),
    if (options.useCssBoxRuntime && usesCssBoxRuntime(declsJoined)) "import 'package:css_box/runtime.dart';",
    if (options.useCssBoxRuntime && usesCssBoxStates(declsJoined, library: true)) "import 'package:css_box/states.dart';",
  ];
  final needsDark = emitters.any((e) => e.usesDark) || sharedJoined.contains('context.isDark');
  final needsViewport =
      emitters.any((e) => e.usesViewport) ||
      decls.any((d) => RegExp(r'\bcontext\.[wh]\b').hasMatch(d)) ||
      RegExp(r'\bcontext\.[wh]\b').hasMatch(sharedJoined);
  final needsBp =
      emitters.any((e) => e.usesBp) ||
      decls.any((d) => RegExp(r'\.bp(?:<[^>]+>)?\(').hasMatch(d)) ||
      RegExp(r'\.bp(?:<[^>]+>)?\(').hasMatch(sharedJoined);
  final emitResponsiveInTokens = !options.useCssBoxRuntime;
  final rawPicFiles = <String, File>{};
  for (final e in emitters) {
    for (final id in e.pictureIds) {
      if (rawPicFiles.containsKey(id)) continue;
      if (pictureFile(e.page.picsDir, id, sourcePath: e.page.pictureResources[id]?.sourcePath) case final f?) {
        rawPicFiles[id] = f;
      }
    }
  }
  final sortedPicIds = rawPicFiles.keys.toList()..sort();
  final pictureAssets = <String, ({File file, String assetName})>{};
  final assetByCanonical = <String, String>{};
  final usedAssetNames = <String>{};
  for (final id in sortedPicIds) {
    final f = rawPicFiles[id]!;
    String canonical;
    try {
      canonical = f.resolveSymbolicLinksSync();
    } catch (_) {
      canonical = f.absolute.path;
    }
    final existing = assetByCanonical[canonical];
    if (existing != null) {
      pictureAssets[id] = (file: f, assetName: existing);
      continue;
    }
    final base = f.uri.pathSegments.last;
    var chosen = base;
    if (usedAssetNames.contains(chosen.toLowerCase())) {
      final slug = id.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '').toLowerCase();
      final prefix = slug.isEmpty ? 'pic' : slug;
      chosen = '${prefix}_$base';
      var n = 2;
      while (usedAssetNames.contains(chosen.toLowerCase())) {
        chosen = '${prefix}_${n++}_$base';
      }
    }
    usedAssetNames.add(chosen.toLowerCase());
    assetByCanonical[canonical] = chosen;
    pictureAssets[id] = (file: f, assetName: chosen);
  }
  final picEntries = [
    for (final id in sortedPicIds) MapEntry(id, pictureAssets[id]!.assetName),
  ];
  final needsPictureTable = options.package != null || picEntries.any((e) => e.value != '${e.key}.jpg');
  final tokensCode = [
    '// Generated by h2f: what the screens in this folder share.',
    ...cssBoxImports,
    ...options.hostTarget.importsFor(stripDartStringsAndComments(declsJoined)),
    "import 'package:flutter/widgets.dart';",
    '',
    ...() {
      return switch (options.package) {
        null when !needsPictureTable => [
          '/// Where `picture:<id>` images come from. The app sets it.',
          "ImageProvider Function(String id) pictures = (id) => AssetImage('pictures/\$id.jpg');",
        ],
        null => [
          '/// Where `picture:<id>` images come from. The app sets it.',
          'ImageProvider Function(String id) pictures =',
          "    (id) => AssetImage('pictures/\${pictureFiles[id] ?? '\$id.jpg'}');",
          '',
          '/// The file of each picture in pictures/.',
          'const pictureFiles = <String, String>{',
          for (final MapEntry(key: id, value: f) in picEntries) "  ${str(id)}: ${str(f)},",
          '};',
        ],
        final pkg => [
          '/// Where `picture:<id>` images come from: this package\'s assets.',
          'ImageProvider Function(String id) pictures =',
          "    (id) => AssetImage('assets/pictures/\${pictureFiles[id] ?? '\$id.jpg'}', package: '$pkg');",
          '',
          '/// The file of each picture in assets/pictures.',
          'const pictureFiles = <String, String>{',
          for (final MapEntry(key: id, value: f) in picEntries) "  ${str(id)}: ${str(f)},",
          '};',
        ],
      };
    }(),
    if (emitResponsiveInTokens && needsDark) ...[
      '',
      '/// The dark scheme (`prefers-color-scheme: dark`): the platform\'s.',
      'extension $darkExtension on BuildContext {',
      '  bool get isDark => MediaQuery.platformBrightnessOf(this) == Brightness.dark;',
      '}',
    ],
    if (emitResponsiveInTokens && needsViewport) ...[
      '',
      '/// Viewport size shortcuts.',
      'extension $viewportExtension on BuildContext {',
      '  double get w => MediaQuery.sizeOf(this).width;',
      '  double get h => MediaQuery.sizeOf(this).height;',
      '}',
    ],
    if (emitResponsiveInTokens && needsBp) ...[
      '',
      '/// Selects the value for the largest breakpoint `<= this`, falling back to [base].',
      'extension $bpExtension on double {',
      '  T bp<T>(T base, Map<int, T> at) {',
      '    var out = base;',
      '    for (final MapEntry(:key, :value) in at.entries) {',
      '      if (this >= key) {',
      '        out = value;',
      '      }',
      '    }',
      '    return out;',
      '  }',
      '}',
    ],
    if (decls.isNotEmpty) '',
    ...decls,
    '',
  ].join('\n');
  writeSrc(paths.tokens, tokensCode);
  // The faces for the app to register (pubspec `fonts:`), under the family
  // names the screens use.
  final faces = <String, Map<String, Map<String, String>>>{};
  for (final p in pages) {
    for (final f in p.fonts) {
      final name = options.familyPerPage || options.keyedFamilies.contains(f.loadFamily)
          ? p.familyKey(f)
          : f.loadFamily;
      faces.putIfAbsent(name, () => {})['${f.fileIdentity}|${f.weight}|${f.style}|${f.stretch}'] = {
        'file': f.file,
        'weight': f.weight,
        'style': f.style,
        if (f.stretch != 'normal') 'stretch': f.stretch,
      };
    }
  }
  if (faces.isNotEmpty) {
    final fontsPath = '$dir/fonts.json';
    pendingFiles[fontsPath] = const JsonEncoder.withIndent(' ')
        .convert({for (final e in faces.entries) e.key: e.value.values.toList()});
    files.add(fontsPath);
  }
  final sharedNeedsPlaceholders = sharedJoined.contains("placeholders.dart';");
  if (emitters.any((e) => e.usesPlaceholders) || sharedNeedsPlaceholders) {
    writeSrc(paths.placeholders, placeholdersSource);
  }
  if (!options.useCssBoxRuntime) {
    final sharedNeedsReq = sharedJoined.contains("html_request.dart';");
    final sharedNeedsNav = sharedJoined.contains("navigation.dart';");
    final sharedNeedsForms = sharedJoined.contains("form_controls.dart';");
    if (sources.values.any((s) => s.contains("css_states.dart';"))) {
      writeSrc(paths.cssStates, cssStatesSource);
    }
    // Both control runtimes are shared by the package. Only follow device
    // brightness if a screen can also switch to a dark color scheme, and only
    // emit the control widgets actually referenced across screens/components.
    final hasDarkStyles = emitters.any((e) => e.hasDarkScheme);
    final allEmittedCodeOnly = stripDartStringsAndComments(sources.values.join('\n'));
    final usedControls = detectFormControlGroups(allEmittedCodeOnly);
    final usesForms = RegExp(
      r'(?<![.\w])(?:HtmlFormScope|HtmlFormField)\s*\(|HtmlRequest\.form\s*\(',
    ).hasMatch(allEmittedCodeOnly);
    final usesFormOverlay = RegExp(r'(?<![.\w])FormOverlay\s*\(').hasMatch(allEmittedCodeOnly);
    if (emitters.any((e) => e.usesRequests) || sharedNeedsReq) {
      writeSrc(
        paths.htmlRequest,
        buildHtmlRequestSource(
          usedControls: usedControls,
          hasDarkStyles: hasDarkStyles,
          usesForms: usesForms,
        ),
      );
    }
    if (emitters.any((e) => e.usesNavigation) || sharedNeedsNav) {
      writeSrc(paths.navigation, navigationSource);
    }
    if (emitters.any((e) => e.usesFormControls) || sharedNeedsForms) {
      writeSrc(
        paths.formControls,
        buildFormControlsSource(
          usedControls: usedControls,
          hasDarkStyles: hasDarkStyles,
          usesFormOverlay: usesFormOverlay,
        ),
      );
    }
  }
  final manifest = collectManifest(
    emitters,
    paths,
    tokens,
    sharedStyles,
    sharedComponents,
    sharedVars,
    tokenUsesCssBox: cssBoxImportsFor(declsJoined).isNotEmpty,
    usesResponsiveHelpers: needsDark || needsViewport || needsBp,
    modules: modules,
    helpers: {
      paths.tokens: {
        'pictures',
        if (needsPictureTable) 'pictureFiles',
        if (emitResponsiveInTokens && needsDark) darkExtension,
        if (emitResponsiveInTokens && needsViewport) viewportExtension,
        if (emitResponsiveInTokens && needsBp) bpExtension,
      },
      if (modules.contains(paths.htmlRequest)) paths.htmlRequest: htmlRequestNames,
      if (modules.contains(paths.formControls)) paths.formControls: formControlNames,
      if (modules.contains(paths.navigation)) paths.navigation: navigationNames,
      if (modules.contains(paths.placeholders)) paths.placeholders: placeholderNames,
      if (modules.contains(paths.cssStates)) paths.cssStates: cssStateNames,
    },
  );
  final emitted = Emitted(files, emitters, manifest, pictureAssets, sources, diagnostics);
  if (strict || options.verifiesIr) {
    final verifier = Zone.current[_verifyHook] as List<IrViolation> Function(Emitted)?;
    final broken = verifier != null ? verifier(emitted) : verifyEmitterInvariants(emitted);
    if (broken.isNotEmpty) {
      final componentError = broken.where((v) => componentFiles.containsKey(v.where.split(' ').first)).firstOrNull;
      if (!strict && promote && componentError != null) {
        final diag =
            'IR verification failed in a shared component ($componentError). '
            'Retried without cross-screen component promotion.';
        stderr.writeln('warning: $diag');
        if (styleSnapshots != null) {
          for (var i = 0; i < pages.length; i++) {
            pages[i].restoreStyles(styleSnapshots[i]);
          }
        }
        return _emitPages(
          pages,
          dir,
          options,
          promote: false,
          diagnostics: [...diagnostics, diag],
        );
      }
      throw IrInvariantError(broken);
    }
  }
  // Publish only a verified attempt. A rejected promotion must leave no
  // orphaned components.dart or split parts in the output directory.
  for (final file in pendingFiles.entries) {
    File(file.key)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(file.value);
  }
  return emitted;
}

/// What [emitted] breaks of the invariants every output keeps: I2 to I10,
/// as `src/ir_verify.dart` states them. For tests and CI; [Options.verifyIr]
/// makes [emitPages] throw what this finds.
List<IrViolation> verifyEmitterInvariants(Emitted emitted) => [
  for (final e in emitted.emitters) ...e.verifyIr(),
  ...verifyLibraries(_adaptCssBoxRuntimeForVerify(emitted.sources)),
];

Map<String, String> _adaptCssBoxRuntimeForVerify(Map<String, String> sources) {
  var needsRuntime = false;
  var needsStates = false;
  for (final code in sources.values) {
    if (!needsRuntime && code.contains("'package:css_box/runtime.dart'")) needsRuntime = true;
    if (!needsStates && code.contains("'package:css_box/states.dart'")) needsStates = true;
  }
  if (!needsRuntime && !needsStates) return sources;
  final runtimeStubPath = !sources.containsKey('html_request.dart') ? 'html_request.dart' : 'form_controls.dart';
  const statesStubPath = 'css_states.dart';
  final out = <String, String>{};
  for (final MapEntry(key: path, value: code) in sources.entries) {
    var next = code;
    final depth = path.split('/').length - 1;
    final up = '../' * depth;
    if (needsRuntime && next.contains("'package:css_box/runtime.dart'")) {
      next = next.replaceAll("'package:css_box/runtime.dart'", "'$up$runtimeStubPath'");
    }
    if (needsStates && next.contains("'package:css_box/states.dart'")) {
      next = next.replaceAll("'package:css_box/states.dart'", "'$up$statesStubPath'");
    }
    out[path] = next;
  }
  if (needsRuntime && !out.containsKey(runtimeStubPath)) {
    out[runtimeStubPath] = cssBoxRuntimeVerifyStub;
  }
  if (needsStates && !out.containsKey(statesStubPath)) {
    out[statesStubPath] = cssBoxStatesVerifyStub;
  }
  return out;
}

/// Builds the cross-page `AppTokens` / `AppColors` table for CSS custom
/// properties whose resolved values agree across `>= 2` pages.
ScreenVars? _buildSharedScreenVars(List<Emitter> emitters) {
  final colorVotes = <String, Map<int, ({int count, String field})>>{};
  final lenVotes = <String, Map<int, ({int count, double px, String field})>>{};
  final themedVotes = <String, Map<(int, int), ({int count, String field})>>{};

  for (final e in emitters) {
    final sv = e.screenVars;
    for (final entry in sv.constColors.entries) {
      final byVal = colorVotes.putIfAbsent(entry.key, () => {});
      final prev = byVal[entry.value.argb];
      byVal[entry.value.argb] = (count: (prev?.count ?? 0) + 1, field: prev?.field ?? entry.value.field);
    }
    for (final entry in sv.constLengths.entries) {
      final bucket = (entry.value.px * 1000).round();
      final byVal = lenVotes.putIfAbsent(entry.key, () => {});
      final prev = byVal[bucket];
      byVal[bucket] = (count: (prev?.count ?? 0) + 1, px: entry.value.px, field: prev?.field ?? entry.value.field);
    }
    for (final entry in sv.themedColors.entries) {
      final pair = (entry.value.light, entry.value.dark);
      final byVal = themedVotes.putIfAbsent(entry.key, () => {});
      final prev = byVal[pair];
      byVal[pair] = (count: (prev?.count ?? 0) + 1, field: prev?.field ?? entry.value.field);
    }
  }

  final constFieldNames = DartNames();
  final themedFieldNames = DartNames();
  final sharedColors = <String, ({String field, int argb})>{};
  final sharedLengths = <String, ({String field, double px})>{};
  final sharedThemed = <String, ({String field, int light, int dark})>{};

  for (final entry in colorVotes.entries) {
    MapEntry<int, ({int count, String field})>? best;
    for (final v in entry.value.entries) {
      if (v.value.count >= 2 && (best == null || v.value.count > best.value.count)) best = v;
    }
    if (best != null) {
      final field = constFieldNames.claim(best.value.field);
      sharedColors[entry.key] = (field: field, argb: best.key);
    }
  }
  for (final entry in lenVotes.entries) {
    MapEntry<int, ({int count, double px, String field})>? best;
    for (final v in entry.value.entries) {
      if (v.value.count >= 2 && (best == null || v.value.count > best.value.count)) best = v;
    }
    if (best != null) {
      final field = constFieldNames.claim(best.value.field);
      sharedLengths[entry.key] = (field: field, px: best.value.px);
    }
  }
  for (final entry in themedVotes.entries) {
    MapEntry<(int, int), ({int count, String field})>? best;
    for (final v in entry.value.entries) {
      if (v.value.count >= 2 && (best == null || v.value.count > best.value.count)) best = v;
    }
    if (best != null) {
      final field = themedFieldNames.claim(best.value.field);
      sharedThemed[entry.key] = (field: field, light: best.key.$1, dark: best.key.$2);
    }
  }

  if (sharedColors.isEmpty && sharedLengths.isEmpty && sharedThemed.isEmpty) return null;
  return ScreenVars(
    screenClass: 'App',
    constColors: sharedColors,
    constLengths: sharedLengths,
    themedColors: sharedThemed,
    uniqueConstColorByArgb: const {},
    uniqueThemedColorByPair: const {},
    isAppShared: true,
  );
}
