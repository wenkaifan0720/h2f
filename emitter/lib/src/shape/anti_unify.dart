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
  'OutlineRing',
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
          for (final (pName, _) in comp.params) 'required this.$pName',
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
          return diff
              ? (Call(c.name, pos: pos, named: named, ctorConst: c.ctorConst, hostCall: c.hostCall)..why = c.why)
              : c;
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
      if (tasks.isEmpty) break;
      tasks.sort((a, b) {
        final c = a.$1.compareTo(b.$1);
        return c != 0 ? c : a.$2.compareTo(b.$2);
      });

      final touchedRefs = Set<Ref>.identity();
      final touchedDefs = Set<_Def>.identity();
      final mutatedEmitters = <Emitter>{};
      var promotedInRound = 0;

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
        if (e._tree != null) e._resetConstCaches(e._tree!);
        for (final d in e._defs) {
          e._resetConstCaches(d.body);
        }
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
      if (d.subst.values.any((v) => v is! Param || v.name.contains('.'))) continue;
      if (!e.options.factorInteractiveComponents && d.sources.any((n) => n.controlTags.isNotEmpty)) continue;
      if (_hasParentDataRoot(d.body)) continue;
      final uiCount = _uiWidgetCount(d.body);
      if (uiCount < 3) continue;
      if (e._expanded(d.body, expanded) > 12000) continue;
      if (!_isCrossScreenSafe(e, d.body, enclosingDef: d, svgMap: svgMap, forbiddenOuterBinders: const {})) continue;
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
        ),
      );
    }

    // 2. Reachable unextracted substantial `Ref`s (`call == null`, `_uiWidgetCount >= 4`).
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
          if (e._refNode[r]?.hasSlots == true) return;
          if (!e.options.factorInteractiveComponents && (e._refNode[r]?.controlTags.isNotEmpty ?? false)) return;
          if (_hasParentDataRoot(r.body)) return;
          if (enclosingDef != null && (enclosingDef.isStateful || enclosingDef.owners.isNotEmpty)) return;
          if (enclosingDef != null && touches(r.body, enclosingDef.subst)) return;
          final uiCount = _uiWidgetCount(r.body);
          if (uiCount < 4) return;
          if (e._expanded(r.body, expanded) > 12000) return;
          if (!_isCrossScreenSafe(
            e,
            r.body,
            enclosingDef: null,
            svgMap: svgMap,
            forbiddenOuterBinders: outerBinders,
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
          );
          if (!ok) return;
          final explicitComp = e._refNode[r]?.component?.name;
          final rawHint = (explicitComp != null && RegExp(r'^[A-Z][A-Za-z0-9_]*$').hasMatch(explicitComp))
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

  /// Strictly verifies that [root] has ZERO screen-local state, private
  /// helpers, private `_Def` calls, private data tables, base64 images, `Tap`
  /// callbacks, free outer loop/lambda variables, or conflicting CSS custom properties.
  bool _isCrossScreenSafe(
    Emitter e,
    X root, {
    required _Def? enclosingDef,
    required Map<String, String> svgMap,
    required Set<String> forbiddenOuterBinders,
  }) {
    final activeBinders = <String>{};
    final allowedSubst = enclosingDef?.subst;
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
        return repl is Param;
      }
      switch (x) {
        case Tap _:
          return false;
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
          return checkCode(c.test) && walk(c.item);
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
      return null;
    }

    void addLeaf(X node, String key, String type, String role, {String? label, String? overrideParam}) {
      final ex = overrideParam ?? existingParamOf(node);
      sig.write('¤');
      leaves.add(
        _CrossLeaf(
          node,
          ex != null ? 'PARAM:$ex' : key,
          type,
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
      final exParam = existingParamOf(x);
      switch (x) {
        case Lit l:
          final c = l.code;
          if (Emitter._colorLit.hasMatch(c)) {
            addLeaf(l, c, 'Color', expectedCalleeRole ?? 'color', overrideParam: exParam);
          } else if (svgMap[c] case final rawSvg?) {
            if (curCtx == 'SvgPicture.string' || expectedCalleeType == 'String') {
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
          } else if (expectedCalleeType == 'String' && c.startsWith("'")) {
            addLeaf(l, c, 'String', expectedCalleeRole ?? 'text', overrideParam: exParam);
          } else if (expectedCalleeType == 'double' && double.tryParse(c) != null) {
            addLeaf(l, c, 'double', expectedCalleeRole ?? 'value', overrideParam: exParam);
          } else if (expectedCalleeType == 'bool' && (c == 'true' || c == 'false')) {
            addLeaf(l, c, 'bool', expectedCalleeRole ?? 'flag', overrideParam: exParam);
          } else if (expectedCalleeType == 'EdgeInsets' && c == 'EdgeInsets.zero') {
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
              (Emitter._insetLeafCtx.contains(curCtx) || expectedCalleeType == 'EdgeInsets') &&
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
        case Call c when c.name == 'Size' && (curCtx == 'SnappedPicture.natural' || expectedCalleeType == 'Size') && c.k:
          addLeaf(c, e._exprKey(c), 'Size', expectedCalleeRole ?? 'naturalSize', overrideParam: exParam);
        case Call c when Emitter._insetSides(c) != null:
          if (c.k && (Emitter._insetLeafCtx.contains(curCtx) || expectedCalleeType == 'EdgeInsets')) {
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
        case Tap _:
          ok = false;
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
    final differ = <int>[
      for (var i = 0; i < leafCount; i++)
        if (group.any((c) => c.leaves[i].existingParam != null) ||
            group.any((c) => c.leaves[i].key != first.leaves[i].key))
          i,
    ];

    String seriesOf(int i, List<_CrossCandidate> g) =>
        '${g.first.leaves[i].type}::'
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
    if (first.uiWidgets < 4 && !(first.uiWidgets >= 3 && totalCallSites >= 3)) return false;
    if ((totalCallSites - 1) * first.uiWidgets < 4) return false;

    // Verify every differing leaf is reachable on `first.body`.
    for (final i in differ) {
      if (!touches(first.body, {first.leaves[i].x: const Param('_')})) return false;
    }

    // Verify every `_Def` call site supplies all of its declared params.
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
    final roleSeries = <String, Set<String>>{};
    for (final i in differ) {
      roleSeries.putIfAbsent(first.leaves[i].role, () => {}).add(seriesOf(i, group));
    }
    final paramOrder = <(String, String, int)>[]; // (paramName, type, representativeLeafIdx)

    for (final i in differ) {
      final ser = seriesOf(i, group);
      if (bySeries[ser] case final existing?) {
        paramNamesByIdx[i] = existing;
        continue;
      }
      final role = first.leaves[i].role;
      String? chosen;
      // Prefer a clean existing `_Def` parameter name when all `_Def` members agree.
      final exNames = {
        for (final c in group)
          if (c.leaves[i].existingParam case final ep?) ep,
      };
      if (exNames.length == 1) {
        final ep = exNames.single;
        if (_isCleanParamName(ep, usedParams, first.emitter.tokens)) {
          chosen = ep;
        }
      }
      if (chosen == null && (roleSeries[role]!.length > 1 || !_isCleanParamName(role, usedParams, first.emitter.tokens))) {
        final leafUses = [for (final c in group) c.leaves[i].toEmitterLeaf()];
        for (final cand in first.emitter._paramNames(leafUses, role)) {
          if (cand.length <= 28 && _isCleanParamName(cand, usedParams, first.emitter.tokens)) {
            chosen = cand;
            break;
          }
        }
      }
      var name = chosen ?? role;
      if (!_isCleanParamName(name, usedParams, first.emitter.tokens)) {
        final base = name.replaceFirst(RegExp(r'\d+$'), '');
        if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(base)) {
          for (var s = 1; s <= 52; s++) {
            final cand = '$base${Emitter._alphaSuffix(s)}';
            if (_isCleanParamName(cand, usedParams, first.emitter.tokens)) {
              name = cand;
              break;
            }
          }
        }
      }
      if (!_isCleanParamName(name, usedParams, first.emitter.tokens)) return false;
      usedParams.add(name);
      paramNamesByIdx[i] = name;
      bySeries[ser] = name;
      paramOrder.add((name, first.leaves[i].type, i));
    }

    if (paramOrder.length > _maxExtractedParams) return false;

    // Build proposed substitution on `first.body` and normalize any
    // `paletteColorCall` whose arms vary or whose CSS var key is not identical
    // across every screen in `group` into an explicit `darkScheme` conditional.
    final subst = Map<X, X>.identity();
    for (final i in differ) {
      subst[first.leaves[i].x] = Param(paramNamesByIdx[i]!);
    }
    final templateBody = _normalizePaletteCalls(first.body, subst, group);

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
        r.call = Call(pubName, named: {for (final (pName, _, idx) in paramOrder) pName: c.leaves[idx].x});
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

  static bool _isCleanParamName(String name, Set<String> used, Tokens tokens) =>
      name.isNotEmpty &&
      RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(name) &&
      !RegExp(r'\d+$').hasMatch(name) &&
      !used.contains(name) &&
      !Emitter._reservedParams.contains(name) &&
      !tokens.isTaken(name);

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
          return diff
              ? (Call(c.name, pos: pos, named: named, ctorConst: c.ctorConst, hostCall: c.hostCall)..why = c.why)
              : c;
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
    final req = [for (final (p, _) in def.params) p];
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
            for (final (pName, _, idx) in paramOrder) {
              final leaf = leaves[idx];
              if (leaf.existingParam case final oldParam?) {
                newNamed[pName] = named[oldParam]!;
              } else {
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
            out = diff
                ? (Call(c.name, pos: pos, named: named, ctorConst: c.ctorConst, hostCall: c.hostCall)..why = c.why)
                : c;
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
        return eval(
          repl,
          activeSvg: activeSvg,
          sharedCtx: sharedCtx,
          activeSubst: null,
          activeEnv: activeEnv,
          memo: Map<X, String>.identity(),
        );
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
            for (final (pName, _) in pubDef.params) {
              final arg = c.named[pName];
              calleeEnv[pName] = arg == null ? 'MISSING($pName)' : rec(arg);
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
            final keys = c.named.keys.toList()..sort();
            final named = [for (final k in keys) '$k:${rec(c.named[k]!)}'].join(',');
            out = _RepeatLoops._compactDigest('C(${c.name}|$pos|$named)');
          }
        case MapX m:
          out = _RepeatLoops._compactDigest(
            'M(${[for (var i = 0; i < m.items.length; i++) '${m.keys[i]}:${rec(m.items[i])}'].join(',')})',
          );
        case ListX l:
          out = _RepeatLoops._compactDigest('A(${l.items.map(rec).join(',')})');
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
