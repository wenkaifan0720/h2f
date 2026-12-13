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

typedef _BoxKey = (String, Object, bool, String);

/// Boxes in one reference projection of the page. Widths and variants compare
/// their resolved inputs, including overlays on pseudo-elements, to this one.
class _BoxCache {
  final boxes = <_BoxKey, _SavedBox>{};
  final log = <Tok>[];
  final placements = <String>[];
  late final Emitter reference;
  final unsafe = <String>{};
  final bandSensitive = <String>{};
  final hasFixedDescendant = <String>{};
  bool indexed = true;

  void remember(Emitter emitter) {
    reference = emitter;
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
    'pointer-events',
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
            _ancestors(current.page.root, dirty);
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

class _SavedBox {
  _SavedBox(this.tree, this.log, this.start, this.end, this.placed);
  final List<String> placed;
  final X tree;
  final List<Tok> log;
  final int start, end;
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
  var changed = false;
  X child(X old) {
    final value = visit(old);
    changed |= !identical(old, value);
    return value;
  }

  switch (x) {
    case Ref r:
      final body = child(r.body);
      return changed ? _withBody(r, body) : r;
    case Call c:
      final pos = c.pos.map(child).toList();
      final named = c.named.map((k, v) => MapEntry(k, child(v)));
      return changed ? (Call(c.name, pos: pos, named: named, ctorConst: c.ctorConst)..why = c.why..sourceNode = c.sourceNode) : c;
    case ListX l:
      final items = l.items.map(child).toList();
      return !changed
          ? l
          : l is MapX
          ? MapX(l.keys, items)
          : ListX(items);
    case Named n:
      final body = child(n.inner);
      return changed ? Named(n.name, body) : n;
    case Fn f:
      final body = child(f.body);
      return changed ? Fn(f.params, body) : f;
    case Then t:
      final target = child(t.target);
      return changed ? Then(target, t.suffix) : t;
    case Cond c:
      final item = child(c.item);
      return changed ? Cond(c.test, item) : c;
    case Pick p:
      final runs = [for (final (from, v) in p.runs) (from, child(v))];
      return changed ? Pick(runs, p.tokens) : p;
    default:
      return x;
  }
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

  X _cachedBox(Node n, Object context, X Function() build) {
    final id = n.id;
    final record = _recordBoxes, reuse = _reuseBoxes;
    if (id == null || (record == null && reuse == null)) return build();
    final key = (id, context, _Flow._nestedFlows[n] ?? false, _textBaseKey);
    final box = _dirtyBoxes.contains(id) ? null : reuse?.boxes[key];
    if (box != null) {
      record?.boxes[key] = box;
      for (final token in box.votes) {
        tokens.count(token);
      }
      for (final id in box.placed) {
        if (_byId[id] case final placed?) _markPlaced(placed);
      }
      return box.tree;
    }
    if (record == null) return build();
    final start = record.log.length, placed = record.placements.length;
    final x = TokenTrace.record(record.log, build);
    record.boxes[key] = _SavedBox(x, record.log, start, record.log.length, record.placements.sublist(placed));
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
