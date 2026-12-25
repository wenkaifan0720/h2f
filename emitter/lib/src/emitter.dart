/// The emitter: one page to Flutter code.
///
/// One widget per element, mirroring the DOM. Layout runs at runtime: plain
/// Flutter where it lays out identically, css_box where Flutter would lay
/// out differently. Nothing is pre-measured and nothing is per width.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:characters/characters.dart';

import 'code.dart';
import 'components.dart';
import 'dart_rename.dart';
import 'css/color.dart';
import 'css/font.dart';
import 'css/length.dart';
import 'codegen/runtime_names.dart';
import 'codegen/templates.dart';
import 'css/media_pred.dart' as media_pred;
import 'css/named.dart';
import 'defaults.dart';
import 'fonts.dart';
import 'ir_verify.dart';
import 'layout/policy.dart';
import 'layout_paths.dart';
import 'names.dart';
import 'manifest.dart';
import 'state_key.dart';
import 'target_capabilities.dart';
import 'pipeline/checked_engine.dart';
import 'raster.dart';
import 'page.dart';
import 'runtime.dart' show readsCssStates;
import 'sdk_names.dart' show flutterSdkPublicNames;

part 'layout/grid.dart';
part 'layout/margins.dart';
part 'layout/flow.dart';
part 'text/text.dart';
part 'text/inline.dart';
part 'layout/css_box_use.dart';
part 'layout/flex.dart';
part 'layout/row_fit.dart';
part 'layout/positioned.dart';
part 'box/sizing.dart';
part 'box/cache.dart';
part 'paint/background.dart';
part 'paint/box.dart';
part 'paint/filter.dart';
part 'paint/image.dart';
part 'widget_meta.dart';
part 'shape/jsx_match_helpers.dart';
part 'shape/anti_unify.dart';
part 'shape/repeats.dart';
part 'stateful.dart';
part 'pure_states.dart';
part 'styles.dart';
part 'manifest_collect.dart';
part 'box/box.dart';
part 'box/table.dart';
part 'box/controls.dart';
part 'layout/scroll.dart';
part 'paint/transform.dart';
part 'variants/variants.dart';
part 'variants/scope_states.dart';
part 'variants/merge.dart';
part 'opt/peephole.dart';
part 'opt/post_state.dart';
part 'opt/stateful_keys.dart';
part 'shape/extract.dart';
part 'shape/sel_opt.dart';
part 'codegen/render.dart';

/// What the emitter was asked for.
class Options {
  const Options({
    this.keys = false,
    this.reservedNames = const {},
    this.factorInteractiveComponents = false,
    this.names = true,
    this.statusBarHeight = 62,
    this.emojiFamily = 'Apple Color Emoji',
    this.states = true,
    this.plain = true,
    bool? referenceOnly,
    this.fillFrame = true,
    this.checkedSites,
    this.sourceShapeOnly = true,
    this.splitStyles = false,
    this.splitSections = false,
    this.splitComponents = false,
    this.autoSplitSectionLines,
    this.webLinks = true,
    this.useCssBoxRuntime = true,
    this.foldRepeats = false,
    this.familyPerPage = false,
    this.keyedFamilies = const {},
    this.layout = PackageLayout.flat,
    this.layoutPolicy,
    this.package,
    this.rewriteFuel = 200000,
    this.verifyIr = false,
  }) : referenceOnly = referenceOnly ?? !plain;

  /// These options with [keyedFamilies] as given.
  Options withKeyedFamilies(Set<String> families) => Options(
    keys: keys,
    reservedNames: reservedNames,
    factorInteractiveComponents: factorInteractiveComponents,
    names: names,
    statusBarHeight: statusBarHeight,
    emojiFamily: emojiFamily,
    states: states,
    plain: plain,
    referenceOnly: referenceOnly,
    fillFrame: fillFrame,
    checkedSites: checkedSites,
    sourceShapeOnly: sourceShapeOnly,
    splitStyles: splitStyles,
    splitSections: splitSections,
    splitComponents: splitComponents,
    autoSplitSectionLines: autoSplitSectionLines,
    webLinks: webLinks,
    useCssBoxRuntime: useCssBoxRuntime,
    foldRepeats: foldRepeats,
    familyPerPage: familyPerPage,
    keyedFamilies: families,
    layout: layout,
    layoutPolicy: layoutPolicy,
    package: package,
    rewriteFuel: rewriteFuel,
    verifyIr: verifyIr,
  );

  /// Output directory structure under `lib/src/` (`flat` by default; `modular`
  /// groups theme, shared components, runtime helpers, and screens).
  final PackageLayout layout;

  /// Explicit layout lowering policy (`chromeExact` vs `responsive`).
  /// When null, falls back to [LayoutPolicyConfig.policy] (zone override or
  /// `H2F_LAYOUT_POLICY`, defaulting to [LayoutPolicy.chromeExact]).
  final LayoutPolicy? layoutPolicy;

  /// Additional host type and top-level declaration names to keep free.
  final Set<String> reservedNames;

  /// Opt into sharing interactive subtrees where the host can wire them.
  final bool factorInteractiveComponents;

  /// The package the output is (`h2f convert`): the fonts it bundles are
  /// named in it (`TextStyle.package`), its pictures are its assets.
  final String? package;

  /// How many node rewrites one stateful lowering may take before it is given
  /// up and the element keeps its `StateOwner`: a large page takes some 4000.
  final int rewriteFuel;

  /// Whether to read the output back for the invariants it is to keep, and
  /// throw an [IrInvariantError] where it breaks one ([verifyEmitterInvariants]).
  /// Opt-in for library callers, enabled by default by the conversion CLI.
  /// H2F_VERIFY_IR=1 also makes a failed promotion fatal without retrying.
  final bool verifyIr;

  bool get verifiesIr => verifyIr || Platform.environment['H2F_VERIFY_IR'] == '1';

  /// The families named by [Page.familyKey] in every page: those that pages
  /// emitted together give different files ([emitPages]).
  final Set<String> keyedFamilies;

  /// Each face under [Page.familyKey], its family marked with its files on
  /// the page: for the guard, whose one test process loads every page's
  /// faces, so two pages' `webfont` that are different files stay apart.
  final bool familyPerPage;

  /// Plain Flutter (`Column`, `Center` over a `ConstrainedBox`) where it
  /// lays out as css_box does; off writes css_box's widgets everywhere,
  /// to check the two lay out alike.
  final bool plain;

  /// P1 Stage-4 reference path: disable all 8 ad-hoc standard-widget shortcut
  /// families (`text`, `flex`, `flow`, `paint`, `grid`, `clip`, `image`,
  /// `ratio`) so every node lowers through `css_box` before Stage 5 rules run.
  final bool referenceOnly;

  /// Caller-supplied fixed-frame option (P0 Decision 10, rulings 81 & 93):
  /// stretch a root marked as a fixed frame to fill the device viewport.
  final bool fillFrame;

  /// P1 Stage 5 checked-candidate allowlist: when [referenceOnly] is true and
  /// this set is non-null, a checked rule fires on a node ONLY if its site ID
  /// (`<nodeId>:<family>`) is in this set.
  final Set<String>? checkedSites;

  /// P1 Exit Item 4: emit only source-derived names & CSS custom-property tokens
  /// (zero value/position names, zero numbered names, zero guessed widgets).
  final bool sourceShapeOnly;

  /// Emit visual styles (`BoxDecoration`, `TextStyle`, `FaceMetrics`,
  /// `InlineFont`, motion/animations, SVG assets) into a sibling
  /// `<screen>_styles.dart` library imported `as styles;`.
  final bool splitStyles;

  /// Split large screens into modular `part` files inside `lib/src/<screen>/`
  /// (`<screen>.dart`, `<screen>_styles.dart`, and section/state/animation parts).
  final bool splitSections;

  /// Emit each promoted cross-screen component into its own file under
  /// `lib/src/components/<snake_name>.dart`, with a barrel `components.dart`
  /// re-exporting all components (and `helpers.dart` if shared helpers exist).
  final bool splitComponents;

  /// Automatically split screens whose estimated Dart line count reaches this
  /// threshold into modular `part` files under `lib/src/<screen>/` even when
  /// [splitSections] is `false`. Defaults to `null` (flat `lib/src/<screen>.dart`
  /// unless [splitSections] is `true` or [layout] is [PackageLayout.modular]).
  final int? autoSplitSectionLines;

  /// Emit HTML web-link/request runtime (`HtmlRequestScope`, `HtmlLink`,
  /// `HtmlAnchorTarget`, `html_request.dart`). When `false` (app-scaffold mode),
  /// links lower to lightweight `RouteScope.go` callbacks (`onNavigate`) and
  /// form controls use standalone `form_controls.dart` only when needed.
  final bool webLinks;

  /// Import runtime interaction, form control, navigation, responsive, and CSS
  /// state helpers from `package:css_box/runtime.dart` and
  /// `package:css_box/states.dart` (`css_box ^0.2.3`) instead of copying
  /// standalone runtime files or per-screen helper classes into the output.
  final bool useCssBoxRuntime;

  /// Fold contiguous repeated siblings into collection-`for` loops backed by
  /// hoisted data tables. Off by default so emitted trees mirror the HTML
  /// element structure directly alongside reusable class-based widgets.
  final bool foldRepeats;

  /// FORMAT v2 states, transitions and animations; off draws the page as
  /// it first shows only.
  final bool states;

  /// The family a run with emoji falls back to, as Chrome's does on Apple
  /// systems.
  final String emojiFamily;

  /// Element-id `Key`s for the guard; never in shipped output.
  final bool keys;

  /// `layer-name` as the name and doc comment of the element's widget.
  final bool names;

  /// The height of the `status-bar` placeholder where the page states none.
  final double statusBarHeight;
}

/// What the page used, for the notes and the report.
class Stats {
  int elements = 0, flexLines = 0, plainFlex = 0, plainFlows = 0, texts = 0, placeholders = 0, positioned = 0;

  /// The private widgets, the uses of them, and the deepest build method
  /// (widgets nested in one `build`).
  int widgets = 0, widgetUses = 0, maxBuildDepth = 0;

  /// Blocks whose lines are an InlineFlow, and grid containers.
  int inlineFlows = 0, grids = 0;

  /// The page's bands of widths (FORMAT v1.3), and the places a widget
  /// changes kind between them (its alternatives written side by side).
  int bands = 1, bandForks = 0;
  final Map<String, int> gaps = {};
  String? Function()? _currentNode;
  final _locations = <(String?, String)>{};
  void gap(String what) {
    gaps[what] = (gaps[what] ?? 0) + 1;
    _locations.add((_currentNode?.call(), what));
  }

  /// The css_box widgets the code calls, by name and the reason each is
  /// css_box rather than a built-in widget (M1).
  final Map<String, int> cssBox = {};
}

/// Who lays a box out.
enum Parent { flexLine, row, column, stack, root }

/// What a box's parent hands it: whether each axis comes tight.
class Ctx {
  const Ctx(
    this.parent, {
    this.tightW = false,
    this.tightH = false,
    this.fillW = false,
    this.boundedH = true,
    this.measuredH = false,
  });
  final Parent parent;
  final bool tightW, tightH;

  /// Whether the box fills the width it is let have, its own `auto` width
  /// under a `Center` that loosens the column's.
  final bool fillW;

  /// Whether a tight/stretch vertical constraint from above is guaranteed to
  /// remain finitely bounded by the host (`false` at a `fillFrame` root, which
  /// an app shell may mount inside an unbounded vertical `SingleChildScrollView`).
  final bool boundedH;

  /// Whether some layout pass hands the box no bound on its height before the
  /// tight one [tightH] speaks of: a `TrackCell` or a `FlexCell` of `auto`
  /// height is measured at `maxHeight: infinity`, then stretched. It holds for
  /// every box under the cell that takes its height from above, down to one of
  /// a stated height: a vertical `Expanded`, `Spacer` or `heightFactor` there
  /// throws in the first pass.
  final bool measuredH;
}

/// Four edges in px.
class Edges {
  const Edges(this.l, this.t, this.r, this.b, {this.x});
  static const zero = Edges(0, 0, 0, 0);
  final double l, t, r, b;

  /// Dart for the sides that read the viewport (`clamp(20px, 4vw, 56px)`),
  /// by side name, where the widget is built; [l], [t], [r] and [b] are
  /// those sides at the viewport the page is lowered at.
  final Map<String, String>? x;
  bool get isZero => l == 0 && t == 0 && r == 0 && b == 0 && (x == null || x!.isEmpty);
  double get h => l + r;
  double get v => t + b;
  double side(String s) => switch (s) {
    'left' => l,
    'top' => t,
    'right' => r,
    _ => b,
  };
  Edges operator +(Edges o) {
    final e = Edges(l + o.l, t + o.t, r + o.r, b + o.b);
    if (x == null && o.x == null) return e;
    String? sum(String s) {
      final a = x?[s], c = o.x?[s];
      if (a == null && c == null) return null;
      if (c == null && o.side(s) == 0) return a;
      if (a == null && side(s) == 0) return c;
      return '${a ?? fmt(side(s))} + ${c ?? fmt(o.side(s))}';
    }

    final m = {
      for (final s in const ['left', 'top', 'right', 'bottom'])
        if (sum(s) case final v?) s: v,
    };
    return Edges(e.l, e.t, e.r, e.b, x: m.isEmpty ? null : m);
  }
}

/// The Dart class name of a page.
String screenClassOf(String id) {
  final parts = id.split(RegExp(r'[^A-Za-z0-9]+')).where((p) => p.isNotEmpty);
  final name = parts.map((p) => p[0].toUpperCase() + p.substring(1)).join();
  if (name.isEmpty) return 'Page';
  return RegExp(r'^[0-9]').hasMatch(name) ? 'Page$name' : name;
}

/// The Dart file name of a page.
String fileNameOf(String id) {
  final stem = id.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((p) => p.isNotEmpty).join('_');
  return '${stem.isEmpty ? 'page' : stem}.dart';
}

/// One page, lowered to a widget tree and then rendered as Dart.
///
/// The CSS-to-css_box layout mapping is in the parts under layout/ (flex,
/// grid, block flow and floats, margins, positioned boxes) and text/ (runs
/// and inline formatting), each an extension on this class; structure,
/// bands, states, names and paint are here.
class Emitter {
  Emitter(
    this.page,
    this.tokens, {
    this.options = const Options(),
    String? screenClass,
    String? fileName,
    String? stylesFileName,
    Map<String, String>? svgs,
    Map<String, Node>? origin,
    ScreenVars? screenVars,
    this.hintDirtyIds,
    Map<String, (double, double)?>? rasterFiles,
    Map<String, String?>? svgFiles,
    Map<String, String?>? pictureFiles,
    Set<String>? labelForIds,
  }) : screenClass = screenClass ?? screenClassOf(page.id),
       fileName = fileName ?? fileNameOf(page.id),
       stylesFileName =
           stylesFileName ?? (fileName ?? fileNameOf(page.id)).replaceFirst(RegExp(r'\.dart$'), '_styles.dart'),
       _svgs = svgs ?? {},
       _originGiven = origin,
       _screenVarsGiven = screenVars,
       _rasterFiles = rasterFiles ?? {},
       _svgFiles = svgFiles ?? {},
       _pictureFiles = pictureFiles ?? {},
       _labelForIdsGiven = labelForIds,
       _byIdPatch = null,
       _byIdBase = null,
       _hasFloatsGiven = null,
       _orderGiven = null,
       _orderPatch = null,
       _vertFracRef = null,
       _vertFracPatched = null {
    _containingBlocks();
  }

  Emitter._forPatch(
    Emitter ref,
    this._byIdPatch,
    Set<String> dirtyBoxes, {
    required Map<Node, Node> oldToNew,
    required Map<Node, int> this._orderPatch,
  }) : page = ref.page,
       tokens = ref.tokens,
       options = ref.options,
       screenClass = ref.screenClass,
       fileName = ref.fileName,
       stylesFileName = ref.stylesFileName,
       _svgs = ref._svgs,
       _originGiven = ref._origin,
       _screenVarsGiven = ref.screenVars,
       hintDirtyIds = null,
       _rasterFiles = ref._rasterFiles,
       _svgFiles = ref._svgFiles,
       _pictureFiles = ref._pictureFiles,
       _labelForIdsGiven = ref._labelForIds,
       _byIdBase = ref._byId,
       _hasFloatsGiven = ref._hasFloats,
       _orderGiven = ref._order,
       _vertFracRef = ref,
       _vertFracPatched = Set<Node>.identity()..addAll(oldToNew.values) {
    _isFrameRoot = ref._isFrameRoot;
    _rootHolds = ref._rootHolds;
    _svgRefCache = ref._svgRefCache;
    _bandCaches = ref._bandCaches;
    _reuseBoxes = ref._recordBoxes ?? ref._reuseBoxes;
    _textBase = ref._textBase;
    _cascadePlan = ref._cascadePlan;
    _forceFlexLineIds = ref._bandCaches?.forceFlexLineIds ?? ref._forceFlexLineIds;
    _forceTracksIds = ref._bandCaches?.forceTracksIds ?? ref._forceTracksIds;
    _forceTableBoxIds = ref._bandCaches?.forceTableBoxIds ?? ref._forceTableBoxIds;
    _dirtyBoxes = dirtyBoxes;
    if (ref._collapsedCells.isNotEmpty) _collapsedCells.addAll(ref._collapsedCells);
    if (_canvasLayers[ref] case final c?) _canvasLayers[this] = oldToNew[c] ?? c;
    if (_canvasSuppressedColor[ref] case final s?) _canvasSuppressedColor[this] = oldToNew[s] ?? s;
    if (_paintsOf[ref] case final p?) _paintsOf[this] = p;
    if (_quietOf[ref] case final q?) _quietOf[this] = q;
    if (_transformsOf[ref] case final t?) _transformsOf[this] = t;
    if (_everyOf[ref] case final e?) _everyOf[this] = e;
    for (final entry in oldToNew.entries) {
      if (ref._absAt[entry.key] case final list?) {
        _absAt[entry.value] = [for (final a in list) oldToNew[a] ?? a];
      }
    }
  }

  final Map<String, Node>? _byIdPatch;

  final Map<String, Node>? _byIdBase;

  final bool? _hasFloatsGiven;

  final Map<Node, int>? _orderGiven;

  final Map<Node, int>? _orderPatch;

  final Map<String, Node>? _originGiven;

  final ScreenVars? _screenVarsGiven;

  final Set<String>? hintDirtyIds;

  final Set<String>? _labelForIdsGiven;

  /// The page's elements as the page.json has them, by id: what every
  /// band and variant of an element is worked out from.
  late final Map<String, Node> _origin =
      _originGiven ??
      {
        for (final e in _elements)
          if (e.id != null) e.id!: e,
      };

  final Page page;

  late final List<Node> _elements = page.elements;

  final Tokens tokens;

  late final ScreenVars screenVars = _screenVarsGiven ?? _buildScreenVars();

  final Options options;

  late final stats = Stats().._currentNode = () => _useNode?.id;

  late final bool _hasFloats = _hasFloatsGiven ?? _elements.any((n) => (n['float'] ?? 'none') != 'none');

  final Map<Node, List<Node>> _absAt = {};

  final Map<Node, String> _displays = {};

  final Map<Node, double> _vertFracUpCache = Map.identity();

  final Map<Node, double> _vertFracDownCache = Map.identity();

  final Map<Node, double> _vertFracScopeUpCache = Map.identity();

  final Map<Node, double> _vertFracScopeDownCache = Map.identity();

  final Emitter? _vertFracRef;

  final Set<Node>? _vertFracPatched;

  final Set<String> pictureIds = {};

  final _crossSources = <String, _ComponentSources>{};
  // Shared constructors remain available to the sibling repeat folder.
  // They must never enter the mutable list of local widget definitions.
  final _sharedCalls = <String, _Def>{};

  _StyleSheet? _emittedStyles;

  final _declarationModules = <String, String>{};

  final _screenHelpers = <String>{};

  bool _importsCssBox = false, _importsCssBoxRuntime = false, _importsMaterial = false, _hasControls = false;

  void _dynamicLeaf(X x, String role) {
    if (x is! Lit || x.stringValue == null) return;
    final uses = _assetOrigins[x];
    if (role == 'icon') uses?.dynamicIcons.add(x.stringValue!);
    if (role == 'picture') uses?.dynamicPictures.add(x.stringValue!);
  }

  final List<_DataDecl> _dataDecls = [];

  final List<(String name, RecordX value)> _toneDecls = [];

  /// Transient JSX slot-lifting metadata populated during `_finishWidgets`.
  final Map<X, ({String slot, bool nullable, bool bang})> _liftedSlotInfo = Map<X, ({String slot, bool nullable, bool bang})>.identity();

  /// Transient per-Ref boolean flags driving `Cond('<flag>', ...)` items emitted
  /// during `_uniteByComponent`.
  final Map<Ref, Map<String, bool>> _condBoolFlags = Map<Ref, Map<String, bool>>.identity();

  Map<String, _Def>? _walkDefsByName;

  Map<String, _Def>? _expandedDefsByName;

  final Set<String> _controllerBoolNotifierFields = {};

  static final _pureDeclNameRx = RegExp(r'^(?:const|class)\s+([A-Za-z_][A-Za-z0-9_]*)\b', multiLine: true);

  /// All top-level private and public identifiers reserved or already claimed
  /// within this screen library (`part` files share one library scope).
  Set<String> _libraryReservedNames({_Def? excludeStateOf, bool excludeSk = false}) => <String>{
    ...options.reservedNames,
    screenClass,
    '_${screenClass}State',
    '_${screenClass}StateController',
    '_${screenClass}StateScope',
    if (_screenControllerClass != null) _screenControllerClass!,
    if (_screenScopeClass != null) _screenScopeClass!,
    '_Tokens',
    '_Colors',
    'AppTokens',
    'AppColors',
    '${screenClass}Tokens',
    '${screenClass}Colors',
    screenVars.tokensClass,
    screenVars.colorsClass,
    '_wordJoiner',
    '_unfocus',
    if (!excludeSk) _skClassName,
    '_KeyframeDriver',
    '_KeyframeDriverState',
    '_Interact',
    '_InteractState',
    '_FocusWithin',
    '_FocusWithinState',
    '_FocusState',
    '_FocusStateState',
    '_motion',
    '_animations',
    for (final d in _defs) ...[d.name, if (d.isStateful && !identical(d, excludeStateOf)) '${d.name}State'],
    for (final a in _animWidgetDefs) ...[a.cls, a.stateCls],
    for (final dd in _dataDecls) dd.name,
    for (final (nm, _) in _toneDecls) nm,
    for (final decl in _pureStateDecls)
      for (final m in _pureDeclNameRx.allMatches(decl)) m.group(1)!,
    ..._svgs.values,
    ..._images.values,
    ..._timingNames.values,
  };

  bool _usesCssBox = false, _usesPictures = false, _usesUi = false;

  bool usesRequests = false;

  bool usesNavigation = false;

  bool usesFormControls = false;

  bool usesUnfocusHelper = false;

  bool _usesLocalHoverHelper = false;

  bool _localHoverHasNotifier = false;

  bool _localHoverHasCursor = false;

  String? _localHoverHelperSource;

  /// Optional cross-page shared stylesheet & components registries set by
  /// `emitPages` when lowering `>= 2` pages together.
  SharedStyleSheet? sharedStyles;

  SharedComponents? sharedComponents;

  /// Public component names promoted directly into this screen's AST by
  /// [CrossScreenFactorer].
  final Set<String> _promotedPublicNames = {};

  bool _isPromotedComponent(String name) =>
      _promotedPublicNames.contains(name) || (sharedComponents?.hasPublicComponent(name) ?? false);

  bool get usesInteractHelper => _usesInteractHelper;

  bool get usesFocusWithinHelper => _usesFocusWithinHelper;

  bool get usesFocusStateHelper => _usesFocusStateHelper;

  bool get usesKeyframeDriverHelper => _animWidgetDefs.isNotEmpty;

  bool get usesLocalHoverHelper => _usesLocalHoverHelper;

  bool get localHoverHasNotifier => _localHoverHasNotifier;

  bool get localHoverHasCursor => _localHoverHasCursor;

  /// The page's svg markup, each once, as `const _svg<n>` at the end of
  /// the file.
  final Map<String, String> _svgs;

  Map<String, _SvgRefTarget>? _svgRefCache;

  X? _tree;

  final String screenClass;

  final String fileName;

  /// The sibling stylesheet file name (`home_styles.dart`) when `options.splitStyles` is on.
  final String stylesFileName;

  /// Path of the screen's entry library relative to `lib/src/` (`home.dart` or
  /// `home/home.dart` when [Options.splitSections] splits the screen).
  late String relativePath = fileName;

  /// Path of the sibling stylesheet relative to `lib/src/`.
  late String stylesRelativePath = stylesFileName;

  /// Modular `part` files emitted alongside [relativePath] (relative to
  /// `lib/src/` -> Dart source starting with `part of '<fileName>';`).
  final Map<String, String> partFiles = {};

  /// The sibling stylesheet Dart source written by the last [render] call, or null.
  String? stylesSource;

  /// Whether this page declares any `:target` pseudo-class states requiring
  /// in-page `#fragment` tracking even when `options.webLinks` is false.
  late final bool _hasTargetPseudo = page.stateIndex.keys.any((k) => k.contains(':target'));

  /// Variant-invariant DOM pre-order index for every [Kid] in [page.root].
  Map<Kid, int>? _domOrder;

  /// Collision-free private `ValueKey<Object>` subclass name for this screen
  /// (`_Sk`, `_Sk2`, `_Sk3`, ...), chosen to never collide with host loop
  /// variables, host slots/expressions, or screen definitions.
  String _skClassName = '_Sk';

  /// Host identifiers discovered from source pages (`slotLoop`, `hostRepeat`,
  /// `hostSlot`, `slotExpr`), preserved across subsequent `_pickSkClassName`
  /// calls so the chosen key class name never shrinks back to a colliding name.
  final Set<String> _hostPageIds = {};

  /// Emitter-wide monotonic base-ID counter for collision-free private `_Sk`
  /// identity keys shared between `_mergeList` and `_keyDynamicStatefulBoundaries`.
  int _nextSkId = 0;

  /// Picks a collision-free private key class name (`_Sk`, `_Sk2`, ...) that
  /// does not collide with any host identifier in [pages], `_tree`, `_defs`, or
  /// reserved screen names. Rewrites any already-emitted deferred key calls in
  /// `_tree` when the chosen name changes.
  void _pickSkClassName([Iterable<Page> pages = const []]) {
    final used = <String>{..._libraryReservedNames(excludeSk: true), ..._hostPageIds};
    final wordRx = RegExp(r'\b[A-Za-z_]\w*\b');
    void addWords(String? s, {Set<String>? target}) {
      if (s == null || s.isEmpty) return;
      final out = target ?? used;
      for (final m in wordRx.allMatches(s)) {
        out.add(m[0]!);
      }
    }

    void addCodeIds(String? s, {Set<String>? target}) {
      if (s == null || s.isEmpty) return;
      (target ?? used).addAll(dartCodeReferencedIdentifiers(s));
    }

    void scanParamValue(Object? v, Set<String> target) {
      switch (v) {
        case {'ref': final String ref}:
          addCodeIds(ref, target: target);
        case List values:
          for (final item in values) {
            scanParamValue(item, target);
          }
        default:
          break;
      }
    }

    for (final p in pages) {
      for (final n in p.elements) {
        if (n.slotLoop case final sl?) {
          addWords(sl.varName, target: _hostPageIds);
          addCodeIds(sl.countExpr, target: _hostPageIds);
        }
        if (n.hostRepeat case final hr?) {
          addWords(hr.itemVar, target: _hostPageIds);
          addWords(hr.collection, target: _hostPageIds);
          addCodeIds(hr.countExpr, target: _hostPageIds);
          addWords(hr.templateRef, target: _hostPageIds);
        }
        if (n.hostSlot case final hs?) {
          addWords(hs.role, target: _hostPageIds);
          addWords(hs.owner, target: _hostPageIds);
          for (final val in hs.params.values) {
            scanParamValue(val, _hostPageIds);
          }
        }
        addCodeIds(n.slotExpr, target: _hostPageIds);
      }
    }
    used.addAll(_hostPageIds);

    final seen = Set<X>.identity();
    void scanX(X x) {
      if (!seen.add(x)) return;
      switch (x) {
        case Lit l:
          addCodeIds(l.code);
        case Param p:
          addWords(p.name);
        case Cond c:
          addCodeIds(c.test);
          scanX(c.item);
        case Named nm:
          scanX(nm.inner);
        case ForX f:
          addWords(f.binder);
          addWords(f.indexBinder);
          addCodeIds(f.countExpr);
          if (f.data case final d?) scanX(d);
          scanX(f.body);
        case Fn f:
          addWords(f.params);
          scanX(f.body);
        case Then t:
          scanX(t.target);
          addCodeIds(t.suffix);
        case Ref r:
          scanX(r.call ?? r.body);
        case Sel s:
          scanX(s.flag);
          scanX(s.on);
          scanX(s.off);
        case Call c:
          if (c.hostCall || c.name != _skClassName) addWords(c.name);
          for (final a in c.pos) {
            scanX(a);
          }
          for (final v in c.named.values) {
            scanX(v);
          }
        case MapX m:
          for (final it in m.items) {
            scanX(it);
          }
        case ListX l:
          for (final it in l.items) {
            scanX(it);
          }
        case Pick p:
          for (final (_, v) in p.runs) {
            scanX(v);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            scanX(v);
          }
        default:
          break;
      }
    }

    if (_tree != null) scanX(_tree!);
    for (final d in _defs) {
      used.add(d.name);
      for (final p in d.params) {
        used.add(p.$1);
      }
      scanX(d.body);
    }

    var cand = '_Sk';
    var n = 2;
    while (used.contains(cand)) {
      cand = '_Sk$n';
      n++;
    }
    if (cand == _skClassName) return;
    final oldSk = _skClassName;
    _skClassName = cand;
    if (_tree != null) {
      final memo = Map<X, X>.identity();
      X rewriteSk(X x) {
        if (memo[x] case final prev?) return prev;
        memo[x] = x;
        final X out;
        switch (x) {
          case Ref r:
            if (r.call != null) {
              out = r;
            } else {
              final nb = rewriteSk(r.body);
              if (!identical(nb, r.body)) r.body = nb;
              out = r;
            }
          case Sel s:
            final nf = rewriteSk(s.flag);
            final non = rewriteSk(s.on);
            final noff = rewriteSk(s.off);
            out = identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
          case Call c:
            final nextName = !c.hostCall && c.name == oldSk ? cand : c.name;
            var diff = nextName != c.name;
            final pos = <X>[];
            for (final a in c.pos) {
              final na = rewriteSk(a);
              if (!identical(na, a)) diff = true;
              pos.add(na);
            }
            final named = <String, X>{};
            for (final e in c.named.entries) {
              final nv = rewriteSk(e.value);
              if (!identical(nv, e.value)) diff = true;
              named[e.key] = nv;
            }
            out = diff
                ? (Call(nextName, pos: pos, named: named, ctorConst: c.ctorConst, hostCall: c.hostCall)
                    ..why = c.why
                    ..sourceNode = c.sourceNode)
                : c;
          case MapX m:
            var diff = false;
            final items = <X>[];
            for (final it in m.items) {
              final ni = rewriteSk(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? MapX(m.keys, items) : m;
          case TypedListX tl:
            var diff = false;
            final items = <X>[];
            for (final it in tl.items) {
              final ni = rewriteSk(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? TypedListX(tl.elementType, items) : tl;
          case ListX l:
            var diff = false;
            final items = <X>[];
            for (final it in l.items) {
              final ni = rewriteSk(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? ListX(items, flexOrder: l.flexOrder) : l;
          case Pick p:
            var diff = false;
            final runs = <(int, X)>[];
            for (final (bp, v) in p.runs) {
              final nv = rewriteSk(v);
              if (!identical(nv, v)) diff = true;
              runs.add((bp, nv));
            }
            out = diff ? Pick(runs, p.tokens) : p;
          case Cond c:
            final ni = rewriteSk(c.item);
            out = identical(ni, c.item) ? c : c.withItem(ni);
          case Named nm:
            final ni = rewriteSk(nm.inner);
            out = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case ForX f:
            final nd = f.data == null ? null : rewriteSk(f.data!);
            final nb = rewriteSk(f.body);
            out = identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
          case Fn f:
            final nb = rewriteSk(f.body);
            out = identical(nb, f.body) ? f : Fn(f.params, nb);
          case Then t:
            final nt = rewriteSk(t.target);
            out = identical(nt, t.target) ? t : Then(nt, t.suffix);
          case RecordX r:
            var diff = false;
            final fields = <(String, X)>[];
            for (final (k, v) in r.fields) {
              final nv = rewriteSk(v);
              if (!identical(nv, v)) diff = true;
              fields.add((k, nv));
            }
            out = diff ? RecordX(fields) : r;
          default:
            out = x;
        }
        return memo[x] = out;
      }

      _tree = rewriteSk(_tree!);
    }
  }

  /// Element ids whose interactive states change `order` or `z-index`.
  late final Set<String> _stateReorderIds = {
    for (final n in page.elements)
      if (n.id != null &&
          (n.states.values.any((d) => d.style.containsKey('order') || d.style.containsKey('z-index')) ||
              n.ranges.any(
                (r) => r.states.values.any((d) => d.style.containsKey('order') || d.style.containsKey('z-index')),
              )))
        n.id!,
  };

  /// Element ids whose responsive `ranges` change `order` or `z-index` from base.
  late final Set<String> _rangeReorderIds = {
    for (final n in page.elements)
      if (n.id != null &&
          n.ranges.any(
            (r) =>
                (r.style['order'] != null && r.style['order'] != (n.style['order'] ?? '0')) ||
                (r.style['z-index'] != null && r.style['z-index'] != (n.style['z-index'] ?? 'auto')),
          ))
        n.id!,
  };

  /// Keep single-page lowering self-contained.
  void lower() {
    lowerLayout();
    finishLowering();
  }

  /// Strip only fields the pages agree on in both appearances. This leaves
  /// each screen's variable typography explicit in the layout IR, so the
  /// same authored subtree has the same representation everywhere.
  static void prepareSharedTextBase(List<Emitter> emitters) {
    final bases = <(Emitter, Call, Call?)>[];
    for (final e in emitters) {
      final was = (mathViewportWidth, mathViewportHeight);
      mathViewportWidth = e.page.width;
      mathViewportHeight = e.page.height;
      try {
        if (e._pickTextBasePair() case (final light, final dark)) bases.add((e, light, dark));
      } finally {
        mathViewportWidth = was.$1;
        mathViewportHeight = was.$2;
      }
    }
    if (bases.isEmpty) return;
    final keys = bases.first.$2.named.keys.toSet();
    for (final (_, light, dark) in bases.skip(1)) {
      keys.removeWhere(
        (k) =>
            light.named[k]?.render(true) != bases.first.$2.named[k]?.render(true) ||
            (dark ?? light).named[k]?.render(true) != (bases.first.$3 ?? bases.first.$2).named[k]?.render(true),
      );
    }
    // A package qualifier and its font names form a single unit.
    const family = {'fontFamily', 'package', 'fontFamilyFallback'};
    if (bases.any((b) => b.$2.named.keys.any((k) => family.contains(k) && !keys.contains(k)))) keys.removeAll(family);
    Call common(Call base) => Call('TextStyle', named: {for (final k in keys) k: base.named[k]});
    for (final (e, light, dark) in bases) {
      e._textBase = common(light);
      if (dark != null && keys.contains('color')) e._textBaseDark = common(dark);
      // Per-page cascade decisions must not reintroduce a different base.
      e._textBaseRaw = null;
    }
  }

  /// Build the responsive layout and preserve its element boundaries until
  /// cross-screen sharing has had an opportunity to use them.
  void lowerLayout() {
    for (final n in page.elements) {
      n.readProperties = {};
      n.unsupportedCss = {};
    }
    final was = (mathViewportWidth, mathViewportHeight);
    mathViewportWidth = page.width;
    mathViewportHeight = page.height;
    try {
      final bands = page.bands;
      // Each band's page before the base lowering writes resolved lengths
      // into the base elements' styles.
      if (options.sourceShapeOnly) tokens.sourceOnly = true;
      final pages = _otherBandPages(page, bands);
      _pickSkClassName([page, ...pages.values]);
      if (_textBase == null) {
        if (_pickTextBasePair() case (final light, final dark)) {
          _textBase = light;
          _textBaseDark = dark;
        }
      }
      _cascadePlan ??= _buildCascadePlan();
      _rootHolds = _holdsOver([page, ...pages.values]);
      if (bands.length > 1 || options.states && (page.stateIndex.isNotEmpty || page.keyframes.isNotEmpty)) {
        _bandCaches = _LoweringCache(_owned, this);
        _recordBoxes = _BoxCache();
        _bandCaches!.bands[page.width] = _recordBoxes!;
      }
      _phase('lower', _lowerTree);
      if (bands.length > 1) _phase('bands ${bands.length}', () => _mergeBands(bands, pages));
      _phase('variants', () => _mergeVariants(bands));
      if (_pendingVariantTableBoxIds.isNotEmpty) {
        final extra = {..._pendingVariantTableBoxIds};
        _pendingVariantTableBoxIds.clear();
        _forceTableBoxIds = {..._forceTableBoxIds, ...extra};
        _plainTables.clear();
        _plainSpillTables.clear();
        _refs.clear();
        _refNode.clear();
        _emittedFlexLineIds.clear();
        _emittedPlainFlexIds.clear();
        _emittedTracksIds.clear();
        _emittedPlainGridIds.clear();
        _emittedTableBoxIds.clear();
        _emittedPlainTableIds.clear();
        _portFillers.clear();
        _plainGridNodes.clear();
        if (_bandCaches != null) {
          _bandCaches = _LoweringCache(_owned, this)
            ..forceFlexLineIds.addAll(_forceFlexLineIds)
            ..forceTracksIds.addAll(_forceTracksIds)
            ..forceTableBoxIds.addAll(_forceTableBoxIds);
          _recordBoxes = _BoxCache();
          _bandCaches!.bands[page.width] = _recordBoxes!;
        }
        _phase('lower', _lowerTree);
        if (bands.length > 1) _phase('bands ${bands.length}', () => _mergeBands(bands, pages));
        _phase('variants', () => _mergeVariants(bands));
        _pendingVariantTableBoxIds.clear();
      }
      if (_bandCaches != null) {
        // The merged tree now owns the refs that widget extraction edits.
        _recordBoxes = null;
        _bandCaches = null;
        _collectRefs();
      }
      _phase('scope states', _scopeStates);
      _phase('tidy', _tidy);
      if (!options.keys && !options.referenceOnly) {
        _phase('stateful keys', _keyDynamicStatefulBoundaries);
      } else if (!options.keys) {
        _phase('stateful keys', () => _keyDynamicStatefulBoundaries(onlyUpgradeExistingSk: true));
      }
    } finally {
      mathViewportWidth = was.$1;
      mathViewportHeight = was.$2;
    }
  }

  /// Extract local widgets, lower state and simplify the remaining screen.
  void finishLowering() {
    final was = (mathViewportWidth, mathViewportHeight);
    mathViewportWidth = page.width;
    mathViewportHeight = page.height;
    try {
      final verifyWhole = Platform.environment.containsKey('H2F_VERIFY_WHOLE_TREE');
      final beforeMemo = verifyWhole ? Map<X, String>.identity() : null;
      final beforeWhole = verifyWhole ? _wholeTreeKey(_tree!, memo: beforeMemo) : null;
      final beforeRefs = verifyWhole ? {for (final r in _refs) r: _wholeTreeKey(r.body, memo: beforeMemo)} : null;
      _phase('widgets', _finishWidgets);
      final defMapPre = verifyWhole ? {for (final d in _defs) d.name: d} : null;
      final afterWidgetsWhole = verifyWhole ? _wholeTreeKey(_tree!, defs: defMapPre) : null;
      _countCopies();
      if (options.foldRepeats) _phase('repeats', _foldRepeats);
      if (verifyWhole) {
        final defMap = {for (final d in _defs) d.name: d};
        final declMap = {for (final dd in _dataDecls) dd.name: dd.items};
        final toneMap = {for (final (nm, rec) in _toneDecls) nm: rec};
        final afterMemo = Map<X, String>.identity();
        final afterWhole = _wholeTreeKey(_tree!, defs: defMap, dataDecls: declMap, toneDecls: toneMap, memo: afterMemo);
        if (beforeWhole != afterWhole) {
          final stage = beforeWhole != afterWidgetsWhole ? 'WIDGETS' : 'REPEATS';
          final badDefs = <String>[];
          for (final r in _refs) {
            if (r.call == null) continue;
            final exp = _wholeTreeKey(r.call!, defs: defMap, dataDecls: declMap, toneDecls: toneMap, memo: afterMemo);
            if (exp != beforeRefs![r]) {
              if (!badDefs.contains(r.call!.name)) badDefs.add(r.call!.name);
            }
          }
          stderr.writeln('WHOLE_TREE_MISMATCH [$stage] ${page.id} (keys=${options.keys}) badDefs=$badDefs');
        }
      }
      _phase('stateful widgets', _lowerLocalStatefulWidgets);
      _phase('pure states', _eliminateCssStates);
      _simplifyDeadLoops();
      if (!options.keys && !options.referenceOnly) {
        _collapseHoverPressWidgets();
        _factorDarkStateBranches();
        _inlineTrivialSingleUseDefs();
        _fuseContainersFinal();
      }
      _pruneDegenerateSelsAndDeadLocalStates();
      if (!options.keys && !options.referenceOnly) {
        _unifyPostStateDefs();
      }
      if (options.foldRepeats) {
        final prePostState = verifyWhole
            ? _wholeTreeKey(
                _tree!,
                defs: {for (final d in _defs) d.name: d},
                dataDecls: {for (final dd in _dataDecls) dd.name: dd.items},
                toneDecls: {for (final (nm, rec) in _toneDecls) nm: rec},
              )
            : null;
        _phase('repeats post-state', () => _foldRepeats(postState: true));
        if (verifyWhole) {
          final afterPostState = _wholeTreeKey(
            _tree!,
            defs: {for (final d in _defs) d.name: d},
            dataDecls: {for (final dd in _dataDecls) dd.name: dd.items},
            toneDecls: {for (final (nm, rec) in _toneDecls) nm: rec},
          );
          if (prePostState != afterPostState) {
            stderr.writeln('WHOLE_TREE_MISMATCH [REPEATS_POST_STATE] ${page.id} (keys=${options.keys})');
          }
        }
      }
      _enforceSafeBuildDepth();
      if (_sharedCalls.isNotEmpty) _hoistSharedTones();
      _countCssBox();
    } finally {
      mathViewportWidth = was.$1;
      mathViewportHeight = was.$2;
    }
    stats
      ..widgets = _defs.length
      ..widgetUses = _refs.where((r) => r.call != null).length
      ..maxBuildDepth = [_buildDepth(_tree!), for (final d in _defs) _buildDepth(d.body)].fold(0, math.max);
  }

  final Set<String> unresolvedStateKeys = {};

  /// Check the lowered graph, including the parameter and state scopes of
  /// each widget. Generated Dart is verified separately with its package.
  List<IrViolation> verifyIr() => _tree == null
      ? const []
      : verifyIrInvariants(
          unresolvedStateKeys: unresolvedStateKeys,
          tree: _tree!,
          defs: [
            for (final d in _defs)
              IrDef(
                d.name,
                d.body,
                params: d.params,
                fields: [
                  for (final state in d.localStates) ...state.fields,
                  for (final group in d.localGroups) (group.fieldName, 'int'),
                  for (final disclosure in d.localDisclosures) (disclosure.fieldName, 'bool'),
                ],
                subst: d.subst,
                silent: d.silent,
                owners: d.owners,
              ),
          ],
          proxies: {for (final a in _animWidgetDefs) a.cls},
          sources: const {},
          referenceOnly: options.referenceOnly,
        );

  /// P1 Stage 5 finite ledger of checked candidate sites enumerated during [lower].
  final List<CheckedCandidateSite> enumeratedSites = [];

  final Set<String> _seenSiteIds = {};

  /// Enumerate a Stage-5 checked candidate site on [n] for [family] and decide
  /// whether this trial permits it.
  bool _allowChecked(Node n, String family, String ruleId, String refPart, String candPart) {
    final nodeKey = n.id ?? 'anon_${enumeratedSites.length}';
    final siteId = '$nodeKey:$family';
    if (_seenSiteIds.add(siteId)) {
      final lifetimeOk =
          !n.ranges.any((b) => b.style.containsKey('display')) &&
          !n.states.values.any((d) => d.style.containsKey('display'));
      enumeratedSites.add(
        CheckedCandidateSite(
          siteId: siteId,
          ruleId: ruleId,
          sourceNodeId: nodeKey,
          boxId: nodeKey,
          referencePart: refPart,
          candidatePart: candPart,
          overlapsWith: const {},
          partGatePassed: true,
          lifetimePassed: lifetimeOk,
        ),
      );
    }
    if (!options.referenceOnly) return true;
    final allowed = options.checkedSites;
    return allowed != null && allowed.contains(siteId);
  }

  /// Runs one phase of [lower], its time on stderr where `H2F_TIMING` is set.
  void _phase(String name, void Function() run) {
    if (!Platform.environment.containsKey('H2F_TIMING')) return run();
    final watch = Stopwatch()..start();
    run();
    stderr.writeln('${page.id} $name ${watch.elapsedMilliseconds} ms');
  }

  /// The tree at the page's width: a `clamp()` of viewport units is read
  /// at it.
  void _lowerTree() {
    final was = (mathViewportWidth, mathViewportHeight);
    mathViewportWidth = page.width;
    mathViewportHeight = page.height;
    try {
      _lowerTreeAt();
    } finally {
      mathViewportWidth = was.$1;
      mathViewportHeight = was.$2;
    }
  }

  _BoxCache? _recordBoxes, _reuseBoxes;

  _LoweringCache? _bandCaches;

  Set<String> _dirtyBoxes = const {};

  bool _mergingBands = false;

  Set<String> _forceFlexLineIds = const {};

  Set<String> _forceTracksIds = const {};

  Set<String> _forceTableBoxIds = const {};

  final Set<String> _emittedFlexLineIds = {};

  final Set<String> _emittedPlainFlexIds = {};

  final Set<String> _emittedTracksIds = {};

  final Set<String> _emittedPlainGridIds = {};

  final Set<String> _emittedTableBoxIds = {};

  final Set<String> _emittedPlainTableIds = {};

  final Set<String> _pendingVariantTableBoxIds = {};

  void _noteFlexLine(String id) {
    _emittedFlexLineIds.add(id);
    _recordBoxes?.flexLineLog.add(id);
  }

  void _notePlainFlex(String id) {
    _emittedPlainFlexIds.add(id);
    _recordBoxes?.plainFlexLog.add(id);
  }

  void _noteTracks(String id) {
    _emittedTracksIds.add(id);
    _recordBoxes?.tracksLog.add(id);
  }

  void _notePlainGrid(String id) {
    _emittedPlainGridIds.add(id);
    _recordBoxes?.plainGridLog.add(id);
  }

  void _noteTableBox(String id) {
    _emittedTableBoxIds.add(id);
    _recordBoxes?.tableBoxLog.add(id);
  }

  void _notePlainTable(String id) {
    _emittedPlainTableIds.add(id);
    _recordBoxes?.plainTableLog.add(id);
  }

  void _lowerTreeAt() {
    for (final e in _elements) {
      if (e.id == null || _display(e) != 'table-cell') continue;
      for (Node? p = e.parent; p != null; p = p.parent) {
        final d = _display(p);
        if (d != 'table' && d != 'inline-table') continue;
        if (p['border-collapse'] == 'collapse') _collapsedCells.add(e.id!);
        break;
      }
    }
    _collapsedOf.clear();
    if (_originGiven == null) _nameColors();
    for (final e in _elements) {
      if (e.control != null) _controlSize(e);
    }
    // `ch` is the advance of "0" in the element's own face: px from here on.
    final candidates = _bandCaches?.chProperties;
    if (candidates == null || candidates.isNotEmpty) {
      for (final e in _elements) {
        final keys = candidates == null ? e.style.keys : candidates[e.id] ?? const <String>{};
        for (final key in keys) {
          final value = e.style[key];
          if (value != null && value.contains('ch') && _chUnitRx.hasMatch(value)) {
            e.style[key] = _resolveCh(e, value);
          }
        }
      }
    }
    final root = page.root;
    final frame = options.fillFrame && page.frame != null && page.frame == root.id;
    _isFrameRoot = frame;
    // The page scrolls down in the window (css-overflow-3 3.3: the viewport
    // is the root scroller), laid out at the window's size as it is
    // unscrolled, so at rest nothing moves; its fixed boxes stay where the
    // window is and its sticky ones stick (css_box's FixedLayer, Sticky).
    claimCanvas();
    _dirtyBoxes = _reuseBoxes?.dirty(this, hintIds: hintDirtyIds) ?? const {};
    _recordBoxes?.remember(this);
    if (_recordBoxes case final record?) {
      final previous = _reuseBoxes;
      if (previous != null) {
        for (final e in previous.boxes.entries) {
          if (!_dirtyBoxes.contains(e.key.$1)) {
            record.boxes[e.key] = e.value;
            record.recordBoxEntry(e.key.$1, e.value);
          }
        }
      }
    }
    final hasSticky = _rootHoldsSticky, hasFixed = _rootHoldsFixed;
    final anyFixed =
        (_rootHolds?.anyFixed ?? false) ||
        _elements.any(
          (e) =>
              e['position'] == 'fixed' || (_origin[e.id] ?? e).states.values.any((m) => m.style['position'] == 'fixed'),
        );
    final plainRoot = _plainRoot;
    final X rootScroll;
    if (frame) {
      final frameBox = _box(root, const Ctx(Parent.root, tightW: true, tightH: true, boundedH: false), frame: true);
      if (!options.referenceOnly && !hasSticky && !hasFixed && _clips(root)) {
        rootScroll = frameBox;
      } else {
        _usesCssBox = true;
        rootScroll = Call('ScrollBox', named: {'vertical': const Lit('true'), 'child': frameBox});
      }
    } else if (plainRoot && !hasSticky) {
      final rw = _bb(root, 'width', horizontal: true);
      final fixedW = rw != null && rw.isPx;
      _liftedRootFixed = [];
      X body = _box(root, Ctx(Parent.column, tightW: !fixedW));
      final lifted = _liftedRootFixed!;
      _liftedRootFixed = null;
      final under = [
            for (final l in lifted)
              if (l.under) l.box,
          ],
          over = [
            for (final l in lifted)
              if (!l.under) l.box,
          ];
      if (fixedW) {
        body = Call(
          'OverflowBox',
          named: {
            'alignment': const Lit('Alignment.topLeft'),
            'minWidth': const Lit('0'),
            'maxWidth': const Lit('double.infinity'),
            'fit': const Lit('.deferToChild'),
            'child': body,
          },
        );
      }
      final scroller = Call('SingleChildScrollView', named: {'child': body});
      // Keep `scroller` non-positioned so the root `Stack` always has a sized
      // child even when mounted inside an unbounded vertical `SingleChildScrollView`.
      rootScroll = (lifted.isEmpty && !anyFixed)
          ? scroller
          : Call(
              'Stack',
              named: {
                'clipBehavior': const Lit('Clip.none'),
                'fit': const Lit('StackFit.passthrough'),
                'children': ListX([...under, scroller, ...over]),
              },
            );
    } else if (plainRoot) {
      final rw = _bb(root, 'width', horizontal: true);
      final fixedW = rw != null && rw.isPx;
      _usesCssBox = true;
      _liftedRootFixed = [];
      final body = _box(root, Ctx(Parent.column, tightW: !fixedW));
      final lifted = _liftedRootFixed!;
      _liftedRootFixed = null;
      final under = [
            for (final l in lifted)
              if (l.under) l.box,
          ],
          over = [
            for (final l in lifted)
              if (!l.under) l.box,
          ];
      final scroller = Call(
        'ScrollBox',
        named: {
          'vertical': const Lit('true'),
          'child': Call(
            'OverflowBox',
            named: {
              'alignment': const Lit('Alignment.topLeft'),
              if (fixedW) 'minWidth': const Lit('0'),
              if (fixedW) 'maxWidth': const Lit('double.infinity'),
              'minHeight': const Lit('0'),
              'maxHeight': const Lit('double.infinity'),
              'fit': const Lit('.deferToChild'),
              'child': body,
            },
          ),
        },
      );
      rootScroll = (lifted.isEmpty && !anyFixed)
          ? scroller
          : Call(
              'Stack',
              named: {
                'clipBehavior': const Lit('Clip.none'),
                'fit': const Lit('StackFit.passthrough'),
                'children': ListX([...under, scroller, ...over]),
              },
            );
    } else {
      _usesCssBox = true;
      rootScroll = Call(
        'ScrollBox',
        named: {
          'vertical': const Lit('true'),
          'child': _cssBox(
            Call(
              'FlexLine',
              named: {
                'direction': const Lit('Axis.vertical'),
                'children': ListX([
                  switch (_cell(root, row: false)) {
                    final Call c => _cssBox(c, 'the page board'),
                    final x => x,
                  },
                ]),
              },
            ),
            'the page board',
          ),
        },
      );
    }
    _tree = _canvas(rootScroll);
    _recordBoxes?.rootTree = _tree;
  }

  static final _chUnitRx = RegExp(r'\dch\b');

  static final _skelNumRx = RegExp(r'\d+(\.\d+)?');

  bool _isFrameRoot = false;

  /// The `position: fixed` boxes placed beside the document's scroller, not
  /// in it, and whether each paints under the document ([_paintsUnderRoot]).
  List<({bool under, X box})>? _liftedRootFixed;

  /// What the window's scroller holds in any band of widths: a sticky box or
  /// a fixed one in view, or a fixed one at all. The bands share one scroller,
  /// so a rail that is `position: sticky` over 1024px alone does not leave the
  /// narrower bands under a scroller of another kind, with the page in it
  /// written twice.
  ({bool sticky, bool fixed, bool anyFixed})? _rootHolds;

  /// [_rootHolds] over [pages], one per band, and what [_rootHolds] has.
  ({bool sticky, bool fixed, bool anyFixed}) _holdsOver(Iterable<Page> pages) {
    var sticky = _rootHolds?.sticky ?? false;
    var fixed = _rootHolds?.fixed ?? false;
    var anyFixed = _rootHolds?.anyFixed ?? false;
    bool shown(Node n) {
      for (Node? p = n; p != null; p = p.parent) {
        if (p['display'] == 'none') return false;
      }
      return true;
    }

    for (final p in pages) {
      for (final e in p.elements) {
        if (e['position'] == 'fixed') {
          anyFixed = true;
          fixed = fixed || shown(e);
        } else if (!sticky && _sticks(e)) {
          sticky = shown(e);
        }
      }
    }
    return (sticky: sticky, fixed: fixed, anyFixed: anyFixed);
  }

  bool get _rootHoldsSticky => (_rootHolds?.sticky ?? false) || _elements.any((e) => _sticks(e) && !_hidden(e));

  bool get _rootHoldsFixed =>
      (_rootHolds?.fixed ?? false) || _elements.any((e) => e['position'] == 'fixed' && !_hidden(e));

  /// Whether the document is laid out as tall as its content under the
  /// window's scroller, not on a board of the window's own height.
  bool get _plainRoot {
    if (options.referenceOnly || _isFrameRoot) return false;
    return _plainDocRoot(page.root, allowFixed: true);
  }

  /// Whether document [root] (`<html>`) is an unconstrained auto-height block
  /// document root with no percentage-height direct child, allowing standard
  /// `SingleChildScrollView` / `OverflowBox` + `Column` lowering.
  bool _plainDocRoot(Node root, {bool allowFixed = false}) {
    if (_display(root) != 'block' && !_columnFlex(root)) return false;
    final w = _bb(root, 'width', horizontal: true), h = _bb(root, 'height', horizontal: false);
    if (w != null && !w.isAuto && !w.isPx) return false;
    if (h != null && !h.isAuto && !h.isPx) return false;
    final minH = parseLen(root['min-height']);
    if (minH != null && !minH.isAuto && !minH.isZero) return false;
    if ((root['max-height'] ?? 'none') != 'none') return false;
    if (!_marginEdges(root).isZero) return false;
    final hasFixedH = h != null && h.isPx;
    final rootAbs = _absAt[root] ?? const <Node>[];
    // What only a screen reader meets stays where it stands in the flow.
    bool unseen(Node a) =>
        _srOnly(a) && const ['left', 'top', 'right', 'bottom'].every((s) => (a[s] ?? 'auto') == 'auto');
    final hasNonFixedRootAbs = rootAbs.any((a) => a['position'] != 'fixed' && !unseen(a));
    if (hasNonFixedRootAbs && !hasFixedH) return false;
    if (rootAbs.any((a) => a['position'] == 'fixed') && !allowFixed) return false;
    if (_floatsIn(root) || _scrolls(root)) return false;
    // A flex-column document root with auto height whose items use viewport
    // height (justify, flex-grow, or auto vertical margins) relies on
    // ScrollBox's viewport-sized page board rather than SingleChildScrollView's
    // unbounded height. A fixed-height root provides its own tight height.
    if (_columnFlex(root) && !hasFixedH) {
      final j = root['justify-content'];
      if (j != null && !const {'normal', 'flex-start', 'start'}.contains(j)) return false;
      for (final k in root.elementKids) {
        if (_display(k) == 'none') continue;
        if ((_num(k['flex-grow']) ?? 0) > 0) return false;
        if (k['margin-top'] == 'auto' || k['margin-bottom'] == 'auto') return false;
      }
    }
    // Never choose a root scroller type that another state would swap out when
    // revealing a positioned descendant at root level (or `position: fixed`).
    if (options.states) {
      bool atRootCb(Node e) {
        var cb = e.parent;
        while (cb != null && cb != root && !_isPositioned(cb)) {
          cb = cb.parent;
        }
        return cb == null || cb == root;
      }

      final hasRootOrFixedState = _elements.any((e) {
        if (e == root || _isSrHiddenInput(e)) return false;
        if (e.tag == 'dialog' && e.backdrop != null) return true;
        if (e['position'] == 'fixed') return !allowFixed;
        if (_isAbs(e) && atRootCb(e)) return !hasFixedH && !unseen(e);
        return e.states.values.any((d) {
          final p = d.style['position'];
          return (p == 'fixed' && !allowFixed) || (p == 'absolute' && atRootCb(e) && !hasFixedH);
        });
      });
      if (hasRootOrFixedState) return false;
    }
    for (final k in root.elementKids) {
      if (_display(k) == 'none') continue;
      for (final p in const ['height', 'min-height', 'max-height']) {
        final l = parseLen(k[p]);
        if (l != null && l.share != null) return false;
      }
      if ((_absAt[k] ?? const []).any((a) => (a['bottom'] ?? 'auto') != 'auto')) return false;
    }
    return true;
  }

  /// The page's text style, which every text is stated over
  /// ([_Inline._pickTextBase]); null where the page has no text.
  Call? _textBase;

  Call? _textBaseDark;

  Map<String, String>? _textBaseRaw;

  String _textBaseKey = '';

  Map<String, ({bool color, bool family})>? _cascadePlan;

  /// The canvas (css-backgrounds-3 2.11.2): the root's background, or the
  /// body's where the root has none, fills the window round and below the
  /// page, as the browser paints it ([paintCanvas], lib/src/paint/).
  X _canvas(X tree) => paintCanvas(tree);

  /// The page's Dart file. Call after [lower] and after [Tokens.frozen].
  String render() {
    tokens.used.clear();
    stylesSource = null;
    final split = options.splitStyles && tokens.frozen;
    screenVars
      ..emitInStyles = split
      ..resetUsed();
    return _renderBody(split);
  }

  RenderContext get _renderContext => RenderContext(screenVars: screenVars);

  // Instance state shared across Emitter part extensions.
  late final Set<String> _labelForIds =
      _labelForIdsGiven ??
      _bandCaches?.labelForIds ??
      {
        for (final e in _elements)
          if (e.tag == 'label' && e.attrs['for'] != null) e.attrs['for']!.trim(),
      };

  /// Padding, which a calc() cannot take under 0 (css-values-4 10.12).
  /// A side that reads the viewport through `clamp()` and the like is also
  /// Dart for where the widget is built.
  final Set<Node> _hoistedHorizPadNodes = Set.identity();

  final Set<Node> _hoistedTableCellHeight = Set.identity();

  final _collapsedOf = <Node, (Edges, Map<String, (Node, String)>)?>{};

  final _rowsOf = <Node, List<Node>>{};

  /// The ids of the cells of the page's collapsed-border tables ([_border]).
  final _collapsedCells = <String>{};

  /// Rendered `<legend>` hoisted out of a flex/grid `<fieldset>` (HTML §15.5.8).
  Node? _hoistedLegend;

  /// Element `id`s targeted by in-page `#fragment` links on this page.
  late final Set<String> _fragmentTargets =
      _bandCaches?.fragmentTargets ??
      {
        for (final e in _elements)
          if (e.tag == 'a')
            if (e.attrs['href'] case final h? when h.startsWith('#') && h.length > 1) h.substring(1),
      };

  final Map<Node, Map<Node, int>> _formFieldOrders = {};

  late final Map<Node, int> _order = _orderGiven ?? {for (final (i, e) in _elements.indexed) e: i};

  /// A table (CSS 2.1 17, css-tables-3) as css_box's [TableBox]: each row
  /// and row group a band over its tracks, each cell a slot that fills its
  /// row, the columns sized from every cell in them. The header group comes
  /// first and the footer group last, wherever they stand (17.2); a
  /// `border-collapse: collapse` table has no spacing between its cells
  /// (CSS 2.1 §17.6.2) and must lay out as a table rather than stacked blocks.
  final Set<Node> _plainTables = {};

  final Set<Node> _plainSpillTables = {};

  final Set<Node> _plainExpandedNodes = {};

  final Set<Node> _boundedFlexSlotNodes = {};

  /// Those of [_boundedFlexSlotNodes] in a row as wide as its content.
  final Set<Node> _contentFlexSlotNodes = {};

  final Set<Node> _plainRowNodes = {};

  /// Grids lowered to stock `Row`s and `Column`s, which give their cells their
  /// widths without asking for the cells' own.
  final Set<Node> _plainGridNodes = {};

  final Set<Node> _fitRigidSlotNodes = {};

  /// Items a stock `Row` lays out in unbounded width: neither `Flexible` nor
  /// `Expanded`, so as wide as their content.
  final Set<Node> _naturalSlotNodes = {};

  /// Items a stock `Row` may hand less than their content asks for
  /// ([_Flex._slack]), and the room left for each where it is known, by what
  /// the others ask for in any font and in their own.
  final Set<Node> _slackSlotNodes = {};

  /// Whether text is reckoned close to its width in its own font, with no
  /// margin to spare ([_Flex._widestItem]).
  bool _closeText = false;

  /// What widths are reckoned under for now ([_RowFit._larger]).
  final _probe = _LayoutProbe();

  final Map<Node, ({double any, double own})> _slotRooms = {};

  /// The element whose widget is being lowered: what a shared value made
  /// now is named for ([_useOf]).
  Node? _useNode;

  /// The property a colour made now is the value of, for its name.
  String _colorProp = 'color';

  /// The natural sizes of the image files the page names, read once.
  final Map<String, (double, double)?> _rasterFiles;

  final Map<String, String?> _svgFiles;

  final Map<String, String?> _pictureFiles;

  /// The page's raster data URLs, base64 to the name it goes by in the file.
  final Map<String, String> _images = {};

  /// The images the page draws from svg files: their markup, read once.
  /// (Shared across band/variant emitters via `_svgFiles` above.)

  /// An img's natural size and ratio, where its file says them.
  final Map<Node, (double?, double?, double?)> _natural = {};

  /// The trees merged with the base besides the widths' bands (FORMAT v2):
  /// the page with each state key on, then at each frame of each animation.
  _Variants? _variants;

  /// The element whose subtree a merge is in: the one whose transition a
  /// state's value runs on.
  String _mergeOwner = '';

  /// Whether the page has states or motion: it is in a CssStates scope, from
  /// `css_states.dart`.
  bool _usesStates = false;

  /// Whether the page has a tab bar: tokens.dart holds the slot the app's
  /// bar goes in.
  bool usesTabBar = false;

  /// Whether the page's code holds a placeholder's slot (placeholders.dart);
  /// known once [render] ran.
  bool usesPlaceholders = false;

  /// Whether the page's code reads the dark scheme (`context.isDark`,
  /// tokens.dart); known once [render] ran.
  bool usesDark = false;

  /// A scheme can come from tokens or conditional CSS even if this screen
  /// does not read the dark extension directly.
  bool get hasDarkScheme =>
      usesDark || page.darkTokens.isNotEmpty || page.stateIndex.keys.any((k) => k.startsWith('scheme:dark'));

  /// Package-wide dark-scheme flag set by `emitPagesDetailed` so form overlays
  /// and request scopes honor dark styles declared on sibling screens too.
  bool? packageHasDarkScheme;

  bool get effectiveHasDarkScheme => packageHasDarkScheme ?? hasDarkScheme;

  /// Whether the page's code uses `context.w` / `context.h` (tokens.dart).
  bool usesViewport = false;

  /// Whether the page's code uses `double.bp(...)` (tokens.dart).
  bool usesBp = false;

  bool _statesNeeded = false;

  /// Whether the page's file needs `css_states.dart` beside it.
  /// Whether the page's code needs css_states.dart; known once [render] ran.
  bool get usesStates => _statesNeeded;

  /// Per element, per state key: the Timing code going to the state and
  /// coming back from it.
  final Map<String, Map<String, Map<int, (String?, String?)>>> _motion = {};

  /// The CssAnimation code of each animation key.
  final Map<String, String> _anims = {};

  /// Structured specs for each CSS `@keyframes` animation (used by [_PureStates]).
  final Map<String, _AnimSpec> _animSpecs = {};

  /// Deferred `@keyframes` widget definitions rendered inside [_renderBody].
  final List<_AnimWidgetDef> _animWidgetDefs = [];

  /// Top-level helper classes/constants emitted by [_PureStates].
  final List<String> _pureStateDecls = [];

  String? _screenControllerClass;

  String? _screenScopeClass;

  bool _screenUsesScope = false;

  bool _usesTargetFragment = false;

  bool _usesServicesImport = false;

  bool _usesTapRegionSurface = false;

  final List<String> _screenStateFields = [];

  final List<String> _screenStateDisposes = [];

  /// Owner id → the states its pointer, its focus or a tap on it hold.
  late final Map<String, Set<String>> _owned = _bandCaches?.owners ?? _readOwners();

  /// The page with each state key on and at each animation frame, merged
  /// into the tree: a value one of them changes is an `sv` (or `kv`)
  /// where it is, an element one of them shows or hides an `if`.
  final _clock = Stopwatch();

  late final Map<String, Node> _byId = _byIdBase != null
      ? {..._byIdBase, ...?_byIdPatch}
      : {
          for (final e in _elements)
            if (e.id != null) e.id!: e,
        };

  /// How many times the page's transitions use each timing.
  Map<String, int>? _timingCounts;

  /// The elements [_countCopies] found drawn by more than one widget.
  final List<String> copiedIds = [];

  /// The timings the motion table names, by their code.
  final Map<String, String> _timingNames = {};

  /// The names state keys give their owners in shipped code: each
  /// element's first class, else its `layer-name`, else its tag, made
  /// unique down the page (`buyButton`, `div3`). A `--keys` build keys
  /// on element ids, which the guard holds states on by.
  late final Map<String, String> _ownerNames =
      _bandCaches?.ownerNames ??
      () {
        final out = <String, String>{}, taken = <String>{};
        for (final e in _elements) {
          final id = e.id;
          if (id == null) continue;
          final base = _nameOf(e) ?? _textName(e) ?? _words(e.tag) ?? 'element';
          var name = base;
          for (var i = 2; !taken.add(name); i++) {
            name = '$base$i';
          }
          out[id] = name;
        }
        return out;
      }();

  /// Interactive state groups registered on `CssStates.groups` (key -> list of
  /// remapped CSS state keys or pipe-separated synchronized keys).
  final Map<String, List<String>> _stateGroups = {};

  /// Per DOM element id, the HTML5 + WAI-ARIA 1.2 state toggles triggered by
  /// activating it (`openers`/`closers`, checkboxes, radios, labels, and
  /// `aria-current`/`aria-selected`/`aria-pressed`/`aria-expanded` controls).
  late final Map<String, List<({String key, String? group, String action, bool emitOnChanged})>> _toggles =
      _bandCaches?.toggles ?? _buildToggles();

  List<int> _bandStarts = const [0];

  int _baseBand = 0;

  String? _revealStripKey;

  /// While a merge of the bands or the variants runs, each expression's
  /// structural id: two have one id where [_same] holds, so [_same] is one
  /// comparison and not a walk of both. A merge compares every variant
  /// with the base at each level down to what differs; walked, that is the
  /// variants times the page times its depth (learnly-course: 20 min).
  Expando<int>? _sameIds;

  final Map<String, int> _sameKeys = {};

  final List<Ref> _refs = [];

  final Map<Ref, Node> _refNode = Map.identity();

  final List<_Def> _defs = [];

  final Map<Node, String?> _names = {};

  /// The widgets the elements of each CSS class (tag and class attribute)
  /// are, for `--stats`: one each where the class is the unit of reuse.
  final Map<String, Set<String>> widgetsOfClass = {};

  /// The owners of states a shape [_shapeOf] read names, in its order.
  final Map<(X, String), List<String>> _ownerOrder = {};

  /// While [_walk] reads a use: the owners of states it names, in the order
  /// it names them. Two uses that differ in which element owns a state they
  /// read are one widget, the owner a parameter.
  Map<String, int>? _slots;

  /// While [_walk] reads a branch of a [Sel] that is another use's: its
  /// owners of states by this use's names ([Sel.renames]).
  Map<String, String>? _renames;

  /// Holders passed to `context.stateOf(holder, ...)` during lowering (including
  /// `_holderOf` `_mergeOwner` fallbacks such as ancestor-scaled descendants).
  final Set<String> _stateHolders = {};

  /// The elements states name, by their names in state keys: the owners of
  /// states and the elements whose values and transitions they change.
  late final Set<String> _ownerSet = {
    for (final id in _owned.keys) _so(id),
    for (final ids in page.stateIndex.values)
      for (final id in ids) _so(id),
  };

  /// State-owner names of elements with auto light-dismiss `popover`
  /// (`popover=""`, `popover="auto"`, `popover="hint"`, i.e. anything other than
  /// `popover="manual"`).
  late final Set<String> _autoPopoverOwners = {
    for (final e in _elements)
      if (e.id != null && e.attrs.containsKey('popover'))
        if ((e.attrs['popover'] ?? '').trim().toLowerCase() != 'manual') _so(e.id!),
  };

  /// State-owner names of `<dialog>` elements that close on Escape key
  /// (`closedby` absent, `"closerequest"`, or `"any"`, i.e. anything other than `"none"`).
  late final Set<String> _escapeDialogOwners = {
    for (final e in _elements)
      if (e.id != null && e.tag == 'dialog')
        if ((e.attrs['closedby'] ?? '').trim().toLowerCase() != 'none') _so(e.id!),
  };

  /// The shape of [x] into [sig], and its leaves that may differ between
  /// uses of one widget into [leaves]: text, element ids, pictures, svg
  /// markup and colours.
  /// Whether [_walk] is in what the dark scheme gives.
  bool _darkSide = false;

  /// The elements [_walk] is in, the nearest last.
  final List<Node> _walkIn = [];

  final Map<Node, String?> _leafWords = Map.identity();

  /// Inlines trivial single-use, zero-parameter, stateless private widget
  /// wrappers (<= 3 widget calls, no responsive/state branching) so tiny
  /// 1-line indirections like `HtmlAnchorTarget(child: _ProjectLink())` don't
  /// emit dedicated 8-line classes.
  bool _usesInteractHelper = false;

  bool _usesFocusWithinHelper = false;

  bool _usesFocusStateHelper = false;

  /// The boxes as deep at least as what they scroll in (`min-height: 100%`).
  /// The scroller ([_scroller]) sees to it, which alone can name that depth: the
  /// box may also stand in a state or a band where it is another.
  final Set<Node> _portFillers = Set.identity();

  final Map<Node, (_MarginGroup, _MarginGroup)> _outerMargins = {};

  // Static forwarders preserved for existing part files.
  static X _wrapInsideSticky(X x, X Function(X inner) wrap) => _BoxDispatch._wrapInsideSticky(x, wrap);
  static String? _words(String? s) => _BoxDispatch._words(s);
  static (bool, double?)? _aspectRatio(String? v) => _BoxDispatch._aspectRatio(v);
  static List<String> _statesOf(String s) => _VariantLowering._statesOf(s);
  static String _expandShortKey(String owner, String key) => _VariantLowering._expandShortKey(owner, key);
  static String _motionKey(String element, String key) => _VariantLowering._motionKey(element, key);
  static double? _staticNum(X? x) => _Peephole._staticNum(x);
  static String _andBool(String a, String b) => _BandMerge._andBool(a, b);
  static const _neutralWrappers = _BandMerge._neutralWrappers;
  static bool _containsCallNamed(X root, String name) => _BandMerge._containsCallNamed(root, name);
  static const _maxDepth = _WidgetExtract._maxDepth;
  static int _widgets(X x) => _WidgetExtract._widgets(x);
  static List<String>? _insetSides(Call c) => _WidgetExtract._insetSides(c);
  static String _cap(String w) => _WidgetExtract._cap(w);
  static String _textOf(Node n) => _WidgetExtract._textOf(n);
  static Iterable<X> _kids(X x) => _WidgetExtract._kids(x);
  static RegExp get _colorLit => _WidgetExtract._colorLit;
  static String? _kindOf(String ctx) => _WidgetExtract._kindOf(ctx);
  static const _reservedParams = _WidgetExtract._reservedParams;
  static const _numericLeafRoleMap = _WidgetExtract._numericLeafRoleMap;
  static const _insetLeafCtx = _WidgetExtract._insetLeafCtx;
  static String _alphaSuffix(int index) => _ScreenRender._alphaSuffix(index);

  /// Runs [_inlineTrivialSingleUseDefs] and [_pruneDegenerateSelsAndDeadLocalStates]
  /// on a synthetic `(root, defs)` setup and returns the rendered declarations.
  ({String root, Map<String, String> defs}) inlineAndPruneDefsForTest({
    required X root,
    required List<
      ({
        String name,
        List<(String, String)> params,
        Map<String, List<(String, String, String)>> recordFields,
        X body,
        Map<X, X> subst,
      })
    >
    defs,
  }) => _inlineAndPruneDefsForTestImpl(root: root, defs: defs);

  /// Runs [_keyDynamicStatefulBoundaries] on an arbitrary synthetic widget AST.
  X keyDynamicStatefulBoundariesForTest(
    X root, {
    Set<String> knownStableVars = const {},
    Set<String> knownWidthVars = const {},
    Set<String> knownFiniteWidthVars = const {},
    bool onlyUpgradeExistingSk = false,
  }) => _keyDynamicStatefulBoundariesForTestImpl(
    root,
    knownStableVars: knownStableVars,
    knownWidthVars: knownWidthVars,
    knownFiniteWidthVars: knownFiniteWidthVars,
    onlyUpgradeExistingSk: onlyUpgradeExistingSk,
  );

  /// Runs [_lowerLocalStatefulWidgets] on an arbitrary synthetic widget AST.
  X lowerLocalStatesForTest(X root) => _lowerLocalStatesForTestImpl(root);

  /// Exercises `_mergeAll` / `_mergeList` directly on synthetic `flexOrder` lists.
  ListX mergeFlexOrderListsForTest(List<ListX> lists, {bool state = true}) =>
      _mergeFlexOrderListsForTestImpl(lists, state: state);

  /// Runs [_hoist] on the trees of a page at rest and in one state.
  List<X> hoistForTest(X rest, X state) => _hoistForTestImpl(rest, state);

  /// Whether [key] is a pure viewport/color-scheme media predicate key
  /// (e.g. `media:o=landscape&h>=760` or `scheme:dark media:h<=680`) with no
  /// interactive element owner states.
  static bool isPureMediaStateKey(String key) => media_pred.isPureMediaStateKey(key);

  /// Lowers a single `media:<pred>` token into a Dart boolean expression using
  /// `MediaQuery.sizeOf(context)` (hoisted automatically by [readSizeOnce]).
  static String? mediaPredToDart(String mediaPart) => media_pred.mediaPredToDart(mediaPart);

  /// Lowers a pure media state key (`media:...`, `media:A media:B`, or
  /// `scheme:dark media:...`) into a simplified Dart boolean expression.
  static String? pureMediaStateKeyToDart(String key) => media_pred.pureMediaStateKeyToDart(key);

  /// Whether state key [a] logically implies pure media/scheme state key [b]
  /// across all viewport widths and heights.
  static bool mediaStateKeyImplies(String a, String b) => media_pred.mediaStateKeyImplies(a, b);
}

/// Extraction and lowering maintain a registry of uses by Ref identity. When
/// a pass commits an updated use, all holders must see its new active edge.
X _updateUse(X before, X mapped) {
  if (before is! Ref || mapped is! Ref || identical(before, mapped)) return mapped;
  return before
    ..body = mapped.body
    ..call = mapped.call;
}

/// A private widget: its name, its parameters (name, type), the subtree
/// its first use was and which of that subtree's leaves are parameters.
class _Def {
  _Def(
    this.name,
    List<(String, String)> params,
    this._body,
    this.subst,
    this.silent, {
    this.doc,
    this.sources = const [],
    this.roles = const {},
    Map<String, List<(String, String, String)>> recordFields = const {},
    Map<String, String> owners = const {},
  }) : params = List<(String, String)>.of(params),
       recordFields = Map<String, List<(String, String, String)>>.of(recordFields),
       owners = Map<String, String>.of(owners);
  final String name;

  final List<Node> sources;
  final Map<String, String> roles;
  final Map<String, List<(String, String, String)>> recordFields;

  /// The owners of states its uses differ in, and their parameters.
  final Map<String, String> owners;

  /// The layer-name its uses share, its doc comment.
  final String? doc;
  final List<(String, String)> params;
  X _body;
  X get body => _body;

  // Context-sensitive passes (lexical scopes, width ranges, staged state
  // lowering) also have to keep the bindings when committing their result.
  // A copied key must be explicitly remapped before the body can be installed.
  set body(X next) => installBody(next);

  // A lowering may consume specific slots, e.g. the onChanged callback of
  // a StateToggle. Retire only consumed slots absent from the result. Check
  // all bindings before changing either the body or the substitution map.
  void installBody(X next, {Set<X> consumed = const {}}) {
    if (identical(next, _body) && consumed.isEmpty) return;
    if (subst.isNotEmpty) {
      final missing = unreachableKeys(next, subst.keys);
      if (!consumed.containsAll(missing)) {
        final params = missing.difference(consumed).map((key) => subst[key]!.render()).join(', ');
        throw StateError('Rewriting $name lost the substitution for $params');
      }
      missing.forEach(subst.remove);
    }
    _body = next;
  }

  final Map<X, X> subst;
  final Set<X> silent;
  final List<_LocalStateSlot> localStates = [];
  final List<_LocalGroupSlot> localGroups = [];
  final List<_LocalDisclosureSlot> localDisclosures = [];
  bool acceptKey = false;
  bool get isStateful => localStates.isNotEmpty || localGroups.isNotEmpty || localDisclosures.isNotEmpty;
}

/// The trees merged with the base (FORMAT v2): what each one is.
class _Variants {
  _Variants(this.groups);

  /// The group of each tree after the base, in order.
  final List<_Group> groups;
}

/// A state key's tree, or one keyframe of a property an animation key runs.
class _Group {
  _Group(this.key, {required this.anim, this.track = '', this.offset = 0, this.easing})
    : atoms = _atomsOf(key),
      isDark = key == 'scheme:dark' || key.startsWith('scheme:dark ') || key.contains(' scheme:dark'),
      isPureMedia = Emitter.isPureMediaStateKey(key) {
    nonDarkAtoms = isDark
        ? {
            for (final a in atoms)
              if (a != 'scheme:dark') a,
          }
        : atoms;
  }
  final String key;
  final bool anim;
  final String track;
  final double offset;
  final String? easing;
  final Set<String> atoms;
  final bool isDark;
  final bool isPureMedia;
  late final Set<String> nonDarkAtoms;

  static Set<String> _atomsOf(String key) {
    final out = <String>{};
    for (final part in key.split(' ')) {
      if (part.startsWith('scheme:') || part.startsWith('media:')) {
        out.add(part);
        continue;
      }
      final at = part.indexOf(':');
      if (at <= 0) {
        out.add(part);
        continue;
      }
      final owner = part.substring(0, at);
      for (final s in Emitter._statesOf(part.substring(at + 1))) {
        out.add('$owner:$s');
      }
    }
    return out;
  }
}

/// The keyframes that set one property: offset, the declaration (none for
/// the element's own value) and the easing to the next.
class _Track {
  _Track(this.property, this.frames);
  final String property;
  final List<(double, Map<String, String>, String?)> frames;
}

/// A leaf of a subtree that may differ between uses of one widget.
class _Leaf {
  _Leaf(this.x, this.key, this.type, this.role, {this.owner, this.at = const [], this.kind, this.label});
  final X x;
  final String key, type, role;

  /// What it paints where that is not all a colour says (`border`).
  final String? kind;

  /// Invariant label of an enclosing `<a>` or `<button>` (for naming `href` params).
  final String? label;

  /// Words for the elements it is in, the nearest first ([Emitter._leafAt]).
  final List<String> at;

  /// The owner of states this leaf is ([Emitter._ownedSig]): the strings
  /// that name it are the parameter.
  final String? owner;
}
