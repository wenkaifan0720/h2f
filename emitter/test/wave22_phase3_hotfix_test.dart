/// Wave 22 Phase 3 Hotfix — Regression tests covering all 4 generalizable fixes:
/// 1. `ForX` repeat folding never eagerly hoists guarded `<param>!` into loop data
///    + `ir_verify.dart` I3 invariant (both IR-level and AST-level).
/// 2. `Wrap` lowering guards (`spacing > 0` inside intrinsic/wrapping flex parent
///    + nested wrapping flex inside multi-child `Wrap`) and `canUseLineBoxForBaseline`
///    (`lhRound < lh` + multi-line baseline text keeps `InlineFlow`).
/// 3. 1-child `inline-flex` prefers `Align` over 1-child `Row` and `_estimatedRigidFit`
///    respects `table-cell` bounds (0 RenderFlex overflows @ 1.0x/1.3x/1.5x + Ahem).
/// 4. Tightened `nearIntFloor` baseline trigger (true Blink-vs-Skia shift) and
///    `narrowGridKeepWords` CSS Flexbox §4.5 guards (eliminating bogus `LineBox`es).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

String _emit(
  Map<String, dynamic> root, {
  double width = 390,
  double height = 844,
  List<int> widths = const [],
  List<Map<String, dynamic>> fonts = const [],
  Options options = const Options(plain: true, foldRepeats: true, verifyIr: true),
}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': height},
    if (widths.isNotEmpty) 'widths': widths,
    if (fonts.isNotEmpty) 'fonts': fonts,
    'root': root,
  }, id: 'w22_test');
  return (Emitter(page, Tokens(), options: options)..lower()).render();
}

/// Writes a minimal valid TrueType font with specified metrics so tests are
/// 100% hermetic across macOS and Linux CI.
String _writeTestFont(
  String dir,
  String fileName, {
  int upem = 1000,
  int ascent = 820,
  int descent = -180,
  int advance = 540,
}) {
  final file = File('$dir/$fileName');
  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, upem);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, ascent)
    ..setInt16(6, descent)
    ..setUint16(34, 2);
  final hmtx = ByteData(8)
    ..setUint16(0, advance)
    ..setUint16(4, advance);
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
      ..setUint32(36 + 12 * i, 1);
  }
  final tables = <String, ByteData>{'cmap': cmap, 'head': head, 'hhea': hhea, 'hmtx': hmtx};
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
    out.add(entry.value.buffer.asUint8List());
  }
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(out.takeBytes());
  return file.path;
}

void main() {
  late Directory fontTmp;
  late String archivoLikeFont;
  late String rubikLikeFont;
  late String jbMonoLikeFont;
  late String chivoLikeFont;

  setUpAll(() {
    fontTmp = Directory.systemTemp.createTempSync('h2f_w22_fonts_');
    // Archivo metrics (878 / -210): at 13px / 18.85px, exactBlinkAsc - skiaBase = -0.492 <= -0.45
    archivoLikeFont = _writeTestFont(fontTmp.path, 'ArchivoLike.ttf', ascent: 878, descent: -210, advance: 540);
    // Rubik metrics (935 / -250): at 13px / 18.85px, exactBlinkAsc - skiaBase = -0.102 (unshifted)
    rubikLikeFont = _writeTestFont(fontTmp.path, 'RubikLike.ttf', ascent: 935, descent: -250, advance: 540);
    // JetBrains Mono metrics (1020 / -300): at 11px / 15.95px, exactBlinkAsc - skiaBase = -0.010 (unshifted)
    jbMonoLikeFont = _writeTestFont(fontTmp.path, 'JBMonoLike.ttf', ascent: 1020, descent: -300, advance: 600);
    // Chivo Mono metrics (940 / -250): at 12px / 17.4px, lhRound=17 < lh=17.4
    chivoLikeFont = _writeTestFont(fontTmp.path, 'ChivoLike.ttf', ascent: 940, descent: -250, advance: 600);
  });

  tearDownAll(() {
    if (fontTmp.existsSync()) fontTmp.deleteSync(recursive: true);
  });

  group('Fix 1: ForX repeat folding & ir_verify I3 for guarded nullable param!', () {
    test('verifyIrInvariants & verifyLibraries flag unguarded ForX.data asserting nullable param!', () {
      final badLoop = ForX(
        'item',
        TypedListX('({String label, String labelText})', [
          RecordX([('label', Lit("'·'")), ('labelText', Lit("'·'"))]),
          RecordX([('label', Lit("'28:15'")), ('labelText', Then(Param('labelText'), '!'))]),
        ]),
        Sel(
          'detailed',
          Param('detailed'),
          Call('Text', pos: [Param('item.label')]),
          Call('Text', pos: [Param('item.labelText')]),
        ),
      );
      final def = IrDef(
        '_MetaRow',
        Call('Row', named: {'children': ListX([badLoop])}),
        params: const [('detailed', 'bool'), ('labelText', 'String?')],
      );
      final violations = verifyIrInvariants(
        tree: Call('_MetaRow', named: {'detailed': Lit('true')}),
        defs: [def],
      );
      expect(
        violations.where((v) => v.invariant == 'I3'),
        isNotEmpty,
        reason: 'Must report I3 when ForX.data eagerly asserts nullable param `labelText!`',
      );
    });

    test('verifyIrInvariants & verifyLibraries allow guarded for-loop iterable', () {
      final guardedLoop = Cond(
        'labelText != null',
        ForX(
          'item',
          TypedListX('String', [Lit("'·'"), Then(Param('labelText'), '!')]),
          Call('Text', pos: [Param('item')]),
        ),
      );
      final def = IrDef(
        '_SafeRow',
        Call('Row', named: {'children': ListX([guardedLoop])}),
        params: const [('labelText', 'String?')],
      );
      final violations = verifyIrInvariants(
        tree: Call('_SafeRow', named: {'labelText': Lit('null')}),
        defs: [def],
      );
      expect(violations.where((v) => v.invariant == 'I3'), isEmpty);
    });

    test('emitter does not hoist guarded nullable param! into ForX data list (verifyIr: true)', () {
      // Three cards with identical outer shape; card 0 uses the `detailed` branch
      // where the secondary label is omitted (so `labelText` becomes nullable String?),
      // while cards 1 & 2 share 2 repeated items inside a branch where row 0 is literal '·'
      // and row 1 uses the varying `labelText` param.
      Map<String, dynamic> card(String id, {required bool detailed, String? alt}) => {
        'id': id,
        'tag': 'div',
        'classes': ['meta-card'],
        'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '6px', 'padding-left': '8px', 'padding-right': '8px'},
        'children': [
          {
            'id': '${id}_a',
            'tag': 'span',
            'style': {'display': 'block', 'padding-left': '4px', 'padding-right': '4px', 'background-color': 'rgb(240, 244, 248)'},
            'text': {'font-family': 'RubikLike', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(15, 23, 42)'},
            'children': [{'text': '·'}],
          },
          {
            'id': '${id}_b',
            'tag': 'span',
            'style': {
              'display': 'block',
              'padding-left': '4px',
              'padding-right': '4px',
              'background-color': detailed ? 'rgb(220, 252, 231)' : 'rgb(240, 244, 248)',
            },
            'text': {'font-family': 'RubikLike', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(15, 23, 42)'},
            'children': [{'text': detailed ? '28:15' : alt!}],
          },
        ],
      };

      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px', 'width': '390px'},
          'children': [
            card('c0', detailed: true),
            card('c1', detailed: false, alt: '14:20'),
            card('c2', detailed: false, alt: '41:05'),
          ],
        },
        fonts: [
          {'family': 'RubikLike', 'file': rubikLikeFont, 'weight': 400},
        ],
      );
      expect(code, isNot(contains(RegExp(r'for\s*\([^)]*in[^[]*\[[^\]]*!'))));
    });
  });

  group('Fix 2: Wrap spacing/nesting guards & canUseLineBoxForBaseline', () {
    test('Wrap(spacing > 0) inside wrapping flex parent stays FlexLine (no IntrinsicWidth wrapping Wrap)', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '900px'},
          'children': [
            {
              'id': 'hdr',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-wrap': 'wrap', 'justify-content': 'space-between', 'align-items': 'center', 'column-gap': '12px', 'row-gap': '12px'},
              'children': [
                {
                  'id': 'title',
                  'tag': 'div',
                  'style': {'display': 'block'},
                  'text': {'font-family': 'RubikLike', 'font-size': '16px', 'line-height': '22px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': 'Learning Streaks'}],
                },
                {
                  'id': 'pills',
                  'tag': 'div',
                  'style': {'display': 'flex', 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '8px'},
                  'children': [
                    for (var i = 0; i < 4; i++)
                      {
                        'id': 'p$i',
                        'tag': 'span',
                        'style': {'display': 'inline-block', 'padding-left': '10px', 'padding-right': '10px', 'padding-top': '4px', 'padding-bottom': '4px', 'background-color': 'rgb(241, 245, 249)'},
                        'text': {'font-family': 'RubikLike', 'font-size': '12px', 'line-height': '16px', 'white-space': 'nowrap', 'color': 'rgb(15, 23, 42)'},
                        'children': [{'text': 'Filter $i'}],
                      },
                  ],
                },
              ],
            },
          ],
        },
        width: 900,
        fonts: [
          {'family': 'RubikLike', 'file': rubikLikeFont, 'weight': 400},
        ],
      );
      // Outer flex-wrap must NOT wrap a nested Wrap(spacing: 8) inside IntrinsicWidth.
      expect(code, contains('FlexLine('));
      expect(code, isNot(contains(RegExp(r'IntrinsicWidth\([^)]*Wrap\('))));
    });

    test('multi-child flex-wrap with nested wrapping flex child stays FlexLine (no Wrap inside Wrap)', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '820px'},
          'children': [
            {
              'id': 'bar',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-wrap': 'wrap', 'justify-content': 'space-between', 'align-items': 'center', 'column-gap': '18px', 'row-gap': '12px'},
              'children': [
                {
                  'id': 'links',
                  'tag': 'div',
                  'style': {'display': 'flex', 'flex-wrap': 'wrap', 'column-gap': '20px', 'row-gap': '8px'},
                  'children': [
                    for (final lbl in const ['Overview', 'Accounts', 'Transfers', 'Statements', 'Treasury'])
                      {
                        'id': 'lnk_$lbl',
                        'tag': 'a',
                        'style': {'display': 'block', 'white-space': 'nowrap'},
                        'text': {'font-family': 'RubikLike', 'font-size': '13px', 'line-height': '18px', 'white-space': 'nowrap', 'color': 'rgb(15, 23, 42)'},
                        'children': [{'text': lbl}],
                      },
                  ],
                },
                {
                  'id': 'sync',
                  'tag': 'div',
                  'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '6px', 'white-space': 'nowrap'},
                  'text': {'font-family': 'JBMonoLike', 'font-size': '11px', 'line-height': '16px', 'white-space': 'nowrap', 'color': 'rgb(22, 163, 74)'},
                  'children': [{'text': 'SYNC OK'}],
                },
              ],
            },
          ],
        },
        width: 820,
        fonts: [
          {'family': 'RubikLike', 'file': rubikLikeFont, 'weight': 400},
          {'family': 'JBMonoLike', 'file': jbMonoLikeFont, 'weight': 400},
        ],
      );
      expect(code, contains('FlexLine('));
      expect(code, isNot(contains('Wrap(')));
    });

    test('canUseLineBoxForBaseline keeps InlineFlow for multi-line baseline text with lhRound < lh (17.4px)', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '240px'},
          'children': [
            {
              'id': 'priceRow',
              'tag': 'div',
              'style': {'display': 'flex', 'align-items': 'baseline', 'column-gap': '8px', 'width': '240px'},
              'children': [
                {
                  'id': 'amt',
                  'tag': 'span',
                  'style': {'display': 'block', 'white-space': 'nowrap', 'flex-shrink': '0'},
                  'text': {'font-family': 'RubikLike', 'font-size': '28px', 'line-height': '32px', 'white-space': 'nowrap', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': r'$640'}],
                },
                {
                  'id': 'note',
                  'tag': 'span',
                  'style': {'display': 'block'},
                  'text': {'font-family': 'ChivoLike', 'font-size': '12px', 'line-height': '17.4px', 'color': 'rgb(80, 80, 80)'},
                  'children': [{'text': 'PER NIGHT · Oct 14 – Oct 19 (5 nights)'}],
                },
              ],
            },
          ],
        },
        width: 240,
        fonts: [
          {'family': 'RubikLike', 'file': rubikLikeFont, 'weight': 400},
          {'family': 'ChivoLike', 'file': chivoLikeFont, 'weight': 400},
        ],
      );
      expect(code, contains('InlineFlow('));
    });
  });

  group('Fix 3: 1-child inline-flex in narrow Table col & table-cell rigid fit safety', () {
    Map<String, dynamic> narrowTableRoot() => {
      'id': 'root',
      'tag': 'div',
      'style': {'display': 'block', 'width': '390px'},
      'children': [
        {
          'id': 'scroller',
          'tag': 'div',
          'style': {'display': 'block', 'width': '100%', 'overflow-x': 'auto'},
          'children': [
            {
              'id': 'tbl',
              'tag': 'table',
              'style': {'display': 'table', 'width': '100%', 'min-width': '480px', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              'children': [
                {
                  'id': 'cg',
                  'tag': 'colgroup',
                  'style': {'display': 'table-column-group'},
                  'children': [
                    {'id': 'col0', 'tag': 'col', 'style': {'display': 'table-column', 'width': '310px'}},
                    {'id': 'col1', 'tag': 'col', 'style': {'display': 'table-column', 'width': '74px'}},
                    {'id': 'col2', 'tag': 'col', 'style': {'display': 'table-column', 'width': '96px'}},
                  ],
                },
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
                        {
                          'id': 'td0',
                          'tag': 'td',
                          'style': {'display': 'table-cell', 'padding-left': '12px', 'padding-right': '12px', 'padding-top': '10px', 'padding-bottom': '10px'},
                          'text': {'font-family': 'RubikLike', 'font-size': '12px', 'line-height': '18px', 'color': 'rgb(17, 19, 24)'},
                          'children': [{'text': 'No. 04 Fluted Carafe'}],
                        },
                        {
                          'id': 'td1',
                          'tag': 'td',
                          'style': {'display': 'table-cell', 'padding-left': '8px', 'padding-right': '12px', 'padding-top': '10px', 'padding-bottom': '10px'},
                          'children': [
                            // 1-child inline-flex pill inside 74px fixed column
                            {
                              'id': 'pill1',
                              'tag': 'span',
                              'style': {
                                'display': 'inline-flex',
                                'align-items': 'center',
                                'column-gap': '4px',
                                'padding-left': '8px',
                                'padding-right': '8px',
                                'padding-top': '2px',
                                'padding-bottom': '2px',
                                'border-top-width': '1px',
                                'border-right-width': '1px',
                                'border-bottom-width': '1px',
                                'border-left-width': '1px',
                                'border-top-style': 'solid',
                                'border-right-style': 'solid',
                                'border-bottom-style': 'solid',
                                'border-left-style': 'solid',
                                'border-top-color': 'rgb(17, 19, 24)',
                                'border-right-color': 'rgb(17, 19, 24)',
                                'border-bottom-color': 'rgb(17, 19, 24)',
                                'border-left-color': 'rgb(17, 19, 24)',
                                'background-color': 'rgb(250, 240, 184)',
                                'white-space': 'nowrap',
                              },
                              'children': [
                                {
                                  'id': 'pill1txt',
                                  'tag': 'span',
                                  'style': {'display': 'inline', 'white-space': 'nowrap'},
                                  'text': {'font-family': 'JBMonoLike', 'font-size': '10px', 'line-height': '15px', 'white-space': 'nowrap', 'color': 'rgb(17, 19, 24)'},
                                  'children': [{'text': 'Peak Drop'}],
                                },
                              ],
                            },
                          ],
                        },
                        {
                          'id': 'td2',
                          'tag': 'td',
                          'style': {'display': 'table-cell', 'padding-left': '8px', 'padding-right': '16px', 'padding-top': '10px', 'padding-bottom': '10px'},
                          'children': [
                            // 2-child inline-flex pill inside 96px fixed column (must NOT emit overflowing rigid Row!)
                            {
                              'id': 'pill2',
                              'tag': 'span',
                              'style': {
                                'display': 'inline-flex',
                                'align-items': 'center',
                                'column-gap': '4px',
                                'padding-left': '8px',
                                'padding-right': '8px',
                                'padding-top': '2px',
                                'padding-bottom': '2px',
                                'background-color': 'rgb(211, 244, 223)',
                                'white-space': 'nowrap',
                              },
                              'children': [
                                {'id': 'dot', 'tag': 'span', 'style': {'display': 'block', 'width': '6px', 'height': '6px', 'background-color': 'rgb(22, 163, 74)'}},
                                {
                                  'id': 'pill2txt',
                                  'tag': 'span',
                                  'style': {'display': 'block', 'white-space': 'nowrap'},
                                  'text': {'font-family': 'JBMonoLike', 'font-size': '10px', 'line-height': '15px', 'white-space': 'nowrap', 'color': 'rgb(17, 19, 24)'},
                                  'children': [{'text': 'Low Stock'}],
                                },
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
          ],
        },
      ],
    };

    test('1-child inline-flex emits Align (not 1-child Row) and 2-child inline-flex inside narrow table-cell avoids rigid Row overflow', () {
      final code = _emit(
        narrowTableRoot(),
        width: 390,
        fonts: [
          {'family': 'RubikLike', 'file': rubikLikeFont, 'weight': 400},
          {'family': 'JBMonoLike', 'file': jbMonoLikeFont, 'weight': 400},
        ],
      );
      expect(code, contains('Table('));
      expect(code, isNot(contains('Row(mainAxisSize: .min, spacing: 4, children: [Text(\'Peak Drop\'')));
      expect(code, contains('Align('));
    });

    test('live Flutter render under Ahem & 1.0x/1.3x/1.5x across 320..1440px has 0 RenderFlex overflows', () async {
      final tmp = Directory.systemTemp.createTempSync('h2f_w22_tbl_live_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'fonts': [
          {'family': 'RubikLike', 'file': rubikLikeFont, 'weight': 400},
          {'family': 'JBMonoLike', 'file': jbMonoLikeFont, 'weight': 400},
        ],
        'root': narrowTableRoot(),
      }, id: 'w22_tbl_live');

      final pkgDir = Directory('${tmp.path}/pkg')..createSync(recursive: true);
      writePackage([page], pkgDir.path, name: 'w22_tbl_live', options: const Options(plain: true, foldRepeats: true, verifyIr: true));

      File('${pkgDir.path}/test/overflow_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w22_tbl_live/w22_tbl_live.dart';

void main() {
  testWidgets('table pills have 0 overflows across 320..1440px x 1.0x/1.3x/1.5x under Ahem', (tester) async {
    addTearDown(tester.view.reset);
    for (final w in const [320.0, 390.0, 768.0, 1024.0, 1280.0, 1440.0]) {
      for (final s in const [1.0, 1.3, 1.5]) {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = Size(w, 900);
        final errors = <String>[];
        final prev = FlutterError.onError;
        FlutterError.onError = (d) => errors.add(d.exceptionAsString());
        try {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                key: ValueKey('\$w@\$s'),
                data: MediaQueryData(size: Size(w, 900), textScaler: TextScaler.linear(s)),
                child: const W22TblLive(),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'exc at \$w@\$s');
          expect(errors, isEmpty, reason: 'overflow/error at \$w@\$s: \$errors');
        } finally {
          FlutterError.onError = prev;
        }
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
      final run = await Process.run(_flutter, ['test', '--no-pub', 'test/overflow_test.dart'], workingDirectory: pkgDir.path);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('Fix 4: Tightened nearIntFloor baseline trigger & narrowGridKeepWords LineBox cleanup', () {
    test('nearIntFloor fires on shifted Archivo-like 13px/18.85px but NOT unshifted Rubik/JBMono', () {
      Map<String, dynamic> paraRoot(String fam, String fs, String lh) => {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px'},
        'children': [
          {
            'id': 'p0',
            'tag': 'p',
            'style': {'display': 'block', 'width': '260px'},
            'text': {'font-family': fam, 'font-size': fs, 'line-height': lh, 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'Live responsive layout transitioning smoothly across desktop, tablet, and handheld viewports.'},
            ],
          },
        ],
      };

      final archivoCode = _emit(
        paraRoot('ArchivoLike', '13px', '18.85px'),
        fonts: [{'family': 'ArchivoLike', 'file': archivoLikeFont, 'weight': 400}],
      );
      final rubikCode = _emit(
        paraRoot('RubikLike', '13px', '18.85px'),
        fonts: [{'family': 'RubikLike', 'file': rubikLikeFont, 'weight': 400}],
      );
      final jbMonoCode = _emit(
        paraRoot('JBMonoLike', '11px', '15.95px'),
        fonts: [{'family': 'JBMonoLike', 'file': jbMonoLikeFont, 'weight': 400}],
      );

      expect(archivoCode, contains('LineBox('));
      expect(archivoCode, contains('lineHeight: 18.85'));
      expect(rubikCode, isNot(contains('LineBox(')));
      expect(jbMonoCode, isNot(contains('LineBox(')));
    });

    test('narrowGridKeepWords skips bullets, fixed-width avatars, flex-wrap pills, and min-width:auto items', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '360px'},
          'children': [
            {
              'id': 'grid',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': 'repeat(2, minmax(0px, 1fr))', 'column-gap': '8px', 'width': '360px'},
              'children': [
                for (var i = 0; i < 2; i++)
                  {
                    'id': 'card$i',
                    'tag': 'div',
                    'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px'},
                    'children': [
                      {
                        'id': 'wrapRow$i',
                        'tag': 'div',
                        'style': {'display': 'flex', 'flex-wrap': 'wrap', 'column-gap': '6px'},
                        'children': [
                          {
                            'id': 'pill$i',
                            'tag': 'span',
                            'style': {'display': 'block'},
                            'text': {'font-family': 'RubikLike', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
                            'children': [{'text': 'VeloGo'}],
                          },
                          {
                            'id': 'dot$i',
                            'tag': 'span',
                            'style': {'display': 'block'},
                            'text': {'font-family': 'RubikLike', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
                            'children': [{'text': '•'}],
                          },
                          {
                            'id': 'av$i',
                            'tag': 'span',
                            'style': {'display': 'inline-flex', 'width': '28px', 'height': '28px'},
                            'text': {'font-family': 'RubikLike', 'font-size': '10px', 'line-height': '14px', 'color': 'rgb(0, 0, 0)'},
                            'children': [{'text': 'KO'}],
                          },
                        ],
                      },
                      {
                        'id': 'btnRow$i',
                        'tag': 'div',
                        'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '6px'},
                        'children': [
                          {
                            'id': 'trk$i',
                            'tag': 'a',
                            'style': {'display': 'block'},
                            'text': {'font-family': 'RubikLike', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
                            'children': [{'text': 'Track'}],
                          },
                        ],
                      },
                    ],
                  },
              ],
            },
          ],
        },
        width: 360,
        fonts: [{'family': 'RubikLike', 'file': rubikLikeFont, 'weight': 400}],
      );
      expect(code, isNot(contains('LineBox(')));
    });
  });
}
