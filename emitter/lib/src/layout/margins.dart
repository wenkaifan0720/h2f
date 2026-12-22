part of '../emitter.dart';

/// The two extrema of a group of adjoining margins (CSS 2 §8.3.1).
/// Both are needed while the group can still adjoin another margin.
class _MarginGroup {
  const _MarginGroup(this.positive, this.negative);
  _MarginGroup.single(double value) : positive = math.max(0, value), negative = math.min(0, value);
  final double positive, negative;
  double get size => positive + negative;
  _MarginGroup join(_MarginGroup other) =>
      _MarginGroup(math.max(positive, other.positive), math.min(negative, other.negative));
}

/// Margins: collapsing between block boxes (CSS 2.1 8.3.1) and the
/// margins a box carries out of its first and last children.
extension _Margins on Emitter {
  /// Whether [n] holds its children's margins in (CSS 2.1 9.4.1, 8.3.1): it
  /// is no block container in a block flow, or clips, or is out of flow,
  /// or is the item of a flex or grid box.
  bool _bfc(Node n) {
    final p = n.parent;
    if (p == null || n == page.root) return true;
    final d = _display(n);
    if (d != 'block' && d != 'list-item') return true;
    if (_clips(n) || _isAbs(n) || (n['float'] ?? 'none') != 'none') return true;
    if (_contained(n)) return true;
    // CSS Multi-column Layout 1 §2: a multi-column container establishes an
    // independent block formatting context, containing its children's margins.
    if ((n['column-count'] ?? 'auto') != 'auto' || (n['column-width'] ?? 'auto') != 'auto') return true;
    final pd = _display(p);
    return pd == 'flex' || pd == 'inline-flex' || pd == 'grid' || pd == 'inline-grid';
  }

  /// Layout or paint containment, which makes the box an independent
  /// formatting context (css-contain-2 3.2, 3.4): `contain: layout | paint |
  /// content | strict`, a size container (css-conditional-5 `container-type`)
  /// or skipped content (`content-visibility: auto | hidden`).
  static bool _contained(Node n) {
    final c = (n['contain'] ?? 'none').split(RegExp(r'\s+'));
    if (c.any((w) => w == 'layout' || w == 'paint' || w == 'content' || w == 'strict')) return true;
    final ct = n['container-type'] ?? 'normal';
    if (ct == 'size' || ct == 'inline-size') return true;
    final cv = n['content-visibility'] ?? 'visible';
    return cv == 'auto' || cv == 'hidden';
  }

  bool _blockInFlow(Node k) =>
      !_isAbs(k) &&
      (k['float'] ?? 'none') == 'none' &&
      (const {'block', 'list-item', 'flex', 'grid', 'table', 'flow-root'}.contains(_display(k)) ||
          // A line-clamped block, whose text ends in an ellipsis.
          (!options.referenceOnly && _display(k) == '-webkit-box' && _lineClamp(k) != null));

  double _vMargin(Node n, String side) {
    final l = parseLen(n['margin-$side']);
    if (l != null && l.isFixed) {
      return l.dart != null ? l.px : l.px + l.vw * mathViewportWidth + l.vh * mathViewportHeight;
    }
    return _sharePx(n, side) ?? 0;
  }

  /// [n]'s percentage margin on [side] (top or bottom) down a block flow,
  /// in px, where the width it is a share of (CSS 2.1 8.3) is known before
  /// layout ([_contentPx]): so it collapses with the margins it meets
  /// (CSS 2.1 8.3.1). `margin: 10% 0` siblings in a 50px box stand 5
  /// apart, where as shares the line laid both, 10. Null where it stays a
  /// share the line reads ([_cell]'s `marginFraction`).
  double? _sharePx(Node n, String side) {
    final l = parseLen(n['margin-$side']);
    if (l == null || l.keyword != null || l.share == null || l.share == 0 || l.px != 0 || l.vw != 0 || l.vh != 0) {
      return null;
    }
    final p = n.parent;
    if (p == null || !_blockInFlow(n) || _inlineLike(n)) return null;
    if (!const {'block', 'list-item', 'flow-root', 'inline-block'}.contains(_display(p))) return null;
    // A flow with floats, or in columns, lays its margins out itself.
    if (_floatsIn(p) || (_Flow._nestedFlows[p] ?? false)) return null;
    if ((p['column-count'] ?? 'auto') != 'auto' || (p['column-width'] ?? 'auto') != 'auto') return null;
    final w = _contentPx(p);
    return w == null ? null : l.share! * w;
  }

  /// The width of [p]'s content box in px where it is known before layout:
  /// a px width within its bounds, or, where it is `auto`, a block's in a
  /// block flow, which fills its parent's content box less its own margins
  /// (CSS 2.1 10.3.3). Not the root's: that is the window's.
  double? _contentPx(Node p) {
    if (p == page.root || !_shares(p, 'padding').isZero) return null;
    final pad = _padding(p), bor = _border(p);
    final frame = pad.l + pad.r + bor.l + bor.r;
    final w = _bb(p, 'width', horizontal: true);
    double v;
    if (w != null && w.isPx) {
      v = w.px;
    } else if ((w == null || w.keyword == 'auto') &&
        _blockInFlow(p) &&
        _display(p) != 'table' &&
        p.parent != null &&
        const {'block', 'list-item', 'flow-root', 'inline-block'}.contains(_display(p.parent!)) &&
        !_floatsIn(p.parent!)) {
      final up = _contentPx(p.parent!);
      final ml = parseLen(p['margin-left']), mr = parseLen(p['margin-right']);
      if (up == null || !(ml == null || ml.isPx) || !(mr == null || mr.isPx)) return null;
      v = up - (ml?.px ?? 0) - (mr?.px ?? 0);
    } else {
      return null;
    }
    final mx = _bb(p, 'max-width', horizontal: true), mn = _bb(p, 'min-width', horizontal: true);
    if (mx != null && mx.isPx) v = math.min(v, mx.px);
    if (mn != null && mn.isPx) v = math.max(v, mn.px);
    return math.max(0, v - frame);
  }

  /// Margins that meet collapse to the largest positive one plus the most
  /// negative one (CSS 2.1 8.3.1).
  static double _collapse(Iterable<double> ms) =>
      ms.where((m) => m > 0).fold(0.0, math.max) + ms.where((m) => m < 0).fold(0.0, math.min);

  /// The first (or last) child of [n] whose top (or bottom) margin collapses
  /// through [n]'s: a block box with nothing before (after) it, where [n]
  /// has no border or padding on that side and, at the bottom, no height.
  Node? _edgeChild(Node n, bool top) {
    if (_bfc(n)) return null;
    // A nested FloatFlow lays its children's margins out itself; the flow at
    // the root of a context collapses its first and last block's with its
    // own, unless clearance comes between (CSS 2.1 8.3.1).
    final floats = _floatsIn(n);
    if (floats && (_Flow._nestedFlows[n] ?? false)) return null;
    final bor = _border(n), pad = _padding(n);
    if (top ? (bor.t != 0 || pad.t != 0) : (bor.b != 0 || pad.b != 0)) return null;
    if (!top) {
      final h = parseLen(n['height']);
      if (h != null && h.keyword == null) return null;
    }
    // A closed details' content takes no room (its slot is hidden, sized
    // to nothing), and its descendant margins do not collapse outward.
    final kids = _inFlow(
      n,
    ).where((k) => (k is! Run || k.text.trim().isNotEmpty) && !(k is Node && _inClosedDetails(k))).toList();
    if (kids.isEmpty) return null;
    final k = top ? kids.first : kids.last;
    if (!top) {
      final floor = parseLen(n['min-height']);
      if (floor != null && floor.keyword == null && !floor.isZero) {
        // A minimum that the content already satisfies leaves the auto
        // height free to collapse with its last child's margin. The
        // single in-flow child's fixed border-box height proves this even
        // before layout (CSS 2 §8.3.1, §10.7).
        if (!floor.isPx || kids.length != 1 || k is! Node || _vMargin(k, 'top') < 0) return null;
        final height = _bb(k, 'height', horizontal: false);
        final maximum = _bb(k, 'max-height', horizontal: false);
        if (height == null ||
            !height.isPx ||
            height.px < floor.px ||
            (maximum != null && (!maximum.isPx || maximum.px < floor.px))) {
          return null;
        }
      }
    }
    if (floats && top && k is Node && (k['clear'] ?? 'none') != 'none') return null;
    return k is Node && _blockInFlow(k) && !_inlineLike(k) ? k : null;
  }

  /// Whether [k]'s top and bottom margins adjoin (CSS 2.1 8.3.1): a plain
  /// block of no height, no floor, no border or padding down it, and nothing
  /// in it but boxes that collapse through as well. A replaced box is as tall
  /// as its content, and one held at a ratio as tall as its width makes it.
  bool _collapsesThrough(Node k) {
    if (!_blockInFlow(k) || _bfc(k)) return false;
    if (_Flow._replacedTags.contains(k.tag) || _hasControlLine(k)) return false;
    if ((k['aspect-ratio'] ?? 'auto') != 'auto') return false;
    final h = parseLen(k['height']);
    if (h != null && h.keyword == null && !h.isZero) return false;
    final mh = parseLen(k['min-height']);
    if (mh != null && mh.keyword == null && !mh.isZero) return false;
    final bor = _border(k), pad = _padding(k);
    if (bor.t != 0 || bor.b != 0 || pad.t != 0 || pad.b != 0) return false;
    return _inFlow(k).every((c) => (c is Run && c.text.trim().isEmpty) || (c is Node && _collapsesThrough(c)));
  }

  /// Empty children whose adjoining margins all escape at the top. A
  /// positive min-height separates the parent's own bottom from that
  /// group (CSS 2 §8.3.1).
  bool _emptyMarginsAtTop(Node n) {
    final min = parseLen(n['min-height']);
    return min != null &&
        min.isPx &&
        min.px > 0 &&
        _edgeChild(n, true) != null &&
        _inFlow(n).every((k) => k is Run ? k.text.trim().isEmpty : _collapsesThrough(k as Node));
  }

  /// The top and bottom margin each block child of [n] is laid out with: the
  /// margins that meet collapsed into one (CSS 2.1 8.3.1), through the empty
  /// blocks between them, and the first and last child's that collapse
  /// through [n] left to [n]'s own ([_outer]).
  Map<Node, (double, double)> _flowMargins(Node n, List<Kid> kids) {
    final out = <Node, (double, double)>{};
    if (_emptyMarginsAtTop(n) && kids.every((k) => k is Run || !_isAbs(k as Node))) {
      return {for (final k in kids.whereType<Node>()) k: (0, 0)};
    }
    final firstThrough = _edgeChild(n, true), lastThrough = _edgeChild(n, false);
    // CSS 2.1 §8.3.1: when the last child collapses through (zero height, no
    // vertical padding/border, no BFC), its margins and any immediately
    // preceding contiguous self-collapsing siblings (plus the bottom margin of
    // the block right before them) collapse through `n`'s bottom edge instead
    // of adding height inside `n`.
    final trailingEscape = <Node>{};
    Node? escapePredecessor;
    if (lastThrough != null && _collapsesThrough(lastThrough)) {
      for (var i = kids.length - 1; i >= 0; i--) {
        final k = kids[i];
        if (k is Run && k.text.trim().isEmpty) continue;
        if (k is! Node || !_blockInFlow(k) || _inlineLike(k)) break;
        if (_collapsesThrough(k)) {
          trailingEscape.add(k);
        } else {
          escapePredecessor = k;
          break;
        }
      }
    }
    // The margins that meet since the last edge laid out, and how much of
    // their collapse is laid out already.
    var chain = const _MarginGroup(0, 0);
    var laid = 0.0;
    Node? through;
    for (final k in kids) {
      if (_inlineLike(k) || !_blockInFlow(k as Node)) {
        if (k is! Run || k.text.trim().isNotEmpty) {
          chain = const _MarginGroup(0, 0);
          laid = 0;
          through = null;
        }
        continue;
      }
      if (trailingEscape.contains(k)) {
        out[k] = (0, 0);
        through = null;
        continue;
      }
      final (t, b) = _outerGroups(k);
      chain = chain.join(t);
      final top = k == firstThrough ? 0.0 : chain.size - laid;
      laid = chain.size;
      if (_collapsesThrough(k) && k != lastThrough) {
        chain = chain.join(b);
        out[k] = (top, 0);
        through = k;
        continue;
      }
      through = null;
      final bottom = (k == lastThrough || k == escapePredecessor) ? 0.0 : b.size;
      out[k] = (top, bottom);
      chain = b;
      laid = bottom;
    }
    // An empty block last: what its bottom margin adds is under it.
    if (through != null) out[through] = (out[through]!.$1, chain.size - laid);
    return out;
  }

  /// [n]'s top and bottom margins with its children's that collapse
  /// through it.
  (double, double) _outer(Node n) {
    final (top, bottom) = _outerGroups(n);
    return (top.size, bottom.size);
  }

  (_MarginGroup, _MarginGroup) _outerGroups(Node n) {
    final known = _outerMargins[n];
    if (known != null) return known;
    var t = _MarginGroup.single(_vMargin(n, 'top')), b = _MarginGroup.single(_vMargin(n, 'bottom'));
    final f = _edgeChild(n, true), l = _edgeChild(n, false);
    if (f != null) t = t.join(_outerGroups(f).$1);
    if (l != null) {
      if (_collapsesThrough(l)) {
        final kids = _inFlow(n).where((k) => (k is! Run || k.text.trim().isNotEmpty) && !(k is Node && _inClosedDetails(k))).toList();
        for (var i = kids.length - 1; i >= 0; i--) {
          final k = kids[i];
          if (k is! Node || !_blockInFlow(k) || _inlineLike(k)) break;
          final (kt, kb) = _outerGroups(k);
          b = b.join(kb);
          if (_collapsesThrough(k)) {
            b = b.join(kt);
          } else {
            break;
          }
        }
      } else {
        b = b.join(_outerGroups(l).$2);
      }
    }
    if (_emptyMarginsAtTop(n)) {
      for (final child in _inFlow(n).whereType<Node>()) {
        final (top, bottom) = _outerGroups(child);
        t = t.join(top).join(bottom);
      }
    }
    return _outerMargins[n] = (t, b);
  }

  /// The parts of [n]'s margin or padding (`prop`) written as percentages:
  /// shares of the containing block's width on every side (CSS 2.1 8.3, 8.4).
  Edges _shares(Node n, String prop) {
    double s(String side) {
      final l = parseLen(n['$prop-$side']);
      return l == null || l.keyword != null ? 0 : (l.share ?? 0);
    }

    return Edges(s('left'), s('top'), s('right'), s('bottom'));
  }

  X _shareInsets(Edges e) => Call('EdgeInsets.fromLTRB', pos: [nx(e.l), nx(e.t), nx(e.r), nx(e.b)]);

  /// Whether a child in [n]'s flow has a percentage margin or padding.
  bool _childShares(Node n) =>
      _inFlow(n).any((k) => k is Node && (!_shares(k, 'margin').isZero || !_shares(k, 'padding').isZero));

  /// [content] of [n] with what percentage margins and padding read: the
  /// room its children's shares are of, and its own padding's share of the
  /// room above it.
  X? _sharesRoom(Node n, X? content, {required String display, required Len? width, required bool replaced}) {
    final w = width;
    // Percentage margins and padding of the children are shares of this
    // box's content width (CSS 2.1 8.3, 8.4): the room they read
    // ([Inset.room]); a box as wide as its content makes them cyclic
    // ([Inset.fits]). A grid offers its items their areas itself.
    if (content != null && display != 'grid' && display != 'inline-grid' && !replaced && _childShares(n)) {
      _usesCssBox = true;
      final shrinks =
          (w == null || w.keyword != null) &&
          (display.startsWith('inline') || _isAbs(n) || (n['float'] ?? 'none') != 'none');
      content = Call(
        'Inset',
        named: {
          'insets': const Lit('EdgeInsets.zero'),
          'room': const Lit('true'),
          'fits': shrinks ? const Lit('true') : null,
          'child': content,
        },
      );
    }
    // The box's own percentage padding: a share of its containing block's
    // width, read off the room above ([Inset.ofRoom]); never under nothing.
    final padShare = _shares(n, 'padding');
    if (!padShare.isZero && !replaced) {
      _usesCssBox = true;
      content = Call(
        'Inset',
        named: {
          'insets': const Lit('EdgeInsets.zero'),
          'shares': _shareInsets(padShare),
          'least': const Lit('EdgeInsets.zero'),
          'ofRoom': const Lit('true'),
          'child': content ?? Call('SizedBox'),
        },
      );
    }
    return content;
  }
}
