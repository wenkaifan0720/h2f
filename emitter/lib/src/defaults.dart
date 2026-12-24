/// What a named argument is when a call leaves it out, for the constructors the
/// emitter writes: css_box's and Flutter's, read from their source.
library;

/// The defaults of a constructor, by argument. A constructor with a row has all
/// of its own there: an argument the row leaves out is null when a call does, or
/// one no call can. Of a constructor with no row nothing is known.
///
/// `reliability_fuzzer_h6_test.dart` reads them against the sources.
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
    'fieldOrder': '0',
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
  'MultiColumn': {
    'lines': 'const []',
    'orphans': '2',
    'widows': '2',
    'gap': '0',
    'end': '0',
    'spaces': '<double>[]',
    'children': 'const []',
  },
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
    'children': 'const []',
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
    'children': 'const []',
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
    'ellipsisText': "'\\u2026'",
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
  'Stack': {
    'alignment': 'AlignmentDirectional.topStart',
    'fit': 'StackFit.loose',
    'clipBehavior': 'Clip.hardEdge',
    'children': 'const []',
  },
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
    'children': 'const []',
  },
  'Column': {
    'mainAxisAlignment': 'MainAxisAlignment.start',
    'crossAxisAlignment': 'CrossAxisAlignment.center',
    'mainAxisSize': 'MainAxisSize.max',
    'verticalDirection': 'VerticalDirection.down',
    'clipBehavior': 'Clip.none',
    'spacing': '0',
    'children': 'const []',
  },
  'Flex': {
    'mainAxisAlignment': 'MainAxisAlignment.start',
    'crossAxisAlignment': 'CrossAxisAlignment.center',
    'mainAxisSize': 'MainAxisSize.max',
    'verticalDirection': 'VerticalDirection.down',
    'clipBehavior': 'Clip.none',
    'spacing': '0',
    'children': 'const []',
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
    'children': 'const []',
  },
  'Flexible': {'flex': '1', 'fit': 'FlexFit.loose'},
  'OverflowBox': {'alignment': 'Alignment.center', 'fit': 'OverflowBoxFit.max'},
  'SingleChildScrollView': {
    'scrollDirection': 'Axis.vertical',
    'reverse': 'false',
    'clipBehavior': 'Clip.hardEdge',
    'dragStartBehavior': 'DragStartBehavior.start',
    'hitTestBehavior': 'HitTestBehavior.opaque',
  },
  'EdgeInsets.only': {'left': '0', 'top': '0', 'right': '0', 'bottom': '0'},
  'EdgeInsets.symmetric': {'horizontal': '0', 'vertical': '0'},
  'BoxConstraints': {'minWidth': '0', 'maxWidth': 'double.infinity', 'minHeight': '0', 'maxHeight': 'double.infinity'},
  'Expanded': {'flex': '1'},
  'BoxDecoration': {'shape': 'BoxShape.rectangle'},
  'LinearGradient': {'begin': 'Alignment.centerLeft', 'end': 'Alignment.centerRight', 'tileMode': 'TileMode.clamp'},
  'RadialGradient': {'center': 'Alignment.center', 'radius': '0.5', 'tileMode': 'TileMode.clamp', 'focalRadius': '0'},
  'BoxShadow': {
    'color': 'Color(0xFF000000)',
    'offset': 'Offset.zero',
    'blurRadius': '0',
    'spreadRadius': '0',
    'blurStyle': 'BlurStyle.normal',
  },
  'BorderSide': {
    'color': 'Color(0xFF000000)',
    'width': '1',
    'style': 'BorderStyle.solid',
    'strokeAlign': 'BorderSide.strokeAlignInside',
  },
  'SvgPicture.string': {
    'fit': 'BoxFit.contain',
    'alignment': 'Alignment.center',
    'matchTextDirection': 'false',
    'allowDrawingOutsideViewBox': 'false',
    'colorBlendMode': 'BlendMode.srcIn',
    'excludeFromSemantics': 'false',
    'clipBehavior': 'Clip.hardEdge',
    'cacheColorFilter': 'false',
    'renderingStrategy': 'RenderingStrategy.picture',
  },
  'Image': {
    'alignment': 'Alignment.center',
    'excludeFromSemantics': 'false',
    'repeat': 'ImageRepeat.noRepeat',
    'matchTextDirection': 'false',
    'gaplessPlayback': 'false',
    'isAntiAlias': 'false',
    'filterQuality': 'FilterQuality.medium',
  },
  'Transform.rotate': {'alignment': 'Alignment.center', 'transformHitTests': 'true'},
  'Transform.scale': {'alignment': 'Alignment.center', 'transformHitTests': 'true'},
  'Blend': {'opacity': '1'},
  'InsetClip': {'px': 'EdgeInsets.zero', 'share': 'EdgeInsets.zero'},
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
  'AutoEdges': {'left': 'false', 'right': 'false', 'top': 'false', 'bottom': 'false'},
  'FloatFlow': {'nested': 'false', 'floatsOut': 'false', 'children': 'const []'},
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
  'ClipPoint': {'x': '0', 'xShare': '0', 'y': '0', 'yShare': '0'},
  'ShrinkWidth': {'roomOffset': '0', 'capOffset': '0', 'spill': 'false', 'spillAlign': '-1', 'atHeight': 'false'},
  'Spill': {'fill': 'false', 'floor': 'false'},
  'Sticky': {'margin': 'EdgeInsets.zero'},
  'TableBand': {'row': '0', 'column': '0'},
  'TableSlot': {'rowSpan': '1', 'colSpan': '1', 'align': 'TableAlign.baseline', 'z': '0'},
  'TableBox': {'spacing': 'Size.zero', 'fixed': 'false', 'children': 'const []'},
  'CssBackdropFilter': {'sigma': '0', 'clipped': 'false'},
  'AbsorbPointer': {'absorbing': 'true'},
  'Alignment': {},
  'AnimatedAlign': {'curve': 'Curves.linear'},
  'AnimatedContainer': {'clipBehavior': 'Clip.none', 'curve': 'Curves.linear'},
  'AnimatedDecoratedBox': {'position': 'DecorationPosition.background', 'curve': 'Curves.linear'},
  'AnimatedDefaultTextStyle': {
    'softWrap': 'true',
    'overflow': 'TextOverflow.clip',
    'textWidthBasis': 'TextWidthBasis.parent',
    'curve': 'Curves.linear',
  },
  'AnimatedOpacity': {'curve': 'Curves.linear', 'alwaysIncludeSemantics': 'false'},
  'AnimatedPadding': {'curve': 'Curves.linear'},
  'AnimatedRotate': {'alignment': 'Alignment.center', 'transformHitTests': 'true', 'curve': 'Curves.linear'},
  'AnimatedRotation': {'alignment': 'Alignment.center', 'curve': 'Curves.linear'},
  'AnimatedScale': {'alignment': 'Alignment.center', 'curve': 'Curves.linear'},
  'AnimatedSlide': {'curve': 'Curves.linear'},
  'AnimatedTranslate': {'transformHitTests': 'true', 'curve': 'Curves.linear'},
  'AspectRatio': {},
  'BackdropFilter': {'blendMode': 'BlendMode.srcOver', 'enabled': 'true'},
  'Border': {
    'top': 'BorderSide.none',
    'right': 'BorderSide.none',
    'bottom': 'BorderSide.none',
    'left': 'BorderSide.none',
  },
  'Border.all': {
    'color': 'Color(0xFF000000)',
    'width': '1',
    'style': 'BorderStyle.solid',
    'strokeAlign': 'BorderSide.strokeAlignInside',
  },
  'Border.fromBorderSide': {},
  'BorderDirectional': {
    'top': 'BorderSide.none',
    'start': 'BorderSide.none',
    'end': 'BorderSide.none',
    'bottom': 'BorderSide.none',
  },
  'BorderRadius.all': {},
  'BorderRadius.only': {
    'topLeft': 'Radius.zero',
    'topRight': 'Radius.zero',
    'bottomLeft': 'Radius.zero',
    'bottomRight': 'Radius.zero',
  },
  'BorderRadiusDirectional.only': {
    'topStart': 'Radius.zero',
    'topEnd': 'Radius.zero',
    'bottomStart': 'Radius.zero',
    'bottomEnd': 'Radius.zero',
  },
  'Builder': {},
  'CanvasFiltered': {},
  'Center': {},
  'ClipOval': {'clipBehavior': 'Clip.antiAlias'},
  'ClipPath': {'clipBehavior': 'Clip.antiAlias'},
  'ClippedBackdropBlur': {},
  'Color': {},
  'ColorFilter.mode': {},
  'ColorFiltered': {},
  'ColorTween': {},
  'ColoredBox': {'isAntiAlias': 'true'},
  'ConstrainedBox': {},
  'Container': {'isAntiAlias': 'true', 'clipBehavior': 'Clip.none'},
  'Cubic': {},
  'CustomPaint': {'size': 'Size.zero', 'isComplex': 'false', 'willChange': 'false'},
  'DecorationImage': {
    'alignment': 'Alignment.center',
    'repeat': 'ImageRepeat.noRepeat',
    'matchTextDirection': 'false',
    'scale': '1',
    'opacity': '1',
    'filterQuality': 'FilterQuality.medium',
    'invertColors': 'false',
    'isAntiAlias': 'false',
  },
  'DecorationTween': {},
  'DefaultTextStyle': {'softWrap': 'true', 'overflow': 'TextOverflow.clip', 'textWidthBasis': 'TextWidthBasis.parent'},
  'DefaultTextStyle.merge': {},
  'Directionality': {},
  'Duration': {'days': '0', 'hours': '0', 'minutes': '0', 'seconds': '0', 'milliseconds': '0', 'microseconds': '0'},
  'EdgeInsets.all': {},
  'EdgeInsets.fromLTRB': {},
  'EdgeInsetsDirectional.only': {'start': '0', 'top': '0', 'end': '0', 'bottom': '0'},
  'ExcludeSemantics': {'excluding': 'true'},
  'FittedBox': {'fit': 'BoxFit.contain', 'alignment': 'Alignment.center', 'clipBehavior': 'Clip.none'},
  'FixedColumnWidth': {},
  'FlexColumnWidth': {},
  'Focus': {'autofocus': 'false', 'includeSemantics': 'true'},
  'FocusScope': {'autofocus': 'false', 'includeSemantics': 'true'},
  'FontFeature': {},
  'FractionColumnWidth': {},
  'FractionalTranslation': {'transformHitTests': 'true'},
  'FractionallySizedBox': {'alignment': 'Alignment.center'},
  'GestureDetector': {
    'excludeFromSemantics': 'false',
    'dragStartBehavior': 'DragStartBehavior.start',
    'trackpadScrollCausesScale': 'false',
    'trackpadScrollToScaleFactor': 'Offset(0, -0.005)',
  },
  'GlyphBackgrounds': {},
  'GradientAngle': {},
  'GradientAngle.toward': {},
  'GradientRotation': {},
  'GradientStripe': {},
  'GradientStripe.toward': {},
  'HoverRegion': {'cursor': 'MouseCursor.defer'},
  'HtmlAnchorTarget': {},
  'HtmlFormScope': {},
  'HtmlLink': {},
  'HtmlRequest': {'kind': 'HtmlRequestKind.link', 'fields': 'const {}'},
  'HtmlRequest.form': {'method': "'GET'", 'fields': 'const {}'},
  'HtmlRequest.link': {},
  'IgnoreBaseline': {},
  'IgnorePointer': {'ignoring': 'true'},
  'Image.asset': {
    'excludeFromSemantics': 'false',
    'alignment': 'Alignment.center',
    'repeat': 'ImageRepeat.noRepeat',
    'matchTextDirection': 'false',
    'gaplessPlayback': 'false',
    'isAntiAlias': 'false',
    'filterQuality': 'FilterQuality.medium',
  },
  'Image.memory': {
    'scale': '1',
    'excludeFromSemantics': 'false',
    'alignment': 'Alignment.center',
    'repeat': 'ImageRepeat.noRepeat',
    'matchTextDirection': 'false',
    'gaplessPlayback': 'false',
    'isAntiAlias': 'false',
    'filterQuality': 'FilterQuality.medium',
  },
  'Image.network': {
    'scale': '1',
    'excludeFromSemantics': 'false',
    'alignment': 'Alignment.center',
    'repeat': 'ImageRepeat.noRepeat',
    'matchTextDirection': 'false',
    'gaplessPlayback': 'false',
    'filterQuality': 'FilterQuality.medium',
    'isAntiAlias': 'false',
    'webHtmlElementStrategy': 'WebHtmlElementStrategy.never',
  },
  'ImageFilter.blur': {'sigmaX': '0', 'sigmaY': '0'},
  'ImageFilter.compose': {},
  'ImageFiltered': {'enabled': 'true'},
  'IndexedStack': {
    'alignment': 'AlignmentDirectional.topStart',
    'clipBehavior': 'Clip.hardEdge',
    'sizing': 'StackFit.loose',
    'index': '0',
    'children': 'const []',
  },
  'InlineBreak': {},
  'InlineText': {},
  'InnerShadow': {},
  'Interact': {'cursor': 'MouseCursor.defer'},
  'IntrinsicColumnWidth': {},
  'IntrinsicHeight': {},
  'IntrinsicWidth': {},
  'Key': {},
  'KeyedSubtree': {},
  'LastBaseline': {},
  'LayeredDecoration': {},
  'LayoutBuilder': {},
  'LimitedBox': {'maxWidth': 'double.infinity', 'maxHeight': 'double.infinity'},
  'ListView': {
    'scrollDirection': 'Axis.vertical',
    'reverse': 'false',
    'shrinkWrap': 'false',
    'addAutomaticKeepAlives': 'true',
    'addRepaintBoundaries': 'true',
    'addSemanticIndexes': 'true',
    'children': 'const []',
    'dragStartBehavior': 'DragStartBehavior.start',
    'clipBehavior': 'Clip.hardEdge',
    'hitTestBehavior': 'HitTestBehavior.opaque',
  },
  'ListView.builder': {
    'scrollDirection': 'Axis.vertical',
    'reverse': 'false',
    'shrinkWrap': 'false',
    'addAutomaticKeepAlives': 'true',
    'addRepaintBoundaries': 'true',
    'addSemanticIndexes': 'true',
    'dragStartBehavior': 'DragStartBehavior.start',
    'clipBehavior': 'Clip.hardEdge',
    'hitTestBehavior': 'HitTestBehavior.opaque',
  },
  'Listenable.merge': {},
  'Listener': {'behavior': 'HitTestBehavior.deferToChild'},
  'MiddleBaseline': {},
  'MinContentWidth': {},
  'MiteredBorder': {
    'top': 'BorderSide.none',
    'right': 'BorderSide.none',
    'bottom': 'BorderSide.none',
    'left': 'BorderSide.none',
  },
  'MouseRegion': {'cursor': 'MouseCursor.defer', 'opaque': 'true'},
  'NaturalSize': {},
  'Offset': {},
  'Offstage': {'offstage': 'true'},
  'Opacity': {'alwaysIncludeSemantics': 'false'},
  'OuterShadow': {},
  'Padding': {},
  'PageView': {
    'scrollDirection': 'Axis.horizontal',
    'reverse': 'false',
    'pageSnapping': 'true',
    'children': 'const []',
    'dragStartBehavior': 'DragStartBehavior.start',
    'allowImplicitScrolling': 'false',
    'clipBehavior': 'Clip.hardEdge',
    'hitTestBehavior': 'HitTestBehavior.opaque',
    'padEnds': 'true',
  },
  'PolygonClip': {'evenOdd': 'false'},
  'Positioned': {},
  'Positioned.fill': {'left': '0', 'top': '0', 'right': '0', 'bottom': '0'},
  'Radius.circular': {},
  'Radius.elliptical': {},
  'RepaintBoundary': {},
  'RichText': {
    'textAlign': 'TextAlign.start',
    'softWrap': 'true',
    'overflow': 'TextOverflow.clip',
    'textScaleFactor': '1',
    'textScaler': 'TextScaler.noScaling',
    'textWidthBasis': 'TextWidthBasis.parent',
  },
  'RotatedBox': {},
  'SafeArea': {
    'left': 'true',
    'top': 'true',
    'right': 'true',
    'bottom': 'true',
    'minimum': 'EdgeInsets.zero',
    'maintainBottomViewPadding': 'false',
  },
  'Semantics': {
    'container': 'false',
    'explicitChildNodes': 'false',
    'excludeSemantics': 'false',
    'blockUserActions': 'false',
    'validationResult': 'SemanticsValidationResult.none',
  },
  'Shadow': {'color': 'Color(0xFF000000)', 'offset': 'Offset.zero', 'blurRadius': '0'},
  'Size': {},
  'SizedBox': {},
  'SizedBox.expand': {},
  'SizedBox.shrink': {},
  'SnappedClipRRect': {},
  'Spacer': {'flex': '1'},
  'SvgPicture.asset': {
    'matchTextDirection': 'false',
    'fit': 'BoxFit.contain',
    'alignment': 'Alignment.center',
    'allowDrawingOutsideViewBox': 'false',
    'excludeFromSemantics': 'false',
    'clipBehavior': 'Clip.hardEdge',
    'colorBlendMode': 'BlendMode.srcIn',
    'cacheColorFilter': 'false',
    'renderingStrategy': 'RenderingStrategy.picture',
  },
  'SvgPicture.memory': {
    'fit': 'BoxFit.contain',
    'alignment': 'Alignment.center',
    'matchTextDirection': 'false',
    'allowDrawingOutsideViewBox': 'false',
    'colorBlendMode': 'BlendMode.srcIn',
    'excludeFromSemantics': 'false',
    'clipBehavior': 'Clip.hardEdge',
    'cacheColorFilter': 'false',
    'renderingStrategy': 'RenderingStrategy.picture',
  },
  'SvgTheme': {'currentColor': 'Color(0xFF000000)', 'fontSize': '14'},
  'SweepGradient': {
    'center': 'Alignment.center',
    'startAngle': '0',
    'endAngle': '6.283185307179586',
    'tileMode': 'TileMode.clamp',
  },
  'Table': {
    'children': 'const []',
    'defaultColumnWidth': 'FlexColumnWidth()',
    'defaultVerticalAlignment': 'TableCellVerticalAlignment.top',
  },
  'TableBorder': {
    'top': 'BorderSide.none',
    'right': 'BorderSide.none',
    'bottom': 'BorderSide.none',
    'left': 'BorderSide.none',
    'horizontalInside': 'BorderSide.none',
    'verticalInside': 'BorderSide.none',
    'borderRadius': 'BorderRadius.zero',
  },
  'TableCell': {},
  'TableRow': {'children': 'const []'},
  'TableShift': {},
  'TapAction': {'cursor': 'SystemMouseCursors.click', 'autofocus': 'false', 'canRequestFocus': 'true'},
  'Text': {},
  'Text.rich': {},
  'TextDecoration.combine': {},
  'TextSpan': {},
  'TextStyle': {'inherit': 'true'},
  'Timing': {'delay': '0'},
  'Tooltip': {'enableTapToDismiss': 'true'},
  'TopBaseline': {},
  'TrackSize.affine': {},
  'TrackSize.between': {},
  'TrackSize.clamp': {},
  'TrackSize.fill': {},
  'TrackSize.fit': {},
  'TrackSize.fixed': {},
  'TrackSize.flex': {},
  'TrackSize.fraction': {},
  'TrackSize.least': {},
  'TrackSize.most': {},
  'TrackSize.repeat': {},
  'TrackSize.upTo': {},
  'TrackSize.upToFraction': {},
  'Transform': {'transformHitTests': 'true'},
  'Transform.flip': {'flipX': 'false', 'flipY': 'false', 'transformHitTests': 'true'},
  'Transform.translate': {'transformHitTests': 'true'},
  'Tween': {},
  'TweenAnimationBuilder': {'curve': 'Curves.linear'},
  'UnconstrainedBox': {'alignment': 'Alignment.center', 'clipBehavior': 'Clip.none'},
  'VerticalAlign.length': {},
  'Visibility': {
    'replacement': 'SizedBox.shrink()',
    'visible': 'true',
    'maintainState': 'false',
    'maintainAnimation': 'false',
    'maintainSize': 'false',
    'maintainSemantics': 'false',
    'maintainInteractivity': 'false',
    'maintainFocusability': 'false',
  },
  'WidgetSpan': {'alignment': 'PlaceholderAlignment.bottom'},
  'context.state': {},
};

/// What leaving [arg] out of a call of [call] says: its default, `null` for one
/// that has none, or null where this is not known, and `null` may be no value
/// the argument takes.
String? omittedArg(String call, String arg) => arg == 'key'
    ? 'null'
    : argDefaults.containsKey(call)
    ? argDefaults[call]![arg] ?? 'null'
    : null;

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
    if (c == 0x2F /* / */ && i + 1 < n && source.codeUnitAt(i + 1) == 0x2F /* / */ ) {
      i += 2;
      while (i < n && source.codeUnitAt(i) != 0x0A /* \n */ ) {
        i++;
      }
      out.write(' ');
      continue;
    }
    // Nested block comment: `/* ... /* ... */ ... */`
    if (c == 0x2F /* / */ && i + 1 < n && source.codeUnitAt(i + 1) == 0x2A /* * */ ) {
      i += 2;
      var depth = 1;
      while (i < n && depth > 0) {
        final cc = source.codeUnitAt(i);
        if (cc == 0x2F /* / */ && i + 1 < n && source.codeUnitAt(i + 1) == 0x2A /* * */ ) {
          depth++;
          i += 2;
        } else if (cc == 0x2A /* * */ && i + 1 < n && source.codeUnitAt(i + 1) == 0x2F /* / */ ) {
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
        (source.codeUnitAt(i + 1) == 0x27 /* ' */ || source.codeUnitAt(i + 1) == 0x22 /* " */ );
    if (isRaw || c == 0x27 /* ' */ || c == 0x22 /* " */ ) {
      if (isRaw) i++;
      final q = source.codeUnitAt(i);
      final triple = i + 2 < n && source.codeUnitAt(i + 1) == q && source.codeUnitAt(i + 2) == q;
      i += triple ? 3 : 1;
      while (i < n) {
        final sc = source.codeUnitAt(i);
        if (!isRaw && sc == 0x5C /* \ */ ) {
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
          if (sc == 0x0A /* \n */ ) break;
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
