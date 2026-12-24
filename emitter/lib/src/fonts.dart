import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// A variable font's axes: tag → (min, default, max). Empty for a static
/// font or a file that cannot be read. A collection (`.ttc`) is read at its
/// first font unless [faceIndex] is given.
Map<String, (double, double, double)> fontAxes(String path, {int faceIndex = 0}) =>
    _tablesFor(path, faceIndex: faceIndex)?.axesMap ?? const {};

/// Whether [path] is readable and supports exact variation advance-width
/// metrics: true for static fonts (no `fvar`) and for variable fonts with a
/// valid OpenType `HVAR` table.
bool fontSupportsVariationMetrics(String path, {int faceIndex = 0}) {
  final t = _tablesFor(path, faceIndex: faceIndex);
  if (t == null) return false;
  return t.axes.isEmpty || t.hvar != null;
}

/// A face's vertical metrics in font units: units per em, the `hhea`
/// ascender, descender (negative) and line gap -- what Chrome on macOS reads
/// through CoreText -- the OS/2 x-height and average advance (0 where the
/// face has none) and the `head` box's width.
typedef FontMetrics = ({int upem, int ascent, int descent, int lineGap, int xHeight, int avgWidth, int boxWidth});

FontMetrics? fontMetrics(String path, {int faceIndex = 0}) => _tablesFor(path, faceIndex: faceIndex)?.metrics;

typedef _TrackTable = ({int upem, List<double> sizes, List<double> values});

/// Additional horizontal tracking in CSS pixels from a font's AAT `trak`
/// table (track `0.0`, linearly interpolated between size stops), or `0` where
/// the font has no `trak` table. CoreText (Chrome on macOS) applies `trak`
/// automatically (notably on `.SF NS`), whereas Skia/HarfBuzz in Flutter skips
/// AAT tracking because it shapes without a point-size (`ptem = 0`).
double fontTracking(String path, double size, {int faceIndex = 0}) {
  if (size <= 0 || !size.isFinite) return 0;
  final t = _tablesFor(path, faceIndex: faceIndex)?.tracking;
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

/// The advance of [codePoint] in font units, from the face's `cmap`, `hmtx`,
/// and (when [axes] moves a variable font away from its default instance)
/// OpenType `fvar`/`avar`/`HVAR` tables, paired with the units per em.
///
/// Returns `null` where the face does not map [codePoint], cannot be read, or
/// [axes] moves a non-default axis on a variable font lacking `HVAR`.
(int, int)? glyphAdvance(
  String path,
  int codePoint, {
  Map<String, double> axes = const {},
  int faceIndex = 0,
}) {
  final t = _tablesFor(path, faceIndex: faceIndex);
  if (t == null) return null;
  final adv = t.advanceUnits(codePoint, axes: axes);
  if (adv == null) return null;
  return (math.max(0, adv.round()), t.upem);
}

/// The advance of [codePoint] in ems (`(baseAdvance + delta) / upem`),
/// evaluating OpenType `fvar`/`avar`/`HVAR` deltas when [axes] moves a
/// variable font away from its default instance.
///
/// Returns `null` where the face does not map [codePoint], cannot be read, or
/// [axes] moves a non-default axis on a variable font lacking `HVAR`.
double? glyphAdvanceEm(
  String path,
  int codePoint, {
  Map<String, double> axes = const {},
  int faceIndex = 0,
}) {
  final t = _tablesFor(path, faceIndex: faceIndex);
  if (t == null) return null;
  final adv = t.advanceUnits(codePoint, axes: axes);
  if (adv == null) return null;
  return math.max(0.0, adv) / t.upem;
}

final _tablesCache = <String, _FontTables?>{};

_FontTables? _tablesFor(String path, {int faceIndex = 0}) {
  final key = faceIndex == 0 ? path : '$path#$faceIndex';
  if (_tablesCache.containsKey(key)) return _tablesCache[key];
  // Never cache a missing file as null so a font created later at the same
  // path loads cleanly.
  if (!File(path).existsSync()) return null;
  return _tablesCache[key] = _FontTables.load(path, faceIndex: faceIndex);
}

typedef _TableSlice = ({int offset, int length});
typedef _AxisDef = ({String tag, double min, double def, double max});
typedef _AvarSegment = ({double from, double to});

final class _FontTables {
  _FontTables._({
    required this.data,
    required this.upem,
    required this.numHMetrics,
    required this.hmtx,
    required this.cmapSubtables,
    required this.axes,
    required this.axesMap,
    required this.avarMaps,
    required this.hvar,
    required this.metrics,
    required this.tracking,
  });

  final ByteData data;
  final int upem;
  final int numHMetrics;
  final _TableSlice? hmtx;
  final List<({int format, int offset})> cmapSubtables;
  final List<_AxisDef> axes;
  final Map<String, (double, double, double)> axesMap;
  final List<List<_AvarSegment>>? avarMaps;
  final _HvarTable? hvar;
  final FontMetrics? metrics;
  final _TrackTable? tracking;

  final Map<int, int?> _gidCache = {};
  final Map<int, int?> _baseAdvCache = {};

  static _FontTables? load(String path, {int faceIndex = 0}) {
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      final b = ByteData.sublistView(file.readAsBytesSync());
      final len = b.lengthInBytes;
      if (len < 12) return null;
      var base = 0;
      if (b.getUint32(0) == 0x74746366) {
        // 'ttcf' TrueType collection.
        if (len < 16) return null;
        final numFonts = b.getUint32(8);
        if (numFonts == 0 || faceIndex < 0 || faceIndex >= numFonts) return null;
        if (12 + 4 * faceIndex + 4 > len) return null;
        base = b.getUint32(12 + 4 * faceIndex);
      }
      if (base > len - 12) return null;
      final numTables = b.getUint16(base + 4);
      if (base + 12 + numTables * 16 > len) return null;

      final dir = <int, _TableSlice>{};
      for (var i = 0; i < numTables; i++) {
        final rec = base + 12 + 16 * i;
        final tag = b.getUint32(rec);
        final off = b.getUint32(rec + 8);
        final tLen = b.getUint32(rec + 12);
        if (off <= len && tLen <= len - off) {
          dir[tag] = (offset: off, length: tLen);
        }
      }

      final head = dir[0x68656164]; // 'head'
      final hhea = dir[0x68686561]; // 'hhea'
      final os2 = dir[0x4F532F32]; // 'OS/2'
      final hmtx = dir[0x686D7478]; // 'hmtx'
      final cmap = dir[0x636D6170]; // 'cmap'
      final fvar = dir[0x66766172]; // 'fvar'
      final avar = dir[0x61766172]; // 'avar'
      final hvarSlice = dir[0x48564152]; // 'HVAR'
      final trak = dir[0x7472616B]; // 'trak'

      final upem = head != null && head.length >= 20 ? b.getUint16(head.offset + 18) : 0;
      final numHMetrics = hhea != null && hhea.length >= 36 ? b.getUint16(hhea.offset + 34) : 0;

      FontMetrics? metrics;
      if (head != null && head.length >= 42 && hhea != null && hhea.length >= 10 && upem > 0) {
        final xHeight = os2 != null && os2.length >= 88 && b.getUint16(os2.offset) >= 2
            ? b.getInt16(os2.offset + 86)
            : 0;
        final avgWidth = os2 != null && os2.length >= 4 ? b.getInt16(os2.offset + 2) : 0;
        metrics = (
          upem: upem,
          ascent: b.getInt16(hhea.offset + 4),
          descent: b.getInt16(hhea.offset + 6),
          lineGap: b.getInt16(hhea.offset + 8),
          xHeight: xHeight,
          avgWidth: avgWidth,
          boxWidth: b.getInt16(head.offset + 40) - b.getInt16(head.offset + 36),
        );
      }

      final tracking = (head != null && trak != null) ? _parseTracking(b, head, trak) : null;
      final cmapSubtables = cmap != null ? _parseCmapSubtables(b, cmap) : const <({int format, int offset})>[];
      final axes = fvar != null ? _parseFvar(b, fvar) : const <_AxisDef>[];
      final axesMap = axes.isEmpty
          ? const <String, (double, double, double)>{}
          : Map<String, (double, double, double)>.unmodifiable({
              for (final a in axes) a.tag: (a.min, a.def, a.max),
            });
      final avarMaps = (avar != null && axes.isNotEmpty) ? _parseAvar(b, avar, axes.length) : null;
      final hvar = (hvarSlice != null && axes.isNotEmpty) ? _HvarTable.parse(b, hvarSlice) : null;

      return _FontTables._(
        data: b,
        upem: upem,
        numHMetrics: numHMetrics,
        hmtx: hmtx,
        cmapSubtables: cmapSubtables,
        axes: axes,
        axesMap: axesMap,
        avarMaps: avarMaps,
        hvar: hvar,
        metrics: metrics,
        tracking: tracking,
      );
    } on Object {
      return null;
    }
  }

  double? advanceUnits(int cp, {Map<String, double> axes = const {}}) {
    if (upem <= 0 || hmtx == null || numHMetrics <= 0 || cmapSubtables.isEmpty) return null;
    final gid = _gidCache.containsKey(cp) ? _gidCache[cp] : (_gidCache[cp] = _lookupGlyph(cp));
    if (gid == null || gid == 0) return null;
    final baseAdv = _baseAdvCache.containsKey(gid) ? _baseAdvCache[gid] : (_baseAdvCache[gid] = _readBaseAdvance(gid));
    if (baseAdv == null) return null;
    if (axes.isEmpty || this.axes.isEmpty) return baseAdv.toDouble();

    final coords = _normalizeAxes(axes);
    if (coords == null) return baseAdv.toDouble(); // All requested axes at default.
    final hvarTable = hvar;
    if (hvarTable == null) return null; // Non-default variation without HVAR.
    return baseAdv + hvarTable.advanceDelta(data, gid, coords);
  }

  /// Normalizes user [userAxes] to `[-1.0, +1.0]` using `fvar` and `avar`.
  /// Returns `null` when every normalized coordinate is `0.0` (default instance).
  List<double>? _normalizeAxes(Map<String, double> userAxes) {
    List<double>? coords;
    for (var i = 0; i < axes.length; i++) {
      final a = axes[i];
      final raw = userAxes[a.tag];
      if (raw == null || !raw.isFinite) continue;
      final clamped = raw.clamp(a.min, a.max).toDouble();
      var norm = 0.0;
      if ((clamped - a.def).abs() >= 1e-6) {
        if (clamped < a.def) {
          norm = a.def > a.min ? (clamped - a.def) / (a.def - a.min) : 0.0;
        } else {
          norm = a.max > a.def ? (clamped - a.def) / (a.max - a.def) : 0.0;
        }
      }
      if (avarMaps != null && i < avarMaps!.length) {
        norm = _applyAvar(avarMaps![i], norm);
      }
      if (norm.abs() >= 1e-6) {
        coords ??= List<double>.filled(axes.length, 0.0);
        coords[i] = norm.clamp(-1.0, 1.0).toDouble();
      }
    }
    return coords;
  }

  int? _readBaseAdvance(int gid) {
    final slice = hmtx!;
    final idx = gid < numHMetrics ? gid : numHMetrics - 1;
    final off = slice.offset + 4 * idx;
    if (off < 0 || off + 2 > data.lengthInBytes) return null;
    return data.getUint16(off);
  }

  int? _lookupGlyph(int cp) {
    final b = data;
    final len = b.lengthInBytes;
    int? glyph;
    for (final sub in cmapSubtables) {
      if (glyph != null) break;
      final at = sub.offset;
      if (sub.format == 4) {
        if (cp > 0xFFFF || at + 14 > len) continue;
        final segs = b.getUint16(at + 6) ~/ 2;
        final ends = at + 14;
        final starts = ends + 2 * segs + 2;
        final deltas = starts + 2 * segs;
        final offsets = deltas + 2 * segs;
        if (offsets + 2 * segs > len) continue;
        // Binary search for first segment with endCode >= cp.
        var lo = 0, hi = segs - 1, hit = -1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          final end = b.getUint16(ends + 2 * mid);
          if (end >= cp) {
            hit = mid;
            hi = mid - 1;
          } else {
            lo = mid + 1;
          }
        }
        if (hit >= 0) {
          final start = b.getUint16(starts + 2 * hit);
          if (start <= cp) {
            final ro = b.getUint16(offsets + 2 * hit);
            if (ro == 0) {
              glyph = (cp + b.getInt16(deltas + 2 * hit)) & 0xFFFF;
            } else {
              final gOff = offsets + 2 * hit + ro + 2 * (cp - start);
              if (gOff + 2 <= len) {
                final g = b.getUint16(gOff);
                glyph = g == 0 ? 0 : (g + b.getInt16(deltas + 2 * hit)) & 0xFFFF;
              }
            }
          }
        }
      } else if (sub.format == 12) {
        if (at + 16 > len) continue;
        final groups = b.getUint32(at + 12);
        if (at + 16 + 12 * groups > len) continue;
        var lo = 0, hi = groups - 1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          final r = at + 16 + 12 * mid;
          final start = b.getUint32(r);
          final end = b.getUint32(r + 4);
          if (cp < start) {
            hi = mid - 1;
          } else if (cp > end) {
            lo = mid + 1;
          } else {
            glyph = b.getUint32(r + 8) + (cp - start);
            break;
          }
        }
      }
    }
    return glyph == null || glyph == 0 ? null : glyph;
  }

  static List<({int format, int offset})> _parseCmapSubtables(ByteData b, _TableSlice cmap) {
    final len = b.lengthInBytes;
    if (cmap.length < 4) return const [];
    final n = b.getUint16(cmap.offset + 2);
    if (4 + 8 * n > cmap.length) return const [];
    final out = <({int format, int offset})>[];
    for (var i = 0; i < n; i++) {
      final rec = cmap.offset + 4 + 8 * i;
      final platform = b.getUint16(rec);
      final encoding = b.getUint16(rec + 2);
      if (!(platform == 0 || (platform == 3 && (encoding == 1 || encoding == 10)))) continue;
      final rel = b.getUint32(rec + 4);
      final sub = cmap.offset + rel;
      if (sub + 2 > len) continue;
      final format = b.getUint16(sub);
      if (format == 4 || format == 12) out.add((format: format, offset: sub));
    }
    return out;
  }

  static List<_AxisDef> _parseFvar(ByteData b, _TableSlice fvar) {
    if (fvar.length < 16) return const [];
    final axesAt = fvar.offset + b.getUint16(fvar.offset + 4);
    final count = b.getUint16(fvar.offset + 8);
    final size = b.getUint16(fvar.offset + 10);
    if (count == 0 || size < 16) return const [];
    if (axesAt + count * size > fvar.offset + fvar.length) return const [];
    double fixed(int at) => b.getInt32(at) / 65536.0;
    return [
      for (var a = 0; a < count; a++)
        (
          tag: String.fromCharCodes([for (var k = 0; k < 4; k++) b.getUint8(axesAt + a * size + k)]),
          min: fixed(axesAt + a * size + 4),
          def: fixed(axesAt + a * size + 8),
          max: fixed(axesAt + a * size + 12),
        ),
    ];
  }

  static List<List<_AvarSegment>>? _parseAvar(ByteData b, _TableSlice avar, int expectedAxes) {
    if (avar.length < 8) return null;
    final major = b.getUint16(avar.offset);
    if (major != 1 && major != 2) return null;
    final axisCount = b.getUint16(avar.offset + 6);
    if (axisCount != expectedAxes) return null;
    var pos = avar.offset + 8;
    final end = avar.offset + avar.length;
    final maps = <List<_AvarSegment>>[];
    for (var a = 0; a < axisCount; a++) {
      if (pos + 2 > end) return null;
      final count = b.getUint16(pos);
      pos += 2;
      if (pos + count * 4 > end) return null;
      final segs = <_AvarSegment>[];
      for (var i = 0; i < count; i++) {
        final from = b.getInt16(pos) / 16384.0;
        final to = b.getInt16(pos + 2) / 16384.0;
        pos += 4;
        segs.add((from: from, to: to));
      }
      maps.add(segs);
    }
    return maps;
  }

  static double _applyAvar(List<_AvarSegment> segs, double norm) {
    if (segs.length < 2) return norm;
    if (norm <= segs.first.from) return segs.first.to;
    if (norm >= segs.last.from) return segs.last.to;
    for (var i = 0; i < segs.length - 1; i++) {
      final a = segs[i], b = segs[i + 1];
      if (norm <= b.from) {
        final span = b.from - a.from;
        if (span.abs() < 1e-9) return a.to;
        return a.to + ((norm - a.from) / span) * (b.to - a.to);
      }
    }
    return segs.last.to;
  }

  static _TrackTable? _parseTracking(ByteData b, _TableSlice headSlice, _TableSlice trakSlice) {
    try {
      final head = headSlice.offset, headLen = headSlice.length;
      final trak = trakSlice.offset, trakLen = trakSlice.length;
      if (headLen < 20 || trakLen < 12) return null;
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

      bool validValues(int off) {
        if (off < 12 || off > trakLen - nSizes * 2) return false;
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
}

typedef _DeltaSetMap = ({int innerBits, int entrySize, int mapCount, int dataStart});
typedef _ItemVarData = ({
  int itemCount,
  bool longWords,
  int wordDeltaCount,
  int regionIndexCount,
  Uint16List regionIndexes,
  int deltaSetsStart,
  int rowBytes,
});

/// Parsed OpenType `HVAR` (Horizontal Metrics Variations) table.
final class _HvarTable {
  _HvarTable._({
    required this.axisCount,
    required this.regionCount,
    required this.regions,
    required this.advMap,
    required this.itemData,
  });

  final int axisCount;
  final int regionCount;
  // Flat [start, peak, end] triples: regionCount * axisCount * 3.
  final Float64List regions;
  final _DeltaSetMap? advMap;
  final List<_ItemVarData?> itemData;

  static _HvarTable? parse(ByteData b, _TableSlice slice) {
    final base = slice.offset;
    final end = base + slice.length;
    if (slice.length < 20) return null;
    if (b.getUint16(base) != 1 || b.getUint16(base + 2) != 0) return null;

    final ivsRel = b.getUint32(base + 4);
    final advMapRel = b.getUint32(base + 8);
    if (ivsRel == 0 || base + ivsRel + 8 > end) return null;

    // Parse optional DeltaSetIndexMap (format 0 or 1); offset 0 means implicit (0, gid).
    _DeltaSetMap? advMap;
    if (advMapRel != 0) {
      final mapOff = base + advMapRel;
      if (mapOff + 4 > end) return null;
      final fmt = b.getUint8(mapOff);
      final entryFmt = b.getUint8(mapOff + 1);
      final innerBits = (entryFmt & 0x0F) + 1;
      final entrySize = ((entryFmt & 0x30) >> 4) + 1;
      final int mapCount;
      final int dataStart;
      if (fmt == 0) {
        mapCount = b.getUint16(mapOff + 2);
        dataStart = mapOff + 4;
      } else if (fmt == 1) {
        if (mapOff + 6 > end) return null;
        mapCount = b.getUint32(mapOff + 2);
        dataStart = mapOff + 6;
      } else {
        return null;
      }
      if (dataStart + mapCount * entrySize > end) return null;
      advMap = (innerBits: innerBits, entrySize: entrySize, mapCount: mapCount, dataStart: dataStart);
    }

    // Parse ItemVariationStore (format 1).
    final ivs = base + ivsRel;
    if (b.getUint16(ivs) != 1) return null;
    final vrlRel = b.getUint32(ivs + 2);
    final ivdCount = b.getUint16(ivs + 6);
    if (ivs + 8 + 4 * ivdCount > end) return null;

    // Parse VariationRegionList.
    final vrl = ivs + vrlRel;
    if (vrl + 4 > end) return null;
    final axisCount = b.getUint16(vrl);
    final regionCount = b.getUint16(vrl + 2);
    if (vrl + 4 + regionCount * axisCount * 6 > end) return null;
    final regions = Float64List(regionCount * axisCount * 3);
    var rPos = vrl + 4;
    for (var i = 0; i < regions.length; i++) {
      regions[i] = b.getInt16(rPos) / 16384.0;
      rPos += 2;
    }

    // Parse ItemVariationData headers.
    final itemData = List<_ItemVarData?>.filled(ivdCount, null);
    for (var i = 0; i < ivdCount; i++) {
      final rel = b.getUint32(ivs + 8 + 4 * i);
      if (rel == 0) continue;
      final ivd = ivs + rel;
      if (ivd + 6 > end) return null;
      final itemCount = b.getUint16(ivd);
      final rawWordCount = b.getUint16(ivd + 2);
      final longWords = (rawWordCount & 0x8000) != 0;
      final wordDeltaCount = rawWordCount & 0x7FFF;
      final regionIndexCount = b.getUint16(ivd + 4);
      if (wordDeltaCount > regionIndexCount) return null;
      final idxStart = ivd + 6;
      final deltaSetsStart = idxStart + 2 * regionIndexCount;
      if (deltaSetsStart > end) return null;
      final regionIndexes = Uint16List(regionIndexCount);
      for (var r = 0; r < regionIndexCount; r++) {
        regionIndexes[r] = b.getUint16(idxStart + 2 * r);
      }
      final rowBytes = longWords
          ? wordDeltaCount * 4 + (regionIndexCount - wordDeltaCount) * 2
          : wordDeltaCount * 2 + (regionIndexCount - wordDeltaCount);
      if (deltaSetsStart + itemCount * rowBytes > end) return null;
      itemData[i] = (
        itemCount: itemCount,
        longWords: longWords,
        wordDeltaCount: wordDeltaCount,
        regionIndexCount: regionIndexCount,
        regionIndexes: regionIndexes,
        deltaSetsStart: deltaSetsStart,
        rowBytes: rowBytes,
      );
    }

    return _HvarTable._(
      axisCount: axisCount,
      regionCount: regionCount,
      regions: regions,
      advMap: advMap,
      itemData: itemData,
    );
  }

  double advanceDelta(ByteData b, int gid, List<double> coords) {
    final int outer;
    final int inner;
    final map = advMap;
    if (map == null) {
      outer = 0;
      inner = gid;
    } else {
      if (map.mapCount == 0) return 0.0;
      final idx = gid < map.mapCount ? gid : map.mapCount - 1;
      var entry = 0;
      final pos = map.dataStart + idx * map.entrySize;
      for (var i = 0; i < map.entrySize; i++) {
        entry = (entry << 8) | b.getUint8(pos + i);
      }
      outer = entry >> map.innerBits;
      inner = entry & ((1 << map.innerBits) - 1);
    }
    if (outer < 0 || outer >= itemData.length) return 0.0;
    final ivd = itemData[outer];
    if (ivd == null || inner < 0 || inner >= ivd.itemCount) return 0.0;

    var total = 0.0;
    var off = ivd.deltaSetsStart + inner * ivd.rowBytes;
    for (var r = 0; r < ivd.regionIndexCount; r++) {
      final int d;
      if (ivd.longWords) {
        if (r < ivd.wordDeltaCount) {
          d = b.getInt32(off);
          off += 4;
        } else {
          d = b.getInt16(off);
          off += 2;
        }
      } else {
        if (r < ivd.wordDeltaCount) {
          d = b.getInt16(off);
          off += 2;
        } else {
          d = b.getInt8(off);
          off += 1;
        }
      }
      if (d == 0) continue;
      final scalar = _regionScalar(ivd.regionIndexes[r], coords);
      if (scalar != 0.0) total += d * scalar;
    }
    return total;
  }

  double _regionScalar(int regionIdx, List<double> coords) {
    if (regionIdx < 0 || regionIdx >= regionCount) return 0.0;
    var scalar = 1.0;
    final base = regionIdx * axisCount * 3;
    for (var a = 0; a < axisCount; a++) {
      final start = regions[base + a * 3];
      final peak = regions[base + a * 3 + 1];
      final end = regions[base + a * 3 + 2];
      if (peak == 0.0) continue;
      if (start > peak || peak > end) continue;
      if (start < 0.0 && end > 0.0 && peak != 0.0) continue;
      final coord = a < coords.length ? coords[a] : 0.0;
      if (coord < start || coord > end) return 0.0;
      if (coord == peak) continue;
      if (coord < peak) {
        scalar *= (coord - start) / (peak - start);
      } else {
        scalar *= (end - coord) / (end - peak);
      }
    }
    return scalar;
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
