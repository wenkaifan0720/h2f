part of '../emitter.dart';

/// What each css_box widget in the code is there for (M1): the emit stats
/// count the css_box widgets a page's code calls, each under the reason it
/// is css_box rather than a built-in widget.
extension _CssBoxUse on Emitter {
  /// [c], a css_box widget, with the reason it is one, for the emit stats
  /// ([_countCssBox]).
  Call _cssBox(Call c, String why) => c..why = why;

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
            final key = '${c.name}: ${c.why ?? _cssBoxDefault[c.name] ?? 'css_box'}';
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

  /// Each css_box widget, and what it is there for where its maker says no
  /// more.
  static const _cssBoxDefault = {
    'FlexLine': 'a flex line', 'FlexCell': 'a flex item', 'Tracks': 'a grid', 'TrackCell': 'a grid item', //
    'InlineFlow': 'lines of inline boxes', 'LineBox': 'a line of inline boxes', 'InlineFrame': 'an inline box',
    'InlineFrames': 'inline boxes', 'IndentedText': 'text-indent', 'Pretty': 'text-wrap: pretty',
    'FloatFlow': 'floats', 'FloatSlot': 'a float', 'FloatText': 'text round floats',
    'ShrinkWidth': 'a fit-content width', 'MinContentWidth': 'a min-content width', 'FixedWidth': 'a width keyword',
    'RatioBox': 'aspect-ratio', 'Compressible': 'a picture of a percentage width',
    'NaturalSize': 'a picture sized before it arrives', 'PictureTile': 'a background tile', 'TileMask': 'a mask tile',
    'MaskLayers': 'mask layers', 'Blend': 'mix-blend-mode', 'CanvasFiltered': 'a filter',
    'GlyphBackgrounds': 'background-clip: text', 'Sticky': 'position: sticky', 'StickyBlock': 'position: sticky',
    'StickyPort': 'position: sticky', 'SectionPin': 'position: sticky', 'FixedLayer': 'position: fixed',
    'TableBand': 'a table', 'TableSlot': 'a table', 'TableShift': 'a table cell', 'TableBox': 'a table',
    'TableCaptions': 'a table caption', 'MultiColumn': 'multi-column', 'Balance': 'balanced wrapping',
    'ScrollBox': 'a scroller', 'Spill': 'overflow', 'ClipBox': 'overflow: clip', 'AlignBox': 'an alignment',
    'Inset': 'a percentage inset', 'FloorBox': 'a least size', 'LooseHeight': 'a height', //
    'FractionalWidth': 'a percentage size', 'FractionalConstraints': 'a percentage size',
    'FractionalHeight': 'a percentage size', 'FractionalMinHeight': 'a percentage size', 'KeywordClamp': 'clamp()',
    'BlockEllipsis': 'line clamp', 'LineClamp': 'line clamp', 'ClampedBlock': 'line clamp',
    'SpotScope': 'states', 'SpotMark': 'states', 'SpotArea': 'states', 'SpotText': 'states', 'SpotShift': 'states',
    'PressWhereDrawn': 'a press area', 'EdgeBaseline': 'a baseline', 'MiddleBaseline': 'a baseline',
    'TopBaseline': 'a baseline', 'LastBaseline': 'a baseline', 'DocumentExtent': 'the document extent',
    'OffsetSpans': 'offset text',
    'InlineText': 'lines of inline boxes', 'InlineBox': 'an inline box', 'InnerShadow': 'an inset shadow',
    'ClippedBackdropBlur': 'a clipped backdrop blur', 'SnappedBackground': 'a background on whole pixels',
    'SnappedClipRRect': 'a rounded overflow clip on whole pixels',
    'SnappedPicture': 'a picture on whole pixels', 'Lifted': 'a stacking context lifted out of its item',
  };
}
