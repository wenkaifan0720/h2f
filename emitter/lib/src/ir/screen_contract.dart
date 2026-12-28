part of '../emitter.dart';

/// Reads the typed contract of a screen off its authored components.
extension _ScreenContracts on Emitter {
  ScreenContract _contract(Iterable<RepeatTableSchema> tables, Map<String, String> publicNames) => ScreenContract(
    id: page.id,
    className: screenClass,
    fields: _fields(),
    repeatTables: _lists(tables),
    componentSchemas: _authoredComponents(publicNames),
    actions: _actions(),
    states: [
      for (final s in page.componentStates)
        StateSchema(
          state: s,
          setBy: {
            for (final v in s.values) ...[...?page.openers[v.key], ...?page.closers[v.key]],
          },
        ),
    ],
  );

  /// The components [n] is the root of, outermost first.
  static List<ComponentMeta> _framesOf(Node n) => switch (n.component) {
    null => const [],
    final c when c.frames.isNotEmpty => c.frames,
    final c when c.name != null => [c],
    _ => const [],
  };

  static String _typeOf(Object? value, [PropKind? declared]) =>
      declared?.name ??
      switch (value) {
        bool() => 'boolean',
        num() => 'number',
        List() => 'array',
        Map() => 'object',
        _ => 'string',
      };

  /// The list [n] is itself an item of (`books` of `books:0`).
  static String? _listOf(Node n) => n.component?.itemOf?.replaceFirst(RegExp(r':\d+$'), '');

  /// The list [n] is in, and which of its items by the author's key. An item
  /// without one is in that of the list around it that has. A key outside of
  /// any list stands alone.
  static ({String? list, Object? item}) _rowOf(Node n) {
    final round = [for (Node? at = n; at != null; at = at.parent) at];
    final item =
        round.where((at) => _listOf(at) != null && at.component!.itemKey != null).firstOrNull ??
        round.where((at) => _listOf(at) != null).firstOrNull ??
        round.where((at) => at.component?.itemKey != null).firstOrNull;
    return item == null ? (list: null, item: null) : (list: _listOf(item), item: item.component!.itemKey?.value);
  }

  /// Whether [n] is in an item of a list, whose values are its row's.
  static bool _inItem(Node n) {
    for (Node? at = n; at != null; at = at.parent) {
      if (at.component?.itemOf != null) return true;
    }
    return false;
  }

  Iterable<FieldSchema> _fields() sync* {
    for (final MapEntry(key: name, value: declaration) in page.components.entries) {
      // The screen is the component nothing on the page is an instance of.
      if (name != _screenComponent) continue;
      for (final MapEntry(key: prop, :value) in declaration.defaults.entries) {
        if (declaration.callbacks.contains(prop)) continue;
        yield FieldSchema(path: prop, type: _typeOf(value, declaration.propTypes[prop]), value: value);
      }
    }
    final instances = [
      for (final n in _elements)
        if (!_inItem(n))
          for (final f in _framesOf(n)) (n, f),
    ];
    final total = <String, int>{}, index = <String, int>{};
    for (final (_, f) in instances) {
      total.update(f.name!, (n) => n + 1, ifAbsent: () => 1);
    }
    for (final (n, f) in instances) {
      final declaration = page.componentDeclaration(f.name!, source: f.sourceModule);
      final i = index.update(f.name!, (n) => n + 1, ifAbsent: () => 1);
      final base = Emitter._words(f.name) ?? f.name!;
      for (final MapEntry(key: prop, :value) in f.props.entries) {
        yield FieldSchema(
          path: '$base${total[f.name] == 1 ? '' : i}.$prop',
          type: _typeOf(value, declaration?.propTypes[prop]),
          component: f.name,
          nodeId: n.id,
          value: value,
        );
      }
    }
  }

  String? get _screenComponent {
    final used = {
      for (final n in _elements)
        for (final f in _framesOf(n)) f.name,
    };
    final unused = [
      for (final MapEntry(:key, :value) in page.components.entries)
        if (!used.contains(key.split('#').last) && (value.source == null || page.source.endsWith(value.source!))) key,
    ];
    return unused.length == 1 ? unused.single : null;
  }

  List<ListSchema> _lists(Iterable<RepeatTableSchema> tables) {
    final items = <(Node?, String), List<Node>>{};
    for (final n in _elements) {
      if (_listOf(n) case final list?) (items[(n.parent, list)] ??= []).add(n);
    }
    return [for (final MapEntry(key: (_, name), value: nodes) in items.entries) _list(name, nodes, tables)];
  }

  ListSchema _list(String name, List<Node> nodes, Iterable<RepeatTableSchema> tables) {
    final types = <String, String>{};
    final rows = [
      for (final (i, n) in nodes.indexed)
        ListRow(
          id: n.component!.itemKey?.value ?? i,
          nodeId: n.id,
          values: {
            for (final e in _itemValues(n))
              if (e.value is String || e.value is num || e.value is bool) e.key: e.value,
          },
        ),
    ];
    final declaration = switch (nodes.first.component) {
      ComponentMeta(name: final c?, :final sourceModule) => page.componentDeclaration(c, source: sourceModule),
      _ => null,
    };
    for (final r in rows) {
      r.values.forEach((k, v) => types.putIfAbsent(k, () => _typeOf(v, declaration?.propTypes[k])));
    }
    bool holds(RepeatTableSchema t) =>
        t.rows.length == rows.length &&
        t.rows.first.keys.any(
          (field) => types.keys.any((path) => rows.indexed.every((r) => r.$2.values[path] == t.rows[r.$1][field])),
        );
    return ListSchema(
      name: name,
      itemKey: nodes.first.component!.itemKey?.path,
      component: nodes.first.component!.name,
      table: tables.where(holds).firstOrNull?.name,
      fieldTypes: types,
      rows: rows,
    );
  }

  /// The props of an item that is a component, and what the elements of any
  /// other say they show.
  static Iterable<MapEntry<String, Object?>> _itemValues(Node item) sync* {
    yield* item.component!.props.entries;
    for (final n in _subtree(item)) {
      for (final MapEntry(key: attribute, value: path) in (n.component?.bind ?? const <String, String>{}).entries) {
        if (attribute.startsWith('on') || item.component!.props.containsKey(path)) continue;
        yield MapEntry(path, attribute == 'text' ? Emitter._textOf(n).trim() : n.attrs[attribute]);
      }
    }
  }

  List<AuthoredComponentSchema> _authoredComponents(Map<String, String> publicNames) {
    final widgets = <String, String>{
      for (final MapEntry(key: widget, value: sources) in _crossSources.entries)
        for (final n in sources.nodes) ?n.component?.name: widget,
      for (final d in _defs)
        for (final n in d.sources) ?n.component?.name: publicNames[d.name] ?? d.name,
    };
    final instances = <(String, String?), int>{};
    for (final n in _elements) {
      for (final f in _framesOf(n)) {
        instances.update((f.name!, f.sourceModule), (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return [
      for (final MapEntry(key: (name, module), value: count) in instances.entries)
        if (page.componentDeclaration(name, source: module) case final d?)
          AuthoredComponentSchema(
            name: name,
            module: module,
            widget: widgets[name],
            instances: count,
            props: [
              for (final p in d.props)
                if (!d.callbacks.contains(p))
                  PropSchema(
                    name: p,
                    type: d.propTypes[p]?.name,
                    defaultValue: d.defaults[p],
                    variants: d.variants[p] ?? const [],
                  ),
            ],
            callbacks: [for (final c in d.callbacks) CallbackSchema(name: c, params: d.callbackParams[c] ?? const [])],
          ),
    ];
  }

  /// The callbacks the widget of the screen has, and the controls in it that
  /// call each.
  List<ActionSchema> _actions() {
    final triggers = <(String, String), List<ActionTrigger>>{};
    final params = <(String, String), List<CallbackArgument>>{};
    for (final n in _elements) {
      for (final trigger in EventTrigger.values) {
        final tap = _authoredTap(n, trigger);
        if (tap == null || !_fires(n, trigger)) continue;
        final binding = tap.binding ?? EventBinding(trigger: trigger, callback: tap.role);
        final takes = _paramsOf(tap);
        final key = (tap.role, callbackType(takes));
        // The host has those it declares under the names it gave them.
        if (!_screenCallbacks.containsKey(key) && !options.hostTarget.parameters.containsKey(tap.role)) continue;
        // A component's own prop, where no one gave it a handler.
        final owner = _framesOf(n).lastOrNull?.name ?? n.component?.owner;
        final declared = owner == null ? null : page.components[owner]?.callbacks;
        final hop =
            binding.hops.firstOrNull ??
            ((declared?.contains(binding.callback) ?? false)
                ? CallbackHop(owner: owner!, prop: binding.callback)
                : null);
        final (:list, :item) = _rowOf(n);
        (triggers[key] ??= []).add(ActionTrigger(nodeId: n.id, binding: binding, hop: hop, list: list, item: item));
        params[key] = takes;
      }
    }
    return [
      for (final MapEntry(:key, :value) in triggers.entries)
        ActionSchema(name: _screenCallbacks[key] ?? key.$1, dartType: key.$2, params: params[key]!, triggers: value),
    ];
  }
}
