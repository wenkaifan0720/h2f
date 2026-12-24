part of '../emitter.dart';

/// Maximum number of constructor parameters permitted on any extracted
/// repeated component (intra-screen or cross-screen). Prevents unreadable
/// 10–20 parameter mega-widgets while allowing inner components to factor.
const int _maxExtractedParams = 5;

/// Value, geometry, paint, and runtime data constructors that are NOT UI
/// widgets and must not inflate a subtree's UI widget count.
const _nonWidgetCalls = {
  'TextStyle',
  'StrutStyle',
  'TextHeightBehavior',
  'BoxDecoration',
  'ShapeDecoration',
  'DecorationImage',
  'OuterShadow',
  'InnerShadow',
  'GradientBand',
  'EdgeInsets',
  'EdgeInsetsDirectional',
  'BorderRadius',
  'BorderRadiusDirectional',
  'Border',
  'BorderDirectional',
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
  'Curves',
  'Interval',
  'Matrix4',
  'Rect',
  'RRect',
  'Paint',
  'Path',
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
  'SvgAssetLoader',
  'AssetImage',
  'MemoryImage',
  'NetworkImage',
  'ImageFilter',
  'ColorFilter',
  'CssState',
  'Timing',
  'Steps',
  'Tween',
  'TweenSequence',
  'TweenSequenceItem',
  'CurveTween',
  'CurvedAnimation',
  'SingleActivator',
  'IconData',
  'FixedColumnWidth',
  'FlexColumnWidth',
  'IntrinsicColumnWidth',
  'FractionColumnWidth',
  'RoundedRectangleBorder',
  'CircleBorder',
  'StadiumBorder',
  'BeveledRectangleBorder',
  'ContinuousRectangleBorder',
};

/// ParentDataWidgets that must remain direct children of their Flex/Stack/
/// Tracks/Table/Float parent and therefore must never be the root of an
/// extracted StatelessWidget/StatefulWidget.
const _extractedRootParentDataWidgets = {
  'Flexible',
  'Expanded',
  'Spacer',
  'Positioned',
  'Positioned.fill',
  'FlexCell',
  'TrackCell',
  'TableCell',
  'FloatSlot',
};

/// Whether [c] constructs a visual/layout UI widget (excluding value/style
/// constructors and thin `ParentDataWidget` cell wrappers like `Flexible`,
/// `Expanded`, `Positioned`, `FlexCell`, `TrackCell`).
bool _isUiWidgetCall(Call c) {
  final base = c.name.contains('.') ? c.name.split('.').first : c.name;
  if (base.isEmpty) return false;
  final ch0 = base.codeUnitAt(0);
  final isTypeName =
      (ch0 >= 65 && ch0 <= 90) ||
      (ch0 == 95 && base.length > 1 && base.codeUnitAt(1) >= 65 && base.codeUnitAt(1) <= 90);
  return isTypeName &&
      !_nonWidgetCalls.contains(base) &&
      !RegExp(r'^_Sk\d*$').hasMatch(base) &&
      !_extractedRootParentDataWidgets.contains(c.name);
}

/// Counts real UI widgets in [x] (excluding value/style constructors like
/// `BoxDecoration`, `TextStyle`, `EdgeInsets`, `Color`, `TextSpan`).
/// Already-extracted `Ref`s (`r.call != null`) count as 1 widget, and
/// responsive/state forks (`Pick`, `Sel`) take the maximum branch rather than
/// summing duplicate branches.
int _uiWidgetCount(X x) => switch (x) {
  Ref r => r.call != null ? 1 : _uiWidgetCount(r.body),
  Sel s => math.max(_uiWidgetCount(s.on), _uiWidgetCount(s.off)),
  Call c =>
    (_isUiWidgetCall(c) ? 1 : 0) +
        c.pos.fold<int>(0, (s, i) => s + _uiWidgetCount(i)) +
        c.named.values.fold<int>(0, (s, i) => s + _uiWidgetCount(i)),
  ListX l => l.items.fold<int>(0, (s, i) => s + _uiWidgetCount(i)),
  Named nm => _uiWidgetCount(nm.inner),
  Fn f => _uiWidgetCount(f.body),
  Then t => _uiWidgetCount(t.target),
  Pick p => p.runs.fold<int>(0, (m, r) => math.max(m, _uiWidgetCount(r.$2))),
  Cond c => _uiWidgetCount(c.item),
  ForX f => _uiWidgetCount(f.body),
  _ => 0,
};

/// Transparent accessibility wrappers that must not hide a `ParentDataWidget`
/// child (`Positioned`, `Expanded`, `Flexible`) when checking extractability.
const _transparentSemanticWrappers = {
  'Semantics',
  'ExcludeSemantics',
  'MergeSemantics',
  'BlockSemantics',
  'IndexedSemantics',
};

/// Whether [x]'s effective root (peeling unextracted `Ref`, `Named`, `Cond`,
/// `Pick`, `Sel`, and transparent semantics wrappers) is a `ParentDataWidget`.
bool _hasParentDataRoot(X x) => switch (x) {
  Ref r => r.call == null && _hasParentDataRoot(r.body),
  Named nm => _hasParentDataRoot(nm.inner),
  Cond c => _hasParentDataRoot(c.item),
  Pick p => p.runs.any((r) => _hasParentDataRoot(r.$2)),
  Sel s => _hasParentDataRoot(s.on) || _hasParentDataRoot(s.off),
  Call c when _extractedRootParentDataWidgets.contains(c.name) => true,
  Call c when _transparentSemanticWrappers.contains(c.name) =>
    c.named['child'] != null && _hasParentDataRoot(c.named['child']!),
  _ => false,
};

/// Extracts all Dart parameter binder identifiers from a closure parameter list
/// like `context, box` or `BuildContext context, BoxConstraints box`.
List<String> _extractFnParamNames(String params) {
  final out = <String>[];
  var raw = params.trim();
  if (raw.startsWith('(') && raw.endsWith(')')) {
    raw = raw.substring(1, raw.length - 1);
  }
  for (final part in raw.split(',')) {
    final cleaned = part.replaceAll('{', '').replaceAll('}', '').replaceAll('[', '').replaceAll(']', '').trim();
    if (cleaned.isEmpty) continue;
    final beforeDefault = cleaned.split('=').first.trim();
    final tokens = beforeDefault.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) continue;
    final name = tokens.last;
    if (name != '_' && RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name)) {
      out.add(name);
    }
  }
  return out;
}

/// Collects all lexical binder identifiers (`ForX.binder` and `Fn.params`)
/// declared anywhere inside [root] (peeling unextracted `Ref`s) so newly
/// allocated widget field names never get shadowed by inner loops or closures.
Set<String> _lexicalBinders(X root) {
  final binders = <String>{};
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
        binders.addAll(_extractFnParamNames(f.params));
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
        if (f.binder.isNotEmpty && f.binder != '_') binders.add(f.binder);
        if (f.data != null) walk(f.data!);
        walk(f.body);
      case Tok t:
        walk(t.value);
      case Lit _ || Param _ || Tap _:
    }
  }

  walk(root);
  return binders;
}

/// Estimates how many forwarded state parameters (`hovered`, `pressed`,
/// `focused`, `checked`, `onToggle`, `selectedIndex`, `onSelect`, ...)
/// `_lowerLocalStatefulWidgets` / `_eliminateCssStates` will append to a
/// widget extracted from [root] due to reading enclosing `StateOwner`s
/// (mirroring `pure_states.dart` ambient-atom & scoped-signal scanning).
int _estimatedForwardedStateParams(X root, Map<String, _Def> defsByName) {
  final ambientAtoms = <String>{};
  final scopedSignals = <String>{};
  final visitedDefs = <String>{};

  void recordFreeKey(String key, bool insideOwner, bool insideToggle, bool insideGroup) {
    for (final part in key.split(' ')) {
      if (part.startsWith(':')) {
        if (!insideOwner) {
          for (final raw in part.substring(1).split(':')) {
            final base = raw.startsWith('!') ? raw.substring(1) : raw;
            if (base.isEmpty || base == 'target' || base == 'target-within') continue;
            ambientAtoms.add(base);
          }
        }
      } else if (part.startsWith('~toggle:')) {
        if (!insideToggle) scopedSignals.add('~toggleRead');
      } else if (part.startsWith('~group:')) {
        if (!insideGroup) scopedSignals.add('~groupRead');
      }
    }
  }

  void walk(X x, bool insideOwner, bool insideToggle, bool insideGroup, Map<X, Set<int>> seen) {
    final mask = (insideOwner ? 1 : 0) | (insideToggle ? 2 : 0) | (insideGroup ? 4 : 0);
    if (!(seen[x] ??= <int>{}).add(mask)) return;
    switch (x) {
      case Ref r:
        walk(r.call ?? r.body, insideOwner, insideToggle, insideGroup, seen);
      case Sel s:
        walk(s.flag, insideOwner, insideToggle, insideGroup, seen);
        walk(s.on, insideOwner, insideToggle, insideGroup, seen);
        walk(s.off, insideOwner, insideToggle, insideGroup, seen);
      case Call c when c.name == 'StateOwner':
        final inner = c.named['child'] ?? (c.named['builder'] is Fn ? (c.named['builder']! as Fn).body : null);
        if (c.named.containsKey('localToggle')) {
          if (inner != null) walk(inner, insideOwner, true, insideGroup, seen);
        } else if (c.named.containsKey('localGroup')) {
          if (inner != null) walk(inner, insideOwner, insideToggle, true, seen);
        } else {
          if (inner != null) walk(inner, true, insideToggle, insideGroup, seen);
        }
      case Call c when c.name == 'StateToggle':
        if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
          final raw = tLit.code.substring(1, tLit.code.length - 1);
          if (raw.startsWith('~toggle:') && !insideToggle) scopedSignals.add('~toggleWrite');
          if (raw.startsWith('~group:') && !insideGroup) scopedSignals.add('~groupWrite');
        }
        for (final v in c.named.values) {
          walk(v, insideOwner, insideToggle, insideGroup, seen);
        }
      case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
          c.pos.length >= 2 &&
          c.pos.last is MapX:
        for (final k in (c.pos.last as MapX).keys) {
          recordFreeKey(k, c.name == 'context.stateOf' ? true : insideOwner, insideToggle, insideGroup);
        }
        for (final p in c.pos) {
          walk(p, insideOwner, insideToggle, insideGroup, seen);
        }
        for (final v in c.named.values) {
          walk(v, insideOwner, insideToggle, insideGroup, seen);
        }
      case Call c when c.name == 'context.isOn' && c.pos.isNotEmpty:
        if (c.pos.first case final Lit kLit when kLit.code.length >= 2 && kLit.code.startsWith("'")) {
          recordFreeKey(kLit.code.substring(1, kLit.code.length - 1), insideOwner, insideToggle, insideGroup);
        }
      case Call c:
        if (!insideOwner && c.name.startsWith('_') && defsByName.containsKey(c.name) && visitedDefs.add(c.name)) {
          walk(defsByName[c.name]!.body, false, insideToggle, insideGroup, Map<X, Set<int>>.identity());
        }
        for (final p in c.pos) {
          walk(p, insideOwner, insideToggle, insideGroup, seen);
        }
        for (final v in c.named.values) {
          walk(v, insideOwner, insideToggle, insideGroup, seen);
        }
      case Cond c:
        for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
          recordFreeKey(m[1]!, insideOwner, insideToggle, insideGroup);
        }
        walk(c.item, insideOwner, insideToggle, insideGroup, seen);
      case ListX l:
        for (final i in l.items) {
          walk(i, insideOwner, insideToggle, insideGroup, seen);
        }
      case RecordX r:
        for (final (_, v) in r.fields) {
          walk(v, insideOwner, insideToggle, insideGroup, seen);
        }
      case Named nm:
        walk(nm.inner, insideOwner, insideToggle, insideGroup, seen);
      case Fn f:
        walk(f.body, insideOwner, insideToggle, insideGroup, seen);
      case Then t:
        walk(t.target, insideOwner, insideToggle, insideGroup, seen);
      case Pick p:
        for (final (_, v) in p.runs) {
          walk(v, insideOwner, insideToggle, insideGroup, seen);
        }
      case ForX f:
        if (f.data != null) walk(f.data!, insideOwner, insideToggle, insideGroup, seen);
        walk(f.body, insideOwner, insideToggle, insideGroup, seen);
      case Lit _ || Param _ || Tap _ || Tok _:
    }
  }

  walk(root, false, false, false, Map<X, Set<int>>.identity());
  return ambientAtoms.length + scopedSignals.length;
}

/// A typed leaf observed during cross-screen structural walking.
class _CrossLeaf {
  _CrossLeaf(
    this.x,
    this.key,
    this.type,
    this.role, {
    this.existingParam,
    this.inDynamicStyle = false,
    this.at = const [],
    this.kind,
    this.label,
  });

  final X x;
  final String key;
  final String type;
  final String role;
  final String? existingParam;
  final bool inDynamicStyle;
  final List<String> at;
  final String? kind;
  final String? label;

  _Leaf toEmitterLeaf() => _Leaf(x, key, type, role, at: at, kind: kind, label: label);
}

/// Either an unextracted substantial `Ref` or a stateless screen-local `_Def`
/// participating in cross-screen exact structural anti-unification.
class _CrossCandidate {
  _CrossCandidate({
    required this.emitter,
    required this.ref,
    required this.def,
    required this.body,
    required this.refDepth,
    required this.uiWidgets,
    required this.sig,
    required this.leaves,
    required this.comments,
    required this.paletteKeys,
    required this.hintName,
    required this.doc,
    this.componentName,
    this.sourceNodes = const [],
    this.declaredCallbacks = const {},
  });

  final Emitter emitter;
  final Ref? ref;
  final _Def? def;
  final X body;
  final int refDepth;
  final int uiWidgets;
  final String sig;
  final List<_CrossLeaf> leaves;
  final List<(X, String)> comments;
  final List<String> paletteKeys;
  final String hintName;
  final String? doc;
  final String? componentName;
  final List<Node> sourceNodes;
  final Set<String> declaredCallbacks;
}

/// A cross-screen component promoted to `components.dart` at the AST level.
class _PromotedCrossComp {
  _PromotedCrossComp({
    required this.pubName,
    required this.ownerEmitter,
    required this.params,
    required this.body,
    required this.subst,
    required this.silent,
    required this.doc,
    required this.sourceScreens,
  });

  final String pubName;
  final Emitter ownerEmitter;
  final List<(String, String)> params;
  final X body;
  final Map<X, X> subst;
  final Set<X> silent;
  final String? doc;
  final List<String> sourceScreens;
}

/// Cross-screen exact structural anti-unification on lowered `X` ASTs.
///
/// Unifies both unextracted substantial subtrees appearing once per screen
/// (e.g. shared status bars, top app bars, bottom nav bars, FABs) and
/// screen-local stateless `_Def` widgets across `>= 2` distinct screens when
/// their lowered widget trees are strictly structurally identical with `<= 5`
/// clean typed scalar parameters — verified by an exact Expansion Oracle on
/// every participating screen before committing.
class CrossScreenFactorer {
  CrossScreenFactorer._(this.emitters, this.names, this.sharedVars)
    : _svgByLocal = {
        for (final e in emitters) e: {for (final entry in e._svgs.entries) entry.value: entry.key},
      };

  final List<Emitter> emitters;
  final DartNames names;
  final ScreenVars? sharedVars;
  final Map<Emitter, Map<String, String>> _svgByLocal;

  final List<_PromotedCrossComp> _components = [];
  final Map<String, _Def> _oracleDefs = {};
  final Map<String, Map<String, String>> _oracleSvgByLocal = {};

  int get componentCount => _components.length;

  static final _emptyAppVars = ScreenVars(
    screenClass: 'App',
    constColors: const {},
    constLengths: const {},
    themedColors: const {},
    uniqueConstColorByArgb: const {},
    uniqueThemedColorByPair: const {},
    isAppShared: true,
  );

  static final _svgIdentRx = RegExp(r'^_svg\d+$');
  static final _imgIdentRx = RegExp(r'\b_img\d+\b');
  static final _privateIdentRx = RegExp(r'(?<![.\w])(_[A-Za-z][A-Za-z0-9_]*)\b');
  static final _bareIdentRx = RegExp(r'(?<![.\w])([A-Za-z_][A-Za-z0-9_]*)\b(?!\s*:)');
  static final _iconDataRx = RegExp(r'^Icons\.[a-z][A-Za-z0-9_]*$');
  static final _unsafeStateCodeRx = RegExp(
    r'\b(?:StateOwner|StateToggle|CssStates|StateScope|StateController|_state|_controller|'
    r'_wordJoiner|_unfocus|_Interact|_FocusWithin|_FocusState|_KeyframeDriver|'
    r'ValueListenableBuilder|ListenableBuilder|ValueNotifier)\b|'
    r'context\.(?:state|stateOf|isOn|keyframes)\b',
  );

  /// Runs bottom-up iterative cross-screen AST anti-unification across
  /// [emitters] and returns the factorer if any components were promoted.
  static CrossScreenFactorer? factor(List<Emitter> emitters, DartNames names, ScreenVars? sharedVars) {
    if (emitters.length < 2) return null;
    final f = CrossScreenFactorer._(emitters, names, sharedVars);
    f._run();
    return f._components.isEmpty ? null : f;
  }

  /// Phase 2: registers token votes inside promoted cross-screen component
  /// bodies before `tokens.frozen = true`.
  void countTokens() {
    final prevActive = ScreenVars.active;
    final prevInStyles = ScreenVars.inStylesFile;
    final prevSubst = X.subst;
    final prevSilent = X.silent;
    final prevOwners = X.owners;
    ScreenVars.active = sharedVars ?? _emptyAppVars;
    ScreenVars.inStylesFile = false;
    X.owners = null;
    try {
      for (final comp in _components) {
        X.subst = comp.subst;
        X.silent = comp.silent;
        comp.body.render(false);
      }
    } finally {
      X.subst = prevSubst;
      X.silent = prevSilent;
      X.owners = prevOwners;
      ScreenVars.active = prevActive;
      ScreenVars.inStylesFile = prevInStyles;
    }
  }

  /// Phase 3: records closed styles and invariant SVGs inside promoted
  /// cross-screen components into [sharedStyles] under all participating
  /// screens (`>= 2`) before `sharedStyles.freeze()`.
  void recordSharedStyles(SharedStyleSheet? sharedStyles) {
    if (sharedStyles == null) return;
    final prevActive = ScreenVars.active;
    final prevInStyles = ScreenVars.inStylesFile;
    final prevSubst = X.subst;
    final prevSilent = X.silent;
    final prevOwners = X.owners;
    ScreenVars.active = sharedVars ?? _emptyAppVars;
    ScreenVars.inStylesFile = false;
    X.owners = null;
    try {
      for (final comp in _components) {
        X.subst = comp.subst;
        X.silent = comp.silent;
        final sheet = _StyleSheet(
          comp.ownerEmitter,
          sharedStyles: sharedStyles,
          sharedOnly: true,
          recordScreenIds: comp.sourceScreens,
        )..prepareAssets();
        final reserved = _reservedNamesFor(comp);
        comp.ownerEmitter._renderWithHoistedLocals(
          comp.body,
          reserved: reserved,
          sheet: sheet,
          ctx: _StyleSheet._cleanCtx(comp.pubName),
          subst: comp.subst,
        );
      }
    } finally {
      X.subst = prevSubst;
      X.silent = prevSilent;
      X.owners = prevOwners;
      ScreenVars.active = prevActive;
      ScreenVars.inStylesFile = prevInStyles;
    }
  }

  /// Phase 4: emits all AST-promoted cross-screen components as public
  /// `StatelessWidget` declarations into [sharedComponents].
  void emitInto(SharedComponents sharedComponents, SharedStyleSheet? sharedStyles) {
    final prevActive = ScreenVars.active;
    final prevInStyles = ScreenVars.inStylesFile;
    final prevSubst = X.subst;
    final prevSilent = X.silent;
    final prevOwners = X.owners;
    ScreenVars.active = sharedVars ?? _emptyAppVars;
    ScreenVars.inStylesFile = false;
    X.owners = null;
    try {
      for (final comp in _components) {
        final ownerSvgs = _svgByLocal[comp.ownerEmitter]!;
        final sheet = sharedStyles == null
            ? null
            : (_StyleSheet(
                comp.ownerEmitter,
                sharedStyles: sharedStyles,
                sharedOnly: true,
                recordScreenIds: comp.sourceScreens,
              )..prepareAssets());
        // Replace any invariant `_svgN` not promoted to `shared_styles.dart`
        // with a private `_compSvgN` constant owned directly by `components.dart`.
        final bodyForRender = _rewriteUnsharedSvgs(
          comp.body,
          comp.subst,
          ownerSvgs,
          sharedStyles,
          sharedComponents,
        );
        X.subst = comp.subst;
        X.silent = comp.silent;
        final reserved = _reservedNamesFor(comp);
        final (hoistedLocals, renderedBody) = comp.ownerEmitter._renderWithHoistedLocals(
          bodyForRender,
          reserved: reserved,
          sheet: sheet,
          ctx: _StyleSheet._cleanCtx(comp.pubName),
          subst: comp.subst,
        );
        final (locals, ret) = readSizeOnceBlock(hoistedLocals, renderedBody, reserved: reserved);
        final ctorParams = [
          'super.key',
          for (final (pName, pType) in comp.params) pType.endsWith('?') ? 'this.$pName' : 'required this.$pName',
        ].join(', ');
        final doc = comp.doc;
        final decl = [
          if (doc != null) '/// ${doc.endsWith('.') ? doc : '$doc.'}',
          'class ${comp.pubName} extends StatelessWidget {',
          '  const ${comp.pubName}({$ctorParams});',
          if (comp.params.isNotEmpty) '',
          for (final (pName, pType) in comp.params) '  final $pType $pName;',
          '',
          '  @override',
          '  Widget build(BuildContext context) {',
          for (final l in locals) '    $l',
          '    return $ret;',
          '  }',
          '}',
        ].join('\n');
        sharedComponents.addPublicComponent(comp.pubName, decl);
      }
    } finally {
      X.subst = prevSubst;
      X.silent = prevSilent;
      X.owners = prevOwners;
      ScreenVars.active = prevActive;
      ScreenVars.inStylesFile = prevInStyles;
    }
  }

  static Set<String> _reservedNamesFor(_PromotedCrossComp comp) => {
    'context',
    'width',
    'height',
    'size',
    'styles',
    'pictures',
    for (final (pName, _) in comp.params) pName,
  };

  /// Copies only the spine needed to replace invariant screen-local `_svgN`
  /// literals that are NOT promoted into [sharedStyles] with private
  /// `_compSvgN` constants on [sharedComponents], preserving `k: true` (`const`)
  /// and identity of all `subst` keys.
  X _rewriteUnsharedSvgs(
    X root,
    Map<X, X> subst,
    Map<String, String> ownerSvgs,
    SharedStyleSheet? sharedStyles,
    SharedComponents sharedComponents,
  ) {
    if (ownerSvgs.isEmpty) return root;
    X walk(X x) {
      if (subst.containsKey(x)) return x;
      switch (x) {
        case Lit l:
          final raw = ownerSvgs[l.code];
          if (raw != null && (sharedStyles == null || sharedStyles.promotedSvg(raw) == null)) {
            return Lit(sharedComponents.addPrivateSvg(raw), k: true);
          }
          return l;
        case Sel s:
          final nf = walk(s.flag);
          final no = walk(s.on);
          final nof = walk(s.off);
          return identical(nf, s.flag) && identical(no, s.on) && identical(nof, s.off)
              ? s
              : Sel(s.attr, nf, no, nof, renames: s.renames, otherOn: s.otherOn);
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
        case Named nm:
          final ni = walk(nm.inner);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Ref r:
          if (r.call != null) {
            final nc = walk(r.call!);
            if (identical(nc, r.call)) return r;
            return Ref(
              r.body,
              hint: r.hint,
              forced: r.forced,
              name: r.name,
              id: r.id,
              extractable: r.extractable,
              pinned: r.pinned,
              paintBoundary: r.paintBoundary,
            )..call = nc as Call;
          }
          final nb = walk(r.body);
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
        case Fn f:
          final nb = walk(f.body);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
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
        case Cond c:
          final ni = walk(c.item);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case ForX f:
          final nd = f.data == null ? null : walk(f.data!);
          final nb = walk(f.body);
          return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
        case Lit _ || Tok _ || Param _ || Tap _:
          return x;
      }
    }

    return walk(root);
  }

  void _run() {
    for (var round = 0; round < 6; round++) {
      final candidates = <_CrossCandidate>[];
      final callCountsByDef = <Emitter, Map<String, int>>{};
      for (final e in emitters) {
        if (e._tree == null) continue;
        final counts = <String, int>{};
        _countDefCalls(e, counts);
        callCountsByDef[e] = counts;
        _collectCandidates(e, candidates);
      }
      if (candidates.isEmpty) break;

      final touchedRefs = Set<Ref>.identity();
      final touchedDefs = Set<_Def>.identity();
      final mutatedEmitters = <Emitter>{};
      var promotedInRound = 0;

      // Pre-grouping pass by explicit `component.name`: unifies structurally
      // compatible cross-screen JSX component variants (e.g. `featured: true`
      // on Screen A vs `featured: false` on Screen B, or differing JSX slots).
      promotedInRound += _tryPromoteByComponentName(
        candidates,
        callCountsByDef,
        touchedRefs,
        touchedDefs,
        mutatedEmitters,
      );

      final groups = <String, List<_CrossCandidate>>{};
      for (final c in candidates) {
        final meta = [for (final l in c.leaves) '${l.type}:${l.role}'].join(',');
        final k = '${c.sig}\n$meta';
        groups.putIfAbsent(k, () => []).add(c);
      }

      // Sort strictly bottom-up by minimum Ref nesting depth, then deterministically by key.
      final tasks = <(int, String, List<_CrossCandidate>)>[];
      for (final MapEntry(key: k, value: g) in groups.entries) {
        final screens = {for (final c in g) c.emitter.page.id};
        if (screens.length < 2) continue;
        var minDepth = g.first.refDepth;
        for (final c in g.skip(1)) {
          if (c.refDepth < minDepth) minDepth = c.refDepth;
        }
        tasks.add((minDepth, k, g));
      }
      tasks.sort((a, b) {
        final c = a.$1.compareTo(b.$1);
        return c != 0 ? c : a.$2.compareTo(b.$2);
      });

      for (final (_, _, rawGroup) in tasks) {
        final filtered = _filterNonOverlapping(rawGroup, touchedRefs, touchedDefs);
        if (filtered.length < 2) continue;
        if (_tryPromoteGroup(
          filtered,
          callCountsByDef,
          touchedRefs,
          touchedDefs,
          mutatedEmitters,
        )) {
          promotedInRound++;
        }
      }

      if (promotedInRound == 0) break;
      for (final e in mutatedEmitters) {
        e._retainUsedWidgets();
      }
    }
  }

  void _countDefCalls(Emitter e, Map<String, int> counts) {
    final seen = Set<X>.identity();
    void walk(X x, int mult) {
      if (mult == 1 && !seen.add(x)) return;
      switch (x) {
        case Ref r:
          walk(r.call ?? r.body, mult);
        case Sel s:
          walk(s.flag, mult);
          walk(s.on, mult);
          walk(s.off, mult);
        case Call c:
          if (c.name.startsWith('_')) {
            counts[c.name] = (counts[c.name] ?? 0) + mult;
          }
          for (final p in c.pos) {
            walk(p, mult);
          }
          for (final v in c.named.values) {
            walk(v, mult);
          }
        case ListX l:
          for (final i in l.items) {
            walk(i, mult);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v, mult);
          }
        case Named nm:
          walk(nm.inner, mult);
        case Fn f:
          walk(f.body, mult);
        case Then t:
          walk(t.target, mult);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v, mult);
          }
        case Cond c:
          walk(c.item, mult);
        case ForX f:
          if (f.data != null) walk(f.data!, mult);
          var loopMult = 2;
          if (f.count case final n? when n > 1) {
            loopMult = n;
          } else if (f.data case final ListX dl when dl.items.length > 1) {
            loopMult = dl.items.length;
          } else if (f.data case final Lit lit) {
            for (final dd in e._dataDecls) {
              if (dd.name == lit.code && dd.items.length > 1) {
                loopMult = dd.items.length;
                break;
              }
            }
          }
          walk(f.body, mult * loopMult);
        default:
      }
    }

    if (e._tree != null) walk(e._tree!, 1);
    for (final d in e._defs) {
      walk(d.body, 1);
    }
    for (final ad in e._animWidgetDefs) {
      if (!ad.usesBuilder) walk(ad.builderBody, 1);
    }
    for (final dd in e._dataDecls) {
      for (final item in dd.items) {
        walk(item, 1);
      }
    }
    for (final (_, rec) in e._toneDecls) {
      walk(rec, 1);
    }
  }

  void _collectCandidates(Emitter e, List<_CrossCandidate> out) {
    final expanded = Expando<int>();
    final depthMemo = Expando<int>();
    final svgMap = _svgByLocal[e]!;

    int refDepthOf(X x) {
      if (depthMemo[x] case final d?) return d;
      var maxChild = 0;
      switch (x) {
        case Ref r:
          if (r.call != null) return depthMemo[x] = 0;
          maxChild = refDepthOf(r.body);
          return depthMemo[x] = 1 + maxChild;
        default:
          for (final k in Emitter._kids(x)) {
            final d = refDepthOf(k);
            if (d > maxChild) maxChild = d;
          }
          return depthMemo[x] = maxChild;
      }
    }

    // 1. Stateless, ownerless screen-local `_Def`s.
    for (final d in e._defs) {
      if (d.isStateful || d.owners.isNotEmpty) continue;
      if (d.subst.values.any(
        (v) =>
            !(v is Param && !v.name.contains('.')) &&
            !(v is Then && v.suffix == '!' && v.target is Param && !(v.target as Param).name.contains('.')),
      )) {
        continue;
      }
      if (!e.options.factorInteractiveComponents &&
          d.sources.any((n) => n.controlTags.isNotEmpty && !_isCallbackOnlyJsxNode(n))) {
        continue;
      }
      if (_hasParentDataRoot(d.body)) continue;
      final uiCount = _uiWidgetCount(d.body);
      if (uiCount < 3) continue;
      if (e._expanded(d.body, expanded) > 12000) continue;
      final compNames = {
        for (final n in d.sources)
          if (n.component?.name?.trim() case final cn? when cn.isNotEmpty) cn,
      };
      final compName = d.sources.isNotEmpty && compNames.length == 1 && d.sources.every((n) => n.component?.name?.trim() == compNames.single)
          ? compNames.single
          : null;
      final declaredCbs = <String>{};
      if (d.sources.isNotEmpty && d.sources.every((n) => n.component?.callbacks.isNotEmpty ?? false)) {
        declaredCbs.addAll(d.sources.first.component!.callbacks);
        for (final n in d.sources.skip(1)) {
          declaredCbs.retainAll(n.component!.callbacks);
        }
      }
      final allSourceCbs = <String>{
        for (final n in d.sources) ...?n.component?.callbacks,
      };
      if (!_isCrossScreenSafe(
        e,
        d.body,
        enclosingDef: d,
        svgMap: svgMap,
        forbiddenOuterBinders: const {},
        allowedCallbacks: allSourceCbs,
      )) {
        continue;
      }
      final sig = StringBuffer();
      final leaves = <_CrossLeaf>[];
      final comments = <(X, String)>[];
      final paletteKeys = <String>[];
      final visitedSubst = Set<X>.identity();
      final ok = _crossWalk(
        e,
        d.body,
        sig,
        leaves,
        '',
        svgMap: svgMap,
        enclosingDef: d,
        visitedSubst: visitedSubst,
        comments: comments,
        paletteKeys: paletteKeys,
        allowedCallbacks: allSourceCbs,
      );
      if (!ok || visitedSubst.length != d.subst.length) continue;
      final rawName = d.name.replaceFirst(RegExp(r'^_+'), '').replaceFirst(RegExp(r'\d+$'), '');
      final hint = rawName.isNotEmpty && RegExp(r'^[A-Z]').hasMatch(rawName) ? rawName : 'Component';
      out.add(
        _CrossCandidate(
          emitter: e,
          ref: null,
          def: d,
          body: d.body,
          refDepth: refDepthOf(d.body),
          uiWidgets: uiCount,
          sig: sig.toString(),
          leaves: leaves,
          comments: comments,
          paletteKeys: paletteKeys,
          hintName: hint,
          doc: d.doc,
          componentName: compName,
          sourceNodes: d.sources,
          declaredCallbacks: declaredCbs,
        ),
      );
    }

    // 2. Reachable unextracted substantial `Ref`s (`call == null`, `_uiWidgetCount >= 4`
    //    or `>= 3` when carrying explicit JSX `component.name` provenance).
    final seenRefs = Set<Ref>.identity();
    void scanRefs(X x, _Def? enclosingDef, Set<String> outerBinders) {
      switch (x) {
        case Ref r:
          if (r.call != null) {
            scanRefs(r.call!, enclosingDef, outerBinders);
            return;
          }
          if (!seenRefs.add(r)) return;
          scanRefs(r.body, enclosingDef, outerBinders);
          if (!r.extractable || r.pinned || r.paintBoundary) return;
          final refNode = e._refNode[r];
          if (refNode?.hasSlots == true) return;
          if (!e.options.factorInteractiveComponents &&
              (refNode?.controlTags.isNotEmpty ?? false) &&
              !_isCallbackOnlyJsxNode(refNode!)) {
            return;
          }
          if (_hasParentDataRoot(r.body)) return;
          if (enclosingDef != null && (enclosingDef.isStateful || enclosingDef.owners.isNotEmpty)) return;
          if (enclosingDef != null && touches(r.body, enclosingDef.subst)) return;
          final explicitComp = refNode?.component?.name?.trim();
          final hasExplicitComp = explicitComp != null && explicitComp.isNotEmpty;
          final uiCount = _uiWidgetCount(r.body);
          if (uiCount < (hasExplicitComp ? 3 : 4)) return;
          if (e._expanded(r.body, expanded) > 12000) return;
          final refCbs = <String>{...?refNode?.component?.callbacks};
          if (!_isCrossScreenSafe(
            e,
            r.body,
            enclosingDef: null,
            svgMap: svgMap,
            forbiddenOuterBinders: outerBinders,
            allowedCallbacks: refCbs,
          )) {
            return;
          }
          final sig = StringBuffer();
          final leaves = <_CrossLeaf>[];
          final comments = <(X, String)>[];
          final paletteKeys = <String>[];
          final ok = _crossWalk(
            e,
            r.body,
            sig,
            leaves,
            '',
            svgMap: svgMap,
            enclosingDef: null,
            visitedSubst: null,
            comments: comments,
            paletteKeys: paletteKeys,
            allowedCallbacks: refCbs,
          );
          if (!ok) return;
          final rawHint = (hasExplicitComp && RegExp(r'^[A-Z][A-Za-z0-9_]*$').hasMatch(explicitComp))
              ? explicitComp
              : r.hint.replaceFirst(RegExp(r'^_+'), '').replaceFirst(RegExp(r'\d+$'), '');
          final hint = rawHint.isNotEmpty && RegExp(r'^[A-Z]').hasMatch(rawHint) ? rawHint : 'Section';
          final layerDoc = r.name?.replaceAll(RegExp(r'\s+'), ' ').trim();
          out.add(
            _CrossCandidate(
              emitter: e,
              ref: r,
              def: null,
              body: r.body,
              refDepth: refDepthOf(r.body),
              uiWidgets: uiCount,
              sig: sig.toString(),
              leaves: leaves,
              comments: comments,
              paletteKeys: paletteKeys,
              hintName: hint,
              doc: layerDoc != null && layerDoc.isNotEmpty ? layerDoc : null,
              componentName: hasExplicitComp ? explicitComp : null,
              sourceNodes: [if (refNode != null) refNode],
              declaredCallbacks: refCbs,
            ),
          );
        case Sel s:
          scanRefs(s.on, enclosingDef, outerBinders);
          scanRefs(s.off, enclosingDef, outerBinders);
        case Call c:
          for (final p in c.pos) {
            scanRefs(p, enclosingDef, outerBinders);
          }
          for (final v in c.named.values) {
            scanRefs(v, enclosingDef, outerBinders);
          }
        case ListX l:
          for (final i in l.items) {
            scanRefs(i, enclosingDef, outerBinders);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            scanRefs(v, enclosingDef, outerBinders);
          }
        case Named nm:
          scanRefs(nm.inner, enclosingDef, outerBinders);
        case Fn f:
          final fnParams = _extractFnParamNames(f.params);
          final nextBinders = fnParams.isEmpty ? outerBinders : {...outerBinders, ...fnParams};
          scanRefs(f.body, enclosingDef, nextBinders);
        case Then t:
          scanRefs(t.target, enclosingDef, outerBinders);
        case Pick p:
          for (final (_, v) in p.runs) {
            scanRefs(v, enclosingDef, outerBinders);
          }
        case Cond c:
          scanRefs(c.item, enclosingDef, outerBinders);
        case ForX f:
          if (f.data != null) scanRefs(f.data!, enclosingDef, outerBinders);
          final nextBinders =
              f.binder.isNotEmpty && f.binder != '_' ? {...outerBinders, f.binder} : outerBinders;
          scanRefs(f.body, enclosingDef, nextBinders);
        default:
      }
    }

    if (e._tree != null) scanRefs(e._tree!, null, const {});
    for (final d in e._defs) {
      if (!d.isStateful && d.owners.isEmpty) {
        final defParamBinders = {for (final (p, _) in d.params) p};
        scanRefs(d.body, d, defParamBinders);
      }
    }
  }

  /// Whether [n] is a JSX component whose ONLY interactivity is pure
  /// `VoidCallback?` props declared in `n.component.callbacks` (no form inputs,
  /// links, ARIA toggle/tab controls, or stateful CSS controllers).
  static bool _isCallbackOnlyJsxNode(Node n) {
    final cbs = n.component?.callbacks;
    if (cbs == null || cbs.isEmpty) return false;
    final cbSet = <String>{
      for (final cb in cbs) ...[
        cb,
        cb.startsWith('on') && cb.length > 2 ? cb : 'on${Emitter._cap(cb)}',
      ],
    };
    const forbiddenTags = {'input', 'textarea', 'select', 'summary', 'details', 'dialog'};
    const forbiddenRoles = {'link', 'tab', 'option', 'menuitem', 'switch', 'checkbox', 'radio'};
    bool walk(Node cur) {
      if (forbiddenTags.contains(cur.tag)) return false;
      if (cur.tag == 'a' && cur.attrs.containsKey('href')) return false;
      if (forbiddenRoles.contains(cur.attrs['role'])) return false;
      if (cur.hostSlot?.actionId != null) return false;
      if (cur.attrs.keys.any((k) => k.startsWith('on') || k == 'data-action')) return false;
      if (cur.interactive) return false;
      if (cur.callback != null) {
        final norm = cur.callback!.startsWith('on') && cur.callback!.length > 2
            ? cur.callback!
            : 'on${Emitter._cap(cur.callback!)}';
        if (!cbSet.contains(cur.callback!) && !cbSet.contains(norm)) return false;
      } else if (cur.tag == 'button' || cur.attrs['role'] == 'button') {
        return false;
      }
      for (final k in cur.elementKids) {
        if (k.pseudo != null) continue;
        if (!walk(k)) return false;
      }
      return true;
    }

    return walk(n);
  }

  /// Strictly verifies that [root] has ZERO screen-local state, private
  /// helpers, private `_Def` calls, private data tables, base64 images, free
  /// outer loop/lambda variables, or conflicting CSS custom properties (while
  /// permitting explicit component-scoped `VoidCallback?` taps in [allowedCallbacks]).
  bool _isCrossScreenSafe(
    Emitter e,
    X root, {
    required _Def? enclosingDef,
    required Map<String, String> svgMap,
    required Set<String> forbiddenOuterBinders,
    Set<String> allowedCallbacks = const {},
  }) {
    final activeBinders = <String>{};
    final allowedSubst = enclosingDef?.subst;
    final enclosingParamNames = enclosingDef == null ? const <String>{} : {for (final (pn, _) in enclosingDef.params) pn};
    final sv = sharedVars;

    bool checkCode(String code) {
      if (code.startsWith("r'") || code.startsWith('r"')) {
        return true;
      }
      if (code.startsWith("'") || code.startsWith('"')) {
        if (!code.contains(r'$')) return true;
        final quote = code[0];
        final isTriple = code.length >= 6 && code.startsWith(quote * 3) && code.endsWith(quote * 3);
        var i = isTriple ? 3 : 1;
        final end = code.length - (isTriple ? 3 : 1);
        while (i < end) {
          final ch = code[i];
          if (ch == '\\') {
            i += 2;
            continue;
          }
          if (ch == r'$') {
            if (i + 1 < end && code[i + 1] == '{') {
              var depth = 1;
              var j = i + 2;
              while (j < end && depth > 0) {
                if (code[j] == '{') {
                  depth++;
                } else if (code[j] == '}') {
                  depth--;
                }
                j++;
              }
              if (depth != 0) return false;
              final expr = code.substring(i + 2, j - 1).trim();
              if (expr != '_wordJoiner' && !checkCode(expr)) return false;
              i = j;
              continue;
            }
            final m = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*').firstMatch(code.substring(i + 1, end));
            if (m != null) {
              final ident = m[0]!;
              if (ident != '_wordJoiner') {
                if (ident.startsWith('_') || !activeBinders.contains(ident)) return false;
              }
              i += 1 + ident.length;
              continue;
            }
          }
          i++;
        }
        return true;
      }
      if (_imgIdentRx.hasMatch(code) || _unsafeStateCodeRx.hasMatch(code)) return false;
      final stripped = stripDartStringsAndComments(code);
      for (final m in _privateIdentRx.allMatches(stripped)) {
        final ident = m[1]!;
        if (_svgIdentRx.hasMatch(ident) && svgMap.containsKey(ident)) continue;
        return false;
      }
      if (forbiddenOuterBinders.isNotEmpty) {
        for (final m in _bareIdentRx.allMatches(stripped)) {
          final ident = m[1]!;
          if (forbiddenOuterBinders.contains(ident) && !activeBinders.contains(ident)) return false;
        }
      }
      return true;
    }

    bool walk(X x) {
      if (allowedSubst != null && allowedSubst.containsKey(x)) {
        final repl = allowedSubst[x];
        return repl is Param || (repl is Then && repl.suffix == '!' && repl.target is Param);
      }
      switch (x) {
        case Tap t:
          return t.explicit && t.type == 'VoidCallback?' && _tapAllowed(t, allowedCallbacks);
        case Param p:
          final rootBinder = p.name.split('.').first;
          return activeBinders.contains(rootBinder);
        case Lit l:
          return checkCode(l.code);
        case Tok t:
          if (t.screenVars != null && t.cssVar != null && sv != null) {
            final cssVar = t.cssVar!;
            if (sv.constColors[cssVar] case final shC?) {
              if (e.screenVars.constColors[cssVar]?.argb != shC.argb) return false;
            }
            if (sv.constLengths[cssVar] case final shL?) {
              final myPx = e.screenVars.constLengths[cssVar]?.px;
              if (myPx == null || (myPx - shL.px).abs() > 1e-6) return false;
            }
          }
          return walk(t.value);
        case Sel s:
          if (s.renames.isNotEmpty) return false;
          return walk(s.flag) && walk(s.on) && walk(s.off);
        case Call c:
          if (c.name == paletteColorCall) {
            if (c.pos.length < 3 || c.pos[0] is! Lit) return false;
            final cssVar = (c.pos[0] as Lit).code;
            if (sv != null && sv.themedColors.containsKey(cssVar)) {
              final shT = sv.themedColors[cssVar]!;
              final myT = e.screenVars.themedColors[cssVar];
              if (myT == null || myT.light != shT.light || myT.dark != shT.dark) return false;
            }
            return walk(c.pos[1]) && walk(c.pos[2]);
          }
          if (c.name.startsWith('_')) return false;
          if (_unsafeStateCodeRx.hasMatch(c.name)) return false;
          return c.pos.every(walk) && c.named.values.every(walk);
        case Ref r:
          return walk(r.call ?? r.body);
        case ListX l:
          return l.items.every(walk);
        case RecordX r:
          return r.fields.every((f) => walk(f.$2));
        case Named nm:
          return walk(nm.inner);
        case Fn f:
          if (!checkCode(f.params)) return false;
          final fnParams = _extractFnParamNames(f.params);
          final added = <String>[];
          for (final p in fnParams) {
            if (activeBinders.add(p)) added.add(p);
          }
          final ok = walk(f.body);
          activeBinders.removeAll(added);
          return ok;
        case Then t:
          return walk(t.target) && checkCode(t.suffix);
        case Pick p:
          return p.runs.every((r) => walk(r.$2));
        case Cond c:
          final isEnclosingParamGuard =
              enclosingParamNames.isNotEmpty &&
              (enclosingParamNames.contains(c.test) ||
                  (c.test.startsWith('!') && enclosingParamNames.contains(c.test.substring(1))) ||
                  (c.test.endsWith(' != null') && enclosingParamNames.contains(c.test.substring(0, c.test.length - 8))));
          return (isEnclosingParamGuard || checkCode(c.test)) && walk(c.item);
        case ForX f:
          if (f.data != null) {
            if (f.data is Lit && (f.data as Lit).code.startsWith('_')) return false;
            if (!walk(f.data!)) return false;
          }
          if (f.countExpr != null && !checkCode(f.countExpr!)) return false;
          final added = f.binder.isNotEmpty && activeBinders.add(f.binder);
          final ok = walk(f.body);
          if (added) activeBinders.remove(f.binder);
          return ok;
      }
    }

    return walk(root);
  }

  static bool _tapAllowed(Tap t, Set<String> allowedCallbacks) {
    if (allowedCallbacks.isEmpty) return false;
    for (final cb in allowedCallbacks) {
      final norm = cb.startsWith('on') && cb.length > 2 ? cb : 'on${Emitter._cap(cb)}';
      if (cb == t.role || norm == t.role) return true;
    }
    return false;
  }

  static String? _defParamType(_Def def, String paramName) {
    for (final (pn, pt) in def.params) {
      if (pn == paramName) return pt;
    }
    return null;
  }

  /// Walks [root] into a strict cross-screen canonical structural signature
  /// [sig] and typed [leaves], normalizing screen-local `_svgN` identifiers to
  /// their raw SVG markup and resolving `enclosingDef.subst` entries to typed
  /// slots with `existingParam`.
  bool _crossWalk(
    Emitter e,
    X root,
    StringBuffer sig,
    List<_CrossLeaf> leaves,
    String ctx, {
    required Map<String, String> svgMap,
    required _Def? enclosingDef,
    required Set<X>? visitedSubst,
    required List<(X, String)> comments,
    required List<String> paletteKeys,
    Set<String> allowedCallbacks = const {},
  }) {
    final prevWalkLen = e._walkIn.length;
    var inDynamicStyle = false;
    var darkSide = false;
    var ok = true;

    String? existingParamOf(X node) {
      if (enclosingDef == null) return null;
      final s = enclosingDef.subst[node];
      if (s is Param) {
        visitedSubst?.add(node);
        return s.name;
      }
      if (s is Then && s.suffix == '!' && s.target is Param) {
        visitedSubst?.add(node);
        return (s.target as Param).name;
      }
      return null;
    }

    void addLeaf(X node, String key, String type, String role, {String? label, String? overrideParam}) {
      final ex = overrideParam ?? existingParamOf(node);
      final exType = (ex != null && enclosingDef != null) ? _defParamType(enclosingDef, ex) : null;
      final effType = (exType != null && exType.endsWith('?') && !type.endsWith('?')) ? '$type?' : type;
      sig.write('¤');
      leaves.add(
        _CrossLeaf(
          node,
          ex != null ? 'PARAM:$ex' : key,
          effType,
          darkSide
              ? (role.isEmpty ? 'darkFlag' : 'dark${role[0].toUpperCase()}${role.substring(1)}')
              : role,
          existingParam: ex,
          inDynamicStyle: inDynamicStyle,
          at: e._leafAt(),
          kind: Emitter._kindOf(ctx),
          label: label,
        ),
      );
    }

    void walk(X x, String curCtx, {String? expectedCalleeType, String? expectedCalleeRole}) {
      if (!ok) return;
      final expectedBase =
          expectedCalleeType != null && expectedCalleeType.endsWith('?')
              ? expectedCalleeType.substring(0, expectedCalleeType.length - 1)
              : expectedCalleeType;
      final exParam = existingParamOf(x);
      if (exParam != null && enclosingDef != null) {
        final pType = _defParamType(enclosingDef, exParam);
        if (pType == 'Widget' || pType == 'Widget?' || pType == 'VoidCallback?') {
          addLeaf(x, 'PARAM:$exParam', pType!, enclosingDef.roles[exParam] ?? exParam, overrideParam: exParam);
          return;
        }
      }
      switch (x) {
        case Lit l:
          final c = l.code;
          if (Emitter._colorLit.hasMatch(c)) {
            addLeaf(l, c, 'Color', expectedCalleeRole ?? 'color', overrideParam: exParam);
          } else if (svgMap[c] case final rawSvg?) {
            if (curCtx == 'SvgPicture.string' || expectedBase == 'String') {
              addLeaf(l, 'svg:$rawSvg', 'String', expectedCalleeRole ?? 'svg', overrideParam: exParam);
            } else {
              if (exParam != null) {
                addLeaf(l, 'svg:$rawSvg', 'String', expectedCalleeRole ?? 'svg', overrideParam: exParam);
              } else {
                sig.write('SVG(${rawSvg.length}:${rawSvg.hashCode}:$rawSvg)');
              }
            }
          } else if (c.startsWith("'") &&
              (curCtx == 'Text' || curCtx == 'TextSpan.text' || curCtx == 'InlineText')) {
            addLeaf(l, c, 'String', 'text', overrideParam: exParam);
          } else if (c.startsWith("'") && curCtx == 'IconSlot') {
            addLeaf(l, c, 'String', 'icon', overrideParam: exParam);
          } else if (_iconDataRx.hasMatch(c)) {
            addLeaf(l, c, 'IconData', expectedCalleeRole ?? 'icon', overrideParam: exParam);
          } else if (c.startsWith("'") && curCtx == 'pictures') {
            addLeaf(l, c, 'String', 'picture', overrideParam: exParam);
          } else if (c.startsWith("'") &&
              (curCtx == 'HtmlRequest.link.uri' ||
                  curCtx == 'HtmlRequest.form.uri' ||
                  curCtx == 'RouteScope.go')) {
            addLeaf(
              l,
              c,
              'String',
              curCtx == 'RouteScope.go' ? 'route' : 'href',
              label: e._linkLabel(),
              overrideParam: exParam,
            );
          } else if (c.startsWith("'") && curCtx == 'HtmlRequest.link.download') {
            addLeaf(l, c, 'String', 'download', label: e._linkLabel(), overrideParam: exParam);
          } else if (c.startsWith("'") &&
              (curCtx == 'HtmlRequest.link.target' || curCtx == 'HtmlRequest.form.target')) {
            addLeaf(l, c, 'String', 'target', label: e._linkLabel(), overrideParam: exParam);
          } else if (c.startsWith("'") && (curCtx == 'HtmlLink.label' || curCtx == 'Semantics.label')) {
            addLeaf(l, c, 'String', 'ariaLabel', overrideParam: exParam);
          } else if (c.startsWith("'") &&
              (curCtx == 'Image.semanticLabel' || curCtx == 'SvgPicture.string.semanticsLabel')) {
            addLeaf(l, c, 'String', 'alt', overrideParam: exParam);
          } else if ((curCtx == 'Compressible.natural' || curCtx == 'Compressible.naturalHeight') &&
              double.tryParse(c) != null) {
            addLeaf(
              l,
              c,
              'double',
              curCtx == 'Compressible.natural' ? 'naturalWidth' : 'naturalHeight',
              overrideParam: exParam,
            );
          } else if (double.tryParse(c) != null && Emitter._numericLeafRoleMap.containsKey(curCtx)) {
            addLeaf(l, c, 'double', Emitter._numericLeafRoleMap[curCtx]!, overrideParam: exParam);
          } else if (c == 'EdgeInsets.zero' && Emitter._insetLeafCtx.contains(curCtx)) {
            addLeaf(
              l,
              '‹0,0,0,0›',
              'EdgeInsets',
              curCtx.endsWith('.margin') ? 'margin' : 'padding',
              overrideParam: exParam,
            );
          } else if (expectedBase == 'String' && c.startsWith("'")) {
            addLeaf(l, c, 'String', expectedCalleeRole ?? 'text', overrideParam: exParam);
          } else if (expectedBase == 'double' && double.tryParse(c) != null) {
            addLeaf(l, c, 'double', expectedCalleeRole ?? 'value', overrideParam: exParam);
          } else if (expectedBase == 'bool' && (c == 'true' || c == 'false')) {
            addLeaf(l, c, 'bool', expectedCalleeRole ?? 'flag', overrideParam: exParam);
          } else if (expectedBase == 'EdgeInsets' && c == 'EdgeInsets.zero') {
            addLeaf(l, '‹0,0,0,0›', 'EdgeInsets', expectedCalleeRole ?? 'padding', overrideParam: exParam);
          } else {
            if (exParam != null) {
              ok = false;
              return;
            }
            sig.write(c);
          }
        case Tok t:
          if (t.kind == 'c') {
            addLeaf(t, t.key, 'Color', expectedCalleeRole ?? 'color', overrideParam: exParam);
          } else if (t.kind == 't' && t.key.startsWith('TextStyle(')) {
            addLeaf(t, t.key, 'TextStyle', expectedCalleeRole ?? 'style', overrideParam: exParam);
          } else if (t.kind == 'p' &&
              (Emitter._insetLeafCtx.contains(curCtx) || expectedBase == 'EdgeInsets') &&
              t.value is Call &&
              Emitter._insetSides(t.value as Call) != null &&
              t.value.k) {
            addLeaf(
              t,
              '‹${Emitter._insetSides(t.value as Call)!.join(',')}›',
              'EdgeInsets',
              expectedCalleeRole ?? (curCtx.endsWith('.margin') ? 'margin' : 'padding'),
              overrideParam: exParam,
            );
          } else if (t.kind == 'd' || t.kind == 'p') {
            if (exParam != null) {
              ok = false;
              return;
            }
            walk(t.value, curCtx);
          } else {
            if (exParam != null) {
              ok = false;
              return;
            }
            sig
              ..write('T{')
              ..write(t.key)
              ..write('}');
          }
        case Sel s:
          if (exParam != null) {
            ok = false;
            return;
          }
          sig.write('?(');
          final flagEx = existingParamOf(s.flag);
          addLeaf(s.flag, s.flag.render(false), 'bool', s.attr, overrideParam: flagEx);
          walk(s.on, curCtx);
          sig.write(':');
          walk(s.off, curCtx);
          sig.write(')');
        case Call c when c.name == darkScheme:
          if (exParam != null) {
            ok = false;
            return;
          }
          sig.write('dark(');
          final prevDyn = inDynamicStyle;
          inDynamicStyle = true;
          walk(c.pos[0], curCtx);
          sig.write(':');
          final prevDark = darkSide;
          darkSide = true;
          walk(c.pos[1], curCtx);
          darkSide = prevDark;
          inDynamicStyle = prevDyn;
          sig.write(')');
        case Call c when c.name == paletteColorCall:
          if (exParam != null || c.pos.length < 3 || c.pos[0] is! Lit) {
            ok = false;
            return;
          }
          paletteKeys.add((c.pos[0] as Lit).code);
          sig.write('pal(');
          final prevDyn = inDynamicStyle;
          inDynamicStyle = true;
          // Compare resolved light and dark colors; mismatched keys or varying
          // arms are lowered to an explicit `darkScheme` conditional before emit.
          walk(c.pos[1], curCtx);
          sig.write(':');
          final prevDark = darkSide;
          darkSide = true;
          walk(c.pos[2], curCtx);
          darkSide = prevDark;
          inDynamicStyle = prevDyn;
          sig.write(')');
        case Call c when c.name == 'Size' && (curCtx == 'SnappedPicture.natural' || expectedBase == 'Size') && c.k:
          addLeaf(c, e._exprKey(c), 'Size', expectedCalleeRole ?? 'naturalSize', overrideParam: exParam);
        case Call c when Emitter._insetSides(c) != null:
          if (c.k && (Emitter._insetLeafCtx.contains(curCtx) || expectedBase == 'EdgeInsets')) {
            addLeaf(
              c,
              '‹${Emitter._insetSides(c)!.join(',')}›',
              'EdgeInsets',
              expectedCalleeRole ?? (curCtx.endsWith('.margin') ? 'margin' : 'padding'),
              overrideParam: exParam,
            );
          } else {
            if (exParam != null) {
              ok = false;
              return;
            }
            sig.write('‹${Emitter._insetSides(c)!.join(',')}›');
          }
        case Call c when c.name.isEmpty && c.pos.length == 1 && c.named.isEmpty:
          if (exParam != null) {
            ok = false;
            return;
          }
          sig.write('(');
          walk(c.pos.single, curCtx);
          sig.write(')');
        case Call c:
          if (exParam != null) {
            ok = false;
            return;
          }
          final pushed = c.sourceNode is Node;
          if (pushed) e._walkIn.add(c.sourceNode! as Node);
          final promotedCallee = _oracleDefs[c.name];
          final calleeTypes = promotedCallee == null
              ? null
              : {for (final (pn, pt) in promotedCallee.params) pn: pt};
          sig
            ..write(c.name)
            ..write('(');
          for (final p in c.pos) {
            walk(p, c.name);
            sig.write(',');
          }
          final sortedKeys = c.named.keys.toList()..sort();
          for (final k in sortedKeys) {
            sig
              ..write(k)
              ..write(':');
            walk(
              c.named[k]!,
              '${c.name}.$k',
              expectedCalleeType: calleeTypes?[k],
              expectedCalleeRole: calleeTypes != null ? k : null,
            );
            sig.write(',');
          }
          sig.write(')');
          if (pushed) e._walkIn.removeLast();
        case ListX l:
          if (exParam != null) {
            ok = false;
            return;
          }
          sig.write(l is MapX ? '{${l.keys.join('|')}' : '[');
          for (final i in l.items) {
            walk(i, curCtx);
            sig.write(',');
          }
          sig.write(']');
        case Named nm:
          sig.write('//');
          comments.add((nm, nm.name));
          walk(nm.inner, curCtx);
        case Ref r:
          if (r.call != null) {
            walk(r.call!, curCtx);
          } else {
            if (r.name != null) comments.add((r, r.name!));
            final n = e._refNode[r];
            if (n != null) e._walkIn.add(n);
            walk(r.body, curCtx);
            if (n != null) e._walkIn.removeLast();
          }
        case Fn f:
          sig
            ..write('Fn(')
            ..write(f.params)
            ..write(')');
          walk(f.body, curCtx);
        case Then t:
          final targetCtx =
              (t.suffix.startsWith(' * box.maxWidth') || t.suffix.startsWith(' * box.maxHeight'))
                  ? '${curCtx}Fraction'
                  : curCtx;
          walk(t.target, targetCtx);
          sig.write(t.suffix);
        case Param p:
          sig.write('P(${p.name})');
        case Pick p:
          sig.write('P[');
          final prevDyn = inDynamicStyle;
          inDynamicStyle = true;
          for (final (from, v) in p.runs) {
            sig.write('$from:');
            walk(v, curCtx);
            sig.write(',');
          }
          inDynamicStyle = prevDyn;
          sig.write(']');
        case Cond c:
          sig
            ..write('C(')
            ..write(c.test)
            ..write(')');
          walk(c.item, curCtx);
        case ForX f:
          sig
            ..write('F(')
            ..write(f.count ?? (f.countExpr != null ? '${f.binder}<${f.countExpr}' : f.binder))
            ..write(')');
          if (f.data != null) walk(f.data!, curCtx);
          walk(f.body, curCtx);
        case RecordX r:
          sig.write('(');
          for (final (k, v) in r.fields) {
            sig
              ..write(k)
              ..write(':');
            walk(v, curCtx);
            sig.write(',');
          }
          sig.write(')');
        case Tap t:
          if (t.explicit && t.type == 'VoidCallback?' && _tapAllowed(t, allowedCallbacks)) {
            addLeaf(t, 'tap:${t.args}', t.type, t.role, overrideParam: exParam);
          } else {
            ok = false;
          }
      }
    }

    try {
      walk(root, ctx);
    } finally {
      while (e._walkIn.length > prevWalkLen) {
        e._walkIn.removeLast();
      }
    }
    return ok;
  }

  /// Filters out candidates overlapping any already-mutated candidate in the
  /// current round, or nested inside another candidate of the same group.
  List<_CrossCandidate> _filterNonOverlapping(
    List<_CrossCandidate> raw,
    Set<Ref> touchedRefs,
    Set<_Def> touchedDefs,
  ) {
    final live = <_CrossCandidate>[];
    for (final c in raw) {
      if (c.ref != null) {
        if (c.ref!.call != null || touchedRefs.contains(c.ref!)) continue;
        if (_containsAnyRef(c.body, touchedRefs)) continue;
      }
      if (c.def != null) {
        if (touchedDefs.contains(c.def!) || !c.emitter._defs.contains(c.def!)) continue;
        if (_containsAnyRef(c.body, touchedRefs)) continue;
      }
      live.add(c);
    }
    // Drop any Ref candidate that lies strictly inside another candidate of the same group.
    final refSet = Set<Ref>.identity()
      ..addAll([for (final c in live) if (c.ref != null) c.ref!]);
    final nested = Set<Ref>.identity();
    for (final c in live) {
      _collectInnerRefs(c.body, (r) {
        if (r != c.ref && refSet.contains(r)) nested.add(r);
      });
    }
    return [for (final c in live) if (c.ref == null || !nested.contains(c.ref!)) c];
  }

  static bool _containsAnyRef(X root, Set<Ref> targets) {
    if (targets.isEmpty) return false;
    var hit = false;
    void walk(X x) {
      if (hit) return;
      if (x is Ref) {
        if (targets.contains(x)) {
          hit = true;
          return;
        }
        walk(x.call ?? x.body);
        return;
      }
      for (final k in Emitter._kids(x)) {
        walk(k);
      }
    }

    walk(root);
    return hit;
  }

  static void _collectInnerRefs(X root, void Function(Ref) visit) {
    void walk(X x) {
      if (x is Ref) {
        visit(x);
        walk(x.call ?? x.body);
        return;
      }
      for (final k in Emitter._kids(x)) {
        walk(k);
      }
    }

    walk(root);
  }

  bool _tryPromoteGroup(
    List<_CrossCandidate> group,
    Map<Emitter, Map<String, int>> callCountsByDef,
    Set<Ref> touchedRefs,
    Set<_Def> touchedDefs,
    Set<Emitter> mutatedEmitters,
  ) {
    final screens = {for (final c in group) c.emitter.page.id};
    if (screens.length < 2) return false;

    final first = group.first;
    final leafCount = first.leaves.length;
    final compCallbackIndices = <int>{
      for (var i = 0; i < leafCount; i++)
        if (group.every((c) => c.leaves[i].type == 'VoidCallback?')) i,
    };
    final sharedDeclaredCbs = <String>{};
    if (group.every((c) => c.declaredCallbacks.isNotEmpty)) {
      sharedDeclaredCbs.addAll(group.first.declaredCallbacks);
      for (final c in group.skip(1)) {
        sharedDeclaredCbs.retainAll(c.declaredCallbacks);
      }
    }
    final differ = <int>[
      for (var i = 0; i < leafCount; i++)
        if (compCallbackIndices.contains(i) ||
            group.any((c) => c.leaves[i].existingParam != null) ||
            group.any((c) => c.leaves[i].key != first.leaves[i].key))
          i,
    ];

    String seriesOf(int i, List<_CrossCandidate> g) => compCallbackIndices.contains(i)
        ? 'cb::$i::${[for (final c in g) c.leaves[i].existingParam != null ? 'P:${c.leaves[i].existingParam}' : 'T:${c.leaves[i].role}'].join('|||')}'
        : '${g.first.leaves[i].type}::'
              '${[for (final c in g) c.leaves[i].existingParam != null ? 'P:${c.leaves[i].existingParam}' : 'V:${c.leaves[i].key}'].join('|||')}';

    final distinctSeries = {for (final i in differ) seriesOf(i, group)};

    // If > 5 differing params and some are Color/TextStyle, split by look and
    // try promoting each cohesive cross-screen subgroup.
    if (distinctSeries.length > _maxExtractedParams) {
      final hasLook = differ.any((i) => first.leaves[i].type == 'Color' || first.leaves[i].type == 'TextStyle');
      if (!hasLook) return false;
      final byLook = <String, List<_CrossCandidate>>{};
      for (final c in group) {
        final lk = [
          for (final l in c.leaves)
            if (l.type == 'Color' || l.type == 'TextStyle') l.key,
        ].join('|');
        byLook.putIfAbsent(lk, () => []).add(c);
      }
      if (byLook.length <= 1) return false;
      var any = false;
      for (final sub in byLook.values) {
        if ({for (final c in sub) c.emitter.page.id}.length >= 2) {
          if (_tryPromoteGroup(sub, callCountsByDef, touchedRefs, touchedDefs, mutatedEmitters)) {
            any = true;
          }
        }
      }
      return any;
    }

    // When all members are already `_Def`s and differing leaves are dynamic
    // dark/responsive styles under `splitStyles`, let Pass-3 `SharedComponents`
    // promote them with a single `TextStyle Function(BuildContext)` tear-off.
    if (group.every((c) => c.def != null) &&
        first.emitter.options.splitStyles &&
        differ.any((i) => group.any((c) => c.leaves[i].inDynamicStyle && c.leaves[i].existingParam == null)) &&
        differ.every(
          (i) =>
              first.leaves[i].type == 'TextStyle' ||
              first.leaves[i].type == 'Color' ||
              group.any((c) => c.leaves[i].existingParam != null),
        )) {
      return false;
    }

    // Substantial threshold: avoid extracting tiny widgets across screens.
    var totalCallSites = 0;
    for (final c in group) {
      totalCallSites += c.def != null ? (callCountsByDef[c.emitter]?[c.def!.name] ?? 1) : 1;
    }
    final explicitCompGroup = first.componentName != null && group.every((c) => c.componentName == first.componentName);
    if (!explicitCompGroup) {
      if (first.uiWidgets < 4 && !(first.uiWidgets >= 3 && totalCallSites >= 3)) return false;
      if ((totalCallSites - 1) * first.uiWidgets < 4) return false;
    } else if (first.uiWidgets < 3) {
      return false;
    }

    // Verify every differing leaf is reachable on `first.body`.
    for (final i in differ) {
      if (!touches(first.body, {first.leaves[i].x: const Param('_')})) return false;
    }

    // Verify every `_Def` call site supplies all of its required params.
    for (final c in group) {
      if (c.def case final d?) {
        if (!_allCallsHaveParams(c.emitter, d)) return false;
      }
    }

    // Assign clean, deterministic, non-numbered parameter names, reserving all
    // lexical loop/lambda binders inside `first.body` so fields are never shadowed.
    final paramNamesByIdx = <int, String>{};
    final bySeries = <String, String>{};
    final usedParams = <String>{..._lexicalBinders(first.body)};
    final jsxPropNames = _matchCrossJsxPropNames(group, differ, seriesOf);
    final roleSeries = <String, Set<String>>{};
    for (final i in differ) {
      roleSeries.putIfAbsent(first.leaves[i].role, () => {}).add(seriesOf(i, group));
    }
    final paramOrder = <(String, String, int)>[]; // (paramName, type, representativeLeafIdx)
    final claimedCbs = <String>{};

    for (final i in differ) {
      final ser = seriesOf(i, group);
      if (bySeries[ser] case final existing?) {
        paramNamesByIdx[i] = existing;
        continue;
      }
      final role = first.leaves[i].role;
      final leafType = first.leaves[i].type;
      final isWidgetSlot = leafType == 'Widget' || leafType == 'Widget?';
      String? chosen;
      // 1. Prefer a clean existing `_Def` parameter name when all `_Def` members agree.
      final exNames = {
        for (final c in group)
          if (c.leaves[i].existingParam case final ep?) ep,
      };
      if (exNames.length == 1) {
        final ep = exNames.single;
        if (_isCleanParamName(ep, usedParams, first.emitter.tokens, isWidgetSlot: isWidgetSlot)) {
          chosen = ep;
        }
      }
      // 2. For component-scoped callbacks, prefer the shared declared callback prop name.
      if (chosen == null && compCallbackIndices.contains(i)) {
        final tapRoles = {
          for (final c in group)
            if (c.leaves[i].x is Tap) (c.leaves[i].x as Tap).role,
        };
        final alreadyClaimed = tapRoles.length == 1 && claimedCbs.contains(tapRoles.single);
        if (tapRoles.length == 1 && _isCleanParamName(tapRoles.single, usedParams, first.emitter.tokens)) {
          chosen = tapRoles.single;
          claimedCbs.add(chosen);
        } else if (!alreadyClaimed) {
          final avail = sharedDeclaredCbs.where((cb) => !claimedCbs.contains(cb)).toList()..sort();
          for (final cb in avail) {
            final norm = cb.startsWith('on') && cb.length > 2 ? cb : 'on${Emitter._cap(cb)}';
            if (_isCleanParamName(norm, usedParams, first.emitter.tokens)) {
              chosen = norm;
              claimedCbs
                ..add(cb)
                ..add(norm);
              break;
            }
          }
        }
      }
      // 3. Authored JSX prop-value match (`<MetricBanner eyebrow="..." value="..." delta="..." />`).
      if (chosen == null) {
        if (jsxPropNames[ser] case final matchedProp?) {
          if (_isCleanParamName(matchedProp, usedParams, first.emitter.tokens, isWidgetSlot: isWidgetSlot, isJsxExplicit: true)) {
            chosen = matchedProp;
          }
        }
      }
      // 4. Widget slot name (`icon`, `footer`, `child`).
      if (chosen == null && isWidgetSlot && _isCleanParamName(role, usedParams, first.emitter.tokens, isWidgetSlot: true)) {
        chosen = role;
      }
      // 5. Contextual heuristic naming (`priceText`, `badgeColor`).
      if (chosen == null &&
          (roleSeries[role]!.length > 1 ||
              !_isCleanParamName(role, usedParams, first.emitter.tokens, isWidgetSlot: isWidgetSlot))) {
        final leafUses = [for (final c in group) c.leaves[i].toEmitterLeaf()];
        for (final cand in first.emitter._paramNames(leafUses, role)) {
          if (cand.length <= 28 &&
              _isCleanParamName(cand, usedParams, first.emitter.tokens, isWidgetSlot: isWidgetSlot)) {
            chosen = cand;
            break;
          }
        }
      }
      var name = chosen ?? role;
      if (!_isCleanParamName(name, usedParams, first.emitter.tokens, isWidgetSlot: isWidgetSlot)) {
        final base = name.replaceFirst(RegExp(r'\d+$'), '');
        if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(base)) {
          for (var s = 1; s <= 52; s++) {
            final cand = '$base${Emitter._alphaSuffix(s)}';
            if (_isCleanParamName(cand, usedParams, first.emitter.tokens, isWidgetSlot: isWidgetSlot)) {
              name = cand;
              break;
            }
          }
        }
      }
      if (!_isCleanParamName(name, usedParams, first.emitter.tokens, isWidgetSlot: isWidgetSlot)) return false;
      usedParams.add(name);
      paramNamesByIdx[i] = name;
      bySeries[ser] = name;
      paramOrder.add((name, leafType, i));
    }

    if (paramOrder.length > _maxExtractedParams) return false;

    // Build proposed substitution on `first.body` (preserving `Param!` when an
    // optional slot was wrapped in `Cond('<slot> != null', ...)`) and normalize
    // any `paletteColorCall`.
    final subst = Map<X, X>.identity();
    var bodyWithConds = first.body;
    for (final i in differ) {
      final newName = paramNamesByIdx[i]!;
      final prevSub = first.def?.subst[first.leaves[i].x];
      if (prevSub is Then && prevSub.suffix == '!' && prevSub.target is Param) {
        final oldName = (prevSub.target as Param).name;
        if (oldName != newName) {
          bodyWithConds = _WidgetExtract._rewriteCondNullName(bodyWithConds, oldName, newName);
        }
        subst[first.leaves[i].x] = Then(Param(newName), '!');
      } else {
        subst[first.leaves[i].x] = Param(newName);
      }
    }
    final templateBody = _normalizePaletteCalls(bodyWithConds, subst, group);

    // EXPANSION ORACLE: verify bit-for-bit AST equivalence AND final lexical
    // bindings (catching loop/closure shadowing and shared-palette overrides)
    // for EVERY candidate across every participating screen before mutating ASTs.
    final ownerSvgMap = _svgByLocal[first.emitter]!;
    for (final c in group) {
      final argEnv = <String, String>{};
      for (final (pName, _, idx) in paramOrder) {
        final ex = c.leaves[idx].existingParam;
        final argNode = ex != null ? Param(ex) : c.leaves[idx].x;
        argEnv[pName] = _crossOracleKey(
          c.emitter,
          argNode,
          svgMap: _svgByLocal[c.emitter]!,
          inSharedContext: false,
        );
      }
      final expanded = _crossOracleKey(
        first.emitter,
        templateBody,
        svgMap: ownerSvgMap,
        templateSubst: subst,
        envVal: argEnv,
        inSharedContext: true,
      );
      final actual = _crossOracleKey(
        c.emitter,
        c.body,
        svgMap: _svgByLocal[c.emitter]!,
        templateSubst: c.def?.subst,
        inSharedContext: false,
      );
      if (expanded != actual) {
        if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
          stderr.writeln('CROSS-SCREEN ORACLE DECLINED ${first.hintName} (${screens.length} screens)');
        }
        return false;
      }
    }

    // Claim a clean, unnumbered public PascalCase name.
    final pubName = _claimCleanPublicName(_pickPublicHint(group));
    if (pubName == null) return false;

    for (final (pName, _, _) in paramOrder) {
      first.emitter.tokens.reserve(pName);
    }

    final silent = Set<X>.identity();
    for (var i = 0; i < first.comments.length; i++) {
      if (group.any((c) => c.comments.length != first.comments.length || c.comments[i].$2 != first.comments[i].$2)) {
        silent.add(first.comments[i].$1);
      }
    }
    final doc = first.doc != null && group.every((c) => c.doc == first.doc) ? first.doc : null;
    final params = [for (final (pName, pType, _) in paramOrder) (pName, pType)];
    final sortedScreens = screens.toList()..sort();

    final comp = _PromotedCrossComp(
      pubName: pubName,
      ownerEmitter: first.emitter,
      params: params,
      body: templateBody,
      subst: subst,
      silent: silent,
      doc: doc,
      sourceScreens: sortedScreens,
    );
    _components.add(comp);
    _oracleDefs[pubName] = _Def(pubName, params, templateBody, subst, silent, doc: doc);
    _oracleSvgByLocal[pubName] = ownerSvgMap;

    // Commit call-site rewrites on every participating screen.
    for (final c in group) {
      c.emitter._promotedPublicNames.add(pubName);
      final sources = c.emitter._crossSources.putIfAbsent(
        pubName,
        () =>
            _ComponentSources([for (final (name, type, i) in paramOrder) _parameter(name, type, first.leaves[i].role)]),
      );
      sources.nodes.addAll(c.def?.sources ?? [if (c.emitter._refNode[c.ref] case final n?) n]);
      for (final (_, _, i) in paramOrder) {
        c.emitter._dynamicLeaf(c.leaves[i].x, first.leaves[i].role);
      }
      mutatedEmitters.add(c.emitter);
      if (c.ref case final r?) {
        final callNamed = <String, X>{};
        for (final (pName, pType, idx) in paramOrder) {
          final argX = c.leaves[idx].x;
          if (pType.endsWith('?') && argX is Lit && argX.code == 'null') continue;
          if (pType == 'VoidCallback?' &&
              argX is Tap &&
              (argX.role == pName ||
                  (claimedCbs.contains(argX.role) &&
                      group.every((m) => m.leaves[idx].x is Tap && (m.leaves[idx].x as Tap).role == argX.role)))) {
            continue;
          }
          callNamed[pName] = argX;
        }
        r.call = Call(pubName, named: callNamed);
        touchedRefs.add(r);
        _collectInnerRefs(r.body, touchedRefs.add);
      } else if (c.def case final d?) {
        _rewriteDefCallsToPublic(c.emitter, d.name, pubName, paramOrder, c.leaves);
        c.emitter._defs.remove(d);
        touchedDefs.add(d);
        _collectInnerRefs(d.body, touchedRefs.add);
      }
    }
    return true;
  }

  static bool _isCleanParamName(
    String name,
    Set<String> used,
    Tokens tokens, {
    bool isWidgetSlot = false,
    bool isJsxExplicit = false,
  }) {
    if (name.isEmpty ||
        !RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(name) ||
        RegExp(r'\d+$').hasMatch(name) ||
        used.contains(name)) {
      return false;
    }
    final allowPlaceholderCb =
        (isWidgetSlot || isJsxExplicit) &&
        _WidgetExtract._unreferencedPlaceholderCallbacks.contains(name) &&
        !tokens.colorRoles.containsValue(name);
    if (!allowPlaceholderCb && tokens.isTaken(name)) return false;
    return (isWidgetSlot && name == 'child') || !Emitter._reservedParams.contains(name);
  }

  /// Matches differing cross-screen leaf series against authored JSX
  /// `component.props` values across [group]'s source nodes.
  static Map<String, String> _matchCrossJsxPropNames(
    List<_CrossCandidate> group,
    List<int> differ,
    String Function(int, List<_CrossCandidate>) seriesOf,
  ) {
    if (group.any((c) => c.sourceNodes.isEmpty || c.sourceNodes.any((n) => n.component == null))) {
      return const {};
    }
    final allPropKeys = <String>{
      for (final c in group)
        for (final n in c.sourceNodes) ...n.component!.props.keys,
    }.toList()
      ..sort();
    if (allPropKeys.isEmpty) return const {};

    final first = group.first;
    final seriesRep = <String, int>{};
    for (final i in differ) {
      final t = first.leaves[i].type;
      if (t == 'Widget' || t == 'Widget?' || t == 'VoidCallback?') continue;
      if (group.any((c) => c.leaves[i].existingParam != null)) continue;
      seriesRep.putIfAbsent(seriesOf(i, group), () => i);
    }
    if (seriesRep.isEmpty) return const {};

    final matchesByProp = <String, Set<String>>{};
    final matchesBySeries = <String, List<String>>{};
    for (final pk in allPropKeys) {
      final clean = Emitter._words(pk);
      if (clean == null || clean.isEmpty || RegExp(r'\d+$').hasMatch(clean)) continue;
      final propValsPerCand = <List<Object?>>[
        for (final c in group) [for (final n in c.sourceNodes) n.component!.props[pk]],
      ];
      final flatProps = [for (final list in propValsPerCand) ...list];
      final hasBoolTrue = flatProps.any((v) => v == true) && flatProps.every((v) => v == null || v is bool);
      for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
        final leafType = first.leaves[idx].type;
        final leafRole = first.leaves[idx].role;
        var allMatch = true;
        for (var j = 0; j < group.length; j++) {
          final scalar = _WidgetExtract._leafScalarValue(group[j].leaves[idx].x, leafType);
          final cProps = propValsPerCand[j];
          if (cProps.isEmpty ||
              !cProps.every(
                (pv) => _WidgetExtract._propMatchesLeafScalar(
                  pv,
                  scalar,
                  leafType,
                  leafRole,
                  allowOmittedBool: hasBoolTrue && leafType == 'bool',
                ),
              )) {
            allMatch = false;
            break;
          }
        }
        if (allMatch) {
          (matchesByProp[pk] ??= {}).add(ser);
          (matchesBySeries[ser] ??= []).add(pk);
        }
      }
    }

    final result = <String, String>{};
    final claimedProps = <String>{};
    for (final MapEntry(key: ser, value: pks) in matchesBySeries.entries) {
      final unique = [
        for (final pk in pks)
          if (matchesByProp[pk]!.length == 1) pk,
      ];
      if (unique.isEmpty) continue;
      unique.sort((a, b) {
        final lc = a.length.compareTo(b.length);
        return lc != 0 ? lc : a.compareTo(b);
      });
      final clean = Emitter._words(unique.first);
      if (clean != null && clean.isNotEmpty) {
        result[ser] = clean;
        claimedProps.add(unique.first);
      }
    }
    // Pass 2: constant-affix match for remaining unmatched String series/props.
    final affixByProp = <String, Set<String>>{};
    final affixBySeries = <String, List<String>>{};
    for (final pk in allPropKeys) {
      if (claimedProps.contains(pk)) continue;
      final clean = Emitter._words(pk);
      if (clean == null || clean.isEmpty || RegExp(r'\d+$').hasMatch(clean)) continue;
      final propVals = <Object?>[];
      var uniformPerCand = true;
      for (final c in group) {
        final vals = {for (final n in c.sourceNodes) n.component!.props[pk]};
        if (vals.length != 1) {
          uniformPerCand = false;
          break;
        }
        propVals.add(vals.single);
      }
      if (!uniformPerCand) continue;
      for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
        if (result.containsKey(ser) || first.leaves[idx].type != 'String') continue;
        final leafVals = [
          for (var j = 0; j < group.length; j++)
            _WidgetExtract._leafScalarValue(group[j].leaves[idx].x, 'String') as String?,
        ];
        if (_WidgetExtract._propAffixMatchesStringSeries(propVals, leafVals)) {
          (affixByProp[pk] ??= {}).add(ser);
          (affixBySeries[ser] ??= []).add(pk);
        }
      }
    }
    for (final MapEntry(key: ser, value: pks) in affixBySeries.entries) {
      final unique = [
        for (final pk in pks)
          if (affixByProp[pk]!.length == 1) pk,
      ];
      if (unique.isEmpty) continue;
      unique.sort((a, b) {
        final lc = a.length.compareTo(b.length);
        return lc != 0 ? lc : a.compareTo(b);
      });
      final clean = Emitter._words(unique.first);
      if (clean != null && clean.isNotEmpty) result[ser] = clean;
    }
    return result;
  }

  /// Cross-screen pre-grouping pass by explicit `component.name`: unifies
  /// structurally compatible variants of the same named JSX component across
  /// `>= 2` screens (e.g. `<PricingCard featured={true} />` on Screen A and
  /// `<PricingCard featured={false} />` on Screen B) into one promoted public
  /// widget in `components.dart`, strictly verified by `_crossOracleKey`.
  int _tryPromoteByComponentName(
    List<_CrossCandidate> candidates,
    Map<Emitter, Map<String, int>> callCountsByDef,
    Set<Ref> touchedRefs,
    Set<_Def> touchedDefs,
    Set<Emitter> mutatedEmitters,
  ) {
    final byComp = <String, List<_CrossCandidate>>{};
    for (final c in candidates) {
      final cn = c.componentName;
      if (cn == null || cn.isEmpty) continue;
      byComp.putIfAbsent(cn, () => []).add(c);
    }
    if (byComp.isEmpty) return 0;

    var promoted = 0;
    final compNames = byComp.keys.toList()..sort();
    for (final cn in compNames) {
      final filtered = _filterNonOverlapping(byComp[cn]!, touchedRefs, touchedDefs);
      final screens = {for (final c in filtered) c.emitter.page.id};
      if (screens.length < 2) continue;

      // Group by structural signature; skip if all instances already share one
      // exact signature (the standard exact-sig pass handles those directly).
      final bySig = <String, List<_CrossCandidate>>{};
      for (final c in filtered) {
        final meta = [for (final l in c.leaves) '${l.type}:${l.role}'].join(',');
        bySig.putIfAbsent('${c.sig}\n$meta', () => []).add(c);
      }
      if (bySig.length != 2) continue;

      final [shapeA, shapeB] = bySig.values.toList();
      // Verify every `_Def` member supplies all required params at call sites.
      if (filtered.any((c) => c.def != null && !_allCallsHaveParams(c.emitter, c.def!))) {
        continue;
      }
      if (_tryUnifyNamedComponentPair(
        cn,
        shapeA,
        shapeB,
        touchedRefs,
        touchedDefs,
        mutatedEmitters,
      )) {
        promoted++;
      }
    }
    return promoted;
  }

  /// Unifies two distinct structural shapes [shapeA] and [shapeB] of the same
  /// explicit JSX component [compName] across screens using a distinguishing
  /// boolean JSX prop (e.g. `featured`) and optional `Cond`/`Sel` alignment,
  /// committing ONLY after exact `_crossOracleKey` verification on every screen.
  bool _tryUnifyNamedComponentPair(
    String compName,
    List<_CrossCandidate> shapeA,
    List<_CrossCandidate> shapeB,
    Set<Ref> touchedRefs,
    Set<_Def> touchedDefs,
    Set<Emitter> mutatedEmitters,
  ) {
    final all = [...shapeA, ...shapeB];
    final screens = {for (final c in all) c.emitter.page.id};
    if (screens.length < 2) return false;

    // Detect distinguishing boolean JSX prop from `component.props`.
    String? flagName;
    var aOn = true;
    final propKeys = <String>{
      for (final c in all)
        for (final n in c.sourceNodes) ...?n.component?.props.keys,
    }.toList()
      ..sort();
    for (final pk in propKeys) {
      final rawA = [for (final c in shapeA) for (final n in c.sourceNodes) n.component?.props[pk]];
      final rawB = [for (final c in shapeB) for (final n in c.sourceNodes) n.component?.props[pk]];
      if (rawA.isEmpty || rawB.isEmpty) continue;
      if (rawA.any((v) => v != null && v is! bool) || rawB.any((v) => v != null && v is! bool)) continue;
      if (!rawA.any((v) => v == true) && !rawB.any((v) => v == true)) continue;
      final va = {for (final v in rawA) v == true};
      final vb = {for (final v in rawB) v == true};
      if (va.length == 1 && vb.length == 1 && va.single != vb.single) {
        final clean = Emitter._words(pk);
        if (clean != null && _isCleanParamName(clean, const {}, shapeA.first.emitter.tokens)) {
          flagName = clean;
          aOn = va.single;
          break;
        }
      }
    }
    if (flagName == null) return false;

    final onGroup = aOn ? shapeA : shapeB;
    final offGroup = aOn ? shapeB : shapeA;
    final repOn = onGroup.first;
    final repOff = offGroup.first;
    final ownerEmitter = repOn.emitter;
    final ownerSvgMap = _svgByLocal[ownerEmitter]!;
    final offSvgMap = _svgByLocal[repOff.emitter]!;

    // Translate any screen-local `_svgN` from `repOff` into `ownerEmitter`'s SVG table
    // so both arms of `Sel` / `Cond` resolve identically under `ownerEmitter`.
    X importOffSvgs(X root) {
      if (identical(repOff.emitter, ownerEmitter) || offSvgMap.isEmpty) return root;
      X walk(X x) {
        switch (x) {
          case Lit l:
            final raw = offSvgMap[l.code];
            if (raw != null) {
              final id = ownerEmitter._svgs.putIfAbsent(raw, () => '_svg${ownerEmitter._svgs.length}');
              ownerSvgMap[id] = raw;
              return Lit(id, k: l.k);
            }
            return l;
          case Ref r:
            if (r.call != null) return r;
            final nb = walk(r.body);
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
            return x.mapChildren(walk);
        }
      }

      return walk(root);
    }

    final expandedMemo = Expando<int>();
    final sizeOn = ownerEmitter._expanded(repOn.body, expandedMemo);
    final sizeOff = repOff.emitter._expanded(repOff.body, expandedMemo);
    if (sizeOn + sizeOff > 12000) return false;

    final importedOffBody = importOffSvgs(repOff.body);
    final shapeCache = <(X, String), String>{};
    final leavesCache = <(X, String), List<_CrossLeaf>>{};
    String crossShapeOf(Emitter em, X x, String ctx, Map<String, String> svgM, Set<String> cbs) {
      return shapeCache[(x, ctx)] ??= () {
        final sb = StringBuffer();
        final leaves = <_CrossLeaf>[];
        final ok = _crossWalk(
          em,
          x,
          sb,
          leaves,
          ctx,
          svgMap: svgM,
          enclosingDef: null,
          visitedSubst: null,
          comments: <(X, String)>[],
          paletteKeys: <String>[],
          allowedCallbacks: cbs,
        );
        if (ok) leavesCache[(x, ctx)] = leaves;
        return ok ? sb.toString() : '#ERR#${identityHashCode(x)}';
      }();
    }

    Map<String, Object?> commonPropsOf(List<Node> nodes) {
      if (nodes.isEmpty) return const {};
      final out = <String, Object?>{};
      for (final pk in propKeys) {
        if (pk == flagName) continue;
        final vals = {for (final n in nodes) n.component?.props[pk]};
        if (vals.length == 1 && vals.single != null) out[pk] = vals.single;
      }
      return out;
    }

    final onRepProps = commonPropsOf(repOn.sourceNodes);
    final offRepProps = commonPropsOf(repOff.sourceNodes);
    final sharedPropKeys = [for (final pk in propKeys) if (onRepProps.containsKey(pk) && offRepProps.containsKey(pk)) pk];
    const alignStyleTypes = {'TextStyle', 'Color', 'BoxDecoration', 'Decoration', 'EdgeInsets', 'IconData', 'double', 'int'};

    int scoreCrossListPair(X onItem, X offItem, String ctx) {
      var score = 0;
      if (_crossOracleKey(ownerEmitter, onItem, svgMap: ownerSvgMap, inSharedContext: false) ==
          _crossOracleKey(repOff.emitter, offItem, svgMap: ownerSvgMap, inSharedContext: false)) {
        score += 1000;
      }
      final onLeaves = leavesCache[(onItem, ctx)] ?? const <_CrossLeaf>[];
      final offLeaves = leavesCache[(offItem, ctx)] ?? const <_CrossLeaf>[];
      for (var k = 0; k < onLeaves.length && k < offLeaves.length; k++) {
        final ol = onLeaves[k], fl = offLeaves[k];
        if (_crossOracleKey(ownerEmitter, ol.x, svgMap: ownerSvgMap, inSharedContext: false) ==
            _crossOracleKey(repOff.emitter, fl.x, svgMap: ownerSvgMap, inSharedContext: false)) {
          score += alignStyleTypes.contains(ol.type) ? 120 : 80;
        }
        if (sharedPropKeys.isNotEmpty && ol.type == fl.type) {
          final ov = _WidgetExtract._leafScalarValue(ol.x, ol.type);
          final fv = _WidgetExtract._leafScalarValue(fl.x, fl.type);
          if (ov != null && fv != null) {
            var matchedProp = false;
            for (final pk in sharedPropKeys) {
              if (_WidgetExtract._propMatchesLeafScalar(onRepProps[pk], ov, ol.type, ol.role) &&
                  _WidgetExtract._propMatchesLeafScalar(offRepProps[pk], fv, fl.type, fl.role)) {
                score += 500;
                matchedProp = true;
                break;
              }
            }
            if (!matchedProp && ol.type == 'String') {
              for (final pk in sharedPropKeys) {
                if (_WidgetExtract._propAffixMatchesStringSeries([onRepProps[pk], offRepProps[pk]], [ov as String?, fv as String?])) {
                  score += 450;
                  break;
                }
              }
            }
          }
        }
      }
      final onUnwrapped = onItem is Named ? onItem.inner : onItem;
      final offUnwrapped = offItem is Named ? offItem.inner : offItem;
      if (onUnwrapped is Ref && offUnwrapped is Ref) {
        final onNode = ownerEmitter._refNode[onUnwrapped];
        final offNode = repOff.emitter._refNode[offUnwrapped];
        if (onNode != null && offNode != null) {
          final os = onNode.component?.slot?.trim();
          final fs = offNode.component?.slot?.trim();
          if (os != null && os.isNotEmpty && os == fs) score += 400;
          final oc = onNode.attrs['class']?.trim();
          final fc = offNode.attrs['class']?.trim();
          if (oc != null && oc.isNotEmpty && oc == fc) score += 40;
          if (onNode.name != null && onNode.name!.isNotEmpty && onNode.name == offNode.name) score += 20;
          if (onNode.tag == offNode.tag) score += 10;
        } else if (onUnwrapped.name != null && onUnwrapped.name!.isNotEmpty && onUnwrapped.name == offUnwrapped.name) {
          score += 20;
        }
      }
      return score;
    }

    var diffCost = 0;
    final flagLeafMarkers = <Lit>[];
    var usedCondFlag = false;

    X unite(X onX, X offX, String ctx) {
      if (identical(onX, offX)) return onX;
      final onS = crossShapeOf(ownerEmitter, onX, ctx, ownerSvgMap, repOn.declaredCallbacks);
      final offS = crossShapeOf(repOff.emitter, offX, ctx, ownerSvgMap, repOff.declaredCallbacks);
      if (onS == offS && !onS.startsWith('#ERR#')) {
        // When both sides have identical structural shape, if they are invariant
        // style/color leaves that differ solely between `onGroup` and `offGroup`
        // (and aren't matched by a dedicated scalar prop), keep them as `onX`
        // and let leaf differencing / `Sel` handle it cleanly.
        return onX;
      }

      X apart() {
        diffCost += ownerEmitter._expanded(onX, expandedMemo) + repOff.emitter._expanded(offX, expandedMemo);
        final flagLit = Lit('true');
        flagLeafMarkers.add(flagLit);
        return Sel(flagName!, flagLit, onX, offX);
      }

      // Unwrap Ref / Named / decorative Tok transparently so matching widgets align.
      final a = onX is Ref && onX.call == null
          ? onX.body
          : (onX is Tok && (onX.kind == 'd' || onX.kind == 'p') ? onX.value : onX);
      final b = offX is Ref && offX.call == null
          ? offX.body
          : (offX is Tok && (offX.kind == 'd' || offX.kind == 'p') ? offX.value : offX);
      if (!identical(a, onX) || !identical(b, offX)) {
        return unite(a, b, ctx);
      }

      switch ((a, b)) {
        case (Named na, Named nb):
          return na.name == nb.name ? Named(na.name, unite(na.inner, nb.inner, ctx)) : unite(na.inner, nb.inner, ctx);
        case (Sel _, _) || (_, Sel _):
          return apart();
        case (Call ca, Call cb)
            when ca.name == cb.name &&
                ca.name != paletteColorCall &&
                ca.pos.length == cb.pos.length &&
                ca.ctorConst == cb.ctorConst:
          final nextNamed = <String, X>{};
          for (final k in {...ca.named.keys, ...cb.named.keys}) {
            final defVal = argDefaults[ca.name]?[k];
            final va = ca.named[k] ?? (defVal == null ? null : Lit(defVal));
            final vb = cb.named[k] ?? (defVal == null ? null : Lit(defVal));
            if (va == null || vb == null) return apart();
            nextNamed[k] = unite(va, vb, '${ca.name}.$k');
          }
          final nextPos = [for (var i = 0; i < ca.pos.length; i++) unite(ca.pos[i], cb.pos[i], ca.name)];
          return ca.rebuild(pos: nextPos, named: nextNamed);
        case (ListX la, ListX lb) when la.items.length == lb.items.length:
          final merged = [for (var i = 0; i < la.items.length; i++) unite(la.items[i], lb.items[i], ctx)];
          if (merged.any((m) => m is Sel && (m.on is Cond || m.off is Cond))) return apart();
          return la.rebuild(merged);
        case (ListX la, ListX lb) when la.items.length != lb.items.length:
          final onLonger = la.items.length > lb.items.length;
          final longer = onLonger ? la.items : lb.items;
          final shorter = onLonger ? lb.items : la.items;
          final mapping = _WidgetExtract._alignUnequalList(
            longerLen: longer.length,
            shorterLen: shorter.length,
            canMatch: (i, j) {
              final onItem = onLonger ? longer[i] : shorter[j];
              final offItem = onLonger ? shorter[j] : longer[i];
              final sOn = crossShapeOf(ownerEmitter, onItem, ctx, ownerSvgMap, repOn.declaredCallbacks);
              final sOff = crossShapeOf(repOff.emitter, offItem, ctx, ownerSvgMap, repOff.declaredCallbacks);
              return !sOn.startsWith('#ERR#') && sOn == sOff;
            },
            canSkip: (i) => longer[i] is! Cond,
            pairScore: (i, j) {
              final onItem = onLonger ? longer[i] : shorter[j];
              final offItem = onLonger ? shorter[j] : longer[i];
              return scoreCrossListPair(onItem, offItem, ctx);
            },
          );
          if (mapping != null) {
            final condTest = onLonger ? flagName! : '!$flagName';
            final merged = <X>[];
            var j = 0;
            for (var i = 0; i < longer.length; i++) {
              if (j < mapping.length && mapping[j] == i) {
                final onItem = onLonger ? longer[i] : shorter[j];
                final offItem = onLonger ? shorter[j] : longer[i];
                merged.add(unite(onItem, offItem, ctx));
                j++;
              } else {
                final extra = longer[i];
                diffCost += (onLonger ? ownerEmitter : repOff.emitter)._expanded(extra, expandedMemo);
                merged.add(Cond(condTest, extra));
              }
            }
            usedCondFlag = true;
            return la.rebuild(merged);
          }
          return apart();
        case (Fn fa, Fn fb) when fa.params == fb.params:
          return Fn(fa.params, unite(fa.body, fb.body, ctx));
        case (Then ta, Then tb) when ta.suffix == tb.suffix:
          return Then(unite(ta.target, tb.target, ctx), ta.suffix);
        default:
          // Neutral wrapper insertion (e.g. extra `DecoratedBox` / `Padding` on featured card).
          for (final (x, y, xIsOn) in [(a, b, true), (b, a, false)]) {
            if (x is! Call || (y is Call && y.name == x.name) || _hasParentDataRoot(y)) continue;
            final n = Emitter._neutralWrappers[x.name];
            if (n == null || x.pos.isNotEmpty || x.named.keys.any((k) => k != n.$1 && k != 'child')) continue;
            final neutral = n.$2.endsWith('()') ? Call(n.$2.substring(0, n.$2.length - 2)) : Lit(n.$2);
            final wrapped = Call(x.name, named: {n.$1: neutral, 'child': y}, ctorConst: x.ctorConst)..why = x.why;
            return xIsOn ? unite(a, wrapped, ctx) : unite(wrapped, b, ctx);
          }
          return apart();
      }
    }

    final unitedBody = unite(repOn.body, importedOffBody, '');
    if (unitedBody is Sel || diffCost * 2 > sizeOn + sizeOff) return false;
    if (flagLeafMarkers.isEmpty && !usedCondFlag) return false;

    final allCbs = <String>{for (final c in all) ...c.declaredCallbacks};
    // Verify united body is cross-screen safe (temporarily allowing `flagName` as a Cond guard).
    final dummyDef = _Def(compName, [(flagName, 'bool')], unitedBody, const {}, const {});
    if (!_isCrossScreenSafe(
      ownerEmitter,
      unitedBody,
      enclosingDef: dummyDef,
      svgMap: ownerSvgMap,
      forbiddenOuterBinders: const {},
      allowedCallbacks: allCbs,
    )) {
      return false;
    }

    // Collect leaves along the united template, tracking which leaves live in
    // shared positions vs on-only (`Sel.on` / `Cond(flag)`) vs off-only (`Sel.off` / `Cond(!flag)`).
    final templateSig = StringBuffer();
    final templateLeaves = <_CrossLeaf>[];
    final templateComments = <(X, String)>[];
    final templatePalettes = <String>[];
    if (!_crossWalk(
      ownerEmitter,
      unitedBody,
      templateSig,
      templateLeaves,
      '',
      svgMap: ownerSvgMap,
      enclosingDef: null,
      visitedSubst: null,
      comments: templateComments,
      paletteKeys: templatePalettes,
      allowedCallbacks: allCbs,
    )) {
      return false;
    }

    // Map each candidate's original leaves onto the template leaves by walking
    // `unitedBody` alongside each candidate's body (`onGroup` takes `on` arms,
    // `offGroup` takes `off` arms).
    final markerSet = Set<X>.identity()..addAll(flagLeafMarkers);
    final candLeafVals = <int, List<X>>{for (var i = 0; i < templateLeaves.length; i++) i: <X>[]};
    final leafIdxByX = Map<X, int>.identity();
    for (var i = 0; i < templateLeaves.length; i++) {
      leafIdxByX[templateLeaves[i].x] = i;
    }

    bool alignCandidate(_CrossCandidate cand, bool isOn) {
      final assigned = <int, X>{};
      bool match(X tpl, X actual) {
        if (markerSet.contains(tpl)) {
          final idx = leafIdxByX[tpl];
          if (idx != null) assigned[idx] = Lit('$isOn');
          return true;
        }
        if (leafIdxByX[tpl] case final idx?) {
          // Verify actual matches expected leaf type/value structurally.
          if (actual is Sel) return false;
          final existingSub = cand.def?.subst[actual];
          if (existingSub is Param) {
            assigned[idx] = existingSub;
          } else if (existingSub is Then && existingSub.suffix == '!' && existingSub.target is Param) {
            assigned[idx] = existingSub.target;
          } else {
            assigned[idx] = actual;
          }
          return true;
        }
        if (tpl is Sel) {
          final fIdx = leafIdxByX[tpl.flag];
          if (fIdx != null) assigned[fIdx] = Lit('$isOn');
          return match(isOn ? tpl.on : tpl.off, actual);
        }
        // Unwrap Ref / Named / decorative Tok symmetrically.
        final a = actual is Ref && actual.call == null
            ? actual.body
            : (actual is Tok && (actual.kind == 'd' || actual.kind == 'p') ? actual.value : actual);
        if (!identical(a, actual)) return match(tpl, a);
        final t = tpl is Ref && tpl.call == null
            ? tpl.body
            : (tpl is Tok && (tpl.kind == 'd' || tpl.kind == 'p') ? tpl.value : tpl);
        if (!identical(t, tpl)) return match(t, a);
        if (t is Named) return match(t.inner, a is Named ? a.inner : a);
        if (a is Named) return match(t, a.inner);

        switch ((t, a)) {
          case (Call ct, Call ca) when ct.name == ca.name && ct.pos.length == ca.pos.length:
            for (var i = 0; i < ct.pos.length; i++) {
              if (!match(ct.pos[i], ca.pos[i])) return false;
            }
            for (final k in ct.named.keys) {
              final defVal = argDefaults[ct.name]?[k];
              final va = ca.named[k] ?? (defVal == null ? null : Lit(defVal));
              if (va == null) return false;
              if (!match(ct.named[k]!, va)) return false;
            }
            return true;
          case (Call ct, _) when Emitter._neutralWrappers.containsKey(ct.name) && ct.named.containsKey('child'):
            // Neutral wrapper added around `actual` in `unite`: unwrap to `child`.
            return match(ct.named['child']!, a);
          case (ListX lt, ListX la):
            final activeTpl = <X>[];
            for (final it in lt.items) {
              if (it is Cond && (it.test == flagName || it.test == '!$flagName')) {
                final active = it.test == flagName ? isOn : !isOn;
                if (active) activeTpl.add(it.item);
              } else {
                activeTpl.add(it);
              }
            }
            if (activeTpl.length != la.items.length) return false;
            for (var i = 0; i < activeTpl.length; i++) {
              if (!match(activeTpl[i], la.items[i])) return false;
            }
            return true;
          case (Fn ft, Fn fa) when ft.params == fa.params:
            return match(ft.body, fa.body);
          case (Then tt, Then ta) when tt.suffix == ta.suffix:
            return match(tt.target, ta.target);
          case (Lit lt, Lit la):
            return lt.code == la.code;
          default:
            return _crossOracleKey(ownerEmitter, t, svgMap: ownerSvgMap, inSharedContext: false) ==
                _crossOracleKey(cand.emitter, a, svgMap: _svgByLocal[cand.emitter]!, inSharedContext: false);
        }
      }

      if (!match(unitedBody, cand.body)) return false;
      for (var i = 0; i < templateLeaves.length; i++) {
        // Leaves inside the inactive branch of a `Sel`/`Cond` keep their template value.
        candLeafVals[i]!.add(assigned[i] ?? templateLeaves[i].x);
      }
      return true;
    }

    for (final c in onGroup) {
      if (!alignCandidate(c, true)) return false;
    }
    for (final c in offGroup) {
      if (!alignCandidate(c, false)) return false;
    }

    // Determine which leaves actually vary across `all` (or are the `flagName`
    // markers or declared component callbacks).
    final usedParams = <String>{..._lexicalBinders(unitedBody), flagName};
    final subst = Map<X, X>.identity();
    final params = <(String, String)>[];
    final paramSpecs = <({String name, String type, String role, int? leafIdx, bool isFlag})>[];

    // Always bind the distinguishing boolean flag (`featured`) first.
    params.add((flagName, 'bool'));
    paramSpecs.add((name: flagName, type: 'bool', role: flagName, leafIdx: null, isFlag: true));
    for (final m in flagLeafMarkers) {
      subst[m] = Param(flagName);
    }

    final differ = <int>[];
    final compCbIndices = <int>{};
    for (var i = 0; i < templateLeaves.length; i++) {
      if (markerSet.contains(templateLeaves[i].x)) continue;
      final vals = candLeafVals[i]!;
      if (templateLeaves[i].type == 'VoidCallback?' && vals.every((v) => v is Tap || v is Param)) {
        compCbIndices.add(i);
        differ.add(i);
        continue;
      }
      final hasParam = vals.any((v) => v is Param);
      final keys = {
        for (var j = 0; j < all.length; j++)
          _crossOracleKey(all[j].emitter, vals[j], svgMap: _svgByLocal[all[j].emitter]!, inSharedContext: false),
      };
      if (hasParam || keys.length > 1) differ.add(i);
    }

    // Match differing leaves against authored JSX `component.props` values.
    final propKeysSorted = propKeys;
    final seriesByIdx = <int, String>{};
    final seriesRep = <String, int>{};
    for (final i in differ) {
      final ser =
          '${templateLeaves[i].type}::${[for (var j = 0; j < all.length; j++) _crossOracleKey(all[j].emitter, candLeafVals[i]![j], svgMap: _svgByLocal[all[j].emitter]!, inSharedContext: false)].join('|||')}';
      seriesByIdx[i] = ser;
      seriesRep.putIfAbsent(ser, () => i);
    }
    final matchesByProp = <String, Set<String>>{};
    final matchesBySeries = <String, List<String>>{};
    for (final pk in propKeysSorted) {
      final clean = Emitter._words(pk);
      if (clean == null || clean.isEmpty || clean == flagName || RegExp(r'\d+$').hasMatch(clean)) continue;
      for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
        final lt = templateLeaves[idx].type;
        if (lt == 'Widget' || lt == 'Widget?' || lt == 'VoidCallback?') continue;
        final lr = templateLeaves[idx].role;
        var okMatch = true;
        var matchedAnyConcrete = false;
        for (var j = 0; j < all.length; j++) {
          final val = candLeafVals[idx]![j];
          if (val is Param) {
            if (val.name != clean) {
              okMatch = false;
              break;
            }
            continue;
          }
          matchedAnyConcrete = true;
          final scalar = _WidgetExtract._leafScalarValue(val, lt);
          final nodes = all[j].sourceNodes;
          if (nodes.isEmpty ||
              !nodes.every((n) => _WidgetExtract._propMatchesLeafScalar(n.component?.props[pk], scalar, lt, lr))) {
            okMatch = false;
            break;
          }
        }
        if (okMatch && matchedAnyConcrete) {
          (matchesByProp[pk] ??= {}).add(ser);
          (matchesBySeries[ser] ??= []).add(pk);
        }
      }
    }
    // Pass 2: constant-affix match for remaining unmatched String series/props
    // (handles word-joiner slash splits like "$29/mo" -> "$29/" + "mo").
    final claimedExactSeries = <String>{};
    final claimedExactProps = <String>{};
    for (final MapEntry(key: ser, value: pks) in matchesBySeries.entries) {
      final unique = [for (final pk in pks) if (matchesByProp[pk]!.length == 1) pk];
      if (unique.isNotEmpty) {
        claimedExactSeries.add(ser);
        claimedExactProps.addAll(unique);
      }
    }
    final affixByProp = <String, Set<String>>{};
    final affixBySeries = <String, List<String>>{};
    for (final pk in propKeysSorted) {
      if (claimedExactProps.contains(pk)) continue;
      final clean = Emitter._words(pk);
      if (clean == null || clean.isEmpty || clean == flagName || RegExp(r'\d+$').hasMatch(clean)) continue;
      for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
        if (claimedExactSeries.contains(ser) || templateLeaves[idx].type != 'String') continue;
        final propVals = <Object?>[];
        final leafVals = <String?>[];
        var okConcrete = true;
        for (var j = 0; j < all.length; j++) {
          final val = candLeafVals[idx]![j];
          if (val is Param) {
            if (val.name != clean) {
              okConcrete = false;
              break;
            }
            continue;
          }
          final nodes = all[j].sourceNodes;
          final pvs = {for (final n in nodes) n.component?.props[pk]};
          if (pvs.length != 1) {
            okConcrete = false;
            break;
          }
          propVals.add(pvs.single);
          leafVals.add(_WidgetExtract._leafScalarValue(val, 'String') as String?);
        }
        if (okConcrete && _WidgetExtract._propAffixMatchesStringSeries(propVals, leafVals)) {
          (affixByProp[pk] ??= {}).add(ser);
          (affixBySeries[ser] ??= []).add(pk);
        }
      }
    }
    for (final MapEntry(key: ser, value: pks) in affixBySeries.entries) {
      for (final pk in pks) {
        if (affixByProp[pk]!.length == 1) {
          (matchesByProp[pk] ??= {}).add(ser);
          (matchesBySeries[ser] ??= []).add(pk);
        }
      }
    }

    final seriesParam = <String, String>{};
    final roleSeries = <String, Set<String>>{};
    for (final i in differ) {
      roleSeries.putIfAbsent(templateLeaves[i].role, () => {}).add(seriesByIdx[i]!);
    }

    // Collapse any pure style/color leaf that differs ONLY between `onGroup` (uniform)
    // and `offGroup` (uniform) and doesn't match a scalar prop into `Sel(flagName, ...)`,
    // keeping the promoted API clean (`featured`, `title`, `price`) without extra style args!
    final styleLeafTypes = const {'Color', 'TextStyle', 'EdgeInsets', 'Decoration', 'BoxDecoration'};
    final selReplacements = Map<X, X>.identity();
    final claimedPairCbs = <String>{};

    for (final i in differ) {
      final ser = seriesByIdx[i]!;
      if (seriesParam[ser] case final existing?) {
        subst[templateLeaves[i].x] = Param(existing);
        continue;
      }
      final leaf = templateLeaves[i];
      final uniqueProps = [
        for (final pk in matchesBySeries[ser] ?? const <String>[])
          if (matchesByProp[pk]!.length == 1) pk,
      ];
      // If a style leaf is constant within `onGroup` and constant within `offGroup`
      // and has no matching authored prop, fold it directly into `featured ? onVal : offVal`.
      if (uniqueProps.isEmpty && styleLeafTypes.contains(leaf.type)) {
        final onKeys = {
          for (var j = 0; j < onGroup.length; j++)
            _crossOracleKey(all[j].emitter, candLeafVals[i]![j], svgMap: _svgByLocal[all[j].emitter]!, inSharedContext: false),
        };
        final offKeys = {
          for (var j = onGroup.length; j < all.length; j++)
            _crossOracleKey(all[j].emitter, candLeafVals[i]![j], svgMap: _svgByLocal[all[j].emitter]!, inSharedContext: false),
        };
        if (onKeys.length == 1 && offKeys.length == 1 && onKeys.single != offKeys.single) {
          final onArm = candLeafVals[i]![0];
          final offArm = importOffSvgs(candLeafVals[i]![onGroup.length]);
          selReplacements[leaf.x] = Sel(flagName, Param(flagName), onArm, offArm);
          continue;
        }
      }

      String? chosen;
      final existingParamNames = {
        for (final v in candLeafVals[i]!)
          if (v is Param) v.name,
      };
      if (existingParamNames.length == 1 &&
          _isCleanParamName(
            existingParamNames.single,
            usedParams,
            ownerEmitter.tokens,
            isWidgetSlot: leaf.type == 'Widget' || leaf.type == 'Widget?',
          )) {
        chosen = existingParamNames.single;
      }
      if (chosen == null && compCbIndices.contains(i)) {
        final sharedCbs = <String>{...all.first.declaredCallbacks};
        for (final c in all.skip(1)) {
          sharedCbs.retainAll(c.declaredCallbacks);
        }
        final tapRoles = {for (final v in candLeafVals[i]!) if (v is Tap) v.role};
        final alreadyClaimed = tapRoles.length == 1 && claimedPairCbs.contains(tapRoles.single);
        if (tapRoles.length == 1 && _isCleanParamName(tapRoles.single, usedParams, ownerEmitter.tokens)) {
          chosen = tapRoles.single;
          claimedPairCbs.add(chosen);
        } else if (!alreadyClaimed) {
          final avail = sharedCbs.where((cb) => !claimedPairCbs.contains(cb)).toList()..sort();
          for (final cb in avail) {
            final norm = cb.startsWith('on') && cb.length > 2 ? cb : 'on${Emitter._cap(cb)}';
            if (_isCleanParamName(norm, usedParams, ownerEmitter.tokens)) {
              chosen = norm;
              claimedPairCbs
                ..add(cb)
                ..add(norm);
              break;
            }
          }
        }
      }
      if (chosen == null && uniqueProps.isNotEmpty) {
        uniqueProps.sort((a, b) {
          final lc = a.length.compareTo(b.length);
          return lc != 0 ? lc : a.compareTo(b);
        });
        final clean = Emitter._words(uniqueProps.first);
        if (clean != null && _isCleanParamName(clean, usedParams, ownerEmitter.tokens, isJsxExplicit: true)) {
          chosen = clean;
        }
      }
      if (chosen == null &&
          (roleSeries[leaf.role]!.length > 1 || !_isCleanParamName(leaf.role, usedParams, ownerEmitter.tokens))) {
        for (final cand in ownerEmitter._paramNames([leaf.toEmitterLeaf()], leaf.role)) {
          if (cand.length <= 28 && _isCleanParamName(cand, usedParams, ownerEmitter.tokens)) {
            chosen = cand;
            break;
          }
        }
      }
      var name = chosen ?? leaf.role;
      if (!_isCleanParamName(name, usedParams, ownerEmitter.tokens)) {
        final base = name.replaceFirst(RegExp(r'\d+$'), '');
        if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(base)) {
          for (var s = 1; s <= 52; s++) {
            final cand = '$base${Emitter._alphaSuffix(s)}';
            if (_isCleanParamName(cand, usedParams, ownerEmitter.tokens)) {
              name = cand;
              break;
            }
          }
        }
      }
      if (!_isCleanParamName(name, usedParams, ownerEmitter.tokens)) return false;
      var effLeafType = leaf.type;
      var needsBang = false;
      for (var j = 0; j < all.length; j++) {
        final val = candLeafVals[i]![j];
        final cDef = all[j].def;
        if (cDef != null && val is Param) {
          final pt = _defParamType(cDef, val.name);
          if (pt != null && pt.endsWith('?') && !effLeafType.endsWith('?')) {
            effLeafType = '$effLeafType?';
            needsBang = true;
          }
        } else if (val is Lit && val.code == 'null' && !effLeafType.endsWith('?')) {
          effLeafType = '$effLeafType?';
          needsBang = true;
        }
      }
      usedParams.add(name);
      seriesParam[ser] = name;
      subst[leaf.x] = needsBang ? Then(Param(name), '!') : Param(name);
      params.add((name, effLeafType));
      paramSpecs.add((name: name, type: effLeafType, role: leaf.role, leafIdx: i, isFlag: false));
    }

    if (params.length > _maxExtractedParams) return false;

    final bodyWithSels = selReplacements.isEmpty ? unitedBody : ownerEmitter._substCopy(unitedBody, selReplacements);
    final templateBody = _normalizePaletteCalls(bodyWithSels, subst, all);

    // EXPANSION ORACLE: verify bit-for-bit AST equivalence on EVERY candidate
    // across EVERY participating screen before committing.
    for (var j = 0; j < all.length; j++) {
      final cand = all[j];
      final isOn = j < onGroup.length;
      final argEnv = <String, String>{};
      for (final spec in paramSpecs) {
        if (spec.isFlag) {
          argEnv[spec.name] = 'L($isOn)';
        } else {
          final argNode = candLeafVals[spec.leafIdx!]![j];
          argEnv[spec.name] = _crossOracleKey(
            cand.emitter,
            argNode,
            svgMap: _svgByLocal[cand.emitter]!,
            inSharedContext: false,
          );
        }
      }
      final expanded = _crossOracleKey(
        ownerEmitter,
        templateBody,
        svgMap: ownerSvgMap,
        templateSubst: subst,
        envVal: argEnv,
        inSharedContext: true,
      );
      final actual = _crossOracleKey(
        cand.emitter,
        cand.body,
        svgMap: _svgByLocal[cand.emitter]!,
        templateSubst: cand.def?.subst,
        inSharedContext: false,
      );
      if (expanded != actual) {
        if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
          stderr.writeln('CROSS-SCREEN COMP ORACLE DECLINED $compName (${screens.length} screens)');
        }
        return false;
      }
    }

    final pubName = _claimCleanPublicName(compName);
    if (pubName == null) return false;
    for (final (pName, _) in params) {
      ownerEmitter.tokens.reserve(pName);
    }

    final silent = Set<X>.identity()..addAll([for (final (x, _) in templateComments) x]);
    final doc = repOn.doc != null && all.every((c) => c.doc == repOn.doc) ? repOn.doc : null;
    final sortedScreens = screens.toList()..sort();

    final comp = _PromotedCrossComp(
      pubName: pubName,
      ownerEmitter: ownerEmitter,
      params: params,
      body: templateBody,
      subst: subst,
      silent: silent,
      doc: doc,
      sourceScreens: sortedScreens,
    );
    _components.add(comp);
    _oracleDefs[pubName] = _Def(pubName, params, templateBody, subst, silent, doc: doc);
    _oracleSvgByLocal[pubName] = ownerSvgMap;

    for (var j = 0; j < all.length; j++) {
      final cand = all[j];
      final isOn = j < onGroup.length;
      cand.emitter._promotedPublicNames.add(pubName);
      final sources = cand.emitter._crossSources.putIfAbsent(
        pubName,
        () => _ComponentSources([for (final sp in paramSpecs) _parameter(sp.name, sp.type, sp.role)]),
      );
      sources.nodes.addAll(cand.sourceNodes);
      mutatedEmitters.add(cand.emitter);

      final callNamed = <String, X>{};
      for (final sp in paramSpecs) {
        if (sp.isFlag) {
          callNamed[sp.name] = Lit('$isOn');
        } else {
          final argX = candLeafVals[sp.leafIdx!]![j];
          cand.emitter._dynamicLeaf(argX, sp.role);
          if (sp.type.endsWith('?') && argX is Lit && argX.code == 'null') continue;
          if (sp.type == 'VoidCallback?' && argX is Tap && argX.role == sp.name) continue;
          callNamed[sp.name] = argX;
        }
      }

      if (cand.ref case final r?) {
        r.call = Call(pubName, named: callNamed);
        touchedRefs.add(r);
        _collectInnerRefs(r.body, touchedRefs.add);
      } else if (cand.def case final d?) {
        _rewriteNamedCompDefCallsToPublic(cand.emitter, d.name, pubName, paramSpecs, candLeafVals, j, isOn);
        cand.emitter._defs.remove(d);
        touchedDefs.add(d);
        _collectInnerRefs(d.body, touchedRefs.add);
      }
    }
    return true;
  }

  void _rewriteNamedCompDefCallsToPublic(
    Emitter e,
    String oldName,
    String pubName,
    List<({String name, String type, String role, int? leafIdx, bool isFlag})> paramSpecs,
    Map<int, List<X>> candLeafVals,
    int candIndex,
    bool isOn,
  ) {
    final memo = Map<X, X>.identity();
    X rw(X x) {
      if (memo[x] case final hit?) return hit;
      final X out;
      switch (x) {
        case Call c when c.name == oldName:
          final oldNamed = {for (final entry in c.named.entries) entry.key: rw(entry.value)};
          final nextNamed = <String, X>{};
          for (final sp in paramSpecs) {
            if (sp.isFlag) {
              nextNamed[sp.name] = Lit('$isOn');
            } else {
              final argX = candLeafVals[sp.leafIdx!]![candIndex];
              if (argX is Param) {
                if (oldNamed.containsKey(argX.name)) {
                  nextNamed[sp.name] = oldNamed[argX.name]!;
                }
              } else {
                if (sp.type.endsWith('?') && argX is Lit && argX.code == 'null') continue;
                if (sp.type == 'VoidCallback?' && argX is Tap && argX.role == sp.name) continue;
                nextNamed[sp.name] = argX;
              }
            }
          }
          out = Call(pubName, named: nextNamed)..why = c.why;
        case Ref r:
          if (r.call != null) {
            final nc = rw(r.call!);
            if (!identical(nc, r.call)) r.call = nc as Call;
          } else {
            final nb = rw(r.body);
            if (!identical(nb, r.body)) r.body = nb;
          }
          out = r;
        default:
          out = x.mapChildren(rw);
      }
      return memo[x] = out;
    }

    if (e._tree != null) e._tree = rw(e._tree!);
    for (final d in e._defs) {
      if (d.name != oldName) d.body = rw(d.body);
    }
    for (final ad in e._animWidgetDefs) {
      if (!ad.usesBuilder) ad.builderBody = rw(ad.builderBody);
    }
    for (final dd in e._dataDecls) {
      for (var i = 0; i < dd.items.length; i++) {
        dd.items[i] = rw(dd.items[i]);
      }
    }
    for (var i = 0; i < e._toneDecls.length; i++) {
      final (nm, rec) = e._toneDecls[i];
      final nr = rw(rec);
      if (!identical(nr, rec) && nr is RecordX) e._toneDecls[i] = (nm, nr);
    }
  }

  String _pickPublicHint(List<_CrossCandidate> group) {
    // Prefer a shared `_Def` name when available.
    final defHints = {
      for (final c in group)
        if (c.def != null) c.hintName,
    };
    if (defHints.length == 1) return defHints.single;
    final allHints = {for (final c in group) c.hintName};
    if (allHints.length == 1) return allHints.single;
    // Prefer the shortest meaningful non-generic hint.
    final sorted = allHints.toList()..sort((a, b) {
      final lenC = a.length.compareTo(b.length);
      return lenC != 0 ? lenC : a.compareTo(b);
    });
    for (final h in sorted) {
      if (h != 'Box' && h != 'Group' && h != 'Div' && h != 'Section' && h != 'Component') return h;
    }
    return sorted.first;
  }

  String? _claimCleanPublicName(String preferred) {
    bool taken(String n) => names.contains(n) || flutterSdkPublicNames.contains(n);
    final clean = preferred.replaceFirst(RegExp(r'^_+'), '').replaceFirst(RegExp(r'\d+$'), '');
    final base = clean.isNotEmpty && RegExp(r'^[A-Z]').hasMatch(clean) ? clean : 'SharedComponent';
    if (!taken(base)) return names.claim(base);
    final widgetAlt = '${base}Widget';
    if (!taken(widgetAlt)) return names.claim(widgetAlt);
    for (var s = 1; s <= 52; s++) {
      final cand = '$base${Emitter._alphaSuffix(s)}';
      if (!taken(cand)) return names.claim(cand);
    }
    return null;
  }

  /// Lowers any `paletteColorCall` in [root] whose arms are parameterized or
  /// whose CSS var key is not identically shared by every member of [group]
  /// into an explicit `darkScheme(light, dark)` conditional, preserving child
  /// `X` identities so [subst] keys stay intact.
  X _normalizePaletteCalls(X root, Map<X, X> subst, List<_CrossCandidate> group) {
    final firstKeys = group.first.paletteKeys;
    if (firstKeys.isEmpty) return root;
    var palIdx = 0;

    X walk(X x) {
      if (subst.containsKey(x)) return x;
      switch (x) {
        case Call c when c.name == paletteColorCall:
          final idx = palIdx++;
          final cssVar = c.pos.length >= 3 && c.pos[0] is Lit ? (c.pos[0] as Lit).code : null;
          final keyShared =
              cssVar != null &&
              idx < firstKeys.length &&
              group.every((m) => idx < m.paletteKeys.length && m.paletteKeys[idx] == cssVar) &&
              sharedVars != null &&
              sharedVars!.themedColors.containsKey(cssVar);
          final armsSubst = touches(c.pos[1], subst) || touches(c.pos[2], subst);
          if (!keyShared || armsSubst) {
            return Call(darkScheme, pos: [c.pos[1], c.pos[2]], ctorConst: false)..why = c.why;
          }
          return c;
        case Sel s:
          final nf = walk(s.flag);
          final no = walk(s.on);
          final nof = walk(s.off);
          return identical(nf, s.flag) && identical(no, s.on) && identical(nof, s.off)
              ? s
              : Sel(s.attr, nf, no, nof, renames: s.renames, otherOn: s.otherOn);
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
        case Named nm:
          final ni = walk(nm.inner);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Ref r:
          if (r.call != null) {
            final nc = walk(r.call!);
            if (identical(nc, r.call)) return r;
            return Ref(
              r.body,
              hint: r.hint,
              forced: r.forced,
              name: r.name,
              id: r.id,
              extractable: r.extractable,
              pinned: r.pinned,
              paintBoundary: r.paintBoundary,
            )..call = nc as Call;
          }
          final nb = walk(r.body);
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
        case Fn f:
          final nb = walk(f.body);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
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
        case Cond c:
          final ni = walk(c.item);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case ForX f:
          final nd = f.data == null ? null : walk(f.data!);
          final nb = walk(f.body);
          return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
        case Lit _ || Tok _ || Param _ || Tap _:
          return x;
      }
    }

    return walk(root);
  }

  static bool _allCallsHaveParams(Emitter e, _Def def) {
    final req = [
      for (final (p, t) in def.params)
        if (!t.endsWith('?')) p,
    ];
    if (req.isEmpty) return true;
    var ok = true;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (!ok || !seen.add(x)) return;
      switch (x) {
        case Ref r:
          walk(r.call ?? r.body);
        case Sel s:
          walk(s.flag);
          walk(s.on);
          walk(s.off);
        case Call c:
          if (c.name == def.name && req.any((p) => !c.named.containsKey(p))) {
            ok = false;
            return;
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
        default:
      }
    }

    if (e._tree != null) walk(e._tree!);
    for (final d in e._defs) {
      if (!identical(d, def)) walk(d.body);
    }
    for (final ad in e._animWidgetDefs) {
      if (!ad.usesBuilder) walk(ad.builderBody);
    }
    for (final dd in e._dataDecls) {
      for (final item in dd.items) {
        walk(item);
      }
    }
    for (final (_, rec) in e._toneDecls) {
      walk(rec);
    }
    return ok;
  }

  /// Rewrites every `Call(oldName, ...)` in [e] to `Call(pubName, ...)` mapping
  /// old parameter names to unified public parameter names and injecting any
  /// screen-invariant arguments.
  void _rewriteDefCallsToPublic(
    Emitter e,
    String oldName,
    String pubName,
    List<(String, String, int)> paramOrder,
    List<_CrossLeaf> leaves,
  ) {
    final memo = Map<X, X>.identity();

    X rw(X x) {
      if (memo[x] case final hit?) return hit;
      final X out;
      switch (x) {
        case Sel s:
          final nf = rw(s.flag);
          final no = rw(s.on);
          final nof = rw(s.off);
          out = identical(nf, s.flag) && identical(no, s.on) && identical(nof, s.off)
              ? s
              : Sel(s.attr, nf, no, nof, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          final pos = [for (final p in c.pos) rw(p)];
          final named = {for (final entry in c.named.entries) entry.key: rw(entry.value)};
          if (c.name == oldName) {
            final newNamed = <String, X>{};
            for (final (pName, pType, idx) in paramOrder) {
              final leaf = leaves[idx];
              if (leaf.existingParam case final oldParam?) {
                if (named.containsKey(oldParam)) {
                  newNamed[pName] = named[oldParam]!;
                }
              } else {
                if (pType.endsWith('?') && leaf.x is Lit && (leaf.x as Lit).code == 'null') continue;
                if (pType == 'VoidCallback?' && leaf.x is Tap && (leaf.x as Tap).role == pName) continue;
                newNamed[pName] = leaf.x;
              }
            }
            out = Call(pubName, named: newNamed)..why = c.why;
          } else {
            var diff = false;
            for (var i = 0; i < pos.length; i++) {
              if (!identical(pos[i], c.pos[i])) diff = true;
            }
            if (!diff) {
              for (final entry in c.named.entries) {
                if (!identical(named[entry.key], entry.value)) {
                  diff = true;
                  break;
                }
              }
            }
            out = diff ? c.rebuild(pos: pos, named: named) : c;
          }
        case Ref r:
          if (r.call != null) {
            final nc = rw(r.call!);
            if (!identical(nc, r.call)) r.call = nc as Call;
          } else {
            final nb = rw(r.body);
            if (!identical(nb, r.body)) r.body = nb;
          }
          out = r;
        case MapX m:
          var diff = false;
          final items = [
            for (final i in m.items)
              () {
                final ni = rw(i);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          out = diff ? MapX(m.keys, items) : m;
        case TypedListX tl:
          var diff = false;
          final items = [
            for (final i in tl.items)
              () {
                final ni = rw(i);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          out = diff ? TypedListX(tl.elementType, items) : tl;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = rw(i);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          out = diff ? ListX(items) : l;
        case RecordX r:
          var diff = false;
          final fields = [
            for (final (k, v) in r.fields)
              () {
                final nv = rw(v);
                if (!identical(nv, v)) diff = true;
                return (k, nv);
              }(),
          ];
          out = diff ? RecordX(fields) : r;
        case Named nm:
          final ni = rw(nm.inner);
          out = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = rw(f.body);
          out = identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = rw(t.target);
          out = identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = rw(v);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          out = diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = rw(c.item);
          out = identical(ni, c.item) ? c : c.withItem(ni);
        case ForX f:
          final nd = f.data == null ? null : rw(f.data!);
          final nb = rw(f.body);
          out = identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
        default:
          out = x;
      }
      return memo[x] = out;
    }

    if (e._tree != null) e._tree = rw(e._tree!);
    for (final d in e._defs) {
      if (d.name != oldName) d.body = rw(d.body);
    }
    for (final ad in e._animWidgetDefs) {
      if (!ad.usesBuilder) ad.builderBody = rw(ad.builderBody);
    }
    for (final dd in e._dataDecls) {
      for (var i = 0; i < dd.items.length; i++) {
        dd.items[i] = rw(dd.items[i]);
      }
    }
    for (var i = 0; i < e._toneDecls.length; i++) {
      final (nm, rec) = e._toneDecls[i];
      final nr = rw(rec);
      if (!identical(nr, rec) && nr is RecordX) e._toneDecls[i] = (nm, nr);
    }
  }

  static String _argbColorOracleKey(int argb) =>
      'C(Color|L(0x${argb.toRadixString(16).toUpperCase().padLeft(8, '0')})|)';

  /// Cross-screen Expansion Oracle digest: symbolically evaluates [root] under
  /// final parameter bindings (`templateSubst` + lexical `envVal` with shadowing
  /// by `ForX` and `Fn` binders), resolving `_svgN` to raw SVG markup, verifying
  /// shared `AppTokens` / `AppColors` palette reads against what `code.dart`
  /// actually emits, and inlining already-promoted public components.
  String _crossOracleKey(
    Emitter e,
    X root, {
    required Map<String, String> svgMap,
    Map<X, X>? templateSubst,
    Map<String, String>? envVal,
    required bool inSharedContext,
  }) {
    String eval(
      X x, {
      required Map<String, String> activeSvg,
      required bool sharedCtx,
      Map<X, X>? activeSubst,
      Map<String, String>? activeEnv,
      Map<X, String>? memo,
    }) {
      if (activeSubst != null && activeSubst.containsKey(x)) {
        final repl = activeSubst[x]!;
        final unwrapped = (repl is Then && repl.suffix == '!' && repl.target is Param) ? repl.target : repl;
        final res = eval(
          unwrapped,
          activeSvg: activeSvg,
          sharedCtx: sharedCtx,
          activeSubst: null,
          activeEnv: activeEnv,
          memo: Map<X, String>.identity(),
        );
        if (x is Tap && res == 'L(null)') return 'Tap(${x.args})';
        return res;
      }
      final activeMemo = memo ?? Map<X, String>.identity();
      if (activeMemo[x] case final hit?) return hit;

      String rec(X n) => eval(
        n,
        activeSvg: activeSvg,
        sharedCtx: sharedCtx,
        activeSubst: activeSubst,
        activeEnv: activeEnv,
        memo: activeMemo,
      );

      final String out;
      switch (x) {
        case Param p:
          final rootName = p.name.split('.').first;
          if (activeEnv != null && activeEnv.containsKey(p.name)) {
            out = activeEnv[p.name]!;
          } else if (activeEnv != null && activeEnv[rootName] == 'LOCAL($rootName)') {
            out = 'LOCAL(${p.name})';
          } else {
            out = 'P(${p.name})';
          }
        case Lit l:
          final raw = activeSvg[l.code];
          out = raw != null ? _RepeatLoops._compactDigest('SVG($raw)') : 'L(${l.code})';
        case Tok t:
          if (sharedCtx &&
              t.cssVar != null &&
              sharedVars != null &&
              (activeSubst == null || !touches(t.value, activeSubst))) {
            if (sharedVars!.constColors[t.cssVar!] case final shC?) {
              out = _argbColorOracleKey(shC.argb);
              break;
            }
          }
          out = rec(t.value);
        case Tap t:
          out = 'Tap(${t.args})';
        case Named nm:
          out = rec(nm.inner);
        case Ref r:
          out = r.call != null ? rec(r.call!) : rec(r.body);
        case Sel s:
          final fk = rec(s.flag);
          if (fk == 'L(true)') {
            out = rec(s.on);
          } else if (fk == 'L(false)') {
            out = rec(s.off);
          } else {
            out = _RepeatLoops._compactDigest('Sel($fk?${rec(s.on)}:${rec(s.off)})');
          }
        case Call c when c.name == paletteColorCall:
          final cssVar = c.pos.length >= 3 && c.pos[0] is Lit ? (c.pos[0] as Lit).code : null;
          final usesSub = activeSubst != null && (touches(c.pos[1], activeSubst) || touches(c.pos[2], activeSubst));
          if (cssVar != null && sharedCtx && !usesSub && sharedVars != null && sharedVars!.themedColors.containsKey(cssVar)) {
            final sh = sharedVars!.themedColors[cssVar]!;
            out = _RepeatLoops._compactDigest(
              'C($darkScheme|${_argbColorOracleKey(sh.light)},${_argbColorOracleKey(sh.dark)}|)',
            );
          } else {
            out = _RepeatLoops._compactDigest('C($darkScheme|${rec(c.pos[1])},${rec(c.pos[2])}|)');
          }
        case Call c:
          if (_oracleDefs[c.name] case final pubDef?) {
            final calleeEnv = <String, String>{};
            for (final (pName, pType) in pubDef.params) {
              final arg = c.named[pName];
              calleeEnv[pName] = arg == null ? (pType.endsWith('?') ? 'L(null)' : 'MISSING($pName)') : rec(arg);
            }
            out = eval(
              pubDef.body,
              activeSvg: _oracleSvgByLocal[c.name] ?? activeSvg,
              sharedCtx: true,
              activeSubst: pubDef.subst.isEmpty ? null : pubDef.subst,
              activeEnv: calleeEnv.isEmpty ? null : calleeEnv,
              memo: Map<X, String>.identity(),
            );
          } else {
            final pos = c.pos.map(rec).join(',');
            final defaults = argDefaults[c.name];
            final evalNamed = <String, String>{};
            for (final e in c.named.entries) {
              final v = rec(e.value);
              if (defaults?[e.key] case final def? when v == 'L($def)') continue;
              if (e.key == 'child' && v == 'L(null)' && _WidgetExtract._nullableChildWidgets.contains(c.name)) continue;
              evalNamed[e.key] = v;
            }
            String? unwrappedNeutral;
            if (Emitter._neutralWrappers[c.name] case (final prop, final def)?
                when c.pos.isEmpty && evalNamed.length == 2 && evalNamed.containsKey('child')) {
              final pv = evalNamed[prop];
              final isNeutral = def.endsWith('()')
                  ? pv == 'C(${def.substring(0, def.length - 2)}||)'
                  : (pv == 'L($def)' ||
                        (def == 'Color(0x00000000)' && pv == 'C(Color|L(0x00000000)|)') ||
                        (def == 'ColorFilter.mode(Color(0x00000000), BlendMode.dst)' &&
                            pv == 'C(ColorFilter.mode|C(Color|L(0x00000000)|),L(BlendMode.dst)|)'));
              if (isNeutral) unwrappedNeutral = evalNamed['child'];
            }
            if (unwrappedNeutral != null) {
              out = unwrappedNeutral;
            } else {
              final keys = evalNamed.keys.toList()..sort();
              final named = [for (final k in keys) '$k:${evalNamed[k]}'].join(',');
              out = _RepeatLoops._compactDigest('C(${c.name}|$pos|$named)');
            }
          }
        case MapX m:
          out = _RepeatLoops._compactDigest(
            'M(${[for (var i = 0; i < m.items.length; i++) '${m.keys[i]}:${rec(m.items[i])}'].join(',')})',
          );
        case ListX l:
          final expandedItems = <String>[];
          for (final item in l.items) {
            if (item is Cond && activeEnv != null) {
              final t = item.test;
              if (t.endsWith(' != null')) {
                final pName = t.substring(0, t.length - 8);
                if (activeEnv.containsKey(pName)) {
                  if (activeEnv[pName] == 'L(null)') continue;
                  expandedItems.add(rec(item.item));
                  continue;
                }
              } else if (t.startsWith('!') && activeEnv.containsKey(t.substring(1))) {
                final v = activeEnv[t.substring(1)];
                if (v == 'L(true)') continue;
                if (v == 'L(false)') {
                  expandedItems.add(rec(item.item));
                  continue;
                }
              } else if (activeEnv.containsKey(t)) {
                final v = activeEnv[t];
                if (v == 'L(false)') continue;
                if (v == 'L(true)') {
                  expandedItems.add(rec(item.item));
                  continue;
                }
              }
            }
            expandedItems.add(rec(item));
          }
          out = _RepeatLoops._compactDigest('A(${expandedItems.join(',')})');
        case RecordX r:
          out = _RepeatLoops._compactDigest('Rec(${r.fields.map((f) => '${f.$1}:${rec(f.$2)}').join(',')})');
        case Fn f:
          final fnParams = _extractFnParamNames(f.params);
          Map<String, String>? innerEnv = activeEnv;
          if (fnParams.isNotEmpty) {
            innerEnv = {
              if (activeEnv != null)
                for (final entry in activeEnv.entries)
                  if (!fnParams.any((b) => entry.key == b || entry.key.startsWith('$b.'))) entry.key: entry.value,
              for (final b in fnParams) b: 'LOCAL($b)',
            };
          }
          final bodyK = eval(
            f.body,
            activeSvg: activeSvg,
            sharedCtx: sharedCtx,
            activeSubst: activeSubst,
            activeEnv: innerEnv,
            memo: identical(innerEnv, activeEnv) ? activeMemo : Map<X, String>.identity(),
          );
          out = _RepeatLoops._compactDigest('Fn(${f.params}:$bodyK)');
        case Then t:
          out = _RepeatLoops._compactDigest('Th(${rec(t.target)}${t.suffix})');
        case Pick p:
          out = _RepeatLoops._compactDigest('Pk(${p.runs.map((r) => '${r.$1}:${rec(r.$2)}').join(',')})');
        case Cond c:
          out = _RepeatLoops._compactDigest('Cd(${c.test}:${rec(c.item)})');
        case ForX f:
          final dataK = f.data == null ? '' : rec(f.data!);
          Map<String, String>? innerEnv = activeEnv;
          if (f.binder.isNotEmpty && f.binder != '_') {
            innerEnv = {
              if (activeEnv != null)
                for (final entry in activeEnv.entries)
                  if (entry.key != f.binder && !entry.key.startsWith('${f.binder}.')) entry.key: entry.value,
              f.binder: 'LOCAL(${f.binder})',
            };
          }
          final bodyK = eval(
            f.body,
            activeSvg: activeSvg,
            sharedCtx: sharedCtx,
            activeSubst: activeSubst,
            activeEnv: innerEnv,
            memo: identical(innerEnv, activeEnv) ? activeMemo : Map<X, String>.identity(),
          );
          out = _RepeatLoops._compactDigest('Fr(${f.count ?? f.binder}:$dataK:$bodyK)');
      }
      return activeMemo[x] = out;
    }

    return eval(
      root,
      activeSvg: svgMap,
      sharedCtx: inSharedContext,
      activeSubst: templateSubst,
      activeEnv: envVal,
      memo: Map<X, String>.identity(),
    );
  }
}
