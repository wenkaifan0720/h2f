/// Source templates for emitted helper widgets and string interpolation cleanup.
library;

import '../defaults.dart' show stripDartStringsAndComments;

final keyframeDriverSource = _keyframeDriverSource(public: false);
final publicKeyframeDriverSource = _keyframeDriverSource(public: true);

String _keyframeDriverSource({required bool public}) {
  final name = public ? 'KeyframeDriver' : '_KeyframeDriver';
  final ignore = public ? '' : ' // ignore: unused_element_parameter';
  final doc = public ? '/// Drives a CSS `@keyframes` animation timeline with delay, repeat, and reduced-motion support.\n' : '';
  return '''
${doc}class $name extends StatefulWidget {
  const $name({${public ? '\n    super.key,' : ''}
    required this.duration,
    this.delay = Duration.zero,$ignore
    this.iterations = -1,$ignore
    this.reverse = false,$ignore
    this.alternate = false,$ignore
    this.paused = false,$ignore
    this.restValue = 0.0,$ignore
    this.child,$ignore
    required this.builder,
  });

  final Duration duration;
  final Duration delay;
  final int iterations;
  final bool reverse;
  final bool alternate;
  final bool paused;
  final double restValue;
  final Widget? child;
  final Widget Function(BuildContext context, Animation<double> anim, Widget? child) builder;

  @override
  State<$name> createState() => _KeyframeDriverState();
}

class _KeyframeDriverState extends State<$name> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _delayTimer;
  var _remaining = 0;
  var _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration, value: widget.reverse ? 1.0 : 0.0);
    if (widget.iterations > 1) {
      _controller.addStatusListener((status) {
        if ((status != AnimationStatus.completed && status != AnimationStatus.dismissed) || --_remaining <= 0) return;
        if (widget.alternate) {
          status == AnimationStatus.completed ? _controller.reverse() : _controller.forward();
        } else {
          widget.reverse ? _controller.reverse(from: 1.0) : _controller.forward(from: 0.0);
        }
      });
    }
  }

  void _start() {
    if (widget.paused) return;
    if (widget.iterations < 0) {
      _controller.repeat(reverse: widget.alternate);
      return;
    }
    _remaining = widget.iterations;
    widget.reverse ? _controller.reverse(from: 1.0) : _controller.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _delayTimer?.cancel();
      _controller
        ..stop()
        ..value = widget.restValue;
      return;
    }
    if (_started) return;
    _started = true;
    if (widget.delay > Duration.zero) {
      _delayTimer = Timer(widget.delay, () {
        if (mounted) _start();
      });
    } else {
      _start();
    }
  }

  @override
  void didUpdateWidget(covariant $name oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.paused == oldWidget.paused) return;
    if (widget.paused) {
      _controller.stop(canceled: false);
    } else if (!MediaQuery.disableAnimationsOf(context)) {
      _start();
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) => widget.builder(context, _controller, child),
    );
  }
}''';
}

/// Returns true when any `_Interact(...)` call in [sources] passes a top-level
/// `cursor:` named argument (ignoring nested `cursor:` args inside `builder:`).
bool interactCallsPassCursor(Iterable<String> sources) {
  final callRx = RegExp(r'\b_Interact\s*\(');
  final cursorArgRx = RegExp(r'cursor\s*:');
  for (final raw in sources) {
    if (!raw.contains('_Interact(')) continue;
    final src = stripDartStringsAndComments(raw);
    for (final m in callRx.allMatches(src)) {
      var depth = 1;
      var i = m.end;
      var atArgStart = true;
      while (i < src.length && depth > 0) {
        final cu = src.codeUnitAt(i);
        if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D) {
          i++;
          continue;
        }
        if (depth == 1 && atArgStart && cursorArgRx.matchAsPrefix(src, i) != null) {
          return true;
        }
        if (cu == 0x28 || cu == 0x5B || cu == 0x7B) {
          depth++;
          atArgStart = false;
        } else if (cu == 0x29 || cu == 0x5D || cu == 0x7D) {
          depth--;
          atArgStart = false;
        } else if (depth == 1 && cu == 0x2C) {
          atArgStart = true;
        } else {
          atArgStart = false;
        }
        i++;
      }
    }
  }
  return false;
}

String interactHelperSource({required bool withCursor, bool public = false}) {
  final name = public ? 'Interact' : '_Interact';
  return [
  if (public) '/// Tracks hover and pointer-press state for interactive elements.',
  'class $name extends StatefulWidget {',
  '  const $name({${public ? "super.key, " : ""}${withCursor ? "this.cursor = MouseCursor.defer, " : ""}required this.builder});',
  '',
  if (withCursor) '  final MouseCursor cursor;',
  '  final Widget Function(BuildContext context, bool hovered, bool pressed) builder;',
  '',
  '  @override',
  '  State<$name> createState() => _InteractState();',
  '}',
  '',
  'class _InteractState extends State<$name> {',
  '  var _hovered = false;',
  '  var _pressed = false;',
  '  final _devices = <int>{};',
  '  final _pointers = <int>{};',
  '  var _disposed = false;',
  '',
  '  void _releasePointer(int pointer) {',
  '    if (!_pointers.remove(pointer) || _disposed || !mounted) {',
  '      return;',
  '    }',
  '    if (_pointers.isEmpty) {',
  '      setState(() => _pressed = false);',
  '    }',
  '  }',
  '',
  '  @override',
  '  void dispose() {',
  '    _disposed = true;',
  '    _devices.clear();',
  '    _pointers.clear();',
  '    super.dispose();',
  '  }',
  '',
  '  @override',
  '  Widget build(BuildContext context) {',
  '    return MouseRegion(',
  if (withCursor) '      cursor: widget.cursor,',
  '      opaque: false,',
  '      onEnter: (event) {',
  '        if (_disposed || !mounted) {',
  '          return;',
  '        }',
  '        if (_devices.add(event.device) && _devices.length == 1) {',
  '          setState(() => _hovered = true);',
  '        }',
  '      },',
  '      onExit: (event) {',
  '        if (!_devices.remove(event.device) || _disposed || !mounted) {',
  '          return;',
  '        }',
  '        if (_devices.isEmpty) {',
  '          setState(() => _hovered = false);',
  '        }',
  '      },',
  '      child: Listener(',
  '        behavior: .translucent,',
  '        onPointerDown: (event) {',
  '          if (_disposed || !mounted) {',
  '            return;',
  '          }',
  '          if (_pointers.add(event.pointer) && _pointers.length == 1) {',
  '            setState(() => _pressed = true);',
  '          }',
  '        },',
  '        onPointerUp: (event) => _releasePointer(event.pointer),',
  '        onPointerCancel: (event) => _releasePointer(event.pointer),',
  '        child: widget.builder(context, _hovered, _pressed),',
  '      ),',
  '    );',
  '  }',
  '}',
].join('\n');

}

String focusWithinHelperSource({bool public = false}) {
  final name = public ? 'FocusWithin' : '_FocusWithin';
  final doc = public ? '/// Tracks whether any descendant currently holds focus.\n' : '';
  return '''
${doc}class $name extends StatefulWidget {
  const $name({${public ? "super.key, " : ""}required this.builder});

  final Widget Function(BuildContext context, bool focusWithin) builder;

  @override
  State<$name> createState() => _FocusWithinState();
}

class _FocusWithinState extends State<$name> {
  var _focusWithin = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) => setState(() => _focusWithin = hasFocus),
      child: widget.builder(context, _focusWithin),
    );
  }
}''';
}

String focusStateHelperSource({bool public = false}) {
  final name = public ? 'FocusState' : '_FocusState';
  final doc = public ? '/// Tracks focus and focus visibility.\n' : '';
  return '''
${doc}class $name extends StatefulWidget {
  const $name({${public ? "super.key, " : ""}required this.builder});

  final Widget Function(BuildContext context, bool focused, bool focusVisible) builder;

  @override
  State<$name> createState() => _FocusStateState();
}

class _FocusStateState extends State<$name> {
  var _focused = false;
  var _focusVisible = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (hasFocus) => setState(() {
        _focused = hasFocus;
        _focusVisible = hasFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
      }),
      child: widget.builder(context, _focused, _focusVisible),
    );
  }
}''';
}

String hoverRegionSource({
  bool public = true,
  bool withCancel = true,
  String className = 'HoverRegion',
  required bool withNotifier,
  required bool withCursor,
}) {
  final stateName = public ? '_${className}State' : '${className}State';
  final params = [
    if (public) 'super.key',
    if (withNotifier) 'this.notifier',
    'required this.onChanged',
    if (withCursor) 'this.cursor = MouseCursor.defer',
    'required this.child',
  ].join(', ');
  if (withNotifier) {
    return [
      if (public) '/// Tracks pointer hover state per device across rebuilds.',
      'class $className extends StatefulWidget {',
      '  const $className({$params});',
      '',
      '  final ValueNotifier<Object?>? notifier;',
      '  final void Function(bool) onChanged;',
      if (withCursor) '  final MouseCursor cursor;',
      '  final Widget child;',
      '',
      '  static final _active = Expando<Set<Object>>();',
      '  static final _pending = Expando<Set<void Function(PointerEvent)>>();',
      '  static final _disposed = Expando<bool>();',
      '',
      if (withCancel) ...[
        '  static void cancel(ValueNotifier<Object?> notifier) {',
        '    _disposed[notifier] = true;',
        '    final routes = _pending[notifier];',
        '    if (routes != null) {',
        '      for (final r in routes.toList()) {',
        '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(r);',
        '      }',
        '      routes.clear();',
        '    }',
        '    _active[notifier]?.clear();',
        '  }',
        '',
      ],
      '  @override',
      '  State<$className> createState() => $stateName();',
      '}',
      '',
      'class $stateName extends State<$className> {',
      '  final _devices = <int, (ValueNotifier<Object?>?, void Function(bool))>{};',
      '  var _stateDisposed = false;',
      '',
      '  void _releaseDevice(int device) {',
      '    final prev = _devices.remove(device);',
      '    if (prev == null) return;',
      '    final (notifier, onChanged) = prev;',
      '    if (notifier != null) {',
      '      if ($className._disposed[notifier] == true) return;',
      '      final active = $className._active[notifier];',
      '      active?.remove((this, device));',
      '      if (active == null || active.isEmpty) onChanged(false);',
      '      return;',
      '    }',
      '    if (_stateDisposed || !mounted) return;',
      '    if (_devices.isEmpty) onChanged(false);',
      '  }',
      '',
      '  @override',
      '  void dispose() {',
      '    _stateDisposed = true;',
      '    final entries = _devices.entries.toList();',
      '    _devices.clear();',
      '    for (final entry in entries) {',
      '      final device = entry.key;',
      '      final (notifier, onChanged) = entry.value;',
      '      if (notifier == null) continue;',
      '      final token = (this, device);',
      '      if ($className._disposed[notifier] == true) {',
      '        $className._active[notifier]?.remove(token);',
      '        continue;',
      '      }',
      '      final routes = $className._pending[notifier] ??= <void Function(PointerEvent)>{};',
      '      late final void Function(PointerEvent) route;',
      '      route = (event) {',
      '        if (event.device != device) return;',
      '        WidgetsBinding.instance.pointerRouter.removeGlobalRoute(route);',
      '        routes.remove(route);',
      '        Future<void>.microtask(() {',
      '          if ($className._disposed[notifier] == true) return;',
      '          final active = $className._active[notifier];',
      '          active?.remove(token);',
      '          if (active == null || active.isEmpty) onChanged(false);',
      '        });',
      '      };',
      '      routes.add(route);',
      '      WidgetsBinding.instance.pointerRouter.addGlobalRoute(route);',
      '    }',
      '    super.dispose();',
      '  }',
      '',
      '  @override',
      '  Widget build(BuildContext context) {',
      '    return MouseRegion(',
      if (withCursor) '      cursor: widget.cursor,',
      '      opaque: false,',
      '      onEnter: (event) {',
      '        if (_stateDisposed || !mounted) return;',
      '        final device = event.device;',
      '        if (_devices.containsKey(device)) _releaseDevice(device);',
      '        final notifier = widget.notifier;',
      '        if (notifier != null) {',
      '          if ($className._disposed[notifier] == true) return;',
      '          final active = $className._active[notifier] ??= <Object>{};',
      '          final wasEmpty = active.isEmpty;',
      '          active.add((this, device));',
      '          _devices[device] = (notifier, widget.onChanged);',
      '          if (wasEmpty) widget.onChanged(true);',
      '          return;',
      '        }',
      '        final wasEmpty = _devices.isEmpty;',
      '        _devices[device] = (null, widget.onChanged);',
      '        if (wasEmpty) widget.onChanged(true);',
      '      },',
      '      onExit: (event) => _releaseDevice(event.device),',
      '      child: widget.child,',
      '    );',
      '  }',
      '}',
    ].join('\n');
  }
  return [
    if (public) '/// Tracks pointer hover state per device.',
    'class $className extends StatefulWidget {',
    '  const $className({$params});',
    '',
    '  final void Function(bool) onChanged;',
    if (withCursor) '  final MouseCursor cursor;',
    '  final Widget child;',
    '',
    '  @override',
    '  State<$className> createState() => $stateName();',
    '}',
    '',
    'class $stateName extends State<$className> {',
    '  final _devices = <int>{};',
    '  var _disposed = false;',
    '',
    '  @override',
    '  void dispose() {',
    '    _disposed = true;',
    '    _devices.clear();',
    '    super.dispose();',
    '  }',
    '',
    '  @override',
    '  Widget build(BuildContext context) {',
    '    return MouseRegion(',
    if (withCursor) '      cursor: widget.cursor,',
    '      opaque: false,',
    '      onEnter: (event) {',
    '        if (_disposed || !mounted) return;',
    '        final wasEmpty = _devices.isEmpty;',
    '        _devices.add(event.device);',
    '        if (wasEmpty) widget.onChanged(true);',
    '      },',
    '      onExit: (event) {',
    '        if (!_devices.remove(event.device) || _disposed || !mounted) return;',
    '        if (_devices.isEmpty) widget.onChanged(false);',
    '      },',
    '      child: widget.child,',
    '    );',
    '  }',
    '}',
  ].join('\n');
}

final _simpleInterpIdentRx = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*)\}');
final _identContinueRx = RegExp(r'^[A-Za-z0-9_]');

/// Drops redundant `${ident}` interpolation braces inside non-raw Dart string
/// literals when a property-access identifier (e.g. `item.id`) has been renamed
/// to a flat identifier (`id`) not followed by an identifier character.
String simplifyInterpolationBraces(String src) {
  final out = StringBuffer();
  var i = 0;
  int? quote;
  var raw = false;
  while (i < src.length) {
    final c = src.codeUnitAt(i);
    if (quote == null) {
      if ((c == 0x72 /* r */ ) && i + 1 < src.length) {
        final next = src.codeUnitAt(i + 1);
        if (next == 0x27 /* ' */ || next == 0x22 /* " */ ) {
          out.writeCharCode(c);
          out.writeCharCode(next);
          quote = next;
          raw = true;
          i += 2;
          continue;
        }
      }
      if (c == 0x27 /* ' */ || c == 0x22 /* " */ ) {
        quote = c;
        raw = false;
      }
      out.writeCharCode(c);
      i++;
      continue;
    }
    if (!raw && c == 0x5C /* \ */ && i + 1 < src.length) {
      out.writeCharCode(c);
      out.writeCharCode(src.codeUnitAt(i + 1));
      i += 2;
      continue;
    }
    if (c == quote) {
      quote = null;
      raw = false;
      out.writeCharCode(c);
      i++;
      continue;
    }
    if (!raw && c == 0x24 /* $ */ && i + 2 < src.length && src.codeUnitAt(i + 1) == 0x7B /* { */ ) {
      final m = _simpleInterpIdentRx.firstMatch(src.substring(i + 2));
      if (m != null) {
        final afterIdx = i + 2 + m.end;
        final followedByIdent =
            afterIdx < src.length && _identContinueRx.hasMatch(src.substring(afterIdx, afterIdx + 1));
        if (!followedByIdent) {
          out.write('\$${m[1]}');
          i = afterIdx;
          continue;
        }
      }
    }
    out.writeCharCode(c);
    i++;
  }
  return out.toString();
}
