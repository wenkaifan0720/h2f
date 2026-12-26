part of '../emitter.dart';

class _LoweringCache {
  _LoweringCache(this.owners, Emitter emitter)
    : ownerNames = emitter._ownerNames,
      toggles = emitter._toggles,
      fragmentTargets = emitter._fragmentTargets,
      labelForIds = emitter._labelForIds {
    final animated = <String>{};
    void lengths(Map<String, String> style, Set<String> into) {
      for (final e in style.entries) {
        if (e.value.contains('ch')) into.add(e.key);
      }
    }

    for (final frames in emitter.page.keyframes.values) {
      for (final frame in frames) {
        lengths(frame.style, animated);
      }
    }
    for (final n in emitter._elements) {
      final keys = {...animated};
      lengths(n.style, keys);
      for (final diff in n.states.values) {
        lengths(diff.style, keys);
      }
      for (final band in n.ranges) {
        lengths(band.style, keys);
        for (final diff in band.states.values) {
          lengths(diff.style, keys);
        }
      }
      if (keys.isNotEmpty) (chProperties[n.id] ??= {}).addAll(keys);
    }
  }

  // Only these declarations can need font-dependent ch resolution in a
  // projection. The resolved length still comes from the projected element.
  final chProperties = <String?, Set<String>>{};

  final Map<String, Set<String>> owners;
  final Map<String, String> ownerNames;
  final Map<String, List<({String key, String? group, String action, bool emitOnChanged})>> toggles;
  final Set<String> fragmentTargets;
  final Set<String> labelForIds;
  final bands = <double, _BoxCache>{};
  final forceFlexLineIds = <String>{};
  final forceTracksIds = <String>{};
  final forceTableBoxIds = <String>{};
  final ids = Expando<int>();
  final shapes = <String, int>{};
  final inputIds = Expando<int>();
  final inputShapes = <String, int>{};
  final merges = Expando<(List<X?>, X)>();
  final outerIds = Expando<Set<String>>();
  final fitted = Expando<X>();
  final palette = <String, List<(String, List<String>)>>{};
  final depths = Expando<(int, Ref?)>();
}

typedef _BoxKey = (String, Object, bool, String, bool);

/// Boxes in one reference projection of the page. Widths and variants compare
/// their resolved inputs, including overlays on pseudo-elements, to this one.
class _BoxCache {
  final boxes = <_BoxKey, _SavedBox>{};
  final boxEntriesById = <String, List<_SavedBox>>{};
  final log = <Tok>[];
  final placements = <String>[];
  final flexLineLog = <String>[];
  final plainFlexLog = <String>[];
  final tracksLog = <String>[];
  final plainGridLog = <String>[];
  final tableBoxLog = <String>[];
  final plainTableLog = <String>[];
  late final Emitter reference;
  X? rootTree;
  Map<X, List<X>>? _parentMap;
  final unsafe = <String>{};
  final bandSensitive = <String>{};
  final hasFixedDescendant = <String>{};
  final flexShadowRisk = <Node>{};
  final absContainer = Map<Node, Node>.identity();
  bool indexed = true;

  void recordBoxEntry(String id, _SavedBox saved) {
    if (saved.boxCtx != null) {
      (boxEntriesById[id] ??= []).add(saved);
    }
  }

  Map<X, List<X>> get parentMap => _parentMap ??= _buildParentMap(rootTree!);

  static Map<X, List<X>> _buildParentMap(X root) {
    final parents = Map<X, List<X>>.identity();
    final seen = Set<X>.identity();
    void visit(X x) {
      if (!seen.add(x)) return;
      void edge(X child) {
        (parents[child] ??= []).add(x);
        visit(child);
      }

      if (x is Ref) {
        edge(x.body);
      } else {
        x.visitChildren(edge);
      }
    }

    visit(root);
    return parents;
  }

  X patchTree(Map<X, X> replacements) {
    final root = rootTree!;
    if (replacements.isEmpty) return root;
    final pmap = parentMap;
    final onPath = Set<X>.identity();
    final stack = <X>[...replacements.keys];
    while (stack.isNotEmpty) {
      final cur = stack.removeLast();
      if (!onPath.add(cur)) continue;
      if (pmap[cur] case final ps?) stack.addAll(ps);
    }
    final memo = Map<X, X>.identity();
    X walk(X x) {
      if (replacements[x] case final rep?) return rep;
      if (!onPath.contains(x)) return x;
      return memo[x] ??= _mapChildren(x, walk);
    }

    return walk(root);
  }

  static const _localTextVisualProps = {
    'color',
    'visibility',
    'text-decoration-color',
    '-webkit-text-fill-color',
    '-webkit-text-stroke-color',
  };

  static const _localExtraVisualProps = {
    'color',
    'visibility',
    'text-decoration-color',
    'text-decoration-line',
    'text-decoration-style',
    'text-decoration-thickness',
    'text-underline-offset',
    'fill',
    'stroke',
  };

  static bool _textDiffLocalVisual(Map<String, String>? a, Map<String, String>? b) {
    if (_mapsEqual(a, b)) return true;
    final ma = a ?? const <String, String>{};
    final mb = b ?? const <String, String>{};
    for (final e in ma.entries) {
      if (mb[e.key] != e.value && !_localTextVisualProps.contains(e.key)) return false;
    }
    for (final k in mb.keys) {
      if (!ma.containsKey(k) && !_localTextVisualProps.contains(k)) return false;
    }
    return true;
  }

  /// Returns the node to locally re-lower when [old] → [next] can be patched
  /// without rebuilding the full band tree, along with whether [old]'s own
  /// descendants must be marked dirty (e.g. when `transform` changes `canSnap`).
  ({Node target, bool dirtyDescendants})? localPatchTarget(Node old, Node next) {
    final id = old.id;
    if (!indexed || id == null || unsafe.contains(id) || reference._hasFloats) return null;
    if (old.tag == 'html' ||
        old.tag == 'body' ||
        identical(old, _canvasLayers[reference]) ||
        identical(old, _canvasSuppressedColor[reference]) ||
        old.hasSlot ||
        old.hasRepeat) {
      return null;
    }
    if (old.parent?.tag == 'body' &&
        (old['background-image'] != next['background-image'] ||
            old['background-attachment'] != next['background-attachment'] ||
            old['background-color'] != next['background-color'] ||
            (old['background-attachment'] ?? '').contains('fixed') ||
            (next['background-attachment'] ?? '').contains('fixed'))) {
      return null;
    }
    if (!_mapsEqual(old.placeholder?.style, next.placeholder?.style) ||
        !_mapsEqual(old.placeholder?.text, next.placeholder?.text)) {
      return null;
    }
    if (old.control != next.control || old.parts != next.parts) return null;
    if (!_mapsEqual(old.vars, next.vars) || !_mapsEqual(old.attrs, next.attrs)) return null;
    if (old.svg != next.svg && old.tag != 'svg') return null;
    if (!_textDiffLocalVisual(old.text, next.text)) return null;
    for (Node? p = old; p != null; p = p.parent) {
      if (p['border-collapse'] == 'collapse' || p.tag == 'tr' || p.tag == 'table') return null;
    }

    // Check if an ancestor flex container could alter shadow/stacking lifting.
    Node? enclosingFlex;
    for (var p = old.parent; p != null; p = p.parent) {
      if (reference._isFlexBox(p)) {
        enclosingFlex = p;
        break;
      }
      if (p.elementKids.length != 1) break;
    }
    final inRiskyFlex = enclosingFlex != null && flexShadowRisk.contains(enclosingFlex);
    bool flexLiftTriggers(Node node) {
      if (enclosingFlex == null) return false;
      final row = !(enclosingFlex['flex-direction'] ?? 'row').startsWith('column');
      final gap = reference._gap(enclosingFlex[row ? 'column-gap' : 'row-gap']);
      final lateCandidate = reference._isPositioned(node) || reference._stacks(node);
      if (!lateCandidate) return false;
      return reference._drawsShadow(node['box-shadow'], inset: false) &&
          (reference.options.referenceOnly || reference._shadowReach(node['box-shadow'], row: row) > gap + 2.0);
    }

    final triggersLift = inRiskyFlex || flexLiftTriggers(old) || flexLiftTriggers(next);
    final canPromoteToFlex =
        triggersLift &&
        enclosingFlex != null &&
        enclosingFlex.id != null &&
        enclosingFlex.tag != 'html' &&
        enclosingFlex.tag != 'body' &&
        !unsafe.contains(enclosingFlex.id) &&
        enclosingFlex.elementKids.length >= 2;
    final isAbs = reference._isAbs(old);
    final absCb = isAbs && old['position'] == 'absolute' ? absContainer[old] : null;
    final canPromoteToCb =
        absCb != null &&
        absCb != reference.page.root &&
        absCb.id != null &&
        absCb.tag != 'html' &&
        absCb.tag != 'body' &&
        !unsafe.contains(absCb.id);
    final oldBg = reference._backgroundTransform(old);
    final nextBg = reference._backgroundTransform(next);
    final bgBeforeScaleChanged = oldBg.beforeScale != nextBg.beforeScale;
    final allowOpacityBase = !hasFixedDescendant.contains(id);
    // Under referenceOnly, a parent's ClipRRect checks child.beforeScale;
    // outside referenceOnly, beforeScale is unused and canSnap only affects
    // `old` itself (matching `dirty()`).
    final allowTransformBg = !reference.options.referenceOnly || !bgBeforeScaleChanged;
    var needsFlexPromote = false;
    var needsAbsPromote = false;
    var dirtyDescendants = false;

    bool propOk(String k, String? v1, String? v2) {
      if (v1 == v2) return true;
      if ((v1 != null && v1.contains('ch')) || (v2 != null && v2.contains('ch'))) return false;
      if (k == 'box-shadow') {
        if (!triggersLift) return true;
        if (canPromoteToFlex) {
          needsFlexPromote = true;
          return true;
        }
        return false;
      }
      if (k == 'opacity') {
        if (!allowOpacityBase) return false;
        if (!triggersLift) return true;
        if (canPromoteToFlex) {
          needsFlexPromote = true;
          return true;
        }
        return false;
      }
      if (k == 'transform' || k == 'translate' || k == 'scale' || k == 'rotate') {
        if (hasFixedDescendant.contains(id) || !allowTransformBg) return false;
        if (bgBeforeScaleChanged) dirtyDescendants = true;
        if (isAbs) {
          if (canPromoteToCb) {
            needsAbsPromote = true;
            return true;
          }
          return false;
        }
        if (!triggersLift) return true;
        if (canPromoteToFlex) {
          needsFlexPromote = true;
          return true;
        }
        return false;
      }
      return _paintOnlyProperties.contains(k) || _localExtraVisualProps.contains(k);
    }

    for (final e in old.style.entries) {
      if (!propOk(e.key, e.value, next.style[e.key])) return null;
    }
    for (final e in next.style.entries) {
      if (!old.style.containsKey(e.key) && !propOk(e.key, null, e.value)) return null;
    }
    final target = needsAbsPromote ? absCb! : (needsFlexPromote ? enclosingFlex! : old);
    return (target: target, dirtyDescendants: dirtyDescendants);
  }

  void remember(Emitter emitter) {
    reference = emitter;
    for (final entry in emitter._absAt.entries) {
      for (final a in entry.value) {
        absContainer[a] = entry.key;
      }
    }
    final ids = <String>{};
    for (final n in emitter._elements) {
      final id = n.id;
      if (id == null || !ids.add(id)) indexed = false;
      // Data images allocate names in visitation order.
      if (n.id == null || (n.attrs['src'] ?? '').startsWith('data:')) {
        _ancestors(n, unsafe);
      }
      if (n['position'] == 'fixed') {
        _ancestors(n.parent, hasFixedDescendant);
      }
      if (emitter._isFlexBox(n)) {
        final row = !(n['flex-direction'] ?? 'row').startsWith('column');
        final gap = emitter._gap(n[row ? 'column-gap' : 'row-gap']);
        var risky = false;
        for (final k in n.elementKids) {
          final m1 = parseLen(k[row ? 'margin-left' : 'margin-top'])?.px ?? 0;
          final m2 = parseLen(k[row ? 'margin-right' : 'margin-bottom'])?.px ?? 0;
          if (m1 < 0 || m2 < 0) {
            risky = true;
            break;
          }
          if ((emitter._isPositioned(k) || emitter._stacks(k)) &&
              emitter._drawsShadow(k['box-shadow'], inset: false) &&
              (emitter.options.referenceOnly || emitter._shadowReach(k['box-shadow'], row: row) > gap + 2.0)) {
            risky = true;
            break;
          }
        }
        if (risky) flexShadowRisk.add(n);
      }
    }
  }

  static void _ancestors(Node? n, Set<String> into) {
    for (; n != null; n = n.parent) {
      if (n.id case final id?) into.add(id);
    }
  }

  static bool _mapsEqual(Map<String, String>? a, Map<String, String>? b) =>
      identical(a, b) || a != null && b != null && a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  static bool _sameRuns(Node a, Node b) {
    final ak = a.kids, bk = b.kids;
    if (identical(ak, bk)) return true;
    if (ak.length != bk.length) return false;
    for (var i = 0; i < ak.length; i++) {
      final x = ak[i], y = bk[i];
      if (x is Run && y is Run) {
        if (x.text != y.text) return false;
      } else if (x is Run || y is Run) {
        return false;
      }
    }
    return true;
  }

  static const _flowProperties = {'display', 'position', 'float', 'align-self', 'order', 'content'};
  static bool _changesFlow(Node a, Node b) => _flowProperties.any((p) => a[p] != b[p]);

  /// CSS properties that only affect how a box itself paints and never alter
  /// layout, inherited text, stacking contexts, or any descendant's lowered tree
  /// (excluding `html`/`body` canvas propagation and collapsed-border tables).
  static const _paintOnlyProperties = {
    'background-color',
    'background-image',
    'background-position-x',
    'background-position-y',
    'background-size',
    'background-repeat',
    'background-clip',
    'background-origin',
    'background-attachment',
    'border-top-color',
    'border-right-color',
    'border-bottom-color',
    'border-left-color',
    'border-top-left-radius',
    'border-top-right-radius',
    'border-bottom-right-radius',
    'border-bottom-left-radius',
    'box-shadow',
    'outline-color',
    'outline-width',
    'outline-style',
    'outline-offset',
    'cursor',
    'user-select',
    'caret-color',
    'accent-color',
    'transition-property',
    'transition-duration',
    'transition-timing-function',
    'transition-delay',
    'transition-behavior',
    'animation-name',
    'animation-duration',
    'animation-timing-function',
    'animation-delay',
    'animation-iteration-count',
    'animation-direction',
    'animation-fill-mode',
    'animation-play-state',
  };

  static bool _styleDiffPaintOnly(Map<String, String> a, Map<String, String> b, {bool allowTransform = false}) {
    for (final e in a.entries) {
      if (b[e.key] != e.value &&
          !_paintOnlyProperties.contains(e.key) &&
          !(allowTransform && e.key == 'transform')) {
        return false;
      }
    }
    for (final k in b.keys) {
      if (!a.containsKey(k) &&
          !_paintOnlyProperties.contains(k) &&
          !(allowTransform && k == 'transform')) {
        return false;
      }
    }
    return true;
  }

  Set<String> dirty(Emitter current, {Set<String>? hintIds}) {
    if (!indexed) return current._elements.map((n) => n.id).nonNulls.toSet();
    final dirty = {...unsafe};
    final roots = <Node>{};
    final widthChanged = reference.page.width != current.page.width;
    if (widthChanged) dirty.addAll(bandSensitive);
    void changed(Node n) {
      roots.add(n);
      _ancestors(n, dirty);
    }

    final Iterable<Node> scan = !widthChanged && hintIds != null
        ? [
            for (final id in hintIds)
              if (current._byId[id] case final n?) n,
          ]
        : current._elements;
    for (final n in scan) {
      final old = reference._byId[n.id];
      if (old == null || n.id == null) {
        changed(n);
        continue;
      }
      final ph = n.placeholder, oldPh = old.placeholder;
      // The source element can name a token via vars; existing projected
      // nodes may instead derive its name from the element and property.
      final sameMeta =
          _mapsEqual(n.vars, old.vars) &&
          _mapsEqual(n.attrs, old.attrs) &&
          _mapsEqual(n.text, old.text) &&
          n.svg == old.svg &&
          n.parts == old.parts &&
          n.control == old.control &&
          _sameRuns(n, old) &&
          _mapsEqual(ph?.style, oldPh?.style) &&
          _mapsEqual(ph?.text, oldPh?.text);
      if (sameMeta &&
          _mapsEqual(n.style, old.style) &&
          (!widthChanged ||
              ![n.style, n.text, ph?.style, ph?.text].nonNulls.any((m) => m.values.any(_widthSensitive)))) {
        continue;
      }
      // Pure paint-only diffs on non-canvas elements only invalidate the box
      // itself and its ancestors, never its unchanged descendant subtrees.
      final allowTransform =
          !hasFixedDescendant.contains(n.id) &&
          current._backgroundTransform(n).beforeScale == reference._backgroundTransform(old).beforeScale;
      if (!widthChanged &&
          sameMeta &&
          n.tag != 'html' &&
          n.tag != 'body' &&
          _styleDiffPaintOnly(n.style, old.style, allowTransform: allowTransform)) {
        _ancestors(n, dirty);
        for (Node? p = n; p != null; p = p.parent) {
          if (p['border-collapse'] == 'collapse' || reference._byId[p.id]?['border-collapse'] == 'collapse') {
            changed(p);
          }
        }
        continue;
      }
      changed(n);
      if (n.tag == 'details' && n.attrs['open'] != old.attrs['open']) {
        for (final k in n.elementKids) {
          changed(k);
        }
      }
      if (_changesFlow(n, old)) {
        // Out-of-flow boxes (`position: absolute|fixed`) changing `display`
        // (e.g. popovers, modals, dropdowns) never affect sibling flow layout;
        // only their containing block (and its ancestors) need re-lowering.
        if (current._isAbs(n) && reference._isAbs(old) && n['position'] == old['position']) {
          if (n['position'] == 'fixed') {
            // Or in the box it paints under the flow of ([_fixedHost]).
            _ancestors(n.parent, dirty);
          } else {
            var cb = n.parent;
            while (cb != null && cb != current.page.root && !current._isPositioned(cb)) {
              cb = cb.parent;
            }
            _ancestors(cb ?? current.page.root, dirty);
            if (n.parent != null) _ancestors(n.parent, dirty);
          }
        } else {
        // Siblings read the first/last in-flow child. Inline and contents
        // ancestors can in turn change their containing block's child list.
        var scope = n.parent;
        while (scope?.parent != null &&
            (scope!['display'] == 'contents' ||
                current._display(scope) != reference._display(reference._byId[scope.id]!))) {
          scope = scope.parent;
        }
        if (scope != null) {
          final oldScope = scope.id == null ? null : reference._byId[scope.id];
          final sd = current._display(scope);
          final sameScopeDisplay = oldScope != null && sd == reference._display(oldScope);
          final sameBaseline =
              (n['align-self'] ?? '') == (old['align-self'] ?? '') &&
              (n['justify-self'] ?? '') == (old['justify-self'] ?? '');
          if (sameScopeDisplay &&
              sameBaseline &&
              (sd == 'flex' || sd == 'inline-flex' || sd == 'grid' || sd == 'inline-grid')) {
            // In a flex or grid container, hiding/showing one item never
            // invalidates unrelated siblings' subtrees (only the container, its
            // ancestors, and any first in-flow item whose baseline may be asked).
            _ancestors(scope, dirty);
            final curFirst = current._inFlow(scope).whereType<Node>().firstOrNull;
            final oldFirst = reference._inFlow(oldScope).whereType<Node>().firstOrNull;
            if (curFirst != null) changed(curFirst);
            if (oldFirst != null && oldFirst.id != curFirst?.id) {
              if (current._byId[oldFirst.id] case final m?) changed(m);
            }
          } else if (sameScopeDisplay &&
              sameBaseline &&
              (sd == 'block' || sd == 'flow-root' || sd == 'list-item') &&
              (n['float'] ?? 'none') == 'none' &&
              (old['float'] ?? 'none') == 'none' &&
              !current._isAbs(n) &&
              !reference._isAbs(old) &&
              !scope.kids.any((k) => k is Run && k.text.trim().isNotEmpty) &&
              !scope.elementKids.any((k) => current._display(k).startsWith('inline'))) {
            // Block-only flow: only the container, first/last in-flow children,
            // and immediate adjacent siblings can change margin collapsing or
            // baseline queries.
            _ancestors(scope, dirty);
            final flow = current._inFlow(scope).whereType<Node>().toList();
            final oldFlow = reference._inFlow(oldScope).whereType<Node>().toList();
            if (flow.isNotEmpty) {
              changed(flow.first);
              changed(flow.last);
            }
            if (oldFlow.isNotEmpty) {
              if (current._byId[oldFlow.first.id] case final m?) changed(m);
              if (current._byId[oldFlow.last.id] case final m?) changed(m);
            }
            final idx = scope.elementKids.toList().indexOf(n);
            if (idx > 0) changed(scope.elementKids.elementAt(idx - 1));
            if (idx >= 0 && idx + 1 < scope.elementKids.length) {
              changed(scope.elementKids.elementAt(idx + 1));
            }
          } else {
            changed(scope);
          }
        }
        }
      }
      if ((current._hasFloats || reference._hasFloats) &&
          (_changesFlow(n, old) || current._ownContext(n) != reference._ownContext(old))) {
        changed(current.page.root);
      }
      for (Node? p = n; p != null; p = p.parent) {
        if (p['border-collapse'] == 'collapse' || reference._byId[p.id]?['border-collapse'] == 'collapse') changed(p);
      }
    }
    if (_canvasLayers[reference]?.id != _canvasLayers[current]?.id) {
      for (final id in [_canvasLayers[reference]?.id, _canvasLayers[current]?.id]) {
        if (current._byId[id] case final n?) changed(n);
      }
    }
    if (_canvasSuppressedColor[reference]?.id != _canvasSuppressedColor[current]?.id) {
      for (final id in [_canvasSuppressedColor[reference]?.id, _canvasSuppressedColor[current]?.id]) {
        if (current._byId[id] case final n?) changed(n);
      }
    }
    void descend(Node n) {
      if (n.id case final id?) dirty.add(id);
      for (final c in n.elementKids) {
        descend(c);
      }
    }

    for (final n in roots) {
      if (!roots.contains(n.parent)) descend(n);
    }
    return dirty;
  }

  static bool _widthSensitive(String value) => value.contains('%') || value.toLowerCase().contains('vw');
}

typedef _BoxSlotState = (int, double?, double?);
const _BoxSlotState _emptyBoxSlots = (0, null, null);

class _SavedBox {
  _SavedBox(
    this.tree,
    this.log,
    this.start,
    this.end,
    this.placed, {
    this.flexLineIds = const [],
    this.plainFlexIds = const [],
    this.tracksIds = const [],
    this.plainGridIds = const [],
    this.tableBoxIds = const [],
    this.plainTableIds = const [],
    this.boxCtx,
    this.boxFrame = false,
    this.boxNestedFlow = false,
    this.boxLifted = false,
    this.boxInParentLayout = false,
    this.boxTextBase,
    this.boxSlots = _emptyBoxSlots,
  });
  final List<String> placed;
  final List<String> flexLineIds;
  final List<String> plainFlexIds;
  final List<String> tracksIds;
  final List<String> plainGridIds;
  final List<String> tableBoxIds;
  final List<String> plainTableIds;
  final X tree;
  final List<Tok> log;
  final int start, end;
  final Ctx? boxCtx;
  final bool boxFrame;
  final bool boxNestedFlow;
  final bool boxLifted;
  final bool boxInParentLayout;
  final Call? boxTextBase;

  /// What the box was told of the slot it stands in ([_CachedLowering._slotsOf]).
  final _BoxSlotState boxSlots;
  Iterable<Tok> get votes => log.getRange(start, end);
}

Ref _withBody(Ref ref, X body, {bool? forced}) => Ref(
  body,
  hint: ref.hint,
  forced: forced ?? ref.forced,
  name: ref.name,
  id: ref.id,
  extractable: ref.extractable,
  pinned: ref.pinned,
  paintBoundary: ref.paintBoundary,
);

/// Copy paths to changed children, retaining identities everywhere else.
X _mapChildren(X x, X Function(X) visit) {
  if (x is Ref) {
    final body = visit(x.body);
    return identical(body, x.body) ? x : _withBody(x, body);
  }
  return x.mapChildren(visit);
}

extension _CachedLowering on Emitter {
  String? _smallestLocalState(List<String> keys, String? shared) {
    final sizes = <Node, int>{};
    int size(Node n) => sizes[n] ??= 1 + n.elementKids.fold<int>(0, (sum, c) => sum + size(c));
    String? best;
    var least = _elements.length + 1;
    for (final key in keys) {
      if (key == shared || key.startsWith('scheme:') || key.contains(' ')) continue;
      var cost = 0;
      for (final id in page.stateIndex[key]!) {
        final node = _byId[id];
        if (node == null) continue;
        final changes = [node.states[key], for (final band in node.ranges) band.states[key]];
        final flow = changes.nonNulls.any((d) => d.style.keys.any(_BoxCache._flowProperties.contains));
        cost += size(flow ? node.parent ?? node : node);
        if (cost >= least) break;
      }
      if (cost >= least) continue;
      best = key;
      least = cost;
      if (cost <= 1) break;
    }
    return best;
  }

  List<Set<Node>> get _slotSets => [
    _fitRigidSlotNodes,
    _naturalSlotNodes,
    _boundedFlexSlotNodes,
    _contentFlexSlotNodes,
    _plainExpandedNodes,
    _slackSlotNodes,
    _portFillers,
  ];

  /// The slot [n] is lowered into: bit flags for the stock `Row` round it and
  /// each of [_slotSets], plus exact floating-point room bounds (`any`, `own`)
  /// so sub-pixel thresholds (e.g. `policy.dart`'s 0.01px tolerance) never
  /// collide or lose precision on restore.
  _BoxSlotState _slotsOf(Node n) {
    if (options.referenceOnly) return _emptyBoxSlots;
    var bits = _plainRowNodes.contains(n.parent) ? 1 : 0;
    for (final (i, slot) in _slotSets.indexed) {
      if (slot.contains(n)) bits |= 2 << i;
    }
    if (_slotRooms[n] case final room?) {
      return (bits, room.any + 0.0, room.own + 0.0);
    }
    return (bits, null, null);
  }

  /// Puts [n], lowered again apart from its parent, back in the slot
  /// [_slotsOf] told of.
  void _restoreSlots(Node n, _BoxSlotState state) {
    if (options.referenceOnly) return;
    final (bits, any, own) = state;
    if (n.parent case final p?) bits & 1 != 0 ? _plainRowNodes.add(p) : _plainRowNodes.remove(p);
    for (final (i, slot) in _slotSets.indexed) {
      bits & (2 << i) != 0 ? slot.add(n) : slot.remove(n);
    }
    if (any != null && own != null) {
      _slotRooms[n] = (any: any, own: own);
    } else {
      _slotRooms.remove(n);
    }
  }

  X _cachedBox(
    Node n,
    Object context,
    X Function() build, {
    Ctx? boxCtx,
    bool boxFrame = false,
  }) {
    final id = n.id;
    final record = _recordBoxes, reuse = _reuseBoxes;
    if (id == null || (record == null && reuse == null)) return build();
    final nestedFlow = _Flow._nestedFlows[n] ?? false;
    final slots = _slotsOf(n);
    final peNone = !options.referenceOnly && _effectivePointerEvents(n) == 'none';
    final key = (id, slots == _emptyBoxSlots ? context : (context, slots), nestedFlow, _textBaseKey, peNone);
    final box = _dirtyBoxes.contains(id) ? null : reuse?.boxes[key];
    if (box != null) {
      if (record != null) {
        record.boxes[key] = box;
        record.recordBoxEntry(id, box);
      }
      if (!tokens.sourceOnly) {
        for (final token in box.votes) {
          tokens.count(token);
        }
      }
      for (final id in box.placed) {
        if (_byId[id] case final placed?) _markPlaced(placed);
      }
      for (final cid in box.flexLineIds) {
        _noteFlexLine(cid);
      }
      for (final cid in box.plainFlexIds) {
        _notePlainFlex(cid);
      }
      for (final cid in box.tracksIds) {
        _noteTracks(cid);
      }
      for (final cid in box.plainGridIds) {
        _notePlainGrid(cid);
      }
      for (final cid in box.tableBoxIds) {
        _noteTableBox(cid);
      }
      for (final cid in box.plainTableIds) {
        _notePlainTable(cid);
      }
      return box.tree;
    }
    if (record == null) return build();
    final start = record.log.length, placed = record.placements.length;
    final flStart = record.flexLineLog.length;
    final pfStart = record.plainFlexLog.length;
    final trStart = record.tracksLog.length;
    final pgStart = record.plainGridLog.length;
    final tbStart = record.tableBoxLog.length;
    final ptStart = record.plainTableLog.length;
    final x = tokens.sourceOnly ? build() : TokenTrace.record(record.log, build);
    final saved = _SavedBox(
      x,
      record.log,
      start,
      record.log.length,
      record.placements.sublist(placed),
      flexLineIds: record.flexLineLog.length == flStart ? const [] : record.flexLineLog.sublist(flStart),
      plainFlexIds: record.plainFlexLog.length == pfStart ? const [] : record.plainFlexLog.sublist(pfStart),
      tracksIds: record.tracksLog.length == trStart ? const [] : record.tracksLog.sublist(trStart),
      plainGridIds: record.plainGridLog.length == pgStart ? const [] : record.plainGridLog.sublist(pgStart),
      tableBoxIds: record.tableBoxLog.length == tbStart ? const [] : record.tableBoxLog.sublist(tbStart),
      plainTableIds: record.plainTableLog.length == ptStart ? const [] : record.plainTableLog.sublist(ptStart),
      boxCtx: boxCtx,
      boxFrame: boxFrame,
      boxNestedFlow: nestedFlow,
      boxSlots: slots,
      boxLifted: _Flex._lifts[n] ?? false,
      boxInParentLayout: _Positioned._inParentLayout[n] ?? false,
      boxTextBase: _textBase,
    );
    record.boxes[key] = saved;
    record.recordBoxEntry(id, saved);
    return x;
  }

  void _markPlaced(Node n) {
    _Positioned._inParentLayout[n] = true;
    if (n.id case final id?) _recordBoxes?.placements.add(id);
  }

  X _fitCached(X body) {
    for (var (depth, ref) = _deep(body); depth > Emitter._maxDepth && ref != null; (depth, ref) = _deep(body)) {
      final fitted = _withBody(ref, _fitCached(ref.body), forced: true);
      // _deep follows the child that determines this build's depth. Unforced
      // candidates are individual occurrences; a Ref hoisted into several
      // branches is already forced. Copy just the selected path.
      X replace(X x) {
        if (identical(x, ref)) return fitted;
        if (!identical(_deep(x).$2, ref)) return x;
        return _mapChildren(x, replace);
      }

      body = replace(body);
    }
    return body;
  }

  X _fitMerged(X tree) {
    final visited = _bandCaches!.fitted;
    X walk(X x) => visited[x] ??= () {
      if (x is Ref) {
        final body = _fitCached(walk(x.body));
        return identical(body, x.body) ? x : _withBody(x, body);
      }
      return _mapChildren(x, walk);
    }();
    return walk(tree);
  }
}

bool _sameInputs(List<X?> a, List<X?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

String? _sharedComponent(List<String> keys, Map<String, List<String>> index) {
  final weight = <String, int>{};
  for (final key in keys) {
    if (!key.contains(' ')) continue;
    for (final component in key.split(' ')) {
      if (index[component] case final affected?) {
        weight[component] = (weight[component] ?? 0) + affected.length;
      }
    }
  }
  String? best;
  for (final entry in weight.entries) {
    if (best == null || entry.value > weight[best]!) best = entry.key;
  }
  return best;
}

/// Exposes slot-key packing and restoration for regression tests.
extension CachedLoweringForTest on Emitter {
  Object slotRoomKeyForTest(Node n, {required double any, required double own}) {
    _slotRooms[n] = (any: any, own: own);
    return _slotsOf(n);
  }

  ({double any, double own})? restoreSlotRoomForTest(Node n, Object savedKey) {
    _slotRooms.remove(n);
    _restoreSlots(n, savedKey as _BoxSlotState);
    return _slotRooms[n];
  }
}
