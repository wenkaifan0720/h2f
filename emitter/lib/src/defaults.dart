/// What a named argument is when a call leaves it out, for the widgets the
/// emitter writes: css_box's constructor defaults (read from its source) and
/// Flutter's. An argument not listed here defaults to null.
library;

const Map<String, Map<String, String>> argDefaults = {
  'StateToggle': {'action': "'toggle'"},
  'HtmlDateField': {'expand': 'false'},
  'HtmlDatePickerIcon': {'size': '14'},
  'HtmlCheckbox': {'enabled': 'true'},
  'HtmlRadio': {'enabled': 'true'},
  'HtmlRangeInput': {
    'min': '0',
    'max': '100',
    'step': '1',
    'thumbSize': '18',
    'solidThumb': 'false',
    'paintTrackAtRest': 'false',
    'paintTrackOnDrag': 'true',
  },
  'StateOwner': {
    'hover': 'false',
    'press': 'false',
    'focus': 'false',
    'within': 'false',
    'motion': 'const {}',
    'cursor': 'MouseCursor.defer',
  },
  'StickyBlock': {'inset': 'EdgeInsets.zero'},
  'MultiColumn': {'lines': 'const []', 'orphans': '2', 'widows': '2', 'gap': '0', 'end': '0', 'spaces': '<double>[]'},
  'FlexLine': {
    'direction': 'Axis.horizontal',
    'reverse': 'false',
    'mainAxisAlignment': 'MainAxisAlignment.start',
    'crossAxisAlignment': 'CrossAxisAlignment.stretch',
    'spacing': '0',
    'wrap': 'false',
    'runSpacing': '0',
    'reverseLines': 'false',
    'balance': 'false',
    'lineCount': '1',
    'textDirection': 'TextDirection.ltr',
    'safeMainAxis': 'false',
    'safeCrossAxis': 'false',
    'textBaseline': 'TextBaseline.alphabetic',
    'liftScope': 'false',
  },
  'Lifted': {'z': '1'},
  'SnappedBackground': {'beforeScale': 'false', 'snap': 'true'},
  'SnappedPicture': {'fit': 'BoxFit.fill', 'alignment': 'Alignment.center'},
  'FlexCell': {
    'grow': '0',
    'shrink': '1',
    'margin': 'EdgeInsets.zero',
    'marginShare': 'EdgeInsets.zero',
    'autoMargin': 'AutoEdges.none',
    'frame': 'EdgeInsets.zero',
    'frameFraction': 'EdgeInsets.zero',
    'marginFraction': 'EdgeInsets.zero',
    'safe': 'false',
    'clips': 'false',
    'compressible': 'false',
    'z': '0',
    'widthFromHeight': 'false',
  },
  'Tracks': {
    'columns': 'const []',
    'rows': 'const []',
    'flow': 'TrackFlow.row',
    'autoColumns': 'const [TrackSize.auto]',
    'autoRows': 'const [TrackSize.auto]',
    'spacing': '0',
    'runSpacing': '0',
    'align': 'CellAlign.stretch',
    'justify': 'CellAlign.stretch',
    'subgridRows': 'false',
    'subgridColumns': 'false',
    'subgridFrame': 'EdgeInsets.zero',
    'containerPadding': 'EdgeInsets.zero',
  },
  'TrackCell': {
    'columnSpan': '1',
    'rowSpan': '1',
    'margin': 'EdgeInsets.zero',
    'autoMargin': 'AutoEdges.none',
    'marginShare': 'EdgeInsets.zero',
    'z': '0',
    'clips': 'false',
    'compressible': 'false',
    'room': 'false',
    'positioned': 'false',
    'subgrid': 'false',
    'atHeight': 'false',
  },
  'InlineFlow': {
    'textAlign': 'TextAlign.start',
    'textIndent': '0',
    'tabSize': '8',
    'whiteSpace': 'WhiteSpace.normal',
    'wordBreak': 'WordBreak.normal',
    'overflowWrap': 'OverflowWrap.normal',
    'ellipsis': 'false',
    'ellipsisText': '\'\\u2026\'',
    'textWrap': 'TextWrapStyle.auto',
    'children': 'const []',
  },
  'InlineBox': {
    'verticalAlign': 'VerticalAlign.baseline',
    'padding': 'EdgeInsets.zero',
    'margin': 'EdgeInsets.zero',
    'opacity': '1',
    'blendMode': 'BlendMode.srcOver',
    'offset': 'Offset.zero',
    'offsetShare': '0',
    'children': 'const []',
  },
  'InlineAtom': {
    'verticalAlign': 'VerticalAlign.baseline',
    'margin': 'EdgeInsets.zero',
    'ownBaseline': 'true',
    'opacity': '1',
  },
  'Stack': {'alignment': 'AlignmentDirectional.topStart', 'fit': 'StackFit.loose', 'clipBehavior': 'Clip.hardEdge'},
  'Align': {'alignment': 'Alignment.center'},
  'ClipRRect': {'borderRadius': 'BorderRadius.zero', 'clipBehavior': 'Clip.antiAlias'},
  'ClipRect': {'clipBehavior': 'Clip.hardEdge'},
  'DecoratedBox': {'position': 'DecorationPosition.background'},
  'Row': {
    'mainAxisAlignment': 'MainAxisAlignment.start',
    'crossAxisAlignment': 'CrossAxisAlignment.center',
    'mainAxisSize': 'MainAxisSize.max',
    'verticalDirection': 'VerticalDirection.down',
    'clipBehavior': 'Clip.none',
    'spacing': '0',
  },
  'Column': {
    'mainAxisAlignment': 'MainAxisAlignment.start',
    'crossAxisAlignment': 'CrossAxisAlignment.center',
    'mainAxisSize': 'MainAxisSize.max',
    'verticalDirection': 'VerticalDirection.down',
    'clipBehavior': 'Clip.none',
    'spacing': '0',
  },
  'Flex': {
    'mainAxisAlignment': 'MainAxisAlignment.start',
    'crossAxisAlignment': 'CrossAxisAlignment.center',
    'mainAxisSize': 'MainAxisSize.max',
    'verticalDirection': 'VerticalDirection.down',
    'clipBehavior': 'Clip.none',
    'spacing': '0',
  },
  'Wrap': {
    'direction': 'Axis.horizontal',
    'alignment': 'WrapAlignment.start',
    'spacing': '0',
    'runAlignment': 'WrapAlignment.start',
    'runSpacing': '0',
    'crossAxisAlignment': 'WrapCrossAlignment.start',
    'verticalDirection': 'VerticalDirection.down',
    'clipBehavior': 'Clip.none',
  },
  'Flexible': {'flex': '1', 'fit': 'FlexFit.loose'},
  'OverflowBox': {'alignment': 'Alignment.center', 'fit': 'OverflowBoxFit.max'},
  'SingleChildScrollView': {
    'scrollDirection': 'Axis.vertical',
    'reverse': 'false',
    'clipBehavior': 'Clip.hardEdge',
  },
  'EdgeInsets.only': {'left': '0', 'top': '0', 'right': '0', 'bottom': '0'},
  'EdgeInsets.symmetric': {'horizontal': '0', 'vertical': '0'},
  'BoxConstraints': {'minWidth': '0', 'maxWidth': 'double.infinity', 'minHeight': '0', 'maxHeight': 'double.infinity'},
  'Expanded': {'flex': '1'},
  'BoxDecoration': {'shape': 'BoxShape.rectangle'},
  'LinearGradient': {'begin': 'Alignment.centerLeft', 'end': 'Alignment.centerRight', 'tileMode': 'TileMode.clamp'},
  'RadialGradient': {'center': 'Alignment.center', 'radius': '0.5', 'tileMode': 'TileMode.clamp'},
  'BoxShadow': {'color': 'Color(0xFF000000)', 'offset': 'Offset.zero', 'blurRadius': '0', 'spreadRadius': '0'},
  'BorderSide': {'color': 'Color(0xFF000000)', 'width': '1', 'style': 'BorderStyle.solid'},
  'SvgPicture.string': {'fit': 'BoxFit.contain', 'alignment': 'Alignment.center'},
  'Image': {'alignment': 'Alignment.center'},
  'Transform.rotate': {'alignment': 'Alignment.center'},
  'Transform.scale': {'alignment': 'Alignment.center'},
  'Blend': {'opacity': '1'},
  'InsetClip': {'px': 'EdgeInsets.zero'},
  'RoundInsetClip': {
    'px': 'EdgeInsets.zero',
    'share': 'EdgeInsets.zero',
    'borderRadius': 'BorderRadius.zero',
    'borderRadiusShare': 'BorderRadius.zero',
  },
  'ClipBox': {
    'horizontal': 'true',
    'vertical': 'true',
    'floors': 'true',
    'scrollsHorizontally': 'false',
    'scrollsVertically': 'false',
    'takesPointer': 'true',
  },
  'DashedBorder': {
    'top': 'BorderSide.none',
    'right': 'BorderSide.none',
    'bottom': 'BorderSide.none',
    'left': 'BorderSide.none',
    'dotted': 'false',
  },
  'AutoEdges': {'left': 'false', 'right': 'false', 'top': 'false'},
  'FloatFlow': {'nested': 'false', 'floatsOut': 'false'},
  'FloatSlot': {
    'float': 'FloatSide.none',
    'clear': 'FloatClear.none',
    'bfc': 'false',
    'margin': 'EdgeInsets.zero',
    'marginShare': 'EdgeInsets.zero',
    'autoLeft': 'false',
    'autoRight': 'false',
    'contentBox': 'false',
    'frame': 'EdgeInsets.zero',
    'frameShare': 'EdgeInsets.zero',
    'onLine': 'false',
    'lifted': 'false',
  },
  'FractionalWidth': {
    'offset': '0',
    'minOffset': '0',
    'maxOffset': '0',
    'alignment': 'AlignmentDirectional.topStart',
    'fill': 'true',
  },
  'FractionalConstraints': {
    'minOffset': '0',
    'maxOffset': '0',
    'otherMaxOffset': '0',
    'otherMaxLarger': 'false',
    'compressible': 'false',
    'textDirection': 'TextDirection.ltr',
  },
  'GlyphBackgroundSpan': {
    'widthFactor': '1',
    'heightFactor': '1',
    'width': '0',
    'height': '0',
    'x': '0',
    'y': '0',
    'dx': '0',
    'dy': '0',
    'repeatX': 'false',
    'repeatY': 'false',
    'roundX': 'false',
    'roundY': 'false',
    'keepsRatio': 'false',
    'border': 'EdgeInsets.zero',
    'borderColor': 'const Color(0x00000000)',
  },
  'GradientBand': {
    'x': '0',
    'y': '0',
    'dx': '0',
    'dy': '0',
    'repeatX': 'false',
    'repeatY': 'false',
    'spaceX': 'false',
    'spaceY': 'false',
    'clipInset': 'false',
  },
  'GradientOval': {
    'x': '0',
    'xShare': '0.5',
    'y': '0',
    'yShare': '0.5',
    'extent': 'OvalExtent.farthestCorner',
    'circle': 'false',
  },
  'InlineFrameSpan': {'insets': 'EdgeInsets.zero', 'margin': 'EdgeInsets.zero'},
  'Inset': {
    'shares': 'EdgeInsets.zero',
    'mostShares': 'EdgeInsets.zero',
    'room': 'false',
    'fits': 'false',
    'ofRoom': 'false',
    'keepsHeight': 'false',
  },
  'LineBox': {'keepWords': 'true', 'anywhere': 'false', 'reverseLines': 'false'},
  'PictureTile': {
    'x': '0',
    'y': '0',
    'dx': '0',
    'dy': '0',
    'repeatX': 'true',
    'repeatY': 'true',
    'roundX': 'false',
    'roundY': 'false',
    'spaceX': 'false',
    'spaceY': 'false',
    'hole': 'false',
    'luminance': 'false',
    'inset': 'EdgeInsets.zero',
  },
  'RatioBox': {'oneLine': 'false'},
  'ScrollBox': {'vertical': 'false', 'horizontal': 'false', 'takesPointer': 'true'},
  'ClipPoint': {'x': '0', 'xShare': '0', 'y': '0'},
  'ShrinkWidth': {'roomOffset': '0', 'capOffset': '0', 'spill': 'false', 'spillAlign': '-1', 'atHeight': 'false'},
  'Spill': {'fill': 'false', 'floor': 'false'},
  'Sticky': {'margin': 'EdgeInsets.zero'},
  'TableBand': {'row': '0', 'column': '0'},
  'TableSlot': {'rowSpan': '1', 'colSpan': '1', 'align': 'TableAlign.baseline', 'z': '0'},
  'TableBox': {'spacing': 'Size.zero', 'fixed': 'false'},
  'CssBackdropFilter': {'sigma': '0'},
};

/// The `package:css_box/css_box.dart` exports (css_box 0.2): the widgets,
/// values and enums of a responsive page.
const cssBoxCoreNames = <String>{
  'FaceMetrics',
  'Blend',
  'CanvasFiltered',
  'ClippedBackdropBlur',
  'CssBackdropFilter',
  'LastBaseline',
  'MiddleBaseline',
  'TopBaseline',
  'ClipBox',
  'InsetClip',
  'RoundInsetClip',
  'Compressible',
  'MinContentWidth',
  'DashedBorder',
  'AutoEdges',
  'edgeSpan',
  'FixedLayer',
  'NaturalSize',
  'Inset',
  'LayeredDecoration',
  'Lifted',
  'LineBox',
  'MiteredBorder',
  'FlexCell',
  'FlexKeyword',
  'FlexLine',
  'FractionalConstraints',
  'FractionalWidth',
  'GradientAngle',
  'GradientBand',
  'GradientOval',
  'GradientStripe',
  'LengthStopsGradient',
  'LengthStopsRadialGradient',
  'OvalExtent',
  'GlyphBackgroundSpan',
  'GlyphBackgrounds',
  'InlineAtom',
  'InlineBox',
  'InlineBreak',
  'InlineFlow',
  'InlineFont',
  'InlineNode',
  'InlineText',
  'OverflowWrap',
  'TextWrapStyle',
  'VerticalAlign',
  'VerticalAlignKeyword',
  'WhiteSpace',
  'WordBreak',
  'PictureTile',
  'RatioBox',
  'ScrollBox',
  'InnerShadow',
  'OuterShadow',
  'ClipPoint',
  'PolygonClip',
  'ShrinkWidth',
  'Spill',
  'Sticky',
  'StickyBlock',
  'TableAlign',
  'TableBand',
  'TableBox',
  'TableCaptions',
  'TableShift',
  'TableSlot',
  'CellAlign',
  'TrackCell',
  'TrackContent',
  'TrackFlow',
  'TrackSize',
  'Tracks',
};

/// The `package:css_box/legacy.dart` exports (css_box 0.2): floats, multi-column
/// blocks and the pixel-snapped boxes of a reference print.
const cssBoxLegacyNames = <String>{
  'DocumentExtent',
  'FloatClear',
  'FloatFlow',
  'FloatSide',
  'FloatSlot',
  'FloatText',
  'FloatWidth',
  'InlineFrameSpan',
  'MultiColumn',
  'SnappedBackground',
  'SnappedClipRRect',
  'SnappedPicture',
};

/// Everything the emitter may call from css_box, whichever library exports it.
const cssBoxNames = <String>{...cssBoxCoreNames, ...cssBoxLegacyNames};

final _dartIdentifier = RegExp(r'(?<!\.)\b[A-Za-z_]\w*\b');

/// Strips Dart comments (including nested `/* ... */` block comments) and string
/// literals from [source] for identifier scans.
String stripDartStringsAndComments(String source) {
  final out = StringBuffer();
  final n = source.length;
  var i = 0;
  while (i < n) {
    final c = source.codeUnitAt(i);
    // Line comment: `// ... \n`
    if (c == 0x2F /* / */ && i + 1 < n && source.codeUnitAt(i + 1) == 0x2F /* / */) {
      i += 2;
      while (i < n && source.codeUnitAt(i) != 0x0A /* \n */) {
        i++;
      }
      out.write(' ');
      continue;
    }
    // Nested block comment: `/* ... /* ... */ ... */`
    if (c == 0x2F /* / */ && i + 1 < n && source.codeUnitAt(i + 1) == 0x2A /* * */) {
      i += 2;
      var depth = 1;
      while (i < n && depth > 0) {
        final cc = source.codeUnitAt(i);
        if (cc == 0x2F /* / */ && i + 1 < n && source.codeUnitAt(i + 1) == 0x2A /* * */) {
          depth++;
          i += 2;
        } else if (cc == 0x2A /* * */ && i + 1 < n && source.codeUnitAt(i + 1) == 0x2F /* / */) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      out.write(' ');
      continue;
    }
    // Raw or standard single/triple-quoted string literals.
    final isRaw =
        c == 0x72 /* r */ &&
        i + 1 < n &&
        (source.codeUnitAt(i + 1) == 0x27 /* ' */ || source.codeUnitAt(i + 1) == 0x22 /* " */);
    if (isRaw || c == 0x27 /* ' */ || c == 0x22 /* " */) {
      if (isRaw) i++;
      final q = source.codeUnitAt(i);
      final triple = i + 2 < n && source.codeUnitAt(i + 1) == q && source.codeUnitAt(i + 2) == q;
      i += triple ? 3 : 1;
      while (i < n) {
        final sc = source.codeUnitAt(i);
        if (!isRaw && sc == 0x5C /* \ */) {
          i += i + 1 < n ? 2 : 1;
          continue;
        }
        if (triple) {
          if (sc == q && i + 2 < n && source.codeUnitAt(i + 1) == q && source.codeUnitAt(i + 2) == q) {
            i += 3;
            break;
          }
        } else {
          if (sc == q) {
            i++;
            break;
          }
          if (sc == 0x0A /* \n */) break;
        }
        i++;
      }
      out.write(' ');
      continue;
    }
    out.writeCharCode(c);
    i++;
  }
  return out.toString();
}

/// The `css_box` imports a Dart file of [source] needs, in directive order: each
/// library only when the code names one of its symbols. Comments and string
/// literals are skipped, so text like `'Latest 20 Tracks'` leaves no unused
/// import.
List<String> cssBoxImportsFor(String source) {
  final used = {for (final m in _dartIdentifier.allMatches(stripDartStringsAndComments(source))) m[0]!};
  return [
    if (used.any(cssBoxCoreNames.contains)) "import 'package:css_box/css_box.dart';",
    if (used.any(cssBoxLegacyNames.contains)) "import 'package:css_box/legacy.dart';",
  ];
}

final _formControlCtorRx = RegExp(
  r'(?<!\.)\b(?:HtmlCheckbox|HtmlDateField|HtmlDatePickerIcon|HtmlRadio|HtmlTextInput|HtmlRangeInput|HtmlSelect|HtmlSelectValue)\s*\(',
);

/// Whether Dart [source] invokes any emitted form-control widget outside
/// comments and string literals.
bool usesFormControlCode(String source) => _formControlCtorRx.hasMatch(stripDartStringsAndComments(source));
