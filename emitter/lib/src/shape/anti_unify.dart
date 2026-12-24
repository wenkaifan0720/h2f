part of '../emitter.dart';

/// Maximum number of constructor parameters permitted on anonymous/unauthored
/// extracted repeated components (intra-screen or cross-screen).
const int _maxExtractedParams = 5;

/// Maximum number of named constructor parameters permitted on explicit authored
/// JSX components (`component.name != null`) so real domain components with
/// 6–10 props + slots + callbacks preserve clean named APIs across screens.
const int _maxJsxCompParams = 10;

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
    this.bodySubst,
    this.liftedSlots = const {},
    this.expandedPrivateDefs = false,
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
  final Map<X, X>? bodySubst;
  final Map<X, ({String slot, bool nullable, bool isList})> liftedSlots;
  final bool expandedPrivateDefs;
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
    this.isAuthoredJsx = false,
  });

  final String pubName;
  final Emitter ownerEmitter;
  final List<(String, String)> params;
  final X body;
  final Map<X, X> subst;
  final Set<X> silent;
  final String? doc;
  final List<String> sourceScreens;
  final bool isAuthoredJsx;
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
      },
      _hasDivergentTextBases = _computeHasDivergentTextBases(emitters),
      _unionTextBaseKeys = _computeUnionTextBaseKeys(emitters);

  final List<Emitter> emitters;
  final DartNames names;
  final ScreenVars? sharedVars;
  final Map<Emitter, Map<String, String>> _svgByLocal;
  final bool _hasDivergentTextBases;
  final Set<String> _unionTextBaseKeys;

  static bool _computeHasDivergentTextBases(List<Emitter> emitters) {
    final keys = <String>{};
    for (final e in emitters) {
      final b = e._textBase?.render(true) ?? '';
      final d = e._textBaseDark?.render(true) ?? '';
      keys.add('$b|$d');
    }
    return keys.length > 1;
  }

  static Set<String> _computeUnionTextBaseKeys(List<Emitter> emitters) => {
    for (final e in emitters) ...?e._textBase?.named.keys,
  };

  /// Reifies partial `TextStyle`s inside [root] against screen [e]'s root
  /// `DefaultTextStyle` (`e._textBase` / `e._textBaseDark`) and the union of
  /// keys set across all screens' `DefaultTextStyle`s (`_unionTextBaseKeys`).
  ///
  /// When screens in a multi-screen app pick different root `DefaultTextStyle`s
  /// (e.g. `DM Sans 14 w600` on Screen A vs `Geist Mono 11` on Screen B), an
  /// identical authored component omits different inherited `TextStyle` fields
  /// on each screen. Reifying against each screen's base makes all screens'
  /// `TextStyle`s structurally identical AND ensures the promoted public
  /// component renders pixel-identically under every caller screen's
  /// `DefaultTextStyle`.
  X _reifyTextStyles(Emitter e, X root, Map<X, X>? subst, Set<X> skipRoots) {
    if (!_hasDivergentTextBases) return root;
    final screenBase = e._textBase;
    final screenBaseDark = e._textBaseDark;

    // Remove unused local helpers `reifyCall` / `reifyStyleArg` above by calling
    // directly into `walk`'s `reifyWith`.
    const topTextStyleWidgets = {'Text', 'Text.rich', 'InlineText', 'LineBox', 'HtmlTextInput', 'HtmlSelectValue'};
    X walk(X x, {required bool inTextSpan, required Call? activeBase, required Call? activeBaseDark}) {
      if (skipRoots.contains(x) || (subst != null && subst.containsKey(x))) return x;

      Call reifyWith(Call ts) {
        if (ts.name != 'TextStyle') return ts;
        if (ts.named['inherit'] case final Lit l when l.code == 'false') return ts;
        final nextNamed = Map<String, X>.of(ts.named);
        final hasOwnFamily = ts.named.containsKey('fontFamily') || ts.named.containsKey('fontFamilyFallback');
        var changed = false;
        final allKeys = {..._unionTextBaseKeys, ...?activeBase?.named.keys};
        for (final k in allKeys) {
          if (nextNamed.containsKey(k)) continue;
          if (k == 'package') {
            if (!hasOwnFamily && activeBase?.named['package'] != null) {
              nextNamed['package'] = activeBase!.named['package']!;
              changed = true;
            }
            continue;
          }
          if (k == 'fontVariations' && hasOwnFamily) continue;
          if (k == 'fontFamilyFallback' && hasOwnFamily) continue;
          final baseVal = activeBase?.named[k];
          if (baseVal != null) {
            if (k == 'color' && activeBaseDark?.named['color'] != null) {
              final darkCol = activeBaseDark!.named['color']!;
              nextNamed['color'] = Call(darkScheme, pos: [baseVal, darkCol], ctorConst: false);
            } else {
              nextNamed[k] = baseVal;
            }
            changed = true;
          } else {
            final X? resetVal = switch (k) {
              'letterSpacing' => const Lit('0'),
              'fontWeight' => const Lit('FontWeight.w400'),
              'fontStyle' => const Lit('FontStyle.normal'),
              'leadingDistribution' => const Lit('TextLeadingDistribution.even'),
              'decoration' => const Lit('TextDecoration.none'),
              'fontFeatures' => ListX(const []),
              'fontVariations' => ListX(const []),
              'shadows' => ListX(const []),
              _ => null,
            };
            if (resetVal != null) {
              nextNamed[k] = resetVal;
              changed = true;
            }
          }
        }
        return changed ? Call('TextStyle', named: nextNamed) : ts;
      }

      X reifyStyleArgLocal(X arg) {
        if (subst != null && subst.containsKey(arg)) return arg;
        switch (arg) {
          case Tok t when t.kind == 't' && t.value is Call && (t.value as Call).name == 'TextStyle':
            final rc = reifyWith(t.value as Call);
            return identical(rc, t.value)
                ? t
                : Tok(t.tokens, t.kind, rc, use: t.use, cssVar: t.cssVar, screenVars: t.screenVars);
          case Call c when c.name == 'TextStyle':
            return reifyWith(c);
          case Call c when c.name == darkScheme && c.pos.length == 2:
            final a = reifyStyleArgLocal(c.pos[0]);
            final b = reifyStyleArgLocal(c.pos[1]);
            return identical(a, c.pos[0]) && identical(b, c.pos[1]) ? c : c.rebuild(pos: [a, b]);
          case Pick p:
            var diff = false;
            final runs = [
              for (final (bp, v) in p.runs)
                () {
                  final nv = reifyStyleArgLocal(v);
                  if (!identical(nv, v)) diff = true;
                  return (bp, nv);
                }(),
            ];
            return diff ? Pick(runs, p.tokens) : p;
          case Sel s:
            final no = reifyStyleArgLocal(s.on);
            final nof = reifyStyleArgLocal(s.off);
            return identical(no, s.on) && identical(nof, s.off)
                ? s
                : Sel(s.attr, s.flag, no, nof, renames: s.renames, otherOn: s.otherOn);
          default:
            return arg;
        }
      }

      bool containsSkipOrCustomCall(X sub) {
        var hit = false;
        final seen = Set<X>.identity();
        void scan(X n) {
          if (hit || !seen.add(n)) return;
          if (skipRoots.contains(n)) {
            hit = true;
            return;
          }
          if (n is Ref) {
            scan(n.call ?? n.body);
            return;
          }
          if (n is Call && n is! Sel) {
            if (n.name.startsWith('_') || _oracleDefs.containsKey(n.name) || n.name == 'DefaultTextStyle' || n.name == 'DefaultTextStyle.merge') {
              hit = true;
              return;
            }
          }
          if (n is Sel) {
            scan(n.on);
            scan(n.off);
            return;
          }
          for (final k in Emitter._kids(n)) {
            scan(k);
          }
        }

        scan(sub);
        return hit;
      }

      switch (x) {
        case Call c when c.name == 'DefaultTextStyle.merge':
          // When a static `DefaultTextStyle.merge` cascade wraps only plain
          // widgets (no lifted slots or nested component calls), fold its style
          // into `activeBase` and reify all descendant `Text`s directly so
          // screens with differing cascade plans still unify structurally!
          final rawSt = c.named['style'];
          final child = c.named['child'];
          final stCall = rawSt is Tok && rawSt.value is Call && (rawSt.value as Call).name == 'TextStyle'
              ? rawSt.value as Call
              : (rawSt is Call && rawSt.name == 'TextStyle' ? rawSt : null);
          if (stCall != null &&
              child != null &&
              c.pos.isEmpty &&
              c.named.keys.every((k) => k == 'style' || k == 'child') &&
              (subst == null || (!subst.containsKey(rawSt) && !touches(stCall, subst))) &&
              !containsSkipOrCustomCall(child)) {
            final mergedBaseNamed = <String, X>{...?activeBase?.named};
            final stHasFam = stCall.named.containsKey('fontFamily') || stCall.named.containsKey('fontFamilyFallback');
            if (stHasFam && !stCall.named.containsKey('package')) {
              mergedBaseNamed.remove('package');
              mergedBaseNamed.remove('fontVariations');
            }
            mergedBaseNamed.addAll(stCall.named);
            final nextBase = Call('TextStyle', named: mergedBaseNamed);
            final nextDark = stCall.named.containsKey('color') ? null : activeBaseDark;
            return walk(child, inTextSpan: inTextSpan, activeBase: nextBase, activeBaseDark: nextDark);
          }
          return c;
        case Call c when c.name == 'DefaultTextStyle':
          return c;
        case Sel s:
          final no = walk(s.on, inTextSpan: inTextSpan, activeBase: activeBase, activeBaseDark: activeBaseDark);
          final nof = walk(s.off, inTextSpan: inTextSpan, activeBase: activeBase, activeBaseDark: activeBaseDark);
          return identical(no, s.on) && identical(nof, s.off)
              ? s
              : Sel(s.attr, s.flag, no, nof, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final nextPos = [
            for (final p in c.pos)
              () {
                final np = walk(p, inTextSpan: c.name == 'TextSpan' ? true : inTextSpan, activeBase: activeBase, activeBaseDark: activeBaseDark);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final nextNamed = <String, X>{};
          final isTopText = !inTextSpan && (topTextStyleWidgets.contains(c.name) || c.name == 'TextSpan');
          for (final en in c.named.entries) {
            X nv;
            if (isTopText && en.key == 'style') {
              nv = reifyStyleArgLocal(en.value);
            } else {
              nv = walk(en.value, inTextSpan: c.name == 'TextSpan' ? true : inTextSpan, activeBase: activeBase, activeBaseDark: activeBaseDark);
            }
            if (!identical(nv, en.value)) diff = true;
            nextNamed[en.key] = nv;
          }
          if (!inTextSpan &&
              c.name == 'Text' &&
              !nextNamed.containsKey('style') &&
              activeBase != null &&
              c.pos.isNotEmpty) {
            final fullBase = reifyWith(activeBase);
            nextNamed['style'] = Tok(e.tokens, 't', fullBase);
            diff = true;
          }
          return diff ? c.rebuild(pos: nextPos, named: nextNamed) : c;
        case Ref r:
          if (r.call != null) return r;
          final nb = walk(r.body, inTextSpan: inTextSpan, activeBase: activeBase, activeBaseDark: activeBaseDark);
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
          return x.mapChildren((k) => walk(k, inTextSpan: inTextSpan, activeBase: activeBase, activeBaseDark: activeBaseDark));
      }
    }

    return walk(root, inTextSpan: false, activeBase: screenBase, activeBaseDark: screenBaseDark);
  }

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

  /// Flutter SDK constructor named arguments whose default value is `null`,
  /// used by multi-shape anti-unification and `_crossOracleKey` to align
  /// optional arguments cleanly without duplicating widget subtrees.
  static const Map<String, Set<String>> _nullableNamedDefaults = {
    'Container': {'alignment', 'padding', 'color', 'decoration', 'foregroundDecoration', 'width', 'height', 'constraints', 'margin', 'transform', 'transformAlignment', 'child'},
    'BoxDecoration': {'color', 'image', 'border', 'borderRadius', 'boxShadow', 'gradient', 'backgroundBlendMode'},
    'SizedBox': {'width', 'height', 'child'},
    'Text': {'style', 'strutStyle', 'textAlign', 'textDirection', 'locale', 'softWrap', 'overflow', 'textScaler', 'maxLines', 'semanticsLabel', 'textWidthBasis', 'textHeightBehavior', 'selectionColor'},
    'ConstrainedBox': {'child'},
    'LineBox': {'lineHeight', 'ascent', 'height'},
  };

  /// Additional numeric contexts that may vary cleanly across variants of an
  /// explicit authored JSX component (e.g. `SurfaceCard` padding -> `minWidth`).
  static const Map<String, String> _extraCrossNumericRoleMap = {
    'BoxConstraints.minWidth': 'minWidth',
    'BoxConstraints.minHeight': 'minHeight',
    'BoxConstraints.maxWidth': 'maxWidth',
    'BoxConstraints.maxHeight': 'maxHeight',
    'Column.spacing': 'spacing',
    'Row.spacing': 'spacing',
    'Flex.spacing': 'spacing',
    'FlexLine.spacing': 'spacing',
    'Wrap.spacing': 'spacing',
    'Wrap.runSpacing': 'runSpacing',
    'LineBox.lineHeight': 'lineHeight',
    'LineBox.ascent': 'ascent',
    'LineBox.height': 'height',
  };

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
        sharedComponents.addPublicComponent(comp.pubName, decl, isAuthoredJsx: comp.isAuthoredJsx);
      }
    } finally {
      X.subst = prevSubst;
      X.silent = prevSilent;
      X.owners = prevOwners;
      ScreenVars.active = prevActive;
      ScreenVars.inStylesFile = prevInStyles;
    }
  }

  /// Rewrites `Param` entries in [subst] directly into [body] because
  /// `Param.render` ignores `X.subst`. Preserves object identity for all
  /// non-`Param` keys in [subst].
  static X _rewriteParamSubstInBody(X body, Map<X, X> subst) {
    final paramSubst = Map<X, X>.identity();
    for (final entry in subst.entries) {
      if (entry.key is Param) paramSubst[entry.key] = entry.value;
    }
    if (paramSubst.isEmpty) return body;
    for (final k in paramSubst.keys) {
      subst.remove(k);
    }
    X rw(X x) {
      if (paramSubst[x] case final rep?) return rep;
      if (subst.containsKey(x)) return x;
      if (x is Ref) {
        if (x.call != null) {
          final nc = rw(x.call!) as Call;
          if (identical(nc, x.call)) return x;
          return Ref(
            x.body,
            hint: x.hint,
            forced: x.forced,
            name: x.name,
            id: x.id,
            extractable: x.extractable,
            pinned: x.pinned,
            paintBoundary: x.paintBoundary,
          )..call = nc;
        }
        final nb = rw(x.body);
        if (identical(nb, x.body)) return x;
        return Ref(
          nb,
          hint: x.hint,
          forced: x.forced,
          name: x.name,
          id: x.id,
          extractable: x.extractable,
          pinned: x.pinned,
          paintBoundary: x.paintBoundary,
        );
      }
      return x.mapChildren(rw);
    }

    return rw(body);
  }

  /// Defense-in-depth I2 check: returns true if [body] (under [subst]) reads
  /// any `Param` whose root identifier is neither declared in [params] nor
  /// bound by an enclosing `ForX`/`Fn` in [body].
  static bool _hasUndeclaredFreeParams(X body, Map<X, X> subst, List<(String, String)> params) {
    final declared = <String>{for (final (p, _) in params) p};
    var bad = false;
    void walk(X x, Set<String> bound) {
      if (bad) return;
      if (subst[x] case final rep?) {
        walk(rep, bound);
        return;
      }
      switch (x) {
        case Param p:
          final root = p.name.split('.').first;
          if (!declared.contains(root) && !bound.contains(root)) {
            bad = true;
          }
        case ForX f:
          if (f.data != null) walk(f.data!, bound);
          final next = <String>{
            ...bound,
            if (f.binder.isNotEmpty && f.binder != '_') f.binder,
            if (f.indexBinder != null && f.indexBinder!.isNotEmpty && f.indexBinder != '_') f.indexBinder!,
          };
          walk(f.body, next);
        case Fn f:
          final next = <String>{...bound, ..._extractFnParamNames(f.params)};
          walk(f.body, next);
        case Ref r:
          walk(r.call ?? r.body, bound);
        case Sel s:
          walk(s.flag, bound);
          walk(s.on, bound);
          walk(s.off, bound);
        default:
          x.visitChildren((k) => walk(k, bound));
      }
    }

    walk(body, const {});
    return bad;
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
      final callCountsByDef = <Emitter, Map<String, int>>{};
      for (final e in emitters) {
        if (e._tree == null) continue;
        final counts = <String, int>{};
        _countDefCalls(e, counts);
        callCountsByDef[e] = counts;
      }

      final touchedRefs = Set<Ref>.identity();
      final touchedDefs = Set<_Def>.identity();
      final mutatedEmitters = <Emitter>{};
      var promotedInRound = 0;

      // Pass 0 (Wave 21): Cross-screen authored JSX component promotion with
      // direct `data-h2f-slot` lifting (`Widget`/`Widget?`/`List<Widget>`),
      // unauthored local private-def expansion, record-bundled `_Def` unwrapping,
      // raised 10-param budget, and multi-shape (2..6) alignment.
      promotedInRound += _promoteExplicitJsxComponents(
        callCountsByDef,
        touchedRefs,
        touchedDefs,
        mutatedEmitters,
      );

      final candidates = <_CrossCandidate>[];
      for (final e in emitters) {
        if (e._tree == null) continue;
        _collectCandidates(e, candidates);
      }
      if (candidates.isEmpty && promotedInRound == 0) break;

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

  static Map<String, _Def> _statelessLocalDefsMap(Emitter e) => {
    for (final d in e._defs)
      if (!d.isStateful && d.owners.isEmpty) d.name: d,
  };

  /// Checks whether [x] captures any lexical binder from [enclosingBinders].
  static bool _capturesAnyBinder(X x, Set<String> enclosingBinders) {
    if (enclosingBinders.isEmpty) return false;
    final rx = RegExp('\\b(?:${enclosingBinders.map(RegExp.escape).join('|')})\\b');
    var hit = false;
    final seen = Set<X>.identity();
    void walk(X n, Set<String> shadowed) {
      if (hit || !seen.add(n)) return;
      switch (n) {
        case Param p:
          final root = p.name.split('.').first;
          if (enclosingBinders.contains(root) && !shadowed.contains(root)) hit = true;
        case Lit l:
          if (!l.k && l.stringValue == null) {
            final code = stripDartStringsAndComments(l.code);
            for (final m in rx.allMatches(code)) {
              if (!shadowed.contains(m[0]!)) {
                hit = true;
                return;
              }
            }
          }
        case Ref r:
          walk(r.call ?? r.body, shadowed);
        case Sel s:
          walk(s.flag, shadowed);
          walk(s.on, shadowed);
          walk(s.off, shadowed);
        case Call c:
          for (final p in c.pos) {
            walk(p, shadowed);
          }
          for (final v in c.named.values) {
            walk(v, shadowed);
          }
        case ListX l:
          for (final i in l.items) {
            walk(i, shadowed);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v, shadowed);
          }
        case Named nm:
          walk(nm.inner, shadowed);
        case Fn f:
          final next = {...shadowed, ..._extractFnParamNames(f.params)};
          walk(f.body, next);
        case Then t:
          walk(t.target, shadowed);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v, shadowed);
          }
        case Cond c:
          walk(c.item, shadowed);
        case ForX f:
          if (f.data != null) walk(f.data!, shadowed);
          walk(f.body, {...shadowed, f.binder});
        case Tok t:
          walk(t.value, shadowed);
        case Tap _:
      }
    }

    walk(x, const {});
    return hit;
  }

  /// Transparently expands unauthored stateless screen-local private `_Def`
  /// calls inside an explicit JSX component [root] (stopping at direct
  /// caller-owned `data-h2f-slot` roots and distinct shared authored JSX
  /// components), without mutating any original `_Def` or `Ref`.
  ///
  /// Returns `null` if no expandable private `_Def` call is present (fast path)
  /// or if expansion cannot be proven lossless.
  ({X body, Map<X, X> subst, Map<Ref, Node> refNodes, bool expanded})? _expandLocalPrivateDefs(
    Emitter e,
    X root, {
    required _Def? outerDef,
    required Map<String, _Def> localDefs,
    required String compName,
    required int rootChainLen,
    required Set<String> sharedCompNames,
  }) {
    if (localDefs.isEmpty) return null;

    bool isExpandableDef(_Def calleeDef) {
      if (calleeDef.isStateful || calleeDef.owners.isEmpty == false) return false;
      if (calleeDef.subst.values.any((v) => !_isAllowedDefSubstValue(calleeDef, v))) return false;
      final cNames = {
        for (final n in calleeDef.sources)
          if (n.component?.name?.trim() case final cn? when cn.isNotEmpty) cn,
      };
      if (cNames.length == 1 && cNames.single != compName && sharedCompNames.contains(cNames.single)) {
        return false;
      }
      return true;
    }

    bool isDirectSlotRef(Ref r, {required bool isRoot}) {
      if (isRoot) return false;
      final node = e._refNode[r];
      final slot = node?.component?.slot?.trim();
      if (slot == null || slot.isEmpty) return false;
      if (slot == 'children' && rootChainLen > 1) return false;
      return true;
    }

    // Fast path: check if any expandable private `_Def` call exists outside direct slots.
    var hasAny = false;
    final scanSeen = Set<X>.identity();
    void scan(X x, {required bool isRoot}) {
      if (hasAny || !scanSeen.add(x)) return;
      switch (x) {
        case Ref r:
          if (isDirectSlotRef(r, isRoot: isRoot)) return;
          if (!isRoot) {
            final cn = e._refNode[r]?.component?.name?.trim();
            if (cn != null && cn.isNotEmpty && cn != compName && sharedCompNames.contains(cn)) return;
          }
          scan(r.call ?? r.body, isRoot: false);
        case Sel s:
          scan(s.flag, isRoot: false);
          scan(s.on, isRoot: false);
          scan(s.off, isRoot: false);
        case Call c:
          if (c.name.startsWith('_') && c.pos.isEmpty) {
            final callee = localDefs[c.name];
            if (callee != null && isExpandableDef(callee)) {
              hasAny = true;
              return;
            }
          }
          for (final p in c.pos) {
            scan(p, isRoot: false);
          }
          for (final v in c.named.values) {
            scan(v, isRoot: false);
          }
        case ListX l:
          for (final i in l.items) {
            scan(i, isRoot: false);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            scan(v, isRoot: false);
          }
        case Named nm:
          scan(nm.inner, isRoot: false);
        case Fn f:
          scan(f.body, isRoot: false);
        case Then t:
          scan(t.target, isRoot: false);
        case Pick p:
          for (final (_, v) in p.runs) {
            scan(v, isRoot: false);
          }
        case Cond c:
          scan(c.item, isRoot: false);
        case ForX f:
          if (f.data != null) scan(f.data!, isRoot: false);
          scan(f.body, isRoot: false);
        case Tok t:
          scan(t.value, isRoot: false);
        case Lit _ || Param _ || Tap _:
      }
    }

    scan(root, isRoot: true);
    if (!hasAny) return null;

    final outSubst = Map<X, X>.identity();
    final refNodes = Map<Ref, Node>.identity();
    var ok = true;
    var expandedAny = false;

    bool isOuterNullableParam(X? outerSub) {
      if (outerDef == null || outerSub == null) return false;
      final pName = outerSub is Param
          ? outerSub.name
          : (outerSub is Then && outerSub.suffix == '!' && outerSub.target is Param
                ? (outerSub.target as Param).name
                : null);
      if (pName == null) return false;
      final pt = _defParamPathType(outerDef, pName);
      return pt != null && pt.endsWith('?');
    }

    String? outerParamName(X? outerSub) {
      if (outerSub is Param) return outerSub.name;
      if (outerSub is Then && outerSub.suffix == '!' && outerSub.target is Param) {
        return (outerSub.target as Param).name;
      }
      return null;
    }

    final dataDeclByName = {for (final dd in e._dataDecls) dd.name: dd};

    X freshLeafClone(X x) => switch (x) {
      Lit l => Lit(l.code, k: l.k, stringValue: l.stringValue),
      Tok t => Tok(t.tokens, t.kind, t.value, use: t.use, cssVar: t.cssVar, screenVars: t.screenVars),
      Tap t => Tap(t.id, t.role, args: t.args, type: t.type, explicit: t.explicit),
      _ => x,
    };

    void copyOuterSubstInside(X x, Map<X, X> curSubst) {
      if (curSubst.isEmpty) return;
      final visited = Set<X>.identity();
      void walk(X n) {
        if (!visited.add(n)) return;
        if (curSubst[n] case final sub?) outSubst[n] = sub;
        if (n is Ref) {
          if (e._refNode[n] case final nd?) refNodes[n] = nd;
          walk(n.call ?? n.body);
          return;
        }
        if (n is Sel) {
          walk(n.flag);
          walk(n.on);
          walk(n.off);
          return;
        }
        for (final k in Emitter._kids(n)) {
          walk(k);
        }
      }

      walk(x);
    }

    X cloneTree(
      X x, {
      required Map<X, X>? curSubst,
      required Map<String, ({X expr, X? outerSub})>? paramBindings,
      required Set<String> expanding,
      required bool isRoot,
    }) {
      if (!ok) return x;
      if (curSubst != null && curSubst.containsKey(x)) {
        final sub = curSubst[x]!;
        if (paramBindings == null) {
          final cloned = freshLeafClone(x);
          outSubst[cloned] = sub;
          return cloned;
        }
        final isBang = sub is Then && sub.suffix == '!' && sub.target is Param;
        final pName = sub is Param ? sub.name : (isBang ? (sub.target as Param).name : null);
        if (pName == null) {
          ok = false;
          return x;
        }
        final binding = paramBindings[pName];
        if (binding == null) {
          ok = false;
          return x;
        }
        final cloned = freshLeafClone(binding.expr);
        if (binding.outerSub case final os?) {
          if (isBang && os is Param && isOuterNullableParam(os)) {
            outSubst[cloned] = Then(os, '!');
          } else {
            outSubst[cloned] = os;
          }
        }
        return cloned;
      }
      if (x is Param && paramBindings != null) {
        if (paramBindings[x.name] case final binding?) {
          final cloned = freshLeafClone(binding.expr);
          if (binding.outerSub case final os?) {
            outSubst[cloned] = os;
          }
          return cloned;
        }
      }

      switch (x) {
        case Ref r:
          final node = e._refNode[r];
          if (isDirectSlotRef(r, isRoot: isRoot)) {
            final touchesCalleeParam = paramBindings != null && curSubst != null && touches(r, curSubst);
            if (!touchesCalleeParam) {
              if (node != null) refNodes[r] = node;
              if (paramBindings == null && curSubst != null) copyOuterSubstInside(r, curSubst);
              return r;
            }
          }
          if (r.call != null) {
            final c = r.call!;
            if (c.name.startsWith('_') && c.pos.isEmpty) {
              final callee = localDefs[c.name];
              if (callee != null && isExpandableDef(callee) && !expanding.contains(c.name) && expanding.length < 4) {
                final expandedBody = cloneTree(
                  c,
                  curSubst: curSubst,
                  paramBindings: paramBindings,
                  expanding: expanding,
                  isRoot: false,
                );
                final nr = Ref(
                  expandedBody,
                  hint: r.hint,
                  forced: r.forced,
                  name: r.name,
                  id: r.id,
                  extractable: r.extractable,
                  pinned: r.pinned,
                  paintBoundary: r.paintBoundary,
                );
                if (node != null) refNodes[nr] = node;
                return nr;
              }
            }
            final nc = cloneTree(
              c,
              curSubst: curSubst,
              paramBindings: paramBindings,
              expanding: expanding,
              isRoot: false,
            );
            final nr = Ref(
              r.body,
              hint: r.hint,
              forced: r.forced,
              name: r.name,
              id: r.id,
              extractable: r.extractable,
              pinned: r.pinned,
              paintBoundary: r.paintBoundary,
            )..call = nc as Call;
            if (node != null) refNodes[nr] = node;
            return nr;
          }
          final nb = cloneTree(
            r.body,
            curSubst: curSubst,
            paramBindings: paramBindings,
            expanding: expanding,
            isRoot: false,
          );
          final nr = Ref(
            nb,
            hint: r.hint,
            forced: r.forced,
            name: r.name,
            id: r.id,
            extractable: r.extractable,
            pinned: r.pinned,
            paintBoundary: r.paintBoundary,
          );
          if (node != null) refNodes[nr] = node;
          return nr;

        case Sel s:
          final nf = cloneTree(
            s.flag,
            curSubst: curSubst,
            paramBindings: paramBindings,
            expanding: expanding,
            isRoot: false,
          );
          if (nf is Lit && nf.code == 'true' && !outSubst.containsKey(nf)) {
            return cloneTree(
              s.on,
              curSubst: curSubst,
              paramBindings: paramBindings,
              expanding: expanding,
              isRoot: false,
            );
          }
          if (nf is Lit && nf.code == 'false' && !outSubst.containsKey(nf)) {
            return cloneTree(
              s.off,
              curSubst: curSubst,
              paramBindings: paramBindings,
              expanding: expanding,
              isRoot: false,
            );
          }
          final no = cloneTree(
            s.on,
            curSubst: curSubst,
            paramBindings: paramBindings,
            expanding: expanding,
            isRoot: false,
          );
          final nof = cloneTree(
            s.off,
            curSubst: curSubst,
            paramBindings: paramBindings,
            expanding: expanding,
            isRoot: false,
          );
          return Sel(s.attr, nf, no, nof, renames: s.renames, otherOn: s.otherOn);

        case Call c when c.name.startsWith('_') && c.pos.isEmpty:
          final callee = localDefs[c.name];
          if (callee != null && isExpandableDef(callee) && !expanding.contains(c.name) && expanding.length < 4) {
            final expandedNamed = <String, X>{};
            for (final entry in c.named.entries) {
              expandedNamed[entry.key] = cloneTree(
                entry.value,
                curSubst: curSubst,
                paramBindings: paramBindings,
                expanding: expanding,
                isRoot: false,
              );
            }
            if (!ok) return c;
            final nextBindings = <String, ({X expr, X? outerSub})>{};
            for (final (pName, pType) in callee.params) {
              if (expandedNamed[pName] case final argExpr?) {
                nextBindings[pName] = (expr: argExpr, outerSub: outSubst[argExpr]);
              } else if (pType.endsWith('?')) {
                nextBindings[pName] = (expr: const Lit('null'), outerSub: null);
              } else {
                ok = false;
                return c;
              }
            }
            if (callee.recordFields.isNotEmpty) {
              for (final v in callee.subst.values) {
                final pName = v is Param
                    ? v.name
                    : (v is Then && v.suffix == '!' && v.target is Param ? (v.target as Param).name : null);
                if (pName != null && pName.contains('.')) {
                  final resolved = _resolveDefParamPath(e, expandedNamed, pName);
                  if (resolved == null) {
                    ok = false;
                    return c;
                  }
                  nextBindings[pName] = (expr: resolved, outerSub: outSubst[resolved]);
                }
              }
            }
            expandedAny = true;
            return cloneTree(
              callee.body,
              curSubst: callee.subst,
              paramBindings: nextBindings,
              expanding: {...expanding, c.name},
              isRoot: false,
            );
          }
          final pos = [
            for (final p in c.pos)
              cloneTree(p, curSubst: curSubst, paramBindings: paramBindings, expanding: expanding, isRoot: false),
          ];
          final named = {
            for (final entry in c.named.entries)
              entry.key: cloneTree(
                entry.value,
                curSubst: curSubst,
                paramBindings: paramBindings,
                expanding: expanding,
                isRoot: false,
              ),
          };
          return c.rebuild(pos: pos, named: named);

        case Call c:
          final pos = [
            for (final p in c.pos)
              cloneTree(p, curSubst: curSubst, paramBindings: paramBindings, expanding: expanding, isRoot: false),
          ];
          final named = <String, X>{};
          for (final entry in c.named.entries) {
            final nv = cloneTree(
              entry.value,
              curSubst: curSubst,
              paramBindings: paramBindings,
              expanding: expanding,
              isRoot: false,
            );
            if (entry.key == 'child' &&
                nv is Lit &&
                nv.code == 'null' &&
                !outSubst.containsKey(nv) &&
                _WidgetExtract._nullableChildWidgets.contains(c.name)) {
              continue;
            }
            named[entry.key] = nv;
          }
          return c.rebuild(pos: pos, named: named);

        case ListX l:
          final items = <X>[];
          for (final it in l.items) {
            if (it is Cond && paramBindings != null) {
              final t = it.test;
              if (t.endsWith(' != null')) {
                final pName = t.substring(0, t.length - 8);
                if (paramBindings[pName] case final b?) {
                  if (b.expr is Lit && (b.expr as Lit).code == 'null' && b.outerSub == null) {
                    continue;
                  }
                  if (b.outerSub == null) {
                    items.add(
                      cloneTree(
                        it.item,
                        curSubst: curSubst,
                        paramBindings: paramBindings,
                        expanding: expanding,
                        isRoot: false,
                      ),
                    );
                    continue;
                  }
                  final op = outerParamName(b.outerSub);
                  if (op != null && isOuterNullableParam(b.outerSub)) {
                    items.add(
                      Cond(
                        '$op != null',
                        cloneTree(
                          it.item,
                          curSubst: curSubst,
                          paramBindings: paramBindings,
                          expanding: expanding,
                          isRoot: false,
                        ),
                      ),
                    );
                    continue;
                  }
                  if (op != null) {
                    items.add(
                      cloneTree(
                        it.item,
                        curSubst: curSubst,
                        paramBindings: paramBindings,
                        expanding: expanding,
                        isRoot: false,
                      ),
                    );
                    continue;
                  }
                }
              } else if (t.startsWith('!') && paramBindings.containsKey(t.substring(1))) {
                final b = paramBindings[t.substring(1)]!;
                if (b.expr is Lit && (b.expr as Lit).code == 'true' && b.outerSub == null) continue;
                if (b.expr is Lit && (b.expr as Lit).code == 'false' && b.outerSub == null) {
                  items.add(
                    cloneTree(
                      it.item,
                      curSubst: curSubst,
                      paramBindings: paramBindings,
                      expanding: expanding,
                      isRoot: false,
                    ),
                  );
                  continue;
                }
                if (outerParamName(b.outerSub) case final op?) {
                  items.add(
                    Cond(
                      '!$op',
                      cloneTree(
                        it.item,
                        curSubst: curSubst,
                        paramBindings: paramBindings,
                        expanding: expanding,
                        isRoot: false,
                      ),
                    ),
                  );
                  continue;
                }
              } else if (paramBindings[t] case final b?) {
                if (b.expr is Lit && (b.expr as Lit).code == 'false' && b.outerSub == null) continue;
                if (b.expr is Lit && (b.expr as Lit).code == 'true' && b.outerSub == null) {
                  items.add(
                    cloneTree(
                      it.item,
                      curSubst: curSubst,
                      paramBindings: paramBindings,
                      expanding: expanding,
                      isRoot: false,
                    ),
                  );
                  continue;
                }
                if (outerParamName(b.outerSub) case final op?) {
                  items.add(
                    Cond(
                      op,
                      cloneTree(
                        it.item,
                        curSubst: curSubst,
                        paramBindings: paramBindings,
                        expanding: expanding,
                        isRoot: false,
                      ),
                    ),
                  );
                  continue;
                }
              }
            }
            items.add(
              cloneTree(
                it,
                curSubst: curSubst,
                paramBindings: paramBindings,
                expanding: expanding,
                isRoot: false,
              ),
            );
          }
          return l.rebuild(items);

        case RecordX r:
          return RecordX([
            for (final (k, v) in r.fields)
              (k, cloneTree(v, curSubst: curSubst, paramBindings: paramBindings, expanding: expanding, isRoot: false)),
          ]);
        case Named nm:
          return Named(
            nm.name,
            cloneTree(
              nm.inner,
              curSubst: curSubst,
              paramBindings: paramBindings,
              expanding: expanding,
              isRoot: false,
            ),
          );
        case Fn f:
          return Fn(
            f.params,
            cloneTree(f.body, curSubst: curSubst, paramBindings: paramBindings, expanding: expanding, isRoot: false),
          );
        case Then t:
          return Then(
            cloneTree(
              t.target,
              curSubst: curSubst,
              paramBindings: paramBindings,
              expanding: expanding,
              isRoot: false,
            ),
            t.suffix,
          );
        case Pick p:
          return Pick(
            [
              for (final (bp, v) in p.runs)
                (bp, cloneTree(v, curSubst: curSubst, paramBindings: paramBindings, expanding: expanding, isRoot: false)),
            ],
            p.tokens,
          );
        case Cond c:
          return c.withItem(
            cloneTree(c.item, curSubst: curSubst, paramBindings: paramBindings, expanding: expanding, isRoot: false),
          );
        case ForX f:
          X? nextData;
          if (f.data != null) {
            final dd = f.data is Lit ? dataDeclByName[(f.data! as Lit).code] : null;
            if (dd != null && dd.items.length <= 12) {
              expandedAny = true;
              nextData = TypedListX(
                dd.elementType,
                [
                  for (final it in dd.items)
                    cloneTree(
                      it,
                      curSubst: curSubst,
                      paramBindings: paramBindings,
                      expanding: expanding,
                      isRoot: false,
                    ),
                ],
              );
            } else {
              nextData = cloneTree(
                f.data!,
                curSubst: curSubst,
                paramBindings: paramBindings,
                expanding: expanding,
                isRoot: false,
              );
            }
          }
          return f.withParts(
            nextData,
            cloneTree(f.body, curSubst: curSubst, paramBindings: paramBindings, expanding: expanding, isRoot: false),
          );
        case Tok t:
          final nv = cloneTree(
            t.value,
            curSubst: curSubst,
            paramBindings: paramBindings,
            expanding: expanding,
            isRoot: false,
          );
          return identical(nv, t.value)
              ? t
              : Tok(t.tokens, t.kind, nv, use: t.use, cssVar: t.cssVar, screenVars: t.screenVars);
        case Lit _ || Param _ || Tap _:
          return x;
      }
    }

    final expandedBody = cloneTree(
      root,
      curSubst: outerDef?.subst,
      paramBindings: null,
      expanding: outerDef == null ? const {} : {outerDef.name},
      isRoot: true,
    );
    if (!ok || !expandedAny) return null;
    // Prune `outSubst` to keys actually reachable in `expandedBody` (e.g.
    // intermediate expanded call args forwarded into an inlined callee were
    // re-cloned into the callee body and are no longer part of `expandedBody`).
    final reachableSubst = Map<X, X>.identity();
    if (outSubst.isNotEmpty) {
      final seen = Set<X>.identity();
      void markReachable(X x) {
        if (!seen.add(x)) return;
        if (outSubst[x] case final sub?) reachableSubst[x] = sub;
        if (x is Ref) {
          markReachable(x.call ?? x.body);
          return;
        }
        if (x is Sel) {
          markReachable(x.flag);
          markReachable(x.on);
          markReachable(x.off);
          return;
        }
        for (final k in Emitter._kids(x)) {
          markReachable(k);
        }
      }

      markReachable(expandedBody);
    }
    // Step 1 of two-step equivalence proof: verify the private-def expansion
    // itself is bit-for-bit identical to `root` under `localDefs`.
    final svgMap = _svgByLocal[e]!;
    final preKey = _crossOracleKey(
      e,
      expandedBody,
      svgMap: svgMap,
      templateSubst: reachableSubst.isEmpty ? null : reachableSubst,
      localDefs: localDefs,
      inSharedContext: false,
    );
    final origKey = _crossOracleKey(
      e,
      root,
      svgMap: svgMap,
      templateSubst: outerDef?.subst,
      localDefs: localDefs,
      inSharedContext: false,
    );
    if (preKey != origKey) return null;

    // Step 2: run lossless `_fuseContainer` on `expandedBody` (protecting all
    // `reachableSubst` keys and direct slot `Ref`s) so previously blocked
    // `ConstrainedBox(DecoratedBox(Padding(...)))` chains exposed by expanding
    // a local inner helper match fused `Container(...)` instances on other screens.
    final protectedFuse = Set<X>.identity()..addAll(reachableSubst.keys);
    for (final entry in refNodes.entries) {
      final sl = entry.value.component?.slot?.trim();
      if (sl != null && sl.isNotEmpty && !(sl == 'children' && rootChainLen > 1)) {
        protectedFuse.add(entry.key);
      }
    }
    X fuseWalk(X x) {
      if (protectedFuse.contains(x)) return x;
      switch (x) {
        case Sel s:
          final nf = fuseWalk(s.flag);
          final no = fuseWalk(s.on);
          final nof = fuseWalk(s.off);
          return identical(nf, s.flag) && identical(no, s.on) && identical(nof, s.off)
              ? s
              : Sel(s.attr, nf, no, nof, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = fuseWalk(p);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final en in c.named.entries) {
            final nv = fuseWalk(en.value);
            if (!identical(nv, en.value)) diff = true;
            named[en.key] = nv;
          }
          var cur = diff ? c.rebuild(pos: pos, named: named) : c;
          for (var iter = 0; iter < 4; iter++) {
            final next = e._fuseContainer(cur, peelInlineRefs: true, kept: protectedFuse);
            if (identical(next, cur)) break;
            cur = next;
          }
          return cur;
        case Ref r:
          if (r.call != null) return r;
          final nb = fuseWalk(r.body);
          if (identical(nb, r.body)) return r;
          final nr = Ref(
            nb,
            hint: r.hint,
            forced: r.forced,
            name: r.name,
            id: r.id,
            extractable: r.extractable,
            pinned: r.pinned,
            paintBoundary: r.paintBoundary,
          );
          if (refNodes[r] case final nd?) refNodes[nr] = nd;
          return nr;
        default:
          return x.mapChildren(fuseWalk);
      }
    }

    final fusedBody = fuseWalk(expandedBody);
    return (body: fusedBody, subst: reachableSubst, refNodes: refNodes, expanded: true);
  }

  /// Collects direct liftable `data-h2f-slot` subtrees (single `Widget`/`Widget?`
  /// `Ref`s AND multi-child `List<Widget>` `children` lists) inside an explicit
  /// authored JSX component root, strictly enforcing `rootChainLen <= 1` for
  /// `slot == 'children'` so wrapper chains like `FeatureCard > SurfaceCard`
  /// never lift the inner wrapper's `children` slot.
  ({
    List<({Ref ref, String slot, Set<String> binders})> singleSlots,
    List<({ListX list, String slot, Set<String> binders})> listSlots,
  })
  _collectDirectCrossSlots(
    Emitter e,
    X root, {
    required Map<Ref, Node> refNodes,
    required int rootChainLen,
    required Map<X, X>? rootSubst,
  }) {
    final singleSlots = <({Ref ref, String slot, Set<String> binders})>[];
    final listSlots = <({ListX list, String slot, Set<String> binders})>[];
    final seen = Set<X>.identity();

    Node? nodeOf(Ref r) => refNodes[r] ?? e._refNode[r];

    String? directSlotOf(Ref r) {
      final slot = nodeOf(r)?.component?.slot?.trim();
      if (slot == null || slot.isEmpty) return null;
      if (slot == 'children' && rootChainLen > 1) return null;
      return slot;
    }

    void walk(X x, Set<String> binders, {required bool isRoot}) {
      if (!seen.add(x)) return;
      if (rootSubst != null && rootSubst.containsKey(x)) return;
      switch (x) {
        case Ref r:
          if (!isRoot) {
            if (directSlotOf(r) case final slot?) {
              singleSlots.add((ref: r, slot: slot, binders: Set<String>.of(binders)));
              return;
            }
            final comp = nodeOf(r)?.component?.name?.trim();
            if (comp != null && comp.isNotEmpty) return;
          }
          walk(r.call ?? r.body, binders, isRoot: false);
        case ListX l:
          bool isChildrenSlotItem(X it) {
            var u = it is Named ? it.inner : it;
            if (u is Call &&
                (u.name == 'FlexCell' || u.name == 'Expanded' || u.name == 'Flexible') &&
                u.named['child'] != null) {
              u = u.named['child']!;
              if (u is Named) u = u.inner;
            }
            return u is Ref && directSlotOf(u) == 'children';
          }
          if (rootChainLen <= 1 &&
              l is! MapX &&
              l.items.isNotEmpty &&
              l.items.every(isChildrenSlotItem)) {
            listSlots.add((list: l, slot: 'children', binders: Set<String>.of(binders)));
            // Also record single slots when length == 1 so callers can choose
            // `Widget child` vs `List<Widget> children` across all instances.
            if (l.items.length == 1) {
              final sole = l.items.single;
              final soleU = sole is Named ? sole.inner : sole;
              if (soleU is Ref) {
                singleSlots.add((ref: soleU, slot: 'children', binders: Set<String>.of(binders)));
              }
            }
            return;
          }
          for (final i in l.items) {
            walk(i, binders, isRoot: false);
          }
        case Sel s:
          walk(s.on, binders, isRoot: false);
          walk(s.off, binders, isRoot: false);
        case Call c:
          for (final p in c.pos) {
            walk(p, binders, isRoot: false);
          }
          for (final v in c.named.values) {
            walk(v, binders, isRoot: false);
          }
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v, binders, isRoot: false);
          }
        case Named nm:
          walk(nm.inner, binders, isRoot: false);
        case Fn f:
          final next = {...binders, ..._extractFnParamNames(f.params)};
          walk(f.body, next, isRoot: false);
        case Then t:
          walk(t.target, binders, isRoot: false);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v, binders, isRoot: false);
          }
        case Cond c:
          walk(c.item, binders, isRoot: false);
        case ForX f:
          if (f.data != null) walk(f.data!, binders, isRoot: false);
          walk(f.body, {...binders, f.binder}, isRoot: false);
        case Tok t:
          walk(t.value, binders, isRoot: false);
        case Lit _ || Param _ || Tap _:
      }
    }

    walk(root, const {}, isRoot: true);
    return (singleSlots: singleSlots, listSlots: listSlots);
  }

  /// Pass 0 (Wave 21): Bottom-up cross-screen promotion of explicit authored
  /// JSX components (`component.name != null`) with transparent local private
  /// helper expansion, cross-screen `data-h2f-slot` lifting (`Widget`,
  /// `Widget?`, `List<Widget>`), record-bundled `_Def` unwrapping, raised
  /// 10-param named budget, and multi-shape (2..6) alignment.
  int _promoteExplicitJsxComponents(
    Map<Emitter, Map<String, int>> callCountsByDef,
    Set<Ref> touchedRefs,
    Set<_Def> touchedDefs,
    Set<Emitter> mutatedEmitters,
  ) {
    final rawByComp =
        <
          String,
          List<
            ({
              Emitter emitter,
              Ref? ref,
              _Def? def,
              X body,
              int refDepth,
              List<Node> sourceNodes,
              Set<String> outerBinders,
              String hintName,
              String? doc,
            })
          >
        >{};

    for (final e in emitters) {
      if (e._tree == null) continue;
      final depthMemo = Expando<int>();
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

      // 1. Stateless ownerless `_Def`s with a single explicit JSX `component.name`.
      //    Skip inner helper `_Def`s that are called by another `_Def` of the
      //    exact same `component.name` (e.g. `_FeatureCardInnerFeatureCardBody`
      //    called by `_FeatureCard`): they will be transparently expanded inside
      //    the outer component `_Def` rather than competing as separate shapes!
      final defsByCompOnScreen = <String, List<_Def>>{};
      for (final d in e._defs) {
        if (d.isStateful || d.owners.isNotEmpty) continue;
        if (d.subst.values.any((v) => !_isAllowedDefSubstValue(d, v))) continue;
        if (_hasParentDataRoot(d.body)) continue;
        final compNames = {
          for (final n in d.sources)
            if (n.component?.name?.trim() case final cn? when cn.isNotEmpty) cn,
        };
        if (d.sources.isEmpty ||
            compNames.length != 1 ||
            !d.sources.every((n) => n.component?.name?.trim() == compNames.single)) {
          continue;
        }
        final cn = compNames.single;
        if (!e.options.factorInteractiveComponents &&
            d.sources.any((n) => n.controlTags.isNotEmpty && !_isCallbackOnlyJsxNode(n, ignoreSlots: true))) {
          continue;
        }
        defsByCompOnScreen.putIfAbsent(cn, () => []).add(d);
      }
      for (final MapEntry(key: cn, value: screenDefs) in defsByCompOnScreen.entries) {
        final innerHelpers = <String>{};
        if (screenDefs.length > 1) {
          final sameCompNames = {for (final d in screenDefs) d.name};
          for (final d in screenDefs) {
            final seenCalls = Set<X>.identity();
            void findCalls(X x) {
              if (!seenCalls.add(x)) return;
              if (x is Ref) {
                findCalls(x.call ?? x.body);
                return;
              }
              if (x is Call && sameCompNames.contains(x.name) && x.name != d.name) {
                innerHelpers.add(x.name);
              }
              if (x is Sel) {
                findCalls(x.flag);
                findCalls(x.on);
                findCalls(x.off);
                return;
              }
              for (final k in Emitter._kids(x)) {
                findCalls(k);
              }
            }

            findCalls(d.body);
          }
        }
        for (final d in screenDefs) {
          if (innerHelpers.contains(d.name)) continue;
          rawByComp.putIfAbsent(cn, () => []).add((
            emitter: e,
            ref: null,
            def: d,
            body: d.body,
            refDepth: refDepthOf(d.body),
            sourceNodes: d.sources,
            outerBinders: const {},
            hintName: cn,
            doc: d.doc,
          ));
        }
      }

      // 2. Reachable unextracted `Ref`s carrying explicit JSX `component.name`.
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
            if (_hasParentDataRoot(r.body)) return;
            if (enclosingDef != null && (enclosingDef.isStateful || enclosingDef.owners.isNotEmpty)) return;
            if (enclosingDef != null && touches(r.body, enclosingDef.subst)) return;
            final refNode = e._refNode[r];
            final cn = refNode?.component?.name?.trim();
            if (cn == null || cn.isEmpty) return;
            if (!e.options.factorInteractiveComponents &&
                refNode!.controlTags.isNotEmpty &&
                !_isCallbackOnlyJsxNode(refNode, ignoreSlots: true)) {
              return;
            }
            final layerDoc = r.name?.replaceAll(RegExp(r'\s+'), ' ').trim();
            rawByComp.putIfAbsent(cn, () => []).add((
              emitter: e,
              ref: r,
              def: null,
              body: r.body,
              refDepth: refDepthOf(r.body),
              sourceNodes: [refNode!],
              outerBinders: Set<String>.of(outerBinders),
              hintName: cn,
              doc: layerDoc != null && layerDoc.isNotEmpty ? layerDoc : null,
            ));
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
            final nextBinders = f.binder.isNotEmpty && f.binder != '_' ? {...outerBinders, f.binder} : outerBinders;
            scanRefs(f.body, enclosingDef, nextBinders);
          default:
        }
      }

      scanRefs(e._tree!, null, const {});
      for (final d in e._defs) {
        if (!d.isStateful && d.owners.isEmpty) {
          final defParamBinders = {for (final (p, _) in d.params) p};
          scanRefs(d.body, d, defParamBinders);
        }
      }
    }

    final sharedCompNames = <String>{
      for (final entry in rawByComp.entries)
        if ({for (final inst in entry.value) inst.emitter.page.id}.length >= 2) entry.key,
    };
    if (sharedCompNames.isEmpty) return 0;

    // Sort bottom-up by minimum `refDepth` so inner authored components promote
    // before outer wrappers.
    final tasks = <(int, String)>[];
    for (final cn in sharedCompNames) {
      final list = rawByComp[cn]!;
      var minD = list.first.refDepth;
      for (final inst in list.skip(1)) {
        if (inst.refDepth < minD) minD = inst.refDepth;
      }
      tasks.add((minD, cn));
    }
    tasks.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });

    final localDefsByEmitter = {for (final e in emitters) e: _statelessLocalDefsMap(e)};
    var promoted = 0;

    for (final (_, cn) in tasks) {
      // Filter live, non-overlapping instances of `cn`.
      final raw = rawByComp[cn]!;
      final live = [
        for (final inst in raw)
          if (inst.ref != null
              ? (inst.ref!.call == null && !touchedRefs.contains(inst.ref!) && !_containsAnyRef(inst.body, touchedRefs))
              : (!touchedDefs.contains(inst.def!) &&
                    inst.emitter._defs.contains(inst.def!) &&
                    !_containsAnyRef(inst.body, touchedRefs)))
            inst,
      ];
      if ({for (final inst in live) inst.emitter.page.id}.length < 2) continue;

      // Drop nested Refs inside another instance of the same component.
      final refSet = Set<Ref>.identity()..addAll([for (final i in live) if (i.ref != null) i.ref!]);
      final nested = Set<Ref>.identity();
      for (final inst in live) {
        _collectInnerRefs(inst.body, (r) {
          if (r != inst.ref && refSet.contains(r)) nested.add(r);
        });
      }
      final nonNested = [
        for (final inst in live)
          if (inst.ref == null || !nested.contains(inst.ref!)) inst,
      ];
      if ({for (final inst in nonNested) inst.emitter.page.id}.length < 2) continue;
      if (nonNested.any((inst) => inst.def != null && !_allCallsHaveParams(inst.emitter, inst.def!))) continue;

      // Expand unauthored local private helper `_Def`s and collect direct slots.
      final prepared =
          <
            ({
              Emitter emitter,
              Ref? ref,
              _Def? def,
              X workBody,
              Map<X, X>? workSubst,
              Map<Ref, Node> refNodes,
              bool expandedPrivateDefs,
              int refDepth,
              List<Node> sourceNodes,
              Set<String> outerBinders,
              String hintName,
              String? doc,
              List<({Ref ref, String slot, Set<String> binders})> singleSlots,
              List<({ListX list, String slot, Set<String> binders})> listSlots,
              int chainLen,
            })
          >[];

      for (final inst in nonNested) {
        final chainLen = inst.sourceNodes.fold<int>(
          0,
          (m, n) => math.max(m, n.component?.chain.length ?? 0),
        );
        final exp = _expandLocalPrivateDefs(
          inst.emitter,
          inst.body,
          outerDef: inst.def,
          localDefs: localDefsByEmitter[inst.emitter]!,
          compName: cn,
          rootChainLen: chainLen,
          sharedCompNames: sharedCompNames,
        );
        final workBody = exp?.body ?? inst.body;
        final workSubst = exp?.subst ?? inst.def?.subst;
        final refNodes = exp?.refNodes ?? const <Ref, Node>{};
        final slots = _collectDirectCrossSlots(
          inst.emitter,
          workBody,
          refNodes: refNodes,
          rootChainLen: chainLen,
          rootSubst: workSubst,
        );
        prepared.add((
          emitter: inst.emitter,
          ref: inst.ref,
          def: inst.def,
          workBody: workBody,
          workSubst: workSubst,
          refNodes: refNodes,
          expandedPrivateDefs: exp?.expanded ?? false,
          refDepth: inst.refDepth,
          sourceNodes: inst.sourceNodes,
          outerBinders: inst.outerBinders,
          hintName: inst.hintName,
          doc: inst.doc,
          singleSlots: slots.singleSlots,
          listSlots: slots.listSlots,
          chainLen: chainLen,
        ));
      }

      // Decide cross-screen lifted slots across all prepared instances of `cn`.
      final liftedByInst = [
        for (var i = 0; i < prepared.length; i++) Map<X, ({String slot, bool nullable, bool isList})>.identity(),
      ];

      bool canLiftSlotExpr(int idx, X slotExpr, Set<String> innerBinders, {required bool isList}) {
        if (!isList && _hasParentDataRoot(slotExpr)) return false;
        if (_capturesAnyBinder(slotExpr, innerBinders)) return false;
        final p = prepared[idx];
        if (p.def != null && p.workSubst != null && touches(slotExpr, p.workSubst!)) return false;
        return true;
      }

      // 1. Multi-child `List<Widget> children` slot (e.g. `WorkspaceShell`,
      //    multi-child `SurfaceCard`). Supports repeated occurrences across
      //    responsive `Pick` arms when every instance has the same `listSlots` count.
      var liftedChildrenAsList = false;
      final listOccCount = prepared.first.listSlots.length;
      if (listOccCount >= 1 &&
          prepared.every((p) => p.chainLen <= 1 && p.listSlots.length == listOccCount) &&
          prepared.any((p) => p.listSlots.any((ls) => ls.list.items.length >= 2))) {
        var allLiftable = true;
        for (var occ = 0; occ < listOccCount && allLiftable; occ++) {
          for (var i = 0; i < prepared.length; i++) {
            final ls = prepared[i].listSlots[occ];
            if (!canLiftSlotExpr(i, ls.list, ls.binders, isList: true)) {
              allLiftable = false;
              break;
            }
          }
        }
        if (allLiftable) {
          for (var occ = 0; occ < listOccCount; occ++) {
            for (var i = 0; i < prepared.length; i++) {
              liftedByInst[i][prepared[i].listSlots[occ].list] = (slot: 'children', nullable: false, isList: true);
            }
          }
          liftedChildrenAsList = true;
        }
      }

      // 2. Single-widget mandatory (`Widget`) and optional (`Widget?`) slots.
      final slotNames = <String>[];
      final seenSlotNames = <String>{};
      for (final p in prepared) {
        for (final s in p.singleSlots) {
          if (liftedChildrenAsList && s.slot == 'children') continue;
          if (seenSlotNames.add(s.slot)) slotNames.add(s.slot);
        }
      }
      for (final slotName in slotNames) {
        final perInst = [
          for (final p in prepared) [for (final s in p.singleSlots) if (s.slot == slotName) s],
        ];
        final withSlot = [for (var i = 0; i < prepared.length; i++) if (perInst[i].isNotEmpty) i];
        final withoutSlot = [for (var i = 0; i < prepared.length; i++) if (perInst[i].isEmpty) i];
        final paramName = _WidgetExtract._slotParamName(slotName);

        // Direct wrapper `children` slot (`chainLen <= 1`, e.g. `SurfaceCard`):
        // lift `Widget child` per-instance on every liftable 1-slot instance so
        // one unliftable or already-parameterized instance never blocks the rest!
        if (slotName == 'children' && prepared.every((p) => p.chainLen <= 1)) {
          final liftableIdx = [
            for (var i = 0; i < prepared.length; i++)
              if (perInst[i].length == 1 &&
                  canLiftSlotExpr(i, perInst[i].single.ref, perInst[i].single.binders, isList: false))
                i,
          ];
          if (liftableIdx.length >= 2 && {for (final i in liftableIdx) prepared[i].emitter.page.id}.length >= 2) {
            var matchedScalar = false;
            final slotTexts = <String>[];
            var allSimpleText = true;
            for (final i in liftableIdx) {
              final nd = prepared[i].refNodes[perInst[i].single.ref] ?? prepared[i].emitter._refNode[perInst[i].single.ref];
              if (nd == null || nd.elementKids.isNotEmpty) {
                allSimpleText = false;
                break;
              }
              final txt = Emitter._textOf(nd).trim().replaceAll(RegExp(r'\s+'), ' ');
              if (txt.isEmpty) {
                allSimpleText = false;
                break;
              }
              slotTexts.add(txt);
            }
            if (allSimpleText) {
              final keys = prepared[liftableIdx.first].sourceNodes.first.component?.props.keys ?? const <String>[];
              for (final k in keys) {
                var allMatch = true;
                for (var idx = 0; idx < liftableIdx.length; idx++) {
                  final pvs = {for (final n in prepared[liftableIdx[idx]].sourceNodes) n.component?.props[k]};
                  if (pvs.length != 1 || pvs.single is! String) {
                    allMatch = false;
                    break;
                  }
                  if ((pvs.single as String).trim().replaceAll(RegExp(r'\s+'), ' ') != slotTexts[idx]) {
                    allMatch = false;
                    break;
                  }
                }
                if (allMatch) {
                  matchedScalar = true;
                  break;
                }
              }
            }
            if (!matchedScalar) {
              for (final i in liftableIdx) {
                liftedByInst[i][perInst[i].single.ref] = (slot: paramName, nullable: false, isList: false);
              }
            }
            continue;
          }
        }

        if (withSlot.isNotEmpty && withoutSlot.isNotEmpty) {
          if (!withSlot.every((i) => perInst[i].length == 1)) continue;
          if (!withSlot.every((i) => canLiftSlotExpr(i, perInst[i].single.ref, perInst[i].single.binders, isList: false))) {
            continue;
          }
          for (final i in withSlot) {
            liftedByInst[i][perInst[i].single.ref] = (slot: paramName, nullable: true, isList: false);
          }
          continue;
        }

        final occCount = perInst.first.length;
        if (occCount == 0 || !perInst.every((l) => l.length == occCount)) continue;
        for (var occ = 0; occ < occCount; occ++) {
          var allLiftable = true;
          for (var i = 0; i < prepared.length; i++) {
            final ent = perInst[i][occ];
            if (!canLiftSlotExpr(i, ent.ref, ent.binders, isList: false)) {
              allLiftable = false;
              break;
            }
          }
          if (!allLiftable) continue;
          final digests = {
            for (var i = 0; i < prepared.length; i++)
              _crossOracleKey(
                prepared[i].emitter,
                perInst[i][occ].ref,
                svgMap: _svgByLocal[prepared[i].emitter]!,
                localDefs: prepared[i].expandedPrivateDefs ? localDefsByEmitter[prepared[i].emitter] : null,
                inSharedContext: false,
              ),
          };
          if (digests.length <= 1) continue;
          // For `children` on a direct wrapper, avoid lifting when every slot is a
          // simple text child matching a scalar prop (keep `String title`).
          if (slotName == 'children') {
            var matchedScalar = false;
            final slotTexts = <String>[];
            var allSimpleText = true;
            for (var i = 0; i < prepared.length; i++) {
              final nd = prepared[i].refNodes[perInst[i][occ].ref] ?? prepared[i].emitter._refNode[perInst[i][occ].ref];
              if (nd == null || nd.elementKids.isNotEmpty) {
                allSimpleText = false;
                break;
              }
              final txt = Emitter._textOf(nd).trim().replaceAll(RegExp(r'\s+'), ' ');
              if (txt.isEmpty) {
                allSimpleText = false;
                break;
              }
              slotTexts.add(txt);
            }
            if (allSimpleText) {
              final keys = prepared.first.sourceNodes.first.component?.props.keys ?? const <String>[];
              for (final k in keys) {
                var allMatch = true;
                for (var i = 0; i < prepared.length; i++) {
                  final pvs = {for (final n in prepared[i].sourceNodes) n.component?.props[k]};
                  if (pvs.length != 1 || pvs.single is! String) {
                    allMatch = false;
                    break;
                  }
                  if ((pvs.single as String).trim().replaceAll(RegExp(r'\s+'), ' ') != slotTexts[i]) {
                    allMatch = false;
                    break;
                  }
                }
                if (allMatch) {
                  matchedScalar = true;
                  break;
                }
              }
            }
            if (matchedScalar) continue;
          }
          final slotParam = occ == 0 ? paramName : '$paramName${Emitter._alphaSuffix(occ)}';
          for (var i = 0; i < prepared.length; i++) {
            liftedByInst[i][perInst[i][occ].ref] = (slot: slotParam, nullable: false, isList: false);
          }
        }
      }

      // Build `_CrossCandidate`s for all cross-screen-safe prepared instances.
      final cands = <_CrossCandidate>[];
      final expandedMemo = Expando<int>();
      for (var i = 0; i < prepared.length; i++) {
        final p = prepared[i];
        final e = p.emitter;
        final svgMap = _svgByLocal[e]!;
        final slotsMap = liftedByInst[i];
        final skipRoots = Set<X>.identity()..addAll(slotsMap.keys);
        final allSourceCbs = <String>{for (final n in p.sourceNodes) ...?n.component?.callbacks};
        final declaredCbs = <String>{};
        if (p.sourceNodes.isNotEmpty && p.sourceNodes.every((n) => n.component?.callbacks.isNotEmpty ?? false)) {
          declaredCbs.addAll(p.sourceNodes.first.component!.callbacks);
          for (final n in p.sourceNodes.skip(1)) {
            declaredCbs.retainAll(n.component!.callbacks);
          }
        }
        // Reify partial `TextStyle`s against screen `e`'s `DefaultTextStyle`
        // base when screens have divergent `_textBase`s so identical authored
        // typography unifies cleanly and renders pixel-identically on every screen.
        final reifiedBody = _reifyTextStyles(e, p.workBody, p.workSubst, skipRoots);

        if (!_isCrossScreenSafe(
          e,
          reifiedBody,
          enclosingDef: p.def,
          svgMap: svgMap,
          forbiddenOuterBinders: p.outerBinders,
          allowedCallbacks: allSourceCbs,
          customSubst: p.workSubst,
          skipRoots: skipRoots,
        )) {
          continue;
        }
        // Check size excluding caller-owned lifted slots (so big shells like
        // `WorkspaceShell` are sized by their own chrome, not screen contents).
        final uiCount = _uiWidgetCount(reifiedBody);
        if (uiCount < (slotsMap.isNotEmpty || allSourceCbs.isNotEmpty ? 1 : 2)) continue;
        if (slotsMap.isEmpty && e._expanded(reifiedBody, expandedMemo) > 14000) continue;

        final sig = StringBuffer();
        final leaves = <_CrossLeaf>[];
        final comments = <(X, String)>[];
        final paletteKeys = <String>[];
        final visitedSubst = p.def == null ? null : Set<X>.identity();
        final ok = _crossWalk(
          e,
          reifiedBody,
          sig,
          leaves,
          '',
          svgMap: svgMap,
          enclosingDef: p.def,
          customSubst: p.workSubst,
          liftedSlots: slotsMap,
          visitedSubst: visitedSubst,
          comments: comments,
          paletteKeys: paletteKeys,
          allowedCallbacks: allSourceCbs,
        );
        if (!ok) continue;
        if (p.def != null) {
          final reachableSubstCount = () {
            final ws = p.workSubst;
            if (ws == null || ws.isEmpty) return 0;
            final seen = Set<X>.identity();
            var count = 0;
            void countReach(X x) {
              if (!seen.add(x) || skipRoots.contains(x)) return;
              if (ws.containsKey(x)) {
                count++;
                return;
              }
              if (x is Ref) {
                countReach(x.call ?? x.body);
                return;
              }
              if (x is Sel) {
                countReach(x.flag);
                countReach(x.on);
                countReach(x.off);
                return;
              }
              for (final k in Emitter._kids(x)) {
                countReach(k);
              }
            }

            countReach(reifiedBody);
            return count;
          }();
          if (visitedSubst!.length != reachableSubstCount) continue;
        }

        cands.add(
          _CrossCandidate(
            emitter: e,
            ref: p.ref,
            def: p.def,
            body: reifiedBody,
            refDepth: p.refDepth,
            uiWidgets: uiCount,
            sig: sig.toString(),
            leaves: leaves,
            comments: comments,
            paletteKeys: paletteKeys,
            hintName: p.hintName,
            doc: p.doc,
            componentName: cn,
            sourceNodes: p.sourceNodes,
            declaredCallbacks: declaredCbs,
            bodySubst: p.workSubst,
            liftedSlots: slotsMap,
            expandedPrivateDefs: p.expandedPrivateDefs,
          ),
        );
      }

      if ({for (final c in cands) c.emitter.page.id}.length < 2) continue;

      final bySig = <String, List<_CrossCandidate>>{};
      for (final c in cands) {
        final meta = [for (final l in c.leaves) '${l.type}:${l.role}'].join(',');
        bySig.putIfAbsent('${c.sig}\n$meta', () => []).add(c);
      }

      if (bySig.length == 1) {
        if (_tryPromoteGroup(
          cands,
          callCountsByDef,
          touchedRefs,
          touchedDefs,
          mutatedEmitters,
        )) {
          promoted++;
        }
        continue;
      }

      if (bySig.length == 2) {
        final [shapeA, shapeB] = bySig.values.toList();
        if (_tryUnifyNamedComponentPair(
          cn,
          shapeA,
          shapeB,
          touchedRefs,
          touchedDefs,
          mutatedEmitters,
        )) {
          promoted++;
          continue;
        }
      }

      final shapeList = bySig.values.toList();
      if (shapeList.length >= 2 && shapeList.length <= 8) {
        if (_tryUnifyMultiShapeComponent(
          cn,
          shapeList,
          touchedRefs,
          touchedDefs,
          mutatedEmitters,
        )) {
          promoted++;
          continue;
        }
      }

      // Fallback when full-set unification failed (e.g., 1 outlier shape on one
      // screen or > 8 shapes): try the largest exact-sig cross-screen group,
      // then try unifying compatible cross-screen subsets (2..4 shapes).
      shapeList.sort((a, b) => b.length.compareTo(a.length));
      var subPromoted = false;
      for (final sub in shapeList) {
        if ({for (final c in sub) c.emitter.page.id}.length >= 2) {
          if (_tryPromoteGroup(
            sub,
            callCountsByDef,
            touchedRefs,
            touchedDefs,
            mutatedEmitters,
          )) {
            promoted++;
            subPromoted = true;
            break;
          }
        }
      }
      if (!subPromoted && shapeList.length >= 3) {
        // Drop one outlier shape at a time (preferring to keep the largest
        // cross-screen core) when `shapeList.length <= 6`.
        final capped = shapeList.length <= 6 ? shapeList : shapeList.sublist(0, 6);
        if (shapeList.length > 6 &&
            {for (final s in capped) for (final c in s) c.emitter.page.id}.length >= 2 &&
            _tryUnifyMultiShapeComponent(cn, capped, touchedRefs, touchedDefs, mutatedEmitters)) {
          promoted++;
          subPromoted = true;
        }
        if (!subPromoted && capped.length >= 3) {
          for (var drop = capped.length - 1; drop >= 0 && !subPromoted; drop--) {
            final subset = [for (var i = 0; i < capped.length; i++) if (i != drop) capped[i]];
            if ({for (final s in subset) for (final c in s) c.emitter.page.id}.length < 2) continue;
            if (subset.length == 2 &&
                _tryUnifyNamedComponentPair(cn, subset[0], subset[1], touchedRefs, touchedDefs, mutatedEmitters)) {
              promoted++;
              subPromoted = true;
              break;
            }
            if (_tryUnifyMultiShapeComponent(cn, subset, touchedRefs, touchedDefs, mutatedEmitters)) {
              promoted++;
              subPromoted = true;
              break;
            }
          }
        }
        // Final fallback: try the best cross-screen pair among the top shapes.
        if (!subPromoted && capped.length >= 3) {
          for (var a = 0; a < capped.length && !subPromoted; a++) {
            for (var b = a + 1; b < capped.length && !subPromoted; b++) {
              final pairScreens = {
                for (final c in capped[a]) c.emitter.page.id,
                for (final c in capped[b]) c.emitter.page.id,
              };
              if (pairScreens.length < 2) continue;
              if (_tryUnifyNamedComponentPair(cn, capped[a], capped[b], touchedRefs, touchedDefs, mutatedEmitters) ||
                  _tryUnifyMultiShapeComponent(cn, [capped[a], capped[b]], touchedRefs, touchedDefs, mutatedEmitters)) {
                promoted++;
                subPromoted = true;
              }
            }
          }
        }
      }
    }

    return promoted;
  }

  /// Multi-shape (2..6) anti-unification for an explicit authored JSX component
  /// [compName] across screens: aligns optional `Widget?` slots, optional
  /// scalar-driven child widgets (`if (badgeText != null) ...`), optional
  /// boolean-gated children, neutral wrappers, and optional nullable named args
  /// into one clean public `StatelessWidget` verified bit-for-bit by
  /// `_crossOracleKey` on every participating candidate across every screen.
  bool _tryUnifyMultiShapeComponent(
    String compName,
    List<List<_CrossCandidate>> rawShapes,
    Set<Ref> touchedRefs,
    Set<_Def> touchedDefs,
    Set<Emitter> mutatedEmitters,
  ) {
    if (rawShapes.length < 2 || rawShapes.length > 8) return false;
    final shapes = List<List<_CrossCandidate>>.of(rawShapes)
      ..sort((a, b) {
        final sa = a.first.uiWidgets * 100 + a.first.leaves.length;
        final sb = b.first.uiWidgets * 100 + b.first.leaves.length;
        return sb.compareTo(sa);
      });
    final all = [for (final sh in shapes) ...sh];
    final screens = {for (final c in all) c.emitter.page.id};
    if (screens.length < 2) return false;

    final kCount = shapes.length;
    final ownerEmitter = shapes.first.first.emitter;
    final ownerSvgMap = _svgByLocal[ownerEmitter]!;

    final repBodies = <X>[];
    final repSlots = <Map<X, ({String slot, bool nullable, bool isList})>>[];
    final mergedSlots = Map<X, ({String slot, bool nullable, bool isList})>.identity();
    final expandedMemo = Expando<int>();
    var totalRepSize = 0;

    for (var s = 0; s < kCount; s++) {
      final rep = shapes[s].first;
      final srcSvg = _svgByLocal[rep.emitter]!;
      final slotMap = Map<X, ({String slot, bool nullable, bool isList})>.identity();
      X importSvgs(X root) {
        if (identical(rep.emitter, ownerEmitter) || srcSvg.isEmpty) {
          slotMap.addAll(rep.liftedSlots);
          return root;
        }
        X walk(X x) {
          final X out;
          switch (x) {
            case Lit l:
              final raw = srcSvg[l.code];
              if (raw != null) {
                final id = ownerEmitter._svgs.putIfAbsent(raw, () => '_svg${ownerEmitter._svgs.length}');
                ownerSvgMap[id] = raw;
                out = Lit(id, k: l.k);
              } else {
                out = l;
              }
            case Ref r:
              if (r.call != null) {
                out = r;
              } else {
                final nb = walk(r.body);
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
              out = x.mapChildren(walk);
          }
          if (rep.liftedSlots[x] case final sm?) slotMap[out] = sm;
          return out;
        }

        return walk(root);
      }

      final imported = importSvgs(rep.body);
      repBodies.add(imported);
      repSlots.add(slotMap);
      mergedSlots.addAll(slotMap);
      if (slotMap.isEmpty) {
        totalRepSize += rep.emitter._expanded(rep.body, expandedMemo);
      }
    }
    if (totalRepSize > 32000) return false;

    String? leafTypeOf(int s, X x, String ctx) {
      if (repSlots[s][x] case final sm?) {
        return sm.isList ? 'List<Widget>' : (sm.nullable ? 'Widget?' : 'Widget');
      }
      final svgMap = ownerSvgMap;
      switch (x) {
        case Lit l:
          final c = l.code;
          if (Emitter._colorLit.hasMatch(c)) return 'Color';
          if (svgMap.containsKey(c) && (ctx == 'SvgPicture.string' || ctx.startsWith('RecordX.'))) return 'String';
          if (c.startsWith("'") &&
              (ctx == 'Text' ||
                  ctx == 'TextSpan.text' ||
                  ctx == 'InlineText' ||
                  ctx == 'IconSlot' ||
                  ctx == 'pictures' ||
                  ctx == 'HtmlRequest.link.uri' ||
                  ctx == 'HtmlRequest.form.uri' ||
                  ctx == 'RouteScope.go' ||
                  ctx == 'HtmlRequest.link.download' ||
                  ctx == 'HtmlRequest.link.target' ||
                  ctx == 'HtmlRequest.form.target' ||
                  ctx == 'HtmlLink.label' ||
                  ctx == 'Semantics.label' ||
                  ctx == 'Image.semanticLabel' ||
                  ctx == 'SvgPicture.string.semanticsLabel' ||
                  ctx.startsWith('RecordX.'))) {
            return 'String';
          }
          if (_iconDataRx.hasMatch(c)) return 'IconData';
          if ((c == 'true' || c == 'false') && ctx.startsWith('RecordX.')) return 'bool';
          if (double.tryParse(c) != null &&
              (Emitter._numericLeafRoleMap.containsKey(ctx) ||
                  _extraCrossNumericRoleMap.containsKey(ctx) ||
                  ctx == 'Compressible.natural' ||
                  ctx == 'Compressible.naturalHeight' ||
                  ctx.startsWith('RecordX.'))) {
            return 'double';
          }
          if (c == 'EdgeInsets.zero' && (Emitter._insetLeafCtx.contains(ctx) || ctx.startsWith('RecordX.'))) {
            return 'EdgeInsets';
          }
          return null;
        case Tok t:
          if (t.kind == 'c') return 'Color';
          if (t.kind == 't' && t.key.startsWith('TextStyle(')) return 'TextStyle';
          if (t.kind == 'p' &&
              (Emitter._insetLeafCtx.contains(ctx) || ctx.startsWith('RecordX.')) &&
              t.value is Call &&
              Emitter._insetSides(t.value as Call) != null &&
              t.value.k) {
            return 'EdgeInsets';
          }
          return null;
        case Call c when Emitter._insetSides(c) != null && c.k && (Emitter._insetLeafCtx.contains(ctx) || ctx.startsWith('RecordX.')):
          return 'EdgeInsets';
        case Call c when c.name == 'Size' && ctx == 'SnappedPicture.natural' && c.k:
          return 'Size';
        case Tap t when t.explicit && t.type == 'VoidCallback?':
          return 'VoidCallback?';
        case Param p:
          final def = shapes[s].first.def;
          if (def != null) {
            final pt = _defParamPathType(def, p.name);
            if (pt != null) return pt;
          }
          return null;
        default:
          return null;
      }
    }

    X unwrapTransparent(int s, X x) {
      var cur = x;
      while (true) {
        if (repSlots[s].containsKey(cur)) return cur;
        if (cur is Ref && cur.call == null) {
          cur = cur.body;
          continue;
        }
        if (cur is Named) {
          cur = cur.inner;
          continue;
        }
        if (cur is Tok && (cur.kind == 'd' || cur.kind == 'p')) {
          cur = cur.value;
          continue;
        }
        return cur;
      }
    }

    String shallowKey(int s, X x) {
      if (repSlots[s][x] case final sm?) return 'SLOT:${sm.slot}:${sm.isList}';
      final u = unwrapTransparent(s, x);
      return switch (u) {
        Sel _ => 'Sel',
        Call c => 'C:${c.name}:${c.pos.length}',
        ListX l => 'L:${l.items.length}',
        Pick p => 'P:${p.runs.map((r) => r.$1).join(',')}',
        Fn f => 'Fn:${f.params}',
        Then t => 'Then:${t.suffix}',
        Lit l => 'Lit:${l.code.startsWith("'") ? 'S' : l.code}',
        Tok t => 'Tok:${t.kind}',
        Tap _ => 'Tap',
        _ => u.runtimeType.toString(),
      };
    }

    int itemCompatScore(int sA, X a, int sB, X b, String ctx) {
      final smA = repSlots[sA][a];
      final smB = repSlots[sB][b];
      if (smA != null || smB != null) {
        return (smA != null && smB != null && smA.slot == smB.slot && smA.isList == smB.isList) ? 500 : -1000000;
      }
      final uA = unwrapTransparent(sA, a);
      final uB = unwrapTransparent(sB, b);
      final ka = _crossOracleKey(shapes[sA].first.emitter, uA, svgMap: ownerSvgMap, inSharedContext: false);
      final kb = _crossOracleKey(shapes[sB].first.emitter, uB, svgMap: ownerSvgMap, inSharedContext: false);
      if (ka == kb) return 1000;
      final ltA = leafTypeOf(sA, a, ctx);
      final ltB = leafTypeOf(sB, b, ctx);
      if (ltA != null && ltA == ltB) return 120;
      if (uA is Call && uB is Call && uA.name == uB.name && uA.pos.length == uB.pos.length) {
        var score = 40;
        if (uA.named.containsKey('child') && uB.named.containsKey('child')) {
          final cA = shallowKey(sA, uA.named['child']!);
          final cB = shallowKey(sB, uB.named['child']!);
          if (cA == cB) score += 30;
        }
        if (uA.named.containsKey('children') && uB.named.containsKey('children')) {
          score += 20;
        }
        return score;
      }
      if (uA is Call && Emitter._neutralWrappers.containsKey(uA.name) && uA.named.containsKey('child')) {
        if (shallowKey(sA, uA.named['child']!) == shallowKey(sB, uB)) return 25;
      }
      if (uB is Call && Emitter._neutralWrappers.containsKey(uB.name) && uB.named.containsKey('child')) {
        if (shallowKey(sA, uA) == shallowKey(sB, uB.named['child']!)) return 25;
      }
      return -1000000;
    }

    final optRecords =
        <
          ({
            int id,
            int mask,
            String placeholder,
            bool isSlot,
            String? slotName,
            X body,
          })
        >[];
    final extraLeafTypeByX = Map<X, ({String type, String role, bool nullable})>.identity();

    X? unifySub(List<(int shapeIdx, X node)> entries, String ctx, {int wrapDepth = 0}) {
      if (entries.isEmpty) return null;

      // 1. Lifted slot position (all entries have the same slot name & arity).
      if (entries.any((e) => repSlots[e.$1].containsKey(e.$2))) {
        final firstSm = repSlots[entries.first.$1][entries.first.$2];
        if (firstSm == null) return null;
        if (!entries.every((e) {
          final sm = repSlots[e.$1][e.$2];
          return sm != null && sm.slot == firstSm.slot && sm.isList == firstSm.isList;
        })) {
          return null;
        }
        return entries.first.$2;
      }

      // 2. Identical leaf type across all entries.
      final firstLt = leafTypeOf(entries.first.$1, entries.first.$2, ctx);
      if (firstLt != null && entries.skip(1).every((e) => leafTypeOf(e.$1, e.$2, ctx) == firstLt)) {
        return entries.first.$2;
      }

      // 3. Unwrap transparent Ref / Named / decorative Tok wrappers.
      final unwrapped = [(entries.first.$1, unwrapTransparent(entries.first.$1, entries.first.$2)), ...entries.skip(1).map((e) => (e.$1, unwrapTransparent(e.$1, e.$2)))];
      final firstU = unwrapped.first.$2;
      if (unwrapped.any((e) => repSlots[e.$1].containsKey(e.$2))) {
        final firstSm = repSlots[unwrapped.first.$1][firstU];
        if (firstSm == null) return null;
        if (!unwrapped.every((e) {
          final sm = repSlots[e.$1][e.$2];
          return sm != null && sm.slot == firstSm.slot && sm.isList == firstSm.isList;
        })) {
          return null;
        }
        return firstU;
      }

      // 4. Exact oracle-identical subtree across all entries.
      final firstKey = _crossOracleKey(shapes[unwrapped.first.$1].first.emitter, firstU, svgMap: ownerSvgMap, inSharedContext: false);
      if (unwrapped.skip(1).every(
        (e) => _crossOracleKey(shapes[e.$1].first.emitter, e.$2, svgMap: ownerSvgMap, inSharedContext: false) == firstKey,
      )) {
        return firstU;
      }

      // 5. Same `Call` constructor (excluding `Sel` and `paletteColorCall`).
      if (firstU is Call &&
          firstU is! Sel &&
          firstU.name != paletteColorCall &&
          unwrapped.skip(1).every((e) => e.$2 is Call && e.$2 is! Sel && (e.$2 as Call).name == firstU.name && (e.$2 as Call).pos.length == firstU.pos.length)) {
        final calls = [for (final (s, n) in unwrapped) (s, n as Call)];
        final nextPos = <X>[];
        for (var i = 0; i < firstU.pos.length; i++) {
          final merged = unifySub([for (final (s, c) in calls) (s, c.pos[i])], firstU.name);
          if (merged == null) return null;
          nextPos.add(merged);
        }
        final allKeys = <String>{for (final (_, c) in calls) ...c.named.keys}.toList()..sort();
        final nextNamed = <String, X>{};
        var callOk = true;
        for (final k in allKeys) {
          final present = [for (final (s, c) in calls) if (c.named.containsKey(k)) (s, c.named[k]!)];
          if (present.length == calls.length) {
            final merged = unifySub(present, '${firstU.name}.$k');
            if (merged == null) {
              callOk = false;
              break;
            }
            nextNamed[k] = merged;
          } else if (argDefaults[firstU.name]?[k] case final defCode?) {
            final filled = [
              for (final (s, c) in calls) (s, c.named[k] ?? Lit(defCode)),
            ];
            final merged = unifySub(filled, '${firstU.name}.$k');
            if (merged == null) {
              callOk = false;
              break;
            }
            nextNamed[k] = merged;
          } else if (_nullableNamedDefaults[firstU.name]?.contains(k) ?? false) {
            if (k == 'child' &&
                present.isNotEmpty &&
                present.every((p) => repSlots[p.$1].containsKey(p.$2))) {
              final sm0 = repSlots[present.first.$1][present.first.$2]!;
              if (present.every((p) => repSlots[p.$1][p.$2]!.slot == sm0.slot && !sm0.isList)) {
                final node = present.first.$2;
                mergedSlots[node] = (slot: sm0.slot, nullable: true, isList: false);
                nextNamed[k] = node;
                continue;
              }
            }
            // Nullable optional leaf arg (e.g. `Container(padding: ...)` or `BoxDecoration(border: ...)`).
            final lt = present.isEmpty ? null : leafTypeOf(present.first.$1, present.first.$2, '${firstU.name}.$k');
            if (lt != null && present.skip(1).every((p) => leafTypeOf(p.$1, p.$2, '${firstU.name}.$k') == lt)) {
              final node = present.first.$2;
              extraLeafTypeByX[node] = (type: lt, role: k, nullable: true);
              nextNamed[k] = node;
            } else {
              callOk = false;
              break;
            }
          } else {
            callOk = false;
            break;
          }
        }
        if (callOk) return firstU.rebuild(pos: nextPos, named: nextNamed);
      }

      // 6. Optional neutral wrapper (`Padding`, `Opacity`, `ClipRRect`, `Transform`, etc.).
      //    Cap `wrapDepth < 2` and only try each wrapper name once to avoid
      //    combinatorial blowup across mismatched containers.
      if (wrapDepth < 2) {
        final triedWrappers = <String>{};
        for (final (_, n) in unwrapped) {
          if (n is! Call || n is Sel) continue;
          final nw = Emitter._neutralWrappers[n.name];
          if (nw == null ||
              n.pos.isNotEmpty ||
              n.named.keys.any((k) => k != nw.$1 && k != 'child') ||
              !n.named.containsKey('child')) {
            continue;
          }
          final wName = n.name;
          if (!triedWrappers.add(wName)) continue;
          final prop = nw.$1;
          final defVal = nw.$2;
          if (unwrapped.every((e) => e.$2 is Call && (e.$2 as Call).name == wName)) continue;
          // Only wrap if unwrapping `wName` actually aligns the child with at least one other entry.
          final innerKey = shallowKey(entries.first.$1, n.named['child']!);
          final alignsChild = unwrapped.any((e) {
            if (e.$2 is Call && (e.$2 as Call).name == wName) return false;
            return shallowKey(e.$1, e.$2) == innerKey;
          });
          if (!alignsChild) continue;
          final wrapped = <(int, X)>[];
          var okWrap = true;
          for (final (s, node) in unwrapped) {
            if (node is Call && node.name == wName) {
              wrapped.add((s, node));
            } else if (!_hasParentDataRoot(node)) {
              wrapped.add((s, Call(wName, named: {prop: Lit(defVal), 'child': node})));
            } else {
              okWrap = false;
              break;
            }
          }
          if (okWrap) {
            final merged = unifySub(wrapped, ctx, wrapDepth: wrapDepth + 1);
            if (merged != null) return merged;
          }
        }
      }

      // 6b. `LineBox` <-> bare `Text` / `Container(padding, decoration)` <-> `Padding`
      //     lossless normalization across component variants.
      if (wrapDepth < 2 &&
          unwrapped.any((e) => e.$2 is Call && (e.$2 as Call).name == 'LineBox') &&
          unwrapped.any((e) => e.$2 is Call && const {'Text', 'Text.rich', 'RichText'}.contains((e.$2 as Call).name))) {
        const allowedLb = {'keepWords', 'anywhere', 'lineHeight', 'height', 'ascent', 'child', 'key'};
        var okLb = true;
        for (final (_, n) in unwrapped) {
          if (n is Call && n.name == 'LineBox' && n.pos.isEmpty && !n.named.keys.any((k) => !allowedLb.contains(k))) {
            continue;
          }
          if (n is Call && const {'Text', 'Text.rich', 'RichText'}.contains(n.name)) {
            if (n.named['softWrap'] is Lit && (n.named['softWrap']! as Lit).code == 'false') {
              okLb = false;
              break;
            }
            final ov = n.named['overflow'];
            if (ov != null &&
                n.named['maxLines'] == null &&
                (ov is! Lit || (ov.code != 'TextOverflow.visible' && ov.code != '.visible'))) {
              okLb = false;
              break;
            }
            continue;
          }
          okLb = false;
          break;
        }
        if (okLb) {
          final lifted = [
            for (final (s, n) in unwrapped)
              if (n is Call && n.name == 'LineBox')
                (s, n)
              else
                (s, Call('LineBox', named: {'keepWords': const Lit('false'), 'child': n})),
          ];
          final merged = unifySub(lifted, ctx, wrapDepth: wrapDepth + 1);
          if (merged != null) return merged;
        }
      }
      if (wrapDepth < 2 &&
          unwrapped.any((e) => e.$2 is Call && (e.$2 as Call).name == 'Container') &&
          unwrapped.any((e) => e.$2 is Call && (e.$2 as Call).name == 'Padding')) {
        const allowedPad = {'padding', 'child'};
        const allowedCtr = {'padding', 'decoration', 'color', 'alignment', 'constraints', 'width', 'height', 'margin', 'child'};
        final okCp = unwrapped.every((e) {
          final n = e.$2;
          if (n is! Call || n is Sel || n.pos.isNotEmpty) return false;
          if (n.name == 'Padding') return n.named.containsKey('child') && n.named.keys.every(allowedPad.contains);
          if (n.name == 'Container') return n.named.containsKey('child') && n.named.keys.every(allowedCtr.contains);
          return false;
        });
        if (okCp) {
          final lifted = [
            for (final (s, n) in unwrapped)
              if (n is Call && n.name == 'Container')
                (s, n)
              else
                (s, Call('Container', named: Map<String, X>.of((n as Call).named))),
          ];
          final merged = unifySub(lifted, ctx, wrapDepth: wrapDepth + 1);
          if (merged != null) return merged;
        }
      }

      // 7. `ListX` alignment (equal length or progressive Needleman-Wunsch DP
      //    producing optional `Cond` columns).
      if (firstU is ListX && firstU is! MapX && unwrapped.skip(1).every((e) => e.$2 is ListX && e.$2 is! MapX)) {
        final lists = [for (final (s, n) in unwrapped) (s, n as ListX)];
        final sameLen = lists.every((l) => l.$2.items.length == firstU.items.length);
        if (sameLen) {
          final merged = <X>[];
          for (var i = 0; i < firstU.items.length; i++) {
            final item = unifySub([for (final (s, l) in lists) (s, l.items[i])], ctx);
            if (item == null) return null;
            merged.add(item);
          }
          return firstU.rebuild(merged);
        }

        // Progressive sequence alignment across `lists`.
        final cols = <List<(int, X)>>[
          for (final it in lists.first.$2.items) [(lists.first.$1, it)],
        ];
        for (var li = 1; li < lists.length; li++) {
          final (sCur, listCur) = lists[li];
          final m = cols.length;
          final n = listCur.items.length;
          final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
          final bt = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0)); // 1=diag, 2=up(skip col), 3=left(insert item)
          for (var i = 1; i <= m; i++) {
            bt[i][0] = 2;
          }
          for (var j = 1; j <= n; j++) {
            bt[0][j] = 3;
          }
          for (var i = 1; i <= m; i++) {
            for (var j = 1; j <= n; j++) {
              var best = dp[i - 1][j];
              var dir = 2;
              if (dp[i][j - 1] > best) {
                best = dp[i][j - 1];
                dir = 3;
              }
              final (repS, repX) = cols[i - 1].first;
              final sc = itemCompatScore(repS, repX, sCur, listCur.items[j - 1], ctx);
              if (sc > -100000 && dp[i - 1][j - 1] + sc > best) {
                best = dp[i - 1][j - 1] + sc;
                dir = 1;
              }
              dp[i][j] = best;
              bt[i][j] = dir;
            }
          }
          final nextCols = <List<(int, X)>>[];
          var i = m;
          var j = n;
          while (i > 0 || j > 0) {
            final d = bt[i][j];
            if (d == 1) {
              nextCols.add([...cols[i - 1], (sCur, listCur.items[j - 1])]);
              i--;
              j--;
            } else if (d == 2) {
              nextCols.add(cols[i - 1]);
              i--;
            } else {
              nextCols.add([(sCur, listCur.items[j - 1])]);
              j--;
            }
          }
          cols
            ..clear()
            ..addAll(nextCols.reversed);
        }

        final merged = <X>[];
        for (final col in cols) {
          if (col.length == lists.length) {
            final item = unifySub(col, ctx);
            if (item == null) return null;
            merged.add(item);
          } else {
            var mask = 0;
            for (final (s, _) in col) {
              mask |= 1 << s;
            }
            final optId = optRecords.length;
            final unwrappedCol = [for (final (s, x) in col) (s, unwrapTransparent(s, x))];
            final isSlotCol = unwrappedCol.every((e) => repSlots[e.$1].containsKey(e.$2) && !repSlots[e.$1][e.$2]!.isList);
            if (isSlotCol) {
              final slotName = repSlots[unwrappedCol.first.$1][unwrappedCol.first.$2]!.slot;
              if (unwrappedCol.every((e) => repSlots[e.$1][e.$2]!.slot == slotName)) {
                final slotNode = unwrappedCol.first.$2;
                mergedSlots[slotNode] = (slot: slotName, nullable: true, isList: false);
                final ph = '__OPT_COL_${optId}__';
                optRecords.add((id: optId, mask: mask, placeholder: ph, isSlot: true, slotName: slotName, body: slotNode));
                merged.add(Cond(ph, slotNode));
                continue;
              }
            }
            final optBody = unifySub(col, ctx);
            if (optBody == null) return null;
            final ph = '__OPT_COL_${optId}__';
            optRecords.add((id: optId, mask: mask, placeholder: ph, isSlot: false, slotName: null, body: optBody));
            merged.add(Cond(ph, optBody));
          }
        }
        return firstU.rebuild(merged);
      }

      // 8. `Cond`, `Fn`, `Then`, `Pick`, `darkScheme` / `paletteColorCall`.
      if (firstU is Cond && unwrapped.skip(1).every((e) => e.$2 is Cond && (e.$2 as Cond).test == firstU.test)) {
        final mi = unifySub([for (final (s, n) in unwrapped) (s, (n as Cond).item)], ctx);
        return mi == null ? null : Cond(firstU.test, mi);
      }
      if (firstU is Fn && unwrapped.skip(1).every((e) => e.$2 is Fn && (e.$2 as Fn).params == firstU.params)) {
        final mb = unifySub([for (final (s, n) in unwrapped) (s, (n as Fn).body)], ctx);
        return mb == null ? null : Fn(firstU.params, mb);
      }
      if (firstU is Then && unwrapped.skip(1).every((e) => e.$2 is Then && (e.$2 as Then).suffix == firstU.suffix)) {
        final mt = unifySub([for (final (s, n) in unwrapped) (s, (n as Then).target)], ctx);
        return mt == null ? null : Then(mt, firstU.suffix);
      }
      if (firstU is ForX &&
          unwrapped.skip(1).every(
            (e) =>
                e.$2 is ForX &&
                (e.$2 as ForX).binder == firstU.binder &&
                (e.$2 as ForX).indexBinder == firstU.indexBinder &&
                (e.$2 as ForX).count == firstU.count &&
                (e.$2 as ForX).countExpr == firstU.countExpr &&
                ((e.$2 as ForX).data == null) == (firstU.data == null),
          )) {
        final md = firstU.data == null
            ? null
            : unifySub([for (final (s, n) in unwrapped) (s, (n as ForX).data!)], ctx);
        if (firstU.data != null && md == null) return null;
        final mb = unifySub([for (final (s, n) in unwrapped) (s, (n as ForX).body)], ctx);
        return mb == null ? null : firstU.withParts(md, mb);
      }
      if (firstU is RecordX &&
          unwrapped.skip(1).every(
            (e) =>
                e.$2 is RecordX &&
                (e.$2 as RecordX).fields.length == firstU.fields.length &&
                [for (var i = 0; i < firstU.fields.length; i++) (e.$2 as RecordX).fields[i].$1 == firstU.fields[i].$1]
                    .every((b) => b),
          )) {
        final fields = <(String, X)>[];
        for (var i = 0; i < firstU.fields.length; i++) {
          final fn = firstU.fields[i].$1;
          final mv = unifySub([for (final (s, n) in unwrapped) (s, (n as RecordX).fields[i].$2)], 'RecordX.$fn');
          if (mv == null) return null;
          fields.add((fn, mv));
        }
        return RecordX(fields);
      }
      if (unwrapped.any((e) => e.$2 is Pick)) {
        final bps = <int>{0};
        Tokens? pickTokens;
        for (final (_, n) in unwrapped) {
          if (n is Pick) {
            pickTokens ??= n.tokens;
            for (final (bp, _) in n.runs) {
              bps.add(bp);
            }
          }
        }
        final sortedBps = bps.toList()..sort();
        if (pickTokens != null && sortedBps.length <= 6) {
          X pickAt(X node, int bp) {
            if (node is! Pick) return node;
            var chosen = node.runs.first.$2;
            for (final (start, val) in node.runs) {
              if (start <= bp) chosen = val;
            }
            return chosen;
          }

          final runs = <(int, X)>[];
          var pickOk = true;
          for (final bp in sortedBps) {
            final arm = unifySub([for (final (s, n) in unwrapped) (s, pickAt(n, bp))], ctx, wrapDepth: wrapDepth);
            if (arm == null) {
              pickOk = false;
              break;
            }
            runs.add((bp, arm));
          }
          if (pickOk && runs.isNotEmpty) {
            return runs.length == 1 ? runs.single.$2 : Pick(runs, pickTokens);
          }
        }
      }
      if (firstU is Call &&
          (firstU.name == darkScheme || firstU.name == paletteColorCall) &&
          unwrapped.skip(1).every((e) => e.$2 is Call && ((e.$2 as Call).name == darkScheme || (e.$2 as Call).name == paletteColorCall))) {
        final lights = <(int, X)>[];
        final darks = <(int, X)>[];
        for (final (s, n) in unwrapped) {
          final c = n as Call;
          if (c.name == paletteColorCall && c.pos.length >= 3) {
            lights.add((s, c.pos[1]));
            darks.add((s, c.pos[2]));
          } else if (c.name == darkScheme && c.pos.length >= 2) {
            lights.add((s, c.pos[0]));
            darks.add((s, c.pos[1]));
          } else {
            return null;
          }
        }
        final ml = unifySub(lights, ctx);
        final md = unifySub(darks, ctx);
        if (ml == null || md == null) return null;
        return Call(darkScheme, pos: [ml, md], ctorConst: false);
      }

      // 9. Whole `BoxDecoration` / `Decoration` fallback when variants differ
      //    in decoration keys (e.g. `color` vs `gradient`, `boxShadow` on elevated).
      if (ctx.endsWith('.decoration') || ctx.startsWith('RecordX.')) {
        final allDec = unwrapped.every(
          (e) => e.$2 is Call && ((e.$2 as Call).name == 'BoxDecoration' || (e.$2 as Call).name == 'LayeredDecoration'),
        );
        if (allDec) {
          final allBox = unwrapped.every((e) => (e.$2 as Call).name == 'BoxDecoration');
          extraLeafTypeByX[firstU] = (type: allBox ? 'BoxDecoration' : 'Decoration', role: 'decoration', nullable: false);
          return firstU;
        }
      }

      return null;
    }

    final rawTemplate = unifySub([for (var s = 0; s < kCount; s++) (s, repBodies[s])], '');
    if (rawTemplate == null) return false;

    // Collect leaves along `rawTemplate` (using `extraLeafTypeByX` for whole
    // decorations / nullable optional args via a custom `liftedSlots`-like map).
    final templateLeaves = <_CrossLeaf>[];
    final leafIdxByX = Map<X, int>.identity();
    final leafOptColByIdx = <int, int>{}; // leaf index -> optRecord id if inside an optional Cond
    {
      final allCbs = <String>{for (final c in all) ...c.declaredCallbacks};
      final dummyWalkOk = () {
        final seen = Set<X>.identity();
        var walkOk = true;
        void walk(X x, String ctx, int? activeOpt) {
          if (!walkOk || !seen.add(x)) return;
          if (mergedSlots[x] case final sm?) {
            final t = sm.isList ? 'List<Widget>' : (sm.nullable ? 'Widget?' : 'Widget');
            leafIdxByX[x] = templateLeaves.length;
            if (activeOpt != null) leafOptColByIdx[templateLeaves.length] = activeOpt;
            templateLeaves.add(_CrossLeaf(x, 'slot:${sm.slot}', t, sm.slot));
            return;
          }
          if (extraLeafTypeByX[x] case final ex?) {
            final t = ex.nullable && !ex.type.endsWith('?') ? '${ex.type}?' : ex.type;
            leafIdxByX[x] = templateLeaves.length;
            if (activeOpt != null) leafOptColByIdx[templateLeaves.length] = activeOpt;
            templateLeaves.add(_CrossLeaf(x, 'ex:${ex.role}', t, ex.role));
            return;
          }
          final lt = leafTypeOf(0, x, ctx);
          if (lt != null && x is! Call) {
            final role = switch (x) {
              Param p => p.name.contains('.') ? p.name.split('.').last : p.name,
              Tap t => t.role,
              Lit _ when ctx == 'Text' || ctx == 'TextSpan.text' || ctx == 'InlineText' => 'text',
              Lit _ when ctx == 'IconSlot' || _iconDataRx.hasMatch(x.code) => 'icon',
              Lit _ when ctx == 'SvgPicture.string' => 'svg',
              Lit _ when Emitter._numericLeafRoleMap.containsKey(ctx) => Emitter._numericLeafRoleMap[ctx]!,
              Lit _ when _extraCrossNumericRoleMap.containsKey(ctx) => _extraCrossNumericRoleMap[ctx]!,
              Lit _ when ctx == 'RouteScope.go' => 'route',
              Lit _ when ctx == 'HtmlRequest.link.uri' => 'href',
              Lit _ when ctx == 'EdgeInsets.zero' => ctx.endsWith('.margin') ? 'margin' : 'padding',
              Tok t when t.kind == 'c' => 'color',
              Tok t when t.kind == 't' => 'style',
              Tok t when t.kind == 'p' => ctx.endsWith('.margin') ? 'margin' : 'padding',
              _ => 'value',
            };
            if (x is Tap && !_tapAllowed(x, allCbs)) {
              walkOk = false;
              return;
            }
            leafIdxByX[x] = templateLeaves.length;
            if (activeOpt != null) leafOptColByIdx[templateLeaves.length] = activeOpt;
            templateLeaves.add(_CrossLeaf(x, x.render(false), lt, role, kind: Emitter._kindOf(ctx)));
            return;
          }
          if (lt == 'EdgeInsets' || lt == 'Size') {
            final role = lt == 'Size' ? 'naturalSize' : (ctx.endsWith('.margin') ? 'margin' : 'padding');
            leafIdxByX[x] = templateLeaves.length;
            if (activeOpt != null) leafOptColByIdx[templateLeaves.length] = activeOpt;
            templateLeaves.add(_CrossLeaf(x, x.render(false), lt!, role, kind: Emitter._kindOf(ctx)));
            return;
          }
          switch (x) {
            case Cond c:
              int? optId;
              for (final r in optRecords) {
                if (r.placeholder == c.test) {
                  optId = r.id;
                  break;
                }
              }
              walk(c.item, ctx, optId ?? activeOpt);
            case Sel s:
              walk(s.on, ctx, activeOpt);
              walk(s.off, ctx, activeOpt);
            case Call c:
              for (final p in c.pos) {
                walk(p, c.name, activeOpt);
              }
              final ks = c.named.keys.toList()..sort();
              for (final k in ks) {
                walk(c.named[k]!, '${c.name}.$k', activeOpt);
              }
            case ListX l:
              for (final i in l.items) {
                walk(i, ctx, activeOpt);
              }
            case Ref r:
              walk(r.call ?? r.body, ctx, activeOpt);
            case Named nm:
              walk(nm.inner, ctx, activeOpt);
            case Fn f:
              walk(f.body, ctx, activeOpt);
            case Then t:
              walk(t.target, ctx, activeOpt);
            case Pick p:
              for (final (_, v) in p.runs) {
                walk(v, ctx, activeOpt);
              }
            case RecordX r:
              for (final (k, v) in r.fields) {
                walk(v, 'RecordX.$k', activeOpt);
              }
            case ForX f:
              if (f.data != null) walk(f.data!, ctx, activeOpt);
              walk(f.body, ctx, activeOpt);
            case Tok t:
              walk(t.value, ctx, activeOpt);
            case Lit _ || Param _ || Tap _:
          }
        }

        walk(rawTemplate, '', null);
        return walkOk;
      }();
      if (!dummyWalkOk) return false;
    }

    // Align EVERY candidate across ALL `K` shapes against `rawTemplate`.
    final optByPlaceholder = {for (final r in optRecords) r.placeholder: r};
    final candLeafVals = <int, List<X>>{for (var i = 0; i < templateLeaves.length; i++) i: <X>[]};
    final candShapeIdx = <int>[];

    bool alignCandidate(_CrossCandidate cand, int sIdx) {
      final assigned = <int, X>{};
      final cSubst = cand.bodySubst ?? cand.def?.subst;

      bool match(X tpl, X actual) {
        if (leafIdxByX[tpl] case final idx?) {
          final existingSub = cSubst?[actual];
          if (existingSub is Param) {
            assigned[idx] = existingSub;
          } else if (existingSub is Then && existingSub.suffix == '!' && existingSub.target is Param) {
            assigned[idx] = existingSub.target;
          } else {
            assigned[idx] = actual;
          }
          return true;
        }
        final a = !cand.liftedSlots.containsKey(actual) && actual is Ref && actual.call == null
            ? actual.body
            : (!cand.liftedSlots.containsKey(actual) && actual is Named
                  ? actual.inner
                  : (actual is Tok && (actual.kind == 'd' || actual.kind == 'p') ? actual.value : actual));
        if (!identical(a, actual)) return match(tpl, a);
        final t = !mergedSlots.containsKey(tpl) && tpl is Ref && tpl.call == null
            ? tpl.body
            : (!mergedSlots.containsKey(tpl) && tpl is Named
                  ? tpl.inner
                  : (tpl is Tok && (tpl.kind == 'd' || tpl.kind == 'p') ? tpl.value : tpl));
        if (!identical(t, tpl)) return match(t, a);

        switch ((t, a)) {
          case (Call ct, Call ca) when ct.name == ca.name && ct.pos.length == ca.pos.length:
            for (var i = 0; i < ct.pos.length; i++) {
              if (!match(ct.pos[i], ca.pos[i])) return false;
            }
            for (final k in ct.named.keys) {
              if (ca.named.containsKey(k)) {
                if (!match(ct.named[k]!, ca.named[k]!)) return false;
              } else if (argDefaults[ct.name]?[k] case final defVal?) {
                if (!match(ct.named[k]!, Lit(defVal))) return false;
              } else if (_nullableNamedDefaults[ct.name]?.contains(k) ?? false) {
                if (!match(ct.named[k]!, const Lit('null'))) return false;
              } else {
                return false;
              }
            }
            return true;
          case (Call ct, Call ca) when ct.name == darkScheme && ca.name == paletteColorCall && ca.pos.length >= 3:
            return match(ct.pos[0], ca.pos[1]) && match(ct.pos[1], ca.pos[2]);
          case (Call ct, Call ca)
              when ct.name == 'LineBox' &&
                  const {'Text', 'Text.rich', 'RichText'}.contains(ca.name) &&
                  ct.named.containsKey('child'):
            for (final k in ct.named.keys) {
              if (k == 'child') {
                if (!match(ct.named[k]!, ca)) return false;
              } else if (k == 'keepWords') {
                if (!match(ct.named[k]!, const Lit('false'))) return false;
              } else if (argDefaults['LineBox']?[k] case final defVal?) {
                if (!match(ct.named[k]!, Lit(defVal))) return false;
              } else if (_nullableNamedDefaults['LineBox']?.contains(k) ?? false) {
                if (!match(ct.named[k]!, const Lit('null'))) return false;
              } else {
                return false;
              }
            }
            return true;
          case (Call ct, Call ca)
              when ct.name == 'Container' &&
                  ca.name == 'Padding' &&
                  ca.pos.isEmpty &&
                  ca.named.keys.every((k) => k == 'padding' || k == 'child'):
            for (final k in ct.named.keys) {
              if (ca.named.containsKey(k)) {
                if (!match(ct.named[k]!, ca.named[k]!)) return false;
              } else if (_nullableNamedDefaults['Container']?.contains(k) ?? false) {
                if (!match(ct.named[k]!, const Lit('null'))) return false;
              } else {
                return false;
              }
            }
            return true;
          case (Call ct, _) when Emitter._neutralWrappers.containsKey(ct.name) && ct.named.containsKey('child'):
            final nw = Emitter._neutralWrappers[ct.name]!;
            if (ct.named[nw.$1] case final propTpl?) {
              if (!match(propTpl, Lit(nw.$2))) return false;
            }
            return match(ct.named['child']!, a);
          case (ListX lt, ListX la):
            final activeTpl = <X>[];
            for (final it in lt.items) {
              if (it is Cond && optByPlaceholder[it.test] != null) {
                final rec = optByPlaceholder[it.test]!;
                if ((rec.mask & (1 << sIdx)) != 0) activeTpl.add(it.item);
              } else {
                activeTpl.add(it);
              }
            }
            if (activeTpl.length != la.items.length) return false;
            for (var i = 0; i < activeTpl.length; i++) {
              if (!match(activeTpl[i], la.items[i])) return false;
            }
            return true;
          case (Cond ct, Cond ca) when ct.test == ca.test:
            return match(ct.item, ca.item);
          case (Fn ft, Fn fa) when ft.params == fa.params:
            return match(ft.body, fa.body);
          case (Then tt, Then ta) when tt.suffix == ta.suffix:
            return match(tt.target, ta.target);
          case (ForX ft, ForX fa)
              when ft.binder == fa.binder &&
                  ft.indexBinder == fa.indexBinder &&
                  ft.count == fa.count &&
                  ft.countExpr == fa.countExpr &&
                  (ft.data == null) == (fa.data == null):
            if (ft.data != null && !match(ft.data!, fa.data!)) return false;
            return match(ft.body, fa.body);
          case (RecordX rt, RecordX ra) when rt.fields.length == ra.fields.length:
            for (var i = 0; i < rt.fields.length; i++) {
              if (rt.fields[i].$1 != ra.fields[i].$1 || !match(rt.fields[i].$2, ra.fields[i].$2)) return false;
            }
            return true;
          case (Pick pt, _):
            X pickAt(X node, int bp) {
              if (node is! Pick) return node;
              var chosen = node.runs.first.$2;
              for (final (start, val) in node.runs) {
                if (start <= bp) chosen = val;
              }
              return chosen;
            }
            for (final (bp, tv) in pt.runs) {
              if (!match(tv, pickAt(a, bp))) return false;
            }
            return true;
          case (Lit lt, Lit la):
            return lt.code == la.code;
          default:
            return _crossOracleKey(ownerEmitter, t, svgMap: ownerSvgMap, inSharedContext: false) ==
                _crossOracleKey(cand.emitter, a, svgMap: _svgByLocal[cand.emitter]!, inSharedContext: false);
        }
      }

      if (!match(rawTemplate, cand.body)) return false;
      for (var i = 0; i < templateLeaves.length; i++) {
        if (assigned.containsKey(i)) {
          candLeafVals[i]!.add(assigned[i]!);
        } else if (leafOptColByIdx.containsKey(i)) {
          candLeafVals[i]!.add(const Lit('null'));
        } else {
          candLeafVals[i]!.add(templateLeaves[i].x);
        }
      }
      candShapeIdx.add(sIdx);
      return true;
    }

    for (var s = 0; s < kCount; s++) {
      for (final c in shapes[s]) {
        if (!alignCandidate(c, s)) return false;
      }
    }

    // Identify varying leaves (plus callbacks and optional slot/scalar guard leaves).
    // For leaves inside an optional `Cond` column, only compare values across
    // candidates where that `Cond` is PRESENT so constant colors/paddings inside
    // `if (badgeText != null) ...` are NOT falsely treated as nullable varying leaves!
    final optById = {for (final r in optRecords) r.id: r};
    final differ = <int>[];
    final compCbIndices = <int>{};
    for (var i = 0; i < templateLeaves.length; i++) {
      final vals = candLeafVals[i]!;
      final lt = templateLeaves[i].type;
      if (lt == 'VoidCallback?' && vals.every((v) => v is Tap || v is Param || (v is Lit && v.code == 'null'))) {
        compCbIndices.add(i);
        differ.add(i);
        continue;
      }
      if (leafOptColByIdx[i] case final optId?) {
        final rec = optById[optId]!;
        final presentIdx = [
          for (var j = 0; j < all.length; j++)
            if ((rec.mask & (1 << candShapeIdx[j])) != 0) j,
        ];
        final presentKeys = {
          for (final j in presentIdx)
            _crossOracleKey(
              all[j].emitter,
              vals[j],
              svgMap: _svgByLocal[all[j].emitter]!,
              localDefs: all[j].expandedPrivateDefs ? _statelessLocalDefsMap(all[j].emitter) : null,
              inSharedContext: false,
            ),
        };
        final presentHasParam = presentIdx.any((j) => vals[j] is Param);
        // Optional `Widget?` slot or String/IconData leaf that can guard the `Cond`:
        if (lt == 'Widget?' ||
            rec.isSlot ||
            presentHasParam ||
            presentKeys.length > 1 ||
            lt == 'String') {
          differ.add(i);
        }
        continue;
      }
      final hasParam = vals.any((v) => v is Param);
      final keys = {
        for (var j = 0; j < all.length; j++)
          _crossOracleKey(
            all[j].emitter,
            vals[j],
            svgMap: _svgByLocal[all[j].emitter]!,
            localDefs: all[j].expandedPrivateDefs ? _statelessLocalDefsMap(all[j].emitter) : null,
            inSharedContext: false,
          ),
      };
      if (hasParam || keys.length > 1) differ.add(i);
    }

    // Match differing leaves against authored JSX `component.props`.
    final propKeys = <String>{
      for (final c in all)
        for (final n in c.sourceNodes) ...?n.component?.props.keys,
    }.toList()
      ..sort();
    final seriesByIdx = <int, String>{};
    final seriesRep = <String, int>{};
    for (final i in differ) {
      final ser =
          '${templateLeaves[i].type}::${[for (var j = 0; j < all.length; j++) _crossOracleKey(all[j].emitter, candLeafVals[i]![j], svgMap: _svgByLocal[all[j].emitter]!, localDefs: all[j].expandedPrivateDefs ? _statelessLocalDefsMap(all[j].emitter) : null, inSharedContext: false)].join('|||')}';
      seriesByIdx[i] = ser;
      seriesRep.putIfAbsent(ser, () => i);
    }
    final matchesByProp = <String, Set<String>>{};
    final matchesBySeries = <String, List<String>>{};
    for (final pk in propKeys) {
      final clean = Emitter._words(pk);
      if (clean == null || clean.isEmpty || RegExp(r'\d+$').hasMatch(clean)) continue;
      for (final MapEntry(key: ser, value: idx) in seriesRep.entries) {
        final rawLt = templateLeaves[idx].type;
        final lt = rawLt.endsWith('?') ? rawLt.substring(0, rawLt.length - 1) : rawLt;
        if (lt == 'Widget' || lt == 'List<Widget>' || lt == 'VoidCallback') continue;
        final lr = templateLeaves[idx].role;
        var okMatch = true;
        var matchedAny = false;
        for (var j = 0; j < all.length; j++) {
          final val = candLeafVals[idx]![j];
          if (val is Param) {
            final baseP = val.name.contains('.') ? val.name.split('.').last : val.name;
            if (baseP != clean) {
              okMatch = false;
              break;
            }
            continue;
          }
          if (val is Lit && val.code == 'null') {
            final nodes = all[j].sourceNodes;
            if (nodes.any((n) => n.component?.props[pk] != null && n.component?.props[pk] != false)) {
              okMatch = false;
              break;
            }
            continue;
          }
          matchedAny = true;
          final scalar = _WidgetExtract._leafScalarValue(val, lt);
          final nodes = all[j].sourceNodes;
          if (nodes.isEmpty ||
              !nodes.every((n) => _WidgetExtract._propMatchesLeafScalar(n.component?.props[pk], scalar, lt, lr))) {
            okMatch = false;
            break;
          }
        }
        if (okMatch && matchedAny) {
          (matchesByProp[pk] ??= {}).add(ser);
          (matchesBySeries[ser] ??= []).add(pk);
        }
      }
    }

    // Assign clean parameter names for all differing leaves — first folding
    // any correlated style/color/dimension leaves (e.g. nav active tab styles,
    // `variant`/`tone` palettes) that are 100% functionally determined by a
    // discrete authored JSX String prop (`activeRoute`, `activeScreen`,
    // `variant`, `tone`) into clean `discProp == 'val' ? a : b` ternaries!
    final usedParams = <String>{..._lexicalBinders(rawTemplate)};
    final subst = Map<X, X>.identity();
    final params = <(String, String)>[];
    final paramSpecs =
        <({String name, String type, String role, int? leafIdx, int? boolMask, bool boolInvert, List<String>? discVals})>[];
    final seriesParam = <String, String>{};
    final leafParamName = <int, String>{};
    final leafIsNullable = <int, bool>{};
    final roleSeries = <String, Set<String>>{};
    for (final i in differ) {
      roleSeries.putIfAbsent(templateLeaves[i].role, () => {}).add(seriesByIdx[i]!);
    }
    final claimedCbs = <String>{};

    // Detect candidate discrete authored String discriminator prop (`activeRoute`,
    // `activeScreen`, `variant`, `tone`, etc.) when `differ` contains >= 3
    // unmatched style/color/double leaves.
    const discFoldTypes = {'Color', 'Color?', 'TextStyle', 'TextStyle?', 'EdgeInsets', 'EdgeInsets?', 'BoxDecoration', 'BoxDecoration?', 'Decoration', 'Decoration?', 'double', 'double?'};
    final selReplacements = Map<X, X>.identity();
    final foldedByDisc = <int>{};
    String? discParamName;
    List<String>? discCandVals;
    {
      final unmatchedStyleLeaves = [
        for (final i in differ)
          if (discFoldTypes.contains(templateLeaves[i].type) &&
              !leafOptColByIdx.containsKey(i) &&
              !candLeafVals[i]!.any((v) => v is Param) &&
              (templateLeaves[i].type.endsWith('?') ||
                  !candLeafVals[i]!.any((v) => v is Lit && v.code == 'null')) &&
              (matchesBySeries[seriesByIdx[i]]?.where((pk) => matchesByProp[pk]!.length == 1).isEmpty ?? true))
            i,
      ];
      if (unmatchedStyleLeaves.length >= 2) {
        final discValueRx = RegExp(r'^[A-Za-z0-9_./-]{1,24}$');
        String? bestPk;
        List<String>? bestVals;
        List<int> bestFoldable = const [];
        for (final pk in propKeys) {
          final clean = Emitter._words(pk);
          if (clean == null || clean.isEmpty || RegExp(r'\d+$').hasMatch(clean)) continue;
          if (!_isCleanParamName(clean, usedParams, ownerEmitter.tokens, isJsxExplicit: true)) continue;
          // Skip props already claimed by exact leaf matching.
          if (matchesByProp[pk]?.length == 1) continue;
          final cVals = <String>[];
          var allString = true;
          for (var j = 0; j < all.length; j++) {
            final pvs = {for (final n in all[j].sourceNodes) n.component?.props[pk]};
            if (pvs.length != 1 || pvs.single is! String || !discValueRx.hasMatch(pvs.single as String)) {
              allString = false;
              break;
            }
            cVals.add(pvs.single as String);
          }
          if (!allString) continue;
          final uniqVals = cVals.toSet();
          if (uniqVals.length < 2 || uniqVals.length > 4) continue;
          // Check how many unmatched style leaves are 100% determined by `pk`.
          final foldable = <int>[];
          for (final i in unmatchedStyleLeaves) {
            final valByDisc = <String, String>{};
            var functional = true;
            for (var j = 0; j < all.length; j++) {
              final dk = cVals[j];
              final lk = _crossOracleKey(
                all[j].emitter,
                candLeafVals[i]![j],
                svgMap: _svgByLocal[all[j].emitter]!,
                localDefs: all[j].expandedPrivateDefs ? _statelessLocalDefsMap(all[j].emitter) : null,
                inSharedContext: false,
              );
              final prev = valByDisc[dk];
              if (prev != null && prev != lk) {
                functional = false;
                break;
              }
              valByDisc[dk] = lk;
            }
            if (functional) foldable.add(i);
          }
          if (foldable.length > bestFoldable.length && foldable.length >= 2) {
            bestFoldable = foldable;
            bestPk = clean;
            bestVals = cVals;
          }
        }
        if (bestPk != null && bestVals != null && bestFoldable.length >= 2) {
          discParamName = bestPk;
          discCandVals = bestVals;
          usedParams.add(bestPk);
          params.add((bestPk, 'String'));
          paramSpecs.add((
            name: bestPk,
            type: 'String',
            role: bestPk,
            leafIdx: null,
            boolMask: null,
            boolInvert: false,
            discVals: bestVals,
          ));
          for (final i in bestFoldable) {
            // Group discriminator values by identical leaf oracle key so a
            // 3-route nav tab (active on 1 route, inactive on 2) emits a
            // single `activeRoute == '/dashboard' ? active : inactive` ternary!
            final byLeafKey = <String, (List<String> dVals, X expr, Emitter em)>{};
            for (var j = 0; j < all.length; j++) {
              final lk = _crossOracleKey(
                all[j].emitter,
                candLeafVals[i]![j],
                svgMap: _svgByLocal[all[j].emitter]!,
                localDefs: all[j].expandedPrivateDefs ? _statelessLocalDefsMap(all[j].emitter) : null,
                inSharedContext: false,
              );
              final entry = byLeafKey.putIfAbsent(lk, () => (<String>[], candLeafVals[i]![j], all[j].emitter));
              if (!entry.$1.contains(bestVals[j])) entry.$1.add(bestVals[j]);
            }
            // Sort groups ascending by count of discriminator values so the most
            // common value (e.g. inactive tab across 2 routes) is the final `else` arm.
            final groups = byLeafKey.values.toList()..sort((a, b) => a.$1.length.compareTo(b.$1.length));
            X importLeaf(X node, Emitter srcEm) {
              final srcSvg = _svgByLocal[srcEm]!;
              if (identical(srcEm, ownerEmitter) || srcSvg.isEmpty) return node;
              X walk(X x) => switch (x) {
                Lit l when srcSvg.containsKey(l.code) => () {
                  final raw = srcSvg[l.code]!;
                  final id = ownerEmitter._svgs.putIfAbsent(raw, () => '_svg${ownerEmitter._svgs.length}');
                  ownerSvgMap[id] = raw;
                  return Lit(id, k: l.k);
                }(),
                _ => x.mapChildren(walk),
              };
              return walk(node);
            }

            X expr = importLeaf(groups.last.$2, groups.last.$3);
            for (var gi = groups.length - 2; gi >= 0; gi--) {
              final arm = importLeaf(groups[gi].$2, groups[gi].$3);
              final dVals = groups[gi].$1;
              final condCode = [
                for (final dv in dVals) ' == ${str(dv)}',
              ];
              final X testExpr = condCode.length == 1
                  ? Then(Param(bestPk), condCode.single)
                  : Lit(dVals.map((dv) => '$bestPk == ${str(dv)}').join(' || '), k: false);
              expr = Sel(bestPk, testExpr, arm, expr);
            }
            selReplacements[templateLeaves[i].x] = expr;
            foldedByDisc.add(i);
          }
        }
      }
    }

    // First pass: check which optional columns will be guarded by a scalar leaf
    // inside them vs by an optional slot vs by a boolean prop.
    final guardLeafForOpt = <int, int>{}; // optId -> leafIdx
    for (final rec in optRecords) {
      if (rec.isSlot) {
        final idx = leafIdxByX[rec.body];
        if (idx != null) {
          guardLeafForOpt[rec.id] = idx;
          if (!differ.contains(idx)) differ.add(idx);
        }
        continue;
      }
      // Prefer a String/IconData/double leaf inside `rec` that matches an authored prop.
      int? bestLeaf;
      for (final i in differ) {
        if (foldedByDisc.contains(i)) continue;
        if (leafOptColByIdx[i] != rec.id) continue;
        final lt = templateLeaves[i].type;
        if (lt != 'String' && lt != 'IconData' && lt != 'double') continue;
        final presentNonNull = [
          for (var j = 0; j < all.length; j++)
            if ((rec.mask & (1 << candShapeIdx[j])) != 0)
              !(candLeafVals[i]![j] is Lit && (candLeafVals[i]![j] as Lit).code == 'null'),
        ].every((b) => b);
        if (!presentNonNull) continue;
        final ser = seriesByIdx[i];
        final matched = ser != null && (matchesBySeries[ser]?.any((pk) => matchesByProp[pk]!.length == 1) ?? false);
        if (matched) {
          bestLeaf = i;
          break;
        }
        bestLeaf ??= i;
      }
      if (bestLeaf != null) {
        guardLeafForOpt[rec.id] = bestLeaf;
      }
    }

    final constantInsideOpt = <int>{};
    for (final i in differ) {
      if (leafOptColByIdx[i] case final optId?) {
        if (guardLeafForOpt[optId] == i || compCbIndices.contains(i) || optById[optId]!.isSlot) continue;
        final rec = optById[optId]!;
        final presentIdx = [
          for (var j = 0; j < all.length; j++)
            if ((rec.mask & (1 << candShapeIdx[j])) != 0) j,
        ];
        final presentHasParam = presentIdx.any((j) => candLeafVals[i]![j] is Param);
        final presentKeys = {
          for (final j in presentIdx)
            _crossOracleKey(
              all[j].emitter,
              candLeafVals[i]![j],
              svgMap: _svgByLocal[all[j].emitter]!,
              localDefs: all[j].expandedPrivateDefs ? _statelessLocalDefsMap(all[j].emitter) : null,
              inSharedContext: false,
            ),
        };
        if (!presentHasParam && presentKeys.length <= 1) {
          constantInsideOpt.add(i);
        }
      }
    }

    for (final i in differ) {
      if (foldedByDisc.contains(i) || constantInsideOpt.contains(i)) continue;
      final ser = seriesByIdx[i]!;
      final leaf = templateLeaves[i];
      final vals = candLeafVals[i]!;
      final hasNull = vals.any((v) => v is Lit && v.code == 'null') ||
          vals.asMap().entries.any((en) {
            final v = en.value;
            final cDef = all[en.key].def;
            if (cDef == null || v is! Param) return false;
            final pt = _defParamPathType(cDef, v.name);
            return pt != null && pt.endsWith('?');
          });
      final isInsideOpt = leafOptColByIdx.containsKey(i);
      // Only keep a lifted slot nullable (`Widget?`) when at least one member
      // actually passes `null` (or it sits inside an optional `Cond` guard);
      // otherwise promote it to non-nullable `Widget` so `children: [icon]`
      // always type-checks cleanly!
      final isNullable = (leaf.type.endsWith('?') && !mergedSlots.containsKey(leaf.x)) || hasNull || isInsideOpt;
      final baseType = leaf.type.endsWith('?') ? leaf.type.substring(0, leaf.type.length - 1) : leaf.type;
      final effType = isNullable ? '$baseType?' : baseType;
      final needsBang = isNullable &&
          leaf.type != 'VoidCallback?' &&
          !extraLeafTypeByX.containsKey(leaf.x) &&
          !(mergedSlots[leaf.x] != null && !isInsideOpt);

      if (seriesParam[ser] case final existing? when !isInsideOpt) {
        subst[leaf.x] = needsBang ? Then(Param(existing), '!') : Param(existing);
        leafParamName[i] = existing;
        leafIsNullable[i] = isNullable;
        continue;
      }

      final isWSlot = baseType == 'Widget' || baseType == 'List<Widget>';
      final uniqueProps = [
        for (final pk in matchesBySeries[ser] ?? const <String>[])
          if (matchesByProp[pk]!.length == 1) pk,
      ];
      String? chosen;
      final existingParamNames = {
        for (final v in vals)
          if (v is Param) v.name.contains('.') ? v.name.split('.').last : v.name,
      };
      if (existingParamNames.length == 1 &&
          _isCleanParamName(
            existingParamNames.single,
            usedParams,
            ownerEmitter.tokens,
            isWidgetSlot: isWSlot,
            isJsxExplicit: true,
          )) {
        chosen = existingParamNames.single;
      }
      if (chosen == null && compCbIndices.contains(i)) {
        final sharedCbs = <String>{...all.first.declaredCallbacks};
        for (final c in all.skip(1)) {
          sharedCbs.retainAll(c.declaredCallbacks);
        }
        final tapRoles = {for (final v in vals) if (v is Tap && (v.role != 'onTap' || sharedCbs.isEmpty)) v.role};
        if (tapRoles.length == 1 &&
            !claimedCbs.contains(tapRoles.single) &&
            _isCleanParamName(tapRoles.single, usedParams, ownerEmitter.tokens, isJsxExplicit: true)) {
          chosen = tapRoles.single;
          claimedCbs.add(chosen);
        } else {
          final avail = sharedCbs.where((cb) => !claimedCbs.contains(cb)).toList()..sort();
          for (final cb in avail) {
            final norm = cb.startsWith('on') && cb.length > 2 ? cb : 'on${Emitter._cap(cb)}';
            if (_isCleanParamName(norm, usedParams, ownerEmitter.tokens, isJsxExplicit: true)) {
              chosen = norm;
              claimedCbs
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
        if (clean != null && _isCleanParamName(clean, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot, isJsxExplicit: true)) {
          chosen = clean;
        }
      }
      if (chosen == null && isWSlot && _isCleanParamName(leaf.role, usedParams, ownerEmitter.tokens, isWidgetSlot: true)) {
        chosen = leaf.role;
      }
      if (chosen == null &&
          (roleSeries[leaf.role]!.length > 1 ||
              !_isCleanParamName(leaf.role, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot))) {
        for (final cand in ownerEmitter._paramNames([leaf.toEmitterLeaf()], leaf.role)) {
          if (cand.length <= 28 && _isCleanParamName(cand, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot)) {
            chosen = cand;
            break;
          }
        }
      }
      var name = chosen ?? leaf.role;
      if (!_isCleanParamName(name, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot, isJsxExplicit: true)) {
        final base = name.replaceFirst(RegExp(r'\d+$'), '');
        if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(base)) {
          for (var s = 1; s <= 52; s++) {
            final cand = '$base${Emitter._alphaSuffix(s)}';
            if (_isCleanParamName(cand, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot)) {
              name = cand;
              break;
            }
          }
        }
      }
      if (!_isCleanParamName(name, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot, isJsxExplicit: true)) {
        return false;
      }
      usedParams.add(name);
      if (!isInsideOpt) seriesParam[ser] = name;
      leafParamName[i] = name;
      leafIsNullable[i] = isNullable;
      subst[leaf.x] = needsBang ? Then(Param(name), '!') : Param(name);
      params.add((name, effType));
      paramSpecs.add((name: name, type: effType, role: leaf.role, leafIdx: i, boolMask: null, boolInvert: false, discVals: null));
    }

    // Resolve the real Dart `Cond` test for every optional column.
    final resolvedCondByPlaceholder = <String, String>{};
    final guardByMask = <int, String>{};
    final boolFlagByMask = <int, (String, bool)>{};
    var synthBoolUsed = false;

    for (final rec in optRecords) {
      if (guardLeafForOpt[rec.id] case final gIdx?) {
        if (leafParamName[gIdx] case final pName?) {
          final test = '$pName != null';
          resolvedCondByPlaceholder[rec.placeholder] = test;
          guardByMask.putIfAbsent(rec.mask, () => test);
        }
      }
    }
    for (final rec in optRecords) {
      if (resolvedCondByPlaceholder.containsKey(rec.placeholder)) continue;
      if (guardByMask[rec.mask] case final sharedGuard?) {
        resolvedCondByPlaceholder[rec.placeholder] = sharedGuard;
        continue;
      }
      if (boolFlagByMask[rec.mask] case (final fn, final inv)?) {
        resolvedCondByPlaceholder[rec.placeholder] = inv ? '!$fn' : fn;
        continue;
      }
      // Try matching the already-chosen discrete String discriminator (`activeRoute == '/plans'`).
      if (discParamName != null && discCandVals != null) {
        final onVals = <String>{};
        final offVals = <String>{};
        for (var j = 0; j < all.length; j++) {
          final isPresent = (rec.mask & (1 << candShapeIdx[j])) != 0;
          (isPresent ? onVals : offVals).add(discCandVals[j]);
        }
        if (onVals.isNotEmpty && offVals.isNotEmpty && onVals.intersection(offVals).isEmpty) {
          final test = onVals.length <= offVals.length
              ? onVals.map((dv) => '$discParamName == ${str(dv)}').join(' || ')
              : offVals.map((dv) => '$discParamName != ${str(dv)}').join(' && ');
          resolvedCondByPlaceholder[rec.placeholder] = test;
          guardByMask[rec.mask] = test;
          continue;
        }
      }
      // Try matching an authored boolean prop to `rec.mask`.
      String? matchedBool;
      var invert = false;
      for (final pk in propKeys) {
        final rawOn = <Object?>[];
        final rawOff = <Object?>[];
        for (var j = 0; j < all.length; j++) {
          final isPresent = (rec.mask & (1 << candShapeIdx[j])) != 0;
          for (final n in all[j].sourceNodes) {
            (isPresent ? rawOn : rawOff).add(n.component?.props[pk]);
          }
        }
        if (rawOn.isEmpty || rawOff.isEmpty) continue;
        if (rawOn.any((v) => v != null && v is! bool) || rawOff.any((v) => v != null && v is! bool)) continue;
        final onSet = {for (final v in rawOn) v == true};
        final offSet = {for (final v in rawOff) v == true};
        if (onSet.length == 1 && offSet.length == 1 && onSet.single != offSet.single) {
          final clean = Emitter._words(pk);
          if (clean != null && _isCleanParamName(clean, usedParams, ownerEmitter.tokens, isJsxExplicit: true)) {
            matchedBool = clean;
            invert = !onSet.single;
            break;
          }
        }
      }
      if (matchedBool == null && !synthBoolUsed) {
        for (final candName in const ['featured', 'active', 'compact', 'extended', 'showExtra']) {
          if (_isCleanParamName(candName, usedParams, ownerEmitter.tokens, isJsxExplicit: true)) {
            matchedBool = candName;
            invert = false;
            synthBoolUsed = true;
            break;
          }
        }
      }
      if (matchedBool == null) return false;
      usedParams.add(matchedBool);
      params.add((matchedBool, 'bool'));
      paramSpecs.add((
        name: matchedBool,
        type: 'bool',
        role: matchedBool,
        leafIdx: null,
        boolMask: rec.mask,
        boolInvert: invert,
        discVals: null,
      ));
      boolFlagByMask[rec.mask] = (matchedBool, invert);
      final test = invert ? '!$matchedBool' : matchedBool;
      resolvedCondByPlaceholder[rec.placeholder] = test;
      guardByMask[rec.mask] = test;
    }

    if (params.length > _maxJsxCompParams) return false;

    // Rewrite placeholder `Cond` tests and folded `Sel` discriminator leaves in
    // `rawTemplate` without disturbing `subst` keys.
    X rewriteCondPlaceholders(X x) {
      if (selReplacements[x] case final sel?) return sel;
      if (subst.containsKey(x)) return x;
      switch (x) {
        case Cond c:
          final newTest = resolvedCondByPlaceholder[c.test] ?? c.test;
          final ni = rewriteCondPlaceholders(c.item);
          return newTest == c.test && identical(ni, c.item) ? c : Cond(newTest, ni);
        case Ref r:
          if (r.call != null) return r;
          final nb = rewriteCondPlaceholders(r.body);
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
          return x.mapChildren(rewriteCondPlaceholders);
      }
    }

    final templateWithConds = rewriteCondPlaceholders(rawTemplate);
    final templateWithParams = _rewriteParamSubstInBody(templateWithConds, subst);
    final templateBody = _normalizePaletteCalls(templateWithParams, subst, all);
    if (_hasUndeclaredFreeParams(templateBody, subst, params)) return false;

    // Verify safety of final template (substituting all lifted params).
    final dummyDef = _Def(compName, params, templateBody, subst, const {});
    final allCbs = <String>{for (final c in all) ...c.declaredCallbacks};
    if (!_isCrossScreenSafe(
      ownerEmitter,
      templateBody,
      enclosingDef: dummyDef,
      svgMap: ownerSvgMap,
      forbiddenOuterBinders: const {},
      allowedCallbacks: allCbs,
      customSubst: subst,
      skipRoots: Set<X>.identity()..addAll(mergedSlots.keys),
    )) {
      return false;
    }

    // EXPANSION ORACLE: verify bit-for-bit AST equivalence on EVERY candidate
    // across EVERY participating screen before committing.
    for (var j = 0; j < all.length; j++) {
      final cand = all[j];
      final sIdx = candShapeIdx[j];
      final localDefs = cand.expandedPrivateDefs ? _statelessLocalDefsMap(cand.emitter) : null;
      final argEnv = <String, String>{};
      for (final sp in paramSpecs) {
        if (sp.discVals != null) {
          argEnv[sp.name] = 'L(${str(sp.discVals![j])})';
        } else if (sp.boolMask != null) {
          final present = (sp.boolMask! & (1 << sIdx)) != 0;
          final val = sp.boolInvert ? !present : present;
          argEnv[sp.name] = 'L($val)';
        } else {
          final argNode = candLeafVals[sp.leafIdx!]![j];
          argEnv[sp.name] = _crossOracleKey(
            cand.emitter,
            argNode,
            svgMap: _svgByLocal[cand.emitter]!,
            localDefs: localDefs,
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
        templateSubst: cand.bodySubst ?? cand.def?.subst,
        localDefs: localDefs,
        inSharedContext: false,
      );
      if (expanded != actual) {
        if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
          stderr.writeln('CROSS-SCREEN MULTI ORACLE DECLINED $compName (${screens.length} screens, $kCount shapes)');
        }
        return false;
      }
    }

    final pubName = _claimCleanPublicName(compName);
    if (pubName == null) return false;
    for (final (pName, _) in params) {
      ownerEmitter.tokens.reserve(pName);
    }

    final doc = all.first.doc != null && all.every((c) => c.doc == all.first.doc) ? all.first.doc : null;
    final sortedScreens = screens.toList()..sort();

    final comp = _PromotedCrossComp(
      pubName: pubName,
      ownerEmitter: ownerEmitter,
      params: params,
      body: templateBody,
      subst: subst,
      silent: const {},
      doc: doc,
      sourceScreens: sortedScreens,
      isAuthoredJsx: true,
    );
    _components.add(comp);
    _oracleDefs[pubName] = _Def(pubName, params, templateBody, subst, const {}, doc: doc);
    _oracleSvgByLocal[pubName] = ownerSvgMap;

    for (var j = 0; j < all.length; j++) {
      final cand = all[j];
      final sIdx = candShapeIdx[j];
      cand.emitter._promotedPublicNames.add(pubName);
      final sources = cand.emitter._crossSources.putIfAbsent(
        pubName,
        () => _ComponentSources([for (final sp in paramSpecs) _parameter(sp.name, sp.type, sp.role)]),
      );
      sources.nodes.addAll(cand.sourceNodes);
      mutatedEmitters.add(cand.emitter);

      final callNamed = <String, X>{};
      for (final sp in paramSpecs) {
        if (sp.discVals != null) {
          callNamed[sp.name] = Lit(str(sp.discVals![j]), k: true, stringValue: sp.discVals![j]);
        } else if (sp.boolMask != null) {
          final present = (sp.boolMask! & (1 << sIdx)) != 0;
          callNamed[sp.name] = Lit('${sp.boolInvert ? !present : present}');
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
        final pairSpecs = [
          for (final sp in paramSpecs)
            (
              name: sp.name,
              type: sp.type,
              role: sp.role,
              leafIdx: sp.leafIdx,
              fixedArg: sp.discVals != null
                  ? Lit(str(sp.discVals![j]), k: true, stringValue: sp.discVals![j])
                  : (sp.boolMask != null
                        ? Lit('${sp.boolInvert ? !((sp.boolMask! & (1 << sIdx)) != 0) : ((sp.boolMask! & (1 << sIdx)) != 0)}')
                        : null),
            ),
        ];
        _rewriteMultiShapeDefCallsToPublic(cand.emitter, d.name, pubName, pairSpecs, candLeafVals, j);
        cand.emitter._defs.remove(d);
        touchedDefs.add(d);
        _collectInnerRefs(d.body, touchedRefs.add);
      }
    }
    return true;
  }

  void _rewriteMultiShapeDefCallsToPublic(
    Emitter e,
    String oldName,
    String pubName,
    List<({String name, String type, String role, int? leafIdx, X? fixedArg})> paramSpecs,
    Map<int, List<X>> candLeafVals,
    int candIndex,
  ) {
    final memo = Map<X, X>.identity();
    X rw(X x, Map<X, X>? keepSubst) {
      if (keepSubst != null && keepSubst.containsKey(x)) return x;
      if (memo[x] case final hit?) return hit;
      final X out;
      switch (x) {
        case Call c when c.name == oldName:
          final oldNamed = {for (final entry in c.named.entries) entry.key: rw(entry.value, keepSubst)};
          final nextNamed = <String, X>{};
          for (final sp in paramSpecs) {
            if (sp.fixedArg case final fa?) {
              nextNamed[sp.name] = fa;
            } else {
              final argX = candLeafVals[sp.leafIdx!]![candIndex];
              if (argX is Param) {
                if (_resolveDefParamPath(e, oldNamed, argX.name) case final resolved?) {
                  nextNamed[sp.name] = resolved;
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
            final nc = rw(r.call!, keepSubst);
            if (!identical(nc, r.call)) r.call = nc as Call;
          } else {
            final nb = rw(r.body, keepSubst);
            if (!identical(nb, r.body)) r.body = nb;
          }
          out = r;
        default:
          out = x.mapChildren((child) => rw(child, keepSubst));
      }
      return memo[x] = out;
    }

    if (e._tree != null) e._tree = rw(e._tree!, null);
    for (final d in e._defs) {
      if (d.name != oldName) {
        memo.clear();
        d.body = rw(d.body, d.subst.isEmpty ? null : d.subst);
      }
    }
    memo.clear();
    for (final ad in e._animWidgetDefs) {
      if (!ad.usesBuilder) ad.builderBody = rw(ad.builderBody, null);
    }
    for (final dd in e._dataDecls) {
      for (var i = 0; i < dd.items.length; i++) {
        dd.items[i] = rw(dd.items[i], null);
      }
    }
    for (var i = 0; i < e._toneDecls.length; i++) {
      final (nm, rec) = e._toneDecls[i];
      final nr = rw(rec, null);
      if (!identical(nr, rec) && nr is RecordX) e._toneDecls[i] = (nm, nr);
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

    // 1. Stateless, ownerless screen-local `_Def`s (including record-bundled
    //    authored components whose subst paths resolve through `d.recordFields`).
    for (final d in e._defs) {
      if (d.isStateful || d.owners.isNotEmpty) continue;
      if (d.subst.values.any((v) => !_isAllowedDefSubstValue(d, v))) {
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

  /// Whether [n] is a JSX component whose ONLY interactivity (outside lifted
  /// `data-h2f-slot` subtrees when [ignoreSlots] is true) is pure `VoidCallback?`
  /// props declared in `n.component.callbacks` or stateless `<a href>` navigation
  /// links on an explicit authored JSX component (no form inputs, ARIA toggles,
  /// or stateful CSS controllers).
  static bool _isCallbackOnlyJsxNode(Node n, {bool ignoreSlots = false}) {
    final compName = n.component?.name?.trim();
    final hasExplicitComp = compName != null && compName.isNotEmpty;
    final cbs = n.component?.callbacks;
    final hasCbs = cbs != null && cbs.isNotEmpty;
    if (!hasCbs && !ignoreSlots && !hasExplicitComp) return false;
    final cbSet = <String>{
      if (cbs != null)
        for (final cb in cbs) ...[
          cb,
          cb.startsWith('on') && cb.length > 2 ? cb : 'on${Emitter._cap(cb)}',
        ],
    };
    const forbiddenTags = {'input', 'textarea', 'select', 'summary', 'details', 'dialog'};
    const forbiddenRoles = {'tab', 'option', 'menuitem', 'switch', 'checkbox', 'radio'};
    var sawNonSlotControl = false;
    bool walk(Node cur) {
      if (ignoreSlots && !identical(cur, n)) {
        final slot = cur.component?.slot?.trim();
        if (slot != null && slot.isNotEmpty) return true;
      }
      if (forbiddenTags.contains(cur.tag)) return false;
      if (cur.tag == 'a' && cur.attrs.containsKey('href')) {
        if (!hasExplicitComp) return false;
        if (cur.hostSlot?.actionId != null) return false;
        if (cur.attrs.keys.any((k) => k.startsWith('on') || k == 'data-action')) return false;
        if (cur.interactive) return false;
        sawNonSlotControl = true;
      } else {
        if (cur.attrs['role'] == 'link' && !hasExplicitComp) return false;
        if (forbiddenRoles.contains(cur.attrs['role'])) return false;
        if (cur.hostSlot?.actionId != null) return false;
        if (cur.attrs.keys.any((k) => k.startsWith('on') || k == 'data-action')) return false;
        if (cur.interactive) return false;
        if (cur.callback != null) {
          if (cbSet.isEmpty) return false;
          final norm = cur.callback!.startsWith('on') && cur.callback!.length > 2
              ? cur.callback!
              : 'on${Emitter._cap(cur.callback!)}';
          if (!cbSet.contains(cur.callback!) && !cbSet.contains(norm)) return false;
          sawNonSlotControl = true;
        } else if (cur.tag == 'button' || cur.attrs['role'] == 'button') {
          return false;
        }
      }
      for (final k in cur.elementKids) {
        if (k.pseudo != null) continue;
        if (!walk(k)) return false;
      }
      return true;
    }

    if (!walk(n)) return false;
    return hasCbs || ignoreSlots || (hasExplicitComp && sawNonSlotControl);
  }

  /// Strictly verifies that [root] has ZERO screen-local state, private
  /// helpers, private `_Def` calls, private data tables, base64 images, free
  /// outer loop/lambda variables, or conflicting CSS custom properties (while
  /// permitting explicit component-scoped `VoidCallback?` taps in [allowedCallbacks]
  /// and skipping caller-owned lifted slots in [skipRoots]).
  bool _isCrossScreenSafe(
    Emitter e,
    X root, {
    required _Def? enclosingDef,
    required Map<String, String> svgMap,
    required Set<String> forbiddenOuterBinders,
    Set<String> allowedCallbacks = const {},
    Map<X, X>? customSubst,
    Set<X> skipRoots = const {},
  }) {
    final activeBinders = <String>{};
    final allowedSubst = customSubst ?? enclosingDef?.subst;
    final enclosingParamNames = enclosingDef == null
        ? const <String>{}
        : {
            for (final (pn, _) in enclosingDef.params) pn,
            for (final e in enclosingDef.recordFields.entries)
              for (final (fn, _, _) in e.value) '${e.key}.$fn',
          };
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
      if (skipRoots.contains(x)) return true;
      if (allowedSubst != null && allowedSubst.containsKey(x)) {
        final repl = allowedSubst[x];
        return repl is Param || (repl is Then && repl.suffix == '!' && repl.target is Param);
      }
      switch (x) {
        case Tap t:
          return t.explicit && t.type == 'VoidCallback?' && _tapAllowed(t, allowedCallbacks);
        case Param p:
          final rootBinder = p.name.split('.').first;
          return activeBinders.contains(rootBinder) || enclosingParamNames.contains(p.name);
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
          if (c.name.startsWith('_') || _unsafeStateCodeRx.hasMatch(c.name)) return false;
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
                  (c.test.endsWith(' != null') && enclosingParamNames.contains(c.test.substring(0, c.test.length - 8))) ||
                  _isEnclosingParamComparison(c.test, enclosingParamNames));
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
    // When a shared local button helper merged multiple call sites across the
    // screen, its `Tap.role` defaults to `'onTap'` even when the enclosing
    // component's DOM node declared a single explicit callback (`onAction` / `onSelect`).
    if (t.role == 'onTap' && allowedCallbacks.length == 1) return true;
    return false;
  }

  static String? _defParamType(_Def def, String paramName) {
    for (final (pn, pt) in def.params) {
      if (pn == paramName) return pt;
    }
    return null;
  }

  /// Resolves the Dart type of a simple (`title`) or record-bundled (`data.title`,
  /// `tone.color`, `data.tone.color`) parameter path on [def].
  static String? _defParamPathType(_Def def, String path) {
    if (!path.contains('.')) return _defParamType(def, path);
    final parts = path.split('.');
    if (parts.length == 2) {
      final fields = def.recordFields[parts[0]];
      if (fields == null) return null;
      for (final (fn, ft, _) in fields) {
        if (fn == parts[1]) return ft;
      }
      return null;
    }
    if (parts.length == 3) {
      final outer = def.recordFields[parts[0]];
      final inner = def.recordFields[parts[1]];
      if (outer == null || inner == null) return null;
      if (!outer.any((f) => f.$1 == parts[1])) return null;
      for (final (fn, ft, _) in inner) {
        if (fn == parts[2]) return ft;
      }
      return null;
    }
    return null;
  }

  static bool _isAllowedDefSubstValue(_Def def, X v) {
    final p = v is Param ? v : (v is Then && v.suffix == '!' && v.target is Param ? v.target as Param : null);
    if (p == null) return false;
    if (_defParamPathType(def, p.name) == null) return false;
    if (p.name.contains('.')) {
      final root = p.name.split('.').first;
      final fields = def.recordFields[root];
      const styleTypes = {'Color', 'TextStyle', 'EdgeInsets', 'BoxDecoration', 'Decoration'};
      if (fields != null && fields.isNotEmpty && fields.every((f) => styleTypes.contains(f.$2))) {
        return false;
      }
    }
    return true;
  }

  /// Resolves a simple or dotted record parameter path (`title`, `data.title`,
  /// `data.tone.color`) against a call site's [callNamed] argument map.
  static X? _resolveDefParamPath(Emitter e, Map<String, X> callNamed, String path) {
    if (!path.contains('.')) return callNamed[path];
    final parts = path.split('.');
    X? cur = callNamed[parts[0]];
    if (cur == null) return null;
    for (var i = 1; i < parts.length; i++) {
      final field = parts[i];
      if (cur is RecordX) {
        X? found;
        for (final (k, v) in cur.fields) {
          if (k == field) {
            found = v;
            break;
          }
        }
        if (found == null) return null;
        cur = found;
      } else if (cur is Lit) {
        RecordX? toneRec;
        for (final (nm, rec) in e._toneDecls) {
          if (nm == cur.code) {
            toneRec = rec;
            break;
          }
        }
        if (toneRec == null) return null;
        X? found;
        for (final (k, v) in toneRec.fields) {
          if (k == field) {
            found = v;
            break;
          }
        }
        if (found == null) return null;
        cur = found;
      } else if (cur is Param) {
        cur = Param('${cur.name}.$field');
      } else {
        return null;
      }
    }
    return cur;
  }

  /// Walks [root] into a strict cross-screen canonical structural signature
  /// [sig] and typed [leaves], normalizing screen-local `_svgN` identifiers to
  /// their raw SVG markup, resolving `enclosingDef.subst` / [customSubst] entries
  /// to typed slots with `existingParam`, and lifting caller-owned [liftedSlots]
  /// (`Widget` / `Widget?` / `List<Widget>`).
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
    Map<X, X>? customSubst,
    Map<X, ({String slot, bool nullable, bool isList})> liftedSlots = const {},
  }) {
    final prevWalkLen = e._walkIn.length;
    var inDynamicStyle = false;
    var darkSide = false;
    var ok = true;
    final activeSubst = customSubst ?? enclosingDef?.subst;

    String? existingParamOf(X node) {
      if (activeSubst == null) return null;
      final s = activeSubst[node];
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
      final exType = (ex != null && enclosingDef != null) ? _defParamPathType(enclosingDef, ex) : null;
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
      if (liftedSlots[x] case final slotMeta?) {
        final slotType = slotMeta.isList
            ? 'List<Widget>'
            : (slotMeta.nullable ? 'Widget?' : 'Widget');
        final slotKey = 'slot:${_crossOracleKey(e, x, svgMap: svgMap, inSharedContext: false)}';
        addLeaf(x, slotKey, slotType, slotMeta.slot);
        return;
      }
      final exParam = existingParamOf(x);
      if (exParam != null && enclosingDef != null) {
        final pType = _defParamPathType(enclosingDef, exParam);
        if (pType == 'Widget' || pType == 'Widget?' || pType == 'List<Widget>' || pType == 'VoidCallback?') {
          final roleName = exParam.contains('.') ? exParam.split('.').last : (enclosingDef.roles[exParam] ?? exParam);
          addLeaf(x, 'PARAM:$exParam', pType!, roleName, overrideParam: exParam);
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
          } else if (double.tryParse(c) != null &&
              (Emitter._numericLeafRoleMap.containsKey(curCtx) || _extraCrossNumericRoleMap.containsKey(curCtx))) {
            addLeaf(
              l,
              c,
              'double',
              Emitter._numericLeafRoleMap[curCtx] ?? _extraCrossNumericRoleMap[curCtx]!,
              overrideParam: exParam,
            );
          } else if (c == 'EdgeInsets.zero' && Emitter._insetLeafCtx.contains(curCtx)) {
            addLeaf(
              l,
              '‹0,0,0,0›',
              'EdgeInsets',
              curCtx.endsWith('.margin') ? 'margin' : 'padding',
              overrideParam: exParam,
            );
          } else if (curCtx.startsWith('RecordX.') && svgMap.containsKey(c)) {
            addLeaf(l, 'svg:${svgMap[c]!}', 'String', curCtx.substring(8), overrideParam: exParam);
          } else if (curCtx.startsWith('RecordX.') && c.startsWith("'")) {
            addLeaf(l, c, 'String', curCtx.substring(8), overrideParam: exParam);
          } else if (curCtx.startsWith('RecordX.') && (c == 'true' || c == 'false')) {
            addLeaf(l, c, 'bool', curCtx.substring(8), overrideParam: exParam);
          } else if (curCtx.startsWith('RecordX.') && double.tryParse(c) != null) {
            addLeaf(l, c, 'double', curCtx.substring(8), overrideParam: exParam);
          } else if (curCtx.startsWith('RecordX.') && c == 'EdgeInsets.zero') {
            addLeaf(l, '‹0,0,0,0›', 'EdgeInsets', curCtx.substring(8), overrideParam: exParam);
          } else if (expectedBase == 'String' && c.startsWith("'")) {
            addLeaf(l, c, 'String', expectedCalleeRole ?? 'text', overrideParam: exParam);
          } else if (expectedBase == 'double' && double.tryParse(c) != null) {
            addLeaf(l, c, 'double', expectedCalleeRole ?? 'value', overrideParam: exParam);
          } else if (expectedBase == 'bool' && (c == 'true' || c == 'false')) {
            addLeaf(l, c, 'bool', expectedCalleeRole ?? 'flag', overrideParam: exParam);
          } else if (expectedBase == 'EdgeInsets' && c == 'EdgeInsets.zero') {
            addLeaf(l, '‹0,0,0,0›', 'EdgeInsets', expectedCalleeRole ?? 'padding', overrideParam: exParam);
          } else if (exParam != null && (c == 'true' || c == 'false')) {
            addLeaf(l, c, 'bool', expectedCalleeRole ?? 'flag', overrideParam: exParam);
          } else if (exParam != null && c.startsWith("'")) {
            addLeaf(l, c, 'String', expectedCalleeRole ?? 'text', overrideParam: exParam);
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
          } else if (t.kind == 'd' && exParam != null) {
            final isBox = t.value is Call && (t.value as Call).name == 'BoxDecoration';
            addLeaf(
              t,
              t.key,
              isBox ? 'BoxDecoration' : 'Decoration',
              expectedCalleeRole ?? 'decoration',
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
          final exType = enclosingDef == null ? null : _defParamPathType(enclosingDef, p.name);
          if (exType != null) {
            final roleName = p.name.contains('.')
                ? p.name.split('.').last
                : (enclosingDef!.roles[p.name] ?? p.name);
            addLeaf(p, 'PARAM:${p.name}', exType, roleName, overrideParam: p.name);
          } else {
            sig.write('P(${p.name})');
          }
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
            walk(v, 'RecordX.$k');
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

    final explicitCompGroup = first.componentName != null && group.every((c) => c.componentName == first.componentName);
    final paramLimit = explicitCompGroup ? _maxJsxCompParams : _maxExtractedParams;

    // If > paramLimit differing params and some are Color/TextStyle, split by look and
    // try promoting each cohesive cross-screen subgroup.
    if (distinctSeries.length > paramLimit) {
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
    if (!explicitCompGroup &&
        group.every((c) => c.def != null) &&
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

    // Substantial threshold: avoid extracting tiny anonymous widgets across screens,
    // while allowing authored JSX shell/button components with slots/callbacks.
    var totalCallSites = 0;
    for (final c in group) {
      totalCallSites += c.def != null ? (callCountsByDef[c.emitter]?[c.def!.name] ?? 1) : 1;
    }
    final hasSlotOrCb = differ.any((i) {
      final t = first.leaves[i].type;
      return t == 'Widget' || t == 'Widget?' || t == 'List<Widget>' || t == 'VoidCallback?';
    });
    if (!explicitCompGroup) {
      if (first.uiWidgets < 4 && !(first.uiWidgets >= 3 && totalCallSites >= 3)) return false;
      if ((totalCallSites - 1) * first.uiWidgets < 4) return false;
    } else if (first.uiWidgets < (hasSlotOrCb ? 1 : 2)) {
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
      final isWidgetSlot = leafType == 'Widget' || leafType == 'Widget?' || leafType == 'List<Widget>';
      String? chosen;
      // 1. Prefer a clean existing `_Def` parameter name (unwrapping record prefix
      //    like `data.title` -> `title`) when all `_Def` members agree.
      final exNames = {
        for (final c in group)
          if (c.leaves[i].existingParam case final ep?) ep.contains('.') ? ep.split('.').last : ep,
      };
      if (exNames.length == 1) {
        final ep = exNames.single;
        if (_isCleanParamName(
          ep,
          usedParams,
          first.emitter.tokens,
          isWidgetSlot: isWidgetSlot,
          isJsxExplicit: explicitCompGroup,
        )) {
          chosen = ep;
        }
      }
      // 2. For component-scoped callbacks, prefer the shared declared callback prop name.
      if (chosen == null && compCallbackIndices.contains(i)) {
        final tapRoles = {
          for (final c in group)
            if (c.leaves[i].x is Tap && ((c.leaves[i].x as Tap).role != 'onTap' || sharedDeclaredCbs.isEmpty))
              (c.leaves[i].x as Tap).role,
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
      var effLeafType = leafType;
      if (effLeafType == 'Widget?') {
        final anyNull = group.any((c) {
          final l = c.leaves[i];
          if (l.existingParam case final ep?) {
            final pt = c.def == null ? null : _defParamPathType(c.def!, ep);
            return pt != null && pt.endsWith('?');
          }
          return l.x is Lit && (l.x as Lit).code == 'null';
        });
        if (!anyNull) effLeafType = 'Widget';
      }
      paramOrder.add((name, effLeafType, i));
    }

    if (paramOrder.length > paramLimit) return false;
    // Reject promoting noisy anonymous fragments dominated by synthetic TextStyle slots.
    if (!explicitCompGroup && paramOrder.isNotEmpty) {
      final tsCount = paramOrder.where((p) => p.$2 == 'TextStyle' || p.$2 == 'TextStyle?').length;
      if (tsCount >= 2 && tsCount * 2 >= paramOrder.length) return false;
    }

    // Build proposed substitution on `first.body` (preserving `Param!` when an
    // optional slot was wrapped in `Cond('<slot> != null', ...)`) and normalize
    // any `paletteColorCall`.
    final subst = Map<X, X>.identity();
    var bodyWithConds = first.body;
    final firstSubst = first.bodySubst ?? first.def?.subst;
    for (final i in differ) {
      final newName = paramNamesByIdx[i]!;
      final prevSub = firstSubst?[first.leaves[i].x];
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
    final bodyWithParams = _rewriteParamSubstInBody(bodyWithConds, subst);
    final templateBody = _normalizePaletteCalls(bodyWithParams, subst, group);
    final proposedParams = [for (final (pName, pType, _) in paramOrder) (pName, pType)];
    if (_hasUndeclaredFreeParams(templateBody, subst, proposedParams)) return false;

    // EXPANSION ORACLE: verify bit-for-bit AST equivalence AND final lexical
    // bindings (catching loop/closure shadowing and shared-palette overrides)
    // for EVERY candidate across every participating screen before mutating ASTs.
    final ownerSvgMap = _svgByLocal[first.emitter]!;
    for (final c in group) {
      final localDefs = c.expandedPrivateDefs ? _statelessLocalDefsMap(c.emitter) : null;
      final argEnv = <String, String>{};
      for (final (pName, _, idx) in paramOrder) {
        final ex = c.leaves[idx].existingParam;
        final argNode = ex != null ? Param(ex) : c.leaves[idx].x;
        argEnv[pName] = _crossOracleKey(
          c.emitter,
          argNode,
          svgMap: _svgByLocal[c.emitter]!,
          localDefs: localDefs,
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
        templateSubst: c.bodySubst ?? c.def?.subst,
        localDefs: localDefs,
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
    final pubName = _claimCleanPublicName(explicitCompGroup ? first.componentName! : _pickPublicHint(group));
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
      isAuthoredJsx: explicitCompGroup,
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
    return (isWidgetSlot && (name == 'child' || name == 'children')) || !Emitter._reservedParams.contains(name);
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
      if (t == 'Widget' || t == 'Widget?' || t == 'List<Widget>' || t == 'VoidCallback?') continue;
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
      if (bySig.length < 2 || bySig.length > 6) continue;

      // Verify every `_Def` member supplies all required params at call sites.
      if (filtered.any((c) => c.def != null && !_allCallsHaveParams(c.emitter, c.def!))) {
        continue;
      }
      if (bySig.length == 2) {
        final [shapeA, shapeB] = bySig.values.toList();
        if (_tryUnifyNamedComponentPair(
          cn,
          shapeA,
          shapeB,
          touchedRefs,
          touchedDefs,
          mutatedEmitters,
        )) {
          promoted++;
          continue;
        }
      }
      if (_tryUnifyMultiShapeComponent(
        cn,
        bySig.values.toList(),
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
    final importedOffSlots = Map<X, ({String slot, bool nullable, bool isList})>.identity();
    X importOffSvgs(X root) {
      if (identical(repOff.emitter, ownerEmitter) && offSvgMap.isEmpty) {
        importedOffSlots.addAll(repOff.liftedSlots);
        return root;
      }
      X walk(X x) {
        final X out;
        switch (x) {
          case Lit l:
            final raw = offSvgMap[l.code];
            if (raw != null) {
              final id = ownerEmitter._svgs.putIfAbsent(raw, () => '_svg${ownerEmitter._svgs.length}');
              ownerSvgMap[id] = raw;
              out = Lit(id, k: l.k);
            } else {
              out = l;
            }
          case Ref r:
            if (r.call != null) {
              out = r;
            } else {
              final nb = walk(r.body);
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
            out = x.mapChildren(walk);
        }
        if (repOff.liftedSlots[x] case final sm?) {
          importedOffSlots[out] = sm;
        }
        return out;
      }

      return walk(root);
    }

    final expandedMemo = Expando<int>();
    final sizeOn = ownerEmitter._expanded(repOn.body, expandedMemo);
    final sizeOff = repOff.emitter._expanded(repOff.body, expandedMemo);
    if (sizeOn + sizeOff > 12000) return false;

    final importedOffBody = importOffSvgs(repOff.body);
    final mergedSlots = Map<X, ({String slot, bool nullable, bool isList})>.identity()
      ..addAll(repOn.liftedSlots)
      ..addAll(importedOffSlots);
    final shapeCache = <(X, String), String>{};
    final leavesCache = <(X, String), List<_CrossLeaf>>{};
    String crossShapeOf(
      Emitter em,
      X x,
      String ctx,
      Map<String, String> svgM,
      Set<String> cbs,
      Map<X, ({String slot, bool nullable, bool isList})> slots,
    ) {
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
          liftedSlots: slots,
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
      if (repOn.liftedSlots[onX] case final smOn?) {
        if (importedOffSlots[offX] case final smOff? when smOn.slot == smOff.slot && smOn.isList == smOff.isList) {
          return onX;
        }
      }
      final onS = crossShapeOf(ownerEmitter, onX, ctx, ownerSvgMap, repOn.declaredCallbacks, repOn.liftedSlots);
      final offS = crossShapeOf(repOff.emitter, offX, ctx, ownerSvgMap, repOff.declaredCallbacks, importedOffSlots);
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
              final sOn = crossShapeOf(ownerEmitter, onItem, ctx, ownerSvgMap, repOn.declaredCallbacks, repOn.liftedSlots);
              final sOff = crossShapeOf(repOff.emitter, offItem, ctx, ownerSvgMap, repOff.declaredCallbacks, importedOffSlots);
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
    final skipSlotRoots = Set<X>.identity()..addAll(mergedSlots.keys);
    // Verify united body is cross-screen safe (temporarily allowing `flagName` as a Cond guard).
    final dummyDef = _Def(compName, [(flagName, 'bool')], unitedBody, const {}, const {});
    if (!_isCrossScreenSafe(
      ownerEmitter,
      unitedBody,
      enclosingDef: dummyDef,
      svgMap: ownerSvgMap,
      forbiddenOuterBinders: const {},
      allowedCallbacks: allCbs,
      skipRoots: skipSlotRoots,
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
      liftedSlots: mergedSlots,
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
          final cSubst = cand.bodySubst ?? cand.def?.subst;
          final existingSub = cSubst?[actual];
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
          case (Cond ct, Cond ca) when ct.test == ca.test:
            return match(ct.item, ca.item);
          case (Fn ft, Fn fa) when ft.params == fa.params:
            return match(ft.body, fa.body);
          case (Then tt, Then ta) when tt.suffix == ta.suffix:
            return match(tt.target, ta.target);
          case (ForX ft, ForX fa)
              when ft.binder == fa.binder &&
                  ft.indexBinder == fa.indexBinder &&
                  ft.count == fa.count &&
                  ft.countExpr == fa.countExpr &&
                  (ft.data == null) == (fa.data == null):
            if (ft.data != null && !match(ft.data!, fa.data!)) return false;
            return match(ft.body, fa.body);
          case (RecordX rt, RecordX ra) when rt.fields.length == ra.fields.length:
            for (var i = 0; i < rt.fields.length; i++) {
              if (rt.fields[i].$1 != ra.fields[i].$1 || !match(rt.fields[i].$2, ra.fields[i].$2)) return false;
            }
            return true;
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
          if (v is Param) v.name.contains('.') ? v.name.split('.').last : v.name,
      };
      if (existingParamNames.length == 1 &&
          _isCleanParamName(
            existingParamNames.single,
            usedParams,
            ownerEmitter.tokens,
            isWidgetSlot: leaf.type == 'Widget' || leaf.type == 'Widget?' || leaf.type == 'List<Widget>',
            isJsxExplicit: true,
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
          (leaf.type == 'Widget' || leaf.type == 'Widget?' || leaf.type == 'List<Widget>') &&
          _isCleanParamName(leaf.role, usedParams, ownerEmitter.tokens, isWidgetSlot: true)) {
        chosen = leaf.role;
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
      final isWSlot = leaf.type == 'Widget' || leaf.type == 'Widget?' || leaf.type == 'List<Widget>';
      var name = chosen ?? leaf.role;
      if (!_isCleanParamName(name, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot)) {
        final base = name.replaceFirst(RegExp(r'\d+$'), '');
        if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(base)) {
          for (var s = 1; s <= 52; s++) {
            final cand = '$base${Emitter._alphaSuffix(s)}';
            if (_isCleanParamName(cand, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot)) {
              name = cand;
              break;
            }
          }
        }
      }
      if (!_isCleanParamName(name, usedParams, ownerEmitter.tokens, isWidgetSlot: isWSlot)) return false;
      var effLeafType = leaf.type;
      var needsBang = false;
      var sawNull = false;
      for (var j = 0; j < all.length; j++) {
        final val = candLeafVals[i]![j];
        final cDef = all[j].def;
        if (cDef != null && val is Param) {
          final pt = _defParamPathType(cDef, val.name);
          if (pt != null && pt.endsWith('?')) {
            sawNull = true;
            if (!effLeafType.endsWith('?')) {
              effLeafType = '$effLeafType?';
              needsBang = true;
            }
          }
        } else if (val is Lit && val.code == 'null') {
          sawNull = true;
          if (!effLeafType.endsWith('?')) {
            effLeafType = '$effLeafType?';
            needsBang = true;
          }
        }
      }
      if (effLeafType == 'Widget?' && !sawNull) {
        effLeafType = 'Widget';
      }
      usedParams.add(name);
      seriesParam[ser] = name;
      subst[leaf.x] = needsBang ? Then(Param(name), '!') : Param(name);
      params.add((name, effLeafType));
      paramSpecs.add((name: name, type: effLeafType, role: leaf.role, leafIdx: i, isFlag: false));
    }

    if (params.length > _maxJsxCompParams) return false;

    final bodyWithSels = selReplacements.isEmpty ? unitedBody : ownerEmitter._substCopy(unitedBody, selReplacements);
    final bodyWithParams = _rewriteParamSubstInBody(bodyWithSels, subst);
    final templateBody = _normalizePaletteCalls(bodyWithParams, subst, all);
    if (_hasUndeclaredFreeParams(templateBody, subst, params)) return false;

    // EXPANSION ORACLE: verify bit-for-bit AST equivalence on EVERY candidate
    // across EVERY participating screen before committing.
    for (var j = 0; j < all.length; j++) {
      final cand = all[j];
      final localDefs = cand.expandedPrivateDefs ? _statelessLocalDefsMap(cand.emitter) : null;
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
            localDefs: localDefs,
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
        templateSubst: cand.bodySubst ?? cand.def?.subst,
        localDefs: localDefs,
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
      isAuthoredJsx: true,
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
                if (_resolveDefParamPath(e, oldNamed, argX.name) case final resolved?) {
                  nextNamed[sp.name] = resolved;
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
    final dottedPaths = <String>{
      for (final v in def.subst.values)
        if (v is Param && v.name.contains('.'))
          v.name
        else if (v is Then && v.suffix == '!' && v.target is Param && (v.target as Param).name.contains('.'))
          (v.target as Param).name,
    };
    if (req.isEmpty && dottedPaths.isEmpty) return true;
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
          if (c.name == def.name) {
            if (req.any((p) => !c.named.containsKey(p))) {
              ok = false;
              return;
            }
            for (final path in dottedPaths) {
              if (_resolveDefParamPath(e, c.named, path) == null) {
                ok = false;
                return;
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
                if (_resolveDefParamPath(e, named, oldParam) case final resolved?) {
                  newNamed[pName] = resolved;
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

  static bool _isEnclosingParamComparison(String test, Set<String> paramNames) {
    final parts = test.contains(' || ') ? test.split(' || ') : test.split(' && ');
    if (parts.isEmpty) return false;
    for (final raw in parts) {
      final p = raw.trim();
      final eqIdx = p.indexOf(' == ');
      final neIdx = p.indexOf(' != ');
      final idx = eqIdx > 0 ? eqIdx : neIdx;
      if (idx <= 0) return false;
      final lhs = p.substring(0, idx).trim();
      if (!paramNames.contains(lhs)) return false;
    }
    return true;
  }

  static bool? _evalOracleCondTest(String test, Map<String, String> env) {
    final t = test.trim();
    if (t.contains(' || ')) {
      var anyTrue = false;
      for (final part in t.split(' || ')) {
        final v = _evalOracleCondTest(part, env);
        if (v == null) return null;
        if (v) anyTrue = true;
      }
      return anyTrue;
    }
    if (t.contains(' && ')) {
      var allTrue = true;
      for (final part in t.split(' && ')) {
        final v = _evalOracleCondTest(part, env);
        if (v == null) return null;
        if (!v) allTrue = false;
      }
      return allTrue;
    }
    if (t.endsWith(' != null')) {
      final pName = t.substring(0, t.length - 8);
      final v = env[pName];
      if (v == null || v.startsWith('P(') || v.startsWith('LOCAL(')) return null;
      return v != 'L(null)';
    }
    final eqIdx = t.indexOf(' == ');
    if (eqIdx > 0) {
      final lhs = t.substring(0, eqIdx).trim();
      final rhs = t.substring(eqIdx + 4).trim();
      final v = env[lhs];
      if (v == null || v.startsWith('P(') || v.startsWith('LOCAL(')) return null;
      return v == 'L($rhs)';
    }
    final neIdx = t.indexOf(' != ');
    if (neIdx > 0) {
      final lhs = t.substring(0, neIdx).trim();
      final rhs = t.substring(neIdx + 4).trim();
      final v = env[lhs];
      if (v == null || v.startsWith('P(') || v.startsWith('LOCAL(')) return null;
      return v != 'L($rhs)';
    }
    if (t.startsWith('!') && env.containsKey(t.substring(1))) {
      final v = env[t.substring(1)];
      if (v == 'L(true)') return false;
      if (v == 'L(false)') return true;
      return null;
    }
    if (env.containsKey(t)) {
      final v = env[t];
      if (v == 'L(true)') return true;
      if (v == 'L(false)') return false;
    }
    return null;
  }

  static bool? _evalOracleBoolExpr(X flag, Map<String, String> env) {
    if (flag is Then && flag.target is Param) {
      return _evalOracleCondTest('${(flag.target as Param).name}${flag.suffix}', env);
    }
    if (flag is Lit) {
      return _evalOracleCondTest(flag.code, env);
    }
    return null;
  }

  static String _normalizeOracleCondTest(String test, Map<String, String>? env) {
    if (env == null || env.isEmpty) return test;
    String? unwrapParam(String? v) =>
        (v != null && v.startsWith('P(') && v.endsWith(')')) ? v.substring(2, v.length - 1) : null;
    if (test.endsWith(' != null')) {
      final pName = test.substring(0, test.length - 8);
      if (unwrapParam(env[pName]) case final mapped?) return '$mapped != null';
    } else if (test.startsWith('!')) {
      final pName = test.substring(1);
      if (unwrapParam(env[pName]) case final mapped?) return '!$mapped';
    } else if (unwrapParam(env[test]) case final mapped?) {
      return mapped;
    }
    return test;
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
    Map<String, _Def>? localDefs,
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
          final fk = () {
            if (activeEnv != null) {
              final b = _evalOracleBoolExpr(s.flag, activeEnv);
              if (b != null) return 'L($b)';
            }
            return rec(s.flag);
          }();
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
          final pubDef = _oracleDefs[c.name];
          final localDef = (pubDef == null && !sharedCtx) ? (localDefs?[c.name]) : null;
          if ((pubDef ?? localDef) case final calleeDef?) {
            final isPub = pubDef != null;
            final calleeEnv = <String, String>{};
            for (final (pName, pType) in calleeDef.params) {
              final arg = c.named[pName];
              calleeEnv[pName] = arg == null ? (pType.endsWith('?') ? 'L(null)' : 'MISSING($pName)') : rec(arg);
            }
            if (!isPub && calleeDef.recordFields.isNotEmpty) {
              for (final v in calleeDef.subst.values) {
                final p = v is Param ? v : (v is Then && v.suffix == '!' && v.target is Param ? v.target as Param : null);
                if (p != null && p.name.contains('.')) {
                  final resolved = _resolveDefParamPath(e, c.named, p.name);
                  if (resolved != null) calleeEnv[p.name] = rec(resolved);
                }
              }
            }
            out = eval(
              calleeDef.body,
              activeSvg: isPub ? (_oracleSvgByLocal[c.name] ?? activeSvg) : activeSvg,
              sharedCtx: isPub,
              activeSubst: calleeDef.subst.isEmpty ? null : calleeDef.subst,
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
              if (v == 'L(null)' && (_nullableNamedDefaults[c.name]?.contains(e.key) ?? false)) continue;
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
            if (unwrappedNeutral == null &&
                c.name == 'LineBox' &&
                c.pos.isEmpty &&
                evalNamed.length == 2 &&
                evalNamed['keepWords'] == 'L(false)' &&
                evalNamed.containsKey('child')) {
              unwrappedNeutral = evalNamed['child'];
            }
            if (unwrappedNeutral != null) {
              out = unwrappedNeutral;
            } else {
              final effName = (c.name == 'Container' &&
                      c.pos.isEmpty &&
                      evalNamed.length == 2 &&
                      evalNamed.containsKey('padding') &&
                      evalNamed.containsKey('child'))
                  ? 'Padding'
                  : c.name;
              final keys = evalNamed.keys.toList()..sort();
              final named = [for (final k in keys) '$k:${evalNamed[k]}'].join(',');
              out = _RepeatLoops._compactDigest('C($effName|$pos|$named)');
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
              final condBool = _evalOracleCondTest(t, activeEnv);
              if (condBool == false) continue;
              if (condBool == true) {
                expandedItems.add(rec(item.item));
                continue;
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
          if (t.suffix == '!' && t.target is Param && activeEnv != null) {
            out = rec(t.target);
          } else {
            out = _RepeatLoops._compactDigest('Th(${rec(t.target)}${t.suffix})');
          }
        case Pick p:
          final coalesced = <(int, String)>[];
          for (final (bp, val) in p.runs) {
            final vk = rec(val);
            if (coalesced.isEmpty || coalesced.last.$2 != vk) {
              coalesced.add((bp, vk));
            }
          }
          out = coalesced.length == 1
              ? coalesced.single.$2
              : _RepeatLoops._compactDigest('Pk(${coalesced.map((r) => '${r.$1}:${r.$2}').join(',')})');
        case Cond c:
          final normTest = _normalizeOracleCondTest(c.test, activeEnv);
          out = _RepeatLoops._compactDigest('Cd($normTest:${rec(c.item)})');
        case ForX f:
          String dataK;
          if (f.data == null) {
            dataK = '';
          } else if (!sharedCtx && f.data is Lit) {
            final nm = (f.data! as Lit).code;
            final dd = e._dataDecls.where((d) => d.name == nm).firstOrNull;
            dataK = dd != null
                ? _RepeatLoops._compactDigest('A(${dd.items.map(rec).join(',')})')
                : rec(f.data!);
          } else {
            dataK = rec(f.data!);
          }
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
