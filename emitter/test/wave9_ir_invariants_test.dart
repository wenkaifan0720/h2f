/// Regression tests for Wave 9 PR #57 (IR soundness, invariants I2 to I7, the
/// Stress-64 P0 fixes and atomic packaging):
/// - Item 1: `<screen>_styles.dart` imports `css_states.dart` where it reads it, and
///   the package holds that file where something imports it.
/// - Item 2: no `Expanded` in a vertical line whose height has no end on a pass it
///   is laid out in (a `TrackCell` as tall as its content; the vertical arm of a
///   responsive `Flex`).
/// - Item 3: a constant holds constants alone: `Sel` with a flag, and a tree changed
///   between two renders.
/// - Item 4: a stateful lowering that runs out of steps, or that is given a tree
///   without end, keeps the `StateOwner`.
/// - Item 5: `ir_verify.dart` finds what breaks I2, I3, I4 and I7, and nothing in
///   what real apps lower to.
/// - Item 6: a conversion that fails leaves the package before it as it was, and
///   fonts of one file name keep apart.
///
/// The tests over the benchmark's dev apps are skipped where it is not mounted
/// (`H2F_BENCH_READER_OUT` says where it is).
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:h2f/src/runtime.dart' show readsCssStates;
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _options = Options(
  states: true,
  plain: true,
  fillFrame: true,
  sourceShapeOnly: true,
  splitStyles: true,
  webLinks: true,
  foldRepeats: true,
);

Options _withFuel(int fuel) => Options(
  states: true,
  plain: true,
  fillFrame: true,
  sourceShapeOnly: true,
  splitStyles: true,
  webLinks: true,
  foldRepeats: true,
  rewriteFuel: fuel,
);

final _benchmark =
    Platform.environment['H2F_BENCH_READER_OUT'] ?? '/Volumes/Extreme Pro/drip-data/h2f-bench-200/_reader_out';

/// Dev apps alone: the held-out ones are not for tests to read.
const _devApps = [
  'stress_dev_01_responsive_ai_assistant',
  'stress_dev_02_responsive_events_rsvp',
  'stress_dev_03_responsive_learning_streaks',
  'stress_dev_06_flex_ai_assistant',
  'stress_dev_08_flex_learning_streaks',
  'stress_dev_10_grid_stays_marketplace',
  'stress_dev_11_grid_ai_assistant',
  'stress_dev_12_grid_events_rsvp',
  'stress_dev_13_state_modern_banking',
  'stress_dev_16_state_ai_assistant',
  'stress_dev_17_cascade_health_wellness',
  'stress_dev_21_typography_ecommerce_store',
  'stress_dev_22_typography_health_wellness',
  'stress_dev_23_typography_modern_banking',
  'stress_dev_27_paint_health_wellness',
  'stress_dev_28_paint_modern_banking',
  'stress_dev_32_shell_health_wellness',
  'new_jsx_dev_06_events_rsvp_apple_find_my',
  'new_jsx_dev_10_investing_brokerage_apple_wallet',
  'new_jsx_dev_12_maps_navigation_bear',
  'new_jsx_dev_18_ride_hailing_brilliant',
  'new_jsx_dev_34_events_rsvp_doordash',
  'new_jsx_dev_46_ride_hailing_homebase',
];

Page _devApp(String name) => Page.read('$_benchmark/$name/page.json');

/// Why the tests over [names] are skipped, or null.
String? _unlessMounted(List<String> names) =>
    names.every((n) => File('$_benchmark/$n/page.json').existsSync()) ? null : 'the benchmark is not mounted';

Map<String, Object?> _el(
  String tag,
  String id, {
  Map<String, String>? style,
  Map<String, Object?>? states,
  Map<String, String>? from1024,
  Map<String, Object?> more = const {},
  List<Object>? kids,
}) => {
  'id': id,
  'tag': tag,
  'style': {'display': 'block', ...?style},
  if (states != null) 'states': states,
  if (from1024 != null)
    'ranges': [
      {'min': 1024, 'max': null, 'style': from1024},
    ],
  ...more,
  if (kids != null)
    'children': [
      for (final k in kids) k is String ? {'text': k} : k,
    ],
};

Map<String, Object?> _p(String id, String text) =>
    _el('p', id, style: const {'font-size': '14px', 'line-height': '20px'}, kids: [text]);

Page _page(
  String id,
  Map<String, Object?> root, {
  int width = 1280,
  Map<String, List<String>> openers = const {},
  Map<String, List<String>> closers = const {},
  List<Face> fonts = const [],
}) {
  final index = <String, List<String>>{};
  void scan(Object? node) {
    if (node is! Map || node['id'] == null) return;
    for (final state in (node['states'] as Map? ?? const {}).keys) {
      (index['$state'] ??= []).add('${node['id']}');
    }
    (node['children'] as List? ?? const []).forEach(scan);
  }

  scan(root);
  return Page.fromJson(
    {
      'viewport': {'width': width, 'height': 900},
      'fonts': const <Object>[],
      if (index.isNotEmpty) 'stateIndex': index,
      if (openers.isNotEmpty) 'openers': openers,
      if (closers.isNotEmpty) 'closers': closers,
      'root': root,
    },
    id: id,
    resources: PageResources(fonts: fonts),
  );
}

T _inTemp<T>(T Function(Directory dir) run) {
  final dir = Directory.systemTemp.createTempSync('h2f_w9_');
  try {
    return run(dir);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

Emitted _emit(List<Page> pages, {Options options = _options}) => _inTemp((d) => emitPages(pages, d.path, options));

// ---------------------------------------------------------------------- pages

/// A picture whose text names what `css_states.dart` declares.
Page _statesInTextPage([String id = 'states_in_text']) => _page(
  id,
  _el(
    'div',
    'r',
    kids: [
      _el(
        'svg',
        'v',
        style: const {'width': '120px', 'height': '40px'},
        more: const {
          'svg':
              '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 40" width="120" height="40">'
              '<rect x="1" y="1" width="118" height="38" rx="6" fill="#eef"/>'
              '<text x="10" y="24" font-size="10">focusVisible Timing( Steps( CssState(</text></svg>',
        },
      ),
    ],
  ),
);

/// Buttons whose transitions name their durations and curves.
Page _hoverPage() => _page(
  'hovers',
  _el(
    'div',
    'r',
    kids: [
      for (final i in [1, 2, 3])
        _el(
          'button',
          'b$i',
          style: const {
            'background-color': 'rgb(10, 20, 200)',
            'padding-top': '8px',
            'transition-property': 'background-color',
            'transition-duration': '0.28s',
            'transition-timing-function': 'cubic-bezier(0.22, 1, 0.36, 1)',
          },
          states: {
            'b$i:hover': {
              'style': {'background-color': 'rgb(200, 20, 10)'},
            },
          },
          kids: ['Button $i'],
        ),
    ],
  ),
);

/// The Scout of stress_dev_32: in a grid that stretches its items, a cell holds a
/// column of `height: 100%` whose last item grows.
Page _stretchedCellPage() => _page(
  'stretched_cell',
  _el(
    'div',
    'r',
    kids: [
      _el(
        'div',
        'g',
        style: const {
          'display': 'grid',
          'grid-template-columns': 'repeat(1, minmax(0px, 1fr))',
          'align-items': 'stretch',
          'row-gap': 'calc(20px)',
          'column-gap': 'calc(20px)',
        },
        from1024: const {'grid-template-columns': 'repeat(12, minmax(0px, 1fr))'},
        kids: [
          _el(
            'div',
            'a',
            from1024: const {'grid-column-start': 'span 8', 'grid-column-end': 'span 8'},
            kids: [_p('a1', 'A long card. ' * 60)],
          ),
          _el(
            'div',
            'b',
            from1024: const {'grid-column-start': 'span 4', 'grid-column-end': 'span 4'},
            kids: [
              _el(
                'div',
                'c',
                style: const {'display': 'flex', 'height': '100%', 'flex-direction': 'column', 'row-gap': 'calc(16px)'},
                kids: [
                  _el('section', 't', style: const {'padding-top': '16px'}, kids: [_p('t1', 'Timer')]),
                  _el(
                    'section',
                    's',
                    style: const {
                      'display': 'flex',
                      'flex-grow': '1',
                      'flex-shrink': '1',
                      'flex-basis': '0%',
                      'min-height': '0px',
                      'overflow-x': 'hidden',
                      'overflow-y': 'hidden',
                      'flex-direction': 'column',
                      'justify-content': 'space-between',
                      'background-color': 'rgb(240, 240, 230)',
                    },
                    kids: [_p('s1', 'Scout'), _p('s2', 'Footer')],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  ),
  width: 390,
);

/// A panel over a button that stand in a row from 1024px, where it grows.
Page _responsiveFlexPage() => _page(
  'responsive_flex',
  _el(
    'div',
    'r',
    kids: [
      _el(
        'div',
        'f',
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': 'calc(12px)',
          'column-gap': 'calc(12px)',
        },
        from1024: const {'flex-direction': 'row', 'align-items': 'center'},
        kids: [
          _el(
            'div',
            'x',
            style: const {'min-width': '0px'},
            from1024: const {'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%'},
            kids: [
              _p('x1', 'The heading of the panel'),
              _p('x2', 'Some more words under it'),
              _el(
                'ul',
                'u',
                kids: [
                  _el('li', 'l1', kids: [_p('l1p', 'One')]),
                  _el('li', 'l2', kids: [_p('l2p', 'Two')]),
                ],
              ),
            ],
          ),
          _el('button', 'y', style: const {'padding-top': '8px', 'flex-shrink': '0'}, kids: ['Save']),
        ],
      ),
    ],
  ),
  width: 390,
);

/// Two disclosures over a button that hovers.
Page _disclosurePage() {
  Map<String, Object?> details(int i) => _el(
    'details',
    'd$i',
    states: {
      'd$i:open': {
        'attrs': {'open': ''},
      },
    },
    kids: [
      _el('summary', 's$i', kids: ['Title $i']),
      _el(
        'div',
        'e$i',
        style: const {'display': 'none'},
        states: {
          'd$i:open': {
            'style': {'display': 'block'},
          },
        },
        kids: [_p('p$i', 'Body $i')],
      ),
    ],
  );
  final toggles = {
    for (final i in [1, 2]) 'd$i:open': ['s$i'],
  };
  return _page(
    'disclosures',
    _el(
      'div',
      'r',
      kids: [
        details(1),
        details(2),
        _el(
          'button',
          'h',
          style: const {'background-color': 'rgb(10, 20, 200)'},
          states: const {
            'h:hover': {
              'style': {'background-color': 'rgb(200, 20, 10)'},
            },
          },
          kids: ['Hover'],
        ),
      ],
    ),
    openers: toggles,
    closers: toggles,
  );
}

/// A page the emitter throws on, once it has begun: no host takes that slot.
Page _failingPage() => _page(
  'failing',
  _el(
    'div',
    'r',
    kids: [
      _el(
        'div',
        'h',
        more: const {
          'hostSlot': {
            'role': 'chart',
            'params': {
              'data': {'no': 'reference'},
            },
          },
        },
      ),
    ],
  ),
);

Page _wordPage(String id, String word, {List<Face> fonts = const [], List<String> weights = const []}) => _page(
  id,
  _el(
    'div',
    'r',
    kids: [
      _p('w', word),
      for (final w in weights)
        _el(
          'p',
          'w$w',
          more: {
            'text': {'font-family': 'Acme', 'font-weight': w, 'font-size': '14px'},
          },
          kids: ['Weight $w'],
        ),
    ],
  ),
  fonts: fonts,
);

// ----------------------------------------------------------------------- live

void _run(List<String> args, String dir, String what) {
  final res = Process.runSync(_flutter, args, workingDirectory: dir);
  expect(res.exitCode, 0, reason: '$what failed:\n${res.stdout}\n${res.stderr}');
}

void _pubGet(String dir) {
  if (Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir).exitCode == 0) return;
  _run(['pub', 'get'], dir, 'flutter pub get');
}

void _analyze(String dir) => _run(['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'], dir, 'flutter analyze');

/// Builds every screen of [package] afresh, in the package's own fonts, at each
/// width of the sweep and each text scale; no build may throw.
void _sweep(String dir, String package) {
  File('$dir/test/w9_sweep_test.dart').writeAsStringSync('''
import 'dart:io';

import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$package/$package.dart' show screens;

void main() {
  setUpAll(() async {
    final faces = <String, Set<String>>{};
    var family = '';
    for (final line in File('pubspec.yaml').readAsLinesSync()) {
      if (RegExp('- family: (.*)').firstMatch(line) case final m?) family = m[1]!.replaceAll('"', '');
      if (RegExp('- asset: (.*)').firstMatch(line) case final m?) {
        (faces[family] ??= {}).add(m[1]!.replaceAll('"', ''));
      }
    }
    for (final MapEntry(:key, :value) in faces.entries) {
      for (final name in [key, 'packages/$package/\$key']) {
        final loader = FontLoader(name);
        for (final asset in value) {
          loader.addFont(Future.value(ByteData.sublistView(File(asset).readAsBytesSync())));
        }
        await loader.load();
      }
    }
  });
  for (final (title, screen) in screens) {
    testWidgets(title, (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      final thrown = <String>[];
      final report = FlutterError.onError;
      var at = '';
      FlutterError.onError = (d) => thrown.add('\$at \${d.exceptionAsString().split('\\n').first}');
      for (final width in <double>[320, 360, 390, 414, 480, 600, 640, 768, 900, 1023, 1024, 1280, 1440]) {
        for (final scale in <double>[1, 1.3, 1.5]) {
          at = '\$width@\$scale';
          tester.view.physicalSize = Size(width, 900);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: MediaQueryData(size: Size(width, 900), textScaler: TextScaler.linear(scale)),
                child: screen,
              ),
            ),
          );
        }
      }
      FlutterError.onError = report;
      expect(thrown, isEmpty);
    });
  }
}
''');
  _run(['test', '--no-pub', 'test/w9_sweep_test.dart'], dir, 'flutter test');
}

/// Every file under [dir] and what is in it, by path.
Map<String, String> _held(String dir) => {
  for (final f in Directory(dir).listSync(recursive: true, followLinks: false))
    if (f is File) f.path.substring(dir.length + 1): String.fromCharCodes(f.readAsBytesSync()),
};

void main() {
  group('Item 1: who imports css_states.dart', () {
    test('a name in a string or a comment is not read', () {
      expect(readsCssStates("const svg = r'<text>Timing( focusVisible CssState(</text>';", library: true), isFalse);
      expect(
        readsCssStates('// a Timing(150, Curves.ease)\nconst d = Duration(milliseconds: 1);', library: true),
        isFalse,
      );
      expect(readsCssStates('const quickDuration = Duration(milliseconds: 150);', library: true), isFalse);
      expect(readsCssStates('final t = Timing(150, Curves.ease);'), isTrue);
      expect(readsCssStates('final c = context.state(a, {b: c});'), isTrue);
      expect(readsCssStates('final keys = {focusVisible: 1};', library: true), isTrue);
      // A parameter of that name is not the constant.
      expect(readsCssStates('bool f(bool focusVisible) => focusVisible;', library: true), isFalse);
    });

    for (final (name, pages) in [
      ('one screen', () => [_statesInTextPage()]),
      ('transitions lowered to plain Flutter', () => [_hoverPage()]),
      ('shared styles', () => [_statesInTextPage(), _hoverPage(), _statesInTextPage('again')]),
    ]) {
      test('$name: an import where the file is, and only there', () {
        final sources = _emit(pages()).sources;
        final importers = [
          for (final e in sources.entries)
            if (e.value.contains("css_states.dart';")) e.key,
        ];
        expect(importers, isEmpty);
        expect(sources.keys, isNot(contains('css_states.dart')));
      });
    }

    test(
      'stress_dev_27: no import of a file that is not written, and nothing to analyze',
      () {
        _inTemp((d) {
          writePackage([_devApp('stress_dev_27_paint_health_wellness')], d.path, name: 'app', options: _options);
          expect(File('${d.path}/lib/src/css_states.dart').existsSync(), isFalse);
          _pubGet(d.path);
          _analyze(d.path);
        });
      },
      skip: _unlessMounted(['stress_dev_27_paint_health_wellness']),
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });

  group('Item 2: nothing expands along an axis without end', () {
    test('a column in a cell as tall as its content is a FlexLine', () {
      final emitted = _emit([_stretchedCellPage()]);
      final code = emitted.sources['stretched_cell.dart']!;
      // A row of the grid is as deep as its deepest cell, which an
      // IntrinsicHeight asks; one over another, the cells take their own depth.
      expect(code, isNot(contains('Tracks(')));
      expect(code, contains('(width >= 1024 ? IntrinsicHeight(child: Row(crossAxisAlignment: .stretch'));
      expect(code, contains('Expanded(flex: (width >= 1024 ? 1 : 0)'));
      expect(code, contains('direction: .vertical'));
      expect(verifyEmitterInvariants(emitted), isEmpty);
    });

    test('an item that grows in a row has a flex of 0 in the column', () {
      final emitted = _emit([_responsiveFlexPage()]);
      final code = emitted.sources['responsive_flex.dart']!;
      expect(code, contains('direction: (width >= 1024 ? .horizontal : .vertical)'));
      expect(code, contains('Expanded(flex: (width >= 1024 ? 1 : 0)'));
      expect(verifyEmitterInvariants(emitted), isEmpty);
    });

    test('live: every page builds from 320 to 1440px at text scales 1, 1.3 and 1.5', () {
      _inTemp((d) {
        final pages = [
          _statesInTextPage(),
          _hoverPage(),
          _stretchedCellPage(),
          _responsiveFlexPage(),
          _disclosurePage(),
        ];
        writePackage(pages, d.path, name: 'w9_pages', options: _options);
        _pubGet(d.path);
        _analyze(d.path);
        _sweep(d.path, 'w9_pages');
      });
    }, timeout: const Timeout(Duration(minutes: 10)));

    test(
      'live: stress_dev_32 builds from 320 to 1440px at text scales 1, 1.3 and 1.5',
      () {
        _inTemp((d) {
          writePackage([_devApp('stress_dev_32_shell_health_wellness')], d.path, name: 'app', options: _options);
          _pubGet(d.path);
          _analyze(d.path);
          _sweep(d.path, 'app');
        });
      },
      skip: _unlessMounted(['stress_dev_32_shell_health_wellness']),
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });

  group('Item 3: a constant holds constants alone', () {
    Call box(X width) => Call('SizedBox', named: {'width': width});
    String written(X x) => x.render(false).replaceAll(',)', ')');

    test('a choice by a flag is one where the flag and both arms are', () {
      expect(
        box(Sel('active', const Lit('enabled'), const Param('value'), const Lit('0'))).render(false),
        'SizedBox(width: (enabled ? value : 0))',
      );
      expect(
        box(Sel('active', const Lit('enabled'), const Lit('0'), const Param('value'))).render(false),
        'SizedBox(width: (enabled ? 0 : value))',
      );
      expect(
        box(Sel('active', const Lit('enabled', k: false), const Lit('1'), const Lit('0'))).render(false),
        'SizedBox(width: (enabled ? 1 : 0))',
      );
      expect(Sel('active', const Lit('enabled'), const Lit('1'), const Lit('0')).k, isTrue);
    });

    test('a choice already made is the arm it is', () {
      expect(
        box(Sel('', const Lit('true'), const Lit('4'), const Param('value'))).render(false),
        'const SizedBox(width: 4)',
      );
      expect(
        box(Sel('', const Lit('false'), const Param('value'), const Lit('4'))).render(false),
        'const SizedBox(width: 4)',
      );
      expect(
        box(Sel('', const Lit('true'), const Param('value'), const Lit('4'))).render(false),
        'SizedBox(width: value)',
      );
    });

    test('a tree changed after it was written is written as it is now', () {
      final text = Call('Text', pos: [const Lit("'hi'")]);
      final center = Call('Center', named: {'child': text});
      expect(center.render(false), "const Center(child: Text('hi'))");
      text.setNamed('style', const Param('currentStyle'));
      expect(center.k, isFalse);
      expect(written(center), "Center(child: Text('hi', style: currentStyle))");
      text.setNamed('style', const Lit('bodyStyle'));
      expect(written(center), "const Center(child: Text('hi', style: bodyStyle))");
    });

    test('and so is a list whose items changed, under any number of parents', () {
      final items = <X>[const Lit('SizedBox()')];
      final list = ListX(items);
      X tree = Call('Column', named: {'children': list});
      for (var i = 0; i < 30; i++) {
        tree = Call('Center', named: {'child': tree});
      }
      expect(tree.render(false), startsWith('const Center('));
      items.add(const Param('footer'));
      expect(tree.render(false), isNot(contains('const')));
      items.removeLast();
      expect(tree.render(false), startsWith('const Center('));
    });

    test('a parameter in a shared body is not a constant while it is written', () {
      final width = Lit('8');
      final body = box(width);
      expect(body.render(false), 'const SizedBox(width: 8)');
      X.subst = {width: const Param('size')};
      try {
        expect(body.render(false), 'SizedBox(width: size)');
      } finally {
        X.subst = null;
      }
      expect(body.render(false), 'const SizedBox(width: 8)');
    });
  });

  group('Item 4: a stateful lowering ends', () {
    test('with steps to spare a disclosure is a StatefulWidget of its own', () {
      final code = _emit([_disclosurePage()]).sources['disclosures.dart']!;
      expect(code, contains('setState('));
      expect(code, isNot(contains('_details2Open')));
    });

    test('out of steps it is left to the screen, whole', () {
      for (final fuel in [0, 1, 2, 3, 5, 8, 14]) {
        final emitted = _emit([_disclosurePage()], options: _withFuel(fuel));
        final code = emitted.sources['disclosures.dart']!;
        expect(code, isNot(contains('setState(')), reason: 'fuel $fuel');
        for (final text in ['Title 1', 'Body 1', 'Title 2', 'Body 2', 'Hover']) {
          expect(code, contains("'$text'"), reason: 'fuel $fuel');
        }
        expect(verifyEmitterInvariants(emitted), isEmpty, reason: 'fuel $fuel');
      }
    });

    test('wherever it runs out, what is written holds', () {
      for (var fuel = 15; fuel < 120; fuel += 7) {
        expect(verifyEmitterInvariants(_emit([_disclosurePage()], options: _withFuel(fuel))), isEmpty, reason: '$fuel');
      }
    });

    test('a tree too deep, or without end, keeps its StateOwner', () {
      final emitter = Emitter(_disclosurePage(), Tokens(), options: _options);
      Call owner(X child) =>
          Call('StateOwner', named: {'id': const Lit("'a'"), 'builder': Fn('context', child)}, ctorConst: false);
      X deep = Call('Text', pos: [const Lit("'end'")]);
      for (var i = 0; i < 20000; i++) {
        deep = Call('Padding', named: {'child': deep});
      }
      final tall = owner(deep);
      expect(emitter.lowerLocalStatesForTest(tall), same(tall));

      final items = <X>[];
      final endless = owner(Call('Column', named: {'children': ListX(items)}));
      items.add(endless);
      expect(emitter.lowerLocalStatesForTest(endless), same(endless));
    });
  });

  group('Item 5: what the verifier finds', () {
    List<String> found(X tree, {List<IrDef> defs = const [], String? styles, bool referenceOnly = false}) => [
      for (final v in verifyIrInvariants(tree: tree, defs: defs, styles: styles, referenceOnly: referenceOnly))
        '${v.invariant} ${v.where}: ${v.message}',
    ];
    Matcher only(String invariant, String part) =>
        allOf(isNotEmpty, everyElement(startsWith('$invariant ')), contains(contains(part)));
    final text = Call('Text', pos: [const Lit("'a'")]);
    Call use(String name, [Map<String, X> args = const {}]) => Call(name, named: args);
    X column(List<X> children) => Call('Column', named: {'children': ListX(children)});
    X scroll(X child) => Call('SingleChildScrollView', named: {'child': child});
    X tracks(X child, {X? rows}) => Call(
      'Tracks',
      named: {
        'align': const Lit('.stretch'),
        'rows': rows,
        'autoRows': rows,
        'children': ListX([
          Call('TrackCell', named: {'child': child}),
        ]),
      },
    );
    X expanded([X? flex]) => Call('Expanded', named: {'flex': flex, 'child': text});

    test('I2: a widget reads what it is given', () {
      final title = Call('Text', pos: [const Param('title')]);
      const params = [('title', 'String')];
      expect(found(use('_Card', {'title': const Lit("'a'")}), defs: [IrDef('_Card', title, params: params)]), isEmpty);
      expect(
        found(
          use('_Card'),
          defs: [
            IrDef('_Card', Call('Text', pos: [const Param('subtitle')]), params: params),
          ],
        ),
        only('I2', 'subtitle'),
      );
      expect(
        found(
          use('_Card'),
          defs: [
            IrDef('_Card', Call('Text', pos: [const Lit("'\${_state.count}'", k: false)])),
          ],
        ),
        only('I2', '_state'),
      );
      expect(found(use('_Gone')), only('I2', '_Gone'));
      expect(
        found(
          use('_Card'),
          defs: [
            IrDef('_Card', Call('Text', pos: [const Lit("_open ? 'a' : 'b'", k: false)]), fields: [('_open', 'bool')]),
          ],
        ),
        isEmpty,
      );
    });

    test('I2: what is bound round a node is in scope', () {
      final rows = ForX('item', TypedListX('String', [const Lit("'a'")]), Call('Text', pos: [const Param('item')]));
      expect(found(column([rows])), isEmpty);
      expect(
        found(
          column([
            rows,
            Call('Text', pos: [const Param('item')]),
          ]),
        ),
        only('I2', 'item'),
      );
    });

    test('I2: the fields of a state class and of the styles file', () {
      String card(String body) =>
          "import 'styles.dart' as styles;\n"
          'class _Card extends StatefulWidget {\n'
          '  const _Card({required this.title});\n  final String title;\n'
          '  @override\n  State<_Card> createState() => _CardState();\n}\n'
          'class _CardState extends State<_Card> {\n'
          '  @override\n  Widget build(BuildContext context) => $body;\n}\n';
      List<String> of(String body) => [
        for (final v in verifyLibraries({'a.dart': card(body), 'styles.dart': 'const card = TextStyle();'}))
          '${v.invariant} ${v.message}',
      ];
      expect(of('Text(widget.title, style: styles.card)'), isEmpty);
      expect(of('Text(widget.name, style: styles.card)'), only('I2', 'widget.name'));
      expect(of('Text(widget.title, style: styles.gone)'), only('I2', 'styles.gone'));
      expect(of('Text(title, style: styles.card)'), only('I2', 'reads title'));
    });

    test('I3: a local asserts what a test has passed', () {
      const params = [('icon', 'String?'), ('alt', 'bool')];
      List<String> of(List<String> locals) => found(
        use('_Card'),
        defs: [
          IrDef(
            '_Card',
            Call('Text', pos: [const Lit('line', k: false)]),
            params: params,
            locals: locals,
          ),
        ],
      );
      expect(of(['final line = icon!;']), only('I3', 'icon!'));
      expect(of(['final line = icon!.trim();']), only('I3', 'icon!'));
      expect(of(["final line = icon == null ? icon! : '';"]), only('I3', 'icon!'));
      expect(of(["final line = icon == null || alt ? icon! : '';"]), isEmpty);
      expect(of(["final line = icon != null ? icon! : '';"]), isEmpty);
      expect(of(["final line = icon == null ? '' : icon!;"]), isEmpty);
      expect(of(["if (icon == null) return const SizedBox();", 'final line = icon!;']), isEmpty);
      expect(of(["final line = alt && icon != null ? icon! : '';"]), isEmpty);
      // Which flags go with which parameters is not told here.
      expect(of(["final line = alt ? icon! : '';"]), isEmpty);
    });

    test('I4: a constant holds no parameter and no final', () {
      expect(found(Call('SizedBox', named: {'width': const Lit('4')})), isEmpty);
      // What says it is a constant and is not.
      expect(
        found(
          use('_Card'),
          defs: [
            IrDef('_Card', Call('SizedBox', named: {'width': const Lit('size')}), params: [('size', 'double')]),
          ],
        ),
        only('I4', 'size'),
      );
      const styles = "final photo = base64Decode('');\nconst body = TextStyle();";
      X styled(String name) => Call('Text', pos: [const Lit("'a'")], named: {'style': Lit('styles.$name')});
      expect(found(styled('body'), styles: styles), isEmpty);
      expect(found(styled('photo'), styles: styles), only('I4', 'styles.photo'));
      expect(found(ListX([const Lit('styles.photo')]), styles: styles), only('I4', 'styles.photo'));
      expect(
        found(
          TypedListX('({String svg})', [
            RecordX([('svg', const Lit('styles.photo'))]),
          ]),
          styles: styles,
        ),
        only('I4', 'styles.photo'),
      );
    });

    test('I4: css_states.dart is imported where it is read, and written where it is imported', () {
      List<String> of(Map<String, String> sources) => [
        for (final v in verifyLibraries(sources)) '${v.invariant} ${v.where}: ${v.message}',
      ];
      const reads = "import 'css_states.dart';\nfinal t = Timing(150, Curves.ease);";
      const states = 'class Timing {}';
      expect(of({'a_styles.dart': reads, 'css_states.dart': states}), isEmpty);
      expect(of({'a_styles.dart': reads}), contains(allOf(startsWith('I4 '), contains('not written'))));
      expect(
        of({'a_styles.dart': "import 'css_states.dart';\nconst d = Duration(milliseconds: 1);", 'css_states.dart': ''}),
        only('I4', 'reads nothing of it'),
      );
      expect(of({'a_styles.dart': 'final t = Timing(150, Curves.ease);'}), contains(contains('does not import it')));
      expect(of({'a.dart': 'const a = 1;', 'css_states.dart': ''}), only('I4', 'nothing imports it'));
    });

    test('I2 and I4: what a styles file passes on is read through it', () {
      List<String> of(String exported) => [
        for (final v in verifyLibraries({
          'a.dart': "import 'a_styles.dart' as styles;\nconst t = Text('a', style: styles.card);",
          'a_styles.dart': "$exported\nconst gap = 4.0;",
          'shared_styles.dart': 'const card = TextStyle();\nconst other = TextStyle();',
          'late_styles.dart': 'final card = TextStyle();',
        }))
          '${v.invariant} ${v.message}',
      ];
      expect(of("export 'shared_styles.dart';"), isEmpty);
      expect(of("export 'shared_styles.dart' show card;"), isEmpty);
      expect(of("export 'shared_styles.dart' show other;"), only('I2', 'styles.card'));
      expect(of("export 'shared_styles.dart' hide card;"), only('I2', 'styles.card'));
      expect(of("import 'shared_styles.dart';"), only('I2', 'styles.card'));
      expect(
        of("export 'gone_styles.dart' show card;"),
        contains(contains('exports gone_styles.dart, which is not written')),
      );
      expect(of("export 'late_styles.dart' show card;"), only('I4', 'styles.card'));
    });

    test('I7: nothing expands in a column without end', () {
      expect(found(column([expanded()])), isEmpty);
      expect(found(scroll(column([expanded()]))), only('I7', 'height has no end'));
      expect(found(tracks(column([text, expanded()]))), only('I7', 'in Tracks'));
      expect(
        found(
          tracks(
            column([expanded()]),
            rows: ListX([
              Call('TrackSize.fixed', pos: [const Lit('80')]),
            ]),
          ),
        ),
        isEmpty,
      );
      expect(
        found(
          scroll(
            Call(
              'SizedBox',
              named: {
                'height': const Lit('200'),
                'child': column([expanded()]),
              },
            ),
          ),
        ),
        isEmpty,
      );
      expect(
        found(
          Call(
            'OverflowBox',
            named: {
              'maxHeight': const Lit('double.infinity'),
              'fit': const Lit('.deferToChild'),
              'child': column([
                Call('Flexible', named: {'child': text}),
              ]),
            },
          ),
        ),
        only('I7', 'Flexible'),
      );
      // Through the widgets between them, and what they are given.
      expect(
        found(
          scroll(
            use('_Card', {
              'child': column([expanded()]),
            }),
          ),
          defs: [
            IrDef('_Card', Call('Padding', named: {'child': const Param('child')}), params: [('child', 'Widget')]),
          ],
        ),
        only('I7', 'height has no end'),
      );
    });

    test('I7: nor in the vertical arm of a responsive line', () {
      final tokens = Tokens();
      // The names of the breakpoints are in the package's tokens.dart.
      List<String> held(X tree) => [
        for (final v in verifyIrInvariants(tree: tree, sources: const {})) '${v.invariant} ${v.where}: ${v.message}',
      ];
      X at1000(X wide, X narrow) => Pick([(0, narrow), (1000, wide)], tokens);
      X line(X item) => scroll(
        Call(
          'Flex',
          named: {
            'direction': at1000(const Lit('Axis.horizontal'), const Lit('Axis.vertical')),
            'children': ListX([item]),
          },
          ctorConst: false,
        ),
      );
      expect(held(line(expanded(at1000(const Lit('1'), const Lit('0'))))), isEmpty);
      expect(held(line(at1000(expanded(), text))), isEmpty);
      expect(held(line(Cond('$viewportWidth >= 1000', expanded()))), isEmpty);
      expect(held(line(Cond('$viewportWidth < 640 || $viewportWidth >= 1280', expanded()))), only('I7', 'Expanded'));
      expect(held(line(expanded())), only('I7', 'Expanded of flex 1 in a Flex'));
      expect(held(line(expanded(at1000(const Lit('0'), const Lit('2'))))), only('I7', 'flex 2'));
    });

    test('I7: an OverflowBox is as large as its child where an axis may have no end', () {
      X overflow({bool fits = false}) => Call(
        'OverflowBox',
        named: {
          'maxHeight': const Lit('double.infinity'),
          'fit': fits ? const Lit('.deferToChild') : null,
          'child': text,
        },
      );
      // Placed by its right edge alone: as wide as it likes, and of no height.
      X closed(X child) => Call(
        'Stack',
        named: {
          'children': ListX([
            Call(
              'Positioned',
              named: {
                'right': const Lit('0'),
                'top': const Lit('0'),
                'child': Call('SizedBox', named: {'height': const Lit('0'), 'child': child}),
              },
            ),
          ]),
        },
      );
      expect(found(closed(overflow())), only('I7', 'deferToChild'));
      expect(found(closed(overflow(fits: true))), isEmpty);
      expect(found(closed(overflow()), referenceOnly: true), isEmpty);
      expect(found(overflow()), isEmpty);
    });

    test('I7: a LayoutBuilder is not asked its size before it is laid out', () {
      final builder = Call('LayoutBuilder', named: {'builder': Fn('context, box', text)}, ctorConst: false);
      X stacked(X child) => Call(
        'Stack',
        named: {
          'children': ListX([
            const Lit('SizedBox(width: 10, height: 10)'),
            Call('Positioned.fill', named: {'child': child}),
          ]),
        },
      );
      expect(found(builder), isEmpty);
      for (final ask in [
        (X x) => tracks(x),
        (X x) => Call(
          'FlexLine',
          named: {
            'children': ListX([x]),
          },
        ),
        (X x) => Call(
          'IntrinsicHeight',
          named: {
            'child': Call('Padding', named: {'child': x}),
          },
        ),
      ]) {
        expect(found(ask(builder)), only('I7', 'LayoutBuilder'));
        expect(found(ask(stacked(builder))), isEmpty);
      }
    });

    test('asked for, it stops a conversion that breaks one', () {
      final options = Options(splitStyles: true, reservedNames: {'x'}, verifyIr: true);
      expect(options.verifiesIr, isTrue);
      expect(options.withKeyedFamilies({'a'}).verifyIr, isTrue);
      final sources = _emit([_stretchedCellPage(), _disclosurePage()], options: options).sources;
      expect(sources['disclosures_styles.dart'], contains("export 'shared_styles.dart'"));
      final error = IrInvariantError(const [IrViolation('I2', '_Card', 'reads x, which nothing there declares')]);
      expect('$error', allOf(contains('I2 _Card'), contains('1 place')));
    });

    test(
      'real dev apps break none',
      () {
        final broken = {
          for (final name in _devApps)
            if (verifyEmitterInvariants(_emit([_devApp(name)])) case final all when all.isNotEmpty) name: all,
        };
        expect(broken, isEmpty);
      },
      skip: _unlessMounted(_devApps),
      timeout: const Timeout(Duration(minutes: 20)),
    );
  });

  group('Item 6: a package is replaced whole', () {
    Directory beside(Directory d) => Directory('${d.path}/app');

    void expectNothingLeftOver(Directory d) => expect([
      for (final e in d.listSync(recursive: true)) e.path.split('/').last,
    ], everyElement(isNot(anyOf(contains('staging'), equals('.replaced')))));

    test('a page that cannot be lowered leaves the package before it as it was', () {
      _inTemp((d) {
        final out = beside(d);
        writePackage([_wordPage('home', 'First')], out.path, name: 'app');
        File('${out.path}/NOTES.md').writeAsStringSync('mine');
        final before = _held(out.path);
        expect(before['lib/src/home.dart'], contains("'First'"));

        expect(
          () => writePackage([_wordPage('home', 'Second'), _failingPage()], out.path, name: 'app'),
          throwsFormatException,
        );
        expect(_held(out.path), before);
        expectNothingLeftOver(d);
      });
    });

    test('nor does a first conversion that fails leave anything', () {
      _inTemp((d) {
        expect(() => writePackage([_failingPage()], beside(d).path, name: 'app'), throwsFormatException);
        expect(d.listSync(), isEmpty);
      });
    });

    test('one that cannot be put in place is put back', () {
      _inTemp((d) {
        final out = beside(d);
        writePackage([_wordPage('home', 'First')], out.path, name: 'app');
        // A file where the preview's folder goes: found out after lib/ is replaced.
        Directory('${out.path}/example').deleteSync(recursive: true);
        File('${out.path}/example').writeAsStringSync('mine');
        final before = _held(out.path);
        expect(
          () => writePackage([_wordPage('home', 'Second')], out.path, name: 'app'),
          throwsA(isA<FileSystemException>()),
        );
        expect(_held(out.path), before);
        expectNothingLeftOver(d);
      });
    });

    test('one that succeeds takes away what it needs no more, and nothing of the owner\'s', () {
      _inTemp((d) {
        final out = beside(d);
        writePackage([_wordPage('home', 'First'), _wordPage('about', 'About')], out.path, name: 'app');
        for (final path in ['NOTES.md', 'tool/run.sh', 'example/README.md']) {
          File('${out.path}/$path')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('mine');
        }
        final converted = writePackage([_wordPage('home', 'Second')], out.path, name: 'app');
        final after = _held(out.path);
        expect(after['lib/src/home.dart'], contains("'Second'"));
        expect(after.keys, isNot(contains('lib/src/about.dart')));
        for (final path in ['NOTES.md', 'tool/run.sh', 'example/README.md']) {
          expect(after[path], 'mine');
        }
        for (final f in converted.emitted.files) {
          if (!f.endsWith('fonts.json')) expect(File(f).existsSync(), isTrue, reason: f);
        }
        expectNothingLeftOver(d);
      });
    });

    test('fonts of one file name keep apart, whatever order they come in', () {
      _inTemp((d) {
        Face face(String weight, String bytes, [String folder = '']) {
          final file = File('${d.path}/fonts/${folder.isEmpty ? weight : folder}/acme.ttf')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(bytes);
          return Face('Acme', file.path, weight, 'normal');
        }

        final faces = [
          face('400', 'regular'),
          face('500', 'medium'),
          face('700', 'bold'),
          face('800', 'bold', 'again'),
        ];
        Map<String, String> assets(String to, List<Face> fonts) {
          final out = '${d.path}/$to';
          writePackage(
            [
              _wordPage('home', 'Word', fonts: fonts, weights: ['400', '500', '700', '800']),
            ],
            out,
            name: 'app',
          );
          final pubspec = File('$out/pubspec.yaml').readAsStringSync();
          final byWeight = {
            for (final m in RegExp(r'- asset: (\S+)(?:\s+weight: (\d+))?').allMatches(pubspec))
              m[2] ?? '400': m[1]!.replaceAll('"', ''),
          };
          for (final asset in byWeight.values) {
            expect(File('$out/$asset').existsSync(), isTrue, reason: asset);
          }
          expect(
            {for (final e in byWeight.entries) e.key: File('$out/${e.value}').readAsStringSync()},
            {'400': 'regular', '500': 'medium', '700': 'bold', '800': 'bold'},
          );
          return byWeight;
        }

        final first = assets('one', faces);
        expect(first.values, everyElement(matches(r'^assets/fonts/acme_[0-9a-f]{8}\.ttf$')));
        expect(first.values.toSet(), hasLength(3));
        expect(first['700'], first['800']);
        expect(assets('two', faces.reversed.toList()), first);
      });
    });

    test('a font alone of its name keeps it', () {
      _inTemp((d) {
        final file = File('${d.path}/fonts/acme.ttf')
          ..parent.createSync()
          ..writeAsStringSync('regular');
        final out = '${d.path}/app';
        writePackage(
          [
            _wordPage('home', 'Word', fonts: [Face('Acme', file.path, '400', 'normal')], weights: ['400']),
          ],
          out,
          name: 'app',
        );
        expect(File('$out/assets/fonts/acme.ttf').existsSync(), isTrue);
      });
    });
  });
}
