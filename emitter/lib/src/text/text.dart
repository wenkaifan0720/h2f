part of '../emitter.dart';

/// Text: a run as a Text with its TextStyle, the LineBox that holds its
/// lines as Blink does, and white space (css-text-3).
extension _Text on Emitter {
  /// The text [kids] of [n], turned with its lines where they run down the
  /// page: a `RotatedBox` lays a line out along its room's height, so its box
  /// is as wide as the lines are high (css-writing-modes-4 5.1, 7.3).
  X _text(Node n, List<Kid> kids) {
    final turns = _textTurns(n, kids);
    var paragraph = _textAcross(n, kids);
    if (turns == null) return paragraph;
    if (_writingMode(n) == 'vertical-lr' && _mayTakeLines(n, kids)) paragraph = _linesReversed(n, paragraph);
    return Call('RotatedBox', named: {'quarterTurns': Lit('$turns'), 'child': paragraph});
  }

  /// The `writing-mode` the text of [n] is set in.
  String _writingMode(Node n) => n['writing-mode'] ?? n.text?['writing-mode'] ?? n.writingMode;

  /// The quarter turns clockwise that set [kids], text of [n], along vertical
  /// lines: `sideways-lr` reads up the page, the other modes down it
  /// (css-writing-modes-4 3.2, 5.1). Null where lines run across, and where a
  /// turn is not what the mode does: glyphs that stand upright on the line
  /// (`text-orientation: upright`, or a script that does under `mixed`), or
  /// a box among them, whose own edges stay where they are.
  int? _textTurns(Node n, [List<Kid>? kids]) {
    final mode = _writingMode(n);
    final sideways = mode == 'sideways-rl' || mode == 'sideways-lr';
    if (!sideways && mode != 'vertical-rl' && mode != 'vertical-lr') return null;
    final line = kids ?? _inFlow(n);
    if (!line.every((k) => k is Run || _isInlineTextWrapper(k as Node))) return null;
    if (!sideways) {
      String? orientation;
      for (Node? p = n; p != null && orientation == null; p = p.parent) {
        orientation = p['text-orientation'];
      }
      if (orientation == 'upright') return null;
      final text = line.map((k) => k is Run ? k.text : Emitter._textOf(k as Node)).join();
      if (orientation != 'sideways' && orientation != 'sideways-right' && !_turnsWithLine.hasMatch(text)) return null;
    }
    return mode == 'sideways-lr' ? 3 : 1;
  }

  /// Text whose glyphs lie on their side in a vertical line under
  /// `text-orientation: mixed` (UAX #50): Latin and its punctuation.
  static final _turnsWithLine = RegExp(r'^[\u0000-\u024f\u2000-\u206f]*$');

  /// The border-box width of [n] where it holds one vertical line of text: the
  /// line's height, whatever its words. Null for any other box.
  double? _verticalLineWidth(Node n) {
    if (!_isTextLeaf(n) || Emitter._textOf(n).trim().isEmpty || _textTurns(n) == null) return null;
    return _lineHeightPx(n.text!) * _zoom + (_padding(n) + _border(n)).h;
  }

  /// Whether the text [kids] of [n] may stand on more than one line.
  bool _mayTakeLines(Node n, List<Kid> kids) {
    final t = n.text ?? _inheritedText(n);
    final text = kids.map((k) => k is Run ? k.text : Emitter._textOf(k as Node)).join().trim();
    if (kids.any((k) => k is Node && (k.tag == 'br' || k.elementKids.any((c) => c.tag == 'br')))) return true;
    final ws = t['white-space'] ?? 'normal';
    if (ws.startsWith('pre') && text.contains('\n')) return true;
    return ws != 'nowrap' && ws != 'pre' && t['text-wrap-mode'] != 'nowrap' && text.contains(_breakOpportunity);
  }

  /// [paragraph] with its last line on top, which a turn clockwise sets
  /// leftmost: the lines of `vertical-lr` follow one another to the right.
  X _linesReversed(Node n, X paragraph) {
    if (paragraph is Call && paragraph.name == 'Transform.translate' && paragraph.named['child'] != null) {
      return paragraph.rebuild(named: {...paragraph.named, 'child': _linesReversed(n, paragraph.named['child']!)});
    }
    _usesCssBox = true;
    final base = paragraph is Call && paragraph.name == 'LineBox'
        ? paragraph
        : Call('LineBox', named: {'child': paragraph});
    return _cssBox(
      base.rebuild(
        named: {
          ...base.named,
          if (base.named['height'] == null) 'lineHeight': nx(_lineHeightPx(n.text ?? _inheritedText(n))),
          'reverseLines': const Lit('true'),
        },
      ),
      'vertical-writing',
    );
  }

  /// Wraps an inline interactive fragment [child] with its tap/owner handlers
  /// and applies CSS UI 4 §5.2 `pointer-events: none` gating when pointer
  /// targeting is disabled on [runNode] (defaulting to [owner]) without an
  /// already-ignoring ancestor [hostBox] covering it unconditionally.
  X _interactiveInline(Node owner, X child, {Node? runNode, Node? hostBox}) {
    final out = _ownerOf(owner, _tapOf(owner, child));
    if (options.referenceOnly) return out;
    final target = runNode ?? owner;
    final targetNone = _effectivePointerEvents(target) == 'none';
    final host = hostBox ?? _boxRound(owner);
    final hostCoversUnconditionally =
        host != null && _pointerEventsNoneSubtree(host) && !_subtreeChangesPointerEvents(host);
    if (targetNone && !hostCoversUnconditionally) {
      return Call('IgnorePointer', named: {'child': out});
    }
    if (!targetNone &&
        !hostCoversUnconditionally &&
        _subtreeChangesPointerEvents(target) &&
        _pointerEventsNoneInAnyState(target)) {
      return Call('IgnorePointer', named: {'ignoring': const Lit('false'), 'child': out});
    }
    return out;
  }

  /// The text [kids] of [n], its lines across the page.
  X _textAcross(Node n, List<Kid> kids) {
    stats.texts++;
    final t = n.text ?? _inheritedText(n);
    final ws = t['white-space'] ?? n['white-space'] ?? 'normal';
    final wraps = ws != 'nowrap' && ws != 'pre';
    if (!options.referenceOnly) {
      if (_solePhrasing(n, kids, t) case final wrapped?) return wrapped;
      if (_atomicLines(n, kids, t) case final lines?) return lines;
    }
    if (_inlineFlowReason(n, kids, t) case final reason?) {
      final paragraph = _inlineFlow(n, kids, t);
      if (paragraph is Call) _cssBox(paragraph, reason);
      // A direct text run is an anonymous flex item (css-flexbox-1 §§4, 9.4).
      // Its line box takes its fit-content width in a non-stretching column.
      if (kids.length == 1 &&
          kids.single is Run &&
          _isFlexBox(n) &&
          (n['flex-direction'] ?? 'row').startsWith('column') &&
          _Flex._align(n['align-items']) != 'CrossAxisAlignment.stretch') {
        return _shrinkWidth(paragraph);
      }
      return paragraph;
    }
    final collapse = ws == 'normal' || ws == 'nowrap' || ws == 'pre-line';
    return _buildPlainText(n, kids, t, ws: ws, wraps: wraps, collapse: collapse);
  }

  /// A block whose sole non-whitespace child is one inline phrasing element
  /// (e.g. `<li><a href="#">Privacy</a></li>` or `<h3><a class="stretched">Title</a></h3>`):
  /// lowers directly to native [Text]/[Text.rich] wrapped in [StateOwner]/[HtmlLink]
  /// so inline links stay clickable and hoverable without `InlineFlow`.
  /// Active `-webkit-line-clamp` count when CSS Overflow 4 / legacy box clamping
  /// actually applies (`display: -webkit-box` or `-webkit-inline-box`, and
  /// `-webkit-box-orient` not overriding to `horizontal`).
  int? _lineClamp(Node n) {
    final c = int.tryParse(n['-webkit-line-clamp'] ?? '');
    if (c == null || c <= 0) return null;
    final d = _display(n);
    if (d != '-webkit-box' && d != '-webkit-inline-box') return null;
    final orient = n['-webkit-box-orient'];
    if (orient != null && orient != 'vertical') return null;
    return c;
  }

  X? _solePhrasing(Node n, List<Kid> kids, Map<String, String> t) {
    if (_lineClamp(n) != null) return null;
    final significant = <Kid>[
      for (final k in kids)
        if (k is Run ? k.text.trim().isNotEmpty : (_display(k as Node) != 'none' && !_isAbs(k))) k,
    ];
    if (significant.length != 1 || significant.single is! Node) return null;
    final k = significant.single as Node;
    if (k.tag == 'br' || k.tag == 'wbr' || k.pseudo != null || !_phrasing.contains(k.tag) || (k['display'] ?? 'inline') != 'inline') {
      return null;
    }
    if (k.attrs['for'] != null || (k.attrs['id'] != null && _fragmentTargets.contains(k.attrs['id']))) return null;
    // Keep inline callback spans on a content-sized inline interaction path
    // (`WidgetSpan` / `InlineAtom`) even when they also carry `:hover` states,
    // so their hit region never stretches across the full containing block.
    if (k.callback != null && k.callback!.isNotEmpty) return null;
    // Only take this path when `_spanOnly` would reject `k` (i.e. `k` owns
    // states, has focus/hover states, or is a link); plain spans already go
    // directly through `_buildPlainText`.
    final isLink = k.tag == 'a' && k.attrs.containsKey('href');
    final isOwned = k.id != null && options.states && (_owned.containsKey(k.id) || (_toggles[k.id]?.isNotEmpty ?? false));
    final hasStates = k.states.isNotEmpty || k.ranges.any((b) => b.states.isNotEmpty);
    if (!isLink && !isOwned && !hasStates) return null;
    if (k.starting != null || k.frame != null) return null;
    if ((k['vertical-align'] ?? 'baseline') != 'baseline' || (k['position'] ?? 'static') != 'static') return null;
    for (final side in const ['top', 'right', 'bottom', 'left']) {
      if ((parseLen(k['padding-$side'])?.px ?? 0) != 0) return null;
      final m = parseLen(k['margin-$side'])?.px ?? 0;
      if (m != 0 && (side == 'top' || side == 'bottom' || m < 0)) return null;
      if ((parseLen(k['border-$side-width'])?.px ?? 0) > 0 && (k['border-$side-style'] ?? 'none') != 'none') {
        return null;
      }
    }
    if (_fills(k)) return null;
    // Check base-style outline/box-shadow on the origin node so `:focus` /
    // `:focus-visible` snapshots (already validated by `badStateMap`) stay on
    // the exact same native widget shape instead of cloning into `InlineFlow`.
    final orig = (k.id == null ? null : _origin[k.id]) ?? k;
    for (final (p, none) in const [
      ('background-image', 'none'),
      ('transform', 'none'),
      ('filter', 'none'),
      ('opacity', '1'),
      ('mix-blend-mode', 'normal'),
    ]) {
      if ((k[p] ?? none) != none) return null;
    }
    for (final (p, none) in const [('box-shadow', 'none'), ('outline-style', 'none')]) {
      if ((orig[p] ?? none) != none) return null;
    }
    final kt = k.text ?? t;
    if (k.kids.any(
      (c) => c is! Run && (c is! Node || (_display(c) != 'none' && !_isAbs(c) && !_spanOnly(c, kt))),
    )) {
      return null;
    }
    bool badStateMap(Map<String, StyleDiff> states) {
      for (final entry in states.entries) {
        if (entry.key == 'scheme:dark') continue;
        final isFocusOnly = entry.key.contains(':focus');
        final d = entry.value;
        for (final p in d.style.keys) {
          if (_spanStateStyleProps.contains(p)) continue;
          if (isFocusOnly && (p.startsWith('outline') || p == 'box-shadow')) continue;
          return true;
        }
        for (final p in d.text?.keys ?? const <String>[]) {
          if (!_spanStateStyleProps.contains(p)) return true;
        }
      }
      return false;
    }

    if (badStateMap(k.states) || k.ranges.any((b) => badStateMap(b.states))) return null;
    if (_effectivePointerEvents(k) == 'none' && !_pointerEventsNoneSubtree(k)) return null;
    final ws = t['white-space'] ?? n['white-space'] ?? 'normal';
    final wraps = ws != 'nowrap' && ws != 'pre';
    final collapse = ws == 'normal' || ws == 'nowrap' || ws == 'pre-line';
    final out = _buildPlainText(n, [k], t, ws: ws, wraps: wraps, collapse: collapse, skipChipNode: k);
    return _interactiveInline(k, out, hostBox: n);
  }

  /// Whether the inline-level box [k], alone on a line of text in [t], covers
  /// the line's strut above and below its baseline (CSS 2.1 §10.8.1), so that
  /// the line is as deep as [k] is.
  bool _coversStrut(Node k, Map<String, String> t) {
    final parentFs = px(t['font-size']) ?? 16;
    final plh = _lineHeightPx(t);
    if (parentFs <= 0.5 || plh <= 0.5) return true;
    final (pa, pd, _, _) = _fontBox(t);
    final halfLead = (plh - pa - pd) / 2;
    final strutAbove = pa + halfLead;
    final strutBelow = pd + halfLead;
    final pad = _padding(k), bor = _border(k), mar = _marginEdges(k);
    Map<String, String>? firstTextOf(Node node) {
      if (node.text != null) return node.text;
      for (final c in _inFlow(node)) {
        if (c is Node) {
          final found = firstTextOf(c);
          if (found != null) return found;
        }
      }
      return null;
    }
    final kt = firstTextOf(k) ?? t;
    final (ka, kd, _, _) = _fontBox(kt);
    final klh = _lineHeightPx(kt);
    final khl = (klh - ka - kd) / 2;
    final atomAbove = mar.t + pad.t + bor.t + ka + khl;
    // CSS Flexbox §9.9: a horizontal `inline-flex` without
    // `align-items: baseline` whose first flex item is a replaced element
    // (`<svg>`/`<img>`) synthesizes its baseline from that first item's
    // bottom edge, leaving only the space below that item inside `k`.
    double? flexReplacedBelow;
    if (_display(k) == 'inline-flex' &&
        !(k['flex-direction'] ?? 'row').startsWith('column') &&
        k['align-items'] != 'baseline') {
      final first = _inFlow(k).whereType<Node>().firstOrNull;
      if (first != null && (first.tag == 'svg' || first.tag == 'img')) {
        final fh = _bb(first, 'height', horizontal: false);
        final firstH = (fh != null && fh.isPx)
            ? fh.px
            : (first.tag == 'svg' ? _svgAttrSize(first, attrsOnly: true).$2 : _natural[first]?.$2);
        final kh = _bb(k, 'height', horizontal: false);
        final innerBoxH = (kh != null && kh.isPx) ? math.max(0.0, kh.px - pad.v - bor.v) : klh;
        if (firstH != null) {
          final ai = k['align-items'] ?? 'stretch';
          final belowFirst = ai == 'center'
              ? math.max(0.0, (innerBoxH - firstH) / 2)
              : (ai == 'flex-start' || ai == 'start' ? math.max(0.0, innerBoxH - firstH) : 0.0);
          flexReplacedBelow = mar.b + pad.b + bor.b + belowFirst;
        }
      }
    }
    final isCheckboxOrRadio =
        k.tag == 'input' && const {'checkbox', 'radio'}.contains(_controlKind(k));
    final atomBelow = _baselineAtBottom(k)
        ? mar.b
        : (flexReplacedBelow ?? (mar.b + pad.b + bor.b + kd + khl));
    if (isCheckboxOrRadio) {
      final kh = _bb(k, 'height', horizontal: false);
      final cbH = kh != null && kh.isPx ? kh.px : 13.0;
      return mar.t + cbH >= strutAbove - 0.5;
    }
    return atomAbove >= strutAbove - 0.25 && atomBelow >= strutBelow - 0.25;
  }

  /// A block whose inline children are purely atomic inline boxes (at most one
  /// per `<br>`-separated line, e.g. stacked `inline-flex` links or a single
  /// `inline-block` icon/badge), lowered to native `Align`/`Column`.
  X? _atomicLines(Node n, List<Kid> kids, Map<String, String> t) {
    final significant = <Kid>[
      for (final k in kids)
        if (k is Run ? k.text.trim().isNotEmpty : (_display(k as Node) != 'none' && !_isAbs(k))) k,
    ];
    if (significant.isEmpty) return null;
    bool isFullWidthAtom(Node k) {
      if (options.referenceOnly) return false;
      final iw = _bb(k, 'width', horizontal: true);
      final maxW = parseLen(k['max-width']);
      final noCapW =
          maxW == null || maxW.keyword == 'none' || (maxW.share == 1 && maxW.px == 0 && !maxW.viewport);
      return _isFullWidthShare(k) &&
          (iw?.px ?? 0) == 0 &&
          noCapW &&
          _marginEdges(k).h == 0 &&
          _widthFromAbove(n, forLayout: true);
    }

    final atoms = <Node>[];
    var expectAtom = true;
    var hadConsecutive = false;
    var allFullWidth = true;
    for (final k in significant) {
      if (k is! Node) return null;
      if (k.tag == 'br') {
        if (expectAtom) return null; // empty blank line
        expectAtom = true;
        continue;
      }
      if (!_atomic(k)) return null;
      // A `Padding` takes no room back, as a margin below 0 does.
      final mar = _marginEdges(k);
      if ([mar.l, mar.t, mar.r, mar.b].any((m) => m < 0)) return null;
      final va = k['vertical-align'] ?? 'baseline';
      if (!const {'baseline', 'top', 'middle', 'bottom', 'text-top', 'text-bottom'}.contains(va)) return null;
      final iw = _bb(k, 'width', horizontal: true);
      final fullWidthImg = !options.referenceOnly && k.tag == 'img' && _display(k) == 'inline' && _isFullWidthShare(k);
      final fullWidthAtom = isFullWidthAtom(k) || fullWidthImg;
      if (!expectAtom) {
        if (!fullWidthAtom || !allFullWidth) return null;
        hadConsecutive = true;
      }
      if (!fullWidthAtom) allFullWidth = false;
      if (iw != null && iw.keyword == null && iw.share != null && !fullWidthAtom) return null;
      // An auto-width `inline-block` with wrappable text needs CSS shrink-to-fit
      // (wrapping at available width); Flutter's IntrinsicWidth would lock its
      // minIntrinsicWidth to the unwrapped single-line width. Text that fits
      // on one line wherever the box is sized without it has nothing to wrap.
      if (!fullWidthAtom &&
          !(iw?.isPx ?? false) &&
          k.tag != 'svg' &&
          k.tag != 'img' &&
          _display(k) != 'inline-flex' &&
          !_unbreakable(k) &&
          !_fitsOneLine(k, n)) {
        return null;
      }
      // CSS 2.1 §10.8.1: a baseline-aligned atomic inline box on its own line
      // still shares the line box with the parent block's strut. Lowering to a
      // bare Align/Column drops that strut (losing 3-6px when a smaller
      // inline-flex/inline-block sits inside a larger parent font-size). Only
      // take the bare shortcut when the parent strut is zero or the atom's own
      // vertical box comfortably absorbs both strut ascent and descent.
      final isCheckboxOrRadio = k.tag == 'input' && const {'checkbox', 'radio'}.contains(_controlKind(k));
      final isInlineImg = k.tag == 'img' && _display(k) == 'inline';
      final isInlineSvg = k.tag == 'svg' && _display(k) == 'inline';
      final isBottomBase =
          !isCheckboxOrRadio && (isInlineImg || isInlineSvg || (!options.referenceOnly && _baselineAtBottom(k)));
      if (va == 'baseline' && isBottomBase) {
        final nh = _bb(n, 'height', horizontal: false);
        final nMaxH = parseLen(n['max-height']);
        final clippedFullImg = !options.referenceOnly &&
            fullWidthImg &&
            _isFullHeightShare(k) &&
            nh != null &&
            nh.isPx &&
            _clips(n);
        if (!clippedFullImg) {
          // When the containing block fixes a definite height or max-height,
          // lowering a standalone bottom-baseline atom via `Padding(bottom: desc)`
          // would shrink/clamp the atom inside that tight box instead of letting
          // CSS inline layout overflow past the box edge. Leave it to InlineFlow.
          if ((nh != null && !nh.isAuto) ||
              (nMaxH != null && !nMaxH.isAuto && nMaxH.keyword != 'none')) {
            return null;
          }
          final parentFs = px(t['font-size']) ?? 16;
          final plh = _lineHeightPx(t);
          if (parentFs > 0.5 && plh > 0.5) {
            final (pa, pd, _, _) = _fontBox(t);
            final halfLead = (plh - pa - pd) / 2;
            final strutAbove = pa + halfLead;
            final ih = _bb(k, 'height', horizontal: false);
            double? atomH;
            if (ih != null && ih.isPx) {
              atomH = ih.px;
            } else if (isInlineSvg) {
              final attrH = _svgAttrSize(k, attrsOnly: true).$2;
              if (attrH != null) {
                atomH = attrH + (_padding(k) + _border(k)).v;
              } else {
                final svgW = _bb(k, 'width', horizontal: true);
                final ratio = _svgDims(k.svg ?? '').$3;
                if (svgW != null && svgW.isPx && ratio != null && ratio > 0) {
                  atomH = (svgW.px - (_padding(k) + _border(k)).h) / ratio + (_padding(k) + _border(k)).v;
                }
              }
            } else if (!isInlineImg) {
              final minH = _bb(k, 'min-height', horizontal: false);
              final pad = _padding(k), bor = _border(k);
              final klh = _lineHeightPx(k.text ?? t);
              if (k.tag == 'textarea') {
                final rows = math.max(1, int.tryParse(k.attrs['rows'] ?? '') ?? 2);
                atomH = pad.v + bor.v + rows * klh;
              } else if (_hasControlLine(k) || Emitter._textOf(k).trim().isNotEmpty) {
                atomH = pad.v + bor.v + klh;
              } else {
                atomH = pad.v + bor.v;
              }
              if (minH != null && minH.isPx) atomH = math.max(atomH, minH.px);
            }
            if (atomH == null || (!isInlineSvg && atomH + _marginEdges(k).t < strutAbove - 0.5)) {
              return null;
            }
          }
        }
      } else if (va == 'baseline' && const {'inline-flex', 'inline-block', 'inline-grid'}.contains(_display(k))) {
        if (!_coversStrut(k, t)) return null;
      }
      atoms.add(k);
      expectAtom = false;
    }
    if (atoms.isEmpty) return null;
    if (hadConsecutive && !allFullWidth) return null;
    final ta = t['text-align'] ?? n['text-align'];
    final align = switch (ta) {
      'center' || '-webkit-center' => ('Alignment.topCenter', 'CrossAxisAlignment.center'),
      'right' || 'end' || '-webkit-right' => ('Alignment.topRight', 'CrossAxisAlignment.end'),
      _ => ('Alignment.topLeft', 'CrossAxisAlignment.start'),
    };
    if (atoms.length > 1 && !allFullWidth && align.$2 != 'CrossAxisAlignment.start') return null;

    X buildAtom(Node k) {
      final fullWidthImg = !options.referenceOnly && k.tag == 'img' && _display(k) == 'inline' && _isFullWidthShare(k);
      final fullWidthAtom = isFullWidthAtom(k) || fullWidthImg;
      final nh = _bb(n, 'height', horizontal: false);
      final clippedFullImg = fullWidthImg && _isFullHeightShare(k) && nh != null && nh.isPx && _clips(n);
      var child = _box(
        k,
        clippedFullImg
            ? const Ctx(Parent.column, tightW: true, tightH: true, fillW: true)
            : (fullWidthAtom ? const Ctx(Parent.column, tightW: true, fillW: true) : const Ctx(Parent.column)),
      );
      final iw = _bb(k, 'width', horizontal: true);
      if (!fullWidthAtom && !(iw?.isPx ?? false) && k.tag != 'svg' && k.tag != 'img' && !_contentWide(child)) {
        child = Call('IntrinsicWidth', named: {'child': child});
      }
      var m = _marginEdges(k);
      // CSS 2.1 §10.8.1: a baseline-aligned `display: inline` `<img>` or
      // bottom-baseline atomic inline (`<textarea>`, `overflow: hidden`
      // `inline-block`, `<input type="checkbox|radio|range|color">`, etc.)
      // rests its bottom margin edge on the parent line box's alphabetic
      // baseline, leaving the parent strut's descender below it. Preserve that
      // descender gap in pure Flutter Padding without dropping back to InlineFlow.
      final isInlineSvg = k.tag == 'svg' && _display(k) == 'inline';
      final isBorderBottomInput =
          k.tag == 'input' && const {'checkbox', 'radio', 'range'}.contains(_controlKind(k));
      final needsBottomStrutGap =
          (!clippedFullImg && k.tag == 'img' && _display(k) == 'inline') ||
          isInlineSvg ||
          isBorderBottomInput ||
          (!options.referenceOnly && _baselineAtBottom(k));
      if (needsBottomStrutGap && (k['vertical-align'] ?? 'baseline') == 'baseline') {
        final parentFs = px(t['font-size']) ?? 16;
        final plh = _lineHeightPx(t);
        if (parentFs > 0.5 && plh > 0.5) {
          final (pa, pd, _, _) = _fontBox(t);
          final halfLead = (plh - pa - pd) / 2;
          final strutAbove = pa + halfLead;
          final strutBelow = pd + halfLead;
          var topAdd = 0.0;
          if (isInlineSvg) {
            final ih = _bb(k, 'height', horizontal: false);
            double? atomH;
            if (ih != null && ih.isPx) {
              atomH = ih.px;
            } else if (_svgAttrSize(k, attrsOnly: true).$2 case final attrH?) {
              atomH = attrH + (_padding(k) + _border(k)).v;
            } else {
              final svgW = _bb(k, 'width', horizontal: true);
              final ratio = _svgDims(k.svg ?? '').$3;
              if (svgW != null && svgW.isPx && ratio != null && ratio > 0) {
                atomH = (svgW.px - (_padding(k) + _border(k)).h) / ratio + (_padding(k) + _border(k)).v;
              }
            }
            if (atomH != null) {
              final aboveExtra = strutAbove - (atomH + m.t + m.b);
              if (aboveExtra > 0.05) topAdd = double.parse(aboveExtra.toStringAsFixed(2));
            }
          }
          final roundedBelow = strutBelow > 0.5 ? double.parse(strutBelow.toStringAsFixed(2)) : 0.0;
          // In Blink, `input[type=range|checkbox|radio]` aligns its border-box
          // bottom (not margin-box bottom) on the baseline, so `margin-bottom`
          // overlaps the parent strut descender (`max(m.b, strutBelow)`).
          final nextBottom = isBorderBottomInput ? math.max(m.b, roundedBelow) : m.b + roundedBelow;
          if (topAdd > 0 || (nextBottom - m.b).abs() > 1e-4) {
            m = Edges(m.l, m.t + topAdd, m.r, nextBottom, x: m.x);
          }
        }
      }
      if (!m.isZero) {
        child = Call('Padding', named: {'padding': _insets(m, prop: 'margin', of: k), 'child': child});
      }
      // CSS 2.1 §10.3.7: all-auto `position: absolute` siblings (e.g.
      // `<label class="sr-only">` right before `<input type="checkbox">` inside
      // a `<td>`) sit at their static position at the atom's start corner.
      if (atoms.length == 1) {
        final inlineStatics = <Node>[
          for (final sib in n.kids)
            if (sib is Node && _isAutoStaticAbs(sib) && !_placedByParent(sib)) sib,
        ];
        if (inlineStatics.isNotEmpty) {
          child = Call(
            'Stack',
            named: {
              'clipBehavior': const Lit('Clip.none'),
              'children': ListX([
                child,
                for (final a in inlineStatics)
                  Call('Positioned', named: {'left': const Lit('0'), 'top': const Lit('0'), 'child': _staticBox(a, zeroWidth: true)}),
              ]),
            },
          );
        }
      }
      return child;
    }

    if (atoms.length == 1) {
      final single = atoms.single;
      if (isFullWidthAtom(single) ||
          (!options.referenceOnly && single.tag == 'img' && _display(single) == 'inline' && _isFullWidthShare(single))) {
        return buildAtom(single);
      }
      return Call(
        'Align',
        named: {
          'alignment': Lit(align.$1),
          'widthFactor': const Lit('1'),
          'heightFactor': const Lit('1'),
          'child': buildAtom(single),
        },
      );
    }
    return Call(
      'Column',
      named: {
        'mainAxisSize': const Lit('MainAxisSize.min'),
        'crossAxisAlignment': Lit(allFullWidth ? 'CrossAxisAlignment.stretch' : align.$2),
        'children': ListX([for (final a in atoms) buildAtom(a)]),
      },
    );
  }

  X _buildPlainText(
    Node n,
    List<Kid> kids,
    Map<String, String> t, {
    required String ws,
    required bool wraps,
    required bool collapse,
    Node? skipChipNode,
  }) {
    final keepBreaks = ws.startsWith('pre') || ws == 'break-spaces';
    // A `br` is a forced break (third field), which white space does not
    // collapse. A positive fourth field is an inline horizontal gap
    // (from an inline span's left/right margin), emitted as a `WidgetSpan`.
    final pieces = <(String, Map<String, String>, bool, double?, X?)>[];
    final styleNodes = Map<Map<String, String>, Node>.identity();
    var tallInlineChip = false;
    final parentLhPx = _lineHeightPx(t);
    void collect(List<Kid> list, Map<String, String> parentStyle) {
      for (final k in list) {
        if (k is Run) {
          pieces.add((k.text, parentStyle, false, null, null));
        } else if (k is Node) {
          if (_display(k) == 'none' || _isAbs(k)) continue;
          if (k.tag == 'br') {
            pieces.add(('\n', parentStyle, true, null, null));
            continue;
          }
          if (k.tag == 'wbr') {
            pieces.add((_zwsp, parentStyle, false, null, null));
            continue;
          }
          if (!options.referenceOnly && !identical(k, skipChipNode) && _isInlineChip(k, parentStyle)) {
            final chipH = _lineHeightPx(k.text ?? parentStyle) + (_padding(k) + _border(k)).v;
            if (chipH > parentLhPx + 0.01) tallInlineChip = true;
            pieces.add(('', parentStyle, false, null, _buildInlineChip(k, parentStyle, hostBox: n)));
            continue;
          }
          if (!options.referenceOnly && !identical(k, skipChipNode) && _isInlineAtomSpan(k, parentStyle)) {
            final atomH = k.tag == 'svg'
                ? _svgSize(k).$2 + (_padding(k) + _border(k)).v + _marginEdges(k).v
                : ((_bb(k, 'height', horizontal: false)?.px ?? 0) + _marginEdges(k).v);
            if (atomH > _lineHeightPx(parentStyle) + 0.5) tallInlineChip = true;
            pieces.add(('', parentStyle, false, null, _buildInlineAtomSpan(k)));
            continue;
          }
          final ml = parseLen(k['margin-left'])?.px ?? 0;
          final mr = parseLen(k['margin-right'])?.px ?? 0;
          if (ml > 0) pieces.add(('', parentStyle, false, ml, null));
          final rawKt = k.text ?? parentStyle;
          final hasOwnDec = k['text-decoration-line'] != null && k['text-decoration-line'] != 'none';
          final hasState = k.states.isNotEmpty || k.ranges.any((b) => b.states.isNotEmpty);
          final kt = (identical(rawKt, parentStyle) && (hasOwnDec || hasState))
              ? Map<String, String>.of(parentStyle)
              : rawKt;
          if (!identical(kt, parentStyle) || hasOwnDec || hasState) styleNodes[kt] = k;
          collect(k.kids, kt);
          if (mr > 0) pieces.add(('', parentStyle, false, mr, null));
        }
      }
    }

    collect(kids, t);
    // White space (css-text-3 4.1): collapse runs of spaces, drop the ones at
    // the start and the end of the block.
    final out = <(String, Map<String, String>, double?, X?)>[];
    var lastSpace = true;
    for (final (s0, style, br, gap, widget) in pieces) {
      if (widget != null) {
        out.add(('', style, null, widget));
        lastSpace = false;
        continue;
      }
      if (gap != null) {
        out.add(('', style, gap, null));
        continue;
      }
      if (br) {
        // The spaces before it hang at the line's end, and the ones after it
        // start the next line: both go.
        if (collapse && out.isNotEmpty && out.last.$3 == null && out.last.$4 == null && out.last.$1.endsWith(' ')) {
          final last = out.removeLast();
          if (last.$1.length > 1) out.add((last.$1.substring(0, last.$1.length - 1), last.$2, null, null));
        }
        out.add((s0, style, null, null));
        lastSpace = true;
        continue;
      }
      if (s0 == _zwsp) {
        out.add((_zwsp, style, null, null));
        continue;
      }
      var s = s0;
      if (collapse) {
        s = keepBreaks
            ? s.replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(RegExp(r' ?\n ?'), '\n')
            : s.replaceAll(RegExp(r'[ \t\n\r\f]+'), ' ');
        if (lastSpace && s.startsWith(' ')) s = s.substring(1);
        if (s.isEmpty) continue;
        lastSpace = s.endsWith(' ') || s.endsWith('\n');
      }
      final tt = style['text-transform'] ?? n['text-transform'];
      if (tt == 'uppercase') s = s.toUpperCase();
      if (tt == 'lowercase') s = s.toLowerCase();
      if (tt == 'capitalize') s = s.replaceAllMapped(RegExp(r'(^|\s)(\S)'), (m) => '${m[1]}${m[2]!.toUpperCase()}');
      // Blink breaks a line after any space, where UAX #14 keeps a space
      // with a `/` after it (LB13: `142 / 200` is `142 /` and `200` to
      // Skia, three lines to Chrome): a zero width space after it is the
      // break, and the line box measures the least width there.
      if (wraps) s = s.replaceAll(' /', ' $_zwsp/');
      // Blink keeps a slash with the following ASCII letter (and/or).
      // Keep that boundary in Skia even when a span ends at the slash.
      if (wraps && t['text-wrap-mode'] != 'nowrap') {
        s = s.replaceAll(_slashBeforeLetter, '/$_wordJoiner');
        if (out.isNotEmpty && out.last.$3 == null && out.last.$4 == null && out.last.$1.endsWith('/') && _startsWithLetter.hasMatch(s)) {
          final (before, beforeStyle, _, _) = out.removeLast();
          out.add(('$before$_wordJoiner', beforeStyle, null, null));
        }
      }
      out.add((s, style, null, null));
    }
    if (collapse && out.isNotEmpty && out.last.$3 == null && out.last.$4 == null && out.last.$1.endsWith(' ')) {
      final last = out.removeLast();
      if (last.$1.length > 1) out.add((last.$1.substring(0, last.$1.length - 1), last.$2, null, null));
    }
    final hasGapSpan = out.any((p) => p.$3 != null || p.$4 != null);
    final ow = t['overflow-wrap'] ?? t['word-wrap'] ?? n['overflow-wrap'] ?? n['word-wrap'];
    final wb = t['word-break'] ?? n['word-break'];
    final anywhere = ow == 'anywhere' || wb == 'break-word';
    final breaks = anywhere || ow == 'break-word' || wb == 'break-all';
    final breaksMin = anywhere || wb == 'break-all';
    // Fallback for `-webkit-line-clamp` + `word-break: break-all` (where
    // `InlineFlow` is bypassed for line-clamp ellipsis): insert U+200B between
    // breakable non-combining character pairs per CSS Text 3 §5.2.
    if (wraps && wb == 'break-all' && !hasGapSpan && t['text-wrap-mode'] != 'nowrap') {
      const noAfter = {'(', '[', '{', '«', '“', '‘'};
      const noBefore = {'.', ',', ';', ':', '!', '?', ')', ']', '}', '»', '”', '’', '%'};
      bool isCombiningOrJoiner(int cp) =>
          (cp >= 0x0300 && cp <= 0x036F) ||
          (cp >= 0x1AB0 && cp <= 0x1AFF) ||
          (cp >= 0x1DC0 && cp <= 0x1DFF) ||
          (cp >= 0x20D0 && cp <= 0x20FF) ||
          (cp >= 0xFE00 && cp <= 0xFE0F) ||
          cp == 0x200D ||
          cp == 0x200B ||
          cp == 0x2060;
      for (var i = 0; i < out.length; i++) {
        final (s, style, gap, widget) = out[i];
        if (gap != null || widget != null || s.length < 2) continue;
        final runes = s.runes.toList();
        final buf = StringBuffer();
        for (var j = 0; j < runes.length; j++) {
          final cp = runes[j];
          buf.writeCharCode(cp);
          if (j + 1 >= runes.length) continue;
          final next = runes[j + 1];
          if (cp <= 0x20 || next <= 0x20 || isCombiningOrJoiner(cp) || isCombiningOrJoiner(next)) continue;
          if (noAfter.contains(String.fromCharCode(cp)) || noBefore.contains(String.fromCharCode(next))) continue;
          buf.write(_zwsp);
        }
        final nextS = buf.toString();
        if (nextS != s) out[i] = (nextS, style, gap, widget);
      }
    }
    final hasRangeW = n.ranges.any((b) => b.style.containsKey('width'));
    final fixedBoxW = !options.referenceOnly && !hasRangeW && (_bb(n, 'width', horizontal: true)?.isPx ?? false);
    final needsMinW = options.referenceOnly || (!fixedBoxW && _needsTrueMinIntrinsicWidth(n));
    final needsHyphenMinW = options.referenceOnly || (!fixedBoxW && _hasIntrinsicWidthAncestor(n));
    // Skia's `minIntrinsicWidth` ignores ASCII hyphen break opportunities
    // (e.g. `FRM-142`, `ap-northeast-1`, `eu-central`), inflating auto-min
    // grid tracks, tables, and shrink-to-fit boxes. Only when an intrinsic-width
    // ancestor queries minIntrinsicWidth AND a hyphenated token can widen the
    // paragraph's min-content floor, insert U+200B after breakable hyphens so
    // `LineBox` reports Blink's true min-content width.
    if (wraps && !breaksMin && !hasGapSpan && t['text-wrap-mode'] != 'nowrap' && needsHyphenMinW) {
      var maxHyphenW = 0.0;
      var maxPlainW = 0.0;
      for (final (s, style, _, _) in out) {
        if (s.isEmpty) continue;
        for (final tok in s.split(RegExp(r'[\s\u200B]+'))) {
          if (tok.isEmpty) continue;
          final w = _longestWord(tok, style, ignoreBreakAnywhere: true, node: styleNodes[style] ?? n);
          if (_breakableHyphen.hasMatch(tok)) {
            if (w > maxHyphenW) maxHyphenW = w;
          } else {
            if (w > maxPlainW) maxPlainW = w;
          }
        }
      }
      if (maxHyphenW > 0 &&
          maxHyphenW >= maxPlainW * 0.85 &&
          !_wordFitsEveryBand(
            n,
            _widestToken([for (final p in out) if (p.$4 == null) (p.$1, p.$2)], styleNodes, n),
          )) {
        for (var i = 0; i < out.length; i++) {
          final (s, style, gap, widget) = out[i];
          if (s.contains('-')) {
            final next = s.replaceAllMapped(_breakableHyphen, (_) => '-$_zwsp');
            if (next != s) out[i] = (next, style, gap, widget);
          }
        }
      }
    }
    // Skia's SkParagraph applies non-zero letterSpacing to injected zero-width
    // break-control characters (U+200B, U+2060), distorting line widths by
    // `letterSpacing` per control char (e.g. negative tracking preventing exact
    // wraps). Isolate those control chars into letterSpacing: 0 spans.
    bool hasEffectiveTracking(Map<String, String> style) {
      final tc = _trackingComponents(style, node: styleNodes[style] ?? n);
      return tc.baseLs.abs() >= 1e-4 || (tc.baseLs + tc.trak).abs() >= 1e-4;
    }
    if (out.any(
      (p) =>
          p.$3 == null &&
          p.$4 == null &&
          hasEffectiveTracking(p.$2) &&
          (p.$1.contains(_zwsp) || p.$1.contains(_wordJoiner)),
    )) {
      final splitOut = <(String, Map<String, String>, double?, X?)>[];
      for (final p in out) {
        final (s, style, gap, widget) = p;
        if (gap != null ||
            widget != null ||
            !hasEffectiveTracking(style) ||
            (!s.contains(_zwsp) && !s.contains(_wordJoiner))) {
          splitOut.add(p);
          continue;
        }
        final zeroTrackStyle = Map<String, String>.of(style)
          ..['letter-spacing'] = '0px'
          ..['_no-trak'] = '1';
        if (styleNodes[style] case final sn?) styleNodes[zeroTrackStyle] = sn;
        var last = 0;
        for (final m in _breakControlChars.allMatches(s)) {
          if (m.start > last) splitOut.add((s.substring(last, m.start), style, null, null));
          splitOut.add((m[0]!, zeroTrackStyle, null, null));
          last = m.end;
        }
        if (last < s.length) splitOut.add((s.substring(last), style, null, null));
      }
      out
        ..clear()
        ..addAll(splitOut);
    }
    final plainOut = [for (final p in out) if (p.$3 == null && p.$4 == null) (p.$1, p.$2)];
    // A glyph the face has none of is drawn by the system's face for it;
    // Chrome falls back to Apple Color Emoji for emoji, and Flutter has to
    // be told (it falls back to no loaded face on its own).
    final emoji = plainOut.any((p) => _emoji.hasMatch(p.$1));
    final base = _textStyle(t, emoji: emoji, node: n);
    final clamp = _lineClamp(n);
    final ellipsis = n['text-overflow'] == 'ellipsis' && _clips(n) && (!wraps || clamp != null);
    final ta = (t['text-align'] ?? n['text-align'] ?? 'start').trim().toLowerCase();
    final rtl = _rtl(n);
    final (String? align, double alignSign) = switch (ta) {
      'center' || '-webkit-center' => ('TextAlign.center', 0.0),
      'left' || '-webkit-left' => (rtl ? 'TextAlign.left' : null, -1.0),
      'right' || '-webkit-right' => ('TextAlign.right', 1.0),
      'end' => rtl ? ('TextAlign.left', -1.0) : ('TextAlign.right', 1.0),
      'justify' => ('TextAlign.justify', rtl ? 1.0 : -1.0),
      _ => rtl ? ('TextAlign.right', 1.0) : (null, -1.0),
    };
    // Without its face a word's width is a guess, mostly too wide.
    late final squeezedRoom = plainOut.every((p) => _face(p.$2) != null) ? _squeezedRoom(n) : null;
    final singleWideWord = !options.referenceOnly &&
        wraps &&
        !breaks &&
        !hasGapSpan &&
        clamp == null &&
        !ellipsis &&
        plainOut.isNotEmpty &&
        () {
          final allText = plainOut.map((p) => p.$1).join();
          if (_breakOpportunity.hasMatch(allText) || (wb != 'keep-all' && _cjkBreakable.hasMatch(allText))) return false;
          final word = plainOut.fold<double>(
            0,
            (m, p) => math.max(m, _longestWord(p.$1, p.$2, node: styleNodes[p.$2] ?? n)),
          );
          return word > math.min(100, (_statedColumnRoom(n) ?? squeezedRoom ?? double.infinity) - 2);
        }();
    final named = <String, X?>{
      'style': base,
      'textAlign': align == null ? null : Lit(align),
      'textDirection': rtl ? const Lit('TextDirection.rtl') : null,
      'softWrap': (wraps && !singleWideWord) ? null : const Lit('false'),
      'maxLines': clamp != null ? Lit('$clamp') : null,
      'overflow': clamp != null || ellipsis
          ? const Lit('TextOverflow.ellipsis')
          : ((wraps && !singleWideWord) ? null : const Lit('TextOverflow.visible')),
    };
    final firstStyle = plainOut.isEmpty || (identical(plainOut.first.$2, t) && styleNodes[plainOut.first.$2] == null)
        ? base
        : _textStyle(plainOut.first.$2, emoji: emoji, node: styleNodes[plainOut.first.$2] ?? n);
    final sameStyle = !hasGapSpan &&
        plainOut.skip(1).every(
          (p) =>
              (identical(p.$2, plainOut.first.$2) && styleNodes[p.$2] == styleNodes[plainOut.first.$2]) ||
              _textStyle(p.$2, emoji: emoji, node: styleNodes[p.$2] ?? n).key == firstStyle.key,
        );
    X text;
    var fallbackStrut = false, forcedStrut = false;
    final pictured = hasGapSpan ? null : _pictured(plainOut, styleNodes);
    if (pictured != null && _sameStrut(plainOut, t)) {
      // A face fallen back to is no box of its own: with a stated line
      // height, the line is the strut's, whatever the emoji face's ascent
      // and descent (Blink counts the faces a text uses only for
      // `line-height: normal`, InlineBoxState::ComputeTextMetrics).
      final s = _styleCall(t, emoji).named;
      named['strutStyle'] = Call(
        'StrutStyle',
        named: {
          ..._strutFont(s),
          for (final k in const ['height', 'leadingDistribution']) k: s[k],
          'forceStrutHeight': const Lit('true'),
        },
      );
    } else if (!options.referenceOnly && pictured == null && _hasMissingFallbackSymbol(plainOut, t)) {
      // Lock the line box to the true CSS line-height (including taller resolved
      // fallback faces when `line-height: normal`, e.g. Hiragino Sans for ☀/♥)
      // so CanvasKit's tall Noto Sans Symbols doesn't inflate boxes while real
      // fallback metrics aren't crushed either.
      named['strutStyle'] = _missingFallbackStrut(plainOut, t, emoji: emoji);
      fallbackStrut = true;
    } else if (!options.referenceOnly) {
      // CSS 2.1 §10.8.1: every line box starts with the block's strut as its
      // minimum line height, even when a child span (or sole span) sets a
      // smaller line-height. Skip when a single-line block already contains a
      // full-height run (e.g. `52 bpm`, `9 days`, `04:18.6`): Flutter's
      // StrutStyle without forceStrutHeight inflates tight line-heights
      // (`height < natural`) and `height: null` on fonts whose OS/2 win > hhea.
      final blockLh = _lineHeightPx(t);
      final hasShorterSpan = plainOut.any((p) => !identical(p.$2, t) && _lineHeightPx(p.$2) < blockLh - 0.01);
      // Also emit a non-forced CSS 2.1 §10.8.1 strut when a child inline span
      // differs in font-size or font-family so its ascent/descent split shifts
      // relative to the block strut (either sign: `max(bTop1, bTop2) +
      // max(bBot1, bBot2) > max(blockLh, lh2) + 0.5`).
      bool spanNeedsStrutAscent(Map<String, String> kt) {
        if (identical(kt, t)) return false;
        if (kt['font-size'] == t['font-size'] &&
            kt['font-family'] == t['font-family'] &&
            kt['line-height'] == t['line-height']) {
          return false;
        }
        final (a1, d1, _, _) = _fontBox(t);
        final (a2, d2, _, _) = _fontBox(kt);
        final lh2 = _lineHeightPx(kt);
        final bTop1 = a1 + ((blockLh - a1 - d1) / 2).floorToDouble();
        final bBot1 = blockLh - bTop1;
        final bTop2 = a2 + ((lh2 - a2 - d2) / 2).floorToDouble();
        final bBot2 = lh2 - bTop2;
        return math.max(bTop1, bTop2) + math.max(bBot1, bBot2) > math.max(blockLh, lh2) + 0.5;
      }

      final hasDeeperSpan = plainOut.any((p) => spanNeedsStrutAscent(p.$2));
      if (hasShorterSpan || hasDeeperSpan) {
        final hasOwnFontFullRun = plainOut.any(
          (p) =>
              p.$1.trim().isNotEmpty &&
              _lineHeightPx(p.$2) >= blockLh - 0.01 &&
              (identical(p.$2, t) || (p.$2['font-family'] == t['font-family'] && p.$2['font-size'] == t['font-size'])),
        );
        final hasBreak = plainOut.any((p) => p.$1.contains('\n'));
        final totalChars = plainOut.fold<int>(0, (acc, p) => acc + p.$1.length);
        final skipSingleLineStrut = hasOwnFontFullRun && !hasBreak && (!wraps || totalChars <= 24);
        if (!skipSingleLineStrut) {
          final s = _styleCall(t, emoji).named;
          final size = px(t['font-size']) ?? 16;
          final h = s['height'] ?? nx(double.parse((blockLh / size).toStringAsFixed(5)));
          final forceTight = !hasDeeperSpan &&
              (t['line-height'] ?? 'normal') != 'normal' &&
              plainOut.every((p) => _lineHeightPx(p.$2) <= blockLh + 0.01);
          named['strutStyle'] = Call(
            'StrutStyle',
            named: {
              ..._strutFont(s),
              'height': h,
              'leadingDistribution': s['leadingDistribution'] ?? const Lit('TextLeadingDistribution.even'),
              if (forceTight) 'forceStrutHeight': const Lit('true'),
            },
          );
          forcedStrut = forceTight;
        }
      }
    }
    // Skia draws a line at whole pixels, a browser on a 1/64 grid: a
    // 24.65px line is 25 here. Where every run is set in one line height,
    // the lines are counted and given that height back.
    final lh = _lineHeightPx(t);
    final (pa0, pd0, _, _) = _fontBox(t);
    final phl0 = (lh - pa0 - pd0) / 2;
    final oneLine = !tallInlineChip &&
        plainOut.every((p) {
          if (identical(p.$2, t)) return true;
          if (p.$2['font-size'] == t['font-size'] &&
              p.$2['line-height'] == t['line-height'] &&
              p.$2['font-family'] == t['font-family']) {
            return true;
          }
          if (options.referenceOnly) return false;
          final klh = _lineHeightPx(p.$2);
          if (klh > lh + 0.01) return false;
          final (ka, kd, _, _) = _fontBox(p.$2);
          final khl = (klh - ka - kd) / 2;
          return ka + khl <= pa0 + phl0 + 0.01 && kd + khl <= pd0 + phl0 + 0.01;
        });
    final offGrid = (lh - lh.roundToDouble()).abs() > 0.01 && oneLine;
    final totalPlainChars = plainOut.fold<int>(0, (acc, p) => acc + p.$1.length);
    final estTextW = totalPlainChars * (px(t['font-size']) ?? 16) * 0.55;
    final hasHardBreak = plainOut.any((p) => p.$1.contains('\n'));
    // In plain mode, Skia rounds fractional line-heights to whole pixels
    // (e.g. `12px * 1.2 = 14.4px` -> `14px`, `25.6px * 1.2 = 30.72px` -> `31px`,
    // `15px * 1.45 = 21.75px` -> `22px`, `29.75px` paragraphs, `22.75px` `<pre>`).
    // Preserve exact CSS line height via `LineBox` when per-line rounding error
    // is >= 0.25px (including `white-space: nowrap` single-line labels), or
    // >= 0.15px when accumulating across multi-line paragraphs / `<pre>` blocks.
    // `css_box`'s `LineBox` measures paragraphs containing `WidgetSpan`s
    // (`hasGapSpan`) via `_dryExact` (float64) before layout and `_exact`
    // (Skia float32) during layout; the ~1e-5 px difference overflows a stock
    // `Column` handed a tight height by a stretched flex/grid row or fixed box.
    final lhFrac = (lh - lh.roundToDouble()).abs();
    final allowGapSpanOffGrid = !hasGapSpan || !_inTightHeightAncestor(n);
    final fluidFs = _fluidFontSize(n, t);
    // In plain mode, Skia rounds fractional line-heights to whole pixels
    // (e.g. `12.6 -> 13`, `16.5 -> 17`, `34.5 -> 35`). Keep `LineBox` for
    // multi-line paragraphs / `<pre>` blocks AND for single-line text whose
    // enclosing vertical flow stacks enough fractional lines to accumulate
    // >= 0.75px of vertical drift (e.g. mobile single-column card stacks).
    // Isolated single-line labels, fixed-height controls, and labels dominated
    // by a taller horizontal-row sibling emit clean stock Flutter `Text`.
    final nBoxW = _bb(n, 'width', horizontal: true);
    final ancLineW = (nBoxW != null && nBoxW.isPx)
        ? nBoxW.px
        : _ancestorRoomW(n, allowRootFloor: true, bandFloor: true);
    final availLineW = math.max(90.0, (ancLineW ?? 320.0) - (_padding(n) + _border(n)).h);
    // Reckoned in the font it is set in, a line has room where a rough count of
    // its letters finds none.
    final roughlyWraps = !hasHardBreak && wraps && estTextW > availLineW * 0.78;
    final hasRoom = roughlyWraps && offGrid && !hasGapSpan && _hasLineToItself(n);
    final mayWrapMultiLine = hasHardBreak || (roughlyWraps && !hasRoom);
    // A strut that stands for glyphs the face lacks, as high as the line is
    // stated to be: it can be set at another height with the text.
    final statedStrut = fallbackStrut && (t['line-height'] ?? 'normal') != 'normal';
    // Precompute whether Skia rounding `lh` upward (`lhRound > lhFloor`) shifts
    // the drawn baseline >= 0.5px below Blink's floored half-leading ascent
    // (including `lhFrac` in [0.05, 0.25), e.g. `15.95px` -> `16px`, `18.85px` -> `19px`).
    final lhFloor0 = lh.floorToDouble();
    final lhRound0 = lh.roundToDouble();
    var canFloorBaseline = false;
    var trueBaselineFloorShift = false;
    if (!options.referenceOnly &&
        offGrid &&
        fluidFs == null &&
        pictured == null &&
        !hasGapSpan &&
        (named['strutStyle'] == null || statedStrut)) {
      final face = _face(t);
      final m = face == null ? null : fontMetrics(face.file);
      final fs = px(t['font-size']) ?? 16.0;
      if (m != null &&
          fs > 0 &&
          lhFloor0 >= 12 &&
          lhRound0 > lhFloor0 &&
          lh > lhFloor0 + 0.01 &&
          plainOut.every((p) => (_lineHeightPx(p.$2) - lh).abs() <= 0.01)) {
        final exactBlinkAsc = pa0 + (lh - pa0 - pd0) / 2;
        final blinkAscent = pa0 + ((lh - pa0 - pd0) / 2).floorToDouble();
        final k = fs / m.upem;
        final metricDiff = (m.ascent + m.descent) * k;
        final skiaBase = (lh + metricDiff) / 2 + (lhRound0 - lh);
        final floorBase = (lhFloor0 + metricDiff) / 2;
        final explicitLines = plainOut.fold<int>(1, (acc, p) => acc + '\n'.allMatches(p.$1).length);
        final estLines = math.max(explicitLines, (estTextW / math.max(60.0, availLineW * 0.65)).ceil());
        if (blinkAscent - skiaBase < -0.49 && blinkAscent - floorBase >= -0.49 && estLines < lhFloor0 - 1) {
          canFloorBaseline = true;
          if (exactBlinkAsc - skiaBase <= -0.45) {
            trueBaselineFloorShift = true;
          }
        }
      }
    }
    // Single-line text enclosed by a fixed-height box (buttons, tabs, nav bars,
    // badges, fixed-height rows) absorbs ±0.5px of Skia line-height rounding
    // with zero cumulative vertical drift on surrounding siblings.
    final baseFs = px(t['font-size']) ?? 16.0;
    final nearIntFloor =
        trueBaselineFloorShift && lhFrac >= 0.049 && (baseFs < 18.0 || hasHardBreak || _needsBaselineForSingleLine(n));
    final inFixedSingleLine = !mayWrapMultiLine && lhFrac <= 0.51 && _inFixedHeightBox(n);
    final singleLineOffGrid = !mayWrapMultiLine &&
        !hasGapSpan &&
        !inFixedSingleLine &&
        (lhFrac >= 0.25 || nearIntFloor) &&
        _singleLineNeedsOffGrid(n, lh);
    // Another item of the line's row holds the row's height: `Text` sets the
    // line, at the whole pixel under its height so that it cannot grow the row.
    final rowHeldLine =
        !options.referenceOnly &&
        lh >= 1.0 &&
        singleLineOffGrid &&
        offGrid &&
        fluidFs == null &&
        pictured == null &&
        named['strutStyle'] == null &&
        plainOut.every((p) => (_lineHeightPx(p.$2) - lh).abs() <= 0.01) &&
        _rowHoldsLine(n, lh, item: _isFlexBox(n) && kids.length == 1 && kids.single is Run ? kids.single : null);
    final singleLineStackedOffGrid = singleLineOffGrid && !rowHeldLine;
    final fluidLhRatio =
        (!options.referenceOnly && !_wholeLines && oneLine && !hasGapSpan && fluidFs != null && !inFixedSingleLine)
        ? _fluidNumberLineHeight(n, t)
        : null;
    final multiLineOffGrid =
        !options.referenceOnly &&
        offGrid &&
        allowGapSpanOffGrid &&
        fluidFs == null &&
        !inFixedSingleLine &&
        (hasHardBreak ||
            singleLineStackedOffGrid ||
            // What stands beside it on a line is set by this one's baseline.
            (statedStrut && lhFrac >= 0.15 && _needsBaselineForSingleLine(n)) ||
            (nearIntFloor && (mayWrapMultiLine || _needsBaselineForSingleLine(n))) ||
            (mayWrapMultiLine && !hasGapSpan && lhFrac >= 0.25) ||
            (mayWrapMultiLine && lhFrac >= 0.15 && (estTextW > 320 || (wraps && lhFrac >= 0.19 && estTextW > 80))));
    final baselineShiftLineBox =
        !options.referenceOnly &&
        oneLine &&
        !hasGapSpan &&
        fluidFs == null &&
        _onBaseline(n) &&
        (_needsCssBaseline(t, threshold: 1.05) ||
            (_baselineRowUsesBlinkBaseline(n) && _needsCssBaseline(t, onBaseline: true, threshold: 1.05)));
    final wideWord =
        wraps && !breaks && !singleWideWord && plainOut.any((p) => _longestWord(p.$1, p.$2, node: styleNodes[p.$2] ?? n) > 120);
    // Inside a narrow `minmax(0, fr)` multi-column grid cell (or a flex-column
    // item directly inside one, e.g. a 12-column bar chart's month label), or a
    // `table-layout: fixed` cell, whose column takes no width from its words, CSS
    // `overflow-wrap: normal` keeps each word on a single line (overflowing
    // horizontally) whereas Flutter `Text` breaks overlong words mid-word into
    // extra vertical lines. Keep `LineBox(keepWords: true)` there.
    final narrowGridKeepWords = !options.referenceOnly &&
        wraps &&
        !breaks &&
        !singleWideWord &&
        !hasGapSpan &&
        plainOut.isNotEmpty &&
        plainOut.any((p) => p.$1.split(RegExp(r'[\s\u200B]+')).any((w) => w.runes.length >= 2)) &&
        (() {
          final lw = plainOut.fold<double>(
            0,
            (m, p) => math.max(m, _longestWord(p.$1, p.$2, node: styleNodes[p.$2] ?? n)),
          );
          if (_fixedCellRoom(n) case final room?) return lw > room - 2 || _likeCellOutgrown(n);
          if (fixedBoxW) return false;
          Node? gridP;
          var extraPad = 0.0;
          var prev = n;
          var cur = _boxParent(n);
          for (var hops = 0; cur != null && hops < 8; hops++) {
            if (_isAbs(prev)) return false;
            final dc = _display(cur);
            if (dc == 'grid' || dc == 'inline-grid') {
              gridP = cur;
              break;
            }
            final isHorizFlex = _isFlexBox(cur) && !_columnFlex(cur);
            if (dc != 'block' && dc != 'flow-root' && !_columnFlex(cur)) {
              // CSS Flexbox §4.5: a non-wrapping horizontal flex item only
              // shrinks below its longest-word min-content width when it has
              // `min-width: 0` or clips (`_leastZero`), never for default
              // `min-width: auto` items or inside `flex-wrap: wrap` rows.
              if (!isHorizFlex || (cur['flex-wrap'] ?? 'nowrap') != 'nowrap' || !_leastZero(prev, row: true)) {
                return false;
              }
              final rowSibs = [
                for (final s in _inFlow(cur))
                  if (s is Node ? !identical(s, prev) : (s as Run).text.trim().isNotEmpty) s,
              ];
              extraPad += _gap(cur['column-gap']) * rowSibs.length;
              for (final s in rowSibs) {
                if (s is Node) {
                  final sw = _bb(s, 'width', horizontal: true);
                  final svgW = s.tag == 'svg' && sw == null ? _svgSize(s).$1 : null;
                  final spx = sw != null && sw.isPx ? sw.px : svgW;
                  if (spx != null) {
                    extraPad += spx + _pxOf(s, 'margin-left') + _pxOf(s, 'margin-right');
                  } else {
                    final rigidSib = (_num(s['flex-shrink']) ?? 1) == 0 || _unbreakable(s);
                    final sibW = rigidSib
                        ? (_widestItem(s, cur, own: true) ?? _estNaturalNodeW(s, ahemSafe: false))
                        : (_leastZero(s, row: true)
                              ? 0.0
                              : (_leastWidth(s, measured: true) ?? _widestItem(s, cur, own: true)));
                    if (sibW != null && sibW > 0) {
                      extraPad += sibW;
                    } else {
                      extraPad += (_padding(s) + _border(s)).h + _pxOf(s, 'margin-left') + _pxOf(s, 'margin-right');
                    }
                  }
                }
              }
            }
            final w = _bb(cur, 'width', horizontal: true);
            if (w != null && !w.isAuto && !_isFullWidthShare(cur)) return false;
            if (cur['text-overflow'] == 'ellipsis') return false;
            extraPad += (_padding(cur) + _border(cur)).h +
                _pxOf(cur, 'margin-left') +
                _pxOf(cur, 'margin-right');
            prev = cur;
            cur = _boxParent(cur);
          }
          if (gridP == null) return false;
          final gtc = gridP['grid-template-columns'] ?? '';
          final tracks = _Grid._plainGridTracks(gtc);
          if (tracks == null || tracks.length < 2) return false;
          if (!gtc.contains('minmax(0') && tracks.length < 6) return false;
          if (_wordFitsLines(n, _widestToken(plainOut, styleNodes, n))) return false;
          final avail = _gridMinAvailW(gridP);
          final colGap = _gap(gridP['column-gap']);
          var fixedPx = colGap * (tracks.length - 1);
          var totalFr = 0.0;
          for (final tr in tracks) {
            if (tr.kind == 'px') {
              fixedPx += tr.val;
            } else if (tr.kind == 'fr') {
              totalFr += tr.val;
            }
          }
          final colSpan = _Grid._spanOf(prev, tracks.length);
          final double colW;
          if (totalFr > 0 && tracks.every((tr) => tr.kind == 'px' || tr.kind == 'fr')) {
            final perFr = math.max(0.0, avail - fixedPx) / totalFr;
            double spanW(int from) {
              var sum = colGap * (colSpan - 1);
              for (var j = from; j < from + colSpan; j++) {
                sum += tracks[j].kind == 'px' ? tracks[j].val : tracks[j].val * perFr;
              }
              return sum;
            }
            final colIdx = _gridCellColStart(gridP, prev, tracks.length);
            if (colIdx != null && colIdx + colSpan <= tracks.length) {
              colW = spanW(colIdx);
            } else {
              var minSpanW = double.infinity;
              for (var i = 0; i + colSpan <= tracks.length; i++) {
                minSpanW = math.min(minSpanW, spanW(i));
              }
              colW = minSpanW.isFinite ? minSpanW : (avail - colGap * (tracks.length - 1)) / tracks.length;
            }
          } else {
            colW = (avail - colGap * (tracks.length - 1)) / tracks.length;
          }
          final share = colW - (_padding(n) + _border(n)).h - extraPad;
          return lw > share - 2;
        })();
    // So in an item of a line across the page that may be narrower than what is
    // in it, where the others leave it less than its longest word.
    final squeezedKeepWords = !options.referenceOnly &&
        wraps &&
        !breaks &&
        !singleWideWord &&
        !narrowGridKeepWords &&
        !hasGapSpan &&
        squeezedRoom != null &&
        _widestToken(plainOut, styleNodes, n) > squeezedRoom - 2;
    final wordPastSlot = narrowGridKeepWords || squeezedKeepWords;
    final hasBreakControl = wraps && !breaks && plainOut.any((p) => p.$1.contains(_zwsp) || p.$1.contains(_wordJoiner));
    final hasZwsp = wraps && !breaksMin && !hasGapSpan && plainOut.any((p) => p.$1.contains(_zwsp));
    // A word that fits whole wherever the box is sized without it has no floor
    // to lower.
    final needsZwspFloor =
        hasZwsp && needsMinW && !_wordFitsEveryBand(n, _widestToken(plainOut, styleNodes, n));
    // Emergency breaks in overflow-wrap:anywhere also count toward the
    // min-content width (css-text-3 §5.5). A native paragraph reports the
    // whole word even when it would wrap at a smaller assigned width. In plain
    // mode, native Text already breaks overlong words within assigned bounds,
    // so LineBox is only needed when an auto-sized ancestor could squeeze a
    // genuinely long unbroken word below its word width.
    final hasLongWord =
        plainOut.any((p) => _longestWord(p.$1, p.$2, ignoreBreakAnywhere: true, node: styleNodes[p.$2] ?? n) > 80);
    final isAnonRowFlexRun = kids.length == 1 &&
        kids.single is Run &&
        _isFlexBox(n) &&
        !(n['flex-direction'] ?? 'row').startsWith('column');
    final inRowFlex = n.parent != null &&
        _isFlexBox(n.parent!) &&
        !(n.parent!['flex-direction'] ?? 'row').startsWith('column');
    final needsAnywhereBox =
        wraps &&
        anywhere &&
        (options.referenceOnly ||
            ((isAnonRowFlexRun || inRowFlex || !_widthFromAbove(n, forLayout: true)) && hasLongWord));
    final hasMultiLayerInlineClip = !hasGapSpan &&
        out.any((p) {
          if (p.$3 != null || p.$4 != null) return false;
          final runNode = styleNodes[p.$2] ?? n;
          final clip = _nearestTextClip(runNode);
          if (clip == null || clip.wholeBox) return false;
          final fillArgb = _effectiveTextFillArgb(p.$2, node: runNode);
          if (fillArgb == null || (fillArgb >>> 24) != 0) return false;
          if (_Backgrounds._hasPartialUpperLayers(clip.layers)) return true;
          return _display(clip.owner) == 'inline' && _textClipGradients(clip.owner, clip.layers).length > 1;
        });
    // Single-line stacked off-grid plain text (e.g. 11px/16.5px badges or KPI
    // labels) can be promoted to stock `ConstrainedBox(minHeight: lh)` wrapping
    // a `Text` with `floor(lh)` line-height: exact `lh` at 1.0x text scale, and
    // grows naturally under Dynamic Type (1.3x/1.5x) or factored wrapping with
    // zero overflow. Only promote when provably single-line (no unknown-width
    // fallback or multi-child FlexLine wrapping) so multi-line wrapped text
    // never loses `(lh - floor(lh))` per line.
    final rowTextItem = _isFlexBox(n) && kids.length == 1 && kids.single is Run ? kids.single : null;
    final singleLineConstrained = !options.referenceOnly &&
        (multiLineOffGrid || baselineShiftLineBox) &&
        singleLineStackedOffGrid &&
        !hasHardBreak &&
        !mayWrapMultiLine &&
        (clamp == null || clamp <= 1) &&
        fluidLhRatio == null &&
        !wordPastSlot &&
        !needsZwspFloor &&
        !needsAnywhereBox &&
        !hasGapSpan &&
        !hasMultiLayerInlineClip &&
        pictured == null &&
        (named['strutStyle'] == null || statedStrut) &&
        !_needsBaselineForSingleLine(n) &&
        _provenSingleLineForConstrained(
          n,
          t,
          estTextW: estTextW,
          wraps: wraps,
          breaks: breaks,
          clamp: clamp,
          item: rowTextItem,
        ) &&
        lh.floorToDouble() >= 1.0 &&
        plainOut.isNotEmpty &&
        plainOut.every((p) => (_lineHeightPx(p.$2) - lh).abs() <= 0.01);
    final emitOffGrid =
        (options.referenceOnly && offGrid) ||
        (multiLineOffGrid && (!_wholeLines || singleLineConstrained)) ||
        baselineShiftLineBox;
    // When Skia rounds a fractional line-height UP (e.g. 22.5 -> 23, 20.7 -> 21,
    // 25.5 -> 26), Skia adds `round(lh) - lh` onto the ascent, pushing the
    // drawn baseline more than 0.5px below Blink's floored half-leading ascent.
    // `RenderLineBox._box` ignores negative shifts past -0.5px, leaving every
    // line ~1px too low. Passing `floor(lh)` to the inner `Text` brings Skia's
    // baseline within [-0.49, +inf) so `LineBox` aligns every line to Blink's
    // exact ascent and re-pitches each line to CSS `lh` with zero extra widgets.
    final double? floorLineBoxLh =
        (!options.referenceOnly && !singleLineConstrained && (emitOffGrid || rowHeldLine) && fluidLhRatio == null && canFloorBaseline)
            ? lhFloor0
            : null;
    if ((singleLineConstrained || floorLineBoxLh != null) && statedStrut) {
      final floored = Map<String, String>.of(t)..['line-height'] = '${fmt(lh.floorToDouble())}px';
      named['strutStyle'] = _missingFallbackStrut(plainOut, floored, emoji: emoji);
    }
    final floorLh = singleLineConstrained
        ? lh.floorToDouble()
        : (floorLineBoxLh ?? (rowHeldLine ? lh.floorToDouble() : null));
    // Per-run `background-clip: text` handling:
    // - When `hasGapSpan` is true (margin gaps or inline callback/chip WidgetSpans),
    //   split emojis per text run in `out` and replace each contiguous clipped
    //   run sequence directly with an owner-local self-contained masked WidgetSpan
    //   (zero sibling WidgetSpan/GestureDetector cloning, zero cap, exact [0..1]
    //   owner-local bounds, continuous `A 👋 B` across embedded emoji).
    // - When `!hasGapSpan`:
    //   * Inline-owned gradient spans use `GlyphBackgrounds` + `GlyphBackgroundSpan`
    //     in `Text.rich` (exact owner-local [0..1] bounds, O(k) size, zero synthetic
    //     breaks, continuous across `A 👋 B`).
    //   * Block-owned mixed boxes use at most one behind-child `ShaderMask` overlay
    //     in a `Stack` (O(1), zero WidgetSpan cloning), keeping opaque child spans
    //     and color emoji unmasked on top.
    final useGapClip = hasGapSpan || hasMultiLayerInlineClip;
    var emittedGapWidget = hasGapSpan;
    var rewroteOut = false;

    if (useGapClip && emoji) {
      final splitOut = <(String, Map<String, String>, double?, X?)>[];
      for (final p in out) {
        final (s, style, gap, widget) = p;
        if (gap != null || widget != null || !_emoji.hasMatch(s)) {
          splitOut.add(p);
          continue;
        }
        final primary = _face(style);
        final sn = styleNodes[style];
        for (final (part, isEmoji) in _emojiParts(s, primary: primary)) {
          final partStyle = isEmoji ? _inEmojiFace(style) : style;
          if (isEmoji && sn != null) styleNodes[partStyle] = sn;
          splitOut.add((part, partStyle, null, null));
        }
      }
      out
        ..clear()
        ..addAll(splitOut);
    }

    if (useGapClip) {
      // Tag text entries in `out` that belong to a non-whole-box `background-clip: text`
      // owner, keeping embedded emoji runs inside the same owner so `A 👋 B` stays one ramp.
      final entryClip = List<({Node owner, List<X> grads, List<String> layers, bool isEmoji})?>.filled(out.length, null);
      var anyGapClipped = false;
      final ownersSeen = <Node>{};
      for (var i = 0; i < out.length; i++) {
        final (s, st, gap, widget) = out[i];
        if (gap != null || widget != null) continue;
        final runNode = styleNodes[st] ?? n;
        final clip = _nearestTextClip(runNode);
        if (clip == null || clip.wholeBox) continue;
        final fillArgb = _effectiveTextFillArgb(st, node: runNode);
        if (fillArgb == null || (fillArgb >>> 24) != 0) continue;
        final grads = _textClipGradients(clip.owner, clip.layers);
        if (grads.isEmpty) continue;
        final isEmojiRun = st['_emoji-run'] == '1';
        entryClip[i] = (owner: clip.owner, grads: grads, layers: clip.layers, isEmoji: isEmojiRun);
        ownersSeen.add(clip.owner);
        if (isEmojiRun || (!_isBreakControlOnly(s) && s.trim().isNotEmpty)) {
          anyGapClipped = true;
        }
      }
      if (anyGapClipped) {
        bool isDescendantOf(Node? node, Node anc) {
          for (Node? cur = node; cur != null; cur = cur.parent) {
            if (identical(cur, anc)) return true;
          }
          return false;
        }

        // Compute owner-wide glyph advances across all entries inside each owner
        // so separated runs of the same owner share one continuous [0..1] ramp
        // weighted by actual font advances (not raw character counts).
        final ownerTrimAdv = Map<Node, double>.identity();
        final ownerEntryOffset = Map<Node, List<double?>>.identity();
        for (final owner in ownersSeen) {
          var cursor = 0.0;
          double? firstNonWs;
          var lastNonWs = 0.0;
          final rawStarts = List<double?>.filled(out.length, null);
          for (var j = 0; j < out.length; j++) {
            final (s, st, gap, widget) = out[j];
            if (gap != null || widget != null) continue;
            final rn = styleNodes[st] ?? n;
            if (!isDescendantOf(rn, owner)) continue;
            rawStarts[j] = cursor;
            final leadStr = s.substring(0, s.length - s.trimLeft().length);
            final trimStr = s.trim();
            if (trimStr.isNotEmpty) {
              final leadAdv = _runAdvance(leadStr, st, node: rn);
              final visAdv = _runAdvance(trimStr, st, node: rn);
              firstNonWs ??= cursor + leadAdv;
              lastNonWs = cursor + leadAdv + visAdv;
            }
            cursor += _runAdvance(s, st, node: rn);
          }
          final trimStart = firstNonWs ?? 0.0;
          ownerTrimAdv[owner] = math.max(0.0, lastNonWs - trimStart);
          ownerEntryOffset[owner] = [
            for (var j = 0; j < out.length; j++) rawStarts[j] == null ? null : rawStarts[j]! - trimStart,
          ];
        }

        Map<String, String> opaqueEmojiStyle(Map<String, String> st) {
          final opaqueSt = Map<String, String>.of(st)
            ..remove('-webkit-text-fill-color')
            ..['_raw-fill'] = '1'
            ..['color'] = '#000000';
          if (styleNodes[st] case final sn?) styleNodes[opaqueSt] = sn;
          return opaqueSt;
        }

        final nextOut = <(String, Map<String, String>, double?, X?)>[];
        var i = 0;
        while (i < out.length) {
          final ec = entryClip[i];
          if (ec == null) {
            nextOut.add(out[i]);
            i++;
            continue;
          }
          var end = i + 1;
          while (end < out.length && identical(entryClip[end]?.owner, ec.owner)) {
            end++;
          }
          final hasNonEmojiVisible = [
            for (var k = i; k < end; k++)
              !entryClip[k]!.isEmoji && !_isBreakControlOnly(out[k].$1) && out[k].$1.trim().isNotEmpty,
          ].any((v) => v);
          if (!hasNonEmojiVisible) {
            for (var k = i; k < end; k++) {
              final (s, st, _, _) = out[k];
              if (entryClip[k]!.isEmoji) {
                rewroteOut = true;
                nextOut.add((s, opaqueEmojiStyle(st), null, null));
              } else {
                nextOut.add(out[k]);
              }
            }
          } else {
            final groupRuns = [for (var k = i; k < end; k++) (out[k].$1, out[k].$2)];
            final fullText = groupRuns.map((r) => r.$1).join();
            final groupBaseOffset = ownerEntryOffset[ec.owner]?[i] ?? 0.0;
            final fallbackAdv = _runAdvance(fullText.trim(), t, node: n);
            final totalAdv = (ownerTrimAdv[ec.owner] ?? 0.0) > 0 ? ownerTrimAdv[ec.owner]! : fallbackAdv;
            final canSplitWords = wraps && RegExp(r'[ \t\n]').hasMatch(fullText);
            if (!canSplitWords) {
              var groupLeadAdv = 0.0;
              var groupVisAdv = 0.0;
              var seenNonWs = false;
              var trailingWsAdv = 0.0;
              for (final (rs, rst) in groupRuns) {
                final rn = styleNodes[rst] ?? n;
                if (!seenNonWs) {
                  final leadLen = rs.length - rs.trimLeft().length;
                  groupLeadAdv += _runAdvance(rs.substring(0, leadLen), rst, node: rn);
                  final rest = rs.substring(leadLen);
                  if (rest.isNotEmpty) {
                    seenNonWs = true;
                    final tr = rest.trimRight();
                    groupVisAdv += _runAdvance(tr, rst, node: rn);
                    trailingWsAdv = _runAdvance(rest.substring(tr.length), rst, node: rn);
                  }
                } else {
                  final tr = rs.trimRight();
                  if (tr.isNotEmpty) {
                    groupVisAdv += trailingWsAdv + _runAdvance(tr, rst, node: rn);
                    trailingWsAdv = _runAdvance(rs.substring(tr.length), rst, node: rn);
                  } else {
                    trailingWsAdv += _runAdvance(rs, rst, node: rn);
                  }
                }
              }
              final sa = totalAdv > 0 ? ((groupBaseOffset + groupLeadAdv) / totalAdv).clamp(0.0, 1.0) : 0.0;
              final sb = totalAdv > 0 ? ((groupBaseOffset + groupLeadAdv + groupVisAdv) / totalAdv).clamp(0.0, 1.0) : 1.0;
              final masked = _buildClippedRunWidget(
                ec.owner,
                ec.grads,
                groupRuns,
                t,
                emoji: emoji,
                runNodes: styleNodes,
                parentNode: n,
                wraps: wraps,
                sliceStart: sa,
                sliceEnd: sb,
                rawLayers: ec.layers,
              );
              emittedGapWidget = true;
              nextOut.add((
                '',
                t,
                null,
                Call(
                  'WidgetSpan',
                  named: {
                    'alignment': const Lit('PlaceholderAlignment.baseline'),
                    'baseline': const Lit('TextBaseline.alphabetic'),
                    'child': _inSpan(masked),
                  },
                ),
              ));
            } else {
              // Split multi-word wrappable clipped runs at soft-wrap whitespace so
              // lines wrap naturally while proportional advance-weighted slices keep
              // the gradient flowing continuously across words (including `A👋B`).
              var curWord = <(String, Map<String, String>)>[];
              var curWordStart = 0.0;
              var curWordAdv = 0.0;
              var advPos = groupBaseOffset;
              void flushWord() {
                if (curWord.isEmpty) return;
                final wordHasNonEmoji = curWord.any(
                  (p) => p.$2['_emoji-run'] != '1' && !_isBreakControlOnly(p.$1) && p.$1.trim().isNotEmpty,
                );
                if (!wordHasNonEmoji) {
                  for (final (ws, wst) in curWord) {
                    if (wst['_emoji-run'] == '1') rewroteOut = true;
                    nextOut.add((ws, wst['_emoji-run'] == '1' ? opaqueEmojiStyle(wst) : wst, null, null));
                  }
                } else {
                  final sa = totalAdv > 0 ? (curWordStart / totalAdv).clamp(0.0, 1.0) : 0.0;
                  final sb = totalAdv > 0 ? ((curWordStart + curWordAdv) / totalAdv).clamp(0.0, 1.0) : 1.0;
                  final masked = _buildClippedRunWidget(
                    ec.owner,
                    ec.grads,
                    curWord,
                    t,
                    emoji: emoji,
                    runNodes: styleNodes,
                    parentNode: n,
                    wraps: true,
                    sliceStart: sa,
                    sliceEnd: sb,
                    rawLayers: ec.layers,
                  );
                  emittedGapWidget = true;
                  nextOut.add((
                    '',
                    t,
                    null,
                    Call(
                      'WidgetSpan',
                      named: {
                        'alignment': const Lit('PlaceholderAlignment.baseline'),
                        'baseline': const Lit('TextBaseline.alphabetic'),
                        'child': _inSpan(masked),
                      },
                    ),
                  ));
                }
                curWord = <(String, Map<String, String>)>[];
                curWordAdv = 0.0;
              }

              for (final (rs, rst) in groupRuns) {
                final rn = styleNodes[rst] ?? n;
                for (final m in RegExp(r'[ \t\n]+|[^ \t\n]+').allMatches(rs)) {
                  final tok = m[0]!;
                  final tokAdv = _runAdvance(tok, rst, node: rn);
                  if (tok.trim().isEmpty) {
                    flushWord();
                    nextOut.add((tok, rst, null, null));
                  } else {
                    if (curWord.isEmpty) curWordStart = advPos;
                    curWord.add((tok, rst));
                    curWordAdv += tokAdv;
                  }
                  advPos += tokAdv;
                }
              }
              flushWord();
            }
          }
          i = end;
        }
        out
          ..clear()
          ..addAll(nextOut);
      }
    }

    final renderRuns = pictured ?? plainOut;
    final inlineRunClips = List<({Node owner, X grad, bool isEmoji})?>.filled(renderRuns.length, null);
    final blockRunClips = List<Node?>.filled(renderRuns.length, null);
    final blockClipGroups = <Node, List<X>>{};
    var hasInlineGlyphBg = false;
    var hasBlockClippedRun = false;
    var hasOpaqueVisibleRun = false;
    var hasTransparentClippedEmoji = false;
    if (!useGapClip) {
      for (var i = 0; i < renderRuns.length; i++) {
        final (s, st) = renderRuns[i];
        final runNode = styleNodes[st] ?? n;
        final isEmojiRun = st['_emoji-run'] == '1';
        final visible = !_isBreakControlOnly(s) && s.trim().isNotEmpty;
        final clip = _nearestTextClip(runNode);
        if (isEmojiRun) {
          if (visible) hasOpaqueVisibleRun = true;
          final fillArgb = _effectiveTextFillArgb(st, node: runNode);
          if (fillArgb != null && (fillArgb >>> 24) == 0 && clip != null) {
            hasTransparentClippedEmoji = true;
            // Keep emoji inside its inline gradient owner's span group so `A 👋 B`
            // shares one continuous `[0..1]` GlyphBackgroundSpan across the emoji!
            if (!clip.wholeBox && _display(clip.owner) == 'inline') {
              final grads = _textClipGradients(clip.owner, clip.layers);
              if (grads.length == 1) {
                inlineRunClips[i] = (owner: clip.owner, grad: grads.single, isEmoji: true);
              }
            }
          }
          continue;
        }
        if (clip != null && !clip.wholeBox) {
          final argb = _effectiveTextFillArgb(st, node: runNode);
          if (argb != null && (argb >>> 24) == 0) {
            final grads = _textClipGradients(clip.owner, clip.layers);
            if (grads.isNotEmpty) {
              if (_display(clip.owner) == 'inline' && grads.length == 1) {
                inlineRunClips[i] = (owner: clip.owner, grad: grads.single, isEmoji: false);
                if (visible) hasInlineGlyphBg = true;
              } else {
                blockRunClips[i] = clip.owner;
                if (visible) {
                  hasBlockClippedRun = true;
                  blockClipGroups.putIfAbsent(clip.owner, () => grads);
                }
              }
              continue;
            }
          }
        }
        if (visible) hasOpaqueVisibleRun = true;
      }
    }

    final topStyleNodes = Map<Map<String, String>, Node>.of(styleNodes);
    final topRuns = hasTransparentClippedEmoji
        ? [
            for (final (s, st) in renderRuns)
              if (st['_emoji-run'] == '1' &&
                  (_effectiveTextFillArgb(st, node: styleNodes[st] ?? n) ?? 0xFF000000) >>> 24 == 0 &&
                  _nearestTextClip(styleNodes[st] ?? n) != null)
                () {
                  final nextSt = Map<String, String>.of(st)
                    ..remove('-webkit-text-fill-color')
                    ..['_raw-fill'] = '1'
                    ..['color'] = '#000000';
                  if (styleNodes[st] case final sn?) topStyleNodes[nextSt] = sn;
                  return (s, nextSt);
                }()
              else
                (s, st),
          ]
        : renderRuns;

    X buildGlyphBgRich(
      List<(String, Map<String, String>)> runs,
      Map<String, String> baseT,
      Map<String, X?> richNamed,
      Map<Map<String, String>, Node> runNodes,
    ) {
      bool isDescendantOf(Node? node, Node anc) {
        for (Node? cur = node; cur != null; cur = cur.parent) {
          if (identical(cur, anc)) return true;
        }
        return false;
      }

      // When an inline clip owner is split into multiple GlyphBackgroundSpan
      // segments by a nested clipped/opaque span (e.g. `foo <inner>bar</inner> baz`),
      // compute owner-wide character offsets including the intervening descendant
      // text so outer segments share one continuous [0..1] gradient tile.
      final ownerSpanMetrics = Map<Node, ({int trimLead, int trimLen, List<int?> rawStarts})>.identity();
      final seenOwners = <Node>{};
      for (final ig in inlineRunClips) {
        if (ig != null) seenOwners.add(ig.owner);
      }
      for (final owner in seenOwners) {
        final buf = StringBuffer();
        final rawStarts = List<int?>.filled(runs.length, null);
        for (var k = 0; k < runs.length; k++) {
          final rn = runNodes[runs[k].$2] ?? n;
          if (!isDescendantOf(rn, owner)) continue;
          rawStarts[k] = buf.length;
          buf.write(runs[k].$1);
        }
        final full = buf.toString();
        final trimLead = full.length - full.trimLeft().length;
        ownerSpanMetrics[owner] = (trimLead: trimLead, trimLen: full.trim().length, rawStarts: rawStarts);
      }

      final children = <X>[];
      var idx = 0;
      while (idx < runs.length) {
        final ig = inlineRunClips[idx];
        if (ig == null) {
          final (s, style) = runs[idx];
          children.add(
            Call(
              'TextSpan',
              named: {
                'text': _Text._paragraphLiteral(s),
                'style': identical(style, baseT) && runNodes[style] == null
                    ? null
                    : _spanStyle(style, baseT, emoji, node: runNodes[style], parentNode: n),
              },
            )..sourceNode = runNodes[style],
          );
          idx++;
          continue;
        }
        var end = idx + 1;
        while (end < runs.length && identical(inlineRunClips[end]?.owner, ig.owner)) {
          end++;
        }
        final hasNonEmojiInGroup = [
          for (var k = idx; k < end; k++)
            !inlineRunClips[k]!.isEmoji && !_isBreakControlOnly(runs[k].$1) && runs[k].$1.trim().isNotEmpty,
        ].any((v) => v);
        if (!hasNonEmojiInGroup) {
          for (var k = idx; k < end; k++) {
            final (s, style) = runs[k];
            children.add(
              Call(
                'TextSpan',
                named: {
                  'text': _Text._paragraphLiteral(s),
                  'style': identical(style, baseT) && runNodes[style] == null
                      ? null
                      : _spanStyle(style, baseT, emoji, node: runNodes[style], parentNode: n),
                },
              )..sourceNode = runNodes[style],
            );
          }
          idx = end;
          continue;
        }
        double? widthFactor;
        double? xPos;
        if (ownerSpanMetrics[ig.owner] case final om? when om.trimLen > 0) {
          final rawStart = om.rawStarts[idx];
          if (rawStart != null) {
            final groupLen = [for (var k = idx; k < end; k++) runs[k].$1.length].fold<int>(0, (a, b) => a + b);
            final gStart = (rawStart - om.trimLead).clamp(0, om.trimLen);
            final gEnd = (rawStart + groupLen - om.trimLead).clamp(0, om.trimLen);
            final saRaw = gStart / om.trimLen;
            final sbRaw = gEnd / om.trimLen;
            if ((saRaw > 1e-4 || sbRaw < 1.0 - 1e-4) && (sbRaw - saRaw) > 1e-4) {
              final sa = rtl ? (1.0 - sbRaw) : saRaw;
              final sb = rtl ? (1.0 - saRaw) : sbRaw;
              final w = sb - sa;
              widthFactor = double.parse((1.0 / w).toStringAsFixed(4));
              if ((1.0 - w).abs() > 1e-6) {
                xPos = double.parse((sa / (1.0 - w)).toStringAsFixed(4));
              }
            }
          }
        }
        if (end == idx + 1) {
          final (s, style) = runs[idx];
          children.add(
            Call(
              'GlyphBackgroundSpan',
              named: {
                'background': ig.grad,
                if (widthFactor != null) 'widthFactor': nx(widthFactor),
                if (xPos != null && xPos != 0) 'x': nx(xPos),
                'text': _Text._paragraphLiteral(s),
                'style': identical(style, baseT) && runNodes[style] == null
                    ? null
                    : _spanStyle(style, baseT, emoji, node: runNodes[style], parentNode: n),
              },
            )..sourceNode = runNodes[style],
          );
        } else {
          children.add(
            Call(
              'GlyphBackgroundSpan',
              named: {
                'background': ig.grad,
                if (widthFactor != null) 'widthFactor': nx(widthFactor),
                if (xPos != null && xPos != 0) 'x': nx(xPos),
                'children': ListX([
                  for (var k = idx; k < end; k++)
                    Call(
                      'TextSpan',
                      named: {
                        'text': _Text._paragraphLiteral(runs[k].$1),
                        'style': identical(runs[k].$2, baseT) && runNodes[runs[k].$2] == null
                            ? null
                            : _spanStyle(runs[k].$2, baseT, emoji, node: runNodes[runs[k].$2], parentNode: n),
                      },
                    )..sourceNode = runNodes[runs[k].$2],
                ]),
              },
            )..sourceNode = ig.owner,
          );
        }
        idx = end;
      }
      return Call(
        'Text.rich',
        pos: [
          Call('TextSpan', named: {'children': ListX(children)}),
        ],
        named: richNamed,
      );
    }

    final topNamed = Map<String, X?>.of(named);
    if (pictured == null && sameStyle && !hasInlineGlyphBg && !emittedGapWidget && !rewroteOut) {
      // A block containing only a strong or emphasis span uses the span's style.
      topNamed['style'] = floorLh == null
          ? firstStyle
          : _textStyle(
              Map<String, String>.of(plainOut.first.$2)..['line-height'] = '${fmt(floorLh)}px',
              emoji: emoji,
              node: styleNodes[plainOut.first.$2] ?? n,
            );
      text = Call('Text', pos: [_Text._paragraphLiteral(plainOut.map((p) => p.$1).join())], named: topNamed);
    } else if (emittedGapWidget || rewroteOut) {
      text = _richWithGaps(out, t, topNamed, emoji, styleNodes, n);
    } else if (floorLh != null) {
      final effLhStr = '${fmt(floorLh)}px';
      final effT = Map<String, String>.of(t)..['line-height'] = effLhStr;
      topNamed['style'] = _textStyle(effT, emoji: emoji, node: n);
      final effStyleNodes = <Map<String, String>, Node>{};
      final effRuns = <(String, Map<String, String>)>[];
      for (final (s, st) in topRuns) {
        final nextSt = identical(st, t) ? effT : (Map<String, String>.of(st)..['line-height'] = effLhStr);
        if (topStyleNodes[st] case final sn?) effStyleNodes[nextSt] = sn;
        effRuns.add((s, nextSt));
      }
      text = hasInlineGlyphBg
          ? buildGlyphBgRich(effRuns, effT, topNamed, effStyleNodes)
          : _rich(effRuns, effT, topNamed, emoji, effStyleNodes, n);
    } else {
      text = hasInlineGlyphBg
          ? buildGlyphBgRich(topRuns, t, topNamed, topStyleNodes)
          : _rich(topRuns, t, topNamed, emoji, topStyleNodes, n);
    }
    final needsWordRule = wordPastSlot ||
        needsZwspFloor ||
        (options.referenceOnly && (wideWord || hasBreakControl)) ||
        needsAnywhereBox;
    final useLineBox = (emitOffGrid && !singleLineConstrained) || fluidLhRatio != null || needsWordRule;
    X wrapLineBox(X child) {
      if (singleLineConstrained) {
        return Call(
          'ConstrainedBox',
          named: {
            'constraints': Call('BoxConstraints', named: {'minHeight': nx(double.parse(lh.toStringAsFixed(4)))}),
            'child': child,
          },
        );
      }
      if (!useLineBox) return child;
      // Breaking its words where it must and told no line height, it is the
      // text's own box.
      if (!options.referenceOnly && !(wraps && !breaks) && !anywhere && !emitOffGrid && fluidLhRatio == null) return child;
      final (a, d, _, _) = _fontBox(t);
      // Blink keeps the floor of half the leading above the baseline, in
      // whole pixels, and the rest under it (CalculateLeadingSpace): the
      // face's metrics say where, at the text's size.
      final half = ((lh - a - d) / 2).floorToDouble();
      final exactMetrics = options.referenceOnly && emitOffGrid;
      final face = exactMetrics ? _faceMetrics(t) : null;
      _usesCssBox = true;
      return _cssBox(
        Call(
          'LineBox',
          named: {
            'keepWords': wraps && !breaks ? null : const Lit('false'),
            'anywhere': anywhere ? const Lit('true') : null,
            'height': fluidLhRatio != null ? nx(fluidLhRatio) : null,
            'lineHeight': emitOffGrid ? nx(double.parse(lh.toStringAsFixed(4))) : null,
            'ascent': emitOffGrid && face == null ? nx(double.parse((a + half).toStringAsFixed(4))) : null,
            'face': face,
            'child': child,
          },
        ),
        // What no line height of a `Text` would do away with comes first.
        needsAnywhereBox
            ? 'word-break-rule'
            : needsZwspFloor
            ? 'soft-break-floor'
            : wordPastSlot
            ? 'word-past-its-cell'
            : needsWordRule
            ? 'word-break-rule'
            : baselineShiftLineBox
            ? 'baseline-ascent-shift'
            : fluidLhRatio != null
            ? 'fluid-line-height'
            : 'fractional-line-height',
      );
    }

    text = wrapLineBox(text);
    if (hasInlineGlyphBg) {
      _usesCssBox = true;
      text = Call('GlyphBackgrounds', named: {'child': text});
    }
    if (hasBlockClippedRun) {
      X buildMaskClip(X g, Node owner, {required bool singlePass}) {
        final effLhStr = floorLh == null ? null : '${fmt(floorLh)}px';
        final maskT = Map<String, String>.of(t)
          ..remove('-webkit-text-fill-color')
          ..['_raw-fill'] = '1'
          ..['text-shadow'] = 'none'
          ..['color'] = singlePass ? '#ffffff' : 'rgba(0, 0, 0, 0)';
        if (!singlePass) maskT['_mask-hidden'] = '1';
        if (effLhStr != null) maskT['line-height'] = effLhStr;
        final maskStyleNodes = <Map<String, String>, Node>{};
        final maskRuns = <(String, Map<String, String>)>[];
        for (var idx = 0; idx < renderRuns.length; idx++) {
          final (s, st) = renderRuns[idx];
          final inGroup = singlePass || identical(blockRunClips[idx], owner);
          final nextSt = Map<String, String>.of(st)
            ..remove('-webkit-text-fill-color')
            ..['_raw-fill'] = '1'
            ..['text-shadow'] = 'none'
            ..['color'] = inGroup ? '#ffffff' : 'rgba(0, 0, 0, 0)';
          if (!inGroup) nextSt['_mask-hidden'] = '1';
          if (effLhStr != null) nextSt['line-height'] = effLhStr;
          if (styleNodes[st] case final sn?) maskStyleNodes[nextSt] = sn;
          maskRuns.add((s, nextSt));
        }
        final maskNamed = Map<String, X?>.of(named);
        X maskText;
        if (singlePass && sameStyle && pictured == null) {
          maskNamed['style'] = _textStyle(
            maskRuns.first.$2,
            emoji: emoji,
            node: maskStyleNodes[maskRuns.first.$2] ?? n,
          );
          maskText = Call('Text', pos: [_Text._paragraphLiteral(plainOut.map((p) => p.$1).join())], named: maskNamed);
        } else {
          maskNamed['style'] = _textStyle(maskT, emoji: emoji, node: n);
          maskText = _rich(maskRuns, maskT, maskNamed, emoji, maskStyleNodes, n);
        }
        maskText = wrapLineBox(maskText);
        final masked = Call(
          'ShaderMask',
          named: {
            'blendMode': const Lit('BlendMode.srcIn'),
            'shaderCallback': Fn('rect', Then(g, '.createShader(rect)')),
            'child': maskText,
          },
          ctorConst: false,
        );
        return Call('ClipRect', named: {'child': masked});
      }

      if (!hasOpaqueVisibleRun && !hasInlineGlyphBg && blockClipGroups.length == 1 && pictured == null) {
        final e = blockClipGroups.entries.single;
        final grads = e.value;
        if (grads.length == 1) {
          text = buildMaskClip(grads.single, e.key, singlePass: true);
        } else {
          text = Call(
            'Stack',
            named: {
              'fit': const Lit('StackFit.passthrough'),
              'clipBehavior': const Lit('Clip.none'),
              'children': ListX([
                for (var i = 0; i < grads.length - 1; i++)
                  Call(
                    'Positioned.fill',
                    named: {
                      'child': Call(
                        'ExcludeSemantics',
                        named: {
                          'child': Call('IgnorePointer', named: {'child': buildMaskClip(grads[i], e.key, singlePass: true)}),
                        },
                      ),
                    },
                  ),
                buildMaskClip(grads.last, e.key, singlePass: true),
              ]),
            },
          );
        }
      } else {
        final maskLayers = <X>[
          for (final e in blockClipGroups.entries)
            for (final g in e.value)
              Call(
                'Positioned.fill',
                named: {
                  'child': Call(
                    'ExcludeSemantics',
                    named: {
                      'child': Call('IgnorePointer', named: {'child': buildMaskClip(g, e.key, singlePass: false)}),
                    },
                  ),
                },
              ),
        ];
        if (maskLayers.isNotEmpty) {
          text = Call(
            'Stack',
            named: {
              'fit': const Lit('StackFit.passthrough'),
              'clipBehavior': const Lit('Clip.none'),
              'children': ListX([...maskLayers, text]),
            },
          );
        }
      }
    }
    // Text that does not wrap is as wide at its narrowest as at its widest
    // (css-sizing-3 5.1: min-content is the longest line), where Flutter's
    // paragraph answers its longest word. A single unbreakable token already
    // reports its full line width as minIntrinsicWidth, and boxes whose
    // ancestors never query minIntrinsicWidth need no IntrinsicWidth wrapper.
    if (!wraps && named['maxLines'] == null && named['overflow']?.render(true) != 'TextOverflow.ellipsis') {
      final allText = plainOut.map((p) => p.$1).join();
      final singleToken = !options.referenceOnly &&
          !hasGapSpan &&
          !_breakOpportunity.hasMatch(allText) &&
          (wb == 'keep-all' || !_cjkBreakable.hasMatch(allText));
      if (!singleToken && needsMinW) {
        text = Call('IntrinsicWidth', named: {'child': text});
      }
    }
    final firstVisibleRun = plainOut.where((p) => !_isBreakControlOnly(p.$1)).firstOrNull;
    final trackingStyle = firstVisibleRun?.$2 ?? (plainOut.isEmpty ? t : plainOut.first.$2);
    final trackingNode = styleNodes[trackingStyle] ?? n;
    final tc0 = _trackingComponents(trackingStyle, node: trackingNode);
    final appleTrack0 = tc0.baseLs + tc0.trak;
    final otherTrack0 = tc0.appleGated ? tc0.baseLs : appleTrack0;
    final uniformTrack =
        alignSign != 0.0 &&
        (appleTrack0.abs() >= 1e-4 || otherTrack0.abs() >= 1e-4) &&
        plainOut.every((p) {
          if (_isBreakControlOnly(p.$1)) return true;
          if (_cursiveScript.hasMatch(p.$1)) return false;
          final tc = _trackingComponents(p.$2, node: styleNodes[p.$2] ?? n);
          final a = tc.baseLs + tc.trak;
          final o = tc.appleGated ? tc.baseLs : a;
          return (a - appleTrack0).abs() <= 1e-4 && (o - otherTrack0).abs() <= 1e-4;
        });
    final fluidTrackingFs = _fluidFontSize(trackingNode, trackingStyle);
    final fluidTrackingLsRatio = (uniformTrack && fluidTrackingFs != null && tc0.baseLs != 0)
        ? _fluidLetterSpacingRatio(trackingNode, px(trackingStyle['font-size']) ?? 16.0, tc0.baseLs)
        : null;
    final uniformFluidTrack =
        fluidTrackingLsRatio != null &&
        plainOut.every((p) {
          if (_isBreakControlOnly(p.$1)) return true;
          final pn = styleNodes[p.$2] ?? n;
          final pfs = _fluidFontSize(pn, p.$2);
          if (pfs == null || pfs.dart != fluidTrackingFs!.dart) return false;
          final pls = _trackingComponents(p.$2, node: pn).baseLs;
          final pr = _fluidLetterSpacingRatio(pn, px(p.$2['font-size']) ?? 16.0, pls);
          return pr != null && (pr - fluidTrackingLsRatio).abs() < 1e-6;
        });
    double dxFor(double track) {
      if (!uniformTrack) return 0.0;
      if (!options.referenceOnly && track.abs() < 0.4) return 0.0;
      if (track.abs() < 1e-4) return 0.0;
      return double.parse((alignSign * track / 2).toStringAsFixed(4));
    }

    final X? dxX;
    if (uniformFluidTrack) {
      final fsExpr = _lenX(fluidTrackingFs!).render(false);
      final coeff = double.parse((alignSign * fluidTrackingLsRatio / 2).toStringAsFixed(6));
      if (options.referenceOnly) {
        dxX = Lit('($fsExpr * ${fmt(coeff)})', k: false);
      } else {
        final minFs = double.parse((0.4 / fluidTrackingLsRatio.abs()).toStringAsFixed(4));
        // Only extract [clampLo, fluidMaxFs] when `.clamp(lo, hi).toDouble()` or
        // `math.min<double>(...)` is the ENTIRE outermost balanced expression so
        // nested clamps inside compound `calc(...)` expressions (e.g.
        // `calc(clamp(16px, 4vw, 36px) + 20px)`) are never mistaken for outer bounds.
        final (clampLo, fluidMaxFs) = _outerFluidBounds(fsExpr);
        if (clampLo != null && clampLo >= minFs - 1e-6) {
          dxX = Lit('($fsExpr * ${fmt(coeff)})', k: false);
        } else {
          final maxReachedAbove = fluidMaxFs != null && fluidMaxFs >= minFs - 1e-6;
          final unboundedViewport = fluidMaxFs == null && fsExpr.contains('MediaQuery.sizeOf');
          final anyAbove =
              maxReachedAbove ||
              unboundedViewport ||
              appleTrack0.abs() >= 0.4 ||
              trackingNode.ranges.any(
                (r) => (px(r.text?['letter-spacing'] ?? r.style['letter-spacing'])?.abs() ?? 0) >= 0.4,
              );
          dxX = anyAbove
              ? Lit('((double fs) => fs >= ${fmt(minFs)} ? (fs * ${fmt(coeff)}) : 0.0)($fsExpr)', k: false)
              : null;
        }
      }
    } else {
      final appleDx = dxFor(appleTrack0);
      final otherDx = dxFor(otherTrack0);
      dxX = (appleDx == 0.0 && otherDx == 0.0)
          ? null
          : ((appleDx - otherDx).abs() < 1e-4 ? nx(appleDx) : _Inline._applePlatformTernary(appleDx, otherDx));
    }

    X? dyX;
    if (!options.referenceOnly &&
        floorLineBoxLh == null &&
        pictured == null &&
        !hasGapSpan &&
        (named['strutStyle'] == null || statedStrut || forcedStrut) &&
        plainOut.isNotEmpty) {
      final face = _face(t);
      final m = face == null ? null : fontMetrics(face.file);
      final fs = px(t['font-size']) ?? 16.0;
      // Compute baseline compensation when LineBox/rowHeldLine/fluid is active,
      // when dxX already emits a Transform.translate (zero extra widgets), or
      // on large display/editorial text (fs >= 18px) where a 1px Skia vs Blink
      // baseline shift causes prominent visual drift.
      final wantDy = emitOffGrid || rowHeldLine || fluidLhRatio != null || dxX != null || fs >= 18.0;
      if (wantDy &&
          m != null &&
          fs > 0 &&
          plainOut.every(
            (p) =>
                // Every line of a forced strut stands on the strut's baseline.
                forcedStrut ||
                _isBreakControlOnly(p.$1) ||
                (((px(p.$2['font-size']) ?? fs) - fs).abs() <= 0.01 && (_lineHeightPx(p.$2) - lh).abs() <= 0.01),
          )) {
        if (fluidFs != null && fluidLhRatio != null) {
          final ascR = double.parse((m.ascent / m.upem).toStringAsFixed(6));
          final descR = double.parse((-m.descent / m.upem).toStringAsFixed(6));
          final diffR = double.parse(((m.ascent + m.descent) / m.upem).toStringAsFixed(6));
          final lhR = double.parse(fluidLhRatio.toStringAsFixed(6));
          final fsExpr = _lenX(fluidFs).render(false);
          final aExpr = _Inline._tallerOnMac(face!.file)
              ? 'final a0 = (fs * ${fmt(ascR)}).roundToDouble(); final a = a0 + ((a0 + d) * 0.15 + 0.5).floorToDouble();'
              : 'final a = (fs * ${fmt(ascR)}).roundToDouble();';
          dyX = Lit(
            '((double fs) { final lh = fs * ${fmt(lhR)}; final d = (fs * ${fmt(descR)}).roundToDouble(); $aExpr final delta = a + ((lh - a - d) / 2).floorToDouble() - ((lh + fs * ${fmt(diffR)}) / 2).roundToDouble(); return delta < -0.52 ? delta.clamp(-1.5, -0.5).toDouble() : 0.0; })($fsExpr)',
            k: false,
          );
        } else if (fluidFs == null &&
            plainOut.every((p) => _isBreakControlOnly(p.$1) || _fluidFontSize(styleNodes[p.$2] ?? n, p.$2) == null)) {
          final blinkAscent = pa0 + ((lh - pa0 - pd0) / 2).floorToDouble();
          final k = fs / m.upem;
          final metricDiff = (m.ascent + m.descent) * k;
          final effLh = floorLh ?? lh;
          // Under TextLeadingDistribution.even, SkParagraph paints glyphs at
          // round((effLh + metricDiff) / 2), while LineMetrics.baseline reports
          // (effLh + metricDiff) / 2 + (round(effLh) - effLh). Account for any
          // shift RenderLineBox._box applies using the reported baseline, and
          // for cross-axis centering/end alignment when rowHeldLine floors the
          // box height from `lh` down to `effLh`.
          final asc = (effLh + metricDiff) / 2;
          final skiaPainted = asc.roundToDouble();
          final skiaReported = asc + (effLh.roundToDouble() - effLh);
          final lineBoxShift = (emitOffGrid && !singleLineConstrained && (blinkAscent - skiaReported) >= -0.5 - 1e-4)
              ? (blinkAscent - skiaReported)
              : 0.0;
          var rowAlignShift = 0.0;
          if (rowHeldLine && effLh < lh) {
            final runItem = _isFlexBox(n) && kids.length == 1 && kids.single is Run;
            Node? cur = runItem ? null : n;
            for (
              var p = runItem ? n : _boxParent(n);
              p != null && !identical(p, page.root);
              cur = p, p = _boxParent(p)
            ) {
              if (_oneRow(p)) {
                final selfAlign = cur == null ? 'auto' : (cur['align-self'] ?? 'auto');
                final al = selfAlign == 'auto' ? (p['align-items'] ?? 'stretch') : selfAlign;
                if (al == 'center') {
                  rowAlignShift = (lh - effLh) / 2;
                } else if (al == 'end' || al == 'flex-end') {
                  rowAlignShift = lh - effLh;
                }
                break;
              }
              if (!_hasSingleInFlowKid(p)) break;
            }
          }
          final delta = blinkAscent - (skiaPainted + lineBoxShift + rowAlignShift);
          if (singleLineConstrained) {
            if (delta.abs() >= 0.52) {
              dyX = nx(double.parse(delta.clamp(-1.5, 1.5).toStringAsFixed(4)));
            }
          } else if (delta < -0.52) {
            dyX = nx(double.parse(delta.clamp(-1.5, -0.5).toStringAsFixed(4)));
          }
        }
      }
    }
    if (dxX != null || dyX != null) {
      // SkParagraph shifts each line by half its first cluster's spacing
      // (whereas Blink adds tracking after drawing ink) and rounds the
      // baseline after leading distribution (whereas Blink floors half
      // leading separately). A paint-only translate matches Blink's glyph
      // placement while keeping standard Flutter Text with zero layout shift.
      text = Call(
        'Transform.translate',
        named: {
          'offset': Call('Offset', pos: [dxX ?? nx(0), dyX ?? nx(0)]),
          'child': text,
        },
        ctorConst: false,
      );
    }
    return text;
  }

  static final _cursiveScript = RegExp(
    r'[\p{Script=Arabic}\p{Script=Hanifi_Rohingya}\p{Script=Mandaic}\p{Script=Mongolian}\p{Script=Nko}\p{Script=Phags_Pa}\p{Script=Syriac}]',
    unicode: true,
  );

  static final _zwsp = String.fromCharCode(0x200B);
  static const _wordJoiner = '\u2060';
  static const _joinedSlashLiteral = r'/${_wordJoiner}';
  static final _breakControlChars = RegExp(r'[\u200B\u2060]+');
  static bool _isBreakControlOnly(String s) => s.isNotEmpty && s.codeUnits.every((c) => c == 0x200B || c == 0x2060);
  static final _slashBeforeLetter = RegExp(r'/(?=[A-Za-z])');
  static final _breakableHyphen = RegExp(r'(?<=[\p{L}\p{N}%])-(?=[\p{L}\p{N}])', unicode: true);
  static final _startsWithLetter = RegExp(r'^[A-Za-z]');

  /// The East Asian characters a line may be broken around with no space
  /// (UAX #14 class ID, and the kana, Hangul and full-width forms next to it):
  /// Han, Hiragana, Katakana, Hangul and CJK punctuation. `word-break:
  /// keep-all` keeps them together (css-text-3 §5.2).
  static final _cjkBreakable = RegExp(
    r'[\u{3000}-\u{30FF}\u{3400}-\u{4DBF}\u{4E00}-\u{9FFF}\u{AC00}-\u{D7AF}\u{F900}-\u{FAFF}\u{FF00}-\u{FFEF}]',
    unicode: true,
  );
  static final _breakOpportunity = RegExp(r'[\s\-/\u200B\u00AD]');
  static const _spanStateStyleProps = {
    'color',
    'text-decoration-line',
    'text-decoration-color',
    'text-decoration-style',
    'text-decoration-thickness',
    'font-weight',
    'font-style',
    'font-size',
    'letter-spacing',
    'text-shadow',
  };

  static Lit _paragraphLiteral(String text) => Lit(
    str(text).replaceAll('/$_wordJoiner', _joinedSlashLiteral).replaceAll(_wordJoiner, r'\u2060'),
    stringValue: text,
  );

  bool _inTightHeightAncestor(Node n) {
    for (var p = n.parent; p != null; p = p.parent) {
      final pd = _display(p);
      if (pd == 'grid' ||
          pd == 'inline-grid' ||
          pd == 'table' ||
          pd == 'table-cell' ||
          ((pd == 'flex' || pd == 'inline-flex') && !(p['flex-direction'] ?? 'row').startsWith('column'))) {
        return true;
      }
      final ph = _bb(p, 'height', horizontal: false);
      if (ph != null && ph.isFixed) return true;
    }
    return false;
  }

  /// Whether [kids] contains any inline chip (`<code>` with padding/border)
  /// or positive horizontal inline margin that `_buildPlainText` would emit
  /// as a `WidgetSpan`.
  bool _hasInlineWidgetSpan(List<Kid> kids, Map<String, String> parentStyle) {
    for (final k in kids) {
      if (k is! Node || _display(k) == 'none' || _isAbs(k)) continue;
      if (k.tag == 'br' || k.tag == 'wbr') continue;
      if (_isInlineChip(k, parentStyle) || _isInlineAtomSpan(k, parentStyle)) return true;
      if ((parseLen(k['margin-left'])?.px ?? 0) > 0 || (parseLen(k['margin-right'])?.px ?? 0) > 0) return true;
      if (_hasInlineWidgetSpan(k.kids, k.text ?? parentStyle)) return true;
    }
    return false;
  }

  bool _hasSingleInFlowKid(Node p) {
    var count = 0;
    for (final k in p.kids) {
      if (k is Node) {
        if (_isAbs(k) || _hidden(k) || (k['float'] ?? 'none') != 'none') continue;
        if (++count > 1) return false;
      } else if ((k as Run).text.trim().isNotEmpty) {
        if (++count > 1) return false;
      }
    }
    return count == 1;
  }

  bool _inFixedHeightBox(Node n) {
    var cur = n;
    for (var depth = 0; depth < 6; depth++) {
      final h = _bb(cur, 'height', horizontal: false);
      if (h != null && h.isPx && h.px <= 240 && !_scrollsOn(cur, 'y')) return true;
      final p = _boxParent(cur);
      if (p == null || identical(p, page.root)) return false;
      if (_alignsBaseline(p)) return false;
      final pd = _display(p);
      final isHorizFlex = (pd == 'flex' || pd == 'inline-flex') && !(p['flex-direction'] ?? 'row').startsWith('column');
      final isSingleRowGrid = (pd == 'grid' || pd == 'inline-grid') &&
          (() {
            final tr = _Grid._plainGridTracks(p['grid-template-columns']);
            if (tr == null || tr.length < 2) return false;
            final flowCount = _inFlow(p).where((k) => k is Node || (k as Run).text.trim().isNotEmpty).length;
            return flowCount <= tr.length;
          })();
      if (isHorizFlex || isSingleRowGrid || pd == 'table-row' || _hasSingleInFlowKid(p)) {
        cur = p;
        continue;
      }
      final ph = _bb(p, 'height', horizontal: false);
      if (ph != null && ph.isPx && ph.px <= 240 && !_scrollsOn(p, 'y')) {
        if (cur['margin-top'] == 'auto' || cur['margin-bottom'] == 'auto') return true;
        if (_columnFlex(p) &&
            const {'center', 'space-between', 'space-around', 'space-evenly'}.contains(p['justify-content'])) {
          final flowCount = _inFlow(p).where((k) => k is Node || (k as Run).text.trim().isNotEmpty).length;
          if (flowCount <= 2) return true;
        }
      }
      return false;
    }
    return false;
  }

  bool _isInlineTextWrapper(Node k) {
    if (_display(k) != 'inline') return false;
    if (_Flow._replacedTags.contains(k.tag) || _Flex._formTags.contains(k.tag) || _Flex._embedTags.contains(k.tag)) {
      return false;
    }
    for (final c in _inFlow(k)) {
      if (c is Node && !_isInlineTextWrapper(c)) return false;
    }
    return true;
  }

  /// Whether [n] sits in a non-wrapping, non-baseline horizontal flex row
  /// alongside another in-flow sibling whose guaranteed minimum height already
  /// exceeds [n]'s Skia-rounded height, so rounding `lh` cannot shift the row's
  /// height or any downstream vertical flow.
  bool _dominatedByRowSibling(Node n, double lh) {
    var cur = n;
    var extraV = (_padding(cur) + _border(cur)).v;
    for (var depth = 0; depth < 3; depth++) {
      final p = _boxParent(cur);
      if (p == null || identical(p, page.root)) return false;
      final pd = _display(p);
      final isHorizNoWrapFlex =
          (pd == 'flex' || pd == 'inline-flex') &&
          !(p['flex-direction'] ?? 'row').startsWith('column') &&
          (p['flex-wrap'] ?? 'nowrap') == 'nowrap';
      if (isHorizNoWrapFlex) {
        if (_alignsBaseline(p) || (cur['align-self'] ?? '') == 'baseline') return false;
        if (p.kids.length > 64) return false;
        final needH = lh.roundToDouble() + 0.5 + extraV + _marginEdges(cur).v;
        for (final k in _inFlow(p)) {
          if (k is! Node || identical(k, cur)) continue;
          final sMarginV = _marginEdges(k).v;
          final kh = _bb(k, 'height', horizontal: false);
          if (kh != null && kh.isPx && kh.px + sMarginV >= needH) return true;
          final kMinH = _bb(k, 'min-height', horizontal: false);
          if (kMinH != null && kMinH.isPx && kMinH.px + sMarginV >= needH) return true;
          if (k.text != null && !_inFlow(k).any((c) => c is Node && !_isInlineTextWrapper(c))) {
            final klh = _lineHeightPx(k.text!);
            if (klh.floorToDouble() + (_padding(k) + _border(k)).v + sMarginV >= needH) return true;
          }
        }
        return false;
      }
      if (!_hasSingleInFlowKid(p) || _scrollsOn(p, 'y')) return false;
      extraV += _marginEdges(cur).v + (_padding(p) + _border(p)).v;
      cur = p;
    }
    return false;
  }

  /// Whether inline-block [k], alone on its line of [n], is one line of text
  /// at every width of the active band.
  bool _fitsOneLine(Node k, Node n) {
    if (options.referenceOnly || _display(k) != 'inline-block' || !_isTextLeaf(k)) return false;
    if (_Flex._formTags.contains(k.tag) && k.tag != 'button') return false;
    bool fits(Node k, double? floor) {
      final w = _mostOuterWidth(k), line = _boxParent(k);
      return w != null && line != null && _fits(w, _lineRoomFloor(line, strict: true, floor: floor));
    }

    return identical(_boxParent(k), n) &&
        fits(k, null) &&
        _everyBand(k).every((at) => at != null && _display(at.$2) == 'inline-block' && fits(at.$2, at.$1));
  }

  /// The text [raw] of leaf [k], or of a [run] in it, on one line, in px at
  /// most; null where it has a line break, a widget in it or a size that
  /// follows the window.
  double? _oneLineWidth(Node k, String raw, {bool run = false}) {
    final t = k.text;
    if (t == null || raw.contains('\n') || _fluidFontSize(k, t) != null) return null;
    if (!run && _hasInlineWidgetSpan(k.kids, t)) return null;
    var widest = 0.0;
    void look(Node x) {
      final line = Map<String, String>.of(x.text ?? t)..['white-space'] = 'nowrap';
      widest = math.max(widest, _widestToken([(raw, line)], const {}, x));
      if (!run) x.kids.whereType<Node>().forEach(look);
    }

    look(k);
    return widest;
  }

  /// The width of [k]'s margin box with every text in it on one line, in px
  /// at most; null where that is not known.
  double? _mostOuterWidth(Node k, [int depth = 0]) {
    if (depth > 4) return null;
    final edges = _marginEdges(k).h;
    if (_bb(k, 'width', horizontal: true) case final w?) return w.isPx ? w.px + edges : null;
    if ((k['width'] ?? 'auto') != 'auto' || (_bb(k, 'min-width', horizontal: true)?.px ?? 0) > 0) return null;
    final frame = edges + (_padding(k) + _border(k)).h;
    if (k.tag == 'svg') {
      final w = _svgAttrSize(k, attrsOnly: true).$1;
      return w == null ? null : w + frame;
    }
    if (_verticalLineWidth(k) case final w?) return w + edges;
    if (_isTextLeaf(k)) {
      final w = _oneLineWidth(k, Emitter._textOf(k).trim());
      return w == null ? null : w + frame;
    }
    final widths = [
      for (final c in _inFlow(k))
        if (c is Node) _mostOuterWidth(c, depth + 1) else if ((c as Run).text.trim().isNotEmpty) null,
    ];
    if (widths.contains(null)) return null;
    if (_isFlexBox(k) && !(k['flex-direction'] ?? 'row').startsWith('column')) {
      return widths.fold<double>(frame + _gap(k['column-gap']) * widths.length, (a, w) => a + w!);
    }
    if (!_columnFlex(k) && !const {'block', 'flow-root', 'list-item'}.contains(_display(k))) return null;
    return frame + widths.fold<double>(0, (a, w) => math.max(a, w!));
  }

  /// Whether the text of item [cur] of the row [p] stays on one line at every
  /// width of the active band: it has no place to break, or the row has room
  /// for all of its items unwrapped.
  bool _oneLineInRow(Kid cur, Node p, Node n, Map<String, String> t) {
    final raw = (cur is Run ? cur.text : Emitter._textOf(n)).trim();
    if (raw.contains('\n')) return false;
    if (const {'nowrap', 'pre'}.contains(t['white-space'] ?? '') || t['text-wrap-mode'] == 'nowrap') return true;
    if (!raw.contains(_breakOpportunity) && !raw.contains(_fallbackGlyph)) return true;
    if (!_isFlexBox(p)) return false;
    var sum = 0.0;
    for (final k in _inFlow(p)) {
      if (k is Run && k.text.trim().isEmpty) continue;
      final w = k is Node ? _mostOuterWidth(k) : _oneLineWidth(p, (k as Run).text.trim(), run: true);
      if (w == null) return false;
      sum += w + _gap(p['column-gap']);
    }
    return _wordFitsLines(p, sum);
  }

  /// The widest stretch of [runs] a line cannot be broken in, in px: a word
  /// carried over run boundaries and U+200B, and a `nowrap` run whole.
  double _widestToken(List<(String, Map<String, String>)> runs, Map<Map<String, String>, Node> styleNodes, Node n) {
    var widest = 0.0, open = 0.0;
    for (final (s, style) in runs) {
      final nowrap =
          const {'nowrap', 'pre'}.contains(style['white-space'] ?? '') || style['text-wrap-mode'] == 'nowrap';
      // An underscore stands for a space no line breaks at, which no face
      // draws wider, and two Ms for a glyph that may come from another face.
      final text = s
          .replaceAll(_breakControlChars, '')
          .replaceAll(_fallbackGlyph, 'MM')
          .replaceAll(nowrap ? RegExp(r'\s') : '\xA0', '_');
      for (final (i, piece) in text.split(RegExp(r'\s+')).indexed) {
        if (i > 0) open = 0;
        if (piece.isEmpty) continue;
        open += _longestWord(piece, style, ignoreBreakAnywhere: true, node: styleNodes[style] ?? n);
        widest = math.max(widest, open);
      }
    }
    return widest;
  }

  static final _fallbackGlyph = RegExp(r'[\u{1100}-\u{1FFF}\u{2070}-\u{10FFFF}]', unicode: true);

  /// Whether a word [w] px wide fits [n]'s lines at every width of the active
  /// band, with room for kerning and hinting. False where no floor is known.
  bool _wordFitsLines(Node n, double w) {
    if (options.referenceOnly) return false;
    return _fits(w, _lineRoomFloor(n));
  }

  /// The width inside [n] of the grid column of a stated width it stands in,
  /// which takes none from its words (css-grid-1 12.4); null in no such column,
  /// or where a box between them states a width of its own.
  double? _statedColumnRoom(Node n) {
    var frame = (_padding(n) + _border(n)).h;
    for (var c = n; ;) {
      final p = _boxParent(c);
      if (p == null || _isAbs(c)) return null;
      if (_bb(c, 'width', horizontal: true) case final w? when !w.isAuto && !_isFullWidthShare(c)) return null;
      frame += _marginEdges(c).h;
      final d = _display(p);
      if (d == 'grid' || d == 'inline-grid') {
        final tracks = _Grid._plainGridTracks(p['grid-template-columns'], allowSingle: true);
        if (tracks == null || _Grid._spanOf(c, tracks.length) != 1) return null;
        final at = _gridCellColStart(p, c, tracks.length);
        return at != null && tracks[at].kind == 'px' ? tracks[at].val - frame : null;
      }
      if (d != 'block' && d != 'flow-root' && !_columnFlex(p)) return null;
      frame += (_padding(p) + _border(p)).h;
      c = p;
    }
  }

  /// The least width a line of [n] has in the `table-layout: fixed` cell it is
  /// in (CSS 2.1 §17.5.2.1): the column's share of the table, whatever the
  /// words in it, less the padding and borders round [n]; null in no such cell,
  /// or where a box between them states a width of its own.
  double? _fixedCellRoom(Node n) {
    var frame = (_padding(n) + _border(n)).h;
    Node cell = n;
    while (_display(cell) != 'table-cell') {
      final up = cell.parent;
      if (up == null || _isAbs(cell)) return null;
      if (_bb(cell, 'width', horizontal: true) case final w? when !w.isAuto && !_isFullWidthShare(cell)) return null;
      final d = _display(up);
      if (d != 'table-cell' && !const {'block', 'flow-root', 'list-item'}.contains(d) && !_columnFlex(up)) return null;
      frame += _marginEdges(cell).h + (_padding(up) + _border(up)).h;
      cell = up;
    }
    Node? table = cell.parent;
    while (table != null && _display(table).startsWith('table-')) {
      table = table.parent;
    }
    if (table == null || table['table-layout'] != 'fixed') return null;
    final tw = _bb(table, 'width', horizontal: true);
    if (tw == null || tw.isAuto || tw.viewport) return null;
    final rows = <Node>[], cols = <Node>[];
    void walk(Node x) {
      for (final k in x.elementKids) {
        switch (_display(k)) {
          case 'table-row':
            rows.add(k);
          case 'table-column':
            cols.add(k);
          case 'table-column-group' || 'table-header-group' || 'table-row-group' || 'table-footer-group':
            walk(k);
        }
      }
    }

    walk(table);
    int span(Node td, String side) => math.max(1, int.tryParse(td.attrs[side] ?? '') ?? 1);
    List<Node> cellsOf(Node tr) => [
      for (final td in tr.elementKids)
        if (_display(td) == 'table-cell') td,
    ];
    // A cell held over from the row above moves the ones after it.
    if (rows.isEmpty || rows.any((tr) => cellsOf(tr).any((td) => span(td, 'rowspan') > 1))) return null;
    // Each column's own width (px, share): its `col`'s, or its cell's in the
    // first row.
    final widths = <(double, double)?>[];
    for (final td in cellsOf(rows.first)) {
      final many = span(td, 'colspan'), w = _bb(td, 'width', horizontal: true);
      final box = w == null || !w.isPx || _borderBox(td) ? 0.0 : (_padding(td) + _border(td)).h;
      for (var i = 0; i < many; i++) {
        final own = widths.length < cols.length ? _bb(cols[widths.length], 'width', horizontal: true) : null;
        widths.add(
          own != null && !own.isAuto
              ? (own.px, own.share ?? 0)
              : w == null || w.isAuto || w.viewport
              ? null
              : ((w.px + box) / many, (w.share ?? 0) / many),
        );
      }
    }
    var at = 0;
    for (final td in cellsOf(cell.parent!)) {
      if (identical(td, cell)) break;
      at += span(td, 'colspan');
    }
    final many = span(cell, 'colspan');
    if (at + many > widths.length) return null;
    final room = tw.isPx ? tw.px : _ancestorRoomW(table, allowRootFloor: true, bandFloor: true, least: true);
    if (room == null) return null;
    final least = _bb(table, 'min-width', horizontal: true);
    final all = [
      tw.isPx ? tw.px : room * (tw.share ?? 1) + tw.px,
      if (least != null && least.isPx) least.px,
      widths.nonNulls.fold<double>(0, (a, w) => a + w.$1),
    ].reduce(math.max);
    double of((double, double) w) => w.$1 + w.$2 * all;
    final taken = widths.nonNulls.fold<double>(0, (a, w) => a + of(w));
    final free = widths.where((w) => w == null).length;
    var wide = 0.0;
    for (final w in widths.skip(at).take(many)) {
      wide += w == null
          ? math.max(0.0, all - taken) / free
          : of(w) * (free == 0 && taken > 0 ? math.max(1.0, all / taken) : 1);
    }
    return wide - frame;
  }

  /// Whether a word is wider than its [_fixedCellRoom] in a cell written like
  /// the one [n] is in: one of its column, or for a heading of its row. All of
  /// them then keep their words the same way, and stay one widget.
  bool _likeCellOutgrown(Node n) {
    final path = <int>[];
    var cell = n;
    while (_display(cell) != 'table-cell') {
      path.insert(0, cell.parent!.elementKids.toList().indexOf(cell));
      cell = cell.parent!;
    }
    final row = cell.parent!, at = row.elementKids.toList().indexOf(cell);
    var table = row;
    while (table.parent != null && _display(table) != 'table') {
      table = table.parent!;
    }
    Node? leaf(Node from) {
      Node? to = from;
      for (final i in path) {
        to = to!.elementKids.elementAtOrNull(i);
        if (to == null) return null;
      }
      return to!.tag == n.tag && _isTextLeaf(to) ? to : null;
    }

    bool outgrown(Node like) {
      final x = like.tag == cell.tag ? leaf(like) : null, t = x?.text;
      if (x == null || t == null) return false;
      final said = Emitter._textOf(x).trim();
      final word = _longestWord(t['text-transform'] == 'uppercase' ? said.toUpperCase() : said, t, node: x);
      final room = _fixedCellRoom(x);
      return room != null && word > room - 2;
    }

    if (cell.tag == 'th') return row.elementKids.any(outgrown);
    Iterable<Node> rows(Node x) =>
        x.elementKids.expand((k) => _display(k) == 'table-row' ? [k] : _display(k).startsWith('table-') ? rows(k) : const []);
    return rows(table).any((r) => r.elementKids.elementAtOrNull(at) is Node && outgrown(r.elementKids.elementAt(at)));
  }

  bool _fits(double w, double? room) => room != null && w * 1.04 + 1 <= room;

  /// [_wordFitsLines] in every band, whatever else is in the tracks: all the
  /// bands then write one text.
  bool _wordFitsEveryBand(Node n, double w) {
    if (options.referenceOnly || !_fits(w, _lineRoomFloor(n, strict: true))) return false;
    // The box a control's value is written in is the control's content box.
    if (n.id == null && n.parent?.tag == 'textarea' && (_padding(n) + _border(n) + _marginEdges(n)).h == 0) {
      return _wordFitsEveryBand(n.parent!, w);
    }
    final size = px(n.text?['font-size']);
    if (size == null || size <= 0) return false;
    const faces = ['font-family', 'font-weight', 'font-style', 'letter-spacing', 'text-transform', 'white-space'];
    bool restyled(Node k) => k.ranges.any((r) => r.text != null) || k.elementKids.any(restyled);
    if (n.elementKids.any(restyled)) return false;
    return _everyBand(n).every((at) {
      final t = at?.$2.text, other = px(t?['font-size']);
      if (at == null || other == null || faces.any((p) => t![p] != n.text![p])) return false;
      return _fits(w * math.max(1, other / size), _lineRoomFloor(at.$2, strict: true, floor: at.$1));
    });
  }

  /// [n] as it is in each band of the page, with the least width of the band
  /// from 320px up; a null where it cannot be found there.
  Iterable<(double, Node)?> _everyBand(Node n) {
    if (page.bands.isEmpty) return const [];
    final origin = n.id == null ? null : _origin[n.id];
    if (origin == null) return const [null];
    var root = origin;
    while (root.parent != null) {
      root = root.parent!;
    }
    final bands = _bandNodes[root] ??= [
      for (final (i, from) in page.bands.indexed)
        if (i + 1 == page.bands.length || page.bands[i + 1] > 320)
          (math.max(320.0, from.toDouble()), _byId(_bandRoot(root.atWidth(math.max(320, from), null)))),
    ];
    return bands.map((b) => b.$2[n.id] == null ? null : (b.$1, b.$2[n.id]!));
  }

  static final _bandNodes = Expando<List<(double, Map<String, Node>)>>();
  static final _bandRoots = Expando<bool>();

  static Node _bandRoot(Node root) {
    _bandRoots[root] = true;
    return root;
  }

  /// Whether [p] is the root of the page, here or in another band of it.
  bool _isRoot(Node p) => identical(p, page.root) || (_bandRoots[p] ?? false);

  Map<String, Node> _byId(Node root) {
    final out = <String, Node>{};
    void add(Node x) {
      if (x.id != null) out[x.id!] = x;
      x.elementKids.forEach(add);
    }

    add(root);
    return out;
  }

  /// The least width [n]'s lines have over the active band, or from a window
  /// [floor] px wide up: [n]'s content box, followed down from the viewport
  /// through boxes sized by their container alone (block flow, flex columns,
  /// and grid tracks in px, shares and `fr`). Null where a sibling's content,
  /// shrink-to-fit sizing or an unresolved length has a say.
  ///
  /// An `fr` track with an automatic minimum is never under its items' own
  /// words, so its share is the floor for them; with [strict] it has to be the
  /// track's width whatever is in it.
  double? _lineRoomFloor(Node n, {bool strict = false, double? floor}) {
    if (_recordBoxes != null) _BoxCache._ancestors(n, _recordBoxes!.bandSensitive);
    double? sides(Node b, String prop) {
      var sum = 0.0;
      for (final side in const ['left', 'right']) {
        final raw = b['$prop-$side'];
        if (raw == null) continue;
        final l = parseLen(raw);
        if (l == null || !(l.isPx || l.isAuto)) return null;
        if (l.isPx) sum += l.px;
      }
      return sum;
    }

    double? content(Node b) {
      if (sides(b, 'padding') == null) return null;
      final frame = (_padding(b) + _border(b)).h;
      final p = _boxParent(b);
      if (p == null) {
        final width = page.width.round();
        var least = floor ?? math.min(page.width, 320.0);
        if (floor == null) {
          for (final s in page.bands) {
            if (s <= width && s > least) least = s.toDouble();
          }
        }
        return math.max(0, least - frame);
      }
      if (_isAbs(b) || (b['float'] ?? 'none') != 'none') return null;
      // A flex or grid item is a block whatever its `display` says.
      if (!const {'flex', 'grid'}.contains(_display(p)) &&
          !const {'block', 'flow-root', 'list-item', 'flex', 'grid'}.contains(_display(b))) {
        return null;
      }
      final slot = _slotFloor(b, p, content, strict: strict);
      final margins = sides(b, 'margin');
      if (slot == null || margins == null) return null;
      double? of(Len l) => l.keyword != null || l.viewport ? null : (l.share ?? 0) * slot + l.px;
      double outer;
      if ((b['width'] ?? 'auto') == 'auto') {
        outer = slot - math.max(0, margins);
      } else if (_bbBounded(b, 'width', horizontal: true) case final w?) {
        final v = of(w.preferred);
        final lo = w.min == null ? 0.0 : of(w.min!);
        final hi = w.max == null ? double.infinity : of(w.max!);
        if (v == null || lo == null || hi == null) return null;
        outer = math.max(lo, math.min(v, hi));
      } else {
        final w = _bb(b, 'width', horizontal: true);
        final v = w == null ? null : of(w);
        if (v == null) return null;
        outer = v;
      }
      if ((b['max-width'] ?? 'none') != 'none') {
        final m = _bb(b, 'max-width', horizontal: true);
        final v = m == null ? null : of(m);
        if (v == null) return null;
        outer = math.min(outer, v);
      }
      return math.max(0, outer - frame);
    }

    return content(n);
  }

  /// The least width of the slot [p] lays [b] out in: [p]'s content box, or
  /// [b]'s tracks of a grid's ([_lineRoomFloor]).
  double? _slotFloor(Node b, Node p, double? Function(Node) content, {required bool strict}) {
    final d = _display(p);
    if (d == 'block' || d == 'flow-root' || d == 'list-item') return content(p);
    if (d == 'flex') {
      final wraps = (p['flex-wrap'] ?? 'nowrap') != 'nowrap';
      if (_columnFlex(p)) return wraps ? null : content(p);
      // A row that wraps starts a line before it narrows an item of its
      // content's width.
      final bare = const ['width', 'flex-basis'].every((s) => (b[s] ?? 'auto') == 'auto');
      return wraps && bare && !(p['flex-direction'] ?? 'row').startsWith('column') ? content(p) : null;
    }
    if (d != 'grid') return null;
    final raw = (p['grid-template-columns'] ?? 'none').trim();
    if (raw == 'none' || raw == 'auto') {
      return (p['grid-auto-flow'] ?? 'row').startsWith('column') ? null : content(p);
    }
    final tracks = _tracksOf(raw);
    if (tracks == null || tracks.any((t) => t.kind == 'auto')) return null;
    final gapRaw = p['column-gap'] ?? 'normal';
    final gapLen = gapRaw == 'normal' ? const Len(0) : parseLen(gapRaw);
    final span = _gridColumns(b, p, tracks.length);
    if (gapLen == null || !gapLen.isPx || span == null) return null;
    final gap = gapLen.px;
    final room = content(p);
    if (room == null) return null;
    // The automatic minimum of an fr track is its widest item's.
    bool freeMin(Kid k) {
      if (k is! Node || (k['width'] ?? 'auto') != 'auto') return false;
      final least = k['min-width'] ?? 'auto';
      return least == 'auto' ? _clips(k) : (parseLen(least)?.isZero ?? false);
    }

    if (tracks.any((t) => t.kind == 'fr' && !t.minZero) &&
        !_inFlow(p).where((k) => k is Node || (k as Run).text.trim().isNotEmpty).every(freeMin) &&
        (strict || freeMin(b))) {
      return null;
    }
    double of(({String kind, double val, bool minZero}) t) => t.kind == '%' ? t.val * room : t.val;
    final fr = tracks.fold<double>(0, (a, t) => t.kind == 'fr' ? a + t.val : a);
    final fixed = tracks.fold<double>(gap * (tracks.length - 1), (a, t) => t.kind == 'fr' ? a : a + of(t));
    final perFr = math.max(0.0, room - fixed) / math.max(1.0, fr);
    final sizes = [for (final t in tracks) t.kind == 'fr' ? perFr * t.val : of(t)];
    final (start, count) = span;
    double at(int s) => sizes.skip(s).take(count).fold(gap * (count - 1), (a, w) => a + w);
    if (start != null) return at(start);
    return [for (var s = 0; s + count <= sizes.length; s++) at(s)].reduce(math.min);
  }

  /// The least width [n]'s lines have where it is in an item of a line across
  /// the page that may be narrower than what is in it (`min-width: 0`,
  /// css-flexbox-1 4.5): what the others on the line leave it. Null in no such
  /// item, or where that is not known.
  double? _squeezedRoom(Node n) {
    var frame = (_padding(n) + _border(n)).h;
    for (var c = n; ;) {
      final p = _boxParent(c);
      if (p == null || _isAbs(c) || c['text-overflow'] == 'ellipsis') return null;
      if (_bb(c, 'width', horizontal: true) case final w? when !w.isAuto && !_isFullWidthShare(c)) return null;
      frame += _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
      if (_isFlexBox(p) && !_columnFlex(p)) {
        final room = _leastZero(c, row: true) ? _lineRoomFloor(p) ?? _squeezedRoom(p) : null;
        final slot = room == null ? null : _slotOnLine(c, p, room);
        return slot == null ? null : math.max(0, slot - frame);
      }
      if (!const {'block', 'flow-root', 'list-item'}.contains(_display(p)) && !_columnFlex(p)) return null;
      frame += (_padding(p) + _border(p)).h;
      c = p;
    }
  }

  /// The width of the item [c] of the line [p] of [room] px, with its margins
  /// (css-flexbox-1 9.3, 9.7). Null where one beside it is of no known width.
  double? _slotOnLine(Node c, Node p, double room) {
    final items = _lineItems(p), gap = _gap(p['column-gap']);
    double margins(Node k) => _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
    double? base(Kid k) {
      if (k is! Node) return _asksFor(k, p);
      if (_basisZero(k)) return _sidesOf(k);
      for (final prop in const ['flex-basis', 'width']) {
        final l = _bb(k, prop, horizontal: true);
        if (l == null || l.isAuto) continue;
        return l.keyword != null || l.viewport ? null : l.px + (l.share ?? 0) * room + margins(k);
      }
      return _asksFor(k, p);
    }

    double factor(Kid k, String prop, double none) => k is Node ? _num(k[prop]) ?? none : none;
    final from = [for (final k in items) base(k)];
    if (from.contains(null)) return null;
    final least = [
      for (final (i, k) in items.indexed)
        k is Node && _leastZero(k, row: true)
            ? _sidesOf(k)
            : factor(k, 'flex-shrink', 1) == 0
            ? from[i]!
            : math.min(from[i]!, k is Node ? (_leastWidth(k, measured: true) ?? from[i]! - margins(k)) + margins(k) : from[i]!),
    ];
    // The items of its own line, where they go on more than one.
    var at = [for (var i = 0; i < items.length; i++) i];
    if ((p['flex-wrap'] ?? 'nowrap') != 'nowrap') {
      final lines = <List<int>>[];
      var used = 0.0;
      for (final i in at) {
        final wide = math.max(from[i]!, least[i]);
        if (lines.isEmpty || used + gap + wide > room) {
          lines.add([i]);
          used = wide;
        } else {
          lines.last.add(i);
          used += gap + wide;
        }
      }
      at = lines.firstWhere((l) => l.any((i) => identical(items[i], c)), orElse: () => const []);
    }
    if (!at.any((i) => identical(items[i], c))) return null;
    final widths = _RowFit._settledWidths(
      [for (final i in at) from[i]!],
      [for (final i in at) least[i]],
      room - gap * (at.length - 1),
      grow: [for (final i in at) factor(items[i], 'flex-grow', 0)],
      shrink: [for (final i in at) factor(items[i], 'flex-shrink', 1)],
      frames: [for (final i in at) items[i] is Node ? _sidesOf(items[i] as Node) : 0],
    );
    return widths[at.indexWhere((i) => identical(items[i], c))];
  }

  /// [_Grid._plainGridTracks] with shares of the grid's width as `%` tracks.
  List<({String kind, double val, bool minZero})>? _tracksOf(String raw) {
    final out = <({String kind, double val, bool minZero})>[];
    for (final s in splitSpaces(raw.trim())) {
      final l = parseLen(s);
      if (l?.share case final share? when l!.px == 0 && !l.viewport) {
        out.add((kind: '%', val: share, minZero: false));
      } else if (_Grid._plainGridTracks(s, allowSingle: true) case final tracks?) {
        out.addAll(tracks);
      } else {
        return null;
      }
    }
    return out.isEmpty ? null : out;
  }

  /// The first of [cols] columns grid item [b] of [p] is in, null where
  /// auto-placement decides it, and how many it spans.
  (int?, int)? _gridColumns(Node b, Node p, int cols) {
    int? spanOf(String v) => v.startsWith('span ') ? int.tryParse(v.substring(5).trim()) : null;
    final s = (b['grid-column-start'] ?? 'auto').trim(), e = (b['grid-column-end'] ?? 'auto').trim();
    final si = int.tryParse(s), ei = int.tryParse(e);
    bool unread(String v, int? line) => v != 'auto' && line == null && spanOf(v) == null;
    if (unread(s, si) || unread(e, ei)) return null;
    final spans = spanOf(s) ?? spanOf(e) ?? 1;
    if (si != null) {
      final end = ei == null ? si + spans : (ei < 0 ? cols + 2 + ei : ei);
      return si < 1 || end <= si || end > cols + 1 ? null : (si - 1, end - si);
    }
    if (ei != null || spans < 1 || spans > cols) return null;
    // Plain cells fill the columns in turn.
    if (s == 'auto' && e == 'auto' && (p['grid-auto-flow'] ?? 'row').trim() == 'row') {
      final items = _inFlow(p).where((k) => k is Node || (k as Run).text.trim().isNotEmpty).toList();
      const sides = ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end'];
      if (items.every((k) => k is! Node || sides.every((side) => (k[side] ?? 'auto') == 'auto'))) {
        final at = items.indexWhere((k) => identical(k, b));
        if (at >= 0) return (at % cols, 1);
      }
    }
    return (null, spans);
  }

  /// Whether [p]'s items stand in one row in every state and band: a flex row
  /// that does not wrap, or a grid with a column for each.
  bool _oneRow(Node p) {
    final items = _inFlow(p).where((k) => k is Node || (k as Run).text.trim().isNotEmpty);
    if (items.length > 64) return false;
    bool row(Map<String, String> s) {
      final d = s['display'];
      if (d == 'flex' || d == 'inline-flex') {
        return !(s['flex-direction'] ?? 'row').startsWith('column') && (s['flex-wrap'] ?? 'nowrap') == 'nowrap';
      }
      return d == 'grid' &&
          (s['grid-auto-flow'] ?? 'row') == 'row' &&
          const {'none', 'auto'}.contains(s['grid-template-rows'] ?? 'none') &&
          (_tracksOf(s['grid-template-columns'] ?? 'none')?.length ?? 0) >= items.length;
    }

    if (!_everyStyle(p).where((s) => s['display'] != 'none').every(row)) return false;
    if (_display(p) != 'grid') return true;
    const sides = ['grid-column-start', 'grid-column-end', 'grid-row-start', 'grid-row-end'];
    return items.every(
      (k) => k is! Node || _everyStyle(k).every((s) => sides.every((x) => (s[x] ?? 'auto') == 'auto')),
    );
  }

  /// Whether [k] is on the page in every state and band.
  bool _alwaysShown(Node k) => !_everyStyle(k).any((s) => s['display'] == 'none');

  /// Whether [k] holds text and inline wrappers of text alone.
  bool _isTextLeaf(Node k) => k.text != null && !_inFlow(k).any((c) => c is Node && !_isInlineTextWrapper(c));

  /// A height [k]'s margin box never comes under, whatever its text's lines
  /// are rounded to; 0 where nothing is known.
  double _leastOuterHeight(Node k, [int depth = 0]) {
    if (depth > 4 || !_alwaysShown(k) || _bb(k, 'max-height', horizontal: false) != null) return 0;
    final margins = _marginEdges(k).v, frame = (_padding(k) + _border(k)).v;
    if (_bb(k, 'height', horizontal: false) case final h?) return h.isPx ? h.px + margins : 0;
    var inner = 0.0;
    if (k.tag == 'svg') {
      // One resized by its width is as high as its ratio makes it.
      final resized = (k['width'] ?? 'auto') != 'auto' || (k['max-width'] ?? 'none') != 'none';
      inner = resized ? 0 : _svgAttrSize(k, attrsOnly: true).$2 ?? 0;
    } else if (_Flow._replacedTags.contains(k.tag) ||
        _Flex._formTags.contains(k.tag) ||
        _Flex._embedTags.contains(k.tag)) {
      return 0;
    } else if (_isTextLeaf(k)) {
      if (Emitter._textOf(k).trim().isNotEmpty) inner = _lineHeightPx(k.text!).floorToDouble();
    } else {
      final kids = _inFlow(k);
      final heights = [for (final c in kids) c is Node ? _leastOuterHeight(c, depth + 1) : 0.0];
      if (_columnFlex(k)) {
        inner = heights.fold(0, (a, h) => a + h);
      } else if (_oneRow(k)) {
        inner = heights.fold(0, math.max);
      } else if (const {'block', 'flow-root', 'list-item'}.contains(_display(k))) {
        // Margins between blocks collapse: count none of them.
        for (final (i, c) in kids.indexed) {
          if (c is Node && heights[i] > 0) inner += heights[i] - math.max(0.0, _marginEdges(c).v);
        }
      }
    }
    final least = _bb(k, 'min-height', horizontal: false);
    return math.max(inner + frame, least != null && least.isPx ? least.px : 0.0) + margins;
  }

  /// Items of one row that a list may have made: alike but for their text.
  bool _rowTwins(Kid a, Kid b) {
    if (a is! Node || b is! Node) return false;
    String shape(Node k) => [k.tag, k.attrs['class'] ?? '', for (final c in k.kids) c is Node ? c.tag : ''].join('/');
    return shape(a) == shape(b) && _alwaysShown(a) == _alwaysShown(b);
  }

  /// The margin-box height of row item [k] where all it holds is one text,
  /// at one line of its CSS height; null for any other item.
  double? _lineOuterHeight(Kid k, Node row) {
    if (k is Run) {
      final t = row.text;
      return k.text.trim().isEmpty || t == null || _fluidFontSize(row, t) != null ? null : _lineHeightPx(t);
    }
    var c = k as Node;
    var outer = 0.0;
    for (var depth = 0; depth < 4; depth++) {
      if (!_alwaysShown(c)) return null;
      if (_bb(c, 'height', horizontal: false) != null || _bb(c, 'max-height', horizontal: false) != null) return null;
      outer += (_marginEdges(c) + _padding(c) + _border(c)).v;
      if (_isTextLeaf(c)) {
        final t = c.text!;
        if (_fluidFontSize(c, t) != null || _hasInlineWidgetSpan(c.kids, t)) return null;
        return Emitter._textOf(c).trim().isEmpty ? null : outer + _lineHeightPx(t);
      }
      final only = [
        for (final x in _inFlow(c))
          if (x is Node || (x as Run).text.trim().isNotEmpty) x,
      ];
      if (only.length != 1 || only.single is! Node) return null;
      c = only.single as Node;
    }
    return null;
  }

  /// Whether the row around [n] is as tall without [n]'s one line of [lh] px,
  /// so that line can be set at the whole pixel under its height: another
  /// item is never shorter, or is a line at least as tall that keeps its own
  /// `LineBox`. Of equal lines the first keeps it, and one outside a list
  /// before one of a list, whose items are to stay alike. [item] is a run that
  /// is itself an item of the row [n].
  bool _rowHoldsLine(Node n, double lh, {Kid? item}) {
    // A vertical line's height is its box's width.
    if (_textTurns(n, item == null ? null : [item]) != null) return false;
    Kid cur = item ?? n;
    var outer = item == null ? lh + (_padding(n) + _border(n)).v : lh;
    for (var depth = 0; depth < 3; depth++) {
      final p = cur is Node ? _boxParent(cur) : n;
      if (p == null || identical(p, page.root)) return false;
      if (cur is Node) outer += _marginEdges(cur).v;
      if (_oneRow(p)) {
        final items = _inFlow(p);
        if (_alignsBaseline(p) || !items.any((k) => identical(k, cur))) return false;
        if (_recordBoxes != null) _BoxCache._ancestors(n, _recordBoxes!.bandSensitive);
        if (!_oneLineInRow(cur, p, n, n.text ?? _inheritedText(n))) return false;
        if (_bb(p, 'height', horizontal: false)?.isPx ?? false) return true;
        if (items.any((k) => k is Node && !identical(k, cur) && _leastOuterHeight(k) >= outer)) return true;
        final lines = [
          for (final k in items)
            if (_lineOuterHeight(k, p) case final h?) (k, h),
        ];
        final tallest = lines.fold<double>(0, (a, l) => math.max(a, l.$2));
        if (tallest < outer - 0.01) return false;
        final holders = [
          for (final (k, h) in lines)
            if (h >= tallest - 0.01) k,
        ];
        bool listed(Kid k) => items.any((o) => !identical(o, k) && _rowTwins(o, k));
        final holder = holders.where((k) => !listed(k)).firstOrNull ?? holders.first;
        return !identical(holder, cur) && !_rowTwins(holder, cur);
      }
      if (!_hasSingleInFlowKid(p) || _scrollsOn(p, 'y')) return false;
      outer += (_padding(p) + _border(p)).v;
      cur = p;
    }
    return false;
  }

  /// Whether the text [raw] of leaf [x] may take a second line at some width
  /// of the active band.
  bool _leafMayWrap(Node x, Map<String, String> t, String raw) {
    final ws = t['white-space'] ?? x['white-space'] ?? 'normal';
    final wraps = ws != 'nowrap' && ws != 'pre' && t['text-wrap-mode'] != 'nowrap';
    final estW = raw.length * (px(t['font-size']) ?? 16.0) * 0.55;
    final boxW = _bb(x, 'width', horizontal: true);
    final ancW = (boxW != null && boxW.isPx) ? boxW.px : _ancestorRoomW(x, allowRootFloor: true, bandFloor: true);
    final availW = math.max(90.0, (ancW ?? 320.0) - (_padding(x) + _border(x)).h);
    return raw.contains('\n') || (wraps && estW > availW * 0.78 && !_hasLineToItself(x));
  }

  int _gridColSpan(Node k, int cols) {
    final gc = k['grid-column'] ?? '';
    final m = RegExp(r'span\s+(\d+)').firstMatch(gc);
    if (m != null) {
      final s = int.tryParse(m[1]!);
      if (s != null && s >= 1) return math.min(s, cols);
    }
    final slash = RegExp(r'^(\d+)\s*/\s*(\d+)$').firstMatch(gc.trim());
    if (slash != null) {
      final a = int.tryParse(slash[1]!);
      final b = int.tryParse(slash[2]!);
      if (a != null && b != null && b > a) return math.min(b - a, cols);
    }
    return 1;
  }

  double _leafSingleLineFracDrift(Node x, {required bool wantUp}) {
    final t = x.text;
    if (t == null) return 0.0;
    final lh = _lineHeightPx(t);
    final lhRound = lh.roundToDouble();
    final drift = wantUp ? (lhRound - lh) : (lh - lhRound);
    if (drift < 0.25) return 0.0;
    if (_fluidFontSize(x, t) != null) return 0.0;
    final raw = Emitter._textOf(x);
    if (raw.trim().isEmpty) return 0.0;
    // Multi-line text already emits LineBox via mayWrapMultiLine, so only count
    // single-line leaves that would otherwise drop LineBox and drift vertically.
    if (_leafMayWrap(x, t, raw)) return 0.0;
    if (_inFixedHeightBox(x) || _dominatedByRowSibling(x, lh)) return 0.0;
    return drift;
  }

  double _runFracDrift(Node parent, Run r, {required bool wantUp}) {
    if (r.text.trim().isEmpty) return 0.0;
    final t = parent.text;
    if (t == null) return 0.0;
    final lh = _lineHeightPx(t);
    final lhRound = lh.roundToDouble();
    final drift = wantUp ? (lhRound - lh) : (lh - lhRound);
    if (drift < 0.25 || _fluidFontSize(parent, t) != null) return 0.0;
    return drift;
  }

  double _sumKidsVertFracDrift(Node x, List<Kid> inFlow, {required bool wantUp}) {
    var sum = 0.0;
    var sawAnonRun = false;
    for (final k in inFlow) {
      if (k is Node) {
        sum += _vertFracDrift(k, wantUp: wantUp);
      } else if (!sawAnonRun && (k as Run).text.trim().isNotEmpty) {
        sawAnonRun = true;
        sum += _runFracDrift(x, k, wantUp: wantUp);
      }
      if (sum >= 0.75) return sum;
    }
    return sum;
  }

  /// Worst-case cumulative vertical Skia integer line-height rounding drift
  /// (capped/short-circuited at 0.75px) in direction [wantUp] across
  /// single-line fractional-height leaves in [x].
  double _vertFracDrift(Node x, {required bool wantUp, bool isScopeRoot = false}) {
    final cache = isScopeRoot
        ? (wantUp ? _vertFracScopeUpCache : _vertFracScopeDownCache)
        : (wantUp ? _vertFracUpCache : _vertFracDownCache);
    if (cache[x] case final cached?) return cached;
    if (isScopeRoot) {
      final ref = _vertFracRef;
      if (ref != null && !(_vertFracPatched?.contains(x) ?? false)) {
        return cache[x] = ref._vertFracDrift(x, wantUp: wantUp, isScopeRoot: true);
      }
    } else {
      if (_isAbs(x) || _hidden(x)) return cache[x] = 0.0;
      final h = _bb(x, 'height', horizontal: false);
      if (h != null && h.isPx && h.px <= 240 && !_scrollsOn(x, 'y')) {
        return cache[x] = 0.0;
      }
    }

    final inFlow = _inFlow(x);
    final hasBoxKid = inFlow.any((k) => k is Node && !_isInlineTextWrapper(k));
    final double res;
    if (!hasBoxKid) {
      res = _leafSingleLineFracDrift(x, wantUp: wantUp);
    } else {
      final d = _display(x);
      final isHorizNoWrapFlex =
          (d == 'flex' || d == 'inline-flex') &&
          !(x['flex-direction'] ?? 'row').startsWith('column') &&
          (x['flex-wrap'] ?? 'nowrap') == 'nowrap';
      if (isHorizNoWrapFlex || d == 'table-row') {
        var best = 0.0;
        for (final k in inFlow) {
          final kd = k is Node ? _vertFracDrift(k, wantUp: wantUp) : _runFracDrift(x, k as Run, wantUp: wantUp);
          if (kd > best) best = kd;
          if (best >= 0.75) break;
        }
        res = best;
      } else if (d == 'grid' || d == 'inline-grid') {
        final cols = _Grid._plainGridTracks(x['grid-template-columns'])?.length ?? 1;
        if (cols >= 2) {
          var sum = 0.0;
          var rowBest = 0.0;
          var colPos = 0;
          for (final k in inFlow) {
            final span = k is Node ? _gridColSpan(k, cols) : 1;
            if (colPos > 0 && colPos + span > cols) {
              sum += rowBest;
              if (sum >= 0.75) break;
              rowBest = 0.0;
              colPos = 0;
            }
            final kd = k is Node ? _vertFracDrift(k, wantUp: wantUp) : _runFracDrift(x, k as Run, wantUp: wantUp);
            if (kd > rowBest) rowBest = kd;
            colPos += span;
            if (colPos >= cols) {
              sum += rowBest;
              if (sum >= 0.75) break;
              rowBest = 0.0;
              colPos = 0;
            }
          }
          if (sum < 0.75) sum += rowBest;
          res = sum;
        } else {
          res = _sumKidsVertFracDrift(x, inFlow, wantUp: wantUp);
        }
      } else {
        res = _sumKidsVertFracDrift(x, inFlow, wantUp: wantUp);
      }
    }

    return cache[x] = res;
  }

  /// Whether single-line fractional-height text [n] can participate in
  /// cumulative vertical drift (>= 0.75px) within its enclosing vertical flow
  /// scope, and therefore needs `LineBox` to preserve exact CSS line height.
  bool _singleLineNeedsOffGrid(Node n, double lh) {
    if (_inFixedHeightBox(n) || _dominatedByRowSibling(n, lh)) return false;
    var scopeRoot = page.root;
    for (var p = n.parent; p != null && !identical(p, page.root); p = p.parent) {
      if (_isAbs(p)) {
        scopeRoot = p;
        break;
      }
      final h = _bb(p, 'height', horizontal: false);
      if (h != null && h.isPx && !_scrollsOn(p, 'y')) {
        scopeRoot = p;
        break;
      }
    }
    return _vertFracDrift(scopeRoot, wantUp: lh.roundToDouble() > lh, isScopeRoot: true) >= 0.75;
  }

  /// Whether [n] sits in an `align-items: baseline` flex/grid row where a
  /// sibling already uses a Blink-computed baseline (e.g. fractional `LineBox`
  /// or `_cssBaselineOffset != 0`). Mixing one Blink-baseline item with one
  /// Skia-baseline item inside the same baseline row shifts row height by
  /// ~0.3–0.5px, so match baselines across the row without perturbing rows
  /// where all siblings use Skia's native baseline.
  bool _baselineRowUsesBlinkBaseline(Node n) {
    var cur = n;
    Node? row;
    for (var p = cur.parent; p != null; cur = p, p = p.parent) {
      final pd = _display(p);
      final isRowFlex =
          (pd == 'flex' || pd == 'inline-flex') && !(p['flex-direction'] ?? 'row').startsWith('column');
      final isGrid = pd == 'grid' || pd == 'inline-grid';
      if ((isRowFlex || isGrid) &&
          ((p['align-items'] ?? '') == 'baseline' || (cur['align-self'] ?? '') == 'baseline')) {
        row = p;
        break;
      }
      if (!const {'block', 'flow-root', 'list-item'}.contains(pd)) break;
    }
    if (row == null) return false;
    (Node, Map<String, String>)? firstText(Node x) {
      if (x.text != null) return (x, x.text!);
      for (final k in _inFlow(x)) {
        if (k is Node) {
          final ft = firstText(k);
          if (ft != null) return ft;
        }
      }
      return null;
    }

    for (final k in _inFlow(row)) {
      if (k is! Node || identical(k, cur)) continue;
      final hit = firstText(k);
      if (hit == null) continue;
      final (sn, st) = hit;
      if (_cssBaselineOffset(st, threshold: 1.05) != 0) return true;
      if (sn.kids.any((c) => c is Node && !_spanOnly(c, st))) return true;
      final slh = _lineHeightPx(st);
      if (!_wholeLines && (slh - slh.roundToDouble()).abs() >= 0.25) {
        final sRaw = Emitter._textOf(sn);
        final sWs = st['white-space'] ?? sn['white-space'] ?? 'normal';
        final sWraps = sWs != 'nowrap' && st['text-wrap-mode'] != 'nowrap';
        final sEstW = sRaw.length * (px(st['font-size']) ?? 16.0) * 0.55;
        final sBoxW = _bb(sn, 'width', horizontal: true);
        final sAncW = (sBoxW != null && sBoxW.isPx) ? sBoxW.px : _ancestorRoomW(sn, allowRootFloor: true, bandFloor: true);
        final sAvailW = math.max(90.0, (sAncW ?? 320.0) - (_padding(sn) + _border(sn)).h);
        if (sRaw.contains('\n') ||
            (sWraps && sEstW > sAvailW * 0.78) ||
            _singleLineNeedsOffGrid(sn, slh)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Why [n]'s text is set by css_box's InlineFlow rather than as a
  /// Text: where Blink puts its lines or baseline where Skia's paragraph
  /// does not, or where an element in it is more than a style of its words.
  /// A line-clamped block is a Text (its maxLines).
  String? _inlineFlowReason(Node n, List<Kid> kids, Map<String, String> t) {
    if (options.referenceOnly && !_allowChecked(n, 'text', 'C-TEXT', 'InlineFlow', 'Text')) {
      return 'reference-path';
    }
    if (_lineClamp(n) != null) return null;
    // Balanced or pretty lines: Flutter's Text has no line-balancing pass,
    // so keep InlineFlow when text-wrap-style asks for balance or (multi-line) pretty.
    final ws = t['white-space'] ?? n['white-space'] ?? 'normal';
    final wrapStyle = t['text-wrap-style'];
    if (ws != 'nowrap' && ws != 'pre' && t['text-wrap-mode'] != 'nowrap') {
      final wb = t['word-break'] ?? n['word-break'];
      if (wb == 'break-all' ||
          kids.any((k) => k is Node && (k['word-break'] == 'break-all' || k.text?['word-break'] == 'break-all'))) {
        return 'word-break-rule';
      }
      if (wrapStyle == 'balance') {
        if (options.referenceOnly) return 'balanced-lines';
        final raw = Emitter._textOf(n).trim();
        final fs = px(t['font-size']) ?? 16.0;
        final nBoxW = _bb(n, 'width', horizontal: true);
        final ancW = (nBoxW != null && nBoxW.isPx)
            ? nBoxW.px
            : _ancestorRoomW(n, allowRootFloor: true, bandFloor: true);
        final availW = math.max(90.0, (ancW ?? 320.0) - (_padding(n) + _border(n)).h);
        if (raw.contains('\n') || raw.length * fs * 0.68 > availW * 0.65) {
          return 'balanced-lines';
        }
      }
      if (wrapStyle == 'pretty' &&
          (options.referenceOnly || Emitter._textOf(n).trim().length > 16)) {
        return 'balanced-lines';
      }
    }
    if (options.referenceOnly) {
      // A flex item set on its baseline (css-flexbox-1 8.3) stands where Blink
      // puts the baseline, which InlineFlow's lines do and Skia's rounding
      // does not; nor does Skia's line where the metrics round.
      if (_onBaseline(n)) return 'flex-item-baseline';
      if (_atomBaseline(n)) return 'inline-block-baseline';
      if (_needsCssBaseline(t)) return 'baseline-ascent-shift';
    } else if (_onBaseline(n) &&
        (_needsCssBaseline(t, threshold: 1.05) ||
            (_baselineRowUsesBlinkBaseline(n) && _needsCssBaseline(t, onBaseline: true, threshold: 1.05)))) {
      // Prefer compact `LineBox(lineHeight:, ascent:)` over 12-line `InlineFlow`
      // whenever a plain single-line text run only needs a Blink ascent shift
      // within `RenderLineBox._box`'s supported shift range (or floorable fractional lh).
      final canUseLineBoxForBaseline = (() {
        if (_fluidFontSize(n, t) != null) return false;
        if (kids.any((k) => k is Node && !_spanOnly(k, t))) return false;
        if (_hasInlineWidgetSpan(kids, t)) return false;
        final rawText = Emitter._textOf(n);
        if (rawText.contains('\n')) return false;
        // Multi-line baseline-aligned text needs InlineFlow for exact first-line
        // Blink ascent when RenderLineBox would clamp or skip negative shift.
        if (ws != 'nowrap' && ws != 'pre' && t['text-wrap-mode'] != 'nowrap') {
          final estW = _runAdvance(rawText.trim(), t, node: n);
          final roomW = _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true);
          if (roomW == null || estW > roomW - (_padding(n) + _border(n)).h - 4.0) return false;
        }
        final face = _face(t);
        final m = face == null ? null : fontMetrics(face.file);
        final fs = px(t['font-size']) ?? 16.0;
        if (m == null || fs <= 0) return false;
        final lh = _lineHeightPx(t);
        final (a, d, _, _) = _fontBox(t);
        final blinkAsc = a + ((lh - a - d) / 2).floorToDouble();
        final k = fs / m.upem;
        final metricDiff = (m.ascent + m.descent) * k;
        final lhRound = lh.roundToDouble();
        final lhFloor = lh.floorToDouble();
        // Skia only shifts baseline down when rounding line-height UP; rounding
        // down (`lhRound < lh`) does NOT raise Skia's reported alphabetic baseline.
        final skiaBase = (lh + metricDiff) / 2 + math.max(0.0, lhRound - lh);
        if (blinkAsc - skiaBase >= -0.49) return true;
        if (lhRound > lhFloor && lh > lhFloor + 0.01 && lhFloor >= 12) {
          final floorBase = (lhFloor + metricDiff) / 2;
          return blinkAsc - floorBase >= -0.49;
        }
        return false;
      })();
      if (!canUseLineBoxForBaseline) {
        return 'baseline-ascent-shift';
      }
    }
    if (kids.any((k) => k is Node && !_spanOnly(k, t))) return 'mixed-inline-content';
    // In plain mode, a paragraph with inline chips (`<code>`) AND a fractional
    // CSS line-height inside a tight-height ancestor (`grid`/`table`/row-flex)
    // cannot safely use `LineBox`+`WidgetSpan` (float64 dry vs float32 layout
    // mismatch overflows tight `Column`s), while dropping `LineBox` rounds
    // every line to whole pixels (+0.5px/line). `InlineFlow` handles both
    // inline chips and exact 1/64 CSS line-heights without `WidgetSpan`s.
    if (!options.referenceOnly && !_wholeLines && _hasInlineWidgetSpan(kids, t) && _inTightHeightAncestor(n)) {
      final lh = _lineHeightPx(t);
      if ((lh - lh.roundToDouble()).abs() >= 0.15 && _fluidFontSize(n, t) == null) {
        return 'fractional-line-height-beside-chip';
      }
    }
    return null;
  }

  /// Whether inline element [k] in text styled [t] is only a style of its
  /// words, a span of the Text (`<b>`, `<em>`, a link): no box of its own
  /// (padding, border, margin, a paint, a shift off the baseline), no states
  /// or motion, nothing in it but words, set in the text's face, size and
  /// line height so the lines are as high as the text's own.
  bool _spanOnly(Node k, Map<String, String> t) {
    if (k.tag == 'br' || k.tag == 'wbr') return true;
    if (!options.referenceOnly && (_isInlineChip(k, t) || _isInlineAtomSpan(k, t))) return true;
    if (k.pseudo == 'marker' && k.markerSymbol == null && k.kids.isNotEmpty) return true;
    final okPseudo = !options.referenceOnly && (k.pseudo == 'before' || k.pseudo == 'after') && k.kids.isNotEmpty;
    if ((k.pseudo != null && !okPseudo) ||
        (!okPseudo && !_phrasing.contains(k.tag)) ||
        (k['display'] ?? 'inline') != 'inline') {
      return false;
    }
    if ((options.referenceOnly && k.attrs['href'] != null) ||
        (k.callback != null && k.callback!.isNotEmpty) ||
        k.attrs['for'] != null ||
        (k.attrs['id'] != null && _fragmentTargets.contains(k.attrs['id']))) {
      return false;
    }
    final kt = k.text ?? t;
    if (k.kids.any(
      (c) =>
          c is! Run &&
          (c is! Node ||
              (_display(c) != 'none' && !_isAbs(c) && (options.referenceOnly || !_spanOnly(c, kt)))),
    )) {
      return false;
    }
    bool hasNonTextState(Node x) {
      bool badMap(Map<String, StyleDiff> states) {
        for (final entry in states.entries) {
          if (entry.key == 'scheme:dark') continue;
          final isFocusOnly = entry.key.contains(':focus');
          final d = entry.value;
          for (final p in d.style.keys) {
            if (_spanStateStyleProps.contains(p)) continue;
            if (isFocusOnly && (p.startsWith('outline') || p == 'box-shadow')) continue;
            return true;
          }
          if ((d.text?.keys ?? const <String>[]).any((p) => !_spanStateStyleProps.contains(p))) return true;
        }
        return false;
      }

      bool isSelfPseudoKey(String key, String? id) {
        final parts = key.split(' ');
        for (final p in parts) {
          if (p == 'scheme:dark') continue;
          final suffix = (id != null && p.startsWith('$id:')) ? p.substring(id.length) : p;
          if (suffix != ':hover' && suffix != ':focus' && suffix != ':focus-visible') return false;
        }
        return true;
      }

      if (x.id != null && _owned.containsKey(x.id)) {
        // An inline `<a>` whose only states are self `:hover`/`:focus` text-style
        // diffs (`InlineBox` does not mount a `StateOwner` either) can lower to
        // a native `TextSpan` inside `Text.rich`.
        final plainHoverLink =
            !options.referenceOnly &&
            x.tag == 'a' &&
            x.attrs['href'] != null &&
            !(page.stateIndex[x.id]?.any((other) => other != x.id) ?? false) &&
            x.states.keys.every((key) => isSelfPseudoKey(key, x.id)) &&
            x.ranges.every((b) => b.states.keys.every((key) => isSelfPseudoKey(key, x.id)));
        if (!plainHoverLink) return true;
      }
      if (badMap(x.states)) return true;
      return x.ranges.any((b) => badMap(b.states));
    }

    if ((options.referenceOnly
            ? (k.states.isNotEmpty || k.ranges.any((b) => b.states.isNotEmpty))
            : hasNonTextState(k)) ||
        k.starting != null ||
        k.frame != null) {
      return false;
    }
    if (options.referenceOnly) {
      for (final p in const ['font-family', 'font-size', 'line-height', 'text-shadow']) {
        if (kt[p] != t[p]) return false;
      }
    } else if (kt['font-family'] != t['font-family'] && _mixedSpanHeightDrift(kt, t)) {
      return false;
    }
    if ((k['vertical-align'] ?? 'baseline') != 'baseline') return false;
    if ((k['position'] ?? 'static') != 'static' && !_standsUnmoved(k)) return false;
    for (final side in const ['top', 'right', 'bottom', 'left']) {
      if ((parseLen(k['padding-$side'])?.px ?? 0) != 0) return false;
      final m = parseLen(k['margin-$side'])?.px ?? 0;
      if (m != 0 && (options.referenceOnly || side == 'top' || side == 'bottom' || m < 0)) return false;
      if ((parseLen(k['border-$side-width'])?.px ?? 0) > 0 && (k['border-$side-style'] ?? 'none') != 'none') {
        return false;
      }
    }
    if (!_bgColorClippedToText(k) && _fills(k)) return false;
    final orig = (!options.referenceOnly && k.id != null) ? (_origin[k.id] ?? k) : k;
    for (final (p, none) in const [
      ('background-image', 'none'),
      ('transform', 'none'),
      ('filter', 'none'),
      ('opacity', '1'),
      ('mix-blend-mode', 'normal'),
    ]) {
      if (p == 'background-image' && _isPureTextClipBg(k)) continue;
      if ((k[p] ?? none) != none) return false;
    }
    for (final (p, none) in const [('box-shadow', 'none'), ('outline-style', 'none')]) {
      if ((orig[p] ?? none) != none) return false;
    }
    return true;
  }

  /// Whether the `background-color` of [n] shows.
  bool _fills(Node n) {
    final color = n['background-color'];
    return color != null && (_paintColorArgb(n, color) ?? 0xFF000000) >>> 24 != 0;
  }

  /// Whether `position: relative` does nothing for [k]: it has no inset of its
  /// own, nothing is placed by it, and it has no level to paint at.
  bool _standsUnmoved(Node k) =>
      !options.referenceOnly &&
      k['position'] == 'relative' &&
      (k['z-index'] ?? 'auto') == 'auto' &&
      (_absAt[k] ?? const []).isEmpty &&
      const ['top', 'right', 'bottom', 'left'].every((side) => (k[side] ?? 'auto') == 'auto');

  /// Whether the short inline-block or inline-flex [k] is one word on a line
  /// set in [t], and stands in it without making it deeper (CSS 2.1 10.8.1).
  bool _staysInItsLine(Node k, Map<String, String> t) {
    if (options.referenceOnly || (k['vertical-align'] ?? 'baseline') != 'baseline') return false;
    if (k.elementKids.isNotEmpty || !_unbreakable(k) || !_shortRigid(k)) return false;
    if (!(_bb(k, 'height', horizontal: false)?.isAuto ?? true) ||
        !(_bb(k, 'min-height', horizontal: false)?.isAuto ?? true)) {
      return false;
    }
    final kt = k.text ?? t;
    final size = px(t['font-size']) ?? 16, own = px(kt['font-size']) ?? 16;
    final edges = _padding(k) + _border(k), out = _marginEdges(k);
    if (own > size || (edges.t - edges.b).abs() > 0.01 || out.t != 0 || out.b != 0) return false;
    // The smaller words of [k] stand on the line's baseline, so its middle is
    // below the line's by some of the difference.
    return (_lineHeightPx(t) - _lineHeightPx(kt) - edges.v) / 2 >= 0.4 * (size - own);
  }

  /// Whether inline span [kt] inside block [t] produces a different line-box
  /// height in Skia's `Text.rich` vs Blink's CSS 2.1 §10.8.1 inline formatting.
  bool _mixedSpanHeightDrift(Map<String, String> kt, Map<String, String> t) {
    final (a1, d1, _, _) = _fontBox(t);
    final (a2, d2, _, _) = _fontBox(kt);
    final lh1 = _lineHeightPx(t);
    final lh2 = _lineHeightPx(kt);
    final bTop1 = a1 + ((lh1 - a1 - d1) / 2).floorToDouble();
    final bBot1 = lh1 - bTop1;
    final bTop2 = a2 + ((lh2 - a2 - d2) / 2).floorToDouble();
    final bBot2 = lh2 - bTop2;
    final blinkH = math.max(bTop1, bTop2) + math.max(bBot1, bBot2);
    double skTop(Map<String, String> s, double lh) {
      final f = _face(s);
      final m = f == null ? null : fontMetrics(f.file);
      if (m == null) return (lh * 0.8).roundToDouble();
      final k = (px(s['font-size']) ?? 16) / m.upem;
      return ((lh + (m.ascent + m.descent) * k) / 2).roundToDouble();
    }

    final sTop1 = skTop(t, lh1);
    final sBot1 = lh1.roundToDouble() - sTop1;
    final sTop2 = skTop(kt, lh2);
    final sBot2 = lh2.roundToDouble() - sTop2;
    final skiaH = math.max(sTop1, sTop2) + math.max(sBot1, sBot2);
    final blinkExtra = blinkH - math.max(lh1, lh2);
    final skiaExtra = skiaH - math.max(lh1.roundToDouble(), lh2.roundToDouble());
    return (blinkExtra - skiaExtra).abs() >= 0.85;
  }

  /// A short inline styled chip/code badge (`<code>`, `<span>`, `<kbd>`, `<mark>`),
  /// superscript (`<sup>`), or short inline `<a>` link (optionally wrapping a
  /// single `<code>`/`<span>`) that lowers cleanly to a native [WidgetSpan]
  /// inside `Text.rich`.
  bool _isInlineChip(Node k, Map<String, String> t) {
    if (k.pseudo != null || (k['display'] ?? 'inline') != 'inline') return false;
    if (k.attrs['for'] != null || (k.attrs['id'] != null && _fragmentTargets.contains(k.attrs['id']))) {
      return false;
    }
    if (k.starting != null || k.frame != null || (k['position'] ?? 'static') != 'static') return false;
    final isShortLink = k.tag == 'a' && k.attrs['href'] != null;
    final isShortCallback = k.callback != null && k.callback!.isNotEmpty;
    final isShortInteractive = isShortLink || isShortCallback;
    if (!isShortLink && k.attrs['href'] != null) return false;
    if (isShortInteractive) {
      if (page.stateIndex[k.id]?.any((other) => other != k.id) ?? false) return false;
      bool badLinkStates(Map<String, StyleDiff> states) {
        for (final entry in states.entries) {
          if (entry.key == 'scheme:dark') continue;
          for (final p in entry.key.split(' ')) {
            if (p == 'scheme:dark') continue;
            final suffix = (k.id != null && p.startsWith('${k.id}:')) ? p.substring(k.id!.length) : p;
            if (suffix != ':hover' && suffix != ':focus' && suffix != ':focus-visible' && suffix != ':active') {
              return true;
            }
          }
          final isFocusOnly = entry.key.contains(':focus');
          final d = entry.value;
          for (final p in d.style.keys) {
            if (_spanStateStyleProps.contains(p)) continue;
            if (isFocusOnly && (p.startsWith('outline') || p == 'box-shadow')) continue;
            return true;
          }
          if ((d.text?.keys ?? const <String>[]).any((p) => !_spanStateStyleProps.contains(p))) return true;
        }
        return false;
      }

      if (badLinkStates(k.states) || k.ranges.any((b) => badLinkStates(b.states))) return false;
      if (_effectivePointerEvents(k) == 'none' && !_pointerEventsNoneSubtree(k)) return false;
    } else {
      if (k.id != null && _owned.containsKey(k.id)) return false;
      if (k.states.keys.any((s) => s != 'scheme:dark') || k.ranges.any((b) => b.states.keys.any((s) => s != 'scheme:dark'))) {
        return false;
      }
    }
    Node contentNode = k;
    if (isShortLink && k.kids.length == 1 && k.kids.single is Node) {
      final inner = k.kids.single as Node;
      if (!const {'code', 'kbd', 'samp', 'mark', 'span', 'strong', 'em', 'b', 'i'}.contains(inner.tag) ||
          inner.pseudo != null ||
          (inner['display'] ?? 'inline') != 'inline' ||
          inner.states.keys.any((s) => s != 'scheme:dark') ||
          inner.ranges.any((b) => b.states.keys.any((s) => s != 'scheme:dark')) ||
          (inner.id != null && _owned.containsKey(inner.id))) {
        return false;
      }
      contentNode = inner;
    }
    if (contentNode.kids.isEmpty || contentNode.kids.any((c) => c is! Run)) return false;
    final txt = [for (final c in contentNode.kids) (c as Run).text].join().trim();
    if (txt.isEmpty || txt.length > (isShortInteractive ? 20 : 28) || _emojiPresentation.hasMatch(txt)) return false;
    if (isShortInteractive && txt.contains(' ') && txt.length > 14) return false;
    final va = contentNode['vertical-align'] ?? k['vertical-align'] ?? 'baseline';
    final isSup = !isShortInteractive && (k.tag == 'sup' || va == 'super') && txt.length <= 8;
    if (va != 'baseline' && !isSup) return false;
    if (!isShortInteractive && !isSup && !const {'code', 'kbd', 'samp', 'mark', 'span'}.contains(k.tag)) return false;
    for (final node in [k, if (!identical(contentNode, k)) contentNode]) {
      final origNode = (node.id != null ? _origin[node.id] : null) ?? node;
      for (final (p, none) in const [
        ('background-image', 'none'),
        ('transform', 'none'),
        ('filter', 'none'),
        ('opacity', '1'),
      ]) {
        if (p == 'background-image' && isShortInteractive && _isPureTextClipBg(node)) continue;
        if ((node[p] ?? none) != none) return false;
      }
      for (final (p, none) in const [('box-shadow', 'none'), ('outline-style', 'none')]) {
        if ((origNode[p] ?? none) != none) return false;
      }
      if ((parseLen(node['margin-top'])?.px ?? 0) != 0 || (parseLen(node['margin-bottom'])?.px ?? 0) != 0) return false;
      if ((parseLen(node['margin-left'])?.px ?? 0) < 0 || (parseLen(node['margin-right'])?.px ?? 0) < 0) return false;
    }
    final padK = identical(contentNode, k) ? Edges.zero : _padding(k);
    final borK = identical(contentNode, k) ? Edges.zero : _border(k);
    final pad = _padding(contentNode) + padK;
    final bor = _border(contentNode) + borK;
    final bgClipped = _bgColorClippedToText(contentNode);
    final hasBg = !bgClipped && _fills(contentNode);
    final kHasBg = !identical(contentNode, k) && !_bgColorClippedToText(k) && _fills(k);
    final hasBox = !pad.isZero || !bor.isZero || hasBg || kHasBg;
    if (!isSup && !isShortInteractive && !hasBox) return false;
    // CSS Inline Layout §2.1: vertical padding and border on `display: inline`
    // paint visually outside the inline box without expanding the line box.
    // A native WidgetSpan expands the line box to its full padded height, so
    // stay on InlineFlow whenever vertical padding/border protrudes past the
    // parent line box's strut.
    if (!isSup && (pad.t + bor.t > 0 || pad.b + bor.b > 0)) {
      final kt = contentNode.text ?? k.text ?? t;
      final (ka, kd, _, _) = _fontBox(kt);
      final (pa, pd, _, _) = _fontBox(t);
      final plh = _lineHeightPx(t);
      final halfLead = (plh - pa - pd) / 2;
      if (ka + pad.t + bor.t > pa + halfLead + 0.5 ||
          kd + pad.b + bor.b > pd + halfLead + 0.5) {
        return false;
      }
    }
    return true;
  }

  X _buildInlineChip(Node k, Map<String, String> parentStyle, {Node? hostBox}) {
    final isShortLink = k.tag == 'a' && k.attrs['href'] != null;
    final contentNode = (isShortLink && k.kids.length == 1 && k.kids.single is Node) ? k.kids.single as Node : k;
    final kt = contentNode.text ?? k.text ?? parentStyle;
    var s = [for (final c in contentNode.kids) (c as Run).text].join().replaceAll(RegExp(r'[ \t\n\r\f]+'), ' ').trim();
    final tt = kt['text-transform'] ?? contentNode['text-transform'] ?? k['text-transform'];
    if (tt == 'uppercase') s = s.toUpperCase();
    if (tt == 'lowercase') s = s.toLowerCase();
    final emoji = _emoji.hasMatch(s);
    final va = contentNode['vertical-align'] ?? k['vertical-align'] ?? 'baseline';
    final isSup = !isShortLink && (k.tag == 'sup' || va == 'super');
    final padC = _padding(contentNode), borC = _border(contentNode);
    final padK = identical(contentNode, k) ? Edges.zero : _padding(k);
    final borK = identical(contentNode, k) ? Edges.zero : _border(k);
    final mlC = parseLen(contentNode['margin-left'])?.px ?? 0;
    final mrC = parseLen(contentNode['margin-right'])?.px ?? 0;
    final marginC = (mlC > 0 || mrC > 0) ? Edges(mlC, 0, mrC, 0) : Edges.zero;
    final mlK = identical(contentNode, k) ? 0.0 : (parseLen(k['margin-left'])?.px ?? 0);
    final mrK = identical(contentNode, k) ? 0.0 : (parseLen(k['margin-right'])?.px ?? 0);
    final marginK = (mlK > 0 || mrK > 0) ? Edges(mlK, 0, mrK, 0) : Edges.zero;
    final (radiusC, roundedC) = _radius(contentNode);
    final borderC = _borderX(contentNode, borC, roundedC);
    final bgClippedC = _bgColorClippedToText(contentNode);
    final bgRawC = contentNode['background-color'];
    final argbC = bgRawC == null ? 0 : (_paintColorArgb(contentNode, bgRawC) ?? 0);
    final hasBgC = !bgClippedC && bgRawC != null && (argbC >>> 24) > 0;
    final bgC = hasBgC ? _paintColor(contentNode, bgRawC) : null;

    final (radiusK, roundedK) = identical(contentNode, k) ? (null, false) : _radius(k);
    final borderK = identical(contentNode, k) ? null : _borderX(k, borK, roundedK);
    final bgClippedK = identical(contentNode, k) ? false : _bgColorClippedToText(k);
    final bgRawK = identical(contentNode, k) ? null : k['background-color'];
    final argbK = bgRawK == null ? 0 : (_paintColorArgb(k, bgRawK) ?? 0);
    final hasBgK = !identical(contentNode, k) && !bgClippedK && bgRawK != null && (argbK >>> 24) > 0;
    final bgK = hasBgK ? _paintColor(k, bgRawK) : null;

    // CSS Inline Layout §2.1: a `display: inline` box's painted background and
    // padding wrap its font content box (normal height), NOT extra leading
    // inherited from an ancestor paragraph (e.g. `line-height: 1.42`).
    final hasBox = hasBgC || borderC != null || !padC.isZero || hasBgK || borderK != null || !padK.isZero;
    final chipKt = (hasBox && (kt['line-height'] ?? 'normal') != 'normal')
        ? (Map<String, String>.of(kt)..['line-height'] = 'normal')
        : kt;
    final chipClip = _nearestTextClip(contentNode);
    final chipFillArgb = _effectiveTextFillArgb(chipKt, node: contentNode);
    final chipGrads = (chipClip != null && !chipClip.wholeBox && chipFillArgb != null && (chipFillArgb >>> 24) == 0)
        ? _textClipGradients(chipClip.owner, chipClip.layers)
        : const <X>[];
    final effChipKt = chipGrads.isNotEmpty ? _Inline._maskTextMap(chipKt, visible: true) : chipKt;
    final style = _textStyle(effChipKt, emoji: emoji, node: identical(contentNode, k) ? k : k);
    final chipStrut = !options.referenceOnly && _hasMissingFallbackSymbol([(s, effChipKt)], effChipKt)
        ? _missingFallbackStrut([(s, effChipKt)], effChipKt, emoji: emoji)
        : null;
    X chip = Call(
      'Text',
      pos: [_Text._paragraphLiteral(s)],
      named: {'style': style, if (chipStrut != null) 'strutStyle': chipStrut},
    );
    if (chipGrads.length == 1) {
      chip = Call(
        'ClipRect',
        named: {
          'child': Call(
            'ShaderMask',
            named: {
              'blendMode': const Lit('BlendMode.srcIn'),
              'shaderCallback': Fn('rect', Then(chipGrads.single, '.createShader(rect)')),
              'child': chip,
            },
            ctorConst: false,
          ),
        },
      );
    } else if (chipGrads.length > 1) {
      X chipLayer(X g) => Call(
        'ClipRect',
        named: {
          'child': Call(
            'ShaderMask',
            named: {
              'blendMode': const Lit('BlendMode.srcIn'),
              'shaderCallback': Fn('rect', Then(g, '.createShader(rect)')),
              'child': chip,
            },
            ctorConst: false,
          ),
        },
      );
      chip = Call(
        'Stack',
        named: {
          'fit': const Lit('StackFit.passthrough'),
          'clipBehavior': const Lit('Clip.none'),
          'children': ListX([
            for (var i = 0; i < chipGrads.length - 1; i++)
              Call(
                'Positioned.fill',
                named: {
                  'child': Call(
                    'ExcludeSemantics',
                    named: {
                      'child': Call('IgnorePointer', named: {'child': chipLayer(chipGrads[i])}),
                    },
                  ),
                },
              ),
            chipLayer(chipGrads.last),
          ]),
        },
      );
    }
    final decC = (hasBgC || borderC != null || radiusC != null)
        ? _shared(
            'd',
            Call('BoxDecoration', named: {'color': hasBgC ? bgC : null, 'border': borderC, 'borderRadius': radiusC}),
            use: _useOf(contentNode, 'decoration'),
          )
        : null;
    final decK = (!identical(contentNode, k) && (hasBgK || borderK != null || radiusK != null))
        ? _shared(
            'd',
            Call('BoxDecoration', named: {'color': hasBgK ? bgK : null, 'border': borderK, 'borderRadius': radiusK}),
            use: _useOf(k, 'decoration'),
          )
        : null;
    if (identical(contentNode, k)) {
      if (decC != null || !padC.isZero || !marginC.isZero) {
        chip = Call(
          'Container',
          named: {
            if (!marginC.isZero) 'margin': _insets(marginC, prop: 'margin', of: contentNode),
            if (!padC.isZero) 'padding': _insets(padC, prop: 'padding', of: contentNode),
            if (decC != null) 'decoration': decC,
            'child': chip,
          },
          ctorConst: false,
        );
      }
    } else {
      if (decC != null || !padC.isZero || !marginC.isZero) {
        chip = Call(
          'Container',
          named: {
            if (!marginC.isZero) 'margin': _insets(marginC, prop: 'margin', of: contentNode),
            if (!padC.isZero) 'padding': _insets(padC, prop: 'padding', of: contentNode),
            if (decC != null) 'decoration': decC,
            'child': chip,
          },
          ctorConst: false,
        );
      }
      if (decK != null || !padK.isZero || !marginK.isZero) {
        chip = Call(
          'Container',
          named: {
            if (!marginK.isZero) 'margin': _insets(marginK, prop: 'margin', of: k),
            if (!padK.isZero) 'padding': _insets(padK, prop: 'padding', of: k),
            if (decK != null) 'decoration': decK,
            'child': chip,
          },
          ctorConst: false,
        );
      }
    }
    if (isShortLink || (k.callback != null && k.callback!.isNotEmpty)) {
      chip = _interactiveInline(k, chip, hostBox: hostBox);
    }
    return Call(
      'WidgetSpan',
      named: {
        'alignment': Lit(isSup ? 'PlaceholderAlignment.top' : 'PlaceholderAlignment.baseline'),
        if (!isSup) 'baseline': const Lit('TextBaseline.alphabetic'),
        'child': _inSpan(chip),
      },
    );
  }

  /// [child] as a `WidgetSpan` holds it. The span is drawn larger with the text
  /// round it, so that text in it, which reads the size to be set in for itself,
  /// would be made larger twice.
  X _inSpan(X child) {
    bool holdsText(X x) {
      if (x is Call && (x.name == 'Text' || x.name == 'Text.rich')) return true;
      var any = false;
      x.visitChildren((c) => any = any || holdsText(c));
      return any;
    }

    if (options.referenceOnly || !holdsText(child)) return child;
    return Call('MediaQuery.withNoTextScaling', named: {'child': child}, ctorConst: false);
  }

  /// Whether [k] is a compact inline atomic element (inline `<svg>` icon or
  /// non-stateful `inline-block`/`inline-flex` badge/pill/dot) that lowers
  /// cleanly to a stock Flutter [WidgetSpan] inside `Text.rich`.
  bool _isInlineAtomSpan(Node k, Map<String, String> t) {
    if (k.pseudo != null || k.attrs['for'] != null) return false;
    if (k.attrs['id'] != null && _fragmentTargets.contains(k.attrs['id'])) return false;
    if (k.starting != null || k.frame != null || (k['position'] ?? 'static') != 'static') return false;
    if (k.attrs.containsKey('href')) return false;
    const paintOnlyAtomProps = {
      'color',
      'background-color',
      'background-image',
      'border-top-color',
      'border-right-color',
      'border-bottom-color',
      'border-left-color',
      'box-shadow',
      'opacity',
      'outline-color',
      'outline-style',
      'outline-width',
      'outline-offset',
      'text-decoration-line',
      'text-decoration-color',
      'text-decoration-style',
      'text-decoration-thickness',
      'text-shadow',
      'cursor',
      'filter',
      'transform',
    };
    bool hasBlockingInteractiveState(Node x, {required bool isRoot}) {
      if (x.id != null && (_toggles[x.id]?.isNotEmpty ?? false)) return true;
      if (x.id != null && _owned.containsKey(x.id)) {
        final owned = _owned[x.id]!;
        if (!isRoot || !owned.every((s) => s == 'hover' || s == 'focus' || s == 'active')) return true;
      }
      bool badMap(Map<String, StyleDiff> states) {
        for (final entry in states.entries) {
          final key = entry.key;
          if (key == 'scheme:dark') continue;
          if (!isRoot || x.id == null) return true;
          final selfSelfState =
              key == '${x.id}:hover' || key == '${x.id}:focus' || key == '${x.id}:active' || key == '${x.id}:focus-visible';
          if (!selfSelfState) return true;
          for (final prop in entry.value.style.keys) {
            if (!paintOnlyAtomProps.contains(prop)) return true;
          }
          if (entry.value.text != null) {
            for (final prop in entry.value.text!.keys) {
              if (!paintOnlyAtomProps.contains(prop)) return true;
            }
          }
        }
        return false;
      }

      if (badMap(x.states) || x.ranges.any((b) => badMap(b.states))) return true;
      for (final c in x.elementKids) {
        if (hasBlockingInteractiveState(c, isRoot: false)) return true;
      }
      return false;
    }

    if (hasBlockingInteractiveState(k, isRoot: true)) return false;
    final va = k['vertical-align'] ?? 'baseline';
    if (!const {'baseline', 'middle', 'top', 'bottom', 'text-top', 'text-bottom'}.contains(va)) return false;
    for (final side in const ['top', 'right', 'bottom', 'left']) {
      final m = parseLen(k['margin-$side']);
      if (m != null && (m.keyword != null || m.share != null || m.px < 0)) return false;
    }
    final w = parseLen(k['width']);
    if (w != null && w.share != null) return false;
    final h = parseLen(k['height']);
    if (h != null && h.share != null) return false;
    if (va != 'baseline' && va != 'middle') return false;
    if (k.tag == 'svg') {
      final svgH = _svgSize(k).$2 + (_padding(k) + _border(k)).v + _marginEdges(k).v;
      return svgH > 0 && svgH <= _lineHeightPx(t) + 0.5;
    }
    final d = _display(k);
    if (d != 'inline-block' && d != 'inline-flex') return false;
    if (const {'button', 'input', 'select', 'textarea'}.contains(k.tag)) return false;
    if ((k.parent?['transition-property'] ?? '').contains('color')) return false;
    if (_Grid._hasStickyOrScroll(k) || (_absAt[k]?.isNotEmpty ?? false)) return false;
    if (!_shortRigid(k) || Emitter._textOf(k).trim().length > 24) return false;
    final parentWs = t['white-space'] ?? 'normal';
    final parentWraps = parentWs != 'nowrap' && parentWs != 'pre' && t['text-wrap-mode'] != 'nowrap';
    if (parentWraps && (w == null || !w.isPx) && !_staysInItsLine(k, t)) {
      if (va == 'middle') return true;
      double? atomH;
      final ch = _bb(k, 'height', horizontal: false);
      if (ch != null && ch.isPx) {
        atomH = ch.px + _marginEdges(k).v;
      } else if (_textHigh(k) case final th?) {
        atomH = th + _marginEdges(k).v;
      } else if (k.elementKids.isEmpty || k.elementKids.every((c) => c.tag == 'svg' || _isInlineTextWrapper(c))) {
        var innerH = _lineHeightPx(k.text ?? t);
        for (final c in k.elementKids) {
          if (c.tag == 'svg') innerH = math.max(innerH, _svgSize(c).$2);
        }
        atomH = innerH + (_padding(k) + _border(k)).v + _marginEdges(k).v;
      }
      if (atomH == null || atomH > _lineHeightPx(t) + 2.0) return false;
    }
    return true;
  }

  X _buildInlineAtomSpan(Node k) {
    var child = _box(k, const Ctx(Parent.row));
    final iw = _bb(k, 'width', horizontal: true);
    if (!(iw?.isPx ?? false) && k.tag != 'svg' && k.tag != 'img' && !_contentWide(child)) {
      child = Call('IntrinsicWidth', named: {'child': child});
    }
    final m = _marginEdges(k);
    if (!m.isZero) {
      child = Call(
        'Padding',
        named: {'padding': _insets(m, prop: 'margin', of: k), 'child': child},
      );
    }
    final va = k['vertical-align'] ?? 'baseline';
    final hasText = k.tag != 'svg' && k.tag != 'img' && Emitter._textOf(k).trim().isNotEmpty;
    final align = switch (va) {
      'middle' => 'PlaceholderAlignment.middle',
      'top' || 'text-top' => 'PlaceholderAlignment.top',
      'bottom' || 'text-bottom' => 'PlaceholderAlignment.bottom',
      _ => hasText ? 'PlaceholderAlignment.baseline' : 'PlaceholderAlignment.aboveBaseline',
    };
    return Call(
      'WidgetSpan',
      named: {
        'alignment': Lit(align),
        if (align == 'PlaceholderAlignment.baseline' || align == 'PlaceholderAlignment.aboveBaseline')
          'baseline': const Lit('TextBaseline.alphabetic'),
        'child': _inSpan(child),
      },
    );
  }

  /// The elements that hold words and may be no more than their style.
  static const _phrasing = {
    'span', 'b', 'strong', 'em', 'i', 'u', 's', 'small', 'mark', 'code', 'a', 'abbr', 'cite', 'q', //
    'del', 'ins', 'kbd', 'samp', 'var', 'time', 'label', 'data', 'bdi', 'dfn', 'font',
  };

  /// The 0-based starting column of [cell] inside CSS Grid [gridP] with [ncols]
  /// column tracks, or null where it is not known ([_gridColStarts]).
  int? _gridCellColStart(Node gridP, Node cell, int ncols) => _gridColStarts(gridP, ncols)[cell];

  /// The 0-based starting column of each item of CSS Grid [gridP] with [ncols]
  /// column tracks: its explicit `grid-column-start`, or by simple row auto-flow
  /// where no sibling before it uses explicit row placement. One whose column is
  /// not known is left out.
  Map<Node, int> _gridColStarts(Node gridP, int ncols) {
    final starts = Map<Node, int>.identity();
    int? col = (gridP['grid-auto-flow'] ?? 'row').trim().startsWith('row') ? 0 : null;
    for (final k in _inFlow(gridP)) {
      if (k is Run) {
        if (k.text.trim().isNotEmpty) col = null;
        continue;
      }
      final item = k as Node;
      final from = (item['grid-column-start'] ?? 'auto').trim(), stated = int.tryParse(from);
      if (stated != null && stated >= 1 && stated <= ncols) starts[item] = stated - 1;
      if (col == null) continue;
      if ((item['grid-row-start'] ?? 'auto') != 'auto' || (item['grid-row-end'] ?? 'auto') != 'auto') {
        col = null;
        continue;
      }
      final span = _Grid._spanOf(item, ncols);
      if (from == '1' && (item['grid-column-end'] ?? 'auto').trim() == '-1') {
        col = 0;
      } else if (from == 'auto' || from.startsWith('span ')) {
        final at = col + span > ncols ? 0 : col;
        starts[item] = at;
        col = (at + span) % ncols;
      } else {
        col = stated != null && stated >= 1 && stated - 1 + span <= ncols ? (stated - 1 + span) % ncols : null;
      }
    }
    return starts;
  }

  /// Whether [n] is provably single-line across the active band so promoting
  /// `LineBox(lineHeight: lh)` to `ConstrainedBox(minHeight: lh)` with inner
  /// `floor(lh)` text cannot lose `(lh - floor(lh))` per line on a 2+ line wrap,
  /// nor trigger Flutter's `RenderParagraph` 1-ULP `maxIntrinsicWidth` wrap
  /// inside an auto-sized ancestor.
  bool _provenSingleLineForConstrained(
    Node n,
    Map<String, String> t, {
    required double estTextW,
    required bool wraps,
    required bool breaks,
    required int? clamp,
    Kid? item,
  }) {
    final raw = (item is Run ? item.text : Emitter._textOf(n)).trim();
    if (raw.contains('\n')) return false;
    if (!wraps || clamp == 1 || raw.runes.length <= 1) return true;
    final hasBreakOp = raw.contains(_breakOpportunity) || raw.contains(_fallbackGlyph);
    // A single unbreakable token (e.g. KPI figure, badge word, price, timestamp)
    // stays on one line without wrapping unless `word-break: break-all` or
    // `overflow-wrap: anywhere` allows mid-word breaks.
    if (!hasBreakOp && !breaks && estTextW <= 140) return true;
    // Fixed-layout table cells (`table-layout: fixed` with definite table & cell
    // width) never query cell `maxIntrinsicWidth`; check exact cell room directly.
    Node? tableCell;
    for (Node? c = n; c != null; c = c.parent) {
      final d = _display(c);
      if (d == 'table-cell') {
        tableCell = c;
        break;
      }
      if (!const {'block', 'flow-root', 'list-item'}.contains(d) && !_columnFlex(c)) break;
    }
    if (tableCell != null) {
      Node? tbl;
      for (var p = tableCell.parent; p != null; p = p.parent) {
        final d = _display(p);
        if (d == 'table' || d == 'inline-table') {
          tbl = p;
          break;
        }
        if (!d.startsWith('table-')) break;
      }
      if (tbl != null &&
          tbl['table-layout'] == 'fixed' &&
          (tbl.parent == null || !_hasMaxIntrinsicAncestor(tbl.parent!))) {
        final cw = _bb(tableCell, 'width', horizontal: true);
        double? cellW;
        if (cw != null && cw.isPx) {
          cellW = cw.px;
        } else if (cw != null && cw.share != null && cw.px == 0 && !cw.viewport) {
          final tw = _bb(tbl, 'width', horizontal: true);
          final tRoom = (tw != null && tw.isPx)
              ? tw.px
              : _ancestorRoomW(tbl, allowRootFloor: true, bandFloor: true, least: true);
          if (tRoom != null) cellW = tRoom * cw.share!;
        }
        if (cellW != null) {
          var frame = (_padding(n) + _border(n)).h;
          for (var c = n; !identical(c, tableCell); c = c.parent!) {
            frame += _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
            if (c.parent case final cp?) frame += (_padding(cp) + _border(cp)).h;
          }
          final avail = cellW - frame;
          return avail > 0 && estTextW <= avail * 0.72;
        }
      }
      return false;
    }
    final exactW = _oneLineWidth(n, raw, run: item is Run);
    bool fitsAvail(double avail) =>
        avail > 0 && (exactW != null ? exactW * 1.06 + 2.0 <= avail : estTextW <= avail * 0.72);
    // Wrappable multi-word text under an auto-sized ancestor (FlexLine item,
    // inline-block, table, etc.) needs `LineBox._fitWidth`'s +1 ULP float32
    // guard so `computeMaxIntrinsicWidth` never wraps a single line onto two.
    if (_hasLineToItself(n)) return true;
    if (_hasMaxIntrinsicAncestor(n)) return false;
    // Walk up through vertical flow / block / column-flex containers (even with
    // multiple vertically stacked children!) to check whether any enclosing
    // horizontal flex row or CSS grid shares width with siblings, accumulating inner frame.
    var innerFrame = (_padding(n) + _border(n)).h;
    Kid cur = item ?? n;
    for (var depth = 0; depth < 6; depth++) {
      final p = cur is Node ? _boxParent(cur) : n;
      if (p == null || identical(p, page.root)) break;
      final pd = _display(p);
      if (pd == 'grid' || pd == 'inline-grid') {
        if (cur is! Node) return false;
        final gridAvail = _gridMinAvailW(p);
        final tracks = _Grid._plainGridTracks(p['grid-template-columns'], allowSingle: true);
        double? trackW;
        if (tracks != null && tracks.isNotEmpty && tracks.every((tr) => tr.kind == 'px' || tr.kind == 'fr')) {
          final colSpan = _Grid._spanOf(cur, tracks.length);
          final colGap = _gap(p['column-gap']);
          var fixedPx = colGap * (tracks.length - 1);
          var totalFr = 0.0;
          for (final tr in tracks) {
            if (tr.kind == 'px') {
              fixedPx += tr.val;
            } else {
              totalFr += tr.val;
            }
          }
          final perFr = totalFr > 0 ? math.max(0.0, gridAvail - fixedPx) / totalFr : 0.0;
          double spanW(int from) {
            var sum = colGap * (colSpan - 1);
            for (var j = from; j < from + colSpan; j++) {
              sum += tracks[j].kind == 'px' ? tracks[j].val : tracks[j].val * perFr;
            }
            return sum;
          }

          final colIdx = _gridCellColStart(p, cur, tracks.length);
          if (colIdx != null && colIdx + colSpan <= tracks.length) {
            trackW = spanW(colIdx);
          } else {
            for (var i = 0; i + colSpan <= tracks.length; i++) {
              final w = spanW(i);
              trackW = trackW == null ? w : math.min(trackW, w);
            }
          }
        } else {
          trackW = _leastCell(p, cur, gridAvail, own: true);
        }
        if (trackW == null) return false;
        final avail = trackW - _pxOf(cur, 'margin-left') - _pxOf(cur, 'margin-right') - innerFrame;
        return fitsAvail(avail);
      }
      final isRowFlex =
          (pd == 'flex' || pd == 'inline-flex') && !(p['flex-direction'] ?? 'row').startsWith('column');
      if (isRowFlex) {
        final items = _inFlow(p);
        if (!items.any((k) => identical(k, cur))) return false;
        final room = _lineRoomFloor(p) ?? _ancestorRoomW(p, allowRootFloor: true, bandFloor: true, least: true);
        if (room == null) return false;
        if (cur is Node && (_num(cur['flex-shrink']) ?? 1) == 0) {
          final curW = _bb(cur, 'width', horizontal: true);
          if (curW != null && curW.isPx) {
            return fitsAvail(curW.px - innerFrame);
          }
          final curOuter = _mostOuterWidth(cur);
          if (curOuter != null && curOuter <= room) return true;
        }
        final gap = _gap(p['column-gap']);
        var knownOthers = 0.0;
        var count = 0;
        for (final k in items) {
          if (k is Run && k.text.trim().isEmpty) continue;
          count++;
          if (identical(k, cur)) continue;
          if (k is Node && (_num(k['flex-grow']) ?? 0) > 0) {
            if (_basisZero(k) && _leastZero(k, row: true)) {
              knownOthers += _pxOf(k, 'margin-left') + _pxOf(k, 'margin-right');
              continue;
            }
            final w = _mostOuterWidth(k);
            if (w == null) return false;
            knownOthers += w;
            continue;
          }
          final w = k is Node ? _mostOuterWidth(k) : _oneLineWidth(p, (k as Run).text.trim(), run: true);
          if (w == null) return false;
          knownOthers += w;
        }
        final totalGaps = count > 1 ? gap * (count - 1) : 0.0;
        final avail = room - knownOthers - totalGaps - innerFrame;
        return fitsAvail(avail);
      }
      if (!const {'block', 'flow-root', 'list-item'}.contains(pd) && !_columnFlex(p)) break;
      final pw = _bb(p, 'width', horizontal: true);
      if (pw != null && pw.isPx) {
        final avail = pw.px - (_padding(p) + _border(p)).h - innerFrame;
        return fitsAvail(avail);
      }
      if (cur is Node) {
        innerFrame += _pxOf(cur, 'margin-left') + _pxOf(cur, 'margin-right');
      }
      innerFrame += (_padding(p) + _border(p)).h;
      cur = p;
    }
    final nBoxW = _bb(n, 'width', horizontal: true);
    var knownW = (nBoxW != null && nBoxW.isPx)
        ? nBoxW.px
        : _ancestorRoomW(n, allowRootFloor: true, bandFloor: true, least: true);
    if (knownW == null) return false;
    final nMaxW = _bb(n, 'max-width', horizontal: true);
    if (nMaxW != null && nMaxW.isPx) knownW = math.min(knownW, nMaxW.px);
    final avail = knownW - (_padding(n) + _border(n)).h;
    return fitsAvail(avail);
  }

  /// Whether [n] is in an item its line hands all the width its content asks
  /// for, and gets its own share of that whole.
  bool _askedWhole(Node n) {
    for (Node c = n; ;) {
      final p = c.parent;
      if (p == null || _isAbs(c) || (c['float'] ?? 'none') != 'none') return false;
      if (!(_bb(c, 'width', horizontal: true)?.isAuto ?? true) || (c['max-width'] ?? 'none') != 'none') return false;
      if (_isFlexBox(p)) {
        if (!(parseLen(c['flex-basis'])?.isAuto ?? true)) return false;
        if (_isRigidCell(c) || (!_columnFlex(p) && _leastItsContent(c))) return true;
      } else if (!const {'block', 'flow-root', 'list-item', 'inline-block'}.contains(_display(p))) {
        return false;
      }
      c = p;
    }
  }

  /// Whether the words of [n] have room for one line at every window of the
  /// active band: reckoned in the font they are set in, with every item beside
  /// them, and beside what they are in, as wide as what it holds.
  bool _hasLineToItself(Node n) {
    if (options.referenceOnly) return false;
    if (_askedWhole(n)) return true;
    var room = _naturalRoom(n);
    // Among items that shrink, what its own keeps ([_Flex._shrunkRoom]).
    var inside = 0.0;
    for (Node c = n; room == null; c = c.parent!) {
      final beside = _shrunkRoom(c), p = c.parent;
      if (beside != null) room = beside - inside;
      if (p == null || _isAbs(c) || !(_bb(c, 'width', horizontal: true)?.isAuto ?? true)) break;
      if (!const {'block', 'flow-root', 'list-item'}.contains(_display(p)) && !_columnFlex(p)) break;
      inside += (_padding(c) + _border(c)).h + _pxOf(c, 'margin-left') + _pxOf(c, 'margin-right');
    }
    if (room == null) return false;
    final stated = _bb(n, 'width', horizontal: true);
    final double? words;
    if (stated != null && stated.isPx) {
      words = _oneLineWidth(n, Emitter._textOf(n).trim());
    } else {
      final own = _widestAlone(n, n.parent ?? n, own: true);
      words = own == null ? null : own - _pxOf(n, 'margin-left') - _pxOf(n, 'margin-right') - (_padding(n) + _border(n)).h;
    }
    return words != null && words * 1.04 + 3 <= room;
  }

  /// Whether [n]'s first text baseline is queried by a baseline-aligning
  /// ancestor (flex/grid baseline row, `InlineAtom`, or `vertical-align:
  /// baseline` table cell). Unlike `_baselineAsked`, table cells aligned with
  /// `top`/`middle`/`bottom` do not export their text baseline to the row.
  bool _needsBaselineForSingleLine(Node n) {
    if (_onBaseline(n) || _atomBaseline(n)) return true;
    for (var c = n; ;) {
      final p = c.parent;
      if (p == null) return false;
      final d = _display(p);
      if (d == 'table-row' && (c['vertical-align'] ?? 'middle') != 'baseline') return false;
      final quiet = (d == 'flex' || d == 'grid') && !_alignsBaseline(p);
      if (!const {'block', 'flow-root', 'list-item'}.contains(d) && !_columnFlex(p) && !quiet) return true;
      final first = _inFlow(p).where((k) => k is! Run || k.text.trim().isNotEmpty).firstOrNull;
      if (!identical(first, c)) return false;
      c = p;
    }
  }

  /// Whether [n]'s last line is the baseline of an inline-level box its
  /// parent's line sets on it (CSS 2.1 10.8.1: an inline-block's baseline is
  /// its last line box's): [n] is that box, or the last thing in it. The
  /// line stands it where Blink puts the baseline, its ascent and the half
  /// leading over it in whole pixels, where Skia's own is a fraction off.
  bool _atomBaseline(Node n) {
    // An item of a flex or grid container, and a box out of the flow, is on no
    // line whatever its `display` (css-display-3 2.7).
    bool atom(Node c) {
      if (!const {'inline-block', 'inline-flex', 'inline-grid'}.contains(c['display'])) return false;
      final up = c.parent;
      if (options.referenceOnly || up == null) return true;
      return !_isAbs(c) && (c['float'] ?? 'none') == 'none' && !_isFlexBox(up) && !_display(up).endsWith('grid');
    }

    if (atom(n)) return true;
    final p = n.parent;
    if (p == null || p['display'] != 'inline-block' || !atom(p)) return false;
    final flow = p.kids.whereType<Node>().where((k) => !_isAbs(k) && (k['float'] ?? 'none') == 'none').toList();
    return flow.isNotEmpty && identical(flow.last, n);
  }

  /// Whether [n] is in an item a flex row sets on its baseline, whose first
  /// baseline may be [n]'s own.
  bool _onBaseline(Node n) {
    for (var c = n; c.parent != null; c = c.parent!) {
      final p = c.parent!;
      if (_isFlexBox(p) &&
          (p['flex-direction'] ?? 'row').startsWith('row') &&
          (c['align-self'] == 'baseline' ||
              ((c['align-self'] ?? 'auto') == 'auto' && (p['align-items'] ?? '').endsWith('baseline')))) {
        return true;
      }
    }
    return false;
  }

  /// The colours' names in tokens.dart ([Tokens.colorRoles]): the page's
  /// custom properties, the first page of a folder to name a colour keeping
  /// it. A colour no custom property names is named where it is used
  /// ([_useOf]), else for its value; no colour is named for a part it is
  /// guessed to play.
  void _nameColors() {
    if (options.sourceShapeOnly) return;
    final roles = tokens.colorRoles;
    String hex(int argb) => argb.toRadixString(16).padLeft(8, '0');
    final taken = roles.values.toSet();
    for (final MapEntry(:key, :value) in page.tokens.entries) {
      final id = _identifier(key), argb = cssColor(value);
      if (id == null || argb == null || argb >>> 24 == 0) continue;
      if (roles.containsKey(hex(argb)) || taken.contains(id)) continue;
      roles[hex(argb)] = id;
      taken.add(id);
    }
  }

  static const _reserved = {
    'as',
    'assert',
    'async',
    'await',
    'break',
    'case',
    'catch',
    'class',
    'const',
    'continue',
    'default',
    'do',
    'else',
    'enum',
    'extends',
    'false',
    'final',
    'finally',
    'for',
    'if',
    'in',
    'is',
    'new',
    'null',
    'return',
    'super',
    'switch',
    'this',
    'throw',
    'true',
    'try',
    'var',
    'void',
    'while',
    'with',
    'context',
    'width',
    'height',
    'key',
    'child',
    'children',
    'pictures',
    'color',
    'rethrow',
    // Built-in identifiers: legal names in places, a syntax error in others.
    'abstract',
    'covariant',
    'deferred',
    'dynamic',
    'export',
    'extension',
    'external',
    'factory',
    'get',
    'implements',
    'import',
    'interface',
    'late',
    'library',
    'mixin',
    'operator',
    'part',
    'required',
    'set',
    'static',
    'typedef',
    // The members every class has from `Object`.
    'hashCode',
    'noSuchMethod',
    'runtimeType',
    'toString',
    // The import prefixes the package is written with.
    'math',
    'styles',
  };

  /// A custom property's name as a Dart name: `--ink-2` is `ink2`,
  /// `--brand-blue` `brandBlue`; null where nothing of it is left.
  static String? _identifier(String property) {
    final parts = property
        .replaceFirst(RegExp(r'^-+'), '')
        .split(RegExp(r'[-_]+'))
        .map((p) => p.replaceAll(RegExp(r'[^A-Za-z0-9]'), ''));
    final words = [
      for (final p in parts)
        if (p.isNotEmpty) p,
    ];
    if (words.isEmpty) return null;
    var id =
        words.first.toLowerCase() +
        [for (final w in words.skip(1)) w[0].toUpperCase() + w.substring(1).toLowerCase()].join();
    if (!RegExp(r'^[a-z]').hasMatch(id)) return null;
    // Not a keyword, a token's own name, or a widget's parameter (`text`,
    // `id2`, ...).
    if (_reserved.contains(id) ||
        RegExp(r'^(c|t|d|p|rt)\d').hasMatch(id) ||
        RegExp(r'^(color|text|id|picture|svg|style)\d*$').hasMatch(id) ||
        const {'sv', 'kv', 'son'}.contains(id)) {
      id = '${id}Color';
    }
    return id;
  }

  static bool _isZeroWidthFormat(int cp) => cp == 0xFE0F || cp == 0x200D || cp == 0x200B || cp == 0x2060;

  /// Active OpenType variation axes (`font-variation-settings`, `wght`, `wdth`,
  /// `opsz`) for [face] styled by [t] at font size [fs].
  Map<String, double> _variationAxes(Face? face, Map<String, String> t, double fs) {
    if (face == null || !face.variable) return const {};
    final axes = <String, double>{
      for (final (tag, v) in parseFontVariations(t['font-variation-settings'] ?? 'normal')) tag: v,
    };
    if (face.axes.containsKey('wght')) {
      axes.putIfAbsent('wght', () => parseFontWeight(t['font-weight'] ?? '400').toDouble());
    }
    final stretch = stretchOf(t['font-stretch']);
    if (stretch != 100 && face.axes.containsKey('wdth')) {
      axes.putIfAbsent('wdth', () => stretch);
    }
    if (t['font-optical-sizing'] != 'none' && face.axes.containsKey('opsz')) {
      axes.putIfAbsent('opsz', () => fs);
    }
    return axes;
  }

  /// Horizontal advance of [s] set in [t], in px, from the face's own glyph
  /// advances (falling back to `size * 0.6` per rune when unavailable, `size`
  /// for emoji-presentation runes, and `size * 0.28` for spaces).
  /// Every character is followed by the `letter-spacing`, the last too, as
  /// Flutter sets it.
  double _runAdvance(String s, Map<String, String> t, {Node? node}) {
    if (s.isEmpty) return 0.0;
    final face = _face(t);
    final size = px(t['font-size']) ?? 16.0;
    final hasHvar = face != null && face.variable && fontSupportsVariationMetrics(face.file);
    final axes = hasHvar ? _variationAxes(face, t, size) : const <String, double>{};
    final heavy = hasHvar ? 1.0 : _heavierAdvance(face, parseFontWeight(t['font-weight'] ?? '400').toDouble());
    final spacing = (px(t['letter-spacing']) ?? 0.0) + _trak(t, size, node: node);
    final wordSpacing = px(t['word-spacing']) ?? 0.0;
    var w = 0.0;
    for (final cp in s.runes) {
      if (_isZeroWidthFormat(cp)) continue;
      if (cp == 0x20 || cp == 0x09 || cp == 0x0A) {
        final adv = face == null ? null : glyphAdvance(face.file, 0x20, axes: axes);
        w += (adv == null ? size * 0.28 : adv.$1 * size / adv.$2) + spacing + wordSpacing;
        continue;
      }
      final adv = face == null ? null : glyphAdvance(face.file, cp, axes: axes);
      if (adv != null) {
        w += adv.$1 * size / adv.$2 * heavy + spacing;
      } else {
        final isEm = (cp >= 0x1F000 && cp <= 0x1FAFF) ||
            (!options.referenceOnly && _cjkBreakable.hasMatch(String.fromCharCode(cp)));
        w += (isEm ? size : size * 0.6) + spacing;
      }
    }
    return w;
  }

  /// The weight `hmtx` of the variable [face] has the advances of: the default
  /// of its `wght` axis, 400 where it does not say.
  static double _drawnWeight(Face face) => (face.axes['wght']?.$2 ?? 400.0).clamp(100.0, 900.0);

  /// How much wider than `hmtx` says the glyphs of [face] are at [weight]: a
  /// variable face has there the advances of its own weight ([_drawnWeight]),
  /// and a bold text face is about a fifteenth wider than its regular.
  double _heavierAdvance(Face? face, double weight) {
    if (options.referenceOnly || face == null || !face.variable || weight < 600) return 1;
    if (!face.axes.containsKey('wght') || isMonoFamily(face.family)) return 1;
    return 1 + ((weight - _drawnWeight(face)) / 500 * 0.11).clamp(0.0, 0.12);
  }

  /// The advance of the widest word of [s] set in [t], in px, from the
  /// face's own advances (no kerning).
  double _longestWord(String s, Map<String, String> t, {bool ignoreBreakAnywhere = false, Node? node}) {
    final face = _face(t);
    final size = px(t['font-size']) ?? 16;
    final hasHvar = face != null && face.variable && fontSupportsVariationMetrics(face.file);
    final axes = hasHvar ? _variationAxes(face, t, size) : const <String, double>{};
    final spacing = (px(t['letter-spacing']) ?? 0) + _trak(t, size, node: node);
    // CSS Text 3 §5.2: `word-break: break-all` and `overflow-wrap: anywhere`
    // allow soft wrap opportunities between typographic characters, so the
    // min-content inline size is the widest single character, not the word.
    final breakAnywhere = !ignoreBreakAnywhere && (t['word-break'] == 'break-all' || t['overflow-wrap'] == 'anywhere');
    // A line may be broken at any of the East Asian characters of a word.
    final breakCjk =
        !options.referenceOnly &&
        !ignoreBreakAnywhere &&
        t['word-break'] != 'keep-all' &&
        !const {'nowrap', 'pre'}.contains(t['white-space']) &&
        t['text-wrap-mode'] != 'nowrap' &&
        _cjkBreakable.hasMatch(s);
    var widest = 0.0;
    for (final word in s.split(RegExp(r'[\s\u200B]+'))) {
      var w = 0.0;
      for (final cp in word.runes) {
        if (_isZeroWidthFormat(cp)) continue;
        final adv = face == null ? null : glyphAdvance(face.file, cp, axes: axes);
        final cw = (adv == null ? size * 0.6 : adv.$1 * size / adv.$2) + spacing;
        if (breakAnywhere) {
          if (cw > widest) widest = cw;
        } else if (breakCjk && _cjkBreakable.hasMatch(String.fromCharCode(cp))) {
          widest = math.max(widest, math.max(w, adv == null ? size + spacing : cw));
          w = 0;
        } else {
          w += cw;
        }
      }
      if (!breakAnywhere && w > widest) widest = w;
    }
    return widest;
  }

  // Match only Unicode emoji-presentation characters / VS16 / SMP emoji blocks
  // (UTS #51), never bare text-default arrows/symbols like `→` (U+2192), so
  // `fontFamilyFallback: ['Apple Color Emoji']` does not hijack text glyphs.
  static final _emoji = RegExp(r'[\u{1F000}-\u{1FAFF}\uFE0F\p{Emoji_Presentation}]', unicode: true);

  static final _emojiPresentation = RegExp(r'[\uFE0F\p{Emoji_Presentation}]', unicode: true);
  static final _smpEmoji = RegExp(r'[\u{1F000}-\u{1FAFF}]', unicode: true);

  /// Unitless CSS `line-height` multiplier (e.g. `1.08`) when [n] uses a fluid
  /// `clamp()` font size whose `line-height / font-size` ratio is constant
  /// across all width ranges and produces a fractional pixel line-height.
  double? _fluidNumberLineHeight(Node n, Map<String, String> t) {
    final lhRaw = t['line-height'] ?? 'normal';
    if (lhRaw == 'normal') return null;
    final size = px(t['font-size']);
    final lh = px(lhRaw);
    if (size == null || size <= 0 || lh == null || lh <= 0) return null;
    final ratio = lh / size;
    var anyFractional = (lh - lh.roundToDouble()).abs() >= 0.15;
    for (final b in n.ranges) {
      final rFs = px(b.text?['font-size'] ?? b.style['font-size']);
      final rLh = px(b.text?['line-height'] ?? b.style['line-height']);
      if (rFs == null && rLh == null) continue;
      final fs = rFs ?? size;
      final l = rLh ?? lh;
      if (fs <= 0 || ((l / fs) - ratio).abs() > 0.002) return null;
      if ((l - l.roundToDouble()).abs() >= 0.15) anyFractional = true;
    }
    if (!anyFractional) return null;
    return double.parse(ratio.toStringAsFixed(5));
  }

  /// Whether grapheme [cluster] draws in the colour emoji face: explicit emoji
  /// presentation (`\p{Emoji_Presentation}` / VS16), or an SMP pictograph
  /// (`U+1F000..U+1FAFF`, e.g. `🌤`, `🌧`) missing from the primary face.
  static bool _isPicturedCluster(String cluster, Face? primary) {
    if (_emojiPresentation.hasMatch(cluster)) return true;
    if (!_smpEmoji.hasMatch(cluster)) return false;
    if (primary == null) return true;
    return cluster.runes.any((cp) => cp >= 0x1F000 && cp <= 0x1FAFF && glyphAdvance(primary.file, cp) == null);
  }

  /// Font selection applies to the whole extended grapheme cluster (UAX #29).
  /// A VS16 can sit in the middle of a ZWJ sequence with skin-tone modifiers.
  static Iterable<(String, bool)> _emojiParts(String s, {Face? primary}) sync* {
    if (!_emoji.hasMatch(s)) {
      yield (s, false);
      return;
    }
    var textStart = 0;
    var offset = 0;
    for (final cluster in s.characters) {
      if (_isPicturedCluster(cluster, primary)) {
        if (textStart < offset) yield (s.substring(textStart, offset), false);
        yield (cluster, true);
        textStart = offset + cluster.length;
      }
      offset += cluster.length;
    }
    if (textStart < s.length) yield (s.substring(textStart), false);
  }

  /// [out] with each emoji presentation sequence a piece of its own in the
  /// emoji face ([_inEmojiFace]); null where it has none. Chrome draws the
  /// sequence in a colour emoji face even where the text's own face has the
  /// character (`❤` in Inter), and Skia in that face, as text.
  List<(String, Map<String, String>)>? _pictured(
    List<(String, Map<String, String>)> out, [
    Map<Map<String, String>, Node>? styleNodes,
  ]) {
    if (!out.any((p) => _emoji.hasMatch(p.$1))) return null;
    final parts = <(String, Map<String, String>)>[];
    var anyPictured = false;
    for (final (s, style) in out) {
      final primary = _face(style);
      final sn = styleNodes?[style];
      for (final (part, pictured) in _emojiParts(s, primary: primary)) {
        if (pictured) anyPictured = true;
        final partStyle = pictured ? _inEmojiFace(style) : style;
        if (pictured && sn != null && styleNodes != null) styleNodes[partStyle] = sn;
        parts.add((part, partStyle));
      }
    }
    return anyPictured ? parts : null;
  }

  /// Whether every piece of [out] is set in [t]'s face, size and stated
  /// line height: one inline box, whose line is its strut.
  bool _sameStrut(List<(String, Map<String, String>)> out, Map<String, String> t) {
    if ((t['line-height'] ?? 'normal') == 'normal') return false;
    return out.every(
      (p) =>
          identical(p.$2, t) ||
          (p.$2['font-size'] == t['font-size'] &&
              p.$2['line-height'] == t['line-height'] &&
              p.$2['font-family'] == t['font-family'] &&
              p.$2['font-weight'] == t['font-weight'] &&
              p.$2['font-style'] == t['font-style']),
    );
  }

  /// The font of a `StrutStyle`, from the arguments [style] of a `TextStyle`.
  /// `Text` merges its strut with another, which sets the package before the
  /// family once more and finds no such font: the family is written with the
  /// package in it.
  Map<String, X?> _strutFont(Map<String, X?> style) {
    final family = style['fontFamily'], named = family?.render(true) ?? '';
    final whole = options.referenceOnly || style['package'] == null || !RegExp(r"^'[^'$\\]*'$").hasMatch(named);
    return {
      'fontFamily': whole ? family : Lit("'packages/${options.package}/${named.substring(1)}"),
      'package': whole ? style['package'] : null,
      for (final k in const ['fontSize', 'fontWeight', 'fontStyle']) k: style[k],
    };
  }

  Call _missingFallbackStrut(List<(String, Map<String, String>)> out, Map<String, String> t, {required bool emoji}) {
    final s = _styleCall(t, emoji).named;
    final size = px(t['font-size']) ?? 16;
    double targetPx = _lineHeightPx(t);
    // When CSS `line-height: normal`, Blink computes the line box across BOTH
    // the primary face and any fallback face resolved for missing glyphs
    // (InlineBoxState::ComputeTextMetrics). Honor taller resolved fallback
    // faces in `page.fonts` (e.g. Hiragino Sans for ☀ / ♥) so we don't crush
    // them to the primary webfont's height while still shielding CanvasKit
    // from inflated Noto Sans Symbols fallbacks.
    if ((t['line-height'] ?? 'normal') == 'normal') {
      final primary = _face(t);
      if (primary != null) {
        final missingCps = <int>{};
        for (final (str, _) in out) {
          for (final cp in str.runes) {
            if (cp <= 0x7F || cp >= 0x1F000) continue;
            if (cp == 0x00A0 ||
                cp == 0x200B ||
                cp == 0x200C ||
                cp == 0x200D ||
                cp == 0x2060 ||
                cp == 0xFEFF ||
                cp == 0xFE0E ||
                cp == 0xFE0F) {
              continue;
            }
            if (_emojiPresentation.hasMatch(String.fromCharCode(cp))) continue;
            if (glyphAdvance(primary.file, cp) == null) missingCps.add(cp);
          }
        }
        if (missingCps.isNotEmpty) {
          // Follow CSS font fallback order: declared fallback families in
          // `t['font-family']` first, then system fallback faces resolved in
          // `page.fonts` (e.g. Hiragino Sans for ☀ / ♥), ignoring unrelated
          // bundled faces used elsewhere on the page (like SF Pro status bar).
          final declared = <String>[
            for (final raw in (t['font-family'] ?? '').split(','))
              raw.trim().replaceAll(RegExp('^["\']|["\']\$'), '').toLowerCase(),
          ];
          final candidates = <Face>[
            for (final fam in declared)
              for (final f in page.fonts)
                if (f.file != primary.file && f.family.toLowerCase() == fam) f,
            for (final f in page.fonts)
              if (f.file != primary.file && _ofSystem(f) && f.family != options.emojiFamily) f,
          ];
          for (final cp in missingCps) {
            for (final f in candidates) {
              if (glyphAdvance(f.file, cp) == null) continue;
              final m = fontMetrics(f.file);
              if (m == null) break;
              final k = size / m.upem;
              final a = (m.ascent * k).roundToDouble();
              final d = (-m.descent * k).roundToDouble();
              final lg = (m.lineGap * k).roundToDouble();
              final fbH = a + d + lg;
              if (fbH > targetPx) targetPx = fbH;
              break;
            }
          }
        }
      }
    }
    final h = (t['line-height'] ?? 'normal') != 'normal' && s['height'] != null
        ? s['height']!
        : nx(double.parse((targetPx / size).toStringAsFixed(5)));
    return Call(
      'StrutStyle',
      named: {
        ..._strutFont(s),
        'height': h,
        'leadingDistribution': s['leadingDistribution'] ?? const Lit('TextLeadingDistribution.even'),
        'forceStrutHeight': const Lit('true'),
      },
    );
  }

  /// Whether every piece of [out] shares [t]'s font family, size and
  /// line-height and contains a non-ASCII symbol missing from the bundled
  /// primary face's `cmap` (so CanvasKit would fall back to Noto Sans Symbols
  /// and inflate the line box by ~7–8px).
  bool _hasMissingFallbackSymbol(List<(String, Map<String, String>)> out, Map<String, String> t) {
    if (out.isEmpty) return false;
    final sameLine = out.every(
      (p) =>
          identical(p.$2, t) ||
          (p.$2['font-size'] == t['font-size'] &&
              p.$2['line-height'] == t['line-height'] &&
              p.$2['font-family'] == t['font-family']),
    );
    if (!sameLine) return false;
    final face = _face(t);
    if (face == null || face.file.startsWith(systemFontsDir)) return false;
    for (final (s, _) in out) {
      for (final cp in s.runes) {
        if (cp <= 0x7F || cp >= 0x1F000) continue;
        if (cp == 0x00A0 ||
            cp == 0x200B ||
            cp == 0x200C ||
            cp == 0x200D ||
            cp == 0x2060 ||
            cp == 0xFEFF ||
            cp == 0xFE0E ||
            cp == 0xFE0F) {
          continue;
        }
        if (_emojiPresentation.hasMatch(String.fromCharCode(cp))) continue;
        if (glyphAdvance(face.file, cp) == null) return true;
      }
    }
    return false;
  }

  /// Extracts constant `(lo, hi)` bounds from a Dart fluid-length expression
  /// ONLY when `.clamp(lo, hi).toDouble()` or `math.min<double>(...)` is the
  /// entire outermost balanced expression. Compound expressions such as
  /// `((w * 0.04).clamp(16, 36).toDouble() + 20)` return `(null, null)` so
  /// inner clamps are never mistaken for outer bounds.
  static (double?, double?) _outerFluidBounds(String raw) {
    String unwrapParens(String s) {
      var cur = s.trim();
      while (cur.startsWith('(') && cur.endsWith(')')) {
        var depth = 0;
        var wrapsAll = true;
        for (var i = 0; i < cur.length; i++) {
          final ch = cur.codeUnitAt(i);
          if (ch == 0x28) {
            depth++;
          } else if (ch == 0x29) {
            depth--;
            if (depth == 0 && i < cur.length - 1) {
              wrapsAll = false;
              break;
            }
          }
        }
        if (!wrapsAll || depth != 0) break;
        cur = cur.substring(1, cur.length - 1).trim();
      }
      return cur;
    }

    final expr = unwrapParens(raw);
    final clampRe = RegExp(r'\.clamp\(\s*([0-9]+(?:\.[0-9]+)?)\s*,\s*([0-9]+(?:\.[0-9]+)?)\s*\)\.toDouble\(\)$');
    if (clampRe.firstMatch(expr) case final m?) {
      final prefix = expr.substring(0, m.start).trim();
      if (prefix.startsWith('(') && prefix.endsWith(')')) {
        var depth = 0;
        var singleGroup = true;
        for (var i = 0; i < prefix.length; i++) {
          final ch = prefix.codeUnitAt(i);
          if (ch == 0x28) {
            depth++;
          } else if (ch == 0x29) {
            depth--;
            if (depth == 0 && i < prefix.length - 1) {
              singleGroup = false;
              break;
            }
          }
        }
        if (singleGroup && depth == 0) {
          return (double.tryParse(m[1]!), double.tryParse(m[2]!));
        }
      }
      return (null, null);
    }

    const minPrefix = 'math.min<double>(';
    if (expr.startsWith(minPrefix) && expr.endsWith(')')) {
      var depth = 0;
      var commaAt = -1;
      var wrapsAll = true;
      for (var i = minPrefix.length - 1; i < expr.length; i++) {
        final ch = expr.codeUnitAt(i);
        if (ch == 0x28) {
          depth++;
        } else if (ch == 0x29) {
          depth--;
          if (depth == 0 && i < expr.length - 1) {
            wrapsAll = false;
            break;
          }
        } else if (ch == 0x2C && depth == 1 && commaAt < 0) {
          commaAt = i;
        }
      }
      if (wrapsAll && depth == 0 && commaAt > 0) {
        final a = expr.substring(minPrefix.length, commaAt).trim();
        final b = expr.substring(commaAt + 1, expr.length - 1).trim();
        final numRe = RegExp(r'^[0-9]+(?:\.[0-9]+)?$');
        final hi = numRe.hasMatch(b)
            ? double.tryParse(b)
            : numRe.hasMatch(a)
            ? double.tryParse(a)
            : null;
        return (null, hi);
      }
    }
    return (null, null);
  }

  /// [style] set in the emoji face.
  Map<String, String> _inEmojiFace(Map<String, String> style) => {
    ...style,
    'font-family': '"${options.emojiFamily}"',
    '_emoji-run': '1',
  };
}
