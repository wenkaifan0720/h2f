/// Wave 19A — Visual Fidelity & 1.0x/1.3x/1.5x Overflow Closure unit & live
/// Flutter widget tests.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

String _emit(
  Map<String, dynamic> root, {
  double width = 390,
  double height = 844,
  List<int> widths = const [],
  List<Map<String, dynamic>> fonts = const [],
  Options options = const Options(plain: true),
}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': height},
    if (widths.isNotEmpty) 'widths': widths,
    if (fonts.isNotEmpty) 'fonts': fonts,
    'root': root,
  }, id: 'w19_test');
  return (Emitter(page, Tokens(), options: options)..lower()).render();
}

/// Builds a minimal TrueType font with glyph advances for [ranges] and custom
/// ascent/descent metrics (per 1000 upem) so tests run hermetically on both
/// macOS and Linux CI without depending on host system fonts.
String _writeTestFont(
  String dir,
  String fileName,
  List<(int, int)> ranges, {
  int advance = 520,
  int ascent = 800,
  int descent = -200,
}) {
  final file = File('$dir/$fileName');
  if (file.existsSync()) return file.path;

  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, 1000);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, ascent)
    ..setInt16(6, descent)
    ..setUint16(34, 2);
  final hmtx = ByteData(8)
    ..setUint16(0, advance)
    ..setUint16(4, advance);
  final chars = [
    for (final (from, to) in ranges)
      for (var c = from; c <= to; c++) c,
  ];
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
      ..setUint32(36 + 12 * i, 1);
  }
  final tables = <String, ByteData>{'cmap': cmap, 'head': head, 'hhea': hhea, 'hmtx': hmtx};

  final out = BytesBuilder();
  final directory = ByteData(12 + 16 * tables.length)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, tables.length);
  var offset = directory.lengthInBytes;
  for (final (i, entry) in tables.entries.indexed) {
    for (var k = 0; k < 4; k++) {
      directory.setUint8(12 + 16 * i + k, entry.key.codeUnitAt(k));
    }
    directory
      ..setUint32(20 + 16 * i, offset)
      ..setUint32(24 + 16 * i, entry.value.lengthInBytes);
    offset += entry.value.lengthInBytes;
  }
  out.add(directory.buffer.asUint8List());
  for (final table in tables.values) {
    out.add(table.buffer.asUint8List());
  }
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(out.takeBytes());
  return file.path;
}

void main() {
  group('Wave 19A Part B — Visual Fidelity Pack', () {
    late Directory fontTmp;
    late String sansFont;
    late String monoFont;
    late String symFont;

    setUpAll(() {
      fontTmp = Directory.systemTemp.createTempSync('h2f_w19_fonts_');
      // Latin-only bundled sans font (ascent 820, descent -180)
      sansFont = _writeTestFont(
        fontTmp.path,
        'SansTest.ttf',
        const [(0x20, 0x7E)],
        advance: 540,
        ascent: 820,
        descent: -180,
      );
      // Mono font with noticeably shifted ascent/descent (ascent 700, descent -300)
      monoFont = _writeTestFont(
        fontTmp.path,
        'MonoTest.ttf',
        const [(0x20, 0x7E)],
        advance: 600,
        ascent: 700,
        descent: -300,
      );
      // Symbol/fallback font covering U+2318 (⌘), U+2600 (☀), U+2713 (✓), U+1F3D4 (🏔)
      symFont = _writeTestFont(
        fontTmp.path,
        'SymTest.ttf',
        const [(0x20, 0x7E), (0x2190, 0x21FF), (0x2300, 0x23FF), (0x2600, 0x27BF), (0x1F3D4, 0x1F3D4)],
        advance: 700,
        ascent: 800,
        descent: -200,
      );
    });

    tearDownAll(() {
      if (fontTmp.existsSync()) fontTmp.deleteSync(recursive: true);
    });

    test('B.1: inline <svg> inside block preserves CSS 2.1 §10.8.1 strut top+bottom padding', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'text': {'font-family': 'SansTest', 'font-size': '15px', 'line-height': '23.25px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {
              'id': 'wrap',
              'tag': 'div',
              'style': {'display': 'block'},
              'text': {'font-family': 'SansTest', 'font-size': '15px', 'line-height': '23.25px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {
                  'id': 'ico',
                  'tag': 'svg',
                  'style': {'overflow-x': 'hidden', 'overflow-y': 'hidden'},
                  'svg': '<svg width="16" height="16" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/></svg>',
                },
              ],
            },
          ],
        },
        fonts: [
          {'family': 'SansTest', 'file': sansFont, 'weight': 400},
        ],
      );
      // Must stay stock Padding (not InlineFlow) and reserve strut above + below 16px SVG in 23.25px line box.
      expect(code, isNot(contains('InlineFlow(')));
      expect(code, anyOf(contains('EdgeInsets.only('), contains('const .only(')));
      expect(code, contains('bottom:'));
    });

    test('B.2: unbundled system font under packaged _textBase emits inherit: false to prevent package poisoning', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'text': {'font-family': 'SansTest', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            for (var i = 0; i < 4; i++)
              {
                'id': 'p$i',
                'tag': 'p',
                'style': {'display': 'block'},
                'text': {'font-family': 'SansTest', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Bundled sans body line $i'},
                ],
              },
            {
              'id': 'sysBtn',
              'tag': 'button',
              'style': {'display': 'block'},
              'text': {'font-family': 'Arial', 'font-size': '13px', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {'text': 'System Arial Label'},
              ],
            },
            {
              'id': 'mixedP',
              'tag': 'p',
              'style': {'display': 'block'},
              'text': {'font-family': 'SansTest', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {'text': 'Hello '},
                {
                  'id': 'sysSpan',
                  'tag': 'span',
                  'style': {'display': 'inline'},
                  'text': {'font-family': 'Arial', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                  'children': [
                    {'text': 'Arial span'},
                  ],
                },
              ],
            },
          ],
        },
        fonts: [
          {'family': 'SansTest', 'file': sansFont, 'weight': 400},
          {'family': 'Arial', 'file': '/System/Library/Fonts/Supplemental/Arial.ttf', 'weight': 400, 'system': true},
        ],
        options: const Options(plain: true, package: 'my_app'),
      );
      // `_textBase` pre-prefixes `packages/my_app/SansTest` with NO `package:`
      // parameter so `Arial` merges with `_package == null` (zero package
      // poisoning) and nested spans under a packaged parent emit `inherit: false`.
      expect(code, contains("fontFamily: 'packages/my_app/SansTest'"));
      expect(code, isNot(contains("DefaultTextStyle(style: const TextStyle(color: Color(0xFF000000), fontFamily: 'SansTest', package: 'my_app'")));
      expect(code, contains("fontFamily: 'Arial'"));
      expect(code, contains('inherit: false'));
    });

    test('B.3: narrowGridKeepWords traverses horizontal flex rows inside minmax(0, 1fr) grids', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '360px'},
          'children': [
            {
              'id': 'grid',
              'tag': 'div',
              'style': {
                'display': 'grid',
                'grid-template-columns': 'repeat(4, minmax(0px, 1fr))',
                'column-gap': '8px',
                'width': '360px',
              },
              'children': [
                for (var i = 0; i < 4; i++)
                  {
                    'id': 'col$i',
                    'tag': 'div',
                    'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '6px', 'min-width': '0px'},
                    'children': [
                      {
                        'id': 'dot$i',
                        'tag': 'div',
                        'style': {'display': 'block', 'width': '20px', 'height': '20px', 'flex-shrink': '0'},
                      },
                      {
                        'id': 'lbl$i',
                        'tag': 'div',
                        'style': {'display': 'block', 'min-width': '0px', 'flex-shrink': '1'},
                        'text': {
                          'font-family': 'SansTest',
                          'font-size': '14px',
                          'line-height': '20px',
                          'color': 'rgb(0, 0, 0)',
                        },
                        'children': [
                          {'text': 'Status InProgressReview'},
                        ],
                      },
                    ],
                  },
              ],
            },
          ],
        },
        width: 360,
        fonts: [
          {'family': 'SansTest', 'file': sansFont, 'weight': 400},
        ],
      );
      expect(code, contains('LineBox('));
    });

    test('B.4: cross-font-family inline span with same font-size emits CSS 2.1 §10.8.1 StrutStyle', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'children': [
            {
              'id': 'kpi',
              'tag': 'div',
              'style': {'display': 'block'},
              'text': {
                'font-family': 'SansTest',
                'font-size': '30px',
                'line-height': '36px',
                'white-space': 'nowrap',
                'color': 'rgb(0, 0, 0)',
              },
              'children': [
                {
                  'id': 'num',
                  'tag': 'span',
                  'style': {'display': 'inline'},
                  'text': {
                    'font-family': 'MonoTest',
                    'font-size': '30px',
                    'line-height': '36px',
                    'white-space': 'nowrap',
                    'color': 'rgb(0, 0, 0)',
                  },
                  'children': [
                    {'text': r'$124,890'},
                  ],
                },
              ],
            },
          ],
        },
        fonts: [
          {'family': 'SansTest', 'file': sansFont, 'weight': 400},
          {'family': 'MonoTest', 'file': monoFont, 'weight': 400},
        ],
      );
      // SansTest (820/-180) vs MonoTest (700/-300) at 30px shifts ascent/descent
      // by 3.6px > 0.5px even with identical font-size & !wraps -> must emit StrutStyle.
      expect(code, contains('StrutStyle('));
    });

    test('B.4b: fractional lhFrac in [0.05, 0.25) with lhRound > lhFloor aligns baseline via floor(lh)', () {
      // Archivo-like metrics (ascent 878, descent -210): at 13px/18.85px,
      // exactBlinkAsc - skiaBase = -0.492px <= -0.45 -> needs LineBox baseline floor.
      // Unshifted SansTest (820/-180) has +0.19px diff -> stays stock Text.
      final shiftedSans = _writeTestFont(
        fontTmp.path,
        'ArchivoLike.ttf',
        const [(0x20, 0x7E)],
        advance: 540,
        ascent: 878,
        descent: -210,
      );
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'children': [
            {
              'id': 'para',
              'tag': 'p',
              'style': {'display': 'block', 'width': '240px'},
              'text': {
                'font-family': 'ArchivoLike',
                'font-size': '13px',
                'line-height': '18.85px',
                'color': 'rgb(0, 0, 0)',
              },
              'children': [
                {
                  'text':
                      'A multi-line paragraph with 13px font size and 18.85px line height that wraps across multiple lines in the card.',
                },
              ],
            },
          ],
        },
        fonts: [
          {'family': 'ArchivoLike', 'file': shiftedSans, 'weight': 400},
        ],
      );
      expect(code, contains('LineBox('));
      expect(code, contains('lineHeight: 18.85'));
    });

    test('B.5: technical symbols (⌘) and VS16 emoji (☀️ / 🏔️) in bundled fonts receive fallback families', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'children': [
            {
              'id': 'shortcut',
              'tag': 'div',
              'style': {'display': 'block'},
              'text': {'font-family': 'SansTest, sans-serif', 'font-size': '13px', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {
                  'id': 'kbd',
                  'tag': 'kbd',
                  'style': {'display': 'inline'},
                  'children': [
                    {'text': '⌘K'},
                  ],
                },
              ],
            },
            {
              'id': 'weather',
              'tag': 'span',
              'style': {'display': 'block'},
              'text': {'font-family': 'SansTest, sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {'text': '☀️ 🏔️'},
              ],
            },
          ],
        },
        fonts: [
          {'family': 'SansTest', 'file': sansFont, 'weight': 400},
          {'family': 'SymTest', 'file': symFont, 'weight': 400},
        ],
        options: const Options(plain: true, package: 'my_app'),
      );
      // Bundled SansTest lacks ⌘ (U+2318) and ☀️/🏔️ (U+2600+FE0F / U+1F3D4+FE0F):
      // fallback list must include SymTest and Apple Color Emoji.
      expect(code, contains('SymTest'));
      expect(code, contains('Apple Color Emoji'));
    });

    test('B.6: border-collapse scans ALL rows for outer left/right border without smearing single-row accent', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px'},
        'children': [
          {
            'id': 'tbl',
            'tag': 'table',
            'style': {
              'display': 'table',
              'width': '100%',
              'border-collapse': 'collapse',
              'border-left-width': '0px',
              'border-left-style': 'solid',
              'border-left-color': 'rgb(51, 51, 51)',
            },
            'children': [
              {
                'id': 'tr0',
                'tag': 'tr',
                'style': {'display': 'table-row'},
                'children': [
                  {
                    'id': 'td0',
                    'tag': 'td',
                    'style': {'display': 'table-cell', 'border-left-width': '0px', 'border-left-style': 'none'},
                    'children': [
                      {'text': 'Header'},
                    ],
                  },
                ],
              },
              {
                'id': 'tr1',
                'tag': 'tr',
                'style': {'display': 'table-row'},
                'children': [
                  {
                    'id': 'td1',
                    'tag': 'td',
                    'style': {
                      'display': 'table-cell',
                      'border-left-width': '4px',
                      'border-left-style': 'solid',
                      'border-left-color': 'rgb(0, 169, 224)',
                    },
                    'children': [
                      {'text': 'Active Row'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      // Outer table reserves 2px half-border width (transparent, no smear onto header row),
      // while td1 itself paints the 2px blue accent inside its own cell.
      expect(code, contains(RegExp(r'BorderSide\(color: Color\(0x00000000\), width: 2,?\)')));
      expect(code, contains('0xFF00A9E0'));
    });

    test('B.7: nested repeat(N, minmax(0, 1fr)) inside intrinsic-sizing flex row keeps Tracks', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'row', 'width': '600px'},
        'children': [
          {
            'id': 'nestedGrid',
            'tag': 'div',
            'style': {
              'display': 'grid',
              'grid-template-columns': 'repeat(2, minmax(0px, 1fr))',
              'column-gap': '8px',
            },
            'children': [
              {
                'id': 'c1',
                'tag': 'div',
                'style': {'display': 'block'},
                'children': [
                  {'text': 'First column wrapping text'},
                ],
              },
              {
                'id': 'c2',
                'tag': 'div',
                'style': {'display': 'block'},
                'children': [
                  {'text': 'Second column wrapping text'},
                ],
              },
            ],
          },
          {
            'id': 'sib',
            'tag': 'div',
            'style': {'display': 'block', 'width': '120px', 'flex-shrink': '0'},
            'children': [
              {'text': 'Sidebar'},
            ],
          },
        ],
      }, width: 600);
      expect(code, contains('Tracks('));
    });

    test('B.8: native form controls — range overlaps margin with descender and textarea preserves fractional line-height', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'text': {'font-family': 'SansTest', 'font-size': '14px', 'line-height': '20.3px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {
              'id': 'rangeWrap',
              'tag': 'div',
              'style': {'display': 'block'},
              'text': {'font-family': 'SansTest', 'font-size': '14px', 'line-height': '20.3px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {
                  'id': 'rng',
                  'tag': 'input',
                  'attrs': {'type': 'range', 'min': '1', 'max': '10', 'value': '4'},
                  'control': {'kind': 'range', 'value': '4', 'disabled': false},
                  'style': {
                    'display': 'inline-block',
                    'width': '100%',
                    'margin-top': '2px',
                    'margin-bottom': '2px',
                  },
                },
              ],
            },
            {
              'id': 'ta',
              'tag': 'textarea',
              'attrs': {'rows': '2'},
              'control': {'kind': 'textarea', 'value': 'Single line note', 'disabled': false},
              'style': {'display': 'inline-block', 'width': '100%', 'line-height': '19.6px'},
              'text': {'font-family': 'SansTest', 'font-size': '14px', 'line-height': '19.6px', 'color': 'rgb(0, 0, 0)'},
            },
          ],
        },
        fonts: [
          {'family': 'SansTest', 'file': sansFont, 'weight': 400},
        ],
      );
      // Textarea with 19.6px fractional line-height gets LineBox(lineHeight: 19.6).
      expect(code, contains('lineHeight: 19.6'));
      // Range input with margin-bottom: 2px inside 20.3px line-height (descender ~5.97px)
      // must NOT add 2 + 5.97 = 7.97px; bottom must be max(2, 5.97) = 5.97px.
      expect(code, isNot(contains('bottom: 7.9')));
    });

    test('B.9: word-break: break-all routes to InlineFlow(wordBreak: WordBreak.breakAll)', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '220px'},
        'children': [
          {
            'id': 'url',
            'tag': 'div',
            'style': {'display': 'block', 'word-break': 'break-all'},
            'text': {
              'font-size': '12px',
              'line-height': '16px',
              'word-break': 'break-all',
              'overflow-wrap': 'anywhere',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': '38 pages · Extracted 142 tabular currency rows'},
            ],
          },
        ],
      });
      expect(code, contains('InlineFlow('));
      expect(code, anyOf(contains('WordBreak.breakAll'), contains('wordBreak: .breakAll')));
    });

    test('B.10: inline <svg><text> inherits CSS font-family and expands non-zero letter-spacing', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'text': {'font-family': 'SansTest, sans-serif', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {
              'id': 'poster',
              'tag': 'svg',
              'style': {'display': 'block', 'width': '300px', 'height': '120px'},
              'svg':
                  '<svg viewBox="0 0 300 120" width="300" height="120">'
                  '<text x="150" y="40" text-anchor="middle" font-size="10" letter-spacing="2px">SIDE A</text>'
                  '<text x="20" y="80" font-size="12">Plain Label</text>'
                  '</svg>',
            },
          ],
        },
        fonts: [
          {'family': 'SansTest', 'file': sansFont, 'weight': 400},
        ],
        options: const Options(plain: true, package: 'my_app'),
      );
      // Both <text> elements inherit bundled SansTest (`packages/my_app/SansTest`),
      // and `SIDE A` with letter-spacing="2px" expands into per-character positioned <text> nodes.
      expect(code, contains('packages/my_app/SansTest'));
      expect(code, anyOf(contains('>S</text><text'), contains("'S'")));
      expect(code, contains('>Plain Label</text>'));
    });
  });

  group('Wave 19A Part A — Overflow & Unbounded-Constraint Guards', () {
    test('A.1 / MSJSX Bug 4: nested growing row inside exhausted flex slot does not lower to overflowing Row', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px', 'padding-left': '16px', 'padding-right': '16px'},
        'children': [
          {
            'id': 'outerRow',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
            'children': [
              {
                'id': 'fixedLeft',
                'tag': 'div',
                'style': {'display': 'block', 'width': '340px', 'height': '40px', 'flex-shrink': '0'},
              },
              {
                'id': 'squeezedRight',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'min-width': '0px', 'flex-shrink': '1'},
                'children': [
                  {
                    'id': 'growItem',
                    'tag': 'div',
                    'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0px', 'min-width': '0px'},
                    'children': [
                      {'text': 'Summary'},
                    ],
                  },
                  {
                    'id': 'rigidRight',
                    'tag': 'div',
                    'style': {'display': 'block', 'flex-shrink': '0', 'white-space': 'nowrap'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'white-space': 'nowrap'},
                    'children': [
                      {'text': 'Add to Bag · \$49'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      // Outer row exhausts available room (340 + 12 > 358 -> room <= 6px); inner
      // row with growing + rigid item must stay FlexLine (not bare Row that overflows).
      expect(code, contains('FlexLine('));
    });

    test('A.3 / O-9: dual-axis overflow: auto preserves ScrollBox(vertical: true, horizontal: true)', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px'},
        'children': [
          {
            'id': 'scroller',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '200px',
              'overflow-x': 'auto',
              'overflow-y': 'auto',
            },
            'children': [
              {
                'id': 'wideInner',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column'},
                'children': [
                  {
                    'id': 'wideBar',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '800px', 'height': '300px'},
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(code, contains('ScrollBox(vertical: true, horizontal: true'));
    });

    test('A.3 / O-9: horizontal scroller wrapping a Table with FlexColumnWidth keeps ScrollBox (no unbounded Table crash)', () async {
      final tmp = Directory.systemTemp.createTempSync('h2f_w19_scroll_tbl_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'root': {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '390px'},
          'children': [
            {
              'id': 'hscroll',
              'tag': 'div',
              'style': {'display': 'block', 'width': '100%', 'overflow-x': 'auto', 'overflow-y': 'visible'},
              'children': [
                {
                  'id': 'tbl',
                  'tag': 'table',
                  'style': {
                    'display': 'table',
                    'width': '100%',
                    'min-width': '640px',
                    'table-layout': 'fixed',
                    'border-collapse': 'collapse',
                  },
                  'children': [
                    {
                      'id': 'tr0',
                      'tag': 'tr',
                      'style': {'display': 'table-row'},
                      'children': [
                        for (var c = 0; c < 4; c++)
                          {
                            'id': 'td$c',
                            'tag': 'td',
                            'style': {'display': 'table-cell', 'width': '160px', 'padding-left': '8px', 'padding-right': '8px'},
                            'children': [
                              {'text': 'Column $c Value'},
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
      }, id: 'scroll_tbl');

      final pkgDir = Directory('${tmp.path}/pkg')..createSync(recursive: true);
      writePackage([page], pkgDir.path, name: 'w19_scroll_tbl', options: const Options(plain: true, verifyIr: true));

      File('${pkgDir.path}/test/render_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w19_scroll_tbl/w19_scroll_tbl.dart';

void main() {
  testWidgets('scroll table renders with 0 errors across 320px/390px and 1.0x/1.5x', (tester) async {
    addTearDown(tester.view.reset);
    for (final (w, s) in const [(320.0, 1.0), (390.0, 1.5)]) {
      tester.view.physicalSize = Size(w, 800);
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
              child: const ScrollTbl(),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(errors, isEmpty);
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
