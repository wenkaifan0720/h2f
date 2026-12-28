part of 'emitter.dart';

/// The code that changes a state, and what tells the [state] once it has run:
/// an expression that is true while the state is on.
typedef _StateMutation = ({String stmt, String state, String? popoverGroupExpr});

/// A lowered expression, the notifiers it reads and the transition it asks for.
typedef _Lowered = ({X node, Set<String> deps, _SimpleTiming? timing});

/// A notifier that each instance of a repeated element has for itself.
typedef _InstanceNotifier = ({
  String owner,
  String atom,
  String varName,
  bool initialBool,
  bool isAutoPopover,
  bool isEscapeDialog,
});

/// The offsets of actual field selections. Intersect these with free reads
/// of the loop variable to distinguish projection, escape and shadowing.
final class _RowProjections extends RecursiveAstVisitor<void> {
  final fields = <int, String>{};

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    fields[node.prefix.offset] = node.identifier.name;
  }
}

/// A component call as seen by its caller, including the selector arm and
/// enclosing loops. The same IR node can be evaluated in several such scopes.
typedef _StateCallSite = ({Call call, _Def? caller, int scope});

/// One arm of a state map: [value] shows while [flag] is [on].
typedef _StateArm = ({X flag, bool on, X value});

/// The choice a state map makes between its [arms] and its [base]. A map lists
/// its arms in cascade order ([MapX]): a later one wins over those before it,
/// so it is written round them and tested first.
X _foldStateArms(X base, Iterable<_StateArm> arms) {
  var out = base;
  for (final (:flag, :on, :value) in arms) {
    out = on ? Sel('', flag, value, out) : Sel('', flag, out, value);
  }
  return out;
}

typedef _AnimationPlayback = (double iterations, String direction, String fill, String curve, bool pausedAtRest);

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

  int get durationMs => math.max(1, ms);
  int get delayMs => math.max(0, delay);
  // A single driver can take different durations and delays at its call
  // sites. Its curve, repetition, direction and rest state must agree.
  _AnimationPlayback get playback => (iterations, direction, fill, curve, pausedAtRest);
}

/// A Flutter tween can produce a nullable value even when its consumer
/// always needs a value. Keep the two contracts together for both paths.
enum _KeyframeTween {
  number('double', 'Tween<double>'),
  color('Color', 'ColorTween', nullable: true),
  offset('Offset', 'Tween<Offset>'),
  size('Size', 'SizeTween', nullable: true),
  rect('Rect', 'RectTween', nullable: true),
  alignment('AlignmentGeometry', 'AlignmentGeometryTween', nullable: true),
  insets('EdgeInsetsGeometry', 'EdgeInsetsGeometryTween'),
  radius('BorderRadius', 'BorderRadiusTween', nullable: true),
  constraints('BoxConstraints', 'BoxConstraintsTween'),
  decoration('Decoration', 'DecorationTween'),
  style('TextStyle', 'TextStyleTween'),
  matrix('Matrix4', 'Matrix4Tween');

  const _KeyframeTween(this.valueType, this.constructor, {this.nullable = false});
  final String valueType;
  final String constructor;
  final bool nullable;
  String get sequenceType => nullable ? '$valueType?' : valueType;

  static _KeyframeTween? of(X value) {
    if (value is Tok) return of(value.value);
    if (value is Lit && double.tryParse(value.code) != null) return number;
    final name = switch (value) {
      Call c => c.name,
      Lit l => l.code,
      _ => '',
    };
    return switch (name.split(RegExp(r'[.(]')).first) {
      'Color' || 'Colors' => color,
      'Offset' => offset,
      'Size' => size,
      'Rect' => rect,
      'Alignment' || 'AlignmentDirectional' => alignment,
      'EdgeInsets' || 'EdgeInsetsDirectional' => insets,
      'BorderRadius' => radius,
      'BoxConstraints' => constraints,
      'BoxDecoration' || 'ShapeDecoration' || 'OuterShadow' || 'InnerShadow' || 'LayeredDecoration' => decoration,
      'TextStyle' => style,
      'Matrix4' => matrix,
      _ => null,
    };
  }
}

typedef _AnimationTrack = ({String field, List<double> offsets, List<X> values, List<String> curves, X base});

extension on _AnimationTrack {
  _KeyframeTween? get tween {
    // A parameter has its property's type. Infer it from the other stops,
    // leaving a wholly symbolic or heterogeneous track in the owner.
    _KeyframeTween? kind;
    for (final value in values) {
      if (value is Param) continue;
      final next = _KeyframeTween.of(value);
      if (next == null || kind != null && kind != next) return null;
      kind = next;
    }
    return kind;
  }

  _AnimationTrack rewrite(X Function(X) transform) =>
      (field: field, offsets: offsets, curves: curves, base: transform(base), values: values.map(transform).toList());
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
  List<_AnimationTrack> tracks;

  // Rewrites visit every base. Only an emitted fallback can keep a state
  // scope or a declaration live. Direct fallbacks already occur in the body.
  List<X> get emittedRoots => [
    builderBody,
    for (final track in tracks) ...[
      if (track.values.isEmpty || usesBuilder && track.tween!.nullable) track.base,
      ...track.values,
    ],
  ];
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

/// A slot for what the pointer or the focus is on among the rows of a loop: the
/// set of the rows' keys that a state holds for.
typedef _BoolSetSlot = ({
  String fieldName,
  String keyType,
  String keyExpr,
  String tmpVar,
  bool initialBool,
  String ownerName,
});

/// The state that a screen's widgets share, as [_PureStates._eliminateCssStates]
/// allots it: the fields, and the names of the classes that may hold and follow
/// them. What of it the page declares is for the finished widgets to say
/// ([_PureStates._declareScreenState]).
class _ScreenState {
  const _ScreenState({
    required this.inController,
    required this.controllerClass,
    required this.scopeClass,
    required this.localNotifierClass,
    required this.localHoverClass,
    required this.localPressClass,
    required this.setHoverClass,
    required this.setPressClass,
    required this.setFocusClass,
    required this.groupSlots,
    required this.boolSlots,
    required this.boolSetSlots,
    required this.groupOwners,
    required this.flagAtoms,
    required this.initialTrueFlags,
  });

  /// Whether the fields are a controller's. Else they are the screen's own, each
  /// under its private name.
  final bool inController;

  final String controllerClass, scopeClass;
  final String localNotifierClass, localHoverClass, localPressClass, setHoverClass, setPressClass, setFocusClass;

  final List<_PureStateSlot> groupSlots;
  final Map<(String owner, String atom), _PureStateSlot> boolSlots;
  final Map<(String owner, String atom), _BoolSetSlot> boolSetSlots;

  /// By the field of a group that a widget finds its place in by an owner's name:
  /// the owners of the group in order.
  final Map<String, List<String>> groupOwners;

  /// The states that a widget may ask for by an owner's name, none where it may
  /// ask for any, and the flags among them that are on at first.
  final Set<String> flagAtoms;
  final List<String> initialTrueFlags;

  Iterable<String> get helperNames sync* {
    for (final cls in [
      localNotifierClass,
      localHoverClass,
      localPressClass,
      setHoverClass,
      setPressClass,
      setFocusClass,
    ]) {
      yield cls;
      yield '${cls}State';
    }
  }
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
  // Classify the declaring type, independent of the named constructor or
  // type arguments. In particular Size and Color are values, while SizedBox,
  // ColoredBox and ColorFiltered are widgets.
  static final _nonWrapTypes = {
    ..._valueConstructors,
    for (final t in _KeyframeTween.values) t.constructor,
    ..._statefulParentDataWidgets,
    'FloatSlot',
    'Lifted',
    'Sticky',
    'TableShift',
    'TableSlot',
    'TableBand',
    'InlineBox',
    'InlineAtom',
    'InlineText',
    'InlineBreak',
    'GradientOval',
    'GradientStripe',
    'GradientAngle',
    'VerticalAlign',
    'PolygonClip',
    'InsetClip',
    'RoundInsetClip',
    'ClipPoint',
    'DashedBorder',
    'MiteredBorder',
    'LengthStopsGradient',
    'LengthStopsRadialGradient',
    'LayeredDecoration',
    'Listenable',
    'TextDecoration',
    'ConstantTween',
    'FocusNode',
    'FontWeight',
    'ImageProvider',
    'ValueNotifier',
  };

  static bool _isWrapSafeWidget(Call c, Set<String> defNames) {
    final name = c.name;
    if (defNames.contains(name)) return true;
    if (name.isEmpty || name.codeUnitAt(0) < 65 || name.codeUnitAt(0) > 90) return false;
    if (name.contains('(') ||
        name.endsWith('.of') ||
        name.startsWith('CssStates.') ||
        name.startsWith('HtmlRequestScope.')) {
      return false;
    }
    final type = name.split(RegExp(r'[.<]')).first;
    return !_nonWrapTypes.contains(type);
  }

  /// Writes into every read of an animation whether it is paused, as the state
  /// map of the animated element that this is ([_variantLeaf]). The states in it
  /// then get an owner that follows them, and a parameter or a field, as those
  /// that any other value depends on do.
  void _readPauses() {
    if (!options.states || options.keys || options.referenceOnly) return;
    late final cascade = _stateKeys();
    final pausedByKey = <String, X>{};
    for (final MapEntry(key: animKey, value: spec) in _animSpecs.entries) {
      final states = {
        for (final key in spec.pauseKeys) key: const Lit('true'),
        for (final key in spec.resumeKeys) key: const Lit('false'),
      };
      if (states.isEmpty) continue;
      final holder = spec.ownerName;
      final keys = <String>[], values = <X>[];
      X paused = Lit('${spec.pausedAtRest}');
      for (final key in cascade.where(states.containsKey)) {
        if (key == 'scheme:dark') {
          paused = _dark(paused, states[key]!);
        } else if (Emitter.isPureMediaStateKey(key)) {
          final test = Emitter.pureMediaStateKeyToDart(key);
          if (test != null) paused = _mediaSelect(test, states[key]!, paused);
        } else {
          keys.add(Emitter._motionKey(holder, _sk(key)));
          values.add(states[key]!);
        }
      }
      if (keys.isNotEmpty) {
        _stateHolders.add(holder);
        paused = Call('context.stateOf', pos: [Lit.string(holder), paused, MapX(keys, values)], ctorConst: false);
      }
      pausedByKey[_sk(animKey)] = paused;
    }
    if (pausedByKey.isEmpty) return;
    _tree = rewriteTree(
      _tree!,
      (_) => null,
      onCopyRef: _inheritRefOrigin,
      after: (_, node) => switch (node) {
        Call c when c.name == 'context.keyframes' => switch (pausedByKey[quotedStateText(c.pos.first)]) {
          final paused? => c.rebuild(named: {...c.named, 'paused': paused}),
          null => c,
        },
        _ => node,
      },
    );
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
    //
    // What stands in [root] for a parameter ([kept], by identity) stays as it is.
    X distributeSelStateMaps(X root, Map<X, X> kept) {
      X pushSel(Call c, X maps) => maps is Sel && !kept.containsKey(maps)
          ? maps.rebuild(pos: [maps.flag, pushSel(c, maps.on), pushSel(c, maps.off)])
          : c.rebuild(pos: [...c.pos.take(c.pos.length - 1), maps]);
      return rewriteTree(
        root,
        (_) => null,
        protected: kept.keys.toSet(),
        onCopyRef: _inheritRefOrigin,
        after: (_, node) =>
            node is Call &&
                node.isStateRead &&
                node.pos.length >= 2 &&
                node.pos.last is Sel &&
                !kept.containsKey(node.pos.last)
            ? pushSel(node, node.pos.last)
            : node,
      );
    }

    _rewriteCode((root, d, _) => distributeSelStateMaps(root, d?.subst ?? const {}));

    // 1. Build element metadata maps for `:target`, `:target-within`, and `popover`.
    final elementOwners = <String>{};
    final targetDomIdByOwner = <String, String>{};
    final targetWithinDomIdsByOwner = <String, Set<String>>{};
    final autoPopoverOwners = _autoPopoverOwners;
    final escapeDialogOwners = _escapeDialogOwners;
    final ownerInitialChecked = <String, bool>{};
    final ownerInitialOpen = <String, bool>{};
    final ownerInitialPopover = <String, bool>{};
    final ownerInitialPlaceholderShown = <String, bool>{};

    for (final e in _elements) {
      if (e.id == null) continue;
      final owner = _so(e.id!);
      elementOwners.add(owner);
      final domId = e.attrs['id']?.trim();
      if (domId != null && domId.isNotEmpty) {
        targetDomIdByOwner[owner] = domId;
        for (var p = e.parent; p != null; p = p.parent) {
          if (p.id != null) {
            targetWithinDomIdsByOwner.putIfAbsent(_so(p.id!), () => <String>{}).add(domId);
          }
        }
      }
      if (e.tag == 'input' || e.tag == 'textarea') {
        if (e.tag == 'input') {
          ownerInitialChecked[owner] = e.control?['checked'] == true || e.attrs.containsKey('checked');
        }
        final placeholder = e.attrs['placeholder'] ?? '';
        if (placeholder.isNotEmpty) {
          final initialText = e.tag == 'textarea'
              ? e.kids.whereType<Run>().map((r) => r.text).join()
              : (e.attrs['value'] ?? '');
          ownerInitialPlaceholderShown[owner] = initialText.isEmpty;
        }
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
    final repeatedDefs = _repeatedDefinitions();
    _lowerDefSelfContainedToggles(motionByEl, repeatedDefs);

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
    // Extracting a subtree can separate a checkbox writer from its owner.
    // Propagate that edge through exactly the same calls as its ambient read.
    final checkedWriters = <_Def>{};
    final directFreeAtoms = <_Def, Set<String>>{};
    final freeChildCalls = <_Def, Set<_Def>>{};
    final ownedChildCalls = <(_Def, Set<String>)>[];
    final directScopedSignals = <_Def, Set<String>>{};
    final freeToggleChildCalls = <_Def, Set<_Def>>{};
    final freeGroupChildCalls = <_Def, Set<_Def>>{};
    final ownedScopedCalls = <(_Def, Set<String>)>[];

    const localToggleAtoms = {'checked', 'open', 'aria-expanded', 'aria-selected'};
    Set<String> ambientPredicates(Call c) => <String>{
      // A toggle may be in a sibling or an extracted child. Forward the
      // predicates a child reads to its nearest owner, where the write scan
      // can resolve a notifier or prove that the state is inactive.
      ...localToggleAtoms,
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
        for (final c in ParsedStateKey.parse(key).owners) {
          if (c.local && !insideOwner) {
            ownDirect?.addAll(c.pseudos.where((p) => !p.isTarget).map((p) => p.name));
          } else if (c.owner == '~toggle' && !insideToggle) {
            ownScoped?.add('~toggleRead');
          } else if (c.owner == '~group' && !insideGroup) {
            ownScoped?.add('~groupRead');
          }
        }
      }

      void go(X x, Set<String>? activeOwnerAtoms, bool insideToggle, bool insideGroup) {
        if (defSubst.containsKey(x)) return;
        final insideOwner = activeOwnerAtoms != null;
        final mask = (insideOwner ? 1 : 0) | (insideToggle ? 2 : 0) | (insideGroup ? 4 : 0);
        if (!(seen[x] ??= <int>{}).add(mask)) return;
        switch (x) {
          case Call c when c.name == 'StateOwner':
            final inner = c.named['child'] ?? (c.named['builder'] is Fn ? (c.named['builder']! as Fn).body : null);
            if (c.named.containsKey('localToggle')) {
              if (inner != null) go(inner, activeOwnerAtoms, true, insideGroup);
            } else if (c.named.containsKey('localGroup')) {
              if (inner != null) go(inner, activeOwnerAtoms, insideToggle, true);
            } else {
              final nextAtoms = ambientPredicates(c);
              if (inner != null) go(inner, nextAtoms, insideToggle, insideGroup);
            }
          case Call c when c.name == 'StateToggle':
            void scanScopedToggle(X? toggleX) {
              if (toggleX is Sel) {
                scanScopedToggle(toggleX.on);
                scanScopedToggle(toggleX.off);
              } else if (toggleX is Lit && toggleX.code.length >= 2 && toggleX.code.startsWith("'")) {
                final raw = toggleX.code.substring(1, toggleX.code.length - 1);
                if (!insideOwner && curDef != null && raw == ':checked') {
                  ownDirect!.add('checked');
                  checkedWriters.add(curDef);
                }
                if (raw.startsWith('~toggle:') && !insideToggle) {
                  ownScoped?.add('~toggleWrite');
                  // What it tells its listener is the state it had, turned.
                  if (_changeListener(c.named['onChanged'], defSubst) != null) ownScoped?.add('~toggleRead');
                }
                if (raw.startsWith('~group:') && !insideGroup) ownScoped?.add('~groupWrite');
              }
            }
            scanScopedToggle(c.named['toggle']);
            c.forEachChild((child) => go(child, activeOwnerAtoms, insideToggle, insideGroup));
          case Call c when c.stateMap != null:
            for (final k in (c.pos.last as MapX).keys) {
              recordFreeKey(k, c.name == 'context.stateOf' ? true : insideOwner, insideToggle, insideGroup);
            }
            c.forEachChild((child) => go(child, activeOwnerAtoms, insideToggle, insideGroup));
          case Call c when c is! Sel:
            if (defByName[c.name] case final callee?) {
              if (insideOwner) {
                ownedChildCalls.add((callee, activeOwnerAtoms));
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
            c.forEachChild((child) => go(child, activeOwnerAtoms, insideToggle, insideGroup));
          case Cond c:
            for (final stateKey in stateTests(c.test)) {
              recordFreeKey(stateKey, insideOwner, insideToggle, insideGroup);
            }
            c.forEachChild((child) => go(child, activeOwnerAtoms, insideToggle, insideGroup));
          default:
            x.forEachChild((child) => go(child, activeOwnerAtoms, insideToggle, insideGroup));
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
          if (checkedWriters.contains(child) && checkedWriters.add(d)) changedFree = true;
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
        final idRx = RegExp(r'\b[A-Za-z_][A-Za-z0-9_]*\b');
        void scanCode(String s) {
          for (final m in idRx.allMatches(s)) {
            staticReserved.add(m[0]!);
          }
        }

        walkTree(root, (x) {
          if (defSubst.containsKey(x)) return false;
          switch (x) {
            case Call c when c is! Sel:
              scanCode(c.name);
            case Fn f:
              scanCode(f.params);
            case Then t:
              scanCode(t.suffix);
            case Cond c:
              staticReserved.addAll(c.testExpr.referencedParams);
              scanCode(c.test);
            case ForX f:
              final b = f.countExpr != null ? f.binder : (f.count != null ? 'i' : f.binder);
              if (b.isNotEmpty) staticReserved.add(b);
              if (f.indexBinder case final ib? when ib.isNotEmpty) staticReserved.add(ib);
              if (f.countExpr != null) scanCode(f.countExpr!);
            case Lit l:
              scanCode(l.code);
            case Param p:
              scanCode(p.name);
            default:
          }
          return true;
        });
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
            case Call c when c is! Sel:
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
            case Fn f when f.binders.contains(oldId):
              return memo[f] = f;
            case Then t:
              final nt = visit(t.target);
              final ns = isIndexed ? t.suffix : renameDartSuffix(t.suffix, oldId, newId);
              return memo[t] = identical(nt, t.target) && ns == t.suffix ? t : Then(nt, ns);
            case Cond c:
              final test = c.testExpr.renameParams({oldId: newId});
              return memo[c] = c.withParts(test, visit(c.item), disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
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
            default:
              return memo[x] = x.mapChildren(visit);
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
          if (x is! ForX) return x.mapChildren((child) => visit(child, active));
          final f = x;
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
            walkTree(f.body, (node) {
              if (node is Call && node is! Sel) {
                for (final m in identRx.allMatches(node.name)) {
                  bodyCalleeWords.add(m[0]!);
                }
              }
              return true;
            });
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
            case Call c when c.name == 'StateOwner':
              if (c.named['id'] case final Lit idLit when idLit.code.length >= 2 && idLit.code.startsWith("'")) {
                recordWriteOwner(idLit.code.substring(1, idLit.code.length - 1));
              }
              c.forEachChild(walk);
            case Call c when c.name == 'StateToggle':
              if (c.named['toggle'] case final Lit tLit when tLit.code.length >= 2 && tLit.code.startsWith("'")) {
                final raw = tLit.code.substring(1, tLit.code.length - 1);
                if (StateClause.parse(raw) case OwnerClause(owner: final name?)) {
                  recordWriteOwner(name);
                }
              }
              c.forEachChild(walk);
            case Call c when c.name == 'CssStates.activate' && c.pos.length >= 2 && c.pos[1] is Lit:
              final lit = (c.pos[1] as Lit).code;
              if (lit.length >= 2 && lit.startsWith("'")) {
                final raw = lit.substring(1, lit.length - 1);
                if (!raw.endsWith(':target')) {
                  if (StateClause.parse(raw) case OwnerClause(owner: final name?)) {
                    recordWriteOwner(name);
                  }
                }
              }
            case Call c when c.name == 'CssStates.setOwnerState' && c.pos.length >= 3 && c.pos[1] is Lit:
              final oLit = (c.pos[1] as Lit).code;
              if (oLit.length >= 2 && oLit.startsWith("'")) {
                recordWriteOwner(oLit.substring(1, oLit.length - 1));
              }
            case ForX f:
              if (f.data != null) walk(f.data!);
              stack.add(f);
              try {
                walk(f.body);
              } finally {
                stack.removeLast();
              }
            default:
              x.forEachChild(walk);
          }
        }

        walk(root);
      }

      if (_tree != null) collectForXWrites(_tree!, const {});
      for (final d in _defs) {
        collectForXWrites(d.body, d.subst);
      }

      if (allLoopWrittenOwners.isNotEmpty) {
        Set<String> condTestOwners(String test) => {
          for (final k in stateTests(test)) ...ParsedStateKey.parse(k).names,
        };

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

        X rewriteConds(X root, Map<X, X> subst) => rewriteTree(
          root,
          (_) => null,
          protected: subst.keys.toSet(),
          onCopyRef: _inheritRefOrigin,
          after: (before, node) {
            if (before is ForX && node is ForX && !identical(before, node)) {
              if (forXWritesOwners[before] case final owners?) forXWritesOwners[node] = owners;
            }
            if (node is! Cond || subst.containsKey(node.item)) return node;
            final tOwners = condTestOwners(node.test);
            if (!tOwners.any(allLoopWrittenOwners.contains)) return node;
            final item = node.item;
            if (item is ForX && (forXWritesOwners[item] ?? const <String>{}).any(tOwners.contains)) {
              return pushCondIntoForX(node.test, tOwners, item, node.disjointTags);
            }
            if (item is Cond &&
                item.item is ForX &&
                !subst.containsKey(item.item) &&
                (forXWritesOwners[item.item as ForX] ?? const <String>{}).any(tOwners.contains)) {
              return pushCondIntoForX(
                Emitter._andBool(node.test, item.test),
                tOwners,
                item.item as ForX,
                Cond.mergeTags(node.disjointTags, item.disjointTags),
              );
            }
            return node;
          },
        );

        _rewriteCode((root, d, _) => rewriteConds(root, d?.subst ?? const {}));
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
    final dynamicOwners = <(String, String)>{}; // owners accessed via `_Def.owners` parameter
    final slotUsageInRoot = <String>{};
    final slotUsageInDefs = <String>{};
    final ownerDefs = <String, Set<_Def?>>{};
    final atomDefs = <(String, String), Set<_Def?>>{};
    final ownerInLoop = <String>{};
    final ownerCallsByOwner = <String, Set<Call>>{};
    final ownerUses = <String, Set<X>>{}; // the nodes that read or write a state of the owner
    final ownerWriteLoops = <String, Set<ForX>>{}; // the innermost loop round each write in one
    final ownerWriteLoopPaths = <String, Map<String, List<({String binder, bool isInt})>>>{};
    final ownerReadLoopPaths = <String, Map<String, List<({String binder, bool isInt})>>>{};
    final ownerUnkeyableWritePath = <String>{};
    final ownerUnkeyableReadPath = <String>{};
    final loopBinders = <String>{};
    final activeLoopStack = <ForX>[];
    final loopIds = Map<ForX, int>.identity();
    final defsWithKeyframes = <_Def>{};
    final defOwnerReadAtoms = <(_Def, String), Set<String>>{};
    final defOwnerWrittenAtoms = <(_Def, String), Set<String>>{};
    // By owner of a scoped toggle or group, whether it stands for several
    // instances of one body, or is part of several bodies.
    final scopedToggleCalls = Map<Call, ({_Def? curDef, bool repeated, X initX})>.identity();
    final scopedGroupCalls = Map<Call, ({_Def? curDef, bool repeated, int initIdx})>.identity();

    final groupSlotsByOwner = <String>{};
    final groupSlotByKey = <(String, String), ({String group, int index})>{};
    final groupInitIdx = <String, int>{};
    final groupToggleOff = <String, bool>{};
    for (final entry in _stateGroups.entries) {
      final slots = parseStateSlots(entry.value);
      if (slots == null) continue;
      groupInitIdx[entry.key] = slots.indexWhere((s) => s.pseudo.negated);
      groupToggleOff[entry.key] = entry.key.startsWith('details');
      for (final (i, slot) in slots.indexed) {
        groupSlotByKey[(slot.owner, slot.pseudo.source)] = (group: entry.key, index: i);
        groupSlotsByOwner.add(slot.owner);
      }
    }

    ({String group, int index})? groupFor(String owner, PseudoClause pseudo) =>
        groupSlotByKey[(owner, pseudo.source)] ??
        groupSlotByKey[(owner, pseudo.negated ? pseudo.name : 'not(:${pseudo.name})')];

    void recordOwnerScope(String owner, X use, {required bool isWrite}) {
      ownerUses.putIfAbsent(owner, Set<X>.identity).add(use);
      if (isWrite && activeLoopStack.isNotEmpty) {
        ownerWriteLoops.putIfAbsent(owner, Set<ForX>.identity).add(activeLoopStack.last);
      }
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
    }

    void recordAtom(
      String owner,
      Iterable<PseudoClause> pseudos, {
      required X use,
      required _Def? curDef,
      required bool inLoop,
      required Map<String, String> defOwners,
    }) {
      if (owner == 'scheme' || owner.isEmpty || owner == '~toggle' || owner == '~group') return;
      final inDef = curDef != null;
      ownerDefs.putIfAbsent(owner, () => <_Def?>{}).add(curDef);
      if (inLoop) ownerInLoop.add(owner);
      recordOwnerScope(owner, use, isWrite: false);
      for (final pseudo in pseudos) {
        if (pseudo.isTarget) {
          _usesTargetFragment = true;
          continue;
        }
        final base = pseudo.name;
        atomDefs.putIfAbsent((owner, base), () => <_Def?>{}).add(curDef);
        final gHit = groupFor(owner, pseudo);
        if (gHit != null) {
          usedGroupNames.add(gHit.group);
          if (defOwners.containsKey(owner)) dynamicGroupNames.add(gHit.group);
          (inDef ? slotUsageInDefs : slotUsageInRoot).add('g:${gHit.group}');
          continue;
        }
        if (defOwners.containsKey(owner)) {
          dynamicOwners.add((owner, base));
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
      required X use,
      required _Def? curDef,
      required bool inLoop,
      required Map<String, String> defOwners,
    }) {
      for (final c in ParsedStateKey.parse(key).owners) {
        final owner = c.owner ?? curOwner;
        if (owner != null) {
          recordAtom(owner, c.pseudos, use: use, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
        }
      }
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

    String applyRenamesToKey(String key, Map<String, String> ren) =>
        ren.isEmpty ? key : ParsedStateKey.parse(key).rename((name) => ren[name]);

    void scanTree(X root, {required _Def? curDef, required Map<String, String> defOwners, required Map<X, X> defSubst}) {
      final inDef = curDef != null;
      final seen = Map<X, Set<(String?, String, String)>>.identity();
      void markWrite(X use, String owner, String atom, bool inLoop) {
        if (owner == 'scheme' || owner == 'media' || owner.isEmpty) return;
        ownerDefs.putIfAbsent(owner, () => <_Def?>{}).add(curDef);
        atomDefs.putIfAbsent((owner, atom), () => <_Def?>{}).add(curDef);
        if (inLoop) ownerInLoop.add(owner);
        recordOwnerScope(owner, use, isWrite: true);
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
        // A use is recorded once under each set of loops it stands in.
        final loops = [for (final loop in activeLoopStack) loopIds.putIfAbsent(loop, () => loopIds.length)].join('/');
        if (!(seen[x] ??= {}).add((curOwner, loops, renSig))) return;
        switch (x) {
          case Sel s:
            walk(s.flag, curOwner, inLoop: inLoop, renames: renames);
            walk(s.on, curOwner, inLoop: inLoop, renames: pushSelRenames(renames, s, true));
            walk(s.off, curOwner, inLoop: inLoop, renames: pushSelRenames(renames, s, false));
          case Call c when c.name == 'context.keyframes':
            if (curDef != null) defsWithKeyframes.add(curDef);
            c.forEachChild((child) => walk(child, curOwner, inLoop: inLoop, renames: renames));
          case Call c when c.name == 'StateOwner':
            final inner = c.named['child'] ?? (c.named['builder'] is Fn ? (c.named['builder']! as Fn).body : null);
            if (c.named['localToggle'] case final initX?) {
              final repeated = switch (scopedToggleCalls[c]) {
                final prev? => inLoop || prev.repeated || !identical(prev.curDef, curDef),
                null => inLoop,
              };
              scopedToggleCalls[c] = (curDef: curDef, repeated: repeated, initX: initX);
              if (inner != null) walk(inner, curOwner, inLoop: inLoop, renames: renames);
            } else if (c.named['localGroup'] case final Lit gSpec) {
              final raw = quotedStateText(gSpec) ?? gSpec.code;
              final initIdx = int.tryParse(raw.split(':').last) ?? -1;
              final repeated = switch (scopedGroupCalls[c]) {
                final prev? => inLoop || prev.repeated || !identical(prev.curDef, curDef),
                null => inLoop,
              };
              scopedGroupCalls[c] = (curDef: curDef, repeated: repeated, initIdx: initIdx);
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
              if (c.named['hover'] != null) markWrite(c, owner, 'hover', inLoop);
              if (c.named['press'] != null) markWrite(c, owner, 'active', inLoop);
              if (c.named['focus'] != null) {
                markWrite(c, owner, 'focus', inLoop);
                markWrite(c, owner, 'focus-visible', inLoop);
              }
              if (c.named['within'] != null) markWrite(c, owner, 'focus-within', inLoop);
              if (inner != null) walk(inner, owner, inLoop: inLoop, renames: renames);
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
                recordKey(raw, curOwner, use: x, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
                for (final c in ParsedStateKey.parse(raw).owners) {
                  final name = c.owner ?? curOwner;
                  if (name != null) {
                    for (final a in c.pseudos) {
                      markWrite(x, name, a.name, inLoop);
                    }
                  }
                }
              }
            }
            scanToggleExpr(c.named['toggle'], renames);
            c.forEachChild((child) => walk(child, curOwner, inLoop: inLoop, renames: renames));
          case Call c when c.name == 'CssStates.activate' && c.pos.length >= 2 && c.pos[1] is Lit:
            final lit = (c.pos[1] as Lit).code;
            if (lit.length >= 2 && lit.startsWith("'")) {
              final raw = applyRenamesToKey(lit.substring(1, lit.length - 1), renames);
              if (!raw.endsWith(':target')) {
                recordKey(raw, curOwner, use: x, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
                for (final c in ParsedStateKey.parse(raw).owners) {
                  if (c.owner case final name?) {
                    for (final a in c.pseudos) {
                      markWrite(x, name, a.name, inLoop);
                    }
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
              markWrite(x, o, PseudoClause(a).name, inLoop);
            }
          case Call c when c.stateMap != null:
            final rawHolder = c.stateHolder;
            final holder = rawHolder == null ? curOwner : (renames[rawHolder] ?? rawHolder);
            final map = c.pos.last as MapX;
            for (final k in map.keys) {
              recordKey(
                applyRenamesToKey(k, renames),
                holder,
                use: x,
                curDef: curDef,
                inLoop: inLoop,
                defOwners: defOwners,
              );
            }
            c.forEachChild((child) => walk(child, curOwner, inLoop: inLoop, renames: renames));
          case Call c:
            if (curOwner != null) {
              if (defByName[c.name] case final callee?) {
                for (final a in activeAmbientAtoms[callee] ?? const <String>{}) {
                  if (a == 'checked' && checkedWriters.contains(callee)) markWrite(x, curOwner, a, inLoop);
                  recordAtom(curOwner, [PseudoClause(a)], use: x, curDef: curDef, inLoop: inLoop, defOwners: defOwners);
                }
              }
            }
            c.forEachChild((child) => walk(child, curOwner, inLoop: inLoop, renames: renames));
          case Cond c:
            for (final stateKey in stateTests(c.test)) {
              recordKey(
                applyRenamesToKey(stateKey, renames),
                curOwner,
                use: x,
                curDef: curDef,
                inLoop: inLoop,
                defOwners: defOwners,
              );
            }
            c.forEachChild((child) => walk(child, curOwner, inLoop: inLoop, renames: renames));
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
          default:
            x.forEachChild((child) => walk(child, curOwner, inLoop: inLoop, renames: renames));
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
    // Intern the lexical path so discovery and rewriting agree even when
    // separate traversals encounter a shared call in a different order.
    final scopes = <(int, X), int>{};
    int scopeOf(int parent, X edge) => scopes.putIfAbsent((parent, edge), () => scopes.length + 1);
    int branchScope(int parent, Sel s, bool on) =>
        s.renames.isNotEmpty && s.otherOn == on ? scopeOf(parent, s) : parent;
    final sites = <_Def, List<_StateCallSite>>{};
    final bindings = <_StateCallSite, ({Map<String, String> renames, Map<String, ForX> loops})>{};
    String? argumentCode(X? arg) => switch (arg) {
      Param p => p.name,
      Lit l => l.code,
      _ => null,
    };
    final passedOwnersByDefParam = <(_Def, String), Set<String>>{};
    final forwardedEdges = <((_Def, String), (_Def, String))>[];
    if (defOwnerWrittenAtoms.isNotEmpty || _defs.any((d) => d.owners.isNotEmpty)) {
      void scanPassed(X root, _Def? callerDef, Map<X, X> subst) {
        final seen = <(X, int)>{};
        final callerStringParams = callerDef == null
            ? const <String>{}
            : {
                for (final p in callerDef.params)
                  if (p.$2 == 'String') p.$1,
              };
        List<X>? items(ForX? loop) => switch (loop?.data) {
          Lit(:final code) => dataByName[code]?.items,
          TypedListX(:final items) => items,
          _ => null,
        };
        void go(X x, Map<String, ForX> activeLoops, Map<String, String> renames, int scope) {
          if (subst.containsKey(x) || !seen.add((x, scope))) return;
          void child(X node) => go(node, activeLoops, renames, scope);
          switch (x) {
            case ForX f:
              if (f.data case final data?) child(data);
              final loops = {...activeLoops}..removeWhere((k, _) => f.binders.contains(k));
              if (f.binder.isNotEmpty) loops[f.binder] = f;
              go(f.body, loops, renames, scopeOf(scope, f));
            case Sel s:
              child(s.flag);
              go(s.on, activeLoops, pushSelRenames(renames, s, true), branchScope(scope, s, true));
              go(s.off, activeLoops, pushSelRenames(renames, s, false), branchScope(scope, s, false));
            case Call c:
              if (defByName[c.name] case final callee? when callee.params.isNotEmpty) {
                final site = (call: c, caller: callerDef, scope: scope);
                (sites[callee] ??= []).add(site);
                bindings[site] = (renames: renames, loops: activeLoops);
                for (final p in callee.params) {
                  if (p.$2 != 'String') continue;
                  final pName = p.$1;
                  final rawArg = c.named[pName];
                  if (rawArg == null) continue;
                  final arg = subst[rawArg] ?? rawArg;
                  final out = passedOwnersByDefParam.putIfAbsent((callee, pName), () => <String>{});
                  void addOwner(X value) {
                    if (quotedStateText(value) case final name?) out.add(renames[name] ?? name);
                  }

                  final ref = argumentCode(arg);
                  if (quotedStateText(arg) case final name?) {
                    final owner = renames[name] ?? name;
                    final forwarded = callerDef?.owners[owner];
                    if (callerDef != null && forwarded != null) {
                      forwardedEdges.add(((callerDef, forwarded), (callee, pName)));
                    } else {
                      out.add(owner);
                    }
                  } else if (ref != null && activeLoops.containsKey(ref)) {
                    items(activeLoops[ref])?.forEach(addOwner);
                  } else if (ref != null && ref.contains('.')) {
                    final dot = ref.indexOf('.');
                    final field = ref.substring(dot + 1);
                    for (final row in items(activeLoops[ref.substring(0, dot)]) ?? const <X>[]) {
                      if (row is! RecordX) continue;
                      for (final (key, value) in row.fields) {
                        if (key == field) addOwner(value);
                      }
                    }
                  } else if (callerDef != null && ref != null && callerStringParams.contains(ref)) {
                    forwardedEdges.add(((callerDef, ref), (callee, pName)));
                  }
                }
              }
              c.forEachChild(child);
            default:
              x.forEachChild(child);
          }
        }

        go(root, const {}, const {}, 0);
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
            dynamicOwners.add((repOwner, atom));
            slotUsageInDefs.add('__dyn__');
          }
        }
      }
    }

    // What a call passes, once the owners it names are settled. The calls
    // stay as they are until their lowering writes this ([lowerStates]).
    final stagedArgs = <_StateCallSite, Map<String, X>>{};
    Map<String, X> argsOf(_StateCallSite site) => stagedArgs[site] ?? site.call.named;
    Map<String, X> editArgs(_StateCallSite site) => stagedArgs[site] ??= {...site.call.named};

    // 6b and 6c use the same owner resolution for every lexical call site.
    X? argument(_StateCallSite site, String name) {
      final raw = argsOf(site)[name];
      if (raw == null) return null;
      final arg = site.caller?.subst[raw] ?? raw;
      final owner = quotedStateText(arg);
      final renamed = bindings[site]!.renames[owner];
      if (renamed != null) return Lit.string(renamed);
      return arg;
    }

    // 6b. Keep purely local hover/press/focus and self-contained per-instance
    //     toggle states as local fields on their owning `_Def` StatefulWidget
    //     instead of bloating the screen-wide `_StateController` or `.flag()`.
    const localPointerAtoms = {'hover', 'active', 'focus', 'focus-visible', 'focus-within'};
    const allLocalizableAtoms = {...localPointerAtoms, ...localToggleAtoms};
    final localDefField = <(_Def, String, String), String>{};
    // By list, field of the owner's name and atom: the field of the rows that
    // says how the owner starts.
    final rowStarts = <(String, String, String), String>{};
    RegExp stringField(String field) => RegExp('\\bString\\s+${RegExp.escape(field)}\\b');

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
        // The calls of [d], by what each passes for the owner: its name, a
        // parameter of the caller, a row of a loop or a field of one.
        final directCalls = <_StateCallSite, String>{};
        final forwardedCalls = <_StateCallSite>{};
        final loopDirectCalls = <_StateCallSite, (ForX, _DataDecl, Map<X, X>)>{};
        final loopRecordCalls = <_StateCallSite, (ForX, _DataDecl, String)>{};
        var callsOk = true;

        void collectCall(_StateCallSite c) {
          final callerDef = c.caller;
          final subst = callerDef?.subst ?? const <X, X>{};
          final activeLoops = <String, (ForX, _DataDecl)>{
            for (final MapEntry(key: name, value: loop) in bindings[c]!.loops.entries)
              if (loop.data case Lit(:final code))
                if (dataByName[code] case final data?) name: (loop, data),
          };
          final arg = argument(c, paramName);
          final argExpr = argumentCode(arg);
          final owner = quotedStateText(arg);
          final forwarded = owner == null ? argExpr : callerDef?.owners[owner];
          if (callerDef != null &&
              forwarded != null &&
              !bindings[c]!.loops.containsKey(forwarded) &&
              callerDef.params.contains((forwarded, 'String'))) {
            final passed = passedOwnersByDefParam[(callerDef, forwarded)];
            if (passed == null || passed.isEmpty) {
              callsOk = false;
            } else {
              concreteOwners.addAll(passed);
              forwardedCalls.add(c);
            }
          } else if (owner != null) {
            concreteOwners.add(owner);
            directCalls[c] = owner;
          } else if (argExpr != null && activeLoops.containsKey(argExpr)) {
            final (fx, dd) = activeLoops[argExpr]!;
            final names = dd.items.map(quotedStateText).nonNulls.toList();
            if (dd.elementType == 'String' && names.length == dd.items.length) {
              concreteOwners.addAll(names);
              loopDirectCalls[c] = (fx, dd, subst);
            } else {
              callsOk = false;
            }
          } else if (argExpr != null && argExpr.contains('.')) {
            final dot = argExpr.indexOf('.');
            final binder = argExpr.substring(0, dot);
            final field = argExpr.substring(dot + 1);
            if (activeLoops[binder] case (final fx, final dd)) {
              var okRec = dd.items.isNotEmpty && stringField(field).hasMatch(dd.elementType);
              for (final item in dd.items) {
                if (item is! RecordX) {
                  okRec = false;
                  break;
                }
                final match = item.fields.where((f) => f.$1 == field).firstOrNull;
                final name = quotedStateText(match?.$2);
                if (name == null) {
                  okRec = false;
                  break;
                }
                concreteOwners.add(name);
              }
              if (okRec) {
                loopRecordCalls[c] = (fx, dd, field);
              } else {
                callsOk = false;
              }
            } else {
              callsOk = false;
            }
          } else {
            callsOk = false;
          }
        }

        for (final site in sites[d] ?? const <_StateCallSite>[]) {
          collectCall(site);
          if (!callsOk) break;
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
            if (!isPtr && groupSlotsByOwner.contains(o)) {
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
            groupSlotsByOwner.contains(repOwner) ||
            concreteOwners.any(groupSlotsByOwner.contains) ||
            forwardedEdges.any((edge) => identical(edge.$1.$1, d) && edge.$1.$2 == paramName) ||
            readA.any((a) => !locAtoms.contains(a)) ||
            writeA.any((a) => !locAtoms.contains(a) && (!localPointerAtoms.contains(a) || dynamicOwners.contains((repOwner, a))));

        // Where a row is the owner's name and nothing more, it can say how the
        // item starts instead, if this is all it is read for.
        if (needsInitParam && loopDirectCalls.isNotEmpty) {
          bool readsRow(ForX fx, Map<X, X> subst) {
            final direct = {
              for (final MapEntry(key: site, :value) in loopDirectCalls.entries)
                if (identical(value.$1, fx) && identical(value.$3, subst)) site.call,
            };
            return _readsCode(
              fx.body,
              RegExp('\\b${RegExp.escape(fx.binder)}\\b').hasMatch,
              shadow: fx.binder,
              subst: subst,
              argsOf: (c) => direct.contains(c) ? ({...c.named}..remove(paramName)) : c.named,
            );
          }

          final rows = {for (final (_, dd, _) in loopDirectCalls.values) dd};
          final loops = Set<ForX>.identity();
          for (final (root, _) in _codeRoots) {
            walkTree(root, (x) {
              if (x case ForX(data: Lit(:final code)) when rows.contains(dataByName[code])) loops.add(x);
              return true;
            });
          }
          if (stillNeedsParam ||
              loops.length != rows.length ||
              loopDirectCalls.values.any((use) => readsRow(use.$1, use.$3))) {
            continue;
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
          final field = _claimStateField(d, atom);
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
          dynamicOwners.remove((repOwner, atom));
        }
        final at = d.params.indexWhere((p) => p.$1 == paramName);
        if (!stillNeedsParam) {
          dynamicOwners.removeWhere((k) => k.$1 == repOwner);
          d.owners.remove(repOwner);
          d.subst.removeWhere((_, v) => v is Param && v.name == paramName);
          d.params.removeAt(at);
          for (final c in [...directCalls.keys, ...forwardedCalls, ...loopDirectCalls.keys, ...loopRecordCalls.keys]) {
            editArgs(c).remove(paramName);
          }
        }
        if (initParamName case final init?) {
          d.params.insert(stillNeedsParam ? d.params.length : at, (init, 'bool'));
          Lit startOf(String owner) => Lit('${initValOf(owner, effToggle!)}');
          directCalls.forEach((c, owner) => editArgs(c)[init] = startOf(owner));
          loopDirectCalls.forEach((c, use) => editArgs(c)[init] = Param(use.$1.binder));
          for (final list in {for (final (_, dd, _) in loopDirectCalls.values) dd.name}) {
            final dd = dataByName[list]!;
            dataByName[list] = _replaceRows(
              dd,
              elementType: 'bool',
              columns: [(init, 'bool', init)],
              rows: [for (final row in dd.items) startOf(quotedStateText(row)!)],
            );
          }
          for (final MapEntry(key: c, value: (fx, _DataDecl(name: list), field)) in loopRecordCalls.entries) {
            // Beside the owner's name, which goes once nothing reads it (8b).
            final start = rowStarts.putIfAbsent((list, field, effToggle!), () {
              final dd = dataByName[list]!;
              final names = {for (final (name, _) in (dd.items.first as RecordX).fields) name};
              var name = init;
              for (var n = 2; names.contains(name); n++) {
                name = '$init$n';
              }
              dataByName[list] = _replaceRows(
                dd,
                elementType: dd.elementType.replaceFirstMapped(stringField(field), (m) => '${m[0]}, bool $name'),
                columns: [
                  for (final column in dd.params) ...[column, if (column.$1 == field) (name, 'bool', name)],
                ],
                rows: [
                  for (final row in dd.items)
                    RecordX([
                      for (final (key, value) in (row as RecordX).fields) ...[
                        (key, value),
                        if (key == field) (name, startOf(quotedStateText(value)!)),
                      ],
                    ]),
                ],
              );
              return name;
            });
            editArgs(c)[init] = Param('${fx.binder}.$start');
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
        final (owner, base) = k;
        if (!localPointerAtoms.contains(base)) return false;
        final users = [
          for (final d in _defs)
            if (d.owners.containsKey(owner) && (defOwnerReadAtoms[(d, owner)]?.contains(base) ?? false)) d,
        ];
        return users.isNotEmpty && users.every((d) => deadDynamicPointerKeys.contains((d, owner, base)));
      });
    }

    // 6b.2: Non-parameterized self-contained hover/press/focus/toggle states inside a single `_Def`.
    // An anonymous `StateOwner` (synthesized in `synthOwners`) is already per-instance scoped,
    // whereas a concrete named DOM owner inside a repeated `_Def` is shared across instances.
    final anonymousOwners = synthOwners.values.toSet();
    for (final key in readBoolKeys.toList()) {
      if (!writtenBoolKeys.contains(key)) continue;
      final (owner, baseAtom) = key;
      if (!allLocalizableAtoms.contains(baseAtom)) continue;
      if (groupSlotsByOwner.contains(owner) || ownerInLoop.contains(owner)) continue;
      final defs = ownerDefs[owner];
      if (defs == null || defs.length != 1 || defs.single == null) continue;
      final d = defs.single!;
      if (d.owners.containsKey(owner) ||
          !canPromoteDef(d) ||
          localToggleAtoms.contains(baseAtom) && !anonymousOwners.contains(owner) && repeatedDefs.contains(d)) {
        continue;
      }
      final field = _claimStateField(d, baseAtom);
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
    final boolSetSlots = <(String, String), _BoolSetSlot>{};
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

    final instanceNotifiers = Map<X, List<_InstanceNotifier>>.identity();
    final localToggleBinding = Map<Call, ({bool isLocal, bool isLoopLocal, String field})>.identity();
    final localGroupBinding = Map<Call, ({bool isLocal, bool isLoopLocal, String field, int initInt})>.identity();

    for (final e in scopedToggleCalls.entries) {
      final c = e.key;
      final info = e.value;
      final d = info.curDef;
      final initBool = info.initX is Lit && (info.initX as Lit).code == 'true';
      if (d != null && !info.repeated && canPromoteDef(d)) {
        final field = _claimStateField(d, 'checked');
        final mapped = d.subst[info.initX];
        if (mapped is Param) {
          d.localDisclosures.add(_LocalDisclosureSlot(field, 'widget.${mapped.name}', isLate: true));
        } else {
          final initCode = initBool ? 'true' : 'false';
          d.localDisclosures.add(_LocalDisclosureSlot(field, initCode));
        }
        localToggleBinding[c] = (isLocal: true, isLoopLocal: false, field: field);
      } else if (info.repeated) {
        final field = localLoopVarNames.claim('itemChecked');
        localToggleBinding[c] = (isLocal: false, isLoopLocal: true, field: field);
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
        localToggleBinding[c] = (isLocal: false, isLoopLocal: false, field: field);
      }
    }

    for (final e in scopedGroupCalls.entries) {
      final c = e.key;
      final info = e.value;
      final d = info.curDef;
      if (d != null && !info.repeated && canPromoteDef(d)) {
        final field = _claimStateField(d, 'aria-selected');
        d.localGroups.add(_LocalGroupSlot(field, info.initIdx));
        localGroupBinding[c] = (isLocal: true, isLoopLocal: false, field: field, initInt: info.initIdx);
      } else if (info.repeated) {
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

    final defNames = {for (final d in _defs) d.name};

    /// Whether a builder can stand for [x], a child of another widget.
    bool buildsWidget(X x) => switch (x) {
      Ref r => buildsWidget(r.call ?? r.body),
      Named n => buildsWidget(n.inner),
      Sel s => buildsWidget(s.on) && buildsWidget(s.off),
      Call c when c.stateMap != null => buildsWidget(c.pos[c.pos.length - 2]) && c.stateMap!.items.every(buildsWidget),
      Call c => _isWrapSafeWidget(c, defNames),
      _ => false,
    };

    /// The outermost widget of an item of [loop] that can hold a notifier for
    /// the owner that [uses] read and write. What only passes a child on is
    /// left out, unless it is a use itself.
    X? instanceRoot(ForX loop, Set<X> uses) {
      var x = loop.body;
      while (true) {
        switch (x) {
          case Ref r:
            x = r.call ?? r.body;
          case Named n:
            x = n.inner;
          case Cond c when !uses.contains(c):
            x = c.item;
          case Call c when !uses.contains(c) && const {'StateOwner', 'StateToggle', 'HtmlLink'}.contains(c.name):
            final child = c.named['child'];
            if (child == null) return null;
            x = child;
          case Call c when buildsWidget(c):
            return c;
          case Call(named: {'child': final child}):
            x = child;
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
      final writeLoops = ownerWriteLoops[owner];
      if (writeLoops == null) continue;
      if (groupSlotsByOwner.contains(owner)) continue;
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
        'placeholder-shown' => ownerInitialPlaceholderShown[owner] ?? true,
        _ => false,
      };
      // Each instance has a state of its own where the nodes that hold it have
      // every use below them, in whatever order the loops and the uses outside
      // of them come.
      final uses = ownerUses[owner]!;
      final scope = singleDef?.body ?? _tree!;
      bool holdUses(Set<X> holders) => holders.isNotEmpty && !anyInTree(scope, uses.contains, skip: holders.contains);
      final calls = Set<X>.identity()..addAll(ownerCallsByOwner[owner] ?? const {});
      final roots = [for (final loop in writeLoops) instanceRoot(loop, uses)];
      final holders = holdUses(calls)
          ? calls
          : roots.contains(null)
          ? null
          : (Set<X>.identity()..addAll(roots.nonNulls));
      if (holders != null && holdUses(holders)) {
        for (final holder in holders) {
          (instanceNotifiers[holder] ??= []).add((
            owner: owner,
            atom: baseAtom,
            varName: localLoopVarNames.claim(loopLocalVarBase(owner, baseAtom)),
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
      final firstOwner = parseStateSlots(_stateGroups[gName]!)!.first.owner;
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

    final authoredStates = {for (final id in _stateControls.keys) _so(id)};
    for (final key in readBoolKeys) {
      if (!writtenBoolKeys.contains(key)) continue;
      final (owner, baseAtom) = key;
      final isPop = baseAtom == 'popover-open' && autoPopoverOwners.contains(owner);
      final isEscDlg = baseAtom == 'modal' && escapeDialogOwners.contains(owner);
      final initVal = switch (baseAtom) {
        'checked' => ownerInitialChecked[owner] ?? false,
        'open' => ownerInitialOpen[owner] ?? false,
        'popover-open' => ownerInitialPopover[owner] ?? false,
        'placeholder-shown' => ownerInitialPlaceholderShown[owner] ?? true,
        _ => false,
      };
      final isAuthored = baseAtom == 'checked' && authoredStates.contains(owner);
      final field = usedFieldNames.claim('${cleanOwnerPrefix(owner)}${isAuthored ? '' : atomSuffix(baseAtom)}');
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
    final pendingNotifierCallRewrites = <(_StateCallSite, String, String, String, String?)>[];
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
        'placeholder-shown' => ownerInitialPlaceholderShown[owner] ?? true,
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
            if (!dynamicOwners.contains((repOwner, atom))) continue;
            if (localDefField.containsKey((d, repOwner, atom))) continue;
            if (deadDynamicPointerKeys.contains((d, repOwner, atom))) continue;
            if (groupFor(repOwner, PseudoClause(atom)) != null) {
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

          final callSites = <(_StateCallSite, _Def, String, String?, (_Def, String)?)>[];
          var compOk = true;
          for (final (target, param) in comp) {
            for (final site in sites[target] ?? const <_StateCallSite>[]) {
              final caller = site.caller;
              final arg = argument(site, param);
              final concrete = quotedStateText(arg);
              final forwarded = concrete != null ? caller?.owners[concrete] : argumentCode(arg);
              if (caller != null &&
                  forwarded != null &&
                  comp.contains((caller, forwarded)) &&
                  !bindings[site]!.loops.containsKey(forwarded)) {
                callSites.add((site, target, param, null, (caller, forwarded)));
              } else if (forwarded == null && concrete != null && !ownerInLoop.contains(concrete)) {
                callSites.add((site, target, param, concrete, null));
              } else {
                compOk = false;
                break;
              }
            }
            if (!compOk) break;
          }
          if (!compOk || !callSites.any((s) => s.$4 != null)) continue;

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
                if (cs.$4 != null) cs.$4!,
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
              }
            }
          }
          for (final (c, targetDef, uParam, concrete, fwdFrom) in callSites) {
            final nParam = typedParamByDefParam[(targetDef, uParam, atom)]!;
            if (concrete != null) {
              ensureBoolSlot(concrete, atom);
              if (c.caller != null) slotUsageInDefs.add('b:$concrete:$atom');
              pendingNotifierCallRewrites.add((c, nParam, concrete, atom, null));
            } else {
              final (fDef, fParam) = fwdFrom!;
              final callerNParam = typedParamByDefParam[(fDef, fParam, atom)]!;
              pendingNotifierCallRewrites.add((c, nParam, '', atom, callerNParam));
            }
          }
        }
      }

      // Recompute `dynamicOwners` from remaining unpromoted `(_Def, repOwner, atom)`
      // uses so promoting one `_Def` never strips `.flag(...)` needed by a sibling `_Def`.
      final remainingDynamicOwners = <(String, String)>{};
      for (final d in _defs) {
        for (final entry in d.owners.entries) {
          final repOwner = entry.key;
          final readA = defOwnerReadAtoms[(d, repOwner)] ?? const <String>{};
          final writeA = defOwnerWrittenAtoms[(d, repOwner)] ?? const <String>{};
          for (final atom in {...readA, ...writeA}) {
            if (!dynamicOwners.contains((repOwner, atom))) continue;
            if (localDefField.containsKey((d, repOwner, atom))) continue;
            if (typedNotifierParam.containsKey((d, repOwner, atom))) continue;
            if (deadDynamicPointerKeys.contains((d, repOwner, atom))) continue;
            if (groupFor(repOwner, PseudoClause(atom)) != null) continue;
            remainingDynamicOwners.add((repOwner, atom));
          }
        }
      }
      dynamicOwners
        ..clear()
        ..addAll(remainingDynamicOwners);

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
                !ownersForParam.any(
                  (ro) => e.key is Lit && ((e.key as Lit).code == "'$ro'" || (e.key as Lit).code.startsWith("'$ro:")),
                ),
          );
          if (usedNonOwner || _animSpecs.values.any((spec) => ownersForParam.contains(spec.ownerName))) continue;
          final passed = passedOwnersByDefParam[(u, uParam)] ?? const <String>{};
          if (ownersForParam.any(groupSlotsByOwner.contains) || passed.any(groupSlotsByOwner.contains)) {
            continue;
          }
          final stillDyn = ownersForParam.any(
            (ro) => dynamicOwners.any((k) => k.$1 == ro),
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
          for (final site in sites[u] ?? const <_StateCallSite>[]) {
            editArgs(site).remove(uParam);
          }
        }
      }
    }

    // The state that a widget with a build of its own reads, or may come to once
    // the animations are widgets, is a controller's. The screen has the rest
    // in fields of its own.
    final slotKeys = <String>{
      for (final g in groupSlots.keys) 'g:$g',
      for (final k in boolSlots.keys) 'b:${k.$1}:${k.$2}',
      for (final k in boolSetSlots.keys) 'b:${k.$1}:${k.$2}',
    };
    // A split host section has its own lexical scope. Every conjunct reads
    // from the same typed controller, including owners written in other slots.
    final inController = _splitHostSections || dynamicOwners.isNotEmpty || _animSpecs.isNotEmpty || slotUsageInDefs.any(slotKeys.contains);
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
    final checkedCallbacks = <String, String>{};
    final defAmbientParams = <String, Map<String, String>>{};
    final defScopedParams = <String, Map<String, String>>{};
    for (final d in _defs) {
      final atoms = activeAmbientAtoms[d] ?? const <String>{};
      final scoped = activeScopedSignals[d] ?? const <String>{};
      if (atoms.isEmpty && scoped.isEmpty) continue;
      final takenNames = DartNames({
        ...Emitter._reservedParams,
        'width',
        'height',
        'size',
        'pictures',
        for (final p in d.params) p.$1,
        for (final s in d.localStates) ...s.fieldNames,
        for (final g in d.localGroups) g.fieldName,
        for (final dis in d.localDisclosures) dis.fieldName,
      });

      if (atoms.isNotEmpty) {
        final map = <String, String>{};
        final ordered = [
          for (final a in ambientAtomOrder)
            if (atoms.contains(a)) a,
          for (final a in atoms)
            if (!ambientAtomOrder.contains(a)) a,
        ];
        for (final a in ordered) {
          final name = takenNames.claim(ambientParamBase(a));
          map[a] = name;
          d.params.add((name, 'bool'));
        }
        defAmbientParams[d.name] = map;
        if (map.containsKey('checked') && checkedWriters.contains(d)) {
          final name = takenNames.claim('onToggleChecked');
          checkedCallbacks[d.name] = name;
          d.params.add((name, 'VoidCallback'));
        }
      }
      if (scoped.isNotEmpty) {
        final smap = <String, String>{};
        if (scoped.contains('~toggleRead')) {
          final name = takenNames.claim('checked');
          smap['~toggleRead'] = name;
          d.params.add((name, 'bool'));
        }
        if (scoped.contains('~toggleWrite')) {
          final name = takenNames.claim('onToggle');
          smap['~toggleWrite'] = name;
          d.params.add((name, 'VoidCallback'));
        }
        if (scoped.contains('~groupRead')) {
          final name = takenNames.claim('selectedIndex');
          smap['~groupRead'] = name;
          d.params.add((name, 'int'));
        }
        if (scoped.contains('~groupWrite')) {
          final name = takenNames.claim('onSelect');
          smap['~groupWrite'] = name;
          d.params.add((name, 'ValueChanged<int>'));
        }
        defScopedParams[d.name] = smap;
      }
    }

    // Helper: produce Dart expression accessing a slot's `ValueNotifier`.
    String controllerExpr({required bool inDef}) => inDef ? '$scopeClass.of(context)' : '_state';
    String notifierExpr(String fieldName, {required bool inDef}) =>
        inController ? '${controllerExpr(inDef: inDef)}.$fieldName' : '_$fieldName';

    String dynamicFlagExpr(String ownerParam, String baseAtom, {required bool inDef}) {
      final interp = ownerParam.contains('.') ? '\${$ownerParam}' : '\$$ownerParam';
      return "${controllerExpr(inDef: inDef)}.flag('$interp:$baseAtom')";
    }

    if (pendingNotifierCallRewrites.isNotEmpty) {
      for (final (c, nParam, concrete, atom, fwdCallerNParam) in pendingNotifierCallRewrites) {
        final callerDef = c.caller;
        if (fwdCallerNParam != null) {
          editArgs(c)[nParam] = Lit(callerDef!.isStateful ? 'widget.$fwdCallerNParam' : fwdCallerNParam, k: false);
        } else {
          final slot = boolSlots[(concrete, atom)]!;
          editArgs(c)[nParam] = Lit(notifierExpr(slot.fieldName, inDef: callerDef != null), k: false);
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
      Map<(String, String), _InstanceNotifier> localLoopNotifiers = const {},
    }) {
      final parts = <String>[];
      final deps = <String>{};
      String? autoPopNf;
      String? escDlgNf;
      const inactive = (expr: 'false', notifiers: <String>{}, autoPopoverNotifier: null, escapeDialogNotifier: null);
      ({String expr, Set<String> notifiers, String? autoPopoverNotifier, String? escapeDialogNotifier}) unresolved() {
        unresolvedStateKeys.add(key);
        return inactive;
      }
      for (final clause in ParsedStateKey.parse(key).clauses) {
        if (clause is SchemeClause) {
          parts.add('context.isDark');
          continue;
        }
        if (clause is MediaClause) {
          final expr = Emitter.mediaPredToDart(clause.source);
          if (expr == null) return unresolved();
          parts.add(expr.contains(' || ') ? '($expr)' : expr);
          continue;
        }
        if (clause is! OwnerClause || !clause.recognized) return unresolved();
        if (clause.owner == '~toggle') {
          if (curToggle == null) return unresolved();
          if (curToggle.dep case final d?) deps.add(d);
          parts.add(clause.single!.negated ? '!${curToggle.readExpr}' : curToggle.readExpr);
          continue;
        }
        if (clause.owner == '~group') {
          if (curGroup == null) return unresolved();
          if (curGroup.dep case final d?) deps.add(d);
          final op = clause.single!.negated ? '!=' : '==';
          parts.add('${curGroup.readExpr} $op ${clause.groupIndex}');
          continue;
        }
        final owner = clause.owner ?? curOwner;
        for (final pseudo in clause.pseudos) {
          final atom = pseudo.source;
          final base = pseudo.name;
          final isNeg = pseudo.negated;
          if (owner == null) {
            final paramName = defAmbientParams[curDef?.name]?[base];
            if (paramName == null) return unresolved();
            final ref = defIsStateful ? 'widget.$paramName' : paramName;
            parts.add(isNeg ? '!$ref' : ref);
            continue;
          }
          // A target without an HTML id can never match a URL fragment.
          if (atom == 'target') {
            _usesTargetFragment = true;
            final domId = targetDomIdByOwner[owner];
            if (domId == null) return inactive;
            parts.add('HtmlRequestScope.fragmentOf(context) == ${str(domId)}');
            continue;
          }
          if (atom == 'target-within') {
            _usesTargetFragment = true;
            final ids = targetWithinDomIdsByOwner[owner];
            if (ids == null || ids.isEmpty) {
              return inactive;
            } else if (ids.length == 1) {
              parts.add('HtmlRequestScope.fragmentOf(context) == ${str(ids.single)}');
            } else {
              final setLit = 'const {${ids.map(str).join(', ')}}';
              parts.add('$setLit.contains(HtmlRequestScope.fragmentOf(context))');
            }
            continue;
          }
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
          final gHit = groupFor(owner, pseudo);
          if (gHit != null && groupSlots[gHit.group] != null) {
            final slot = groupSlots[gHit.group]!;
            final nf = notifierExpr(slot.fieldName, inDef: inDef);
            deps.add(nf);
            final wantEq = !isNeg;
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
              return inactive;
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
          // Known reads with no producer are statically inactive. A lost
          // allocation for a writable slot is a lowering error.
          if ((elementOwners.contains(owner) || ownerCallsByOwner.containsKey(owner)) &&
              readBoolKeys.contains((owner, base)) && !writtenBoolKeys.contains((owner, base))) {
            return inactive;
          }
          return unresolved();
        }
      }
      if (parts.isEmpty) return unresolved();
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
    _StateMutation mutationFor(
      String rawKey,
      String? curOwner, {
      String action = 'toggle',
      void Function()? onLocalWrite,
      required _Def? curDef,
      required bool inDef,
      required Map<String, String> defOwners,
      required bool defIsStateful,
      ({String readExpr, String toggleStmt, String? dep, String? forwardCb})? curToggle,
      ({String readExpr, String Function(String) selectStmt, String? dep, String? forwardCb})? curGroup,
      Map<(String, String), _InstanceNotifier> localLoopNotifiers = const {},
    }) {
      const noOp = (stmt: '', state: 'false', popoverGroupExpr: null);
      _StateMutation unresolved() {
        unresolvedStateKeys.add(rawKey);
        return noOp;
      }

      final key = ParsedStateKey.parse(rawKey);
      if (key.clauses.length != 1) return unresolved();
      final clause = key.clauses.single;
      if (clause is! OwnerClause || !clause.recognized || clause.single == null) return unresolved();
      final pseudo = clause.single!;
      // Navigation owns URL fragments. They have no mutable CSS slot.
      if (pseudo.isTarget) return noOp;
      if (clause.owner == '~toggle') {
        if (curToggle == null) return unresolved();
        // A parent that is asked to toggle rebuilds this widget later: until
        // then it reads what the state was.
        final state = curToggle.forwardCb == null ? curToggle.readExpr : '!${curToggle.readExpr}';
        return (stmt: curToggle.toggleStmt, state: state, popoverGroupExpr: null);
      }
      if (clause.owner == '~group') {
        if (curGroup == null) return unresolved();
        return (stmt: curGroup.selectStmt('${clause.groupIndex}'), state: 'true', popoverGroupExpr: null);
      }
      final owner = clause.owner ?? curOwner;
      final base = pseudo.name;
      if (owner == null) {
        final cb = checkedCallbacks[curDef?.name];
        if (base != 'checked' || action != 'toggle' || cb == null) return unresolved();
        final read = _memberCode(curDef, defAmbientParams[curDef!.name]![base]!);
        return (stmt: '${_memberCode(curDef, cb)}();', state: '!$read', popoverGroupExpr: null);
      }
      final change = _actionOnState(pseudo, action);

      _StateMutation changeNotifier(String nf, {required bool autoPopover}) {
        final (:stmt, :state) = _changeBool(change, '$nf.value');
        return (stmt: stmt, state: state, popoverGroupExpr: autoPopover ? nf : null);
      }

      if (localLoopNotifiers[(owner, base)] case final ln?) {
        return changeNotifier(ln.varName, autoPopover: ln.isAutoPopover);
      }
      if (curDef != null) {
        if (localDefField[(curDef, owner, base)] case final field?) {
          onLocalWrite?.call();
          final (:stmt, :state) = _changeBool(change, field, setState: onLocalWrite == null);
          return (stmt: stmt, state: state, popoverGroupExpr: null);
        }
        if (typedNotifierParam[(curDef, owner, base)] case final np?) {
          return changeNotifier(
            defIsStateful ? 'widget.$np' : np,
            autoPopover: base == 'popover-open' && typedAutoPopoverParams.contains((curDef, np)),
          );
        }
      }

      final gHit = groupFor(owner, pseudo);
      if (gHit != null && groupSlots[gHit.group] != null) {
        final slot = groupSlots[gHit.group]!;
        final nf = notifierExpr(slot.fieldName, inDef: inDef);
        if (change == 'close') return (stmt: '$nf.value = -1;', state: 'false', popoverGroupExpr: null);
        final unselects = change != 'open' && slot.toggleOff;
        if (defOwners[owner] case final paramName?) {
          final refParam = defIsStateful ? 'widget.$paramName' : paramName;
          final idxExpr = '$controllerClass._${slot.fieldName}Slots[$refParam] ?? -1';
          return unselects
              ? (
                  stmt: 'final next = $idxExpr; $nf.value = $nf.value == next ? -1 : next;',
                  state: '$nf.value == next',
                  popoverGroupExpr: null,
                )
              : (stmt: '$nf.value = $idxExpr;', state: 'true', popoverGroupExpr: null);
        }
        final selected = '$nf.value == ${gHit.index}';
        return unselects
            ? (stmt: '$nf.value = $selected ? -1 : ${gHit.index};', state: selected, popoverGroupExpr: null)
            : (stmt: '$nf.value = ${gHit.index};', state: 'true', popoverGroupExpr: null);
      }

      if (defOwners[owner] case final paramName?) {
        final refParam = defIsStateful ? 'widget.$paramName' : paramName;
        return changeNotifier(
          dynamicFlagExpr(refParam, base, inDef: inDef),
          autoPopover: base == 'popover-open' && autoPopoverOwners.contains(owner),
        );
      }
      if (boolSlots[(owner, base)] case final slot?) {
        return changeNotifier(notifierExpr(slot.fieldName, inDef: inDef), autoPopover: slot.isAutoPopover);
      }
      if (boolSetSlots[(owner, base)] case final bs?) {
        final nf = notifierExpr(bs.fieldName, inDef: inDef);
        if (change case 'open' || 'close') {
          final value = '${change == 'open'}';
          return (
            stmt: '${setBoolSetExpr(nf, bs.keyExpr, bs.tmpVar, value, bs.initialBool)};',
            state: value,
            popoverGroupExpr: null,
          );
        }
        final has = '$nf.value.contains(${bs.keyExpr})';
        final addExpr = '{...$nf.value, ${bs.keyExpr}}';
        final remExpr = '{for (final ${bs.tmpVar} in $nf.value) if (${bs.tmpVar} != ${bs.keyExpr}) ${bs.tmpVar}}';
        return (
          stmt: '$nf.value = $has ? $remExpr : $addExpr;',
          state: bs.initialBool ? '!$has' : has,
          popoverGroupExpr: null,
        );
      }
      return unresolved();
    }

    // Single-child Flutter wrappers safe for `ListenableBuilder.child` hoisting
    // so invariant subtrees are never rebuilt on every notifier tick.
    const childWrappers = {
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
      'DefaultTextStyle',
      'AnimatedDefaultTextStyle',
      'Directionality',
    };

    bool exprMentionsAny(X root, List<RegExp> patterns) {
      bool checkStr(String s) => patterns.any((rx) => rx.hasMatch(s));
      return anyInTree(root, (node) => switch (node) {
        Lit l => checkStr(l.code),
        Param p => checkStr(p.name),
        Cond c => checkStr(c.test),
        ForX f when f.countExpr != null => checkStr(f.countExpr!),
        Then t => checkStr(t.suffix),
        Call c when c is! Sel => checkStr(c.name),
        _ => false,
      });
    }

    bool isHoistableChild(X childExpr) {
      if (childExpr is Ref) return true;
      if (childExpr is! Call || childExpr is Sel) return false;
      if (childExpr.name == 'SizedBox.shrink' || childExpr.name == 'SizedBox.expand') return false;
      if (childExpr.name == 'SizedBox' && !childExpr.named.containsKey('child')) return false;
      return true;
    }

    // The notifiers of what says that an animation is paused.
    final pauseNotifiers = Map<X, Set<String>>.identity();

    // Wrap a widget expression in `ListenableBuilder` for a set of notifier expressions,
    // hoisting an invariant `child:` subtree into `ListenableBuilder.child` when safe.
    X wrapListenable(X widget, Set<String> notifiers) {
      if (notifiers.isEmpty) return widget;
      final sorted = notifiers.toList()..sort();
      final listenable = sorted.length == 1
          ? Lit(sorted.single, k: false)
          : Call(
              'Listenable.merge',
              pos: [
                ListX([for (final n in sorted) Lit(n, k: false)]),
              ],
              ctorConst: false,
            );
      if (widget is Call && widget is! Sel && childWrappers.contains(widget.name)) {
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
            // The supplied child is present even if this constructor accepts
            // null. A later extraction may forward it to a required slot.
            final innerWidget = widget.rebuild(
              named: {...widget.named, 'child': const Lit('child!', k: false)},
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
    _Lowered lowerStates(
      X root, {
      required _Def? curDef,
      required bool inDef,
      required Map<String, String> defOwners,
      required Map<X, X> defSubst,
      required bool defIsStateful,
      Set<X>? consumed,
    }) {
      final ownScoped = curDef == null ? null : defScopedParams[curDef.name];
      final params = {if (curDef != null) for (final (name, _) in curDef.params) name};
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

      var localLoopNotifiers = const <(String, String), _InstanceNotifier>{};
      var activeRenames = const <String, String>{};
      var activeScope = 0;
      // The uses lowered under the owner, the notifiers and the names of now.
      var refMemo = Map<Ref, _Lowered>.identity();

      String renderFlagInDef(X f) {
        final mapped = defSubst[f] ?? f;
        if (mapped is Param) return defIsStateful ? 'widget.${mapped.name}' : mapped.name;
        final names = {for (final (name, _) in curDef?.params ?? const <(String, String)>[]) name};
        final subst = Map<X, X>.identity();
        for (final e in defSubst.entries) {
          subst[e.key] = defIsStateful ? _prefixWidgetParams(e.value, names) : e.value;
        }
        return f.render(RenderContext(subst: subst));
      }

      void consumeSubstKeys(X? node) {
        if (consumed != null) _consumeKeys(node, defSubst, consumed);
      }

      // The name of an owner that goes on to another widget: the parameter that
      // stands for it here, or the name it has in this branch.
      X ownerArgument(X arg) {
        final name = defSubst.containsKey(arg) ? null : quotedStateText(arg);
        if (name == null) return arg;
        final settled = activeRenames[name] ?? name;
        if (defOwners[settled] case final param?) return Param(param);
        return settled == name ? arg : Lit(str(settled));
      }

      final sameInDef = _sameWithin(curDef);

      late final _Lowered Function(X x, String? curOwner, Map<String, _SimpleTiming> ownerMotion) lower;

      _Lowered walk(X x, String? curOwner, Map<String, _SimpleTiming> ownerMotion) {
        if (defSubst.containsKey(x)) return (node: x, deps: const {}, timing: null);
        if (x is Ref) return refMemo[x] ??= lower(x, curOwner, ownerMotion);
        final own = instanceNotifiers[x];
        if (own == null && !(x is Call && x.name == 'StateOwner')) return lower(x, curOwner, ownerMotion);
        final outerMemo = refMemo, outerNotifiers = localLoopNotifiers;
        refMemo = Map.identity();
        if (own != null) localLoopNotifiers = {...outerNotifiers, for (final n in own) (n.owner, n.atom): n};
        final res = lower(x, curOwner, ownerMotion);
        refMemo = outerMemo;
        localLoopNotifiers = outerNotifiers;
        if (own == null) return res;
        var out = wrapListenable(res.node, res.deps);
        for (final n in own.reversed) {
          out = Call(
            '$localNotifierClass<bool>',
            named: {'initial': Lit('${n.initialBool}'), 'builder': Fn(n.varName, out)},
            ctorConst: false,
          );
        }
        return (node: out, deps: const {}, timing: null);
      }

      bool isActivation(X x) =>
          x is Call && x.name == 'CssStates.activate' && x.pos.length >= 2 && x.pos[1] is Lit && !defSubst.containsKey(x);

      X activation(Call call, String? curOwner, {void Function()? onLocalWrite}) {
        final key = applyRenamesToKey(quotedStateText(call.pos[1]) ?? '', activeRenames);
        final mut = mutationFor(
          key,
          curOwner,
          action: quotedStateText(call.named['action']) ?? 'toggle',
          onLocalWrite: onLocalWrite,
          curDef: curDef,
          inDef: inDef,
          defOwners: defOwners,
          defIsStateful: defIsStateful,
          curToggle: curToggle,
          curGroup: curGroup,
          localLoopNotifiers: localLoopNotifiers,
        );
        consumeSubstKeys(call);
        final expr = mut.stmt.endsWith(';') ? mut.stmt.substring(0, mut.stmt.length - 1) : mut.stmt;
        return Lit(expr.isEmpty ? 'null' : expr, k: false);
      }

      lower = (x, curOwner, ownerMotion) {
        switch (x) {
          case Ref r:
            // A copy: written in place, a use that stands in another body too
            // would take from it the leaves that are its parameters
            // ([_Def.subst]).
            final call = r.call, res = walk(call ?? r.body, curOwner, ownerMotion);
            final node = call == null ? _copyRef(r, res.node, null) : _copyRef(r, r.body, res.node as Call);
            return (node: node, deps: res.deps, timing: res.timing);

          case Sel s:
            _Lowered side(X arm, bool on) {
              final outerRenames = activeRenames, outerMemo = refMemo;
              final outerScope = activeScope;
              activeScope = branchScope(outerScope, s, on);
              activeRenames = pushSelRenames(outerRenames, s, on);
              if (!identical(activeRenames, outerRenames)) refMemo = Map.identity();
              final res = walk(arm, curOwner, ownerMotion);
              activeScope = outerScope;
              activeRenames = outerRenames;
              refMemo = outerMemo;
              return res;
            }

            final flag = walk(s.flag, curOwner, ownerMotion), on = side(s.on, true), off = side(s.off, false);
            return (
              // Nothing in the branches goes by a name of another use any more.
              node: Sel(s.attr, flag.node, on.node, off.node)
                ..why = s.why
                ..sourceNode = s.sourceNode,
              deps: {...flag.deps, ...on.deps, ...off.deps},
              timing: on.timing ?? off.timing,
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

          case Call c when isActivation(c):
            return (node: activation(c, curOwner), deps: const {}, timing: null);

          case Call(name: callbackSequence, :final pos) when pos.any(isActivation):
            // Batch contiguous writes. A callback between batches runs
            // outside setState, with all preceding assignments committed.
            final steps = <X>[];
            final deps = <String>{};
            _SimpleTiming? timing;
            var writes = <X>[];
            var local = false;
            void commit() {
              if (writes.isEmpty) return;
              if (local) {
                final update = Fn('', Call(callbackSequence, pos: writes, ctorConst: false));
                steps.add(Call('setState', pos: [update], ctorConst: false));
              } else {
                steps.addAll(writes);
              }
              writes = [];
              local = false;
            }

            for (final step in pos) {
              if (step is Call && isActivation(step)) {
                writes.add(activation(step, curOwner, onLocalWrite: () => local = true));
              } else {
                commit();
                final result = walk(step, curOwner, ownerMotion);
                steps.add(result.node);
                deps.addAll(result.deps);
                timing ??= result.timing;
              }
            }
            commit();
            return (node: Call(callbackSequence, pos: steps, ctorConst: false), deps: deps, timing: timing);

          case Call c when c.name == 'CssStates.setOwnerState' &&
              c.pos.length >= 4 &&
              c.pos[1] is Lit &&
              c.pos[2] is Lit:
            final oLit = (c.pos[1] as Lit).code;
            final aLit = (c.pos[2] as Lit).code;
            final rawOwner = oLit.length >= 2 && oLit.startsWith("'") ? oLit.substring(1, oLit.length - 1) : '';
            final owner = activeRenames[rawOwner] ?? rawOwner;
            final rawAtom = aLit.length >= 2 && aLit.startsWith("'") ? aLit.substring(1, aLit.length - 1) : '';
            final pseudo = PseudoClause(rawAtom);
            final isNeg = pseudo.negated;
            final base = pseudo.name;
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
            if (c.named['localToggle'] case final initX?) {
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
                out = Call(
                  '$localNotifierClass<bool>',
                  named: {
                    'initial': defSubst[initX] is Param ? initX : Lit('${initX is Lit && initX.code == 'true'}'),
                    'builder': Fn(bind.field, out),
                  },
                  ctorConst: false,
                );
              }
              for (final e in c.named.entries) {
                if (e.key != 'child' && e.key != 'builder') consumeSubstKeys(e.value);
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
                out = Call(
                  '$localNotifierClass<int>',
                  named: {'initial': Lit('${bind.initInt}'), 'builder': Fn(bind.field, out)},
                  ctorConst: false,
                );
              }
              for (final e in c.named.entries) {
                if (e.key == 'child' || e.key == 'builder') continue;
                consumeSubstKeys(e.value);
              }
              return (node: out, deps: const {}, timing: null);
            }
            for (final e in c.named.entries) {
              if (e.key == 'child' || e.key == 'builder' || e.key == 'cursor') continue;
              consumeSubstKeys(e.value);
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
            final innerRes = walk(inner, owner, nextMotion);
            var out = wrapListenable(innerRes.node, innerRes.deps);

            // Build standard Flutter Focus / Listener / MouseRegion wrappers.
            final hasFocus = c.named['focus'] != null;
            final hasWithin = c.named['within'] != null;
            if (hasFocus || hasWithin) {
              final localStmts = <String>[];
              final notifStmts = <String>[];
              void addFocusSet(String atom, String rhs) {
                if (localLoopNotifiers[(owner, atom)] case final ln?) {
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
                  if (!dynamicOwners.contains((owner, atom))) return;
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
                for (final ln in localLoopNotifiers.values) ln.varName,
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
                    if (localLoopNotifiers.containsKey((owner, atom))) return false;
                    if (curDef != null &&
                        (localDefField.containsKey((curDef, owner, atom)) ||
                            typedNotifierParam.containsKey((curDef, owner, atom)))) {
                      return false;
                    }
                    if (defOwners.containsKey(owner) && dynamicOwners.contains((owner, atom))) return false;
                    if (boolSlots.containsKey((owner, atom))) return false;
                    return true;
                  });
              if (pureSetFocus) {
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
                for (final ln in localLoopNotifiers.values) ln.varName,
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
              } else if (localLoopNotifiers[(owner, 'active')] case final ln?) {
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
                  if (dynamicOwners.contains((owner, 'active'))) {
                    final refParam = defIsStateful ? 'widget.$paramName' : paramName;
                    nf = dynamicFlagExpr(refParam, 'active', inDef: inDef);
                  }
                } else if (boolSlots[(owner, 'active')] case final b?) {
                  nf = notifierExpr(b.fieldName, inDef: inDef);
                }
                if (nf != null) {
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
              } else if (hasHover && localLoopNotifiers[(owner, 'hover')] != null) {
                final ln = localLoopNotifiers[(owner, 'hover')]!;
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
                    if (dynamicOwners.contains((owner, 'hover'))) {
                      final refParam = defIsStateful ? 'widget.$paramName' : paramName;
                      nf = dynamicFlagExpr(refParam, 'hover', inDef: inDef);
                    }
                  } else if (boolSlots[(owner, 'hover')] case final b?) {
                    nf = notifierExpr(b.fieldName, inDef: inDef);
                  }
                }
                if (nf != null) {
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
            return (node: out, deps: const {}, timing: null);

          case Call c when c.name == 'StateToggle':
            final childRes = walk(c.named['child'] ?? Call('SizedBox.shrink'), curOwner, ownerMotion);
            final child = wrapListenable(childRes.node, childRes.deps);
            final action = quotedStateText(c.named['action']) ?? 'toggle';
            final listener = _changeListener(c.named['onChanged'], defSubst);
            // The handler calls a parameter by its name. It is handed any
            // other expression, as code cannot hold one.
            final listenerIsNode = listener != null && listener is! Param;
            // One that is not told the state just runs after the change.
            final after = listener is Fn && listener.params == '_' ? listener.body : null;
            final tell = switch (listener) {
              null => null,
              _ when after != null => null,
              Param p => _memberCode(curDef, p.name),
              _ => 'onChanged',
            };
            ({String stmt, String? popoverGroupExpr}) buildToggleMut(X? toggleX, Map<String, String> ren) {
              if (toggleX is Sel) {
                final onM = buildToggleMut(toggleX.on, pushSelRenames(ren, toggleX, true));
                final offM = buildToggleMut(toggleX.off, pushSelRenames(ren, toggleX, false));
                if (onM.stmt == offM.stmt) return onM;
                final flagCode = renderFlagInDef(toggleX.flag);
                if (flagCode == 'true') return onM;
                if (flagCode == 'false') return offM;
                final stmt = onM.stmt.isEmpty
                    ? 'if (!($flagCode)) { ${offM.stmt} }'
                    : (offM.stmt.isEmpty
                          ? 'if ($flagCode) { ${onM.stmt} }'
                          : 'if ($flagCode) { ${onM.stmt} } else { ${offM.stmt} }');
                return (
                  stmt: stmt,
                  popoverGroupExpr: onM.popoverGroupExpr == offM.popoverGroupExpr ? onM.popoverGroupExpr : null,
                );
              }
              final mut = mutationFor(
                applyRenamesToKey(quotedStateText(toggleX) ?? '', ren),
                curOwner,
                action: action,
                curDef: curDef,
                inDef: inDef,
                defOwners: defOwners,
                defIsStateful: defIsStateful,
                curToggle: curToggle,
                curGroup: curGroup,
                localLoopNotifiers: localLoopNotifiers,
              );
              return (
                stmt: tell == null || mut.stmt.isEmpty ? mut.stmt : '${mut.stmt} $tell?.call(${mut.state});',
                popoverGroupExpr: mut.popoverGroupExpr,
              );
            }
            final mut = buildToggleMut(c.named['toggle'], activeRenames);
            // The handler says what `toggle`, `action` and `onChanged` say, or
            // there is none.
            for (final MapEntry(:key, :value) in c.named.entries) {
              if (key == 'child' || key == 'onChanged' && listenerIsNode && mut.stmt.isNotEmpty) continue;
              consumeSubstKeys(value);
            }
            if (mut.stmt.isEmpty) return (node: child, deps: const {}, timing: null);
            final handler = 'FocusManager.instance.primaryFocus?.unfocus(); ${mut.stmt}';
            X handling(String code) => after != null && code.startsWith('() {')
                ? Fn(
                    '',
                    Call(
                      callbackSequence,
                      pos: [
                        Lit(handler.substring(0, handler.length - 1), k: false),
                        ...switch (walk(after, curOwner, ownerMotion).node) {
                          Call(name: callbackSequence, :final pos) => pos,
                          final call => [call],
                        },
                      ],
                      ctorConst: false,
                    ),
                  )
                : listenerIsNode
                ? Call(
                    '((ValueChanged<bool>? onChanged) => $code)',
                    pos: [walk(c.named['onChanged']!, curOwner, ownerMotion).node],
                    ctorConst: false,
                    hostCall: true,
                  )
                : Lit(code, k: false);
            X out = options.useCssBoxRuntime
                ? Call('TapAction', named: {'onTap': handling('() { $handler }'), 'child': child}, ctorConst: false)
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
                      'actions': handling(
                        '<Type, Action<Intent>>{ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) { $handler return null; })}',
                      ),
                      'child': Call(
                        'GestureDetector',
                        named: {
                          'behavior': const Lit('HitTestBehavior.opaque'),
                          'onTap': handling('() { $handler }'),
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

          case Call c when c.stateMap != null:
            final rawHolder = c.stateHolder;
            final holder = rawHolder == null ? curOwner : (activeRenames[rawHolder] ?? rawHolder);
            final timing = timingForRead(c, rawHolder ?? curOwner, ownerMotion);
            final baseRes = walk(c.pos[c.pos.length - 2], curOwner, ownerMotion);
            final map = c.pos.last as MapX;
            final deps = <String>{...baseRes.deps};
            final arms = <(String, X)>[];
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
              arms.add((cond.expr, arm));
            }
            final folded = _foldStateTests(
              baseRes.node,
              arms,
              subst: defSubst,
              same: sameInDef,
              discard: consumeSubstKeys,
            );
            return (
              node: folded.value,
              deps: deps,
              timing: folded.conditional ? timing ?? baseRes.timing : baseRes.timing,
            );

          case Call c when c.name == 'context.keyframes':
            final deps = <String>{};
            _SimpleTiming? timing;
            X renameAnimKey(X keyNode, Map<String, String> ren) {
              if (defSubst.containsKey(keyNode)) return keyNode;
              if (quotedStateText(keyNode) case final key?) {
                final settled = ParsedStateKey.parse(key).rename((name) => ren[name], animations: true);
                return settled == key ? keyNode : Lit(str(settled));
              }
              if (keyNode is Sel) {
                final f = walk(keyNode.flag, curOwner, ownerMotion);
                deps.addAll(f.deps);
                return Sel(
                  keyNode.attr,
                  f.node,
                  renameAnimKey(keyNode.on, pushSelRenames(ren, keyNode, true)),
                  renameAnimKey(keyNode.off, pushSelRenames(ren, keyNode, false)),
                )
                  ..why = keyNode.why
                  ..sourceNode = keyNode.sourceNode;
              }
              final r = walk(keyNode, curOwner, ownerMotion);
              deps.addAll(r.deps);
              return r.node;
            }

            final next = c.mapChildren((child) {
              if (identical(child, c.pos.first)) {
                return renameAnimKey(child, activeRenames);
              }
              final r = walk(child, curOwner, ownerMotion);
              if (identical(child, c.named['paused'])) {
                // What runs the animation listens for this, not what shows it.
                pauseNotifiers[r.node] = r.deps;
              } else {
                deps.addAll(r.deps);
                timing ??= r.timing;
              }
              return r.node;
            });
            return (node: next, deps: deps, timing: timing);

          case Call c:
            // What is no longer passed is a parameter less that this body reads.
            final args = argsOf((call: c, caller: curDef, scope: activeScope));
            for (final MapEntry(:key, :value) in c.named.entries) {
              if (!identical(args[key], value)) consumeSubstKeys(value);
            }
            final deps = <String>{};
            _SimpleTiming? propTiming;
            final newPos = <X>[];
            final newNamed = <String, X>{};
            for (final p in c.pos) {
              final r = walk(p, curOwner, ownerMotion);
              newPos.add(r.node);
              deps.addAll(r.deps);
              propTiming ??= r.timing;
            }
            final ownerParams = defByName[c.name]?.owners.values.toSet() ?? const <String>{};
            for (final e in args.entries) {
              final r = walk(ownerParams.contains(e.key) ? ownerArgument(e.value) : e.value, curOwner, ownerMotion);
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
            if (checkedCallbacks[c.name] case final param?) {
              final mut = mutationFor(
                ':checked',
                curOwner,
                curDef: curDef,
                inDef: inDef,
                defOwners: defOwners,
                defIsStateful: defIsStateful,
                curToggle: curToggle,
                curGroup: curGroup,
                localLoopNotifiers: localLoopNotifiers,
              );
              newNamed[param] = Lit('() { ${mut.stmt} }', k: false);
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
              return (node: wrapListenable(rebuilt, deps), deps: const {}, timing: null);
            }
            return (node: rebuilt, deps: deps, timing: propTiming);

          case MapX _ || RecordX _:
            final deps = <String>{};
            final next = x.mapChildren((child) {
              final r = walk(child, curOwner, ownerMotion);
              deps.addAll(r.deps);
              return r.node;
            });
            return (node: next, deps: deps, timing: null);

          case TypedListX l:
            final deps = <String>{};
            final items = <X>[];
            for (final i in l.items) {
              final r = walk(i, curOwner, ownerMotion);
              if (r.node case final Cond cc when cc.test == 'false') {
                consumeSubstKeys(cc.item);
                continue;
              }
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
              if (r.node case final Cond cc when cc.test == 'false') {
                consumeSubstKeys(cc.item);
                continue;
              }
              if (r.node case final Cond cc when cc.test == 'true') {
                items.add(cc.item);
              } else {
                items.add(r.node);
              }
              deps.addAll(r.deps);
            }
            return (node: ListX(items), deps: deps, timing: null);

          case Named _ || Then _ || Pick _ || Tok _:
            final deps = <String>{};
            _SimpleTiming? timing;
            final next = x.mapChildren((child) {
              final r = walk(child, curOwner, ownerMotion);
              deps.addAll(r.deps);
              timing ??= r.timing;
              return r.node;
            });
            return (node: next, deps: deps, timing: timing);

          case Fn f:
            final r = walk(f.body, curOwner, ownerMotion);
            // If `Fn` is a widget builder callback with leftover deps, wrap its body.
            if (r.deps.isNotEmpty && r.node is Call && _isWrapSafeWidget(r.node as Call, defNames)) {
              return (node: Fn(f.params, wrapListenable(r.node, r.deps)), deps: const {}, timing: null);
            }
            return (node: Fn(f.params, r.node), deps: r.deps, timing: r.timing);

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

            String lowerTest(String key, bool negated) {
              final res = evalKey(
                applyRenamesToKey(key, activeRenames),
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
            }

            final replaced = rewriteStateTests(c.test, (k) => lowerTest(k, false), negated: (k) => lowerTest(k, true));
            String simplifyTest(String t) {
              final trimmed = stripOuterDartParens(t);
              final orParts = _splitLogical(trimmed, ' || ');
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
              final parts = _splitLogical(trimmed, ' && ');
              if (parts.length > 1) {
                final kept = <String>[];
                for (final rawPart in parts) {
                  final p = simplifyTest(rawPart);
                  if (p == 'false') return 'false';
                  if (p.isEmpty || p == 'true') continue;
                  final wrapped = _splitLogical(p, ' || ').length > 1 ? '($p)' : p;
                  if (!kept.contains(wrapped)) kept.add(wrapped);
                }
                if (kept.length > 1) {
                  final eqs = <(String, int)>[];
                  final eqRx = RegExp(r'^(.+?)\s*==\s*(-?\d+)$');
                  final neRx = RegExp(r'^(.+?)\s*!=\s*(-?\d+)$');
                  for (final p in kept) {
                    if (eqRx.firstMatch(stripOuterDartParens(p)) case final m?) {
                      eqs.add((m[1]!.trim(), int.parse(m[2]!)));
                    }
                  }
                  if (eqs.isNotEmpty) {
                    kept.removeWhere((p) {
                      if (neRx.firstMatch(stripOuterDartParens(p)) case final m?) {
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

            final readsParams = c.testExpr.referencedParams.isNotEmpty;
            final newTest = readsParams && replaced == c.test ? c.test : simplifyTest(replaced);
            final guard = newTest == c.test
                ? c.testExpr
                : readsParams
                ? CondTest.parse(newTest)
                : CondTest.loweredState(newTest, params);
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
              node: c.withParts(guard, item, disjointTags: c.disjointTags, emitterOwned: c.emitterOwned),
              deps: deps,
              timing: null,
            );

          case ForX f:
            final deps = <String>{};
            final dataRes = f.data == null ? null : walk(f.data!, curOwner, ownerMotion);
            if (dataRes != null) deps.addAll(dataRes.deps);
            final outerScope = activeScope, outerMemo = refMemo;
            activeScope = scopeOf(activeScope, f);
            refMemo = Map.identity();
            final bodyRes = walk(f.body, curOwner, ownerMotion);
            activeScope = outerScope;
            refMemo = outerMemo;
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

          case Lit _ || Param _ || Tap _:
            return (node: x, deps: const {}, timing: null);
        }
      };

      return walk(root, null, const {});
    }

    // 8. Rewrite `_tree` and every `_Def`!
    if (_tree != null) {
      final res = lowerStates(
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
      final consumed = Set<X>.identity();
      final res = lowerStates(
        d.body,
        curDef: d,
        inDef: true,
        defOwners: d.owners,
        defSubst: d.subst,
        defIsStateful: d.isStateful,
        consumed: consumed,
      );
      d.installBody(res.deps.isNotEmpty ? wrapListenable(res.node, res.deps) : res.node, consumed: consumed);
    }

    // 8a. Lower all `@keyframes` (`context.keyframes(...)`) to clean per-element
    //     `StatefulWidget`s AFTER all `StateOwner`/`context.state*` have been
    //     rewritten to pure Flutter.
    _lowerKeyframesToStatefulWidgets(
      scopeClass: scopeClass,
      passedOwners: passedOwnersByDefParam,
      listenForPauses: (animation, paused) => wrapListenable(animation, pauseNotifiers[paused] ?? const {}),
    );

    // 8b. No code names the owner of a state any more. A text that is spelled
    //     like one is a text, and a parameter that held an owner's name for
    //     nothing else is dropped, here and at its uses.
    for (final d in _defs) {
      d.owners.clear();
    }
    _dropUnreadInputs();

    // 9. Which of this state the page declares is known once nothing changes the
    //    widgets any more ([_declareScreenState]). Until then its names are taken.
    final flagAtoms = {for (final (_, atom) in dynamicOwners) atom};
    _screenState = _ScreenState(
      inController: inController,
      controllerClass: controllerClass,
      scopeClass: scopeClass,
      localNotifierClass: localNotifierClass,
      localHoverClass: localHoverClass,
      localPressClass: localPressClass,
      setHoverClass: setHoverClass,
      setPressClass: setPressClass,
      setFocusClass: setFocusClass,
      groupSlots: [...groupSlots.values],
      boolSlots: boolSlots,
      boolSetSlots: boolSetSlots,
      groupOwners: {
        for (final name in dynamicGroupNames)
          if (groupSlots[name] case final slot?)
            slot.fieldName: [for (final s in parseStateSlots(_stateGroups[name]!)!) s.owner],
      },
      flagAtoms: flagAtoms,
      initialTrueFlags: [
        for (final e in ownerInitialChecked.entries)
          if (e.value) '${e.key}:checked',
        for (final e in ownerInitialOpen.entries)
          if (e.value) '${e.key}:open',
        for (final e in ownerInitialPlaceholderShown.entries)
          if (e.value && (flagAtoms.isEmpty || flagAtoms.contains('placeholder-shown')))
            '${e.key}:placeholder-shown',
      ]..sort(),
    );
    if (inController) {
      _screenScopeClass = scopeClass;
      _controllerBoolNotifierFields
        ..clear()
        ..addAll([for (final s in boolSlots.values) s.fieldName]);
    }

    // 10. Clear all legacy CssStates tables so zero CssStates/Timing/CssAnimation
    //     code can ever be emitted for this screen.
    _motion.clear();
    _timingNames.clear();
    _anims.clear();
    _stateGroups.clear();
    _usesStates = false;
  }

  /// Declares the state that the screen's widgets share as they use it once nothing
  /// changes them any more: the fields that one of them reads or writes, on a
  /// controller or on the screen itself, the scope that hands the controller to a
  /// widget with a build of its own, and the widgets that follow the pointer and
  /// the focus.
  void _declareScreenState() {
    final state = _screenState;
    if (state == null) return;
    final _ScreenState(
      :controllerClass,
      :scopeClass,
      :localNotifierClass,
      :localHoverClass,
      :localPressClass,
      :setHoverClass,
      :setPressClass,
      :setFocusClass,
    ) = state;

    // The screen builds the scope, so it reads the controller that it has itself.
    _tree = _redirectReads(_tree!, '$scopeClass.of(context)', '_state');
    final (:screen, :widgets, :calls) = _retainReached();
    final handsDown = widgets.contains(scopeClass);
    final readsOwn = screen.contains('_state');
    _screenControllerClass = readsOwn || handsDown ? controllerClass : null;
    _screenScopeClass = handsDown ? scopeClass : null;

    bool readsMember(String name) => readsOwn && screen.contains(name) || handsDown && widgets.contains(name);
    bool uses(String cls, [String? argument]) =>
        calls[cls]?.any((c) => argument == null || c.named.containsKey(argument)) ?? false;
    final emittedLocalNotifier = uses(localNotifierClass);
    final emittedLocalHover = uses(localHoverClass);
    final emittedLocalHoverCursor = uses(localHoverClass, 'cursor');
    final emittedLocalHoverNotifier = uses(localHoverClass, 'notifier');
    final emittedLocalPress = uses(localPressClass);
    final emittedLocalPressNotifier = uses(localPressClass, 'notifier');
    final emittedSetHover = uses(setHoverClass);
    final emittedSetHoverCursor = uses(setHoverClass, 'cursor');
    final emittedSetPress = uses(setPressClass);
    final emittedSetFocus = uses(setFocusClass);
    final emittedSetFocusAtom = uses(setFocusClass, 'focus');
    final emittedSetFocusVisibleAtom = uses(setFocusClass, 'focusVisible');
    final emittedSetFocusWithinAtom = uses(setFocusClass, 'focusWithin');
    final emittedSetFocusWithinOnly =
        calls[setFocusClass]?.any((c) => !c.named.containsKey('focus') && !c.named.containsKey('focusVisible')) ??
        false;

    // Each field, and how it is let go: a region of its own may still wait for
    // the pointer that was over it when it went.
    final fields = <String>[], disposes = <String>[];
    void declare(String field, String type, Object initial, {List<String> followers = const []}) {
      final name = state.inController ? field : '_$field';
      if (!(state.inController ? readsMember(name) : screen.contains(name))) return;
      fields.add('final $name = ValueNotifier<$type>($initial);');
      disposes.addAll([for (final cls in followers) '$cls.cancel($name);', '$name.dispose();']);
    }

    for (final slot in state.groupSlots) {
      declare(slot.fieldName, 'int', slot.initialInt);
    }
    for (final MapEntry(key: (_, atom), value: slot) in state.boolSlots.entries) {
      declare(
        slot.fieldName,
        'bool',
        slot.initialBool,
        followers: [
          if (atom == 'hover' && emittedLocalHoverNotifier) localHoverClass,
          if (atom == 'active' && emittedLocalPressNotifier) localPressClass,
        ],
      );
    }
    for (final MapEntry(key: (_, atom), value: slot) in state.boolSetSlots.entries) {
      declare(
        slot.fieldName,
        'Set<${slot.keyType}>',
        '<${slot.keyType}>{}',
        followers: [
          if (atom == 'hover' && emittedSetHover) setHoverClass,
          if (atom == 'hover' && emittedLocalHoverNotifier && slot.initialBool) localHoverClass,
          if (atom == 'active' && emittedSetPress) setPressClass,
          if (atom == 'active' && emittedLocalPressNotifier && slot.initialBool) localPressClass,
          if (atom.startsWith('focus') && emittedSetFocus) setFocusClass,
        ],
      );
    }
    if (!state.inController) {
      _screenStateFields.addAll(fields);
      _screenStateDisposes.addAll(disposes);
    }

    if (readsOwn || handsDown || widgets.contains(controllerClass)) {
      final flagged = readsMember('flag');
      final initialTrueFlags = flagged ? state.initialTrueFlags : const <String>[];
      final typedFlags = <String>[
        if (flagged && state.inController)
          for (final MapEntry(key: (owner, atom), value: slot) in state.boolSlots.entries)
            if (readsMember(slot.fieldName) && (state.flagAtoms.isEmpty || state.flagAtoms.contains(atom)))
              "    ${str('$owner:$atom')} => ${slot.fieldName},",
      ];
      final flagFallback = initialTrueFlags.isNotEmpty
          ? '_flags.putIfAbsent(key, () => ValueNotifier<bool>(_initialTrueFlags.contains(key)))'
          : '_flags.putIfAbsent(key, () => ValueNotifier<bool>(false))';
      _pureStateDecls.add(
        [
          'class $controllerClass {',
          for (final MapEntry(key: field, value: owners) in state.groupOwners.entries)
            if (readsMember('_${field}Slots') || widgets.contains('_${field}Slots'))
              '  static const _${field}Slots = <String, int>{${[for (final (i, owner) in owners.indexed) '${str(owner)}: $i'].join(', ')}};',
          if (initialTrueFlags.isNotEmpty)
            '  static const _initialTrueFlags = <String>{${initialTrueFlags.map(str).join(', ')}};',
          if (state.inController)
            for (final field in fields) '  $field',
          if (flagged) ...[
            '  final Map<String, ValueNotifier<bool>> _flags = <String, ValueNotifier<bool>>{};',
            '',
            if (typedFlags.isNotEmpty) ...[
              '  ValueNotifier<bool> flag(String key) => switch (key) {',
              ...typedFlags,
              '    _ => $flagFallback,',
              '  };',
            ] else ...[
              '  ValueNotifier<bool> flag(String key) =>',
              '      $flagFallback;',
            ],
          ],
          if (readsOwn || handsDown) ...[
            '',
            '  void dispose() {',
            if (state.inController)
              for (final dispose in disposes) '    $dispose',
            if (flagged) ...[
              '    for (final n in _flags.values) {',
              if (emittedLocalHoverNotifier) '      $localHoverClass.cancel(n);',
              if (emittedLocalPressNotifier) '      $localPressClass.cancel(n);',
              '      n.dispose();',
              '    }',
            ],
            '  }',
          ],
          '}',
        ].join('\n'),
      );
    }
    if (handsDown) {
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
      final hoverDecl = hoverRegionSource(
        className: localHoverClass,
        public: false,
        withNotifier: emittedLocalHoverNotifier,
        withCursor: emittedLocalHoverCursor,
        withCancel: emitLocalHoverCancel,
      );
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
  }

  /// Drops the widgets, animations and hoisted values that the screen does not come
  /// to, which would ask for state and are never built. Says what the code of the
  /// rest holds: the names in the screen's own build, the names in that of its
  /// widgets, and the calls by what they call.
  ({Set<String> screen, Set<String> widgets, Map<String, List<Call>> calls}) _retainReached() {
    final declared = <String, (List<X> code, Map<X, X> subst)>{
      for (final d in _defs)
        d.name: ([d.body, for (final field in d.localDisclosures) Lit(field.initialExpr)], d.subst),
      for (final anim in _animWidgetDefs) anim.cls: (anim.emittedRoots, const {}),
      for (final data in _dataDecls) data.name: (data.items, const {}),
      for (final (name, record) in _toneDecls) name: ([record], const {}),
    };
    final screen = <String>{}, widgets = <String>{};
    final calls = <String, List<Call>>{};
    final reached = <String>{};
    final namesIn = <String, Set<String>>{};
    final pending = [
      (code: [_tree!, ?_textBase, ?_textBaseDark], subst: const <X, X>{}, names: screen),
    ];
    void reach(String name) {
      if (declared[name] case (final code, final subst)? when reached.add(name)) {
        pending.add((code: code, subst: subst, names: widgets));
      }
    }

    while (pending.isNotEmpty) {
      final (:code, :subst, :names) = pending.removeLast();
      final seenCalls = Set<X>.identity();
      void scanCalls(X x) {
        if (subst[x] case final to? when !identical(to, x)) {
          scanCalls(to);
          return;
        }
        if (!seenCalls.add(x)) return;
        if (x is Call) {
          calls.putIfAbsent(x.name.split('<').first, () => []).add(x);
          reach(x.name);
        }
        x.forEachChild(scanCalls);
      }

      for (final root in code) {
        _readsCode(root, (source) {
          if (source.isNotEmpty) {
            final found = namesIn[source] ??= dartCodeReferencedIdentifiers(source);
            names.addAll(found);
            found.forEach(reach);
          }
          return false;
        }, subst: subst);
        scanCalls(root);
      }
    }
    _defs.removeWhere((d) => !reached.contains(d.name));
    _animWidgetDefs.removeWhere((anim) => !reached.contains(anim.cls));
    _dataDecls.removeWhere((data) => !reached.contains(data.name));
    _toneDecls.removeWhere((tone) => !reached.contains(tone.$1));
    return (screen: screen, widgets: widgets, calls: calls);
  }

  /// [root] with code that reads [to] where it read [from].
  X _redirectReads(X root, String from, String to) {
    String redirect(String code) => SharedComponents.rewriteCallSites(code, const {}, expressions: {from: to});
    return rewriteTree(
      root,
      (_) => null,
      onCopyRef: _inheritRefOrigin,
      after: (_, node) => switch (node) {
        Lit l when l.stringValue == null && l.code.contains(from) => Lit(
          redirect(l.code),
          k: l.k,
          hostExpr: l.hostExpr,
        ),
        Param p when p.name.contains(from) => Param(redirect(p.name)),
        Then t when t.suffix.contains(from) => Then(t.target, redirect(t.suffix)),
        Cond c when c.test.contains(from) => c.withParts(
          c.testExpr.mapExpressions(redirect),
          c.item,
          disjointTags: c.disjointTags,
          emitterOwned: c.emitterOwned,
        ),
        ForX f when f.countExpr?.contains(from) ?? false => ForX.indexed(f.binder, redirect(f.countExpr!), f.body),
        Call c when c.hostCall && c.name.contains(from) =>
          Call(redirect(c.name), pos: c.pos, named: c.named, ctorConst: c.ctorConst, hostCall: true)
            ..why = c.why
            ..sourceNode = c.sourceNode,
        _ => node,
      },
    );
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

  static List<String> _splitLogical(String expression, String op) =>
      splitDartTopLevelBinary(expression, op.trim()) ?? [expression];

  /// Strips `context.isDark` from every top-level `||` term of [cond], returning
  /// the residual condition when every term is a conjunction containing
  /// `context.isDark` and at least one other conjunct, or null otherwise.
  static String? _stripDarkConjunct(String cond) {
    final orTerms = _splitLogical(cond.trim(), ' || ');
    final strippedTerms = <String>[];
    for (final rawTerm in orTerms) {
      final term = stripOuterDartParens(rawTerm);
      final andParts = _splitLogical(term, ' && ');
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

  static final _notEqualRx = RegExp(r"^([A-Za-z_][A-Za-z0-9_.]*)\s*!=\s*(-?\d+|'[^']*'|[A-Za-z_][A-Za-z0-9_.]*)$");

  /// [_foldStateArms] where each test is code, with what the tests say of each
  /// other left out: arms that cannot show, arms that show what the next one
  /// would, and a test made twice for the two colour schemes.
  ///
  /// [same] compares two values as the widget they stand in writes them.
  /// [discard] is given each value that is left out, so the caller can retire
  /// the keys of [subst] that only this value held. The result is
  /// [conditional] where it still tests a state.
  ({X value, bool conditional}) _foldStateTests(
    X base,
    Iterable<(String, X)> arms, {
    required Map<X, X> subst,
    required bool Function(X, X) same,
    required void Function(X) discard,
  }) {
    final live = <(String, X)>[];
    for (final (test, value) in arms) {
      switch (test) {
        case 'false':
          discard(value);
        case 'true':
          discard(base);
          for (final (_, hidden) in live) {
            discard(hidden);
          }
          live.clear();
          base = value;
        default:
          final repeated = live.indexWhere((arm) => arm.$1 == test);
          if (repeated >= 0) discard(live.removeAt(repeated).$2);
          live.add((test, value));
      }
    }
    while (live.isNotEmpty && same(live.first.$2, base)) {
      discard(live.removeAt(0).$2);
    }
    for (var i = live.length - 1; i > 0; i--) {
      final (test, value) = live[i];
      final (weakerTest, weakerValue) = live[i - 1];
      if (!same(value, weakerValue)) continue;
      discard(weakerValue);
      live
        ..removeAt(i)
        ..[i - 1] = (_mergeOrCond(test, weakerTest), value);
    }

    X byScheme(X light, X dark) {
      if (same(light, dark)) {
        discard(dark);
        return light;
      }
      // Equal defaults at a position can stand for different arguments.
      // Another occurrence keeping a key live says nothing about this one.
      if (touches(light, subst) || touches(dark, subst)) {
        return Call(darkScheme, pos: [light, dark], ctorConst: false);
      }
      return _dark(light, dark);
    }

    // `dark && p ? d : p ? l : base` is `p ? (dark ? d : l) : base`, also
    // where a run of such arms follows the same run without the scheme.
    bool pairSchemes() {
      for (var end = live.length; end >= 2; end--) {
        for (var n = end ~/ 2; n >= 1; n--) {
          final dark = end - n, light = dark - n;
          final paired = Iterable<int>.generate(n)
              .every((k) => _stripDarkConjunct(live[dark + k].$1) == live[light + k].$1);
          if (!paired) continue;
          for (var k = 0; k < n; k++) {
            final (test, value) = live[light + k];
            live[light + k] = (test, byScheme(value, live[dark + k].$2));
          }
          live.removeRange(dark, end);
          return true;
        }
      }
      return false;
    }

    while (pairSchemes()) {}
    if (live.firstOrNull?.$1 == darkScheme) base = byScheme(base, live.removeAt(0).$2);

    // `x.value != k ? b : a` is `x.value == k ? a : b`, so a control that
    // starts on is written as its siblings that start off are.
    _StateArm armOf(String test, X value) => switch (live.length == 1 ? _notEqualRx.firstMatch(test.trim()) : null) {
      final m? => (flag: Param('${m[1]!} == ${m[2]!}'), on: false, value: value),
      null => (flag: Param(test), on: true, value: value),
    };
    return (
      value: _foldStateArms(base, [for (final (test, value) in live) armOf(test, value)]),
      conditional: live.isNotEmpty,
    );
  }

  /// Rewrites all that the screen is written from. [rewrite] is given the widget
  /// that a body belongs to, and a set to add the nodes to that stand for a
  /// parameter of it and are left out for good. No result is put in place
  /// before all of them are there.
  void _rewriteCode(X Function(X root, _Def? d, Set<X> consumed) rewrite) {
    X rewriteFree(X root) => rewrite(root, null, Set.identity());
    final tree = _tree;
    final nextTree = tree == null ? null : rewriteFree(tree);
    final bodies = [
      for (final d in _defs)
        () {
          final consumed = Set<X>.identity();
          return (d, rewrite(d.body, d, consumed), consumed);
        }(),
    ];
    final lists = [
      for (final data in _dataDecls) (data, [for (final row in data.items) rewriteFree(row)]),
    ];
    final tones = [for (final (name, record) in _toneDecls) (name, rewriteFree(record) as RecordX)];
    final anims = [
      for (final anim in _animWidgetDefs)
        (anim, rewriteFree(anim.builderBody), [for (final track in anim.tracks) track.rewrite(rewriteFree)]),
    ];

    _tree = nextTree;
    for (final (d, body, consumed) in bodies) {
      d.installBody(body, consumed: consumed);
    }
    for (final (data, rows) in lists) {
      _replaceRows(data, rows: rows);
    }
    _toneDecls.setAll(0, tones);
    for (final (anim, body, tracks) in anims) {
      anim
        ..builderBody = body
        ..tracks = tracks;
    }
  }

  /// Gives the hoisted list [data] other [rows], and returns what now declares
  /// it. The list it was made from may still stand in the code elsewhere, so the
  /// rows of that one are left as they are.
  _DataDecl _replaceRows(
    _DataDecl data, {
    required List<X> rows,
    String? elementType,
    List<(String, String, String)>? columns,
  }) => _dataDecls[_dataDecls.indexOf(data)] = _DataDecl(
    data.name,
    elementType ?? data.elementType,
    rows,
    columns ?? data.params,
    data.sources,
  );

  /// Drops what a widget takes and what a hoisted row holds that no code reads
  /// any more, with what the uses of the widget pass for it.
  void _dropUnreadInputs() {
    // What was passed for one may have been the last to read another.
    while (_dropUnreadParams()) {}
    _dropUnreadRowFields();
  }

  bool _dropUnreadParams() {
    final unread = <String, Set<String>>{};
    for (final d in _defs) {
      final names = {for (final (name, _) in d.params) name}..removeAll(d.owners.values);
      bool allRead(String code) {
        if (names.any(code.contains)) names.removeAll(dartCodeReferencedIdentifiers(code));
        return names.isEmpty;
      }

      if (names.isNotEmpty &&
          !d.localDisclosures.any((field) => allRead(field.initialExpr)) &&
          !_readsCode(d.body, allRead, subst: d.subst)) {
        unread[d.name] = names;
      }
    }
    if (unread.isEmpty) return false;
    X stripDropped(X root, Map<X, X> subst, Set<X> consumed) => rewriteTree(
      root,
      (x) => subst.containsKey(x) ? x : null,
      onCopyRef: _inheritRefOrigin,
      after: (before, node) {
        if (before is! Call || node is! Call || node.hostCall) return node;
        final dropped = unread[node.name]?.where(node.named.containsKey).toSet() ?? const {};
        if (dropped.isEmpty) return node;
        for (final name in dropped) {
          _consumeKeys(before.named[name], subst, consumed);
        }
        return node.rebuild(named: {...node.named}..removeWhere((name, _) => dropped.contains(name)));
      },
    );
    _rewriteCode((root, d, consumed) => stripDropped(root, d?.subst ?? const {}, consumed));
    for (final d in _defs) {
      if (d.subst.isNotEmpty) {
        for (final key in d.subst.keys.toList()) {
          final before = d.subst[key]!;
          final after = stripDropped(before, const {}, Set.identity());
          if (!identical(before, after)) d.subst[key] = after;
        }
      }
      if (unread[d.name] case final names?) {
        d.params.removeWhere((param) => names.contains(param.$1));
        d.recordFields.removeWhere((name, _) => names.contains(name));
      }
    }
    return true;
  }

  void _dropUnreadRowFields() {
    if (_dataDecls.isEmpty) return;
    final dataByName = {for (final data in _dataDecls) data.name: data};
    final read = <(String, String)>{};
    final escaped = <String>{};
    // Inspect the body as a collection element in the owner's bindings.
    // This handles Then suffixes, interpolations, and nested loops and
    // closures that shadow the row, including inside embedded Dart.
    _rewriteCode((root, d, _) {
      final subst = d?.subst ?? const <X, X>{};
      return rewriteTree(
        root,
        (x) => subst.containsKey(x) ? x : null,
        onCopyRef: _inheritRefOrigin,
        after: (_, node) {
          if (node is! ForX || node.data is! Lit || node.binder.isEmpty) return node;
          final list = (node.data! as Lit).code;
          final data = dataByName[list];
          if (data == null) return node;
          final body = node.body.render(RenderContext(subst: subst));
          final parsed = parseString(content: 'final _ = [\n$body\n];', throwIfDiagnostics: false);
          if (parsed.errors.isNotEmpty) {
            escaped.add(list);
            return node;
          }
          final projections = _RowProjections();
          parsed.unit.accept(projections);
          var used = false;
          for (final ref in dartUnitFreeRefs(parsed.unit)) {
            if (ref.name != node.binder) continue;
            used = true;
            final field = projections.fields[ref.offset];
            if (field == null) {
              escaped.add(list);
            } else {
              read.add((list, field));
            }
          }
          if (node case ForX(indexBinder: null || '', countExpr: null) when !used) {
            return ForX.repeat(data.items.length, node.body);
          }
          return node;
        },
      );
    });
    for (final data in _dataDecls.toList()) {
      if (escaped.contains(data.name) || data.items.isEmpty || data.items.first is! RecordX) continue;
      final fields = [for (final (name, _) in (data.items.first as RecordX).fields) name];
      final dead = {
        for (final name in fields)
          if (!read.contains((data.name, name))) name,
      };
      if (dead.isEmpty || dead.length == fields.length) continue;
      final type = data.elementType.trim();
      if (!type.startsWith('({') || !type.endsWith('})')) continue;
      final kept = [
        for (final part in _topLevelParts(type.substring(2, type.length - 2)))
          if (!dead.contains(part.substring(part.lastIndexOf(' ') + 1).trim())) part,
      ];
      _replaceRows(
        data,
        elementType: '({${kept.join(', ')}})',
        columns: [
          for (final column in data.params)
            if (!dead.contains(column.$1)) column,
        ],
        rows: [
          for (final row in data.items)
            RecordX([
              for (final (name, value) in (row as RecordX).fields)
                if (!dead.contains(name)) (name, value),
            ]),
        ],
      );
    }
  }

  /// Whether two values are written alike in [d], whose parameters stand for
  /// some of their nodes, or on the screen where [d] is null.
  bool Function(X, X) _sameWithin(_Def? d) {
    if (d == null || d.subst.isEmpty) return _same;
    final context = RenderContext(subst: d.subst, silent: d.silent);
    return (a, b) => a.render(context) == b.render(context);
  }

  /// Adds the keys of [subst] that [x] holds to [consumed].
  static void _consumeKeys(X? x, Map<X, X> subst, Set<X> consumed) {
    if (x == null || subst.isEmpty) return;
    walkTree(x, (node) {
      if (!subst.containsKey(node)) return true;
      consumed.add(node);
      return false;
    });
  }

  /// What a toggle does to the state itself, where [action] is about a key
  /// that may negate it: to enter `:not(:open)` is to close. A checkbox or a
  /// radio button is always asked for by what it becomes.
  static String _actionOnState(PseudoClause key, String action) =>
      !key.negated || !const {'open', 'modal', 'popover-open'}.contains(key.name)
      ? action
      : switch (action) {
          'open' => 'close',
          'close' => 'open',
          _ => action,
        };

  /// The statement that runs [action] on the bool [target], a field to change
  /// in [setState] or a notifier's value, and what tells its new value.
  static ({String stmt, String state}) _changeBool(String action, String target, {bool setState = false}) {
    final value = switch (action) {
      'open' => 'true',
      'close' => 'false',
      _ => '!$target',
    };
    final change = '$target = $value';
    return (stmt: setState ? 'setState(() => $change);' : '$change;', state: value == '!$target' ? target : value);
  }

  /// What a toggle tells of its new state, or null where nothing listens: a
  /// tap that no parameter stands for and no author named is a placeholder.
  static X? _changeListener(X? onChanged, Map<X, X> subst) {
    final listener = subst[onChanged] ?? onChanged;
    return listener is Tap && !listener.explicit ? null : listener;
  }

  /// A field name for the state [atom] of an element, free in [d].
  String _claimStateField(_Def d, String atom) {
    final base = switch (atom) {
      'hover' => '_hovered',
      'active' => '_pressed',
      'focus' => '_focused',
      'focus-visible' => '_focusVisible',
      'focus-within' => '_focusWithin',
      'checked' => _authoredStateField(d) ?? '_checked',
      'open' || 'popover-open' => '_open',
      'aria-expanded' => '_expanded',
      'aria-selected' => '_selected',
      _ => '_toggled',
    };
    final taken = _membersOf(d);
    var name = base;
    for (var n = 2; taken.contains(name); n++) {
      name = '$base$n';
    }
    return name;
  }

  /// How the code of [d] names its parameter [name], or a field of one.
  static String _memberCode(_Def? d, String name) =>
      d != null && d.isStateful && d.params.any((p) => p.$1 == name.split('.').first) ? 'widget.$name' : name;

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

  /// Count active uses from the screen, following calls into their bodies.
  /// Two visits suffice, including shared DAG edges and recursive calls. A
  /// loop body already represents multiple uses, as do the bodies it calls.
  Set<_Def> _repeatedDefinitions() {
    final definitions = {for (final d in _defs) d.name: d};
    final seen = <(_Def?, X)>{}, repeated = <(_Def?, X)>{};
    final result = <_Def>{};
    void visit(X x, _Def? owner, bool many) {
      final key = (owner, x);
      many = !seen.add(key) || many;
      if (many && !repeated.add(key)) return;
      if (owner?.subst[x] case final arg? when !identical(arg, x)) return visit(arg, owner, many);
      if (x is ForX) {
        if (x.data case final data?) visit(data, owner, many);
        visit(x.body, owner, true);
        return;
      }
      if (x is Call && !x.hostCall) {
        final d = definitions[x.name];
        if (d != null) {
          if (many || seen.contains((d, d.body))) result.add(d);
          visit(d.body, d, many);
        }
      }
      x.forEachChild((child) => visit(child, owner, many));
    }

    if (_tree case final root?) visit(root, null, false);
    for (final row in _hoistedRows) {
      visit(row, null, true);
    }
    return result;
  }

  /// Pass 0c: Lowers self-contained ungrouped `StateToggle`s whose owner is only
  /// referenced inside a single `_Def` (for instance a pure-CSS switch inside a
  /// hidden tab panel whose sr-only `<input>` was omitted) directly into a local
  /// `bool` field + `setState` on that `_Def`.
  ///
  /// One field holds the state of one element. An owner that a loop repeats,
  /// that another widget is handed, or that has a read or a toggle this cannot
  /// write in full is left to the rest of [_eliminateCssStates].
  void _lowerDefSelfContainedToggles(Map<String, Map<String, _SimpleTiming>> motionByEl, Set<_Def> repeatedDefs) {
    final groupOwners = stateGroupOwners(_stateGroups.values).toSet();
    final animOwners = {for (final spec in _animSpecs.values) spec.ownerName};
    final defNames = {for (final d in _defs) d.name};
    final ownerParams = {for (final d in _defs) d.name: d.owners.values.toSet()};

    // Where every named owner appears across `_tree` and `_defs`.
    final ownerDefs = <String, Set<_Def?>>{};
    final ownerBlocked = <String>{};
    final ownerToggles = <String, PseudoClause>{};

    String expandHolderKey(String key, String? holder) =>
        (holder != null && ParsedStateKey.parse(key).hasLocal) ? Emitter._expandShortKey(holder, key) : key;

    void scan(X root, _Def? def) {
      // What a loop shares with a place outside it is repeated too. The loop
      // may come second: it visits again what was only met outside one.
      final visited = Map<X, bool>.identity();
      void walk(X x, {required bool inLoop}) {
        if (def != null && def.subst.containsKey(x)) return;
        if (visited[x] case final before? when before || !inLoop) return;
        visited[x] = inLoop;
        void mark(String owner) {
          (ownerDefs[owner] ??= <_Def?>{}).add(def);
          if (inLoop) ownerBlocked.add(owner);
        }

        void block(String owner) {
          mark(owner);
          ownerBlocked.add(owner);
        }

        void markKey(String key) => ParsedStateKey.parse(key).names.forEach(mark);
        void blockKey(String key) {
          ParsedStateKey.parse(key).names.forEach(block);
          if (_isStateOwner(key)) block(key);
        }

        imperativeStateReferences(x).forEach(blockKey);
        switch (x) {
          case ForX f:
            if (f.data case final data?) walk(data, inLoop: inLoop);
            walk(f.body, inLoop: true);
            return;
          case Call c when c.name == 'StateOwner':
            if (quotedStateText(c.named['id']) case final owner?) block(owner);
          case Call c when c.name == 'StateToggle':
            final key = c.named['group'] == null ? quotedStateText(c.named['toggle']) : null;
            final listener = _changeListener(c.named['onChanged'], def?.subst ?? const {});
            final writable = key != null && !key.contains(' ') && (listener == null || listener is Param);
            if (writable ? StateClause.parse(key) : null case OwnerClause(owner: final owner?, single: final pseudo?)
                when !owner.startsWith('~') && !pseudo.isTarget) {
              mark(owner);
              if ((ownerToggles[owner] ??= pseudo).source != pseudo.source) ownerBlocked.add(owner);
            } else {
              stateReferences(c).forEach(blockKey);
            }
          case Call(:final stateMap?, :final stateHolder):
            for (final key in stateMap.keys) {
              markKey(expandHolderKey(key, stateHolder));
            }
          case Call(isStateRead: true, :final stateHolder) && final read when read.pos.isNotEmpty:
            // The variants differ in the map itself.
            walkTree(read.pos.last, (sub) {
              if (sub is MapX) sub.keys.map((key) => expandHolderKey(key, stateHolder)).forEach(blockKey);
              return true;
            });
          case Call c:
            stateReferences(c, ownerParams: ownerParams[c.name] ?? const {}).forEach(blockKey);
          case MapX m:
            m.keys.forEach(markKey);
          case Cond c:
            stateTests(c.test).forEach(markKey);
          default:
        }
        x.forEachChild((child) => walk(child, inLoop: inLoop));
      }

      walk(root, inLoop: false);
    }

    if (_tree != null) scan(_tree!, null);
    for (final d in _defs) {
      scan(d.body, d);
    }

    for (final MapEntry(key: owner, value: toggle) in ownerToggles.entries) {
      if (groupOwners.contains(owner) ||
          animOwners.contains(owner) ||
          ownerBlocked.contains(owner) ||
          _autoPopoverOwners.contains(owner) ||
          _escapeDialogOwners.contains(owner)) {
        continue;
      }
      final d = ownerDefs[owner]!.singleOrNull;
      if (d == null || d.owners.containsKey(owner) || repeatedDefs.contains(d)) continue;

      final onKey = '$owner:${toggle.source}', darkKey = 'scheme:dark $onKey';
      bool isOwnKey(String key) => key == onKey || key == darkKey;
      bool mentionsOwner(String key) => ParsedStateKey.parse(key).names.contains(owner);
      List<String> keysOf(Call read) => [
        for (final key in read.stateMap?.keys ?? const <String>[]) expandHolderKey(key, read.stateHolder),
      ];

      // Leave the owner alone unless every read of it can be written below, so
      // that none is orphaned.
      final orphans = anyInTree(
        d.body,
        (x) => switch (x) {
          Call c => keysOf(c).any(mentionsOwner) && !keysOf(c).every(isOwnKey),
          Cond c => stateTests(c.test).any((key) => mentionsOwner(key) && !isOwnKey(key)),
          _ => false,
        },
        skip: d.subst.containsKey,
      );
      if (orphans) continue;

      final field = _claimStateField(d, toggle.name);
      d.localDisclosures.add(_LocalDisclosureSlot(field, '${toggle.negated}'));
      final on = toggle.negated ? '!$field' : field, off = toggle.negated ? field : '!$field';

      final consumed = Set<X>.identity();
      void discard(X x) => _consumeKeys(x, d.subst, consumed);
      X? lower(X x, _Def d, X Function(X, _Def) visit) {
        if (d.subst.containsKey(x)) return x;
        switch (x) {
          case Call c when c.name == 'StateToggle' && quotedStateText(c.named['toggle']) == onKey:
            final action = _actionOnState(toggle, quotedStateText(c.named['action']) ?? 'toggle');
            final (:stmt, :state) = _changeBool(action, field, setState: true);
            final notify = switch (_changeListener(c.named['onChanged'], d.subst)) {
              Param listener => ' ${_memberCode(d, listener.name)}?.call($state);',
              _ => '',
            };
            for (final MapEntry(:key, :value) in c.named.entries) {
              if (key != 'child') discard(value);
            }
            return _statePress(
              Lit('() { FocusManager.instance.primaryFocus?.unfocus(); $stmt$notify }', k: false),
              visit(c.named['child'] ?? Call('SizedBox.shrink'), d),
            );
          case Call c when keysOf(c).any(isOwnKey):
            return _foldStateTests(
              visit(c.pos[c.pos.length - 2], d),
              [
                for (final (i, key) in keysOf(c).indexed)
                  (key == darkKey ? '(context.isDark && $on)' : on, visit(c.stateMap!.items[i], d)),
              ],
              subst: d.subst,
              same: _sameWithin(d),
              discard: discard,
            ).value;
          case Call c when _isWrapSafeWidget(c, defNames):
            // A property that changes with the state moves as the element's
            // transition says.
            _SimpleTiming? timing;
            for (final MapEntry(:key, :value) in c.named.entries) {
              if (key == 'child' || key == 'children' || value is! Call || !keysOf(value).any(isOwnKey)) continue;
              final motion = motionByEl[value.stateHolder];
              for (final k in value.stateMap!.keys) {
                timing ??= motion?[expandHolderKey(k, value.stateHolder)] ?? motion?[k];
              }
            }
            if (timing == null || timing.isInstant) return null;
            return _upgradeToImplicitAnimated(c.mapChildren((child) => visit(child, d)) as Call, timing);
          case Cond c when stateTests(c.test).any(isOwnKey):
            final test = c.testExpr.mapExpressions(
              (code) => rewriteStateTests(
                code,
                (key) => key == onKey ? on : (key == darkKey ? '(context.isDark && $on)' : null),
                negated: (key) => key == onKey ? off : (key == darkKey ? '!(context.isDark && $on)' : null),
              ),
            );
            return c.withParts(test, visit(c.item, d), disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
          default:
            return null;
        }
      }

      d.installBody(rewriteActiveDag(d.body, d, lower, onCopyRef: _inheritRefOrigin), consumed: consumed);
    }
  }

  /// Phase 4: Lowers all `context.keyframes('anim:<owner>', ...)` calls into
  /// clean per-element `StatefulWidget`s using `SingleTickerProviderStateMixin`,
  /// `AnimationController`, `TweenSequence`, and `AnimatedBuilder` (respecting
  /// `MediaQuery.disableAnimationsOf(context)`, finite iteration counts, and
  /// reactive `animation-play-state: paused`).
  ///
  /// Each body gets nodes of its own for what changes in it, since what one
  /// widget builds in the closure of an animation is not in scope in another.
  void _lowerKeyframesToStatefulWidgets({
    required String scopeClass,
    required X Function(X animation, X paused) listenForPauses,
    Map<(_Def, String), Set<String>> passedOwners = const {},
  }) {
    if (_animSpecs.isEmpty &&
        _anims.isEmpty &&
        !_codeRoots.any(
          (entry) => anyInTree(entry.$1, (x) => x is Call && x.name == 'context.keyframes', skip: entry.$2.containsKey),
        )) {
      return;
    }

    final specByKey = <String, _AnimSpec>{for (final e in _animSpecs.entries) _sk(e.key): e.value};
    final animClassNames = DartNames(_libraryReservedNames());
    final reusableBuilderAnims = <(_AnimationPlayback, bool, String, String), _AnimWidgetDef>{};
    final defNames = {for (final d in _defs) d.name};
    final outerAnimTrackRx = RegExp(r'^_track\d+\.evaluate\(_controller\)$');
    var kfParamSeq = 0;

    X? animKeyOf(X x) => x is Call && x.name == 'context.keyframes' ? x.pos.firstOrNull : null;

    X lowerIn(_Def? d, X root, Set<X> consumed) {
      final subst = d?.subst ?? const <X, X>{};
      final same = _sameWithin(d);
      if (!anyInTree(root, (x) => animKeyOf(x) != null, skip: subst.containsKey)) return root;

      bool matches(X x, X key) {
        final other = animKeyOf(x);
        return other != null && (identical(other, key) || same(other, key));
      }

      bool animates(X x, X key) => anyInTree(x, (n) => matches(n, key), skip: subst.containsKey);
      final localNames = {
        'widget',
        'child',
        if (d != null) ...{
          for (final (name, _) in d.params) name,
          for (final local in d.localDisclosures) local.fieldName,
          for (final local in d.localStates) ...local.fieldNames,
          for (final group in d.localGroups) group.fieldName,
        },
      };
      walkTree(root, (node) {
        if (subst.containsKey(node)) return false;
        if (node is ForX) localNames.addAll(node.binders);
        if (node is Fn) localNames.addAll(node.binders);
        return true;
      });
      localNames.remove('context');

      // A base and its stops are expressions in the scope of the property,
      // including loop and callback binders. Only closed expressions can
      // become fields of a different widget.
      bool readsLocal(X value) => _readsCode(
        value,
        (code) => localNames.any((name) => code.contains(name) && dartExprRefsIdentifier(code, name)),
      );
      bool dependsOnOwner(X value) =>
          touches(value, subst) || anyInTree(value, (x) => animKeyOf(x) != null || x is Tap) || readsLocal(value);

      /// The key of the first animation in [x] that no nested wrap-safe widget
      /// is there to lower: wrap-safe containers (`FlexLine`, `Tracks`,
      /// `Stack`, `Row`, `Column`) catch keyframes living on direct
      /// non-wrap-safe children (`FlexCell`, `TrackCell`, `Positioned`,
      /// `Expanded`, `Flexible`) while leaving nested wrap-safe widgets to
      /// lower their own keyframes tightly.
      X? directAnimKey(X x) {
        X? key;
        walkTree(x, (n) {
          if (key != null || subst.containsKey(n)) return false;
          if (n is! Call) return true;
          if (n.name == 'context.keyframes') {
            key = animKeyOf(n);
            return false;
          }
          return !_isWrapSafeWidget(n, defNames);
        });
        return key;
      }

      /// The animation that [c] lowers. One among its direct values comes
      /// first, so builder closures (`ListenableBuilder`, `LayoutBuilder`,
      /// `Builder`, etc.) and widget slots never steal keyframes owned by a
      /// descendant wrap-safe widget. Then one `inChild`: on a direct
      /// non-wrap-safe child, or in a value callback
      /// (`ShaderMask.shaderCallback`) that has no closer wrap-safe ancestor.
      ({X key, bool inChild})? animOf(Call c) {
        bool isChild(MapEntry<String, X> e) => const {'child', 'children', 'builder'}.contains(e.key) || e.value is Fn;
        for (final value in [
          ...c.pos,
          for (final e in c.named.entries)
            if (!isChild(e)) e.value,
        ]) {
          if (directAnimKey(value) case final key?) return (key: key, inChild: false);
        }
        for (final e in c.named.entries.where(isChild)) {
          if (directAnimKey(e.value) case final key?) return (key: key, inChild: true);
        }
        return null;
      }

      /// Whether [x] reads what an enclosing `_AnimWidgetDef` has in scope.
      bool readsOuterAnim(X x) => anyInTree(
        x,
        (n) => switch (n) {
          Lit l => l.code == 'child!' || outerAnimTrackRx.hasMatch(l.code),
          Call c => c.name == '__kfValue',
          _ => false,
        },
        skip: subst.containsKey,
      );

      X lowerWidget(Call target, X animKey, X Function(X) lower, {required bool useBuilder}) {
        // Walk down the single-child wrapper chain (`Transform -> Opacity ->
        // SizedBox -> DecoratedBox -> child`) so ALL keyframe tracks belonging to
        // the same `animKey` share ONE `AnimationController` and the static
        // innermost `child` is lifted once into `AnimatedBuilder.child`!
        // When `useBuilder` is true (keyframes on non-wrap-safe children like
        // `FlexCell`/`TrackCell`/`Positioned`, or inside an extracted `_Def` that
        // may capture enclosing parameters/locals), keep `target` inline inside a
        // typed `builder: (context, kf1, ...) => ...` closure so every lexical
        // binding stays in scope and `ParentDataWidget` hierarchy stays intact.
        Call? liftOwner;
        X? liftedChild;
        Call? wrapper = useBuilder ? null : target;
        while (wrapper != null) {
          final child = wrapper.named['child'];
          if (child != null && !animates(child, animKey)) {
            liftOwner = wrapper;
            liftedChild = lower(child);
            break;
          }
          wrapper = child is Call && child is! Sel && _isWrapSafeWidget(child, defNames) ? child : null;
        }

        final tracks = <_AnimationTrack>[];
        final builderParams = <String>[];
        X? readPaused;
        final replaced = rewriteActiveDag(target, null, (x, _, visit) {
          if (subst.containsKey(x)) return x;
          if (x is! Call) return null;
          if (matches(x, animKey)) {
            _consumeKeys(x.pos.first, subst, consumed);
            if (readPaused != null) _consumeKeys(x.named['paused'], subst, consumed);
            readPaused ??= x.named['paused'];
            final field = '_track${tracks.length + 1}';
            final offsets = [for (final o in (x.pos[2] as ListX).items) double.tryParse((o as Lit).code) ?? 0.0];
            final values = (x.pos[3] as ListX).items;
            final curves = x.pos.length > 4 && x.pos[4] is ListX
                ? [for (final cv in (x.pos[4] as ListX).items) (cv as Lit).code]
                : List<String>.filled(offsets.length, 'null');
            final base = x.pos[1];
            final track = (field: field, offsets: offsets, values: values, curves: curves, base: base);
            final info = track.tween;
            final capture = info == null || dependsOnOwner(base) || values.any(dependsOnOwner);
            final Lit progress;
            if (useBuilder) {
              builderParams.add('kf${++kfParamSeq}');
              progress = Lit(builderParams.last, k: false);
            } else {
              progress = Lit('$field.evaluate(_controller)', k: false);
            }
            if (capture) {
              // Only the eased segment position crosses the boundary. The
              // endpoint expressions remain ordinary IR in their original
              // lexical scope, including nested animation reads.
              tracks.add((
                field: field,
                offsets: offsets,
                curves: curves,
                base: const Lit('0'),
                values: [for (final (i, _) in values.indexed) Lit('$i')],
              ));
              if (info == null || !info.nullable) _consumeKeys(base, subst, consumed);
              return _evaluateInOwner(track, progress, subst);
            }
            tracks.add(track);
            if (!useBuilder && info.nullable) {
              return Call('__kfValue', pos: [Lit(field, k: false), base], ctorConst: false);
            }
            return progress;
          }
          if (!identical(x, liftOwner)) return null;
          return x.rebuild(
            pos: [for (final p in x.pos) visit(p, null)],
            named: {
              for (final e in x.named.entries)
                e.key: e.key == 'child' ? const Lit('child!', k: false) : visit(e.value, null),
            },
          );
        }, onCopyRef: _inheritRefOrigin);

        // Lower any keyframes belonging to OTHER elements nested inside the body
        // (e.g. staggered sibling `FlexCell` bars or a spinning badge inside a card).
        final lowered = lower(replaced);
        // Moved out of the screen, it has a scope to read the controller from.
        final builderBody = useBuilder ? lowered : _redirectReads(lowered, '_state.', '$scopeClass.of(context).');
        X move(X node) => _redirectReads(node, '_state.', '$scopeClass.of(context).');
        final moved = [for (final track in tracks) track.rewrite(move)];
        final trackSig = [
          for (final tr in moved)
            '${tr.offsets.join(',')}|${tr.curves.join(',')}|${tr.values.map(_exprKey).join(',')}|${_exprKey(tr.base)}',
        ].join(';');
        final bodySig = useBuilder ? 'BUILDER' : 'CHILD:${liftedChild != null}|${_exprKey(builderBody)}';

        X duration(int ms) => ms == 0 ? const Lit('Duration.zero') : Lit('const Duration(milliseconds: $ms)');
        X build(_AnimSpec spec, {X? durationArg, X? delayArg, Iterable<_AnimSpec> variants = const []}) {
          final paused =
              readPaused != null && !touches(readPaused!, subst) && _same(readPaused, Lit('${spec.pausedAtRest}'))
              ? null
              : readPaused;
          final signature = (spec.playback, paused != null, trackSig, bodySig);
          final def = reusableBuilderAnims.putIfAbsent(signature, () {
            final classBase = '_${Emitter._cap(spec.ownerName.replaceFirst(RegExp(r'^_+'), ''))}Anim';
            final cls = animClassNames.claim(classBase);
            return _AnimWidgetDef(
              cls: cls,
              stateCls: animClassNames.claim('${cls}State'),
              spec: spec,
              hasDynamicPause: paused != null,
              hasChild: !useBuilder && liftedChild != null,
              usesBuilder: useBuilder,
              builderBody: useBuilder ? const Lit('const SizedBox.shrink()') : builderBody,
              tracks: moved,
            );
          });
          def.sources.add(spec.source);
          for (final variant in variants) {
            def.sources.add(variant.source);
          }
          if (spec.durationMs != def.spec.durationMs) durationArg ??= duration(spec.durationMs);
          if (spec.delayMs != def.spec.delayMs) delayArg ??= duration(spec.delayMs);
          if (durationArg != null) def.hasDurationParam = true;
          if (delayArg != null) def.hasDelayParam = true;
          final animation = Call(
            def.cls,
            named: {
              'duration': ?durationArg,
              'delay': ?delayArg,
              'paused': ?paused,
              if (useBuilder) 'builder': Fn(['context', ...builderParams].join(', '), builderBody),
              if (!useBuilder) 'child': ?liftedChild,
            },
            ctorConst: !useBuilder && paused == null && liftedChild == null,
          );
          return paused == null ? animation : listenForPauses(animation, paused);
        }

        // Repetition may replace an animation owner by an id parameter. The
        // literal then names the representative only, not every instance.
        final literal = touches(animKey, subst) ? null : quotedStateText(animKey);
        final representative = specByKey[literal];
        final param = d?.owners[representative?.ownerName];
        if (representative != null && param == null) return build(representative);
        final selector = param == null ? animKey : Param(param);
        final owners = param == null || d == null ? null : passedOwners[(d, param)];
        final choices = [
          for (final MapEntry(:key, :value) in specByKey.entries)
            if (owners == null || owners.isEmpty || owners.contains(value.ownerName))
              (param == null ? key : value.ownerName, value),
        ];
        final fallback = representative ?? choices.first.$2;
        X selected(String name) => Then(selector, ' == ${str(name)}');
        if (choices.every((e) => e.$2.playback == fallback.playback)) {
          // Select the differing arguments only. Even a long staggered list
          // shares one copy of the widget and the builder closure.
          X? timing(int Function(_AnimSpec) get) {
            final initial = get(fallback);
            X? value;
            for (final (name, spec) in choices.reversed) {
              if (get(spec) == initial) continue;
              value = Sel('', selected(name), duration(get(spec)), value ?? duration(initial));
            }
            return value;
          }

          return build(
            fallback,
            durationArg: timing((s) => s.durationMs),
            delayArg: timing((s) => s.delayMs),
            variants: choices.map((e) => e.$2),
          );
        }
        var result = build(fallback);
        for (final (name, spec) in choices.reversed) {
          if (identical(spec, fallback)) continue;
          final alternative = build(spec);
          if (!same(result, alternative)) {
            result = Sel('', selected(name), alternative, result);
          }
        }
        return result;
      }

      final result = rewriteActiveDag(root, false, (x, inClosure, visit) {
        if (subst.containsKey(x)) return x;
        if (x is Fn || x is ForX) return x.mapChildren((child) => visit(child, true));
        if (x is! Call || x is Sel) return null;
        final bare = x.name == 'context.keyframes';
        if (!bare && !_isWrapSafeWidget(x, defNames) && !identical(x, root)) return null;
        final anim = bare ? (key: x.pos.first, inChild: true) : animOf(x);
        if (anim == null) return null;
        final literal = touches(anim.key, subst) ? null : quotedStateText(anim.key);
        if (specByKey.isEmpty || literal != null && !specByKey.containsKey(literal)) {
          // An unregistered key has no timeline. Match the runtime default
          // and retain the base in its owner, without private pause metadata.
          stats.gap('unregistered keyframe animation');
          final baseOnly = rewriteTree(x, (node) {
            if (subst.containsKey(node)) return node;
            if (node is! Call || !matches(node, anim.key)) return null;
            _consumeKeys(node, subst, consumed);
            return node.pos[1];
          }, onCopyRef: _inheritRefOrigin);
          return visit(baseOnly, inClosure);
        }
        return lowerWidget(
          x,
          anim.key,
          (part) => visit(part, inClosure),
          useBuilder: anim.inChild || d != null || readsOuterAnim(x) || (inClosure && readsLocal(x)),
        );
      }, onCopyRef: _inheritRefOrigin);
      if (anyInTree(result, (x) => animKeyOf(x) != null, skip: subst.containsKey)) {
        throw StateError('Unlowered keyframe in ${d?.name ?? screenClass}');
      }
      if (unreachableKeys(result, subst.keys.where((k) => !consumed.contains(k))).isNotEmpty) {
        throw StateError('Animation escaped a binding in ${d?.name}');
      }
      return result;
    }

    // Stage new definitions until every owner and every track is valid.
    // No reachable expression can still depend on the runtime registry.
    _rewriteCode((root, d, consumed) => lowerIn(d, root, consumed));
    _animWidgetDefs.addAll(reusableBuilderAnims.values);
  }

  /// The driver interpolates the stop indices with the original segment
  /// weights and curves. Evaluate the pair on either side of that position
  /// here, where parameters, callbacks and row bindings are still in scope.
  X _evaluateInOwner(_AnimationTrack track, Lit position, Map<X, X> subst) {
    final values = track.values;
    if (values.length < 2) return values.firstOrNull ?? track.base;
    final info = track.tween;
    X segment(int i) {
      final a = values[i], b = values[i + 1];
      final t = i == 0 ? position.code : '${position.code} - $i';
      X tween(_KeyframeTween kind, X begin, X end) =>
          Then(Call(kind.constructor, named: {'begin': begin, 'end': end}, ctorConst: false), '.transform($t)');
      X choose(X start, X end) => Sel('', Then(position, ' < ${i + 0.5}'), start, end);
      if (info != null) {
        final value = tween(info, a, b);
        return info.nullable ? Sel('', Then(value, ' == null'), track.base, Then(value, '!')) : value;
      }

      // A zero-radius blur has no filter wrapper in the static tree. Treat
      // that endpoint as the identity filter and interpolate the two sigmas.
      // The children may have different layout wrappers at the two stops.
      Call? blur(X x) {
        if (x is! Call || x.name != 'ImageFiltered' || subst.containsKey(x)) return null;
        final filter = x.named['imageFilter'];
        if (filter is! Call || filter.name != 'ImageFilter.blur' || subst.containsKey(filter)) return null;
        return x.named['child'] == null ? null : filter;
      }

      final from = blur(a), to = blur(b);
      if ((from == null) != (to == null)) {
        final wrapper = (from == null ? b : a) as Call;
        final filter = from ?? to!;
        final child = wrapper.named['child']!;
        X sigma(String key) =>
            tween(_KeyframeTween.number, from?.named[key] ?? const Lit('0'), to?.named[key] ?? const Lit('0'));
        return wrapper.rebuild(
          named: {
            ...wrapper.named,
            'imageFilter': filter.rebuild(
              named: {...filter.named, 'sigmaX': sigma('sigmaX'), 'sigmaY': sigma('sigmaY')},
            ),
            'child': from == null ? choose(a, child) : choose(child, b),
          },
        );
      }
      // Properties without a Flutter interpolator switch discretely at the
      // eased midpoint. Both stops must remain reachable.
      return choose(a, b);
    }

    var out = segment(values.length - 2);
    for (var i = values.length - 3; i >= 0; i--) {
      out = Sel('', Then(position, ' < ${i + 1}'), segment(i), out);
    }
    return out;
  }

  /// Renders a deferred [_AnimWidgetDef] inside `_renderBody` when `ScreenVars`
  /// and `_StyleSheet` are active.
  String _renderAnimWidgetDef(_AnimWidgetDef def, {_StyleSheet? sheet}) {
    final spec = def.spec;
    final ctx = _StyleSheet._cleanCtx(def.cls);

    String renderVal(X x) => (sheet == null ? x : sheet.rewrite(x, ctx: ctx)).emit(_renderContext);

    X resolveFallbacks(X root) => rewriteTree(
      root,
      (x) => x is Call && x.name == '__kfValue' && x.pos.length == 2
          ? Lit('(${(x.pos[0] as Lit).code}.evaluate(_controller) ?? ${renderVal(x.pos[1])})', k: false)
          : null,
    );

    final staticTweens = <String>[];
    final buildTweens = <String>[];
    final localNames = <String, String>{};
    final trackTypes = <String>[];
    final evalArgs = ['context'];
    for (final tr in def.tracks) {
      final info = tr.tween!;
      final type = info.sequenceType;
      trackTypes.add(info.valueType);
      final items = <String>[];
      for (var i = 0; i + 1 < tr.offsets.length; i++) {
        final weight = tr.offsets[i + 1] - tr.offsets[i];
        if (weight <= 0) continue;
        final a = renderVal(tr.values[i]);
        final b = renderVal(tr.values[i + 1]);
        final segCurve = tr.curves[i] == 'null' ? spec.curve : tr.curves[i];
        final curveExpr = segCurve.startsWith('Cubic(') ? 'const $segCurve' : segCurve;
        final rawTween = a == b ? 'ConstantTween<$type>($a)' : '${info.constructor}(begin: $a, end: $b)';
        final chained = curveExpr == 'Curves.linear' ? rawTween : '$rawTween.chain(CurveTween(curve: $curveExpr))';
        items.add('TweenSequenceItem<$type>(tween: $chained, weight: ${fmt(weight)})');
      }
      final initCode = items.isEmpty
          ? 'ConstantTween<$type>(${tr.values.isNotEmpty ? renderVal(tr.values.first) : renderVal(tr.base)})'
          : 'TweenSequence<$type>([${items.join(', ')}])';
      var name = tr.field;
      if (RegExp(r'\b(context|colors|size)\b').hasMatch(stripDartStringsAndComments(initCode))) {
        name = '${tr.field.substring(1)}Tween';
        localNames[tr.field] = name;
        buildTweens.add('    final $name = $initCode;');
      } else {
        staticTweens.add('  static final $name = $initCode;');
      }
      if (def.usesBuilder) {
        final value = '$name.evaluate(anim)';
        evalArgs.add(info.nullable ? '($value ?? ${renderVal(tr.base)})' : value);
      }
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

    final builderFieldType = trackTypes.isEmpty
        ? 'Widget Function(BuildContext context)'
        : 'Widget Function(BuildContext context, ${trackTypes.join(', ')})';
    final defaultMs = spec.durationMs;
    final defaultDelay = spec.delayMs == 0 ? 'Duration.zero' : 'const Duration(milliseconds: ${spec.delayMs})';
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

    var builderCode = 'builder(${evalArgs.join(', ')})';
    if (!def.usesBuilder) {
      builderCode = renameDartExpression(renderVal(resolveFallbacks(def.builderBody)), '_controller', 'anim');
      for (final MapEntry(:key, :value) in localNames.entries) {
        builderCode = renameDartExpression(builderCode, key, value);
      }
    }
    final strippedDeps = stripDartStringsAndComments('${buildTweens.join('\n')}\n$builderCode');
    final needsSize = RegExp(r'\bsize\.').hasMatch(strippedDeps);
    final needsColors = screenVars.usedThemed.isNotEmpty && RegExp(r'\bcolors\.').hasMatch(strippedDeps);
    final colorsExpr = sheet != null
        ? 'styles.${screenVars.colorsClass}.of(context)'
        : '${screenVars.colorsClass}.of(context)';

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

/// The parts of [list], which has commas between them, but for those that stand
/// in brackets of a part (`Map<String, int> of, ({int a, int b}) pair`).
List<String> _topLevelParts(String list) {
  final parts = <String>[];
  var depth = 0, start = 0;
  for (var i = 0; i < list.length; i++) {
    switch (list[i]) {
      case '<' || '(' || '{' || '[':
        depth++;
      case '>' || ')' || '}' || ']':
        depth--;
      case ',' when depth == 0:
        parts.add(list.substring(start, i));
        start = i + 1;
    }
  }
  parts.add(list.substring(start));
  return [
    for (final p in parts)
      if (p.trim() case final part when part.isNotEmpty) part,
  ];
}

/// Exercise the deferred declarations of a synthetic graph.
extension KeyframesGraphForTest on PostStateGraphForTest {
  void hoistSharedTones(IrDef shared) {
    emitter._sharedCalls[shared.name] = _Def(shared.name, shared.params, shared.body, shared.subst, shared.silent);
    emitter._hoistSharedTones();
  }

  void animate(String key, {required String owner, int duration = 200, int delay = 0}) =>
      emitter._animSpecs[key] = _AnimSpec(
        animKey: key,
        source: emitter.page.root,
        ownerName: owner,
        ms: duration,
        delay: delay,
        iterations: 1,
        direction: 'normal',
        fill: 'none',
        curve: 'Curves.linear',
        pausedAtRest: false,
        pauseKeys: const [],
        resumeKeys: const [],
      );

  /// The pass alone, on a graph that has no other states.
  void lowerKeyframes() =>
      emitter._lowerKeyframesToStatefulWidgets(scopeClass: '_Scope', listenForPauses: (animation, _) => animation);
}
