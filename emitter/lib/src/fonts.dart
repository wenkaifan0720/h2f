import 'dart:io';
import 'dart:typed_data';

/// A variable font's axes: tag → (min, default, max). Empty for a static
/// font or a file that cannot be read. A collection (`.ttc`) is read at its
/// first font.
Map<String, (double, double, double)> fontAxes(String path) => _axes[path] ??= _read(path);

final _axes = <String, Map<String, (double, double, double)>>{};

Map<String, (double, double, double)> _read(String path) {
  try {
    final b = ByteData.sublistView(File(path).readAsBytesSync());
    var base = 0;
    if (b.getUint32(0) == 0x74746366) base = b.getUint32(12); // 'ttcf'
    final tables = b.getUint16(base + 4);
    for (var i = 0; i < tables; i++) {
      final rec = base + 12 + 16 * i;
      if (b.getUint32(rec) != 0x66766172) continue; // 'fvar'
      final fvar = b.getUint32(rec + 8);
      final axesAt = fvar + b.getUint16(fvar + 4);
      final count = b.getUint16(fvar + 8), size = b.getUint16(fvar + 10);
      double fixed(int at) => b.getInt32(at) / 65536;
      return {
        for (var a = 0; a < count; a++)
          String.fromCharCodes([for (var k = 0; k < 4; k++) b.getUint8(axesAt + a * size + k)]): (
            fixed(axesAt + a * size + 4),
            fixed(axesAt + a * size + 8),
            fixed(axesAt + a * size + 12),
          ),
      };
    }
  } on Object {
    // Unreadable: no axes.
  }
  return const {};
}

/// A face's vertical metrics in font units: units per em, the `hhea`
/// ascender, descender (negative) and line gap -- what Chrome on macOS reads
/// through CoreText -- the OS/2 x-height and average advance (0 where the
/// face has none) and the `head` box's width.
typedef FontMetrics = ({int upem, int ascent, int descent, int lineGap, int xHeight, int avgWidth, int boxWidth});

FontMetrics? fontMetrics(String path) =>
    _metrics.containsKey(path) ? _metrics[path] : (_metrics[path] = _readMetrics(path));

final _metrics = <String, FontMetrics?>{};

typedef _TrackTable = ({int upem, List<double> sizes, List<double> values});

final _tracking = <String, _TrackTable?>{};

/// Additional horizontal tracking in CSS pixels from a font's AAT `trak`
/// table (track `0.0`, linearly interpolated between size stops), or `0` where
/// the font has no `trak` table. CoreText (Chrome on macOS) applies `trak`
/// automatically (notably on `.SF NS`), whereas Skia/HarfBuzz in Flutter skips
/// AAT tracking because it shapes without a point-size (`ptem = 0`).
double fontTracking(String path, double size) {
  if (size <= 0 || !size.isFinite) return 0;
  final _TrackTable? t;
  if (_tracking.containsKey(path)) {
    t = _tracking[path];
  } else {
    final file = File(path);
    if (!file.existsSync()) return 0;
    t = _tracking[path] = _readTracking(file);
  }
  if (t == null || t.sizes.isEmpty) return 0;
  final sizes = t.sizes, values = t.values;
  final double units;
  if (size <= sizes.first) {
    units = values.first;
  } else if (size >= sizes.last) {
    units = values.last;
  } else {
    var i = 0;
    while (i + 1 < sizes.length - 1 && sizes[i + 1] < size) {
      i++;
    }
    final lo = sizes[i], hi = sizes[i + 1];
    final frac = hi > lo ? (size - lo) / (hi - lo) : 0.0;
    units = values[i] + frac * (values[i + 1] - values[i]);
  }
  return units == 0 ? 0 : units * size / t.upem;
}

_TrackTable? _readTracking(File file) {
  try {
    final b = ByteData.sublistView(file.readAsBytesSync());
    final len = b.lengthInBytes;
    if (len < 12) return null;
    var base = 0;
    if (b.getUint32(0) == 0x74746366) {
      // 'ttcf' TrueType collection: read the first face offset.
      if (len < 16 || b.getUint32(8) == 0) return null;
      base = b.getUint32(12);
    }
    if (base > len - 12) return null;
    final tables = b.getUint16(base + 4);
    if (base + 12 + tables * 16 > len) return null;
    int? head, headLen, trak, trakLen;
    for (var i = 0; i < tables; i++) {
      final rec = base + 12 + 16 * i;
      switch (b.getUint32(rec)) {
        case 0x68656164: // 'head'
          head = b.getUint32(rec + 8);
          headLen = b.getUint32(rec + 12);
        case 0x7472616B: // 'trak'
          trak = b.getUint32(rec + 8);
          trakLen = b.getUint32(rec + 12);
      }
    }
    if (head == null || headLen == null || trak == null || trakLen == null) return null;
    if (headLen < 20 || head > len - headLen) return null;
    if (trakLen < 12 || trak > len - trakLen) return null;
    // OpenType spec: head.unitsPerEm must be in [16, 16384].
    final upem = b.getUint16(head + 18);
    if (upem < 16 || upem > 16384) return null;
    if (b.getUint32(trak) != 0x00010000 || b.getUint16(trak + 4) != 0) return null;
    final horizOffset = b.getUint16(trak + 6);
    if (horizOffset < 12 || horizOffset > trakLen - 8) return null;
    final h = trak + horizOffset;
    final nTracks = b.getUint16(h);
    final nSizes = b.getUint16(h + 2);
    final sizeTableOffset = b.getUint32(h + 4);
    if (nTracks == 0 || nSizes == 0) return null;
    final trackDataEnd = horizOffset + 8 + nTracks * 8;
    if (trackDataEnd > trakLen) return null;
    if (sizeTableOffset < 12 || sizeTableOffset > trakLen - nSizes * 4) return null;
    bool overlaps(int a0, int a1, int b0, int b1) => a0 < b1 && b0 < a1;
    final sizeTableEnd = sizeTableOffset + nSizes * 4;
    if (overlaps(sizeTableOffset, sizeTableEnd, horizOffset, trackDataEnd)) return null;

    int? exactOff;
    int? negTrack, negOff, posTrack, posOff;
    for (var i = 0; i < nTracks; i++) {
      final entry = h + 8 + i * 8;
      final track = b.getInt32(entry);
      final off = b.getUint16(entry + 6);
      if (track == 0) {
        exactOff = off;
        break;
      } else if (track < 0 && (negTrack == null || track > negTrack)) {
        negTrack = track;
        negOff = off;
      } else if (track > 0 && (posTrack == null || track < posTrack)) {
        posTrack = track;
        posOff = off;
      }
    }

    final tLen = trakLen;
    bool validValues(int off) {
      if (off < 12 || off > tLen - nSizes * 2) return false;
      final end = off + nSizes * 2;
      return !overlaps(off, end, horizOffset, trackDataEnd) && !overlaps(off, end, sizeTableOffset, sizeTableEnd);
    }

    List<double>? values;
    if (exactOff != null) {
      if (!validValues(exactOff)) return null;
      values = [for (var i = 0; i < nSizes; i++) b.getInt16(trak + exactOff + i * 2).toDouble()];
    } else if (negTrack != null && negOff != null && posTrack != null && posOff != null) {
      if (!validValues(negOff) || !validValues(posOff)) return null;
      if (negOff != posOff && overlaps(negOff, negOff + nSizes * 2, posOff, posOff + nSizes * 2)) return null;
      final frac = -negTrack / (posTrack - negTrack);
      values = [
        for (var i = 0; i < nSizes; i++)
          b.getInt16(trak + negOff + i * 2) +
              frac * (b.getInt16(trak + posOff + i * 2) - b.getInt16(trak + negOff + i * 2)),
      ];
    } else {
      return null;
    }

    final sizes = [for (var i = 0; i < nSizes; i++) b.getInt32(trak + sizeTableOffset + i * 4) / 65536.0];
    var sorted = true;
    for (var i = 1; i < nSizes; i++) {
      if (sizes[i] < sizes[i - 1]) {
        sorted = false;
        break;
      }
    }
    if (!sorted) {
      final order = [for (var i = 0; i < nSizes; i++) i]..sort((a, b) => sizes[a].compareTo(sizes[b]));
      return (
        upem: upem,
        sizes: [for (final i in order) sizes[i]],
        values: [for (final i in order) values[i]],
      );
    }
    return (upem: upem, sizes: sizes, values: values);
  } on Object {
    return null;
  }
}

FontMetrics? _readMetrics(String path) {
  try {
    final b = ByteData.sublistView(File(path).readAsBytesSync());
    var base = 0;
    if (b.getUint32(0) == 0x74746366) base = b.getUint32(12); // 'ttcf'
    final tables = b.getUint16(base + 4);
    int? head, hhea, os2;
    for (var i = 0; i < tables; i++) {
      final rec = base + 12 + 16 * i;
      switch (b.getUint32(rec)) {
        case 0x68656164: // 'head'
          head = b.getUint32(rec + 8);
        case 0x68686561: // 'hhea'
          hhea = b.getUint32(rec + 8);
        case 0x4F532F32: // 'OS/2'
          os2 = b.getUint32(rec + 8);
      }
    }
    if (head == null || hhea == null) return null;
    return (
      upem: b.getUint16(head + 18),
      ascent: b.getInt16(hhea + 4),
      descent: b.getInt16(hhea + 6),
      lineGap: b.getInt16(hhea + 8),
      xHeight: os2 != null && b.getUint16(os2) >= 2 ? b.getInt16(os2 + 86) : 0,
      avgWidth: os2 != null ? b.getInt16(os2 + 2) : 0,
      boxWidth: b.getInt16(head + 40) - b.getInt16(head + 36),
    );
  } on Object {
    return null;
  }
}

/// The advance of [codePoint] in font units, from the face's `cmap` and
/// `hmtx` (its default instance), and the units per em; null where the
/// face does not map it or cannot be read.
(int, int)? glyphAdvance(String path, int codePoint) =>
    _advances.putIfAbsent('$path#$codePoint', () => _readAdvance(path, codePoint));

final _advances = <String, (int, int)?>{};

(int, int)? _readAdvance(String path, int cp) {
  try {
    final b = ByteData.sublistView(File(path).readAsBytesSync());
    var base = 0;
    if (b.getUint32(0) == 0x74746366) base = b.getUint32(12); // 'ttcf'
    final tables = b.getUint16(base + 4);
    final at = <int, int>{};
    for (var i = 0; i < tables; i++) {
      final rec = base + 12 + 16 * i;
      at[b.getUint32(rec)] = b.getUint32(rec + 8);
    }
    final head = at[0x68656164], hhea = at[0x68686561], hmtx = at[0x686D7478], cmap = at[0x636D6170];
    if (head == null || hhea == null || hmtx == null || cmap == null) return null;
    int? glyph;
    final n = b.getUint16(cmap + 2);
    for (var i = 0; i < n && glyph == null; i++) {
      final platform = b.getUint16(cmap + 4 + 8 * i), encoding = b.getUint16(cmap + 6 + 8 * i);
      if (!(platform == 0 || (platform == 3 && (encoding == 1 || encoding == 10)))) continue;
      final sub = cmap + b.getUint32(cmap + 8 + 8 * i);
      final format = b.getUint16(sub);
      if (format == 4) {
        final segs = b.getUint16(sub + 6) ~/ 2;
        final ends = sub + 14, starts = ends + 2 * segs + 2, deltas = starts + 2 * segs, offsets = deltas + 2 * segs;
        for (var s = 0; s < segs; s++) {
          if (b.getUint16(ends + 2 * s) < cp) continue;
          final start = b.getUint16(starts + 2 * s);
          if (start > cp) break;
          final ro = b.getUint16(offsets + 2 * s);
          if (ro == 0) {
            glyph = (cp + b.getInt16(deltas + 2 * s)) & 0xFFFF;
          } else {
            final g = b.getUint16(offsets + 2 * s + ro + 2 * (cp - start));
            glyph = g == 0 ? 0 : (g + b.getInt16(deltas + 2 * s)) & 0xFFFF;
          }
          break;
        }
      } else if (format == 12) {
        final groups = b.getUint32(sub + 12);
        for (var g = 0; g < groups; g++) {
          final r = sub + 16 + 12 * g;
          if (cp >= b.getUint32(r) && cp <= b.getUint32(r + 4)) {
            glyph = b.getUint32(r + 8) + cp - b.getUint32(r);
            break;
          }
        }
      }
    }
    if (glyph == null || glyph == 0) return null;
    final metrics = b.getUint16(hhea + 34);
    final adv = b.getUint16(hmtx + 4 * (glyph < metrics ? glyph : metrics - 1));
    return (adv, b.getUint16(head + 18));
  } on Object {
    return null;
  }
}

/// The advance of [codePoint], in ems, in a font whose file is not at hand (as
/// of Arial on Linux): by classes of characters what Arial has, and what is
/// drawn to its widths (Helvetica, Liberation Sans, Arimo), or a [mono] font;
/// a whole em where the glyph may be as wide as it is high.
double typicalAdvance(int codePoint, {bool mono = false}) {
  if (codePoint >= 0x530 && !_typicalAdvances.containsKey(codePoint)) return 1;
  if (mono) return 0.6;
  final char = String.fromCharCode(codePoint);
  return _typicalAdvances[codePoint] ?? (char == char.toLowerCase() ? 0.6 : 0.75);
}

final _typicalAdvances = <int, double>{
  for (final (em, chars) in const [
    (0.222, "'ijl\u{2018}\u{2019}"),
    (0.278, ' \u{A0}!,./:;I[\\]ft|\u{B7}'),
    (0.334, '()-`r{}\u{201C}\u{201D}'),
    (0.39, '"*\u{2022}'),
    (0.5, 'Jcksvxyz^'),
    (0.556, '#\$0123456789?L_abdeghnopqu\u{2013}\u{20AC}'),
    (0.584, '+<=>~'),
    (0.611, 'FTZ'),
    (0.667, '&ABEKPSVXY'),
    (0.722, 'CDHNRUw'),
    (0.778, 'GOQ'),
    (0.833, 'Mm'),
    (0.889, '%'),
    (0.944, 'W'),
    (1.015, '@'),
  ])
    for (final codePoint in chars.runes) codePoint: em,
};

/// Whether a CSS `font-family` list names a font whose glyphs all have one
/// advance.
bool isMonoFamily(String list) => _monoFamily.hasMatch(list);

final _monoFamily = RegExp(r'mono(?!t)|courier|consol|menlo|\bcode\b', caseSensitive: false);

/// The faces macOS has for a family a page names and does not load, which
/// Chrome takes from the system: the core web fonts, and the generic
/// families as Chrome on macOS resolves them (`monospace` is Courier: a
/// 16px span of it is 18 tall in Chrome, its rounded ascent and descent of
/// 16 with Blink's macOS 15% added over them; at 13px it is 12 over the
/// baseline and 3 under, where Courier New's would be 11 and 4). Each is
/// (file under /System/Library/Fonts, weight, style); a collection gives its
/// first face.
const systemFaces = <String, List<(String, String, String)>>{
  'arial': [
    ('Supplemental/Arial.ttf', '400', 'normal'),
    ('Supplemental/Arial Bold.ttf', '700', 'normal'),
    ('Supplemental/Arial Italic.ttf', '400', 'italic'),
    ('Supplemental/Arial Bold Italic.ttf', '700', 'italic'),
  ],
  'courier new': _courierNew,
  'monospace': _courier,
  'georgia': [
    ('Supplemental/Georgia.ttf', '400', 'normal'),
    ('Supplemental/Georgia Bold.ttf', '700', 'normal'),
    ('Supplemental/Georgia Italic.ttf', '400', 'italic'),
    ('Supplemental/Georgia Bold Italic.ttf', '700', 'italic'),
  ],
  'times new roman': [
    ('Supplemental/Times New Roman.ttf', '400', 'normal'),
    ('Supplemental/Times New Roman Bold.ttf', '700', 'normal'),
    ('Supplemental/Times New Roman Italic.ttf', '400', 'italic'),
    ('Supplemental/Times New Roman Bold Italic.ttf', '700', 'italic'),
  ],
  'verdana': [
    ('Supplemental/Verdana.ttf', '400', 'normal'),
    ('Supplemental/Verdana Bold.ttf', '700', 'normal'),
    ('Supplemental/Verdana Italic.ttf', '400', 'italic'),
    ('Supplemental/Verdana Bold Italic.ttf', '700', 'italic'),
  ],
  'tahoma': [('Supplemental/Tahoma.ttf', '400', 'normal'), ('Supplemental/Tahoma Bold.ttf', '700', 'normal')],
  'trebuchet ms': [
    ('Supplemental/Trebuchet MS.ttf', '400', 'normal'),
    ('Supplemental/Trebuchet MS Bold.ttf', '700', 'normal'),
    ('Supplemental/Trebuchet MS Italic.ttf', '400', 'italic'),
    ('Supplemental/Trebuchet MS Bold Italic.ttf', '700', 'italic'),
  ],
  'impact': [('Supplemental/Impact.ttf', '400', 'normal')],
  'comic sans ms': [
    ('Supplemental/Comic Sans MS.ttf', '400', 'normal'),
    ('Supplemental/Comic Sans MS Bold.ttf', '700', 'normal'),
  ],
  'helvetica': _helvetica,
  'sans-serif': _helvetica,
  'system-ui': _sfns,
  'blinkmacsystemfont': _sfns,
  'times': _times,
  'serif': _times,
  'menlo': _menlo,
  'monaco': [('Monaco.ttf', '400', 'normal')],
  'courier': _courier,
};

/// CSS generic and platform font-family keywords mapped to the macOS family
/// name Chrome resolves them to (matching `reader/src/build.ts`).
/// Note: Chrome on macOS does NOT resolve `-apple-system`, `ui-sans-serif`,
/// `ui-serif`, or `ui-monospace` — it skips them to the next fallback family.
const genericFontAliases = <String, String>{
  'blinkmacsystemfont': '.SF NS',
  'system-ui': '.SF NS',
  'sans-serif': 'Helvetica',
  'serif': 'Times',
  'monospace': 'Courier',
  'cursive': 'Apple Chancery',
  'fantasy': 'Papyrus',
};

/// Splits a CSS `font-family` list on top-level commas (outside quotes) and
/// returns each entry's unquoted name alongside whether it was quoted.
List<({String name, bool quoted})> parseFontFamilyList(String list) {
  final out = <({String name, bool quoted})>[];
  var start = 0;
  String? quote;
  for (var i = 0; i <= list.length; i++) {
    final ch = i < list.length ? list[i] : ',';
    if (quote != null) {
      if (ch == quote) quote = null;
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      continue;
    }
    if (ch == ',') {
      final raw = list.substring(start, i).trim();
      start = i + 1;
      if (raw.isEmpty) continue;
      final quoted =
          raw.length >= 2 && ((raw.startsWith('"') && raw.endsWith('"')) || (raw.startsWith("'") && raw.endsWith("'")));
      final name = quoted ? raw.substring(1, raw.length - 1) : raw;
      if (name.isNotEmpty) out.add((name: name, quoted: quoted));
    }
  }
  return out;
}

const _sfns = [
  ('SFNS.ttf', '1 1000', 'normal'),
  ('SFNSItalic.ttf', '1 1000', 'italic'),
];

const _helvetica = [
  ('Helvetica.ttc', '300', 'normal'),
  ('Helvetica.ttc', '300', 'italic'),
  ('Helvetica.ttc', '400', 'normal'),
  ('Helvetica.ttc', '400', 'italic'),
  ('Helvetica.ttc', '700', 'normal'),
  ('Helvetica.ttc', '700', 'italic'),
];

const _times = [
  ('Times.ttc', '400', 'normal'),
  ('Times.ttc', '400', 'italic'),
  ('Times.ttc', '700', 'normal'),
  ('Times.ttc', '700', 'italic'),
];

const _courier = [
  ('Courier.ttc', '400', 'normal'),
  ('Courier.ttc', '400', 'italic'),
  ('Courier.ttc', '700', 'normal'),
  ('Courier.ttc', '700', 'italic'),
];

const _menlo = [
  ('Menlo.ttc', '400', 'normal'),
  ('Menlo.ttc', '400', 'italic'),
  ('Menlo.ttc', '700', 'normal'),
  ('Menlo.ttc', '700', 'italic'),
];

const _courierNew = [
  ('Supplemental/Courier New.ttf', '400', 'normal'),
  ('Supplemental/Courier New Bold.ttf', '700', 'normal'),
  ('Supplemental/Courier New Italic.ttf', '400', 'italic'),
  ('Supplemental/Courier New Bold Italic.ttf', '700', 'italic'),
];

const systemFontsDir = '/System/Library/Fonts';

/// The family macOS names a [systemFaces] file by: `Supplemental/Arial
/// Bold.ttf` is Arial's, `Helvetica.ttc` Helvetica's. The platform's font
/// manager knows a family by that name, and not by a page's generic or
/// lower-case one (`sans-serif`, `helvetica`).
String systemFamilyOf(String file) {
  final stem = file
      .split('/')
      .last
      .replaceFirst(RegExp(r'\.(ttc|ttf|otf)$'), '')
      .replaceFirst(RegExp(r'( Bold)?( Italic)?$'), '');
  if (stem == 'SFNS' || stem == 'SFNSItalic') return '.SF NS';
  return stem;
}
