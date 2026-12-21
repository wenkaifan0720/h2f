import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:test/test.dart';

Page _pageFromRoot(
  Map<String, dynamic> root, {
  String id = 'test_page',
  List<Map<String, dynamic>> fonts = const [],
  double width = 390,
  double height = 844,
}) {
  return Page.fromJson({
    'source': '$id.html',
    'viewport': {'width': width, 'height': height},
    'fonts': fonts,
    'root': root,
  }, id: id);
}

String _emitSingle(Page page, {Options options = const Options()}) {
  final tmp = Directory.systemTemp.createTempSync('h2f-wave1-emit-');
  try {
    final res = emitPages([page], tmp.path, options);
    final screenFile = res.files.firstWhere((f) => f.endsWith('${page.id}.dart'));
    final stylesPath = screenFile.replaceFirst(RegExp(r'\.dart$'), '_styles.dart');
    final buf = StringBuffer(File(screenFile).readAsStringSync());
    if (File(stylesPath).existsSync()) {
      buf.writeln('\n// --- styles ---\n');
      buf.writeln(File(stylesPath).readAsStringSync());
    }
    return buf.toString();
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

void main() {
  group('Audit Wave 1 — emitter safety, sizing, fonts, collisions & AST', () {
    test('clamps non-negative dynamic calc() sizes, bounds, gap, font-size, and grid tracks', () {
      final page = _pageFromRoot({
        'id': 'r',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'n1',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': 'calc(100vw - 500px)',
              'height': 'calc(100vh - 1000px)',
              'min-height': 'calc(100vh - 1000px)',
              'max-width': 'calc(100vw - 600px)',
              'min-width': '100px',
              'background-color': 'rgb(0, 0, 255)',
            },
            'children': [
              {'text': 'Sized'},
            ],
          },
          {
            'id': 'n2',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'row',
              'column-gap': 'calc(10vw - 50px)',
              'background-color': 'rgb(255, 0, 0)',
            },
            'children': [
              {
                'id': 'n2a',
                'tag': 'span',
                'style': {'display': 'block'},
                'children': [
                  {'text': 'A'},
                ],
              },
              {
                'id': 'n2b',
                'tag': 'span',
                'style': {'display': 'block'},
                'children': [
                  {'text': 'B'},
                ],
              },
            ],
          },
          {
            'id': 'n3',
            'tag': 'div',
            'style': {
              'display': 'block',
              'font-size': 'calc(5vw - 25px)',
            },
            'text': {
              'font-family': 'Arial',
              'font-size': '0px',
              'font-weight': '400',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': 'Fluid'},
            ],
          },
          {
            'id': 'n4',
            'tag': 'div',
            'style': {
              'display': 'grid',
              'grid-template-columns': 'calc(100vw - 500px) 100px',
            },
            'children': [
              {
                'id': 'n4a',
                'tag': 'div',
                'style': {'display': 'block'},
                'children': [
                  {'text': 'G1'},
                ],
              },
              {
                'id': 'n4b',
                'tag': 'div',
                'style': {'display': 'block'},
                'children': [
                  {'text': 'G2'},
                ],
              },
            ],
          },
        ],
      });

      final code = _emitSingle(page);
      expect(code, contains("import 'dart:math' as math;"));
      // Width, height, gap, fontSize, and grid tracks are clamped to >= 0.
      expect(code, contains('math.max<double>(0.0, size.width - 500)'));
      expect(code, contains('math.max<double>(0.0, size.height - 1000)'));
      expect(code, contains('math.max<double>(0.0, size.width * 0.1 - 50)'));
      expect(code, contains('math.max<double>(0.0, size.width * 0.05 - 25)'));
      expect(code, contains('TrackSize.fixed(math.max<double>(0.0, size.width - 500)'));

      // Standalone ConstrainedBox (non-FlexCell) normalizes dynamic maxWidth >= minWidth.
      final boxPage = _pageFromRoot({
        'id': 'r',
        'tag': 'div',
        'style': {
          'display': 'block',
          'min-width': '100px',
          'max-width': 'calc(100vw - 600px)',
          'height': '30px',
          'background-color': 'rgb(0, 0, 255)',
        },
        'children': [
          {'text': 'Box'},
        ],
      });
      final boxCode = _emitSingle(boxPage);
      expect(boxCode, contains('math.max<double>(math.max<double>(0.0, context.w - 600), 100)'));
    });

    test('preserves viewport-relative padding (10vw and calc(10vw - 20px))', () {
      final page = _pageFromRoot({
        'id': 'r',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'p1',
            'tag': 'div',
            'style': {
              'display': 'block',
              'padding-left': '10vw',
              'background-color': 'rgb(255, 0, 0)',
            },
            'children': [
              {'text': 'TenVW'},
            ],
          },
          {
            'id': 'p2',
            'tag': 'div',
            'style': {
              'display': 'block',
              'padding-left': 'calc(10vw - 20px)',
              'background-color': 'rgb(0, 128, 0)',
            },
            'children': [
              {'text': 'CalcVW'},
            ],
          },
        ],
      });

      final code = _emitSingle(page);
      expect(code, contains('left: width * 0.1'));
      expect(code, contains('left: math.max<double>(0.0, width * 0.1 - 20)'));
    });

    test('preserves requested CSS fontWeight for unbundled system fonts even when .ttc only lists one face', () {
      final page = _pageFromRoot(
        {
          'id': 'r',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'h1',
              'tag': 'h1',
              'style': {'display': 'block'},
              'text': {
                'font-family': 'Helvetica, sans-serif',
                'font-size': '24px',
                'font-weight': '700',
                'color': 'rgb(0, 0, 0)',
              },
              'children': [
                {'text': 'Bold Helvetica'},
              ],
            },
            {
              'id': 'av_norm',
              'tag': 'p',
              'style': {'display': 'block'},
              'text': {
                'font-family': '"Avenir Next", sans-serif',
                'font-size': '16px',
                'font-weight': '400',
                'color': 'rgb(0, 0, 0)',
              },
              'children': [
                {'text': 'Normal Avenir'},
              ],
            },
            {
              'id': 'av_semi',
              'tag': 'p',
              'style': {'display': 'block'},
              'text': {
                'font-family': '"Avenir Next", sans-serif',
                'font-size': '16px',
                'font-weight': '600',
                'color': 'rgb(0, 0, 0)',
              },
              'children': [
                {'text': 'Semi Avenir'},
              ],
            },
          ],
        },
        fonts: [
          // Simulate macOS .ttc index-0 only faces: Helvetica 400 only, Avenir Next 700 only.
          {
            'family': 'Helvetica',
            'file': '/System/Library/Fonts/Helvetica.ttc',
            'weight': '400',
            'style': 'normal',
          },
          {
            'family': 'Avenir Next',
            'file': '/System/Library/Fonts/Avenir Next.ttc',
            'weight': '700',
            'style': 'normal',
          },
        ],
      );

      final code = _emitSingle(page);
      expect(code, contains('fontWeight: .w700'));
      expect(code, contains('fontWeight: .w600'));
      // Normal Avenir Next (weight 400) must NOT be snapped to w700!
      expect(
        RegExp(r"fontFamily: 'Avenir Next'[^)]*fontSize: 16[^)]*fontWeight: \.w700").hasMatch(code),
        isFalse,
      );
      expect(code, contains("Text('Normal Avenir')"));
    });

    test('screen and companion style filename collision (home_styles + home) writes distinct files in both orders', () {
      Page makeScreen(String id, String color, String label) => _pageFromRoot(
        {
          'id': 'r',
          'tag': 'div',
          'style': {'display': 'block', 'background-color': color},
          'text': {'font-family': 'Arial', 'font-size': '18px', 'color': color},
          'children': [
            {'text': label},
          ],
        },
        id: id,
      );

      for (final order in [
        [makeScreen('home_styles', 'rgb(0, 128, 0)', 'Other'), makeScreen('home', 'rgb(255, 0, 0)', 'Main')],
        [makeScreen('home', 'rgb(255, 0, 0)', 'Main'), makeScreen('home_styles', 'rgb(0, 128, 0)', 'Other')],
      ]) {
        final tmp = Directory.systemTemp.createTempSync('h2f-wave1-collide-');
        try {
          final res = emitPages(order, tmp.path, const Options(splitStyles: true));
          final basenames = res.files.map((p) => p.split(Platform.pathSeparator).last).toList();
          expect(basenames.toSet().length, equals(basenames.length));
          // Both screen classes must survive in their respective entry files.
          final allCode = [for (final f in res.files) File(f).readAsStringSync()].join('\n');
          expect(allCode, contains('class HomeStyles extends'));
          expect(allCode, contains('class Home extends'));
        } finally {
          tmp.deleteSync(recursive: true);
        }
      }
    });

    test('reserves flutter_test and flutter_lints as package names', () {
      expect(packageNameOf('/tmp/flutter_test'), equals('flutter_test_screens'));
      expect(packageNameOf('/tmp/flutter_lints'), equals('flutter_lints_screens'));
      final page = _pageFromRoot({
        'id': 'r',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {'text': 'Hi'},
        ],
      });
      final tmp = Directory.systemTemp.createTempSync('h2f-wave1-pkgname-');
      try {
        expect(() => writePackage([page], '${tmp.path}/out1', name: 'flutter_test'), throwsArgumentError);
        expect(() => writePackage([page], '${tmp.path}/out2', name: 'flutter_lints'), throwsArgumentError);
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('width: max-content with max-width: 100% does not disable flex shrinking', () {
      final page = _pageFromRoot({
        'id': 'r',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'row',
              'width': 'max-content',
              'max-width': '100%',
            },
            'children': [
              for (var i = 0; i < 3; i++)
                {
                  'id': 'c$i',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '150px', 'height': '30px'},
                  'children': [
                    {'text': 'Item $i'},
                  ],
                },
            ],
          },
        ],
      });
      final code = _emitSingle(page);
      // Should emit FlexLine (capable of shrinking under max-width: 100%) rather than a rigid Row that overflows.
      expect(code, contains('FlexLine'));
    });

    test('Sel.withFirst wraps cleanly in KeyedSubtree and Call.withFirst preserves hostCall and sourceNode', () {
      final sel = Sel('checked', const Lit('isOn'), const Lit('A()'), const Lit('B()'));
      final keyedSel = sel.withFirst('key', const Lit("Key('k')"));
      final rendered = keyedSel.render(false);
      expect(rendered, contains('KeyedSubtree('));
      expect(rendered, contains("key: Key('k')"));
      expect(rendered, isNot(contains('?(')));

      final call = Call('Child', hostCall: true)..sourceNode = 'test-node';
      final keyedCall = call.withFirst('key', const Lit("Key('k')"));
      expect(keyedCall.hostCall, isTrue);
      expect(keyedCall.sourceNode, equals('test-node'));
      expect(keyedCall.named.keys.first, equals('key'));
    });

    test('caps exponential SVG <use> fan-out bombs cleanly without hanging', () {
      // 6 levels x 8 <use> references = 8^6 = 262,144 expansions without a cap.
      final levels = StringBuffer('<rect id="l0" width="10" height="10" fill="red"/>');
      for (var lvl = 1; lvl <= 6; lvl++) {
        levels.write('<g id="l$lvl">');
        for (var k = 0; k < 8; k++) {
          levels.write('<use href="#l${lvl - 1}" x="$k"/>');
        }
        levels.write('</g>');
      }
      final svg = '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><defs>$levels</defs><use href="#l6"/></svg>';
      final page = _pageFromRoot({
        'id': 'r',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 's',
            'tag': 'svg',
            'style': {'display': 'block', 'width': '100px', 'height': '100px'},
            'svg': svg,
            'children': const [],
          },
        ],
      });
      final sw = Stopwatch()..start();
      final tmp = Directory.systemTemp.createTempSync('h2f-wave1-svgbomb-');
      try {
        final res = emitPages([page], tmp.path, const Options());
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(3000));
        expect(res.emitters.single.stats.gaps['svg <use> expansion limit'] ?? 0, greaterThan(0));
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });
  });
}
