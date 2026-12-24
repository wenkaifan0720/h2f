part of '../emitter.dart';

/// Pictures: an img's picture, a data: URL, an svg drawn from its markup,
/// and the natural sizes their files give.
extension _Images on Emitter {
  /// The resolver's markup through flutter_svg, drawn into the box the svg
  /// is laid out at as its viewBox says (svg2 8.2, preserveAspectRatio:
  /// xMidYMid meet unless stated); an svg with no viewBox is not scaled.
  ///
  /// FORMAT v2.2 keeps `currentColor` in the markup where it is the svg's
  /// own colour: the element's text colour, passed as the theme, so states,
  /// dark and transitions follow it.
  X? _svg(Node n) {
    final raw = n.svg;
    final markup = raw == null
        ? null
        : _expandSvgTextLetterSpacing(_expandTextPaths(_resolveSvgUses(_outerBoxStyle(raw)), n), n);
    X? current;
    if (markup != null && markup.contains('currentColor')) {
      // The text record may describe the inherited ink at the base width.
      // A color declared on the SVG itself supplies currentColor in this band.
      current = _asProp('color', () => n['color'] == null
          ? _color((n.text ?? _inheritedText(n))['color'])
          : _paintColor(n, 'currentcolor'));
    }
    return _svgPicture(markup, currentColor: current, svgNode: n);
  }

  /// SVG 2 §8.2 and CSS Transforms 1 §§6, 7: an inline svg element is a CSS
  /// box, and its transform, opacity, and positioning apply to that box, which is
  /// lowered as any element's. The markup keeps them in the svg's style
  /// attribute, where the vector renderer either ignores them or applies them
  /// again inside the picture, about its origin.
  static String _outerBoxStyle(String markup) {
    final open = RegExp(r'''<svg\b(?:[^>"']|"[^"]*"|'[^']*')*>''', caseSensitive: false).firstMatch(markup);
    if (open == null) return markup;
    final tag = open[0]!;
    final styleRx = RegExp(r'''(\s+style\s*=\s*)(["'])(.*?)\2''', dotAll: true, caseSensitive: false);
    if (!styleRx.hasMatch(tag)) return markup;
    final tagNoStyle = tag.replaceFirst(styleRx, '');
    final hasViewBox = RegExp(r'\sviewBox\s*=', caseSensitive: false).hasMatch(tagNoStyle);
    final hasAttrW = RegExp(r'\swidth\s*=', caseSensitive: false).hasMatch(tagNoStyle);
    final hasAttrH = RegExp(r'\sheight\s*=', caseSensitive: false).hasMatch(tagNoStyle);
    bool isPosPx(String raw) {
      final m = RegExp(r'^(\d+(?:\.\d+)?)(?:px)?$', caseSensitive: false).firstMatch(raw.trim());
      if (m == null) return false;
      final v = double.tryParse(m[1]!);
      return v != null && v > 0;
    }

    final restyled = tag.replaceFirstMapped(styleRx, (m) {
      final kept = <String>[];
      for (final d in m[3]!.split(';')) {
        final trimmed = d.trim();
        if (trimmed.isEmpty) continue;
        final colon = trimmed.indexOf(':');
        final prop = (colon < 0 ? trimmed : trimmed.substring(0, colon)).trim().toLowerCase();
        final val = colon < 0 ? '' : trimmed.substring(colon + 1).trim();
        if (_boxOnly.contains(prop)) continue;
        if (prop == 'width' && (hasViewBox || hasAttrW || !isPosPx(val))) continue;
        if (prop == 'height' && (hasViewBox || hasAttrH || !isPosPx(val))) continue;
        kept.add(trimmed);
      }
      return kept.isEmpty ? '' : '${m[1]}${m[2]}${kept.join(';')}${m[2]}';
    });
    return restyled == tag ? markup : markup.replaceRange(open.start, open.end, restyled);
  }

  static const _boxOnly = {
    'transform',
    'transform-origin',
    'transform-box',
    'translate',
    'rotate',
    'scale',
    'opacity',
    'position',
    'top',
    'right',
    'left',
    'bottom',
  };

  static final _svgNonRenderBlocks = RegExp(
    r'<!--[\s\S]*?-->|<defs\b[^>]*>[\s\S]*?</defs>|<symbol\b[^>]*>[\s\S]*?</symbol>|<title\b[^>]*>[\s\S]*?</title>|<desc\b[^>]*>[\s\S]*?</desc>|<style\b[^>]*>[\s\S]*?</style>',
    caseSensitive: false,
  );
  static final _svgVisibleShape = RegExp(
    r'<(?:path|rect|circle|ellipse|line|polyline|polygon|text|image|use|foreignObject)\b',
    caseSensitive: false,
  );
  static final _svgMetadataBlocks = RegExp(
    r'<!--[\s\S]*?-->|<(title|desc|metadata)\b[^>]*>[\s\S]*?</\1>',
    caseSensitive: false,
  );
  static final _svgProtectedWsBlocks = RegExp(r'<(text|style)\b[^>]*>[\s\S]*?</\1>', caseSensitive: false);
  static final _svgUrlIdRefRx = RegExp(
    r'''url\(\s*("|'|&quot;|&apos;|&#34;|&#39;|&#x22;|&#x27;|)#([^)"'\s]+?)\1\s*\)''',
    caseSensitive: false,
  );
  static final _svgHrefIdRefRx = RegExp(r'''(?:xlink:)?href\s*=\s*(["'])#([^"']+)\1''', caseSensitive: false);
  static final _svgViewBoxAttrRx = RegExp(r'''\s+viewBox\s*=\s*(["'])([^"']+)\1''', caseSensitive: false);
  static final _svgIdAttr = RegExp(r'''\s+id\s*=\s*(?:"([^"]*)"|'([^']*)')''', caseSensitive: false);

  /// Conservative minimum positive `viewBox` extent (min(width, height)) across
  /// all `<svg viewBox="...">` declarations in [markup]; null if none valid.
  static double? _svgMinViewBoxExtent(String markup) {
    double? minExt;
    for (final m in _svgViewBoxAttrRx.allMatches(markup)) {
      final parts = m[2]!.trim().split(RegExp(r'[\s,]+'));
      if (parts.length != 4) continue;
      final w = double.tryParse(parts[2]);
      final h = double.tryParse(parts[3]);
      if (w == null || h == null || !w.isFinite || !h.isFinite || w <= 0 || h <= 0) return null;
      final e = math.min(w, h);
      minExt = minExt == null ? e : math.min(minExt, e);
    }
    return minExt;
  }

  static Set<String> _collectSvgIdRefs(String markup) => <String>{
    for (final m in _svgUrlIdRefRx.allMatches(markup)) m[2]!,
    for (final m in _svgHrefIdRefRx.allMatches(markup)) m[2]!,
  };
  static final _svgRgbColor = RegExp(
    r'rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*1(?:\.0+)?)?\s*\)',
    caseSensitive: false,
  );
  static final _svgEmptyClose = RegExp(
    r'<(path|circle|rect|line|ellipse|polygon|polyline|stop)\b([^>]*)></\1>',
    caseSensitive: false,
  );

  /// Whether [markup] contains any visible SVG geometry (as opposed to a
  /// hidden `<symbol>`/`<defs>`-only sprite sheet).
  static bool _hasVisibleSvgGeometry(String markup) =>
      _svgVisibleShape.hasMatch(markup.replaceAll(_svgNonRenderBlocks, ''));

  static String _rgbToHex(Match m) {
    final r = int.parse(m[1]!).clamp(0, 255);
    final g = int.parse(m[2]!).clamp(0, 255);
    final b = int.parse(m[3]!).clamp(0, 255);
    final rh = r.toRadixString(16).padLeft(2, '0');
    final gh = g.toRadixString(16).padLeft(2, '0');
    final bh = b.toRadixString(16).padLeft(2, '0');
    if (rh[0] == rh[1] && gh[0] == gh[1] && bh[0] == bh[1]) {
      return '#${rh[0]}${gh[0]}${bh[0]}';
    }
    return '#$rh$gh$bh';
  }

  /// Losslessly strips metadata, unused IDs, ignored attributes, IEEE-754 float
  /// tails, redundant SVG 1.1 defaults and inherited presentation attributes
  /// along the `<svg>`/`<g>` ancestor stack, verbose `rgb(...)` literals, and
  /// inter-tag whitespace ignored by `flutter_svg`, while preserving `<text>`
  /// content verbatim and canonicalizing internal `<defs>` IDs for dedup.
  static final _svgBetweenTagsRx = RegExp(r'>\s+<');
  static final _svgTagOrDirectiveRx = RegExp(
    r'''<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<(?:!|\?)[^>]*>|</?[a-zA-Z][\w:.-]*(?:[^>"']|"[^"]*"|'[^']*')*>''',
  );
  static final _svgSingleNumRx = RegExp(r'^([+-]?(?:\d+\.\d+|\d+\.?|\.\d+))(%|px|em|rem|pt|cm|mm|in)?$', caseSensitive: false);
  static final _svgNumTokenRx = RegExp(r'[+-]?(?:\d+\.\d+|\d+\.?|\.\d+)(?:[eE][+-]?\d+)?');
  static final _svgTransformFnRx = RegExp(
    r'\b(matrix|translate|scale|rotate|skewX|skewY)\s*\(([^)]*)\)',
    caseSensitive: false,
  );
  static const _svgSingleNumAttrs = {
    'x1',
    'y1',
    'x2',
    'y2',
    'cx',
    'cy',
    'r',
    'rx',
    'ry',
    'fx',
    'fy',
    'width',
    'height',
    'offset',
    'stroke-width',
    'stroke-miterlimit',
    'stroke-dashoffset',
    'opacity',
    'fill-opacity',
    'stroke-opacity',
    'stop-opacity',
    'font-size',
  };
  static const _svgNumListAttrs = {'viewbox', 'points', 'stroke-dasharray', 'x', 'y', 'dx', 'dy'};
  static const _svgTransformAttrs = {'transform', 'gradienttransform', 'patterntransform'};
  static const _svgIgnoredAttrNames = {'class', 'role', 'focusable', 'layer-name', 'xmlns:xlink'};
  static const _svgNoColorRewriteAttrs = {'id', 'href', 'xlink:href', 'xmlns', 'font-family'};
  static const _svgPaintServerContainerTags = {
    'defs',
    'symbol',
    'pattern',
    'mask',
    'clippath',
    'lineargradient',
    'radialgradient',
    'filter',
    'marker',
  };
  static const _svgInheritedAttrs = <String>{
    'fill',
    'stroke',
    'stroke-width',
    'stroke-linecap',
    'stroke-linejoin',
    'stroke-miterlimit',
    'stroke-dasharray',
    'fill-rule',
    'dominant-baseline',
    'font-family',
    'font-size',
    'font-weight',
    'font-style',
    'letter-spacing',
  };
  static const _svgRootDefaultEnv = <String, String>{
    'stroke': 'none',
    'stroke-width': '1',
    'stroke-linecap': 'butt',
    'stroke-linejoin': 'miter',
    'stroke-miterlimit': '4',
    'stroke-dasharray': 'none',
    'fill-rule': 'nonzero',
    'dominant-baseline': 'auto',
    'font-style': 'normal',
    'font-weight': '400',
    'letter-spacing': 'normal',
  };
  static final _minifySvgCache = <String, String>{};
  static const _minifySvgCacheMax = 4000;

  static bool _isIgnoredSvgAttr(String nameLower) =>
      _svgIgnoredAttrNames.contains(nameLower) ||
      nameLower.startsWith('aria-') ||
      nameLower.startsWith('data-');

  /// Simplifies exact IEEE-754 round-trips (`10.00` -> `10`, `1.50` -> `1.5`)
  /// unconditionally, and genuine IEEE-754 float tails (`184.60000000000002` ->
  /// `184.6`, `0.6699999999999999` -> `0.67`) ONLY when a positive `viewBox`
  /// extent is known and the error satisfies BOTH `(r - v).abs() <= vbMinExtent * 1e-6`
  /// AND `(r - v).abs() <= v.abs() * 1e-12` (never moving geometry under
  /// magnification or collapsing non-zero values to `0`).
  static String _cleanFloatTail(String rawNum, {double? vbMinExtent}) {
    if (!rawNum.contains('.') || rawNum.contains('e') || rawNum.contains('E')) return rawNum;
    final v = double.tryParse(rawNum);
    if (v == null || !v.isFinite) return rawNum;
    if (v == 0.0) return '0';
    final double? nonExactTol =
        vbMinExtent != null && vbMinExtent > 0 ? math.min(vbMinExtent * 1e-6, v.abs() * 1e-12) : null;
    for (var prec = 0; prec <= 8; prec++) {
      var cand = v.toStringAsFixed(prec);
      if (cand.contains('.')) {
        cand = cand.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
      }
      if (cand == '-0' || cand.isEmpty) cand = '0';
      if (cand.length >= rawNum.length) continue;
      final r = double.tryParse(cand);
      if (r == null || r == 0.0) continue;
      if (r == v || (nonExactTol != null && (r - v).abs() <= nonExactTol)) return cand;
    }
    return rawNum;
  }

  /// Cleans IEEE-754 float tails on a space/comma-separated list of numeric
  /// tokens (e.g. `viewBox`, `points`, `stroke-dasharray`, `x`/`y`/`dx`/`dy`).
  /// Returns [raw] verbatim if any token is non-numeric (e.g. `none`).
  static String _cleanSvgNumListFloats(String raw, {bool allowUnits = false, double? vbMinExtent}) {
    if (!raw.contains('.')) return raw;
    final buf = StringBuffer();
    var pos = 0;
    var changed = false;
    final sepRx = RegExp(r'[\s,]+');
    while (pos < raw.length) {
      final sep = sepRx.matchAsPrefix(raw, pos);
      if (sep != null) {
        buf.write(raw.substring(sep.start, sep.end));
        pos = sep.end;
        continue;
      }
      final nextSep = sepRx.firstMatch(raw.substring(pos));
      final end = nextSep == null ? raw.length : pos + nextSep.start;
      final tok = raw.substring(pos, end);
      final m = _svgSingleNumRx.firstMatch(tok);
      if (m == null || (!allowUnits && m[2] != null)) return raw;
      final clean = _cleanFloatTail(m[1]!, vbMinExtent: vbMinExtent);
      if (clean != m[1]) changed = true;
      buf
        ..write(clean)
        ..write(m[2] ?? '');
      pos = end;
    }
    return changed ? buf.toString() : raw;
  }

  /// Cleans IEEE-754 float tails inside SVG transform function argument lists.
  static String _cleanSvgTransformFloats(String raw, {double? vbMinExtent}) {
    if (!raw.contains('.')) return raw;
    return raw.replaceAllMapped(_svgTransformFnRx, (fm) {
      final args = fm[2]!;
      if (!args.contains('.')) return fm[0]!;
      final cleaned = _cleanSvgNumListFloats(args, vbMinExtent: vbMinExtent);
      if (cleaned == args) return fm[0]!;
      final openIdx = fm[0]!.indexOf('(');
      return '${fm[0]!.substring(0, openIdx + 1)}$cleaned)';
    });
  }

  /// Left-to-right SVG 1.1 path data tokenizer that cleans only genuine
  /// IEEE-754 float tails on complete path numbers (respecting leading-dot
  /// numbers like `10.5.999999`, exponents, and 1-char arc flags `0`/`1`) and
  /// inserts a space separator whenever shortening could fuse adjacent tokens.
  static String _cleanSvgPathFloats(String d, {double? vbMinExtent}) {
    if (!d.contains('.')) return d;
    final buf = StringBuffer();
    var pos = 0;
    String? cmd;
    var argIdx = 0;
    var prevWasNum = false;
    var prevIsFlag = false;
    var prevHasDot = false;
    var prevHasExp = false;
    var hadSep = false;
    var changed = false;

    while (pos < d.length) {
      final cu = d.codeUnitAt(pos);
      if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0x2C) {
        buf.writeCharCode(cu);
        hadSep = true;
        pos++;
        continue;
      }
      final ch = d[pos];
      if ((cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A)) {
        switch (ch) {
          case 'M' || 'm' || 'Z' || 'z' || 'L' || 'l' || 'H' || 'h' || 'V' || 'v' ||
               'C' || 'c' || 'S' || 's' || 'Q' || 'q' || 'T' || 't' || 'A' || 'a':
            buf.writeCharCode(cu);
            cmd = ch;
            argIdx = 0;
            prevWasNum = false;
            prevIsFlag = false;
            prevHasDot = false;
            prevHasExp = false;
            hadSep = false;
            pos++;
            continue;
          default:
            return d;
        }
      }
      if (cmd == null) return d;
      if ((cmd == 'a' || cmd == 'A') && (argIdx % 7 == 3 || argIdx % 7 == 4)) {
        if (cu != 0x30 && cu != 0x31) return d;
        buf.writeCharCode(cu);
        argIdx++;
        prevWasNum = true;
        prevIsFlag = true;
        prevHasDot = false;
        prevHasExp = false;
        hadSep = false;
        pos++;
        continue;
      }
      final m = _svgNumTokenRx.matchAsPrefix(d, pos);
      if (m == null) return d;
      final rawTok = m[0]!;
      final clean = _cleanFloatTail(rawTok, vbMinExtent: vbMinExtent);
      if (clean != rawTok) changed = true;
      if (prevWasNum && !prevIsFlag && !hadSep) {
        final first = clean.codeUnitAt(0);
        final startsDigit = first >= 0x30 && first <= 0x39;
        final startsDot = first == 0x2E;
        if (startsDigit || (startsDot && !prevHasDot && !prevHasExp)) {
          buf.write(' ');
          changed = true;
        }
      }
      buf.write(clean);
      argIdx++;
      prevWasNum = true;
      prevIsFlag = false;
      prevHasDot = clean.contains('.');
      prevHasExp = clean.contains('e') || clean.contains('E');
      hadSep = false;
      pos = m.end;
    }
    return changed ? buf.toString() : d;
  }

  /// Applies `_cleanFloatTail` strictly to allowlisted numeric SVG attributes
  /// (never touching `id`, `href`, `url(#...)`, CSS strings, or `<text>`).
  static String _cleanSvgAttrFloats(String lower, String val, {double? vbMinExtent}) {
    if (!val.contains('.')) return val;
    if (lower == 'd') return _cleanSvgPathFloats(val, vbMinExtent: vbMinExtent);
    if (_svgSingleNumAttrs.contains(lower)) {
      final m = _svgSingleNumRx.firstMatch(val.trim());
      if (m == null) return val;
      final clean = _cleanFloatTail(m[1]!, vbMinExtent: vbMinExtent);
      return clean == m[1] ? val : '$clean${m[2] ?? ''}';
    }
    if (_svgNumListAttrs.contains(lower)) {
      final allowUnits = lower != 'viewbox' && lower != 'points';
      // Never apply non-exact rounding to `viewBox` itself.
      return _cleanSvgNumListFloats(val, allowUnits: allowUnits, vbMinExtent: lower == 'viewbox' ? null : vbMinExtent);
    }
    if (_svgTransformAttrs.contains(lower)) {
      return _cleanSvgTransformFloats(val, vbMinExtent: vbMinExtent);
    }
    return val;
  }

  static String? _normSvgNum(String raw, {bool allowPx = false}) {
    var s = raw.trim().toLowerCase();
    if (s.isEmpty || s.endsWith('%') || s.endsWith('em') || s.endsWith('rem')) return null;
    if (allowPx && s.endsWith('px')) s = s.substring(0, s.length - 2).trim();
    final v = double.tryParse(s);
    if (v == null || !v.isFinite) return null;
    if (v == 0.0) return '0';
    // Exact IEEE-754 double round-trip representation so distinct small values
    // like `0.0000001` vs `0.0000004` NEVER collide when checking inheritance.
    if (v >= -9007199254740992.0 && v <= 9007199254740992.0 && v == v.truncateToDouble()) {
      return v.toInt().toString();
    }
    return v.toString();
  }

  static String? _normSvgColor(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.isEmpty || s.startsWith('url(')) return null;
    // Preserve translucent colors (`#rgba`, `#rrggbbaa`, `rgba(...)`, `hsla(...)`,
    // CSS Color 4 `/`) because `vector_graphics_compiler` extracts their alpha
    // into a group `saveLayer` and clears opacity on descendants.
    if (s.contains('/') || s.startsWith('rgba(') || s.startsWith('hsla(')) return null;
    if (s.startsWith('#') && (s.length == 5 || s.length == 9)) return null;
    if (s == 'black') return '#000';
    if (s == 'white') return '#fff';
    if (s.length == 7 &&
        s.codeUnitAt(0) == 0x23 &&
        s[1] == s[2] &&
        s[3] == s[4] &&
        s[5] == s[6] &&
        RegExp(r'^#[0-9a-f]{6}$').hasMatch(s)) {
      return '#${s[1]}${s[3]}${s[5]}';
    }
    return s;
  }

  static String? _normSvgAttrVal(String nameLower, String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final low = trimmed.toLowerCase();
    if (low == 'inherit' || low == 'initial' || low == 'unset' || low.contains('var(')) return null;
    return switch (nameLower) {
      'fill' || 'stroke' => _normSvgColor(trimmed),
      'stroke-width' || 'font-size' => _normSvgNum(trimmed, allowPx: true),
      'stroke-miterlimit' || 'stroke-opacity' || 'fill-opacity' || 'opacity' => _normSvgNum(trimmed),
      'font-weight' => switch (low) {
        'normal' => '400',
        'bold' => '700',
        _ => _normSvgNum(trimmed) ?? low,
      },
      'font-family' => trimmed.replaceAll(RegExp(r'''^["']|["']$'''), '').trim(),
      _ => low,
    };
  }

  /// Renames internal referenced `id="..."` / `url(#...)` / `href="#..."` in
  /// encounter order to short valid XML NCName sequential IDs (`a`, `b`, ...),
  /// deduplicating otherwise-identical SVGs with different HTML ID prefixes.
  static String _canonicalizeSvgIds(String markup) {
    final refIds = _collectSvgIdRefs(markup);
    if (refIds.isEmpty) return markup;

    final definedIds = <String>[];
    final definedSet = <String>{};
    for (final m in _svgIdAttr.allMatches(markup)) {
      final id = (m[1] ?? m[2])!;
      if (id.isNotEmpty && definedSet.add(id)) definedIds.add(id);
    }
    if (definedIds.isEmpty) return markup;

    final reserved = <String>{
      ...refIds.difference(definedSet),
      ...definedSet.difference(refIds),
    };
    String shortId(int idx) {
      var v = idx;
      final chars = <int>[];
      while (true) {
        chars.add(97 + (v % 26));
        v = v ~/ 26 - 1;
        if (v < 0) break;
      }
      return String.fromCharCodes(chars.reversed);
    }

    final mapping = <String, String>{};
    var nextIdx = 0;
    for (final id in definedIds) {
      if (!refIds.contains(id)) continue;
      String cand;
      do {
        cand = shortId(nextIdx++);
      } while (reserved.contains(cand));
      mapping[id] = cand;
    }
    if (mapping.isEmpty) return markup;

    return markup.replaceAllMapped(_svgTagOrDirectiveRx, (tm) {
      final token = tm[0]!;
      if (token.startsWith('</') || token.startsWith('<!') || token.startsWith('<?')) return token;
      final nameMatch = RegExp(r'^<([a-zA-Z][\w:.-]*)').firstMatch(token);
      if (nameMatch == null) return token;
      final isSelfClosing = token.endsWith('/>');
      final attrPart = token.substring(nameMatch.end, token.length - (isSelfClosing ? 2 : 1));
      if (!attrPart.contains('id') && !attrPart.contains('#')) return token;
      var changed = false;
      final newAttrs = attrPart.replaceAllMapped(_svgAttrRe, (am) {
        final name = am[1]!;
        final lower = name.toLowerCase();
        final q = am[2]!;
        final val = am[3]!;
        if (lower == 'id') {
          final mapped = mapping[val];
          if (mapped != null && mapped != val) {
            changed = true;
            return ' $name=$q$mapped$q';
          }
          return am[0]!;
        }
        if ((lower == 'href' || lower == 'xlink:href') && val.startsWith('#')) {
          final target = val.substring(1);
          final mapped = mapping[target];
          if (mapped != null && mapped != target) {
            changed = true;
            return ' $name=$q#$mapped$q';
          }
          return am[0]!;
        }
        if (val.contains('#') && _svgUrlIdRefRx.hasMatch(val)) {
          final replaced = val.replaceAllMapped(_svgUrlIdRefRx, (um) {
            final uq = um[1]!;
            final mapped = mapping[um[2]!];
            return mapped == null ? um[0]! : 'url($uq#$mapped$uq)';
          });
          if (replaced != val) {
            changed = true;
            return ' $name=$q$replaced$q';
          }
        }
        return am[0]!;
      });
      if (!changed) return token;
      return '<${nameMatch[1]}$newAttrs${isSelfClosing ? '/>' : '>'}';
    });
  }

  static String _minifySvg(String markup) {
    final cached = _minifySvgCache[markup];
    if (cached != null) return cached;
    final res = _minifySvgUncached(markup);
    if (_minifySvgCache.length >= _minifySvgCacheMax) _minifySvgCache.clear();
    _minifySvgCache[markup] = res;
    return res;
  }

  /// Collects internal IDs targeted by `<use href="#id">` / `xlink:href="#id"`
  /// (and `<feImage>`), whose subtrees can be cloned under different inherited
  /// presentation attributes and therefore must not have explicit attributes
  /// stripped against definition-site ancestors.
  static Set<String> _collectSvgUseTargetIds(String markup) {
    final ids = <String>{};
    if (!markup.contains('#')) return ids;
    for (final tm in _svgTagOrDirectiveRx.allMatches(markup)) {
      final token = tm[0]!;
      if (token.startsWith('</') || token.startsWith('<!') || token.startsWith('<?')) continue;
      final nameMatch = RegExp(r'^<([a-zA-Z][\w:.-]*)').firstMatch(token);
      if (nameMatch == null) continue;
      final tagLower = nameMatch[1]!.toLowerCase();
      if (tagLower != 'use' &&
          !tagLower.endsWith(':use') &&
          tagLower != 'feimage' &&
          !tagLower.endsWith(':feimage')) {
        continue;
      }
      final isSelfClosing = token.endsWith('/>');
      final attrPart = token.substring(nameMatch.end, token.length - (isSelfClosing ? 2 : 1));
      for (final am in _svgAttrRe.allMatches(attrPart)) {
        final lower = am[1]!.toLowerCase();
        if (lower != 'href' && lower != 'xlink:href') continue;
        final val = am[3]!.trim();
        if (val.startsWith('#') && val.length > 1) ids.add(val.substring(1));
      }
    }
    return ids;
  }

  static String _minifySvgUncached(String markup) {
    var out = _outerBoxStyle(markup.replaceAll(_svgMetadataBlocks, ''));
    final protectedBlocks = <String>[];
    out = out.replaceAllMapped(_svgProtectedWsBlocks, (m) {
      final idx = protectedBlocks.length;
      protectedBlocks.add(m[0]!);
      return '\u0000P$idx\u0000';
    });
    out = out.replaceAll(_svgBetweenTagsRx, '><').trim();
    for (var i = 0; i < protectedBlocks.length; i++) {
      out = out.replaceFirst('\u0000P$i\u0000', protectedBlocks[i]);
    }

    final hasStyleTag = RegExp(r'<style\b', caseSensitive: false).hasMatch(out);
    final refIds = _collectSvgIdRefs(out);
    final useTargetIds = _collectSvgUseTargetIds(out);
    final vbMinExtent = _svgMinViewBoxExtent(out);

    final tagStack = <({String tag, Map<String, String> env, bool paintServer})>[];
    var paintServerDepth = 0;

    out = out.replaceAllMapped(_svgTagOrDirectiveRx, (tm) {
      final token = tm[0]!;
      if (token.startsWith('<!--') || token.startsWith('<![CDATA[') || token.startsWith('<!') || token.startsWith('<?')) {
        return token;
      }
      if (token.startsWith('</')) {
        final closeMatch = RegExp(r'^</([a-zA-Z][\w:.-]*)').firstMatch(token);
        if (closeMatch == null) return token;
        final closeName = closeMatch[1]!;
        final closeLower = closeName.toLowerCase();
        for (var i = tagStack.length - 1; i >= 0; i--) {
          if (tagStack[i].tag == closeLower) {
            for (var j = tagStack.length - 1; j >= i; j--) {
              if (tagStack.removeLast().paintServer) paintServerDepth--;
            }
            break;
          }
        }
        return '</$closeName>';
      }

      final nameMatch = RegExp(r'^<([a-zA-Z][\w:.-]*)').firstMatch(token);
      if (nameMatch == null) return token;
      final tagName = nameMatch[1]!;
      final tagLower = tagName.toLowerCase();
      final isSelfClosing = token.endsWith('/>');
      final attrPart = token.substring(nameMatch.end, token.length - (isSelfClosing ? 2 : 1));
      final isUseTarget = useTargetIds.isNotEmpty &&
          _svgAttrRe.allMatches(attrPart).any((am) => am[1]!.toLowerCase() == 'id' && useTargetIds.contains(am[3]!));
      final entersPaintServer = _svgPaintServerContainerTags.contains(tagLower) || isUseTarget;
      final inPaintServer = paintServerDepth > 0 || entersPaintServer;
      final parentEnv = tagStack.isEmpty ? _svgRootDefaultEnv : tagStack.last.env;
      final nextEnv = !isSelfClosing && !inPaintServer && !hasStyleTag ? Map<String, String>.from(parentEnv) : null;

      // Parse attributes and apply lossless per-attribute cleanup first.
      final attrs = <({String name, String lower, String q, String val})>[];
      final ownStyleKeys = <String>{};
      final ownAttrNames = <String>{};
      for (final am in _svgAttrRe.allMatches(attrPart)) {
        final name = am[1]!;
        final lower = name.toLowerCase();
        final q = am[2]!;
        var val = am[3]!;
        if (_isIgnoredSvgAttr(lower)) continue;
        if (lower == 'id' && !refIds.contains(val)) continue;
        if (!_svgNoColorRewriteAttrs.contains(lower)) {
          val = val.replaceAllMapped(_svgRgbColor, _rgbToHex);
        }
        val = _cleanSvgAttrFloats(lower, val, vbMinExtent: vbMinExtent);
        ownAttrNames.add(lower);
        if (lower == 'style') {
          for (final d in val.split(';')) {
            final colon = d.indexOf(':');
            if (colon <= 0) continue;
            final sk = d.substring(0, colon).trim().toLowerCase();
            final sv = d.substring(colon + 1).trim();
            ownStyleKeys.add(sk);
            if (nextEnv != null && _svgInheritedAttrs.contains(sk)) {
              final norm = _normSvgAttrVal(sk, sv);
              if (norm != null) {
                nextEnv[sk] = norm;
              } else {
                nextEnv.remove(sk);
              }
            }
          }
        }
        attrs.add((name: name, lower: lower, q: q, val: val));
      }

      // `vector_graphics_compiler`'s `_parseStrokeAttributes` returns null
      // (discarding `stroke-opacity` / `opacity`) unless at least one
      // non-opacity `stroke*` attribute remains on the element.
      final keepStrokeAttrs = ownAttrNames.contains('stroke-opacity') ||
          ownStyleKeys.contains('stroke-opacity') ||
          ownAttrNames.contains('opacity') ||
          ownStyleKeys.contains('opacity');

      final kept = StringBuffer();
      for (final a in attrs) {
        if (!hasStyleTag && !inPaintServer) {
          final preserveStroke = keepStrokeAttrs && (a.lower == 'stroke' || a.lower.startsWith('stroke-'));
          if (_svgInheritedAttrs.contains(a.lower) && !ownStyleKeys.contains(a.lower) && !preserveStroke) {
            final norm = _normSvgAttrVal(a.lower, a.val);
            final inherited = parentEnv[a.lower];
            if (norm != null && inherited != null && norm == inherited) {
              continue;
            }
            if (nextEnv != null) {
              if (norm != null) {
                nextEnv[a.lower] = norm;
              } else {
                nextEnv.remove(a.lower);
              }
            }
          } else if (preserveStroke &&
              nextEnv != null &&
              _svgInheritedAttrs.contains(a.lower) &&
              !ownStyleKeys.contains(a.lower)) {
            final norm = _normSvgAttrVal(a.lower, a.val);
            if (norm != null) {
              nextEnv[a.lower] = norm;
            } else {
              nextEnv.remove(a.lower);
            }
          }
        }
        kept
          ..write(' ')
          ..write(a.name)
          ..write('=')
          ..write(a.q)
          ..write(a.val)
          ..write(a.q);
      }

      if (!isSelfClosing) {
        tagStack.add((tag: tagLower, env: nextEnv ?? parentEnv, paintServer: entersPaintServer));
        if (entersPaintServer) paintServerDepth++;
      }

      return '<$tagName$kept${isSelfClosing ? '/>' : '>'}';
    });

    out = out.replaceAllMapped(_svgEmptyClose, (m) => '<${m[1]}${m[2]}/>');
    if (!hasStyleTag) out = _canonicalizeSvgIds(out);
    return out;
  }

  X? _svgPicture(String? markup, {X? currentColor, Node? img, Node? svgNode}) {
    if (markup == null || markup.trim().isEmpty) {
      stats.placeholders++;
      return null;
    }
    if (!options.referenceOnly && !_hasVisibleSvgGeometry(markup)) {
      return null;
    }
    markup = _svgFontFamilies(_unfilledLines(_dashedCircles(_svgRgbaToOpacity(markup))), node: svgNode);
    // Normalize degenerate `stroke-dasharray="0"` / `"0px"` to `"none"` BEFORE
    // inheritance-aware minification: if an ancestor `<g>` sets a dasharray,
    // keeping `"none"` preserves the solid override instead of inheriting dashes,
    // while `_minifySvg` strips `"none"` when no ancestor sets `stroke-dasharray`.
    markup = markup.replaceAllMapped(
      RegExp(r'''(\s+stroke-dasharray\s*=\s*)(["'])0(?:px)?\2''', caseSensitive: false),
      (m) => '${m[1]}${m[2]}none${m[2]}',
    );
    if (!options.referenceOnly) markup = _minifySvg(markup);
    // Flatten nested `<svg>` elements and resolve percentage geometry lengths
    // against the SVG viewport (statically when viewBox/px dims are known, or
    // via a `LayoutBuilder` when the root `<svg>` has no `viewBox` and uses
    // percentage coordinates / nested `<svg>` containers). `flutter_svg`'s
    // `vector_graphics_compiler` drops nested `<svg>` and collapses `%` coords
    // on viewBox-less SVGs.
    if (_flattenResponsiveSvg(markup, currentColor: currentColor, img: img) case final resolved?) {
      if (resolved.widget != null) return resolved.widget;
      markup = resolved.staticMarkup!;
    }
    markup = _ResponsiveSvg._normalizeDiagonalSvgGradients(markup);
    if (_expandRootSvgOverflowOrLetterbox(markup, currentColor: currentColor, img: img) case final expanded?) {
      if (expanded.widget != null) return expanded.widget;
      markup = expanded.staticMarkup!;
    }
    final openMatch = RegExp(r'<svg\b[^>]*>').firstMatch(markup);
    final open = openMatch?[0] ?? '';
    final hasBox = RegExp(r'\sviewBox\s*=').hasMatch(open);
    final par = RegExp(r'''\spreserveAspectRatio\s*=\s*["']([^"']*)["']''').firstMatch(open)?[1]?.trim() ?? '';
    String? fit;
    X? alignment;
    if (!hasBox) {
      fit = 'BoxFit.none';
      alignment = const Lit('Alignment.topLeft');
    } else if (par.startsWith('none')) {
      fit = 'BoxFit.fill';
    } else if (par.isNotEmpty) {
      final m = RegExp(r'x(Min|Mid|Max)Y(Min|Mid|Max)').firstMatch(par);
      double at(String? s) => s == 'Min' ? -1 : (s == 'Max' ? 1 : 0);
      if (m != null) alignment = _alignment(at(m[1]), at(m[2]), center: true);
      if (par.contains('slice')) fit = 'BoxFit.cover';
    }
    // An img's `object-fit` other than `fill` fits the picture's natural
    // size into the box, the svg drawn whole in it (css-images-3 5.5, 5.6);
    // under `fill` the box is the svg's viewport, its own
    // preserveAspectRatio fitting it. General contrail: a 900x785 map
    // at `object-fit: cover` in a 768x340 hero, drawn contained.
    // A picture with a ratio and no natural size is sized as `contain`
    // under `none` and `scale-down` (css-images-3 5.3, the default sizing
    // algorithm: the box is the default object size). `object-view-box` is
    // not read, so a picture that sets one keeps its own fit.
    final dims = _svgDims(markup);
    final sized = dims.$1 != null && dims.$2 != null;
    final objectFit = (img?['object-view-box'] ?? 'none') != 'none'
        ? null
        : switch (img?['object-fit']) {
            'cover' => 'BoxFit.cover',
            'contain' => 'BoxFit.contain',
            'none' => sized ? 'BoxFit.none' : 'BoxFit.contain',
            'scale-down' => sized ? 'BoxFit.scaleDown' : 'BoxFit.contain',
            _ => null,
          };
    if (objectFit != null && hasBox) {
      fit = objectFit;
      final at = splitSpaces(img!['object-position'] ?? '50% 50%');
      alignment = _alignment(
        _along(at.isNotEmpty ? at[0] : '50%') ?? 0,
        _along(at.length > 1 ? at[1] : '50%') ?? 0,
        center: true,
      );
    }
    // `flutter_svg`'s `vector_graphics_compiler` ignores
    // `preserveAspectRatio="... slice"` / `"none"` and pre-letterboxes the
    // `viewBox` into the root `<svg>` `width`/`height` viewport, defeating
    // Flutter's `BoxFit.cover` / `BoxFit.fill`. Strip root viewport dimensions
    // so Flutter receives the raw `viewBox` picture and crops/fills accurately.
    if (!options.referenceOnly && hasBox && openMatch != null && (fit == 'BoxFit.cover' || fit == 'BoxFit.fill')) {
      var cleanOpen = open
          .replaceAll(RegExp(r'''\s+(?:width|height|preserveAspectRatio)\s*=\s*(?:"[^"]*"|'[^']*')'''), '')
          .replaceAllMapped(RegExp(r'''(\sstyle\s*=\s*)(["'])([^"']*)\2'''), (m) {
            final decls = m[3]!
                .split(';')
                .map((d) => d.trim())
                .where((d) {
                  if (d.isEmpty) return false;
                  final prop = d.split(':').first.trim().toLowerCase();
                  return prop != 'width' && prop != 'height';
                })
                .join(';');
            return decls.isEmpty ? '' : '${m[1]}${m[2]}$decls${m[2]}';
          })
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .replaceAll(RegExp(r'\s+>'), '>');
      markup = markup.replaceRange(openMatch.start, openMatch.end, cleanOpen);
    }
    // `flutter_svg`'s `vector_graphics_compiler` compiles a viewBox-less `<svg>`
    // with missing or non-pixel (`auto`, `%`) `width`/`height` into an infinite
    // or zero intrinsic size, causing `BoxConstraints forces an infinite width`
    // crashes or blank renders under `BoxFit.none`. Materialize finite pixel
    // dimensions (CSS px or CSS/SVG default 300×150) on the root `<svg>`.
    if (!hasBox && openMatch != null && (dims.$1 == null || dims.$2 == null)) {
      final srcNode = img ?? _useNode;
      final cssW = srcNode == null ? null : px(srcNode['width']);
      final cssH = srcNode == null ? null : px(srcNode['height']);
      final fillW = cssW != null && cssW > 0 ? cssW : (srcNode?['width']?.trim() == '100%' ? 390.0 : 300.0);
      final fillH = cssH != null && cssH > 0 ? cssH : 150.0;
      var updatedOpen = open;
      final wAttrRx = RegExp(r'''(\s+width\s*=\s*)(["'])([^"']*)\2''', caseSensitive: false);
      final hAttrRx = RegExp(r'''(\s+height\s*=\s*)(["'])([^"']*)\2''', caseSensitive: false);
      final inject = <String>[];
      if (dims.$1 == null) {
        if (wAttrRx.hasMatch(updatedOpen)) {
          updatedOpen = updatedOpen.replaceFirstMapped(wAttrRx, (m) => '${m[1]}${m[2]}${fmt(fillW)}${m[2]}');
        } else {
          inject.add(' width="${fmt(fillW)}"');
        }
      }
      if (dims.$2 == null) {
        if (hAttrRx.hasMatch(updatedOpen)) {
          updatedOpen = updatedOpen.replaceFirstMapped(hAttrRx, (m) => '${m[1]}${m[2]}${fmt(fillH)}${m[2]}');
        } else {
          inject.add(' height="${fmt(fillH)}"');
        }
      }
      if (inject.isNotEmpty) {
        updatedOpen = '${updatedOpen.substring(0, 4)}${inject.join()}${updatedOpen.substring(4)}';
      }
      if (updatedOpen != open) {
        markup = markup.replaceRange(openMatch.start, openMatch.end, updatedOpen);
      }
    }
    if ((img ?? _useNode) case final source?) {
      _assetsOf(source).glyphs[markup] = source.active.contains('scheme:dark');
    }
    final name = _svgs.putIfAbsent(markup, () => '_svg${_svgs.length}');
    final hasAlt = !options.referenceOnly && img != null && img.attrs.containsKey('alt');
    final altText = hasAlt ? img.attrs['alt']!.replaceAll(RegExp(r'\s+'), ' ').trim() : '';
    return Call(
      'SvgPicture.string',
      pos: [Lit(name)],
      named: {
        'fit': fit == null ? null : Lit(fit),
        'alignment': alignment,
        'theme': currentColor == null ? null : Call('SvgTheme', named: {'currentColor': currentColor}),
        if (hasAlt && altText.isNotEmpty) 'semanticsLabel': Lit.string(altText),
        if (hasAlt && altText.isEmpty) 'excludeFromSemantics': const Lit('true'),
      },
      ctorConst: false,
    );
  }

  /// SVG 1.1 / `flutter_svg` (`vector_graphics_compiler`) compatibility: split
  /// CSS `rgba(r, g, b, a)` / `rgb(r g b / a)` on `stop-color`, `fill`, and
  /// `stroke` (when `a < 1`) into `rgb(r, g, b)` plus the paired `*-opacity`
  /// attribute (multiplying with any existing opacity attribute).
  static String _svgRgbaToOpacity(String markup) {
    if (!markup.contains('rgba(') && !markup.contains('/')) return markup;
    final colorRx = RegExp(
      r'rgba?\(\s*(\d{1,3})\s*[,\s]\s*(\d{1,3})\s*[,\s]\s*(\d{1,3})\s*[,/]\s*([0-9.]+%?)\s*\)',
      caseSensitive: false,
    );
    double? parseAlpha(String raw) {
      final pct = raw.endsWith('%');
      final v = double.tryParse(pct ? raw.substring(0, raw.length - 1) : raw);
      if (v == null) return null;
      return (pct ? v / 100.0 : v).clamp(0.0, 1.0);
    }

    String fmtAlpha(double a) {
      if (a <= 0) return '0';
      if (a >= 1) return '1';
      final s = a.toStringAsFixed(4).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
      return s.isEmpty ? '0' : s;
    }

    const pairs = [('stop-color', 'stop-opacity'), ('fill', 'fill-opacity'), ('stroke', 'stroke-opacity')];
    return markup.replaceAllMapped(RegExp(r'''<[a-zA-Z][\w:.-]*(?:[^>"']|"[^"]*"|'[^']*')*>'''), (tm) {
      var tag = tm[0]!;
      if (!tag.contains('rgba(') && !tag.contains('rgb(')) return tag;
      for (final (colorAttr, opAttr) in pairs) {
        final attrRx = RegExp('''(\\s+$colorAttr\\s*=\\s*)(["'])([^"']*)\\2''', caseSensitive: false);
        final m = attrRx.firstMatch(tag);
        if (m == null) continue;
        final cm = colorRx.firstMatch(m[3]!);
        if (cm == null) continue;
        final alpha = parseAlpha(cm[4]!);
        if (alpha == null || alpha >= 1.0) continue;
        final rgb = 'rgb(${cm[1]}, ${cm[2]}, ${cm[3]})';
        final opRx = RegExp('''(\\s+$opAttr\\s*=\\s*)(["'])([^"']*)\\2''', caseSensitive: false);
        final om = opRx.firstMatch(tag);
        if (om != null) {
          final prev = double.tryParse(om[3]!.trim()) ?? 1.0;
          tag = tag.replaceRange(m.start, m.end, '${m[1]}${m[2]}$rgb${m[2]}');
          tag = tag.replaceFirstMapped(opRx, (o) => '${o[1]}${o[2]}${fmtAlpha(prev * alpha)}${o[2]}');
        } else {
          tag = tag.replaceRange(m.start, m.end, '${m[1]}${m[2]}$rgb${m[2]} $opAttr="${fmtAlpha(alpha)}"');
        }
      }
      // Also handle inline `style="...stop-color: rgba(...)..."`.
      final styleRx = RegExp(r'''(\s+style\s*=\s*)(["'])([^"']*)\2''', caseSensitive: false);
      final sm = styleRx.firstMatch(tag);
      if (sm != null && (sm[3]!.contains('rgba(') || sm[3]!.contains('/'))) {
        final decls = [for (final d in sm[3]!.split(';')) if (d.trim().isNotEmpty) d.trim()];
        final map = <String, String>{};
        final order = <String>[];
        for (final d in decls) {
          final colon = d.indexOf(':');
          if (colon <= 0) continue;
          final k = d.substring(0, colon).trim().toLowerCase();
          final v = d.substring(colon + 1).trim();
          if (!map.containsKey(k)) order.add(k);
          map[k] = v;
        }
        var changed = false;
        for (final (colorAttr, opAttr) in pairs) {
          final v = map[colorAttr];
          if (v == null) continue;
          final cm = colorRx.firstMatch(v);
          if (cm == null) continue;
          final alpha = parseAlpha(cm[4]!);
          if (alpha == null || alpha >= 1.0) continue;
          map[colorAttr] = 'rgb(${cm[1]}, ${cm[2]}, ${cm[3]})';
          final prev = double.tryParse(map[opAttr] ?? '') ?? 1.0;
          if (!map.containsKey(opAttr)) order.add(opAttr);
          map[opAttr] = fmtAlpha(prev * alpha);
          changed = true;
        }
        if (changed) {
          final next = [for (final k in order) '$k:${map[k]}'].join(';');
          tag = tag.replaceRange(sm.start, sm.end, '${sm[1]}${sm[2]}$next${sm[2]}');
        }
      }
      return tag;
    });
  }

  /// SVG 2 §11.1.2 and CSS Fonts 4 §5. The vector renderer accepts one
  /// Flutter family name. Select the registered face just as HTML text does,
  /// and inject inherited CSS `font-family` onto `<text>` elements lacking one.
  String _svgFontFamilies(String markup, {Node? node}) {
    if (!RegExp(r'<text\b', caseSensitive: false).hasMatch(markup)) return markup;
    String? resolveFamily(String rawNames) {
      final names = rawNames.replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&amp;', '&');
      final res = _resolveFamily(names);
      final faces = _stretched(res.family, 100, systemOnly: res.systemOnly);
      if (faces.isEmpty) return null;
      final loaded = _loadFamily(faces.first);
      final bundled = options.package != null && !faces.first.system;
      return bundled ? 'packages/${options.package}/$loaded' : loaded;
    }

    final rawInherited = node?.text?['font-family'] ?? node?['font-family'] ?? (node != null ? _inheritedText(node)['font-family'] : null);
    final inheritedResolved = rawInherited == null ? null : resolveFamily(rawInherited);
    final hasGroupFont = RegExp(r'''<(?:svg|g)\b(?:[^>"']|"[^"]*"|'[^']*')*\bfont-family\s*[:=]''', caseSensitive: false).hasMatch(markup);

    return markup.replaceAllMapped(
      RegExp(r'''<(text|tspan|g|svg)\b((?:[^>"']|"[^"]*"|'[^']*')*)(/?)>''', caseSensitive: false),
      (tag) {
        final tagName = tag[1]!;
        var body = tag[2]!;
        final slash = tag[3]!;
        var hasFontAttr = false;
        body = body.replaceAllMapped(RegExp(r'''(\s+[\w:.-]+)\s*=\s*(["'])(.*?)\2''', dotAll: true), (attr) {
          final key = attr[1]!.trim().toLowerCase();
          if (key == 'font-family') {
            hasFontAttr = true;
            final resolved = resolveFamily(attr[3]!);
            if (resolved == null) return attr[0]!;
            return '${attr[1]}="${const HtmlEscape(HtmlEscapeMode.attribute).convert(resolved)}"';
          }
          if (key == 'style' && attr[3]!.toLowerCase().contains('font-family')) {
            hasFontAttr = true;
            final nextStyle = attr[3]!.replaceAllMapped(
              RegExp(r'(font-family\s*:\s*)([^;]+)', caseSensitive: false),
              (m) {
                final resolved = resolveFamily(m[2]!.trim());
                return resolved == null ? m[0]! : '${m[1]}$resolved';
              },
            );
            return '${attr[1]}=${attr[2]}$nextStyle${attr[2]}';
          }
          return attr[0]!;
        });
        if (!hasFontAttr &&
            !hasGroupFont &&
            tagName.toLowerCase() == 'text' &&
            inheritedResolved != null) {
          body = '$body font-family="${const HtmlEscape(HtmlEscapeMode.attribute).convert(inheritedResolved)}"';
        }
        return '<$tagName$body$slash>';
      },
    );
  }

  /// An img whose src is a data URL (RFC 2397): svg markup is drawn as the
  /// page's other svgs are; a raster's bytes go in the file, once each, as
  /// `final _image<n>`, its natural size read off its header.
  X? _dataImage(Node n, String src) {
    final comma = src.indexOf(',');
    final head = comma < 0 ? '' : src.substring(5, comma).toLowerCase();
    final body = comma < 0 ? '' : src.substring(comma + 1);
    final isBase64 = head.split(';').contains('base64');
    List<int>? bytes;
    try {
      bytes = isBase64 ? base64Decode(body.replaceAll(RegExp(r'\s'), '')) : _percentDecoded(body);
    } on FormatException {
      bytes = null;
    }
    if (bytes == null) {
      stats.gap('img data URL not readable');
      stats.placeholders++;
      return null;
    }
    if (head.startsWith('image/svg')) {
      final markup = utf8.decode(bytes, allowMalformed: true);
      _natural[n] = _svgDims(markup);
      return _svgPicture(markup, img: n);
    }
    final size = rasterSize(bytes);
    if (size == null) {
      stats.gap('img data URL not a known raster');
      stats.placeholders++;
      return null;
    }
    _natural[n] = (size.$1, size.$2, size.$2 > 0 ? size.$1 / size.$2 : null);
    final b64 = isBase64 ? body.replaceAll(RegExp(r'\s'), '') : base64Encode(bytes);
    final name = _images.putIfAbsent(b64, () => '_image${_images.length}');
    final fit = switch (n['object-fit']) {
      'cover' => 'BoxFit.cover',
      'contain' => 'BoxFit.contain',
      'none' => 'BoxFit.none',
      'scale-down' => 'BoxFit.scaleDown',
      _ => 'BoxFit.fill',
    };
    final at = splitSpaces(n['object-position'] ?? '50% 50%');
    final ax = _along(at.isNotEmpty ? at[0] : '50%') ?? 0, ay = _along(at.length > 1 ? at[1] : '50%') ?? 0;
    return Call(
      'Image.memory',
      pos: [Lit(name, k: false)],
      named: {'fit': Lit(fit), 'alignment': _alignment(ax, ay, center: true)},
      ctorConst: false,
    );
  }

  /// A picture's natural width and height (FORMAT v2.4): as the page
  /// states it, else off its file's header; null where neither says.
  (double, double)? _pictureSize(String id) {
    if (page.pictures[id] case final s?) return s;
    final path = _pictureFile(id);
    if (path == null || path.endsWith('.svg')) return null;
    return _rasterFiles.putIfAbsent(path, () => _readRaster(path));
  }

  /// The file of picture [id] in the page's pictures folder, whichever of
  /// the extensions the resolver writes it has; null where there is none.
  String? _pictureFile(String id) {
    if (page.pictureResources[id]?.sourcePath case final path? when File(path).existsSync()) return path;
    final dir = page.picsDir;
    if (dir == null) return null;
    final key = '$dir/$id';
    if (_pictureFiles.containsKey(key)) return _pictureFiles[key];
    for (final ext in const ['png', 'jpg', 'gif', 'webp', 'svg']) {
      final f = File('$dir/$id.$ext');
      if (f.existsSync()) return _pictureFiles[key] = f.path;
    }
    return _pictureFiles[key] = null;
  }

  /// Whether [n]'s picture fills its box and the box is sized by its layout
  /// (a percentage, a share of a line or track, its natural size scaled)
  /// rather than a whole number of pixels it states. Blink paints a replaced
  /// element's image into its content rect snapped before device scaling, where
  /// Flutter draws it at the fractional edges and they blend: a cover photo
  /// in a column 124.67px wide (css_box's SnappedPicture).
  bool _snapsPicture(Node n) {
    if (!const {'cover', 'fill'}.contains(n['object-fit'] ?? 'fill')) return false;
    bool whole(String side) {
      final len = parseLen(n[side]);
      return len != null && len.isPx && len.px == len.px.roundToDouble();
    }

    return !whole('width') || !whole('height');
  }

  /// [image] painted as Blink paints it, where [_snapsPicture]: a cover
  /// picture placed by its natural size, its fit and its position, and
  /// drawn to fill that rect; a filling one as it is. A cover picture of no
  /// known size is left as it is.
  X _snappedPicture(Node n, Call image) {
    if (!options.referenceOnly) return image;
    if (!_snapsPicture(n)) return image;
    final Call snapped;
    if ((n['object-fit'] ?? 'fill') == 'fill') {
      snapped = Call('SnappedPicture', named: {'child': image});
    } else if (_natural[n] case (final double w, final double h, _) when w > 0 && h > 0) {
      snapped = Call(
        'SnappedPicture',
        named: {
          'natural': Call('Size', pos: [nx(w), nx(h)]),
          'fit': image.named['fit'],
          'alignment': image.named['alignment'],
          'child': Call(
            image.name,
            pos: image.pos,
            named: {...image.named, 'fit': const Lit('BoxFit.fill'), 'alignment': null},
            ctorConst: false,
          ),
        },
        ctorConst: false,
      );
    } else {
      return image;
    }
    _usesCssBox = true;
    return _cssBox(snapped, 'a raster image snapped to whole CSS pixels');
  }

  bool _isConfinedLocalFile(String src) {
    final f = File(src);
    if (!f.existsSync()) return false;
    final String real;
    try {
      real = f.resolveSymbolicLinksSync();
    } catch (_) {
      return false;
    }
    final sep = Platform.pathSeparator;
    final roots = <String>[
      if (page.picsDir case final d? when d.isNotEmpty) d,
      if (page.source.isNotEmpty)
        FileSystemEntity.isDirectorySync(page.source) ? page.source : File(page.source).parent.path,
    ];
    for (final rawRoot in roots) {
      final dir = Directory(rawRoot);
      if (!dir.existsSync()) continue;
      final String rootReal;
      try {
        rootReal = dir.resolveSymbolicLinksSync();
      } catch (_) {
        continue;
      }
      final clean = rootReal.endsWith(sep) && rootReal.length > 1
          ? rootReal.substring(0, rootReal.length - 1)
          : rootReal;
      if (real == clean || real.startsWith('$clean$sep')) return true;
    }
    return false;
  }

  X? _image(Node n) {
    final src = n.attrs['src'] ?? '';
    if (src.toLowerCase().endsWith('.svg')) {
      final markup = _svgFiles.putIfAbsent(src, () {
        if (!_isConfinedLocalFile(src)) return null;
        return File(src).readAsStringSync();
      });
      if (markup != null) {
        _natural[n] = _svgDims(markup);
        return _svgPicture(markup, img: n);
      }
    }
    if (src.startsWith('data:')) return _dataImage(n, src);
    if (!src.startsWith('picture:')) {
      // Not drawn, but sized: a file inside the page's own directory gives its
      // natural size off its header without reading arbitrary host paths.
      final size =
          n.natural ??
          (src.startsWith('/') && _isConfinedLocalFile(src)
              ? _rasterFiles.putIfAbsent(src, () => _readRaster(src))
              : null);
      if (size != null) _natural[n] = (size.$1, size.$2, size.$2 > 0 ? size.$1 / size.$2 : null);
      stats.gap('img src not a picture');
      stats.placeholders++;
      return null;
    }
    final id = src.substring('picture:'.length);
    _assetsOf(n).pictures.add(id);
    // An svg picture is drawn as the page's own svgs are (an Image draws
    // no svg).
    final path = _pictureFile(id);
    if (path != null && path.endsWith('.svg')) {
      final markup = _svgFiles.putIfAbsent(path, () => File(path).readAsStringSync());
      if (markup != null) {
        _natural[n] = _svgDims(markup);
        return _svgPicture(markup, img: n);
      }
    }
    if ((n.natural ?? _pictureSize(id)) case (final w, final h)) {
      _natural[n] = (w, h, h > 0 ? w / h : null);
    } else if (page.pictureResources[id]?.aspectRatio case final ratio? when ratio > 0) {
      _natural[n] = (null, null, ratio);
    }
    if (options.package != null && path == null && !page.pictureResources.containsKey(id)) {
      stats.gap('missing picture: $id');
      stats.placeholders++;
      return null;
    }
    pictureIds.add(id);
    _usesPictures = true;
    final fit = switch (n['object-fit']) {
      'cover' => 'BoxFit.cover',
      'contain' => 'BoxFit.contain',
      'none' => 'BoxFit.none',
      'scale-down' => 'BoxFit.scaleDown',
      _ => 'BoxFit.fill',
    };
    // object-position, 50% 50% unless stated (css-images-3 5.6).
    final at = splitSpaces(n['object-position'] ?? '50% 50%');
    final ax = _along(at.isNotEmpty ? at[0] : '50%') ?? 0, ay = _along(at.length > 1 ? at[1] : '50%') ?? 0;
    final hasAlt = !options.referenceOnly && n.attrs.containsKey('alt');
    final altText = hasAlt ? n.attrs['alt']!.replaceAll(RegExp(r'\s+'), ' ').trim() : '';
    return Call(
      'Image',
      named: {
        'image': Call('pictures', pos: [_assetLiteral(n, id)], ctorConst: false),
        'fit': Lit(fit),
        'alignment': _alignment(ax, ay, center: true),
        if (hasAlt && altText.isNotEmpty) 'semanticLabel': Lit.string(altText),
        if (hasAlt && altText.isEmpty) 'excludeFromSemantics': const Lit('true'),
      },
      ctorConst: false,
    );
  }
}

/// The bytes of a data URL's body that is not base64: each `%` and two hex
/// digits a byte, everything else its UTF-8. A `%` that starts no escape
/// is itself, as a browser reads it (url 4.4, percent-decode), where
/// [Uri.decodeComponent] throws.
List<int> _percentDecoded(String s) {
  int? hex(int i) => i < s.length ? int.tryParse(s[i], radix: 16) : null;
  final out = <int>[];
  for (var i = 0; i < s.length; i++) {
    final hi = s[i] == '%' ? hex(i + 1) : null, lo = hi == null ? null : hex(i + 2);
    if (hi != null && lo != null) {
      out.add(hi * 16 + lo);
      i += 2;
    } else {
      out.addAll(utf8.encode(s[i]));
    }
  }
  return out;
}

(double, double)? _readRaster(String path) {
  try {
    final f = File(path);
    return f.existsSync() ? rasterSize(f.readAsBytesSync()) : null;
  } on FileSystemException {
    return null;
  }
}

/// A Dart string literal of [s]: raw and multi-line where it can be.
String _raw(String s) =>
    s.contains("'''") || s.endsWith("'") || s.contains('\r') || s.startsWith('\n') ? str(s) : "r'''$s'''";

/// A line segment has no interior to fill (SVG 2 §13.4). flutter_svg's
/// path renderer can draw its fill as a hairline under a translucent stroke.
const _svgNumber = r'[+-]?(?:[0-9]+(?:[.][0-9]*)?|[.][0-9]+)(?:[eE][+-]?[0-9]+)?';
const _svgPoint = '$_svgNumber[\\s,]*$_svgNumber';
final _oneSegment = RegExp('^\\s*[Mm]\\s*$_svgPoint\\s*(?:[HhVv]\\s*$_svgNumber|[Ll]\\s*$_svgPoint)\\s*[Zz]?\\s*\$');
final _pathData = RegExp(r'''\sd\s*=\s*(["'])(.*?)\1''', dotAll: true);

String _unfilledLines(String markup) => markup.replaceAllMapped(
  RegExp(r'<(line|path)\b([^>]*?)(/?)>'),
  (m) {
    final attrs = m[2]!;
    if (m[1] == 'path' && !_oneSegment.hasMatch(_pathData.firstMatch(attrs)?[2] ?? '')) return m[0]!;
    final rest = attrs.replaceAll(RegExp(r'''\sfill\s*=\s*("[^"]*"|'[^']*')'''), '');
    return '<${m[1]}$rest fill="none"${m[3]}>';
  },
);

/// SVG 2 §§10.3, 13.5.6. A circle's stroke starts at three o'clock.
/// vector_graphics starts its oval at twelve and discards dashoffset.
/// Describe the painted arcs in the circle's own units before its transform.
String _dashedCircles(String markup) {
  if (!markup.contains('<circle') || !markup.contains('stroke-dasharray')) return markup;
  return markup.replaceAllMapped(
    RegExp(r'''<circle\b((?:[^>"']|"[^"]*"|'[^']*')*?)(?:/\s*>|>\s*</circle\s*>)'''),
    (tag) {
      final attrs = tag[1]!;
      final attr = RegExp(r'''\s+([\w:.-]+)\s*=\s*(["'])(.*?)\2''', dotAll: true);
      final values = {for (final m in attr.allMatches(attrs)) m[1]!: m[3]!};
      final dash = values['stroke-dasharray'];
      if (dash == null || values['fill'] != 'none' || values.containsKey('style')) return tag[0]!;
      double? number(String? s) {
        if (s == null) return null;
        var t = s.trim();
        final cm = RegExp(r'^calc\(\s*(.+?)\s*\)$', caseSensitive: false).firstMatch(t);
        if (cm != null) t = cm[1]!.trim();
        return double.tryParse(t.replaceFirst(RegExp(r'px$', caseSensitive: false), ''));
      }
      final r = number(values['r']), cx = number(values['cx'] ?? '0'), cy = number(values['cy'] ?? '0');
      final offset = number(values['stroke-dashoffset'] ?? '0');
      if (r == null || r <= 0 || cx == null || cy == null || offset == null) return tag[0]!;
      final length = 2 * math.pi * r;
      final pathLength = number(values['pathLength'] ?? length.toString());
      if (pathLength == null || pathLength <= 0) return tag[0]!;
      final intervals = <double>[];
      for (final part in dash.trim().split(RegExp(r'[\s,]+'))) {
        final n = number(part);
        if (n == null || n <= 0 || !n.isFinite) return tag[0]!;
        intervals.add(n * length / pathLength);
      }
      if (intervals.length.isOdd) intervals.addAll([...intervals]);
      final period = intervals.reduce((a, b) => a + b);
      // Keep very dense patterns compact in the original vector renderer.
      if (!length.isFinite || !period.isFinite || !offset.isFinite || length / period * intervals.length > 4096) {
        return tag[0]!;
      }
      var phase = (offset * length / pathLength) % period;
      var index = 0;
      while (index < intervals.length - 1 && phase >= intervals[index]) {
        phase -= intervals[index++];
      }
      final spans = <(double, double)>[];
      for (var at = 0.0; at < length;) {
        final end = math.min(length, at + intervals[index] - phase);
        if (index.isEven && end > at) spans.add((at, end));
        at = end;
        phase = 0;
        index = (index + 1) % intervals.length;
      }
      final kept = attrs.replaceAllMapped(attr, (m) =>
          const {'cx', 'cy', 'r', 'pathLength', 'stroke-dasharray', 'stroke-dashoffset'}.contains(m[1]) ? '' : m[0]!);
      if (spans.length == 1 && spans.first == (0.0, length)) {
        return '<circle$kept cx="$cx" cy="$cy" r="$r" stroke-dasharray="none"/>';
      }
      // A dash crossing the closing point has one join there, without caps.
      if (spans.length > 1 && spans.first.$1 == 0 && spans.last.$2 == length) {
        final first = spans.removeAt(0), last = spans.removeLast();
        spans.add((last.$1, length + first.$2));
      }
      String point(double at) => '${fmt(cx + r * math.cos(at / r))} ${fmt(cy + r * math.sin(at / r))}';
      // Arcs over half the circle are drawn as two halves, so a dash whose
      // ends nearly meet keeps distinct end points after rounding.
      String arc(double a, double b) => 'A${fmt(r)} ${fmt(r)} 0 0 1 ${point(b)}';
      final arcs = [
        for (final (a, b) in spans)
          b - a > length / 2 ? 'M${point(a)} ${arc(a, (a + b) / 2)} ${arc((a + b) / 2, b)}' : 'M${point(a)} ${arc(a, b)}',
      ];
      return '<path$kept stroke-dasharray="none" d="${arcs.join(' ')}"/>';
    },
  );
}

/// An indexed `<symbol>`, nested `<svg>`, or `<defs>` target from a page-level SVG sprite sheet.
class _SvgRefTarget {
  const _SvgRefTarget({
    required this.tag,
    required this.inner,
    required this.full,
    this.viewBox,
    this.preserveAspectRatio,
    this.width,
    this.height,
    this.attrs = const {},
    this.insideDefs = false,
  });
  final String tag;
  final String inner;
  final String full;
  final String? viewBox;
  final String? preserveAspectRatio;
  final String? width;
  final String? height;
  final Map<String, String> attrs;
  final bool insideDefs;
}

final _svgAttrRe = RegExp(r'''\s+([\w:.-]+)\s*=\s*(["'])(.*?)\2''', dotAll: true);
final _svgSymbolRe = RegExp(r'''<symbol\b((?:[^>"']|"[^"]*"|'[^']*')*)>([\s\S]*?)</symbol\s*>''', caseSensitive: false);
final _svgUseRe = RegExp(r'''<use\b((?:[^>"']|"[^"]*"|'[^']*')*?)(?:/\s*>|>\s*</use\s*>)''', caseSensitive: false);
final _svgDefElRe = RegExp(
  r'''<(linearGradient|radialGradient|clipPath|mask|g|path|circle|rect|ellipse|line|polygon|polyline)\b((?:[^>"']|"[^"]*"|'[^']*')*)(?:/>|>([\s\S]*?)</\1\s*>)''',
  caseSensitive: false,
);
final _svgOpenRe = RegExp(r'''<svg\b(?:[^>"']|"[^"]*"|'[^']*')*>''', caseSensitive: false);
final _svgDefOrSvgTokenRe = RegExp(
  r'''<(/?)(svg|defs|symbol|clipPath|mask|pattern)\b((?:[^>"']|"[^"]*"|'[^']*')*?)(/?)>''',
  caseSensitive: false,
);

/// Scans balanced nested `<svg id="...">...</svg>` elements inside [markup]
/// (skipping the outer root `<svg>` element) so `<use href="#svgId">` can be
/// inlined identically to `<symbol>` (SVG 2 §5.6), recording whether each
/// target lives inside a non-rendered definition container (`<defs>`, etc.).
Map<String, _SvgRefTarget> _findNestedSvgTargets(String markup) {
  final found = <String, _SvgRefTarget>{};
  final rootOpen = _svgOpenRe.firstMatch(markup);
  if (rootOpen == null) return found;
  var defDepth = 0;
  final stack = <({int start, int bodyStart, String attrs, bool insideDefs})>[];
  for (final m in _svgDefOrSvgTokenRe.allMatches(markup, rootOpen.end)) {
    final closing = m[1] == '/';
    final tag = m[2]!.toLowerCase();
    final attrs = m[3] ?? '';
    final selfClosing = m[4] == '/';
    if (tag != 'svg') {
      if (closing) {
        if (defDepth > 0) defDepth--;
      } else if (!selfClosing) {
        defDepth++;
      }
      continue;
    }
    if (closing) {
      if (stack.isEmpty) continue;
      final open = stack.removeLast();
      final a = _parseXmlAttrs(open.attrs);
      final id = a['id'];
      if (id != null && id.isNotEmpty) {
        found.putIfAbsent(
          id,
          () => _SvgRefTarget(
            tag: 'svg',
            inner: markup.substring(open.bodyStart, m.start),
            full: markup.substring(open.start, m.end),
            viewBox: a['viewBox'],
            preserveAspectRatio: a['preserveAspectRatio'],
            width: a['width'],
            height: a['height'],
            attrs: a,
            insideDefs: open.insideDefs,
          ),
        );
      }
    } else if (!selfClosing) {
      stack.add((start: m.start, bodyStart: m.end, attrs: attrs, insideDefs: defDepth > 0));
    }
  }
  return found;
}

String? _inlineStyleProp(String? style, String prop) {
  if (style == null || style.isEmpty) return null;
  String? found;
  for (final decl in style.split(';')) {
    final idx = decl.indexOf(':');
    if (idx <= 0) continue;
    if (decl.substring(0, idx).trim().toLowerCase() == prop) {
      final v = decl.substring(idx + 1).trim();
      if (v.isNotEmpty) found = v;
    }
  }
  return found;
}

String? _svgAttrVisibility(Map<String, String> a) {
  final st = _inlineStyleProp(a['style'], 'visibility')?.toLowerCase();
  if (st == 'visible' || st == 'hidden' || st == 'collapse') return st;
  final v = a['visibility']?.trim().toLowerCase();
  if (v == 'visible' || v == 'hidden' || v == 'collapse') return v;
  return null;
}

bool _svgAttrHardHidden(Map<String, String> a) {
  final disp = (_inlineStyleProp(a['style'], 'display') ?? a['display'])?.trim().toLowerCase();
  if (disp == 'none') return true;
  final opRaw = _inlineStyleProp(a['style'], 'opacity') ?? a['opacity'];
  if (opRaw != null) {
    final s = opRaw.trim();
    final op = s.endsWith('%') ? double.tryParse(s.substring(0, s.length - 1).trim()) : double.tryParse(s);
    if (op != null && op <= 0) return true;
  }
  return false;
}

const _svgUndrawnVisTags = {
  'defs',
  'clippath',
  'mask',
  'lineargradient',
  'radialgradient',
  'pattern',
  'filter',
  'style',
  'title',
  'desc',
};

const _svgLeafVisTags = {
  'rect',
  'path',
  'circle',
  'ellipse',
  'line',
  'polygon',
  'polyline',
  'image',
  'text',
  'tspan',
  'use',
};

/// Materializes inherited `visibility: hidden` directly onto each hidden leaf
/// shape inside [markup] while removing `visibility="hidden"` from containers
/// so `flutter_svg` honors explicitly `visibility="visible"` descendants.
String _applyInheritedSvgVisibility(String markup, {required bool inheritedHidden}) {
  final buf = StringBuffer();
  final visStack = <bool>[inheritedHidden];
  var undrawnDepth = 0;
  var cursor = 0;
  for (final m in _ResponsiveSvg._svgTagTokenRx.allMatches(markup)) {
    if (m.start > cursor) buf.write(markup.substring(cursor, m.start));
    cursor = m.end;
    final token = m[0]!;
    final isClosing = token.startsWith('</');
    final isSelfClosing = !isClosing && token.endsWith('/>');
    final nameMatch = RegExp(r'^</?([a-zA-Z][\w:.-]*)').firstMatch(token);
    if (nameMatch == null) {
      buf.write(token);
      continue;
    }
    final tagLower = nameMatch[1]!.toLowerCase();
    if (isClosing) {
      if (undrawnDepth > 0) {
        if (_svgUndrawnVisTags.contains(tagLower)) undrawnDepth--;
      } else if (visStack.length > 1) {
        visStack.removeLast();
      }
      buf.write(token);
      continue;
    }
    if (undrawnDepth > 0) {
      if (!isSelfClosing && _svgUndrawnVisTags.contains(tagLower)) undrawnDepth++;
      buf.write(token);
      continue;
    }
    if (_svgUndrawnVisTags.contains(tagLower)) {
      if (!isSelfClosing) undrawnDepth++;
      buf.write(token);
      continue;
    }
    final attrPart = token.substring(nameMatch.end, token.length - (isSelfClosing ? 2 : 1));
    final a = _parseXmlAttrs(attrPart);
    final ownVis = _svgAttrVisibility(a);
    final elHidden = ownVis == 'visible'
        ? false
        : (ownVis == 'hidden' || ownVis == 'collapse')
            ? true
            : visStack.last;
    if (!isSelfClosing) visStack.add(elHidden);

    if (_svgLeafVisTags.contains(tagLower)) {
      if (elHidden && ownVis != 'hidden' && ownVis != 'collapse') {
        final insertAt = token.length - (isSelfClosing ? 2 : 1);
        buf.write(token.substring(0, insertAt));
        buf.write(' visibility="hidden"');
        buf.write(token.substring(insertAt));
      } else {
        buf.write(token);
      }
    } else if (ownVis == 'hidden' || ownVis == 'collapse') {
      var cleaned = token.replaceAll(RegExp(r'''\s+visibility\s*=\s*(["'])(?:hidden|collapse)\1''', caseSensitive: false), '');
      cleaned = cleaned.replaceAllMapped(RegExp(r'''(\s+style\s*=\s*)(["'])([^"']*)\2''', caseSensitive: false), (sm) {
        final kept = sm[3]!
            .split(';')
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty && p.split(':')[0].trim().toLowerCase() != 'visibility')
            .join('; ');
        return kept.isEmpty ? '' : '${sm[1]}${sm[2]}$kept${sm[2]}';
      });
      buf.write(cleaned);
    } else {
      buf.write(token);
    }
  }
  if (cursor < markup.length) buf.write(markup.substring(cursor));
  return buf.toString();
}

Map<String, String> _parseXmlAttrs(String attrs) => {
  for (final m in _svgAttrRe.allMatches(attrs)) m[1]!: m[3]!,
};

/// Strips SVG initial-default paint attributes (`fill="rgb(0, 0, 0)"`,
/// `stroke="none"`, `stroke-width="1"`, `stroke-linecap="butt"`,
/// `stroke-linejoin="miter"`) frozen onto unstyled shapes inside hidden
/// `<symbol>` sprite templates so they inherit from `<use>` (SVG 2 §5.6).
String _stripFrozenSymbolDefaults(String inner) => inner.replaceAllMapped(
  RegExp(r'''<(path|circle|rect|ellipse|line|polyline|polygon)\b((?:[^>"']|"[^"]*"|'[^']*')*?)(/?)>''', caseSensitive: false),
  (m) {
    final attrs = m[2]!;
    final parsed = _parseXmlAttrs(attrs);
    final fill = parsed['fill']?.trim().toLowerCase();
    final stroke = parsed['stroke']?.trim().toLowerCase();
    if (!((fill == 'rgb(0, 0, 0)' || fill == '#000' || fill == '#000000' || fill == 'black') && stroke == 'none')) {
      return m[0]!;
    }
    final cleaned = attrs.replaceAllMapped(_svgAttrRe, (am) {
      final k = am[1]!;
      final v = am[3]!.trim().toLowerCase();
      if (k == 'fill' && (v == 'rgb(0, 0, 0)' || v == '#000' || v == '#000000' || v == 'black')) return '';
      if (k == 'stroke' && v == 'none') return '';
      if (k == 'stroke-width' && (v == '1' || v == '1px')) return '';
      if (k == 'stroke-linecap' && v == 'butt') return '';
      if (k == 'stroke-linejoin' && v == 'miter') return '';
      return am[0]!;
    });
    return '<${m[1]}$cleaned${m[3]}>';
  },
);

extension _SvgSpritesAndTextPath on Emitter {
  /// Lazily indexes all `<symbol id="...">` and paint/shape `<defs>` targets
  /// across every SVG in the page (SVG 2 §5.6 document-level sprite sheets).
  Map<String, _SvgRefTarget> _svgRefTargets() {
    if (_svgRefCache case final cached?) return cached;
    final map = <String, _SvgRefTarget>{};
    for (final el in _elements) {
      final s = el.svg;
      if (s == null || !s.contains('id=')) continue;
      for (final m in _svgSymbolRe.allMatches(s)) {
        final a = _parseXmlAttrs(m[1]!);
        final id = a['id'];
        if (id == null || id.isEmpty) continue;
        map.putIfAbsent(
          id,
          () => _SvgRefTarget(
            tag: 'symbol',
            inner: m[2]!,
            full: m[0]!,
            viewBox: a['viewBox'],
            preserveAspectRatio: a['preserveAspectRatio'],
            width: a['width'],
            height: a['height'],
            attrs: a,
          ),
        );
      }
      for (final entry in _findNestedSvgTargets(s).entries) {
        map.putIfAbsent(entry.key, () => entry.value);
      }
      for (final m in _svgDefElRe.allMatches(s)) {
        final a = _parseXmlAttrs(m[2]!);
        final id = a['id'];
        if (id == null || id.isEmpty) continue;
        map.putIfAbsent(
          id,
          () => _SvgRefTarget(
            tag: m[1]!,
            inner: m[3] ?? '',
            full: m[0]!,
            viewBox: a['viewBox'],
            preserveAspectRatio: a['preserveAspectRatio'],
            attrs: a,
          ),
        );
      }
    }
    return _svgRefCache = map;
  }

  /// SVG 2 §5.6: resolves `<use href="#id">` / `<use xlink:href="#id">` against
  /// local and page-level `<symbol>` sprite sheets so `flutter_svg` can render
  /// standalone SVG icons with their symbol `viewBox` and `currentColor`.
  String _resolveSvgUses(String markup) {
    if (!markup.contains('<use') && !markup.contains('<USE')) return markup;
    final globalTargets = _svgRefTargets();
    var out = markup;
    var useClipSeq = 0;
    final inlinedSvgTargets = <String, String>{};
    final localSymbols = <String, _SvgRefTarget>{};
    for (final m in _svgSymbolRe.allMatches(out)) {
      final a = _parseXmlAttrs(m[1]!);
      final id = a['id'];
      if (id != null && id.isNotEmpty) {
        localSymbols[id] = _SvgRefTarget(
          tag: 'symbol',
          inner: m[2]!,
          full: m[0]!,
          viewBox: a['viewBox'],
          preserveAspectRatio: a['preserveAspectRatio'],
          width: a['width'],
          height: a['height'],
          attrs: a,
        );
      }
    }
    for (final entry in _findNestedSvgTargets(out).entries) {
      localSymbols.putIfAbsent(entry.key, () => entry.value);
    }
    final openMatch = _svgOpenRe.firstMatch(out);
    if (openMatch == null) return out;
    final outerOpen = openMatch[0]!;
    final outerHasViewBox = RegExp(r'\sviewBox\s*=').hasMatch(outerOpen);
    final outerDims = _svgDims(out);
    final outerVbParts = RegExp(r'''\sviewBox\s*=\s*["']([^"']*)["']''', caseSensitive: false)
        .firstMatch(outerOpen)?[1]
        ?.trim()
        .split(RegExp(r'[\s,]+'))
        .map(double.tryParse)
        .toList();
    // SVG 2 §7.10: percentage lengths and omitted `<use>` viewport dimensions resolve
    // against the current viewport's user-coordinate `viewBox` before physical width/height.
    final outerHasValidVb =
        outerVbParts != null &&
        outerVbParts.length == 4 &&
        outerVbParts.every((v) => v != null) &&
        outerVbParts[2]! > 0 &&
        outerVbParts[3]! > 0;
    final outerVpW = outerHasValidVb ? outerVbParts[2] : outerDims.$1;
    final outerVpH = outerHasValidVb ? outerVbParts[3] : outerDims.$2;
    final singleUse = _svgUseRe.allMatches(out).length == 1;
    String? hoistedViewBox;
    String? hoistedPar;
    final addedClipDefs = <String>[];

    double? resolveUseLen(String? raw, double? basis) {
      if (raw == null) return null;
      final s = raw.trim();
      if (s.endsWith('%')) {
        final p = double.tryParse(s.substring(0, s.length - 1).trim());
        return (p == null || !p.isFinite || basis == null) ? null : basis * p / 100.0;
      }
      return _svgCoord(s);
    }

    final tokenRx = RegExp(
      r'''<use\b((?:[^>"']|"[^"]*"|'[^']*')*?)(?:/\s*>|>\s*</use\s*>)|</?(?:defs|symbol|svg)\b(?:[^>"']|"[^"]*"|'[^']*')*>''',
      caseSensitive: false,
    );

    const maxUseExpansions = 2000;
    const maxExpandedChars = 2 * 1024 * 1024;
    var useExpansions = 0;
    var expandedChars = 0;
    var hitUseLimit = false;

    String expandScope(String body, double? scopeVpW, double? scopeVpH, int depth, Set<String> activeIds) {
      if (depth > 8 || hitUseLimit || (!body.contains('<use') && !body.contains('<USE'))) return body;
      final vpStack = <(double?, double?)>[(scopeVpW, scopeVpH)];
      var defsDepth = 0;
      var symbolDepth = 0;
      final buf = StringBuffer();
      var cursor = 0;

      for (final m in tokenRx.allMatches(body)) {
        if (m.start > cursor) buf.write(body.substring(cursor, m.start));
        cursor = m.end;
        final tok = m[0]!;
        final lower = tok.toLowerCase();

        if (lower.startsWith('<defs')) {
          if (!tok.endsWith('/>')) defsDepth++;
          buf.write(tok);
          continue;
        }
        if (lower.startsWith('</defs')) {
          if (defsDepth > 0) defsDepth--;
          buf.write(tok);
          continue;
        }
        if (lower.startsWith('<symbol')) {
          if (!tok.endsWith('/>')) symbolDepth++;
          buf.write(tok);
          continue;
        }
        if (lower.startsWith('</symbol')) {
          if (symbolDepth > 0) symbolDepth--;
          buf.write(tok);
          continue;
        }
        if (lower.startsWith('<svg')) {
          buf.write(tok);
          if (!tok.endsWith('/>')) {
            if (defsDepth > 0 || symbolDepth > 0) {
              vpStack.add(vpStack.last);
            } else {
              final cur = vpStack.last;
              final a = _parseXmlAttrs(tok.substring(4, tok.length - 1));
              final vbStr = a['viewBox'] ?? a['viewbox'];
              final vbP = vbStr?.trim().split(RegExp(r'[\s,]+')).map(double.tryParse).toList();
              final hasVb = vbP != null && vbP.length == 4 && vbP.every((v) => v != null) && vbP[2]! > 0 && vbP[3]! > 0;
              final nw = hasVb ? vbP[2] : (resolveUseLen(a['width'], cur.$1) ?? cur.$1);
              final nh = hasVb ? vbP[3] : (resolveUseLen(a['height'], cur.$2) ?? cur.$2);
              vpStack.add((nw, nh));
            }
          }
          continue;
        }
        if (lower.startsWith('</svg')) {
          if (vpStack.length > 1) vpStack.removeLast();
          buf.write(tok);
          continue;
        }

        // `<use ...>` token.
        if (defsDepth > 0 || symbolDepth > 0) {
          buf.write(tok);
          continue;
        }
        final curVp = vpStack.last;
        final curVpW = curVp.$1;
        final curVpH = curVp.$2;
        final attrs = _parseXmlAttrs(m[1]!);
        final rawHref = attrs['href'] ?? attrs['xlink:href'] ?? '';
        if (!rawHref.startsWith('#')) {
          buf.write(tok);
          continue;
        }
        final id = rawHref.substring(1);
        if (activeIds.contains(id)) {
          buf.write(tok);
          continue;
        }
        final target = localSymbols[id] ?? globalTargets[id];
        if (target == null) {
          buf.write(tok);
          continue;
        }
        if (++useExpansions > maxUseExpansions || expandedChars + target.full.length > maxExpandedChars) {
          hitUseLimit = true;
          stats.gap('svg <use> expansion limit');
          buf.write(tok);
          continue;
        }
        expandedChars += target.full.length;
        if (target.tag == 'svg' && target.insideDefs && localSymbols.containsKey(id)) {
          inlinedSvgTargets.putIfAbsent(id, () => target.full);
        }

        // Honor non-overridable hiding (`display:none`, `opacity:0`) on both `<use>` and target.
        if (_svgAttrHardHidden(attrs) || _svgAttrHardHidden(target.attrs)) {
          continue;
        }

        // Honor inherited `visibility` (`<use>` -> target -> target descendants per SVG 2 §5.6).
        final useVis = _svgAttrVisibility(attrs);
        final tgtVis = _svgAttrVisibility(target.attrs);
        final effectiveVis = tgtVis ?? useVis;
        final inheritedVisHidden = effectiveVis == 'hidden' || effectiveVis == 'collapse';
        final hasVisibleDescendant =
            RegExp(r'''\bvisibility\s*=\s*["']visible["']''', caseSensitive: false).hasMatch(target.inner) ||
            RegExp(r'''\bvisibility\s*:\s*visible\b''', caseSensitive: false).hasMatch(target.inner);
        if (inheritedVisHidden && !hasVisibleDescendant) {
          continue;
        }

        final x = attrs['x'];
        final y = attrs['y'];
        final w = attrs['width'];
        final h = attrs['height'];
        final transform = attrs['transform'];
        final opacity = attrs['opacity'];
        final targetTransform = target.attrs['transform'];
        final targetOpacity = target.attrs['opacity'];

        const usePresKeys = [
          'fill',
          'fill-opacity',
          'fill-rule',
          'stroke',
          'stroke-width',
          'stroke-opacity',
          'stroke-linecap',
          'stroke-linejoin',
          'stroke-miterlimit',
          'stroke-dasharray',
          'stroke-dashoffset',
          'color',
        ];
        final presEntries = <String>[
          for (final k in usePresKeys)
            if ((_inlineStyleProp(attrs['style'], k) ?? attrs[k]) case final v?) '$k="${v.replaceAll('"', "'")}"',
        ];
        final targetPresEntries = <String>[
          for (final k in usePresKeys)
            if ((_inlineStyleProp(target.attrs['style'], k) ?? target.attrs[k]) case final v?)
              '$k="${v.replaceAll('"', "'")}"',
        ];
        final useFill = (_inlineStyleProp(attrs['style'], 'fill') ?? attrs['fill'])?.trim().toLowerCase();
        final useStroke = (_inlineStyleProp(attrs['style'], 'stroke') ?? attrs['stroke'])?.trim().toLowerCase();
        final useOverridesPaint =
            (useStroke != null && useStroke != 'none') ||
            (useFill != null && useFill != 'rgb(0, 0, 0)' && useFill != '#000' && useFill != '#000000' && useFill != 'black');

        final nextActive = {...activeIds, id};

        if (target.tag == 'symbol' || target.tag == 'svg') {
          var inner = (target.tag == 'symbol' && useOverridesPaint) ? _stripFrozenSymbolDefaults(target.inner) : target.inner;
          if (inheritedVisHidden ||
              (hasVisibleDescendant &&
                  RegExp(r'''\bvisibility\s*(?:=\s*["']|:\s*)(?:hidden|collapse)''', caseSensitive: false).hasMatch(inner))) {
            inner = _applyInheritedSvgVisibility(inner, inheritedHidden: inheritedVisHidden);
          }
          final resolvedColor =
              _inlineStyleProp(target.attrs['style'], 'color') ??
              target.attrs['color'] ??
              _inlineStyleProp(attrs['style'], 'color') ??
              attrs['color'];
          if (resolvedColor != null && resolvedColor.toLowerCase() != 'currentcolor') {
            inner = inner.replaceAll(RegExp('currentcolor', caseSensitive: false), resolvedColor);
          }
          final effW = w ?? target.width;
          final effH = h ?? target.height;
          final effWVal = resolveUseLen(effW, curVpW);
          final effHVal = resolveUseLen(effH, curVpH);
          if ((effWVal != null && effWVal <= 0) || (effHVal != null && effHVal <= 0)) {
            continue;
          }
          final vbParts = target.viewBox
              ?.trim()
              .split(RegExp(r'[\s,]+'))
              .map(double.tryParse)
              .toList();
          final hasValidVb = vbParts != null && vbParts.length == 4 && vbParts.every((v) => v != null) && vbParts[2]! > 0 && vbParts[3]! > 0;
          // Resolve viewport dimensions: `<use>` width/height > target width/height > current SVG viewport > viewBox.
          final targetW = effWVal ?? curVpW ?? (hasValidVb ? vbParts[2]! : null);
          final targetH = effHVal ?? curVpH ?? (hasValidVb ? vbParts[3]! : null);
          final innerVpW = hasValidVb ? vbParts[2]! : targetW;
          final innerVpH = hasValidVb ? vbParts[3]! : targetH;
          inner = expandScope(inner, innerVpW, innerVpH, depth + 1, nextActive);

          final useClip = _inlineStyleProp(attrs['style'], 'clip-path') ?? attrs['clip-path'];
          final hasUseClip = useClip != null && useClip.trim().toLowerCase() != 'none';
          final hasPosOrSize =
              x != null ||
              y != null ||
              effW != null ||
              effH != null ||
              target.attrs['x'] != null ||
              target.attrs['y'] != null ||
              targetTransform != null ||
              transform != null ||
              hasUseClip;
          final targetClip = _inlineStyleProp(target.attrs['style'], 'clip-path') ?? target.attrs['clip-path'];
          if (depth == 0 && vpStack.length == 1 && target.tag == 'symbol' && singleUse && !outerHasViewBox && !hasPosOrSize && target.viewBox != null) {
            hoistedViewBox = target.viewBox;
            hoistedPar = target.preserveAspectRatio;
            var res = targetPresEntries.isEmpty ? inner : '<g ${targetPresEntries.join(' ')}>$inner</g>';
            if (targetClip != null && targetClip.trim().toLowerCase() != 'none') {
              res = '<g clip-path="${targetClip.replaceAll('"', "'")}">$res</g>';
            }
            final gAttrs = [
              if (opacity != null) 'opacity="$opacity"',
              ...presEntries,
            ].join(' ');
            if (gAttrs.isNotEmpty) res = '<g $gAttrs>$res</g>';
            if (targetOpacity != null) res = '<g opacity="$targetOpacity">$res</g>';
            buf.write(res);
            continue;
          }
          var wrappedInner = targetPresEntries.isEmpty ? inner : '<g ${targetPresEntries.join(' ')}>$inner</g>';
          if (presEntries.isNotEmpty) {
            wrappedInner = '<g ${presEntries.join(' ')}>$wrappedInner</g>';
          }
          final useX = x == null ? 0.0 : (resolveUseLen(x, curVpW) ?? 0.0);
          final useY = y == null ? 0.0 : (resolveUseLen(y, curVpH) ?? 0.0);
          // SVG 2 §5.6 & §8.2: BOTH `<symbol>` and `<svg>` targets apply their own `x`/`y` inside `targetTransform`.
          final tgtX = resolveUseLen(target.attrs['x'], curVpW) ?? 0.0;
          final tgtY = resolveUseLen(target.attrs['y'], curVpH) ?? 0.0;
          final overflowVisible =
              target.attrs['overflow']?.trim().toLowerCase() == 'visible' ||
              RegExp(r'\boverflow\s*:\s*visible\b', caseSensitive: false).hasMatch(target.attrs['style'] ?? '');

          String instanceBody = wrappedInner;
          // SVG 2 §5.6 & CSS Masking 1: `clip-path` on the referenced `<svg>` / `<symbol>`
          // is evaluated in the target's own inner `viewBox` user coordinate space (inside the viewBox transform).
          if (targetClip != null && targetClip.trim().toLowerCase() != 'none') {
            instanceBody = '<g clip-path="${targetClip.replaceAll('"', "'")}">$instanceBody</g>';
          }
          if (hasValidVb && targetW != null && targetH != null) {
            final vx = vbParts[0]!, vy = vbParts[1]!, vw = vbParts[2]!, vh = vbParts[3]!;
            final par = (target.preserveAspectRatio ?? 'xMidYMid meet').trim();
            double sx, sy, tx, ty;
            if (par == 'none') {
              sx = targetW / vw;
              sy = targetH / vh;
              tx = -vx * sx;
              ty = -vy * sy;
            } else {
              final slice = par.contains('slice');
              final s = slice ? math.max(targetW / vw, targetH / vh) : math.min(targetW / vw, targetH / vh);
              sx = s;
              sy = s;
              final ax = par.contains('xMin') ? 0.0 : (par.contains('xMax') ? 1.0 : 0.5);
              final ay = par.contains('YMin') ? 0.0 : (par.contains('YMax') ? 1.0 : 0.5);
              tx = (targetW - vw * s) * ax - vx * s;
              ty = (targetH - vh * s) * ay - vy * s;
            }
            final vbPartsT = <String>[
              if (tx != 0 || ty != 0) 'translate(${fmt(tx)}, ${fmt(ty)})',
              if (sx != 1 || sy != 1) (sx == sy ? 'scale(${fmt(sx)})' : 'scale(${fmt(sx)}, ${fmt(sy)})'),
            ];
            if (vbPartsT.isNotEmpty) {
              instanceBody = '<g transform="${vbPartsT.join(' ')}">$instanceBody</g>';
            }
          }
          // SVG 2 §5.6 & §8.2: clip the `<svg>` / `<symbol>` viewport to (0, 0, targetW, targetH)
          // inside the target's own transform & `<use>` offset unless `overflow="visible"`.
          if (!overflowVisible && targetW != null && targetH != null && targetW > 0 && targetH > 0) {
            final clipId = '__h2f_uc_${useClipSeq++}';
            addedClipDefs.add('<clipPath id="$clipId"><rect width="${fmt(targetW)}" height="${fmt(targetH)}"/></clipPath>');
            instanceBody = '<g clip-path="url(#$clipId)">$instanceBody</g>';
          }
          if (targetOpacity != null) {
            instanceBody = '<g opacity="$targetOpacity">$instanceBody</g>';
          }
          final outerTransforms = <String>[
            if (transform != null) transform,
            if (useX != 0 || useY != 0) 'translate(${fmt(useX)}, ${fmt(useY)})',
            if (targetTransform != null) targetTransform,
            if (tgtX != 0 || tgtY != 0) 'translate(${fmt(tgtX)}, ${fmt(tgtY)})',
          ];
          final outerGAttrs = <String>[
            if (outerTransforms.isNotEmpty) 'transform="${outerTransforms.join(' ')}"',
            if (opacity != null) 'opacity="$opacity"',
            if (hasUseClip) 'clip-path="${useClip.replaceAll('"', "'")}"',
          ].join(' ');
          buf.write(outerGAttrs.isEmpty ? instanceBody : '<g $outerGAttrs>$instanceBody</g>');
          continue;
        }

        // Non-symbol element reference (`<g>`, `<path>`, etc.): inline without duplicate id.
        var stripped = target.full.replaceFirst(RegExp(r'''\sid\s*=\s*(["']).*?\1'''), '');
        final resolvedColor =
            _inlineStyleProp(target.attrs['style'], 'color') ??
            target.attrs['color'] ??
            _inlineStyleProp(attrs['style'], 'color') ??
            attrs['color'];
        if (resolvedColor != null && resolvedColor.toLowerCase() != 'currentcolor') {
          stripped = stripped.replaceAll(RegExp('currentcolor', caseSensitive: false), resolvedColor);
        }
        if (inheritedVisHidden) {
          stripped = _applyInheritedSvgVisibility(stripped, inheritedHidden: true);
        }
        stripped = expandScope(stripped, curVpW, curVpH, depth + 1, nextActive);
        final useXVal = x == null ? 0.0 : resolveUseLen(x, curVpW);
        final useYVal = y == null ? 0.0 : resolveUseLen(y, curVpH);
        final txX = useXVal != null ? fmt(useXVal) : (x ?? '0');
        final txY = useYVal != null ? fmt(useYVal) : (y ?? '0');
        final hasOffset = (useXVal != null && useXVal != 0) || (useYVal != null && useYVal != 0) || (x != null && useXVal == null) || (y != null && useYVal == null);
        final tx = [
          if (transform != null) transform,
          if (hasOffset) 'translate($txX, $txY)',
        ].join(' ');
        final gAttrs = [
          if (tx.isNotEmpty) 'transform="$tx"',
          if (opacity != null) 'opacity="$opacity"',
          ...presEntries,
        ].join(' ');
        buf.write(gAttrs.isEmpty ? stripped : '<g $gAttrs>$stripped</g>');
      }
      if (cursor < body.length) buf.write(body.substring(cursor));
      return buf.toString();
    }

    final closeIdx = out.lastIndexOf(RegExp(r'</svg\s*>', caseSensitive: false));
    if (closeIdx > openMatch.end) {
      final expandedInner = expandScope(out.substring(openMatch.end, closeIdx), outerVpW, outerVpH, 0, const {});
      out = '${out.substring(0, openMatch.end)}$expandedInner${out.substring(closeIdx)}';
    }

    if (hoistedViewBox != null) {
      final om = _svgOpenRe.firstMatch(out);
      if (om != null) {
        final inject =
            ' viewBox="$hoistedViewBox"${hoistedPar == null ? '' : ' preserveAspectRatio="$hoistedPar"'}';
        out = out.replaceRange(om.start + 4, om.start + 4, inject);
      }
    }
    if (addedClipDefs.isNotEmpty) {
      final om = _svgOpenRe.firstMatch(out);
      if (om != null) {
        out = out.replaceRange(om.end, om.end, '<defs>${addedClipDefs.join()}</defs>');
      }
    }

    // If any inlined symbol references `url(#defId)` from the sprite sheet's
    // `<defs>`, copy those paint servers into a local `<defs>`.
    final neededDefs = <String>[];
    for (final um in RegExp(r'url\(#([^)\s]+)\)').allMatches(out)) {
      final defId = um[1]!;
      if (!RegExp('''\\bid\\s*=\\s*["']${RegExp.escape(defId)}["']''').hasMatch(out)) {
        if (globalTargets[defId] case final t?) {
          neededDefs.add(t.full);
        }
      }
    }
    if (neededDefs.isNotEmpty) {
      final om = _svgOpenRe.firstMatch(out);
      if (om != null) {
        out = out.replaceRange(om.end, om.end, '<defs>${neededDefs.join()}</defs>');
      }
    }
    // Strip now-unused inlined `<defs><svg id="...">...</svg></defs>` targets so
    // `flutter_svg`'s `vector_graphics_compiler` never aborts on a viewBox-less nested `<svg>` inside `<defs>`.
    for (final entry in inlinedSvgTargets.entries) {
      if (!RegExp('''href\\s*=\\s*["']#${RegExp.escape(entry.key)}["']''', caseSensitive: false).hasMatch(out)) {
        out = out.replaceFirst(entry.value, '');
      }
    }
    return out;
  }

  /// Parses an SVG length/coordinate attribute (`7`, `26`, `26px`, `12pt`, `1rem`, `0.166in`)
  /// as a finite user-unit number, or null for percentages or non-numeric strings.
  static double? _svgCoord(String raw) {
    final s = raw.trim();
    if (s.isEmpty || s.endsWith('%')) return null;
    final m = RegExp(r'^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(px|pt|pc|in|cm|mm|q|rem|em)?$', caseSensitive: false).firstMatch(s);
    if (m == null) return null;
    final v = double.tryParse(m[1]!);
    if (v == null || !v.isFinite) return null;
    return switch ((m[2] ?? '').toLowerCase()) {
      '' || 'px' => v,
      'pt' => v * 96.0 / 72.0,
      'pc' => v * 16.0,
      'in' => v * 96.0,
      'cm' => v * 96.0 / 2.54,
      'mm' => v * 96.0 / 25.4,
      'q' => v * 96.0 / 101.6,
      'rem' || 'em' => v * 16.0,
      _ => null,
    };
  }

  /// SVG 2 §11.5: expands `<text>...<textPath href="#id">...</textPath>...</text>`
  /// into per-character rotated `<text>` glyphs sampled along the referenced
  /// `<path d="...">` geometry so `flutter_svg` renders curved text faithfully.
  String _expandTextPaths(String markup, Node? node) {
    if (!markup.contains('<textPath') && !markup.contains('<textpath')) return markup;
    final paths = <String, String>{};
    for (final m in RegExp(r'''<path\b((?:[^>"']|"[^"]*"|'[^']*')*?)/?\s*>''', caseSensitive: false).allMatches(markup)) {
      final a = _parseXmlAttrs(m[1]!);
      final id = a['id'];
      final d = a['d'];
      if (id != null && id.isNotEmpty && d != null && d.isNotEmpty) {
        paths[id] = d;
      }
    }
    if (paths.isEmpty) return markup;

    final textElRe = RegExp(
      r'''<text\b((?:[^>"']|"[^"]*"|'[^']*')*)>([\s\S]*?)</text\s*>''',
      caseSensitive: false,
    );
    final tpRe = RegExp(
      r'''<textPath\b((?:[^>"']|"[^"]*"|'[^']*')*)>([\s\S]*?)</textPath\s*>''',
      caseSensitive: false,
    );

    return markup.replaceAllMapped(textElRe, (tm) {
      final textBody = tm[2]!;
      final tpMatch = tpRe.firstMatch(textBody);
      if (tpMatch == null) return tm[0]!;

      final tAttrs = _parseXmlAttrs(tm[1]!);
      final tpAttrs = _parseXmlAttrs(tpMatch[1]!);
      final merged = {...tAttrs, ...tpAttrs};
      final rawHref = tpAttrs['href'] ?? tpAttrs['xlink:href'] ?? '';
      if (!rawHref.startsWith('#')) return tm[0]!;
      final d = paths[rawHref.substring(1)];
      if (d == null) return tm[0]!;

      final sampler = _SvgPathSampler.parse(d);
      if (sampler.totalLength <= 0) return tm[0]!;

      var rawText = tpMatch[2]!
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll('&apos;', "'")
          .replaceAll('&middot;', '·')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (rawText.isEmpty) return '';

      final transform =
          merged['text-transform'] ?? node?.text?['text-transform'] ?? node?['text-transform'] ?? 'none';
      if (transform == 'uppercase') {
        rawText = rawText.toUpperCase();
      } else if (transform == 'lowercase') {
        rawText = rawText.toLowerCase();
      } else if (transform == 'capitalize') {
        rawText = rawText.replaceAllMapped(RegExp(r'(^|\s)(\S)'), (m) => '${m[1]}${m[2]!.toUpperCase()}');
      }

      double? parseNum(String? s) =>
          s == null ? null : double.tryParse(s.trim().replaceFirst(RegExp(r'px$', caseSensitive: false), ''));
      final fontSize = parseNum(merged['font-size']) ?? 16.0;
      final letterSpacing = parseNum(merged['letter-spacing']) ?? 0.0;
      final textLength = parseNum(tpAttrs['textLength'] ?? tAttrs['textLength']);

      var startOffset = 0.0;
      final soRaw = (tpAttrs['startOffset'] ?? '').trim();
      if (soRaw.endsWith('%')) {
        final pct = double.tryParse(soRaw.substring(0, soRaw.length - 1));
        if (pct != null) startOffset = sampler.totalLength * pct / 100.0;
      } else if (parseNum(soRaw) case final n?) {
        startOffset = n;
      }

      final chars = rawText.runes.map(String.fromCharCode).toList();
      final widths = [for (final ch in chars) _approxGlyphWidth(ch) * fontSize];
      final baseSum = widths.fold(0.0, (a, b) => a + b);
      final double gap;
      if (textLength != null && chars.length > 1) {
        gap = (textLength - baseSum) / (chars.length - 1);
      } else {
        gap = letterSpacing;
      }

      final totalAdvance = baseSum + gap * math.max(0, chars.length - 1);
      final anchor = (merged['text-anchor'] ?? 'start').trim();
      if (anchor == 'middle') {
        startOffset -= totalAdvance / 2;
      } else if (anchor == 'end') {
        startOffset -= totalAdvance;
      }

      const dropAttrs = {
        'href',
        'xlink:href',
        'textLength',
        'lengthAdjust',
        'startOffset',
        'x',
        'y',
        'dx',
        'dy',
        'text-anchor',
        'letter-spacing',
        'text-transform',
      };
      final charAttrs = [
        for (final e in merged.entries)
          if (!dropAttrs.contains(e.key)) '${e.key}="${e.value}"',
      ].join(' ');

      final buf = StringBuffer('<g text-anchor="middle"${charAttrs.isEmpty ? '' : ' $charAttrs'}>');
      var cursor = startOffset;
      for (var i = 0; i < chars.length; i++) {
        final ch = chars[i];
        final w = widths[i];
        final mid = cursor + w / 2;
        cursor += w + gap;
        if (ch.trim().isEmpty) continue;
        if (mid < 0 || mid > sampler.totalLength) continue;
        final (px, py, deg) = sampler.sampleAt(mid);
        final escaped = const HtmlEscape().convert(ch);
        buf.write(
          '<text x="${fmt(px)}" y="${fmt(py)}" '
          'transform="rotate(${fmt(deg)},${fmt(px)},${fmt(py)})">$escaped</text>',
        );
      }
      buf.write('</g>');
      return buf.toString();
    });
  }

  /// SVG 2 §11.1 / CSS Text 3 §8.2: `flutter_svg`'s `vector_graphics_compiler`
  /// ignores `letter-spacing` on `<text>` elements. Expand plain `<text>`
  /// elements with non-zero `letter-spacing` into per-character positioned
  /// `<text>` glyphs using the resolved font's glyph advances (with fallback to
  /// `_approxGlyphWidth`).
  String _expandSvgTextLetterSpacing(String markup, Node? node) {
    if (!markup.contains('letter-spacing') || !RegExp(r'<text\b', caseSensitive: false).hasMatch(markup)) {
      return markup;
    }
    final textElRe = RegExp(
      r'''<text\b((?:[^>"']|"[^"]*"|'[^']*')*)>([\s\S]*?)</text\s*>''',
      caseSensitive: false,
    );
    return markup.replaceAllMapped(textElRe, (tm) {
      final body = tm[2]!;
      // Leave nested `<tspan>` / `<textPath>` intact.
      if (body.contains('<')) return tm[0]!;
      final attrs = _parseXmlAttrs(tm[1]!);
      var rawLs = attrs['letter-spacing'];
      if (rawLs == null && attrs['style'] != null) {
        final sm = RegExp(r'letter-spacing\s*:\s*([^;]+)', caseSensitive: false).firstMatch(attrs['style']!);
        rawLs = sm?[1]?.trim();
      }
      if (rawLs == null || rawLs.trim().isEmpty || rawLs.trim() == 'normal') return tm[0]!;

      double? parseNum(String? s) =>
          s == null ? null : double.tryParse(s.trim().replaceFirst(RegExp(r'px$', caseSensitive: false), ''));
      var rawFs = attrs['font-size'];
      if (rawFs == null && attrs['style'] != null) {
        final fm = RegExp(r'font-size\s*:\s*([^;]+)', caseSensitive: false).firstMatch(attrs['style']!);
        rawFs = fm?[1]?.trim();
      }
      final fontSize = parseNum(rawFs) ?? px(node?.text?['font-size'] ?? (node != null ? _inheritedText(node)['font-size'] : null)) ?? 16.0;
      double? lsPx;
      final lsTrim = rawLs.trim().toLowerCase();
      if (lsTrim.endsWith('em')) {
        final v = double.tryParse(lsTrim.substring(0, lsTrim.length - 2));
        if (v != null) lsPx = v * fontSize;
      } else {
        lsPx = parseNum(lsTrim);
      }
      if (lsPx == null || !lsPx.isFinite || lsPx.abs() < 0.05) return tm[0]!;

      final xVal = parseNum(attrs['x']) ?? 0.0;
      final yVal = attrs['y'] ?? '0';
      if ((attrs['x'] ?? '').contains('%') || yVal.contains('%') || (attrs['x'] ?? '').trim().contains(RegExp(r'[\s,]'))) {
        return tm[0]!;
      }

      var rawText = body
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll('&apos;', "'")
          .replaceAll('&middot;', '·')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (rawText.length < 2) return tm[0]!;

      final transform =
          attrs['text-transform'] ?? node?.text?['text-transform'] ?? node?['text-transform'] ?? 'none';
      if (transform == 'uppercase') {
        rawText = rawText.toUpperCase();
      } else if (transform == 'lowercase') {
        rawText = rawText.toLowerCase();
      } else if (transform == 'capitalize') {
        rawText = rawText.replaceAllMapped(RegExp(r'(^|\s)(\S)'), (m) => '${m[1]}${m[2]!.toUpperCase()}');
      }

      final famRaw = (attrs['font-family'] ??
              node?.text?['font-family'] ??
              node?['font-family'] ??
              (node != null ? _inheritedText(node)['font-family'] : null) ??
              '')
          .replaceAll('&quot;', '"')
          .replaceAll('&apos;', "'")
          .replaceAll('&amp;', '&');
      final face = famRaw.isEmpty
          ? null
          : _face({
              'font-family': famRaw,
              'font-weight': attrs['font-weight'] ?? '400',
              'font-style': attrs['font-style'] ?? 'normal',
            });
      final weight = parseFontWeight(attrs['font-weight'] ?? '400').toDouble();
      final weightScale = face != null && face.variable && weight > 450
          ? 1.0 + ((weight - 400) / 500.0) * 0.08
          : 1.0;

      final chars = rawText.runes.map(String.fromCharCode).toList();
      final widths = <double>[];
      for (final ch in chars) {
        final cp = ch.runes.first;
        final adv = face != null ? glyphAdvance(face.file, cp) : null;
        widths.add(adv != null ? adv.$1 * fontSize / adv.$2 * weightScale : _approxGlyphWidth(ch) * fontSize);
      }
      final baseSum = widths.fold(0.0, (a, b) => a + b);
      final totalAdvance = baseSum + lsPx * (chars.length - 1);
      final anchor = (attrs['text-anchor'] ?? 'start').trim();
      var cursor = xVal;
      if (anchor == 'middle') {
        cursor -= totalAdvance / 2;
      } else if (anchor == 'end') {
        cursor -= totalAdvance;
      }

      const dropAttrs = {'x', 'y', 'dx', 'dy', 'text-anchor', 'letter-spacing', 'text-transform'};
      final gAttrs = <String>[];
      for (final e in attrs.entries) {
        if (dropAttrs.contains(e.key)) continue;
        if (e.key == 'style') {
          final cleaned = e.value
              .split(';')
              .map((d) => d.trim())
              .where((d) => d.isNotEmpty && !d.toLowerCase().startsWith('letter-spacing'))
              .join(';');
          if (cleaned.isNotEmpty) gAttrs.add('style="$cleaned"');
          continue;
        }
        gAttrs.add('${e.key}="${e.value}"');
      }

      final buf = StringBuffer('<g text-anchor="start"${gAttrs.isEmpty ? '' : ' ${gAttrs.join(' ')}'}>');
      for (var i = 0; i < chars.length; i++) {
        final ch = chars[i];
        final w = widths[i];
        final xPos = cursor;
        cursor += w + lsPx;
        if (ch.trim().isEmpty) continue;
        final escaped = const HtmlEscape().convert(ch);
        buf.write('<text x="${fmt(xPos)}" y="$yVal">$escaped</text>');
      }
      buf.write('</g>');
      return buf.toString();
    });
  }
}

double _approxGlyphWidth(String ch) {
  if (ch == ' ') return 0.30;
  if ('iIl1!|.,:;\'`·•'.contains(ch)) return 0.34;
  if ('fjrt()-/'.contains(ch)) return 0.44;
  if ('mwMW@#%&'.contains(ch)) return 0.86;
  final cu = ch.codeUnitAt(0);
  if (cu >= 65 && cu <= 90) return 0.68; // A-Z
  if (cu >= 48 && cu <= 57) return 0.58; // 0-9
  return 0.56;
}

/// Piecewise-linear arc-length sampler for SVG 2 path data (`M/L/H/V/A/C/S/Q/T/Z`),
/// using SVG 2 §F.6.5 endpoint-to-center elliptical arc parameterization.
class _SvgPathSampler {
  _SvgPathSampler._(this._segs, this._cum, this.totalLength);
  final List<(double, double, double, double)> _segs;
  final List<double> _cum;
  final double totalLength;

  static final _tokRe = RegExp(r'[MmLlHhVvAaCcSsQqTtZz]|[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?[0-9]+)?');

  static _SvgPathSampler parse(String d) {
    final tokens = [for (final m in _tokRe.allMatches(d)) m[0]!];
    final segs = <(double, double, double, double)>[];
    var i = 0;
    var cmd = '';
    var cx = 0.0, cy = 0.0, sx = 0.0, sy = 0.0;
    double? lastCtrlX, lastCtrlY;
    String? lastCmd;

    bool hasNum() => i < tokens.length && !RegExp(r'^[A-Za-z]$').hasMatch(tokens[i]);
    double nextNum() => double.parse(tokens[i++]);
    void lineTo(double x, double y) {
      if ((x - cx).abs() > 1e-6 || (y - cy).abs() > 1e-6) {
        segs.add((cx, cy, x, y));
      }
      cx = x;
      cy = y;
    }

    while (i < tokens.length) {
      if (RegExp(r'^[A-Za-z]$').hasMatch(tokens[i])) {
        cmd = tokens[i++];
      }
      if (cmd == 'Z' || cmd == 'z') {
        lineTo(sx, sy);
        lastCtrlX = lastCtrlY = null;
        lastCmd = cmd;
        continue;
      }
      if (!hasNum()) break;
      final rel = cmd == cmd.toLowerCase();
      switch (cmd.toUpperCase()) {
        case 'M':
          // SVG 2 §9.3.3: MoveTo starts a new subpath without drawing a segment.
          final x = nextNum() + (rel ? cx : 0);
          final y = nextNum() + (rel ? cy : 0);
          cx = sx = x;
          cy = sy = y;
          cmd = rel ? 'l' : 'L';
          lastCtrlX = lastCtrlY = null;
          lastCmd = 'M';
        case 'L':
          final x = nextNum() + (rel ? cx : 0);
          final y = nextNum() + (rel ? cy : 0);
          lineTo(x, y);
          lastCtrlX = lastCtrlY = null;
          lastCmd = 'L';
        case 'H':
          final x = nextNum() + (rel ? cx : 0);
          lineTo(x, cy);
          lastCtrlX = lastCtrlY = null;
          lastCmd = 'H';
        case 'V':
          final y = nextNum() + (rel ? cy : 0);
          lineTo(cx, y);
          lastCtrlX = lastCtrlY = null;
          lastCmd = 'V';
        case 'A':
          final rx = nextNum().abs();
          final ry = nextNum().abs();
          final xRot = nextNum();
          final largeArc = nextNum() != 0;
          final sweep = nextNum() != 0;
          final x0 = cx, y0 = cy;
          final x = nextNum() + (rel ? x0 : 0);
          final y = nextNum() + (rel ? y0 : 0);
          _sampleArc(x0, y0, rx, ry, xRot, largeArc, sweep, x, y, lineTo);
          lastCtrlX = lastCtrlY = null;
          lastCmd = 'A';
        case 'C':
          final x0 = cx, y0 = cy;
          final x1 = nextNum() + (rel ? x0 : 0), y1 = nextNum() + (rel ? y0 : 0);
          final x2 = nextNum() + (rel ? x0 : 0), y2 = nextNum() + (rel ? y0 : 0);
          final x = nextNum() + (rel ? x0 : 0), y = nextNum() + (rel ? y0 : 0);
          for (var s = 1; s <= 24; s++) {
            final t = s / 24, mt = 1 - t;
            lineTo(
              mt * mt * mt * x0 + 3 * mt * mt * t * x1 + 3 * mt * t * t * x2 + t * t * t * x,
              mt * mt * mt * y0 + 3 * mt * mt * t * y1 + 3 * mt * t * t * y2 + t * t * t * y,
            );
          }
          lastCtrlX = x2;
          lastCtrlY = y2;
          lastCmd = 'C';
        case 'S':
          final x0 = cx, y0 = cy;
          final x1 = (lastCmd == 'C' || lastCmd == 'S') && lastCtrlX != null ? 2 * x0 - lastCtrlX : x0;
          final y1 = (lastCmd == 'C' || lastCmd == 'S') && lastCtrlY != null ? 2 * y0 - lastCtrlY : y0;
          final x2 = nextNum() + (rel ? x0 : 0), y2 = nextNum() + (rel ? y0 : 0);
          final x = nextNum() + (rel ? x0 : 0), y = nextNum() + (rel ? y0 : 0);
          for (var s = 1; s <= 24; s++) {
            final t = s / 24, mt = 1 - t;
            lineTo(
              mt * mt * mt * x0 + 3 * mt * mt * t * x1 + 3 * mt * t * t * x2 + t * t * t * x,
              mt * mt * mt * y0 + 3 * mt * mt * t * y1 + 3 * mt * t * t * y2 + t * t * t * y,
            );
          }
          lastCtrlX = x2;
          lastCtrlY = y2;
          lastCmd = 'S';
        case 'Q':
          final x0 = cx, y0 = cy;
          final x1 = nextNum() + (rel ? x0 : 0), y1 = nextNum() + (rel ? y0 : 0);
          final x = nextNum() + (rel ? x0 : 0), y = nextNum() + (rel ? y0 : 0);
          for (var s = 1; s <= 20; s++) {
            final t = s / 20, mt = 1 - t;
            lineTo(mt * mt * x0 + 2 * mt * t * x1 + t * t * x, mt * mt * y0 + 2 * mt * t * y1 + t * t * y);
          }
          lastCtrlX = x1;
          lastCtrlY = y1;
          lastCmd = 'Q';
        case 'T':
          final x0 = cx, y0 = cy;
          final x1 = (lastCmd == 'Q' || lastCmd == 'T') && lastCtrlX != null ? 2 * x0 - lastCtrlX : x0;
          final y1 = (lastCmd == 'Q' || lastCmd == 'T') && lastCtrlY != null ? 2 * y0 - lastCtrlY : y0;
          final x = nextNum() + (rel ? x0 : 0), y = nextNum() + (rel ? y0 : 0);
          for (var s = 1; s <= 20; s++) {
            final t = s / 20, mt = 1 - t;
            lineTo(mt * mt * x0 + 2 * mt * t * x1 + t * t * x, mt * mt * y0 + 2 * mt * t * y1 + t * t * y);
          }
          lastCtrlX = x1;
          lastCtrlY = y1;
          lastCmd = 'T';
        default:
          i++;
      }
    }

    if (segs.isEmpty) return _SvgPathSampler._(const [], const [0], 0);
    final cum = <double>[0];
    var total = 0.0;
    for (final seg in segs) {
      final dx = seg.$3 - seg.$1;
      final dy = seg.$4 - seg.$2;
      total += math.sqrt(dx * dx + dy * dy);
      cum.add(total);
    }
    return _SvgPathSampler._(segs, cum, total);
  }

  /// SVG 2 §F.6.5 endpoint-to-center elliptical arc conversion.
  static void _sampleArc(
    double x1,
    double y1,
    double rx,
    double ry,
    double phiDeg,
    bool largeArc,
    bool sweep,
    double x2,
    double y2,
    void Function(double, double) addPt,
  ) {
    if (rx == 0 || ry == 0 || (x1 == x2 && y1 == y2)) {
      addPt(x2, y2);
      return;
    }
    final phi = phiDeg * math.pi / 180.0;
    final cosP = math.cos(phi), sinP = math.sin(phi);
    final dx2 = (x1 - x2) / 2, dy2 = (y1 - y2) / 2;
    final x1p = cosP * dx2 + sinP * dy2;
    final y1p = -sinP * dx2 + cosP * dy2;
    var rx2 = rx * rx, ry2 = ry * ry;
    final x1p2 = x1p * x1p, y1p2 = y1p * y1p;
    final lambda = x1p2 / rx2 + y1p2 / ry2;
    if (lambda > 1) {
      final s = math.sqrt(lambda);
      rx *= s;
      ry *= s;
      rx2 = rx * rx;
      ry2 = ry * ry;
    }
    final num = math.max(0.0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2);
    final den = rx2 * y1p2 + ry2 * x1p2;
    final coef = (largeArc == sweep ? -1 : 1) * (den == 0 ? 0.0 : math.sqrt(num / den));
    final cxp = coef * rx * y1p / ry;
    final cyp = -coef * ry * x1p / rx;
    final cx = cosP * cxp - sinP * cyp + (x1 + x2) / 2;
    final cy = sinP * cxp + cosP * cyp + (y1 + y2) / 2;

    double angle(double ux, double uy, double vx, double vy) {
      final dot = ux * vx + uy * vy;
      final len = math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
      final a = math.acos((dot / (len == 0 ? 1 : len)).clamp(-1.0, 1.0));
      return (ux * vy - uy * vx < 0) ? -a : a;
    }

    final vx = (x1p - cxp) / rx, vy = (y1p - cyp) / ry;
    final wx = (-x1p - cxp) / rx, wy = (-y1p - cyp) / ry;
    final theta1 = angle(1, 0, vx, vy);
    var dTheta = angle(vx, vy, wx, wy);
    if (!sweep && dTheta > 0) dTheta -= 2 * math.pi;
    if (sweep && dTheta < 0) dTheta += 2 * math.pi;

    final steps = math.max(16, (dTheta.abs() * 36 / math.pi).ceil());
    for (var s = 1; s <= steps; s++) {
      final t = theta1 + dTheta * (s / steps);
      final ct = math.cos(t), st = math.sin(t);
      addPt(cx + cosP * rx * ct - sinP * ry * st, cy + sinP * rx * ct + cosP * ry * st);
    }
  }

  /// Returns `(x, y, tangentAngleDegrees)` at arc-length distance [s].
  (double, double, double) sampleAt(double s) {
    final target = s.clamp(0.0, totalLength);
    var lo = 0, hi = _segs.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_cum[mid + 1] < target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final segLen = _cum[lo + 1] - _cum[lo];
    final t = segLen <= 1e-9 ? 0.0 : (target - _cum[lo]) / segLen;
    final (x0, y0, x1, y1) = _segs[lo];
    final x = x0 + (x1 - x0) * t;
    final y = y0 + (y1 - y0) * t;
    final deg = math.atan2(y1 - y0, x1 - x0) * 180.0 / math.pi;
    return (x, y, deg);
  }
}

class _SvgAffine {
  const _SvgAffine(this.cw, this.ch, this.c);
  final double cw;
  final double ch;
  final double c;

  bool get isStatic => cw == 0 && ch == 0;
  _SvgAffine scale(double factor) => _SvgAffine(cw * factor, ch * factor, c * factor);

  static String _fmtNum(double v) {
    if (v.abs() < 1e-9) return '0';
    final r = v.roundToDouble();
    if ((v - r).abs() < 1e-6) return r.toInt().toString();
    return v.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  /// Renders as plain number (for static SVG) or `${...}` interpolation fragment
  /// (for dynamic `LayoutBuilder` SVG strings).
  String toSvgValue() {
    if (isStatic) return _fmtNum(c);
    final terms = <String>[];
    if (cw != 0) {
      terms.add(cw == 1 ? 'w' : (cw == -1 ? '-w' : 'w * ${_fmtNum(cw)}'));
    }
    if (ch != 0) {
      terms.add(ch == 1 ? 'h' : (ch == -1 ? '-h' : 'h * ${_fmtNum(ch)}'));
    }
    if (c != 0) {
      terms.add(_fmtNum(c));
    }
    final expr = terms.isEmpty ? '0' : terms.join(' + ').replaceAll(' + -', ' - ');
    final wrapped = terms.length > 1 || expr.contains('*') || expr.startsWith('-') ? '($expr)' : expr;
    return '\${$wrapped.toStringAsFixed(2)}';
  }
}

extension _ResponsiveSvg on Emitter {
  static final _svgTagTokenRx = RegExp(r'''<(?:/?[a-zA-Z][\w:.-]*(?:[^>"']|"[^"]*"|'[^']*')*/?)>''');
  static final _svgAttrRx = RegExp(r'''(\s+)([\w:.-]+)(\s*=\s*)(["'])([^"']*)\4''');
  static const _paintServerTags = {
    'defs',
    'lineargradient',
    'radialgradient',
    'pattern',
    'mask',
    'clippath',
    'filter',
    'symbol',
  };
  static const _geomShapeTags = {'rect', 'line', 'circle', 'ellipse', 'text', 'tspan', 'image', 'use'};
  static const _horizAttrs = {'x', 'x1', 'x2', 'cx', 'width', 'dx', 'rx'};
  static const _vertAttrs = {'y', 'y1', 'y2', 'cy', 'height', 'dy', 'ry'};

  static _SvgAffine? _parseSvgAffine(String raw, _SvgAffine base) {
    final s = raw.trim();
    if (s.endsWith('%')) {
      final p = double.tryParse(s.substring(0, s.length - 1).trim());
      if (p == null || !p.isFinite) return null;
      return base.scale(p / 100.0);
    }
    final clean = s.endsWith('px') ? s.substring(0, s.length - 2).trim() : s;
    final n = double.tryParse(clean);
    if (n == null || !n.isFinite) return null;
    return _SvgAffine(0, 0, n);
  }

  static String _escapeDartTemplateLiteral(String s) => s
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\r', r'\r')
      .replaceAll('\n', r'\n');

  ({String? staticMarkup, X? widget})? _flattenResponsiveSvg(
    String markup, {
    X? currentColor,
    Node? img,
  }) {
    final openMatch = RegExp(r'<svg\b[^>]*>', caseSensitive: false).firstMatch(markup);
    if (openMatch == null) return null;
    final rootOpen = openMatch[0]!;
    final hasNestedSvg = RegExp(r'<svg\b', caseSensitive: false).allMatches(markup).length > 1;
    final hasViewBox = RegExp(r'\sviewBox\s*=', caseSensitive: false).hasMatch(rootOpen);
    final hasGeomPct = RegExp(
      r'''<(?:rect|line|circle|ellipse|text|tspan|image|use|svg)\b[^>]*\s(?:x|y|x1|y1|x2|y2|cx|cy|width|height|dx|dy|rx|ry)\s*=\s*["'][^"']*%["']''',
      caseSensitive: false,
    ).hasMatch(markup);
    if (!hasNestedSvg && !(hasGeomPct && !hasViewBox)) return null;

    // Determine root viewport (static if viewBox or numeric width+height, else dynamic (w, h)).
    late final _SvgAffine rootW;
    late final _SvgAffine rootH;
    var needsDynamicRoot = false;
    final vbMatch = RegExp(r'''\sviewBox\s*=\s*["']([^"']*)["']''', caseSensitive: false).firstMatch(rootOpen);
    if (vbMatch != null) {
      final nums = vbMatch[1]!.trim().split(RegExp(r'[\s,]+')).map(double.tryParse).toList();
      if (nums.length != 4 || nums[2] == null || nums[3] == null || nums[2]! <= 0 || nums[3]! <= 0) return null;
      rootW = _SvgAffine(0, 0, nums[2]!);
      rootH = _SvgAffine(0, 0, nums[3]!);
    } else {
      final dims = _svgDims(markup);
      if (dims.$1 != null && dims.$2 != null && dims.$1! > 0 && dims.$2! > 0) {
        rootW = _SvgAffine(0, 0, dims.$1!);
        rootH = _SvgAffine(0, 0, dims.$2!);
      } else {
        rootW = const _SvgAffine(1, 0, 0);
        rootH = const _SvgAffine(0, 1, 0);
        needsDynamicRoot = true;
      }
    }

    // Track viewport stack and per-`<svg>` rewrite decisions (so an untouched
    // `<svg>` inside `<defs>` never pops `vpStack` or closes with `</g>`).
    final vpStack = <(_SvgAffine, _SvgAffine)>[];
    final svgTagStack = <({bool flattened, int closeCount})>[];
    final paintServerStack = <String>[];
    final pieces = <({bool isExpr, String text})>[];
    var usesDynamic = needsDynamicRoot;
    var nextClipNum = 0;

    String allocClipId() {
      while (true) {
        final cand = '_h2f_vp_${nextClipNum++}';
        if (!markup.contains(cand)) return cand;
      }
    }

    void addLit(String s) {
      if (s.isNotEmpty) pieces.add((isExpr: false, text: s));
    }

    void addVal(_SvgAffine v) {
      if (v.isStatic) {
        addLit(v.toSvgValue());
      } else {
        usesDynamic = true;
        pieces.add((isExpr: true, text: v.toSvgValue()));
      }
    }

    void emitAttr(String ws, String name, String eq, String q, String val, {bool resolveGeom = false}) {
      if (!resolveGeom || !val.contains('%') || paintServerStack.isNotEmpty || vpStack.isEmpty) {
        addLit('$ws$name$eq$q$val$q');
        return;
      }
      final lower = name.toLowerCase();
      final base = _horizAttrs.contains(lower)
          ? vpStack.last.$1
          : _vertAttrs.contains(lower)
              ? vpStack.last.$2
              : null;
      if (base == null) {
        addLit('$ws$name$eq$q$val$q');
        return;
      }
      final parsed = _parseSvgAffine(val, base);
      if (parsed == null) {
        addLit('$ws$name$eq$q$val$q');
        return;
      }
      addLit('$ws$name$eq$q');
      addVal(parsed);
      addLit(q);
    }

    var cursor = 0;
    var sawRoot = false;
    for (final m in _svgTagTokenRx.allMatches(markup)) {
      if (m.start > cursor) addLit(markup.substring(cursor, m.start));
      cursor = m.end;
      final token = m[0]!;
      final isClosing = token.startsWith('</');
      final isSelfClosing = !isClosing && token.endsWith('/>');
      final nameMatch = RegExp(r'^</?([a-zA-Z][\w:.-]*)').firstMatch(token);
      if (nameMatch == null) {
        addLit(token);
        continue;
      }
      final tagName = nameMatch[1]!;
      final tagLower = tagName.toLowerCase();

      if (isClosing) {
        if (paintServerStack.isNotEmpty && paintServerStack.last == tagLower) {
          paintServerStack.removeLast();
        }
        if (tagLower == 'svg') {
          if (svgTagStack.isNotEmpty) {
            final entry = svgTagStack.removeLast();
            if (entry.flattened) {
              if (vpStack.isNotEmpty) vpStack.removeLast();
              addLit('</g>' * entry.closeCount);
            } else {
              if (svgTagStack.isEmpty && vpStack.isNotEmpty) vpStack.removeLast();
              addLit(token);
            }
          } else {
            addLit(token);
          }
        } else {
          addLit(token);
        }
        continue;
      }

      if (_paintServerTags.contains(tagLower) && !isSelfClosing) {
        paintServerStack.add(tagLower);
      }

      final attrPart = token.substring(nameMatch.end, token.length - (isSelfClosing ? 2 : 1));
      if (tagLower == 'svg' && !sawRoot) {
        sawRoot = true;
        if (!isSelfClosing) {
          vpStack.add((rootW, rootH));
          svgTagStack.add((flattened: false, closeCount: 0));
        }
        addLit('<$tagName');
        for (final am in _svgAttrRx.allMatches(attrPart)) {
          final an = am[2]!.toLowerCase();
          if (!hasViewBox && (an == 'width' || an == 'height')) continue;
          addLit(am[0]!);
        }
        if (!hasViewBox) {
          addLit(' width="');
          addVal(rootW);
          addLit('" height="');
          addVal(rootH);
          addLit('" viewBox="0 0 ');
          addVal(rootW);
          addLit(' ');
          addVal(rootH);
          addLit('"');
        }
        addLit(isSelfClosing ? '/>' : '>');
        continue;
      }

      if (tagLower == 'svg' && sawRoot) {
        if (paintServerStack.isNotEmpty || vpStack.isEmpty) {
          if (!isSelfClosing) svgTagStack.add((flattened: false, closeCount: 0));
          addLit(token);
          continue;
        }
        // Nested `<svg>` container -> flatten into `<g transform="[existing] translate(x y)">`
        // with viewport clipping (unless `overflow="visible"`), optional `viewBox` transform,
        // and child viewport on `vpStack`.
        final parentVp = vpStack.last;
        var nx = const _SvgAffine(0, 0, 0);
        var ny = const _SvgAffine(0, 0, 0);
        var nw = parentVp.$1;
        var nh = parentVp.$2;
        String? existingTransform;
        var overflowVisible = false;
        final keptAttrs = <String>[];
        String? nestedVb;
        String? nestedPar;
        String? nestedClipAttr;
        String? nestedClipStyle;
        for (final am in _svgAttrRx.allMatches(attrPart)) {
          final an = am[2]!.toLowerCase();
          final av = am[5]!;
          if (an == 'viewbox') {
            nestedVb = av;
          } else if (an == 'preserveaspectratio') {
            nestedPar = av;
          } else if (an == 'x') {
            nx = _parseSvgAffine(av, parentVp.$1) ?? nx;
          } else if (an == 'y') {
            ny = _parseSvgAffine(av, parentVp.$2) ?? ny;
          } else if (an == 'width') {
            nw = _parseSvgAffine(av, parentVp.$1) ?? nw;
          } else if (an == 'height') {
            nh = _parseSvgAffine(av, parentVp.$2) ?? nh;
          } else if (an == 'transform') {
            existingTransform = av;
          } else if (an == 'overflow') {
            overflowVisible = av.trim().toLowerCase() == 'visible';
          } else if (an == 'clip-path') {
            nestedClipAttr = av;
          } else if (an == 'style') {
            if (RegExp(r'\boverflow\s*:\s*visible\b', caseSensitive: false).hasMatch(av)) {
              overflowVisible = true;
            }
            final stClip = _inlineStyleProp(av, 'clip-path');
            if (stClip != null) {
              nestedClipStyle = stClip;
              final restStyle = av
                  .split(';')
                  .map((p) => p.trim())
                  .where((p) => p.isNotEmpty && p.split(':')[0].trim().toLowerCase() != 'clip-path')
                  .join('; ');
              if (restStyle.isNotEmpty) {
                keptAttrs.add('${am[1]}${am[2]}${am[3]}${am[4]}$restStyle${am[4]}');
              }
            } else {
              keptAttrs.add(am[0]!);
            }
          } else if (an != 'xmlns') {
            keptAttrs.add(am[0]!);
          }
        }
        final nestedClip = nestedClipStyle ?? nestedClipAttr;
        final hasNestedClip = !isSelfClosing && nestedClip != null && nestedClip.trim().toLowerCase() != 'none';
        var childVp = (nw, nh);
        String? vbTransform;
        if (nestedVb != null) {
          final vbParts = nestedVb.trim().split(RegExp(r'[\s,]+')).map(double.tryParse).toList();
          if (vbParts.length != 4 ||
              vbParts.any((v) => v == null) ||
              vbParts[2]! <= 0 ||
              vbParts[3]! <= 0 ||
              !nw.isStatic ||
              !nh.isStatic ||
              nw.c <= 0 ||
              nh.c <= 0) {
            return null;
          }
          final vx = vbParts[0]!, vy = vbParts[1]!, vw = vbParts[2]!, vh = vbParts[3]!;
          final par = (nestedPar ?? 'xMidYMid meet').trim();
          double sx, sy, tx, ty;
          if (par == 'none') {
            sx = nw.c / vw;
            sy = nh.c / vh;
            tx = -vx * sx;
            ty = -vy * sy;
          } else {
            final slice = par.contains('slice');
            final s = slice ? math.max(nw.c / vw, nh.c / vh) : math.min(nw.c / vw, nh.c / vh);
            sx = s;
            sy = s;
            final ax = par.contains('xMin') ? 0.0 : (par.contains('xMax') ? 1.0 : 0.5);
            final ay = par.contains('YMin') ? 0.0 : (par.contains('YMax') ? 1.0 : 0.5);
            tx = (nw.c - vw * s) * ax - vx * s;
            ty = (nh.c - vh * s) * ay - vy * s;
          }
          final vbPartsT = <String>[
            if (tx != 0 || ty != 0) 'translate(${fmt(tx)}, ${fmt(ty)})',
            if (sx != 1 || sy != 1) (sx == sy ? 'scale(${fmt(sx)})' : 'scale(${fmt(sx)}, ${fmt(sy)})'),
          ];
          if (vbPartsT.isNotEmpty) vbTransform = vbPartsT.join(' ');
          childVp = (_SvgAffine(0, 0, vw), _SvgAffine(0, 0, vh));
        }
        final shouldClip = !isSelfClosing && !overflowVisible;
        final closeCount = 1 + (shouldClip ? 1 : 0) + (!isSelfClosing && vbTransform != null ? 1 : 0) + (hasNestedClip ? 1 : 0);
        if (!isSelfClosing) {
          vpStack.add(childVp);
          svgTagStack.add((flattened: true, closeCount: closeCount));
        }
        addLit('<g');
        final hasShift = !(nx.isStatic && nx.c == 0 && ny.isStatic && ny.c == 0);
        // SVG 2 §8.2: an element's `transform` applies outside its `x`/`y` viewport translation.
        if (hasShift || existingTransform != null) {
          addLit(' transform="');
          if (existingTransform != null) {
            addLit(existingTransform);
            if (hasShift) addLit(' ');
          }
          if (hasShift) {
            addLit('translate(');
            addVal(nx);
            addLit(' ');
            addVal(ny);
            addLit(')');
          }
          addLit('"');
        }
        for (final attrText in keptAttrs) {
          addLit(attrText);
        }
        if (shouldClip) {
          final clipId = allocClipId();
          addLit('><defs><clipPath id="$clipId"><rect width="');
          addVal(nw);
          addLit('" height="');
          addVal(nh);
          addLit('"/></clipPath></defs><g clip-path="url(#$clipId)">');
        } else {
          addLit(isSelfClosing ? '/>' : '>');
        }
        if (!isSelfClosing && vbTransform != null) {
          addLit('<g transform="$vbTransform">');
        }
        if (hasNestedClip) {
          addLit('<g clip-path="${nestedClip.replaceAll('"', "'")}">');
        }
        continue;
      }

      if (_geomShapeTags.contains(tagLower) && paintServerStack.isEmpty && vpStack.isNotEmpty) {
        addLit('<$tagName');
        var attrPos = 0;
        for (final am in _svgAttrRx.allMatches(attrPart)) {
          if (am.start > attrPos) addLit(attrPart.substring(attrPos, am.start));
          attrPos = am.end;
          emitAttr(am[1]!, am[2]!, am[3]!, am[4]!, am[5]!, resolveGeom: true);
        }
        if (attrPos < attrPart.length) addLit(attrPart.substring(attrPos));
        addLit(isSelfClosing ? '/>' : '>');
        continue;
      }

      addLit(token);
    }
    if (cursor < markup.length) addLit(markup.substring(cursor));

    if (!usesDynamic) {
      final flat = pieces.map((p) => p.text).join();
      return (staticMarkup: flat, widget: null);
    }

    if ((img ?? _useNode) case final source?) {
      _assetsOf(source).glyphs[markup] = source.active.contains('scheme:dark');
    }

    final dartTplBuf = StringBuffer();
    for (final p in pieces) {
      if (p.isExpr) {
        dartTplBuf.write(p.text);
      } else {
        dartTplBuf.write(_escapeDartTemplateLiteral(p.text));
      }
    }
    final rawTplBody = dartTplBuf.toString();
    final looped = !options.referenceOnly
        ? _StyleSheet._factorSvgLoops(
            rawTplBody,
            isDartTemplate: true,
            allowSvgNumHelper: false,
            reservedBinders: const {'w', 'h', 'context', 'box'},
          )
        : null;
    final tplLiteral = looped?.expr ?? "'$rawTplBody'";

    final hasAlt = !options.referenceOnly && img != null && img.attrs.containsKey('alt');
    final altText = hasAlt ? img.attrs['alt']!.replaceAll(RegExp(r'\s+'), ' ').trim() : '';
    final svgCall = Call(
      'SvgPicture.string',
      pos: [Lit(tplLiteral, k: false)],
      named: {
        'width': const Lit('w', k: false),
        'height': const Lit('h', k: false),
        'fit': const Lit('BoxFit.fill'),
        'theme': currentColor == null ? null : Call('SvgTheme', named: {'currentColor': currentColor}),
        if (hasAlt && altText.isNotEmpty) 'semanticsLabel': Lit.string(altText),
        if (hasAlt && altText.isEmpty) 'excludeFromSemantics': const Lit('true'),
      },
      ctorConst: false,
    );
    final iife = Lit(
      '((double w, double h) => ${svgCall.render(false)})('
      'box.maxWidth.isFinite && box.maxWidth > 0 ? box.maxWidth : 300.0, '
      'box.maxHeight.isFinite && box.maxHeight > 0 ? box.maxHeight : 150.0)',
      k: false,
    );
    final lb = Call('LayoutBuilder', named: {'builder': Fn('context, box', iife)}, ctorConst: false);
    // Keep `LayoutBuilder` inside a `Positioned.fill` slot of a `Stack` so
    // ancestor `Tracks`/`FlexLine`/`IntrinsicWidth` dry-layout and intrinsic
    // probes measure the non-positioned placeholder cleanly without hitting
    // Flutter's `LayoutBuilder` intrinsic-dimension assertion.
    return (
      staticMarkup: null,
      widget: Call(
        'Stack',
        named: {
          'children': ListX([
            Call('SizedBox.shrink'),
            Call('Positioned.fill', named: {'child': lb}, ctorConst: false),
          ]),
        },
        ctorConst: false,
      ),
    );
  }

  /// Parses a 2D SVG `transform` attribute into `[a, b, c, d, e, f]`, or null if unsupported.
  static List<double>? _parseSvgMat2d(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [1, 0, 0, 1, 0, 0];
    var m = <double>[1, 0, 0, 1, 0, 0];
    List<double> mul(List<double> p, List<double> q) => [
      p[0] * q[0] + p[2] * q[1],
      p[1] * q[0] + p[3] * q[1],
      p[0] * q[2] + p[2] * q[3],
      p[1] * q[2] + p[3] * q[3],
      p[0] * q[4] + p[2] * q[5] + p[4],
      p[1] * q[4] + p[3] * q[5] + p[5],
    ];
    final fnRx = RegExp(r'\b([a-z][a-z0-9]*)\s*\(([^)]*)\)', caseSensitive: false);
    final numRx = RegExp(r'[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?', caseSensitive: false);
    var last = 0;
    for (final fm in fnRx.allMatches(raw)) {
      if (RegExp(r'[^\s,]').hasMatch(raw.substring(last, fm.start))) return null;
      last = fm.end;
      final fn = fm[1]!.toLowerCase();
      final nums = [for (final nm in numRx.allMatches(fm[2]!)) double.tryParse(nm[0]!)];
      if (nums.any((v) => v == null || !v.isFinite)) return null;
      final ns = nums.cast<double>();
      if (fn == 'translate' && (ns.length == 1 || ns.length == 2)) {
        m = mul(m, [1, 0, 0, 1, ns[0], ns.length > 1 ? ns[1] : 0]);
      } else if (fn == 'scale' && (ns.length == 1 || ns.length == 2)) {
        m = mul(m, [ns[0], 0, 0, ns.length > 1 ? ns[1] : ns[0], 0, 0]);
      } else if (fn == 'rotate' && (ns.length == 1 || ns.length == 3)) {
        final r = ns[0] * math.pi / 180.0;
        final c = math.cos(r), s = math.sin(r);
        final cx = ns.length == 3 ? ns[1] : 0.0, cy = ns.length == 3 ? ns[2] : 0.0;
        m = mul(m, [c, s, -s, c, cx - c * cx + s * cy, cy - s * cx - c * cy]);
      } else if (fn == 'skewx' && ns.length == 1) {
        final r = ns[0] * math.pi / 180.0;
        if (math.cos(r).abs() <= 1e-6) return null;
        m = mul(m, [1, 0, math.tan(r), 1, 0, 0]);
      } else if (fn == 'skewy' && ns.length == 1) {
        final r = ns[0] * math.pi / 180.0;
        if (math.cos(r).abs() <= 1e-6) return null;
        m = mul(m, [1, math.tan(r), 0, 1, 0, 0]);
      } else if (fn == 'matrix' && ns.length == 6) {
        m = mul(m, ns);
      } else {
        return null;
      }
    }
    if (RegExp(r'[^\s,]').hasMatch(raw.substring(last))) return null;
    return m;
  }

  /// Computes the transformed bounding box `(minX, minY, maxX, maxY)` of all
  /// drawn shapes inside [inner] in the root SVG's `viewBox` user space.
  static (double, double, double, double)? _svgContentBounds(String inner) {
    final matStack = <List<double>>[
      const [1, 0, 0, 1, 0, 0],
    ];
    final skipStack = <String>[];
    const skipTags = {'defs', 'symbol', 'clippath', 'mask', 'pattern', 'marker', 'filter', 'lineargradient', 'radialgradient', 'style'};
    List<double> mul(List<double> p, List<double> q) => [
      p[0] * q[0] + p[2] * q[1],
      p[1] * q[0] + p[3] * q[1],
      p[0] * q[2] + p[2] * q[3],
      p[1] * q[2] + p[3] * q[3],
      p[0] * q[4] + p[2] * q[5] + p[4],
      p[1] * q[4] + p[3] * q[5] + p[5],
    ];
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    var found = false;

    for (final m in _svgTagTokenRx.allMatches(inner)) {
      final tok = m[0]!;
      final isClose = tok.startsWith('</');
      final isSelf = !isClose && tok.endsWith('/>');
      final nm = RegExp(r'^</?([a-zA-Z][\w:.-]*)').firstMatch(tok);
      if (nm == null) continue;
      final tag = nm[1]!.toLowerCase();
      if (isClose) {
        if (skipStack.isNotEmpty && skipStack.last == tag) {
          skipStack.removeLast();
        } else if (skipStack.isEmpty && matStack.length > 1) {
          matStack.removeLast();
        }
        continue;
      }
      if (skipStack.isNotEmpty) {
        if (!isSelf && skipStack.last == tag) skipStack.add(tag);
        continue;
      }
      if (skipTags.contains(tag)) {
        if (!isSelf) skipStack.add(tag);
        continue;
      }
      final attrPart = tok.substring(nm.end, tok.length - (isSelf ? 2 : 1));
      final attrs = <String, String>{};
      for (final am in _svgAttrRx.allMatches(attrPart)) {
        attrs[am[2]!.toLowerCase()] = am[5]!;
      }
      final ownMat = _parseSvgMat2d(attrs['transform']);
      final curMat = ownMat == null ? matStack.last : mul(matStack.last, ownMat);
      if (!isSelf) matStack.add(curMat);
      if (_svgBoundShapeTags.contains(tag) || tag == 'line') {
        (double, double, double, double)? b;
        if (tag == 'line') {
          final x1 = _parseSvgPlainNum(attrs['x1'], fallback: 0.0);
          final y1 = _parseSvgPlainNum(attrs['y1'], fallback: 0.0);
          final x2 = _parseSvgPlainNum(attrs['x2'], fallback: 0.0);
          final y2 = _parseSvgPlainNum(attrs['y2'], fallback: 0.0);
          if (x1 != null && y1 != null && x2 != null && y2 != null) {
            b = (math.min(x1, x2), math.min(y1, y2), (x2 - x1).abs(), (y2 - y1).abs());
          }
        } else {
          b = _svgShapeBounds(tag, attrs);
        }
        if (b != null) {
          final sw = _parseSvgPlainNum(attrs['stroke-width']);
          final pad = (attrs['stroke'] != null && attrs['stroke']!.trim().toLowerCase() != 'none') ? ((sw ?? 1.0) / 2.0) : 0.0;
          final x0 = b.$1 - pad, y0 = b.$2 - pad, x1 = b.$1 + b.$3 + pad, y1 = b.$2 + b.$4 + pad;
          for (final x in [x0, x1]) {
            for (final y in [y0, y1]) {
              final nx = curMat[0] * x + curMat[2] * y + curMat[4];
              final ny = curMat[1] * x + curMat[3] * y + curMat[5];
              if (nx < minX) minX = nx;
              if (nx > maxX) maxX = nx;
              if (ny < minY) minY = ny;
              if (ny > maxY) maxY = ny;
              found = true;
            }
          }
        }
      }
    }
    return found ? (minX, minY, maxX, maxY) : null;
  }

  /// Splits root `<svg>` inner markup into `(defsAndStyles, drawableBody)` so
  /// top-level `<defs>`/`<style>` stay outside a viewBox mapping `<g>`.
  static (String, String) _splitSvgDefsAndBody(String inner) {
    final defsBuf = StringBuffer();
    final bodyBuf = StringBuffer();
    final rx = RegExp(r'<(defs|style)\b[^>]*>[\s\S]*?</\1\s*>', caseSensitive: false);
    var cursor = 0;
    for (final m in rx.allMatches(inner)) {
      if (m.start > cursor) bodyBuf.write(inner.substring(cursor, m.start));
      defsBuf.write(m[0]!);
      cursor = m.end;
    }
    if (cursor < inner.length) bodyBuf.write(inner.substring(cursor));
    return (defsBuf.toString(), bodyBuf.toString());
  }

  /// `flutter_svg`'s `vector_graphics_compiler` always clips to the root `viewBox`,
  /// dropping content drawn in letterbox margins (`OffBoxLetter`, `FluidRow`, `TallClip`)
  /// or outside an `overflow="visible"` root viewport (`OffArrowVisible`, `OffBoxVisible`).
  /// When drawn geometry extends outside `viewBox`, expand the serialized `viewBox` to the
  /// actual viewport (statically or via `LayoutBuilder`) or an overflowing `Stack` canvas.
  ({String? staticMarkup, X? widget})? _expandRootSvgOverflowOrLetterbox(
    String markup, {
    X? currentColor,
    Node? img,
  }) {
    final openMatch = RegExp(r'<svg\b[^>]*>', caseSensitive: false).firstMatch(markup);
    if (openMatch == null) return null;
    final closeIdx = markup.lastIndexOf(RegExp(r'</svg\s*>', caseSensitive: false));
    if (closeIdx <= openMatch.end) return null;
    final open = openMatch[0]!;
    final vbMatch = RegExp(r'''\sviewBox\s*=\s*["']([^"']*)["']''', caseSensitive: false).firstMatch(open);
    if (vbMatch == null) return null;
    final vbParts = vbMatch[1]!.trim().split(RegExp(r'[\s,]+')).map(double.tryParse).toList();
    if (vbParts.length != 4 || vbParts.any((v) => v == null) || vbParts[2]! <= 0 || vbParts[3]! <= 0) return null;
    final vx = vbParts[0]!, vy = vbParts[1]!, vw = vbParts[2]!, vh = vbParts[3]!;
    final inner = markup.substring(openMatch.end, closeIdx);
    final bounds = _svgContentBounds(inner);
    if (bounds == null) return null;
    final openAttrs = _parseXmlAttrs(open.substring(4, open.length - 1));
    final par = (openAttrs['preserveAspectRatio'] ?? openAttrs['preserveaspectratio'] ?? 'xMidYMid meet').trim();
    final isParNone = par.toLowerCase() == 'none';
    final isSlice = par.contains('slice');
    final ax = par.contains('xMin') ? 0.0 : (par.contains('xMax') ? 1.0 : 0.5);
    final ay = par.contains('YMin') ? 0.0 : (par.contains('YMax') ? 1.0 : 0.5);
    final srcNode = img ?? _useNode;
    final overflowVisible =
        (openAttrs['overflow']?.trim().toLowerCase() == 'visible') ||
        RegExp(r'\boverflow\s*:\s*visible\b', caseSensitive: false).hasMatch(openAttrs['style'] ?? '') ||
        (srcNode?['overflow']?.trim().toLowerCase() == 'visible') ||
        (srcNode?['overflow-x']?.trim().toLowerCase() == 'visible') ||
        (srcNode?['overflow-y']?.trim().toLowerCase() == 'visible');
    final outOfVb = bounds.$1 < vx - 0.5 || bounds.$2 < vy - 0.5 || bounds.$3 > vx + vw + 0.5 || bounds.$4 > vy + vh + 0.5;
    if (!outOfVb && !(overflowVisible && isSlice)) return null;

    final dims = _svgDims(markup);
    final cssWStr = srcNode?['width']?.trim();
    final cssHStr = srcNode?['height']?.trim();
    final cssW = cssWStr == null ? null : px(cssWStr);
    final cssH = cssHStr == null ? null : px(cssHStr);
    final cssWAuto = cssWStr == 'auto';
    final cssHAuto = cssHStr == 'auto';
    final wAttrRaw = (cssWStr != null && cssWStr.isNotEmpty) ? cssWStr : openAttrs['width']?.trim();
    final hAttrRaw = (cssHStr != null && cssHStr.isNotEmpty) ? cssHStr : openAttrs['height']?.trim();
    final wIsPct = cssW == null && wAttrRaw != null && wAttrRaw.endsWith('%');
    final hIsPct = cssH == null && hAttrRaw != null && hAttrRaw.endsWith('%');
    final wIsAuto = cssWAuto || wAttrRaw == null || wAttrRaw.isEmpty || wAttrRaw == 'auto';
    final hIsAuto = cssHAuto || hAttrRaw == null || hAttrRaw.isEmpty || hAttrRaw == 'auto';
    final staticW = cssW != null && cssW > 0 ? cssW : (cssWAuto ? null : dims.$1);
    final staticH = cssH != null && cssH > 0 ? cssH : (cssHAuto ? null : dims.$2);
    final hasNonAutoCssAspect =
        srcNode != null &&
        (srcNode['aspect-ratio']?.trim() ?? 'auto') != 'auto' &&
        (srcNode['aspect-ratio']?.trim() ?? '').isNotEmpty;
    final hasCrossClampW =
        srcNode != null &&
        ((srcNode['min-width']?.trim() ?? '0px') != '0px' && (srcNode['min-width']?.trim() ?? 'auto') != 'auto' ||
            (srcNode['max-width']?.trim() ?? 'none') != 'none');
    final hasCrossClampH =
        srcNode != null &&
        ((srcNode['min-height']?.trim() ?? '0px') != '0px' && (srcNode['min-height']?.trim() ?? 'auto') != 'auto' ||
            (srcNode['max-height']?.trim() ?? 'none') != 'none');

    String cleanRootAttrs(String rawOpen) => rawOpen
        .substring(4, rawOpen.length - 1)
        .replaceAll(RegExp(r'''\s+(?:width|height|viewBox|preserveAspectRatio|overflow)\s*=\s*(?:"[^"]*"|'[^']*')''', caseSensitive: false), '');

    final (defsPart, bodyPart) = _splitSvgDefsAndBody(inner);
    final keptAttrs = cleanRootAttrs(open);

    // Case 1: `overflow="visible"` on root `<svg>` -> expand SVG canvas to content union & paint via Clip.none Stack.
    if (overflowVisible && !wIsPct && !hIsPct && staticW != null && staticH != null && staticW > 0 && staticH > 0) {
      final double sx, sy, tx, ty;
      if (isParNone) {
        sx = staticW / vw;
        sy = staticH / vh;
        tx = -vx * sx;
        ty = -vy * sy;
      } else {
        final s = isSlice ? math.max(staticW / vw, staticH / vh) : math.min(staticW / vw, staticH / vh);
        sx = s;
        sy = s;
        tx = (staticW - vw * s) * ax - vx * s;
        ty = (staticH - vh * s) * ay - vy * s;
      }
      final cMinX = bounds.$1 * sx + tx, cMaxX = bounds.$3 * sx + tx;
      final cMinY = bounds.$2 * sy + ty, cMaxY = bounds.$4 * sy + ty;
      final exMinX = math.min(0.0, cMinX).floorToDouble();
      final exMinY = math.min(0.0, cMinY).floorToDouble();
      final exMaxX = math.max(staticW, cMaxX).ceilToDouble();
      final exMaxY = math.max(staticH, cMaxY).ceilToDouble();
      final exW = exMaxX - exMinX;
      final exH = exMaxY - exMinY;
      if (exW > 0 && exH > 0 && (exW != staticW || exH != staticH || exMinX != 0 || exMinY != 0)) {
        final tfParts = <String>[
          if (tx != 0 || ty != 0) 'translate(${fmt(tx)}, ${fmt(ty)})',
          if (sx != 1 || sy != 1) (sx == sy ? 'scale(${fmt(sx)})' : 'scale(${fmt(sx)}, ${fmt(sy)})'),
        ];
        final wrappedBody = tfParts.isEmpty ? bodyPart : '<g transform="${tfParts.join(' ')}">$bodyPart</g>';
        final expandedMarkup = '<svg$keptAttrs width="${fmt(exW)}" height="${fmt(exH)}" viewBox="${fmt(exMinX)} ${fmt(exMinY)} ${fmt(exW)} ${fmt(exH)}">$defsPart$wrappedBody</svg>';
        if (srcNode != null) {
          _assetsOf(srcNode).glyphs[expandedMarkup] = srcNode.active.contains('scheme:dark');
        }
        final name = _svgs.putIfAbsent(expandedMarkup, () => '_svg${_svgs.length}');
        final svgCall = Call(
          'SvgPicture.string',
          pos: [Lit(name)],
          named: {
            'fit': const Lit('BoxFit.fill'),
            'theme': currentColor == null ? null : Call('SvgTheme', named: {'currentColor': currentColor}),
          },
          ctorConst: false,
        );
        return (
          staticMarkup: null,
          widget: Call(
            'Stack',
            named: {
              'clipBehavior': const Lit('Clip.none'),
              'children': ListX([
                Call('SizedBox.shrink'),
                Call(
                  'Positioned',
                  named: {
                    'left': Lit(fmt(exMinX)),
                    'top': Lit(fmt(exMinY)),
                    'width': Lit(fmt(exW)),
                    'height': Lit(fmt(exH)),
                    'child': svgCall,
                  },
                  ctorConst: false,
                ),
              ]),
            },
            ctorConst: false,
          ),
        );
      }
    }

    if (!overflowVisible && (isParNone || isSlice)) return null;

    // Case 2a: Static non-matching aspect ratio (`OffBoxLetter` 48x24 with viewBox 0 0 24 24).
    if (!wIsPct && !hIsPct && staticW != null && staticH != null && staticW > 0 && staticH > 0) {
      if ((staticW / staticH - vw / vh).abs() <= 1e-4) return null;
      final s = math.min(staticW / vw, staticH / vh);
      final tx = (staticW - vw * s) * ax - vx * s;
      final ty = (staticH - vh * s) * ay - vy * s;
      final tfParts = <String>[
        if (tx != 0 || ty != 0) 'translate(${fmt(tx)}, ${fmt(ty)})',
        if (s != 1) 'scale(${fmt(s)})',
      ];
      final wrappedBody = tfParts.isEmpty ? bodyPart : '<g transform="${tfParts.join(' ')}">$bodyPart</g>';
      final rewritten = '<svg$keptAttrs width="${fmt(staticW)}" height="${fmt(staticH)}" viewBox="0 0 ${fmt(staticW)} ${fmt(staticH)}">$defsPart$wrappedBody</svg>';
      return (staticMarkup: rewritten, widget: null);
    }

    // Case 2b: Dynamic percentage root dimension (`FluidRow` width="100%" height="24", `DrawHalfWide` width="50%", `DrawFluidBox` overflow="visible", `TallClip` width="24" height="100%").
    if (wIsPct || hIsPct) {
      // When one axis is percentage and the other is unconstrained `auto` (with
      // no overriding CSS `aspect-ratio` or cross-axis min/max clamp), CSS sizes
      // the SVG at the exact `viewBox` aspect ratio (`vw / vh`), leaving zero
      // letterbox margins. When `overflow` is clipped (default), stock
      // `SvgPicture.string` already renders and clips to the exact `viewBox`.
      if (!overflowVisible && !hasNonAutoCssAspect) {
        if (wIsPct && !hIsPct && hIsAuto && staticH == null && !hasCrossClampH) return null;
        if (hIsPct && !wIsPct && wIsAuto && staticW == null && !hasCrossClampW) return null;
      }
      final wFactor = wIsPct ? ((double.tryParse(wAttrRaw.substring(0, wAttrRaw.length - 1).trim()) ?? 100.0) / 100.0) : null;
      final hFactor = hIsPct ? ((double.tryParse(hAttrRaw.substring(0, hAttrRaw.length - 1).trim()) ?? 100.0) / 100.0) : null;
      // When the parent constraint is finite (`FlexCell(crossSizeFraction:)` or `FractionallySizedBox`),
      // it already applied the percentage share; only apply `wFactor`/`hFactor` on the unbounded fallback.
      // When an SVG with percentage height sits inside an indefinite auto-height container, CSS resolves `%` to `auto`.
      bool hasDefiniteHeightParent = true;
      if (hFactor != null && srcNode != null) {
        for (var p = srcNode.parent; p != null && !identical(p, page.root); p = p.parent) {
          if (p.name == 'Body' || p.name == 'Head' || p.name == 'Dock' || p.name == 'Layer') break;
          final ph = _bb(p, 'height', horizontal: false);
          if (ph != null && ph.isFixed) break;
          final pmh = _bb(p, 'min-height', horizontal: false);
          if (pmh != null && pmh.isFixed && pmh.px > 0) break;
          if (_isFullHeightShare(p)) continue;
          if ((_num(p['flex-grow']) ?? 0) > 0 && p.parent != null && _columnFlex(p.parent!)) continue;
          hasDefiniteHeightParent = false;
          break;
        }
      }
      final dynamicW = wFactor != null || staticW == null || staticW <= 0;
      final dynamicH = hFactor != null || staticH == null || staticH <= 0;
      final wFallback = wFactor != null
          ? 'MediaQuery.sizeOf(context).width${wFactor == 1.0 ? '' : ' * ${_fmtSvgNum(wFactor)}'}'
          : (hFactor != null
                ? '(${hasDefiniteHeightParent ? 'MediaQuery.sizeOf(context).height${hFactor == 1.0 ? '' : ' * ${_fmtSvgNum(hFactor)}'}' : _fmtSvgNum(vh)}) * ${_fmtSvgNum(vw / vh)}'
                : _fmtSvgNum(staticW != null && staticW > 0 ? staticW : vw));
      final hFallback = hFactor != null
          ? (hasDefiniteHeightParent
                ? 'MediaQuery.sizeOf(context).height${hFactor == 1.0 ? '' : ' * ${_fmtSvgNum(hFactor)}'}'
                : _fmtSvgNum(staticH != null && staticH > 0 ? staticH : vh))
          : (wFactor != null
                ? '(box.maxWidth.isFinite && box.maxWidth > 0 ? box.maxWidth : $wFallback) * ${_fmtSvgNum(vh / vw)}'
                : _fmtSvgNum(staticH != null && staticH > 0 ? staticH : vh));
      final wExpr = dynamicW
          ? '(box.maxWidth.isFinite && box.maxWidth > 0 ? box.maxWidth : $wFallback)'
          : _fmtSvgNum(staticW);
      final hExpr = dynamicH
          ? '(box.maxHeight.isFinite && box.maxHeight > 0 ? box.maxHeight : $hFallback)'
          : _fmtSvgNum(staticH);
      // A `LayoutBuilder` cannot be measured before it is laid out: a dry
      // layout of it is `Size.zero`, and the line, track or cell around it
      // comes out the picture's height too short. A box of the picture's own
      // size is what is measured, and the builder fills it. An axis with no
      // room of its own takes the fallback length (`LimitedBox` caps only an
      // unbounded one), so `double.infinity` never reaches the layout.
      X measured(String bodyCode) {
        final ratioH = dynamicH && hFactor == null && wFactor != null;
        final ratioW = dynamicW && wFactor == null && hFactor != null;
        X? extent(bool dynamic_, bool byRatio, double? fixed) =>
            byRatio ? null : (dynamic_ ? const Lit('double.infinity') : Lit(_fmtSvgNum(fixed!)));
        X? limit(bool dynamic_, bool byRatio, String fallback) =>
            dynamic_ && !byRatio ? Lit(fallback, k: double.tryParse(fallback) != null) : null;
        X room = Call(
          'SizedBox',
          named: {
            'width': extent(dynamicW, ratioW, staticW),
            'height': extent(dynamicH, ratioH, staticH),
            if (ratioW || ratioH)
              'child': Call('AspectRatio', named: {'aspectRatio': Lit(_fmtSvgNum(vw / vh))}),
          },
        );
        final maxWidth = limit(dynamicW, ratioW, wFallback), maxHeight = limit(dynamicH, ratioH, hFallback);
        if (maxWidth != null || maxHeight != null) {
          room = Call('LimitedBox', named: {'maxWidth': maxWidth, 'maxHeight': maxHeight, 'child': room});
        }
        return Call(
          'Stack',
          named: {
            'children': ListX([
              room,
              Call(
                'Positioned.fill',
                named: {
                  'child': Call(
                    'LayoutBuilder',
                    named: {'builder': Fn('context, box', Lit(bodyCode, k: false))},
                    ctorConst: false,
                  ),
                },
                ctorConst: false,
              ),
            ]),
          },
          ctorConst: false,
        );
      }

      final escKept = _escapeDartTemplateLiteral(keptAttrs);
      final escDefs = _escapeDartTemplateLiteral(defsPart);
      final escBody = _escapeDartTemplateLiteral(bodyPart);
      String negOriginTerm(double origin, String scaleVar) {
        if (origin == 0) return '';
        return origin < 0 ? ' + ${_fmtSvgNum(-origin)} * $scaleVar' : ' - ${_fmtSvgNum(origin)} * $scaleVar';
      }
      if (overflowVisible) {
        final scaleSetup = isParNone
            ? 'final sx = w / ${_fmtSvgNum(vw)}; final sy = h / ${_fmtSvgNum(vh)}; '
              'final tx = ${_fmtSvgNum(-vx)} * sx; final ty = ${_fmtSvgNum(-vy)} * sy; '
            : 'final sx = (w / ${_fmtSvgNum(vw)}) ${isSlice ? '>' : '<'} (h / ${_fmtSvgNum(vh)}) ? (w / ${_fmtSvgNum(vw)}) : (h / ${_fmtSvgNum(vh)}); '
              'final sy = sx; '
              'final tx = (w - ${_fmtSvgNum(vw)} * sx) * ${_fmtSvgNum(ax)}${negOriginTerm(vx, 'sx')}; '
              'final ty = (h - ${_fmtSvgNum(vh)} * sy) * ${_fmtSvgNum(ay)}${negOriginTerm(vy, 'sy')}; ';
        final scaleAttr = isParNone ? r'scale(${sx.toStringAsFixed(6)}, ${sy.toStringAsFixed(6)})' : r'scale(${sx.toStringAsFixed(6)})';
        final tpl =
            "'<svg$escKept width=\"\${exW.toStringAsFixed(2)}\" height=\"\${exH.toStringAsFixed(2)}\" viewBox=\"\${exMinX.toStringAsFixed(2)} \${exMinY.toStringAsFixed(2)} \${exW.toStringAsFixed(2)} \${exH.toStringAsFixed(2)}\">$escDefs<g transform=\"translate(\${tx.toStringAsFixed(3)}, \${ty.toStringAsFixed(3)}) $scaleAttr\">$escBody</g></svg>'";
        final svgCall = Call(
          'SvgPicture.string',
          pos: [Lit(tpl, k: false)],
          named: {
            'width': const Lit('exW', k: false),
            'height': const Lit('exH', k: false),
            'fit': const Lit('BoxFit.fill'),
            'theme': currentColor == null ? null : Call('SvgTheme', named: {'currentColor': currentColor}),
          },
          ctorConst: false,
        );
        final stackWidget = Call(
          'SizedBox',
          named: {
            'width': const Lit('w', k: false),
            'height': const Lit('h', k: false),
            'child': Call(
              'Stack',
              named: {
                'clipBehavior': const Lit('Clip.none'),
                'children': ListX([
                  Call('SizedBox.shrink'),
                  Call(
                    'Positioned',
                    named: {
                      'left': const Lit('exMinX', k: false),
                      'top': const Lit('exMinY', k: false),
                      'width': const Lit('exW', k: false),
                      'height': const Lit('exH', k: false),
                      'child': svgCall,
                    },
                    ctorConst: false,
                  ),
                ]),
              },
              ctorConst: false,
            ),
          },
          ctorConst: false,
        );
        final bodyCode =
            '((double w, double h) { '
            '$scaleSetup'
            'final cMinX = ${_fmtSvgNum(bounds.$1)} * sx + tx; '
            'final cMaxX = ${_fmtSvgNum(bounds.$3)} * sx + tx; '
            'final cMinY = ${_fmtSvgNum(bounds.$2)} * sy + ty; '
            'final cMaxY = ${_fmtSvgNum(bounds.$4)} * sy + ty; '
            'final exMinX = (0.0 < cMinX ? 0.0 : cMinX).floorToDouble(); '
            'final exMinY = (0.0 < cMinY ? 0.0 : cMinY).floorToDouble(); '
            'final exMaxX = (w > cMaxX ? w : cMaxX).ceilToDouble(); '
            'final exMaxY = (h > cMaxY ? h : cMaxY).ceilToDouble(); '
            'final exW = exMaxX - exMinX; '
            'final exH = exMaxY - exMinY; '
            'return ${stackWidget.render(false)}; '
            '})($wExpr, $hExpr)';
        return (
          staticMarkup: null,
          widget: measured(bodyCode),
        );
      }
      final tpl =
          "'<svg$escKept width=\"\${w.toStringAsFixed(2)}\" height=\"\${h.toStringAsFixed(2)}\" viewBox=\"0 0 \${w.toStringAsFixed(2)} \${h.toStringAsFixed(2)}\">$escDefs<g transform=\"translate(\${tx.toStringAsFixed(3)}, \${ty.toStringAsFixed(3)}) scale(\${s.toStringAsFixed(6)})\">$escBody</g></svg>'";
      final svgCall = Call(
        'SvgPicture.string',
        pos: [Lit(tpl, k: false)],
        named: {
          'width': const Lit('w', k: false),
          'height': const Lit('h', k: false),
          'fit': const Lit('BoxFit.fill'),
          'theme': currentColor == null ? null : Call('SvgTheme', named: {'currentColor': currentColor}),
        },
        ctorConst: false,
      );
      final bodyCode =
          '((double w, double h) { '
          'final s = (w / ${_fmtSvgNum(vw)}) < (h / ${_fmtSvgNum(vh)}) ? (w / ${_fmtSvgNum(vw)}) : (h / ${_fmtSvgNum(vh)}); '
          'final tx = (w - ${_fmtSvgNum(vw)} * s) * ${_fmtSvgNum(ax)}${negOriginTerm(vx, 's')}; '
          'final ty = (h - ${_fmtSvgNum(vh)} * s) * ${_fmtSvgNum(ay)}${negOriginTerm(vy, 's')}; '
          'return ${svgCall.render(false)}; '
          '})($wExpr, $hExpr)';
      return (
        staticMarkup: null,
        widget: measured(bodyCode),
      );
    }

    return null;
  }

  static final _svgLinearGradOpenRx = RegExp(
    r'''<linearGradient\b((?:[^>"']|"[^"]*"|'[^']*')*)>''',
    caseSensitive: false,
  );
  static final _svgLinearGradCloseRx = RegExp(r'</linearGradient\s*>', caseSensitive: false);
  static final _svgOpenTagRx = RegExp(r'<([a-zA-Z][\w:-]*)\b([^>]*?)(/?)>');
  static final _svgUrlRefRx = RegExp(r'''url\(\s*['"]?#([^)\s'"]+)['"]?\s*\)''', caseSensitive: false);
  static final _svgHrefRefRx = RegExp(r'''\b(?:xlink:)?href\s*=\s*["']#([^"']+)["']''', caseSensitive: false);
  static final _svgGradStripAttrsRx = RegExp(
    r'''\s+(?:id|x1|y1|x2|y2|gradientUnits)\s*=\s*(?:"[^"]*"|'[^']*')''',
    caseSensitive: false,
  );
  static const _svgBoundShapeTags = {'path', 'rect', 'ellipse', 'circle', 'polygon', 'polyline'};

  static double? _parseUnitGradCoord(String? raw, double fallback) {
    if (raw == null) return fallback;
    final s = raw.trim();
    if (s.isEmpty) return fallback;
    if (s.endsWith('%')) {
      final v = double.tryParse(s.substring(0, s.length - 1).trim());
      return v == null || !v.isFinite ? null : v / 100.0;
    }
    final v = double.tryParse(s);
    return v == null || !v.isFinite ? null : v;
  }

  static double? _parseSvgPlainNum(String? raw, {double? fallback}) {
    if (raw == null) return fallback;
    var s = raw.trim();
    if (s.isEmpty) return fallback;
    if (s.endsWith('px')) s = s.substring(0, s.length - 2).trim();
    final v = double.tryParse(s);
    return v == null || !v.isFinite ? null : v;
  }

  static String _fmtSvgNum(double v) {
    final r = double.parse(v.toStringAsFixed(3));
    if (r == 0) return '0';
    final s = r.toString();
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  static List<({int start, int end, String attrPart, String inner})> _findPairedLinearGradients(String markup) {
    final out = <({int start, int end, String attrPart, String inner})>[];
    var cursor = 0;
    while (cursor < markup.length) {
      final open = _svgLinearGradOpenRx.firstMatch(markup.substring(cursor));
      if (open == null) break;
      final start = cursor + open.start;
      final openEnd = cursor + open.end;
      final rawAttrs = open[1]!;
      // Self-closing `<linearGradient id="alias" href="#base"/>` has no body;
      // advance past it so it never consumes a following `</linearGradient>`.
      if (rawAttrs.trimRight().endsWith('/')) {
        cursor = openEnd;
        continue;
      }
      final close = _svgLinearGradCloseRx.firstMatch(markup.substring(openEnd));
      if (close == null) break;
      final closeStart = openEnd + close.start;
      final closeEnd = openEnd + close.end;
      // Guard against malformed unclosed `<linearGradient>` swallowing a later sibling.
      final nestedOpen = _svgLinearGradOpenRx.firstMatch(markup.substring(openEnd, closeStart));
      if (nestedOpen != null) {
        cursor = openEnd + nestedOpen.start;
        continue;
      }
      out.add((start: start, end: closeEnd, attrPart: rawAttrs, inner: markup.substring(openEnd, closeStart)));
      cursor = closeEnd;
    }
    return out;
  }

  /// SVG 1.1 §13.2.2 normalization for `flutter_svg` (`vector_graphics_compiler`):
  /// `flutter_svg` scales diagonal `objectBoundingBox` `<linearGradient>`
  /// endpoints directly by `(W, H)` without transforming the iso-color normal,
  /// skewing the gradient angle on non-square shapes. Rewrites eligible
  /// diagonal `objectBoundingBox` gradients to mathematically equivalent
  /// `gradientUnits="userSpaceOnUse"` per referencing shape bounding box.
  static String _normalizeDiagonalSvgGradients(String markup) {
    if (!markup.contains('linearGradient') && !markup.contains('lineargradient')) return markup;
    final gradMatches = _findPairedLinearGradients(markup);
    if (gradMatches.isEmpty) return markup;

    final existingIds = <String>{
      for (final m in _Images._svgIdAttr.allMatches(markup))
        if ((m[1] ?? m[2]) case final id? when id.isNotEmpty) id,
    };

    final candidates =
        <
          String,
          ({
            int start,
            int end,
            String attrPart,
            String inner,
            double x1,
            double y1,
            double dx,
            double dy,
          })
        >{};
    final duplicateIds = <String>{};

    for (final gm in gradMatches) {
      final attrPart = gm.attrPart;
      final inner = gm.inner;
      final attrs = <String, String>{};
      for (final am in _svgAttrRx.allMatches(attrPart)) {
        attrs[am[2]!.toLowerCase()] = am[5]!;
      }
      final id = attrs['id']?.trim();
      if (id == null || id.isEmpty) continue;
      if (candidates.containsKey(id)) {
        duplicateIds.add(id);
        continue;
      }
      if (attrs.containsKey('gradienttransform') ||
          attrs.containsKey('href') ||
          attrs.containsKey('xlink:href')) {
        continue;
      }
      final units = attrs['gradientunits']?.trim();
      if (units != null && units.isNotEmpty && units != 'objectBoundingBox') continue;
      final x1 = _parseUnitGradCoord(attrs['x1'], 0.0);
      final y1 = _parseUnitGradCoord(attrs['y1'], 0.0);
      final x2 = _parseUnitGradCoord(attrs['x2'], 1.0);
      final y2 = _parseUnitGradCoord(attrs['y2'], 0.0);
      if (x1 == null || y1 == null || x2 == null || y2 == null) continue;
      final dx = x2 - x1;
      final dy = y2 - y1;
      if (dx.abs() <= 1e-6 || dy.abs() <= 1e-6) continue;
      candidates[id] = (
        start: gm.start,
        end: gm.end,
        attrPart: attrPart,
        inner: inner,
        x1: x1,
        y1: y1,
        dx: dx,
        dy: dy,
      );
    }
    for (final dup in duplicateIds) {
      candidates.remove(dup);
    }
    if (candidates.isEmpty) return markup;

    final unrewritten = <String>{};
    // Per gradient id -> list of rewritable `url(#id)` spans and their computed userSpace coords.
    final rewritesByGrad =
        <
          String,
          List<
            ({
              int urlStart,
              int urlEnd,
              String coordKey,
              double ux1,
              double uy1,
              double ux2,
              double uy2,
            })
          >
        >{};

    for (final tm in _svgOpenTagRx.allMatches(markup)) {
      final tagLower = tm[1]!.toLowerCase();
      final attrPart = tm[2]!;
      final attrBase = tm.start + 1 + tm[1]!.length;

      for (final hm in _svgHrefRefRx.allMatches(attrPart)) {
        final target = hm[1]!;
        if (candidates.containsKey(target)) unrewritten.add(target);
      }

      if (!attrPart.contains('url(') && !attrPart.contains('URL(')) continue;
      final urlMatches = _svgUrlRefRx.allMatches(attrPart).toList();
      if (urlMatches.isEmpty) continue;

      final isShape = _svgBoundShapeTags.contains(tagLower);
      (double, double, double, double)? bounds;
      var boundsComputed = false;
      Map<String, String>? tagAttrs;

      for (final um in urlMatches) {
        final target = um[1]!;
        final g = candidates[target];
        if (g == null) continue;
        if (!isShape) {
          unrewritten.add(target);
          continue;
        }
        if (!boundsComputed) {
          boundsComputed = true;
          tagAttrs = <String, String>{
            for (final am in _svgAttrRx.allMatches(attrPart)) am[2]!.toLowerCase(): am[5]!,
          };
          bounds = _svgShapeBounds(tagLower, tagAttrs);
        }
        if (bounds == null) {
          unrewritten.add(target);
          continue;
        }
        final (bx, by, w, h) = bounds;
        final maxDim = math.max(w, h);
        if (w <= 1e-6 || h <= 1e-6 || maxDim <= 1e-6 || (w - h).abs() / maxDim < 0.05) {
          unrewritten.add(target);
          continue;
        }
        final s = g.dx * g.dx + g.dy * g.dy;
        final a = g.dx / w;
        final b = g.dy / h;
        final denom = a * a + b * b;
        if (denom <= 1e-18 || !denom.isFinite) {
          unrewritten.add(target);
          continue;
        }
        final ux1 = bx + w * g.x1;
        final uy1 = by + h * g.y1;
        final ux2 = ux1 + (s * a) / denom;
        final uy2 = uy1 + (s * b) / denom;
        if (!ux1.isFinite || !uy1.isFinite || !ux2.isFinite || !uy2.isFinite) {
          unrewritten.add(target);
          continue;
        }
        final coordKey = '${_fmtSvgNum(ux1)}|${_fmtSvgNum(uy1)}|${_fmtSvgNum(ux2)}|${_fmtSvgNum(uy2)}';
        (rewritesByGrad[target] ??= []).add((
          urlStart: attrBase + um.start,
          urlEnd: attrBase + um.end,
          coordKey: coordKey,
          ux1: ux1,
          uy1: uy1,
          ux2: ux2,
          uy2: uy2,
        ));
      }
    }

    if (rewritesByGrad.isEmpty) return markup;

    String claimGradId(String base) {
      for (var i = 1; ; i++) {
        final cand = '${base}_u$i';
        if (existingIds.add(cand)) return cand;
      }
    }

    String buildUserGrad(
      String attrPart,
      String inner,
      String id,
      double ux1,
      double uy1,
      double ux2,
      double uy2,
    ) {
      final rest = attrPart.replaceAll(_svgGradStripAttrsRx, '');
      return '<linearGradient id="$id" gradientUnits="userSpaceOnUse" '
          'x1="${_fmtSvgNum(ux1)}" y1="${_fmtSvgNum(uy1)}" '
          'x2="${_fmtSvgNum(ux2)}" y2="${_fmtSvgNum(uy2)}"$rest>$inner</linearGradient>';
    }

    final edits = <({int start, int end, String replacement})>[];

    for (final entry in rewritesByGrad.entries) {
      final origId = entry.key;
      final g = candidates[origId]!;
      final refs = entry.value;
      final keepOrig = unrewritten.contains(origId);

      // Deduplicate rewritten gradients by exact `(ux1, uy1, ux2, uy2)` coords.
      final idByCoordKey = <String, String>{};
      final emittedGrads = <String>[];
      if (keepOrig) {
        emittedGrads.add(markup.substring(g.start, g.end));
      }
      for (final ref in refs) {
        final assignedId = idByCoordKey.putIfAbsent(ref.coordKey, () {
          final useId = (!keepOrig && idByCoordKey.isEmpty) ? origId : claimGradId(origId);
          emittedGrads.add(buildUserGrad(g.attrPart, g.inner, useId, ref.ux1, ref.uy1, ref.ux2, ref.uy2));
          return useId;
        });
        if (assignedId != origId) {
          edits.add((start: ref.urlStart, end: ref.urlEnd, replacement: 'url(#$assignedId)'));
        }
      }
      edits.add((start: g.start, end: g.end, replacement: emittedGrads.join()));
    }

    if (edits.isEmpty) return markup;
    edits.sort((a, b) => b.start.compareTo(a.start));
    var out = markup;
    for (final e in edits) {
      out = out.replaceRange(e.start, e.end, e.replacement);
    }
    return out;
  }

  /// Computes the tight local bounding box `(minX, minY, width, height)` for an
  /// SVG geometric shape tag, or null if unsupported or non-numeric.
  static (double, double, double, double)? _svgShapeBounds(String tagLower, Map<String, String> attrs) {
    switch (tagLower) {
      case 'rect':
        final x = _parseSvgPlainNum(attrs['x'], fallback: 0.0);
        final y = _parseSvgPlainNum(attrs['y'], fallback: 0.0);
        final w = _parseSvgPlainNum(attrs['width']);
        final h = _parseSvgPlainNum(attrs['height']);
        if (x == null || y == null || w == null || h == null || w <= 0 || h <= 0) return null;
        return (x, y, w, h);
      case 'circle':
        final cx = _parseSvgPlainNum(attrs['cx'], fallback: 0.0);
        final cy = _parseSvgPlainNum(attrs['cy'], fallback: 0.0);
        final r = _parseSvgPlainNum(attrs['r']);
        if (cx == null || cy == null || r == null || r <= 0) return null;
        return (cx - r, cy - r, 2 * r, 2 * r);
      case 'ellipse':
        final cx = _parseSvgPlainNum(attrs['cx'], fallback: 0.0);
        final cy = _parseSvgPlainNum(attrs['cy'], fallback: 0.0);
        final rx = _parseSvgPlainNum(attrs['rx']);
        final ry = _parseSvgPlainNum(attrs['ry']);
        if (cx == null || cy == null || rx == null || ry == null || rx <= 0 || ry <= 0) return null;
        return (cx - rx, cy - ry, 2 * rx, 2 * ry);
      case 'polygon' || 'polyline':
        final raw = attrs['points'];
        if (raw == null || raw.trim().isEmpty) return null;
        final nums = <double>[];
        for (final m in RegExp(r'[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?').allMatches(raw)) {
          final v = double.tryParse(m[0]!);
          if (v == null || !v.isFinite) return null;
          nums.add(v);
        }
        if (nums.length < 4 || nums.length.isOdd) return null;
        var minX = double.infinity, minY = double.infinity;
        var maxX = -double.infinity, maxY = -double.infinity;
        for (var i = 0; i < nums.length; i += 2) {
          final x = nums[i], y = nums[i + 1];
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
        return (minX, minY, maxX - minX, maxY - minY);
      case 'path':
        final d = attrs['d'];
        if (d == null || d.trim().isEmpty) return null;
        return _svgPathBounds(d);
      default:
        return null;
    }
  }

  /// Exact tight bounding box `(minX, minY, width, height)` of an SVG 1.1 path
  /// `d` string, including exact cubic/quadratic Bezier and elliptical arc
  /// extrema. Returns null on malformed or unsupported input.
  static (double, double, double, double)? _svgPathBounds(String d) {
    var pos = 0;
    final len = d.length;

    void skipSep() {
      while (pos < len) {
        final c = d.codeUnitAt(pos);
        if (c <= 32 || c == 44 /* , */) {
          pos++;
        } else {
          break;
        }
      }
    }

    bool hasNumStart() {
      skipSep();
      if (pos >= len) return false;
      final c = d.codeUnitAt(pos);
      return (c >= 48 && c <= 57) || c == 43 /* + */ || c == 45 /* - */ || c == 46 /* . */;
    }

    double? readNum() {
      skipSep();
      if (pos >= len) return null;
      final start = pos;
      if (d.codeUnitAt(pos) == 43 || d.codeUnitAt(pos) == 45) pos++;
      var hasDigits = false;
      while (pos < len && d.codeUnitAt(pos) >= 48 && d.codeUnitAt(pos) <= 57) {
        hasDigits = true;
        pos++;
      }
      if (pos < len && d.codeUnitAt(pos) == 46 /* . */) {
        pos++;
        while (pos < len && d.codeUnitAt(pos) >= 48 && d.codeUnitAt(pos) <= 57) {
          hasDigits = true;
          pos++;
        }
      }
      if (!hasDigits) return null;
      if (pos < len && (d.codeUnitAt(pos) == 101 /* e */ || d.codeUnitAt(pos) == 69 /* E */)) {
        final expStart = pos;
        pos++;
        if (pos < len && (d.codeUnitAt(pos) == 43 || d.codeUnitAt(pos) == 45)) pos++;
        var expDigits = false;
        while (pos < len && d.codeUnitAt(pos) >= 48 && d.codeUnitAt(pos) <= 57) {
          expDigits = true;
          pos++;
        }
        if (!expDigits) pos = expStart;
      }
      final v = double.tryParse(d.substring(start, pos));
      return v == null || !v.isFinite ? null : v;
    }

    bool? readFlag() {
      skipSep();
      if (pos >= len) return null;
      final c = d.codeUnitAt(pos);
      if (c == 48 /* 0 */) {
        pos++;
        return false;
      }
      if (c == 49 /* 1 */) {
        pos++;
        return true;
      }
      return null;
    }

    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    var anyPoint = false;
    void addPt(double x, double y) {
      anyPoint = true;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }

    void addQuad(double x0, double y0, double x1, double y1, double x2, double y2) {
      addPt(x0, y0);
      addPt(x2, y2);
      double evalQ(double p0, double p1, double p2, double t) {
        final u = 1 - t;
        return u * u * p0 + 2 * u * t * p1 + t * t * p2;
      }

      for (final (p0, p1, p2) in [(x0, x1, x2), (y0, y1, y2)]) {
        final den = p0 - 2 * p1 + p2;
        if (den.abs() > 1e-12) {
          final t = (p0 - p1) / den;
          if (t > 0 && t < 1) addPt(evalQ(x0, x1, x2, t), evalQ(y0, y1, y2, t));
        }
      }
    }

    void addCubic(double x0, double y0, double x1, double y1, double x2, double y2, double x3, double y3) {
      addPt(x0, y0);
      addPt(x3, y3);
      double evalC(double p0, double p1, double p2, double p3, double t) {
        final u = 1 - t;
        return u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3;
      }

      void checkAxis(double p0, double p1, double p2, double p3) {
        final a = -p0 + 3 * p1 - 3 * p2 + p3;
        final b = 2 * (p0 - 2 * p1 + p2);
        final c = p1 - p0;
        if (a.abs() < 1e-12) {
          if (b.abs() > 1e-12) {
            final t = -c / b;
            if (t > 0 && t < 1) addPt(evalC(x0, x1, x2, x3, t), evalC(y0, y1, y2, y3, t));
          }
          return;
        }
        final disc = b * b - 4 * a * c;
        if (disc < 0) return;
        final sq = math.sqrt(disc);
        for (final t in [(-b - sq) / (2 * a), (-b + sq) / (2 * a)]) {
          if (t > 0 && t < 1) addPt(evalC(x0, x1, x2, x3, t), evalC(y0, y1, y2, y3, t));
        }
      }

      checkAxis(x0, x1, x2, x3);
      checkAxis(y0, y1, y2, y3);
    }

    void addArc(
      double x1,
      double y1,
      double rxIn,
      double ryIn,
      double phiDeg,
      bool largeArc,
      bool sweep,
      double x2,
      double y2,
    ) {
      addPt(x1, y1);
      addPt(x2, y2);
      if ((x1 - x2).abs() <= 1e-12 && (y1 - y2).abs() <= 1e-12) return;
      var rx = rxIn.abs(), ry = ryIn.abs();
      if (rx <= 1e-12 || ry <= 1e-12) return;
      final phi = phiDeg * math.pi / 180.0;
      final cosPhi = math.cos(phi), sinPhi = math.sin(phi);
      final dx2 = (x1 - x2) / 2, dy2 = (y1 - y2) / 2;
      final x1p = cosPhi * dx2 + sinPhi * dy2;
      final y1p = -sinPhi * dx2 + cosPhi * dy2;
      final lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
      if (lambda > 1.0) {
        final scale = math.sqrt(lambda);
        rx *= scale;
        ry *= scale;
      }
      final rx2 = rx * rx, ry2 = ry * ry;
      final x1p2 = x1p * x1p, y1p2 = y1p * y1p;
      final den = rx2 * y1p2 + ry2 * x1p2;
      final num = math.max(0.0, rx2 * ry2 - den);
      final coef = (largeArc == sweep ? -1.0 : 1.0) * (den > 1e-18 ? math.sqrt(num / den) : 0.0);
      final cxp = coef * (rx * y1p) / ry;
      final cyp = coef * -(ry * x1p) / rx;
      final cx = cosPhi * cxp - sinPhi * cyp + (x1 + x2) / 2;
      final cy = sinPhi * cxp + cosPhi * cyp + (y1 + y2) / 2;

      double vecAngle(double ux, double uy, double vx, double vy) {
        final mag = math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
        if (mag <= 1e-18) return 0.0;
        final cosA = ((ux * vx + uy * vy) / mag).clamp(-1.0, 1.0);
        final ang = math.acos(cosA);
        return (ux * vy - uy * vx) < 0 ? -ang : ang;
      }

      final ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry;
      final vx = (-x1p - cxp) / rx, vy = (-y1p - cyp) / ry;
      final theta1 = vecAngle(1.0, 0.0, ux, uy);
      var dTheta = vecAngle(ux, uy, vx, vy);
      if (!sweep && dTheta > 0) dTheta -= 2 * math.pi;
      if (sweep && dTheta < 0) dTheta += 2 * math.pi;

      const twoPi = 2 * math.pi;
      final tx = math.atan2(-ry * sinPhi, rx * cosPhi);
      final ty = math.atan2(ry * cosPhi, rx * sinPhi);
      for (final alpha in [tx, tx + math.pi, ty, ty + math.pi]) {
        final inside = dTheta > 0
            ? (((alpha - theta1) % twoPi + twoPi) % twoPi) < dTheta
            : (((theta1 - alpha) % twoPi + twoPi) % twoPi) < -dTheta;
        if (inside) {
          final ca = math.cos(alpha), sa = math.sin(alpha);
          addPt(cx + rx * cosPhi * ca - ry * sinPhi * sa, cy + rx * sinPhi * ca + ry * cosPhi * sa);
        }
      }
    }

    var cx = 0.0, cy = 0.0;
    var sx = 0.0, sy = 0.0;
    var lastCtrlX = 0.0, lastCtrlY = 0.0;
    var prevCmd = '';
    var cmd = '';

    while (true) {
      skipSep();
      if (pos >= len) break;
      final ch = d.codeUnitAt(pos);
      final isLetter = (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122);
      if (isLetter) {
        cmd = d[pos++];
      } else if (cmd.isEmpty) {
        return null;
      } else if (cmd == 'M') {
        cmd = 'L';
      } else if (cmd == 'm') {
        cmd = 'l';
      }

      final rel = cmd.codeUnitAt(0) >= 97;
      final up = cmd.toUpperCase();
      switch (up) {
        case 'M':
          final x = readNum(), y = readNum();
          if (x == null || y == null) return null;
          cx = rel ? cx + x : x;
          cy = rel ? cy + y : y;
          sx = cx;
          sy = cy;
          addPt(cx, cy);
          prevCmd = 'M';
          while (hasNumStart()) {
            final lx = readNum(), ly = readNum();
            if (lx == null || ly == null) return null;
            cx = rel ? cx + lx : lx;
            cy = rel ? cy + ly : ly;
            addPt(cx, cy);
            prevCmd = 'L';
          }
        case 'L':
          do {
            final x = readNum(), y = readNum();
            if (x == null || y == null) return null;
            cx = rel ? cx + x : x;
            cy = rel ? cy + y : y;
            addPt(cx, cy);
            prevCmd = 'L';
          } while (hasNumStart());
        case 'H':
          do {
            final x = readNum();
            if (x == null) return null;
            cx = rel ? cx + x : x;
            addPt(cx, cy);
            prevCmd = 'H';
          } while (hasNumStart());
        case 'V':
          do {
            final y = readNum();
            if (y == null) return null;
            cy = rel ? cy + y : y;
            addPt(cx, cy);
            prevCmd = 'V';
          } while (hasNumStart());
        case 'Z':
          cx = sx;
          cy = sy;
          prevCmd = 'Z';
          cmd = '';
        case 'C':
          do {
            final x1 = readNum(), y1 = readNum();
            final x2 = readNum(), y2 = readNum();
            final x = readNum(), y = readNum();
            if (x1 == null || y1 == null || x2 == null || y2 == null || x == null || y == null) return null;
            final ax1 = rel ? cx + x1 : x1, ay1 = rel ? cy + y1 : y1;
            final ax2 = rel ? cx + x2 : x2, ay2 = rel ? cy + y2 : y2;
            final ax = rel ? cx + x : x, ay = rel ? cy + y : y;
            addCubic(cx, cy, ax1, ay1, ax2, ay2, ax, ay);
            lastCtrlX = ax2;
            lastCtrlY = ay2;
            cx = ax;
            cy = ay;
            prevCmd = 'C';
          } while (hasNumStart());
        case 'S':
          do {
            final x2 = readNum(), y2 = readNum();
            final x = readNum(), y = readNum();
            if (x2 == null || y2 == null || x == null || y == null) return null;
            final ax1 = (prevCmd == 'C' || prevCmd == 'S') ? 2 * cx - lastCtrlX : cx;
            final ay1 = (prevCmd == 'C' || prevCmd == 'S') ? 2 * cy - lastCtrlY : cy;
            final ax2 = rel ? cx + x2 : x2, ay2 = rel ? cy + y2 : y2;
            final ax = rel ? cx + x : x, ay = rel ? cy + y : y;
            addCubic(cx, cy, ax1, ay1, ax2, ay2, ax, ay);
            lastCtrlX = ax2;
            lastCtrlY = ay2;
            cx = ax;
            cy = ay;
            prevCmd = 'S';
          } while (hasNumStart());
        case 'Q':
          do {
            final x1 = readNum(), y1 = readNum();
            final x = readNum(), y = readNum();
            if (x1 == null || y1 == null || x == null || y == null) return null;
            final ax1 = rel ? cx + x1 : x1, ay1 = rel ? cy + y1 : y1;
            final ax = rel ? cx + x : x, ay = rel ? cy + y : y;
            addQuad(cx, cy, ax1, ay1, ax, ay);
            lastCtrlX = ax1;
            lastCtrlY = ay1;
            cx = ax;
            cy = ay;
            prevCmd = 'Q';
          } while (hasNumStart());
        case 'T':
          do {
            final x = readNum(), y = readNum();
            if (x == null || y == null) return null;
            final ax1 = (prevCmd == 'Q' || prevCmd == 'T') ? 2 * cx - lastCtrlX : cx;
            final ay1 = (prevCmd == 'Q' || prevCmd == 'T') ? 2 * cy - lastCtrlY : cy;
            final ax = rel ? cx + x : x, ay = rel ? cy + y : y;
            addQuad(cx, cy, ax1, ay1, ax, ay);
            lastCtrlX = ax1;
            lastCtrlY = ay1;
            cx = ax;
            cy = ay;
            prevCmd = 'T';
          } while (hasNumStart());
        case 'A':
          do {
            final rx = readNum(), ry = readNum(), rot = readNum();
            final la = readFlag(), sw = readFlag();
            final x = readNum(), y = readNum();
            if (rx == null || ry == null || rot == null || la == null || sw == null || x == null || y == null) {
              return null;
            }
            final ax = rel ? cx + x : x, ay = rel ? cy + y : y;
            addArc(cx, cy, rx, ry, rot, la, sw, ax, ay);
            cx = ax;
            cy = ay;
            prevCmd = 'A';
          } while (hasNumStart());
        default:
          return null;
      }
    }
    if (!anyPoint) return null;
    return (minX, minY, maxX - minX, maxY - minY);
  }
}
