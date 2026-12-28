part of '../emitter.dart';

/// One use of a component: its call, the element it was authored as, and the
/// parameters of the widget it is in.
typedef _Site = ({Call call, Node node, Map<X, X> scope, Emitter emitter});

/// Every use of a widget under [roots], by the widget's name.
Map<String, List<_Site>> _sitesIn(Iterable<(X, Map<X, X>)> roots, Emitter emitter) {
  final out = <String, List<_Site>>{};
  final seen = Set<Call>.identity();
  for (final (root, scope) in roots) {
    walkTree(root, (x) {
      if (x is! Ref) return true;
      final node = emitter._refNode[x];
      if (x.call ?? x.body case final Call call when node?.component?.name != null && seen.add(call)) {
        (out[call.name] ??= []).add((call: call, node: node!, scope: scope, emitter: emitter));
      }
      return true;
    });
  }
  return out;
}

/// New arguments for the calls of a program, made all at once: no pass sees a
/// tree where some of the uses of a widget go by its old interface.
class _CallEdits {
  final _args = Map<Call, Map<String, X?>>.identity();

  X? read(Call call, String param) {
    final edits = _args[call];
    return edits != null && edits.containsKey(param) ? edits[param] : call.named[param];
  }

  void write(Call call, String param, X? value) => (_args[call] ??= {})[param] = value;

  /// [root] with every staged call. The leaves in [bound] are parameters of the
  /// widget [root] is the body of.
  X applyTo(X root, Emitter owner, {Set<X> bound = const {}}) => _args.isEmpty
      ? root
      : rewriteTree(
          root,
          (_) => null,
          protected: bound,
          onCopyRef: owner._inheritRefOrigin,
          after: (before, x) {
            final edits = _args[before];
            if (edits == null) return x;
            return (x as Call).rebuild(
              named: {
                for (final e in x.named.entries)
                  if (!edits.containsKey(e.key)) e.key: e.value,
                ...edits,
              },
            );
          },
        );
}

/// A widget made of a component takes what looks different between its uses:
/// four colours of a chip. Its author wrote one prop those follow from. Where
/// the props of the uses explain the parameters, the prop is the parameter.
class _ComponentProps {
  _ComponentProps(this.owner, this.def, this.sites, this.declaration, this.edits);

  final Emitter owner;
  final _Def def;
  final List<_Site> sites;
  final ComponentDeclaration? declaration;
  final _CallEdits edits;

  static const _styleTypes = {'Color', 'TextStyle', 'EdgeInsets', 'BoxDecoration', 'double', 'Size', 'IconData'};

  static void fold(Emitter owner, _Def def, List<_Site> sites, _CallEdits edits) {
    if (sites.length < 2 || sites.length != sites.map((s) => s.call).toSet().length) return;
    final component = sites.first.node.component!;
    if (sites.any((s) => s.node.component!.name != component.name)) return;
    final declaration = owner.page.componentDeclaration(component.name!, source: component.sourceModule);
    _ComponentProps(owner, def, sites, declaration, edits)
      .._foldPresence()
      .._foldFlags();
  }

  Object? _prop(_Site site, String prop) => site.node.component!.props[prop] ?? declaration?.defaults[prop];

  static bool _truthy(Object? v) => v != null && v != false && v != '' && v != 0;

  /// The props that can tell uses apart, those the author tested first.
  late final List<String> _props = () {
    final tested = sites.first.node.component!.cond.toSet();
    final all = {
      for (final s in sites) ...s.node.component!.props.keys,
      ...?declaration?.props,
    }.difference({...?declaration?.callbacks, 'children'}).toList()..sort();
    return [...all.where(tested.contains), ...all.where((p) => !tested.contains(p))];
  }();

  /// The argument every use gives [param], or null where one of them is itself
  /// a parameter of the widget around it.
  List<X>? _args(String param) {
    final out = <X>[];
    for (final s in sites) {
      final arg = edits.read(s.call, param);
      if (arg == null || arg is Param || touches(arg, s.scope)) return null;
      out.add(arg);
    }
    return out;
  }

  bool _isFree(String name) => owner._isValidParamName(name, {
    for (final (p, _) in def.params) p,
    ..._lexicalBinders(def.body),
  }, isJsxExplicit: true);

  /// `{trend && <span>{trend}</span>}` is one nullable parameter, not a flag and
  /// a text that means nothing where the flag is off.
  void _foldPresence() {
    for (final (flag, type) in def.params.toList()) {
      if (type != 'bool' || _props.any((p) => Emitter._words(p) == flag)) continue;
      final args = _args(flag);
      if (args == null) continue;
      final on = [for (final a in args) a is Lit && a.code == 'true'];
      if (!on.contains(true) || !on.contains(false)) continue;
      final prop = _props.where((p) => sites.indexed.every((e) => _truthy(_prop(e.$2, p)) == on[e.$1])).firstOrNull;
      final name = prop == null ? null : Emitter._words(prop);
      if (name == null) continue;
      final values = [for (final s in sites) _prop(s, prop!)];
      if (values.every((v) => v == null || v is bool)) {
        if (_isFree(name)) _renameFlag(flag, name);
      } else if (!_foldNullable(flag, name, on, values)) {
        final has = 'has${Emitter._cap(name)}';
        if (_isFree(has)) _renameFlag(flag, has);
      }
    }
  }

  bool _foldNullable(String flag, String name, List<bool> on, List<Object?> values) {
    final text = def.params.where((p) {
      if (p.$2 != 'String') return false;
      final args = _args(p.$1);
      return args != null &&
          args.indexed.every(
            (e) => !on[e.$1] || quotedStateText(e.$2) == (values[e.$1] is String ? values[e.$1] : '${values[e.$1]}'),
          );
    }).firstOrNull;
    if (text?.$1 != name && !_isFree(name)) return false;
    // Where one use alone has it, its text was never told apart.
    final leaves = text == null ? _textsWhere(flag, on, values) : _leavesOf(text.$1), flags = _leavesOf(flag);
    var simple = leaves.isNotEmpty;
    // The text has to be read where the flag is on, and nowhere else.
    walkTree(def.body, (x) {
      if (leaves.contains(x)) simple = false;
      if (x is! Cond) return simple;
      if (!x.testExpr.referencedParams.contains(flag)) return simple;
      if (x.test != flag && x.test != '!$flag') simple = false;
      return x.test != flag;
    });
    if (!simple) return false;
    final present = CondTest.parse('$name != null'), absent = CondTest.parse('$name == null');
    def.body = rewriteTree(
      def.body,
      (_) => null,
      protected: def.subst.keys.toSet(),
      onCopyRef: owner._inheritRefOrigin,
      after: (_, x) => x is Cond && x.testExpr.referencedParams.contains(flag)
          ? x.withParts(x.test == flag ? present : absent, x.item, disjointTags: x.disjointTags)
          : x,
    );
    for (final x in leaves) {
      def.subst[x] = Then(Param(name), '!');
    }
    for (final x in flags) {
      def.subst[x] = Then(Param(name), ' != null');
    }
    _replaceParams({flag, ?text?.$1}, (name, 'String?'));
    for (final (i, s) in sites.indexed) {
      final arg = text == null ? Lit.string('${values[i]}') : edits.read(s.call, text.$1)!;
      edits
        ..write(s.call, flag, null)
        ..write(s.call, text?.$1 ?? flag, null)
        ..write(s.call, name, on[i] ? arg : null);
    }
    return true;
  }

  /// The texts shown under [flag] that say what the prop does in every use
  /// that has it.
  Set<X> _textsWhere(String flag, List<bool> on, List<Object?> values) {
    final shown = {
      for (final (i, v) in values.indexed)
        if (on[i]) '$v',
    };
    final out = Set<X>.identity();
    if (shown.length != 1) return out;
    walkTree(def.body, (x) {
      if (x is! Cond || x.test != flag) return true;
      walkTree(x.item, (y) {
        if (y case Call(name: 'Text', pos: [final Lit text]) when quotedStateText(text) == shown.single) out.add(text);
        return true;
      });
      return false;
    });
    return out.any(def.subst.containsKey) ? (out..clear()) : out;
  }

  void _renameFlag(String from, String to) {
    def.body = owner._rewriteCondNullName(def.body, from, to);
    for (final x in _leavesOf(from)) {
      def.subst[x] = Param(to);
    }
    _replaceParams({from}, (to, 'bool'));
    for (final s in sites) {
      final arg = edits.read(s.call, from);
      edits
        ..write(s.call, from, null)
        ..write(s.call, to, arg);
    }
  }

  /// `selected ? "#1d4ed8" : "#fff"` is written in the component, and the flag
  /// is what a use gives.
  void _foldFlags() {
    for (final prop in _props) {
      final name = Emitter._words(prop);
      if (name == null) continue;
      final values = [for (final s in sites) _prop(s, prop) ?? false];
      if (values.any((v) => v is! bool) || !values.contains(true) || !values.contains(false)) continue;
      final given = def.params.where((p) => p.$1 == name).firstOrNull;
      if (given == null ? !_isFree(name) : given.$2 != 'bool') continue;
      final styles = [
        for (final (p, type) in def.params)
          if (_follows(p, type, values) case (final on, final off)?) (p, on, off),
      ];
      if (styles.isEmpty) continue;
      final replaced = Map<X, X>.identity(), flags = Set<X>.identity();
      for (final (p, on, off) in styles) {
        for (final leaf in _leavesOf(p)) {
          final flag = Lit('true');
          flags.add(flag);
          replaced[leaf] = Sel(name, flag, on, off);
        }
      }
      final body = rewriteTree(
        def.body,
        (x) => replaced[x],
        protected: def.subst.keys.toSet().difference(replaced.keys.toSet()),
        onCopyRef: owner._inheritRefOrigin,
      );
      def.installBody(body, consumed: replaced.keys.toSet());
      // The template is one of the uses: its own value is no parameter now.
      replaced.keys.forEach(def.subst.remove);
      for (final flag in flags) {
        def.subst[flag] = Param(name);
      }
      _replaceParams({for (final (p, _, _) in styles) p}, given == null ? (name, 'bool') : null);
      for (final (i, s) in sites.indexed) {
        for (final (p, _, _) in styles) {
          edits.write(s.call, p, null);
        }
        if (given == null) edits.write(s.call, name, Lit('${values[i]}'));
      }
    }
  }

  /// What [param] is with a flag on and off, where the flag alone decides.
  (X, X)? _follows(String param, String type, List<Object?> flag) {
    if (!_styleTypes.contains(type) || _props.any((p) => Emitter._words(p) == param)) return null;
    if (def.recordFields.containsKey(param) || _leavesOf(param).isEmpty) return null;
    final args = _args(param);
    if (args == null) return null;
    X? side(bool on) {
      X? value;
      String? key;
      for (final (i, a) in args.indexed) {
        if (flag[i] != on) continue;
        // The widget is not in the library of every use.
        if (def is _PromotedCrossComp && !identical(sites[i].emitter, owner) && _isPrivate(a)) continue;
        final k = owner._exprKey(a);
        if (key != null && k != key) return null;
        key = k;
        value ??= a;
      }
      return value;
    }

    final on = side(true), off = side(false);
    if (on == null || off == null || owner._exprKey(on) == owner._exprKey(off)) return null;
    return _isPrivate(on) && def is _PromotedCrossComp || _isPrivate(off) && def is _PromotedCrossComp
        ? null
        : (on, off);
  }

  static bool _isPrivate(X x) => anyInTree(x, (n) => n is Lit && CrossScreenFactorer._privateIdentRx.hasMatch(n.code));

  Set<X> _leavesOf(String param) => Set<X>.identity()
    ..addAll([
      for (final e in def.subst.entries)
        if (e.value case Param(name: final n) when n == param) e.key,
    ]);

  void _replaceParams(Set<String> gone, (String, String)? next) {
    final at = def.params.indexWhere((p) => gone.contains(p.$1));
    if (next != null) def.params.insert(at, next);
    def.params.removeWhere((p) => gone.contains(p.$1) && !identical(p, next));
  }
}

extension _ComponentInterfaces on Emitter {
  /// Gives the widgets of this screen's components the props their author did.
  void _foldComponentProps() {
    if (options.keys || options.referenceOnly) return;
    if (_tryFold({for (final d in _defs) d.name})) return;
    // One of them came out different. The others need not go without.
    for (final name in [for (final d in _defs) d.name]) {
      _tryFold({name});
    }
  }

  /// Folds the props of the widgets in [names], and takes it back where the
  /// screen, with every widget written out in place, is no longer the same.
  bool _tryFold(Set<String> names) {
    final tree = _tree!, defs = _defs.toList();
    String digest() => _wholeTreeKeySlotAware(
      _tree!,
      defs: {for (final d in _defs) d.name: d},
      toneDecls: {for (final (name, rec) in _toneDecls) name: rec},
    );

    final sites = _sitesIn(_codeRoots, this), edits = _CallEdits();
    _defs
      ..clear()
      ..addAll(defs.map((d) => d._projectTemplate(const {})));
    for (final d in _defs) {
      if (names.contains(d.name)) _ComponentProps.fold(this, d, sites[d.name] ?? const [], edits);
    }
    var same = edits._args.isEmpty;
    if (!same) {
      _tree = edits.applyTo(tree, this);
      for (final d in _defs) {
        d.body = edits.applyTo(d.body, this, bound: d.subst.keys.toSet());
      }
      final folded = digest();
      final after = (_tree, _defs.toList());
      _tree = tree;
      _defs
        ..clear()
        ..addAll(defs);
      same = digest() == folded;
      if (same) {
        _tree = after.$1;
        _defs
          ..clear()
          ..addAll(after.$2);
      } else if (Platform.environment.containsKey('H2F_DEBUG_ORACLE')) {
        stderr.writeln('PROP FOLD ROLLBACK ${page.id}: $names');
      }
    } else {
      _defs
        ..clear()
        ..addAll(defs);
    }
    _indexActiveRefs();
    return same;
  }
}

/// The interfaces of the components several screens share, once it is known
/// which those are.
extension CrossScreenInterfaces on CrossScreenFactorer {
  /// Gives every shared component its author's props and callbacks. Runs
  /// before the screens make widgets of what is left.
  void settleInterfaces() {
    final order = _innerFirst();
    for (final c in order) {
      final edits = _CallEdits();
      _wireComponent(c, edits);
      _commit(edits);
    }
    _foldProps(order);
    for (final c in order) {
      c.body = c.ownerEmitter._withTapActions(c.body, c.subst);
    }
  }

  void _foldProps(List<_PromotedCrossComp> order) {
    String digest() => [
      for (final e in emitters) e._wholeTreeKeySlotAware(e._tree!, defs: {for (final c in order) c.name: c}),
    ].join('|');
    final before = digest();
    final trees = [for (final e in emitters) e._tree!];
    final interfaces = [for (final c in order) (c.params.toList(), Map<X, X>.identity()..addAll(c.subst), c.body)];
    final sites = _allSites(), edits = _CallEdits();
    for (final c in order) {
      if (c.isAuthoredJsx) _ComponentProps.fold(c.ownerEmitter, c, sites[c.name] ?? const [], edits);
    }
    _commit(edits);
    if (digest() == before) return;
    // Every screen has to come out as it was read.
    for (final (i, e) in emitters.indexed) {
      e._tree = trees[i];
      e._collectRefs();
    }
    for (final (i, c) in order.indexed) {
      final (params, subst, body) = interfaces[i];
      c.params
        ..clear()
        ..addAll(params);
      c.subst
        ..clear()
        ..addAll(subst);
      c._body = body;
    }
  }

  void _commit(_CallEdits edits) {
    if (edits._args.isEmpty) return;
    for (final e in emitters) {
      e._tree = edits.applyTo(e._tree!, e);
      e._collectRefs();
    }
    for (final c in _components.values) {
      c.body = edits.applyTo(c.body, c.ownerEmitter, bound: c.subst.keys.toSet());
    }
  }

  Map<String, List<_Site>> _allSites() {
    final out = <String, List<_Site>>{};
    void add(Map<String, List<_Site>> more) {
      for (final MapEntry(:key, :value) in more.entries) {
        (out[key] ??= []).addAll(value);
      }
    }

    for (final e in emitters) {
      add(_sitesIn([(e._tree!, const {})], e));
    }
    for (final c in _components.values) {
      add(_sitesIn([(c.body, c.subst)], c.ownerEmitter));
    }
    return out;
  }

  /// The shared components, each after those it is made of.
  List<_PromotedCrossComp> _innerFirst() {
    final out = <_PromotedCrossComp>{};
    void visit(_PromotedCrossComp c) {
      if (out.contains(c)) return;
      walkTree(c.body, (x) {
        if (x is Call && x.name != c.name) {
          if (_components[x.name] case final inner?) visit(inner);
        }
        return true;
      });
      out.add(c);
    }

    _components.values.forEach(visit);
    return out.toList();
  }

  void _wireComponent(_PromotedCrossComp c, _CallEdits edits) {
    final sites = _allSites()[c.name] ?? const <_Site>[];
    _nameCallbacks(c, sites, edits);
    for (final (param, type) in c.params.toList()) {
      if (type != 'VoidCallback?') continue;
      final leaves = [
        for (final e in c.subst.entries)
          if (e case MapEntry(key: final Tap tap, value: Param(:final name)) when name == param) tap,
      ];
      for (final s in sites) {
        if (edits.read(s.call, param) == null) _fillCallback(s, param, edits);
      }
      final event = leaves.map((t) => t.binding?.eventType).nonNulls.firstOrNull;
      if (!_passPayload(c, param, leaves, sites, event, edits) && event != null) {
        _retype(c, param, 'ValueChanged<$event>?');
      }
    }
  }

  /// Two uses with handlers of other names leave the names of two callbacks to
  /// chance. The component calls each by its own.
  void _nameCallbacks(_PromotedCrossComp c, List<_Site> sites, _CallEdits edits) {
    final names = <String, String>{};
    for (final (param, type) in c.params) {
      if (type != 'VoidCallback?') continue;
      final props = {
        for (final s in sites)
          if (s.call.named[param] case Tap(binding: final b?))
            ?b.hopOf(s.node.component!.name!)?.prop
          else if (!s.call.named.containsKey(param))
            param,
      };
      if (props.length == 1) names[param] = _AuthoredEvents._callbackName(props.single);
    }
    names.removeWhere((from, to) => from == to);
    final kept = {
      for (final (p, _) in c.params)
        if (!names.containsKey(p)) p,
    };
    if (names.isEmpty || names.values.toSet().length != names.length || names.values.any(kept.contains)) return;
    for (final (i, (p, type)) in c.params.indexed.toList()) {
      if (names[p] case final next?) c.params[i] = (next, type);
    }
    for (final MapEntry(:key, :value) in c.subst.entries.toList()) {
      if (value case Param(:final name)) {
        if (names[name] case final next?) c.subst[key] = Param(next);
      }
    }
    for (final s in sites) {
      final args = {for (final p in names.keys) p: s.call.named[p]};
      // What was left out went by the old name.
      for (final p in args.keys) {
        if (args[p] == null) args[p] = _omittedTap(s, p);
        edits.write(s.call, p, null);
      }
      args.forEach((p, arg) => edits.write(s.call, names[p]!, arg));
    }
  }

  /// A use says nothing of a callback that goes by the name of the parameter.
  /// The screen has to hear of it all the same.
  void _fillCallback(_Site s, String param, _CallEdits edits) {
    final found = _omittedTap(s, param);
    if (found == null) return;
    edits.write(s.call, param, found);
    // Inside another component it is one more callback of that one.
    for (final outer in _components.values) {
      if (!identical(outer.subst, s.scope)) continue;
      var name = param;
      for (var i = 1; outer.params.any((p) => p.$1 == name); i++) {
        name = '$param${Emitter._alphaSuffix(i)}';
      }
      outer.params.add((name, 'VoidCallback?'));
      outer.subst[found] = Param(name);
    }
  }

  static Tap? _omittedTap(_Site s, String role) {
    Tap? tap;
    void find(Node n) {
      for (final trigger in EventTrigger.values) {
        if (tap != null) return;
        final own = s.emitter._authoredTap(n, trigger);
        if (own?.role == role) tap = own;
      }
      n.elementKids.forEach(find);
    }

    find(s.node);
    return tap;
  }

  void _retype(_PromotedCrossComp c, String param, String type) {
    final at = c.params.indexWhere((p) => p.$1 == param);
    c.params[at] = (param, type);
  }

  /// `onSelect(item.id)` in the component is `onSelect?.call(itemId)` there,
  /// and what the id is a parameter, where every use calls back alike.
  bool _passPayload(
    _PromotedCrossComp c,
    String param,
    List<Tap> leaves,
    List<_Site> sites,
    String? event,
    _CallEdits edits,
  ) {
    if (sites.isEmpty || leaves.length != 1) return false;
    final bindings = <(Tap, int)>[];
    for (final s in sites) {
      final component = s.node.component!.name;
      if (edits.read(s.call, param) case final Tap tap when tap.binding != null && s.scope.isEmpty) {
        final hop = tap.binding!.hops.indexWhere((h) => h.owner == component);
        if (hop < 0) return false;
        bindings.add((tap, hop));
      } else {
        return false;
      }
    }
    final calls = [for (final (tap, hop) in bindings) tap.binding!.hops[hop].args];
    final args = calls.first;
    if (args.isEmpty || calls.any((a) => a.length != args.length || a.any((x) => !x.isScalar))) return false;
    final types = <String>[];
    for (final (i, a) in args.indexed) {
      if (calls.any((other) => other[i].fromEvent != a.fromEvent)) return false;
      String? type = a.dartType(event);
      for (final other in calls.skip(1)) {
        type = type == null ? null : commonType(type, other[i].dartType(event));
      }
      if (type == null) return false;
      types.add(type);
    }

    final usesEvent = args.any((a) => a.fromEvent);
    final (first, at) = bindings.first;
    final origin = EventBinding(
      trigger: first.binding!.trigger,
      callback: first.binding!.callback,
      args: args,
      hops: first.binding!.hops.sublist(0, at),
    );
    final signature = [for (final (i, (_, name)) in _AuthoredEvents._signature(origin).indexed) (types[i], name)];
    // A parameter of the widget is read inside its handlers.
    final taken = {for (final (p, _) in c.params) p, ..._lexicalBinders(c.body), if (usesEvent) 'value'};
    final given = <int, String>{};
    for (final (i, a) in args.indexed) {
      final (type, name) = signature[i];
      if (a.fromEvent) continue;
      // A value the component itself wrote is the same for every use.
      if (a.path == null && calls.every((other) => other[i].value == a.value)) continue;
      final same = c.params.where(
        (p) => p.$2 == type && sites.indexed.every((e) => _sameCode(edits.read(e.$2.call, p.$1), calls[e.$1][i])),
      );
      if (same.firstOrNull case (final existing, _)?) {
        given[i] = existing;
        continue;
      }
      final free = given[i] = _AuthoredEvents._freeName(name, taken);
      c.params.add((free, type));
      for (final (j, s) in sites.indexed) {
        edits.write(s.call, free, _AuthoredEvents._argCode(calls[j][i]));
      }
    }
    final leaf = leaves.single;
    final direct = event != null && args.length == 1 && usesEvent;
    if (!direct) {
      final call = _AuthoredEvents._invocation(leaf, signature, [
        for (final (i, a) in args.indexed) given[i] == null ? _AuthoredEvents._argCode(a) : Param(given[i]!),
      ]);
      final handler = Fn(event == null ? '' : (usesEvent ? 'value' : '_'), call);
      c.body = rewriteTree(
        c.body,
        (x) => x is Call && x.name == invokeCallback && identical(x.pos.single, leaf) ? call : null,
        protected: c.subst.keys.toSet(),
        onCopyRef: c.ownerEmitter._inheritRefOrigin,
        after: (_, x) => x is Call && x.name != invokeCallback && x.named.values.any((v) => identical(v, leaf))
            ? x.rebuild(named: {for (final e in x.named.entries) e.key: identical(e.value, leaf) ? handler : e.value})
            : x,
      );
    }
    _retype(c, param, callbackType(signature));
    for (final (j, s) in sites.indexed) {
      final (tap, hop) = bindings[j];
      edits.write(s.call, param, _AuthoredEvents._forwarded(tap, hop, signature));
    }
    return true;
  }

  static bool _sameCode(X? x, EventArg a) =>
      x is Lit && (a.value is String ? quotedStateText(x) == a.value : x.code == '${a.value}');
}
