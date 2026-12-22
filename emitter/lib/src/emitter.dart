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
import 'css/named.dart';
import 'defaults.dart';
import 'fonts.dart';
import 'layout_paths.dart';
import 'names.dart';
import 'manifest.dart';
import 'target_capabilities.dart';
import 'pipeline/checked_engine.dart';
import 'raster.dart';
import 'page.dart';
import 'sdk_names.dart' show flutterSdkPublicNames;

part 'layout/grid.dart';
part 'layout/margins.dart';
part 'layout/flow.dart';
part 'text/text.dart';
part 'text/inline.dart';
part 'layout/css_box_use.dart';
part 'layout/flex.dart';
part 'layout/positioned.dart';
part 'box/sizing.dart';
part 'box/cache.dart';
part 'paint/background.dart';
part 'paint/box.dart';
part 'paint/filter.dart';
part 'paint/image.dart';
part 'shape/anti_unify.dart';
part 'shape/repeats.dart';
part 'stateful.dart';
part 'pure_states.dart';
part 'styles.dart';
part 'manifest_collect.dart';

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
    this.webLinks = true,
    this.foldRepeats = false,
    this.familyPerPage = false,
    this.keyedFamilies = const {},
    this.layout = PackageLayout.flat,
    this.package,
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
    webLinks: webLinks,
    foldRepeats: foldRepeats,
    familyPerPage: familyPerPage,
    keyedFamilies: families,
    layout: layout,
    package: package,
  );

  /// Output directory structure under `lib/src/` (`flat` by default; `modular`
  /// groups theme, shared components, runtime helpers, and screens).
  final PackageLayout layout;

  /// Additional host type and top-level declaration names to keep free.
  final Set<String> reservedNames;

  /// Opt into sharing interactive subtrees where the host can wire them.
  final bool factorInteractiveComponents;

  /// The package the output is (`h2f convert`): the fonts it bundles are
  /// named in it (`TextStyle.package`), its pictures are its assets.
  final String? package;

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

  /// Emit HTML web-link/request runtime (`HtmlRequestScope`, `HtmlLink`,
  /// `HtmlAnchorTarget`, `html_request.dart`). When `false` (app-scaffold mode),
  /// links lower to lightweight `RouteScope.go` callbacks (`onNavigate`) and
  /// form controls use standalone `form_controls.dart` only when needed.
  final bool webLinks;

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
  const Ctx(this.parent, {this.tightW = false, this.tightH = false, this.fillW = false, this.boundedH = true});
  final Parent parent;
  final bool tightW, tightH;

  /// Whether the box fills the width it is let have, its own `auto` width
  /// under a `Center` that loosens the column's.
  final bool fillW;

  /// Whether a tight/stretch vertical constraint from above is guaranteed to
  /// remain finitely bounded by the host (`false` at a `fillFrame` root, which
  /// an app shell may mount inside an unbounded vertical `SingleChildScrollView`).
  final bool boundedH;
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
       stylesFileName = stylesFileName ?? (fileName ?? fileNameOf(page.id)).replaceFirst(RegExp(r'\.dart$'), '_styles.dart'),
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
  _StyleSheet? _emittedStyles;
  final _declarationModules = <String, String>{};
  final _screenHelpers = <String>{};
  bool _importsCssBox = false, _importsMaterial = false, _hasControls = false;
  void _dynamicLeaf(X x, String role) {
    if (x is! Lit || x.stringValue == null) return;
    final uses = _assetOrigins[x];
    if (role == 'icon') uses?.dynamicIcons.add(x.stringValue!);
    if (role == 'picture') uses?.dynamicPictures.add(x.stringValue!);
  }

  final List<_DataDecl> _dataDecls = [];
  final List<(String name, RecordX value)> _toneDecls = [];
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
    for (final d in _defs) ...[
      d.name,
      if (d.isStateful && !identical(d, excludeStateOf)) '${d.name}State',
    ],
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

  /// Lowers the page; tokens are counted here and named once all the pages
  /// sharing them are lowered.
  void lower() {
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
          stderr.writeln(
            'WHOLE_TREE_MISMATCH [$stage] ${page.id} (keys=${options.keys}) badDefs=$badDefs',
          );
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
    final hasSticky = _elements.any((e) => e['position'] == 'sticky' && !_hidden(e));
    final hasFixed = _elements.any((e) => e['position'] == 'fixed' && !_hidden(e));
    final anyFixed = _elements.any(
      (e) => e['position'] == 'fixed' || (_origin[e.id] ?? e).states.values.any((m) => m.style['position'] == 'fixed'),
    );
    final plainRoot = !options.referenceOnly && !frame && _plainDocRoot(root, allowFixed: !hasSticky);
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
                'children': ListX([
                  scroller,
                  ...lifted,
                ]),
              },
            );
    } else if (plainRoot && !hasFixed) {
      _usesCssBox = true;
      rootScroll = Call(
        'ScrollBox',
        named: {
          'vertical': const Lit('true'),
          'child': Call(
            'OverflowBox',
            named: {
              'alignment': const Lit('Alignment.topLeft'),
              'minHeight': const Lit('0'),
              'maxHeight': const Lit('double.infinity'),
              'fit': const Lit('.deferToChild'),
              'child': _box(root, const Ctx(Parent.column, tightW: true)),
            },
          ),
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
  List<X>? _liftedRootFixed;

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
    final prevActiveVars = ScreenVars.active;
    final prevInStyles = ScreenVars.inStylesFile;
    screenVars
      ..emitInStyles = split
      ..resetUsed();
    ScreenVars.active = screenVars;
    ScreenVars.inStylesFile = false;
    try {
      return _renderBody(split);
    } finally {
      ScreenVars.active = prevActiveVars;
      ScreenVars.inStylesFile = prevInStyles;
    }
  }

  String _renderBody(bool split) {
    _StyleSheet? sheet;
    if (split) {
      sheet = _StyleSheet(this, sharedStyles: sharedStyles)
        ..prepareAssets()
        ..prepareRepeatedPrimitives(_tree!, _defs);
    }
    // Reset cached const-ness across the lowered AST before rendering so
    // late mutations (pure-state lowering, repeat folding, responsive arms)
    // never leave stale `_k = false` caches that trigger `prefer_const_*`.
    void clearConstCaches(X? x) {
      switch (x) {
        case Call c:
          c.resetConstCache();
          c.pos.forEach(clearConstCaches);
          c.named.values.forEach(clearConstCaches);
        case ListX l:
          l.resetConstCache();
          l.items.forEach(clearConstCaches);
        case Ref r:
          if (r.call != null) {
            clearConstCaches(r.call);
          } else {
            clearConstCaches(r.body);
          }
        case Named nm:
          clearConstCaches(nm.inner);
        case Fn f:
          clearConstCaches(f.body);
        case Then t:
          clearConstCaches(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            clearConstCaches(v);
          }
        case Cond c:
          clearConstCaches(c.item);
        case ForX f:
          if (f.data != null) clearConstCaches(f.data);
          clearConstCaches(f.body);
        case RecordX r:
          for (final (_, v) in r.fields) {
            clearConstCaches(v);
          }
        case Tok t:
          clearConstCaches(t.value);
        default:
      }
    }

    clearConstCaches(_tree);
    for (final d in _defs) {
      clearConstCaches(d.body);
    }
    for (final ad in _animWidgetDefs) {
      clearConstCaches(ad.builderBody);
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

      scanTaps(_tree);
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
        ..._reservedParams,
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
      _tree!,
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
    final normRootLocals = scopeRead == null
        ? rootLocals
        : [for (final (k, v) in rootLocals) (k, v.replaceAll(scopeRead, '_state'))];
    final normText = scopeRead == null ? text : text.replaceAll(scopeRead, '_state');
    final (sizeLocals, bodyWithSize, hoistedWithSizeRaw) = _readSizeOnceSplit(normRootLocals, normText);
    var body = bodyWithSize;
    var hoistedWithSize = hoistedWithSizeRaw;
    final claimedDefStateClasses = <String>{};
    var defs = [for (final d in _defs) _renderDef(d, sheet: sheet, claimedStateClasses: claimedDefStateClasses)];
    var animDefs = [for (final ad in _animWidgetDefs) _renderAnimWidgetDef(ad, sheet: sheet)];
    var dataDecls = [
      for (final (nm, rec) in _toneDecls) _renderToneDecl(nm, rec, sheet: sheet),
      for (final d in _dataDecls) _renderDataDecl(d, sheet: sheet),
    ];
    const unfocusStmt = 'FocusManager.instance.primaryFocus?.unfocus();';
    final unfocusParts = [body, ...hoistedWithSize, ...defs, ...animDefs, ...dataDecls];
    final unfocusCount = unfocusParts.fold<int>(0, (acc, s) => acc + unfocusStmt.allMatches(s).length);
    final useUnfocusHelper = unfocusCount >= 3 && !unfocusParts.any((s) => s.contains('_unfocus'));
    usesUnfocusHelper = useUnfocusHelper;
    final sc = sharedComponents;
    final shareInteract = sc != null && sc.shareInteract && _usesInteractHelper;
    final shareFocusWithin = sc != null && sc.shareFocusWithin && _usesFocusWithinHelper;
    final shareFocusState = sc != null && sc.shareFocusState && _usesFocusStateHelper;
    final shareKeyframeDriver = sc != null && sc.shareKeyframeDriver && animDefs.isNotEmpty;
    final shareLocalHover = sc != null && sc.shareLocalHover && _usesLocalHoverHelper;
    final shareUnfocus = sc != null && sc.shareUnfocus && useUnfocusHelper;
    String rewriteSharedHelpers(String s) {
      var out = s;
      if (useUnfocusHelper) out = out.replaceAll(unfocusStmt, shareUnfocus ? 'unfocus();' : '_unfocus();');
      if (shareInteract) out = out.replaceAll('_Interact(', 'Interact(');
      if (shareFocusWithin) out = out.replaceAll('_FocusWithin(', 'FocusWithin(');
      if (shareFocusState) out = out.replaceAll('_FocusState(', 'FocusState(');
      if (shareKeyframeDriver) out = out.replaceAll('_KeyframeDriver(', 'KeyframeDriver(');
      if (shareLocalHover) {
        out = out
            .replaceAll('_LocalHoverRegion(', 'HoverRegion(')
            .replaceAll('_LocalHoverRegion.cancel(', 'HoverRegion.cancel(');
      }
      return out;
    }

    var stateDecls = List<String>.of(_pureStateDecls);
    var screenStateFields = List<String>.of(_screenStateFields);
    var screenStateDisposes = List<String>.of(_screenStateDisposes);
    if (useUnfocusHelper || shareInteract || shareFocusWithin || shareFocusState || shareKeyframeDriver || shareLocalHover) {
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
    var promotedComponents = const <String, PromotedComponentRef>{};
    if (sc != null) {
      final nullableStyles = sheet?.nullableFnNames ?? const <String>{};
      if (!sc.frozen) {
        for (final (i, d) in _defs.indexed) {
          if (!options.factorInteractiveComponents && d.sources.any((n) => n.controlTags.isNotEmpty)) continue;
          sc.recordDef(page.id, defs[i], nullableStyleNames: nullableStyles);
        }
        for (final (i, d) in _animWidgetDefs.indexed) {
          if (!options.factorInteractiveComponents && d.sources.any((n) => n.controlTags.isNotEmpty)) continue;
          sc.recordDef(page.id, animDefs[i], nullableStyleNames: nullableStyles);
        }
      } else {
        promotedComponents = sc.promotedFor(page.id);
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
      final dataDeclNames = [
        for (final (nm, _) in _toneDecls) nm,
        for (final d in _dataDecls) d.name,
      ];
      final dataEntries = [for (final (i, d) in dataDecls.indexed) (dataDeclNames[i], d)];
      final reachable = <String>{};
      final queue = <String>[...sizeLocals, ...hoistedWithSize, body, ...stateDecls];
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
      ...dataDecls,
    ].any((s) => s.contains(_skClassName) && dartCodeReferencedIdentifiers(s).contains(_skClassName));
    final hasHelperParts =
        (_usesInteractHelper && !shareInteract) ||
        (_usesFocusWithinHelper && !shareFocusWithin) ||
        (_usesFocusStateHelper && !shareFocusState) ||
        (_usesLocalHoverHelper && !shareLocalHover) ||
        (animDefs.isNotEmpty && !shareKeyframeDriver) ||
        (useUnfocusHelper && !shareUnfocus) ||
        usesSkKey;
    final paths = SrcPaths(options.layout);
    final stem = fileName.replaceFirst(RegExp(r'\.dart$'), '');
    final autoSplitModular = options.layout == PackageLayout.modular && defs.length >= 2 && estLines >= 800;
    final splitIntoDir =
        tokens.frozen &&
        ((options.splitSections &&
                (defs.length >= 2 ||
                    (defs.isNotEmpty &&
                        (animDefs.isNotEmpty || stateDecls.isNotEmpty || dataDecls.isNotEmpty || hasHelperParts)) ||
                    (totalSplitItems >= 2 && estLines >= 120))) ||
            autoSplitModular);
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
    final constRequiredSvgs = sheet == null
        ? const <String>{}
        : _StyleSheet._findConstReferencedIds(
            allParts,
            {
              for (final e in _svgs.entries)
                if (sheet._usedSvgs.contains(e.value)) sheet._svgAliases[e.value]!,
            },
            qualifierPrefix: 'styles.',
          );
    final rawStylesCode = sheet?.renderFile(
      paths: paths,
      fromFile: stylesRelPath,
      constRequiredSvgs: constRequiredSvgs,
    );
    final hasStyles =
        rawStylesCode != null &&
        (_motion.isNotEmpty || _anims.isNotEmpty || screenVars.hasUsed || allParts.any((s) => s.contains('styles.')));
    final stylesCode = hasStyles ? rawStylesCode : null;
    stylesSource = stylesCode;
    _emittedStyles = hasStyles ? sheet : null;
    if (hasStyles && sheet != null) {
      tokens.used.addAll(sheet.usedTokens);
    }
    final combinedParts = [...allParts, if (hasStyles) stylesCode!];
    // The width tests the lowering wrote (`if (width >= sm)`) name their
    // breakpoints in tokens.dart.
    for (final b in _bandStarts.skip(1)) {
      final name = tokens.declaredBreakpoint(b);
      if (name != null) {
        final pat = RegExp('(?:[<>]=? |[{,]\\s*)${RegExp.escape(name)}\\b');
        if (allParts.any(pat.hasMatch)) {
          screenTokensUsed.add(name);
          tokens.used.add(name);
        } else if (hasStyles && pat.hasMatch(stylesCode!)) {
          tokens.used.add(name);
        }
      }
    }
    final appVarsRx = RegExp(r'\b(?:AppTokens|AppColors)\.');
    final screenUsesAppVars = allParts.any(appVarsRx.hasMatch);
    final screenUsesTokens = screenTokensUsed.isNotEmpty || screenUsesAppVars;
    usesPlaceholders = allParts.any(_slotUse.hasMatch);
    final screenUsesDark = allParts.any((s) => s.contains('context.isDark'));
    usesDark = combinedParts.any((s) => s.contains('context.isDark'));
    final viewportRx = RegExp(r'\bcontext\.[wh]\b');
    final bpRx = RegExp(r'\.bp(?:<[^>]+>)?\(');
    final screenUsesViewport = allParts.any(viewportRx.hasMatch);
    usesViewport = combinedParts.any(viewportRx.hasMatch);
    final screenUsesBp = allParts.any(bpRx.hasMatch);
    usesBp = combinedParts.any(bpRx.hasMatch);
    final screenCodeOnly = stripDartStringsAndComments(allParts.join('\n'));
    final hasFormControlWidgets = htmlFormControlCallRx.hasMatch(screenCodeOnly);
    final activePublicNames = <String>{
      ..._promotedPublicNames,
      for (final p in promotedComponents.values) p.pubName,
    };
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
                (shareLocalHover && RegExp(r'(?<![.\w])HoverRegion(?:\s*\(|\.cancel\s*\()').hasMatch(screenCodeOnly)) ||
                (shareUnfocus && RegExp(r'(?<![.\w])unfocus\s*\(\s*\)\s*;').hasMatch(screenCodeOnly)) ||
                usedPublicNames.isNotEmpty));
    final hasPromotedForms = sc != null && usedPublicNames.any(sc.componentUsesFormControls);
    final hasPromotedSelect = sc != null && usedPublicNames.any(sc.componentUsesSelectPopup);
    _hasControls = hasFormControlWidgets || hasPromotedForms;
    final needsRequestForForms = sc != null && sc.useRequestRuntimeForForms && hasPromotedForms;
    usesNavigation =
        routeScopeGoRx.hasMatch(screenCodeOnly) ||
        (sc != null && usedPublicNames.any(sc.componentUsesNavigation));
    usesRequests =
        _usesTargetFragment ||
        (options.webLinks && hasFormControlWidgets) ||
        needsRequestForForms ||
        htmlRequestRuntimeRx.hasMatch(screenCodeOnly) ||
        (sc != null && usedPublicNames.any(sc.componentUsesRequests));
    final wrapFormOverlay = !usesRequests && (htmlSelectCallRx.hasMatch(screenCodeOnly) || hasPromotedSelect);
    usesFormControls = !usesRequests && (hasFormControlWidgets || wrapFormOverlay);
    // The states runtime where the code reads it: the dark scheme alone is
    // MediaQuery's. Strip strings/comments so words like `'Steps'` never false-trigger.
    _statesNeeded =
        (_usesStates && (_motion.isNotEmpty || _anims.isNotEmpty)) ||
        combinedParts.any((s) => _statesUse.hasMatch(stripDartStringsAndComments(s)));
    final title = page.root.name ?? page.id;
    final usesMath = allParts.any((s) => s.contains('math.min<double>(') || s.contains('math.max<double>('));
    final screenUsesUi = allParts.any((s) => s.contains('ImageFilter.'));
    final screenUsesSvg = allParts.any((s) => s.contains('SvgPicture.'));
    final screenUsesBase64 = !hasStyles && _images.isNotEmpty;
    final screenCssBoxImports = cssBoxImportsFor(screenCodeOnly);
    final rootBodyText = [...hoistedWithSize, body].join('\n');
    final bodyReadsState =
        RegExp(r'context\.(state|stateOf|isOn|keyframes)\b|CssStates\.(activate|setOwnerState)\b').hasMatch(rootBodyText) ||
        (sheet != null && sheet.stateReadingFns.any((fn) => rootBodyText.contains('styles.$fn(')));
    final motionArg = _motion.isEmpty ? '' : (hasStyles ? 'motion: styles.motion, ' : 'motion: _motion, ');
    final animsArg = _anims.isEmpty ? '' : (hasStyles ? 'animations: styles.animations, ' : 'animations: _animations, ');
    final usedGroups = {
      for (final e in _stateGroups.entries)
        if (allParts.any((s) => s.contains("group: ${str(e.key)}"))) e.key: e.value,
    };
    final groupsArg = usedGroups.isEmpty
        ? ''
        : 'groups: const {${[for (final e in usedGroups.entries) '${str(e.key)}: [${e.value.map(str).join(', ')}]'].join(', ')}}, ';
    final navNeedsBuilder = usesNavigation &&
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
    final scopedReturn = _screenUsesScope
        ? '$_screenScopeClass(controller: _state, child: $innerReturn)'
        : innerReturn;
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
      wrappedReturn = 'HtmlRequestScope(onRequest: $reqArg, child: $wrappedReturn)';
    }
    if (wrapFormOverlay) {
      wrappedReturn = 'FormOverlay(child: $wrappedReturn)';
    }
    final screenUsesPictures = allParts.any((s) => s.contains('pictures('));
    final screenUsesAsync =
        (animDefs.isNotEmpty && !shareKeyframeDriver) ||
        allParts.any((s) => RegExp(r'\bTimer\(').hasMatch(s));
    final screenUsesServices = _usesServicesImport || allParts.any((s) => s.contains('LogicalKeyboardKey.'));
    final screenImportsTokens =
        screenUsesTokens || screenUsesPictures || screenUsesDark || screenUsesViewport || screenUsesBp;
    final screenStateClass = '_${screenClass}State';
    final helperDecls = <String>[
      if (animDefs.isNotEmpty && !shareKeyframeDriver) _keyframeDriverSource,
      if (_usesInteractHelper && !shareInteract) _interactHelperSource,
      if (_usesFocusWithinHelper && !shareFocusWithin) _focusWithinHelperSource,
      if (_usesFocusStateHelper && !shareFocusState) _focusStateHelperSource,
      if (_usesLocalHoverHelper && !shareLocalHover && _localHoverHelperSource != null) _localHoverHelperSource!,
      if (useUnfocusHelper && !shareUnfocus) 'void _unfocus() => FocusManager.instance.primaryFocus?.unfocus();',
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
        if (animDefs.isNotEmpty && !shareKeyframeDriver) '_KeyframeDriver',
        if (_usesInteractHelper && !shareInteract) '_Interact',
        if (_usesFocusWithinHelper && !shareFocusWithin) '_FocusWithin',
        if (_usesFocusStateHelper && !shareFocusState) '_FocusState',
        if (_usesLocalHoverHelper && !shareLocalHover) '_LocalHoverRegion',
        if (useUnfocusHelper && !shareUnfocus) '_unfocus',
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
    final relImports = <String>[
      if (usesComponents) imp(paths.components),
      if (_statesNeeded) imp(paths.cssStates),
      if (usesFormControls) imp(paths.formControls),
      if (usesRequests) imp(paths.htmlRequest),
      if (usesNavigation) imp(paths.navigation),
      if (usesPlaceholders) imp(paths.placeholders),
      if (hasStyles) "import '${SrcPaths.relativeUri(entryRelPath, stylesRelPath)}' as styles;",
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
    _importsMaterial = screenMaterialSymbols.isNotEmpty;
    return [
      '// Generated by h2f from ${page.id}.',
      if (screenUsesAsync) "import 'dart:async' show Timer;",
      if (usesMath) "import 'dart:math' as math;",
      if (screenUsesBase64) "import 'dart:convert' show base64Decode;",
      if (screenUsesUi) "import 'dart:ui' show ImageFilter;",
      if (screenUsesAsync || usesMath || screenUsesUi || screenUsesBase64) '',
      ...screenCssBoxImports,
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
              if (allParts.any((s) => s.contains(e.value))) (e.value, e.key),
          ],
          _libraryReservedNames(),
          constRequired: _StyleSheet._findConstReferencedIds(
            allParts,
            {
              for (final e in _svgs.entries)
                if (allParts.any((s) => s.contains(e.value))) e.value,
            },
          ),
          allowLoops: !options.referenceOnly,
        )) ...['', d],
        for (final e in _images.entries) ...['', "final ${e.value} = base64Decode('${e.key}');"],
        if (_motion.isNotEmpty) ...[
          '',
          '/// Each element\'s transitions, going to a state (and coming back,',
          '/// where that differs).',
          'const _motion = <String, Map<String, Timing>>{',
          for (final e in _motion.entries)
            "  ${str(_so(e.key))}: {${[for (final m in e.value.entries) "${str(_motionKey(_so(e.key), _sk(m.key)))}: ${_bandTiming(m.value)}"].join(', ')}},",
          '};',
        ],
        ...() {
          final motionText = [
            for (final e in _motion.entries)
              for (final m in e.value.entries) _bandTiming(m.value),
          ].join(' ');
          final usedTimings = [
            for (final t in _timingNames.entries)
              if (allParts.any((s) => s.contains(t.value)) || motionText.contains(t.value))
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

  static int _estDeclLines(String s) => '\n'.allMatches(s).length + (s.length ~/ 90) + 2;

  static String _camelToSnake(String name) {
    final clean = name.replaceFirst(RegExp(r'^_+'), '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    if (clean.isEmpty) return 'section';
    final s = clean
        .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]}_${m[2]}')
        .replaceAllMapped(RegExp(r'([A-Z]+)([A-Z][a-z])'), (m) => '${m[1]}_${m[2]}')
        .toLowerCase();
    return RegExp(r'^[a-z]').hasMatch(s) ? s : 'part_$s';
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

  // ---------------------------------------------------------------- style

  static const _blockTags = {
    'div', 'p', 'section', 'header', 'footer', 'main', 'nav', 'article', 'aside', 'ul', 'ol', 'form', 'figure', //
    'figcaption', 'blockquote', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'address', 'dl', 'dt', 'dd', 'fieldset',
    'hr', 'pre', 'body', 'html', 'details', 'summary', 'dialog', 'menu', 'li',
  };

  bool _isAbs(Node n) => n['position'] == 'absolute' || n['position'] == 'fixed';
  bool _isPositioned(Node n) => (n['position'] ?? 'static') != 'static';

  String _display(Node n) {
    final known = _displays[n];
    if (known != null) return known;
    final d = _displayOf(n);
    _displays[n] = d;
    return d;
  }

  /// Whether inline [n] holds a block-level box in flow, as its child or
  /// through inline boxes in it (CSS 2.1 9.2.1.1). Read off the children's
  /// own `display`: [_display] of a child asks after its parent's.
  bool _holdsBlock(Node n) => n.kids.any((k) {
    if (k is! Node || _isAbs(k) || (k['float'] ?? 'none') != 'none') return false;
    if (k.pseudo != null && const {null, 'none', 'normal'}.contains(k['content'])) return false;
    final d = (k['display'] ?? (_blockTags.contains(k.tag) ? 'block' : 'inline')).trim();
    if (d == 'inline') return _holdsBlock(k);
    return d.startsWith('list-item') || const {'block', 'flex', 'grid', 'table', 'flow-root'}.contains(d);
  });

  String _displayOf(Node n) {
    // A pseudo-element that is there only in some state or range (FORMAT v2)
    // has `content: none` in the others, or none at all (`normal`).
    if (n.pseudo == 'marker') return 'inline';
    if (n.pseudo != null && const {null, 'none', 'normal'}.contains(n['content'])) return 'none';
    var d = (n['display'] ?? (_blockTags.contains(n.tag) ? 'block' : 'inline')).trim();
    if (d.startsWith('list-item')) d = 'block';
    // An inline box with a block-level box in it is broken round that block
    // into anonymous blocks (CSS 2.1 9.2.1.1): laid out as a block, its box
    // is the one the browser reports, the union of its pieces.
    if (d == 'inline' && n.pseudo == null && _holdsBlock(n)) d = 'block';
    final p = n.parent;
    final blockify = (p != null && _isFlexBox(p)) || _isAbs(n) || n == page.root;
    if (blockify) {
      d = switch (d) {
        'inline' || 'inline-block' || 'inline list-item' => 'block',
        'inline-flex' => 'flex',
        'inline-grid' => 'grid',
        '-webkit-inline-box' => '-webkit-box',
        _ => d,
      };
    }
    return d;
  }

  bool _isFlexBox(Node n) {
    final d = _display(n);
    return d == 'flex' || d == 'inline-flex';
  }

  bool _hidden(Node n) {
    for (Node? p = n; p != null; p = p.parent) {
      if (_display(p) == 'none') return true;
    }
    return false;
  }

  late final Set<String> _labelForIds =
      _labelForIdsGiven ??
      _bandCaches?.labelForIds ??
      {
        for (final e in _elements)
          if (e.tag == 'label' && e.attrs['for'] != null) e.attrs['for']!.trim(),
      };

  /// Whether [n] is a visually hidden (`opacity: 0` or `<= 1px × 1px`) radio or
  /// checkbox `<input>` that has an associated `<label>` acting as its control.
  bool _isSrHiddenInput(Node n) {
    if (options.keys || options.referenceOnly) return false;
    if (n.tag != 'input') return false;
    final type = (n.attrs['type'] ?? '').toLowerCase();
    if (type != 'radio' && type != 'checkbox') return false;
    final op = _opacity(n['opacity']);
    final w = parseLen(n['width']), h = parseLen(n['height']);
    final tiny = (w != null && w.isPx && w.px <= 1.5) && (h != null && h.isPx && h.px <= 1.5);
    final invisible = (op != null && op <= 0.001) || tiny;
    if (!invisible) return false;
    for (var p = n.parent; p != null; p = p.parent) {
      if (p.tag == 'label') return true;
    }
    final domId = n.attrs['id']?.trim();
    if (domId != null && domId.isNotEmpty) {
      return _labelForIds.contains(domId);
    }
    return false;
  }

  void _containingBlocks() {
    for (final n in _elements) {
      if (n == page.root || !_isAbs(n) || _hidden(n) || _isSrHiddenInput(n)) continue;
      var cb = n.parent;
      bool auto(String s) => n[s] == null || n[s] == 'auto';
      final parent = n.parent!;
      final staticOnly = const ['top', 'right', 'bottom', 'left'].every(auto);
      if (n['position'] == 'fixed') {
        cb = page.root;
      } else if (staticOnly &&
          const {
            'block',
            'inline-block',
            'flex',
            'inline-flex',
            'grid',
            'inline-grid',
            'flow-root',
          }.contains(_display(parent))) {
        // With every inset `auto` the box stands where it would in its
        // parent (CSS 2.1 10.3.7, css-flexbox-1 4.1): it is laid out there.
        cb = parent;
      } else {
        while (cb != null && cb != page.root && !_isPositioned(cb)) {
          cb = cb.parent;
        }
      }
      _absAt.putIfAbsent(cb ?? page.root, () => []).add(n);
    }
  }

  double _pxOf(Node n, String p) {
    final v = n[p];
    if (v == null) return 0;
    final l = parseLen(_resolveCh(n, v));
    if (l == null || l.keyword != null) return 0;
    if (l.share != null) stats.gap('% $p');
    return l.px;
  }

  /// Padding, which a calc() cannot take under 0 (css-values-4 10.12).
  /// A side that reads the viewport through `clamp()` and the like is also
  /// Dart for where the widget is built.
  final Set<Node> _hoistedHorizPadNodes = Set.identity();
  final Set<Node> _hoistedTableCellHeight = Set.identity();

  Edges _padding(Node n) {
    final stripH = _hoistedHorizPadNodes.contains(n);
    final x = <String, String>{};
    for (final s in const ['left', 'top', 'right', 'bottom']) {
      if (stripH && (s == 'left' || s == 'right')) continue;
      final raw = n['padding-$s'];
      if (raw == null) continue;
      final l = parseLen(_resolveCh(n, raw));
      if (l != null && l.isFixed && l.viewport) {
        x[s] = _nonNegLenX(l).render(false);
      }
    }
    return Edges(
      stripH ? 0 : math.max(0, _pxOf(n, 'padding-left')),
      math.max(0, _pxOf(n, 'padding-top')),
      stripH ? 0 : math.max(0, _pxOf(n, 'padding-right')),
      math.max(0, _pxOf(n, 'padding-bottom')),
      x: x.isEmpty ? null : x,
    );
  }

  /// Margin edges, preserving viewport-dependent Dart expressions (`vw`, `vh`,
  /// `clamp(...)`) so plain Flutter `Padding` widgets match `FlexCell` across
  /// viewport widths.
  Edges _marginEdges(Node n, {double? top, double? bottom, bool skipHorizontal = false}) {
    Len? len(String s) => parseLen(n['margin-$s']);
    double mpx(Len? l) {
      if (l == null || l.keyword != null) return 0;
      if (l.dart != null) return l.px;
      return l.px + l.vw * mathViewportWidth + l.vh * mathViewportHeight;
    }

    final ml = skipHorizontal ? null : len('left');
    final mr = skipHorizontal ? null : len('right');
    final mt = len('top');
    final mb = len('bottom');
    final mtPx = top ?? mpx(mt);
    final mbPx = bottom ?? mpx(mb);
    final x = <String, String>{
      if (ml != null && ml.isFixed && ml.viewport) 'left': _lenX(ml).render(false),
      if (mr != null && mr.isFixed && mr.viewport) 'right': _lenX(mr).render(false),
      if (mt != null && mt.isFixed && mt.viewport && (top == null || (mtPx - mpx(mt)).abs() < 1e-6))
        'top': _lenX(mt).render(false),
      if (mb != null && mb.isFixed && mb.viewport && (bottom == null || (mbPx - mpx(mb)).abs() < 1e-6))
        'bottom': _lenX(mb).render(false),
    };
    return Edges(mpx(ml), mtPx, mpx(mr), mbPx, x: x.isEmpty ? null : x);
  }

  double _borderSide(Node n, String side) {
    final style = n['border-$side-style'] ?? 'none';
    if (style == 'none' || style == 'hidden') return 0;
    return borderWidth(n['border-$side-width']);
  }

  Edges _border(Node n) {
    final e = Edges(_borderSide(n, 'left'), _borderSide(n, 'top'), _borderSide(n, 'right'), _borderSide(n, 'bottom'));
    if (n.id == null || !_collapsedCells.contains(n.id)) {
      final d = _display(n);
      if ((d == 'table' || d == 'inline-table') && n['border-collapse'] == 'collapse') {
        final c = _collapsed(n);
        return c == null ? e : Edges(c.$1.l / 2, c.$1.t / 2, c.$1.r / 2, c.$1.b / 2);
      }
      return e;
    }
    // A cell of a `border-collapse: collapse` table has half of each border
    // it shares in its own box (CSS 2.1 17.6.2): counting full 1px rules per
    // cell makes each row 0.5px taller than Chrome. The border on an edge is
    // the widest of the ones that meet there, the cell's or its neighbour's,
    // row's or table's (17.6.2.1): a rule on the top of each cell is the bottom of the cell
    // over it too, and half of it is in each.
    final c = _collapsed(n);
    return c == null ? e : Edges(c.$1.l / 2, c.$1.t / 2, c.$1.r / 2, c.$1.b / 2);
  }

  /// The resolved borders of a cell of a collapsed-border table, or of the
  /// table itself, on each edge, with the box each is from (whose colour
  /// and style it is drawn in). The table's are its outer cells' (CSS 2.1
  /// 17.6.2: half of them is in its box).
  (Edges, Map<String, (Node, String)>)? _collapsed(Node n) {
    if (_collapsedOf.containsKey(n)) return _collapsedOf[n];
    return _collapsedOf[n] = _resolveCollapsed(n);
  }

  final _collapsedOf = <Node, (Edges, Map<String, (Node, String)>)?>{};

  (Edges, Map<String, (Node, String)>)? _resolveCollapsed(Node n) {
    final d = _display(n);
    final isTable = d == 'table' || d == 'inline-table';
    if (isTable ? n['border-collapse'] != 'collapse' : (n.id == null || !_collapsedCells.contains(n.id))) return null;
    Node? table;
    if (isTable) {
      table = n;
    } else {
      for (Node? p = n.parent; p != null && table == null; p = p.parent) {
        final pd = _display(p);
        if (pd == 'table' || pd == 'inline-table') table = p;
      }
    }
    if (table == null) return null;
    final rows = _tableRows(table);
    List<Node> cells(Node tr) => [
      for (final k in tr.kids)
        if (k is Node && _display(k) == 'table-cell') k,
    ];
    (double, Node?, String) pick(List<(Node?, String)> from) {
      var best = (0.0, null as Node?, '');
      for (final (b, side) in from) {
        if (b == null) continue;
        final w = _borderSide(b, side);
        if (w > best.$1) best = (w, b, side);
      }
      return best;
    }

    final src = <String, (Node, String)>{};
    double put(String side, (double, Node?, String) r) {
      if (r.$2 != null) src[side] = (r.$2!, r.$3);
      return r.$1;
    }

    if (isTable) {
      if (rows.isEmpty) return null;
      final first = cells(rows.first), last = cells(rows.last);
      (double, Node?, String) widest(List<Node> cs, String side) {
        var best = (0.0, null as Node?, '');
        for (final c in cs) {
          final r = _collapsed(c);
          final w = r?.$1.side(side) ?? 0;
          final from = r?.$2[side];
          if (w > best.$1 && from != null) best = (w, from.$1, from.$2);
        }
        return best;
      }

      final t = put('top', widest(first, 'top')), b = put('bottom', widest(last, 'bottom'));
      final l = put('left', widest(first.take(1).toList(), 'left'));
      final r = put('right', widest(first.isEmpty ? const [] : [first.last], 'right'));
      return (Edges(l, t, r, b), src);
    }
    final tr = n.parent!;
    final ri = rows.indexWhere((r) => identical(r, tr));
    final mine = cells(tr);
    final ci = mine.indexWhere((c) => identical(c, n));
    Node? at(int r, int c) {
      if (r < 0 || r >= rows.length) return null;
      final cs = cells(rows[r]);
      return c >= 0 && c < cs.length ? cs[c] : null;
    }

    Node? group(Node row) => identical(row.parent, table) ? null : row.parent;
    final g = group(tr);
    final firstInGroup = ri <= 0 || !identical(group(rows[ri - 1]), g);
    final lastInGroup = ri < 0 || ri + 1 >= rows.length || !identical(group(rows[ri + 1]), g);
    final up = ri > 0 ? rows[ri - 1] : null, down = ri >= 0 && ri + 1 < rows.length ? rows[ri + 1] : null;
    final t = put(
      'top',
      pick([
        (n, 'top'),
        (at(ri - 1, ci), 'bottom'),
        (tr, 'top'),
        (up, 'bottom'),
        if (firstInGroup) (g, 'top'),
        if (firstInGroup && up != null) (group(up), 'bottom'),
        if (ri == 0) (table, 'top'),
      ]),
    );
    final b = put(
      'bottom',
      pick([
        (n, 'bottom'),
        (at(ri + 1, ci), 'top'),
        (tr, 'bottom'),
        (down, 'top'),
        if (lastInGroup) (g, 'bottom'),
        if (lastInGroup && down != null) (group(down), 'top'),
        if (ri == rows.length - 1) (table, 'bottom'),
      ]),
    );
    final l = put(
      'left',
      pick([
        (n, 'left'),
        (ci > 0 ? mine[ci - 1] : null, 'right'),
        if (ci == 0) ...[(tr, 'left'), (g, 'left'), (table, 'left')],
      ]),
    );
    final r = put(
      'right',
      pick([
        (n, 'right'),
        (ci + 1 < mine.length ? mine[ci + 1] : null, 'left'),
        if (ci == mine.length - 1) ...[(tr, 'right'), (g, 'right'), (table, 'right')],
      ]),
    );
    return (Edges(l, t, r, b), src);
  }

  /// A table's rows in the order it lays them out: its header group's
  /// first, its footer group's last (CSS 2.1 17.2).
  List<Node> _tableRows(Node table) => _rowsOf.putIfAbsent(table, () => _orderRows(table));

  final _rowsOf = <Node, List<Node>>{};

  List<Node> _orderRows(Node table) {
    final parts = [
      for (final k in table.kids)
        if (k is Node && _display(k) != 'none') k,
    ];
    final head = parts.where((g) => _display(g) == 'table-header-group').take(1).toList();
    final foot = parts.where((g) => _display(g) == 'table-footer-group').take(1).toList();
    final ordered = [
      ...head,
      for (final g in parts)
        if (!head.contains(g) && !foot.contains(g)) g,
      ...foot,
    ];
    return [
      for (final g in ordered)
        if (_display(g) == 'table-row')
          g
        else
          for (final k in g.kids)
            if (k is Node && _display(k) == 'table-row') k,
    ];
  }

  /// The ids of the cells of the page's collapsed-border tables ([_border]).
  final _collapsedCells = <String>{};

  bool _borderBox(Node n) => n['box-sizing'] == 'border-box';

  /// Whether [n] is a non-replaced authored `display: inline` element that was
  /// promoted to `'block'` solely because it wraps an in-flow block child
  /// (CSS 2.1 §9.2.1.1 anonymous block splitting). `width`, `height`, `min-*`,
  /// `max-*`, and `overflow` do not apply to non-replaced inline elements
  /// (CSS 2.1 §10.2, §10.6.1, CSS Overflow §3).
  bool _isSplitInline(Node n) {
    if (n.pseudo != null || _isAbs(n) || identical(n, page.root)) return false;
    final p = n.parent;
    if (p != null) {
      final pd = _display(p);
      if (pd == 'flex' || pd == 'inline-flex' || pd == 'grid' || pd == 'inline-grid') return false;
    }
    final raw = (n['display'] ?? (_blockTags.contains(n.tag) ? 'block' : 'inline')).trim();
    return raw == 'inline' && _holdsBlock(n);
  }

  /// A declared size as the border box's: under `content-box` the padding and
  /// the border are added (CSS 2.1 10.2, css-sizing-3 3.1).
  Len? _bb(Node n, String prop, {required bool horizontal}) {
    if (_isSplitInline(n)) return null;
    final l = parseLen(n[prop] == null ? null : _resolveCh(n, n[prop]!));
    if (l == null) {
      if (n[prop] != null) stats.gap('$prop: ${n[prop]}'.split('(').first);
      return null;
    }
    if (l.keyword != null) return l.keyword == 'auto' || l.keyword == 'none' ? null : l;
    final f = horizontal ? (_padding(n) + _border(n)).h : (_padding(n) + _border(n)).v;
    // A border box is never thinner than its padding and border: the content
    // box under it floors at zero (css-sizing-3 3.1; an sr-only link's 1px
    // with 16px of padding a side is 32px).
    if (_borderBox(n)) return l.isPx && l.px < f ? Len(f) : l;
    if (l.dart case final d?) return Len.expr(l.px + f, f == 0 ? d : '$d + ${fmt(f)}', null, l.isNonNeg && f >= 0);
    return Len(l.px + f, l.share, l.vw, l.vh);
  }

  /// Convert a bounded percentage math expression (`width: clamp(120px, 44%, 200px)`)
  /// into border-box preferred/min/max lengths.
  ({Len preferred, Len? min, Len? max})? _bbBounded(Node n, String prop, {required bool horizontal}) {
    final raw = n[prop];
    if (raw == null) return null;
    final b = parseBoundedPercentLen(_resolveCh(n, raw));
    if (b == null) return null;
    final f = horizontal ? (_padding(n) + _border(n)).h : (_padding(n) + _border(n)).v;
    Len adjust(Len l) {
      if (_borderBox(n)) return l.isPx && l.px < f ? Len(f) : l;
      if (l.dart case final d?) return Len.expr(l.px + f, f == 0 ? d : '($d + ${fmt(f)})', l.share, l.isNonNeg && f >= 0);
      return Len(l.px + f, l.share, l.vw, l.vh);
    }

    return (
      preferred: adjust(b.preferred),
      min: b.min == null ? null : adjust(b.min!),
      max: b.max == null ? null : adjust(b.max!),
    );
  }

  /// Rendered `<legend>` hoisted out of a flex/grid `<fieldset>` (HTML §15.5.8).
  Node? _hoistedLegend;

  /// HTML §15.5.8: the rendered `<legend>` of a `<fieldset>` (first in-flow
  /// `<legend>` child).
  Node? _renderedLegendOf(Node fs) {
    if (fs.tag != 'fieldset') return null;
    for (final k in fs.kids) {
      if (k is Node && !_isAbs(k) && _display(k) != 'none' && k.tag == 'legend') {
        return k;
      }
    }
    return null;
  }

  /// HTML §15.5.10: the rendered `<legend>` of a `<fieldset>` (first in-flow
  /// `<legend>` child) is shrink-to-fit (`fit-content`) when `width: auto`.
  bool _isRenderedLegend(Node n) {
    if (n.tag != 'legend') return false;
    final p = _boxParent(n);
    if (p == null || p.tag != 'fieldset') return false;
    return identical(_renderedLegendOf(p), n);
  }

  double? _num(String? v) => v == null ? null : double.tryParse(v.trim());

  /// Parses CSS Color 4 `<alpha-value>` (`<number>` or `<percentage>`) for
  /// `opacity`, clamped to `[0.0, 1.0]`.
  double? _opacity(String? v) {
    final s = v?.trim();
    if (s == null) return null;
    if (s.endsWith('%')) {
      final n = double.tryParse(s.substring(0, s.length - 1).trim());
      return n == null ? null : (n / 100.0).clamp(0.0, 1.0).toDouble();
    }
    final n = double.tryParse(s);
    return n?.clamp(0.0, 1.0).toDouble();
  }

  bool _clips(Node n) {
    if (_isSplitInline(n)) return false;
    bool c(String? v) => v != null && v != 'visible';
    return c(n['overflow-x']) || c(n['overflow-y']) || c(n['overflow']);
  }

  // ---------------------------------------------------------------- boxes

  /// The element's border box, keyed, moved by `position: relative`. Its
  /// parent adds what places it (FlexCell, Positioned, Expanded).
  X _box(Node n, Ctx ctx, {bool frame = false}) {
    if (_bandCaches == null) return _buildBox(n, ctx, frame);
    return _cachedBox(
      n,
      (ctx.parent, ctx.tightW, ctx.tightH, ctx.fillW, frame),
      () => _buildBox(n, ctx, frame),
      boxCtx: ctx,
      boxFrame: frame,
    );
  }

  X _buildBox(Node n, Ctx ctx, bool frame) {
    final was = _useNode;
    _useNode = n;
    final X box;
    try {
      box = _closedOrBox(n, ctx, frame: frame);
    } finally {
      _useNode = was;
    }
    final sized = _tableWidth(n, box);
    if (!(_Flex._lifts[n] ?? false)) return sized;
    // Painted with its line's positioned layer, out of the item round it.
    _usesCssBox = true;
    return _cssBox(Call('Lifted', named: {'child': sized}), 'a stacking context painted over a later flex item');
  }

  X _closedOrBox(Node n, Ctx ctx, {bool frame = false}) {
    final box = _boxOf(n, ctx, frame: frame);
    if (!_inClosedDetails(n)) return box;
    // Laid out in the room it would have, at no height, and not drawn.
    return Call(
      'SizedBox',
      named: {
        'height': nx(0),
        'child': Call(
          'OverflowBox',
          named: {
            'alignment': const Lit('Alignment.topLeft'),
            'maxHeight': const Lit('double.infinity'),
            'child': Call('Offstage', named: {'child': box}),
          },
        ),
      },
    );
  }

  // A block container can export a baseline from an in-flow line or a
  // block child with its own baseline set (CSS Align 3 §9.1). An empty
  // flex or grid container contributes none. A FlexLine used to lay out
  // normal flow would otherwise synthesize one from its first child.
  bool _withoutFlowBaseline(Node n) {
    if (_Flow._replacedTags.contains(n.tag) || n.control != null) return false;
    final display = _display(n);
    final kids = _inFlow(n);
    if (display == 'flex' || display == 'grid') return kids.isEmpty;
    if (display != 'block' && display != 'flow-root') return false;
    return kids.every((k) {
      if (k is Run) return k.text.trim().isEmpty && (n.text?['white-space'] ?? 'normal') == 'normal';
      final c = k as Node;
      return _floated(c) || (!_inlineLike(c) && _withoutFlowBaseline(c));
    });
  }

  /// Whether [n] is there for a screen reader alone, in every band and
  /// state: the `sr-only` pattern -- out of the flow, a pixel square,
  /// clipped to nothing -- round text and nothing else.
  bool _srOnly(Node n) {
    if (n.kids.any((k) => k is Node)) return false;
    for (final s in _everyStyle(n)) {
      if (s['position'] != 'absolute' || s['width'] != '1px' || s['height'] != '1px') return false;
      if (s['overflow-x'] != 'hidden' && s['overflow-x'] != 'clip') return false;
      final nothing = RegExp(r'^rect\(0(px)?,? 0(px)?,? 0(px)?,? 0(px)?\)$').hasMatch(s['clip'] ?? '');
      if (!nothing && s['clip-path'] != 'inset(50%)') return false;
    }
    return true;
  }

  /// Whether [n] is what a `details` that is not open holds past its
  /// summary: laid out where it would be, under the summary, and taking no
  /// room and drawing nothing (html 4.11.1; Chrome's slot for it is
  /// `content-visibility: hidden`, and measures it there). Without this check,
  /// closed `<details>` children would lay out and inflate the box height.
  bool _inClosedDetails(Node n) {
    final p = n.parent;
    if (p == null || p.tag != 'details' || p.attrs.containsKey('open')) return false;
    for (final k in p.kids) {
      if (k is Node && k.tag == 'summary') return !identical(k, n);
    }
    return true;
  }

  // Host bindings are data. Only this backend supplies Flutter call syntax.
  static const _hostKeywords = {
    'assert', 'await', 'break', 'case', 'catch', 'class', 'const', 'continue', 'default', 'do', 'else', 'enum',
    'extends', 'false', 'final', 'finally', 'for', 'if', 'in', 'is', 'new', 'null', 'rethrow', 'return', 'super',
    'switch', 'this', 'throw', 'true', 'try', 'var', 'void', 'while', 'with', 'yield',
  };
  static String _binding(String name, {bool identifier = false}) {
    final valid = identifier
        ? RegExp(r'^[a-zA-Z_]\w*$')
        : RegExp(r'^[a-zA-Z_]\w*(?:\.[a-zA-Z_]\w*|\[(?:[a-zA-Z_]\w*|\d+)\])*$');
    if (!valid.hasMatch(name) ||
        RegExp(r'[a-zA-Z_]\w*').allMatches(name).any((m) => _hostKeywords.contains(m[0]))) {
      throw FormatException('Invalid host reference', name);
    }
    return name;
  }

  static String _loopIndex(HostRepeat repeat) {
    final index = _binding(repeat.itemVar, identifier: true);
    if (index == 'context' || index == '_') throw FormatException('Invalid host loop variable', index);
    return index;
  }

  X _wrapSlotLoop(Node n, X item) {
    if (n.hostRepeat case final repeat?) {
      final collection = _binding(repeat.collection);
      final count = repeat.countExpr ?? '$collection.length';
      return ForX.indexed(
        _loopIndex(repeat),
        RegExp(r'^\d+$').hasMatch(count) ? count : _binding(count),
        item,
      );
    }
    return n.slotLoop == null ? item : ForX.indexed(n.slotLoop!.varName, n.slotLoop!.countExpr, item);
  }

  X _hostWidget(HostSlot slot, HostRepeat? repeat) {
    X param(Object? v) => switch (v) {
      {'ref': final String ref} => Lit(_binding(ref), k: false, hostExpr: true),
      String value => Lit.string(value),
      bool() || num() || null => Lit('$v'),
      List values => ListX(values.map(param).toList()),
      _ => throw const FormatException('Invalid host parameter'),
    };
    final target = repeat?.templateRef ?? slot.role;
    final owner = slot.owner == null ? '' : '${_binding(slot.owner!)}.';
    final args = <String, X>{};
    if (repeat != null) {
      final index = _loopIndex(repeat);
      args['index'] = Lit(index, k: false, hostExpr: true);
      if (repeat.itemId case final id?) args['itemId'] = Lit(_binding(id), k: false, hostExpr: true);
      if (repeat.selectionPredicate case final predicate?) {
        final operands = predicate.split('==').map((s) => _binding(s.trim())).toList();
        if (operands.length > 2) throw const FormatException('Invalid host selection');
        args['selected'] = Lit(operands.join(' == '), k: false, hostExpr: true);
      }
      if (repeat.measuredBy case final ref?) args['key'] = Lit('${_binding(ref)}[$index]', k: false, hostExpr: true);
    }
    for (final e in slot.params.entries) {
      final name = _binding(e.key, identifier: true);
      if (args.containsKey(name) || (name == 'onTap' && slot.actionId != null)) {
        throw FormatException('Duplicate host parameter', name);
      }
      args[name] = param(e.value);
    }
    if (slot.actionId case final action?) args['onTap'] = Lit(_binding(action), k: false, hostExpr: true);
    return Call(
      '$owner${_binding(target)}',
      pos: [const Lit('context', k: false)],
      named: args,
      ctorConst: false,
      hostCall: true,
    );
  }

  X _boxOf(Node n, Ctx ctx, {bool frame = false}) {
    stats.elements++;
    if (n.hostSlot case final slot?) return _hostWidget(slot, n.hostRepeat);
    if (n.hostRepeat?.templateRef case final role?) return _hostWidget(HostSlot(role: role), n.hostRepeat);
    if (n.slotExpr case final expr?) return Lit(expr, k: false, hostExpr: true);
    if (_srOnly(n)) {
      // Read out, not drawn: its text as a label on an empty box of its
      // size, where it is.
      final label = _textOf(n).replaceAll(RegExp(r'\s+'), ' ').trim();
      final box = Call(
        'SizedBox',
        named: {
          'key': options.keys && n.id != null ? Call('Key', pos: [Lit(str(n.id!))]) : null,
          'width': nx(_bb(n, 'width', horizontal: true)?.px ?? 1),
          'height': nx(_bb(n, 'height', horizontal: false)?.px ?? 1),
        },
      );
      if (label.isEmpty) return box;
      return Call('Semantics', named: {'label': Lit(str(label)), 'child': box}, ctorConst: false);
    }
    final tag = n.tag;
    final pad = _padding(n), bor = _border(n);
    final w = frame ? null : _bb(n, 'width', horizontal: true);
    final hoistedCellH = _hoistedTableCellHeight.contains(n);
    final h = frame || hoistedCellH ? null : (_bb(n, 'height', horizontal: false) ?? _svgHeightAttr(n));
    final tightW =
        ctx.tightW ||
        (w?.isPx ?? false) ||
        (!options.referenceOnly &&
            ((w?.isFixed ?? false) ||
                (ctx.parent != Parent.flexLine &&
                    ctx.fillW &&
                    (w == null || w.isAuto || _isFullWidthShare(n)))));
    final tightH = ctx.tightH || (h?.isPx ?? false);
    final display = _display(n);

    final cascade = n.id == null ? null : _cascadePlan?[n.id!];
    Call? cascadeMerge;
    final prevTextBase = _textBase;
    final prevTextBaseKey = _textBaseKey;
    if (cascade != null && _textBase != null) {
      if (_pushCascadeTextBase(n, cascade) case (final mergeStyle, final nextBase, final nextKey)) {
        cascadeMerge = mergeStyle;
        _textBase = nextBase;
        _textBaseKey = nextKey;
      }
    }

    X? content;
    X? body;
    var replaced = false;
    double? natW, natH;
    final _Sizes sizes;
    final outsideMarker = n.marker != null && n.marker!.markerPosition != 'inside' ? n.marker! : null;
    double markerTopOffset = 0;
    try {
      if (tagHooks.contains(tag)) {
        // The OS draws these, or the app: a placeholder of their height,
        // nothing inside.
        stats.placeholders++;
        replaced = true;
        natH = h != null && h.isPx ? h.px : (_staticHeight(n) ?? (tag == 'status-bar' ? options.statusBarHeight : 0));
      } else if (tag == 'icon') {
        // An icon of the design's set: a placeholder of its size.
        stats.placeholders++;
        replaced = true;
        final rawSize = {...n.attrs, ...n.hookAttrs}['size'];
        natW = natH = px(rawSize) ?? double.tryParse(rawSize ?? '') ?? 24;
      } else if (tag == 'svg') {
        replaced = true;
        (natW, natH) = _svgSize(n);
        content = _svg(n);
      } else if (tag == 'img') {
        replaced = true;
        content = _image(n);
        if (_natural[n] case (final nw, final nh, _)) (natW, natH) = (nw, nh);
        if (content case final Call c when c.name == 'Image' || c.name == 'Image.memory') content = _snappedPicture(n, c);
        // A replaced box's content is clipped to the curve inside its border
        // (css-backgrounds-3 5.3).
        final r = content == null ? null : _innerRadius(n, _border(n));
        if (r != null) content = Call('ClipRRect', named: {'borderRadius': r, 'child': content});
      } else if (_controlLine(n) case final line?) {
        content = line;
      } else if (display == 'flex' || display == 'inline-flex') {
        // HTML §15.5.8: a `<fieldset>`'s rendered `<legend>` sits above its
        // anonymous flex content box rather than participating as a flex item
        // (so `row-gap`/`column-gap` and flex row layout do not apply to it).
        final fsLegend = _renderedLegendOf(n);
        final prevHoisted = _hoistedLegend;
        if (fsLegend != null) _hoistedLegend = fsLegend;
        final X flexBody;
        try {
          // `Parent.flexLine` skips `_sized`'s `SizedBox(height: ...)` and queries
          // intrinsic height under unbounded constraints, so never emit vertical
          // `Spacer`/`Expanded` when `ctx.parent == Parent.flexLine`. An auto-width
          // `inline-flex` box is shrink-to-fit, not stretched to a tight width.
          final finiteH =
              ctx.parent != Parent.flexLine &&
              ((h != null && h.isFixed) ||
                  ((h == null || h.isAuto || (!options.referenceOnly && _isFullHeightShare(n))) && ctx.tightH)) &&
              fsLegend == null;
          final boundedH = (h != null && h.isFixed) || ctx.boundedH;
          final flexTightW =
              (w == null || w.isAuto) &&
                  (display == 'inline-flex' ||
                      (!options.referenceOnly &&
                          ctx.parent == Parent.column &&
                          !_widthFromAbove(n, forLayout: true)))
              ? false
              : tightW;
          flexBody = _flex(
            n,
            Ctx(
              ctx.parent == Parent.flexLine ? Parent.flexLine : Parent.root,
              tightW: flexTightW,
              tightH: finiteH,
              boundedH: boundedH,
            ),
          );
        } finally {
          _hoistedLegend = prevHoisted;
        }
        if (fsLegend != null) {
          final legW = _plainChild(fsLegend, _pxOf(fsLegend, 'margin-top'), _pxOf(fsLegend, 'margin-bottom'));
          content = Call(
            'Column',
            named: {
              'mainAxisSize': const Lit('MainAxisSize.min'),
              'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
              'children': ListX([legW, flexBody]),
            },
          );
        } else {
          content = flexBody;
        }
      } else if (display == 'grid' || display == 'inline-grid') {
        final fsLegend = _renderedLegendOf(n);
        final prevHoisted = _hoistedLegend;
        if (fsLegend != null) _hoistedLegend = fsLegend;
        final X gridBody;
        try {
          gridBody = _grid(n);
        } finally {
          _hoistedLegend = prevHoisted;
        }
        if (fsLegend != null) {
          final legW = _plainChild(fsLegend, _pxOf(fsLegend, 'margin-top'), _pxOf(fsLegend, 'margin-bottom'));
          content = Call(
            'Column',
            named: {
              'mainAxisSize': const Lit('MainAxisSize.min'),
              'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
              'children': ListX([legW, gridBody]),
            },
          );
        } else {
          content = gridBody;
        }
      } else if (display == 'table' ||
          display == 'inline-table' ||
          ((display == 'table-header-group' ||
                  display == 'table-row-group' ||
                  display == 'table-footer-group' ||
                  display == 'block') &&
              n.kids.any((k) => k is Node && _display(k) == 'table-row' && !_isAbs(k)))) {
        content = _table(n, tightW: tightW);
      } else if (display == 'ruby') {
        content = _ruby(n);
      } else {
        content = _flow(n, tightW: tightW, tightH: tightH);
        if (content != null && _onBaseline(n) && _withoutFlowBaseline(n)) {
          content = Call('IgnoreBaseline', named: {'child': content});
        }
        // A cell's content moves inside the cell, which fills its row: the
        // table says how far (`vertical-align`, CSS 2.1 17.5.3).
        if (display == 'table-cell') {
          if (ctx.parent != Parent.column) {
            content = Call('TableShift', named: {'child': content});
          } else if (content != null) {
            final va = n['vertical-align'] ?? 'middle';
            final ma = switch (va) {
              'top' => null,
              'bottom' => 'MainAxisAlignment.end',
              _ => 'MainAxisAlignment.center',
            };
            final isPlainText = content is Call && (content.name == 'Text' || content.name == 'Text.rich');
            if (ma != null || !isPlainText) {
              content = Call(
                'Column',
                named: {
                  'mainAxisSize': const Lit('MainAxisSize.min'),
                  'mainAxisAlignment': ma == null ? null : Lit(ma),
                  'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                  'children': ListX([content]),
                },
              );
            }
          }
        }
      }

      // Outside `::marker` baseline alignment: if the marker's ascent exceeds
      // the list item's first-line ascent, push content down so baselines align
      // (CSS Lists 3 §3.1).
      if (outsideMarker != null && !replaced) {
        final (contentShift, mkTop) = _outsideMarkerOffsets(n, outsideMarker);
        markerTopOffset = mkTop;
        if (contentShift > 0.25 && content != null) {
          content = Call(
            'Padding',
            named: {
              'padding': Call('EdgeInsets.only', named: {'top': nx(double.parse(contentShift.toStringAsFixed(2)))}),
              'child': content,
            },
          );
        }
      }

      // Percentage margins and padding (CSS 2.1 8.3, 8.4).
      content = _sharesRoom(n, content, display: display, width: w, replaced: replaced);

      sizes = _sizesOf(n, w, h, replaced: replaced, frame: frame, natW: natW, natH: natH);

      // The padding box: the border inside, then the clip, the absolutely
      // positioned children's Stack, the padding and the content.
      final abs = tagHooks.contains(tag)
          ? const <Node>[]
          : [
              for (final a in _absAt[n] ?? const <Node>[])
                if (!_placedByParent(a)) a,
            ];
      final clip = _clips(n) && !replaced;
      content = _sizedContent(n, ctx, content, sizes, replaced: replaced, inset: pad + bor);
      body = content;
      if (replaced && content == null) {
        // The size says it all; what the phone or the app draws there is a
        // slot for it, a plain stand-in until the app sets it
        // (placeholders.dart).
        if (_slot(n) case final slot?) body = slot;
      } else if (abs.isEmpty && !clip) {
        if (!(pad + bor).isZero) body = _pad(pad + bor, body);
      } else {
        // A flow with nothing in it is no widget: the Stack takes the size of
        // a box of a set width and height, and elsewhere is as wide as the
        // room and as tall as the padding.
        final emptyFlow =
            body is Call && body.name == 'FlexLine' && (body.named['children'] as ListX?)?.items.isEmpty == true;
        final sized = w != null && w.isFixed && h != null && h.isFixed && ctx.parent != Parent.flexLine;
        // As wide as the room, where there is one; a box that shrinks to fit
        // (no room across: an absolutely positioned box of auto width, a
        // float) has no content to be as wide as, so it is 0 wide (CSS 2.1
        // 10.3.5, 10.3.7). [LimitedBox] caps only an unbounded width.
        if (emptyFlow) {
          body = abs.isEmpty
              ? Call(
                  'LimitedBox',
                  named: {
                    'maxWidth': nx(0),
                    'child': Call('SizedBox', named: {'width': const Lit('double.infinity')}),
                  },
                )
              : null;
        }
        if (!pad.isZero && (body != null || abs.isEmpty)) body = _pad(pad, body);
        final flow = body;
        if (abs.isNotEmpty) {
          final sorted = [...abs]
            ..sort((a, b) {
              final z = _z(a).compareTo(_z(b));
              return z != 0 ? z : _orderOf(a).compareTo(_orderOf(b));
            });
          // `position: fixed` is placed in the viewport (CSS 2.1 10.1), which
          // at no scroll is the top of the page, as wide and as tall as the
          // window.
          bool isFixed(Node a) => a['position'] == 'fixed';
          final fixed = sorted.where(isFixed).toList();
          final liftFixed = identical(n, page.root) && _liftedRootFixed != null && fixed.isNotEmpty;
          if (liftFixed) {
            for (final a in fixed) {
              _liftedRootFixed!.add(_positioned(a, n));
            }
          }
          final nonFixed = sorted.where((a) => !isFixed(a)).toList();
          if (fixed.isNotEmpty && !liftFixed) _usesCssBox = true;
          if (nonFixed.isNotEmpty || (fixed.isNotEmpty && !liftFixed)) {
            body = Call(
              'Stack',
              named: {
                'clipBehavior': const Lit('Clip.none'),
                'fit': const Lit('StackFit.passthrough'),
                'children': ListX([
                  for (final a in nonFixed.where((a) => _z(a) < 0 || _underFlow(n, a))) _positioned(a, n),
                  body ?? Call('SizedBox.shrink'),
                  for (final a in nonFixed.where((a) => _z(a) >= 0 && !_underFlow(n, a))) _positioned(a, n),
                  if (fixed.isNotEmpty && !liftFixed)
                    Call(
                      'Positioned',
                      named: {
                        'left': const Lit('0'),
                        'top': const Lit('0'),
                        'right': const Lit('0'),
                        'height': const Lit('MediaQuery.sizeOf(context).height', k: false),
                        'child': Call(
                          'FixedLayer',
                          named: {
                            'child': Call(
                              'Stack',
                              named: {
                                'clipBehavior': const Lit('Clip.none'),
                                'children': ListX([for (final a in fixed) _positioned(a, n)]),
                              },
                            ),
                          },
                        ),
                      },
                      ctorConst: false,
                    ),
                ]),
              },
            );
            if (flow == null && !sized) {
              body = Call(
                'SizedBox',
                named: {
                  'width': emptyFlow ? const Lit('double.infinity') : nx(pad.l + pad.r),
                  'height': nx(pad.t + pad.b),
                  'child': body,
                },
              );
              if (emptyFlow) body = Call('LimitedBox', named: {'maxWidth': nx(pad.l + pad.r), 'child': body});
            }
          }
        }
        if (clip) body = _clip(n, bor, _scroller(n, body ?? Call('SizedBox')));
        if (!bor.isZero) body = _pad(bor, body);
      }
    } finally {
      _textBase = prevTextBase;
      _textBaseKey = prevTextBaseKey;
    }
    if (cascadeMerge != null && body != null) {
      body = Call('DefaultTextStyle.merge', named: {'style': cascadeMerge, 'child': body}, ctorConst: false);
    }

    // Paint; a placeholder paints nothing.
    final placeholder = replaced && content == null && tagHooks.contains(tag);
    final backdrop = placeholder ? null : _filterParts(n['backdrop-filter']);
    final decos = placeholder ? const <X>[] : _decorations(n, bor, shadows: backdrop == null);
    if (body != null && (decos.isNotEmpty || backdrop != null)) {
      // Where the element's paint ends and its content begins: a widget of
      // its own if the paint layers leave the content too deep.
      final inner = Ref(
        body,
        hint: '${_hint(n)}Body',
        forced: false,
        id: n.id ?? '',
        extractable: false,
        paintBoundary: true,
      );
      _refs.add(inner);
      _refNode[inner] = n;
      body = inner;
    }
    body = _decorated(n, decos, body);
    final mask = _maskGradient(n);
    // An element filter and outer shadows are applied around the backdrop.
    final maskInBackdrop =
        mask != null && backdrop != null && (n['filter'] ?? 'none') == 'none' && (n['box-shadow'] ?? 'none') == 'none';
    if (backdrop != null) {
      // What is behind the box, filtered inside its border box (filter
      // effects 2, backdrop-filter), under its own paint; the shadows are
      // outside the clip.
      final (radius, _) = _radius(n);
      if (maskInBackdrop) body = _masked(mask, body ?? Call('SizedBox'), inBackdrop: true);
      // Filter Effects 2 §2.1 clips the filtered backdrop to the border
      // box before painting the element. Its descendants can overflow.
      final separateContent = body != null && mask == null && n.elementKids.isNotEmpty && !_clips(n);
      final filtered = _paintBackdrop(n, backdrop, separateContent ? null : body);
      final clipped = radius == null
          ? Call('ClipRect', named: {'child': filtered})
          : Call('ClipRRect', named: {'borderRadius': radius, 'child': filtered});
      body = separateContent
          ? Call('Stack', named: {
              'clipBehavior': const Lit('Clip.none'),
              'fit': const Lit('StackFit.passthrough'),
              'children': ListX([Call('Positioned.fill', named: {'child': clipped}), body]),
            })
          : clipped;
      body = _shadowsRound(n, radius, body);
    }

    if (_holdsSticky(n) && !_scrolls(n)) {
      // The containing block of the sticky children: the content box.
      final inset = pad + bor;
      _usesCssBox = true;
      body = Call(
        'StickyBlock',
        named: {'inset': inset.isZero ? null : _insets(inset), 'child': body ?? Call('SizedBox')},
      );
    }

    // A layout containment box has no baseline for its parent to align
    // with, even when its content supplies one (CSS Containment 2 §3.2).
    final containment = n['contain'];
    if (body != null &&
        containment != null &&
        containment.split(' ').any((v) => v == 'layout' || v == 'strict' || v == 'content')) {
      body = Call('IgnoreBaseline', named: {'child': body});
    }
    X drawn = _sized(n, ctx, body, sizes, replaced: replaced, inset: pad + bor);

    drawn = _keywordWidth(n, ctx, drawn, sizes);
    drawn = _outline(n, drawn);

    final blend =
        _mixMode(n['mix-blend-mode']) ?? (n['isolation'] == 'isolate' && _containsBlend(n) ? 'srcOver' : null);
    drawn = _applyElementFilter(n, n['filter'], drawn, inBlend: blend != null);

    final clipPath = n['clip-path'];
    if (_polygonClip(clipPath) case final clipper?) {
      drawn = Call('ClipPath', named: {'clipper': clipper, 'child': drawn});
    } else if (_insetClip(clipPath, drawn) case final clipped?) {
      drawn = clipped;
    } else if (clipPath != null &&
        !n.uaProperties.contains('clip-path') &&
        !const {'none', 'initial', 'unset', 'inherit', ''}.contains(clipPath)) {
      n.unsupportedCss.add(('clip-path', clipPath));
    }
    if (mask != null && !maskInBackdrop) drawn = _masked(mask, drawn, inBackdrop: blend != null);

    final opacity = _opacity(n['opacity']);
    if (blend != null) {
      _usesCssBox = true;
      drawn = Call('Blend', named: {'mode': Lit('BlendMode.$blend'), 'opacity': nx(opacity ?? 1), 'child': drawn});
    } else if (opacity != null && opacity < 1 || _changes(n, 'opacity')) {
      drawn = Call('Opacity', named: {'opacity': nx(opacity ?? 1), 'child': drawn});
    }

    X out = drawn;
    if (outsideMarker != null && !replaced) {
      out = _wrapOutsideMarker(n, outsideMarker, out, topOffset: bor.t + pad.t + markerTopOffset);
    }
    if (options.keys && n.id != null) {
      if (out case final Call c when c is! Sel && !c.named.containsKey('key')) {
        out = c.withFirst('key', Call('Key', pos: [Lit(str(n.id!))]));
      } else {
        out = Call('KeyedSubtree', named: {'key': Call('Key', pos: [Lit(str(n.id!))]), 'child': out});
      }
    }

    out = _transform(n, out);

    // `position: relative` moves what is painted, not the room (CSS 2.1 9.4.3).
    if (n['position'] == 'relative') {
      final dx = _offset(n, 'left', 'right'), dy = _offset(n, 'top', 'bottom');
      if (dx != 0 || dy != 0) {
        out = Call(
          'Transform.translate',
          named: {
            'offset': Call('Offset', pos: [nx(dx), nx(dy)]),
            'child': out,
          },
          ctorConst: false,
        );
      }
    }
    if (options.names && n.name != null && n.name!.trim().isNotEmpty) {
      out = Named(n.name!, out);
    }
    var wrapped = _ownerOf(n, _tapOf(n, out));
    if (options.webLinks && !options.referenceOnly && n.tag == 'form' && _formHasSubmit(n)) {
      wrapped = Call('HtmlFormScope', named: {'child': wrapped}, ctorConst: false);
    }
    if (options.webLinks &&
        !options.referenceOnly &&
        n.tag == 'input' &&
        const {'checkbox', 'radio'}.contains(_controlKind(n))) {
      if (_formFieldMeta(n) case final meta?) {
        final c = n.control;
        final initChecked = c?['checked'] == true || n.attrs.containsKey('checked');
        final X activeExpr;
        if (options.states && !options.keys && n.id != null) {
          final flipKey = initChecked ? '${n.id}:not(:checked)' : '${n.id}:checked';
          final holder = _so(n.id!);
          _stateHolders.add(holder);
          _usesStates = true;
          activeExpr = Call(
            'context.stateOf',
            pos: [
              Lit.string(holder),
              Lit('$initChecked'),
              MapX([_sk(flipKey)], [Lit('${!initChecked}')]),
            ],
            ctorConst: false,
          );
        } else {
          activeExpr = Lit('$initChecked');
        }
        wrapped = Call(
          'HtmlFormField',
          named: {
            'name': Lit.string(meta.name),
            'value': Lit.string(n.attrs['value'] ?? 'on'),
            if (meta.order != 0) 'order': Lit('${meta.order}'),
            'active': activeExpr,
            'child': wrapped,
          },
          ctorConst: false,
        );
      }
    }
    if ((options.webLinks || _hasTargetPseudo) &&
        n.attrs['id'] != null &&
        n.attrs['id']!.isNotEmpty &&
        _fragmentTargets.contains(n.attrs['id'])) {
      wrapped = Call('HtmlAnchorTarget', named: {'id': Lit(str(n.attrs['id']!)), 'child': wrapped});
    }
    // Native label-bearing controls and _tapOf already set their semantics.
    final ownsLabel = const {'button', 'summary', 'meter', 'progress'}.contains(n.tag) ||
        (n.tag == 'a' && n.attrs.containsKey('href')) ||
        (n.tag == 'input' &&
            const {'button', 'submit', 'reset', 'image', 'checkbox', 'radio'}.contains(_controlKind(n)));
    final label = ownsLabel ? null : n.accessibleName;
    if (n.attrs['aria-hidden'] == 'true') {
      wrapped = Call('ExcludeSemantics', named: {'child': wrapped});
    } else if (n.accessibleDescription != null || (label?.isNotEmpty ?? false)) {
      wrapped = Call(
        'Semantics',
        named: {
          if (label?.isNotEmpty ?? false) 'label': Lit.string(label!),
          if (n.accessibleDescription != null) 'hint': Lit.string(n.accessibleDescription!),
          'child': wrapped,
        },
        ctorConst: false,
      );
    }
    var result = _candidate(n, wrapped);
    // `position: sticky` (css-position-3 3.4): laid out in the flow, drawn
    // shifted to stay inside the scrollport less its insets, and never out
    // of its containing block (the parent, a StickyBlock). Keep `Sticky` as
    // the outermost render box of the sticky element so parent layout boxes
    // (e.g. `SizedBox(width: 248)`) never clip its shifted hit-test region.
    if (n['position'] == 'sticky') {
      X? inset(String side) {
        final l = parseLen(n[side]);
        return l == null || l.keyword != null || l.share != null ? null : nx(l.px);
      }

      X? share(String side) {
        final l = parseLen(n[side]);
        return l == null || l.keyword != null || l.share == null ? null : nx(l.share!);
      }

      final m = Edges(
        _pxOf(n, 'margin-left'),
        _pxOf(n, 'margin-top'),
        _pxOf(n, 'margin-right'),
        _pxOf(n, 'margin-bottom'),
      );
      final sides = {
        'top': inset('top'),
        'right': inset('right'),
        'bottom': inset('bottom'),
        'left': inset('left'),
        'topShare': share('top'),
        'rightShare': share('right'),
        'bottomShare': share('bottom'),
        'leftShare': share('left'),
      };
      if (sides.values.any((v) => v != null)) {
        _usesCssBox = true;
        result = Call(
          'Sticky',
          named: {
            ...sides,
            'margin': m.isZero ? null : _insets(m, prop: 'margin'),
            'child': result,
          },
        );
      }
    }
    return result;
  }

  /// Wraps [x] with [wrap] while keeping any outermost `Sticky` outside
  /// layout-constraining boxes (`SizedBox`, `Padding`, `Align`, `IntrinsicWidth`)
  /// so `RenderSticky.hitTest` is never clipped once scrolled past its layout height.
  static X _wrapInsideSticky(X x, X Function(X inner) wrap) {
    if (x is Call && x.name == 'Sticky' && x.named['child'] != null) {
      return Call(
        'Sticky',
        pos: x.pos,
        named: {...x.named, 'child': wrap(x.named['child']!)},
        ctorConst: x.ctorConst,
      )..why = x.why;
    }
    return wrap(x);
  }

  /// Element `id`s targeted by in-page `#fragment` links on this page.
  late final Set<String> _fragmentTargets =
      _bandCaches?.fragmentTargets ??
      {
        for (final e in _elements)
          if (e.tag == 'a')
            if (e.attrs['href'] case final h? when h.startsWith('#') && h.length > 1) h.substring(1),
      };

  Node? _enclosingForm(Node n) {
    final formId = n.attrs['form']?.trim();
    if (formId != null && formId.isNotEmpty) {
      for (final e in _elements) {
        if (e.tag == 'form' && e.attrs['id'] == formId) return e;
      }
    }
    for (var p = n.parent; p != null; p = p.parent) {
      if (p.tag == 'form') return p;
    }
    return null;
  }

  final Map<Node, Map<Node, int>> _formFieldOrders = {};

  bool _formHasSubmit(Node form) {
    bool scan(Node cur) {
      final isSub =
          (cur.tag == 'input' && const {'submit', 'image'}.contains((cur.attrs['type'] ?? '').toLowerCase())) ||
          (cur.tag == 'button' && (cur.attrs['type'] == null || cur.attrs['type']!.toLowerCase() == 'submit'));
      if (isSub && !_isDisabled(cur) && identical(_enclosingForm(cur), form)) return true;
      for (final k in cur.elementKids) {
        if (scan(k)) return true;
      }
      return false;
    }

    if (scan(form)) return true;
    final id = form.attrs['id'];
    if (id != null && id.isNotEmpty) {
      for (final e in _elements) {
        if (e.attrs['form'] == id &&
            !_isDisabled(e) &&
            ((e.tag == 'input' && const {'submit', 'image'}.contains((e.attrs['type'] ?? '').toLowerCase())) ||
                (e.tag == 'button' && (e.attrs['type'] == null || e.attrs['type']!.toLowerCase() == 'submit')))) {
          return true;
        }
      }
    }
    return false;
  }

  ({String name, int order})? _formFieldMeta(Node n) {
    if (!options.webLinks || options.referenceOnly || _isDisabled(n)) return null;
    final name = n.attrs['name']?.trim();
    if (name == null || name.isEmpty) return null;
    final form = _enclosingForm(n);
    if (form == null || !_formHasSubmit(form)) return null;
    final map = _formFieldOrders.putIfAbsent(form, () {
      final out = <Node, int>{};
      var idx = 0;
      void walk(Node cur) {
        if (cur.tag == 'input' || cur.tag == 'textarea' || cur.tag == 'select') {
          out[cur] = idx++;
        }
        for (final k in cur.elementKids) {
          walk(k);
        }
      }

      walk(form);
      return out;
    });
    return (name: name, order: map[n] ?? 0);
  }

  bool _hasExplicitCallback(Node n) =>
      n.callback != null && RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(n.callback!);

  Map<String, String> _staticFormFields(Node form, Node submitter) {
    final fields = <String, String>{};
    void walk(Node cur) {
      if (cur.attrs.containsKey('disabled')) return;
      final name = cur.attrs['name'];
      if (name != null && name.isNotEmpty) {
        if (cur.tag == 'input') {
          final type = (cur.attrs['type'] ?? 'text').toLowerCase();
          if (type == 'checkbox' || type == 'radio') {
            if (cur.attrs.containsKey('checked')) fields[name] = cur.attrs['value'] ?? 'on';
          } else if (type != 'submit' && type != 'button' && type != 'reset' && type != 'image') {
            fields[name] = cur.attrs['value'] ?? '';
          }
        } else if (cur.tag == 'textarea') {
          fields[name] = _textOf(cur);
        } else if (cur.tag == 'select') {
          String? chosen;
          for (final opt in cur.elementKids) {
            if (opt.tag == 'option' && opt.attrs.containsKey('selected')) {
              chosen = opt.attrs['value'] ?? _textOf(opt);
              break;
            }
          }
          chosen ??= cur.elementKids
              .where((o) => o.tag == 'option')
              .map((o) => o.attrs['value'] ?? _textOf(o))
              .firstOrNull;
          if (chosen != null) fields[name] = chosen;
        }
      }
      for (final k in cur.elementKids) {
        walk(k);
      }
    }

    walk(form);
    final subName = submitter.attrs['name'];
    if (subName != null && subName.isNotEmpty) {
      fields[subName] = submitter.attrs['value'] ?? '';
    }
    return fields;
  }

  bool _isDisabled(Node n) => n.attrs.containsKey('disabled') || n.control?['disabled'] == true;

  bool _variesProp(Node n, String prop) {
    final orig = (n.id == null ? null : _origin[n.id]) ?? n;
    bool hasIn(Node x) =>
        x.states.values.any((d) => d.style.containsKey(prop) || (d.text?.containsKey(prop) ?? false)) ||
        x.ranges.any(
          (r) =>
              r.style.containsKey(prop) ||
              (r.text?.containsKey(prop) ?? false) ||
              r.states.values.any((d) => d.style.containsKey(prop) || (d.text?.containsKey(prop) ?? false)),
        );
    if (hasIn(n)) return true;
    for (Node? cur = orig; cur != null; cur = cur.parent) {
      if (hasIn(cur)) return true;
    }
    return false;
  }

  /// [out] with what activating [n] does: typed [HtmlLink] for `<a href>` and
  /// form submit controls (Decision 9), or [GestureDetector] for other controls.
  X _tapOf(Node n, X out) {
    final ariaLabel = n.label?.trim();
    final labelArg = ariaLabel != null && ariaLabel.isNotEmpty ? Lit.string(ariaLabel) : null;

    if (_isDisabled(n)) {
      final isBtn = n.tag == 'button' ||
          n.tag == 'summary' ||
          (n.tag == 'input' && const {'button', 'submit', 'reset', 'image'}.contains(n.attrs['type']));
      if (isBtn) {
        return Call(
          'Semantics',
          named: {
            'button': const Lit('true'),
            'enabled': const Lit('false'),
            if (labelArg != null) 'label': labelArg,
            'child': labelArg != null ? Call('ExcludeSemantics', named: {'child': out}) : out,
          },
          ctorConst: false,
        );
      }
      return out;
    }
    final s = n.id == null ? null : _owned[n.id];
    if (s != null && s.any((t) => t == 'checked' || t == 'not(:checked)')) return out;

    if (n.tag == 'a' && n.attrs.containsKey('href')) {
      final href = (n.attrs['href'] ?? '').trim();
      final toggles = n.id != null && options.states ? _toggles[n.id] : null;
      X? toggleCall;
      if (toggles != null && toggles.isNotEmpty) {
        _usesStates = true;
        final t = toggles.first;
        toggleCall = Call(
          'CssStates.activate',
          pos: [const Lit('context'), Lit(str(_sk(t.key)))],
          named: {
            if (t.group != null) 'group': Lit(str(t.group!)),
            if (t.action != 'toggle') 'action': Lit(str(t.action)),
          },
          ctorConst: false,
        );
      }
      final keepWebLink = options.webLinks || (_hasTargetPseudo && href.startsWith('#') && href.length > 1);
      if (!keepWebLink) {
        final hasRoute = href.isNotEmpty && href != '#' && !href.toLowerCase().startsWith('javascript:');
        final X tapAction;
        if (hasRoute && toggleCall != null) {
          tapAction = Lit('() { ${toggleCall.render(false)}; RouteScope.go(context, ${str(href)}); }', k: false);
        } else if (hasRoute) {
          tapAction = Fn('', Call('RouteScope.go', pos: [const Lit('context'), Lit.string(href)], ctorConst: false));
        } else if (toggleCall != null) {
          tapAction = Fn('', toggleCall);
        } else {
          tapAction = Tap(n.id ?? '', _tapName(n), explicit: _hasExplicitCallback(n));
        }
        final visualChild = labelArg != null ? Call('ExcludeSemantics', named: {'child': out}) : out;
        X interactive = Call(
          'MouseRegion',
          named: {
            'cursor': const Lit('SystemMouseCursors.click'),
            'opaque': const Lit('false'),
            'child': Call(
              'GestureDetector',
              named: {'behavior': const Lit('HitTestBehavior.translucent'), 'onTap': tapAction, 'child': visualChild},
              ctorConst: false,
            ),
          },
          ctorConst: false,
        );
        if (labelArg != null) {
          interactive = Call(
            'Semantics',
            named: {'link': const Lit('true'), 'label': labelArg, 'child': interactive},
            ctorConst: false,
          );
        }
        return interactive;
      }
      final target = n.attrs['target']?.trim();
      final referrerPolicy = n.attrs['referrerpolicy']?.trim();
      final hasDownload = n.attrs.containsKey('download');
      final rel = n.attrs['rel']?.trim();
      final req = Call(
        'HtmlRequest.link',
        named: {
          'uri': Lit(str(n.attrs['href'] ?? '')),
          if (target != null && target.isNotEmpty) 'target': Lit(str(target)),
          if (referrerPolicy != null && referrerPolicy.isNotEmpty) 'referrerPolicy': Lit(str(referrerPolicy)),
          if (hasDownload) 'download': Lit(str(n.attrs['download'] ?? '')),
          if (rel != null && rel.isNotEmpty) 'rel': Lit(str(rel)),
        },
      );
      final onTap = toggleCall == null ? null : Fn('', toggleCall);
      return Call(
        'HtmlLink',
        named: {'request': req, if (labelArg != null) 'label': labelArg, if (onTap != null) 'onTap': onTap, 'child': out},
        ctorConst: onTap == null,
      );
    }

    // Non-link elements with real HTML5/ARIA toggle behavior are wrapped by
    // StateToggle in `_ownerOf`; do not place a dead GestureDetector inside.
    if (n.id != null && options.states && (_toggles[n.id]?.isNotEmpty ?? false)) {
      if (labelArg != null && (n.tag == 'button' || n.tag == 'summary')) {
        return Call('ExcludeSemantics', named: {'child': out});
      }
      return out;
    }

    final isFormSubmit =
        (n.tag == 'input' && const {'submit', 'image'}.contains((n.attrs['type'] ?? '').toLowerCase())) ||
        (n.tag == 'button' && (n.attrs['type'] == null || n.attrs['type']!.toLowerCase() == 'submit'));
    if (isFormSubmit) {
      final form = _enclosingForm(n);
      if (form != null) {
        final action = (n.attrs['formaction'] ?? form.attrs['action'] ?? '').trim();
        if (!options.webLinks) {
          final visualChild = labelArg != null ? Call('ExcludeSemantics', named: {'child': out}) : out;
          X interactive;
          if (action.isNotEmpty && action != '#') {
            interactive = Call(
              'MouseRegion',
              named: {
                'cursor': const Lit('SystemMouseCursors.click'),
                'opaque': const Lit('false'),
                'child': Call(
                  'GestureDetector',
                  named: {
                    'behavior': const Lit('HitTestBehavior.translucent'),
                    'onTap': Fn(
                      '',
                      Call('RouteScope.go', pos: [const Lit('context'), Lit.string(action)], ctorConst: false),
                    ),
                    'child': visualChild,
                  },
                  ctorConst: false,
                ),
              },
              ctorConst: false,
            );
          } else {
            interactive = Call(
              'GestureDetector',
              named: {'onTap': Tap(n.id ?? '', _tapName(n), explicit: _hasExplicitCallback(n)), 'child': visualChild},
              ctorConst: false,
            );
          }
          if (labelArg != null) {
            interactive = Call(
              'Semantics',
              named: {'button': const Lit('true'), 'label': labelArg, 'child': interactive},
              ctorConst: false,
            );
          }
          return interactive;
        }
        final method = (n.attrs['formmethod'] ?? form.attrs['method'] ?? 'GET').trim().toUpperCase();
        final target = (n.attrs['formtarget'] ?? form.attrs['target'])?.trim();
        final referrerPolicy = form.attrs['referrerpolicy']?.trim();
        final enctype = (n.attrs['formenctype'] ?? form.attrs['enctype'])?.trim();
        final fields = _staticFormFields(form, n);
        final req = Call(
          'HtmlRequest.form',
          named: {
            'uri': Lit(str(n.attrs['formaction'] ?? form.attrs['action'] ?? '')),
            if (method.isNotEmpty && method != 'GET') 'method': Lit(str(method)),
            if (target != null && target.isNotEmpty) 'target': Lit(str(target)),
            if (referrerPolicy != null && referrerPolicy.isNotEmpty) 'referrerPolicy': Lit(str(referrerPolicy)),
            if (enctype != null && enctype.isNotEmpty) 'enctype': Lit(str(enctype)),
            if (fields.isNotEmpty)
              'fields': MapX(fields.keys.toList(), [for (final v in fields.values) Lit(str(v))]),
          },
        );
        return Call('HtmlLink', named: {'request': req, if (labelArg != null) 'label': labelArg, 'child': out});
      }
    }

    if (n.tag == 'select' && !options.referenceOnly && !_isDisabled(n)) {
      if (_selectOptions(n) case (final opts, final initIdx)) {
        final meta = _formFieldMeta(n);
        return Call(
          'HtmlSelect',
          named: {
            'options': TypedListX('HtmlSelectOption', [
              for (final o in opts)
                Call(
                  'HtmlSelectOption',
                  named: {
                    'label': Lit.string(o.label),
                    if (o.value != o.label) 'value': Lit.string(o.value),
                    if (o.disabled) 'disabled': const Lit('true'),
                  },
                ),
            ]),
            if (initIdx != 0 || opts.first.disabled) 'initialIndex': Lit('$initIdx'),
            if (meta != null) 'fieldName': Lit.string(meta.name),
            if (meta != null && meta.order != 0) 'fieldOrder': Lit('${meta.order}'),
            if (labelArg != null) 'label': labelArg,
            'child': out,
          },
          ctorConst: false,
        );
      }
    }

    final taps =
        (n.callback != null && n.callback!.isNotEmpty) ||
        switch (n.tag) {
          'button' || 'summary' => true,
          'input' => const {'button', 'submit', 'reset', 'image'}.contains(n.attrs['type']),
          _ => const {'button', 'link', 'tab', 'menuitem', 'option', 'switch'}.contains(n.attrs['role']),
        };
    if (!taps) return out;
    final isBtnRole =
        n.tag == 'button' ||
        n.tag == 'summary' ||
        n.tag == 'input' ||
        n.attrs['role'] == 'button' ||
        n.attrs['role'] == 'switch';
    final hasBtnLabel = labelArg != null && isBtnRole;
    final visualChild = hasBtnLabel ? Call('ExcludeSemantics', named: {'child': out}) : out;
    final tap = Tap(n.id ?? '', _tapName(n), explicit: _hasExplicitCallback(n));
    X interactive = Call('GestureDetector', named: {'onTap': tap, 'child': visualChild}, ctorConst: false);
    if (isBtnRole) {
      final ariaChecked = n.attrs['aria-checked'];
      interactive = Call(
        'Semantics',
        named: {
          'button': const Lit('true'),
          if (labelArg != null) 'label': labelArg,
          if (n.attrs['role'] == 'switch' && (ariaChecked == 'true' || ariaChecked == 'false'))
            'toggled': Lit(ariaChecked!),
          'child': interactive,
        },
        ctorConst: false,
      );
    }
    return interactive;
  }

  /// The name of what a tap on [n] does where a widget takes it: an explicit
  /// component callback (`onTap`, `onSelect`), an owner of states as its id is
  /// (`buyId`, `onBuy`), else for what the page calls it, else `onTap`.
  String _tapName(Node n) {
    if (n.callback case final cb? when RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(cb)) {
      return cb.startsWith('on') && cb.length > 2 ? cb : 'on${_cap(cb)}';
    }
    final owner = n.id == null || options.keys || !_ownerSet.contains(_so(n.id!)) ? null : _so(n.id!);
    final name = owner?.replaceFirst(RegExp(r'\d+$'), '') ?? _stableName(n);
    return 'on${_cap(name ?? 'tap')}';
  }

  /// The slot a placeholder's box holds (placeholders.dart).
  Call? _slot(Node n) {
    final a = {...n.attrs, ...n.hookAttrs};
    final rawColor = a['color'];
    final fromPage = rawColor != null && (rawColor.contains('var(') || rawColor.trim().toLowerCase() == 'currentcolor');
    final resolved = fromPage ? n.attrs['color'] : rawColor;
    final currentColor = n.tag == 'icon' && resolved?.trim().toLowerCase() == 'currentcolor';
    final color = currentColor
        ? const Lit('DefaultTextStyle.of(context).style.color ?? const Color(0xFF000000)', k: false)
        : _color(resolved);
    switch (n.tag) {
      case 'tab-bar':
        usesTabBar = true;
        final on = int.tryParse(a['on'] ?? '') ?? 0;
        return Call('TabBarSlot', named: {'selected': on == 0 ? null : Lit('$on')});
      case 'status-bar':
        return Call('StatusBarSlot', named: {'color': color});
      case 'home-indicator':
        return Call('HomeIndicatorSlot', named: {'color': color});
      case 'icon':
        _assetsOf(n).icons.add(a['name'] ?? '');
        final rawSize = a['size'];
        final iconSize = px(rawSize) ?? double.tryParse(rawSize ?? '') ?? 24;
        final iconWeight = double.tryParse(a['weight'] ?? '');
        final icon = Call(
          'IconSlot',
          pos: [_assetLiteral(n, a['name'] ?? '')],
          named: {
            'size': nx(iconSize),
            'color': color,
            'weight': iconWeight == null || iconWeight == 2 ? null : nx(iconWeight),
          },
        );
        // Read below any DefaultTextStyle emitted in the same build method.
        return currentColor ? Call('Builder', named: {'builder': Fn('context', icon)}) : icon;
    }
    return null;
  }

  /// The height a box comes to from what it states, without laying it out:
  /// its own height, else its children's (stacked down a column, the
  /// tallest across a row) and its frame. Null where text or a share
  /// decides it. Only for the placeholders of the tag hooks.
  double? _staticHeight(Node n) {
    final h = parseLen(n['height']);
    final frame = (_padding(n) + _border(n)).v;
    if (h != null && h.isPx) return _borderBox(n) ? h.px : h.px + frame;
    if (n.tag == 'svg') return _svgSize(n).$2;
    final kids = _inFlow(n).whereType<Node>().toList();
    if (_inFlow(n).any((k) => k is Run && k.text.trim().isNotEmpty)) {
      final lh = n.text?['line-height'];
      final size = px(n.text?['font-size']) ?? 16;
      return (lh == null || lh == 'normal' ? size * 1.21 : (px(lh) ?? size * 1.2)) + frame;
    }
    if (kids.isEmpty) return frame;
    final heights = [for (final k in kids) _staticHeight(k)];
    if (heights.any((v) => v == null)) return null;
    final column = _isFlexBox(n) && !(n['flex-direction'] ?? 'row').startsWith('row') || !_isFlexBox(n);
    if (column) {
      return heights.fold<double>(0, (a, v) => a + v!) + _gap(n['row-gap']) * (kids.length - 1) + frame;
    }
    return heights.fold<double>(0, (a, v) => a > v! ? a : v) + frame;
  }

  double _offset(Node n, String a, String b) {
    // A share is of the containing block's content box: its width for
    // `left`/`right`, its height for `top`/`bottom`; of a height that is not
    // stated it is `auto` (CSS 2.1 9.3.2, 10.5), and the other side decides.
    final cb = n.parent == null ? null : _cbContentPx(n.parent!, horizontal: a == 'left');
    double? used(Len? l) {
      if (l == null || l.keyword != null) return null;
      if (l.share == null) return l.px;
      if (cb == null) return null;
      return l.px + l.share! * cb;
    }

    final ua = used(parseLen(n[a]));
    if (ua != null) return ua;
    final ub = used(parseLen(n[b]));
    if (ub != null) return -ub;
    return 0;
  }

  /// The width or height of [p]'s content box where [p] states it in px, so a
  /// share of it is known before layout; the page's root box is the viewport.
  double? _cbContentPx(Node p, {required bool horizontal}) {
    if (p == page.root) return horizontal ? page.width : page.height;
    final l = _bb(p, horizontal ? 'width' : 'height', horizontal: horizontal);
    if (l == null || !l.isPx) return null;
    final f = _padding(p) + _border(p);
    return math.max(0, l.px - (horizontal ? f.h : f.v));
  }

  int _z(Node n) => int.tryParse(n['z-index'] ?? '') ?? 0;

  late final Map<Node, int> _order = _orderGiven ?? {for (final (i, e) in _elements.indexed) e: i};
  int _orderOf(Node n) => _orderPatch?[n] ?? _order[n]!;

  /// Whether [a], placed in [n] at `z-index` auto or 0, paints under the
  /// box's flow. CSS paints positioned boxes of one level in tree order
  /// (CSS 2.1 Appendix E, step 8), so a backdrop written before a flow of
  /// relatively positioned boxes is under them. A Stack paints the flow as
  /// one child, so this holds only where every box of the flow is
  /// positioned and comes after [a].
  bool _underFlow(Node n, Node a) {
    if (_z(a) != 0) return false;
    // A hidden child or a hook lowered to an empty box contributes no
    // paint phase. A visible tab-bar slot can paint app-provided content.
    final flow = n.elementKids.where(
      (k) => !_isAbs(k) && k['display'] != 'none' && !(tagHooks.contains(k.tag) && k.tag != 'tab-bar'),
    );
    if (flow.isEmpty) return false;
    final at = _orderOf(a);
    return flow.every((k) => const {'relative', 'sticky'}.contains(k['position']) && _orderOf(k) > at);
  }

  static const _transformKeys = ['translate', 'rotate', 'scale', 'transform'];

  /// The transform the individual transform properties and `transform` make
  /// together, in the order CSS applies them: `translate`, `rotate`,
  /// `scale`, then `transform` (css-transforms-2 6). Null where none is
  /// set. A print sheet's focus rings are `translate: calc(-3px) calc(-3px)`
  /// boxes, and stood 3px off with only `transform` read.
  String? _transformValue(String? Function(String) get) {
    final parts = <String>[];
    final t = get('translate');
    if (t != null && t != 'none') {
      final a = splitSpaces(t);
      if (a.length > 2 && parseLen(a[2])?.px != 0) stats.gap('translate in z');
      parts.add('translate(${a[0]}, ${a.length > 1 ? a[1] : '0px'})');
    }
    final r = get('rotate');
    if (r != null && r != 'none') {
      final a = splitSpaces(r);
      if (a.length == 1) {
        parts.add('rotate(${a[0]})');
      } else if (a.length == 2 && a[0] == 'z') {
        parts.add('rotate(${a[1]})');
      } else {
        stats.gap('rotate about an axis');
      }
    }
    final s = get('scale');
    if (s != null && s != 'none') {
      final a = splitSpaces(s);
      if (a.length > 2 && a[2] != '1') stats.gap('scale in z');
      parts.add('scale(${a[0]}, ${a.length > 1 ? a[1] : a[0]})');
    }
    final tr = get('transform');
    if (tr != null && tr != 'none') parts.add(tr);
    return parts.isEmpty ? null : parts.join(' ');
  }

  /// `transform` round the box, about its centre (css-transforms-1 6, the
  /// initial `transform-origin`). The first function written is the
  /// outermost, as CSS multiplies them left to right.
  X _transform(Node n, X box) {
    final moving = _transformKeys.any((p) => _changes(n, p));
    var v = _transformValue((p) => n[p]);
    // A transform a state or an animation brings is there, as its identity,
    // where it is not: the two are one widget whose values run between them.
    if ((v == null || v == 'none') && moving) v = _neutral(n);
    if (v == null || v == 'none') return box;
    final (alignment, origin) = _transformOrigin(n['transform-origin']);
    // The functions at the top level, each with its arguments, a calc()
    // among them kept whole (splitting only at top-level balanced parens).
    final fns = _splitTransformFns(v);
    _dropIdentity(n, fns);
    var out = box;
    for (final (name, args) in fns.reversed) {
      double angle(String a) => _evalCssAngle(a);
      double scale(String a) => _evalCssScale(a);
      String arg(int i, String fallback) => args.length > i ? args[i] : fallback;

      switch (name) {
        case 'translate' || 'translateX' || 'translateY':
          final x = name == 'translateY' ? null : parseLen(arg(0, '0'));
          final y = name == 'translateX' ? null : parseLen(name == 'translateY' ? arg(0, '0') : arg(1, '0'));
          final dx = x?.px ?? 0, dy = y?.px ?? 0;
          final fx = x?.share ?? 0, fy = y?.share ?? 0;
          if (fx != 0 || fy != 0 || (moving && (x?.share != null || y?.share != null))) {
            out = Call(
              'FractionalTranslation',
              named: {
                'translation': Call('Offset', pos: [nx(fx), nx(fy)]),
                'child': out,
              },
            );
          }
          if (dx != 0 || dy != 0 || moving) {
            out = Call(
              'Transform.translate',
              named: {
                'offset': Call('Offset', pos: [nx(dx), nx(dy)]),
                'child': out,
              },
              ctorConst: false,
            );
          }
        case 'rotate' || 'rotateZ':
          out = Call(
            'Transform.rotate',
            named: {'angle': nx(angle(arg(0, '0'))), 'alignment': alignment, 'origin': origin, 'child': out},
            ctorConst: false,
          );
        case 'scale' || 'scaleX' || 'scaleY':
          final sx = name == 'scaleY' ? 1.0 : scale(arg(0, '1'));
          final sy = name == 'scaleX' ? 1.0 : (name == 'scaleY' ? scale(arg(0, '1')) : scale(arg(1, arg(0, '1'))));
          out = Call(
            'Transform.scale',
            named: {'scaleX': nx(sx), 'scaleY': nx(sy), 'alignment': alignment, 'origin': origin, 'child': out},
            ctorConst: false,
          );
        case 'skew' || 'skewX' || 'skewY':
          final ax = name == 'skewY' ? 0.0 : angle(arg(0, '0'));
          final ay = name == 'skewX' ? 0.0 : (name == 'skewY' ? angle(arg(0, '0')) : angle(arg(1, '0')));
          final mat = name == 'skewX'
              ? Call('Matrix4.skewX', pos: [nx(ax)], ctorConst: false)
              : name == 'skewY'
              ? Call('Matrix4.skewY', pos: [nx(ay)], ctorConst: false)
              : Call('Matrix4.skew', pos: [nx(ax), nx(ay)], ctorConst: false);
          out = Call(
            'Transform',
            named: {'transform': mat, 'alignment': alignment, 'origin': origin, 'child': out},
            ctorConst: false,
          );
        case 'matrix':
          final vals = args.length == 6 ? [for (final s in args) double.tryParse(s.trim())] : null;
          if (vals != null && vals.every((v) => v != null)) {
            final [m0, m1, m2, m3, m4, m5] = [for (final v in vals) v!];
            final pureRot =
                (m0 - m3).abs() < 1e-4 &&
                (m1 + m2).abs() < 1e-4 &&
                (m0 * m0 + m1 * m1 - 1.0).abs() < 1e-3 &&
                m4.abs() < 1e-4 &&
                m5.abs() < 1e-4;
            if (pureRot) {
              final rad = math.atan2(m1, m0);
              if (rad.abs() >= 1e-5 || moving) {
                out = Call(
                  'Transform.rotate',
                  named: {
                    'angle': nx(double.parse(rad.toStringAsFixed(5))),
                    'alignment': alignment,
                    'origin': origin,
                    'child': out,
                  },
                  ctorConst: false,
                );
              }
            } else {
              out = Call(
                'Transform',
                named: {
                  'transform': Call(
                    'Matrix4',
                    pos: [
                      nx(m0), nx(m1), nx(0), nx(0),
                      nx(m2), nx(m3), nx(0), nx(0),
                      nx(0), nx(0), nx(1), nx(0),
                      nx(m4), nx(m5), nx(0), nx(1),
                    ],
                    ctorConst: false,
                  ),
                  'alignment': alignment,
                  'origin': origin,
                  'child': out,
                },
                ctorConst: false,
              );
            }
          } else {
            stats.gap('transform: $name');
          }
        default:
          stats.gap('transform: $name');
      }
    }
    return out;
  }

  /// Takes out of [fns] each function that is the identity in every style
  /// the element takes (bands, states, keyframes), where they all write the
  /// same functions; joins `scaleX(a) scaleY(b)` into `scale(a, b)`.
  /// Tailwind writes all six of its functions on every transformed element.
  void _dropIdentity(Node n, List<(String, List<String>)> fns) {
    List<String> names(String? v) => v == null ? const [] : [for (final f in _splitTransformFns(v)) f.$1];
    final mine = [for (final f in fns) f.$1];
    final o = (n.id == null ? null : _origin[n.id]) ?? n;
    final cache = _transformsOf[o] ??= {};
    final all = cache[mine.join(' ')] ??= () {
      final all = <List<(String, List<String>)>>[];
      for (final s in _everyStyle(n)) {
        final v = _transformValue((p) => s[p]);
        if (v == null || v.trim() == 'none') continue;
        if (names(v).join(' ') != mine.join(' ')) return null;
        all.add(_splitTransformFns(v));
      }
      return all;
    }();
    if (all == null) return;
    final kept = [
      for (final f in all) [...f],
    ];
    bool identity(String name, List<String> args) {
      double num(String a) => double.tryParse(a.replaceAll(RegExp(r'[a-z%]+$'), '')) ?? double.nan;
      return switch (name) {
        'scale' || 'scaleX' || 'scaleY' => args.every((a) => _evalCssScale(a) == 1),
        'rotate' || 'rotateZ' => args.every((a) => _evalCssAngle(a) == 0),
        'translate' ||
        'translateX' ||
        'translateY' ||
        'skew' ||
        'skewX' ||
        'skewY' => args.every((a) => num(a) == 0),
        'matrix' => args.map(num).join(',') == '1.0,0.0,0.0,1.0,0.0,0.0',
        _ => false,
      };
    }

    for (var i = fns.length - 1; i >= 0; i--) {
      if (kept.every((f) => identity(f[i].$1, f[i].$2)) && identity(fns[i].$1, fns[i].$2)) {
        fns.removeAt(i);
        for (final f in kept) {
          f.removeAt(i);
        }
      }
    }
    for (var i = 0; i + 1 < fns.length; i++) {
      if (fns[i].$1 == 'scaleX' && fns[i + 1].$1 == 'scaleY') {
        fns[i] = ('scale', [fns[i].$2.first, fns[i + 1].$2.first]);
        fns.removeAt(i + 1);
      }
    }
  }

  static final _transformsOf = Expando<Map<String, List<List<(String, List<String>)>>?>>();

  /// The top-level functions of a CSS transform list, preserving nested
  /// parentheses such as `rotate(calc(0deg + 90deg))`.
  static List<(String, List<String>)> _splitTransformFns(String v) {
    final fns = <(String, List<String>)>[];
    var i = 0;
    while (i < v.length) {
      while (i < v.length && v.codeUnitAt(i) <= 32) {
        i++;
      }
      final nameStart = i;
      while (i < v.length && v[i] != '(' && v.codeUnitAt(i) > 32) {
        i++;
      }
      if (i >= v.length || v[i] != '(') {
        while (i < v.length && v.codeUnitAt(i) > 32) {
          i++;
        }
        continue;
      }
      final name = v.substring(nameStart, i);
      final bodyStart = ++i;
      var depth = 1;
      while (i < v.length && depth > 0) {
        if (v[i] == '(') depth++;
        if (v[i] == ')') depth--;
        i++;
      }
      if (depth != 0) break;
      final body = v.substring(bodyStart, i - 1);
      fns.add((
        name,
        [
          for (final a in splitCommas(body).expand(splitSpaces))
            if (a.trim().isNotEmpty) a.trim(),
        ],
      ));
    }
    return fns;
  }

  /// Evaluates a CSS `<angle>` or `calc(...)` angle expression to radians
  /// (CSS Values 4 §7.1, §10.1).
  static double _evalCssAngle(String raw) => _evalCssExpr(raw.trim(), angle: true) ?? 0;

  /// Evaluates a CSS scale factor (`<number>`, `<percentage>`, or `calc(...)`).
  static double _evalCssScale(String raw) => _evalCssExpr(raw.trim(), angle: false) ?? 1;

  static double? _evalCssExpr(String s, {required bool angle}) {
    final expr = s.trim();
    if (expr.isEmpty) return null;
    if (expr.startsWith('calc(') && expr.endsWith(')')) {
      return _evalCssExpr(expr.substring(5, expr.length - 1), angle: angle);
    }
    if (expr.startsWith('(') && expr.endsWith(')')) {
      var depth = 0, wrapped = true;
      for (var i = 0; i < expr.length - 1; i++) {
        if (expr[i] == '(') depth++;
        if (expr[i] == ')') depth--;
        if (depth == 0) {
          wrapped = false;
          break;
        }
      }
      if (wrapped) return _evalCssExpr(expr.substring(1, expr.length - 1), angle: angle);
    }
    // Split on top-level ` + ` or ` - ` (right-to-left for left-associativity).
    var depth = 0;
    for (var i = expr.length - 1; i >= 1; i--) {
      final ch = expr[i];
      if (ch == ')') depth++;
      if (ch == '(') depth--;
      if (depth == 0 && (ch == '+' || ch == '-') && i > 0 && expr[i - 1] == ' ' && i + 1 < expr.length && expr[i + 1] == ' ') {
        final l = _evalCssExpr(expr.substring(0, i), angle: angle);
        final r = _evalCssExpr(expr.substring(i + 1), angle: angle);
        if (l == null || r == null) return null;
        return ch == '+' ? l + r : l - r;
      }
    }
    // Split on top-level `*` or `/`.
    depth = 0;
    for (var i = expr.length - 1; i >= 1; i--) {
      final ch = expr[i];
      if (ch == ')') depth++;
      if (ch == '(') depth--;
      if (depth == 0 && (ch == '*' || ch == '/')) {
        final l = _evalCssExpr(expr.substring(0, i), angle: angle);
        final r = _evalCssExpr(expr.substring(i + 1), angle: false);
        if (l != null && r != null) return ch == '*' ? l * r : (r == 0 ? 0 : l / r);
        final ln = _evalCssExpr(expr.substring(0, i), angle: false);
        final ra = _evalCssExpr(expr.substring(i + 1), angle: angle);
        if (ln != null && ra != null && ch == '*') return ln * ra;
        return null;
      }
    }
    if (angle) {
      if (expr.endsWith('grad')) {
        final d = double.tryParse(expr.substring(0, expr.length - 4));
        return d == null ? null : d * math.pi / 200;
      }
      if (expr.endsWith('rad')) {
        return double.tryParse(expr.substring(0, expr.length - 3));
      }
      if (expr.endsWith('turn')) {
        final d = double.tryParse(expr.substring(0, expr.length - 4));
        return d == null ? null : d * 2 * math.pi;
      }
      if (expr.endsWith('deg')) {
        final d = double.tryParse(expr.substring(0, expr.length - 3));
        return d == null ? null : d * math.pi / 180;
      }
      final d = double.tryParse(expr);
      return d == null ? null : (d == 0 ? 0.0 : d * math.pi / 180);
    }
    if (expr.endsWith('%')) {
      final d = double.tryParse(expr.substring(0, expr.length - 1));
      return d == null ? null : d / 100;
    }
    return double.tryParse(expr);
  }

  /// Every style [n] takes: its own, over each range, under each state key
  /// and at each keyframe. What one of them needs drawn, the others draw as
  /// its identity, so the bands and states change values in place.
  List<Map<String, String>> _everyStyle(Node n) {
    final o = (n.id == null ? null : _origin[n.id]) ?? n;
    return [n.style, ...(_everyOf[o] ??= _stylesOf(o))];
  }

  /// [_everyStyle]'s styles of an element as the page.json has it, worked
  /// out once for all the bands and variants.
  static final _everyOf = Expando<List<Map<String, String>>>();

  List<Map<String, String>> _stylesOf(Node o) {
    Map<String, String> over(Map<String, String> a, Map<String, String>? b) =>
        b == null ? a : ({...a, ...b}..removeWhere((_, v) => v == 'unset'));
    return [
      o.style,
      for (final r in o.ranges) over(o.style, r.style),
      if (options.states) ...[
        for (final d in o.states.values) over(o.style, d.style),
        for (final r in o.ranges)
          for (final MapEntry(:key, :value) in r.states.entries)
            over(over(over(o.style, r.style), o.states[key]?.style), value.style),
        for (final f in _keyframesOf(o)) over(o.style, f.style),
      ],
    ];
  }

  /// The point `transform-origin` turns and scales about (css-transforms-1
  /// 7): the share of the box it names as the transform's alignment, a
  /// length as an origin from there. Nulls for the centre, the initial
  /// value (CSS Transforms 1 §8: transform-origin defaults to `50% 50%`).
  (X?, X?) _transformOrigin(String? value) {
    if (value == null) return (null, null);
    final words = splitSpaces(value.trim());
    if (words.isEmpty) return (null, null);
    String share(String w) => switch (w) {
      'left' || 'top' => '0%',
      'center' => '50%',
      'right' || 'bottom' => '100%',
      _ => w,
    };
    var x = words[0], y = words.length > 1 ? words[1] : 'center';
    if (words.length == 1 && (x == 'top' || x == 'bottom')) (x, y) = ('center', x);
    if (x == 'top' || x == 'bottom' || y == 'left' || y == 'right') (x, y) = (y, x);
    if (words.length > 2 && (parseLen(words[2])?.px ?? 0) != 0) stats.gap('transform-origin in z');
    final lx = parseLen(share(x)), ly = parseLen(share(y));
    if (lx == null || ly == null) {
      stats.gap('transform-origin: $value');
      return (null, null);
    }
    final fx = lx.share ?? 0, fy = ly.share ?? 0;
    final alignment = fx == 0.5 && fy == 0.5 ? null : _alignment(2 * fx - 1, 2 * fy - 1);
    final origin = lx.px == 0 && ly.px == 0 ? null : Call('Offset', pos: [nx(lx.px), nx(ly.px)]);
    // A length alone is from the box's top left corner.
    if (origin != null && alignment == null && lx.share == null && ly.share == null) {
      return (const Lit('Alignment.topLeft'), origin);
    }
    if (origin != null && (lx.share == null || ly.share == null)) {
      return (_alignment(lx.share == null ? -1 : 2 * fx - 1, ly.share == null ? -1 : 2 * fy - 1), origin);
    }
    return (alignment, origin);
  }

  /// CSS Ruby Layout 1: renders `<ruby>` base + `<rt>` annotation pairs inline
  /// with each `<rt>` stacked over (or under, for `ruby-position: under`) its
  /// base run, overlapping the base's half-leading on the annotation side
  /// (§4.2) and stretching `<rt>` across its base column, skipping `<rp>`.
  X? _ruby(Node n) {
    final pairs = <(List<Kid>, Node?)>[];
    var curBase = <Kid>[];
    for (final k in n.kids) {
      if (k is Node && _display(k) == 'none') continue;
      if (k is Node && (k.tag == 'rt' || _display(k) == 'ruby-text')) {
        pairs.add((curBase, k));
        curBase = <Kid>[];
      } else {
        curBase.add(k);
      }
    }
    if (curBase.isNotEmpty && curBase.any((k) => k is Node || (k as Run).text.trim().isNotEmpty)) {
      pairs.add((curBase, null));
    }
    if (pairs.isEmpty) return null;
    final under = (n['ruby-position'] ?? '').trim().contains('under');
    final rAlign = (n['ruby-align'] ?? 'space-around').trim();
    final centerRt = rAlign != 'start';
    final baseT = n.text ?? _inheritedText(n);
    final baseFs = px(baseT['font-size'] ?? '') ?? 16.0;
    final baseLh = _lineHeightPx(baseT);
    final (baseA, baseD, _, _) = _fontBox(baseT);
    // CSS Ruby §4.2 / Blink RubyColumn: `<rt>` sits above the base's em-box
    // top (`min(baseA, 0.88 * fs)`) for `ruby-position: over`, or below the
    // base's em-box bottom (`min(baseD, 0.12 * fs)`) for `ruby-position: under`,
    // and the line box grows only by the portion of `<rt>` extending past the
    // base's half-leading.
    final baseEmAscent = math.min(baseA, baseFs * 0.88);
    final baseEmDescent = math.min(baseD, baseFs * 0.12);
    final baseLineAscent = baseA + (baseLh - baseA - baseD) / 2;
    final baseLineDescent = baseD + (baseLh - baseA - baseD) / 2;
    final cells = <X>[];
    for (final (baseKids, rtNode) in pairs) {
      final hasBase = baseKids.any((k) => k is Node || (k as Run).text.trim().isNotEmpty);
      X? baseW;
      var extra = 0.0;
      if (hasBase) {
        if (rtNode != null) {
          final rtT = rtNode.text ?? baseT;
          final rtFs = px(rtT['font-size'] ?? '') ?? baseFs * 0.5;
          final rtLh = _lineHeightPx(rtT);
          final (rtA, rtD, _, _) = _fontBox(rtT);
          final rtContent = rtA + rtD;
          final rtEff = math.max(rtContent, rtLh) -
              math.max(0.0, (rtLh - rtFs) / 2) -
              math.max(0.0, (rtContent - rtLh) / 2);
          final targetH = math.max(
            baseLh,
            (under ? baseLineAscent + baseEmDescent : baseEmAscent + baseLineDescent) + rtEff,
          );
          extra = double.parse(math.max(0.0, targetH - baseLh).toStringAsFixed(2));
        }
        // Keep baseW at its full `baseLh` so its alphabetic baseline never
        // shifts relative to baseline-aligned siblings; `<rt>` overlaps baseW's
        // annotation-side half-leading via a `SizedBox(height: extra)` +
        // `OverflowBox` slot.
        final origBaseAlign = n.text?['text-align'];
        if (centerRt && rtNode != null && (origBaseAlign == null || origBaseAlign == 'start')) {
          n.text?['text-align'] = 'center';
        }
        baseW = _text(n, baseKids);
        if (centerRt && rtNode != null && (origBaseAlign == null || origBaseAlign == 'start')) {
          if (origBaseAlign == null) {
            n.text?.remove('text-align');
          } else {
            n.text?['text-align'] = origBaseAlign;
          }
        }
      }
      X? rtW;
      if (rtNode != null) {
        final origAlign = rtNode.text?['text-align'];
        if (centerRt && (origAlign == null || origAlign == 'start')) {
          rtNode.text?['text-align'] = 'center';
        }
        rtW = _box(rtNode, const Ctx(Parent.column));
        if (centerRt && (origAlign == null || origAlign == 'start')) {
          if (origAlign == null) {
            rtNode.text?.remove('text-align');
          } else {
            rtNode.text?['text-align'] = origAlign;
          }
        }
      }
      if (baseW != null && rtW != null) {
        final rtSlot = Call(
          'SizedBox',
          named: {
            'height': nx(extra),
            'child': Call(
              'OverflowBox',
              named: {
                'alignment': Lit(under ? 'Alignment.bottomCenter' : 'Alignment.topCenter'),
                'minHeight': const Lit('0'),
                'maxHeight': const Lit('double.infinity'),
                'child': rtW,
              },
            ),
          },
        );
        final colKids = under ? [baseW, rtSlot] : [rtSlot, baseW];
        cells.add(
          Call(
            'IntrinsicWidth',
            named: {
              'child': Call(
                'Column',
                named: {
                  'mainAxisSize': const Lit('MainAxisSize.min'),
                  'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                  'children': ListX(colKids),
                },
              ),
            },
          ),
        );
      } else if (baseW != null) {
        cells.add(baseW);
      } else if (rtW != null) {
        cells.add(rtW);
      }
    }
    if (cells.isEmpty) return null;
    final X inner = cells.length == 1
        ? cells.single
        : Call(
            'Row',
            named: {
              'mainAxisSize': const Lit('MainAxisSize.min'),
              'crossAxisAlignment': Lit(under ? 'CrossAxisAlignment.start' : 'CrossAxisAlignment.end'),
              'children': ListX(cells),
            },
          );
    if (under) return inner;
    // Align inline `<ruby>` on its base text's baseline (bottom child), not `<rt>`'s.
    _usesCssBox = true;
    return Call('LastBaseline', named: {'child': inner});
  }

  /// First-line baseline ascent of [n]'s in-flow content (for aligning an
  /// outside `::marker` pseudo-element, CSS Lists 3 §3.1).
  double? _firstLineAscent(Node n) {
    final ownT = n.text ?? _inheritedText(n);
    final ownLh = _lineHeightPx(ownT);
    final (oa, od, _, _) = _fontBox(ownT);
    final ownAscent = oa + (ownLh - oa - od) / 2;
    final kids = _inFlow(n);
    for (final k in kids) {
      if (k is Run) {
        if (k.text.trim().isEmpty) continue;
        return ownAscent;
      }
      final kn = k as Node;
      final kd = _display(kn);
      if (kd == 'none' || _isAbs(kn)) continue;
      if (_inlineLike(kn)) {
        final t = kn.text ?? ownT;
        final lh = _lineHeightPx(t);
        final (a, d, _, _) = _fontBox(t);
        // CSS 2.1 §10.8.1: every line box in `n` starts with `n`'s own strut.
        return math.max(ownAscent, a + (lh - a - d) / 2);
      }
      final pad = _padding(kn), bor = _border(kn);
      final inner = _firstLineAscent(kn);
      if (inner != null) return math.max(0.0, _vMargin(kn, 'top')) + pad.t + bor.t + inner;
    }
    return null;
  }

  /// Returns `(contentShiftDown, markerTopOffset)` to baseline-align an
  /// outside `::marker` with the first line of [li].
  (double, double) _outsideMarkerOffsets(Node li, Node mk) {
    // Painted symbol bullets (`disc`/`circle`/`square`/disclosure) center on
    // the first line without pushing list item content down.
    if (mk.markerSymbol != null) return (0, 0);
    final liT = li.text ?? _inheritedText(li);
    final liLh = _lineHeightPx(liT);
    final (la, ld, _, _) = _fontBox(liT);
    final liAscent = la + (liLh - la - ld) / 2;
    final mt = mk.text ?? liT;
    final mlh = _lineHeightPx(mt);
    final (ma, md, _, _) = _fontBox(mt);
    final markerAscent = ma + (mlh - ma - md) / 2;
    final firstAscent = _firstLineAscent(li);
    if (firstAscent == null) return (0, 0);
    // Only push list-item content down when the marker itself has a taller
    // ascent than both the list item's own strut and its first line.
    if (markerAscent > liAscent + 0.25 && markerAscent > firstAscent + 0.25) {
      return (markerAscent - firstAscent, 0);
    }
    return (0, math.max(0.0, firstAscent - markerAscent));
  }

  /// Builds the visual widget for a `::marker` pseudo-element (text counter,
  /// custom string, or painted `disc`/`circle`/`square`/disclosure symbol).
  X? _buildMarkerWidget(Node li, Node mk, {required bool outside}) {
    final mt = mk.text ?? li.text ?? _inheritedText(li);
    final fs = px(mt['font-size']) ?? 16.0;
    final lh = _lineHeightPx(mt);
    final col = _color(mt['color'] ?? 'rgb(0, 0, 0)');
    final sym = mk.markerSymbol;
    X? widget;
    double outsideGap = 0;
    if (sym != null) {
      final symW = (fs * 0.45).roundToDouble().clamp(4.0, 14.0);
      final dot = (fs * 0.36).roundToDouble().clamp(4.0, 12.0);
      outsideGap = outside ? (fs * 0.65).roundToDouble().clamp(6.0, 16.0) : (fs * 0.35).roundToDouble().clamp(4.0, 10.0);
      final X shape = switch (sym) {
        'circle' => Call(
          'SizedBox',
          named: {
            'width': nx(dot),
            'height': nx(dot),
            'child': Call(
              'DecoratedBox',
              named: {
                'decoration': Call(
                  'BoxDecoration',
                  named: {
                    'shape': const Lit('BoxShape.circle'),
                    'border': Call(
                      'Border.fromBorderSide',
                      pos: [Call('BorderSide', named: {'color': col, 'width': const Lit('1')})],
                    ),
                  },
                ),
              },
            ),
          },
        ),
        'square' => Call(
          'SizedBox',
          named: {
            'width': nx(dot),
            'height': nx(dot),
            'child': Call('ColoredBox', named: {'color': col}),
          },
        ),
        'disclosure-open' || 'disclosure-closed' => Call(
          'Text',
          pos: [Lit(str(sym == 'disclosure-open' ? '▾' : '▸'))],
          named: {
            'softWrap': const Lit('false'),
            'style': Call('TextStyle', named: {'color': col, 'fontSize': nx(double.parse((fs * 0.75).toStringAsFixed(2))), 'height': const Lit('1')}),
          },
        ),
        _ => Call(
          'SizedBox',
          named: {
            'width': nx(dot),
            'height': nx(dot),
            'child': Call(
              'DecoratedBox',
              named: {
                'decoration': Call('BoxDecoration', named: {'color': col, 'shape': const Lit('BoxShape.circle')}),
              },
            ),
          },
        ),
      };
      widget = Call(
        'SizedBox',
        named: {
          'key': options.keys && mk.id != null ? Call('Key', pos: [Lit(str(mk.id!))]) : null,
          'width': nx(symW),
          'height': nx(double.parse(lh.toStringAsFixed(2))),
          'child': Call('Center', named: {'child': shape}),
        },
      );
    } else {
      final buf = StringBuffer();
      for (final k in mk.kids) {
        if (k is Run) buf.write(k.text);
      }
      final text = buf.toString();
      if (text.isEmpty) return null;
      final emoji = _Text._emoji.hasMatch(text);
      widget = Call(
        'Text',
        pos: [Lit.string(text)],
        named: {
          'key': options.keys && mk.id != null ? Call('Key', pos: [Lit(str(mk.id!))]) : null,
          'softWrap': const Lit('false'),
          'overflow': const Lit('TextOverflow.visible'),
          'style': _textStyle(mt, emoji: emoji, node: mk),
        },
      );
    }
    if (outsideGap > 0) {
      final rtl = _rtl(li);
      widget = Call(
        'Padding',
        named: {
          'padding': Call('EdgeInsets.only', named: {rtl ? 'left' : 'right': nx(outsideGap)}),
          'child': widget,
        },
      );
    }
    return widget;
  }

  /// Wraps a list item's border box with its outside `::marker` anchored to
  /// its inline-start edge without affecting the list item's width.
  X _wrapOutsideMarker(Node li, Node mk, X child, {required double topOffset}) {
    final markerW = _buildMarkerWidget(li, mk, outside: true);
    if (markerW == null) return child;
    final rtl = _rtl(li);
    return Call(
      'Stack',
      named: {
        'clipBehavior': const Lit('Clip.none'),
        'fit': const Lit('StackFit.passthrough'),
        'children': ListX([
          child,
          Call(
            'Positioned',
            named: {
              rtl ? 'right' : 'left': const Lit('0'),
              'top': nx(double.parse(topOffset.toStringAsFixed(2))),
              'child': Call(
                'SizedBox',
                named: {
                  'width': const Lit('0'),
                  'height': const Lit('0'),
                  'child': Call(
                    'OverflowBox',
                    named: {
                      'alignment': Lit(rtl ? 'Alignment.topLeft' : 'Alignment.topRight'),
                      'minWidth': const Lit('0'),
                      'maxWidth': const Lit('double.infinity'),
                      'minHeight': const Lit('0'),
                      'maxHeight': const Lit('double.infinity'),
                      'child': markerW,
                    },
                  ),
                },
              ),
            },
          ),
        ]),
      },
    );
  }

  /// A table (CSS 2.1 17, css-tables-3) as css_box's [TableBox]: each row
  /// and row group a band over its tracks, each cell a slot that fills its
  /// row, the columns sized from every cell in them. The header group comes
  /// first and the footer group last, wherever they stand (17.2); a
  /// `border-collapse: collapse` table has no spacing between its cells
  /// (CSS 2.1 §17.6.2) and must lay out as a table rather than stacked blocks.
  final Set<Node> _plainTables = {};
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
  final Map<Node, ({double any, double own})> _slotRooms = {};

  static bool _hasStatefulTableControl(Node n) {
    if (n.tag == 'input' || n.tag == 'select' || n.tag == 'textarea' || n.tag == 'details') return true;
    for (final k in n.kids) {
      if (k is Node && _hasStatefulTableControl(k)) return true;
    }
    return false;
  }

  X _table(Node n, {bool tightW = false}) {
    final trackStatefulTable = n.id != null && _hasStatefulTableControl(n);
    if (!options.referenceOnly && (!trackStatefulTable || !_forceTableBoxIds.contains(n.id))) {
      if (_plainTable(n, tightW: tightW) case final plain?) {
        _plainTables.add(n);
        if (trackStatefulTable) _notePlainTable(n.id!);
        return plain;
      }
    }
    if (trackStatefulTable) _noteTableBox(n.id!);
    _usesCssBox = true;
    final kids = <X>[];
    final above = <X>[], below = <X>[];
    var row = 0;
    final parts = [
      for (final k in n.kids)
        if (k is Node && _display(k) != 'none') k,
    ];
    final head = parts.where((g) => _display(g) == 'table-header-group').take(1).toList();
    final foot = parts.where((g) => _display(g) == 'table-footer-group').take(1).toList();
    final ordered = [
      ...head,
      for (final g in parts)
        if (!head.contains(g) && !foot.contains(g)) g,
      ...foot,
    ];
    // Slots a cell spanning rows from above holds, by row.
    final held = <int, Set<int>>{};
    X? band(Node b, {bool over = false}) {
      final bg = b['background-color'];
      final fill = (!over && bg != null && bg != 'transparent' && bg != 'rgba(0, 0, 0, 0)')
          ? Call('ColoredBox', named: {'color': _color(bg)})
          : null;
      final abs = [
        for (final a in _absAt[b] ?? const <Node>[])
          if (!_placedByParent(a) && a['position'] != 'fixed' && (over ? _z(a) > 0 : _z(a) <= 0)) a,
      ];
      if (abs.isEmpty) return fill;
      final sorted = [...abs]
        ..sort((a, b) {
          final z = _z(a).compareTo(_z(b));
          return z != 0 ? z : _orderOf(a).compareTo(_orderOf(b));
        });
      return Call(
        'Stack',
        named: {
          'clipBehavior': const Lit('Clip.none'),
          'fit': const Lit('StackFit.expand'),
          'children': ListX([
            fill ?? Call('SizedBox.expand'),
            for (final a in sorted) _positioned(a, b),
          ]),
        },
      );
    }

    void addRow(Node tr) {
      final h = _bb(tr, 'height', horizontal: false);
      double? rowFloor = h != null && h.isPx && h.px > 0 ? h.px : null;
      // CSS 2.1 §17.5.3: a single-row table cell's stated px `height` /
      // `min-height` acts as a minimum height floor on the row while its
      // content still vertically aligns (`top`/`middle`/`bottom`/`baseline`)
      // inside the final row height via `TableShift`. Hoist the floor onto
      // `TableBand.height` so `TableSlot` measures the cell's natural content
      // height instead of clamping `shift` to 0.
      final hoistedCells = <Node>[];
      for (final td in tr.kids) {
        if (td is! Node || _display(td) == 'none') continue;
        final rowSpan = math.max(1, int.tryParse(td.attrs['rowspan'] ?? '') ?? 1);
        if (rowSpan != 1) continue;
        if ((td['max-height'] ?? 'none') != 'none') continue;
        final ch = _bb(td, 'height', horizontal: false);
        final cmin = _bb(td, 'min-height', horizontal: false);
        final okH = ch == null || ch.isPx;
        final okMin = cmin == null || cmin.isPx;
        if (!okH || !okMin) continue;
        final floorPx = math.max(ch?.px ?? 0.0, cmin?.px ?? 0.0);
        if (floorPx > 0) {
          rowFloor = rowFloor == null ? floorPx : math.max(rowFloor, floorPx);
          hoistedCells.add(td);
        }
      }
      kids.add(
        Call(
          'TableBand',
          named: {
            'key': _key(tr),
            'row': row == 0 ? null : Lit('$row'),
            'rows': const Lit('1'),
            'height': rowFloor != null ? nx(rowFloor) : null,
            'child': band(tr),
          },
        ),
      );
      var col = 0;
      _hoistedTableCellHeight.addAll(hoistedCells);
      try {
        for (final td in tr.kids) {
          if (td is! Node || _display(td) == 'none') continue;
          while (held[row]?.contains(col) ?? false) {
            col++;
          }
          final colSpan = math.max(1, int.tryParse(td.attrs['colspan'] ?? '') ?? 1);
          final rowSpan = math.max(1, int.tryParse(td.attrs['rowspan'] ?? '') ?? 1);
          for (var r = 1; r < rowSpan; r++) {
            for (var c = 0; c < colSpan; c++) {
              held.putIfAbsent(row + r, () => {}).add(col + c);
            }
          }
          final w = _bb(td, 'width', horizontal: true);
          final align = switch (td['vertical-align'] ?? 'middle') {
            'top' => 'TableAlign.top',
            'middle' => 'TableAlign.middle',
            'bottom' => 'TableAlign.bottom',
            _ => null,
          };
          kids.add(
            Call(
              'TableSlot',
              named: {
                'row': Lit('$row'),
                'column': Lit('$col'),
                'rowSpan': rowSpan == 1 ? null : Lit('$rowSpan'),
                'colSpan': colSpan == 1 ? null : Lit('$colSpan'),
                'align': align == null ? null : Lit(align),
                'width': w != null && w.isPx && w.px > 0
                    ? nx(w.px + (_borderBox(td) ? 0 : (_padding(td) + _border(td)).h))
                    : null,
                'widthFactor': w != null && w.share != null && w.px == 0 ? nx(w.share!) : null,
                'child': _box(td, const Ctx(Parent.root)),
              },
            )..sourceNode = td,
          );
          col += colSpan;
        }
      } finally {
        _hoistedTableCellHeight.removeAll(hoistedCells);
      }
      if (band(tr, over: true) case final overlay?) {
        kids.add(
          Call(
            'TableBand',
            named: {
              'row': row == 0 ? null : Lit('$row'),
              'rows': const Lit('1'),
              'child': overlay,
            },
          ),
        );
      }
      row++;
    }

    final colBands = <X>[];
    var colCursor = 0;
    void addColBand(Node colNode, int startCol, int span) {
      final w = _bb(colNode, 'width', horizontal: true);
      final wPx = w != null && w.isPx && w.px > 0 ? nx(w.px) : null;
      final wShare = w != null && w.share != null && w.px == 0 && w.share! > 0 ? nx(w.share!) : null;
      colBands.add(
        Call(
          'TableBand',
          named: {
            'key': _key(colNode),
            'column': startCol == 0 ? null : Lit('$startCol'),
            'columns': Lit('$span'),
            'width': span == 1 ? wPx : null,
            'widthFactor': span == 1 ? wShare : null,
            'child': band(colNode),
          },
        ),
      );
      if (span > 1 && (wPx != null || wShare != null)) {
        for (var i = 0; i < span; i++) {
          final c = startCol + i;
          colBands.add(
            Call(
              'TableBand',
              named: {
                'column': c == 0 ? null : Lit('$c'),
                'columns': const Lit('1'),
                'width': wPx,
                'widthFactor': wShare,
              },
            ),
          );
        }
      }
    }

    for (final g in ordered) {
      if (_isAbs(g)) {
        // CSS 2.1 §10.3.7 / §10.6.4: an absolutely positioned table child (e.g.
        // `<caption class="sr-only">`) with all-auto insets sits at its static
        // position at the table's start edge without occupying table height.
        if (g['position'] == 'absolute' &&
            (g['top'] ?? 'auto') == 'auto' &&
            (g['bottom'] ?? 'auto') == 'auto' &&
            (g['left'] ?? 'auto') == 'auto' &&
            (g['right'] ?? 'auto') == 'auto') {
          ((g['caption-side'] ?? 'top') == 'bottom' ? below : above).add(_staticBox(g));
        }
        continue;
      }
      switch (_display(g)) {
        case 'table-row':
          addRow(g);
        case 'table-caption':
          var cap = _box(g, const Ctx(Parent.root));
          final capM = _marginEdges(g);
          if (!capM.isZero) {
            cap = Call('Padding', named: {'padding': _insets(capM, prop: 'margin', of: g), 'child': cap});
          }
          ((g['caption-side'] ?? 'top') == 'bottom' ? below : above).add(cap);
        case 'table-column-group':
          final colsInGroup = [
            for (final c in g.kids)
              if (c is Node && _display(c) == 'table-column') c,
          ];
          if (colsInGroup.isEmpty) {
            final span = math.max(1, int.tryParse(g.attrs['span'] ?? '') ?? 1);
            addColBand(g, colCursor, span);
            colCursor += span;
          } else {
            final start = colCursor;
            final groupInsertAt = colBands.length;
            var totalSpan = 0;
            for (final col in colsInGroup) {
              final span = math.max(1, int.tryParse(col.attrs['span'] ?? '') ?? 1);
              addColBand(col, colCursor, span);
              colCursor += span;
              totalSpan += span;
            }
            colBands.insert(
              groupInsertAt,
              Call(
                'TableBand',
                named: {
                  'key': _key(g),
                  'column': start == 0 ? null : Lit('$start'),
                  'columns': Lit('$totalSpan'),
                  'child': band(g),
                },
              ),
            );
          }
        case 'table-column':
          final span = math.max(1, int.tryParse(g.attrs['span'] ?? '') ?? 1);
          addColBand(g, colCursor, span);
          colCursor += span;
        case 'table-header-group' || 'table-row-group' || 'table-footer-group':
          final at = kids.length, start = row;
          for (final tr in g.kids) {
            if (tr is Node && _display(tr) == 'table-row') addRow(tr);
          }
          kids.insert(
            at,
            Call(
              'TableBand',
              named: {
                'key': _key(g),
                'row': start == 0 ? null : Lit('$start'),
                'rows': Lit('${row - start}'),
                'child': band(g),
              },
            ),
          );
          if (band(g, over: true) case final overlay?) {
            kids.add(
              Call(
                'TableBand',
                named: {
                  'row': start == 0 ? null : Lit('$start'),
                  'rows': Lit('${row - start}'),
                  'child': overlay,
                },
              ),
            );
          }
        default:
          stats.gap('${_display(g)} in a table');
      }
    }
    if (colBands.isNotEmpty) kids.insertAll(0, colBands);
    final collapse = n['border-collapse'] == 'collapse';
    final gaps = collapse ? const <String>[] : splitSpaces(n['border-spacing'] ?? '0px');
    final sx = gaps.isEmpty ? 0.0 : (px(gaps[0]) ?? 0), sy = gaps.length > 1 ? (px(gaps[1]) ?? 0) : sx;
    final table = Call(
      'TableBox',
      named: {
        'spacing': sx == 0 && sy == 0 ? null : Call('Size', pos: [nx(sx), nx(sy)]),
        'fixed': n['table-layout'] == 'fixed' ? const Lit('true') : null,
        'children': ListX(kids),
      },
    );
    if (above.isEmpty && below.isEmpty) return table;
    return Call(
      'TableCaptions',
      named: {
        'above': above.isEmpty ? null : ListX(above),
        'below': below.isEmpty ? null : ListX(below),
        'table': table,
      },
      // css_box joins the lists in its constructor.
      ctorConst: false,
    );
  }

  /// Lowers a uniform HTML `<table>` (no colspan/rowspan, no cell spacing, no
  /// RTL or baseline cell alignment) directly to Flutter's standard [Table] /
  /// [TableRow].
  X? _plainTable(Node n, {bool tightW = false}) {
    if (_display(n) != 'table' || _rtl(n)) return null;
    final collapse = n['border-collapse'] == 'collapse';
    final gaps = collapse ? const <String>[] : splitSpaces(n['border-spacing'] ?? '0px');
    final sx = gaps.isEmpty ? 0.0 : (px(gaps[0]) ?? 0), sy = gaps.length > 1 ? (px(gaps[1]) ?? 0) : sx;
    if (sx != 0 || sy != 0) return null;
    final parts = [
      for (final k in n.kids)
        if (k is Node && _display(k) != 'none') k,
    ];
    final head = parts.where((g) => _display(g) == 'table-header-group').take(1).toList();
    final foot = parts.where((g) => _display(g) == 'table-footer-group').take(1).toList();
    final ordered = [
      ...head,
      for (final g in parts)
        if (!head.contains(g) && !foot.contains(g)) g,
      ...foot,
    ];
    final rows = <({Node tr, String? bg, List<Node> cells})>[];
    final above = <({Node node, bool abs})>[], below = <({Node node, bool abs})>[];
    String? bgOf(Node m) {
      final bg = m['background-color'];
      if (bg == null || bg == 'transparent' || bg == 'rgba(0, 0, 0, 0)') return null;
      return bg;
    }

    bool collectRow(Node tr, String? groupBg) {
      if (_drawsBorder(tr.style)) return false;
      if ((_absAt[tr] ?? const []).any((a) => !_placedByParent(a) && a['position'] != 'fixed')) return false;
      final h = _bb(tr, 'height', horizontal: false);
      if (h != null && !h.isAuto) return false;
      final cells = <Node>[];
      for (final td in tr.kids) {
        if (td is! Node || _display(td) == 'none') continue;
        if (_isAbs(td)) return false;
        if (td['vertical-align'] == 'baseline') return false;
        final cs = int.tryParse(td.attrs['colspan'] ?? '') ?? 1;
        final rs = int.tryParse(td.attrs['rowspan'] ?? '') ?? 1;
        if (cs > 1 || rs > 1) return false;
        cells.add(td);
      }
      if (cells.isEmpty) return false;
      rows.add((tr: tr, bg: bgOf(tr) ?? groupBg, cells: cells));
      return true;
    }

    for (final g in ordered) {
      if (_isAbs(g)) {
        // CSS 2.1 §10.3.7 / §10.6.4: an absolutely positioned table child (e.g.
        // `<caption class="sr-only">`) with all-auto insets sits at its static
        // position without occupying table height.
        if (g['position'] == 'absolute' &&
            (g['top'] ?? 'auto') == 'auto' &&
            (g['bottom'] ?? 'auto') == 'auto' &&
            (g['left'] ?? 'auto') == 'auto' &&
            (g['right'] ?? 'auto') == 'auto') {
          ((g['caption-side'] ?? 'top') == 'bottom' ? below : above).add((node: g, abs: true));
        }
        continue;
      }
      switch (_display(g)) {
        case 'table-row':
          if (!collectRow(g, null)) return null;
        case 'table-caption':
          ((g['caption-side'] ?? 'top') == 'bottom' ? below : above).add((node: g, abs: false));
        case 'table-header-group' || 'table-row-group' || 'table-footer-group':
          if (_drawsBorder(g.style)) return null;
          if ((_absAt[g] ?? const []).any((a) => !_placedByParent(a) && a['position'] != 'fixed')) return null;
          final gBg = bgOf(g);
          for (final tr in g.kids) {
            if (tr is Node && _display(tr) != 'none') {
              if (_display(tr) != 'table-row' || !collectRow(tr, gBg)) return null;
            }
          }
        default:
          return null;
      }
    }
    if (rows.isEmpty) return null;
    final cols = rows.first.cells.length;
    if (rows.any((r) => r.cells.length != cols)) return null;

    final fixedLayout = n['table-layout'] == 'fixed';
    final fillsWidth = (parseLen(n['width'])?.share ?? 0) > 0;
    final colWidths = <int, X>{};
    for (var c = 0; c < cols; c++) {
      X? cw;
      for (final r in rows) {
        final td = r.cells[c];
        final w = _bb(td, 'width', horizontal: true);
        if (w != null && w.isPx && w.px > 0) {
          final totalW = w.px + (_borderBox(td) ? 0 : (_padding(td) + _border(td)).h);
          cw = Call('FixedColumnWidth', pos: [nx(totalW)]);
          break;
        }
        if (w != null && w.share != null && w.px == 0 && w.share! > 0 && w.share! <= 1) {
          cw = Call('FractionColumnWidth', pos: [nx(w.share!)]);
          break;
        }
      }
      if (cw != null) colWidths[c] = cw;
    }
    // CSS Tables 3 §8.2: Flutter's `Table` with `IntrinsicColumnWidth(flex: 1)`
    // distributes width equally (`tableWidth / N`) instead of proportionally to
    // each column's intrinsic max-content width. Keep `TableBox` for multi-column
    // `table-layout: auto` tables filling a definite width with unsized columns.
    if (!fixedLayout && fillsWidth && cols >= 2 && colWidths.length < cols) {
      return null;
    }
    final X? defaultColW = fixedLayout
        ? null // Flutter Table defaults to FlexColumnWidth()
        : (fillsWidth
              ? Call('IntrinsicColumnWidth', named: {'flex': const Lit('1')})
              : Call('IntrinsicColumnWidth'));

    final tableRows = <X>[];
    for (final r in rows) {
      final rowCells = <X>[
        for (final td in r.cells) _cellBox(td),
      ];
      tableRows.add(
        Call(
          'TableRow',
          named: {
            'decoration': r.bg == null ? null : Call('BoxDecoration', named: {'color': _color(r.bg)}),
            'children': ListX(rowCells),
          },
        )..sourceNode = r.tr,
      );
    }

    final X? colWidthsExpr = colWidths.isEmpty
        ? null
        : Lit('const {${[for (final e in colWidths.entries) '${e.key}: ${e.value.render(true)}'].join(', ')}}');
    final table = Call(
      'Table',
      named: {
        'columnWidths': colWidthsExpr,
        'defaultColumnWidth': defaultColW,
        'defaultVerticalAlignment': const Lit('TableCellVerticalAlignment.intrinsicHeight'),
        'children': ListX(tableRows),
      },
      ctorConst: false,
    );
    if (above.isEmpty && below.isEmpty) return table;
    X buildCap(({Node node, bool abs}) cap) {
      if (!cap.abs) {
        var box = _box(cap.node, const Ctx(Parent.column, tightW: true));
        final capM = _marginEdges(cap.node);
        if (!capM.isZero) {
          box = Call('Padding', named: {'padding': _insets(capM, prop: 'margin', of: cap.node), 'child': box});
        }
        return box;
      }
      if (_srOnly(cap.node)) {
        _markPlaced(cap.node);
        return Call(
          'SizedBox',
          named: {
            'width': const Lit('0'),
            'height': const Lit('0'),
            'child': Call(
              'OverflowBox',
              named: {
                'alignment': const Lit('Alignment.topLeft'),
                'maxWidth': const Lit('double.infinity'),
                'maxHeight': const Lit('double.infinity'),
                'child': _box(cap.node, const Ctx(Parent.stack, tightW: true, tightH: true)),
              },
            ),
          },
        );
      }
      return _staticBox(cap.node);
    }

    final needsStretchCap = tightW && [...above, ...below].any((c) => !c.abs);
    return Call(
      'Column',
      named: {
        'mainAxisSize': const Lit('MainAxisSize.min'),
        'crossAxisAlignment': Lit(needsStretchCap ? 'CrossAxisAlignment.stretch' : 'CrossAxisAlignment.start'),
        'children': ListX([
          for (final cap in above) buildCap(cap),
          table,
          for (final cap in below) buildCap(cap),
        ]),
      },
    );
  }

  /// The box of [td], a cell of a stock `Table`. Its height is the least its
  /// row may be, which its content deepens (CSS 2.1 17.5.3).
  X _cellBox(Node td) {
    final box = _box(td, const Ctx(Parent.column, tightW: true));
    final high = _bb(td, 'height', horizontal: false);
    if (options.referenceOnly || high == null || !high.isPx) return box;
    X deepened(X x) {
      if (x is Ref) return _withBody(x, deepened(x.body));
      if (x is! Call || x.named['constraints'] != null) return x;
      final stated = x.named['height'];
      if (stated == null || !(x.name == 'Container' || (x.name == 'SizedBox' && x.named['width'] == null))) return x;
      return Call(
        x.name == 'Container' ? 'Container' : 'ConstrainedBox',
        named: {
          for (final MapEntry(:key, :value) in x.named.entries)
            if (key == 'height') 'constraints': Call('BoxConstraints', named: {'minHeight': value}) else key: value,
        },
      );
    }

    return deepened(box);
  }

  /// [n]'s key where the build asks for them (`--keys`).
  X? _key(Node n) => options.keys && n.id != null ? Call('Key', pos: [Lit(str(n.id!))]) : null;

  X _pad(Edges e, X? child) => Call('Padding', named: {'padding': _insets(e), 'child': child});

  /// [value] as a value the page's elements may share (FORMAT v1.2: what a
  /// class rule gives every element it matches): written once in
  /// tokens.dart, as `d<n>` (a decoration) or `p<n>` (insets), when the
  /// pages use it more than once.
  X _shared(String kind, Call value, {String? use}) => value.k ? Tok(tokens, kind, value, use: use) : value;

  /// The element whose widget is being lowered: what a shared value made
  /// now is named for ([_useOf]).
  Node? _useNode;

  /// The property a colour made now is the value of, for its name.
  String _colorProp = 'color';

  T _asProp<T>(String prop, T Function() f) {
    final was = _colorProp;
    _colorProp = prop;
    try {
      return f();
    } finally {
      _colorProp = was;
    }
  }

  /// The name of a shared value [n] uses for [prop], from the page's own
  /// words, in this order: the custom property the value came from
  /// (FORMAT `vars`), the element's first class with the property, its
  /// `layer-name` with the property. Null where it has none of them: the
  /// value is then named for what it is (`insets3`, `textStyle2`).
  String? _useOf(Node? n, String prop) {
    if (n == null) return null;
    final longhands = switch (prop) {
      'background' => const ['background-color'],
      'color' => const ['color'],
      'border' ||
      'borderWidth' => const ['border-top-color', 'border-right-color', 'border-bottom-color', 'border-left-color'],
      'padding' => const ['padding-top', 'padding-right', 'padding-bottom', 'padding-left'],
      'margin' => const ['margin-top', 'margin-right', 'margin-bottom', 'margin-left'],
      _ => const <String>[],
    };
    final vars = {for (final l in longhands) ?n.vars[l]};
    if (vars.length == 1) {
      if (_Text._identifier(vars.single) case final id?) return id;
    }
    final base = _nameOf(n);
    return base == null ? null : '$base${prop[0].toUpperCase()}${prop.substring(1)}';
  }

  /// [s] as a lowerCamelCase Dart name (`Buy button` is `buyButton`), or
  /// null where it has no word or starts with a digit.
  static String? _words(String? s) {
    if (s == null) return null;
    final ws = s.split(RegExp(r'[^A-Za-z0-9]+')).where((w) => w.isNotEmpty).toList();
    if (ws.isEmpty || !RegExp(r'^[A-Za-z]').hasMatch(ws.first)) return null;
    String word(String w, bool first) {
      final low = w == w.toUpperCase() ? w.toLowerCase() : w;
      return first ? low[0].toLowerCase() + low.substring(1) : low[0].toUpperCase() + low.substring(1);
    }

    return [for (final (i, w) in ws.indexed) word(w, i == 0)].join();
  }

  /// A length known without its box: px, or an expression of the viewport
  /// for vw and vh (css-values-4 6.1.2), read where the widget is built.
  X _lenX(Len l) {
    if (l.dart case final d?) return Lit(d, k: false);
    if (!l.viewport) return nx(l.px);
    final terms = [
      if (l.vw != 0) l.vw == 1 ? 'MediaQuery.sizeOf(context).width' : 'MediaQuery.sizeOf(context).width * ${fmt(l.vw)}',
      if (l.vh != 0) l.vh == 1 ? 'MediaQuery.sizeOf(context).height' : 'MediaQuery.sizeOf(context).height * ${fmt(l.vh)}',
      if (l.px != 0) fmt(l.px),
    ];
    return Lit(terms.join(' + ').replaceAll('+ -', '- '), k: false);
  }

  /// Like [_lenX], clamped to `>= 0` for non-negative CSS length domains
  /// (widths, heights, min/max bounds, padding, gap, font-size, grid tracks)
  /// so dynamic viewport expressions never violate Flutter's non-negative
  /// constraint/spacing/fontSize assertions at smaller viewports.
  X _nonNegLenX(Len l) {
    if (!l.viewport) return nx(math.max(0.0, l.px));
    if (l.isNonNeg) return _lenX(l);
    final raw = _lenX(l).render(false);
    return Lit('math.max<double>(0.0, $raw)', k: false);
  }

  /// Returns a `const` per-screen length token (`<Screen>Tokens.<field>`) when
  /// [n]'s [prop] has CSS custom-property provenance matching [px], else `nx(px)`.
  X _lenTok(Node? n, String prop, double px) {
    if (options.sourceShapeOnly && px > 0) {
      final src = (n ?? _useNode)?.vars[prop];
      if (src != null) {
        final entry = screenVars.constLengths[src];
        if (entry != null && (entry.px - px).abs() < 1e-4) {
          return Tok(tokens, 'd', nx(px), cssVar: src, screenVars: screenVars);
        }
      }
    }
    return nx(px);
  }

  X _insets(Edges e, {String prop = 'padding', Node? of}) =>
      _shared('p', _edgeInsets(e, prop: prop, of: of ?? _useNode), use: _useOf(of ?? _useNode, prop));

  Call _edgeInsets(Edges e, {String? prop, Node? of}) {
    X side(String s, double v) => prop == null ? nx(v) : _lenTok(of, '$prop-$s', v);
    if (e.x case final x?) {
      String? code(String s, double v) => x[s] ?? (v == 0 ? null : fmt(v));
      X expr(String s, double v) => x[s] != null ? Lit(x[s]!, k: false) : side(s, v);
      final cl = code('left', e.l), ct = code('top', e.t), cr = code('right', e.r), cb = code('bottom', e.b);
      if (cl == null && ct == null && cr == null && cb == null) return Call('EdgeInsets.all', pos: [nx(0)]);
      if (cl == cr && ct == cb) {
        if (cl == ct) return Call('EdgeInsets.all', pos: [expr('left', e.l)]);
        return Call(
          'EdgeInsets.symmetric',
          named: {
            'horizontal': cl == null ? null : expr('left', e.l),
            'vertical': ct == null ? null : expr('top', e.t),
          },
        );
      }
      final zeros = [cl, ct, cr, cb].where((v) => v == null).length;
      if (zeros >= 2) {
        return Call(
          'EdgeInsets.only',
          named: {
            'left': cl == null ? null : expr('left', e.l),
            'top': ct == null ? null : expr('top', e.t),
            'right': cr == null ? null : expr('right', e.r),
            'bottom': cb == null ? null : expr('bottom', e.b),
          },
        );
      }
      return Call(
        'EdgeInsets.fromLTRB',
        pos: [expr('left', e.l), expr('top', e.t), expr('right', e.r), expr('bottom', e.b)],
      );
    }
    if (e.l == e.r && e.t == e.b) {
      if (e.l == e.t) {
        final sL = side('left', e.l), sT = side('top', e.t), sR = side('right', e.r), sB = side('bottom', e.b);
        final allSameVar = sL is Tok && sT is Tok && sR is Tok && sB is Tok &&
            sL.cssVar == sT.cssVar && sL.cssVar == sR.cssVar && sL.cssVar == sB.cssVar;
        return Call('EdgeInsets.all', pos: [allSameVar ? sL : nx(e.l)]);
      }
      final sL = side('left', e.l), sR = side('right', e.r);
      final sT = side('top', e.t), sB = side('bottom', e.b);
      final hSame = sL is Tok && sR is Tok && sL.cssVar == sR.cssVar;
      final vSame = sT is Tok && sB is Tok && sT.cssVar == sB.cssVar;
      return Call(
        'EdgeInsets.symmetric',
        named: {
          'horizontal': e.l == 0 ? null : (hSame ? sL : nx(e.l)),
          'vertical': e.t == 0 ? null : (vSame ? sT : nx(e.t)),
        },
      );
    }
    final zeros = [e.l, e.t, e.r, e.b].where((v) => v == 0).length;
    if (zeros >= 2) {
      return Call(
        'EdgeInsets.only',
        named: {
          'left': e.l == 0 ? null : side('left', e.l),
          'top': e.t == 0 ? null : side('top', e.t),
          'right': e.r == 0 ? null : side('right', e.r),
          'bottom': e.b == 0 ? null : side('bottom', e.b),
        },
      );
    }
    return Call('EdgeInsets.fromLTRB', pos: [side('left', e.l), side('top', e.t), side('right', e.r), side('bottom', e.b)]);
  }

  /// The natural sizes of the image files the page names, read once.
  final Map<String, (double, double)?> _rasterFiles;
  final Map<String, String?> _svgFiles;
  final Map<String, String?> _pictureFiles;

  /// The page's raster data URLs, base64 to the name it goes by in the file.
  final Map<String, String> _images = {};

  /// An svg's `height` attribute in px: its CSS height where its CSS
  /// states none (svg2 8.2, presentation attributes), so a `width: 100%`
  /// chart of `height="132"` is 132 high whatever its viewBox's ratio.
  Len? _svgHeightAttr(Node n) {
    if (n.tag != 'svg' || n['height'] != null || !(_padding(n) + _border(n)).isZero) return null;
    final open = RegExp(r'<svg\b[^>]*>').firstMatch(n.svg ?? '')?[0] ?? '';
    final m = RegExp(r'''\sheight\s*=\s*["']\s*([0-9.]+)(px)?\s*["']''').firstMatch(open);
    final v = m == null ? null : double.tryParse(m[1]!);
    return v == null ? null : Len(v);
  }

  (double, double) _svgSize(Node n) {
    final (w, h) = _svgAttrSize(n, attrsOnly: false);
    return (w!, h!);
  }

  (double?, double?) _svgAttrSize(Node n, {required bool attrsOnly}) {
    final (w, h, _) = _svgDims(n.svg ?? '');
    if (attrsOnly) return (w, h);
    return (w ?? 300, h ?? 150);
  }

  /// An svg's natural width and height from its width and height
  /// attributes (one of them through the viewBox's ratio), and its natural
  /// ratio: the two attributes', else the viewBox's (svg2 8.2).
  (double?, double?, double?) _svgDims(String markup) {
    final open = RegExp(r'<svg\b[^>]*>').firstMatch(markup)?[0] ?? '';
    double? attr(String a) {
      final m = RegExp('\\s$a\\s*=\\s*["\']([^"\']*)["\']').firstMatch(open);
      return m == null ? null : px(m[1]!.trim().endsWith('px') ? m[1]! : '${m[1]}px');
    }

    final vb = RegExp(
      r'viewBox\s*=\s*["'
      "'"
      r']([^"'
      "'"
      r']*)',
    ).firstMatch(open)?[1];
    final box = vb?.trim().split(RegExp(r'[\s,]+')).map(double.tryParse).toList();
    var w = attr('width'), h = attr('height');
    double? ratio = w != null && h != null && w > 0 && h > 0 ? w / h : null;
    if (box != null && box.length == 4 && box[2] != null && box[3] != null && box[2]! > 0 && box[3]! > 0) {
      if (w == null && h != null) w = h * box[2]! / box[3]!;
      if (h == null && w != null) h = w * box[3]! / box[2]!;
      ratio ??= box[2]! / box[3]!;
    }
    return (w, h, ratio);
  }

  /// The images the page draws from svg files: their markup, read once.
  /// (Shared across band/variant emitters via `_svgFiles` above.)

  /// An img's natural size and ratio, where its file says them.
  final Map<Node, (double?, double?, double?)> _natural = {};

  /// `aspect-ratio` (css-sizing-4 5.1): whether `auto` is in it, and the
  /// ratio it states.
  static (bool, double?)? _aspectRatio(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    final s = v.trim();
    final auto = s.contains('auto');
    final m = RegExp(r'([0-9.]+)\s*(?:/\s*([0-9.]+))?').firstMatch(s.replaceAll('auto', ''));
    if (m == null) return (auto, null);
    final a = double.tryParse(m[1]!), b = m[2] == null ? 1.0 : double.tryParse(m[2]!);
    if (a == null || b == null || a <= 0 || b <= 0) return (auto, null);
    return (auto, a / b);
  }

  // ------------------------------------------------------------- variants

  /// The trees merged with the base besides the widths' bands (FORMAT v2):
  /// the page with each state key on, then at each frame of each animation.
  _Variants? _variants;

  /// The element whose subtree a merge is in: the one whose transition a
  /// state's value runs on.
  String _mergeOwner = '';

  int get _baseIndex => _variants != null ? 0 : _baseBand;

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

  /// Whether the page's code uses `context.w` / `context.h` (tokens.dart).
  bool usesViewport = false;

  /// Whether the page's code uses `double.bp(...)` (tokens.dart).
  bool usesBp = false;
  bool _statesNeeded = false;
  static final _statesUse = RegExp(
    r'\b(StateOwner|StateToggle|CssStates|CssAnimation|Timing|Steps)\b|context\.(state|stateOf|isOn|keyframes)\b',
  );
  static final _slotUse = RegExp(r'\b(StatusBar|TabBar|HomeIndicator|Icon)Slot\(');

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

  Map<String, Set<String>> _readOwners() {
    final out = <String, Set<String>>{};
    for (final key in page.stateIndex.keys) {
      for (final part in key.split(' ')) {
        if (part.startsWith('scheme:') || !part.contains(':')) continue;
        final at = part.indexOf(':');
        out.putIfAbsent(part.substring(0, at), () => {}).addAll(_statesOf(part.substring(at + 1)));
      }
    }
    return out;
  }

  /// `hover:not(:checked)` as hover and not(:checked).
  static List<String> _statesOf(String s) {
    final out = <String>[];
    var depth = 0, from = 0;
    for (var i = 0; i < s.length; i++) {
      if (s[i] == '(') depth++;
      if (s[i] == ')') depth--;
      if (s[i] == ':' && depth == 0) {
        out.add(s.substring(from, i));
        from = i + 1;
      }
    }
    out.add(s.substring(from));
    return out;
  }

  /// The page's state keys, the ones that win where two change one value
  /// last: the dark scheme first, then by state (hover, focus, ..., the
  /// toggles), keys of several states or owners after keys of one.
  List<String> _stateKeys() {
    const order = [
      'hover',
      'focus',
      'focus-visible',
      'focus-within',
      'active',
      'not(:checked)',
      'checked',
      'not(:disabled)',
      'disabled',
      'not(:placeholder-shown)',
      'placeholder-shown',
      'not(:open)',
      'open',
      'not(:modal)',
      'modal',
      'not(:popover-open)',
      'popover-open',
      'target-within',
      'target',
    ];
    int rank(String key) {
      final parts = key.split(' ');
      var states = 0, top = -1;
      for (final p in parts) {
        if (p.startsWith('scheme:')) continue;
        for (final s in _statesOf(p.substring(p.indexOf(':') + 1))) {
          states++;
          top = math.max(top, order.indexOf(s));
        }
      }
      return (parts.length - 1) * 10000 + math.max(states - 1, 0) * 1000 + (top + 1) * 10;
    }

    final keys = [
      for (final k in page.stateIndex.keys)
        if (options.keys || (!k.contains(':disabled') && !k.contains(':not(:disabled)'))) k,
    ];
    final at = {for (final (i, k) in keys.indexed) k: i};
    return keys..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : at[a]!.compareTo(at[b]!);
    });
  }

  // ------------------------------------------------------------- controls

  bool _baselineAtBottom(Node n) {
    if (n.tag == 'textarea' || n.tag == 'progress' || n.tag == 'meter') return true;
    if (n.tag == 'input' && const {'checkbox', 'radio', 'range', 'color'}.contains(_controlKind(n))) return true;
    final ox = n['overflow-x'] ?? n['overflow'], oy = n['overflow-y'] ?? n['overflow'];
    bool hides(String? o) => o != null && o != 'visible' && o != 'clip';
    return (hides(ox) || hides(oy)) && _display(n) == 'inline-block';
  }

  static const _lineInputs = {
    'text', 'email', 'password', 'search', 'tel', 'url', 'number', //
    'date', 'time', 'month', 'week', 'datetime-local', //
    'submit', 'button', 'reset',
  };

  String _controlKind(Node n) => '${n.control?['kind'] ?? n.attrs['type'] ?? n.tag}'.toLowerCase();

  (List<({String label, String value, bool disabled})>, int)? _selectOptions(Node n) {
    final raw = n.control?['options'];
    if (raw is! List || raw.isEmpty) return null;
    final opts = <({String label, String value, bool disabled})>[];
    var initIdx = -1;
    for (final item in raw) {
      if (item is String) {
        opts.add((label: item, value: item, disabled: false));
        continue;
      }
      if (item is! Map) continue;
      final label = '${item['label'] ?? item['value'] ?? ''}'.trim();
      if (item['selected'] == true) initIdx = opts.length;
      opts.add((label: label, value: '${item['value'] ?? label}', disabled: item['disabled'] == true));
    }
    if (initIdx < 0 && n.control?['value'] != null) {
      initIdx = opts.indexWhere((o) => !o.disabled && o.value == n.control!['value']);
    }
    if (initIdx < 0) initIdx = opts.indexWhere((o) => !o.disabled);
    return opts.isEmpty ? null : (opts, math.max(0, initIdx));
  }

  X? _firstGradientColor(String? bgImage) {
    if (bgImage == null || bgImage == 'none') return null;
    final m = RegExp(r'rgba?\([^)]+\)|#[0-9a-fA-F]{3,8}').firstMatch(bgImage);
    return m == null ? null : _color(m[0]);
  }

  /// Whether [n] is rendered as a text-bearing control line (with an alphabetic
  /// text baseline), independent of widget construction.
  bool _hasTextControlLine(Node n) {
    final c = n.control;
    if (c == null) return false;
    final kind = _controlKind(n);
    if (n.tag == 'input' &&
        kind == 'file' &&
        !_isSrHiddenInput(n) &&
        !((px(n['width']) ?? 99) <= 2 && (px(n['height']) ?? 99) <= 2)) {
      return true;
    }
    return n.tag == 'textarea' || n.tag == 'select' || (n.tag == 'input' && _lineInputs.contains(kind));
  }

  /// Side-effect-free predicate mirroring `_controlLine(n) != null` without
  /// constructing widgets or querying layout helpers (preventing recursion
  /// cycles between `_controlLine`, `_widthFromAbove`, and `_leastZero`).
  bool _hasControlLine(Node n) {
    if (!options.referenceOnly &&
        (n.tag == 'progress' || n.tag == 'meter') &&
        n.kids.isEmpty &&
        (n['background-image'] ?? 'none') == 'none') {
      final isProgress = n.tag == 'progress';
      final hasValAttr = n.attrs.containsKey('value') || (n.control != null && n.control!['value'] != null);
      if (!isProgress || hasValAttr) return true;
    }
    final c = n.control;
    if (c == null) return false;
    final kind = _controlKind(n);
    if (n.tag == 'input' &&
        (kind == 'checkbox' || kind == 'radio') &&
        !options.referenceOnly &&
        (n['appearance'] ?? 'auto') != 'none' &&
        !_isSrHiddenInput(n)) {
      return true;
    }
    if (n.tag == 'input' &&
        kind == 'range' &&
        !options.referenceOnly &&
        !_isDisabled(n) &&
        !_isSrHiddenInput(n)) {
      return true;
    }
    return _hasTextControlLine(n);
  }

  /// What a control shows on its one line (a textarea, its lines): the
  /// value, a select's chosen option, or the placeholder in its
  /// `::placeholder` colour; null for a control that draws no text.
  X? _controlLine(Node n) {
    // HTML5 `<progress>` and `<meter>` (HTML §§4.10.13–14): render determinate
    // value bars using stock Flutter `Align` + `FractionallySizedBox` + `ColoredBox`
    // with Flutter semantics. Indeterminate progress has no numeric value.
    if (!options.referenceOnly &&
        (n.tag == 'progress' || n.tag == 'meter') &&
        n.kids.isEmpty &&
        (n['background-image'] ?? 'none') == 'none') {
      final isProgress = n.tag == 'progress';
      final hasValAttr = n.attrs.containsKey('value') || (n.control != null && n.control!['value'] != null);
      final indeterminate = isProgress && !hasValAttr;
      double? numAttr(String key) {
        final ctrlVal = n.control?[key];
        if (ctrlVal is num) return ctrlVal.toDouble();
        return double.tryParse(n.attrs[key] ?? '');
      }

      final double frac;
      final String? meterRegion;
      if (isProgress) {
        final rawMax = numAttr('max');
        final maxVal = (rawMax != null && rawMax > 0) ? rawMax : 1.0;
        final val = (numAttr('value') ?? 0.0).clamp(0.0, maxVal);
        frac = val / maxVal;
        meterRegion = null;
      } else {
        final minVal = numAttr('min') ?? 0.0;
        final maxVal = math.max(minVal, numAttr('max') ?? math.max(minVal, 1.0));
        final val = (numAttr('value') ?? 0.0).clamp(minVal, maxVal);
        final low = (numAttr('low') ?? minVal).clamp(minVal, maxVal);
        final high = math.max(low, (numAttr('high') ?? maxVal).clamp(minVal, maxVal));
        final opt = (numAttr('optimum') ?? (minVal + maxVal) / 2).clamp(minVal, maxVal);
        frac = maxVal > minVal ? (val - minVal) / (maxVal - minVal) : 0.0;
        if (opt < low) {
          meterRegion = val <= low ? 'optimum' : (val <= high ? 'suboptimum' : 'even-less-good');
        } else if (high < opt) {
          meterRegion = high <= val ? 'optimum' : (low <= val ? 'suboptimum' : 'even-less-good');
        } else {
          meterRegion = (low <= val && val <= high) ? 'optimum' : 'suboptimum';
        }
      }
      final partStyle = n.parts?[isProgress ? 'progress-value' : 'meter-$meterRegion'];
      final trackPart = n.parts?[isProgress ? 'progress-bar' : 'meter-bar'];
      final defaultBarHex = isProgress
          ? '0xFF0075FF'
          : switch (meterRegion) {
              'suboptimum' => '0xFFF59E0B',
              'even-less-good' => '0xFFEF4444',
              _ => '0xFF4CAF50',
            };
      final barColor =
          _color(partStyle?['background-color']) ??
          _color(n['accent-color']) ??
          (isProgress ? _color(n['color']) : null) ??
          Call('Color', pos: [Lit(defaultBarHex)]);
      final trackBgRaw = trackPart?['background-color'];
      final trackBg =
          _color(trackBgRaw ?? n['background-color']) ??
          (isProgress ? Call('Color', pos: [const Lit('0x33767676')]) : null);
      final trackRadiusPx =
          parseRadiusLen(trackPart?['border-top-left-radius'] ?? n['border-top-left-radius'])?.px ??
          (isProgress ? 4.0 : 0.0);
      final cw = _bb(n, 'width', horizontal: true);
      final ch = _bb(n, 'height', horizontal: false);
      final boundedW =
          (cw != null && cw.isPx) ||
          (cw != null && cw.share != null && _display(n) == 'block' && _widthFromAbove(n, forLayout: true));
      final boundedH = ch != null && ch.isPx;
      final fs = px((n.text ?? _inheritedText(n))['font-size']) ?? 16.0;
      final defaultW = isProgress ? fs * 10 : fs * 5;
      final defaultH = fs;
      X bar = indeterminate
          ? Call(
              'LinearProgressIndicator',
              named: {
                'color': barColor,
                'backgroundColor': Call('Color', pos: [const Lit('0x00000000')]),
              },
            )
          : frac <= 0
          ? Call('SizedBox.shrink')
          : Call(
              'Align',
              named: {
                'alignment': const Lit('AlignmentDirectional.centerStart'),
                'child': Call(
                  'FractionallySizedBox',
                  named: {
                    'widthFactor': nx(double.parse(frac.toStringAsFixed(4))),
                    'heightFactor': const Lit('1'),
                    'child': Call('ColoredBox', named: {'color': barColor}),
                  },
                ),
              },
            );
      if (trackBg != null) {
        if (trackRadiusPx > 0) {
          final radX = Call(
            'BorderRadius.all',
            pos: [
              Call('Radius.circular', pos: [nx(trackRadiusPx)]),
            ],
          );
          if (frac > 0 || indeterminate) {
            bar = Call('ClipRRect', named: {'borderRadius': radX, 'child': bar});
          }
          bar = Call(
            'DecoratedBox',
            named: {
              'decoration': Call('BoxDecoration', named: {'color': trackBg, 'borderRadius': radX}),
              'child': bar,
            },
          );
        } else {
          bar = Call('ColoredBox', named: {'color': trackBg, 'child': bar});
        }
      }
      if (!boundedW || !boundedH) {
        bar = Call(
          'SizedBox',
          named: {
            if (!boundedW) 'width': nx(defaultW),
            if (!boundedH) 'height': nx(defaultH),
            'child': bar,
          },
        );
      }
      final ariaLabel = n.label?.trim();
      final labelArg = ariaLabel != null && ariaLabel.isNotEmpty ? Lit.string(ariaLabel) : null;
      return Call(
        'Semantics',
        named: {
          if (labelArg != null) 'label': labelArg,
          if (!indeterminate) 'value': Lit(str('${(frac * 100).round()}%')),
          'child': bar,
        },
        ctorConst: false,
      );
    }

    final c = n.control;
    if (c == null) return null;
    final kind = _controlKind(n);
    if (n.tag == 'input' &&
        (kind == 'checkbox' || kind == 'radio') &&
        !options.referenceOnly &&
        (n['appearance'] ?? 'auto') != 'none' &&
        !_isSrHiddenInput(n)) {
      final customAccent = _color(n['accent-color']);
      final isDefaultAccent =
          customAccent == null || customAccent.render(false) == 'const Color(0xFF0075FF)';
      final hasAccentVariant = _variesProp(n, 'accent-color');
      final isDisabled = _isDisabled(n);
      final ariaLabel = n.label?.trim();
      final labelArg = ariaLabel != null && ariaLabel.isNotEmpty ? Lit.string(ariaLabel) : null;
      final isRadio = kind == 'radio';
      Call buildControl(X stateExpr) => Call(
        isRadio ? 'HtmlRadio' : 'HtmlCheckbox',
        named: {
          if (isRadio) 'selected': stateExpr else 'checked': stateExpr,
          if (!isDefaultAccent || hasAccentVariant)
            'accentColor': customAccent ?? Call('Color', pos: [const Lit('0xFF0075FF')]),
          if (labelArg != null) 'label': labelArg,
          if (isDisabled) 'enabled': const Lit('false'),
        },
      );

      final initChecked = c['checked'] == true || n.attrs.containsKey('checked');
      final isChecked =
          n.active.any((k) => k == '${n.id}:checked' || k.endsWith(' ${n.id}:checked')) ||
          (initChecked &&
              !n.active.any((k) => k == '${n.id}:not(:checked)' || k.endsWith(' ${n.id}:not(:checked)')));
      final orig = (n.id == null ? null : _origin[n.id]) ?? n;
      final selfCheckedInStates =
          n.id != null &&
          orig.states.keys.any((k) => k.contains('${n.id}:checked') || k.contains('${n.id}:not(:checked)'));
      final inRadioGroup = isRadio &&
          n.id != null &&
          (() {
            final rname = n.attrs['name']?.trim();
            if (rname == null || rname.isEmpty) return false;
            final formId = _enclosingForm(n)?.id ?? '';
            var total = 0;
            var enabledPeers = 0;
            for (final e in _elements) {
              if (e.tag == 'input' &&
                  (e.attrs['type'] ?? '').toLowerCase() == 'radio' &&
                  e.attrs['name']?.trim() == rname &&
                  (_enclosingForm(e)?.id ?? '') == formId) {
                total++;
                if (!_isDisabled(e)) enabledPeers++;
              }
            }
            return total >= 2 && enabledPeers >= 1;
          })();
      if (options.states && !options.keys && (!isDisabled || inRadioGroup) && n.id != null && !selfCheckedInStates) {
        final flipKey = initChecked ? '${n.id}:not(:checked)' : '${n.id}:checked';
        final holder = _so(n.id!);
        _stateHolders.add(holder);
        _usesStates = true;
        return buildControl(
          Call(
            'context.stateOf',
            pos: [
              Lit.string(holder),
              Lit('$initChecked'),
              MapX([_sk(flipKey)], [Lit('${!initChecked}')]),
            ],
            ctorConst: false,
          ),
        );
      }
      return buildControl(Lit('$isChecked'));
    }
    if (n.tag == 'input' &&
        kind == 'range' &&
        !options.referenceOnly &&
        !_isDisabled(n) &&
        !_isSrHiddenInput(n)) {
      final minVal = double.tryParse(n.attrs['min'] ?? '') ?? 0.0;
      var maxVal = double.tryParse(n.attrs['max'] ?? '') ?? 100.0;
      if (maxVal <= minVal) maxVal = minVal + 100.0;
      final stepRaw = double.tryParse(n.attrs['step'] ?? '');
      final stepVal = stepRaw == null ? 1.0 : (stepRaw <= 0 ? 0.0 : stepRaw);
      final rawVal = double.tryParse('${c['value'] ?? n.attrs['value'] ?? ''}');
      final initVal = (rawVal ?? (minVal + maxVal) / 2).clamp(minVal, maxVal);
      final bgImg = n['background-image'];
      final accent =
          _color(n.parts?['slider-thumb']?['background-color']) ??
          _color(n['accent-color']) ??
          _firstGradientColor(bgImg);
      final hasGradientBg = bgImg != null && bgImg != 'none';
      final trackBg = _color(n['background-color']);
      final isNative = (n['appearance'] ?? 'auto') != 'none';
      final rawBg = n['background-color']?.trim().toLowerCase();
      final isDefaultNativeBg =
          rawBg == null ||
          rawBg == 'rgb(255, 255, 255)' ||
          rawBg == 'rgba(255, 255, 255, 1)' ||
          rawBg == '#ffffff' ||
          rawBg == '#fff' ||
          rawBg == 'white' ||
          rawBg == 'transparent' ||
          rawBg == 'rgba(0, 0, 0, 0)';
      final hasRangeVariant =
          _variesProp(n, 'appearance') ||
          _variesProp(n, 'background-color') ||
          _variesProp(n, 'background-image');
      final hasSolidCustomTrack = !isNative && !hasGradientBg && trackBg != null;
      final showTrackColor = isNative && trackBg != null && !isDefaultNativeBg;
      final rangeMeta = _formFieldMeta(n);
      return Call(
        'HtmlRangeInput',
        named: {
          if (minVal != 0) 'min': Lit(fmt(minVal)),
          if (maxVal != 100) 'max': Lit(fmt(maxVal)),
          'initialValue': Lit(fmt(initVal)),
          if (stepVal != 1) 'step': Lit(fmt(stepVal)),
          'accentColor': accent,
          'trackColor': _color(n.parts?['slider-track']?['background-color']) ?? (showTrackColor ? trackBg : null),
          if (hasRangeVariant || isNative) 'thumbSize': isNative ? const Lit('16') : const Lit('18'),
          if (hasRangeVariant || isNative || hasSolidCustomTrack)
            'solidThumb': (isNative || hasSolidCustomTrack) ? const Lit('true') : const Lit('false'),
          if (hasRangeVariant || isNative || (!hasGradientBg && trackBg == null))
            'paintTrackAtRest': (isNative || (!hasGradientBg && trackBg == null))
                ? const Lit('true')
                : const Lit('false'),
          if (hasRangeVariant || hasSolidCustomTrack)
            'paintTrackOnDrag': hasSolidCustomTrack ? const Lit('false') : const Lit('true'),
          if (rangeMeta != null) 'fieldName': Lit.string(rangeMeta.name),
          if (rangeMeta != null && rangeMeta.order != 0) 'fieldOrder': Lit('${rangeMeta.order}'),
        },
      );
    }
    if (n.tag == 'input' &&
        kind == 'file' &&
        !_isSrHiddenInput(n) &&
        !((px(n['width']) ?? 99) <= 2 && (px(n['height']) ?? 99) <= 2)) {
      final fb = n.fileButton;
      final t = n.text ?? _inheritedText(n);
      final btnStyle = fb != null
          ? <String, String>{
              ...fb.style,
              'display': 'inline-flex',
              'align-items': 'center',
              'justify-content': 'center',
              'box-sizing': 'border-box',
              'white-space': 'nowrap',
            }
          : <String, String>{
              'display': 'inline-flex',
              'align-items': 'center',
              'justify-content': 'center',
              'box-sizing': 'border-box',
              'background-color': 'rgb(239, 239, 239)',
              'border-top-width': '1px',
              'border-right-width': '1px',
              'border-bottom-width': '1px',
              'border-left-width': '1px',
              'border-top-style': 'solid',
              'border-right-style': 'solid',
              'border-bottom-style': 'solid',
              'border-left-style': 'solid',
              'border-top-color': 'rgb(118, 118, 118)',
              'border-right-color': 'rgb(118, 118, 118)',
              'border-bottom-color': 'rgb(118, 118, 118)',
              'border-left-color': 'rgb(118, 118, 118)',
              'border-top-left-radius': '2px',
              'border-top-right-radius': '2px',
              'border-bottom-right-radius': '2px',
              'border-bottom-left-radius': '2px',
              'padding-top': '1px',
              'padding-bottom': '1px',
              'padding-left': '6px',
              'padding-right': '6px',
              'margin-right': '4px',
              'white-space': 'nowrap',
            };
      final btnText = fb?.text ??
          <String, String>{
            ...t,
            'color': btnStyle['color'] ?? 'rgb(0, 0, 0)',
          };
      final btnMarginR = px(btnStyle['margin-right'] ?? '') ?? 4.0;
      btnStyle.remove('margin-right');
      btnStyle.remove('margin-left');
      btnStyle.remove('margin-top');
      btnStyle.remove('margin-bottom');
      final btnNode = Node(
        id: null,
        tag: 'button',
        name: null,
        attrs: const {},
        style: btnStyle,
        text: {
          ...btnText,
          'white-space': 'pre',
          'white-space-collapse': 'preserve',
          'text-wrap-mode': 'nowrap',
        },
        svg: null,
        parent: n,
      )..kids.add(Run(n.attrs.containsKey('multiple') ? 'Choose Files' : 'Choose File'));
      final statusNode = Node(
        id: null,
        tag: 'span',
        name: null,
        attrs: const {},
        style: const {'display': 'block'},
        text: {
          ...t,
          'line-height': '${fmt(_lineHeightPx(t))}px',
          'white-space': 'pre',
          'white-space-collapse': 'preserve',
          'text-wrap-mode': 'nowrap',
        },
        svg: null,
        parent: n,
      )..kids.add(Run('No file chosen'));
      final btnW = _box(btnNode, const Ctx(Parent.row));
      final statusW = Call(
        'Flexible',
        named: {'child': _text(statusNode, statusNode.kids)},
      );
      return Call(
        'Row',
        named: {
          'mainAxisSize': const Lit('MainAxisSize.min'),
          'crossAxisAlignment': const Lit('CrossAxisAlignment.center'),
          'children': ListX([
            btnW,
            if (btnMarginR > 0) Call('SizedBox', named: {'width': nx(btnMarginR)}),
            statusW,
          ]),
        },
      );
    }
    final area = n.tag == 'textarea';
    if (!area && n.tag != 'select' && !(n.tag == 'input' && _lineInputs.contains(kind))) return null;
    var value = '${(n.tag == 'select' ? c['selectedLabel'] : c['value']) ?? ''}';
    if (kind == 'password') value = '•' * value.length;
    // HTML §4.10.5.1.12: `<input type="date">` stores ISO YYYY-MM-DD but renders
    // in locale short form (en-US MM/DD/YYYY in Chrome).
    if (kind == 'date') {
      final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value.trim());
      if (m != null) value = '${m[2]}/${m[3]}/${m[1]}';
    }
    final placeholder = '${c['placeholder'] ?? ''}';
    final hint = value.isEmpty && placeholder.isNotEmpty;
    final t = n.text ?? _inheritedText(n);
    final ph = n.placeholder;
    final line = Node(
      id: null,
      tag: 'div',
      name: null,
      attrs: const {},
      style: const {'display': 'block'},
      text: {
        ...t,
        // `normal` as Blink takes it: the face's rounded ascent and descent.
        'line-height': '${fmt(_lineHeightPx(t))}px',
        if (!area) ...{'white-space': 'pre', 'white-space-collapse': 'preserve', 'text-wrap-mode': 'nowrap'},
        if (hint) 'color': ph?.text?['color'] ?? ph?['color'] ?? 'rgb(117, 117, 117)',
        if (const {'submit', 'button', 'reset'}.contains(kind)) 'text-align': 'center',
      },
      svg: null,
      parent: n,
    );
    // An empty one is a line tall all the same.
    line.kids.add(Run(hint ? placeholder : (value.isEmpty ? '\u{200b}' : value)));
    var text = _text(line, line.kids);
    // Skia rounds a single-line control's fractional line-height (e.g.
    // `16px * 1.4 = 22.4px` -> `22px`), causing cumulative drift across stacked
    // form fields when `height: auto`. Keep exact CSS line height via `LineBox`.
    if (!area && !options.referenceOnly) {
      final ch = _bb(n, 'height', horizontal: false);
      final ctlLh = _lineHeightPx(t);
      final alreadyLineBox = (text is Call && text.name == 'LineBox') ||
          (text is Call &&
              text.name == 'IntrinsicWidth' &&
              text.named['child'] is Call &&
              (text.named['child'] as Call).name == 'LineBox');
      if (!alreadyLineBox && (ch == null || ch.isAuto) && (ctlLh - ctlLh.roundToDouble()).abs() >= 0.15) {
        final (a, d, _, _) = _fontBox(t);
        final half = ((ctlLh - a - d) / 2).floorToDouble();
        _usesCssBox = true;
        text = Call(
          'LineBox',
          named: {
            'keepWords': const Lit('false'),
            'lineHeight': nx(double.parse(ctlLh.toStringAsFixed(4))),
            'ascent': nx(double.parse((a + half).toStringAsFixed(4))),
            'child': text,
          },
        );
      }
      // Blink renders a native calendar picker indicator on the trailing edge of
      // date/month/week/datetime-local inputs even with `appearance: none`,
      // unless suppressed by `::-webkit-calendar-picker-indicator { display: none }`.
      if (n.tag == 'input' && const {'date', 'month', 'week', 'datetime-local'}.contains(kind)) {
        final pickerPart = n.parts?['calendar-picker-indicator'];
        final hidePicker = pickerPart != null &&
            (pickerPart['display'] == 'none' ||
                pickerPart['visibility'] == 'hidden' ||
                (_opacity(pickerPart['opacity']) ?? 1.0) <= 0.01);
        final cw = _bb(n, 'width', horizontal: true);
        final mw = _bb(n, 'max-width', horizontal: true);
        final insetH = (_padding(n) + _border(n)).h;
        final ancRoomW = _ancestorRoomW(n, allowRootFloor: false, bandFloor: true);
        final double? ownW = cw == null
            ? null
            : (cw.isPx
                  ? cw.px
                  : (cw.share != null && cw.px == 0 && !cw.viewport && ancRoomW != null ? ancRoomW * cw.share! : null));
        final double? capW = mw == null || mw.keyword == 'none'
            ? null
            : (mw.isPx
                  ? mw.px
                  : (mw.share != null && mw.px == 0 && !mw.viewport && ancRoomW != null ? ancRoomW * mw.share! : null));
        double? effOuterW = ownW;
        if (capW != null) effOuterW = effOuterW == null ? capW : math.min(effOuterW, capW);
        final double? innerCapW = effOuterW != null
            ? effOuterW - insetH
            : (ancRoomW != null ? ancRoomW - insetH : null);
        final tooNarrow = innerCapW != null && innerCapW < 24.0;
        if (!hidePicker && !tooNarrow) {
          final iconColor = _color(pickerPart?['color']) ?? (c['nativeColor'] == true ? null : _color(n['color']));
          final icon = Call('HtmlDatePickerIcon', named: {'color': iconColor});
          final boundedW = _widthFromAbove(n, forLayout: true);
          text = Call('HtmlDateField', named: {if (boundedW) 'expand': const Lit('true'), 'icon': icon, 'child': text});
        }
      }
      // Blink UA stylesheet (`input::-webkit-datetime-edit-fields-wrapper`):
      // temporal picker inputs wrap their editable fields with `padding: 1px 0`
      // (+2px vertical content height when `height: auto`).
      if ((ch == null || ch.isAuto) &&
          n.tag == 'input' &&
          const {'date', 'time', 'month', 'week', 'datetime-local'}.contains(kind)) {
        text = Call(
          'Padding',
          named: {
            'padding': Call('EdgeInsets.symmetric', named: {'vertical': nx(1)}),
            'child': text,
          },
        );
      }
    }
    final editable =
        !options.referenceOnly &&
        !_isDisabled(n) &&
        !n.attrs.containsKey('readonly') &&
        (area || (n.tag == 'input' && const {'text', 'email', 'password', 'search', 'tel', 'url', 'number'}.contains(kind)));
    if (editable) {
      final align = switch (t['text-align']) {
        'center' || '-webkit-center' => 'TextAlign.center',
        'right' || 'end' || '-webkit-right' => 'TextAlign.right',
        'justify' => 'TextAlign.justify',
        _ => null,
      };
      final owned = n.id != null && options.states ? _owned[n.id] : null;
      final ownerName = n.id != null ? _so(n.id!) : null;
      X? onFocusChanged;
      if (ownerName != null && owned != null && (owned.contains('focus') || owned.contains('focus-within'))) {
        _usesStates = true;
        onFocusChanged = Fn(
          'focused',
          Call(
            'CssStates.setOwnerState',
            pos: [const Lit('context'), Lit(str(ownerName)), const Lit("'focus'"), const Lit('focused')],
            ctorConst: false,
          ),
        );
      }
      X? onEmptyChanged;
      if (ownerName != null &&
          owned != null &&
          (owned.contains('placeholder-shown') || owned.contains('not(:placeholder-shown)'))) {
        _usesStates = true;
        final neg = owned.contains('not(:placeholder-shown)');
        onEmptyChanged = Fn(
          'empty',
          Call(
            'CssStates.setOwnerState',
            pos: [
              const Lit('context'),
              Lit(str(ownerName)),
              Lit(str(neg ? 'not(:placeholder-shown)' : 'placeholder-shown')),
              Lit(neg ? '!empty' : 'empty'),
            ],
            ctorConst: false,
          ),
        );
      }
      final kbType = switch (kind) {
        'email' => 'TextInputType.emailAddress',
        'number' => 'TextInputType.number',
        'tel' => 'TextInputType.phone',
        'url' => 'TextInputType.url',
        _ => null,
      };
      final textMeta = _formFieldMeta(n);
      final textLabel = n.label?.trim();
      text = Call(
        'HtmlTextInput',
        named: {
          'restChild': text,
          if (value.isNotEmpty) 'initialValue': Lit.string(value),
          if (placeholder.isNotEmpty) 'placeholder': Lit.string(placeholder),
          'style': _textStyle(t, emoji: false, node: n),
          if (align != null) 'textAlign': Lit(align),
          if (kind == 'password') 'obscureText': const Lit('true'),
          if (area) 'multiline': const Lit('true'),
          if (kbType != null) 'keyboardType': Lit(kbType),
          if (textMeta != null) 'fieldName': Lit.string(textMeta.name),
          if (textMeta != null && textMeta.order != 0) 'fieldOrder': Lit('${textMeta.order}'),
          if (textLabel != null && textLabel.isNotEmpty) 'label': Lit.string(textLabel),
          if (onFocusChanged != null) 'onFocusChanged': onFocusChanged,
          if (onEmptyChanged != null) 'onEmptyChanged': onEmptyChanged,
        },
      );
    } else if (n.tag == 'select' &&
        !options.referenceOnly &&
        !n.attrs.containsKey('disabled') &&
        _selectOptions(n) != null) {
      final hasCustomBg = n['background-image'] != null && n['background-image'] != 'none';
      final nativeSelect = (n['appearance'] ?? 'auto') != 'none' && !hasCustomBg;
      text = Call(
        'HtmlSelectValue',
        named: {
          'restChild': text,
          'style': _textStyle(t, emoji: false, node: n),
          if (nativeSelect) 'showChevron': const Lit('true'),
        },
      );
      if (nativeSelect) {
        final h = _bb(n, 'height', horizontal: false);
        final minH = parseLen(n['min-height']);
        final autoH = (h == null || h.isAuto) && (minH == null || minH.isAuto || minH.isZero);
        text = Call(
          'Padding',
          named: {
            'padding': Call(
              'EdgeInsetsDirectional.fromSTEB',
              pos: [nx(4), nx(autoH ? 1 : 0), nx(0), nx(autoH ? 1 : 0)],
            ),
            'child': text,
          },
        );
        if (_rtl(n)) {
          text = Call(
            'Directionality',
            named: {'textDirection': const Lit('TextDirection.rtl'), 'child': text},
          );
        }
      }
    }
    // HTML §15.5.3 (single-line text/button input controls): the inner line box
    // is vertically centered inside the control's content box, carrying its
    // alphabetic baseline with it.
    if (!area && (n.tag == 'input' || (!options.referenceOnly && n.tag == 'select'))) {
      if (!options.referenceOnly) {
        final h = _bb(n, 'height', horizontal: false);
        final minH = parseLen(n['min-height']);
        if ((h == null || h.isAuto) && (minH == null || minH.isAuto || minH.isZero)) {
          return text;
        }
        if (h != null && h.isPx && h.px - (_padding(n) + _border(n)).v >= _lineHeightPx(t) - 0.01) {
          return Call(
            'Column',
            named: {
              'mainAxisAlignment': const Lit('MainAxisAlignment.center'),
              'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
              'children': ListX([text]),
            },
          );
        }
      }
      _usesCssBox = true;
      return Call(
        'FlexLine',
        named: {
          'direction': const Lit('Axis.vertical'),
          'mainAxisAlignment': const Lit('MainAxisAlignment.center'),
          'children': ListX([text]),
        },
      );
    }
    return text;
  }

  /// A control's width and height where the page leaves them `auto`,
  /// written into its style: a text field 20 characters wide (Blink's
  /// average character, the face's x-height where its OS/2 average is not
  /// used), a check box or radio 13 px square, a range 129 by 16.
  void _controlSize(Node n) {
    final kind = _controlKind(n);
    bool auto(String p) => n[p] == null || n[p] == 'auto';
    final pad = _padding(n), bor = _border(n);
    final border = n['box-sizing'] == 'border-box';
    void set(String p, double content, double extra) {
      if (auto(p)) n.setUsedSize(p, '${fmt(content + (border ? extra : 0))}px');
    }

    final dx = pad.l + pad.r + bor.l + bor.r, dy = pad.t + pad.b + bor.t + bor.b;
    if (n.tag == 'input' && (kind == 'checkbox' || kind == 'radio')) {
      set('width', 13, dx);
      set('height', 13, dy);
      return;
    }
    if (n.tag == 'input' && kind == 'range') {
      set('width', 129, dx);
      set('height', 16, dy);
      return;
    }
    // HTML §15.5.14: `<textarea>` has an intrinsic block size of `rows` lines
    // (default 2) when `height: auto`, independent of whether `width` is auto.
    if (n.tag == 'textarea' && auto('height')) {
      final t = n.text ?? _inheritedText(n);
      final rows = math.max(1, int.tryParse(n.attrs['rows'] ?? '') ?? 2);
      set('height', rows * _lineHeightPx(t), dy);
    }
    final text =
        n.tag == 'textarea' ||
        (n.tag == 'input' && const {'text', 'email', 'password', 'search', 'tel', 'url', 'number'}.contains(kind));
    if (!text || !auto('width')) return;
    // CSS Flexbox 1 §9.4 step 11: a text form control with `width: auto` in a
    // column flex container stretches across the cross axis when cross alignment
    // is `stretch`/`normal` and neither horizontal margin is `auto`. Do not lock
    // its computed width to the 20-character intrinsic default there.
    final bp = _boxParent(n);
    if (bp != null &&
        _isFlexBox(bp) &&
        (bp['flex-direction'] ?? 'row').startsWith('column') &&
        !_isAbs(n) &&
        (n['margin-left'] != 'auto') &&
        (n['margin-right'] != 'auto')) {
      final self = n['align-self'];
      final align = (self == null || self == 'auto') ? (bp['align-items'] ?? 'normal') : self;
      if (align == 'normal' || align == 'stretch') return;
    }
    final t = n.text ?? _inheritedText(n);
    final size = px(t['font-size'] ?? '') ?? 13.333;
    final face = _face(t);
    final m = face == null ? null : fontMetrics(face.file);
    final cw = m == null || m.xHeight == 0 ? (size / 2).roundToDouble() : (m.xHeight * size / m.upem).roundToDouble();
    final cols = n.tag == 'textarea'
        ? (int.tryParse(n.attrs['cols'] ?? '') ?? 20)
        : (int.tryParse(n.attrs['size'] ?? '') ?? 20);
    stats.gap('control width from the face');
    set('width', n.tag == 'textarea' ? cols * cw : cols * cw + size.roundToDouble() - cw, dx);
  }

  /// Whether a state entry or a keyframe of [n]'s animation sets [property].
  bool _changes(Node n, String property) {
    if (!options.states) return false;
    if (n.states.values.any((d) => d.style.containsKey(property))) return true;
    for (final f in _keyframesOf(n)) {
      if (f.style.containsKey(property)) return true;
    }
    return false;
  }

  List<Keyframe> _keyframesOf(Node n) {
    final name = splitCommas(n['animation-name'] ?? 'none').first.trim();
    if (name == 'none') return const [];
    return page.keyframes['$name@${n.id}'] ?? page.keyframes[name] ?? const [];
  }

  /// The identity of the first transform [n]'s states or keyframes set: each
  /// function at its neutral value (css-transforms-1 9, `none` as the
  /// identity of the other's functions).
  String? _neutral(Node n) {
    bool sets(Map<String, String> s) => _transformKeys.any(s.containsKey);
    final set = [
      _transformValue((p) => n.style[p]),
      for (final d in n.states.values)
        if (sets(d.style)) _transformValue((p) => d.style.containsKey(p) ? d.style[p] : n.style[p]),
      for (final f in _keyframesOf(n))
        if (sets(f.style)) _transformValue((p) => f.style[p] ?? n.style[p]),
    ].nonNulls.where((v) => v.trim() != 'none');
    if (set.isEmpty) return null;
    return set.first.replaceAllMapped(RegExp(r'([a-zA-Z0-9]+)\(([^()]*(?:\([^()]*\)[^()]*)*)\)'), (m) {
      final name = m[1]!;
      final count = splitCommas(m[2]!).length;
      final zero = name.startsWith('scale')
          ? '1'
          : (name.startsWith('rotate') || name.startsWith('skew') ? '0deg' : '0px');
      if (name == 'matrix') return 'matrix(1, 0, 0, 1, 0, 0)';
      return '$name(${List.filled(count, zero).join(', ')})';
    });
  }

  /// The keyframes of each animated element, a track per property: the
  /// frames that set it (the element's own value at 0 and 1 where none
  /// does), each with its easing to the next; its CssAnimation in [_anims].
  List<(String, List<_Track>)> _animations() {
    final out = <(String, List<_Track>)>[];
    for (final e in _elements) {
      final id = e.id;
      final names = splitCommas(e['animation-name'] ?? 'none').map((s) => s.trim()).toList();
      if (id == null || names.isEmpty || names.first == 'none') continue;
      final frames = page.keyframes['${names.first}@$id'] ?? page.keyframes[names.first];
      if (frames == null || frames.isEmpty) continue;
      if (names.length > 1) stats.gap('several animations on one element');
      String first(String p, String d) => splitCommas(e[p] ?? d).first.trim();
      final count = first('animation-iteration-count', '1');
      final curve = _curve(first('animation-timing-function', 'ease'));
      final ms = _ms(first('animation-duration', '0s'));
      final delay = _ms(first('animation-delay', '0s'));
      final direction = first('animation-direction', 'normal');
      final fill = first('animation-fill-mode', 'none');
      final iterations = count == 'infinite' ? -1.0 : (double.tryParse(count) ?? 1.0);
      final pausedAtRest = first('animation-play-state', 'running') == 'paused';
      final pauseKeys = <String>[];
      final resumeKeys = <String>[];
      for (final se in e.states.entries) {
        final ps = se.value.style['animation-play-state'];
        if (ps == null) continue;
        final psFirst = splitCommas(ps).first.trim();
        if (psFirst == 'paused') pauseKeys.add(se.key);
        if (psFirst == 'running') resumeKeys.add(se.key);
      }
      _animSpecs['anim:$id'] = _AnimSpec(
        animKey: 'anim:$id',
        source: e,
        ownerName: _so(id),
        ms: ms,
        delay: delay,
        iterations: iterations,
        direction: direction,
        fill: fill,
        curve: curve,
        pausedAtRest: pausedAtRest,
        pauseKeys: pauseKeys,
        resumeKeys: resumeKeys,
      );
      _anims['anim:$id'] = [
        'CssAnimation(',
        'ms: $ms, ',
        'delay: $delay, ',
        if (count != '1') 'iterations: ${count == 'infinite' ? '-1' : fmt(iterations)}, ',
        if (direction != 'normal') "direction: '$direction', ",
        if (fill != 'none') "fill: '$fill', ",
        if (curve != 'Curves.ease') 'curve: $curve, ',
        ')',
      ].join();
      final sorted = [...frames]..sort((a, b) => a.offset.compareTo(b.offset));
      final props = {for (final f in sorted) ...f.style.keys};
      final tracks = <_Track>[];
      for (final p in props) {
        final at = [
          for (final f in sorted)
            if (f.style.containsKey(p)) (f.offset, <String, String>{p: f.style[p]!}, f.easing),
        ];
        if (at.first.$1 > 0) at.insert(0, (0, const <String, String>{}, null));
        if (at.last.$1 < 1) at.add((1, const <String, String>{}, null));
        tracks.add(_Track(p, at));
      }
      out.add((id, tracks));
    }
    return out;
  }

  /// The page with each state key on and at each animation frame, merged
  /// into the tree: a value one of them changes is an `sv` (or `kv`)
  /// where it is, an element one of them shows or hides an `if`.
  final _clock = Stopwatch();

  void _mergeVariants(List<int> bands) {
    if (!options.states) return;
    final keys = _stateKeys();
    final anims = _animations();
    if (keys.isEmpty && anims.isEmpty) return;
    final groups = <_Group>[];
    final trees = <X>[_tree!];
    _clock.reset();
    _clock.start();
    // A combined key applies its component overlays wherever it has no
    // explicit entry. Keep one more reference tree for the component with
    // the most repeated work (typically the page-wide dark scheme).
    final component = _sharedComponent(keys, page.stateIndex);
    _LoweringCache? shared;
    // Pre-scan exact element IDs touched by every state key (including ranges &
    // placeholders) and precompute per-band projected base pages ONCE so each
    // state key only overlays its ~2-5 affected nodes instead of re-projecting
    // the entire DOM across all bands.
    final exactIdsByStateKey = <String, Set<String>>{};
    for (final n in _elements) {
      final id = n.id;
      if (id == null) continue;
      for (final sk in n.states.keys) {
        (exactIdsByStateKey[sk] ??= {}).add(id);
      }
      for (final r in n.ranges) {
        for (final sk in r.states.keys) {
          (exactIdsByStateKey[sk] ??= {}).add(id);
        }
      }
      if (n.placeholder case final ph?) {
        for (final sk in ph.states.keys) {
          (exactIdsByStateKey[sk] ??= {}).add(id);
        }
        for (final r in ph.ranges) {
          for (final sk in r.states.keys) {
            (exactIdsByStateKey[sk] ??= {}).add(id);
          }
        }
      }
    }

    Map<String, Node> indexById(Page p) => {
      for (final n in p.elements)
        if (n.id != null) n.id!: n,
    };

    final baseOtherBands = _otherBandPages(page, bands);
    final baseBandById = <int, Map<String, Node>>{
      -1: _byId,
      for (final e in baseOtherBands.entries) e.key: indexById(e.value),
    };
    Page? sharedBasePage;
    Map<int, Page>? sharedOtherBands;
    final prefixCaches = <String, _LoweringCache>{};
    final prefixBasePages = <String, Page>{};
    final prefixOtherBands = <String, Map<int, Page>>{};
    final prefixRevealers = <String>{};

    Set<String> deltaIdsFor(String key, {String? skipPart}) {
      final out = <String>{};
      void addKey(String k) {
        if (exactIdsByStateKey[k] case final ids?) out.addAll(ids);
      }

      addKey(key);
      final parts = key.split(' ');
      final dark = parts.first == 'scheme:dark';
      for (final part in parts) {
        if (skipPart != null && part == skipPart) continue;
        addKey(part);
        if (dark && part != 'scheme:dark') addKey('scheme:dark $part');
        final at = part.indexOf(':');
        if (at > 0 && !part.startsWith('scheme:')) {
          final owner = part.substring(0, at);
          for (final a in _statesOf(part.substring(at + 1))) {
            final ak = '$owner:$a';
            addKey(ak);
            if (dark) addKey('scheme:dark $ak');
          }
        }
      }
      if (dark && skipPart != 'scheme:dark') {
        final chain = parts.sublist(1).join(' ');
        if (chain.isNotEmpty) addKey(chain);
      }
      return out;
    }

    // For any state key whose affected elements all live inside an ancestor that
    // is `display: none` at rest (e.g. a switch or hover state inside a hidden
    // tab panel or closed popover), pair it with the key(s) that reveal that
    // ancestor so its descendants are actually lowered when active.
    if (!options.keys) {
      final keySet = keys.toSet();
      final revealersOf = <Node, List<String>>{};
      for (final el in _elements) {
        if (_display(el) != 'none') continue;
        final revs = <String>[];
        for (final entry in el.states.entries) {
          final d = entry.value.style['display'];
          if (d != null && d != 'none' && !entry.key.contains(' ') && entry.key != 'scheme:dark') {
            revs.add(entry.key);
          }
        }
        if (revs.isNotEmpty) revealersOf[el] = revs;
      }
      final revUseCount = <String, int>{};
      if (revealersOf.isNotEmpty) {
        for (final k in keys.toList()) {
          if (k == 'scheme:dark' || k.contains(' ')) continue;
          if (k.contains(':disabled') ||
              k.contains(':focus-visible') ||
              k.contains(':focus-within') ||
              k.endsWith(':focus')) {
            continue;
          }
          final ids = page.stateIndex[k];
          if (ids == null || ids.isEmpty) continue;
          Set<String>? commonRevealers;
          var allHidden = true;
          for (final id in ids) {
            final node = _byId[id];
            if (node == null) continue;
            final nodeRevs = <String>{};
            var hiddenAncestor = false;
            for (var p = node.parent; p != null; p = p.parent) {
              if (_display(p) == 'none') {
                hiddenAncestor = true;
                if (revealersOf[p] case final rs?) nodeRevs.addAll(rs);
              }
            }
            if (!hiddenAncestor) {
              allHidden = false;
              break;
            }
            commonRevealers = commonRevealers == null ? nodeRevs : commonRevealers.intersection(nodeRevs);
          }
          if (allHidden && commonRevealers != null && commonRevealers.isNotEmpty) {
            for (final rev in commonRevealers) {
              if (rev == k) continue;
              final combined = '$rev $k';
              if (keySet.add(combined)) {
                keys.add(combined);
                revUseCount[rev] = (revUseCount[rev] ?? 0) + 1;
              }
            }
          }
        }
      }
      for (final e in revUseCount.entries) {
        if (e.value >= 2 && e.key != component) prefixRevealers.add(e.key);
      }
    }

    // atWidth, inState and atFrame use projected nodes. If projection changes
    // token hints, use a projected reference at the original width too. Under
    // sourceOnly token hints are unused, so the pristine base cache is reused
    // directly without polluting every later key with local dirty IDs.
    var needsProjectedBase = !tokens.sourceOnly && _elements.any((n) => n.vars.isNotEmpty);
    final local = needsProjectedBase ? _smallestLocalState(keys, component) : null;
    Set<String> projectedBaseDirtyIds = const {};
    final svgRefs = _svgRefTargets();
    final variantTableBoxIds = <String>{};
    if (_emittedTableBoxIds.isNotEmpty) {
      _forceTableBoxIds = {..._forceTableBoxIds, ..._emittedTableBoxIds};
      _bandCaches?.forceTableBoxIds.addAll(_emittedTableBoxIds);
    }

    X? tryPatchBand(
      String key,
      int bandWidth,
      _BoxCache? reuse,
      Map<String, Node> bandBaseById,
      Set<String> effHints,
      X? expectedTextBase, {
      ({
        Set<String> patchedIds,
        Set<String> flexLine,
        Set<String> plainFlex,
        Set<String> tracks,
        Set<String> plainGrid,
        Set<String> tableBox,
        Set<String> plainTable,
      })?
      kinds,
    }) {
      if (!tokens.sourceOnly || reuse == null || reuse.rootTree == null || !reuse.indexed || reuse.reference._hasFloats) {
        return null;
      }
      if (!identical(reuse.reference._textBase, expectedTextBase)) return null;
      final ref = reuse.reference;
      final changedIds = <String>{};
      final patchTargets = <String, Node>{};
      final dirtyDescIds = <String>{};
      for (final id in effHints) {
        final old = ref._byId[id];
        if (old == null) return null;
        final baseNode = bandBaseById[id] ?? old;
        if (baseNode.hasContentChange(key, bandWidth)) return null;
        final nextSelf = old.overlaySelfOnBand(key, bandWidth, old.parent, bandBaseById);
        final same =
            _BoxCache._mapsEqual(old.style, nextSelf.style) &&
            _BoxCache._mapsEqual(old.text, nextSelf.text) &&
            _BoxCache._mapsEqual(old.attrs, nextSelf.attrs) &&
            _BoxCache._mapsEqual(old.vars, nextSelf.vars) &&
            old.svg == nextSelf.svg &&
            old.control == nextSelf.control &&
            old.parts == nextSelf.parts &&
            _BoxCache._mapsEqual(old.placeholder?.style, nextSelf.placeholder?.style) &&
            _BoxCache._mapsEqual(old.placeholder?.text, nextSelf.placeholder?.text);
        if (same) continue;
        // Any change on a node that remains inside a `display: none` subtree
        // both before and after this state has zero effect on the lowered tree.
        if (old.tag != 'html' && old.tag != 'body' && old.tag != 'svg' && old['float'] == nextSelf['float']) {
          var stillHidden = false;
          for (Node? a = old; a != null; a = a.parent) {
            if (ref._display(a) != 'none') continue;
            final nextDisp = identical(a, old)
                ? (nextSelf['display'] ?? ref._display(old))
                : (a.id != null && effHints.contains(a.id)
                      ? (a.overlaySelfOnBand(key, bandWidth, a.parent, bandBaseById)['display'] ?? ref._display(a))
                      : 'none');
            if (nextDisp == 'none') {
              stillHidden = true;
              break;
            }
          }
          if (stillHidden) continue;
        }
        final match = reuse.localPatchTarget(old, nextSelf);
        if (match == null) return null;
        changedIds.add(id);
        patchTargets[id] = match.target;
        if (match.dirtyDescendants) dirtyDescIds.add(id);
      }
      if (changedIds.isEmpty) {
        return reuse.rootTree!;
      }

      // Resolve each changed node to its enclosing lowered `_box` host:
      // pseudo-elements (`::before`/`::after`), inline text spans, and flex
      // shadow-lift candidates promote up to the nearest ancestor with a live
      // `_box` entry.
      final promotedIds = <String>{};
      for (final id in changedIds) {
        Node? cur = patchTargets[id] ?? ref._byId[id];
        if (cur?.pseudo != null) cur = cur!.parent;
        while (cur != null) {
          final cid = cur.id;
          if (cid != null && cur.tag != 'html' && cur.tag != 'body') {
            final entries = reuse.boxEntriesById[cid];
            if (entries != null &&
                entries.isNotEmpty &&
                entries.every(
                  (saved) =>
                      saved.boxCtx != null &&
                      (identical(saved.tree, reuse.rootTree) || reuse.parentMap.containsKey(saved.tree)),
                )) {
              promotedIds.add(cid);
              break;
            }
          }
          cur = cur.parent;
        }
        if (cur == null) return null;
      }
      final patchRoots = <String>[];
      for (final id in promotedIds) {
        var hasAnc = false;
        for (var p = ref._byId[id]?.parent; p != null; p = p.parent) {
          if (p.id != null && promotedIds.contains(p.id)) {
            hasAnc = true;
            break;
          }
        }
        if (!hasAnc) patchRoots.add(id);
      }

      final rootEntries = <(String, List<_SavedBox>)>[
        for (final rid in patchRoots) (rid, reuse.boxEntriesById[rid]!),
      ];

      // Build dirty set covering changedIds, any dirty-descendant subtrees, and
      // their ancestors up to each patch root.
      final dirtyIds = <String>{...changedIds, ...promotedIds};
      void addDesc(Node n) {
        if (n.id case final nid?) dirtyIds.add(nid);
        for (final k in n.kids) {
          if (k is Node) addDesc(k);
        }
      }

      for (final id in dirtyDescIds) {
        if (ref._byId[id] case final n?) addDesc(n);
      }
      for (final id in changedIds) {
        for (var p = ref._byId[id]?.parent; p != null; p = p.parent) {
          if (p.id case final pid?) {
            dirtyIds.add(pid);
            if (patchRoots.contains(pid)) break;
          }
        }
      }

      final replacements = Map<X, X>.identity();
      final patchedAllIds = <String>{};
      final patchFlexLine = <String>{};
      final patchPlainFlex = <String>{};
      final patchTracks = <String>{};
      final patchPlainGrid = <String>{};
      final patchTableBox = <String>{};
      final patchPlainTable = <String>{};
      final wasVp = (mathViewportWidth, mathViewportHeight);
      mathViewportWidth = ref.page.width;
      mathViewportHeight = ref.page.height;
      try {
        for (final (rid, entries) in rootEntries) {
          final oldRoot = ref._byId[rid]!;
          final patchedSubtree = oldRoot.overlaySubtreeOnBand(key, bandWidth, oldRoot.parent, bandBaseById, effHints);
          final patchedById = <String, Node>{};
          final oldToNew = Map<Node, Node>.identity();
          final orderPatch = Map<Node, int>.identity();
          void pairSub(Node o, Node n) {
            oldToNew[o] = n;
            orderPatch[n] = ref._orderOf(o);
            if (n.id case final nid?) patchedById[nid] = n;
            var oi = 0, ni = 0;
            while (oi < o.kids.length && ni < n.kids.length) {
              while (oi < o.kids.length && o.kids[oi] is! Node) {
                oi++;
              }
              while (ni < n.kids.length && n.kids[ni] is! Node) {
                ni++;
              }
              if (oi < o.kids.length && ni < n.kids.length) {
                pairSub(o.kids[oi++] as Node, n.kids[ni++] as Node);
              }
            }
          }

          pairSub(oldRoot, patchedSubtree);
          final patcher = Emitter._forPatch(ref, patchedById, dirtyIds, oldToNew: oldToNew, orderPatch: orderPatch);
          final parent = oldRoot.parent;
          final swapIdx = parent == null ? -1 : parent.kids.indexOf(oldRoot);
          if (parent != null && swapIdx >= 0) parent.kids[swapIdx] = patchedSubtree;
          try {
            for (final saved in entries) {
              _Flow._nestedFlows[patchedSubtree] = saved.boxNestedFlow;
              _Flex._lifts[patchedSubtree] = saved.boxLifted;
              _Positioned._inParentLayout[patchedSubtree] = saved.boxInParentLayout;
              patcher._textBase = saved.boxTextBase;
              patcher._restoreSlots(patchedSubtree, saved.boxSlots);
              replacements[saved.tree] = patcher._buildBox(patchedSubtree, saved.boxCtx!, saved.boxFrame);
            }
          } finally {
            if (parent != null && swapIdx >= 0) parent.kids[swapIdx] = oldRoot;
          }
          _usesCssBox |= patcher._usesCssBox;
          _usesPictures |= patcher._usesPictures;
          usesTabBar |= patcher.usesTabBar;
          _usesUi |= patcher._usesUi;
          pictureIds.addAll(patcher.pictureIds);
          variantTableBoxIds.addAll(patcher._emittedTableBoxIds);
          if (kinds != null) {
            patchedAllIds.addAll(patchedById.keys);
            patchFlexLine.addAll(patcher._emittedFlexLineIds);
            patchPlainFlex.addAll(patcher._emittedPlainFlexIds);
            patchTracks.addAll(patcher._emittedTracksIds);
            patchPlainGrid.addAll(patcher._emittedPlainGridIds);
            patchTableBox.addAll(patcher._emittedTableBoxIds);
            patchPlainTable.addAll(patcher._emittedPlainTableIds);
          }
        }
      } finally {
        mathViewportWidth = wasVp.$1;
        mathViewportHeight = wasVp.$2;
      }
      if (kinds != null && patchedAllIds.isNotEmpty) {
        kinds.patchedIds.addAll(patchedAllIds);
        kinds.flexLine.addAll(patchFlexLine);
        kinds.plainFlex.addAll(patchPlainFlex);
        kinds.tracks.addAll(patchTracks);
        kinds.plainGrid.addAll(patchPlainGrid);
        kinds.tableBox.addAll(patchTableBox);
        kinds.plainTable.addAll(patchPlainTable);
      }
      return reuse.patchTree(replacements);
    }

    X? tryPatchFrameBand(
      String targetId,
      Map<String, String> frameStyle,
      _BoxCache? reuse, {
      ({
        Set<String> flexLine,
        Set<String> plainFlex,
        Set<String> tracks,
        Set<String> plainGrid,
        Set<String> tableBox,
        Set<String> plainTable,
      })?
      kinds,
    }) {
      if (!tokens.sourceOnly || reuse == null || reuse.rootTree == null || !reuse.indexed || reuse.reference._hasFloats) {
        return null;
      }
      final ref = reuse.reference;
      final old = ref._byId[targetId];
      if (old == null) return null;
      if (old.tag != 'html' &&
          old.tag != 'body' &&
          old.tag != 'svg' &&
          (frameStyle['float'] == null || frameStyle['float'] == old['float'])) {
        final parentHidden = old.parent != null && ref._hidden(old.parent!);
        final selfStillHidden = ref._display(old) == 'none' && (frameStyle['display'] ?? 'none') == 'none';
        if (parentHidden || selfStillHidden) {
          if (kinds != null) {
            kinds.flexLine.addAll(ref._emittedFlexLineIds);
            kinds.plainFlex.addAll(ref._emittedPlainFlexIds);
            kinds.tracks.addAll(ref._emittedTracksIds);
            kinds.plainGrid.addAll(ref._emittedPlainGridIds);
            kinds.tableBox.addAll(ref._emittedTableBoxIds);
            kinds.plainTable.addAll(ref._emittedPlainTableIds);
          }
          return reuse.rootTree!;
        }
      }
      final nextSelf =
          Node(
              id: old.id,
              tag: old.tag,
              name: old.name,
              attrs: old.attrs,
              style: {...old.style, ...frameStyle},
              vars: old.vars,
              logicalStyle: old.logicalStyle,
              uaProperties: old.uaProperties,
              text: old.text,
              svg: old.svg,
              parent: old.parent,
              ranges: old.ranges,
              states: old.states,
              starting: old.starting,
              control: old.control,
              hookAttrs: old.hookAttrs,
              natural: old.natural,
              slotExpr: old.slotExpr,
              slotLoop: old.slotLoop,
              hostSlot: old.hostSlot,
              hostRepeat: old.hostRepeat,
              hostHook: old.hostHook,
              parts: old.parts,
              originalTag: old.originalTag,
              accessibleName: old.accessibleName,
              accessibleDescription: old.accessibleDescription,
              interactive: old.interactive,
            )
            ..pseudo = old.pseudo
            ..active = old.active
            ..frame = frameStyle
            ..placeholder = old.placeholder;
      final match = reuse.localPatchTarget(old, nextSelf);
      if (match == null) return null;
      final target = match.target;
      Node? cur = target.pseudo != null ? target.parent : target;
      String? patchRootId;
      List<_SavedBox>? entries;
      while (cur != null) {
        final cid = cur.id;
        if (cid != null && cur.tag != 'html' && cur.tag != 'body') {
          final cand = reuse.boxEntriesById[cid];
          if (cand != null &&
              cand.isNotEmpty &&
              cand.every(
                (saved) =>
                    saved.boxCtx != null &&
                    (identical(saved.tree, reuse.rootTree) || reuse.parentMap.containsKey(saved.tree)),
              )) {
            patchRootId = cid;
            entries = cand;
            break;
          }
        }
        cur = cur.parent;
      }
      if (patchRootId == null || entries == null) return null;
      final oldRoot = ref._byId[patchRootId]!;
      final patchedSubtree = oldRoot.atFrame(targetId, frameStyle, oldRoot.parent);
      final patchedById = <String, Node>{};
      final oldToNew = Map<Node, Node>.identity();
      final orderPatch = Map<Node, int>.identity();
      void pairSub(Node o, Node n) {
        oldToNew[o] = n;
        orderPatch[n] = ref._orderOf(o);
        if (n.id case final nid?) patchedById[nid] = n;
        var oi = 0, ni = 0;
        while (oi < o.kids.length && ni < n.kids.length) {
          while (oi < o.kids.length && o.kids[oi] is! Node) {
            oi++;
          }
          while (ni < n.kids.length && n.kids[ni] is! Node) {
            ni++;
          }
          if (oi < o.kids.length && ni < n.kids.length) {
            pairSub(o.kids[oi++] as Node, n.kids[ni++] as Node);
          }
        }
      }

      pairSub(oldRoot, patchedSubtree);
      final dirtyIds = <String>{targetId, patchRootId};
      if (match.dirtyDescendants) {
        void addDesc(Node n) {
          if (n.id case final nid?) dirtyIds.add(nid);
          for (final k in n.kids) {
            if (k is Node) addDesc(k);
          }
        }

        addDesc(old);
      }
      for (var p = old.parent; p != null; p = p.parent) {
        if (p.id case final pid?) {
          dirtyIds.add(pid);
          if (pid == patchRootId) break;
        }
      }
      final patcher = Emitter._forPatch(ref, patchedById, dirtyIds, oldToNew: oldToNew, orderPatch: orderPatch);
      final replacements = Map<X, X>.identity();
      final wasVp = (mathViewportWidth, mathViewportHeight);
      mathViewportWidth = ref.page.width;
      mathViewportHeight = ref.page.height;
      final parent = oldRoot.parent;
      final swapIdx = parent == null ? -1 : parent.kids.indexOf(oldRoot);
      if (parent != null && swapIdx >= 0) parent.kids[swapIdx] = patchedSubtree;
      try {
        for (final saved in entries) {
          _Flow._nestedFlows[patchedSubtree] = saved.boxNestedFlow;
          _Flex._lifts[patchedSubtree] = saved.boxLifted;
          _Positioned._inParentLayout[patchedSubtree] = saved.boxInParentLayout;
          patcher._textBase = saved.boxTextBase;
          patcher._restoreSlots(patchedSubtree, saved.boxSlots);
          replacements[saved.tree] = patcher._buildBox(patchedSubtree, saved.boxCtx!, saved.boxFrame);
        }
      } finally {
        if (parent != null && swapIdx >= 0) parent.kids[swapIdx] = oldRoot;
        mathViewportWidth = wasVp.$1;
        mathViewportHeight = wasVp.$2;
      }
      _usesCssBox |= patcher._usesCssBox;
      _usesPictures |= patcher._usesPictures;
      usesTabBar |= patcher.usesTabBar;
      _usesUi |= patcher._usesUi;
      pictureIds.addAll(patcher.pictureIds);
      variantTableBoxIds.addAll(patcher._emittedTableBoxIds);
      if (kinds != null) {
        for (final id in ref._emittedFlexLineIds) {
          if (!patchedById.containsKey(id)) kinds.flexLine.add(id);
        }
        for (final id in ref._emittedPlainFlexIds) {
          if (!patchedById.containsKey(id)) kinds.plainFlex.add(id);
        }
        for (final id in ref._emittedTracksIds) {
          if (!patchedById.containsKey(id)) kinds.tracks.add(id);
        }
        for (final id in ref._emittedPlainGridIds) {
          if (!patchedById.containsKey(id)) kinds.plainGrid.add(id);
        }
        for (final id in ref._emittedTableBoxIds) {
          if (!patchedById.containsKey(id)) kinds.tableBox.add(id);
        }
        for (final id in ref._emittedPlainTableIds) {
          if (!patchedById.containsKey(id)) kinds.plainTable.add(id);
        }
        kinds.flexLine.addAll(patcher._emittedFlexLineIds);
        kinds.plainFlex.addAll(patcher._emittedPlainFlexIds);
        kinds.tracks.addAll(patcher._emittedTracksIds);
        kinds.plainGrid.addAll(patcher._emittedPlainGridIds);
        kinds.tableBox.addAll(patcher._emittedTableBoxIds);
        kinds.plainTable.addAll(patcher._emittedPlainTableIds);
      }
      return reuse.patchTree(replacements);
    }

    X lowerSingleBandFallback(
      Page bp,
      _LoweringCache? cache,
      _BoxCache? previous,
      Set<String>? effHints,
      Call? expectedTextBase,
      bool hasSvgDefChange, {
      ({
        Set<String> patchedIds,
        Set<String> flexLine,
        Set<String> plainFlex,
        Set<String> tracks,
        Set<String> plainGrid,
        Set<String> tableBox,
        Set<String> plainTable,
      })?
      kinds,
    }) {
      final v = Emitter(
        bp,
        tokens,
        options: options,
        svgs: _svgs,
        origin: _origin,
        screenVars: screenVars,
        hintDirtyIds: effHints,
        rasterFiles: _rasterFiles,
        svgFiles: _svgFiles,
        pictureFiles: _pictureFiles,
        labelForIds: _labelForIds,
      )
        .._svgRefCache = hasSvgDefChange ? null : svgRefs
        .._bandCaches = cache
        .._reuseBoxes = previous
        .._recordBoxes = null
        .._textBase = expectedTextBase
        .._cascadePlan = _cascadePlan
        .._forceFlexLineIds = cache?.forceFlexLineIds ?? _forceFlexLineIds
        .._forceTracksIds = cache?.forceTracksIds ?? _forceTracksIds
        .._forceTableBoxIds = cache?.forceTableBoxIds ?? _forceTableBoxIds
        .._lowerTree();
      _usesCssBox |= v._usesCssBox;
      _usesPictures |= v._usesPictures;
      usesTabBar |= v.usesTabBar;
      _usesUi |= v._usesUi;
      _usesStates |= v._usesStates;
      pictureIds.addAll(v.pictureIds);
      if (kinds != null) {
        kinds.flexLine.addAll(v._emittedFlexLineIds);
        kinds.plainFlex.addAll(v._emittedPlainFlexIds);
        kinds.tracks.addAll(v._emittedTracksIds);
        kinds.plainGrid.addAll(v._emittedPlainGridIds);
        kinds.tableBox.addAll(v._emittedTableBoxIds);
        kinds.plainTable.addAll(v._emittedPlainTableIds);
      }
      variantTableBoxIds.addAll(v._emittedTableBoxIds);
      return v._tree!;
    }

    X lowered(
      Page p, {
      String? key,
      Map<int, Page>? bandPages,
      Set<String>? hintIds,
      String? prefixKey,
    }) {
      final captureShared = key != null && key == component;
      final capturePrefix = key != null && !captureShared && prefixRevealers.contains(key);
      if (captureShared) {
        shared = _LoweringCache(_owned, this)
          ..forceFlexLineIds.addAll(_bandCaches?.forceFlexLineIds ?? _forceFlexLineIds)
          ..forceTracksIds.addAll(_bandCaches?.forceTracksIds ?? _forceTracksIds)
          ..forceTableBoxIds.addAll(_bandCaches?.forceTableBoxIds ?? _forceTableBoxIds);
      }
      if (capturePrefix) {
        prefixCaches[key] = _LoweringCache(_owned, this)
          ..forceFlexLineIds.addAll(_bandCaches?.forceFlexLineIds ?? _forceFlexLineIds)
          ..forceTracksIds.addAll(_bandCaches?.forceTracksIds ?? _forceTracksIds)
          ..forceTableBoxIds.addAll(_bandCaches?.forceTableBoxIds ?? _forceTableBoxIds);
      }
      final useShared = !capturePrefix && component != null && (key?.split(' ').contains(component) ?? false);
      final _LoweringCache? cache;
      final _BoxCache? previous;
      if (captureShared) {
        cache = shared;
        previous = _bandCaches?.bands[p.width];
      } else if (capturePrefix) {
        cache = prefixCaches[key];
        previous = _bandCaches?.bands[p.width];
      } else if (prefixKey != null && prefixCaches[prefixKey] != null) {
        cache = prefixCaches[prefixKey];
        previous = cache!.bands[p.width];
      } else {
        cache = useShared ? shared ?? _bandCaches : _bandCaches;
        previous = cache?.bands[p.width];
      }
      final projectBase =
          !captureShared &&
          !capturePrefix &&
          prefixKey == null &&
          (key != null && key == local ||
              needsProjectedBase && !useShared && (key == null || !key.startsWith('scheme:') && !key.contains(' ')));
      if (projectBase) {
        needsProjectedBase = false;
        if (key != null) projectedBaseDirtyIds = deltaIdsFor(key);
      }
      final record = captureShared || capturePrefix || projectBase ? _BoxCache() : null;
      if (record != null) cache!.bands[p.width] = record;
      final pages = bandPages ?? _otherBandPages(p, bands);
      if (captureShared) {
        sharedBasePage = p;
        sharedOtherBands = pages;
      } else if (capturePrefix) {
        prefixBasePages[key] = p;
        prefixOtherBands[key] = pages;
      }
      final effHints = captureShared || capturePrefix || projectBase || hintIds == null
          ? null
          : (!useShared && prefixKey == null && projectedBaseDirtyIds.isNotEmpty
                ? {...hintIds, ...projectedBaseDirtyIds}
                : hintIds);
      final isDarkKey = key != null && (key == 'scheme:dark' || key.split(' ').contains('scheme:dark'));
      final hasSvgDefChange =
          effHints == null ||
          effHints.any((id) {
            final orig = _byId[id];
            return orig != null &&
                orig.states.values.any((d) => d.svg != null && (d.svg!.contains('<symbol') || d.svg!.contains('<defs')));
          });
      final v = Emitter(
        p,
        tokens,
        options: options,
        svgs: _svgs,
        origin: _origin,
        screenVars: screenVars,
        hintDirtyIds: effHints,
        rasterFiles: _rasterFiles,
        svgFiles: _svgFiles,
        pictureFiles: _pictureFiles,
        labelForIds: _labelForIds,
      )
        .._svgRefCache = hasSvgDefChange ? null : svgRefs
        .._bandCaches = cache
        .._reuseBoxes = previous
        .._recordBoxes = record
        .._textBase = (isDarkKey ? _textBaseDark : null) ?? _textBase
        .._cascadePlan = _cascadePlan
        .._forceFlexLineIds = cache?.forceFlexLineIds ?? _forceFlexLineIds
        .._forceTracksIds = cache?.forceTracksIds ?? _forceTracksIds
        .._forceTableBoxIds = cache?.forceTableBoxIds ?? _forceTableBoxIds
        .._lowerTree();
      if (bands.length > 1) {
        v._mergeBands(bands, pages, effHints);
      }
      variantTableBoxIds.addAll(v._emittedTableBoxIds);
      variantTableBoxIds.addAll(v._forceTableBoxIds);
      _usesCssBox |= v._usesCssBox;
      _usesPictures |= v._usesPictures;
      usesTabBar |= v.usesTabBar;
      _usesUi |= v._usesUi;
      _usesStates |= v._usesStates;
      pictureIds.addAll(v.pictureIds);
      return v._tree!;
    }

    // HTML radio groups: when a node hides on `initId:not(:checked)`
    // (`display: none`) and a sibling radio `otherId` in the same `name` group
    // doesn't explicitly override it, checking `otherId` unchecks `initId`, so
    // propagate `display: none` to `otherId:checked` (matching h2f/reader).
    final radiosByName = <String, List<Node>>{};
    for (final n in _elements) {
      if (n.tag == 'input' && n.attrs['type']?.toLowerCase() == 'radio' && n.id != null) {
        final name = n.attrs['name'];
        if (name != null && name.isNotEmpty) {
          (radiosByName[name] ??= []).add(n);
        }
      }
    }
    for (final members in radiosByName.values) {
      if (members.length < 2) continue;
      String? initCheckedId;
      for (final m in members) {
        if (m.attrs.containsKey('checked')) initCheckedId = m.id;
      }
      if (initCheckedId == null) continue;
      final neg = '$initCheckedId:not(:checked)';
      final hideIds = exactIdsByStateKey[neg];
      if (hideIds == null || hideIds.isEmpty) continue;
      for (final id in hideIds.toList()) {
        final node = _byId[id];
        final negDiff = node?.states[neg];
        if (node == null || negDiff == null || negDiff.style['display'] != 'none') continue;
        for (final m in members) {
          if (m.id == initCheckedId) continue;
          final sibKey = '${m.id}:checked';
          if (!node.states.containsKey(sibKey)) {
            node.states[sibKey] = negDiff;
            (exactIdsByStateKey[sibKey] ??= {}).add(id);
          }
        }
      }
    }

    // Reuse the merged tree whenever every band resolves to its exact base tree.
    X? sharedMergedTree;
    final prefixMergedTrees = <String, X>{};

    for (final k in keys) {
      final isCapture = k == component || prefixRevealers.contains(k);
      final parts = k.contains(' ') ? k.split(' ') : const <String>[];
      final useShared = !isCapture && component != null && parts.contains(component) && sharedBasePage != null;
      final prefixKey = !isCapture && !useShared && parts.length == 2 && prefixBasePages.containsKey(parts.first)
          ? parts.first
          : null;
      final isProject =
          !isCapture &&
          prefixKey == null &&
          (k == local || (needsProjectedBase && !useShared && !k.startsWith('scheme:') && !k.contains(' ')));
      if (isCapture || isProject) {
        final t = lowered(page.inState(k), key: k);
        if (k == component) sharedMergedTree = t;
        if (prefixRevealers.contains(k)) prefixMergedTrees[k] = t;
        trees.add(t);
      } else {
        final skipPart = useShared ? component : prefixKey;
        final delta = deltaIdsFor(k, skipPart: skipPart);
        final refBase = useShared
            ? sharedBasePage!
            : (prefixKey != null ? prefixBasePages[prefixKey]! : page);
        final refBands = useShared
            ? sharedOtherBands!
            : (prefixKey != null ? prefixOtherBands[prefixKey]! : baseOtherBands);
        final refMergedTree = useShared
            ? sharedMergedTree
            : (prefixKey != null ? prefixMergedTrees[prefixKey] : trees.first);
        final cache = prefixKey != null && prefixCaches[prefixKey] != null
            ? prefixCaches[prefixKey]!
            : (useShared ? (shared ?? _bandCaches) : _bandCaches);
        final effHints = (!useShared && prefixKey == null && projectedBaseDirtyIds.isNotEmpty)
            ? {...delta, ...projectedBaseDirtyIds}
            : delta;
        final isDarkKey = k == 'scheme:dark' || k.split(' ').contains('scheme:dark');
        final expectedTextBase = (isDarkKey ? _textBaseDark : null) ?? _textBase;
        final hasSvgDefChange = effHints.any((id) {
          final orig = _byId[id];
          return orig != null &&
              orig.states.values.any((d) => d.svg != null && (d.svg!.contains('<symbol') || d.svg!.contains('<defs')));
        });

        X? patchedMerged;
        if (!hasSvgDefChange && cache != null) {
          final baseBoxCache = cache.bands[refBase.width];
          final kinds = bands.length > 1 && !options.referenceOnly
              ? (
                  patchedIds: <String>{},
                  flexLine: <String>{},
                  plainFlex: <String>{},
                  tracks: <String>{},
                  plainGrid: <String>{},
                  tableBox: <String>{},
                  plainTable: <String>{},
                )
              : null;
          final basePatched = tryPatchBand(
            k,
            -1,
            baseBoxCache,
            baseBandById[-1]!,
            effHints,
            expectedTextBase,
            kinds: kinds,
          );
          if (bands.length <= 1) {
            patchedMerged = basePatched;
          } else {
            // Hybrid per-band patching: reuse fast local patches for every band
            // that qualifies and fall back to single-band lowering only for
            // bands that actually have layout/structural changes.
            final bandTrees = <X>[];
            final patchedRefs = <Emitter>[];
            var allUnchanged = refMergedTree != null;
            final baseBandIdx = bands.lastIndexWhere((b) => b <= refBase.width);
            for (final (bi, from) in bands.indexed) {
              if (bi == baseBandIdx) {
                if (basePatched != null && baseBoxCache != null) patchedRefs.add(baseBoxCache.reference);
                final bt =
                    basePatched ??
                    lowerSingleBandFallback(
                      page.overlayStateOnBand(k, -1, refBase, baseBandById[-1]!, delta),
                      cache,
                      baseBoxCache,
                      effHints,
                      expectedTextBase,
                      hasSvgDefChange,
                      kinds: kinds,
                    );
                if (allUnchanged && !identical(bt, baseBoxCache?.rootTree)) allUnchanged = false;
                bandTrees.add(bt);
                continue;
              }
              final bCache = cache.bands[from.toDouble()];
              final bp = tryPatchBand(
                k,
                from,
                bCache,
                baseBandById[from]!,
                effHints,
                expectedTextBase,
                kinds: kinds,
              );
              if (bp != null && bCache != null) patchedRefs.add(bCache.reference);
              final bt =
                  bp ??
                  lowerSingleBandFallback(
                    page.overlayStateOnBand(k, from, refBands[from]!, baseBandById[from]!, delta),
                    cache,
                    bCache ?? baseBoxCache,
                    effHints,
                    expectedTextBase,
                    hasSvgDefChange,
                    kinds: kinds,
                  );
              if (allUnchanged && !identical(bt, bCache?.rootTree)) allUnchanged = false;
              bandTrees.add(bt);
            }
            // Check container-kind conflicts in O(patchedIds) instead of copying
            // every untouched element ID across every band on every variant.
            var hasContainerConflict = false;
            if (kinds != null) {
              for (final id in kinds.patchedIds) {
                for (final r in patchedRefs) {
                  if (r._emittedFlexLineIds.contains(id)) kinds.flexLine.add(id);
                  if (r._emittedPlainFlexIds.contains(id)) kinds.plainFlex.add(id);
                  if (r._emittedTracksIds.contains(id)) kinds.tracks.add(id);
                  if (r._emittedPlainGridIds.contains(id)) kinds.plainGrid.add(id);
                  if (r._emittedTableBoxIds.contains(id)) kinds.tableBox.add(id);
                  if (r._emittedPlainTableIds.contains(id)) kinds.plainTable.add(id);
                }
              }
              hasContainerConflict =
                  kinds.flexLine.intersection(kinds.plainFlex).isNotEmpty ||
                  kinds.tracks.intersection(kinds.plainGrid).isNotEmpty ||
                  kinds.tableBox.intersection(kinds.plainTable).isNotEmpty;
              if (!hasContainerConflict && patchedRefs.length < bands.length) {
                for (final r in patchedRefs) {
                  if (kinds.flexLine.any(r._emittedPlainFlexIds.contains) ||
                      kinds.plainFlex.any(r._emittedFlexLineIds.contains) ||
                      kinds.tracks.any(r._emittedPlainGridIds.contains) ||
                      kinds.plainGrid.any(r._emittedTracksIds.contains) ||
                      kinds.tableBox.any(r._emittedPlainTableIds.contains) ||
                      kinds.plainTable.any(r._emittedTableBoxIds.contains)) {
                    hasContainerConflict = true;
                    break;
                  }
                }
              }
            }
            if (allUnchanged) {
              patchedMerged = refMergedTree;
            } else if (!hasContainerConflict) {
              final prevCaches = _bandCaches;
              final prevRecord = _recordBoxes;
              final prevBandStarts = _bandStarts;
              final prevBaseBand = _baseBand;
              _bandCaches = cache;
              _recordBoxes = null;
              _bandStarts = bands;
              _baseBand = baseBandIdx;
              _mergingBands = true;
              try {
                final merged = _mergeAll(bandTrees);
                patchedMerged = options.sourceShapeOnly ? merged : _fitMerged(merged);
              } finally {
                _mergingBands = false;
                _bandCaches = prevCaches;
                _recordBoxes = prevRecord;
                _bandStarts = prevBandStarts;
                _baseBand = prevBaseBand;
              }
            }
          }
        }
        if (patchedMerged != null) {
          trees.add(patchedMerged);
        } else {
          final p = page.overlayStateOnBand(k, -1, refBase, baseBandById[-1]!, delta);
          final bPages = bands.length > 1
              ? {
                  for (final e in refBands.entries)
                    e.key: page.overlayStateOnBand(k, e.key, e.value, baseBandById[e.key]!, delta),
                }
              : const <int, Page>{};
          trees.add(lowered(p, key: k, bandPages: bPages, hintIds: delta, prefixKey: prefixKey));
        }
      }
      groups.add(_Group(k, anim: false));
    }
    for (final (id, tracks) in anims) {
      for (final t in tracks) {
        for (final (offset, style, easing) in t.frames) {
          X? patchedFrame;
          if (_bandCaches != null) {
            final baseBandIdx = bands.lastIndexWhere((b) => b <= page.width);
            final baseBoxCache = _bandCaches!.bands[page.width];
            final frameKinds = bands.length > 1 && !options.referenceOnly
                ? (
                    flexLine: <String>{},
                    plainFlex: <String>{},
                    tracks: <String>{},
                    plainGrid: <String>{},
                    tableBox: <String>{},
                    plainTable: <String>{},
                  )
                : null;
            final basePatched = tryPatchFrameBand(id, style, baseBoxCache, kinds: frameKinds);
            if (bands.length <= 1) {
              patchedFrame = basePatched;
            } else if (basePatched != null) {
              final bandTrees = <X>[];
              var ok = true;
              var allUnchanged = identical(basePatched, baseBoxCache?.rootTree);
              for (final (bi, from) in bands.indexed) {
                if (bi == baseBandIdx) {
                  bandTrees.add(basePatched);
                  continue;
                }
                final bCache = _bandCaches!.bands[from.toDouble()];
                final bp = tryPatchFrameBand(id, style, bCache, kinds: frameKinds);
                if (bp == null) {
                  ok = false;
                  break;
                }
                if (allUnchanged && !identical(bp, bCache?.rootTree)) allUnchanged = false;
                bandTrees.add(bp);
              }
              final hasContainerConflict =
                  frameKinds != null &&
                  (frameKinds.flexLine.intersection(frameKinds.plainFlex).isNotEmpty ||
                      frameKinds.tracks.intersection(frameKinds.plainGrid).isNotEmpty ||
                      frameKinds.tableBox.intersection(frameKinds.plainTable).isNotEmpty);
              if (ok) {
                if (allUnchanged) {
                  patchedFrame = trees.first;
                } else if (!hasContainerConflict) {
                  final prevRecord = _recordBoxes;
                  final prevBandStarts = _bandStarts;
                  final prevBaseBand = _baseBand;
                  _recordBoxes = null;
                  _bandStarts = bands;
                  _baseBand = baseBandIdx;
                  _mergingBands = true;
                  try {
                    patchedFrame = _fitMerged(_mergeAll(bandTrees));
                  } finally {
                    _mergingBands = false;
                    _recordBoxes = prevRecord;
                    _bandStarts = prevBandStarts;
                    _baseBand = prevBaseBand;
                  }
                }
              }
            }
          }
          if (patchedFrame != null) {
            trees.add(patchedFrame);
          } else {
            final bPages = bands.length > 1
                ? {for (final e in baseOtherBands.entries) e.key: e.value.atFrame(id, style)}
                : const <int, Page>{};
            trees.add(lowered(page.atFrame(id, style), bandPages: bPages, hintIds: {id}));
          }
          groups.add(_Group('anim:$id', anim: true, track: t.property, offset: offset, easing: easing));
        }
      }
    }
    if (!options.referenceOnly && _emittedPlainTableIds.isNotEmpty) {
      final needTableBox = variantTableBoxIds.intersection(_emittedPlainTableIds)..removeAll(_forceTableBoxIds);
      if (needTableBox.isNotEmpty) {
        _pendingVariantTableBoxIds.addAll(needTableBox);
        return;
      }
    }
    if (Platform.environment.containsKey('H2F_TIMING')) {
      stderr.writeln(
        '${page.id} variants: ${keys.length} keys, ${trees.length - 1 - keys.length} frames, lowered in ${_clock.elapsedMilliseconds} ms',
      );
      _clock.reset();
    }
    _variants = _Variants(groups);
    _tree = _mergeAll(trees);
    _variants = null;
    if (Platform.environment.containsKey('H2F_TIMING')) {
      stderr.writeln('${page.id} variants merged in ${_clock.elapsedMilliseconds} ms');
    }
    _motionTables(keys);
    _usesStates = true;
  }

  /// A value the variants change: the base's under each state key that
  /// changes it (`sv`), the frames' through each animation (`kv`).
  X _variantLeaf(List<X> xs) {
    final v = _variants!;
    var out = xs[0];
    // One `sv` per run of keys with one holder: its own keys short
    // (`:hover`), in the order they apply.
    final runs = <(String, List<String>, List<X>)>[];
    // Track what the runtime already evaluates to from the emitted keys when
    // all atoms of a higher-rank key are active. If the existing subset keys
    // already yield the same value, the compound key is provably redundant
    // (e.g., `scheme:dark card:hover btn:hover` where `btn:hover` changes nothing).
    X? darkVal;
    final emitted = <(Set<String>, X)>[];
    bool redundant(int idx, X val) {
      final g = v.groups[idx];
      final atoms = g.atoms;
      var effective = g.isDark && darkVal != null ? darkVal : xs[0];
      for (final (subAtoms, subVal) in emitted) {
        if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) effective = subVal;
      }
      return identical(effective, val) || _same(effective, val);
    }

    for (var i = 1; i < xs.length; i++) {
      final g = v.groups[i - 1];
      if (g.anim) continue;
      if (g.key == 'scheme:dark') {
        if (identical(xs[i], xs[0]) || _same(xs[i], xs[0])) continue;
        // The platform's brightness, no element's state. It is the first
        // key (_stateKeys), so the base it changes is what the others
        // change in turn.
        out = _dark(out, xs[i]);
        darkVal = xs[i];
        continue;
      }
      if (redundant(i - 1, xs[i])) continue;
      emitted.add((g.atoms, xs[i]));
      var effKey = g.key;
      if (_revealStripKey != null && effKey.startsWith('$_revealStripKey ')) {
        effKey = effKey.substring(_revealStripKey!.length + 1);
      }
      final holder = _so(_holderOf(effKey));
      _stateHolders.add(holder);
      final key = _sk(effKey);
      final short = _motionKey(holder, key);
      if (runs.isEmpty || runs.last.$1 != holder) runs.add((holder, [], []));
      runs.last.$2.add(short);
      runs.last.$3.add(xs[i]);
    }
    for (final (holder, keys, values) in runs) {
      out = Call('context.stateOf', pos: [Lit.string(holder), out, MapX(keys, values)], ctorConst: false);
    }
    final tracks = <String, List<(X, _Group)>>{};
    for (var i = 1; i < xs.length; i++) {
      final g = v.groups[i - 1];
      if (g.anim) tracks.putIfAbsent('${g.key}|${g.track}', () => []).add((xs[i], g));
    }
    for (final frames in tracks.values) {
      if (frames.every((f) => _same(f.$1, xs[0]))) continue;
      final eased = frames.any((f) => f.$2.easing != null);
      out = Call(
        'context.keyframes',
        pos: [
          Lit(str(_sk(frames.first.$2.key))),
          out,
          ListX([for (final f in frames) Lit(fmt(f.$2.offset))]),
          ListX([for (final f in frames) f.$1]),
          if (eased) ListX([for (final f in frames) Lit(f.$2.easing == null ? 'null' : _curve(f.$2.easing))]),
        ],
        ctorConst: false,
      );
    }
    return out;
  }

  /// [light] in the light scheme, [dark] in the dark: the test as deep as
  /// one argument of theirs is all that differs
  /// (`BoxDecoration(color: context.isDark ? a : b, ...)`).
  X _dark(X light, X dark) {
    // A shared value other than a colour or a text style is looked into: a
    // decoration whose colour alone differs.
    X open(X x) => x is Tok && x.kind != 'c' && (options.sourceShapeOnly || x.kind != 't') ? x.value : x;
    final l = open(light), d = open(dark);
    if (l.runtimeType == Call &&
        d.runtimeType == Call &&
        l is Call &&
        d is Call &&
        l.name == d.name &&
        l.name != darkScheme &&
        l.name != paletteColorCall &&
        l.pos.length == d.pos.length &&
        l.named.length == d.named.length &&
        l.named.keys.every(d.named.containsKey)) {
      final pos = [
        for (var i = 0; i < l.pos.length; i++)
          if (!_same(l.pos[i], d.pos[i])) i,
      ];
      final named = [
        for (final k in l.named.keys)
          if (!_same(l.named[k]!, d.named[k]!)) k,
      ];
      const multiDiffDarkStyles = {
        'BoxDecoration',
        'Border',
        'Border.all',
        'Border.fromBorderSide',
        'BorderSide',
        'BoxShadow',
        'TextStyle',
        'LinearGradient',
        'RadialGradient',
        'SweepGradient',
        'GradientBand',
        'InnerShadow',
        'OuterShadow',
        'ColorFilter.mode',
        'SvgTheme',
      };
      if (pos.length + named.length == 1 ||
          (options.sourceShapeOnly &&
              screenVars.themedColors.isNotEmpty &&
              pos.length + named.length > 1 &&
              multiDiffDarkStyles.contains(l.name))) {
        final mergedPos = [
          for (var i = 0; i < l.pos.length; i++) pos.contains(i) ? _dark(l.pos[i], d.pos[i]) : l.pos[i],
        ];
        final mergedNamed = {
          for (final e in l.named.entries) e.key: named.contains(e.key) ? _dark(e.value, d.named[e.key]!) : e.value,
        };
        if (pos.length + named.length == 1 ||
            !_containsDarkTernary(mergedPos) && !_containsDarkTernary(mergedNamed.values)) {
          return Call(
            l.name,
            pos: mergedPos,
            named: mergedNamed,
            ctorConst: l.ctorConst,
          );
        }
      }
    }
    if (options.sourceShapeOnly && screenVars.themedColors.isNotEmpty) {
      final themed = _matchThemedColor(light, dark);
      if (themed != null) {
        return Call(paletteColorCall, pos: [Lit(themed), light, dark], ctorConst: false);
      }
    }
    return Call(darkScheme, pos: [light, dark], ctorConst: false);
  }

  static bool _containsDarkTernary(Iterable<X> xs) {
    var found = false;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (found || !seen.add(x)) return;
      if (x is Call && x.name == darkScheme) {
        found = true;
        return;
      }
      x.visitChildren(walk);
    }

    for (final x in xs) {
      walk(x);
      if (found) return true;
    }
    return false;
  }

  String? _matchThemedColor(X light, X dark) {
    int? argbOf(X x) {
      final inner = x is Tok ? x.value : x;
      if (inner is! Call || inner.name != 'Color' || inner.pos.length != 1) return null;
      final lit = inner.pos.single;
      if (lit is! Lit) return null;
      final m = RegExp(r'^0x([0-9A-Fa-f]{8})$').firstMatch(lit.code.trim());
      return m == null ? null : int.tryParse(m[1]!, radix: 16);
    }

    final la = argbOf(light), da = argbOf(dark);
    if (la == null || da == null || la == da) return null;
    final lv = light is Tok ? light.cssVar : null;
    final dv = dark is Tok ? dark.cssVar : null;
    if (lv != null) {
      final entry = screenVars.themedColors[lv];
      if (entry != null && entry.light == la && entry.dark == da) return lv;
    }
    if (dv != null) {
      final entry = screenVars.themedColors[dv];
      if (entry != null && entry.light == la && entry.dark == da) return dv;
    }
    return screenVars.uniqueThemedColorByPair[(la, da)];
  }

  late final Map<String, Node> _byId = _byIdBase != null
      ? {
          ..._byIdBase,
          ...?_byIdPatch,
        }
      : {
          for (final e in _elements)
            if (e.id != null) e.id!: e,
        };

  /// The element whose entry under [key] a value in the merge's element
  /// comes from: one the key changes, in it or under it (an inline box is
  /// part of the flow that holds it); the element itself where none is.
  String _holderOf(String key) {
    final ids = page.stateIndex[key] ?? const <String>[];
    if (ids.contains(_mergeOwner)) return _mergeOwner;
    bool under(Node? n) {
      for (var c = n; c != null; c = c.parent) {
        if (c.id == _mergeOwner) return true;
      }
      return false;
    }

    final inside = [
      for (final id in ids)
        if (under(_byId[id])) id,
    ];
    return inside.length == 1 ? inside.single : _mergeOwner;
  }

  /// The test an item of a list is there under, folding specificity-ordered
  /// variant overrides so compound states (e.g. hover+focus) override subset
  /// states accurately even when they restore the base presence value.
  String _variantTest(List<bool> on) {
    final v = _variants!;
    final baseTest = on[0] ? 'true' : 'false';
    String? darkTest;
    final emitted = <(Set<String>, String)>[];
    final overrides = <(String, String)>[];
    for (var i = 1; i < on.length; i++) {
      final g = v.groups[i - 1];
      if (g.anim) continue;
      final t = on[i] ? 'true' : 'false';
      if (g.key == 'scheme:dark') {
        if (t != baseTest) darkTest = t;
        continue;
      }
      final atoms = g.atoms;
      var effective = g.isDark && darkTest != null ? darkTest : baseTest;
      for (final (subAtoms, subT) in emitted) {
        if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
          effective = subT;
        }
      }
      if (effective == t) continue;
      emitted.add((atoms, t));
      var effKey = g.key;
      if (_revealStripKey != null && effKey.startsWith('$_revealStripKey ')) {
        effKey = effKey.substring(_revealStripKey!.length + 1);
      }
      overrides.add((effKey, t));
    }
    var expr = baseTest;
    if (darkTest != null && darkTest != baseTest) {
      expr = _boolIf('context.isDark', darkTest, expr);
    }
    for (final (k, t) in overrides) {
      final cond = k == 'scheme:dark' ? 'context.isDark' : 'context.isOn(${str(_sk(k))})';
      expr = _boolIf(cond, t, expr);
    }
    return expr;
  }

  /// Each element's transitions under each key: the destination style's
  /// `transition-*` going there, the base's coming back (FORMAT v2), in
  /// each band of widths whose ranges set them differently (from the width
  /// each starts at).
  void _motionTables(List<String> keys) {
    final bands = page.bands;
    for (final k in keys) {
      for (final id in page.stateIndex[k] ?? const <String>[]) {
        final n = _byId[id];
        if (n == null) continue;
        final byBand = <int, (String?, String?)>{};
        (String?, String?)? last;
        for (final b in bands) {
          final t = _timingAt(n, k, b, n.changedAt(b, k));
          if (t != last) byBand[b] = t;
          last = t;
        }
        if (byBand.values.every((t) => t.$1 == null && t.$2 == null)) continue;
        (_motion[id] ??= {})[k] = byBand;
      }
    }
  }

  /// The properties a child has from its parent where it sets none.
  static const _inherited = {
    'color', 'fill', 'fill-opacity', 'stroke', 'stroke-opacity', 'stroke-width', 'font-size', 'font-weight', //
    'font-style', 'letter-spacing', 'word-spacing', 'line-height', 'text-shadow', 'visibility',
  };

  /// [n]'s transitions on [changed] under [key] at [width], going and coming
  /// back. A property it has from its parent and runs no transition of its
  /// own on follows the parent's: an svg's currentColor changes as the
  /// button's colour does.
  (String?, String?) _timingAt(Node n, String key, int width, Set<String> changed) {
    final (on, onText) = n.at(width, key);
    var into = _timingOf(on, changed), back = _timingOf(n.at(width).$1, changed);
    final parent = n.parent;
    if (parent == null || (into != null && back != null)) return (into, back);
    final (up, upText) = parent.at(width, key);
    final follow = {
      for (final p in changed)
        if (_inherited.contains(p) && _timingOf(on, {p}) == null && (on[p] ?? onText?[p]) == (up[p] ?? upText?[p])) p,
    };
    if (follow.isEmpty) return (into, back);
    final (pi, pb) = _timingAt(parent, key, width, follow);
    return (into ?? pi, back ?? pb);
  }

  /// The Timing code of the transition [style] runs on [changed], the
  /// longest of the ones that cover any of them; null for none.
  String? _timingOf(Map<String, String> style, Set<String> changed) {
    List<String> list(String p, String d) => [for (final s in splitCommas(style[p] ?? d)) s.trim()];
    final props = list('transition-property', 'all');
    final durs = list('transition-duration', '0s');
    final fns = list('transition-timing-function', 'ease');
    final delays = list('transition-delay', '0s');
    bool covers(String p, String c) =>
        p == 'all' ||
        p == c ||
        c.startsWith('$p-') ||
        (p == 'border-color' && c.startsWith('border-') && c.endsWith('-color')) ||
        (p == 'border-width' && c.startsWith('border-') && c.endsWith('-width')) ||
        (p == 'border-radius' && c.startsWith('border-') && c.endsWith('-radius')) ||
        (p == 'inset' && const {'top', 'right', 'bottom', 'left'}.contains(c));
    String? best;
    var longest = 0;
    for (var i = 0; i < props.length; i++) {
      final p = props[i];
      if (p == 'none' || !changed.any((c) => covers(p, c))) continue;
      final ms = _ms(durs[i % durs.length]), delay = _ms(delays[i % delays.length]);
      if (ms <= 0 && delay <= 0) continue;
      if (ms + delay <= longest) continue;
      longest = ms + delay;
      final curve = _curve(fns[i % fns.length]);
      best = delay == 0 ? 'Timing($ms, $curve)' : 'Timing($ms, $curve, delay: $delay)';
    }
    return best;
  }

  /// Whether [shortKey] references only the nearest owner (optionally paired
  /// with `scheme:dark`), e.g. `:hover` or `scheme:dark :aria-pressed`.
  static bool _isOwnLocalKey(String shortKey) {
    var hasLocal = false;
    for (final part in shortKey.split(' ')) {
      if (part.startsWith(':')) {
        hasLocal = true;
      } else if (part != 'scheme:dark') {
        return false;
      }
    }
    return hasLocal;
  }

  /// Expands owner-relative `:...` parts in [key] with [owner].
  static String _expandShortKey(String owner, String key) {
    if (key.startsWith(':')) return '$owner$key';
    if (!key.contains(' :')) return key;
    return key.replaceAll(' :', ' $owner:');
  }

  /// A key of [element]'s own in the motion table, short: `:hover` or
  /// `scheme:dark :hover`.
  static String _motionKey(String element, String key) {
    if (key.startsWith('$element:') && !key.contains(' ')) return key.substring(element.length);
    if (!key.contains(' ')) return key;
    final parts = key.split(' ');
    if (parts.any((p) => p.startsWith('$element:')) &&
        parts.every((p) => p == 'scheme:dark' || p.startsWith('$element:'))) {
      return [
        for (final p in parts) p.startsWith('$element:') ? p.substring(element.length) : p,
      ].join(' ');
    }
    return key;
  }

  /// How many times the page's transitions use each timing.
  Map<String, int>? _timingCounts;

  /// What reads the states of the nearest owner reads them from it
  /// (`context.state(base, {':hover': x})`, `context.isOn(':focus')`) and
  /// the owner carries its own transitions (descendants with their own
  /// transition timing pass `timing:` / `motion:` directly on `context.state`);
  /// purely local owners drop their global `id:` so repeated widgets share
  /// cleanly without fake ID parameters.
  void _scopeStates() {
    if (!options.states || !_usesStates) return;
    _timingCode(null, null);

    // Pre-pass (non-keyed builds): merge single-owner local toggle owners that
    // have no `StateOwner` of their own (e.g. a hidden `<input type="checkbox">`
    // inside its `<label>`'s `StateOwner`) onto their unique enclosing
    // `StateOwner`, so descendants fold cleanly onto `context.state`.
    if (!options.keys && !options.referenceOnly) {
      final blocked = <String>{'scheme'};
      void blockKey(String key) {
        for (final part in key.split(' ')) {
          if (ownerOf(part) case (final name, _)) blocked.add(name);
        }
      }

      for (final k in _anims.keys) {
        blockKey(_sk(k));
      }
      for (final slots in _stateGroups.values) {
        for (final slot in slots) {
          for (final part in slot.split('|')) {
            blockKey(part);
          }
        }
      }

      final toggleAtoms = <String, Set<String>>{};
      final ownerAtoms = <String, Set<String>>{};
      final ownerFlags = <String, Set<String>>{};
      final refScopes = <String, Set<Call?>>{};
      final callOwnerName = Map<Call, String>.identity();
      final ownSoCall = <String, Call?>{};
      final ownSoParent = <String, Call?>{};
      final hasNestedSo = <String>{};

      void recordOwnerKey(String key, Call? curOwner, String? curOwnerName) {
        for (final part in key.split(' ')) {
          if (part.startsWith(':')) {
            if (curOwnerName != null) {
              ownerAtoms.putIfAbsent(curOwnerName, () => {}).addAll(cssStateAtoms(part.substring(1)));
            }
            continue;
          }
          if (ownerOf(part) case (final name, final at) when at == 0 && name != 'scheme') {
            final atoms = cssStateAtoms(part.substring(name.length + 1));
            ownerAtoms.putIfAbsent(name, () => {}).addAll(atoms);
            refScopes.putIfAbsent(name, () => <Call?>{}).add(curOwner);
          }
        }
      }

      for (final e in _motion.entries) {
        for (final rawK in e.value.keys) {
          for (final part in _sk(rawK).split(' ')) {
            if (ownerOf(part) case (final name, final at) when at == 0 && name != 'scheme') {
              ownerAtoms.putIfAbsent(name, () => {}).addAll(cssStateAtoms(part.substring(name.length + 1)));
            }
          }
        }
      }

      final visitedMerge = <(X, Call?)>{};
      void scanMerge(X x, Call? curOwner, String? curOwnerName) {
        if (!visitedMerge.add((x, curOwner))) return;
        switch (x) {
          case Ref r:
            scanMerge(r.body, curOwner, curOwnerName);
          case Call c when c.name == 'StateOwner':
            final idLit = c.named['id'] as Lit?;
            final rawId = idLit?.code;
            final name = rawId?.substring(1, rawId.length - 1);
            if (curOwnerName != null) hasNestedSo.add(curOwnerName);
            if (name != null) {
              callOwnerName[c] = name;
              final flags = ownerFlags.putIfAbsent(name, () => {});
              if (c.named['hover'] != null) flags.add('hover');
              if (c.named['press'] != null) flags.add('active');
              if (c.named['focus'] != null) flags.addAll(const ['focus', 'focus-visible', 'focus-within']);
              if (c.named['within'] != null) flags.add('focus-within');
              final cursor = c.named['cursor'];
              final parentCursor = curOwner?.named['cursor'];
              final cursorOk =
                  cursor == null ||
                  (cursor is Lit &&
                      (cursor.code == 'MouseCursor.defer' ||
                          (cursor.code == 'SystemMouseCursors.click' &&
                              parentCursor is Lit &&
                              parentCursor.code == 'SystemMouseCursors.click')));
              if (c.named.containsKey('controller') || !cursorOk || ownSoCall.containsKey(name)) {
                ownSoCall[name] = null;
                blocked.add(name);
              } else {
                ownSoCall[name] = c;
                ownSoParent[name] = curOwner;
              }
            }
            for (final e in c.named.entries) {
              if (e.key == 'id') continue;
              if (e.key == 'child') {
                scanMerge(e.value, name == null ? curOwner : c, name ?? curOwnerName);
              } else {
                scanMerge(e.value, curOwner, curOwnerName);
              }
            }
          case Call c when c.name == 'StateToggle':
            final act = c.named['action'];
            final isToggle = act == null || (act is Lit && act.code == "'toggle'");
            final rawLit = c.named['toggle'];
            if (rawLit is Lit && rawLit.code.length >= 2 && rawLit.code.startsWith("'")) {
              final raw = rawLit.code.substring(1, rawLit.code.length - 1);
              if (c.named['group'] != null || !isToggle || raw.contains(' ')) {
                blockKey(raw);
              } else if (ownerOf(raw) case (final name, final at) when at == 0 && name != 'scheme') {
                final atom = raw.substring(name.length + 1);
                if (atom == 'popover-open' || atom == 'not(:popover-open)') {
                  blocked.add(name);
                } else {
                  toggleAtoms.putIfAbsent(name, () => {}).add(atom);
                }
                recordOwnerKey(raw, curOwner, curOwnerName);
              }
            }
            for (final e in c.named.entries) {
              if (e.key != 'toggle') scanMerge(e.value, curOwner, curOwnerName);
            }
          case Call c when (c.name == 'CssStates.activate' || c.name == 'CssStates.setOwnerState') &&
              c.pos.length >= 2 &&
              c.pos[1] is Lit:
            final lit = (c.pos[1] as Lit).code;
            if (lit.length >= 2 && lit.startsWith("'")) {
              final body = lit.substring(1, lit.length - 1);
              blocked.add(body);
              blockKey(body);
            }
            for (final p in c.pos) {
              scanMerge(p, curOwner, curOwnerName);
            }
            for (final v in c.named.values) {
              scanMerge(v, curOwner, curOwnerName);
            }
          case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
              c.pos.length >= 2 &&
              c.pos.last is MapX:
            final map = c.pos.last as MapX;
            final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            for (final k in map.keys) {
              if (k.startsWith(':') || k.contains(' :')) {
                if (holder != null) {
                  recordOwnerKey(_expandShortKey(holder, k), curOwner, curOwnerName);
                } else {
                  recordOwnerKey(k, curOwner, curOwnerName);
                }
              } else {
                recordOwnerKey(k, curOwner, curOwnerName);
              }
            }
            for (var i = 0; i < c.pos.length - 1; i++) {
              if (i == 0 && c.name == 'context.stateOf') continue;
              scanMerge(c.pos[i], curOwner, curOwnerName);
            }
            for (final item in map.items) {
              scanMerge(item, curOwner, curOwnerName);
            }
            for (final v in c.named.values) {
              scanMerge(v, curOwner, curOwnerName);
            }
          case Call c:
            for (final p in c.pos) {
              scanMerge(p, curOwner, curOwnerName);
            }
            for (final v in c.named.values) {
              scanMerge(v, curOwner, curOwnerName);
            }
          case Lit l:
            if (l.code.contains("'")) {
              for (final m in RegExp(r"'([^'\\$]*)'").allMatches(l.code)) {
                blockKey(m[1]!);
                if (_isStateOwner(m[1]!)) blocked.add(m[1]!);
              }
            }
          case MapX m:
            for (final k in m.keys) {
              blockKey(k);
            }
            for (final i in m.items) {
              scanMerge(i, curOwner, curOwnerName);
            }
          case ListX l:
            for (final i in l.items) {
              scanMerge(i, curOwner, curOwnerName);
            }
          case Named nm:
            scanMerge(nm.inner, curOwner, curOwnerName);
          case Fn f:
            scanMerge(f.body, curOwner, curOwnerName);
          case Then t:
            if (t.suffix.contains("'")) {
              for (final m in RegExp(r"'([^'\\$]*)'").allMatches(t.suffix)) {
                blockKey(m[1]!);
                if (_isStateOwner(m[1]!)) blocked.add(m[1]!);
              }
            }
            scanMerge(t.target, curOwner, curOwnerName);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanMerge(v, curOwner, curOwnerName);
            }
          case Cond c:
            for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
              recordOwnerKey(m[1]!, curOwner, curOwnerName);
            }
            scanMerge(c.item, curOwner, curOwnerName);
          case ForX f:
            if (f.data != null) scanMerge(f.data!, curOwner, curOwnerName);
            scanMerge(f.body, curOwner, curOwnerName);
          default:
        }
      }

      scanMerge(_tree!, null, null);
      for (final el in _elements) {
        if (el.id != null && el.attrs.containsKey('popover')) {
          blocked.add(_so(el.id!));
        }
      }
      for (final spec in _animSpecs.values) {
        blocked.add(spec.ownerName);
        for (final k in [...spec.pauseKeys, ...spec.resumeKeys]) {
          blockKey(_sk(k));
        }
      }

      final mergeTo = <String, String>{};
      final unwrapSoCalls = Set<Call>.identity();
      final addFlagsByTarget = Map<Call, Set<String>>.identity();
      final claimedAtomsByTarget = <String, Set<String>>{};
      bool isConstTrueFlag(Call so, String key) => so.named[key] is Lit && (so.named[key]! as Lit).code == 'true';
      for (final e in toggleAtoms.entries) {
        final cand = e.key;
        if (blocked.contains(cand)) continue;
        if (e.value.length != 1) continue;
        final scopes = refScopes[cand];
        if (scopes == null || scopes.isEmpty) continue;
        final candAtoms = ownerAtoms[cand] ?? const <String>{};
        Call? targetCall;
        final candSo = ownSoCall[cand];
        final neededFlags = <String>{};
        final flagAtoms = <String>{};
        if (candSo == null) {
          // Candidate has no StateOwner of its own (e.g. display:none checkbox inside <label>).
          if (scopes.length != 1 || scopes.single == null) continue;
          targetCall = scopes.single;
        } else {
          // Candidate has a nested StateOwner inside its container (e.g. hidden/styled
          // `<input type="checkbox">` inside `<label>`). Merge if all references stay
          // inside the parent owner and any needed pointer/focus flags are disjoint.
          if (hasNestedSo.contains(cand)) continue;
          final parentSo = ownSoParent[cand];
          if (parentSo == null) continue;
          if (!scopes.every((s) => identical(s, parentSo) || identical(s, candSo))) continue;
          if (candAtoms.contains('hover')) {
            if (!isConstTrueFlag(candSo, 'hover')) continue;
            neededFlags.add('hover');
            flagAtoms.add('hover');
          }
          if (candAtoms.contains('active')) {
            if (!isConstTrueFlag(candSo, 'press')) continue;
            neededFlags.add('press');
            flagAtoms.add('active');
          }
          if (candAtoms.contains('focus') || candAtoms.contains('focus-visible')) {
            if (!isConstTrueFlag(candSo, 'focus')) continue;
            neededFlags.add('focus');
            flagAtoms.addAll(const ['focus', 'focus-visible', 'focus-within']);
          } else if (candAtoms.contains('focus-within')) {
            if (!isConstTrueFlag(candSo, 'within') && !isConstTrueFlag(candSo, 'focus')) continue;
            neededFlags.add('within');
            flagAtoms.add('focus-within');
          }
          targetCall = parentSo;
        }
        final target = targetCall == null ? null : callOwnerName[targetCall];
        if (target == null || target == cand) continue;
        final allCandAtoms = {...candAtoms, ...flagAtoms};
        final targetUsed = {
          ...(ownerAtoms[target] ?? const <String>{}),
          ...(ownerFlags[target] ?? const <String>{}),
          ...(claimedAtomsByTarget[target] ?? const <String>{}),
        };
        if (allCandAtoms.any(targetUsed.contains)) continue;
        mergeTo[cand] = target;
        if (candSo != null) unwrapSoCalls.add(candSo);
        if (neededFlags.isNotEmpty) {
          addFlagsByTarget.putIfAbsent(targetCall!, () => {}).addAll(neededFlags);
        }
        claimedAtomsByTarget.putIfAbsent(target, () => {}).addAll(allCandAtoms);
      }

      if (mergeTo.isNotEmpty) {
        String remapMergedKey(String key) => [
          for (final part in key.split(' '))
            if (ownerOf(part) case (final name, final at) when at == 0 && mergeTo.containsKey(name))
              '${mergeTo[name]}${part.substring(name.length)}'
            else
              part,
        ].join(' ');

        final rawByName = <String, String>{for (final e in _ownerNames.entries) e.value: e.key};
        final rawMerge = <String, String>{
          for (final e in mergeTo.entries) (rawByName[e.key] ?? e.key): (rawByName[e.value] ?? e.value),
        };
        for (final elemId in _motion.keys.toList()) {
          final table = _motion[elemId]!;
          final next = <String, Map<int, (String?, String?)>>{};
          for (final e in table.entries) {
            final nk = [
              for (final part in e.key.split(' '))
                if (ownerOf(part) case (final rawName, final at) when at == 0 && rawMerge.containsKey(rawName))
                  '${rawMerge[rawName]}${part.substring(rawName.length)}'
                else
                  part,
            ].join(' ');
            next.putIfAbsent(nk, () => e.value);
          }
          _motion[elemId] = next;
        }

        final seenRewrite = Set<Ref>.identity();
        X rewriteMerged(X x) {
          switch (x) {
            case Ref r:
              if (seenRewrite.add(r)) r.body = rewriteMerged(r.body);
              return r;
            case Call c when c.name == 'StateOwner' && unwrapSoCalls.contains(c) && c.named['child'] != null:
              return rewriteMerged(c.named['child']!);
            case Call c when c.name == 'StateOwner' && addFlagsByTarget.containsKey(c):
              final added = addFlagsByTarget[c]!;
              return Call(
                'StateOwner',
                named: {
                  for (final e in c.named.entries) e.key: rewriteMerged(e.value),
                  for (final f in added) f: const Lit('true'),
                },
                ctorConst: c.ctorConst,
              )..why = c.why;
            case Call c when c.name == 'StateToggle' && c.named['group'] == null:
              final rawLit = c.named['toggle'];
              if (rawLit is Lit && rawLit.code.length >= 2 && rawLit.code.startsWith("'")) {
                final raw = rawLit.code.substring(1, rawLit.code.length - 1);
                final next = remapMergedKey(raw);
                if (next != raw) {
                  return Call(
                    'StateToggle',
                    named: {
                      for (final e in c.named.entries)
                        e.key: e.key == 'toggle' ? Lit(str(next)) : rewriteMerged(e.value),
                    },
                    ctorConst: c.ctorConst,
                  )..why = c.why;
                }
              }
              return Call(
                c.name,
                pos: [for (final p in c.pos) rewriteMerged(p)],
                named: {for (final e in c.named.entries) e.key: rewriteMerged(e.value)},
                ctorConst: c.ctorConst,
                hostCall: c.hostCall,
              )..why = c.why;
            case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                c.pos.length >= 2 &&
                c.pos.last is MapX:
              final map = c.pos.last as MapX;
              final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                  ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                  : null;
              final nextKeys = [
                for (final k in map.keys)
                  remapMergedKey(holder != null && mergeTo.containsKey(holder) ? _expandShortKey(holder, k) : k),
              ];
              final nextItems = [for (final item in map.items) rewriteMerged(item)];
              return c.rebuild(
                pos: [for (var i = 0; i < c.pos.length - 1; i++) rewriteMerged(c.pos[i]), MapX(nextKeys, nextItems)],
                named: {for (final e in c.named.entries) e.key: rewriteMerged(e.value)},
              );
            case Call c:
              return c.rebuild(
                pos: [for (final p in c.pos) rewriteMerged(p)],
                named: {for (final e in c.named.entries) e.key: rewriteMerged(e.value)},
              );
            case ListX l:
              return l.rebuild([for (final i in l.items) rewriteMerged(i)]);
            case Named nm:
              return Named(nm.name, rewriteMerged(nm.inner));
            case Fn f:
              return Fn(f.params, rewriteMerged(f.body));
            case Then t:
              return Then(rewriteMerged(t.target), t.suffix);
            case Pick p:
              return Pick([for (final (s, v) in p.runs) (s, rewriteMerged(v))], p.tokens);
            case Cond c:
              final nextTest = c.test.replaceAllMapped(
                RegExp(r"context\.isOn\('([^']*)'\)"),
                (m) => "context.isOn('${remapMergedKey(m[1]!)}')",
              );
              return c.withParts(nextTest, rewriteMerged(c.item), disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
            case ForX f:
              return f.withParts(f.data == null ? null : rewriteMerged(f.data!), rewriteMerged(f.body));
            default:
              return x;
          }
        }

        _tree = rewriteMerged(_tree!);
      }
    }

    final elementOf = {for (final id in _motion.keys) _so(id): id};
    final motionByKey = <String, Map<String, String>>{};
    for (final e in _motion.entries) {
      final elName = _so(e.key);
      final map = motionByKey[elName] = {};
      for (final entry in e.value.entries) {
        final sk = _sk(entry.key);
        final timing = _bandTiming(entry.value);
        map[sk] = timing;
        final short = _motionKey(elName, sk);
        if (short != sk) map[short] = timing;
      }
    }
    X timingLit(String code, {bool standalone = true}) =>
        standalone && (code.startsWith('Timing(') || code.startsWith('Timing.widths('))
        ? Lit('const $code')
        : Lit(code);

    final taken = <(String, List<String>)>[];
    final seen = Set<Ref>.identity();
    X walk(X x, String? owner) {
      switch (x) {
        case Ref r:
          if (seen.add(r)) r.body = walk(r.body, owner);
          return r;
        case Call c when c.name == 'StateOwner':
          final code = (c.named['id'] as Lit).code;
          final name = code.substring(1, code.length - 1);
          MapX? motion;
          final element = elementOf[name];
          final table = element == null ? null : _motion[element];
          if (table != null) {
            final own = [
              for (final k in table.keys)
                if (_isOwnLocalKey(_motionKey(name, _sk(k)))) k,
            ];
            if (own.isNotEmpty) {
              motion = MapX(
                [for (final k in own) _motionKey(name, _sk(k))],
                [for (final k in own) Lit(_bandTiming(table[k]!))],
              );
              taken.add((element!, own));
            }
          }
          final cursor = c.named['cursor'];
          final dynamicCursor = cursor != null && !cursor.k;
          var child = walk(c.named['child']!, name);
          if (dynamicCursor) {
            child = Call(
              'MouseRegion',
              named: {'cursor': walk(cursor, name), 'opaque': const Lit('false'), 'child': child},
            );
          }
          return Call(
            'StateOwner',
            named: {
              for (final e in c.named.entries)
                if (e.key != 'child' && !(e.key == 'cursor' && dynamicCursor)) e.key: e.value,
              'motion': motion,
              'child': child,
            },
            ctorConst: c.ctorConst,
          );
        case Call c when c.name == 'StateToggle' && owner != null && c.named['group'] == null:
          final act = c.named['action'];
          final isToggle = act == null || (act is Lit && act.code == "'toggle'");
          if (isToggle) {
            if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
              final raw = tLit.code.substring(1, tLit.code.length - 1);
              final short = _motionKey(owner, raw);
              if (short.startsWith(':') && !short.contains(' ')) {
                return Call(
                  'StateToggle',
                  named: {
                    for (final e in c.named.entries)
                      e.key: e.key == 'toggle' ? Lit(str(short)) : walk(e.value, owner),
                  },
                  ctorConst: c.ctorConst,
                )..why = c.why;
              }
            }
          }
          return Call(
            c.name,
            pos: [for (final p in c.pos) walk(p, owner)],
            named: {for (final e in c.named.entries) e.key: walk(e.value, owner)},
            ctorConst: c.ctorConst,
            hostCall: c.hostCall,
          )..why = c.why;
        case Call c when c.name == 'context.stateOf' && owner != null && c.pos.length == 3 && c.pos[0] is Lit:
          final holderCode = (c.pos[0] as Lit).code;
          if (holderCode == str(owner)) {
            final nextMap = c.pos[2] is MapX
                ? MapX(
                    [for (final k in (c.pos[2] as MapX).keys) _motionKey(owner, k)],
                    [for (final item in (c.pos[2] as MapX).items) walk(item, owner)],
                  )
                : walk(c.pos[2], owner);
            return Call('context.state', pos: [walk(c.pos[1], owner), nextMap], ctorConst: false);
          }
          if (c.pos[2] case final MapX map when map.keys.isNotEmpty) {
            final holder = holderCode.substring(1, holderCode.length - 1);
            if (map.keys.every((k) => !k.startsWith(':') && !k.contains(' :') && _isOwnLocalKey(_motionKey(owner, k)))) {
              final shortKeys = [for (final k in map.keys) _motionKey(owner, k)];
              final ownerTimings = [for (final k in map.keys) motionByKey[owner]?[k]];
              final holderTimings = [for (final k in map.keys) motionByKey[holder]?[k]];
              final walkedBase = walk(c.pos[1], owner);
              final walkedMap = MapX(shortKeys, [for (final item in map.items) walk(item, owner)]);
              var sameAsOwner = true;
              for (var i = 0; i < shortKeys.length; i++) {
                if (holderTimings[i] != ownerTimings[i]) {
                  sameAsOwner = false;
                  break;
                }
              }
              if (sameAsOwner) {
                return Call('context.state', pos: [walkedBase, walkedMap], ctorConst: false);
              }
              if (holderTimings.toSet().length == 1) {
                final t = holderTimings.first;
                return Call(
                  'context.state',
                  pos: [walkedBase, walkedMap],
                  named: {'timing': t == null ? const Lit('Timing.none') : timingLit(t)},
                  ctorConst: false,
                );
              }
              final mKeys = <String>[];
              final mVals = <X>[];
              for (var i = 0; i < shortKeys.length; i++) {
                if (holderTimings[i] case final t?) {
                  mKeys.add(shortKeys[i]);
                  mVals.add(timingLit(t, standalone: false));
                }
              }
              return Call(
                'context.state',
                pos: [walkedBase, walkedMap],
                named: {'motion': MapX(mKeys, mVals)},
                ctorConst: false,
              );
            }
          }
          return c.rebuild(
            pos: [for (final p in c.pos) walk(p, owner)],
            named: {for (final e in c.named.entries) e.key: walk(e.value, owner)},
          );
        case Call c:
          return c.rebuild(
            pos: [for (final p in c.pos) walk(p, owner)],
            named: {for (final e in c.named.entries) e.key: walk(e.value, owner)},
          );
        case ListX l:
          return l.rebuild([for (final i in l.items) walk(i, owner)]);
        case Named nm:
          return Named(nm.name, walk(nm.inner, owner));
        case Fn f:
          return Fn(f.params, walk(f.body, owner));
        case Then t:
          return Then(walk(t.target, owner), t.suffix);
        case Pick p:
          return Pick([for (final (s, v) in p.runs) (s, walk(v, owner))], p.tokens);
        case Cond c:
          final test = owner == null
              ? c.test
              : c.test.replaceAllMapped(
                  RegExp(r"context\.isOn\('([^']*)'\)"),
                  (m) => "context.isOn('${_motionKey(owner, m[1]!)}')",
                );
          return c.withParts(test, walk(c.item, owner), disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
        case ForX f:
          return f.withParts(f.data == null ? null : walk(f.data!, owner), walk(f.body, owner));
        default:
          return x;
      }
    }

    _tree = walk(_tree!, null);
    // Out of the page's table once every owner that carries them has them:
    // an owner a band fork holds twice carries them on both sides.
    for (final (element, keys) in taken) {
      final table = _motion[element];
      if (table == null) continue;
      keys.forEach(table.remove);
      if (table.isEmpty) _motion.remove(element);
    }

    // Prune any remaining page-level `_motion` entries whose `context.stateOf`
    // reads were folded onto descendant `context.state(..., timing: ...)` calls.
    if (_motion.isNotEmpty) {
      final usedMotion = <(String, String)>{};
      final seenM = Set<Ref>.identity();
      void scanMotion(X x, String? owner) {
        switch (x) {
          case Ref r:
            if (seenM.add(r)) scanMotion(r.body, owner);
          case Call c when c.name == 'StateOwner':
            final idLit = c.named['id'] as Lit?;
            final next = idLit == null ? owner : idLit.code.substring(1, idLit.code.length - 1);
            for (final e in c.named.entries) {
              if (e.key != 'id') scanMotion(e.value, e.key == 'child' ? next : owner);
            }
          case Call c when c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit && c.pos[2] is MapX:
            final hc = (c.pos[0] as Lit).code;
            final h = hc.substring(1, hc.length - 1);
            final map = c.pos[2] as MapX;
            for (final k in map.keys) {
              usedMotion.add((h, _expandShortKey(h, k)));
            }
            for (final p in c.pos) {
              scanMotion(p, owner);
            }
          case Call c when c.name == 'context.state' &&
              owner != null &&
              c.named.isEmpty &&
              c.pos.length == 2 &&
              c.pos[1] is MapX:
            final map = c.pos[1] as MapX;
            for (final k in map.keys) {
              if (!_isOwnLocalKey(k)) usedMotion.add((owner, k));
            }
            for (final p in c.pos) {
              scanMotion(p, owner);
            }
          case Call c:
            for (final p in c.pos) {
              scanMotion(p, owner);
            }
            for (final v in c.named.values) {
              scanMotion(v, owner);
            }
          case MapX m:
            for (final i in m.items) {
              scanMotion(i, owner);
            }
          case ListX l:
            for (final i in l.items) {
              scanMotion(i, owner);
            }
          case Named nm:
            scanMotion(nm.inner, owner);
          case Fn f:
            scanMotion(f.body, owner);
          case Then t:
            scanMotion(t.target, owner);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanMotion(v, owner);
            }
          case Cond c:
            scanMotion(c.item, owner);
          case ForX f:
            if (f.data != null) scanMotion(f.data!, owner);
            scanMotion(f.body, owner);
          default:
        }
      }

      scanMotion(_tree!, null);
      for (final elemId in _motion.keys.toList()) {
        final elName = _so(elemId);
        final table = _motion[elemId]!;
        table.removeWhere((rawK, _) => !usedMotion.contains((elName, _sk(rawK))));
        if (table.isEmpty) _motion.remove(elemId);
      }
    }

    // Drop unmounted-owner state reads, local `StateOwner.id`s, unreachable
    // local state keys, and dead anonymous `StateOwner`s.
    // `--keys` builds keep IDs and all keys so the guard harness can force states by element ID.
    if (!options.keys) {
      // 1. Collect all owners that can actually mutate state at runtime.
      final liveOwners = <String>{'scheme'};
      void addLiveKey(String key) {
        for (final part in key.split(' ')) {
          if (ownerOf(part) case (final name, _)) liveOwners.add(name);
        }
      }

      for (final k in _anims.keys) {
        addLiveKey(_sk(k));
      }
      for (final slots in _stateGroups.values) {
        for (final slot in slots) {
          for (final part in slot.split('|')) {
            addLiveKey(part);
          }
        }
      }
      final seenLive = Set<Ref>.identity();
      void scanLive(X x) {
        switch (x) {
          case Ref r:
            if (seenLive.add(r)) scanLive(r.body);
          case Call c when c.name == 'StateOwner':
            if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
              liveOwners.add(idLit.code.substring(1, idLit.code.length - 1));
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case Call c when c.name == 'StateToggle':
            if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
              addLiveKey(tLit.code.substring(1, tLit.code.length - 1));
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case Call c when c.name == 'CssStates.activate' && c.pos.length >= 2 && c.pos[1] is Lit:
            final t = (c.pos[1] as Lit).code;
            if (t.length >= 2 && t.startsWith("'")) addLiveKey(t.substring(1, t.length - 1));
            for (final p in c.pos) {
              scanLive(p);
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case Call c when c.name == 'CssStates.setOwnerState' && c.pos.length >= 2 && c.pos[1] is Lit:
            final o = (c.pos[1] as Lit).code;
            if (o.length >= 2 && o.startsWith("'")) liveOwners.add(o.substring(1, o.length - 1));
            for (final p in c.pos) {
              scanLive(p);
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case Call c:
            for (final p in c.pos) {
              scanLive(p);
            }
            for (final v in c.named.values) {
              scanLive(v);
            }
          case MapX m:
            for (final i in m.items) {
              scanLive(i);
            }
          case ListX l:
            for (final i in l.items) {
              scanLive(i);
            }
          case Named nm:
            scanLive(nm.inner);
          case Fn f:
            scanLive(f.body);
          case Then t:
            scanLive(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanLive(v);
            }
          case Cond c:
            scanLive(c.item);
          case ForX f:
            if (f.data != null) scanLive(f.data!);
            scanLive(f.body);
          default:
        }
      }

      scanLive(_tree!);

      // 2. Prune state keys referencing unmounted/unreferenced owners (e.g. TextSpan links).
      bool keyOwnersLive(String key, [String? holder]) {
        for (final part in key.split(' ')) {
          if (part.startsWith(':')) {
            if (holder != null && !liveOwners.contains(holder)) return false;
            continue;
          }
          if (ownerOf(part) case (final name, _)) {
            if (!liveOwners.contains(name)) return false;
          }
        }
        return true;
      }

      final seenPruneDead = Set<Ref>.identity();
      X pruneUnmounted(X x) {
        switch (x) {
          case Ref r:
            if (seenPruneDead.add(r)) r.body = pruneUnmounted(r.body);
            return r;
          case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
              c.pos.length >= 2 &&
              c.pos.last is MapX:
            final holder = c.name == 'context.stateOf' &&
                    c.pos.length >= 3 &&
                    c.pos[0] is Lit &&
                    (c.pos[0] as Lit).code.length >= 2 &&
                    (c.pos[0] as Lit).code.startsWith("'")
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            final map = c.pos.last as MapX;
            final keptK = <String>[];
            final keptV = <X>[];
            for (var i = 0; i < map.keys.length; i++) {
              if (keyOwnersLive(map.keys[i], holder)) {
                keptK.add(map.keys[i]);
                keptV.add(pruneUnmounted(map.items[i]));
              }
            }
            final base = pruneUnmounted(c.pos[c.pos.length - 2]);
            if (keptK.isEmpty) return base;
            final lead = [for (final p in c.pos.take(c.pos.length - 2)) pruneUnmounted(p)];
            final newNamed = <String, X>{};
            for (final e in c.named.entries) {
              if (e.key == 'motion' && e.value is MapX) {
                final mm = e.value as MapX;
                final mk = <String>[], mv = <X>[];
                for (var i = 0; i < mm.keys.length; i++) {
                  if (keptK.contains(mm.keys[i])) {
                    mk.add(mm.keys[i]);
                    mv.add(mm.items[i]);
                  }
                }
                if (mk.isNotEmpty) newNamed['motion'] = MapX(mk, mv);
              } else {
                newNamed[e.key] = pruneUnmounted(e.value);
              }
            }
            return c.rebuild(pos: [...lead, base, MapX(keptK, keptV)], named: newNamed, ctorConst: false);
          case Call c:
            return c.rebuild(
              pos: [for (final p in c.pos) pruneUnmounted(p)],
              named: {for (final e in c.named.entries) e.key: pruneUnmounted(e.value)},
            );
          case ListX l:
            return l.rebuild([for (final i in l.items) pruneUnmounted(i)]);
          case Named nm:
            return Named(nm.name, pruneUnmounted(nm.inner));
          case Fn f:
            return Fn(f.params, pruneUnmounted(f.body));
          case Then t:
            return Then(pruneUnmounted(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (s, v) in p.runs) (s, pruneUnmounted(v))], p.tokens);
          case Cond c:
            return c.withItem(pruneUnmounted(c.item));
          case ForX f:
            return f.withParts(f.data == null ? null : pruneUnmounted(f.data!), pruneUnmounted(f.body));
          default:
            return x;
        }
      }

      _tree = pruneUnmounted(_tree!);
      for (final elemId in _motion.keys.toList()) {
        final table = _motion[elemId]!;
        table.removeWhere((rawK, _) => !keyOwnersLive(_sk(rawK)));
        if (table.isEmpty) _motion.remove(elemId);
      }

      // 3. Drop `id:` from purely local `StateOwner`s.
      final externalRefs = <String>{};
      void addOwnersInKey(String key) {
        for (final part in key.split(' ')) {
          if (ownerOf(part) case (final name, _)) externalRefs.add(name);
        }
      }

      void addOwnersInCode(String code) {
        if (!code.contains("'")) return;
        for (final m in RegExp(r"'([^'\\$]*)'").allMatches(code)) {
          final body = m[1]!;
          if (_isStateOwner(body)) externalRefs.add(body);
          addOwnersInKey(body);
        }
      }

      for (final e in _motion.entries) {
        externalRefs.add(_so(e.key));
        for (final k in e.value.keys) {
          addOwnersInKey(_sk(k));
        }
      }
      for (final k in _anims.keys) {
        addOwnersInKey(_sk(k));
      }
      for (final slots in _stateGroups.values) {
        for (final slot in slots) {
          for (final part in slot.split('|')) {
            addOwnersInKey(part);
          }
        }
      }
      // Preserve `StateOwner.id` on initially-checked inputs and initially-open
      // disclosures so `pure_states` resolves their initial boolean value from
      // `ownerInitialChecked` / `ownerInitialOpen` instead of a synthetic `_elN`.
      for (final e in _elements) {
        if (e.id == null) continue;
        if (e.tag == 'input' && (e.control?['checked'] == true || e.attrs.containsKey('checked'))) {
          externalRefs.add(_so(e.id!));
        } else if ((e.tag == 'details' || e.tag == 'dialog') && e.attrs.containsKey('open')) {
          externalRefs.add(_so(e.id!));
        }
      }
      final seenRef = Set<Ref>.identity();
      void scanRefs(X x) {
        switch (x) {
          case Ref r:
            if (seenRef.add(r)) scanRefs(r.body);
          case Lit l:
            addOwnersInCode(l.code);
          case Call c when c.name == 'StateOwner':
            for (final p in c.pos) {
              scanRefs(p);
            }
            for (final e in c.named.entries) {
              if (e.key != 'id') scanRefs(e.value);
            }
          case Call c:
            for (final p in c.pos) {
              scanRefs(p);
            }
            for (final v in c.named.values) {
              scanRefs(v);
            }
          case MapX m:
            for (final k in m.keys) {
              addOwnersInKey(k);
            }
            for (final i in m.items) {
              scanRefs(i);
            }
          case ListX l:
            for (final i in l.items) {
              scanRefs(i);
            }
          case Named nm:
            scanRefs(nm.inner);
          case Fn f:
            scanRefs(f.body);
          case Then t:
            addOwnersInCode(t.suffix);
            scanRefs(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanRefs(v);
            }
          case Cond c:
            addOwnersInCode(c.test);
            scanRefs(c.item);
          case ForX f:
            if (f.data != null) scanRefs(f.data!);
            scanRefs(f.body);
          default:
        }
      }

      scanRefs(_tree!);
      final seenDrop = Set<Ref>.identity();
      void dropLocalIds(X x) {
        switch (x) {
          case Ref r:
            if (seenDrop.add(r)) dropLocalIds(r.body);
          case Call c:
            if (c.name == 'StateOwner' && c.named['id'] is Lit) {
              final raw = (c.named['id']! as Lit).code;
              final name = raw.substring(1, raw.length - 1);
              if (!externalRefs.contains(name)) c.setNamed('id', null);
            }
            for (final p in c.pos) {
              dropLocalIds(p);
            }
            for (final v in c.named.values) {
              dropLocalIds(v);
            }
          case MapX m:
            for (final i in m.items) {
              dropLocalIds(i);
            }
          case ListX l:
            for (final i in l.items) {
              dropLocalIds(i);
            }
          case Named nm:
            dropLocalIds(nm.inner);
          case Fn f:
            dropLocalIds(f.body);
          case Then t:
            dropLocalIds(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              dropLocalIds(v);
            }
          case Cond c:
            dropLocalIds(c.item);
          case ForX f:
            if (f.data != null) dropLocalIds(f.data!);
            dropLocalIds(f.body);
          default:
        }
      }

      dropLocalIds(_tree!);

      // 4. Prune unreachable local state keys and unwrap dead anonymous `StateOwner`s.
      bool localKeyReachable(String key, Set<String> producible) {
        for (final part in key.split(' ')) {
          if (!part.startsWith(':')) continue;
          if (!cssStateAtoms(part.substring(1)).every(producible.contains)) return false;
        }
        return true;
      }

      X unwrapRefNamed(X x) => switch (x) {
        Ref r => unwrapRefNamed(r.body),
        Named nm => unwrapRefNamed(nm.inner),
        _ => x,
      };

      // Count Ref references so shared Refs are never mutated in place for one owner's scope.
      final refCounts = Map<Ref, int>.identity();
      final seenCount = Set<X>.identity();
      void countRefs(X x) {
        if (x is Ref) refCounts[x] = (refCounts[x] ?? 0) + 1;
        if (!seenCount.add(x)) return;
        for (final k in _kids(x)) {
          countRefs(k);
        }
      }

      countRefs(_tree!);

      X pruneOwnScope(X x, Set<String> producible, {String? activeToggle}) {
        switch (x) {
          case Ref r:
            final next = pruneOwnScope(r.body, producible, activeToggle: activeToggle);
            if (identical(next, r.body)) return r;
            if ((refCounts[r] ?? 0) <= 1) {
              r.body = next;
              return r;
            }
            return _withBody(r, next);
          case Call c when c.name == 'StateOwner':
            return c; // Stop at nested StateOwner boundary.
          case Call c when c.name == 'StateToggle' && c.named['group'] == null:
            final act = c.named['action'];
            final isToggle = act == null || (act is Lit && act.code == "'toggle'");
            final rawLit = c.named['toggle'];
            final keyCode = isToggle && rawLit is Lit && rawLit.code.startsWith("':") ? rawLit.code : null;
            final onCh = c.named['onChanged'];
            final noOpCb = onCh == null || (options.sourceShapeOnly && onCh is Tap);
            if (keyCode != null && activeToggle == keyCode && noOpCb && c.named['child'] != null) {
              return pruneOwnScope(c.named['child']!, producible, activeToggle: activeToggle);
            }
            final nextToggle = keyCode ?? activeToggle;
            return Call(
              c.name,
              pos: [for (final p in c.pos) pruneOwnScope(p, producible, activeToggle: nextToggle)],
              named: {
                for (final e in c.named.entries)
                  e.key: pruneOwnScope(e.value, producible, activeToggle: e.key == 'child' ? nextToggle : activeToggle),
              },
              ctorConst: c.ctorConst,
            )..why = c.why;
          case Call c when c.name == 'context.state' && c.pos.length == 2 && c.pos[1] is MapX:
            final map = c.pos[1] as MapX;
            final keptK = <String>[], keptV = <X>[];
            for (var i = 0; i < map.keys.length; i++) {
              if (localKeyReachable(map.keys[i], producible)) {
                keptK.add(map.keys[i]);
                keptV.add(pruneOwnScope(map.items[i], producible, activeToggle: activeToggle));
              }
            }
            final base = pruneOwnScope(c.pos[0], producible, activeToggle: activeToggle);
            if (keptK.isEmpty) return base;
            final newNamed = <String, X>{};
            for (final e in c.named.entries) {
              if (e.key == 'motion' && e.value is MapX) {
                final mm = e.value as MapX;
                final mk = <String>[], mv = <X>[];
                for (var i = 0; i < mm.keys.length; i++) {
                  if (keptK.contains(mm.keys[i])) {
                    mk.add(mm.keys[i]);
                    mv.add(mm.items[i]);
                  }
                }
                if (mk.isNotEmpty) newNamed['motion'] = MapX(mk, mv);
              } else {
                newNamed[e.key] = pruneOwnScope(e.value, producible, activeToggle: activeToggle);
              }
            }
            return Call('context.state', pos: [base, MapX(keptK, keptV)], named: newNamed, ctorConst: false);
          case Call c:
            final rebuilt = c.rebuild(
              pos: [for (final p in c.pos) pruneOwnScope(p, producible, activeToggle: activeToggle)],
              named: {
                for (final e in c.named.entries)
                  e.key: pruneOwnScope(e.value, producible, activeToggle: activeToggle),
              },
            );
            if (rebuilt is! Sel &&
                rebuilt.name == 'MouseRegion' &&
                rebuilt.pos.isEmpty &&
                rebuilt.named.length == 3 &&
                rebuilt.named['cursor'] is Lit &&
                (rebuilt.named['cursor']! as Lit).code == 'MouseCursor.defer' &&
                rebuilt.named['opaque'] is Lit &&
                (rebuilt.named['opaque']! as Lit).code == 'false' &&
                rebuilt.named['child'] != null) {
              return rebuilt.named['child']!;
            }
            return rebuilt;
          case ListX l:
            return l.rebuild([for (final i in l.items) pruneOwnScope(i, producible, activeToggle: activeToggle)]);
          case Named nm:
            return Named(nm.name, pruneOwnScope(nm.inner, producible, activeToggle: activeToggle));
          case Fn f:
            return Fn(f.params, pruneOwnScope(f.body, producible, activeToggle: activeToggle));
          case Then t:
            return Then(pruneOwnScope(t.target, producible, activeToggle: activeToggle), t.suffix);
          case Pick p:
            return Pick(
              [for (final (s, v) in p.runs) (s, pruneOwnScope(v, producible, activeToggle: activeToggle))],
              p.tokens,
            );
          case Cond c:
            return c.withItem(pruneOwnScope(c.item, producible, activeToggle: activeToggle));
          case ForX f:
            return f.withParts(
              f.data == null ? null : pruneOwnScope(f.data!, producible, activeToggle: activeToggle),
              pruneOwnScope(f.body, producible, activeToggle: activeToggle),
            );
          default:
            return x;
        }
      }

      ({bool anyRead, Set<String> atoms}) scanOwnReads(X root) {
        var anyRead = false;
        final atoms = <String>{};
        final seen = Set<X>.identity();
        void addLocalKey(String k) {
          for (final part in k.split(' ')) {
            if (part.startsWith(':')) atoms.addAll(cssStateAtoms(part.substring(1)));
          }
        }

        void go(X x) {
          if (!seen.add(x)) return;
          switch (x) {
            case Ref r:
              go(r.body);
            case Call c when c.name == 'StateOwner':
              return;
            case Call c when c.name == 'context.state':
              anyRead = true;
              if (c.pos.length == 2 && c.pos[1] is MapX) {
                for (final k in (c.pos[1] as MapX).keys) {
                  addLocalKey(k);
                }
              }
              for (final p in c.pos) {
                go(p);
              }
              for (final v in c.named.values) {
                go(v);
              }
            case Call c:
              for (final p in c.pos) {
                go(p);
              }
              for (final v in c.named.values) {
                go(v);
              }
            case ListX l:
              for (final i in l.items) {
                go(i);
              }
            case Named nm:
              go(nm.inner);
            case Fn f:
              go(f.body);
            case Then t:
              go(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                go(v);
              }
            case Cond c:
              for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
                final k = m[1]!;
                if (k.startsWith(':') || k.contains(' :')) {
                  anyRead = true;
                  addLocalKey(k);
                }
              }
              go(c.item);
            case ForX f:
              if (f.data != null) go(f.data!);
              go(f.body);
            default:
          }
        }

        go(root);
        return (anyRead: anyRead, atoms: atoms);
      }

      ({Set<String> atoms, bool hasLocal}) scanOwnToggles(X root) {
        final atoms = <String>{};
        var hasLocal = false;
        final seen = Set<X>.identity();
        void go(X x) {
          if (!seen.add(x)) return;
          switch (x) {
            case Ref r:
              go(r.body);
            case Call c when c.name == 'StateOwner':
              return;
            case Call c when c.name == 'StateToggle':
              if (c.named['group'] == null) {
                final act = c.named['action'];
                if (act == null || (act is Lit && act.code == "'toggle'")) {
                  if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
                    final raw = tLit.code.substring(1, tLit.code.length - 1);
                    if (raw.startsWith(':') && !raw.contains(' ')) {
                      hasLocal = true;
                      atoms.addAll(cssStateAtoms(raw.substring(1)));
                    }
                  }
                }
              }
              for (final v in c.named.values) {
                go(v);
              }
            case Call c:
              for (final p in c.pos) {
                go(p);
              }
              for (final v in c.named.values) {
                go(v);
              }
            case ListX l:
              for (final i in l.items) {
                go(i);
              }
            case Named nm:
              go(nm.inner);
            case Fn f:
              go(f.body);
            case Then t:
              go(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                go(v);
              }
            case Cond c:
              go(c.item);
            case ForX f:
              if (f.data != null) go(f.data!);
              go(f.body);
            default:
          }
        }

        go(root);
        return (atoms: atoms, hasLocal: hasLocal);
      }

      final seenClean = Set<Ref>.identity();
      X cleanLocalOwners(X x) {
        switch (x) {
          case Ref r:
            if (seenClean.add(r)) r.body = cleanLocalOwners(r.body);
            return r;
          case Call c when c.name == 'StateOwner' &&
              !c.named.containsKey('id') &&
              !c.named.containsKey('controller'):
            var child = cleanLocalOwners(c.named['child']!);
            bool isTrueOrDynamic(String key) => c.named[key] != null && (c.named[key] is! Lit || (c.named[key]! as Lit).code == 'true');
            bool isConstTrue(String key) => c.named[key] is Lit && (c.named[key]! as Lit).code == 'true';
            final toggles = scanOwnToggles(child);
            final producible = <String>{
              if (isTrueOrDynamic('hover')) 'hover',
              if (isTrueOrDynamic('press')) 'active',
              if (isTrueOrDynamic('focus')) ...['focus', 'focus-visible', 'focus-within'],
              if (isTrueOrDynamic('within')) 'focus-within',
              ...toggles.atoms,
            };
            child = pruneOwnScope(child, producible);
            var cursor = c.named['cursor'];
            // Fold a collapsed constant inner MouseRegion cursor back onto StateOwner.
            if (cursor == null &&
                child is Call &&
                child.name == 'MouseRegion' &&
                child.pos.isEmpty &&
                child.named.length == 3 &&
                child.named['cursor'] is Lit &&
                child.named['opaque'] is Lit &&
                (child.named['opaque']! as Lit).code == 'false' &&
                child.named['child'] != null) {
              cursor = child.named['cursor'];
              child = child.named['child']!;
            }
            final reads = scanOwnReads(child);
            if (!reads.anyRead && !toggles.hasLocal) {
              final inner = unwrapRefNamed(child);
              final childHasClick = inner is Call && (inner.name == 'HtmlLink' || inner.name == 'StateToggle');
              if (cursor == null ||
                  (cursor is Lit &&
                      (cursor.code == 'MouseCursor.defer' ||
                          (cursor.code == 'SystemMouseCursors.click' && childHasClick)))) {
                return child;
              }
              return Call('MouseRegion', named: {'cursor': cursor, 'opaque': const Lit('false'), 'child': child});
            }
            final named = <String, X>{};
            for (final e in c.named.entries) {
              if (e.key == 'child' || e.key == 'cursor' || e.key == 'motion') continue;
              if (e.key == 'hover' && isConstTrue('hover') && !reads.atoms.contains('hover')) continue;
              if (e.key == 'press' && isConstTrue('press') && !reads.atoms.contains('active')) continue;
              if (e.key == 'focus' &&
                  isConstTrue('focus') &&
                  !reads.atoms.contains('focus') &&
                  !reads.atoms.contains('focus-visible')) {
                if (reads.atoms.contains('focus-within')) named['within'] = const Lit('true');
                continue;
              }
              if (e.key == 'within' && isConstTrue('within') && !reads.atoms.contains('focus-within')) continue;
              named[e.key] = e.value;
            }
            if (cursor != null && !(cursor is Lit && cursor.code == 'MouseCursor.defer')) {
              named['cursor'] = cursor;
            }
            if (c.named['motion'] case final MapX mm) {
              final mk = <String>[], mv = <X>[];
              for (var i = 0; i < mm.keys.length; i++) {
                if (localKeyReachable(mm.keys[i], reads.atoms)) {
                  mk.add(mm.keys[i]);
                  mv.add(mm.items[i]);
                }
              }
              if (mk.isNotEmpty) named['motion'] = MapX(mk, mv);
            }
            named['child'] = child;
            return Call('StateOwner', named: named, ctorConst: c.ctorConst);
          case Call c:
            return c.rebuild(
              pos: [for (final p in c.pos) cleanLocalOwners(p)],
              named: {for (final e in c.named.entries) e.key: cleanLocalOwners(e.value)},
            );
          case ListX l:
            return l.rebuild([for (final i in l.items) cleanLocalOwners(i)]);
          case Named nm:
            return Named(nm.name, cleanLocalOwners(nm.inner));
          case Fn f:
            return Fn(f.params, cleanLocalOwners(f.body));
          case Then t:
            return Then(cleanLocalOwners(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (s, v) in p.runs) (s, cleanLocalOwners(v))], p.tokens);
          case Cond c:
            return c.withItem(cleanLocalOwners(c.item));
          case ForX f:
            return f.withParts(f.data == null ? null : cleanLocalOwners(f.data!), cleanLocalOwners(f.body));
          default:
            return x;
        }
      }

      _tree = cleanLocalOwners(_tree!);

      // 4b. Canonicalize subtree-local checkboxes (`~toggle:checked`) and
      //     subtree-local radio groups (`~group:N`) onto their minimal enclosing
      //     non-root `Ref` BEFORE `_finishWidgets`, so repeated cards carrying
      //     per-card expand toggles or per-card radio pickers unify into one
      //     clean parameterized widget instead of exploding into N copies.
      if (!options.referenceOnly) {
        final blockedLocalOwners = <String>{'scheme'};
        for (final spec in _animSpecs.values) {
          blockedLocalOwners.add(spec.ownerName);
          for (final k in [...spec.pauseKeys, ...spec.resumeKeys]) {
            for (final part in _sk(k).split(' ')) {
              if (ownerOf(part) case (final name, _)) blockedLocalOwners.add(name);
            }
          }
        }
        for (final k in _anims.keys) {
          for (final part in _sk(k).split(' ')) {
            if (ownerOf(part) case (final name, _)) blockedLocalOwners.add(name);
          }
        }
        // Any owner that is an element with `popover` or `:target` or has pointer states stays global/named.
        for (final el in _elements) {
          if (el.id == null) continue;
          final oName = _so(el.id!);
          if (el.attrs.containsKey('popover')) blockedLocalOwners.add(oName);
        }
        final groupMemberOwners = <String, String>{}; // owner -> groupName
        final validLocalGroups = <String, ({List<String> owners, int initIdx})>{};
        for (final e in _stateGroups.entries) {
          final slots = e.value;
          if (slots.length < 2) continue;
          if (slots.any((s) => s.contains('|') || s.contains(' '))) continue;
          var ok = true;
          var initIdx = -1;
          final owners = <String>[];
          for (var i = 0; i < slots.length; i++) {
            final at = slots[i].indexOf(':');
            if (at <= 0) {
              ok = false;
              break;
            }
            final o = slots[i].substring(0, at);
            final a = slots[i].substring(at + 1);
            if (a != 'checked' && a != 'not(:checked)') {
              ok = false;
              break;
            }
            if (a == 'not(:checked)' && initIdx == -1) initIdx = i;
            owners.add(o);
          }
          if (!ok) continue;
          for (final o in owners) {
            if (groupMemberOwners.containsKey(o)) {
              ok = false;
              break;
            }
          }
          if (!ok) continue;
          for (final o in owners) {
            groupMemberOwners[o] = e.key;
          }
          validLocalGroups[e.key] = (owners: owners, initIdx: initIdx);
        }

        // Recount Ref occurrences after cleanLocalOwners.
        final refUseCnt = Map<Ref, int>.identity();
        final seenCnt = Set<X>.identity();
        void recountRefs(X x) {
          if (x is Ref) refUseCnt[x] = (refUseCnt[x] ?? 0) + 1;
          if (!seenCnt.add(x)) return;
          for (final k in _kids(x)) {
            recountRefs(k);
          }
        }

        recountRefs(_tree!);

        // Track lowest common ancestor Ref chain, read/write counts, and atoms per owner.
        final ownerRefPath = <String, List<Ref>>{};
        final ownerAtomsSeen = <String, Set<String>>{};
        final ownerReadCount = <String, int>{};
        final ownerToggleCount = <String, int>{};
        final ownerHasOwnStateOwner = <String>{};
        final ownerInitChecked = <String, bool>{};
        for (final el in _elements) {
          if (el.id == null) continue;
          final oName = _so(el.id!);
          if (el.control?['checked'] == true || el.attrs.containsKey('checked')) {
            ownerInitChecked[oName] = true;
          }
        }
        final rootRef = _tree is Ref ? _tree! as Ref : null;

        void recordOwnerPath(String owner, List<Ref> stack) {
          if (owner == 'scheme' || owner.isEmpty) return;
          final existing = ownerRefPath[owner];
          if (existing == null) {
            ownerRefPath[owner] = List<Ref>.of(stack);
          } else {
            var n = 0;
            while (n < existing.length && n < stack.length && identical(existing[n], stack[n])) {
              n++;
            }
            if (n < existing.length) existing.length = n;
          }
        }

        void recordKeyRefs(String key, List<Ref> stack, {required bool isRead}) {
          for (final part in key.split(' ')) {
            if (part.isEmpty || part == 'scheme:dark' || part.startsWith(':')) continue;
            if (ownerOf(part) case (final name, final at) when at == 0) {
              recordOwnerPath(name, stack);
              final atoms = cssStateAtoms(part.substring(name.length + 1));
              ownerAtomsSeen.putIfAbsent(name, () => <String>{}).addAll(atoms);
              if (atoms.contains('not(:checked)')) ownerInitChecked[name] = true;
              if (isRead) ownerReadCount[name] = (ownerReadCount[name] ?? 0) + 1;
            }
          }
        }

        final seenScanSub = Set<X>.identity();
        void scanSubtreeOwners(X x, List<Ref> stack) {
          switch (x) {
            case Ref r:
              if (refUseCnt[r] != 1) {
                // Shared Ref across multiple branches: record all owners under current stack without pushing r.
                if (!seenScanSub.add(r)) return;
                scanSubtreeOwners(r.body, stack);
                return;
              }
              stack.add(r);
              scanSubtreeOwners(r.body, stack);
              stack.removeLast();
            case Call c when c.name == 'StateOwner':
              if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
                final o = idLit.code.substring(1, idLit.code.length - 1);
                ownerHasOwnStateOwner.add(o);
                recordOwnerPath(o, stack);
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case Call c when c.name == 'StateToggle':
              if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
                final raw = tLit.code.substring(1, tLit.code.length - 1);
                if (!raw.startsWith(':') && !raw.contains(' ')) {
                  if (ownerOf(raw) case (final name, final at) when at == 0) {
                    recordOwnerPath(name, stack);
                    final atoms = cssStateAtoms(raw.substring(name.length + 1));
                    ownerAtomsSeen.putIfAbsent(name, () => <String>{}).addAll(atoms);
                    if (atoms.contains('not(:checked)')) ownerInitChecked[name] = true;
                    ownerToggleCount[name] = (ownerToggleCount[name] ?? 0) + 1;
                    final act = c.named['action'];
                    final isGroupToggle = c.named['group'] != null;
                    if (act != null &&
                        (act is! Lit ||
                            (isGroupToggle
                                ? (act.code != "'toggle'" && act.code != "'set'" && act.code != "'open'")
                                : act.code != "'toggle'"))) {
                      blockedLocalOwners.add(name);
                    }
                    final onCh = c.named['onChanged'];
                    if (onCh != null && !(options.sourceShapeOnly && onCh is Tap)) {
                      blockedLocalOwners.add(name);
                    }
                  }
                }
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                c.pos.length >= 2 &&
                c.pos.last is MapX:
              final map = c.pos.last as MapX;
              for (final k in map.keys) {
                recordKeyRefs(k, stack, isRead: true);
              }
              for (final p in c.pos) {
                scanSubtreeOwners(p, stack);
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case Call c when c.name == 'CssStates.activate' || c.name == 'CssStates.setOwnerState':
              if (c.pos.length >= 2 && c.pos[1] is Lit) {
                final raw = (c.pos[1] as Lit).code;
                if (raw.length >= 2 && raw.startsWith("'")) {
                  final body = raw.substring(1, raw.length - 1);
                  if (ownerOf(body) case (final name, _)) {
                    blockedLocalOwners.add(name);
                  } else if (_isStateOwner(body)) {
                    blockedLocalOwners.add(body);
                  }
                }
              }
              for (final p in c.pos) {
                scanSubtreeOwners(p, stack);
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case Call c:
              for (final p in c.pos) {
                scanSubtreeOwners(p, stack);
              }
              for (final v in c.named.values) {
                scanSubtreeOwners(v, stack);
              }
            case MapX m:
              for (final i in m.items) {
                scanSubtreeOwners(i, stack);
              }
            case ListX l:
              for (final i in l.items) {
                scanSubtreeOwners(i, stack);
              }
            case Named nm:
              scanSubtreeOwners(nm.inner, stack);
            case Fn f:
              scanSubtreeOwners(f.body, stack);
            case Then t:
              scanSubtreeOwners(t.target, stack);
            case Pick p:
              for (final (_, v) in p.runs) {
                scanSubtreeOwners(v, stack);
              }
            case Cond c:
              for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
                recordKeyRefs(m[1]!, stack, isRead: true);
              }
              scanSubtreeOwners(c.item, stack);
            case ForX f:
              if (f.data != null) scanSubtreeOwners(f.data!, stack);
              scanSubtreeOwners(f.body, stack);
            default:
          }
        }

        scanSubtreeOwners(_tree!, <Ref>[]);

        // Select non-overlapping subtree-local checkboxes (`~toggle:checked`).
        final refAncestors = Map<Ref, Set<Ref>>.identity();
        void indexAncestors(X x, List<Ref> stack) {
          if (x is Ref) {
            if (refUseCnt[x] != 1) return;
            refAncestors[x] = Set<Ref>.identity()..addAll(stack);
            stack.add(x);
            indexAncestors(x.body, stack);
            stack.removeLast();
            return;
          }
          for (final k in _kids(x)) {
            indexAncestors(k, stack);
          }
        }

        indexAncestors(_tree!, <Ref>[]);

        final localToggleByRef = Map<Ref, ({String owner, bool initChecked})>.identity();
        final toggleCandidates = <(Ref, String, bool, int)>[]; // (ref, owner, init, depth)
        for (final e in ownerRefPath.entries) {
          final o = e.key;
          if (blockedLocalOwners.contains(o) ||
              groupMemberOwners.containsKey(o) ||
              ownerHasOwnStateOwner.contains(o)) {
            continue;
          }
          if ((ownerToggleCount[o] ?? 0) == 0 || (ownerReadCount[o] ?? 0) == 0) continue;
          final atoms = ownerAtomsSeen[o] ?? const <String>{};
          if (atoms.isEmpty || !atoms.every((a) => a == 'checked' || a == 'not(:checked)')) continue;
          final path = e.value;
          // Need a non-root Ref (depth >= 2 when root is a Ref, or depth >= 1 otherwise).
          final minLen = rootRef != null ? 2 : 1;
          if (path.length < minLen) continue;
          final targetRef = path.last;
          if (identical(targetRef, rootRef) || refUseCnt[targetRef] != 1) continue;
          toggleCandidates.add((targetRef, o, ownerInitChecked[o] ?? false, path.length));
        }
        String? repeatKey(Ref r) {
          if (_identity(r) case final id?) return 'id:$id';
          final n = _refNode[r];
          if (n?.parent case final p?) return 'sib:${identityHashCode(p)}:${n!.tag}';
          return null;
        }

        // Only canonicalize toggles/radio-groups that appear on repeated (>= 2)
        // same-identity or sibling subtrees so single-use groups keep their
        // semantic names or lower directly via `stateful.dart`.
        final toggleKeyCounts = <String, int>{};
        for (final (targetRef, _, _, _) in toggleCandidates) {
          if (repeatKey(targetRef) case final rk?) {
            toggleKeyCounts[rk] = (toggleKeyCounts[rk] ?? 0) + 1;
          }
        }
        // Prefer deepest (most tightly scoped) candidates first; skip overlapping Refs.
        toggleCandidates.sort((a, b) => b.$4.compareTo(a.$4));
        for (final (targetRef, owner, initChecked, _) in toggleCandidates) {
          final rk = repeatKey(targetRef);
          if (rk == null || (toggleKeyCounts[rk] ?? 0) < 2) continue;
          if (localToggleByRef.containsKey(targetRef)) continue;
          final ancs = refAncestors[targetRef] ?? const <Ref>{};
          final overlaps = localToggleByRef.keys.any(
            (existing) => ancs.contains(existing) || (refAncestors[existing]?.contains(targetRef) ?? false),
          );
          if (overlaps) continue;
          localToggleByRef[targetRef] = (owner: owner, initChecked: initChecked);
        }

        // Select non-overlapping subtree-local radio groups (`~group:N`).
        final localGroupByRef = Map<Ref, ({String groupName, List<String> owners, int initIdx})>.identity();
        final groupCandidates = <(Ref, String, List<String>, int, int)>[];
        for (final e in validLocalGroups.entries) {
          final gName = e.key;
          final owners = e.value.owners;
          final initIdx = e.value.initIdx;
          if (owners.any(
            (o) =>
                blockedLocalOwners.contains(o) ||
                ownerHasOwnStateOwner.contains(o) ||
                !ownerRefPath.containsKey(o) ||
                !(ownerAtomsSeen[o] ?? const <String>{}).every((a) => a == 'checked' || a == 'not(:checked)'),
          )) {
            continue;
          }
          if (!owners.any((o) => (ownerToggleCount[o] ?? 0) > 0)) continue;
          if (!owners.any((o) => (ownerReadCount[o] ?? 0) > 0)) continue;
          // LCA path across all owners in the radio group.
          final common = List<Ref>.of(ownerRefPath[owners.first]!);
          for (var i = 1; i < owners.length; i++) {
            final p = ownerRefPath[owners[i]]!;
            var n = 0;
            while (n < common.length && n < p.length && identical(common[n], p[n])) {
              n++;
            }
            common.length = n;
          }
          final minLen = rootRef != null ? 2 : 1;
          if (common.length < minLen) continue;
          final targetRef = common.last;
          if (identical(targetRef, rootRef) || refUseCnt[targetRef] != 1) continue;
          groupCandidates.add((targetRef, gName, owners, initIdx, common.length));
        }
        final groupKeyCounts = <String, int>{};
        for (final (targetRef, _, _, _, _) in groupCandidates) {
          if (repeatKey(targetRef) case final rk?) {
            groupKeyCounts[rk] = (groupKeyCounts[rk] ?? 0) + 1;
          }
        }
        groupCandidates.sort((a, b) => b.$5.compareTo(a.$5));
        for (final (targetRef, gName, owners, initIdx, _) in groupCandidates) {
          final rk = repeatKey(targetRef);
          if (rk == null || (groupKeyCounts[rk] ?? 0) < 2) continue;
          if (localGroupByRef.containsKey(targetRef)) continue;
          final ancs = refAncestors[targetRef] ?? const <Ref>{};
          final overlaps = localGroupByRef.keys.any(
            (existing) => ancs.contains(existing) || (refAncestors[existing]?.contains(targetRef) ?? false),
          );
          if (overlaps) continue;
          localGroupByRef[targetRef] = (groupName: gName, owners: owners, initIdx: initIdx);
        }

        if (localToggleByRef.isNotEmpty || localGroupByRef.isNotEmpty) {
          for (final g in localGroupByRef.values) {
            _stateGroups.remove(g.groupName);
          }

          String rewriteScopedKey(String key, String? toggleOwner, Map<String, int>? groupSlotByOwner) {
            final parts = key.split(' ');
            var changed = false;
            for (var i = 0; i < parts.length; i++) {
              final part = parts[i];
              if (part.isEmpty || part == 'scheme:dark' || part.startsWith(':')) continue;
              if (ownerOf(part) case (final name, final at) when at == 0) {
                final rest = part.substring(name.length + 1);
                if (toggleOwner != null && name == toggleOwner) {
                  parts[i] = '~toggle:$rest';
                  changed = true;
                } else if (groupSlotByOwner != null && groupSlotByOwner.containsKey(name)) {
                  final idx = groupSlotByOwner[name]!;
                  final isNeg = rest.startsWith('not(:') && rest.endsWith(')');
                  parts[i] = isNeg ? '~group:not(:$idx)' : '~group:$idx';
                  changed = true;
                }
              }
            }
            return changed ? parts.join(' ') : key;
          }

          final seenRewrite = Map<Ref, Set<(String?, Map<String, int>?)>>.identity();
          final wrappedToggleRefs = Set<Ref>.identity();
          final wrappedGroupRefs = Set<Ref>.identity();
          X rewriteSubtree(X x, String? toggleOwner, Map<String, int>? groupSlotByOwner) {
            switch (x) {
              case Ref r:
                final tInfo = localToggleByRef[r];
                final gInfo = localGroupByRef[r];
                final nextToggle = tInfo?.owner ?? toggleOwner;
                final nextGroup = gInfo == null
                    ? groupSlotByOwner
                    : {for (var i = 0; i < gInfo.owners.length; i++) gInfo.owners[i]: i};
                if (!(seenRewrite[r] ??= <(String?, Map<String, int>?)>{}).add((nextToggle, nextGroup))) {
                  return r;
                }
                if (nextToggle != null || nextGroup != null) {
                  var body = rewriteSubtree(r.body, nextToggle, nextGroup);
                  if (gInfo != null && wrappedGroupRefs.add(r)) {
                    body = Call(
                      'StateOwner',
                      named: {'localGroup': Lit("'${gInfo.owners.length}:${gInfo.initIdx}'"), 'child': body},
                      ctorConst: false,
                    );
                  }
                  if (tInfo != null && wrappedToggleRefs.add(r)) {
                    body = Call(
                      'StateOwner',
                      named: {'localToggle': Lit('${tInfo.initChecked}'), 'child': body},
                      ctorConst: false,
                    );
                  }
                  r.body = body;
                } else {
                  r.body = rewriteSubtree(r.body, toggleOwner, groupSlotByOwner);
                }
                return r;
              case Call c when c.name == 'StateToggle' && (toggleOwner != null || groupSlotByOwner != null):
                final rawLit = c.named['toggle'];
                if (rawLit is Lit && rawLit.code.length >= 2 && rawLit.code.startsWith("'")) {
                  final raw = rawLit.code.substring(1, rawLit.code.length - 1);
                  final nextRaw = rewriteScopedKey(raw, toggleOwner, groupSlotByOwner);
                  if (nextRaw != raw) {
                    final newNamed = <String, X>{};
                    for (final e in c.named.entries) {
                      if (e.key == 'toggle') {
                        newNamed['toggle'] = Lit(str(nextRaw));
                      } else if (e.key == 'group' && nextRaw.startsWith('~group:')) {
                        continue;
                      } else {
                        newNamed[e.key] = rewriteSubtree(e.value, toggleOwner, groupSlotByOwner);
                      }
                    }
                    return c.rebuild(named: newNamed);
                  }
                }
                return c.rebuild(
                  pos: [for (final p in c.pos) rewriteSubtree(p, toggleOwner, groupSlotByOwner)],
                  named: {for (final e in c.named.entries) e.key: rewriteSubtree(e.value, toggleOwner, groupSlotByOwner)},
                );
              case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                  c.pos.length >= 2 &&
                  c.pos.last is MapX &&
                  (toggleOwner != null || groupSlotByOwner != null):
                final map = c.pos.last as MapX;
                final newKeys = [for (final k in map.keys) rewriteScopedKey(k, toggleOwner, groupSlotByOwner)];
                final anyKeyChanged = [for (var i = 0; i < map.keys.length; i++) newKeys[i] != map.keys[i]].any((b) => b);
                final newItems = [for (final it in map.items) rewriteSubtree(it, toggleOwner, groupSlotByOwner)];
                final baseVal = rewriteSubtree(c.pos[c.pos.length - 2], toggleOwner, groupSlotByOwner);
                // When rewriting `context.stateOf(holder, base, map)` to scoped keys,
                // inline any `_motion` timing from `holder` onto `context.state` so
                // transitions stay intact AND `holder` no longer splits widget shapes.
                if (anyKeyChanged &&
                    c.name == 'context.stateOf' &&
                    c.pos.length == 3 &&
                    c.pos[0] is Lit &&
                    c.named.isEmpty) {
                  final hc = (c.pos[0] as Lit).code;
                  final holder = hc.length >= 2 && hc.startsWith("'") ? hc.substring(1, hc.length - 1) : '';
                  final holderTimings = [for (final k in map.keys) motionByKey[holder]?[k]];
                  final unique = holderTimings.toSet();
                  if (unique.length == 1) {
                    final t = unique.first;
                    return Call(
                      'context.state',
                      pos: [baseVal, MapX(newKeys, newItems)],
                      named: t == null ? const {} : {'timing': timingLit(t)},
                      ctorConst: false,
                    )..why = c.why;
                  }
                  final mk = <String>[];
                  final mv = <X>[];
                  for (var i = 0; i < newKeys.length; i++) {
                    if (holderTimings[i] case final t?) {
                      mk.add(newKeys[i]);
                      mv.add(timingLit(t, standalone: false));
                    }
                  }
                  return Call(
                    'context.state',
                    pos: [baseVal, MapX(newKeys, newItems)],
                    named: mk.isEmpty ? const {} : {'motion': MapX(mk, mv)},
                    ctorConst: false,
                  )..why = c.why;
                }
                final newPos = [
                  for (var i = 0; i < c.pos.length - 1; i++) rewriteSubtree(c.pos[i], toggleOwner, groupSlotByOwner),
                  MapX(newKeys, newItems),
                ];
                final newNamed = <String, X>{};
                for (final e in c.named.entries) {
                  if (e.key == 'motion' && e.value is MapX) {
                    final mm = e.value as MapX;
                    newNamed['motion'] = MapX(
                      [for (final k in mm.keys) rewriteScopedKey(k, toggleOwner, groupSlotByOwner)],
                      mm.items,
                    );
                  } else {
                    newNamed[e.key] = rewriteSubtree(e.value, toggleOwner, groupSlotByOwner);
                  }
                }
                return c.rebuild(pos: newPos, named: newNamed);
              case Call c:
                return c.rebuild(
                  pos: [for (final p in c.pos) rewriteSubtree(p, toggleOwner, groupSlotByOwner)],
                  named: {for (final e in c.named.entries) e.key: rewriteSubtree(e.value, toggleOwner, groupSlotByOwner)},
                );
              case ListX l:
                return l.rebuild([for (final i in l.items) rewriteSubtree(i, toggleOwner, groupSlotByOwner)]);
              case Named nm:
                return Named(nm.name, rewriteSubtree(nm.inner, toggleOwner, groupSlotByOwner));
              case Fn f:
                return Fn(f.params, rewriteSubtree(f.body, toggleOwner, groupSlotByOwner));
              case Then t:
                return Then(rewriteSubtree(t.target, toggleOwner, groupSlotByOwner), t.suffix);
              case Pick p:
                return Pick(
                  [for (final (s, v) in p.runs) (s, rewriteSubtree(v, toggleOwner, groupSlotByOwner))],
                  p.tokens,
                );
              case Cond c:
                final nextTest = (toggleOwner != null || groupSlotByOwner != null)
                    ? c.test.replaceAllMapped(
                        RegExp(r"context\.isOn\('([^']*)'\)"),
                        (m) => "context.isOn('${rewriteScopedKey(m[1]!, toggleOwner, groupSlotByOwner)}')",
                      )
                    : c.test;
                return c.withParts(
                  nextTest,
                  rewriteSubtree(c.item, toggleOwner, groupSlotByOwner),
                  disjointTags: c.disjointTags,
                  emitterOwned: c.emitterOwned,
                );
              case ForX f:
                return f.withParts(
                  f.data == null ? null : rewriteSubtree(f.data!, toggleOwner, groupSlotByOwner),
                  rewriteSubtree(f.body, toggleOwner, groupSlotByOwner),
                );
              default:
                return x;
            }
          }

          _tree = rewriteSubtree(_tree!, null, null);
        }
      }

      // 5. Allow repeated leaf interactive elements whose root is an active
      // anonymous `StateOwner` (e.g. hoverable `<a>`/`<button>` links) to share one widget.
      if (!options.referenceOnly) {
        final seenEx = Set<Ref>.identity();
        void markExtractable(X x) {
          switch (x) {
            case Ref r:
              if (!seenEx.add(r)) return;
              if (!r.pinned && !r.extractable) {
                final b = r.body is Named ? (r.body as Named).inner : r.body;
                if (b is Call &&
                    b.name == 'StateOwner' &&
                    !b.named.containsKey('id') &&
                    !b.named.containsKey('controller')) {
                  r.extractable = true;
                }
              }
              markExtractable(r.body);
            case Call c:
              for (final p in c.pos) {
                markExtractable(p);
              }
              for (final v in c.named.values) {
                markExtractable(v);
              }
            case ListX l:
              for (final i in l.items) {
                markExtractable(i);
              }
            case Named nm:
              markExtractable(nm.inner);
            case Fn f:
              markExtractable(f.body);
            case Then t:
              markExtractable(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                markExtractable(v);
              }
            case Cond c:
              markExtractable(c.item);
            case ForX f:
              if (f.data != null) markExtractable(f.data!);
              markExtractable(f.body);
            default:
          }
        }

        markExtractable(_tree!);
      }
      _pruneUnusedTimingNames();
    }
    _collectRefs();
  }

  /// One widget per element whatever the band or state: an element that
  /// two widgets draw side by side (not one inside the other, as an
  /// element's body is) is a subtree a fork copies. Counted in [stats].
  void _countCopies() {
    final copies = <String, Set<Ref>>{};
    final seen = Set<Ref>.identity();
    void walk(X x, Set<String> inside) {
      switch (x) {
        case Ref r:
          if (r.id.isNotEmpty && !inside.contains(r.id)) (copies[r.id] ??= Set.identity()).add(r);
          if (seen.add(r)) walk(r.body, r.id.isEmpty ? inside : {...inside, r.id});
        case Call c:
          for (final p in c.pos) {
            walk(p, inside);
          }
          for (final v in c.named.values) {
            walk(v, inside);
          }
        case MapX m:
          for (final i in m.items) {
            walk(i, inside);
          }
        case ListX l:
          for (final i in l.items) {
            walk(i, inside);
          }
        case Named nm:
          walk(nm.inner, inside);
        case Fn f:
          walk(f.body, inside);
        case Then t:
          walk(t.target, inside);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v, inside);
          }
        case Cond c:
          walk(c.item, inside);
        case ForX f:
          if (f.data != null) walk(f.data!, inside);
          walk(f.body, inside);
        default:
      }
    }

    walk(_tree!, const {});
    for (final MapEntry(:key, :value) in copies.entries) {
      if (value.length > 1) {
        stats.gap('an element that is more than one widget');
        copiedIds.add(key);
      }
    }
  }

  /// The elements [_countCopies] found drawn by more than one widget.
  final List<String> copiedIds = [];

  /// What the merges leave longer than it need be: a scale the same on
  /// both axes, under every state and band, is `scale:`.
  static const _infWidth = 1 << 30;

  static bool? _narrowDark(String test) {
    if (test.contains('||')) return null;
    for (final raw in test.split('&&')) {
      final p = raw.trim();
      if (p == 'context.isDark' || p == "context.isOn('scheme:dark')") return true;
      if (p == '!context.isDark' || p == "!context.isOn('scheme:dark')") return false;
    }
    return null;
  }

  static (int, int)? _narrowWidth(String test, int lo, int hi) {
    if (test.contains('||')) return null;
    final parts = test.split('&&').map((s) => s.trim()).toList();
    var nLo = lo, nHi = hi;
    var matched = false;
    final ge = RegExp('^${RegExp.escape(viewportWidth)}\\s*>=\\s*(\\d+)\$');
    final lt = RegExp('^${RegExp.escape(viewportWidth)}\\s*<\\s*(\\d+)\$');
    for (final p in parts) {
      if (ge.firstMatch(p) case final m?) {
        nLo = math.max(nLo, int.parse(m[1]!));
        matched = true;
      } else if (lt.firstMatch(p) case final m?) {
        nHi = math.min(nHi, int.parse(m[1]!));
        matched = true;
      }
    }
    return matched ? (nLo, nHi) : null;
  }

  static double? _staticNum(X? x) => switch (x) {
    Tok t => _staticNum(t.value),
    Lit l => double.tryParse(l.code.trim()),
    _ => null,
  };

  static bool _sameQuad((double, double, double, double) a, (double, double, double, double) b) =>
      (a.$1 - b.$1).abs() < 1e-9 &&
      (a.$2 - b.$2).abs() < 1e-9 &&
      (a.$3 - b.$3).abs() < 1e-9 &&
      (a.$4 - b.$4).abs() < 1e-9;

  static (double, double, double, double)? _allSameQuad(Iterable<X?> xs) {
    (double, double, double, double)? first;
    for (final x in xs) {
      final q = _staticBorderWidths(x);
      if (q == null) return null;
      if (first == null) {
        first = q;
      } else if (!_sameQuad(first, q)) {
        return null;
      }
    }
    return first;
  }

  static Iterable<X>? _stateValues(Call c) {
    if (c.pos.isEmpty || c.pos.last is! MapX) return null;
    final items = (c.pos.last as MapX).items;
    if (c.name == 'context.state') {
      if (c.pos.length == 1) return items;
      if (c.pos.length == 2) return [c.pos[0], ...items];
    } else if (c.name == 'context.stateOf') {
      if (c.pos.length == 2) return items;
      if (c.pos.length == 3) return [c.pos[1], ...items];
    }
    return null;
  }

  static double? _staticBorderSideWidth(X? x) {
    if (x == null) return 0.0;
    if (x is Tok) return _staticBorderSideWidth(x.value);
    if (x is Lit && (x.code == 'BorderSide.none' || x.code == 'null')) return 0.0;
    if (x is Call && x.name == 'BorderSide' && x.pos.isEmpty) {
      if (!x.named.keys.every((k) => k == 'color' || k == 'width')) return null;
      if (!x.named.containsKey('width')) return 1.0;
      return _staticNum(x.named['width']);
    }
    if (x is Call && x.name == darkScheme && x.pos.length == 2) {
      final a = _staticBorderSideWidth(x.pos[0]), b = _staticBorderSideWidth(x.pos[1]);
      return a != null && b != null && (a - b).abs() < 1e-9 ? a : null;
    }
    if (x is Call && (x.name == 'context.state' || x.name == 'context.stateOf')) {
      final vals = _stateValues(x);
      if (vals == null || vals.isEmpty) return null;
      double? first;
      for (final v in vals) {
        final w = _staticBorderSideWidth(v);
        if (w == null) return null;
        if (first == null) {
          first = w;
        } else if ((w - first).abs() >= 1e-9) {
          return null;
        }
      }
      return first;
    }
    return null;
  }

  static (double, double, double, double)? _staticBorderExpr(X? x) {
    if (x == null) return (0.0, 0.0, 0.0, 0.0);
    if (x is Tok) return _staticBorderExpr(x.value);
    if (x is Lit && x.code == 'null') return (0.0, 0.0, 0.0, 0.0);
    if (x is Call) {
      if ((x.name == 'Border.fromBorderSide' || x.name == 'DashedBorder.fromBorderSide') &&
          x.pos.length == 1 &&
          x.named.isEmpty) {
        final w = _staticBorderSideWidth(x.pos.single);
        return w == null ? null : (w, w, w, w);
      }
      if (x.name == 'Border.all' && x.pos.isEmpty && x.named.keys.every((k) => k == 'color' || k == 'width')) {
        final w = x.named.containsKey('width') ? _staticNum(x.named['width']) : 1.0;
        return w == null ? null : (w, w, w, w);
      }
      if ((x.name == 'Border' || x.name == 'DashedBorder') &&
          x.pos.isEmpty &&
          x.named.keys.every((k) => k == 'left' || k == 'top' || k == 'right' || k == 'bottom')) {
        final l = _staticBorderSideWidth(x.named['left']);
        final t = _staticBorderSideWidth(x.named['top']);
        final r = _staticBorderSideWidth(x.named['right']);
        final b = _staticBorderSideWidth(x.named['bottom']);
        if (l == null || t == null || r == null || b == null) return null;
        return (l, t, r, b);
      }
      if (x.name == darkScheme && x.pos.length == 2) {
        final a = _staticBorderExpr(x.pos[0]), b = _staticBorderExpr(x.pos[1]);
        return a != null && b != null && _sameQuad(a, b) ? a : null;
      }
      if (x.name == 'context.state' || x.name == 'context.stateOf') {
        final vals = _stateValues(x);
        if (vals == null || vals.isEmpty) return null;
        (double, double, double, double)? first;
        for (final v in vals) {
          final q = _staticBorderExpr(v);
          if (q == null) return null;
          if (first == null) {
            first = q;
          } else if (!_sameQuad(q, first)) {
            return null;
          }
        }
        return first;
      }
    }
    return null;
  }

  /// Exact static `(left, top, right, bottom)` border widths of a [Decoration]
  /// expression when every state/scheme/band branch has the same constant
  /// standard [Border] dimensions (or `(0, 0, 0, 0)` when borderless), or null
  /// when border widths are unknown or vary across branches.
  static X? _staticBoxDecorationRadius(X? x) => switch (x) {
    Tok t => _staticBoxDecorationRadius(t.value),
    Call c when c.name == 'BoxDecoration' && c.named['shape'] == null => c.named['borderRadius'],
    _ => null,
  };

  static bool _isPlainRectDecoration(X? x) => switch (x) {
    Tok t => _isPlainRectDecoration(t.value),
    Call c when c.name == 'BoxDecoration' => c.named['shape'] == null && c.named['borderRadius'] == null,
    _ => false,
  };

  static bool _containsBackdropFilter(X? x) {
    if (x == null) return false;
    var found = false;
    final seen = Set<X>.identity();
    void walk(X cur) {
      if (found || !seen.add(cur)) return;
      if (cur is Ref) {
        if (cur.call == null) walk(cur.body);
        return;
      }
      if (cur is Call && (cur.name == 'BackdropFilter' || cur.name == 'ClippedBackdropBlur')) {
        found = true;
        return;
      }
      cur.visitChildren(walk);
    }

    walk(x);
    return found;
  }

  static final _borderWidthCache = Expando<((double, double, double, double)?,)>();

  static (double, double, double, double)? _staticBorderWidths(X? x) {
    if (x == null) return (0.0, 0.0, 0.0, 0.0);
    if (x is Lit) return x.code == 'null' ? (0.0, 0.0, 0.0, 0.0) : null;
    if (_borderWidthCache[x] case final hit?) return hit.$1;
    final res = switch (x) {
      Tok t => _staticBorderWidths(t.value),
      Call c when c.name == 'BoxDecoration' => _staticBorderExpr(c.named['border']),
      Call c when c.name == darkScheme && c.pos.length == 2 => _allSameQuad(c.pos),
      Call c when c.name == 'context.state' || c.name == 'context.stateOf' => () {
        final vals = _stateValues(c);
        return vals == null || vals.isEmpty ? null : _allSameQuad(vals);
      }(),
      Pick p when p.runs.isNotEmpty => _allSameQuad([for (final r in p.runs) r.$2]),
      Sel s => _allSameQuad([s.on, s.off]),
      _ => null,
    };
    _borderWidthCache[x] = (res,);
    return res;
  }

  static (double, double, double, double)? _staticEdgeInsets(X? x) {
    if (x == null) return null;
    if (x is Tok) return _staticEdgeInsets(x.value);
    if (x is Lit && x.code == 'EdgeInsets.zero') return (0.0, 0.0, 0.0, 0.0);
    if (x is! Call) return null;
    if (x.name == 'EdgeInsets.all' && x.pos.length == 1 && x.named.isEmpty) {
      final v = _staticNum(x.pos.single);
      return v == null ? null : (v, v, v, v);
    }
    if (x.name == 'EdgeInsets.symmetric' &&
        x.pos.isEmpty &&
        x.named.keys.every((k) => k == 'horizontal' || k == 'vertical')) {
      final h = x.named.containsKey('horizontal') ? _staticNum(x.named['horizontal']) : 0.0;
      final v = x.named.containsKey('vertical') ? _staticNum(x.named['vertical']) : 0.0;
      return h == null || v == null ? null : (h, v, h, v);
    }
    if (x.name == 'EdgeInsets.only' &&
        x.pos.isEmpty &&
        x.named.keys.every((k) => k == 'left' || k == 'top' || k == 'right' || k == 'bottom')) {
      final l = x.named.containsKey('left') ? _staticNum(x.named['left']) : 0.0;
      final t = x.named.containsKey('top') ? _staticNum(x.named['top']) : 0.0;
      final r = x.named.containsKey('right') ? _staticNum(x.named['right']) : 0.0;
      final b = x.named.containsKey('bottom') ? _staticNum(x.named['bottom']) : 0.0;
      return l == null || t == null || r == null || b == null ? null : (l, t, r, b);
    }
    if (x.name == 'EdgeInsets.fromLTRB' && x.pos.length == 4 && x.named.isEmpty) {
      final l = _staticNum(x.pos[0]);
      final t = _staticNum(x.pos[1]);
      final r = _staticNum(x.pos[2]);
      final b = _staticNum(x.pos[3]);
      return l == null || t == null || r == null || b == null ? null : (l, t, r, b);
    }
    return null;
  }

  static ({X alignment, X child})? _plainAlign(X? x) {
    if (x is! Call || x.pos.isNotEmpty) return null;
    if (x.named['key'] != null || x.named['widthFactor'] != null || x.named['heightFactor'] != null) return null;
    final child = x.named['child'];
    if (child == null) return null;
    if (x.name == 'Center' && x.named.keys.every((k) => k == 'child')) {
      return (alignment: const Lit('Alignment.center'), child: child);
    }
    if (x.name == 'Align' && x.named.keys.every((k) => k == 'alignment' || k == 'child')) {
      return (alignment: x.named['alignment'] ?? const Lit('Alignment.center'), child: child);
    }
    return null;
  }

  static Call? _plainPadding(X? x) {
    if (x is! Call || x.name != 'Padding' || x.pos.isNotEmpty) return null;
    if (x.named['key'] != null) return null;
    if (!x.named.keys.every((k) => k == 'padding' || k == 'child')) return null;
    return x.named['child'] != null ? x : null;
  }

  Call _fuseContainer(Call c, {bool peelInlineRefs = false}) {
    if (options.referenceOnly || c.pos.isNotEmpty) return c;
    // Peel through an internal un-extracted `...Body` Ref sitting between
    // `_decorated` and `_pad` (emitter.dart:1275), or any inline (un-extracted)
    // Ref during the final post-extraction sweep.
    X? peel(X? x) {
      var cur = x;
      while (cur is Ref &&
          ((peelInlineRefs && cur.call == null) || (!cur.forced && !cur.extractable))) {
        cur = cur.body;
      }
      return cur;
    }

    final inner = peel(c.named['child']);
    if (inner is! Call || inner.named['key'] != null) return c;
    final key = c.named['key'];
    // Fuse `SizedBox(width: W, height: H, child: SvgPicture.string(svg, ...))` into
    // `SvgPicture.string(svg, width: W, height: H, ...)` when finite dimensions aren't already set.
    // `vector_graphics`'s `VectorGraphic.build` overwrites `width` with
    // `height * pictureAspect` whenever `height != null`, so only fuse BOTH
    // `width` and `height` when `fit == null` AND the SVG's natural aspect ratio
    // matches `W / H` (otherwise keep `SizedBox` so tight constraints hold `W`).
    bool svgAspectMatches(X svgPos, X wX, X hX) {
      final w = _staticNum(wX), h = _staticNum(hX);
      if (w == null || h == null || w <= 0 || h <= 0) return false;
      if (svgPos is! Lit) return false;
      String? markup;
      for (final e in _svgs.entries) {
        if (e.value == svgPos.code) {
          markup = e.key;
          break;
        }
      }
      if (markup == null) return false;
      final open = RegExp(r'<svg\b[^>]*>', caseSensitive: false).firstMatch(markup)?[0];
      if (open == null) return false;
      final vb = RegExp(r'''viewBox\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(open)?[1];
      double? natW, natH;
      if (vb != null) {
        final parts = vb.trim().split(RegExp(r'[\s,]+'));
        if (parts.length == 4) {
          natW = double.tryParse(parts[2]);
          natH = double.tryParse(parts[3]);
        }
      }
      if (natW == null || natH == null || natW <= 0 || natH <= 0) {
        final wm = RegExp(r'''\bwidth\s*=\s*["']([0-9.]+)(?:px)?["']''', caseSensitive: false).firstMatch(open)?[1];
        final hm = RegExp(r'''\bheight\s*=\s*["']([0-9.]+)(?:px)?["']''', caseSensitive: false).firstMatch(open)?[1];
        natW = wm == null ? null : double.tryParse(wm);
        natH = hm == null ? null : double.tryParse(hm);
      }
      if (natW == null || natH == null || natW <= 0 || natH <= 0) return false;
      final natAspect = natW / natH;
      final boxAspect = w / h;
      return (boxAspect - natAspect).abs() / natAspect <= 0.005;
    }

    if (c.name == 'SizedBox' &&
        (c.named['width'] != null || c.named['height'] != null) &&
        c.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child' || k == 'key') &&
        inner.name == 'SvgPicture.string' &&
        inner.pos.length == 1 &&
        inner.named['width'] == null &&
        inner.named['height'] == null &&
        (c.named['width'] == null ||
            c.named['height'] == null ||
            (inner.named['fit'] == null && svgAspectMatches(inner.pos.first, c.named['width']!, c.named['height']!)))) {
      return Call(
        'SvgPicture.string',
        pos: inner.pos,
        named: {
          if (key != null) 'key': key,
          if (c.named['width'] != null) 'width': c.named['width']!,
          if (c.named['height'] != null) 'height': c.named['height']!,
          ...inner.named,
        },
        ctorConst: inner.ctorConst,
      )..why = c.why ?? inner.why;
    }
    if (inner.pos.isNotEmpty) return c;
    if (c.name == 'DecoratedBox' &&
        c.named['position'] == null &&
        c.named.keys.every((k) => k == 'decoration' || k == 'child' || k == 'key')) {
      final bw = _staticBorderWidths(c.named['decoration']);
      if (bw != null) {
        final borderless = _sameQuad(bw, (0.0, 0.0, 0.0, 0.0));
        if (borderless) {
          // Fuse `DecoratedBox(decoration: D, child: ClipRRect/ClipRect(child: ...))`
          // into `Container(decoration: D, clipBehavior: .antiAlias / .hardEdge, ...)`
          // when D has no border, matching borderRadius (or plain rect), and no
          // BackdropFilter inside (Flutter's Container clips inside DecoratedBox
          // and outside Padding, preserving boxShadow outside the clip).
          if ((inner.name == 'ClipRRect' || inner.name == 'ClipRect') &&
              inner.named['clipper'] == null &&
              inner.named['child'] != null &&
              !_containsBackdropFilter(inner.named['child'])) {
            final dec = c.named['decoration'];
            final matchRRect = inner.name == 'ClipRRect' &&
                inner.named['borderRadius'] != null &&
                _staticBoxDecorationRadius(dec) != null &&
                _same(_staticBoxDecorationRadius(dec)!, inner.named['borderRadius']!);
            final matchRect = inner.name == 'ClipRect' && _isPlainRectDecoration(dec);
            if (matchRRect || matchRect) {
              final clip =
                  inner.named['clipBehavior'] ?? (matchRRect ? const Lit('Clip.antiAlias') : const Lit('Clip.hardEdge'));
              final clipped = peel(inner.named['child']);
              if (clipped is Call && _plainPadding(clipped) != null) {
                final pad = _plainPadding(clipped)!;
                final child = pad.named['child']!;
                final align = _plainAlign(child);
                return Call(
                  'Container',
                  named: {
                    if (key != null) 'key': key,
                    if (align != null) 'alignment': align.alignment,
                    'padding': pad.named['padding'],
                    'decoration': dec,
                    'clipBehavior': clip,
                    'child': align != null ? align.child : child,
                  },
                  ctorConst: false,
                )..why = c.why;
              }
              if (clipped != null && _plainAlign(clipped) != null) {
                final align = _plainAlign(clipped)!;
                return Call(
                  'Container',
                  named: {
                    if (key != null) 'key': key,
                    'alignment': align.alignment,
                    'decoration': dec,
                    'clipBehavior': clip,
                    'child': align.child,
                  },
                  ctorConst: false,
                )..why = c.why;
              }
              return Call(
                'Container',
                named: {
                  if (key != null) 'key': key,
                  'decoration': dec,
                  'clipBehavior': clip,
                  'child': inner.named['child'],
                },
                ctorConst: false,
              )..why = c.why;
            }
          }
          if (_plainPadding(inner) case final pad?) {
            final child = pad.named['child']!;
            final align = _plainAlign(child);
            return Call(
              'Container',
              named: {
                if (key != null) 'key': key,
                if (align != null) 'alignment': align.alignment,
                'padding': pad.named['padding'],
                'decoration': c.named['decoration'],
                'child': align != null ? align.child : child,
              },
              ctorConst: false,
            )..why = c.why;
          }
          if (_plainAlign(inner) case final align?) {
            return Call(
              'Container',
              named: {
                if (key != null) 'key': key,
                'alignment': align.alignment,
                'decoration': c.named['decoration'],
                'child': align.child,
              },
              ctorConst: false,
            )..why = c.why;
          }
        } else if (_plainPadding(inner) case final borPad?) {
          // Flutter's Container automatically adds `decoration.padding` (the
          // border widths) on top of `Container.padding`, absorbing our
          // explicit `_pad(bor, ...)` or merged `_pad(bor + pad, ...)` wrapper.
          final sub = _subtractBorderFromInsets(borPad.named['padding'], bw);
          if (sub != null) {
            final (remPad, isZero) = sub;
            final afterBor = borPad.named['child']!;
            if (isZero) {
              if (_plainPadding(afterBor) case final pad?) {
                final child = pad.named['child']!;
                final align = _plainAlign(child);
                return Call(
                  'Container',
                  named: {
                    if (key != null) 'key': key,
                    if (align != null) 'alignment': align.alignment,
                    'padding': pad.named['padding'],
                    'decoration': c.named['decoration'],
                    'child': align != null ? align.child : child,
                  },
                  ctorConst: false,
                )..why = c.why;
              }
              if (_plainAlign(afterBor) case final align?) {
                return Call(
                  'Container',
                  named: {
                    if (key != null) 'key': key,
                    'alignment': align.alignment,
                    'decoration': c.named['decoration'],
                    'child': align.child,
                  },
                  ctorConst: false,
                )..why = c.why;
              }
              return Call(
                'Container',
                named: {
                  if (key != null) 'key': key,
                  'decoration': c.named['decoration'],
                  'child': afterBor,
                },
                ctorConst: false,
              )..why = c.why;
            }
            final align = _plainAlign(afterBor);
            return Call(
              'Container',
              named: {
                if (key != null) 'key': key,
                if (align != null) 'alignment': align.alignment,
                'padding': remPad,
                'decoration': c.named['decoration'],
                'child': align != null ? align.child : afterBor,
              },
              ctorConst: false,
            )..why = c.why;
          }
        }
      }
    }
    if (c.name == 'ColoredBox' &&
        c.named.keys.every((k) => k == 'color' || k == 'child' || k == 'key')) {
      if (_plainPadding(inner) case final pad?) {
        final child = pad.named['child']!;
        final align = _plainAlign(child);
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (align != null) 'alignment': align.alignment,
            'padding': pad.named['padding'],
            'color': c.named['color'],
            'child': align != null ? align.child : child,
          },
          ctorConst: false,
        )..why = c.why;
      }
      if (_plainAlign(inner) case final align?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'alignment': align.alignment,
            'color': c.named['color'],
            'child': align.child,
          },
          ctorConst: false,
        )..why = c.why;
      }
    }
    if (c.name == 'SizedBox' &&
        (c.named['width'] != null || c.named['height'] != null) &&
        c.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child' || k == 'key')) {
      final w = c.named['width'], h = c.named['height'];
      if (inner.name == 'SizedBox' &&
          inner.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child') &&
          (w == null || inner.named['width'] == null || _same(w, inner.named['width'])) &&
          (h == null || inner.named['height'] == null || _same(h, inner.named['height']))) {
        return Call(
          'SizedBox',
          named: {
            if (key != null) 'key': key,
            if ((w ?? inner.named['width']) case final mw?) 'width': mw,
            if ((h ?? inner.named['height']) case final mh?) 'height': mh,
            if (inner.named['child'] != null) 'child': inner.named['child'],
          },
          ctorConst: c.ctorConst && inner.ctorConst,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'Container' &&
          (w == null || inner.named['width'] == null || _same(w, inner.named['width'])) &&
          (h == null || inner.named['height'] == null || _same(h, inner.named['height'])) &&
          inner.named['constraints'] == null &&
          inner.named['margin'] == null &&
          inner.named['child'] != null) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if ((w ?? inner.named['width']) case final mw?) 'width': mw,
            if ((h ?? inner.named['height']) case final mh?) 'height': mh,
            for (final e in inner.named.entries)
              if (e.key != 'width' && e.key != 'height') e.key: e.value,
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'DecoratedBox' &&
          inner.named['position'] == null &&
          inner.named.keys.every((k) => k == 'decoration' || k == 'child')) {
        final hasChild = inner.named['child'] != null;
        final bw = hasChild ? _staticBorderWidths(inner.named['decoration']) : (0.0, 0.0, 0.0, 0.0);
        if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
          return Call(
            'Container',
            named: {
              if (key != null) 'key': key,
              if (w != null) 'width': w,
              if (h != null) 'height': h,
              'decoration': inner.named['decoration'],
              if (hasChild) 'child': inner.named['child'],
            },
            ctorConst: false,
          )..why = c.why ?? inner.why;
        }
        // A tightly sized box (`width` + `height`) with a symmetric border and a
        // centered `Align` child (`Alignment.center`) has the exact same box size
        // and center point as `Container(width, height, alignment: .center, decoration)`.
        if (w != null &&
            h != null &&
            bw != null &&
            (bw.$1 - bw.$3).abs() < 1e-9 &&
            (bw.$2 - bw.$4).abs() < 1e-9 &&
            hasChild) {
          final align = _plainAlign(peel(inner.named['child']));
          final al = align?.alignment.render(true);
          if (align != null && (al == 'Alignment.center' || al == '.center')) {
            return Call(
              'Container',
              named: {
                if (key != null) 'key': key,
                'width': w,
                'height': h,
                'alignment': align.alignment,
                'decoration': inner.named['decoration'],
                'child': align.child,
              },
              ctorConst: false,
            )..why = c.why ?? inner.why;
          }
        }
        // Empty bordered box of fixed width & height (`SizedBox -> DecoratedBox -> Padding(bor)`
        // with no child): `Container(width, height, decoration)` renders the exact same box.
        if (w != null && h != null && bw != null && hasChild) {
          final maybePad = peel(inner.named['child']);
          if (maybePad is Call &&
              maybePad.name == 'Padding' &&
              maybePad.pos.isEmpty &&
              maybePad.named['child'] == null &&
              maybePad.named['key'] == null &&
              maybePad.named.keys.every((k) => k == 'padding')) {
            final sub = _subtractBorderFromInsets(maybePad.named['padding'], bw);
            if (sub != null && sub.$2) {
              return Call(
                'Container',
                named: {
                  if (key != null) 'key': key,
                  'width': w,
                  'height': h,
                  'decoration': inner.named['decoration'],
                },
                ctorConst: false,
              )..why = c.why ?? inner.why;
            }
          }
        }
      }
      if (inner.name == 'ColoredBox' &&
          inner.named.keys.every((k) => k == 'color' || k == 'child') &&
          (inner.named['child'] != null || (w != null && h != null))) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (w != null) 'width': w,
            if (h != null) 'height': h,
            'color': inner.named['color'],
            if (inner.named['child'] != null) 'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (_plainPadding(inner) case final pad?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (w != null) 'width': w,
            if (h != null) 'height': h,
            'padding': pad.named['padding'],
            'child': pad.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (_plainAlign(inner) case final align?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (w != null) 'width': w,
            if (h != null) 'height': h,
            'alignment': align.alignment,
            'child': align.child,
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
    }
    if (c.name == 'ConstrainedBox' &&
        c.named.keys.every((k) => k == 'constraints' || k == 'child' || k == 'key')) {
      final cons = c.named['constraints'];
      // `Container(width: double.infinity, constraints: BoxConstraints(maxWidth: M))`
      // runs `constraints.tighten(width: double.infinity)` -> `minWidth: M, maxWidth: M`,
      // poisoning `computeMinIntrinsicWidth` to `M` instead of `min(child, M)`!
      // Keep `ConstrainedBox` outside `SizedBox`/`Container` whenever an axis is `double.infinity`.
      bool hasInfinity(X? x) => switch (x) {
        Lit l => l.code == 'double.infinity',
        Pick p => p.runs.any((r) => hasInfinity(r.$2)),
        _ => false,
      };
      if (inner.name == 'Container' &&
          inner.named['constraints'] == null &&
          inner.named['margin'] == null &&
          inner.named['child'] != null &&
          !hasInfinity(inner.named['width']) &&
          !hasInfinity(inner.named['height'])) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'constraints': cons,
            ...inner.named,
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'SizedBox' &&
          (inner.named['width'] != null || inner.named['height'] != null) &&
          inner.named['child'] != null &&
          inner.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child') &&
          !hasInfinity(inner.named['width']) &&
          !hasInfinity(inner.named['height'])) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            if (inner.named['width'] != null) 'width': inner.named['width'],
            if (inner.named['height'] != null) 'height': inner.named['height'],
            'constraints': cons,
            'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'ColoredBox' &&
          inner.named.keys.every((k) => k == 'color' || k == 'child') &&
          inner.named['child'] != null) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'constraints': cons,
            'color': inner.named['color'],
            'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'DecoratedBox' &&
          inner.named['position'] == null &&
          inner.named.keys.every((k) => k == 'decoration' || k == 'child') &&
          inner.named['child'] != null) {
        final bw = _staticBorderWidths(inner.named['decoration']);
        if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
          return Call(
            'Container',
            named: {
              if (key != null) 'key': key,
              'constraints': cons,
              'decoration': inner.named['decoration'],
              'child': inner.named['child'],
            },
            ctorConst: false,
          )..why = c.why ?? inner.why;
        }
      }
      if (_plainPadding(inner) case final pad?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'constraints': cons,
            'padding': pad.named['padding'],
            'child': pad.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (_plainAlign(inner) case final align?) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'constraints': cons,
            'alignment': align.alignment,
            'child': align.child,
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
    }
    if (c.name == 'Container' &&
        c.named['decoration'] != null &&
        c.named['color'] == null &&
        c.named['padding'] == null &&
        c.named['alignment'] == null &&
        c.named['clipBehavior'] == null &&
        (inner.name == 'ClipRRect' || inner.name == 'ClipRect') &&
        inner.named['clipper'] == null &&
        inner.named['child'] != null &&
        !_containsBackdropFilter(inner.named['child'])) {
      final dec = c.named['decoration'];
      final bw = _staticBorderWidths(dec);
      if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
        final matchRRect = inner.name == 'ClipRRect' &&
            inner.named['borderRadius'] != null &&
            _staticBoxDecorationRadius(dec) != null &&
            _same(_staticBoxDecorationRadius(dec)!, inner.named['borderRadius']!);
        final matchRect = inner.name == 'ClipRect' && _isPlainRectDecoration(dec);
        if (matchRRect || matchRect) {
          final clip =
              inner.named['clipBehavior'] ?? (matchRRect ? const Lit('Clip.antiAlias') : const Lit('Clip.hardEdge'));
          return Call(
            'Container',
            named: {
              for (final e in c.named.entries)
                if (e.key != 'child') e.key: e.value,
              'clipBehavior': clip,
              'child': inner.named['child'],
            },
            ctorConst: false,
          )..why = c.why ?? inner.why;
        }
      }
    }
    if (c.name == 'Container' &&
        c.named['alignment'] == null &&
        _plainAlign(inner) != null) {
      final align = _plainAlign(inner)!;
      return Call(
        'Container',
        named: {
          for (final e in c.named.entries)
            if (e.key != 'child') e.key: e.value,
          'alignment': align.alignment,
          'child': align.child,
        },
        ctorConst: false,
      )..why = c.why ?? inner.why;
    }
    if (c.name == 'Padding' &&
        c.named.keys.every((k) => k == 'padding' || k == 'child' || k == 'key') &&
        inner.name == 'Container' &&
        inner.named['margin'] == null &&
        inner.named['child'] != null) {
      return Call(
        'Container',
        named: {
          if (key != null) 'key': key,
          'margin': c.named['padding'],
          ...inner.named,
        },
        ctorConst: false,
      )..why = c.why ?? inner.why;
    }
    if (c.name == 'Padding' &&
        c.named.keys.every((k) => k == 'padding' || k == 'child' || k == 'key')) {
      if (inner.name == 'SizedBox' &&
          (inner.named['width'] != null || inner.named['height'] != null) &&
          inner.named['child'] != null &&
          inner.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child')) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'margin': c.named['padding'],
            if (inner.named['width'] != null) 'width': inner.named['width'],
            if (inner.named['height'] != null) 'height': inner.named['height'],
            'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'ColoredBox' &&
          inner.named['child'] != null &&
          inner.named.keys.every((k) => k == 'color' || k == 'child')) {
        return Call(
          'Container',
          named: {
            if (key != null) 'key': key,
            'margin': c.named['padding'],
            'color': inner.named['color'],
            'child': inner.named['child'],
          },
          ctorConst: false,
        )..why = c.why ?? inner.why;
      }
      if (inner.name == 'DecoratedBox' &&
          inner.named['position'] == null &&
          inner.named['child'] != null &&
          inner.named.keys.every((k) => k == 'decoration' || k == 'child')) {
        final bw = _staticBorderWidths(inner.named['decoration']);
        if (bw != null && _sameQuad(bw, (0.0, 0.0, 0.0, 0.0))) {
          return Call(
            'Container',
            named: {
              if (key != null) 'key': key,
              'margin': c.named['padding'],
              'decoration': inner.named['decoration'],
              'child': inner.named['child'],
            },
            ctorConst: false,
          )..why = c.why ?? inner.why;
        }
      }
    }
    if (c.name == 'Padding' &&
        c.named.keys.every((k) => k == 'padding' || k == 'child' || k == 'key') &&
        _plainPadding(inner) != null) {
      final p1 = _staticEdgeInsets(c.named['padding']);
      final p2 = _staticEdgeInsets(inner.named['padding']);
      if (p1 != null && p2 != null) {
        return Call(
          'Padding',
          named: {
            if (key != null) 'key': key,
            'padding': _edgeInsets(Edges(p1.$1 + p2.$1, p1.$2 + p2.$2, p1.$3 + p2.$3, p1.$4 + p2.$4)),
            'child': inner.named['child'],
          },
        )..why = c.why ?? inner.why;
      }
    }
    return c;
  }

  /// Subtracts constant border widths [bw] from an [EdgeInsets] (or responsive
  /// [Pick] of static [EdgeInsets]) when every side is `>= bw`, returning the
  /// remaining `Container.padding` expression and whether all sides became zero.
  (X?, bool)? _subtractBorderFromInsets(X? x, (double, double, double, double) bw) {
    if (x == null) return null;
    if (x is Tok) return _subtractBorderFromInsets(x.value, bw);
    if (x is Pick && x.runs.isNotEmpty) {
      final runs = <(int, X)>[];
      var allZero = true;
      for (final (from, v) in x.runs) {
        final sub = _subtractBorderFromInsets(v, bw);
        if (sub == null) return null;
        if (!sub.$2) allZero = false;
        runs.add((from, sub.$1 ?? const Lit('EdgeInsets.zero')));
      }
      return allZero ? (null, true) : (Pick(runs, x.tokens), false);
    }
    final pe = _staticEdgeInsets(x);
    if (pe == null) return null;
    const eps = 1e-6;
    if (pe.$1 + eps < bw.$1 || pe.$2 + eps < bw.$2 || pe.$3 + eps < bw.$3 || pe.$4 + eps < bw.$4) return null;
    double clamp0(double v) => v.abs() < eps ? 0.0 : v;
    final rem = Edges(clamp0(pe.$1 - bw.$1), clamp0(pe.$2 - bw.$2), clamp0(pe.$3 - bw.$3), clamp0(pe.$4 - bw.$4));
    if (rem.isZero) return (null, true);
    return (_edgeInsets(rem), false);
  }

  static bool _isZeroOffset(X? x) => switch (x) {
    Lit l when l.code == 'Offset.zero' => true,
    Call c when c.name == 'Offset' && c.pos.length == 2 && c.named.isEmpty =>
      _staticNum(c.pos[0]) == 0.0 && _staticNum(c.pos[1]) == 0.0,
    Tok t => _isZeroOffset(t.value),
    _ => false,
  };

  /// Strips constant no-op identity wrappers (e.g. `Transform.translate(0, 0)`,
  /// `Transform.scale(1)`, `Opacity(1)`, `Padding(EdgeInsets.zero)`, empty
  /// `SizedBox`/`DecoratedBox`/`ConstrainedBox`) in plain mode.
  X _pruneIdentity(Call c) {
    if (options.referenceOnly) return c;
    if (c.name == 'Text') {
      final rawStyle = c.named['style'];
      final ts = rawStyle is Tok ? rawStyle.value : rawStyle;
      if (ts is Call && ts.name == 'TextStyle' && ts.pos.isEmpty && ts.named.isEmpty) {
        return Call(
          c.name,
          pos: c.pos,
          named: {
            for (final e in c.named.entries)
              if (e.key != 'style') e.key: e.value,
          },
          ctorConst: c.ctorConst,
        )..why = c.why;
      }
    }
    if (c.pos.isNotEmpty || c.named['key'] != null) return c;
    final child = c.named['child'];
    if (child == null) return c;
    switch (c.name) {
      case 'Transform.translate':
        if (c.named.keys.every((k) => k == 'offset' || k == 'child') && _isZeroOffset(c.named['offset'])) {
          return child;
        }
      case 'Transform.scale':
        if (c.named.keys.every((k) => const {'scale', 'scaleX', 'scaleY', 'alignment', 'child'}.contains(k))) {
          final s = c.named['scale'], sx = c.named['scaleX'], sy = c.named['scaleY'];
          final okS = s == null || _staticNum(s) == 1.0;
          final okX = sx == null || _staticNum(sx) == 1.0;
          final okY = sy == null || _staticNum(sy) == 1.0;
          if ((s != null || sx != null || sy != null) && okS && okX && okY) return child;
        }
      case 'Opacity':
        if (c.named.keys.every((k) => k == 'opacity' || k == 'child') && _staticNum(c.named['opacity']) == 1.0) {
          return child;
        }
      case 'Padding':
        if (c.named.keys.every((k) => k == 'padding' || k == 'child')) {
          final pe = _staticEdgeInsets(c.named['padding']);
          if (pe != null && _sameQuad(pe, (0.0, 0.0, 0.0, 0.0))) return child;
        }
      case 'SizedBox' || 'FlexCell' || 'TrackCell':
        if (c.named.keys.every((k) => k == 'child')) return child;
      case 'IntrinsicWidth' || 'IntrinsicHeight':
        if (c.named.keys.every((k) => k == 'child') &&
            child is Call &&
            child.name == c.name &&
            child.pos.isEmpty &&
            child.named['key'] == null &&
            child.named.keys.every((k) => k == 'child')) {
          return child;
        }
      case 'DecoratedBox':
        if (c.named.keys.every((k) => k == 'decoration' || k == 'child')) {
          final d = c.named['decoration'];
          final innerD = d is Tok ? d.value : d;
          if (innerD is Call && innerD.name == 'BoxDecoration' && innerD.pos.isEmpty && innerD.named.isEmpty) {
            return child;
          }
        }
      case 'ClipRect':
        if (c.named.keys.every((k) => k == 'child') &&
            child is Call &&
            child.name == 'SingleChildScrollView' &&
            child.named['clipBehavior'] == null) {
          return child;
        }
      case 'ConstrainedBox':
        if (c.named.keys.every((k) => k == 'constraints' || k == 'child')) {
          final k = c.named['constraints'];
          final innerK = k is Tok ? k.value : k;
          if (innerK is Call && innerK.name == 'BoxConstraints' && innerK.pos.isEmpty && innerK.named.isEmpty) {
            return child;
          }
        }
    }
    return c;
  }

  void _tidy() {
    // Count references in O(N) so shared Refs are never specialized to one
    // branch's narrowed viewport width interval.
    final parentCount = Map<X, int>.identity();
    final visited = Set<X>.identity();
    void count(X x) {
      parentCount[x] = (parentCount[x] ?? 0) + 1;
      if (!visited.add(x)) return;
      for (final k in _kids(x)) {
        count(k);
      }
    }

    count(_tree!);
    final shared = Set<X>.identity();
    void markShared(X x) {
      if (!shared.add(x)) return;
      for (final k in _kids(x)) {
        markShared(k);
      }
    }

    for (final e in parentCount.entries) {
      if (e.value > 1) markShared(e.key);
    }

    final seenRef = Set<Ref>.identity();
    final memo = Map<X, Map<(int, int, bool?), X>>.identity();
    X walk(X x, int lo, int hi, bool? dark) {
      if (x is Ref) {
        if (seenRef.add(x)) {
          final useFull = shared.contains(x);
          x.body = walk(x.body, useFull ? 0 : lo, useFull ? _infWidth : hi, useFull ? null : dark);
        }
        return x;
      }
      final key = (lo, hi, dark);
      final byRange = memo[x];
      if (byRange != null && byRange.containsKey(key)) return byRange[key]!;
      final X out;
      switch (x) {
        case Call c when c.name == darkScheme && c.pos.length == 2:
          if (dark == false) {
            out = walk(c.pos[0], lo, hi, false);
          } else if (dark == true) {
            out = walk(c.pos[1], lo, hi, true);
          } else {
            final light = walk(c.pos[0], lo, hi, false);
            final dk = walk(c.pos[1], lo, hi, true);
            out = _same(light, dk) ? light : c.rebuild(pos: [light, dk]);
          }
        case Call c:
          var named = {for (final e in c.named.entries) e.key: walk(e.value, lo, hi, dark)};
          final sx = named['scaleX'], sy = named['scaleY'];
          if (c.name == 'Transform.scale' && sx != null && sy != null && named['scale'] == null && _same(sx, sy)) {
            named = {
              'scale': sx,
              for (final e in named.entries)
                if (e.key != 'scaleX' && e.key != 'scaleY' && e.key != 'scale') e.key: e.value,
            };
          }
          final rebuilt = c.rebuild(
            pos: [for (final p in c.pos) walk(p, lo, hi, dark)],
            named: named,
          );
          final pruned = _pruneIdentity(rebuilt);
          if (pruned is Call) {
            var cur = pruned;
            for (var step = 0; step < 3; step++) {
              final next = _fuseContainer(cur);
              if (identical(next, cur)) break;
              cur = next;
            }
            out = cur;
          } else {
            out = pruned;
          }
        case ListX l:
          out = l.rebuild([for (final i in l.items) walk(i, lo, hi, dark)]);
        case Named nm:
          out = Named(nm.name, walk(nm.inner, lo, hi, dark));
        case Fn f:
          out = Fn(f.params, walk(f.body, lo, hi, dark));
        case Then t:
          out = Then(walk(t.target, lo, hi, dark), t.suffix);
        case Pick p:
          final kept = <(int, X)>[];
          for (var i = 0; i < p.runs.length; i++) {
            final runLo = p.runs[i].$1;
            final runHi = i + 1 < p.runs.length ? p.runs[i + 1].$1 : _infWidth;
            final ovLo = math.max(lo, runLo);
            final ovHi = math.min(hi, runHi);
            if (ovLo >= ovHi) continue;
            final val = walk(p.runs[i].$2, ovLo, ovHi, dark);
            if (kept.isNotEmpty && _same(kept.last.$2, val)) continue;
            kept.add((runLo, val));
          }
          if (kept.length == 1) {
            out = kept.single.$2;
          } else {
            final runs = kept.isEmpty ? [for (final (s, v) in p.runs) (s, walk(v, lo, hi, dark))] : kept;
            out = _factorStatePick(runs, p.tokens) ?? Pick(runs, p.tokens);
          }
        case Cond c:
          final narrowed = _narrowWidth(c.test, lo, hi);
          final nextDark = _narrowDark(c.test) ?? dark;
          out = c.withItem(walk(c.item, narrowed?.$1 ?? lo, narrowed?.$2 ?? hi, nextDark));
        case ForX f:
          out = f.withParts(f.data == null ? null : walk(f.data!, lo, hi, dark), walk(f.body, lo, hi, dark));
        default:
          out = x;
      }
      (memo[x] ??= {})[key] = out;
      return out;
    }

    _tree = walk(_tree!, 0, _infWidth, null);
    _collectRefs();
  }

  /// Factors an identical `context.state` / `context.stateOf` call out of a
  /// responsive `Pick` when every band reads the exact same state keys and
  /// transition timing, turning `N` nested `context.state(...)` branches into
  /// a single `context.state` whose base/state values use `.bp(...)`.
  X? _factorStatePick(List<(int, X)> runs, Tokens tokens) {
    if (runs.length < 2) return null;
    final calls = <(int, Call)>[];
    for (final (w, v) in runs) {
      if (v is! Call || (v.name != 'context.state' && v.name != 'context.stateOf')) return null;
      if (v.pos.length < 2 || v.pos.last is! MapX) return null;
      calls.add((w, v));
    }
    final first = calls.first.$2;
    final firstMap = first.pos.last as MapX;
    final keys = firstMap.keys;
    for (final (_, c) in calls.skip(1)) {
      if (c.name != first.name || c.pos.length != first.pos.length) return null;
      for (var i = 0; i < first.pos.length - 2; i++) {
        if (!_same(c.pos[i], first.pos[i])) return null;
      }
      if (c.named.length != first.named.length) return null;
      for (final e in first.named.entries) {
        if (!c.named.containsKey(e.key) || !_same(c.named[e.key]!, e.value)) return null;
      }
      final m = c.pos.last as MapX;
      if (m.keys.length != keys.length) return null;
      for (var i = 0; i < keys.length; i++) {
        if (m.keys[i] != keys[i]) return null;
      }
    }
    X collapse(List<(int, X)> arms) {
      final merged = <(int, X)>[];
      for (final (w, v) in arms) {
        if (merged.isNotEmpty && _same(merged.last.$2, v)) continue;
        merged.add((w, v));
      }
      return merged.length == 1 ? merged.single.$2 : Pick(merged, tokens);
    }

    final base = collapse([for (final (w, c) in calls) (w, c.pos[c.pos.length - 2])]);
    final items = [
      for (var j = 0; j < keys.length; j++) collapse([for (final (w, c) in calls) (w, (c.pos.last as MapX).items[j])]),
    ];
    return Call(
      first.name,
      pos: [...first.pos.take(first.pos.length - 2), base, MapX(keys, items)],
      named: first.named,
      ctorConst: false,
    );
  }

  /// The timings the motion table names, by their code.
  final Map<String, String> _timingNames = {};

  /// One way's timing as the motion table writes it: a name where the page
  /// uses it more than once; the way back only where it differs.
  String _timingCode(String? into, String? back) {
    final counts = _timingCounts ??= () {
      final counts = <String, int>{};
      for (final m in _motion.values) {
        for (final (a, b) in m.values.expand((bands) => bands.values)) {
          for (final t in {?a, ?b}) {
            counts[t] = (counts[t] ?? 0) + 1;
          }
        }
      }
      return counts;
    }();
    String name(String t) {
      if ((counts[t] ?? 0) < 2) return t;
      return _timingNames.putIfAbsent(t, () {
        final ms = RegExp(r'^Timing\((\d+)').firstMatch(t)?[1] ?? '';
        final delay = RegExp(r'delay: (\d+)').firstMatch(t)?[1];
        final curve = RegExp(r'^Timing\(\d+, Curves\.(\w+)').firstMatch(t)?[1] ?? 'cubic';
        final base = '_$curve$ms${delay == null ? '' : 'After$delay'}';
        var n = base;
        for (var i = 2; _timingNames.containsValue(n); i++) {
          n = '$base${String.fromCharCode(96 + i)}';
        }
        return n;
      });
    }

    if (into == back) return name(into ?? 'Timing.none');
    final to = into ?? 'Timing.none';
    final inner = to.substring(0, to.length - 1);
    final ret = name(back ?? 'Timing.none');
    return to == 'Timing.none' ? 'Timing(0, Curves.linear, back: $ret)' : '$inner, back: $ret)';
  }

  /// One key's timing in each band of widths: `Timing.widths` where a
  /// range sets it differently.
  String _bandTiming(Map<int, (String?, String?)> bands) {
    if (bands.length == 1) return _timingCode(bands.values.first.$1, bands.values.first.$2);
    return 'Timing.widths({${[for (final e in bands.entries) '${e.key}: ${_timingCode(e.value.$1, e.value.$2)}'].join(', ')}})';
  }

  /// A CSS time in whole milliseconds.
  static int _ms(String v) {
    final s = v.trim();
    if (s.endsWith('ms')) return (double.tryParse(s.substring(0, s.length - 2)) ?? 0).round();
    if (s.endsWith('s')) return ((double.tryParse(s.substring(0, s.length - 1)) ?? 0) * 1000).round();
    return 0;
  }

  /// A CSS easing function as a Flutter curve.
  String _curve(String? f) {
    final s = (f ?? 'ease').trim();
    switch (s) {
      case 'ease':
        return 'Curves.ease';
      case 'linear':
        return 'Curves.linear';
      case 'ease-in':
        return 'Curves.easeIn';
      case 'ease-out':
        return 'Curves.easeOut';
      case 'ease-in-out':
        return 'Curves.easeInOut';
      case 'step-start':
        return 'Steps(1, start: true)';
      case 'step-end':
        return 'Steps(1)';
    }
    final m = RegExp(r'^(cubic-bezier|steps)\((.*)\)$').firstMatch(s);
    if (m != null) {
      final args = [for (final a in splitCommas(m[2]!)) a.trim()];
      if (m[1] == 'cubic-bezier' && args.length == 4) {
        return 'Cubic(${args.map((a) => fmt(double.tryParse(a) ?? 0)).join(', ')})';
      }
      if (m[1] == 'steps' && args.isNotEmpty) {
        final start = args.length > 1 && (args[1] == 'start' || args[1] == 'jump-start');
        return 'Steps(${int.tryParse(args[0]) ?? 1}${start ? ', start: true' : ''})';
      }
    }
    stats.gap('easing $s');
    return 'Curves.linear';
  }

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

  /// [id]'s name in a state key ([_ownerNames]).
  String _so(String id) => options.keys ? id : (_ownerNames[id] ?? id);

  /// [key] with its owners named ([_so]): `e4:hover e5:focus` is
  /// `buyButton:hover email:focus`.
  String _sk(String key) {
    if (options.keys) return key;
    return [
      for (final part in key.split(' '))
        if (part.startsWith('scheme:'))
          part
        else if (part.startsWith('anim:'))
          'anim:${_so(part.substring(5))}'
        else if (part.indexOf(':') case final at when at > 0)
          '${_so(part.substring(0, at))}${part.substring(at)}'
        else
          part,
    ].join(' ');
  }

  /// Interactive state groups registered on `CssStates.groups` (key -> list of
  /// remapped CSS state keys or pipe-separated synchronized keys).
  final Map<String, List<String>> _stateGroups = {};

  /// Per DOM element id, the HTML5 + WAI-ARIA 1.2 state toggles triggered by
  /// activating it (`openers`/`closers`, checkboxes, radios, labels, and
  /// `aria-current`/`aria-selected`/`aria-pressed`/`aria-expanded` controls).
  late final Map<String, List<({String key, String? group, String action, bool emitOnChanged})>> _toggles =
      _bandCaches?.toggles ?? _buildToggles();

  Map<String, List<({String key, String? group, String action, bool emitOnChanged})>> _buildToggles() {
    final out = <String, List<({String key, String? group, String action, bool emitOnChanged})>>{};
    if (!options.states) return out;
    final byId = <String, Node>{for (final e in _elements) if (e.id != null) e.id!: e};
    final byDomId = <String, Node>{
      for (final e in _elements)
        if (e.attrs['id'] case final d? when d.isNotEmpty) d: e,
    };

    String addGroup(String base, List<String> slots) {
      var name = base;
      const suffixes = ['', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L'];
      for (var i = 0; i < suffixes.length; i++) {
        final cand = '$base${suffixes[i]}';
        if (!_stateGroups.containsKey(cand)) {
          name = cand;
          break;
        }
      }
      if (_stateGroups.containsKey(name)) {
        var k = 0;
        while (_stateGroups.containsKey('${base}Alt${String.fromCharCode(65 + (k % 26))}')) {
          k++;
        }
        name = '${base}Alt${String.fromCharCode(65 + (k % 26))}';
      }
      _stateGroups[name] = slots;
      return name;
    }

    void add(String id, String key, {String? group, String action = 'toggle', bool emitOnChanged = false}) {
      final list = out.putIfAbsent(id, () => []);
      if (list.any((e) => e.key == key)) return;
      list.add((key: key, group: group, action: action, emitOnChanged: emitOnChanged));
    }

    // 1. HTML5 declared openers and closers (`<details>/<summary>`,
    // `popovertarget`, `commandfor`, `<form method="dialog">`).
    final detailsGroups = <String, String>{};
    final detailsByName = <String, List<(Node, String)>>{};
    for (final k in page.openers.keys) {
      final targetId = k.split(':').first;
      final target = byId[targetId];
      if (target != null && target.tag == 'details') {
        final name = target.attrs['name']?.trim();
        if (name != null && name.isNotEmpty) {
          detailsByName.putIfAbsent(name, () => []).add((target, k));
        }
      }
    }
    for (final entry in detailsByName.entries) {
      if (entry.value.length >= 2) {
        final gName = addGroup('details', [for (final (_, k) in entry.value) _sk(k)]);
        for (final (_, k) in entry.value) {
          detailsGroups[k] = gName;
        }
      }
    }
    final allOpenKeys = {...page.openers.keys, ...page.closers.keys};
    for (final key in allOpenKeys) {
      final openers = (page.openers[key] ?? const <String>[]).toSet();
      final closers = (page.closers[key] ?? const <String>[]).toSet();
      for (final actor in {...openers, ...closers}) {
        final action = openers.contains(actor) && closers.contains(actor)
            ? 'toggle'
            : (openers.contains(actor) ? 'open' : 'close');
        add(actor, key, group: action == 'toggle' ? detailsGroups[key] : null, action: action);
      }
    }

    // 2. HTML5 checkboxes & radio groups (`:checked` / `:not(:checked)`), plus
    // associated `<label for="...">` and enclosing `<label>` elements.
    // HTML §4.10.5.1.13: every radio button sharing `(form, name)` belongs to the
    // same mutually-exclusive radio group whenever any member is styled on
    // `:checked` or rendered as a visible native control.
    final allRadioGroups = <String, List<Node>>{};
    final checkKeyOf = <String, String>{};
    bool isVisibleNativeCheck(Node e) =>
        !options.referenceOnly &&
        !options.keys &&
        !_isDisabled(e) &&
        e.tag == 'input' &&
        const {'checkbox', 'radio'}.contains((e.attrs['type'] ?? '').toLowerCase()) &&
        (e['appearance'] ?? 'auto') != 'none' &&
        !_isSrHiddenInput(e);

    for (final e in _elements) {
      final id = e.id;
      if (id == null) continue;
      final isRadio = e.tag == 'input' && (e.attrs['type'] ?? '').toLowerCase() == 'radio';
      if (isRadio) {
        final rname = e.attrs['name']?.trim();
        if (rname != null && rname.isNotEmpty) {
          final formId = _enclosingForm(e)?.id ?? '';
          allRadioGroups.putIfAbsent('$formId|$rname', () => []).add(e);
        }
      }
      final disabledInput = e.tag == 'input' && _isDisabled(e);
      if (disabledInput && !isRadio) continue;
      final s = _owned[id];
      if (s != null) {
        for (final t in s) {
          if (t != 'checked' && t != 'not(:checked)') continue;
          checkKeyOf[id] = '$id:$t';
        }
      }
      if (!disabledInput && !checkKeyOf.containsKey(id) && isVisibleNativeCheck(e)) {
        final initChecked = e.control?['checked'] == true || e.attrs.containsKey('checked');
        checkKeyOf[id] = initChecked ? '$id:not(:checked)' : '$id:checked';
      }
    }
    final radioGroupOf = <String, String>{};
    for (final members in allRadioGroups.values) {
      if (members.length < 2) continue;
      if (!members.any((m) => !_isDisabled(m))) continue;
      if (!members.any((m) => m.id != null && checkKeyOf.containsKey(m.id))) continue;
      final slots = <String>[];
      for (final m in members) {
        final id = m.id!;
        final key = checkKeyOf.putIfAbsent(id, () {
          final initChecked = m.control?['checked'] == true || m.attrs.containsKey('checked');
          return initChecked ? '$id:not(:checked)' : '$id:checked';
        });
        slots.add(_sk(key));
      }
      final gName = addGroup('radio', slots);
      for (final m in members) {
        radioGroupOf[m.id!] = gName;
      }
    }
    for (final entry in checkKeyOf.entries) {
      final target = byId[entry.key];
      if (target != null && _isDisabled(target)) continue;
      final isRadio = target != null && target.tag == 'input' && (target.attrs['type'] ?? '').toLowerCase() == 'radio';
      final group = radioGroupOf[entry.key];
      add(
        entry.key,
        entry.value,
        group: group,
        action: (isRadio && group == null) ? 'open' : 'toggle',
        emitOnChanged: true,
      );
    }
    for (final e in _elements) {
      if (e.tag != 'label' || e.id == null) continue;
      Node? target;
      final forId = e.attrs['for']?.trim();
      if (forId != null && forId.isNotEmpty) {
        target = byDomId[forId];
      } else {
        // Find a single descendant checkable input inside this `<label>`.
        final found = <Node>[];
        void scan(Node cur) {
          for (final k in cur.elementKids) {
            if (k.tag == 'label') continue;
            if (k.id != null && checkKeyOf.containsKey(k.id)) found.add(k);
            scan(k);
          }
        }

        scan(e);
        if (found.length == 1) target = found.single;
      }
      if (target != null && target.id != null && !_isDisabled(target) && checkKeyOf.containsKey(target.id)) {
        final isRadio = target.tag == 'input' && (target.attrs['type'] ?? '').toLowerCase() == 'radio';
        final group = radioGroupOf[target.id!];
        add(
          e.id!,
          checkKeyOf[target.id!]!,
          group: group,
          action: (isRadio && group == null) ? 'open' : 'toggle',
        );
      }
    }

    // 3. CSS `:target` links (`<a href="#id">` -> `<section id="...">:target`).
    final targetSlots = <String>[];
    final targetByDomId = <String, String>{};
    for (final e in _elements) {
      final id = e.id;
      final domId = e.attrs['id']?.trim();
      if (id == null || domId == null || domId.isEmpty) continue;
      final s = _owned[id];
      if (s == null || !s.contains('target')) continue;
      final key = '$id:target';
      targetByDomId[domId] = key;
      targetSlots.add(_sk(key));
    }
    if (targetSlots.isNotEmpty) {
      final gName = targetSlots.length >= 2 ? addGroup('target', targetSlots) : null;
      for (final e in _elements) {
        if (e.tag != 'a' || e.id == null) continue;
        final href = e.attrs['href']?.trim();
        if (href == null || !href.startsWith('#') || href.length <= 1) continue;
        final targetKey = targetByDomId[href.substring(1)];
        if (targetKey != null) {
          add(e.id!, targetKey, group: gName, action: 'open');
        }
      }
    }

    return out;
  }

  /// [out] as the owner of the states the page keys on its id: the pointer
  /// over it, a press, focus, a tap that toggles it.
  X _ownerOf(Node n, X out) {
    final s = n.id == null || !options.states ? null : _owned[n.id];
    final linkHandled = n.tag == 'a' && n.attrs.containsKey('href');
    final toggles = n.id == null || !options.states || linkHandled ? null : _toggles[n.id];
    if ((s == null || s.isEmpty) && (toggles == null || toggles.isEmpty)) return out;
    _usesStates = true;
    final pointer = s != null && s.any(const {'hover', 'active', 'focus', 'focus-visible', 'focus-within'}.contains);
    var w = out;
    if (toggles != null) {
      final ariaLabel = (n.tag == 'button' || n.tag == 'summary') ? n.label?.trim() : null;
      final hasBtnAriaLabel = ariaLabel != null && ariaLabel.isNotEmpty;
      if (hasBtnAriaLabel) {
        w = Call('ExcludeSemantics', named: {'child': w});
      }
      for (final (i, t) in toggles.indexed) {
        w = Call(
          'StateToggle',
          named: {
            'toggle': Lit(str(_sk(t.key))),
            if (t.group != null) 'group': Lit(str(t.group!)),
            if (t.action != 'toggle') 'action': Lit(str(t.action)),
            if (i == 0 && t.emitOnChanged)
              'onChanged': Tap(n.id!, '${_tapName(n)}Changed', args: 'checked', type: 'ValueChanged<bool>?'),
            'child': w,
          },
        );
      }
      if (hasBtnAriaLabel) {
        w = Call(
          'Semantics',
          named: {'button': const Lit('true'), 'label': Lit.string(ariaLabel), 'child': w},
          ctorConst: false,
        );
      }
    }
    if (!pointer) return w;
    final cursor = switch (n['cursor']) {
      'pointer' => const Lit('SystemMouseCursors.click'),
      'not-allowed' => const Lit('SystemMouseCursors.forbidden'),
      'text' => const Lit('SystemMouseCursors.text'),
      'grab' => const Lit('SystemMouseCursors.grab'),
      'grabbing' => const Lit('SystemMouseCursors.grabbing'),
      _ => null,
    };
    return Call(
      'StateOwner',
      named: {
        'id': Lit(str(_so(n.id!))),
        'hover': s.contains('hover') ? const Lit('true') : null,
        'press': s.contains('active') ? const Lit('true') : null,
        'focus': s.contains('focus') || s.contains('focus-visible') ? const Lit('true') : null,
        'within': s.contains('focus-within') ? const Lit('true') : null,
        'cursor': cursor,
        'child': w,
      },
    );
  }

  // --------------------------------------------------------------- ranges

  List<int> _bandStarts = const [0];
  int _baseBand = 0;

  // The base band's tree is already lowered directly at the page width.
  Map<int, Page> _otherBandPages(Page p, List<int> bands) {
    if (bands.length < 2) return const {};
    final base = bands.lastIndexWhere((from) => from <= p.width);
    return {
      for (final (i, b) in bands.indexed)
        if (i != base) b: p.atWidth(b),
    };
  }

  /// FORMAT v1.3: the page lowered once per band of widths its styles are
  /// the same over, and the trees merged into one -- a value that changes
  /// is one breakpoint expression where it is, a text style that changes is
  /// one responsive token, an element shown over some widths only is an
  /// \`if\` in its parent's list; only where the widget itself changes kind
  /// are its alternatives written side by side.
  void _mergeBands(List<int> bands, [Map<int, Page> pages = const {}, Set<String>? hintDirtyIds]) {
    _bandStarts = bands;
    _baseBand = bands.lastIndexWhere((b) => b <= page.width);
    final trees = <X>[];
    final bandEmitters = List<Emitter?>.filled(bands.length, null);
    final recorded = List<bool>.filled(bands.length, false);
    final caches = _bandCaches;
    recorded[_baseBand] = _recordBoxes != null && caches != null;
    bandEmitters[_baseBand] = this;

    Emitter lowerBand(int i, {required bool fresh, required bool recordBox}) {
      final isBase = i == _baseBand;
      final from = bands[i];
      final record = recordBox && caches != null ? _BoxCache() : null;
      final v = Emitter(
        isBase ? page : (pages[from] ?? page.atWidth(from)),
        tokens,
        options: options,
        svgs: _svgs,
        origin: _origin,
        screenVars: screenVars,
        hintDirtyIds: record != null ? null : hintDirtyIds,
        rasterFiles: _rasterFiles,
        svgFiles: _svgFiles,
        pictureFiles: _pictureFiles,
        labelForIds: _labelForIds,
      )
        .._svgRefCache = _svgRefCache
        .._reuseBoxes = fresh ? null : (caches?.bands[from.toDouble()] ?? caches?.bands[page.width])
        .._bandCaches = caches
        .._recordBoxes = record
        .._textBase = _textBase
        .._cascadePlan = _cascadePlan
        .._forceFlexLineIds = _forceFlexLineIds
        .._forceTracksIds = _forceTracksIds
        .._forceTableBoxIds = _forceTableBoxIds
        .._lowerTree();
      _usesCssBox |= v._usesCssBox;
      _usesPictures |= v._usesPictures;
      usesTabBar |= v.usesTabBar;
      _usesUi |= v._usesUi;
      _usesStates |= v._usesStates;
      pictureIds.addAll(v.pictureIds);
      if (record != null) {
        caches!.bands[isBase ? page.width : from.toDouble()] = record;
        if (isBase) {
          _recordBoxes = record;
          _isFrameRoot = v._isFrameRoot;
        }
      }
      return v;
    }

    for (final (i, from) in bands.indexed) {
      if (i == _baseBand) {
        trees.add(_tree!);
        continue;
      }
      final shouldRecord = caches != null && !caches.bands.containsKey(from.toDouble());
      recorded[i] = shouldRecord;
      final v = lowerBand(i, fresh: false, recordBox: shouldRecord);
      bandEmitters[i] = v;
      trees.add(v._tree!);
    }

    // Band-consistent container lowering: if the same DOM container lowered to
    // `FlexLine` in one width band and plain `Row`/`Column`/`Wrap`/`Align` in
    // another (or `Tracks` vs plain `Column`/`IntrinsicHeight`), re-lower only
    // the bands taking the incompatible plain shortcut so `_mergeAll` emits one
    // unified widget with responsive properties instead of cloning the subtree.
    if (!options.referenceOnly) {
      for (var round = 0; round < 2; round++) {
        final allFlexLine = <String>{};
        final allPlainFlex = <String>{};
        final allTracks = <String>{};
        final allPlainGrid = <String>{};
        final allTableBox = <String>{};
        final allPlainTable = <String>{};
        for (final e in bandEmitters) {
          if (e == null) continue;
          allFlexLine.addAll(e._emittedFlexLineIds);
          allPlainFlex.addAll(e._emittedPlainFlexIds);
          allTracks.addAll(e._emittedTracksIds);
          allPlainGrid.addAll(e._emittedPlainGridIds);
          allTableBox.addAll(e._emittedTableBoxIds);
          allPlainTable.addAll(e._emittedPlainTableIds);
        }
        final needFlex = allFlexLine.intersection(allPlainFlex)..removeAll(_forceFlexLineIds);
        final needTracks = allTracks.intersection(allPlainGrid)..removeAll(_forceTracksIds);
        final needTableBox = allTableBox.intersection(allPlainTable)..removeAll(_forceTableBoxIds);
        if (needFlex.isEmpty && needTracks.isEmpty && needTableBox.isEmpty) break;
        _forceFlexLineIds = {..._forceFlexLineIds, ...needFlex};
        _forceTracksIds = {..._forceTracksIds, ...needTracks};
        _forceTableBoxIds = {..._forceTableBoxIds, ...needTableBox};
        if (caches != null && recorded.any((r) => r)) {
          caches.forceFlexLineIds.addAll(needFlex);
          caches.forceTracksIds.addAll(needTracks);
          caches.forceTableBoxIds.addAll(needTableBox);
        }

        bool needsRelower(Emitter e) =>
            e._emittedPlainFlexIds.any(_forceFlexLineIds.contains) ||
            e._emittedPlainGridIds.any(_forceTracksIds.contains) ||
            e._emittedPlainTableIds.any(_forceTableBoxIds.contains);

        final baseNeeds = needsRelower(bandEmitters[_baseBand]!);
        if (baseNeeds) {
          final v = lowerBand(_baseBand, fresh: true, recordBox: recorded[_baseBand]);
          bandEmitters[_baseBand] = v;
          trees[_baseBand] = v._tree!;
          _emittedFlexLineIds
            ..clear()
            ..addAll(v._emittedFlexLineIds);
          _emittedPlainFlexIds
            ..clear()
            ..addAll(v._emittedPlainFlexIds);
          _emittedTracksIds
            ..clear()
            ..addAll(v._emittedTracksIds);
          _emittedPlainGridIds
            ..clear()
            ..addAll(v._emittedPlainGridIds);
          _emittedTableBoxIds
            ..clear()
            ..addAll(v._emittedTableBoxIds);
          _emittedPlainTableIds
            ..clear()
            ..addAll(v._emittedPlainTableIds);
          stats
            ..elements = v.stats.elements
            ..flexLines = v.stats.flexLines
            ..plainFlex = v.stats.plainFlex
            ..plainFlows = v.stats.plainFlows
            ..texts = v.stats.texts
            ..placeholders = v.stats.placeholders
            ..positioned = v.stats.positioned
            ..inlineFlows = v.stats.inlineFlows
            ..grids = v.stats.grids;
          stats.gaps
            ..clear()
            ..addAll(v.stats.gaps);
          stats._locations
            ..clear()
            ..addAll(v.stats._locations);
          stats.cssBox
            ..clear()
            ..addAll(v.stats.cssBox);
        }
        for (var i = 0; i < bands.length; i++) {
          if (i == _baseBand) continue;
          if (!baseNeeds && !needsRelower(bandEmitters[i]!)) {
            bandEmitters[i]!
              .._forceFlexLineIds = _forceFlexLineIds
              .._forceTracksIds = _forceTracksIds
              .._forceTableBoxIds = _forceTableBoxIds;
            continue;
          }
          final v = lowerBand(i, fresh: true, recordBox: recorded[i]);
          bandEmitters[i] = v;
          trees[i] = v._tree!;
        }
      }
    }

    _mergingBands = true;
    try {
      _tree = _mergeAll(trees);
    } finally {
      _mergingBands = false;
    }
    stats.bands = bands.length;
    if (_bandCaches != null) {
      _tree = _fitMerged(_tree!);
    } else {
      _collectRefs();
    }
  }

  /// The widgets are the merged tree's: its Refs, each with its element.
  void _collectRefs() {
    final refs = Set<Ref>.identity();
    void collect(X x) {
      switch (x) {
        case Ref r:
          // A state or width fork may share the same Ref on both sides.
          // It has a single call site definition even when it renders twice.
          if (refs.add(r)) collect(r.body);
        case Call c:
          c.pos.forEach(collect);
          c.named.values.forEach(collect);
        case ListX l:
          l.items.forEach(collect);
        case Named nm:
          collect(nm.inner);
        case Fn f:
          collect(f.body);
        case Then t:
          collect(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            collect(v);
          }
        case Cond c:
          collect(c.item);
        case ForX f:
          if (f.data != null) collect(f.data!);
          collect(f.body);
        default:
      }
    }

    collect(_tree!);
    final byId = {for (final e in _elements) e.id: e};
    _refs
      ..clear()
      ..addAll(refs);
    _refNode
      ..clear()
      ..addAll({
        for (final r in refs)
          if (byId[r.id] case final n?) r: n,
      });
    if (!options.sourceShapeOnly) {
      for (final r in _refs.reversed) {
        _fit(r.body);
      }
    }
  }

  /// One expression for [xs], the same thing over each band (null where it
  /// is not there).
  X _merge(List<X?> given) {
    final first = given.first;
    if (first != null) {
      var allIdent = true;
      for (var i = 1; i < given.length; i++) {
        if (!identical(given[i], first)) {
          allIdent = false;
          break;
        }
      }
      if (allIdent) return first;
    }
    final cache = _bandCaches;
    final variants = _variants;
    if (variants != null && given.first != null) {
      // A state with the same input as the base cannot change anything in this
      // subtree. Likewise, a `scheme:dark <rest>` variant equal to `scheme:dark`
      // cannot change anything in this subtree when none of `<rest>`'s atoms
      // differ in light mode. Keep every animation frame.
      var darkIdx = -1;
      for (var i = 1; i < given.length; i++) {
        final g = variants.groups[i - 1];
        if (!g.anim && g.key == 'scheme:dark') {
          darkIdx = i;
          break;
        }
      }
      final darkBase = darkIdx > 0 ? given[darkIdx] : null;
      final keep = List<bool>.filled(given.length, true);
      final activeNonDarkSets = <Set<String>>[];
      var pruned = false;
      for (var i = 1; i < given.length; i++) {
        final g = variants.groups[i - 1];
        if (g.anim || g.isDark) continue;
        final hasActiveSubset = activeNonDarkSets.any(
          (s) => s.length < g.atoms.length && s.every(g.atoms.contains),
        );
        if (!hasActiveSubset && (given[i] == null || _sameInput(given[i], given.first!))) {
          keep[i] = false;
          pruned = true;
        } else {
          activeNonDarkSets.add(g.atoms);
        }
      }
      if (darkBase != null) {
        if (_sameInput(darkBase, given.first!)) {
          keep[darkIdx] = false;
          pruned = true;
        }
        final activeDarkSets = <Set<String>>[];
        for (var i = 1; i < given.length; i++) {
          if (i == darkIdx) continue;
          final g = variants.groups[i - 1];
          if (g.anim || !g.isDark) continue;
          final hasActiveSubset =
              activeNonDarkSets.any(
                (s) => s.length <= g.nonDarkAtoms.length && s.every(g.nonDarkAtoms.contains),
              ) ||
              activeDarkSets.any(
                (s) => s.length < g.nonDarkAtoms.length && s.every(g.nonDarkAtoms.contains),
              );
          if (!hasActiveSubset && (given[i] == null || _sameInput(given[i], darkBase))) {
            keep[i] = false;
            pruned = true;
          } else {
            activeDarkSets.add(g.nonDarkAtoms);
          }
        }
      }
      if (pruned) {
        final changed = <X?>[given.first];
        final groups = <_Group>[];
        for (var i = 1; i < given.length; i++) {
          if (keep[i]) {
            changed.add(given[i]);
            groups.add(variants.groups[i - 1]);
          }
        }
        if (changed.length == 1) return given.first!;
        _variants = _Variants(groups);
        try {
          return _mergeValues(changed);
        } finally {
          _variants = variants;
        }
      }
    }
    // Record the reference projection's band inputs, including wrappers and
    // lists around element Refs. Identical inputs in another variant produce
    // the very same responsive subtree.
    if (cache != null && _mergingBands) {
      final node = given[_baseBand] ?? given.first;
      if (node is Ref || node is Call || node is ListX) {
        final entry = cache.merges[node!];
        if (_recordBoxes == null && entry != null && _sameInputs(entry.$1, given)) return entry.$2;
        final merged = _mergeValues(given);
        if (_recordBoxes != null) cache.merges[node] = (given, merged);
        return merged;
      }
    }
    return _mergeValues(given);
  }

  String? _revealStripKey;

  X _mergeValues(List<X?> given) {
    final firstIdx = given.indexWhere((x) => x != null);
    final first = given[firstIdx]!;
    final prevStrip = _revealStripKey;
    if (_variants != null && given[0] == null && firstIdx > 0 && !_variants!.groups[firstIdx - 1].anim) {
      final k = _variants!.groups[firstIdx - 1].key;
      if (!k.contains(' ') && k != 'scheme:dark') {
        var guaranteed = true;
        for (var i = firstIdx + 1; i < given.length; i++) {
          final gi = _variants!.groups[i - 1];
          if (gi.anim || given[i] == null) continue;
          if (!gi.atoms.contains(k)) {
            guaranteed = false;
            break;
          }
        }
        if (guaranteed) _revealStripKey = k;
      }
    }
    try {
      return _mergeValuesBody(given, first);
    } finally {
      _revealStripKey = prevStrip;
    }
  }

  X _mergeValuesBody(List<X?> given, X first) {
    final variants = _variants;
    X? darkFill;
    if (variants != null && given.any((x) => x == null)) {
      for (var i = 1; i < given.length; i++) {
        final g = variants.groups[i - 1];
        if (!g.anim && g.key == 'scheme:dark' && given[i] != null) {
          darkFill = given[i];
          break;
        }
      }
      darkFill ??= () {
        for (var i = 1; i < given.length; i++) {
          final g = variants.groups[i - 1];
          if (!g.anim && g.isDark && given[i] != null) return given[i];
        }
        return null;
      }();
    }
    var xs = [
      for (var i = 0; i < given.length; i++)
        given[i] ??
            (i > 0 && variants != null && !variants.groups[i - 1].anim && variants.groups[i - 1].isDark
                ? (darkFill ?? first)
                : first),
    ];
    final base = xs[_baseIndex];
    if (xs.every((x) => _same(x, base))) return base;
    // A value the bands pick under the variants: merged only at the distinct
    // breakpoint boundaries present in `xs` (never redundantly re-merging
    // identical bands across nested Picks).
    if (_variants != null && _bandStarts.length > 1 && xs.any((x) => x is Pick)) {
      final starts = <int>{_bandStarts.first};
      for (final x in xs) {
        if (x is Pick) {
          for (final (s, _) in x.runs) {
            starts.add(s);
          }
        }
      }
      final sorted = starts.toList()..sort();
      var per = [
        for (final s in sorted) _merge([for (final x in xs) _pickAt(x, s)]),
      ];
      // Each element under the fork one widget over the bands, as a band
      // fork has it (_hoist): merged band by band, the sides of a fork would
      // each hold their own copy of it.
      if (per.any(_holdsElement)) {
        final variants = _variants;
        final prevBandStarts = _bandStarts;
        final prevBaseBand = _baseBand;
        _variants = null;
        _bandStarts = sorted;
        final bi = sorted.lastIndexWhere((s) => s <= page.width.round());
        _baseBand = bi < 0 ? 0 : bi;
        try {
          per = _hoist(per);
        } finally {
          _variants = variants;
          _bandStarts = prevBandStarts;
          _baseBand = prevBaseBand;
        }
      }
      final runs = <(int, X)>[(sorted.first, per.first)];
      for (var j = 1; j < per.length; j++) {
        if (!_same(per[j], runs.last.$2)) runs.add((sorted[j], per[j]));
      }
      return runs.length == 1 ? runs.single.$2 : Pick(runs, tokens);
    }
    switch (base) {
      // Always handle `Cond` (list-level `if (cond) item`) BEFORE peeling
      // non-extractable `Ref`s so a `Cond` is never wrapped inside `Ref.body`
      // and later hoisted into a non-list named argument (e.g. `FlexCell(child: ...)`).
      case Cond b when xs.every((x) => x is Cond && x.test == b.test):
        final inner = _merge([for (final x in xs) (x as Cond).item]);
        final allEmitter = xs.every((x) => (x as Cond).emitterOwned);
        final commonTags = [
          for (final t in b.disjointTags)
            if (xs.every((x) => (x as Cond).disjointTags.any((u) => identical(u.$1, t.$1) && u.$2 == t.$2))) t,
        ];
        if (inner case final Cond c) {
          final combined = _andBool(b.test, c.test);
          return combined == 'true'
              ? c.item
              : Cond(
                  combined,
                  c.item,
                  disjointTags: Cond.mergeTags(commonTags, c.disjointTags),
                  emitterOwned: allEmitter && c.emitterOwned,
                );
        }
        return Cond(b.test, inner, disjointTags: commonTags, emitterOwned: allEmitter);
      case _ when xs.any((x) => x is Cond):
        return _mergeCond(given, xs);
      case Ref b when b.id.isNotEmpty && xs.every((x) => x is Ref && x.id == b.id):
        final rs = xs.cast<Ref>();
        final owner = _mergeOwner;
        _mergeOwner = b.id;
        final body = _merge([for (final r in rs) r.body]);
        _mergeOwner = owner;
        return Ref(
          body,
          hint: b.hint,
          forced: rs.any((r) => r.forced),
          name: b.name,
          id: b.id,
          extractable: b.extractable,
          pinned: b.pinned,
          paintBoundary: b.paintBoundary,
        );
      // Unforced/forced non-extractable `...Body` paint-boundary Refs are only
      // wrapped around an element's content when that band/state paints
      // decorations (or when an element has no HTML id). Peel them before
      // merging so a decoration present only in `:hover` or `:focus-visible`
      // merges its shared child in place instead of cloning it.
      case _ when xs.any((x) => x is Ref && !x.extractable) && xs.every((x) => x is! Ref || !x.extractable):
        final sample = xs.firstWhere((x) => x is Ref && !x.extractable) as Ref;
        final peeled = [for (final x in xs) x is Ref && !x.extractable ? x.body : x];
        final owner = _mergeOwner;
        if (sample.id.isNotEmpty) _mergeOwner = sample.id;
        final body = _merge(peeled);
        _mergeOwner = owner;
        return Ref(
          body,
          hint: sample.hint,
          forced: xs.any((x) => x is Ref && !x.extractable && x.forced),
          name: sample.name,
          id: sample.id,
          extractable: false,
          pinned: sample.pinned,
          paintBoundary: sample.paintBoundary,
        );
      case Named b when xs.every((x) => x is Named && x.name == b.name):
        return Named(b.name, _merge([for (final x in xs) (x as Named).inner]));
      case Call b
          when b.name != paletteColorCall &&
              xs.every(
                (x) =>
                    x is Call &&
                    x.name == b.name &&
                x.pos.length == b.pos.length &&
                x.ctorConst == b.ctorConst &&
                (b.name != 'StateOwner' || _same(b.named['id'], x.named['id'])) &&
                (b.name != 'TableRow' || _sameSourceNodeId(b.sourceNode, x.sourceNode)) &&
                (!(b.name == 'context.state' || b.name == 'context.stateOf') ||
                    (b.pos.isNotEmpty &&
                        b.pos.last is MapX &&
                        x.pos.last is MapX &&
                        (b.name == 'context.state' || (b.pos.length >= 2 && _same(b.pos.first, x.pos.first))) &&
                        _sameStrings((b.pos.last as MapX).keys, (x.pos.last as MapX).keys))),
          ) &&
          (b.name != 'LineBox' || _canMergeLineBoxes(xs.cast<Call>())):
        final calls = xs.cast<Call>();
        final args = [for (final c in calls) c.named];
        final keys = <String>[];
        for (final a in [args[_baseIndex], ...args]) {
          for (final k in a.keys) {
            if (!keys.contains(k)) keys.add(k);
          }
        }
        final named = <String, X?>{};
        for (final k in keys) {
          final d = argDefaults[b.name]?[k];
          final fill = d == null ? const Lit('null') : Lit(d);
          named[k] = _merge([for (final a in args) a[k] ?? fill]);
        }
        final preserveSource = b.name == 'TableRow' || _persistentStatefulWidgets.contains(b.name);
        final sharedSource = preserveSource &&
                b.sourceNode is Node &&
                (b.sourceNode as Node).id != null &&
                (b.sourceNode as Node).id!.isNotEmpty &&
                calls.every((c) => _sameSourceNodeId(b.sourceNode, c.sourceNode))
            ? b.sourceNode
            : null;
        return Call(
          b.name,
          pos: [
            for (var i = 0; i < b.pos.length; i++) _merge([for (final c in calls) c.pos[i]]),
          ],
          named: named,
          ctorConst: b.ctorConst,
          hostCall: b.hostCall || calls.any((c) => c.hostCall),
        )
          ..why = b.why ?? calls.map((c) => c.why).nonNulls.firstOrNull
          ..sourceNode = sharedSource;
      case MapX b when xs.every((x) => x is MapX && _sameStrings(x.keys, b.keys)):
        final maps = xs.cast<MapX>();
        return MapX(b.keys, [
          for (var i = 0; i < b.keys.length; i++) _merge([for (final m in maps) m.items[i]]),
        ]);
      case ListX _ when base is! MapX && xs.every((x) => x is ListX && x is! MapX):
        return _mergeList(xs.cast<ListX>());
      case Fn b when xs.every((x) => x is Fn && x.params == b.params):
        return Fn(b.params, _merge([for (final x in xs) (x as Fn).body]));
      case ForX b when xs.every((x) => x is ForX && _sameForHeader(x, b)):
        return b.withParts(b.data, _merge([for (final x in xs) (x as ForX).body]));
      case Then b when xs.every((x) => x is Then && x.suffix == b.suffix):
        return Then(_merge([for (final x in xs) (x as Then).target]), b.suffix);
      default:
        // Unify SnappedBackground / DecoratedBox / ColoredBox across states and
        // bands so changing ancestor transforms or hover paints merges decoration
        // in place instead of forking the entire subtree.
        if (_unifyPaintWrappers(xs) case final unified?) return _mergeValues(unified);
        // Unify Row/Column -> Flex(direction: ...) and ClipRRect/ClipRect ->
        // ClipRRect(borderRadius: ...) so responsive direction or radius changes
        // merge their children in place instead of duplicating whole subtrees.
        if (_unifyLayoutWrappers(xs) case final layoutUnified?) return _mergeValues(layoutUnified);
        // Unify Stack([body, Positioned...]) vs bare `body` across states/bands
        // (e.g. `:aria-current::before` / `:hover::after` overlays) so the shared
        // flow body is not duplicated per state.
        if (_unifyStackOverlay(xs) case final stacked?) return _mergeValues(stacked);
        // A wrapper some bands have and others not, where it has a value that
        // does nothing: the others get it at that value, and the bands
        // change the value in place rather than fork the subtree under it
        // (a toast at `translate-x: -50%` from 640 only).
        if (_neutralWrap(xs) case final wrapped?) return _mergeValues(wrapped);
        // Elements under a fork are one widget each, shared by its sides.
        if (xs.any(_holdsElement)) {
          xs = _hoist(xs);
          if (_variants == null) stats.bandForks++;
        }
        if (_variants != null) return _variantLeaf(xs);
        // When 3+ bands do not all share one outer widget, merge any contiguous
        // sub-runs that share a mergeable widget family instead of cloning
        // every band separately (e.g. `Column | Text.rich | Text.rich`).
        if (xs.length >= 3) {
          if (_mergePartialBandRuns(xs) case final partial?) return partial;
        }
        final runs = <(int, X)>[(_bandStarts.first, xs.first)];
        for (var i = 1; i < xs.length; i++) {
          if (!_same(xs[i], runs.last.$2)) runs.add((_bandStarts[i], xs[i]));
        }
        return runs.length == 1 ? runs.single.$2 : Pick(runs, tokens);
    }
  }

  static String _wrapForAnd(String e) => wrapDartExprForAnd(e);
  static String _wrapForOr(String e) => wrapDartExprForOr(e);
  static bool _isSimpleBoolAtom(String s) => isSimpleDartBoolAtom(s);

  static String _andBool(String a, String b) {
    final ta = stripOuterDartParens(a), tb = stripOuterDartParens(b);
    if (ta == 'false') return 'false';
    if (tb == 'false' && isPureDartBoolExpr(ta)) return 'false';
    if (ta == 'true') return tb;
    if (tb == 'true') return ta;
    if (ta == tb && isPureDartBoolExpr(ta)) return ta;
    if (_isSimpleBoolAtom(ta) &&
        _isSimpleBoolAtom(tb) &&
        isPureDartBoolExpr(ta) &&
        ta == stripOuterDartParens(_negAtom(tb))) {
      return 'false';
    }
    String? simplifyDisjAndAtom(String disjExpr, String atom) {
      if (!_isSimpleBoolAtom(atom) || !isPureDartBoolExpr(atom) || !isPureDartBoolExpr(disjExpr)) return null;
      final disj = splitDartTopLevelBinary(disjExpr, '||');
      if (disj == null) return null;
      final normAtom = stripOuterDartParens(atom);
      final neg = stripOuterDartParens(_negAtom(atom));
      final remaining = <String>[];
      for (final d in disj) {
        if (d == normAtom) return normAtom;
        final conj = splitDartTopLevelBinary(d, '&&') ?? <String>[d];
        if (conj.contains(neg)) continue;
        remaining.add(d);
      }
      if (remaining.isEmpty) return 'false';
      if (remaining.length < disj.length) {
        var rem = remaining.first;
        for (var i = 1; i < remaining.length; i++) {
          rem = _orBool(rem, remaining[i]);
        }
        return _andBool(normAtom, rem);
      }
      return null;
    }

    if (simplifyDisjAndAtom(ta, tb) case final simplified?) return simplified;
    if (simplifyDisjAndAtom(tb, ta) case final simplified?) return simplified;
    return '${_wrapForAnd(ta)} && ${_wrapForAnd(tb)}';
  }

  static String _orBool(String a, String b) {
    final ta = cleanDartExpr(a), tb = cleanDartExpr(b);
    if (ta == 'true') return 'true';
    if (tb == 'true' && isPureDartBoolExpr(ta)) return 'true';
    if (ta == 'false') return tb;
    if (tb == 'false') return ta;
    if (ta == tb && isPureDartBoolExpr(ta)) return ta;
    return '${_wrapForOr(ta)} || ${_wrapForOr(tb)}';
  }

  static String _negAtom(String c) => negateDartBoolExpr(c);

  static String _boolIf(String cond, String whenTrue, String whenFalse) {
    final c = cleanDartExpr(cond);
    final t = cleanDartExpr(whenTrue), f = cleanDartExpr(whenFalse);
    if (t == f && isPureDartBoolExpr(c)) return f;
    if (t == 'true' && f == 'false') return c;
    if (t == 'false' && f == 'true') return _negAtom(c);
    if (t == 'true') return _orBool(c, f);
    if (f == 'true') return _orBool(_negAtom(c), t);
    if (t == 'false') return _andBool(_negAtom(c), f);
    if (f == 'false') return _andBool(c, t);
    if (!isPureDartBoolExpr(c)) return '(${_wrapForOr(c)} ? $t : $f)';
    return _orBool(_andBool(c, t), _andBool(_negAtom(c), f));
  }

  /// Merges list items where at least one variant/band is a `Cond(test, item)`
  /// and others have different band tests or are unconditional (`true`),
  /// combining both the inner item and the exact state+width predicate.
  X _mergeCond(List<X?> given, List<X> xs) {
    final inner = _merge([
      for (var i = 0; i < given.length; i++)
        given[i] == null ? null : (xs[i] is Cond ? (xs[i] as Cond).item : xs[i]),
    ]);
    String testAt(int i) => xs[i] is Cond ? (xs[i] as Cond).test : 'true';
    final allEmitter = xs.every((x) => x is! Cond || x.emitterOwned);
    X wrapCond(String expr, X item) {
      if (item case final Cond c) {
        final combined = _andBool(expr, c.test);
        final keepTags = isValidDartExpr(expr) && isValidDartExpr(c.test) ? c.disjointTags : const <(Object, int)>[];
        return combined == 'true'
            ? c.item
            : c.withParts(combined, c.item, disjointTags: keepTags, emitterOwned: allEmitter && c.emitterOwned);
      }
      return expr == 'true' ? item : Cond(expr, item, emitterOwned: allEmitter);
    }

    final variants = _variants;
    if (variants == null) {
      var expr = 'false';
      for (var i = 0; i < xs.length; i++) {
        final t = testAt(i);
        if (t == 'false') continue;
        final mask = List<bool>.filled(xs.length, false)..[i] = true;
        expr = _orBool(expr, _andBool(_test(mask), t));
      }
      return wrapCond(expr, inner);
    }

    final baseTest = testAt(0);
    String? darkTest;
    final emitted = <(Set<String>, String)>[];
    final overrides = <(String, String)>[];
    for (var i = 1; i < xs.length; i++) {
      final g = variants.groups[i - 1];
      if (g.anim || given[i] == null) continue;
      final t = testAt(i);
      if (g.key == 'scheme:dark') {
        if (t != baseTest) darkTest = t;
        continue;
      }
      final atoms = g.atoms;
      var effective = g.isDark && darkTest != null ? darkTest : baseTest;
      for (final (subAtoms, subT) in emitted) {
        if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
          effective = subT;
        }
      }
      if (effective == t) continue;
      emitted.add((atoms, t));
      var effKey = g.key;
      if (_revealStripKey != null && effKey.startsWith('$_revealStripKey ')) {
        effKey = effKey.substring(_revealStripKey!.length + 1);
      }
      overrides.add((effKey, t));
    }
    var expr = baseTest;
    if (darkTest != null && darkTest != baseTest) {
      expr = _boolIf('context.isDark', darkTest, expr);
    }
    for (final (k, t) in overrides) {
      final cond = k == 'scheme:dark' ? 'context.isDark' : 'context.isOn(${str(_sk(k))})';
      expr = _boolIf(cond, t, expr);
    }
    return wrapCond(expr, inner);
  }

  /// Unifies isomorphic Flutter layout/clip widget pairs across bands/states so
  /// their shared children merge in place instead of cloning entire subtrees:
  /// - `Row` <-> `Column` -> `Flex(direction: Axis.horizontal | Axis.vertical)`
  /// - `ClipRRect` <-> `ClipRect` -> `ClipRRect(borderRadius: ... | BorderRadius.zero)`
  /// - `Expanded(child: x)` <-> `x` -> `Expanded(flex: 1 | 0, child: x)`
  List<X>? _unifyLayoutWrappers(List<X> xs) {
    if (_unifyExpanded(xs) case final items?) return items;
    if (xs.every((x) => x is Call && x.pos.isEmpty && (x.name == 'Row' || x.name == 'Column'))) {
      final calls = xs.cast<Call>();
      if (calls.any((c) => c.name == 'Row') && calls.any((c) => c.name == 'Column')) {
        final ctorConst = calls.every((c) => c.ctorConst);
        return [
          for (final c in calls)
            Call(
              'Flex',
              named: {
                'direction': Lit(c.name == 'Row' ? 'Axis.horizontal' : 'Axis.vertical'),
                ...c.named,
              },
              ctorConst: ctorConst,
            )..why = c.why,
        ];
      }
    }
    if (xs.every(
      (x) =>
          x is Call &&
          x.pos.isEmpty &&
          (x.name == 'ClipRRect' || x.name == 'ClipRect') &&
          !x.named.containsKey('clipper'),
    )) {
      final calls = xs.cast<Call>();
      if (calls.any((c) => c.name == 'ClipRRect') && calls.any((c) => c.name == 'ClipRect')) {
        final ctorConst = calls.every((c) => c.ctorConst);
        return [
          for (final c in calls)
            c.name == 'ClipRRect'
                ? c
                : (Call(
                    'ClipRRect',
                    named: {'borderRadius': const Lit('BorderRadius.zero'), ...c.named},
                    ctorConst: ctorConst,
                  )..why = c.why),
        ];
      }
    }
    return null;
  }

  /// An item of a line that is `Expanded` or `Flexible` in some bands and as
  /// wide as its content, or of a stated width, in others: that widget in all of
  /// them, with a flex of 0 where it is not, which a `Flex` lays out as it does
  /// an item that is not flexible. Null where the bands do not share its content.
  List<X>? _unifyExpanded(List<X> xs) {
    if (options.referenceOnly || _variants != null) return null;
    final name = xs.whereType<Call>().map((c) => c.name).where((s) => s == 'Expanded' || s == 'Flexible').firstOrNull;
    if (name == null) return null;
    bool flexible(X x) => x is Call && x.name == name && x.pos.isEmpty && x.named['key'] == null;
    if (xs.every(flexible)) return null;
    if (xs.any((x) => !flexible(x) && ((x is! Call && x is! Ref) || _isParentDataWidget(x)))) return null;
    X content(X x) => flexible(x) ? (x as Call).named['child']! : x;
    X held(X x) =>
        x is Call && x.name == 'SizedBox' && x.pos.isEmpty && x.named['width'] != null && x.named['height'] == null
        ? x.named['child'] ?? x
        : x;
    final first = held(content(xs.first)), ids = _outerIds(first);
    for (final x in xs.skip(1)) {
      final own = held(content(x));
      if (!_same(own, first) && !_outerIds(own).any(ids.contains)) return null;
    }
    final sized = xs.any((x) => !flexible(x) && !identical(held(x), x));
    return [
      for (final x in xs)
        Call(
          name,
          named: {
            if (x case final Call c when flexible(x)) ...c.named else 'flex': const Lit('0'),
            if (flexible(x) && (x as Call).named['flex'] == null) 'flex': const Lit('1'),
            'child': sized && identical(held(content(x)), content(x))
                ? Call('SizedBox', named: {'child': content(x)})
                : content(x),
          },
        ),
    ];
  }

  bool _sameForHeader(ForX a, ForX b) =>
      a.binder == b.binder && a.count == b.count && a.countExpr == b.countExpr && _same(a.data, b.data);

  /// Whether merging [calls] of `LineBox` field-by-field preserves `LineBox`'s
  /// constructor invariants (`!anywhere || !keepWords` and
  /// `lineHeight == null || height == null`) even when independent state
  /// variants are active simultaneously.
  bool _canMergeLineBoxes(List<Call> calls) {
    if (_variants == null) return true;
    final base = calls[_baseIndex];
    final sameKwAw = calls.every(
      (c) => _same(c.named['keepWords'], base.named['keepWords']) && _same(c.named['anywhere'], base.named['anywhere']),
    );
    if (!sameKwAw) {
      var hasAnywhere = false;
      var hasKeepWords = false;
      for (final c in calls) {
        final aw = c.named['anywhere'];
        if (aw != null && (aw is! Lit || aw.code != 'false')) hasAnywhere = true;
        final kw = c.named['keepWords'];
        if (kw == null || kw is! Lit || kw.code != 'false') hasKeepWords = true;
      }
      if (hasAnywhere && hasKeepWords) return false;
    }
    final sameLh = calls.every(
      (c) => _same(c.named['lineHeight'], base.named['lineHeight']) && _same(c.named['height'], base.named['height']),
    );
    if (!sameLh) {
      var hasLineH = false;
      var hasRatioH = false;
      for (final c in calls) {
        if (c.named['lineHeight'] != null) hasLineH = true;
        if (c.named['height'] != null) hasRatioH = true;
      }
      if (hasLineH && hasRatioH) return false;
    }
    return true;
  }

  static bool _isUnconditionalClip(Call w) {
    final cb = w.named['clipBehavior'];
    return cb == null || (cb is Lit && cb.code != 'Clip.none' && cb.code != '.none');
  }

  static const _pureLayoutProxyWrappers = {
    'ExcludeSemantics',
    'Semantics',
    'IgnorePointer',
    'MouseRegion',
    'GestureDetector',
    'Opacity',
    'Transform.rotate',
    'Transform.translate',
    'Transform.scale',
  };

  /// Whether [x] is a `SvgPicture.string` with explicit finite non-negative
  /// literal `width` and `height`, directly or through pure `RenderProxyBox`
  /// pass-through wrappers that never alter layout constraints or intrinsics.
  static bool _isFixedSizeSvgThroughProxy(X x) {
    X? cur = x;
    while (cur != null) {
      if (cur is Ref && cur.call == null) {
        cur = cur.body;
        continue;
      }
      if (cur is Named) {
        cur = cur.inner;
        continue;
      }
      if (cur is! Call) return false;
      if (cur.name == 'SvgPicture.string') {
        final w = cur.named['width'];
        final h = cur.named['height'];
        if (w is! Lit || h is! Lit) return false;
        final wv = double.tryParse(w.code);
        final hv = double.tryParse(h.code);
        return wv != null && wv.isFinite && wv >= 0 && hv != null && hv.isFinite && hv >= 0;
      }
      if (_pureLayoutProxyWrappers.contains(cur.name) && cur.named['child'] != null) {
        cur = cur.named['child'];
        continue;
      }
      return false;
    }
    return false;
  }

  static bool _sameStrings(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static const _paintWrapperNames = {'SnappedBackground', 'DecoratedBox', 'ColoredBox'};
  static const _anyDecorationNames = {'BoxDecoration', 'GradientBand', 'InnerShadow', 'OuterShadow'};

  // Only `BoxDecoration` fits `SnappedBackground`; `DecoratedBox` accepts any
  // `Decoration` (`BoxDecoration`, `GradientBand`, `InnerShadow`, `OuterShadow`)
  // alongside `const BoxDecoration()`.
  static bool _isDecorationExpr(X? d, {bool anyDecoration = false}) => switch (d) {
    Tok t => _isDecorationExpr(t.value, anyDecoration: anyDecoration),
    Call c when c.name == 'BoxDecoration' || (anyDecoration && _anyDecorationNames.contains(c.name)) => true,
    Call c when c.name == darkScheme && c.pos.length == 2 =>
      c.pos.every((e) => _isDecorationExpr(e, anyDecoration: anyDecoration)),
    Call c when c.name == 'context.state' || c.name == 'context.stateOf' => () {
      final vals = _stateValues(c);
      return vals != null && vals.isNotEmpty && vals.every((e) => _isDecorationExpr(e, anyDecoration: anyDecoration));
    }(),
    Pick p when p.runs.isNotEmpty => p.runs.every((r) => _isDecorationExpr(r.$2, anyDecoration: anyDecoration)),
    Sel s =>
      _isDecorationExpr(s.on, anyDecoration: anyDecoration) && _isDecorationExpr(s.off, anyDecoration: anyDecoration),
    _ => false,
  };

  /// Normalizes a mix of `Stack(children: [body, Positioned...])` and bare
  /// `body` widgets across states/bands (e.g. a `::before` or `::after`
  /// indicator that only exists in `:aria-current` or `:hover`) into matching
  /// `Stack`s with `SizedBox.shrink()` in absent overlay slots, so `_mergeValues`
  /// merges the shared `body` once instead of duplicating it per state.
  List<X>? _unifyStackOverlay(List<X> xs) {
    final stacks = <Call>[];
    var hasBare = false;
    for (final x in xs) {
      if (x is Call && x.name == 'Stack' && x.pos.isEmpty && x.named['children'] is ListX) {
        stacks.add(x);
      } else {
        hasBare = true;
      }
    }
    if (stacks.isEmpty || !hasBare) return null;
    final ref = stacks.first;
    final refKids = (ref.named['children'] as ListX).items;
    if (refKids.length < 2) return null;
    bool isOverlay(X c) => c is Call && (c.name == 'Positioned' || c.name == 'Positioned.fill');
    int? flowIdx;
    for (var i = 0; i < refKids.length; i++) {
      if (!isOverlay(refKids[i])) {
        if (flowIdx != null) return null;
        flowIdx = i;
      }
    }
    if (flowIdx == null) return null;
    for (final s in stacks.skip(1)) {
      if (!_same(s.named['clipBehavior'], ref.named['clipBehavior']) ||
          !_same(s.named['fit'], ref.named['fit']) ||
          !_same(s.named['alignment'], ref.named['alignment']) ||
          !_same(s.named['textDirection'], ref.named['textDirection'])) {
        return null;
      }
      final kids = (s.named['children'] as ListX).items;
      if (kids.length != refKids.length) return null;
      for (var i = 0; i < kids.length; i++) {
        if (i == flowIdx ? isOverlay(kids[i]) : !isOverlay(kids[i])) return null;
      }
    }
    final out = <X>[];
    for (final x in xs) {
      if (x is Call && x.name == 'Stack') {
        out.add(x);
      } else {
        final children = <X>[
          for (var i = 0; i < refKids.length; i++) i == flowIdx ? x : Call('SizedBox.shrink'),
        ];
        out.add(
          Call(
            'Stack',
            named: {
              if (ref.named['clipBehavior'] case final v?) 'clipBehavior': v,
              if (ref.named['fit'] case final v?) 'fit': v,
              if (ref.named['alignment'] case final v?) 'alignment': v,
              if (ref.named['textDirection'] case final v?) 'textDirection': v,
              'children': ListX(children),
            },
          ),
        );
      }
    }
    return out;
  }

  /// Normalizes a heterogeneous list of paint wrappers (`SnappedBackground`,
  /// `DecoratedBox`, `ColoredBox`) to one wrapper type so `_mergeValues` can
  /// merge `decoration` and `child` in place without cloning the child subtree.
  List<X>? _unifyPaintWrappers(List<X> xs) {
    var hasSnapped = false, hasDecor = false, hasColored = false;
    var hasOther = false;
    for (final x in xs) {
      if (x is Call && x.pos.isEmpty && _paintWrapperNames.contains(x.name)) {
        if (x.name == 'DecoratedBox' && x.named.containsKey('position')) return null;
        if ((x.name == 'SnappedBackground' || x.name == 'DecoratedBox') && !_isDecorationExpr(x.named['decoration'])) {
          return null;
        }
        if (x.name == 'SnappedBackground') hasSnapped = true;
        if (x.name == 'DecoratedBox') hasDecor = true;
        if (x.name == 'ColoredBox') hasColored = true;
      } else {
        hasOther = true;
      }
    }
    final kinds = (hasSnapped ? 1 : 0) + (hasDecor ? 1 : 0) + (hasColored ? 1 : 0);
    if (kinds < 2) return null;
    final target = hasSnapped ? 'SnappedBackground' : 'DecoratedBox';
    Call convert(Call c) {
      if (c.name == target) return c;
      if (c.name == 'DecoratedBox' && target == 'SnappedBackground') {
        _usesCssBox = true;
        return Call(
          'SnappedBackground',
          named: {...c.named, 'snap': const Lit('false')},
          ctorConst: c.ctorConst,
        )..why = c.why ?? 'the border and background share pixel-aligned paint edges';
      }
      if (c.name == 'ColoredBox') {
        if (target == 'SnappedBackground') _usesCssBox = true;
        return Call(
          target,
          named: {
            if (c.named['key'] case final k?) 'key': k,
            'decoration': Call('BoxDecoration', named: {'color': c.named['color']}),
            if (target == 'SnappedBackground') 'snap': const Lit('false'),
            if (c.named['child'] case final ch?) 'child': ch,
          },
          ctorConst: c.ctorConst,
        )..why = c.why;
      }
      return c;
    }

    // If all entries are paint wrappers, unify directly. If some entries lack a
    // paint wrapper altogether (e.g., transparent at rest, painted on hover),
    // unify the painted entries first so `_neutralWrap` can wrap the bare ones.
    if (!hasOther) {
      return [for (final x in xs) convert(x as Call)];
    }
    if (xs.any((x) => x is Call && _paintWrapperNames.contains(x.name) && x.named['child'] == null)) {
      return null;
    }
    final normalized = [for (final x in xs) x is Call && _paintWrapperNames.contains(x.name) ? convert(x) : x];
    return _neutralWrap(normalized);
  }

  /// The wrappers with a value at which they do nothing, by name: the
  /// argument and that value.
  static const _neutralWrappers = {
    'FractionalTranslation': ('translation', 'Offset.zero'),
    'Transform.translate': ('offset', 'Offset.zero'),
    'Transform.rotate': ('angle', '0'),
    'Transform.scale': ('scale', '1'),
    'Opacity': ('opacity', '1'),
    'Padding': ('padding', 'EdgeInsets.zero'),
    'ConstrainedBox': ('constraints', 'BoxConstraints()'),
    'DecoratedBox': ('decoration', 'BoxDecoration()'),
    'SnappedBackground': ('decoration', 'BoxDecoration()'),
    'ColoredBox': ('color', 'Color(0x00000000)'),
    'ColorFiltered': ('colorFilter', 'ColorFilter.mode(Color(0x00000000), BlendMode.dst)'),
    'ClipRect': ('clipBehavior', 'Clip.none'),
  };

  /// Paint wrappers with a value at which they paint nothing, for uses of
  /// one widget where only some have one ([_unite]).
  static const _neutralPaint = {
    'DecoratedBox': ('decoration', 'BoxDecoration()'),
    'ColoredBox': ('color', 'Color(0x00000000)'),
  };

  static const _parentDataWidgets = {
    'Flexible',
    'Expanded',
    'Positioned',
    'Positioned.fill',
    'FlexCell',
    'TrackCell',
    'TableCell',
  };

  static bool _isParentDataWidget(X x) {
    var cur = x;
    while (cur is Ref && cur.call == null) {
      cur = cur.body;
    }
    return cur is Call && _parentDataWidgets.contains(cur.name);
  }

  static bool _containsCallNamed(X root, String name) {
    var found = false;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (found || !seen.add(x)) return;
      if (x is Call && x.name == name) {
        found = true;
        return;
      }
      if (x is Ref) {
        walk(x.body);
        return;
      }
      x.visitChildren(walk);
    }

    walk(root);
    return found;
  }

  /// Merges contiguous merge-compatible sub-runs inside a 3+ band `Pick` when
  /// full-list merging failed because another band genuinely switched widgets
  /// (e.g. `Column | Text.rich | Text.rich` merges the two `Text.rich` bands).
  X? _mergePartialBandRuns(List<X> xs) {
    String? mergeKey(X x) => switch (x) {
      Call c when c.pos.isEmpty && (c.name == 'Row' || c.name == 'Column' || c.name == 'Flex') =>
        'Flex:${c.ctorConst}',
      Call c when c.pos.isEmpty && (c.name == 'ClipRRect' || c.name == 'ClipRect') && !c.named.containsKey('clipper') =>
        'Clip:${c.ctorConst}',
      Call c
          when c.pos.isEmpty &&
              _paintWrapperNames.contains(c.name) &&
              !(c.name == 'DecoratedBox' && c.named.containsKey('position')) =>
        'Paint:${c.ctorConst}',
      Call c when c.name == 'StateOwner' =>
        c.named['id'] == null
            ? 'StateOwner:null:${c.ctorConst}'
            : (c.named['id'] is Lit ? 'StateOwner:${(c.named['id']! as Lit).code}:${c.ctorConst}' : null),
      Call c when c.name == 'context.state' || c.name == 'context.stateOf' => null,
      Call c => 'Call:${c.name}:${c.pos.length}:${c.ctorConst}',
      Ref r when r.id.isNotEmpty => 'Ref:${r.id}',
      Named nm => 'Named:${nm.name}',
      ListX l when l is! MapX => 'List',
      _ => null,
    };

    final slices = <(int, int)>[];
    var i = 0;
    while (i < xs.length) {
      final k = mergeKey(xs[i]);
      var j = i;
      if (k != null) {
        while (j + 1 < xs.length && mergeKey(xs[j + 1]) == k) {
          j++;
        }
      }
      slices.add((i, j));
      i = j + 1;
    }
    if (slices.length <= 1 || slices.every((s) => s.$1 == s.$2)) return null;

    final origBandStarts = _bandStarts;
    final origBaseBand = _baseBand;
    final origMergingBands = _mergingBands;
    final runs = <(int, X)>[];
    for (final (lo, hi) in slices) {
      final X val;
      if (lo == hi) {
        val = xs[lo];
      } else {
        _bandStarts = origBandStarts.sublist(lo, hi + 1);
        _baseBand = (origBaseBand >= lo && origBaseBand <= hi) ? origBaseBand - lo : 0;
        _mergingBands = false;
        try {
          val = _mergeValues(xs.sublist(lo, hi + 1));
        } finally {
          _bandStarts = origBandStarts;
          _baseBand = origBaseBand;
          _mergingBands = origMergingBands;
        }
      }
      if (runs.isEmpty || !_same(val, runs.last.$2)) {
        runs.add((origBandStarts[lo], val));
      }
    }
    return runs.length == 1 ? runs.single.$2 : Pick(runs, tokens);
  }

  /// [xs] with a wrapper that some of them have round the others too, at
  /// its neutral value ([_neutralWrappers]); null where none fits.
  List<X>? _neutralWrap(List<X> xs) {
    // ParentDataWidgets must remain direct children of their Flex/Stack/Tracks
    // parent; never wrap them inside a neutral paint/transform wrapper.
    if (xs.any(_isParentDataWidget)) return null;
    bool isExtraNeutral(String name) =>
        name == 'SizedBox' || name == 'LineBox' || name == 'StickyBlock' || name == 'Inset';
    // The neutral wrappers [x] starts with, outermost first.
    List<String> chain(X x) {
      final names = <String>[];
      while (x is Call &&
          (_neutralWrappers.containsKey(x.name) || isExtraNeutral(x.name)) &&
          x.named['child'] != null) {
        names.add(x.name);
        x = x.named['child']!;
      }
      return names;
    }

    X peelNeutral(X node) {
      var cur = node;
      while (true) {
        if (cur is Ref && cur.paintBoundary) {
          cur = cur.body;
          continue;
        }
        if (cur is Call &&
            cur.pos.isEmpty &&
            (_neutralWrappers.containsKey(cur.name) || isExtraNeutral(cur.name)) &&
            cur.named['child'] != null) {
          cur = cur.named['child']!;
          continue;
        }
        return cur;
      }
    }

    bool childAligns(Call wrapper) {
      final xCore = peelNeutral(wrapper.named['child']!);
      final xIds = _outerIds(xCore);
      return xs.any((y) {
        if (y is Call && y.name == wrapper.name) return false;
        final yCore = peelNeutral(y);
        if (xCore is Call && yCore is Call && xCore.name == yCore.name) return true;
        if (xIds.isNotEmpty && _outerIds(yCore).any(xIds.contains)) return true;
        return false;
      });
    }

    final chains = [for (final x in xs) chain(x)];
    // Prefer outer CSS transform/opacity/padding wrappers before paint wrappers
    // so `Transform.scale` wraps `SnappedBackground` (matching CSS stacking order)
    // and paint wrappers inside merge into a single widget.
    for (final wantPaint in const [false, true]) {
      for (final x in xs) {
        if (x is! Call || x.pos.isNotEmpty || x.named['child'] == null) continue;
        final isPaint = _paintWrapperNames.contains(x.name);
        if (isPaint != wantPaint) continue;
        final isSized = x.name == 'SizedBox';
        final isLineBox = x.name == 'LineBox';
        final isStickyBlock = x.name == 'StickyBlock';
        final isInset = x.name == 'Inset';
        final n = _neutralWrappers[x.name];
        if (n == null && !isSized && !isLineBox && !isStickyBlock && !isInset) continue;
        if (xs.every((y) => y is Call && y.name == x.name)) return null;
        // Only where the others lack it altogether: one that has it further in
        // has other wrappers round it first, which go round this one.
        if (chains.any((c) => c.isNotEmpty && c.first != x.name && c.contains(x.name))) continue;
        // Transform.scale uses scaleX/scaleY (before _tidy collapses them) plus
        // optional alignment/origin; Transform.rotate also carries alignment/origin.
        // Identity scale (1, 1) and rotation (0) are no-ops for any alignment/origin.
        final neutralArgs = <String, X>{};
        if (x.name == 'Transform.scale') {
          if (x.named.keys.any(
            (k) => k != 'scale' && k != 'scaleX' && k != 'scaleY' && k != 'alignment' && k != 'origin' && k != 'child' && k != 'key',
          )) {
            continue;
          }
          if (x.named.containsKey('scale')) {
            neutralArgs['scale'] = const Lit('1');
          } else {
            neutralArgs['scaleX'] = const Lit('1');
            neutralArgs['scaleY'] = const Lit('1');
          }
          if (x.named['alignment'] case final a?) neutralArgs['alignment'] = a;
          if (x.named['origin'] case final o?) neutralArgs['origin'] = o;
        } else if (x.name == 'Transform.rotate') {
          if (x.named.keys.any((k) => k != 'angle' && k != 'alignment' && k != 'origin' && k != 'child' && k != 'key')) {
            continue;
          }
          neutralArgs['angle'] = const Lit('0');
          if (x.named['alignment'] case final a?) neutralArgs['alignment'] = a;
          if (x.named['origin'] case final o?) neutralArgs['origin'] = o;
        } else if (x.name == 'SnappedBackground') {
          if (x.named.keys.any((k) => k != 'decoration' && k != 'beforeScale' && k != 'snap' && k != 'child' && k != 'key')) {
            continue;
          }
          if (!_isDecorationExpr(x.named['decoration'])) continue;
          neutralArgs['decoration'] = Call('BoxDecoration');
          if (x.named['beforeScale'] case final b?) neutralArgs['beforeScale'] = b;
          if (x.named['snap'] case final s?) neutralArgs['snap'] = s;
        } else if (x.name == 'DecoratedBox') {
          if (x.named.keys.any((k) => k != 'decoration' && k != 'position' && k != 'child' && k != 'key')) continue;
          if (!_isDecorationExpr(x.named['decoration'], anyDecoration: true)) continue;
          final pos = x.named['position'];
          if (xs.any((y) => y is Call && y.name == 'DecoratedBox' && !_same(y.named['position'], pos))) continue;
          neutralArgs['decoration'] = Call('BoxDecoration');
          if (pos != null) neutralArgs['position'] = pos;
        } else if (x.name == 'ColoredBox') {
          if (x.named.keys.any((k) => k != 'color' && k != 'child' && k != 'key')) continue;
          neutralArgs['color'] = Call('Color', pos: [const Lit('0x00000000')]);
        } else if (x.name == 'ColorFiltered') {
          if (x.named.keys.any((k) => k != 'colorFilter' && k != 'child' && k != 'key')) continue;
          neutralArgs['colorFilter'] = Call(
            'ColorFilter.mode',
            pos: [Call('Color', pos: [const Lit('0x00000000')]), const Lit('BlendMode.dst')],
          );
        } else if (x.name == 'ConstrainedBox') {
          if (x.named.keys.any((k) => k != 'constraints' && k != 'child' && k != 'key')) continue;
          neutralArgs['constraints'] = Call('BoxConstraints');
        } else if (isSized) {
          if (x.named.keys.any((k) => k != 'width' && k != 'height' && k != 'child' && k != 'key')) continue;
          if (!childAligns(x)) continue;
        } else if (isLineBox) {
          const allowed = {'keepWords', 'anywhere', 'lineHeight', 'height', 'ascent', 'child', 'key'};
          if (x.named.keys.any((k) => !allowed.contains(k))) continue;
          var hasLineH = false;
          var hasRatioH = false;
          var hasAnywhere = false;
          var hasKeepWords = false;
          var invalidOther = false;
          for (final y in xs) {
            if (y is Call && y.name == 'LineBox') {
              if (y.named.keys.any((k) => !allowed.contains(k))) {
                invalidOther = true;
                break;
              }
              if (y.named['lineHeight'] != null) hasLineH = true;
              if (y.named['height'] != null) hasRatioH = true;
              final aw = y.named['anywhere'];
              if (aw != null && (aw is! Lit || aw.code != 'false')) hasAnywhere = true;
              final kw = y.named['keepWords'];
              if (kw == null || kw is! Lit || kw.code != 'false') hasKeepWords = true;
            } else {
              var direct = y;
              while (direct is Ref && direct.paintBoundary) {
                direct = direct.body;
              }
              if (direct is! Call || (direct.name != 'Text' && direct.name != 'Text.rich' && direct.name != 'RichText')) {
                invalidOther = true;
                break;
              }
              if (direct.named['softWrap'] is Lit && (direct.named['softWrap']! as Lit).code == 'false') {
                invalidOther = true;
                break;
              }
              final ov = direct.named['overflow'];
              if (ov != null &&
                  direct.named['maxLines'] == null &&
                  (ov is! Lit || (ov.code != 'TextOverflow.visible' && ov.code != '.visible'))) {
                invalidOther = true;
                break;
              }
            }
          }
          if (invalidOther || (hasLineH && hasRatioH) || (_variants != null && hasAnywhere && hasKeepWords) || !childAligns(x)) {
            continue;
          }
          neutralArgs['keepWords'] = const Lit('false');
        } else if (isStickyBlock) {
          if (x.named.keys.any((k) => k != 'inset' && k != 'child' && k != 'key')) continue;
          if (xs.any((y) => !(y is Call && y.name == 'StickyBlock') && _containsCallNamed(y, 'Sticky'))) continue;
          if (!childAligns(x)) continue;
          if (x.named['inset'] case final ins?) neutralArgs['inset'] = ins;
        } else if (isInset) {
          const allowed = {
            'insets', 'shares', 'least', 'most', 'mostShares', 'room', 'fits', 'ofRoom', 'keepsHeight', 'height',
            'child', 'key',
          };
          if (x.named.keys.any((k) => !allowed.contains(k))) continue;
          if (!childAligns(x)) continue;
          neutralArgs['insets'] = const Lit('EdgeInsets.zero');
        } else {
          if (x.named.keys.any((k) => k != n!.$1 && k != 'child' && k != 'key')) continue;
          neutralArgs[n!.$1] = Lit(n.$2);
        }
        return [
          for (final y in xs)
            y is Call && y.name == x.name
                ? y
                : (Call(x.name, named: {...neutralArgs, 'child': y}, ctorConst: x.ctorConst)..why = x.why),
        ];
      }
    }
    return null;
  }

  X _pickAt(X x, int from) => x is Pick ? x.runs.lastWhere((r) => r.$1 <= from, orElse: () => x.runs.first).$2 : x;

  /// [xs] with each element subtree they hold made one widget: its bodies
  /// merged over the bands or variants, the same widget wherever a side of
  /// the fork holds it, so a fork copies only what is around elements.
  List<X> _hoist(List<X> xs, {Set<String>? only}) {
    // Memoize by AST object identity so shared subtrees across hundreds of
    // variants are scanned and rewritten at most once, preserving object
    // identity (and all structural-id caches) everywhere nothing is hoisted.
    final refsOf = Map<X, List<Ref>>.identity();
    List<Ref> scanRefs(X x) {
      if (refsOf[x] case final cached?) return cached;
      late final List<Ref> res;
      switch (x) {
        case Ref r when r.id.isNotEmpty && !r.pinned && !r.paintBoundary && (only == null || only.contains(r.id)):
          res = [r];
        case Ref r:
          res = scanRefs(r.body);
        case Call c:
          final out = <Ref>[];
          for (final p in c.pos) {
            out.addAll(scanRefs(p));
          }
          for (final v in c.named.values) {
            out.addAll(scanRefs(v));
          }
          res = out;
        case ListX l:
          final out = <Ref>[];
          for (final item in l.items) {
            out.addAll(scanRefs(item));
          }
          res = out;
        case Named nm:
          res = scanRefs(nm.inner);
        case Fn f:
          res = scanRefs(f.body);
        case Then t:
          res = scanRefs(t.target);
        case Pick p:
          final out = <Ref>[];
          for (final (_, v) in p.runs) {
            out.addAll(scanRefs(v));
          }
          res = out;
        case Cond c:
          res = scanRefs(c.item);
        case ForX f:
          res = [if (f.data != null) ...scanRefs(f.data!), ...scanRefs(f.body)];
        default:
          res = const [];
      }
      return refsOf[x] = res;
    }

    final found = <String, List<Ref?>>{};
    for (final (i, x) in xs.indexed) {
      for (final r in scanRefs(x)) {
        (found[r.id] ??= List<Ref?>.filled(xs.length, null))[i] ??= r;
      }
    }
    if (found.isEmpty) return xs;
    final shared = <String, Ref>{};
    for (final MapEntry(key: id, value: rs) in found.entries) {
      final b = rs.firstWhere((r) => r != null)!;
      if (rs.every((r) => r == null || identical(r, b))) {
        shared[id] = _bandCaches != null ? _withBody(b, b.body, forced: true) : (b..forced = true);
        continue;
      }
      final owner = _mergeOwner;
      _mergeOwner = id;
      final body = _merge([for (final r in rs) r?.body]);
      _mergeOwner = owner;
      shared[id] = Ref(
        body,
        hint: b.hint,
        forced: true,
        name: b.name,
        id: id,
        extractable: b.extractable,
        paintBoundary: b.paintBoundary,
      );
    }
    final swapped = Map<X, X>.identity();
    X swap(X x) {
      if (swapped[x] case final cached?) return cached;
      if (refsOf[x]?.isEmpty ?? false) return x;
      final X res;
      if (x is Ref && !x.paintBoundary && x.id.isNotEmpty && shared.containsKey(x.id)) {
        res = shared[x.id]!;
      } else {
        res = _mapChildren(x, swap);
      }
      return swapped[x] = res;
    }

    return [for (final x in xs) swap(x)];
  }

  /// The ids of the outermost element widgets in [x].
  Set<String> _outerIds(X x) {
    final cache = _bandCaches;
    return cache == null ? _readOuterIds(x) : cache.outerIds[x] ??= _readOuterIds(x);
  }

  Set<String> _readOuterIds(X x) => switch (x) {
    Ref r when r.id.isNotEmpty && !r.paintBoundary => {r.id},
    Ref r => _outerIds(r.body),
    Call c => {...c.pos.expand(_outerIds), ...c.named.values.expand(_outerIds)},
    ListX l => {...l.items.expand(_outerIds)},
    Named nm => _outerIds(nm.inner),
    Fn f => _outerIds(f.body),
    Then t => _outerIds(t.target),
    Pick p => {...p.runs.expand((r) => _outerIds(r.$2))},
    Cond c => _outerIds(c.item),
    ForX f => {if (f.data != null) ..._outerIds(f.data!), ..._outerIds(f.body)},
    _ => const {},
  };

  bool _holdsElement(X x) => switch (x) {
    Ref _ => true,
    Call c => c.pos.any(_holdsElement) || c.named.values.any(_holdsElement),
    ListX l => l.items.any(_holdsElement),
    Named nm => _holdsElement(nm.inner),
    ForX f => (f.data != null && _holdsElement(f.data!)) || _holdsElement(f.body),
    _ => false,
  };

  /// A list's items matched across the bands by element id (else by kind
  /// and place), each merged; one missing over some bands is an \`if\`.
  X _mergeList(List<ListX> ls) {
    String forPrefix(X x) {
      var cur = x;
      while (cur is Cond) {
        cur = cur.item;
      }
      if (cur is! ForX) return '';
      final dataKey = cur.data == null ? '' : (_sameIds != null ? '${_sameId(cur.data!)}' : cur.data!.render(false));
      return 'for:${cur.binder}:${cur.count ?? ''}:${cur.countExpr ?? ''}:$dataKey:';
    }

    String baseItemKey(X x, Map<String, int> seen) {
      final fp = forPrefix(x);
      final id = _idOf(x);
      if (id != null) return '$fp$id';
      final kind = x is Call ? x.name : x.runtimeType.toString();
      final n = seen['$fp#$kind'] = (seen['$fp#$kind'] ?? 0) + 1;
      return '$fp#$kind#$n';
    }

    // Fast path for position-aligned lists with no inserts, removals, or order
    // changes (e.g., hundreds of sibling rows where each `:hover` variant only
    // patches one row). Avoids O(N * V) map construction and full-variant scans
    // while preserving exact subset/dark/anim semantics.
    final baseList = ls[_baseIndex];
    final itemCount = baseList.items.length;
    if (itemCount >= 2 && ls.length >= 2) {
      var sameLen = true;
      final baseOrder = baseList.flexOrder;
      final hasOrder = baseOrder != null && baseOrder.length == itemCount;
      var sameOrder = true;
      for (var i = 0; i < ls.length; i++) {
        if (i == _baseIndex) continue;
        final l = ls[i];
        if (l.items.length != itemCount) {
          sameLen = false;
          break;
        }
        final fo = l.flexOrder;
        if (hasOrder) {
          if (fo == null || fo.length != itemCount) {
            sameOrder = false;
            break;
          }
          for (var j = 0; j < itemCount; j++) {
            if (fo[j] != baseOrder[j]) {
              sameOrder = false;
              break;
            }
          }
          if (!sameOrder) break;
        } else if (fo != null) {
          sameOrder = false;
          break;
        }
      }
      if (sameLen && sameOrder) {
        final baseIds = List<String?>.filled(itemCount, null);
        final seenBaseIds = <String>{};
        var distinctBaseIds = true;
        for (var j = 0; j < itemCount; j++) {
          final item = baseList.items[j];
          if (item is Cond || item is ForX) {
            distinctBaseIds = false;
            break;
          }
          final id = _idOf(item);
          if (id == null || !seenBaseIds.add(id)) {
            distinctBaseIds = false;
            break;
          }
          baseIds[j] = id;
        }
        if (distinctBaseIds) {
          final changedAt = List<List<int>?>.filled(itemCount, null);
          var aligned = true;
          for (var i = 0; i < ls.length && aligned; i++) {
            if (i == _baseIndex) continue;
            final items = ls[i].items;
            for (var j = 0; j < itemCount; j++) {
              final cur = items[j];
              final baseItem = baseList.items[j];
              if (identical(cur, baseItem)) continue;
              if (cur is Cond || cur is ForX || _idOf(cur) != baseIds[j]) {
                aligned = false;
                break;
              }
              final oids = _outerIds(cur);
              if (oids.length != 1 || oids.single != baseIds[j]) {
                aligned = false;
                break;
              }
              (changedAt[j] ??= <int>[]).add(i);
            }
          }
          if (aligned) {
            // Verify base items at changed positions also have single matching outerId
            // so no cross-slot element hoisting (`across`) could ever be missed.
            for (var j = 0; j < itemCount; j++) {
              if (changedAt[j] == null) continue;
              final boids = _outerIds(baseList.items[j]);
              if (boids.length != 1 || boids.single != baseIds[j]) {
                aligned = false;
                break;
              }
            }
          }
          if (aligned) {
            final variants = _variants;
            if (variants == null) {
              final out = List<X>.generate(itemCount, (j) {
                if (changedAt[j] == null) return baseList.items[j];
                return _merge([for (final l in ls) l.items[j]]);
              });
              return ListX(out, flexOrder: hasOrder ? baseOrder : null);
            }
            var darkIdx = -1;
            final animIndices = <int>[];
            final compoundByAtom = <String, List<int>>{};
            for (var i = 1; i < ls.length; i++) {
              final g = variants.groups[i - 1];
              if (g.anim) {
                animIndices.add(i);
              } else if (g.key == 'scheme:dark') {
                darkIdx = i;
              } else if (g.atoms.length > 1 || g.isDark) {
                for (final a in g.atoms) {
                  (compoundByAtom[a] ??= <int>[]).add(i);
                }
              }
            }
            final simpleIndependent = darkIdx == -1 && animIndices.isEmpty && compoundByAtom.isEmpty;
            final out = List<X>.generate(itemCount, (j) {
              final changed = changedAt[j];
              if (changed == null) return baseList.items[j];
              if (simpleIndependent) {
                final subVals = <X?>[baseList.items[j], for (final i in changed) ls[i].items[j]];
                final subGroups = <_Group>[for (final i in changed) variants.groups[i - 1]];
                _variants = _Variants(subGroups);
                try {
                  return _merge(subVals);
                } finally {
                  _variants = variants;
                }
              }
              if (darkIdx > 0 && changed.contains(darkIdx)) {
                return _merge([for (final l in ls) l.items[j]]);
              }
              final keepSet = <int>{...changed, ...animIndices};
              for (final i in changed) {
                for (final a in variants.groups[i - 1].atoms) {
                  if (compoundByAtom[a] case final extra?) keepSet.addAll(extra);
                }
              }
              if (keepSet.length * 2 >= ls.length) {
                return _merge([for (final l in ls) l.items[j]]);
              }
              final keepList = keepSet.toList()..sort();
              final subVals = <X?>[baseList.items[j], for (final i in keepList) ls[i].items[j]];
              final subGroups = <_Group>[for (final i in keepList) variants.groups[i - 1]];
              _variants = _Variants(subGroups);
              try {
                return _merge(subVals);
              } finally {
                _variants = variants;
              }
            });
            return ListX(out, flexOrder: hasOrder ? baseOrder : null);
          }
        }
      }
    }

    // When every input list carries CSS `(order, docIndex)` metadata from a
    // flex/grid container whose children reorder across states, merge directly
    // by `(order, docIndex, baseKey)` buckets sorted in `(order ASC, doc ASC)`.
    // For each source item appearing across multiple `order` buckets under
    // `_variants`, compute a single mutually exclusive cascade over its order
    // profiles so independent states (e.g. `:active` + `:focus`) never render
    // duplicate copies of one item, while keeping distinct items independent.
    if (ls.every((l) => l.flexOrder != null && l.flexOrder!.length == l.items.length)) {
      const keyableWidgets = <String>{
        'FlexCell',
        'TrackCell',
        'Expanded',
        'Flexible',
        'Positioned',
        'Align',
        'Center',
        'Container',
        'ColoredBox',
        'DecoratedBox',
        'Padding',
        'SizedBox',
        'ConstrainedBox',
        'FractionallySizedBox',
        'IntrinsicWidth',
        'IntrinsicHeight',
        'Opacity',
        'Transform',
        'ClipRect',
        'ClipRRect',
        'ClipPath',
        'ClipOval',
        'Focus',
        'Listener',
        'MouseRegion',
        'GestureDetector',
        'Semantics',
        'DefaultTextStyle',
        'Text',
        'RichText',
        'Row',
        'Column',
        'Flex',
        'Wrap',
        'Stack',
        'FlexLine',
        'Tracks',
        'StickyBlock',
        'LineBox',
        'KeyedSubtree',
      };

      X attachKeyToWidget(X w, Call keyExpr) {
        if (w case final Cond c) {
          return c.withItem(attachKeyToWidget(c.item, keyExpr));
        }
        if (w case final Pick p) {
          return Pick([for (final (bp, v) in p.runs) (bp, attachKeyToWidget(v, keyExpr))], p.tokens);
        }
        if (w is Call && keyableWidgets.contains(w.name)) {
          if (w.named.containsKey('key')) return w;
          return Call(
            w.name,
            pos: w.pos,
            named: {'key': keyExpr, ...w.named},
            ctorConst: w.ctorConst,
            hostCall: w.hostCall,
          )
            ..why = w.why
            ..sourceNode = w.sourceNode;
        }
        if (w is Call && w.named.containsKey('key')) return w;
        if (_isParentDataWidget(w)) return w;
        return Call('KeyedSubtree', named: {'key': keyExpr, 'child': w}, ctorConst: true);
      }

      // Attach a deferred emitter-owned private `_Sk(slot)` key; loop binder
      // tuples are materialized AFTER `_scopeStates` and `alphaRenameShadowingForX`
      // inside `_keyDynamicStatefulBoundaries` so nested shadowing binders are
      // disambiguated first and keys never collide with host `ValueKey`s.
      X attachSiblingKey(X x, int skSlot) {
        if (x case final Cond c) {
          return c.withItem(attachSiblingKey(c.item, skSlot));
        }
        if (x case final ForX f) {
          if (f.countExpr == null && f.count == null) return f;
          return f.withParts(f.data, attachSiblingKey(f.body, skSlot));
        }
        final keyExpr = Call(_skClassName, pos: [Lit('$skSlot')], ctorConst: true);
        return attachKeyToWidget(x, keyExpr);
      }

      final keyMeta = <String, (int, int, int, String, bool)>{};
      List<(String, X)> ordKeyList(ListX l, {bool record = false}) {
        final seen = <String, int>{};
        final occs = <String, int>{};
        final fo = l.flexOrder!;
        return [
          for (var j = 0; j < l.items.length; j++)
            () {
              final x = l.items[j];
              final (ord, doc) = fo[j];
              final hasId = _idOf(x) != null;
              final bk = baseItemKey(x, seen);
              final raw = '$bk@ord:$ord:$doc';
              final occ = occs[raw] = (occs[raw] ?? 0) + 1;
              final key = occ == 1 ? raw : '$raw#$occ';
              if (record) keyMeta[key] = (ord, doc, occ, bk, hasId);
              return (key, x);
            }(),
        ];
      }

      final holders = <String, Set<String>>{};
      for (final l in ls) {
        for (final (key, x) in ordKeyList(l)) {
          for (final id in _outerIds(x)) {
            (holders[id] ??= {}).add(key);
          }
        }
      }
      final across = {
        for (final MapEntry(:key, :value) in holders.entries)
          if (value.length > 1) key,
      };
      if (across.isNotEmpty) ls = _hoist(ls, only: across).cast<ListX>();
      final ordKeyed = [for (final l in ls) ordKeyList(l, record: true)];
      final ordByKey = [
        for (final list in ordKeyed) {for (final e in list.reversed) e.$1: e.$2},
      ];
      final sortedKeys = keyMeta.keys.toList()
        ..sort((a, b) {
          final ma = keyMeta[a]!;
          final mb = keyMeta[b]!;
          final c1 = ma.$1.compareTo(mb.$1);
          if (c1 != 0) return c1;
          final c2 = ma.$2.compareTo(mb.$2);
          if (c2 != 0) return c2;
          final c3 = ma.$3.compareTo(mb.$3);
          return c3 != 0 ? c3 : a.compareTo(b);
        });

      final bucketsByItem = <String, List<String>>{};
      final itemOfKey = <String, String>{};
      final itemKeySlot = <String, int>{};
      for (final k in sortedKeys) {
        final m = keyMeta[k]!;
        final occSuffix = m.$3 == 1 ? '' : '#${m.$3}';
        final itemId = m.$5 ? '${m.$4}$occSuffix' : '${m.$4}@${m.$2}$occSuffix';
        itemOfKey[k] = itemId;
        (bucketsByItem[itemId] ??= <String>[]).add(k);
      }
      final anyReorderingItem = bucketsByItem.values.any((b) => b.length > 1);
      final bucketGuard = <String, String>{};
      final bandFactoredItems = <String>{};
      final hoverReorderedItems = <String>{};

      final bpVal = <String, int>{
        for (final b in _bandStarts)
          if (b > 0) tokens.breakpoint(b): b,
      };
      final bandEdges = _bandStarts.toSet();

      bool? evalBandTest(String raw, int w) {
        var s = raw.trim();
        while (s.startsWith('(') && s.endsWith(')')) {
          var depth = 0;
          var wrapsAll = true;
          for (var i = 0; i < s.length - 1; i++) {
            final ch = s[i];
            if (ch == '(') depth++;
            if (ch == ')') {
              depth--;
              if (depth == 0) {
                wrapsAll = false;
                break;
              }
            }
          }
          if (!wrapsAll) break;
          s = s.substring(1, s.length - 1).trim();
        }
        if (s == 'true') return true;
        if (s == 'false') return false;
        List<String> splitTop(String input, String op) {
          final parts = <String>[];
          var depth = 0;
          var start = 0;
          for (var i = 0; i <= input.length - op.length; i++) {
            final ch = input[i];
            if (ch == '(') {
              depth++;
            } else if (ch == ')') {
              depth--;
            } else if (depth == 0 && input.startsWith(op, i)) {
              parts.add(input.substring(start, i));
              i += op.length - 1;
              start = i + 1;
            }
          }
          if (parts.isEmpty) return const [];
          parts.add(input.substring(start));
          return parts;
        }

        final orParts = splitTop(s, ' || ');
        if (orParts.isNotEmpty) {
          var anyTrue = false;
          for (final p in orParts) {
            final v = evalBandTest(p, w);
            if (v == null) return null;
            if (v) anyTrue = true;
          }
          return anyTrue;
        }
        final andParts = splitTop(s, ' && ');
        if (andParts.isNotEmpty) {
          for (final p in andParts) {
            final v = evalBandTest(p, w);
            if (v == null) return null;
            if (!v) return false;
          }
          return true;
        }
        const vp = viewportWidth;
        if (s.startsWith('$vp >= ')) {
          final rhs = s.substring('$vp >= '.length).trim();
          final litBp = int.tryParse(rhs);
          final bp = bpVal[rhs] ?? (litBp != null && bandEdges.contains(litBp) ? litBp : null);
          return bp == null ? null : w >= bp;
        }
        if (s.startsWith('$vp < ')) {
          final rhs = s.substring('$vp < '.length).trim();
          final litBp = int.tryParse(rhs);
          final bp = bpVal[rhs] ?? (litBp != null && bandEdges.contains(litBp) ? litBp : null);
          return bp == null ? null : w < bp;
        }
        return null;
      }

      if (_variants != null) {
        final v = _variants!;
        bool sameProfile(List<String> a, List<String> b) {
          if (a.length != b.length) return false;
          for (var i = 0; i < a.length; i++) {
            if (a[i] != b[i]) return false;
          }
          return true;
        }

        String stripRevealKey(String key) {
          if (_revealStripKey != null && key.startsWith('$_revealStripKey ')) {
            return key.substring(_revealStripKey!.length + 1);
          }
          return key;
        }

        String stateCond(String k) => k == 'scheme:dark' ? 'context.isDark' : 'context.isOn(${str(_sk(k))})';

        for (final entry in bucketsByItem.entries) {
          final itemId = entry.key;
          final buckets = entry.value;
          if (buckets.length <= 1) continue;

          // Separate independent item visibility (`display: none` vs present)
          // from `order` bucket selection per width band so an order-only
          // state (e.g. `:active { order: 1 }`) never clobbers an independent
          // visibility state (e.g. `:hover { display: none }`), while explicit
          // compound overrides (e.g. `:hover:active { display: block }`) win
          // via standard subset precedence.
          final bandGuards = <List<String>>[];
          var bandFactoredOk = true;
          final bandHoverReordered = <String>{};
          for (final w in _bandStarts) {
            final vis = <bool>[];
            final ordBucket = <int?>[];
            for (var i = 0; i < ls.length; i++) {
              int? hitBucket;
              for (var b = 0; b < buckets.length; b++) {
                final x = ordByKey[i][buckets[b]];
                if (x == null) continue;
                final activeAtW = x is Cond ? evalBandTest(x.test, w) : true;
                if (activeAtW == null) {
                  bandFactoredOk = false;
                  break;
                }
                if (activeAtW) {
                  if (hitBucket != null) {
                    bandFactoredOk = false;
                    break;
                  }
                  hitBucket = b;
                }
              }
              if (!bandFactoredOk) break;
              vis.add(hitBucket != null);
              ordBucket.add(hitBucket);
            }
            if (!bandFactoredOk) break;

            // 1. Visibility cascade for this band.
            final baseVis = vis[0];
            bool? darkVis;
            final emittedVis = <(Set<String>, bool)>[];
            final visOverrides = <(String, bool)>[];
            for (var i = 1; i < vis.length; i++) {
              final g = v.groups[i - 1];
              if (g.anim) continue;
              final cur = vis[i];
              if (g.key == 'scheme:dark') {
                if (cur != baseVis) darkVis = cur;
                continue;
              }
              final atoms = g.atoms;
              var effective = g.isDark && darkVis != null ? darkVis : baseVis;
              for (final (subAtoms, subVal) in emittedVis) {
                if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
                  effective = subVal;
                }
              }
              if (cur == effective) continue;
              emittedVis.add((atoms, cur));
              visOverrides.add((stripRevealKey(g.key), cur));
            }
            var visExpr = baseVis ? 'true' : 'false';
            if (darkVis != null && darkVis != baseVis) {
              visExpr = _boolIf('context.isDark', darkVis ? 'true' : 'false', visExpr);
            }
            for (final (k, val) in visOverrides) {
              visExpr = _boolIf(stateCond(k), val ? 'true' : 'false', visExpr);
            }

            if (visExpr == 'false') {
              bandGuards.add(List<String>.filled(buckets.length, 'false'));
              continue;
            }

            // 2. Order-bucket cascade for this band (ignoring absent variants
            //    so `display: none` never acts as an `order` override).
            final firstVisOrd = ordBucket.firstWhere((o) => o != null)!;
            final baseOrd = ordBucket[0] ?? firstVisOrd;
            int? darkOrd;
            final emittedOrd = <(Set<String>, int)>[];
            final ordOverrides = <(String, int)>[];
            for (var i = 1; i < ordBucket.length; i++) {
              final g = v.groups[i - 1];
              if (g.anim) continue;
              final cur = ordBucket[i];
              if (cur == null) continue;
              if (g.key == 'scheme:dark') {
                if (cur != baseOrd) darkOrd = cur;
                continue;
              }
              final atoms = g.atoms;
              var effective = g.isDark && darkOrd != null ? darkOrd : baseOrd;
              for (final (subAtoms, subOrd) in emittedOrd) {
                if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
                  effective = subOrd;
                }
              }
              if (cur == effective) continue;
              emittedOrd.add((atoms, cur));
              if (atoms.any((a) => a.endsWith(':hover'))) {
                bandHoverReordered.add(itemId);
              }
              ordOverrides.add((stripRevealKey(g.key), cur));
            }

            bandGuards.add([
              for (var b = 0; b < buckets.length; b++)
                () {
                  var ordExpr = baseOrd == b ? 'true' : 'false';
                  if (darkOrd != null && (darkOrd == b) != (baseOrd == b)) {
                    ordExpr = _boolIf('context.isDark', darkOrd == b ? 'true' : 'false', ordExpr);
                  }
                  for (final (k, targetB) in ordOverrides) {
                    ordExpr = _boolIf(stateCond(k), targetB == b ? 'true' : 'false', ordExpr);
                  }
                  return _andBool(visExpr, ordExpr);
                }(),
            ]);
          }

          if (bandFactoredOk) {
            bandFactoredItems.add(itemId);
            hoverReorderedItems.addAll(bandHoverReordered);
            for (var b = 0; b < buckets.length; b++) {
              final byExpr = <String, List<bool>>{};
              for (var bi = 0; bi < _bandStarts.length; bi++) {
                final gExpr = bandGuards[bi][b];
                if (gExpr == 'false') continue;
                (byExpr[gExpr] ??= List<bool>.filled(_bandStarts.length, false))[bi] = true;
              }
              var combined = 'false';
              for (final MapEntry(key: gExpr, value: mask) in byExpr.entries) {
                combined = _orBool(combined, _andBool(_test(mask), gExpr));
              }
              bucketGuard[buckets[b]] = combined;
            }
            continue;
          }

          // Fallback when an unparseable `Cond.test` prevents per-band factoring.
          final profiles = <List<String>>[
            for (var i = 0; i < ls.length; i++)
              [
                for (final bk in buckets)
                  switch (ordByKey[i][bk]) {
                    null => 'false',
                    final Cond c => c.test,
                    _ => 'true',
                  },
              ],
          ];
          final baseProf = profiles[0];
          List<String>? darkProf;
          final emitted = <(Set<String>, List<String>)>[];
          final overrides = <(String, List<String>)>[];
          for (var i = 1; i < profiles.length; i++) {
            final g = v.groups[i - 1];
            if (g.anim) continue;
            final p = profiles[i];
            if (g.key == 'scheme:dark') {
              if (!sameProfile(p, baseProf)) darkProf = p;
              continue;
            }
            final atoms = g.atoms;
            var effective = g.isDark && darkProf != null ? darkProf : baseProf;
            for (final (subAtoms, subProf) in emitted) {
              if (subAtoms.length <= atoms.length && subAtoms.every(atoms.contains)) {
                effective = subProf;
              }
            }
            if (sameProfile(p, effective)) continue;
            emitted.add((atoms, p));
            if (atoms.any((a) => a.endsWith(':hover'))) {
              hoverReorderedItems.add(itemId);
            }
            overrides.add((stripRevealKey(g.key), p));
          }
          for (var b = 0; b < buckets.length; b++) {
            var expr = baseProf[b];
            if (darkProf != null && darkProf[b] != baseProf[b]) {
              expr = _boolIf('context.isDark', darkProf[b], expr);
            }
            for (final (k, p) in overrides) {
              expr = _boolIf(stateCond(k), p[b], expr);
            }
            bucketGuard[buckets[b]] = expr;
          }
        }
      }

      // For each reordering logical item under `_variants`, assemble its
      // layout widget across ALL variants (regardless of which `order` bucket
      // each variant placed it in) so independent layout overrides such as
      // `:hover { width: 150px }` are preserved when `:active` or `:focus`
      // moves the item to another `order` position.
      final itemValsByItem = <String, List<X?>?>{};
      if (_variants != null) {
        for (final entry in bucketsByItem.entries) {
          final buckets = entry.value;
          if (buckets.length <= 1) continue;
          final vals = <X?>[];
          var usable = true;
          for (var i = 0; i < ls.length; i++) {
            final byK = ordByKey[i];
            final hits = <X>[
              for (final bk in buckets)
                if (byK[bk] case final x?) x,
            ];
            if (hits.isEmpty) {
              vals.add(null);
            } else if (hits.length == 1) {
              final x = hits.single;
              vals.add(x is Cond ? x.item : x);
            } else if (_bandStarts.length > 1) {
              final perBand = <X?>[];
              var ok = true;
              for (final s in _bandStarts) {
                X? match;
                for (final h in hits) {
                  if (h is Cond) {
                    final v = evalBandTest(h.test, s);
                    if (v == null) {
                      ok = false;
                      break;
                    }
                    if (v) {
                      match = h.item;
                      break;
                    }
                  } else {
                    match = h;
                    break;
                  }
                }
                if (!ok) break;
                perBand.add(match);
              }
              if (ok && perBand.any((x) => x != null)) {
                final savedVariants = _variants;
                _variants = null;
                try {
                  vals.add(_merge(perBand));
                } finally {
                  _variants = savedVariants;
                }
              } else {
                usable = false;
                break;
              }
            } else {
              usable = false;
              break;
            }
          }
          if (usable && vals.any((x) => x != null)) {
            itemValsByItem[entry.key] = vals;
          }
        }
      }

      final guardOwnerRx = RegExp(r"context\.isOn\('([^':]+):");
      bool disableEnclosingOwnerRefs(X x, Set<String> owners, Set<X> seen) {
        if (!seen.add(x)) return false;
        switch (x) {
          case Ref r:
            final hit = disableEnclosingOwnerRefs(r.call ?? r.body, owners, seen);
            if (hit) {
              r.extractable = false;
              r.forced = false;
            }
            return hit;
          case Sel s:
            final a = disableEnclosingOwnerRefs(s.on, owners, seen);
            final b = disableEnclosingOwnerRefs(s.off, owners, seen);
            return a || b;
          case Call c:
            var hit = false;
            if (c.name == 'StateOwner') {
              if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
                if (owners.contains(idLit.code.substring(1, idLit.code.length - 1))) hit = true;
              }
            }
            for (final a in c.pos) {
              if (disableEnclosingOwnerRefs(a, owners, seen)) hit = true;
            }
            for (final v in c.named.values) {
              if (disableEnclosingOwnerRefs(v, owners, seen)) hit = true;
            }
            return hit;
          case ListX l:
            var hit = false;
            for (final it in l.items) {
              if (disableEnclosingOwnerRefs(it, owners, seen)) hit = true;
            }
            return hit;
          case Pick p:
            var hit = false;
            for (final (_, v) in p.runs) {
              if (disableEnclosingOwnerRefs(v, owners, seen)) hit = true;
            }
            return hit;
          case Cond c:
            return disableEnclosingOwnerRefs(c.item, owners, seen);
          case Named nm:
            return disableEnclosingOwnerRefs(nm.inner, owners, seen);
          case ForX f:
            return disableEnclosingOwnerRefs(f.body, owners, seen);
          case Fn f:
            return disableEnclosingOwnerRefs(f.body, owners, seen);
          case Then t:
            return disableEnclosingOwnerRefs(t.target, owners, seen);
          case RecordX r:
            var hit = false;
            for (final (_, v) in r.fields) {
              if (disableEnclosingOwnerRefs(v, owners, seen)) hit = true;
            }
            return hit;
          default:
            return false;
        }
      }

      X wrapGuardOnForX(String guard, X item, [List<(Object, int)> tags = const [], bool emitterOwned = true]) {
        final cleanGuard = cleanDartExpr(guard);
        if (item case final Cond inner) {
          return wrapGuardOnForX(
            _andBool(cleanGuard, inner.test),
            inner.item,
            Cond.mergeTags(tags, inner.disjointTags),
            emitterOwned && inner.emitterOwned,
          );
        }
        if (!options.referenceOnly && item is ForX && (item.countExpr != null || item.count != null)) {
          final lb = item.countExpr != null ? item.binder : 'i';
          final canPush = (!options.keys && options.states) || !dartExprRefsIdentifier(cleanGuard, lb);
          final owners = canPush ? {for (final m in guardOwnerRx.allMatches(cleanGuard)) m[1]!} : const <String>{};
          if (owners.isNotEmpty && disableEnclosingOwnerRefs(item.body, owners, Set<X>.identity())) {
            return item.withParts(item.data, wrapGuardOnForX(cleanGuard, item.body, tags, emitterOwned));
          }
        }
        return Cond(cleanGuard, item, disjointTags: tags, emitterOwned: emitterOwned);
      }

      bool condPairProvenDisjoint(X a, X b) {
        if (a is! Cond || b is! Cond) return false;
        if (a.disjointTags.isNotEmpty && b.disjointTags.isNotEmpty) {
          for (final ta in a.disjointTags) {
            for (final tb in b.disjointTags) {
              if (identical(ta.$1, tb.$1) && ta.$2 != tb.$2) return true;
            }
          }
        }
        return dartBoolExprsDisjoint(
          a.test,
          b.test,
          resolveThreshold: (name) => tokens.breakpointValue(name)?.toDouble(),
        );
      }

      // Tag mutually exclusive order/band buckets of the same logical flex item
      // with structural provenance ONLY when every source band/variant selects
      // at most one bucket (either proven by `bandFactoredItems`, single
      // occurrence per source list, or pairwise independent disjointness proof)
      // and every source Cond guard parses cleanly as a valid Dart expression.
      final itemDisjointGroup = <String, Object>{};
      final itemDisjointArm = <String, int>{};
      for (final entry in bucketsByItem.entries) {
        final buckets = entry.value;
        if (buckets.length <= 1) continue;
        var allGuardsValid = true;
        for (var i = 0; i < ls.length && allGuardsValid; i++) {
          for (final bk in buckets) {
            if (ordByKey[i][bk] case final Cond c when !isValidDartExpr(c.test)) {
              allGuardsValid = false;
              break;
            }
          }
        }
        if (!allGuardsValid) continue;
        var provenExclusive = _variants != null && bandFactoredItems.contains(entry.key);
        if (!provenExclusive) {
          provenExclusive = true;
          for (var i = 0; i < ls.length; i++) {
            final active = <X>[
              for (final bk in buckets)
                if (ordByKey[i][bk] case final v?) v,
            ];
            if (active.length <= 1) continue;
            for (var p = 0; p < active.length && provenExclusive; p++) {
              for (var q = p + 1; q < active.length; q++) {
                if (!condPairProvenDisjoint(active[p], active[q])) {
                  provenExclusive = false;
                  break;
                }
              }
            }
            if (!provenExclusive) break;
          }
        }
        if (provenExclusive) {
          itemDisjointGroup[entry.key] = Object();
        }
      }

      final outItems = <X>[];
      final outOrders = <(int, int)>[];
      for (final k in sortedKeys) {
        final m = keyMeta[k]!;
        final itemId = itemOfKey[k]!;
        final group = itemDisjointGroup[itemId];
        final tags = group == null
            ? const <(Object, int)>[]
            : <(Object, int)>[(group, itemDisjointArm[itemId] = (itemDisjointArm[itemId] ?? 0) + 1)];
        final multiBucket = bucketsByItem[itemId]!.length > 1;
        final shouldKey =
            !options.keys &&
            _variants != null &&
            anyReorderingItem &&
            !hoverReorderedItems.contains(itemId) &&
            (!multiBucket || group != null) &&
            (hoverReorderedItems.isEmpty || multiBucket);
        if (bucketGuard.containsKey(k)) {
          final guard = bucketGuard[k]!;
          if (guard == 'false') continue;
          final innerVals =
              itemValsByItem[itemId] ??
              [
                for (final byK in ordByKey)
                  switch (byK[k]) {
                    null => null,
                    final Cond c => c.item,
                    final x => x,
                  },
              ];
          var merged = _merge(innerVals);
          if (shouldKey) merged = attachSiblingKey(merged, itemKeySlot.putIfAbsent(itemId, () => _nextSkId++));
          if (guard == 'true') {
            outItems.add(merged);
          } else {
            final bucketAllEmitter = bucketsByItem[itemId]!.every(
              (bk) => ordByKey.every((byK) {
                final v = byK[bk];
                return v is! Cond || v.emitterOwned;
              }),
            );
            outItems.add(wrapGuardOnForX(guard, merged, tags, bucketAllEmitter));
          }
          outOrders.add((m.$1, m.$2));
          continue;
        }
        final vals = [for (final byK in ordByKey) byK[k]];
        var merged = _merge(vals);
        if (shouldKey) merged = attachSiblingKey(merged, itemKeySlot.putIfAbsent(itemId, () => _nextSkId++));
        final on = [for (final v in vals) v != null];
        if (on.every((v) => v)) {
          outItems.add(merged);
        } else {
          final outer = _variants != null ? _variantTest(on) : _test(on);
          outItems.add(wrapGuardOnForX(outer, merged, tags));
        }
        outOrders.add((m.$1, m.$2));
      }
      return ListX(outItems, flexOrder: outOrders);
    }

    // When a single list contains multiple conditional/split copies of the same
    // base key (e.g. a responsive-order `Cond(ForX)` split before and after a
    // stationary sibling), disambiguate that key across all lists by its
    // preceding non-duplicate anchor so same-position items merge instead of
    // splitting an unchanged band into separate loops.
    final dupBaseKeys = <String>{};
    for (final l in ls) {
      final seen = <String, int>{};
      final counts = <String, int>{};
      for (final x in l.items) {
        final bk = baseItemKey(x, seen);
        final c = (counts[bk] = (counts[bk] ?? 0) + 1);
        if (c > 1) dupBaseKeys.add(bk);
      }
    }

    List<(String, X)> keyList(ListX l) {
      final seen = <String, int>{};
      final dupSeen = <String, int>{};
      var anchor = '^';
      return [
        for (final x in l.items)
          () {
            final bk = baseItemKey(x, seen);
            if (!dupBaseKeys.contains(bk)) {
              anchor = bk;
              return (bk, x);
            }
            final tagged = '$bk@$anchor';
            final occ = dupSeen[tagged] = (dupSeen[tagged] ?? 0) + 1;
            return (occ == 1 ? tagged : '$tagged#$occ', x);
          }(),
      ];
    }

    // An element that different items hold over different bands (a toast
    // positioned by its insets under 640 and by a share of the width from
    // there) is one widget, shared by the items.
    final holders = <String, Set<String>>{};
    for (final l in ls) {
      for (final (key, x) in keyList(l)) {
        for (final id in _outerIds(x)) {
          (holders[id] ??= {}).add(key);
        }
      }
    }
    final across = {
      for (final MapEntry(:key, :value) in holders.entries)
        if (value.length > 1) key,
    };
    if (across.isNotEmpty) ls = _hoist(ls, only: across).cast<ListX>();
    final keyed = [for (final l in ls) keyList(l)];
    // Preserve the first occurrence when a list repeats an element id.
    final byKey = [
      for (final list in keyed) {for (final e in list.reversed) e.$1: e.$2},
    ];
    final baseKeys = [for (final e in keyed[_baseIndex]) e.$1];
    final baseKeySet = baseKeys.toSet();
    // Items in another order over some states/widths (e.g. a hovered Stack pin
    // raising `z-index` or a responsive `order` change): first try splitting the
    // small set of moved keys by their preceding stationary anchor so the rest
    // of the list stays merged in place instead of N-way forking the entire list.
    var hasOrderConflict = false;
    for (final (i, list) in keyed.indexed) {
      final ks = [
        for (final e in list)
          if (baseKeySet.contains(e.$1)) e.$1,
      ];
      final bs = [
        for (final k in baseKeys)
          if (byKey[i].containsKey(k)) k,
      ];
      if (ks.join('|') != bs.join('|')) {
        hasOrderConflict = true;
        break;
      }
    }
    var activeKeyed = keyed;
    var activeByKey = byKey;
    var activeBaseKeys = baseKeys;
    if (hasOrderConflict) {
      bool isForItem(X? x) {
        var cur = x;
        while (cur is Cond) {
          cur = cur.item;
        }
        return cur is ForX;
      }

      Set<String> deepOwnerIds(X? root) {
        if (root == null) return const {};
        final ids = <String>{};
        final seen = Set<X>.identity();
        void collect(X x) {
          if (!seen.add(x)) return;
          switch (x) {
            case Ref r:
              if (r.id.isNotEmpty) ids.add(r.id);
              collect(r.body);
            case Call c:
              if (c.name == 'StateOwner') {
                final idLit = c.named['id'];
                if (idLit is Lit && idLit.code.length >= 2 && idLit.code.startsWith("'")) {
                  ids.add(idLit.code.substring(1, idLit.code.length - 1));
                }
              }
              c.pos.forEach(collect);
              c.named.values.forEach(collect);
            case ListX l:
              l.items.forEach(collect);
            case Named nm:
              collect(nm.inner);
            case Fn f:
              collect(f.body);
            case Then t:
              collect(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                collect(v);
              }
            case Cond c:
              collect(c.item);
            case ForX f:
              if (f.data != null) collect(f.data!);
              collect(f.body);
            default:
          }
        }

        collect(root);
        return ids;
      }

      // Per-variant LCS against `baseKeys`: keep items in each variant's LCS
      // under their original key and re-key only the items that actually moved
      // out of base order in that variant by their preceding LCS anchor (e.g.
      // a hovered Stack pin raised to the top becomes `pin@@moved@lastPin`).
      // This merges N-way hover z-index stacks cleanly into one flat list even
      // when every sibling raises itself in its own hover state.
      final rekeyed = <List<(String, X)>>[];
      var anyMoved = false;
      for (final (i, list) in keyed.indexed) {
        final ks = [
          for (final e in list)
            if (baseKeySet.contains(e.$1)) e.$1,
        ];
        final bs = [
          for (final k in baseKeys)
            if (byKey[i].containsKey(k)) k,
        ];
        if (ks.join('|') == bs.join('|')) {
          rekeyed.add(list);
          continue;
        }
        // When a variant moves a `ForX` loop that owns one of the variant's
        // state owners (e.g. `tile:hover` setting `order: +1` on `[ForX(tile), S]`),
        // or when responsive bands reorder a stateful `ForX` loop, force the
        // owning `ForX` loop to be split rather than the static sibling so
        // per-iteration guards stay inside `ForX` and move items independently.
        final forceMove = <String>{};
        final preferMove = <String>{};
        final ksPos = {for (var idx = 0; idx < ks.length; idx++) ks[idx]: idx};
        final bsPos = {for (var idx = 0; idx < bs.length; idx++) bs[idx]: idx};
        if (_variants != null && i > 0) {
          final g = _variants!.groups[i - 1];
          final varOwners = <String>{
            for (final a in g.atoms)
              if (a != 'scheme:dark' && a.contains(':')) a.substring(0, a.indexOf(':')),
          };
          if (varOwners.isNotEmpty) {
            for (final k in ks) {
              final item = byKey[i][k] ?? byKey[_baseIndex][k];
              if (!deepOwnerIds(item).any(varOwners.contains)) continue;
              preferMove.add(k);
              if (!isForItem(item)) continue;
              final kp = ksPos[k]!;
              final bp = bsPos[k]!;
              final inverted = ks.any(
                (other) => other != k && !forceMove.contains(other) && (bp < bsPos[other]!) != (kp < ksPos[other]!),
              );
              if (inverted) forceMove.add(k);
            }
          }
        } else if (_variants == null) {
          // Prioritize loops whose states or ranges actually change `order`/`z-index`
          // and never force-move both sides of an inversion pair so a stationary
          // anchor loop (e.g. adjacent stateful loop B) stays unguarded.
          final cands = <(int, String)>[];
          for (final k in ks) {
            final item = byKey[i][k] ?? byKey[_baseIndex][k];
            if (!isForItem(item)) continue;
            preferMove.add(k);
            final ids = deepOwnerIds(item);
            if (ids.any(_stateReorderIds.contains)) {
              cands.add((2, k));
            } else if (ids.any(_rangeReorderIds.contains)) {
              cands.add((1, k));
            }
          }
          cands.sort((a, b) => b.$1.compareTo(a.$1));
          for (final (_, k) in cands) {
            final kp = ksPos[k]!;
            final bp = bsPos[k]!;
            final inverted = ks.any(
              (other) => other != k && !forceMove.contains(other) && (bp < bsPos[other]!) != (kp < ksPos[other]!),
            );
            if (inverted) forceMove.add(k);
          }
        }
        final ksLcs = forceMove.isEmpty ? ks : [for (final k in ks) if (!forceMove.contains(k)) k];
        final bsLcs = forceMove.isEmpty ? bs : [for (final k in bs) if (!forceMove.contains(k)) k];
        final n = ksLcs.length, m = bsLcs.length;
        final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
        for (var a = n - 1; a >= 0; a--) {
          for (var b = m - 1; b >= 0; b--) {
            dp[a][b] = ksLcs[a] == bsLcs[b] ? dp[a + 1][b + 1] + 1 : math.max(dp[a + 1][b], dp[a][b + 1]);
          }
        }
        final inLcs = <String>{};
        var a = 0, b = 0;
        while (a < n && b < m) {
          if (ksLcs[a] == bsLcs[b]) {
            inLcs.add(ksLcs[a]);
            a++;
            b++;
          } else if (dp[a + 1][b] > dp[a][b + 1]) {
            a++;
          } else if (dp[a][b + 1] > dp[a + 1][b]) {
            b++;
          } else if (preferMove.contains(ksLcs[a]) && !preferMove.contains(bsLcs[b])) {
            a++;
          } else if (preferMove.contains(bsLcs[b]) && !preferMove.contains(ksLcs[a])) {
            b++;
          } else {
            a++;
          }
        }
        var anchor = '^';
        final out = <(String, X)>[];
        for (final (k, x) in list) {
          if (baseKeySet.contains(k) && !inLcs.contains(k)) {
            anyMoved = true;
            out.add(('$k@@moved@$anchor', x));
          } else {
            if (inLcs.contains(k)) anchor = k;
            out.add((k, x));
          }
        }
        rekeyed.add(out);
      }
      var resolvedByAnchor = false;
      if (anyMoved) {
        final rByKey = [
          for (final list in rekeyed) {for (final e in list.reversed) e.$1: e.$2},
        ];
        final rBaseKeys = [for (final e in rekeyed[_baseIndex]) e.$1];
        final rBaseSet = rBaseKeys.toSet();
        // Verify all lists now agree on relative order (no remaining pairwise inversions).
        var stillConflicts = false;
        final rOrder = [...rBaseKeys];
        for (final (i, list) in rekeyed.indexed) {
          final ks = [
            for (final e in list)
              if (rBaseSet.contains(e.$1)) e.$1,
          ];
          final bs = [
            for (final k in rBaseKeys)
              if (rByKey[i].containsKey(k)) k,
          ];
          if (ks.join('|') != bs.join('|')) {
            stillConflicts = true;
            break;
          }
          if (i == _baseIndex) continue;
          String? prev;
          for (final (k, _) in list) {
            if (!rOrder.contains(k)) rOrder.insert(prev == null ? 0 : rOrder.indexOf(prev) + 1, k);
            prev = k;
          }
        }
        if (!stillConflicts) {
          // Verify every variant's exact subsequence matches `rOrder`.
          final posOf = {for (var i = 0; i < rOrder.length; i++) rOrder[i]: i};
          for (final list in rekeyed) {
            var last = -1;
            for (final (k, _) in list) {
              final p = posOf[k]!;
              if (p < last) {
                stillConflicts = true;
                break;
              }
              last = p;
            }
            if (stillConflicts) break;
          }
        }
        if (!stillConflicts) {
          // Any element split across two keys (its base slot and a `@@moved@` slot)
          // must first be hoisted into one shared `Ref` across all variants/bands
          // (just like `across` above and the `_hoist(ls)` fallback below), so
          // band/state-specific decorations on the moved element are merged into
          // that shared `Ref` and never clobbered by an enclosing `_hoist`.
          final movedIds = <String>{};
          for (var i = 0; i < rekeyed.length; i++) {
            for (final (k, x) in rekeyed[i]) {
              if (k.contains('@@moved@')) movedIds.addAll(_outerIds(x));
            }
          }
          if (movedIds.isNotEmpty) {
            final hoistedLs = _hoist(ls, only: movedIds).cast<ListX>();
            final mergedRekeyed = [
              for (var i = 0; i < rekeyed.length; i++)
                [
                  for (var j = 0; j < rekeyed[i].length; j++) (rekeyed[i][j].$1, hoistedLs[i].items[j]),
                ],
            ];
            activeKeyed = mergedRekeyed;
            activeByKey = [
              for (final list in mergedRekeyed) {for (final e in list.reversed) e.$1: e.$2},
            ];
          } else {
            activeKeyed = rekeyed;
            activeByKey = rByKey;
          }
          activeBaseKeys = rBaseKeys;
          resolvedByAnchor = true;
        }
      }
      if (!resolvedByAnchor) {
        final hs = _hoist(ls);
        if (_variants != null) return _variantLeaf(hs);
        stats.bandForks++;
        final runs = <(int, X)>[(_bandStarts.first, hs.first)];
        for (var i = 1; i < hs.length; i++) {
          if (!_same(hs[i], runs.last.$2)) runs.add((_bandStarts[i], hs[i]));
        }
        return runs.length == 1 ? runs.single.$2 : Pick(runs, tokens);
      }
    }
    final order = [...activeBaseKeys];
    for (final (i, list) in activeKeyed.indexed) {
      if (i == _baseIndex) continue;
      String? prev;
      for (final (k, _) in list) {
        if (!order.contains(k)) order.insert(prev == null ? 0 : order.indexOf(prev) + 1, k);
        prev = k;
      }
    }
    // Validate that every input list's unique key sequence is an exact
    // subsequence of `order` (including keys absent at `_baseIndex` that
    // invert order between non-base bands/variants).
    final posOfOrder = {for (var i = 0; i < order.length; i++) order[i]: i};
    var orderValid = true;
    for (final list in activeKeyed) {
      var last = -1;
      final seen = <String>{};
      for (final (k, _) in list) {
        if (!seen.add(k)) continue;
        final p = posOfOrder[k];
        if (p == null || p < last) {
          orderValid = false;
          break;
        }
        last = p;
      }
      if (!orderValid) break;
    }
    if (!orderValid) {
      final hs = _hoist(ls);
      if (_variants != null) return _variantLeaf(hs);
      stats.bandForks++;
      final runs = <(int, X)>[(_bandStarts.first, hs.first)];
      for (var i = 1; i < hs.length; i++) {
        if (!_same(hs[i], runs.last.$2)) runs.add((_bandStarts[i], hs[i]));
      }
      return runs.length == 1 ? runs.single.$2 : Pick(runs, tokens);
    }
    final items = <X>[];
    for (final k in order) {
      final vals = [for (final items in activeByKey) items[k]];
      final merged = _merge(vals);
      final on = [for (final v in vals) v != null];
      if (on.every((v) => v)) {
        items.add(merged);
      } else {
        final outer = _variants != null ? _variantTest(on) : _test(on);
        if (merged case final Cond inner) {
          final keepTags =
              isValidDartExpr(outer) && isValidDartExpr(inner.test) ? inner.disjointTags : const <(Object, int)>[];
          items.add(
            inner.withParts(
              _andBool(outer, inner.test),
              inner.item,
              disjointTags: keepTags,
              emitterOwned: inner.emitterOwned,
            ),
          );
        } else {
          items.add(Cond(outer, merged, emitterOwned: true));
        }
      }
    }
    return ListX(items);
  }

  String? _idOf(X x) => switch (x) {
    Ref r when r.id.isNotEmpty => r.id,
    Named nm => _idOf(nm.inner),
    Cond c => _idOf(c.item),
    ForX f => _idOf(f.body),
    Call c when c.name == 'TableRow' && c.sourceNode is Node && (c.sourceNode as Node).id != null && (c.sourceNode as Node).id!.isNotEmpty =>
      (c.sourceNode as Node).id,
    Call c when c.named['child'] != null => _idOf(c.named['child']!),
    Call c when c.name == 'LayoutBuilder' && c.named['builder'] is Fn => _idOf((c.named['builder'] as Fn).body),
    Call c when c.name == 'Stack' && c.named['children'] is ListX && (c.named['children'] as ListX).items.length == 1 =>
      _idOf((c.named['children'] as ListX).items.single),
    _ => null,
  };

  /// The width test true over the bands [on] marks.
  String _test(List<bool> on) {
    const w = viewportWidth;
    final parts = <String>[];
    for (var i = 0; i < on.length; i++) {
      if (!on[i]) continue;
      var j = i;
      while (j + 1 < on.length && on[j + 1]) {
        j++;
      }
      final lo = _bandStarts[i];
      final hi = j + 1 < _bandStarts.length ? _bandStarts[j + 1] : null;
      final from = lo == 0 ? null : tokens.breakpoint(lo), to = hi == null ? null : tokens.breakpoint(hi);
      parts.add(
        from == null ? (to == null ? 'true' : '$w < $to') : (to == null ? '$w >= $from' : '$w >= $from && $w < $to'),
      );
      i = j;
    }
    return parts.length == 1 ? parts.single : parts.map((p) => '($p)').join(' || ');
  }

  /// [child] without the width and height a SizedBox round it says again
  /// after its cell: a FlexLine lays each child out at its cell's size
  /// (`RenderFlexLine`, tight), so a cell's stated size is the child's.
  X _unsized(X child, {X? width, X? height}) {
    if (child is Ref) {
      final body = _unsized(child.body, width: width, height: height);
      if (_bandCaches != null) return identical(body, child.body) ? child : _withBody(child, body);
      child.body = body;
      return child;
    }
    if (child is! Call || child.name != 'SizedBox' || child.pos.isNotEmpty) return child;
    final w = child.named['width'], h = child.named['height'];
    final dropW = width != null && _same(w, width), dropH = height != null && _same(h, height);
    if (!dropW && !dropH) return child;
    final rest = {...child.named}
      ..remove(dropW ? 'width' : '')
      ..remove(dropH ? 'height' : '');
    // A key (`--keys`) stays on the box it names.
    final bare = !rest.containsKey('width') && !rest.containsKey('height') && !rest.containsKey('key');
    if (bare && rest['child'] != null) return rest['child']!;
    return Call('SizedBox', named: rest);
  }

  /// Whether two expressions are the same code.
  bool _same(X? a, X? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    if (_sameIds != null) return _sameId(a) == _sameId(b);
    switch ((a, b)) {
      case (Lit x, Lit y):
        return x.code == y.code && x.k == y.k && x.hostExpr == y.hostExpr;
      case (Tok x, Tok y):
        return x.key == y.key;
      case (Call x, Call y):
        if (x.name != y.name ||
            x.ctorConst != y.ctorConst ||
            x.hostCall != y.hostCall ||
            x.pos.length != y.pos.length) {
          return false;
        }
        for (var i = 0; i < x.pos.length; i++) {
          if (!_same(x.pos[i], y.pos[i])) return false;
        }
        if (x.named.length != y.named.length) return false;
        for (final e in x.named.entries) {
          if (!_same(e.value, y.named[e.key])) return false;
        }
        return true;
      case (ListX x, ListX y):
        if ((x is MapX ? x.keys.join('|') : null) != (y is MapX ? y.keys.join('|') : null)) return false;
        if (x.flexOrder?.length != y.flexOrder?.length) return false;
        if (x.flexOrder != null) {
          for (var i = 0; i < x.flexOrder!.length; i++) {
            if (x.flexOrder![i] != y.flexOrder![i]) return false;
          }
        }
        if (x.items.length != y.items.length) return false;
        for (var i = 0; i < x.items.length; i++) {
          if (!_same(x.items[i], y.items[i])) return false;
        }
        return true;
      case (Named x, Named y):
        return x.name == y.name && _same(x.inner, y.inner);
      case (Ref x, Ref y):
        return x.id == y.id && x.name == y.name && _same(x.body, y.body);
      case (Fn x, Fn y):
        return x.params == y.params && _same(x.body, y.body);
      case (Then x, Then y):
        return x.suffix == y.suffix && _same(x.target, y.target);
      case (Param x, Param y):
        return x.name == y.name;
      case (Cond x, Cond y):
        return x.test == y.test && _same(x.item, y.item);
      case (ForX x, ForX y):
        return _sameForHeader(x, y) && _same(x.body, y.body);
      case (Pick x, Pick y):
        if (x.runs.length != y.runs.length) return false;
        for (var i = 0; i < x.runs.length; i++) {
          if (x.runs[i].$1 != y.runs[i].$1 || !_same(x.runs[i].$2, y.runs[i].$2)) return false;
        }
        return true;
      default:
        return false;
    }
  }

  /// While a merge of the bands or the variants runs, each expression's
  /// structural id: two have one id where [_same] holds, so [_same] is one
  /// comparison and not a walk of both. A merge compares every variant
  /// with the base at each level down to what differs; walked, that is the
  /// variants times the page times its depth (learnly-course: 20 min).
  Expando<int>? _sameIds;
  final Map<String, int> _sameKeys = {};

  /// [_merge] of [trees], with [_same] by structural ids.
  X _mergeAll(List<X> trees) {
    _sameIds = _bandCaches?.ids ?? Expando();
    try {
      return _merge(trees);
    } finally {
      _sameIds = null;
      _sameKeys.clear();
    }
  }

  int _sameId(X x) {
    final keys = _bandCaches?.shapes ?? _sameKeys;
    return _sameIds![x] ??= keys.putIfAbsent(_sameKey(x), () => keys.length);
  }

  // A variant equal to the base can be omitted only if it also carries the
  // same extraction flags, token hints and source order.
  bool _sameInput(X? x, X base) => identical(x, base) || x != null && _same(x, base) && _inputId(x) == _inputId(base);

  int _inputId(X x) {
    final cache = _bandCaches!;
    return cache.inputIds[x] ??= cache.inputShapes.putIfAbsent(
      _sameKey(x, exact: true),
      () => cache.inputShapes.length,
    );
  }

  /// What [_same] compares of [x], its parts by their ids.
  String _sameKey(X x, {bool exact = false}) {
    final id = exact ? _inputId : _sameId;
    String s(String? v) => v == null ? '~' : '${v.length}:$v';
    String ids(Iterable<X> xs) => xs.map(id).join(',');
    String refFlags(Ref r) => exact ? '${s(r.hint)}:${r.forced}:${r.extractable}:${r.pinned}:' : '';
    return switch (x) {
      Lit l => 'L${l.k ? 1 : 0}${l.hostExpr ? 1 : 0}${s(l.code)}',
      Tok t when exact => 'T${s(t.kind)}${s(t.use)}${id(t.value)}',
      Tok t => 'T${s(t.key)}',
      MapX m when exact => 'M${m.keys.map(s).join()}:${ids(m.items)}',
      MapX m => 'M${s(m.keys.join('|'))}${ids(m.items)}',
      ListX l =>
        'A${l.flexOrder == null ? '' : '#${l.flexOrder!.map((o) => '${o.$1}:${o.$2}').join(',')}'}${ids(l.items)}',
      Call c =>
        'C${s(c.name)}${c.ctorConst ? 1 : 0}${c.hostCall ? 1 : 0}(${ids(c.pos)})'
            '${(exact ? c.named.keys : ([...c.named.keys]..sort())).map((k) => '${s(k)}=${switch (c.named[k]) {
              final v? => id(v),
              null => -1,
            }}').join(';')}',
      Named n => 'N${s(n.name)}${id(n.inner)}',
      Ref r => 'R${s(r.id)}${s(r.name)}${refFlags(r)}${id(r.body)}',
      Fn f => 'F${s(f.params)}${id(f.body)}',
      Then t => 'H${s(t.suffix)}${id(t.target)}',
      Param p => 'P${s(p.name)}',
      Cond c => 'D${s(c.test)}${id(c.item)}',
      Pick p => 'K${p.runs.map((r) => '${r.$1}:${id(r.$2)}').join(',')}',
      Tap t => 'G${s(t.id)}${s(t.role)}${s(t.args)}',
      ForX f => 'O${f.count ?? (f.countExpr != null ? '${s(f.binder)}<${s(f.countExpr!)}' : s(f.binder))}${f.data == null ? '' : id(f.data!)}${id(f.body)}',
      RecordX r => 'Q${r.fields.map((f) => '${s(f.$1)}=${id(f.$2)}').join(';')}',
    };
  }

  // -------------------------------------------------------------- widgets

  /// How many elements deep one build method may nest: elements, not
  /// widgets, so a value that adds a widget or takes one away (a padding
  /// from zero) moves no class boundary.
  static const _maxDepth = 3;

  final List<Ref> _refs = [];
  final Map<Ref, Node> _refNode = Map.identity();
  final List<_Def> _defs = [];

  /// The element's subtree as a [Ref]: a private widget if it is
  /// layer-named or too deep, or if the page repeats its shape.
  X _candidate(Node n, X out) {
    String? name;
    var body = out;
    if (body is Named) {
      name = body.name;
      body = body.inner;
    }
    final extractable = n != page.root && n.elementKids.isNotEmpty && !_hasParentDataRoot(body);
    final named = n.name != null && n.name!.trim().isNotEmpty;
    if (!options.sourceShapeOnly) {
      if (_bandCaches != null) {
        body = _fitCached(body);
      } else {
        _fit(body);
      }
    }
    final hint = _hint(n);
    final hasSlots = n.hasSlots;
    final canExtract = extractable && !hasSlots;
    final sourceLandmark =
        options.sourceShapeOnly &&
        canExtract &&
        const {'header', 'nav', 'footer', 'aside', 'form'}.contains(n.tag) &&
        _widgets(body) >= 8;
    final forced = options.sourceShapeOnly
        ? ((canExtract && named && !RegExp(r'\d+$').hasMatch(hint)) || sourceLandmark)
        : (canExtract && named);
    final ref = Ref(
      body,
      hint: hint,
      forced: forced,
      name: name,
      id: n.id ?? '',
      extractable: canExtract,
      pinned: n == page.root,
    );
    _refs.add(ref);
    _refNode[ref] = n;
    return ref;
  }

  /// Widgets in a subtree, to tell whether sharing it saves code.
  static int _widgets(X x) => switch (x) {
    Call c =>
      1 + c.pos.fold<int>(0, (s, i) => s + _widgets(i)) + c.named.values.fold<int>(0, (s, i) => s + _widgets(i)),
    ListX l => l.items.fold<int>(0, (s, i) => s + _widgets(i)),
    Named nm => _widgets(nm.inner),
    Ref r => _widgets(r.body),
    Fn f => _widgets(f.body),
    Pick p => p.runs.fold<int>(0, (s, r) => s + _widgets(r.$2)),
    Cond c => _widgets(c.item),
    ForX f => _widgets(f.body),
    _ => 0,
  };

  /// An `EdgeInsets` call's left, top, right and bottom as Dart, or null.
  static List<String>? _insetSides(Call c) {
    String r(X? x) => x == null ? '0' : x.render(true);
    final p = c.pos, n = c.named;
    return switch (c.name) {
      'EdgeInsets.all' when p.length == 1 => [r(p[0]), r(p[0]), r(p[0]), r(p[0])],
      'EdgeInsets.symmetric' => [r(n['horizontal']), r(n['vertical']), r(n['horizontal']), r(n['vertical'])],
      'EdgeInsets.only' => [r(n['left']), r(n['top']), r(n['right']), r(n['bottom'])],
      'EdgeInsets.fromLTRB' when p.length == 4 => [r(p[0]), r(p[1]), r(p[2]), r(p[3])],
      _ => null,
    };
  }

  /// [a] against [b] with their runs of digits read as numbers: `9` before
  /// `10`.
  static int _naturalOrder(String a, String b) {
    final ra = RegExp(r'\d+|\D+').allMatches(a).map((m) => m[0]!).toList();
    final rb = RegExp(r'\d+|\D+').allMatches(b).map((m) => m[0]!).toList();
    for (var i = 0; i < ra.length && i < rb.length; i++) {
      final (x, y) = (ra[i], rb[i]);
      final (nx, ny) = (int.tryParse(x), int.tryParse(y));
      final c = nx != null && ny != null && nx != ny ? nx.compareTo(ny) : x.compareTo(y);
      if (c != 0) return c;
    }
    return ra.length.compareTo(rb.length);
  }

  /// What the page calls the element as one of a kind: its tag and class
  /// attribute, else its tag and layer-name. Null where it has neither.
  String? _groupIdentity(Ref r) {
    final id = _identity(r);
    if (!options.sourceShapeOnly || id == null) return id;
    final n = _refNode[r];
    final cls = n?.attrs['class']?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n != null && cls != null && cls.contains(' ')) {
      // Group modifier-class variants (`flex pill ok` vs `flex pill warn`,
      // `card active` vs `card`) under their first non-utility semantic class
      // (`span.pill`, `div.card`); `sigOf` still requires identical widget
      // structure before unifying.
      final semantic = cls.split(' ').firstWhere((c) => c.isNotEmpty && !_isUtility(c), orElse: () => '');
      if (semantic.isNotEmpty) return '${n.tag}.$semantic';
    }
    return id;
  }

  String? _identity(Ref r) {
    final n = _refNode[r];
    if (n == null) return null;
    final comp = n.component?.name?.trim();
    if (comp != null && comp.isNotEmpty) return '${n.tag}|comp:$comp';
    final cls = n.attrs['class']?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cls != null && cls.isNotEmpty) {
      final parts = cls.split(' ').where((c) => c.isNotEmpty).toList();
      // Multi-token utility-only class lists (e.g. `flex flex-col p-4`) or
      // single pure utility tokens (`flex`, `p-4`, `w-1/2`) are anonymous
      // styling rather than semantic component identities. Keep single
      // hyphenated semantic names like `shadow-card`.
      final isUtilityOnly = parts.length > 1
          ? parts.every(_isUtility)
          : (_utilityWords.contains(parts.single) || RegExp(r'[:\[\]/!.%#()]|-\d').hasMatch(parts.single));
      if (!isUtilityOnly) return '${n.tag}.$cls';
    }
    final layer = n.name?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (layer != null && layer.isNotEmpty) return '${n.tag}|$layer';
    if (n.tag == 'div' && n.parent?.tag == 'dl') {
      final parentName = _nameOf(n.parent!);
      if (parentName != null) return 'dl.$parentName>div';
    }
    if (_repeatOf(n) case final rep?) return '${n.tag}|rep:$rep';
    return null;
  }

  /// JSX `.map()` repeat provenance inherited from [n]'s parent when [n] shares
  /// its tag with at least one sibling inside that repeat container.
  static String? _repeatOf(Node n) {
    final parent = n.parent;
    final rep = parent?.component?.repeat?.trim();
    if (parent == null || rep == null || rep.isEmpty) return null;
    var sameTag = 0;
    for (final k in parent.elementKids) {
      if (k.tag == n.tag && ++sameTag >= 2) return rep;
    }
    return null;
  }

  static String? _singularizeRepeat(String? raw) {
    final w = _words(raw);
    if (w == null || w.length < 3) return w;
    if (w.endsWith('ies') && w.length > 4) return '${w.substring(0, w.length - 3)}y';
    if (w.endsWith('ses') || w.endsWith('xes') || w.endsWith('ches') || w.endsWith('shes')) {
      return w.substring(0, w.length - 2);
    }
    if (w.endsWith('s') && !w.endsWith('ss') && !w.endsWith('us') && !w.endsWith('is')) {
      return w.substring(0, w.length - 1);
    }
    return w;
  }

  /// A class name from the layer-name, else the tag and the element's index.
  String _hint(Node n) {
    if (n.tag == 'div' && n.parent?.tag == 'dl' && _nameOf(n) == null) {
      final parentName = _nameOf(n.parent!);
      if (parentName != null) return '${parentName[0].toUpperCase()}${parentName.substring(1)}Item';
    }
    var w = _nameOf(n) ?? _textName(n);
    if (w == null) {
      // A box with no name of its own: its tag in what it is part of.
      String? owner;
      for (var p = n.parent; p != null && owner == null; p = p.parent) {
        owner = _nameOf(p);
      }
      final tag = _generic.contains(n.tag) ? _role(n) : _words(n.tag) ?? 'box';
      w = owner == null ? tag : '$owner${tag[0].toUpperCase()}${tag.substring(1)}';
    }
    return w[0].toUpperCase() + w.substring(1);
  }

  /// The tags that say nothing of what their element is: it is named for
  /// its role ([_role]).
  static const _generic = {'div', 'span', 'img', 'svg', 'picture'};

  static String _cap(String w) => w.isEmpty ? '' : w[0].toUpperCase() + w.substring(1);

  /// The class name of uses named apart that are all one [_role]: `_Pill`.
  String? _roleOfAll(List<Ref> g) {
    final roles = {
      for (final r in g)
        if (_refNode[r] case final n?) _generic.contains(n.tag) ? _role(n) : _words(n.tag) ?? 'box',
    };
    return roles.length == 1 ? '_${_cap(roles.single)}' : null;
  }

  /// What a box the page gives no name is, by how it looks and what it
  /// holds, in lowerCamelCase: `pill` (text in a rounded paint), `avatar`
  /// (a picture in a circle), `card` (boxes in a paint), `row`.
  String _role(Node n) {
    if (n.tag == 'img' || n.tag == 'picture') return 'picture';
    if (n.tag == 'svg') return 'icon';
    final kids = [
      for (final k in _inFlow(n))
        if (k is Node && k.pseudo == null) k,
    ];
    final text = _inFlow(n).any((k) => k is Run && k.text.trim().isNotEmpty);
    final bg = n['background-color'];
    final painted =
        (bg != null && bg != 'transparent' && !RegExp(r'[,/]\s*0\)$').hasMatch(bg)) ||
        ((parseLen(n['border-top-width'])?.px ?? 0) > 0 && (n['border-top-style'] ?? 'none') != 'none') ||
        (n['box-shadow'] ?? 'none') != 'none';
    final picture = (n['background-image'] ?? '').contains('url(');
    final r = parseRadiusLen(n['border-top-left-radius']);
    final w = parseLen(n['width']), h = parseLen(n['height']);
    final hPx = h != null && h.isPx ? h.px : null, wPx = w != null && w.isPx ? w.px : null;
    final half = r != null && ((r.share ?? 0) >= 0.5 || (r.isPx && (r.px >= 999 || (hPx != null && r.px * 2 >= hPx))));
    final round = half && (wPx == null || hPx == null ? (r.share ?? 0) >= 0.5 : wPx == hPx);
    final pill = half && !round;
    if (kids.isEmpty && !text) {
      if (picture) return round ? 'avatar' : 'picture';
      if ((hPx != null && hPx <= 2) || (wPx != null && wPx <= 2)) return 'rule';
      if (round) return 'dot';
      if (pill) return 'bar';
      return painted ? 'block' : 'spacer';
    }
    if (kids.isEmpty) {
      if (round) return 'badge';
      if (pill) return 'pill';
      return painted ? 'tag' : 'label';
    }
    if (kids.length == 1 && !text && const {'img', 'svg', 'picture'}.contains(kids.single.tag)) {
      if (round) return 'avatar';
      return kids.single.tag == 'svg' ? 'iconBox' : 'frame';
    }
    if (painted) {
      if (round) return 'badge';
      return pill ? 'pill' : 'card';
    }
    if (_isFlexBox(n)) {
      if ((n['flex-wrap'] ?? 'nowrap') != 'nowrap') return 'wrap';
      return (n['flex-direction'] ?? 'row').startsWith('row') ? 'row' : 'column';
    }
    if ((n['display'] ?? '').contains('grid')) return 'grid';
    if (text || kids.every((k) => (k['display'] ?? 'inline').startsWith('inline'))) return 'text';
    return 'group';
  }

  /// What the page calls an element, in lowerCamelCase: its first class
  /// that says what it is (not a utility class such as Tailwind's), its
  /// `id`, its `aria-label` or `role`, a landmark's tag with its heading
  /// (`menuSection`), its `layer-name`. Null where it has none.
  String? _nameOf(Node n) => _names.putIfAbsent(n, () {
    if (_words(n.component?.name) case final w?) return w;
    for (final c in (n.attrs['class'] ?? '').trim().split(RegExp(r'\s+'))) {
      if (c.isNotEmpty && !_isUtility(c)) {
        if (_words(c) case final w?) return w;
      }
    }
    if (_words(n.attrs['id']) case final w?) return w;
    if (_words(_few(n.attrs['aria-label'])) case final w?) return w;
    final role = n.attrs['role'];
    if (role != null && role != 'presentation' && role != 'none') {
      if (_words(role) case final w?) return w;
    }
    if (_repeatOf(n) case final rep?) {
      if (_singularizeRepeat(rep) case final w?) return w;
    }
    if (const {'header', 'nav', 'main', 'footer', 'section', 'article', 'aside', 'form', 'dialog'}.contains(n.tag)) {
      final heading = _headingOf(n);
      final w = heading == null ? null : _words('${_few(heading)} ${n.tag}');
      return w ?? n.tag;
    }
    return _words(n.name);
  });

  final Map<Node, String?> _names = {};

  /// A control's or a heading's words with its tag: `addToCartButton`.
  String? _textName(Node n) {
    if (!const {
      'button',
      'a',
      'label',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
      'li',
      'summary',
      'legend',
      'th',
    }.contains(n.tag)) {
      return null;
    }
    final text = _few(_textOf(n));
    if (text == null) return null;
    final tag = switch (n.tag) {
      'a' => 'link',
      'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => 'heading',
      'li' => 'item',
      'th' => 'header',
      _ => n.tag,
    };
    return _words('$text $tag');
  }

  /// The first heading under [n] (its own sections' aside), its text.
  String? _headingOf(Node n) {
    for (final k in n.elementKids) {
      if (RegExp(r'^h[1-6]$').hasMatch(k.tag)) return _textOf(k);
      if (const {'section', 'article', 'nav', 'aside'}.contains(k.tag)) continue;
      if (_headingOf(k) case final h?) return h;
    }
    return null;
  }

  /// [n]'s text, its runs in order.
  static String _textOf(Node n) {
    final out = StringBuffer();
    void walk(Node n) {
      for (final k in n.kids) {
        if (out.length > 60) return;
        if (k is Run) out.write('${k.text} ');
        if (k is Node && k.pseudo == null) walk(k);
      }
    }

    walk(n);
    return out.toString().trim();
  }

  /// The first few words of [s] (at most three), or null.
  static String? _few(String? s) {
    if (s == null) return null;
    final ws = s.split(RegExp(r'[^A-Za-z0-9]+')).where((w) => w.isNotEmpty).take(3).toList();
    return ws.isEmpty ? null : ws.join(' ');
  }

  /// Whether a class is a utility (Tailwind's `flex`, `px-4`, `md:grid`,
  /// Bootstrap's `d-flex`, `mt-3`) rather than a name for what the
  /// element is.
  static bool _isUtility(String c) {
    if (RegExp(r'[:\[\]/!.%#()]').hasMatch(c) || c.startsWith('-')) return true;
    if (_utilityWords.contains(c)) return true;
    return _utilityPrefix.hasMatch(c);
  }

  static const _utilityWords = {
    'flex', 'grid', 'block', 'inline', 'hidden', 'contents', 'table', 'relative', 'absolute', 'fixed', 'sticky', //
    'static', 'container', 'truncate', 'uppercase', 'lowercase', 'capitalize', 'italic', 'underline', 'antialiased',
    'shrink', 'grow', 'isolate', 'transform', 'transition', 'filter', 'ring', 'border', 'rounded', 'shadow',
    'outline', 'invisible', 'visible', 'group', 'peer', 'resize', 'grayscale', 'invert', 'sepia', 'dark', 'row',
    'col', 'clearfix', 'ordinal', 'tabular-nums', 'sr-only', 'not-sr-only', 'prose', 'blur', 'snap',
  };

  static final _utilityPrefix = RegExp(
    r'^(m|p)[trblxyse]?-|^(w|h|size|min-w|max-w|min-h|max-h|gap|gap-x|gap-y|space-x|space-y|inset|inset-x|inset-y|'
    r'top|right|bottom|left|start|end|z|order|col|row|basis|grow|shrink|flex|grid|text|font|leading|tracking|bg|from|'
    r'via|to|border|rounded|shadow|opacity|ring|outline|fill|stroke|items|justify|content|self|place|overflow|'
    r'overscroll|object|aspect|translate|rotate|scale|skew|origin|transition|duration|ease|delay|animate|cursor|'
    r'select|pointer-events|decoration|underline-offset|list|divide|backdrop|brightness|contrast|drop-shadow|'
    r'hue-rotate|saturate|line-clamp|whitespace|break|columns|float|clear|mix-blend|bg-blend|accent|caret|scroll|'
    r'touch|will-change|appearance|align|indent|auto-cols|auto-rows|d|display|sr|not|peer|group|has|aria|data|'
    r'sm|md|lg|xl|2xl|fw|fs|lh|ms|me|ps|pe|mx|my|px|py|g|gx|gy|position|visually|is|js|u|ui|tw)-',
  );

  /// Makes widgets of [body]'s subtrees until it nests no more than
  /// [_maxDepth] elements: each time, the outermost subtree on its deepest
  /// path that is still written in place.
  void _fit(X body, [int limit = _maxDepth]) {
    for (var (d, r) = _deep(body); d > limit && r != null; (d, r) = _deep(body)) {
      r.forced = true;
      _fit(r.body);
    }
  }

  /// How many elements [x] nests, down its `child` and `children` (a
  /// widget of its own counts one), and the outermost subtree on the
  /// deepest path that is written in place.
  (int, Ref?) _deep(X x) {
    final cache = _bandCaches;
    return cache == null ? _deepOf(x) : cache.depths[x] ??= _deepOf(x);
  }

  (int, Ref?) _deepOf(X x) {
    switch (x) {
      case Ref r:
        if (r.forced) return (1, null);
        final (d, inner) = _deep(r.body);
        return r.pinned ? (d, inner) : (d + 1, r);
      case Pick p:
        var best = (0, null as Ref?);
        for (final (_, v) in p.runs) {
          final d = _deep(v);
          if (d.$1 > best.$1) best = d;
        }
        return best;
      case Cond c:
        return _deep(c.item);
      case ForX f:
        return _deep(f.body);
      case Named nm:
        return _deep(nm.inner);
      case Fn f:
        return _deep(f.body);
      case ListX l:
        var best = (0, null as Ref?);
        for (final i in l.items) {
          final d = _deep(i);
          if (d.$1 > best.$1) best = d;
        }
        return best;
      case Sel s:
        final (a, b) = (_deep(s.on), _deep(s.off));
        return a.$1 >= b.$1 ? a : b;
      case Call c:
        var best = (0, null as Ref?);
        for (final e in c.named.entries) {
          if (e.key == 'child' || e.key == 'children' || e.value is Fn) {
            final d = _deep(e.value);
            if (d.$1 > best.$1) best = d;
          }
        }
        return best;
      default:
        return (0, null);
    }
  }

  /// Gives out the private widgets once the page is lowered: every
  /// candidate's shape (its code with the text, ids, pictures and colours
  /// left out) is grouped with the same shapes on the page; a group of two
  /// or more is one widget, with parameters where its uses differ, and a
  /// forced candidate is a widget alone.
  void _finishWidgets() {
    // The screen's own build puts CssStates and a Builder round the tree,
    // and the page's text style.
    final timing = Platform.environment.containsKey('H2F_TIMING');
    final clock = Stopwatch()..start();
    void lap(String what) {
      if (!timing) return;
      stderr.writeln('${page.id} $what ${clock.elapsedMilliseconds} ms');
      clock.reset();
    }

    if (!options.sourceShapeOnly) _fit(_tree!);
    lap('fit');
    final preMemo = Map<X, String>.identity();
    final preDigest = {
      for (final r in _refs)
        if (r.extractable || r.forced) r: _wholeTreeKey(r.body, memo: preMemo),
    };
    _uniteByAttribute();
    _uniteByComponent();
    lap('unite');
    final groups = <String, List<Ref>>{};
    final leavesOf = Map<Ref, List<_Leaf>>.identity();
    final namesOf = Map<Ref, List<(X, String)>>.identity();
    final expanded = Expando<int>();
    if (timing) {
      final sizes = [for (final r in _refs) _expanded(r.body, expanded)]..sort();
      stderr.writeln('${page.id} shapes: ${sizes.length}, largest ${sizes.reversed.take(3).toList()}');
    }
    // Elements are one widget where the page says they are one thing: the
    // elements of a class (its tag and class attribute), else of a
    // layer-name ([_identity]), that are drawn alike. Whether they are, and
    // what each passes, depends on how many elements have the name, never
    // on which happen to be equal: an edit to one element of a widget makes
    // it a widget of its own and leaves the others as they were.
    final idNodes = <String, Set<Node>>{};
    for (final r in _refs) {
      if (!r.extractable && !r.forced) continue;
      if (_groupIdentity(r) case final id?) (idNodes[id] ??= Set.identity()).add(_refNode[r]!);
    }
    final sigOf = Map<Ref, String>.identity();
    for (final (i, r) in _refs.indexed) {
      if (!r.extractable && !r.forced) continue;
      final sig = StringBuffer();
      final leaves = <_Leaf>[];
      final names = <(X, String)>[];
      if (_expanded(r.body, expanded) > _shapeCap) {
        // Spelled out, the subtree is past any shape worth comparing: a Ref
        // shared by every side of forks nested deep is read on each side,
        // so the shape grows with the sides to the power of the depth. It
        // is a shape of its own.
        stats.gap('widget shape past ${_shapeCap ~/ 1000}k nodes');
        sig.write('#$i');
      } else {
        _slots = {};
        _walk(r.body, sig, leaves, '', names);
        _slots = null;
      }
      leavesOf[r] = leaves;
      namesOf[r] = names;
      sigOf[r] = sig.toString();
    }
    // The order, and the words that name a class apart, are read from the
    // shape with its numbers left out, and from every instance of that: an
    // edit to a number moves no class and renames none.
    final skelMemo = <String, String>{};
    String skeleton(String k) => skelMemo[k] ??= k.replaceAll(_skelNumRx, '#');
    bool named(Ref r) {
      final id = _groupIdentity(r);
      return id != null && idNodes[id]!.length >= 2;
    }

    // Anonymous / utility-styled elements with no shared semantic class unify
    // ONLY on exact lowered structural signature (`sigOf`), repeated >= 3
    // times, and substantial (non-trivial multi-widget / multi-child subtree,
    // never a 1-line leaf or ParentDataWidget root).
    bool isSubstantialAnonymous(Ref r) {
      if (_hasParentDataRoot(r.body)) return false;
      final uiCount = _uiWidgetCount(r.body);
      if (uiCount >= 4) return true;
      return uiCount >= 3 && (_refNode[r]?.elementKids.length ?? 0) >= 2;
    }

    final shapes = <String, Set<Node>>{};
    for (final r in _refs) {
      if ((r.extractable || r.forced) && !named(r)) {
        if (_refNode[r] case final node?) {
          (shapes['~${sigOf[r]!}'] ??= Set.identity()).add(node);
        }
      }
    }
    final alone = <Ref>[];
    final bucket = <String, String>{};
    final isNamedBucket = <String, bool>{};
    for (final r in _refs) {
      if (!r.extractable && !r.forced) continue;
      if (_refNode[r] == null) continue;
      var id = _groupIdentity(r);
      final isNamed = named(r);
      if (!isNamed) {
        final shape = '~${sigOf[r]!}';
        final count = shapes[shape]?.length ?? 0;
        final uiCount = _uiWidgetCount(r.body);
        if (count < 3 || !isSubstantialAnonymous(r) || (count - 1) * uiCount < 6) {
          if (r.forced) alone.add(r);
          continue;
        }
        id = shape;
      }
      final k = '$id\n${sigOf[r]}';
      groups.putIfAbsent(k, () => []).add(r);
      bucket[k] = id!;
      isNamedBucket[k] = isNamed;
    }
    // Track every Ref strictly inside a multi-instance group so tone-hoisting
    // never replaces raw style AST leaves inside an enclosing repeated widget
    // (which would prevent outer `touches` from reaching those leaves).
    final insideMultiGroup = Set<Ref>.identity();
    void markMultiDescendants(X x, {required bool root}) {
      if (x is Ref) {
        if (!root && !insideMultiGroup.add(x)) return;
        markMultiDescendants(x.body, root: false);
        return;
      }
      if (x is Sel) {
        markMultiDescendants(x.on, root: false);
        markMultiDescendants(x.off, root: false);
        return;
      }
      for (final k in _kids(x)) {
        markMultiDescendants(k, root: false);
      }
    }

    for (final g in groups.values) {
      if (g.length >= 2) {
        for (final r in g) {
          markMultiDescendants(r, root: true);
        }
      }
    }
    // When a shape group exceeds our parameter budget (`> 5` distinct non-Key
    // varying leaves) or mixes many distinct TextStyle/Color variants, split by
    // look (`Color|TextStyle`) so cohesive visual subgroups still extract cleanly
    // with `<= 5` params instead of aborting on parameter bloat.
    {
      final splitGroups = <String, List<Ref>>{};
      final splitBucket = <String, String>{};
      final splitNamed = <String, bool>{};
      for (final MapEntry(key: k, value: g) in groups.entries) {
        if (g.length >= 2) {
          final first = leavesOf[g.first]!;
          var styleDiffs = 0;
          final varyingSeries = <String>{};
          for (var i = 0; i < first.length; i++) {
            final varies = g.any((r) => leavesOf[r]!.length <= i || leavesOf[r]![i].key != first[i].key);
            if (!varies) continue;
            if (first[i].type == 'TextStyle') styleDiffs++;
            final isGuardKey = options.keys && first[i].role == 'id' && first[i].owner == null;
            if (!isGuardKey && first[i].owner == null) {
              varyingSeries.add('${first[i].type}::${[for (final r in g) leavesOf[r]![i].key].join('|||')}');
            }
          }
          final forwardedEst = (options.states && _usesStates && !options.keys && !options.referenceOnly)
              ? _estimatedForwardedStateParams(g.first.body, const {})
              : 0;
          final uiCount = _uiWidgetCount(g.first.body);
          final distinctOwners = {
            for (var i = 0; i < first.length; i++)
              if (first[i].owner != null && g.any((r) => leavesOf[r]!.length <= i || leavesOf[r]![i].key != first[i].key))
                '${first[i].type}::${[for (final r in g) leavesOf[r]![i].key].join('|||')}',
          };
          final styleTypes = const {'Color', 'TextStyle', 'EdgeInsets', 'Decoration', 'BoxDecoration'};
          final styleSeries = <String>{};
          final styleColIndices = <int>[];
          for (var i = 0; i < first.length; i++) {
            final varies = g.any((r) => leavesOf[r]!.length <= i || leavesOf[r]![i].key != first[i].key);
            if (!varies) continue;
            final isGuardKey = options.keys && first[i].role == 'id' && first[i].owner == null;
            if (!isGuardKey && first[i].owner == null && styleTypes.contains(first[i].type)) {
              final sk = '${first[i].type}::${[for (final r in g) leavesOf[r]![i].key].join('|||')}';
              if (styleSeries.add(sk)) styleColIndices.add(i);
            }
          }
          var effectiveVarying = varyingSeries.length;
          if (!g.any(insideMultiGroup.contains) &&
              g.length >= 4 &&
              (styleColIndices.length >= 3 ||
                  (styleColIndices.length >= 2 && varyingSeries.length + forwardedEst > _maxExtractedParams))) {
            final tones = <String>{
              for (final r in g) [for (final i in styleColIndices) _exprKey(leavesOf[r]![i].x)].join('|||'),
            };
            if (tones.length >= 2 &&
                tones.length * 2 <= g.length &&
                g.every((r) => styleColIndices.every((i) => _isHoistableConst(leavesOf[r]![i].x)))) {
              effectiveVarying = varyingSeries.length - styleColIndices.length + 1;
            }
          }
          final canBundleData =
              effectiveVarying >= 2 &&
              effectiveVarying <= 12 &&
              1 + distinctOwners.length + forwardedEst <= _maxExtractedParams &&
              uiCount >= 5 &&
              (g.length - 1) * uiCount >= 12 + effectiveVarying &&
              (isNamedBucket[k]! || g.length >= 3);
          if (!canBundleData && (styleDiffs > 3 || effectiveVarying + forwardedEst > _maxExtractedParams)) {
            final byLook = <String, List<Ref>>{};
            for (final r in g) {
              final lk = [
                for (final l in leavesOf[r]!)
                  if (l.type == 'Color' || l.type == 'TextStyle') l.key,
              ].join('|');
              byLook.putIfAbsent(lk, () => []).add(r);
            }
            if (byLook.length > 1) {
              for (final MapEntry(key: lk, value: sub) in byLook.entries) {
                if (sub.length < 2) {
                  if (sub.single.forced) alone.add(sub.single);
                  continue;
                }
                final sk = '$k\n$lk';
                splitGroups[sk] = sub;
                splitBucket[sk] = bucket[k]!;
                splitNamed[sk] = isNamedBucket[k]!;
              }
              continue;
            }
          }
        }
        splitGroups[k] = g;
        splitBucket[k] = bucket[k]!;
        splitNamed[k] = isNamedBucket[k]!;
      }
      groups
        ..clear()
        ..addAll(splitGroups);
      bucket
        ..clear()
        ..addAll(splitBucket);
      isNamedBucket
        ..clear()
        ..addAll(splitNamed);
    }
    final taken = _libraryReservedNames();
    // A name's classes are named in the order of their shapes, never of
    // their elements, the first plainly and the others apart
    // (`_StepsSeparator`): an element an edit takes out of a class leaves
    // that class, and every other, its name.
    final byId = <String, List<(String, List<Ref>)>>{};
    for (final MapEntry(key: k, value: g) in groups.entries) {
      (byId[bucket[k]!] ??= []).add((k, g));
    }
    final flatTasks = <(int, int, List<Ref>, List<Ref>?, bool)>[];
    final depthMemo = Expando<int>();
    int refDepth(X x) {
      if (depthMemo[x] case final d?) return d;
      var maxChild = 0;
      for (final k in _kids(x)) {
        final d = refDepth(k);
        if (d > maxChild) maxChild = d;
      }
      return depthMemo[x] = (x is Ref ? 1 : 0) + maxChild;
    }

    var seq = 0;
    for (final gs in byId.values) {
      final family = <String, List<Ref>>{};
      final kin = <String, List<List<Ref>>>{};
      for (final (k, g) in gs) {
        (family[skeleton(k)] ??= []).addAll(g);
        (kin[skeleton(k)] ??= []).add(g);
      }
      // A shape that stands among siblings of a kin shape before it (an
      // instance an edit made other than its siblings) comes after every
      // shape of its kin.
      final keyOf = Map<List<Ref>, String>.identity();
      for (final (k, g) in gs) {
        keyOf[g] = k;
      }
      bool odd((String, List<Ref>) e) {
        final parents = {for (final r in e.$2) _refNode[r]?.parent};
        return kin[skeleton(e.$1)]!.any(
          (o) =>
              !identical(o, e.$2) &&
              _naturalOrder(keyOf[o]!, e.$1) < 0 &&
              o.any((r) => parents.contains(_refNode[r]?.parent)),
        );
      }

      gs.sort((a, b) {
        final c = skeleton(a.$1).compareTo(skeleton(b.$1));
        if (c != 0) return c;
        final o = (odd(a) ? 1 : 0).compareTo(odd(b) ? 1 : 0);
        return o != 0 ? o : _naturalOrder(a.$1, b.$1);
      });
      for (final (k, g) in gs) {
        flatTasks.add((refDepth(g.first.body), seq++, g, family[skeleton(k)], isNamedBucket[k]!));
      }
    }
    // Strict bottom-up extraction by Ref nesting depth guarantees inner
    // widgets are always extracted before any enclosing outer widget while
    // preserving deterministic intra-class tie-breaking.
    flatTasks.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    for (final (_, _, g, fam, isNamed) in flatTasks) {
      _share(
        g,
        leavesOf,
        namesOf,
        taken,
        instances: true,
        family: fam,
        isNamedGroup: isNamed,
        allowToneHoist: !g.any(insideMultiGroup.contains),
      );
    }
    lap('shapes and share');
    // Never let a single-use `alone` widget hijack a subtree inside an already
    // extracted parameterized `_Def` (which would swallow its `subst`/`owners`).
    final protectedRefs = Set<Ref>.identity();
    void markProtected(X x) {
      if (x is Ref) {
        if (!protectedRefs.add(x)) return;
        if (x.call != null) {
          markProtected(x.call!);
          return;
        }
        markProtected(x.body);
        return;
      }
      for (final k in _kids(x)) {
        markProtected(k);
      }
    }

    for (final d in _defs) {
      if (d.params.isNotEmpty || d.owners.isNotEmpty) {
        markProtected(d.body);
      }
    }
    for (final r in alone) {
      if (protectedRefs.contains(r)) continue;
      if (options.sourceShapeOnly && (r.paintBoundary || _widgets(r.body) < 6 || !_hasSourceName(_refNode[r]))) continue;
      _share([r], leavesOf, namesOf, taken);
    }
    lap('alone');
    _ownerBuilders();
    _retainUsedWidgets();
    if (!options.keys && !options.referenceOnly && _defs.isNotEmpty) {
      _optimizeSelDefParams();
    }
    if (_defs.isNotEmpty) {
      // Post-extraction whole-tree safety net: verify every extracted widget
      // expands identically to its pre-extraction subtree after all `alone`
      // and `_ownerBuilders` edits; roll back any violating `_Def` to a fixpoint.
      final toneMap = {for (final (nm, rec) in _toneDecls) nm: rec};
      while (true) {
        final defMap = {for (final d in _defs) d.name: d};
        final afterMemo = Map<X, String>.identity();
        final badNames = <String>{};
        for (final r in _refs) {
          final call = r.call;
          if (call == null || !defMap.containsKey(call.name)) continue;
          if (_wholeTreeKey(call, defs: defMap, toneDecls: toneMap, memo: afterMemo) != preDigest[r]) {
            badNames.add(call.name);
          }
        }
        if (badNames.isEmpty) break;
        if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
          stderr.writeln('POST-EXTRACT ROLLBACK ${page.id}: $badNames');
        }
        for (final r in _refs) {
          if (r.call != null && badNames.contains(r.call!.name)) r.call = null;
        }
        _defs.removeWhere((d) => badNames.contains(d.name));
        _ownerBuilders();
        _retainUsedWidgets();
      }
    }
    // Which widgets the elements of each CSS class are (an element's own
    // body, a widget inside it, left out).
    void classes(X x, Set<String> inside) {
      if (x is Ref && x.id.isNotEmpty && !inside.contains(x.id)) {
        final n = _refNode[x], call = x.call;
        final cls = n?.attrs['class']?.trim() ?? '';
        if (n != null && call != null && cls.isNotEmpty) (widgetsOfClass['${n.tag}.$cls'] ??= {}).add(call.name);
        inside = {...inside, x.id};
      }
      for (final k in _kids(x)) {
        classes(k, inside);
      }
    }

    classes(_tree!, const {});
  }

  /// Sharing a parent keeps one build body. A widget extracted inside a
  /// different instance may consequently have no call from the screen.
  void _retainUsedWidgets() {
    final byName = {for (final d in _defs) d.name: d};
    final used = <_Def>{};
    void visit(X x) {
      if (x is Ref) {
        visit(x.call ?? x.body);
        return;
      }
      final d = x is Call ? byName[x.name] : null;
      if (d != null && used.add(d)) visit(d.body);
      for (final child in _kids(x)) {
        visit(child);
      }
    }

    visit(_tree!);
    _defs.removeWhere((d) => !used.contains(d));
  }

  /// The widgets the elements of each CSS class (tag and class attribute)
  /// are, for `--stats`: one each where the class is the unit of reuse.
  final Map<String, Set<String>> widgetsOfClass = {};

  /// The state attributes a widget of a class takes as a parameter where
  /// its elements differ in one, and the parameter each is.
  static const _stateAttrs = {
    'aria-selected': 'selected',
    'aria-pressed': 'pressed',
    'aria-expanded': 'expanded',
    'aria-current': 'current',
    'aria-checked': 'checked',
    'aria-disabled': 'disabled',
    'checked': 'checked',
    'disabled': 'disabled',
    'selected': 'selected',
    'open': 'open',
    'data-state': 'state',
  };

  /// The state of an ARIA role (WAI-ARIA 1.2) whose elements of one class
  /// differ in it alone, for where the page keeps no attribute that says
  /// how: a tab is selected, a switch checked, a tree item expanded. (Two
  /// buttons or links of a class may differ in what they hold.)
  static const _roleStates = {
    'tab': 'selected',
    'option': 'selected',
    'checkbox': 'checked',
    'radio': 'checked',
    'switch': 'checked',
    'menuitemcheckbox': 'checked',
    'menuitemradio': 'checked',
    'treeitem': 'expanded',
  };

  static bool _hasRefCycle(X root, Set<Ref> visiting, Set<Ref> visited) {
    if (root is Ref) {
      if (visiting.contains(root)) return true;
      if (!visited.add(root)) return false;
      visiting.add(root);
      final cyclic = _hasRefCycle(root.body, visiting, visited);
      visiting.remove(root);
      return cyclic;
    }
    if (root is Sel) {
      return _hasRefCycle(root.on, visiting, visited) || _hasRefCycle(root.off, visiting, visited);
    }
    for (final k in _kids(root)) {
      if (_hasRefCycle(k, visiting, visited)) return true;
    }
    return false;
  }

  static Set<Ref> _descendantsOfRef(Ref start, Map<Ref, Set<Ref>> cache) {
    if (cache[start] case final hit?) return hit;
    final out = Set<Ref>.identity();
    final seen = Set<X>.identity();
    void walk(X x) {
      if (!seen.add(x)) return;
      if (x is Ref) {
        if (!identical(x, start)) out.add(x);
        walk(x.body);
        return;
      }
      if (x is Sel) {
        walk(x.on);
        walk(x.off);
        return;
      }
      for (final k in _kids(x)) {
        walk(k);
      }
    }

    walk(start.body);
    return cache[start] = out;
  }

  static bool _groupsNest(List<Ref> a, List<Ref> b, Map<Ref, Set<Ref>> descCache) => a.any(
    (ra) => b.any(
      (rb) =>
          identical(ra, rb) ||
          _descendantsOfRef(ra, descCache).contains(rb) ||
          _descendantsOfRef(rb, descCache).contains(ra),
    ),
  );

  /// The uses of one CSS class (one tag and class attribute) that come in
  /// two shapes, as a tab that is selected and tabs that are not: each made
  /// the one shape, `(selected ? this : that)` where the two differ, the
  /// flag a parameter ([Sel]). They are one widget after ([_share]). Where
  /// the two differ in most of what they hold, they stay two.
  void _uniteByAttribute() {
    // An element the bands fork is more than one widget where it stands
    // (its body may be a widget of its own too, inside it): left as it is.
    final widgetsOf = <String, Set<Ref>>{};
    void find(X x, Set<String> inside) {
      if (x is Ref && x.id.isNotEmpty && !inside.contains(x.id)) {
        (widgetsOf[x.id] ??= Set.identity()).add(x);
        inside = {...inside, x.id};
      }
      for (final k in _kids(x)) {
        find(k, inside);
      }
    }

    find(_tree!, const {});
    final byClass = <String, List<Ref>>{};
    for (final r in _refs) {
      final n = _refNode[r];
      final cls = n?.attrs['class']?.trim();
      if (n == null || cls == null || cls.isEmpty || (!r.extractable && !r.forced)) continue;
      if (widgetsOf[r.id]?.length != 1 || !widgetsOf[r.id]!.contains(r)) continue;
      final list = byClass.putIfAbsent('${n.tag} $cls', () => []);
      if (!list.any((x) => identical(x, r))) list.add(r);
    }
    final sizes = Expando<int>();
    for (final rs in byClass.values) {
      if (rs.length < 2) continue;
      final descCache = Map<Ref, Set<Ref>>.identity();
      final shapes = <String, List<Ref>>{};
      for (final r in rs) {
        shapes.putIfAbsent(_shapeOf(r.body, '', {}), () => []).add(r);
      }
      if (shapes.length != 2) continue;
      final [a, b] = shapes.values.toList();
      if (_groupsNest(a, b, descCache)) continue;
      if (!_samePopoverModeShape(a.first.body, b.first.body)) continue;
      if (_expanded(a.first.body, sizes) + _expanded(b.first.body, sizes) > 20000) continue;
      final (attr, aOn) = _stateBetween(a, b) ?? (null, false);
      if (attr == null) continue;
      final on = aOn ? a : b, off = aOn ? b : a;
      // The two shapes side by side, once, to tell whether they are worth
      // one widget: what differs no more than half of them.
      final trial = Map<Ref, X>.identity(), memo = <(X, String), String>{};
      var cost = 0;
      final whole = _unite(on.first.body, off.first.body, true, attr, '', trial, memo, (n) => cost += n, sizes, {});
      if (whole is Sel || cost * 2 > _expanded(on.first.body, sizes) + _expanded(off.first.body, sizes)) continue;
      final onBodies = Map<Ref, X>.identity();
      for (final r in on) {
        onBodies[r] = _unite(r.body, off.first.body, true, attr, '', onBodies, memo, (_) {}, sizes, {});
      }
      final offBodies = Map<Ref, X>.identity();
      for (final r in off) {
        offBodies[r] = _unite(r.body, on.first.body, false, attr, '', offBodies, memo, (_) {}, sizes, {});
      }
      if (onBodies.keys.any(offBodies.containsKey)) continue;
      final bodies = Map<Ref, X>.identity()
        ..addAll(onBodies)
        ..addAll(offBodies);
      final prev = <Ref, X>{for (final r in bodies.keys) r: r.body};
      for (final MapEntry(key: r, value: body) in bodies.entries) {
        r.body = body;
      }
      final visited = Set<Ref>.identity();
      final visiting = Set<Ref>.identity();
      final cyclic = [...on, ...off].any((r) => _hasRefCycle(r, visiting, visited));
      if (cyclic) {
        for (final MapEntry(key: r, value: body) in prev.entries) {
          r.body = body;
        }
      }
    }
    _ownerOrder.clear();
  }

  /// Unifies compatible structural shapes of the same JSX component
  /// (`Node.component.name`) or `.map()` repeat siblings (`_repeatOf`) into a
  /// shared widget parameterized by its distinguishing boolean JSX prop (or a
  /// clean variant boolean when both shapes share `>= 50%` of structure).
  void _uniteByComponent() {
    final widgetsOf = <String, Set<Ref>>{};
    void find(X x, Set<String> inside) {
      if (x is Ref && x.id.isNotEmpty && !inside.contains(x.id)) {
        (widgetsOf[x.id] ??= Set.identity()).add(x);
        inside = {...inside, x.id};
      }
      for (final k in _kids(x)) {
        find(k, inside);
      }
    }

    find(_tree!, const {});
    final byComp = <String, List<Ref>>{};
    for (final r in _refs) {
      final n = _refNode[r];
      if (n == null || (!r.extractable && !r.forced)) continue;
      if (widgetsOf[r.id]?.length != 1 || !widgetsOf[r.id]!.contains(r)) continue;
      String? key;
      final comp = n.component?.name?.trim();
      if (comp != null && comp.isNotEmpty) {
        key = '${n.tag}|comp:$comp';
      } else if (_repeatOf(n) case final rep?) {
        key = '${n.tag}|rep:${n.parent!.id}:$rep';
      }
      if (key == null) continue;
      final list = byComp.putIfAbsent(key, () => []);
      if (!list.any((x) => identical(x, r))) list.add(r);
    }

    Set<String> selAttrsOf(X root) {
      final out = <String>{};
      void walk(X x) {
        if (x is Sel) {
          out.add(x.attr);
          walk(x.on);
          walk(x.off);
          return;
        }
        for (final k in _kids(x)) {
          walk(k);
        }
      }

      walk(root);
      return out;
    }

    bool hasListSel(X root, Set<X> seen) {
      if (!seen.add(root)) return false;
      if (root is Ref) return hasListSel(root.body, seen);
      if (root is Sel) {
        if (root.on is ListX || root.off is ListX) return true;
        return hasListSel(root.on, seen) || hasListSel(root.off, seen);
      }
      for (final k in _kids(root)) {
        if (hasListSel(k, seen)) return true;
      }
      return false;
    }

    bool mergeWithinBudget(List<Ref> merged, Map<Ref, X> bodies) {
      final prev = <Ref, X>{for (final r in bodies.keys) r: r.body};
      for (final MapEntry(key: r, value: body) in bodies.entries) {
        r.body = body;
      }
      final leavesByRef = Map<Ref, List<_Leaf>>.identity();
      String? firstSig;
      var uiCount = 0;
      var forwardedEst = 0;
      try {
        final visited = Set<Ref>.identity();
        final visiting = Set<Ref>.identity();
        for (final r in merged) {
          if (_hasRefCycle(r, visiting, visited)) return false;
        }
        final selSeen = Set<X>.identity();
        for (final r in merged) {
          if (hasListSel(r, selSeen)) return false;
        }
        for (final r in merged) {
          final sig = StringBuffer();
          final leaves = <_Leaf>[];
          _slots = {};
          _walk(r.body, sig, leaves, '');
          _slots = null;
          final s = sig.toString();
          if (firstSig == null) {
            firstSig = s;
          } else if (s != firstSig) {
            return false;
          }
          leavesByRef[r] = leaves;
        }
        uiCount = _uiWidgetCount(merged.first.body);
        if (options.states && _usesStates && !options.keys && !options.referenceOnly) {
          forwardedEst = _estimatedForwardedStateParams(merged.first.body, const {});
        }
      } finally {
        for (final MapEntry(key: r, value: body) in prev.entries) {
          r.body = body;
        }
      }
      final first = leavesByRef[merged.first]!;
      if (merged.any((r) => leavesByRef[r]!.length != first.length)) return false;
      final contentSeries = <String>{};
      final ownerSeries = <String>{};
      const styleTypes = {'Color', 'TextStyle', 'EdgeInsets', 'Decoration', 'BoxDecoration'};
      final styleSeries = <String>{};
      final styleIndices = <int>[];
      for (var i = 0; i < first.length; i++) {
        final varies = merged.any((r) => leavesByRef[r]!.length <= i || leavesByRef[r]![i].key != first[i].key);
        if (!varies) continue;
        final sk = '${first[i].type}::${[for (final r in merged) leavesByRef[r]![i].key].join('|||')}';
        if (first[i].owner != null) {
          ownerSeries.add(sk);
          continue;
        }
        if (options.keys && first[i].role == 'id') continue;
        contentSeries.add(sk);
        if (styleTypes.contains(first[i].type) && styleSeries.add(sk)) styleIndices.add(i);
      }
      var effective = contentSeries.length;
      if (merged.length >= 4 &&
          (styleIndices.length >= 3 ||
              (styleIndices.length >= 2 && contentSeries.length + forwardedEst > _maxExtractedParams))) {
        final tones = <String>{
          for (final r in merged) [for (final i in styleIndices) _exprKey(leavesByRef[r]![i].x)].join('|||'),
        };
        if (tones.length >= 2 &&
            tones.length * 2 <= merged.length &&
            merged.every((r) => styleIndices.every((i) => _isHoistableConst(leavesByRef[r]![i].x)))) {
          effective = contentSeries.length - styleIndices.length + 1;
        }
      }
      if (effective + forwardedEst <= _maxExtractedParams) return true;
      return effective <= 12 &&
          1 + ownerSeries.length + forwardedEst <= _maxExtractedParams &&
          uiCount >= 5 &&
          (merged.length - 1) * uiCount >= 12 + effective;
    }

    final sizes = Expando<int>();
    for (final rs in byComp.values) {
      if (rs.length < 2) continue;
      final usedFlags = <String>{
        for (final r in rs) ...selAttrsOf(r.body),
      };
      for (var round = 0; round < 3; round++) {
        _ownerOrder.clear();
        final descCache = Map<Ref, Set<Ref>>.identity();
        final shapes = <String, List<Ref>>{};
        for (final r in rs) {
          shapes.putIfAbsent(_shapeOf(r.body, '', {}), () => []).add(r);
        }
        if (shapes.length < 2 || shapes.length > 8) break;
        final shapeList = shapes.values.toList();
        (List<Ref> on, List<Ref> off, String propName, bool explicitProp, double ratio, Map<Ref, X> bodies)? best;
        for (var i = 0; i < shapeList.length; i++) {
          final a = shapeList[i];
          if (selAttrsOf(a.first.body).length >= 2) continue;
          final sizeA = _expanded(a.first.body, sizes);
          for (var j = i + 1; j < shapeList.length; j++) {
            final b = shapeList[j];
            if (selAttrsOf(b.first.body).length >= 2) continue;
            // Never unify an ancestor component instance with a nested instance
            // of the same component (e.g. recursive TreeCard inside TreeCard),
            // which would otherwise introduce a cyclic Ref graph.
            if (_groupsNest(a, b, descCache)) continue;
            if (!_samePopoverModeShape(a.first.body, b.first.body)) continue;
            final sizeB = _expanded(b.first.body, sizes);
            if (sizeA + sizeB > 20000) continue;

            // Prefer an explicit distinguishing boolean JSX prop from `component.props`.
            String? propName;
            var aOn = true;
            var explicitProp = false;
            final propKeys = <String>{
              for (final r in a) ...?_refNode[r]?.component?.props.keys,
              for (final r in b) ...?_refNode[r]?.component?.props.keys,
            };
            for (final pk in propKeys) {
              final va = {for (final r in a) _refNode[r]?.component?.props[pk]};
              final vb = {for (final r in b) _refNode[r]?.component?.props[pk]};
              if (va.length == 1 && vb.length == 1 && va.single is bool && vb.single is bool && va.single != vb.single) {
                final clean = Emitter._words(pk);
                if (clean != null &&
                    clean.isNotEmpty &&
                    !usedFlags.contains(clean) &&
                    _RepeatLoops._isLegalRecordField(clean)) {
                  propName = clean;
                  aOn = va.single as bool;
                  explicitProp = true;
                  break;
                }
              }
            }
            if (propName == null) {
              final candidates = sizeA != sizeB
                  ? const ['detailed', 'alt', 'variant', 'compact']
                  : const ['alt', 'variant', 'detailed', 'compact'];
              for (final c in candidates) {
                if (!usedFlags.contains(c)) {
                  propName = c;
                  aOn = c == 'detailed' ? sizeA > sizeB : a.length <= b.length;
                  break;
                }
              }
            }
            if (propName == null) continue;

            final on = aOn ? a : b, off = aOn ? b : a;
            final trial = Map<Ref, X>.identity(), memo = <(X, String), String>{};
            var cost = 0;
            final whole = _unite(on.first.body, off.first.body, true, propName, '', trial, memo, (n) => cost += n, sizes, {});
            if (whole is Sel || cost * 2 > sizeA + sizeB) continue;
            final onBodies = Map<Ref, X>.identity();
            for (final r in on) {
              onBodies[r] = _unite(r.body, off.first.body, true, propName, '', onBodies, memo, (_) {}, sizes, {});
            }
            final offBodies = Map<Ref, X>.identity();
            for (final r in off) {
              offBodies[r] = _unite(r.body, on.first.body, false, propName, '', offBodies, memo, (_) {}, sizes, {});
            }
            if (onBodies.keys.any(offBodies.containsKey)) continue;
            final candBodies = Map<Ref, X>.identity()
              ..addAll(onBodies)
              ..addAll(offBodies);
            if (!mergeWithinBudget([...on, ...off], candBodies)) continue;
            final ratio = cost / (sizeA + sizeB);
            final better =
                best == null ||
                (explicitProp && !best.$4) ||
                (explicitProp == best.$4 && ratio < best.$5);
            if (better) best = (on, off, propName, explicitProp, ratio, candBodies);
          }
        }
        if (best == null) break;
        final (_, _, propName, _, _, bodies) = best;
        usedFlags.add(propName);
        for (final MapEntry(key: r, value: body) in bodies.entries) {
          r.body = body;
        }
      }
    }
    _ownerOrder.clear();
  }

  /// The state that sets [a]'s elements apart from [b]'s, as a parameter
  /// name, and whether [a]'s are the ones in it: the attribute they differ
  /// in ([_stateAttrs]), else their role's state ([_roleStates]) held by
  /// the fewer. Null where neither says: elements that differ for no state
  /// stay apart.
  (String, bool)? _stateBetween(List<Ref> a, List<Ref> b) {
    bool isOn(String? v) => v != null && v != 'false';
    for (final MapEntry(key: attr, value: name) in _stateAttrs.entries) {
      final va = {for (final r in a) _refNode[r]!.attrs[attr]}, vb = {for (final r in b) _refNode[r]!.attrs[attr]};
      if (va.length != 1 || vb.length != 1 || va.first == vb.first) continue;
      if (attr == 'data-state') {
        final fewer = a.length <= b.length ? va.first : vb.first;
        final word = fewer == null ? null : Emitter._words(fewer);
        if (word != null && word.isNotEmpty) return (word, a.length <= b.length);
        continue;
      }
      if (isOn(va.first) != isOn(vb.first)) return (name, isOn(va.first));
    }
    final state = _roleStates[_refNode[a.first]!.attrs['role']];
    return state == null ? null : (state, a.length <= b.length);
  }

  /// [x]'s shape as [_walk] writes it, its owners of states numbered from
  /// it ([_ownedSig]).
  String _shapeOf(X x, String ctx, Map<(X, String), String> memo) => memo[(x, ctx)] ??= () {
    final slots = _slots, renames = _renames;
    _slots = {};
    _renames = null;
    final b = StringBuffer();
    _walk(x, b, <_Leaf>[], ctx);
    _ownerOrder[(x, ctx)] = _slots!.keys.toList();
    _slots = slots;
    _renames = renames;
    return b.toString();
  }();

  /// The owners of states a shape [_shapeOf] read names, in its order.
  final Map<(X, String), List<String>> _ownerOrder = {};

  /// The expressions [x] holds.
  static Iterable<X> _kids(X x) => switch (x) {
    Ref r => [r.body],
    Call c => [...c.pos, ...c.named.values],
    ListX l => l.items,
    Named nm => [nm.inner],
    Fn f => [f.body],
    Then t => [t.target],
    Pick p => [for (final (_, v) in p.runs) v],
    Cond c => [c.item],
    ForX f => [if (f.data != null) f.data!, f.body],
    RecordX r => [for (final (_, v) in r.fields) v],
    _ => const [],
  };

  /// [s] with the owners of states it names numbered from it.
  String _ownerless(String s) {
    final slots = _slots;
    _slots = {};
    final out = _ownedSig(s, <_Leaf>[]);
    _slots = slots;
    return out;
  }

  /// [own] in the one shape of itself and [other]: the same where they are
  /// alike, `(attr ? on : off)` where they are not, [own] the side [ownOn]
  /// says. The element widgets in both at one place are made so in turn,
  /// their bodies into [bodies]; [spent] is told the size of each side by
  /// side.
  X _unite(
    X own,
    X other,
    bool ownOn,
    String attr,
    String ctx,
    Map<Ref, X> bodies,
    Map<(X, String), String> memo,
    void Function(int) spent,
    Expando<int> sizes,
    Map<String, String> renames,
  ) {
    if (identical(own, other)) return own;
    if (_shapeOf(own, ctx, memo) == _shapeOf(other, ctx, memo)) {
      // Alike, the two name owners of states in one order: the other's by
      // this use's names, for what of the other's is written here.
      final mine = _ownerOrder[(own, ctx)]!, theirs = _ownerOrder[(other, ctx)]!;
      for (var i = 0; i < mine.length; i++) {
        if (theirs[i] != mine[i]) renames.putIfAbsent(theirs[i], () => mine[i]);
      }
      return own;
    }
    X apart() {
      spent(_expanded(own, sizes) + _expanded(other, sizes));
      return Sel(attr, Lit('$ownOn'), ownOn ? own : other, ownOn ? other : own, renames: renames, otherOn: !ownOn);
    }

    X go(X x, X y, String ctx) => _unite(x, y, ownOn, attr, ctx, bodies, memo, spent, sizes, renames);
    switch ((own, other)) {
      case (Ref a, Ref b) when a.id.isNotEmpty && b.id.isNotEmpty:
        bodies[a] = go(a.body, b.body, '');
        return a;
      case (Named a, Named b) when a.name == b.name:
        return Named(a.name, go(a.inner, b.inner, ctx));
      case (Sel _, _) || (_, Sel _):
        return apart();
      case (Call a, Call b)
          when a.name == b.name &&
              a.name != paletteColorCall &&
              a.pos.length == b.pos.length &&
              a.ctorConst == b.ctorConst:
        final named = <String, X>{};
        // In one order whichever side is this use's, so the uses are one shape.
        final (first, second) = ownOn ? (a, b) : (b, a);
        for (final k in {...first.named.keys, ...second.named.keys}) {
          final d = argDefaults[a.name]?[k];
          final x = a.named[k] ?? (d == null ? null : Lit(d)), y = b.named[k] ?? (d == null ? null : Lit(d));
          if (x == null || y == null) return apart();
          named[k] = go(x, y, '${a.name}.$k');
        }
        return Call(
          a.name,
          pos: [for (var i = 0; i < a.pos.length; i++) go(a.pos[i], b.pos[i], a.name)],
          named: named,
          ctorConst: a.ctorConst,
        )..why = a.why ?? b.why;
      case (MapX a, MapX b) when a.keys.map(_ownerless).join('|') == b.keys.map(_ownerless).join('|'):
        return MapX(a.keys, [for (var i = 0; i < a.items.length; i++) go(a.items[i], b.items[i], ctx)]);
      case (MapX _, _) || (_, MapX _):
        return apart();
      case (ListX a, ListX b) when a.items.length == b.items.length:
        final merged = [for (var i = 0; i < a.items.length; i++) go(a.items[i], b.items[i], ctx)];
        if (merged.any((m) => m is Sel && (m.on is Cond || m.off is Cond))) return apart();
        return ListX(merged);
      case (Fn a, Fn b) when a.params == b.params:
        return Fn(a.params, go(a.body, b.body, ctx));
      case (Then a, Then b) when _ownerless(a.suffix) == _ownerless(b.suffix):
        return Then(go(a.target, b.target, ctx), a.suffix);
      case (Cond a, Cond b) when _ownerless(a.test) == _ownerless(b.test):
        return a.withItem(go(a.item, b.item, ctx));
      case (Pick a, Pick b) when a.runs.map((r) => r.$1).join(',') == b.runs.map((r) => r.$1).join(','):
        return Pick([
          for (var i = 0; i < a.runs.length; i++) (a.runs[i].$1, go(a.runs[i].$2, b.runs[i].$2, ctx)),
        ], tokens);
      default:
        // A wrapper one has and the other not: round the other too, at a
        // value that does nothing (a hover background only the tabs that
        // are not selected have).
        for (final (x, y) in [(own, other), (other, own)]) {
          if (x is! Call || (y is Call && y.name == x.name) || _isParentDataWidget(y)) continue;
          final n = _neutralWrappers[x.name] ?? _neutralPaint[x.name];
          if (n == null || x.pos.isNotEmpty || x.named.keys.any((k) => k != n.$1 && k != 'child')) continue;
          final neutral = n.$2.endsWith('()') ? Call(n.$2.substring(0, n.$2.length - 2)) : Lit(n.$2);
          final wrapped = Call(x.name, named: {n.$1: neutral, 'child': y}, ctorConst: x.ctorConst)..why = x.why;
          return identical(x, own) ? go(own, wrapped, ctx) : go(wrapped, other, ctx);
        }
        return apart();
    }
  }

  /// HTML tags carrying semantic provenance (not anonymous `div`/`span`/`body` wrappers).
  static const _sourceNamedTags = {
    'header', 'nav', 'main', 'footer', 'section', 'article', 'aside', 'form', 'dialog',
    'figure', 'figcaption', 'fieldset', 'details', 'summary', 'table', 'thead', 'tbody',
    'tfoot', 'tr', 'th', 'td', 'ul', 'ol', 'li', 'button', 'a', 'label', 'blockquote',
    'pre', 'code', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
  };

  /// Whether [n] has genuine source provenance (used for single-use `alone`
  /// forced landmarks under `sourceShapeOnly`).
  bool _hasSourceName(Node? n) =>
      n != null &&
      (_nameOf(n) != null ||
          _sourceNamedTags.contains(n.tag) ||
          (n.tag == 'div' && n.parent?.tag == 'dl' && _nameOf(n.parent!) != null));

  /// [g]'s uses as one widget: what differs between them its parameters.
  ///
  /// Enforces exact structural equivalence (matching inner extracted widget
  /// calls, parameter reachability, Expansion Oracle verification), bounded
  /// parameter counts (`<= _maxExtractedParams`), and non-trivial thresholds
  /// for anonymous structural groups (`>= 3` uses, `_uiWidgetCount >= 3`).
  void _share(
    List<Ref> g,
    Map<Ref, List<_Leaf>> leavesOf,
    Map<Ref, List<(X, String)>> namesOf,
    Set<String> taken, {
    bool instances = false,
    List<Ref>? family,
    bool isNamedGroup = true,
    bool allowToneHoist = false,
  }) {
    if (_hasParentDataRoot(g.first.body)) return;
    // What names it, read from [family] where given: the instances of its
    // shape with the numbers left out, whichever of them an edit takes out.
    final named = family ?? g;
    final first = leavesOf[g.first]!;
    if (g.length > 1) {
      // Every member must invoke the exact same inner extracted widgets in order.
      final baseCalls = _innerRefCalls(g.first.body);
      for (final r in g.skip(1)) {
        final otherCalls = _innerRefCalls(r.body);
        if (otherCalls.length != baseCalls.length) return;
        for (var c = 0; c < baseCalls.length; c++) {
          if (otherCalls[c] != baseCalls[c]) return;
        }
      }
    }
    // Parameterize ONLY leaves that actually differ across `g` (never dead
    // constant String/SVG params).
    final differ = [
      for (var i = 0; i < first.length; i++)
        if (g.any((r) => leavesOf[r]!.length <= i || leavesOf[r]![i].key != first[i].key)) i,
    ];
    String seriesOf(int i) =>
        '${first[i].type}::${[for (final r in g) leavesOf[r]![i].key].join('|||')}';

    // Cap extracted widget parameters at `_maxExtractedParams` (excluding
    // synthetic `--keys` guard `Key` ids when `options.keys == true` and
    // temporary internal `StateOwner` IDs that `_lowerLocalStatefulWidgets`
    // eliminates into local `State` fields immediately after extraction, while
    // budgeting for forwarded ambient/scoped state params like `hovered`).
    final distinctContentSeries = {
      for (final i in differ)
        if (first[i].owner == null && !(options.keys && first[i].role == 'id')) seriesOf(i),
    };
    final distinctOwnerSeries = {
      for (final i in differ)
        if (first[i].owner != null) seriesOf(i),
    };
    final distinctNonKeySeries = {
      for (final i in differ)
        if (!(options.keys && first[i].role == 'id' && first[i].owner == null)) seriesOf(i),
    };
    final forwardedStateParams = (options.states && _usesStates && !options.keys && !options.referenceOnly)
        ? _estimatedForwardedStateParams(g.first.body, {for (final d in _defs) d.name: d})
        : 0;
    final uiCount = _uiWidgetCount(g.first.body);

    // Detect correlated visual style palettes (Color/TextStyle/EdgeInsets/Decoration)
    // that repeat across >= 4 instances with <= half as many unique tones.
    const styleLeafTypes = {'Color', 'TextStyle', 'EdgeInsets', 'Decoration', 'BoxDecoration'};
    final styleSeriesSet = <String>{};
    final styleRepIndices = <int>[];
    for (final i in differ) {
      if (first[i].owner != null || (options.keys && first[i].role == 'id')) continue;
      if (!styleLeafTypes.contains(first[i].type)) continue;
      if (styleSeriesSet.add(seriesOf(i))) styleRepIndices.add(i);
    }
    var canHoistTones = false;
    if (allowToneHoist &&
        g.length >= 4 &&
        (styleRepIndices.length >= 3 ||
            (styleRepIndices.length >= 2 && distinctContentSeries.length + forwardedStateParams > _maxExtractedParams))) {
      final toneKeys = <String>{
        for (final r in g) [for (final i in styleRepIndices) _exprKey(leavesOf[r]![i].x)].join('|||'),
      };
      if (toneKeys.length >= 2 &&
          toneKeys.length * 2 <= g.length &&
          g.every((r) => styleRepIndices.every((i) => _isHoistableConst(leavesOf[r]![i].x)))) {
        canHoistTones = true;
      }
    }
    final effectiveContentCount = canHoistTones
        ? distinctContentSeries.length - styleRepIndices.length + 1
        : distinctContentSeries.length;

    final bundleContent =
        g.length > 1 &&
        effectiveContentCount + forwardedStateParams > _maxExtractedParams &&
        effectiveContentCount >= 2 &&
        effectiveContentCount <= 12 &&
        1 + distinctOwnerSeries.length + forwardedStateParams <= _maxExtractedParams &&
        uiCount >= 5 &&
        (g.length - 1) * uiCount >= 12 + effectiveContentCount &&
        (isNamedGroup || g.length >= 3);
    if (!bundleContent &&
        (effectiveContentCount + forwardedStateParams > _maxExtractedParams ||
            (!canHoistTones && distinctNonKeySeries.length + forwardedStateParams > _maxExtractedParams + 3))) {
      return;
    }

    // Anonymous structural repeats require >= 3 uses, non-trivial multi-part
    // structure, and a genuine net reduction after accounting for call-site args.
    if (g.length > 1 && !isNamedGroup) {
      final uiCount = _uiWidgetCount(g.first.body);
      final substantial = uiCount >= 4 || (uiCount >= 3 && (_refNode[g.first]?.elementKids.length ?? 0) >= 2);
      if (g.length < 3 || !substantial || (g.length - 1) * uiCount < 6 + distinctContentSeries.length) {
        return;
      }
    }

    if (differ.isNotEmpty) {
      final reachableSeries = <String>{
        for (final i in differ)
          if (first[i].owner != null || touches(g.first.body, {first[i].x: const Param('_')})) seriesOf(i),
      };
      for (final i in differ) {
        if (!reachableSeries.contains(seriesOf(i))) return;
      }
    }
    final names = <int, String>{};
    final used = <String>{..._lexicalBinders(g.first.body)};
    // Leaves that are alike in every use are one parameter.
    final bySeries = <String, String>{};
    final roles = <String, Set<String>>{};
    for (final i in differ) {
      roles.putIfAbsent(first[i].role, () => {}).add(seriesOf(i));
    }
    final pendingReserve = <String>[];
    final namingUses = g;
    for (final i in differ) {
      final series = seriesOf(i);
      if (bySeries[series] case final p?) {
        names[i] = p;
        continue;
      }
      final role = first[i].role;
      String? p;
      // A role more than one takes: each named for where it is
      // (`priceText`, `badgeColor`), alphabetic suffix as clean fallback.
      if (roles[role]!.length > 1 ||
          _reservedParams.contains(role) ||
          tokens.isTaken(role) ||
          used.contains(role)) {
        for (final c in _paramNames([for (final r in namingUses) leavesOf[r]![i]], role)) {
          if (c.length <= 28 &&
              !used.contains(c) &&
              !_reservedParams.contains(c) &&
              !tokens.isTaken(c) &&
              !RegExp(r'\d+$').hasMatch(c)) {
            p = c;
            break;
          }
        }
      }
      var name = p ?? role;
      if (used.contains(name) ||
          _reservedParams.contains(name) ||
          tokens.isTaken(name) ||
          RegExp(r'\d+$').hasMatch(name)) {
        final baseParam = name.replaceFirst(RegExp(r'\d+$'), '');
        if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(baseParam)) {
          for (var s = 1; s <= 52; s++) {
            final cand = '$baseParam${_alphaSuffix(s)}';
            if (!used.contains(cand) && !_reservedParams.contains(cand) && !tokens.isTaken(cand)) {
              name = cand;
              break;
            }
          }
        }
      }
      if (used.contains(name) ||
          _reservedParams.contains(name) ||
          tokens.isTaken(name) ||
          RegExp(r'\d+$').hasMatch(name) ||
          !RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(name)) {
        return;
      }
      used.add(name);
      pendingReserve.add(name);
      names[i] = name;
      bySeries[series] = name;
    }
    final base = _baseName(namingUses).replaceFirst(RegExp(r'\d+$'), '');
    if (base.length < 2 || !RegExp(r'^_[A-Z]').hasMatch(base)) return;
    var name = base;
    // A name a class of the page has taken: this one is named for what it
    // holds as well (`_SeatRow`), alphabetic suffix as clean fallback.
    if (taken.contains(base)) {
      final held = _holds(namingUses, base), at = _within(namingUses, base);
      final made = options.sourceShapeOnly ? null : _madeOf(namingUses, base);
      for (final w in [
        ?held,
        ?at,
        ?made,
        if (held != null && at != null) '$at$held',
        if (made != null && at != null) '$at$made',
      ]) {
        final c = '_$w${base.substring(1)}'.replaceFirst(RegExp(r'\d+$'), '');
        if (c.length > 32 || c.length < 2) continue;
        name = c;
        if (!taken.contains(name)) break;
      }
    }
    if (taken.contains(name)) {
      for (var s = 1; s <= 52; s++) {
        final cand = '$base${_alphaSuffix(s)}';
        if (!taken.contains(cand)) {
          name = cand;
          break;
        }
      }
    }
    if (taken.contains(name) || RegExp(r'\d+$').hasMatch(name)) return;
    if (!_verifyDefExpansion(g, leavesOf, differ, names)) {
      if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
        stderr.writeln('ORACLE DECLINED _share ${page.id}: $name (${g.length} uses)');
      }
      return;
    }
    String? toneParam;
    if (canHoistTones) {
      final okToneFields = styleRepIndices.every((i) => _RepeatLoops._isLegalRecordField(names[i]!));
      if (okToneFields) {
        for (final cand in const ['tone', 'palette', 'look', 'theme']) {
          if (!used.contains(cand) && !_reservedParams.contains(cand) && !tokens.isTaken(cand)) {
            toneParam = cand;
            break;
          }
        }
      }
      if (toneParam == null) {
        // Fallback: if we depended on tone collapsing to stay within budget, bail cleanly.
        if (distinctContentSeries.length + forwardedStateParams > _maxExtractedParams && !bundleContent) return;
        if (bundleContent && distinctContentSeries.length > 12) return;
      } else {
        pendingReserve.add(toneParam);
      }
    }
    String? bundleParam;
    if (bundleContent) {
      final isContent = [
        for (final i in differ) first[i].owner == null && !(options.keys && first[i].role == 'id'),
      ];
      for (var k = 0; k < differ.length; k++) {
        if (!isContent[k]) continue;
        final fn = names[differ[k]]!;
        if (!_RepeatLoops._isLegalRecordField(fn)) return;
      }
      for (final cand in const ['data', 'props', 'item', 'entry']) {
        if (!used.contains(cand) && cand != toneParam && !_reservedParams.contains(cand) && !tokens.isTaken(cand)) {
          bundleParam = cand;
          break;
        }
      }
      if (bundleParam == null) return;
      pendingReserve.add(bundleParam);
    }
    // Commit reserved parameter names only after full validation succeeds.
    for (final p in pendingReserve) {
      tokens.reserve(p);
    }
    taken.add(name);
    final subst = Map<X, X>.identity();
    final comments = namesOf[g.first]!;
    final silent = Set<X>.identity()
      ..addAll([
        for (var i = 0; i < comments.length; i++)
          if (named.any((r) => namesOf[r]!.length != comments.length || namesOf[r]![i].$2 != comments[i].$2))
            comments[i].$1,
      ]);
    final layer = g.first.name?.replaceAll(RegExp(r'\s+'), ' ').trim();
    final doc =
        layer != null && layer.isNotEmpty && named.every((r) => r.name?.replaceAll(RegExp(r'\s+'), ' ').trim() == layer)
        ? layer
        : null;
    final owners = {
      for (final i in differ)
        if (first[i].owner case final o?) o: names[i]!,
    };

    // Hoist unique style-tone records when `toneParam != null`.
    String? toneRecordType;
    final toneFields = <(String, String, int)>[];
    final toneConstByRef = Map<Ref, Lit>.identity();
    final styleSeriesKeys = toneParam == null ? const <String>{} : styleSeriesSet;
    if (toneParam != null) {
      final seenToneF = <String>{};
      for (final i in styleRepIndices) {
        final fn = names[i]!;
        if (seenToneF.add(fn)) toneFields.add((fn, first[i].type, i));
      }
      toneRecordType = '({${toneFields.map((f) => '${f.$2} ${f.$1}').join(', ')}})';
      final rawStem = name.replaceFirst(RegExp(r'^_+'), '');
      final toneBase = '_${rawStem[0].toLowerCase()}${rawStem.substring(1)}Tone';
      final usedToneNames = <String>{
        ...taken,
        ..._libraryReservedNames(),
      };
      String claimToneName() {
        if (!usedToneNames.contains(toneBase) && !tokens.isTaken(toneBase)) {
          usedToneNames.add(toneBase);
          return toneBase;
        }
        for (var s = 1;; s++) {
          final cand = '$toneBase${_alphaSuffix(s)}';
          if (!usedToneNames.contains(cand) && !tokens.isTaken(cand)) {
            usedToneNames.add(cand);
            return cand;
          }
        }
      }

      final toneByKey = <String, Lit>{};
      for (final r in g) {
        final tk = [for (final (_, _, idx) in toneFields) _exprKey(leavesOf[r]![idx].x)].join('|||');
        toneConstByRef[r] = toneByKey.putIfAbsent(tk, () {
          final tn = claimToneName();
          final rec = RecordX([for (final (fn, _, idx) in toneFields) (fn, leavesOf[r]![idx].x)]);
          _toneDecls.add((tn, rec));
          return Lit(tn, k: true);
        });
      }
    }

    if (bundleParam != null) {
      final contentFields = <(String, String, int)>[];
      final seenFields = <String>{};
      final nonContentParams = <String, String>{};
      final nonContentIndices = <int>[];
      for (final i in differ) {
        final isContent = first[i].owner == null && !(options.keys && first[i].role == 'id');
        if (isContent) {
          final fn = names[i]!;
          if (toneParam != null && styleSeriesKeys.contains(seriesOf(i))) {
            subst[first[i].x] = Param('$bundleParam.$toneParam.$fn');
          } else {
            subst[first[i].x] = Param('$bundleParam.$fn');
            if (seenFields.add(fn)) contentFields.add((fn, first[i].type, i));
          }
        } else {
          final pn = names[i]!;
          subst[first[i].x] = Param(pn);
          nonContentParams[pn] = first[i].type;
          nonContentIndices.add(i);
        }
      }
      final recordParts = [
        for (final f in contentFields) '${f.$2} ${f.$1}',
        if (toneParam != null) '$toneRecordType $toneParam',
      ];
      final recordType = '({${recordParts.join(', ')}})';
      final paramsList = <(String, String)>[
        (bundleParam, recordType),
        for (final e in nonContentParams.entries) (e.key, e.value),
      ];
      _defs.add(
        _Def(
          name,
          paramsList,
          g.first.body,
          subst,
          silent,
          doc: doc,
          owners: owners,
          sources: [
            for (final r in g)
              if (_refNode[r] case final node?) node,
          ],
          roles: {
            bundleParam: bundleParam,
            for (final i in nonContentIndices) names[i]!: first[i].role,
          },
          recordFields: {
            bundleParam: [
              for (final f in contentFields) (f.$1, f.$2, first[f.$3].role),
              if (toneParam != null) (toneParam, toneRecordType!, toneParam),
            ],
            if (toneParam != null)
              toneParam: [
                for (final f in toneFields) (f.$1, f.$2, first[f.$3].role),
              ],
          },
        ),
      );
      for (final r in g) {
        for (final i in differ) {
          _dynamicLeaf(leavesOf[r]![i].x, first[i].role);
        }
        r.call = Call(
          name,
          named: {
            bundleParam: RecordX([
              for (final (fn, _, idx) in contentFields) (fn, leavesOf[r]![idx].x),
              if (toneParam != null) (toneParam, toneConstByRef[r]!),
            ]),
            for (final i in nonContentIndices) names[i]!: leavesOf[r]![i].x,
          },
        );
      }
      return;
    }

    if (toneParam != null) {
      final paramsMap = <String, String>{};
      final directIndices = <int>[];
      for (final i in differ) {
        final isContent = first[i].owner == null && !(options.keys && first[i].role == 'id');
        if (isContent && styleSeriesKeys.contains(seriesOf(i))) {
          subst[first[i].x] = Param('$toneParam.${names[i]!}');
        } else {
          final pn = names[i]!;
          subst[first[i].x] = Param(pn);
          paramsMap[pn] = first[i].type;
          directIndices.add(i);
        }
      }
      paramsMap[toneParam] = toneRecordType!;
      _defs.add(
        _Def(
          name,
          [for (final e in paramsMap.entries) (e.key, e.value)],
          g.first.body,
          subst,
          silent,
          doc: doc,
          owners: owners,
          sources: [
            for (final r in g)
              if (_refNode[r] case final node?) node,
          ],
          roles: {
            for (final i in directIndices) names[i]!: first[i].role,
            toneParam: toneParam,
          },
          recordFields: {
            toneParam: [
              for (final f in toneFields) (f.$1, f.$2, first[f.$3].role),
            ],
          },
        ),
      );
      for (final r in g) {
        for (final i in differ) {
          _dynamicLeaf(leavesOf[r]![i].x, first[i].role);
        }
        r.call = Call(
          name,
          named: {
            for (final i in directIndices) names[i]!: leavesOf[r]![i].x,
            toneParam: toneConstByRef[r]!,
          },
        );
      }
      return;
    }
    for (final i in differ) {
      subst[first[i].x] = Param(names[i]!);
    }
    final params = <String, String>{for (final i in differ) names[i]!: first[i].type};
    _defs.add(
      _Def(
        name,
        [for (final e in params.entries) (e.key, e.value)],
        g.first.body,
        subst,
        silent,
        doc: doc,
        owners: owners,
        sources: [
          for (final r in g)
            if (_refNode[r] case final node?) node,
        ],
        roles: {for (final i in differ) names[i]!: first[i].role},
      ),
    );
    for (final r in g) {
      for (final i in differ) {
        _dynamicLeaf(leavesOf[r]![i].x, first[i].role);
      }
      r.call = Call(name, named: {for (final i in differ) names[i]!: leavesOf[r]![i].x});
    }
  }

  /// Optimizes branch-exclusive parameters on `Sel`-unified `_Def` widgets:
  /// 1. Pairs mutually-exclusive same-type parameters (`on`-only + `off`-only
  ///    under the same boolean `Sel` flag) into one shared parameter so call
  ///    sites drop dead dummy placeholders.
  /// 2. Makes remaining unpaired branch-exclusive scalar parameters nullable
  ///    (`T?`, optional `this.p`) so dead call sites omit them (or pass `null`
  ///    inside records) instead of dummy placeholder literals.
  void _optimizeSelDefParams() {
    const nullableTypes = {'String', 'Color', 'TextStyle', 'double', 'int', 'Size', 'IconData', 'EdgeInsets'};

    X rewriteExpr(X x, X Function(X) fn) {
      final mapped = fn(x);
      if (!identical(mapped, x)) return mapped;
      return switch (x) {
        Ref r => () {
          if (r.call != null) {
            r.call = rewriteExpr(r.call!, fn) as Call;
          } else {
            r.body = rewriteExpr(r.body, fn);
          }
          return r;
        }(),
        Sel s => () {
          final nf = rewriteExpr(s.flag, fn);
          final no = rewriteExpr(s.on, fn);
          final noff = rewriteExpr(s.off, fn);
          return identical(nf, s.flag) && identical(no, s.on) && identical(noff, s.off)
              ? s
              : Sel(s.attr, nf, no, noff, renames: s.renames, otherOn: s.otherOn);
        }(),
        Call c => () {
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = rewriteExpr(p, fn);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = rewriteExpr(e.value, fn);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          return diff ? c.rebuild(pos: pos, named: named) : c;
        }(),
        ListX l => () {
          var diff = false;
          final items = [
            for (final it in l.items)
              () {
                final ni = rewriteExpr(it, fn);
                if (!identical(ni, it)) diff = true;
                return ni;
              }(),
          ];
          return diff ? l.rebuild(items) : l;
        }(),
        Named nm => () {
          final ni = rewriteExpr(nm.inner, fn);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        }(),
        Fn f => () {
          final nb = rewriteExpr(f.body, fn);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        }(),
        Then t => () {
          final nt = rewriteExpr(t.target, fn);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        }(),
        Pick p => () {
          var diff = false;
          final runs = [
            for (final (w, v) in p.runs)
              () {
                final nv = rewriteExpr(v, fn);
                if (!identical(nv, v)) diff = true;
                return (w, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        }(),
        Cond c => () {
          final ni = rewriteExpr(c.item, fn);
          return identical(ni, c.item) ? c : c.withItem(ni);
        }(),
        ForX f => () {
          final nd = f.data == null ? null : rewriteExpr(f.data!, fn);
          final nb = rewriteExpr(f.body, fn);
          return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
        }(),
        RecordX r => () {
          var diff = false;
          final fields = [
            for (final (k, v) in r.fields)
              () {
                final nv = rewriteExpr(v, fn);
                if (!identical(nv, v)) diff = true;
                return (k, nv);
              }(),
          ];
          return diff ? RecordX(fields) : r;
        }(),
        _ => x,
      };
    }

    String? substParamPath(X x, Map<X, X> subst) {
      if (subst[x] case final mapped?) {
        if (mapped is Param) return mapped.name;
        if (mapped is Then && mapped.suffix == '!' && mapped.target is Param) {
          return (mapped.target as Param).name;
        }
      }
      if (x is Param) return x.name;
      return null;
    }

    for (var pass = 0; pass < 4; pass++) {
      var anyChanged = false;
      for (final d in _defs) {
        if (d.isStateful || d.owners.isNotEmpty || d.params.isEmpty) continue;

        // Enumerate direct params and top-level record fields (excluding nested tone records).
        final pathType = <String, String>{};
        final pathContainer = <String, String>{}; // '' for direct param, or record param name
        final pathOrder = <String>[];
        for (final (pName, pType) in d.params) {
          if (d.recordFields[pName] case final fields?) {
            for (final (fName, fType, _) in fields) {
              if (d.recordFields.containsKey(fName)) continue; // skip nested tone record
              final full = '$pName.$fName';
              pathType[full] = fType;
              pathContainer[full] = pName;
              pathOrder.add(full);
            }
          } else {
            pathType[pName] = pType;
            pathContainer[pName] = '';
            pathOrder.add(pName);
          }
        }
        final boolFlagPaths = {
          for (final p in pathOrder)
            if (pathType[p] == 'bool') p,
        };
        if (boolFlagPaths.isEmpty) continue;

        // Collect all call sites to `d.name` along with their enclosing `_Def?`.
        final callSites = <({Call call, _Def? owner})>[];
        void collectCalls(X root, _Def? owner) {
          final seen = Set<X>.identity();
          void walk(X x) {
            if (!seen.add(x)) return;
            switch (x) {
              case Ref r:
                walk(r.call ?? r.body);
              case Sel s:
                walk(s.flag);
                walk(s.on);
                walk(s.off);
              case Call c:
                if (c.name == d.name) callSites.add((call: c, owner: owner));
                c.pos.forEach(walk);
                c.named.values.forEach(walk);
              case ListX l:
                l.items.forEach(walk);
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
              case RecordX r:
                for (final (_, v) in r.fields) {
                  walk(v);
                }
              default:
            }
          }

          walk(root);
        }

        if (_tree != null) collectCalls(_tree!, null);
        for (final other in _defs) {
          collectCalls(other.body, other);
        }
        if (callSites.isEmpty) continue;
        // Require every call site to pass RecordX for any bundled record param of `d`.
        var sitesCompatible = true;
        for (final site in callSites) {
          if (site.call.pos.isNotEmpty) {
            sitesCompatible = false;
            break;
          }
          for (final recName in d.recordFields.keys) {
            if (d.params.any((p) => p.$1 == recName) && site.call.named[recName] is! RecordX) {
              sitesCompatible = false;
              break;
            }
          }
          if (!sitesCompatible) break;
        }
        if (!sitesCompatible) continue;

        // Compute branch-exclusivity guards for every path referenced in `d.body`.
        final pathGuards = <String, Map<String, bool>>{};
        final visitedPaths = <String>{};
        void recordPathUse(String path, Map<String, bool> active) {
          if (!pathType.containsKey(path)) return;
          visitedPaths.add(path);
          if (!pathGuards.containsKey(path)) {
            pathGuards[path] = Map<String, bool>.from(active);
          } else {
            final cur = pathGuards[path]!;
            cur.removeWhere((k, v) => active[k] != v);
          }
        }

        void analyze(X x, Map<String, bool> active) {
          if (d.subst[x] case final mapped?) {
            final p = substParamPath(x, d.subst);
            if (p != null) {
              recordPathUse(p, active);
            } else {
              analyze(mapped, active);
            }
            return;
          }
          switch (x) {
            case Ref r:
              analyze(r.call ?? r.body, active);
            case Param p:
              recordPathUse(p.name, active);
            case Sel s:
              analyze(s.flag, active);
              final fp = s.renames.isEmpty ? substParamPath(s.flag, d.subst) : null;
              if (fp != null && boolFlagPaths.contains(fp)) {
                if (!active.containsKey(fp)) {
                  analyze(s.on, {...active, fp: true});
                  analyze(s.off, {...active, fp: false});
                } else if (active[fp]!) {
                  analyze(s.on, active);
                } else {
                  analyze(s.off, active);
                }
              } else {
                analyze(s.on, active);
                analyze(s.off, active);
              }
            case Call c:
              for (final p in c.pos) {
                analyze(p, active);
              }
              for (final v in c.named.values) {
                analyze(v, active);
              }
            case ListX l:
              for (final it in l.items) {
                analyze(it, active);
              }
            case Named nm:
              analyze(nm.inner, active);
            case Fn f:
              analyze(f.body, active);
            case Then t:
              analyze(t.target, active);
            case Pick p:
              for (final (_, v) in p.runs) {
                analyze(v, active);
              }
            case Cond c:
              analyze(c.item, active);
            case ForX f:
              if (f.data != null) analyze(f.data!, active);
              analyze(f.body, active);
            case RecordX r:
              for (final (_, v) in r.fields) {
                analyze(v, active);
              }
            default:
          }
        }

        analyze(d.body, const {});

        // 1. Greedily pair mutually-exclusive same-type paths under the same bool flag.
        final onBuckets = <(String container, String flag, String type), List<String>>{};
        final offBuckets = <(String container, String flag, String type), List<String>>{};
        for (final p in pathOrder) {
          if (boolFlagPaths.contains(p) || !visitedPaths.contains(p)) continue;
          final guards = pathGuards[p];
          if (guards == null || guards.isEmpty) continue;
          final cont = pathContainer[p]!;
          final ty = pathType[p]!;
          if (ty.endsWith('?')) continue;
          // Use the first deterministic flag guarding this path in `pathOrder`.
          for (final fp in pathOrder) {
            if (guards[fp] case final dir?) {
              if (pathContainer[fp] != cont) continue;
              final key = (cont, fp, ty);
              (dir ? onBuckets : offBuckets).putIfAbsent(key, () => []).add(p);
              break;
            }
          }
        }

        final pairedOffToOn = <String, ({String onPath, String flagPath})>{};
        final pairedOnPaths = <String>{};
        for (final entry in onBuckets.entries) {
          final offList = offBuckets[entry.key];
          if (offList == null || offList.isEmpty) continue;
          final onList = entry.value;
          final nPairs = math.min(onList.length, offList.length);
          for (var k = 0; k < nPairs; k++) {
            pairedOffToOn[offList[k]] = (onPath: onList[k], flagPath: entry.key.$2);
            pairedOnPaths.add(onList[k]);
          }
        }

        // 2. Identify remaining unpaired branch-exclusive scalar paths that have
        //    at least one dead call site (or forwarding call site) and can become `T?`.
        X? readCallPath(Call c, String path) {
          final dot = path.indexOf('.');
          if (dot < 0) return c.named[path];
          final rec = c.named[path.substring(0, dot)];
          if (rec is! RecordX) return null;
          final field = path.substring(dot + 1);
          for (final (k, v) in rec.fields) {
            if (k == field) return v;
          }
          return null;
        }

        bool? staticBoolOf(X? x, _Def? owner) {
          if (x == null) return null;
          if (owner != null && owner.subst.containsKey(x)) return null;
          if (x is Lit && x.code == 'true') return true;
          if (x is Lit && x.code == 'false') return false;
          return null;
        }

        final makeNullable = <String, ({String flagPath, bool activeDir})>{};
        for (final p in pathOrder) {
          if (boolFlagPaths.contains(p) || pairedOnPaths.contains(p) || pairedOffToOn.containsKey(p)) continue;
          if (!visitedPaths.contains(p)) continue;
          final ty = pathType[p]!;
          if (!nullableTypes.contains(ty)) continue;
          final guards = pathGuards[p];
          if (guards == null || guards.isEmpty) continue;
          String? chosenFlag;
          bool? activeDir;
          for (final fp in pathOrder) {
            if (guards[fp] case final dir?) {
              chosenFlag = fp;
              activeDir = dir;
              break;
            }
          }
          if (chosenFlag == null || activeDir == null) continue;
          // Only make nullable if at least one call site (directly or transitively
          // through forwarding outer `_Def`s) is provably dead.
          bool hasTransitiveDead(_Def curD, String flagPath, bool wantActive, Set<String> visiting) {
            if (!visiting.add('${curD.name}:$flagPath')) return false;
            final sites = <({Call call, _Def? owner})>[];
            void findCalls(X root, _Def? owner) {
              final seenC = Set<X>.identity();
              void w(X x) {
                if (!seenC.add(x)) return;
                switch (x) {
                  case Ref r:
                    w(r.call ?? r.body);
                  case Sel s:
                    w(s.flag);
                    w(s.on);
                    w(s.off);
                  case Call c:
                    if (c.name == curD.name) sites.add((call: c, owner: owner));
                    c.pos.forEach(w);
                    c.named.values.forEach(w);
                  case ListX l:
                    l.items.forEach(w);
                  case Named nm:
                    w(nm.inner);
                  case Fn f:
                    w(f.body);
                  case Then t:
                    w(t.target);
                  case Pick p:
                    for (final (_, v) in p.runs) {
                      w(v);
                    }
                  case Cond c:
                    w(c.item);
                  case ForX f:
                    if (f.data != null) w(f.data!);
                    w(f.body);
                  case RecordX r:
                    for (final (_, v) in r.fields) {
                      w(v);
                    }
                  default:
                }
              }

              w(root);
            }

            if (_tree != null) findCalls(_tree!, null);
            for (final o in _defs) {
              findCalls(o.body, o);
            }
            for (final s in sites) {
              final arg = readCallPath(s.call, flagPath);
              final fVal = staticBoolOf(arg, s.owner);
              if (fVal != null && fVal != wantActive) return true;
              if (fVal == null && arg != null && s.owner != null) {
                final outerPath = substParamPath(arg, s.owner!.subst);
                if (outerPath != null && hasTransitiveDead(s.owner!, outerPath, wantActive, visiting)) {
                  return true;
                }
              }
            }
            return false;
          }

          if (!hasTransitiveDead(d, chosenFlag, activeDir, <String>{})) continue;
          makeNullable[p] = (flagPath: chosenFlag, activeDir: activeDir);
        }

        if (pairedOffToOn.isEmpty && makeNullable.isEmpty) continue;
        anyChanged = true;

        // Build lookup from `onPath -> (offPath, flagPath)`.
        final pairedOnInfo = <String, ({String offPath, String flagPath})>{
          for (final e in pairedOffToOn.entries) e.value.onPath: (offPath: e.key, flagPath: e.value.flagPath),
        };

        // Update `d.subst` for paired & nullable paths.
        final nextSubst = Map<X, X>.identity();
        for (final e in d.subst.entries) {
          final v = e.value;
          if (v is Param) {
            if (pairedOffToOn[v.name] case final pair?) {
              nextSubst[e.key] = Param(pair.onPath);
            } else if (makeNullable.containsKey(v.name)) {
              nextSubst[e.key] = Then(Param(v.name), '!');
            } else {
              nextSubst[e.key] = v;
            }
          } else {
            nextSubst[e.key] = v;
          }
        }
        d.subst
          ..clear()
          ..addAll(nextSubst);

        // Update any direct `Param` references in `d.body` (e.g. created by earlier iterations).
        d.body = rewriteExpr(d.body, (node) {
          if (node is Param) {
            if (pairedOffToOn[node.name] case final pair?) return Param(pair.onPath);
            if (makeNullable.containsKey(node.name)) return Then(Param(node.name), '!');
          }
          return node;
        });

        // Update `d.recordFields` and `d.params`.
        final nextParams = <(String, String)>[];
        for (final (pName, pType) in d.params) {
          if (d.recordFields[pName] case final fields?) {
            final nextFields = <(String, String, String)>[];
            for (final (fName, fType, fRole) in fields) {
              final full = '$pName.$fName';
              if (pairedOffToOn.containsKey(full)) continue;
              final newType = makeNullable.containsKey(full) ? '$fType?' : fType;
              nextFields.add((fName, newType, fRole));
            }
            d.recordFields[pName] = nextFields;
            final recType = '({${nextFields.map((f) => '${f.$2} ${f.$1}').join(', ')}})';
            nextParams.add((pName, recType));
          } else {
            if (pairedOffToOn.containsKey(pName)) continue;
            final newType = makeNullable.containsKey(pName) ? '$pType?' : pType;
            nextParams.add((pName, newType));
          }
        }
        d.params
          ..clear()
          ..addAll(nextParams);

        // Update every call site to `d.name`.
        Call updateCall(Call c, _Def? owner) {
          X? makeMerged(X flagArg, X onArg, X offArg) {
            final sb = staticBoolOf(flagArg, owner);
            if (sb == true) return onArg;
            if (sb == false) return offArg;
            final ownerSubst = owner?.subst;
            final sameExpr =
                (ownerSubst == null || (!ownerSubst.containsKey(onArg) && !ownerSubst.containsKey(offArg))) &&
                _exprKey(onArg) == _exprKey(offArg);
            if (sameExpr) return onArg;
            if (ownerSubst != null &&
                ownerSubst[onArg] is Param &&
                ownerSubst[offArg] is Param &&
                (ownerSubst[onArg]! as Param).name == (ownerSubst[offArg]! as Param).name) {
              return onArg;
            }
            return Sel('', flagArg, onArg, offArg);
          }

          final nextNamed = <String, X>{};
          for (final e in c.named.entries) {
            final k = e.key;
            final v = e.value;
            if (d.recordFields.containsKey(k) && v is RecordX) {
              final fieldMap = {for (final (fk, fv) in v.fields) fk: fv};
              final nextFields = <(String, X)>[];
              for (final (fk, fv) in v.fields) {
                final full = '$k.$fk';
                if (pairedOffToOn.containsKey(full)) continue;
                if (pairedOnInfo[full] case final info?) {
                  final offField = info.offPath.substring(k.length + 1);
                  final flagArg = readCallPath(c, info.flagPath)!;
                  final merged = makeMerged(flagArg, fv, fieldMap[offField]!)!;
                  nextFields.add((fk, merged));
                } else if (makeNullable[full] case final nul?) {
                  final flagArg = readCallPath(c, nul.flagPath)!;
                  final sb = staticBoolOf(flagArg, owner);
                  if (sb != null) {
                    nextFields.add((fk, sb == nul.activeDir ? fv : const Lit('null')));
                  } else {
                    nextFields.add(
                      (fk, nul.activeDir ? Sel('', flagArg, fv, const Lit('null')) : Sel('', flagArg, const Lit('null'), fv)),
                    );
                  }
                } else {
                  nextFields.add((fk, fv));
                }
              }
              nextNamed[k] = RecordX(nextFields);
            } else {
              if (pairedOffToOn.containsKey(k)) continue;
              if (pairedOnInfo[k] case final info?) {
                final flagArg = readCallPath(c, info.flagPath)!;
                nextNamed[k] = makeMerged(flagArg, v, c.named[info.offPath]!)!;
              } else if (makeNullable[k] case final nul?) {
                final flagArg = readCallPath(c, nul.flagPath)!;
                final sb = staticBoolOf(flagArg, owner);
                if (sb != null) {
                  if (sb == nul.activeDir) nextNamed[k] = v;
                  // Else omit optional nullable named argument!
                } else {
                  nextNamed[k] = nul.activeDir
                      ? Sel('', flagArg, v, const Lit('null'))
                      : Sel('', flagArg, const Lit('null'), v);
                }
              } else {
                nextNamed[k] = v;
              }
            }
          }
          return c.rebuild(named: nextNamed);
        }

        final updatedCalls = Set<Call>.identity();
        Call updateOnce(Call c, _Def? owner) {
          if (updatedCalls.contains(c)) return c;
          final next = updateCall(c, owner);
          updatedCalls.add(next);
          return next;
        }

        if (_tree != null) {
          _tree = rewriteExpr(_tree!, (n) => n is Call && n.name == d.name ? updateOnce(n, null) : n);
        }
        for (final other in _defs) {
          other.body = rewriteExpr(other.body, (n) => n is Call && n.name == d.name ? updateOnce(n, other) : n);
        }
        for (final r in _refs) {
          if (r.call != null && r.call!.name == d.name && !updatedCalls.contains(r.call)) {
            final matchingOwner = callSites.where((s) => identical(s.call, r.call)).firstOrNull?.owner;
            r.call = updateOnce(r.call!, matchingOwner);
          }
        }
      }
      if (!anyChanged) break;
    }

    // Unwrap any single-record `_Def` whose record shrank to <= `_maxExtractedParams`
    // fields (e.g. after pairing mutually-exclusive `Sel` params) into clean direct params.
    for (final d in _defs) {
      if (d.isStateful || d.owners.isNotEmpty || d.params.length != 1) continue;
      final recName = d.params.single.$1;
      final fields = d.recordFields[recName];
      if (fields == null || fields.isEmpty || fields.length > _maxExtractedParams) continue;
      final binders = _lexicalBinders(d.body);
      final seenF = <String>{};
      final canUnwrap = fields.every(
        (f) =>
            _RepeatLoops._isLegalRecordField(f.$1) &&
            seenF.add(f.$1) &&
            !_reservedParams.contains(f.$1) &&
            !binders.contains(f.$1) &&
            !tokens.isTaken(f.$1),
      );
      if (!canUnwrap) continue;

      final sites = <Call>[];
      void collectU(X root) {
        final seenC = Set<X>.identity();
        void w(X x) {
          if (!seenC.add(x)) return;
          switch (x) {
            case Ref r:
              w(r.call ?? r.body);
            case Sel s:
              w(s.flag);
              w(s.on);
              w(s.off);
            case Call c:
              if (c.name == d.name) sites.add(c);
              c.pos.forEach(w);
              c.named.values.forEach(w);
            case ListX l:
              l.items.forEach(w);
            case Named nm:
              w(nm.inner);
            case Fn f:
              w(f.body);
            case Then t:
              w(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                w(v);
              }
            case Cond c:
              w(c.item);
            case ForX f:
              if (f.data != null) w(f.data!);
              w(f.body);
            case RecordX r:
              for (final (_, v) in r.fields) {
                w(v);
              }
            default:
          }
        }

        w(root);
      }

      if (_tree != null) collectU(_tree!);
      for (final o in _defs) {
        collectU(o.body);
      }
      if (sites.isEmpty || sites.any((c) => c.pos.isNotEmpty || c.named[recName] is! RecordX)) continue;

      final prefix = '$recName.';
      for (final f in fields) {
        tokens.reserve(f.$1);
      }
      final nextSubst = Map<X, X>.identity();
      for (final e in d.subst.entries) {
        final v = e.value;
        if (v is Param && v.name.startsWith(prefix)) {
          nextSubst[e.key] = Param(v.name.substring(prefix.length));
        } else if (v is Then && v.suffix == '!' && v.target is Param && (v.target as Param).name.startsWith(prefix)) {
          nextSubst[e.key] = Then(Param((v.target as Param).name.substring(prefix.length)), '!');
        } else {
          nextSubst[e.key] = v;
        }
      }
      d.subst
        ..clear()
        ..addAll(nextSubst);
      d.body = rewriteExpr(d.body, (node) {
        if (node is Param && node.name.startsWith(prefix)) {
          return Param(node.name.substring(prefix.length));
        }
        return node;
      });
      final nullableFieldNames = {
        for (final f in fields)
          if (f.$2.endsWith('?')) f.$1,
      };
      d.params
        ..clear()
        ..addAll([for (final f in fields) (f.$1, f.$2)]);
      d.recordFields.remove(recName);

      final unwrappedCalls = Set<Call>.identity();
      Call unwrapCall(Call c) {
        if (unwrappedCalls.contains(c)) return c;
        final rx = c.named[recName]! as RecordX;
        final nextNamed = <String, X>{
          for (final (fk, fv) in rx.fields)
            if (!(nullableFieldNames.contains(fk) && fv is Lit && fv.code == 'null')) fk: fv,
        };
        final next = c.rebuild(named: nextNamed);
        unwrappedCalls.add(next);
        return next;
      }

      if (_tree != null) {
        _tree = rewriteExpr(_tree!, (n) => n is Call && n.name == d.name ? unwrapCall(n) : n);
      }
      for (final o in _defs) {
        o.body = rewriteExpr(o.body, (n) => n is Call && n.name == d.name ? unwrapCall(n) : n);
      }
      for (final r in _refs) {
        if (r.call != null && r.call!.name == d.name && !unwrappedCalls.contains(r.call)) {
          r.call = unwrapCall(r.call!);
        }
      }
    }

    // Optimize hoisted tone record fields on `_Def`s:
    //  a) Pair mutually-exclusive same-type tone fields under opposite branches
    //     of a boolean `Sel` param (when every call site passes a literal bool).
    //  b) Collapse duplicate tone fields that always evaluate identically across
    //     every call site.
    //  c) Re-intern and prune unused `_toneDecls`.
    if (_toneDecls.isNotEmpty) {
      final toneDeclsMap = <String, RecordX>{for (final (nm, rec) in _toneDecls) nm: rec};
      final toneUseCounts = <String, int>{};
      void countToneUses(X root) {
        final seen = Set<X>.identity();
        void walk(X x) {
          if (x is Lit) {
            if (toneDeclsMap.containsKey(x.code)) {
              toneUseCounts[x.code] = (toneUseCounts[x.code] ?? 0) + 1;
            }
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
              c.pos.forEach(walk);
              c.named.values.forEach(walk);
            case ListX l:
              l.items.forEach(walk);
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
            case RecordX r:
              for (final (_, v) in r.fields) {
                walk(v);
              }
            default:
          }
        }

        walk(root);
      }

      if (_tree != null) countToneUses(_tree!);
      for (final o in _defs) {
        countToneUses(o.body);
      }

      final removedToneNames = <String>{};
      final updatedToneDecls = <String, RecordX>{};

      for (final d in _defs) {
        if (d.isStateful || d.owners.isNotEmpty || d.recordFields.isEmpty) continue;

        // Locate this `_Def`'s tone parameter (either direct `tone` or nested `data.tone`).
        String? bundleParam;
        String? toneParam;
        for (final (pName, _) in d.params) {
          if (d.recordFields[pName] case final fields?) {
            final nestedTone = fields.where((f) => d.recordFields.containsKey(f.$1)).firstOrNull;
            if (nestedTone != null) {
              bundleParam = pName;
              toneParam = nestedTone.$1;
              break;
            }
          }
        }
        if (toneParam == null) {
          for (final (pName, _) in d.params) {
            if (d.recordFields.containsKey(pName)) {
              toneParam = pName;
              break;
            }
          }
        }
        if (toneParam == null) continue;
        final toneFields = d.recordFields[toneParam];
        if (toneFields == null || toneFields.length < 2) continue;
        final tonePrefix = bundleParam != null ? '$bundleParam.$toneParam' : toneParam;

        // Collect all call sites to `d.name` and verify every call passes a known tone Lit.
        final sites = <({Call call, _Def? owner})>[];
        void collectToneCalls(X root, _Def? owner) {
          final seen = Set<X>.identity();
          void walk(X x) {
            if (!seen.add(x)) return;
            switch (x) {
              case Ref r:
                walk(r.call ?? r.body);
              case Sel s:
                walk(s.flag);
                walk(s.on);
                walk(s.off);
              case Call c:
                if (c.name == d.name) sites.add((call: c, owner: owner));
                c.pos.forEach(walk);
                c.named.values.forEach(walk);
              case ListX l:
                l.items.forEach(walk);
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
              case RecordX r:
                for (final (_, v) in r.fields) {
                  walk(v);
                }
              default:
            }
          }

          walk(root);
        }

        if (_tree != null) collectToneCalls(_tree!, null);
        for (final o in _defs) {
          collectToneCalls(o.body, o);
        }
        if (sites.isEmpty) continue;

        X? readSitePath(Call c, String path) {
          final dot = path.indexOf('.');
          if (dot < 0) return c.named[path];
          final rec = c.named[path.substring(0, dot)];
          if (rec is! RecordX) return null;
          final field = path.substring(dot + 1);
          for (final (k, v) in rec.fields) {
            if (k == field) return v;
          }
          return null;
        }

        final siteToneNames = <String>[];
        final localToneCounts = <String, int>{};
        var allLiteralTones = true;
        for (final s in sites) {
          if (s.call.pos.isNotEmpty) {
            allLiteralTones = false;
            break;
          }
          final tArg = readSitePath(s.call, tonePrefix);
          if (tArg is! Lit || !toneDeclsMap.containsKey(tArg.code)) {
            allLiteralTones = false;
            break;
          }
          siteToneNames.add(tArg.code);
          localToneCounts[tArg.code] = (localToneCounts[tArg.code] ?? 0) + 1;
        }
        if (!allLiteralTones) continue;
        // Require every referenced tone constant to belong exclusively to `d`'s call sites.
        if (localToneCounts.entries.any((e) => (toneUseCounts[e.key] ?? 0) != e.value)) continue;

        // Gather boolean flag paths on `d` that are static bool literals at EVERY call site.
        final staticBoolFlagPaths = <String>[];
        final siteFlagVals = <String, List<bool>>{};
        for (final (pName, pType) in d.params) {
          if (bundleParam != null && pName == bundleParam) {
            for (final (fName, fType, _) in d.recordFields[bundleParam]!) {
              if (fType != 'bool') continue;
              final full = '$bundleParam.$fName';
              final vals = <bool>[];
              var ok = true;
              for (final s in sites) {
                final arg = readSitePath(s.call, full);
                if (arg is Lit && (arg.code == 'true' || arg.code == 'false') && !(s.owner?.subst.containsKey(arg) ?? false)) {
                  vals.add(arg.code == 'true');
                } else {
                  ok = false;
                  break;
                }
              }
              if (ok) {
                staticBoolFlagPaths.add(full);
                siteFlagVals[full] = vals;
              }
            }
          } else if (pType == 'bool') {
            final vals = <bool>[];
            var ok = true;
            for (final s in sites) {
              final arg = readSitePath(s.call, pName);
              if (arg is Lit && (arg.code == 'true' || arg.code == 'false') && !(s.owner?.subst.containsKey(arg) ?? false)) {
                vals.add(arg.code == 'true');
              } else {
                ok = false;
                break;
              }
            }
            if (ok) {
              staticBoolFlagPaths.add(pName);
              siteFlagVals[pName] = vals;
            }
          }
        }

        final toneFieldSet = {for (final f in toneFields) f.$1};
        final toneGuards = <String, Map<String, bool>>{};
        final visitedToneFields = <String>{};
        final boolFlagSet = staticBoolFlagPaths.toSet();

        void recordToneUse(String path, Map<String, bool> active) {
          final prefixDot = '$tonePrefix.';
          if (!path.startsWith(prefixDot)) return;
          final fName = path.substring(prefixDot.length);
          if (!toneFieldSet.contains(fName)) return;
          visitedToneFields.add(fName);
          if (!toneGuards.containsKey(fName)) {
            toneGuards[fName] = Map<String, bool>.from(active);
          } else {
            toneGuards[fName]!.removeWhere((k, v) => active[k] != v);
          }
        }

        void analyzeTone(X x, Map<String, bool> active) {
          if (d.subst[x] case final mapped?) {
            final p = substParamPath(x, d.subst);
            if (p != null) {
              recordToneUse(p, active);
            } else {
              analyzeTone(mapped, active);
            }
            return;
          }
          switch (x) {
            case Ref r:
              analyzeTone(r.call ?? r.body, active);
            case Param p:
              recordToneUse(p.name, active);
            case Sel s:
              analyzeTone(s.flag, active);
              final fp = s.renames.isEmpty ? substParamPath(s.flag, d.subst) : null;
              if (fp != null && boolFlagSet.contains(fp)) {
                if (!active.containsKey(fp)) {
                  analyzeTone(s.on, {...active, fp: true});
                  analyzeTone(s.off, {...active, fp: false});
                } else if (active[fp]!) {
                  analyzeTone(s.on, active);
                } else {
                  analyzeTone(s.off, active);
                }
              } else {
                analyzeTone(s.on, active);
                analyzeTone(s.off, active);
              }
            case Call c:
              for (final p in c.pos) {
                analyzeTone(p, active);
              }
              for (final v in c.named.values) {
                analyzeTone(v, active);
              }
            case ListX l:
              for (final it in l.items) {
                analyzeTone(it, active);
              }
            case Named nm:
              analyzeTone(nm.inner, active);
            case Fn f:
              analyzeTone(f.body, active);
            case Then t:
              analyzeTone(t.target, active);
            case Pick p:
              for (final (_, v) in p.runs) {
                analyzeTone(v, active);
              }
            case Cond c:
              analyzeTone(c.item, active);
            case ForX f:
              if (f.data != null) analyzeTone(f.data!, active);
              analyzeTone(f.body, active);
            case RecordX r:
              for (final (_, v) in r.fields) {
                analyzeTone(v, active);
              }
            default:
          }
        }

        analyzeTone(d.body, const {});

        // 1. Pair mutually-exclusive same-type tone fields under the same static bool flag.
        final onBuckets = <(String flag, String type), List<String>>{};
        final offBuckets = <(String flag, String type), List<String>>{};
        for (final (fName, fType, _) in toneFields) {
          if (!visitedToneFields.contains(fName)) continue;
          final guards = toneGuards[fName];
          if (guards == null || guards.isEmpty) continue;
          for (final fp in staticBoolFlagPaths) {
            if (guards[fp] case final dir?) {
              (dir ? onBuckets : offBuckets).putIfAbsent((fp, fType), () => []).add(fName);
              break;
            }
          }
        }

        final pairedOffToOn = <String, ({String onField, String flagPath})>{};
        final pairedOnInfo = <String, ({String offField, String flagPath})>{};
        for (final entry in onBuckets.entries) {
          final offList = offBuckets[entry.key];
          if (offList == null || offList.isEmpty) continue;
          final onList = entry.value;
          final nPairs = math.min(onList.length, offList.length);
          for (var k = 0; k < nPairs; k++) {
            pairedOffToOn[offList[k]] = (onField: onList[k], flagPath: entry.key.$1);
            pairedOnInfo[onList[k]] = (offField: offList[k], flagPath: entry.key.$1);
          }
        }

        // Compute per-site resolved values for every surviving tone field.
        final siteFieldMaps = <Map<String, X>>[];
        for (var si = 0; si < sites.length; si++) {
          final rec = toneDeclsMap[siteToneNames[si]]!;
          final orig = {for (final (k, v) in rec.fields) k: v};
          final next = <String, X>{};
          for (final (fName, _, _) in toneFields) {
            if (pairedOffToOn.containsKey(fName)) continue;
            if (pairedOnInfo[fName] case final info?) {
              final flagVal = siteFlagVals[info.flagPath]![si];
              next[fName] = flagVal ? orig[fName]! : orig[info.offField]!;
            } else {
              next[fName] = orig[fName]!;
            }
          }
          siteFieldMaps.add(next);
        }

        // 2. Collapse any remaining tone fields with identical type + identical values across all sites.
        final dupToKeep = <String, String>{};
        final seriesByKey = <String, String>{};
        for (final (fName, fType, _) in toneFields) {
          if (pairedOffToOn.containsKey(fName)) continue;
          final sk = '$fType::${[for (final fm in siteFieldMaps) _exprKey(fm[fName]!)].join('|||')}';
          if (seriesByKey[sk] case final keep?) {
            dupToKeep[fName] = keep;
          } else {
            seriesByKey[sk] = fName;
          }
        }

        if (pairedOffToOn.isEmpty && dupToKeep.isEmpty) continue;

        final fieldRemap = <String, String>{
          for (final e in pairedOffToOn.entries) e.key: dupToKeep[e.value.onField] ?? e.value.onField,
          for (final e in dupToKeep.entries) e.key: e.value,
        };
        final keptFields = <(String, String, String)>[
          for (final f in toneFields)
            if (!fieldRemap.containsKey(f.$1)) f,
        ];
        if (keptFields.isEmpty) continue;

        // Compute and intern the complete projected tone set BEFORE mutating
        // `d.subst`, `d.body`, `_toneDecls`, or call sites. Projecting opposite
        // `Sel` arms of a shared original tone can produce more distinct tone
        // records than existed originally; skip when the tone count would grow.
        final existingNamesInOrder = <String>[];
        for (final (nm, _) in _toneDecls) {
          if (localToneCounts.containsKey(nm)) existingNamesInOrder.add(nm);
        }
        final projectedKeyToIdx = <String, int>{};
        final projectedRecords = <RecordX>[];
        final siteNewIdx = <int>[];
        for (var si = 0; si < sites.length; si++) {
          final fm = siteFieldMaps[si];
          final rec = RecordX([for (final (fn, _, _) in keptFields) (fn, fm[fn]!)]);
          final rk = [for (final (_, v) in rec.fields) _exprKey(v)].join('|||');
          var idx = projectedKeyToIdx[rk];
          if (idx == null) {
            idx = projectedRecords.length;
            projectedKeyToIdx[rk] = idx;
            projectedRecords.add(rec);
          }
          siteNewIdx.add(idx);
        }
        if (projectedRecords.length > existingNamesInOrder.length) continue;

        // Update `d.subst` and `d.body` tone field references.
        final prefixDot = '$tonePrefix.';
        final nextSubst = Map<X, X>.identity();
        for (final e in d.subst.entries) {
          final v = e.value;
          if (v is Param && v.name.startsWith(prefixDot)) {
            final fn = v.name.substring(prefixDot.length);
            final keep = fieldRemap[fn];
            nextSubst[e.key] = keep != null ? Param('$prefixDot$keep') : v;
          } else {
            nextSubst[e.key] = v;
          }
        }
        d.subst
          ..clear()
          ..addAll(nextSubst);
        d.body = rewriteExpr(d.body, (node) {
          if (node is Param && node.name.startsWith(prefixDot)) {
            final fn = node.name.substring(prefixDot.length);
            if (fieldRemap[fn] case final keep?) return Param('$prefixDot$keep');
          }
          return node;
        });

        // Commit deduplicated tone records reusing existing tone names for `d`.
        for (var k = 0; k < projectedRecords.length; k++) {
          updatedToneDecls[existingNamesInOrder[k]] = projectedRecords[k];
        }
        for (var k = projectedRecords.length; k < existingNamesInOrder.length; k++) {
          removedToneNames.add(existingNamesInOrder[k]);
        }
        final siteNewToneName = <String>[
          for (final idx in siteNewIdx) existingNamesInOrder[idx],
        ];

        // Update `d.recordFields` and `d.params`.
        final newToneType = '({${keptFields.map((f) => '${f.$2} ${f.$1}').join(', ')}})';
        d.recordFields[toneParam] = keptFields;
        if (bundleParam != null) {
          final nextBundleFields = <(String, String, String)>[
            for (final f in d.recordFields[bundleParam]!)
              if (f.$1 == toneParam) (f.$1, newToneType, f.$3) else f,
          ];
          d.recordFields[bundleParam] = nextBundleFields;
          final newBundleType = '({${nextBundleFields.map((f) => '${f.$2} ${f.$1}').join(', ')}})';
          for (var pi = 0; pi < d.params.length; pi++) {
            if (d.params[pi].$1 == bundleParam) d.params[pi] = (bundleParam, newBundleType);
          }
        } else {
          for (var pi = 0; pi < d.params.length; pi++) {
            if (d.params[pi].$1 == toneParam) d.params[pi] = (toneParam, newToneType);
          }
        }

        // Update call sites with new deduplicated tone constant names.
        final callToNewTone = Map<Call, String>.identity();
        for (var si = 0; si < sites.length; si++) {
          callToNewTone[sites[si].call] = siteNewToneName[si];
        }
        final rewrittenToneCalls = Set<Call>.identity();
        final bp = bundleParam;
        final tp = toneParam;
        Call rewriteToneCall(Call c) {
          if (rewrittenToneCalls.contains(c)) return c;
          final tn = callToNewTone[c];
          if (tn == null) return c;
          final nextNamed = Map<String, X>.from(c.named);
          if (bp != null && nextNamed[bp] is RecordX) {
            final rx = nextNamed[bp]! as RecordX;
            nextNamed[bp] = RecordX([
              for (final (fk, fv) in rx.fields) (fk, fk == tp ? Lit(tn, k: true) : fv),
            ]);
          } else {
            nextNamed[tp] = Lit(tn, k: true);
          }
          final next = c.rebuild(named: nextNamed);
          rewrittenToneCalls.add(next);
          return next;
        }

        if (_tree != null) {
          _tree = rewriteExpr(_tree!, (n) => n is Call && callToNewTone.containsKey(n) ? rewriteToneCall(n) : n);
        }
        for (final o in _defs) {
          o.body = rewriteExpr(o.body, (n) => n is Call && callToNewTone.containsKey(n) ? rewriteToneCall(n) : n);
        }
        for (final r in _refs) {
          if (r.call != null && callToNewTone.containsKey(r.call) && !rewrittenToneCalls.contains(r.call)) {
            r.call = rewriteToneCall(r.call!);
          }
        }
      }

      if (updatedToneDecls.isNotEmpty || removedToneNames.isNotEmpty) {
        final nextTones = <(String, RecordX)>[
          for (final (nm, rec) in _toneDecls)
            if (!removedToneNames.contains(nm)) (nm, updatedToneDecls[nm] ?? rec),
        ];
        _toneDecls
          ..clear()
          ..addAll(nextTones);
      }
    }
  }

  /// A StateOwner whose content reads its states in the same build method
  /// builds it with its own context, under it.
  void _ownerBuilders() {
    bool reads(X x) => switch (x) {
      Call c when c.name == 'context.state' => true,
      Call c when c.name == 'StateOwner' => false,
      Call c => c.pos.any(reads) || c.named.values.any(reads),
      Ref r => r.call != null ? reads(r.call!) : reads(r.body),
      ListX l => l.items.any(reads),
      Named nm => reads(nm.inner),
      Fn f => !f.params.contains('context') && reads(f.body),
      Then t => reads(t.target),
      Pick p => p.runs.any((r) => reads(r.$2)),
      Cond c => c.test.contains("context.isOn(':") || reads(c.item),
      ForX f => (f.data != null && reads(f.data!)) || reads(f.body),
      _ => false,
    };
    final seen = Set<X>.identity();
    void visit(X x) {
      if (!seen.add(x)) return;
      switch (x) {
        case Call c:
          final child = c.named['child'];
          if (c.name == 'StateOwner' && child != null && reads(child)) {
            c.setNamed('child', null);
            c.setNamed('builder', Fn('context', child));
          }
          c.pos.forEach(visit);
          c.named.values.forEach(visit);
        case Ref r:
          visit(r.body);
        case ListX l:
          l.items.forEach(visit);
        case Named nm:
          visit(nm.inner);
        case Fn f:
          visit(f.body);
        case Then t:
          visit(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            visit(v);
          }
        case Cond c:
          visit(c.item);
        case ForX f:
          if (f.data != null) visit(f.data!);
          visit(f.body);
        default:
      }
    }

    visit(_tree!);
  }

  /// A shared widget's class name before it is made unique: one use is
  /// named for itself; uses named alike for what they share; uses named
  /// apart are items of what holds them.
  String _baseName(List<Ref> g) {
    if (g.every((r) => r.hint == g.first.hint)) {
      return '_${g.first.hint}';
    } else {
      final parents = {for (final r in g) _refNode[r]?.parent};
      final p = parents.length == 1 ? parents.first : null;
      final common = _common(g);
      return p != null && p.name != null && p.name!.trim().isNotEmpty
          ? '_${_hint(p)}Item'
          : common.length >= 3
          ? '_$common'
          : _roleOfAll(g) ?? '_${_cap(_role(_refNode[g.first]!))}Item';
    }
  }

  /// A word for what a group's uses hold, the same in each: the name of
  /// the first element in them the page names (`Seat`). Null where they
  /// hold nothing alike.
  String? _holds(List<Ref> g, String base) {
    final own = base.toLowerCase();
    final word = own.replaceAll('_', '');
    String? fresh(String? w) => w == null || own.contains(w.toLowerCase()) || w.toLowerCase().contains(word) ? null : w;
    String? of(Node n) {
      // The first element in it the page names, nearest first.
      final queue = [...n.elementKids];
      while (queue.isNotEmpty) {
        final k = queue.removeAt(0);
        if (k.pseudo != null) continue;
        if (fresh(_stableName(k)) case final w?) return w;
        queue.addAll(k.elementKids);
      }
      // Not its text: a name from a label would change with the label.
      return null;
    }

    final words = {
      for (final r in g)
        if (_refNode[r] case final n?) of(n),
    };
    if (words.length != 1 || words.single == null) return null;
    final w = _cap(words.single!);
    return w.length > 24 ? null : w;
  }

  /// A word for where a group's uses are, the same for each: the class or
  /// id of the nearest element around them that has one (`Settings`).
  /// Not a label or a heading, which an edit to the text would change.
  String? _within(List<Ref> g, String base) {
    final own = base.toLowerCase();
    final words = <String?>{};
    for (final r in g) {
      final n = _refNode[r];
      if (n == null) return null;
      String? w;
      final word = own.replaceAll('_', '');
      for (var p = n.parent; p != null && w == null; p = p.parent) {
        final name = _stableName(p);
        if (name != null && !own.contains(name.toLowerCase()) && !name.toLowerCase().contains(word)) w = name;
      }
      words.add(w);
    }
    if (words.length != 1 || words.single == null) return null;
    final w = _cap(words.single!);
    return w.length > 24 ? null : w;
  }

  /// A word for what a group's uses are made of, the same for each: the
  /// first two kinds of thing in them, through the boxes that only hold
  /// others (`IconText`).
  String? _madeOf(List<Ref> g, String base) {
    const boxes = {'block', 'frame', 'card', 'wrap', 'row', 'column', 'grid', 'group'};
    final own = base.toLowerCase();
    String? of(Node n) {
      final kinds = <String>[];
      void walk(Node m) {
        if (m.kids.any((k) => k is Run && k.text.trim().isNotEmpty) && !kinds.contains('text')) kinds.add('text');
        for (final k in m.elementKids) {
          if (kinds.length >= 2) return;
          if (k.pseudo != null) continue;
          final r = _role(k);
          if (boxes.contains(r)) {
            walk(k);
          } else if (!kinds.contains(r) && !own.contains(r.toLowerCase())) {
            kinds.add(r);
          }
        }
      }

      walk(n);
      return kinds.isEmpty ? null : kinds.take(2).map(_cap).join();
    }

    final words = {
      for (final r in g)
        if (_refNode[r] case final n?) of(n),
    };
    if (words.length != 1 || words.single == null) return null;
    final w = words.single!;
    return w.length > 24 ? null : w;
  }

  /// What the page's author calls an element: an explicit component name
  /// (JSX/design-tool provenance), else its class or id, else its layer-name.
  /// Not its label, heading or text, which an edit to the words would change.
  String? _stableName(Node n) => _words(n.component?.name) ?? _structName(n) ?? _words(n.name);

  /// An element's first class that says what it is, else its id.
  String? _structName(Node n) {
    for (final c in (n.attrs['class'] ?? '').trim().split(RegExp(r'\s+'))) {
      if (c.isNotEmpty && !_isUtility(c)) {
        if (_words(c) case final w?) return w;
      }
    }
    return _words(n.attrs['id']);
  }

  /// A class name the group's uses share: their layer-names' common
  /// leading words, else the first use's.
  String _common(List<Ref> g) {
    final words = [for (final r in g) RegExp(r'[A-Z][a-z0-9]*|[0-9]+').allMatches(r.hint).map((m) => m[0]!).toList()];
    var n = 0;
    while (n < words.first.length && words.every((w) => w.length > n && w[n] == words.first[n])) {
      n++;
    }
    var out = words.first.take(n).join();
    if (out.isEmpty) {
      // The words they end on, where they begin differently.
      var m = 0;
      while (m < words.first.length &&
          words.every((w) => w.length > m && w[w.length - 1 - m] == words.first[words.first.length - 1 - m])) {
        m++;
      }
      out = words.first.skip(words.first.length - m).join();
    }
    return RegExp(r'^[0-9]').hasMatch(out) ? '' : out;
  }

  /// Widgets nested in one build method: a use of a private widget counts
  /// one.
  int _buildDepth(X x) => switch (x) {
    Ref r => r.call != null ? 1 : _buildDepth(r.body),
    Pick p => p.runs.fold(0, (m, r) => math.max(m, _buildDepth(r.$2))),
    Cond c => _buildDepth(c.item),
    ForX f => _buildDepth(f.body),
    Named nm => _buildDepth(nm.inner),
    ListX l => l.items.fold(0, (m, i) => math.max(m, _buildDepth(i))),
    Fn f => _buildDepth(f.body),
    Sel s => math.max(_buildDepth(s.on), _buildDepth(s.off)),
    Call c =>
      1 +
          [
            for (final e in c.named.entries)
              if (e.key == 'child' || e.key == 'children' || e.value is Fn) e.value,
          ].fold(0, (m, i) => math.max(m, _buildDepth(i))),
    _ => 0,
  };

  /// Safety ceiling on nested widget expressions in any single `build()` method
  /// so pathological 100+ level DOM chains (e.g. deeply nested flex containers)
  /// never exceed Dart's parser nesting limit (`too many nested expressions`),
  /// while leaving all normal UI trees completely untouched.
  void _enforceSafeBuildDepth({int maxDepth = 64}) {
    if (_tree == null) return;
    var exceeds = _buildDepth(_tree!) > maxDepth;
    if (!exceeds) {
      for (final d in _defs) {
        if (_buildDepth(d.body) > maxDepth) {
          exceeds = true;
          break;
        }
      }
    }
    if (!exceeds) return;

    const nonWidgetCalls = {
      'TextSpan',
      'WidgetSpan',
      'TableRow',
      'InlineSpan',
      'BoxDecoration',
      'TextStyle',
      'StrutStyle',
      'EdgeInsets',
      'EdgeInsets.all',
      'EdgeInsets.only',
      'EdgeInsets.symmetric',
      'EdgeInsets.fromLTRB',
      'BoxConstraints',
      'BoxConstraints.tightFor',
      'BorderRadius.circular',
      'BorderRadius.only',
      'BorderRadius.all',
      'Border',
      'Border.all',
      'BorderSide',
      'BoxShadow',
      'Color',
      'LinearGradient',
      'RadialGradient',
      'SweepGradient',
      'Matrix4',
      'Offset',
      'Size',
    };
    final localRefRx = RegExp(r'\bwidget\.|(?<![A-Za-z0-9_.])_[a-z][A-Za-z0-9_]*\b');
    final taken = DartNames(_libraryReservedNames());
    for (final d in _defs) {
      taken.claim(d.name);
    }

    bool isSafeExtractableCall(Call c) {
      if (c is Sel) return false;
      if (_parentDataWidgets.contains(c.name) || nonWidgetCalls.contains(c.name)) return false;
      if (c.name.startsWith('context.') || c.name.contains('(')) return false;
      return c.named.containsKey('child') || c.named.containsKey('children');
    }

    X splitRoot(X root, Map<X, X> activeSubst, Set<String> forbiddenVars) {
      final forbiddenRx = forbiddenVars.isEmpty
          ? null
          : RegExp('\\b(?:${forbiddenVars.map(RegExp.escape).join('|')})\\b');
      var curRoot = root;
      for (var guard = 0; guard < 256; guard++) {
        final depthMemo = Map<X, int>.identity();
        int depthOf(X x) {
          if (depthMemo[x] case final hit?) return hit;
          final int d = switch (x) {
            Ref r => r.call != null ? 1 : depthOf(r.body),
            Pick p => p.runs.fold(0, (m, r) => math.max(m, depthOf(r.$2))),
            Cond c => depthOf(c.item),
            ForX f => depthOf(f.body),
            Named nm => depthOf(nm.inner),
            ListX l => l.items.fold(0, (m, i) => math.max(m, depthOf(i))),
            Fn f => depthOf(f.body),
            Sel s => math.max(depthOf(s.on), depthOf(s.off)),
            Call c =>
              1 +
                  [
                    for (final e in c.named.entries)
                      if (e.key == 'child' || e.key == 'children' || e.value is Fn) e.value,
                  ].fold(0, (m, i) => math.max(m, depthOf(i))),
            _ => 0,
          };
          return depthMemo[x] = d;
        }

        if (depthOf(curRoot) <= maxDepth) break;

        final closedMemo = Map<X, bool>.identity();
        bool isClosed(X x) {
          if (closedMemo[x] case final hit?) return hit;
          if (activeSubst.containsKey(x)) return closedMemo[x] = false;
          bool ok = true;
          switch (x) {
            case Param _ || Tap _:
              ok = false;
            case Lit l:
              if (!l.k) {
                if (localRefRx.hasMatch(l.code)) ok = false;
                if (ok && forbiddenRx != null && forbiddenRx.hasMatch(l.code)) ok = false;
              }
            case Cond c:
              if (localRefRx.hasMatch(c.test) || (forbiddenRx != null && forbiddenRx.hasMatch(c.test))) {
                ok = false;
              } else {
                ok = isClosed(c.item);
              }
            case ForX f:
              if (f.countExpr != null &&
                  (localRefRx.hasMatch(f.countExpr!) || (forbiddenRx != null && forbiddenRx.hasMatch(f.countExpr!)))) {
                ok = false;
              } else {
                ok = (f.data == null || isClosed(f.data!)) && isClosed(f.body);
              }
            case Ref r:
              ok = r.call != null ? isClosed(r.call!) : isClosed(r.body);
            default:
              x.visitChildren((child) {
                if (ok && !isClosed(child)) ok = false;
              });
          }
          return closedMemo[x] = ok;
        }

        // Walk down the deepest branch (without entering `ForX` or multi-param
        // `Fn` closures that bind new locals) to find a closed non-parent-data
        // widget `Call` whose subtree depth sits in `[12, maxDepth - 4]`.
        Call? pickTarget(X x) {
          if (x is Call && isSafeExtractableCall(x)) {
            final d = depthOf(x);
            if (d >= 12 && d <= maxDepth - 4 && isClosed(x)) return x;
          }
          X? deepestChild;
          var bestD = -1;
          void consider(X child) {
            final d = depthOf(child);
            if (d > bestD) {
              bestD = d;
              deepestChild = child;
            }
          }

          switch (x) {
            case Ref r:
              if (r.call == null) consider(r.body);
            case Sel s:
              consider(s.on);
              consider(s.off);
            case Call c:
              for (final e in c.named.entries) {
                if (e.key == 'child' || e.key == 'children') consider(e.value);
              }
            case ListX l:
              l.items.forEach(consider);
            case Pick p:
              for (final (_, v) in p.runs) {
                consider(v);
              }
            case Cond c:
              consider(c.item);
            case Named nm:
              consider(nm.inner);
            case Fn f when f.params.trim() == 'context' || f.params.trim() == '_':
              consider(f.body);
            default:
          }
          if (deepestChild == null || bestD < 12) return null;
          return pickTarget(deepestChild!);
        }

        final target = pickTarget(curRoot);
        if (target == null) break;

        final defName = taken.claim('_Section');
        _defs.add(_Def(defName, const [], target, const {}, const {}));
        final callExpr = Call(defName, ctorConst: target.k);

        final replMemo = Map<X, X>.identity();
        X replaceTarget(X x) {
          if (identical(x, target)) return callExpr;
          if (replMemo[x] case final hit?) return hit;
          if (x is Ref) {
            if (x.call != null) return replMemo[x] = x;
            final nb = replaceTarget(x.body);
            if (!identical(nb, x.body)) x.body = nb;
            return replMemo[x] = x;
          }
          return replMemo[x] = x.mapChildren(replaceTarget);
        }

        curRoot = replaceTarget(curRoot);
      }
      return curRoot;
    }

    _tree = splitRoot(_tree!, const {}, const {});
    for (var i = 0; i < _defs.length; i++) {
      final d = _defs[i];
      if (_buildDepth(d.body) <= maxDepth) continue;
      final forbidden = <String>{
        for (final (p, _) in d.params) p,
        ...d.owners.values,
      };
      d.body = splitRoot(d.body, d.subst, forbidden);
    }
  }

  /// The most nodes a candidate's subtree may come to, spelled out as
  /// [_walk] reads it, for its shape to be compared with others'.
  static const _shapeCap = 2000000;

  /// How many nodes [x] comes to with every Ref spelled out where it
  /// stands, as [_walk] reads it, counted once a node into [memo]; it stops
  /// counting past twice [_shapeCap].
  int _expanded(X x, Expando<int> memo) {
    if (memo[x] case final n?) return n;
    int sum(Iterable<X> xs) => xs.fold(1, (a, k) => math.min(a + _expanded(k, memo), 2 * _shapeCap));
    final n = switch (x) {
      Tok t when t.kind == 'd' || t.kind == 'p' => sum([t.value]),
      Call c => sum([...c.pos, ...c.named.values]),
      ListX l => sum(l.items),
      Named nm => sum([nm.inner]),
      Ref r => sum([r.body]),
      Fn f => sum([f.body]),
      Then t => sum([t.target]),
      Pick p => sum([for (final run in p.runs) run.$2]),
      Cond c => sum([c.item]),
      ForX f => sum([if (f.data != null) f.data!, f.body]),
      RecordX r => sum([for (final (_, v) in r.fields) v]),
      _ => 1,
    };
    return memo[x] = n;
  }

  static final _colorLit = RegExp(r'^Color\(0x[0-9A-Fa-f]{8}\)$');

  /// While [_walk] reads a use: the owners of states it names, in the order
  /// it names them. Two uses that differ in which element owns a state they
  /// read are one widget, the owner a parameter.
  Map<String, int>? _slots;

  /// While [_walk] reads a branch of a [Sel] that is another use's: its
  /// owners of states by this use's names ([Sel.renames]).
  Map<String, String>? _renames;

  /// The parameter an owner of states is, named for its kind of element:
  /// `tab2` is a `tabId`, `e7::after` (`--keys`) an `afterId`.
  static String _ownerParam(String name) {
    final pseudo = RegExp(r'::([a-z-]+)$').firstMatch(name)?[1];
    final base = name.replaceFirst(RegExp(r'::[a-z-]+$'), '');
    final words = [
      if (!RegExp(r'^e\d+$').hasMatch(base)) base.replaceFirst(RegExp(r'\d+$'), ''),
      ?pseudo,
    ].join(' ').replaceAll(RegExp(r'[^A-Za-z0-9]+'), ' ').trim().split(' ').where((w) => w.isNotEmpty).toList();
    final camel = [
      for (final (i, w) in words.indexed)
        i == 0 ? w[0].toLowerCase() + w.substring(1) : w[0].toUpperCase() + w.substring(1),
    ].join();
    return RegExp(r'^[a-z]').hasMatch(camel) ? '${camel}Id' : 'id';
  }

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

  bool _isStateOwner(String name) => _ownerSet.contains(name) || _stateHolders.contains(name);

  /// State-owner names of elements with auto light-dismiss `popover`
  /// (`popover=""`, `popover="auto"`, `popover="hint"`, i.e. anything other than
  /// `popover="manual"`).
  late final Set<String> _autoPopoverOwners = {
    for (final e in _elements)
      if (e.id != null && e.attrs.containsKey('popover'))
        if ((e.attrs['popover'] ?? '').trim().toLowerCase() != 'manual') _so(e.id!),
  };

  /// Whether two shapes have identical auto-vs-manual popover ownership across
  /// their state-owner slots (so `_uniteByAttribute`/`_uniteByComponent` never
  /// merge an auto-dismiss popover with a manual popover).
  bool _samePopoverModeShape(X a, X b) {
    final oa = _ownerOrder[(a, '')] ?? const <String>[];
    final ob = _ownerOrder[(b, '')] ?? const <String>[];
    final aHasAuto = oa.any(_autoPopoverOwners.contains);
    final bHasAuto = ob.any(_autoPopoverOwners.contains);
    if (!aHasAuto && !bHasAuto) return true;
    if (oa.length != ob.length) return false;
    for (var i = 0; i < oa.length; i++) {
      if (_autoPopoverOwners.contains(oa[i]) != _autoPopoverOwners.contains(ob[i])) return false;
    }
    return true;
  }

  /// [code] with each owner of states its strings name as its slot in the
  /// use [_walk] reads, a leaf of [leaves] where the use names it first.
  String _ownedSig(String code, List<_Leaf> leaves) {
    final slots = _slots;
    if (slots == null || !code.contains("'")) return code;
    String slot(String name) {
      final idx = slots.putIfAbsent(name, () {
        leaves.add(
          _Leaf(
            Lit(str(name)),
            'owner:$name',
            'String',
            _ownerParam(name),
            owner: name,
            at: _leafAt(),
            label: _linkLabel(),
          ),
        );
        return slots.length;
      });
      final popTag = _autoPopoverOwners.contains(name) ? '!auto' : '';
      return '⟨$idx$popTag⟩';
    }
    final renames = _renames ?? const {};
    return code.replaceAllMapped(RegExp(r"'([^'\\$]*)'"), (m) {
      final body = m[1]!;
      if (_isStateOwner(body)) return slot(renames[body] ?? body);
      final parts = body.split(' ');
      var hit = false;
      for (var i = 0; i < parts.length; i++) {
        if (ownerOf(parts[i]) case (final name, final at) when _isStateOwner(name)) {
          parts[i] =
              '${parts[i].substring(0, at)}${slot(renames[name] ?? name)}${parts[i].substring(at + name.length)}';
          hit = true;
        }
      }
      return hit ? "'${parts.join(' ')}'" : m[0]!;
    });
  }

  /// The shape of [x] into [sig], and its leaves that may differ between
  /// uses of one widget into [leaves]: text, element ids, pictures, svg
  /// markup and colours.
  /// Whether [_walk] is in what the dark scheme gives.
  bool _darkSide = false;

  /// Names for a parameter of a [role] others take too, the first free one
  /// wins: for where it is in every use (`priceText`), what it paints
  /// (`borderColor`), both, or two places.
  Iterable<String> _paramNames(List<_Leaf> uses, String role) sync* {
    final low = role.toLowerCase();
    final first = uses.first;
    final at = [
      for (final (d, w) in first.at.indexed)
        if (!low.contains(w.toLowerCase()) && uses.every((u) => u.at.length > d && u.at[d] == w)) w,
    ];
    final tail = role == 'text' ? '' : _cap(role);
    final kind = first.kind;
    if (first.label != null &&
        first.label!.isNotEmpty &&
        !low.contains(first.label!.toLowerCase()) &&
        uses.every((u) => u.label == first.label)) {
      yield '${first.label}$tail';
    }
    if (at.isNotEmpty) yield '${at[0]}$tail';
    if (kind != null && !low.contains(kind.toLowerCase()) && uses.every((u) => u.kind == kind)) {
      yield '$kind${_cap(role)}';
      if (at.isNotEmpty) yield '${at[0]}${_cap(kind)}${_cap(role)}';
    }
    if (at.isNotEmpty && role == 'text' && !at[0].toLowerCase().contains('text')) {
      yield '${at[0]}Text';
    }
    if (at.length > 1) yield '${at[1]}${_cap(at[0])}$tail';
    if (at.length > 2) yield '${at[2]}${_cap(at[1])}${_cap(at[0])}$tail';
  }

  /// What a colour at [ctx] paints, where it says more than a colour:
  /// `background`, `border`, `shadow`, the named argument's own word.
  static String? _kindOf(String ctx) {
    final dot = ctx.lastIndexOf('.');
    final key = dot < 0 ? '' : ctx.substring(dot + 1);
    final call = (dot < 0 ? ctx : ctx.substring(0, dot)).toLowerCase();
    if (key.isNotEmpty && !const {'color', 'value', 'text', 'child', 'style'}.contains(key)) return _words(key);
    if (call.contains('border')) return 'border';
    if (call.contains('shadow')) return 'shadow';
    if (call.contains('decoration') || call.contains('coloredbox') || call.contains('container')) return 'background';
    if (call.contains('textstyle')) return 'text';
    if (call.contains('svg') || call.contains('icon')) return 'icon';
    return null;
  }

  /// The elements [_walk] is in, the nearest last.
  final List<Node> _walkIn = [];

  static const _semanticLeafTags = {
    'h1': 'heading', 'h2': 'heading', 'h3': 'heading', 'h4': 'heading', 'h5': 'heading', 'h6': 'heading',
    'figcaption': 'caption', 'strong': 'strong', 'b': 'strong', 'em': 'emphasis', 'i': 'emphasis',
    'code': 'code', 'a': 'link', 'button': 'button', 'p': 'paragraph', 'time': 'time',
    'label': 'label', 'small': 'note', 'blockquote': 'quote', 'dt': 'term', 'dd': 'detail',
    'th': 'header', 'td': 'cell', 'li': 'item', 'summary': 'summary', 'legend': 'legend',
    'img': 'image', 'svg': 'icon', 'cite': 'cite', 'abbr': 'abbr', 'mark': 'mark',
  };

  /// What a leaf's elements are, the nearest first and at most three: what
  /// the page calls each, else its semantic HTML tag or [_role] where that
  /// says more than a box.
  List<String> _leafAt() {
    final out = <String>[];
    for (final n in _walkIn.reversed) {
      final w = _leafWords.putIfAbsent(n, () {
        final role = _role(n);
        final w = _stableName(n) ?? _semanticLeafTags[n.tag] ?? (_boxRoles.contains(role) ? null : role);
        final bare = w?.replaceFirst(RegExp(r'\d+$'), '');
        return bare == null || bare.isEmpty ? null : bare[0].toLowerCase() + bare.substring(1);
      });
      if (w == null || out.contains(w)) continue;
      out.add(w);
      if (out.length == 3) break;
    }
    return out;
  }

  final Map<Node, String?> _leafWords = Map.identity();

  static const _boxRoles = {'block', 'frame', 'row', 'column', 'wrap', 'grid', 'group', 'text', 'spacer'};

  /// Names a widget's parameter may not take (Dart keywords plus all inherited
  /// `Object` / `Diagnosticable` / `DiagnosticableTree` / `Widget` / `State`
  /// members and common h2f local names).
  static const _reservedParams = {
    'activate', 'build', 'canUpdate', 'child', 'children', 'context', 'createElement', 'createState',
    'deactivate', 'debugDescribeChildren', 'debugFillProperties', 'didChangeDependencies', 'didUpdateWidget',
    'dispose', 'hashCode', 'initState', 'key', 'mounted', 'noSuchMethod', 'reassemble', 'runtimeType',
    'setState', 'styles', 'toDiagnosticsNode', 'toString', 'toStringDeep', 'toStringShallow', 'toStringShort',
    'widget', //
    'abstract', 'as', 'assert', 'async', 'await', 'break', 'case', 'catch', 'class', 'const', 'continue',
    'covariant', 'default', 'deferred', 'do', 'dynamic', 'else', 'enum', 'export', 'extends', 'extension',
    'external', 'factory', 'false', 'final', 'finally', 'for', 'function', 'get', 'hide', 'if', 'implements',
    'import', 'in', 'interface', 'is', 'late', 'library', 'mixin', 'new', 'null', 'of', 'on', 'operator',
    'part', 'required', 'rethrow', 'return', 'set', 'show', 'static', 'super', 'switch', 'sync', 'this',
    'throw', 'true', 'try', 'typedef', 'var', 'void', 'while', 'with', 'yield',
  };

  /// Constant accessible label of the nearest `<a>` or `<button>` ancestor for
  /// naming invariant link URL parameters (`liveGalleryHref`, `sourceHref`).
  String? _linkLabel() {
    for (final n in _walkIn.reversed) {
      if (n.tag == 'a' || n.tag == 'button') {
        final raw = _few(_textOf(n));
        if (raw == null) return null;
        final w = _words(raw);
        return w != null && w.isNotEmpty && !RegExp(r'\d+$').hasMatch(w) ? w : null;
      }
    }
    return null;
  }

  static const _numericLeafRoleMap = {
    'FractionallySizedBox.widthFactor': 'widthFactor',
    'FractionallySizedBox.heightFactor': 'heightFactor',
    'SizedBox.width': 'width',
    'SizedBox.height': 'height',
    'Container.width': 'width',
    'Container.height': 'height',
    'Positioned.left': 'left',
    'Positioned.top': 'top',
    'Positioned.right': 'right',
    'Positioned.bottom': 'bottom',
    'Positioned.width': 'width',
    'Positioned.height': 'height',
    'Positioned.leftFraction': 'leftFraction',
    'Positioned.topFraction': 'topFraction',
    'Positioned.rightFraction': 'rightFraction',
    'Positioned.bottomFraction': 'bottomFraction',
    'Positioned.widthFraction': 'widthFraction',
    'Positioned.heightFraction': 'heightFraction',
    'IconSlot.size': 'size',
    'SvgPicture.string.width': 'width',
    'SvgPicture.string.height': 'height',
    'Opacity.opacity': 'opacity',
    'Transform.rotate.angle': 'angle',
    'FlexCell.mainSize': 'mainSize',
    'FlexCell.crossSize': 'crossSize',
    'FlexCell.mainSizeFraction': 'mainSizeFraction',
    'FlexCell.crossSizeFraction': 'crossSizeFraction',
    'TrackCell.width': 'width',
    'TrackCell.height': 'height',
  };

  static const _insetLeafCtx = {
    'Padding.padding',
    'Container.padding',
    'Container.margin',
    'FlexCell.margin',
    'FlexCell.frame',
  };

  void _walk(X x, StringBuffer sig, List<_Leaf> leaves, String ctx, [List<(X, String)>? names]) {
    void leaf(X x, String key, String type, String role, {String? label}) {
      sig.write('¤');
      leaves.add(
        _Leaf(
          x,
          key,
          type,
          _darkSide
              ? (role.isEmpty ? 'darkFlag' : 'dark${role[0].toUpperCase()}${role.substring(1)}')
              : role,
          at: _leafAt(),
          kind: _kindOf(ctx),
          label: label,
        ),
      );
    }

    switch (x) {
      case Tap t:
        // Under sourceShapeOnly, identical no-op taps (`() {}`) are invariant
        // literals rather than per-instance parameters.
        leaf(t, options.sourceShapeOnly ? 'tap:${t.args}' : 'tap:${t.id}:${t.args}', t.type, t.role);
      case Lit l:
        final c = l.code;
        if (_colorLit.hasMatch(c)) {
          leaf(l, c, 'Color', 'color');
        } else if (c.startsWith("'") && (ctx == 'Text' || ctx == 'TextSpan.text' || ctx == 'InlineText')) {
          leaf(l, c, 'String', 'text');
        } else if (c.startsWith("'") && (ctx == 'HtmlTextInput.initialValue' || ctx == 'HtmlTextInput.placeholder')) {
          leaf(l, c, 'String', ctx == 'HtmlTextInput.placeholder' ? 'placeholder' : 'initialValue');
        } else if (c.startsWith("'") && ctx == 'IconSlot') {
          leaf(l, c, 'String', 'icon');
        } else if (CrossScreenFactorer._iconDataRx.hasMatch(c)) {
          leaf(l, c, 'IconData', 'icon');
        } else if (_ownedSig(c, leaves) case final owned when owned != c) {
          sig.write(owned);
        } else if (c.startsWith("'") && (ctx == 'Key' || ctx == 'StateOwner.id')) {
          leaf(l, c, 'String', 'id');
        } else if (c.startsWith("'") && ctx == 'pictures') {
          leaf(l, c, 'String', 'picture');
        } else if (c.startsWith("'") &&
            (ctx == 'HtmlRequest.link.uri' || ctx == 'HtmlRequest.form.uri' || ctx == 'RouteScope.go')) {
          leaf(l, c, 'String', ctx == 'RouteScope.go' ? 'route' : 'href', label: _linkLabel());
        } else if (c.startsWith("'") && ctx == 'HtmlRequest.link.download') {
          leaf(l, c, 'String', 'download', label: _linkLabel());
        } else if (c.startsWith("'") && (ctx == 'HtmlRequest.link.target' || ctx == 'HtmlRequest.form.target')) {
          leaf(l, c, 'String', 'target', label: _linkLabel());
        } else if (c.startsWith("'") && (ctx == 'HtmlLink.label' || ctx == 'Semantics.label')) {
          leaf(l, c, 'String', 'ariaLabel');
        } else if (c.startsWith("'") && (ctx == 'Image.semanticLabel' || ctx == 'SvgPicture.string.semanticsLabel')) {
          leaf(l, c, 'String', 'alt');
        } else if ((ctx == 'Compressible.natural' || ctx == 'Compressible.naturalHeight') &&
            double.tryParse(c) != null) {
          leaf(l, c, 'double', ctx == 'Compressible.natural' ? 'naturalWidth' : 'naturalHeight');
        } else if (double.tryParse(c) != null && _numericLeafRoleMap.containsKey(ctx)) {
          leaf(l, c, 'double', _numericLeafRoleMap[ctx]!);
        } else if (int.tryParse(c) != null && (ctx == 'TableBand.row' || ctx == 'TableSlot.row')) {
          leaf(l, c, 'int', 'row');
        } else if (c == 'EdgeInsets.zero' && _insetLeafCtx.contains(ctx)) {
          leaf(l, '‹0,0,0,0›', 'EdgeInsets', ctx.endsWith('.margin') ? 'margin' : 'padding');
        } else if (ctx == 'StateOwner.localToggle' && (c == 'true' || c == 'false')) {
          leaf(l, c, 'bool', 'initialChecked');
        } else if (ctx == 'SvgPicture.string' && RegExp(r'^_svg\d+$').hasMatch(c)) {
          leaf(l, c, 'String', 'svg');
        } else {
          sig.write(c);
        }
      case Tok t:
        if (t.kind == 'c') {
          leaf(t, t.key, 'Color', 'color');
        } else if (t.kind == 't' && t.key.startsWith('TextStyle(')) {
          leaf(t, t.key, 'TextStyle', 'style');
        } else if (t.kind == 'p' &&
            _insetLeafCtx.contains(ctx) &&
            t.value is Call &&
            _insetSides(t.value as Call) != null &&
            t.value.k) {
          leaf(
            t,
            '‹${_insetSides(t.value as Call)!.join(',')}›',
            'EdgeInsets',
            ctx.endsWith('.margin') ? 'margin' : 'padding',
          );
        } else if (t.kind == 'd' || t.kind == 'p') {
          // A shared decoration or inset is its structure here: the colours
          // in it may differ between uses of one widget.
          _walk(t.value, sig, leaves, ctx, names);
        } else {
          sig
            ..write('T{')
            ..write(t.key)
            ..write('}');
        }
      case Sel s:
        sig.write('?(');
        leaf(s.flag, s.flag.render(false), 'bool', s.attr);
        // The other use's branch with its owners of states named as this
        // use's are.
        void side(X x, bool other) {
          final prev = _renames;
          if (other && s.renames.isNotEmpty) {
            _renames = {...?prev, for (final e in s.renames.entries) e.key: prev?[e.value] ?? e.value};
          }
          _walk(x, sig, leaves, ctx, names);
          _renames = prev;
        }

        side(s.on, s.otherOn);
        sig.write(':');
        side(s.off, !s.otherOn);
        sig.write(')');
      case Call c when c.name == darkScheme:
        // What the dark scheme gives is named for it: `darkColor`.
        sig.write('dark(');
        _walk(c.pos[0], sig, leaves, ctx, names);
        sig.write(':');
        final prev = _darkSide;
        _darkSide = true;
        _walk(c.pos[1], sig, leaves, ctx, names);
        _darkSide = prev;
        sig.write(')');
      case Call c when c.name == paletteColorCall && c.pos.length >= 3:
        // Keep the CSS var key in `pos[0]` opaque (never parameterize it);
        // compare and walk only the light/dark color arms.
        sig.write('pal(');
        _walk(c.pos[1], sig, leaves, ctx, names);
        sig.write(':');
        final prev = _darkSide;
        _darkSide = true;
        _walk(c.pos[2], sig, leaves, ctx, names);
        _darkSide = prev;
        sig.write(')');
      case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') && c.pos.length >= 2 && c.pos.last is MapX:
        final pushed = c.sourceNode is Node;
        if (pushed) _walkIn.add(c.sourceNode! as Node);
        sig
          ..write(c.name)
          ..write('(');
        for (var i = 0; i < c.pos.length; i++) {
          final argCtx = i >= c.pos.length - 2 ? ctx : c.name;
          _walk(c.pos[i], sig, leaves, argCtx, names);
          sig.write(',');
        }
        for (final e in c.named.entries) {
          sig
            ..write(e.key)
            ..write(':');
          _walk(e.value, sig, leaves, '${c.name}.${e.key}', names);
          sig.write(',');
        }
        sig.write(')');
        if (pushed) _walkIn.removeLast();
      case Call c when c.name == 'Size' && ctx == 'SnappedPicture.natural' && c.k:
        leaf(c, _exprKey(c), 'Size', 'naturalSize');
      case Call c when _insetSides(c) != null:
        if (c.k && _insetLeafCtx.contains(ctx)) {
          leaf(c, '‹${_insetSides(c)!.join(',')}›', 'EdgeInsets', ctx.endsWith('.margin') ? 'margin' : 'padding');
        } else {
          // An inset by its sides, whichever constructor writes it: an edit
          // to a side changes its numbers, never its shape.
          sig.write('‹${_insetSides(c)!.join(',')}›');
        }
      case Call c when c.name.isEmpty && c.pos.length == 1 && c.named.isEmpty:
        sig.write('(');
        _walk(c.pos.single, sig, leaves, ctx, names);
        sig.write(')');
      case Call c:
        final pushed = c.sourceNode is Node;
        if (pushed) _walkIn.add(c.sourceNode! as Node);
        final def = _walkDefsByName?[c.name];
        const defScalarTypes = {'String', 'Color', 'TextStyle', 'bool', 'double', 'int', 'Size', 'IconData', 'EdgeInsets'};
        void walkDefArg(X val, String pType, String role) {
          final baseType = pType.endsWith('?') ? pType.substring(0, pType.length - 1) : pType;
          final isLeafVal = val is Lit || val is Tok || (val is Call && val.k && (baseType == 'Color' || baseType == 'TextStyle' || baseType == 'EdgeInsets' || baseType == 'Size'));
          if (defScalarTypes.contains(baseType) && isLeafVal && !(val is Lit && val.code == 'null')) {
            leaf(val, _exprKey(val), pType, role);
          } else {
            _walk(val, sig, leaves, '${c.name}.$role', names);
          }
        }

        sig
          ..write(c.name)
          ..write('(');
        for (final p in c.pos) {
          _walk(p, sig, leaves, c.name, names);
          sig.write(',');
        }
        final defParamTypes = def == null ? null : {for (final p in def.params) p.$1: p.$2};
        for (final e in c.named.entries) {
          sig
            ..write(e.key)
            ..write(':');
          if (def != null && defParamTypes != null && defParamTypes.containsKey(e.key)) {
            if (def.recordFields[e.key] case final fields? when e.value is RecordX) {
              final rx = e.value as RecordX;
              final fieldTypeMap = {for (final f in fields) f.$1: (f.$2, f.$3)};
              sig.write('Rec(');
              for (final (fk, fv) in rx.fields) {
                sig
                  ..write(fk)
                  ..write(':');
                if (fieldTypeMap[fk] case (final ft, final fr)?) {
                  walkDefArg(fv, ft, fr);
                } else {
                  _walk(fv, sig, leaves, '${c.name}.${e.key}.$fk', names);
                }
                sig.write(',');
              }
              sig.write(')');
            } else {
              walkDefArg(e.value, defParamTypes[e.key]!, def.roles[e.key] ?? e.key);
            }
          } else {
            _walk(e.value, sig, leaves, '${c.name}.${e.key}', names);
          }
          sig.write(',');
        }
        sig.write(')');
        if (pushed) _walkIn.removeLast();
      case ListX l:
        sig.write(l is MapX ? '{${l.keys.map((k) => _ownedSig(str(k), leaves)).join('|')}' : '[');
        for (final i in l.items) {
          _walk(i, sig, leaves, ctx, names);
          sig.write(',');
        }
        sig.write(']');
      case Named nm:
        // A comment is not the shape: uses that differ in it are one widget.
        sig.write('//');
        names?.add((nm, nm.name));
        _walk(nm.inner, sig, leaves, ctx, names);
      case Ref r:
        if (_walkDefsByName != null && r.call != null) {
          final n = _refNode[r];
          if (n != null) _walkIn.add(n);
          _walk(r.call!, sig, leaves, ctx, names);
          if (n != null) _walkIn.removeLast();
          return;
        }
        sig.write('R(');
        if (r.name != null) names?.add((r, r.name!));
        final n = _refNode[r];
        if (n != null) _walkIn.add(n);
        _walk(r.body, sig, leaves, ctx, names);
        if (n != null) _walkIn.removeLast();
        sig.write(')');
      case Fn f:
        sig
          ..write('Fn(')
          ..write(f.params)
          ..write(')');
        _walk(f.body, sig, leaves, ctx, names);
      case Then t:
        final targetCtx =
            (t.suffix.startsWith(' * box.maxWidth') || t.suffix.startsWith(' * box.maxHeight'))
                ? '${ctx}Fraction'
                : ctx;
        _walk(t.target, sig, leaves, targetCtx, names);
        sig.write(_ownedSig(t.suffix, leaves));
      case Param p:
        sig.write(p.name);
      case Pick p:
        // Collect leaves across responsive runs so repeated responsive
        // components unify cleanly (verified by the expansion oracle).
        sig.write('P[');
        for (final (from, v) in p.runs) {
          sig.write('$from:');
          _walk(v, sig, leaves, ctx, names);
          sig.write(',');
        }
        sig.write(']');
      case Cond c:
        sig
          ..write('C(')
          ..write(_ownedSig(c.test, leaves))
          ..write(')');
        _walk(c.item, sig, leaves, ctx, names);
      case ForX f:
        sig
          ..write('F(')
          ..write(f.count ?? f.binder)
          ..write(')');
        if (f.data != null) _walk(f.data!, sig, leaves, ctx, names);
        _walk(f.body, sig, leaves, ctx, names);
      case RecordX r:
        sig.write('(');
        for (final (k, v) in r.fields) {
          sig
            ..write(k)
            ..write(':');
          _walk(v, sig, leaves, ctx, names);
          sig.write(',');
        }
        sig.write(')');
    }
  }

  String _renderDataDecl(_DataDecl d, {_StyleSheet? sheet}) {
    if (sheet == null) return d.render();
    final ctx = _StyleSheet._cleanCtx(d.name);
    final rendered = [for (final item in d.items) sheet.rewrite(item, ctx: ctx).render(true)];
    return 'const ${d.name} = <${d.elementType}>[${rendered.join(', ')},];';
  }

  String _renderToneDecl(String name, RecordX rec, {_StyleSheet? sheet}) {
    if (sheet == null) return 'const $name = ${rec.render(true)};';
    final ctx = _StyleSheet._cleanCtx(name);
    return 'const $name = ${sheet.rewrite(rec, ctx: ctx).render(true)};';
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

  /// Splits `readSizeOnceBlock` into `(sizeLocals, body, hoistedLocals)` so the
  /// screen root can place `sizeLocals` at the top of `build` and keep
  /// state-reading hoisted widget locals inside `CssStates(child: Builder(...))`.
  static (List<String>, String, List<String>) _readSizeOnceSplit(List<(String, String)> hoisted, String body) {
    final (all, ret) = readSizeOnceBlock(hoisted, body);
    final nSize = all.length - hoisted.length;
    return (all.sublist(0, nSize), ret, all.sublist(nSize));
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
    final postOrder = <Ref>[];

    void scan(X x) {
      switch (x) {
        case Ref r:
          if (r.call != null) {
            scan(r.call!);
            return;
          }
          if (r.pinned) {
            scan(r.body);
            return;
          }
          final prev = counts[r];
          if (prev != null) {
            counts[r] = prev + 1;
            return; // Stop: don't over-count inner Refs of an already-shared Ref.
          }
          counts[r] = 1;
          scan(r.body);
          postOrder.add(r);
        case Fn _ || ForX _:
          return; // Separate lexical scope (`builder: (context) =>` or loop binder).
        case Call c:
          c.pos.forEach(scan);
          c.named.values.forEach(scan);
        case MapX m:
          m.items.forEach(scan);
        case ListX l:
          l.items.forEach(scan);
        case RecordX r:
          for (final (_, v) in r.fields) {
            scan(v);
          }
        case Named nm:
          scan(nm.inner);
        case Then t:
          scan(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            scan(v);
          }
        case Cond c:
          scan(c.item);
        case Lit _ || Tok _ || Param _ || Tap _:
          return;
      }
    }

    scan(root);
    final shared = [
      for (final r in postOrder)
        if (counts[r]! >= 2 && _widgets(r.body) >= 3) r,
    ];
    final usedNames = Set<String>.from(reserved)..addAll(_reservedParams);

    bool hasSharedRefsInScope(X bodyRoot) {
      final innerCounts = Map<Ref, int>.identity();
      var found = false;
      void scanInner(X x) {
        if (found) return;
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
              if (_widgets(r.body) >= 3) found = true;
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
        if (found) return;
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
      final isWidgetName = (firstCh == 95 && base.length > 1 && base.codeUnitAt(1) >= 65 && base.codeUnitAt(1) <= 90) ||
          (firstCh >= 65 && firstCh <= 90);
      if (!isWidgetName) return false;
      const nonWidgets = {
        'TextStyle', 'BoxDecoration', 'ShapeDecoration', 'OuterShadow', 'InnerShadow',
        'EdgeInsets', 'EdgeInsetsDirectional', 'BorderRadius', 'Border', 'BorderSide', 'Radius',
        'BoxConstraints', 'Color', 'Offset', 'Size', 'Alignment', 'AlignmentDirectional',
        'LinearGradient', 'RadialGradient', 'SweepGradient', 'GradientRotation', 'BoxShadow', 'Shadow',
        'FontFeature', 'FontVariation', 'Duration', 'Cubic', 'Matrix4', 'Rect',
        'HtmlRequest', 'Key', 'ValueKey', '_Sk', 'GlobalKey', 'ObjectKey', 'UniqueKey',
        'TextSpan', 'WidgetSpan', 'InlineFont', 'FaceMetrics', 'TrackSize', 'AutoEdges',
        'SvgTheme', 'SingleActivator', 'Listenable', 'Timing', 'Steps', 'CssState',
        'StateOwner', 'StateToggle', 'CssStates', 'MediaQueryData',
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
      final codeOrder = <String>[];
      final sampleCall = <String, Call>{};

      bool hasUnsafeKey(String code) =>
          code.contains('GlobalKey(') ||
          code.contains('ValueKey(') ||
          code.contains('$_skClassName(') ||
          code.contains('Key(');

      void collect(X x) {
        if (activeSubst.containsKey(x)) return;
        switch (x) {
          case Sel s:
            collect(s.on);
            collect(s.off);
          case Call c:
            if (isHoistableWidgetCall(c)) {
              final code = c.render(false);
              final minLen = c.name.startsWith('_') ? 65 : 110;
              if (code.length >= minLen && !hasUnsafeKey(code)) {
                codeOf[c] = code;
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
              collect(p);
            }
            for (final v in c.named.values) {
              collect(v);
            }
          case MapX m:
            m.items.forEach(collect);
          case ListX l:
            l.items.forEach(collect);
          case Named nm:
            collect(nm.inner);
          case Then t:
            collect(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              collect(v);
            }
          case Cond c:
            collect(c.item);
          case Ref r:
            collect(r.call ?? r.body);
          case Fn _ || ForX _ || Lit _ || Tok _ || Param _ || Tap _ || RecordX _:
            return;
        }
      }

      collect(node);

      // Keep only outer repeated candidates (if a smaller repeated code only occurs
      // strictly inside a larger repeated code, skip it by recounting after
      // stopping at repeated calls).
      final repeated = <String>{
        for (final code in codeOrder)
          if ((codeCounts[code] ?? 0) >= 2) code,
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
            : sheet.rewrite(
                preparedLocal,
                ctx: localCtx.isEmpty ? ctx : localCtx,
                subst: activeSubst,
                owners: owners,
              );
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

  /// Inlines trivial single-use, zero-parameter, stateless private widget
  /// wrappers (<= 3 widget calls, no responsive/state branching) so tiny
  /// 1-line indirections like `HtmlAnchorTarget(child: _ProjectLink())` don't
  /// emit dedicated 8-line classes.
  bool _usesInteractHelper = false;
  bool _usesFocusWithinHelper = false;
  bool _usesFocusStateHelper = false;

  static const _keyframeDriverSource = '''
class _KeyframeDriver extends StatefulWidget {
  const _KeyframeDriver({
    required this.duration,
    this.delay = Duration.zero, // ignore: unused_element_parameter
    this.iterations = -1, // ignore: unused_element_parameter
    this.reverse = false, // ignore: unused_element_parameter
    this.alternate = false, // ignore: unused_element_parameter
    this.paused = false, // ignore: unused_element_parameter
    this.restValue = 0.0, // ignore: unused_element_parameter
    this.child, // ignore: unused_element_parameter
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
  State<_KeyframeDriver> createState() => _KeyframeDriverState();
}

class _KeyframeDriverState extends State<_KeyframeDriver> with SingleTickerProviderStateMixin {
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
  void didUpdateWidget(covariant _KeyframeDriver oldWidget) {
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

  static const _interactHelperSource = '''
class _Interact extends StatefulWidget {
  const _Interact({this.cursor = MouseCursor.defer, required this.builder});

  final MouseCursor cursor;
  final Widget Function(BuildContext context, bool hovered, bool pressed) builder;

  @override
  State<_Interact> createState() => _InteractState();
}

class _InteractState extends State<_Interact> {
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

  static const _focusWithinHelperSource = '''
class _FocusWithin extends StatefulWidget {
  const _FocusWithin({required this.builder});

  final Widget Function(BuildContext context, bool focusWithin) builder;

  @override
  State<_FocusWithin> createState() => _FocusWithinState();
}

class _FocusWithinState extends State<_FocusWithin> {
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

  static const _focusStateHelperSource = '''
class _FocusState extends StatefulWidget {
  const _FocusState({required this.builder});

  final Widget Function(BuildContext context, bool focused, bool focusVisible) builder;

  @override
  State<_FocusState> createState() => _FocusStateState();
}

class _FocusStateState extends State<_FocusState> {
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

  /// Consolidates pure hover/press/focus/focus-visible/focus-within local
  /// [StatefulWidget] slots (from both `_lowerLocalStatefulWidgets` and
  /// `_eliminateCssStates`) into shared `_Interact`, `_FocusWithin`, and
  /// `_FocusState` helpers when >= 2 widgets use them.
  void _collapseHoverPressWidgets() {
    final hpFieldRx = RegExp(r'^_(?:hovered|pressed|focusWithin|focused|focusVisible)(?:[A-Z][a-z]*|\d+)?$');
    final setterRx = RegExp(
      r'^\(_\)\s*=>\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*(true|false)\)$',
    );
    final trackedEnterRx = RegExp(
      r'^\(event\)\s*\{\s*if\s*\(mounted\s*&&\s*(_(?:hoverDevices|pressPointers)(?:[A-Z][a-z]*|\d+)?)\.add\(event\.(?:device|pointer)\)\s*&&\s*\1\.length\s*==\s*1\)\s*\{\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*true\);\s*\}\s*\}$',
    );
    final trackedExitRx = RegExp(
      r'^\(event\)\s*\{\s*if\s*\((_(?:hoverDevices|pressPointers)(?:[A-Z][a-z]*|\d+)?)\.remove\(event\.(?:device|pointer)\)\s*&&\s*\1\.isEmpty\s*&&\s*mounted\)\s*\{\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*false\);\s*\}\s*\}$',
    );
    final fwSetterRx = RegExp(
      r'^\(hasFocus\)\s*(?:=>\s*setState\(\(\)\s*=>\s*(_focusWithin(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus\)|\{\s*setState\(\(\)\s*=>\s*(_focusWithin(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus;\s*\})$',
    );
    final focusOnlyRx = RegExp(
      r'^\(hasFocus\)\s*(?:=>|\{)\s*setState\(\(\)\s*=>\s*(_focused(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus\)\s*;?\s*\}?$',
    );
    final focusVisOnlyRx = RegExp(
      r'^\(hasFocus\)\s*(?:=>|\{)\s*setState\(\(\)\s*=>\s*(_focusVisible(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus\s*&&\s*FocusManager\.instance\.highlightMode\s*==\s*FocusHighlightMode\.traditional\)\s*;?\s*\}?$',
    );
    final focusBothRx = RegExp(
      r'^\(hasFocus\)\s*(?:=>|\{)\s*setState\(\(\)\s*\{\s*(_focused(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus;\s*(_focusVisible(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus\s*&&\s*FocusManager\.instance\.highlightMode\s*==\s*FocusHighlightMode\.traditional;\s*\}\)\s*;?\s*\}?$',
    );

    bool isPureSlot(_LocalStateSlot s) =>
        !s.needsFocusNode && s.toggleAtom == null && (s.hover || s.press || s.focusWithin || s.focus || s.focusVisible);

    bool isPureDisclosure(_LocalDisclosureSlot dis) =>
        !dis.isLate && dis.initialExpr == 'false' && hpFieldRx.hasMatch(dis.fieldName);

    bool isPureDef(_Def d) =>
        d.localGroups.isEmpty &&
        (d.localStates.isNotEmpty || d.localDisclosures.isNotEmpty) &&
        d.localStates.every(isPureSlot) &&
        d.localDisclosures.every(isPureDisclosure);

    final eligible = [for (final d in _defs) if (isPureDef(d)) d];
    if (eligible.length < 3) return;

    String? exactSetterField(X? fn, Set<String> pool, bool expected) {
      if (fn == null) return null;
      final code = fn.render(false).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (setterRx.firstMatch(code) case final m?) {
        final field = m[1]!;
        if ((m[2] == 'true') == expected && pool.contains(field)) return field;
      }
      if ((expected ? trackedEnterRx : trackedExitRx).firstMatch(code) case final m?) {
        final field = m[2]!;
        if (pool.contains(field)) return field;
      }
      return null;
    }

    String? exactFocusWithinField(X? fn, Set<String> pool) {
      if (fn == null) return null;
      final m = fwSetterRx.firstMatch(fn.render(false).trim());
      if (m == null) return null;
      final field = (m[1] ?? m[2])!;
      return pool.contains(field) ? field : null;
    }

    ({String? focused, String? focusVisible})? exactFocusStateFields(
      X? fn,
      Set<String> focusPool,
      Set<String> focusVisPool,
    ) {
      if (fn == null) return null;
      final code = fn.render(false).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (focusBothRx.firstMatch(code) case final m?) {
        final f = m[1]!, fv = m[2]!;
        if (focusPool.contains(f) && focusVisPool.contains(fv)) return (focused: f, focusVisible: fv);
      }
      if (focusVisOnlyRx.firstMatch(code) case final m?) {
        final fv = m[1]!;
        if (focusVisPool.contains(fv)) return (focused: null, focusVisible: fv);
      }
      if (focusOnlyRx.firstMatch(code) case final m?) {
        final f = m[1]!;
        if (focusPool.contains(f)) return (focused: f, focusVisible: null);
      }
      return null;
    }

    bool mentionsField(X x, RegExp rx) {
      switch (x) {
        case Lit l:
          return rx.hasMatch(l.code);
        case Param p:
          return rx.hasMatch(p.name);
        case Ref r:
          return mentionsField(r.call ?? r.body, rx);
        case Sel s:
          return mentionsField(s.flag, rx) || mentionsField(s.on, rx) || mentionsField(s.off, rx);
        case Call c:
          return c.pos.any((e) => mentionsField(e, rx)) || c.named.values.any((e) => mentionsField(e, rx));
        case ListX l:
          return l.items.any((e) => mentionsField(e, rx));
        case Named nm:
          return mentionsField(nm.inner, rx);
        case Fn f:
          return mentionsField(f.body, rx);
        case Then t:
          return mentionsField(t.target, rx) || rx.hasMatch(t.suffix);
        case Pick p:
          return p.runs.any((r) => mentionsField(r.$2, rx));
        case Cond c:
          return rx.hasMatch(c.test) || mentionsField(c.item, rx);
        case ForX f:
          return (f.data != null && mentionsField(f.data!, rx)) || mentionsField(f.body, rx);
        case RecordX r:
          return r.fields.any((f) => mentionsField(f.$2, rx));
        case Tap _ || Tok _:
          return false;
      }
    }

    Ref cloneRef(Ref r, {X? body, Call? call}) => Ref(
      body ?? r.body,
      hint: r.hint,
      forced: r.forced,
      name: r.name,
      id: r.id,
      extractable: r.extractable,
      pinned: r.pinned,
      paintBoundary: r.paintBoundary,
    )..call = call ?? r.call;

    X renameRegex(X x, List<(RegExp, String)> replacements, Set<X> protected) {
      if (protected.contains(x)) return x;
      String ren(String s) {
        var out = s;
        for (final (rx, to) in replacements) {
          out = out.replaceAll(rx, to);
        }
        if (out != s && out.contains(r'${')) {
          out = _simplifyInterpolationBraces(out);
        }
        return out;
      }

      switch (x) {
        case Lit l:
          final r = ren(l.code);
          return r == l.code ? l : Lit(r, k: l.k);
        case Param p:
          final r = ren(p.name);
          return r == p.name ? p : Param(r);
        case Ref r:
          if (r.call != null) {
            final nc = renameRegex(r.call!, replacements, protected) as Call;
            return identical(nc, r.call) ? r : cloneRef(r, call: nc);
          } else {
            final nb = renameRegex(r.body, replacements, protected);
            return identical(nb, r.body) ? r : cloneRef(r, body: nb);
          }
        case Sel s:
          final nf = renameRegex(s.flag, replacements, protected);
          final no = renameRegex(s.on, replacements, protected);
          final noff = renameRegex(s.off, replacements, protected);
          if (identical(nf, s.flag) && identical(no, s.on) && identical(noff, s.off)) return s;
          return Sel(s.attr, nf, no, noff, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = renameRegex(p, replacements, protected);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = renameRegex(e.value, replacements, protected);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          return diff ? c.rebuild(pos: pos, named: named) : c;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = renameRegex(i, replacements, protected);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? l.rebuild(items) : l;
        case Named nm:
          final ni = renameRegex(nm.inner, replacements, protected);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = renameRegex(f.body, replacements, protected);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = renameRegex(t.target, replacements, protected);
          final ns = ren(t.suffix);
          return identical(nt, t.target) && ns == t.suffix ? t : Then(nt, ns);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = renameRegex(v, replacements, protected);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final nt = ren(c.test);
          final ni = renameRegex(c.item, replacements, protected);
          return nt == c.test && identical(ni, c.item)
              ? c
              : c.withParts(nt, ni, disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
        case ForX f:
          final nd = f.data == null ? null : renameRegex(f.data!, replacements, protected);
          final nb = renameRegex(f.body, replacements, protected);
          if (identical(nd, f.data) && identical(nb, f.body)) return f;
          return f.withParts(nd, nb);
        case RecordX r:
          var diff = false;
          final fields = [
            for (final (k, v) in r.fields)
              () {
                final nv = renameRegex(v, replacements, protected);
                if (!identical(nv, v)) diff = true;
                return (k, nv);
              }(),
          ];
          return diff ? RecordX(fields) : r;
        case Tap _ || Tok _:
          return x;
      }
    }

    final reserved = <String>{
      for (final d in _defs) ...[d.name, if (d.isStateful) '${d.name}State'],
      screenClass,
      '_${screenClass}State',
    };
    final canInteract = !reserved.contains('_Interact') && !reserved.contains('_InteractState');
    final canFocusWithin = !reserved.contains('_FocusWithin') && !reserved.contains('_FocusWithinState');
    final canFocusState = !reserved.contains('_FocusState') && !reserved.contains('_FocusStateState');
    if (!canInteract && !canFocusWithin && !canFocusState) return;

    // Stage collapsed bodies so we only emit each helper when >= 2 defs use it.
    final staged = <(_Def def, X body, bool usesInteract, bool usesFocusWithin, bool usesFocusState)>[];
    for (final d in eligible) {
      final protected = Set<X>.identity()..addAll(d.subst.keys);
      final paramNames = {for (final p in d.params) p.$1};
      final hoverFields = <String>{
        for (final s in d.localStates)
          if (s.hover) s.hoverField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_hovered')) dis.fieldName,
      };
      final pressFields = <String>{
        for (final s in d.localStates)
          if (s.press) s.pressField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_pressed')) dis.fieldName,
      };
      final fwFields = <String>{
        for (final s in d.localStates)
          if (s.focusWithin) s.focusWithinField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_focusWithin')) dis.fieldName,
      };
      final focusFields = <String>{
        for (final s in d.localStates)
          if (s.focus) s.focusField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_focused')) dis.fieldName,
      };
      final focusVisFields = <String>{
        for (final s in d.localStates)
          if (s.focusVisible) s.focusVisibleField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_focusVisible')) dis.fieldName,
      };
      if ((hoverFields.isNotEmpty || pressFields.isNotEmpty) && !canInteract) continue;
      if (fwFields.isNotEmpty && !canFocusWithin) continue;
      if ((focusFields.isNotEmpty || focusVisFields.isNotEmpty) && !canFocusState) continue;
      final allFields = {...hoverFields, ...pressFields, ...fwFields, ...focusFields, ...focusVisFields};
      if (allFields.any((f) => paramNames.contains(f.substring(1)))) continue;

      final matchedFields = <String>{};
      var defUsesInteract = false;
      var defUsesFocusWithin = false;
      var defUsesFocusState = false;

      Call buildInteract({required X? cursor, String? hField, String? pField, required X inner}) {
        defUsesInteract = true;
        var curCursor = cursor;
        var curInner = inner;
        while (curInner is Call &&
            curInner.name == 'MouseRegion' &&
            curInner.named['key'] == null &&
            curInner.named['onEnter'] == null &&
            curInner.named['onExit'] == null &&
            curInner.named['onHover'] == null &&
            curInner.named['cursor'] != null &&
            curInner.named['child'] != null &&
            (curCursor == null || _same(curCursor, curInner.named['cursor']!))) {
          curCursor ??= curInner.named['cursor'];
          curInner = curInner.named['child']!;
        }
        final reps = <(RegExp, String)>[
          if (hField != null) (RegExp('\\b${RegExp.escape(hField)}\\b'), hField.substring(1)),
          if (pField != null) (RegExp('\\b${RegExp.escape(pField)}\\b'), pField.substring(1)),
        ];
        final renamed = renameRegex(curInner, reps, protected);
        final hParam = hField == null ? '_' : hField.substring(1);
        final pParam = pField == null ? '_' : pField.substring(1);
        final hUsed = hField != null && mentionsField(renamed, RegExp('\\b${RegExp.escape(hParam)}\\b'));
        final pUsed = pField != null && mentionsField(renamed, RegExp('\\b${RegExp.escape(pParam)}\\b'));
        return Call(
          '_Interact',
          named: {
            'cursor': curCursor,
            'builder': Fn('context, ${hUsed ? hParam : '_'}, ${pUsed ? pParam : '_'}', renamed),
          },
          ctorConst: false,
        );
      }

      Call buildFocusWithin({required String fwField, required X inner}) {
        defUsesFocusWithin = true;
        final fwParam = fwField.substring(1);
        final renamed = renameRegex(inner, [(RegExp('\\b${RegExp.escape(fwField)}\\b'), fwParam)], protected);
        final fwUsed = mentionsField(renamed, RegExp('\\b${RegExp.escape(fwParam)}\\b'));
        return Call(
          '_FocusWithin',
          named: {
            'builder': Fn('context, ${fwUsed ? fwParam : '_'}', renamed),
          },
          ctorConst: false,
        );
      }

      Call buildFocusState({String? fField, String? fvField, required X inner}) {
        defUsesFocusState = true;
        final reps = <(RegExp, String)>[
          if (fField != null) (RegExp('\\b${RegExp.escape(fField)}\\b'), fField.substring(1)),
          if (fvField != null) (RegExp('\\b${RegExp.escape(fvField)}\\b'), fvField.substring(1)),
        ];
        final renamed = renameRegex(inner, reps, protected);
        final fParam = fField == null ? '_' : fField.substring(1);
        final fvParam = fvField == null ? '_' : fvField.substring(1);
        final fUsed = fField != null && mentionsField(renamed, RegExp('\\b${RegExp.escape(fParam)}\\b'));
        final fvUsed = fvField != null && mentionsField(renamed, RegExp('\\b${RegExp.escape(fvParam)}\\b'));
        return Call(
          '_FocusState',
          named: {
            'builder': Fn('context, ${fUsed ? fParam : '_'}, ${fvUsed ? fvParam : '_'}', renamed),
          },
          ctorConst: false,
        );
      }

      X rewrite(X x) {
        if (protected.contains(x)) return x;
        // First check Focus / MouseRegion / Listener wrapper pairs before recursing on inner,
        // recursing on the unwrapped inner subtree so nested slots use distinct names.
        if (x is Call && x.named['key'] == null) {
          if (x.name == 'Focus' &&
              x.named['focusNode'] == null &&
              x.named['autofocus'] == null &&
              x.named['onKeyEvent'] == null) {
            final inner = x.named['child'];
            if (inner != null) {
              if (_same(x.named['canRequestFocus'], const Lit('false')) &&
                  _same(x.named['skipTraversal'], const Lit('true'))) {
                final fwf = exactFocusWithinField(x.named['onFocusChange'], fwFields);
                if (fwf != null) {
                  matchedFields.add(fwf);
                  return buildFocusWithin(fwField: fwf, inner: rewrite(inner));
                }
              } else if (x.named['canRequestFocus'] == null && x.named['skipTraversal'] == null) {
                final fs = exactFocusStateFields(x.named['onFocusChange'], focusFields, focusVisFields);
                if (fs != null) {
                  if (fs.focused != null) matchedFields.add(fs.focused!);
                  if (fs.focusVisible != null) matchedFields.add(fs.focusVisible!);
                  return buildFocusState(fField: fs.focused, fvField: fs.focusVisible, inner: rewrite(inner));
                }
              }
            }
          }
          if (x.name == 'MouseRegion' && x.named['onHover'] == null) {
            final hf = exactSetterField(x.named['onEnter'], hoverFields, true);
            if (hf != null && exactSetterField(x.named['onExit'], hoverFields, false) == hf) {
              var inner = x.named['child'];
              if (inner != null) {
                var peeled = inner;
                while (peeled is Ref && peeled.call == null) {
                  peeled = peeled.body;
                }
                String? pf;
                if (peeled is Call && peeled.name == 'Listener' && peeled.named['key'] == null) {
                  final cand = exactSetterField(peeled.named['onPointerDown'], pressFields, true);
                  if (cand != null &&
                      exactSetterField(peeled.named['onPointerUp'], pressFields, false) == cand &&
                      (peeled.named['onPointerCancel'] == null ||
                          exactSetterField(peeled.named['onPointerCancel'], pressFields, false) == cand) &&
                      peeled.named['child'] != null) {
                    pf = cand;
                    inner = peeled.named['child']!;
                  }
                }
                matchedFields.add(hf);
                if (pf != null) matchedFields.add(pf);
                final cursor = x.named['cursor'] == null ? null : rewrite(x.named['cursor']!);
                return buildInteract(cursor: cursor, hField: hf, pField: pf, inner: rewrite(inner));
              }
            }
          }
          if (x.name == 'Listener') {
            final pf = exactSetterField(x.named['onPointerDown'], pressFields, true);
            if (pf != null &&
                exactSetterField(x.named['onPointerUp'], pressFields, false) == pf &&
                (x.named['onPointerCancel'] == null ||
                    exactSetterField(x.named['onPointerCancel'], pressFields, false) == pf)) {
              var inner = x.named['child'];
              if (inner != null) {
                var peeled = inner;
                while (peeled is Ref && peeled.call == null) {
                  peeled = peeled.body;
                }
                String? hf;
                X? cursor;
                if (peeled is Call &&
                    peeled.name == 'MouseRegion' &&
                    peeled.named['key'] == null &&
                    peeled.named['onHover'] == null) {
                  final cand = exactSetterField(peeled.named['onEnter'], hoverFields, true);
                  if (cand != null &&
                      exactSetterField(peeled.named['onExit'], hoverFields, false) == cand &&
                      peeled.named['child'] != null) {
                    hf = cand;
                    cursor = peeled.named['cursor'] == null ? null : rewrite(peeled.named['cursor']!);
                    inner = peeled.named['child']!;
                  }
                }
                matchedFields.add(pf);
                if (hf != null) matchedFields.add(hf);
                return buildInteract(cursor: cursor, hField: hf, pField: pf, inner: rewrite(inner));
              }
            }
          }
        }
        switch (x) {
          case Ref r:
            if (r.call != null) return r;
            final nb = rewrite(r.body);
            return identical(nb, r.body) ? r : cloneRef(r, body: nb);
          case Sel sel:
            final no = rewrite(sel.on), noff = rewrite(sel.off);
            return identical(no, sel.on) && identical(noff, sel.off)
                ? sel
                : Sel(sel.attr, sel.flag, no, noff, renames: sel.renames, otherOn: sel.otherOn);
          case Call c:
            var diff = false;
            final pos = [
              for (final p in c.pos)
                () {
                  final np = rewrite(p);
                  if (!identical(np, p)) diff = true;
                  return np;
                }(),
            ];
            final named = <String, X>{};
            for (final e in c.named.entries) {
              final nv = rewrite(e.value);
              if (!identical(nv, e.value)) diff = true;
              named[e.key] = nv;
            }
            return diff ? c.rebuild(pos: pos, named: named) : c;
          case ListX l:
            var diff = false;
            final items = [
              for (final i in l.items)
                () {
                  final ni = rewrite(i);
                  if (!identical(ni, i)) diff = true;
                  return ni;
                }(),
            ];
            return diff ? l.rebuild(items) : l;
          case Pick p:
            var diff = false;
            final runs = [
              for (final (bp, v) in p.runs)
                () {
                  final nv = rewrite(v);
                  if (!identical(nv, v)) diff = true;
                  return (bp, nv);
                }(),
            ];
            return diff ? Pick(runs, p.tokens) : p;
          case Cond c:
            final ni = rewrite(c.item);
            return identical(ni, c.item) ? c : c.withItem(ni);
          case Fn f:
            final nb = rewrite(f.body);
            return identical(nb, f.body) ? f : Fn(f.params, nb);
          case Named nm:
            final ni = rewrite(nm.inner);
            return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case Lit _ || Param _ || Tap _ || Tok _ || Then _ || ForX _ || RecordX _:
            return x;
        }
      }

      var next = rewrite(d.body);
      if (matchedFields.length != allFields.length) continue;
      final trackedFields = {
        for (final s in d.localStates) ...[
          if (s.hover) s.hoverDevicesField,
          if (s.press) s.pressPointersField,
        ],
      };
      if (allFields.any((f) => mentionsField(next, RegExp('\\b${RegExp.escape(f)}\\b')))) continue;
      if (trackedFields.any((f) => mentionsField(next, RegExp('\\b${RegExp.escape(f)}\\b')))) continue;
      if (d.params.isNotEmpty) {
        final stripWidget = [
          for (final p in d.params) (RegExp('\\bwidget\\.${RegExp.escape(p.$1)}\\b'), p.$1),
        ];
        next = renameRegex(next, stripWidget, protected);
      }
      if (mentionsField(next, RegExp(r'\bwidget\.')) || mentionsField(next, RegExp(r'\bsetState\s*\('))) continue;
      staged.add((d, next, defUsesInteract, defUsesFocusWithin, defUsesFocusState));
    }
    final interactCount = staged.where((e) => e.$3).length;
    final fwCount = staged.where((e) => e.$4).length;
    final fsCount = staged.where((e) => e.$5).length;
    for (final (d, next, uI, uF, uS) in staged) {
      if (uI && interactCount < 3) continue;
      if (uF && fwCount < 2) continue;
      if (uS && fsCount < 2) continue;
      d.body = next;
      d.localStates.clear();
      d.localDisclosures.clear();
      if (uI) _usesInteractHelper = true;
      if (uF) _usesFocusWithinHelper = true;
      if (uS) _usesFocusStateHelper = true;
    }
  }

  /// Factors paired light/dark conditional branches across all `Sel` chains:
  ///   `(context.isDark && P) ? darkVal : P ? lightVal : rest`
  ///   -> `P ? darkScheme(lightVal, darkVal) : rest`
  /// so `_StyleSheet` hoists a single theme-aware style instead of emitting
  /// duplicated dark/light branches and declarations.
  void _factorDarkStateBranches() {
    final protected = Set<X>.identity();
    for (final d in _defs) {
      protected.addAll(d.subst.keys);
    }

    String stripOuterParens(String s) {
      var cur = s.trim();
      while (cur.startsWith('(') && cur.endsWith(')')) {
        var depth = 0, wraps = true;
        for (var i = 0; i < cur.length; i++) {
          final ch = cur[i];
          if (ch == '(') {
            depth++;
          } else if (ch == ')') {
            depth--;
            if (depth == 0 && i < cur.length - 1) {
              wraps = false;
              break;
            }
          }
        }
        if (!wraps) break;
        cur = cur.substring(1, cur.length - 1).trim();
      }
      return cur;
    }

    String? flagCode(X flag, Map<X, X> subst, {required bool isStateful}) {
      final eff = subst[flag] ?? flag;
      return switch (eff) {
        Param p => isStateful && subst.containsKey(flag) ? 'widget.${p.name}' : p.name,
        Lit l => l.code,
        _ => null,
      };
    }

    X walk(X x, Map<X, X> subst, {required bool isStateful}) {
      if (protected.contains(x)) return x;
      switch (x) {
        case Sel s when s.renames.isEmpty && !s.otherOn && flagCode(s.flag, subst, isStateful: isStateful) != null:
          final branches = <(String attr, X flagNode, String cond, X val)>[];
          X cur = s;
          while (cur is Sel && !protected.contains(cur) && cur.renames.isEmpty && !cur.otherOn) {
            final fc = flagCode(cur.flag, subst, isStateful: isStateful);
            if (fc == null) break;
            branches.add((cur.attr, cur.flag, fc, walk(cur.on, subst, isStateful: isStateful)));
            cur = cur.off;
          }
          var base = walk(cur, subst, isStateful: isStateful);
          var changed = false;
          var factored = true;
          while (factored) {
            factored = false;
            for (var i = 0; i < branches.length && !factored; i++) {
              final maxK = (branches.length - i) ~/ 2;
              for (var k = maxK; k >= 1; k--) {
                var match = true;
                for (var r = 0; r < k; r++) {
                  final stripped = _PureStates._stripDarkConjunct(branches[i + r].$3);
                  if (stripped == null ||
                      stripOuterParens(stripped) != stripOuterParens(branches[i + k + r].$3)) {
                    match = false;
                    break;
                  }
                }
                if (!match) continue;
                for (var r = 0; r < k; r++) {
                  final attr = branches[i + k + r].$1;
                  final baseFlag = branches[i + k + r].$2;
                  final baseCond = branches[i + k + r].$3;
                  final darkVal = branches[i + r].$4;
                  final lightVal = branches[i + k + r].$4;
                  branches[i + r] = (attr, baseFlag, baseCond, _dark(lightVal, darkVal));
                }
                branches.removeRange(i + k, i + 2 * k);
                factored = true;
                changed = true;
                break;
              }
            }
          }
          if (branches.isNotEmpty && stripOuterParens(branches.last.$3) == darkScheme) {
            base = _dark(base, branches.removeLast().$4);
            changed = true;
          }
          if (!changed) {
            final no = walk(s.on, subst, isStateful: isStateful), noff = walk(s.off, subst, isStateful: isStateful);
            return identical(no, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, s.flag, no, noff, renames: s.renames, otherOn: s.otherOn);
          }
          var out = base;
          for (var i = branches.length - 1; i >= 0; i--) {
            final (attr, flagNode, _, val) = branches[i];
            out = Sel(attr, flagNode, val, out);
          }
          return out;
        case Sel s:
          final no = walk(s.on, subst, isStateful: isStateful), noff = walk(s.off, subst, isStateful: isStateful);
          return identical(no, s.on) && identical(noff, s.off)
              ? s
              : Sel(s.attr, s.flag, no, noff, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = walk(p, subst, isStateful: isStateful);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = walk(e.value, subst, isStateful: isStateful);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          return diff ? c.rebuild(pos: pos, named: named) : c;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = walk(i, subst, isStateful: isStateful);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? l.rebuild(items) : l;
        case Named nm:
          final ni = walk(nm.inner, subst, isStateful: isStateful);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = walk(f.body, subst, isStateful: isStateful);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target, subst, isStateful: isStateful);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = walk(v, subst, isStateful: isStateful);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = walk(c.item, subst, isStateful: isStateful);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case Ref r:
          if (r.call == null) r.body = walk(r.body, subst, isStateful: isStateful);
          return r;
        default:
          return x;
      }
    }

    if (_tree != null) _tree = walk(_tree!, const {}, isStateful: false);
    for (final d in _defs) {
      d.body = walk(d.body, d.subst, isStateful: d.isStateful);
    }
  }

  /// Converts any `ForX(binder, data, body)` whose `body` no longer references
  /// `binder` (e.g. after stateful/pure-state passes drop all per-item id params)
  /// into `ForX.repeat(count, body)` and prunes now-unused `_dataDecls`.
  void _simplifyDeadLoops() {
    if (_tree == null) return;
    final dataByName = {for (final dd in _dataDecls) dd.name: dd};
    bool usesBinder(X node, String binder) {
      final rx = RegExp('\\b${RegExp.escape(binder)}\\b');
      bool walk(X x) => switch (x) {
        Lit l => rx.hasMatch(l.code),
        Param p => rx.hasMatch(p.name),
        Ref r => walk(r.call ?? r.body),
        Sel s => walk(s.flag) || walk(s.on) || walk(s.off),
        Call c => c.pos.any(walk) || c.named.values.any(walk),
        ListX l => l.items.any(walk),
        Named nm => walk(nm.inner),
        Fn fn => walk(fn.body),
        Then t => walk(t.target) || rx.hasMatch(t.suffix),
        Pick p => p.runs.any((r) => walk(r.$2)),
        Cond c => rx.hasMatch(c.test) || walk(c.item),
        ForX fx => (fx.data != null && walk(fx.data!)) || (fx.binder != binder && walk(fx.body)),
        RecordX r => r.fields.any((f) => walk(f.$2)),
        Tap _ || Tok _ => false,
      };
      return walk(node);
    }

    var changed = false;
    final memo = Map<X, X>.identity();
    X rewrite(X x) {
      if (memo[x] case final hit?) return hit;
      final X out;
      switch (x) {
        case Ref r:
          if (r.call != null) {
            final nc = rewrite(r.call!);
            if (!identical(nc, r.call) && nc is Call) r.call = nc;
            out = r;
          } else {
            final nb = rewrite(r.body);
            out = identical(nb, r.body) ? r : _withBody(r, nb);
          }
        case ForX f:
          final nb = rewrite(f.body);
          final nd = f.data == null ? null : rewrite(f.data!);
          if (f.count == null && f.countExpr == null && !usesBinder(nb, f.binder)) {
            if (nd is TypedListX) {
              changed = true;
              out = ForX.repeat(nd.items.length, nb);
              break;
            }
            if (nd is Lit) {
              final dd = dataByName[nd.code];
              if (dd != null) {
                changed = true;
                out = ForX.repeat(dd.items.length, nb);
                break;
              }
            }
          }
          out = identical(nb, f.body) && identical(nd, f.data) ? f : f.withParts(nd, nb);
        case Sel s:
          final nf = rewrite(s.flag), na = rewrite(s.on), nb = rewrite(s.off);
          out = identical(nf, s.flag) && identical(na, s.on) && identical(nb, s.off)
              ? s
              : Sel(s.attr, nf, na, nb, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = rewrite(p);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = rewrite(e.value);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          out = diff ? c.rebuild(pos: pos, named: named) : c;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = rewrite(i);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          out = diff ? l.rebuild(items) : l;
        case Named nm:
          final ni = rewrite(nm.inner);
          out = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn fn:
          final nb = rewrite(fn.body);
          out = identical(nb, fn.body) ? fn : Fn(fn.params, nb);
        case Then t:
          final nt = rewrite(t.target);
          out = identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (w, v) in p.runs)
              () {
                final nv = rewrite(v);
                if (!identical(nv, v)) diff = true;
                return (w, nv);
              }(),
          ];
          out = diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = rewrite(c.item);
          out = identical(ni, c.item) ? c : c.withItem(ni);
        case RecordX r:
          var diff = false;
          final fields = [
            for (final (k, v) in r.fields)
              () {
                final nv = rewrite(v);
                if (!identical(nv, v)) diff = true;
                return (k, nv);
              }(),
          ];
          out = diff ? RecordX(fields) : r;
        case Lit _ || Param _ || Tap _ || Tok _:
          out = x;
      }
      return memo[x] = out;
    }

    _tree = rewrite(_tree!);
    for (final d in _defs) {
      d.body = rewrite(d.body);
    }
    if (changed && _dataDecls.isNotEmpty) {
      final used = <String>{};
      final seen = Set<X>.identity();
      void collect(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Lit l when dataByName.containsKey(l.code):
            used.add(l.code);
          case Ref r:
            collect(r.call ?? r.body);
          case Sel s:
            collect(s.flag);
            collect(s.on);
            collect(s.off);
          case Call c:
            for (final p in c.pos) {
              collect(p);
            }
            for (final v in c.named.values) {
              collect(v);
            }
          case ListX l:
            for (final i in l.items) {
              collect(i);
            }
          case Named nm:
            collect(nm.inner);
          case Fn fn:
            collect(fn.body);
          case Then t:
            collect(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              collect(v);
            }
          case Cond c:
            collect(c.item);
          case ForX fx:
            if (fx.data != null) collect(fx.data!);
            collect(fx.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              collect(v);
            }
          case Lit _ || Param _ || Tap _ || Tok _:
            break;
        }
      }

      collect(_tree!);
      for (final d in _defs) {
        collect(d.body);
      }
      _dataDecls.removeWhere((dd) => !used.contains(dd.name));
    }
  }

  void _inlineTrivialSingleUseDefs() {
    if (_defs.isEmpty || _tree == null) return;
    const valueCallNames = {
      'EdgeInsets', 'EdgeInsetsDirectional', 'BorderRadius', 'Radius', 'Border', 'BorderSide',
      'BoxConstraints', 'BoxDecoration', 'TextStyle', 'Color', 'Offset', 'Size', 'Alignment',
      'LinearGradient', 'RadialGradient', 'SweepGradient', 'GradientRotation', 'BoxShadow', 'Shadow', 'FontFeature',
      'FontVariation', 'Duration', 'Cubic', 'HtmlRequest', 'Key', 'TextSpan', 'SvgTheme',
    };
    bool isValueCall(String name) => valueCallNames.contains(name.split('.').first);

    var changed = true;
    while (changed) {
      changed = false;
      final defNameSet = {for (final d in _defs) d.name};
      final useCount = <String, int>{};
      final sharedSameScopeDefs = <String>{};
      final usedInRoot = <String>{};
      final singleCall = <String, Call>{};
      final singleCallOwner = <String, _Def?>{};
      void countUses(X root, {bool inRoot = false, _Def? owner}) {
        // Track `(node, enclosingFn)` so a shared `Ref` rendered in two
        // DIFFERENT `Fn` scopes (e.g. one inside a `LayoutBuilder` and one
        // outside) is counted as 2 uses (never inlined + duplicated!), while a
        // shared `Ref` rendered twice in the SAME `Fn` scope is counted once
        // and tagged in `sharedSameScopeDefs` so only `Pick`-free small widgets
        // (which `code.dart` hoists into one `final` local) can inline.
        final seenInScope = <Fn?, Set<X>>{};
        void walk(X x, {bool inLoop = false, Fn? scope}) {
          final scopeSet = seenInScope.putIfAbsent(scope, Set<X>.identity);
          if (!inLoop && !scopeSet.add(x)) {
            if (x is Ref && x.call != null && defNameSet.contains(x.call!.name)) {
              sharedSameScopeDefs.add(x.call!.name);
            }
            return;
          }
          switch (x) {
            case Ref r:
              walk(r.call ?? r.body, inLoop: inLoop, scope: scope);
            case Sel s:
              walk(s.flag, inLoop: inLoop, scope: scope);
              walk(s.on, inLoop: inLoop, scope: scope);
              walk(s.off, inLoop: inLoop, scope: scope);
            case Call c:
              if (defNameSet.contains(c.name)) {
                useCount[c.name] = (useCount[c.name] ?? 0) + (inLoop ? 2 : 1);
                if (useCount[c.name] == 1) {
                  singleCall[c.name] = c;
                  singleCallOwner[c.name] = owner;
                }
                if (inRoot) usedInRoot.add(c.name);
              }
              for (final p in c.pos) {
                walk(p, inLoop: inLoop, scope: scope);
              }
              for (final v in c.named.values) {
                walk(v, inLoop: inLoop, scope: scope);
              }
            case ListX l:
              for (final i in l.items) {
                walk(i, inLoop: inLoop, scope: scope);
              }
            case Named nm:
              walk(nm.inner, inLoop: inLoop, scope: scope);
            case Fn f:
              walk(f.body, inLoop: inLoop, scope: f);
            case Then t:
              walk(t.target, inLoop: inLoop, scope: scope);
            case Pick p:
              for (final (_, v) in p.runs) {
                walk(v, inLoop: inLoop, scope: scope);
              }
            case Cond c:
              walk(c.item, inLoop: inLoop, scope: scope);
            case ForX f:
              if (f.data != null) walk(f.data!, inLoop: inLoop, scope: scope);
              walk(f.body, inLoop: true, scope: scope);
            case RecordX r:
              for (final (_, v) in r.fields) {
                walk(v, inLoop: inLoop, scope: scope);
              }
            case Lit _ || Param _ || Tap _ || Tok _:
          }
        }

        walk(root);
      }

      countUses(_tree!, inRoot: true);
      for (final d in _defs) {
        countUses(d.body, owner: d);
      }
      for (final ad in _animWidgetDefs) {
        if (!ad.usesBuilder) countUses(ad.builderBody);
      }

      X? resolveParamPath(String path, Call call) {
        final parts = path.split('.');
        var cur = call.named[parts.first];
        if (cur == null) return null;
        for (var idx = 1; idx < parts.length; idx++) {
          if (cur is! RecordX) return null;
          X? next;
          for (final (k, v) in cur.fields) {
            if (k == parts[idx]) {
              next = v;
              break;
            }
          }
          if (next == null) return null;
          cur = next;
        }
        return cur;
      }

      final toInline = <String, _Def>{};
      for (final d in _defs) {
        if (d.isStateful || d.owners.isNotEmpty || d.silent.isNotEmpty) continue;
        if (options.sourceShapeOnly && d.recordFields.isNotEmpty && d.sources.any(_hasSourceName)) continue;
        if (d.params.any((p) => p.$2 == 'bool')) continue;
        if (useCount[d.name] != 1) continue;
        final callSite = singleCall[d.name];
        if (callSite == null) continue;
        if (d.params.isNotEmpty) {
          if (callSite.pos.isNotEmpty ||
              !d.params.every((p) => p.$2.endsWith('?') || callSite.named.containsKey(p.$1))) {
            continue;
          }
        }
        final paramNames = {for (final p in d.params) p.$1};
        final paramRx = paramNames.isEmpty
            ? null
            : RegExp('\\b(?:${paramNames.map(RegExp.escape).join('|')})\\b');
        final substParamUseCount = <String, int>{};
        final isRecordForward = d.recordFields.isNotEmpty && singleCallOwner[d.name] != null;
        final maxWidgets = isRecordForward ? 36 : (d.doc == null ? 24 : 18);
        var widgetCalls = 0;
        var ok = true;
        var usesStateScope = false;
        final seen = Set<X>.identity();
        void inspect(X x) {
          if (!ok) return;
          if (d.subst.containsKey(x)) {
            final sub = d.subst[x]!;
            final String? pPath;
            final bool nonNullBang;
            if (sub is Param) {
              pPath = sub.name;
              nonNullBang = false;
            } else if (sub is Then && sub.suffix == '!' && sub.target is Param) {
              pPath = (sub.target as Param).name;
              nonNullBang = true;
            } else {
              ok = false;
              return;
            }
            final resolved = resolveParamPath(pPath, callSite);
            if (resolved == null || (nonNullBang && resolved is Lit && resolved.code == 'null')) {
              ok = false;
              return;
            }
            substParamUseCount[pPath] = (substParamUseCount[pPath] ?? 0) + 1;
            return;
          }
          if (!seen.add(x)) return;
          switch (x) {
            case Ref r:
              inspect(r.call ?? r.body);
            case ForX _:
              ok = false;
            case Pick p:
              if (sharedSameScopeDefs.contains(d.name)) {
                ok = false;
                return;
              }
              for (final (_, v) in p.runs) {
                inspect(v);
              }
            case Sel s:
              inspect(s.flag);
              inspect(s.on);
              inspect(s.off);
            case Cond c:
              if (c.test.contains('StateScope.of(')) usesStateScope = true;
              if (paramRx != null && paramRx.hasMatch(c.test)) ok = false;
              inspect(c.item);
            case Lit l:
              if (l.code.contains('StateScope.of(')) usesStateScope = true;
              if (paramRx != null && paramRx.hasMatch(l.code)) ok = false;
            case Param p:
              if (p.name.contains('StateScope.of(')) usesStateScope = true;
              if (paramRx != null && paramRx.hasMatch(p.name)) ok = false;
            case Call c:
              if (c.name.contains('StateScope.of')) usesStateScope = true;
              if (c.name == 'StateOwner' || c.name == 'CssStates' || c.name == 'Builder') {
                ok = false;
                return;
              }
              if (!isValueCall(c.name)) {
                widgetCalls++;
                if (widgetCalls > maxWidgets) {
                  ok = false;
                  return;
                }
              }
              c.pos.forEach(inspect);
              c.named.values.forEach(inspect);
            case ListX l:
              l.items.forEach(inspect);
            case Named nm:
              inspect(nm.inner);
            case Fn f:
              inspect(f.body);
            case Then t:
              if (t.suffix.contains('StateScope.of(')) usesStateScope = true;
              if (paramRx != null && paramRx.hasMatch(t.suffix)) ok = false;
              inspect(t.target);
            case RecordX r:
              for (final (_, v) in r.fields) {
                inspect(v);
              }
            case Tap _ || Tok _:
          }
        }

        inspect(d.body);
        if (ok && substParamUseCount.isNotEmpty) {
          final ownerSubst = singleCallOwner[d.name]?.subst;
          for (final entry in substParamUseCount.entries) {
            if (entry.value <= 1) continue;
            final arg = resolveParamPath(entry.key, callSite);
            if (arg == null ||
                (arg is! Lit && arg is! Param && !(ownerSubst != null && ownerSubst.containsKey(arg)))) {
              ok = false;
              break;
            }
          }
        }
        if (usesStateScope && usedInRoot.contains(d.name)) ok = false;
        if (ok && widgetCalls > 0) toInline[d.name] = d;
      }
      if (toInline.isEmpty) break;

      X instantiateDef(_Def target, Call call) {
        if (target.subst.isEmpty) return target.body;
        X sub(X x) {
          if (target.subst.containsKey(x)) {
            final mapped = target.subst[x]!;
            final String? pPath = mapped is Param
                ? mapped.name
                : (mapped is Then && mapped.suffix == '!' && mapped.target is Param
                      ? (mapped.target as Param).name
                      : null);
            if (pPath != null) {
              final resolved = resolveParamPath(pPath, call);
              if (resolved != null) return resolved;
            }
            return mapped;
          }
          return switch (x) {
            Ref r => r.call != null
                ? (Ref(
                    r.body,
                    hint: r.hint,
                    forced: r.forced,
                    name: r.name,
                    id: r.id,
                    extractable: r.extractable,
                    pinned: r.pinned,
                    paintBoundary: r.paintBoundary,
                  )..call = sub(r.call!) as Call)
                : Ref(
                    sub(r.body),
                    hint: r.hint,
                    forced: r.forced,
                    name: r.name,
                    id: r.id,
                    extractable: r.extractable,
                    pinned: r.pinned,
                    paintBoundary: r.paintBoundary,
                  ),
            Sel s => Sel(s.attr, sub(s.flag), sub(s.on), sub(s.off), renames: s.renames, otherOn: s.otherOn),
            Call c => c.rebuild(
              pos: [for (final p in c.pos) sub(p)],
              named: {for (final e in c.named.entries) e.key: sub(e.value)},
            ),
            ListX l => l.rebuild([for (final i in l.items) sub(i)]),
            Named nm => Named(nm.name, sub(nm.inner)),
            Fn f => Fn(f.params, sub(f.body)),
            Then t => Then(sub(t.target), t.suffix),
            Pick p => Pick([for (final (w, v) in p.runs) (w, sub(v))], p.tokens),
            Cond c => c.withItem(sub(c.item)),
            ForX f => f.withParts(f.data == null ? null : sub(f.data!), sub(f.body)),
            RecordX r => RecordX([for (final (k, v) in r.fields) (k, sub(v))]),
            _ => x,
          };
        }

        return sub(target.body);
      }

      // Avoid cascading an inline target into another target in the same pass.
      final inlined = <String>{};
      final parentSubst = Set<X>.identity();
      for (final d in _defs) {
        parentSubst.addAll(d.subst.keys);
      }
      X replace(X x) {
        if (parentSubst.contains(x)) return x;
        return switch (x) {
          Ref r when r.call != null && toInline.containsKey(r.call!.name) => () {
            final target = toInline[r.call!.name]!;
            final call = r.call!;
            inlined.add(target.name);
            r.call = null;
            r.body = instantiateDef(target, call);
            return r;
          }(),
          Ref r => () {
            if (r.call != null) {
              r.call = replace(r.call!) as Call;
            } else {
              r.body = replace(r.body);
            }
            return r;
          }(),
          Sel s => Sel(s.attr, replace(s.flag), replace(s.on), replace(s.off), renames: s.renames, otherOn: s.otherOn),
          Call c when toInline.containsKey(c.name) => () {
            final target = toInline[c.name]!;
            inlined.add(target.name);
            return instantiateDef(target, c);
          }(),
          Call c => c.rebuild(
            pos: [for (final p in c.pos) replace(p)],
            named: {for (final e in c.named.entries) e.key: replace(e.value)},
          ),
          ListX l => l.rebuild([for (final i in l.items) replace(i)]),
          Named nm => Named(nm.name, replace(nm.inner)),
          Fn f => Fn(f.params, replace(f.body)),
          Then t => Then(replace(t.target), t.suffix),
          Pick p => Pick([for (final (w, v) in p.runs) (w, replace(v))], p.tokens),
          Cond c => c.withItem(replace(c.item)),
          ForX f => f.withParts(f.data == null ? null : replace(f.data!), replace(f.body)),
          RecordX r => RecordX([for (final (k, v) in r.fields) (k, replace(v))]),
          _ => x,
        };
      }
      // Only substitute into non-inline defs and root first so chained targets resolve cleanly across passes.
      _tree = replace(_tree!);
      for (final d in _defs) {
        if (!toInline.containsKey(d.name)) {
          d.body = replace(d.body);
        }
      }
      for (final ad in _animWidgetDefs) {
        if (!ad.usesBuilder) {
          ad.builderBody = replace(ad.builderBody);
        }
      }
      if (inlined.isEmpty) break;
      _defs.removeWhere((d) => inlined.contains(d.name));
      changed = true;
    }
  }

  /// Final post-extraction widget cleanup sweep:
  /// 1) Unwraps nested `ListenableBuilder`s subscribing only to listenables
  ///    already active in an enclosing `ListenableBuilder` of the same widget.
  /// 2) Merges adjacent `MouseRegion -> MouseRegion` wrappers and drops
  ///    cursor-only `MouseRegion(cursor: click)` directly wrapping `HtmlLink`.
  /// 3) Bottom-up `Container` fusion peeling un-extracted inline `Ref`s while
  ///    preserving AST object identity for `subst`-keyed parameter nodes.
  void _fuseContainersFinal() {
    final protected = Set<X>.identity();
    for (final d in _defs) {
      protected.addAll(d.subst.keys);
    }

    Set<String>? listenableLeaves(X? x) {
      if (x == null) return null;
      if (x is Call && x.name == 'Listenable.merge' && x.pos.length == 1 && x.named.isEmpty) {
        final list = x.pos.single;
        if (list is ListX) {
          final out = <String>{};
          for (final item in list.items) {
            final sub = listenableLeaves(item);
            if (sub == null) return null;
            out.addAll(sub);
          }
          return out.isEmpty ? null : out;
        }
        return null;
      }
      final rendered = x.render(false).trim();
      return rendered.isEmpty ? null : {rendered};
    }

    X walk(X x, Set<String> activeListenables) {
      if (protected.contains(x)) return x;
      switch (x) {
        case Sel s:
          final on = walk(s.on, activeListenables), off = walk(s.off, activeListenables);
          if (identical(on, s.on) && identical(off, s.off)) return s;
          return Sel(s.attr, s.flag, on, off, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          // 1) Deduplicate nested ListenableBuilder subscribing to already-active listenables.
          if (c.name == 'ListenableBuilder' &&
              c.pos.isEmpty &&
              c.named['key'] == null &&
              c.named['child'] == null &&
              c.named['builder'] is Fn) {
            final fn = c.named['builder']! as Fn;
            final leaves = listenableLeaves(c.named['listenable']);
            if (leaves != null && fn.params.contains(',') && !protected.contains(fn) && !protected.contains(fn.body)) {
              if (leaves.every(activeListenables.contains)) {
                return walk(fn.body, activeListenables);
              }
              final remaining = [for (final l in leaves) if (!activeListenables.contains(l)) l];
              final trimmedListenable = remaining.length < leaves.length
                  ? (remaining.length == 1
                        ? Lit(remaining.single, k: false)
                        : Call('Listenable.merge', pos: [ListX([for (final l in remaining) Lit(l, k: false)])], ctorConst: false))
                  : c.named['listenable']!;
              final nextActive = {...activeListenables, ...leaves};
              final nb = walk(fn.body, nextActive);
              if (identical(nb, fn.body) && identical(trimmedListenable, c.named['listenable'])) return c;
              return Call(
                c.name,
                named: {...c.named, 'listenable': trimmedListenable, 'builder': Fn(fn.params, nb)},
                ctorConst: c.ctorConst,
              )..why = c.why;
            }
          }
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = walk(p, activeListenables);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          final baseCall = c.name.contains('<') ? c.name.substring(0, c.name.indexOf('<')) : c.name;
          final preservesListenables = const {
            '_Interact',
            '_FocusWithin',
            '_FocusState',
            'LayoutBuilder',
            'TweenAnimationBuilder',
            'AnimatedBuilder',
            'Builder',
          }.contains(baseCall);
          for (final e in c.named.entries) {
            final v = e.value;
            final nv = (e.key == 'builder' && preservesListenables && v is Fn && !protected.contains(v))
                ? () {
                    final nb = walk(v.body, activeListenables);
                    return identical(nb, v.body) ? v : Fn(v.params, nb);
                  }()
                : walk(v, activeListenables);
            if (!identical(nv, v)) diff = true;
            named[e.key] = nv;
          }
          var cur = diff ? c.rebuild(pos: pos, named: named) : c;
          final rawChild = cur.named['child'];
          if (rawChild != null && !protected.contains(rawChild)) {
            var peeled = rawChild;
            while (peeled is Ref && peeled.call == null) {
              peeled = peeled.body;
            }
            if (!protected.contains(peeled)) {
              // 2) Merge adjacent MouseRegion -> MouseRegion or drop cursor-only MouseRegion over HtmlLink.
              if (cur.name == 'MouseRegion' && cur.pos.isEmpty && cur.named['key'] == null && peeled is Call) {
                if (peeled.name == 'HtmlLink' &&
                    cur.named['onEnter'] == null &&
                    cur.named['onExit'] == null &&
                    cur.named['onHover'] == null &&
                    cur.named['hitTestBehavior'] == null &&
                    _same(cur.named['cursor'], const Lit('SystemMouseCursors.click'))) {
                  return peeled;
                }
                if (peeled.name == 'MouseRegion' &&
                    peeled.pos.isEmpty &&
                    peeled.named['key'] == null &&
                    cur.named['hitTestBehavior'] == null &&
                    peeled.named['hitTestBehavior'] == null &&
                    !(cur.named['onEnter'] != null && peeled.named['onEnter'] != null) &&
                    !(cur.named['onExit'] != null && peeled.named['onExit'] != null) &&
                    !(cur.named['onHover'] != null && peeled.named['onHover'] != null) &&
                    (cur.named['opaque'] == null ||
                        peeled.named['opaque'] == null ||
                        _same(cur.named['opaque'], peeled.named['opaque']))) {
                  final merged = <String, X>{
                    if (peeled.named['cursor'] != null)
                      'cursor': peeled.named['cursor']!
                    else if (cur.named['cursor'] != null)
                      'cursor': cur.named['cursor']!,
                    if (cur.named['opaque'] != null)
                      'opaque': cur.named['opaque']!
                    else if (peeled.named['opaque'] != null)
                      'opaque': peeled.named['opaque']!,
                    if (cur.named['onEnter'] != null)
                      'onEnter': cur.named['onEnter']!
                    else if (peeled.named['onEnter'] != null)
                      'onEnter': peeled.named['onEnter']!,
                    if (cur.named['onExit'] != null)
                      'onExit': cur.named['onExit']!
                    else if (peeled.named['onExit'] != null)
                      'onExit': peeled.named['onExit']!,
                    if (cur.named['onHover'] != null)
                      'onHover': cur.named['onHover']!
                    else if (peeled.named['onHover'] != null)
                      'onHover': peeled.named['onHover']!,
                    if (peeled.named['child'] != null) 'child': peeled.named['child']!,
                  };
                  cur = Call('MouseRegion', named: merged, ctorConst: cur.ctorConst && peeled.ctorConst)
                    ..why = cur.why ?? peeled.why;
                }
              }
              // 2b) Collapse redundant nested IntrinsicWidth/IntrinsicHeight wrappers,
              // redundant IntrinsicWidth around naturally content-wide Text, and
              // redundant IntrinsicWidth/IntrinsicHeight around fixed finite-size
              // SvgPicture.string (directly or through pure RenderProxyBox wrappers).
              if ((cur.name == 'IntrinsicWidth' || cur.name == 'IntrinsicHeight') &&
                  cur.pos.isEmpty &&
                  cur.named['key'] == null &&
                  cur.named.keys.every((k) => k == 'child') &&
                  peeled is Call &&
                  peeled.named['key'] == null) {
                if (peeled.name == cur.name && peeled.pos.isEmpty && peeled.named.keys.every((k) => k == 'child')) {
                  return peeled;
                }
                if (cur.name == 'IntrinsicWidth' && (peeled.name == 'Text' || peeled.name == 'Text.rich')) {
                  return peeled;
                }
                if (_isFixedSizeSvgThroughProxy(peeled)) {
                  return peeled;
                }
              }
              // 2c) Fuse redundant back-to-back ClipRect / ClipRRect wrappers
              // (when no custom clipper is attached).
              if ((cur.name == 'ClipRect' || cur.name == 'ClipRRect') &&
                  cur.pos.isEmpty &&
                  cur.named['clipper'] == null &&
                  peeled is Call &&
                  peeled.pos.isEmpty &&
                  peeled.named['key'] == null &&
                  peeled.named['clipper'] == null &&
                  (peeled.name == 'ClipRect' || peeled.name == 'ClipRRect')) {
                if (cur.name == 'ClipRect' && cur.named['key'] == null && _isUnconditionalClip(peeled)) {
                  return peeled;
                }
                if (peeled.name == 'ClipRect' && peeled.named['child'] != null && _isUnconditionalClip(cur)) {
                  cur = Call(
                    cur.name,
                    named: {...cur.named, 'child': peeled.named['child']!},
                    ctorConst: cur.ctorConst,
                  )..why = cur.why ?? peeled.why;
                }
              }
              // 2d) Collapse `SizedBox(width: W, height: H, child: ClipRect(child: Container(width: W, height: H, ..., child: ClipRect/ClipRRect(...))))`
              // when the outer box has identical fixed dimensions and no extra paint/key.
              if (cur.name == 'SizedBox' &&
                  cur.pos.isEmpty &&
                  cur.named['key'] == null &&
                  cur.named['width'] != null &&
                  cur.named['height'] != null &&
                  cur.named.keys.every((k) => k == 'width' || k == 'height' || k == 'child') &&
                  peeled is Call &&
                  peeled.name == 'ClipRect' &&
                  peeled.pos.isEmpty &&
                  peeled.named['key'] == null &&
                  peeled.named['clipper'] == null &&
                  peeled.named['child'] != null) {
                var box2 = peeled.named['child']!;
                while (box2 is Ref && box2.call == null) {
                  box2 = box2.body;
                }
                if (box2 is Call &&
                    box2.name == 'Container' &&
                    box2.pos.isEmpty &&
                    box2.named['margin'] == null &&
                    box2.named['transform'] == null &&
                    box2.named['width'] != null &&
                    box2.named['height'] != null &&
                    _same(cur.named['width']!, box2.named['width']!) &&
                    _same(cur.named['height']!, box2.named['height']!)) {
                  // Read-only probe through extracted Refs and DefaultTextStyle wrappers
                  // to detect when the Container's body already starts with a ClipRect/ClipRRect.
                  var innerClip = box2.named['child'];
                  for (var hops = 0; hops < 4; hops++) {
                    if (innerClip is Ref) {
                      innerClip = innerClip.body;
                    } else if (innerClip is Call &&
                        (innerClip.name == 'DefaultTextStyle' || innerClip.name == 'DefaultTextStyle.merge') &&
                        innerClip.named['child'] != null) {
                      innerClip = innerClip.named['child'];
                    } else {
                      break;
                    }
                  }
                  if (innerClip is Call &&
                      (innerClip.name == 'ClipRect' || innerClip.name == 'ClipRRect') &&
                      innerClip.named['clipper'] == null &&
                      _isUnconditionalClip(innerClip)) {
                    return box2;
                  }
                }
              }
              // 2e) Collapse duplicate nested ColoredBox(C) -> ColoredBox(C) and
              // ColoredBox(C) -> ClipRect -> ColoredBox(C) chains (pure proxy boxes
              // sharing identical layout bounds).
              if (cur.name == 'ColoredBox' &&
                  cur.pos.isEmpty &&
                  cur.named['key'] == null &&
                  cur.named['color'] != null &&
                  cur.named.keys.every((k) => k == 'color' || k == 'child') &&
                  peeled is Call &&
                  peeled.pos.isEmpty &&
                  peeled.named['key'] == null) {
                if (peeled.name == 'ColoredBox' &&
                    peeled.named['color'] != null &&
                    _same(cur.named['color']!, peeled.named['color']!) &&
                    peeled.named['child'] != null) {
                  cur = Call('ColoredBox', named: {'color': cur.named['color']!, 'child': peeled.named['child']!}, ctorConst: cur.ctorConst)
                    ..why = cur.why ?? peeled.why;
                } else if (peeled.name == 'ClipRect' &&
                    peeled.named['clipper'] == null &&
                    peeled.named['child'] != null) {
                  var innerBox = peeled.named['child']!;
                  while (innerBox is Ref && innerBox.call == null) {
                    innerBox = innerBox.body;
                  }
                  if (innerBox is Call &&
                      innerBox.name == 'ColoredBox' &&
                      innerBox.pos.isEmpty &&
                      innerBox.named['key'] == null &&
                      innerBox.named['color'] != null &&
                      _same(cur.named['color']!, innerBox.named['color']!) &&
                      innerBox.named['child'] != null) {
                    var innerClip = innerBox.named['child']!;
                    while (innerClip is Ref && innerClip.call == null) {
                      innerClip = innerClip.body;
                    }
                    final nextChild = (innerClip is Call &&
                            (innerClip.name == 'ClipRect' || innerClip.name == 'ClipRRect') &&
                            innerClip.pos.isEmpty &&
                            innerClip.named['key'] == null &&
                            innerClip.named['clipper'] == null &&
                            _isUnconditionalClip(innerClip))
                        ? innerClip
                        : Call('ClipRect', named: {...peeled.named, 'child': innerBox.named['child']!}, ctorConst: peeled.ctorConst);
                    cur = Call('ColoredBox', named: {'color': cur.named['color']!, 'child': nextChild}, ctorConst: cur.ctorConst)
                      ..why = cur.why ?? peeled.why;
                  }
                }
              }
              // 2f) Normalize `Padding(padding: Sel(f, p, zero), child: Sel(f, a, SizedBox(height: H, child: b)))`
              // into `Container(height: Sel(f, null, H), padding: Sel(f, p, zero), child: Sel(f, a, b))`
              // so `<details open>` matches `<details>` identically.
              if (cur.name == 'Padding' &&
                  cur.pos.isEmpty &&
                  cur.named['key'] == null &&
                  cur.named['padding'] is Sel &&
                  peeled is Sel) {
                final pSel = cur.named['padding']! as Sel;
                final cSel = peeled;
                if (pSel.renames.isEmpty &&
                    cSel.renames.isEmpty &&
                    pSel.flag.render(false) == cSel.flag.render(false)) {
                  bool isZeroInsets(X v) => v is Lit && v.code == 'EdgeInsets.zero';
                  (X height, X inner)? heightOnlyBox(X v) {
                    var n = v;
                    while (n is Ref && n.call == null) {
                      n = n.body;
                    }
                    if (n is Call &&
                        n.name == 'SizedBox' &&
                        n.pos.isEmpty &&
                        n.named['key'] == null &&
                        n.named['width'] == null &&
                        n.named['height'] != null &&
                        n.named['child'] != null &&
                        n.named.keys.every((k) => k == 'height' || k == 'child')) {
                      return (n.named['height']!, n.named['child']!);
                    }
                    return null;
                  }

                  if (isZeroInsets(pSel.off)) {
                    if (heightOnlyBox(cSel.off) case (final hOff, final innerOff)?) {
                      cur = Call(
                        'Container',
                        named: {
                          'height': Sel('', pSel.flag, const Lit('null'), hOff),
                          'padding': pSel,
                          'child': Sel('', cSel.flag, cSel.on, innerOff),
                        },
                        ctorConst: false,
                      )..why = cur.why;
                    }
                  } else if (isZeroInsets(pSel.on)) {
                    if (heightOnlyBox(cSel.on) case (final hOn, final innerOn)?) {
                      cur = Call(
                        'Container',
                        named: {
                          'height': Sel('', pSel.flag, hOn, const Lit('null')),
                          'padding': pSel,
                          'child': Sel('', cSel.flag, innerOn, cSel.off),
                        },
                        ctorConst: false,
                      )..why = cur.why;
                    }
                  }
                }
              }
              // 3) Bottom-up Container fusion.
              for (var step = 0; step < 3; step++) {
                final next = _fuseContainer(cur, peelInlineRefs: true);
                if (identical(next, cur)) break;
                cur = next;
              }
            }
          }
          return cur;
        case MapX m:
          var diff = false;
          final items = [
            for (final i in m.items)
              () {
                final ni = walk(i, activeListenables);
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
                final ni = walk(i, activeListenables);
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
                final ni = walk(i, activeListenables);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? ListX(items) : l;
        case Named nm:
          final ni = walk(nm.inner, activeListenables);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = walk(f.body, const {});
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target, activeListenables);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = walk(v, activeListenables);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = walk(c.item, activeListenables);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case ForX f:
          final nd = f.data == null ? null : walk(f.data!, activeListenables);
          final nb = walk(f.body, activeListenables);
          return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
        case Ref r:
          if (r.call == null) {
            r.body = walk(r.body, activeListenables);
          }
          return r;
        default:
          return x;
      }
    }

    if (_tree != null) _tree = walk(_tree!, const {});
    for (final d in _defs) {
      d.body = walk(d.body, const {});
    }
  }

  /// Collapses degenerate `Sel` nodes (`a == b` or constant flag) and 1-run
  /// `Pick` nodes across the lowered AST, then trims any local `StatefulWidget`
  /// state fields (and their write-only `Focus`/`MouseRegion`/`Listener`
  /// wrappers) that are never read after lowering.
  void _pruneDegenerateSelsAndDeadLocalStates() {
    X pruneTree(X root, Map<X, X> subst, Set<X> silent, Map<String, String> owners) {
      final prevSubst = X.subst, prevSilent = X.silent, prevOwners = X.owners;
      X.subst = subst;
      X.silent = silent;
      X.owners = owners;
      try {
        X walk(X x) {
          if (subst.containsKey(x)) return x;
          switch (x) {
            case Sel s:
              final nf = walk(s.flag);
              final non = walk(s.on);
              final noff = walk(s.off);
              if (s.renames.isEmpty) {
                final fCode = nf.render(false);
                if (fCode == 'true') return non;
                if (fCode == 'false') return noff;
                if (non.render(false) == noff.render(false)) return noff;
                if (nf is Param || nf is Lit) {
                  final negM = RegExp(
                    r"^([A-Za-z_][A-Za-z0-9_.]*(?:\.of\(context\))?[A-Za-z0-9_.]*)\s*!=\s*(-?\d+|'[^']*'|[A-Za-z_][A-Za-z0-9_.]*)$",
                  ).firstMatch(fCode.trim());
                  if (negM != null) {
                    return Sel(
                      s.attr,
                      Param('${negM[1]!} == ${negM[2]!}'),
                      noff,
                      non,
                      renames: s.renames,
                      otherOn: s.otherOn,
                    );
                  }
                }
              }
              return identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                  ? s
                  : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
            case Pick p:
              if (p.runs.length == 1) return walk(p.runs.single.$2);
              var diff = false;
              final runs = [
                for (final (bp, v) in p.runs)
                  () {
                    final nv = walk(v);
                    if (!identical(nv, v)) diff = true;
                    return (bp, nv);
                  }(),
              ];
              return diff ? Pick(runs, p.tokens) : p;
            case Call c:
              var diff = false;
              final pos = [
                for (final p in c.pos)
                  () {
                    final np = walk(p);
                    if (!identical(np, p)) diff = true;
                    return np;
                  }(),
              ];
              final named = <String, X>{};
              for (final e in c.named.entries) {
                final nv = walk(e.value);
                if (!identical(nv, e.value)) diff = true;
                named[e.key] = nv;
              }
              if (c.name == 'Stack' && named['children'] is ListX && !subst.containsKey(named['children'])) {
                final kids = (named['children']! as ListX).items;
                bool isDeadShrink(X item) {
                  if (subst.containsKey(item)) return false;
                  var cur = item;
                  if (cur is Cond) cur = cur.item;
                  while (cur is Ref && cur.call == null) {
                    cur = cur.body;
                  }
                  return cur is Call && cur.name == 'SizedBox.shrink' && cur.pos.isEmpty && cur.named.isEmpty;
                }

                bool isUnconditionalNonPositioned(X item) {
                  if (item is Cond || item is ForX || item is Pick || item is Sel) return false;
                  var cur = item;
                  while ((cur is Ref && cur.call == null) || cur is Named) {
                    cur = cur is Ref ? cur.body : (cur as Named).inner;
                  }
                  if (cur is Ref && cur.call != null) return false;
                  if (cur is Call &&
                      (cur.name == 'Positioned' ||
                          cur.name == 'Positioned.fill' ||
                          cur.name == 'Positioned.directional' ||
                          cur.name == 'Positioned.fromRect' ||
                          cur.name == 'Positioned.fromRelativeRect')) {
                    return false;
                  }
                  if (cur is Call && cur.name == 'SizedBox.shrink' && cur.pos.isEmpty && cur.named.isEmpty) return false;
                  return true;
                }

                var activeKids = kids;
                if (activeKids.length >= 2 && isDeadShrink(activeKids.last)) {
                  var trimEnd = activeKids.length;
                  while (trimEnd > 0 && isDeadShrink(activeKids[trimEnd - 1])) {
                    trimEnd--;
                  }
                  final hasBaseFlow = [
                    for (var idx = 0; idx < trimEnd; idx++) activeKids[idx],
                  ].any(isUnconditionalNonPositioned);
                  if (hasBaseFlow && trimEnd < activeKids.length) {
                    activeKids = activeKids.sublist(0, trimEnd);
                    named['children'] = ListX(activeKids);
                    diff = true;
                  }
                }
                if (activeKids.length == 1 &&
                    !subst.containsKey(activeKids.single) &&
                    isUnconditionalNonPositioned(activeKids.single) &&
                    c.pos.isEmpty &&
                    named['key'] == null &&
                    named['alignment'] == null &&
                    named['textDirection'] == null &&
                    (named['clipBehavior'] == null ||
                        (named['clipBehavior'] is Lit &&
                            const {'.none', 'Clip.none'}.contains((named['clipBehavior']! as Lit).code))) &&
                    named['fit'] is Lit &&
                    const {'.passthrough', 'StackFit.passthrough'}.contains((named['fit']! as Lit).code)) {
                  return activeKids.single;
                }
              }
              return diff ? c.rebuild(pos: pos, named: named) : c;
            case MapX m:
              var diff = false;
              final items = [
                for (final i in m.items)
                  () {
                    final ni = walk(i);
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
                    final ni = walk(i);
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
                    final ni = walk(i);
                    if (!identical(ni, i)) diff = true;
                    return ni;
                  }(),
              ];
              return diff ? ListX(items) : l;
            case Named nm:
              final ni = walk(nm.inner);
              return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
            case Fn f:
              final nb = walk(f.body);
              return identical(nb, f.body) ? f : Fn(f.params, nb);
            case Then t:
              final nt = walk(t.target);
              return identical(nt, t.target) ? t : Then(nt, t.suffix);
            case Cond c:
              final ni = walk(c.item);
              return identical(ni, c.item) ? c : c.withItem(ni);
            case ForX f:
              final nd = f.data == null ? null : walk(f.data!);
              final nb = walk(f.body);
              return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
            case RecordX r:
              var diff = false;
              final fields = [
                for (final (k, v) in r.fields)
                  () {
                    final nv = walk(v);
                    if (!identical(nv, v)) diff = true;
                    return (k, nv);
                  }(),
              ];
              return diff ? RecordX(fields) : r;
            case Ref r:
              if (r.call == null) {
                r.body = walk(r.body);
              }
              return r;
            default:
              return x;
          }
        }
        return walk(root);
      } finally {
        X.subst = prevSubst;
        X.silent = prevSilent;
        X.owners = prevOwners;
      }
    }

    if (_tree != null) _tree = pruneTree(_tree!, const {}, const {}, const {});
    for (final d in _defs) {
      d.body = pruneTree(d.body, d.subst, d.silent, d.owners);
    }

    // Trim unused local pointer/focus state fields and their dead wrappers.
    for (final d in _defs) {
      if (d.localStates.isEmpty) continue;
      final slotList = d.localStates;
      final allFocusFields = {
        for (final s in slotList) ...[
          if (s.focus) s.focusField,
          if (s.focusVisible) s.focusVisibleField,
          if (s.focusWithin) s.focusWithinField,
        ],
      };
      final allHoverFields = {for (final s in slotList) if (s.hover) s.hoverField};
      final allPressFields = {for (final s in slotList) if (s.press) s.pressField};

      bool isPureWriteCallback(X? cb, Set<String> allowedFields) {
        if (cb == null || allowedFields.isEmpty) return false;
        final code = cb.render(false);
        if (code.contains('.value =') || !code.contains('setState(')) return false;
        return allowedFields.any((f) => RegExp('\\b${RegExp.escape(f)}\\s*=').hasMatch(code));
      }

      final readText = StringBuffer();
      void collectReads(X x) {
        if (d.subst.containsKey(x)) return;
        switch (x) {
          case Param p:
            readText..write(' ')..write(p.name);
          case Lit l:
            readText..write(' ')..write(l.code);
          case Tok t:
            collectReads(t.value);
          case Ref r:
            collectReads(r.call ?? r.body);
          case Call c:
            final skipFocus = c.name == 'Focus' && isPureWriteCallback(c.named['onFocusChange'], allFocusFields);
            final skipHover =
                c.name == 'MouseRegion' &&
                (isPureWriteCallback(c.named['onEnter'], allHoverFields) ||
                    isPureWriteCallback(c.named['onExit'], allHoverFields));
            final skipPress =
                c.name == 'Listener' &&
                (isPureWriteCallback(c.named['onPointerDown'], allPressFields) ||
                    isPureWriteCallback(c.named['onPointerUp'], allPressFields) ||
                    isPureWriteCallback(c.named['onPointerCancel'], allPressFields));
            for (final p in c.pos) {
              collectReads(p);
            }
            for (final e in c.named.entries) {
              if (skipFocus && (e.key == 'onFocusChange' || e.key == 'focusNode')) continue;
              if (skipHover && (e.key == 'onEnter' || e.key == 'onExit')) continue;
              if (skipPress &&
                  (e.key == 'onPointerDown' || e.key == 'onPointerUp' || e.key == 'onPointerCancel')) {
                continue;
              }
              collectReads(e.value);
            }
          case ListX l:
            l.items.forEach(collectReads);
          case Named nm:
            collectReads(nm.inner);
          case Fn f:
            collectReads(f.body);
          case Then t:
            readText..write(' ')..write(t.suffix);
            collectReads(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              collectReads(v);
            }
          case Cond c:
            readText..write(' ')..write(c.test);
            collectReads(c.item);
          case ForX f:
            if (f.data != null) collectReads(f.data!);
            collectReads(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              collectReads(v);
            }
          default:
        }
      }

      collectReads(d.body);
      final readsStr = readText.toString();
      bool isRead(String field) => RegExp('\\b${RegExp.escape(field)}\\b').hasMatch(readsStr);

      final nextSlots = <_LocalStateSlot>[];
      final changedSlots = <(_LocalStateSlot oldSlot, _LocalStateSlot newSlot)>[];
      for (final s in slotList) {
        final liveHover = s.hover && isRead(s.hoverField);
        final livePress = s.press && isRead(s.pressField);
        final liveFocus = s.focus && isRead(s.focusField);
        final liveFocusVisible = s.focusVisible && isRead(s.focusVisibleField);
        final liveFocusWithin = s.focusWithin && isRead(s.focusWithinField);
        if (liveHover != s.hover ||
            livePress != s.press ||
            liveFocus != s.focus ||
            liveFocusVisible != s.focusVisible ||
            liveFocusWithin != s.focusWithin) {
          final ns = _LocalStateSlot(
            suffix: s.suffix,
            hover: liveHover,
            press: livePress,
            focus: liveFocus,
            focusVisible: liveFocusVisible,
            focusWithin: liveFocusWithin,
            toggleAtom: s.toggleAtom,
            toggleAltAtom: s.toggleAltAtom,
          );
          changedSlots.add((s, ns));
          if (ns.fieldNames.isNotEmpty) nextSlots.add(ns);
        } else {
          nextSlots.add(s);
        }
      }
      if (changedSlots.isEmpty) continue;
      // Guard against flipping a StatefulWidget to StatelessWidget if baked `widget.` refs exist.
      final wouldBecomeStateless =
          nextSlots.isEmpty && d.localGroups.isEmpty && d.localDisclosures.isEmpty;
      if (wouldBecomeStateless && d.params.isNotEmpty && RegExp(r'\bwidget\.').hasMatch(readsStr)) {
        continue;
      }

      X stripDeadWrappers(X x) {
        if (d.subst.containsKey(x)) return x;
        switch (x) {
          case Sel s:
            final nf = stripDeadWrappers(s.flag);
            final non = stripDeadWrappers(s.on);
            final noff = stripDeadWrappers(s.off);
            return identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
          case Call c:
            final pos = [for (final p in c.pos) stripDeadWrappers(p)];
            final named = <String, X>{for (final e in c.named.entries) e.key: stripDeadWrappers(e.value)};
            var cur = c.rebuild(pos: pos, named: named);
            if (cur.name == 'Focus' && cur.named['child'] != null) {
              final cb = cur.named['onFocusChange'];
              final cbCode = cb?.render(false) ?? '';
              for (final (oldS, newS) in changedSlots) {
                final oldFields = {
                  if (oldS.focus) oldS.focusField,
                  if (oldS.focusVisible) oldS.focusVisibleField,
                  if (oldS.focusWithin) oldS.focusWithinField,
                };
                if (oldFields.isEmpty || !isPureWriteCallback(cb, oldFields)) continue;
                final matchesThis = oldFields.any((f) => RegExp('\\b${RegExp.escape(f)}\\s*=').hasMatch(cbCode));
                if (!matchesThis) continue;
                if (!newS.needsFocusWidget) return cur.named['child']!;
                final updates = <String>[
                  if (newS.focus) '${newS.focusField} = ${newS.focusNodeField}.hasPrimaryFocus;',
                  if (newS.focusVisible)
                    '${newS.focusVisibleField} = ${newS.focusNodeField}.hasPrimaryFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;',
                  if (newS.focusWithin) '${newS.focusWithinField} = hasFocus;',
                ];
                final focusCallback = updates.length == 1
                    ? Fn(
                        newS.focusWithin ? 'hasFocus' : '_',
                        Call(
                          'setState',
                          pos: [Fn('', Lit(updates.single.substring(0, updates.single.length - 1), k: false))],
                          ctorConst: false,
                        ),
                      )
                    : Lit('(${newS.focusWithin ? 'hasFocus' : '_'}) => setState(() { ${updates.join(' ')} })', k: false);
                return Call(
                  'Focus',
                  named: {
                    if (newS.needsFocusNode) 'focusNode': Param(newS.focusNodeField),
                    if (!newS.needsFocusNode) 'canRequestFocus': const Lit('false'),
                    if (!newS.needsFocusNode) 'skipTraversal': const Lit('true'),
                    'onFocusChange': focusCallback,
                    'child': cur.named['child']!,
                  },
                  ctorConst: false,
                );
              }
            }
            if (cur.name == 'MouseRegion' && cur.named['child'] != null) {
              for (final (oldS, newS) in changedSlots) {
                if (!oldS.hover || newS.hover) continue;
                final f = {oldS.hoverField};
                if (!isPureWriteCallback(cur.named['onEnter'], f) && !isPureWriteCallback(cur.named['onExit'], f)) {
                  continue;
                }
                final nextNamed = {...cur.named}
                  ..remove('onEnter')
                  ..remove('onExit');
                if (nextNamed.keys.every((k) => k == 'child' || k == 'opaque')) {
                  return nextNamed['child']!;
                }
                cur = Call('MouseRegion', named: nextNamed, ctorConst: cur.ctorConst);
              }
            }
            if (cur.name == 'Listener' && cur.named['child'] != null) {
              for (final (oldS, newS) in changedSlots) {
                if (!oldS.press || newS.press) continue;
                final f = {oldS.pressField};
                if (isPureWriteCallback(cur.named['onPointerDown'], f) ||
                    isPureWriteCallback(cur.named['onPointerUp'], f) ||
                    isPureWriteCallback(cur.named['onPointerCancel'], f)) {
                  return cur.named['child']!;
                }
              }
            }
            return cur;
          case ListX l:
            return l.rebuild([for (final i in l.items) stripDeadWrappers(i)]);
          case Named nm:
            return Named(nm.name, stripDeadWrappers(nm.inner));
          case Fn f:
            return Fn(f.params, stripDeadWrappers(f.body));
          case Then t:
            return Then(stripDeadWrappers(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (bp, v) in p.runs) (bp, stripDeadWrappers(v))], p.tokens);
          case Cond c:
            return c.withItem(stripDeadWrappers(c.item));
          case ForX f:
            return f.withParts(f.data == null ? null : stripDeadWrappers(f.data!), stripDeadWrappers(f.body));
          case RecordX r:
            return RecordX([for (final (k, v) in r.fields) (k, stripDeadWrappers(v))]);
          case Ref r:
            if (r.call == null) r.body = stripDeadWrappers(r.body);
            return r;
          default:
            return x;
        }
      }

      d.body = stripDeadWrappers(d.body);
      d.localStates
        ..clear()
        ..addAll(nextSlots);
    }
  }

  static const _persistentStatefulWidgets = {
    'HtmlTextInput',
    'HtmlCheckbox',
    'HtmlRadio',
    'HtmlSelect',
    'HtmlDateField',
    'HtmlRangeInput',
    'HtmlColorInput',
    'EditableText',
  };

  static bool _sameSourceNodeId(Object? a, Object? b) {
    if (identical(a, b)) return true;
    final aid = a is Node && a.id != null && a.id!.isNotEmpty ? a.id : null;
    final bid = b is Node && b.id != null && b.id!.isNotEmpty ? b.id : null;
    return aid == bid;
  }

  /// Attaches stable DOM-identity private keys (`_Sk(0)`, `_Sk((0, row))`) at
  /// dynamic Flutter reconciliation boundaries (multi-child widget/table lists
  /// containing conditional or reordering children, and `Pick`/`Sel` branch
  /// swaps) whenever persistent stateful controls (form inputs, `<details>`
  /// disclosures, or local-toggle switches) could otherwise shift slot indices
  /// or swap identities across viewport resizes or CSS state transitions.
  ///
  /// Uses a single Emitter-wide collision-free private `LocalKey` type (`_Sk`)
  /// keyed by stable source DOM identity so alternate disjoint responsive
  /// positions of the same control reuse one key, distinct active siblings
  /// (including adjacent `Pick`/`Sel` groups and overlapping `Cond`s) never
  /// collide, and generated keys can never collide with any host `Key`/`ValueKey`.
  ///
  /// Runs right after `_tidy()` (before `_finishWidgets` and `_foldRepeats`) so
  /// keys live at the exact reconciliation boundary, survive extraction and
  /// repeat folding, and are verified by `H2F_VERIFY_WHOLE_TREE=1`.
  void _keyDynamicStatefulBoundaries({
    Set<String> knownStableVars = const {},
    Set<String> knownWidthVars = const {},
    Set<String> knownFiniteWidthVars = const {},
    bool onlyUpgradeExistingSk = false,
  }) {
    if (_tree == null) return;
    _pickSkClassName();

    const multiChildWidgets = {
      'Row',
      'Column',
      'Flex',
      'Wrap',
      'Stack',
      'FlexLine',
      'Tracks',
      'MultiColumn',
      'ListView',
      'SliverList',
      'Table',
      'TableRow',
      'TableBox',
    };
    const keyableDirectWidgets = {
      'FlexCell',
      'TrackCell',
      'TableRow',
      'TableSlot',
      'Expanded',
      'Flexible',
      'Positioned',
      'Positioned.fill',
      'Padding',
      'Container',
      'Align',
      'Center',
      'SizedBox',
      'ConstrainedBox',
      'DecoratedBox',
      'ColoredBox',
      'ClipRect',
      'ClipRRect',
      'Opacity',
      'Transform',
      'Transform.translate',
      'Transform.scale',
      'Transform.rotate',
      'MouseRegion',
      'GestureDetector',
      'Focus',
      'Semantics',
      'ExcludeSemantics',
      'IgnorePointer',
      'Row',
      'Column',
      'Flex',
      'Wrap',
      'Stack',
      'FlexLine',
      'Tracks',
      'StickyBlock',
      'Inset',
      'LineBox',
      'KeyedSubtree',
    };

    final domKey = <String, int>{};
    var nextKeyId = _nextSkId;
    int allocFreshId() => nextKeyId++;

    int keyIdFor(String? domId) {
      if (domId != null && domId.isNotEmpty) {
        return domKey.putIfAbsent(domId, allocFreshId);
      }
      return allocFreshId();
    }

    final generatedKeyBase = Map<Call, int>.identity();
    final generatedKeyBinders = Map<Call, List<String>>.identity();
    final skScalarRx = RegExp(r'^(\d+)$');
    final skTupleRx = RegExp(r'^\((\d+),\s*(.+)\)$');
    void seedExistingSkKeys(X root) {
      final seen = Set<X>.identity();
      void visit(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Sel s:
            visit(s.flag);
            visit(s.on);
            visit(s.off);
          case Call c:
            if (c.name == _skClassName && c.pos.length == 1 && c.pos.first is Lit) {
              final code = (c.pos.first as Lit).code.trim();
              if (skScalarRx.firstMatch(code) case final m?) {
                final id = int.parse(m[1]!);
                generatedKeyBase[c] = id;
                generatedKeyBinders[c] = const <String>[];
                if (id >= nextKeyId) nextKeyId = id + 1;
              } else if (skTupleRx.firstMatch(code) case final m?) {
                final id = int.parse(m[1]!);
                final bs = [
                  for (final p in m[2]!.split(','))
                    if (p.trim().isNotEmpty) p.trim(),
                ];
                generatedKeyBase[c] = id;
                generatedKeyBinders[c] = List<String>.unmodifiable(bs);
                if (id >= nextKeyId) nextKeyId = id + 1;
              }
            }
            for (final a in c.pos) {
              visit(a);
            }
            for (final v in c.named.values) {
              visit(v);
            }
          case Ref r:
            visit(r.call ?? r.body);
          case ListX l:
            for (final it in l.items) {
              visit(it);
            }
          case Pick p:
            for (final (_, v) in p.runs) {
              visit(v);
            }
          case Cond c:
            visit(c.item);
          case Named nm:
            visit(nm.inner);
          case ForX f:
            if (f.data case final d?) visit(d);
            visit(f.body);
          case Fn f:
            visit(f.body);
          case Then t:
            visit(t.target);
          case RecordX r:
            for (final (_, v) in r.fields) {
              visit(v);
            }
          default:
            break;
        }
      }

      visit(root);
    }

    seedExistingSkKeys(_tree!);

    final emitterSkMemo = Map<X, bool>.identity();
    bool hasEmitterSk(X x) {
      if (emitterSkMemo[x] case final cached?) return cached;
      emitterSkMemo[x] = false;
      final res = switch (x) {
        Sel s => hasEmitterSk(s.on) || hasEmitterSk(s.off),
        Call c => generatedKeyBase.containsKey(c) || c.pos.any(hasEmitterSk) || c.named.values.any(hasEmitterSk),
        Ref r => hasEmitterSk(r.call ?? r.body),
        ListX l => l.items.any(hasEmitterSk),
        Pick p => p.runs.any((r) => hasEmitterSk(r.$2)),
        Cond c => hasEmitterSk(c.item),
        Named nm => hasEmitterSk(nm.inner),
        ForX f => hasEmitterSk(f.body),
        Fn f => hasEmitterSk(f.body),
        Then t => hasEmitterSk(t.target),
        RecordX r => r.fields.any((e) => hasEmitterSk(e.$2)),
        _ => false,
      };
      return emitterSkMemo[x] = res;
    }
    Call makeKeyCall(int baseId, List<String> binders) {
      final Call k;
      if (binders.isEmpty) {
        k = Call(_skClassName, pos: [Lit('$baseId')], ctorConst: true);
      } else {
        k = Call(_skClassName, pos: [Lit('($baseId, ${binders.join(', ')})', k: false, hostExpr: true)], ctorConst: true);
      }
      generatedKeyBase[k] = baseId;
      generatedKeyBinders[k] = List<String>.unmodifiable(binders);
      return k;
    }

    bool subtreeUsesAnyBinder(X root, Set<String> targetBinders) {
      if (targetBinders.isEmpty) return false;
      bool codeUses(String code) => targetBinders.any((b) => code.contains(b) && dartExprRefsIdentifier(code, b));
      final seen = Set<X>.identity();
      bool go(X x) {
        if (!seen.add(x)) return false;
        return switch (x) {
          Lit l => !l.k && codeUses(l.code),
          Param p => codeUses(p.name),
          Sel s => go(s.flag) || go(s.on) || go(s.off),
          Ref r => go(r.call ?? r.body),
          Call c =>
            (generatedKeyBinders[c]?.any(targetBinders.contains) ?? false) ||
                (c.hostCall && codeUses(c.name)) ||
                c.pos.any(go) ||
                c.named.values.any(go),
          ListX l => l.items.any(go),
          Pick p => p.runs.any((r) => go(r.$2)),
          Cond c => codeUses(c.test) || go(c.item),
          Named nm => go(nm.inner),
          ForX f =>
            (f.data != null && go(f.data!)) ||
                (f.countExpr != null && codeUses(f.countExpr!)) ||
                go(f.body),
          Fn f => go(f.body),
          Then t => go(t.target) || codeUses(t.suffix),
          RecordX r => r.fields.any((e) => go(e.$2)),
          _ => false,
        };
      }

      return go(root);
    }

    // Resolve width-threshold identifiers ONLY through registered breakpoint
    // tokens in [tokens] (never calling `double.tryParse` on identifiers like
    // `Infinity` or `NaN`; finite numeric literals are parsed directly from AST).
    double? resolveBreakpointToken(String name) => tokens.breakpointValue(name)?.toDouble();

    /// Conservatively returns `true` ONLY when predicates [rawA] and [rawB] are
    /// proven mutually exclusive (can never both hold simultaneously), parsed
    /// with `package:analyzer` so unary `!` vs `&&` / `||` precedence is exact.
    bool condsProvenDisjoint(
      String rawA,
      String rawB, {
      Set<String> normalizedLoopVars = const {},
    }) => dartBoolExprsDisjoint(
      rawA,
      rawB,
      resolveThreshold: resolveBreakpointToken,
      knownStableVars: knownStableVars,
      knownWidthVars: knownWidthVars,
      knownFiniteWidthVars: knownFiniteWidthVars,
      normalizedLoopVars: normalizedLoopVars,
    );

    String? loopBinderOf(ForX f) {
      if (f.countExpr != null) return f.binder.isNotEmpty ? f.binder : null;
      if (f.count != null) return 'i';
      return f.binder.isNotEmpty ? f.binder : null;
    }

    String? keyBinderOf(ForX f) {
      if (f.countExpr != null) return f.binder.isNotEmpty ? f.binder : null;
      if (f.count != null) return 'i';
      return f.indexBinder ?? (f.binder.isNotEmpty ? f.binder : null);
    }

    bool isWidgetTypedList(TypedListX tl) => tl.elementType == 'Widget' || tl.elementType == 'TableRow';

    ListX rebuildListLike(ListX orig, List<X> items) =>
        orig is TypedListX ? TypedListX(orig.elementType, items) : ListX(items, flexOrder: orig.flexOrder);

    final identWordRx = RegExp(r'\b[A-Za-z_]\w*\b');
    void collectBodyWords(X x, Set<String> out, Set<X> seen) {
      if (!seen.add(x)) return;
      void addWords(String s) {
        for (final m in identWordRx.allMatches(s)) {
          out.add(m[0]!);
        }
      }

      switch (x) {
        case Lit l:
          addWords(l.code);
        case Param p:
          addWords(p.name);
        case Cond c:
          addWords(c.test);
          collectBodyWords(c.item, out, seen);
        case Named nm:
          collectBodyWords(nm.inner, out, seen);
        case ForX f:
          if (f.binder.isNotEmpty) out.add(f.binder);
          if (f.indexBinder case final ib?) out.add(ib);
          if (f.countExpr case final ce?) addWords(ce);
          if (f.data case final d?) collectBodyWords(d, out, seen);
          collectBodyWords(f.body, out, seen);
        case Fn f:
          addWords(f.params);
          collectBodyWords(f.body, out, seen);
        case Then t:
          collectBodyWords(t.target, out, seen);
          addWords(t.suffix);
        case Ref r:
          collectBodyWords(r.call ?? r.body, out, seen);
        case Sel s:
          collectBodyWords(s.flag, out, seen);
          collectBodyWords(s.on, out, seen);
          collectBodyWords(s.off, out, seen);
        case Call c:
          addWords(c.name);
          for (final a in c.pos) {
            collectBodyWords(a, out, seen);
          }
          for (final v in c.named.values) {
            collectBodyWords(v, out, seen);
          }
        case ListX l:
          for (final it in l.items) {
            collectBodyWords(it, out, seen);
          }
        case Pick p:
          for (final (_, v) in p.runs) {
            collectBodyWords(v, out, seen);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            collectBodyWords(v, out, seen);
          }
        default:
          break;
      }
    }

    final bracketIdxRx = RegExp(r'\[([A-Za-z_$][A-Za-z0-9_$]*)\]');

    X renameBinderInX(X root, String oldId, String newId) {
      final memo = Map<X, X>.identity();
      X visit(X x) {
        if (memo[x] case final cached?) return cached;
        memo[x] = x;
        final X out;
        switch (x) {
          case Lit l:
            if (l.k || !l.code.contains(oldId)) {
              out = l;
            } else {
              final nc = renameDartExpression(l.code, oldId, newId);
              out = nc == l.code ? l : Lit(nc, k: false, hostExpr: l.hostExpr);
            }
          case Param p:
            if (!p.name.contains(oldId)) {
              out = p;
            } else {
              final nn = renameDartExpression(p.name, oldId, newId);
              out = nn == p.name ? p : Param(nn);
            }
          case Cond c:
            final nt = !c.emitterOwned && c.test.contains(oldId)
                ? renameDartExpression(c.test, oldId, newId)
                : c.test;
            final ni = visit(c.item);
            final keepTags = (nt == c.test || (isValidDartExpr(c.test) && isValidDartExpr(nt)))
                ? c.disjointTags
                : const <(Object, int)>[];
            out = nt == c.test && identical(ni, c.item)
                ? c
                : c.withParts(nt, ni, disjointTags: keepTags, emitterOwned: c.emitterOwned);
          case Named nm:
            final ni = visit(nm.inner);
            out = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case ForX f:
            final nd = f.data == null ? null : visit(f.data!);
            final curB = loopBinderOf(f);
            final shadows = curB == oldId || f.indexBinder == oldId;
            final nc =
                f.countExpr != null && !shadows && f.countExpr!.contains(oldId)
                ? renameDartExpression(f.countExpr!, oldId, newId)
                : f.countExpr;
            final nb = shadows ? f.body : visit(f.body);
            if (identical(nd, f.data) && nc == f.countExpr && identical(nb, f.body)) {
              out = f;
            } else {
              out = f.countExpr != null
                  ? ForX.indexed(f.binder, nc!, nb)
                  : f.count != null
                  ? ForX.repeat(f.count, nb)
                  : ForX(f.binder, nd, nb, indexBinder: f.indexBinder);
            }
          case Fn f:
            final bound = {for (final m in identWordRx.allMatches(f.params)) m[0]!};
            if (bound.contains(oldId)) {
              out = f;
            } else {
              final nb = visit(f.body);
              out = identical(nb, f.body) ? f : Fn(f.params, nb);
            }
          case Then t:
            final nt = visit(t.target);
            final ns = t.suffix.contains(oldId) ? renameDartSuffix(t.suffix, oldId, newId) : t.suffix;
            out = identical(nt, t.target) && ns == t.suffix ? t : Then(nt, ns);
          case Ref r:
            if (r.call != null) {
              out = r;
            } else {
              final nb = visit(r.body);
              if (identical(nb, r.body)) {
                out = r;
              } else {
                final cloned = Ref(
                  nb,
                  hint: r.hint,
                  forced: r.forced,
                  name: r.name,
                  id: r.id,
                  extractable: r.extractable,
                  pinned: r.pinned,
                  paintBoundary: r.paintBoundary,
                );
                if (_refNode[r] case final rn?) _refNode[cloned] = rn;
                _refs.add(cloned);
                out = cloned;
              }
            }
          case Sel s:
            final nf = visit(s.flag);
            final non = visit(s.on);
            final noff = visit(s.off);
            out = identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
          case Call c:
            var diff = false;
            var nextName = c.name;
            if (c.hostCall && c.name.contains(oldId)) {
              nextName = nextName.replaceAllMapped(bracketIdxRx, (m) => m[1] == oldId ? '[$newId]' : m[0]!);
              if (nextName == oldId || nextName.startsWith('$oldId.') || nextName.startsWith('$oldId[')) {
                nextName = '$newId${nextName.substring(oldId.length)}';
              }
              if (nextName != c.name) diff = true;
            }
            final pos = <X>[];
            for (final a in c.pos) {
              final na = visit(a);
              if (!identical(na, a)) diff = true;
              pos.add(na);
            }
            final named = <String, X>{};
            for (final e in c.named.entries) {
              final X nv;
              if (c.name == 'StateOwner' && e.key == 'builder' && e.value is Fn) {
                final fn = e.value as Fn;
                final nb = visit(fn.body);
                nv = identical(nb, fn.body) ? fn : Fn(fn.params, nb);
              } else {
                nv = visit(e.value);
              }
              if (!identical(nv, e.value)) diff = true;
              named[e.key] = nv;
            }
            if (!diff) {
              out = c;
            } else {
              final nc = Call(nextName, pos: pos, named: named, ctorConst: c.ctorConst, hostCall: c.hostCall)
                ..why = c.why
                ..sourceNode = c.sourceNode;
              if (generatedKeyBase[c] case final b?) {
                generatedKeyBase[nc] = b;
                generatedKeyBinders[nc] = [
                  for (final binder in generatedKeyBinders[c] ?? const <String>[])
                    binder == oldId ? newId : binder,
                ];
              }
              out = nc;
            }
          case MapX m:
            var diff = false;
            final items = <X>[];
            for (final it in m.items) {
              final ni = visit(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? MapX(m.keys, items) : m;
          case TypedListX tl:
            var diff = false;
            final items = <X>[];
            for (final it in tl.items) {
              final ni = visit(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? TypedListX(tl.elementType, items) : tl;
          case ListX l:
            var diff = false;
            final items = <X>[];
            for (final it in l.items) {
              final ni = visit(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? ListX(items, flexOrder: l.flexOrder) : l;
          case Pick p:
            var diff = false;
            final runs = <(int, X)>[];
            for (final (bp, v) in p.runs) {
              final nv = visit(v);
              if (!identical(nv, v)) diff = true;
              runs.add((bp, nv));
            }
            out = diff ? Pick(runs, p.tokens) : p;
          case RecordX r:
            var diff = false;
            final fields = <(String, X)>[];
            for (final (k, v) in r.fields) {
              final nv = visit(v);
              if (!identical(nv, v)) diff = true;
              fields.add((k, nv));
            }
            out = diff ? RecordX(fields) : r;
          default:
            out = x;
        }
        return memo[x] = out;
      }

      return visit(root);
    }

    ForX alphaRenameShadowingForX(ForX f, List<String> activeBinders, {bool needOrdinal = false}) {
      var cur = f;
      final lb = loopBinderOf(cur);
      if (lb != null && activeBinders.contains(lb)) {
        final avoid = <String>{...activeBinders, _skClassName, 'i'};
        if (cur.indexBinder case final ib?) avoid.add(ib);
        if (cur.countExpr case final ce?) {
          for (final m in identWordRx.allMatches(ce)) {
            avoid.add(m[0]!);
          }
        }
        if (cur.data case final d?) collectBodyWords(d, avoid, Set<X>.identity());
        collectBodyWords(cur.body, avoid, Set<X>.identity());
        var suffix = 1;
        while (avoid.contains('$lb$suffix')) {
          suffix++;
        }
        final fresh = '$lb$suffix';
        final nextCount = cur.countExpr != null ? renameDartExpression(cur.countExpr!, lb, fresh) : null;
        final renamedBody = renameBinderInX(cur.body, lb, fresh);
        cur = nextCount != null
            ? ForX.indexed(fresh, nextCount, renamedBody)
            : cur.count != null
            ? ForX.indexed(fresh, '${cur.count!}', renamedBody)
            : ForX(fresh, cur.data, renamedBody, indexBinder: cur.indexBinder);
      }
      // Data-backed loops can contain duplicate element values (e.g. `const [7, 7]`
      // or equal records), so key stateful iterations by a fresh ordinal index
      // via `.indexed` while keeping the value binder intact for the body!
      if (cur.data != null && (needOrdinal || cur.indexBinder != null)) {
        final curIdx = cur.indexBinder;
        final badIdx =
            curIdx == null ||
            curIdx == cur.binder ||
            activeBinders.contains(curIdx) ||
            curIdx == _skClassName ||
            curIdx.startsWith('_');
        if (badIdx) {
          final avoid = <String>{
            ...activeBinders,
            cur.binder,
            _skClassName,
            'i',
            'context',
            'width',
            'box',
            'styles',
            'tokens',
          };
          collectBodyWords(cur.data!, avoid, Set<X>.identity());
          collectBodyWords(cur.body, avoid, Set<X>.identity());
          var freshIdx = 'idx';
          if (avoid.contains(freshIdx)) {
            var n = 1;
            while (avoid.contains('idx$n')) {
              n++;
            }
            freshIdx = 'idx$n';
          }
          final nextBody = curIdx != null && curIdx != cur.binder
              ? renameBinderInX(cur.body, curIdx, freshIdx)
              : cur.body;
          cur = ForX(cur.binder, cur.data, nextBody, indexBinder: freshIdx);
        }
      }
      return cur;
    }

    void collectTopLevelKeyBases(X x, Set<int> out, Set<X> seen) {
      if (!seen.add(x)) return;
      switch (x) {
        case Cond c:
          collectTopLevelKeyBases(c.item, out, seen);
        case Pick p:
          for (final (_, v) in p.runs) {
            collectTopLevelKeyBases(v, out, seen);
          }
        case Sel s:
          collectTopLevelKeyBases(s.on, out, seen);
          collectTopLevelKeyBases(s.off, out, seen);
        case ForX f:
          collectTopLevelKeyBases(f.body, out, seen);
        case Named nm:
          collectTopLevelKeyBases(nm.inner, out, seen);
        case ListX lx:
          for (final it in lx.items) {
            collectTopLevelKeyBases(it, out, seen);
          }
        case Ref r:
          collectTopLevelKeyBases(r.call ?? r.body, out, seen);
        case Call c:
          if (c.named['key'] case final Call k) {
            if (generatedKeyBase[k] case final b?) out.add(b);
          }
        default:
          break;
      }
    }

    X rebaseTopLevelKeys(X root, Map<int, int> remap) {
      if (remap.isEmpty) return root;
      final memo = Map<X, X>.identity();
      X visit(X x) {
        if (memo[x] case final cached?) return cached;
        memo[x] = x;
        final X out;
        switch (x) {
          case Cond c:
            final ni = visit(c.item);
            out = identical(ni, c.item) ? c : c.withItem(ni);
          case Pick p:
            var diff = false;
            final runs = <(int, X)>[];
            for (final (bp, v) in p.runs) {
              final nv = visit(v);
              if (!identical(nv, v)) diff = true;
              runs.add((bp, nv));
            }
            out = diff ? Pick(runs, p.tokens) : p;
          case Sel s:
            final non = visit(s.on);
            final noff = visit(s.off);
            out = identical(non, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, s.flag, non, noff, renames: s.renames, otherOn: s.otherOn);
          case ForX f:
            final nb = visit(f.body);
            out = identical(nb, f.body) ? f : f.withParts(f.data, nb);
          case Named nm:
            final ni = visit(nm.inner);
            out = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case ListX lx:
            var diff = false;
            final items = <X>[];
            for (final it in lx.items) {
              final ni = visit(it);
              if (!identical(ni, it)) diff = true;
              items.add(ni);
            }
            out = diff ? rebuildListLike(lx, items) : lx;
          case Ref r:
            if (r.call != null) {
              out = r;
            } else {
              final nb = visit(r.body);
              if (identical(nb, r.body)) {
                out = r;
              } else {
                // Clone shared Ref cleanly rather than mutating r.body in place.
                final cloned = Ref(
                  nb,
                  hint: r.hint,
                  forced: r.forced,
                  name: r.name,
                  id: r.id,
                  extractable: r.extractable,
                  pinned: r.pinned,
                  paintBoundary: r.paintBoundary,
                );
                if (_refNode[r] case final rn?) _refNode[cloned] = rn;
                _refs.add(cloned);
                out = cloned;
              }
            }
          case Call c:
            if (c.named['key'] case final Call k) {
              final b = generatedKeyBase[k];
              final nb = b == null ? null : remap[b];
              if (nb != null) {
                final nk = makeKeyCall(nb, generatedKeyBinders[k] ?? const <String>[]);
                out = Call(
                  c.name,
                  pos: c.pos,
                  named: {...c.named, 'key': nk},
                  ctorConst: c.ctorConst,
                  hostCall: c.hostCall,
                )
                  ..why = c.why
                  ..sourceNode = c.sourceNode;
              } else {
                out = c;
              }
            } else {
              out = c;
            }
          default:
            out = x;
        }
        return memo[x] = out;
      }

      return visit(root);
    }

    /// Extracts the enclosing counted-loop signature, structural disjointness
    /// provenance tags, and lexically depth-normalized `Cond` guards for a
    /// sibling item. Two siblings are mutually exclusive iff:
    /// 1) They share a counted-loop signature and carry distinct arms of the
    ///    same structural `disjointTags` group constructed by `_mergeList`, OR
    /// 2) Their outer `Cond` guards (at loop depth 0) are proven disjoint, OR
    /// 3) They share the exact same counted-loop path/binders/counts (`loopSig`)
    ///    and their depth-normalized combined guards (with each loop-bound
    ///    binder alpha-tagged by its exact binding depth so outer host vars and
    ///    inner loop counters never alias!) are proven disjoint.
    ({
      String outerCond,
      String loopSig,
      String innerCond,
      bool untaggedSafe,
      Set<String> normLoopVars,
      List<(Object, int)> tags,
    })
    extractSiblingGuard(X item) {
      final outerConds = <String>[];
      final loops = <String>[];
      final boundDepth = <String, int>{};
      final normLoopVars = <String>{};
      final innerConds = <String>[];
      final tags = <(Object, int)>[];
      var untaggedSafe = true;
      X cur = item;
      while (true) {
        if (cur case final Cond c) {
          if (c.disjointTags.isNotEmpty) tags.addAll(c.disjointTags);
          var normTest = c.test;
          if (normTest.contains('__h2f_loop_')) {
            untaggedSafe = false;
          } else if (boundDepth.isNotEmpty) {
            for (final entry in boundDepth.entries) {
              if (normTest.contains(entry.key)) {
                final placeholder = '__h2f_loop_${entry.value}__';
                final renamed = renameDartExpression(normTest, entry.key, placeholder);
                if (renamed != normTest) {
                  normTest = renamed;
                  normLoopVars.add(placeholder);
                }
              }
            }
          }
          if (loops.isEmpty) {
            outerConds.add(normTest);
          } else {
            innerConds.add(normTest);
          }
          cur = c.item;
        } else if (cur case final Named nm) {
          cur = nm.inner;
        } else if (cur case final ForX f when f.countExpr != null || f.count != null) {
          final b = loopBinderOf(f);
          if (b == null) break;
          if (b.startsWith('__h2f_loop_')) untaggedSafe = false;
          final depth = loops.length;
          loops.add('$b:${f.countExpr ?? f.count}');
          boundDepth[b] = depth;
          cur = f.body;
        } else {
          break;
        }
      }
      String joinAnd(List<String> parts) {
        if (parts.isEmpty) return '';
        if (parts.length == 1) return parts.single;
        return parts.map((p) => '($p)').join(' && ');
      }

      return (
        outerCond: joinAnd(outerConds),
        loopSig: loops.join('|'),
        innerCond: joinAnd(innerConds),
        untaggedSafe: untaggedSafe,
        normLoopVars: normLoopVars,
        tags: tags,
      );
    }

    bool siblingGuardsDisjoint(
      ({
        String outerCond,
        String loopSig,
        String innerCond,
        bool untaggedSafe,
        Set<String> normLoopVars,
        List<(Object, int)> tags,
      }) a,
      ({
        String outerCond,
        String loopSig,
        String innerCond,
        bool untaggedSafe,
        Set<String> normLoopVars,
        List<(Object, int)> tags,
      }) b,
    ) {
      if (a.loopSig == b.loopSig && a.tags.isNotEmpty && b.tags.isNotEmpty) {
        for (final ta in a.tags) {
          for (final tb in b.tags) {
            if (identical(ta.$1, tb.$1) && ta.$2 != tb.$2) return true;
          }
        }
      }
      if (!a.untaggedSafe || !b.untaggedSafe) return false;
      if (a.outerCond.isNotEmpty && b.outerCond.isNotEmpty && condsProvenDisjoint(a.outerCond, b.outerCond)) {
        return true;
      }
      if (a.loopSig.isNotEmpty && a.loopSig == b.loopSig) {
        final fullA = a.outerCond.isEmpty
            ? a.innerCond
            : (a.innerCond.isEmpty ? a.outerCond : '(${a.outerCond}) && (${a.innerCond})');
        final fullB = b.outerCond.isEmpty
            ? b.innerCond
            : (b.innerCond.isEmpty ? b.outerCond : '(${b.outerCond}) && (${b.innerCond})');
        if (fullA.isNotEmpty &&
            fullB.isNotEmpty &&
            condsProvenDisjoint(fullA, fullB, normalizedLoopVars: {...a.normLoopVars, ...b.normLoopVars})) {
          return true;
        }
      }
      return false;
    }

    ListX deduplicateSiblingKeys(ListX l) {
      if (l is MapX || (l is TypedListX && !isWidgetTypedList(l)) || l.items.length < 2) return l;
      final usedGuardsForBase =
          <
            int,
            List<
              ({
                String outerCond,
                String loopSig,
                String innerCond,
                bool untaggedSafe,
                Set<String> normLoopVars,
                List<(Object, int)> tags,
              })
            >
          >{};
      var changed = false;
      final out = <X>[];
      for (final item in l.items) {
        final bases = <int>{};
        collectTopLevelKeyBases(item, bases, Set<X>.identity());
        if (bases.isEmpty) {
          out.add(item);
          continue;
        }
        final guard = extractSiblingGuard(item);
        final remap = <int, int>{};
        for (final b in bases) {
          final prevGuards = usedGuardsForBase[b];
          if (prevGuards != null && !prevGuards.every((pg) => siblingGuardsDisjoint(pg, guard))) {
            remap[b] = allocFreshId();
          }
        }
        final nextItem = remap.isEmpty ? item : rebaseTopLevelKeys(item, remap);
        if (!identical(nextItem, item)) changed = true;
        for (final b in bases) {
          final eff = remap[b] ?? b;
          usedGuardsForBase
              .putIfAbsent(
                eff,
                () =>
                    <
                      ({
                        String outerCond,
                        String loopSig,
                        String innerCond,
                        bool untaggedSafe,
                        Set<String> normLoopVars,
                        List<(Object, int)> tags,
                      })
                    >[],
              )
              .add(guard);
        }
        out.add(nextItem);
      }
      return changed ? rebuildListLike(l, out) : l;
    }

    bool hasTopLevelCond(X x) => switch (x) {
      Cond _ => true,
      ForX f => hasTopLevelCond(f.body),
      Named nm => hasTopLevelCond(nm.inner),
      _ => false,
    };

    final stateMemo = Map<X, bool>.identity();
    bool hasPersistentState(X x) {
      if (stateMemo[x] case final cached?) return cached;
      // Guard cycles defensively.
      stateMemo[x] = false;
      final res = switch (x) {
        Sel s => hasPersistentState(s.on) || hasPersistentState(s.off),
        Ref r => (_refNode[r]?.tag == 'details') || hasPersistentState(r.call ?? r.body),
        Call c =>
          _persistentStatefulWidgets.contains(c.name) ||
              (c.name == 'StateOwner' && c.named['localToggle'] != null) ||
              c.pos.any(hasPersistentState) ||
              c.named.values.any(hasPersistentState),
        ListX l => l.items.any(hasPersistentState),
        Pick p => p.runs.any((r) => hasPersistentState(r.$2)),
        Cond c => hasPersistentState(c.item),
        Named nm => hasPersistentState(nm.inner),
        ForX f => hasPersistentState(f.body),
        Fn f => hasPersistentState(f.body),
        Then t => hasPersistentState(t.target),
        RecordX r => r.fields.any((e) => hasPersistentState(e.$2)),
        _ => false,
      };
      return stateMemo[x] = res;
    }

    void collectSourceIds(X x, Set<String> out, Set<X> seen) {
      if (!seen.add(x)) return;
      switch (x) {
        case Ref r:
          if (r.id.isNotEmpty) {
            out.add(r.id);
          } else if (_refNode[r]?.id case final nid? when nid.isNotEmpty) {
            out.add(nid);
          } else {
            collectSourceIds(r.call ?? r.body, out, seen);
          }
        case Sel s:
          collectSourceIds(s.on, out, seen);
          collectSourceIds(s.off, out, seen);
        case Call c:
          if (c.sourceNode case final Node sn when sn.id != null && sn.id!.isNotEmpty) {
            out.add(sn.id!);
          }
          for (final p in c.pos) {
            collectSourceIds(p, out, seen);
          }
          for (final v in c.named.values) {
            collectSourceIds(v, out, seen);
          }
        case ListX l:
          for (final it in l.items) {
            collectSourceIds(it, out, seen);
          }
        case Pick p:
          for (final (_, v) in p.runs) {
            collectSourceIds(v, out, seen);
          }
        case Cond c:
          collectSourceIds(c.item, out, seen);
        case Named nm:
          collectSourceIds(nm.inner, out, seen);
        case ForX f:
          collectSourceIds(f.body, out, seen);
        case Fn f:
          collectSourceIds(f.body, out, seen);
        case Then t:
          collectSourceIds(t.target, out, seen);
        default:
          break;
      }
    }

    String? stableNodeId(X x) {
      X? cur = x;
      final visited = Set<X>.identity();
      while (cur != null && visited.add(cur)) {
        switch (cur) {
          case Cond c:
            cur = c.item;
          case Named nm:
            cur = nm.inner;
          case ForX f:
            final b = stableNodeId(f.body);
            if (b == null) return null;
            final binder = loopBinderOf(f) ?? '';
            return 'for($binder|$b)';
          case ListX l:
            final ids = <String>[];
            for (final it in l.items) {
              final id = stableNodeId(it);
              if (id != null) ids.add(id);
            }
            return ids.isEmpty ? null : 'list(${ids.join(',')})';
          case Pick p:
            String? shared;
            for (final (_, v) in p.runs) {
              if (!hasPersistentState(v)) continue;
              final id = stableNodeId(v);
              if (id == null) return null;
              if (shared == null) {
                shared = id;
              } else if (shared != id) {
                return null;
              }
            }
            return shared;
          case Sel s:
            final onState = hasPersistentState(s.on);
            final offState = hasPersistentState(s.off);
            if (onState && offState) {
              final idOn = stableNodeId(s.on);
              final idOff = stableNodeId(s.off);
              return (idOn != null && idOn == idOff) ? idOn : null;
            }
            return onState ? stableNodeId(s.on) : (offState ? stableNodeId(s.off) : null);
          case Ref r:
            if (r.id.isNotEmpty) return r.id;
            if (_refNode[r]?.id case final nid? when nid.isNotEmpty) return nid;
            cur = r.call ?? r.body;
          case Call c:
            if (c.sourceNode case final Node sn when sn.id != null && sn.id!.isNotEmpty) return sn.id;
            if (!c.named.containsKey('children') && c.named['child'] != null) {
              cur = c.named['child'];
            } else {
              final ids = _outerIds(c).toList()..sort();
              if (ids.isNotEmpty) return ids.join('|');
              final srcIds = <String>{};
              collectSourceIds(c, srcIds, Set<X>.identity());
              if (srcIds.isEmpty) return null;
              final sorted = srcIds.toList()..sort();
              return sorted.join('|');
            }
          default:
            return null;
        }
      }
      return null;
    }

    bool isWrappedParentData(X x) {
      var cur = x;
      while (cur is Ref || cur is Named) {
        cur = cur is Ref ? (cur.call ?? cur.body) : (cur as Named).inner;
      }
      return _isParentDataWidget(cur) || (cur is Call && cur.name == 'TableRow');
    }

    X attachBoundaryKey(X w, int baseId, List<String> binders) {
      switch (w) {
        case Cond c:
          return c.withItem(attachBoundaryKey(c.item, baseId, binders));
        case Pick p:
          return Pick(
            [for (final (bp, v) in p.runs) (bp, hasPersistentState(v) ? attachBoundaryKey(v, baseId, binders) : v)],
            p.tokens,
          );
        case Sel s:
          return Sel(
            s.attr,
            s.flag,
            hasPersistentState(s.on) ? attachBoundaryKey(s.on, baseId, binders) : s.on,
            hasPersistentState(s.off) ? attachBoundaryKey(s.off, baseId, binders) : s.off,
            renames: s.renames,
            otherOn: s.otherOn,
          );
        case ForX f:
          final rf = alphaRenameShadowingForX(f, binders, needOrdinal: true);
          final keyBinder = keyBinderOf(rf);
          if (keyBinder == null) return rf;
          final nextBinders = [...binders, keyBinder];
          final nb = attachBoundaryKey(rf.body, baseId, nextBinders);
          if (rf.data != null &&
              f.indexBinder == null &&
              rf.indexBinder != null &&
              !subtreeUsesAnyBinder(nb, {rf.indexBinder!})) {
            return ForX(rf.binder, rf.data, nb);
          }
          return rf.withParts(rf.data, nb);
        case ListX l:
          final usedIds = <int>{};
          return rebuildListLike(
            l,
            [
              for (final it in l.items)
                if (!hasPersistentState(it))
                  it
                else
                  () {
                    var id = keyIdFor(stableNodeId(it));
                    if (!usedIds.add(id)) id = allocFreshId();
                    return attachBoundaryKey(it, id, binders);
                  }(),
            ],
          );
        case Named nm:
          return Named(nm.name, attachBoundaryKey(nm.inner, baseId, binders));
        case Call c:
          if (c.named['key'] case final Call existingKey) {
            if (generatedKeyBase[existingKey] case final existingBase?) {
              final existingBinders = generatedKeyBinders[existingKey] ?? const <String>[];
              final missing = [for (final b in binders) if (!existingBinders.contains(b)) b];
              if (missing.isEmpty) return c;
              final composed = makeKeyCall(existingBase, [...missing, ...existingBinders]);
              return Call(
                c.name,
                pos: c.pos,
                named: {...c.named, 'key': composed},
                ctorConst: c.ctorConst,
                hostCall: c.hostCall,
              )
                ..why = c.why
                ..sourceNode = c.sourceNode;
            }
            // Preserve existing author/host/Wave-3 keys untouched.
            return c;
          }
          if (c.named.containsKey('key')) return c;
          final keyExpr = makeKeyCall(baseId, binders);
          if (keyableDirectWidgets.contains(c.name)) {
            return Call(
              c.name,
              pos: c.pos,
              named: {'key': keyExpr, ...c.named},
              ctorConst: c.ctorConst,
              hostCall: c.hostCall,
            )
              ..why = c.why
              ..sourceNode = c.sourceNode;
          }
          if (_isParentDataWidget(c)) return c;
          return Call('KeyedSubtree', named: {'key': keyExpr, 'child': c}, ctorConst: true);
        case Ref r:
          if (r.call == null && isWrappedParentData(r)) {
            r.body = attachBoundaryKey(r.body, baseId, binders);
            if (binders.isNotEmpty && subtreeUsesAnyBinder(r.body, binders.toSet())) {
              r.extractable = false;
              r.forced = false;
            }
            return r;
          }
          return Call('KeyedSubtree', named: {'key': makeKeyCall(baseId, binders), 'child': r}, ctorConst: true);
        default:
          return Call('KeyedSubtree', named: {'key': makeKeyCall(baseId, binders), 'child': w}, ctorConst: true);
      }
    }

    final visitedByBinders = Map<X, Map<String, X>>.identity();
    final refOrigBody = Map<Ref, X>.identity();
    final refFirstBinder = Map<Ref, String>.identity();
    X walk(X x, {List<String> directBinders = const [], List<String> enclosingBinders = const []}) {
      final binderKey = directBinders.isEmpty && enclosingBinders.isEmpty
          ? ''
          : '${directBinders.join('\x00')}\x01${enclosingBinders.join('\x00')}';
      if (x is! Ref) {
        final byB = visitedByBinders.putIfAbsent(x, () => <String, X>{});
        if (byB[binderKey] case final cached?) return cached;
        // Cycle guard before recursing.
        byB[binderKey] = x;
      }
      late final X result;
      switch (x) {
        case Sel s:
          final nf = walk(s.flag, enclosingBinders: enclosingBinders);
          var non = walk(s.on, directBinders: directBinders, enclosingBinders: enclosingBinders);
          var noff = walk(s.off, directBinders: directBinders, enclosingBinders: enclosingBinders);
          if (!onlyUpgradeExistingSk && s.renames.isEmpty && hasPersistentState(non) && hasPersistentState(noff)) {
            final idOn = stableNodeId(non);
            final idOff = stableNodeId(noff);
            if (idOn == null || idOff == null || idOn != idOff) {
              final kidOn = keyIdFor(idOn);
              var kidOff = keyIdFor(idOff);
              if (kidOff == kidOn) kidOff = allocFreshId();
              non = attachBoundaryKey(non, kidOn, directBinders);
              noff = attachBoundaryKey(noff, kidOff, directBinders);
            }
          }
          result = identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
              ? s
              : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
        case Ref r:
          if (r.call != null) return r;
          final byB = visitedByBinders.putIfAbsent(r, () => <String, X>{});
          if (byB[binderKey] case final cached?) return cached;
          final origBody = refOrigBody.putIfAbsent(r, () => r.body);
          final allScopeBinders = directBinders.isEmpty && enclosingBinders.isEmpty
              ? const <String>{}
              : {...directBinders, ...enclosingBinders};
          if (!refFirstBinder.containsKey(r)) {
            refFirstBinder[r] = binderKey;
            byB[binderKey] = r;
            r.body = walk(origBody, directBinders: directBinders, enclosingBinders: enclosingBinders);
            if (allScopeBinders.isNotEmpty && subtreeUsesAnyBinder(r.body, allScopeBinders)) {
              r.extractable = false;
              r.forced = false;
            }
            return r;
          }
          // Shared `Ref` visited under a different binder context:
          // clone cleanly rather than mutating the original `Ref` in place.
          final clonedBody = walk(origBody, directBinders: directBinders, enclosingBinders: enclosingBinders);
          final usesBinder = allScopeBinders.isNotEmpty && subtreeUsesAnyBinder(clonedBody, allScopeBinders);
          final cloned = Ref(
            clonedBody,
            hint: r.hint,
            forced: usesBinder ? false : r.forced,
            name: r.name,
            id: r.id,
            extractable: usesBinder ? false : r.extractable,
            pinned: r.pinned,
            paintBoundary: r.paintBoundary,
          );
          if (_refNode[r] case final rn?) _refNode[cloned] = rn;
          _refs.add(cloned);
          byB[binderKey] = cloned;
          return cloned;
        case Call c:
          var diff = false;
          final pos = <X>[];
          for (final p in c.pos) {
            final np = walk(p, enclosingBinders: enclosingBinders);
            if (!identical(np, p)) diff = true;
            pos.add(np);
          }
          final named = <String, X>{};
          for (final e in c.named.entries) {
            if (e.key == 'key' && e.value is Call && enclosingBinders.isNotEmpty) {
              final existingKey = e.value as Call;
              if (generatedKeyBase[existingKey] case final existingBase?) {
                final existingBinders = generatedKeyBinders[existingKey] ?? const <String>[];
                final missing = [
                  for (final b in enclosingBinders)
                    if (!existingBinders.contains(b)) b,
                ];
                if (missing.isNotEmpty) {
                  named['key'] = makeKeyCall(existingBase, [...missing, ...existingBinders]);
                  diff = true;
                  continue;
                }
              }
            }
            var nv = walk(e.value, enclosingBinders: enclosingBinders);
            if (!onlyUpgradeExistingSk &&
                e.key == 'children' &&
                multiChildWidgets.contains(c.name) &&
                nv is ListX &&
                nv is! MapX &&
                (nv is! TypedListX || isWidgetTypedList(nv)) &&
                nv.items.length >= 2) {
              final kids = nv.items;
              var sawDynamic = false;
              var needsKeys = false;
              for (final item in kids) {
                final isDyn = item is Cond || item is Pick || item is Sel || (item is ForX && hasTopLevelCond(item));
                final isState = hasPersistentState(item);
                if (isDyn) sawDynamic = true;
                if (sawDynamic && isState) {
                  needsKeys = true;
                  break;
                }
              }
              if (needsKeys) {
                final usedGuardsForId =
                    <
                      int,
                      List<
                        ({
                          String outerCond,
                          String loopSig,
                          String innerCond,
                          bool untaggedSafe,
                          Set<String> normLoopVars,
                          List<(Object, int)> tags,
                        })
                      >
                    >{};
                final keyedKids = <X>[];
                for (final item in kids) {
                  if (!hasPersistentState(item)) {
                    keyedKids.add(item);
                    continue;
                  }
                  final guard = extractSiblingGuard(item);
                  var kid = keyIdFor(stableNodeId(item));
                  final prevGuards = usedGuardsForId[kid];
                  if (prevGuards != null && !prevGuards.every((pg) => siblingGuardsDisjoint(pg, guard))) {
                    kid = allocFreshId();
                  }
                  usedGuardsForId
                      .putIfAbsent(
                        kid,
                        () =>
                            <
                              ({
                                String outerCond,
                                String loopSig,
                                String innerCond,
                                bool untaggedSafe,
                                Set<String> normLoopVars,
                                List<(Object, int)> tags,
                              })
                            >[],
                      )
                      .add(guard);
                  keyedKids.add(attachBoundaryKey(item, kid, const []));
                }
                nv = deduplicateSiblingKeys(rebuildListLike(nv, keyedKids));
              } else {
                nv = deduplicateSiblingKeys(nv);
              }
            }
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          result = diff ? c.rebuild(pos: pos, named: named) : c;
        case Pick p:
          var diff = false;
          final runs = <(int, X)>[];
          for (final (bp, v) in p.runs) {
            final nv = walk(v, directBinders: directBinders, enclosingBinders: enclosingBinders);
            if (!identical(nv, v)) diff = true;
            runs.add((bp, nv));
          }
          var statefulCount = 0;
          final distinctIds = <String>{};
          var anyNullId = false;
          if (!onlyUpgradeExistingSk) {
            for (final (_, v) in runs) {
              if (!hasPersistentState(v)) continue;
              statefulCount++;
              final nid = stableNodeId(v);
              if (nid == null) {
                anyNullId = true;
              } else {
                distinctIds.add(nid);
              }
            }
          }
          if (!onlyUpgradeExistingSk && statefulCount >= 2 && (anyNullId || distinctIds.length >= 2)) {
            final keyedRuns = <(int, X)>[];
            for (final (bp, v) in runs) {
              if (!hasPersistentState(v)) {
                keyedRuns.add((bp, v));
                continue;
              }
              final kid = keyIdFor(stableNodeId(v));
              keyedRuns.add((bp, attachBoundaryKey(v, kid, directBinders)));
            }
            result = Pick(keyedRuns, p.tokens);
          } else {
            result = diff ? Pick(runs, p.tokens) : p;
          }
        case Cond c:
          final ni = walk(c.item, directBinders: directBinders, enclosingBinders: enclosingBinders);
          result = identical(ni, c.item) ? c : c.withItem(ni);
        case Named nm:
          final ni = walk(nm.inner, directBinders: directBinders, enclosingBinders: enclosingBinders);
          result = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final bound = {for (final m in identWordRx.allMatches(f.params)) m[0]!};
          final nextEnclosing = bound.isEmpty
              ? enclosingBinders
              : [
                  for (final b in enclosingBinders)
                    if (!bound.contains(b)) b,
                ];
          final nb = walk(f.body, enclosingBinders: nextEnclosing);
          result = identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target, enclosingBinders: enclosingBinders);
          result = identical(nt, t.target) ? t : Then(nt, t.suffix);
        case ForX f:
          final nd = f.data == null ? null : walk(f.data!, enclosingBinders: enclosingBinders);
          final bodyHasSk = hasEmitterSk(f.body);
          final needOrd = f.data != null && ((!onlyUpgradeExistingSk && hasPersistentState(f.body)) || bodyHasSk);
          final scopeBinders = bodyHasSk ? enclosingBinders : directBinders;
          final rf = alphaRenameShadowingForX(f, scopeBinders, needOrdinal: needOrd);
          final kb = keyBinderOf(rf);
          final nextDirect = kb != null ? [...directBinders, kb] : directBinders;
          final nextEnclosing = kb != null ? [...enclosingBinders, kb] : enclosingBinders;
          final nb = walk(rf.body, directBinders: nextDirect, enclosingBinders: nextEnclosing);
          final dropUnusedIdx =
              rf.data != null &&
              f.indexBinder == null &&
              rf.indexBinder != null &&
              !subtreeUsesAnyBinder(nb, {rf.indexBinder!});
          result = identical(rf, f) && identical(nd, f.data) && identical(nb, f.body) && !dropUnusedIdx
              ? f
              : (dropUnusedIdx ? ForX(rf.binder, nd, nb) : rf.withParts(nd, nb));
        case MapX m:
          var diff = false;
          final items = <X>[];
          for (final it in m.items) {
            final ni = walk(it, enclosingBinders: enclosingBinders);
            if (!identical(ni, it)) diff = true;
            items.add(ni);
          }
          result = diff ? MapX(m.keys, items) : m;
        case TypedListX tl:
          final isWidgetList = isWidgetTypedList(tl);
          var diff = false;
          final items = <X>[];
          for (final it in tl.items) {
            final ni = isWidgetList
                ? walk(it, directBinders: directBinders, enclosingBinders: enclosingBinders)
                : walk(it, enclosingBinders: enclosingBinders);
            if (!identical(ni, it)) diff = true;
            items.add(ni);
          }
          final nextTyped = diff ? TypedListX(tl.elementType, items) : tl;
          result = isWidgetList ? deduplicateSiblingKeys(nextTyped) : nextTyped;
        case ListX l:
          var diff = false;
          final items = <X>[];
          for (final it in l.items) {
            final ni = walk(it, directBinders: directBinders, enclosingBinders: enclosingBinders);
            if (!identical(ni, it)) diff = true;
            items.add(ni);
          }
          final nextList = diff ? ListX(items, flexOrder: l.flexOrder) : l;
          result = deduplicateSiblingKeys(nextList);
        case RecordX r:
          var diff = false;
          final fields = <(String, X)>[];
          for (final (k, v) in r.fields) {
            final nv = walk(v, enclosingBinders: enclosingBinders);
            if (!identical(nv, v)) diff = true;
            fields.add((k, nv));
          }
          result = diff ? RecordX(fields) : r;
        default:
          result = x;
      }
      visitedByBinders[x]![binderKey] = result;
      return result;
    }

    _tree = walk(_tree!);
    _nextSkId = nextKeyId;
  }

  /// Runs [_keyDynamicStatefulBoundaries] on an arbitrary synthetic widget AST
  /// (used by unit tests to exercise direct `Pick`/`Sel`/`ForX` boundaries).
  X keyDynamicStatefulBoundariesForTest(
    X root, {
    Set<String> knownStableVars = const {},
    Set<String> knownWidthVars = const {},
    Set<String> knownFiniteWidthVars = const {},
    bool onlyUpgradeExistingSk = false,
  }) {
    final prev = _tree;
    final prevSk = _skClassName;
    final prevHostIds = Set<String>.from(_hostPageIds);
    _tree = root;
    _skClassName = '_Sk';
    _hostPageIds.clear();
    try {
      _keyDynamicStatefulBoundaries(
        onlyUpgradeExistingSk: onlyUpgradeExistingSk,
        knownStableVars: knownStableVars,
        knownWidthVars: knownWidthVars,
        knownFiniteWidthVars: knownFiniteWidthVars,
      );
      return _tree!;
    } finally {
      _tree = prev;
      _skClassName = prevSk;
      _hostPageIds
        ..clear()
        ..addAll(prevHostIds);
    }
  }

  /// Exercises `_mergeAll` / `_mergeList` directly on synthetic `flexOrder`
  /// lists (used by unit tests to verify structural `disjointTags` provenance
  /// in band and variant fallback modes).
  ListX mergeFlexOrderListsForTest(List<ListX> lists, {bool state = true}) {
    final prevBands = _bandStarts;
    final prevBase = _baseBand;
    final prevVars = _variants;
    final prevCaches = _bandCaches;
    _bandStarts = state ? const [0] : const [0, 501];
    _baseBand = 0;
    _variants = state ? _Variants([_Group('a:hover', anim: false)]) : null;
    _bandCaches ??= _LoweringCache(_owned, this);
    try {
      return _mergeAll(lists) as ListX;
    } finally {
      _bandStarts = prevBands;
      _baseBand = prevBase;
      _variants = prevVars;
      _bandCaches = prevCaches;
    }
  }

  /// Unifies 0-param post-state `_Def` widgets whose lowered bodies became
  /// structurally identical after pure-states lowering and `!=` -> `==` /
  /// `<details open>` normalization (e.g. initially-checked radio cards or
  /// initially-open `<details>` panels).
  void _unifyPostStateDefs() {
    if (_defs.length < 2 || _tree == null) return;
    final scopePfx = _screenScopeClass == null ? null : '${_screenScopeClass!}.of(context).';

    X unwrap(X x) {
      var cur = x;
      while (cur is Ref) {
        cur = cur.call ?? cur.body;
      }
      return cur;
    }

    // Track defs called in root `_tree`, inside `ForX.data`, inside a `Fn`
    // shadowing `context`, or with non-empty call args (unsafe to rewrite).
    final unsafeScopeCall = <String>{};
    final hasNonEmptyCallArgs = <String>{};
    void scanCalls(X x, Set<X> seen, {required bool canReadScope}) {
      if (!seen.add(x)) return;
      switch (x) {
        case Ref r:
          scanCalls(r.call ?? r.body, seen, canReadScope: canReadScope);
        case Sel s:
          scanCalls(s.flag, seen, canReadScope: canReadScope);
          scanCalls(s.on, seen, canReadScope: canReadScope);
          scanCalls(s.off, seen, canReadScope: canReadScope);
        case Call c:
          if (!canReadScope) unsafeScopeCall.add(c.name);
          if (c.pos.isNotEmpty || c.named.isNotEmpty) hasNonEmptyCallArgs.add(c.name);
          for (final p in c.pos) {
            scanCalls(p, seen, canReadScope: canReadScope);
          }
          for (final v in c.named.values) {
            scanCalls(v, seen, canReadScope: canReadScope);
          }
        case ListX l:
          for (final it in l.items) {
            scanCalls(it, seen, canReadScope: canReadScope);
          }
        case Named nm:
          scanCalls(nm.inner, seen, canReadScope: canReadScope);
        case Fn f:
          final shadowsCtx = RegExp(r'\bcontext\b').hasMatch(f.params);
          scanCalls(f.body, seen, canReadScope: canReadScope && !shadowsCtx);
        case Then t:
          scanCalls(t.target, seen, canReadScope: canReadScope);
        case Pick p:
          for (final (_, v) in p.runs) {
            scanCalls(v, seen, canReadScope: canReadScope);
          }
        case Cond c:
          scanCalls(c.item, seen, canReadScope: canReadScope);
        case ForX f:
          if (f.data != null) scanCalls(f.data!, seen, canReadScope: false);
          scanCalls(f.body, seen, canReadScope: canReadScope);
        case RecordX r:
          for (final (_, v) in r.fields) {
            scanCalls(v, seen, canReadScope: canReadScope);
          }
        default:
      }
    }

    scanCalls(_tree!, Set<X>.identity(), canReadScope: false);
    for (final d in _defs) {
      scanCalls(d.body, Set<X>.identity(), canReadScope: true);
    }

    final removed = <String>{};
    final intSlotRx = RegExp(
      r'^(.+\.value\s*(?:==|=)\s*)(-?\d+)((?:;\s*(?:return null;\s*\}\)\}|\}?))?)$',
      dotAll: true,
    );

    for (var i = 0; i < _defs.length; i++) {
      final d1 = _defs[i];
      if (removed.contains(d1.name)) continue;
      if (d1.params.isNotEmpty ||
          d1.owners.isNotEmpty ||
          d1.subst.isNotEmpty ||
          d1.silent.isNotEmpty ||
          d1.localStates.isNotEmpty ||
          d1.localGroups.isNotEmpty ||
          d1.localDisclosures.length > 1 ||
          (d1.localDisclosures.isNotEmpty && d1.sources.length > 1) ||
          hasNonEmptyCallArgs.contains(d1.name)) {
        continue;
      }
      final isDisc = d1.localDisclosures.length == 1;
      final group = <_Def>[d1];
      for (var j = i + 1; j < _defs.length; j++) {
        final d2 = _defs[j];
        if (removed.contains(d2.name)) continue;
        if (d2.params.isNotEmpty ||
            d2.owners.isNotEmpty ||
            d2.subst.isNotEmpty ||
            d2.silent.isNotEmpty ||
            d2.localStates.isNotEmpty ||
            d2.localGroups.isNotEmpty ||
            d2.localDisclosures.length != d1.localDisclosures.length ||
            (isDisc && d2.sources.length > 1) ||
            hasNonEmptyCallArgs.contains(d2.name)) {
          continue;
        }
        if (isDisc && d2.localDisclosures.single.fieldName != d1.localDisclosures.single.fieldName) continue;
        group.add(d2);
      }
      if (group.length < 2) continue;

      // Pairwise exact structural diff against `d1` (requiring >= 8 widgets so
      // we only unify substantial widgets like radio cards / disclosure rows).
      if (_widgets(d1.body) < 8) continue;

      final reserved = <String>{
        ..._reservedParams,
        ..._lexicalBinders(d1.body),
        'state',
        'width',
        'colors',
        'theme',
        'widget',
        'context',
        if (isDisc) d1.localDisclosures.single.fieldName,
      };
      var didUnify = false;

      for (final d2 in group.skip(1)) {
        final usedNames = Set<String>.from(reserved);
        final seriesMap = <String, ({String name, String type, X v1, X v2})>{};
        final paramList = <({String name, String type, X v1, X v2})>[];
        var ok = true;

        String? claimParam(String base) {
          var cand = base;
          if (!RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(cand) || usedNames.contains(cand) || tokens.isTaken(cand)) {
            cand = '';
            for (var s = 1; s <= 26; s++) {
              final c = '$base${_alphaSuffix(s)}';
              if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(c) && !usedNames.contains(c) && !tokens.isTaken(c)) {
                cand = c;
                break;
              }
            }
          }
          if (cand.isEmpty) return null;
          usedNames.add(cand);
          return cand;
        }

        String? getOrAddParam(String type, String baseRole, X v1, X v2) {
          final key = '$type|${_exprKey(v1)}|${_exprKey(v2)}';
          if (seriesMap[key] case final hit?) return hit.name;
          if (paramList.length >= _maxExtractedParams - (isDisc ? 1 : 0)) {
            ok = false;
            return null;
          }
          final pName = claimParam(baseRole);
          if (pName == null) {
            ok = false;
            return null;
          }
          final rec = (name: pName, type: type, v1: v1, v2: v2);
          seriesMap[key] = rec;
          paramList.add(rec);
          return pName;
        }

        String? diffCodeExpr(String s1, String s2) {
          if (s1 == s2) return s1;
          // 1) Integer index in `...Index.value = k` or `...Index.value == k`.
          final m1 = intSlotRx.firstMatch(s1.trim());
          final m2 = intSlotRx.firstMatch(s2.trim());
          if (m1 != null && m2 != null && m1[1] == m2[1] && m1[3] == m2[3] && m1[2] != m2[2]) {
            final p = getOrAddParam('int', 'index', Lit(m1[2]!), Lit(m2[2]!));
            if (p == null) return null;
            final ref = isDisc ? 'widget.$p' : p;
            return '${m1[1]!}$ref${m1[3]!}';
          }
          // 2) `ValueNotifier<bool>` controller field difference (only when
          //    every call site of both defs is safely beneath `_StateScope`).
          if (scopePfx != null &&
              !unsafeScopeCall.contains(d1.name) &&
              !unsafeScopeCall.contains(d2.name) &&
              s1.contains(scopePfx) &&
              s2.contains(scopePfx)) {
            final fieldRx = RegExp('${RegExp.escape(scopePfx)}([A-Za-z_][A-Za-z0-9_]*)\\b');
            final ms1 = fieldRx.allMatches(s1).toList();
            final ms2 = fieldRx.allMatches(s2).toList();
            if (ms1.length == 1 && ms2.length == 1) {
              final f1 = ms1.single[1]!;
              final f2 = ms2.single[1]!;
              if (f1 != f2 &&
                  _controllerBoolNotifierFields.contains(f1) &&
                  _controllerBoolNotifierFields.contains(f2)) {
                final before1 = s1.substring(0, ms1.single.start);
                final after1 = s1.substring(ms1.single.end);
                final before2 = s2.substring(0, ms2.single.start);
                final after2 = s2.substring(ms2.single.end);
                if (before1 == before2 && after1 == after2) {
                  final p = getOrAddParam(
                    'ValueNotifier<bool>',
                    'focusVisible',
                    Lit('$scopePfx$f1', k: false),
                    Lit('$scopePfx$f2', k: false),
                  );
                  if (p == null) return null;
                  final ref = isDisc ? 'widget.$p' : p;
                  return '$before1$ref$after1';
                }
              }
            }
          }
          return null;
        }

        X? au(X rawA, X rawB, String roleHint) {
          if (!ok) return null;
          final a = unwrap(rawA), b = unwrap(rawB);
          if (_exprKey(a) == _exprKey(b)) return a;
          switch ((a, b)) {
            case (Lit l1, Lit l2):
              if (l1.stringValue != null && l2.stringValue != null) {
                final p = getOrAddParam('String', roleHint, l1, l2);
                if (p == null) return null;
                return Param(isDisc ? 'widget.$p' : p);
              }
              final codeDiff = diffCodeExpr(l1.code, l2.code);
              if (codeDiff != null) return Lit(codeDiff, k: false);
              ok = false;
              return null;
            case (Param p1, Param p2):
              final codeDiff = diffCodeExpr(p1.name, p2.name);
              if (codeDiff != null) return Param(codeDiff);
              ok = false;
              return null;
            case (Sel s1, Sel s2) when s1.renames.isEmpty && s2.renames.isEmpty:
              final nf = au(s1.flag, s2.flag, 'flag');
              final no = au(s1.on, s2.on, roleHint);
              final noff = au(s1.off, s2.off, roleHint);
              if (!ok || nf == null || no == null || noff == null) return null;
              return Sel(s1.attr, nf, no, noff);
            case (Call c1, Call c2)
                when c1.name == c2.name &&
                    c1.name != paletteColorCall &&
                    c1.ctorConst == c2.ctorConst &&
                    c1.hostCall == c2.hostCall &&
                    c1.pos.length == c2.pos.length &&
                    c1.named.length == c2.named.length &&
                    c1.named.keys.every(c2.named.containsKey):
              final pos = <X>[];
              for (var k = 0; k < c1.pos.length; k++) {
                final m = au(c1.pos[k], c2.pos[k], c1.name == 'Text' ? 'text' : roleHint);
                if (!ok || m == null) return null;
                pos.add(m);
              }
              final named = <String, X>{};
              for (final k in c1.named.keys) {
                final m = au(c1.named[k]!, c2.named[k]!, _RepeatLoops._isLegalRecordField(k) ? k : roleHint);
                if (!ok || m == null) return null;
                named[k] = m;
              }
              return c1.rebuild(pos: pos, named: named);
            case (TypedListX l1, TypedListX l2)
                when l1.elementType == l2.elementType && l1.items.length == l2.items.length:
              final items = <X>[];
              for (var k = 0; k < l1.items.length; k++) {
                final m = au(l1.items[k], l2.items[k], roleHint);
                if (!ok || m == null) return null;
                items.add(m);
              }
              return TypedListX(l1.elementType, items);
            case (ListX l1, ListX l2)
                when l1 is! MapX &&
                    l2 is! MapX &&
                    l1 is! TypedListX &&
                    l2 is! TypedListX &&
                    l1.items.length == l2.items.length:
              final items = <X>[];
              for (var k = 0; k < l1.items.length; k++) {
                final m = au(l1.items[k], l2.items[k], roleHint);
                if (!ok || m == null) return null;
                items.add(m);
              }
              return ListX(items);
            case (Named n1, Named n2) when n1.name == n2.name:
              final m = au(n1.inner, n2.inner, roleHint);
              return m == null ? null : Named(n1.name, m);
            case (Fn f1, Fn f2) when f1.params == f2.params:
              final m = au(f1.body, f2.body, roleHint);
              return m == null ? null : Fn(f1.params, m);
            case (Then t1, Then t2) when t1.suffix == t2.suffix:
              final m = au(t1.target, t2.target, roleHint);
              return m == null ? null : Then(m, t1.suffix);
            case (Cond c1, Cond c2):
              final testDiff = diffCodeExpr(c1.test, c2.test);
              if (testDiff == null) {
                ok = false;
                return null;
              }
              final m = au(c1.item, c2.item, roleHint);
              return m == null ? null : Cond(testDiff, m, emitterOwned: c1.emitterOwned && c2.emitterOwned);
            case (Pick p1, Pick p2) when p1.runs.length == p2.runs.length:
              final runs = <(int, X)>[];
              for (var k = 0; k < p1.runs.length; k++) {
                if (p1.runs[k].$1 != p2.runs[k].$1) {
                  ok = false;
                  return null;
                }
                final m = au(p1.runs[k].$2, p2.runs[k].$2, roleHint);
                if (!ok || m == null) return null;
                runs.add((p1.runs[k].$1, m));
              }
              return Pick(runs, p1.tokens);
            default:
              ok = false;
              return null;
          }
        }

        final unifiedBody = au(d1.body, d2.body, 'text');
        if (!ok || unifiedBody == null) continue;

        String? initParamName;
        String? init1, init2;
        if (isDisc && d1.localDisclosures.single.initialExpr != d2.localDisclosures.single.initialExpr) {
          init1 = d1.localDisclosures.single.initialExpr;
          init2 = d2.localDisclosures.single.initialExpr;
          if ((init1 == 'true' || init1 == 'false') && (init2 == 'true' || init2 == 'false')) {
            initParamName = claimParam('initialOpen');
            if (initParamName == null) continue;
          } else {
            continue;
          }
        }

        // Commit unification of `d2` into `d1` (1-to-1 pair; clean & exact).
        for (final p in paramList) {
          tokens.reserve(p.name);
        }
        if (initParamName != null) tokens.reserve(initParamName);

        final nextParams = <(String, String)>[
          if (initParamName != null) (initParamName, 'bool'),
          for (final p in paramList) (p.name, p.type),
        ];
        final key1 = isDisc ? Call(_skClassName, pos: [Lit("'u_${d1.name}'")], ctorConst: true) : null;
        final key2 = isDisc ? Call(_skClassName, pos: [Lit("'u_${d2.name}'")], ctorConst: true) : null;
        if (isDisc) d1.acceptKey = true;
        final callArgs1 = <String, X>{
          if (key1 != null) 'key': key1,
          if (initParamName != null) initParamName: Lit(init1!),
          for (final p in paramList) p.name: p.v1,
        };
        final callArgs2 = <String, X>{
          if (key2 != null) 'key': key2,
          if (initParamName != null) initParamName: Lit(init2!),
          for (final p in paramList) p.name: p.v2,
        };

        d1.params
          ..clear()
          ..addAll(nextParams);
        d1.body = unifiedBody;
        if (initParamName != null) {
          final dis = d1.localDisclosures.single;
          d1.localDisclosures[0] = _LocalDisclosureSlot(
            dis.fieldName,
            'widget.$initParamName',
            isLate: true,
          );
        }
        removed.add(d2.name);

        X rewriteCalls(X x) => switch (x) {
          Ref r => () {
            if (r.call != null) {
              r.call = rewriteCalls(r.call!) as Call;
            } else {
              r.body = rewriteCalls(r.body);
            }
            return r;
          }(),
          Sel s => Sel(
            s.attr,
            rewriteCalls(s.flag),
            rewriteCalls(s.on),
            rewriteCalls(s.off),
            renames: s.renames,
            otherOn: s.otherOn,
          ),
          Call c when c.name == d1.name && c.pos.isEmpty && c.named.isEmpty =>
            Call(d1.name, named: callArgs1, ctorConst: c.ctorConst)..why = c.why,
          Call c when c.name == d2.name && c.pos.isEmpty && c.named.isEmpty =>
            Call(d1.name, named: callArgs2, ctorConst: c.ctorConst)..why = c.why,
          Call c => c.rebuild(
            pos: [for (final p in c.pos) rewriteCalls(p)],
            named: {for (final e in c.named.entries) e.key: rewriteCalls(e.value)},
          ),
          ListX l => l.rebuild([for (final it in l.items) rewriteCalls(it)]),
          Named nm => Named(nm.name, rewriteCalls(nm.inner)),
          Fn f => Fn(f.params, rewriteCalls(f.body)),
          Then t => Then(rewriteCalls(t.target), t.suffix),
          Pick p => Pick([for (final (w, v) in p.runs) (w, rewriteCalls(v))], p.tokens),
          Cond c => c.withItem(rewriteCalls(c.item)),
          ForX f => f.withParts(f.data == null ? null : rewriteCalls(f.data!), rewriteCalls(f.body)),
          RecordX r => RecordX([for (final (k, v) in r.fields) (k, rewriteCalls(v))]),
          _ => x,
        };

        _tree = rewriteCalls(_tree!);
        for (final other in _defs) {
          if (removed.contains(other.name)) continue;
          other.body = rewriteCalls(other.body);
        }
        didUnify = true;
        break; // Re-run only pairwise cleanly per outer def.
      }
      if (didUnify) {
        _resetConstCaches(d1.body);
      }
    }

    if (removed.isNotEmpty) {
      _defs.removeWhere((d) => removed.contains(d.name));
      _resetConstCaches(_tree!);
      for (final d in _defs) {
        _resetConstCaches(d.body);
      }
    }
  }

  String _renderDef(_Def d, {_StyleSheet? sheet, Set<String>? claimedStateClasses}) {
    final stateful = d.isStateful;
    final renderSubst = stateful
        ? (Map<X, X>.identity()
            ..addAll({
              for (final e in d.subst.entries)
                e.key: switch (e.value) {
                  Param p => Param('widget.${p.name}'),
                  Then(target: final Param p, suffix: '!') => Then(Param('widget.${p.name}'), '!'),
                  _ => e.value,
                },
            }))
        : d.subst;
    final renderOwners = stateful
        ? {for (final e in d.owners.entries) e.key: 'widget.${e.value}'}
        : d.owners;
    final prev = X.subst, prevSilent = X.silent, prevOwners = X.owners;
    X.subst = renderSubst;
    X.silent = d.silent;
    X.owners = renderOwners;
    final reservedDefNames = {
      'context',
      'width',
      'height',
      'size',
      'styles',
      'pictures',
      for (final p in d.params) p.$1,
      for (final s in d.localStates) ...s.fieldNames,
      for (final g in d.localGroups) g.fieldName,
      for (final dis in d.localDisclosures) dis.fieldName,
    };
    final (hoistedLocals, body) = _renderWithHoistedLocals(
      d.body,
      reserved: reservedDefNames,
      sheet: sheet,
      ctx: _StyleSheet._cleanCtx(d.name),
      subst: renderSubst,
      owners: renderOwners,
    );
    X.subst = prev;
    X.silent = prevSilent;
    X.owners = prevOwners;
    final (locals, ret) = readSizeOnceBlock(hoistedLocals, body, reserved: reservedDefNames);
    final ctorArgs = [
      if (d.acceptKey) 'super.key',
      for (final p in d.params) p.$2.endsWith('?') ? 'this.${p.$1}' : 'required this.${p.$1}',
    ];
    final ctor = ctorArgs.isEmpty ? 'const ${d.name}();' : 'const ${d.name}({${ctorArgs.join(', ')}});';
    final doc = d.doc;
    if (!stateful) {
      return [
        if (doc != null) '/// ${doc.endsWith('.') ? doc : '$doc.'}',
        'class ${d.name} extends StatelessWidget {',
        '  $ctor',
        if (d.params.isNotEmpty) '',
        for (final p in d.params) '  final ${p.$2} ${p.$1};',
        '',
        '  @override',
        '  Widget build(BuildContext context) {',
        for (final l in locals) '    $l',
        '    return $ret;',
        '  }',
        '}',
      ].join('\n');
    }
    final existingNames = {
      ..._libraryReservedNames(excludeStateOf: d),
      ...?claimedStateClasses,
    };
    var stateClass = '${d.name}State';
    if (existingNames.contains(stateClass)) {
      stateClass = '${d.name}WidgetState';
      for (var n = 2; existingNames.contains(stateClass); n++) {
        stateClass = '${d.name}WidgetState$n';
      }
    }
    claimedStateClasses?.add(stateClass);
    final focusNodes = [for (final s in d.localStates) if (s.needsFocusNode) s.focusNodeField];
    final trackedSets = [
      for (final s in d.localStates) ...[
        if (s.hover) s.hoverDevicesField,
        if (s.press) s.pressPointersField,
      ],
    ];
    return [
      if (doc != null) '/// ${doc.endsWith('.') ? doc : '$doc.'}',
      'class ${d.name} extends StatefulWidget {',
      '  $ctor',
      if (d.params.isNotEmpty) '',
      for (final p in d.params) '  final ${p.$2} ${p.$1};',
      '',
      '  @override',
      '  State<${d.name}> createState() => $stateClass();',
      '}',
      '',
      'class $stateClass extends State<${d.name}> {',
      for (final g in d.localGroups) '  var ${g.fieldName} = ${g.initialIndex};',
      for (final dis in d.localDisclosures)
        dis.isLate ? '  late var ${dis.fieldName} = ${dis.initialExpr};' : '  var ${dis.fieldName} = ${dis.initialExpr};',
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

  // ---------------------------------------------------------------- paint

  ScreenVars _buildScreenVars() {
    final constColors = <String, ({String field, int argb})>{};
    final constLengths = <String, ({String field, double px})>{};
    final themedColors = <String, ({String field, int light, int dark})>{};
    final constNames = DartNames({'light', 'dark', 'of'});
    final themedNames = DartNames({'light', 'dark', 'of'});

    for (final MapEntry(:key, :value) in page.tokens.entries) {
      final rawId = _Text._identifier(key);
      if (rawId == null) continue;
      final lightArgb = cssColor(value);
      final darkVal = page.darkTokens[key];
      if (lightArgb != null && lightArgb >>> 24 > 0) {
        final darkArgb = darkVal == null ? null : cssColor(darkVal);
        if (darkArgb != null && darkArgb >>> 24 > 0 && darkArgb != lightArgb) {
          final field = themedNames.claim(rawId);
          themedColors[key] = (field: field, light: lightArgb, dark: darkArgb);
        } else if (darkVal == null) {
          final field = constNames.claim(rawId);
          constColors[key] = (field: field, argb: lightArgb);
        }
        continue;
      }
      if (darkVal == null) {
        final len = parseLen(value);
        if (len != null && len.isPx && len.px > 0) {
          final field = constNames.claim(rawId);
          constLengths[key] = (field: field, px: len.px);
        }
      }
    }

    // Build unambiguous value maps (only when exactly ONE `:root` variable holds that value).
    final constByArgb = <int, String?>{};
    for (final e in constColors.entries) {
      constByArgb[e.value.argb] = constByArgb.containsKey(e.value.argb) ? null : e.key;
    }
    final uniqueConst = <int, String>{
      for (final e in constByArgb.entries)
        if (e.value != null) e.key: e.value!,
    };
    final themedByPair = <(int, int), String>{};
    for (final e in themedColors.entries) {
      final pair = (e.value.light, e.value.dark);
      themedByPair.putIfAbsent(pair, () => e.key);
    }
    return ScreenVars(
      screenClass: screenClass,
      constColors: constColors,
      constLengths: constLengths,
      themedColors: themedColors,
      uniqueConstColorByArgb: uniqueConst,
      uniqueThemedColorByPair: themedByPair,
    );
  }

  X? _color(String? v) {
    final c = cssColor(v);
    if (c == null) return null;
    final colorCall = Call('Color', pos: [Lit('0x${c.toRadixString(16).padLeft(8, '0').toUpperCase()}')]);
    String? cssVar;
    ScreenVars? ownerVars;
    if (options.sourceShapeOnly) {
      final src = _useNode?.vars[_colorProp];
      if (src != null) {
        final cc = screenVars.constColors[src];
        if (cc != null && cc.argb == c) {
          cssVar = src;
          ownerVars = screenVars;
        } else {
          final tc = screenVars.themedColors[src];
          if (tc != null && (tc.light == c || tc.dark == c)) {
            cssVar = src;
          }
        }
      } else if (c >>> 24 > 0) {
        final uniq = screenVars.uniqueConstColorByArgb[c];
        if (uniq != null) {
          cssVar = uniq;
          ownerVars = screenVars;
        }
      }
    }
    return Tok(
      tokens,
      'c',
      colorCall,
      use: _useOf(_useNode, _colorProp),
      cssVar: cssVar,
      screenVars: ownerVars,
    );
  }

  /// Whether [n] has a sticky child in view, whose block it is.
  bool _holdsSticky(Node n) => n.elementKids.any((k) => k['position'] == 'sticky' && !_hidden(k));

  /// Whether [n] scrolls what runs past it on either axis.
  bool _scrolls(Node n) => _scrollsOn(n, 'x') || _scrollsOn(n, 'y');

  bool _scrollsOn(Node n, String side) => const {'auto', 'scroll'}.contains(n['overflow-$side'] ?? n['overflow']);

  static bool _hasScrollFlexChild(X? x) => switch (x) {
    null => false,
    Ref r => _hasScrollFlexChild(r.body),
    Call c when const {'Expanded', 'Flexible', 'Spacer'}.contains(c.name) => true,
    _ => false,
  };

  static X? _unwrapScrollChild(X? x) => switch (x) {
    Ref r => _unwrapScrollChild(r.body),
    Call c
        when const {
          'Padding',
          'DecoratedBox',
          'ColoredBox',
          'Container',
          'KeyedSubtree',
          'MouseRegion',
          'StateOwner',
          'StateToggle',
          'IntrinsicHeight',
          'ConstrainedBox',
          'DefaultTextStyle',
          'DefaultTextStyle.merge',
        }.contains(c.name) =>
      _unwrapScrollChild(c.named['child']),
    _ => x,
  };

  static bool _isNonFlexingAxis(X? x, {required bool horizontal}) {
    final inner = _unwrapScrollChild(x);
    final want = horizontal ? 'Row' : 'Column';
    if (inner case final Call c when c.name == want) {
      final kids = c.named['children'];
      return kids is ListX && !kids.items.any(_hasScrollFlexChild);
    }
    return false;
  }

  /// Whether [x] is a `Column` whose children stand at its top, each as deep
  /// as it likes: it looks the same however much deeper it is made.
  static bool _restsAtTop(X? x) => switch (x) {
    Ref r => _restsAtTop(r.body),
    Call(name: 'Padding', :final named) => _restsAtTop(named['child']),
    Call(name: 'Column', :final named) =>
      const {null, 'MainAxisAlignment.start'}.contains(named['mainAxisAlignment']?.render(true)) &&
          _isNonFlexingAxis(x, horizontal: false),
    _ => false,
  };

  /// [x] without the box that lets a column run past a stated height: a
  /// vertical scroll view asks for no height. The box holds what is in it to
  /// that height at least, which only a column that [_restsAtTop] can lose.
  static X _withoutTallBox(X x) => switch (x) {
    Call(name: 'OverflowBox', :final named)
        when named['maxWidth'] == null &&
            named['maxHeight']?.render(true) == 'double.infinity' &&
            named['alignment']?.render(true) == 'Alignment.topLeft' &&
            (named['minHeight']?.render(true) == '0' || _restsAtTop(named['child'])) =>
      named['child'] ?? x,
    Call(name: 'Padding', :final named) when named['child'] != null => Call(
      'Padding',
      named: {...named, 'child': _withoutTallBox(named['child']!)},
    ),
    _ => x,
  };

  /// The boxes as deep at least as what they scroll in (`min-height: 100%`).
  /// The scroller ([_scroller]) sees to it, which alone can name that depth: the
  /// box may also stand in a state or a band where it is another.
  final Set<Node> _portFillers = Set.identity();

  /// Whether [k] is all that scrolls down in [n], of the depth [n] is given,
  /// and is no less deep than it.
  bool _fillsPort(Node n, Node k) {
    final least = parseLen(k['min-height']);
    return !options.referenceOnly &&
        _scrollsOn(n, 'y') &&
        !_scrollsOn(n, 'x') &&
        !_holdsSticky(n) &&
        n['pointer-events'] != 'none' &&
        !_Grid._hasStickyOrScroll(k) &&
        (_padding(n) + _border(n)).v == 0 &&
        least != null &&
        least.share == 1 &&
        least.px == 0 &&
        !least.viewport &&
        (_borderBox(k) || (_padding(k) + _border(k)).v == 0) &&
        (_bb(k, 'height', horizontal: false)?.isAuto ?? true) &&
        (k['max-height'] ?? 'none') == 'none' &&
        !_hasIntrinsicMeasuringAncestor(n);
  }

  bool _canNativeScroll(Node n, X child, {required bool horizontal}) {
    if (options.referenceOnly || _holdsSticky(n) || n['pointer-events'] == 'none') return false;
    if (n.elementKids.any(_Grid._hasStickyOrScroll)) return false;
    final inner = _unwrapScrollChild(child);
    if (horizontal) {
      return _isNonFlexingAxis(child, horizontal: true);
    } else {
      // Vertical inner scroller needs a bounded height so SingleChildScrollView doesn't throw.
      final h = _bb(n, 'height', horizontal: false);
      final mh = _bb(n, 'max-height', horizontal: false);
      final fixedInsetH = n['position'] == 'fixed' &&
          (parseLen(n['top'])?.isFixed ?? false) &&
          (parseLen(n['bottom'])?.isFixed ?? false);
      final boundedH = (h != null && h.isFixed) || (mh != null && mh.isFixed) || fixedInsetH;
      // One whose height its parent gives, or its content, holds nothing to it.
      if (!boundedH) return !_scrollsOn(n, 'x') && _restsAtTop(child);
      if (_isNonFlexingAxis(child, horizontal: false)) return true;
      return inner is Call && const {'Wrap', 'Text', 'Text.rich'}.contains(inner.name);
    }
  }

  /// [child] in a scrollport where [n] scrolls what runs past it, with the
  /// block of its sticky children inside it.
  X _scroller(Node n, X child) {
    // `auto` and `scroll` scroll what runs past the box; `hidden` and
    // `clip` only cut it (css-overflow-3 3.1). Laid out as the clip lays
    // it out, so at rest the picture is the same (css_box's ScrollBox).
    bool scrolls(String side) => _scrollsOn(n, side);
    final sx = scrolls('x'), sy = scrolls('y');
    if (sx || sy) {
      if (sy && !sx && !options.referenceOnly) {
        final bare = _withoutTallBox(child);
        if (!identical(bare, child) && _canNativeScroll(n, bare, horizontal: false)) child = bare;
      }
      if (sy && _inFlow(n).any(_portFillers.contains)) {
        final filler = Call(
          'ConstrainedBox',
          named: {
            'constraints': Call('BoxConstraints', named: {'minHeight': const Lit('box.maxHeight', k: false)}),
            'child': _withoutTallBox(child),
          },
        );
        return Call(
          'LayoutBuilder',
          named: {
            'builder': Fn('context, box', Call('SingleChildScrollView', named: {'child': filler})),
          },
        );
      }
      if ((sx != sy && _canNativeScroll(n, child, horizontal: sx)) ||
          (sx && sy && !options.referenceOnly && _canNativeScroll(n, child, horizontal: false))) {
        return Call(
          'SingleChildScrollView',
          named: {
            'scrollDirection': (sx && !sy) ? const Lit('Axis.horizontal') : null,
            'child': child,
          },
        );
      }
      _usesCssBox = true;
      // The block of its sticky children is its content box as it scrolls,
      // inside the scrollport, which is what holds them (css-position-3 3.4).
      if (_holdsSticky(n)) {
        final pad = _padding(n);
        child = Call('StickyBlock', named: {'inset': pad.isZero ? null : _insets(pad), 'child': child});
      }
      // `ScrollBox` lays its child out under the scrollport's own bounded
      // constraints so `furthestEdge` can measure overflow; guard a native
      // Flutter `Column`/`Row` inside `ScrollBox` with `OverflowBox` so
      // scrollable overflow never triggers RenderFlex overflow assertions.
      if (!options.referenceOnly) {
        final relaxY = sy && _isNonFlexingAxis(child, horizontal: false);
        final relaxX = sx && _isNonFlexingAxis(child, horizontal: true);
        if (relaxY || relaxX) {
          child = Call(
            'OverflowBox',
            named: {
              'alignment': const Lit('Alignment.topLeft'),
              if (relaxX) 'minWidth': const Lit('0'),
              if (relaxX) 'maxWidth': const Lit('double.infinity'),
              if (relaxY) 'minHeight': const Lit('0'),
              if (relaxY) 'maxHeight': const Lit('double.infinity'),
              'fit': const Lit('.deferToChild'),
              'child': child,
            },
          );
        }
      }
      child = Call(
        'ScrollBox',
        named: {
          'vertical': sy ? const Lit('true') : null,
          'horizontal': sx ? const Lit('true') : null,
          'takesPointer': n['pointer-events'] == 'none' ? const Lit('false') : null,
          'child': child,
        },
      );
    }
    return child;
  }

  // ---------------------------------------------------------------- grid

  // ------------------------------------------------------------- margins

  final Map<Node, (_MarginGroup, _MarginGroup)> _outerMargins = {};

  // ---------------------------------------------------------------- flow

  // ---------------------------------------------------------------- text

  // ---------------------------------------------------------------- inline

  // ---------------------------------------------------------------- flex

  // ---------------------------------------------------------------- positioned
}

/// A private widget: its name, its parameters (name, type), the subtree
/// its first use was and which of that subtree's leaves are parameters.
class _Def {
  _Def(
    this.name,
    List<(String, String)> params,
    this.body,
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
  X body;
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
      isDark = key == 'scheme:dark' || key.startsWith('scheme:dark ') || key.contains(' scheme:dark') {
    nonDarkAtoms = isDark ? {for (final a in atoms) if (a != 'scheme:dark') a} : atoms;
  }
  final String key;
  final bool anim;
  final String track;
  final double offset;
  final String? easing;
  final Set<String> atoms;
  final bool isDark;
  late final Set<String> nonDarkAtoms;

  static Set<String> _atomsOf(String key) {
    final out = <String>{};
    for (final part in key.split(' ')) {
      if (part.startsWith('scheme:')) {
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

final _simpleInterpIdentRx = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*)\}');
final _identContinueRx = RegExp(r'^[A-Za-z0-9_]');

/// Drops redundant `${ident}` interpolation braces inside non-raw Dart string
/// literals when a property-access identifier (e.g. `item.id`) has been renamed
/// to a flat identifier (`id`) not followed by an identifier character.
String _simplifyInterpolationBraces(String src) {
  final out = StringBuffer();
  var i = 0;
  int? quote;
  var raw = false;
  while (i < src.length) {
    final c = src.codeUnitAt(i);
    if (quote == null) {
      if ((c == 0x72 /* r */ ) && i + 1 < src.length) {
        final next = src.codeUnitAt(i + 1);
        if (next == 0x27 /* ' */ || next == 0x22 /* " */ ) {
          out.writeCharCode(c);
          out.writeCharCode(next);
          quote = next;
          raw = true;
          i += 2;
          continue;
        }
      }
      if (c == 0x27 /* ' */ || c == 0x22 /* " */ ) {
        quote = c;
        raw = false;
      }
      out.writeCharCode(c);
      i++;
      continue;
    }
    if (!raw && c == 0x5C /* \ */ && i + 1 < src.length) {
      out.writeCharCode(c);
      out.writeCharCode(src.codeUnitAt(i + 1));
      i += 2;
      continue;
    }
    if (c == quote) {
      quote = null;
      raw = false;
      out.writeCharCode(c);
      i++;
      continue;
    }
    if (!raw && c == 0x24 /* $ */ && i + 2 < src.length && src.codeUnitAt(i + 1) == 0x7B /* { */ ) {
      final m = _simpleInterpIdentRx.firstMatch(src.substring(i + 2));
      if (m != null) {
        final afterIdx = i + 2 + m.end;
        final followedByIdent =
            afterIdx < src.length && _identContinueRx.hasMatch(src.substring(afterIdx, afterIdx + 1));
        if (!followedByIdent) {
          out.write('\$${m[1]}');
          i = afterIdx;
          continue;
        }
      }
    }
    out.writeCharCode(c);
    i++;
  }
  return out.toString();
}
