part of '../emitter.dart';

/// Scroll container lowering, sticky/scroll predicates, and screen variable helpers.
extension _ScrollAndSticky on Emitter {
  ScreenVars _buildScreenVars() {
    final constColors = <String, ({String field, int argb})>{};
    final constLengths = <String, ({String field, double px})>{};
    final themedColors = <String, ({String field, int light, int dark})>{};
    const reservedVarNames = {
      ...Emitter._reservedParams,
      'light',
      'dark',
    };
    final constNames = DartNames(reservedVarNames);
    final themedNames = DartNames(reservedVarNames);

    for (final MapEntry(:key, :value) in page.tokens.entries) {
      final rawId = _Text._identifier(key);
      if (rawId == null) continue;
      final lightArgb = cssColor(value);
      final darkVal = page.darkTokens[key];
      if (lightArgb != null && lightArgb >>> 24 > 0) {
        final darkArgb = darkVal == null ? null : cssColor(darkVal);
        if (darkArgb != null && darkArgb >>> 24 > 0 && darkArgb != lightArgb) {
          final field = themedNames.claim(rawId);
          themedColors[key] = (field: field, light: lightArgb, dark: darkArgb);
        } else if (darkVal == null) {
          final field = constNames.claim(rawId);
          constColors[key] = (field: field, argb: lightArgb);
        }
        continue;
      }
      if (darkVal == null) {
        final len = parseLen(value);
        if (len != null && len.isPx && len.px > 0) {
          final field = constNames.claim(rawId);
          constLengths[key] = (field: field, px: len.px);
        }
      }
    }

    // Build unambiguous value maps (only when exactly ONE `:root` variable holds that value).
    final constByArgb = <int, String?>{};
    for (final e in constColors.entries) {
      constByArgb[e.value.argb] = constByArgb.containsKey(e.value.argb) ? null : e.key;
    }
    final uniqueConst = <int, String>{
      for (final e in constByArgb.entries)
        if (e.value != null) e.key: e.value!,
    };
    final themedByPair = <(int, int), String>{};
    for (final e in themedColors.entries) {
      final pair = (e.value.light, e.value.dark);
      themedByPair.putIfAbsent(pair, () => e.key);
    }
    return ScreenVars(
      screenClass: screenClass,
      constColors: constColors,
      constLengths: constLengths,
      themedColors: themedColors,
      uniqueConstColorByArgb: uniqueConst,
      uniqueThemedColorByPair: themedByPair,
    );
  }

  X? _color(String? v) {
    final c = cssColor(v);
    if (c == null) return null;
    final colorCall = Call('Color', pos: [Lit('0x${c.toRadixString(16).padLeft(8, '0').toUpperCase()}')]);
    String? cssVar;
    ScreenVars? ownerVars;
    if (options.sourceShapeOnly) {
      final src = _useNode?.vars[_colorProp];
      if (src != null) {
        final cc = screenVars.constColors[src];
        if (cc != null && cc.argb == c) {
          cssVar = src;
          ownerVars = screenVars;
        } else {
          final tc = screenVars.themedColors[src];
          if (tc != null && (tc.light == c || tc.dark == c)) {
            cssVar = src;
          }
        }
      } else if (c >>> 24 > 0) {
        final uniq = screenVars.uniqueConstColorByArgb[c];
        if (uniq != null) {
          cssVar = uniq;
          ownerVars = screenVars;
        }
      }
    }
    return Tok(tokens, 'c', colorCall, use: _useOf(_useNode, _colorProp), cssVar: cssVar, screenVars: ownerVars);
  }

  /// Whether [n] has a sticky child in view, whose block it is.
  bool _holdsSticky(Node n) => n.elementKids.any((k) => _sticks(k) && !_hidden(k));

  /// Whether `position: sticky` [n] can be moved by a scroll.
  bool _sticks(Node n) => n['position'] == 'sticky' && (options.referenceOnly || !_stuckInFlow(n));

  /// Whether [n] scrolls what runs past it on either axis.
  bool _scrolls(Node n) => _scrollsOn(n, 'x') || _scrollsOn(n, 'y');

  bool _scrollsOn(Node n, String side) => const {'auto', 'scroll'}.contains(n['overflow-$side'] ?? n['overflow']);

  /// Whether a block-level `min-width: max-content` child [k] inside horizontal
  /// scroller [container] relies on stretching to [container]'s width when
  /// narrower than the viewport (painting a box, non-start `justify-content`,
  /// growing/auto-margin/percentage items, or RTL). When true, keep `ScrollBox`
  /// + `Spill(fill: true)` so `minWidth: containerWidth` is preserved.
  bool _needsHorizontalFill(Node container, Node k) {
    if (_rtl(container) || _rtl(k)) return true;
    if (_paintsBox(k) || (k['box-shadow'] ?? 'none') != 'none' || (k['backdrop-filter'] ?? 'none') != 'none') {
      return true;
    }
    if (!_isFlexBox(k) || _columnFlex(k)) return true;
    final jc = k['justify-content'];
    if (jc != null && !const {'normal', 'flex-start', 'start', 'left'}.contains(jc)) return true;
    for (final c in k.elementKids) {
      if (_isAbs(c) || _display(c) == 'none') continue;
      if ((_num(c['flex-grow']) ?? 0) > 0) return true;
      if ((parseLen(c['margin-left'])?.isAuto ?? false) || (parseLen(c['margin-right'])?.isAuto ?? false)) {
        return true;
      }
      if ((parseLen(c['width'])?.share ?? 0) != 0 || (parseLen(c['flex-basis'])?.share ?? 0) != 0) {
        return true;
      }
    }
    return false;
  }

  /// Strips redundant `Spill(axis: Axis.horizontal, ...)` (and directly nested
  /// `IntrinsicWidth` around a safe horizontal flex row) directly inside a
  /// horizontal `SingleChildScrollView(scrollDirection: Axis.horizontal)`.
  X _withoutHorizontalSpill(X x) {
    switch (x) {
      case Ref r when !r.forced && r.call == null && (r.id.isEmpty || (_origin[r.id]?.states.isEmpty ?? true)):
        final next = _withoutHorizontalSpill(r.body);
        return identical(next, r.body) ? x : next;
      case Call c
          when c.name == 'Spill' &&
              const {'Axis.horizontal', '.horizontal'}.contains(c.named['axis']?.render(true)) &&
              c.named['child'] != null:
        return _withoutHorizontalSpill(c.named['child']!);
      case Call c when c.name == 'IntrinsicWidth' && c.named['child'] != null && c.named['key'] == null:
        final inner = c.named['child']!;
        final core = _unwrapScrollChild(inner, horizontal: true);
        final isHorizRow =
            core is Call &&
            ((core.name == 'Row' &&
                    core.named['children'] is ListX &&
                    !(core.named['children']! as ListX).items.any(_hasScrollFlexChild)) ||
                (core.name == 'FlexLine' &&
                    const {null, 'Axis.horizontal', '.horizontal'}.contains(core.named['direction']?.render(true))));
        if (isHorizRow && !_Sizing._hasUnboundedHorizHazard(inner)) {
          return inner;
        }
        return x;
      case Call c
          when (const {
                    'Padding',
                    'DecoratedBox',
                    'ColoredBox',
                    'Container',
                    'KeyedSubtree',
                    'MouseRegion',
                    'StateOwner',
                    'StateToggle',
                    'ConstrainedBox',
                    'DefaultTextStyle',
                    'DefaultTextStyle.merge',
                  }.contains(c.name) ||
                  _isLeftAlign(c)) &&
              c.named['child'] != null:
        final next = _withoutHorizontalSpill(c.named['child']!);
        if (identical(next, c.named['child'])) return x;
        return Call(c.name, pos: c.pos, named: {...c.named, 'child': next}, ctorConst: c.ctorConst)..why = c.why;
      case Call c when c.name == 'FlexLine':
        final dir = c.named['direction']?.render(true);
        if ((dir == 'Axis.vertical' || dir == '.vertical') && c.named['children'] is ListX) {
          final kids = (c.named['children']! as ListX).items;
          if (kids.length == 1) {
            final only = kids.single;
            if (only is Call && only.name == 'FlexCell' && only.named['child'] != null) {
              final next = _withoutHorizontalSpill(only.named['child']!);
              if (!identical(next, only.named['child'])) {
                final nextCell = Call('FlexCell', named: {...only.named, 'child': next}, ctorConst: only.ctorConst)
                  ..why = only.why;
                return Call(
                  'FlexLine',
                  named: {
                    ...c.named,
                    'children': ListX([nextCell]),
                  },
                  ctorConst: c.ctorConst,
                )..why = c.why;
              }
            }
          }
        }
        return x;
      case Call c when c.name == 'Column' && c.named['children'] is ListX:
        final kids = (c.named['children']! as ListX).items;
        if (kids.length == 1) {
          final next = _withoutHorizontalSpill(kids.single);
          if (!identical(next, kids.single)) {
            return Call(
              'Column',
              named: {
                ...c.named,
                'children': ListX([next]),
              },
              ctorConst: c.ctorConst,
            )..why = c.why;
          }
        }
        return x;
      default:
        return x;
    }
  }

  /// If horizontal-only scroller [n] wraps a single `min-width: max-content` or
  /// `width: max-content` flex row that does not depend on stretching to the
  /// container width and is safe under `maxWidth: double.infinity`, returns the
  /// cleaned child for `SingleChildScrollView(scrollDirection: Axis.horizontal)`.
  X? _nativeHorizontalMaxContentChild(Node n, X child) {
    if (options.referenceOnly || !_scrollsOn(n, 'x') || _scrollsOn(n, 'y') || _rtl(n)) return null;
    if (_holdsSticky(n) || n['pointer-events'] == 'none') return null;
    if (n.elementKids.any(_Grid._hasStickyOrScroll)) return null;
    final flow = _inFlow(n);
    final elems = flow.whereType<Node>().toList();
    if (elems.length != 1) return null;
    if (flow.any((k) => k is Run && k.text.trim().isNotEmpty)) return null;
    final k = elems.single;
    final isWidthMax = k['width'] == 'max-content';
    final isMinWidthMax = k['min-width'] == 'max-content';
    if ((!isWidthMax && !isMinWidthMax) || _bb(k, 'max-width', horizontal: true) != null) return null;
    final isInline = _display(k).startsWith('inline');
    if (isInline) {
      final ta = (n.text ?? _inheritedText(n))['text-align'] ?? n['text-align'] ?? 'start';
      if (!const {'start', 'left', '-webkit-auto', 'match-parent'}.contains(ta)) return null;
    } else if (!isWidthMax && _needsHorizontalFill(n, k)) {
      return null;
    }
    final core = _unwrapScrollChild(child, horizontal: true);
    final isHorizFlex =
        core is Call &&
        ((core.name == 'Row' &&
                core.named['children'] is ListX &&
                !(core.named['children']! as ListX).items.any(_hasScrollFlexChild)) ||
            (core.name == 'FlexLine' &&
                const {null, 'Axis.horizontal', '.horizontal'}.contains(core.named['direction']?.render(true))));
    if (!isHorizFlex) return null;
    final stripped = _withoutHorizontalSpill(child);
    if (_Sizing._hasUnboundedHorizHazard(stripped)) return null;
    return stripped;
  }

  /// Whether [k] is all that scrolls down in [n], of the depth [n] is given,
  /// and is no less deep than it.
  bool _fillsPort(Node n, Node k) {
    final least = parseLen(k['min-height']);
    return !options.referenceOnly &&
        _scrollsOn(n, 'y') &&
        !_scrollsOn(n, 'x') &&
        !_holdsSticky(n) &&
        n['pointer-events'] != 'none' &&
        !_Grid._hasStickyOrScroll(k) &&
        (_padding(n) + _border(n)).v == 0 &&
        least != null &&
        least.share == 1 &&
        least.px == 0 &&
        !least.viewport &&
        (_borderBox(k) || (_padding(k) + _border(k)).v == 0) &&
        (_bb(k, 'height', horizontal: false)?.isAuto ?? true) &&
        (k['max-height'] ?? 'none') == 'none' &&
        // A cell given its height, as a scroller is, is not tried for it.
        !_hasIntrinsicMeasuringAncestor(n, inCells: false);
  }

  bool _canNativeScroll(Node n, X child, {required bool horizontal}) {
    if (options.referenceOnly || _holdsSticky(n) || n['pointer-events'] == 'none') return false;
    if (n.elementKids.any(_Grid._hasStickyOrScroll)) return false;
    final inner = _unwrapScrollChild(child);
    if (horizontal) {
      return (_isNonFlexingAxis(child, horizontal: true) && !_Sizing._hasUnboundedHorizHazard(child)) ||
          _nativeHorizontalMaxContentChild(n, child) != null ||
          (!_rtl(n) && _keepsItsLength(child) && !_Sizing._hasUnboundedHorizHazard(child));
    } else {
      // Vertical inner scroller needs a bounded height so SingleChildScrollView doesn't throw.
      final h = _bb(n, 'height', horizontal: false);
      final mh = _bb(n, 'max-height', horizontal: false);
      final fixedInsetH =
          n['position'] == 'fixed' &&
          (parseLen(n['top'])?.isFixed ?? false) &&
          (parseLen(n['bottom'])?.isFixed ?? false);
      final boundedH = (h != null && h.isFixed) || (mh != null && mh.isFixed) || fixedInsetH;
      // One whose height its parent gives, or its content, holds nothing to it.
      if (!boundedH) return !_scrollsOn(n, 'x') && _restsAtTop(child);
      if (_isNonFlexingAxis(child, horizontal: false)) return true;
      return inner is Call && const {'Wrap', 'Text', 'Text.rich'}.contains(inner.name);
    }
  }

  /// [child] in a scrollport where [n] scrolls what runs past it, with the
  /// block of its sticky children inside it.
  X _scroller(Node n, X child) {
    // `auto` and `scroll` scroll what runs past the box; `hidden` and
    // `clip` only cut it (css-overflow-3 3.1). Laid out as the clip lays
    // it out, so at rest the picture is the same (css_box's ScrollBox).
    bool scrolls(String side) => _scrollsOn(n, side);
    final sx = scrolls('x'), sy = scrolls('y');
    if (sx || sy) {
      if (sy && !sx && !options.referenceOnly) {
        final bare = _withoutTallBox(child);
        if (!identical(bare, child) && _canNativeScroll(n, bare, horizontal: false)) child = bare;
      }
      // At rest and as a state lifts it, a line scrolls in the one widget.
      if (sx && !sy && !options.referenceOnly && !_rtl(n)) {
        final bare = _withoutWideBox(child);
        if (!identical(bare, child) && _canNativeScroll(n, bare, horizontal: true)) child = bare;
      }
      if (sy && _inFlow(n).any(_portFillers.contains)) {
        final filler = Call(
          'ConstrainedBox',
          named: {
            'constraints': Call('BoxConstraints', named: {'minHeight': const Lit('box.maxHeight', k: false)}),
            'child': _withoutTallBox(child),
          },
        );
        return Call(
          'LayoutBuilder',
          named: {
            'builder': Fn('context, box', Call('SingleChildScrollView', named: {'child': filler})),
          },
        );
      }
      if (sx != sy && _canNativeScroll(n, child, horizontal: sx)) {
        final scrollChild = (sx && !sy) ? (_nativeHorizontalMaxContentChild(n, child) ?? child) : child;
        return Call(
          'SingleChildScrollView',
          named: {'scrollDirection': (sx && !sy) ? const Lit('Axis.horizontal') : null, 'child': scrollChild},
        );
      }
      _usesCssBox = true;
      // The block of its sticky children is its content box as it scrolls,
      // inside the scrollport, which is what holds them (css-position-3 3.4).
      if (_holdsSticky(n)) {
        final pad = _padding(n);
        child = Call('StickyBlock', named: {'inset': pad.isZero ? null : _insets(pad), 'child': child});
      }
      // `ScrollBox` lays its child out under the scrollport's own bounded
      // constraints so `furthestEdge` can measure overflow; guard a native
      // Flutter `Column`/`Row` inside `ScrollBox` with `OverflowBox` so
      // scrollable overflow never triggers RenderFlex overflow assertions.
      if (!options.referenceOnly) {
        final relaxY = sy && _isNonFlexingAxis(child, horizontal: false);
        final relaxX = sx && _isNonFlexingAxis(child, horizontal: true);
        if (relaxY || relaxX) {
          child = Call(
            'OverflowBox',
            named: {
              'alignment': const Lit('Alignment.topLeft'),
              if (relaxX) 'minWidth': const Lit('0'),
              if (relaxX) 'maxWidth': const Lit('double.infinity'),
              if (relaxY) 'minHeight': const Lit('0'),
              if (relaxY) 'maxHeight': const Lit('double.infinity'),
              'fit': const Lit('.deferToChild'),
              'child': child,
            },
          );
        }
      }
      child = Call(
        'ScrollBox',
        named: {
          'vertical': sy ? const Lit('true') : null,
          'horizontal': sx ? const Lit('true') : null,
          'takesPointer': n['pointer-events'] == 'none' ? const Lit('false') : null,
          'child': child,
        },
      );
    }
    return child;
  }
}

/// Whether the scroll container sticky [n] is held in is a box as tall as
/// its content, which never scrolls down: [n] then stays where the flow
/// puts it, whatever the window scrolls (css-position-3 3.4). `hidden` on
/// either axis makes a scroll container and `clip` none (css-overflow-3
/// 3.1); the root's own is the window's, and so is the body's where the root
/// has none (3.3). With `overflow-x: hidden` on both, the body holds a
/// `bottom: 0` bar at the foot of the page, not of the window.
bool _stuckInFlow(Node n) {
  String flow(Node p, String side) => p['overflow-$side'] ?? p['overflow'] ?? 'visible';
  for (var p = n.parent; p?.parent != null; p = p.parent) {
    final sides = {flow(p!, 'x'), flow(p, 'y')};
    if (sides.contains('auto') || sides.contains('scroll')) return false;
    if (!sides.contains('hidden')) continue;
    final up = p.parent!;
    final rootShows = up.parent == null && flow(up, 'x') == 'visible' && flow(up, 'y') == 'visible';
    if (p.tag == 'body' && rootShows) return false;
    return !_heldHeight(p);
  }
  return false;
}

/// Whether something other than its content may set [n]'s height: a stated
/// one, a greatest one, both insets, or a line or track it stretches in.
bool _heldHeight(Node n) {
  for (Node? p = n; p != null; p = p.parent) {
    final h = parseLen(p['height']), most = parseLen(p['max-height']);
    if (most != null && most.keyword == null) return true;
    final stated = h != null && h.keyword == null;
    if (stated && h.share == null) return true;
    if (const {'absolute', 'fixed'}.contains(p['position'])) {
      return stated || (p['top'] ?? 'auto') != 'auto' && (p['bottom'] ?? 'auto') != 'auto';
    }
    final up = p.parent;
    if (up == null) return stated;
    if (!stated && !const {'flex', 'inline-flex', 'grid', 'inline-grid'}.contains(up['display'])) return false;
  }
  return false;
}

bool _hasScrollFlexChild(X? x) => switch (x) {
  null => false,
  Ref r => _hasScrollFlexChild(r.body),
  Call c when const {'Expanded', 'Flexible', 'Spacer'}.contains(c.name) => true,
  _ => false,
};

bool _isLeftAlign(Call c) =>
    c.name == 'Align' &&
    const {
      'Alignment.topLeft',
      '.topLeft',
      'Alignment.centerLeft',
      '.centerLeft',
      'Alignment.bottomLeft',
      '.bottomLeft',
    }.contains(c.named['alignment']?.render(true));

X? _singleVerticalChild(Call c) {
  if (c.name == 'Column') {
    final kids = c.named['children'];
    if (kids is ListX && kids.items.length == 1) return kids.items.single;
  } else if (c.name == 'FlexLine') {
    final dir = c.named['direction']?.render(true);
    if (dir == 'Axis.vertical' || dir == '.vertical') {
      final kids = c.named['children'];
      if (kids is ListX && kids.items.length == 1) {
        final only = kids.items.single;
        if (only is Call && only.name == 'FlexCell') return only.named['child'];
        return only;
      }
    }
  }
  return null;
}

X? _unwrapScrollChild(X? x, {bool horizontal = false}) => switch (x) {
  Ref r => _unwrapScrollChild(r.body, horizontal: horizontal),
  Call c
      when const {
        'Padding',
        'DecoratedBox',
        'ColoredBox',
        'Container',
        'KeyedSubtree',
        'MouseRegion',
        'StateOwner',
        'StateToggle',
        'IntrinsicHeight',
        'ConstrainedBox',
        'DefaultTextStyle',
        'DefaultTextStyle.merge',
      }.contains(c.name) =>
    _unwrapScrollChild(c.named['child'], horizontal: horizontal),
  Call c when horizontal && _isLeftAlign(c) => _unwrapScrollChild(c.named['child'], horizontal: true),
  Call c
      when horizontal &&
          c.name == 'Spill' &&
          const {'Axis.horizontal', '.horizontal'}.contains(c.named['axis']?.render(true)) =>
    _unwrapScrollChild(c.named['child'], horizontal: true),
  Call c when horizontal && c.name == 'IntrinsicWidth' => _unwrapScrollChild(c.named['child'], horizontal: true),
  Call c when horizontal && _singleVerticalChild(c) != null => _unwrapScrollChild(
    _singleVerticalChild(c),
    horizontal: true,
  ),
  Call c when horizontal && c.name == 'Stack' && c.named['children'] is ListX => () {
    final items = (c.named['children']! as ListX).items;
    final flow = [
      for (final item in items)
        if (!(item is Call && item.name.startsWith('Positioned'))) item,
    ];
    return flow.length == 1 ? _unwrapScrollChild(flow.single, horizontal: true) : c;
  }(),
  _ => x,
};

bool _isNonFlexingAxis(X? x, {required bool horizontal}) {
  if (horizontal && _Sizing._hasUnboundedHorizHazard(x)) return false;
  final inner = _unwrapScrollChild(x);
  final want = horizontal ? 'Row' : 'Column';
  if (inner case final Call c when c.name == want) {
    final kids = c.named['children'];
    return kids is ListX && !kids.items.any(_hasScrollFlexChild);
  }
  return false;
}

/// Whether [x] is a `FlexLine` from its start whose items are as long in a
/// line of no given length as in any: none grows, shrinks or has a share of it.
bool _keepsItsLength(X? x) {
  // What a state lifts is the same line as at rest.
  const line = {'crossAxisAlignment', 'spacing', 'children', 'liftScope'};
  const cell = {'shrink', 'mainSize', 'crossSize', 'frame', 'margin', 'clips', 'child', 'align', 'z'};
  bool keeps(X i) => switch (i) {
    Ref r => keeps(r.body),
    Named d => keeps(d.inner),
    ForX f => keeps(f.body),
    Call(name: 'FlexCell', :final named) =>
      named['shrink']?.render(true) == '0' && named['mainSize'] != null && named.keys.every(cell.contains),
    _ => false,
  };
  return switch (x) {
    Ref r => _keepsItsLength(r.body),
    Call(name: 'Padding', :final named) => _keepsItsLength(named['child']),
    Call(name: 'FlexLine', :final named) =>
      named.keys.every(line.contains) &&
          named['children'] is ListX &&
          (named['children']! as ListX).items.isNotEmpty &&
          (named['children']! as ListX).items.every(keeps),
    _ => false,
  };
}

/// Whether [x] is a `Column` whose children stand at its top, each as deep
/// as it likes: it looks the same however much deeper it is made.
bool _restsAtTop(X? x) => switch (x) {
  Ref r => _restsAtTop(r.body),
  Call(name: 'Padding', :final named) => _restsAtTop(named['child']),
  Call(name: 'Column', :final named) =>
    const {null, 'MainAxisAlignment.start'}.contains(named['mainAxisAlignment']?.render(true)) &&
        _isNonFlexingAxis(x, horizontal: false),
  _ => false,
};

/// [x] without the box that lets a row run past its scrollport, as a
/// horizontal scroll view lets it.
X _withoutWideBox(X x) => switch (x) {
  Ref r when !identical(_withoutWideBox(r.body), r.body) => _withBody(r, _withoutWideBox(r.body)),
  Call(name: 'OverflowBox', :final named)
      when named['maxHeight'] == null &&
          named['minHeight'] == null &&
          named['maxWidth']?.render(true) == 'double.infinity' &&
          named['minWidth']?.render(true) == '0' &&
          named['alignment']?.render(true) == 'Alignment.topLeft' =>
    named['child'] ?? x,
  Call(name: 'Padding', :final named) when named['child'] != null => Call(
    'Padding',
    named: {...named, 'child': _withoutWideBox(named['child']!)},
  ),
  _ => x,
};

/// [x] without the box that lets a column run past a stated height: a
/// vertical scroll view asks for no height. The box holds what is in it to
/// that height at least, which only a column that [_restsAtTop] can lose.
X _withoutTallBox(X x) => switch (x) {
  Ref r when !identical(_withoutTallBox(r.body), r.body) => _withBody(r, _withoutTallBox(r.body)),
  Call(name: 'OverflowBox', :final named)
      when named['maxWidth'] == null &&
          named['maxHeight']?.render(true) == 'double.infinity' &&
          named['alignment']?.render(true) == 'Alignment.topLeft' &&
          (named['minHeight']?.render(true) == '0' || _restsAtTop(named['child'])) =>
    named['child'] ?? x,
  Call(name: 'Padding', :final named) when named['child'] != null => Call(
    'Padding',
    named: {...named, 'child': _withoutTallBox(named['child']!)},
  ),
  _ => x,
};
