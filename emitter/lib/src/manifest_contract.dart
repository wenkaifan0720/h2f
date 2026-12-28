/// What a screen asks of the app around it (`h2f.manifest/2`): the data it
/// shows, the lists it repeats, the components it is made of, the callbacks it
/// calls and the state it keeps.
library;

import 'ir/authored_component.dart';

/// One value the screen shows: a prop some component instance was given.
final class FieldSchema {
  const FieldSchema({required this.path, required this.type, this.component, this.nodeId, this.value});

  /// The instance, then the prop: `statCard2.label`. A prop of the screen
  /// itself is its bare name.
  final String path;
  final String type;
  final String? component;
  final String? nodeId;

  /// What the page read has there.
  final Object? value;

  Map<String, Object?> toJson() => {
    'path': path,
    'type': type,
    'component': ?component,
    'nodeId': ?nodeId,
    'value': value,
  };
}

/// One item of a list, by what tells it apart wherever it is in the list.
final class ListRow {
  const ListRow({required this.id, required this.nodeId, required this.values});

  /// The author's `key`, or the position where there is none.
  final Object id;
  final String? nodeId;

  /// The sample value of each field, by its path in the item (`item.title`).
  final Map<String, Object?> values;

  Map<String, Object?> toJson() => {'id': id, 'nodeId': ?nodeId, 'values': values};
}

/// A list the screen repeats a component or an element for.
final class ListSchema {
  ListSchema({
    required this.name,
    required Iterable<ListRow> rows,
    required Map<String, String> fieldTypes,
    this.itemKey,
    this.component,
    this.table,
  }) : rows = List.unmodifiable(rows),
       fieldTypes = Map.unmodifiable(fieldTypes);

  /// What the author called it (`items`).
  final String name;

  /// The path of the field that identifies an item, where the author gave a key.
  final String? itemKey;
  final String? component;

  /// The constant that holds its rows in the emitted code, where one does.
  final String? table;
  final Map<String, String> fieldTypes;
  final List<ListRow> rows;

  Iterable<Object> get rowIds => rows.map((r) => r.id);

  Map<String, Object?> toJson() => {
    'name': name,
    'itemKey': itemKey,
    'component': ?component,
    'table': ?table,
    'rowIds': [...rowIds],
    'fields': [
      for (final MapEntry(:key, :value) in fieldTypes.entries) {'path': key, 'type': value},
    ],
    'rows': [for (final r in rows) r.toJson()],
  };
}

/// A prop as its author declared it.
final class PropSchema {
  PropSchema({required this.name, this.type, this.defaultValue, Iterable<String> variants = const []})
    : variants = List.unmodifiable(variants);
  final String name;
  final String? type;
  final Object? defaultValue;
  final List<String> variants;

  Map<String, Object?> toJson() => {
    'name': name,
    'type': ?type,
    'default': ?defaultValue,
    if (variants.isNotEmpty) 'variants': variants,
  };
}

/// A callback prop, and what the component calls it with.
final class CallbackSchema {
  CallbackSchema({required this.name, Iterable<CallbackParam> params = const []}) : params = List.unmodifiable(params);
  final String name;
  final List<CallbackParam> params;

  Map<String, Object?> toJson() => {
    'name': name,
    'params': [for (final p in params) p.toJson()],
  };
}

/// An authored component the screen has instances of.
final class AuthoredComponentSchema {
  AuthoredComponentSchema({
    required this.name,
    required this.module,
    required this.widget,
    required this.instances,
    required Iterable<PropSchema> props,
    required Iterable<CallbackSchema> callbacks,
  }) : props = List.unmodifiable(props),
       callbacks = List.unmodifiable(callbacks);
  final String name;

  /// The file it is written in, relative to the site.
  final String? module;

  /// The class it was emitted as. Null where it is written out in place.
  final String? widget;
  final int instances;
  final List<PropSchema> props;
  final List<CallbackSchema> callbacks;

  Map<String, Object?> toJson() => {
    'name': name,
    'module': module,
    'widget': widget,
    'instances': instances,
    'props': [for (final p in props) p.toJson()],
    'callbacks': [for (final c in callbacks) c.toJson()],
  };
}

/// One control that calls an action.
final class ActionTrigger {
  const ActionTrigger({required this.nodeId, required this.binding, this.hop, this.list, this.item});
  final String? nodeId;
  final EventBinding binding;

  /// The component the control is in, and the prop it calls there.
  final CallbackHop? hop;

  /// The list the control is in an item of ([ListSchema.name]). An [item] is
  /// one of its rows: two lists may well have the same keys.
  final String? list;

  /// The list item the control is in, by its key.
  final Object? item;

  Map<String, Object?> toJson() => {
    'nodeId': ?nodeId,
    'event': binding.trigger.name,
    if (hop case final hop?) ...{'component': hop.owner, 'prop': hop.prop},
    'list': ?list,
    'item': ?item,
    'args': [
      for (final a in binding.args)
        if (a.isScalar) binding.originOf(a).toJson()..remove('from'),
    ],
  };
}

/// A callback parameter of the screen.
final class ActionSchema {
  ActionSchema({
    required this.name,
    required this.dartType,
    required Iterable<(String type, String name)> params,
    required Iterable<ActionTrigger> triggers,
  }) : params = List.unmodifiable(params),
       triggers = List.unmodifiable(triggers);
  final String name;
  final String dartType;
  final List<(String type, String name)> params;
  final List<ActionTrigger> triggers;

  Map<String, Object?> toJson() => {
    'name': name,
    'dartType': dartType,
    'params': [
      for (final (type, name) in params) {'name': name, 'type': type},
    ],
    'triggers': [for (final t in triggers) t.toJson()],
  };
}

/// State the screen keeps itself.
final class StateSchema {
  StateSchema({required this.state, required Iterable<String> setBy}) : setBy = List.unmodifiable(setBy);
  final ComponentState state;

  /// The elements that set it.
  final List<String> setBy;

  Map<String, Object?> toJson() => {
    'name': state.name,
    'component': state.owner,
    'type': switch (state.domain.nonNulls.firstOrNull) {
      bool() => 'boolean',
      num() => 'number',
      _ => 'string',
    },
    'initial': state.initial,
    'values': state.domain,
    'setBy': setBy,
  };
}

/// The view model of one screen.
final class ScreenContract {
  ScreenContract({
    required this.id,
    required this.className,
    required Iterable<FieldSchema> fields,
    required Iterable<ListSchema> repeatTables,
    required Iterable<AuthoredComponentSchema> componentSchemas,
    required Iterable<ActionSchema> actions,
    required Iterable<StateSchema> states,
  }) : fields = List.unmodifiable(fields),
       repeatTables = List.unmodifiable(repeatTables),
       componentSchemas = List.unmodifiable(componentSchemas),
       actions = List.unmodifiable(actions),
       states = List.unmodifiable(states);
  final String id;
  final String className;
  final List<FieldSchema> fields;
  final List<ListSchema> repeatTables;
  final List<AuthoredComponentSchema> componentSchemas;
  final List<ActionSchema> actions;
  final List<StateSchema> states;

  Map<String, Object?> toJson() => {
    'id': id,
    'className': className,
    'fields': [for (final f in fields) f.toJson()],
    'repeatTables': [for (final t in repeatTables) t.toJson()],
    'componentSchemas': [for (final c in componentSchemas) c.toJson()],
    'actions': [for (final a in actions) a.toJson()],
    'states': [for (final s in states) s.toJson()],
  };
}
