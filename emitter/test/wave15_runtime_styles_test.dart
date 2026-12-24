import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _opts = Options(
  plain: true,
  states: true,
  fillFrame: true,
  sourceShapeOnly: true,
  splitStyles: true,
  webLinks: true,
  foldRepeats: true,
);

Map<String, Object?> _el(
  String tag, {
  required String id,
  String? name,
  Map<String, String> attrs = const {},
  Map<String, String> style = const {'display': 'block'},
  Map<String, String>? text,
  Map<String, Object?>? states,
  List<Map<String, Object?>>? ranges,
  Map<String, Object?>? control,
  List<Object> kids = const [],
}) => {
  'id': id,
  'tag': tag,
  'name': ?name,
  'attrs': attrs,
  'style': style,
  'text': ?text,
  'states': ?states,
  'ranges': ?ranges,
  'control': ?control,
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

Page _page(
  String id,
  Map<String, Object?> root, {
  String? title,
  int width = 390,
  int height = 844,
  Map<String, List<String>> openers = const {},
  Map<String, List<String>> closers = const {},
  Map<String, String> tokens = const {},
  List<Face> fonts = const [],
}) {
  final stateIndex = <String, Set<String>>{};
  void scan(Object? node) {
    if (node is! Map) return;
    final states = node['states'];
    if (states is Map) {
      for (final k in states.keys) {
        (stateIndex[k as String] ??= {}).add(node['id'] as String);
      }
    }
    final kids = node['children'];
    if (kids is List) {
      for (final k in kids) {
        scan(k);
      }
    }
  }

  scan(root);
  return Page.fromJson(
    {
      if (title != null) 'title': title,
      'viewport': {'width': width, 'height': height},
      'fonts': const <Object>[],
      if (tokens.isNotEmpty) 'tokens': tokens,
      if (stateIndex.isNotEmpty)
        'stateIndex': {
          for (final e in stateIndex.entries) e.key: [...e.value],
        },
      if (openers.isNotEmpty) 'openers': openers,
      if (closers.isNotEmpty) 'closers': closers,
      'root': root,
    },
    id: id,
    resources: PageResources(fonts: fonts),
  );
}

void main() {
  group('Wave 15A: css_box 0.2.3 runtime consolidation, argDefaults & styles compaction', () {
    test('cssBoxVersion is ^0.2.5 and package.dart escapes Unicode BiDi chars in root titles', () {
      expect(cssBoxVersion, '^0.2.5');

      final tmp = Directory.systemTemp.createTempSync('h2f_w15_bidi_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final bidiTitle = 'Inbox \u200E\u202EReverse\u202C \u2066Isolate\u2069 \u061CArabic';
      final page = _page(
        'bidi_page',
        _el(
          'body',
          id: 'body',
          name: bidiTitle,
          style: const {'display': 'block', 'background-color': 'rgb(255, 255, 255)'},
          text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'},
          kids: [
            _el('a', id: 'lnk', attrs: const {'href': 'bidi_other.html'}, kids: const ['Go']),
          ],
        ),
      );
      final other = _page(
        'bidi_other',
        _el(
          'body',
          id: 'body2',
          name: 'Other \u200FPage',
          style: const {'display': 'block', 'background-color': 'rgb(255, 255, 255)'},
          text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'},
          kids: const ['Other screen'],
        ),
      );

      writePackage([page, other], tmp.path, name: 'bidi_pkg', options: _opts);
      final barrel = File('${tmp.path}/lib/bidi_pkg.dart').readAsStringSync();
      final preview = File('${tmp.path}/example/lib/main.dart').readAsStringSync();

      // Raw BiDi code points must never appear in generated Dart literals.
      final bidiRx = RegExp(r'[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]');
      expect(bidiRx.hasMatch(barrel), isFalse, reason: 'Raw BiDi code point leaked into lib/bidi_pkg.dart:\n$barrel');
      expect(bidiRx.hasMatch(preview), isFalse, reason: 'Raw BiDi code point leaked into example/lib/main.dart:\n$preview');
      expect(barrel, contains(r'\u200E'));
      expect(barrel, contains(r'\u202E'));
      expect(barrel, contains(r'\u2066'));
      expect(barrel, contains(r'\u061C'));
      expect(preview, contains(r'\u200E'));
      expect(preview, contains(r'\u200F'));

      final pub = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: tmp.path);
      final pubOk = pub.exitCode == 0 ? pub : Process.runSync(_flutter, ['pub', 'get'], workingDirectory: tmp.path);
      expect(pubOk.exitCode, 0, reason: '${pubOk.stdout}\n${pubOk.stderr}');

      final analyze = Process.runSync(
        _flutter,
        ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
        workingDirectory: tmp.path,
      );
      expect(analyze.exitCode, 0, reason: 'BiDi package failed strict analyze:\n${analyze.stdout}\n${analyze.stderr}');
    });

    test('consolidates runtime & states into package:css_box/runtime.dart and states.dart and passes live Flutter tests', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w15_runtime_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      // Screen 1: links, forms (text, checkbox, select), TapAction disclosure,
      // HoverRegion, AnimatedDecoratedBox, AnimatedTranslate, AnimatedRotate,
      // and responsive + dark scheme styling.
      final runtimePage = _page(
        'runtime_demo',
        _el(
          'body',
          id: 'body',
          style: const {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '12px',
            'padding-top': '16px',
            'padding-right': '16px',
            'padding-bottom': '16px',
            'padding-left': '16px',
            'background-color': 'rgb(255, 255, 255)',
          },
          states: const {
            'scheme:dark': {
              'style': {'background-color': 'rgb(15, 23, 42)'},
            },
          },
          text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
          kids: [
            _el(
              'a',
              id: 'docs_link',
              attrs: const {'href': 'https://example.com/docs'},
              style: const {'display': 'block', 'padding-top': '8px', 'padding-bottom': '8px'},
              text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(37, 99, 235)'},
              kids: const ['Open Docs'],
            ),
            // Animated decoration + translate + rotate on hover.
            _el(
              'div',
              id: 'anim_card',
              style: const {
                'display': 'block',
                'width': '220px',
                'padding-top': '12px',
                'padding-right': '12px',
                'padding-bottom': '12px',
                'padding-left': '12px',
                'background-color': 'rgb(241, 245, 249)',
                'border-top-width': '1px',
                'border-right-width': '1px',
                'border-bottom-width': '1px',
                'border-left-width': '1px',
                'border-top-style': 'solid',
                'border-right-style': 'solid',
                'border-bottom-style': 'solid',
                'border-left-style': 'solid',
                'border-top-color': 'rgb(203, 213, 225)',
                'border-right-color': 'rgb(203, 213, 225)',
                'border-bottom-color': 'rgb(203, 213, 225)',
                'border-left-color': 'rgb(203, 213, 225)',
                'border-top-left-radius': '10px',
                'border-top-right-radius': '10px',
                'border-bottom-right-radius': '10px',
                'border-bottom-left-radius': '10px',
                'transform': 'translate(0px, 0px)',
                'transition-property': 'all',
                'transition-duration': '0.2s',
                'transition-timing-function': 'ease-out',
              },
              states: const {
                'anim_card:hover': {
                  'style': {
                    'border-top-width': '2px',
                    'border-right-width': '2px',
                    'border-bottom-width': '2px',
                    'border-left-width': '2px',
                    'border-top-color': 'rgb(37, 99, 235)',
                    'border-right-color': 'rgb(37, 99, 235)',
                    'border-bottom-color': 'rgb(37, 99, 235)',
                    'border-left-color': 'rgb(37, 99, 235)',
                    'transform': 'translate(0px, -4px)',
                  },
                },
              },
              kids: [
                _el(
                  'div',
                  id: 'rot_icon',
                  style: const {
                    'display': 'block',
                    'width': '20px',
                    'height': '20px',
                    'background-color': 'rgb(37, 99, 235)',
                    'transform': 'rotate(0deg)',
                    'transition-property': 'transform',
                    'transition-duration': '0.2s',
                    'transition-timing-function': 'ease-out',
                  },
                  states: const {
                    'anim_card:hover': {
                      'style': {'transform': 'rotate(90deg)'},
                    },
                  },
                ),
                'Animated Card',
              ],
            ),
            // Disclosure button -> lowers to TapAction in pure_states.
            _el(
              'button',
              id: 'toggle_btn',
              attrs: const {'type': 'button'},
              style: const {
                'display': 'block',
                'padding-top': '8px',
                'padding-right': '12px',
                'padding-bottom': '8px',
                'padding-left': '12px',
                'background-color': 'rgb(37, 99, 235)',
                'border-top-left-radius': '8px',
                'border-top-right-radius': '8px',
                'border-bottom-right-radius': '8px',
                'border-bottom-left-radius': '8px',
              },
              text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 255, 255)'},
              kids: const ['Toggle Details'],
            ),
            _el(
              'div',
              id: 'details_panel',
              style: const {'display': 'none', 'padding-top': '8px'},
              states: const {
                'details_panel:open': {
                  'style': {'display': 'block'},
                },
              },
              kids: const ['Revealed panel text'],
            ),
            // Form controls: select + checkbox + text input.
            _el(
              'select',
              id: 'plan_select',
              style: const {'display': 'block', 'width': '200px', 'height': '36px'},
              control: const {
                'kind': 'select',
                'value': 'starter',
                'selectedLabel': 'Starter',
                'options': [
                  {'label': 'Starter', 'value': 'starter', 'selected': true},
                  {'label': 'Pro', 'value': 'pro'},
                ],
              },
              kids: [
                _el('option', id: 'o1', style: const {}, kids: const ['Starter']),
                _el('option', id: 'o2', style: const {}, kids: const ['Pro']),
              ],
            ),
            _el(
              'input',
              id: 'agree_cb',
              attrs: const {'type': 'checkbox', 'aria-label': 'Agree'},
              style: const {'display': 'block', 'width': '16px', 'height': '16px'},
              control: const {'kind': 'checkbox', 'checked': false},
            ),
            _el(
              'input',
              id: 'email_in',
              attrs: const {'type': 'email', 'placeholder': 'you@example.com'},
              style: const {'display': 'block', 'width': '220px', 'height': '36px'},
              control: const {'kind': 'email', 'placeholder': 'you@example.com'},
            ),
            // Responsive text with breakpoint (.bp) in styles.dart.
            _el(
              'p',
              id: 'resp_heading',
              style: const {'display': 'block', 'font-size': '16px', 'line-height': '24px'},
              text: const {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(15, 23, 42)'},
              ranges: const [
                {
                  'min': 640,
                  'max': 1024,
                  'style': {'font-size': '20px', 'line-height': '28px'},
                  'text': {'font-size': '20px', 'line-height': '28px', 'color': 'rgb(15, 23, 42)'},
                },
                {
                  'min': 1024,
                  'max': null,
                  'style': {'font-size': '28px', 'line-height': '36px'},
                  'text': {'font-size': '28px', 'line-height': '36px', 'color': 'rgb(15, 23, 42)'},
                },
              ],
              kids: const ['Responsive Heading'],
            ),
          ],
        ),
        openers: const {
          'details_panel:open': ['toggle_btn'],
        },
        closers: const {
          'details_panel:open': ['toggle_btn'],
        },
      );

      // Screen 2: referenceOnly with CssStates so package:css_box/states.dart is exercised too.
      final statesDir = Directory('${tmp.path}/states_pkg');
      final statesPage = _page(
        'states_demo',
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'width': '200px', 'height': '40px', 'background-color': 'rgb(200, 200, 200)'},
          states: const {
            'root:hover': {
              'style': {'background-color': 'rgb(50, 100, 200)'},
            },
          },
          kids: const ['States box'],
        ),
      );
      writePackage(
        [statesPage],
        statesDir.path,
        name: 'states_pkg',
        options: const Options(states: true, referenceOnly: true, splitStyles: true),
      );
      expect(File('${statesDir.path}/lib/src/css_states.dart').existsSync(), isFalse);
      final statesScreen = File('${statesDir.path}/lib/src/states_demo.dart').readAsStringSync();
      expect(statesScreen, contains("import 'package:css_box/states.dart';"));
      expect(statesScreen, contains('CssStates('));

      // Main runtime package.
      final pkgDir = Directory('${tmp.path}/runtime_pkg');
      writePackage([runtimePage], pkgDir.path, name: 'runtime_pkg', options: _opts);

      // Zero copy-pasted local runtime files.
      expect(File('${pkgDir.path}/lib/src/html_request.dart').existsSync(), isFalse);
      expect(File('${pkgDir.path}/lib/src/form_controls.dart').existsSync(), isFalse);
      expect(File('${pkgDir.path}/lib/src/navigation.dart').existsSync(), isFalse);
      expect(File('${pkgDir.path}/lib/src/css_states.dart').existsSync(), isFalse);

      final barrel = File('${pkgDir.path}/lib/runtime_pkg.dart').readAsStringSync();
      expect(
        barrel,
        contains("export 'package:css_box/runtime.dart' show HtmlRequest, HtmlRequestHandler, HtmlRequestKind, HtmlRequestScope;"),
      );

      final tokens = File('${pkgDir.path}/lib/src/tokens.dart').readAsStringSync();
      expect(tokens, isNot(contains('extension DarkScheme')));
      expect(tokens, isNot(contains('extension ResponsiveContext')));
      expect(tokens, isNot(contains('extension ResponsiveWidth')));

      final screen = File('${pkgDir.path}/lib/src/runtime_demo.dart').readAsStringSync();
      expect(screen, contains("import 'package:css_box/runtime.dart';"));
      expect(screen, contains('TapAction('));
      expect(screen, contains('AnimatedDecoratedBox('));
      expect(screen, contains('AnimatedTranslate('));
      expect(screen, contains('AnimatedRotate('));
      expect(screen, isNot(contains('FocusableActionDetector(')));
      expect(screen, isNot(contains('class _Interact')));
      expect(screen, isNot(contains('class _KeyframeDriver')));
      expect(screen, isNot(contains('class _FocusWithin')));
      expect(screen, isNot(contains('class _FocusState')));
      expect(screen, isNot(contains('void _unfocus(')));

      final styles = File('${pkgDir.path}/lib/src/runtime_demo_styles.dart').readAsStringSync();
      expect(styles, contains("import 'package:css_box/runtime.dart';"));
      expect(styles, contains('.bp('));

      // Verify useCssBoxRuntime: false still writes standalone bundled runtimes.
      final legacyDir = Directory('${tmp.path}/legacy_pkg');
      writePackage(
        [runtimePage],
        legacyDir.path,
        name: 'legacy_pkg',
        options: const Options(
          plain: true,
          states: true,
          fillFrame: true,
          sourceShapeOnly: true,
          splitStyles: true,
          webLinks: true,
          foldRepeats: true,
          useCssBoxRuntime: false,
        ),
      );
      expect(File('${legacyDir.path}/lib/src/html_request.dart').existsSync(), isTrue);

      // Live widget test on runtime_pkg against published css_box ^0.2.3.
      File('${pkgDir.path}/test/wave15_live_test.dart').writeAsStringSync(r'''
import 'package:css_box/runtime.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runtime_pkg/runtime_pkg.dart';

void main() {
  testWidgets('links, TapAction disclosure, HtmlSelect, and Animated* work live on css_box 0.2.3', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final requests = <HtmlRequest>[];
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        builder: (_, _) => RuntimeDemo(onRequest: requests.add),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 1. Link dispatches HtmlRequest through re-exported barrel types.
    await tester.tap(find.text('Open Docs'));
    await tester.pump();
    expect(requests, hasLength(1));
    expect(requests.single.uri, 'https://example.com/docs');

    // 2. TapAction toggles disclosure panel.
    expect(find.text('Revealed panel text'), findsNothing);
    await tester.tap(find.text('Toggle Details'));
    await tester.pump();
    expect(find.text('Revealed panel text'), findsOneWidget);

    // 3. HtmlSelect opens dropdown and switches selection.
    expect(find.text('Pro'), findsNothing);
    await tester.tap(find.byType(HtmlSelect));
    await tester.pump();
    expect(find.text('Pro'), findsOneWidget);
    await tester.tap(find.text('Pro'));
    await tester.pump();
    expect(find.text('Pro'), findsOneWidget);

    // 4. AnimatedDecoratedBox, AnimatedTranslate, and AnimatedRotate are mounted.
    expect(find.byType(AnimatedDecoratedBox), findsAtLeastNWidgets(1));
    expect(find.byType(AnimatedTranslate), findsAtLeastNWidgets(1));
    expect(find.byType(AnimatedRotate), findsAtLeastNWidgets(1));
  });
}
''');

      for (final d in [pkgDir.path, statesDir.path]) {
        var pub = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: d);
        if (pub.exitCode != 0) {
          pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: d);
        }
        expect(pub.exitCode, 0, reason: 'pub get ($d):\n${pub.stdout}\n${pub.stderr}');
        final analyze = Process.runSync(
          _flutter,
          ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: d,
        );
        expect(analyze.exitCode, 0, reason: 'analyze ($d):\n${analyze.stdout}\n${analyze.stderr}');
      }
      final run = Process.runSync(
        _flutter,
        ['test', '--no-pub', 'test/wave15_live_test.dart'],
        workingDirectory: pkgDir.path,
      );
      expect(run.exitCode, 0, reason: 'live test failed:\n${run.stdout}\n${run.stderr}');
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('strips argDefaults (GradientBand x/y/dx/dy = 0) while preserving non-default values', () {
      final page = _page(
        'grad_defaults',
        _el(
          'div',
          id: 'root',
          style: const {
            'display': 'block',
            'width': '300px',
            'height': '120px',
            'background-image': 'linear-gradient(90deg, rgb(255, 0, 0), rgb(0, 0, 255))',
          },
          kids: [
            _el(
              'div',
              id: 'shifted',
              style: const {
                'display': 'block',
                'width': '200px',
                'height': '60px',
                'background-image': 'linear-gradient(180deg, rgb(0, 255, 0), rgb(0, 0, 0))',
                'background-position-x': '12px',
                'background-position-y': '8px',
              },
            ),
          ],
        ),
      );
      final e = Emitter(page, Tokens(), options: const Options(plain: true, splitStyles: false))..lower();
      final code = e.render();
      expect(code, contains('GradientBand('));
      // Zero defaults `x: 0`, `y: 0`, `dx: 0`, `dy: 0` must be stripped!
      expect(code, isNot(contains(RegExp(r'\b(?:x|y|dx|dy):\s*0(?:\.0)?\b'))));
      // Non-zero background-position offsets must be preserved!
      expect(code, contains('dx: 12'));
      expect(code, contains('dy: 8'));
    });

    test('hoists _pkg and _wN literals, factors non-const TextStyle/BoxDecoration via .copyWith, prunes dead styles, and passes strict flutter analyze', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w15_styles_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final customFaces = [
        Face('InterVar', 'InterVar.ttf', '100 900', 'normal'),
        Face('InterMono', 'InterMono.ttf', '100 900', 'normal'),
        Face('InterDisplay', 'InterDisplay.ttf', '100 900', 'normal'),
        Face('InterSerif', 'InterSerif.ttf', '100 900', 'normal'),
      ];

      // Build 5 distinct TextStyles using InterVar (triggering package: _pkg >= 4)
      // with FontVariation('wght', 400) (triggering _w400 >= 3):
      // - Two inside static `const` cards (MUST stay `const`!)
      // - Three inside stateful hover widgets (NOT const-required -> eligible for `.copyWith`!)
      // Plus 3 near-duplicate BoxDecorations (sharing borderRadius + border + boxShadow,
      // differing only by color) inside stateful hover widgets so BoxDecoration `.copyWith` triggers too!
      final page = _page(
        'styles_compact',
        _el(
          'body',
          id: 'body',
          style: const {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '12px',
            'padding-top': '16px',
            'padding-right': '16px',
            'padding-bottom': '16px',
            'padding-left': '16px',
            'background-color': 'rgb(255, 255, 255)',
          },
          text: const {
            'font-family': 'sans-serif',
            'font-size': '14px',
            'line-height': '20px',
            'color': 'rgb(0, 0, 0)',
          },
          kids: [
            // Keep body `sans-serif` (Helvetica) dominant as the root DefaultTextStyle
            // so custom-package `Inter*` families keep explicit `package:` & `fontVariations:`.
            for (var i = 0; i < 11; i++)
              _el(
                'p',
                id: 'body_p_$i',
                style: const {'display': 'block'},
                text: {
                  'font-family': 'sans-serif',
                  'font-size': '${10 + i}px',
                  'line-height': '20px',
                  'color': 'rgb(0, 0, 0)',
                },
                kids: ['Body paragraph $i'],
              ),
            // Static const Text nodes referencing InterVar + wght 400 (must stay const!).
            _el(
              'p',
              id: 'static_a',
              style: const {'display': 'block'},
              text: const {
                'font-family': 'InterVar',
                'font-size': '15px',
                'font-weight': '400',
                'line-height': '22px',
                'letter-spacing': '0.2px',
                'font-variation-settings': '"wght" 400',
                'color': 'rgb(15, 23, 42)',
              },
              kids: const ['Static Alpha'],
            ),
            _el(
              'p',
              id: 'static_b',
              style: const {'display': 'block'},
              text: const {
                'font-family': 'InterVar',
                'font-size': '18px',
                'font-weight': '400',
                'line-height': '26px',
                'letter-spacing': '0.3px',
                'font-variation-settings': '"wght" 400',
                'color': 'rgb(51, 65, 85)',
              },
              kids: const ['Static Beta'],
            ),
            // Distinct font families sharing `package: _pkg` and `fontVariations: _w400`
            // so both family-base `.copyWith` AND `_pkg`/`_w400` literal hoisting trigger.
            _el(
              'p',
              id: 'static_mono',
              style: const {'display': 'block'},
              text: const {
                'font-family': 'InterMono',
                'font-size': '13px',
                'font-weight': '400',
                'line-height': '20px',
                'font-variation-settings': '"wght" 400',
                'color': 'rgb(15, 23, 42)',
              },
              kids: const ['Mono Sample'],
            ),
            _el(
              'p',
              id: 'static_display',
              style: const {'display': 'block'},
              text: const {
                'font-family': 'InterDisplay',
                'font-size': '22px',
                'font-weight': '400',
                'line-height': '28px',
                'font-variation-settings': '"wght" 400',
                'color': 'rgb(15, 23, 42)',
              },
              kids: const ['Display Sample'],
            ),
            _el(
              'p',
              id: 'static_serif',
              style: const {'display': 'block'},
              text: const {
                'font-family': 'InterSerif',
                'font-size': '17px',
                'font-weight': '400',
                'line-height': '25px',
                'font-variation-settings': '"wght" 400',
                'color': 'rgb(30, 41, 59)',
              },
              kids: const ['Serif Sample'],
            ),
            // Non-const stateful hover cards with distinct children (so they aren't
            // folded into a `const _Card(...)` call): their rest/hover `TextStyle`
            // and `BoxDecoration` branches are referenced inside runtime ternaries
            // (`_hovered ? styles.hover : styles.rest`), so `_factorConstDeclsCopyWith`
            // factors near-duplicates via `.copyWith(...)` while `pText` stays `const`!
            _el(
              'div',
              id: 'card_1',
              style: const {
                'display': 'block',
                'width': '260px',
                'padding-top': '14px',
                'padding-right': '16px',
                'padding-bottom': '14px',
                'padding-left': '16px',
                'background-color': 'rgb(248, 250, 252)',
                'border-top-width': '1px',
                'border-right-width': '1px',
                'border-bottom-width': '1px',
                'border-left-width': '1px',
                'border-top-style': 'solid',
                'border-right-style': 'solid',
                'border-bottom-style': 'solid',
                'border-left-style': 'solid',
                'border-top-color': 'rgb(203, 213, 225)',
                'border-right-color': 'rgb(203, 213, 225)',
                'border-bottom-color': 'rgb(203, 213, 225)',
                'border-left-color': 'rgb(203, 213, 225)',
                'border-top-left-radius': '12px',
                'border-top-right-radius': '12px',
                'border-bottom-right-radius': '12px',
                'border-bottom-left-radius': '12px',
                'box-shadow': '0px 4px 12px 0px rgba(15, 23, 42, 0.08)',
              },
              states: const {
                'card_1:hover': {
                  'style': {'background-color': 'rgb(239, 246, 255)'},
                },
              },
              kids: [
                _el(
                  'span',
                  id: 'lbl_1',
                  style: const {'display': 'block'},
                  text: const {
                    'font-family': 'InterVar',
                    'font-size': '16px',
                    'font-weight': '400',
                    'line-height': '22px',
                    'letter-spacing': '0.2px',
                    'font-variation-settings': '"wght" 400',
                    'color': 'rgb(30, 41, 59)',
                  },
                  states: const {
                    'card_1:hover': {
                      'text': {
                        'font-family': 'InterVar',
                        'font-size': '16px',
                        'font-weight': '400',
                        'line-height': '22px',
                        'letter-spacing': '0.2px',
                        'font-variation-settings': '"wght" 400',
                        'color': 'rgb(37, 99, 235)',
                      },
                    },
                  },
                  kids: const ['Primary Card'],
                ),
                _el(
                  'p',
                  id: 'sub_1',
                  style: const {'display': 'block'},
                  text: const {
                    'font-family': 'InterVar',
                    'font-size': '16px',
                    'font-weight': '400',
                    'line-height': '22px',
                    'letter-spacing': '0.2px',
                    'font-variation-settings': '"wght" 400',
                    'color': 'rgb(5, 150, 105)',
                  },
                  states: const {
                    'card_1:hover': {
                      'text': {
                        'font-family': 'InterVar',
                        'font-size': '16px',
                        'font-weight': '400',
                        'line-height': '22px',
                        'letter-spacing': '0.2px',
                        'font-variation-settings': '"wght" 400',
                        'color': 'rgb(185, 28, 28)',
                      },
                    },
                  },
                  kids: const ['Subtitle'],
                ),
              ],
            ),
            _el(
              'div',
              id: 'card_2',
              style: const {
                'display': 'block',
                'width': '280px',
                'padding-top': '10px',
                'padding-right': '14px',
                'padding-bottom': '10px',
                'padding-left': '14px',
                'background-color': 'rgb(254, 242, 242)',
                'border-top-width': '1px',
                'border-right-width': '1px',
                'border-bottom-width': '1px',
                'border-left-width': '1px',
                'border-top-style': 'solid',
                'border-right-style': 'solid',
                'border-bottom-style': 'solid',
                'border-left-style': 'solid',
                'border-top-color': 'rgb(203, 213, 225)',
                'border-right-color': 'rgb(203, 213, 225)',
                'border-bottom-color': 'rgb(203, 213, 225)',
                'border-left-color': 'rgb(203, 213, 225)',
                'border-top-left-radius': '12px',
                'border-top-right-radius': '12px',
                'border-bottom-right-radius': '12px',
                'border-bottom-left-radius': '12px',
                'box-shadow': '0px 4px 12px 0px rgba(15, 23, 42, 0.08)',
              },
              states: const {
                'card_2:hover': {
                  'style': {'background-color': 'rgb(255, 247, 237)'},
                },
              },
              kids: [
                _el(
                  'a',
                  id: 'lnk_2',
                  attrs: const {'href': '#secondary'},
                  style: const {'display': 'block'},
                  text: const {
                    'font-family': 'InterVar',
                    'font-size': '19px',
                    'font-weight': '400',
                    'line-height': '26px',
                    'letter-spacing': '0.2px',
                    'font-variation-settings': '"wght" 400',
                    'color': 'rgb(194, 65, 12)',
                  },
                  kids: const ['Secondary Link'],
                ),
              ],
            ),
          ],
        ),
        fonts: customFaces,
      );

      writePackage([page], tmp.path, name: 'compact_styles_pkg', options: _opts);
      final screen = File('${tmp.path}/lib/src/styles_compact.dart').readAsStringSync();
      final styles = File('${tmp.path}/lib/src/styles_compact_styles.dart').readAsStringSync();

      // 1. Shared `_pkg` and `_w400` constants hoisted!
      expect(styles, contains("const _pkg = 'compact_styles_pkg';"));
      expect(styles, contains('package: _pkg'));
      expect(styles, contains("const _w400 = [FontVariation('wght', 400)];"));
      expect(styles, contains('fontVariations: _w400'));

      // 2. Non-const TextStyle & BoxDecoration near-duplicates factored via `.copyWith(...)`!
      expect(styles, contains(RegExp(r'final \w+ = \w+\.copyWith\(')));

      // 3. Dead-style pruning: every public top-level declaration in `styles_compact_styles.dart`
      //    is referenced either in `screen` via `styles.<id>` or internally in `styles`!
      final declNames = <String>[
        for (final m in RegExp(r'^(?:const|final)\s+([a-z][A-Za-z0-9_]*)\s*=', multiLine: true).allMatches(styles))
          m[1]!,
      ];
      expect(declNames, isNotEmpty);
      for (final name in declNames) {
        final usedInScreen = RegExp('styles\\.${RegExp.escape(name)}\\b').hasMatch(screen);
        final internalUses = RegExp('\\b${RegExp.escape(name)}\\b').allMatches(styles).length;
        expect(
          usedInScreen || internalUses >= 2,
          isTrue,
          reason: 'Dead/orphaned declaration `$name` in styles_compact_styles.dart',
        );
      }

      // 4. Strict flutter analyze verifies ZERO const_initialized_with_non_constant_value or prefer_const issues!
      var pub = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: tmp.path);
      if (pub.exitCode != 0) {
        pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: tmp.path);
      }
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(
        _flutter,
        ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
        workingDirectory: tmp.path,
      );
      expect(
        analyze.exitCode,
        0,
        reason: 'Compacted styles failed strict analyze:\n${analyze.stdout}\n${analyze.stderr}\n--- styles ---\n$styles',
      );
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('autoSplitSectionLines splits large screens automatically while keeping small screens single-file', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w15_autosplit_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final smallPage = _page(
        'small_screen',
        _el(
          'body',
          id: 's_body',
          style: const {'display': 'block'},
          text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
          kids: const ['Tiny screen'],
        ),
      );

      final bigPage = _page(
        'big_screen',
        _el(
          'body',
          id: 'b_body',
          style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '16px'},
          text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
          kids: [
            for (final sec in const ['hero', 'features', 'pricing', 'footer'])
              _el(
                'section',
                id: 'sec_$sec',
                attrs: {'class': sec},
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'row-gap': '8px',
                  'padding-top': '16px',
                  'padding-bottom': '16px',
                },
                kids: [
                  for (var i = 0; i < 4; i++)
                    _el(
                      'div',
                      id: '${sec}_item_$i',
                      style: const {
                        'display': 'block',
                        'padding-top': '8px',
                        'padding-right': '12px',
                        'padding-bottom': '8px',
                        'padding-left': '12px',
                        'background-color': 'rgb(241, 245, 249)',
                      },
                      kids: ['$sec item $i content'],
                    ),
                ],
              ),
          ],
        ),
      );

      // Default (`splitSections: false`, `autoSplitSectionLines: null`) keeps both single-file.
      final flatDir = Directory('${tmp.path}/flat');
      writePackage([smallPage, bigPage], flatDir.path, name: 'flat_pkg', options: _opts);
      expect(File('${flatDir.path}/lib/src/small_screen.dart').existsSync(), isTrue);
      expect(File('${flatDir.path}/lib/src/big_screen.dart').existsSync(), isTrue);

      // `autoSplitSectionLines: 30` splits `big_screen` into a folder + part files while keeping `small_screen` single-file.
      final autoDir = Directory('${tmp.path}/auto');
      writePackage(
        [smallPage, bigPage],
        autoDir.path,
        name: 'auto_pkg',
        options: const Options(
          plain: true,
          states: true,
          fillFrame: true,
          sourceShapeOnly: true,
          splitStyles: true,
          webLinks: true,
          foldRepeats: true,
          autoSplitSectionLines: 30,
        ),
      );
      expect(File('${autoDir.path}/lib/src/small_screen.dart').existsSync(), isTrue);
      expect(File('${autoDir.path}/lib/src/big_screen/big_screen.dart').existsSync(), isTrue);
      final partFiles = Directory('${autoDir.path}/lib/src/big_screen')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('/big_screen.dart') && !f.path.endsWith('_styles.dart'))
          .toList();
      expect(partFiles, isNotEmpty);

      var pub = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: autoDir.path);
      if (pub.exitCode != 0) {
        pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: autoDir.path);
      }
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(
        _flutter,
        ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
        workingDirectory: autoDir.path,
      );
      expect(analyze.exitCode, 0, reason: 'autoSplitSectionLines failed strict analyze:\n${analyze.stdout}\n${analyze.stderr}');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });
}
