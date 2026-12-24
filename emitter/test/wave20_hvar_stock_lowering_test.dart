/// Wave 20 — OpenType `HVAR` Variable-Font Metrics & Stock-Flutter Lowering
/// unit + live Flutter render & 1.0x/1.3x/1.5x overflow tests.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/fonts.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

String _emit(
  Map<String, dynamic> root, {
  double width = 390,
  double height = 844,
  List<int> widths = const [],
  List<Map<String, dynamic>> fonts = const [],
  Options options = const Options(plain: true, verifyIr: true),
}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': height},
    if (widths.isNotEmpty) 'widths': widths,
    if (fonts.isNotEmpty) 'fonts': fonts,
    'root': root,
  }, id: 'w20_test');
  return (Emitter(page, Tokens(), options: options)..lower()).render();
}

/// Encodes a 16.16 fixed-point number.
int _fixed16(double v) => (v * 65536.0).round();

/// Encodes an F2DOT14 signed 2.14 fixed-point number.
int _f2dot14(double v) => (v * 16384.0).round().clamp(-32768, 32767);

/// Writes a hermetic TrueType font with optional `fvar`, `avar`, and `HVAR`
/// tables so all variable-font advance-width tests pass identically on macOS
/// and Linux CI without relying on host system fonts.
String _writeVarTestFont(
  String dir,
  String fileName, {
  int upem = 1000,
  int ascent = 820,
  int descent = -180,
  int baseAdvance = 520,
  int wideGlyphCp = 0x57, // 'W'
  int wideAdvance = 820,
  List<({String tag, double min, double def, double max})> axes = const [],
  Map<int, List<(double, double)>> avarSegments = const {},
  // HVAR configuration:
  bool includeHvar = false,
  int deltaMapFormat = 0, // -1 = implicit (offset 0), 0 = format 0, 1 = format 1
  int wordSizeBits = 16, // 8, 16, or 32 (LONG_WORDS)
  // Regions: list of per-axis (start, peak, end) tuples
  List<List<(double, double, double)>> regions = const [],
  // Per-glyph (gid 0, gid 1, gid 2) deltas for each region
  List<List<int>> glyphDeltas = const [],
}) {
  final file = File('$dir/$fileName');
  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, upem);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, ascent)
    ..setInt16(6, descent)
    ..setUint16(34, 3); // numHMetrics = 3 (gid 0=.notdef, gid 1=default, gid 2=wideGlyphCp)
  final hmtx = ByteData(12)
    ..setUint16(0, baseAdvance)
    ..setUint16(4, baseAdvance)
    ..setUint16(8, wideAdvance);

  // cmap format 12 covering ASCII 0x20..0x7E
  final chars = [for (var c = 0x20; c <= 0x7E; c++) c];
  final cmap = ByteData(12 + 16 + 12 * chars.length)
    ..setUint16(2, 1)
    ..setUint16(4, 3)
    ..setUint16(6, 10)
    ..setUint32(8, 12)
    ..setUint16(12, 12)
    ..setUint32(16, 16 + 12 * chars.length)
    ..setUint32(24, chars.length);
  for (final (i, c) in chars.indexed) {
    cmap
      ..setUint32(28 + 12 * i, c)
      ..setUint32(32 + 12 * i, c)
      ..setUint32(36 + 12 * i, c == wideGlyphCp ? 2 : 1);
  }

  final tables = <String, ByteData>{
    'cmap': cmap,
    'head': head,
    'hhea': hhea,
    'hmtx': hmtx,
  };

  if (axes.isNotEmpty) {
    final fvar = ByteData(16 + axes.length * 20)
      ..setUint16(0, 1) // major
      ..setUint16(2, 0) // minor
      ..setUint16(4, 16) // axesArrayOffset
      ..setUint16(6, 2) // reserved
      ..setUint16(8, axes.length) // axisCount
      ..setUint16(10, 20) // axisSize
      ..setUint16(12, 0) // instanceCount
      ..setUint16(14, 0);
    for (final (i, ax) in axes.indexed) {
      final base = 16 + i * 20;
      for (var k = 0; k < 4; k++) {
        fvar.setUint8(base + k, ax.tag.codeUnitAt(k));
      }
      fvar
        ..setInt32(base + 4, _fixed16(ax.min))
        ..setInt32(base + 8, _fixed16(ax.def))
        ..setInt32(base + 12, _fixed16(ax.max))
        ..setUint16(base + 16, 0)
        ..setUint16(base + 18, 256 + i);
    }
    tables['fvar'] = fvar;
  }

  if (avarSegments.isNotEmpty && axes.isNotEmpty) {
    final bb = BytesBuilder();
    final hdr = ByteData(8)
      ..setUint16(0, 1)
      ..setUint16(2, 0)
      ..setUint16(4, 0)
      ..setUint16(6, axes.length);
    bb.add(hdr.buffer.asUint8List());
    for (var i = 0; i < axes.length; i++) {
      final pairs = avarSegments[i] ?? const [(-1.0, -1.0), (0.0, 0.0), (1.0, 1.0)];
      final seg = ByteData(2 + pairs.length * 4)..setUint16(0, pairs.length);
      for (final (j, p) in pairs.indexed) {
        seg
          ..setInt16(2 + j * 4, _f2dot14(p.$1))
          ..setInt16(2 + j * 4 + 2, _f2dot14(p.$2));
      }
      bb.add(seg.buffer.asUint8List());
    }
    final bytes = bb.takeBytes();
    tables['avar'] = ByteData.sublistView(bytes);
  }

  if (includeHvar && axes.isNotEmpty && regions.isNotEmpty && glyphDeltas.isNotEmpty) {
    // Build VariationRegionList
    final axisCount = axes.length;
    final regionCount = regions.length;
    final regList = ByteData(4 + regionCount * axisCount * 6)
      ..setUint16(0, axisCount)
      ..setUint16(2, regionCount);
    for (final (r, reg) in regions.indexed) {
      for (var a = 0; a < axisCount; a++) {
        final (s, pk, e) = reg[a];
        final off = 4 + (r * axisCount + a) * 6;
        regList
          ..setInt16(off, _f2dot14(s))
          ..setInt16(off + 2, _f2dot14(pk))
          ..setInt16(off + 4, _f2dot14(e));
      }
    }

    // Build single ItemVariationData subtable
    final itemCount = glyphDeltas.length;
    final longWords = wordSizeBits == 32;
    final wordDeltaCountRaw = wordSizeBits == 8
        ? 0
        : (longWords ? (0x8000 | regionCount) : regionCount);
    final bytesPerDelta = wordSizeBits == 8 ? 1 : (wordSizeBits == 32 ? 4 : 2);
    final ivdHeaderLen = 6 + regionCount * 2;
    final ivd = ByteData(ivdHeaderLen + itemCount * regionCount * bytesPerDelta)
      ..setUint16(0, itemCount)
      ..setUint16(2, wordDeltaCountRaw)
      ..setUint16(4, regionCount);
    for (var r = 0; r < regionCount; r++) {
      ivd.setUint16(6 + r * 2, r);
    }
    var cur = ivdHeaderLen;
    for (var i = 0; i < itemCount; i++) {
      for (var r = 0; r < regionCount; r++) {
        final d = glyphDeltas[i][r];
        if (wordSizeBits == 8) {
          ivd.setInt8(cur, d);
          cur += 1;
        } else if (wordSizeBits == 32) {
          ivd.setInt32(cur, d);
          cur += 4;
        } else {
          ivd.setInt16(cur, d);
          cur += 2;
        }
      }
    }

    // ItemVariationStore: header (8 bytes) + 1 offset (4 bytes) = 12 bytes
    final regListOffset = 12;
    final ivdOffset = regListOffset + regList.lengthInBytes;
    final ivsBytes = BytesBuilder()
      ..add(
        (ByteData(12)
              ..setUint16(0, 1) // format
              ..setUint32(2, regListOffset)
              ..setUint16(6, 1) // itemVariationDataCount
              ..setUint32(8, ivdOffset))
            .buffer
            .asUint8List(),
      )
      ..add(regList.buffer.asUint8List())
      ..add(ivd.buffer.asUint8List());
    final ivs = ivsBytes.takeBytes();

    // Optional DeltaSetIndexMap
    Uint8List? mapBytes;
    if (deltaMapFormat == 0 || deltaMapFormat == 1) {
      // entryFormat: innerIndexBitCount = 8 (value 7 in low 4 bits), mapEntrySize = 2 bytes (value 1 in bits 4..5)
      final entryFormat = (1 << 4) | 7;
      final hdrLen = deltaMapFormat == 0 ? 4 : 6;
      final map = ByteData(hdrLen + itemCount * 2)..setUint8(0, deltaMapFormat)..setUint8(1, entryFormat);
      if (deltaMapFormat == 0) {
        map.setUint16(2, itemCount);
      } else {
        map.setUint32(2, itemCount);
      }
      for (var gid = 0; gid < itemCount; gid++) {
        // outer = 0, inner = gid
        map.setUint16(hdrLen + gid * 2, gid);
      }
      mapBytes = map.buffer.asUint8List();
    }

    // HVAR header (20 bytes)
    final ivsOff = 20;
    final mapOff = mapBytes == null ? 0 : ivsOff + ivs.length;
    final hvarBb = BytesBuilder()
      ..add(
        (ByteData(20)
              ..setUint16(0, 1) // major
              ..setUint16(2, 0) // minor
              ..setUint32(4, ivsOff) // itemVariationStoreOffset
              ..setUint32(8, mapOff) // advanceWidthMappingOffset
              ..setUint32(12, 0)
              ..setUint32(16, 0))
            .buffer
            .asUint8List(),
      )
      ..add(ivs);
    if (mapBytes != null) hvarBb.add(mapBytes);
    tables['HVAR'] = ByteData.sublistView(hvarBb.takeBytes());
  }

  final sorted = tables.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
  final out = BytesBuilder();
  final dirBuf = ByteData(12 + 16 * sorted.length)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, sorted.length);
  var offset = dirBuf.lengthInBytes;
  for (final (i, entry) in sorted.indexed) {
    for (var k = 0; k < 4; k++) {
      dirBuf.setUint8(12 + 16 * i + k, entry.key.codeUnitAt(k));
    }
    dirBuf
      ..setUint32(20 + 16 * i, offset)
      ..setUint32(24 + 16 * i, entry.value.lengthInBytes);
    offset += entry.value.lengthInBytes;
  }
  out.add(dirBuf.buffer.asUint8List());
  for (final entry in sorted) {
    out.add(entry.value.buffer.asUint8List(entry.value.offsetInBytes, entry.value.lengthInBytes));
  }
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(out.takeBytes());
  return file.path;
}

void main() {
  late Directory fontTmp;
  late String varHvarFont;
  late String varAvarFont;
  late String varImplicit8BitFont;
  late String varFormat1LongFont;
  late String varMultiAxisFont;
  late String varNoHvarFont;

  setUpAll(() {
    fontTmp = Directory.systemTemp.createTempSync('h2f_w20_fonts_');
    // 1. Standard wght variable font with format-0 DeltaSetIndexMap + 16-bit deltas
    varHvarFont = _writeVarTestFont(
      fontTmp.path,
      'VarHvar.ttf',
      baseAdvance: 500,
      wideAdvance: 800,
      axes: const [(tag: 'wght', min: 100, def: 400, max: 900)],
      includeHvar: true,
      deltaMapFormat: 0,
      wordSizeBits: 16,
      regions: const [
        [(-1.0, -1.0, 0.0)], // thin region
        [(0.0, 1.0, 1.0)], // black region
      ],
      glyphDeltas: const [
        [0, 0], // gid 0
        [-40, 120], // gid 1 ('A' etc): wght=100 -> 460, wght=400 -> 500, wght=900 -> 620, wght=650 -> 560
        [-80, 200], // gid 2 ('W'): wght=400 -> 800, wght=900 -> 1000
      ],
    );

    // 2. Variable font with non-linear avar piecewise-linear segment map (0.5 -> 0.8)
    varAvarFont = _writeVarTestFont(
      fontTmp.path,
      'VarAvar.ttf',
      baseAdvance: 500,
      axes: const [(tag: 'wght', min: 400, def: 400, max: 800)],
      avarSegments: const {
        0: [(-1.0, -1.0), (0.0, 0.0), (0.5, 0.8), (1.0, 1.0)],
      },
      includeHvar: true,
      deltaMapFormat: 0,
      wordSizeBits: 16,
      regions: const [
        [(0.0, 1.0, 1.0)],
      ],
      glyphDeltas: const [
        [0],
        [100], // at wght=600 (norm 0.5 -> avar 0.8): 500 + 80 = 580
        [100],
      ],
    );

    // 3. Variable font with implicit HVAR mapping (offset == 0) + 8-bit deltas
    varImplicit8BitFont = _writeVarTestFont(
      fontTmp.path,
      'VarImplicit8.ttf',
      baseAdvance: 500,
      axes: const [(tag: 'wght', min: 400, def: 400, max: 900)],
      includeHvar: true,
      deltaMapFormat: -1,
      wordSizeBits: 8,
      regions: const [
        [(0.0, 1.0, 1.0)],
      ],
      glyphDeltas: const [
        [0],
        [60],
        [100],
      ],
    );

    // 4. Variable font with format-1 DeltaSetIndexMap + 32-bit LONG_WORDS deltas
    varFormat1LongFont = _writeVarTestFont(
      fontTmp.path,
      'VarFmt1Long.ttf',
      baseAdvance: 500,
      axes: const [(tag: 'wght', min: 400, def: 400, max: 900)],
      includeHvar: true,
      deltaMapFormat: 1,
      wordSizeBits: 32,
      regions: const [
        [(0.0, 1.0, 1.0)],
      ],
      glyphDeltas: const [
        [0],
        [150],
        [250],
      ],
    );

    // 5. Multi-axis (wght + wdth + opsz) variable font
    varMultiAxisFont = _writeVarTestFont(
      fontTmp.path,
      'VarMulti.ttf',
      baseAdvance: 500,
      axes: const [
        (tag: 'wght', min: 400, def: 400, max: 900),
        (tag: 'wdth', min: 75, def: 100, max: 125),
        (tag: 'opsz', min: 8, def: 14, max: 72),
      ],
      includeHvar: true,
      deltaMapFormat: 0,
      wordSizeBits: 16,
      regions: const [
        [(0.0, 1.0, 1.0), (0.0, 0.0, 0.0), (0.0, 0.0, 0.0)], // wght only
        [(0.0, 0.0, 0.0), (0.0, 1.0, 1.0), (0.0, 0.0, 0.0)], // wdth expand
        [(0.0, 0.0, 0.0), (0.0, 0.0, 0.0), (0.0, 1.0, 1.0)], // opsz large
      ],
      glyphDeltas: const [
        [0, 0, 0],
        [100, 120, -40],
        [100, 120, -40],
      ],
    );

    // 6. Variable font WITHOUT HVAR (fvar only)
    varNoHvarFont = _writeVarTestFont(
      fontTmp.path,
      'VarNoHvar.ttf',
      baseAdvance: 500,
      axes: const [(tag: 'wght', min: 100, def: 400, max: 900)],
      includeHvar: false,
    );
  });

  tearDownAll(() {
    if (fontTmp.existsSync()) fontTmp.deleteSync(recursive: true);
  });

  group('1. fonts.dart — Cached _FontTables + fvar / avar / HVAR', () {
    test('fvar + HVAR evaluates exact weight deltas and preserves 2-arg API', () {
      expect(fontSupportsVariationMetrics(varHvarFont), isTrue);
      // 2-arg backwards-compatible default lookup
      expect(glyphAdvance(varHvarFont, 0x41), equals((500, 1000)));
      expect(glyphAdvance(varHvarFont, 0x57), equals((800, 1000)));
      // wght=400 (default), 650 (halfway), 700, 900 (max), 100 (min)
      final w400 = glyphAdvance(varHvarFont, 0x41, axes: const {'wght': 400});
      final w650 = glyphAdvance(varHvarFont, 0x41, axes: const {'wght': 650});
      final w700 = glyphAdvance(varHvarFont, 0x41, axes: const {'wght': 700});
      final w900 = glyphAdvance(varHvarFont, 0x41, axes: const {'wght': 900});
      final w100 = glyphAdvance(varHvarFont, 0x41, axes: const {'wght': 100});
      expect(w400, equals((500, 1000)));
      expect(w650, equals((560, 1000)));
      expect(w700!.$1, greaterThan(w400!.$1));
      expect(w900, equals((620, 1000)));
      expect(w100, equals((460, 1000)));
      expect(glyphAdvance(varHvarFont, 0x57, axes: const {'wght': 900}), equals((1000, 1000)));
    });

    test('avar piecewise-linear segment mapping transforms normalized axis coordinates', () {
      // At wght=600, linear norm is 0.5 -> avar maps 0.5 to 0.8 -> 500 + 0.8 * 100 = 580.
      expect(glyphAdvance(varAvarFont, 0x41, axes: const {'wght': 400}), equals((500, 1000)));
      expect(glyphAdvance(varAvarFont, 0x41, axes: const {'wght': 600}), equals((580, 1000)));
      expect(glyphAdvance(varAvarFont, 0x41, axes: const {'wght': 800}), equals((600, 1000)));
    });

    test('implicit HVAR map (offset 0) + 8-bit deltas and format-1 + 32-bit LONG_WORDS deltas', () {
      expect(fontSupportsVariationMetrics(varImplicit8BitFont), isTrue);
      expect(glyphAdvance(varImplicit8BitFont, 0x41, axes: const {'wght': 900}), equals((560, 1000)));
      expect(glyphAdvance(varImplicit8BitFont, 0x57, axes: const {'wght': 900}), equals((920, 1000)));

      expect(fontSupportsVariationMetrics(varFormat1LongFont), isTrue);
      expect(glyphAdvance(varFormat1LongFont, 0x41, axes: const {'wght': 900}), equals((650, 1000)));
      expect(glyphAdvance(varFormat1LongFont, 0x57, axes: const {'wght': 900}), equals((1070, 1000)));
    });

    test('multi-axis wght + wdth + opsz evaluation', () {
      expect(glyphAdvance(varMultiAxisFont, 0x41, axes: const {'wght': 900}), equals((600, 1000)));
      expect(glyphAdvance(varMultiAxisFont, 0x41, axes: const {'wdth': 125}), equals((620, 1000)));
      expect(glyphAdvance(varMultiAxisFont, 0x41, axes: const {'opsz': 72}), equals((460, 1000)));
      // Combined: +100 + 120 - 40 = +180 -> 680
      expect(
        glyphAdvance(varMultiAxisFont, 0x41, axes: const {'wght': 900, 'wdth': 125, 'opsz': 72}),
        equals((680, 1000)),
      );
    });

    test('variable font without HVAR returns base advance at default axis and null at non-default axis', () {
      expect(fontSupportsVariationMetrics(varNoHvarFont), isFalse);
      expect(glyphAdvance(varNoHvarFont, 0x41), equals((500, 1000)));
      expect(glyphAdvance(varNoHvarFont, 0x41, axes: const {'wght': 400}), equals((500, 1000)));
      expect(glyphAdvance(varNoHvarFont, 0x41, axes: const {'wght': 700}), isNull);
    });

    test('cached _FontTables serves 10,000 glyphAdvance queries rapidly without re-reading disk', () {
      // Warm cache once
      expect(glyphAdvance(varHvarFont, 0x41, axes: const {'wght': 700}), isNotNull);
      final sw = Stopwatch()..start();
      var sum = 0;
      for (var i = 0; i < 10000; i++) {
        final cp = 0x20 + (i % 95);
        final w = 400.0 + (i % 5) * 100.0;
        sum += glyphAdvance(varHvarFont, cp, axes: {'wght': w})!.$1;
      }
      sw.stop();
      expect(sum, greaterThan(0));
      expect(sw.elapsedMilliseconds, lessThan(250));
    });
  });

  group('2. Stock Table Lowering (HVAR auto tables + fixed banner/positioned row split)', () {
    test('variable-font auto-layout table with bold cells + zero-width format chars lowers to stock Table', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '640px'},
          'text': {'font-family': 'VarHvar', 'font-size': '13px', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {
              'id': 'tbl',
              'tag': 'table',
              'style': {'display': 'table', 'width': '100%', 'border-collapse': 'collapse'},
              'children': [
                {
                  'id': 'tbody',
                  'tag': 'tbody',
                  'style': {'display': 'table-row-group'},
                  'children': [
                    {
                      'id': 'r0',
                      'tag': 'tr',
                      'style': {'display': 'table-row'},
                      'children': [
                        {
                          'id': 'c0',
                          'tag': 'th',
                          'style': {'display': 'table-cell', 'padding-left': '8px', 'padding-right': '8px'},
                          'text': {'font-family': 'VarHvar', 'font-size': '13px', 'font-weight': '700', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
                          'children': [
                            {'text': '\u2708\uFE0F Item\u200B Name'},
                          ],
                        },
                        {
                          'id': 'c1',
                          'tag': 'th',
                          'style': {'display': 'table-cell', 'padding-left': '8px', 'padding-right': '8px'},
                          'text': {'font-family': 'VarHvar', 'font-size': '13px', 'font-weight': '700', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
                          'children': [
                            {'text': 'Total\u2060 Cost'},
                          ],
                        },
                      ],
                    },
                    {
                      'id': 'r1',
                      'tag': 'tr',
                      'style': {'display': 'table-row'},
                      'children': [
                        {
                          'id': 'c2',
                          'tag': 'td',
                          'style': {'display': 'table-cell', 'padding-left': '8px', 'padding-right': '8px'},
                          'text': {'font-family': 'VarHvar', 'font-size': '13px', 'font-weight': '600', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
                          'children': [
                            {'text': 'Alpha'},
                          ],
                        },
                        {
                          'id': 'c3',
                          'tag': 'td',
                          'style': {'display': 'table-cell', 'padding-left': '8px', 'padding-right': '8px'},
                          'text': {'font-family': 'VarHvar', 'font-size': '13px', 'font-weight': '500', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
                          'children': [
                            {'text': '\$120'},
                          ],
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
        width: 640,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('Table('));
      expect(code, isNot(contains('TableBox(')));
      expect(code, isNot(contains('TableSlot(')));
    });

    test('fixed-layout table with full-row colspan==cols banner splits into Column of stock Tables', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '480px'},
          'text': {'font-family': 'VarHvar', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {
              'id': 'ob',
              'tag': 'table',
              'style': {
                'display': 'table',
                'width': '100%',
                'table-layout': 'fixed',
                'border-collapse': 'collapse',
              },
              'children': [
                {
                  'id': 'tb',
                  'tag': 'tbody',
                  'style': {'display': 'table-row-group'},
                  'children': [
                    {
                      'id': 'ask',
                      'tag': 'tr',
                      'style': {'display': 'table-row'},
                      'children': [
                        {'id': 'a0', 'tag': 'td', 'style': {'display': 'table-cell', 'width': '40%'}, 'children': [{'text': '94281'}]},
                        {'id': 'a1', 'tag': 'td', 'style': {'display': 'table-cell', 'width': '30%'}, 'children': [{'text': '1.25'}]},
                        {'id': 'a2', 'tag': 'td', 'style': {'display': 'table-cell', 'width': '30%'}, 'children': [{'text': '117K'}]},
                      ],
                    },
                    {
                      'id': 'spread',
                      'tag': 'tr',
                      'style': {'display': 'table-row', 'background-color': 'rgb(20, 30, 45)'},
                      'children': [
                        {
                          'id': 'sp0',
                          'tag': 'td',
                          'attrs': {'colspan': '3'},
                          'style': {'display': 'table-cell', 'padding-top': '4px', 'padding-bottom': '4px'},
                          'children': [{'text': 'SPREAD 0.50'}],
                        },
                      ],
                    },
                    {
                      'id': 'bid',
                      'tag': 'tr',
                      'style': {'display': 'table-row'},
                      'children': [
                        {'id': 'b0', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': '94280'}]},
                        {'id': 'b1', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': '2.40'}]},
                        {'id': 'b2', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': '226K'}]},
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
        width: 480,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('Table('));
      expect(code, contains('SPREAD 0.50'));
      expect(code, isNot(contains('TableBox(')));
      expect(code, isNot(contains('TableBand(')));
    });

    test('fixed-layout table with positioned depth-bar inside <tr style="position: relative"> splits cleanly via Stack', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '480px'},
          'text': {'font-family': 'VarHvar', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {
              'id': 'ob2',
              'tag': 'table',
              'style': {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              'children': [
                {
                  'id': 'tb2',
                  'tag': 'tbody',
                  'style': {'display': 'table-row-group'},
                  'children': [
                    {
                      'id': 'rowRel',
                      'tag': 'tr',
                      'style': {'display': 'table-row', 'position': 'relative'},
                      'children': [
                        {
                          'id': 'd0',
                          'tag': 'td',
                          'style': {'display': 'table-cell', 'width': '50%'},
                          'children': [
                            {
                              'id': 'depthBar',
                              'tag': 'div',
                              'style': {
                                'display': 'block',
                                'position': 'absolute',
                                'top': '0px',
                                'bottom': '0px',
                                'right': '0px',
                                'width': '45%',
                                'background-color': 'rgba(239, 68, 68, 0.14)',
                              },
                            },
                            {'text': '94281'},
                          ],
                        },
                        {'id': 'd1', 'tag': 'td', 'style': {'display': 'table-cell', 'width': '50%'}, 'children': [{'text': '1.25'}]},
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
        width: 480,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('Table('));
      expect(code, contains('Stack('));
      expect(code, isNot(contains('TableBox(')));
    });
  });

  group('3. LineBox Reductions (grid/flex room, fixed-height box, controls, single-token keepWords)', () {
    test('grid-track cell promotes single-line fractional line-height to ConstrainedBox(minHeight:)', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'grid', 'grid-template-columns': 'repeat(2, minmax(0px, 1fr))', 'column-gap': '12px', 'width': '480px'},
          'children': [
            for (var col = 0; col < 2; col++)
              {
                'id': 'card$col',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column'},
                'children': [
                  for (var i = 0; i < 4; i++)
                    {
                      'id': 'lbl_${col}_$i',
                      'tag': 'div',
                      'style': {'display': 'block'},
                      'text': {'font-family': 'VarHvar', 'font-size': '11px', 'line-height': '16.5px', 'color': 'rgb(0, 0, 0)'},
                      'children': [
                        {'text': 'Active Metric $i'},
                      ],
                    },
                ],
              },
          ],
        },
        width: 480,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('ConstrainedBox(constraints: const BoxConstraints(minHeight: 16.5)'));
      expect(code, isNot(contains('LineBox(')));
    });

    test('single-line label inside 200px fixed-height non-scrolling card emits stock Text (no LineBox)', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'children': [
            {
              'id': 'card',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-direction': 'column', 'justify-content': 'center', 'height': '200px'},
              'children': [
                {
                  'id': 'wrap',
                  'tag': 'div',
                  'style': {'display': 'block'},
                  'text': {'font-family': 'VarHvar', 'font-size': '11px', 'line-height': '16.5px', 'color': 'rgb(0, 0, 0)'},
                  'children': [
                    {'text': 'Centered KPI'},
                  ],
                },
              ],
            },
          ],
        },
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, isNot(contains('LineBox(')));
    });

    test('single-line <input> with fractional lh lowers to ConstrainedBox while <textarea> keeps LineBox', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px', 'width': '360px'},
          'children': [
            {
              'id': 'inp',
              'tag': 'input',
              'attrs': {'type': 'text', 'value': 'Alice'},
              'control': {'kind': 'text', 'value': 'Alice', 'disabled': false},
              'style': {'display': 'block', 'line-height': '19.5px', 'padding-top': '6px', 'padding-bottom': '6px', 'padding-left': '8px', 'padding-right': '8px'},
              'text': {'font-family': 'VarHvar', 'font-size': '13px', 'line-height': '19.5px', 'color': 'rgb(0, 0, 0)'},
            },
            {
              'id': 'ta',
              'tag': 'textarea',
              'attrs': {'rows': '3'},
              'control': {'kind': 'textarea', 'value': 'Line one\nLine two', 'disabled': false},
              'style': {'display': 'block', 'line-height': '19.6px', 'padding-top': '6px', 'padding-bottom': '6px', 'padding-left': '8px', 'padding-right': '8px'},
              'text': {'font-family': 'VarHvar', 'font-size': '14px', 'line-height': '19.6px', 'color': 'rgb(0, 0, 0)'},
            },
          ],
        },
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      // Single-line input uses ConstrainedBox(minHeight: 19.5); textarea preserves fractional LineBox(lineHeight: 19.6)
      expect(code, contains('minHeight: 19.5'));
      expect(code, contains('lineHeight: 19.6'));
    });

    test('wrappable sibling in grid card flex row uses min-content instead of full width in narrowGridKeepWords', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '920px'},
          'children': [
            {
              'id': 'grid',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': 'repeat(4, minmax(0px, 1fr))', 'column-gap': '12px', 'padding-left': '16px', 'padding-right': '16px'},
              'children': [
                for (var i = 0; i < 4; i++)
                  {
                    'id': 'card$i',
                    'tag': 'div',
                    'style': {'display': 'flex', 'flex-direction': 'column', 'padding-left': '14px', 'padding-right': '14px'},
                    'children': [
                      {
                        'id': 'foot$i',
                        'tag': 'div',
                        'style': {'display': 'flex', 'justify-content': 'space-between', 'align-items': 'center', 'column-gap': '8px'},
                        'children': [
                          {
                            'id': 'left$i',
                            'tag': 'div',
                            'style': {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%', 'min-width': '0px'},
                            'text': {'font-family': 'VarHvar', 'font-size': '11px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
                            'children': [{'text': 'Across 6 publications and more'}],
                          },
                          {
                            'id': 'right$i',
                            'tag': 'div',
                            'style': {'display': 'block', 'flex-shrink': '0'},
                            'text': {'font-family': 'VarHvar', 'font-size': '11px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
                            'children': [{'text': 'Q4 Goal'}],
                          },
                        ],
                      },
                    ],
                  },
              ],
            },
          ],
        },
        width: 920,
        widths: const [920],
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      // `Q4 Goal` must NOT get wrapped in LineBox because its wrappable sibling
      // `Across 6 publications and more` contributes min-content width instead
      // of full unwrapped line width in narrowGridKeepWords.
      expect(code, contains("child: Text('Q4 Goal')"));
      expect(code, isNot(contains("LineBox(child: Text('Q4 Goal')")));
    });
  });

  group('4. FlexLine + FlexCell Reductions', () {
    test('_singleFlexChild lowers width:auto, inline-flex, fixed-px<=room, and flex-grow>0 to stock Align/Center', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '400px'},
          'children': [
            // width: auto centered single child
            {
              'id': 'fAuto',
              'tag': 'div',
              'style': {'display': 'flex', 'justify-content': 'center', 'align-items': 'center', 'height': '48px'},
              'children': [
                {
                  'id': 'kAuto',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '80px', 'height': '24px', 'background-color': 'rgb(10, 20, 30)'},
                },
              ],
            },
            // inline-flex centered single child
            {
              'id': 'fInline',
              'tag': 'div',
              'style': {'display': 'inline-flex', 'align-items': 'center', 'justify-content': 'center', 'width': '120px', 'height': '36px'},
              'children': [
                {
                  'id': 'kInline',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '60px', 'height': '16px', 'background-color': 'rgb(30, 40, 50)'},
                },
              ],
            },
            // row flex with single flex-grow: 1 child
            {
              'id': 'fGrow',
              'tag': 'div',
              'style': {'display': 'flex', 'width': '300px'},
              'children': [
                {
                  'id': 'kGrow',
                  'tag': 'div',
                  'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0px', 'height': '20px', 'background-color': 'rgb(50, 60, 70)'},
                },
              ],
            },
          ],
        },
        width: 400,
      );
      expect(code, isNot(contains('FlexLine(')));
      expect(code, anyOf(contains('Center('), contains('Align(')));
    });

    test('grid-aware _ancestorRoomW lowers flex row inside colSpan grid track to stock Row', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '600px'},
          'children': [
            {
              'id': 'grid',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': '120px 1fr 1fr', 'column-gap': '12px'},
              'children': [
                {'id': 'side', 'tag': 'div', 'style': {'display': 'block', 'height': '40px'}},
                {
                  'id': 'spanCell',
                  'tag': 'div',
                  'style': {'display': 'flex', 'grid-column-start': '2', 'grid-column-end': 'span 2', 'justify-content': 'space-between', 'align-items': 'center', 'column-gap': '8px'},
                  'children': [
                    {
                      'id': 'left',
                      'tag': 'div',
                      'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0px', 'min-width': '0px'},
                      'text': {'font-family': 'VarHvar', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                      'children': [{'text': 'Summary Title'}],
                    },
                    {
                      'id': 'right',
                      'tag': 'div',
                      'style': {'display': 'block', 'width': '64px', 'height': '24px', 'flex-shrink': '0'},
                    },
                  ],
                },
              ],
            },
          ],
        },
        width: 600,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('Row('));
      expect(code, isNot(contains('FlexLine(')));
    });

    test('margin-left: auto with shrinking==1 lowers via Spacer() + Flexible', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '480px'},
          'children': [
            {
              'id': 'bar',
              'tag': 'div',
              'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '8px'},
              'children': [
                {
                  'id': 'title',
                  'tag': 'div',
                  'style': {'display': 'block', 'min-width': '0px', 'flex-shrink': '1'},
                  'text': {'font-family': 'VarHvar', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': 'Project Name'}],
                },
                {
                  'id': 'btn',
                  'tag': 'div',
                  'style': {'display': 'block', 'margin-left': 'auto', 'width': '60px', 'height': '28px', 'flex-shrink': '0'},
                },
              ],
            },
          ],
        },
        width: 480,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('Spacer('));
      expect(code, isNot(contains('FlexLine(')));
    });

    test('stretch Wrap row with uniform fixed-height chips lowers to stock Wrap', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '360px'},
          'children': [
            {
              'id': 'wrap',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-wrap': 'wrap', 'align-items': 'stretch', 'column-gap': '8px', 'row-gap': '8px'},
              'children': [
                for (var i = 0; i < 4; i++)
                  {
                    'id': 'chip$i',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '90px', 'height': '28px', 'background-color': 'rgb(230, 235, 240)'},
                  },
              ],
            },
          ],
        },
        width: 360,
      );
      expect(code, contains('Wrap('));
      expect(code, isNot(contains('FlexLine(')));
    });

    test('align-items: baseline row with fixed-height icon box synthesizes Baseline inside stock Row', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '400px'},
          'children': [
            {
              'id': 'brow',
              'tag': 'div',
              'style': {'display': 'flex', 'align-items': 'baseline', 'column-gap': '8px'},
              'children': [
                {
                  'id': 'dot',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '12px', 'height': '12px', 'background-color': 'rgb(16, 185, 129)', 'flex-shrink': '0'},
                },
                {
                  'id': 'txt',
                  'tag': 'span',
                  'style': {'display': 'block', 'white-space': 'nowrap'},
                  'text': {'font-family': 'VarHvar', 'font-size': '16px', 'line-height': '22px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': 'Online'}],
                },
              ],
            },
          ],
        },
        width: 400,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('Baseline('));
      expect(code, contains('Row('));
      expect(code, isNot(contains('FlexLine(')));
    });

    test('flex: 1 1 0% min-width: 0 beside default-shrink rigid badge lowers to stock Row via _growsPastWhole', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '420px'},
          'children': [
            {
              'id': 'row',
              'tag': 'div',
              'style': {'display': 'flex', 'justify-content': 'space-between', 'align-items': 'center', 'column-gap': '12px'},
              'children': [
                {
                  'id': 'growSlot',
                  'tag': 'div',
                  'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '8px', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%', 'min-width': '0px'},
                  'children': [
                    {'id': 'ico', 'tag': 'div', 'style': {'display': 'block', 'width': '32px', 'height': '32px', 'flex-shrink': '0'}},
                    {
                      'id': 'meta',
                      'tag': 'div',
                      'style': {'display': 'block', 'min-width': '0px'},
                      'text': {'font-family': 'VarHvar', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                      'children': [{'text': 'Daily Focus'}],
                    },
                  ],
                },
                {
                  'id': 'badge',
                  'tag': 'div',
                  'style': {'display': 'block', 'padding-left': '8px', 'padding-right': '8px', 'white-space': 'nowrap'},
                  'text': {'font-family': 'VarHvar', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': 'Active'}],
                },
              ],
            },
          ],
        },
        width: 420,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('Expanded('));
      expect(code, isNot(contains('FlexLine(')));
    });
  });

  group('5. InlineFlow Reductions (_onBaseline threshold + WidgetSpan inline atoms)', () {
    test('plain align-items: baseline row raises standalone baseline threshold to 1.05 (emits stock Text, no InlineFlow)', () {
      // Shift font ascent/descent so Blink vs Skia baseline diff is ~0.85px (> 0.68 old threshold, < 1.05 new threshold)
      final shiftedFont = _writeVarTestFont(
        fontTmp.path,
        'BaseShift.ttf',
        upem: 1000,
        ascent: 870,
        descent: -130,
        baseAdvance: 520,
      );
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '400px'},
          'children': [
            {
              'id': 'brow',
              'tag': 'div',
              'style': {'display': 'flex', 'align-items': 'baseline', 'column-gap': '8px'},
              'children': [
                {
                  'id': 'num',
                  'tag': 'span',
                  'style': {'display': 'block', 'white-space': 'nowrap'},
                  'text': {'font-family': 'BaseShift', 'font-size': '20px', 'line-height': '25px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': '\$49'}],
                },
                {
                  'id': 'unit',
                  'tag': 'span',
                  'style': {'display': 'block', 'white-space': 'nowrap'},
                  'text': {'font-family': 'BaseShift', 'font-size': '13px', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': '/ mo'}],
                },
              ],
            },
          ],
        },
        width: 400,
        fonts: [
          {'family': 'BaseShift', 'file': shiftedFont, 'weight': 400},
        ],
      );
      expect(code, isNot(contains('InlineFlow(')));
      expect(code, contains('Row('));
    });

    test('auto-width inline-flex pill with paint-only :hover inside text lowers to WidgetSpan (no InlineFlow)', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '360px'},
          'text': {'font-family': 'VarHvar', 'font-size': '14px', 'line-height': '22px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {'text': 'Status: '},
            {
              'id': 'pill',
              'tag': 'span',
              'style': {
                'display': 'inline-flex',
                'align-items': 'center',
                'vertical-align': 'middle',
                'padding-left': '6px',
                'padding-right': '6px',
                'background-color': 'rgb(220, 252, 231)',
              },
              'text': {'font-family': 'VarHvar', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(22, 101, 52)'},
              'states': {
                'pill:hover': {
                  'style': {'background-color': 'rgb(187, 247, 208)'},
                },
              },
              'children': [
                {'text': 'LIVE'},
              ],
            },
            {'text': ' now'},
          ],
        },
        width: 360,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
        options: const Options(plain: true, states: true, verifyIr: true),
      );
      expect(code, contains('WidgetSpan('));
      expect(code, isNot(contains('InlineFlow(')));
    });
  });

  group('6. Tracks + TrackCell Reductions (grid.dart)', () {
    test('uniform multi-row fixed-height grid lowers to Column of Expanded Rows', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {
            'display': 'grid',
            'grid-template-columns': 'repeat(2, minmax(0px, 1fr))',
            'column-gap': '8px',
            'row-gap': '8px',
            'width': '360px',
            'height': '200px',
          },
          'children': [
            for (var i = 0; i < 4; i++)
              {
                'id': 'g$i',
                'tag': 'div',
                'style': {'display': 'block', 'background-color': 'rgb(240, 244, 248)'},
                'text': {'font-family': 'VarHvar', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [{'text': 'Cell $i'}],
              },
          ],
        },
        width: 360,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('Column('));
      expect(code, contains('Expanded('));
      expect(code, isNot(contains('Tracks(')));
    });

    test('justify-content: space-between & align-content: center map to stock Row/Column mainAxisAlignment', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {
            'display': 'grid',
            'grid-template-columns': '80px 80px',
            'justify-content': 'space-between',
            'align-content': 'center',
            'width': '320px',
            'height': '120px',
          },
          'children': [
            {'id': 'a', 'tag': 'div', 'style': {'display': 'block', 'height': '24px', 'background-color': 'rgb(10, 20, 30)'}},
            {'id': 'b', 'tag': 'div', 'style': {'display': 'block', 'height': '24px', 'background-color': 'rgb(40, 50, 60)'}},
          ],
        },
        width: 320,
      );
      expect(code, contains('mainAxisAlignment: .spaceBetween'));
      expect(code, contains('mainAxisAlignment: .center'));
      expect(code, isNot(contains('Tracks(')));
    });

    test('repeat(auto-fit/auto-fill, minmax(Mpx, 1fr)) lowers to stock LayoutBuilder with Spacer', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '640px'},
          'children': [
            {
              'id': 'fitGrid',
              'tag': 'div',
              'style': {
                'display': 'grid',
                'grid-template-columns': 'repeat(auto-fit, minmax(180px, 1fr))',
                'column-gap': '12px',
                'row-gap': '12px',
                'align-items': 'start',
              },
              'children': [
                for (var i = 0; i < 4; i++)
                  {
                    'id': 'fit$i',
                    'tag': 'div',
                    'style': {'display': 'block', 'height': '48px', 'background-color': 'rgb(226, 232, 240)'},
                  },
              ],
            },
            {
              'id': 'fillGrid',
              'tag': 'div',
              'style': {
                'display': 'grid',
                'grid-template-columns': 'repeat(auto-fill, minmax(min(100%, 160px), 1fr))',
                'column-gap': '10px',
                'row-gap': '10px',
              },
              'children': [
                for (var i = 0; i < 3; i++)
                  {
                    'id': 'fill$i',
                    'tag': 'div',
                    'style': {'display': 'block', 'height': '48px', 'background-color': 'rgb(203, 213, 225)'},
                  },
              ],
            },
          ],
        },
        width: 640,
      );
      expect(code, contains('LayoutBuilder('));
      expect(code, contains('math.max'));
      expect(code, contains('Spacer()'));
      expect(code, isNot(contains('Tracks(')));
    });

    test('repeat(auto-fit, ...) inside an intrinsic ancestor safely keeps Tracks (no LayoutBuilder in Intrinsic)', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '640px'},
          'children': [
            {
              'id': 'ib',
              'tag': 'div',
              'style': {'display': 'inline-block'},
              'children': [
                {
                  'id': 'innerGrid',
                  'tag': 'div',
                  'style': {
                    'display': 'grid',
                    'grid-template-columns': 'repeat(auto-fit, minmax(120px, 1fr))',
                    'column-gap': '8px',
                  },
                  'children': [
                    {'id': 'x0', 'tag': 'div', 'style': {'display': 'block', 'height': '24px'}},
                    {'id': 'x1', 'tag': 'div', 'style': {'display': 'block', 'height': '24px'}},
                  ],
                },
              ],
            },
          ],
        },
        width: 640,
      );
      expect(code, contains('Tracks('));
      expect(code, isNot(contains('LayoutBuilder(')));
    });

    test('inline-grid (px/auto), single-row 1fr auto, and explicit grid-template-rows lower to stock Row/Column', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '480px'},
          'children': [
            // inline-grid with px tracks -> Row(mainAxisSize: .min)
            {
              'id': 'ig',
              'tag': 'div',
              'style': {'display': 'inline-grid', 'grid-template-columns': '40px 60px', 'column-gap': '8px'},
              'children': [
                {'id': 'ig0', 'tag': 'div', 'style': {'display': 'block', 'height': '24px'}},
                {'id': 'ig1', 'tag': 'div', 'style': {'display': 'block', 'height': '24px'}},
              ],
            },
            // single-row 1fr auto
            {
              'id': 'frAuto',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': 'minmax(0px, 1fr) auto', 'column-gap': '8px'},
              'children': [
                {
                  'id': 'fa0',
                  'tag': 'div',
                  'style': {'display': 'block'},
                  'text': {'font-family': 'VarHvar', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': 'Headline'}],
                },
                {
                  'id': 'fa1',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '48px', 'height': '24px'},
                },
              ],
            },
            // explicit grid-template-rows: 48px 1fr 40px
            {
              'id': 'shell',
              'tag': 'div',
              'style': {
                'display': 'grid',
                'grid-template-columns': '1fr',
                'grid-template-rows': '48px 1fr 40px',
                'height': '320px',
              },
              'children': [
                {'id': 'hdr', 'tag': 'div', 'style': {'display': 'block', 'height': '24px'}},
                {'id': 'body', 'tag': 'div', 'style': {'display': 'block', 'height': '80px'}},
                {'id': 'ftr', 'tag': 'div', 'style': {'display': 'block', 'height': '20px'}},
              ],
            },
          ],
        },
        width: 480,
        fonts: [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
      );
      expect(code, contains('mainAxisSize: .min'));
      expect(code, contains('SizedBox(height: 48'));
      expect(code, contains('SizedBox(height: 40'));
      expect(code, isNot(contains('Tracks(')));
    });
  });

  group('7. Live Flutter Render & 1.0x / 1.3x / 1.5x Overflow Verification', () {
    test('all Wave 20 lowered stock widgets render with 0 errors and 0 overflows across 320..820px and 1.0x/1.3x/1.5x', () async {
      final tmp = Directory.systemTemp.createTempSync('h2f_w20_live_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'fonts': [
          {'family': 'VarHvar', 'file': varHvarFont, 'weight': '100 900', 'variable': true},
        ],
        'root': {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'padding-left': '12px', 'padding-right': '12px'},
          'text': {'font-family': 'VarHvar', 'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
          'children': [
            // 1. Fixed-layout table with full-row colspan banner split
            {
              'id': 'tbl',
              'tag': 'table',
              'style': {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              'children': [
                {
                  'id': 'tb',
                  'tag': 'tbody',
                  'style': {'display': 'table-row-group'},
                  'children': [
                    {
                      'id': 'tr0',
                      'tag': 'tr',
                      'style': {'display': 'table-row'},
                      'children': [
                        {'id': 'td0', 'tag': 'td', 'style': {'display': 'table-cell', 'width': '40%'}, 'children': [{'text': 'Ask 94.2'}]},
                        {'id': 'td1', 'tag': 'td', 'style': {'display': 'table-cell', 'width': '30%'}, 'children': [{'text': '1.20'}]},
                        {'id': 'td2', 'tag': 'td', 'style': {'display': 'table-cell', 'width': '30%'}, 'children': [{'text': '113K'}]},
                      ],
                    },
                    {
                      'id': 'trBanner',
                      'tag': 'tr',
                      'style': {'display': 'table-row', 'background-color': 'rgb(241, 245, 249)'},
                      'children': [
                        {'id': 'tdBan', 'tag': 'td', 'attrs': {'colspan': '3'}, 'style': {'display': 'table-cell'}, 'children': [{'text': 'SPREAD 0.50'}]},
                      ],
                    },
                    {
                      'id': 'tr1',
                      'tag': 'tr',
                      'style': {'display': 'table-row'},
                      'children': [
                        {'id': 'td3', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': 'Bid 94.1'}]},
                        {'id': 'td4', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': '2.50'}]},
                        {'id': 'td5', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': '235K'}]},
                      ],
                    },
                  ],
                },
              ],
            },
            // 2. Single-child centered flex + baseline synthesis row + Spacer() auto-margin row
            {
              'id': 'centerBox',
              'tag': 'div',
              'style': {'display': 'flex', 'justify-content': 'center', 'align-items': 'center', 'height': '40px', 'background-color': 'rgb(248, 250, 252)'},
              'children': [
                {'id': 'cPill', 'tag': 'div', 'style': {'display': 'block', 'width': '80px', 'height': '20px', 'background-color': 'rgb(59, 130, 246)'}},
              ],
            },
            {
              'id': 'baseRow',
              'tag': 'div',
              'style': {'display': 'flex', 'align-items': 'baseline', 'column-gap': '6px'},
              'children': [
                {'id': 'bDot', 'tag': 'div', 'style': {'display': 'block', 'width': '10px', 'height': '10px', 'background-color': 'rgb(16, 185, 129)', 'flex-shrink': '0'}},
                {'id': 'bLbl', 'tag': 'span', 'style': {'display': 'block', 'white-space': 'nowrap'}, 'text': {'font-family': 'VarHvar', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'}, 'children': [{'text': 'Live'}]},
              ],
            },
            {
              'id': 'autoRow',
              'tag': 'div',
              'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '8px'},
              'children': [
                {'id': 'aLeft', 'tag': 'div', 'style': {'display': 'block', 'min-width': '0px', 'flex-shrink': '1'}, 'children': [{'text': 'Workspace'}]},
                {'id': 'aRight', 'tag': 'div', 'style': {'display': 'block', 'margin-left': 'auto', 'width': '48px', 'height': '24px', 'flex-shrink': '0', 'background-color': 'rgb(226, 232, 240)'}},
              ],
            },
            // 3. Inline WidgetSpan atom
            {
              'id': 'inlineP',
              'tag': 'div',
              'style': {'display': 'block'},
              'text': {'font-family': 'VarHvar', 'font-size': '13px', 'line-height': '22px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {'text': 'Build '},
                {
                  'id': 'inPill',
                  'tag': 'span',
                  'style': {'display': 'inline-flex', 'vertical-align': 'middle', 'padding-left': '6px', 'padding-right': '6px', 'background-color': 'rgb(220, 252, 231)'},
                  'text': {'font-family': 'VarHvar', 'font-size': '11px', 'line-height': '16px', 'color': 'rgb(22, 101, 52)'},
                  'children': [{'text': 'PASS'}],
                },
                {'text': ' ready'},
              ],
            },
            // 4. Stretch Wrap chips
            {
              'id': 'wrapRow',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-wrap': 'wrap', 'align-items': 'stretch', 'column-gap': '8px', 'row-gap': '8px'},
              'children': [
                for (var i = 0; i < 4; i++)
                  {'id': 'wChip$i', 'tag': 'div', 'style': {'display': 'block', 'width': '84px', 'height': '26px', 'background-color': 'rgb(226, 232, 240)'}},
              ],
            },
            // 5. repeat(auto-fit) + repeat(auto-fill) LayoutBuilder grids
            {
              'id': 'autoFit',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': 'repeat(auto-fit, minmax(140px, 1fr))', 'column-gap': '8px', 'row-gap': '8px'},
              'children': [
                for (var i = 0; i < 3; i++)
                  {'id': 'af$i', 'tag': 'div', 'style': {'display': 'block', 'height': '40px', 'background-color': 'rgb(219, 234, 254)'}},
              ],
            },
            {
              'id': 'autoFill',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': 'repeat(auto-fill, minmax(min(100%, 140px), 1fr))', 'column-gap': '8px', 'row-gap': '8px'},
              'children': [
                for (var i = 0; i < 2; i++)
                  {'id': 'al$i', 'tag': 'div', 'style': {'display': 'block', 'height': '40px', 'background-color': 'rgb(224, 231, 255)'}},
              ],
            },
            // 6. Uniform multi-row fixed-height grid (Expanded rows) + explicit grid-template-rows
            {
              'id': 'fixedGrid',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': 'repeat(2, minmax(0px, 1fr))', 'column-gap': '8px', 'row-gap': '8px', 'height': '160px'},
              'children': [
                for (var i = 0; i < 4; i++)
                  {'id': 'fg$i', 'tag': 'div', 'style': {'display': 'block', 'background-color': 'rgb(241, 245, 249)'}, 'children': [{'text': 'Box $i'}]},
              ],
            },
            {
              'id': 'explicitRows',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': '1fr', 'grid-template-rows': '40px 1fr 32px', 'height': '160px'},
              'children': [
                {'id': 'er0', 'tag': 'div', 'style': {'display': 'block', 'height': '20px'}},
                {'id': 'er1', 'tag': 'div', 'style': {'display': 'block', 'height': '40px'}},
                {'id': 'er2', 'tag': 'div', 'style': {'display': 'block', 'height': '18px'}},
              ],
            },
          ],
        },
      }, id: 'w20_live');

      final pkgDir = Directory('${tmp.path}/pkg')..createSync(recursive: true);
      writePackage([page], pkgDir.path, name: 'w20_live', options: const Options(plain: true, states: true, verifyIr: true));

      final generated = File('${pkgDir.path}/lib/src/w20_live.dart').readAsStringSync();
      expect(generated, isNot(contains('TableBox(')));
      expect(generated, isNot(contains('Tracks(')));
      expect(generated, isNot(contains('FlexLine(')));
      expect(generated, isNot(contains('InlineFlow(')));
      expect(generated, contains('LayoutBuilder('));

      File('${pkgDir.path}/test/render_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w20_live/w20_live.dart';

void main() {
  testWidgets('Wave 20 stock widgets render cleanly across 320..820px and 1.0x/1.3x/1.5x', (tester) async {
    addTearDown(tester.view.reset);
    for (final (w, s) in const [(320.0, 1.0), (390.0, 1.3), (390.0, 1.5), (820.0, 1.0), (820.0, 1.5)]) {
      tester.view.physicalSize = Size(w, 1200);
      tester.view.devicePixelRatio = 1.0;
      final errors = <String>[];
      final prev = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString());
      try {
        await tester.pumpWidget(
          WidgetsApp(
            key: ValueKey('\$w@\$s'),
            color: const Color(0xFFFFFFFF),
            builder: (context, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(s)),
              child: const W20Live(),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'exception at \$w@\$s');
        expect(errors, isEmpty, reason: 'overflow/error at \$w@\$s: \$errors');
      } finally {
        FlutterError.onError = prev;
      }
    }
  });
}
''');

      var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
      if (pub.exitCode != 0) {
        pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: pkgDir.path);
      }
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final run = await Process.run(_flutter, ['test', '--no-pub', 'test/render_test.dart'], workingDirectory: pkgDir.path);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
