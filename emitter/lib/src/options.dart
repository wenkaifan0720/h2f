import 'dart:io' show Platform;

import 'host_target.dart';
import 'layout/policy.dart';
import 'layout_paths.dart';

/// What the emitter was asked for.
class Options {
  const Options({
    this.hostTarget = HostTarget.standalone,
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

  /// Native application bindings, shared by every emitter for this package.
  final HostTarget hostTarget;

  /// These options with [keyedFamilies] as given.
  Options withKeyedFamilies(Set<String> families) => _copy(families, package);

  Options forPackage(String name) => _copy(keyedFamilies, name);

  Options _copy(Set<String> families, String? package) => Options(
    hostTarget: hostTarget,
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
