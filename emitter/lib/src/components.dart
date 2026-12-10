/// Cross-page shared runtime helpers and self-contained extracted UI components
/// (`components.dart`), emitted when `emitPages` lowers `>= 2` pages together.
library;

import 'defaults.dart' show cssBoxNames;
import 'names.dart';

/// Top-level helper names reserved for `components.dart` when shared across pages.
const sharedComponentHelperNames = {
  'Interact',
  'FocusWithin',
  'FocusState',
  'KeyframeDriver',
  'unfocus',
};

/// Collects identical self-contained extracted widgets and recurring interaction
/// helpers across `>= 2` pages in a multi-page conversion and emits them once in
/// `lib/src/components.dart`.
class SharedComponents {
  SharedComponents({required this.sharedStyleNames, this.tokenNames = const {}});

  /// Identifiers exported by `shared_styles.dart` (safe to reference via `styles.<name>`).
  final Set<String> sharedStyleNames;

  /// Identifiers declared in `tokens.dart` so `components.dart` imports `tokens.dart`
  /// whenever any promoted component references a token or breakpoint.
  final Set<String> tokenNames;

  bool frozen = false;

  bool shareInteract = false;
  bool shareFocusWithin = false;
  bool shareFocusState = false;
  bool shareKeyframeDriver = false;
  bool shareUnfocus = false;

  /// Candidate declarations collected across screens before iterative bottom-up
  /// cross-screen promotion in [freeze].
  final List<({String screenId, String localName, bool isStateful, String decl})> _candidates = [];

  /// Maps `(screenId, localPrivateClassName)` -> promoted public class name.
  final Map<String, Map<String, String>> _screenMap = {};

  /// Promoted public widget declarations, ordered deterministically.
  final List<({String name, String decl, bool usesNavigation, bool usesRequests})> _promoted = [];
  final Map<String, bool> _navByName = {};
  final Map<String, bool> _reqByName = {};

  static final _classDeclRx = RegExp(
    r'^((?:///[^\n]*\n)*)class\s+(_[A-Za-z][A-Za-z0-9]*)\s+extends\s+(StatelessWidget|StatefulWidget)\b',
  );
  static final _privateClassRefRx = RegExp(r'\b(_[A-Z][A-Za-z0-9]*)\b');
  static final _stylesRefRx = RegExp(r'\bstyles\.([A-Za-z_][A-Za-z0-9_]*)\b');
  static final _screenVarClassRx = RegExp(r'\b(?:[A-Z][A-Za-z0-9]*Tokens|[A-Z][A-Za-z0-9]*Colors|_Tokens|_Colors)\.');

  bool get isEmpty =>
      !shareInteract && !shareFocusWithin && !shareFocusState && !shareKeyframeDriver && !shareUnfocus && _promoted.isEmpty;

  /// Records a rendered widget declaration [decl] from [screenId] if it has no
  /// screen-local state/token/style dependencies (nested private widget refs are
  /// resolved iteratively bottom-up during [freeze]).
  void recordDef(String screenId, String decl) {
    if (frozen) return;
    final m = _classDeclRx.firstMatch(decl.trimLeft());
    if (m == null) return;
    final localName = m[2]!;
    final isStateful = m[3]! == 'StatefulWidget';
    if (!_hasOnlySharedDeps(decl)) return;
    _candidates.add((screenId: screenId, localName: localName, isStateful: isStateful, decl: decl));
  }

  bool _hasOnlySharedDeps(String decl) {
    if (decl.contains('_state.') ||
        decl.contains('StateScope.of(') ||
        decl.contains('StateController') ||
        decl.contains('_wordJoiner') ||
        decl.contains('_unfocus(') ||
        decl.contains('_Interact(') ||
        decl.contains('_FocusWithin(') ||
        decl.contains('_FocusState(') ||
        decl.contains('_KeyframeDriver(') ||
        decl.contains('CssStates.') ||
        decl.contains('StateOwner(') ||
        decl.contains('StateToggle(') ||
        decl.contains('context.state(') ||
        decl.contains('context.stateOf(') ||
        decl.contains('context.isOn(') ||
        decl.contains('context.keyframes(')) {
      return false;
    }
    // Reject references to per-screen token classes (only AppTokens/AppColors allowed).
    for (final m in _screenVarClassRx.allMatches(decl)) {
      final cls = m[0]!;
      if (cls != 'AppTokens.' && cls != 'AppColors.') return false;
    }
    // Every `styles.<ident>` reference must belong to `shared_styles.dart`.
    for (final m in _stylesRefRx.allMatches(decl)) {
      if (!sharedStyleNames.contains(m[1]!)) return false;
    }
    return true;
  }

  static bool _hasOnlyOwnPrivateRefs(String decl, String localName, {required bool isStateful}) {
    final allowedPrivate = <String>{localName, if (isStateful) '${localName}State'};
    for (final m in _privateClassRefRx.allMatches(decl)) {
      if (!allowedPrivate.contains(m[1]!)) return false;
    }
    return true;
  }

  static String _normalizeDecl(String decl, String localName, {required bool isStateful}) {
    var out = decl;
    if (isStateful) {
      out = out.replaceAll(RegExp('\\b${RegExp.escape('${localName}State')}\\b'), '__COMP_STATE__');
    }
    out = out.replaceAll(RegExp('\\b${RegExp.escape(localName)}\\b'), '__COMP__');
    return out;
  }

  /// Freezes cross-page components seen in `>= 2` distinct screens using
  /// iterative bottom-up promotion (leaf widgets first, then parent widgets that
  /// compose already-promoted shared widgets) and claims collision-free public
  /// names from [names].
  void freeze(DartNames names) {
    if (frozen) return;
    frozen = true;
    var remaining = List.of(_candidates);
    while (remaining.isNotEmpty) {
      final screensByNorm = <String, Set<String>>{};
      final sitesByNorm = <String, Set<(String screenId, String localName)>>{};
      final normInfo = <String, ({String norm, String suggestedName})>{};

      for (final c in remaining) {
        var decl = c.decl;
        final promotedForScreen = _screenMap[c.screenId];
        if (promotedForScreen != null && promotedForScreen.isNotEmpty) {
          for (final MapEntry(key: childLocal, value: childPub) in promotedForScreen.entries) {
            decl = decl.replaceAll(RegExp('\\b${RegExp.escape(childLocal)}\\b'), childPub);
          }
        }
        if (!_hasOnlyOwnPrivateRefs(decl, c.localName, isStateful: c.isStateful)) continue;
        final norm = _normalizeDecl(decl, c.localName, isStateful: c.isStateful);
        screensByNorm.putIfAbsent(norm, () => {}).add(c.screenId);
        sitesByNorm.putIfAbsent(norm, () => {}).add((c.screenId, c.localName));
        normInfo.putIfAbsent(norm, () => (norm: norm, suggestedName: c.localName.substring(1)));
      }

      var promotedAny = false;
      for (final MapEntry(key: norm, value: screens) in screensByNorm.entries) {
        if (screens.length < 2) continue;
        promotedAny = true;
        final info = normInfo[norm]!;
        final pubName = names.claim(info.suggestedName, alternative: '${info.suggestedName}Widget');
        var pubDecl = norm
            .replaceAll('__COMP_STATE__', '_${pubName}State')
            .replaceAll('__COMP__', pubName);
        // Public widget constructors must accept `super.key` (`use_key_in_widget_constructors`).
        pubDecl = pubDecl
            .replaceFirstMapped(
              RegExp('((?:const\\s+)?${RegExp.escape(pubName)}\\()\\)'),
              (m) => '${m[1]}{super.key})',
            )
            .replaceFirstMapped(
              RegExp('((?:const\\s+)?${RegExp.escape(pubName)}\\(\\{)(?!super\\.key\\b)'),
              (m) => '${m[1]}super.key, ',
            );
        final usesNav = pubDecl.contains('RouteScope.go(');
        final usesReq =
            pubDecl.contains('HtmlLink(') || pubDecl.contains('HtmlAnchorTarget(') || pubDecl.contains('HtmlRequestScope.');
        _promoted.add((name: pubName, decl: pubDecl, usesNavigation: usesNav, usesRequests: usesReq));
        _navByName[pubName] = usesNav;
        _reqByName[pubName] = usesReq;
        for (final (screenId, localName) in sitesByNorm[norm]!) {
          (_screenMap[screenId] ??= {})[localName] = pubName;
        }
      }
      if (!promotedAny) break;
      remaining = [
        for (final c in remaining)
          if (!(_screenMap[c.screenId]?.containsKey(c.localName) ?? false)) c,
      ];
    }
  }

  /// Map of `localPrivateClass -> PublicClass` promoted out of [screenId].
  Map<String, String> promotedFor(String screenId) => _screenMap[screenId] ?? const {};

  bool componentUsesNavigation(String pubName) => _navByName[pubName] ?? false;

  bool componentUsesRequests(String pubName) => _reqByName[pubName] ?? false;

  /// Renders `lib/src/components.dart`, or null when nothing was shared.
  String? renderFile() {
    if (isEmpty) return null;
    final bodyParts = <String>[
      if (shareInteract) _publicInteractSource,
      if (shareFocusWithin) _publicFocusWithinSource,
      if (shareFocusState) _publicFocusStateSource,
      if (shareKeyframeDriver) _publicKeyframeDriverSource,
      if (shareUnfocus) '/// Dismisses the active focus node.\nvoid unfocus() => FocusManager.instance.primaryFocus?.unfocus();',
      for (final p in _promoted) p.decl,
    ];
    final joined = bodyParts.join('\n');
    final codeOnly = joined.replaceAll(RegExp(r'//[^\n]*'), '');
    final usesAsync = RegExp(r'\bTimer\(').hasMatch(codeOnly);
    final usesMath = codeOnly.contains('math.min<double>(') || codeOnly.contains('math.max<double>(');
    final usesUi = codeOnly.contains('ImageFilter.');
    final words = RegExp(r'[A-Z]\w*').allMatches(codeOnly).map((m) => m[0]).toSet();
    final usesCssBox = words.any(cssBoxNames.contains);
    final usesServices = codeOnly.contains('LogicalKeyboardKey.');
    final usesSvg = codeOnly.contains('SvgPicture.');
    final usesNav = codeOnly.contains('RouteScope.go(');
    final usesReq =
        codeOnly.contains('HtmlLink(') || codeOnly.contains('HtmlAnchorTarget(') || codeOnly.contains('HtmlRequestScope.');
    final usesForms =
        !usesReq &&
        (codeOnly.contains('HtmlTextInput(') ||
            codeOnly.contains('HtmlRangeInput(') ||
            codeOnly.contains('HtmlSelect(') ||
            codeOnly.contains('HtmlSelectValue('));
    final usesSharedStyles = codeOnly.contains('styles.');
    final usesTokens =
        codeOnly.contains('AppTokens.') ||
        codeOnly.contains('AppColors.') ||
        codeOnly.contains('context.isDark') ||
        codeOnly.contains('pictures(') ||
        RegExp(r'\bcontext\.[wh]\b').hasMatch(codeOnly) ||
        RegExp(r'\.bp(?:<[^>]+>)?\(').hasMatch(codeOnly) ||
        tokenNames.any((t) => RegExp('\\b${RegExp.escape(t)}\\b').hasMatch(codeOnly));
    final relImports = <String>[
      if (usesForms) "import 'form_controls.dart';",
      if (usesReq) "import 'html_request.dart';",
      if (usesNav) "import 'navigation.dart';",
      if (usesSharedStyles) "import 'shared_styles.dart' as styles;",
      if (usesTokens) "import 'tokens.dart';",
    ]..sort();

    return [
      '// Generated by h2f: UI components and helpers shared across screens.',
      if (usesAsync) "import 'dart:async' show Timer;",
      if (usesMath) "import 'dart:math' as math;",
      if (usesUi) "import 'dart:ui' show ImageFilter;",
      if (usesAsync || usesMath || usesUi) '',
      if (usesCssBox) "import 'package:css_box/css_box.dart';",
      if (usesServices) "import 'package:flutter/services.dart' show LogicalKeyboardKey;",
      "import 'package:flutter/widgets.dart';",
      if (usesSvg) "import 'package:flutter_svg/flutter_svg.dart';",
      if (relImports.isNotEmpty) '',
      ...relImports,
      for (final p in bodyParts) ...['', p],
      '',
    ].join('\n');
  }

  static const _publicInteractSource = '''
/// Tracks hover and pointer-press state for interactive elements.
class Interact extends StatefulWidget {
  const Interact({super.key, this.cursor = MouseCursor.defer, required this.builder});

  final MouseCursor cursor;
  final Widget Function(BuildContext context, bool hovered, bool pressed) builder;

  @override
  State<Interact> createState() => _InteractState();
}

class _InteractState extends State<Interact> {
  var _hovered = false;
  var _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.cursor,
      opaque: false,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        behavior: .translucent,
        onPointerDown: (_) => setState(() => _pressed = true),
        onPointerUp: (_) => setState(() => _pressed = false),
        onPointerCancel: (_) => setState(() => _pressed = false),
        child: widget.builder(context, _hovered, _pressed),
      ),
    );
  }
}''';

  static const _publicFocusWithinSource = '''
/// Tracks whether any descendant currently holds focus (`:focus-within`).
class FocusWithin extends StatefulWidget {
  const FocusWithin({super.key, required this.builder});

  final Widget Function(BuildContext context, bool focusWithin) builder;

  @override
  State<FocusWithin> createState() => _FocusWithinState();
}

class _FocusWithinState extends State<FocusWithin> {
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

  static const _publicFocusStateSource = '''
/// Tracks `:focus` and `:focus-visible` state for focusable elements.
class FocusState extends StatefulWidget {
  const FocusState({super.key, required this.builder});

  final Widget Function(BuildContext context, bool focused, bool focusVisible) builder;

  @override
  State<FocusState> createState() => _FocusStateState();
}

class _FocusStateState extends State<FocusState> {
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

  static const _publicKeyframeDriverSource = '''
/// Drives a CSS `@keyframes` animation timeline with delay, repeat, and reduced-motion support.
class KeyframeDriver extends StatefulWidget {
  const KeyframeDriver({
    super.key,
    required this.duration,
    this.delay = Duration.zero,
    this.iterations = -1,
    this.reverse = false,
    this.alternate = false,
    this.paused = false,
    this.restValue = 0.0,
    this.child,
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
  State<KeyframeDriver> createState() => _KeyframeDriverState();
}

class _KeyframeDriverState extends State<KeyframeDriver> with SingleTickerProviderStateMixin {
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
  void didUpdateWidget(covariant KeyframeDriver oldWidget) {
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
