part of 'emitter.dart';

/// Local Flutter state fields owned by a private [StatefulWidget] lowered from
/// a self-contained anonymous [StateOwner].
class _LocalStateSlot {
  _LocalStateSlot({
    required this.suffix,
    required this.hover,
    required this.press,
    required this.focus,
    required this.focusVisible,
    required this.focusWithin,
    this.toggleAtom,
    this.toggleAltAtom,
  });

  final String suffix;
  final bool hover, press, focus, focusVisible, focusWithin;
  final String? toggleAtom;
  final String? toggleAltAtom;

  String get hoverField => '_hovered$suffix';
  String get hoverDevicesField => '_hoverDevices$suffix';
  String get pressField => '_pressed$suffix';
  String get pressPointersField => '_pressPointers$suffix';
  String get focusField => '_focused$suffix';
  String get focusVisibleField => '_focusVisible$suffix';
  String get focusWithinField => '_focusWithin$suffix';
  String get focusNodeField => '_focusNode$suffix';
  String get toggleField {
    final base = switch (toggleAtom) {
      'checked' || 'not(:checked)' => '_checked',
      'open' || 'not(:open)' => '_open',
      'aria-expanded' || 'not(:aria-expanded)' => '_expanded',
      'aria-selected' || 'not(:aria-selected)' => '_selected',
      _ => '_toggled',
    };
    return '$base$suffix';
  }

  bool matchesToggleAtom(String atom) =>
      (toggleAtom != null && atom == toggleAtom) || (toggleAltAtom != null && atom == toggleAltAtom);

  bool get needsFocusNode => focus || focusVisible;
  bool get needsFocusWidget => focus || focusVisible || focusWithin;

  List<String> get fieldNames => [
    if (hover) hoverField,
    if (hover) hoverDevicesField,
    if (press) pressField,
    if (press) pressPointersField,
    if (focus) focusField,
    if (focusVisible) focusVisibleField,
    if (focusWithin) focusWithinField,
    if (toggleAtom != null) toggleField,
    if (needsFocusNode) focusNodeField,
  ];
}

/// Local mutually-exclusive group index field (`var _selected = 0;`) owned by
/// a private [StatefulWidget] lowered from a self-contained [CssStates.groups]
/// entry (e.g. radio group, tab bar, or segmented control).
class _LocalGroupSlot {
  const _LocalGroupSlot(this.fieldName, this.initialIndex);
  final String fieldName;
  final int initialIndex;
}

/// Local boolean disclosure field (`var _open = false;` or
/// `late var _open = widget.open;`) owned by a private [StatefulWidget]
/// lowered from a self-contained `<details>`/`<summary>` toggle.
class _LocalDisclosureSlot {
  _LocalDisclosureSlot(this.fieldName, this.initialExpr, {this.isLate = false});
  final String fieldName;
  final String initialExpr;
  final bool isLate;
  bool isFinal = false;
}

class _SimpleTiming {
  const _SimpleTiming(this.ms, this.curve);
  final int ms;
  final String curve;

  bool get isInstant => ms == 0;

  X durationExpr() => Call('Duration', named: {'milliseconds': Lit('$ms')});

  X curveExpr() {
    if (curve.startsWith('Cubic(') && curve.endsWith(')')) {
      final inner = curve.substring(6, curve.length - 1);
      return Call('Cubic', pos: [for (final p in inner.split(',')) Lit(p.trim())]);
    }
    return Lit(curve);
  }

  @override
  bool operator ==(Object other) => other is _SimpleTiming && ms == other.ms && curve == other.curve;

  @override
  int get hashCode => Object.hash(ms, curve);
}

/// What one stateful lowering may still spend (invariant I5): so many node
/// rewrites and fixpoint rounds ([Options.rewriteFuel]), nested so deep. A
/// lowering writes its result aside and commits it whole, so one that runs out,
/// its rewrite meeting its own output again or its fixpoint gaining nothing, is
/// dropped and the `StateOwner` it was about stays.
class _RewriteFuel {
  _RewriteFuel(this._left);

  /// How deep a rewrite may nest: past any page's tree (the deepest seen is
  /// 72 levels), and well inside the stack.
  static const maxDepth = 500;

  int _left;
  int _depth = 0;

  /// Whether it ran out: what was written since is no result.
  bool get spent => _spent;
  bool _spent = false;

  /// What [rewrite] makes of the node [x], one level further in; [x] as it is
  /// once this is spent.
  X step(X x, X Function() rewrite) {
    if (!round() || _depth >= maxDepth) {
      _spent = true;
      return x;
    }
    _depth++;
    try {
      return rewrite();
    } finally {
      _depth--;
    }
  }

  /// Takes one step, false once there is none left.
  bool round() {
    if (_left <= 0) _spent = true;
    if (!_spent) _left--;
    return !_spent;
  }

  /// Whether every tree of [roots] ends within [maxDepth] levels, a cycle being
  /// a tree that does not: by the level, so without recursion of its own.
  static bool reaches(Iterable<X> roots) {
    var level = Set<X>.identity()..addAll(roots);
    for (var depth = 0; level.isNotEmpty; depth++) {
      if (depth > maxDepth) return false;
      final next = Set<X>.identity();
      for (final x in level) {
        x.visitChildren(next.add);
      }
      level = next;
    }
    return true;
  }
}

/// Lowers self-contained anonymous local [StateOwner]s inside extracted private
/// widgets into idiomatic Flutter [StatefulWidget]s using `setState`, standard
/// `MouseRegion`/`Listener`/`Focus`, and Flutter implicit animations
/// (`AnimatedContainer`, `AnimatedPadding`, `AnimatedOpacity`, `AnimatedScale`,
/// `AnimatedDefaultTextStyle`, and `TweenAnimationBuilder`).
extension _LocalStatefulWidgets on Emitter {
  static const _pureLocalAtoms = {'hover', 'active', 'focus', 'focus-visible', 'focus-within'};
  static final _svgColourRe = RegExp(r'rgba?\([^)]*\)|#[0-9a-fA-F]{6}\b|#[0-9a-fA-F]{3}\b');

  static String _paramNameForAtom(String atom) => switch (atom) {
    'hover' => 'hovered',
    'active' => 'pressed',
    'focus' => 'focused',
    'focus-visible' => 'isFocusVisible',
    'focus-within' => 'isFocusWithin',
    'checked' || 'not(:checked)' => 'checked',
    'open' || 'not(:open)' => 'open',
    'aria-expanded' || 'not(:aria-expanded)' => 'expanded',
    'aria-selected' || 'not(:aria-selected)' => 'selected',
    _ => 'toggled',
  };

  static const _discreteWidgetNames = {
    'Align',
    'AnimatedDecoratedBox',
    'AnimatedRotate',
    'AnimatedTranslate',
    'AspectRatio',
    'BackdropFilter',
    'Center',
    'ClipOval',
    'ClipPath',
    'ClipRect',
    'ClipRRect',
    'ColoredBox',
    'ColorFiltered',
    'Column',
    'ConstrainedBox',
    'Container',
    'DecoratedBox',
    'DefaultTextStyle',
    'ExcludeSemantics',
    'Expanded',
    'Flex',
    'FlexCell',
    'FlexLine',
    'Flexible',
    'FlowBox',
    'Focus',
    'FractionalTranslation',
    'FractionallySizedBox',
    'GestureDetector',
    'HoverRegion',
    'HtmlCheckbox',
    'HtmlDateField',
    'HtmlDatePickerIcon',
    'HtmlLink',
    'HtmlRadio',
    'HtmlRangeInput',
    'HtmlSelect',
    'HtmlSelectValue',
    'HtmlTextInput',
    'IgnorePointer',
    'Image',
    'InlineBox',
    'InlineFlow',
    'InlineText',
    'IntrinsicHeight',
    'IntrinsicWidth',
    'LayoutBuilder',
    'LimitedBox',
    'Listener',
    'MouseRegion',
    'Offstage',
    'Opacity',
    'OverflowBox',
    'Padding',
    'Positioned',
    'Positioned.fill',
    'RichText',
    'Row',
    'ScrollBox',
    'Semantics',
    'SizedBox',
    'SizedBox.expand',
    'SizedBox.shrink',
    'Spacer',
    'Stack',
    'StateOwner',
    'StateToggle',
    'SvgPicture.string',
    'Text',
    'TrackCell',
    'TrackGrid',
    'Transform',
    'Transform.rotate',
    'Transform.scale',
    'Transform.translate',
    'Visibility',
    'Wrap',
  };

  /// Whether [x] evaluates exclusively to a Flutter `Widget` (which
  /// `runtime.dart`'s `_lerp` snaps immediately without interpolating).
  static bool _isDiscreteWidgetArm(X x, Map<String, _Def> defsByName) => switch (x) {
    Ref r => _isDiscreteWidgetArm(r.call ?? r.body, defsByName),
    Sel s => _isDiscreteWidgetArm(s.on, defsByName) && _isDiscreteWidgetArm(s.off, defsByName),
    Call c when c.name == 'context.state' && c.pos.length == 2 && c.pos[1] is MapX =>
      _isDiscreteWidgetArm(c.pos[0], defsByName) &&
          (c.pos[1] as MapX).items.every((i) => _isDiscreteWidgetArm(i, defsByName)),
    Call c => _discreteWidgetNames.contains(c.name) || defsByName.containsKey(c.name),
    Pick p => p.runs.isNotEmpty && p.runs.every((r) => _isDiscreteWidgetArm(r.$2, defsByName)),
    _ => false,
  };

  /// Whether [x] evaluates exclusively to a non-interpolable value (such as
  /// `ColorFilter`) that `runtime.dart`'s `_lerp` snaps immediately.
  static bool _isDiscreteNonLerpableArm(X x) => switch (x) {
    Sel s => _isDiscreteNonLerpableArm(s.on) && _isDiscreteNonLerpableArm(s.off),
    Call c when c.name == 'context.state' && c.pos.length == 2 && c.pos[1] is MapX =>
      _isDiscreteNonLerpableArm(c.pos[0]) && (c.pos[1] as MapX).items.every(_isDiscreteNonLerpableArm),
    Call c when c.name.startsWith('ColorFilter.') => true,
    Pick p => p.runs.isNotEmpty && p.runs.every((r) => _isDiscreteNonLerpableArm(r.$2)),
    _ => false,
  };

  static bool _differsOnlyInInlineColours(String a, String b) {
    final sa = a.split(_svgColourRe);
    final sb = b.split(_svgColourRe);
    if (sa.length != sb.length) return false;
    for (var i = 0; i < sa.length; i++) {
      if (sa[i] != sb[i]) return false;
    }
    return true;
  }

  /// Extracts a merged motion map from `StateOwner.motion` (supporting a `MapX`
  /// or a `Sel` of compatible `MapX`s folded from initially-on/off instances).
  static Map<String, X>? _extractOwnerMotion(X? rawMotion, Map<String, String> aliasToCode) {
    if (rawMotion == null) return const <String, X>{};
    if (rawMotion is MapX) {
      return {for (var i = 0; i < rawMotion.keys.length; i++) rawMotion.keys[i]: rawMotion.items[i]};
    }
    if (rawMotion is Sel) {
      final a = _extractOwnerMotion(rawMotion.on, aliasToCode);
      final b = _extractOwnerMotion(rawMotion.off, aliasToCode);
      if (a == null || b == null) return null;
      final merged = <String, X>{...a};
      for (final e in b.entries) {
        if (merged.containsKey(e.key)) {
          final ta = _parseSimpleTiming(merged[e.key], aliasToCode);
          final tb = _parseSimpleTiming(e.value, aliasToCode);
          if (ta == null || tb == null || ta != tb) return null;
        } else {
          merged[e.key] = e.value;
        }
      }
      return merged;
    }
    return null;
  }

  static String? _parseSingleLocalToggleLit(X x) {
    if (x is! Lit) return null;
    final code = x.code;
    if (code.length < 3 || !code.startsWith("':") || !code.endsWith("'")) return null;
    final raw = code.substring(1, code.length - 1);
    if (raw.contains(' ')) return null;
    final atoms = cssStateAtoms(raw.substring(1));
    if (atoms.length != 1) return null;
    final atom = atoms.single;
    if (atom == 'popover-open' || atom == 'not(:popover-open)') return null;
    return atom;
  }

  /// Inspects a `StateToggle` call: distinguishes external toggles (untouched)
  /// from local `:atom` toggles (eligible for lowering to `GestureDetector`).
  static ({bool isLocal, bool ok, String? atom, String? altAtom, X? onChanged}) _inspectStateToggle(Call c) {
    final rawToggle = c.named['toggle'];
    if (rawToggle is Lit && rawToggle.code.length >= 2 && rawToggle.code.startsWith("'")) {
      final body = rawToggle.code.substring(1, rawToggle.code.length - 1);
      if (!body.startsWith(':')) {
        return (isLocal: false, ok: true, atom: null, altAtom: null, onChanged: null);
      }
    }
    if (c.named['group'] != null) {
      return (isLocal: true, ok: false, atom: null, altAtom: null, onChanged: null);
    }
    final act = c.named['action'];
    if (act != null && (act is! Lit || act.code != "'toggle'")) {
      return (isLocal: true, ok: false, atom: null, altAtom: null, onChanged: null);
    }
    if (rawToggle != null) {
      if (_parseSingleLocalToggleLit(rawToggle) case final atom?) {
        return (isLocal: true, ok: true, atom: atom, altAtom: null, onChanged: c.named['onChanged']);
      }
      if (rawToggle is Sel && c.named['onChanged'] == null) {
        final a = _parseSingleLocalToggleLit(rawToggle.on);
        final b = _parseSingleLocalToggleLit(rawToggle.off);
        if (a != null && b != null) {
          if (a == 'not(:$b)') {
            return (isLocal: true, ok: true, atom: b, altAtom: a, onChanged: null);
          }
          if (b == 'not(:$a)') {
            return (isLocal: true, ok: true, atom: a, altAtom: b, onChanged: null);
          }
        }
      }
    }
    return (isLocal: true, ok: false, atom: null, altAtom: null, onChanged: null);
  }

  /// Scans a `StateOwner`'s direct scope (stopping at nested `StateOwner`s) for
  /// local `StateToggle` atoms.
  static ({bool ok, String? atom, String? altAtom}) _scanOwnerLocalToggle(Call so) {
    final rawInner = so.named['child'] ?? (so.named['builder'] is Fn ? (so.named['builder']! as Fn).body : null);
    if (rawInner == null) return (ok: true, atom: null, altAtom: null);
    var ok = true;
    String? atom;
    String? altAtom;
    final seen = Set<X>.identity();
    void walk(X x) {
      if (!ok || !seen.add(x)) return;
      switch (x) {
        case Ref r:
          walk(r.call ?? r.body);
        case Call c when c.name == 'StateOwner':
          return;
        case Call c when c.name == 'StateToggle':
          final info = _inspectStateToggle(c);
          if (info.isLocal) {
            if (!info.ok || info.atom == null) {
              ok = false;
              return;
            }
            if (atom == null) {
              atom = info.atom;
              altAtom = info.altAtom;
            } else if (atom != info.atom || altAtom != info.altAtom) {
              ok = false;
              return;
            }
          }
          for (final v in c.named.values) {
            walk(v);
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
          walk(f.body);
        case RecordX r:
          for (final (_, v) in r.fields) {
            walk(v);
          }
        default:
      }
    }

    walk(rawInner);
    return (ok: ok, atom: atom, altAtom: altAtom);
  }

  /// Resolves a string expression inside `SvgPicture.string` or `Text` to a
  /// raw string when constant (either an `_svgN` table entry or a Dart string
  /// literal).
  static String? _resolveStringValue(X x, Map<String, String> svgByName) {
    if (x is! Lit) return null;
    if (svgByName[x.code] case final svg?) return svg;
    final code = x.code;
    if (code.length >= 2 && code.startsWith("'") && code.endsWith("'")) {
      return code.substring(1, code.length - 1);
    }
    if (code.length >= 3 && code.startsWith("r'") && code.endsWith("'")) {
      return code.substring(2, code.length - 1);
    }
    if (code.length >= 2 && code.startsWith('"') && code.endsWith('"')) {
      return code.substring(1, code.length - 1);
    }
    return null;
  }

  /// Whether every `context.state` inside [expr] selects between discrete
  /// strings that `runtime.dart`'s `_lerp` snaps immediately (never differing
  /// solely in inline `rgb`/`#hex` colors).
  static bool _isDiscreteStringState(X expr, Map<String, String> svgByName) {
    var hasState = false;
    var ok = true;
    void walk(X x) {
      if (!ok) return;
      switch (x) {
        case Call c when c.name == 'context.state' && c.pos.length == 2 && c.pos[1] is MapX:
          hasState = true;
          final map = c.pos[1] as MapX;
          final vals = <String>[];
          for (final arm in [c.pos[0], ...map.items]) {
            if (arm is Call && arm.name == 'context.state') {
              walk(arm);
              continue;
            }
            final raw = _resolveStringValue(arm, svgByName);
            if (raw == null) {
              ok = false;
              return;
            }
            vals.add(raw);
          }
          for (var i = 0; i < vals.length; i++) {
            for (var j = i + 1; j < vals.length; j++) {
              if (vals[i] != vals[j] && _differsOnlyInInlineColours(vals[i], vals[j])) {
                ok = false;
                return;
              }
            }
          }
        case Sel s:
          walk(s.on);
          walk(s.off);
        case Pick p:
          for (final (_, v) in p.runs) {
            walk(v);
          }
        default:
      }
    }

    walk(expr);
    return ok && hasState;
  }

  static const _animatedContainerArgs = {
    'decoration',
    'foregroundDecoration',
    'color',
    'padding',
    'margin',
    'width',
    'height',
    'constraints',
    'alignment',
    'transform',
    'transformAlignment',
  };

  /// Drops `_timingNames` entries no longer referenced anywhere in the lowered
  /// trees, defs, data tables, or page-level `_motion` map.
  void _pruneUnusedTimingNames() {
    if (_timingNames.isEmpty) return;
    final aliases = _timingNames.values.toSet();
    final used = <String>{};

    void scanCode(String code) {
      if (!code.contains('_')) return;
      for (final m in RegExp(r'\b_[A-Za-z0-9_]+\b').allMatches(code)) {
        final tok = m[0]!;
        if (aliases.contains(tok)) used.add(tok);
      }
    }

    for (final table in _motion.values) {
      for (final bands in table.values) {
        scanCode(_bandTiming(bands));
      }
    }

    final seen = Set<X>.identity();
    void scan(X x) {
      if (!seen.add(x)) return;
      switch (x) {
        case Lit l:
          scanCode(l.code);
        case Ref r:
          scan(r.call ?? r.body);
        case Call c:
          c.pos.forEach(scan);
          c.named.values.forEach(scan);
        case ListX l:
          l.items.forEach(scan);
        case Named nm:
          scan(nm.inner);
        case Fn f:
          scan(f.body);
        case Then t:
          scanCode(t.suffix);
          scan(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            scan(v);
          }
        case Cond c:
          scanCode(c.test);
          scan(c.item);
        case ForX f:
          if (f.data != null) scan(f.data!);
          scan(f.body);
        case RecordX r:
          for (final (_, v) in r.fields) {
            scan(v);
          }
        default:
      }
    }

    if (_tree != null) scan(_tree!);
    for (final d in _defs) {
      scan(d.body);
    }
    for (final dd in _dataDecls) {
      for (final item in dd.items) {
        scan(item);
      }
    }
    _timingNames.removeWhere((_, alias) => !used.contains(alias));
  }

  /// Post-`_foldRepeats` lowering: converts self-contained anonymous local
  /// `StateOwner`s inside extracted `_Def` widgets to pure Flutter
  /// `StatefulWidget`s. Skipped under `--keys` and `referenceOnly`, and for a
  /// tree nested past [_RewriteFuel.maxDepth], which keeps its `StateOwner`s.
  void _lowerLocalStatefulWidgets() {
    if (!options.states || !_usesStates || options.keys || options.referenceOnly) {
      return;
    }
    if (!_RewriteFuel.reaches([?_tree, for (final d in _defs) d.body])) return;

    final defsByName = {for (final d in _defs) d.name: d};
    final aliasToCode = {for (final e in _timingNames.entries) e.value: e.key};
    final svgByName = {for (final e in _svgs.entries) e.value: e.key};
    var anyLowered = false;

    // Pass 0: lower self-contained mutually-exclusive `CssStates.groups` (radio
    // groups, tab bars, segmented controls) whose owners live inside one `_Def`
    // or a self-contained root `Ref`.
    if (_lowerLocalGroups(defsByName, aliasToCode, svgByName)) {
      anyLowered = true;
    }

    // Pass 0b: lower self-contained `<details>`/`<summary>` local disclosures
    // (single or folded across helper widgets) to pure Flutter `StatefulWidget`s.
    if (_lowerLocalDisclosures(defsByName, aliasToCode, svgByName)) {
      anyLowered = true;
    }

    // Pass 1: lower self-contained local StateOwners (whose callees do not read enclosing state).
    final readsEnclosing1 = _computeDefsReadingEnclosingOwner(defsByName);
    for (final d in _defs) {
      if (_lowerDefLocalOwners(d, defsByName, readsEnclosing1, aliasToCode, svgByName)) {
        anyLowered = true;
      }
    }

    // Pass 2: promote child `_Def`s that read enclosing local state (at any
    // nesting depth, e.g. `_Ing -> _IngBody -> _IngBox`) to take explicit
    // `bool hovered`/`checked`/... parameters, then atomically lower all
    // enclosing local `StateOwner` callers.
    if (_lowerForwardedEnclosingReaders(defsByName, aliasToCode, svgByName)) {
      anyLowered = true;
    }

    if (anyLowered) {
      _pruneUnusedTimingNames();
    }
  }

  /// Lowers self-contained mutually-exclusive `CssStates.groups` entries whose
  /// owners and reads all live inside a single `_Def` (or a self-contained root
  /// `Ref`, outside `ForX` loops) into an idiomatic Flutter
  /// `var _selected = <initialIndex>;` state field.
  bool _lowerLocalGroups(
    Map<String, _Def> defsByName,
    Map<String, String> aliasToCode,
    Map<String, String> svgByName,
  ) {
    if (_stateGroups.isEmpty) return false;

    final animOwners = <String>{};
    for (final k in _anims.keys) {
      for (final part in _sk(k).split(' ')) {
        if (ownerOf(part) case (final name, _)) animOwners.add(name);
      }
    }

    final ownerGroupCount = <String, int>{};
    for (final slots in _stateGroups.values) {
      for (final slot in slots) {
        for (final part in slot.split('|')) {
          if (ownerOf(part) case (final name, _)) {
            ownerGroupCount[name] = (ownerGroupCount[name] ?? 0) + 1;
          }
        }
      }
    }

    // Map `_motion` entries by named element & named key for timing lookup.
    final motionByEl = <String, Map<String, X>>{};
    for (final e in _motion.entries) {
      final elName = _so(e.key);
      final map = motionByEl[elName] = {};
      for (final me in e.value.entries) {
        final sk = _sk(me.key);
        final lit = Lit(_bandTiming(me.value));
        map[sk] = lit;
        final short = Emitter._motionKey(elName, sk);
        if (short != sk) map[short] = lit;
      }
    }

    // Count how many `context.stateOf(holder, ...)` sites reference each holder
    // across the whole page so mixed uniform-timing animated lowering only drops
    // `_motion[holder]` when that holder is uniquely owned by one read.
    final holderCallCount = <String, int>{};
    void countHolders(X root) {
      final seen = Set<X>.identity();
      void walk(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body);
          case Call c when c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit:
            final code = (c.pos[0] as Lit).code;
            if (code.length >= 2 && code.startsWith("'")) {
              final h = code.substring(1, code.length - 1);
              holderCallCount[h] = (holderCallCount[h] ?? 0) + 1;
            }
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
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
          default:
        }
      }

      walk(root);
    }

    if (_tree != null) countHolders(_tree!);
    for (final d in _defs) {
      countHolders(d.body);
    }

    var anyChanged = false;
    for (final gName in _stateGroups.keys.toList()) {
      final slots = _stateGroups[gName]!;
      if (slots.length < 2) continue;
      if (slots.any((s) => s.contains('|') || s.contains(' '))) continue;

      final slotInfo = <String, ({int index, String atom, bool isNeg})>{};
      var initialIndex = -1;
      var slotsOk = true;
      for (var i = 0; i < slots.length; i++) {
        final s = slots[i];
        final at = s.indexOf(':');
        if (at <= 0) {
          slotsOk = false;
          break;
        }
        final owner = s.substring(0, at);
        final atom = s.substring(at + 1);
        if (owner == 'scheme' ||
            slotInfo.containsKey(owner) ||
            animOwners.contains(owner) ||
            (ownerGroupCount[owner] ?? 0) != 1 ||
            cssStateAtoms(atom).length != 1) {
          slotsOk = false;
          break;
        }
        final isNeg = atom.startsWith('not(:');
        if (isNeg) {
          if (initialIndex != -1) {
            slotsOk = false;
            break;
          }
          initialIndex = i;
        }
        slotInfo[owner] = (index: i, atom: atom, isNeg: isNeg);
      }
      if (!slotsOk) continue;

      // Check containment: ALL references to `gName` or any owner in `slotInfo`
      // across `_tree` and `_defs` must live inside one single `_Def`, never in `ForX`.
      bool mentionsGroupInKey(String key) {
        for (final part in key.split(' ')) {
          if (ownerOf(part) case (final name, _) when slotInfo.containsKey(name)) return true;
        }
        return false;
      }

      bool mentionsGroupInCode(String code) {
        if (!code.contains("'")) return false;
        for (final m in RegExp(r"'([^'\\$]*)'").allMatches(code)) {
          final body = m[1]!;
          if (body == gName || slotInfo.containsKey(body) || mentionsGroupInKey(body)) return true;
        }
        return false;
      }

      final containingDefs = <_Def>{};
      var inRoot = false;
      var inLoopFound = false;

      void scanContainment(X root, _Def? def) {
        final seen = Set<X>.identity();
        void walk(X x, {required bool inLoop}) {
          if (!seen.add(x)) return;
          void markHit() {
            if (inLoop) inLoopFound = true;
            if (def == null) {
              inRoot = true;
            } else {
              containingDefs.add(def);
            }
          }

          switch (x) {
            case Ref r:
              walk(r.call ?? r.body, inLoop: inLoop);
            case ForX f:
              if (f.data != null) walk(f.data!, inLoop: inLoop);
              walk(f.body, inLoop: true);
            case Lit l:
              if (mentionsGroupInCode(l.code)) markHit();
            case MapX m:
              for (final k in m.keys) {
                if (mentionsGroupInKey(k)) markHit();
              }
              for (final i in m.items) {
                walk(i, inLoop: inLoop);
              }
            case Call c:
              for (final p in c.pos) {
                walk(p, inLoop: inLoop);
              }
              for (final v in c.named.values) {
                walk(v, inLoop: inLoop);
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
              if (mentionsGroupInCode(t.suffix)) markHit();
              walk(t.target, inLoop: inLoop);
            case Pick p:
              for (final (_, v) in p.runs) {
                walk(v, inLoop: inLoop);
              }
            case Cond c:
              if (mentionsGroupInCode(c.test)) markHit();
              walk(c.item, inLoop: inLoop);
            case RecordX r:
              for (final (_, v) in r.fields) {
                walk(v, inLoop: inLoop);
              }
            default:
          }
        }

        walk(root, inLoop: false);
      }

      if (_tree != null) scanContainment(_tree!, null);
      for (final d in _defs) {
        scanContainment(d.body, d);
      }
      if (inLoopFound) continue;
      Ref? pendingRootRef;
      _Def? resolvedDef;
      if (!inRoot && containingDefs.length == 1) {
        resolvedDef = containingDefs.single;
      } else if (inRoot && containingDefs.isEmpty && _tree != null) {
        // Group lives solely inside the screen root (e.g. a small page that did
        // not exceed `_outline`'s def-splitting budget): find the tightest
        // self-contained root `Ref` covering all references to this group and
        // stage extracting it as a private `StatefulWidget`.
        var totalHits = 0;
        void countTotal(X x) {
          switch (x) {
            case Ref r:
              countTotal(r.call ?? r.body);
            case Lit l:
              if (mentionsGroupInCode(l.code)) totalHits++;
            case MapX m:
              if (m.keys.any(mentionsGroupInKey)) totalHits++;
              m.items.forEach(countTotal);
            case Call c:
              c.pos.forEach(countTotal);
              c.named.values.forEach(countTotal);
            case ListX l:
              l.items.forEach(countTotal);
            case Named nm:
              countTotal(nm.inner);
            case Fn f:
              countTotal(f.body);
            case Then t:
              if (mentionsGroupInCode(t.suffix)) totalHits++;
              countTotal(t.target);
            case Pick p:
              for (final (_, v) in p.runs) {
                countTotal(v);
              }
            case Cond c:
              if (mentionsGroupInCode(c.test)) totalHits++;
              countTotal(c.item);
            case ForX f:
              if (f.data != null) countTotal(f.data!);
              countTotal(f.body);
            case RecordX r:
              for (final (_, v) in r.fields) {
                countTotal(v);
              }
            default:
          }
        }

        countTotal(_tree!);

        bool isSelfContainedRootRef(X body) {
          var safe = true;
          final seenSafe = Set<X>.identity();
          void check(X x, {required bool inOwner}) {
            if (!safe || !seenSafe.add(x)) return;
            switch (x) {
              case Ref r:
                check(r.call ?? r.body, inOwner: inOwner);
              case Param _:
                safe = false;
              case Lit l:
                if (RegExp(r'\b(box|onRequest)\b').hasMatch(l.code)) safe = false;
              case Call c when c.name == 'StateOwner':
                for (final e in c.named.entries) {
                  if (e.key == 'child') {
                    check(e.value, inOwner: true);
                  } else if (e.key == 'builder' && e.value is Fn) {
                    check((e.value as Fn).body, inOwner: true);
                  } else {
                    check(e.value, inOwner: inOwner);
                  }
                }
              case Call c when c.name == 'context.state':
                if (!inOwner) {
                  safe = false;
                  return;
                }
                for (final p in c.pos) {
                  check(p, inOwner: inOwner);
                }
                for (final v in c.named.values) {
                  check(v, inOwner: inOwner);
                }
              case Call c when c.name == 'StateToggle':
                if (!inOwner && _inspectStateToggle(c).isLocal) {
                  safe = false;
                  return;
                }
                for (final v in c.named.values) {
                  check(v, inOwner: inOwner);
                }
              case Call c:
                for (final p in c.pos) {
                  check(p, inOwner: inOwner);
                }
                for (final v in c.named.values) {
                  check(v, inOwner: inOwner);
                }
              case MapX m:
                for (final i in m.items) {
                  check(i, inOwner: inOwner);
                }
              case ListX l:
                for (final i in l.items) {
                  check(i, inOwner: inOwner);
                }
              case Named nm:
                check(nm.inner, inOwner: inOwner);
              case Fn f:
                check(f.body, inOwner: inOwner);
              case Then t:
                if (RegExp(r'\b(box|onRequest)\b').hasMatch(t.suffix)) safe = false;
                check(t.target, inOwner: inOwner);
              case Pick p:
                for (final (_, v) in p.runs) {
                  check(v, inOwner: inOwner);
                }
              case Cond c:
                if (RegExp(r'\b(box|onRequest)\b').hasMatch(c.test)) safe = false;
                check(c.item, inOwner: inOwner);
              case ForX f:
                if (f.data != null) check(f.data!, inOwner: inOwner);
                check(f.body, inOwner: inOwner);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  check(v, inOwner: inOwner);
                }
              default:
            }
          }

          check(body, inOwner: false);
          return safe;
        }

        Ref? bestRef;
        int findBest(X x, {required bool inRestricted}) {
          switch (x) {
            case Ref r:
              if (r.call != null) return findBest(r.call!, inRestricted: inRestricted);
              final hits = findBest(r.body, inRestricted: inRestricted);
              if (!inRestricted && hits == totalHits && totalHits > 0 && bestRef == null && r.extractable) {
                if (isSelfContainedRootRef(r.body)) bestRef = r;
              }
              return hits;
            case Lit l:
              return mentionsGroupInCode(l.code) ? 1 : 0;
            case MapX m:
              var n = m.keys.any(mentionsGroupInKey) ? 1 : 0;
              for (final i in m.items) {
                n += findBest(i, inRestricted: inRestricted);
              }
              return n;
            case Call c:
              var n = 0;
              for (final p in c.pos) {
                n += findBest(p, inRestricted: inRestricted);
              }
              for (final v in c.named.values) {
                n += findBest(v, inRestricted: inRestricted);
              }
              return n;
            case ListX l:
              var n = 0;
              for (final i in l.items) {
                n += findBest(i, inRestricted: inRestricted);
              }
              return n;
            case Named nm:
              return findBest(nm.inner, inRestricted: inRestricted);
            case Fn f:
              final okFn = f.params.isEmpty || f.params == '_' || f.params == 'context';
              return findBest(f.body, inRestricted: inRestricted || !okFn);
            case Then t:
              return (mentionsGroupInCode(t.suffix) ? 1 : 0) + findBest(t.target, inRestricted: inRestricted);
            case Pick p:
              var n = 0;
              for (final (_, v) in p.runs) {
                n += findBest(v, inRestricted: inRestricted);
              }
              return n;
            case Cond c:
              return (mentionsGroupInCode(c.test) ? 1 : 0) + findBest(c.item, inRestricted: inRestricted);
            case ForX f:
              var n = f.data == null ? 0 : findBest(f.data!, inRestricted: inRestricted);
              n += findBest(f.body, inRestricted: true);
              return n;
            case RecordX r:
              var n = 0;
              for (final (_, v) in r.fields) {
                n += findBest(v, inRestricted: inRestricted);
              }
              return n;
            default:
              return 0;
          }
        }

        if (totalHits > 0) findBest(_tree!, inRestricted: false);
        if (bestRef != null) {
          final raw = (bestRef!.name ?? bestRef!.hint).replaceAll(RegExp(r'[^A-Za-z0-9]+'), ' ').trim();
          final words = raw.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
          final pascal = words.isEmpty
              ? 'Group'
              : [for (final w in words) w[0].toUpperCase() + w.substring(1)].join().replaceFirst(RegExp(r'\d+$'), '');
          final baseName = '_${pascal.isEmpty ? 'Group' : pascal}';
          final takenNames = _libraryReservedNames();
          var defName = baseName;
          for (var s = 1; takenNames.contains(defName) || tokens.isTaken(defName); s++) {
            defName = '$baseName${Emitter._alphaSuffix(s)}';
          }
          pendingRootRef = bestRef;
          resolvedDef = _Def(
            defName,
            const [],
            bestRef!.body,
            Map<X, X>.identity(),
            Set<X>.identity(),
            sources: [if (_refNode[bestRef] case final node?) node],
          );
        }
      }
      if (resolvedDef == null) continue;
      final targetDef = resolvedDef;

      final gIdx = targetDef.localGroups.length;
      final fieldName = gIdx == 0 ? '_selected' : '_selected${Emitter._alphaSuffix(gIdx)}';
      if (targetDef.params.any((p) => p.$1 == fieldName) ||
          targetDef.localStates.any((s) => s.fieldNames.contains(fieldName))) {
        continue;
      }

      // Helper: classify a state key in context `(curOwner, holder)` relative to this group.
      // Returns:
      // - `null` if key does NOT reference any owner in this group
      // - `(ok: true, index: i, dark: bool)` if valid single-owner group key
      // - `(ok: false, index: -1, dark: false)` if unsupported compound key mentioning a group owner
      ({bool ok, int index, bool dark})? classifyKey(String key, String? curOwner, String? holder) {
        final full = (key.startsWith(':') || key.contains(' :'))
            ? Emitter._expandShortKey(holder ?? curOwner ?? '', key)
            : key;
        if (!mentionsGroupInKey(full)) return null;
        var dark = false;
        int? idx;
        for (final part in full.split(' ')) {
          if (part == 'scheme:dark') {
            dark = true;
            continue;
          }
          if (ownerOf(part) case (final name, final at) when at == 0) {
            final info = slotInfo[name];
            if (info == null || idx != null) return (ok: false, index: -1, dark: false);
            final atoms = cssStateAtoms(part.substring(name.length + 1));
            if (atoms.length != 1 || atoms.single != info.atom) {
              return (ok: false, index: -1, dark: false);
            }
            idx = info.index;
          } else {
            return (ok: false, index: -1, dark: false);
          }
        }
        if (idx == null) return (ok: false, index: -1, dark: false);
        return (ok: true, index: idx, dark: dark);
      }

      String condCodeForSlot(int index, bool dark) {
        final info = slotInfo.values.firstWhere((s) => s.index == index);
        final base = info.isNeg ? '$fieldName != $index' : '$fieldName == $index';
        return dark ? '($darkScheme && $base)' : '($base)';
      }

      _SimpleTiming? timingForKey(Call stateCall, String rawKey, String? holder, Map<String, X> curMotion) {
        if (stateCall.named['timing'] case final t?) {
          return _parseSimpleTiming(t, aliasToCode);
        }
        if (stateCall.named['motion'] is MapX) {
          final mm = stateCall.named['motion']! as MapX;
          for (var i = 0; i < mm.keys.length; i++) {
            if (mm.keys[i] == rawKey) return _parseSimpleTiming(mm.items[i], aliasToCode);
          }
          return const _SimpleTiming(0, 'Curves.linear');
        }
        if (holder != null) {
          return _parseSimpleTiming(motionByEl[holder]?[rawKey], aliasToCode);
        }
        return _parseSimpleTiming(curMotion[rawKey], aliasToCode);
      }

      // Validate all references inside `targetDef.body`.
      var valid = true;
      var sawToggle = false;
      final seenVal = Set<X>.identity();
      void validate(X x, String? curOwner, Map<String, X> curMotion) {
        if (!valid || !seenVal.add(x)) return;
        switch (x) {
          case Ref r:
            validate(r.call ?? r.body, curOwner, curMotion);
          case Call c when c.name == 'StateOwner':
            final idLit = c.named['id'] as Lit?;
            final rawId = idLit?.code;
            final name = rawId?.substring(1, rawId.length - 1);
            if (name != null && slotInfo.containsKey(name) && c.named.containsKey('controller')) {
              valid = false;
              return;
            }
            final m = _extractOwnerMotion(c.named['motion'], aliasToCode);
            final nextMotion = m ?? const <String, X>{};
            for (final e in c.named.entries) {
              if (e.key == 'id' || e.key == 'motion') continue;
              if (e.key == 'child') {
                validate(e.value, name ?? curOwner, name != null ? nextMotion : curMotion);
              } else if (e.key == 'builder' && e.value is Fn) {
                validate((e.value as Fn).body, name ?? curOwner, name != null ? nextMotion : curMotion);
              } else {
                validate(e.value, curOwner, curMotion);
              }
            }
          case Call c when c.name == 'StateToggle':
            final grpLit = c.named['group'];
            final isThisGroup = grpLit is Lit && grpLit.code == str(gName);
            final togLit = c.named['toggle'];
            final togRaw = togLit is Lit && togLit.code.length >= 2 && togLit.code.startsWith("'")
                ? togLit.code.substring(1, togLit.code.length - 1)
                : null;
            if (isThisGroup) {
              final act = c.named['action'];
              final isToggle = act == null || (act is Lit && act.code == "'toggle'");
              if (!isToggle || togRaw == null || c.named['child'] == null) {
                valid = false;
                return;
              }
              final cls = classifyKey(togRaw, curOwner, null);
              if (cls == null || !cls.ok || cls.dark) {
                valid = false;
                return;
              }
              if (c.named['onChanged'] case final cb?) {
                if (cb is! Tap || (targetDef.subst.containsKey(cb) && targetDef.subst[cb] is! Param)) {
                  valid = false;
                  return;
                }
              }
              sawToggle = true;
            } else if (togRaw != null && mentionsGroupInKey(togRaw)) {
              valid = false;
              return;
            }
            for (final e in c.named.entries) {
              if (e.key != 'toggle' && e.key != 'group' && e.key != 'onChanged') {
                validate(e.value, curOwner, curMotion);
              }
            }
          case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
              c.pos.length >= 2 &&
              c.pos.last is MapX:
            final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            final map = c.pos.last as MapX;
            var sawNonGroup = false;
            var sawGroup = false;
            var nonGroupAfterGroup = false;
            var groupAllInstant = true;
            for (final k in map.keys) {
              final cls = classifyKey(k, curOwner, holder);
              if (cls == null) {
                sawNonGroup = true;
                if (sawGroup) nonGroupAfterGroup = true;
              } else {
                if (!cls.ok) {
                  valid = false;
                  return;
                }
                sawGroup = true;
                final t = timingForKey(c, k, holder, curMotion);
                if (t == null) {
                  valid = false;
                  return;
                }
                if (!t.isInstant) groupAllInstant = false;
              }
            }
            if (sawGroup && sawNonGroup && nonGroupAfterGroup) {
              valid = false;
              return;
            }
            if (sawGroup && sawNonGroup && !groupAllInstant) {
              // Mixed animated call: valid only when every key (both group and
              // non-group) shares one single non-instant timing and the holder's
              // motion entry is uniquely owned by this single call.
              if (holder == null || (holderCallCount[holder] ?? 0) != 1) {
                valid = false;
                return;
              }
              _SimpleTiming? unified;
              for (final k in map.keys) {
                final t = timingForKey(c, k, holder, curMotion);
                if (t == null || t.isInstant) {
                  valid = false;
                  return;
                }
                if (unified == null) {
                  unified = t;
                } else if (unified != t) {
                  valid = false;
                  return;
                }
              }
            }
            for (var i = 0; i < c.pos.length - 1; i++) {
              if (i == 0 && c.name == 'context.stateOf') continue;
              validate(c.pos[i], curOwner, curMotion);
            }
            for (final item in map.items) {
              validate(item, curOwner, curMotion);
            }
            for (final e in c.named.entries) {
              if (e.key != 'motion') validate(e.value, curOwner, curMotion);
            }
          case Call c:
            for (final p in c.pos) {
              validate(p, curOwner, curMotion);
            }
            for (final v in c.named.values) {
              validate(v, curOwner, curMotion);
            }
          case Lit l:
            if (mentionsGroupInCode(l.code)) {
              valid = false;
              return;
            }
          case MapX m:
            for (final k in m.keys) {
              if (mentionsGroupInKey(k)) {
                valid = false;
                return;
              }
            }
            for (final i in m.items) {
              validate(i, curOwner, curMotion);
            }
          case ListX l:
            for (final i in l.items) {
              validate(i, curOwner, curMotion);
            }
          case Named nm:
            validate(nm.inner, curOwner, curMotion);
          case Fn f:
            validate(f.body, curOwner, curMotion);
          case Then t:
            if (mentionsGroupInCode(t.suffix)) {
              valid = false;
              return;
            }
            validate(t.target, curOwner, curMotion);
          case Pick p:
            for (final (_, v) in p.runs) {
              validate(v, curOwner, curMotion);
            }
          case Cond c:
            for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
              final cls = classifyKey(m[1]!, curOwner, null);
              if (cls == null) continue;
              if (!cls.ok) {
                valid = false;
                return;
              }
              final t = _parseSimpleTiming(curMotion[m[1]!], aliasToCode);
              if (t == null || !t.isInstant) {
                valid = false;
                return;
              }
            }
            validate(c.item, curOwner, curMotion);
          case ForX f:
            if (f.data != null) validate(f.data!, curOwner, curMotion);
            validate(f.body, curOwner, curMotion);
          case RecordX r:
            for (final (_, v) in r.fields) {
              validate(v, curOwner, curMotion);
            }
          default:
        }
      }

      validate(targetDef.body, null, const {});
      if (!valid || !sawToggle) continue;

      // Rewrite `targetDef.body` atomically.
      final fuel = _RewriteFuel(options.rewriteFuel);
      var rwFailed = false;
      var rewrittenToggles = 0;
      final consumedHolders = <String>{};
      late final X Function(X x, String? curOwner, Map<String, X> curMotion, bool outerHasClick) rewriteGroup;
      X rewriteGroupNode(X x, String? curOwner, Map<String, X> curMotion, bool outerHasClick) {
        if (rwFailed || targetDef.subst.containsKey(x)) return x;

        ({bool ok, _SimpleTiming? anim, bool hasInstant}) inspectGroupTiming(X expr) {
          var ok = true;
          _SimpleTiming? anim;
          var hasInstant = false;
          final seen = Set<X>.identity();
          void walk(X y) {
            if (!ok || !seen.add(y)) return;
            switch (y) {
              case Ref r:
                walk(r.call ?? r.body);
              case Call c when c.name == 'StateOwner':
                return;
              case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                  c.pos.length >= 2 &&
                  c.pos.last is MapX:
                final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                    ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                    : null;
                final map = c.pos.last as MapX;
                final hasGroup = map.keys.any((k) => classifyKey(k, curOwner, holder) != null);
                final allGroup = map.keys.isNotEmpty && map.keys.every((k) => classifyKey(k, curOwner, holder) != null);
                final needsMixedAnim =
                    hasGroup &&
                    !allGroup &&
                    map.keys.any((k) {
                      if (classifyKey(k, curOwner, holder) == null) return false;
                      final t = timingForKey(c, k, holder, curMotion);
                      return t == null || !t.isInstant;
                    });
                if (allGroup || needsMixedAnim) {
                  for (final k in map.keys) {
                    final t = timingForKey(c, k, holder, curMotion);
                    if (t == null) {
                      ok = false;
                      return;
                    }
                    if (t.isInstant) {
                      hasInstant = true;
                    } else if (anim == null) {
                      anim = t;
                    } else if (anim != t) {
                      ok = false;
                      return;
                    }
                  }
                }
                for (var i = 0; i < c.pos.length - 1; i++) {
                  if (i == 0 && c.name == 'context.stateOf') continue;
                  walk(c.pos[i]);
                }
                map.items.forEach(walk);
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
              default:
            }
          }

          walk(expr);
          return (ok: ok, anim: anim, hasInstant: hasInstant);
        }

        late final X Function(X y, {bool insideAnimated}) replaceGroupStates;
        X replaceGroupStatesNode(X y, {bool insideAnimated = false}) {
          if (targetDef.subst.containsKey(y)) return y;
          X descend(X sub) =>
              insideAnimated ? replaceGroupStates(sub, insideAnimated: true) : rewriteGroup(sub, curOwner, curMotion, outerHasClick);
          switch (y) {
            case Ref r:
              if (r.call != null) return insideAnimated ? r : rewriteGroup(r, curOwner, curMotion, outerHasClick);
              final nb = descend(r.body);
              return identical(nb, r.body) ? r : _withBody(r, nb);
            case Call c when c.name == 'StateOwner':
              return insideAnimated ? c : rewriteGroup(c, curOwner, curMotion, outerHasClick);
            case Call c when c.name == 'StateToggle' && c.named['group'] is Lit && (c.named['group']! as Lit).code == str(gName):
              if (insideAnimated) {
                rwFailed = true;
                return c;
              }
              return rewriteGroup(c, curOwner, curMotion, outerHasClick);
            case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
                c.pos.length >= 2 &&
                c.pos.last is MapX:
              final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                  ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                  : null;
              final map = c.pos.last as MapX;
              final keepK = <String>[], keepV = <X>[];
              final peeled = <(String condCode, X val)>[];
              var anyGroupAnimated = false;
              for (var i = 0; i < map.keys.length; i++) {
                final cls = classifyKey(map.keys[i], curOwner, holder);
                if (cls == null) {
                  keepK.add(map.keys[i]);
                  keepV.add(descend(map.items[i]));
                } else {
                  final t = timingForKey(c, map.keys[i], holder, curMotion);
                  if (t != null && !t.isInstant) anyGroupAnimated = true;
                  peeled.add((condCodeForSlot(cls.index, cls.dark), descend(map.items[i])));
                }
              }
              if (peeled.isEmpty) {
                return Call(
                  c.name,
                  pos: [for (final p in c.pos) descend(p)],
                  named: {for (final e in c.named.entries) e.key: descend(e.value)},
                  ctorConst: c.ctorConst,
                  hostCall: c.hostCall,
                )..why = c.why;
              }
              var base = descend(c.pos[c.pos.length - 2]);
              if (keepK.isNotEmpty) {
                final stripMotion = insideAnimated && anyGroupAnimated;
                if (stripMotion && holder != null) consumedHolders.add(holder);
                final lead = [for (final p in c.pos.take(c.pos.length - 2)) p];
                final newNamed = <String, X>{};
                for (final e in c.named.entries) {
                  if (stripMotion && (e.key == 'motion' || e.key == 'timing')) continue;
                  if (e.key == 'motion' && e.value is MapX) {
                    final mm = e.value as MapX;
                    final mk = <String>[], mv = <X>[];
                    for (var i = 0; i < mm.keys.length; i++) {
                      if (keepK.contains(mm.keys[i])) {
                        mk.add(mm.keys[i]);
                        mv.add(mm.items[i]);
                      }
                    }
                    if (mk.isNotEmpty) newNamed['motion'] = MapX(mk, mv);
                  } else {
                    newNamed[e.key] = descend(e.value);
                  }
                }
                base = Call(c.name, pos: [...lead, base, MapX(keepK, keepV)], named: newNamed, ctorConst: false);
              }
              for (final (cc, val) in peeled) {
                base = Sel('', Param(cc), val, base);
              }
              return base;
            case Sel s:
              return Sel(
                s.attr,
                descend(s.flag),
                descend(s.on),
                descend(s.off),
                renames: s.renames,
                otherOn: s.otherOn,
              );
            case Call c:
              return c.rebuild(
                pos: [for (final p in c.pos) descend(p)],
                named: {for (final e in c.named.entries) e.key: descend(e.value)},
              );
            case ListX l:
              return l.rebuild([for (final i in l.items) descend(i)]);
            case Named nm:
              return Named(nm.name, descend(nm.inner));
            case Fn f:
              return Fn(f.params, descend(f.body));
            case Then t:
              return Then(descend(t.target), t.suffix);
            case Pick p:
              return Pick([for (final (w, v) in p.runs) (w, descend(v))], p.tokens);
            case Cond c:
              return insideAnimated ? c.withItem(descend(c.item)) : rewriteGroup(c, curOwner, curMotion, outerHasClick);
            case ForX f:
              return f.withParts(f.data == null ? null : descend(f.data!), descend(f.body));
            case RecordX r:
              return RecordX([for (final (k, v) in r.fields) (k, descend(v))]);
            default:
              return y;
          }
        }

        replaceGroupStates = (y, {insideAnimated = false}) =>
            fuel.step(y, () => replaceGroupStatesNode(y, insideAnimated: insideAnimated));

        switch (x) {
          case Ref r:
            if (r.call != null) {
              final nc = rewriteGroup(r.call!, curOwner, curMotion, outerHasClick);
              return identical(nc, r.call) ? r : nc;
            }
            final nb = rewriteGroup(r.body, curOwner, curMotion, outerHasClick);
            return identical(nb, r.body) ? r : _withBody(r, nb);
          case Call c when c.name == 'StateOwner':
            final idLit = c.named['id'] as Lit?;
            final rawId = idLit?.code;
            final name = rawId?.substring(1, rawId.length - 1);
            final nextMotion = _extractOwnerMotion(c.named['motion'], aliasToCode) ?? const <String, X>{};
            final clickHere = c.named['cursor'] is Lit && (c.named['cursor']! as Lit).code == 'SystemMouseCursors.click';
            final newNamed = <String, X>{};
            for (final e in c.named.entries) {
              if (e.key == 'motion' && e.value is MapX && name != null && slotInfo.containsKey(name)) {
                final mm = e.value as MapX;
                final mk = <String>[], mv = <X>[];
                for (var i = 0; i < mm.keys.length; i++) {
                  if (classifyKey(mm.keys[i], name, null) == null) {
                    mk.add(mm.keys[i]);
                    mv.add(mm.items[i]);
                  }
                }
                if (mk.isNotEmpty) newNamed['motion'] = MapX(mk, mv);
              } else if (e.key == 'child') {
                newNamed['child'] = rewriteGroup(e.value, name ?? curOwner, name != null ? nextMotion : curMotion, clickHere);
              } else if (e.key == 'builder' && e.value is Fn) {
                final fn = e.value as Fn;
                newNamed['builder'] = Fn(fn.params, rewriteGroup(fn.body, name ?? curOwner, name != null ? nextMotion : curMotion, clickHere));
              } else {
                newNamed[e.key] = rewriteGroup(e.value, curOwner, curMotion, outerHasClick);
              }
            }
            return Call('StateOwner', named: newNamed, ctorConst: c.ctorConst)..why = c.why;
          case Call c when c.name == 'StateToggle' && c.named['group'] is Lit && (c.named['group']! as Lit).code == str(gName):
            final togLit = c.named['toggle']! as Lit;
            final togRaw = togLit.code.substring(1, togLit.code.length - 1);
            final cls = classifyKey(togRaw, curOwner, null);
            if (cls == null) {
              rwFailed = true;
              return c;
            }
            rewrittenToggles++;
            String? cbCall;
            if (c.named['onChanged'] case final Tap tap when targetDef.subst[tap] is Param) {
              final pName = (targetDef.subst[tap]! as Param).name;
              cbCall = 'widget.$pName?.call(true);';
            }
            final onTapCode = cbCall == null
                ? '() { FocusManager.instance.primaryFocus?.unfocus(); setState(() => $fieldName = ${cls.index}); }'
                : '() { FocusManager.instance.primaryFocus?.unfocus(); setState(() => $fieldName = ${cls.index}); $cbCall }';
            X w = Call(
              'GestureDetector',
              named: {
                'behavior': const Lit('HitTestBehavior.opaque'),
                'onTap': Lit(onTapCode, k: false),
                'child': rewriteGroup(c.named['child']!, curOwner, curMotion, outerHasClick),
              },
              ctorConst: false,
            );
            if (!outerHasClick) {
              w = Call(
                'MouseRegion',
                named: {
                  'cursor': const Lit('SystemMouseCursors.click'),
                  'opaque': const Lit('false'),
                  'child': w,
                },
                ctorConst: false,
              );
            }
            return w;
          case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') &&
              c.pos.length >= 2 &&
              c.pos.last is MapX:
            final holder = c.name == 'context.stateOf' && c.pos.length == 3 && c.pos[0] is Lit
                ? (c.pos[0] as Lit).code.substring(1, (c.pos[0] as Lit).code.length - 1)
                : null;
            final map = c.pos.last as MapX;
            final hasGroup = map.keys.any((k) => classifyKey(k, curOwner, holder) != null);
            if (!hasGroup) {
              return c.rebuild(
                pos: [for (final p in c.pos) rewriteGroup(p, curOwner, curMotion, outerHasClick)],
                named: {for (final e in c.named.entries) e.key: rewriteGroup(e.value, curOwner, curMotion, outerHasClick)},
              );
            }
            for (final k in map.keys) {
              if (classifyKey(k, curOwner, holder) != null) {
                final t = timingForKey(c, k, holder, curMotion);
                if (t == null || !t.isInstant) {
                  rwFailed = true;
                  return c;
                }
              }
            }
            return replaceGroupStates(c);
          case Sel s:
            return Sel(
              s.attr,
              rewriteGroup(s.flag, curOwner, curMotion, outerHasClick),
              rewriteGroup(s.on, curOwner, curMotion, outerHasClick),
              rewriteGroup(s.off, curOwner, curMotion, outerHasClick),
              renames: s.renames,
              otherOn: s.otherOn,
            );
          case Call c:
            final animated = _tryLowerAnimatedWidget(
              c,
              inspectGroupTiming,
              (sub) => replaceGroupStates(sub, insideAnimated: true),
              (sub) => rewriteGroup(sub, curOwner, curMotion, outerHasClick),
              svgByName,
            );
            if (animated != null) return animated;
            return c.rebuild(
              pos: [for (final p in c.pos) rewriteGroup(p, curOwner, curMotion, outerHasClick)],
              named: {for (final e in c.named.entries) e.key: rewriteGroup(e.value, curOwner, curMotion, outerHasClick)},
            );
          case ListX l:
            return l.rebuild([for (final i in l.items) rewriteGroup(i, curOwner, curMotion, outerHasClick)]);
          case Named nm:
            return Named(nm.name, rewriteGroup(nm.inner, curOwner, curMotion, outerHasClick));
          case Fn f:
            return Fn(f.params, rewriteGroup(f.body, curOwner, curMotion, outerHasClick));
          case Then t:
            return Then(rewriteGroup(t.target, curOwner, curMotion, outerHasClick), t.suffix);
          case Pick p:
            return Pick([for (final (w, v) in p.runs) (w, rewriteGroup(v, curOwner, curMotion, outerHasClick))], p.tokens);
          case Cond c:
            final nextTest = c.test.replaceAllMapped(
              RegExp(r"context\.isOn\('([^']*)'\)"),
              (m) {
                final cls = classifyKey(m[1]!, curOwner, null);
                return cls != null && cls.ok ? condCodeForSlot(cls.index, cls.dark) : m[0]!;
              },
            );
            return c.withParts(
              nextTest,
              rewriteGroup(c.item, curOwner, curMotion, outerHasClick),
              disjointTags: c.disjointTags,
              emitterOwned: c.emitterOwned,
            );
          case ForX f:
            return f.withParts(
              f.data == null ? null : rewriteGroup(f.data!, curOwner, curMotion, outerHasClick),
              rewriteGroup(f.body, curOwner, curMotion, outerHasClick),
            );
          case RecordX r:
            return RecordX([for (final (k, v) in r.fields) (k, rewriteGroup(v, curOwner, curMotion, outerHasClick))]);
          default:
            return x;
        }
      }

      rewriteGroup = (x, curOwner, curMotion, outerHasClick) =>
          fuel.step(x, () => rewriteGroupNode(x, curOwner, curMotion, outerHasClick));

      var rewritten = rewriteGroup(targetDef.body, null, const {}, false);
      if (fuel.spent || rwFailed || rewrittenToggles == 0) continue;
      // Verify no `StateToggle` for this group remained unrewritten (preventing
      // split reads/writes or an unmutated `prefer_final_fields` group index).
      var hasLeftoverGroupToggle = false;
      final seenVerify = Set<X>.identity();
      void verifyNoGroupToggle(X y) {
        if (hasLeftoverGroupToggle || !seenVerify.add(y)) return;
        switch (y) {
          case Ref r:
            verifyNoGroupToggle(r.call ?? r.body);
          case Sel s:
            verifyNoGroupToggle(s.flag);
            verifyNoGroupToggle(s.on);
            verifyNoGroupToggle(s.off);
          case Call c when c.name == 'StateToggle' && c.named['group'] is Lit && (c.named['group']! as Lit).code == str(gName):
            hasLeftoverGroupToggle = true;
          case Call c:
            c.pos.forEach(verifyNoGroupToggle);
            c.named.values.forEach(verifyNoGroupToggle);
          case MapX m:
            m.items.forEach(verifyNoGroupToggle);
          case ListX l:
            l.items.forEach(verifyNoGroupToggle);
          case Named nm:
            verifyNoGroupToggle(nm.inner);
          case Fn f:
            verifyNoGroupToggle(f.body);
          case Then t:
            verifyNoGroupToggle(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              verifyNoGroupToggle(v);
            }
          case Cond c:
            verifyNoGroupToggle(c.item);
          case ForX f:
            if (f.data != null) verifyNoGroupToggle(f.data!);
            verifyNoGroupToggle(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              verifyNoGroupToggle(v);
            }
          default:
        }
      }

      verifyNoGroupToggle(rewritten);
      if (hasLeftoverGroupToggle) continue;

      // Commit lowered group!
      _stateGroups.remove(gName);
      for (final elemId in _motion.keys.toList()) {
        if (consumedHolders.contains(_so(elemId))) {
          _motion.remove(elemId);
          continue;
        }
        final table = _motion[elemId]!;
        table.removeWhere((rawK, _) {
          final cls = classifyKey(_sk(rawK), null, null);
          return cls != null && cls.ok;
        });
        if (table.isEmpty) _motion.remove(elemId);
      }

      // Drop now-unreferenced `id:`s (and unwrap dead `StateOwner`s) for group owners inside `rewritten`.
      final stillRef = <String>{};
      final seenCheck = Set<X>.identity();
      void scanStillRef(X y) {
        if (!seenCheck.add(y)) return;
        switch (y) {
          case Ref r:
            scanStillRef(r.call ?? r.body);
          case Lit l:
            for (final m in RegExp(r"'([^'\\$]*)'").allMatches(l.code)) {
              for (final p in m[1]!.split(' ')) {
                if (ownerOf(p) case (final name, _)) stillRef.add(name);
              }
            }
          case Call c when c.name == 'StateOwner':
            for (final e in c.named.entries) {
              if (e.key != 'id') scanStillRef(e.value);
            }
          case Call c when c.name == 'context.stateOf' && c.pos.isNotEmpty && c.pos[0] is Lit:
            final rawH = (c.pos[0] as Lit).code;
            if (rawH.length >= 2 && rawH.startsWith("'")) {
              stillRef.add(rawH.substring(1, rawH.length - 1));
            }
            c.pos.forEach(scanStillRef);
            c.named.values.forEach(scanStillRef);
          case Call c:
            c.pos.forEach(scanStillRef);
            c.named.values.forEach(scanStillRef);
          case MapX m:
            for (final k in m.keys) {
              for (final p in k.split(' ')) {
                if (ownerOf(p) case (final name, _)) stillRef.add(name);
              }
            }
            m.items.forEach(scanStillRef);
          case ListX l:
            l.items.forEach(scanStillRef);
          case Named nm:
            scanStillRef(nm.inner);
          case Fn f:
            scanStillRef(f.body);
          case Then t:
            scanStillRef(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanStillRef(v);
            }
          case Cond c:
            for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
              for (final p in m[1]!.split(' ')) {
                if (ownerOf(p) case (final name, _)) stillRef.add(name);
              }
            }
            scanStillRef(c.item);
          case ForX f:
            if (f.data != null) scanStillRef(f.data!);
            scanStillRef(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              scanStillRef(v);
            }
          default:
        }
      }

      scanStillRef(rewritten);
      for (final e in _motion.entries) {
        stillRef.add(_so(e.key));
        for (final rawK in e.value.keys) {
          for (final p in _sk(rawK).split(' ')) {
            if (ownerOf(p) case (final name, _)) stillRef.add(name);
          }
        }
      }

      bool hasOwnLocalReads(X root) {
        var found = false;
        final seen = Set<X>.identity();
        void go(X y) {
          if (found || !seen.add(y)) return;
          switch (y) {
            case Ref r:
              go(r.call ?? r.body);
            case Call c when c.name == 'StateOwner':
              return;
            case Call c when c.name == 'context.state':
              found = true;
            case Call c when c.name == 'StateToggle':
              if (_inspectStateToggle(c).isLocal) found = true;
              c.named.values.forEach(go);
            case Call c:
              c.pos.forEach(go);
              c.named.values.forEach(go);
            case ListX l:
              l.items.forEach(go);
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
              if (RegExp(r"context\.isOn\('([^']*)'\)")
                  .allMatches(c.test)
                  .any((m) => m[1]!.startsWith(':') || m[1]!.contains(' :'))) {
                found = true;
              }
              go(c.item);
            case ForX f:
              if (f.data != null) go(f.data!);
              go(f.body);
            case RecordX r:
              for (final (_, v) in r.fields) {
                go(v);
              }
            default:
          }
        }

        go(root);
        return found;
      }

      late final X Function(X y) cleanupGroupOwners;
      X cleanupGroupOwnersNode(X y) {
        switch (y) {
          case Ref r:
            if (r.call != null) return r;
            final nb = cleanupGroupOwners(r.body);
            return identical(nb, r.body) ? r : _withBody(r, nb);
          case Call c when c.name == 'StateOwner':
            final idLit = c.named['id'] as Lit?;
            final rawId = idLit?.code;
            final name = rawId?.substring(1, rawId.length - 1);
            final inner = c.named['child'] ?? (c.named['builder'] is Fn ? (c.named['builder']! as Fn).body : null);
            final cleanedInner = inner == null ? null : cleanupGroupOwners(inner);
            if (name != null && slotInfo.containsKey(name) && !stillRef.contains(name)) {
              if (cleanedInner != null && !hasOwnLocalReads(cleanedInner)) {
                final cursor = c.named['cursor'];
                if (cursor == null || (cursor is Lit && cursor.code == 'MouseCursor.defer')) {
                  return cleanedInner;
                }
                return Call('MouseRegion', named: {'cursor': cursor, 'opaque': const Lit('false'), 'child': cleanedInner});
              }
              return Call(
                'StateOwner',
                named: {
                  for (final e in c.named.entries)
                    if (e.key != 'id')
                      e.key: e.key == 'child'
                          ? cleanedInner!
                          : (e.key == 'builder' && e.value is Fn
                              ? Fn((e.value as Fn).params, cleanedInner!)
                              : cleanupGroupOwners(e.value)),
                },
                ctorConst: c.ctorConst,
              )..why = c.why;
            }
            return Call(
              'StateOwner',
              named: {
                for (final e in c.named.entries)
                  e.key: e.key == 'child'
                      ? cleanedInner!
                      : (e.key == 'builder' && e.value is Fn
                          ? Fn((e.value as Fn).params, cleanedInner!)
                          : cleanupGroupOwners(e.value)),
              },
              ctorConst: c.ctorConst,
            )..why = c.why;
          case Sel s:
            return Sel(
              s.attr,
              cleanupGroupOwners(s.flag),
              cleanupGroupOwners(s.on),
              cleanupGroupOwners(s.off),
              renames: s.renames,
              otherOn: s.otherOn,
            );
          case Call c:
            return c.rebuild(
              pos: [for (final p in c.pos) cleanupGroupOwners(p)],
              named: {for (final e in c.named.entries) e.key: cleanupGroupOwners(e.value)},
            );
          case ListX l:
            return l.rebuild([for (final i in l.items) cleanupGroupOwners(i)]);
          case Named nm:
            return Named(nm.name, cleanupGroupOwners(nm.inner));
          case Fn f:
            return Fn(f.params, cleanupGroupOwners(f.body));
          case Then t:
            return Then(cleanupGroupOwners(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (w, v) in p.runs) (w, cleanupGroupOwners(v))], p.tokens);
          case Cond c:
            return c.withItem(cleanupGroupOwners(c.item));
          case ForX f:
            return f.withParts(f.data == null ? null : cleanupGroupOwners(f.data!), cleanupGroupOwners(f.body));
          case RecordX r:
            return RecordX([for (final (k, v) in r.fields) (k, cleanupGroupOwners(v))]);
          default:
            return y;
        }
      }

      // The group is lowered by now: this only tidies, so running out leaves
      // the owners where they are.
      final tidyFuel = _RewriteFuel(options.rewriteFuel);
      cleanupGroupOwners = (y) => tidyFuel.step(y, () => cleanupGroupOwnersNode(y));

      final tidied = cleanupGroupOwners(rewritten);
      if (!tidyFuel.spent) rewritten = tidied;
      targetDef.body = rewritten;
      targetDef.localGroups.add(_LocalGroupSlot(fieldName, initialIndex));
      if (pendingRootRef != null) {
        pendingRootRef.call = Call(targetDef.name);
        _defs.add(targetDef);
        defsByName[targetDef.name] = targetDef;
      }
      anyChanged = true;
    }

    return anyChanged;
  }

  /// Atomically lowers child `_Def`s that read an enclosing local `StateOwner`'s
  /// state (at any nesting depth) by adding explicit boolean parameters
  /// (`hovered`, `pressed`, `checked`, ...) on the children and forwarding them
  /// down from every enclosing lowered `StateOwner`.
  bool _lowerForwardedEnclosingReaders(
    Map<String, _Def> defsByName,
    Map<String, String> aliasToCode,
    Map<String, String> svgByName,
  ) {
    final readsEnclosing = _computeDefsReadingEnclosingOwner(defsByName);
    final candidateNames = <String>{
      for (final d in _defs)
        if (readsEnclosing[d.name] == true) d.name,
    };
    if (candidateNames.isEmpty) return false;

    // Record every call site of each candidate `_Def`: either directly inside a
    // `StateOwner` or forwarded through another candidate `_Def`.
    final callSites = <String, List<({_Def? callerDef, Call? directOwner, bool ok})>>{
      for (final n in candidateNames) n: [],
    };
    final ownerDef = Map<Call, _Def>.identity();

    void scanCalls(X root, _Def? def) {
      final seen = Set<X>.identity();
      void walk(X x, Call? curOwner, {required bool ownerInLoop}) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body, curOwner, ownerInLoop: ownerInLoop);
          case ForX f:
            if (f.data != null) walk(f.data!, curOwner, ownerInLoop: ownerInLoop);
            walk(f.body, curOwner, ownerInLoop: curOwner == null ? true : ownerInLoop);
          case Call c when c.name == 'StateOwner':
            if (def != null) ownerDef[c] = def;
            if (c.named['child'] case final ch?) walk(ch, c, ownerInLoop: ownerInLoop);
            if (c.named['builder'] case final Fn fn) walk(fn.body, c, ownerInLoop: ownerInLoop);
          case Call c:
            if (candidateNames.contains(c.name)) {
              if (curOwner != null) {
                final okOwner =
                    def != null &&
                    !ownerInLoop &&
                    !curOwner.named.containsKey('id') &&
                    !curOwner.named.containsKey('controller');
                callSites[c.name]!.add((callerDef: def, directOwner: okOwner ? curOwner : null, ok: okOwner));
              } else {
                final okPassThrough = def != null && candidateNames.contains(def.name) && !ownerInLoop;
                callSites[c.name]!.add((callerDef: def, directOwner: null, ok: okPassThrough));
              }
            }
            for (final p in c.pos) {
              walk(p, curOwner, ownerInLoop: ownerInLoop);
            }
            for (final v in c.named.values) {
              walk(v, curOwner, ownerInLoop: ownerInLoop);
            }
          case ListX l:
            for (final i in l.items) {
              walk(i, curOwner, ownerInLoop: ownerInLoop);
            }
          case Named nm:
            walk(nm.inner, curOwner, ownerInLoop: ownerInLoop);
          case Fn f:
            walk(f.body, curOwner, ownerInLoop: ownerInLoop);
          case Then t:
            walk(t.target, curOwner, ownerInLoop: ownerInLoop);
          case Pick p:
            for (final (_, v) in p.runs) {
              walk(v, curOwner, ownerInLoop: ownerInLoop);
            }
          case Cond c:
            walk(c.item, curOwner, ownerInLoop: ownerInLoop);
          case RecordX r:
            for (final (_, v) in r.fields) {
              walk(v, curOwner, ownerInLoop: ownerInLoop);
            }
          default:
        }
      }

      walk(root, null, ownerInLoop: false);
    }

    if (_tree != null) scanCalls(_tree!, null);
    for (final d in _defs) {
      scanCalls(d.body, d);
    }

    // Resolve the transitive root anonymous `StateOwner`s for every candidate `_Def`.
    final rootOwnersMemo = <String, List<Call>?>{};
    final visitingRoots = <String>{};
    List<Call>? resolveRoots(String name) {
      if (rootOwnersMemo.containsKey(name)) return rootOwnersMemo[name];
      if (!visitingRoots.add(name)) return null;
      final sites = callSites[name]!;
      if (sites.isEmpty) {
        visitingRoots.remove(name);
        return rootOwnersMemo[name] = null;
      }
      final owners = <Call>[];
      var ok = true;
      for (final s in sites) {
        if (!s.ok) {
          ok = false;
          break;
        }
        if (s.directOwner != null) {
          owners.add(s.directOwner!);
        } else {
          final parentRoots = resolveRoots(s.callerDef!.name);
          if (parentRoots == null || parentRoots.isEmpty) {
            ok = false;
            break;
          }
          owners.addAll(parentRoots);
        }
      }
      visitingRoots.remove(name);
      return rootOwnersMemo[name] = (ok && owners.isNotEmpty) ? owners : null;
    }

    // Pre-scan each candidate's own direct reads, motion consistency, toggle consistency, and child candidate calls.
    final ownAtoms = <String, Set<String>>{};
    final childCallees = <String, Set<String>>{};
    final sharedMotionByDef = <String, Map<String, X>>{};
    final toggleInfoByDef = <String, ({String? atom, String? altAtom})>{};
    final eligible = <String>{};

    for (final name in candidateNames) {
      final owners = resolveRoots(name);
      if (owners == null || owners.isEmpty) continue;
      final child = defsByName[name]!;

      // Verify all enclosing root StateOwners agree on motion timing and local toggle atom.
      Map<String, X>? sharedMotion;
      String? sharedMotionSig;
      String? toggleAtom;
      String? toggleAltAtom;
      var toggleSet = false;
      var consistent = true;
      for (final o in owners) {
        final map = _extractOwnerMotion(o.named['motion'], aliasToCode);
        if (map == null) {
          consistent = false;
          break;
        }
        final sig = [
          for (final k in map.keys.toList()..sort()) '$k=${_parseSimpleTiming(map[k], aliasToCode)}',
        ].join('|');
        if (sharedMotionSig == null) {
          sharedMotionSig = sig;
          sharedMotion = map;
        } else if (sharedMotionSig != sig) {
          consistent = false;
          break;
        }
        final tInfo = _scanOwnerLocalToggle(o);
        if (!tInfo.ok) {
          consistent = false;
          break;
        }
        if (!toggleSet) {
          toggleAtom = tInfo.atom;
          toggleAltAtom = tInfo.altAtom;
          toggleSet = true;
        } else if (toggleAtom != tInfo.atom || toggleAltAtom != tInfo.altAtom) {
          consistent = false;
          break;
        }
      }
      if (!consistent || sharedMotion == null) continue;

      final usedAtoms = <String>{};
      final callees = <String>{};
      var valid = true;
      final seen = Set<X>.identity();
      void scanChild(X x) {
        if (!valid || !seen.add(x)) return;
        switch (x) {
          case Ref r:
            scanChild(r.call ?? r.body);
          case Call c when c.name == 'StateOwner':
            return;
          case Call c when c.name == 'StateToggle':
            if (_inspectStateToggle(c).isLocal) {
              valid = false;
              return;
            }
            for (final v in c.named.values) {
              scanChild(v);
            }
          case Call c when c.name == 'context.state':
            if (c.pos.length != 2 || c.pos[1] is! MapX) {
              valid = false;
              return;
            }
            final map = c.pos[1] as MapX;
            for (final k in map.keys) {
              if (!_isPureLocalKey(k, toggleAtom: toggleAtom, toggleAltAtom: toggleAltAtom)) {
                valid = false;
                return;
              }
              for (final a in _localAtomsOfKey(k)) {
                usedAtoms.add((toggleAltAtom != null && a == toggleAltAtom) ? toggleAtom! : a);
              }
            }
            if (_effectiveStateTiming(c, sharedMotion!, aliasToCode) == null) {
              valid = false;
              return;
            }
            scanChild(c.pos[0]);
            map.items.forEach(scanChild);
          case Call c:
            if (defsByName.containsKey(c.name) && readsEnclosing[c.name] == true) {
              if (!candidateNames.contains(c.name) || c.name == name) {
                valid = false;
                return;
              }
              callees.add(c.name);
            }
            c.pos.forEach(scanChild);
            c.named.values.forEach(scanChild);
          case ListX l:
            l.items.forEach(scanChild);
          case Named nm:
            scanChild(nm.inner);
          case Fn f:
            scanChild(f.body);
          case Then t:
            scanChild(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              scanChild(v);
            }
          case Cond c:
            if (RegExp(r"context\.isOn\('([^']*)'\)")
                .allMatches(c.test)
                .any((m) => m[1]!.startsWith(':') || m[1]!.contains(' :'))) {
              valid = false;
              return;
            }
            scanChild(c.item);
          case ForX f:
            if (f.data != null) scanChild(f.data!);
            scanChild(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              scanChild(v);
            }
          default:
        }
      }

      scanChild(child.body);
      if (!valid) continue;
      eligible.add(name);
      ownAtoms[name] = usedAtoms;
      childCallees[name] = callees;
      sharedMotionByDef[name] = sharedMotion;
      toggleInfoByDef[name] = (atom: toggleAtom, altAtom: toggleAltAtom);
    }

    // Prune candidates whose callees are ineligible or have mismatched toggle atoms, and propagate atoms bottom-up.
    // Each round of these drops a candidate or adds an atom, or is the last.
    final rounds = _RewriteFuel(options.rewriteFuel);
    var pruning = true;
    while (pruning && rounds.round()) {
      pruning = false;
      for (final name in eligible.toList()) {
        for (final callee in childCallees[name]!) {
          if (!eligible.contains(callee)) {
            eligible.remove(name);
            pruning = true;
            break;
          }
        }
      }
    }
    if (eligible.isEmpty) return false;

    final totalAtoms = <String, Set<String>>{for (final n in eligible) n: {...ownAtoms[n]!}};
    var propChanged = true;
    while (propChanged && rounds.round()) {
      propChanged = false;
      for (final name in eligible) {
        for (final callee in childCallees[name]!) {
          final before = totalAtoms[name]!.length;
          totalAtoms[name]!.addAll(totalAtoms[callee]!);
          if (totalAtoms[name]!.length != before) propChanged = true;
        }
      }
    }

    // Build param lists for every eligible candidate.
    final atomParamsByDef = <String, List<(String, String)>>{};
    for (final name in eligible.toList()) {
      final atoms = totalAtoms[name]!;
      if (atoms.isEmpty) {
        eligible.remove(name);
        continue;
      }
      final child = defsByName[name]!;
      final existingParams = {for (final (p, _) in child.params) p};
      final tInfo = toggleInfoByDef[name]!;
      final ordered = [
        for (final a in const ['hover', 'active', 'focus', 'focus-visible', 'focus-within'])
          if (atoms.contains(a)) a,
        if (tInfo.atom != null && atoms.contains(tInfo.atom)) tInfo.atom!,
      ];
      final params = <(String, String)>[];
      final seenP = <String>{};
      var nameOk = true;
      for (final a in ordered) {
        final pName = _paramNameForAtom(a);
        if (!seenP.add(pName) ||
            existingParams.contains(pName) ||
            Emitter._reservedParams.contains(pName) ||
            tokens.isTaken(pName)) {
          nameOk = false;
          break;
        }
        params.add((a, pName));
      }
      if (!nameOk) {
        eligible.remove(name);
        continue;
      }
      atomParamsByDef[name] = params;
    }

    // Re-prune after param name checks.
    pruning = true;
    while (pruning && rounds.round()) {
      pruning = false;
      for (final name in eligible.toList()) {
        if (childCallees[name]!.any((c) => !eligible.contains(c))) {
          eligible.remove(name);
          atomParamsByDef.remove(name);
          pruning = true;
        }
      }
    }
    if (eligible.isEmpty) return false;

    // Stage rewritten child bodies (forwarding params through intermediate candidates too).
    final stagedChildren = <String, ({X body, List<(String, String)> addedParams, Map<X, X> addedSubst, List<(String, String)> atomParams})>{};
    for (final name in eligible) {
      final child = defsByName[name]!;
      final atomParams = atomParamsByDef[name]!;
      final tInfo = toggleInfoByDef[name]!;
      final addedSubst = Map<X, X>.identity();
      final sentinelByAtom = <String, X>{};
      for (final (a, pName) in atomParams) {
        final sentinel = Lit('__enclosing_state_${name}_$a', k: false);
        addedSubst[sentinel] = Param(pName);
        sentinelByAtom[a] = sentinel;
      }

      X condExprForChild(String key) {
        final parts = <X>[];
        for (final part in key.split(' ')) {
          if (part == 'scheme:dark') {
            parts.add(const Lit(darkScheme, k: false));
            continue;
          }
          if (!part.startsWith(':')) continue;
          for (final a in cssStateAtoms(part.substring(1))) {
            final canon = (tInfo.altAtom != null && a == tInfo.altAtom) ? tInfo.atom! : a;
            parts.add(sentinelByAtom[canon]!);
          }
        }
        if (parts.length == 1) return parts.single;
        final names = [
          for (final p in parts)
            if (p is Lit && p.code == darkScheme)
              darkScheme
            else
              () {
                final pn = (addedSubst[p]! as Param).name;
                return child.isStateful ? 'widget.$pn' : pn;
              }(),
        ];
        return Param('(${names.join(' && ')})');
      }

      final rewritten = _rewriteScopeWithCond(
        child.body,
        child,
        defsByName,
        sharedMotionByDef[name]!,
        aliasToCode,
        svgByName,
        condExprForChild,
        (_) => '',
        _RewriteFuel(options.rewriteFuel),
        forwardedChildren: atomParamsByDef,
        forwardExprByAtom: sentinelByAtom,
      );
      if (rewritten == null) continue;
      stagedChildren[name] = (
        body: rewritten,
        addedParams: [for (final (_, pName) in atomParams) (pName, 'bool')],
        addedSubst: addedSubst,
        atomParams: atomParams,
      );
    }

    // Drop any staged child calling a child that failed to stage.
    pruning = true;
    while (pruning && rounds.round()) {
      pruning = false;
      for (final name in stagedChildren.keys.toList()) {
        if (childCallees[name]!.any((c) => !stagedChildren.containsKey(c))) {
          stagedChildren.remove(name);
          pruning = true;
        }
      }
    }
    if (stagedChildren.isEmpty || rounds.spent) return false;

    // Fixpoint: drop any staged child whose enclosing root StateOwner caller cannot lower.
    while (stagedChildren.isNotEmpty && rounds.round()) {
      final stagedBefore = stagedChildren.length;
      final forwardMap = {
        for (final e in stagedChildren.entries) e.key: e.value.atomParams,
      };
      final stagedParents = <_Def, ({X body, List<_LocalStateSlot> slots})>{};
      final loweredOwners = Set<Call>.identity();

      final callingDefs = <_Def>{
        for (final name in stagedChildren.keys)
          for (final o in rootOwnersMemo[name]!)
            if (ownerDef[o] case final d?) d,
      };
      // Avoid mutating a staged child into a StatefulWidget during Pass 2 (would change its `widget.` prefix).
      final conflict = [for (final d in callingDefs) if (stagedChildren.containsKey(d.name)) d.name];
      if (conflict.isNotEmpty) {
        for (final bad in conflict) {
          stagedChildren.remove(bad);
        }
        continue;
      }

      for (final d in callingDefs) {
        final res = _stageDefLocalOwners(
          d,
          defsByName,
          readsEnclosing,
          aliasToCode,
          svgByName,
          forwardedChildren: forwardMap,
          loweredOwnersOut: loweredOwners,
        );
        if (res != null) stagedParents[d] = res;
      }

      final failedChildren = <String>[
        for (final name in stagedChildren.keys)
          if (rootOwnersMemo[name]!.any((o) => !loweredOwners.contains(o)) ||
              childCallees[name]!.any((c) => !stagedChildren.containsKey(c)))
            name,
      ];
      if (failedChildren.isEmpty) {
        // Atomic commit: update all staged children and all staged parent `_Def`s.
        for (final e in stagedChildren.entries) {
          final child = defsByName[e.key]!;
          child.body = e.value.body;
          child.params.addAll(e.value.addedParams);
          child.subst.addAll(e.value.addedSubst);
          for (final (pName, _) in e.value.addedParams) {
            tokens.reserve(pName);
          }
        }
        for (final e in stagedParents.entries) {
          e.key.body = e.value.body;
          e.key.localStates.addAll(e.value.slots);
        }
        return true;
      }
      for (final bad in failedChildren) {
        stagedChildren.remove(bad);
      }
      if (stagedChildren.length >= stagedBefore) return false;
    }
    return false;
  }

  /// Fixpoint analysis: which `_Def`s read (or toggle) an enclosing
  /// `StateOwner` via `context.state(...)`, `context.isOn(...)`, or a local
  /// `StateToggle` outside any nested `StateOwner` of their own.
  Map<String, bool> _computeDefsReadingEnclosingOwner(Map<String, _Def> defsByName) {
    final direct = <String, bool>{};
    final calledDefs = <String, Set<String>>{};

    for (final d in _defs) {
      var reads = false;
      final calls = <String>{};
      final seen = Set<X>.identity();
      void walk(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body);
          case Call c when c.name == 'StateOwner':
            return;
          case Call c when c.name == 'StateToggle':
            if (_inspectStateToggle(c).isLocal) reads = true;
            c.named.values.forEach(walk);
          case Call c when c.name == 'context.state':
            reads = true;
          case Call c:
            if (defsByName.containsKey(c.name)) calls.add(c.name);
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
            if (RegExp(r"context\.isOn\('([^']*)'\)")
                .allMatches(c.test)
                .any((m) => m[1]!.startsWith(':') || m[1]!.contains(' :'))) {
              reads = true;
            }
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

      walk(d.body);
      direct[d.name] = reads;
      calledDefs[d.name] = calls;
    }

    // Each round marks one def more or is the last: at most one a def.
    var changed = true;
    for (var round = 0; changed && round <= _defs.length; round++) {
      changed = false;
      for (final d in _defs) {
        if (direct[d.name] == true) continue;
        if (calledDefs[d.name]!.any((callee) => direct[callee] == true)) {
          direct[d.name] = true;
          changed = true;
        }
      }
    }
    return direct;
  }

  static _SimpleTiming? _parseSimpleTiming(X? x, Map<String, String> aliasToCode) {
    if (x == null) return const _SimpleTiming(0, 'Curves.linear');
    if (x is! Lit) return null;
    var code = x.code.trim();
    if (code.startsWith('const ')) code = code.substring(6).trim();
    if (aliasToCode[code] case final raw?) code = raw;
    if (code == 'Timing.none') return const _SimpleTiming(0, 'Curves.linear');
    if (code.contains('delay:') || code.contains('back:') || code.startsWith('Timing.widths')) return null;
    final m = RegExp(r'^Timing\((\d+),\s*(.+)\)$').firstMatch(code);
    if (m == null) return null;
    final ms = int.tryParse(m[1]!);
    if (ms == null) return null;
    final curve = m[2]!.trim();
    final okCurve = curve.startsWith('Curves.') || (curve.startsWith('Cubic(') && curve.endsWith(')'));
    if (!okCurve) return null;
    return _SimpleTiming(ms, curve);
  }

  static _SimpleTiming? _effectiveStateTiming(
    Call c,
    Map<String, X> ownerMotion,
    Map<String, String> aliasToCode,
  ) {
    if (c.pos.length != 2 || c.pos[1] is! MapX) return null;
    final map = c.pos[1] as MapX;
    if (map.keys.isEmpty) return const _SimpleTiming(0, 'Curves.linear');
    if (c.named['timing'] case final t?) {
      return _parseSimpleTiming(t, aliasToCode);
    }
    final localMotion = c.named['motion'] is MapX
        ? {
            for (var i = 0; i < (c.named['motion']! as MapX).keys.length; i++)
              (c.named['motion']! as MapX).keys[i]: (c.named['motion']! as MapX).items[i],
          }
        : ownerMotion;
    _SimpleTiming? unified;
    for (final k in map.keys) {
      final t = _parseSimpleTiming(localMotion[k], aliasToCode);
      if (t == null) return null;
      if (t.isInstant) continue;
      if (unified == null) {
        unified = t;
      } else if (unified != t) {
        return null;
      }
    }
    return unified ?? const _SimpleTiming(0, 'Curves.linear');
  }

  static bool _isPureLocalKey(String key, {String? toggleAtom, String? toggleAltAtom}) {
    var hasLocal = false;
    var hasPrimary = false;
    var hasAlt = false;
    for (final part in key.split(' ')) {
      if (part == 'scheme:dark') continue;
      if (!part.startsWith(':')) return false;
      final atoms = cssStateAtoms(part.substring(1));
      if (atoms.isEmpty) return false;
      for (final a in atoms) {
        if (_pureLocalAtoms.contains(a)) continue;
        if (toggleAtom != null && a == toggleAtom) {
          hasPrimary = true;
          continue;
        }
        if (toggleAltAtom != null && a == toggleAltAtom) {
          hasAlt = true;
          continue;
        }
        return false;
      }
      hasLocal = true;
    }
    return hasLocal && !(hasPrimary && hasAlt);
  }

  static Iterable<String> _localAtomsOfKey(String key) sync* {
    for (final part in key.split(' ')) {
      if (part.startsWith(':')) yield* cssStateAtoms(part.substring(1));
    }
  }

  static String _condStringForKey(String key, _LocalStateSlot slot) {
    final fields = <String>[];
    for (final part in key.split(' ')) {
      if (part == 'scheme:dark') {
        fields.add(darkScheme);
        continue;
      }
      if (!part.startsWith(':')) continue;
      for (final a in cssStateAtoms(part.substring(1))) {
        if (slot.matchesToggleAtom(a)) {
          fields.add(slot.toggleField);
        } else {
          fields.add(switch (a) {
            'hover' => slot.hoverField,
            'active' => slot.pressField,
            'focus' => slot.focusField,
            'focus-visible' => slot.focusVisibleField,
            'focus-within' => slot.focusWithinField,
            _ => '',
          });
        }
      }
    }
    return fields.length == 1 ? fields.single : '(${fields.join(' && ')})';
  }

  static bool _hasInheritFalse(X x) => switch (x) {
    Sel s => _hasInheritFalse(s.on) || _hasInheritFalse(s.off),
    Call c when c.name == 'TextStyle' => (c.named['inherit'] as Lit?)?.code == 'false',
    Call c => c.pos.any(_hasInheritFalse) || c.named.values.any(_hasInheritFalse),
    ListX l => l.items.any(_hasInheritFalse),
    Pick p => p.runs.any((r) => _hasInheritFalse(r.$2)),
    Tok t => _hasInheritFalse(t.value),
    _ => false,
  };

  /// Walks [d.body] bottom-up (skipping `ForX` loops), lowering every eligible
  /// anonymous local `StateOwner` to state fields on [d].
  bool _lowerDefLocalOwners(
    _Def d,
    Map<String, _Def> defsByName,
    Map<String, bool> readsEnclosing,
    Map<String, String> aliasToCode,
    Map<String, String> svgByName,
  ) {
    final res = _stageDefLocalOwners(d, defsByName, readsEnclosing, aliasToCode, svgByName);
    if (res == null) return false;
    d.body = res.body;
    d.localStates.addAll(res.slots);
    return true;
  }

  /// Pure (non-mutating) staging version of [_lowerDefLocalOwners] so atomic
  /// multi-def lowering can verify all callers before committing.
  ({X body, List<_LocalStateSlot> slots})? _stageDefLocalOwners(
    _Def d,
    Map<String, _Def> defsByName,
    Map<String, bool> readsEnclosing,
    Map<String, String> aliasToCode,
    Map<String, String> svgByName, {
    Map<String, List<(String atom, String paramName)>> forwardedChildren = const {},
    Set<Call>? loweredOwnersOut,
  }) {
    final loweredByIdentity = Map<X, X>.identity();
    final addedSlots = <_LocalStateSlot>[];
    var changed = false;
    final fuel = _RewriteFuel(options.rewriteFuel);

    late final X Function(X x, {required bool inLoop}) visit;
    X visitNode(X x, {required bool inLoop}) {
      if (d.subst.containsKey(x)) return x;
      if (loweredByIdentity[x] case final prev?) return prev;
      switch (x) {
        case ForX _:
          return x; // Never share one StatefulWidget field across multiple loop iterations.
        case Ref r:
          if (r.call != null) {
            final nc = visit(r.call!, inLoop: inLoop);
            return identical(nc, r.call) ? r : nc;
          }
          final nb = visit(r.body, inLoop: inLoop);
          if (identical(nb, r.body)) return r;
          final copy = Ref(
            nb,
            hint: r.hint,
            forced: r.forced,
            name: r.name,
            id: r.id,
            extractable: r.extractable,
            pinned: r.pinned,
            paintBoundary: r.paintBoundary,
          );
          loweredByIdentity[r] = copy;
          return copy;
        case Sel s:
          final nf = visit(s.flag, inLoop: inLoop);
          final non = visit(s.on, inLoop: inLoop);
          final noff = visit(s.off, inLoop: inLoop);
          if (identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)) return s;
          return Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
        case Call c when c.name == 'StateOwner':
          // First recursively lower any nested anonymous StateOwners inside child/builder.
          final rawChild = c.named['child'];
          final rawBuilder = c.named['builder'];
          var childChanged = false;
          X? nextChild = rawChild;
          X? nextBuilder = rawBuilder;
          if (rawChild != null) {
            nextChild = visit(rawChild, inLoop: inLoop);
            if (!identical(nextChild, rawChild)) childChanged = true;
          } else if (rawBuilder is Fn) {
            final nb = visit(rawBuilder.body, inLoop: inLoop);
            if (!identical(nb, rawBuilder.body)) {
              nextBuilder = Fn(rawBuilder.params, nb);
              childChanged = true;
            }
          }
          final curSo = childChanged
              ? Call(
                  'StateOwner',
                  named: {
                    for (final e in c.named.entries)
                      e.key: e.key == 'child'
                          ? nextChild!
                          : (e.key == 'builder' ? nextBuilder! : e.value),
                  },
                  ctorConst: c.ctorConst,
                )
              : c;
          if (!inLoop) {
            final slotIndex = d.localStates.length + addedSlots.length;
            final suffix = slotIndex == 0 ? '' : Emitter._alphaSuffix(slotIndex);
            final lowered = _tryLowerOwnerCall(
              curSo,
              d,
              suffix,
              defsByName,
              readsEnclosing,
              aliasToCode,
              svgByName,
              fuel,
              forwardedChildren: forwardedChildren,
            );
            if (lowered != null) {
              if (lowered.slot case final s?) addedSlots.add(s);
              loweredOwnersOut?.add(c);
              changed = true;
              loweredByIdentity[c] = lowered.widget;
              return lowered.widget;
            }
          }
          if (childChanged) loweredByIdentity[c] = curSo;
          return curSo;
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = visit(p, inLoop: inLoop);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = visit(e.value, inLoop: inLoop);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          if (!diff) return c;
          final rebuilt = c.rebuild(pos: pos, named: named);
          loweredByIdentity[c] = rebuilt;
          return rebuilt;
        case MapX m:
          var diff = false;
          final items = [
            for (final i in m.items)
              () {
                final ni = visit(i, inLoop: inLoop);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? MapX(m.keys, items) : m;
        case TypedListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = visit(i, inLoop: inLoop);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? TypedListX(l.elementType, items) : l;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = visit(i, inLoop: inLoop);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? ListX(items) : l;
        case Named nm:
          final ni = visit(nm.inner, inLoop: inLoop);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = visit(f.body, inLoop: inLoop);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = visit(t.target, inLoop: inLoop);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (w, v) in p.runs)
              () {
                final nv = visit(v, inLoop: inLoop);
                if (!identical(nv, v)) diff = true;
                return (w, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = visit(c.item, inLoop: inLoop);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case RecordX r:
          var diff = false;
          final fields = [
            for (final (k, v) in r.fields)
              () {
                final nv = visit(v, inLoop: inLoop);
                if (!identical(nv, v)) diff = true;
                return (k, nv);
              }(),
          ];
          return diff ? RecordX(fields) : r;
        default:
          return x;
      }
    }

    visit = (x, {required inLoop}) => fuel.step(x, () => visitNode(x, inLoop: inLoop));

    final nextBody = visit(d.body, inLoop: false);
    return changed && !fuel.spent ? (body: nextBody, slots: addedSlots) : null;
  }

  ({X widget, _LocalStateSlot? slot})? _tryLowerOwnerCall(
    Call so,
    _Def d,
    String suffix,
    Map<String, _Def> defsByName,
    Map<String, bool> readsEnclosing,
    Map<String, String> aliasToCode,
    Map<String, String> svgByName,
    _RewriteFuel fuel, {
    Map<String, List<(String atom, String paramName)>> forwardedChildren = const {},
  }) {
    if (so.named.containsKey('id') ||
        so.named.containsKey('controller') ||
        so.named.containsKey('localToggle') ||
        so.named.containsKey('localGroup')) {
      return null;
    }
    for (final flag in const ['hover', 'press', 'focus', 'within']) {
      if (so.named[flag] case final v? when v is! Lit || (v.code != 'true' && v.code != 'false')) {
        return null;
      }
    }
    final rawInner = so.named['child'] ?? (so.named['builder'] is Fn ? (so.named['builder']! as Fn).body : null);
    if (rawInner == null) return null;

    final ownerMotion = _extractOwnerMotion(so.named['motion'], aliasToCode);
    if (ownerMotion == null) return null;

    // Pass 1a: discover any local `StateToggle` in `so`'s direct scope.
    final toggleInfo = _scanOwnerLocalToggle(so);
    if (!toggleInfo.ok) return null;
    final toggleAtom = toggleInfo.atom;
    final toggleAltAtom = toggleInfo.altAtom;

    // Pass 1b: validate every local read and `StateToggle.onChanged` in `so`'s own scope.
    final usedAtoms = <String>{};
    var valid = true;
    final seenScan = Set<X>.identity();
    void scan(X x) {
      if (!valid || !seenScan.add(x)) return;
      switch (x) {
        case Ref r:
          scan(r.call ?? r.body);
        case Call c when c.name == 'StateOwner':
          return;
        case Call c when c.name == 'StateToggle':
          final info = _inspectStateToggle(c);
          if (info.isLocal) {
            if (!info.ok || info.atom != toggleAtom || info.altAtom != toggleAltAtom) {
              valid = false;
              return;
            }
            if (info.onChanged case final cb?) {
              if (cb is! Tap || (d.subst.containsKey(cb) && d.subst[cb] is! Param)) {
                valid = false;
                return;
              }
            }
          }
          for (final e in c.named.entries) {
            if (e.key != 'toggle' && e.key != 'onChanged') scan(e.value);
          }
        case Call c when c.name == 'context.state':
          if (c.pos.length != 2 || c.pos[1] is! MapX) {
            valid = false;
            return;
          }
          final map = c.pos[1] as MapX;
          for (final k in map.keys) {
            if (!_isPureLocalKey(k, toggleAtom: toggleAtom, toggleAltAtom: toggleAltAtom)) {
              valid = false;
              return;
            }
            usedAtoms.addAll(_localAtomsOfKey(k));
          }
          if (_effectiveStateTiming(c, ownerMotion, aliasToCode) == null) {
            valid = false;
            return;
          }
          scan(c.pos[0]);
          map.items.forEach(scan);
        case Call c:
          if (forwardedChildren[c.name] case final fwd?) {
            for (final (atom, _) in fwd) {
              if (!_pureLocalAtoms.contains(atom) && atom != toggleAtom && atom != toggleAltAtom) {
                valid = false;
                return;
              }
              usedAtoms.add(atom);
            }
          } else if (defsByName.containsKey(c.name) && readsEnclosing[c.name] == true) {
            valid = false;
            return;
          }
          c.pos.forEach(scan);
          c.named.values.forEach(scan);
        case ListX l:
          l.items.forEach(scan);
        case Named nm:
          scan(nm.inner);
        case Fn f:
          scan(f.body);
        case Then t:
          scan(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            scan(v);
          }
        case Cond c:
          for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
            final k = m[1]!;
            if (!k.startsWith(':') && !k.contains(' :')) continue;
            if (!_isPureLocalKey(k, toggleAtom: toggleAtom, toggleAltAtom: toggleAltAtom)) {
              valid = false;
              return;
            }
            final t = _parseSimpleTiming(ownerMotion[k], aliasToCode);
            if (t == null || !t.isInstant) {
              valid = false;
              return;
            }
            usedAtoms.addAll(_localAtomsOfKey(k));
          }
          scan(c.item);
        case ForX f:
          if (f.data != null) scan(f.data!);
          scan(f.body);
        case RecordX r:
          for (final (_, v) in r.fields) {
            scan(v);
          }
        default:
      }
    }

    scan(rawInner);
    if (!valid || (usedAtoms.isEmpty && toggleAtom == null)) return null;

    final slot = _LocalStateSlot(
      suffix: suffix,
      hover: usedAtoms.contains('hover'),
      press: usedAtoms.contains('active'),
      focus: usedAtoms.contains('focus'),
      focusVisible: usedAtoms.contains('focus-visible'),
      focusWithin: usedAtoms.contains('focus-within'),
      toggleAtom: toggleAtom,
      toggleAltAtom: toggleAltAtom,
    );

    final cursor = so.named['cursor'];
    final hasCursor = cursor != null && !(cursor is Lit && cursor.code == 'MouseCursor.defer');
    final outerHasClickCursor = cursor is Lit && cursor.code == 'SystemMouseCursors.click';
    final rewrittenInner = _rewriteScopeWithCond(
      rawInner,
      d,
      defsByName,
      ownerMotion,
      aliasToCode,
      svgByName,
      (k) => Param(_condStringForKey(k, slot)),
      (k) => _condStringForKey(k, slot),
      fuel,
      forwardedChildren: forwardedChildren,
      slotForForward: slot,
      outerHasClickCursor: outerHasClickCursor,
    );
    if (rewrittenInner == null) return null;
    final loweredCursor = hasCursor
        ? _replaceScopeStates(cursor, d, (k) => Param(_condStringForKey(k, slot)), fuel)
        : null;

    // Trim any local state flags that were present in `rawInner` before
    // simplification/rewriting but are never actually read in `rewrittenInner`
    // or `loweredCursor` (prevents `unused_field` warnings and dead `Focus`/
    // `MouseRegion`/`Listener` wrappers).
    bool readsField(X? root, String fieldName) {
      if (root == null) return false;
      final rx = RegExp('\\b${RegExp.escape(fieldName)}\\b');
      bool walk(X x) => switch (x) {
        Param p => rx.hasMatch(p.name),
        Lit l => rx.hasMatch(l.code),
        Tok t => walk(t.value),
        Ref r => walk(r.call ?? r.body),
        Call c => c.pos.any(walk) || c.named.values.any(walk),
        ListX l => l.items.any(walk),
        Named nm => walk(nm.inner),
        Fn f => walk(f.body),
        Then t => rx.hasMatch(t.suffix) || walk(t.target),
        Pick p => p.runs.any((r) => walk(r.$2)),
        Cond c => rx.hasMatch(c.test) || walk(c.item),
        ForX f => (f.data != null && walk(f.data!)) || walk(f.body),
        RecordX r => r.fields.any((f) => walk(f.$2)),
        _ => false,
      };
      return walk(root);
    }

    final liveHover = slot.hover && (readsField(rewrittenInner, slot.hoverField) || readsField(loweredCursor, slot.hoverField));
    final livePress = slot.press && (readsField(rewrittenInner, slot.pressField) || readsField(loweredCursor, slot.pressField));
    final liveFocus = slot.focus && (readsField(rewrittenInner, slot.focusField) || readsField(loweredCursor, slot.focusField));
    final liveFocusVisible = slot.focusVisible && (readsField(rewrittenInner, slot.focusVisibleField) || readsField(loweredCursor, slot.focusVisibleField));
    final liveFocusWithin = slot.focusWithin && (readsField(rewrittenInner, slot.focusWithinField) || readsField(loweredCursor, slot.focusWithinField));
    final liveSlot = _LocalStateSlot(
      suffix: slot.suffix,
      hover: liveHover,
      press: livePress,
      focus: liveFocus,
      focusVisible: liveFocusVisible,
      focusWithin: liveFocusWithin,
      toggleAtom: slot.toggleAtom,
      toggleAltAtom: slot.toggleAltAtom,
    );

    var out = rewrittenInner;
    if (liveSlot.press) {
      final pf = liveSlot.pressField;
      final pp = liveSlot.pressPointersField;
      out = Call(
        'Listener',
        named: {
          'behavior': const Lit('HitTestBehavior.translucent'),
          'onPointerDown': Lit(
            '(event) { if (mounted && $pp.add(event.pointer) && $pp.length == 1) { setState(() => $pf = true); } }',
            k: false,
          ),
          'onPointerUp': Lit(
            '(event) { if ($pp.remove(event.pointer) && $pp.isEmpty && mounted) { setState(() => $pf = false); } }',
            k: false,
          ),
          'onPointerCancel': Lit(
            '(event) { if ($pp.remove(event.pointer) && $pp.isEmpty && mounted) { setState(() => $pf = false); } }',
            k: false,
          ),
          'child': out,
        },
        ctorConst: false,
      );
    }

    if (liveSlot.hover || loweredCursor != null) {
      final hf = liveSlot.hoverField;
      final hd = liveSlot.hoverDevicesField;
      out = Call(
        'MouseRegion',
        named: {
          if (loweredCursor != null) 'cursor': loweredCursor,
          if (liveSlot.hover)
            'onEnter': Lit(
              '(event) { if (mounted && $hd.add(event.device) && $hd.length == 1) { setState(() => $hf = true); } }',
              k: false,
            ),
          if (liveSlot.hover)
            'onExit': Lit(
              '(event) { if ($hd.remove(event.device) && $hd.isEmpty && mounted) { setState(() => $hf = false); } }',
              k: false,
            ),
          'opaque': const Lit('false'),
          'child': out,
        },
        ctorConst: false,
      );
    }

    if (liveSlot.needsFocusWidget) {
      final updates = <String>[
        if (liveSlot.focus) '${liveSlot.focusField} = ${liveSlot.focusNodeField}.hasPrimaryFocus;',
        if (liveSlot.focusVisible)
          '${liveSlot.focusVisibleField} = ${liveSlot.focusNodeField}.hasPrimaryFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;',
        if (liveSlot.focusWithin) '${liveSlot.focusWithinField} = hasFocus;',
      ];
      final focusCallback = updates.length == 1
          ? Fn(
              liveSlot.focusWithin ? 'hasFocus' : '_',
              Call(
                'setState',
                pos: [Fn('', Lit(updates.single.substring(0, updates.single.length - 1), k: false))],
                ctorConst: false,
              ),
            )
          : Lit(
              '(${liveSlot.focusWithin ? 'hasFocus' : '_'}) => setState(() { ${updates.join(' ')} })',
              k: false,
            );
      out = Call(
        'Focus',
        named: {
          if (liveSlot.needsFocusNode) 'focusNode': Param(liveSlot.focusNodeField),
          if (!liveSlot.needsFocusNode) 'canRequestFocus': const Lit('false'),
          if (!liveSlot.needsFocusNode) 'skipTraversal': const Lit('true'),
          'onFocusChange': focusCallback,
          'child': out,
        },
        ctorConst: false,
      );
    }

    return (widget: out, slot: liveSlot.fieldNames.isEmpty ? null : liveSlot);
  }

  /// Replaces every `context.state` inside a validated argument expression with chained `Sel`s.
  X _replaceScopeStates(X x, _Def d, X Function(String key) condExprForKey, _RewriteFuel fuel) =>
      fuel.step(x, () => _replaceScopeStatesNode(x, d, condExprForKey, fuel));

  X _replaceScopeStatesNode(X x, _Def d, X Function(String key) condExprForKey, _RewriteFuel fuel) {
    if (d.subst.containsKey(x)) return x;
    switch (x) {
      case Ref r:
        if (r.call != null) return r;
        final nb = _replaceScopeStates(r.body, d, condExprForKey, fuel);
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
      case Call c when c.name == 'StateOwner':
        return c;
      case Call c when c.name == 'context.state':
        final map = c.pos[1] as MapX;
        var out = _replaceScopeStates(c.pos[0], d, condExprForKey, fuel);
        for (var i = 0; i < map.keys.length; i++) {
          final cond = condExprForKey(map.keys[i]);
          out = Sel('', cond, _replaceScopeStates(map.items[i], d, condExprForKey, fuel), out);
        }
        return out;
      case Sel s:
        return Sel(
          s.attr,
          _replaceScopeStates(s.flag, d, condExprForKey, fuel),
          _replaceScopeStates(s.on, d, condExprForKey, fuel),
          _replaceScopeStates(s.off, d, condExprForKey, fuel),
          renames: s.renames,
          otherOn: s.otherOn,
        );
      case Call c:
        return c.rebuild(
          pos: [for (final p in c.pos) _replaceScopeStates(p, d, condExprForKey, fuel)],
          named: {for (final e in c.named.entries) e.key: _replaceScopeStates(e.value, d, condExprForKey, fuel)},
        );
      case ListX l:
        return l.rebuild([for (final i in l.items) _replaceScopeStates(i, d, condExprForKey, fuel)]);
      case Named nm:
        return Named(nm.name, _replaceScopeStates(nm.inner, d, condExprForKey, fuel));
      case Fn f:
        return Fn(f.params, _replaceScopeStates(f.body, d, condExprForKey, fuel));
      case Then t:
        return Then(_replaceScopeStates(t.target, d, condExprForKey, fuel), t.suffix);
      case Pick p:
        return Pick([for (final (w, v) in p.runs) (w, _replaceScopeStates(v, d, condExprForKey, fuel))], p.tokens);
      case Cond c:
        return c.withItem(_replaceScopeStates(c.item, d, condExprForKey, fuel));
      case ForX f:
        return f.withParts(
          f.data == null ? null : _replaceScopeStates(f.data!, d, condExprForKey, fuel),
          _replaceScopeStates(f.body, d, condExprForKey, fuel),
        );
      case RecordX r:
        return RecordX([for (final (k, v) in r.fields) (k, _replaceScopeStates(v, d, condExprForKey, fuel))]);
      default:
        return x;
    }
  }

  /// Rewrites a validated owner scope (or child def body) using [condExprForKey]
  /// and [condCodeForKey], returning null atomically if any animated `context.state`
  /// cannot be lowered to a standard Flutter implicitly-animated widget.
  X? _rewriteScopeWithCond(
    X rawInner,
    _Def d,
    Map<String, _Def> defsByName,
    Map<String, X> ownerMotion,
    Map<String, String> aliasToCode,
    Map<String, String> svgByName,
    X Function(String key) condExprForKey,
    String Function(String key) condCodeForKey,
    _RewriteFuel fuel, {
    Map<String, List<(String atom, String paramName)>> forwardedChildren = const {},
    _LocalStateSlot? slotForForward,
    Map<String, X>? forwardExprByAtom,
    bool outerHasClickCursor = false,
  }) {
    ({bool ok, _SimpleTiming? anim, bool hasInstant}) inspectTiming(X expr) {
      var ok = true;
      _SimpleTiming? anim;
      var hasInstant = false;
      final seen = Set<X>.identity();
      void walk(X x) {
        if (!ok || !seen.add(x)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body);
          case Call c when c.name == 'StateOwner':
            return;
          case Call c when c.name == 'context.state':
            final t = _effectiveStateTiming(c, ownerMotion, aliasToCode);
            if (t == null) {
              ok = false;
              return;
            }
            if (t.isInstant) {
              hasInstant = true;
            } else if (anim == null) {
              anim = t;
            } else if (anim != t) {
              ok = false;
              return;
            }
            walk(c.pos[0]);
            if (c.pos[1] is MapX) {
              for (final i in (c.pos[1] as MapX).items) {
                walk(i);
              }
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
            walk(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              walk(v);
            }
          default:
        }
      }

      walk(expr);
      return (ok: ok, anim: anim, hasInstant: hasInstant);
    }

    X replaceStatesWithSel(X x) => _replaceScopeStates(x, d, condExprForKey, fuel);

    var failed = false;
    late final X Function(X x) rewriteBody;
    X rewriteBodyNode(X x) {
      if (failed || d.subst.containsKey(x)) return x;
      switch (x) {
        case Ref r:
          if (r.call != null) {
            final nc = rewriteBody(r.call!);
            return identical(nc, r.call) ? r : nc;
          }
          final nb = rewriteBody(r.body);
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
        case Call c when c.name == 'StateOwner':
          return c;
        case Call c when c.name == 'StateToggle' && slotForForward != null && slotForForward.toggleAtom != null:
          final info = _inspectStateToggle(c);
          if (info.isLocal && info.ok && c.named['child'] != null) {
            final field = slotForForward.toggleField;
            final isNeg = info.atom != null && info.atom!.startsWith('not(:');
            String? cbCall;
            if (info.onChanged case final Tap tap when d.subst[tap] is Param) {
              final pName = (d.subst[tap]! as Param).name;
              cbCall = 'widget.$pName?.call(${isNeg ? '!$field' : field});';
            }
            final onTapCode = cbCall == null
                ? '() { FocusManager.instance.primaryFocus?.unfocus(); setState(() => $field = !$field); }'
                : '() { FocusManager.instance.primaryFocus?.unfocus(); setState(() => $field = !$field); $cbCall }';
            X w = Call(
              'GestureDetector',
              named: {
                'behavior': const Lit('HitTestBehavior.opaque'),
                'onTap': Lit(onTapCode, k: false),
                'child': rewriteBody(c.named['child']!),
              },
              ctorConst: false,
            );
            if (!outerHasClickCursor) {
              w = Call(
                'MouseRegion',
                named: {
                  'cursor': const Lit('SystemMouseCursors.click'),
                  'opaque': const Lit('false'),
                  'child': w,
                },
                ctorConst: false,
              );
            }
            return w;
          }
          return c.rebuild(
            pos: [for (final p in c.pos) rewriteBody(p)],
            named: {for (final e in c.named.entries) e.key: rewriteBody(e.value)},
          );
        case Call c when c.name == 'context.state':
          final t = _effectiveStateTiming(c, ownerMotion, aliasToCode);
          if (t == null) {
            failed = true;
            return c;
          }
          final isWidget = _isDiscreteWidgetArm(c, defsByName);
          if (!t.isInstant && !isWidget && !_isDiscreteNonLerpableArm(c)) {
            failed = true;
            return c;
          }
          if (isWidget) {
            final map = c.pos[1] as MapX;
            var out = rewriteBody(c.pos[0]);
            for (var i = 0; i < map.keys.length; i++) {
              out = Sel('', condExprForKey(map.keys[i]), rewriteBody(map.items[i]), out);
            }
            return out;
          }
          return replaceStatesWithSel(c);
        case Sel s:
          return Sel(
            s.attr,
            rewriteBody(s.flag),
            rewriteBody(s.on),
            rewriteBody(s.off),
            renames: s.renames,
            otherOn: s.otherOn,
          );
        case Call c:
          final animated = _tryLowerAnimatedWidget(c, inspectTiming, replaceStatesWithSel, rewriteBody, svgByName);
          if (animated != null) return animated;
          final named = <String, X>{for (final e in c.named.entries) e.key: rewriteBody(e.value)};
          if (forwardedChildren[c.name] case final fwd?) {
            for (final (atom, paramName) in fwd) {
              if (slotForForward != null) {
                final field = slotForForward.matchesToggleAtom(atom)
                    ? slotForForward.toggleField
                    : switch (atom) {
                        'hover' => slotForForward.hoverField,
                        'active' => slotForForward.pressField,
                        'focus' => slotForForward.focusField,
                        'focus-visible' => slotForForward.focusVisibleField,
                        'focus-within' => slotForForward.focusWithinField,
                        _ => '',
                      };
                named[paramName] = Param(field);
              } else if (forwardExprByAtom?[atom] case final expr?) {
                named[paramName] = expr;
              }
            }
          }
          return c.rebuild(
            pos: [for (final p in c.pos) rewriteBody(p)],
            named: named,
          );
        case ListX l:
          return l.rebuild([for (final i in l.items) rewriteBody(i)]);
        case Named nm:
          return Named(nm.name, rewriteBody(nm.inner));
        case Fn f:
          return Fn(f.params, rewriteBody(f.body));
        case Then t:
          return Then(rewriteBody(t.target), t.suffix);
        case Pick p:
          return Pick([for (final (w, v) in p.runs) (w, rewriteBody(v))], p.tokens);
        case Cond c:
          final test = c.test.replaceAllMapped(
            RegExp(r"context\.isOn\('([^']*)'\)"),
            (m) {
              final k = m[1]!;
              return (k.startsWith(':') || k.contains(' :')) ? condCodeForKey(k) : m[0]!;
            },
          );
          return c.withParts(test, rewriteBody(c.item), disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
        case ForX f:
          return f.withParts(f.data == null ? null : rewriteBody(f.data!), rewriteBody(f.body));
        case RecordX r:
          return RecordX([for (final (k, v) in r.fields) (k, rewriteBody(v))]);
        default:
          return x;
      }
    }

    rewriteBody = (x) => fuel.step(x, () => rewriteBodyNode(x));

    final out = rewriteBody(rawInner);
    return failed || fuel.spent ? null : out;
  }

  /// Whether [x] evaluates exclusively to decorations with smooth
  /// `Decoration.lerp` support (`BoxDecoration`, `OuterShadow`, `InnerShadow`).
  static bool _allAnimatedDecorations(X x) => switch (x) {
    Call c when c.name == 'BoxDecoration' || c.name == 'OuterShadow' || c.name == 'InnerShadow' => true,
    Call c when c.name == darkScheme => c.pos.every(_allAnimatedDecorations),
    Call c when c.name == 'context.state' || c.name == 'context.stateOf' =>
      c.pos.length >= 2 && _allAnimatedDecorations(c.pos[c.pos.length - 2]) && _allAnimatedDecorations(c.pos.last),
    Call c when c.name == 'context.keyframes' =>
      c.pos.length >= 4 && _allAnimatedDecorations(c.pos[1]) && _allAnimatedDecorations(c.pos[3]),
    MapX m => m.items.every(_allAnimatedDecorations),
    ListX l => l.items.every(_allAnimatedDecorations),
    Pick p => p.runs.every((r) => _allAnimatedDecorations(r.$2)),
    Sel s => _allAnimatedDecorations(s.on) && _allAnimatedDecorations(s.off),
    Tok t => _allAnimatedDecorations(t.value),
    _ => false,
  };

  /// Upgrades `_animatedDecoratedBox`'s `TweenAnimationBuilder<Decoration>`
  /// fallback into compact `AnimatedDecoratedBox` from `package:css_box/runtime.dart`
  /// when [Options.useCssBoxRuntime] is enabled, while preserving stock
  /// `AnimatedContainer` whenever border-free/border-subtracted.
  Call? _animatedDecoratedBoxForRuntime(
    Call box, {
    required X decoration,
    required X? child,
    required X duration,
    required X curve,
  }) {
    final lowered = _animatedDecoratedBox(
      box,
      decoration: decoration,
      child: child,
      duration: duration,
      curve: curve,
    );
    if (lowered == null || !options.useCssBoxRuntime || lowered.name != 'TweenAnimationBuilder<Decoration>') {
      return lowered;
    }
    final key = box.named['key'];
    return Call(
      'AnimatedDecoratedBox',
      named: {
        if (key != null) 'key': key,
        'decoration': decoration,
        'duration': duration,
        'curve': curve,
        if (child != null) 'child': child,
      },
      ctorConst: false,
    );
  }

  /// Lowers a Flutter widget [c] whose own non-child properties contain animated
  /// `context.state(...)` reads into a standard Flutter implicitly-animated
  /// widget (`AnimatedContainer`, `AnimatedPadding`, `AnimatedOpacity`,
  /// `AnimatedScale`, `AnimatedDefaultTextStyle`, or `TweenAnimationBuilder`).
  X? _tryLowerAnimatedWidget(
    Call c,
    ({bool ok, _SimpleTiming? anim, bool hasInstant}) Function(X) inspectTiming,
    X Function(X) replaceStatesWithSel,
    X Function(X) rewriteBody,
    Map<String, String> svgByName,
  ) {
    switch (c.name) {
      case 'Container':
        _SimpleTiming? unified;
        var hasInstant = false;
        for (final e in c.named.entries) {
          if (e.key == 'child') continue;
          final info = inspectTiming(e.value);
          if (!info.ok) return null;
          if (info.hasInstant) hasInstant = true;
          if (info.anim != null) {
            if (!_animatedContainerArgs.contains(e.key)) return null;
            if ((e.key == 'decoration' || e.key == 'foregroundDecoration') && !_allAnimatedDecorations(e.value)) {
              return null;
            }
            if (unified == null) {
              unified = info.anim;
            } else if (unified != info.anim) {
              return null;
            }
          }
        }
        if (unified == null || hasInstant) return null;
        return Call(
          'AnimatedContainer',
          named: {
            'duration': unified.durationExpr(),
            'curve': unified.curveExpr(),
            for (final e in c.named.entries)
              e.key: e.key == 'child' ? rewriteBody(e.value) : replaceStatesWithSel(e.value),
          },
          ctorConst: false,
        );

      case 'DecoratedBox':
        final deco = c.named['decoration'];
        final child = c.named['child'];
        if (deco == null || child == null) return null;
        final info = inspectTiming(deco);
        if (!info.ok || info.anim == null || info.hasInstant || !_allAnimatedDecorations(deco)) return null;
        return _animatedDecoratedBoxForRuntime(
          c,
          decoration: replaceStatesWithSel(deco),
          child: rewriteBody(child),
          duration: info.anim!.durationExpr(),
          curve: info.anim!.curveExpr(),
        );

      case 'ColoredBox':
        final color = c.named['color'];
        final child = c.named['child'];
        if (color == null || child == null) return null;
        final info = inspectTiming(color);
        if (!info.ok || info.anim == null || info.hasInstant) return null;
        return Call(
          'AnimatedContainer',
          named: {
            'duration': info.anim!.durationExpr(),
            'curve': info.anim!.curveExpr(),
            'color': replaceStatesWithSel(color),
            'child': rewriteBody(child),
          },
          ctorConst: false,
        );

      case 'Padding':
        final pad = c.named['padding'];
        final child = c.named['child'];
        if (pad == null || child == null) return null;
        final info = inspectTiming(pad);
        if (!info.ok || info.anim == null || info.hasInstant) return null;
        return Call(
          'AnimatedPadding',
          named: {
            'duration': info.anim!.durationExpr(),
            'curve': info.anim!.curveExpr(),
            'padding': replaceStatesWithSel(pad),
            'child': rewriteBody(child),
          },
          ctorConst: false,
        );

      case 'Opacity':
        final op = c.named['opacity'];
        if (op == null) return null;
        final info = inspectTiming(op);
        if (!info.ok || info.anim == null || info.hasInstant) return null;
        return Call(
          'AnimatedOpacity',
          named: {
            'duration': info.anim!.durationExpr(),
            'curve': info.anim!.curveExpr(),
            'opacity': replaceStatesWithSel(op),
            for (final e in c.named.entries)
              if (e.key != 'opacity') e.key: rewriteBody(e.value),
          },
          ctorConst: false,
        );

      case 'Transform.scale':
        if (c.named['scale'] case final sc?) {
          if (c.named.containsKey('scaleX') ||
              c.named.containsKey('scaleY') ||
              c.named.containsKey('origin') ||
              (c.named['transformHitTests'] as Lit?)?.code == 'false') {
            return null;
          }
          final info = inspectTiming(sc);
          if (!info.ok || info.anim == null || info.hasInstant) return null;
          for (final e in c.named.entries) {
            if (e.key == 'scale' || e.key == 'child') continue;
            if (inspectTiming(e.value).anim != null) return null;
          }
          return Call(
            'AnimatedScale',
            named: {
              'duration': info.anim!.durationExpr(),
              'curve': info.anim!.curveExpr(),
              'scale': replaceStatesWithSel(sc),
              for (final e in c.named.entries)
                if (e.key != 'scale' && e.key != 'transformHitTests') e.key: rewriteBody(e.value),
            },
            ctorConst: false,
          );
        }
        final child = c.named['child'];
        if (child == null) return null;
        String? animAxis;
        _SimpleTiming? axisTiming;
        for (final key in const ['scaleX', 'scaleY']) {
          final v = c.named[key];
          if (v == null) continue;
          final info = inspectTiming(v);
          if (!info.ok || info.hasInstant) return null;
          if (info.anim != null) {
            if (animAxis != null) return null; // Two differently animated axes -> keep StateOwner.
            animAxis = key;
            axisTiming = info.anim;
          }
        }
        if (animAxis == null || axisTiming == null) return null;
        for (final e in c.named.entries) {
          if (e.key == animAxis || e.key == 'child') continue;
          if (inspectTiming(e.value).anim != null) return null;
        }
        return Call(
          'TweenAnimationBuilder<double>',
          named: {
            'tween': Call('Tween', named: {'end': replaceStatesWithSel(c.named[animAxis]!)}, ctorConst: false),
            'duration': axisTiming.durationExpr(),
            'curve': axisTiming.curveExpr(),
            'builder': Fn(
              '_, value, child',
              Call(
                'Transform.scale',
                named: {
                  for (final e in c.named.entries)
                    e.key: e.key == animAxis
                        ? const Param('value')
                        : (e.key == 'child' ? const Param('child') : rewriteBody(e.value)),
                },
              ),
            ),
            'child': rewriteBody(child),
          },
          ctorConst: false,
        );

      case 'Transform.translate':
        final offset = c.named['offset'];
        final child = c.named['child'];
        if (offset == null || child == null || _StyleSheet._containsNull(offset)) return null;
        final info = inspectTiming(offset);
        if (!info.ok || info.anim == null || info.hasInstant) return null;
        for (final e in c.named.entries) {
          if (e.key == 'offset' || e.key == 'child') continue;
          if (inspectTiming(e.value).anim != null) return null;
        }
        if (options.useCssBoxRuntime) {
          return Call(
            'AnimatedTranslate',
            named: {
              'duration': info.anim!.durationExpr(),
              'curve': info.anim!.curveExpr(),
              'offset': replaceStatesWithSel(offset),
              for (final e in c.named.entries)
                if (e.key != 'offset' && e.key != 'child') e.key: rewriteBody(e.value),
              'child': rewriteBody(child),
            },
            ctorConst: false,
          );
        }
        return Call(
          'TweenAnimationBuilder<Offset>',
          named: {
            'tween': Call('Tween', named: {'end': replaceStatesWithSel(offset)}, ctorConst: false),
            'duration': info.anim!.durationExpr(),
            'curve': info.anim!.curveExpr(),
            'builder': Fn(
              '_, offset, child',
              Call(
                'Transform.translate',
                named: {
                  for (final e in c.named.entries)
                    e.key: e.key == 'offset'
                        ? const Param('offset')
                        : (e.key == 'child' ? const Param('child') : rewriteBody(e.value)),
                },
              ),
            ),
            'child': rewriteBody(child),
          },
          ctorConst: false,
        );

      case 'Transform.rotate':
        final angle = c.named['angle'];
        final child = c.named['child'];
        if (angle == null || child == null) return null;
        final info = inspectTiming(angle);
        if (!info.ok || info.anim == null || info.hasInstant) return null;
        for (final e in c.named.entries) {
          if (e.key == 'angle' || e.key == 'child') continue;
          if (inspectTiming(e.value).anim != null) return null;
        }
        if (options.useCssBoxRuntime) {
          return Call(
            'AnimatedRotate',
            named: {
              'duration': info.anim!.durationExpr(),
              'curve': info.anim!.curveExpr(),
              'angle': replaceStatesWithSel(angle),
              for (final e in c.named.entries)
                if (e.key != 'angle' && e.key != 'child') e.key: rewriteBody(e.value),
              'child': rewriteBody(child),
            },
            ctorConst: false,
          );
        }
        return Call(
          'TweenAnimationBuilder<double>',
          named: {
            'tween': Call('Tween', named: {'end': replaceStatesWithSel(angle)}, ctorConst: false),
            'duration': info.anim!.durationExpr(),
            'curve': info.anim!.curveExpr(),
            'builder': Fn(
              '_, angle, child',
              Call(
                'Transform.rotate',
                named: {
                  for (final e in c.named.entries)
                    e.key: e.key == 'angle'
                        ? const Param('angle')
                        : (e.key == 'child' ? const Param('child') : rewriteBody(e.value)),
                },
              ),
            ),
            'child': rewriteBody(child),
          },
          ctorConst: false,
        );

      case 'FractionalTranslation':
        final tr = c.named['translation'];
        final child = c.named['child'];
        if (tr == null || child == null || _StyleSheet._containsNull(tr)) return null;
        final info = inspectTiming(tr);
        if (!info.ok || info.anim == null || info.hasInstant) return null;
        for (final e in c.named.entries) {
          if (e.key == 'translation' || e.key == 'child') continue;
          if (inspectTiming(e.value).anim != null) return null;
        }
        return Call(
          'TweenAnimationBuilder<Offset>',
          named: {
            'tween': Call('Tween', named: {'end': replaceStatesWithSel(tr)}, ctorConst: false),
            'duration': info.anim!.durationExpr(),
            'curve': info.anim!.curveExpr(),
            'builder': Fn(
              '_, offset, child',
              Call(
                'FractionalTranslation',
                named: {
                  for (final e in c.named.entries)
                    e.key: e.key == 'translation'
                        ? const Param('offset')
                        : (e.key == 'child' ? const Param('child') : rewriteBody(e.value)),
                },
              ),
            ),
            'child': rewriteBody(child),
          },
          ctorConst: false,
        );

      case 'Text' || 'Text.rich':
        final style = c.named['style'];
        final discretePos0 =
            c.name == 'Text' &&
            c.pos.isNotEmpty &&
            inspectTiming(c.pos[0]).anim != null &&
            _isDiscreteStringState(c.pos[0], svgByName);
        if (style != null && !_hasInheritFalse(style)) {
          final info = inspectTiming(style);
          if (info.ok && info.anim != null && !info.hasInstant) {
            var otherAnim = false;
            for (var i = 0; i < c.pos.length; i++) {
              if (i == 0 && discretePos0) continue;
              if (inspectTiming(c.pos[i]).anim != null) {
                otherAnim = true;
                break;
              }
            }
            for (final e in c.named.entries) {
              if (e.key == 'style') continue;
              if (inspectTiming(e.value).anim != null) {
                otherAnim = true;
                break;
              }
            }
            if (!otherAnim) {
              final innerText = Call(
                c.name,
                pos: [
                  for (var i = 0; i < c.pos.length; i++)
                    i == 0 && discretePos0 ? replaceStatesWithSel(c.pos[i]) : rewriteBody(c.pos[i]),
                ],
                named: {
                  for (final e in c.named.entries)
                    if (e.key != 'style') e.key: rewriteBody(e.value),
                },
                ctorConst: c.ctorConst,
              );
              return Call(
                'AnimatedDefaultTextStyle',
                named: {
                  'duration': info.anim!.durationExpr(),
                  'curve': info.anim!.curveExpr(),
                  'style': Call(
                    'DefaultTextStyle.of(context).style.merge',
                    pos: [replaceStatesWithSel(style)],
                    ctorConst: false,
                  ),
                  'child': innerText,
                },
                ctorConst: false,
              );
            }
          }
        }
        if (discretePos0) {
          for (var i = 1; i < c.pos.length; i++) {
            if (inspectTiming(c.pos[i]).anim != null) return null;
          }
          for (final e in c.named.entries) {
            if (inspectTiming(e.value).anim != null) return null;
          }
          return Call(
            'Text',
            pos: [replaceStatesWithSel(c.pos[0]), for (var i = 1; i < c.pos.length; i++) rewriteBody(c.pos[i])],
            named: {for (final e in c.named.entries) e.key: rewriteBody(e.value)},
            ctorConst: c.ctorConst,
          );
        }
        return null;

      case 'SvgPicture.string':
        final discretePos0 =
            c.pos.isNotEmpty &&
            inspectTiming(c.pos[0]).anim != null &&
            _isDiscreteStringState(c.pos[0], svgByName);
        final theme = c.named['theme'];
        if (theme is Call && theme.name == 'SvgTheme') {
          final color = theme.named['currentColor'];
          if (color != null && !_StyleSheet._containsNull(color)) {
            final info = inspectTiming(color);
            if (info.ok && info.anim != null && !info.hasInstant) {
              var otherAnim = false;
              for (var i = 0; i < c.pos.length; i++) {
                if (i == 0 && discretePos0) continue;
                if (inspectTiming(c.pos[i]).anim != null) {
                  otherAnim = true;
                  break;
                }
              }
              for (final e in c.named.entries) {
                if (e.key == 'theme') continue;
                if (inspectTiming(e.value).anim != null) {
                  otherAnim = true;
                  break;
                }
              }
              for (final te in theme.named.entries) {
                if (te.key == 'currentColor') continue;
                if (inspectTiming(te.value).anim != null) {
                  otherAnim = true;
                  break;
                }
              }
              if (!otherAnim) {
                return Call(
                  'TweenAnimationBuilder<Color?>',
                  named: {
                    'tween': Call('ColorTween', named: {'end': replaceStatesWithSel(color)}, ctorConst: false),
                    'duration': info.anim!.durationExpr(),
                    'curve': info.anim!.curveExpr(),
                    'builder': Fn(
                      '_, color, _',
                      Call(
                        'SvgPicture.string',
                        pos: [
                          for (var i = 0; i < c.pos.length; i++)
                            i == 0 && discretePos0 ? replaceStatesWithSel(c.pos[i]) : rewriteBody(c.pos[i]),
                        ],
                        named: {
                          for (final e in c.named.entries)
                            e.key: e.key == 'theme'
                                ? Call(
                                    'SvgTheme',
                                    named: {
                                      for (final te in theme.named.entries)
                                        te.key: te.key == 'currentColor' ? const Param('color!') : rewriteBody(te.value),
                                    },
                                    ctorConst: false,
                                  )
                                : rewriteBody(e.value),
                        },
                      ),
                    ),
                  },
                  ctorConst: false,
                );
              }
            }
          }
        }
        if (discretePos0) {
          for (var i = 1; i < c.pos.length; i++) {
            if (inspectTiming(c.pos[i]).anim != null) return null;
          }
          for (final e in c.named.entries) {
            if (inspectTiming(e.value).anim != null) return null;
          }
          return Call(
            'SvgPicture.string',
            pos: [replaceStatesWithSel(c.pos[0]), for (var i = 1; i < c.pos.length; i++) rewriteBody(c.pos[i])],
            named: {for (final e in c.named.entries) e.key: rewriteBody(e.value)},
            ctorConst: c.ctorConst,
          );
        }
        return null;

      case 'ColorFiltered':
        final filter = c.named['colorFilter'];
        final child = c.named['child'];
        if (child == null || filter is! Call || filter.name != 'ColorFilter.mode' || filter.pos.length != 2) {
          return null;
        }
        final color = filter.pos[0];
        if (_StyleSheet._containsNull(color) || inspectTiming(filter.pos[1]).anim != null) return null;
        final info = inspectTiming(color);
        if (!info.ok || info.anim == null || info.hasInstant) return null;
        return Call(
          'TweenAnimationBuilder<Color?>',
          named: {
            'tween': Call('ColorTween', named: {'end': replaceStatesWithSel(color)}, ctorConst: false),
            'duration': info.anim!.durationExpr(),
            'curve': info.anim!.curveExpr(),
            'builder': Fn(
              '_, color, child',
              Call(
                'ColorFiltered',
                named: {
                  'colorFilter': Call('ColorFilter.mode', pos: [const Param('color!'), rewriteBody(filter.pos[1])], ctorConst: false),
                  'child': const Param('child'),
                },
                ctorConst: false,
              ),
            ),
            'child': rewriteBody(child),
          },
          ctorConst: false,
        );

      case 'InlineFlow':
        final style = c.named['style'];
        if (style == null || _hasInheritFalse(style) || _StyleSheet._containsNull(style)) return null;
        final info = inspectTiming(style);
        if (!info.ok || info.anim == null || info.hasInstant) return null;
        for (final p in c.pos) {
          if (inspectTiming(p).anim != null) return null;
        }
        for (final e in c.named.entries) {
          if (e.key == 'style') continue;
          if (inspectTiming(e.value).anim != null) return null;
        }
        return Call(
          'TweenAnimationBuilder<TextStyle>',
          named: {
            'tween': Call(
              'TextStyleTween',
              named: {
                'end': Call(
                  'DefaultTextStyle.of(context).style.merge',
                  pos: [replaceStatesWithSel(style)],
                  ctorConst: false,
                ),
              },
              ctorConst: false,
            ),
            'duration': info.anim!.durationExpr(),
            'curve': info.anim!.curveExpr(),
            'builder': Fn(
              '_, style, _',
              Call(
                'InlineFlow',
                pos: [for (final p in c.pos) rewriteBody(p)],
                named: {
                  for (final e in c.named.entries)
                    e.key: e.key == 'style' ? const Param('style') : rewriteBody(e.value),
                },
                ctorConst: false,
              ),
            ),
          },
          ctorConst: false,
        );

      case 'MouseRegion':
        final cursor = c.named['cursor'];
        if (cursor == null) return null;
        final info = inspectTiming(cursor);
        if (!info.ok || info.anim == null) return null;
        return Call(
          'MouseRegion',
          named: {
            for (final e in c.named.entries)
              e.key: e.key == 'cursor' ? replaceStatesWithSel(e.value) : rewriteBody(e.value),
          },
          ctorConst: false,
        );

      default:
        return null;
    }
  }

  /// Lowers self-contained `<details>`/`<summary>` local disclosures (both
  /// single disclosures in a `_Def` or root `Ref`, and folded parameterized
  /// disclosures with helper child `_Def`s and optional scoped `<summary>`
  /// `StateOwner`s) into pure Flutter `StatefulWidget`s (`var _open = ...;` /
  /// `late var _open = widget.open;`), pruning dead `*Id` parameters and
  /// repeat-data record fields.
  bool _lowerLocalDisclosures(
    Map<String, _Def> defsByName,
    Map<String, String> aliasToCode,
    Map<String, String> svgByName,
  ) {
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

    // Collect owners that have their own StateOwner(id: ...) or imperative CssStates calls.
    final stateOwnerIds = <String>{};
    final imperativeIds = <String>{};
    void scanBlocked(X root) {
      final seen = Set<X>.identity();
      void walk(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body);
          case Call c when c.name == 'StateOwner':
            if (c.named['id'] case final Lit l when l.code.length >= 2 && l.code.startsWith("'")) {
              stateOwnerIds.add(l.code.substring(1, l.code.length - 1));
            }
            for (final v in c.named.values) {
              walk(v);
            }
          case Call c when (c.name == 'CssStates.activate' || c.name == 'CssStates.setOwnerState') &&
              c.pos.length >= 2 &&
              c.pos[1] is Lit:
            final code = (c.pos[1] as Lit).code;
            if (code.length >= 2 && code.startsWith("'")) {
              final body = code.substring(1, code.length - 1);
              imperativeIds.add(body);
              blockKey(body);
            }
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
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
          default:
        }
      }

      walk(root);
    }

    if (_tree != null) scanBlocked(_tree!);
    for (final d in _defs) {
      scanBlocked(d.body);
    }

    final dataByName = {for (final dd in _dataDecls) dd.name: dd};

    // Build motion lookup by named element & named key.
    final motionByEl = <String, Map<String, X>>{};
    for (final e in _motion.entries) {
      final elName = _so(e.key);
      final map = motionByEl[elName] = {};
      for (final me in e.value.entries) {
        final sk = _sk(me.key);
        final lit = Lit(_bandTiming(me.value));
        map[sk] = lit;
        final short = Emitter._motionKey(elName, sk);
        if (short != sk) map[short] = lit;
      }
    }

    Map<String, String> pushRenames(Map<String, String> ren, Sel s, bool onSide) {
      if (s.renames.isEmpty || (onSide != s.otherOn)) return ren;
      return {
        ...ren,
        for (final e in s.renames.entries) e.key: ren[e.value] ?? e.value,
      };
    }

    String? unquote(X x) {
      if (x is! Lit) return null;
      final c = x.code;
      if (c.length < 2 || !c.startsWith("'") || !c.endsWith("'")) return null;
      final body = c.substring(1, c.length - 1);
      return body.contains("'") ? null : body;
    }

    bool keyHitsSet(String key, Set<String> targets) {
      if (targets.contains(key)) return true;
      for (final part in key.split(' ')) {
        if (ownerOf(part) case (final n, _) when targets.contains(n)) return true;
      }
      return false;
    }

    // Parse a disclosure toggle literal `owner:open` or `owner:not(:open)`.
    ({String owner, bool isNeg})? parseToggleLit(X x, Map<String, String> ren) {
      final raw = unquote(x);
      if (raw == null || raw.contains(' ')) return null;
      if (ownerOf(raw) case (final name, final at) when at == 0 && name != 'scheme') {
        final atom = raw.substring(name.length + 1);
        if (atom == 'open') return (owner: ren[name] ?? name, isNeg: false);
        if (atom == 'not(:open)') return (owner: ren[name] ?? name, isNeg: true);
      }
      return null;
    }

    // Build direct call graph (`caller -> callees`, `callee -> callers`, `null` = `_tree`).
    final calleesOf = <String, Set<String>>{for (final d in _defs) d.name: {}};
    final callersOf = <String, Set<String?>>{for (final d in _defs) d.name: {}};
    final callSites = <String, List<({String? caller, Call call, ForX? loop})>>{for (final d in _defs) d.name: []};
    final dataUsers = <String, int>{};

    void indexCalls(X root, String? caller) {
      final seen = Set<X>.identity();
      void walk(X x, ForX? curLoop) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body, curLoop);
          case ForX f:
            if (f.data case final Lit dl) {
              dataUsers[dl.code] = (dataUsers[dl.code] ?? 0) + 1;
            }
            if (f.data != null) walk(f.data!, curLoop);
            walk(f.body, curLoop ?? f);
          case Call c:
            if (defsByName.containsKey(c.name)) {
              if (caller != null) calleesOf[caller]!.add(c.name);
              callersOf[c.name]!.add(caller);
              callSites[c.name]!.add((caller: caller, call: c, loop: curLoop));
            }
            for (final p in c.pos) {
              walk(p, curLoop);
            }
            for (final v in c.named.values) {
              walk(v, curLoop);
            }
          case MapX m:
            for (final i in m.items) {
              walk(i, curLoop);
            }
          case ListX l:
            for (final i in l.items) {
              walk(i, curLoop);
            }
          case Named nm:
            walk(nm.inner, curLoop);
          case Fn f:
            walk(f.body, curLoop);
          case Then t:
            walk(t.target, curLoop);
          case Pick p:
            for (final (_, v) in p.runs) {
              walk(v, curLoop);
            }
          case Cond c:
            walk(c.item, curLoop);
          case RecordX r:
            for (final (_, v) in r.fields) {
              walk(v, curLoop);
            }
          default:
        }
      }

      walk(root, null);
    }

    if (_tree != null) indexCalls(_tree!, null);
    for (final d in _defs) {
      indexCalls(d.body, d.name);
    }

    // Compute exclusive callee subgraph rooted at `rootDef`: includes every
    // transitively-called `_Def` whose ONLY callers lie within the subgraph.
    Set<String> exclusiveSubgraph(String rootName) {
      final sub = <String>{rootName};
      // Each round adds a def or is the last: at most one a def.
      var growing = true;
      for (var round = 0; growing && round <= _defs.length; round++) {
        growing = false;
        for (final name in sub.toList()) {
          for (final callee in calleesOf[name] ?? const <String>{}) {
            if (sub.contains(callee)) continue;
            final callers = callersOf[callee] ?? const <String?>{};
            if (callers.isNotEmpty && callers.every((c) => c != null && sub.contains(c))) {
              sub.add(callee);
              growing = true;
            }
          }
        }
      }
      return sub;
    }

    String? binderField(X arg, String binder) {
      final prefix = '$binder.';
      if (arg is Param && arg.name.startsWith(prefix)) return arg.name.substring(prefix.length);
      if (arg is Lit && arg.code.startsWith(prefix)) return arg.code.substring(prefix.length);
      return null;
    }

    // Collect concrete instance tables for `parentDef` across all its call sites.
    // Returns `(ownerInst, boolInst)` lists of equal length `N >= 1`, or null if unresolvable.
    ({List<Map<String, String>> owners, List<Map<String, bool>> bools})? resolveParentInstances(_Def parentDef) {
      final sites = callSites[parentDef.name] ?? const [];
      if (sites.isEmpty) return null;
      final ownerParamNames = parentDef.owners.values.toSet();
      final boolParamNames = {for (final p in parentDef.params) if (p.$2 == 'bool') p.$1};
      final ownerRows = <Map<String, String>>[];
      final boolRows = <Map<String, bool>>[];

      for (final site in sites) {
        final c = site.call;
        final loop = site.loop;
        if (loop == null) {
          final oRow = <String, String>{};
          final bRow = <String, bool>{};
          for (final pn in ownerParamNames) {
            final v = c.named[pn];
            final s = v == null ? null : unquote(v);
            if (s == null) return null;
            oRow[pn] = s;
          }
          for (final pn in boolParamNames) {
            final v = c.named[pn];
            if (v is Lit && (v.code == 'true' || v.code == 'false')) {
              bRow[pn] = v.code == 'true';
            }
          }
          ownerRows.add(oRow);
          boolRows.add(bRow);
        } else {
          if (loop.binder.isEmpty) return null;
          final List<X>? items = switch (loop.data) {
            Lit dl => dataByName[dl.code]?.items,
            TypedListX tl => tl.items,
            _ => null,
          };
          if (items == null || items.isEmpty) return null;
          for (final item in items) {
            if (item is! RecordX) return null;
            final rec = {for (final (k, v) in item.fields) k: v};
            final oRow = <String, String>{};
            final bRow = <String, bool>{};
            for (final pn in ownerParamNames) {
              final arg = c.named[pn];
              if (arg == null) return null;
              String? resolved = unquote(arg);
              if (resolved == null) {
                final fld = binderField(arg, loop.binder);
                if (fld != null && rec[fld] != null) resolved = unquote(rec[fld]!);
              }
              if (resolved == null) return null;
              oRow[pn] = resolved;
            }
            for (final pn in boolParamNames) {
              final arg = c.named[pn];
              if (arg == null) continue;
              if (arg is Lit && (arg.code == 'true' || arg.code == 'false')) {
                bRow[pn] = arg.code == 'true';
              } else if (binderField(arg, loop.binder) case final fld?) {
                final fieldVal = rec[fld];
                if (fieldVal is Lit && (fieldVal.code == 'true' || fieldVal.code == 'false')) {
                  bRow[pn] = fieldVal.code == 'true';
                }
              }
            }
            ownerRows.add(oRow);
            boolRows.add(bRow);
          }
        }
      }
      return ownerRows.isEmpty ? null : (owners: ownerRows, bools: boolRows);
    }

    // Check if any string in `targets` appears in `root` outside `ignoreCall`/`ignoreParams`.
    bool referencesAny(
      X root,
      Set<String> targets, {
      String? skipDefCall,
      Set<String> skipCallParams = const {},
      Call? skipSubtree,
    }) {
      bool hitsKey(String key) {
        if (targets.contains(key)) return true;
        for (final part in key.split(' ')) {
          if (ownerOf(part) case (final name, _) when targets.contains(name)) return true;
        }
        return false;
      }

      bool hitsCode(String code) {
        if (!code.contains("'")) return false;
        for (final m in RegExp(r"'([^'\\$]*)'").allMatches(code)) {
          if (hitsKey(m[1]!)) return true;
        }
        return false;
      }

      var found = false;
      final seen = Set<X>.identity();
      void walk(X x) {
        if (found || !seen.add(x)) return;
        if (skipSubtree != null && identical(x, skipSubtree)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body);
          case Lit l:
            if (hitsCode(l.code)) found = true;
          case MapX m:
            if (m.keys.any(hitsKey)) {
              found = true;
              return;
            }
            m.items.forEach(walk);
          case Call c:
            c.pos.forEach(walk);
            for (final e in c.named.entries) {
              if (skipDefCall != null && c.name == skipDefCall && skipCallParams.contains(e.key)) continue;
              walk(e.value);
            }
          case ListX l:
            l.items.forEach(walk);
          case Named nm:
            walk(nm.inner);
          case Fn f:
            walk(f.body);
          case Then t:
            if (hitsCode(t.suffix)) found = true;
            walk(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              walk(v);
            }
          case Cond c:
            if (hitsCode(c.test)) found = true;
            walk(c.item);
          case ForX f:
            if (f.data != null) {
              if (skipDefCall != null &&
                  skipCallParams.isNotEmpty &&
                  f.data is TypedListX &&
                  (f.data! as TypedListX).items.every((it) => it is RecordX)) {
                final skipFields = <String>{};
                void findSkip(X bx) {
                  switch (bx) {
                    case Ref r:
                      findSkip(r.call ?? r.body);
                    case Call c when c.name == skipDefCall:
                      for (final e in c.named.entries) {
                        if (skipCallParams.contains(e.key)) {
                          if (binderField(e.value, f.binder) case final fld?) skipFields.add(fld);
                        }
                      }
                    case Call c:
                      c.pos.forEach(findSkip);
                      c.named.values.forEach(findSkip);
                    case ListX l:
                      l.items.forEach(findSkip);
                    case Named nm:
                      findSkip(nm.inner);
                    case Pick p:
                      for (final (_, v) in p.runs) {
                        findSkip(v);
                      }
                    case Cond c:
                      findSkip(c.item);
                    case ForX f:
                      if (f.data != null) findSkip(f.data!);
                      findSkip(f.body);
                    default:
                  }
                }

                findSkip(f.body);
                for (final item in (f.data! as TypedListX).items) {
                  for (final (k, v) in (item as RecordX).fields) {
                    if (!skipFields.contains(k)) walk(v);
                  }
                }
              } else {
                walk(f.data!);
              }
            }
            walk(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              walk(v);
            }
          default:
        }
      }

      walk(root);
      return found;
    }

    // Attempt to lower a single disclosure candidate `(parentDef, subNames, templateOwner, ...)`
    // Returns true if lowered.
    bool tryLowerDisclosure({
      required _Def parentDef,
      required Set<String> subNames,
      required String templateOwner,
      required String? parentIdParam,
      required List<Map<String, String>> ownerInst,
      required List<Map<String, bool>> boolInst,
      Ref? pendingRootRef,
    }) {
      final nInst = ownerInst.length;
      final allIdx = [for (var i = 0; i < nInst; i++) i];

      // Map each def in `subNames`:
      // - `ownerToParentParam[defName][localOwner]` -> parentDef owner param (or null if constant)
      // - `boolParamToParent[defName][localBoolParam]` -> parentDef bool param
      final ownerToParentParam = <String, Map<String, String?>>{
        parentDef.name: {for (final e in parentDef.owners.entries) e.key: e.value},
      };
      final boolParamToParent = <String, Map<String, String>>{
        parentDef.name: {for (final p in parentDef.params) if (p.$2 == 'bool') p.$1: p.$1},
      };

      // Propagate owner & bool param mappings from `parentDef` down through `subNames`.
      final fuel = _RewriteFuel(options.rewriteFuel);
      var propOk = true;
      final queue = <String>[parentDef.name];
      final visitedDef = <String>{parentDef.name};
      while (queue.isNotEmpty && propOk) {
        final curName = queue.removeAt(0);
        final curDef = curName == parentDef.name ? parentDef : defsByName[curName]!;
        final curOwnerMap = ownerToParentParam[curName]!;
        final curBoolMap = boolParamToParent[curName]!;

        final seenChildCalls = Set<X>.identity();
        void scanChildCalls(X x, Map<String, String> ren) {
          if (!propOk || (ren.isEmpty && !seenChildCalls.add(x))) return;
          switch (x) {
            case Ref r:
              scanChildCalls(r.call ?? r.body, ren);
            case Sel s:
              scanChildCalls(s.flag, ren);
              scanChildCalls(s.on, pushRenames(ren, s, true));
              scanChildCalls(s.off, pushRenames(ren, s, false));
            case Call c:
              if (subNames.contains(c.name) && c.name != parentDef.name) {
                final childDef = defsByName[c.name]!;
                final childOwnerMap = ownerToParentParam.putIfAbsent(c.name, () => {});
                final childBoolMap = boolParamToParent.putIfAbsent(c.name, () => {});
                for (final oe in childDef.owners.entries) {
                  final arg = c.named[oe.value];
                  final raw = arg == null ? null : unquote(arg);
                  if (raw == null) {
                    propOk = false;
                    return;
                  }
                  final canon = ren[raw] ?? raw;
                  final mapped = curOwnerMap.containsKey(canon) ? curOwnerMap[canon] : null;
                  if (childOwnerMap.containsKey(oe.key)) {
                    if (childOwnerMap[oe.key] != mapped) {
                      propOk = false;
                      return;
                    }
                  } else {
                    childOwnerMap[oe.key] = mapped;
                  }
                }
                for (final p in childDef.params) {
                  if (p.$2 != 'bool') continue;
                  final arg = c.named[p.$1];
                  if (arg == null) continue;
                  final subVal = curDef.subst[arg];
                  if (subVal is Param && curBoolMap.containsKey(subVal.name)) {
                    final parentBool = curBoolMap[subVal.name]!;
                    if (childBoolMap.containsKey(p.$1)) {
                      if (childBoolMap[p.$1] != parentBool) childBoolMap.remove(p.$1);
                    } else {
                      childBoolMap[p.$1] = parentBool;
                    }
                  }
                }
                if (visitedDef.add(c.name)) queue.add(c.name);
              }
              for (final p in c.pos) {
                scanChildCalls(p, ren);
              }
              for (final v in c.named.values) {
                scanChildCalls(v, ren);
              }
            case MapX m:
              for (final i in m.items) {
                scanChildCalls(i, ren);
              }
            case ListX l:
              for (final i in l.items) {
                scanChildCalls(i, ren);
              }
            case Named nm:
              scanChildCalls(nm.inner, ren);
            case Fn f:
              scanChildCalls(f.body, ren);
            case Then t:
              scanChildCalls(t.target, ren);
            case Pick p:
              for (final (_, v) in p.runs) {
                scanChildCalls(v, ren);
              }
            case Cond c:
              scanChildCalls(c.item, ren);
            case ForX f:
              if (f.data != null) scanChildCalls(f.data!, ren);
              scanChildCalls(f.body, ren);
            case RecordX r:
              for (final (_, v) in r.fields) {
                scanChildCalls(v, ren);
              }
            default:
          }
        }

        scanChildCalls(curDef.body, const {});
      }
      if (!propOk) return false;

      // Helper: map local canonical owner/holder name inside `defName` to concrete names per instance.
      List<String> concreteOf(String defName, String localOwner) {
        final mappedParam = ownerToParentParam[defName]?[localOwner];
        if (mappedParam != null) {
          return [for (var i = 0; i < nInst; i++) ownerInst[i][mappedParam]!];
        }
        return [for (var i = 0; i < nInst; i++) localOwner];
      }

      // Helper: canonical template owner name inside `defName` that corresponds to `templateOwner`.
      String? disclosureOwnerIn(String defName) {
        if (parentIdParam == null) return templateOwner;
        final omap = ownerToParentParam[defName];
        if (omap == null) return null;
        for (final e in omap.entries) {
          if (e.value == parentIdParam) return e.key;
        }
        return null;
      }

      final concreteTargets = concreteOf(parentDef.name, templateOwner).toSet();
      if (concreteTargets.any((id) => blocked.contains(id) || stateOwnerIds.contains(id) || imperativeIds.contains(id))) {
        return false;
      }
      // Escape check: no reference to any concrete target outside `subNames`.
      final skipParams = parentIdParam == null ? const <String>{} : {parentIdParam};
      if (pendingRootRef == null && _tree != null) {
        if (referencesAny(_tree!, concreteTargets, skipDefCall: parentDef.name, skipCallParams: skipParams)) {
          return false;
        }
      }
      for (final d in _defs) {
        if (subNames.contains(d.name)) continue;
        if (referencesAny(d.body, concreteTargets, skipDefCall: parentDef.name, skipCallParams: skipParams)) {
          return false;
        }
      }

      // Discover all StateToggles for this disclosure & verify initial open expression.
      String? initExpr;
      var initIsLate = false;
      var toggleCount = 0;
      var togglesOk = true;
      final defsNeedingToggle = <String>{};
      final defsNeedingOpen = <String>{};

      // Also discover candidate scoped StateOwners inside `subNames`.
      final scopedOwnerCalls = <String, ({_Def def, String localName, Call call, Set<String> concrete})>{};

      String? resolveBoolParam(_Def def, X flag) {
        if (flag is Param) return boolParamToParent[def.name]?[flag.name];
        final sub = def.subst[flag];
        if (sub is Param) return boolParamToParent[def.name]?[sub.name];
        return null;
      }

      for (final name in subNames) {
        final def = name == parentDef.name ? parentDef : defsByName[name]!;
        final disOwner = disclosureOwnerIn(name);
        final seen = Set<X>.identity();
        void scan(X x, Map<String, String> ren) {
          if (!togglesOk || !seen.add(x)) return;
          switch (x) {
            case Ref r:
              scan(r.call ?? r.body, ren);
            case Sel s:
              scan(s.flag, ren);
              scan(s.on, pushRenames(ren, s, true));
              scan(s.off, pushRenames(ren, s, false));
            case Call c when c.name == 'StateOwner':
              final rawId = c.named['id'] == null ? null : unquote(c.named['id']!);
              if (rawId != null) {
                final canon = ren[rawId] ?? rawId;
                final conc = concreteOf(name, canon).toSet();
                final key = '$name:$canon';
                if (!scopedOwnerCalls.containsKey(key) &&
                    !conc.any((id) => blocked.contains(id) || imperativeIds.contains(id))) {
                  scopedOwnerCalls[key] = (def: def, localName: canon, call: c, concrete: conc);
                }
              }
              for (final v in c.named.values) {
                scan(v, ren);
              }
            case Call c when c.name == 'StateToggle' && disOwner != null:
              final rawToggle = c.named['toggle'];
              bool? matched;
              String? candInit;
              var candLate = false;
              if (rawToggle != null) {
                if (parseToggleLit(rawToggle, ren) case final t? when t.owner == disOwner) {
                  matched = true;
                  candInit = t.isNeg ? 'true' : 'false';
                  candLate = false;
                } else if (rawToggle is Sel) {
                  final onT = parseToggleLit(rawToggle.on, pushRenames(ren, rawToggle, true));
                  final offT = parseToggleLit(rawToggle.off, pushRenames(ren, rawToggle, false));
                  if (onT != null &&
                      offT != null &&
                      onT.owner == disOwner &&
                      offT.owner == disOwner &&
                      onT.isNeg != offT.isNeg) {
                    final parentFlag = resolveBoolParam(def, rawToggle.flag);
                    if (parentFlag == null) {
                      togglesOk = false;
                      return;
                    }
                    matched = true;
                    candInit = onT.isNeg ? 'widget.$parentFlag' : '!widget.$parentFlag';
                    candLate = true;
                  }
                }
              }
              if (matched == true) {
                final act = c.named['action'];
                if (c.named['group'] != null ||
                    c.named['onChanged'] != null ||
                    (act != null && (act is! Lit || act.code != "'toggle'")) ||
                    c.named['child'] == null) {
                  togglesOk = false;
                  return;
                }
                if (initExpr == null) {
                  initExpr = candInit;
                  initIsLate = candLate;
                } else if (initExpr != candInit || initIsLate != candLate) {
                  togglesOk = false;
                  return;
                }
                toggleCount++;
                defsNeedingToggle.add(name);
              }
              for (final e in c.named.entries) {
                if (e.key != 'toggle') scan(e.value, ren);
              }
            case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') && disOwner != null:
              bool payloadMentions(X p, Map<String, String> r2, String? holder) {
                if (p is Sel) {
                  return payloadMentions(p.on, pushRenames(r2, p, true), holder) ||
                      payloadMentions(p.off, pushRenames(r2, p, false), holder);
                }
                if (p is MapX) {
                  for (final k in p.keys) {
                    final full = (k.startsWith(':') || k.contains(' :')) && holder != null
                        ? Emitter._expandShortKey(holder, k)
                        : k;
                    for (final part in full.split(' ')) {
                      if (ownerOf(part) case (final oname, final at) when at == 0) {
                        if ((r2[oname] ?? oname) == disOwner) return true;
                      }
                    }
                  }
                }
                return false;
              }

              final holderRaw = c.name == 'context.stateOf' && c.pos.length == 3 ? unquote(c.pos[0]) : null;
              final holder = holderRaw == null ? null : (ren[holderRaw] ?? holderRaw);
              if (c.pos.length >= 2 && payloadMentions(c.pos.last, ren, holder)) {
                defsNeedingOpen.add(name);
              }
              for (final p in c.pos) {
                scan(p, ren);
              }
              for (final v in c.named.values) {
                scan(v, ren);
              }
            case Call c:
              for (final p in c.pos) {
                scan(p, ren);
              }
              for (final v in c.named.values) {
                scan(v, ren);
              }
            case MapX m:
              for (final i in m.items) {
                scan(i, ren);
              }
            case ListX l:
              for (final i in l.items) {
                scan(i, ren);
              }
            case Named nm:
              scan(nm.inner, ren);
            case Fn f:
              scan(f.body, ren);
            case Then t:
              scan(t.target, ren);
            case Pick p:
              for (final (_, v) in p.runs) {
                scan(v, ren);
              }
            case Cond c:
              if (disOwner != null) {
                for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
                  for (final part in m[1]!.split(' ')) {
                    if (ownerOf(part) case (final oname, final at) when at == 0 && (ren[oname] ?? oname) == disOwner) {
                      defsNeedingOpen.add(name);
                    }
                  }
                }
              }
              scan(c.item, ren);
            case ForX f:
              if (f.data != null) scan(f.data!, ren);
              scan(f.body, ren);
            case RecordX r:
              for (final (_, v) in r.fields) {
                scan(v, ren);
              }
            default:
          }
        }

        scan(def.body, const {});
      }

      if (!togglesOk || toggleCount == 0 || initExpr == null) return false;

      // Filter `scopedOwnerCalls` to owners whose concrete IDs NEVER escape their
      // own `StateOwner` subtree (outside call-chain owner-param forwarding).
      final validScoped = <String, ({_Def def, String localName, Call call, Set<String> concrete, String? parentParam})>{};
      for (final entry in scopedOwnerCalls.entries) {
        final info = entry.value;
        final ownerParentParam = ownerToParentParam[info.def.name]?[info.localName];
        var escaped = false;
        // Outside `subNames`: no concrete ID may appear except as `parentDef`'s call arg.
        final skipParent = ownerParentParam == null ? const <String>{} : {ownerParentParam};
        if (pendingRootRef == null && _tree != null) {
          if (referencesAny(_tree!, info.concrete, skipDefCall: parentDef.name, skipCallParams: skipParent)) {
            escaped = true;
          }
        }
        if (!escaped) {
          for (final d in _defs) {
            if (subNames.contains(d.name)) continue;
            if (referencesAny(d.body, info.concrete, skipDefCall: parentDef.name, skipCallParams: skipParent)) {
              escaped = true;
              break;
            }
          }
        }
        // Inside `subNames`: check `info.def` outside `info.call` and any sibling def not called from `info.call`.
        if (!escaped) {
          final insideOwnerDefs = <String>{};
          final seenInside = Set<X>.identity();
          void collectInside(X x) {
            if (!seenInside.add(x)) return;
            switch (x) {
              case Ref r:
                collectInside(r.call ?? r.body);
              case Call c:
                if (subNames.contains(c.name) && insideOwnerDefs.add(c.name)) {
                  collectInside(defsByName[c.name]!.body);
                }
                c.pos.forEach(collectInside);
                c.named.values.forEach(collectInside);
              case MapX m:
                m.items.forEach(collectInside);
              case ListX l:
                l.items.forEach(collectInside);
              case Named nm:
                collectInside(nm.inner);
              case Fn f:
                collectInside(f.body);
              case Then t:
                collectInside(t.target);
              case Pick p:
                for (final (_, v) in p.runs) {
                  collectInside(v);
                }
              case Cond c:
                collectInside(c.item);
              case ForX f:
                if (f.data != null) collectInside(f.data!);
                collectInside(f.body);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  collectInside(v);
                }
              default:
            }
          }

          collectInside(info.call);
          // For any def in `subNames` NOT inside `info.call`, only forwarding the
          // owner param down to a def inside `subNames` is permitted.
          for (final sName in subNames) {
            if (insideOwnerDefs.contains(sName)) continue;
            final sd = sName == parentDef.name ? parentDef : defsByName[sName]!;
            final localAlias = ownerParentParam == null
                ? info.localName
                : ownerToParentParam[sName]?.entries.where((e) => e.value == ownerParentParam).map((e) => e.key).firstOrNull;
            if (localAlias == null) continue;
            // Check if `sd` references `localAlias` outside `info.call` and outside forwarding args.
            final skipTargets = {localAlias, ...info.concrete};
            final seenOutside = Set<X>.identity();
            bool hasOutsideUse(X x) {
              if (identical(x, info.call) || !seenOutside.add(x)) return false;
              switch (x) {
                case Ref r:
                  return hasOutsideUse(r.call ?? r.body);
                case Call c when subNames.contains(c.name):
                  final callee = defsByName[c.name]!;
                  final fwdParams = <String>{};
                  final calleeOwners = ownerToParentParam[c.name];
                  for (final oe in callee.owners.entries) {
                    final matched = ownerParentParam != null
                        ? (calleeOwners != null && calleeOwners[oe.key] == ownerParentParam)
                        : oe.key == info.localName;
                    if (matched) fwdParams.add(oe.value);
                  }
                  return c.pos.any(hasOutsideUse) ||
                      c.named.entries.any((e) => !fwdParams.contains(e.key) && hasOutsideUse(e.value));
                case Call c:
                  return c.pos.any(hasOutsideUse) || c.named.values.any(hasOutsideUse);
                case Lit l:
                  return l.code.contains("'") &&
                      RegExp(r"'([^'\\$]*)'").allMatches(l.code).any((m) => keyHitsSet(m[1]!, skipTargets));
                case MapX m:
                  return m.keys.any((k) => keyHitsSet(k, skipTargets)) || m.items.any(hasOutsideUse);
                case ListX l:
                  return l.items.any(hasOutsideUse);
                case Named nm:
                  return hasOutsideUse(nm.inner);
                case Fn f:
                  return hasOutsideUse(f.body);
                case Then t:
                  return hasOutsideUse(t.target);
                case Pick p:
                  return p.runs.any((r) => hasOutsideUse(r.$2));
                case Cond c:
                  return hasOutsideUse(c.item) ||
                      RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test).any((m) => keyHitsSet(m[1]!, skipTargets));
                case ForX f:
                  return (f.data != null && hasOutsideUse(f.data!)) || hasOutsideUse(f.body);
                case RecordX r:
                  return r.fields.any((f) => hasOutsideUse(f.$2));
                default:
                  return false;
              }
            }

            if (hasOutsideUse(sd.body)) {
              escaped = true;
              break;
            }
          }
        }
        if (!escaped) {
          validScoped[entry.key] = (
            def: info.def,
            localName: info.localName,
            call: info.call,
            concrete: info.concrete,
            parentParam: ownerParentParam,
          );
        }
      }

      // Propagate `defsNeedingOpen` & `defsNeedingToggle` upwards through `subNames` to `parentDef`.
      var propNeeds = true;
      while (propNeeds && fuel.round()) {
        propNeeds = false;
        for (final name in subNames) {
          for (final callee in calleesOf[name] ?? const <String>{}) {
            if (!subNames.contains(callee)) continue;
            if (defsNeedingOpen.contains(callee) && defsNeedingOpen.add(name)) propNeeds = true;
            if (defsNeedingToggle.contains(callee) && defsNeedingToggle.add(name)) propNeeds = true;
          }
        }
      }

      // Claim field name on `parentDef` and parameter names on child defs in `subNames`.
      final dIdx = parentDef.localDisclosures.length;
      final fieldName = dIdx == 0 ? '_open' : '_open${Emitter._alphaSuffix(dIdx)}';
      if (parentDef.params.any((p) => p.$1 == fieldName) ||
          parentDef.localStates.any((s) => s.fieldNames.contains(fieldName)) ||
          parentDef.localGroups.any((g) => g.fieldName == fieldName) ||
          parentDef.localDisclosures.any((dis) => dis.fieldName == fieldName)) {
        return false;
      }

      String claimChildParam(_Def d, String base) {
        final taken = {
          for (final p in d.params) p.$1,
          for (final s in d.localStates) ...s.fieldNames,
          for (final g in d.localGroups) g.fieldName,
          for (final dis in d.localDisclosures) dis.fieldName,
        };
        var cand = base;
        for (var i = 1; taken.contains(cand) || tokens.isTaken(cand); i++) {
          cand = '$base${Emitter._alphaSuffix(i)}';
        }
        return cand;
      }

      final openParamByDef = <String, String>{};
      final toggleParamByDef = <String, String>{};
      final openSentinelByDef = <String, X>{parentDef.name: Param(fieldName)};
      final toggleSentinelByDef = <String, X>{};

      for (final name in subNames) {
        if (name == parentDef.name) continue;
        final d = defsByName[name]!;
        if (defsNeedingOpen.contains(name)) {
          final pn = claimChildParam(d, 'isOpen');
          openParamByDef[name] = pn;
          openSentinelByDef[name] = Lit('/*$pn*/');
        }
        if (defsNeedingToggle.contains(name)) {
          final pn = claimChildParam(d, 'onToggle');
          toggleParamByDef[name] = pn;
          toggleSentinelByDef[name] = Lit('/*$pn*/');
        }
      }

      // Map which enclosing `validScoped` owner (if any) wraps each child def.
      final enclosingScopedByDef = <String, String?>{parentDef.name: null};
      {
        var ambig = false;
        void traceScoped(String curName, String? curScoped) {
          final curDef = curName == parentDef.name ? parentDef : defsByName[curName]!;
          final seenWalk = <(X, String?)>{};
          void walk(X x, String? sc, Map<String, String> ren) {
            if (ren.isEmpty && !seenWalk.add((x, sc))) return;
            switch (x) {
              case Ref r:
                walk(r.call ?? r.body, sc, ren);
              case Sel s:
                walk(s.on, sc, pushRenames(ren, s, true));
                walk(s.off, sc, pushRenames(ren, s, false));
              case Call c when c.name == 'StateOwner':
                final rawId = c.named['id'] == null ? null : unquote(c.named['id']!);
                final canon = rawId == null ? null : (ren[rawId] ?? rawId);
                final key = canon == null ? null : '$curName:$canon';
                final nextSc = key != null && validScoped.containsKey(key) ? key : sc;
                for (final e in c.named.entries) {
                  if (e.key == 'child') {
                    walk(e.value, nextSc, ren);
                  } else if (e.key == 'builder' && e.value is Fn) {
                    walk((e.value as Fn).body, nextSc, ren);
                  }
                }
              case Call c:
                if (subNames.contains(c.name) && c.name != parentDef.name) {
                  if (enclosingScopedByDef.containsKey(c.name)) {
                    if (enclosingScopedByDef[c.name] != sc) ambig = true;
                  } else {
                    enclosingScopedByDef[c.name] = sc;
                    traceScoped(c.name, sc);
                  }
                }
                for (final p in c.pos) {
                  walk(p, sc, ren);
                }
                for (final v in c.named.values) {
                  walk(v, sc, ren);
                }
              case MapX m:
                for (final i in m.items) {
                  walk(i, sc, ren);
                }
              case ListX l:
                for (final i in l.items) {
                  walk(i, sc, ren);
                }
              case Named nm:
                walk(nm.inner, sc, ren);
              case Fn f:
                walk(f.body, sc, ren);
              case Then t:
                walk(t.target, sc, ren);
              case Pick p:
                for (final (_, v) in p.runs) {
                  walk(v, sc, ren);
                }
              case Cond c:
                walk(c.item, sc, ren);
              case ForX f:
                if (f.data != null) walk(f.data!, sc, ren);
                walk(f.body, sc, ren);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  walk(v, sc, ren);
                }
              default:
            }
          }

          walk(curDef.body, curScoped, const {});
        }

        traceScoped(parentDef.name, null);
        if (ambig) return false;
      }

      // Stage rewriting every def in `subNames`.
      final stagedBodies = <String, X>{};
      final anonymizeScopedKeys = <String>{};
      final consumedMotionEntries = <(String, String)>{};
      var failed = false;

      // Helper: look up uniform timing for a key `(defName, holder, rawKey)` across `activeIdx`.
      ({bool ok, _SimpleTiming? timing}) uniformTimingFor(
        Call stateCall,
        String defName,
        String? holder,
        String rawKey,
        Map<String, String> ren,
        List<int> activeIdx,
      ) {
        if (stateCall.named['timing'] case final t?) {
          final parsed = _parseSimpleTiming(t, aliasToCode);
          if (parsed == null) return (ok: false, timing: null);
          return (ok: true, timing: parsed.isInstant ? null : parsed);
        }
        if (stateCall.named['motion'] is MapX) {
          final mm = stateCall.named['motion']! as MapX;
          for (var i = 0; i < mm.keys.length; i++) {
            if (mm.keys[i] == rawKey) {
              final parsed = _parseSimpleTiming(mm.items[i], aliasToCode);
              if (parsed == null) return (ok: false, timing: null);
              return (ok: true, timing: parsed.isInstant ? null : parsed);
            }
          }
        }
        if (holder == null || activeIdx.isEmpty) return (ok: true, timing: null);
        final holders = concreteOf(defName, holder);
        _SimpleTiming? unified;
        var seenAny = false;
        for (final i in activeIdx) {
          final h = holders[i];
          final full = (rawKey.startsWith(':') || rawKey.contains(' :'))
              ? Emitter._expandShortKey(holder, rawKey)
              : rawKey;
          final instKey = [
            for (final part in full.split(' '))
              if (part == 'scheme:dark')
                part
              else if (ownerOf(part) case (final oname, final at) when at == 0)
                '${concreteOf(defName, ren[oname] ?? oname)[i]}${part.substring(oname.length)}'
              else
                part,
          ].join(' ');
          final shortInst = Emitter._motionKey(h, instKey);
          final rawT = motionByEl[h]?[instKey] ?? motionByEl[h]?[shortInst];
          final _SimpleTiming? parsed;
          if (rawT == null) {
            parsed = null;
          } else {
            final p = _parseSimpleTiming(rawT, aliasToCode);
            if (p == null) return (ok: false, timing: null);
            parsed = p.isInstant ? null : p;
          }
          if (!seenAny) {
            unified = parsed;
            seenAny = true;
          } else if (unified != parsed) {
            return (ok: false, timing: null);
          }
        }
        return (ok: true, timing: unified);
      }

      // Helper: find local alias of a `validScoped` owner inside `defName`.
      String? scopedAliasIn(String defName, String scopedKey) {
        final info = validScoped[scopedKey];
        if (info == null) return null;
        if (info.parentParam == null) return info.localName;
        for (final e in (ownerToParentParam[defName] ?? const <String, String?>{}).entries) {
          if (e.value == info.parentParam) return e.key;
        }
        return null;
      }

      // Classify a single key in a `MapX` under `(defName, disOwner, holder, ren, curScopedKey)`.
      // Returns:
      // - `kind: 'dis'` for `disOwner:open` / `disOwner:not(:open)` (+ optional `scheme:dark`)
      // - `kind: 'scoped'` for own-local key on `curScopedKey` (`hover`, `active`, `focus`, `focus-visible`, `focus-within`, + optional `scheme:dark`)
      // - `kind: 'none'` if it does not mention `disOwner`
      // - `kind: 'bad'` if unsupported compound mentioning `disOwner`
      ({String kind, bool isNeg, bool dark, String shortScopedKey}) classifyMapKey(
        String rawKey,
        String? disOwner,
        String? holder,
        Map<String, String> ren,
        String? scopedAlias,
      ) {
        final full = (rawKey.startsWith(':') || rawKey.contains(' :')) && holder != null
            ? Emitter._expandShortKey(holder, rawKey)
            : rawKey;
        var mentionsDis = false;
        var dark = false;
        String? disAtom;
        String? scopedAtom;
        var otherPart = false;
        for (final part in full.split(' ')) {
          if (part == 'scheme:dark') {
            dark = true;
            continue;
          }
          if (ownerOf(part) case (final oname, final at) when at == 0) {
            final canon = ren[oname] ?? oname;
            final atomStr = part.substring(oname.length + 1);
            if (disOwner != null && canon == disOwner) {
              mentionsDis = true;
              if (disAtom != null || (atomStr != 'open' && atomStr != 'not(:open)')) {
                return (kind: 'bad', isNeg: false, dark: false, shortScopedKey: '');
              }
              disAtom = atomStr;
            } else if (scopedAlias != null && canon == scopedAlias) {
              final atoms = cssStateAtoms(atomStr);
              if (scopedAtom != null || atoms.isEmpty || !atoms.every(_pureLocalAtoms.contains)) {
                otherPart = true;
              } else {
                scopedAtom = atomStr;
              }
            } else {
              otherPart = true;
            }
          } else {
            otherPart = true;
          }
        }
        if (mentionsDis) {
          if (otherPart || scopedAtom != null || disAtom == null) {
            return (kind: 'bad', isNeg: false, dark: false, shortScopedKey: '');
          }
          return (kind: 'dis', isNeg: disAtom == 'not(:open)', dark: dark, shortScopedKey: '');
        }
        if (scopedAtom != null && !otherPart) {
          return (
            kind: 'scoped',
            isNeg: false,
            dark: dark,
            shortScopedKey: dark ? 'scheme:dark :$scopedAtom' : ':$scopedAtom',
          );
        }
        return (kind: 'none', isNeg: false, dark: false, shortScopedKey: '');
      }

      for (final defName in subNames) {
        if (failed) break;
        final def = defName == parentDef.name ? parentDef : defsByName[defName]!;
        final disOwner = disclosureOwnerIn(defName);
        final openExpr = openSentinelByDef[defName];
        final toggleExpr = toggleSentinelByDef[defName];
        final initialScoped = enclosingScopedByDef[defName];

        // Track whether we're inside a click-cursor StateOwner when lowering StateToggle.
        X rewriteDef(
          X root,
          String? startScoped,
          bool startHasClick,
        ) {
          List<int> filterIdx(List<int> cur, Sel s, bool onSide) {
            final pBool = resolveBoolParam(def, s.flag);
            if (pBool == null) return cur;
            final filtered = [
              for (final i in cur)
                if (boolInst[i][pBool] == onSide) i,
            ];
            return filtered.isEmpty ? cur : filtered;
          }

          ({bool ok, _SimpleTiming? anim, bool hasInstant}) inspectExprTiming(
            X expr,
            Map<String, String> ren,
            List<int> activeIdx,
            String? curScoped,
          ) {
            var ok = true;
            _SimpleTiming? anim;
            var hasInstant = false;

            void mergeTiming(_SimpleTiming? t) {
              if (t == null) {
                hasInstant = true;
              } else if (anim == null) {
                anim = t;
              } else if (anim != t) {
                ok = false;
              }
            }

            late final void Function(X, Map<String, String>, List<int>, String?) walk;
            void inspectPayload(
              Call stateCall,
              X payload,
              String? holder,
              Map<String, String> r2,
              List<int> idx,
              String? sc,
            ) {
              if (!ok) return;
              if (payload is Sel) {
                inspectPayload(stateCall, payload.on, holder, pushRenames(r2, payload, true), filterIdx(idx, payload, true), sc);
                inspectPayload(stateCall, payload.off, holder, pushRenames(r2, payload, false), filterIdx(idx, payload, false), sc);
                return;
              }
              if (payload is! MapX) return;
              final scAlias = sc == null ? null : scopedAliasIn(defName, sc);
              var seenDis = false;
              var seenScoped = false;
              for (final k in payload.keys) {
                final cl = classifyMapKey(k, disOwner, holder, r2, scAlias);
                if (cl.kind == 'bad') {
                  ok = false;
                  return;
                }
                if (cl.kind == 'dis') seenDis = true;
                if (cl.kind == 'scoped') seenScoped = true;
              }
              if (!seenDis) return;
              for (var i = 0; i < payload.keys.length; i++) {
                final k = payload.keys[i];
                final cl = classifyMapKey(k, disOwner, holder, r2, scAlias);
                if (cl.kind == 'dis') {
                  final tm = uniformTimingFor(stateCall, defName, holder, k, r2, idx);
                  if (!tm.ok) {
                    ok = false;
                    return;
                  }
                  mergeTiming(tm.timing);
                } else if (cl.kind == 'scoped' && seenScoped) {
                  final tm = uniformTimingFor(stateCall, defName, holder, k, r2, idx);
                  if (!tm.ok) {
                    ok = false;
                    return;
                  }
                  mergeTiming(tm.timing);
                } else {
                  ok = false;
                  return;
                }
                walk(payload.items[i], r2, idx, sc);
              }
            }

            final seenTiming = Set<X>.identity();
            walk = (X x, Map<String, String> r2, List<int> idx, String? sc) {
              if (!ok || def.subst.containsKey(x)) return;
              if (r2.isEmpty && idx.length == nInst && !seenTiming.add(x)) return;
              switch (x) {
                case Ref r:
                  walk(r.call ?? r.body, r2, idx, sc);
                case Sel s:
                  walk(s.on, pushRenames(r2, s, true), filterIdx(idx, s, true), sc);
                  walk(s.off, pushRenames(r2, s, false), filterIdx(idx, s, false), sc);
                case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') && c.pos.length >= 2:
                  final holderRaw = c.name == 'context.stateOf' && c.pos.length == 3 ? unquote(c.pos[0]) : null;
                  final holder = holderRaw == null ? null : (r2[holderRaw] ?? holderRaw);
                  inspectPayload(c, c.pos.last, holder, r2, idx, sc);
                  walk(c.pos[c.pos.length - 2], r2, idx, sc);
                case Call c:
                  for (final p in c.pos) {
                    walk(p, r2, idx, sc);
                  }
                  for (final v in c.named.values) {
                    walk(v, r2, idx, sc);
                  }
                case MapX m:
                  for (final i in m.items) {
                    walk(i, r2, idx, sc);
                  }
                case ListX l:
                  for (final i in l.items) {
                    walk(i, r2, idx, sc);
                  }
                case Named nm:
                  walk(nm.inner, r2, idx, sc);
                case Fn f:
                  walk(f.body, r2, idx, sc);
                case Then t:
                  walk(t.target, r2, idx, sc);
                case Pick p:
                  for (final (_, v) in p.runs) {
                    walk(v, r2, idx, sc);
                  }
                case Cond c:
                  walk(c.item, r2, idx, sc);
                case ForX f:
                  if (f.data != null) walk(f.data!, r2, idx, sc);
                  walk(f.body, r2, idx, sc);
                case RecordX r:
                  for (final (_, v) in r.fields) {
                    walk(v, r2, idx, sc);
                  }
                default:
              }
            };

            walk(expr, ren, activeIdx, curScoped);
            return (ok: ok, anim: anim, hasInstant: hasInstant);
          }

          final replaceMemo = Map<X, X>.identity();
          late final X Function(
            X expr,
            Map<String, String> ren,
            List<int> activeIdx,
            String? curScoped, {
            required bool outerAnimates,
          })
          replaceDisInExpr;
          X replaceDisInExprNode(
            X expr,
            Map<String, String> ren,
            List<int> activeIdx,
            String? curScoped, {
            required bool outerAnimates,
          }) {
            if (failed || def.subst.containsKey(expr)) return expr;
            final canMemo = !outerAnimates && curScoped == startScoped && ren.isEmpty && activeIdx.length == nInst;
            if (canMemo) {
              final hit = replaceMemo[expr];
              if (hit != null) return hit;
            }
            X store(X res) {
              if (canMemo) replaceMemo[expr] = res;
              return res;
            }
            switch (expr) {
              case Ref r:
                if (r.call != null) {
                  final nc = replaceDisInExpr(r.call!, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                  return store(identical(nc, r.call) ? r : nc);
                }
                final nb = replaceDisInExpr(r.body, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                return store(identical(nb, r.body) ? r : _withBody(r, nb));
              case Sel s:
                final onX = replaceDisInExpr(s.on, pushRenames(ren, s, true), filterIdx(activeIdx, s, true), curScoped, outerAnimates: outerAnimates);
                final offX = replaceDisInExpr(s.off, pushRenames(ren, s, false), filterIdx(activeIdx, s, false), curScoped, outerAnimates: outerAnimates);
                return identical(onX, s.on) && identical(offX, s.off)
                    ? s
                    : Sel(s.attr, s.flag, onX, offX, renames: s.renames, otherOn: s.otherOn);
              case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') && c.pos.length >= 2 && disOwner != null && openExpr != null:
                final holderRaw = c.name == 'context.stateOf' && c.pos.length == 3 ? unquote(c.pos[0]) : null;
                final holder = holderRaw == null ? null : (ren[holderRaw] ?? holderRaw);

                X? rewritePayload(X payload, X base, Map<String, String> r2, List<int> idx) {
                  if (payload is Sel) {
                    final onR = rewritePayload(payload.on, base, pushRenames(r2, payload, true), filterIdx(idx, payload, true));
                    final offR = rewritePayload(payload.off, base, pushRenames(r2, payload, false), filterIdx(idx, payload, false));
                    if (onR == null && offR == null) return null;
                    return Sel(
                      payload.attr,
                      payload.flag,
                      onR ?? Call(c.name, pos: [if (c.pos.length == 3) c.pos[0], base, payload.on], named: c.named, ctorConst: false),
                      offR ?? Call(c.name, pos: [if (c.pos.length == 3) c.pos[0], base, payload.off], named: c.named, ctorConst: false),
                      renames: payload.renames,
                      otherOn: payload.otherOn,
                    );
                  }
                  if (payload is! MapX) return null;
                  final scAlias = curScoped == null ? null : scopedAliasIn(defName, curScoped);
                  final cls = [for (final k in payload.keys) classifyMapKey(k, disOwner, holder, r2, scAlias)];
                  if (cls.any((cl) => cl.kind == 'bad')) {
                    failed = true;
                    return null;
                  }
                  final hasDis = cls.any((cl) => cl.kind == 'dis');
                  if (!hasDis) return null;
                  final hasNone = cls.any((cl) => cl.kind == 'none');
                  if (hasNone) {
                    failed = true;
                    return null;
                  }
                  // Reject dark in child defs (where `widget.` prefixing applies to sentinels)
                  // unless it's `parentDef` itself.
                  if (defName != parentDef.name && cls.any((cl) => cl.kind == 'dis' && cl.dark)) {
                    failed = true;
                    return null;
                  }
                  // Check non-interleaved partition between 'dis' and 'scoped'.
                  final firstDis = cls.indexWhere((cl) => cl.kind == 'dis');
                  final lastDis = cls.lastIndexWhere((cl) => cl.kind == 'dis');
                  final firstSc = cls.indexWhere((cl) => cl.kind == 'scoped');
                  final lastSc = cls.lastIndexWhere((cl) => cl.kind == 'scoped');
                  if (firstSc != -1 && !(lastDis < firstSc || lastSc < firstDis)) {
                    failed = true;
                    return null;
                  }

                  // Record consumed `_motion` entries for this holder & instances.
                  if (holder != null) {
                    final holders = concreteOf(defName, holder);
                    for (final i in idx) {
                      final h = holders[i];
                      for (var ki = 0; ki < payload.keys.length; ki++) {
                        final rawK = payload.keys[ki];
                        final full = (rawK.startsWith(':') || rawK.contains(' :'))
                            ? Emitter._expandShortKey(holder, rawK)
                            : rawK;
                        final instKey = [
                          for (final part in full.split(' '))
                            if (part == 'scheme:dark')
                              part
                            else if (ownerOf(part) case (final oname, final at) when at == 0)
                              '${concreteOf(defName, r2[oname] ?? oname)[i]}${part.substring(oname.length)}'
                            else
                              part,
                        ].join(' ');
                        consumedMotionEntries.add((h, instKey));
                      }
                    }
                  }

                  X wrapDis(X fallback) {
                    var acc = fallback;
                    for (var i = payload.keys.length - 1; i >= 0; i--) {
                      final cl = cls[i];
                      if (cl.kind != 'dis') continue;
                      final arm = replaceDisInExpr(payload.items[i], r2, idx, curScoped, outerAnimates: outerAnimates);
                      if (cl.dark) {
                        acc = Sel('dark', Lit('($darkScheme && ${cl.isNeg ? '!' : ''}$fieldName)'), arm, acc);
                      } else if (cl.isNeg) {
                        acc = Sel('open', openExpr, acc, arm);
                      } else {
                        acc = Sel('open', openExpr, arm, acc);
                      }
                    }
                    return acc;
                  }

                  if (firstSc == -1) {
                    return wrapDis(base);
                  }

                  // Mixed `dis` + `scoped` keys! Anonymize `curScoped` and rewrite scoped keys to `context.state`.
                  anonymizeScopedKeys.add(curScoped!);
                  final scKeys = <String>[];
                  final scItems = <X>[];
                  _SimpleTiming? scTiming;
                  var scInstant = false;
                  for (var i = 0; i < payload.keys.length; i++) {
                    if (cls[i].kind != 'scoped') continue;
                    final tm = uniformTimingFor(c, defName, holder, payload.keys[i], r2, idx);
                    if (!tm.ok) {
                      failed = true;
                      return null;
                    }
                    if (tm.timing == null) {
                      scInstant = true;
                    } else if (scTiming == null) {
                      scTiming = tm.timing;
                    } else if (scTiming != tm.timing) {
                      failed = true;
                      return null;
                    }
                    scKeys.add(cls[i].shortScopedKey);
                    scItems.add(replaceDisInExpr(payload.items[i], r2, idx, curScoped, outerAnimates: outerAnimates));
                  }
                  if (scTiming != null && scInstant) {
                    failed = true;
                    return null;
                  }
                  final Map<String, X> scNamed = {};
                  if (outerAnimates || scTiming == null) {
                    scNamed['timing'] = const Lit('Timing.none');
                  } else {
                    final tCode = 'Timing(${scTiming.ms}, ${scTiming.curve})';
                    scNamed['timing'] = Lit(_timingNames[tCode] ?? 'const $tCode');
                  }
                  if (lastDis < firstSc) {
                    final scCall = Call('context.state', pos: [base, MapX(scKeys, scItems)], named: scNamed, ctorConst: false);
                    return wrapDis(scCall);
                  } else {
                    final innerBase = wrapDis(base);
                    return Call('context.state', pos: [innerBase, MapX(scKeys, scItems)], named: scNamed, ctorConst: false);
                  }
                }

                final origBase = c.pos[c.pos.length - 2];
                final baseRewritten = replaceDisInExpr(origBase, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                final rewritten = rewritePayload(c.pos.last, baseRewritten, ren, activeIdx);
                if (rewritten != null) return rewritten;
                final lastRewritten = replaceDisInExpr(c.pos.last, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                var diff = !identical(baseRewritten, origBase) || !identical(lastRewritten, c.pos.last);
                final nextNamed = <String, X>{};
                for (final e in c.named.entries) {
                  final nv = replaceDisInExpr(e.value, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                  if (!identical(nv, e.value)) diff = true;
                  nextNamed[e.key] = nv;
                }
                if (!diff) return c;
                return Call(
                  c.name,
                  pos: [
                    if (c.pos.length == 3) c.pos[0],
                    baseRewritten,
                    lastRewritten,
                  ],
                  named: nextNamed,
                  ctorConst: c.ctorConst,
                  hostCall: c.hostCall,
                )..why = c.why;
              case Call c:
                var diff = false;
                final nextPos = [
                  for (final p in c.pos)
                    () {
                      final np = replaceDisInExpr(p, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                      if (!identical(np, p)) diff = true;
                      return np;
                    }(),
                ];
                final nextNamed = <String, X>{};
                for (final e in c.named.entries) {
                  final nv = replaceDisInExpr(e.value, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                  if (!identical(nv, e.value)) diff = true;
                  nextNamed[e.key] = nv;
                }
                return diff ? c.rebuild(pos: nextPos, named: nextNamed) : c;
              case ListX l:
                var diff = false;
                final nextItems = [
                  for (final i in l.items)
                    () {
                      final ni = replaceDisInExpr(i, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                      if (!identical(ni, i)) diff = true;
                      return ni;
                    }(),
                ];
                return diff ? l.rebuild(nextItems) : l;
              case Named nm:
                final ni = replaceDisInExpr(nm.inner, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
              case Fn f:
                final nb = replaceDisInExpr(f.body, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                return identical(nb, f.body) ? f : Fn(f.params, nb);
              case Then t:
                final nt = replaceDisInExpr(t.target, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                return identical(nt, t.target) ? t : Then(nt, t.suffix);
              case Pick p:
                var diff = false;
                final nextRuns = <(int, X)>[
                  for (final (w, v) in p.runs)
                    () {
                      final nv = replaceDisInExpr(v, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                      if (!identical(nv, v)) diff = true;
                      return (w, nv);
                    }(),
                ];
                return diff ? Pick(nextRuns, p.tokens) : p;
              case Cond c:
                final ni = replaceDisInExpr(c.item, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                return identical(ni, c.item) ? c : c.withItem(ni);
              case ForX f:
                final nd = f.data == null ? null : replaceDisInExpr(f.data!, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                final nb = replaceDisInExpr(f.body, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
              case RecordX r:
                var diff = false;
                final nextFields = <(String, X)>[
                  for (final (k, v) in r.fields)
                    () {
                      final nv = replaceDisInExpr(v, ren, activeIdx, curScoped, outerAnimates: outerAnimates);
                      if (!identical(nv, v)) diff = true;
                      return (k, nv);
                    }(),
                ];
                return diff ? RecordX(nextFields) : r;
              default:
                return expr;
            }
          }

          replaceDisInExpr = (expr, ren, activeIdx, curScoped, {required outerAnimates}) => fuel.step(
            expr,
            () => replaceDisInExprNode(expr, ren, activeIdx, curScoped, outerAnimates: outerAnimates),
          );

          final bodyMemo = Map<X, X>.identity();
          late final X Function(X x, Map<String, String> ren, List<int> activeIdx, String? curScoped, bool hasClick)
          walkBody;
          X walkBodyNode(X x, Map<String, String> ren, List<int> activeIdx, String? curScoped, bool hasClick) {
            if (failed || def.subst.containsKey(x)) return x;
            final canMemo = ren.isEmpty && activeIdx.length == nInst && curScoped == startScoped && hasClick == startHasClick;
            if (canMemo) {
              final hit = bodyMemo[x];
              if (hit != null) return hit;
            }
            X store(X res) {
              if (canMemo) bodyMemo[x] = res;
              return res;
            }
            switch (x) {
              case Ref r:
                if (r.call != null) {
                  final nc = walkBody(r.call!, ren, activeIdx, curScoped, hasClick);
                  return store(identical(nc, r.call) ? r : nc);
                }
                final nb = walkBody(r.body, ren, activeIdx, curScoped, hasClick);
                return store(identical(nb, r.body) ? r : _withBody(r, nb));
              case Sel s:
                return Sel(
                  s.attr,
                  s.flag,
                  walkBody(s.on, pushRenames(ren, s, true), filterIdx(activeIdx, s, true), curScoped, hasClick),
                  walkBody(s.off, pushRenames(ren, s, false), filterIdx(activeIdx, s, false), curScoped, hasClick),
                  renames: s.renames,
                  otherOn: s.otherOn,
                );
              case Call c when c.name == 'StateOwner':
                final rawId = c.named['id'] == null ? null : unquote(c.named['id']!);
                final canon = rawId == null ? null : (ren[rawId] ?? rawId);
                final key = canon == null ? null : '$defName:$canon';
                final nextSc = key != null && validScoped.containsKey(key) ? key : curScoped;
                final cursor = c.named['cursor'];
                final nextClick = hasClick || (cursor is Lit && cursor.code == 'SystemMouseCursors.click');
                return Call(
                  'StateOwner',
                  named: {
                    for (final e in c.named.entries)
                      e.key: e.key == 'child'
                          ? walkBody(e.value, ren, activeIdx, nextSc, nextClick)
                          : (e.key == 'builder' && e.value is Fn
                              ? Fn((e.value as Fn).params, walkBody((e.value as Fn).body, ren, activeIdx, nextSc, nextClick))
                              : walkBody(e.value, ren, activeIdx, curScoped, hasClick)),
                  },
                  ctorConst: c.ctorConst,
                )..why = c.why;
              case Call c when c.name == 'StateToggle' && disOwner != null:
                final rawToggle = c.named['toggle'];
                var isOurs = false;
                if (rawToggle != null) {
                  if (parseToggleLit(rawToggle, ren) case final t? when t.owner == disOwner) {
                    isOurs = true;
                  } else if (rawToggle is Sel) {
                    final onT = parseToggleLit(rawToggle.on, pushRenames(ren, rawToggle, true));
                    final offT = parseToggleLit(rawToggle.off, pushRenames(ren, rawToggle, false));
                    if (onT != null && offT != null && onT.owner == disOwner && offT.owner == disOwner) {
                      isOurs = true;
                    }
                  }
                }
                if (isOurs) {
                  final onTap = defName == parentDef.name
                      ? Lit('() { FocusManager.instance.primaryFocus?.unfocus(); setState(() => $fieldName = !$fieldName); }', k: false)
                      : toggleExpr!;
                  X w = Call(
                    'GestureDetector',
                    named: {
                      'behavior': const Lit('HitTestBehavior.opaque'),
                      'onTap': onTap,
                      'child': walkBody(c.named['child']!, ren, activeIdx, curScoped, hasClick),
                    },
                    ctorConst: false,
                  );
                  if (!hasClick) {
                    w = Call(
                      'MouseRegion',
                      named: {
                        'cursor': const Lit('SystemMouseCursors.click'),
                        'opaque': const Lit('false'),
                        'child': w,
                      },
                      ctorConst: false,
                    );
                  }
                  return w;
                }
                return c.rebuild(
                  named: {for (final e in c.named.entries) e.key: walkBody(e.value, ren, activeIdx, curScoped, hasClick)},
                );
              case Call c when (c.name == 'context.state' || c.name == 'context.stateOf') && c.pos.length >= 2 && disOwner != null:
                final info = inspectExprTiming(c, ren, activeIdx, curScoped);
                if (!info.ok) {
                  failed = true;
                  return c;
                }
                X walkReplacedDiscrete(X replaced) {
                  if (failed) return replaced;
                  if (replaced is Call && (replaced.name == 'context.state' || replaced.name == 'context.stateOf')) {
                    return Call(
                      replaced.name,
                      pos: [for (final p in replaced.pos) walkBody(p, ren, activeIdx, curScoped, hasClick)],
                      named: {
                        for (final e in replaced.named.entries)
                          e.key: walkBody(e.value, ren, activeIdx, curScoped, hasClick),
                      },
                      ctorConst: replaced.ctorConst,
                      hostCall: replaced.hostCall,
                    )..why = replaced.why;
                  }
                  return walkBody(replaced, ren, activeIdx, curScoped, hasClick);
                }
                if (info.anim != null) {
                  // Discrete widget arms or non-lerpable arms snap immediately under runtime.dart.
                  final discrete = _isDiscreteWidgetArm(c.pos[c.pos.length - 2], defsByName) &&
                      _isDiscreteWidgetArm(c.pos.last, defsByName);
                  final nonLerp = _isDiscreteNonLerpableArm(c.pos[c.pos.length - 2]) &&
                      _isDiscreteNonLerpableArm(c.pos.last);
                  if (!discrete && !nonLerp) {
                    failed = true;
                    return c;
                  }
                  if (discrete) {
                    final replaced = replaceDisInExpr(c, ren, activeIdx, curScoped, outerAnimates: false);
                    return walkReplacedDiscrete(replaced);
                  }
                  return replaceDisInExpr(c, ren, activeIdx, curScoped, outerAnimates: false);
                }
                final replaced = replaceDisInExpr(c, ren, activeIdx, curScoped, outerAnimates: false);
                if (_isDiscreteWidgetArm(c.pos[c.pos.length - 2], defsByName)) {
                  return walkReplacedDiscrete(replaced);
                }
                return replaced;
              case Call c:
                // Try lowering an animated Flutter widget whose own properties read this disclosure.
                final animated = _tryLowerAnimatedWidget(
                  c,
                  (e) => inspectExprTiming(e, ren, activeIdx, curScoped),
                  (e) => replaceDisInExpr(e, ren, activeIdx, curScoped, outerAnimates: true),
                  (e) => walkBody(e, ren, activeIdx, curScoped, hasClick),
                  svgByName,
                );
                if (animated != null) return animated;

                // Forward `isOpen` and/or `onToggle` to child defs in `subNames`.
                final extraNamed = <String, X>{};
                if (subNames.contains(c.name) && c.name != parentDef.name) {
                  if (openParamByDef[c.name] case final op?) {
                    extraNamed[op] = openExpr!;
                  }
                  if (toggleParamByDef[c.name] case final tp?) {
                    extraNamed[tp] = defName == parentDef.name
                        ? Lit('() { FocusManager.instance.primaryFocus?.unfocus(); setState(() => $fieldName = !$fieldName); }', k: false)
                        : toggleExpr!;
                  }
                }
                return c.rebuild(
                  pos: [for (final p in c.pos) walkBody(p, ren, activeIdx, curScoped, hasClick)],
                  named: {
                    for (final e in c.named.entries) e.key: walkBody(e.value, ren, activeIdx, curScoped, hasClick),
                    ...extraNamed,
                  },
                  ctorConst: extraNamed.isEmpty ? c.ctorConst : false,
                );
              case ListX l:
                return l.rebuild([for (final i in l.items) walkBody(i, ren, activeIdx, curScoped, hasClick)]);
              case Named nm:
                return Named(nm.name, walkBody(nm.inner, ren, activeIdx, curScoped, hasClick));
              case Fn f:
                return Fn(f.params, walkBody(f.body, ren, activeIdx, curScoped, hasClick));
              case Then t:
                return Then(walkBody(t.target, ren, activeIdx, curScoped, hasClick), t.suffix);
              case Pick p:
                return Pick([for (final (w, v) in p.runs) (w, walkBody(v, ren, activeIdx, curScoped, hasClick))], p.tokens);
              case Cond c:
                var nextTest = c.test;
                if (disOwner != null && openExpr != null) {
                  nextTest = nextTest.replaceAllMapped(RegExp(r"context\.isOn\('([^']*)'\)"), (m) {
                    final cl = classifyMapKey(m[1]!, disOwner, null, ren, null);
                    if (cl.kind == 'bad') {
                      failed = true;
                      return m[0]!;
                    }
                    if (cl.kind != 'dis') return m[0]!;
                    if (defName != parentDef.name) {
                      failed = true;
                      return m[0]!;
                    }
                    final base = cl.isNeg ? '!$fieldName' : fieldName;
                    return cl.dark ? '($darkScheme && $base)' : base;
                  });
                }
                return c.withParts(
                  nextTest,
                  walkBody(c.item, ren, activeIdx, curScoped, hasClick),
                  disjointTags: c.disjointTags,
                  emitterOwned: c.emitterOwned,
                );
              case ForX f:
                return f.withParts(
                  f.data == null ? null : walkBody(f.data!, ren, activeIdx, curScoped, hasClick),
                  walkBody(f.body, ren, activeIdx, curScoped, hasClick),
                );
              case RecordX r:
                return RecordX([for (final (k, v) in r.fields) (k, walkBody(v, ren, activeIdx, curScoped, hasClick))]);
              default:
                return x;
            }
          }

          walkBody = (x, ren, activeIdx, curScoped, hasClick) =>
              fuel.step(x, () => walkBodyNode(x, ren, activeIdx, curScoped, hasClick));

          return walkBody(root, const {}, allIdx, startScoped, startHasClick);
        }

        stagedBodies[defName] = rewriteDef(def.body, initialScoped, false);
      }

      if (failed || fuel.spent) return false;

      // Also drop `id:` on any `validScoped` StateOwner in `anonymizeScopedKeys`
      // (and any other `validScoped` owner whose remaining reads inside its own
      // subtree can convert cleanly to `context.state`), so Pass 1/2 lowers it too!
      for (final scKey in anonymizeScopedKeys) {
        final info = validScoped[scKey]!;
        final ownerDefName = info.def.name;
        final ownerBody = stagedBodies[ownerDefName]!;
        // Verify no remaining `context.stateOf` inside `subNames` still references `info.localName` / `info.concrete`.
        var stillNamedRef = false;
        for (final sName in subNames) {
          final b = stagedBodies[sName]!;
          final alias = scopedAliasIn(sName, scKey);
          if (alias == null) continue;
          final checkTargets = {alias, ...info.concrete};
          final seenCheck = Set<X>.identity();
          void checkBody(X x) {
            if (stillNamedRef || !seenCheck.add(x)) return;
            switch (x) {
              case Ref r:
                checkBody(r.call ?? r.body);
              case Call c when c.name == 'StateOwner':
                for (final e in c.named.entries) {
                  if (e.key == 'id') continue;
                  checkBody(e.value);
                }
              case Call c when subNames.contains(c.name):
                final callee = defsByName[c.name]!;
                final fwdParams = <String>{};
                final calleeOwners = ownerToParentParam[c.name];
                for (final oe in callee.owners.entries) {
                  final matched = info.parentParam != null
                      ? (calleeOwners != null && calleeOwners[oe.key] == info.parentParam)
                      : oe.key == info.localName;
                  if (matched) fwdParams.add(oe.value);
                }
                c.pos.forEach(checkBody);
                for (final e in c.named.entries) {
                  if (!fwdParams.contains(e.key)) checkBody(e.value);
                }
              case Call c:
                c.pos.forEach(checkBody);
                c.named.values.forEach(checkBody);
              case Lit l:
                if (l.code.contains("'")) {
                  for (final m in RegExp(r"'([^'\\$]*)'").allMatches(l.code)) {
                    if (keyHitsSet(m[1]!, checkTargets)) {
                      stillNamedRef = true;
                      return;
                    }
                  }
                }
              case MapX m:
                if (m.keys.any((k) => keyHitsSet(k, checkTargets))) {
                  stillNamedRef = true;
                  return;
                }
                m.items.forEach(checkBody);
              case ListX l:
                l.items.forEach(checkBody);
              case Named nm:
                checkBody(nm.inner);
              case Fn f:
                checkBody(f.body);
              case Then t:
                checkBody(t.target);
              case Pick p:
                for (final (_, v) in p.runs) {
                  checkBody(v);
                }
              case Cond c:
                checkBody(c.item);
              case ForX f:
                if (f.data != null) checkBody(f.data!);
                checkBody(f.body);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  checkBody(v);
                }
              default:
            }
          }

          checkBody(b);
        }

        if (!stillNamedRef) {
          final dropMemo = Map<X, X>.identity();
          late final X Function(X x) dropId;
          X dropIdNode(X x) {
            if (dropMemo[x] case final hit?) return hit;
            switch (x) {
              case Ref r:
                if (r.call != null) return dropMemo[x] = r;
                final nb = dropId(r.body);
                return dropMemo[x] = (identical(nb, r.body) ? r : _withBody(r, nb));
              case Call c when c.name == 'StateOwner' && c.named['id'] != null && unquote(c.named['id']!) == info.localName:
                return Call(
                  'StateOwner',
                  named: {for (final e in c.named.entries) if (e.key != 'id') e.key: dropId(e.value)},
                  ctorConst: c.ctorConst,
                )..why = c.why;
              case Sel s:
                return Sel(s.attr, s.flag, dropId(s.on), dropId(s.off), renames: s.renames, otherOn: s.otherOn);
              case Call c:
                return c.rebuild(
                  pos: [for (final p in c.pos) dropId(p)],
                  named: {for (final e in c.named.entries) e.key: dropId(e.value)},
                );
              case ListX l:
                return l.rebuild([for (final i in l.items) dropId(i)]);
              case Named nm:
                return Named(nm.name, dropId(nm.inner));
              case Fn f:
                return Fn(f.params, dropId(f.body));
              case Then t:
                return Then(dropId(t.target), t.suffix);
              case Pick p:
                return Pick([for (final (w, v) in p.runs) (w, dropId(v))], p.tokens);
              case Cond c:
                return c.withItem(dropId(c.item));
              case ForX f:
                return f.withParts(f.data == null ? null : dropId(f.data!), dropId(f.body));
              case RecordX r:
                return RecordX([for (final (k, v) in r.fields) (k, dropId(v))]);
              default:
                return x;
            }
          }

          dropId = (x) => fuel.step(x, () => dropIdNode(x));

          stagedBodies[ownerDefName] = dropId(ownerBody);
        }
      }

      if (fuel.spent) return false;

      // Commit all staged def bodies, new params, subst sentinels, and parent disclosure slot!
      for (final defName in subNames) {
        final d = defName == parentDef.name ? parentDef : defsByName[defName]!;
        d.body = stagedBodies[defName]!;
        if (defName != parentDef.name) {
          if (openParamByDef[defName] case final op?) {
            d.params.add((op, 'bool'));
            d.subst[openSentinelByDef[defName]!] = Param(op);
          }
          if (toggleParamByDef[defName] case final tp?) {
            d.params.add((tp, 'VoidCallback'));
            d.subst[toggleSentinelByDef[defName]!] = Param(tp);
          }
        }
      }
      parentDef.localDisclosures.add(_LocalDisclosureSlot(fieldName, initExpr!, isLate: initIsLate));

      if (pendingRootRef != null) {
        pendingRootRef.call = Call(parentDef.name);
        _defs.add(parentDef);
        defsByName[parentDef.name] = parentDef;
      }

      // Clean consumed entries from `_motion`.
      for (final elemId in _motion.keys.toList()) {
        final elName = _so(elemId);
        final table = _motion[elemId]!;
        table.removeWhere((rawK, _) {
          final sk = _sk(rawK);
          if (consumedMotionEntries.contains((elName, sk))) return true;
          return keyHitsSet(sk, concreteTargets);
        });
        if (table.isEmpty) _motion.remove(elemId);
      }

      // Prune now-unused `owners` params bottom-up across `subNames` and trim `_DataDecl` records!
      final topo = <String>[];
      final topoSeen = <String>{};
      void topoVisit(String name) {
        if (!topoSeen.add(name)) return;
        for (final callee in calleesOf[name] ?? const <String>{}) {
          if (subNames.contains(callee)) topoVisit(callee);
        }
        topo.add(name);
      }

      topoVisit(parentDef.name);

      final droppedDataFields = <String, Set<String>>{};
      for (final name in topo) {
        final d = name == parentDef.name ? parentDef : defsByName[name]!;
        if (d.owners.isEmpty) continue;
        // Collect all canonical owner names still mentioned in `d.body`.
        final liveOwners = <String>{};
        final liveNodes = Set<X>.identity();
        final liveParams = <String>{};
        final seenLive = Set<X>.identity();
        void scanLive(X x, Map<String, String> ren) {
          liveNodes.add(x);
          if (ren.isEmpty && !seenLive.add(x)) return;
          if (x is Param) liveParams.add(x.name);
          switch (x) {
            case Ref r:
              scanLive(r.call ?? r.body, ren);
            case Sel s:
              scanLive(s.flag, ren);
              scanLive(s.on, pushRenames(ren, s, true));
              scanLive(s.off, pushRenames(ren, s, false));
            case Tok t:
              scanLive(t.value, ren);
            case Lit l:
              if (l.code.contains("'")) {
                for (final m in RegExp(r"'([^'\\$]*)'").allMatches(l.code)) {
                  final body = m[1]!;
                  liveOwners.add(ren[body] ?? body);
                  for (final part in body.split(' ')) {
                    if (ownerOf(part) case (final oname, _)) liveOwners.add(ren[oname] ?? oname);
                  }
                }
              }
            case MapX m:
              for (final k in m.keys) {
                for (final part in k.split(' ')) {
                  if (ownerOf(part) case (final oname, _)) liveOwners.add(ren[oname] ?? oname);
                }
              }
              for (final i in m.items) {
                scanLive(i, ren);
              }
            case Call c:
              for (final p in c.pos) {
                scanLive(p, ren);
              }
              for (final v in c.named.values) {
                scanLive(v, ren);
              }
            case ListX l:
              for (final i in l.items) {
                scanLive(i, ren);
              }
            case Named nm:
              scanLive(nm.inner, ren);
            case Fn f:
              scanLive(f.body, ren);
            case Then t:
              scanLive(t.target, ren);
            case Pick p:
              for (final (_, v) in p.runs) {
                scanLive(v, ren);
              }
            case Cond c:
              for (final m in RegExp(r"context\.isOn\('([^']*)'\)").allMatches(c.test)) {
                for (final part in m[1]!.split(' ')) {
                  if (ownerOf(part) case (final oname, _)) liveOwners.add(ren[oname] ?? oname);
                }
              }
              scanLive(c.item, ren);
            case ForX f:
              if (f.data != null) scanLive(f.data!, ren);
              scanLive(f.body, ren);
            case RecordX r:
              for (final (_, v) in r.fields) {
                scanLive(v, ren);
              }
            default:
          }
        }

        scanLive(d.body, const {});
        final deadOwnerKeys = [for (final k in d.owners.keys) if (!liveOwners.contains(k)) k];
        if (deadOwnerKeys.isEmpty) continue;
        final deadParams = <String>{};
        for (final k in deadOwnerKeys) {
          final pn = d.owners.remove(k)!;
          // Only drop param if no other live owner key maps to it AND no live subst/Param uses it.
          final stillMapped = d.owners.values.contains(pn) ||
              liveParams.contains(pn) ||
              d.subst.entries.any(
                (e) =>
                    liveNodes.contains(e.key) &&
                    e.value is Param &&
                    ((e.value as Param).name == pn || (e.value as Param).name.startsWith('$pn.')),
              );
          if (!stillMapped) deadParams.add(pn);
        }
        if (deadParams.isEmpty) continue;
        d.params.removeWhere((p) => deadParams.contains(p.$1));

        (String, List<X>)? pruneRecordList(String elemType, List<X> items, Set<String> drop) {
          if (!elemType.startsWith('({') || !elemType.endsWith('})')) return null;
          if (!items.every((it) => it is RecordX)) return null;
          final inner = elemType.substring(2, elemType.length - 2);
          final parts = <String>[];
          var depth = 0;
          var start = 0;
          for (var i = 0; i < inner.length; i++) {
            final ch = inner[i];
            if (ch == '<' || ch == '(' || ch == '{') depth++;
            if (ch == '>' || ch == ')' || ch == '}') depth--;
            if (ch == ',' && depth == 0) {
              final seg = inner.substring(start, i).trim();
              if (seg.isNotEmpty) parts.add(seg);
              start = i + 1;
            }
          }
          final tail = inner.substring(start).trim();
          if (tail.isNotEmpty) parts.add(tail);
          final keptParts = [
            for (final seg in parts)
              if (!drop.contains(seg.split(RegExp(r'\s+')).last)) seg,
          ];
          if (keptParts.isEmpty || keptParts.length == parts.length) return null;
          final nextItems = <X>[
            for (final item in items)
              RecordX([for (final (k, v) in (item as RecordX).fields) if (!drop.contains(k)) (k, v)]),
          ];
          return ('({${keptParts.join(', ')}})', nextItems);
        }

        // Remove `deadParams` from every `Call(d.name, ...)` across `_tree` and `_defs`.
        final droppedDataLists = <String>{};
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

        final stripMemo = Map<X, X>.identity();
        X stripCalls(X x, ForX? curLoop, Set<String>? inlineDrop) {
          if (curLoop == null) {
            final hit = stripMemo[x];
            if (hit != null) return hit;
          }
          switch (x) {
            case Ref r:
              if (r.call != null) {
                final nc = stripCalls(r.call!, curLoop, inlineDrop);
                if (!identical(nc, r.call) && nc is Call) r.call = nc;
                return curLoop == null ? (stripMemo[x] = r) : r;
              }
              final nb = stripCalls(r.body, curLoop, inlineDrop);
              final res = identical(nb, r.body) ? r : _withBody(r, nb);
              return curLoop == null ? (stripMemo[x] = res) : res;
            case ForX f:
              final childDrop = <String>{};
              final nextBody = stripCalls(f.body, f, childDrop);
              X? nextData = f.data == null ? null : stripCalls(f.data!, curLoop, inlineDrop);
              if (f.count == null && f.countExpr == null && !usesBinder(nextBody, f.binder)) {
                if (nextData is TypedListX) {
                  return ForX.repeat(nextData.items.length, nextBody);
                }
                if (nextData is Lit) {
                  final dd = dataByName[nextData.code];
                  if (dd != null) {
                    droppedDataLists.add(dd.name);
                    return ForX.repeat(dd.items.length, nextBody);
                  }
                }
              }
              if (childDrop.isNotEmpty && nextData is TypedListX && nextData.items.every((it) => it is RecordX)) {
                final pruned = pruneRecordList(nextData.elementType, nextData.items, childDrop);
                if (pruned != null) nextData = TypedListX(pruned.$1, pruned.$2);
              }
              return f.withParts(nextData, nextBody);
            case Sel s:
              return Sel(
                s.attr,
                s.flag,
                stripCalls(s.on, curLoop, inlineDrop),
                stripCalls(s.off, curLoop, inlineDrop),
                renames: s.renames,
                otherOn: s.otherOn,
              );
            case Call c when c.name == d.name:
              final nextNamed = <String, X>{};
              for (final e in c.named.entries) {
                if (deadParams.contains(e.key)) {
                  if (curLoop != null) {
                    if (binderField(e.value, curLoop.binder) case final fld?) {
                      if (curLoop.data is Lit) {
                        droppedDataFields.putIfAbsent((curLoop.data! as Lit).code, () => {}).add(fld);
                      } else if (curLoop.data is TypedListX) {
                        inlineDrop?.add(fld);
                      }
                    }
                  }
                  continue;
                }
                nextNamed[e.key] = stripCalls(e.value, curLoop, inlineDrop);
              }
              return c.rebuild(
                pos: [for (final p in c.pos) stripCalls(p, curLoop, inlineDrop)],
                named: nextNamed,
              );
            case Call c:
              return c.rebuild(
                pos: [for (final p in c.pos) stripCalls(p, curLoop, inlineDrop)],
                named: {for (final e in c.named.entries) e.key: stripCalls(e.value, curLoop, inlineDrop)},
              );
            case ListX l:
              return l.rebuild([for (final i in l.items) stripCalls(i, curLoop, inlineDrop)]);
            case Named nm:
              return Named(nm.name, stripCalls(nm.inner, curLoop, inlineDrop));
            case Fn f:
              return Fn(f.params, stripCalls(f.body, curLoop, inlineDrop));
            case Then t:
              return Then(stripCalls(t.target, curLoop, inlineDrop), t.suffix);
            case Pick p:
              return Pick([for (final (w, v) in p.runs) (w, stripCalls(v, curLoop, inlineDrop))], p.tokens);
            case Cond c:
              return c.withItem(stripCalls(c.item, curLoop, inlineDrop));
            case RecordX r:
              return RecordX([for (final (k, v) in r.fields) (k, stripCalls(v, curLoop, inlineDrop))]);
            default:
              return x;
          }
        }

        if (_tree != null) _tree = stripCalls(_tree!, null, null);
        for (final other in _defs) {
          other.body = stripCalls(other.body, null, null);
        }
        if (droppedDataLists.isNotEmpty) {
          final stillUsed = <String>{};
          void collectUsed(X x) {
            switch (x) {
              case Lit l when droppedDataLists.contains(l.code):
                stillUsed.add(l.code);
              case Ref r:
                collectUsed(r.call ?? r.body);
              case Sel s:
                collectUsed(s.flag);
                collectUsed(s.on);
                collectUsed(s.off);
              case Call c:
                for (final p in c.pos) {
                  collectUsed(p);
                }
                for (final v in c.named.values) {
                  collectUsed(v);
                }
              case ListX l:
                for (final i in l.items) {
                  collectUsed(i);
                }
              case Named nm:
                collectUsed(nm.inner);
              case Fn fn:
                collectUsed(fn.body);
              case Then t:
                collectUsed(t.target);
              case Pick p:
                for (final (_, v) in p.runs) {
                  collectUsed(v);
                }
              case Cond c:
                collectUsed(c.item);
              case ForX fx:
                if (fx.data != null) collectUsed(fx.data!);
                collectUsed(fx.body);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  collectUsed(v);
                }
              case Lit _ || Param _ || Tap _ || Tok _:
                break;
            }
          }

          if (_tree != null) collectUsed(_tree!);
          for (final other in _defs) {
            collectUsed(other.body);
          }
          _dataDecls.removeWhere((dd) => droppedDataLists.contains(dd.name) && !stillUsed.contains(dd.name));
        }
      }

      // Prune now-unused fields from `_DataDecl` named record lists!
      for (final e in droppedDataFields.entries) {
        final dd = dataByName[e.key];
        if (dd == null || (dataUsers[dd.name] ?? 0) != 1) continue;
        if (!dd.elementType.startsWith('({') || !dd.elementType.endsWith('})')) continue;
        if (!dd.items.every((it) => it is RecordX)) continue;
        final drop = e.value;
        // Parse `({Type1 f1, Type2 f2, ...})` fields safely (preserving nested generics).
        final inner = dd.elementType.substring(2, dd.elementType.length - 2);
        final parts = <String>[];
        var depth = 0;
        var start = 0;
        for (var i = 0; i < inner.length; i++) {
          final ch = inner[i];
          if (ch == '<' || ch == '(' || ch == '{') depth++;
          if (ch == '>' || ch == ')' || ch == '}') depth--;
          if (ch == ',' && depth == 0) {
            final seg = inner.substring(start, i).trim();
            if (seg.isNotEmpty) parts.add(seg);
            start = i + 1;
          }
        }
        final tail = inner.substring(start).trim();
        if (tail.isNotEmpty) parts.add(tail);

        final keptParts = [
          for (final seg in parts)
            if (!drop.contains(seg.split(RegExp(r'\s+')).last)) seg,
        ];
        if (keptParts.isEmpty || keptParts.length == parts.length) continue;
        dd.elementType = '({${keptParts.join(', ')}})';
        for (var i = 0; i < dd.items.length; i++) {
          final rec = dd.items[i] as RecordX;
          dd.items[i] = RecordX([for (final (k, v) in rec.fields) if (!drop.contains(k)) (k, v)]);
        }
      }

      return true;
    }

    var anyChanged = false;

    // Form 1: Parameterized folded disclosures (`parentDef.owners` entries).
    for (final d in _defs.toList()) {
      if (d.owners.isEmpty) continue;
      final subNames = exclusiveSubgraph(d.name);
      final inst = resolveParentInstances(d);
      if (inst == null) continue;
      for (final oe in d.owners.entries.toList()) {
        if (!d.owners.containsKey(oe.key)) continue;
        if (tryLowerDisclosure(
          parentDef: d,
          subNames: subNames,
          templateOwner: oe.key,
          parentIdParam: oe.value,
          ownerInst: inst.owners,
          boolInst: inst.bools,
        )) {
          anyChanged = true;
        }
      }
    }

    // Form 2: Unparameterized / constant disclosures (inside a single-use `_Def`
    // or a self-contained root `Ref`).
    final constCandidates = <String>{};
    void findConstToggles(X root) {
      final seen = Set<X>.identity();
      void walk(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            walk(r.call ?? r.body);
          case Call c when c.name == 'StateToggle' && c.named['group'] == null && c.named['onChanged'] == null:
            if (c.named['toggle'] case final t? when t is Lit) {
              if (parseToggleLit(t, const {}) case final parsed?) {
                if (!blocked.contains(parsed.owner) &&
                    !stateOwnerIds.contains(parsed.owner) &&
                    !imperativeIds.contains(parsed.owner)) {
                  constCandidates.add(parsed.owner);
                }
              }
            }
            for (final v in c.named.values) {
              walk(v);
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

    if (_tree != null) findConstToggles(_tree!);
    for (final d in _defs) {
      findConstToggles(d.body);
    }

    for (final cand in constCandidates) {
      if (_defs.any((d) => d.owners.containsKey(cand))) continue;
      final targetSet = {cand};
      final inTree = _tree != null && referencesAny(_tree!, targetSet);
      final hitDefs = [for (final d in _defs) if (referencesAny(d.body, targetSet)) d];
      if (!inTree && hitDefs.isNotEmpty) {
        // Find a unique root def in `hitDefs` whose exclusive subgraph covers all `hitDefs`
        // and which is called at most once outside loops.
        _Def? rootDef;
        Set<String>? rootSub;
        for (final candDef in hitDefs) {
          final sub = exclusiveSubgraph(candDef.name);
          if (hitDefs.every((h) => sub.contains(h.name))) {
            final sites = callSites[candDef.name] ?? const [];
            if (sites.length == 1 && sites.single.loop == null) {
              rootDef = candDef;
              rootSub = sub;
              break;
            }
          }
        }
        if (rootDef != null && rootSub != null) {
          if (tryLowerDisclosure(
            parentDef: rootDef,
            subNames: rootSub,
            templateOwner: cand,
            parentIdParam: null,
            ownerInst: const [{}],
            boolInst: const [{}],
          )) {
            anyChanged = true;
          }
        }
      } else if (inTree && hitDefs.isEmpty && _tree != null) {
        // Lives solely inside `_tree`: find tightest self-contained extractable root `Ref`.
        var totalHits = 0;
        bool hitsKey(String key) => keyHitsSet(key, targetSet);
        bool hitsCode(String code) =>
            code.contains("'") && RegExp(r"'([^'\\$]*)'").allMatches(code).any((m) => hitsKey(m[1]!));

        int countHits(X x) {
          switch (x) {
            case Ref r:
              return countHits(r.call ?? r.body);
            case Lit l:
              return hitsCode(l.code) ? 1 : 0;
            case MapX m:
              return (m.keys.any(hitsKey) ? 1 : 0) + m.items.fold(0, (a, b) => a + countHits(b));
            case Call c:
              return c.pos.fold(0, (a, b) => a + countHits(b)) + c.named.values.fold(0, (a, b) => a + countHits(b));
            case ListX l:
              return l.items.fold(0, (a, b) => a + countHits(b));
            case Named nm:
              return countHits(nm.inner);
            case Fn f:
              return countHits(f.body);
            case Then t:
              return (hitsCode(t.suffix) ? 1 : 0) + countHits(t.target);
            case Pick p:
              return p.runs.fold(0, (a, b) => a + countHits(b.$2));
            case Cond c:
              return (hitsCode(c.test) ? 1 : 0) + countHits(c.item);
            case ForX f:
              return (f.data == null ? 0 : countHits(f.data!)) + countHits(f.body);
            case RecordX r:
              return r.fields.fold(0, (a, b) => a + countHits(b.$2));
            default:
              return 0;
          }
        }

        totalHits = countHits(_tree!);
        if (totalHits == 0) continue;

        bool isSelfContained(X body) {
          var safe = true;
          final seenS = Set<X>.identity();
          void check(X x, bool inOwner) {
            if (!safe || !seenS.add(x)) return;
            switch (x) {
              case Ref r:
                check(r.call ?? r.body, inOwner);
              case Param _:
                safe = false;
              case Lit l:
                if (RegExp(r'\b(box|onRequest)\b').hasMatch(l.code)) safe = false;
              case Call c when c.name == 'StateOwner':
                for (final e in c.named.entries) {
                  if (e.key == 'child') {
                    check(e.value, true);
                  } else if (e.key == 'builder' && e.value is Fn) {
                    check((e.value as Fn).body, true);
                  } else {
                    check(e.value, inOwner);
                  }
                }
              case Call c when c.name == 'context.state':
                if (!inOwner) {
                  safe = false;
                  return;
                }
                for (final p in c.pos) {
                  check(p, inOwner);
                }
                for (final v in c.named.values) {
                  check(v, inOwner);
                }
              case Call c:
                for (final p in c.pos) {
                  check(p, inOwner);
                }
                for (final v in c.named.values) {
                  check(v, inOwner);
                }
              case MapX m:
                for (final i in m.items) {
                  check(i, inOwner);
                }
              case ListX l:
                for (final i in l.items) {
                  check(i, inOwner);
                }
              case Named nm:
                check(nm.inner, inOwner);
              case Fn f:
                check(f.body, inOwner);
              case Then t:
                if (RegExp(r'\b(box|onRequest)\b').hasMatch(t.suffix)) safe = false;
                check(t.target, inOwner);
              case Pick p:
                for (final (_, v) in p.runs) {
                  check(v, inOwner);
                }
              case Cond c:
                if (RegExp(r'\b(box|onRequest)\b').hasMatch(c.test)) safe = false;
                check(c.item, inOwner);
              case ForX f:
                if (f.data != null) check(f.data!, inOwner);
                check(f.body, inOwner);
              case RecordX r:
                for (final (_, v) in r.fields) {
                  check(v, inOwner);
                }
              default:
            }
          }

          check(body, false);
          return safe;
        }

        Ref? bestRef;
        int findBest(X x, bool inRestricted) {
          switch (x) {
            case Ref r:
              if (r.call != null) return findBest(r.call!, inRestricted);
              final hits = findBest(r.body, inRestricted);
              if (!inRestricted && hits == totalHits && bestRef == null && r.extractable && isSelfContained(r.body)) {
                bestRef = r;
              }
              return hits;
            case Lit l:
              return hitsCode(l.code) ? 1 : 0;
            case MapX m:
              return (m.keys.any(hitsKey) ? 1 : 0) + m.items.fold(0, (a, b) => a + findBest(b, inRestricted));
            case Call c:
              return c.pos.fold(0, (a, b) => a + findBest(b, inRestricted)) +
                  c.named.values.fold(0, (a, b) => a + findBest(b, inRestricted));
            case ListX l:
              return l.items.fold(0, (a, b) => a + findBest(b, inRestricted));
            case Named nm:
              return findBest(nm.inner, inRestricted);
            case Fn f:
              final okFn = f.params.isEmpty || f.params == '_' || f.params == 'context';
              return findBest(f.body, inRestricted || !okFn);
            case Then t:
              return (hitsCode(t.suffix) ? 1 : 0) + findBest(t.target, inRestricted);
            case Pick p:
              return p.runs.fold(0, (a, b) => a + findBest(b.$2, inRestricted));
            case Cond c:
              return (hitsCode(c.test) ? 1 : 0) + findBest(c.item, inRestricted);
            case ForX f:
              return (f.data == null ? 0 : findBest(f.data!, inRestricted)) + findBest(f.body, true);
            case RecordX r:
              return r.fields.fold(0, (a, b) => a + findBest(b.$2, inRestricted));
            default:
              return 0;
          }
        }

        findBest(_tree!, false);
        if (bestRef == null) continue;
        final raw = (bestRef!.name ?? bestRef!.hint).replaceAll(RegExp(r'[^A-Za-z0-9]+'), ' ').trim();
        final words = raw.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
        final pascal = words.isEmpty
            ? 'Disclosure'
            : [for (final w in words) w[0].toUpperCase() + w.substring(1)].join().replaceFirst(RegExp(r'\d+$'), '');
        final baseName = '_${pascal.isEmpty ? 'Disclosure' : pascal}';
        final takenNames = _libraryReservedNames();
        var defName = baseName;
        for (var s = 1; takenNames.contains(defName) || tokens.isTaken(defName); s++) {
          defName = '$baseName${Emitter._alphaSuffix(s)}';
        }
        final synthDef = _Def(
          defName,
          const [],
          bestRef!.body,
          Map<X, X>.identity(),
          Set<X>.identity(),
          sources: [if (_refNode[bestRef] case final node?) node],
        );
        if (tryLowerDisclosure(
          parentDef: synthDef,
          subNames: {defName},
          templateOwner: cand,
          parentIdParam: null,
          ownerInst: const [{}],
          boolInst: const [{}],
          pendingRootRef: bestRef,
        )) {
          anyChanged = true;
        }
      }
    }

    return anyChanged;
  }
}
