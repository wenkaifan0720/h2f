/// Components as their author wrote them: the declared interface of each, its
/// instances with their props, and what every control of an instance calls.
///
/// The frontends stamp this provenance (Pure UI-JSX, or a design tool's
/// importer). It never changes what a page looks like, only what the code
/// for it is called, where one widget ends, and how it is wired.
library;

/// What a prop holds, as far as its declaration says.
enum PropKind {
  string('String'),
  number('num'),
  boolean('bool'),
  array(null),
  object(null),
  node('Widget'),
  callback(null);

  const PropKind(this.dartType);

  /// Its Dart type, or null where the kind alone does not settle one.
  final String? dartType;

  static PropKind? parse(Object? name) => PropKind.values.asNameMap()[name];
}

/// A parameter of a declared callback prop (`onSelect: (id: string) => void`).
class CallbackParam {
  const CallbackParam(this.name, this.kind);
  final String name;
  final PropKind? kind;
  Map<String, Object?> toJson() => {'name': name, if (kind != null) 'type': kind!.name};
}

/// The declared interface, including optional props omitted at a call site.
class ComponentDeclaration {
  ComponentDeclaration.fromJson(Map j)
    : props = List<String>.from(j['props'] as List? ?? const []),
      callbacks = List<String>.from(j['callbacks'] as List? ?? const []),
      defaults = Map<String, Object?>.from(j['defaults'] as Map? ?? const {}),
      propTypes = {
        for (final e in (j['propTypes'] as Map? ?? const {}).entries)
          if (PropKind.parse(e.value) case final kind?) '${e.key}': kind,
      },
      variants = {
        for (final e in (j['variants'] as Map? ?? const {}).entries) '${e.key}': List<String>.from(e.value as List),
      },
      callbackParams = {
        for (final e in (j['callbackParams'] as Map? ?? const {}).entries)
          '${e.key}': [
            for (final p in (e.value as List).whereType<Map>())
              CallbackParam('${p['name']}', PropKind.parse(p['type'])),
          ],
      },
      source = j['source'] as String?;

  final List<String> props, callbacks;
  final Map<String, Object?> defaults;
  final Map<String, PropKind> propTypes;

  /// The values of each prop declared as one of several strings.
  final Map<String, List<String>> variants;
  final Map<String, List<CallbackParam>> callbackParams;
  final String? source;

  /// Whether [prop] is a flag the component looks different by.
  bool isFlag(String prop) => propTypes[prop] == PropKind.boolean || defaults[prop] is bool;
}

/// What fires an event.
enum EventTrigger { click, change, submit }

/// One argument a callback is called with.
class EventArg {
  const EventArg({this.path, this.kind, this.value, this.fromEvent = false, this.from});

  factory EventArg.fromJson(Map j) => EventArg(
    path: j['path'] as String?,
    kind: PropKind.parse(j['type']),
    value: j['value'],
    fromEvent: j['type'] == 'event',
    from: j['from'] as int?,
  );

  /// Where the author read it (`item.id`, `event.target.value`), or null for
  /// a value written out in the handler.
  final String? path;

  /// Null for a `null` ([isNull]) and for what the event itself carries.
  final PropKind? kind;
  final Object? value;

  /// Known only when the event fires: what a field now holds.
  final bool fromEvent;

  /// The argument of the hop before this one that is passed on unchanged.
  final int? from;

  /// Whether the author passed `null`, or a value that is null on the page read.
  bool get isNull => !fromEvent && kind == null && value == null;

  /// Whether code can pass it: a value, `null`, or what the event carries.
  bool get isScalar =>
      fromEvent || isNull || value is String || value is num || value is bool || kind?.dartType != null;

  /// Its type in the signature of a callback, where [isScalar]. What only a
  /// `null` says is [nullArgType], until another call says more ([commonType]).
  String dartType(String? eventType) => fromEvent
      ? eventType ?? 'String'
      : switch (value) {
          String() => 'String',
          num() => 'num',
          bool() => 'bool',
          _ => kind?.dartType == null ? nullArgType : '${kind!.dartType}?',
        };

  /// The name of a parameter that takes it: `itemId` for `item.id`.
  String get paramName {
    if (fromEvent) return (path?.endsWith('.checked') ?? false) ? 'checked' : 'value';
    final words = [
      for (final part in (path ?? '').split('.'))
        for (final w in part.split(RegExp('[^A-Za-z0-9]+')))
          if (w.isNotEmpty) w,
    ];
    // The variable of a loop says nothing (`t.id`).
    if (words.length > 1 && words.first.length == 1) words.removeAt(0);
    final kept = words.length > 2 ? words.sublist(words.length - 2) : words;
    final name = [
      for (final (i, w) in kept.indexed)
        i == 0 ? w[0].toLowerCase() + w.substring(1) : w[0].toUpperCase() + w.substring(1),
    ].join();
    return RegExp(r'^[a-z]').hasMatch(name) ? name : 'value';
  }

  Map<String, Object?> toJson() => {
    if (path != null) 'path': path,
    'type': fromEvent ? 'event' : kind?.name ?? 'null',
    if (value != null) 'value': value,
    if (from != null) 'from': from,
  };
}

/// One component a handler passes through: its declared callback prop and what
/// the component calls it with.
class CallbackHop {
  const CallbackHop({required this.owner, required this.prop, this.args = const []});
  factory CallbackHop.fromJson(Map j) =>
      CallbackHop(owner: '${j['owner']}', prop: '${j['prop']}', args: _args(j['args']));
  final String owner, prop;
  final List<EventArg> args;
  Map<String, Object?> toJson() => {
    'owner': owner,
    'prop': prop,
    'args': [for (final a in args) a.toJson()],
  };
}

List<EventArg> _args(Object? list) => [
  for (final a in (list as List? ?? const []).whereType<Map>()) EventArg.fromJson(a),
];

/// What a control does when it fires: the callback the screen exposes, what it
/// is called with, and the component props between the two, innermost first.
class EventBinding {
  const EventBinding({
    required this.trigger,
    required this.callback,
    this.args = const [],
    this.hops = const [],
    this.eventType,
    this.params,
  });

  static EventBinding? tryParse(Map j) {
    final trigger = EventTrigger.values.asNameMap()[j['event']];
    final callback = j['callback'];
    if (trigger == null || callback is! String || callback.isEmpty) return null;
    return EventBinding(
      trigger: trigger,
      callback: callback,
      args: _args(j['args']),
      hops: [for (final h in (j['hops'] as List? ?? const []).whereType<Map>()) CallbackHop.fromJson(h)],
    );
  }

  final EventTrigger trigger;
  final String callback;
  final List<EventArg> args;
  final List<CallbackHop> hops;

  /// The Dart type of what the event itself carries: the text of a field, the
  /// state of a check box. Null for a tap.
  final String? eventType;

  /// What the callback takes, in order, where the arguments were left out
  /// ([signed]).
  final List<CallbackArgument>? params;
  bool get isSignature => params != null;

  /// The same handler without what any one control calls it with, so that the
  /// items of a list share it.
  EventBinding signed(List<CallbackArgument> params) => EventBinding(
    trigger: trigger,
    callback: callback,
    hops: [for (final h in hops) CallbackHop(owner: h.owner, prop: h.prop)],
    eventType: eventType,
    params: params,
  );

  /// [arg] of the callback as the innermost component that passed it wrote it.
  EventArg originOf(EventArg arg) {
    var out = arg;
    for (var at = hops.length - 1; at >= 0; at--) {
      final before = hops[at].args;
      if (out.from == null || out.from! >= before.length) break;
      out = before[out.from!];
    }
    return out;
  }

  /// Which argument of `hops[hop]` ends up as [arg] of the callback, or null
  /// where a component between the two wrote the value.
  int? argIndex(int hop, EventArg arg) {
    var out = arg;
    for (var at = hops.length - 1; at > hop; at--) {
      if (out.from == null || out.from! >= hops[at].args.length) return null;
      out = hops[at].args[out.from!];
    }
    return out.from;
  }

  /// What the callback prop of the component [owner] is called with, or null
  /// where the handler never passes through that component.
  CallbackHop? hopOf(String owner) => hops.where((h) => h.owner == owner).firstOrNull;

  Map<String, Object?> toJson() => {
    'event': trigger.name,
    'callback': callback,
    'args': [for (final a in args) a.toJson()],
    'hops': [for (final h in hops) h.toJson()],
  };
}

/// One parameter of a callback. Its place among the others is what it is known
/// by: the name only tells whoever writes the handler what to expect.
typedef CallbackArgument = (String type, String name);

/// The type of a parameter every call so far passes `null` for.
const nullArgType = 'Object?';

/// The type of a parameter that is an [a] in one call and a [b] in another:
/// one type, nullable where either is. Null where they have none in common.
String? commonType(String a, String b) {
  if (a == b) return a;
  String bare(String t) => t.endsWith('?') ? t.substring(0, t.length - 1) : t;
  if (a == nullArgType) return '${bare(b)}?';
  if (b == nullArgType || bare(a) == bare(b)) return '${bare(a)}?';
  return null;
}

/// The callbacks of a screen, each known by its name and the types it is
/// called with. What its parameters are called tells no two of them apart, and
/// a `null` in one call goes with the value another passes in its place.
class CallbackSignatures {
  /// The callbacks [calls] come to: the name of each, and what one control
  /// calls it with.
  CallbackSignatures(Iterable<(String callback, List<CallbackArgument> params)> calls) {
    final all = calls.toList();
    bool says(List<CallbackArgument> params) => params.every((p) => p.$1 != nullArgType);
    // A `null` fits several callbacks. Those that say what they take come first.
    for (final (callback, params) in [...all.where((c) => says(c.$2)), ...all.where((c) => !says(c.$2))]) {
      final known = _byName[callback] ??= [];
      final at = known.indexWhere((k) => _common(k, params) != null);
      if (at < 0) {
        known.add(params);
      } else {
        known[at] = _common(known[at], params)!;
      }
    }
  }

  final _byName = <String, List<List<CallbackArgument>>>{};

  /// What [callback] takes wherever it is called, for a call with [params].
  List<CallbackArgument> of(String callback, List<CallbackArgument> params) =>
      _byName[callback]?.where((k) => _common(k, params) != null).firstOrNull ?? params;

  static List<CallbackArgument>? _common(List<CallbackArgument> known, List<CallbackArgument> params) {
    if (known.length != params.length) return null;
    final out = <CallbackArgument>[];
    for (final (i, (type, name)) in known.indexed) {
      final common = commonType(type, params[i].$1);
      if (common == null) return null;
      out.add((common, name));
    }
    return out;
  }
}

/// The type of a callback prop called with [params].
String callbackType(List<CallbackArgument> params) => switch (params) {
  [] => 'VoidCallback?',
  [(final type, _)] => 'ValueChanged<$type>?',
  _ => 'void Function(${params.map((p) => '${p.$1} ${p.$2}').join(', ')})?',
};

/// The `key` of one item of a list, which no reordering changes.
class ItemKey {
  const ItemKey(this.value, {this.path});
  static ItemKey? tryParse(Object? j) => j is Map && (j['value'] is String || j['value'] is num)
      ? ItemKey(j['value'] as Object, path: j['path'] as String?)
      : null;
  final Object value;

  /// The field it is read from (`item.id`).
  final String? path;
  Map<String, Object?> toJson() => {if (path != null) 'path': path, 'value': value};
}

/// A bounded `useState` of a component instance. Each value it can take but
/// the one at rest is a `:checked` state key of the page.
class ComponentState {
  const ComponentState({required this.name, required this.owner, required this.initial, required this.values});
  factory ComponentState.fromJson(Map j) => ComponentState(
    name: '${j['name']}',
    owner: '${j['owner']}',
    initial: j['initial'],
    values: [
      for (final v in (j['values'] as List? ?? const []).whereType<Map>()) (value: v['value'], key: '${v['key']}'),
    ],
  );
  final String name, owner;
  final Object? initial;
  final List<({Object? value, String key})> values;

  /// Every value it takes, the one at rest first.
  List<Object?> get domain => {initial, for (final v in values) v.value}.toList();

  Map<String, Object?> toJson() => {
    'name': name,
    'owner': owner,
    'initial': initial,
    'values': [
      for (final v in values) {'value': v.value, 'key': v.key},
    ],
  };
}

/// Explicit component provenance metadata stamped by structured UI frontends
/// (such as Pure UI-JSX, Paper, Figma, or Pencil importers).
class ComponentMeta {
  const ComponentMeta({
    this.name,
    this.chain = const [],
    this.frames = const [],
    this.bind = const {},
    this.cond = const [],
    this.owner,
    this.slotOwner,
    this.props = const {},
    this.callbacks = const [],
    this.repeat,
    this.itemOf,
    this.itemKey,
    this.slot,
    this.sourceModule,
  });

  final String? name;
  final List<String> chain;

  /// Ordered outermost first. Older readers only supplied [name] and [chain].
  final List<ComponentMeta> frames;
  final Map<String, String> bind;
  final List<String> cond;
  final String? owner, slotOwner;
  final Map<String, Object?> props;
  final List<String> callbacks;
  final String? repeat;
  final String? itemOf;
  final ItemKey? itemKey;
  final String? slot;
  final String? sourceModule;

  factory ComponentMeta.fromJson(Map j, {bool frame = false}) => ComponentMeta(
    frames: [
      if (!frame && j['frames'] is List)
        for (final f in (j['frames'] as List).whereType<Map>())
          if (f['name'] is String) ComponentMeta.fromJson(f, frame: true),
    ],
    bind: {
      if (j['bind'] is Map)
        for (final e in (j['bind'] as Map).entries)
          if (e.value is String) '${e.key}': e.value as String,
    },
    cond: [if (j['cond'] is List) ...(j['cond'] as List).whereType<String>()],
    owner: j['owner'] as String?,
    slotOwner: j['slotOwner'] as String?,
    name: j['name'] as String?,
    chain: [for (final c in (j['chain'] as List? ?? const [])) '$c'],
    props: Map<String, Object?>.from(j['props'] as Map? ?? const {}),
    callbacks: [for (final c in (j['callbacks'] as List? ?? const [])) '$c'],
    repeat: (j['repeat'] ?? j['list']) as String?,
    itemOf: (j['itemOf'] ?? j['item']) as String?,
    itemKey: ItemKey.tryParse(j['itemKey']),
    slot: j['slot'] as String?,
    sourceModule: (j['sourceModule'] ?? j['source']) as String?,
  );

  Map<String, Object?> toJson() => {
    if (name != null) 'name': name,
    if (chain.isNotEmpty) 'chain': chain,
    if (frames.isNotEmpty)
      'frames': [
        for (final f in frames)
          {
            'name': f.name,
            'props': f.props,
            'callbacks': f.callbacks,
            if (f.sourceModule != null) 'source': f.sourceModule,
            if (f.owner != null) 'owner': f.owner,
            if (f.bind.isNotEmpty) 'bind': f.bind,
            if (f.cond.isNotEmpty) 'cond': f.cond,
          },
      ],
    if (bind.isNotEmpty) 'bind': bind,
    if (cond.isNotEmpty) 'cond': cond,
    if (owner != null) 'owner': owner,
    if (slotOwner != null) 'slotOwner': slotOwner,
    if (props.isNotEmpty) 'props': props,
    if (callbacks.isNotEmpty) 'callbacks': callbacks,
    if (repeat != null) 'repeat': repeat,
    if (itemOf != null) 'itemOf': itemOf,
    if (itemKey != null) 'itemKey': itemKey!.toJson(),
    if (slot != null) 'slot': slot,
    if (sourceModule != null) 'sourceModule': sourceModule,
  };
}
