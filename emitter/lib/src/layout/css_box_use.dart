part of '../emitter.dart';

/// What each css_box widget in the code is there for (M1): the emit stats
/// count the css_box widgets a page's code calls, each under the reason it
/// is css_box rather than a built-in widget.
extension _CssBoxUse on Emitter {
  /// [c], a css_box widget, with the reason it is one, for the emit stats
  /// ([_countCssBox]).
  Call _cssBox(Call c, String why) => c..why = why;

  /// The reason of a widget that [n] is only as another width band has it so
  /// ([_forceFlexLineIds]): that band's own, of those [whys] tell.
  String _acrossBands(Expando<String> whys, Node n) {
    final why = whys[_origin[n.id] ?? n];
    return why == null ? 'cross-band-forced' : 'cross-band-forced: $why';
  }

  /// What this lowering does where larger text or a narrower window and Chrome
  /// ask for different things.
  LayoutPolicyRules get _policy => _policies[this] ??= LayoutPolicyConfig.rulesFor(referenceOnly: options.referenceOnly);
  static final _policies = Expando<LayoutPolicyRules>('layout policy');

  /// Whether a line of text is as high as its `TextStyle.height` makes it, to
  /// the whole pixel.
  bool get _wholeLines => _policy.lineHeight == LineHeightRule.textStyle;

  /// Counts the css_box widgets the page's code calls into [Stats.cssBox],
  /// each under its name and the reason it is css_box: the one recorded
  /// where it was made ([_cssBox]), or its widget's own ([_cssBoxDefault]).
  void _countCssBox() {
    void count(X? x) {
      switch (x) {
        case Ref r:
          if (r.call != null) {
            count(r.call);
          } else {
            count(r.body);
          }
        case Call c:
          if (cssBoxNames.contains(c.name)) {
            final key = '${c.name}: ${c.why ?? _cssBoxDefault[c.name] ?? 'untagged'}';
            stats.cssBox[key] = (stats.cssBox[key] ?? 0) + 1;
          }
          c.pos.forEach(count);
          c.named.values.forEach(count);
        case ListX l:
          l.items.forEach(count);
        case Named nm:
          count(nm.inner);
        case Fn f:
          count(f.body);
        case Then t:
          count(t.target);
        case Pick p:
          for (final (_, v) in p.runs) {
            count(v);
          }
        case Cond c:
          count(c.item);
        case ForX f:
          if (f.data != null) count(f.data);
          count(f.body);
        case RecordX r:
          for (final (_, v) in r.fields) {
            count(v);
          }
        default:
      }
    }

    count(_tree);
    for (final d in _defs) {
      count(d.body);
    }
  }

  /// Each css_box widget that has one use, and what it is. Those a built-in
  /// widget does the work of on another page (`FlexLine`, `Tracks`, `TableBox`,
  /// `InlineFlow`, `ShrinkWidth`, `RatioBox`, `FractionalConstraints`) are not in
  /// it: their makers say what of this page asks for them. A `LineBox` with no
  /// reason of its own is one text made to match another copy of it.
  static const _cssBoxDefault = {
    'LineBox': 'cross-band-forced', 'AutoEdges': 'an auto margin', 'InlineFont': 'the font of a line', //
    'InlineText': 'lines of inline boxes', 'InlineBox': 'an inline box', 'InlineAtom': 'an inline-block',
    'FloatFlow': 'floats', 'FloatSlot': 'a float', 'FloatText': 'text round floats',
    'MinContentWidth': 'a min-content width',
    'Compressible': 'a picture of a percentage width', 'NaturalSize': 'a picture sized before it arrives',
    'PictureTile': 'a background tile', 'Blend': 'mix-blend-mode', 'CanvasFiltered': 'a filter',
    'GlyphBackgrounds': 'background-clip: text', 'Sticky': 'position: sticky', 'StickyBlock': 'position: sticky',
    'FixedLayer': 'position: fixed', 'TableBand': 'a table', 'TableSlot': 'a table', 'TableShift': 'a table cell',
    'TableCaptions': 'a table caption', 'MultiColumn': 'multi-column', //
    'ScrollBox': 'a scroller', 'Spill': 'overflow', 'ClipBox': 'overflow: clip', 'Inset': 'a percentage inset',
    'FractionalWidth': 'a percentage size',
    'MiddleBaseline': 'a baseline', 'TopBaseline': 'a baseline', 'LastBaseline': 'a baseline',
    'DocumentExtent': 'the document extent', 'InnerShadow': 'an inset shadow',
    'ClippedBackdropBlur': 'a clipped backdrop blur', 'CssBackdropFilter': 'a backdrop blur',
    'LayeredDecoration': 'layered decorations', 'SnappedBackground': 'a background on whole pixels',
    'SnappedClipRRect': 'a rounded overflow clip on whole pixels',
    'SnappedPicture': 'a picture on whole pixels', 'Lifted': 'a stacking context lifted out of its item',
  };
}
