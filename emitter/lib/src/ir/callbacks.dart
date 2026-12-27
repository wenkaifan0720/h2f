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

  /// The callback the author gave [n] for [trigger], or null where there is none.
  Tap? _authoredTap(Node n, EventTrigger trigger) {
    if (n.eventOn(trigger) case final b?) {
      return Tap('', _callbackName(b.callback), explicit: true, binding: _resolveEvent(n, b));
    }
    return trigger == EventTrigger.click && _hasExplicitCallback(n) ? Tap('', _tapName(n), explicit: true) : null;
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
        // The value of a radio button is not what changes.
        if (kind == 'radio' && (a.path?.endsWith('.value') ?? false)) {
          return EventArg(path: n.attrs['name'], kind: PropKind.string, value: n.attrs['value'] ?? 'on', from: a.from);
        }
        return a;
      }
      if (a.isScalar) return a;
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
    if (_elements.every((n) => n.events.isEmpty)) return;
    _tree = rewriteTree(
      _tree!,
      (_) => null,
      onCopyRef: _inheritRefOrigin,
      after: (_, x) {
        if (x is! Call) return x;
        final wired = {for (final e in x.named.entries) e.key: _wired(e.value)};
        return x.named.entries.every((e) => identical(e.value, wired[e.key])) ? x : x.rebuild(named: wired);
      },
    );
    _collectRefs();
  }

  /// [handler] with the arguments of the callback it stands for written out.
  static X _wired(X handler) {
    switch (handler) {
      case Tap(binding: final b?) when _carriesArgs(b):
        final args = _scalars(b), signature = _signature(b);
        final target = Tap(
          '',
          handler.role,
          type: callbackType(signature),
          args: signature.map((p) => p.$2).join(', '),
          explicit: true,
          binding: b.signature,
        );
        if (b.eventType != null && args.length == 1 && args.single.fromEvent) return target;
        if (b.eventType == null && args.isEmpty) return target;
        return Fn(
          b.eventType == null ? '' : (args.any((a) => a.fromEvent) ? 'value' : '_'),
          Call(
            invokeCallback,
            pos: [target],
            named: {for (final (i, a) in args.indexed) signature[i].$2: _argCode(a)},
            ctorConst: false,
          ),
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

  /// What a component calling `hops[hop]` with [passed] is given for it: the
  /// screen's own callback, or a closure where that one takes something else.
  static X _forwarded(EventBinding b, int hop, List<(String, String)> passed) {
    final args = _scalars(b);
    final from = [for (final a in args) b.argIndex(hop, a)];
    final signature = [
      for (final (i, a) in args.indexed)
        from[i] == null ? (a.dartType(b.eventType), _argName(b, args, i)) : passed[from[i]!],
    ];
    final target = Tap(
      '',
      _callbackName(b.callback),
      type: callbackType(signature),
      args: signature.map((p) => p.$2).join(', '),
      explicit: true,
      binding: b.signature,
    );
    final asPassed = from.length == passed.length && from.indexed.every((e) => e.$1 == e.$2);
    if (asPassed) return target;
    return Fn(
      [for (final (i, p) in passed.indexed) from.contains(i) ? p.$2 : '_'].join(', '),
      Call(
        invokeCallback,
        pos: [target],
        named: {
          for (final (i, a) in args.indexed)
            signature[i].$2: from[i] == null ? _argCode(a) : Param(passed[from[i]!].$2),
        },
        ctorConst: false,
      ),
    );
  }

  /// The arguments of [b] that code can pass.
  static List<EventArg> _scalars(EventBinding b) => [
    for (final a in b.args)
      if (a.isScalar) a,
  ];

  /// The parameters of the callback [b] calls.
  static List<(String, String)> _signature(EventBinding b) {
    final args = _scalars(b);
    return [for (final (i, a) in args.indexed) (a.dartType(b.eventType), _argName(b, args, i))];
  }

  /// The callback of the screen that [tap] ends in, with its type.
  static Tap _target(Tap tap) => switch (_wired(tap)) {
    final Tap t => t,
    Fn(body: Call(pos: [final Tap t])) => t,
    _ => tap,
  };

  /// Whether [b] still holds what its control passes. A signature does not.
  static bool _carriesArgs(EventBinding b) =>
      !b.isSignature && (b.eventType != null || b.args.isNotEmpty || b.hops.any((h) => h.args.isNotEmpty));

  static X _argCode(EventArg a) => a.fromEvent
      ? Param('value')
      : switch (a.value) {
          final String s => Lit.string(s),
          final value => Lit('$value'),
        };

  static String _argName(EventBinding b, List<EventArg> args, int index) {
    final names = <String>[];
    for (final a in args.take(index + 1)) {
      final base = b.originOf(a).paramName;
      final whole = Emitter._reservedParams.contains(base) ? '${base}Value' : base;
      names.add(names.contains(whole) ? '$whole${Emitter._alphaSuffix(names.length)}' : whole);
    }
    return names.last;
  }
}
