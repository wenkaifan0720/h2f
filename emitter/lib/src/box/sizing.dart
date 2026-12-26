part of '../emitter.dart';

/// What one box's size comes from, worked out once ([_Sizing._sizesOf]):
/// its stated lengths, a picture's natural size and a preferred aspect
/// ratio, and which of them decides.
class _Sizes {
  const _Sizes({
    required this.w,
    required this.h,
    required this.wAuto,
    required this.hAuto,
    required this.ratio,
    required this.ratioOfContent,
    required this.natural,
    required this.byRatio,
    required this.ratioWidth,
    required this.naturalBox,
    required this.natW,
    required this.natH,
  });

  /// `width` and `height` as the border box's, and whether each is `auto`.
  final Len? w, h;
  final bool wAuto, hAuto;

  /// The preferred aspect ratio (css-sizing-4 5.1), and whether it is of
  /// the content box: a picture's own is, a stated one under content-box.
  final double? ratio;
  final bool ratioOfContent;

  /// A picture with a natural width and height and no width set keeps them.
  final bool natural;

  /// The height is the width's through the ratio.
  final bool byRatio;

  /// The width is the stated height's through the ratio.
  final bool ratioWidth;

  /// A picture with neither length set, sized as its picture will be
  /// (css_box's NaturalSize), inside its border and padding.
  final bool naturalBox;

  /// The width and height a picture gives, or a ratio from a stated height.
  final double? natW, natH;
}

/// A box's size (CSS 2.1 10, css-sizing-3, css-sizing-4): its lengths and
/// their bounds, a picture's natural size, a preferred aspect ratio, the
/// sizing keywords and shrink-to-fit, as the widgets that hold the box to
/// them. [Emitter._boxOf] asks for each in turn, from the content out.
extension _Sizing on Emitter {
  /// What sizes box [n]: its border-box [w] and [h] and a picture's natural
  /// [natW] and [natH]. A design [frame]'s root is the window's size.
  _Sizes _sizesOf(Node n, Len? w, Len? h, {required bool replaced, required bool frame, double? natW, double? natH}) {
    final tag = n.tag;
    var nw = natW, nh = natH;
    // A preferred aspect ratio (css-sizing-4 5.1): `aspect-ratio`, or a
    // picture's own where it says `auto` and the picture has one. With one
    // length auto, the ratio gives it from the other; a picture, or a box
    // that clips, is not held open by its content.
    double? ratio = tag == 'svg' ? _svgDims(n.svg ?? '').$3 : (tag == 'img' ? _natural[n]?.$3 : null);
    final stated = Emitter._aspectRatio(n['aspect-ratio']);
    // A picture's own ratio is of its content box; a stated one, of the box
    // `box-sizing` names (css-sizing-4 5.1).
    var ratioOfContent = ratio != null;
    if (stated != null && stated.$2 != null && (!stated.$1 || ratio == null)) {
      ratio = stated.$2;
      ratioOfContent = n['box-sizing'] != 'border-box';
    }
    final hAuto = h == null || h.keyword == 'auto';
    final wAuto = w == null || w.keyword == 'auto';
    // A picture with a natural width and height and no width set keeps them.
    final natural =
        replaced && wAuto && natW != null && natH != null && (tag != 'svg' || _svgDims(n.svg ?? '').$1 != null);
    final byRatio = ratio != null && ratio > 0 && hAuto && !natural && !frame;
    var ratioWidth = false;
    if (ratio != null && ratio > 0 && wAuto && !hAuto && h.isPx && !frame) {
      ratioWidth = true;
      nw = h.px * ratio;
    }
    if (byRatio) nw = nh = null;
    return _Sizes(
      w: w,
      h: h,
      wAuto: wAuto,
      hAuto: hAuto,
      ratio: ratio,
      ratioOfContent: ratioOfContent,
      natural: natural,
      byRatio: byRatio,
      ratioWidth: ratioWidth,
      naturalBox: tag == 'img' && natural && hAuto,
      natW: nw,
      natH: nh,
    );
  }

  /// The content box as a picture or a ratio sizes it, inside the border
  /// and padding ([inset]).
  X? _sizedContent(Node n, Ctx ctx, X? content, _Sizes s, {required bool replaced, required Edges inset}) {
    final tag = n.tag, h = s.h, byRatio = s.byRatio, ratio = s.ratio, ratioOfContent = s.ratioOfContent;
    final natW = s.natW, natH = s.natH, naturalBox = s.naturalBox;
    // A picture that is a share of its box's height still has its own as
    // its content (CSS 2.1 10.5: a share of a height the box takes from what
    // is in it is `auto`): what it holds the box open to goes down its
    // ratio, where an undecoded picture or a placeholder is nothing (fixtures
    // /states gh-pages e12: a 16 / 10 card link 1px over its ratio for the
    // shot inside).
    final shotRatio = tag == 'img' ? _natural[n]?.$3 : null;
    // CSS Sizing 4 §5.1: a parent with a fixed height or stated `aspect-ratio`
    // gives its block size definitely, so a `height: 100%` image fills that
    // ratio rather than stretching the parent open to the photo's natural ratio.
    final parentDefiniteH = ctx.tightH ||
        _definiteContentHeight(n.parent) != null ||
        (n.parent != null &&
            ((_bb(n.parent!, 'height', horizontal: false)?.isFixed ?? false) ||
                _statedRatio(n.parent!) != null));
    if (shotRatio != null && shotRatio > 0 && !byRatio && h != null && h.share != null && !parentDefiniteH) {
      // The percentage height is indefinite. A native ratio needs a width
      // from the parent or picture, or a fixed upper bound on either axis.
      final bounded =
          ctx.tightW ||
          ctx.fillW ||
          (s.w?.isFixed ?? false) ||
          (s.wAuto && s.natW != null) ||
          (_bb(n, 'max-width', horizontal: true)?.isFixed ?? false) ||
          (_bb(n, 'max-height', horizontal: false)?.isFixed ?? false);
      if (!bounded || (options.referenceOnly && !_allowChecked(n, 'ratio', 'C-RATIO', 'RatioBox', 'AspectRatio'))) {
        _usesCssBox = true;
        content = _cssBox(
          Call('RatioBox', named: {'aspectRatio': nx(shotRatio), 'maxFloor': nx(0), 'child': content ?? Call('SizedBox')}),
          _ratioWhy(n, noFloor: true),
        );
      } else {
        content = Call('AspectRatio', named: {'aspectRatio': _aspectRatioExpr(n, shotRatio), 'child': content ?? Call('SizedBox')});
      }
    }
    // A picture with neither length set: its natural content box where
    // nothing else sizes it, and where something gives it one length (a
    // stretching line, a grid area, two insets), the other by its ratio, as
    // the picture will be once it arrives.
    if (naturalBox) {
      _usesCssBox = true;
      content = Call('NaturalSize', named: {'width': nx(natW!), 'height': nx(natH!), 'child': content});
    }
    if (byRatio && ratioOfContent && !inset.isZero) {
      final hasFixedAxis = (s.w != null && s.w!.isFixed) || (h != null && h.isFixed);
      final canNativeAspect = !options.referenceOnly &&
          (replaced || _clips(n) || _ratioHolds(n, ratio!, ofContent: true)) &&
          (hasFixedAxis || ((ctx.tightW || ctx.fillW) && _ratioUnasked(n, ctx, replaced: replaced)));
      if (canNativeAspect) {
        content = Call('AspectRatio', named: {'aspectRatio': _aspectRatioExpr(n, ratio!), 'child': content ?? Call('SizedBox')});
        if (!hasFixedAxis && h == null) {
          if (_effectiveMaxWidthPx(n) case final maxW? when maxW > 0) {
            content = Call(
              'ConstrainedBox',
              named: {'constraints': Call('BoxConstraints', named: {'maxHeight': nx(maxW / ratio)}), 'child': content},
              ctorConst: false,
            );
          }
        }
      } else {
        _usesCssBox = true;
        final floorCap = _ratioBounds(n, ratio!, inset: inset).$3;
        content = _cssBox(
          Call(
            'RatioBox',
            named: {
              'aspectRatio': _aspectRatioExpr(n, ratio),
              'oneLine': _ratioOneLine(n),
              'maxFloor': replaced || _clips(n) ? nx(0) : (floorCap == null ? null : nx(floorCap)),
              'child': content ?? Call('SizedBox'),
            },
          ),
          _ratioWhy(n, noFloor: replaced || _clips(n)),
        );
      }
    }
    return content;
  }

  /// The height a ratio gives a box of a stated width, which is stated then
  /// too: an `IntrinsicHeight` asks what is in a `SizedBox(width: ...)` for its
  /// depth at the room round it, where an `AspectRatio` answers with that
  /// room's. Null where something may lay it out narrower than it states.
  double? _ratioHeight(Node n, Ctx ctx, _Sizes s, Edges inset) {
    final w = s.w, ratio = s.ratio;
    if (options.referenceOnly || !s.byRatio || w == null || !w.isPx || ctx.parent == Parent.flexLine) return null;
    if (s.ratioOfContent && !inset.isZero) return null;
    if (_boundedFlexSlotNodes.contains(n) || _slackSlotNodes.contains(n) || !_askedForDepth(n)) return null;
    var wide = w.px;
    final most = _bb(n, 'max-width', horizontal: true), least = _bb(n, 'min-width', horizontal: true);
    if (most != null && !most.isAuto && most.keyword != 'none') {
      if (!most.isPx) return null;
      wide = math.min(wide, most.px);
    }
    if (least != null && !least.isAuto) {
      if (!least.isPx) return null;
      wide = math.max(wide, least.px);
    }
    return wide / ratio!;
  }

  /// Whether a stock `Row` round [n] stretches its cells to the deepest one, so
  /// that an `IntrinsicHeight` asks for [n]'s depth.
  bool _askedForDepth(Node n) {
    for (var c = n, p = n.parent; p != null; c = p, p = p.parent) {
      if (_isAbs(c)) return false;
      final d = _display(p);
      final line = d == 'grid' || d == 'inline-grid'
          ? _plainGridNodes.contains(p)
          : (d == 'flex' || d == 'inline-flex') && !_columnFlex(p);
      final self = c['align-self'] ?? 'auto';
      if (line && const {'normal', 'stretch'}.contains(self == 'auto' ? p['align-items'] ?? 'normal' : self)) return true;
      if (_bb(p, 'height', horizontal: false)?.isPx ?? false) return false;
    }
    return false;
  }

  /// Whether what is in [n] fits the height its [ratio], of the content box
  /// where [ofContent], gives it where it is narrowest, with text set larger
  /// too: the content then never holds it open (css-sizing-4 5.2).
  bool _ratioHolds(Node n, double ratio, {required bool ofContent}) {
    final frame = _padding(n) + _border(n), stated = _bb(n, 'width', horizontal: true);
    final room = stated != null && stated.isPx
        ? stated.px - frame.h
        : _lineRoom(n, own: true, clampZero: true, shrunk: true);
    if (room == null || room.isInfinite || room <= 0) return false;
    final high = ofContent ? room / ratio + frame.v : (room + frame.h) / ratio;
    // One line asks for its depth at the width it takes ([_ratioOneLine]).
    final at = _ratioOneLine(n) == null ? room + frame.h : double.maxFinite;
    bool holds() {
      final need = _estColumnItemHeight(n, availW: at, asContent: true);
      return need != null && need <= high;
    }

    return holds() && _larger(holds);
  }

  /// Why the ratio of [n] is no `AspectRatio`, whose content holds it open to
  /// nothing where [noFloor].
  String _ratioWhy(Node n, {required bool noFloor}) => options.referenceOnly
      ? 'reference-path'
      : _ratioOneLine(n) != null
      ? 'ratio-of-one-line'
      : noFloor
      ? 'ratio-of-content-width'
      : 'ratio-content-floor';

  X _aspectRatioExpr(Node n, double ratio) {
    if (!options.referenceOnly) {
      final nat = _natural[n];
      final nw = nat?.$1, nh = nat?.$2;
      if (nw != null && nh != null && nw > 0 && nh > 0 && (nw / nh - ratio).abs() < 1e-4) {
        if (nw == nw.roundToDouble() && nh == nh.roundToDouble()) {
          int gcd(int a, int b) => b == 0 ? a : gcd(b, a % b);
          final a = nw.round(), b = nh.round(), g = gcd(a, b);
          return b == g ? Lit('${a ~/ g}') : Lit('${a ~/ g} / ${b ~/ g}');
        }
      }
      final cssAr = n['aspect-ratio'];
      if (cssAr != null) {
        final m = RegExp(r'^\s*(\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)\s*$').firstMatch(cssAr);
        if (m != null) return Lit('${m[1]} / ${m[2]}');
      }
    }
    return nx(ratio);
  }

  /// Flexbox §9.9.2 measures the intrinsic cross size of a single-line
  /// row with its items at an indefinite inline size.
  X? _ratioOneLine(Node n) =>
      _isFlexBox(n) && (n['flex-direction'] ?? 'row').startsWith('row') && (n['flex-wrap'] ?? 'nowrap') == 'nowrap'
      ? const Lit('true')
      : null;

  /// The whole box held to its size: a ratio round it, and its lengths and
  /// their bounds where its parent does not hand it them. [inset] is its
  /// padding and border.
  X _sized(Node n, Ctx ctx, X? body, _Sizes s, {required bool replaced, required Edges inset}) {
    body = _settleBackdrop(n, body);
    final w = s.w, h = s.h, wAuto = s.wAuto, hAuto = s.hAuto, ratio = s.ratio, ratioOfContent = s.ratioOfContent;
    final byRatio = s.byRatio, ratioWidth = s.ratioWidth, naturalBox = s.naturalBox, natW = s.natW, natH = s.natH;
    // What the content can hold a ratio box open to stops at its greatest
    // height, which a greatest width gives too through the ratio (css-sizing-4
    // 4.3, 5.2): `max-width: 50px; aspect-ratio: 3` is 16.7 tall whatever its
    // words need.
    final ratioBounds = byRatio && !replaced && inset.isZero ? _ratioBounds(n, ratio!) : null;
    if (byRatio && !(ratioOfContent && !inset.isZero)) {
      final singleReplacedKid = !options.referenceOnly &&
          n.elementKids.length == 1 &&
          (n.elementKids.single.tag == 'img' || n.elementKids.single.tag == 'svg') &&
          n.kids.every((k) => k is Node || (k as Run).text.trim().isEmpty);
      final emptyBox = !options.referenceOnly &&
          n.kids.every((k) => k is Run && k.text.trim().isEmpty) &&
          (_absAt[n]?.isEmpty ?? true);
      final hasFixedAxis = (w != null && w.isFixed) || (h != null && h.isFixed);
      final canNativeAspect = !options.referenceOnly &&
          (replaced || _clips(n) || singleReplacedKid || emptyBox || _ratioHolds(n, ratio!, ofContent: false)) &&
          (hasFixedAxis || ((ctx.tightW || ctx.fillW) && _ratioUnasked(n, ctx, replaced: replaced)));
      if (canNativeAspect && _ratioHeight(n, ctx, s, inset) == null) {
        body = Call('AspectRatio', named: {'aspectRatio': _aspectRatioExpr(n, ratio!), 'child': body ?? Call('SizedBox')});
        if (!hasFixedAxis && h == null) {
          if (_effectiveMaxWidthPx(n) case final maxW? when maxW > 0) {
            body = Call(
              'ConstrainedBox',
              named: {'constraints': Call('BoxConstraints', named: {'maxHeight': nx(maxW / ratio)}), 'child': body},
              ctorConst: false,
            );
          }
        }
      } else if (!canNativeAspect) {
        _usesCssBox = true;
        final fillReplacedOnly = _inFlow(n).isNotEmpty &&
            _inFlow(n).every(
              (k) =>
                  (k is Run && k.text.trim().isEmpty) ||
                  (k is Node && (k.tag == 'img' || k.tag == 'svg') && parseLen(k['height'])?.share != null),
            );
        body = _cssBox(
          Call(
            'RatioBox',
            named: {
              'aspectRatio': _aspectRatioExpr(n, ratio!),
              'oneLine': _ratioOneLine(n),
              'maxFloor': replaced || _clips(n) || fillReplacedOnly
                  ? nx(0)
                  : (ratioBounds?.$3 == null ? null : nx(ratioBounds!.$3!)),
              'child': body ?? Call('SizedBox'),
            },
          ),
          _ratioWhy(n, noFloor: replaced || _clips(n) || singleReplacedKid || emptyBox),
        );
      }
    }

    // Size, where the parent does not hand it: a FlexLine sizes its cells
    // from what FlexCell says; a replaced box always keeps its own size.
    if (ctx.parent != Parent.flexLine || replaced || ratioWidth) {
      final minW = _bb(n, 'min-width', horizontal: true), maxW = _bb(n, 'max-width', horizontal: true);
      final minH = _hoistedTableCellHeight.contains(n) ? null : _bb(n, 'min-height', horizontal: false);
      final maxH = _bb(n, 'max-height', horizontal: false);
      X? floor(Len? l) => l != null && l.isFixed && (l.px > 0 || l.viewport) ? _nonNegLenX(l) : null;
      X? ceil(Len? l) => l != null && l.isFixed ? _nonNegLenX(l) : null;
      final cons = <String, X?>{
        'minWidth': floor(minW),
        'maxWidth': ceil(maxW),
        'minHeight': floor(minH),
        'maxHeight': ceil(maxH),
      };
      // Bounds that cannot all hold: a minimum over the maximum wins (CSS 2.1
      // 10.4, 10.7), and no border box is smaller than its padding and border
      // (css-sizing-3 3.1, `box-sizing`). Flutter asserts on the first and
      // squeezes the padding on the second.
      X? atLeast(Len? hi, Len? lo, double frame, X? curHi, X? curLo) {
        if (hi == null || !hi.isFixed || curHi == null) return null;
        if (hi.isPx && (lo == null || lo.isPx)) {
          var v = math.max(math.max(0.0, hi.px), frame);
          if (lo != null && lo.isPx) v = math.max(v, math.max(0.0, lo.px));
          return v == math.max(0.0, hi.px) ? null : nx(v);
        }
        // Dynamic viewport min/max: ensure maxWidth >= max(minWidth, frame, 0) at every viewport.
        var res = curHi;
        if (frame > 0) {
          res = Lit('math.max<double>(${res.render(false)}, ${fmt(frame)})', k: false);
        }
        if (curLo != null) {
          res = Lit('math.max<double>(${res.render(false)}, ${curLo.render(false)})', k: false);
        }
        return identical(res, curHi) ? null : res;
      }

      final fixW = atLeast(maxW, minW, inset.h, cons['maxWidth'], cons['minWidth']);
      final fixH = atLeast(maxH, minH, inset.v, cons['maxHeight'], cons['minHeight']);
      if (fixW != null) cons['maxWidth'] = fixW;
      if (fixH != null) cons['maxHeight'] = fixH;
      // An auto width with a ratio is bounded by the height's bounds carried
      // through it (css-sizing-4 5.2): `min-height: 50px; aspect-ratio: 0.5`
      // is at least 25 wide. Clamp against both static and viewport-dynamic
      // width bounds so `BoxConstraints` never violates `minWidth <= maxWidth`.
      if (ratioBounds != null && wAuto) {
        final (lo, hi, _) = ratioBounds;
        final curLoPx = minW != null && minW.isPx ? math.max(0.0, minW.px) : null;
        final curHiPx = maxW != null && maxW.isPx ? math.max(0.0, maxW.px) : null;
        double? appliedLoPx = curLoPx;
        if (lo != null && cons['minWidth'] == null) {
          final existingMax = cons['maxWidth'];
          if (existingMax == null) {
            cons['minWidth'] = nx(lo);
            appliedLoPx = lo;
          } else if (curHiPx != null) {
            if (lo <= curHiPx) {
              cons['minWidth'] = nx(lo);
              appliedLoPx = lo;
            }
          } else {
            cons['minWidth'] = Lit('math.min<double>(${fmt(lo)}, ${existingMax.render(false)})', k: false);
          }
        }
        if (hi != null && cons['maxWidth'] == null) {
          final existingMin = cons['minWidth'];
          if (existingMin == null) {
            cons['maxWidth'] = nx(hi);
          } else if (appliedLoPx != null) {
            if (hi >= appliedLoPx) {
              cons['maxWidth'] = nx(hi);
            } else if (minW == null) {
              // Both `lo` and `hi` came from height bounds (`min-height > max-height`):
              // `min-height` wins per CSS 2.1 §10.7 so clamp `maxWidth >= minWidth`.
              cons['maxWidth'] = nx(appliedLoPx);
            }
          } else {
            cons['maxWidth'] = Lit('math.max<double>(${fmt(hi)}, ${existingMin.render(false)})', k: false);
          }
        }
      }
      final sw = w != null && w.isFixed
          ? _nonNegLenX(w)
          : naturalBox
          ? null
          : ((replaced || ratioWidth) && wAuto && natW != null
                ? nx(natW)
                : (ctx.fillW && (wAuto || (!options.referenceOnly && _isFullWidthShare(n)))
                      ? const Lit('double.infinity')
                      : null));
      // CSS 2.1 §10.5: resolve percentage `height` against an in-flow
      // containing block whose content height is statically definite (e.g.
      // `<div style="position:relative; height:132px"><img style="width:100%;height:100%">`).
      double? resolvedShareH;
      if (!ctx.tightH &&
          !_isAbs(n) &&
          h != null &&
          h.keyword == null &&
          h.share != null &&
          !h.viewport &&
          h.dart == null) {
        final parentH = _definiteContentHeight(n.parent);
        if (parentH != null) {
          var v = math.max(inset.v, parentH * h.share! + h.px);
          if (maxH != null && maxH.isPx) v = math.min(v, math.max(maxH.px, inset.v));
          if (minH != null && minH.isPx) v = math.max(v, minH.px);
          resolvedShareH = v;
        }
      }
      final ratioH = body is Call && body.name == 'RatioBox' ? null : _ratioHeight(n, ctx, s, inset);
      final sh = h != null && h.isFixed
          ? _nonNegLenX(h)
          : resolvedShareH != null
          ? nx(resolvedShareH)
          : ratioH != null
          ? nx(ratioH)
          : (replaced && hAuto && natH != null && !naturalBox ? nx(natH) : null);
      if (((w?.share != null && !_plainExpandedNodes.contains(n)) || (h?.share != null && resolvedShareH == null)) &&
          ctx.parent != Parent.flexLine) {
        stats.gap('% size outside flex');
      }
      // Inside a `ConstrainedBox(maxWidth: X)` or percentage `FractionalConstraints`
      // cap, use `FractionallySizedBox(widthFactor: 1)` rather than
      // `SizedBox(width: double.infinity)` so `computeMaxIntrinsicHeight` and
      // `computeMaxIntrinsicWidth` preserve finite bounded widths instead of
      // propagating `double.infinity` into `Text`/`IntrinsicHeight`.
      final shareMaxW = maxW != null && maxW.keyword == null && maxW.share != null && !maxW.viewport;
      final shareMinW = minW != null && minW.keyword == null && minW.share != null && !minW.viewport;
      final fracFillW = !options.referenceOnly &&
          (cons['maxWidth'] != null || shareMaxW) &&
          sw != null &&
          sw.render(true) == 'double.infinity';
      if (fracFillW) {
        if (sh != null || body == null) {
          body = Call('SizedBox', named: {'height': sh, 'child': body});
        }
        body = Call('FractionallySizedBox', named: {'widthFactor': const Lit('1'), 'child': body});
      } else if (sw != null || sh != null || body == null) {
        body = Call('SizedBox', named: {'width': sw, 'height': sh, 'child': body});
      }
      if (cons.values.any((v) => v != null)) {
        // Not a const constructor: it asserts its constraints are valid.
        body = Call(
          'ConstrainedBox',
          named: {
            'constraints': Call('BoxConstraints', named: cons),
            'child': body,
          },
          ctorConst: false,
        );
      }
      // CSS Sizing 3 / Values 4: percentage or `calc(P% ± Xpx)` `max-width` /
      // `min-width` (e.g. `max-width: calc(50% - 10px)` or `min(88%, 640px)`).
      final swUnfixed = sw == null || sw.render(true) == 'double.infinity';
      final swFixedPx = (w != null && w.isPx) ? w.px : (sw is Lit ? double.tryParse(sw.code) : null);
      final ancRoomW = swFixedPx != null && !n.ranges.any((r) => r.style.containsKey('width'))
          ? _ancestorRoomW(n, allowRootFloor: false, bandFloor: true)
          : null;
      final replacedSafeFullMaxW =
          _Flow._replacedTags.contains(n.tag) &&
          (((fracFillW || _isFullWidthShare(n)) && (ctx.tightW || ctx.fillW || _widthFromAbove(n, forLayout: true))) ||
              (swFixedPx != null && ancRoomW != null && ancRoomW >= swFixedPx + 0.5));
      // `max-width: 100%` is the room the box is handed, and says no more than
      // that but where an `IntrinsicHeight` asks how deep a box of a stated or
      // a picture's width is: that one hears of the room, not of its width.
      final redundantFullMaxW = !options.referenceOnly &&
          shareMaxW &&
          !shareMinW &&
          maxW.share == 1 &&
          maxW.px == 0 &&
          ((swUnfixed && !_Flow._replacedTags.contains(n.tag)) ||
              replacedSafeFullMaxW ||
              (h?.isFixed ?? false) ||
              !_askedForDepth(n));
      if ((shareMaxW || shareMinW) && !redundantFullMaxW) {
        if (!options.referenceOnly &&
            shareMaxW &&
            !shareMinW &&
            maxW.px == 0 &&
            maxW.share! > 0 &&
            maxW.share! < 1 &&
            fracFillW &&
            body is Call &&
            body.name == 'FractionallySizedBox' &&
            body.named['widthFactor']?.render(true) == '1') {
          body = Call(
            'FractionallySizedBox',
            named: {'widthFactor': nx(maxW.share!), 'child': body.named['child']},
          );
        } else {
          _usesCssBox = true;
          body = _cssBox(
            Call(
              'FractionalConstraints',
              named: {
                if (shareMinW) 'minFactor': nx(minW.share!),
                if (shareMinW && minW.px != 0) 'minOffset': nx(minW.px),
                if (shareMaxW) 'maxFactor': nx(maxW.share!),
                if (shareMaxW && maxW.px != 0) 'maxOffset': nx(maxW.px),
                'child': body,
              },
            ),
            shareMinW ? (shareMaxW ? 'percentage-min-and-max-width' : 'percentage-min-width') : 'percentage-max-width',
          );
        }
      } else if (maxW == null) {
        if (_bbBounded(n, 'max-width', horizontal: true) case final bm? when bm.preferred.share != null) {
          if (bm.max != null && bm.max!.isFixed && bm.min == null && !bm.preferred.viewport) {
            _usesCssBox = true;
            body = _cssBox(
              Call(
                'FractionalConstraints',
                named: {
                  'maxFactor': nx(bm.preferred.share!),
                  'maxOffset': bm.preferred.px == 0 ? null : nx(bm.preferred.px),
                  'otherMaxFactor': const Lit('0'),
                  'otherMaxOffset': _lenX(bm.max!),
                  'child': body,
                },
              ),
              'least-of-share-and-length',
            );
          }
        }
      }
    }
    return body ?? Call('SizedBox');
  }

  /// Whether [n] sits inside an ancestor horizontal scroll container
  /// (`overflow-x: auto | scroll`) before any `position: fixed` break.
  bool _inHorizontalScroll(Node n) {
    for (var c = n, p = n.parent; p != null; c = p, p = p.parent) {
      if (c['position'] == 'fixed') return false;
      if (!identical(p, page.root) && _scrollsOn(p, 'x')) return true;
    }
    return false;
  }

  /// Strips an outer `SizedBox(width: double.infinity, ...)` emitted for block
  /// fill before wrapping in `Spill(axis: Axis.horizontal, fill: true, ...)`,
  /// since `Spill(fill: true)` already applies `minWidth: maxW` while relaxing
  /// `maxWidth: double.infinity` (an inner `width: double.infinity` would force
  /// infinite width and throw).
  static X _stripOuterInfiniteWidth(X x) {
    if (x case final Call c when c.name == 'SizedBox' && c.named['width']?.render(true) == 'double.infinity') {
      final child = c.named['child'];
      if (child == null) return x;
      if (c.named['height'] == null && c.named['key'] == null) return child;
      return Call('SizedBox', named: {...c.named}..remove('width'), ctorConst: c.ctorConst)..why = c.why;
    }
    if (x case final Call c
        when c.name == 'ConstrainedBox' && c.named['child'] != null && c.named['key'] == null) {
      final inner = _stripOuterInfiniteWidth(c.named['child']!);
      if (!identical(inner, c.named['child'])) {
        return Call('ConstrainedBox', named: {...c.named, 'child': inner}, ctorConst: c.ctorConst)..why = c.why;
      }
    }
    return x;
  }

  static bool _isFiniteExtentX(X? v) => switch (v) {
    null || Param() => false,
    Named n => _isFiniteExtentX(n.inner),
    Tok t => _isFiniteExtentX(t.value),
    Pick p => p.runs.isNotEmpty && p.runs.every((run) => _isFiniteExtentX(run.$2)),
    Call(name: '?', pos: [_, final on, final off]) => _isFiniteExtentX(on) && _isFiniteExtentX(off),
    _ => !const {'null', 'double.infinity'}.contains(v.render(true)),
  };

  static bool _hasFiniteMaximum(X? cons, {required bool horizontal}) {
    if (cons is! Call) return false;
    if (cons.name == 'BoxConstraints') return _isFiniteExtentX(cons.named[horizontal ? 'maxWidth' : 'maxHeight']);
    if (cons.name == 'BoxConstraints.tightFor') return _isFiniteExtentX(cons.named[horizontal ? 'width' : 'height']);
    return false;
  }

  static bool _hasFlexItem(X? x) => switch (x) {
    null => false,
    Ref r => _hasFlexItem(r.call ?? r.body),
    Named n => _hasFlexItem(n.inner),
    Cond c => _hasFlexItem(c.item),
    ForX f => _hasFlexItem(f.body),
    Pick p => p.runs.any((r) => _hasFlexItem(r.$2)),
    Sel s => _hasFlexItem(s.on) || _hasFlexItem(s.off),
    ListX l => l.items.any(_hasFlexItem),
    Call c when c.name == '?' && c.pos.length == 3 => _hasFlexItem(c.pos[1]) || _hasFlexItem(c.pos[2]),
    Call c when const {'Expanded', 'Flexible', 'Spacer'}.contains(c.name) => true,
    _ => false,
  };

  /// Whether [x] contains an unguarded horizontal layout hazard under
  /// `maxWidth: double.infinity` (e.g. a horizontal `Row`/`Flex` with
  /// `Expanded`/`Flexible`/`Spacer`, `Column(crossAxisAlignment: stretch)`,
  /// `SizedBox(width: double.infinity)`, `SizedBox.expand`, `OverflowBox`
  /// without `fit: .deferToChild`, or `AspectRatio` with no finite height).
  static bool _hasUnboundedHorizHazard(X? x) => _walkUnboundedHoriz(x, {}, boundedH: false);

  static bool _tableAllFixedWidth(Call c) {
    final def = c.named['defaultColumnWidth'];
    if (def != null) {
      final defStr = def.render(true);
      if (defStr.startsWith('FixedColumnWidth(')) return true;
    }
    final cw = c.named['columnWidths'];
    if (cw == null) return false;
    final cwStr = cw.render(true);
    if (cwStr.contains('FlexColumnWidth') ||
        cwStr.contains('FractionColumnWidth') ||
        cwStr.contains('IntrinsicColumnWidth')) {
      return false;
    }
    if (!cwStr.contains('FixedColumnWidth')) return false;
    final rows = c.named['children'];
    if (rows is ListX && rows.items.isNotEmpty) {
      final firstRow = rows.items.first;
      if (firstRow is Call && firstRow.name == 'TableRow' && firstRow.named['children'] is ListX) {
        final colCount = (firstRow.named['children']! as ListX).items.length;
        for (var i = 0; i < colCount; i++) {
          if (!cwStr.contains('$i: FixedColumnWidth(')) return false;
        }
        return colCount > 0;
      }
    }
    return false;
  }

  static bool _walkUnboundedHoriz(X? x, Set<(X, bool)> seen, {required bool boundedH}) {
    if (x == null || !seen.add((x, boundedH))) return false;
    bool walk(X? child, {bool? height}) => _walkUnboundedHoriz(child, seen, boundedH: height ?? boundedH);
    switch (x) {
      case Ref r:
        return walk(r.call ?? r.body);
      case Named n:
        return walk(n.inner);
      case Cond c:
        return walk(c.item);
      case ForX f:
        return walk(f.body);
      case Fn f:
        return walk(f.body);
      case Pick p:
        return p.runs.any((r) => walk(r.$2));
      case ListX l:
        return l.items.any(walk);
      case Call c when c.name == '?' && c.pos.length == 3:
        return walk(c.pos[1]) || walk(c.pos[2]);
      case Call c:
        final child = c.named['child'], children = c.named['children'];
        switch (c.name) {
          case 'SizedBox.expand':
            return true;
          case 'AspectRatio':
            return !boundedH;
          case 'IntrinsicHeight':
            return walk(child, height: true);
          case 'SizedBox.shrink' ||
              'SizedBox.square' ||
              'SizedBox.fromSize' ||
              'IntrinsicWidth' ||
              'ShrinkWidth' ||
              'MinContentWidth' ||
              'FlexLine' ||
              'Tracks' ||
              'TableBox' ||
              'Positioned' ||
              'Positioned.fill' ||
              'Positioned.fromRect':
            return false;
          case 'Table':
            return !_tableAllFixedWidth(c);
          case 'FractionallySizedBox':
            if (c.named['widthFactor'] != null) return true;
            return walk(child);
          case 'LayoutBuilder':
            return true;
          case 'SizedBox' || 'Container' || 'AnimatedContainer' || 'ConstrainedBox':
            final w = c.named['width'];
            if (w != null && w.render(true) == 'double.infinity') return true;
            final constraints = c.named['constraints'];
            if (_isFiniteExtentX(w) || _hasFiniteMaximum(constraints, horizontal: true)) return false;
            final high =
                boundedH || _isFiniteExtentX(c.named['height']) || _hasFiniteMaximum(constraints, horizontal: false);
            return walk(child, height: high);
          case 'LimitedBox':
            if (_isFiniteExtentX(c.named['maxWidth'])) return false;
            return walk(child, height: boundedH || _isFiniteExtentX(c.named['maxHeight']));
          case 'OverflowBox':
            final fit = c.named['fit']?.render(true) ?? '';
            if (!fit.endsWith('deferToChild')) return true;
            if (_isFiniteExtentX(c.named['maxWidth'])) return false;
            final max = c.named['maxHeight'];
            return walk(child, height: max == null ? boundedH : _isFiniteExtentX(max));
          case 'Row':
            return _hasFlexItem(children) || walk(children);
          case 'Flex' || 'Column':
            final dir = c.name == 'Column' ? 'Axis.vertical' : c.named['direction']?.render(true);
            if (dir != 'Axis.vertical' && dir != '.vertical') {
              if (_hasFlexItem(children)) return true;
              if (dir == 'Axis.horizontal' || dir == '.horizontal') return walk(children);
            }
            final ca = c.named['crossAxisAlignment']?.render(true) ?? '';
            // A vertical flex measures its non-flex children without height.
            return ca.endsWith('.stretch') || walk(children, height: false);
          case 'UnconstrainedBox' || 'FittedBox':
            return walk(child, height: false);
          case 'Spill' || 'SingleChildScrollView':
            final axis = c.named[c.name == 'Spill' ? 'axis' : 'scrollDirection']?.render(true);
            return walk(child, height: boundedH && (axis == 'Axis.horizontal' || axis == '.horizontal'));
          case 'Stack':
            if (children is ListX) {
              for (final k in children.items) {
                if (k is Call && k.name.startsWith('Positioned')) continue;
                if (walk(k)) return true;
              }
              return false;
            }
            return walk(children);
          default:
            return walk(child) || walk(children) || walk(c.named['builder']);
        }
      default:
        return false;
    }
  }

  /// Whether [x] contains a `LayoutBuilder` reachable by an enclosing
  /// `IntrinsicWidth` intrinsic-dimension query (violating Flutter/I7).
  static bool _hasLayoutBuilderForIntrinsic(X? x) {
    final seen = Set<X>.identity();
    bool walk(X? node) {
      if (node == null || !seen.add(node)) return false;
      switch (node) {
        case Ref r:
          return walk(r.call ?? r.body);
        case Named n:
          return walk(n.inner);
        case Cond c:
          return walk(c.item);
        case ForX f:
          return walk(f.body);
        case Pick p:
          return p.runs.any((r) => walk(r.$2));
        case Sel s:
          return walk(s.on) || walk(s.off);
        case ListX l:
          return l.items.any(walk);
        case Call c when c.name == '?' && c.pos.length == 3:
          return walk(c.pos[1]) || walk(c.pos[2]);
        case Call c:
          if (c.name == 'LayoutBuilder') return true;
          if (c.name == 'Positioned' || c.name == 'Positioned.fill' || c.name == 'Positioned.fromRect') return false;
          var found = false;
          c.visitChildren((child) {
            if (!found && walk(child)) found = true;
          });
          return found;
        default:
          return false;
      }
    }

    return walk(x);
  }

  /// Whether [x] contains an unbounded `width: double.infinity` box that would
  /// return `double.infinity` from `getMaxIntrinsicWidth` inside `IntrinsicWidth`.
  static bool _hasInfiniteWidthChild(X? x) {
    final seen = Set<X>.identity();
    bool walk(X? node) {
      if (node == null || !seen.add(node)) return false;
      switch (node) {
        case Ref r:
          return walk(r.call ?? r.body);
        case Named n:
          return walk(n.inner);
        case Cond c:
          return walk(c.item);
        case ForX f:
          return walk(f.body);
        case Pick p:
          return p.runs.any((r) => walk(r.$2));
        case Sel s:
          return walk(s.on) || walk(s.off);
        case ListX l:
          return l.items.any(walk);
        case Call c when c.name == '?' && c.pos.length == 3:
          return walk(c.pos[1]) || walk(c.pos[2]);
        case Call c:
          if (c.name == 'SizedBox.expand') return true;
          if (c.name == 'SizedBox' || c.name == 'Container' || c.name == 'AnimatedContainer') {
            final w = c.named['width'];
            if (w != null && w.render(true) == 'double.infinity') return true;
            if (_isFiniteExtentX(w) || _hasFiniteMaximum(c.named['constraints'], horizontal: true)) return false;
          }
          if (c.name == 'ConstrainedBox' && _hasFiniteMaximum(c.named['constraints'], horizontal: true)) return false;
          if (c.name == 'Positioned' || c.name == 'Positioned.fill' || c.name == 'Positioned.fromRect') return false;
          var found = false;
          c.visitChildren((child) {
            if (!found && walk(child)) found = true;
          });
          return found;
        default:
          return false;
      }
    }

    return walk(x);
  }

  /// The width keywords, and a picture at a share of its container, round
  /// the sized box.
  X _keywordWidth(Node n, Ctx ctx, X drawn, _Sizes s) {
    final tag = n.tag, ratio = s.ratio;
    final hasMaxW = _bb(n, 'max-width', horizontal: true) != null;
    // `width: fit-content` and `max-content` (css-sizing-3 3.2): the
    // content's width, up to the room for fit-content.
    switch (n['width']) {
      case 'fit-content' || '-webkit-fit-content':
        final fitsAtLarge = !options.referenceOnly &&
            _unbreakable(n) &&
            (() {
              final room = _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true);
              final w = _larger(() => _estNaturalNodeW(n));
              return w != null && (room == null ? w <= 240.0 : w <= room);
            })();
        drawn = fitsAtLarge && !_hasLayoutBuilderForIntrinsic(drawn) && !_hasInfiniteWidthChild(drawn)
            ? Call('IntrinsicWidth', named: {'child': drawn})
            : _shrinkWidth(drawn, node: n);
      case 'max-content':
        if (!_hasLayoutBuilderForIntrinsic(drawn) && !_hasInfiniteWidthChild(drawn)) {
          drawn = Call('IntrinsicWidth', named: {'child': drawn});
        } else {
          final stripped = _stripOuterInfiniteWidth(drawn);
          if (!_hasLayoutBuilderForIntrinsic(stripped) && !_hasInfiniteWidthChild(stripped)) {
            drawn = Call('IntrinsicWidth', named: {'child': stripped});
          } else {
            _usesCssBox = true;
            drawn = _cssBox(Call('ShrinkWidth', named: {'child': stripped}), _shrinkWhy(stripped));
          }
        }
        if (!hasMaxW && _inHorizontalScroll(n)) {
          _usesCssBox = true;
          drawn = Call('Spill', named: {'axis': const Lit('Axis.horizontal'), 'child': drawn});
        }
      case 'min-content':
        _usesCssBox = true;
        drawn = Call('MinContentWidth', named: {'child': drawn});
    }
    if (n['min-width'] == 'max-content' && n['width'] != 'max-content' && !hasMaxW) {
      final isInline = _display(n).startsWith('inline');
      if (isInline) {
        final alreadyIntrinsic = drawn is Call && drawn.name == 'IntrinsicWidth';
        if (!alreadyIntrinsic && !_hasLayoutBuilderForIntrinsic(drawn) && !_hasInfiniteWidthChild(drawn)) {
          _usesCssBox = true;
          drawn = Call(
            'Spill',
            named: {
              'axis': const Lit('Axis.horizontal'),
              'child': Call('IntrinsicWidth', named: {'child': drawn}),
            },
          );
        } else if (!_hasUnboundedHorizHazard(drawn)) {
          _usesCssBox = true;
          drawn = Call('Spill', named: {'axis': const Lit('Axis.horizontal'), 'child': drawn});
        }
      } else {
        final stripped = _stripOuterInfiniteWidth(drawn);
        if (!_hasUnboundedHorizHazard(stripped)) {
          _usesCssBox = true;
          drawn = Call(
            'Spill',
            named: {'axis': const Lit('Axis.horizontal'), 'fill': const Lit('true'), 'child': stripped},
          );
        } else if (!_hasLayoutBuilderForIntrinsic(stripped) && !_hasInfiniteWidthChild(stripped)) {
          _usesCssBox = true;
          drawn = Call(
            'Spill',
            named: {
              'axis': const Lit('Axis.horizontal'),
              'fill': const Lit('true'),
              'child': Call('IntrinsicWidth', named: {'child': stripped}),
            },
          );
        }
      }
    }

    if (const {'min-content', 'max-content', 'fit-content'}.contains(n['width']) &&
        _display(n).contains('grid') &&
        n.elementKids.any(_childRatioReadsHeight)) {
      final height = _bb(n, 'height', horizontal: false);
      if (height != null &&
          height.isFixed &&
          _bb(n, 'max-height', horizontal: false) == null &&
          (_bb(n, 'min-height', horizontal: false)?.isZero ?? true)) {
        drawn = Call('SizedBox', named: {'height': _lenX(height), 'child': drawn});
      }
    }

    // A picture at a share of its container asks a track or a shrinking
    // line for nothing at its narrowest and for its natural width at its
    // widest (css-sizing-3 5.2.1). When its width is fixed from above
    // (`_widthFromAbove`, so no bare `1fr` track or shrinking flex queries its
    // `minIntrinsicWidth`) and it fills a tight width, omit `Compressible`.
    // Keep `Compressible` whenever an ancestor is a row flex item with
    // `min-width: auto` (`!_leastZero`), because `FlexLine` queries its
    // `minIntrinsicWidth` to compute automatic minimum width.
    final answers = _answersCompressible(n, ctx);
    final formPctControl =
        !options.referenceOnly &&
        (tag == 'input' || tag == 'select' || tag == 'textarea') &&
        (parseLen(n['width'])?.share ?? 0) != 0 &&
        (_hasAutoMinRowFlexAncestor(n) || _hasAutoMinGridAncestor(n));
    if (formPctControl) {
      _usesCssBox = true;
      drawn = Call(
        'Compressible',
        named: {'natural': nx(200), 'child': drawn},
      );
    } else if (answers) {
      final natural = (tag == 'svg' ? _svgDims(n.svg ?? '').$1 : _natural[n]?.$1) ?? 300.0;
      _usesCssBox = true;
      drawn = Call(
        'Compressible',
        named: {
          'natural': nx(natural),
          // Only advertise ratio-derived `naturalHeight` when height actually
          // comes from `aspect-ratio` (`s.byRatio`); otherwise an explicit
          // `height: 112px` would be overridden by `RenderCompressible`'s
          // intrinsic height query inside `IntrinsicHeight` rows.
          'naturalHeight': s.byRatio && ratio != null && ratio > 0 ? nx(natural / ratio) : null,
          'child': drawn,
        },
      );
    }
    return drawn;
  }

  /// Whether [n] is a picture at a share of its container that something may
  /// ask how wide it wants to be: drawn in a [Compressible].
  bool _answersCompressible(Node n, Ctx ctx) {
    final autoMinFlex = _hasAutoMinRowFlexAncestor(n);
    final autoMinGrid = !autoMinFlex && _hasAutoMinGridAncestor(n);
    final ratioFixedW =
        !autoMinFlex &&
        (_statedRatio(n) != null || (n.parent != null && _statedRatio(n.parent!) != null)) &&
        _widthFromAbove(n, forLayout: true);
    final stackFixedW = !options.referenceOnly && !autoMinFlex && ctx.parent == Parent.stack && ctx.tightW;
    return _compressible(n) &&
        !stackFixedW &&
        (options.referenceOnly ||
            autoMinFlex ||
            (!ctx.tightW && !ctx.fillW) ||
            !_isFullWidthShare(n) ||
            (!_widthFromAbove(n, forLayout: true) && !ratioFixedW) ||
            (autoMinGrid && !ratioFixedW));
  }

  /// Whether no question of how wide [n] wants to be reaches its ratio, where
  /// Flutter's `AspectRatio` answers from the height it is asked at and CSS
  /// from its content ([_hasIntrinsicWidthAncestor]): nothing asks, or a
  /// picture's [Compressible] answers.
  bool _ratioUnasked(Node n, Ctx ctx, {required bool replaced}) =>
      !_hasIntrinsicWidthAncestor(n) || (replaced && _answersCompressible(n, ctx));

  /// A table's width: a share of its box that its columns may run past, or
  /// shrink-to-fit in a block flow.
  X _tableWidth(Node n, X box) {
    // A table as wide as a share of its box is still as wide as its columns
    // need, past the box where they need more (CSS 2.1 17.5.2): the box is
    // the room it reports, and the table inside runs on (css_box's TableBox
    // takes a floor with no ceiling as the width it was given).
    final d = _display(n);
    if ((d == 'table' || d == 'inline-table') &&
        (parseLen(n['width'])?.share ?? 0) > 0 &&
        (!_plainTables.contains(n) || _plainSpillTables.contains(n))) {
      _usesCssBox = true;
      final inner = _plainSpillTables.contains(n) ? _stripOuterInfiniteWidth(box) : box;
      return Call('Spill', named: {'axis': const Lit('Axis.horizontal'), 'fill': const Lit('true'), 'child': inner});
    }
    // A table of `auto` width in a block flow is as wide as its columns
    // need, up to the room (CSS 2.1 17.5.2: shrink-to-fit), not stretched
    // across it: css_box's TableBox takes a tight width as one worked out
    // for it. An empty one is no wide at all.
    if (d == 'table' && _tableShrinks(n)) {
      return Call(
        'Align',
        named: {'alignment': Lit(_rtl(n.parent!) ? 'Alignment.topRight' : 'Alignment.topLeft'), 'child': box},
      );
    }
    return box;
  }

  /// Whether table [n] sits at the start of a block flow at the width its
  /// columns come to: `auto` width, in flow, its side margins not `auto`
  /// (which the flow's cell places by) and no legacy centring round it.
  bool _tableShrinks(Node n) {
    final p = n.parent;
    if (p == null || _isAbs(n) || (n['float'] ?? 'none') != 'none') return false;
    if (!const {'block', 'flow-root', 'list-item', 'inline-block', 'table-cell'}.contains(_display(p))) return false;
    final w = parseLen(n['width']);
    if (w != null && !w.isAuto) return false;
    for (final s in ['left', 'right']) {
      if (parseLen(n['margin-$s'])?.isAuto ?? false) return false;
    }
    final align = (p.text ?? _inheritedText(p))['text-align'] ?? p['text-align'];
    return align != '-webkit-center' && align != '-webkit-right';
  }

  /// The bounds a preferred aspect ratio [r] carries across for a box of no
  /// frame: the least and greatest width its height bounds give, and its own
  /// greatest height (the cap on what its content holds it open to). Px
  /// bounds only.
  (double?, double?, double?) _ratioBounds(Node n, double r, {Edges inset = Edges.zero}) {
    double? px(String p, bool h) {
      final l = _bb(n, p, horizontal: h);
      return l != null && l.isPx ? math.max(0.0, l.px - (h ? inset.h : inset.v)) : null;
    }

    final minH = px('min-height', false), maxH = px('max-height', false);
    final wLo = minH != null && minH > 0 ? minH * r : null, wHi = maxH == null ? null : maxH * r;
    // The content holds the box open past its ratio up to its own greatest
    // height (css-sizing-4 5.2, the automatic minimum size "capped by its
    // maximum size"): Chrome keeps an in-flow `max-width: 40px;
    // aspect-ratio: 2` 60 tall round 60 of content. A column flex item's
    // content size suggestion is clamped by its greatest cross size through
    // the ratio as well (css-flexbox-1 4.5), and Chrome caps an absolutely
    // positioned box the same way: there `max-width: 50px; aspect-ratio: 3`
    // is 16.7 tall whatever its words need.
    final maxW = px('max-width', true);
    final p = n.parent;
    final column = p != null && _isFlexBox(p) && (p['flex-direction'] ?? 'row').startsWith('column');
    final cap = maxW != null && (_isAbs(n) || column) ? math.min(maxH ?? double.infinity, maxW / r) : maxH;
    return (wLo, wHi, cap);
  }

  /// Whether a flex item down a column is as wide as its content, up to
  /// the line's width (css-flexbox-1 9.4, 9.5): an item that is not
  /// stretched across the line, by its alignment or an auto margin, and
  /// says no width of its own. A box laying out lines fills what it is
  /// offered, so the content's width has to be asked for.
  bool _shrinksAcross(Node c, {required bool row, String? alignSelf}) {
    if (row || c.tag == 'svg' || c.tag == 'img') return false;
    final w = parseLen(c['width']);
    if (w != null && w.keyword != 'auto') return false;
    final p = _boxParent(c);
    if (p == null) return false;
    final self = alignSelf ?? c['align-self'];
    final a = self == null || self == 'auto' ? (p['align-items'] ?? 'normal') : self;
    final autoX = (parseLen(c['margin-left'])?.isAuto ?? false) || (parseLen(c['margin-right'])?.isAuto ?? false);
    return autoX || !(a == 'stretch' || a == 'normal');
  }

  /// Whether a grid item is as wide as its content, up to its area: one
  /// justified other than `stretch`, or with an auto margin across, that
  /// says no width (css-grid-1 11.3, css-align-3 6.1).
  bool _shrinksInArea(Node c) {
    if (c.tag == 'svg' || c.tag == 'img') return false;
    final w = parseLen(c['width']);
    if (w != null && w.keyword != 'auto') return false;
    if (_isRenderedLegend(c)) return true;
    final self = c['justify-self'];
    final a = self == null || self == 'auto' ? (_boxParent(c)?['justify-items'] ?? 'normal') : self;
    final autoX = (parseLen(c['margin-left'])?.isAuto ?? false) || (parseLen(c['margin-right'])?.isAuto ?? false);
    return autoX || !(a == 'stretch' || a == 'normal' || a == 'legacy');
  }

  /// Shrink-to-fit (CSS 2.1 10.3.5): the content's width, narrowed to the
  /// room where that is less, never under the longest word.
  ///
  /// [measured]: what lays the box out asks for its least width and leaves it no
  /// less, as a `FlexLine` does an item across it, an `InlineFlow` an atom and
  /// `Tracks` a cell. An `IntrinsicWidth` answers with the width of all of its
  /// content, so content that wraps has to be known to fit.
  X _shrinkWidth(X child, {Node? node, bool measured = false}) {
    if (!options.referenceOnly && _contentWide(child)) return child;
    if (!options.referenceOnly &&
        node != null &&
        // Content that stands on one line whatever its room has one width.
        (_unbreakable(node) ||
            (!_needsTrueMinIntrinsicWidth(node, across: measured) && (!measured || _fitsAcross(node)))) &&
        node.tag != 'img' &&
        node.tag != 'svg' &&
        (node['aspect-ratio'] ?? 'auto') == 'auto' &&
        !node.elementKids.any((k) => (k['aspect-ratio'] ?? 'auto') != 'auto' || k.tag == 'img') &&
        !_hasLayoutBuilderForIntrinsic(child) &&
        !_hasInfiniteWidthChild(child)) {
      return Call('IntrinsicWidth', named: {'child': child});
    }
    if (!options.referenceOnly) {
      if (_asWideAsItsWidest(child) case final plain?) return plain;
    }
    _usesCssBox = true;
    return _cssBox(Call('ShrinkWidth', named: {'child': child}), _shrinkWhy(child, node: node));
  }

  /// Whether [n], an item of a column or a box on a line of text, is never wider
  /// at its content's width than what it is in, in any band and with larger text.
  /// The cell of a grid has less than its grid, and is not known to.
  bool _fitsAcross(Node n) {
    bool fits(Node n) {
      final p = _boxParent(n);
      if (p == null || _display(p) == 'grid' || _display(p) == 'inline-grid') return false;
      final asked = _asksFor(n, p);
      return asked != null && _fits(asked, _leastInner(p, bandFloor: false, own: true));
    }

    bool holds(Node n) => fits(n) && _larger(() => fits(n));
    return holds(n) && _everyBand(n).every((at) => at != null && holds(at.$2));
  }

  /// [x], a box round a `Column` that hands its items its own width, with
  /// items that take theirs instead: it is then as wide as the widest of them,
  /// and answers for its least width as they do. Null where an item is seen to
  /// be as wide as the column, or parts that width.
  X? _asWideAsItsWidest(X x) {
    if (x is Ref || x is Named) {
      X? inner;
      x.visitChildren((c) => inner = _asWideAsItsWidest(c));
      return inner == null ? null : x.mapChildren((_) => inner!);
    }
    if (x is! Call) return null;
    if (x.name != 'Column') {
      final child = x.named['child'];
      final inner = child != null && _Flex._widthThrough.contains(x.name) ? _asWideAsItsWidest(child) : null;
      return inner == null ? null : x.rebuild(named: {...x.named, 'child': inner});
    }
    final items = x.named['children'];
    if (items is! ListX ||
        items.items.isEmpty ||
        x.named['crossAxisAlignment']?.render(true) != 'CrossAxisAlignment.stretch') {
      return null;
    }
    final placed = [for (final item in items.items) _atItsOwnWidth(item)];
    final side = placed.first?.$1;
    if (side == null || placed.any((p) => p?.$1 != side)) return null;
    final column = x.rebuild(
      named: {
        ...x.named,
        'crossAxisAlignment': Lit('CrossAxisAlignment.$side'),
        'children': ListX([for (final p in placed) p!.$2]),
      },
    );
    return _Flex._answersItsDepth(column) ? column : null;
  }

  /// [x], an item of a column, no wider than its text, and the side of the
  /// column it stands at to look the same: `start`, `center` or `end`. Null
  /// where it holds more than text, or shows how wide it is.
  static (String, X)? _atItsOwnWidth(X x) {
    (String, X)? through(X child) {
      final inner = _atItsOwnWidth(child);
      if (inner == null) return null;
      return (inner.$1, x.mapChildren((c) => identical(c, child) ? inner.$2 : c));
    }

    if (x is Ref) return through(x.body);
    if (x is Named) return through(x.inner);
    if (x is! Call) return null;
    final child = x.named['child'];
    switch (x.name) {
      case 'Text' || 'Text.rich':
        final side = switch (x.named['textAlign']?.render(true)) {
          null || 'TextAlign.start' || 'TextAlign.left' => 'start',
          'TextAlign.center' => 'center',
          'TextAlign.end' || 'TextAlign.right' => 'end',
          _ => null,
        };
        return side == null ? null : (side, x);
      case 'Row':
        final along = x.named['mainAxisAlignment']?.render(true);
        if ((along != null && along != 'MainAxisAlignment.start') || _Flex._hasTightFlex(x)) return null;
        const least = 'MainAxisSize.min';
        if (x.named['mainAxisSize']?.render(true) == least) return ('start', x);
        return ('start', x.rebuild(named: {...x.named, 'mainAxisSize': const Lit(least)}));
      case 'ConstrainedBox':
        return child != null && _Flex._verticalOnlyConstraints(x.named['constraints']) ? through(child) : null;
      case 'DefaultTextStyle' || 'DefaultTextStyle.merge' when x.named['textAlign'] != null:
        return null;
      case 'Padding' ||
          'LineBox' ||
          'Transform.translate' ||
          'ClipRect' ||
          'DefaultTextStyle' ||
          'DefaultTextStyle.merge' ||
          'Semantics' ||
          'ExcludeSemantics' ||
          'KeyedSubtree':
        return child == null ? null : through(child);
      default:
        return null;
    }
  }

  /// Why [child], as wide as its content, is no `IntrinsicWidth`.
  String _shrinkWhy(X child, {Node? node}) {
    if (options.referenceOnly) return 'reference-path';
    if (_hasLayoutBuilderForIntrinsic(child)) return 'built-by-constraints';
    if (_hasInfiniteWidthChild(child)) return 'as-wide-as-its-room';
    bool rated(Node k) => k.tag == 'img' || k.tag == 'svg' || (k['aspect-ratio'] ?? 'auto') != 'auto';
    return node != null && (rated(node) || node.elementKids.any(rated)) ? 'fit-content-of-ratio' : 'fit-content-that-wraps';
  }

  bool _isFullWidthShare(Node n) {
    final w = parseLen(n['width']);
    return w != null && w.share == 1 && w.px == 0 && !w.viewport;
  }

  /// Whether [n]'s border box is as wide as what it stands in.
  bool _fillsWidth(Node n) => _isFullWidthShare(n) && (_borderBox(n) || (_padding(n) + _border(n)).h == 0);

  bool _isFullHeightShare(Node n) {
    final h = parseLen(n['height']);
    return h != null && h.share == 1 && h.px == 0 && !h.viewport;
  }

  /// Tightest definite pixel `max-width` bounding [n] (on [n] itself or an
  /// ancestor before any fixed-width box or grid/row layout boundary).
  ///
  /// Flutter's `RenderConstrainedBox.computeMaxIntrinsicHeight(width)` passes
  /// the unclamped `width` into `RenderAspectRatio`, inflating `IntrinsicHeight`
  /// rows unless `maxHeight: maxW / ratio` bounds the intrinsic height.
  /// Null too where a least width may be over it, which wins (CSS 2.1 10.4).
  double? _effectiveMaxWidthPx(Node n) {
    double? best;
    final selfMax = _bb(n, 'max-width', horizontal: true), selfMin = _bb(n, 'min-width', horizontal: true);
    final frame = (_padding(n) + _border(n)).h;
    if (selfMin != null && !selfMin.isAuto && !selfMin.isPx) return null;
    if (selfMax != null && selfMax.isPx) {
      final avail = selfMax.px - frame;
      if (avail > 0) best = avail;
    }
    var insetH = frame + _pxOf(n, 'margin-left') + _pxOf(n, 'margin-right');
    for (var p = n.parent; p != null && !identical(p, page.root); p = p.parent) {
      final pw = _bb(p, 'width', horizontal: true);
      if (pw != null && pw.isPx) break;
      final pm = _bb(p, 'max-width', horizontal: true);
      if (pm != null && pm.isPx) {
        final avail = pm.px - (_padding(p) + _border(p)).h - insetH;
        if (avail > 0) best = best == null ? avail : math.min(best, avail);
      }
      final pd = _display(p);
      if (pd == 'grid' || pd == 'inline-grid' || (pd == 'flex' && !(p['flex-direction'] ?? 'row').startsWith('column'))) {
        break;
      }
      insetH += (_padding(p) + _border(p)).h + _pxOf(p, 'margin-left') + _pxOf(p, 'margin-right');
    }
    return best == null || selfMin == null || !selfMin.isPx ? best : math.max(best, selfMin.px - frame);
  }

  /// Whether an ancestor queries this subtree's `minIntrinsicWidth` (CSS Grid
  /// auto tracks, inline-block/flex shrink-to-fit), where Flutter's
  /// `RenderAspectRatio.computeMinIntrinsicWidth(finiteHeight)` returns
  /// `height * aspectRatio` instead of CSS Sizing 4 §5.2's indefinite-height 0.
  bool _hasIntrinsicWidthAncestor(Node n) => _hasMinIntrinsicAncestor(n, includeRowFlex: false);

  /// Whether an ancestor can query this subtree's `minIntrinsicWidth` (including
  /// horizontal `FlexLine` rows enforcing CSS Flexbox §4.5 `min-width: auto`,
  /// non-`minmax(0,fr)` grids, inline-blocks, or tables). Wrapping wrappable
  /// content in Flutter's `IntrinsicWidth` under such an ancestor poisons
  /// `minIntrinsicWidth` to equal `maxIntrinsicWidth`; `ShrinkWidth` preserves it.
  ///
  /// [across]: [n] is an item of a column, and as wide as its content across it
  /// alone: where the column is a row at some widths, the item stands along it.
  bool _needsTrueMinIntrinsicWidth(Node n, {bool across = false}) =>
      _hasMinIntrinsicAncestor(n, includeRowFlex: true, across: across);

  bool _isPlainExpandedSlot(Node c, Node p) =>
      !options.referenceOnly &&
      _plainExpandedNodes.contains(c) &&
      !p.ranges.any(
        (b) =>
            b.style.containsKey('display') ||
            b.style.containsKey('grid-template-columns') ||
            b.style.containsKey('flex-direction'),
      );

  bool _isPlainRowParent(Node p) =>
      !options.referenceOnly &&
      _plainRowNodes.contains(p) &&
      !p.ranges.any(
        (b) =>
            b.style.containsKey('display') ||
            b.style.containsKey('grid-template-columns') ||
            b.style.containsKey('flex-direction'),
      );

  bool _hasMinIntrinsicAncestor(Node n, {required bool includeRowFlex, bool across = false}) {
    bool queriesMin(String? d, String? gtc, String? flexDir) {
      if (d == 'grid' || d == 'inline-grid') {
        final pTracks = _Grid._plainGridTracks(gtc, allowSingle: true);
        final definite = d == 'grid' &&
            pTracks != null &&
            pTracks.every((t) => t.kind == 'px' || (t.kind == 'fr' && t.minZero));
        return !definite;
      }
      if (d == 'inline-flex' || d == 'inline-block' || d == 'table' || d == 'table-cell') {
        return true;
      }
      if (includeRowFlex && d == 'flex' && !(flexDir ?? 'row').startsWith('column')) {
        return true;
      }
      return false;
    }

    bool hasDefiniteNonAutoBasis(Node node) {
      bool okBasis(String? rawBasis, String? rawMinW, String? rawMaxW) {
        final b = parseLen(rawBasis);
        if (b == null || b.keyword != null || b.viewport || b.dart != null) return false;
        if (!(b.isZero || b.isPx || (b.share != null && b.px == 0))) return false;
        final mn = parseLen(rawMinW);
        if (mn != null && mn.keyword != null && mn.keyword != 'auto') return false;
        final mx = parseLen(rawMaxW);
        if (mx != null && mx.keyword != null && mx.keyword != 'none') return false;
        return true;
      }

      if (!okBasis(node['flex-basis'], node['min-width'], node['max-width'])) return false;
      bool scrolls(String? v) => v == 'hidden' || v == 'scroll' || v == 'auto' || v == 'overlay';
      for (final r in node.ranges) {
        if (r.style.containsKey('flex-basis') || r.style.containsKey('min-width') || r.style.containsKey('max-width')) {
          if (!okBasis(
            r.style['flex-basis'] ?? node['flex-basis'],
            r.style['min-width'] ?? node['min-width'],
            r.style['max-width'] ?? node['max-width'],
          )) {
            return false;
          }
        }
        if (r.style.containsKey('min-width') ||
            r.style.containsKey('overflow') ||
            r.style.containsKey('overflow-x') ||
            r.style.containsKey('overflow-y')) {
          final rm = parseLen(r.style['min-width'] ?? node['min-width']);
          final rScroll = scrolls(r.style['overflow-x'] ?? node['overflow-x']) ||
              scrolls(r.style['overflow-y'] ?? node['overflow-y']) ||
              scrolls(r.style['overflow'] ?? node['overflow']);
          if (!((rm != null && rm.isZero) || rScroll)) return false;
        }
      }
      return true;
    }

    for (var c = n; ;) {
      if (_isAbs(c)) return false;
      final p = c.parent;
      if (p == null) return false;
      if (_isPlainExpandedSlot(c, p) || _isPlainRowParent(p)) {
        c = p;
        continue;
      }
      final pd = _display(p);
      // CSS Flexbox §4.5 / §9.2: a horizontal `flex` container (`RenderFlexLine`)
      // never queries `c.getMinIntrinsicWidth` when `c` has `min-width: 0` (or
      // clips overflow) AND a definite non-auto `flex-basis` across all bands.
      // Skip `p` and continue upward so any enclosing intrinsic ancestor (e.g.
      // `inline-block` or `table`) is still caught while normal block/viewport
      // flows cut off cleanly.
      if (!options.referenceOnly &&
          includeRowFlex &&
          pd == 'flex' &&
          p.ranges.every((b) => (b.style['display'] ?? pd) == 'flex') &&
          _leastZero(c, row: true) &&
          hasDefiniteNonAutoBasis(c)) {
        final pw = _bb(p, 'width', horizontal: true);
        final hasRangeW = p.ranges.any((b) => b.style.containsKey('width'));
        if (pw != null && pw.isPx && !hasRangeW) return false;
        c = p;
        continue;
      }
      if (queriesMin(pd, p['grid-template-columns'], p['flex-direction'])) return true;
      // A cell as wide as its content is held to the least of it.
      if (!options.referenceOnly && pd == 'grid' && !identical(c, n) && _shrinksInArea(c)) return true;
      for (final b in p.ranges) {
        final shown = b.style['display'] ?? pd;
        if (across && identical(c, n) && pd == 'flex' && shown == 'flex') continue;
        if (queriesMin(
          shown,
          b.style['grid-template-columns'] ?? p['grid-template-columns'],
          b.style['flex-direction'] ?? p['flex-direction'],
        )) {
          return true;
        }
      }
      final pw = _bb(p, 'width', horizontal: true);
      final hasRangeW = p.ranges.any((b) => b.style.containsKey('width'));
      if (pw != null && pw.isPx && !hasRangeW) return false;
      c = p;
    }
  }

  /// Statically definite content-box height of containing block [p] (CSS 2.1
  /// §10.5), walking through fixed-px or static percentage chains while
  /// refusing viewport-relative or responsive-range heights.
  double? _definiteContentHeight(Node? p) {
    if (p == null) return null;
    if (p.ranges.any((r) => r.style.containsKey('height') || r.style.containsKey('padding-top') || r.style.containsKey('padding-bottom'))) {
      return null;
    }
    final ph = _bb(p, 'height', horizontal: false);
    if (ph == null || ph.keyword != null || ph.viewport || ph.dart != null) return null;
    final insetV = (_padding(p) + _border(p)).v;
    if (ph.isPx) return math.max(0.0, ph.px - insetV);
    if (ph.share != null && !_isAbs(p)) {
      final anc = _definiteContentHeight(p.parent);
      if (anc != null) return math.max(0.0, anc * ph.share! + ph.px - insetV);
    }
    return null;
  }

  /// The width of [p]'s content box where it is a stated length, or a share of
  /// one, that no other declaration of [p]'s changes.
  double? _definiteContentWidth(Node? p) {
    if (p == null || p.ranges.any((r) => r.style.keys.any(const {'width', 'padding-left', 'padding-right'}.contains))) {
      return null;
    }
    final w = _bb(p, 'width', horizontal: true);
    if (w == null || w.keyword != null || w.viewport || w.dart != null) return null;
    for (final bound in const ['min-width', 'max-width']) {
      if (parseLen(p[bound]) case final l? when l.keyword == null && !l.isZero) return null;
    }
    final inset = (_padding(p) + _border(p)).h;
    if (w.isPx) return math.max(0.0, w.px - inset);
    if (w.share == null || _isAbs(p)) return null;
    final above = _definiteContentWidth(p.parent);
    return above == null ? null : math.max(0.0, above * w.share! + w.px - inset);
  }

  /// Whether [n] sits inside a horizontal flex item whose `min-width` is
  /// `auto` (`!_leastZero`), before any fixed-width box cuts off intrinsic
  /// width propagation.
  bool _hasAutoMinRowFlexAncestor(Node n) {
    for (var c = n; ;) {
      if (!identical(c, n)) {
        final w = _bb(c, 'width', horizontal: true);
        if (w != null && w.isFixed) return false;
      }
      final p = c.parent;
      if (p == null) return false;
      if (_isAbs(c)) return false;
      if (_isPlainExpandedSlot(c, p) || _isPlainRowParent(p)) {
        c = p;
        continue;
      }
      final pd = _display(p);
      if ((pd == 'flex' || pd == 'inline-flex') && !_columnFlex(p)) {
        if (!_leastZero(c, row: true)) return true;
      }
      c = p;
    }
  }

  /// Whether [n] sits inside a CSS Grid ancestor with an `auto` or bare `fr`
  /// column track (which queries descendants' `minIntrinsicWidth` to size the
  /// track) without an intervening fixed width or `min-width: 0` cutoff.
  bool _hasAutoMinGridAncestor(Node n) {
    var c = n;
    while (true) {
      if (!identical(c, n)) {
        final w = _bb(c, 'width', horizontal: true);
        if (w != null && w.isFixed) return false;
      }
      final p = c.parent;
      if (p == null || _isAbs(c)) return false;
      if (_isPlainExpandedSlot(c, p) || _isPlainRowParent(p)) {
        c = p;
        continue;
      }
      final pd = _display(p);
      if (pd == 'grid' || pd == 'inline-grid') {
        if (!_leastZero(c, row: true)) {
          final cols = (p['grid-template-columns'] ?? 'none').trim();
          final pTracks = _Grid._plainGridTracks(cols, allowSingle: true);
          final allMinZero = pTracks != null && pTracks.every((t) => t.kind == 'px' || (t.kind == 'fr' && t.minZero));
          if (!allMinZero) return true;
        }
      }
      c = p;
    }
  }

  /// Whether [n] is a picture whose `width` or `max-width` is a share.
  bool _compressible(Node n) {
    if (n.tag != 'svg' && n.tag != 'img') return false;
    if (!options.referenceOnly) {
      // Global CSS resets (`img, svg { max-width: 100% }`) do not make
      // explicitly pixel-sized icons/avatars or bounded-width images compressible.
      final w = parseLen(n['width']);
      if (w != null && w.isPx && (w.px <= 160 || _widthFromAbove(n))) return false;
      if (n.tag == 'svg' && (w == null || w.isAuto)) {
        final aw = _svgAttrSize(n, attrsOnly: true).$1;
        if (aw != null && aw <= 160) return false;
      }
    }
    return (parseLen(n['width'])?.share ?? 0) != 0 || (parseLen(n['max-width'])?.share ?? 0) != 0;
  }
}

/// Check an exact layout graph before scroll and width lowering can wrap it.
extension SizingGraphForTest on PostStateGraphForTest {
  bool get hasUnboundedHorizHazard => _Sizing._hasUnboundedHorizHazard(tree);
}
