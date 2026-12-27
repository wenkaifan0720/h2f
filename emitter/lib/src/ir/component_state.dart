part of '../emitter.dart';

/// The bounded `useState` variables of a screen's components. The reader holds
/// each in check boxes and radio buttons, which are lowered as any others are;
/// here they get back the names their author gave them.
extension _ComponentStates on Emitter {
  /// The state each control holds a value of, by the control's id.
  Map<String, (ComponentState, Object?)> get _stateControls => _stateControlsOf[page] ??= {
    for (final s in page.componentStates)
      for (final v in s.values) v.key.split(':').first: (s, v.value),
  };

  static final _stateControlsOf = Expando<Map<String, (ComponentState, Object?)>>('component states');

  /// `tabSaved` for the control that holds `tab == "saved"`, `open` for a flag.
  String? _stateControlName(Node n) {
    final held = _stateControls[n.id];
    if (held == null) return null;
    final (state, value) = held;
    final name = Emitter._words(state.name) ?? 'state';
    if (value == true) return name;
    final words = Emitter._words('$value');
    return '$name${words == null ? 'None' : Emitter._cap(words)}';
  }

  /// Whether [key] is of a control that holds a component's state.
  bool _setsComponentState(String key) => _stateControls.containsKey(key.split(':').first);

  /// The index of the value a state has, where it is one of several.
  String? _stateGroupName(List<Node> members) {
    final state = _stateControls[members.first.id]?.$1;
    return state == null ? null : '${Emitter._words(state.name) ?? 'state'}Index';
  }

  /// The parameter that says which value of its state a control stands for:
  /// `tabId`, whichever tab was read first.
  String? _stateParam(String owner) {
    for (final MapEntry(key: id, value: (state, _)) in _stateControls.entries) {
      if (_ownerNames[id] == owner) return '${Emitter._words(state.name) ?? 'state'}Id';
    }
    return null;
  }

  /// The name of the variable that holds a state [d] keeps to itself: the
  /// author's, where the component has just one.
  String? _authoredStateField(_Def d) {
    final component = d.sources.firstOrNull?.component?.name;
    final own = {
      for (final s in page.componentStates)
        if (s.owner == component) s.name,
    };
    final name = own.length == 1 ? Emitter._words(own.single) : null;
    return name == null ? null : '_$name';
  }

  /// The control that is on at rest reads `not(:checked)` where the others of
  /// its state read `:checked`. Turned round, a tab is a tab, selected or not.
  void _alignStateReads() {
    if (page.componentStates.isEmpty || options.keys || options.referenceOnly) return;
    String checked(String key) => '${_so(key.split(':').first)}:checked';
    final turned = {
      for (final s in page.componentStates)
        if (s.values.length > 1)
          for (final v in s.values)
            if (v.key.endsWith(':not(:checked)')) _sk(v.key): checked(v.key),
    };
    // The controls of one state are never on together.
    final others = {
      for (final s in page.componentStates)
        for (final v in s.values)
          if (turned[_sk(v.key)] case final on?) on: {for (final o in s.values) checked(o.key)}..remove(on),
    };
    if (turned.isEmpty) return;
    _tree = rewriteTree(
      _tree!,
      (_) => null,
      onCopyRef: _inheritRefOrigin,
      after: (_, x) {
        if (x is! Call) return x;
        if (x.name == 'StateToggle') {
          final key = turned[quotedStateText(x.named['toggle'])];
          return key == null ? x : x.rebuild(named: {...x.named, 'toggle': Lit(str(key))});
        }
        final map = x.stateMap;
        final off = map?.keys.where(turned.containsKey).firstOrNull;
        if (map == null || off == null) return x;
        final key = turned[off]!, value = _exprKey(map.items[map.keys.indexOf(off)]);
        for (final (i, k) in map.keys.indexed) {
          if (k != off && !others[key]!.contains(k) || _exprKey(map.items[i]) != value) return x;
        }
        final base = x.pos.length - 2;
        return x.rebuild(
          pos: [
            ...x.pos.take(base),
            map.items.first,
            MapX([key], [x.pos[base]]),
          ],
        );
      },
    );
    _collectRefs();
  }
}
