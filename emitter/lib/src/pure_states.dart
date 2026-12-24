part of 'emitter.dart';

/// Structured specification of a CSS `@keyframes` animation on one element,
/// used by [_PureStates] to lower `context.keyframes(...)` into a standard
/// Flutter `StatefulWidget` (`SingleTickerProviderStateMixin` +
/// `AnimationController` + `TweenSequence`).
class _AnimSpec {
  const _AnimSpec({
    required this.animKey,
    required this.source,
    required this.ownerName,
    required this.ms,
    required this.delay,
    required this.iterations,
    required this.direction,
    required this.fill,
    required this.curve,
    required this.pausedAtRest,
    required this.pauseKeys,
    required this.resumeKeys,
  });

  final String animKey;
  final Node source;
  final String ownerName;
  final int ms;
  final int delay;
  final double iterations; // < 0 for infinite
  final String direction; // normal, reverse, alternate, alternate-reverse
  final String fill; // none, forwards, backwards, both
  final String curve;
  final bool pausedAtRest;
  final List<String> pauseKeys;
  final List<String> resumeKeys;
}

/// Deferred definition of a per-element `@keyframes` [StatefulWidget], rendered
/// inside [Emitter._renderBody] once `ScreenVars` and `_StyleSheet` are active.
class _AnimWidgetDef {
  _AnimWidgetDef({
    required this.cls,
    required this.stateCls,
    required this.spec,
    required this.hasDynamicPause,
    required this.hasChild,
    required this.builderBody,
    required this.tracks,
    this.usesBuilder = false,
  });

  final String cls;
  final String stateCls;
  final _AnimSpec spec;
  final Set<Node> sources = {};
  final bool hasDynamicPause;
  final bool hasChild;
  final bool usesBuilder;
  bool hasDurationParam = false;
  bool hasDelayParam = false;
  X builderBody;
  final List<({String field, List<double> offsets, List<X> values, List<String> curves, X base})> tracks;
}

/// A typed reactive state slot managed by [_PureStates] when eliminating
/// `CssStates` / `StateOwner` / `StateToggle` from non-keyed Flutter output.
class _PureStateSlot {
  _PureStateSlot({
    required this.fieldName,
    required this.isGroup,
    required this.initialInt,
    required this.initialBool,
    this.toggleOff = false,
    this.isAutoPopover = false,
    this.isEscapeDialog = false,
    this.ownerName,
  });

  final String fieldName;
  final bool isGroup;
  final int initialInt;
  final bool initialBool;
  final bool toggleOff;
  final bool isAutoPopover;
  final bool isEscapeDialog;
  final String? ownerName;
}

/// Complete elimination of `CssStates`, `StateOwner`, `StateToggle`, `CssState`,
/// `context.state*`, `context.isOn`, and `context.keyframes` for normal (non-`--keys`)
/// emitted Flutter screens.
///
/// Runs after [_LocalStatefulWidgets] so self-contained local components keep
/// their minimal `StatefulWidget` + `setState` form. Everything remaining is
/// lowered cleanly to standard Flutter APIs:
/// - CSS `:target` / `:target-within` -> `HtmlRequestScope.fragmentOf(context)`
/// - CSS `@keyframes` & `animation-play-state` -> per-element `StatefulWidget`
///   with `SingleTickerProviderStateMixin` + `AnimationController` + `TweenSequence`
/// - Self-contained unowned toggles inside a `_Def` -> local `bool` field on that `_Def`
/// - Root-only or cross-widget states -> typed `ValueNotifier<bool>` /
///   `ValueNotifier<int>` fields (on `<Screen>` state or a per-screen
///   `InheritedWidget` controller), read at minimal widgets via `ListenableBuilder`,
///   mutated via `MouseRegion`/`Listener`/`Focus`/`GestureDetector`, with
///   `TapRegion` + `CallbackShortcuts(Escape)` for `popover` light-dismiss and
///   standard Flutter implicit animations (`AnimatedContainer`, etc.) for transitions.
extension _PureStates on Emitter {
  static const _nonWrapWidgets = {
    // Non-widget value/span/inline-node constructors
    'InlineBox',
    'InlineAtom',
    'InlineText',
    'InlineBreak',
    'TextSpan',
    'WidgetSpan',
    'BoxDecoration',
    'ShapeDecoration',
    'TextStyle',
    'EdgeInsets.all',
    'EdgeInsets.only',
    'EdgeInsets.symmetric',
    'EdgeInsets.fromLTRB',
    'EdgeInsetsDirectional.only',
    'EdgeInsetsDirectional.fromSTEB',
    'Border',
    'Border.all',
    'Border.fromBorderSide',
    'BorderSide',
    'BorderRadius.all',
    'BorderRadius.only',
    'BorderRadius.circular',
    'Radius.circular',
    'Radius.elliptical',
    'BoxShadow',
    'Shadow',
    'Offset',
    'Size',
    'Rect.fromLTWH',
    'Matrix4.identity',
    'Matrix4.translationValues',
    'Matrix4.diagonal3Values',
    'Matrix4.rotationZ',
    'Color',
    'ColorFilter.mode',
    'ColorFilter.matrix',
    'LinearGradient',
    'RadialGradient',
    'SweepGradient',
    'GradientRotation',
    'GradientBand',
    'GradientOval',
    'GradientStripe',
    'FaceMetrics',
    'InlineFont',
    'VerticalAlign.length',
    'DecorationImage',
    'SvgTheme',
    'TableRow',
    'HtmlRequest.link',
    'HtmlRequest.form',
    'HtmlRequest',
    'Key',
    'ValueKey',
    '_Sk',
    'Cubic',
    'Duration',
    // Non-widget css_box / Flutter decorations, clippers, borders, table widths, tweens
    'AutoEdges',
    'OuterShadow',
    'InnerShadow',
    'PolygonClip',
    'InsetClip',
    'RoundInsetClip',
    'ClipPoint',
    'DashedBorder',
    'DashedBorder.fromBorderSide',
    'FixedColumnWidth',
    'FractionColumnWidth',
    'IntrinsicColumnWidth',
    'LengthStopsGradient',
    'LengthStopsRadialGradient',
    'Listenable.merge',
    'SnappedBackground',
    'TextDecoration.combine',
    'GradientAngle',
    'GradientAngle.toward',
    'GradientStripe.toward',
    'Tween',
    'ColorTween',
    'TextStyleTween',
    // ParentDataWidgets / table wrappers that must remain direct children of their layout parent
    'Expanded',
    'Flexible',
    'Positioned',
    'Positioned.fill',
    'FlexCell',
    'TrackCell',
    'FloatSlot',
    'Lifted',
    'Sticky',
    'TableShift',
    'TableSlot',
    'TableBand',
  };

  static bool _isWrapSafeWidget(Call c, Set<String> defNames) {
    if (c.name == darkScheme ||
        c.name == paletteColorCall ||
        c.name.startsWith('context.') ||
        c.name.startsWith('CssStates.') ||
        c.name.startsWith('HtmlRequestScope.') ||
        c.name.startsWith('styles.') ||
        c.name.startsWith('pictures') ||
        c.name.startsWith('math.') ||
        c.name.startsWith('ImageFilter.') ||
        c.name.contains('.of') ||
        c.name.contains('(')) {
      return false;
    }
    if (_nonWrapWidgets.contains(c.name) || RegExp(r'^_Sk\d*$').hasMatch(c.name)) return false;
    if (defNames.contains(c.name)) return true;
    // Standard Flutter / css_box widgets start with an uppercase identifier.
    if (c.name.isEmpty) return false;
    final first = c.name.codeUnitAt(0);
    if (first < 65 || first > 90) return false;
    // Exclude static factory value constructors that are not widgets.
    if (c.name.startsWith('Alignment') ||
        c.name.startsWith('AutoEdges') ||
        c.name.startsWith('Border') ||
        c.name.startsWith('Box') ||
        c.name.startsWith('ClipPoint') ||
        c.name.startsWith('Color') ||
        c.name.startsWith('ConstantTween') ||
        c.name.startsWith('Cubic') ||
        c.name.startsWith('Curves.') ||
        c.name.startsWith('CurveTween') ||
        c.name.startsWith('DashedBorder') ||
        c.name.startsWith('DecorationImage') ||
        c.name.startsWith('Duration') ||
        c.name.startsWith('EdgeInsets') ||
        c.name.startsWith('FaceMetrics') ||
        c.name.startsWith('FixedColumnWidth') ||
        c.name.startsWith('FlexColumnWidth') ||
        c.name.startsWith('FocusNode') ||
        c.name.startsWith('Font') ||
        c.name.startsWith('FractionColumnWidth') ||
        c.name.startsWith('Gradient') ||
        c.name == 'HtmlRequest' ||
        c.name.startsWith('HtmlRequest.') ||
        c.name.startsWith('ImageProvider') ||
        c.name.startsWith('AssetImage') ||
        c.name.startsWith('MemoryImage') ||
        c.name.startsWith('NetworkImage') ||
        c.name.startsWith('InlineAtom') ||
        c.name.startsWith('InlineBox') ||
        c.name.startsWith('InlineBreak') ||
        c.name.startsWith('InlineFont') ||
        c.name.startsWith('InlineText') ||
        c.name.startsWith('InnerShadow') ||
        c.name.startsWith('InsetClip') ||
        c.name.startsWith('IntrinsicColumnWidth') ||
        c.name == 'Key' ||
        c.name.startsWith('LayeredDecoration') ||
        c.name.startsWith('LengthStops') ||
        c.name.startsWith('LinearGradient') ||
        c.name == 'Listenable' ||
        c.name.startsWith('Listenable.') ||
        c.name.startsWith('Matrix4') ||
        c.name.startsWith('MiteredBorder') ||
        c.name.startsWith('Offset') ||
        c.name.startsWith('OuterShadow') ||
        c.name.startsWith('PolygonClip') ||
        c.name.startsWith('RadialGradient') ||
        c.name.startsWith('Radius') ||
        c.name.startsWith('Rect') ||
        c.name.startsWith('RoundInsetClip') ||
        c.name.startsWith('Shadow') ||
        c.name.startsWith('ShapeDecoration') ||
        c.name.startsWith('SingleActivator') ||
        c.name.startsWith('Size') ||
        c.name.startsWith('StrutStyle') ||
        c.name.startsWith('SvgTheme') ||
        c.name.startsWith('SweepGradient') ||
        c.name.startsWith('TableRow') ||
        c.name.startsWith('TextDecoration') ||
        c.name.startsWith('TextSpan') ||
        c.name.startsWith('TextStyle') ||
        c.name.startsWith('TrackSize') ||
        (c.name.startsWith('Tween') && !c.name.startsWith('TweenAnimationBuilder')) ||
        c.name.startsWith('ValueKey') ||
        c.name.startsWith('ValueNotifier') ||
        c.name.startsWith('WidgetSpan')) {
      return false;
    }
    return true;
  }

  /// Main entry point: removes 100% of remaining `CssStates` machinery from
  /// non-keyed screens.
  void _eliminateCssStates() {
    if (!options.states || options.keys || options.referenceOnly) return;
    if (!_usesStates && _motion.isEmpty && _anims.isEmpty && _stateGroups.isEmpty) return;

    // 0. Distribute `context.state(base, Sel(cond, MapX_a, MapX_b))` into
    //    `Sel(cond, context.state(base, MapX_a), context.state(base, MapX_b))`
    //    so all downstream MapX-based lowering passes handle anti-unified
    //    state maps cleanly (preventing orphaned `context.state` / timing refs).
    X distributeSelStateMaps(X x) {
      X pushSel(Call c, X mapExpr) {
        if (mapExpr is Sel) {
          return Sel(
            mapExpr.attr,
            distributeSelStateMaps(mapExpr.flag),
            pushSel(c, mapExpr.on),
            pushSel(c, mapExpr.off),
            renames: mapExpr.renames,
            otherOn: mapExpr.otherOn,
          );
        }
        return Call(
          c.name,
          pos: [
            for (var i = 0; i < c.pos.length - 1; i++) distributeSelStateMaps(c.pos[i]),
            distributeSelStateMaps(mapExpr),
          ],
          named: {for (final e in c.named.entries) e.key: distributeSelStateMaps(e.value)},
          ctorConst: c.ctorConst,
        )..why = c.why;
      }

      switch (x) {
        case Sel s:
          return Sel(
            s.attr,
            distributeSelStateMaps(s.flag),
            distributeSelStateMaps(s.on),
            distributeSelStateMaps(s.off),
            renames: s.renames,
            otherOn: s.otherOn,
          );
        case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
            c.pos.length >= 2 &&
            c.pos.last is Sel:
          return pushSel(c, c.pos.last);
        case Call c:
          for (var i = 0; i < c.pos.length; i++) {
            c.pos[i] = distributeSelStateMaps(c.pos[i]);
          }
          for (final k in c.named.keys.toList()) {
            c.named[k] = distributeSelStateMaps(c.named[k]!);
          }
          return c;
        case MapX m:
          for (var i = 0; i < m.items.length; i++) {
            m.items[i] = distributeSelStateMaps(m.items[i]);
          }
          return m;
        case ListX l:
          for (var i = 0; i < l.items.length; i++) {
            l.items[i] = distributeSelStateMaps(l.items[i]);
          }
          return l;
        case Named nm:
          return Named(nm.name, distributeSelStateMaps(nm.inner));
        case Ref r:
          if (r.call != null) {
            r.call = distributeSelStateMaps(r.call!) as Call;
          } else {
            r.body = distributeSelStateMaps(r.body);
          }
          return r;
        case Fn f:
          return Fn(f.params, distributeSelStateMaps(f.body));
        case Then t:
          return Then(distributeSelStateMaps(t.target), t.suffix);
        case Pick p:
          return Pick([for (final (w, v) in p.runs) (w, distributeSelStateMaps(v))], p.tokens);
        case Cond c:
          return c.withItem(distributeSelStateMaps(c.item));
        case ForX f:
          return f.withParts(f.data == null ? null : distributeSelStateMaps(f.data!), distributeSelStateMaps(f.body));
        case RecordX r:
          return RecordX([for (final (k, v) in r.fields) (k, distributeSelStateMaps(v))]);
        default:
          return x;
      }
    }

    if (_tree != null) _tree = distributeSelStateMaps(_tree!);
    for (final d in _defs) {
      d.body = distributeSelStateMaps(d.body);
    }

    // 1. Build element metadata maps for `:target`, `:target-within`, and `popover`.
    final targetDomIdByOwner = <String, String>{};
    final targetWithinDomIdsByOwner = <String, Set<String>>{};
    final autoPopoverOwners = _autoPopoverOwners;
    final escapeDialogOwners = _escapeDialogOwners;
    final ownerInitialChecked = <String, bool>{};
    final ownerInitialOpen = <String, bool>{};
    final ownerInitialPopover = <String, bool>{};

    for (final e in _elements) {
      if (e.id == null) continue;
      final owner = _so(e.id!);
      final domId = e.attrs['id']?.trim();
      if (domId != null && domId.isNotEmpty) {
        targetDomIdByOwner[owner] = domId;
        for (var p = e.parent; p != null; p = p.parent) {
          if (p.id != null) {
            targetWithinDomIdsByOwner.putIfAbsent(_so(p.id!), () => <String>{}).add(domId);
          }
        }
      }
      if (e.tag == 'input') {
        ownerInitialChecked[owner] = e.control?['checked'] == true || e.attrs.containsKey('checked');
      }
      if (e.tag == 'details' || e.tag == 'dialog') {
        ownerInitialOpen[owner] = e.attrs.containsKey('open');
      }
      if (e.attrs.containsKey('popover')) {
        ownerInitialPopover[owner] = false;
      }
    }

    // 2. Capture transition timings from `_motion` before clearing it.
    final aliasToCode = {for (final e in _timingNames.entries) e.value: e.key};
    final motionByEl = <String, Map<String, _SimpleTiming>>{};
    for (final e in _motion.entries) {
      final elName = _so(e.key);
      final map = motionByEl[elName] = {};
      for (final me in e.value.entries) {
        final sk = _sk(me.key);
        final timing = _LocalStatefulWidgets._parseSimpleTiming(Lit(_bandTiming(me.value)), aliasToCode);
        if (timing != null && !timing.isInstant) {
          map[sk] = timing;
          final short = Emitter._motionKey(elName, sk);
          if (short != sk) map[short] = timing;
        }
      }
    }

    // 3. Lower self-contained unowned toggles inside a `_Def` (e.g. a switch
    //    inside a hidden tab panel like `_Tabs` where the `<input>` was suppressed
    //    and `<label>` holds `StateToggle(toggle: 'swIn:checked')`).
    _lowerDefSelfContainedToggles(motionByEl, aliasToCode);

    // 4. Collect any state keys read by `@keyframes` `animation-play-state`
    //    before lowering state owners & reads, then run Phase 4 (keyframe
    //    `StatefulWidget` extraction) AFTER all `StateOwner`/`context.state*`
    //    nodes have been eliminated so extracted animation widgets are 100% pure.
    final animPauseStateReads = <String>{
      for (final spec in _animSpecs.values) ...[
        for (final pk in spec.pauseKeys) _sk(pk),
        for (final rk in spec.resumeKeys) _sk(rk),
      ],
    };

    // 5. Strip redundant `CssStates.activate(context, '<owner>:target', ...)` from
    //    `HtmlLink.onTap` since `HtmlRequestScope` already updates `fragmentOf`.
    final targetGroups = <String>{};
    for (final e in _stateGroups.entries) {
      if (e.value.every((s) => s.endsWith(':target'))) targetGroups.add(e.key);
    }
    for (final g in targetGroups) {
      _stateGroups.remove(g);
    }

    // 5b. Inter-`_Def` ambient `StateOwner` propagation:
    //     When an anonymous (or ancestor) `StateOwner` in one `_Def` (or root)
    //     calls child `_Def`s whose bodies read bare ambient states (`:hover`,
    //     `:focus-visible`, `:active`, etc.), propagate those required atoms up
    //     the call graph and pass clean typed `bool` parameters (`hovered`,
    //     `pressed`, `focusVisible`, ...) down through the intermediate `_Def`s.
    final defByName = <String, _Def>{for (final d in _defs) d.name: d};
    final directFreeAtoms = <_Def, Set<String>>{};
    final freeChildCalls = <_Def, Set<_Def>>{};
    final ownedChildCalls = <(_Def, Set<String>)>[];
    final directScopedSignals = <_Def, Set<String>>{};
    final freeToggleChildCalls = <_Def, Set<_Def>>{};
    final freeGroupChildCalls = <_Def, Set<_Def>>{};
    final ownedScopedCalls = <(_Def, Set<String>)>[];

    String stripNotEarly(String atom) =>
        atom.startsWith('not(:') && atom.endsWith(')') ? atom.substring(5, atom.length - 1) : atom;

    Set<String> producedByStateOwner(Call c) => <String>{
      if (c.named['hover'] != null) 'hover',
      if (c.named['press'] != null) 'active',
      if (c.named['focus'] != null) ...const ['focus', 'focus-visible', 'focus-within'],
      if (c.named['within'] != null) 'focus-within',
    };

    void scanAmbient(X root, {required _Def? curDef, required Map<X, X> defSubst}) {
      final seen = Map<X, Set<int>>.identity();
      final ownDirect = curDef == null ? null : (directFreeAtoms[curDef] = <String>{});
      final ownChildren = curDef == null ? null : (freeChildCalls[curDef] = <_Def>{});
      final ownScoped = curDef == null ? null : (directScopedSignals[curDef] = <String>{});
      final ownToggleChildren = curDef == null ? null : (freeToggleChildCalls[curDef] = <_Def>{});
      final ownGroupChildren = curDef == null ? null : (freeGroupChildCalls[curDef] = <_Def>{});

      void recordFreeKey(String key, bool insideOwner, bool insideToggle, bool insideGroup) {
        for (final part in key.split(' ')) {
          if (part.startsWith(':')) {
            if (!insideOwner && ownDirect != null) {
              for (final a in cssStateAtoms(part.substring(1))) {
                final base = stripNotEarly(a);
                if (base == 'target' || base == 'target-within') continue;
                ownDirect.add(base);
              }
            }
          } else if (part.startsWith('~toggle:')) {
            if (!insideToggle) ownScoped?.add('~toggleRead');
          } else if (part.startsWith('~group:')) {
            if (!insideGroup) ownScoped?.add('~groupRead');
          }
        }
      }

      void go(X x, Set<String>? activeOwnerAtoms, bool insideToggle, bool insideGroup) {
        if (defSubst.containsKey(x)) return;
        final insideOwner = activeOwnerAtoms != null;
        final mask = (insideOwner ? 1 : 0) | (insideToggle ? 2 : 0) | (insideGroup ? 4 : 0);
        if (!(seen[x] ??= <int>{}).add(mask)) return;
        switch (x) {
          case Ref r:
            go(r.call ?? r.body, activeOwnerAtoms, insideToggle, insideGroup);
          case Sel s:
            go(s.flag, activeOwnerAtoms, insideToggle, insideGroup);
            go(s.on, activeOwnerAtoms, insideToggle, insideGroup);
            go(s.off, activeOwnerAtoms, insideToggle, insideGroup);
          case Call c when c.name == 'StateOwner':
            final inner = c.named['child'] ?? (c.named['builder'] is Fn ? (c.named['builder']! as Fn).body : null);
            if (c.named.containsKey('localToggle')) {
              if (inner != null) go(inner, activeOwnerAtoms, true, insideGroup);
            } else if (c.named.containsKey('localGroup')) {
              if (inner != null) go(inner, activeOwnerAtoms, insideToggle, true);
            } else {
              final nextAtoms = producedByStateOwner(c);
              if (inner != null) go(inner, nextAtoms, insideToggle, insideGroup);
            }
          case Call c when c.name == 'StateToggle':
            void scanScopedToggle(X? toggleX) {
              if (toggleX is Sel) {
                scanScopedToggle(toggleX.on);
                scanScopedToggle(toggleX.off);
              } else if (toggleX is Lit && toggleX.code.length >= 2 && toggleX.code.startsWith("'")) {
                final raw = toggleX.code.substring(1, toggleX.code.length - 1);
                if (raw.startsWith('~toggle:') && !insideToggle) ownScoped?.add('~toggleWrite');
                if (raw.startsWith('~group:') && !insideGroup) ownScoped?.add('~groupWrite');
              }
            }
            scanScopedToggle(c.named['toggle']);
            for (final v in c.named.values) {
              go(v, activeOwnerAtoms, insideToggle, insideGroup);
            }
          case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
              c.pos.length >= 2 &&
              c.pos.last is MapX:
            for (final k in (c.pos.last as MapX).keys) {
              recordFreeKey(k, c.name == 'context.stateOf' ? true : insideOwner, insideToggle, insideGroup);
            }
            for (final p in c.pos) {
              go(p, activeOwnerAtoms, insideToggle, insideGroup);
            }
            for (final v in c.named.values) {
              go(v, activeOwnerAtoms, insideToggle, insideGroup);
            }
          case Call c:
            if (defByName[c.name] case final callee?) {
              if (insideOwner) {
                if (activeOwnerAtoms.isNotEmpty) ownedChildCalls.add((callee, activeOwnerAtoms));
              } else {
                ownChildren?.add(callee);
              }
              if (insideToggle) {
                ownedScopedCalls.add((callee, const {'~toggleRead', '~toggleWrite'}));
              } else {
                ownToggleChildren?.add(callee);
              }
              if (insideGroup) {
                ownedScopedCalls.add((callee, const {'~groupRead', '~groupWrite'}));
              } else {
                ownGroupChildren?.add(callee);
              }
            }
            for (final p in c.pos) {
              go(p, activeOwnerAtoms, insideToggle, insideGroup);
            }
            for (final v in c.named.values) {
              go(v, activeOwnerAtoms, insideToggle, insideGroup);
            }
          case MapX m:
            for (final i in m.items) {
              go(i, activeOwnerAtoms, insideToggle, insideGroup);
            }
          case TypedListX l:
            for (final i in l.items) {
              go(i, activeOwnerAtoms, insideToggle, insideGroup);
            }
          case ListX l:
            for (final i in l.items) {
              go(i, activeOwnerAtoms, insideToggle, insideGroup);
            }
          case Named nm:
            go(nm.inner, activeOwnerAtoms, insideToggle, insideGroup);
          case Fn f:
            go(f.body, activeOwnerAtoms, insideToggle, insideGroup);
          case Then t:
            go(t.target, activeOwnerAtoms, insideToggle, insideGroup);
          case Pick p:
            for (final (_, v) in p.runs) {
              go(v, activeOwnerAtoms, insideToggle, insideGroup);
            }
          case Cond c:
            for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
              recordFreeKey(m[1]!, insideOwner, insideToggle, insideGroup);
            }
            go(c.item, activeOwnerAtoms, insideToggle, insideGroup);
          case ForX f:
            if (f.data != null) go(f.data!, activeOwnerAtoms, insideToggle, insideGroup);
            go(f.body, activeOwnerAtoms, insideToggle, insideGroup);
          case RecordX r:
            for (final (_, v) in r.fields) {
              go(v, activeOwnerAtoms, insideToggle, insideGroup);
            }
          case Lit _ || Param _ || Tap _ || Tok _:
        }
      }

      go(root, null, false, false);
    }

    if (_tree != null) scanAmbient(_tree!, curDef: null, defSubst: const {});
    for (final d in _defs) {
      scanAmbient(d.body, curDef: d, defSubst: d.subst);
    }

    // Bottom-up propagation of required free ambient atoms & scoped toggle/group signals.
    final freeAtoms = <_Def, Set<String>>{
      for (final d in _defs) d: {...?directFreeAtoms[d]},
    };
    final freeScoped = <_Def, Set<String>>{
      for (final d in _defs) d: {...?directScopedSignals[d]},
    };
    var changedFree = true;
    while (changedFree) {
      changedFree = false;
      for (final d in _defs) {
        for (final child in freeChildCalls[d] ?? const <_Def>{}) {
          for (final a in freeAtoms[child]!) {
            if (freeAtoms[d]!.add(a)) changedFree = true;
          }
        }
        for (final child in freeToggleChildCalls[d] ?? const <_Def>{}) {
          for (final s in freeScoped[child]!) {
            if ((s == '~toggleRead' || s == '~toggleWrite') && freeScoped[d]!.add(s)) changedFree = true;
          }
        }
        for (final child in freeGroupChildCalls[d] ?? const <_Def>{}) {
          for (final s in freeScoped[child]!) {
            if ((s == '~groupRead' || s == '~groupWrite') && freeScoped[d]!.add(s)) changedFree = true;
          }
        }
      }
    }

    // Top-down propagation of atoms & scoped signals actually supplied by enclosing StateOwners.
    final suppliedAtoms = <_Def, Set<String>>{for (final d in _defs) d: <String>{}};
    for (final (callee, atoms) in ownedChildCalls) {
      suppliedAtoms[callee]!.addAll(atoms.intersection(freeAtoms[callee]!));
    }
    final suppliedScoped = <_Def, Set<String>>{for (final d in _defs) d: <String>{}};
    for (final (callee, sigs) in ownedScopedCalls) {
      suppliedScoped[callee]!.addAll(sigs.intersection(freeScoped[callee]!));
    }
    var changedSupplied = true;
    while (changedSupplied) {
      changedSupplied = false;
      for (final d in _defs) {
        final sup = suppliedAtoms[d]!;
        if (sup.isNotEmpty) {
          for (final child in freeChildCalls[d] ?? const <_Def>{}) {
            for (final a in sup.intersection(freeAtoms[child]!)) {
              if (suppliedAtoms[child]!.add(a)) changedSupplied = true;
            }
          }
        }
        final supSc = suppliedScoped[d]!;
        if (supSc.isNotEmpty) {
          for (final child in freeToggleChildCalls[d] ?? const <_Def>{}) {
            for (final s in supSc.intersection(freeScoped[child]!)) {
              if ((s == '~toggleRead' || s == '~toggleWrite') && suppliedScoped[child]!.add(s)) {
                changedSupplied = true;
              }
            }
          }
          for (final child in freeGroupChildCalls[d] ?? const <_Def>{}) {
            for (final s in supSc.intersection(freeScoped[child]!)) {
              if ((s == '~groupRead' || s == '~groupWrite') && suppliedScoped[child]!.add(s)) {
                changedSupplied = true;
              }
            }
          }
        }
      }
    }

    // Effective ambient atoms & scoped signals propagated into each `_Def`.
    final activeAmbientAtoms = <_Def, Set<String>>{
      for (final d in _defs) d: freeAtoms[d]!.intersection(suppliedAtoms[d]!),
    };
    final activeScopedSignals = <_Def, Set<String>>{
      for (final d in _defs) d: freeScoped[d]!.intersection(suppliedScoped[d]!),
    };

    // 5b. Disambiguate shadowed nested loop binders (e.g. nested `hostRepeat`
    //     loops with omitted `itemVar` both defaulting to `i`, or nested
    //     `ForX.repeat`) via capture-avoiding alpha-renaming so every enclosing
    //     loop index remains uniquely addressable inside inner loops.
    {
      final staticReserved = <String>{
        ...Emitter._reservedParams,
        'context',
        'widget',
        'key',
        'child',
        'value',
        'state',
        'setState',
        'build',
        '_',
      };
      void collectAllIds(X root, Map<X, X> defSubst) {
        final seenI = Set<X>.identity();
        final idRx = RegExp(r'\b[A-Za-z_][A-Za-z0-9_]*\b');
        void scanCode(String s) {
          for (final m in idRx.allMatches(s)) {
            staticReserved.add(m[0]!);
          }
        }

        void walk(X x) {
          if (defSubst.containsKey(x)) return;
          if (!seenI.add(x)) return;
          switch (x) {
            case Ref r:
              walk(r.call ?? r.body);
            case Sel s:
              walk(s.flag);
              walk(s.on);
              walk(s.off);
            case Call c:
              scanCode(c.name);
              c.pos.forEach(walk);
              c.named.values.forEach(walk);
            case MapX m:
              m.items.forEach(walk);
            case ListX l:
              l.items.forEach(walk);
            case Named nm:
              walk(nm.inner);
            case Fn f:
              scanCode(f.params);
              walk(f.body);
            case Then t:
              walk(t.target);
              scanCode(t.suffix);
            case Pick p:
              for (final (_, v) in p.runs) {
                walk(v);
              }
            case Cond c:
              scanCode(c.test);
              walk(c.item);
            case ForX f:
              final b = f.countExpr != null ? f.binder : (f.count != null ? 'i' : f.binder);
              if (b.isNotEmpty) staticReserved.add(b);
              if (f.indexBinder case final ib? when ib.isNotEmpty) staticReserved.add(ib);
              if (f.countExpr != null) scanCode(f.countExpr!);
              if (f.data != null) walk(f.data!);
              walk(f.body);
            case RecordX r:
              for (final (_, v) in r.fields) {
                walk(v);
              }
            case Lit l:
              scanCode(l.code);
            case Param p:
              scanCode(p.name);
            case Tap _ || Tok _:
          }
        }

        walk(root);
      }

      if (_tree != null) collectAllIds(_tree!, const {});
      for (final d in _defs) {
        for (final p in d.params) {
          staticReserved.add(p.$1);
        }
        collectAllIds(d.body, d.subst);
      }

      X renameFreeInSubtree(X root, String oldId, String newId, Map<X, X> defSubst, {required bool isIndexed}) {
        final memo = Map<X, X>.identity();
        X visit(X x) {
          if (defSubst.containsKey(x)) return x;
          if (memo[x] case final prev?) return prev;
          switch (x) {
            case Ref r:
              if (r.call != null) {
                final nc = visit(r.call!);
                if (identical(nc, r.call)) return memo[r] = r;
                return memo[r] = nc;
              }
              final nb = visit(r.body);
              if (identical(nb, r.body)) return memo[r] = r;
              return memo[r] = Ref(
                nb,
                hint: r.hint,
                forced: r.forced,
                name: r.name,
                id: r.id,
                extractable: r.extractable,
                pinned: r.pinned,
                paintBoundary: r.paintBoundary,
              );
            case Sel s:
              final non = visit(s.on);
              final noff = visit(s.off);
              final res = identical(non, s.on) && identical(noff, s.off)
                  ? s
                  : Sel(s.attr, s.flag, non, noff, renames: s.renames, otherOn: s.otherOn);
              return memo[s] = res;
            case Call c:
              var changed = false;
              var nextName = c.name;
              if (c.hostCall) {
                nextName = c.name.replaceAllMapped(
                  RegExp(r'\[\s*([a-zA-Z_]\w*)\s*\]'),
                  (m) => m[1] == oldId ? '[$newId]' : m[0]!,
                );
                if (oldId != 'context' &&
                    (nextName == oldId || nextName.startsWith('$oldId.') || nextName.startsWith('$oldId['))) {
                  nextName = '$newId${nextName.substring(oldId.length)}';
                }
                if (nextName != c.name) changed = true;
              }
              final pos = [
                for (final p in c.pos)
                  () {
                    if (c.hostCall && p is Lit && !p.hostExpr) return p;
                    final np = visit(p);
                    if (!identical(np, p)) changed = true;
                    return np;
                  }(),
              ];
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
                if (!identical(nv, e.value)) changed = true;
                named[e.key] = nv;
              }
              return memo[c] = changed
                  ? (Call(nextName, pos: pos, named: named, ctorConst: c.ctorConst, hostCall: c.hostCall)
                      ..why = c.why
                      ..sourceNode = c.sourceNode)
                  : c;
            case MapX m:
              var changed = false;
              final items = [
                for (final it in m.items)
                  () {
                    final ni = visit(it);
                    if (!identical(ni, it)) changed = true;
                    return ni;
                  }(),
              ];
              return memo[m] = changed ? MapX(m.keys, items) : m;
            case TypedListX l:
              var changed = false;
              final items = [
                for (final it in l.items)
                  () {
                    final ni = visit(it);
                    if (!identical(ni, it)) changed = true;
                    return ni;
                  }(),
              ];
              return memo[l] = changed ? TypedListX(l.elementType, items) : l;
            case ListX l:
              var changed = false;
              final items = [
                for (final it in l.items)
                  () {
                    final ni = visit(it);
                    if (!identical(ni, it)) changed = true;
                    return ni;
                  }(),
              ];
              return memo[l] = changed ? ListX(items) : l;
            case Named nm:
              final ni = visit(nm.inner);
              return memo[nm] = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
            case Fn f:
              final pNames = f.params
                  .split(',')
                  .map((p) => p.trim().split(' ').last.trim())
                  .where((p) => p.isNotEmpty)
                  .toSet();
              if (pNames.contains(oldId)) return memo[f] = f;
              final nb = visit(f.body);
              return memo[f] = identical(nb, f.body) ? f : Fn(f.params, nb);
            case Then t:
              final nt = visit(t.target);
              final ns = isIndexed ? t.suffix : renameDartSuffix(t.suffix, oldId, newId);
              return memo[t] = identical(nt, t.target) && ns == t.suffix ? t : Then(nt, ns);
            case Pick p:
              var changed = false;
              final runs = [
                for (final (bp, v) in p.runs)
                  () {
                    final nv = visit(v);
                    if (!identical(nv, v)) changed = true;
                    return (bp, nv);
                  }(),
              ];
              return memo[p] = changed ? Pick(runs, p.tokens) : p;
            case Cond c:
              final ni = visit(c.item);
              return memo[c] = identical(ni, c.item) ? c : c.withItem(ni);
            case ForX f:
              final nd = f.data == null ? null : visit(f.data!);
              final curB = f.countExpr != null ? f.binder : (f.count != null ? 'i' : f.binder);
              final shadows = curB == oldId || f.indexBinder == oldId;
              final nextCount = f.countExpr == null || shadows
                  ? f.countExpr
                  : renameDartExpression(f.countExpr!, oldId, newId);
              final nb = shadows ? f.body : visit(f.body);
              if (identical(nd, f.data) && nextCount == f.countExpr && identical(nb, f.body)) {
                return memo[f] = f;
              }
              return memo[f] = f.countExpr != null
                  ? ForX.indexed(f.binder, nextCount!, nb)
                  : f.count != null
                  ? ForX.repeat(f.count, nb)
                  : ForX(f.binder, nd, nb, indexBinder: f.indexBinder);
            case RecordX r:
              var changed = false;
              final fields = [
                for (final (k, v) in r.fields)
                  () {
                    final nv = visit(v);
                    if (!identical(nv, v)) changed = true;
                    return (k, nv);
                  }(),
              ];
              return memo[r] = changed ? RecordX(fields) : r;
            case Lit l:
              if (l.k || (isIndexed && !l.hostExpr)) return l;
              final nc = renameDartExpression(l.code, oldId, newId);
              return nc == l.code ? l : Lit(nc, k: false, hostExpr: l.hostExpr);
            case Param p:
              if (isIndexed) return p;
              if (p.name.startsWith('context.') || p.name.startsWith('styles.') || p.name.startsWith('tokens.')) {
                return p;
              }
              final nn = renameDartExpression(p.name, oldId, newId);
              return nn == p.name ? p : Param(nn);
            case Tap _ || Tok _:
              return x;
          }
        }

        return visit(root);
      }

      const reservedLoopBinders = <String>{
        'int',
        'bool',
        'double',
        'num',
        'String',
        'Object',
        'Set',
        'List',
        'Map',
        'Widget',
        'BuildContext',
        'Color',
        'Colors',
        'EdgeInsets',
        'TextStyle',
        'ValueNotifier',
        'Listenable',
        'ListenableBuilder',
        'FocusManager',
        'FocusHighlightMode',
        'Focus',
        'FocusNode',
        'Listener',
        'MouseRegion',
        'MouseCursor',
        'HitTestBehavior',
        'SystemMouseCursors',
        'Key',
        'ValueKey',
        '_Sk',
        'State',
        'StatefulWidget',
        'StatelessWidget',
        'Expando',
        'Future',
        'PointerEvent',
        'WidgetsBinding',
        'Container',
        'ColoredBox',
        'Text',
        'FlexLine',
        'FlexCell',
        'Tracks',
        'GridCell',
        'context',
        'width',
        'styles',
        'tokens',
        '_LocalNotifier',
        '_LocalHoverRegion',
        '_LocalPressRegion',
        '_SetHoverRegion',
        '_SetPressRegion',
        '_SetFocusRegion',
      };
      final initialLoopReserved = <String>{
        ...reservedLoopBinders,
        _skClassName,
        'MediaQuery',
        'box',
        'KeyedSubtree',
        'TableRow',
        'TableSlot',
        'TableBox',
        'TrackCell',
        for (final d in _defs) d.name,
      };

      X disambiguateLoops(X root, Map<X, X> defSubst) {
        X visit(X x, Set<String> active) {
          if (defSubst.containsKey(x)) return x;
          switch (x) {
            case Ref r:
              if (r.call != null) {
                final nc = visit(r.call!, active);
                return identical(nc, r.call) ? r : nc;
              }
              final nb = visit(r.body, active);
              if (identical(nb, r.body)) return r;
              return Ref(
                nb,
                hint: r.hint,
                forced: r.forced,
                name: r.name,
                id: r.id,
                extractable: r.extractable,
                pinned: r.pinned,
                paintBoundary: r.paintBoundary,
              );
            case Sel s:
              final nf = visit(s.flag, active);
              final non = visit(s.on, active);
              final noff = visit(s.off, active);
              return identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                  ? s
                  : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
            case Call c:
              var changed = false;
              final pos = [
                for (final p in c.pos)
                  () {
                    final np = visit(p, active);
                    if (!identical(np, p)) changed = true;
                    return np;
                  }(),
              ];
              final named = <String, X>{};
              for (final e in c.named.entries) {
                final nv = visit(e.value, active);
                if (!identical(nv, e.value)) changed = true;
                named[e.key] = nv;
              }
              return changed ? c.rebuild(pos: pos, named: named) : c;
            case MapX m:
              var changed = false;
              final items = [
                for (final it in m.items)
                  () {
                    final ni = visit(it, active);
                    if (!identical(ni, it)) changed = true;
                    return ni;
                  }(),
              ];
              return changed ? MapX(m.keys, items) : m;
            case TypedListX l:
              var changed = false;
              final items = [
                for (final it in l.items)
                  () {
                    final ni = visit(it, active);
                    if (!identical(ni, it)) changed = true;
                    return ni;
                  }(),
              ];
              return changed ? TypedListX(l.elementType, items) : l;
            case ListX l:
              var changed = false;
              final items = [
                for (final it in l.items)
                  () {
                    final ni = visit(it, active);
                    if (!identical(ni, it)) changed = true;
                    return ni;
                  }(),
              ];
              return changed ? ListX(items) : l;
            case Named nm:
              final ni = visit(nm.inner, active);
              return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
            case Fn f:
              final nb = visit(f.body, active);
              return identical(nb, f.body) ? f : Fn(f.params, nb);
            case Then t:
              final nt = visit(t.target, active);
              return identical(nt, t.target) ? t : Then(nt, t.suffix);
            case Pick p:
              var changed = false;
              final runs = [
                for (final (bp, v) in p.runs)
                  () {
                    final nv = visit(v, active);
                    if (!identical(nv, v)) changed = true;
                    return (bp, nv);
                  }(),
              ];
              return changed ? Pick(runs, p.tokens) : p;
            case Cond c:
              final ni = visit(c.item, active);
              return identical(ni, c.item) ? c : c.withItem(ni);
            case ForX f:
              final nd = f.data == null ? null : visit(f.data!, active);
              final curB = f.countExpr != null ? f.binder : (f.count != null ? 'i' : f.binder);
              final mustRename =
                  curB.isNotEmpty && (active.contains(curB) || (curB != '_' && curB.startsWith('_')));
              if (mustRename) {
                final stripped = curB.replaceFirst(RegExp(r'^[_$]+'), '').replaceAll(r'$', '');
                final firstCode = stripped.isEmpty ? 0 : stripped.codeUnitAt(0);
                final isAsciiLetter = (firstCode >= 65 && firstCode <= 90) || (firstCode >= 97 && firstCode <= 122);
                final rawBase = stripped.isEmpty
                    ? 'idx'
                    : isAsciiLetter
                    ? stripped
                    : 'idx$stripped';
                final baseB = rawBase.codeUnitAt(0) >= 65 && rawBase.codeUnitAt(0) <= 90
                    ? '${rawBase[0].toLowerCase()}${rawBase.substring(1)}'
                    : rawBase;
                final bodyCalleeWords = <String>{};
                final identRx = RegExp(r'\b[A-Za-z_]\w*\b');
                void collectCalleeWords(X node, Set<X> seen) {
                  if (!seen.add(node)) return;
                  switch (node) {
                    case Sel s:
                      collectCalleeWords(s.flag, seen);
                      collectCalleeWords(s.on, seen);
                      collectCalleeWords(s.off, seen);
                    case Call c:
                      for (final m in identRx.allMatches(c.name)) {
                        bodyCalleeWords.add(m[0]!);
                      }
                      for (final a in c.pos) {
                        collectCalleeWords(a, seen);
                      }
                      for (final v in c.named.values) {
                        collectCalleeWords(v, seen);
                      }
                    case Ref r:
                      collectCalleeWords(r.call ?? r.body, seen);
                    case ListX l:
                      for (final it in l.items) {
                        collectCalleeWords(it, seen);
                      }
                    case Pick p:
                      for (final (_, v) in p.runs) {
                        collectCalleeWords(v, seen);
                      }
                    case Cond c:
                      collectCalleeWords(c.item, seen);
                    case Named nm:
                      collectCalleeWords(nm.inner, seen);
                    case ForX fx:
                      if (fx.data case final d?) collectCalleeWords(d, seen);
                      collectCalleeWords(fx.body, seen);
                    case Fn fn:
                      collectCalleeWords(fn.body, seen);
                    case Then t:
                      collectCalleeWords(t.target, seen);
                    case RecordX rec:
                      for (final (_, v) in rec.fields) {
                        collectCalleeWords(v, seen);
                      }
                    default:
                      break;
                  }
                }

                collectCalleeWords(f.body, Set<X>.identity());
                var suffix = 2;
                var newB = '$baseB$suffix';
                while (active.contains(newB) || staticReserved.contains(newB) || bodyCalleeWords.contains(newB)) {
                  suffix++;
                  newB = '$baseB$suffix';
                }
                final renamedCount = f.countExpr == null ? null : renameDartExpression(f.countExpr!, curB, newB);
                final renamed = renameFreeInSubtree(
                  f.body,
                  curB,
                  newB,
                  defSubst,
                  isIndexed: f.countExpr != null || f.count != null,
                );
                final nb = visit(renamed, {...active, newB});
                return f.countExpr != null
                    ? ForX.indexed(newB, renamedCount!, nb)
                    : f.count != null
                    ? ForX.indexed(newB, '${f.count}', nb)
                    : ForX(newB, nd, nb, indexBinder: f.indexBinder);
              }
              final nextActive = <String>{
                ...active,
                if (curB.isNotEmpty) curB,
                if (f.indexBinder case final ib? when ib.isNotEmpty) ib,
              };
              final nb = visit(f.body, nextActive);
              return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
            case RecordX r:
              var changed = false;
              final fields = [
                for (final (k, v) in r.fields)
                  () {
                    final nv = visit(v, active);
                    if (!identical(nv, v)) changed = true;
                    return (k, nv);
                  }(),
              ];
              return changed ? RecordX(fields) : r;
            case Lit _ || Param _ || Tap _ || Tok _:
              return x;
          }
        }

        return visit(root, initialLoopReserved);
      }

      if (_tree != null) _tree = disambiguateLoops(_tree!, const {});
      for (final d in _defs) {
        d.body = disambiguateLoops(d.body, d.subst);
      }
    }

    // 5c. Push any `Cond` whose test reads a loop-owned state (e.g. `tile:hover`
    //     setting `order: -1` on a `slotLoop` child) inside the enclosing `ForX`
    //     so each iteration evaluates the guard against its own loop index path.
    {
      final forXWritesOwners = Map<ForX, Set<String>>.identity();
      final allLoopWrittenOwners = <String>{};
      void collectForXWrites(X root, Map<X, X> defSubst) {
        final seenC = Map<X, Set<ForX?>>.identity();
        final stack = <ForX>[];
        void recordWriteOwner(String owner) {
          if (owner.isEmpty || owner == 'scheme' || owner.startsWith('~') || stack.isEmpty) return;
          allLoopWrittenOwners.add(owner);
          for (final fx in stack) {
            (forXWritesOwners[fx] ??= <String>{}).add(owner);
          }
        }

        void walk(X x) {
          if (defSubst.containsKey(x)) return;
          final key = stack.isEmpty ? null : stack.last;
          if (!(seenC[x] ??= Set<ForX?>.identity()).add(key)) return;
          switch (x) {
            case Ref r:
              walk(r.call ?? r.body);
            case Sel s:
              walk(s.flag);
              walk(s.on);
              walk(s.off);
            case Call c when c.name == 'StateOwner':
              if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
                recordWriteOwner(idLit.code.substring(1, idLit.code.length - 1));
              }
              for (final v in c.named.values) {
                walk(v);
              }
            case Call c when c.name == 'StateToggle':
              if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
                final raw = tLit.code.substring(1, tLit.code.length - 1);
                if (ownerOf(raw) case (final name, final at) when at == 0) {
                  recordWriteOwner(name);
                }
              }
              for (final v in c.named.values) {
                walk(v);
              }
            case Call c when c.name == 'CssStates.activate' && c.pos.length >= 2 && c.pos[1] is Lit:
              final lit = (c.pos[1] as Lit).code;
              if (lit.length >= 2 && lit.startsWith("'")) {
                final raw = lit.substring(1, lit.length - 1);
                if (!raw.endsWith(':target')) {
                  if (ownerOf(raw) case (final name, final at) when at == 0) {
                    recordWriteOwner(name);
                  }
                }
              }
            case Call c when c.name == 'CssStates.setOwnerState' && c.pos.length >= 3 && c.pos[1] is Lit:
              final oLit = (c.pos[1] as Lit).code;
              if (oLit.length >= 2 && oLit.startsWith("'")) {
                recordWriteOwner(oLit.substring(1, oLit.length - 1));
              }
            case Call c:
              c.pos.forEach(walk);
              c.named.values.forEach(walk);
            case MapX m:
              m.items.forEach(walk);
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
              stack.add(f);
              try {
                walk(f.body);
              } finally {
                stack.removeLast();
              }
            case RecordX r:
              for (final (_, v) in r.fields) {
                walk(v);
              }
            case Lit _ || Param _ || Tap _ || Tok _:
          }
        }

        walk(root);
      }

      if (_tree != null) collectForXWrites(_tree!, const {});
      for (final d in _defs) {
        collectForXWrites(d.body, d.subst);
      }

      if (allLoopWrittenOwners.isNotEmpty) {
        Set<String> condTestOwners(String test) {
          final out = <String>{};
          for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(test)) {
            for (final part in m[1]!.split(' ')) {
              if (part.isEmpty || part == 'scheme:dark' || part.startsWith('media:') || part.startsWith(':')) continue;
              if (ownerOf(part) case (final name, final at) when at == 0) out.add(name);
            }
          }
          return out;
        }

        ForX pushCondIntoForX(String test, Set<String> testOwners, ForX fx, List<(Object, int)> tags) {
          final owners = forXWritesOwners[fx];
          X nextBody;
          if (fx.body case final ForX innerFx
              when (forXWritesOwners[innerFx] ?? const <String>{}).any(testOwners.contains)) {
            nextBody = pushCondIntoForX(test, testOwners, innerFx, tags);
          } else if (fx.body case final Cond innerC) {
            nextBody = Cond(
              Emitter._andBool(test, innerC.test),
              innerC.item,
              disjointTags: Cond.mergeTags(tags, innerC.disjointTags),
              emitterOwned: innerC.emitterOwned,
            );
          } else if (fx.body case final ListX innerL) {
            nextBody = ListX([
              for (final it in innerL.items)
                it is Cond
                    ? Cond(
                        Emitter._andBool(test, it.test),
                        it.item,
                        disjointTags: Cond.mergeTags(tags, it.disjointTags),
                        emitterOwned: it.emitterOwned,
                      )
                    : Cond(test, it, disjointTags: tags, emitterOwned: true),
            ]);
          } else {
            nextBody = Cond(test, fx.body, disjointTags: tags, emitterOwned: true);
          }
          final rebuilt = fx.withParts(fx.data, nextBody);
          if (owners != null) forXWritesOwners[rebuilt] = owners;
          return rebuilt;
        }

        X rewriteConds(X root, Map<X, X> defSubst) {
          final memo = Map<X, X>.identity();
          X visit(X x) {
            if (defSubst.containsKey(x)) return x;
            if (memo[x] case final prev?) return prev;
            switch (x) {
              case Ref r:
                memo[r] = r;
                if (r.call != null) {
                  final nc = visit(r.call!);
                  if (!identical(nc, r.call)) r.call = nc as Call;
                } else {
                  final nb = visit(r.body);
                  if (!identical(nb, r.body)) r.body = nb;
                }
                return r;
              case Sel s:
                final nf = visit(s.flag);
                final non = visit(s.on);
                final noff = visit(s.off);
                final res = identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                    ? s
                    : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
                return memo[s] = res;
              case Call c:
                var changed = false;
                final pos = [
                  for (final p in c.pos)
                    () {
                      final np = visit(p);
                      if (!identical(np, p)) changed = true;
                      return np;
                    }(),
                ];
                final named = <String, X>{};
                for (final e in c.named.entries) {
                  final nv = visit(e.value);
                  if (!identical(nv, e.value)) changed = true;
                  named[e.key] = nv;
                }
                final res = changed ? c.rebuild(pos: pos, named: named) : c;
                return memo[c] = res;
              case MapX m:
                var changed = false;
                final items = [
                  for (final i in m.items)
                    () {
                      final ni = visit(i);
                      if (!identical(ni, i)) changed = true;
                      return ni;
                    }(),
                ];
                return memo[m] = changed ? MapX(m.keys, items) : m;
              case TypedListX l:
                var changed = false;
                final items = [
                  for (final i in l.items)
                    () {
                      final ni = visit(i);
                      if (!identical(ni, i)) changed = true;
                      return ni;
                    }(),
                ];
                return memo[l] = changed ? TypedListX(l.elementType, items) : l;
              case ListX l:
                var changed = false;
                final items = [
                  for (final i in l.items)
                    () {
                      final ni = visit(i);
                      if (!identical(ni, i)) changed = true;
                      return ni;
                    }(),
                ];
                return memo[l] = changed ? ListX(items) : l;
              case Named nm:
                final ni = visit(nm.inner);
                return memo[nm] = identical(ni, nm.inner) ? nm : Named(nm.name, ni);
              case Fn f:
                final nb = visit(f.body);
                return memo[f] = identical(nb, f.body) ? f : Fn(f.params, nb);
              case Then t:
                final nt = visit(t.target);
                return memo[t] = identical(nt, t.target) ? t : Then(nt, t.suffix);
              case Pick p:
                var changed = false;
                final runs = [
                  for (final (bp, v) in p.runs)
                    () {
                      final nv = visit(v);
                      if (!identical(nv, v)) changed = true;
                      return (bp, nv);
                    }(),
                ];
                return memo[p] = changed ? Pick(runs, p.tokens) : p;
              case Cond c:
                final nextItem = visit(c.item);
                final tOwners = condTestOwners(c.test);
                if (tOwners.any(allLoopWrittenOwners.contains)) {
                  if (nextItem is ForX && (forXWritesOwners[nextItem] ?? const <String>{}).any(tOwners.contains)) {
                    return memo[c] = pushCondIntoForX(c.test, tOwners, nextItem, c.disjointTags);
                  }
                  if (nextItem is Cond &&
                      nextItem.item is ForX &&
                      (forXWritesOwners[nextItem.item as ForX] ?? const <String>{}).any(tOwners.contains)) {
                    final combined = Emitter._andBool(c.test, nextItem.test);
                    return memo[c] = pushCondIntoForX(
                      combined,
                      tOwners,
                      nextItem.item as ForX,
                      Cond.mergeTags(c.disjointTags, nextItem.disjointTags),
                    );
                  }
                }
                return memo[c] = identical(nextItem, c.item) ? c : c.withItem(nextItem);
              case ForX f:
                final nd = f.data == null ? null : visit(f.data!);
                final nb = visit(f.body);
                if (identical(nd, f.data) && identical(nb, f.body)) return memo[f] = f;
                final rebuilt = f.withParts(nd, nb);
                if (forXWritesOwners[f] case final owners?) forXWritesOwners[rebuilt] = owners;
                return memo[f] = rebuilt;
              case RecordX r:
                var changed = false;
                final fields = [
                  for (final (k, v) in r.fields)
                    () {
                      final nv = visit(v);
                      if (!identical(nv, v)) changed = true;
                      return (k, nv);
                    }(),
                ];
                return memo[r] = changed ? RecordX(fields) : r;
              case Lit _ || Param _ || Tap _ || Tok _:
                return x;
            }
          }

          return visit(root);
        }

        if (_tree != null) _tree = rewriteConds(_tree!, const {});
        for (final d in _defs) {
          d.body = rewriteConds(d.body, d.subst);
        }
      }
    }

    // 6. Normalize anonymous `StateOwner`s (assign synthetic names) and collect
    //    EVERY remaining state read/mutation across `_tree` and `_defs`.
    var anonCounter = 0;
    final synthOwners = Map<Call, String>.identity();
    final usedGroupNames = <String>{};
    final dynamicGroupNames = <String>{};
    final readBoolKeys = <(String, String)>{}; // (owner, baseAtom) actually read!
    final writtenBoolKeys = <(String, String)>{}; // (owner, baseAtom) actually mutated!
    final dynamicOwners = <String>{}; // owners accessed via `_Def.owners` parameter
    final slotUsageInRoot = <String>{};
    final slotUsageInDefs = <String>{};
    final ownerDefs = <String, Set<_Def?>>{};
    final atomDefs = <(String, String), Set<_Def?>>{};
    final ownerInLoop = <String>{};
    final ownerWrittenInLoop = <String>{};
    final ownerCallsByOwner = <String, Set<Call>>{};
    final loopOwnerCalls = Set<Call>.identity();
    final ownerTouchCalls = <String, Set<Call?>>{};
    final ownerLoops = <String, Set<ForX?>>{};
    final ownerWriteLoopPaths = <String, Map<String, List<({String binder, bool isInt})>>>{};
    final ownerReadLoopPaths = <String, Map<String, List<({String binder, bool isInt})>>>{};
    final ownerUnkeyableWritePath = <String>{};
    final ownerUnkeyableReadPath = <String>{};
    final loopBinders = <String>{};
    final activeLoopStack = <ForX>[];
    final activeOwnerCallStack = <(Call, String)>[];
    final defsWithKeyframes = <_Def>{};
    final defOwnerReadAtoms = <(_Def, String), Set<String>>{};
    final defOwnerWrittenAtoms = <(_Def, String), Set<String>>{};
    final animPauseOwners = <String>{};
    final scopedToggleCalls = Map<Call, ({_Def? curDef, bool inLoop, X initX})>.identity();
    final scopedGroupCalls = Map<Call, ({_Def? curDef, bool inLoop, int initIdx})>.identity();

    // Map group slots: fullKey (e.g. 'mSteps:not(:checked)') -> (groupName, index, isInitNeg)
    final groupSlotByKey = <String, ({String group, int index, bool isInitNeg, String owner, String atom})>{};
    final groupSlotsByOwner = <String, List<({String group, int index, bool isInitNeg, String atom})>>{};
    final groupInitIdx = <String, int>{};
    final groupToggleOff = <String, bool>{};

    for (final entry in _stateGroups.entries) {
      final gName = entry.key;
      final slots = entry.value;
      if (slots.length < 2) continue;
      if (slots.any((s) => s.contains('|') || s.contains(' '))) continue;
      var initIdx = -1;
      var ok = true;
      final parsed = <({String owner, String atom, bool isInitNeg})>[];
      for (var i = 0; i < slots.length; i++) {
        final s = slots[i];
        final at = s.indexOf(':');
        if (at <= 0) {
          ok = false;
          break;
        }
        final owner = s.substring(0, at);
        final atom = s.substring(at + 1);
        final isNeg = atom.startsWith('not(:');
        if (isNeg && initIdx == -1) initIdx = i;
        parsed.add((owner: owner, atom: atom, isInitNeg: isNeg));
      }
      if (!ok) continue;
      groupInitIdx[gName] = initIdx;
      groupToggleOff[gName] = gName.startsWith('details');
      for (var i = 0; i < parsed.length; i++) {
        final p = parsed[i];
        final rec = (group: gName, index: i, isInitNeg: p.isInitNeg, owner: p.owner, atom: p.atom);
        groupSlotByKey['${p.owner}:${p.atom}'] = rec;
        groupSlotsByOwner.putIfAbsent(p.owner, () => []).add((
          group: gName,
          index: i,
          isInitNeg: p.isInitNeg,
          atom: p.atom,
        ));
      }
    }

    String stripNot(String atom) {
      if (atom.startsWith('not(:') && atom.endsWith(')')) {
        return atom.substring(5, atom.length - 1);
      }
      return atom;
    }

    bool isTargetAtom(String atom) => atom == 'target' || atom == 'target-within';

    void recordOwnerScope(String owner, {required bool isWrite}) {
      final curLoop = activeLoopStack.isEmpty ? null : activeLoopStack.last;
      ownerLoops.putIfAbsent(owner, () => Set<ForX?>.identity()).add(curLoop);
      if (activeLoopStack.isEmpty) {
        (isWrite ? ownerUnkeyableWritePath : ownerUnkeyableReadPath).add(owner);
      } else {
        final path = <({String binder, bool isInt})>[];
        final seenBinders = <String>{};
        var ok = true;
        for (final fx in activeLoopStack) {
          final isInt = fx.countExpr != null || fx.count != null;
          final b = fx.countExpr != null ? fx.binder : (fx.count != null ? 'i' : fx.binder);
          if (b.isEmpty || !seenBinders.add(b)) {
            ok = false;
            break;
          }
          path.add((binder: b, isInt: isInt));
        }
        if (!ok) {
          (isWrite ? ownerUnkeyableWritePath : ownerUnkeyableReadPath).add(owner);
        } else {
          final sig = [for (final p in path) '${p.binder}:${p.isInt ? 'i' : 'o'}'].join('|');
          final target = isWrite ? ownerWriteLoopPaths : ownerReadLoopPaths;
          target.putIfAbsent(owner, () => <String, List<({String binder, bool isInt})>>{})[sig] = path;
        }
      }
      Call? matchingCall;
      for (var i = activeOwnerCallStack.length - 1; i >= 0; i--) {
        if (activeOwnerCallStack[i].$2 == owner) {
          matchingCall = activeOwnerCallStack[i].$1;
          break;
        }
      }
      ownerTouchCalls.putIfAbsent(owner, () => Set<Call?>.identity()).add(matchingCall);
    }

    void recordAtom(
      String owner,
      String rawAtom, {
      required _Def? curDef,
      required bool inLoop,
      required Map<String, String> defOwners,
      bool isPause = false,
    }) {
      if (owner == 'scheme' || owner.isEmpty || owner == '~toggle' || owner == '~group') return;
      final inDef = curDef != null;
      if (isPause) animPauseOwners.add(owner);
      ownerDefs.putIfAbsent(owner, () => <_Def?>{}).add(curDef);
      if (inLoop) ownerInLoop.add(owner);
      recordOwnerScope(owner, isWrite: false);
      for (final atom in cssStateAtoms(rawAtom)) {
        if (isTargetAtom(atom)) {
          _usesTargetFragment = true;
          continue;
        }
        final base = stripNot(atom);
        atomDefs.putIfAbsent((owner, base), () => <_Def?>{}).add(curDef);
        final gHit = groupSlotByKey['$owner:$atom'] ?? groupSlotByKey['$owner:$base'] ?? groupSlotByKey['$owner:not(:$base)'];
        if (gHit != null) {
          usedGroupNames.add(gHit.group);
          if (defOwners.containsKey(owner)) dynamicGroupNames.add(gHit.group);
          (inDef ? slotUsageInDefs : slotUsageInRoot).add('g:${gHit.group}');
          continue;
        }
        if (defOwners.containsKey(owner)) {
          dynamicOwners.add('$owner:$base');
          if (curDef != null) {
            defOwnerReadAtoms.putIfAbsent((curDef, owner), () => <String>{}).add(base);
          }
          if (inDef) slotUsageInDefs.add('__dyn__');
          continue;
        }
        readBoolKeys.add((owner, base));
        (inDef ? slotUsageInDefs : slotUsageInRoot).add('b:$owner:$base');
      }
    }

    void recordKey(
      String key,
      String? curOwner, {
      required _Def? curDef,
      required bool inLoop,
      required Map<String, String> defOwners,
      bool isPause = false,
    }) {
      for (final part in key.split(' ')) {
        if (part.isEmpty || part == 'scheme:dark' || part.startsWith('media:')) continue;
        if (part.startsWith(':')) {
          if (curOwner != null) {
            recordAtom(
              curOwner,
              part.substring(1),
              curDef: curDef,
              inLoop: inLoop,
              defOwners: defOwners,
              isPause: isPause,
            );
          }
          continue;
        }
        if (ownerOf(part) case (final name, final at) when at == 0) {
          recordAtom(
            name,
            part.substring(name.length + 1),
            curDef: curDef,
            inLoop: inLoop,
            defOwners: defOwners,
            isPause: isPause,
          );
        }
      }
    }

    for (final pk in animPauseStateReads) {
      recordKey(pk, null, curDef: null, inLoop: false, defOwners: const {}, isPause: true);
      // Pause reads live inside the screen root or a `_Def` calling the anim widget.
      slotUsageInDefs.add('__anim__');
    }

    Map<String, String> pushSelRenames(Map<String, String> cur, Sel s, bool onBranch) {
      if ((onBranch ? s.otherOn : !s.otherOn) && s.renames.isNotEmpty) {
        return {
          ...cur,
          for (final e in s.renames.entries) e.key: cur[e.value] ?? e.value,
        };
      }
      return cur;
    }

    String applyRenamesToKey(String key, Map<String, String> ren) {
      if (ren.isEmpty) return key;
      final parts = key.split(' ');
      var changed = false;
      for (var i = 0; i < parts.length; i++) {
        final p = parts[i];
        if (p.isEmpty || p == 'scheme:dark' || p.startsWith('media:') || p.startsWith(':')) continue;
        if (ownerOf(p) case (final name, final at) when at == 0) {
          final to = ren[name];
          if (to != null && to != name) {
            parts[i] = '$to${p.substring(name.length)}';
            changed = true;
          }
        }
      }
      return changed ? parts.join(' ') : key;
    }

    void scanTree(X root, {required _Def? curDef, required Map<String, String> defOwners, required Map<X, X> defSubst}) {
      final inDef = curDef != null;
      final seen = Map<X, Set<(String?, ForX?, Call?, String)>>.identity();
      void markWrite(String owner, String atom, bool inLoop) {
        if (owner == 'scheme' || owner == 'media' || owner.isEmpty) return;
        ownerDefs.putIfAbsent(owner, () => <_Def?>{}).add(curDef);
        atomDefs.putIfAbsent((owner, atom), () => <_Def?>{}).add(curDef);
        if (inLoop) {
          ownerInLoop.add(owner);
          ownerWrittenInLoop.add(owner);
        }
        recordOwnerScope(owner, isWrite: true);
        writtenBoolKeys.add((owner, atom));
        if (curDef != null) {
          if (defOwners.containsKey(owner)) {
            defOwnerWrittenAtoms.putIfAbsent((curDef, owner), () => <String>{}).add(atom);
          } else {
            slotUsageInDefs.add('b:$owner:$atom');
          }
        }
      }

      void walk(X x, String? curOwner, {required bool inLoop, Map<String, String> renames = const {}}) {
        if (defSubst.containsKey(x)) return;
        final renSig = renames.isEmpty ? '' : [for (final e in renames.entries) '${e.key}>${e.value}'].join(',');
        final seenKey = (
          curOwner,
          activeLoopStack.isEmpty ? null : activeLoopStack.last,
          activeOwnerCallStack.isEmpty ? null : activeOwnerCallStack.last.$1,
          renSig,
        );
        if (!(seen[x] ??= <(String?, ForX?, Call?, String)>{}).add(seenKey)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body, curOwner, inLoop: inLoop, renames: renames);
          case Sel s:
            walk(s.flag, curOwner, inLoop: inLoop, renames: renames);
            walk(s.on, curOwner, inLoop: inLoop, renames: pushSelRenames(renames, s, true));
            walk(s.off, curOwner, inLoop: inLoop, renames: pushSelRenames(renames, s, false));
          case Call c when c.name == 'context.keyframes':
            if (curDef != null) defsWithKeyframes.add(curDef);
            for (final p in c.pos) {
              walk(p, curOwner, inLoop: inLoop, renames: renames);
            }
            for (final v in c.named.values) {
              walk(v, curOwner, inLoop: inLoop, renames: renames);
            }
          case Call c when c.name == 'StateOwner':
            final inner = c.named['child'] ?? (c.named['builder'] is Fn ? (c.named['builder']! as Fn).body : null);
            if (c.named['localToggle'] case final initX?) {
              scopedToggleCalls[c] = (curDef: curDef, inLoop: inLoop, initX: initX);
              if (inner != null) walk(inner, curOwner, inLoop: inLoop, renames: renames);
            } else if (c.named['localGroup'] case final Lit gSpec) {
              final raw = gSpec.code.length >= 2 && gSpec.code.startsWith("'")
                  ? gSpec.code.substring(1, gSpec.code.length - 1)
                  : gSpec.code;
              final parts = raw.split(':');
              final initIdx = parts.length >= 2 ? (int.tryParse(parts[1]) ?? -1) : -1;
              scopedGroupCalls[c] = (curDef: curDef, inLoop: inLoop, initIdx: initIdx);
              if (inner != null) walk(inner, curOwner, inLoop: inLoop, renames: renames);
            } else {
              String owner;
              if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
                final rawOwner = idLit.code.substring(1, idLit.code.length - 1);
                owner = renames[rawOwner] ?? rawOwner;
              } else {
                owner = synthOwners.putIfAbsent(c, () => '_el${++anonCounter}');
              }
              ownerCallsByOwner.putIfAbsent(owner, () => Set<Call>.identity()).add(c);
              if (inLoop) loopOwnerCalls.add(c);
              activeOwnerCallStack.add((c, owner));
              try {
                if (c.named['hover'] != null) markWrite(owner, 'hover', inLoop);
                if (c.named['press'] != null) markWrite(owner, 'active', inLoop);
                if (c.named['focus'] != null) {
                  markWrite(owner, 'focus', inLoop);
                  markWrite(owner, 'focus-visible', inLoop);
                }
                if (c.named['within'] != null) markWrite(owner, 'focus-within', inLoop);
                if (inner != null) walk(inner, owner, inLoop: inLoop, renames: renames);
              } finally {
                activeOwnerCallStack.removeLast();
              }
            }
          case Call c when c.name == 'StateToggle':
            if (c.named['group'] case final Lit gLit when gLit.code.length >= 2 && gLit.code.startsWith("'")) {
              final gName = gLit.code.substring(1, gLit.code.length - 1);
              if (groupInitIdx.containsKey(gName)) {
                usedGroupNames.add(gName);
                (inDef ? slotUsageInDefs : slotUsageInRoot).add('g:$gName');
              }
            }
            void scanToggleExpr(X? toggleX, Map<String, String> ren) {
              if (toggleX is Sel) {
                scanToggleExpr(toggleX.on, pushSelRenames(ren, toggleX, true));
                scanToggleExpr(toggleX.off, pushSelRenames(ren, toggleX, false));
              } else if (toggleX is Lit && toggleX.code.length >= 2 && toggleX.code.startsWith("'")) {
                final raw = applyRenamesToKey(toggleX.code.substring(1, toggleX.code.length - 1), ren);
                recordKey(raw, curOwner, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
                if (raw.startsWith(':') && curOwner != null) {
                  for (final a in cssStateAtoms(raw.substring(1))) {
                    markWrite(curOwner, stripNot(a), inLoop);
                  }
                } else if (ownerOf(raw) case (final name, final at) when at == 0) {
                  for (final a in cssStateAtoms(raw.substring(name.length + 1))) {
                    markWrite(name, stripNot(a), inLoop);
                  }
                }
              }
            }
            scanToggleExpr(c.named['toggle'], renames);
            for (final v in c.named.values) {
              walk(v, curOwner, inLoop: inLoop, renames: renames);
            }
          case Call c when c.name == 'CssStates.activate' && c.pos.length >= 2 && c.pos[1] is Lit:
            final lit = (c.pos[1] as Lit).code;
            if (lit.length >= 2 && lit.startsWith("'")) {
              final raw = applyRenamesToKey(lit.substring(1, lit.length - 1), renames);
              if (!raw.endsWith(':target')) {
                recordKey(raw, curOwner, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
                if (ownerOf(raw) case (final name, final at) when at == 0) {
                  for (final a in cssStateAtoms(raw.substring(name.length + 1))) {
                    markWrite(name, stripNot(a), inLoop);
                  }
                }
              }
            }
          case Call c when c.name == 'CssStates.setOwnerState' && c.pos.length >= 3 && c.pos[1] is Lit && c.pos[2] is Lit:
            final oLit = (c.pos[1] as Lit).code;
            final aLit = (c.pos[2] as Lit).code;
            if (oLit.length >= 2 && oLit.startsWith("'") && aLit.length >= 2 && aLit.startsWith("'")) {
              final rawO = oLit.substring(1, oLit.length - 1);
              final o = renames[rawO] ?? rawO;
              final a = aLit.substring(1, aLit.length - 1);
              markWrite(o, stripNot(a), inLoop);
            }
          case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
              c.pos.length >= 2 &&
              c.pos.last is MapX:
            final rawHolder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            final holder = rawHolder == null ? curOwner : (renames[rawHolder] ?? rawHolder);
            final map = c.pos.last as MapX;
            for (final k in map.keys) {
              recordKey(applyRenamesToKey(k, renames), holder, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
            }
            for (final p in c.pos) {
              walk(p, curOwner, inLoop: inLoop, renames: renames);
            }
            for (final v in c.named.values) {
              walk(v, curOwner, inLoop: inLoop, renames: renames);
            }
          case Call c:
            if (curOwner != null) {
              if (defByName[c.name] case final callee?) {
                for (final a in activeAmbientAtoms[callee] ?? const <String>{}) {
                  recordAtom(curOwner, a, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
                }
              }
            }
            for (final p in c.pos) {
              walk(p, curOwner, inLoop: inLoop, renames: renames);
            }
            for (final v in c.named.values) {
              walk(v, curOwner, inLoop: inLoop, renames: renames);
            }
          case MapX m:
            for (final i in m.items) {
              walk(i, curOwner, inLoop: inLoop, renames: renames);
            }
          case ListX l:
            for (final i in l.items) {
              walk(i, curOwner, inLoop: inLoop, renames: renames);
            }
          case Named nm:
            walk(nm.inner, curOwner, inLoop: inLoop, renames: renames);
          case Fn f:
            walk(f.body, curOwner, inLoop: inLoop, renames: renames);
          case Then t:
            walk(t.target, curOwner, inLoop: inLoop, renames: renames);
          case Pick p:
            for (final (_, v) in p.runs) {
              walk(v, curOwner, inLoop: inLoop, renames: renames);
            }
          case Cond c:
            for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
              recordKey(applyRenamesToKey(m[1]!, renames), curOwner, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
            }
            walk(c.item, curOwner, inLoop: inLoop, renames: renames);
          case ForX f:
            final b = f.countExpr != null ? f.binder : (f.count != null ? 'i' : f.binder);
            if (b.isNotEmpty) loopBinders.add(b);
            if (f.data != null) walk(f.data!, curOwner, inLoop: inLoop, renames: renames);
            activeLoopStack.add(f);
            try {
              walk(f.body, curOwner, inLoop: true, renames: renames);
            } finally {
              activeLoopStack.removeLast();
            }
          case RecordX r:
            for (final (_, v) in r.fields) {
              walk(v, curOwner, inLoop: inLoop, renames: renames);
            }
          case Lit _ || Param _ || Tap _ || Tok _:
        }
      }

      walk(root, null, inLoop: false);
    }

    if (_tree != null) scanTree(_tree!, curDef: null, defOwners: const {}, defSubst: const {});
    for (final d in _defs) {
      scanTree(d.body, curDef: d, defOwners: d.owners, defSubst: d.subst);
    }

    // Propagate writes on parameterized `_Def.owners` (`d.owners[repOwner] = paramName`)
    // to every concrete owner string passed to `paramName` at call sites (direct
    // calls, forwarded String parameters across intermediate `_Def`s, `ForX` data
    // lists, and `_dataDecls` records) so `boolSlots` never treats a toggle whose
    // hidden `<input>` was stripped as unwritable.
    final dataByName = {for (final dd in _dataDecls) dd.name: dd};
    final passedOwnersByDefParam = <(_Def, String), Set<String>>{};
    final forwardedEdges = <((_Def, String), (_Def, String))>[];
    if (defOwnerWrittenAtoms.isNotEmpty || _defs.any((d) => d.owners.isNotEmpty)) {
      void scanPassed(X root, _Def? callerDef, Map<X, X> subst) {
        final seen = Map<X, Set<String>>.identity();
        final callerStringParams = callerDef == null
            ? const <String>{}
            : {for (final p in callerDef.params) if (p.$2 == 'String') p.$1};
        void go(X x, Map<String, List<X>> activeLoops, {Map<String, String> renames = const {}}) {
          if (subst.containsKey(x)) return;
          final renSig = renames.isEmpty ? '' : [for (final e in renames.entries) '${e.key}>${e.value}'].join(',');
          if (!(seen[x] ??= <String>{}).add(renSig)) return;
          switch (x) {
            case Ref r:
              go(r.call ?? r.body, activeLoops, renames: renames);
            case ForX f:
              if (f.data != null) go(f.data!, activeLoops, renames: renames);
              var nextLoops = activeLoops;
              if (f.binder.isNotEmpty) {
                List<X>? loopItems;
                if (f.data is Lit) {
                  loopItems = dataByName[(f.data! as Lit).code]?.items;
                } else if (f.data is TypedListX) {
                  loopItems = (f.data! as TypedListX).items;
                }
                if (loopItems != null) nextLoops = {...activeLoops, f.binder: loopItems};
              }
              go(f.body, nextLoops, renames: renames);
            case Sel s:
              go(s.flag, activeLoops, renames: renames);
              go(s.on, activeLoops, renames: pushSelRenames(renames, s, true));
              go(s.off, activeLoops, renames: pushSelRenames(renames, s, false));
            case Call c:
              if (defByName[c.name] case final callee? when callee.params.isNotEmpty) {
                for (final p in callee.params) {
                  if (p.$2 != 'String') continue;
                  final pName = p.$1;
                  final rawArg = c.named[pName];
                  if (rawArg == null) continue;
                  final arg = subst[rawArg] ?? rawArg;
                  final out = passedOwnersByDefParam.putIfAbsent((callee, pName), () => <String>{});
                  final refCode = arg is Param ? arg.name : (arg is Lit ? arg.code : null);
                  if (refCode != null && activeLoops.containsKey(refCode)) {
                    for (final i in activeLoops[refCode]!) {
                      if (i is Lit && i.code.length >= 2 && i.code.startsWith("'") && i.code.endsWith("'")) {
                        final rawStr = i.code.substring(1, i.code.length - 1);
                        out.add(renames[rawStr] ?? rawStr);
                      }
                    }
                  } else if (refCode != null && refCode.contains('.')) {
                    final dot = refCode.indexOf('.');
                    final loopItems = activeLoops[refCode.substring(0, dot)];
                    final field = refCode.substring(dot + 1);
                    if (loopItems != null) {
                      for (final i in loopItems) {
                        if (i is RecordX) {
                          for (final (fk, fv) in i.fields) {
                            if (fk == field && fv is Lit && fv.code.length >= 2 && fv.code.startsWith("'") && fv.code.endsWith("'")) {
                              final rawStr = fv.code.substring(1, fv.code.length - 1);
                              out.add(renames[rawStr] ?? rawStr);
                            }
                          }
                        }
                      }
                    }
                  } else if (arg is Param && callerDef != null && callerStringParams.contains(arg.name)) {
                    forwardedEdges.add(((callerDef, arg.name), (callee, pName)));
                  } else if (arg is Lit && callerDef != null && callerStringParams.contains(arg.code)) {
                    forwardedEdges.add(((callerDef, arg.code), (callee, pName)));
                  } else if (arg is Lit && arg.code.length >= 2 && arg.code.startsWith("'") && arg.code.endsWith("'")) {
                    final rawStr0 = arg.code.substring(1, arg.code.length - 1);
                    final rawStr = renames[rawStr0] ?? rawStr0;
                    final fwdParam = callerDef?.owners[rawStr];
                    if (callerDef != null && fwdParam != null) {
                      forwardedEdges.add(((callerDef, fwdParam), (callee, pName)));
                    } else {
                      out.add(rawStr);
                    }
                  }
                }
              }
              for (final p in c.pos) {
                go(p, activeLoops, renames: renames);
              }
              for (final v in c.named.values) {
                go(v, activeLoops, renames: renames);
              }
            case MapX m:
              for (final i in m.items) {
                go(i, activeLoops, renames: renames);
              }
            case TypedListX l:
              for (final i in l.items) {
                go(i, activeLoops, renames: renames);
              }
            case ListX l:
              for (final i in l.items) {
                go(i, activeLoops, renames: renames);
              }
            case Named nm:
              go(nm.inner, activeLoops, renames: renames);
            case Fn f:
              go(f.body, activeLoops, renames: renames);
            case Then t:
              go(t.target, activeLoops, renames: renames);
            case Pick p:
              for (final (_, v) in p.runs) {
                go(v, activeLoops, renames: renames);
              }
            case Cond c:
              go(c.item, activeLoops, renames: renames);
            case RecordX r:
              for (final (_, v) in r.fields) {
                go(v, activeLoops, renames: renames);
              }
            case Lit _ || Param _ || Tap _ || Tok _:
          }
        }

        go(root, const {});
      }

      if (_tree != null) scanPassed(_tree!, null, const {});
      for (final d in _defs) {
        scanPassed(d.body, d, d.subst);
      }
      var fwdChanged = true;
      while (fwdChanged) {
        fwdChanged = false;
        for (final (src, dst) in forwardedEdges) {
          final from = passedOwnersByDefParam[src];
          if (from == null || from.isEmpty) continue;
          final to = passedOwnersByDefParam.putIfAbsent(dst, () => <String>{});
          for (final o in from) {
            if (to.add(o)) fwdChanged = true;
          }
        }
      }
      for (final e in defOwnerWrittenAtoms.entries) {
        final (d, repOwner) = e.key;
        final paramName = d.owners[repOwner];
        if (paramName == null) continue;
        final passed = passedOwnersByDefParam[(d, paramName)];
        if (passed == null) continue;
        for (final concrete in passed) {
          ownerDefs.putIfAbsent(concrete, () => <_Def?>{}).add(d);
          for (final atom in e.value) {
            atomDefs.putIfAbsent((concrete, atom), () => <_Def?>{}).add(d);
            writtenBoolKeys.add((concrete, atom));
          }
        }
      }
      final anyReadConcreteAtoms = <(String, String)>{...readBoolKeys};
      for (final e in defOwnerReadAtoms.entries) {
        final (d, repOwner) = e.key;
        final paramName = d.owners[repOwner];
        if (paramName == null) continue;
        final passed = passedOwnersByDefParam[(d, paramName)];
        for (final atom in e.value) {
          anyReadConcreteAtoms.add((repOwner, atom));
        }
        if (passed == null) continue;
        for (final concrete in passed) {
          ownerDefs.putIfAbsent(concrete, () => <_Def?>{}).add(d);
          for (final atom in e.value) {
            atomDefs.putIfAbsent((concrete, atom), () => <_Def?>{}).add(d);
            anyReadConcreteAtoms.add((concrete, atom));
          }
        }
      }
      // Write-only parameterized owners inside a `_Def` (e.g. `.box:hover` /
      // `.box:active` / `.box:focus-within { order: -1 }` where the read lives
      // only in the parent's order condition) MUST be marked dynamic so Phase
      // 6c wires a per-call `ValueNotifier<bool>` parameter (or `.flag(...)`)
      // instead of dropping the writer or emitting an out-of-scope parent field!
      for (final e in defOwnerWrittenAtoms.entries) {
        final (d, repOwner) = e.key;
        final paramName = d.owners[repOwner];
        if (paramName == null) continue;
        final passed = passedOwnersByDefParam[(d, paramName)];
        final allConcrete = <String>{repOwner, ...?passed};
        for (final atom in e.value) {
          if (allConcrete.any((o) => anyReadConcreteAtoms.contains((o, atom)))) {
            dynamicOwners.add('$repOwner:$atom');
            slotUsageInDefs.add('__dyn__');
          }
        }
      }
    }

    // 6b. Keep purely local hover/press/focus and self-contained per-instance
    //     toggle states as local fields on their owning `_Def` StatefulWidget
    //     instead of bloating the screen-wide `_StateController` or `.flag()`.
    const localPointerAtoms = {'hover', 'active', 'focus', 'focus-visible', 'focus-within'};
    const localToggleAtoms = {'checked', 'open', 'aria-expanded', 'aria-selected'};
    const allLocalizableAtoms = {...localPointerAtoms, ...localToggleAtoms};
    final localDefField = <(_Def, String, String), String>{};

    bool canPromoteDef(_Def d) {
      if (defsWithKeyframes.contains(d)) return false;
      if (d.isStateful) return true;
      final known = <String>{
        for (final v in d.subst.values)
          if (v is Param) v.name,
        ...d.owners.values,
      };
      return d.params.every((p) => known.contains(p.$1));
    }

    String claimLocalField(_Def d, String baseAtom) {
      final used = <String>{
        for (final p in d.params) p.$1,
        for (final s in d.localStates) ...s.fieldNames,
        for (final g in d.localGroups) g.fieldName,
        for (final dis in d.localDisclosures) dis.fieldName,
      };
      final base = switch (baseAtom) {
        'hover' => '_hovered',
        'active' => '_pressed',
        'focus' => '_focused',
        'focus-visible' => '_focusVisible',
        'focus-within' => '_focusWithin',
        'checked' => '_checked',
        'open' => '_open',
        'aria-expanded' => '_expanded',
        'aria-selected' => '_selected',
        _ => '_toggled',
      };
      var name = base;
      var n = 2;
      while (used.contains(name)) {
        name = '$base${n++}';
      }
      return name;
    }

    // 6b.1: Parameterized self-contained owners (`d.owners[repOwner] = paramName`).
    // Supports per-atom isolation (`atomDefs[(o, atom)]`) and owners forwarded
    // through wrapper `_Def`s.
    for (final d in _defs) {
      if (d.owners.isEmpty || !canPromoteDef(d)) continue;
      for (final entry in d.owners.entries.toList()) {
        final repOwner = entry.key;
        final paramName = entry.value;
        if (ownerInLoop.contains(repOwner)) continue;
        bool isOwnerLeaf(X x) =>
            x is Lit && (x.code == "'$repOwner'" || x.code.startsWith("'$repOwner:"));
        if (d.subst.entries.any(
          (e) => e.value is Param && (e.value as Param).name == paramName && !isOwnerLeaf(e.key),
        )) {
          continue;
        }
        final readA = defOwnerReadAtoms[(d, repOwner)] ?? const <String>{};
        final writeA = defOwnerWrittenAtoms[(d, repOwner)] ?? const <String>{};
        final rwLocalCandidates = [
          for (final a in readA)
            if (writeA.contains(a) && allLocalizableAtoms.contains(a)) a,
        ];
        if (rwLocalCandidates.isEmpty) continue;

        final concreteOwners = <String>{repOwner};
        final directCalls = <Call>[];
        final forwardedCalls = <(_Def, String, Call)>[];
        final loopDirectCalls = <(ForX, Call, _DataDecl)>[];
        final loopRecordCalls = <(ForX, Call, _DataDecl, String)>[];
        var callsOk = true;

        void collectCalls(X root, _Def? callerDef, Map<X, X> subst) {
          final seen = Set<X>.identity();
          final callerStringParams = callerDef == null
              ? const <String>{}
              : {for (final p in callerDef.params) if (p.$2 == 'String') p.$1};
          void walk(X x, Map<String, (ForX, _DataDecl)> activeLoops) {
            if (!callsOk || subst.containsKey(x) || !seen.add(x)) return;
            switch (x) {
              case Ref r:
                walk(r.call ?? r.body, activeLoops);
              case Sel s:
                walk(s.flag, activeLoops);
                walk(s.on, activeLoops);
                walk(s.off, activeLoops);
              case ForX f:
                if (f.data != null) walk(f.data!, activeLoops);
                var nextLoops = activeLoops;
                if (f.binder.isNotEmpty && f.data is Lit) {
                  final dd = dataByName[(f.data! as Lit).code];
                  if (dd != null) nextLoops = {...activeLoops, f.binder: (f, dd)};
                }
                walk(f.body, nextLoops);
              case Call c when c.name == d.name:
                final rawArg = c.named[paramName];
                final arg = rawArg == null ? null : (subst[rawArg] ?? rawArg);
                final argExpr = arg is Lit ? arg.code : (arg is Param ? arg.name : null);
                if (arg is Param && callerDef != null && callerStringParams.contains(arg.name)) {
                  final passed = passedOwnersByDefParam[(callerDef, arg.name)];
                  if (passed == null || passed.isEmpty) {
                    callsOk = false;
                  } else {
                    concreteOwners.addAll(passed);
                    forwardedCalls.add((callerDef, arg.name, c));
                  }
                } else if (arg is Lit && callerDef != null && callerStringParams.contains(arg.code)) {
                  final passed = passedOwnersByDefParam[(callerDef, arg.code)];
                  if (passed == null || passed.isEmpty) {
                    callsOk = false;
                  } else {
                    concreteOwners.addAll(passed);
                    forwardedCalls.add((callerDef, arg.code, c));
                  }
                } else if (arg is Lit && arg.code.length >= 2 && arg.code.startsWith("'") && arg.code.endsWith("'")) {
                  final rawStr = arg.code.substring(1, arg.code.length - 1);
                  final fwdParam = callerDef?.owners[rawStr];
                  if (callerDef != null && fwdParam != null) {
                    final passed = passedOwnersByDefParam[(callerDef, fwdParam)];
                    if (passed == null || passed.isEmpty) {
                      callsOk = false;
                    } else {
                      concreteOwners.addAll(passed);
                      forwardedCalls.add((callerDef, fwdParam, c));
                    }
                  } else {
                    concreteOwners.add(rawStr);
                    directCalls.add(c);
                  }
                } else if (argExpr != null && activeLoops.containsKey(argExpr)) {
                  final (fx, dd) = activeLoops[argExpr]!;
                  if (dd.elementType == 'String' &&
                      dd.items.every((i) => i is Lit && i.code.length >= 2 && i.code.startsWith("'"))) {
                    for (final i in dd.items) {
                      final s = (i as Lit).code;
                      concreteOwners.add(s.substring(1, s.length - 1));
                    }
                    loopDirectCalls.add((fx, c, dd));
                  } else {
                    callsOk = false;
                  }
                } else if (argExpr != null && argExpr.contains('.')) {
                  final dot = argExpr.indexOf('.');
                  final binder = argExpr.substring(0, dot);
                  final field = argExpr.substring(dot + 1);
                  if (activeLoops[binder] case (final fx, final dd)) {
                    var okRec = dd.items.isNotEmpty;
                    for (final item in dd.items) {
                      if (item is! RecordX) {
                        okRec = false;
                        break;
                      }
                      final match = item.fields.where((f) => f.$1 == field).firstOrNull;
                      if (match == null ||
                          match.$2 is! Lit ||
                          !(match.$2 as Lit).code.startsWith("'") ||
                          !(match.$2 as Lit).code.endsWith("'")) {
                        okRec = false;
                        break;
                      }
                      final s = (match.$2 as Lit).code;
                      concreteOwners.add(s.substring(1, s.length - 1));
                    }
                    if (okRec) {
                      loopRecordCalls.add((fx, c, dd, field));
                    } else {
                      callsOk = false;
                    }
                  } else {
                    callsOk = false;
                  }
                } else {
                  callsOk = false;
                }
                for (final p in c.pos) {
                  walk(p, activeLoops);
                }
                for (final v in c.named.values) {
                  walk(v, activeLoops);
                }
              case Call c:
                for (final p in c.pos) {
                  walk(p, activeLoops);
                }
                for (final v in c.named.values) {
                  walk(v, activeLoops);
                }
              case MapX m:
                for (final i in m.items) {
                  walk(i, activeLoops);
                }
              case ListX l:
                for (final i in l.items) {
                  walk(i, activeLoops);
                }
              case Named nm:
                walk(nm.inner, activeLoops);
              case Fn f:
                walk(f.body, activeLoops);
              case Then t:
                walk(t.target, activeLoops);
              case Pick p:
                for (final (_, v) in p.runs) {
                  walk(v, activeLoops);
                }
              case Cond c:
                walk(c.item, activeLoops);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  walk(v, activeLoops);
                }
              case Lit _ || Param _ || Tap _ || Tok _:
            }
          }

          walk(root, const {});
        }

        if (_tree != null) collectCalls(_tree!, null, const {});
        for (final other in _defs) {
          collectCalls(other.body, other, other.subst);
        }
        if (!callsOk) continue;

        final locAtoms = <String>[];
        for (final atom in rwLocalCandidates) {
          final isPtr = localPointerAtoms.contains(atom);
          var atomOk = true;
          for (final o in concreteOwners) {
            if (ownerInLoop.contains(o)) {
              atomOk = false;
              break;
            }
            if (!isPtr && (groupSlotsByOwner.containsKey(o) || animPauseOwners.contains(o))) {
              atomOk = false;
              break;
            }
            final defsOfAtom = atomDefs[(o, atom)];
            if (defsOfAtom != null && defsOfAtom.any((od) => !identical(od, d))) {
              atomOk = false;
              break;
            }
          }
          if (atomOk) locAtoms.add(atom);
        }
        if (locAtoms.isEmpty) continue;
        final toggles = [for (final a in locAtoms) if (localToggleAtoms.contains(a)) a];
        if (toggles.length > 1) continue;

        bool initValOf(String o, String toggleAtom) => switch (toggleAtom) {
          'checked' => ownerInitialChecked[o] ?? false,
          'open' => ownerInitialOpen[o] ?? false,
          _ => false,
        };

        final toggleAtom = toggles.firstOrNull;
        final distinctInits = toggleAtom == null
            ? const {false}
            : {for (final o in concreteOwners) initValOf(o, toggleAtom)};
        if (toggleAtom != null && distinctInits.length > 1 && forwardedCalls.isNotEmpty) {
          locAtoms.remove(toggleAtom);
          if (locAtoms.isEmpty) continue;
        }

        final effToggle = locAtoms.contains(toggleAtom) ? toggleAtom : null;
        final needsInitParam = effToggle != null && distinctInits.length > 1;
        final stillNeedsParam =
            groupSlotsByOwner.containsKey(repOwner) ||
            concreteOwners.any(groupSlotsByOwner.containsKey) ||
            forwardedEdges.any((edge) => identical(edge.$1.$1, d) && edge.$1.$2 == paramName) ||
            readA.any((a) => !locAtoms.contains(a)) ||
            writeA.any((a) => !locAtoms.contains(a) && (!localPointerAtoms.contains(a) || dynamicOwners.contains('$repOwner:$a')));

        if (!stillNeedsParam && (loopDirectCalls.isNotEmpty || loopRecordCalls.isNotEmpty)) {
          final dataUseCount = <_DataDecl, int>{};
          void countDataUses(X root) {
            final seen = Set<X>.identity();
            void walk(X x) {
              if (!seen.add(x)) return;
              switch (x) {
                case Ref r:
                  walk(r.call ?? r.body);
                case ForX f:
                  if (f.data is Lit) {
                    if (dataByName[(f.data! as Lit).code] case final dd?) {
                      dataUseCount[dd] = (dataUseCount[dd] ?? 0) + 1;
                    }
                  }
                  walk(f.body);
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
                case RecordX r:
                  for (final (_, v) in r.fields) {
                    walk(v);
                  }
                default:
              }
            }

            walk(root);
          }

          if (_tree != null) countDataUses(_tree!);
          for (final other in _defs) {
            countDataUses(other.body);
          }
          if (loopDirectCalls.any((e) => (dataUseCount[e.$3] ?? 0) != 1) ||
              loopRecordCalls.any((e) => (dataUseCount[e.$3] ?? 0) != 1)) {
            continue;
          }
          if (loopRecordCalls.isNotEmpty) {
            var canRewriteRecords = true;
            for (final (_, _, dd, field) in loopRecordCalls) {
              if (!RegExp('\\bString\\s+${RegExp.escape(field)}\\b').hasMatch(dd.elementType)) {
                canRewriteRecords = false;
                break;
              }
            }
            if (!canRewriteRecords) continue;
          }
        }

        String? initParamName;
        if (needsInitParam) {
          final usedP = <String>{
            for (final p in d.params) p.$1,
            for (final s in d.localStates) ...s.fieldNames,
            for (final g in d.localGroups) g.fieldName,
            for (final dis in d.localDisclosures) dis.fieldName,
          };
          final baseP = effToggle == 'open' ? 'initialOpen' : 'initialChecked';
          var cand = baseP;
          var n = 2;
          while (usedP.contains(cand)) {
            cand = '$baseP${n++}';
          }
          initParamName = cand;
        }

        for (final atom in locAtoms) {
          final field = claimLocalField(d, atom);
          if (atom == effToggle) {
            if (needsInitParam) {
              d.localDisclosures.add(_LocalDisclosureSlot(field, 'widget.$initParamName', isLate: true));
            } else {
              d.localDisclosures.add(_LocalDisclosureSlot(field, '${distinctInits.single}'));
            }
          } else {
            d.localDisclosures.add(_LocalDisclosureSlot(field, 'false'));
          }
          localDefField[(d, repOwner, atom)] = field;
          dynamicOwners.remove('$repOwner:$atom');
        }
        if (stillNeedsParam) {
          if (needsInitParam) {
            d.params.add((initParamName!, 'bool'));
            for (final c in directCalls) {
              final raw = (c.named[paramName]! as Lit).code;
              final o = raw.substring(1, raw.length - 1);
              c.named[initParamName] = Lit('${initValOf(o, effToggle)}');
            }
          }
          continue;
        }
        dynamicOwners.removeWhere((k) => k.startsWith('$repOwner:'));
        d.owners.remove(repOwner);
        d.subst.removeWhere((k, v) => v is Param && v.name == paramName);
        final pIdx = d.params.indexWhere((p) => p.$1 == paramName);
        if (pIdx >= 0) {
          if (needsInitParam) {
            d.params[pIdx] = (initParamName!, 'bool');
          } else {
            d.params.removeAt(pIdx);
          }
        }
        for (final c in directCalls) {
          final raw = (c.named.remove(paramName)! as Lit).code;
          final o = raw.substring(1, raw.length - 1);
          if (needsInitParam) {
            c.named[initParamName!] = Lit('${initValOf(o, effToggle)}');
          }
        }
        for (final (_, _, c) in forwardedCalls) {
          c.named.remove(paramName);
        }
        for (final (fx, c, dd) in loopDirectCalls) {
          if (needsInitParam) {
            c.named.remove(paramName);
            c.named[initParamName!] = Lit(fx.binder);
            dd.elementType = 'bool';
            for (var i = 0; i < dd.items.length; i++) {
              final raw = (dd.items[i] as Lit).code;
              final o = raw.substring(1, raw.length - 1);
              dd.items[i] = Lit('${initValOf(o, effToggle)}');
            }
          } else {
            c.named.remove(paramName);
            final rep = ForX.repeat(dd.items.length, fx.body);
            X swapFx(X x) => identical(x, fx)
                ? rep
                : switch (x) {
                    Ref r => () {
                      if (r.call != null) {
                        r.call = swapFx(r.call!) as Call;
                      } else {
                        r.body = swapFx(r.body);
                      }
                      return r;
                    }(),
                    Call cc => cc.rebuild(
                      pos: [for (final p in cc.pos) swapFx(p)],
                      named: {for (final e in cc.named.entries) e.key: swapFx(e.value)},
                    ),
                    ListX l => l.rebuild([for (final i in l.items) swapFx(i)]),
                    Named nm => Named(nm.name, swapFx(nm.inner)),
                    Fn fn => Fn(fn.params, swapFx(fn.body)),
                    Then t => Then(swapFx(t.target), t.suffix),
                    Pick p => Pick([for (final (bp, v) in p.runs) (bp, swapFx(v))], p.tokens),
                    Cond cd => cd.withItem(swapFx(cd.item)),
                    ForX f2 => f2.withParts(f2.data == null ? null : swapFx(f2.data!), swapFx(f2.body)),
                    RecordX r => RecordX([for (final (k, v) in r.fields) (k, swapFx(v))]),
                    _ => x,
                  };
            if (_tree != null) _tree = swapFx(_tree!);
            for (final other in _defs) {
              other.body = swapFx(other.body);
            }
            _dataDecls.remove(dd);
          }
        }
        for (final (_, c, dd, field) in loopRecordCalls) {
          if (needsInitParam) {
            final expr = (c.named.remove(paramName)! as Lit).code;
            final binder = expr.substring(0, expr.indexOf('.'));
            c.named[initParamName!] = Lit('$binder.$initParamName');
            dd.elementType = dd.elementType.replaceFirst(
              RegExp('\\bString\\s+${RegExp.escape(field)}\\b'),
              'bool $initParamName',
            );
            for (var i = 0; i < dd.items.length; i++) {
              final rec = dd.items[i] as RecordX;
              dd.items[i] = RecordX([
                for (final (k, v) in rec.fields)
                  if (k == field)
                    (initParamName, Lit('${initValOf((v as Lit).code.substring(1, v.code.length - 1), effToggle)}'))
                  else
                    (k, v),
              ]);
            }
          } else {
            c.named.remove(paramName);
            final firstRec = dd.items.first as RecordX;
            if (firstRec.fields.length > 1) {
              dd.elementType = dd.elementType
                  .replaceFirst(RegExp(',\\s*String\\s+${RegExp.escape(field)}\\b'), '')
                  .replaceFirst(RegExp('\\bString\\s+${RegExp.escape(field)}\\s*,\\s*'), '');
              for (var i = 0; i < dd.items.length; i++) {
                final rec = dd.items[i] as RecordX;
                dd.items[i] = RecordX([
                  for (final (k, v) in rec.fields)
                    if (k != field) (k, v),
                ]);
              }
            }
          }
        }
      }
    }

    // Prune unwritable parameterized pointer atoms (e.g. `:focus-visible` on a
    // hidden `.sr-only` radio input) so they fold statically to `false` instead
    // of allocating dead `.flag(...)` entries on the state controller.
    final deadDynamicPointerKeys = <(_Def, String, String)>{};
    for (final d in _defs) {
      for (final entry in d.owners.entries) {
        final owner = entry.key;
        final paramName = entry.value;
        final readA = defOwnerReadAtoms[(d, owner)];
        if (readA == null) continue;
        final writeA = defOwnerWrittenAtoms[(d, owner)] ?? const <String>{};
        final passed = passedOwnersByDefParam[(d, paramName)];
        for (final base in readA) {
          if (!localPointerAtoms.contains(base)) continue;
          if (localDefField.containsKey((d, owner, base))) continue;
          final anyWritten =
              writeA.contains(base) ||
              writtenBoolKeys.contains((owner, base)) ||
              (passed != null && passed.any((o) => writtenBoolKeys.contains((o, base))));
          if (!anyWritten) {
            deadDynamicPointerKeys.add((d, owner, base));
          }
        }
      }
    }
    if (deadDynamicPointerKeys.isNotEmpty) {
      dynamicOwners.removeWhere((k) {
        final sep = k.indexOf(':');
        if (sep <= 0) return false;
        final owner = k.substring(0, sep);
        final base = k.substring(sep + 1);
        if (!localPointerAtoms.contains(base)) return false;
        final users = [
          for (final d in _defs)
            if (d.owners.containsKey(owner) && (defOwnerReadAtoms[(d, owner)]?.contains(base) ?? false)) d,
        ];
        return users.isNotEmpty && users.every((d) => deadDynamicPointerKeys.contains((d, owner, base)));
      });
    }

    // 6b.2: Non-parameterized self-contained hover/press/focus/toggle states inside a single `_Def`.
    for (final key in readBoolKeys.toList()) {
      if (!writtenBoolKeys.contains(key)) continue;
      final (owner, baseAtom) = key;
      if (!allLocalizableAtoms.contains(baseAtom)) continue;
      if (groupSlotsByOwner.containsKey(owner) || animPauseOwners.contains(owner) || ownerInLoop.contains(owner)) {
        continue;
      }
      final defs = ownerDefs[owner];
      if (defs == null || defs.length != 1 || defs.single == null) continue;
      final d = defs.single!;
      if (d.owners.containsKey(owner) || !canPromoteDef(d)) continue;
      final field = claimLocalField(d, baseAtom);
      final initVal = switch (baseAtom) {
        'checked' => ownerInitialChecked[owner] ?? false,
        'open' => ownerInitialOpen[owner] ?? false,
        _ => false,
      };
      d.localDisclosures.add(_LocalDisclosureSlot(field, '$initVal'));
      localDefField[(d, owner, baseAtom)] = field;
      readBoolKeys.remove(key);
    }

    // 7. Allocate clean, strongly-typed `ValueNotifier` slots for every remaining
    //    group and boolean state variable, plus local fields (or per-iteration
    //    `_LocalNotifier` / indexed `ValueNotifier<Set<int>>` isolation for
    //    loop-owned states) and notifier fallback for canonicalized `localToggle` /
    //    `localGroup` `StateOwner`s.
    final usedFieldNames = DartNames({
      ...Emitter._reservedParams,
      'dispose',
      'flag',
      'of',
      'controller',
      'child',
      '_flags',
      '_initialTrueFlags',
      for (final b in loopBinders) ...[b, if (b.startsWith('_')) b.substring(1)],
    });
    final localLoopVarNames = DartNames({
      ...Emitter._reservedParams,
      'context',
      'widget',
      'key',
      'child',
      'value',
      'state',
      'setState',
      'build',
      '_',
      '__',
      ...loopBinders,
      for (final d in _defs) ...[
        for (final p in d.params) p.$1,
        for (final s in d.localStates) ...s.fieldNames,
        for (final g in d.localGroups) g.fieldName,
        for (final dis in d.localDisclosures) dis.fieldName,
      ],
    });
    final groupSlots = <String, _PureStateSlot>{};
    final boolSlots = <(String, String), _PureStateSlot>{};
    final boolSetSlots =
        <(String, String), ({String fieldName, String keyType, String keyExpr, String tmpVar, bool initialBool, String ownerName})>{};
    String freshLoopTmp(Iterable<String> avoid) {
      final blocked = {...avoid, ...loopBinders};
      for (final c in const ['k', 'j', 'm', 'n', 'idx']) {
        if (!blocked.contains(c)) return c;
      }
      var s = 2;
      while (blocked.contains('idx$s')) {
        s++;
      }
      return 'idx$s';
    }
    final loopCallNotifiers =
        Map<Call, List<({String owner, String atom, String varName, bool initialBool, bool isAutoPopover, bool isEscapeDialog})>>.identity();
    final loopWrapNotifiers =
        Map<Call, List<({String owner, String atom, String varName, bool initialBool, bool isAutoPopover, bool isEscapeDialog})>>.identity();
    final localToggleBinding =
        Map<Call, ({bool isLocal, bool isLoopLocal, String field, X initArg})>.identity();
    final localGroupBinding = Map<Call, ({bool isLocal, bool isLoopLocal, String field, int initInt})>.identity();
    var emittedLocalNotifier = false;
    var emittedLocalHover = false;
    var emittedLocalHoverCursor = false;
    var emittedLocalHoverNotifier = false;
    var emittedLocalPress = false;
    var emittedLocalPressNotifier = false;
    var emittedSetHover = false;
    var emittedSetHoverCursor = false;
    var emittedSetPress = false;
    var emittedSetFocus = false;
    var emittedSetFocusAtom = false;
    var emittedSetFocusVisibleAtom = false;
    var emittedSetFocusWithinAtom = false;
    var emittedSetFocusWithinOnly = false;

    for (final e in scopedToggleCalls.entries) {
      final c = e.key;
      final info = e.value;
      final d = info.curDef;
      final initBool = info.initX is Lit && (info.initX as Lit).code == 'true';
      final initArg = (d != null && d.subst[info.initX] is Param) ? info.initX : Lit('$initBool');
      if (d != null && !info.inLoop && canPromoteDef(d)) {
        final field = claimLocalField(d, 'checked');
        final mapped = d.subst[info.initX];
        if (mapped is Param) {
          d.localDisclosures.add(_LocalDisclosureSlot(field, 'widget.${mapped.name}', isLate: true));
        } else {
          final initCode = initBool ? 'true' : 'false';
          d.localDisclosures.add(_LocalDisclosureSlot(field, initCode));
        }
        localToggleBinding[c] = (isLocal: true, isLoopLocal: false, field: field, initArg: initArg);
      } else if (info.inLoop) {
        final field = localLoopVarNames.claim('itemChecked');
        localToggleBinding[c] = (isLocal: false, isLoopLocal: true, field: field, initArg: initArg);
      } else {
        final field = usedFieldNames.claim('itemChecked');
        final key = ('~lt_${localToggleBinding.length}', 'checked');
        boolSlots[key] = _PureStateSlot(
          fieldName: field,
          isGroup: false,
          initialInt: 0,
          initialBool: initBool,
        );
        if (d != null) slotUsageInDefs.add('b:${key.$1}:${key.$2}');
        localToggleBinding[c] = (isLocal: false, isLoopLocal: false, field: field, initArg: initArg);
      }
    }

    for (final e in scopedGroupCalls.entries) {
      final c = e.key;
      final info = e.value;
      final d = info.curDef;
      if (d != null && !info.inLoop && canPromoteDef(d)) {
        final field = claimLocalField(d, 'aria-selected');
        d.localGroups.add(_LocalGroupSlot(field, info.initIdx));
        localGroupBinding[c] = (isLocal: true, isLoopLocal: false, field: field, initInt: info.initIdx);
      } else if (info.inLoop) {
        final field = localLoopVarNames.claim('groupIndex');
        localGroupBinding[c] = (isLocal: false, isLoopLocal: true, field: field, initInt: info.initIdx);
      } else {
        final field = usedFieldNames.claim('groupIndex');
        final gKey = '~lg_${localGroupBinding.length}';
        groupSlots[gKey] = _PureStateSlot(
          fieldName: field,
          isGroup: true,
          initialInt: info.initIdx,
          initialBool: false,
        );
        if (d != null) slotUsageInDefs.add('g:$gKey');
        localGroupBinding[c] = (isLocal: false, isLoopLocal: false, field: field, initInt: info.initIdx);
      }
    }

    String atomSuffix(String baseAtom) => switch (baseAtom) {
      'hover' => 'Hovered',
      'active' => 'Pressed',
      'focus' => 'Focused',
      'focus-visible' => 'FocusVisible',
      'focus-within' => 'FocusWithin',
      'checked' => 'Checked',
      'open' => 'Open',
      'popover-open' => 'Open',
      'modal' => 'Open',
      'placeholder-shown' => 'Empty',
      'disabled' => 'Disabled',
      'indeterminate' => 'Indeterminate',
      _ => Emitter._cap(Emitter._words(baseAtom) ?? 'active'),
    };

    String cleanOwnerPrefix(String owner) {
      final bare = owner.replaceFirst(RegExp(r'^_+'), '');
      if (bare.isEmpty) return 'item';
      return bare[0].toLowerCase() + bare.substring(1);
    }

    String loopLocalVarBase(String owner, String baseAtom) {
      if (owner.startsWith('_el')) {
        return switch (baseAtom) {
          'hover' => 'hovered',
          'active' => 'pressed',
          'focus' => 'focused',
          'focus-visible' => 'focusVisible',
          'focus-within' => 'focusWithin',
          'checked' => 'checked',
          'open' => 'open',
          'popover-open' => 'open',
          'modal' => 'open',
          'placeholder-shown' => 'empty',
          'disabled' => 'disabled',
          'indeterminate' => 'indeterminate',
          _ => Emitter._words(baseAtom) ?? 'active',
        };
      }
      return '${cleanOwnerPrefix(owner)}${atomSuffix(baseAtom)}';
    }

    final defNamesForWrap = {for (final d in _defs) d.name};

    bool exprTouchesOwner(X root, String targetOwner) {
      final seenExpr = Set<X>.identity();
      final prefix = '$targetOwner:';
      bool keyMentions(String raw) {
        for (final part in raw.split(' ')) {
          if (part.startsWith(prefix)) return true;
        }
        return false;
      }

      bool check(X x) {
        if (!seenExpr.add(x)) return false;
        return switch (x) {
          Ref r => check(r.call ?? r.body),
          Sel s => check(s.flag) || check(s.on) || check(s.off),
          Call c when c.name == 'StateOwner' =>
            (c.named['id'] is Lit && (c.named['id']! as Lit).code == str(targetOwner)) ||
                c.pos.any(check) ||
                c.named.values.any(check),
          Call c when c.name == 'StateToggle' =>
            (c.named['toggle'] is Lit &&
                    (c.named['toggle']! as Lit).code.length >= 2 &&
                    keyMentions(
                      (c.named['toggle']! as Lit).code.substring(1, (c.named['toggle']! as Lit).code.length - 1),
                    )) ||
                c.pos.any(check) ||
                c.named.values.any(check),
          Call c when c.name == 'CssStates.activate' && c.pos.length >= 2 && c.pos[1] is Lit =>
            ((c.pos[1] as Lit).code.length >= 2 &&
                    keyMentions((c.pos[1] as Lit).code.substring(1, (c.pos[1] as Lit).code.length - 1))) ||
                c.pos.any(check) ||
                c.named.values.any(check),
          Call c when c.name == 'CssStates.setOwnerState' && c.pos.length >= 2 && c.pos[1] is Lit =>
            (c.pos[1] as Lit).code == str(targetOwner) || c.pos.any(check) || c.named.values.any(check),
          Call c when c.name == 'context.stateOf' && c.pos.length >= 3 && c.pos[0] is Lit && c.pos[2] is MapX =>
            (c.pos[0] as Lit).code == str(targetOwner) ||
                (c.pos[2] as MapX).keys.any(keyMentions) ||
                c.pos.any(check) ||
                c.named.values.any(check),
          Call c when c.name == 'context.state' && c.pos.length >= 2 && c.pos.last is MapX =>
            (c.pos.last as MapX).keys.any(keyMentions) || c.pos.any(check) || c.named.values.any(check),
          Call c => c.pos.any(check) || c.named.values.any(check),
          MapX m => m.items.any(check),
          ListX l => l.items.any(check),
          Named nm => check(nm.inner),
          Fn f => check(f.body),
          Then t => check(t.target),
          Pick p => p.runs.any((r) => check(r.$2)),
          Cond c =>
            RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test).any((m) => keyMentions(m[1]!)) || check(c.item),
          ForX fx => (fx.data != null && check(fx.data!)) || check(fx.body),
          RecordX r => r.fields.any((f) => check(f.$2)),
          Lit _ || Param _ || Tap _ || Tok _ => false,
        };
      }

      return check(root);
    }

    Call? findWrapTargetForLoopOwner(ForX fx, String targetOwner) {
      X cur = fx.body;
      while (true) {
        switch (cur) {
          case Ref r when r.call == null:
            cur = r.body;
          case Named nm:
            cur = nm.inner;
          case Cond c:
            if (RegExp(r"context\.isOn\('([^']*)'\)")
                .allMatches(c.test)
                .any((m) => m[1]!.split(' ').any((p) => p.startsWith('$targetOwner:')))) {
              return null;
            }
            cur = c.item;
          case Call c:
            if (c.name != 'StateOwner' &&
                c.name != 'StateToggle' &&
                c.name != 'HtmlLink' &&
                _isWrapSafeWidget(c, defNamesForWrap)) {
              return c;
            }
            final ch = c.named['child'];
            if (ch == null) return null;
            if (c.pos.any((p) => exprTouchesOwner(p, targetOwner))) return null;
            for (final e in c.named.entries) {
              if (e.key != 'child' && exprTouchesOwner(e.value, targetOwner)) return null;
            }
            cur = ch;
          default:
            return null;
        }
      }
    }

    // Isolate loop-owned boolean state per iteration instead of sharing one
    // screen-level ValueNotifier across all loop iterations.
    for (final key in readBoolKeys.toList()) {
      if (!writtenBoolKeys.contains(key)) continue;
      final (owner, baseAtom) = key;
      if (!ownerWrittenInLoop.contains(owner)) continue;
      if (groupSlotsByOwner.containsKey(owner) || animPauseOwners.contains(owner)) continue;
      final defs = ownerDefs[owner];
      if (defs == null || defs.length != 1) continue;
      final singleDef = defs.single;
      if (singleDef != null && singleDef.owners.containsKey(owner)) continue;
      final isPop = baseAtom == 'popover-open' && autoPopoverOwners.contains(owner);
      final isEscDlg = baseAtom == 'modal' && escapeDialogOwners.contains(owner);
      final initVal = switch (baseAtom) {
        'checked' => ownerInitialChecked[owner] ?? false,
        'open' => ownerInitialOpen[owner] ?? false,
        'popover-open' => ownerInitialPopover[owner] ?? false,
        'placeholder-shown' => true,
        _ => false,
      };
      final calls = ownerCallsByOwner[owner];
      final touches = ownerTouchCalls[owner];
      if (calls != null &&
          calls.isNotEmpty &&
          calls.every(loopOwnerCalls.contains) &&
          touches != null &&
          touches.every((t) => t != null && calls.contains(t))) {
        for (final c in calls) {
          final vName = localLoopVarNames.claim(loopLocalVarBase(owner, baseAtom));
          (loopCallNotifiers[c] ??= []).add((
            owner: owner,
            atom: baseAtom,
            varName: vName,
            initialBool: initVal,
            isAutoPopover: isPop,
            isEscapeDialog: isEscDlg,
          ));
        }
        readBoolKeys.remove(key);
        slotUsageInRoot.remove('b:$owner:$baseAtom');
        slotUsageInDefs.remove('b:$owner:$baseAtom');
        continue;
      }
      final loops = ownerLoops[owner];
      if (loops == null || loops.isEmpty || loops.contains(null)) continue;
      if (loops.length == 1) {
        final target = findWrapTargetForLoopOwner(loops.single!, owner);
        if (target != null) {
          final vName = localLoopVarNames.claim(loopLocalVarBase(owner, baseAtom));
          (loopWrapNotifiers[target] ??= []).add((
            owner: owner,
            atom: baseAtom,
            varName: vName,
            initialBool: initVal,
            isAutoPopover: isPop,
            isEscapeDialog: isEscDlg,
          ));
          readBoolKeys.remove(key);
          slotUsageInRoot.remove('b:$owner:$baseAtom');
          slotUsageInDefs.remove('b:$owner:$baseAtom');
          continue;
        }
      }
      final writePaths = ownerWriteLoopPaths[owner];
      final readPaths = ownerReadLoopPaths[owner];
      if (!isPop &&
          !isEscDlg &&
          !ownerUnkeyableWritePath.contains(owner) &&
          !ownerUnkeyableReadPath.contains(owner) &&
          writePaths != null &&
          writePaths.length == 1) {
        final wPath = writePaths.values.single;
        final wBinders = {for (final p in wPath) p.binder};
        var readsValid = true;
        final avoidTmp = <String>{...wBinders};
        for (final rPath in readPaths?.values ?? const <List<({String binder, bool isInt})>>[]) {
          if (rPath.length < wPath.length) {
            readsValid = false;
            break;
          }
          for (var i = 0; i < wPath.length; i++) {
            if (rPath[i].binder != wPath[i].binder || rPath[i].isInt != wPath[i].isInt) {
              readsValid = false;
              break;
            }
          }
          if (!readsValid) break;
          for (var i = wPath.length; i < rPath.length; i++) {
            if (wBinders.contains(rPath[i].binder)) {
              readsValid = false;
              break;
            }
            avoidTmp.add(rPath[i].binder);
          }
          if (!readsValid) break;
        }
        if (readsValid) {
          final keyType = wPath.length == 1
              ? (wPath.single.isInt ? 'int' : 'Object?')
              : '(${[for (final p in wPath) p.isInt ? 'int' : 'Object?'].join(', ')})';
          final keyExpr = wPath.length == 1
              ? wPath.single.binder
              : '(${[for (final p in wPath) p.binder].join(', ')})';
          final tmpVar = freshLoopTmp(avoidTmp);
          final field = usedFieldNames.claim('${cleanOwnerPrefix(owner)}${atomSuffix(baseAtom)}');
          boolSetSlots[key] = (
            fieldName: field,
            keyType: keyType,
            keyExpr: keyExpr,
            tmpVar: tmpVar,
            initialBool: initVal,
            ownerName: owner,
          );
          readBoolKeys.remove(key);
        }
      }
    }

    for (final gName in usedGroupNames) {
      final firstOwner = _stateGroups[gName]?.first.split(':').first ?? gName;
      final baseName = gName.startsWith('radio')
          ? '${cleanOwnerPrefix(firstOwner)}Index'
          : (gName.startsWith('details') ? '${cleanOwnerPrefix(firstOwner)}OpenIndex' : cleanOwnerPrefix(gName));
      final field = usedFieldNames.claim(baseName);
      groupSlots[gName] = _PureStateSlot(
        fieldName: field,
        isGroup: true,
        initialInt: groupInitIdx[gName] ?? -1,
        initialBool: false,
        toggleOff: groupToggleOff[gName] ?? false,
      );
    }

    for (final key in readBoolKeys) {
      if (!writtenBoolKeys.contains(key)) continue;
      final (owner, baseAtom) = key;
      final isPop = baseAtom == 'popover-open' && autoPopoverOwners.contains(owner);
      final isEscDlg = baseAtom == 'modal' && escapeDialogOwners.contains(owner);
      final initVal = switch (baseAtom) {
        'checked' => ownerInitialChecked[owner] ?? false,
        'open' => ownerInitialOpen[owner] ?? false,
        'popover-open' => ownerInitialPopover[owner] ?? false,
        'placeholder-shown' => true,
        _ => false,
      };
      final field = usedFieldNames.claim('${cleanOwnerPrefix(owner)}${atomSuffix(baseAtom)}');
      boolSlots[key] = _PureStateSlot(
        fieldName: field,
        isGroup: false,
        initialInt: 0,
        initialBool: initVal,
        isAutoPopover: isPop,
        isEscapeDialog: isEscDlg,
        ownerName: owner,
      );
    }

    // 6c. Replace remaining statically-resolvable dynamic `.flag('$id:atom')`
    //     parameters with strongly-typed `ValueNotifier<bool>` parameters backed
    //     by named controller slots (zero stringly-typed `_flags` map lookups).
    final typedNotifierParam = <(_Def, String, String), String>{};
    final typedAutoPopoverParams = <(_Def, String)>{};
    final typedEscapeDialogParams = <(_Def, String)>{};
    final typedParamByDefParam = <(_Def, String, String), String>{};
    final pendingNotifierCallRewrites = <(Call, _Def?, String, String, String, String?)>[];
    String notifierParamBase(String atom) => switch (atom) {
      'hover' => 'hovered',
      'active' => 'pressed',
      'focus' => 'focused',
      'focus-visible' => 'focusVisible',
      'focus-within' => 'focusWithin',
      'checked' => 'checked',
      'open' => 'open',
      'modal' => 'open',
      'popover-open' => 'open',
      'placeholder-shown' => 'empty',
      _ => Emitter._words(atom) ?? 'flag',
    };
    _PureStateSlot ensureBoolSlot(String owner, String baseAtom) => boolSlots.putIfAbsent((owner, baseAtom), () {
      final isPop = baseAtom == 'popover-open' && autoPopoverOwners.contains(owner);
      final isEscDlg = baseAtom == 'modal' && escapeDialogOwners.contains(owner);
      final initVal = switch (baseAtom) {
        'checked' => ownerInitialChecked[owner] ?? false,
        'open' => ownerInitialOpen[owner] ?? false,
        'popover-open' => ownerInitialPopover[owner] ?? false,
        'placeholder-shown' => true,
        _ => false,
      };
      final field = usedFieldNames.claim('${cleanOwnerPrefix(owner)}${atomSuffix(baseAtom)}');
      return _PureStateSlot(
        fieldName: field,
        isGroup: false,
        initialInt: 0,
        initialBool: initVal,
        isAutoPopover: isPop,
        isEscapeDialog: isEscDlg,
        ownerName: owner,
      );
    });
    if (dynamicOwners.isNotEmpty) {
      final dynAtomsByDefParam = <String, Set<(_Def, String)>>{};
      for (final d in _defs) {
        for (final entry in d.owners.entries) {
          final repOwner = entry.key;
          final paramName = entry.value;
          final readA = defOwnerReadAtoms[(d, repOwner)] ?? const <String>{};
          final writeA = defOwnerWrittenAtoms[(d, repOwner)] ?? const <String>{};
          for (final atom in {...readA, ...writeA}) {
            if (!dynamicOwners.contains('$repOwner:$atom')) continue;
            if (localDefField.containsKey((d, repOwner, atom))) continue;
            if (deadDynamicPointerKeys.contains((d, repOwner, atom))) continue;
            if (groupSlotByKey.containsKey('$repOwner:$atom') ||
                groupSlotByKey.containsKey('$repOwner:not(:$atom)')) {
              continue;
            }
            dynAtomsByDefParam.putIfAbsent(atom, () => <(_Def, String)>{}).add((d, paramName));
          }
        }
      }

      final touchedDefParams = <(_Def, String)>{};
      for (final MapEntry(key: atom, value: seeds) in dynAtomsByDefParam.entries) {
        // Backward closure along `forwardedEdges` so parent→child forwarded owner
        // chains promote together to strongly-typed `ValueNotifier<bool>` params.
        final closure = <(_Def, String)>{...seeds};
        var grew = true;
        while (grew) {
          grew = false;
          for (final (src, dst) in forwardedEdges) {
            if (closure.contains(dst) && closure.add(src)) grew = true;
          }
        }
        // Partition `closure` into undirected connected components.
        final remaining = <(_Def, String)>{...closure};
        while (remaining.isNotEmpty) {
          final start = remaining.first;
          final comp = <(_Def, String)>{start};
          remaining.remove(start);
          var cGrew = true;
          while (cGrew) {
            cGrew = false;
            for (final (src, dst) in forwardedEdges) {
              if (comp.contains(src) && remaining.remove(dst)) {
                comp.add(dst);
                cGrew = true;
              } else if (comp.contains(dst) && remaining.remove(src)) {
                comp.add(src);
                cGrew = true;
              }
            }
          }

          final compDefs = {for (final (u, _) in comp) u.name: u};
          final compParamsByDef = <String, Set<String>>{};
          for (final (u, up) in comp) {
            compParamsByDef.putIfAbsent(u.name, () => <String>{}).add(up);
          }
          final callSites = <(Call, _Def?, _Def, String, String?, (_Def, String)?)>[];
          var compOk = true;

          void collectCompCalls(X root, _Def? callerDef, Map<X, X> subst) {
            final seen = Map<X, Set<String>>.identity();
            final callerStringParams = callerDef == null
                ? const <String>{}
                : {for (final p in callerDef.params) if (p.$2 == 'String') p.$1};
            void walk(X x, {Map<String, String> renames = const {}}) {
              if (!compOk || subst.containsKey(x)) return;
              final renSig = renames.isEmpty ? '' : [for (final e in renames.entries) '${e.key}>${e.value}'].join(',');
              if (!(seen[x] ??= <String>{}).add(renSig)) return;
              switch (x) {
                case Ref r:
                  walk(r.call ?? r.body, renames: renames);
                case Sel s:
                  walk(s.flag, renames: renames);
                  walk(s.on, renames: pushSelRenames(renames, s, true));
                  walk(s.off, renames: pushSelRenames(renames, s, false));
                case ForX f:
                  if (f.data != null) walk(f.data!, renames: renames);
                  walk(f.body, renames: renames);
                case Call c:
                  if (compParamsByDef[c.name] case final uParams?) {
                    final targetDef = compDefs[c.name]!;
                    for (final uParam in uParams) {
                      final rawArg = c.named[uParam];
                      final arg = rawArg == null ? null : (subst[rawArg] ?? rawArg);
                      if (arg is Param && callerDef != null && callerStringParams.contains(arg.name)) {
                        if (comp.contains((callerDef, arg.name))) {
                          callSites.add((c, callerDef, targetDef, uParam, null, (callerDef, arg.name)));
                        } else {
                          compOk = false;
                        }
                      } else if (arg is Lit && callerDef != null && callerStringParams.contains(arg.code)) {
                        if (comp.contains((callerDef, arg.code))) {
                          callSites.add((c, callerDef, targetDef, uParam, null, (callerDef, arg.code)));
                        } else {
                          compOk = false;
                        }
                      } else if (arg is Lit &&
                          arg.code.length >= 2 &&
                          arg.code.startsWith("'") &&
                          arg.code.endsWith("'")) {
                        final rawStr0 = arg.code.substring(1, arg.code.length - 1);
                        final rawStr = renames[rawStr0] ?? rawStr0;
                        final fwdParam = callerDef?.owners[rawStr];
                        if (callerDef != null && fwdParam != null) {
                          if (comp.contains((callerDef, fwdParam))) {
                            callSites.add((c, callerDef, targetDef, uParam, null, (callerDef, fwdParam)));
                          } else {
                            compOk = false;
                          }
                        } else if (ownerInLoop.contains(rawStr)) {
                          compOk = false;
                        } else {
                          callSites.add((c, callerDef, targetDef, uParam, rawStr, null));
                        }
                      } else {
                        compOk = false;
                      }
                    }
                  }
                  for (final p in c.pos) {
                    walk(p, renames: renames);
                  }
                  for (final v in c.named.values) {
                    walk(v, renames: renames);
                  }
                case MapX m:
                  for (final i in m.items) {
                    walk(i, renames: renames);
                  }
                case ListX l:
                  for (final i in l.items) {
                    walk(i, renames: renames);
                  }
                case Named nm:
                  walk(nm.inner, renames: renames);
                case Fn f:
                  walk(f.body, renames: renames);
                case Then t:
                  walk(t.target, renames: renames);
                case Pick p:
                  for (final (_, v) in p.runs) {
                    walk(v, renames: renames);
                  }
                case Cond c:
                  walk(c.item, renames: renames);
                case RecordX r:
                  for (final (_, v) in r.fields) {
                    walk(v, renames: renames);
                  }
                case Lit _ || Param _ || Tap _ || Tok _:
              }
            }

            walk(root);
          }

          if (_tree != null) collectCompCalls(_tree!, null, const {});
          for (final other in _defs) {
            collectCompCalls(other.body, other, other.subst);
          }
          if (!compOk || !callSites.any((s) => s.$5 != null)) continue;

          // Claim a `ValueNotifier<bool>` param on every `(u, uParam)` in `comp`.
          for (final (u, uParam) in comp) {
            final existing = typedParamByDefParam[(u, uParam, atom)];
            final nParam = existing ?? () {
              final taken = <String>{
                'context',
                'width',
                'height',
                'size',
                'styles',
                'pictures',
                'state',
                for (final p in u.params) p.$1,
                for (final s in u.localStates) ...s.fieldNames,
                for (final g in u.localGroups) g.fieldName,
                for (final dis in u.localDisclosures) dis.fieldName,
              };
              final base = notifierParamBase(atom);
              var cand = base;
              var n = 2;
              while (!taken.add(cand)) {
                cand = '$base${n++}';
              }
              u.params.add((cand, 'ValueNotifier<bool>'));
              typedParamByDefParam[(u, uParam, atom)] = cand;
              return cand;
            }();
            touchedDefParams.add((u, uParam));
            final concretePopOwners = [
              for (final cs in callSites)
                if (cs.$5 != null) cs.$5!,
            ];
            final isTypedAutoPop =
                atom == 'popover-open' &&
                concretePopOwners.isNotEmpty &&
                concretePopOwners.every(autoPopoverOwners.contains);
            if (isTypedAutoPop) typedAutoPopoverParams.add((u, nParam));
            final isTypedEscDlg =
                atom == 'modal' &&
                concretePopOwners.isNotEmpty &&
                concretePopOwners.every(escapeDialogOwners.contains);
            if (isTypedEscDlg) typedEscapeDialogParams.add((u, nParam));
            for (final oe in u.owners.entries) {
              if (oe.value == uParam) {
                typedNotifierParam[(u, oe.key, atom)] = nParam;
                dynamicOwners.remove('${oe.key}:$atom');
              }
            }
          }
          for (final (c, callerDef, targetDef, uParam, concrete, fwdFrom) in callSites) {
            final nParam = typedParamByDefParam[(targetDef, uParam, atom)]!;
            if (concrete != null) {
              ensureBoolSlot(concrete, atom);
              if (callerDef != null) slotUsageInDefs.add('b:$concrete:$atom');
              pendingNotifierCallRewrites.add((c, callerDef, nParam, concrete, atom, null));
            } else {
              final (fDef, fParam) = fwdFrom!;
              final callerNParam = typedParamByDefParam[(fDef, fParam, atom)]!;
              pendingNotifierCallRewrites.add((c, callerDef, nParam, '', atom, callerNParam));
            }
          }
        }
      }

      // Remove `String *Id` params that are no longer needed after Phase 6c!
      final removedDefParams = <(_Def, String)>{};
      var remChanged = true;
      while (remChanged) {
        remChanged = false;
        for (final (u, uParam) in touchedDefParams) {
          if (removedDefParams.contains((u, uParam))) continue;
          final ownersForParam = [
            for (final e in u.owners.entries)
              if (e.value == uParam) e.key,
          ];
          final usedNonOwner = u.subst.entries.any(
            (e) =>
                e.value is Param &&
                (e.value as Param).name == uParam &&
                !ownersForParam.any((ro) => e.key is Lit && ((e.key as Lit).code == "'$ro'" || (e.key as Lit).code.startsWith("'$ro:"))),
          );
          if (usedNonOwner) continue;
          final passed = passedOwnersByDefParam[(u, uParam)] ?? const <String>{};
          if (ownersForParam.any(groupSlotsByOwner.containsKey) || passed.any(groupSlotsByOwner.containsKey)) {
            continue;
          }
          final stillDyn = ownersForParam.any(
            (ro) => dynamicOwners.any((k) => k.startsWith('$ro:')),
          );
          if (stillDyn) continue;
          final stillForwarded = forwardedEdges.any(
            (edge) =>
                identical(edge.$1.$1, u) &&
                edge.$1.$2 == uParam &&
                !removedDefParams.contains(edge.$2) &&
                edge.$2.$1.params.any((p) => p.$1 == edge.$2.$2),
          );
          if (stillForwarded) continue;
          removedDefParams.add((u, uParam));
          remChanged = true;
          for (final ro in ownersForParam) {
            u.owners.remove(ro);
          }
          u.subst.removeWhere((k, v) => v is Param && v.name == uParam);
          u.params.removeWhere((p) => p.$1 == uParam);
          void stripCalls(X root) {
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
                case ForX f:
                  if (f.data != null) walk(f.data!);
                  walk(f.body);
                case Call c:
                  if (c.name == u.name) c.named.remove(uParam);
                  c.pos.forEach(walk);
                  c.named.values.forEach(walk);
                case MapX m:
                  m.items.forEach(walk);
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
                case RecordX r:
                  for (final (_, v) in r.fields) {
                    walk(v);
                  }
                case Lit _ || Param _ || Tap _ || Tok _:
              }
            }

            walk(root);
          }

          if (_tree != null) stripCalls(_tree!);
          for (final other in _defs) {
            stripCalls(other.body);
          }
        }
      }
    }

      final hasDynamicFlags = dynamicOwners.isNotEmpty;
      final hasAnySlots = groupSlots.isNotEmpty || boolSlots.isNotEmpty || boolSetSlots.isNotEmpty || hasDynamicFlags;
      final activeSlotKeys = <String>{
        for (final g in groupSlots.keys) 'g:$g',
        for (final k in boolSlots.keys) 'b:${k.$1}:${k.$2}',
        for (final k in boolSetSlots.keys) 'b:${k.$1}:${k.$2}',
      };
      final needsScope =
          hasAnySlots &&
          (hasDynamicFlags ||
              _animSpecs.isNotEmpty ||
              slotUsageInDefs.contains('__anim__') ||
              slotUsageInDefs.any(activeSlotKeys.contains));
    final controllerClass = '_${screenClass}StateController';
    final scopeClass = '_${screenClass}StateScope';
    final helperNames = DartNames({
      ..._libraryReservedNames(),
      controllerClass,
      scopeClass,
      ...loopBinders,
    });
    String claimStatefulHelper(String base) {
      if (!helperNames.contains(base) && !helperNames.contains('${base}State')) {
        helperNames.claim(base);
        helperNames.claim('${base}State');
        return base;
      }
      for (var n = 2; ; n++) {
        final cand = '$base$n';
        if (!helperNames.contains(cand) && !helperNames.contains('${cand}State')) {
          helperNames.claim(cand);
          helperNames.claim('${cand}State');
          return cand;
        }
      }
    }

    final localNotifierClass = claimStatefulHelper('_LocalNotifier');
    final localHoverClass = claimStatefulHelper('_LocalHoverRegion');
    final localPressClass = claimStatefulHelper('_LocalPressRegion');
    final setHoverClass = claimStatefulHelper('_SetHoverRegion');
    final setPressClass = claimStatefulHelper('_SetPressRegion');
    final setFocusClass = claimStatefulHelper('_SetFocusRegion');
    final defNames = {for (final d in _defs) d.name};

    String setBoolSetExpr(String nf, String keyExpr, String tmpVar, String rhs, bool initialBool) {
      final addExpr = '{...$nf.value, $keyExpr}';
      final remExpr = '{for (final $tmpVar in $nf.value) if ($tmpVar != $keyExpr) $tmpVar}';
      if (rhs == 'true') return initialBool ? '$nf.value = $remExpr' : '$nf.value = $addExpr';
      if (rhs == 'false') return initialBool ? '$nf.value = $addExpr' : '$nf.value = $remExpr';
      return initialBool
          ? '$nf.value = ($rhs) ? $remExpr : $addExpr'
          : '$nf.value = ($rhs) ? $addExpr : $remExpr';
    }

    // Allocate clean typed `bool` widget parameters for `_Def`s that read or
    // forward ambient enclosing `StateOwner` states (`hovered`, `pressed`, ...).
    const ambientAtomOrder = ['hover', 'active', 'focus', 'focus-visible', 'focus-within', 'checked', 'open'];
    String ambientParamBase(String atom) => switch (atom) {
      'hover' => 'hovered',
      'active' => 'pressed',
      'focus' => 'focused',
      'focus-visible' => 'focusVisible',
      'focus-within' => 'focusWithin',
      'checked' => 'checked',
      'open' => 'open',
      _ => Emitter._words(atom) ?? 'active',
    };
    final defAmbientParams = <String, Map<String, String>>{};
    final defScopedParams = <String, Map<String, String>>{};
    for (final d in _defs) {
      final atoms = activeAmbientAtoms[d] ?? const <String>{};
      final scoped = activeScopedSignals[d] ?? const <String>{};
      if (atoms.isEmpty && scoped.isEmpty) continue;
      final takenNames = <String>{
        ...Emitter._reservedParams,
        'width',
        'height',
        'size',
        'pictures',
        for (final p in d.params) p.$1,
        for (final s in d.localStates) ...s.fieldNames,
        for (final g in d.localGroups) g.fieldName,
        for (final dis in d.localDisclosures) dis.fieldName,
      };
      String claimParam(String base) {
        var name = base;
        var suffix = 2;
        while (!takenNames.add(name)) {
          name = '$base${suffix++}';
        }
        return name;
      }

      if (atoms.isNotEmpty) {
        final map = <String, String>{};
        final ordered = [
          for (final a in ambientAtomOrder)
            if (atoms.contains(a)) a,
          for (final a in atoms)
            if (!ambientAtomOrder.contains(a)) a,
        ];
        for (final a in ordered) {
          final name = claimParam(ambientParamBase(a));
          map[a] = name;
          d.params.add((name, 'bool'));
        }
        defAmbientParams[d.name] = map;
      }
      if (scoped.isNotEmpty) {
        final smap = <String, String>{};
        if (scoped.contains('~toggleRead')) {
          final name = claimParam('checked');
          smap['~toggleRead'] = name;
          d.params.add((name, 'bool'));
        }
        if (scoped.contains('~toggleWrite')) {
          final name = claimParam('onToggle');
          smap['~toggleWrite'] = name;
          d.params.add((name, 'VoidCallback'));
        }
        if (scoped.contains('~groupRead')) {
          final name = claimParam('selectedIndex');
          smap['~groupRead'] = name;
          d.params.add((name, 'int'));
        }
        if (scoped.contains('~groupWrite')) {
          final name = claimParam('onSelect');
          smap['~groupWrite'] = name;
          d.params.add((name, 'ValueChanged<int>'));
        }
        defScopedParams[d.name] = smap;
      }
    }

    // Helper: produce Dart expression accessing a slot's `ValueNotifier`.
    String notifierExpr(String fieldName, {required bool inDef}) =>
        needsScope ? (inDef ? '$scopeClass.of(context).$fieldName' : '_state.$fieldName') : '_$fieldName';

    String dynamicFlagExpr(String ownerParam, String baseAtom, {required bool inDef}) {
      final scopeRef = needsScope ? (inDef ? '$scopeClass.of(context)' : '_state') : '_state';
      final interp = ownerParam.contains('.') ? '\${$ownerParam}' : '\$$ownerParam';
      return "$scopeRef.flag('$interp:$baseAtom')";
    }

    if (pendingNotifierCallRewrites.isNotEmpty) {
      for (final (c, callerDef, nParam, concrete, atom, fwdCallerNParam) in pendingNotifierCallRewrites) {
        if (fwdCallerNParam != null) {
          c.named[nParam] = Lit(callerDef!.isStateful ? 'widget.$fwdCallerNParam' : fwdCallerNParam, k: false);
        } else {
          final slot = boolSlots[(concrete, atom)]!;
          c.named[nParam] = Lit(notifierExpr(slot.fieldName, inDef: callerDef != null), k: false);
        }
      }
    }

    // Build condition expression & collect notifier expressions for one CSS key.
    ({String expr, Set<String> notifiers, String? autoPopoverNotifier, String? escapeDialogNotifier}) evalKey(
      String key,
      String? curOwner, {
      required _Def? curDef,
      required bool inDef,
      required Map<String, String> defOwners,
      required bool defIsStateful,
      ({String readExpr, String toggleStmt, String? dep, String? forwardCb})? curToggle,
      ({String readExpr, String Function(String) selectStmt, String? dep, String? forwardCb})? curGroup,
      Map<(String, String), ({String varName, bool isAutoPopover, bool isEscapeDialog})> localLoopNotifiers = const {},
    }) {
      final parts = <String>[];
      final deps = <String>{};
      String? autoPopNf;
      String? escDlgNf;
      for (final rawPart in key.split(' ')) {
        if (rawPart.isEmpty) continue;
        if (rawPart == 'scheme:dark') {
          parts.add('context.isDark');
          continue;
        }
        if (rawPart.startsWith('media:')) {
          if (Emitter.mediaPredToDart(rawPart) case final expr?) {
            parts.add(expr.contains(' || ') ? '($expr)' : expr);
          }
          continue;
        }
        if (rawPart.startsWith('~toggle:')) {
          if (curToggle == null) return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
          if (curToggle.dep case final d?) deps.add(d);
          final rest = rawPart.substring('~toggle:'.length);
          final isNeg = rest.startsWith('not(:') && rest.endsWith(')');
          parts.add(isNeg ? '!${curToggle.readExpr}' : curToggle.readExpr);
          continue;
        }
        if (rawPart.startsWith('~group:')) {
          if (curGroup == null) return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
          if (curGroup.dep case final d?) deps.add(d);
          final rest = rawPart.substring('~group:'.length);
          final isNeg = rest.startsWith('not(:') && rest.endsWith(')');
          final idxStr = isNeg ? rest.substring(5, rest.length - 1) : rest;
          final idx = int.tryParse(idxStr);
          if (idx == null) return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
          parts.add(isNeg ? '${curGroup.readExpr} != $idx' : '${curGroup.readExpr} == $idx');
          continue;
        }
        String owner;
        String rawAtom;
        if (rawPart.startsWith(':')) {
          if (curOwner == null) {
            if (curDef != null) {
              if (defAmbientParams[curDef.name] case final amb?) {
                var allMatched = true;
                for (final atom in cssStateAtoms(rawPart.substring(1))) {
                  final isNeg = atom.startsWith('not(:') && atom.endsWith(')');
                  final base = stripNot(atom);
                  if (amb[base] case final paramName?) {
                    final refParam = defIsStateful ? 'widget.$paramName' : paramName;
                    parts.add(isNeg ? '!$refParam' : refParam);
                  } else {
                    allMatched = false;
                    break;
                  }
                }
                if (allMatched) continue;
              }
            }
            return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
          }
          owner = curOwner;
          rawAtom = rawPart.substring(1);
        } else if (ownerOf(rawPart) case (final name, final at) when at == 0) {
          owner = name;
          rawAtom = rawPart.substring(name.length + 1);
        } else {
          continue;
        }
        for (final atom in cssStateAtoms(rawAtom)) {
          if (atom == 'target') {
            _usesTargetFragment = true;
            final domId = targetDomIdByOwner[owner];
            if (domId == null) return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
            parts.add('HtmlRequestScope.fragmentOf(context) == ${str(domId)}');
            continue;
          }
          if (atom == 'target-within') {
            _usesTargetFragment = true;
            final ids = targetWithinDomIdsByOwner[owner];
            if (ids == null || ids.isEmpty) {
              return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
            } else if (ids.length == 1) {
              parts.add('HtmlRequestScope.fragmentOf(context) == ${str(ids.single)}');
            } else {
              final setLit = 'const {${ids.map(str).join(', ')}}';
              parts.add('$setLit.contains(HtmlRequestScope.fragmentOf(context))');
            }
            continue;
          }
          final isNeg = atom.startsWith('not(:') && atom.endsWith(')');
          final base = stripNot(atom);
          if (localLoopNotifiers[(owner, base)] case final ln?) {
            deps.add(ln.varName);
            if (ln.isAutoPopover && !isNeg) autoPopNf = ln.varName;
            if (ln.isEscapeDialog && !isNeg) escDlgNf = ln.varName;
            parts.add(isNeg ? '!${ln.varName}.value' : '${ln.varName}.value');
            continue;
          }
          if (curDef != null) {
            if (localDefField[(curDef, owner, base)] case final lf?) {
              parts.add(isNeg ? '!$lf' : lf);
              continue;
            }
            if (typedNotifierParam[(curDef, owner, base)] case final np?) {
              final nf = defIsStateful ? 'widget.$np' : np;
              deps.add(nf);
              if (base == 'popover-open' && typedAutoPopoverParams.contains((curDef, np)) && !isNeg) {
                autoPopNf = nf;
              }
              if (base == 'modal' && typedEscapeDialogParams.contains((curDef, np)) && !isNeg) {
                escDlgNf = nf;
              }
              parts.add(isNeg ? '!$nf.value' : '$nf.value');
              continue;
            }
          }
          final gHit =
              groupSlotByKey['$owner:$atom'] ?? groupSlotByKey['$owner:$base'] ?? groupSlotByKey['$owner:not(:$base)'];
          if (gHit != null && groupSlots[gHit.group] != null) {
            final slot = groupSlots[gHit.group]!;
            final nf = notifierExpr(slot.fieldName, inDef: inDef);
            deps.add(nf);
            final wantEq = isNeg ? false : true;
            if (defOwners[owner] case final paramName?) {
              final refParam = defIsStateful ? 'widget.$paramName' : paramName;
              final idxExpr = '$controllerClass._${slot.fieldName}Slots[$refParam]';
              parts.add(wantEq ? '$nf.value == $idxExpr' : '$nf.value != $idxExpr');
            } else {
              parts.add(wantEq ? '$nf.value == ${gHit.index}' : '$nf.value != ${gHit.index}');
            }
            continue;
          }
          if (defOwners[owner] case final paramName?) {
            if (curDef != null && deadDynamicPointerKeys.contains((curDef, owner, base))) {
              if (isNeg) {
                parts.add('true');
                continue;
              }
              return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
            }
            final refParam = defIsStateful ? 'widget.$paramName' : paramName;
            final nf = dynamicFlagExpr(refParam, base, inDef: inDef);
            deps.add(nf);
            if (base == 'popover-open' && autoPopoverOwners.contains(owner) && !isNeg) autoPopNf = nf;
            if (base == 'modal' && escapeDialogOwners.contains(owner) && !isNeg) escDlgNf = nf;
            parts.add(isNeg ? '!$nf.value' : '$nf.value');
            continue;
          }
          final bSlot = boolSlots[(owner, base)];
          if (bSlot != null) {
            final nf = notifierExpr(bSlot.fieldName, inDef: inDef);
            deps.add(nf);
            if (bSlot.isAutoPopover && !isNeg) autoPopNf = nf;
            if (bSlot.isEscapeDialog && !isNeg) escDlgNf = nf;
            parts.add(isNeg ? '!$nf.value' : '$nf.value');
            continue;
          }
          if (boolSetSlots[(owner, base)] case final bs?) {
            final nf = notifierExpr(bs.fieldName, inDef: inDef);
            deps.add(nf);
            final rawHas = '$nf.value.contains(${bs.keyExpr})';
            final wantNeg = bs.initialBool ? !isNeg : isNeg;
            parts.add(wantNeg ? '!$rawHas' : rawHas);
            continue;
          }
          return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
        }
      }
      if (parts.isEmpty) return (expr: 'false', notifiers: const {}, autoPopoverNotifier: null, escapeDialogNotifier: null);
      // Algebraically prune redundant conjuncts: `x == N && x != M` (N != M) -> `x == N`.
      if (parts.length > 1) {
        final eqs = <(String, int)>[];
        final eqRx = RegExp(r'^(.+?)\s*==\s*(-?\d+)$');
        final neRx = RegExp(r'^(.+?)\s*!=\s*(-?\d+)$');
        for (final p in parts) {
          if (eqRx.firstMatch(p) case final m?) {
            eqs.add((m[1]!.trim(), int.parse(m[2]!)));
          }
        }
        if (eqs.isNotEmpty) {
          parts.removeWhere((p) {
            if (neRx.firstMatch(p) case final m?) {
              final lhs = m[1]!.trim(), val = int.parse(m[2]!);
              return eqs.any((e) => e.$1 == lhs && e.$2 != val);
            }
            return false;
          });
        }
      }
      final expr = parts.length == 1 ? parts.single : '(${parts.join(' && ')})';
      return (expr: expr, notifiers: deps, autoPopoverNotifier: autoPopNf, escapeDialogNotifier: escDlgNf);
    }

    // Build mutation Dart statement for activating/toggling a key.
    ({String stmt, String? popoverGroupExpr, String? closeStmt}) mutationFor(
      String rawKey,
      String? curOwner, {
      String? groupName,
      String action = 'toggle',
      required _Def? curDef,
      required bool inDef,
      required Map<String, String> defOwners,
      required bool defIsStateful,
      ({String readExpr, String toggleStmt, String? dep, String? forwardCb})? curToggle,
      ({String readExpr, String Function(String) selectStmt, String? dep, String? forwardCb})? curGroup,
      Map<(String, String), ({String varName, bool isAutoPopover, bool isEscapeDialog})> localLoopNotifiers = const {},
    }) {
      if (rawKey.startsWith('~toggle:')) {
        if (curToggle == null) return (stmt: '', popoverGroupExpr: null, closeStmt: null);
        return (stmt: curToggle.toggleStmt, popoverGroupExpr: null, closeStmt: null);
      }
      if (rawKey.startsWith('~group:')) {
        if (curGroup == null) return (stmt: '', popoverGroupExpr: null, closeStmt: null);
        final rest = rawKey.substring('~group:'.length);
        final idxStr = rest.startsWith('not(:') && rest.endsWith(')') ? rest.substring(5, rest.length - 1) : rest;
        final idx = int.tryParse(idxStr);
        if (idx == null) return (stmt: '', popoverGroupExpr: null, closeStmt: null);
        return (stmt: curGroup.selectStmt('$idx'), popoverGroupExpr: null, closeStmt: null);
      }
      String owner;
      String rawAtom;
      if (rawKey.startsWith(':')) {
        owner = curOwner ?? '';
        rawAtom = rawKey.substring(1);
      } else if (ownerOf(rawKey) case (final name, final at) when at == 0) {
        owner = name;
        rawAtom = rawKey.substring(name.length + 1);
      } else {
        return (stmt: '', popoverGroupExpr: null, closeStmt: null);
      }
      final atom = cssStateAtoms(rawAtom).firstOrNull ?? rawAtom;
      final isNeg = atom.startsWith('not(:') && atom.endsWith(')');
      final base = stripNot(atom);
      if (isTargetAtom(atom)) return (stmt: '', popoverGroupExpr: null, closeStmt: null);
      // For negated open-state keys (e.g. `<dialog open>`'s `not(:open)`),
      // entering the key (`action == 'open'`) closes the underlying `open` bool
      // and leaving the key (`action == 'close'`) re-opens it.
      final effAction = (isNeg && (base == 'open' || base == 'modal' || base == 'popover-open'))
          ? switch (action) {
              'open' => 'close',
              'close' => 'open',
              _ => action,
            }
          : action;

      if (localLoopNotifiers[(owner, base)] case final ln?) {
        final nf = ln.varName;
        final stmt = switch (effAction) {
          'open' => '$nf.value = true;',
          'close' => '$nf.value = false;',
          _ => '$nf.value = !$nf.value;',
        };
        return (
          stmt: stmt,
          popoverGroupExpr: ln.isAutoPopover ? nf : null,
          closeStmt: '$nf.value = false;',
        );
      }

      if (curDef != null) {
        if (localDefField[(curDef, owner, base)] case final lf?) {
          final stmt = switch (effAction) {
            'open' => 'setState(() => $lf = true);',
            'close' => 'setState(() => $lf = false);',
            _ => 'setState(() => $lf = !$lf);',
          };
          return (stmt: stmt, popoverGroupExpr: null, closeStmt: 'setState(() => $lf = false);');
        }
        if (typedNotifierParam[(curDef, owner, base)] case final np?) {
          final nf = defIsStateful ? 'widget.$np' : np;
          final stmt = switch (effAction) {
            'open' => '$nf.value = true;',
            'close' => '$nf.value = false;',
            _ => '$nf.value = !$nf.value;',
          };
          final isAutoPop = base == 'popover-open' && typedAutoPopoverParams.contains((curDef, np));
          return (stmt: stmt, popoverGroupExpr: isAutoPop ? nf : null, closeStmt: '$nf.value = false;');
        }
      }

      final gHit =
          (groupName != null ? groupSlotByKey['$owner:$atom'] ?? groupSlotByKey['$owner:$base'] ?? groupSlotByKey['$owner:not(:$base)'] : null) ??
          groupSlotByKey['$owner:$atom'] ??
          groupSlotByKey['$owner:$base'] ??
          groupSlotByKey['$owner:not(:$base)'];
      if (gHit != null && groupSlots[gHit.group] != null) {
        final slot = groupSlots[gHit.group]!;
        final nf = notifierExpr(slot.fieldName, inDef: inDef);
        if (defOwners[owner] case final paramName?) {
          final refParam = defIsStateful ? 'widget.$paramName' : paramName;
          final idxExpr = '$controllerClass._${slot.fieldName}Slots[$refParam] ?? -1';
          final stmt = switch (effAction) {
            'close' => '$nf.value = -1;',
            'open' => '$nf.value = $idxExpr;',
            _ => slot.toggleOff
                ? 'final next = $idxExpr; $nf.value = $nf.value == next ? -1 : next;'
                : '$nf.value = $idxExpr;',
          };
          return (stmt: stmt, popoverGroupExpr: null, closeStmt: '$nf.value = -1;');
        }
        final stmt = switch (effAction) {
          'close' => '$nf.value = -1;',
          'open' => '$nf.value = ${gHit.index};',
          _ => slot.toggleOff
              ? '$nf.value = $nf.value == ${gHit.index} ? -1 : ${gHit.index};'
              : '$nf.value = ${gHit.index};',
        };
        return (stmt: stmt, popoverGroupExpr: null, closeStmt: '$nf.value = -1;');
      }

      if (defOwners[owner] case final paramName?) {
        final refParam = defIsStateful ? 'widget.$paramName' : paramName;
        final nf = dynamicFlagExpr(refParam, base, inDef: inDef);
        final stmt = switch (effAction) {
          'open' => '$nf.value = true;',
          'close' => '$nf.value = false;',
          _ => '$nf.value = !$nf.value;',
        };
        final isAutoPop = base == 'popover-open' && autoPopoverOwners.contains(owner);
        return (stmt: stmt, popoverGroupExpr: isAutoPop ? nf : null, closeStmt: '$nf.value = false;');
      }

      final bSlot = boolSlots[(owner, base)];
      if (bSlot != null) {
        final nf = notifierExpr(bSlot.fieldName, inDef: inDef);
        final stmt = switch (effAction) {
          'open' => '$nf.value = true;',
          'close' => '$nf.value = false;',
          _ => '$nf.value = !$nf.value;',
        };
        return (
          stmt: stmt,
          popoverGroupExpr: bSlot.isAutoPopover ? nf : null,
          closeStmt: '$nf.value = false;',
        );
      }
      if (boolSetSlots[(owner, base)] case final bs?) {
        final nf = notifierExpr(bs.fieldName, inDef: inDef);
        final addExpr = '{...$nf.value, ${bs.keyExpr}}';
        final remExpr = '{for (final ${bs.tmpVar} in $nf.value) if (${bs.tmpVar} != ${bs.keyExpr}) ${bs.tmpVar}}';
        final stmt = switch (effAction) {
          'open' => '${setBoolSetExpr(nf, bs.keyExpr, bs.tmpVar, 'true', bs.initialBool)};',
          'close' => '${setBoolSetExpr(nf, bs.keyExpr, bs.tmpVar, 'false', bs.initialBool)};',
          _ => '$nf.value = $nf.value.contains(${bs.keyExpr}) ? $remExpr : $addExpr;',
        };
        return (
          stmt: stmt,
          popoverGroupExpr: null,
          closeStmt: '${setBoolSetExpr(nf, bs.keyExpr, bs.tmpVar, 'false', bs.initialBool)};',
        );
      }
      return (stmt: '', popoverGroupExpr: null, closeStmt: null);
    }

    // Single-child Flutter wrappers safe for `ListenableBuilder.child` hoisting
    // so invariant subtrees are never rebuilt on every notifier tick.
    const nullableChildWrappers = {
      'Container',
      'AnimatedContainer',
      'DecoratedBox',
      'ColoredBox',
      'Padding',
      'AnimatedPadding',
      'Opacity',
      'AnimatedOpacity',
      'Transform',
      'Transform.scale',
      'Transform.rotate',
      'Transform.translate',
      'AnimatedScale',
      'AnimatedRotation',
      'SizedBox',
      'ConstrainedBox',
      'ClipRRect',
      'ClipRect',
      'ClipOval',
      'ClipPath',
      'Align',
      'Center',
      'FractionalTranslation',
      'ColorFiltered',
      'MouseRegion',
      'GestureDetector',
      'SnappedBackground',
      'IgnorePointer',
      'Semantics',
      'ExcludeSemantics',
      'IntrinsicWidth',
      'IntrinsicHeight',
      'FittedBox',
      'OverflowBox',
      'FractionallySizedBox',
    };
    const nonNullChildWrappers = {
      'DefaultTextStyle',
      'AnimatedDefaultTextStyle',
      'Directionality',
    };

    bool exprMentionsAny(X root, List<RegExp> patterns) {
      var hit = false;
      final seen = Set<X>.identity();
      bool checkStr(String s) => patterns.any((rx) => rx.hasMatch(s));
      void scan(X node) {
        if (hit || !seen.add(node)) return;
        switch (node) {
          case Lit l:
            if (checkStr(l.code)) {
              hit = true;
              return;
            }
          case Param p:
            if (checkStr(p.name)) {
              hit = true;
              return;
            }
          case Cond c:
            if (checkStr(c.test)) {
              hit = true;
              return;
            }
          case Then t:
            if (checkStr(t.suffix)) {
              hit = true;
              return;
            }
          case Call c:
            if (checkStr(c.name)) {
              hit = true;
              return;
            }
          default:
        }
        node.visitChildren(scan);
      }

      scan(root);
      return hit;
    }

    bool isHoistableChild(X childExpr) {
      if (childExpr is Ref) return true;
      if (childExpr is! Call || childExpr is Sel) return false;
      if (childExpr.name == 'SizedBox.shrink' || childExpr.name == 'SizedBox.expand') return false;
      if (childExpr.name == 'SizedBox' && !childExpr.named.containsKey('child')) return false;
      return true;
    }

    // Wrap a widget expression in `ListenableBuilder` for a set of notifier expressions,
    // hoisting an invariant `child:` subtree into `ListenableBuilder.child` when safe.
    X wrapListenable(X widget, Set<String> notifiers) {
      if (notifiers.isEmpty) return widget;
      final sorted = notifiers.toList()..sort();
      final listenable = sorted.length == 1
          ? Lit(sorted.single, k: false)
          : Call('Listenable.merge', pos: [ListX([for (final n in sorted) Lit(n, k: false)])], ctorConst: false);
      if (widget is Call &&
          widget is! Sel &&
          (nullableChildWrappers.contains(widget.name) || nonNullChildWrappers.contains(widget.name))) {
        final childExpr = widget.named['child'];
        if (childExpr != null && isHoistableChild(childExpr)) {
          final notifPatterns = <RegExp>[
            for (final n in sorted) ...[
              RegExp(RegExp.escape(n)),
              if (n.contains('.')) RegExp('\\b${RegExp.escape(n.split('.').last)}\\b'),
            ],
          ];
          final childParamRx = [RegExp(r'\bchild\b')];
          final otherArgsMentionChild =
              widget.pos.any((p) => exprMentionsAny(p, childParamRx)) ||
              widget.named.entries.any((e) => e.key != 'child' && exprMentionsAny(e.value, childParamRx));
          if (!otherArgsMentionChild && !exprMentionsAny(childExpr, notifPatterns)) {
            final nonNull = nonNullChildWrappers.contains(widget.name);
            final innerWidget = widget.rebuild(
              named: {...widget.named, 'child': Lit(nonNull ? 'child!' : 'child', k: false)},
              ctorConst: false,
            );
            return Call(
              'ListenableBuilder',
              named: {
                'listenable': listenable,
                'child': childExpr,
                'builder': Fn('context, child', innerWidget),
              },
              ctorConst: false,
            );
          }
        }
      }
      return Call(
        'ListenableBuilder',
        named: {
          'listenable': listenable,
          'builder': Fn('context, _', widget),
        },
        ctorConst: false,
      );
    }

    // Extract single uniform non-zero transition timing for a state read, if any.
    _SimpleTiming? timingForRead(Call c, String? holder, Map<String, _SimpleTiming> ownerMotion) {
      if (c.named['timing'] case final tExpr?) {
        final t = _LocalStatefulWidgets._parseSimpleTiming(tExpr, aliasToCode);
        if (t != null && !t.isInstant) return t;
      }
      final map = c.pos.last;
      if (map is! MapX) return null;
      _SimpleTiming? found;
      final inlineMotion = c.named['motion'] is MapX ? c.named['motion'] as MapX : null;
      for (final k in map.keys) {
        _SimpleTiming? t;
        if (inlineMotion != null) {
          final idx = inlineMotion.keys.indexOf(k);
          if (idx >= 0) t = _LocalStatefulWidgets._parseSimpleTiming(inlineMotion.items[idx], aliasToCode);
        }
        t ??= ownerMotion[k];
        if (t == null && holder != null) {
          t = motionByEl[holder]?[k] ?? motionByEl[holder]?[Emitter._expandShortKey(holder, k)];
        }
        if (t != null && !t.isInstant) {
          found ??= t;
        }
      }
      return found;
    }

    // Rewrite a subtree bottom-up, returning (rewrittenNode, bubbledNotifiers, timingHint).
    ({X node, Set<String> deps, _SimpleTiming? timing}) rewriteTree(
      X root, {
      required _Def? curDef,
      required bool inDef,
      required Map<String, String> defOwners,
      required Map<X, X> defSubst,
      required bool defIsStateful,
    }) {
      final refMemo = Map<Ref, ({Set<String> deps, _SimpleTiming? timing})>.identity();
      final ownScoped = curDef == null ? null : defScopedParams[curDef.name];
      ({String readExpr, String toggleStmt, String? dep, String? forwardCb})? curToggle = ownScoped == null
          ? null
          : () {
              final rName = ownScoped['~toggleRead'];
              final wName = ownScoped['~toggleWrite'];
              if (rName == null && wName == null) return null;
              final rRef = rName == null ? 'false' : (defIsStateful ? 'widget.$rName' : rName);
              final wRef = wName == null ? null : (defIsStateful ? 'widget.$wName' : wName);
              return (
                readExpr: rRef,
                toggleStmt: wRef == null ? '' : '$wRef();',
                dep: null,
                forwardCb: wRef,
              );
            }();
      ({String readExpr, String Function(String) selectStmt, String? dep, String? forwardCb})? curGroup =
          ownScoped == null
              ? null
              : () {
                  final rName = ownScoped['~groupRead'];
                  final wName = ownScoped['~groupWrite'];
                  if (rName == null && wName == null) return null;
                  final rRef = rName == null ? '-1' : (defIsStateful ? 'widget.$rName' : rName);
                  final wRef = wName == null ? null : (defIsStateful ? 'widget.$wName' : wName);
                  return (
                    readExpr: rRef,
                    selectStmt: (String v) => wRef == null ? '' : '$wRef($v);',
                    dep: null,
                    forwardCb: wRef,
                  );
                }();

      var localLoopNotifiers = const <(String, String), ({String varName, bool isAutoPopover, bool isEscapeDialog})>{};
      var activeRenames = const <String, String>{};

      String renderFlagInDef(X f) {
        final mapped = defSubst[f] ?? f;
        if (mapped is Param) return defIsStateful ? 'widget.${mapped.name}' : mapped.name;
        final prev = X.subst;
        X.subst = {
          for (final e in defSubst.entries)
            e.key: defIsStateful ? _prefixWidgetParams(e.value, const {}) : e.value,
        };
        try {
          return f.render(false);
        } finally {
          X.subst = prev;
        }
      }

      ({X node, Set<String> deps, _SimpleTiming? timing}) walk(
        X x,
        String? curOwner,
        Map<String, _SimpleTiming> ownerMotion,
      ) {
        if (defSubst.containsKey(x)) return (node: x, deps: const {}, timing: null);
        switch (x) {
          case Ref r:
            if (r.call != null &&
                (defAmbientParams.containsKey(r.call!.name) || defScopedParams.containsKey(r.call!.name))) {
              return walk(r.call!, curOwner, ownerMotion);
            }
            if (activeRenames.isEmpty) {
              if (refMemo[r] case final hit?) {
                return (node: r, deps: hit.deps, timing: hit.timing);
              }
              if (r.call != null) {
                final res = walk(r.call!, curOwner, ownerMotion);
                r.call = res.node as Call;
                refMemo[r] = (deps: res.deps, timing: res.timing);
                return (node: r, deps: res.deps, timing: res.timing);
              }
              final res = walk(r.body, curOwner, ownerMotion);
              r.body = res.node;
              refMemo[r] = (deps: res.deps, timing: res.timing);
              return (node: r, deps: res.deps, timing: res.timing);
            }
            if (r.call != null) {
              return walk(r.call!, curOwner, ownerMotion);
            }
            final res = walk(r.body, curOwner, ownerMotion);
            return (
              node: Ref(
                res.node,
                hint: r.hint,
                forced: r.forced,
                name: r.name,
                id: r.id,
                extractable: r.extractable,
                pinned: r.pinned,
                paintBoundary: r.paintBoundary,
              ),
              deps: res.deps,
              timing: res.timing,
            );

          case Sel s:
            final fRes = walk(s.flag, curOwner, ownerMotion);
            final prevRenames = activeRenames;
            late final ({X node, Set<String> deps, _SimpleTiming? timing}) onRes;
            late final ({X node, Set<String> deps, _SimpleTiming? timing}) offRes;
            activeRenames = pushSelRenames(prevRenames, s, true);
            try {
              onRes = walk(s.on, curOwner, ownerMotion);
            } finally {
              activeRenames = prevRenames;
            }
            activeRenames = pushSelRenames(prevRenames, s, false);
            try {
              offRes = walk(s.off, curOwner, ownerMotion);
            } finally {
              activeRenames = prevRenames;
            }
            return (
              node: Sel(s.attr, fRes.node, onRes.node, offRes.node, renames: s.renames, otherOn: s.otherOn),
              deps: {...fRes.deps, ...onRes.deps, ...offRes.deps},
              timing: onRes.timing ?? offRes.timing,
            );

          case Call c when c.name == 'HtmlLink':
            // Strip `:target` `CssStates.activate` from `HtmlLink.onTap` (handled by HtmlRequestScope).
            final onTap = c.named['onTap'];
            var stripTargetTap = false;
            if (onTap is Fn &&
                onTap.body is Call &&
                (onTap.body as Call).name == 'CssStates.activate' &&
                (onTap.body as Call).pos.length >= 2 &&
                (onTap.body as Call).pos[1] is Lit) {
              final code = ((onTap.body as Call).pos[1] as Lit).code;
              if (code.endsWith(":target'")) {
                stripTargetTap = true;
                _usesTargetFragment = true;
              }
            }
            final deps = <String>{};
            final newNamed = <String, X>{};
            for (final e in c.named.entries) {
              if (e.key == 'onTap' && stripTargetTap) continue;
              final r = walk(e.value, curOwner, ownerMotion);
              newNamed[e.key] = r.node;
              deps.addAll(r.deps);
            }
            final call = Call('HtmlLink', named: newNamed, ctorConst: c.ctorConst)..why = c.why;
            if (deps.isNotEmpty) return (node: wrapListenable(call, deps), deps: const {}, timing: null);
            return (node: call, deps: const {}, timing: null);

          case Call c when c.name == 'CssStates.activate' && c.pos.length >= 2 && c.pos[1] is Lit:
            final raw = (c.pos[1] as Lit).code;
            final key = raw.length >= 2 && raw.startsWith("'")
                ? applyRenamesToKey(raw.substring(1, raw.length - 1), activeRenames)
                : '';
            final gLit = c.named['group'];
            final gName = gLit is Lit && gLit.code.length >= 2 && gLit.code.startsWith("'")
                ? gLit.code.substring(1, gLit.code.length - 1)
                : null;
            final actLit = c.named['action'];
            final action = actLit is Lit && actLit.code.length >= 2 && actLit.code.startsWith("'")
                ? actLit.code.substring(1, actLit.code.length - 1)
                : 'toggle';
            final mut = mutationFor(
              key,
              curOwner,
              groupName: gName,
              action: action,
              curDef: curDef,
              inDef: inDef,
              defOwners: defOwners,
              defIsStateful: defIsStateful,
              localLoopNotifiers: localLoopNotifiers,
            );
            final expr = mut.stmt.endsWith(';') ? mut.stmt.substring(0, mut.stmt.length - 1) : mut.stmt;
            return (node: Lit(expr.isEmpty ? 'null' : expr, k: false), deps: const {}, timing: null);

          case Call c when c.name == 'CssStates.setOwnerState' &&
              c.pos.length >= 4 &&
              c.pos[1] is Lit &&
              c.pos[2] is Lit:
            final oLit = (c.pos[1] as Lit).code;
            final aLit = (c.pos[2] as Lit).code;
            final rawOwner = oLit.length >= 2 && oLit.startsWith("'") ? oLit.substring(1, oLit.length - 1) : '';
            final owner = activeRenames[rawOwner] ?? rawOwner;
            final rawAtom = aLit.length >= 2 && aLit.startsWith("'") ? aLit.substring(1, aLit.length - 1) : '';
            final isNeg = rawAtom.startsWith('not(:') && rawAtom.endsWith(')');
            final base = stripNot(rawAtom);
            final valCode = c.pos[3].render(false);
            final rhs = isNeg ? '!($valCode)' : valCode;
            if (localLoopNotifiers[(owner, base)] case final ln?) {
              return (node: Lit('${ln.varName}.value = $rhs', k: false), deps: const {}, timing: null);
            }
            if (curDef != null) {
              if (localDefField[(curDef, owner, base)] case final lf?) {
                return (node: Lit('setState(() => $lf = $rhs)', k: false), deps: const {}, timing: null);
              }
              if (typedNotifierParam[(curDef, owner, base)] case final np?) {
                final nf = defIsStateful ? 'widget.$np' : np;
                return (node: Lit('$nf.value = $rhs', k: false), deps: const {}, timing: null);
              }
            }
            if (defOwners[owner] case final paramName?) {
              final refParam = defIsStateful ? 'widget.$paramName' : paramName;
              final nf = dynamicFlagExpr(refParam, base, inDef: inDef);
              return (node: Lit('$nf.value = $rhs', k: false), deps: const {}, timing: null);
            }
            final bSlot = boolSlots[(owner, base)];
            if (bSlot != null) {
              final nf = notifierExpr(bSlot.fieldName, inDef: inDef);
              return (node: Lit('$nf.value = $rhs', k: false), deps: const {}, timing: null);
            }
            if (boolSetSlots[(owner, base)] case final bs?) {
              final nf = notifierExpr(bs.fieldName, inDef: inDef);
              return (
                node: Lit(setBoolSetExpr(nf, bs.keyExpr, bs.tmpVar, rhs, bs.initialBool), k: false),
                deps: const {},
                timing: null,
              );
            }
            return (node: const Lit('null', k: false), deps: const {}, timing: null);

          case Call c when c.name == 'StateOwner':
            final inner = c.named['child'] ?? (c.named['builder'] is Fn ? (c.named['builder']! as Fn).body : Call('SizedBox.shrink'));
            if (c.named.containsKey('localToggle')) {
              final prevToggle = curToggle;
              final bind = localToggleBinding[c];
              if (bind != null) {
                if (bind.isLocal) {
                  curToggle = (
                    readExpr: bind.field,
                    toggleStmt: 'setState(() => ${bind.field} = !${bind.field});',
                    dep: null,
                    forwardCb: null,
                  );
                } else if (bind.isLoopLocal) {
                  curToggle = (
                    readExpr: '${bind.field}.value',
                    toggleStmt: '${bind.field}.value = !${bind.field}.value;',
                    dep: bind.field,
                    forwardCb: null,
                  );
                } else {
                  final nf = notifierExpr(bind.field, inDef: inDef);
                  curToggle = (
                    readExpr: '$nf.value',
                    toggleStmt: '$nf.value = !$nf.value;',
                    dep: nf,
                    forwardCb: null,
                  );
                }
              }
              final res = walk(inner, curOwner, ownerMotion);
              curToggle = prevToggle;
              var out = res.node;
              if (res.deps.isNotEmpty) out = wrapListenable(out, res.deps);
              if (bind != null && bind.isLoopLocal) {
                emittedLocalNotifier = true;
                out = Call(
                  '$localNotifierClass<bool>',
                  named: {'initial': bind.initArg, 'builder': Fn(bind.field, out)},
                  ctorConst: false,
                );
              }
              return (node: out, deps: const {}, timing: null);
            }
            if (c.named.containsKey('localGroup')) {
              final prevGroup = curGroup;
              final bind = localGroupBinding[c];
              if (bind != null) {
                if (bind.isLocal) {
                  curGroup = (
                    readExpr: bind.field,
                    selectStmt: (String v) => 'setState(() => ${bind.field} = $v);',
                    dep: null,
                    forwardCb: null,
                  );
                } else if (bind.isLoopLocal) {
                  curGroup = (
                    readExpr: '${bind.field}.value',
                    selectStmt: (String v) => '${bind.field}.value = $v;',
                    dep: bind.field,
                    forwardCb: null,
                  );
                } else {
                  final nf = notifierExpr(bind.field, inDef: inDef);
                  curGroup = (
                    readExpr: '$nf.value',
                    selectStmt: (String v) => '$nf.value = $v;',
                    dep: nf,
                    forwardCb: null,
                  );
                }
              }
              final res = walk(inner, curOwner, ownerMotion);
              curGroup = prevGroup;
              var out = res.node;
              if (res.deps.isNotEmpty) out = wrapListenable(out, res.deps);
              if (bind != null && bind.isLoopLocal) {
                emittedLocalNotifier = true;
                out = Call(
                  '$localNotifierClass<int>',
                  named: {'initial': Lit('${bind.initInt}'), 'builder': Fn(bind.field, out)},
                  ctorConst: false,
                );
              }
              return (node: out, deps: const {}, timing: null);
            }
            final idVal = c.named['id'];
            final rawOwner = idVal is Lit && idVal.code.length >= 2 && idVal.code.startsWith("'")
                ? idVal.code.substring(1, idVal.code.length - 1)
                : null;
            final owner = rawOwner != null ? (activeRenames[rawOwner] ?? rawOwner) : (synthOwners[c] ?? '');
            final nextMotion = <String, _SimpleTiming>{...ownerMotion};
            if (_LocalStatefulWidgets._extractOwnerMotion(c.named['motion'], aliasToCode) case final m?) {
              for (final e in m.entries) {
                final t = _LocalStatefulWidgets._parseSimpleTiming(e.value, aliasToCode);
                if (t != null && !t.isInstant) nextMotion[e.key] = t;
              }
            }
            final callLns = loopCallNotifiers[c];
            final prevLoopNotifiers = localLoopNotifiers;
            if (callLns != null && callLns.isNotEmpty) {
              localLoopNotifiers = {
                ...localLoopNotifiers,
                for (final ln in callLns)
                  (ln.owner, ln.atom): (
                    varName: ln.varName,
                    isAutoPopover: ln.isAutoPopover,
                    isEscapeDialog: ln.isEscapeDialog,
                  ),
              };
            }
            late final ({X node, Set<String> deps, _SimpleTiming? timing}) innerRes;
            try {
              innerRes = walk(inner, owner, nextMotion);
            } finally {
              localLoopNotifiers = prevLoopNotifiers;
            }
            final activeLoopNotifiers = callLns != null && callLns.isNotEmpty
                ? {
                    ...prevLoopNotifiers,
                    for (final ln in callLns)
                      (ln.owner, ln.atom): (
                        varName: ln.varName,
                        isAutoPopover: ln.isAutoPopover,
                        isEscapeDialog: ln.isEscapeDialog,
                      ),
                  }
                : prevLoopNotifiers;
            var out = innerRes.node;
            if (innerRes.deps.isNotEmpty) {
              out = wrapListenable(out, innerRes.deps);
            }

            // Build standard Flutter Focus / Listener / MouseRegion wrappers.
            final hasFocus = c.named['focus'] != null;
            final hasWithin = c.named['within'] != null;
            if (hasFocus || hasWithin) {
              final localStmts = <String>[];
              final notifStmts = <String>[];
              void addFocusSet(String atom, String rhs) {
                if (activeLoopNotifiers[(owner, atom)] case final ln?) {
                  notifStmts.add('${ln.varName}.value = $rhs;');
                  return;
                }
                if (curDef != null) {
                  if (localDefField[(curDef, owner, atom)] case final lf?) {
                    localStmts.add('$lf = $rhs;');
                    return;
                  }
                  if (typedNotifierParam[(curDef, owner, atom)] case final np?) {
                    final nf = defIsStateful ? 'widget.$np' : np;
                    notifStmts.add('$nf.value = $rhs;');
                    return;
                  }
                }
                if (defOwners[owner] case final paramName?) {
                  if (!dynamicOwners.contains('$owner:$atom')) return;
                  final refParam = defIsStateful ? 'widget.$paramName' : paramName;
                  notifStmts.add('${dynamicFlagExpr(refParam, atom, inDef: inDef)}.value = $rhs;');
                  return;
                }
                final b = boolSlots[(owner, atom)];
                if (b != null) {
                  notifStmts.add('${notifierExpr(b.fieldName, inDef: inDef)}.value = $rhs;');
                  return;
                }
                if (boolSetSlots[(owner, atom)] case final bs?) {
                  final nf = notifierExpr(bs.fieldName, inDef: inDef);
                  notifStmts.add('${setBoolSetExpr(nf, bs.keyExpr, bs.tmpVar, rhs, bs.initialBool)};');
                }
              }

              final blockedFocusNames = <String>{
                ...loopBinders,
                for (final ln in activeLoopNotifiers.values) ln.varName,
                if (curDef != null) ...[
                  for (final p in curDef.params) p.$1,
                  for (final s in curDef.localStates) ...s.fieldNames,
                  for (final g in curDef.localGroups) g.fieldName,
                  for (final dis in curDef.localDisclosures) dis.fieldName,
                ],
              };
              var focusParam = 'hasFocus';
              if (blockedFocusNames.contains(focusParam)) {
                var n = 1;
                while (true) {
                  final cand = n == 1 ? 'isFocused' : 'isFocused$n';
                  if (!blockedFocusNames.contains(cand)) {
                    focusParam = cand;
                    break;
                  }
                  n++;
                }
              }

              final focusBs = hasFocus ? boolSetSlots[(owner, 'focus')] : null;
              final focusVisBs = hasFocus ? boolSetSlots[(owner, 'focus-visible')] : null;
              final focusWithinBs = hasWithin ? boolSetSlots[(owner, 'focus-within')] : null;
              final setFocusSlots = [
                if (focusBs != null) focusBs,
                if (focusVisBs != null) focusVisBs,
                if (focusWithinBs != null) focusWithinBs,
              ];
              final pureSetFocus =
                  setFocusSlots.isNotEmpty &&
                  setFocusSlots.every(
                    (s) =>
                        !s.initialBool &&
                        s.keyType == setFocusSlots.first.keyType &&
                        s.keyExpr == setFocusSlots.first.keyExpr,
                  ) &&
                  [
                    if (hasFocus) 'focus',
                    if (hasFocus) 'focus-visible',
                    if (hasWithin) 'focus-within',
                  ].every((atom) {
                    if (boolSetSlots.containsKey((owner, atom))) return true;
                    if (activeLoopNotifiers.containsKey((owner, atom))) return false;
                    if (curDef != null &&
                        (localDefField.containsKey((curDef, owner, atom)) ||
                            typedNotifierParam.containsKey((curDef, owner, atom)))) {
                      return false;
                    }
                    if (defOwners.containsKey(owner) && dynamicOwners.contains('$owner:$atom')) return false;
                    if (boolSlots.containsKey((owner, atom))) return false;
                    return true;
                  });
              if (pureSetFocus) {
                emittedSetFocus = true;
                if (focusBs != null) emittedSetFocusAtom = true;
                if (focusVisBs != null) emittedSetFocusVisibleAtom = true;
                if (focusWithinBs != null) emittedSetFocusWithinAtom = true;
                if (hasWithin && !hasFocus) emittedSetFocusWithinOnly = true;
                final refSlot = setFocusSlots.first;
                out = Call(
                  '$setFocusClass<${refSlot.keyType}>',
                  named: {
                    'value': Lit(refSlot.keyExpr, k: false),
                    if (focusBs != null) 'focus': Lit(notifierExpr(focusBs.fieldName, inDef: inDef), k: false),
                    if (focusVisBs != null)
                      'focusVisible': Lit(notifierExpr(focusVisBs.fieldName, inDef: inDef), k: false),
                    if (focusWithinBs != null)
                      'focusWithin': Lit(notifierExpr(focusWithinBs.fieldName, inDef: inDef), k: false),
                    'child': out,
                  },
                  ctorConst: false,
                );
              } else {
                if (hasFocus) {
                  addFocusSet('focus', focusParam);
                  addFocusSet(
                    'focus-visible',
                    '$focusParam && FocusManager.instance.highlightMode == FocusHighlightMode.traditional',
                  );
                }
                if (hasWithin) {
                  addFocusSet('focus-within', focusParam);
                }
                if (localStmts.isNotEmpty || notifStmts.isNotEmpty) {
                  final allStmts = [
                    if (localStmts.isNotEmpty)
                      localStmts.length == 1
                          ? 'setState(() => ${localStmts.single.substring(0, localStmts.single.length - 1)});'
                          : 'setState(() { ${localStmts.join(' ')} });',
                    ...notifStmts,
                  ];
                  out = Call(
                    'Focus',
                    named: {
                      if (hasWithin && !hasFocus) 'canRequestFocus': const Lit('false'),
                      if (hasWithin && !hasFocus) 'skipTraversal': const Lit('true'),
                      'onFocusChange': Lit('($focusParam) { ${allStmts.join(' ')} }', k: false),
                      'child': out,
                    },
                    ctorConst: false,
                  );
                }
              }
            }

            String freshCbParam(String base) {
              final blocked = <String>{
                ...loopBinders,
                for (final ln in activeLoopNotifiers.values) ln.varName,
                if (curDef != null) ...[
                  for (final p in curDef.params) p.$1,
                  for (final s in curDef.localStates) ...s.fieldNames,
                  for (final g in curDef.localGroups) g.fieldName,
                  for (final dis in curDef.localDisclosures) dis.fieldName,
                ],
              };
              if (!blocked.contains(base)) return base;
              var n = 2;
              while (blocked.contains('$base$n')) {
                n++;
              }
              return '$base$n';
            }

            if (c.named['press'] != null) {
              final localPress = curDef == null ? null : localDefField[(curDef, owner, 'active')];
              if (localPress != null) {
                emittedLocalPress = true;
                final p = freshCbParam('isPressed');
                out = Call(
                  localPressClass,
                  named: {
                    'onChanged': Lit('($p) { if (mounted) { setState(() => $localPress = $p); } }', k: false),
                    'child': out,
                  },
                  ctorConst: false,
                );
              } else if (boolSetSlots[(owner, 'active')] case final bs?) {
                final nf = notifierExpr(bs.fieldName, inDef: inDef);
                if (!bs.initialBool) {
                  emittedSetPress = true;
                  out = Call(
                    '$setPressClass<${bs.keyType}>',
                    named: {
                      'notifier': Lit(nf, k: false),
                      'value': Lit(bs.keyExpr, k: false),
                      'child': out,
                    },
                    ctorConst: false,
                  );
                } else {
                  emittedLocalPress = true;
                  emittedLocalPressNotifier = true;
                  final p = freshCbParam('isPressed');
                  out = Call(
                    localPressClass,
                    named: {
                      'notifier': Lit(nf, k: false),
                      'onChanged': Fn(p, Lit(setBoolSetExpr(nf, bs.keyExpr, bs.tmpVar, p, bs.initialBool), k: false)),
                      'child': out,
                    },
                    ctorConst: false,
                  );
                }
              } else if (activeLoopNotifiers[(owner, 'active')] case final ln?) {
                emittedLocalPress = true;
                emittedLocalPressNotifier = true;
                final p = freshCbParam('isPressed');
                out = Call(
                  localPressClass,
                  named: {
                    'notifier': Lit(ln.varName, k: false),
                    'onChanged': Fn(p, Lit('${ln.varName}.value = $p', k: false)),
                    'child': out,
                  },
                  ctorConst: false,
                );
              } else {
                String? nf;
                if (curDef != null && typedNotifierParam[(curDef, owner, 'active')] != null) {
                  final np = typedNotifierParam[(curDef, owner, 'active')]!;
                  nf = defIsStateful ? 'widget.$np' : np;
                } else if (defOwners[owner] case final paramName?) {
                  if (dynamicOwners.contains('$owner:active')) {
                    final refParam = defIsStateful ? 'widget.$paramName' : paramName;
                    nf = dynamicFlagExpr(refParam, 'active', inDef: inDef);
                  }
                } else if (boolSlots[(owner, 'active')] case final b?) {
                  nf = notifierExpr(b.fieldName, inDef: inDef);
                }
                if (nf != null) {
                  emittedLocalPress = true;
                  emittedLocalPressNotifier = true;
                  final p = freshCbParam('isPressed');
                  out = Call(
                    localPressClass,
                    named: {
                      'notifier': Lit(nf, k: false),
                      'onChanged': Fn(p, Lit('$nf.value = $p', k: false)),
                      'child': out,
                    },
                    ctorConst: false,
                  );
                }
              }
            }

            final hasHover = c.named['hover'] != null;
            final cursor = c.named['cursor'];
            if (hasHover || cursor != null) {
              final localHover = hasHover && curDef != null ? localDefField[(curDef, owner, 'hover')] : null;
              if (localHover != null) {
                final p = freshCbParam('isHovered');
                if (options.useCssBoxRuntime) {
                  out = Call(
                    'HoverRegion',
                    named: {
                      'onChanged': Lit('($p) { if (mounted) { setState(() => $localHover = $p); } }', k: false),
                      if (cursor != null) 'cursor': cursor,
                      'child': out,
                    },
                    ctorConst: false,
                  );
                } else {
                  emittedLocalHover = true;
                  if (cursor != null) emittedLocalHoverCursor = true;
                  out = Call(
                    localHoverClass,
                    named: {
                      'onChanged': Lit('($p) { if (mounted) { setState(() => $localHover = $p); } }', k: false),
                      if (cursor != null) 'cursor': cursor,
                      'child': out,
                    },
                    ctorConst: false,
                  );
                }
              } else if (hasHover && boolSetSlots[(owner, 'hover')] != null) {
                final bs = boolSetSlots[(owner, 'hover')]!;
                final nf = notifierExpr(bs.fieldName, inDef: inDef);
                if (!bs.initialBool) {
                  emittedSetHover = true;
                  if (cursor != null) emittedSetHoverCursor = true;
                  out = Call(
                    '$setHoverClass<${bs.keyType}>',
                    named: {
                      'notifier': Lit(nf, k: false),
                      'value': Lit(bs.keyExpr, k: false),
                      if (cursor != null) 'cursor': cursor,
                      'child': out,
                    },
                    ctorConst: false,
                  );
                } else {
                  emittedLocalHover = true;
                  emittedLocalHoverNotifier = true;
                  if (cursor != null) emittedLocalHoverCursor = true;
                  final p = freshCbParam('isHovered');
                  out = Call(
                    localHoverClass,
                    named: {
                      'notifier': Lit(nf, k: false),
                      'onChanged': Fn(p, Lit(setBoolSetExpr(nf, bs.keyExpr, bs.tmpVar, p, bs.initialBool), k: false)),
                      if (cursor != null) 'cursor': cursor,
                      'child': out,
                    },
                    ctorConst: false,
                  );
                }
              } else if (hasHover && activeLoopNotifiers[(owner, 'hover')] != null) {
                final ln = activeLoopNotifiers[(owner, 'hover')]!;
                emittedLocalHover = true;
                emittedLocalHoverNotifier = true;
                if (cursor != null) emittedLocalHoverCursor = true;
                final p = freshCbParam('isHovered');
                out = Call(
                  localHoverClass,
                  named: {
                    'notifier': Lit(ln.varName, k: false),
                    'onChanged': Fn(p, Lit('${ln.varName}.value = $p', k: false)),
                    if (cursor != null) 'cursor': cursor,
                    'child': out,
                  },
                  ctorConst: false,
                );
              } else {
                String? nf;
                if (hasHover) {
                  if (curDef != null && typedNotifierParam[(curDef, owner, 'hover')] != null) {
                    final np = typedNotifierParam[(curDef, owner, 'hover')]!;
                    nf = defIsStateful ? 'widget.$np' : np;
                  } else if (defOwners[owner] case final paramName?) {
                    if (dynamicOwners.contains('$owner:hover')) {
                      final refParam = defIsStateful ? 'widget.$paramName' : paramName;
                      nf = dynamicFlagExpr(refParam, 'hover', inDef: inDef);
                    }
                  } else if (boolSlots[(owner, 'hover')] case final b?) {
                    nf = notifierExpr(b.fieldName, inDef: inDef);
                  }
                }
                if (nf != null) {
                  emittedLocalHover = true;
                  emittedLocalHoverNotifier = true;
                  if (cursor != null) emittedLocalHoverCursor = true;
                  final p = freshCbParam('isHovered');
                  out = Call(
                    localHoverClass,
                    named: {
                      'notifier': Lit(nf, k: false),
                      'onChanged': Fn(p, Lit('$nf.value = $p', k: false)),
                      if (cursor != null) 'cursor': cursor,
                      'child': out,
                    },
                    ctorConst: false,
                  );
                } else if (cursor != null) {
                  out = Call(
                    'MouseRegion',
                    named: {
                      'cursor': cursor,
                      'opaque': const Lit('false'),
                      'child': out,
                    },
                    ctorConst: false,
                  );
                }
              }
            }
            if (callLns != null && callLns.isNotEmpty) {
              emittedLocalNotifier = true;
              for (final ln in callLns.reversed) {
                out = Call(
                  '$localNotifierClass<bool>',
                  named: {'initial': Lit('${ln.initialBool}'), 'builder': Fn(ln.varName, out)},
                  ctorConst: false,
                );
              }
            }
            return (node: out, deps: const {}, timing: null);

          case Call c when c.name == 'StateToggle':
            final childRes = walk(c.named['child'] ?? Call('SizedBox.shrink'), curOwner, ownerMotion);
            var child = childRes.node;
            if (childRes.deps.isNotEmpty) {
              child = wrapListenable(child, childRes.deps);
            }
            final rawToggle = c.named['toggle'];
            final gLit = c.named['group'];
            final gName = gLit is Lit && gLit.code.length >= 2 && gLit.code.startsWith("'")
                ? gLit.code.substring(1, gLit.code.length - 1)
                : null;
            final actLit = c.named['action'];
            final action = actLit is Lit && actLit.code.length >= 2 && actLit.code.startsWith("'")
                ? actLit.code.substring(1, actLit.code.length - 1)
                : 'toggle';
            ({String stmt, String? popoverGroupExpr, String? closeStmt}) buildToggleMut(
              X? toggleX,
              Map<String, String> ren,
            ) {
              if (toggleX is Sel) {
                final onM = buildToggleMut(toggleX.on, pushSelRenames(ren, toggleX, true));
                final offM = buildToggleMut(toggleX.off, pushSelRenames(ren, toggleX, false));
                if (onM.stmt == offM.stmt) return onM;
                final flagCode = renderFlagInDef(toggleX.flag);
                if (flagCode == 'true') return onM;
                if (flagCode == 'false') return offM;
                final stmt = onM.stmt.isEmpty
                    ? (offM.stmt.isEmpty ? '' : 'if (!($flagCode)) { ${offM.stmt} }')
                    : (offM.stmt.isEmpty
                          ? 'if ($flagCode) { ${onM.stmt} }'
                          : 'if ($flagCode) { ${onM.stmt} } else { ${offM.stmt} }');
                return (
                  stmt: stmt,
                  popoverGroupExpr: onM.popoverGroupExpr == offM.popoverGroupExpr ? onM.popoverGroupExpr : null,
                  closeStmt: null,
                );
              }
              final rawKey = toggleX is Lit && toggleX.code.length >= 2 && toggleX.code.startsWith("'")
                  ? applyRenamesToKey(toggleX.code.substring(1, toggleX.code.length - 1), ren)
                  : '';
              return mutationFor(
                rawKey,
                curOwner,
                groupName: gName,
                action: action,
                curDef: curDef,
                inDef: inDef,
                defOwners: defOwners,
                defIsStateful: defIsStateful,
                curToggle: curToggle,
                curGroup: curGroup,
                localLoopNotifiers: localLoopNotifiers,
              );
            }
            final mut = buildToggleMut(rawToggle, activeRenames);
            if (mut.stmt.isEmpty) {
              return (node: child, deps: const {}, timing: null);
            }
            final onChanged = c.named['onChanged'];
            final callOnChanged =
                onChanged is Param || (onChanged is Tap && !options.sourceShapeOnly);
            final bodyStmts = [
              'FocusManager.instance.primaryFocus?.unfocus();',
              mut.stmt,
              if (callOnChanged && onChanged is Param) '${onChanged.name}?.call(true);',
            ];
            X out = options.useCssBoxRuntime
                ? Call(
                    'TapAction',
                    named: {
                      'onTap': Lit('() { ${bodyStmts.join(' ')} }', k: false),
                      'child': child,
                    },
                    ctorConst: false,
                  )
                : Call(
                    'FocusableActionDetector',
                    named: {
                      'mouseCursor': const Lit('SystemMouseCursors.click'),
                      'shortcuts': const Lit(
                        '<ShortcutActivator, Intent>{'
                        'SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), '
                        'SingleActivator(LogicalKeyboardKey.space): ActivateIntent()'
                        '}',
                      ),
                      'actions': Lit(
                        '<Type, Action<Intent>>{ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) { ${bodyStmts.join(' ')} return null; })}',
                        k: false,
                      ),
                      'child': Call(
                        'GestureDetector',
                        named: {
                          'behavior': const Lit('HitTestBehavior.opaque'),
                          'onTap': Lit('() { ${bodyStmts.join(' ')} }', k: false),
                          'child': child,
                        },
                        ctorConst: false,
                      ),
                    },
                    ctorConst: false,
                  );
            if (mut.popoverGroupExpr case final popGroup?) {
              _usesTapRegionSurface = true;
              out = Call(
                'TapRegion',
                named: {
                  'groupId': Lit(popGroup, k: false),
                  'child': out,
                },
                ctorConst: false,
              );
            }
            return (node: out, deps: const {}, timing: null);

          case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
              c.pos.length >= 2 &&
              c.pos.last is MapX:
            final rawHolder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            final holder = rawHolder == null ? curOwner : (activeRenames[rawHolder] ?? rawHolder);
            final timing = timingForRead(c, rawHolder ?? curOwner, ownerMotion);
            final baseRes = walk(c.pos[c.pos.length - 2], curOwner, ownerMotion);
            final map = c.pos.last as MapX;
            final deps = <String>{...baseRes.deps};
            X baseOut = baseRes.node;
            // Collect branches in priority order (highest index first), coalesce
            // subsumed/redundant group conditions (`x == 1/2/3` before `x != 0`),
            // then build the minimal right-associative `Sel` chain.
            final branches = <(String, X)>[];
            for (var i = 0; i < map.keys.length; i++) {
              final itemRes = walk(map.items[i], curOwner, ownerMotion);
              final cond = evalKey(
                applyRenamesToKey(map.keys[i], activeRenames),
                holder,
                curDef: curDef,
                inDef: inDef,
                defOwners: defOwners,
                defIsStateful: defIsStateful,
                curToggle: curToggle,
                curGroup: curGroup,
                localLoopNotifiers: localLoopNotifiers,
              );
              deps.addAll(itemRes.deps);
              deps.addAll(cond.notifiers);
              if (cond.expr == 'false') continue;
              if (cond.expr == 'true') {
                baseOut = itemRes.node;
                branches.clear();
                continue;
              }
              var arm = itemRes.node;
              if (cond.autoPopoverNotifier case final nf?) {
                if (arm is Call && _isWrapSafeWidget(arm, defNames)) {
                  _usesTapRegionSurface = true;
                  _usesServicesImport = true;
                  arm = Call(
                    'TapRegion',
                    named: {
                      'groupId': Lit(nf, k: false),
                      'onTapOutside': Fn('_', Lit('$nf.value = false', k: false)),
                      'child': Call(
                        'CallbackShortcuts',
                        named: {
                          'bindings': Lit(
                            '<ShortcutActivator, VoidCallback>{const SingleActivator(LogicalKeyboardKey.escape): () => $nf.value = false}',
                            k: false,
                          ),
                          'child': Call('Focus', named: {'autofocus': const Lit('true'), 'child': arm}, ctorConst: false),
                        },
                        ctorConst: false,
                      ),
                    },
                    ctorConst: false,
                  );
                }
              } else if (cond.escapeDialogNotifier case final nf?) {
                if (arm is Call && _isWrapSafeWidget(arm, defNames)) {
                  _usesServicesImport = true;
                  arm = Call(
                    'CallbackShortcuts',
                    named: {
                      'bindings': Lit(
                        '<ShortcutActivator, VoidCallback>{const SingleActivator(LogicalKeyboardKey.escape): () => $nf.value = false}',
                        k: false,
                      ),
                      'child': Call('Focus', named: {'autofocus': const Lit('true'), 'child': arm}, ctorConst: false),
                    },
                    ctorConst: false,
                  );
                }
              }
              branches.add((cond.expr, arm));
            }
            // High-to-low priority list (`branches.last` is tested first).
            final hiToLo = branches.reversed.toList();
            final pruned = <(String, X)>[];
            final seenConds = <String>{};
            for (final b in hiToLo) {
              if (!seenConds.add(b.$1)) continue;
              pruned.add(b);
            }
            while (pruned.isNotEmpty && _same(pruned.last.$2, baseOut)) {
              pruned.removeLast();
            }
            var changedSel = true;
            while (changedSel) {
              changedSel = false;
              for (var i = 0; i + 1 < pruned.length; i++) {
                if (_same(pruned[i].$2, pruned[i + 1].$2)) {
                  pruned[i] = (_mergeOrCond(pruned[i].$1, pruned[i + 1].$1), pruned[i].$2);
                  pruned.removeAt(i + 1);
                  changedSel = true;
                  break;
                }
              }
            }
            // Factor paired light/dark state branches:
            //   `(context.isDark && P_0..P_{k-1}) ? d_r : (P_0..P_{k-1}) ? l_r : base`
            //   -> `P_r ? _dark(l_r, d_r) : base`
            // and trailing `context.isDark ? d : base` -> `_dark(base, d)`.
            var factoredDark = true;
            while (factoredDark) {
              factoredDark = false;
              for (var i = 0; i < pruned.length && !factoredDark; i++) {
                final maxK = (pruned.length - i) ~/ 2;
                for (var k = maxK; k >= 1; k--) {
                  var match = true;
                  for (var r = 0; r < k; r++) {
                    final stripped = _stripDarkConjunct(pruned[i + r].$1);
                    if (stripped == null || stripped != pruned[i + k + r].$1) {
                      match = false;
                      break;
                    }
                  }
                  if (!match) continue;
                  for (var r = 0; r < k; r++) {
                    final baseCond = pruned[i + k + r].$1;
                    final darkVal = pruned[i + r].$2;
                    final lightVal = pruned[i + k + r].$2;
                    pruned[i + r] = (baseCond, _dark(lightVal, darkVal));
                  }
                  pruned.removeRange(i + k, i + 2 * k);
                  factoredDark = true;
                  break;
                }
              }
            }
            if (pruned.isNotEmpty && pruned.last.$1 == 'context.isDark') {
              baseOut = _dark(baseOut, pruned.removeLast().$2);
            }
            var out = baseOut;
            // Canonicalize a single-arm negated equality `x.value != k ? B : A`
            // into `x.value == k ? A : B` (strictly atomic `lhs != rhs`, no
            // compound `&&`/`||`) so initially-checked radios/toggles match
            // unchecked siblings identically and `!(x != k)` becomes `x == k`.
            if (pruned.length == 1) {
              final m = RegExp(
                r"^([A-Za-z_][A-Za-z0-9_.]*)\s*!=\s*(-?\d+|'[^']*'|[A-Za-z_][A-Za-z0-9_.]*)$",
              ).firstMatch(pruned.single.$1.trim());
              if (m != null) {
                out = Sel('', Param('${m[1]!} == ${m[2]!}'), out, pruned.single.$2);
              } else {
                out = Sel('', Param(pruned.single.$1), pruned.single.$2, out);
              }
            } else {
              for (var i = pruned.length - 1; i >= 0; i--) {
                out = Sel('', Param(pruned[i].$1), pruned[i].$2, out);
              }
            }
            return (node: out, deps: deps, timing: pruned.isEmpty ? baseRes.timing : (timing ?? baseRes.timing));

          case Call c:
            final wrapLns = loopWrapNotifiers[c];
            final prevLoopNotifiers = localLoopNotifiers;
            if (wrapLns != null && wrapLns.isNotEmpty) {
              localLoopNotifiers = {
                ...localLoopNotifiers,
                for (final ln in wrapLns)
                  (ln.owner, ln.atom): (
                    varName: ln.varName,
                    isAutoPopover: ln.isAutoPopover,
                    isEscapeDialog: ln.isEscapeDialog,
                  ),
              };
            }
            final deps = <String>{};
            _SimpleTiming? propTiming;
            final newPos = <X>[];
            final newNamed = <String, X>{};
            try {
              for (final p in c.pos) {
                final r = walk(p, curOwner, ownerMotion);
                newPos.add(r.node);
                deps.addAll(r.deps);
                propTiming ??= r.timing;
              }
              for (final e in c.named.entries) {
                final r = walk(e.value, curOwner, ownerMotion);
                newNamed[e.key] = r.node;
                deps.addAll(r.deps);
                if (e.key != 'child' && e.key != 'children' && r.timing != null) {
                  propTiming ??= r.timing;
                }
              }
              if (defAmbientParams[c.name] case final amb?) {
                for (final e in amb.entries) {
                  if (newNamed.containsKey(e.value)) continue;
                  final cond = evalKey(
                    ':${e.key}',
                    curOwner,
                    curDef: curDef,
                    inDef: inDef,
                    defOwners: defOwners,
                    defIsStateful: defIsStateful,
                    curToggle: curToggle,
                    curGroup: curGroup,
                    localLoopNotifiers: localLoopNotifiers,
                  );
                  deps.addAll(cond.notifiers);
                  newNamed[e.value] = cond.expr == 'false'
                      ? const Lit('false')
                      : (cond.expr == 'true' ? const Lit('true') : Lit(cond.expr, k: false));
                }
              }
            } finally {
              localLoopNotifiers = prevLoopNotifiers;
            }
            if (defScopedParams[c.name] case final sc?) {
              if (sc['~toggleRead'] case final pName? when !newNamed.containsKey(pName)) {
                if (curToggle case final ct?) {
                  if (ct.dep case final d?) deps.add(d);
                  newNamed[pName] = Lit(ct.readExpr, k: false);
                } else {
                  newNamed[pName] = const Lit('false');
                }
              }
              if (sc['~toggleWrite'] case final pName? when !newNamed.containsKey(pName)) {
                if (curToggle case final ct?) {
                  final cbExpr = ct.forwardCb ?? '() { ${ct.toggleStmt} }';
                  newNamed[pName] = Lit(cbExpr, k: false);
                } else {
                  newNamed[pName] = const Lit('() {}', k: false);
                }
              }
              if (sc['~groupRead'] case final pName? when !newNamed.containsKey(pName)) {
                if (curGroup case final cg?) {
                  if (cg.dep case final d?) deps.add(d);
                  newNamed[pName] = Lit(cg.readExpr, k: false);
                } else {
                  newNamed[pName] = const Lit('-1');
                }
              }
              if (sc['~groupWrite'] case final pName? when !newNamed.containsKey(pName)) {
                if (curGroup case final cg?) {
                  final cbExpr = cg.forwardCb ?? '(i) { ${cg.selectStmt('i')} }';
                  newNamed[pName] = Lit(cbExpr, k: false);
                } else {
                  newNamed[pName] = const Lit('(_) {}', k: false);
                }
              }
            }
            if (c.name == 'HtmlTextInput') {
              newNamed.removeWhere(
                (k, v) =>
                    (k == 'onFocusChanged' || k == 'onEmptyChanged') &&
                    v is Fn &&
                    v.body is Lit &&
                    (v.body as Lit).code == 'null',
              );
            }
            X rebuilt = c.rebuild(pos: newPos, named: newNamed);

            // Upgrade animated property widgets to standard Flutter implicit animations.
            if (propTiming != null && !propTiming.isInstant && _isWrapSafeWidget(c, defNames)) {
              rebuilt = _upgradeToImplicitAnimated(rebuilt as Call, propTiming);
            }

            if (deps.isNotEmpty && _isWrapSafeWidget(c, defNames)) {
              rebuilt = wrapListenable(rebuilt, deps);
              if (wrapLns != null && wrapLns.isNotEmpty) {
                emittedLocalNotifier = true;
                for (final ln in wrapLns.reversed) {
                  rebuilt = Call(
                    '$localNotifierClass<bool>',
                    named: {'initial': Lit('${ln.initialBool}'), 'builder': Fn(ln.varName, rebuilt)},
                    ctorConst: false,
                  );
                }
              }
              return (node: rebuilt, deps: const {}, timing: null);
            }
            if (wrapLns != null && wrapLns.isNotEmpty) {
              emittedLocalNotifier = true;
              for (final ln in wrapLns.reversed) {
                rebuilt = Call(
                  '$localNotifierClass<bool>',
                  named: {'initial': Lit('${ln.initialBool}'), 'builder': Fn(ln.varName, rebuilt)},
                  ctorConst: false,
                );
              }
              return (node: rebuilt, deps: const {}, timing: null);
            }
            return (node: rebuilt, deps: deps, timing: propTiming);

          case MapX m:
            final deps = <String>{};
            final items = <X>[];
            for (final i in m.items) {
              final r = walk(i, curOwner, ownerMotion);
              items.add(r.node);
              deps.addAll(r.deps);
            }
            return (node: MapX(m.keys, items), deps: deps, timing: null);

          case TypedListX l:
            final deps = <String>{};
            final items = <X>[];
            for (final i in l.items) {
              final r = walk(i, curOwner, ownerMotion);
              if (r.node case final Cond cc when cc.test == 'false') continue;
              if (r.node case final Cond cc when cc.test == 'true') {
                items.add(cc.item);
              } else {
                items.add(r.node);
              }
              deps.addAll(r.deps);
            }
            return (node: TypedListX(l.elementType, items), deps: deps, timing: null);

          case ListX l:
            final deps = <String>{};
            final items = <X>[];
            for (final i in l.items) {
              final r = walk(i, curOwner, ownerMotion);
              if (r.node case final Cond cc when cc.test == 'false') continue;
              if (r.node case final Cond cc when cc.test == 'true') {
                items.add(cc.item);
              } else {
                items.add(r.node);
              }
              deps.addAll(r.deps);
            }
            return (node: ListX(items), deps: deps, timing: null);

          case Named nm:
            final r = walk(nm.inner, curOwner, ownerMotion);
            return (node: Named(nm.name, r.node), deps: r.deps, timing: r.timing);

          case Fn f:
            final r = walk(f.body, curOwner, ownerMotion);
            // If `Fn` is a widget builder callback with leftover deps, wrap its body.
            if (r.deps.isNotEmpty && r.node is Call && _isWrapSafeWidget(r.node as Call, defNames)) {
              return (node: Fn(f.params, wrapListenable(r.node, r.deps)), deps: const {}, timing: null);
            }
            return (node: Fn(f.params, r.node), deps: r.deps, timing: r.timing);

          case Then t:
            final r = walk(t.target, curOwner, ownerMotion);
            return (node: Then(r.node, t.suffix), deps: r.deps, timing: r.timing);

          case Pick p:
            final deps = <String>{};
            final runs = <(int, X)>[];
            _SimpleTiming? timing;
            for (final (bp, v) in p.runs) {
              final r = walk(v, curOwner, ownerMotion);
              runs.add((bp, r.node));
              deps.addAll(r.deps);
              timing ??= r.timing;
            }
            return (node: Pick(runs, p.tokens), deps: deps, timing: timing);

          case Cond c:
            final deps = <String>{};
            String? popNotifier;
            final escDlgNotifiers = <String>{};
            String negateExpr(String expr) {
              final e = expr.trim();
              if (e == 'false') return 'true';
              if (e == 'true') return 'false';
              if (!e.contains(' && ') && !e.contains(' || ')) {
                if (e.contains(' == ')) return e.replaceFirst(' == ', ' != ');
                if (e.contains(' != ')) return e.replaceFirst(' != ', ' == ');
                if (e.startsWith('!') && !e.contains(' ')) return e.substring(1);
                if (!e.contains(' ')) return '!$e';
              }
              if (e.startsWith('(') && e.endsWith(')')) return '!$e';
              return '!($e)';
            }

            final replaced = c.test.replaceAllMapped(RegExp(r"(!)?context\.isOn\('([^']*)'\)"), (m) {
              final negated = m[1] != null;
              final res = evalKey(
                applyRenamesToKey(m[2]!, activeRenames),
                curOwner,
                curDef: curDef,
                inDef: inDef,
                defOwners: defOwners,
                defIsStateful: defIsStateful,
                curToggle: curToggle,
                curGroup: curGroup,
                localLoopNotifiers: localLoopNotifiers,
              );
              deps.addAll(res.notifiers);
              if (!negated) {
                popNotifier ??= res.autoPopoverNotifier;
                if (res.escapeDialogNotifier case final dlgNf?) {
                  escDlgNotifiers.add(dlgNf);
                }
              }
              return negated ? negateExpr(res.expr) : res.expr;
            });
            String stripParens(String s) {
              var r = s.trim();
              while (r.startsWith('(') && r.endsWith(')')) {
                var d = 0;
                var ok = true;
                for (var i = 0; i < r.length - 1; i++) {
                  if (r[i] == '(') d++;
                  if (r[i] == ')') d--;
                  if (d == 0) {
                    ok = false;
                    break;
                  }
                }
                if (!ok) break;
                r = r.substring(1, r.length - 1).trim();
              }
              return r;
            }

            List<String> splitTopLevel(String s, String op) {
              final parts = <String>[];
              var depth = 0, start = 0;
              for (var i = 0; i < s.length; i++) {
                final ch = s[i];
                if (ch == '(') {
                  depth++;
                } else if (ch == ')') {
                  depth--;
                } else if (depth == 0 && s.startsWith(op, i)) {
                  parts.add(s.substring(start, i).trim());
                  i += op.length - 1;
                  start = i + 1;
                }
              }
              parts.add(s.substring(start).trim());
              return parts;
            }

            String simplifyTest(String t) {
              final trimmed = stripParens(t);
              final orParts = splitTopLevel(trimmed, ' || ');
              if (orParts.length > 1) {
                final keptOr = <String>[];
                for (final rawPart in orParts) {
                  final p = simplifyTest(rawPart);
                  if (p == 'true') return 'true';
                  if (p.isEmpty || p == 'false') continue;
                  if (!keptOr.contains(p)) keptOr.add(p);
                }
                if (keptOr.isEmpty) return 'false';
                return keptOr.join(' || ');
              }
              // Split top-level `&&` conjunctions so any `false` collapses the whole test.
              final parts = splitTopLevel(trimmed, ' && ');
              if (parts.length > 1) {
                final kept = <String>[];
                for (final rawPart in parts) {
                  final p = simplifyTest(rawPart);
                  if (p == 'false') return 'false';
                  if (p.isEmpty || p == 'true') continue;
                  final wrapped = splitTopLevel(p, ' || ').length > 1 ? '($p)' : p;
                  if (!kept.contains(wrapped)) kept.add(wrapped);
                }
                if (kept.length > 1) {
                  final eqs = <(String, int)>[];
                  final eqRx = RegExp(r'^(.+?)\s*==\s*(-?\d+)$');
                  final neRx = RegExp(r'^(.+?)\s*!=\s*(-?\d+)$');
                  for (final p in kept) {
                    if (eqRx.firstMatch(stripParens(p)) case final m?) {
                      eqs.add((m[1]!.trim(), int.parse(m[2]!)));
                    }
                  }
                  if (eqs.isNotEmpty) {
                    kept.removeWhere((p) {
                      if (neRx.firstMatch(stripParens(p)) case final m?) {
                        final lhs = m[1]!.trim(), val = int.parse(m[2]!);
                        return eqs.any((e) => e.$1 == lhs && e.$2 != val);
                      }
                      return false;
                    });
                  }
                }
                if (kept.isEmpty) return 'true';
                return kept.join(' && ');
              }
              return trimmed;
            }

            final newTest = simplifyTest(replaced);
            if (newTest == 'false') {
              return (
                node: c.withParts('false', c.item, disjointTags: c.disjointTags, emitterOwned: c.emitterOwned),
                deps: const {},
                timing: null,
              );
            }
            final itemRes = walk(c.item, curOwner, ownerMotion);
            var item = itemRes.node;
            deps.addAll(itemRes.deps);
            if (popNotifier case final nf? when !c.test.trimLeft().startsWith('!')) {
              _usesTapRegionSurface = true;
              _usesServicesImport = true;
              final escAll = <String>{nf, ...escDlgNotifiers};
              final escCb = escAll.length == 1
                  ? '() => ${escAll.first}.value = false'
                  : '() { ${escAll.map((n) => '$n.value = false;').join(' ')} }';
              // Wrap popover content (inside Positioned/FixedLayer/Cond if needed) in TapRegion + Escape shortcut.
              X wrapPop(X target) {
                if (target is Cond) {
                  return target.withItem(wrapPop(target.item));
                }
                if (target is Pick) {
                  return Pick([for (final (bp, v) in target.runs) (bp, wrapPop(v))], target.tokens);
                }
                if (target is Call &&
                    (target.name == 'Positioned' || target.name == 'Positioned.fill' || target.name == 'FixedLayer') &&
                    target.named['child'] != null) {
                  return Call(
                    target.name,
                    pos: target.pos,
                    named: {...target.named, 'child': wrapPop(target.named['child']!)},
                    ctorConst: false,
                  )..why = target.why;
                }
                if (target is Call && target.name == 'Stack' && target.named['children'] is ListX) {
                  final kids = (target.named['children']! as ListX).items;
                  final hasUnconditional = kids.any((k) => k is! Cond);
                  return Call(
                    'Stack',
                    pos: target.pos,
                    named: {
                      ...target.named,
                      'children': ListX([
                        for (final k in kids) (hasUnconditional && k is Cond) ? k : wrapPop(k),
                      ]),
                    },
                    ctorConst: false,
                  )..why = target.why;
                }
                return Call(
                  'TapRegion',
                  named: {
                    'groupId': Lit(nf, k: false),
                    'onTapOutside': Fn('_', Lit('$nf.value = false', k: false)),
                    'child': Call(
                      'CallbackShortcuts',
                      named: {
                        'bindings': Lit(
                          '<ShortcutActivator, VoidCallback>{const SingleActivator(LogicalKeyboardKey.escape): $escCb}',
                          k: false,
                        ),
                        'child': Call('Focus', named: {'autofocus': const Lit('true'), 'child': target}, ctorConst: false),
                      },
                      ctorConst: false,
                    ),
                  },
                  ctorConst: false,
                );
              }

              item = wrapPop(item);
            } else if (escDlgNotifiers.isNotEmpty && !c.test.trimLeft().startsWith('!')) {
              _usesServicesImport = true;
              final escCb = escDlgNotifiers.length == 1
                  ? '() => ${escDlgNotifiers.first}.value = false'
                  : '() { ${escDlgNotifiers.map((n) => '$n.value = false;').join(' ')} }';
              // Wrap modal <dialog> layer (inside Positioned/FixedLayer/Cond if needed) in Escape shortcut without outside-tap light-dismiss.
              X wrapEsc(X target) {
                if (target is Cond) {
                  return target.withItem(wrapEsc(target.item));
                }
                if (target is Pick) {
                  return Pick([for (final (bp, v) in target.runs) (bp, wrapEsc(v))], target.tokens);
                }
                if (target is Call &&
                    (target.name == 'Positioned' || target.name == 'Positioned.fill' || target.name == 'FixedLayer') &&
                    target.named['child'] != null) {
                  return Call(
                    target.name,
                    pos: target.pos,
                    named: {...target.named, 'child': wrapEsc(target.named['child']!)},
                    ctorConst: false,
                  )..why = target.why;
                }
                return Call(
                  'CallbackShortcuts',
                  named: {
                    'bindings': Lit(
                      '<ShortcutActivator, VoidCallback>{const SingleActivator(LogicalKeyboardKey.escape): $escCb}',
                      k: false,
                    ),
                    'child': Call('Focus', named: {'autofocus': const Lit('true'), 'child': target}, ctorConst: false),
                  },
                  ctorConst: false,
                );
              }

              item = wrapEsc(item);
            }
            return (
              node: c.withParts(newTest, item, disjointTags: c.disjointTags, emitterOwned: c.emitterOwned),
              deps: deps,
              timing: null,
            );

          case ForX f:
            final deps = <String>{};
            final dataRes = f.data == null ? null : walk(f.data!, curOwner, ownerMotion);
            if (dataRes != null) deps.addAll(dataRes.deps);
            final bodyRes = walk(f.body, curOwner, ownerMotion);
            var bodyNode = bodyRes.node;
            if (bodyNode case final Cond cc when cc.test == 'true') {
              bodyNode = cc.item;
            } else if (bodyNode case final Cond cc when cc.test == 'false') {
              return (node: Cond('false', f, emitterOwned: true), deps: const {}, timing: null);
            }
            deps.addAll(bodyRes.deps);
            return (
              node: f.withParts(dataRes?.node, bodyNode),
              deps: deps,
              timing: null,
            );

          case RecordX r:
            final deps = <String>{};
            final fields = <(String, X)>[];
            for (final (k, v) in r.fields) {
              final res = walk(v, curOwner, ownerMotion);
              fields.add((k, res.node));
              deps.addAll(res.deps);
            }
            return (node: RecordX(fields), deps: deps, timing: null);

          case Lit _ || Param _ || Tap _ || Tok _:
            return (node: x, deps: const {}, timing: null);
        }
      }

      return walk(root, null, const {});
    }

    // 8. Rewrite `_tree` and every `_Def`!
    if (_tree != null) {
      final res = rewriteTree(
        _tree!,
        curDef: null,
        inDef: false,
        defOwners: const {},
        defSubst: const {},
        defIsStateful: false,
      );
      _tree = res.deps.isNotEmpty ? wrapListenable(res.node, res.deps) : res.node;
    }
    for (final d in _defs) {
      final res = rewriteTree(
        d.body,
        curDef: d,
        inDef: true,
        defOwners: d.owners,
        defSubst: d.subst,
        defIsStateful: d.isStateful,
      );
      d.body = res.deps.isNotEmpty ? wrapListenable(res.node, res.deps) : res.node;
    }

    // 8a. Prune dead unreferenced parameters from `_Def`s (e.g. leftover
    //     `context.stateOf` holder IDs like `iId` / `bkOnId` / `coachPhotoId`
    //     that vanished once `CssStates` was eliminated) and clean call sites.
    {
      var prunedAny = true;
      while (prunedAny) {
        prunedAny = false;
        final droppedByDef = <String, Set<String>>{};
        for (final d in _defs) {
          if (d.params.isEmpty) continue;
          final usedParams = <String>{};
          final idRe = RegExp(r'\b([A-Za-z_]\w*)\b');
          void scanCodeIds(String code) {
            for (final m in idRe.allMatches(code)) {
              usedParams.add(m[1]!);
            }
          }

          for (final dis in d.localDisclosures) {
            scanCodeIds(dis.initialExpr);
          }
          final seenUsed = Set<X>.identity();
          void scanUsed(X x) {
            if (d.subst[x] case final mapped?) {
              if (mapped is Param) {
                usedParams.add(mapped.name);
                final dot = mapped.name.indexOf('.');
                if (dot > 0) usedParams.add(mapped.name.substring(0, dot));
              } else {
                scanUsed(mapped);
              }
              return;
            }
            if (!seenUsed.add(x)) return;
            switch (x) {
              case Ref r:
                scanUsed(r.call ?? r.body);
              case Param p:
                scanCodeIds(p.name);
              case Lit l:
                scanCodeIds(l.code);
                // Check string literals that match an active `d.owners` key.
                if (d.owners.isNotEmpty && l.code.contains("'")) {
                  for (final m in RegExp(r"'([^'\\$]*)'").allMatches(l.code)) {
                    final body = m[1]!;
                    if (d.owners[body] case final op?) usedParams.add(op);
                    for (final part in body.split(' ')) {
                      if (ownerOf(part) case (final name, _)) {
                        if (d.owners[name] case final op?) usedParams.add(op);
                      }
                    }
                  }
                }
              case Tok t:
                scanUsed(t.value);
              case Sel s:
                scanUsed(s.flag);
                scanUsed(s.on);
                scanUsed(s.off);
              case Call c:
                c.pos.forEach(scanUsed);
                c.named.values.forEach(scanUsed);
              case MapX m:
                m.items.forEach(scanUsed);
              case ListX l:
                l.items.forEach(scanUsed);
              case Named nm:
                scanUsed(nm.inner);
              case Fn f:
                scanUsed(f.body);
              case Then t:
                scanCodeIds(t.suffix);
                scanUsed(t.target);
              case Pick p:
                for (final (_, v) in p.runs) {
                  scanUsed(v);
                }
              case Cond c:
                scanCodeIds(c.test);
                scanUsed(c.item);
              case ForX f:
                if (f.data != null) scanUsed(f.data!);
                scanUsed(f.body);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  scanUsed(v);
                }
              case Tap _:
            }
          }

          scanUsed(d.body);
          final dead = <String>{
            for (final p in d.params)
              if (!usedParams.contains(p.$1)) p.$1,
          };
          if (dead.isNotEmpty) {
            d.params.removeWhere((p) => dead.contains(p.$1));
            d.owners.removeWhere((_, v) => dead.contains(v));
            droppedByDef[d.name] = dead;
            prunedAny = true;
          }
        }
        if (droppedByDef.isNotEmpty) {
          final seenStrip = Set<X>.identity();
          void stripCalls(X x) {
            if (!seenStrip.add(x)) return;
            switch (x) {
              case Ref r:
                if (r.call != null) stripCalls(r.call!);
                stripCalls(r.body);
              case Sel s:
                stripCalls(s.flag);
                stripCalls(s.on);
                stripCalls(s.off);
              case Call c:
                if (droppedByDef[c.name] case final dead?) {
                  for (final p in dead) {
                    c.named.remove(p);
                  }
                }
                c.pos.forEach(stripCalls);
                c.named.values.forEach(stripCalls);
              case MapX m:
                m.items.forEach(stripCalls);
              case ListX l:
                l.items.forEach(stripCalls);
              case Named nm:
                stripCalls(nm.inner);
              case Fn f:
                stripCalls(f.body);
              case Then t:
                stripCalls(t.target);
              case Pick p:
                for (final (_, v) in p.runs) {
                  stripCalls(v);
                }
              case Cond c:
                stripCalls(c.item);
              case ForX f:
                if (f.data != null) stripCalls(f.data!);
                stripCalls(f.body);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  stripCalls(v);
                }
              case Lit _ || Param _ || Tap _ || Tok _:
            }
          }

          if (_tree != null) stripCalls(_tree!);
          for (final d in _defs) {
            stripCalls(d.body);
          }
        }
      }
      // Also strip record fields from `_dataDecls` that are no longer referenced anywhere.
      if (_dataDecls.isNotEmpty) {
        final usedBinderFields = <(String, String)>{};
        final seenDataRef = Set<X>.identity();
        void scanDataFields(X x, Map<String, String> binderToData) {
          if (!seenDataRef.add(x)) return;
          switch (x) {
            case Ref r:
              scanDataFields(r.call ?? r.body, binderToData);
            case ForX f:
              if (f.data != null) scanDataFields(f.data!, binderToData);
              var next = binderToData;
              if (f.binder.isNotEmpty && f.data is Lit) {
                next = {...binderToData, f.binder: (f.data! as Lit).code};
              }
              scanDataFields(f.body, next);
            case Lit l:
              if (binderToData.isNotEmpty && l.code.contains('.')) {
                for (final m in RegExp(r'\b([A-Za-z_]\w*)\.([A-Za-z_]\w*)\b').allMatches(l.code)) {
                  if (binderToData[m[1]!] case final dName?) {
                    usedBinderFields.add((dName, m[2]!));
                  }
                }
              }
            case Sel s:
              scanDataFields(s.flag, binderToData);
              scanDataFields(s.on, binderToData);
              scanDataFields(s.off, binderToData);
            case Call c:
              for (final p in c.pos) {
                scanDataFields(p, binderToData);
              }
              for (final v in c.named.values) {
                scanDataFields(v, binderToData);
              }
            case MapX m:
              for (final i in m.items) {
                scanDataFields(i, binderToData);
              }
            case ListX l:
              for (final i in l.items) {
                scanDataFields(i, binderToData);
              }
            case Named nm:
              scanDataFields(nm.inner, binderToData);
            case Fn f:
              scanDataFields(f.body, binderToData);
            case Then t:
              scanDataFields(t.target, binderToData);
            case Pick p:
              for (final (_, v) in p.runs) {
                scanDataFields(v, binderToData);
              }
            case Cond c:
              scanDataFields(c.item, binderToData);
            case RecordX r:
              for (final (_, v) in r.fields) {
                scanDataFields(v, binderToData);
              }
            case Param _ || Tap _ || Tok _:
          }
        }

        if (_tree != null) scanDataFields(_tree!, const {});
        for (final d in _defs) {
          scanDataFields(d.body, const {});
        }
        for (final dd in _dataDecls) {
          if (dd.items.isEmpty || dd.items.first is! RecordX) continue;
          final firstRec = dd.items.first as RecordX;
          final deadFields = <String>{
            for (final (fk, _) in firstRec.fields)
              if (!usedBinderFields.contains((dd.name, fk))) fk,
          };
          if (deadFields.isEmpty || deadFields.length >= firstRec.fields.length) continue;
          // Rebuild elementType and RecordX items without dead fields.
          final typeBody = dd.elementType.trim();
          if (!typeBody.startsWith('({') || !typeBody.endsWith('})')) continue;
          final parts = typeBody.substring(2, typeBody.length - 2).split(',').map((s) => s.trim()).where((s) => s.isNotEmpty);
          final keptParts = <String>[];
          for (final p in parts) {
            final lastSp = p.lastIndexOf(' ');
            final fName = lastSp > 0 ? p.substring(lastSp + 1).trim() : '';
            if (!deadFields.contains(fName)) keptParts.add(p);
          }
          if (keptParts.isEmpty) continue;
          dd.elementType = '({${keptParts.join(', ')}})';
          for (var i = 0; i < dd.items.length; i++) {
            final rec = dd.items[i] as RecordX;
            dd.items[i] = RecordX([
              for (final (k, v) in rec.fields)
                if (!deadFields.contains(k)) (k, v),
            ]);
          }
        }
      }
    }

    // 8b. Phase 4: Lower all `@keyframes` (`context.keyframes(...)`) to clean
    //     per-element `StatefulWidget`s AFTER all `StateOwner`/`context.state*`
    //     have been rewritten to pure Flutter.
    _lowerKeyframesToStatefulWidgets(
      scopeClass: needsScope ? scopeClass : null,
      evalPause: (spec, inDef, defOwners, defIsStateful) {
        final deps = <String>{};
        X out = Lit('${spec.pausedAtRest}');
        for (final pk in spec.pauseKeys) {
          final cond = evalKey(
            _sk(pk),
            spec.ownerName,
            curDef: null,
            inDef: inDef,
            defOwners: defOwners,
            defIsStateful: defIsStateful,
          );
          if (cond.expr == 'false') continue;
          deps.addAll(cond.notifiers);
          out = cond.expr == 'true' ? const Lit('true') : Sel('', Param(cond.expr), const Lit('true'), out);
        }
        for (final rk in spec.resumeKeys) {
          final cond = evalKey(
            _sk(rk),
            spec.ownerName,
            curDef: null,
            inDef: inDef,
            defOwners: defOwners,
            defIsStateful: defIsStateful,
          );
          if (cond.expr == 'false') continue;
          deps.addAll(cond.notifiers);
          out = cond.expr == 'true' ? const Lit('false') : Sel('', Param(cond.expr), const Lit('false'), out);
        }
        return (expr: out, deps: deps);
      },
      wrapListenable: wrapListenable,
    );

    // 9. Emit typed controller / scope classes.
    if (hasAnySlots) {
      if (needsScope) {
        _screenControllerClass = controllerClass;
        _screenScopeClass = scopeClass;
        _screenUsesScope = true;
        _controllerBoolNotifierFields
          ..clear()
          ..addAll([for (final s in boolSlots.values) s.fieldName]);
        final dynamicGroupSlotDecls = <String>[];
        for (final gName in dynamicGroupNames) {
          final slot = groupSlots[gName];
          final rawSlots = _stateGroups[gName];
          if (slot == null || rawSlots == null) continue;
          final entries = <String>[];
          for (var i = 0; i < rawSlots.length; i++) {
            final s = rawSlots[i];
            final at = s.indexOf(':');
            if (at > 0) entries.add('${str(s.substring(0, at))}: $i');
          }
          dynamicGroupSlotDecls.add('  static const _${slot.fieldName}Slots = <String, int>{${entries.join(', ')}};');
        }
        final initialTrueFlags = <String>[
          if (hasDynamicFlags) ...[
            for (final e in ownerInitialChecked.entries)
              if (e.value) '${e.key}:checked',
            for (final e in ownerInitialOpen.entries)
              if (e.value) '${e.key}:open',
          ],
        ]..sort();
        final ctrlFields = <String>[
          ...dynamicGroupSlotDecls,
          if (initialTrueFlags.isNotEmpty)
            '  static const _initialTrueFlags = <String>{${initialTrueFlags.map(str).join(', ')}};',
          for (final s in groupSlots.values) '  final ${s.fieldName} = ValueNotifier<int>(${s.initialInt});',
          for (final s in boolSlots.values) '  final ${s.fieldName} = ValueNotifier<bool>(${s.initialBool});',
          for (final s in boolSetSlots.values)
            '  final ${s.fieldName} = ValueNotifier<Set<${s.keyType}>>(<${s.keyType}>{});',
          if (hasDynamicFlags) '  final Map<String, ValueNotifier<bool>> _flags = <String, ValueNotifier<bool>>{};',
        ];
        final ctrlDispose = <String>[
          for (final s in groupSlots.values) '    ${s.fieldName}.dispose();',
          for (final e in boolSlots.entries) ...[
            if (emittedLocalHoverNotifier && e.key.$2 == 'hover') '    $localHoverClass.cancel(${e.value.fieldName});',
            if (emittedLocalPressNotifier && e.key.$2 == 'active') '    $localPressClass.cancel(${e.value.fieldName});',
            '    ${e.value.fieldName}.dispose();',
          ],
          for (final e in boolSetSlots.entries) ...[
            if (emittedSetHover && e.key.$2 == 'hover') '    $setHoverClass.cancel(${e.value.fieldName});',
            if (emittedLocalHoverNotifier && e.key.$2 == 'hover' && e.value.initialBool)
              '    $localHoverClass.cancel(${e.value.fieldName});',
            if (emittedSetPress && e.key.$2 == 'active') '    $setPressClass.cancel(${e.value.fieldName});',
            if (emittedLocalPressNotifier && e.key.$2 == 'active' && e.value.initialBool)
              '    $localPressClass.cancel(${e.value.fieldName});',
            if (emittedSetFocus &&
                (e.key.$2 == 'focus' || e.key.$2 == 'focus-visible' || e.key.$2 == 'focus-within'))
              '    $setFocusClass.cancel(${e.value.fieldName});',
            '    ${e.value.fieldName}.dispose();',
          ],
          if (hasDynamicFlags) ...[
            '    for (final n in _flags.values) {',
            if (emittedLocalHoverNotifier) '      $localHoverClass.cancel(n);',
            if (emittedLocalPressNotifier) '      $localPressClass.cancel(n);',
            '      n.dispose();',
            '    }',
          ],
        ];
        final dynamicAtoms = <String>{
          for (final d in dynamicOwners)
            if (d.contains(':')) d.substring(d.indexOf(':') + 1),
        };
        final aliasedBoolCases = <String>[
          if (hasDynamicFlags)
            for (final entry in boolSlots.entries)
              if (dynamicAtoms.contains(entry.key.$2))
                "    ${str('${entry.key.$1}:${entry.key.$2}')} => ${entry.value.fieldName},",
        ];
        final flagFallback = initialTrueFlags.isNotEmpty
            ? '_flags.putIfAbsent(key, () => ValueNotifier<bool>(_initialTrueFlags.contains(key)))'
            : '_flags.putIfAbsent(key, () => ValueNotifier<bool>(false))';
        _pureStateDecls.add(
          [
            'class $controllerClass {',
            ...ctrlFields,
            if (hasDynamicFlags) ...[
              '',
              if (aliasedBoolCases.isNotEmpty) ...[
                '  ValueNotifier<bool> flag(String key) => switch (key) {',
                ...aliasedBoolCases,
                '    _ => $flagFallback,',
                '  };',
              ] else ...[
                '  ValueNotifier<bool> flag(String key) =>',
                '      $flagFallback;',
              ],
            ],
            '',
            '  void dispose() {',
            ...ctrlDispose,
            '  }',
            '}',
          ].join('\n'),
        );
        _pureStateDecls.add(
          [
            'class $scopeClass extends InheritedWidget {',
            '  const $scopeClass({required this.controller, required super.child});',
            '',
            '  final $controllerClass controller;',
            '',
            '  static $controllerClass of(BuildContext context) =>',
            '      context.dependOnInheritedWidgetOfExactType<$scopeClass>()!.controller;',
            '',
            '  @override',
            '  bool updateShouldNotify($scopeClass oldWidget) => controller != oldWidget.controller;',
            '}',
          ].join('\n'),
        );
      } else {
        // Root-only state: keep fields directly on `_<Screen>State` without an InheritedWidget!
        for (final s in groupSlots.values) {
          _screenStateFields.add('final _${s.fieldName} = ValueNotifier<int>(${s.initialInt});');
          _screenStateDisposes.add('_${s.fieldName}.dispose();');
        }
        for (final e in boolSlots.entries) {
          final s = e.value;
          _screenStateFields.add('final _${s.fieldName} = ValueNotifier<bool>(${s.initialBool});');
          if (emittedLocalHoverNotifier && e.key.$2 == 'hover') {
            _screenStateDisposes.add('$localHoverClass.cancel(_${s.fieldName});');
          }
          if (emittedLocalPressNotifier && e.key.$2 == 'active') {
            _screenStateDisposes.add('$localPressClass.cancel(_${s.fieldName});');
          }
          _screenStateDisposes.add('_${s.fieldName}.dispose();');
        }
        for (final e in boolSetSlots.entries) {
          final s = e.value;
          _screenStateFields.add('final _${s.fieldName} = ValueNotifier<Set<${s.keyType}>>(<${s.keyType}>{});');
          if (emittedSetHover && e.key.$2 == 'hover') {
            _screenStateDisposes.add('$setHoverClass.cancel(_${s.fieldName});');
          }
          if (emittedLocalHoverNotifier && e.key.$2 == 'hover' && s.initialBool) {
            _screenStateDisposes.add('$localHoverClass.cancel(_${s.fieldName});');
          }
          if (emittedSetPress && e.key.$2 == 'active') {
            _screenStateDisposes.add('$setPressClass.cancel(_${s.fieldName});');
          }
          if (emittedLocalPressNotifier && e.key.$2 == 'active' && s.initialBool) {
            _screenStateDisposes.add('$localPressClass.cancel(_${s.fieldName});');
          }
          if (emittedSetFocus &&
              (e.key.$2 == 'focus' || e.key.$2 == 'focus-visible' || e.key.$2 == 'focus-within')) {
            _screenStateDisposes.add('$setFocusClass.cancel(_${s.fieldName});');
          }
          _screenStateDisposes.add('_${s.fieldName}.dispose();');
        }
      }
    }

    final cancelRefsText = [..._pureStateDecls, ..._screenStateDisposes].join('\n');
    final emitSetHoverCancel = cancelRefsText.contains('$setHoverClass.cancel(');
    final emitSetPressCancel = cancelRefsText.contains('$setPressClass.cancel(');
    final emitSetFocusCancel = cancelRefsText.contains('$setFocusClass.cancel(');
    final emitLocalHoverCancel =
        (emittedLocalNotifier && emittedLocalHoverNotifier) || cancelRefsText.contains('$localHoverClass.cancel(');
    final emitLocalPressCancel =
        (emittedLocalNotifier && emittedLocalPressNotifier) || cancelRefsText.contains('$localPressClass.cancel(');

    if (emittedSetHover) {
      _pureStateDecls.add(
        [
          'class $setHoverClass<T> extends StatefulWidget {',
          if (emittedSetHoverCursor)
            '  const $setHoverClass({required this.notifier, required this.value, this.cursor = MouseCursor.defer, required this.child});'
          else
            '  const $setHoverClass({required this.notifier, required this.value, required this.child});',
          '',
          '  final ValueNotifier<Set<T>> notifier;',
          '  final T value;',
          if (emittedSetHoverCursor) '  final MouseCursor cursor;',
          '  final Widget child;',
          '',
          '  static final _active = Expando<Map<Object?, Set<Object>>>();',
          '  static final _pending = Expando<Set<void Function(PointerEvent)>>();',
          '  static final _disposed = Expando<bool>();',
          '',
          if (emitSetHoverCancel) ...[
            '  static void cancel(ValueNotifier<Object?> notifier) {',
            '    _disposed[notifier] = true;',
            '    final routes = _pending[notifier];',
            '    if (routes != null) {',
            '      for (final r in routes.toList()) {',
            '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(r);',
            '      }',
            '      routes.clear();',
            '    }',
            '    _active[notifier]?.clear();',
            '  }',
            '',
          ],
          '  @override',
          '  State<$setHoverClass<T>> createState() => ${setHoverClass}State<T>();',
          '}',
          '',
          'class ${setHoverClass}State<T> extends State<$setHoverClass<T>> {',
          '  final _devices = <int, (ValueNotifier<Set<T>>, T)>{};',
          '',
          '  void _removeKey(ValueNotifier<Set<T>> notifier, T key) {',
          '    if ($setHoverClass._disposed[notifier] == true) {',
          '      return;',
          '    }',
          '    final cur = notifier.value;',
          '    if (cur.contains(key)) {',
          '      notifier.value = {for (final k in cur) if (k != key) k};',
          '    }',
          '  }',
          '',
          '  @override',
          '  void dispose() {',
          '    final entries = _devices.entries.toList();',
          '    _devices.clear();',
          '    for (final entry in entries) {',
          '      final device = entry.key;',
          '      final (notifier, key) = entry.value;',
          '      final token = (this, device);',
          '      if ($setHoverClass._disposed[notifier] == true) {',
          '        $setHoverClass._active[notifier]?[key]?.remove(token);',
          '        continue;',
          '      }',
          '      final routes = $setHoverClass._pending[notifier] ??= <void Function(PointerEvent)>{};',
          '      late final void Function(PointerEvent) route;',
          '      route = (event) {',
          '        if (event.device != device) {',
          '          return;',
          '        }',
          '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(route);',
          '        routes.remove(route);',
          '        Future<void>.microtask(() {',
          '          if ($setHoverClass._disposed[notifier] == true) {',
          '            return;',
          '          }',
          '          $setHoverClass._active[notifier]?[key]?.remove(token);',
          '          if ($setHoverClass._active[notifier]?[key]?.isEmpty ?? true) {',
          '            _removeKey(notifier, key);',
          '          }',
          '        });',
          '      };',
          '      routes.add(route);',
          '      WidgetsBinding.instance.pointerRouter.addGlobalRoute(route);',
          '    }',
          '    super.dispose();',
          '  }',
          '',
          '  @override',
          '  Widget build(BuildContext context) {',
          '    return MouseRegion(',
          if (emittedSetHoverCursor) '      cursor: widget.cursor,',
          '      opaque: false,',
          '      onEnter: (event) {',
          '        if (!mounted) {',
          '          return;',
          '        }',
          '        final device = event.device;',
          '        final prev = _devices.remove(device);',
          '        if (prev != null) {',
          '          final (prevNotifier, prevKey) = prev;',
          '          $setHoverClass._active[prevNotifier]?[prevKey]?.remove((this, device));',
          '          if ($setHoverClass._active[prevNotifier]?[prevKey]?.isEmpty ?? true) {',
          '            _removeKey(prevNotifier, prevKey);',
          '          }',
          '        }',
          '        final notifier = widget.notifier;',
          '        final key = widget.value;',
          '        _devices[device] = (notifier, key);',
          '        final map = $setHoverClass._active[notifier] ??= <Object?, Set<Object>>{};',
          '        (map[key] ??= <Object>{}).add((this, device));',
          '        final cur = notifier.value;',
          '        if (!cur.contains(key)) {',
          '          notifier.value = {...cur, key};',
          '        }',
          '      },',
          '      onExit: (event) {',
          '        final device = event.device;',
          '        final prev = _devices.remove(device);',
          '        if (prev == null) {',
          '          return;',
          '        }',
          '        final (notifier, key) = prev;',
          '        $setHoverClass._active[notifier]?[key]?.remove((this, device));',
          '        if ($setHoverClass._active[notifier]?[key]?.isEmpty ?? true) {',
          '          _removeKey(notifier, key);',
          '        }',
          '      },',
          '      child: widget.child,',
          '    );',
          '  }',
          '}',
        ].join('\n'),
      );
    }

    if (emittedSetPress) {
      _pureStateDecls.add(
        [
          'class $setPressClass<T> extends StatefulWidget {',
          '  const $setPressClass({required this.notifier, required this.value, required this.child});',
          '',
          '  final ValueNotifier<Set<T>> notifier;',
          '  final T value;',
          '  final Widget child;',
          '',
          '  static final _active = Expando<Map<Object?, Set<Object>>>();',
          '  static final _pending = Expando<Set<void Function(PointerEvent)>>();',
          '  static final _disposed = Expando<bool>();',
          '',
          if (emitSetPressCancel) ...[
            '  static void cancel(ValueNotifier<Object?> notifier) {',
            '    _disposed[notifier] = true;',
            '    final routes = _pending[notifier];',
            '    if (routes != null) {',
            '      for (final r in routes.toList()) {',
            '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(r);',
            '      }',
            '      routes.clear();',
            '    }',
            '    _active[notifier]?.clear();',
            '  }',
            '',
          ],
          '  @override',
          '  State<$setPressClass<T>> createState() => ${setPressClass}State<T>();',
          '}',
          '',
          'class ${setPressClass}State<T> extends State<$setPressClass<T>> {',
          '  final _pointers = <int, (ValueNotifier<Set<T>>, T)>{};',
          '',
          '  void _removeKey(ValueNotifier<Set<T>> notifier, T key) {',
          '    if ($setPressClass._disposed[notifier] == true) {',
          '      return;',
          '    }',
          '    final cur = notifier.value;',
          '    if (cur.contains(key)) {',
          '      notifier.value = {for (final k in cur) if (k != key) k};',
          '    }',
          '  }',
          '',
          '  void _releasePointer(int pointer) {',
          '    final prev = _pointers.remove(pointer);',
          '    if (prev == null) {',
          '      return;',
          '    }',
          '    final (notifier, key) = prev;',
          '    $setPressClass._active[notifier]?[key]?.remove((this, pointer));',
          '    if ($setPressClass._active[notifier]?[key]?.isEmpty ?? true) {',
          '      _removeKey(notifier, key);',
          '    }',
          '  }',
          '',
          '  @override',
          '  void dispose() {',
          '    final entries = _pointers.entries.toList();',
          '    _pointers.clear();',
          '    for (final entry in entries) {',
          '      final pointer = entry.key;',
          '      final (notifier, key) = entry.value;',
          '      final token = (this, pointer);',
          '      if ($setPressClass._disposed[notifier] == true) {',
          '        $setPressClass._active[notifier]?[key]?.remove(token);',
          '        continue;',
          '      }',
          '      final routes = $setPressClass._pending[notifier] ??= <void Function(PointerEvent)>{};',
          '      late final void Function(PointerEvent) route;',
          '      route = (event) {',
          '        if (event.pointer != pointer || event.down) {',
          '          return;',
          '        }',
          '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(route);',
          '        routes.remove(route);',
          '        Future<void>.microtask(() {',
          '          if ($setPressClass._disposed[notifier] == true) {',
          '            return;',
          '          }',
          '          $setPressClass._active[notifier]?[key]?.remove(token);',
          '          if ($setPressClass._active[notifier]?[key]?.isEmpty ?? true) {',
          '            _removeKey(notifier, key);',
          '          }',
          '        });',
          '      };',
          '      routes.add(route);',
          '      WidgetsBinding.instance.pointerRouter.addGlobalRoute(route);',
          '    }',
          '    super.dispose();',
          '  }',
          '',
          '  @override',
          '  Widget build(BuildContext context) {',
          '    return Listener(',
          '      behavior: HitTestBehavior.translucent,',
          '      onPointerDown: (event) {',
          '        if (!mounted) {',
          '          return;',
          '        }',
          '        final pointer = event.pointer;',
          '        if (_pointers.containsKey(pointer)) {',
          '          _releasePointer(pointer);',
          '        }',
          '        final notifier = widget.notifier;',
          '        final key = widget.value;',
          '        _pointers[pointer] = (notifier, key);',
          '        final map = $setPressClass._active[notifier] ??= <Object?, Set<Object>>{};',
          '        (map[key] ??= <Object>{}).add((this, pointer));',
          '        final cur = notifier.value;',
          '        if (!cur.contains(key)) {',
          '          notifier.value = {...cur, key};',
          '        }',
          '      },',
          '      onPointerUp: (event) => _releasePointer(event.pointer),',
          '      onPointerCancel: (event) => _releasePointer(event.pointer),',
          '      child: widget.child,',
          '    );',
          '  }',
          '}',
        ].join('\n'),
      );
    }

    if (emittedSetFocus) {
      final focusParams = [
        'required this.value',
        if (emittedSetFocusAtom) 'this.focus',
        if (emittedSetFocusVisibleAtom) 'this.focusVisible',
        if (emittedSetFocusWithinAtom) 'this.focusWithin',
        'required this.child',
      ].join(', ');
      final withinOnlyExpr = [
        if (emittedSetFocusAtom) 'w.focus == null',
        if (emittedSetFocusVisibleAtom) 'w.focusVisible == null',
      ].join(' && ');
      final primaryExpr = [
        if (emittedSetFocusAtom) 'w.focus',
        if (emittedSetFocusVisibleAtom) 'w.focusVisible',
        if (emittedSetFocusWithinAtom) 'w.focusWithin',
      ].join(' ?? ');
      _pureStateDecls.add(
        [
          'class $setFocusClass<T> extends StatefulWidget {',
          '  const $setFocusClass({$focusParams});',
          '',
          '  final T value;',
          if (emittedSetFocusAtom) '  final ValueNotifier<Set<T>>? focus;',
          if (emittedSetFocusVisibleAtom) '  final ValueNotifier<Set<T>>? focusVisible;',
          if (emittedSetFocusWithinAtom) '  final ValueNotifier<Set<T>>? focusWithin;',
          '  final Widget child;',
          '',
          '  static final _active = Expando<Map<Object?, Set<Object>>>();',
          '  static final _mounted = Expando<Map<Object?, Set<bool Function(int)>>>();',
          '  static final _disposed = Expando<bool>();',
          '',
          if (emitSetFocusCancel) ...[
            '  static void cancel(ValueNotifier<Object?> notifier) {',
            '    _disposed[notifier] = true;',
            '    _active[notifier]?.clear();',
            '    _mounted[notifier]?.clear();',
            '  }',
            '',
          ],
          '  @override',
          '  State<$setFocusClass<T>> createState() => ${setFocusClass}State<T>();',
          '}',
          '',
          'class ${setFocusClass}State<T> extends State<$setFocusClass<T>> {',
          '  final FocusNode _node = FocusNode();',
          '  var _focused = false;',
          '  var _targetIdx = -2;',
          '  late T _focusedValue;',
          '  ValueNotifier<Set<T>>? _focusedPrimary;',
          if (emittedSetFocusAtom) '  ValueNotifier<Set<T>>? _focusNotifier;',
          if (emittedSetFocusVisibleAtom) '  ValueNotifier<Set<T>>? _focusVisibleNotifier;',
          if (emittedSetFocusWithinAtom) '  ValueNotifier<Set<T>>? _focusWithinNotifier;',
          '  ValueNotifier<Set<T>>? _mountedPrimary;',
          '  late T _mountedValue;',
          '  var _isRegistered = false;',
          '',
          '  ValueNotifier<Set<T>>? _primaryOf($setFocusClass<T> w) => $primaryExpr;',
          '',
          '  int _primaryDescendantIndex() {',
          '    if (_node.hasPrimaryFocus) {',
          '      return -1;',
          '    }',
          '    final primary = FocusManager.instance.primaryFocus;',
          '    if (primary == null) {',
          '      return -2;',
          '    }',
          '    var idx = 0;',
          '    for (final d in _node.descendants) {',
          '      if (d == primary) {',
          '        return idx;',
          '      }',
          '      if (d.canRequestFocus) {',
          '        idx++;',
          '      }',
          '    }',
          '    return -2;',
          '  }',
          '',
          '  void _syncPrimary() {',
          '    final idx = _primaryDescendantIndex();',
          '    if (idx != -2 || !_node.hasFocus) {',
          '      _targetIdx = idx;',
          '    }',
          '  }',
          '',
          '  bool _claimFocus(int targetIdx) {',
          '    if (!mounted) {',
          '      return false;',
          '    }',
          '    if (targetIdx == -1) {',
          '      if (!_node.canRequestFocus) {',
          '        return false;',
          '      }',
          '      if (!_node.hasPrimaryFocus) {',
          '        _node.requestFocus();',
          '      }',
          '      return true;',
          '    }',
          '    if (targetIdx < 0) {',
          '      return false;',
          '    }',
          '    var idx = 0;',
          '    for (final d in _node.descendants) {',
          '      if (d.canRequestFocus) {',
          '        if (idx == targetIdx) {',
          '          if (!d.hasPrimaryFocus) {',
          '            d.requestFocus();',
          '          }',
          '          return true;',
          '        }',
          '        idx++;',
          '      }',
          '    }',
          '    return false;',
          '  }',
          '',
          '  void _unregisterMount() {',
          '    if (!_isRegistered) {',
          '      return;',
          '    }',
          '    _isRegistered = false;',
          '    final primary = _mountedPrimary;',
          '    _mountedPrimary = null;',
          '    if (primary != null) {',
          '      $setFocusClass._mounted[primary]?[_mountedValue]?.remove(_claimFocus);',
          '    }',
          '  }',
          '',
          '  void _registerMount() {',
          '    _unregisterMount();',
          '    final primary = _primaryOf(widget);',
          '    if (primary == null || $setFocusClass._disposed[primary] == true) {',
          '      return;',
          '    }',
          '    _isRegistered = true;',
          '    _mountedPrimary = primary;',
          '    _mountedValue = widget.value;',
          '    final map = $setFocusClass._mounted[primary] ??= <Object?, Set<bool Function(int)>>{};',
          '    (map[widget.value] ??= <bool Function(int)>{}).add(_claimFocus);',
          '  }',
          '',
          '  @override',
          '  void initState() {',
          '    super.initState();',
          '    _node.addListener(_syncPrimary);',
          '    _registerMount();',
          '  }',
          '',
          '  @override',
          '  void didUpdateWidget(covariant $setFocusClass<T> oldWidget) {',
          '    super.didUpdateWidget(oldWidget);',
          '    final oldPrimary = _primaryOf(oldWidget);',
          '    final newPrimary = _primaryOf(widget);',
          '    if (oldPrimary != newPrimary || oldWidget.value != widget.value) {',
          '      _registerMount();',
          '      if (_focused && (_focusedPrimary != newPrimary || _focusedValue != widget.value)) {',
          '        final live = _primaryDescendantIndex();',
          '        _transferOrClear(targetIdx: live != -2 ? live : _targetIdx, unfocusSelf: true);',
          '      }',
          '    }',
          '  }',
          '',
          '  @override',
          '  void deactivate() {',
          '    final live = _primaryDescendantIndex();',
          '    if (live != -2) {',
          '      _targetIdx = live;',
          '    }',
          '    _node.removeListener(_syncPrimary);',
          '    super.deactivate();',
          '  }',
          '',
          '  @override',
          '  void activate() {',
          '    super.activate();',
          '    _node.addListener(_syncPrimary);',
          '  }',
          '',
          '  void _addKey(ValueNotifier<Set<T>>? notifier, T key) {',
          '    if (notifier == null || $setFocusClass._disposed[notifier] == true) {',
          '      return;',
          '    }',
          '    final map = $setFocusClass._active[notifier] ??= <Object?, Set<Object>>{};',
          '    (map[key] ??= <Object>{}).add(this);',
          '    final cur = notifier.value;',
          '    if (!cur.contains(key)) {',
          '      notifier.value = {...cur, key};',
          '    }',
          '  }',
          '',
          '  void _removeKey(ValueNotifier<Set<T>>? notifier, T key) {',
          '    if (notifier == null || $setFocusClass._disposed[notifier] == true) {',
          '      return;',
          '    }',
          '    if ($setFocusClass._active[notifier]?[key]?.isEmpty ?? true) {',
          '      final cur = notifier.value;',
          '      if (cur.contains(key)) {',
          '        notifier.value = {for (final k in cur) if (k != key) k};',
          '      }',
          '    }',
          '  }',
          '',
          '  void _transferOrClear({required int targetIdx, required bool unfocusSelf}) {',
          '    if (!_focused) {',
          '      return;',
          '    }',
          '    _focused = false;',
          '    _targetIdx = -2;',
          '    final primary = _focusedPrimary;',
          '    _focusedPrimary = null;',
          '    final key = _focusedValue;',
          if (emittedSetFocusAtom) '    final f = _focusNotifier;',
          if (emittedSetFocusAtom) '    _focusNotifier = null;',
          if (emittedSetFocusAtom) '    if (f != null) { $setFocusClass._active[f]?[key]?.remove(this); }',
          if (emittedSetFocusVisibleAtom) '    final fv = _focusVisibleNotifier;',
          if (emittedSetFocusVisibleAtom) '    _focusVisibleNotifier = null;',
          if (emittedSetFocusVisibleAtom) '    if (fv != null) { $setFocusClass._active[fv]?[key]?.remove(this); }',
          if (emittedSetFocusWithinAtom) '    final fw = _focusWithinNotifier;',
          if (emittedSetFocusWithinAtom) '    _focusWithinNotifier = null;',
          if (emittedSetFocusWithinAtom) '    if (fw != null) { $setFocusClass._active[fw]?[key]?.remove(this); }',
          '    Future<void>.microtask(() {',
          '      if (primary != null && $setFocusClass._disposed[primary] == true) {',
          '        return;',
          '      }',
          '      final targets = primary == null ? null : $setFocusClass._mounted[primary]?[key];',
          '      var claimed = false;',
          '      if (targetIdx >= -1 && targets != null) {',
          '        for (final claim in targets.toList()) {',
          '          if (claim(targetIdx)) {',
          '            claimed = true;',
          '            break;',
          '          }',
          '        }',
          '      }',
          '      if (claimed) {',
          if (emittedSetFocusVisibleAtom) ...[
            '        if (fv != null && FocusManager.instance.highlightMode != FocusHighlightMode.traditional) {',
            '          _removeKey(fv, key);',
            '        }',
          ],
          '        return;',
          '      }',
          '      if (unfocusSelf && mounted && _node.hasFocus) {',
          '        FocusManager.instance.primaryFocus?.unfocus();',
          '      }',
          if (emittedSetFocusAtom) '      _removeKey(f, key);',
          if (emittedSetFocusVisibleAtom) '      _removeKey(fv, key);',
          if (emittedSetFocusWithinAtom) '      _removeKey(fw, key);',
          '    });',
          '  }',
          '',
          '  void _clearFocused() {',
          '    if (!_focused) {',
          '      return;',
          '    }',
          '    _focused = false;',
          '    _targetIdx = -2;',
          '    _focusedPrimary = null;',
          '    final key = _focusedValue;',
          if (emittedSetFocusAtom) '    final f = _focusNotifier;',
          if (emittedSetFocusAtom) '    _focusNotifier = null;',
          if (emittedSetFocusAtom) '    if (f != null) { $setFocusClass._active[f]?[key]?.remove(this); }',
          if (emittedSetFocusVisibleAtom) '    final fv = _focusVisibleNotifier;',
          if (emittedSetFocusVisibleAtom) '    _focusVisibleNotifier = null;',
          if (emittedSetFocusVisibleAtom) '    if (fv != null) { $setFocusClass._active[fv]?[key]?.remove(this); }',
          if (emittedSetFocusWithinAtom) '    final fw = _focusWithinNotifier;',
          if (emittedSetFocusWithinAtom) '    _focusWithinNotifier = null;',
          if (emittedSetFocusWithinAtom) '    if (fw != null) { $setFocusClass._active[fw]?[key]?.remove(this); }',
          if (emittedSetFocusAtom) '    _removeKey(f, key);',
          if (emittedSetFocusVisibleAtom) '    _removeKey(fv, key);',
          if (emittedSetFocusWithinAtom) '    _removeKey(fw, key);',
          '  }',
          '',
          '  @override',
          '  void dispose() {',
          '    _unregisterMount();',
          '    if (_focused) {',
          '      final live = _primaryDescendantIndex();',
          '      _transferOrClear(targetIdx: live != -2 ? live : _targetIdx, unfocusSelf: false);',
          '    }',
          '    _node.removeListener(_syncPrimary);',
          '    _node.dispose();',
          '    super.dispose();',
          '  }',
          '',
          '  @override',
          '  Widget build(BuildContext context) {',
          if (emittedSetFocusWithinOnly && withinOnlyExpr.isNotEmpty) '    final w = widget;',
          if (emittedSetFocusWithinOnly && withinOnlyExpr.isNotEmpty) '    final withinOnly = $withinOnlyExpr;',
          '    return Focus(',
          '      focusNode: _node,',
          if (emittedSetFocusWithinOnly)
            withinOnlyExpr.isEmpty ? '      canRequestFocus: false,' : '      canRequestFocus: !withinOnly,',
          if (emittedSetFocusWithinOnly)
            withinOnlyExpr.isEmpty ? '      skipTraversal: true,' : '      skipTraversal: withinOnly,',
          '      onFocusChange: (isFocused) {',
          '        if (isFocused) {',
          '          _clearFocused();',
          '          _focused = true;',
          '          _targetIdx = _primaryDescendantIndex();',
          '          _focusedPrimary = _primaryOf(widget);',
          '          _focusedValue = widget.value;',
          if (emittedSetFocusAtom) '          _focusNotifier = widget.focus;',
          if (emittedSetFocusAtom) '          _addKey(widget.focus, widget.value);',
          if (emittedSetFocusVisibleAtom) ...[
            '          if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {',
            '            _focusVisibleNotifier = widget.focusVisible;',
            '            _addKey(widget.focusVisible, widget.value);',
            '          }',
          ],
          if (emittedSetFocusWithinAtom) '          _focusWithinNotifier = widget.focusWithin;',
          if (emittedSetFocusWithinAtom) '          _addKey(widget.focusWithin, widget.value);',
          '        } else {',
          '          _clearFocused();',
          '        }',
          '      },',
          '      child: widget.child,',
          '    );',
          '  }',
          '}',
        ].join('\n'),
      );
    }

    if (emittedLocalHover) {
      final hoverParams = [
        if (emittedLocalHoverNotifier) 'this.notifier',
        'required this.onChanged',
        if (emittedLocalHoverCursor) 'this.cursor = MouseCursor.defer',
        'required this.child',
      ].join(', ');
      final String hoverDecl;
      if (emittedLocalHoverNotifier) {
        hoverDecl = [
          'class $localHoverClass extends StatefulWidget {',
          '  const $localHoverClass({$hoverParams});',
          '',
          '  final ValueNotifier<Object?>? notifier;',
          '  final void Function(bool) onChanged;',
          if (emittedLocalHoverCursor) '  final MouseCursor cursor;',
          '  final Widget child;',
          '',
          '  static final _active = Expando<Set<Object>>();',
          '  static final _pending = Expando<Set<void Function(PointerEvent)>>();',
          '  static final _disposed = Expando<bool>();',
          '',
          if (emitLocalHoverCancel) ...[
            '  static void cancel(ValueNotifier<Object?> notifier) {',
            '    _disposed[notifier] = true;',
            '    final routes = _pending[notifier];',
            '    if (routes != null) {',
            '      for (final r in routes.toList()) {',
            '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(r);',
            '      }',
            '      routes.clear();',
            '    }',
            '    _active[notifier]?.clear();',
            '  }',
            '',
          ],
          '  @override',
          '  State<$localHoverClass> createState() => ${localHoverClass}State();',
          '}',
          '',
          'class ${localHoverClass}State extends State<$localHoverClass> {',
          '  final _devices = <int, (ValueNotifier<Object?>?, void Function(bool))>{};',
          '  var _stateDisposed = false;',
          '',
          '  void _releaseDevice(int device) {',
          '    final prev = _devices.remove(device);',
          '    if (prev == null) {',
          '      return;',
          '    }',
          '    final (notifier, onChanged) = prev;',
          '    if (notifier != null) {',
          '      if ($localHoverClass._disposed[notifier] == true) {',
          '        return;',
          '      }',
          '      final active = $localHoverClass._active[notifier];',
          '      active?.remove((this, device));',
          '      if (active == null || active.isEmpty) {',
          '        onChanged(false);',
          '      }',
          '      return;',
          '    }',
          '    if (_stateDisposed || !mounted) {',
          '      return;',
          '    }',
          '    if (_devices.isEmpty) {',
          '      onChanged(false);',
          '    }',
          '  }',
          '',
          '  @override',
          '  void dispose() {',
          '    _stateDisposed = true;',
          '    final entries = _devices.entries.toList();',
          '    _devices.clear();',
          '    for (final entry in entries) {',
          '      final device = entry.key;',
          '      final (notifier, onChanged) = entry.value;',
          '      if (notifier == null) {',
          '        continue;',
          '      }',
          '      final token = (this, device);',
          '      if ($localHoverClass._disposed[notifier] == true) {',
          '        $localHoverClass._active[notifier]?.remove(token);',
          '        continue;',
          '      }',
          '      final routes = $localHoverClass._pending[notifier] ??= <void Function(PointerEvent)>{};',
          '      late final void Function(PointerEvent) route;',
          '      route = (event) {',
          '        if (event.device != device) {',
          '          return;',
          '        }',
          '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(route);',
          '        routes.remove(route);',
          '        Future<void>.microtask(() {',
          '          if ($localHoverClass._disposed[notifier] == true) {',
          '            return;',
          '          }',
          '          final active = $localHoverClass._active[notifier];',
          '          active?.remove(token);',
          '          if (active == null || active.isEmpty) {',
          '            onChanged(false);',
          '          }',
          '        });',
          '      };',
          '      routes.add(route);',
          '      WidgetsBinding.instance.pointerRouter.addGlobalRoute(route);',
          '    }',
          '    super.dispose();',
          '  }',
          '',
          '  @override',
          '  Widget build(BuildContext context) {',
          '    return MouseRegion(',
          if (emittedLocalHoverCursor) '      cursor: widget.cursor,',
          '      opaque: false,',
          '      onEnter: (event) {',
          '        if (_stateDisposed || !mounted) {',
          '          return;',
          '        }',
          '        final device = event.device;',
          '        if (_devices.containsKey(device)) {',
          '          _releaseDevice(device);',
          '        }',
          '        final notifier = widget.notifier;',
          '        if (notifier != null) {',
          '          if ($localHoverClass._disposed[notifier] == true) {',
          '            return;',
          '          }',
          '          final active = $localHoverClass._active[notifier] ??= <Object>{};',
          '          final wasEmpty = active.isEmpty;',
          '          active.add((this, device));',
          '          _devices[device] = (notifier, widget.onChanged);',
          '          if (wasEmpty) {',
          '            widget.onChanged(true);',
          '          }',
          '          return;',
          '        }',
          '        final wasEmpty = _devices.isEmpty;',
          '        _devices[device] = (null, widget.onChanged);',
          '        if (wasEmpty) {',
          '          widget.onChanged(true);',
          '        }',
          '      },',
          '      onExit: (event) => _releaseDevice(event.device),',
          '      child: widget.child,',
          '    );',
          '  }',
          '}',
        ].join('\n');
      } else {
        hoverDecl = [
          'class $localHoverClass extends StatefulWidget {',
          '  const $localHoverClass({$hoverParams});',
          '',
          '  final void Function(bool) onChanged;',
          if (emittedLocalHoverCursor) '  final MouseCursor cursor;',
          '  final Widget child;',
          '',
          '  @override',
          '  State<$localHoverClass> createState() => ${localHoverClass}State();',
          '}',
          '',
          'class ${localHoverClass}State extends State<$localHoverClass> {',
          '  final _devices = <int>{};',
          '  var _disposed = false;',
          '',
          '  @override',
          '  void dispose() {',
          '    _disposed = true;',
          '    _devices.clear();',
          '    super.dispose();',
          '  }',
          '',
          '  @override',
          '  Widget build(BuildContext context) {',
          '    return MouseRegion(',
          if (emittedLocalHoverCursor) '      cursor: widget.cursor,',
          '      opaque: false,',
          '      onEnter: (event) {',
          '        if (_disposed || !mounted) {',
          '          return;',
          '        }',
          '        final wasEmpty = _devices.isEmpty;',
          '        _devices.add(event.device);',
          '        if (wasEmpty) {',
          '          widget.onChanged(true);',
          '        }',
          '      },',
          '      onExit: (event) {',
          '        if (!_devices.remove(event.device) || _disposed || !mounted) {',
          '          return;',
          '        }',
          '        if (_devices.isEmpty) {',
          '          widget.onChanged(false);',
          '        }',
          '      },',
          '      child: widget.child,',
          '    );',
          '  }',
          '}',
        ].join('\n');
      }
      if (localHoverClass == '_LocalHoverRegion') {
        _usesLocalHoverHelper = true;
        _localHoverHasNotifier = emittedLocalHoverNotifier;
        _localHoverHasCursor = emittedLocalHoverCursor;
        _localHoverHelperSource = hoverDecl;
      } else {
        _pureStateDecls.add(hoverDecl);
      }
    }

    if (emittedLocalPress) {
      if (emittedLocalPressNotifier) {
        _pureStateDecls.add(
          [
            'class $localPressClass extends StatefulWidget {',
            '  const $localPressClass({this.notifier, required this.onChanged, required this.child});',
            '',
            '  final ValueNotifier<Object?>? notifier;',
            '  final void Function(bool) onChanged;',
            '  final Widget child;',
            '',
            '  static final _active = Expando<Set<Object>>();',
            '  static final _pending = Expando<Set<void Function(PointerEvent)>>();',
            '  static final _disposed = Expando<bool>();',
            '',
            if (emitLocalPressCancel) ...[
              '  static void cancel(ValueNotifier<Object?> notifier) {',
              '    _disposed[notifier] = true;',
              '    final routes = _pending[notifier];',
              '    if (routes != null) {',
              '      for (final r in routes.toList()) {',
              '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(r);',
              '      }',
              '      routes.clear();',
              '    }',
              '    _active[notifier]?.clear();',
              '  }',
              '',
            ],
            '  @override',
            '  State<$localPressClass> createState() => ${localPressClass}State();',
            '}',
            '',
            'class ${localPressClass}State extends State<$localPressClass> {',
            '  final _pointers = <int, (ValueNotifier<Object?>?, void Function(bool))>{};',
            '  var _stateDisposed = false;',
            '',
            '  void _release(int pointer) {',
            '    final prev = _pointers.remove(pointer);',
            '    if (prev == null) {',
            '      return;',
            '    }',
            '    final (notifier, onChanged) = prev;',
            '    if (notifier != null) {',
            '      if ($localPressClass._disposed[notifier] == true) {',
            '        return;',
            '      }',
            '      final active = $localPressClass._active[notifier];',
            '      active?.remove((this, pointer));',
            '      if (active == null || active.isEmpty) {',
            '        onChanged(false);',
            '      }',
            '      return;',
            '    }',
            '    if (_stateDisposed || !mounted) {',
            '      return;',
            '    }',
            '    if (_pointers.isEmpty) {',
            '      onChanged(false);',
            '    }',
            '  }',
            '',
            '  @override',
            '  void dispose() {',
            '    _stateDisposed = true;',
            '    final entries = _pointers.entries.toList();',
            '    _pointers.clear();',
            '    for (final entry in entries) {',
            '      final pointer = entry.key;',
            '      final (notifier, onChanged) = entry.value;',
            '      if (notifier == null) {',
            '        continue;',
            '      }',
            '      final token = (this, pointer);',
            '      if ($localPressClass._disposed[notifier] == true) {',
            '        $localPressClass._active[notifier]?.remove(token);',
            '        continue;',
            '      }',
            '      final routes = $localPressClass._pending[notifier] ??= <void Function(PointerEvent)>{};',
            '      late final void Function(PointerEvent) route;',
            '      route = (event) {',
            '        if (event.pointer != pointer || event.down) {',
            '          return;',
            '        }',
            '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(route);',
            '        routes.remove(route);',
            '        Future<void>.microtask(() {',
            '          if ($localPressClass._disposed[notifier] == true) {',
            '            return;',
            '          }',
            '          final active = $localPressClass._active[notifier];',
            '          active?.remove(token);',
            '          if (active == null || active.isEmpty) {',
            '            onChanged(false);',
            '          }',
            '        });',
            '      };',
            '      routes.add(route);',
            '      WidgetsBinding.instance.pointerRouter.addGlobalRoute(route);',
            '    }',
            '    super.dispose();',
            '  }',
            '',
            '  @override',
            '  Widget build(BuildContext context) {',
            '    return Listener(',
            '      behavior: HitTestBehavior.translucent,',
            '      onPointerDown: (event) {',
            '        if (_stateDisposed || !mounted) {',
            '          return;',
            '        }',
            '        final pointer = event.pointer;',
            '        if (_pointers.containsKey(pointer)) {',
            '          _release(pointer);',
            '        }',
            '        final notifier = widget.notifier;',
            '        if (notifier != null) {',
            '          if ($localPressClass._disposed[notifier] == true) {',
            '            return;',
            '          }',
            '          final active = $localPressClass._active[notifier] ??= <Object>{};',
            '          final wasEmpty = active.isEmpty;',
            '          active.add((this, pointer));',
            '          _pointers[pointer] = (notifier, widget.onChanged);',
            '          if (wasEmpty) {',
            '            widget.onChanged(true);',
            '          }',
            '          return;',
            '        }',
            '        final wasEmpty = _pointers.isEmpty;',
            '        _pointers[pointer] = (null, widget.onChanged);',
            '        if (wasEmpty) {',
            '          widget.onChanged(true);',
            '        }',
            '      },',
            '      onPointerUp: (event) => _release(event.pointer),',
            '      onPointerCancel: (event) => _release(event.pointer),',
            '      child: widget.child,',
            '    );',
            '  }',
            '}',
          ].join('\n'),
        );
      } else {
        _pureStateDecls.add(
          [
            'class $localPressClass extends StatefulWidget {',
            '  const $localPressClass({required this.onChanged, required this.child});',
            '',
            '  final void Function(bool) onChanged;',
            '  final Widget child;',
            '',
            '  @override',
            '  State<$localPressClass> createState() => ${localPressClass}State();',
            '}',
            '',
            'class ${localPressClass}State extends State<$localPressClass> {',
            '  final _pointers = <int>{};',
            '  var _disposed = false;',
            '',
            '  void _release(int pointer) {',
            '    if (!_pointers.remove(pointer) || _disposed || !mounted) {',
            '      return;',
            '    }',
            '    if (_pointers.isEmpty) {',
            '      widget.onChanged(false);',
            '    }',
            '  }',
            '',
            '  @override',
            '  void dispose() {',
            '    _disposed = true;',
            '    _pointers.clear();',
            '    super.dispose();',
            '  }',
            '',
            '  @override',
            '  Widget build(BuildContext context) {',
            '    return Listener(',
            '      behavior: HitTestBehavior.translucent,',
            '      onPointerDown: (event) {',
            '        if (_disposed || !mounted) {',
            '          return;',
            '        }',
            '        final wasEmpty = _pointers.isEmpty;',
            '        _pointers.add(event.pointer);',
            '        if (wasEmpty) {',
            '          widget.onChanged(true);',
            '        }',
            '      },',
            '      onPointerUp: (event) => _release(event.pointer),',
            '      onPointerCancel: (event) => _release(event.pointer),',
            '      child: widget.child,',
            '    );',
            '  }',
            '}',
          ].join('\n'),
        );
      }
    }

    if (emittedLocalNotifier) {
      _pureStateDecls.add(
        [
          'class $localNotifierClass<T> extends StatefulWidget {',
          '  const $localNotifierClass({required this.initial, required this.builder});',
          '',
          '  final T initial;',
          '  final Widget Function(ValueNotifier<T>) builder;',
          '',
          '  @override',
          '  State<$localNotifierClass<T>> createState() => ${localNotifierClass}State<T>();',
          '}',
          '',
          'class ${localNotifierClass}State<T> extends State<$localNotifierClass<T>> {',
          '  late final _notifier = ValueNotifier<T>(widget.initial);',
          '',
          '  @override',
          '  void dispose() {',
          if (emittedLocalHoverNotifier) '    $localHoverClass.cancel(_notifier);',
          if (emittedLocalPressNotifier) '    $localPressClass.cancel(_notifier);',
          '    _notifier.dispose();',
          '    super.dispose();',
          '  }',
          '',
          '  @override',
          '  Widget build(BuildContext context) => widget.builder(_notifier);',
          '}',
        ].join('\n'),
      );
    }

    // 10. Clear all legacy CssStates tables so zero CssStates/Timing/CssAnimation
    //     code can ever be emitted for this screen.
    _motion.clear();
    _timingNames.clear();
    _anims.clear();
    _stateGroups.clear();
    _usesStates = false;
  }

  /// Whether boolean condition [narrow] logically implies [broad] (e.g.
  /// `idx == 3` implies `idx != 0`, and `(a && idx == 3)` implies `(a && idx != 0)`).
  static bool _condSubsumedBy(String narrow, String broad) {
    if (narrow == broad) return true;
    List<String> splitConj(String expr) {
      var s = expr.trim();
      if (s.startsWith('(') && s.endsWith(')')) {
        var depth = 0;
        var wrapsAll = true;
        for (var i = 0; i < s.length - 1; i++) {
          if (s[i] == '(') depth++;
          if (s[i] == ')') {
            depth--;
            if (depth == 0) {
              wrapsAll = false;
              break;
            }
          }
        }
        if (wrapsAll) s = s.substring(1, s.length - 1).trim();
      }
      final parts = <String>[];
      var depth = 0, start = 0;
      for (var i = 0; i < s.length; i++) {
        if (s[i] == '(') {
          depth++;
        } else if (s[i] == ')') {
          depth--;
        } else if (depth == 0 && s.startsWith(' && ', i)) {
          parts.add(s.substring(start, i).trim());
          i += 3;
          start = i + 1;
        }
      }
      parts.add(s.substring(start).trim());
      return parts;
    }

    final nParts = splitConj(narrow);
    final bParts = splitConj(broad);
    final eqRe = RegExp(r'^(.+) == (-?\d+)$');
    final neRe = RegExp(r'^(.+) != (-?\d+)$');
    bool atomImplies(String a, String b) {
      if (a == b) return true;
      if (eqRe.firstMatch(a) case final em?) {
        if (neRe.firstMatch(b) case final nm?) {
          if (em[1] == nm[1] && em[2] != nm[2]) return true;
        }
      }
      return false;
    }

    // Every conjunct in `broad` must be implied by some conjunct in `narrow`.
    return bParts.every((bp) => nParts.any((np) => atomImplies(np, bp)));
  }

  /// Merges two boolean OR-conditions, deduplicating identical disjuncts and
  /// dropping any disjunct subsumed by a broader one (e.g. `x == 1 || x == 2 || x != 0`
  /// simplifies to `x != 0`).
  static String _mergeOrCond(String a, String b) {
    List<String> splitDisj(String expr) {
      final parts = <String>[];
      var depth = 0, start = 0;
      for (var i = 0; i < expr.length; i++) {
        if (expr[i] == '(') {
          depth++;
        } else if (expr[i] == ')') {
          depth--;
        } else if (depth == 0 && expr.startsWith(' || ', i)) {
          parts.add(expr.substring(start, i).trim());
          i += 3;
          start = i + 1;
        }
      }
      parts.add(expr.substring(start).trim());
      return parts;
    }

    final disj = <String>[];
    for (final p in [...splitDisj(a), ...splitDisj(b)]) {
      if (!disj.contains(p)) disj.add(p);
    }
    final kept = <String>[];
    for (var i = 0; i < disj.length; i++) {
      var subsumed = false;
      for (var j = 0; j < disj.length; j++) {
        if (i != j && _condSubsumedBy(disj[i], disj[j])) {
          subsumed = true;
          break;
        }
      }
      if (!subsumed) kept.add(disj[i]);
    }
    return kept.isEmpty ? disj.first : kept.join(' || ');
  }

  /// Strips `context.isDark` from every top-level `||` term of [cond], returning
  /// the residual condition when every term is a conjunction containing
  /// `context.isDark` and at least one other conjunct, or null otherwise.
  static String? _stripDarkConjunct(String cond) {
    List<String> splitTopLevel(String s, String op) {
      final out = <String>[];
      var depth = 0, start = 0;
      for (var i = 0; i < s.length; i++) {
        final ch = s[i];
        if (ch == '(' || ch == '[' || ch == '{') {
          depth++;
        } else if (ch == ')' || ch == ']' || ch == '}') {
          depth--;
        } else if (depth == 0 && s.startsWith(op, i)) {
          out.add(s.substring(start, i).trim());
          i += op.length - 1;
          start = i + 1;
        }
      }
      out.add(s.substring(start).trim());
      return out;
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

    final orTerms = splitTopLevel(cond.trim(), ' || ');
    final strippedTerms = <String>[];
    for (final rawTerm in orTerms) {
      final term = stripOuterParens(rawTerm);
      final andParts = splitTopLevel(term, ' && ');
      final rest = <String>[];
      var sawDark = false;
      for (final p in andParts) {
        if (p == 'context.isDark') {
          sawDark = true;
        } else {
          rest.add(p);
        }
      }
      if (!sawDark || rest.isEmpty) return null;
      strippedTerms.add(rest.length == 1 ? rest.single : '(${rest.join(' && ')})');
    }
    return strippedTerms.join(' || ');
  }

  /// Upgrades a Flutter layout/paint widget carrying a CSS transition timing
  /// into its corresponding standard Flutter implicit animation widget.
  Call _upgradeToImplicitAnimated(Call c, _SimpleTiming timing) {
    final dur = timing.durationExpr();
    final crv = timing.curveExpr();
    switch (c.name) {
      case 'ColoredBox':
        return Call(
          'AnimatedContainer',
          named: {
            'duration': dur,
            'curve': crv,
            ...c.named,
          },
          ctorConst: false,
        );
      case 'DecoratedBox':
        return _animatedDecoratedBoxForRuntime(
              c,
              decoration: c.named['decoration']!,
              child: c.named['child'],
              duration: dur,
              curve: crv,
            ) ??
            c;
      case 'Container':
        if (c.named.keys.any((k) => k != 'child' && !_LocalStatefulWidgets._animatedContainerArgs.contains(k))) {
          return c;
        }
        return Call(
          'AnimatedContainer',
          named: {
            'duration': dur,
            'curve': crv,
            ...c.named,
          },
          ctorConst: false,
        );
      case 'Padding':
        return Call(
          'AnimatedPadding',
          named: {
            'duration': dur,
            'curve': crv,
            ...c.named,
          },
          ctorConst: false,
        );
      case 'Opacity':
        return Call(
          'AnimatedOpacity',
          named: {
            'duration': dur,
            'curve': crv,
            ...c.named,
          },
          ctorConst: false,
        );
      case 'Transform.scale':
        if (c.named['scale'] == null || c.named.containsKey('scaleX') || c.named.containsKey('scaleY')) return c;
        return Call(
          'AnimatedScale',
          named: {
            'duration': dur,
            'curve': crv,
            'scale': c.named['scale']!,
            if (c.named['alignment'] != null) 'alignment': c.named['alignment']!,
            if (c.named['child'] != null) 'child': c.named['child']!,
          },
          ctorConst: false,
        );
      case 'Transform.translate':
        if (!options.useCssBoxRuntime || c.named['offset'] == null || _StyleSheet._containsNull(c.named['offset']!)) {
          return c;
        }
        return Call(
          'AnimatedTranslate',
          named: {
            'duration': dur,
            'curve': crv,
            ...c.named,
          },
          ctorConst: false,
        );
      case 'Transform.rotate':
        if (!options.useCssBoxRuntime || c.named['angle'] == null || _StyleSheet._containsNull(c.named['angle']!)) {
          return c;
        }
        return Call(
          'AnimatedRotate',
          named: {
            'duration': dur,
            'curve': crv,
            ...c.named,
          },
          ctorConst: false,
        );
      case 'Align':
        if (c.named['widthFactor'] != null || c.named['heightFactor'] != null) return c;
        return Call(
          'AnimatedAlign',
          named: {
            'duration': dur,
            'curve': crv,
            ...c.named,
          },
          ctorConst: false,
        );
      case 'DefaultTextStyle':
        return Call(
          'AnimatedDefaultTextStyle',
          named: {
            'duration': dur,
            'curve': crv,
            ...c.named,
          },
          ctorConst: false,
        );
      default:
        return c;
    }
  }

  /// Pass 0c: Lowers self-contained ungrouped `StateToggle`s whose owner is only
  /// referenced inside a single `_Def` (for instance a pure-CSS switch inside a
  /// hidden tab panel whose sr-only `<input>` was omitted) directly into a local
  /// `bool` field + `setState` on that `_Def`.
  void _lowerDefSelfContainedToggles(
    Map<String, Map<String, _SimpleTiming>> motionByEl,
    Map<String, String> aliasToCode,
  ) {
    final groupOwners = <String>{};
    for (final slots in _stateGroups.values) {
      for (final slot in slots) {
        for (final part in slot.split('|')) {
          if (ownerOf(part) case (final name, _)) groupOwners.add(name);
        }
      }
    }
    final animOwners = <String>{
      for (final spec in _animSpecs.values) ...[
        spec.ownerName,
        for (final k in [...spec.pauseKeys, ...spec.resumeKeys])
          for (final p in _sk(k).split(' '))
            if (ownerOf(p) case (final name, _)) name,
      ],
    };

    // Count where every named owner appears across `_tree` and `_defs`.
    final ownerDefs = <String, Set<_Def?>>{};
    final ownerHasStateOwner = <String>{};
    final ownerInLoop = <String>{};
    final ownerToggleInfo = <String, ({String atom, bool isNeg})>{};

    void scan(X root, _Def? def) {
      final seen = Set<X>.identity();
      void walk(X x, {required bool inLoop}) {
        if (def != null && def.subst.containsKey(x)) return;
        if (!seen.add(x)) return;
        void mark(String o) {
          if (o == 'scheme' || o == 'media' || o.isEmpty || o.startsWith('~')) return;
          ownerDefs.putIfAbsent(o, () => <_Def?>{}).add(def);
          if (inLoop) ownerInLoop.add(o);
        }

        void markKey(String key) {
          for (final part in key.split(' ')) {
            if (ownerOf(part) case (final name, final at) when at == 0) mark(name);
          }
        }

        switch (x) {
          case Ref r:
            walk(r.call ?? r.body, inLoop: inLoop);
          case ForX f:
            if (f.data != null) walk(f.data!, inLoop: inLoop);
            walk(f.body, inLoop: true);
          case Sel s:
            walk(s.flag, inLoop: inLoop);
            walk(s.on, inLoop: inLoop);
            walk(s.off, inLoop: inLoop);
          case Call c when c.name == 'StateOwner':
            if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
              final o = idLit.code.substring(1, idLit.code.length - 1);
              mark(o);
              ownerHasStateOwner.add(o);
            }
            for (final v in c.named.values) {
              walk(v, inLoop: inLoop);
            }
          case Call c when c.name == 'StateToggle':
            if (c.named['group'] == null &&
                c.named['toggle'] is Lit &&
                (c.named['toggle']! as Lit).code.startsWith("'")) {
              final raw = (c.named['toggle']! as Lit).code;
              final body = raw.substring(1, raw.length - 1);
              if (!body.startsWith(':') && !body.contains(' ')) {
                if (ownerOf(body) case (final name, final at) when at == 0 && !name.startsWith('~')) {
                  final atom = body.substring(name.length + 1);
                  if (cssStateAtoms(atom).length == 1 && !atom.contains('target')) {
                    mark(name);
                    final isNeg = atom.startsWith('not(:') && atom.endsWith(')');
                    ownerToggleInfo[name] = (atom: atom, isNeg: isNeg);
                  }
                }
              }
            } else if (c.named['toggle'] is Lit) {
              final raw = (c.named['toggle']! as Lit).code;
              if (raw.length >= 2 && raw.startsWith("'")) markKey(raw.substring(1, raw.length - 1));
            }
            for (final v in c.named.values) {
              walk(v, inLoop: inLoop);
            }
          case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
              c.pos.length >= 2 &&
              c.pos.last is MapX:
            for (final k in (c.pos.last as MapX).keys) {
              markKey(k);
            }
            for (final p in c.pos) {
              walk(p, inLoop: inLoop);
            }
            for (final v in c.named.values) {
              walk(v, inLoop: inLoop);
            }
          case Call c:
            for (final p in c.pos) {
              walk(p, inLoop: inLoop);
            }
            for (final v in c.named.values) {
              walk(v, inLoop: inLoop);
            }
          case MapX m:
            for (final k in m.keys) {
              markKey(k);
            }
            for (final i in m.items) {
              walk(i, inLoop: inLoop);
            }
          case ListX l:
            for (final i in l.items) {
              walk(i, inLoop: inLoop);
            }
          case Named nm:
            walk(nm.inner, inLoop: inLoop);
          case Fn f:
            walk(f.body, inLoop: inLoop);
          case Then t:
            walk(t.target, inLoop: inLoop);
          case Pick p:
            for (final (_, v) in p.runs) {
              walk(v, inLoop: inLoop);
            }
          case Cond c:
            for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
              markKey(m[1]!);
            }
            walk(c.item, inLoop: inLoop);
          case RecordX r:
            for (final (_, v) in r.fields) {
              walk(v, inLoop: inLoop);
            }
          case Lit _ || Param _ || Tap _ || Tok _:
        }
      }

      walk(root, inLoop: false);
    }

    if (_tree != null) scan(_tree!, null);
    for (final d in _defs) {
      scan(d.body, d);
    }

    for (final entry in ownerToggleInfo.entries) {
      final owner = entry.key;
      final info = entry.value;
      if (groupOwners.contains(owner) ||
          animOwners.contains(owner) ||
          ownerHasStateOwner.contains(owner) ||
          ownerInLoop.contains(owner) ||
          _autoPopoverOwners.contains(owner) ||
          _escapeDialogOwners.contains(owner)) {
        continue;
      }
      final defs = ownerDefs[owner];
      if (defs == null || defs.length != 1 || defs.single == null) continue;
      final d = defs.single!;
      if (d.owners.containsKey(owner)) continue;

      final usedNames = <String>{
        for (final p in d.params) p.$1,
        for (final s in d.localStates) ...s.fieldNames,
        for (final g in d.localGroups) g.fieldName,
        for (final dis in d.localDisclosures) dis.fieldName,
      };
      final base = switch (info.atom) {
        'checked' || 'not(:checked)' => '_checked',
        'open' || 'not(:open)' || 'popover-open' || 'not(:popover-open)' => '_open',
        _ => '_toggled',
      };
      var field = base;
      var suffix = 2;
      while (usedNames.contains(field)) {
        field = '$base${suffix++}';
      }
      final initExpr = info.isNeg ? 'true' : 'false';
      d.localDisclosures.add(_LocalDisclosureSlot(field, initExpr));

      final matchKey = '$owner:${info.atom}';
      final condCode = info.isNeg ? '!$field' : field;
      final defNames = {for (final other in _defs) other.name};

      final seenRefs = Set<Ref>.identity();
      X rewrite(X x) {
        if (d.subst.containsKey(x)) return x;
        switch (x) {
          case Ref r:
            if (!seenRefs.add(r)) return r;
            if (r.call != null) {
              r.call = rewrite(r.call!) as Call;
              return r;
            }
            r.body = rewrite(r.body);
            return r;
          case Sel s:
            return Sel(s.attr, rewrite(s.flag), rewrite(s.on), rewrite(s.off), renames: s.renames, otherOn: s.otherOn);
          case Call c when c.name == 'StateToggle' &&
              c.named['group'] == null &&
              c.named['toggle'] is Lit &&
              (c.named['toggle']! as Lit).code == str(matchKey):
            final child = rewrite(c.named['child'] ?? Call('SizedBox.shrink'));
            final act = c.named['action'];
            final actStr = act is Lit && act.code.length >= 2 && act.code.startsWith("'")
                ? act.code.substring(1, act.code.length - 1)
                : 'toggle';
            final setStmt = switch (actStr) {
              'open' => 'setState(() => $field = true);',
              'close' => 'setState(() => $field = false);',
              _ => 'setState(() => $field = !$field);',
            };
            return Call(
              'MouseRegion',
              named: {
                'cursor': const Lit('SystemMouseCursors.click'),
                'opaque': const Lit('false'),
                'child': Call(
                  'GestureDetector',
                  named: {
                    'behavior': const Lit('HitTestBehavior.opaque'),
                    'onTap': Lit('() { FocusManager.instance.primaryFocus?.unfocus(); $setStmt }', k: false),
                    'child': child,
                  },
                  ctorConst: false,
                ),
              },
              ctorConst: false,
            );
          case Call c when c.name == 'context.stateOf' &&
              c.pos.length == 3 &&
              c.pos[2] is MapX &&
              (c.pos[2] as MapX).keys.length == 1 &&
              (c.pos[2] as MapX).keys.single == matchKey:
            final baseVal = rewrite(c.pos[1]);
            final onVal = rewrite((c.pos[2] as MapX).items.single);
            return Sel('', Param(condCode), onVal, baseVal);
          case Call c:
            final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            final newPos = [for (final p in c.pos) rewrite(p)];
            final newNamed = {for (final e in c.named.entries) e.key: rewrite(e.value)};
            var out = c.rebuild(pos: newPos, named: newNamed);
            if (holder == null && _isWrapSafeWidget(c, defNames)) {
              // Check if any direct child property was a transitioned `matchKey` read.
              _SimpleTiming? t;
              for (final e in c.named.entries) {
                if (e.key == 'child' || e.key == 'children') continue;
                if (e.value is Call &&
                    (e.value as Call).name == 'context.stateOf' &&
                    (e.value as Call).pos.length == 3 &&
                    (e.value as Call).pos[0] is Lit &&
                    (e.value as Call).pos[2] is MapX &&
                    ((e.value as Call).pos[2] as MapX).keys.singleOrNull == matchKey) {
                  final hLit = ((e.value as Call).pos[0] as Lit).code;
                  final h = hLit.substring(1, hLit.length - 1);
                  t ??= motionByEl[h]?[matchKey];
                }
              }
              if (t != null && !t.isInstant) out = _upgradeToImplicitAnimated(out, t);
            }
            return out;
          case ListX l:
            return l.rebuild([for (final i in l.items) rewrite(i)]);
          case Named nm:
            return Named(nm.name, rewrite(nm.inner));
          case Fn f:
            return Fn(f.params, rewrite(f.body));
          case Then t:
            return Then(rewrite(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (bp, v) in p.runs) (bp, rewrite(v))], p.tokens);
          case Cond c:
            final nextTest = c.test.replaceAll("context.isOn(${str(matchKey)})", condCode);
            return c.withParts(nextTest, rewrite(c.item), disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
          case ForX f:
            return f.withParts(f.data == null ? null : rewrite(f.data!), rewrite(f.body));
          case RecordX r:
            return RecordX([for (final (k, v) in r.fields) (k, rewrite(v))]);
          case Lit _ || Param _ || Tap _ || Tok _:
            return x;
        }
      }

      d.body = rewrite(d.body);
    }
  }

  /// Phase 4: Lowers all `context.keyframes('anim:<owner>', ...)` calls into
  /// clean per-element `StatefulWidget`s using `SingleTickerProviderStateMixin`,
  /// `AnimationController`, `TweenSequence`, and `AnimatedBuilder` (respecting
  /// `MediaQuery.disableAnimationsOf(context)`, finite iteration counts, and
  /// reactive `animation-play-state: paused`).
  void _lowerKeyframesToStatefulWidgets({
    required String? scopeClass,
    required ({X expr, Set<String> deps}) Function(
      _AnimSpec spec,
      bool inDef,
      Map<String, String> defOwners,
      bool defIsStateful,
    )
    evalPause,
    required X Function(X widget, Set<String> notifiers) wrapListenable,
  }) {
    if (_animSpecs.isEmpty) return;

    final specBySk = <String, _AnimSpec>{
      for (final e in _animSpecs.entries) _sk(e.key): e.value,
    };
    final animClassNames = DartNames(_libraryReservedNames());
    final reusableBuilderAnims = <String, _AnimWidgetDef>{};
    final defNames = {for (final d in _defs) d.name};
    var kfParamSeq = 0;

    X rewriteRootStateToScope(X x) {
      if (scopeClass == null) return x;
      final repl = '$scopeClass.of(context).';
      String fix(String s) => s.replaceAll('_state.', repl);
      return switch (x) {
        Lit l => l.code.contains('_state.') ? Lit(fix(l.code), k: l.k) : l,
        Param p => p.name.contains('_state.') ? Param(fix(p.name)) : p,
        Sel s => Sel(
          s.attr,
          rewriteRootStateToScope(s.flag),
          rewriteRootStateToScope(s.on),
          rewriteRootStateToScope(s.off),
          renames: s.renames,
          otherOn: s.otherOn,
        ),
        Call c => c.rebuild(
          pos: [for (final p in c.pos) rewriteRootStateToScope(p)],
          named: {for (final e in c.named.entries) e.key: rewriteRootStateToScope(e.value)},
        ),
        ListX l => l.rebuild([for (final i in l.items) rewriteRootStateToScope(i)]),
        Named nm => Named(nm.name, rewriteRootStateToScope(nm.inner)),
        Fn f => Fn(f.params, rewriteRootStateToScope(f.body)),
        Then t => Then(rewriteRootStateToScope(t.target), t.suffix),
        Pick p => Pick([for (final (bp, v) in p.runs) (bp, rewriteRootStateToScope(v))], p.tokens),
        Cond c => c.withParts(
          fix(c.test),
          rewriteRootStateToScope(c.item),
          disjointTags: c.disjointTags,
          emitterOwned: c.emitterOwned,
        ),
        ForX f => f.withParts(
          f.data == null ? null : rewriteRootStateToScope(f.data!),
          rewriteRootStateToScope(f.body),
        ),
        RecordX r => RecordX([for (final (k, v) in r.fields) (k, rewriteRootStateToScope(v))]),
        Ref r => rewriteRootStateToScope(r.call ?? r.body),
        Tap _ || Tok _ => x,
      };
    }

    bool containsKeyframes(X x, Map<X, X> defSubst) {
      var found = false;
      final seen = Set<X>.identity();
      void walk(X n) {
        if (found || defSubst.containsKey(n) || !seen.add(n)) return;
        switch (n) {
          case Ref r:
            walk(r.call ?? r.body);
          case Sel s:
            walk(s.flag);
            walk(s.on);
            walk(s.off);
          case Call c when c.name == 'context.keyframes':
            found = true;
          case Call c:
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
          case MapX m:
            m.items.forEach(walk);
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
          case Lit _ || Param _ || Tap _ || Tok _:
        }
      }

      walk(x);
      return found;
    }

    /// Finds the first `context.keyframes('anim:...', ...)` key reachable from [x]
    /// WITHOUT descending into any nested wrap-safe widget (unless [stopAtWrapSafe]
    /// is false). Used so wrap-safe containers (`FlexLine`, `Tracks`, `Stack`,
    /// `Row`, `Column`) catch keyframes living on direct non-wrap-safe children
    /// (`FlexCell`, `TrackCell`, `Positioned`, `Expanded`, `Flexible`) while
    /// leaving nested wrap-safe widgets to lower their own keyframes tightly.
    String? firstDirectAnimKey(X x, Map<X, X> defSubst, {required bool stopAtWrapSafe}) {
      String? key;
      final seen = Set<X>.identity();
      void walk(X n) {
        if (key != null || defSubst.containsKey(n) || !seen.add(n)) return;
        switch (n) {
          case Ref r:
            walk(r.call ?? r.body);
          case Sel s:
            walk(s.flag);
            walk(s.on);
            walk(s.off);
          case Call c when c.name == 'context.keyframes' && c.pos.isNotEmpty && c.pos[0] is Lit:
            final code = (c.pos[0] as Lit).code;
            if (code.length >= 2 && code.startsWith("'")) key = code.substring(1, code.length - 1);
          case Call c when stopAtWrapSafe && _isWrapSafeWidget(c, defNames):
            return;
          case Call c:
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
          case MapX m:
            m.items.forEach(walk);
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
          case Lit _ || Param _ || Tap _ || Tok _:
        }
      }

      walk(x);
      return key;
    }

    /// Infers the Tween constructor and Dart value type for a keyframe stop list.
    ({String type, String Function(String a, String b) tween}) inferTween(List<X> vals) => _inferKeyframeTween(vals);

    bool containsKeyframesFor(X x, String animKey, Map<X, X> defSubst) {
      var found = false;
      final seen = Set<X>.identity();
      void walk(X n) {
        if (found || defSubst.containsKey(n) || !seen.add(n)) return;
        switch (n) {
          case Ref r:
            walk(r.call ?? r.body);
          case Sel s:
            walk(s.flag);
            walk(s.on);
            walk(s.off);
          case Call c when c.name == 'context.keyframes' && c.pos.isNotEmpty && c.pos[0] is Lit:
            if ((c.pos[0] as Lit).code == str(animKey)) found = true;
          case Call c:
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
          case MapX m:
            m.items.forEach(walk);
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
          case Lit _ || Param _ || Tap _ || Tok _:
        }
      }

      walk(x);
      return found;
    }

    late X Function(
      X x,
      Map<X, X> defSubst, {
      required bool inDef,
      required Map<String, String> defOwners,
      required bool defIsStateful,
    })
    walkTree;

    X lowerWidgetWithKeyframes(
      Call target,
      String animKey,
      _AnimSpec spec,
      Map<X, X> defSubst, {
      required bool inDef,
      required Map<String, String> defOwners,
      required bool defIsStateful,
      bool useBuilder = false,
    }) {
      // Walk down the single-child wrapper chain (`Transform -> Opacity ->
      // SizedBox -> DecoratedBox -> child`) so ALL keyframe tracks belonging to
      // the same `animKey` share ONE `AnimationController` and the static
      // innermost `child` is lifted once into `AnimatedBuilder.child`!
      // When `useBuilder` is true (keyframes on non-wrap-safe children like
      // `FlexCell`/`TrackCell`/`Positioned`, or inside an extracted `_Def` that
      // may capture enclosing parameters/locals), keep `target` inline inside a
      // typed `builder: (context, kf1, ...) => ...` closure so every lexical
      // binding stays in scope and `ParentDataWidget` hierarchy stays intact.
      Call liftOwner = target;
      X? liftedChild;
      if (!useBuilder) {
        while (true) {
          final ch = liftOwner.named['child'];
          if (ch == null) break;
          if (!containsKeyframes(ch, defSubst)) {
            liftedChild = ch;
            break;
          }
          if (ch is Call &&
              ch is! Sel &&
              _isWrapSafeWidget(ch, defNames) &&
              containsKeyframesFor(ch, animKey, defSubst) &&
              ch.named.containsKey('child')) {
            liftOwner = ch;
            continue;
          }
          break;
        }
      }

      final tracks = <({String field, List<double> offsets, List<X> values, List<String> curves, X base})>[];
      final builderParams = <String>[];
      var trackIdx = 0;

      X replaceKf(X x) {
        if (defSubst.containsKey(x)) return x;
        switch (x) {
          case Sel s:
            return Sel(s.attr, replaceKf(s.flag), replaceKf(s.on), replaceKf(s.off), renames: s.renames, otherOn: s.otherOn);
          case Call c when c.name == 'context.keyframes' && c.pos.isNotEmpty && c.pos[0] is Lit && (c.pos[0] as Lit).code == str(animKey):
            final field = '_track${++trackIdx}';
            final offsets = [
              for (final o in (c.pos[2] as ListX).items) double.tryParse((o as Lit).code) ?? 0.0,
            ];
            final values = (c.pos[3] as ListX).items;
            final curves = c.pos.length > 4 && c.pos[4] is ListX
                ? [for (final cv in (c.pos[4] as ListX).items) (cv as Lit).code]
                : List<String>.filled(offsets.length, 'null');
            final base = c.pos[1];
            final isColor = inferTween(values).type == 'Color?';
            tracks.add((field: field, offsets: offsets, values: values, curves: curves, base: base));
            if (useBuilder) {
              final pName = 'kf${++kfParamSeq}';
              builderParams.add(pName);
              return Lit(pName, k: false);
            }
            return isColor
                ? Call('__kfColor', pos: [Lit(field, k: false), base], ctorConst: false)
                : Lit('$field.evaluate(_controller)', k: false);
          case Call c:
            return Call(
              c.name,
              pos: [for (final p in c.pos) replaceKf(p)],
              named: {
                for (final e in c.named.entries)
                  e.key: (!useBuilder && identical(c, liftOwner) && e.key == 'child' && liftedChild != null)
                      ? const Lit('child!', k: false)
                      : replaceKf(e.value),
              },
              ctorConst: c.ctorConst,
            )..why = c.why;
          case ListX l:
            return l.rebuild([for (final i in l.items) replaceKf(i)]);
          case Named nm:
            return Named(nm.name, replaceKf(nm.inner));
          case Fn f:
            return Fn(f.params, replaceKf(f.body));
          case Then t:
            return Then(replaceKf(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (bp, v) in p.runs) (bp, replaceKf(v))], p.tokens);
          case Cond c:
            return c.withItem(replaceKf(c.item));
          case ForX f:
            return f.withParts(f.data == null ? null : replaceKf(f.data!), replaceKf(f.body));
          case RecordX r:
            return RecordX([for (final (k, v) in r.fields) (k, replaceKf(v))]);
          case Ref r when r.call == null && containsKeyframesFor(r.body, animKey, defSubst):
            r.body = replaceKf(r.body);
            return r;
          case Lit _ || Param _ || Tap _ || Tok _ || Ref _:
            return x;
        }
      }

      // Lower any keyframes belonging to OTHER elements nested inside `builderBody`
      // (e.g. staggered sibling `FlexCell` bars or a spinning badge inside a card).
      final replacedTarget = replaceKf(target);
      final builderBody = walkTree(
        useBuilder ? replacedTarget : rewriteRootStateToScope(replacedTarget),
        defSubst,
        inDef: inDef,
        defOwners: defOwners,
        defIsStateful: defIsStateful,
      );
      if (liftedChild != null) {
        liftedChild = walkTree(
          liftedChild,
          defSubst,
          inDef: inDef,
          defOwners: defOwners,
          defIsStateful: defIsStateful,
        );
      }
      final hasDynamicPause = spec.pauseKeys.isNotEmpty || spec.resumeKeys.isNotEmpty;

      String cls;
      X? durationArg;
      X? delayArg;
      final trackSig = [
        for (final tr in tracks)
          '${tr.offsets.join(',')}|${tr.curves.join(',')}|${tr.values.map(_exprKey).join(',')}|${_exprKey(tr.base)}',
      ].join(';');
      String bodySig;
      if (useBuilder) {
        bodySig = 'BUILDER';
      } else {
        var rawBodyKey = _exprKey(builderBody);
        for (var i = 0; i < tracks.length; i++) {
          rawBodyKey = rawBodyKey.replaceAll(RegExp('\\b${RegExp.escape(tracks[i].field)}\\b'), '__TR${i}__');
        }
        bodySig = 'CHILD:${liftedChild != null}|$rawBodyKey';
      }
      final animSig =
          '${spec.iterations}|${spec.direction}|${spec.fill}|${spec.curve}|$hasDynamicPause|${spec.pausedAtRest}|$trackSig|$bodySig';
      final existing = reusableBuilderAnims[animSig];
      if (existing != null) {
        existing.sources.add(spec.source);
        cls = existing.cls;
        final ms = spec.ms <= 0 ? 1 : spec.ms;
        final baseMs = existing.spec.ms <= 0 ? 1 : existing.spec.ms;
        if (ms != baseMs) {
          existing.hasDurationParam = true;
          durationArg = Lit('const Duration(milliseconds: $ms)', k: true);
        }
        if (spec.delay != existing.spec.delay) {
          existing.hasDelayParam = true;
          delayArg = Lit(
            spec.delay <= 0 ? 'Duration.zero' : 'const Duration(milliseconds: ${spec.delay})',
            k: true,
          );
        }
      } else {
        final classBase = '_${Emitter._cap(spec.ownerName.replaceFirst(RegExp(r'^_+'), ''))}Anim';
        cls = animClassNames.claim(classBase);
        final def = _AnimWidgetDef(
          cls: cls,
          stateCls: animClassNames.claim('${cls}State'),
          spec: spec,
          hasDynamicPause: hasDynamicPause,
          hasChild: !useBuilder && liftedChild != null,
          usesBuilder: useBuilder,
          builderBody: useBuilder ? const Lit('const SizedBox.shrink()') : builderBody,
          tracks: tracks,
        );
        def.sources.add(spec.source);
        _animWidgetDefs.add(def);
        reusableBuilderAnims[animSig] = def;
      }

      // Build pure Flutter `paused:` expression if `animation-play-state` varies across states!
      X? pausedArg;
      var pauseDeps = const <String>{};
      if (hasDynamicPause) {
        final p = evalPause(spec, inDef, defOwners, defIsStateful);
        pausedArg = p.expr;
        pauseDeps = p.deps;
      }

      final fnSig = ['context', ...builderParams].join(', ');
      X animCall = Call(
        cls,
        named: {
          if (durationArg != null) 'duration': durationArg,
          if (delayArg != null) 'delay': delayArg,
          if (pausedArg != null) 'paused': pausedArg,
          if (useBuilder) 'builder': Fn(fnSig, builderBody),
          if (!useBuilder && liftedChild != null) 'child': liftedChild,
        },
        ctorConst: !useBuilder && pausedArg == null && liftedChild == null,
      );
      if (pauseDeps.isNotEmpty) {
        animCall = wrapListenable(animCall, pauseDeps);
      }
      return animCall;
    }

    final outerAnimTrackRx = RegExp(r'^_track\d+\.evaluate\(_controller\)$');

    bool containsOuterAnimLocals(X x, Map<X, X> defSubst) {
      var found = false;
      final seen = Set<X>.identity();
      void walk(X n) {
        if (found || defSubst.containsKey(n) || !seen.add(n)) return;
        switch (n) {
          case Lit l:
            if (l.code == 'child!' || outerAnimTrackRx.hasMatch(l.code)) found = true;
          case Call c when c.name == '__kfColor':
            found = true;
          case Ref r:
            walk(r.call ?? r.body);
          case Sel s:
            walk(s.flag);
            walk(s.on);
            walk(s.off);
          case Call c:
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
          case MapX m:
            m.items.forEach(walk);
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
          case Param _ || Tap _ || Tok _:
        }
      }

      walk(x);
      return found;
    }

    final seenKfRefs = Set<Ref>.identity();
    walkTree = (
      X x,
      Map<X, X> defSubst, {
      required bool inDef,
      required Map<String, String> defOwners,
      required bool defIsStateful,
    }) {
      if (defSubst.containsKey(x)) return x;
      X rec(X sub) => walkTree(sub, defSubst, inDef: inDef, defOwners: defOwners, defIsStateful: defIsStateful);
      switch (x) {
        case Ref r:
          if (!seenKfRefs.add(r)) return r;
          if (r.call != null) {
            r.call = rec(r.call!) as Call;
            return r;
          }
          r.body = rec(r.body);
          return r;
        case Sel s:
          return Sel(
            s.attr,
            rec(s.flag),
            rec(s.on),
            rec(s.off),
            renames: s.renames,
            otherOn: s.otherOn,
          );
        case Call c when _isWrapSafeWidget(c, defNames):
          // Check if ANY direct value argument of `c` contains `context.keyframes`,
          // stopping at nested wrap-safe widgets so builder closures (`ListenableBuilder`,
          // `LayoutBuilder`, `Builder`, etc.) and widget slots never steal keyframes
          // owned by a descendant wrap-safe widget. Then check `child`/`children`/`builder`
          // (`Fn`) arguments for keyframes on direct non-wrap-safe children (`FlexCell`,
          // `TrackCell`, `Positioned`, `Expanded`, `Flexible`) or value callbacks
          // (`ShaderMask.shaderCallback`) that have no closer wrap-safe ancestor.
          String? directKey;
          var fromChildOrChildren = false;
          for (final p in c.pos) {
            directKey ??= firstDirectAnimKey(p, defSubst, stopAtWrapSafe: true);
          }
          for (final e in c.named.entries) {
            if (e.key == 'child' || e.key == 'children' || e.key == 'builder' || e.value is Fn) continue;
            directKey ??= firstDirectAnimKey(e.value, defSubst, stopAtWrapSafe: true);
          }
          if (directKey == null) {
            for (final e in c.named.entries) {
              if (e.key != 'child' && e.key != 'children' && e.key != 'builder' && e.value is! Fn) continue;
              final k = firstDirectAnimKey(e.value, defSubst, stopAtWrapSafe: true);
              if (k != null) {
                directKey = k;
                fromChildOrChildren = true;
                break;
              }
            }
          }
          if (directKey != null) {
            final spec = specBySk[directKey];
            if (spec != null) {
              // Keep inline via `useBuilder: true` whenever the target is inside a
              // `_Def`, catches a child/builder-scoped keyframe, or already holds
              // `_trackN`/`child!` refs from an enclosing `_AnimWidgetDef` (so an
              // inner anim class can never shadow or orphan outer tracks).
              final useBuilder = fromChildOrChildren || inDef || containsOuterAnimLocals(c, defSubst);
              if (useBuilder) {
                return lowerWidgetWithKeyframes(
                  c,
                  directKey,
                  spec,
                  defSubst,
                  inDef: inDef,
                  defOwners: defOwners,
                  defIsStateful: defIsStateful,
                  useBuilder: true,
                );
              }
              // Lower any keyframes of OTHER elements inside `child`/`children`/`builder`,
              // while keeping `directKey`'s own nested wrappers intact so they share one controller.
              X lowerOtherKfs(X sub) => containsKeyframesFor(sub, directKey!, defSubst) ? sub : rec(sub);
              final nextNamed = {
                for (final e in c.named.entries)
                  e.key: (e.key == 'child' || e.key == 'children' || e.key == 'builder' || e.value is Fn)
                      ? lowerOtherKfs(e.value)
                      : e.value,
              };
              final loweredChild = c.rebuild(named: nextNamed);
              return lowerWidgetWithKeyframes(
                loweredChild,
                directKey,
                spec,
                defSubst,
                inDef: inDef,
                defOwners: defOwners,
                defIsStateful: defIsStateful,
              );
            }
          }
          return c.rebuild(
            pos: [for (final p in c.pos) rec(p)],
            named: {for (final e in c.named.entries) e.key: rec(e.value)},
          );
        case Call c:
          return c.rebuild(
            pos: [for (final p in c.pos) rec(p)],
            named: {for (final e in c.named.entries) e.key: rec(e.value)},
          );
        case ListX l:
          return l.rebuild([for (final i in l.items) rec(i)]);
        case Named nm:
          return Named(nm.name, rec(nm.inner));
        case Fn f:
          return Fn(f.params, rec(f.body));
        case Then t:
          return Then(rec(t.target), t.suffix);
        case Pick p:
          return Pick([for (final (bp, v) in p.runs) (bp, rec(v))], p.tokens);
        case Cond c:
          return c.withItem(rec(c.item));
        case ForX f:
          return f.withParts(f.data == null ? null : rec(f.data!), rec(f.body));
        case RecordX r:
          return RecordX([for (final (k, v) in r.fields) (k, rec(v))]);
        case Lit _ || Param _ || Tap _ || Tok _:
          return x;
      }
    };

    if (_tree != null) {
      _tree = walkTree(_tree!, const {}, inDef: false, defOwners: const {}, defIsStateful: false);
    }
    for (final d in _defs) {
      d.body = walkTree(d.body, d.subst, inDef: true, defOwners: d.owners, defIsStateful: d.isStateful);
    }
  }

  /// Infers the Tween constructor and Dart value type for a keyframe stop list,
  /// recognizing both constructor `Call`s (`Offset(-0.5, 0)`) and static `Lit`
  /// constants (`Offset.zero`, `EdgeInsets.zero`, `Alignment.center`, `Colors.*`).
  static ({String type, String Function(String a, String b) tween}) _inferKeyframeTween(List<X> vals) {
    X unwrap(X v) => v is Tok ? v.value : v;
    final sample = vals.map(unwrap).toList();
    if (sample.every((v) => v is Lit && double.tryParse(v.code) != null)) {
      return (type: 'double', tween: (a, b) => 'Tween<double>(begin: $a, end: $b)');
    }
    if (sample.every(
      (v) =>
          (v is Call && v.name == 'Color') ||
          (v is Lit && (v.code.startsWith('Colors.') || v.code.startsWith('Color('))),
    )) {
      return (type: 'Color?', tween: (a, b) => 'ColorTween(begin: $a, end: $b)');
    }
    if (sample.every(
      (v) => (v is Call && v.name == 'Offset') || (v is Lit && v.code.startsWith('Offset.')),
    )) {
      return (type: 'Offset', tween: (a, b) => 'Tween<Offset>(begin: $a, end: $b)');
    }
    if (sample.every(
      (v) =>
          v is Call &&
          (v.name == 'BoxDecoration' ||
              v.name == 'ShapeDecoration' ||
              v.name == 'OuterShadow' ||
              v.name == 'InnerShadow' ||
              v.name == 'LayeredDecoration'),
    )) {
      return (type: 'Decoration', tween: (a, b) => 'DecorationTween(begin: $a, end: $b)');
    }
    if (sample.every((v) => v is Call && v.name == 'TextStyle')) {
      return (type: 'TextStyle', tween: (a, b) => 'TextStyleTween(begin: $a, end: $b)');
    }
    if (sample.every(
      (v) => (v is Call && v.name.startsWith('EdgeInsets')) || (v is Lit && v.code.startsWith('EdgeInsets.')),
    )) {
      return (type: 'EdgeInsetsGeometry', tween: (a, b) => 'EdgeInsetsGeometryTween(begin: $a, end: $b)');
    }
    if (sample.every((v) => v is Call && v.name.startsWith('Matrix4'))) {
      return (type: 'Matrix4', tween: (a, b) => 'Matrix4Tween(begin: $a, end: $b)');
    }
    if (sample.every(
      (v) =>
          (v is Call && v.name.startsWith('Alignment')) ||
          (v is Lit && (v.code.startsWith('Alignment.') || v.code.startsWith('AlignmentDirectional.'))),
    )) {
      return (type: 'AlignmentGeometry', tween: (a, b) => 'AlignmentGeometryTween(begin: $a, end: $b)');
    }
    return (type: 'dynamic', tween: (a, b) => 'ConstantTween<dynamic>($a)');
  }

  /// Renders a deferred [_AnimWidgetDef] inside `_renderBody` when `ScreenVars`
  /// and `_StyleSheet` are active.
  String _renderAnimWidgetDef(_AnimWidgetDef def, {_StyleSheet? sheet}) {
    final spec = def.spec;
    final ctx = _StyleSheet._cleanCtx(def.cls);

    final inferTween = _inferKeyframeTween;

    String renderVal(X x) => (sheet == null ? x : sheet.rewrite(x, ctx: ctx)).render(false);

    X resolveKfColors(X x) => switch (x) {
      Sel s => Sel(s.attr, resolveKfColors(s.flag), resolveKfColors(s.on), resolveKfColors(s.off), renames: s.renames, otherOn: s.otherOn),
      Call c when c.name == '__kfColor' && c.pos.length == 2 =>
        Lit('(${(c.pos[0] as Lit).code}.evaluate(_controller) ?? ${renderVal(c.pos[1])})', k: false),
      Call c => c.rebuild(
        pos: [for (final p in c.pos) resolveKfColors(p)],
        named: {for (final e in c.named.entries) e.key: resolveKfColors(e.value)},
      ),
      ListX l => l.rebuild([for (final i in l.items) resolveKfColors(i)]),
      Named nm => Named(nm.name, resolveKfColors(nm.inner)),
      Then t => Then(resolveKfColors(t.target), t.suffix),
      Pick p => Pick([for (final (bp, v) in p.runs) (bp, resolveKfColors(v))], p.tokens),
      Lit _ || Param _ || Tap _ || Tok _ || Ref _ || Fn _ || Cond _ || ForX _ || RecordX _ => x,
    };

    final tweenDecls = <String>[];
    for (final tr in def.tracks) {
      final info = inferTween(tr.values);
      final items = <String>[];
      for (var i = 0; i + 1 < tr.offsets.length; i++) {
        final weight = tr.offsets[i + 1] - tr.offsets[i];
        if (weight <= 0) continue;
        final a = renderVal(tr.values[i]);
        final b = renderVal(tr.values[i + 1]);
        final segCurve = tr.curves[i] == 'null' ? spec.curve : tr.curves[i];
        final curveExpr = segCurve.startsWith('Cubic(') ? 'const $segCurve' : segCurve;
        final rawTween = a == b ? 'ConstantTween<${info.type}>($a)' : info.tween(a, b);
        final chained = curveExpr == 'Curves.linear' ? rawTween : '$rawTween.chain(CurveTween(curve: $curveExpr))';
        items.add('TweenSequenceItem<${info.type}>(tween: $chained, weight: ${fmt(weight)})');
      }
      final initCode = items.isEmpty
          ? 'ConstantTween<${info.type}>(${tr.values.isNotEmpty ? renderVal(tr.values.first) : renderVal(tr.base)})'
          : 'TweenSequence<${info.type}>([${items.join(', ')}])';
      tweenDecls.add('  late final ${tr.field} = $initCode;');
    }

    final isInfinite = spec.iterations < 0 || spec.iterations.isInfinite;
    final finiteIterations = spec.iterations.isFinite ? spec.iterations.ceil() : 1;
    final isReverse = spec.direction == 'reverse' || spec.direction == 'alternate-reverse';
    final isAlternate = spec.direction == 'alternate' || spec.direction == 'alternate-reverse';
    final hasDelay = spec.delay > 0;
    final initVal = isReverse ? '1.0' : '0.0';
    final restVal = switch (spec.fill) {
      'forwards' || 'both' => isReverse ? '0.0' : '1.0',
      _ => initVal,
    };

    final trackTypes = [
      for (final tr in def.tracks)
        inferTween(tr.values).type == 'Color?' ? 'Color' : inferTween(tr.values).type,
    ];
    final builderFieldType = trackTypes.isEmpty
        ? 'Widget Function(BuildContext context)'
        : 'Widget Function(BuildContext context, ${trackTypes.join(', ')})';
    final evalArgs = [
      'context',
      for (final tr in def.tracks)
        inferTween(tr.values).type == 'Color?'
            ? '(${tr.field}.evaluate(anim) ?? ${renderVal(tr.base)})'
            : '${tr.field}.evaluate(anim)',
    ];

    final defaultMs = spec.ms <= 0 ? 1 : spec.ms;
    final defaultDelay = spec.delay <= 0 ? 'Duration.zero' : 'const Duration(milliseconds: ${spec.delay})';
    final hasOwnChild = !def.usesBuilder && def.hasChild;
    final ctorParams = <String>[
      if (def.hasDurationParam) 'this.duration = const Duration(milliseconds: $defaultMs)',
      if (def.hasDelayParam) 'this.delay = $defaultDelay',
      if (def.hasDynamicPause) 'this.paused = ${spec.pausedAtRest}',
      if (def.usesBuilder) 'required this.builder',
      if (hasOwnChild) 'required this.child',
    ];
    final fields = <String>[
      if (def.hasDurationParam) '  final Duration duration;',
      if (def.hasDelayParam) '  final Duration delay;',
      if (def.hasDynamicPause) '  final bool paused;',
      if (def.usesBuilder) '  final $builderFieldType builder;',
      if (hasOwnChild) '  final Widget child;',
    ];

    final resolvedBody = def.usesBuilder ? def.builderBody : resolveKfColors(def.builderBody);
    final rawBuilderCode = def.usesBuilder
        ? 'builder(${evalArgs.join(', ')})'
        : renderVal(resolvedBody).replaceAll(RegExp(r'\b_controller\b'), 'anim');
    final codeForDeps = def.usesBuilder ? '${tweenDecls.join('\n')}\n$rawBuilderCode' : rawBuilderCode;
    final strippedDeps = stripDartStringsAndComments(codeForDeps);
    final needsSize = RegExp(r'\bsize\.').hasMatch(strippedDeps);
    final needsColors = screenVars.usedThemed.isNotEmpty && RegExp(r'\bcolors\.').hasMatch(strippedDeps);
    final colorsExpr = sheet != null ? 'styles.${screenVars.colorsClass}.of(context)' : '${screenVars.colorsClass}.of(context)';

    final staticTweens = <String>[];
    final buildTweens = <String>[];
    var builderCode = rawBuilderCode;
    for (final d in tweenDecls) {
      final rhs = d.replaceFirst(RegExp(r'^\s*late final '), '');
      if (RegExp(r'\b(context|colors|size)\b').hasMatch(stripDartStringsAndComments(rhs))) {
        final m = RegExp(r'^(_[A-Za-z0-9_]+)\s*=').firstMatch(rhs);
        if (m != null) {
          final oldName = m[1]!;
          final localName = '${oldName.substring(1)}Tween';
          buildTweens.add('    final $localName =${rhs.substring(oldName.length + 2)}');
          builderCode = builderCode.replaceAll(RegExp('\\b${RegExp.escape(oldName)}\\b'), localName);
        } else {
          buildTweens.add('    final $rhs');
        }
      } else {
        staticTweens.add('  static final $rhs');
      }
    }

    final driverArgs = <String>[
      def.hasDurationParam ? '      duration: duration,' : '      duration: const Duration(milliseconds: $defaultMs),',
      if (def.hasDelayParam) '      delay: delay,' else if (hasDelay) '      delay: const Duration(milliseconds: ${spec.delay}),',
      if (!isInfinite) '      iterations: $finiteIterations,',
      if (isReverse) '      reverse: true,',
      if (isAlternate) '      alternate: true,',
      if (def.hasDynamicPause) '      paused: paused,' else if (spec.pausedAtRest) '      paused: true,',
      if (restVal != '0.0') '      restValue: $restVal,',
      if (hasOwnChild) '      child: child,',
      '      builder: (context, anim, child) => $builderCode,',
    ];

    return [
      'class ${def.cls} extends StatelessWidget {',
      '  const ${def.cls}(${ctorParams.isEmpty ? '' : '{${ctorParams.join(', ')}}'});',
      if (fields.isNotEmpty) '',
      ...fields,
      if (staticTweens.isNotEmpty) '',
      ...staticTweens,
      '',
      '  @override',
      '  Widget build(BuildContext context) {',
      if (needsSize) '    final size = MediaQuery.sizeOf(context);',
      if (needsColors) '    final colors = $colorsExpr;',
      ...buildTweens,
      '    return _KeyframeDriver(',
      ...driverArgs,
      '    );',
      '  }',
      '}',
    ].join('\n');
  }
}
