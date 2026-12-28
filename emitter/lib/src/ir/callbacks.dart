part of '../emitter.dart';

/// Authored event handlers, from the element that fires one to the callback
/// the screen exposes.
///
/// A control is lowered to one [Tap] that stands for its callback, whatever
/// that is called with: components that call back alike are then alike. Once
/// the shared components are known, [_wireCallbacks] writes the call itself
/// (`() => onSelect?.call(itemId)`), before a screen's own widgets are made, so
/// that an argument is a parameter of a widget as any other text is.
extension _AuthoredEvents on Emitter {
  static String _callbackName(String name) =>
      name.startsWith('on') && name.length > 2 ? name : 'on${Emitter._cap(name)}';

  /// The element that fires a [Tap], and on what.
  static final _firedBy = Expando<(String?, EventTrigger)>('what fires a callback');

  /// What fires a callback in the code of a screen, and the callbacks it has.
  static final _wiring = Expando<({Set<(String?, EventTrigger)> fired, CallbackSignatures signatures})>(
    'the callbacks of a screen',
  );

  /// The callback the author gave [n] for [trigger], or null where there is none.
  Tap? _authoredTap(Node n, EventTrigger trigger) {
    final Tap tap;
    if (n.eventOn(trigger) case final b?) {
      tap = Tap('', _callbackName(b.callback), explicit: true, binding: _resolveEvent(n, b));
    } else if (trigger == EventTrigger.click && _hasExplicitCallback(n)) {
      tap = Tap('', _tapName(n), explicit: true);
    } else {
      return null;
    }
    _firedBy[tap] = (n.id, trigger);
    return tap;
  }

  /// Whether the code of the screen has a control for [n] that fires on
  /// [trigger]. One that is never shown, is disabled or is only drawn has none.
  bool _fires(Node n, EventTrigger trigger) => _wiring[this]?.fired.contains((n.id, trigger)) ?? false;

  /// What the callback [tap] ends in takes wherever the screen calls it.
  List<CallbackArgument> _paramsOf(Tap tap) {
    final b = tap.binding;
    final params = b == null ? const <CallbackArgument>[] : b.params ?? _signature(b);
    return _wiring[this]?.signatures.of(tap.role, params) ?? params;
  }

  /// What a press of [n] calls: the authored callback, or a placeholder.
  Tap _pressTap(Node n) => _authoredTap(n, EventTrigger.click) ?? Tap(n.id ?? '', _tapName(n));

  /// What submits the form [button] is in: its own callback and the form's.
  X _submitTap(Node button, Node form) {
    final own = _authoredTap(button, EventTrigger.click), submit = _authoredTap(form, EventTrigger.submit);
    if (own == null || submit == null) return own ?? submit ?? _pressTap(button);
    return _callbackPair(_calls(own), _calls(submit));
  }

  /// Both of two calls, in order.
  static X _callbackPair(X first, X second, {String params = ''}) =>
      Fn(params, Call(callbackSequence, pos: [first, second], ctorConst: false));

  static X _calls(Tap tap) => Call(invokeCallback, pos: [tap], ctorConst: false);

  /// The callback of a field that tells its value each time it changes.
  X? _changeTap(Node n) => _authoredTap(n, EventTrigger.change);

  /// Enter in a text field submits its form, as in a browser.
  X? _enterTap(Node n) {
    if (n.tag != 'input') return null;
    final form = _enclosingForm(n);
    final submit = form == null ? null : _authoredTap(form, EventTrigger.submit);
    return submit == null ? null : Fn('_', _calls(submit));
  }

  /// [child] pressed calls [onTap]. Under a [link] the pointer is a hand.
  X _pressable(X onTap, X child, {bool link = false}) {
    final gesture = Call(
      'GestureDetector',
      named: {if (link) 'behavior': const Lit('HitTestBehavior.translucent'), 'onTap': onTap, 'child': child},
      ctorConst: false,
    );
    return link ? _handCursor(gesture) : gesture;
  }

  static X _handCursor(X child) => Call(
    'MouseRegion',
    named: {'cursor': const Lit('SystemMouseCursors.click'), 'opaque': const Lit('false'), 'child': child},
    ctorConst: false,
  );

  /// What the state [n] sets on a press tells besides: the new value of a check
  /// box to its own handler, or that the control was pressed.
  X? _toggleTap(Node n, String key) {
    // Pressing a label is pressing its check box.
    final control = n.tag == 'label' ? _byId[key.split(':').first] : n;
    if (control != null && _changeTap(control) != null) return _changeTap(control);
    final press = _authoredTap(n, EventTrigger.click);
    return press == null ? null : Fn('_', _calls(press));
  }

  /// The place of a handler on a check box its author left alone.
  Tap _changePlaceholder(Node n) => Tap(n.id!, '${_tapName(n)}Changed', args: 'checked', type: 'ValueChanged<bool>?');

  /// [child] pressed runs [onTap], which changes a state. [hasClick] where the
  /// pointer over it is a hand already.
  X _statePress(X onTap, X child, {bool hasClick = false}) {
    final gesture = Call(
      'GestureDetector',
      named: {'behavior': const Lit('HitTestBehavior.opaque'), 'onTap': onTap, 'child': child},
      ctorConst: false,
    );
    return hasClick ? gesture : _handCursor(gesture);
  }

  /// Writes every press as css_box's `TapAction`, which has the hand, the
  /// keyboard and the focus of a button. One in a `Focus` of its own, for the
  /// ring its page draws, keeps to the pointer.
  void _compactPresses() {
    if (!options.useCssBoxRuntime || options.keys || options.referenceOnly) return;
    _tree = _withTapActions(_tree!, const {});
    for (final d in _defs) {
      d.body = _withTapActions(d.body, d.subst);
    }
  }

  X _withTapActions(X root, Map<X, X> subst) {
    final focused = Set<X>.identity();
    void find(X x, bool inFocus, Set<X> seen) {
      if (subst.containsKey(x) || !seen.add(x)) return;
      if (x is Call) {
        if (inFocus && _pressOf(x) != null) {
          focused.add(x);
          if (x.named['child'] case final Call gesture when x.name == 'MouseRegion') focused.add(gesture);
          inFocus = false;
        } else if (_focusWidgets.contains(x.name)) {
          inFocus = true;
          seen = Set<X>.identity();
        }
      }
      x.forEachChild((child) => find(child, inFocus, seen));
    }

    find(root, false, Set<X>.identity());
    return rewriteTree(
      root,
      (_) => null,
      protected: subst.keys.toSet(),
      onCopyRef: _inheritRefOrigin,
      after: (before, x) {
        if (x is! Call || focused.contains(before)) return x;
        final press = _pressOf(x);
        if (press == null) return x;
        return _LocalStatefulWidgets._withKeyOf(
          x,
          Call('TapAction', named: {'onTap': press.$1, 'child': press.$2}, ctorConst: false),
        );
      },
    );
  }

  static const _focusWidgets = {
    'Focus',
    'FocusableActionDetector',
    'FocusState',
    'FocusWithin',
    '_FocusState',
    '_FocusWithin',
  };

  /// What [c] calls when pressed, and what it holds, where it is nothing but a
  /// press: a link's, a state's or an authored callback.
  static (X, X)? _pressOf(Call c) {
    var gesture = c;
    final hand = c.name == 'MouseRegion';
    if (hand) {
      final named = c.named;
      if (named['child'] case final Call child when child.name == 'GestureDetector') {
        gesture = child;
      } else {
        return null;
      }
      if (named.keys.any((k) => !const {'key', 'cursor', 'opaque', 'child'}.contains(k))) return null;
      if (named['cursor'] case Lit(code: 'SystemMouseCursors.click')) {
      } else {
        return null;
      }
    }
    if (gesture.name != 'GestureDetector') return null;
    if (gesture.named.keys.any((k) => !const {'key', 'behavior', 'onTap', 'child'}.contains(k))) return null;
    if (gesture.named['behavior'] case Lit(code: 'HitTestBehavior.deferToChild')) return null;
    final child = gesture.named['child'];
    if (child == null) return null;
    return switch (gesture.named['onTap']) {
      final Tap tap when tap.explicit => (Fn('', _calls(tap)), child),
      final Fn fn when hand || anyInTree(fn, (x) => x is Tap && x.explicit) => (fn, child),
      final Lit code when hand && code.code.startsWith('() ') => (code, child),
      _ => null,
    };
  }

  /// [b] with every argument a value that code can pass: a field's event is its
  /// new value, and an item of a list is known by its key.
  EventBinding _resolveEvent(Node n, EventBinding b) {
    final kind = n.tag == 'input' ? (n.attrs['type'] ?? 'text').toLowerCase() : n.tag;
    final eventType = b.trigger != EventTrigger.change
        ? null
        : switch (kind) {
            'checkbox' || 'radio' => 'bool',
            'range' => 'double',
            _ => 'String',
          };
    Node? item = n;
    while (item != null && item.component?.itemKey == null) {
      item = item.parent;
    }
    final key = item?.component?.itemKey;
    final keyPath = key?.path?.split('.');

    bool isItem(EventArg a) {
      final path = a.path;
      if (path == null || keyPath == null || keyPath.length < 2) return false;
      if (path == keyPath.take(keyPath.length - 1).join('.')) return true;
      for (Node? at = n; at != null; at = at.parent) {
        if (at.component?.props['$path.${keyPath.last}'] == key!.value) return true;
        if (identical(at, item)) break;
      }
      return false;
    }

    EventArg resolve(EventArg a, PropKind? declared) {
      if (a.fromEvent) {
        // The value of a radio button or a check box is not what changes.
        if ((kind == 'radio' || kind == 'checkbox') && (a.path?.endsWith('.value') ?? false)) {
          return EventArg(path: n.attrs['name'], kind: PropKind.string, value: n.attrs['value'] ?? 'on', from: a.from);
        }
        return a;
      }
      if (a.isScalar && !a.isNull) return a;
      if (key != null && isItem(a)) {
        final value = key.value;
        return EventArg(
          path: '${a.path}.${keyPath!.last}',
          kind: value is String ? PropKind.string : PropKind.number,
          value: value,
          from: a.from,
        );
      }
      return a.kind == null && declared?.dartType != null && declared != PropKind.node
          ? EventArg(path: a.path, kind: declared, from: a.from)
          : a;
    }

    List<EventArg> all(List<EventArg> args, List<CallbackParam>? declared) => [
      for (final (i, a) in args.indexed) resolve(a, declared != null && i < declared.length ? declared[i].kind : null),
    ];
    final last = b.hops.lastOrNull;
    List<CallbackParam>? params(CallbackHop h) => page.componentDeclaration(h.owner)?.callbackParams[h.prop];
    return EventBinding(
      trigger: b.trigger,
      callback: b.callback,
      args: all(b.args, last == null ? null : params(last)),
      hops: [for (final h in b.hops) CallbackHop(owner: h.owner, prop: h.prop, args: all(h.args, params(h)))],
      eventType: eventType,
    );
  }

  /// Writes the arguments of every authored callback at the control that calls it.
  void _wireCallbacks() {
    _wiring[this] = null;
    if (_elements.every((n) => n.events.isEmpty && !_hasExplicitCallback(n))) return;
    final fired = <(String?, EventTrigger)>{}, calls = <(String, List<CallbackArgument>)>[];
    walkTree(_tree!, (x) {
      if (x is Tap && x.explicit) {
        if (_firedBy[x] case final at?) fired.add(at);
        calls.add((x.role, _paramsOf(x)));
      }
      return true;
    });
    _wiring[this] = (fired: fired, signatures: CallbackSignatures(calls));
    if (_elements.every((n) => n.events.isEmpty)) return;
    _tree = rewriteTree(
      _tree!,
      (_) => null,
      onCopyRef: _inheritRefOrigin,
      after: (_, x) {
        if (x is! Call) return x;
        // A handler a component was given ([_forwarded]) has its arguments.
        if (x case Call(name: invokeCallback, pos: [final Tap tap], :final named) when named.isNotEmpty) {
          final target = _wired(tap);
          return identical(target, tap) ? x : _invocation(target, _paramsOf(tap), named.values);
        }
        final wired = {for (final e in x.named.entries) e.key: _wired(e.value)};
        return x.named.entries.every((e) => identical(e.value, wired[e.key])) ? x : x.rebuild(named: wired);
      },
    );
    _collectRefs();
  }

  /// [handler] with the arguments of the callback it stands for written out.
  X _wired(X handler) {
    switch (handler) {
      case Tap(binding: final b?) when b.isSignature:
        final target = _screenTap(handler, _paramsOf(handler));
        return target.type == handler.type && target.args == handler.args ? handler : target;
      case Tap(binding: final b?) when _carriesArgs(b):
        final args = _scalars(b), params = _paramsOf(handler);
        final target = _screenTap(handler, params);
        if (b.eventType != null && args.length == 1 && args.single.fromEvent) return target;
        if (b.eventType == null && args.isEmpty) return target;
        return Fn(
          b.eventType == null ? '' : (args.any((a) => a.fromEvent) ? 'value' : '_'),
          _invocation(target, params, args.map(_argCode)),
        );
      case Fn(:final params, body: Call(name: invokeCallback, pos: [final Tap tap], named: final named))
          when named.isEmpty:
        final call = _wired(tap);
        return switch (call) {
          Tap() when identical(call, tap) => handler,
          Tap() => Fn(params, Call(invokeCallback, pos: [call], ctorConst: false)),
          Fn() => Fn(params, call.body),
          _ => handler,
        };
      case Fn(:final params, body: Call(name: callbackSequence, :final pos)):
        X part(X x) => (_wired(Fn(params, x)) as Fn).body;
        final next = [for (final x in pos) part(x)];
        for (final (i, x) in next.indexed) {
          if (!identical(x, pos[i])) return Fn(params, Call(callbackSequence, pos: next, ctorConst: false));
        }
        return handler;
      default:
        return handler;
    }
  }

  /// The callback of the screen that [tap], or a handler it stands for, ends in.
  static Tap _screenTap(Tap tap, List<CallbackArgument> params) {
    final target = Tap(
      '',
      tap.role,
      type: callbackType(params),
      args: params.map((p) => p.$2).join(', '),
      explicit: true,
      binding: tap.binding!.signed(params),
    );
    _firedBy[target] = _firedBy[tap];
    return target;
  }

  /// The callback of the screen that [tap] ends in, as [tap] alone calls it.
  /// [_wireCallbacks] gives it what the others call it with.
  static Tap _target(Tap tap) => switch (tap.binding) {
    final b? when _carriesArgs(b) => _screenTap(tap, _signature(b)),
    _ => tap,
  };

  /// [target] called with [args], one for each of its [params] and in their
  /// order. No two of the [params] go by one name ([_named]), so none of the
  /// [args] takes the place of another.
  static Call _invocation(X target, List<CallbackArgument> params, Iterable<X> args) {
    final named = Map.fromIterables(params.map((p) => p.$2), args);
    assert(named.length == params.length, 'two parameters of one name: $params');
    return Call(invokeCallback, pos: [target], named: named, ctorConst: false);
  }

  /// What a component calling `hops[hop]` of [tap] with [passed] is given for
  /// it: the screen's own callback, or a closure where that one takes something
  /// else.
  static X _forwarded(Tap tap, int hop, List<CallbackArgument> passed) {
    final b = tap.binding!, args = _scalars(b);
    final from = [for (final a in args) b.argIndex(hop, a)];
    final params = _named([
      for (final (i, a) in args.indexed)
        from[i] == null ? (a.dartType(b.eventType), b.originOf(a).paramName) : passed[from[i]!],
    ]);
    final target = _screenTap(tap, params);
    final asPassed = from.length == passed.length && from.indexed.every((e) => e.$1 == e.$2);
    if (asPassed) return target;
    return Fn(
      [for (final (i, p) in passed.indexed) from.contains(i) ? p.$2 : '_'].join(', '),
      _invocation(target, params, [
        for (final (i, a) in args.indexed) from[i] == null ? _argCode(a) : Param(passed[from[i]!].$2),
      ]),
    );
  }

  /// The arguments of [b] that code can pass.
  static List<EventArg> _scalars(EventBinding b) => [
    for (final a in b.args)
      if (a.isScalar) a,
  ];

  /// The parameters of the callback [b] calls, as [b] calls it.
  static List<CallbackArgument> _signature(EventBinding b) =>
      _named([for (final a in _scalars(b)) (a.dartType(b.eventType), b.originOf(a).paramName)]);

  /// [params], each with a name that is free where all of them are declared.
  static List<CallbackArgument> _named(List<CallbackArgument> params) {
    final used = <String>{};
    return [for (final (type, name) in params) (type, _freeName(name, used))];
  }

  /// [name], or one made of it where Dart or [used] has it. It is used then.
  static String _freeName(String name, Set<String> used) {
    final base = Emitter._reservedParams.contains(name) ? '${name}Value' : name;
    var candidate = base;
    for (var i = 1; used.contains(candidate); i++) {
      candidate = '$base${Emitter._alphaSuffix(i)}';
    }
    used.add(candidate);
    return candidate;
  }

  /// Whether [b] still holds what its control passes. A signature does not.
  static bool _carriesArgs(EventBinding b) =>
      !b.isSignature && (b.eventType != null || b.args.isNotEmpty || b.hops.any((h) => h.args.isNotEmpty));

  static X _argCode(EventArg a) => a.fromEvent
      ? Param('value')
      : switch (a.value) {
          final String s => Lit.string(s),
          final value => Lit('$value'),
        };
}
