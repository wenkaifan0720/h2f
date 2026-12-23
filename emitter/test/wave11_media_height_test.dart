/// Wave 11 (Round 4 PR #63):
/// 1. Live runtime `height` / `orientation` / `aspect-ratio` `@media` predicates
///    (`media:...` lowered as pure stateless viewport expressions, zero `CssStates`).
/// 2. `InlineAtom` baseline sync (`TopBaseline`) when `_Text` applies paint-only
///    negative `Transform.translate` around `LineBox(ascent: ...)`.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// Minimal valid SFNT TTF containing `head` + `hhea` tables for deterministic
/// unit tests independent of host/external font files.
File _writeMetricFont(Directory dir, String name, {required int upem, required int ascent, required int descent}) {
  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, upem);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, ascent)
    ..setInt16(6, descent)
    ..setInt16(8, 0);
  const headerLen = 12 + 2 * 16;
  const headOff = headerLen;
  const hheaOff = headOff + 56;
  final out = BytesBuilder();
  final dirHdr = ByteData(headerLen)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, 2);
  void writeEntry(int off, String tag, int tableOff, int len) {
    for (var i = 0; i < 4; i++) {
      dirHdr.setUint8(off + i, tag.codeUnitAt(i));
    }
    dirHdr
      ..setUint32(off + 8, tableOff)
      ..setUint32(off + 12, len);
  }

  writeEntry(12, 'head', headOff, 54);
  writeEntry(28, 'hhea', hheaOff, 36);
  out
    ..add(dirHdr.buffer.asUint8List())
    ..add(head.buffer.asUint8List())
    ..add(const [0, 0])
    ..add(hhea.buffer.asUint8List());
  return File('${dir.path}/$name.ttf')..writeAsBytesSync(out.toBytes());
}

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _bun = Platform.environment['H2F_BUN'] ?? 'bun';

String _emitJson(Map<String, dynamic> pageJson, {Options options = const Options(plain: true, keys: false)}) {
  final page = Page.fromJson(pageJson, id: 'w11_media_case');
  final tokens = Tokens();
  final emitter = Emitter(page, tokens, options: options);
  emitter.lower();
  emitter.render();
  tokens.frozen = true;
  return emitter.render();
}

void main() {
  test('Emitter media predicate helpers parse, lower, and check implication cleanly', () {
    expect(Emitter.isPureMediaStateKey('media:o=landscape&h>=760'), isTrue);
    expect(Emitter.isPureMediaStateKey('media:o=portrait&h<=920'), isTrue);
    expect(Emitter.isPureMediaStateKey('scheme:dark media:h<=680'), isTrue);
    expect(Emitter.isPureMediaStateKey('scheme:dark'), isFalse);
    expect(Emitter.isPureMediaStateKey('card:hover'), isFalse);
    expect(Emitter.isPureMediaStateKey('media:h<=680 card:hover'), isFalse);

    expect(
      Emitter.mediaPredToDart('media:o=landscape&h>=760'),
      'MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height && MediaQuery.sizeOf(context).height >= 760',
    );
    expect(
      Emitter.mediaPredToDart('media:o=portrait&h<=920'),
      'MediaQuery.sizeOf(context).height >= MediaQuery.sizeOf(context).width && MediaQuery.sizeOf(context).height <= 920',
    );
    expect(
      Emitter.mediaPredToDart('media:ar>=16/9'),
      'MediaQuery.sizeOf(context).height > 0 && MediaQuery.sizeOf(context).width / MediaQuery.sizeOf(context).height >= 16 / 9',
    );
    expect(
      Emitter.pureMediaStateKeyToDart('scheme:dark media:h<=700'),
      'context.isDark && MediaQuery.sizeOf(context).height <= 700',
    );

    expect(Emitter.mediaStateKeyImplies('media:h<=680', 'media:h<=920'), isTrue);
    expect(Emitter.mediaStateKeyImplies('media:h<=920', 'media:h<=680'), isFalse);
    expect(Emitter.mediaStateKeyImplies('media:o=portrait&h<=680', 'media:o=portrait&h<=920'), isTrue);
    expect(Emitter.mediaStateKeyImplies('media:o=portrait&h<=680', 'media:h<=680'), isTrue);
    expect(Emitter.mediaStateKeyImplies('scheme:dark media:h<=680', 'media:h<=680'), isTrue);
    expect(Emitter.mediaStateKeyImplies('media:h<=680', 'scheme:dark media:h<=680'), isFalse);
  });

  test('pure media:... page stays stateless (zero CssStates / StatefulWidget) and passes IR verification', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'stateIndex': {
        'media:o=landscape&h>=760': ['e2'],
        'media:o=portrait&h<=920': ['e2'],
        'media:h<=680': ['e2'],
      },
      'root': {
        'id': 'e0',
        'tag': 'html',
        'attrs': {},
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'e1',
            'tag': 'body',
            'attrs': {},
            'style': {'display': 'block', 'margin-top': '0px', 'margin-right': '0px', 'margin-bottom': '0px', 'margin-left': '0px'},
            'children': [
              {
                'id': 'e2',
                'tag': 'div',
                'attrs': {'class': 'map-hero'},
                'style': {
                  'display': 'block',
                  'min-height': 'clamp(280px, 34vh, 380px)',
                  'background-color': 'rgb(255, 255, 255)',
                },
                'states': {
                  'media:o=landscape&h>=760': {
                    'style': {'min-height': '320px'},
                  },
                  'media:o=portrait&h<=920': {
                    'style': {'min-height': '292px'},
                  },
                  'media:h<=680': {
                    'style': {'min-height': '280px'},
                  },
                },
                'ranges': [],
                'children': [],
              },
            ],
          },
        ],
      },
    }, id: 'w11_media_stateless');

    final outDir = Directory.systemTemp.createTempSync('h2f_w11_stateless_');
    addTearDown(() => outDir.deleteSync(recursive: true));
    final emitted = emitPages(
      [page],
      outDir.path,
      const Options(plain: true, keys: false, verifyIr: true),
    );
    expect(verifyEmitterInvariants(emitted), isEmpty);
    final code = File('${outDir.path}/w11_media_stateless.dart').readAsStringSync();

    expect(code, contains('StatelessWidget'));
    expect(code, isNot(contains('StatefulWidget')));
    expect(code, isNot(contains('CssStates')));
    expect(code, isNot(contains('StateOwner')));
    expect(code, isNot(contains('ValueNotifier')));
    expect(code, contains('MediaQuery.sizeOf(context)'));
    expect(code, contains('280'));
    expect(code, contains('292'));
    expect(code, contains('320'));
    expect(code, contains('0.34'));
  });

  test('out-of-order media keys topologically sort stricter predicates outside looser ones (never shadowed)', () {
    // Deliberately list `media:h<=680` BEFORE looser `media:h<=920` in stateIndex
    // (as can happen when a range-only media key is discovered after a base key).
    final code = _emitJson({
      'viewport': {'width': 390, 'height': 844},
      'stateIndex': {
        'media:h<=680': ['e2'],
        'media:h<=920': ['e2'],
      },
      'root': {
        'id': 'e0',
        'tag': 'html',
        'attrs': {},
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'e1',
            'tag': 'body',
            'attrs': {},
            'style': {'display': 'block'},
            'children': [
              {
                'id': 'e2',
                'tag': 'div',
                'attrs': {},
                'style': {'display': 'block', 'height': '400px', 'background-color': 'rgb(255, 255, 255)'},
                'states': {
                  'media:h<=680': {
                    'style': {'height': '280px'},
                  },
                  'media:h<=920': {
                    'style': {'height': '320px'},
                  },
                },
                'ranges': [],
                'children': [],
              },
            ],
          },
        ],
      },
    });

    final idx680 = code.indexOf('<= 680');
    final idx920 = code.indexOf('<= 920');
    expect(idx680, greaterThan(-1), reason: 'missing <= 680 branch:\n$code');
    expect(idx920, greaterThan(-1), reason: 'missing <= 920 branch:\n$code');
    expect(idx680, lessThan(idx920), reason: 'stricter <= 680 must be tested before <= 920:\n$code');
  });

  test('scheme:dark + media:... on same element preserves dark styling under active media query', () {
    final code = _emitJson({
      'viewport': {'width': 390, 'height': 844},
      'stateIndex': {
        'scheme:dark': ['e2'],
        'media:h<=680': ['e2'],
      },
      'root': {
        'id': 'e0',
        'tag': 'html',
        'attrs': {},
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'e1',
            'tag': 'body',
            'attrs': {},
            'style': {'display': 'block'},
            'children': [
              {
                'id': 'e2',
                'tag': 'div',
                'attrs': {},
                'style': {'display': 'block', 'height': '200px', 'background-color': 'rgb(255, 255, 255)'},
                'states': {
                  'scheme:dark': {
                    'style': {'background-color': 'rgb(16, 16, 16)', 'border-top-width': '1px', 'border-top-style': 'solid', 'border-top-color': 'rgb(80, 80, 80)'},
                  },
                  'media:h<=680': {
                    'style': {'height': '120px'},
                  },
                },
                'ranges': [],
                'children': [],
              },
            ],
          },
        ],
      },
    });

    expect(code, contains('isDark'));
    expect(code, contains('<= 680'));
    expect(code, contains('120'));
    expect(code, isNot(contains('CssStates')));
  });

  test('InlineAtom wraps Transform.translate + LineBox(ascent) in TopBaseline in plain mode (referenceOnly untouched)', () {
    final fontDir = Directory.systemTemp.createTempSync('h2f_w11_fonts_');
    addTearDown(() => fontDir.deleteSync(recursive: true));
    // Synthetic ChivoMono-like metrics (upem=1000, ascent=940, descent=-250)
    // and SpaceGrotesk-like metrics (upem=1000, ascent=980, descent=-296).
    final fontPath = _writeMetricFont(fontDir, 'MonoMetric', upem: 1000, ascent: 940, descent: -250);
    final spacePath = _writeMetricFont(fontDir, 'SansMetric', upem: 1000, ascent: 980, descent: -296);

    final pageJson = <String, dynamic>{
      'viewport': {'width': 390, 'height': 844},
      'fonts': [
        {'family': 'SansMetric', 'weight': '400', 'style': 'normal', 'file': spacePath.path},
        {'family': 'MonoMetric', 'weight': '400', 'style': 'normal', 'file': fontPath.path},
      ],
      'root': {
        'id': 'e0',
        'tag': 'html',
        'attrs': {},
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'e1',
            'tag': 'body',
            'attrs': {},
            'style': {
              'display': 'block',
              'font-family': '"SansMetric", sans-serif',
              'font-size': '16px',
              'line-height': '24px',
            },
            'text': {
              'font-family': '"SansMetric", sans-serif',
              'font-size': '16px',
              'font-weight': '400',
              'font-style': 'normal',
              'line-height': '24px',
              'color': 'rgb(244, 246, 249)',
            },
            'children': [
              {
                'id': 'e2',
                'tag': 'div',
                'attrs': {},
                'style': {'display': 'block'},
                'text': {
                  'font-family': '"SansMetric", sans-serif',
                  'font-size': '16px',
                  'font-weight': '400',
                  'font-style': 'normal',
                  'line-height': '24px',
                  'color': 'rgb(244, 246, 249)',
                },
                'children': [
                  {
                    'id': 'e3',
                    'tag': 'div',
                    'attrs': {},
                    'style': {
                      'display': 'inline-flex',
                      'align-items': 'center',
                      'padding-top': '4px',
                      'padding-bottom': '4px',
                      'padding-left': '10px',
                      'padding-right': '10px',
                      'border-top-width': '1px',
                      'border-bottom-width': '1px',
                      'border-left-width': '1px',
                      'border-right-width': '1px',
                      'border-top-style': 'solid',
                      'border-bottom-style': 'solid',
                      'border-left-style': 'solid',
                      'border-right-style': 'solid',
                      'border-top-color': 'rgb(41, 51, 66)',
                      'border-bottom-color': 'rgb(41, 51, 66)',
                      'border-left-color': 'rgb(41, 51, 66)',
                      'border-right-color': 'rgb(41, 51, 66)',
                      'margin-bottom': '8px',
                    },
                    'children': [
                      {
                        'id': 'e4',
                        'tag': 'span',
                        'attrs': {},
                        'style': {'display': 'block'},
                        'text': {
                          'font-family': '"MonoMetric", monospace',
                          'font-size': '11px',
                          'font-weight': '400',
                          'font-style': 'normal',
                          'line-height': '16.5px',
                          'color': 'rgb(155, 176, 201)',
                        },
                        'children': [
                          {'text': 'WHERE TO?'},
                        ],
                      },
                      {
                        'id': 'e5',
                        'tag': 'span',
                        'attrs': {},
                        'style': {'display': 'block'},
                        'text': {
                          'font-family': '"MonoMetric", monospace',
                          'font-size': '11px',
                          'font-weight': '400',
                          'font-style': 'normal',
                          'line-height': '16.5px',
                          'color': 'rgb(40, 200, 84)',
                        },
                        'children': [
                          {'text': 'MULTI-STOP DISPATCH'},
                        ],
                      },
                    ],
                  },
                  {
                    'id': 'e6',
                    'tag': 'h1',
                    'attrs': {},
                    'style': {'display': 'block'},
                    'text': {
                      'font-family': '"SansMetric", sans-serif',
                      'font-size': '11px',
                      'font-weight': '700',
                      'font-style': 'normal',
                      'line-height': '16.5px',
                      'color': 'rgb(255, 255, 255)',
                    },
                    'children': [
                      {'text': 'Plan Route'},
                    ],
                  },
                  {
                    'id': 'e7',
                    'tag': 'p',
                    'attrs': {},
                    'style': {'display': 'block'},
                    'text': {
                      'font-family': '"SansMetric", sans-serif',
                      'font-size': '11px',
                      'font-weight': '400',
                      'font-style': 'normal',
                      'line-height': '16.5px',
                      'color': 'rgb(152, 166, 186)',
                    },
                    'children': [
                      {'text': 'Configure pickup coordinates and fare lock.'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    };

    final plainCode = _emitJson(pageJson, options: const Options(plain: true, keys: false));
    expect(plainCode, contains('InlineAtom('));
    expect(plainCode, contains('TopBaseline('));
    expect(plainCode, contains('at: 11'));

    final refCode = _emitJson(pageJson, options: const Options(referenceOnly: true, keys: false));
    expect(refCode, isNot(contains('TopBaseline(')));
  });

  test('Wave 11: live Flutter widget tests for runtime height/orientation/aspect-ratio @media rules', () {
    final emitterRoot = Directory.current.path;
    final readerCli = File('$emitterRoot/../reader/src/cli.ts').absolute.path;

    final dir = Directory.systemTemp.createTempSync('h2f_w11_media_height_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final htmlFile = File('${dir.path}/media_demo.html')
      ..writeAsStringSync(r'''
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  *, *::before, *::after { box-sizing: border-box; }
  html, body { margin: 0; padding: 0; background: #faf7f1; }
  .map-hero {
    min-height: clamp(280px, 34vh, 380px);
    background-color: #ffffff;
    border: 1px solid #e4ddd0;
  }
  @media (orientation: landscape) and (min-height: 760px) {
    .map-hero { min-height: 320px; }
  }
  @media (orientation: portrait) and (max-height: 920px) {
    .map-hero { min-height: 292px; }
  }
  @media (max-height: 680px) {
    .map-hero { min-height: 280px; }
  }
  .banner {
    height: 40px;
    background-color: #165b63;
    color: #ffffff;
  }
  @media (max-height: 680px) {
    .banner { display: none; }
  }
  .wide-ratio {
    height: 24px;
    background-color: #e9f1f1;
  }
  @media (min-aspect-ratio: 16/9) {
    .wide-ratio { height: 48px; }
  }
  .inv-box {
    height: 30px;
    background-color: #f2ece0;
  }
  @media (orientation: portrait) and (max-height: 920px) {
    #inv-box { height: 60px; }
  }
  @media (max-height: 680px) {
    .inv-box { height: 45px; }
  }
</style>
</head>
<body>
  <div class="map-hero">Hero</div>
  <div class="banner">ShortHidden</div>
  <div class="wide-ratio">RatioBox</div>
  <div id="inv-box" class="inv-box">InvBox</div>
</body>
</html>
''');

    final readOut = Directory('${dir.path}/read_out')..createSync();
    final readRun = Process.runSync(
      _bun,
      [readerCli, htmlFile.path, '-o', readOut.path, '--viewport', '390x844', '--widths', '390,820,1440'],
    );
    expect(readRun.exitCode, 0, reason: 'reader failed:\n${readRun.stdout}\n${readRun.stderr}');

    final page = Page.read('${readOut.path}/media_demo/page.json');
    final pkgDir = Directory('${dir.path}/pkg');
    writePackage(
      [page],
      pkgDir.path,
      name: 'w11_media_demo_pkg',
      options: const Options(plain: true, splitStyles: true),
    );

    // Pure viewport predicates must NOT emit css_states.dart or StatefulWidget!
    expect(File('${pkgDir.path}/lib/src/css_states.dart').existsSync(), isFalse);
    final screenSrc = File('${pkgDir.path}/lib/src/media_demo.dart').readAsStringSync();
    expect(screenSrc, contains('StatelessWidget'));
    expect(screenSrc, isNot(contains('StatefulWidget')));
    for (final banned in const ['CssStates', 'StateOwner', 'StateToggle', 'ValueNotifier']) {
      expect(screenSrc, isNot(contains(banned)), reason: 'screen leaked $banned');
    }

    File('${pkgDir.path}/test/w11_media_widget_test.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w11_media_demo_pkg/w11_media_demo_pkg.dart';

void main() {
  Future<void> pumpAt(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFAF7F1),
        builder: (_, _) => const MediaDemo(),
      ),
    );
    await tester.pump();
  }

  double heroMinHeight(WidgetTester tester) {
    final cb = tester
        .widgetList<ConstrainedBox>(find.ancestor(of: find.text('Hero'), matching: find.byType(ConstrainedBox)))
        .first;
    return cb.constraints.minHeight;
  }

  double boxHeightOf(WidgetTester tester, String label) {
    final box = find.ancestor(of: find.text(label), matching: find.byType(ColoredBox)).first;
    return tester.getSize(box).height;
  }

  testWidgets('mobile 390x844 matches portrait & max-height:920', (tester) async {
    await pumpAt(tester, const Size(390, 844));
    expect(heroMinHeight(tester), closeTo(292.0, 0.01));
    expect(find.text('ShortHidden'), findsOneWidget);
    expect(boxHeightOf(tester, 'RatioBox'), closeTo(24.0, 0.01));
    expect(boxHeightOf(tester, 'InvBox'), closeTo(60.0, 0.01));
  });

  testWidgets('tablet 820x1024 falls back to clamp(280px, 34vh, 380px) = 348.16', (tester) async {
    await pumpAt(tester, const Size(820, 1024));
    expect(heroMinHeight(tester), closeTo(348.16, 0.01));
    expect(find.text('ShortHidden'), findsOneWidget);
    expect(boxHeightOf(tester, 'RatioBox'), closeTo(24.0, 0.01));
    expect(boxHeightOf(tester, 'InvBox'), closeTo(30.0, 0.01));
  });

  testWidgets('desktop 1440x900 matches landscape & min-height:760', (tester) async {
    await pumpAt(tester, const Size(1440, 900));
    expect(heroMinHeight(tester), closeTo(320.0, 0.01));
    expect(find.text('ShortHidden'), findsOneWidget);
    expect(boxHeightOf(tester, 'RatioBox'), closeTo(24.0, 0.01));
    expect(boxHeightOf(tester, 'InvBox'), closeTo(30.0, 0.01));
  });

  testWidgets('short portrait 390x600: max-height:680 wins for Hero/Banner, higher-specificity #inv-box wins for InvBox', (tester) async {
    await pumpAt(tester, const Size(390, 600));
    expect(heroMinHeight(tester), closeTo(280.0, 0.01));
    expect(find.text('ShortHidden'), findsNothing);
    expect(boxHeightOf(tester, 'InvBox'), closeTo(60.0, 0.01));
  });

  testWidgets('short wide 1280x600: max-height:680 wins for InvBox (.inv-box) and min-aspect-ratio:16/9 activates', (tester) async {
    await pumpAt(tester, const Size(1280, 600));
    expect(heroMinHeight(tester), closeTo(280.0, 0.01));
    expect(find.text('ShortHidden'), findsNothing);
    expect(boxHeightOf(tester, 'RatioBox'), closeTo(48.0, 0.01));
    expect(boxHeightOf(tester, 'InvBox'), closeTo(45.0, 0.01));
  });
}
''');

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: pkgDir.path);
    expect(pub.exitCode, 0, reason: 'flutter pub get failed:\n${pub.stdout}\n${pub.stderr}');

    final analyze = Process.runSync(
      _flutter,
      ['analyze', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: pkgDir.path,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

    final run = Process.runSync(
      _flutter,
      ['test', 'test/w11_media_widget_test.dart'],
      workingDirectory: pkgDir.path,
    );
    expect(run.exitCode, 0, reason: 'flutter test failed:\n${run.stdout}\n${run.stderr}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
