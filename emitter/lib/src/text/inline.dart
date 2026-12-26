part of '../emitter.dart';

/// Inline formatting: an InlineFlow of text, inline boxes and atoms
/// (CSS 2.1 9.4.2, 10.8), and the font metrics its struts stand on.
extension _Inline on Emitter {
  static Map<String, String> _maskTextMap(Map<String, String> src, {required bool visible}) {
    final out = Map<String, String>.of(src)
      ..remove('-webkit-text-fill-color')
      ..['_raw-fill'] = '1'
      ..['text-shadow'] = 'none'
      ..['color'] = visible ? '#ffffff' : 'rgba(0, 0, 0, 0)';
    if (visible) {
      out.remove('_mask-hidden');
    } else {
      out['_mask-hidden'] = '1';
    }
    return out;
  }

  static final _ownerSliceCache = Expando<Map<Node, ({Map<Run, double> runVisStart, double totalAdv})>>();

  /// Computes each descendant [Run]'s visible advance start inside [owner]'s
  /// trimmed text (and [owner]'s total trimmed glyph advance) using real font
  /// glyph advances (`_runAdvance`) so proportional multi-word spans like
  /// `WWWW iiii` and nested spans like `foo <span>bar</span> baz` get exact
  /// horizontal gradient/tile slices without restarting per run.
  ({Map<Run, double> runVisStart, double totalAdv}) _ownerClipSlices(Node owner, Map<String, String> baseT) {
    final cache = _ownerSliceCache[this] ??= Map<Node, ({Map<Run, double> runVisStart, double totalAdv})>.identity();
    if (cache[owner] case final hit?) return hit;
    final sp = _Spaces();
    var cursor = 0.0;
    double? firstNonWs;
    var lastNonWs = 0.0;
    final raw = <(Run, double visRawStart)>[];

    void walk(Node cur, Map<String, String> curT, {required bool isRoot, bool recordRuns = true}) {
      var nextRecord = recordRuns;
      if (!isRoot) {
        if (_display(cur) == 'none' || _isAbs(cur) || _isSrHiddenInput(cur)) return;
        if (cur.tag == 'br') {
          sp.lineStart();
          return;
        }
        if (cur.tag == 'wbr') return;
        // Nested text-clipped spans or opaque backgrounds do not belong to
        // [owner]'s shader, but their inline text STILL advances [owner]'s
        // layout width so sibling runs before/after keep exact [0..1] slices.
        if (_textClipLayers(cur) != null ||
            (!_bgColorClippedToText(cur) && ((_paintColorArgb(cur, cur['background-color']) ?? 0) >>> 24) == 0xFF)) {
          nextRecord = false;
        }
        final inlineToggle =
            !options.referenceOnly &&
            options.states &&
            cur.id != null &&
            (_toggles[cur.id]?.isNotEmpty ?? false);
        final inlineCallback = cur.callback != null && cur.callback!.isNotEmpty;
        if ((cur.pseudo == 'marker' && cur.markerSymbol != null) || _atomic(cur) || inlineToggle || inlineCallback) {
          if (cur.kids.isEmpty ||
              const {'img', 'svg', 'icon', 'input', 'select', 'textarea', 'canvas', 'video'}.contains(cur.tag)) {
            sp.content();
            return;
          }
          nextRecord = false;
        }
      }
      final nextT = cur.text ?? curT;
      final ws = nextT['white-space'] ?? 'normal';
      for (final kid in cur.kids) {
        if (kid is Run) {
          final txt = sp.run(kid.text, ws);
          if (txt.isEmpty) continue;
          final sh = _transformText(txt, nextT);
          final trimStr = sh.trim();
          if (trimStr.isNotEmpty) {
            final leadStr = sh.substring(0, sh.length - sh.trimLeft().length);
            final leadAdv = _runAdvance(leadStr, nextT, node: cur);
            final visAdv = _runAdvance(trimStr, nextT, node: cur);
            firstNonWs ??= cursor + leadAdv;
            lastNonWs = cursor + leadAdv + visAdv;
            if (nextRecord) {
              raw.add((kid, cursor + leadAdv));
            }
          }
          cursor += _runAdvance(sh, nextT, node: cur);
        } else if (kid is Node) {
          walk(kid, nextT, isRoot: false, recordRuns: nextRecord);
        }
      }
    }

    walk(owner, owner.text ?? baseT, isRoot: true);
    final trimStart = firstNonWs ?? 0.0;
    final totalAdv = math.max(0.0, lastNonWs - trimStart);
    final map = Map<Run, double>.identity();
    for (final (run, visRaw) in raw) {
      map[run] = math.max(0.0, visRaw - trimStart);
    }
    final res = (runVisStart: map, totalAdv: totalAdv);
    cache[owner] = res;
    return res;
  }

  /// Strips positive leading (`line-height` >= font ascent+descent) down to
  /// `'normal'` for single-line `Text` widgets inside `InlineAtom` / `FloatText`
  /// `WidgetSpan`s, because `InlineFlow` / `FloatText` already enforce the exact
  /// CSS line box height and baseline split (keeping `Text`'s own rounded
  /// half-leading would expand a 22px line box to 22.7–23px).
  Map<String, String> _stripPositiveLeading(Map<String, String> st) {
    final lh = st['line-height'] ?? 'normal';
    if (lh == 'normal') return st;
    final (a, d, _, _) = _fontBox(st);
    if (_lineHeightPx(st) >= a + d) {
      return Map<String, String>.of(st)..['line-height'] = 'normal';
    }
    return st;
  }

  /// Builds a self-contained owner-local masked widget for a contiguous run
  /// sequence [runs] owned by [owner] with bottom-to-top gradients [grads].
  /// - Without emoji: `ClipRect(ShaderMask(BlendMode.srcIn, Text/Text.rich with white glyphs))`.
  /// - With emoji (e.g. `A 👋 B` or `A👋B`): `GlyphBackgrounds(Text.rich(GlyphBackgroundSpan(...)))`
  ///   so the gradient runs continuously across `A 👋 B` while emoji renders unmasked on top.
  /// - When `grads.length > 1` (multi-layer translucent gradients): stacks lower
  ///   layers via `Positioned.fill(ExcludeSemantics(IgnorePointer(...)))` beneath
  ///   the non-positioned top layer so intrinsic sizing & semantics stay single.
  ///
  /// When [sliceStart]..[sliceEnd] is a sub-range of `[0, 1]` (a word piece of
  /// a wrapping multi-word or nested inline gradient span), both `ShaderMask`
  /// and `GlyphBackgroundSpan` shift/scale horizontally so the gradient flows
  /// continuously without restarting.
  X _buildClippedRunWidget(
    Node owner,
    List<X> grads,
    List<(String, Map<String, String>)> runs,
    Map<String, String> baseT, {
    required bool emoji,
    required Map<Map<String, String>, Node> runNodes,
    required Node parentNode,
    bool wraps = true,
    double sliceStart = 0.0,
    double sliceEnd = 1.0,
    bool stripLineHeight = false,
    List<String>? rawLayers,
  }) {
    final effBaseT = stripLineHeight ? _stripPositiveLeading(baseT) : baseT;
    final rtl = _rtl(parentNode);
    final hasEmojiRun = runs.any((p) => p.$2['_emoji-run'] == '1');
    final isSlice = (sliceStart > 1e-4 || sliceEnd < 1.0 - 1e-4) && (sliceEnd - sliceStart) > 1e-4;
    final sa = isSlice ? (rtl ? (1.0 - sliceEnd) : sliceStart) : 0.0;
    final sb = isSlice ? (rtl ? (1.0 - sliceStart) : sliceEnd) : 1.0;
    final sliceW = sb - sa;

    X buildWhiteText() {
      final whiteRuns = <(String, Map<String, String>)>[];
      final whiteNodes = <Map<String, String>, Node>{};
      for (final (s, st) in runs) {
        final nextSt = _maskTextMap(stripLineHeight ? _stripPositiveLeading(st) : st, visible: true);
        if (runNodes[st] case final sn?) whiteNodes[nextSt] = sn;
        whiteRuns.add((s, nextSt));
      }
      final whiteBaseT = _maskTextMap(effBaseT, visible: true);
      final firstStyle = _textStyle(
        whiteRuns.first.$2,
        emoji: emoji,
        node: whiteNodes[whiteRuns.first.$2] ?? parentNode,
      );
      final sameStyle = whiteRuns.skip(1).every(
        (p) => _textStyle(p.$2, emoji: emoji, node: whiteNodes[p.$2] ?? parentNode).key == firstStyle.key,
      );
      final named = <String, X?>{
        'style': sameStyle ? firstStyle : _textStyle(whiteBaseT, emoji: emoji, node: parentNode),
        'textDirection': rtl ? const Lit('TextDirection.rtl') : null,
        'softWrap': wraps ? null : const Lit('false'),
        'overflow': wraps ? null : const Lit('TextOverflow.visible'),
      };
      return sameStyle
          ? Call('Text', pos: [_Text._paragraphLiteral(whiteRuns.map((p) => p.$1).join())], named: named)
          : _rich(whiteRuns, whiteBaseT, named, emoji, whiteNodes, parentNode);
    }

    // Isolated offscreen `Blend(srcOver)` + `Blend(dstIn)` glyph composite when
    // a partial non-`text` box tile (`50% 100% no-repeat`, `4px 4px at 8px 6px`,
    // or an interleaved partial tile between text layers) sits above an opaque
    // text layer. Because the glyph composite is opaque (alpha == 1.0), painting
    // it over `InlineBox` / `InlineFrameSpan` preserves exact CSS z-order with
    // zero double alpha, single semantics, and exact alphabetic baseline!
    if (rawLayers != null && !hasEmojiRun && _Backgrounds._hasPartialUpperLayers(rawLayers)) {
      final stackChildren = <X>[];
      var hasOverlappingPartial = false;
      for (var i = rawLayers.length - 1; i >= 0; i--) {
        final item = rawLayers[i];
        if (item.startsWith(_Backgrounds._partialUpperPrefix)) {
          final idx = int.tryParse(item.substring(_Backgrounds._partialUpperPrefix.length));
          if (idx == null) continue;
          final d = _slicedPartialLayerDecoration(
            owner,
            idx,
            sliceStart: sliceStart,
            sliceEnd: sliceEnd,
            rtl: rtl,
          );
          if (d != null) {
            hasOverlappingPartial = true;
            stackChildren.add(
              Call('Positioned.fill', named: {'child': Call('DecoratedBox', named: {'decoration': d})}),
            );
          }
          continue;
        }
        final rawLayer = item.startsWith(_Backgrounds._upperOverlayPrefix)
            ? item.substring(_Backgrounds._upperOverlayPrefix.length)
            : item;
        final layerGrads = _textClipGradients(owner, [rawLayer]);
        for (final g in layerGrads) {
          final Call dec;
          if (isSlice) {
            _usesCssBox = true;
            final wf = double.parse((1.0 / sliceW).toStringAsFixed(4));
            final xPos = (1.0 - sliceW).abs() > 1e-6 ? double.parse((sa / (1.0 - sliceW)).toStringAsFixed(4)) : 0.0;
            dec = Call(
              'GradientBand',
              named: {'gradient': g, 'widthFactor': nx(wf), if (xPos != 0) 'x': nx(xPos)},
            );
          } else {
            dec = Call('BoxDecoration', named: {'gradient': g});
          }
          stackChildren.add(
            Call('Positioned.fill', named: {'child': Call('DecoratedBox', named: {'decoration': dec})}),
          );
        }
      }
      if (hasOverlappingPartial && stackChildren.isNotEmpty) {
        _usesCssBox = true;
        stackChildren.add(
          Call('Blend', named: {'mode': const Lit('BlendMode.dstIn'), 'child': buildWhiteText()}),
        );
        return Call(
          'Blend',
          named: {
            'mode': const Lit('BlendMode.srcOver'),
            'child': Call(
              'Stack',
              named: {
                'fit': const Lit('StackFit.passthrough'),
                'clipBehavior': const Lit('Clip.none'),
                'children': ListX(stackChildren),
              },
            ),
          },
        );
      }
    }

    X buildLayer(X grad, {required bool isTopLayer}) {
      if (hasEmojiRun) {
        _usesCssBox = true;
        final normRuns = <(String, Map<String, String>)>[];
        final normNodes = <Map<String, String>, Node>{};
        for (final (s, st) in runs) {
          final isEmoji = st['_emoji-run'] == '1';
          final nextSt = Map<String, String>.of(stripLineHeight ? _stripPositiveLeading(st) : st)
            ..remove('-webkit-text-fill-color')
            ..['_raw-fill'] = '1'
            ..['color'] = (isEmoji && isTopLayer) ? '#000000' : 'rgba(0, 0, 0, 0)';
          if (runNodes[st] case final sn?) normNodes[nextSt] = sn;
          normRuns.add((s, nextSt));
        }
        final richBaseT = Map<String, String>.of(effBaseT)
          ..remove('-webkit-text-fill-color')
          ..['_raw-fill'] = '1'
          ..['color'] = 'rgba(0, 0, 0, 0)';
        final spans = <X>[
          for (final (s, st) in normRuns)
            Call(
              'TextSpan',
              named: {
                'text': _Text._paragraphLiteral(s),
                'style': _spanStyle(st, richBaseT, emoji, node: normNodes[st] ?? parentNode, parentNode: parentNode),
              },
            )..sourceNode = normNodes[st],
        ];
        final double? widthFactor = isSlice ? double.parse((1.0 / sliceW).toStringAsFixed(4)) : null;
        final double? xPos = (isSlice && (1.0 - sliceW).abs() > 1e-6)
            ? double.parse((sa / (1.0 - sliceW)).toStringAsFixed(4))
            : null;
        final rich = Call(
          'Text.rich',
          pos: [
            Call(
              'TextSpan',
              named: {
                'children': ListX([
                  Call(
                    'GlyphBackgroundSpan',
                    named: {
                      'background': grad,
                      if (widthFactor != null) 'widthFactor': nx(widthFactor),
                      if (xPos != null && xPos != 0) 'x': nx(xPos),
                      'children': ListX(spans),
                    },
                  )..sourceNode = owner,
                ]),
              },
            ),
          ],
          named: {
            'style': _textStyle(richBaseT, emoji: emoji, node: parentNode),
            'textDirection': rtl ? const Lit('TextDirection.rtl') : null,
            'softWrap': wraps ? null : const Lit('false'),
            'overflow': wraps ? null : const Lit('TextOverflow.visible'),
          },
        );
        return Call('GlyphBackgrounds', named: {'child': rich});
      }

      // Plain non-emoji runs: white glyphs inside ClipRect(ShaderMask(srcIn)).
      final textW = buildWhiteText();
      final X shaderBody;
      if (isSlice) {
        final shift = double.parse((sa / sliceW).toStringAsFixed(4));
        final scale = double.parse((1.0 / sliceW).toStringAsFixed(4));
        final rectLeft = shift == 0 ? 'rect.left' : 'rect.left - rect.width * ${fmt(shift)}';
        shaderBody = Then(
          grad,
          '.createShader(Rect.fromLTWH($rectLeft, rect.top, rect.width * ${fmt(scale)}, rect.height))',
        );
      } else {
        shaderBody = Then(grad, '.createShader(rect)');
      }
      return Call(
        'ClipRect',
        named: {
          'child': Call(
            'ShaderMask',
            named: {
              'blendMode': const Lit('BlendMode.srcIn'),
              'shaderCallback': Fn('rect', shaderBody),
              'child': textW,
            },
            ctorConst: false,
          ),
        },
      );
    }

    if (grads.length == 1) return buildLayer(grads.single, isTopLayer: true);
    return Call(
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
                    'child': Call('IgnorePointer', named: {'child': buildLayer(grads[i], isTopLayer: false)}),
                  },
                ),
              },
            ),
          buildLayer(grads.last, isTopLayer: true),
        ]),
      },
    );
  }

  /// Whether inline span [kn] (declaring its own `background-clip: text`
  /// gradient) contains only unbreakable (single-word or `nowrap`) plain
  /// transparent-fill inline text so it can lower to one `InlineAtom` inside
  /// its `InlineBox` without breaking words or inflating vertical line height.
  bool _canInlineSelfMaskedSpan(Node kn, Map<String, String> parentT) {
    if (_textClipLayers(kn) == null) return false;
    final rootT = kn.text ?? parentT;
    final rootWs = rootT['white-space'] ?? 'normal';
    final rootWraps = rootWs != 'nowrap' && rootWs != 'pre' && rootT['text-wrap-mode'] != 'nowrap';
    var hasTransparentText = false;
    final buf = StringBuffer();
    bool scan(Node cur, Map<String, String> curT, {required bool isRoot}) {
      if (!isRoot) {
        if (_display(cur) == 'none' || _isAbs(cur) || _isSrHiddenInput(cur)) return true;
        if (cur.tag == 'br' || cur.tag == 'wbr') return false;
        final inlineToggle =
            !options.referenceOnly &&
            options.states &&
            cur.id != null &&
            (_toggles[cur.id]?.isNotEmpty ?? false);
        final inlineCallback = cur.callback != null && cur.callback!.isNotEmpty;
        final inlineHref = cur.tag == 'a' && cur.attrs.containsKey('href');
        if ((cur.pseudo == 'marker' && cur.markerSymbol != null) ||
            _atomic(cur) ||
            inlineToggle ||
            inlineCallback ||
            inlineHref) {
          return false;
        }
        if (!_padding(cur).isZero || !_border(cur).isZero) return false;
        if (_pxOf(cur, 'margin-left') != 0 || _pxOf(cur, 'margin-right') != 0) return false;
        if (((_paintColorArgb(cur, cur['background-color']) ?? 0) >>> 24) != 0) {
          return false;
        }
        if (_textClipLayers(cur) != null) return false;
        if ((cur['background-image'] ?? 'none') != 'none') return false;
        if (_drawsShadow(cur['box-shadow'], inset: false) || _drawsShadow(cur['box-shadow'], inset: true)) {
          return false;
        }
        final outStyle = cur['outline-style'];
        if (outStyle != null && outStyle != 'none' && outStyle != 'hidden' && outStyle != 'auto') return false;
        final op = _opacity(cur['opacity']);
        if (op != null && op != 1) return false;
        if (cur['position'] == 'relative') return false;
      }
      final nextT = cur.text ?? curT;
      for (final kid in cur.kids) {
        if (kid is Run) {
          buf.write(kid.text);
          if (kid.text.trim().isEmpty) continue;
          final nonEmoji = _Text._emojiParts(kid.text, primary: _face(nextT)).any((p) => !p.$2 && p.$1.trim().isNotEmpty);
          if (nonEmoji) {
            final argb = _effectiveTextFillArgb(nextT, node: cur);
            if (argb == null || (argb >>> 24) != 0) return false;
            hasTransparentText = true;
          }
        } else if (kid is Node) {
          if (!scan(kid, nextT, isRoot: false)) return false;
        }
      }
      return true;
    }

    if (!scan(kn, parentT, isRoot: true) || !hasTransparentText) return false;
    // Never turn a multi-word wrappable inline span into an indivisible atom:
    // let it fall through to `InlineBox` so individual words wrap naturally.
    if (rootWraps && RegExp(r'[ \t\n]').hasMatch(buf.toString().trim())) return false;
    return true;
  }

  /// A block's lines, laid out the way CSS lays them (css_box InlineFlow):
  /// each inline element an InlineBox with its own frame and box, each
  /// atomic inline an InlineAtom, each br an InlineBreak.
  X _inlineFlow(Node n, List<Kid> kids, Map<String, String> t) {
    _usesCssBox = true;
    stats.inlineFlows++;
    bool hasEmoji(List<Kid> ks) =>
        ks.any((k) => k is Run ? _Text._emoji.hasMatch(k.text) : (k as Node).tag != 'svg' && hasEmoji(k.kids));
    final emoji = hasEmoji(kids);
    final style = _textStyle(t, emoji: emoji, node: n);
    final font = _inlineFont(t);
    final face = _strutFace(t, node: n);
    final indent = px(t['text-indent']);
    final rtl = _rtl(n);
    final spaces = _Spaces();
    final flow = Call(
      'InlineFlow',
      named: {
        // The strut is the face at the style's size and line height where the
        // style says them both; stated where it does not.
        'font': face == null ? font : null,
        'face': face,
        'style': style,
        'textAlign': switch ((t['text-align'] ?? n['text-align'] ?? 'start').trim().toLowerCase()) {
          'center' || '-webkit-center' => const Lit('TextAlign.center'),
          'left' || '-webkit-left' => rtl ? const Lit('TextAlign.left') : null,
          'right' || '-webkit-right' => const Lit('TextAlign.right'),
          'end' => rtl ? const Lit('TextAlign.left') : const Lit('TextAlign.right'),
          'justify' => const Lit('TextAlign.justify'),
          _ => rtl ? const Lit('TextAlign.right') : null,
        },
        'textDirection': rtl ? const Lit('TextDirection.rtl') : null,
        'textIndent': indent == null || indent == 0 ? null : nx(indent),
        'whiteSpace': _whiteSpace(t['white-space']),
        'wordBreak': switch (t['word-break'] ?? n['word-break']) {
          'break-all' => const Lit('WordBreak.breakAll'),
          'keep-all' => const Lit('WordBreak.keepAll'),
          'break-word' => const Lit('WordBreak.breakWord'),
          _ => null,
        },
        'overflowWrap': switch (t['overflow-wrap']) {
          'anywhere' => const Lit('OverflowWrap.anywhere'),
          'break-word' => const Lit('OverflowWrap.breakWord'),
          _ => null,
        },
        'textWrap': switch (t['text-wrap-style']) {
          'balance' => const Lit('TextWrapStyle.balance'),
          'pretty' => const Lit('TextWrapStyle.pretty'),
          _ => null,
        },
        'ellipsis': n['text-overflow'] == 'ellipsis' && _clips(n) ? const Lit('true') : null,
        'maxLines': switch (_lineClamp(n)) {
          final int clamp => Lit('$clamp'),
          null => null,
        },
        'children': ListX(_inlineNodes(kids, t, style, font, emoji, spaces, n)),
      },
    );
    spaces.end();
    return flow;
  }

  Lit? _whiteSpace(String? ws) => switch (ws) {
    'nowrap' => const Lit('WhiteSpace.nowrap'),
    'pre' => const Lit('WhiteSpace.pre'),
    'pre-wrap' => const Lit('WhiteSpace.preWrap'),
    'pre-line' => const Lit('WhiteSpace.preLine'),
    'break-spaces' => const Lit('WhiteSpace.breakSpaces'),
    _ => null,
  };

  List<X> _inlineNodes(
    List<Kid> kids,
    Map<String, String> t,
    Tok style,
    X font,
    bool emoji,
    _Spaces spaces,
    Node parentNode, {
    Node? activeLink,
  }) {
    final out = <X>[];
    final ws = t['white-space'] ?? 'normal';
    final canWrap = ws != 'nowrap' && ws != 'pre' && t['text-wrap-mode'] != 'nowrap';
    var prevWasAtom = false;
    var prevEndedBreakOrOpen = true;
    bool isOpenOrSpace(String s) {
      if (s.isEmpty) return true;
      final last = s.runes.last;
      return last == 0x20 ||
          last == 0x09 ||
          last == 0x0A ||
          last == 0x0D ||
          last == 0x00A0 ||
          last == 0x200B ||
          last == 0x28 || // (
          last == 0x5B || // [
          last == 0x7B || // {
          last == 0x201C || // “
          last == 0x2018; // ‘
    }
    bool isCloseOrSpace(String s) {
      if (s.isEmpty) return true;
      final first = s.runes.first;
      return first == 0x20 ||
          first == 0x09 ||
          first == 0x0A ||
          first == 0x0D ||
          first == 0x00A0 ||
          first == 0x200B ||
          first == 0x29 || // )
          first == 0x5D || // ]
          first == 0x7D || // }
          first == 0x2C || // ,
          first == 0x2E || // .
          first == 0x3A || // :
          first == 0x3B || // ;
          first == 0x21 || // !
          first == 0x3F || // ?
          first == 0x201D || // ”
          first == 0x2019; // ’
    }
    for (final k in kids) {
      if (k is Run) {
        final text = spaces.run(k.text, ws);
        if (text.isEmpty) continue;
        final shown = _transformText(text, t);
        if (prevWasAtom && canWrap && !isCloseOrSpace(shown)) {
          out.add(Call('InlineText', pos: [Lit(str(_Text._zwsp))]));
        }
        prevWasAtom = false;
        // Direct transparent text run under a non-whole-box `background-clip: text`
        // ancestor (e.g. mixed inline span containing an inline-block atom, or
        // block-owned bg-clip-text whose paragraph took InlineFlow): emit a
        // self-contained masked InlineAtom without cloning any sibling/child atoms.
        final runClip = _nearestTextClip(parentNode);
        final runFillArgb = _effectiveTextFillArgb(t, node: parentNode);
        if (runClip != null &&
            !runClip.wholeBox &&
            runFillArgb != null &&
            (runFillArgb >>> 24) == 0 &&
            shown.trim().isNotEmpty) {
          final grads = _textClipGradients(runClip.owner, runClip.layers);
          final emojiParts = _Text._emojiParts(shown, primary: _face(t));
          final hasNonEmoji = emojiParts.any((p) => !p.$2 && p.$1.trim().isNotEmpty);
          if (grads.isNotEmpty && hasNonEmoji) {
            // Compute offsets relative to the clip owner's full trimmed text so
            // nested spans (e.g. `foo <span>bar</span> baz`) share one continuous
            // gradient ramp without restarting at each run boundary.
            final ownerSlices = _ownerClipSlices(runClip.owner, t);
            final shownLeadStr = shown.substring(0, shown.length - shown.trimLeft().length);
            final shownLeadAdv = _runAdvance(shownLeadStr, t, node: parentNode);
            final fallbackAdv = _runAdvance(shown.trim(), t, node: parentNode);
            final ownerTotal = ownerSlices.totalAdv > 0 ? ownerSlices.totalAdv : fallbackAdv;
            final runVisStart = ownerSlices.runVisStart[k] ?? 0.0;

            // When wrapping is allowed and the run contains soft-wrap whitespace,
            // emit word-level masked InlineAtoms separated by normal `InlineText`
            // whitespace so lines wrap naturally while the gradient flows across
            // words via real glyph-advance horizontal slices.
            if (canWrap && RegExp(r'[ \t\n]').hasMatch(shown)) {
              final collapseWs = ws == 'normal' || ws == 'nowrap' || ws == 'pre-line';
              var advOffset = 0.0;
              var lastWasAtom = false;
              for (final m in RegExp(r'[ \t\n]+|[^ \t\n]+').allMatches(shown)) {
                final tok = m[0]!;
                final tokStartAdv = advOffset;
                final tokAdv = _runAdvance(tok, t, node: parentNode);
                advOffset += tokAdv;
                if (tok.trim().isEmpty) {
                  if (collapseWs) spaces.run(' ', ws);
                  final wsCall = Call('InlineText', pos: [Lit.string(tok)]);
                  out.add(wsCall);
                  spaces.wrote(out, wsCall, tok);
                  lastWasAtom = false;
                  continue;
                }
                final tokEmoji = _Text._emojiParts(tok, primary: _face(t));
                final tokHasNonEmoji = tokEmoji.any((p) => !p.$2 && p.$1.trim().isNotEmpty);
                if (!tokHasNonEmoji) {
                  for (final (part, _) in tokEmoji) {
                    final emojiSt = {..._inEmojiFace(t), 'color': '#000000', '_raw-fill': '1'}
                      ..remove('-webkit-text-fill-color');
                    if (activeLink != null) {
                      final w = _interactiveInline(
                        activeLink,
                        Call(
                          'Text',
                          pos: [Lit.string(part)],
                          named: {'style': _textStyle(_stripPositiveLeading(emojiSt), emoji: true, node: parentNode)},
                        ),
                        runNode: parentNode,
                      );
                      spaces.content();
                      out.add(Call('InlineAtom', named: {'child': w}));
                      lastWasAtom = true;
                    } else {
                      final call = Call('InlineText', pos: [Lit.string(part)], named: {'style': _spanStyle(emojiSt, t, emoji)});
                      out.add(call);
                      spaces.wrote(out, call, part);
                      lastWasAtom = false;
                    }
                  }
                  continue;
                }
                final runParts = <(String, Map<String, String>)>[];
                final runNodes = <Map<String, String>, Node>{};
                for (final (part, isEmoji) in tokEmoji) {
                  final st = isEmoji ? _inEmojiFace(t) : t;
                  runNodes[st] = parentNode;
                  runParts.add((part, st));
                }
                final absStart = runVisStart + (tokStartAdv - shownLeadAdv);
                final sa = ownerTotal > 0 ? (absStart / ownerTotal).clamp(0.0, 1.0) : 0.0;
                final sb = ownerTotal > 0 ? ((absStart + tokAdv) / ownerTotal).clamp(0.0, 1.0) : 1.0;
                X masked = _buildClippedRunWidget(
                  runClip.owner,
                  grads,
                  runParts,
                  t,
                  emoji: emoji,
                  runNodes: runNodes,
                  parentNode: parentNode,
                  wraps: true,
                  sliceStart: sa,
                  sliceEnd: sb,
                  stripLineHeight: true,
                  rawLayers: runClip.layers,
                );
                if (activeLink != null) {
              masked = _interactiveInline(activeLink, masked, runNode: parentNode);
            }
                spaces.content();
                out.add(Call('InlineAtom', named: {'child': masked}));
                lastWasAtom = true;
              }
              prevWasAtom = lastWasAtom;
              prevEndedBreakOrOpen = isOpenOrSpace(shown);
              continue;
            }
            final runParts = <(String, Map<String, String>)>[];
            final runNodes = <Map<String, String>, Node>{};
            for (final (part, isEmoji) in emojiParts) {
              final st = isEmoji ? _inEmojiFace(t) : t;
              runNodes[st] = parentNode;
              runParts.add((part, st));
            }
            final visAdv = _runAdvance(shown.trim(), t, node: parentNode);
            final sa = ownerTotal > 0 ? (runVisStart / ownerTotal).clamp(0.0, 1.0) : 0.0;
            final sb = ownerTotal > 0 ? ((runVisStart + visAdv) / ownerTotal).clamp(0.0, 1.0) : 1.0;
            X masked = _buildClippedRunWidget(
              runClip.owner,
              grads,
              runParts,
              t,
              emoji: emoji,
              runNodes: runNodes,
              parentNode: parentNode,
              wraps: canWrap,
              sliceStart: sa,
              sliceEnd: sb,
              stripLineHeight: true,
              rawLayers: runClip.layers,
            );
            if (activeLink != null) {
              masked = _interactiveInline(activeLink, masked, runNode: parentNode);
            }
            spaces.content();
            out.add(Call('InlineAtom', named: {'child': masked}));
            prevWasAtom = true;
            prevEndedBreakOrOpen = isOpenOrSpace(shown);
            continue;
          }
        }
        // Ordinary (non-clipped) text inside an `<a href>` that entered
        // `InlineFlow` (e.g. decorated/padded wrapping links): emit clickable
        // word-level `InlineAtom(HtmlLink(Text(...)))` separated by normal
        // `InlineText` whitespace so links keep navigation and wrap naturally.
        if (activeLink != null && shown.trim().isNotEmpty) {
          final collapseWs = ws == 'normal' || ws == 'nowrap' || ws == 'pre-line';
          final rtl = _rtl(parentNode);
          final linkBaseT = _stripPositiveLeading(t);
          X linkedWord(String tok, {required bool wrapsWord}) {
            final parts = _Text._emojiParts(tok, primary: _face(linkBaseT));
            final hasEm = parts.any((p) => p.$2);
            final named = <String, X?>{
              'style': _textStyle(linkBaseT, emoji: emoji, node: parentNode),
              'textDirection': rtl ? const Lit('TextDirection.rtl') : null,
              'softWrap': wrapsWord ? null : const Lit('false'),
              'overflow': wrapsWord ? null : const Lit('TextOverflow.visible'),
            };
            final X textW;
            if (!hasEm) {
              textW = Call('Text', pos: [_Text._paragraphLiteral(tok)], named: named);
            } else {
              final runs = <(String, Map<String, String>)>[];
              final runNodes = <Map<String, String>, Node>{};
              for (final (part, isEm) in parts) {
                var st = isEm ? _inEmojiFace(linkBaseT) : linkBaseT;
                if (isEm && runClip != null && runFillArgb != null && (runFillArgb >>> 24) == 0) {
                  st = {...st, 'color': '#000000', '_raw-fill': '1'}..remove('-webkit-text-fill-color');
                }
                runNodes[st] = parentNode;
                runs.add((part, st));
              }
              textW = _rich(runs, linkBaseT, named, true, runNodes, parentNode);
            }
            return _interactiveInline(activeLink, textW, runNode: parentNode);
          }

          if (canWrap && RegExp(r'[ \t\n]').hasMatch(shown)) {
            var lastWasAtom = false;
            for (final m in RegExp(r'[ \t\n]+|[^ \t\n]+').allMatches(shown)) {
              final tok = m[0]!;
              if (tok.trim().isEmpty) {
                if (collapseWs) spaces.run(' ', ws);
                final wsCall = Call('InlineText', pos: [Lit.string(tok)]);
                out.add(wsCall);
                spaces.wrote(out, wsCall, tok);
                lastWasAtom = false;
                continue;
              }
              spaces.content();
              out.add(Call('InlineAtom', named: {'child': linkedWord(tok, wrapsWord: true)}));
              lastWasAtom = true;
            }
            prevWasAtom = lastWasAtom;
            prevEndedBreakOrOpen = isOpenOrSpace(shown);
            continue;
          }
          spaces.content();
          out.add(Call('InlineAtom', named: {'child': linkedWord(shown, wrapsWord: canWrap)}));
          prevWasAtom = true;
          prevEndedBreakOrOpen = isOpenOrSpace(shown);
          continue;
        }
        // An emoji presentation sequence is set in the emoji face
        // (_Text._pictured).
        for (final (part, pictured) in _Text._emojiParts(shown)) {
          Call call;
          if (pictured) {
            var emojiSt = _inEmojiFace(t);
            if (runClip != null && runFillArgb != null && (runFillArgb >>> 24) == 0) {
              emojiSt = {...emojiSt, 'color': '#000000', '_raw-fill': '1'}..remove('-webkit-text-fill-color');
            }
            call = Call('InlineText', pos: [Lit.string(part)], named: {'style': _spanStyle(emojiSt, t, emoji)});
          } else {
            call = Call('InlineText', pos: [Lit.string(part)]);
          }
          out.add(call);
          spaces.wrote(out, call, part);
        }
        prevEndedBreakOrOpen = isOpenOrSpace(shown);
        continue;
      }
      final kn = k as Node;
      if (_display(kn) == 'none' || _isAbs(kn) || _isSrHiddenInput(kn)) continue;
      if (kn.tag == 'br') {
        out.add(Call('InlineBreak'));
        spaces.lineStart();
        prevWasAtom = false;
        prevEndedBreakOrOpen = true;
        continue;
      }
      if (kn.tag == 'wbr') {
        out.add(Call('InlineText', pos: [Lit(str(_Text._zwsp))]));
        prevWasAtom = false;
        prevEndedBreakOrOpen = true;
        continue;
      }
      if (kn.pseudo == 'marker' && kn.markerSymbol != null) {
        final mkW = _buildMarkerWidget(parentNode, kn, outside: false);
        if (mkW != null) {
          spaces.content();
          out.add(Call('InlineAtom', named: {'child': mkW, 'ownBaseline': const Lit('false')}));
          prevWasAtom = true;
          prevEndedBreakOrOpen = false;
        }
        continue;
      }
      final va = _verticalAlign(kn, t);
      final margin = Edges(_pxOf(kn, 'margin-left'), 0, _pxOf(kn, 'margin-right'), 0);
      final inlineToggle =
          !options.referenceOnly &&
          options.states &&
          kn.id != null &&
          (_toggles[kn.id]?.isNotEmpty ?? false);
      final inlineCallback = kn.callback != null && kn.callback!.isNotEmpty;
      if (_atomic(kn) || inlineToggle || inlineCallback) {
        // CSS Text 3 §5.1 / UAX #14: soft wrap opportunity between text and an
        // atomic inline (`inline-block`, `inline-flex`, `button`, `img`, `svg`).
        // Adjacent atoms already get break opportunities from `InlineFlow`'s
        // `_breakBetweenAtomics()`, so skip emitting a synthetic `\u200B` there.
        if (canWrap && out.isNotEmpty && !prevEndedBreakOrOpen && !prevWasAtom) {
          out.add(Call('InlineText', pos: [Lit(str(_Text._zwsp))]));
        }
        double marginPx(String side) {
          final l = parseLen(kn[side]);
          if (l == null) return 0;
          if (l.share != null) {
            final room = _ancestorRoomW(kn, allowRootFloor: true);
            final cbW = room != null ? room + _pxOf(kn, 'margin-left') + _pxOf(kn, 'margin-right') : page.width;
            return l.px + cbW * l.share!;
          }
          return l.px;
        }
        final m = Edges(
          marginPx('margin-left'),
          marginPx('margin-top'),
          marginPx('margin-right'),
          marginPx('margin-bottom'),
        );
        final whole = !options.referenceOnly &&
            (kn.tag == 'svg' || kn.tag == 'img') &&
            _fillsWidth(kn) &&
            m.h == 0 &&
            _widthFromAbove(kn, forLayout: true);
        var child = _box(kn, Ctx(Parent.root, fillW: whole));
        final iw = _bb(kn, 'width', horizontal: true);
        if (whole && _takesOffer(child)) {
          // The line is as wide as its block, and a ratio fills it.
        } else if (iw != null && iw.keyword == null && iw.share != null) {
          // A share of the line's containing block, standing on the line
          // as wide as that and no wider.
          _usesCssBox = true;
          child = Call(
            'FractionalWidth',
            named: {
              'factor': nx(iw.share!),
              'offset': iw.px == 0 ? null : nx(iw.px),
              'fill': const Lit('false'),
              'child': child,
            },
          );
        } else if (!(iw?.isPx ?? false) && kn.tag != 'svg' && kn.tag != 'img') {
          // An inline-block is as wide as its content where no width is
          // said (CSS 2.1 10.3.9, shrink-to-fit).
          child = _shrinkWidth(child, node: kn, measured: true);
        }
        if (activeLink != null && !inlineToggle && !inlineCallback && !(kn.tag == 'a' && kn.attrs.containsKey('href'))) {
          child = _interactiveInline(activeLink, child, runNode: kn);
        }
        final bottomBaseline = _baselineAtBottom(kn);
        if (!options.referenceOnly && !bottomBaseline) {
          child = _syncInlineAtomBaseline(child);
        }
        spaces.content();
        out.add(
          Call(
            'InlineAtom',
            named: {
              'child': child,
              'verticalAlign': va,
              'margin': m.isZero ? null : _insets(m, prop: 'margin', of: kn),
              // An inline-block that hides its overflow, or holds no line,
              // stands on its bottom margin edge (CSS 2.1 10.8.1): a
              // textarea, a select, a box of its own.
              'ownBaseline': bottomBaseline ? const Lit('false') : null,
            },
          ),
        );
        prevWasAtom = true;
        prevEndedBreakOrOpen = false;
        continue;
      }
      if (prevWasAtom && canWrap) {
        final txt = Emitter._textOf(kn);
        if (!isCloseOrSpace(txt)) out.add(Call('InlineText', pos: [Lit(str(_Text._zwsp))]));
      }
      prevWasAtom = false;
      prevEndedBreakOrOpen = isOpenOrSpace(Emitter._textOf(kn));
      stats.elements++;
      final kt = kn.text ?? t;
      final pad = _padding(kn), bor = _border(kn);
      final (radius, rounded) = _radius(kn);
      final bg = kn['background-color'];
      final bgArgb = bg == null ? null : _paintColorArgb(kn, bg);
      // CSS Backgrounds 4: `background-clip: text` clips `background-color` too,
      // so never paint an uncut solid box color behind/over text-clipped glyphs.
      final paint = !_bgColorClippedToText(kn) && bgArgb != null && (bgArgb >>> 24) > 0;
      final border = bor.isZero ? null : _borderX(kn, bor, rounded);
      final opacity = _opacity(kn['opacity']);
      // CSS 2.1 §9.4.3: relatively positioned inline boxes shift visually
      // (and in boxRects) by `left`/`right` and `top`/`bottom` without
      // affecting line-box layout.
      X? relDxX;
      X? relDyX;
      var relShare = 0.0;
      if (kn['position'] == 'relative') {
        final left = parseLen(kn['left']), right = parseLen(kn['right']);
        final rtlH = _rtl(kn.parent ?? kn);
        final primary = rtlH ? right : left;
        final fallback = rtlH ? left : right;
        Len? chosen;
        var negate = false;
        if (primary != null && primary.keyword == null) {
          chosen = primary;
          negate = rtlH;
        } else if (fallback != null && fallback.keyword == null) {
          chosen = fallback;
          negate = !rtlH;
        }
        if (chosen != null) {
          relShare = negate ? -(chosen.share ?? 0.0) : (chosen.share ?? 0.0);
          if (!chosen.viewport) {
            final v = negate ? -chosen.px : chosen.px;
            if (v != 0) relDxX = nx(v);
          } else if (chosen.dart case final d?) {
            relDxX = Lit(negate ? '-($d)' : d, k: false);
          } else {
            final signed = negate
                ? Len(-chosen.px, null, -chosen.vw, -chosen.vh)
                : Len(chosen.px, null, chosen.vw, chosen.vh);
            relDxX = _lenX(signed);
          }
        }
        relDyX = _offsetX(kn, 'top', 'bottom');
      }
      final X? relOffset = (relDxX != null || relDyX != null) ? Call('Offset', pos: [relDxX ?? nx(0), relDyX ?? nx(0)]) : null;
      final nextLink = (!options.referenceOnly && kn.tag == 'a' && kn.attrs.containsKey('href')) ? kn : activeLink;
      final kStyle = _textStyle(kt, emoji: emoji, parent: t, node: kn, parentNode: parentNode);
      final kFont = _inlineFont(kt);
      // Unbreakable pure-text inline `<span>` with its own `background-clip: text`:
      // keep the outer `InlineBox` so CSS inline padding/border/margin/opacity/
      // offset apply with zero vertical line-box height inflation, and emit the
      // content as one owner-local masked `InlineAtom`.
      List<X>? selfMaskedKids;
      var liftedUpperBox = false;
      var liftedLowerBox = false;
      final firstTextIdx = _canInlineSelfMaskedSpan(kn, t) ? _firstUnoccludedTextLayerIndex(kn) : null;
      if (_canInlineSelfMaskedSpan(kn, t)) {
        final canLiftUpper =
            pad.t == 0 && pad.b == 0 && bor.t == 0 && bor.b == 0 && firstTextIdx != null && firstTextIdx > 0;
        final upperItems = canLiftUpper
            ? _inlineFrameDecorations(
                kn,
                paintColor: false,
                bgRaw: null,
                border: null,
                radius: radius,
                maxIndex: firstTextIdx,
                useFrameClip: false,
              )
            : const <({Call dec, Edges? clip, bool hasBorder})>[];
        final layers = _textClipLayers(kn, includeUpper: upperItems.isEmpty)!;
        final grads = _textClipGradients(kn, layers);
        if (grads.isNotEmpty) {
          final spanRuns = <(String, Map<String, String>)>[];
          final spanNodes = <Map<String, String>, Node>{};
          void collectRuns(Node cur, Map<String, String> curT) {
            final cWs = curT['white-space'] ?? 'normal';
            for (final kid in cur.kids) {
              if (kid is Run) {
                final txt = spaces.run(kid.text, cWs);
                if (txt.isEmpty) continue;
                final sh = _transformText(txt, curT);
                for (final (part, isEmoji) in _Text._emojiParts(sh, primary: _face(curT))) {
                  final st = isEmoji ? _inEmojiFace(curT) : curT;
                  spanNodes[st] = cur;
                  spanRuns.add((part, st));
                }
              } else if (kid is Node) {
                if (_display(kid) == 'none' || _isAbs(kid) || _isSrHiddenInput(kid)) continue;
                collectRuns(kid, kid.text ?? curT);
              }
            }
          }

          collectRuns(kn, kt);
          if (spanRuns.isNotEmpty) {
            final kWs = kt['white-space'] ?? 'normal';
            final kWraps = kWs != 'nowrap' && kWs != 'pre' && kt['text-wrap-mode'] != 'nowrap';
            X masked = _buildClippedRunWidget(
              kn,
              grads,
              spanRuns,
              kt,
              emoji: emoji,
              runNodes: spanNodes,
              parentNode: kn,
              wraps: kWraps,
              stripLineHeight: true,
              rawLayers: layers,
            );
            if (upperItems.isNotEmpty) {
              X clipSpacedDecoration(Call dec, Edges layerClip) {
                _usesCssBox = true;
                final decBox = Call('DecoratedBox', named: {'decoration': dec});
                return rounded
                    ? Call(
                        'ClipRRect',
                        named: {
                          'clipper': Call(
                            'RoundInsetClip',
                            named: {
                              'px': _insets(layerClip),
                              'borderRadius': _innerRadius(kn, layerClip) ?? const Lit('BorderRadius.zero'),
                            },
                          ),
                          'child': decBox,
                        },
                      )
                    : Call(
                        'ClipRect',
                        named: {
                          'clipper': Call('InsetClip', named: {'px': _insets(layerClip)}),
                          'child': decBox,
                        },
                      );
              }

              final horizInset = pad + bor;
              if (!horizInset.isZero) {
                masked = Call('Padding', named: {'padding': _insets(horizInset, of: kn), 'child': masked});
              }
              final lowerItems = _inlineFrameDecorations(
                kn,
                paintColor: paint,
                bgRaw: bg,
                border: null,
                radius: radius,
                minIndex: firstTextIdx ?? 0,
                useFrameClip: false,
              );
              if (lowerItems.any((item) => item.clip != null)) {
                for (final item in lowerItems.reversed) {
                  if (item.clip case final layerClip?) {
                    final clipped = clipSpacedDecoration(item.dec, layerClip);
                    masked = Call(
                      'Stack',
                      named: {
                        'clipBehavior': const Lit('Clip.none'),
                        'fit': const Lit('StackFit.passthrough'),
                        'children': ListX([
                          Call('Positioned.fill', named: {'child': Call('IgnorePointer', named: {'child': clipped})}),
                          masked,
                        ]),
                      },
                    );
                  } else {
                    masked = Call('DecoratedBox', named: {'decoration': item.dec, 'child': masked});
                  }
                }
                liftedLowerBox = true;
              }
              for (final item in upperItems) {
                if (item.clip case final layerClip?) {
                  final clipped = clipSpacedDecoration(item.dec, layerClip);
                  masked = Call(
                    'Stack',
                    named: {
                      'clipBehavior': const Lit('Clip.none'),
                      'fit': const Lit('StackFit.passthrough'),
                      'children': ListX([
                        masked,
                        Call('Positioned.fill', named: {'child': Call('IgnorePointer', named: {'child': clipped})}),
                      ]),
                    },
                  );
                } else {
                  masked = Call(
                    'DecoratedBox',
                    named: {
                      'position': const Lit('DecorationPosition.foreground'),
                      'decoration': item.dec,
                      'child': masked,
                    },
                  );
                }
              }
              if (border != null) {
                masked = Call(
                  'DecoratedBox',
                  named: {
                    'position': const Lit('DecorationPosition.foreground'),
                    'decoration': Call('BoxDecoration', named: {'border': border, 'borderRadius': radius}),
                    'child': masked,
                  },
                );
              }
              liftedUpperBox = true;
            }
            if (nextLink != null) {
              masked = _interactiveInline(nextLink, masked, runNode: kn);
            }
            spaces.content();
            selfMaskedKids = [Call('InlineAtom', named: {'child': masked})];
          }
        }
      }
      final boxPad = liftedUpperBox ? Edges.zero : pad;
      final boxBor = liftedUpperBox ? Edges.zero : bor;
      final boxItems = liftedLowerBox
          ? const <({Call dec, Edges? clip, bool hasBorder})>[]
          : liftedUpperBox
          ? _inlineFrameDecorations(
              kn,
              paintColor: paint,
              bgRaw: bg,
              border: null,
              radius: radius,
              minIndex: firstTextIdx ?? 0,
              useFrameClip: false,
            )
          : _inlineFrameDecorations(
              kn,
              paintColor: paint,
              bgRaw: bg,
              border: border,
              radius: radius,
              useFrameClip: true,
            );
      final kFontDiff = kFont.render(true) == font.render(true) ? null : kFont;
      final kidsList = ListX(
        selfMaskedKids ?? _inlineNodes(kn.kids, kt, kStyle, kFont, emoji, spaces, kn, activeLink: nextLink),
      );
      final hasClippedLayer = !liftedUpperBox && boxItems.any((item) => item.clip != null);
      if (hasClippedLayer) {
        // Telescoping multi-layer InlineBox nesting: each layer's margin and
        // padding place its painted box at its exact `clip` rect (with negative
        // margins allowed to widen back out for upper border/border-box layers)
        // while preserving exact total start/end room (`margin + bor + pad`).
        final eTotal = boxBor + boxPad;
        final m = boxItems.length;
        final layerMars = <Edges>[];
        final layerPads = <Edges>[];
        var curL = 0.0, curR = 0.0;
        for (var j = 0; j < m; j++) {
          final item = boxItems[j];
          final c = item.clip ?? Edges.zero;
          final b = item.hasBorder ? boxBor : Edges.zero;
          final mL = (j == 0 ? margin.l : 0.0) + (c.l - curL);
          final mR = (j == 0 ? margin.r : 0.0) + (c.r - curR);
          final pT = math.max(0.0, eTotal.t - c.t - b.t);
          final pB = math.max(0.0, eTotal.b - c.b - b.b);
          final double pL, pR;
          if (j < m - 1) {
            pL = 0.0;
            pR = 0.0;
            curL = c.l + b.l;
            curR = c.r + b.r;
          } else {
            pL = eTotal.l - c.l - b.l;
            pR = eTotal.r - c.r - b.r;
          }
          layerMars.add(Edges(mL, 0, mR, 0));
          layerPads.add(Edges(pL, pT, pR, pB));
        }
        Call? boxNode;
        for (var j = m - 1; j >= 0; j--) {
          final isOuter = j == 0;
          final isInner = j == m - 1;
          final lPad = layerPads[j];
          final lMar = layerMars[j];
          boxNode = Call(
            'InlineBox',
            named: {
              'key': isOuter && options.keys && kn.id != null ? Call('Key', pos: [Lit(str(kn.id!))]) : null,
              'style': isInner && kStyle.key != 'TextStyle()' ? kStyle : null,
              'font': kFontDiff,
              'verticalAlign': isOuter ? va : null,
              'whiteSpace': isInner && kt['white-space'] != t['white-space'] ? _whiteSpace(kt['white-space']) : null,
              'padding': lPad.isZero ? null : _insets(lPad, of: kn),
              'margin': lMar.isZero ? null : _insets(lMar, prop: 'margin', of: kn),
              'decoration': boxItems[j].dec,
              'opacity': isOuter && opacity != null && opacity != 1 ? nx(opacity) : null,
              'offset': isOuter ? relOffset : null,
              'offsetShare': isOuter && relShare != 0 ? nx(relShare) : null,
              'children': isInner ? kidsList : ListX([boxNode!]),
            },
          );
          if (isOuter) boxNode.sourceNode = kn;
        }
        out.add(boxNode!);
      } else if (boxItems.length <= 1) {
        out.add(
          Call(
            'InlineBox',
            named: {
              'key': options.keys && kn.id != null ? Call('Key', pos: [Lit(str(kn.id!))]) : null,
              // Stated over the parent's: nothing where it has nothing of its own.
              'style': kStyle.key == 'TextStyle()' ? null : kStyle,
              'font': kFontDiff,
              'verticalAlign': va,
              'whiteSpace': kt['white-space'] == t['white-space'] ? null : _whiteSpace(kt['white-space']),
              'padding': boxPad.isZero ? null : _insets(boxPad, of: kn),
              'margin': margin.isZero ? null : _insets(margin, prop: 'margin', of: kn),
              'decoration': boxItems.firstOrNull?.dec,
              'opacity': opacity == null || opacity == 1 ? null : nx(opacity),
              'offset': relOffset,
              'offsetShare': relShare == 0 ? null : nx(relShare),
              'children': kidsList,
            },
          )..sourceNode = kn,
        );
      } else {
        // Multi-layer inline box decorations: nest bottom-to-top (`boxItems[0]`
        // outermost painted first, `boxItems.last` innermost painted last with
        // horizontal padding & border). Outer layers carry vertical-only padding
        // (`boxPad.t + boxBor.t`, `boxPad.b + boxBor.b`) so every layer covers
        // the exact same border-box vertically without doubling horizontal space.
        Call boxNode = Call(
          'InlineBox',
          named: {
            'style': kStyle.key == 'TextStyle()' ? null : kStyle,
            'font': kFontDiff,
            'whiteSpace': kt['white-space'] == t['white-space'] ? null : _whiteSpace(kt['white-space']),
            'padding': boxPad.isZero ? null : _insets(boxPad, of: kn),
            'decoration': boxItems.last.dec,
            'children': kidsList,
          },
        );
        final outerVertPad = Edges(0, boxPad.t + boxBor.t, 0, boxPad.b + boxBor.b);
        for (var j = boxItems.length - 2; j >= 0; j--) {
          final isOuter = j == 0;
          boxNode = Call(
            'InlineBox',
            named: {
              'key': isOuter && options.keys && kn.id != null ? Call('Key', pos: [Lit(str(kn.id!))]) : null,
              'font': kFontDiff,
              'verticalAlign': isOuter ? va : null,
              'padding': outerVertPad.isZero ? null : _insets(outerVertPad, of: kn),
              'margin': isOuter && !margin.isZero ? _insets(margin, prop: 'margin', of: kn) : null,
              'decoration': boxItems[j].dec,
              'opacity': isOuter && opacity != null && opacity != 1 ? nx(opacity) : null,
              'offset': isOuter ? relOffset : null,
              'offsetShare': isOuter && relShare != 0 ? nx(relShare) : null,
              'children': ListX([boxNode]),
            },
          );
          if (isOuter) boxNode.sourceNode = kn;
        }
        out.add(boxNode);
      }
      if (kn.kids.any((c) => c is Node && _isAbs(c))) stats.gap('absolute box inside an inline box');
    }
    return out;
  }

  /// Synchronizes layout baselines of baseline-aligned `InlineAtom` subtrees
  /// whose inner `LineBox(ascent: a, child: Text(...))` received a paint-only
  /// negative `Transform.translate(offset: Offset(dx, dy))` compensation from
  /// `_Text` (`dy` in `[-1.5, -0.5]`).
  ///
  /// When Skia's reported baseline sits more than 0.5px below Blink's integer
  /// ascent (`a - baseline < -0.5`), `RenderLineBox._box` clamps its internal
  /// layout shift to `0` while `_Text` translates paint upward by `dy`. Inside
  /// an `InlineFlow`, `InlineAtom` reads the child's layout baseline to align
  /// against the line's strut; wrapping that `Transform.translate`/`LineBox`
  /// pair in `TopBaseline(at: a)` exposes Blink's exact ascent `a` to
  /// `InlineFlow` (both laid-out and dry) without altering size or paint.
  X _syncInlineAtomBaseline(X root) {
    const stopCalls = {
      'InlineFlow',
      'TopBaseline',
      'MiddleBaseline',
      'IgnoreBaseline',
      'LastBaseline',
      'Positioned',
      'Positioned.fill',
    };
    X walk(X x) {
      switch (x) {
        case Sel s:
          final non = walk(s.on);
          final noff = walk(s.off);
          if (identical(non, s.on) && identical(noff, s.off)) return s;
          return Sel(s.attr, s.flag, non, noff, renames: s.renames, otherOn: s.otherOn)
            ..why = s.why
            ..sourceNode = s.sourceNode;
        case Call c when c.name == 'Transform.translate':
          final offset = c.named['offset'];
          final inner = c.named['child'];
          if (offset is Call &&
              offset.name == 'Offset' &&
              offset.pos.length == 2 &&
              inner is Call &&
              inner.name == 'LineBox') {
            final dyLit = offset.pos[1];
            final ascLit = inner.named['ascent'];
            if (dyLit is Lit && ascLit is Lit) {
              final dy = double.tryParse(dyLit.code.trim());
              final asc = double.tryParse(ascLit.code.trim());
              if (dy != null && dy <= -0.5 + 1e-4 && dy >= -1.5 - 1e-4 && asc != null && asc > 0) {
                _usesCssBox = true;
                return Call('TopBaseline', named: {'at': ascLit, 'child': c});
              }
            }
          }
          return c;
        case Call c when stopCalls.contains(c.name):
          return c;
        case Call c:
          X? nextChild;
          var changed = false;
          if (c.named['child'] case final ch?) {
            nextChild = walk(ch);
            if (!identical(nextChild, ch)) changed = true;
          }
          X? nextChildren;
          if (c.named['children'] case final chs?) {
            nextChildren = walk(chs);
            if (!identical(nextChildren, chs)) changed = true;
          }
          if (!changed) return c;
          return c.rebuild(
            named: {
              ...c.named,
              if (nextChild != null) 'child': nextChild,
              if (nextChildren != null) 'children': nextChildren,
            },
          );
        case ListX l:
          final next = [for (final it in l.items) walk(it)];
          var changed = false;
          for (var i = 0; i < l.items.length; i++) {
            if (!identical(next[i], l.items[i])) {
              changed = true;
              break;
            }
          }
          if (!changed) return l;
          return l is TypedListX ? TypedListX(l.elementType, next) : ListX(next, flexOrder: l.flexOrder);
        case Named nm:
          final ni = walk(nm.inner);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Ref r:
          if (r.call != null) return r;
          final nb = walk(r.body);
          if (identical(nb, r.body)) return r;
          final nr = Ref(
            nb,
            hint: r.hint,
            forced: r.forced,
            name: r.name,
            id: r.id,
            extractable: r.extractable,
            pinned: r.pinned,
            paintBoundary: r.paintBoundary,
          );
          if (_refNode[r] case final rn?) _refNode[nr] = rn;
          _refs.add(nr);
          return nr;
        case Pick p:
          final next = [for (final (w, v) in p.runs) (w, walk(v))];
          var changed = false;
          for (var i = 0; i < p.runs.length; i++) {
            if (!identical(next[i].$2, p.runs[i].$2)) {
              changed = true;
              break;
            }
          }
          return changed ? Pick(next, p.tokens) : p;
        default:
          return x;
      }
    }

    return walk(root);
  }

  String _transformText(String s, Map<String, String> t) => switch (t['text-transform']) {
    'uppercase' => s.toUpperCase(),
    'lowercase' => s.toLowerCase(),
    'capitalize' => s.replaceAllMapped(RegExp(r'(^|\s)(\S)'), (m) => '${m[1]}${m[2]!.toUpperCase()}'),
    _ => s,
  };

  /// vertical-align (CSS 2.1 10.8.1); null for baseline.
  X? _verticalAlign(Node n, Map<String, String> t) {
    final v = n['vertical-align'];
    switch (v) {
      case null || 'baseline':
        return null;
      case 'middle':
        return const Lit('VerticalAlign.middle');
      case 'sub':
        return const Lit('VerticalAlign.sub');
      case 'super':
        return const Lit('VerticalAlign.superscript');
      case 'text-top':
        return const Lit('VerticalAlign.textTop');
      case 'text-bottom':
        return const Lit('VerticalAlign.textBottom');
      case 'top':
        return const Lit('VerticalAlign.top');
      case 'bottom':
        return const Lit('VerticalAlign.bottom');
    }
    final l = parseLen(v);
    if (l == null) {
      stats.gap('vertical-align $v');
      return null;
    }
    final lh = _lineHeightPx(n.text ?? t);
    final raise = l.px + (l.share ?? 0) * lh;
    return raise == 0 ? null : Call('VerticalAlign.length', pos: [nx(raise)]);
  }

  /// The face CSS font matching picks for [t], if the page has one.
  Face? _face(Map<String, String> t) {
    final res = _resolveFamily(t['font-family']);
    final faces = _stretched(res.family, stretchOf(t['font-stretch']), systemOnly: res.systemOnly);
    if (faces.isEmpty) return null;
    final italic = (t['font-style'] ?? 'normal') != 'normal';
    final styled = faces.where((f) => (f.style != 'normal') == italic).toList();
    final pool = styled.isEmpty ? faces : styled;
    final v = pool.where((f) => f.variable);
    if (v.isNotEmpty) return v.first;
    final w = _matchWeight(pool, parseFontWeight(t['font-weight'] ?? '400').toDouble());
    return pool.firstWhere((f) => f.minWeight == w, orElse: () => pool.first);
  }

  /// The face's metrics at [t]'s size, as Blink rounds them: the ascent and
  /// the descent each to a whole pixel, and the line gap.
  (double, double, double, double?) _fontBox(Map<String, String> t) {
    final size = px(t['font-size']) ?? 16;
    final face = _face(t);
    final m = face == null ? null : fontMetrics(face.file);
    if (m == null) return ((size * 0.8).roundToDouble(), (size * 0.2).roundToDouble(), 0, null);
    final k = size / m.upem;
    final a = (m.ascent * k).roundToDouble(), d = (-m.descent * k).roundToDouble();
    return (
      a + (_tallerOnMac(face!.file) ? ((a + d) * 0.15 + 0.5).floorToDouble() : 0),
      d,
      (m.lineGap * k).roundToDouble(),
      m.xHeight > 0 ? double.parse((m.xHeight * k).toStringAsFixed(3)) : null,
    );
  }

  /// The face of [t]'s strut where the text style states its size and a
  /// line height that is the strut's ([_inlineFont]): InlineFlow reads them
  /// off the style. Null where the strut is stated.
  X? _strutFace(Map<String, String> t, {Node? node}) {
    final face = _faceMetrics(t);
    final height = double.tryParse((_styleCall(t, false, node: node).named['height'] as Lit?)?.code ?? '');
    if (face == null || height == null) return null;
    if (_fluidFontSize(node, t) != null) return face;
    final size = px(t['font-size']) ?? 16;
    final line = double.parse(_lineHeightPx(t).toStringAsFixed(4));
    // A rounded TextStyle.height can put a following box just above a
    // half-pixel paint boundary. Keep the CSS line height explicit then.
    return height * size == line ? face : null;
  }

  /// The metrics of [t]'s face as css_box's FaceMetrics, named once in
  /// tokens.dart for its family; null where the face cannot be read.
  X? _faceMetrics(Map<String, String> t) {
    final face = _face(t);
    final m = face == null ? null : fontMetrics(face.file);
    if (face == null || m == null) return null;
    final italic = face.style != 'normal';
    return Tok(
      tokens,
      'f',
      Call(
        'FaceMetrics',
        named: {
          'unitsPerEm': Lit('${m.upem}'),
          'ascent': Lit('${m.ascent}'),
          'descent': Lit('${-m.descent}'),
          'lineGap': m.lineGap == 0 ? null : Lit('${m.lineGap}'),
          'xHeight': m.xHeight > 0 ? Lit('${m.xHeight}') : null,
          'macTaller': _tallerOnMac(face.file) ? const Lit('true') : null,
        },
      ),
      use: Emitter._words('${face.family}${italic ? ' italic' : ''}'),
    );
  }

  /// Whether the face is one Blink on macOS raises the ascent of by 15% of
  /// its content area, as Safari does, to match the line of its Microsoft
  /// counterpart (`FontMetrics::AscentDescentWithHacks`: Times, Helvetica
  /// and Courier). On macOS, Blink adds 15% ascent/descent padding to these
  /// system faces over their raw table metrics (e.g. 13px Courier is 15px tall).
  static bool _tallerOnMac(String file) {
    final name = file.split('/').last;
    if (_writtenOut.hasMatch(file) && const {'Helvetica.ttf', 'Courier.ttf'}.contains(name)) return true;
    return name == 'Times.ttc' ||
        name == 'Helvetica.ttc' ||
        name == 'Courier.ttc' ||
        name.startsWith('Times-') ||
        name.startsWith('Helvetica-') ||
        name.startsWith('Courier-');
  }

  double _lineHeightPx(Map<String, String> t) {
    final size = px(t['font-size']) ?? 16;
    final raw = t['line-height'] ?? 'normal';
    if (raw != 'normal') {
      final l = px(raw);
      if (l != null) return l;
      final f = double.tryParse(raw);
      if (f != null) return f * size;
    }
    final (a, d, g, _) = _fontBox(t);
    return a + d + g;
  }

  /// The strut of [t]'s font (FORMAT v1.1: the text of an element that lays
  /// out lines): its content area and line height.
  X _inlineFont(Map<String, String> t) {
    final size = px(t['font-size']) ?? 16;
    final face = _faceMetrics(t);
    if (face != null) {
      return Call(
        'InlineFont',
        named: {'size': nx(size), 'lineHeight': nx(double.parse(_lineHeightPx(t).toStringAsFixed(4))), 'face': face},
      );
    }
    final (a, d, _, xh) = _fontBox(t);
    return Call(
      'InlineFont',
      named: {
        'size': nx(size),
        'ascent': nx(a),
        'descent': nx(d),
        'lineHeight': nx(double.parse(_lineHeightPx(t).toStringAsFixed(4))),
        'xHeight': xh == null ? null : nx(xh),
      },
    );
  }

  /// A span's style over its parent's; null where it has none of its own.
  Tok? _spanStyle(Map<String, String> style, Map<String, String> parent, bool emoji, {Node? node, Node? parentNode}) {
    final s = _textStyle(style, emoji: emoji, parent: parent, node: node, parentNode: parentNode);
    return s.key == 'TextStyle()' ? null : s;
  }

  X _richWithGaps(
    List<(String, Map<String, String>, double?, X?)> out,
    Map<String, String> t,
    Map<String, X?> named,
    bool emoji, [
    Map<Map<String, String>, Node>? styleNodes,
    Node? parentNode,
  ]) {
    return Call(
      'Text.rich',
      pos: [
        Call(
          'TextSpan',
          named: {
            'children': ListX([
              for (final (s, style, gap, widget) in out)
                if (widget != null)
                  widget
                else if (gap != null)
                  Call(
                    'WidgetSpan',
                    named: {
                      // Zero-height horizontal margin gap sits on the baseline without
                      // calling `getDryBaseline` (which asserts on RenderSemanticsAnnotations
                      // inside IntrinsicHeight/IntrinsicWidth in Flutter 3.47).
                      'alignment': const Lit('PlaceholderAlignment.aboveBaseline'),
                      'baseline': const Lit('TextBaseline.alphabetic'),
                      'child': Call('SizedBox', named: {'width': nx(gap)}),
                    },
                  )
                else
                  Call(
                    'TextSpan',
                    named: {
                      'text': _Text._paragraphLiteral(s),
                      'style': identical(style, t) && styleNodes?[style] == null
                          ? null
                          : _spanStyle(style, t, emoji, node: styleNodes?[style], parentNode: parentNode),
                    },
                  )..sourceNode = styleNodes?[style],
            ]),
          },
        ),
      ],
      named: named,
    );
  }

  X _rich(
    List<(String, Map<String, String>)> out,
    Map<String, String> t,
    Map<String, X?> named,
    bool emoji, [
    Map<Map<String, String>, Node>? styleNodes,
    Node? parentNode,
  ]) {
    return Call(
      'Text.rich',
      pos: [
        Call(
          'TextSpan',
          named: {
            'children': ListX([
              for (final (s, style) in out)
                Call(
                  'TextSpan',
                  named: {
                    'text': _Text._paragraphLiteral(s),
                    'style': identical(style, t) && styleNodes?[style] == null
                        ? null
                        : _spanStyle(style, t, emoji, node: styleNodes?[style], parentNode: parentNode),
                  },
                )..sourceNode = styleNodes?[style],
            ]),
          },
        ),
      ],
      named: named,
    );
  }

  Map<String, String> _inheritedText(Node n) {
    for (Node? p = n; p != null; p = p.parent) {
      if (p.text != null) return p.text!;
    }
    return const {};
  }

  static const _genericFontKeywords = {
    'sans-serif',
    'serif',
    'monospace',
    'cursive',
    'fantasy',
    'system-ui',
    'ui-serif',
    'ui-sans-serif',
    'ui-monospace',
    'ui-rounded',
    'emoji',
    'math',
    'fangsong',
    '-apple-system',
    'blinkmacsystemfont',
    '-webkit-body',
  };

  /// Whether [f] is one of macOS's own faces: a file in its folder, or the
  /// face of a collection there that the reader wrote out to a font folder's
  /// `sys/`. The second is bundled as a page's own faces are, and a generic
  /// family (`monospace`) names it as it does the first.
  bool _ofSystem(Face f) => f.system || (!options.referenceOnly && _writtenOut.hasMatch(f.file));
  static final _writtenOut = RegExp(r'[/\\]sys[/\\][^/\\]+\.ttf$');

  ({String family, bool systemOnly, int matchedIndex, bool matchedGeneric}) _resolveFamily(String? v) {
    final parsed = parseFontFamilyList(v ?? '');
    final authorByLower = <String, String>{};
    final systemByLower = <String, String>{};
    for (final f in page.fonts) {
      if (_ofSystem(f)) {
        systemByLower.putIfAbsent(f.family.toLowerCase(), () => f.family);
      } else {
        authorByLower.putIfAbsent(f.family.toLowerCase(), () => f.family);
      }
    }
    const chromeQuotedSystemUi = {'system-ui', 'blinkmacsystemfont'};
    String? firstFallback;
    var firstFallbackSystemOnly = false;
    var firstFallbackIndex = -1;
    for (var i = 0; i < parsed.length; i++) {
      final (:name, :quoted) = parsed[i];
      final lo = name.toLowerCase();
      // CSS Fonts 4 §5.2: unquoted generic keywords (other than BlinkMacSystemFont)
      // never match author @font-face declarations.
      final isGeneric = !quoted && genericFontAliases.containsKey(lo) && lo != 'blinkmacsystemfont';
      if (!isGeneric) {
        if (authorByLower[lo] case final matched?) {
          return (family: matched, systemOnly: false, matchedIndex: i, matchedGeneric: false);
        }
        if (systemByLower[lo] case final matched?) {
          return (family: matched, systemOnly: true, matchedIndex: i, matchedGeneric: false);
        }
      }
      final allowAlias = !quoted || chromeQuotedSystemUi.contains(lo);
      if (allowAlias) {
        if (genericFontAliases[lo] case final alias?) {
          // Generic aliases resolve strictly to system faces, never to an
          // author @font-face that happens to share the canonical system name.
          if (systemByLower[alias.toLowerCase()] case final matched?) {
            return (family: matched, systemOnly: true, matchedIndex: i, matchedGeneric: !quoted);
          }
          if (firstFallback == null) {
            firstFallback = authorByLower.containsKey(alias.toLowerCase()) ? name : alias;
            if (authorByLower.containsKey(firstFallback.toLowerCase())) firstFallback = 'sans-serif';
            firstFallbackSystemOnly = true;
            firstFallbackIndex = i;
          }
          continue;
        }
      }
      if (firstFallback == null) {
        firstFallback = name;
        firstFallbackSystemOnly = isGeneric;
        firstFallbackIndex = i;
      }
    }
    // CSS Fonts 4 §5.2 step 5: when none of the listed families (nor any
    // generic fallback) exists in the page's loaded/system faces, Chrome on
    // macOS falls back to its standard default font (`Times`).
    if (systemByLower['times'] case final fallback?) {
      return (family: fallback, systemOnly: true, matchedIndex: parsed.length, matchedGeneric: true);
    }
    if (firstFallback != null) {
      return (
        family: firstFallback,
        systemOnly: firstFallbackSystemOnly,
        matchedIndex: firstFallbackIndex,
        matchedGeneric: firstFallbackSystemOnly,
      );
    }
    return (
      family: page.fonts.isEmpty ? 'sans-serif' : page.fonts.first.family,
      systemOnly: page.fonts.isEmpty,
      matchedIndex: parsed.length,
      matchedGeneric: true,
    );
  }

  /// Preserves secondary non-generic CSS `font-family` stack entries as Flutter
  /// `fontFamilyFallback` while respecting Flutter's `TextStyle(package: ...)`
  /// prefixing rules.
  List<String> _fontFamilyFallbacks(
    Map<String, String> t, {
    required ({String family, bool systemOnly, int matchedIndex, bool matchedGeneric}) res,
    required String primaryFamily,
    required double stretch,
    required bool primaryBundled,
    required bool emoji,
    Set<int> lacking = const {},
  }) {
    final out = <String>[];
    final seen = <String>{primaryFamily.toLowerCase()};
    final pkg = options.package;

    void addEntry(String name, {required bool entryBundled}) {
      if (name.isEmpty) return;
      // When `TextStyle(package: pkg)` is set (`primaryBundled == true`),
      // Flutter prefixes every entry in `fontFamilyFallback` with
      // `packages/$pkg/`, so only bundled package faces can safely be listed.
      // Text the primary face has no glyphs for ([lacking]) is given them all,
      // each named in full, and the style no package ([_packaged]).
      if (primaryBundled && lacking.isEmpty) {
        if (!entryBundled) return;
        if (seen.add(name.toLowerCase())) out.add(name);
        return;
      }
      final qualified = (entryBundled && pkg != null) ? 'packages/$pkg/$name' : name;
      final qLo = qualified.toLowerCase();
      final nLo = name.toLowerCase();
      if (seen.contains(qLo) || seen.contains(nLo)) return;
      seen
        ..add(qLo)
        ..add(nLo);
      out.add(qualified);
    }

    if (!res.matchedGeneric) {
      final parsed = parseFontFamilyList(t['font-family'] ?? '');
      if (res.matchedIndex >= 0 && res.matchedIndex < parsed.length) {
        final authorByLower = <String, String>{};
        final systemByLower = <String, String>{};
        for (final f in page.fonts) {
          if (f.system) {
            systemByLower.putIfAbsent(f.family.toLowerCase(), () => f.family);
          } else {
            authorByLower.putIfAbsent(f.family.toLowerCase(), () => f.family);
          }
        }
        for (var i = res.matchedIndex + 1; i < parsed.length; i++) {
          final (:name, :quoted) = parsed[i];
          final lo = name.toLowerCase();
          if (!quoted && (_genericFontKeywords.contains(lo) || lo.startsWith('ui-'))) continue;
          if (authorByLower[lo] case final authorFam?) {
            final faces = _stretched(authorFam, stretch, systemOnly: false);
            final loaded = faces.isEmpty ? authorFam : _loadFamily(faces.first);
            final isBundled = pkg != null && faces.isNotEmpty && !faces.first.system;
            addEntry(loaded, entryBundled: isBundled);
          } else if (systemByLower[lo] case final sysFam?) {
            final faces = _stretched(sysFam, stretch, systemOnly: true);
            final loaded = faces.isEmpty ? sysFam : _loadFamily(faces.first);
            addEntry(loaded, entryBundled: false);
          } else {
            addEntry(name, entryBundled: false);
          }
        }
      }
    }

    if (lacking.isNotEmpty) {
      // The page's other faces that have the rest: the ones Chrome drew the
      // Arabic, Han or Hangul in where the list names none for it.
      final listed = {
        for (final (:name, quoted: _) in parseFontFamilyList(t['font-family'] ?? '')) name.toLowerCase(),
      };
      bool has(Face f, int cp) => f.family != options.emojiFamily && glyphAdvance(f.file, cp) != null;
      final left = {
        for (final cp in lacking)
          if (!page.fonts.any((f) => listed.contains(f.family.toLowerCase()) && has(f, cp))) cp,
      };
      // Bundled faces first: every platform has them.
      for (final f in [...page.fonts.where((f) => !f.system), ...page.fonts.where((f) => f.system)]) {
        if (!left.any((cp) => has(f, cp))) continue;
        left.removeWhere((cp) => has(f, cp));
        addEntry(_loadFamily(f), entryBundled: pkg != null && !f.system);
      }
    }
    if (emoji && (!primaryBundled || lacking.isNotEmpty)) {
      addEntry(options.emojiFamily, entryBundled: false);
    }
    // Bundled faces alone are named in the package, with the primary.
    final prefix = 'packages/$pkg/';
    if (primaryBundled && lacking.isNotEmpty && out.every((f) => f.startsWith(prefix))) {
      return [for (final f in out) f.substring(prefix.length)];
    }
    return out;
  }

  /// Whether a style of a bundled face with [fallbacks] may name its package:
  /// Flutter then looks for every one of them in it, and finds none of the
  /// platform's there.
  bool _packaged(List<String> fallbacks) => !fallbacks.any((f) => f.startsWith('packages/${options.package}/')) &&
      fallbacks.every((f) => page.fonts.any((p) => !p.system && _loadFamily(p) == f));

  /// The characters of [node]'s text (including nested inline spans that
  /// inherit its font-family) that [face], a bundled one, has no glyph for;
  /// none where its file is not at hand.
  Set<int> _lacking(Node? node, Face? face) {
    if (options.referenceOnly || node == null || face == null || face.system || fontMetrics(face.file) == null) {
      return const {};
    }
    final buf = StringBuffer();
    void collect(Node nd, int depth) {
      if (depth > 8) return;
      for (final k in nd.kids) {
        if (k is Run) {
          buf.write(k.text);
        } else if (k is Node &&
            _display(k) == 'inline' &&
            !k.style.containsKey('font-family') &&
            (k.text == null || k.text!['font-family'] == node.text?['font-family'])) {
          collect(k, depth + 1);
        }
      }
      for (final a in const ['value', 'placeholder']) {
        if (nd.attrs[a] case final v?) buf.write(v);
      }
    }
    collect(node, 0);
    final said = buf.toString();
    if (said.isEmpty) return const {};
    final missing = <int>{};
    for (final cp in said.runes) {
      if (cp < 0x80 || cp == 0x00A0 || cp == 0x200B || cp == 0x200D || cp == 0x2060) continue;
      if (cp == 0xFE0F || glyphAdvance(face.file, cp) == null) {
        missing.add(cp);
      }
    }
    return missing;
  }

  String _family(String? v) => _resolveFamily(v).family;

  /// The weight of the face CSS font matching picks (css-fonts-4 5.2).
  double _matchWeight(List<Face> faces, double want) {
    if (faces.isEmpty) return want;
    final ws = faces.map((f) => f.minWeight).toSet().toList()..sort();
    if (ws.contains(want)) return want;
    if (want >= 400 && want <= 500) {
      final up = ws.where((w) => w > want && w <= 500);
      if (up.isNotEmpty) return up.first;
      final down = ws.where((w) => w < want);
      if (down.isNotEmpty) return down.last;
      return ws.first;
    }
    if (want < 400) {
      final down = ws.where((w) => w < want);
      if (down.isNotEmpty) return down.last;
      return ws.first;
    }
    final up = ws.where((w) => w > want);
    if (up.isNotEmpty) return up.first;
    return ws.last;
  }

  /// The faces of [family] at the stretch CSS font matching picks for [want]
  /// (css-fonts-4 5.2: narrower first at or under normal, wider first over).
  List<Face> _stretched(String family, double want, {bool systemOnly = false}) {
    final List<Face> faces;
    if (systemOnly) {
      final own = page.fonts.where((f) => f.family == family && _ofSystem(f)).toList();
      // The one the package bundles, on every platform, before the Mac's own.
      final written = own.where((f) => !f.system).toList();
      faces = written.isNotEmpty ? written : own;
    } else {
      final author = page.fonts.where((f) => f.family == family && !_ofSystem(f)).toList();
      faces = author.isNotEmpty ? author : page.fonts.where((f) => f.family == family).toList();
    }
    final have = faces.map((f) => f.stretchPercent).toSet().toList()..sort();
    if (have.length < 2 && (have.isEmpty || have.single == 100)) return faces;
    final under = have.where((s) => s <= want), over = have.where((s) => s >= want);
    final pick = want <= 100
        ? (under.isNotEmpty ? under.last : over.first)
        : (over.isNotEmpty ? over.first : under.last);
    return faces.where((f) => f.stretchPercent == pick).toList();
  }

  /// [t]'s text style; within [parent]'s text, it states again what the
  /// parent sets and [t] leaves at its initial value, since a span's style
  /// is merged over its parent's (a `letter-spacing: normal` span in a
  /// spaced line is not spaced).
  Tok _textStyle(
    Map<String, String> t, {
    bool emoji = false,
    Map<String, String>? parent,
    Node? node,
    Node? parentNode,
  }) {
    final call = _styleCall(t, emoji, node: node);
    final use = _useOf(_useNode, 'text');
    if (parent == null || (identical(parent, t) && node == null)) {
      // Stated over the page's text style, which the root sets once.
      final base = _textBase;
      if (base == null) return Tok(tokens, 't', call, use: use);
      // `line-height: normal` under a base that states one, or an unbundled
      // system family / fallback list under a packaged base (`TextStyle.merge`
      // would otherwise inherit `base._package` and prefix unbundled font
      // names into `packages/<pkg>/<family>`): emit a non-inheriting style.
      if ((base.named.containsKey('height') && !call.named.containsKey('height')) ||
          (base.named.containsKey('package') &&
              !call.named.containsKey('package') &&
              (call.named.containsKey('fontFamily') || call.named.containsKey('fontFamilyFallback')))) {
        return Tok(
          tokens,
          't',
          Call(
            'TextStyle',
            named: {
              'inherit': const Lit('false'),
              'textBaseline': const Lit('TextBaseline.alphabetic'),
              ...call.named,
            },
          ),
          use: use,
        );
      }
      return Tok(tokens, 't', _over(call, base, t), use: use);
    }
    return Tok(tokens, 't', _over(call, _styleCall(parent, emoji, node: parentNode), t), use: use);
  }

  /// Effective Dart string of [c]'s fontFamily, folding `package` into a
  /// `packages/<pkg>/<family>` prefix so a pre-prefixed `_textBase` matches
  /// child calls that state `(fontFamily, package)` separately.
  static String? _effFontFamily(Call c) {
    final f = c.named['fontFamily'];
    if (f == null) return null;
    final fCode = f.render(true);
    final p = c.named['package'];
    if (p != null) {
      final pCode = p.render(true);
      if (fCode.length >= 2 &&
          fCode.startsWith("'") &&
          fCode.endsWith("'") &&
          pCode.length >= 2 &&
          pCode.startsWith("'") &&
          pCode.endsWith("'")) {
        final fam = fCode.substring(1, fCode.length - 1);
        final pkg = pCode.substring(1, pCode.length - 1);
        if (!fam.startsWith('packages/')) return "'packages/$pkg/$fam'";
      }
    }
    return fCode;
  }

  /// Effective Dart string of [c]'s fontFamilyFallback list with `package`
  /// folded into bundled entries when comparing against a pre-prefixed base.
  static String? _effFallbacks(Call c) {
    final fb = c.named['fontFamilyFallback'];
    if (fb == null) return null;
    final p = c.named['package'];
    if (p == null || fb is! ListX) return fb.render(true);
    final pCode = p.render(true);
    if (pCode.length < 2 || !pCode.startsWith("'") || !pCode.endsWith("'")) return fb.render(true);
    final pkg = pCode.substring(1, pCode.length - 1);
    final items = <String>[];
    for (final item in fb.items) {
      final s = item.render(true);
      if (s.length >= 2 && s.startsWith("'") && s.endsWith("'")) {
        final name = s.substring(1, s.length - 1);
        items.add(name.startsWith('packages/') ? s : "'packages/$pkg/$name'");
      } else {
        items.add(s);
      }
    }
    return '[${items.join(', ')}]';
  }

  /// Pre-prefixes a packaged `_textBase` call's `fontFamily` and bundled
  /// `fontFamilyFallback` entries with `'packages/<pkg>/'` and removes its
  /// `package` parameter so Flutter's `TextStyle.merge` (`package ?? _package`)
  /// cannot poison descendant unbundled system fonts (e.g. `Arial`, `.SF NS`).
  static Call _depackageBase(Call c) {
    final p = c.named['package'];
    if (p == null) return c;
    final pCode = p.render(true);
    if (pCode.length < 2 || !pCode.startsWith("'") || !pCode.endsWith("'")) return c;
    final pkg = pCode.substring(1, pCode.length - 1);
    final named = <String, X?>{...c.named}..remove('package');
    if (named['fontFamily'] case final f?) {
      final fCode = f.render(true);
      if (fCode.length >= 2 && fCode.startsWith("'") && fCode.endsWith("'")) {
        final fam = fCode.substring(1, fCode.length - 1);
        if (!fam.startsWith('packages/')) named['fontFamily'] = Lit("'packages/$pkg/$fam'");
      }
    }
    if (named['fontFamilyFallback'] case final ListX fb) {
      named['fontFamilyFallback'] = ListX([
        for (final item in fb.items)
          () {
            final s = item.render(true);
            if (s.length >= 2 && s.startsWith("'") && s.endsWith("'")) {
              final name = s.substring(1, s.length - 1);
              if (!name.startsWith('packages/')) return Lit("'packages/$pkg/$name'");
            }
            return item;
          }(),
      ]);
    }
    return Call('TextStyle', named: named);
  }

  /// Strips `fontFamily`, `package`, and `fontFamilyFallback` from a base
  /// `TextStyle` when bundled and unbundled families are balanced on a page.
  static Call _stripBaseFamily(Call c) {
    final named = <String, X?>{...c.named}
      ..remove('fontFamily')
      ..remove('package')
      ..remove('fontFamilyFallback');
    return Call('TextStyle', named: named);
  }

  /// [call] as it is stated where [over] is merged under it (a span's
  /// parent, the page's DefaultTextStyle): what differs, and the initial
  /// value of what [over] sets and [call] leaves at it (a
  /// `letter-spacing: normal` span in a spaced line is not spaced).
  Call _over(Call call, Call over, Map<String, String> t) {
    if (over.named.containsKey('package') &&
        !call.named.containsKey('package') &&
        (call.named.containsKey('fontFamily') || call.named.containsKey('fontFamilyFallback'))) {
      return Call(
        'TextStyle',
        named: {
          'inherit': const Lit('false'),
          'textBaseline': const Lit('TextBaseline.alphabetic'),
          ...call.named,
        },
      );
    }
    final effFamDiffers = _effFontFamily(call) != _effFontFamily(over);
    final effFbDiffers = _effFallbacks(call) != _effFallbacks(over);
    final named = <String, X?>{
      for (final e in call.named.entries)
        if (e.key != 'package' &&
            (e.key == 'fontFamily'
                ? effFamDiffers
                : e.key == 'fontFamilyFallback'
                ? effFbDiffers
                : !_same(e.value, over.named[e.key])))
          e.key: e.value,
    };
    // A family of the package's is named in it wherever it is stated; one
    // inherited is already.
    if (named.containsKey('fontFamily') && call.named['package'] != null) named['package'] = call.named['package'];
    for (final key in over.named.keys) {
      if (call.named.containsKey(key) || key == 'package') continue;
      if (key == 'decorationColor' || key == 'decorationStyle' || key == 'decorationThickness') continue;
      named[key] = switch (key) {
        'letterSpacing' => nx(0),
        'fontWeight' => const Lit('FontWeight.w400'),
        'fontStyle' => const Lit('FontStyle.normal'),
        'height' => nx(double.parse((_lineHeightPx(t) / (px(t['font-size']) ?? 16)).toStringAsFixed(5))),
        'leadingDistribution' => const Lit('TextLeadingDistribution.even'),
        'decoration' => const Lit('TextDecoration.none'),
        _ => ListX([]),
      };
    }
    return Call('TextStyle', named: named);
  }

  /// The text style most of the page's texts have: the root states it once
  /// (DefaultTextStyle) and each text what it has of its own.
  (Call, Call?)? _pickTextBasePair() {
    const keys = [
      'color',
      '-webkit-text-fill-color',
      'font-family',
      'font-size',
      'font-weight',
      'font-style',
      'font-stretch',
      'line-height',
      'letter-spacing',
      'text-shadow',
      'font-variant-numeric',
      'font-variant-ligatures',
      'font-variant-caps',
      'font-feature-settings',
      'font-variation-settings',
      'font-optical-sizing',
    ];
    const nonRenderedTags = {'option', 'optgroup', 'script', 'style', 'head', 'title', 'meta', 'link'};
    const nonTextInputs = {'checkbox', 'radio', 'range', 'hidden', 'color', 'file'};
    bool isVisibleTextNode(Node n) {
      if (nonRenderedTags.contains(n.tag) || _hidden(n) || _isSrHiddenInput(n)) return false;
      if (n.tag == 'input' && nonTextInputs.contains((n.attrs['type'] ?? '').toLowerCase())) return false;
      return true;
    }

    final visible = [
      for (final n in page.elements)
        if (n.text != null && isVisibleTextNode(n)) n,
    ];
    final pool = visible.isNotEmpty
        ? visible
        : [
            for (final n in page.elements)
              if (n.text != null) n,
          ];
    final counts = <String, (int, Map<String, String>, List<Node>)>{};
    for (final n in pool) {
      final t = n.text!;
      final k = [for (final key in keys) t[key] ?? ''].join('|');
      final prev = counts[k];
      if (prev == null) {
        counts[k] = (1, t, [n]);
      } else {
        prev.$3.add(n);
        counts[k] = (prev.$1 + 1, prev.$2, prev.$3);
      }
    }
    if (counts.isEmpty) return null;
    // Of few styles none says much over another's.
    final base = options.referenceOnly || counts.length < 8
        ? _commonTextStyle(pool, [for (final (count, t, _) in counts.values) (count, t)])
        : _leastStated([for (final (count, t, _) in counts.values) (count, t)]);
    _textBaseRaw = base;
    var lightCall = _styleCall(base, false);
    // When `_textBase` uses a packaged bundled font AND the page also renders
    // any unbundled system font (e.g. `Arial`, `.SF NS`), Flutter's
    // `TextStyle.merge` (`package ?? _package`) would otherwise rewrite every
    // unbundled family into `packages/<pkg>/<family>` (falling back to Ahem!).
    // If bundled nodes strictly outnumber unbundled nodes, pre-prefix the base
    // family (`'packages/<pkg>/<family>'`, no `package:` param) so bundled
    // nodes still inherit cleanly while unbundled nodes merge with `_package ==
    // null`. Otherwise omit `fontFamily`/`package` from `_textBase` altogether.
    var depackageMode = 0; // 0: none, 1: strip family, 2: pre-prefix family
    if (lightCall.named.containsKey('package')) {
      var bundledCount = 0;
      var unbundledCount = 0;
      for (final (count, t, _) in counts.values) {
        final famCall = _styleCall(t, false);
        if (famCall.named.containsKey('package')) {
          bundledCount += count;
        } else if (famCall.named.containsKey('fontFamily') || famCall.named.containsKey('fontFamilyFallback')) {
          unbundledCount += count;
        }
      }
      if (unbundledCount > 0) {
        depackageMode = bundledCount > unbundledCount ? 2 : 1;
        lightCall = depackageMode == 2 ? _depackageBase(lightCall) : _stripBaseFamily(lightCall);
      }
    }
    if (!options.states || !page.stateIndex.containsKey('scheme:dark')) {
      return (lightCall, null);
    }
    final lightColor = base['color'];
    if (lightColor == null) return (lightCall, null);
    // Check if the winning base text color maps consistently to a dark color in
    // `prefers-color-scheme: dark` (e.g. `body { color: var(--ink) }`).
    final darkColors = <String>{};
    var matchedDark = 0;
    final sameLightNodes = [
      for (final n in pool)
        if (n.text?['color'] == lightColor) n,
    ];
    for (final n in sameLightNodes) {
      final d = n.states['scheme:dark'];
      final dc = d?.text?['color'] ?? d?.style['color'];
      if (dc != null && dc != lightColor) {
        darkColors.add(dc);
        matchedDark++;
      }
    }
    if (darkColors.length == 1 && matchedDark * 2 >= sameLightNodes.length) {
      final darkStyle = {...base, 'color': darkColors.single};
      var darkCall = _styleCall(darkStyle, false);
      if (depackageMode == 2) {
        darkCall = _depackageBase(darkCall);
      } else if (depackageMode == 1) {
        darkCall = _stripBaseFamily(darkCall);
      }
      return (lightCall, darkCall);
    }
    return (lightCall, null);
  }

  /// The most frequent of [styles], each with how many texts have it, among
  /// those of the family and the colour most of the texts of [pool] have.
  Map<String, String> _commonTextStyle(List<Node> pool, List<(int, Map<String, String>)> styles) {
    (String, String) pairOf(Map<String, String> t) => (t['font-family'] ?? '', t['color'] ?? '');
    final pairs = <(String, String), int>{};
    for (final n in pool) {
      pairs[pairOf(n.text!)] = (pairs[pairOf(n.text!)] ?? 0) + 1;
    }
    final most = pairs.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    return styles.where((s) => pairOf(s.$2) == most).reduce((a, b) => b.$1 > a.$1 ? b : a).$2;
  }

  /// The style over which [styles], each with how many texts have it, state the
  /// least of their own: of each property, what most of them have. Each states
  /// a property once, however many texts have it, whether it differs from the
  /// root's or takes it back to its initial value. A regular weight and plain
  /// figures are the root's unless clearly fewer have them.
  Map<String, String> _leastStated(List<(int, Map<String, String>)> styles) {
    // Properties a `TextStyle` states together.
    const parts = [
      ['font-family', 'font-stretch'],
      ['color', '-webkit-text-fill-color'],
      ['font-size'],
      ['font-weight', 'font-variation-settings', 'font-optical-sizing'],
      ['font-style'],
      ['letter-spacing'],
      ['font-variant-numeric', 'font-variant-ligatures', 'font-variant-caps', 'font-feature-settings'],
      ['text-shadow'],
    ];
    final base = {...styles.reduce((a, b) => b.$1 > a.$1 ? b : a).$2};
    for (final part in parts) {
      final had = <String, (int, int, Map<String, String>)>{};
      for (final (count, t) in styles) {
        final key = [for (final p in part) t[p] ?? ''].join('|');
        final (n, texts, _) = had[key] ?? (0, 0, t);
        had[key] = (n + 1, texts + count, t);
      }
      var best = had.values.reduce((a, b) => b.$1 > a.$1 || (b.$1 == a.$1 && b.$2 > a.$2) ? b : a);
      bool plain(Map<String, String> t) => switch (part.first) {
        'font-weight' => parseFontWeight(t['font-weight'] ?? '400') == 400,
        'font-variant-numeric' => part.every((p) => const {null, '', 'normal'}.contains(t[p])),
        _ => false,
      };
      if (!plain(best.$3)) {
        final near = had.values.where((v) => plain(v.$3) && v.$1 >= best.$1 * 0.8 - 1);
        if (near.isNotEmpty) best = near.reduce((a, b) => b.$1 > a.$1 ? b : a);
      }
      for (final p in part) {
        final v = best.$3[p];
        v == null ? base.remove(p) : base[p] = v;
      }
    }
    // A line height is stated as a share of the size. One that is `normal` has
    // no value to take another back to: that text states all it has.
    final ratios = <double?, int>{};
    for (final (_, t) in styles) {
      final lh = t['line-height'] ?? 'normal', size = px(t['font-size']) ?? 16;
      final high = lh == 'normal' || size <= 0 ? null : px(lh);
      final r = lh != 'normal' && high == null ? double.tryParse(lh) : (high == null ? null : high / size);
      final key = r == null ? null : double.parse(r.toStringAsFixed(4));
      ratios[key] = (ratios[key] ?? 0) + 1;
    }
    final normal = ratios.remove(null) ?? 0;
    final set = ratios.entries.fold<MapEntry<double, int>?>(
      null,
      (a, e) => a == null || e.value > a.value ? MapEntry(e.key!, e.value) : a,
    );
    if (set == null || set.value <= normal * 6) {
      base['line-height'] = 'normal';
    } else {
      base['line-height'] = '${fmt(set.key * (px(base['font-size']) ?? 16))}px';
    }
    return base;
  }

  /// The family [face] is registered under: its own, or marked with its
  /// files where pages emitted together give it different ones
  /// ([Options.keyedFamilies]) or the guard loads every page's faces at once
  /// ([Options.familyPerPage]).
  String _loadFamily(Face face) => !face.system && (options.familyPerPage || options.keyedFamilies.contains(face.loadFamily))
      ? page.familyKey(face)
      : face.loadFamily;

  /// CSS lists the frontmost shadow first. Flutter draws the list in order.
  X? _textShadows(Map<String, String> t) {
    final shadows = t['text-shadow'];
    if (shadows == null || shadows == 'none') return null;
    final out = <X>[];
    for (final shadow in splitCommas(shadows).reversed) {
      final lengths = <double>[];
      var color = t['color'] ?? '#000000';
      for (final part in splitSpaces(shadow)) {
        if (px(part) case final length?) {
          lengths.add(length);
        } else if (part.toLowerCase() != 'currentcolor') {
          color = part;
        }
      }
      if (lengths.length < 2 || lengths.length > 3) continue;
      final blur = lengths.length == 3 ? lengths[2] : 0.0;
      // Blink paints with sigma = blur / 2. dart:ui encodes a positive
      // Shadow.blurRadius as a sigma with r * 0.57735 + 0.5.
      // For a sigma below 0.5, choose the closer representable sigma.
      final radius = switch (blur) {
        <= 0.5 => null,
        <= 1 => const Lit('double.minPositive'),
        _ => nx((blur / 2 - 0.5) / 0.57735),
      };
      out.add(
        Call(
          'Shadow',
          named: {
            'color': _color(color),
            'offset': lengths[0] == 0 && lengths[1] == 0 ? null : Call('Offset', pos: [nx(lengths[0]), nx(lengths[1])]),
            'blurRadius': radius,
          },
        ),
      );
    }
    return out.isEmpty ? null : ListX(out);
  }

  /// CSS Text Decoration 3 §2: resolve `text-decoration-line` (and its color,
  /// style, and thickness) for [node], checking in-flow ancestor propagation
  /// up to the nearest formatting-context boundary.
  ({X? line, X? color, X? style, X? thickness}) _textDecoration(Node? node, Map<String, String> t) {
    if (node == null) return (line: null, color: null, style: null, thickness: null);
    Node? carrier;
    for (Node? cur = node; cur != null; cur = cur.parent) {
      final raw = cur['text-decoration-line'];
      if (raw != null && raw != 'none') {
        carrier = cur;
        break;
      }
      // CSS Text Decoration 3 §2.1: inline-block/inline-flex/inline-grid/
      // out-of-flow boxes do not receive ancestor text decorations.
      final d = _display(cur);
      if (const {'inline-block', 'inline-flex', 'inline-grid', 'inline-table'}.contains(d) ||
          const {'absolute', 'fixed'}.contains(cur['position']) ||
          (cur['float'] ?? 'none') != 'none') {
        break;
      }
    }
    if (carrier == null) return (line: null, color: null, style: null, thickness: null);
    final tokens = splitSpaces(carrier['text-decoration-line']!);
    final decs = <String>[
      if (tokens.contains('underline')) 'TextDecoration.underline',
      if (tokens.contains('line-through')) 'TextDecoration.lineThrough',
      if (tokens.contains('overline')) 'TextDecoration.overline',
    ];
    if (decs.isEmpty) return (line: null, color: null, style: null, thickness: null);
    final X line = decs.length == 1
        ? Lit(decs.single)
        : Call('TextDecoration.combine', pos: [ListX([for (final d in decs) Lit(d)])], ctorConst: false);
    final rawStyle = carrier['text-decoration-style'];
    final X? decStyle = switch (rawStyle) {
      'double' => const Lit('TextDecorationStyle.double'),
      'dotted' => const Lit('TextDecorationStyle.dotted'),
      'dashed' => const Lit('TextDecorationStyle.dashed'),
      'wavy' => const Lit('TextDecorationStyle.wavy'),
      _ => null,
    };
    X? decColor;
    final rawColor = carrier['text-decoration-color'];
    if (rawColor != null && rawColor != 'currentcolor') {
      final dc = cssColor(rawColor);
      final tc = cssColor(t['color'] ?? '#000000');
      if (dc != null && dc != tc) decColor = _color(rawColor);
    }
    return (line: line, color: decColor, style: decStyle, thickness: null);
  }

  (String family, bool bundled) _resolvedFamily(Map<String, String> t) {
    final res = _resolveFamily(t['font-family']);
    final stretch = stretchOf(t['font-stretch']);
    final faces = _stretched(res.family, stretch, systemOnly: res.systemOnly);
    final family = faces.isEmpty ? res.family : _loadFamily(faces.first);
    // A face the package bundles is named in it; the system's are not.
    final bundled = options.package != null && faces.isNotEmpty && !faces.first.system;
    return (family, bundled);
  }

  /// Plans CSS-like subtree `DefaultTextStyle.merge` cascades for containers
  /// that override inherited `color` or `font-family` for multiple descendant
  /// text nodes. Computed once on the canonical base page so bands and state
  /// variants keep identical widget nesting.
  Map<String, ({bool color, bool family})> _buildCascadePlan() {
    final rootText = _textBaseRaw;
    if (rootText == null || _textBase == null) return const {};
    final plan = <String, ({bool color, bool family})>{};

    String? nodeProp(Node n, String prop) => n.text?[prop] ?? n[prop];

    bool changesTextProp(Node n, String prop) {
      if (prop == 'color' && _changes(n, 'color')) return true;
      final baseVal = nodeProp(n, prop);
      for (final r in n.ranges) {
        final rv = r.text?[prop] ?? r.style[prop];
        if (rv != null && rv != baseVal) return true;
        for (final e in r.states.entries) {
          if (e.key == 'scheme:dark') continue;
          final sv = e.value.text?[prop] ?? e.value.style[prop];
          if (sv != null && sv != (rv ?? baseVal)) return true;
        }
      }
      for (final e in n.states.entries) {
        if (e.key == 'scheme:dark') continue;
        final sv = e.value.text?[prop] ?? e.value.style[prop];
        if (sv != null && sv != baseVal) return true;
      }
      return false;
    }

    bool isCascadeContainer(Node n) {
      final tag = n.tag;
      if (n.id == null || n.parent == null || tag == 'body' || tag == 'html') return false;
      if (tagHooks.contains(tag) || tag == 'svg' || tag == 'img' || n.control != null) return false;
      if (n.elementKids.isEmpty) return false;
      final d = _display(n);
      final isLayout =
          d == 'flex' || d == 'inline-flex' || d == 'grid' || d == 'inline-grid' || d == 'table' || d == 'inline-table';
      if (!isLayout && n.kids.every(_inlineLike)) return false;
      return true;
    }

    bool hasTextLeaf(Node n) =>
        n.control != null || n.kids.any((k) => k is Run && k.text.trim().isNotEmpty);

    int countColorMatches(Node root, int targetColor) {
      var count = 0;
      void scan(Node cur) {
        for (final c in cur.elementKids) {
          final raw = nodeProp(c, 'color');
          if (raw != null && cssColor(raw) != targetColor) continue;
          if (hasTextLeaf(c) && c.text != null && cssColor(c.text!['color'] ?? '#000000') == targetColor) {
            count++;
            if (count >= 2) return;
          }
          scan(c);
          if (count >= 2) return;
        }
      }

      scan(root);
      return count;
    }

    int countFamilyMatches(Node root, String targetFam, bool targetBundled) {
      var count = 0;
      void scan(Node cur) {
        for (final c in cur.elementKids) {
          final rawFam = nodeProp(c, 'font-family');
          if (rawFam != null) {
            final (cf, cb) = _resolvedFamily(c.text ?? {'font-family': rawFam, 'font-stretch': c['font-stretch'] ?? ''});
            if (cf != targetFam || cb != targetBundled) continue;
          }
          if (hasTextLeaf(c) && c.text != null) {
            final (cf, cb) = _resolvedFamily(c.text!);
            if (cf == targetFam && cb == targetBundled) {
              count++;
              if (count >= 2) return;
            }
          }
          scan(c);
          if (count >= 2) return;
        }
      }

      scan(root);
      return count;
    }

    bool siblingHasDifferentProp(Node n, String prop, bool Function(String a, String b) same) {
      final cls = n.attrs['class']?.trim() ?? '';
      if (cls.isEmpty || n.parent == null) return false;
      final nv = nodeProp(n, prop);
      if (nv == null) return false;
      for (final s in n.parent!.elementKids) {
        if (identical(s, n)) continue;
        if (s.tag == n.tag && (s.attrs['class']?.trim() ?? '') == cls) {
          final sv = nodeProp(s, prop);
          if (sv == null || !same(nv, sv)) return true;
        }
      }
      return false;
    }

    void walk(Node n, int? curColor, String curFam, bool curBundled) {
      var nextColor = curColor;
      var nextFam = curFam;
      var nextBundled = curBundled;
      if (isCascadeContainer(n)) {
        var doColor = false;
        var doFamily = false;
        final rawColor = nodeProp(n, 'color');
        if (rawColor != null) {
          final nc = cssColor(rawColor);
          if (nc != null &&
              nc != curColor &&
              !changesTextProp(n, 'color') &&
              !siblingHasDifferentProp(n, 'color', (a, b) => cssColor(a) == cssColor(b)) &&
              countColorMatches(n, nc) >= 2) {
            doColor = true;
            nextColor = nc;
          }
        }
        final rawFam = nodeProp(n, 'font-family');
        if (rawFam != null) {
          final (nf, nb) = _resolvedFamily(n.text ?? {'font-family': rawFam, 'font-stretch': n['font-stretch'] ?? ''});
          if ((nf != curFam || nb != curBundled) &&
              !changesTextProp(n, 'font-family') &&
              !siblingHasDifferentProp(n, 'font-family', (a, b) => _family(a) == _family(b)) &&
              countFamilyMatches(n, nf, nb) >= 2) {
            doFamily = true;
            nextFam = nf;
            nextBundled = nb;
          }
        }
        if (doColor || doFamily) {
          plan[n.id!] = (color: doColor, family: doFamily);
        }
      }
      for (final c in n.elementKids) {
        walk(c, nextColor, nextFam, nextBundled);
      }
    }

    final rootColor = cssColor(rootText['color'] ?? '#000000');
    final (rootFam, rootBundled) = _resolvedFamily(rootText);
    walk(page.root, rootColor, rootFam, rootBundled);
    return plan;
  }

  (Call mergeStyle, Call nextBase, String nextKey)? _pushCascadeTextBase(
    Node n,
    ({bool color, bool family}) cascade,
  ) {
    final base = _textBase;
    if (base == null) return null;
    final mergeNamed = <String, X?>{};
    final nextNamed = <String, X?>{...base.named};
    var colorTag = '';
    var familyTag = '';
    if (cascade.color) {
      final raw = n.text?['color'] ?? n['color'];
      final rawArgb = raw == null ? null : cssColor(raw);
      final clip = _nearestTextClip(n);
      if (raw != null && !(rawArgb != null && (rawArgb >>> 24) == 0 && clip != null && clip.wholeBox)) {
        final cx = _color(raw);
        mergeNamed['color'] = cx;
        nextNamed['color'] = cx;
        colorTag = '${rawArgb ?? raw}';
      }
    }
    if (cascade.family) {
      final rawFam = n.text?['font-family'] ?? n['font-family'];
      if (rawFam != null) {
        final famMap = n.text ?? {'font-family': rawFam, 'font-stretch': n['font-stretch'] ?? ''};
        final res = _resolveFamily(famMap['font-family']);
        final stretch = stretchOf(famMap['font-stretch']);
        final faces = _stretched(res.family, stretch, systemOnly: res.systemOnly);
        final fam = faces.isEmpty ? res.family : _loadFamily(faces.first);
        final bundled = options.package != null && faces.isNotEmpty && !faces.first.system;
        if (base.named.containsKey('package') && !(bundled && options.package != null)) {
          // `DefaultTextStyle.merge` would inherit `base._package` and poison
          // an unbundled system font into `packages/<pkg>/<fam>`; let each
          // descendant emit a non-inheriting `TextStyle` instead.
        } else {
          final famX = Lit(str(fam));
          mergeNamed['fontFamily'] = famX;
          nextNamed['fontFamily'] = famX;
          if (bundled && options.package != null) {
            final pkgX = Lit(str(options.package!));
            mergeNamed['package'] = pkgX;
            nextNamed['package'] = pkgX;
            familyTag = '$fam@${options.package}';
          } else {
            nextNamed.remove('package');
            familyTag = fam;
          }
          final fallbacks = _fontFamilyFallbacks(
            famMap,
            res: res,
            primaryFamily: fam,
            stretch: stretch,
            primaryBundled: bundled,
            emoji: false,
          );
          if (fallbacks.isNotEmpty) {
            final fbX = ListX([for (final fb in fallbacks) Lit(str(fb))]);
            mergeNamed['fontFamilyFallback'] = fbX;
            nextNamed['fontFamilyFallback'] = fbX;
            familyTag = '$familyTag+${fallbacks.join(",")}';
          } else if (base.named.containsKey('fontFamilyFallback')) {
            mergeNamed['fontFamilyFallback'] = ListX([]);
            nextNamed.remove('fontFamilyFallback');
          }
        }
      }
    }
    if (mergeNamed.isEmpty) return null;
    return (
      Call('TextStyle', named: mergeNamed),
      Call('TextStyle', named: nextNamed),
      '$_textBaseKey/$colorTag|$familyTag',
    );
  }

  /// If [node] (or the nearest ancestor declaring `font-size`) uses a viewport-
  /// relative length such as `clamp(36px, 4.6vw, 62px)` whose evaluated px at
  /// this band matches [t]'s `font-size`, return that [Len] so `TextStyle`
  /// emits a continuous responsive expression instead of discrete band steps.
  Len? _fluidFontSize(Node? node, Map<String, String> t) {
    if (node == null) return null;
    final targetPx = px(t['font-size']);
    if (targetPx == null || targetPx < 0) return null;
    for (Node? cur = node; cur != null; cur = cur.parent) {
      final raw = cur['font-size'];
      if (raw == null) continue;
      final l = parseLen(raw);
      if (l != null && l.isFixed && l.viewport) return l;
      return null;
    }
    return null;
  }

  static Lit _applePlatformTernary(double appleValue, double otherValue) {
    final a = double.parse(appleValue.toStringAsFixed(4));
    final o = double.parse(otherValue.toStringAsFixed(4));
    return Lit(
      '!kIsWeb && (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS) ? ${fmt(a)} : ${fmt(o)}',
      k: false,
    );
  }

  /// Resolves CSS `letter-spacing` and AAT `trak` tracking components for [t].
  ///
  /// For unbundled macOS system fonts (e.g. `.SF NS`) in production mode, sets
  /// [appleGated] to true so callers emit a runtime Apple-only platform check
  /// instead of applying macOS AAT tracking on Android/Windows/Linux/Web.
  ({double baseLs, double trak, bool appleGated}) _trackingComponents(Map<String, String> t, {Node? node}) {
    final size = px(t['font-size']) ?? 16.0;
    final lsRaw = t['letter-spacing'];
    final baseLs = lsRaw == null || lsRaw == 'normal' ? 0.0 : (px(lsRaw) ?? 0.0);
    if (t['_no-trak'] == '1') return (baseLs: baseLs, trak: 0.0, appleGated: false);
    // AAT `trak` is a non-linear function of font size (e.g. negative at 15px,
    // positive at 32px in `.SF NS`), so do not freeze a single base-size scalar
    // onto a fluid `clamp()` font size expression.
    if (_fluidFontSize(node, t) != null) return (baseLs: baseLs, trak: 0.0, appleGated: false);
    final face = _face(t);
    if (face == null) return (baseLs: baseLs, trak: 0.0, appleGated: false);
    final rawTrak = fontTracking(face.file, size);
    if (rawTrak.abs() < 1e-4) return (baseLs: baseLs, trak: 0.0, appleGated: false);
    final appleGated = !options.referenceOnly && face.system;
    return (baseLs: baseLs, trak: rawTrak, appleGated: appleGated);
  }

  double _trak(Map<String, String> t, double size, {Node? node}) {
    if (t['_no-trak'] == '1') return 0.0;
    // AAT `trak` is a non-linear function of font size (e.g. negative at 15px,
    // positive at 32px in `.SF NS`), so do not freeze a single base-size scalar
    // onto a fluid `clamp()` font size expression.
    if (_fluidFontSize(node, t) != null) return 0.0;
    final face = _face(t);
    if (face == null) return 0.0;
    // Unbundled macOS system fonts (e.g. /System/Library/Fonts/SFNS.ttf) are not
    // shipped in production packages (`package.dart`); keep compile-time layout
    // estimates cross-platform safe (non-Apple targets omit macOS AAT tracking).
    if (!options.referenceOnly && face.system) return 0.0;
    return fontTracking(face.file, size);
  }

  /// When [fontSize] is fluid (`clamp(..., vw, ...)`) and `letter-spacing` was
  /// written in `em` (which the reader resolves to px per band), detect the
  /// constant `letter-spacing / font-size` ratio across [node]'s responsive
  /// ranges so `letterSpacing` scales continuously with `fontSize`.
  double? _fluidLetterSpacingRatio(Node? node, double size, double ls) {
    if (node == null || size <= 0 || ls == 0) return null;
    final ratio = ls / size;
    for (Node? cur = node; cur != null; cur = cur.parent) {
      if (cur.ranges.isEmpty) {
        if (cur['letter-spacing'] != null) return null;
        continue;
      }
      final samples = <Map<String, String>>[
        if (cur.text != null) cur.text!,
        for (final r in cur.ranges)
          if (r.text != null) r.text!,
      ];
      for (final s in samples) {
        final otherFs = px(s['font-size']);
        final otherLs = s['letter-spacing'] == null || s['letter-spacing'] == 'normal' ? null : px(s['letter-spacing']);
        if (otherFs == null || otherLs == null || otherFs <= 0) continue;
        if ((otherFs - size).abs() > 1.0 && (otherLs - ls).abs() > 0.01) {
          if (((otherLs / otherFs) - ratio).abs() < 1e-4) {
            return double.parse(ratio.toStringAsFixed(5));
          }
        }
      }
      if (cur['letter-spacing'] != null) return null;
    }
    return null;
  }

  /// Whether the file of [face] draws other weights than its own: it has a
  /// `wght` axis, or is not at hand to say.
  bool _weighs(Face face) =>
      options.referenceOnly || fontMetrics(face.file) == null || face.axes.containsKey('wght');

  /// The `fontWeight` to ask [faces] for where the page asks for [weight].
  /// Flutter thickens the glyphs of a file that falls 200 short of what is
  /// asked, where Chrome draws them as they are wherever the face is declared
  /// to have the weight (css-fonts-4 2.5: `font-weight: 100 900` over a file of
  /// one weight, or of an axis that ends lower). Asked for no more than the
  /// file has, Flutter does as well.
  double _unfaked(List<Face> faces, double weight) {
    final face = faces.where((f) => f.variable).firstOrNull;
    if (options.referenceOnly || weight < 600 || face == null || face.system || face.maxWeight < 600) return weight;
    if (!_weighs(face)) return 400;
    final most = math.min(face.maxWeight, face.axes['wght']?.$3 ?? 900.0);
    return math.min(weight, most);
  }

  Call _styleCall(Map<String, String> t, bool emoji, {Node? node}) {
    if (_hidesText(t, node ?? _useNode)) t = _maskTextMap(t, visible: false);
    // These values arrive on the computed text run, bypassing Node.[].
    // Attribute consumption to the closest element that supplied the value.
    for (final property in const [
      'text-shadow', 'font-variant-numeric', 'font-variant-ligatures', 'font-variant-caps',
      'font-feature-settings', 'font-variation-settings', 'font-optical-sizing',
    ]) {
      final value = t[property];
      if (value == null || value == 'normal' || value == 'none' || value == 'auto') continue;
      for (Node? source = node ?? _useNode; source != null; source = source.parent) {
        if (source.style.containsKey(property)) {
          source.readProperties.add(property);
          break;
        }
      }
    }
    final res = _resolveFamily(t['font-family']);
    final size = math.max(0.0, px(t['font-size']) ?? 16.0);
    final fluidFs = _fluidFontSize(node, t);
    final fluidFsX = fluidFs == null ? null : _nonNegLenX(fluidFs);
    final weight = parseFontWeight(t['font-weight'] ?? '400').toDouble();
    final stretch = stretchOf(t['font-stretch']);
    final faces = _stretched(res.family, stretch, systemOnly: res.systemOnly);
    final family = faces.isEmpty ? res.family : _loadFamily(faces.first);
    // A face the package bundles is named in it; the system's are not.
    final bundled = options.package != null && faces.isNotEmpty && !faces.first.system;
    final variable = faces.any((f) => f.variable);
    // For unbundled system fonts in production output, preserve the requested CSS
    // weight so the platform font matcher resolves Bold/Semibold instead of snapping
    // to whichever single index-0 face a macOS .ttc collection happened to list.
    final faceWeight =
        (variable || (!options.referenceOnly && (faces.isEmpty || faces.first.system)))
            ? weight
            : _matchWeight(faces, weight);
    final step = ((_unfaked(faces, faceWeight) / 100).round() * 100).clamp(100, 900);
    final variations = <String, double>{
      for (final (tag, v) in parseFontVariations(t['font-variation-settings'] ?? 'normal')) tag: v,
    };
    if (stretch != 100 && faces.any((f) => f.axes.containsKey('wdth'))) variations.putIfAbsent('wdth', () => stretch);
    // font-optical-sizing: auto sets the optical size to the font size.
    (double, double)? fluidOpszBounds;
    if (t['font-optical-sizing'] != 'none') {
      for (final f in faces) {
        if (f.axes['opsz'] case (final lo, final def, final hi)) {
          if (!variations.containsKey('opsz')) {
            if (fluidFsX != null && lo < hi) {
              fluidOpszBounds = (lo, hi);
              variations['opsz'] = size.clamp(lo, hi).toDouble();
            } else if (size.clamp(lo, hi) != def) {
              variations['opsz'] = size.clamp(lo, hi).toDouble();
            }
          }
          break;
        }
      }
    }
    // Keep 'wght' last: Flutter Web CanvasKit applies only the last axis when
    // multiple FontVariations are present, so putting 'wght' last preserves
    // font weight in web previews while keeping all axes on native renderers.
    if (variable) {
      final w = variations.remove('wght') ?? weight;
      if (faces.any((f) => f.variable && _weighs(f))) variations['wght'] = w;
    }
    final lsRaw = t['letter-spacing'];
    final ls = lsRaw == null || lsRaw == 'normal' ? null : px(lsRaw);
    final tc = _trackingComponents(t, node: node);
    final totalLs = tc.baseLs + tc.trak;
    final fluidLsRatio = (fluidFsX != null && ls != null && ls != 0) ? _fluidLetterSpacingRatio(node, size, ls) : null;
    final variant = [
      t['font-variant-numeric'],
      t['font-variant-ligatures'],
      t['font-variant-caps'],
    ].where((v) => v != null && v != 'normal').join(' ');
    final features = parseFontFeatures(
      variant,
      t['font-feature-settings'] ?? 'normal',
      spaced: ls != null && ls != 0,
    ).split(',').where((f) => f.contains(':')).toList();
    final lhRaw = t['line-height'] ?? 'normal';
    double? height;
    // The emoji face's ascent and descent are the platform's, by size
    // (Chrome on macOS: 18 at 11px, 26 at 16px, 28 at 18px), not its file's.
    // Reference mode delegates to native macOS CoreText via `kTextHeightNone`;
    // production mode emits Chrome's exact ratio so Flutter Web CanvasKit and
    // cross-platform targets preserve exact row/card height without system
    // `Apple Color Emoji`.
    final platformEmoji = lhRaw == 'normal' && _family(t['font-family']) == options.emojiFamily;
    if (lhRaw != 'normal') {
      final l = px(lhRaw);
      height = l != null ? (size > 0 ? l / size : null) : double.tryParse(lhRaw);
    } else if (platformEmoji && !options.referenceOnly) {
      height = size > 0 ? _emojiNormalLineHeight(size) / size : null;
    } else if (_face(t) case final face? when !platformEmoji && size > 0 && _needsNormalHeight(face, size)) {
      // `normal` is the face's ascent, descent and line gap, each rounded
      // (Blink's SimpleFontData), whereas Skia sums the three before rounding
      // (e.g. 11px Arial rounds to 12px in Chrome vs 13px in Skia).
      height = _lineHeightPx(t) / size;
    }
    final italic = (t['font-style'] ?? 'normal').startsWith('italic') || (t['font-style'] ?? '').startsWith('oblique');
    final dec = t['_mask-hidden'] == '1'
        ? (line: null, color: null, style: null, thickness: null)
        : _textDecoration(node, t);
    final effNode = node ?? _useNode;
    final rawColor = t['color'] ?? '#000000';
    final effectiveFill = _effectiveTextFill(t, node: effNode);
    final effectiveArgb = _effectiveTextFillArgb(t, node: effNode);
    final clipInfo = t['_raw-fill'] == '1' ? null : _nearestTextClip(effNode);
    final maskedTransparent =
        effectiveArgb != null && (effectiveArgb >>> 24) == 0 && clipInfo != null && clipInfo.wholeBox;
    final X? colorX;
    if (maskedTransparent) {
      colorX = _color('#ffffff');
    } else if (effectiveFill.fromColor &&
        effectiveFill.value == rawColor &&
        !effectiveFill.value.toLowerCase().contains('currentcolor')) {
      colorX = _color(rawColor);
    } else {
      colorX = effectiveArgb == null ? _color(effectiveFill.value) : _color(_hex(effectiveArgb));
    }
    final fallbacks = _fontFamilyFallbacks(
      t,
      res: res,
      primaryFamily: family,
      stretch: stretch,
      primaryBundled: bundled,
      emoji: emoji,
      lacking: bundled ? _lacking(node, faces.first) : const {},
    );
    final packaged = bundled && _packaged(fallbacks);
    return Call(
      'TextStyle',
      named: {
        'color': colorX,
        'fontFamily': Lit(str(bundled && !packaged ? 'packages/${options.package}/$family' : family)),
        'package': packaged ? Lit(str(options.package!)) : null,
        'fontSize': fluidFsX ?? nx(size),
        'fontWeight': step == 400 ? null : Lit('FontWeight.w$step'),
        'fontStyle': italic ? const Lit('FontStyle.italic') : null,
        'letterSpacing': (fluidLsRatio != null && fluidFsX != null)
            ? Lit('(${fluidFsX.render(false)} * ${fmt(fluidLsRatio)})', k: false)
            : tc.appleGated
            ? _Inline._applePlatformTernary(totalLs, tc.baseLs)
            : (totalLs.abs() < 1e-4 ? null : nx(double.parse(totalLs.toStringAsFixed(4)))),
        'decoration': dec.line,
        'decorationColor': dec.color,
        'decorationStyle': dec.style,
        'decorationThickness': dec.thickness,
        'shadows': _textShadows(t),
        // Text of no size has no share of a line to state; its strut's line
        // height is the line.
        'height': platformEmoji && options.referenceOnly
            ? const Lit('kTextHeightNone')
            : height == null || !height.isFinite
            ? null
            : nx(double.parse(height.toStringAsFixed(5))),
        'leadingDistribution': height == null ? null : const Lit('TextLeadingDistribution.even'),
        'fontFamilyFallback': fallbacks.isEmpty ? null : ListX([for (final fb in fallbacks) Lit(str(fb))]),
        'fontFeatures': features.isEmpty
            ? null
            : ListX([
                for (final f in features)
                  f.endsWith(':1')
                      ? Call('FontFeature', pos: [Lit(str(f.split(':')[0]))])
                      : Call('FontFeature', pos: [Lit(str(f.split(':')[0])), Lit(f.split(':')[1])]),
              ]),
        'fontVariations': variations.isEmpty
            ? null
            : ListX([
                for (final e in variations.entries)
                  Call(
                    'FontVariation',
                    pos: [
                      Lit(str(e.key)),
                      if (e.key == 'opsz' && fluidOpszBounds != null && fluidFsX != null)
                        Lit(
                          '(${fluidFsX.render(false)}).clamp(${fmt(fluidOpszBounds.$1)}, ${fmt(fluidOpszBounds.$2)}).toDouble()',
                          k: false,
                        )
                      else
                        nx(e.value),
                    ],
                  ),
              ]),
      },
    );
  }

  /// Chrome on macOS `Apple Color Emoji` `line-height: normal` box height by
  /// font size (17 at 10px, 18 at 11px, 20 at 12px, 23 at 14px, 26 at 16px,
  /// 28 at 18px, 29 at 20px, 30 at 22px, 32 at 24px, 1.3125× above 24px).
  static double _emojiNormalLineHeight(double size) {
    if (size <= 16) return (size * 1.25).roundToDouble() + (size * 0.375).roundToDouble();
    if (size < 24) return 26 + ((size - 16) * 0.75).roundToDouble() - (size >= 21 && size <= 22 ? 1 : 0);
    return size.roundToDouble() + (size * 0.3125).roundToDouble();
  }

  // SkParagraph rounds the sum. Blink SimpleFontData::PlatformInit rounds
  // each metric before adding. Only state a normal line height when the
  // face's natural SkParagraph line would have a different height.
  bool _needsNormalHeight(Face face, double size) {
    final m = fontMetrics(face.file);
    if (m == null) return false;
    final k = size / m.upem;
    return _tallerOnMac(face.file) ||
        m.lineGap != 0 ||
        ((m.ascent - m.descent) * k).round() != (m.ascent * k).round() + (-m.descent * k).round();
  }

  // Blink rounds the two metrics separately and floors the top half of
  // the leading (FontMetrics::AscentDescentWithHacks, CalculateLeadingSpace).
  // SkParagraph rounds the baseline for paint after distributing leading.
  double _cssBaselineOffset(Map<String, String> t, {bool exact = false, double threshold = 0.68}) {
    final face = _face(t);
    final m = face == null ? null : fontMetrics(face.file);
    if (m == null || face == null) return 0;
    final size = px(t['font-size']) ?? 16;
    final k = size / m.upem;
    final (a, d, _, _) = _fontBox(t);
    final line = _lineHeightPx(t);
    final explicit = (t['line-height'] ?? 'normal') != 'normal' || _needsNormalHeight(face, size);
    final native = explicit ? (line + (m.ascent + m.descent) * k) / 2 : (m.ascent + m.lineGap / 2) * k;
    final blink = a + ((line - a - d) / 2).floor();
    final diff = blink - native;
    return (exact || diff.abs() >= threshold) ? (blink - native.round()).toDouble() : 0;
  }

  bool _needsCssBaseline(Map<String, String> t, {bool onBaseline = false, double threshold = 0.68}) {
    if (_cssBaselineOffset(t, threshold: threshold) != 0) return true;
    if (!onBaseline) return false;
    final face = _face(t);
    final m = face == null ? null : fontMetrics(face.file);
    if (m == null || face == null) return false;
    final size = px(t['font-size']) ?? 16;
    final k = size / m.upem;
    final (a, d, _, _) = _fontBox(t);
    final line = _lineHeightPx(t);
    final explicit = (t['line-height'] ?? 'normal') != 'normal' || _needsNormalHeight(face, size);
    final native = explicit ? (line + (m.ascent + m.descent) * k) / 2 : (m.ascent + m.lineGap / 2) * k;
    final blink = a + ((line - a - d) / 2).floor();
    return (blink - native).abs() >= 0.35;
  }
}

/// White space in one inline formatting context as css-text-3 4.1.1
/// collapses it, written into the strings: each run of collapsible spaces
/// one space, none after another across inline boxes, none at the start of
/// the flow or after a break, none at its end.
class _Spaces {
  /// Whether what came before ends in a collapsible space, or nothing has.
  bool _after = true;

  /// The last text written, the list it is in and its string, while it
  /// ends in a collapsible space.
  (List<X>, Call, String)? _open;

  /// [s] of a run whose `white-space` is [ws], collapsed.
  String run(String s, String ws) {
    final collapse = ws == 'normal' || ws == 'nowrap' || ws == 'pre-line';
    if (!collapse) {
      if (s.isNotEmpty) content();
      return s;
    }
    s = ws == 'pre-line'
        ? s.replaceAll(RegExp(r'[ \t\f\r]+'), ' ').replaceAll(RegExp(r' ?\n ?'), '\n')
        : s.replaceAll(RegExp(r'[ \t\n\r\f]+'), ' ');
    if (_after && s.startsWith(' ')) s = s.substring(1);
    if (s.isEmpty) return s;
    _after = s.endsWith(' ') || s.endsWith('\n');
    return s;
  }

  /// Records [call], [text] just written into [list] after [run].
  void wrote(List<X> list, Call call, String text) => _open = _after && text.endsWith(' ') ? (list, call, text) : null;

  /// Something not white space came: an atom, preserved text.
  void content() {
    _after = false;
    _open = null;
  }

  /// A forced break: the next line starts here, and the space before it
  /// ends a line.
  void lineStart() {
    _trimOpen();
    _after = true;
  }

  /// The flow's end: a space at it ends the last line.
  void end() => _trimOpen();

  void _trimOpen() {
    final open = _open;
    _open = null;
    if (open == null) return;
    final (list, call, text) = open;
    if (text.length == 1) {
      list.remove(call);
    } else {
      call.pos[0] = Lit(str(text.substring(0, text.length - 1)));
    }
  }
}
